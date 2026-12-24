# evalbox — drive the eval sandbox. See `evalbox help`.
#
# Runs as the calling user and re-runs itself through sudo for anything that
# touches tasks, disks or keys. Everything that handles a client's repo or
# template source (git, tar) stays on the user's side of that line.
# EVALBOX_* constants come from default.nix.

self=$(readlink -f "$0")
tasks=$EVALBOX_STATE/tasks
templates=$EVALBOX_STATE/templates
providers=$EVALBOX_STATE/providers
incoming=$EVALBOX_STATE/incoming
exports=$EVALBOX_STATE/exports
run=/run/evalbox
root_key=$EVALBOX_STATE/evalbox_ed25519

usage() {
  cat <<'USAGE'
evalbox — one disposable VM per task

  new <task> [--template <name>] [--size 60G] [--no-herdr-plugin]
  load <task> [<git-url>] [--ref <branch|tag|commit>] [--into <path>] [--all-refs]
  start|stop <task>
  attach <task>                 herdr, in this terminal (phone, plain SSH)
  shell <task>
  code <task> [--desktop]       VS Code: isolated browser, or Remote-SSH
  reset <task> [--yes]          back to the template and first-loaded commits
  export <task> [--format zip|tar.gz] [--no-git] [--exclude <name>]…
  destroy <task>
  list
  info <task>
  allow|disallow <task> <domain|preset>…
  upgrade <task>                move a stopped task to the current VM build

  template add <name> <directory> [--allow-secrets]
  template list
  provider add <id> --kind openai|anthropic|google --url <https://…>
  provider list
  provider remove <id>

From pegasus or serenity:  herdr --remote eval-<task>
Allow presets: npm pypi crates go maven debian ubuntu dockerhub ghcr openvsx
USAGE
}

die() {
  echo "evalbox: $*" >&2
  exit 1
}
note() { echo "evalbox: $*" >&2; }

check_name() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] \
    || die "'$1' is not a usable name (lowercase letters, digits and dashes, at most 31)"
}
check_task() {
  check_name "$1"
  [ -e "$tasks/$1/manifest.json" ] || die "no task '$1'"
}

as_root() {
  if [ "$(id -u)" = 0 ]; then
    "$self" "$@"
  else
    sudo -- "$self" "$@"
  fi
}
need_root() { [ "$(id -u)" = 0 ] || exec sudo -- "$self" "$@"; }
need_user() { [ "$(id -u)" != 0 ] || die "run this as $EVALBOX_USER, not root"; }

confirm() {
  local answer
  read -r -p "$1 [y/N] " answer
  [ "$answer" = y ] || [ "$answer" = Y ]
}

# ── Slots ────────────────────────────────────────────────────────────────────
# systemd is the record of what is running; the files in /run only say what a
# slot was last given. A crash or reboot therefore leaves nothing stale.

slot_active() {
  case "$(systemctl show -P ActiveState "evalbox-vm@$1.service")" in
    active | activating | deactivating | reloading) return 0 ;;
    *) return 1 ;;
  esac
}
slot_of() {
  local s
  for ((s = 1; s <= EVALBOX_SLOTS; s++)); do
    if [ "$(cat "$run/$s/task" 2>/dev/null)" = "$1" ] && slot_active "$s"; then
      echo "$s"
      return 0
    fi
  done
  return 1
}
running_slot() { slot_of "$1" || die "'$1' is not running (evalbox start $1)"; }

lock_task() {
  mkdir -p "$run"
  exec 8>"$run/task-$1.lock"
  flock -n 8 || die "another evalbox command is working on '$1'"
}

# Root's own connection to a VM: its own key, pinned host key, no user config.
guest_ssh() {
  local slot=$1
  shift
  ssh -F /dev/null -i "$root_key" -o IdentitiesOnly=yes -o BatchMode=yes \
    -o ConnectTimeout=5 -o ServerAliveInterval=15 -o LogLevel=ERROR \
    -o UserKnownHostsFile="$run/$slot/known_hosts" -o StrictHostKeyChecking=yes \
    "dev@$EVALBOX_SLOT_PREFIX$slot" "$(printf '%q ' "$@")"
}

need_space() {
  local avail
  avail=$(df --output=avail -B1 "$EVALBOX_STATE" | tail -n1)
  [ "$avail" -gt "$1" ] || die "not enough free space in $EVALBOX_STATE ($((avail / 1048576)) MiB left)"
}

