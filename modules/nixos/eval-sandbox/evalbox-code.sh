# evalbox-code <task> [--desktop] — VS Code on a task, from pegasus or serenity.
# Goes only through `ssh eval-<task>`, so it needs nothing else from pegasus.
die() {
  echo "evalbox: $*" >&2
  exit 1
}

task=${1:-}
[[ "$task" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] || die "usage: evalbox code <task> [--desktop]"
host=eval-$task
state=${XDG_DATA_HOME:-$HOME/.local/share}/evalbox

first_of() {
  local c
  for c in "$@"; do
    if command -v "$c" >/dev/null 2>&1; then
      echo "$c"
      return 0
    fi
  done
  return 1
}

if [ "${2:-}" = --desktop ]; then
  # Remote-SSH trusts the far side: a hostile VM could run code as you here.
  # A separate data folder at least keeps your sign-ins away from it.
  editor=$(first_of code "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code") \
    || die "VS Code isn't installed"
  echo "evalbox: Remote-SSH lets the VM reach back into this editor. Use the browser mode for code you don't trust." >&2
  mkdir -p "$state/vscode/User"
  cat >"$state/vscode/User/settings.json" <<JSON
{
  "remote.SSH.localServerDownload": "always",
  "remote.SSH.enableAgentForwarding": false,
  "remote.SSH.remotePlatform": { "$host": "linux" },
  "remote.autoForwardPorts": false,
  "github.gitAuthentication": false,
  "git.terminalAuthentication": false,
  "telemetry.telemetryLevel": "off"
}
JSON
  args=(--user-data-dir "$state/vscode" --extensions-dir "$state/vscode-extensions")
  "$editor" "${args[@]}" --install-extension ms-vscode-remote.remote-ssh >/dev/null
  exec "$editor" "${args[@]}" --sync off \
    --folder-uri "vscode-remote://ssh-remote+$host/task/home/work"
fi
[ $# -eq 1 ] || die "unknown option $2"

browser=$(first_of google-chrome-stable chromium vivaldi \
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  /Applications/Opera.app/Contents/MacOS/Opera) || die "no Chromium-based browser found"

token=$(ssh "$host" evalbox-guest code)
[[ "$token" =~ ^[A-Za-z0-9]+$ ]] || die "VS Code did not start in the VM"

tmp=$(mktemp -d)
tunnel=
# shellcheck disable=SC2329 # called by the trap
cleanup() {
  [ -z "$tunnel" ] || kill "$tunnel" 2>/dev/null || true
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

port=
for _ in 1 2 3 4 5; do
  try=$((20000 + RANDOM % 20000))
  ssh -N -o ExitOnForwardFailure=yes -o ControlPath=none \
    -L "127.0.0.1:$try:127.0.0.1:8443" "$host" &
  tunnel=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.5
    kill -0 "$tunnel" 2>/dev/null || break
    if (exec 3<>"/dev/tcp/127.0.0.1/$try") 2>/dev/null; then
      port=$try
      break 2
    fi
  done
  kill "$tunnel" 2>/dev/null || true
done
[ -n "$port" ] || die "could not open a tunnel to $host"

echo "evalbox: close the browser window to end." >&2

# The page's scripts come from the VM, and an ordinary browser would give them
# the internet, the LAN and every localhost service here (Ollama trusts any
# localhost page). So: a throwaway profile whose proxy is a dead port, with
# this one tunnel as the exception. VS Code loads its preview panes from
# Microsoft's static file host, so that is allowed too. <-loopback> removes
# Chromium's built-in localhost exception. WebRTC ignores proxies, hence the preference;
# the similar --force-webrtc-… switch looks right but has no effect.
mkdir -p "$tmp/profile/Default"
echo '{"webrtc":{"ip_handling_policy":"disable_non_proxied_udp"}}' >"$tmp/profile/Default/Preferences"
"$browser" \
  --user-data-dir="$tmp/profile" \
  --no-first-run --no-default-browser-check --disable-extensions --disable-sync \
  --disable-background-networking --disable-quic \
  --proxy-server=http://127.0.0.1:9 \
  --proxy-bypass-list="<-loopback>;127.0.0.1:$port;https://*.vscode-cdn.net" \
  --webrtc-ip-handling-policy=disable_non_proxied_udp \
  --app="http://127.0.0.1:$port/?tkn=$token&folder=/task/home/work" >"$tmp/browser.log" 2>&1 || {
  tail -n 5 "$tmp/browser.log" >&2
  die "the browser stopped with an error"
}
