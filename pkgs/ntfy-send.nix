{ writeShellApplication, curl, util-linux }:

# Fire-and-forget ntfy publish for alert hooks (smartd today, NUT's upsmon
# later): `ntfy-send URL TITLE [PRIORITY] [TAGS] < body`. A failure is logged
# to the journal under `ntfy-send` and the exit status is always 0, so the
# caller's daemon never sees a failed alert as its own error.
writeShellApplication {
  name = "ntfy-send";
  runtimeInputs = [ curl util-linux ];
  text = ''
    if [ $# -lt 2 ]; then
      echo "usage: ntfy-send URL TITLE [PRIORITY] [TAGS] < body" >&2
      exit 0
    fi
    curl -fsS --max-time 20 --retry 3 -o /dev/null \
      -H "Title: $2" -H "Priority: ''${3:-default}" -H "Tags: ''${4:-}" \
      --data-binary @- "$1" 2>&1 \
      | logger -t ntfy-send -p daemon.err || true
    exit 0
  '';
}