manifest_edit() {
  local task=$1
  shift
  # On stdin: after --args, jq would take a file name for one more argument.
  (umask 077 && jq "$@" <"$tasks/$task/manifest.json" >"$tasks/$task/manifest.json.new")
  [ -s "$tasks/$task/manifest.json.new" ] || die "could not update '$task'"
  mv "$tasks/$task/manifest.json.new" "$tasks/$task/manifest.json"
}

print_repos() {
  jq -r '.repos[] | "  \(.dest)\n    commit  \(.sha)\n    from    \(.url) (\(.ref))\n    dated   \(.date)\n    subject \(.subject)"
    + (if .latest then "\n    newest fetched  \(.latest)" else "" end)'
}

pin_vm() {
  "$EVALBOX_NIX_STORE" --add-root "$tasks/$1/runners" --realise "$EVALBOX_RUNNERS" >/dev/null
}

# ── Disks ────────────────────────────────────────────────────────────────────
# Always built from scratch out of host-side copies, and never mounted here:
# a filesystem the VM has written to is not something to hand to our kernel.
discard_new_disk() {
  rm -rf "${tasks:?}/${1:?}/.stage" "${tasks:?}/${1:?}/disk.new"
}

build_disk() {
  local task=$1 dir=$tasks/$1 stage hash name
  stage=$dir/.stage
  discard_new_disk "$task"
  need_space $((2 * $(du -sb "$dir/bundles" | cut -f1) + 2147483648))
  mkdir -m 0755 "$stage"
  mkdir -p "$stage"/{home/work,ssh,seed,docker,state,tmp}
  chmod 1777 "$stage/tmp"
  chmod 0710 "$stage/docker"

  name=$(jq -r '.template.name // empty' "$dir/manifest.json")
  if [ -n "$name" ]; then
    hash=$(jq -r '.template.sha256' "$dir/manifest.json")
    tar -xf "$templates/$name/$hash.tar" -C "$stage/home/work" --no-same-owner
  fi
  jq . "$dir/manifest.json" >"$stage/seed/manifest.json"
  cp "$dir/bundles/"*.bundle "$stage/seed/" 2>/dev/null || true
  cp "$dir/hostkey" "$stage/ssh/host_ed25519"
  cp "$dir/hostkey.pub" "$stage/ssh/host_ed25519.pub"
  cp "$root_key.pub" "$stage/ssh/authorized_keys"
  chmod 0600 "$stage/ssh/host_ed25519"
  chmod 0644 "$stage/ssh/authorized_keys" "$stage/seed/"*
  chown -hR 1000:100 "$stage/home" "$stage/state"

  truncate -s "$(jq -r '.size' "$dir/manifest.json")" "$dir/disk.new"
  mke2fs -q -t ext4 -d "$stage" "$dir/disk.new"
  rm -rf "${tasks:?}/${task:?}/.stage"
  chown evalbox:evalbox "$dir/disk.new"
  chmod 0600 "$dir/disk.new"
}

