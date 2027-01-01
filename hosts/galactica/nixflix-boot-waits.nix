{ config, pkgs, lib, ... }:

# Hold nixflix's setup jobs until what they test against is up.
#
# Saving an indexer or an ntfy entry makes the app test it, and the job fails
# if the test does. At boot the jobs can beat DNS, or ntfy on memory-alpha.
# DECISIONS.md §10.

let
  # Gives up after 2 min and lets the job try, so it can't hang a boot.
  # ⚠ No RemainAfterExit: a later start of a job has to wait again.
  waitFor = what: runtimeInputs: probe: {
    description = "Wait for ${what} before nixflix's setup jobs";
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      ExecStart = lib.getExe (
        pkgs.writeShellApplication {
          name = "nixflix-wait";
          runtimeInputs = [ pkgs.coreutils ] ++ runtimeInputs;
          text = ''
            deadline=$((SECONDS + 120))
            until ${probe} > /dev/null 2>&1; do
              if ((SECONDS >= deadline)); then
                echo "${what} still isn't up after 2 min; carrying on" >&2
                exit 0
              fi
              sleep 2
            done
          '';
        }
      );
    };
  };

  # `wants`, not `requires`: the wait is best effort.
  after = unit: {
    wants = [ unit ];
    after = [ unit ];
  };

  ntfyUrl = config.nixflix.notif.ntfy.serverUrl;
in
{
  systemd.services = {
    nixflix-wait-dns = waitFor "DNS" [ pkgs.getent ] "timeout 5 getent ahosts example.com";
    nixflix-wait-ntfy = waitFor "ntfy" [ pkgs.curl ] "curl -fsS -m 5 ${ntfyUrl}/v1/health";

    prowlarr-indexers = after "nixflix-wait-dns.service";
  }
  // lib.genAttrs (map (arr: "${arr}-notifications") [
    "sonarr"
    "sonarr-anime"
    "radarr"
    "lidarr"
    "prowlarr"
  ]) (_: after "nixflix-wait-ntfy.service");
}
