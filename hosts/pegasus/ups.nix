# ── pegasus — clean shutdown before the desk UPS runs out ─────────────────────
# NUT in standalone mode: the desk UPS (APC, 051d:*) is on pegasus's own USB and
# nothing else listens. Not modules/nixos/nut.nix, which is hopper's server for
# another UPS. Reasoning: DECISIONS.md, "Desk UPS". Checks: MANUAL-STEPS.md §#304.
{ pkgs, ... }:

let
  passwordFile = "/var/lib/nut-password/upsmon";
in
{
  power.ups = {
    enable = true;
    mode = "standalone";

    ups.desk = {
      driver = "usbhid-ups";
      port = "auto";
      description = "Desk UPS (APC Back-UPS Pro BX1500M)";
      # The UPS's own low-battery flag comes late and is known to misfire on some
      # APC BX units. Ignore it: low means under 30% charge or 3 minutes left.
      directives = [
        "vendorid = 051d"
        "ignorelb"
        "override.battery.charge.low = 30"
        "override.battery.runtime.low = 180"
      ];
    };

    upsd.listen = [ { address = "127.0.0.1"; } ];

    users.upsmon = {
      inherit passwordFile;
      upsmon = "primary";
    };

    upsmon = {
      monitor.desk = {
        system = "desk@localhost";
        user = "upsmon";
        type = "primary";
      };
      # null = never tell the UPS to cut its outlets after the shutdown; other
      # desk gear may be on it, and pegasus stops at the LUKS prompt anyway.
      settings.POWERDOWNFLAG = null;
    };
  };

  # ── upsd password ───────────────────────────────────────────────────────────
  # upsd insists on one, but only this host's upsmon ever uses it, over loopback.
  # Generated once and kept, so both daemons always read the same value.
  systemd.services.nut-password = {
    description = "Generate the local NUT password";
    requiredBy = [ "upsd.service" "upsmon.service" ];
    before = [ "upsd.service" "upsmon.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "nut-password";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''
      [ -s ${passwordFile} ] || ${pkgs.openssl}/bin/openssl rand -hex 24 > ${passwordFile}
    '';
  };
}