# ── Allowlist ────────────────────────────────────────────────────────────────
# Leading dot: the domain and everything under it.
expand_domain() {
  case "$1" in
    npm) printf '%s\n' registry.npmjs.org registry.yarnpkg.com ;;
    pypi) printf '%s\n' pypi.org files.pythonhosted.org ;;
    crates) printf '%s\n' index.crates.io static.crates.io crates.io static.rust-lang.org ;;
    go) printf '%s\n' proxy.golang.org sum.golang.org ;;
    maven) printf '%s\n' repo1.maven.org repo.maven.apache.org plugins.gradle.org plugins-artifacts.gradle.org services.gradle.org ;;
    debian) printf '%s\n' deb.debian.org security.debian.org ;;
    ubuntu) printf '%s\n' archive.ubuntu.com security.ubuntu.com ;;
    dockerhub) printf '%s\n' registry-1.docker.io auth.docker.io production.cloudflare.docker.com ;;
    ghcr) printf '%s\n' ghcr.io pkg-containers.githubusercontent.com ;;
    openvsx) printf '%s\n' open-vsx.org openvsx.eclipsecontent.org ;;
    *)
      [[ "$1" =~ ^\.?([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$ ]] \
        || die "'$1' is neither a preset nor a lowercase domain name"
      printf '%s\n' "$1"
      ;;
  esac
}

# Squid rejects a list holding both `.a.com` and `x.a.com`, so drop the latter.
write_allow() {
  jq -r '.allow[]' "$tasks/$1/manifest.json" | awk '
    { d[$0] = 1 }
    END {
      for (x in d) {
        rest = x; sub(/^\./, "", rest); keep = 1
        if (x != "." rest && ("." rest) in d) keep = 0
        while (keep && (i = index(rest, "."))) {
          rest = substr(rest, i + 1)
          if (("." rest) in d) keep = 0
        }
        if (keep) print x
      }
    }' | sort >"$run/$2/allow.new"
  chmod 0644 "$run/$2/allow.new"
  mv "$run/$2/allow.new" "$run/$2/allow"
  systemctl reload-or-restart evalbox-egress.service
}

# ── VM configuration pushed at every start ───────────────────────────────────
# /etc/opencode outranks project settings, so a template can't bypass the
# proxy by accident. Only the address and a placeholder key are set there.
push_config() {
  local slot=$1 ids=() f
  for f in "$providers"/*.caddy; do
    [ ! -e "$f" ] || ids+=("$(basename "$f" .caddy)")
  done
  jq -n --arg base "http://$EVALBOX_SERVICE_IP:$EVALBOX_LLM_PORT" '
    {update: "disable",
     providers: ([$ARGS.positional[] | {(.): {settings: {baseURL: "\($base)/\(.)", apiKey: "added-by-evalbox"}}}] | add // {})}' \
    --args ${ids[@]+"${ids[@]}"} \
    | guest_ssh "$slot" sh -c 'sudo mkdir -p /etc/opencode && sudo tee /etc/opencode/opencode.json >/dev/null'
}

start_task() {
  local task=$1 dir=$tasks/$1 slot='' s i want got
  if s=$(slot_of "$task"); then
    note "'$task' is already running"
    return 0
  fi
  [ -s "$dir/disk.img" ] || die "'$task' has no disk; run: evalbox reset $task"

  exec 9>"$run/slots.lock"
  flock 9
  for ((s = 1; s <= EVALBOX_SLOTS; s++)); do
    slot_active "$s" || { slot=$s && break; }
  done
  [ -n "$slot" ] || die "all $EVALBOX_SLOTS slots are busy; stop a task first (evalbox list)"
  [ -e "$dir/runners/$slot" ] || die "this task's VM build has no slot $slot; run: evalbox upgrade $task"

  echo "$task" >"$run/$slot/task"
  ln -sfn "$(readlink -f "$dir/runners/$slot")" "$run/$slot/runner"
  ln -sfn "$dir/disk.img" "$run/$slot/vm/disk.img"
  echo "$EVALBOX_SLOT_PREFIX$slot $(cut -d' ' -f1,2 "$dir/hostkey.pub")" >"$run/$slot/known_hosts"
  write_allow "$task" "$slot"
  systemctl reset-failed "evalbox-vm@$slot.service" 2>/dev/null || true
  systemctl start "evalbox-vm@$slot.service" \
    || die "the VM did not start: journalctl -u evalbox-vm@$slot"
  flock -u 9

  for ((i = 0; ; i++)); do
    guest_ssh "$slot" true </dev/null 2>/dev/null && break
    slot_active "$slot" || die "the VM stopped while booting: journalctl -u evalbox-vm@$slot"
    [ "$i" -lt 60 ] || die "the VM is up but SSH never answered; 'evalbox stop $task', or 'reset' to rebuild it"
    sleep 1
  done
  push_config "$slot"

  # First boot of this disk: the VM has just replayed the recorded commits.
  if [ "$(jq -r '.fresh' "$dir/manifest.json")" = true ]; then
    for ((i = 0; ; i++)); do
      got=$(guest_ssh "$slot" evalbox-guest initial </dev/null 2>/dev/null) && break
      [ "$i" -lt 60 ] || die "setting up the new disk failed; in the VM: journalctl -u evalbox-provision"
      sleep 1
    done
    want=$(jq -r '.repos[] | [.dest, .sha] | @tsv' "$dir/manifest.json")
    [ "$want" = "$got" ] || die "the VM's commits differ from the recorded ones:
recorded: $want
in VM:    $got"
    manifest_edit "$task" '.fresh = false'
  fi
  note "'$task' is running in slot $slot — herdr --remote eval-$task"
}

stop_task() {
  local slot
  slot=$(slot_of "$1") || return 0
  systemctl stop "evalbox-vm@$slot.service"
  rm -f "${run:?}/${slot:?}/task"
}

# ── Templates and providers ──────────────────────────────────────────────────
scan_template() {
  local dir=$1 allow=$2 found
  found=$(
    cd "$dir" || exit
    find . -type f \( -name '.env' -o -name '.env.*' -o -name '*.pem' -o -name '*.key' -o -name '*.p12' \
      -o -name 'id_rsa' -o -name 'id_ed25519' -o -name '.netrc' -o -name 'auth.json' -o -name 'credentials' -o -name 'credentials.json' \) \
      ! -name '*.example' ! -name '*.sample' ! -name '*.template' -print
    grep -rIlE -e 'sk-[A-Za-z0-9_-]{20}|AKIA[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{30}|gh[pousr]_[A-Za-z0-9]{30}|github_pat_|xox[bp]-|BEGIN [A-Z ]*PRIVATE KEY|_authToken=[^$]' . || true
    grep -rIlE -e '"(apiKey|api_key)"[[:space:]]*:[[:space:]]*"[^"{]' . || true
  )
  if [ -n "$found" ]; then
    echo "These may hold keys, which would be readable inside the VM:"
    sort -u <<<"$found" | sed 's/^/  /'
    [ "$allow" = 1 ] || die "not added. Remove them, or pass --allow-secrets if they are harmless."
  fi

  report() {
    local title=$1 pattern=$2 hits
    hits=$(cd "$dir" && grep -rInoE --exclude-dir=.git --exclude-dir=node_modules -e "$pattern" . | head -n 20) || true
    [ -z "$hits" ] || printf '%s\n%s\n' "$title" "$(sed 's/^/  /' <<<"$hits")"
  }
  report "Provider addresses (evalbox overrides provider-level ones; a model-level one will fail at the network):" '"?baseURL"?[[:space:]]*:[[:space:]]*"[^"]*"'
  report "MCP servers (remote ones need 'evalbox allow'):" '"?mcp"?[[:space:]]*:[[:space:]]*\{'
  report "Plugins (npm ones need 'evalbox allow <task> npm'):" '"plugins?"[[:space:]]*:.*'
  report "Versions that move by themselves, so runs may differ:" '"[^" ]+@(latest|[~^>][^"]*|[0-9]+\.x)"'
  report "Values read from the environment or a file, which the VM won't have:" '\{(env|file):[^}]*\}'
  found=$(cd "$dir" && find . -type l -lname '/*' -print -o -type l -lname '*../*' -print)
  [ -z "$found" ] || printf 'Links that may point outside the template (copied as links):\n%s\n' "$(sed 's/^/  /' <<<"$found")"
  [ ! -d "$dir/.opencode" ] || note "contains .opencode; don't run opencode in this directory outside the VM"
}

# Header deletions run after header sets in Caddy, so the header that carries
# the key must not be in the delete list: `header_up Name value` replaces it.
provider_caddy() {
  local id=$1 kind=$2 url=$3 origin base match header value h
  origin=$(sed -E 's#^(https://[^/]+).*#\1#' <<<"$url")
  base=${url#"$origin"}
  base=${base%/}
  case "$kind" in
    openai)
      match='path /chat/completions /responses /completions /embeddings'
      header=Authorization value="Bearer {file.$providers/$id.key}"
      ;;
    anthropic)
      match='path /messages /messages/count_tokens'
      header=X-Api-Key value="{file.$providers/$id.key}"
      ;;
    google)
      match='path_regexp ^/models/[A-Za-z0-9._-]+:(generateContent|streamGenerateContent|countTokens)$'
      header=X-Goog-Api-Key value="{file.$providers/$id.key}"
      ;;
  esac
  echo "# $kind $url"
  echo "handle_path /$id/* {"
  echo "  @call {"
  echo "    method POST"
  echo "    $match"
  echo "  }"
  echo "  handle @call {"
  echo "    uri query -key"
  [ -z "$base" ] || echo "    rewrite * $base{uri}"
  echo "    reverse_proxy $origin {"
  echo "      header_up Host {upstream_hostport}"
  echo "      header_up $header \"$value\""
  for h in Authorization X-Api-Key X-Goog-Api-Key Api-Key Cookie Proxy-Authorization X-Forwarded-For X-Forwarded-Host X-Forwarded-Proto Via; do
    [ "$h" = "$header" ] || echo "      header_up -$h"
  done
  echo "    }"
  echo "  }"
  echo "  respond \"evalbox: only model calls are allowed\" 403"
  echo "}"
}

# ── Commands ─────────────────────────────────────────────────────────────────
cmd=${1:-help}
[ $# -eq 0 ] || shift
case "$cmd" in
  help | -h | --help) usage ;;

  # ── Plumbing for ssh_config; both run unprivileged ──
  connect)
    task=${1#eval-}
    check_name "$task"
    slot=$(running_slot "$task")
    exec socat - "TCP:$EVALBOX_SLOT_PREFIX$slot:22"
    ;;
  hostkey)
    task=${1#eval-}
    check_name "$task"
    [ -r "$tasks/$task/hostkey.pub" ] || die "no task '$task'"
    echo "$1 $(cut -d' ' -f1,2 "$tasks/$task/hostkey.pub")"
    ;;

  attach | shell)
    check_name "${1:?which task?}"
    need_user
    if [ "$cmd" = attach ]; then
      exec ssh -t "eval-$1" herdr
    fi
    exec ssh -t "eval-$1"
    ;;
  code)
    need_user
    exec evalbox-code "$@"
    ;;

  new)
    need_root new "$@"
    task=${1:?name the task}
    shift
    template='' size=60G plugin=true
    while [ $# -gt 0 ]; do
      case "$1" in
        --template) template=${2:?} && shift 2 ;;
        --size) size=${2:?} && shift 2 ;;
        --no-herdr-plugin) plugin=false && shift ;;
        *) die "unknown option $1" ;;
      esac
    done
    check_name "$task"
    [[ "$size" =~ ^[0-9]+G$ ]] || die "--size takes whole gigabytes, e.g. 60G"
    [ ! -e "$tasks/$task" ] || die "task '$task' exists"
    hash=''
    if [ -n "$template" ]; then
      check_name "$template"
      hash=$(cat "$templates/$template/current" 2>/dev/null) || die "no template '$template'"
    fi
    lock_task "$task"
    [ -e "$root_key" ] || ssh-keygen -q -t ed25519 -N '' -C evalbox -f "$root_key"
    trap 'rm -rf "${tasks:?}/${task:?}"' EXIT
    mkdir -m 0711 "$tasks/$task"
    mkdir -m 0700 "$tasks/$task/bundles"
    ssh-keygen -q -t ed25519 -N '' -C "eval-$task" -f "$tasks/$task/hostkey"
    (
      umask 077
      jq -n --arg task "$task" --arg size "$size" --arg t "$template" --arg h "$hash" \
        --argjson plugin "$plugin" --argjson vm "$EVALBOX_VERSIONS" --arg runners "$EVALBOX_RUNNERS" \
        '{task: $task, created: (now | todate), size: $size,
          template: (if $t == "" then null else {name: $t, sha256: $h} end),
          herdrPlugin: $plugin, vm: ($vm + {build: $runners}), allow: [], repos: [], fresh: true}' \
        >"$tasks/$task/manifest.json"
    )
    chmod 0644 "$tasks/$task/hostkey.pub"
    pin_vm "$task"
    build_disk "$task"
    mv "$tasks/$task/disk.new" "$tasks/$task/disk.img"
    trap - EXIT
    note "created '$task'"
    start_task "$task"
    ;;

  # As the user: git needs their credentials, and never runs as root.
  load)
    need_user
    task=${1:?which task?}
    check_name "$task"
    shift
    url='' ref='' into='' all=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --ref) ref=${2:?} && shift 2 ;;
        --into) into=${2:?} && shift 2 ;;
        --all-refs) all=1 && shift ;;
        -*) die "unknown option $1" ;;
        *) url=$1 && shift ;;
      esac
    done
    # Asking keeps the address out of shell history, which is backed up.
    [ -n "$url" ] || read -r -p "Git URL: " url
    [[ "$url" != -* && "$ref" != -* ]] || die "URL and ref can't start with a dash"
    # Credentials in the URL are used for the fetch and recorded nowhere.
    clean=$(sed -E 's#^(https?://)[^/@]*@#\1#' <<<"$url")
    if [ -z "$into" ]; then
      into=$(basename "${clean%/}" .git)
      into=${into##*:}
    fi
    [[ "$into" =~ ^[A-Za-z0-9._][A-Za-z0-9._/-]*$ && ! "/$into/" =~ /\.\.?/ && ! "/$into/" =~ /\.git/ ]] \
      || die "--into must be a plain path inside ~/work"
    running_slot "$task" >/dev/null

    tmp=$(mktemp -d "$incoming/load.XXXXXX")
    trap 'rm -rf "${tmp:?}"' EXIT
    # No checkout: the repo's hooks, filters and code never run on this host.
    git init -q --bare "$tmp/repo"
    g() { git -C "$tmp/repo" -c protocol.ext.allow=never "$@"; }

    branch=- target=FETCH_HEAD
    if [ -z "$ref" ]; then
      ref=$(g ls-remote --symref -- "$url" HEAD | sed -n 's#^ref: refs/heads/\(.*\)\tHEAD$#\1#p')
      [ -n "$ref" ] || die "the repo has no default branch; pass --ref"
    fi
    if g ls-remote --exit-code --heads -- "$url" "refs/heads/$ref" >/dev/null; then
      branch=$ref
      g fetch -q --no-tags -- "$url" "refs/heads/$ref"
    elif ! g fetch -q --no-tags -- "$url" "$ref" 2>/dev/null; then
      # Some servers won't serve a bare commit ID, so look for it in everything.
      [[ "$ref" =~ ^[0-9a-f]{7,40}$ ]] || die "no branch or tag '$ref' in the repo"
      g fetch -q --no-tags -- "$url" '+refs/heads/*:refs/scan/heads/*' '+refs/tags/*:refs/scan/tags/*'
      g rev-parse -q --verify "$ref^{commit}" >/dev/null || die "no commit '$ref' in the repo"
      target=$ref
    fi
    sha=$(g rev-parse "$target^{commit}")

    # Only this commit and its ancestors: later history can hold the answer.
    if [ "$branch" = - ]; then start=refs/evalbox/start; else start=refs/heads/$branch; fi
    refs=("$start")
    if [ "$all" = 1 ]; then
      note "--all-refs: other branches, tags and later commits will be visible in the VM"
      g fetch -q -- "$url" '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'
      refs+=(--branches --tags)
    fi
    g update-ref "$start" "$sha"
    g bundle create -q "$tmp/bundle" "${refs[@]}"

    if g cat-file -e "$sha:.gitmodules" 2>/dev/null; then
      note "this repo has submodules, which are not included; load them separately with --into"
    fi
    if g grep -q 'filter=lfs' "$sha" -- '.gitattributes' '**/.gitattributes'; then
      note "this repo uses Git LFS; large files will be pointers until their host is allowed"
    fi
    jq -n --arg dest "$into" --arg url "$clean" --arg ref "$ref" --arg branch "$branch" --arg sha "$sha" \
      --arg subject "$(g log -1 --format=%s "$sha" | tr -d '\000-\037\177')" --arg date "$(g log -1 --format=%cI "$sha")" \
      '{dest: $dest, url: $url, ref: $ref, branch: $branch, sha: $sha, subject: $subject, date: $date}' >"$tmp/meta.json"
    as_root _load "$task" "$tmp/meta.json" "$tmp/bundle"
    ;;

  _load)
    need_root _load "$@"
    task=$1 dir=$tasks/$1
    check_task "$task"
    lock_task "$task"
    slot=$(running_slot "$task")
    dest=$(jq -r .dest "$2") sha=$(jq -r .sha "$2") url=$(jq -r .url "$2")
    known=$(jq -r --arg d "$dest" '.repos[] | select(.dest == $d) | [.url, .sha] | @tsv' "$dir/manifest.json")
    if [ -n "$known" ]; then
      [ "${known%%$'\t'*}" = "$url" ] || die "$dest was loaded from a different repo; use --into"
      if [ "${known##*$'\t'}" = "$sha" ]; then
        echo "$dest already has that commit: $sha"
        exit 0
      fi
      guest_ssh "$slot" evalbox-guest update "$dest" <"$3" || die "the VM could not take the new commits"
      manifest_edit "$task" --arg d "$dest" --arg s "$sha" '(.repos[] | select(.dest == $d)).latest = $s'
      echo "Updated $dest. Your files and branches were left alone."
      echo "  starting commit  ${known##*$'\t'}"
      echo "  newly fetched    $sha"
      note "history after the starting commit is now visible in the VM until you reset"
      exit 0
    fi
    need_space $((2 * $(stat -c %s "$3") + 1073741824))
    bundle=$(($(jq '.repos | length' "$dir/manifest.json") + 1)).bundle
    trap 'rm -f "${tasks:?}/${task:?}/bundles/${bundle:?}"' EXIT
    install -m 0600 "$3" "$dir/bundles/$bundle"
    got=$(guest_ssh "$slot" evalbox-guest load "$dest" "$(jq -r .branch "$2")" "$sha" "$url" <"$3") \
      || die "the VM could not load the repo; nothing was recorded"
    [ "$got" = "$sha" ] || die "the VM reports commit $got, expected $sha; nothing was recorded"
    manifest_edit "$task" --slurpfile m "$2" --arg b "$bundle" '.repos += [$m[0] + {bundle: $b}]'
    trap - EXIT
    echo "Loaded into ~/work/$dest, and checked in the VM:"
    jq --arg d "$dest" '.repos |= map(select(.dest == $d))' "$dir/manifest.json" | print_repos
    ;;

  start | stop)
    need_root "$cmd" "$@"
    check_task "${1:?which task?}"
    lock_task "$1"
    "${cmd}_task" "$1"
    ;;

  reset)
    need_root reset "$@"
    task=${1:?which task?}
    check_task "$task"
    if [ "${2:-}" != --yes ]; then
      echo "Resetting '$task' deletes everything done in it: edits, builds, Docker images, sessions."
      if slot_of "$task" >/dev/null && confirm "Export it first?"; then
        "$self" export "$task"
      fi
      confirm "Reset '$task'?" || die "left as it was"
    fi
    lock_task "$task"
    was_running=0
    ! slot_of "$task" >/dev/null || was_running=1
    # The old disk stays in use until the new one is complete.
    trap 'discard_new_disk "$task"' EXIT
    build_disk "$task"
    stop_task "$task"
    manifest_edit "$task" '.fresh = true | .repos |= map(del(.latest))'
    mv "$tasks/$task/disk.new" "$tasks/$task/disk.img"
    trap - EXIT
    echo "'$task' is back to its initial state:"
    jq -r 'if .template then "  template \(.template.name) \(.template.sha256[0:12])" else "  no template" end' "$tasks/$task/manifest.json"
    print_repos <"$tasks/$task/manifest.json"
    if [ "$was_running" = 1 ]; then
      start_task "$task"
    else
      note "the VM checks these commits when you next start it"
    fi
    ;;

  export)
    need_root export "$@"
    task=${1:?which task?}
    shift
    check_task "$task"
    format=zip git=git exclude=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --format) format=${2:?} && shift 2 ;;
        --no-git) git=no-git && shift ;;
        --exclude) exclude+=("${2:?}") && shift 2 ;;
        *) die "unknown option $1" ;;
      esac
    done
    [ "$format" = zip ] || [ "$format" = tar.gz ] || die "--format is zip or tar.gz"
    lock_task "$task"
    slot=$(running_slot "$task")
    need_space 2147483648
    out=$exports/$task/$task-$(date +%Y%m%d-%H%M%S)
    install -d -m 0700 -o "$EVALBOX_USER" -g users "$exports/$task"
    trap 'rm -f "${out:?}.partial"' EXIT
    guest_ssh "$slot" evalbox-guest export "$format" "$git" ${exclude[@]+"${exclude[@]}"} \
      <"$tasks/$task/manifest.json" >"$out.partial" \
      || die "export failed; nothing was written"
    # The copy inside the archive passed through the VM. This one did not.
    install -m 0600 -o "$EVALBOX_USER" -g users "$tasks/$task/manifest.json" "$out.manifest.json"
    chown "$EVALBOX_USER:users" "$out.partial"
    chmod 0600 "$out.partial"
    mv "$out.partial" "$out.$format"
    trap - EXIT
    echo "$out.$format"
    echo "  size    $(du -h --apparent-size "$out.$format" | cut -f1)"
    echo "  sha256  $(sha256sum "$out.$format" | cut -d' ' -f1)"
    print_repos <"$tasks/$task/manifest.json"
    ;;

  destroy)
    need_root destroy "$@"
    task=${1:?which task?}
    check_task "$task"
    echo "This deletes '$task': its disk, repo copies, manifest and exports."
    read -r -p "Type the task's name to confirm: " answer
    [ "$answer" = "$task" ] || die "left as it was"
    lock_task "$task"
    stop_task "$task"
    rm -rf "${tasks:?}/${task:?}" "${exports:?}/${task:?}"
    note "destroyed '$task' (templates and proxy logs are kept)"
    ;;

  list)
    need_root list
    for m in "$tasks"/*/manifest.json; do
      [ -e "$m" ] || continue
      t=$(basename "$(dirname "$m")")
      if s=$(slot_of "$t"); then state="slot $s"; else state=stopped; fi
      printf '%-32s %-8s %s\n' "$t" "$state" "$(jq -r '[.repos[] | "\(.dest)@\(.sha[0:12])"] | join(" ")' "$m")"
    done
    ;;

  info)
    need_root info "$@"
    check_task "${1:?which task?}"
    m=$tasks/$1/manifest.json
    if s=$(slot_of "$1"); then echo "$1: running in slot $s"; else echo "$1: stopped"; fi
    jq -r '"  created  \(.created)",
      "  template \(if .template then "\(.template.name) \(.template.sha256)" else "none" end)",
      "  opencode \(.vm.opencode), herdr \(.vm.herdr)\(if .herdrPlugin then " (with its opencode plugin)" else "" end), \(.vm.memoryMiB) MiB",
      "  allowed  \(if .allow == [] then "nothing" else (.allow | join(" ")) end)"' "$m"
    print_repos <"$m"
    [ "$(jq -r .vm.build "$m")" = "$EVALBOX_RUNNERS" ] || echo "  a newer VM build exists: evalbox upgrade $1"
    ;;

  allow | disallow)
    need_root "$cmd" "$@"
    task=${1:?which task?}
    check_task "$task"
    shift
    [ $# -gt 0 ] || die "name a domain or preset"
    lock_task "$task"
    domains=()
    for d in "$@"; do
      list=$(expand_domain "$d")
      mapfile -t -O "${#domains[@]}" domains <<<"$list"
    done
    if [ "$cmd" = allow ]; then
      manifest_edit "$task" '.allow = (.allow + $ARGS.positional | unique)' --args "${domains[@]}"
    else
      manifest_edit "$task" '.allow -= $ARGS.positional' --args "${domains[@]}"
    fi
    if s=$(slot_of "$task"); then write_allow "$task" "$s"; fi
    jq -r '.allow[]' "$tasks/$task/manifest.json"
    ;;

  upgrade)
    need_root upgrade "$@"
    task=${1:?which task?}
    check_task "$task"
    lock_task "$task"
    ! slot_of "$task" >/dev/null || die "stop '$task' first"
    pin_vm "$task"
    manifest_edit "$task" --argjson vm "$EVALBOX_VERSIONS" --arg r "$EVALBOX_RUNNERS" '.vm = $vm + {build: $r}'
    note "'$task' now uses the current VM build"
    ;;

  template)
    sub=${1:-list}
    [ $# -eq 0 ] || shift
    case "$sub" in
      add)
        need_user
        name=${1:?name the template} src=${2:?which directory?}
        check_name "$name"
        [ -d "$src" ] || die "$src is not a directory"
        allow=0
        [ "${3:-}" != --allow-secrets ] || allow=1
        scan_template "$src" "$allow"
        tmp=$(mktemp "$incoming/template.XXXXXX")
        trap 'rm -f "${tmp:?}"' EXIT
        # Reproducible, so the hash names the content.
        tar -C "$src" --sort=name --mtime=2000-01-01T00:00Z --owner=0 --group=0 --numeric-owner -cf "$tmp" .
        as_root _template_add "$name" "$tmp"
        ;;
      list)
        need_root template list
        for c in "$templates"/*/current; do
          [ ! -e "$c" ] || echo "$(basename "$(dirname "$c")") $(cat "$c")"
        done
        ;;
      *) die "template add|list" ;;
    esac
    ;;
  _template_add)
    need_root _template_add "$@"
    check_name "$1"
    hash=$(sha256sum "$2" | cut -d' ' -f1)
    mkdir -p "$templates/$1"
    install -m 0600 "$2" "$templates/$1/$hash.tar"
    echo "$hash" >"$templates/$1/current"
    echo "template '$1' is now $hash; existing tasks keep the version they started with"
    ;;

  provider)
    sub=${1:-list}
    [ $# -eq 0 ] || shift
    need_root provider "$sub" "$@"
    case "$sub" in
      add)
        id=${1:?which provider id, as opencode names it?}
        shift
        check_name "$id"
        kind='' url=''
        while [ $# -gt 0 ]; do
          case "$1" in
            --kind) kind=${2:?} && shift 2 ;;
            --url) url=${2:?} && shift 2 ;;
            *) die "unknown option $1" ;;
          esac
        done
        case "$kind" in openai | anthropic | google) ;; *) die "--kind is openai (Bearer key), anthropic (x-api-key) or google" ;; esac
        [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] \
          || die "--url is the API's https base address, e.g. https://api.openai.com/v1"
        read -r -s -p "API key (hidden): " key
        echo
        [ -n "$key" ] || die "no key given"
        (umask 077 && printf '%s' "$key" >"$providers/$id.key")
        provider_caddy "$id" "$kind" "$url" >"$providers/$id.caddy"
        chown root:evalbox-llm "$providers/$id.key" "$providers/$id.caddy"
        chmod 0440 "$providers/$id.key" "$providers/$id.caddy"
        ;;
      remove)
        id=${1:?which provider?}
        check_name "$id"
        rm -f "${providers:?}/${id:?}.key" "${providers:?}/${id:?}.caddy"
        ;;
      list)
        for f in "$providers"/*.caddy; do
          [ ! -e "$f" ] || echo "$(basename "$f" .caddy) $(sed -n '1s/^# //p' "$f")"
        done
        exit 0
        ;;
      *) die "provider add|list|remove" ;;
    esac
    # admin is off, so new settings need a restart, which cuts calls in flight.
    systemctl restart evalbox-llm.service
    for ((s = 1; s <= EVALBOX_SLOTS; s++)); do
      if slot_active "$s"; then push_config "$s" || note "slot $s will get this at its next start"; fi
    done
    ;;

  *) die "unknown command '$cmd' (evalbox help)" ;;
esac
