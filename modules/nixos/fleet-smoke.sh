# fleet-smoke: post-switch checks. Prints PASS/FAIL/SKIP per check and exits
# non-zero if anything failed. Usage: `ssh <host> fleet-smoke`.
#
# modules/nixos/fleet-smoke.nix prepends the SMOKE_* settings; an empty one
# turns its check off. Runs as root (it re-execs under sudo) and drops to
# SMOKE_USER with runuser for that user's session. docs/POST-SWITCH-CHECKS.md
# lists what is still checked by hand.
# `set -euo pipefail` comes from writeShellApplication.

if [ "$EUID" -ne 0 ]; then
  exec sudo "$0" "$@"
fi

# Tools the session already has (nvidia-smi, qt6ct) come from the system and
# user profiles, after the pinned runtimeInputs.
PATH="$PATH:/run/current-system/sw/bin"

failures=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; }

curl_json() { curl -sf --max-time 15 "$@"; }

# ── System ───────────────────────────────────────────────────────────────────
check_system_units() {
  local failed
  failed=$(systemctl --failed --no-legend --plain | awk '{ print $1 }' | tr '\n' ' ')
  if [ -z "$failed" ]; then
    pass "system units: none failed"
  else
    fail "system units failed: $failed"
  fi
}

# ── Traefik: every router enabled, every plain Host() rule answers ───────────
# A 4xx is fine (auth walls); 000 (no answer) and 5xx (backend down) are not.
check_traefik() {
  local api="$SMOKE_TRAEFIK_API_HOST" routers disabled hosts host code bad="" n=0
  if ! routers=$(curl_json -k --resolve "$api:443:127.0.0.1" "https://$api/api/http/routers?per_page=1000"); then
    fail "traefik: API at https://$api/ not answering"
    return
  fi
  disabled=$(jq -r '.[] | select(.status != "enabled") | .name' <<<"$routers" | tr '\n' ' ')
  [ -z "$disabled" ] || fail "traefik: routers not enabled: $disabled"

  hosts=$(jq -r '.[] | select(.status == "enabled" and ((.entryPoints // []) | index("websecure")))
    | .rule | capture("^Host\\(`(?<h>[^`]+)`\\)$")? | .h' <<<"$routers" | sort -u)
  for host in $hosts; do
    n=$((n + 1))
    code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 \
      --resolve "$host:443:127.0.0.1" "https://$host/") || code=000
    if [ "$code" = 000 ] || [ "$code" -ge 500 ]; then
      bad="$bad $host($code)"
    fi
  done
  if [ -n "$bad" ]; then
    fail "traefik: hosts not answering:$bad"
  else
    pass "traefik: $n hosts answer"
  fi
}

# ── FlareSolverr and Prowlarr's own indexer test ─────────────────────────────
# testall is the "Test All" button: it exercises FlareSolverr for the indexers
# tagged to use it. It answers 400 when any indexer fails, so no -f here.
check_flaresolverr() {
  if curl_json "$SMOKE_FLARESOLVERR_URL/" | jq -e '.msg | test("ready"; "i")' >/dev/null 2>&1; then
    pass "flaresolverr: ready"
  else
    fail "flaresolverr: not ready at $SMOKE_FLARESOLVERR_URL"
  fi
}

