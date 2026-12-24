# Runs inside the VM, as `dev`. Called over SSH by evalbox on the host, and
# once per disk by evalbox-provision.service.
work=/task/home/work
state=/task/state

die() {
  echo "evalbox-guest: $*" >&2
  exit 1
}

# import_repo <dest> <branch or -> <sha> <url> <bundle> [--force]
import_repo() {
  local dest=$1 branch=$2 sha=$3 url=$4 bundle=$5 dir force=()
  [ -z "${6:-}" ] || force=("$6")
  dir=$work/$dest
  [ ! -d "$dir/.git" ] || die "$dest is already a git repo"
  mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" remote add origin "$url"
  # Remote-tracking refs, as a normal clone would have.
  git -C "$dir" fetch -q "$bundle" \
    '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*' '+refs/evalbox/*:refs/evalbox/*'
  if [ "$branch" = - ]; then
    git -C "$dir" -c advice.detachedHead=false checkout -q "${force[@]}" --detach "$sha"
  else
    git -C "$dir" checkout -q "${force[@]}" -B "$branch" "$sha"
    git -C "$dir" config "branch.$branch.remote" origin
    git -C "$dir" config "branch.$branch.merge" "refs/heads/$branch"
  fi
  [ "$(git -C "$dir" rev-parse HEAD)" = "$sha" ] || die "$dest: checked out the wrong commit"
}

cmd=${1:-}
[ $# -eq 0 ] || shift
case "$cmd" in
  provision)
    cp -rL --update=none --no-preserve=mode "$EVALBOX_SKEL/." /task/home/
    if [ "$(jq -r '.herdrPlugin' /task/seed/manifest.json)" = true ]; then
      mkdir -p /task/home/.config/opencode
      herdr integration install opencode >/dev/null || echo "herdr plugin not installed" >&2
    fi
    : >"$state/initial"
    while IFS=$'\t' read -r dest branch sha url bundle; do
      # Only left over if the VM died part-way through this step last time.
      rm -rf "${work:?}/${dest:?}/.git"
      import_repo "$dest" "$branch" "$sha" "$url" "/task/seed/$bundle" --force
      printf '%s\t%s\n' "$dest" "$(git -C "$work/$dest" rev-parse HEAD)" >>"$state/initial"
    done < <(jq -r '.repos[] | [.dest, .branch, .sha, .url, .bundle] | @tsv' /task/seed/manifest.json)
    touch "$state/provisioned"
    ;;

  # Written by provision; the host compares it with its own record.
  initial)
    [ -e "$state/provisioned" ] || die "setting up this disk failed: journalctl -u evalbox-provision"
    cat "$state/initial"
    ;;

  load)
    [ $# -eq 4 ] || die "usage: load <dest> <branch|-> <sha> <url>"
    tmp=$(mktemp /tmp/bundle.XXXXXX)
    existed=0
    [ ! -e "$work/$1" ] || existed=1
    ok=0
    # A half-imported repo would block a retry. Files that were there first stay.
    cleanup() {
      rm -f "$tmp"
      [ "$ok" = 1 ] && return
      rm -rf "${work:?}/${1:?}/.git"
      [ "$existed" = 1 ] || rm -rf "${work:?}/${1:?}"
    }
    [ ! -d "$work/$1/.git" ] || die "$1 is already a git repo"
    # shellcheck disable=SC2064 # expand $1 now
    trap "cleanup $(printf %q "$1")" EXIT
    cat >"$tmp"
    import_repo "$1" "$2" "$3" "$4" "$tmp"
    ok=1
    git -C "$work/$1" rev-parse HEAD
    ;;

  # Newer commits only: working tree and local branches stay as they are.
  update)
    [ $# -eq 1 ] || die "usage: update <dest>"
    tmp=$(mktemp /tmp/bundle.XXXXXX)
    trap 'rm -f "$tmp"' EXIT
    cat >"$tmp"
    git -C "$work/$1" fetch -q "$tmp" \
      '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*' '+refs/evalbox/*:refs/evalbox/*'
    ;;

  # export <zip|tar.gz> <git|no-git> [exclude…]; manifest on stdin, archive on stdout
  export)
    [ $# -ge 2 ] || die "usage: export <zip|tar.gz> <git|no-git> [exclude…]"
    format=$1 git=$2
    shift 2
    [ "$git" = git ] || set -- .git "$@"
    tmp=$(mktemp -d /tmp/export.XXXXXX)
    # sudo throughout: Docker leaves root-owned files behind.
    trap 'sudo rm -rf "${tmp:?}"' EXIT
    cat >"$tmp/EVALBOX-MANIFEST.json"
    cd "$work" || exit
    case "$format" in
      zip)
        excludes=()
        for p in "$@"; do excludes+=("$p" "$p/*" "*/$p" "*/$p/*"); done
        # Made on disk, not streamed: macOS mishandles streamed zips.
        # An empty tree is zip's exit 12, and still a valid export.
        sudo zip -q -y -r "$tmp/out" . ${excludes[@]+-x "${excludes[@]}"} >&2 || [ $? -eq 12 ]
        (cd "$tmp" && sudo zip -q out.zip EVALBOX-MANIFEST.json >&2)
        sudo cat "$tmp/out.zip"
        ;;
      tar.gz)
        excludes=()
        for p in "$@"; do excludes+=("--exclude=$p"); done
        sudo tar -czf "$tmp/out.tar.gz" "${excludes[@]}" -C "$work" . -C "$tmp" EVALBOX-MANIFEST.json
        sudo cat "$tmp/out.tar.gz"
        ;;
      *) die "unknown format $format" ;;
    esac
    ;;

  code)
    if [ ! -s "$state/code.env" ]; then
      (umask 077 && echo "PASSWORD=$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')" >"$state/code.env")
    fi
    sudo systemctl start evalbox-code
    for _ in {1..60}; do
      ! (exec 3<>/dev/tcp/127.0.0.1/8443) 2>/dev/null || break
      sleep 0.5
    done
    sed -n 's/^PASSWORD=//p' "$state/code.env"
    ;;

  *) die "unknown command '$cmd'" ;;
esac