check_prowlarr() {
  local key indexers results bad
  key=$(<"$SMOKE_PROWLARR_KEY_FILE")
  if ! indexers=$(curl_json -H "X-Api-Key: $key" "$SMOKE_PROWLARR_URL/api/v1/indexer"); then
    fail "prowlarr: API not answering at $SMOKE_PROWLARR_URL"
    return
  fi
  results=$(curl -s --max-time 180 -X POST -H "X-Api-Key: $key" \
    "$SMOKE_PROWLARR_URL/api/v1/indexer/testall") || results=""
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$results"; then
    fail "prowlarr: indexer test returned no results"
    return
  fi
  bad=$(jq -r --argjson idx "$indexers" '.[] | select(.isValid | not) | .id as $i
    | (first($idx[] | select(.id == $i) | .name) // ($i | tostring))' <<<"$results" | tr '\n' ' ')
  if [ -n "$bad" ]; then
    fail "prowlarr: indexers failing their test: $bad"
  else
    pass "prowlarr: all $(jq length <<<"$results") indexers pass their test"
  fi
}

# ── Ollama: answers, and on a GPU host actually loads onto the GPU ───────────
# Uses a model that is already loaded, else the smallest pulled one, for one
# token; keep_alive 1m so it does not sit in VRAM.
check_ollama() {
  local url="$SMOKE_OLLAMA_URL" tags model body vram
  if ! tags=$(curl_json "$url/api/tags"); then
    fail "ollama: not answering at $url"
    return
  fi
  if [ -n "$SMOKE_OLLAMA_GPU" ]; then
    if nvidia-smi -L >/dev/null 2>&1; then pass "nvidia: driver answers"; else fail "nvidia: nvidia-smi failed"; fi
  fi
  model=$(curl_json "$url/api/ps" | jq -r '.models[0].name // empty') || model=""
  [ -n "$model" ] || model=$(jq -r '.models | sort_by(.size) | .[0].name // empty' <<<"$tags")
  if [ -z "$model" ]; then
    skip "ollama: answers, but no models are pulled to test with"
    return
  fi
  body=$(jq -nc --arg m "$model" \
    '{model: $m, prompt: "Say OK.", stream: false, keep_alive: "1m", options: {num_predict: 1}}')
  if ! curl -sf --max-time 300 -d "$body" "$url/api/generate" >/dev/null; then
    fail "ollama: $model did not answer a prompt"
    return
  fi
  if [ -z "$SMOKE_OLLAMA_GPU" ]; then
    pass "ollama: $model answers"
    return
  fi
  vram=$(curl_json "$url/api/ps" | jq --arg m "$model" '[.models[] | select(.name == $m) | .size_vram][0] // 0')
  if [ "${vram:-0}" -gt 0 ]; then
    pass "ollama: $model answers from the GPU"
  else
    fail "ollama: $model answered but loaded on the CPU, not the GPU"
  fi
}

# ── The graphical user's session ─────────────────────────────────────────────
user_env=()
as_user() { runuser -u "$SMOKE_USER" -- env "${user_env[@]}" "$@"; }

# Captured, not piped into grep -q: under pipefail an early grep exit can
# SIGPIPE the producer and turn a match into a failure.
bus_has_owner() {
  [ "$(as_user busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus NameHasOwner s "$1" 2>/dev/null)" = "b true" ]
}
bus_owner_pid() {
  as_user busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus GetConnectionUnixProcessID s "$1" 2>/dev/null | awk '{ print $2 }'
}
pid_in_unit() { [ -n "$1" ] && grep -q "/$2\$" "/proc/$1/cgroup" 2>/dev/null; }

user_unit_active() {
  if as_user systemctl --user is-active --quiet "$1"; then
    pass "$1: active"
  else
    fail "$1: $(as_user systemctl --user is-active "$1" || true)"
  fi
}

check_user_units() {
  local failed
  failed=$(as_user systemctl --user --failed --no-legend --plain | awk '{ print $1 }' | tr '\n' ' ')
  if [ -z "$failed" ]; then
    pass "user units ($SMOKE_USER): none failed"
  else
    fail "user units failed ($SMOKE_USER): $failed"
  fi
}

# Dux Shell: bar process, notifications, tray, and the patched qt.sh.
check_dux_shell() {
  local pid shown="" tmp conf expected ok=""
  user_unit_active dms.service

  pid=$(bus_owner_pid org.freedesktop.Notifications)
  if pid_in_unit "$pid" dms.service; then
    pass "notifications: owned by Dux Shell"
  else
    fail "notifications: org.freedesktop.Notifications not owned by dms.service"
  fi

  if bus_has_owner org.kde.StatusNotifierWatcher; then
    pass "tray: StatusNotifierWatcher present"
  else
    fail "tray: no StatusNotifierWatcher on the session bus"
  fi

  as_user notify-send -a fleet-smoke -t 4000 "fleet-smoke" "Notification check; safe to ignore" || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if as_user niri msg --json layers \
      | jq -e 'any(.[]; .namespace == "dms:notification-popup")' >/dev/null 2>&1; then
      shown=1
      break
    fi
    sleep 0.5
  done
  if [ -n "$shown" ]; then
    pass "notifications: a test popup appeared"
  else
    fail "notifications: no dms:notification-popup layer appeared (do not disturb on?)"
  fi

  # qt.sh as "apply colours to Qt" runs it, in a scratch home. The patch in
  # desktop-niri.nix points color_scheme_path at the matugen output beside
  # each qt*ct.conf; upstream's points at ~/.local/share/color-schemes.
  tmp=$(mktemp -d)
  mkdir -p "$tmp/.config" "$tmp/.local/share/color-schemes"
  touch "$tmp/.local/share/color-schemes/DankMatugen.colors"
  if PATH="$PATH:/etc/profiles/per-user/$SMOKE_USER/bin" bash "$SMOKE_DMS_QT_SH" "$tmp/.config" >/dev/null 2>&1; then
    ok=1
    for conf in "$tmp"/.config/qt5ct/qt5ct.conf "$tmp"/.config/qt6ct/qt6ct.conf; do
      [ -f "$conf" ] || continue
      expected="color_scheme_path=$(dirname "$conf")/colors/matugen.conf"
      grep -qxF "$expected" "$conf" || ok=""
    done
  fi
  rm -rf "$tmp"
  if [ -n "$ok" ]; then
    pass "apply colours to Qt: qt.sh writes the patched color_scheme_path"
  else
    fail "apply colours to Qt: qt.sh failed or the desktop-niri.nix patch is gone"
  fi
}

# Dux Files: running, opens folders, and answers "show in folder".
check_dux_files() {
  local default pid cmd
  user_unit_active dfiles.service

  default=$(as_user xdg-mime query default inode/directory 2>/dev/null) || default=""
  if [ "$default" = "$SMOKE_DUX_FILES_DESKTOP" ]; then
    pass "folders: open in Dux Files"
  else
    fail "folders: inode/directory opens with '${default:-nothing}', not $SMOKE_DUX_FILES_DESKTOP"
  fi

  # Ping starts it through D-Bus activation, as an app's "show in folder"
  # would. The owner is either the dfiles.service daemon or `dfiles run
  # --dbus-activated` from the activation file; both run from the package.
  as_user busctl --user call org.freedesktop.FileManager1 /org/freedesktop/FileManager1 \
    org.freedesktop.DBus.Peer Ping >/dev/null 2>&1 || true
  pid=$(bus_owner_pid org.freedesktop.FileManager1)
  cmd=$( { [ -n "$pid" ] && readlink "/proc/$pid/exe" && tr '\0' ' ' <"/proc/$pid/cmdline"; } 2>/dev/null || true)
  if pid_in_unit "$pid" dfiles.service || [[ "$cmd" == *"$SMOKE_DUX_FILES_PKG"* ]]; then
    pass "show in folder: FileManager1 is Dux Files"
  else
    fail "show in folder: FileManager1 owned by '${cmd:-nobody}'"
  fi
}

check_hushmic() {
  local sources
  user_unit_active hushmic.service
  sources=$(as_user pactl list short sources 2>/dev/null) || sources=""
  if grep -qi hushmic <<<"$sources"; then
    pass "hushmic: virtual mic present"
  else
    fail "hushmic: no HushMic source in PipeWire"
  fi
}

check_user_session() {
  local uid run sock
  uid=$(id -u "$SMOKE_USER")
  run="/run/user/$uid"
  if [ ! -S "$run/bus" ]; then
    skip "$SMOKE_USER: not logged in; session checks skipped"
    return
  fi
  user_env=(HOME="$(getent passwd "$SMOKE_USER" | cut -d: -f6)" XDG_RUNTIME_DIR="$run"
    DBUS_SESSION_BUS_ADDRESS="unix:path=$run/bus"
    PATH="$PATH:/etc/profiles/per-user/$SMOKE_USER/bin")
  check_user_units

  if ! as_user systemctl --user is-active --quiet graphical-session.target; then
    skip "$SMOKE_USER: no graphical session; desktop checks skipped"
    return
  fi
  [ -z "$SMOKE_DUX_FILES_PKG" ] || check_dux_files
  [ -z "$SMOKE_HUSHMIC" ] || check_hushmic

  if [ -n "$SMOKE_DMS_QT_SH" ]; then
    sock=$(find "$run" -maxdepth 1 -name 'niri.*.sock' -print -quit)
    if [ -z "$sock" ]; then
      skip "Dux Shell: the session is not niri; shell checks skipped"
    else
      user_env+=(NIRI_SOCKET="$sock")
      check_dux_shell
    fi
  fi
}

# ── Run ──────────────────────────────────────────────────────────────────────
echo "fleet-smoke on $(uname -n), $(readlink /run/current-system)"
check_system_units
[ -z "$SMOKE_TRAEFIK_API_HOST" ] || check_traefik
[ -z "$SMOKE_FLARESOLVERR_URL" ] || check_flaresolverr
[ -z "$SMOKE_PROWLARR_URL" ] || check_prowlarr
[ -z "$SMOKE_OLLAMA_URL" ] || check_ollama
[ -z "$SMOKE_USER" ] || check_user_session

if [ -n "$SMOKE_DMS_QT_SH" ]; then
  echo "By hand: lock and unlock; the bar and Qt colours look right."
fi
if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed."
  exit 1
fi
echo "All checks passed."
