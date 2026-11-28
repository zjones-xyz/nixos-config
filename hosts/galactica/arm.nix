{
  config,
  pkgs,
  lib,
  ...
}:

# Automatic Ripping Machine — rips whatever disc goes into the BD-ROM
# (https://github.com/automatic-ripping-machine/automatic-ripping-machine).
# No nixpkgs module, hence a container; served at autoripper.{internal,zjones.dev}.
# Rips land in `tank/arm`, the Unraid `arm` share re-homed: Regenerable, since
# a rip can be redone from the disc (SHARES.md). Owner steps: MANUAL-STEPS.md §#272.

let
  image = "automaticrippingmachine/automatic-ripping-machine:2.25.0";
  appDir = "/tank/appdata/arm"; # job DB, MakeMKV/HandBrake state, arm.yaml, logs
  mediaDir = "/tank/arm"; # media/{raw,transcode,completed}, music
  port = 3027; # next free loopback slot after memos.nix's 3026
  uid = toString config.users.users.z.uid;
  gid = toString config.users.groups.${config.users.users.z.group}.gid;
  armYaml = "${appDir}/config/arm.yaml";

  # Keys Nix owns in arm.yaml; ARM keeps every other key. SKIP_TRANSCODE:
  # no GPU here, so keep MakeMKV's remux rather than an hours-long CPU encode.
  managedKeys = {
    RIPMETHOD = "mkv"; # SKIP_TRANSCODE only works with mkv
    SKIP_TRANSCODE = true;
    METADATA_PROVIDER = "omdb"; # movies and shows; TMDB is movies only
  };

  # tank's datasets use native ZFS mounts, which systemd has no .mount units
  # for, so RequiresMountsFor can't see them; check the mountpoints directly.
  requireTankMounts = pkgs.writeShellScript "arm-require-tank-mounts" ''
    for m in /tank/appdata ${mediaDir}; do
      ${lib.getExe' pkgs.util-linux "mountpoint"} -q "$m" \
        || { echo "$m is not mounted; refusing to start ARM on the root disk" >&2; exit 1; }
    done
  '';

  # Runs after start, not before: on a fresh appDir ARM only writes arm.yaml
  # once it is up. The ripper reads the file anew for each disc.
  setManagedKeys = pkgs.writeShellScript "arm-set-managed-keys" ''
    set -euo pipefail
    for _ in $(seq 60); do [ -f ${armYaml} ] && break; sleep 2; done
    [ -f ${armYaml} ] || { echo "ARM never wrote ${armYaml}" >&2; exit 1; }
    OMDB_API_KEY=$(cat ${config.sops.secrets."arm/omdbApiKey".path}) \
      ${lib.getExe pkgs.yq-go} -i \
      '. *= ${builtins.toJSON managedKeys} | .OMDB_API_KEY = strenv(OMDB_API_KEY)' \
      ${armYaml}
    chown ${uid}:${gid} ${armYaml} # yq -i replaces the file, as root
  '';
in
{
  sops.secrets."arm/omdbApiKey" = { };
  # MakeMKV drives the BD-ROM through its SCSI-generic node (/dev/sg*), not
  # /dev/sr0, so `sg` is loaded explicitly.
  boot.kernelModules = [ "sg" ];

  # `d` also re-owns an existing directory, so this chowns the fresh dataset
  # to the uid ARM runs as — ARM refuses to start on volumes it can't write.
  systemd.tmpfiles.rules = [
    "d ${appDir} 0750 ${uid} ${gid} - -"
    "d ${appDir}/home 0750 ${uid} ${gid} - -"
    "d ${appDir}/config 0750 ${uid} ${gid} - -"
    "d ${appDir}/logs 0750 ${uid} ${gid} - -"
    "d ${mediaDir} 0755 ${uid} ${gid} - -"
    "d ${mediaDir}/media 0755 ${uid} ${gid} - -"
    "d ${mediaDir}/music 0755 ${uid} ${gid} - -"
  ];

  # Fail closed if tank didn't import: never rip onto the root disk.
  systemd.services.docker-arm = {
    requires = [ "zfs-mount.service" ];
    after = [ "zfs-mount.service" ];
    serviceConfig.ExecStartPre = lib.mkBefore [ "${requireTankMounts}" ];
    # Re-applied on every start, so a hand edit to these keys doesn't stick.
    serviceConfig.ExecStartPost = [ "${setManagedKeys}" ];
  };

  virtualisation.oci-containers.containers.arm = {
    inherit image;
    environment = {
      ARM_UID = uid;
      ARM_GID = gid;
      TZ = config.time.timeZone;
    };
    volumes = [
      "${appDir}/home:/home/arm"
      "${appDir}/config:/etc/arm/config"
      "${appDir}/logs:/home/arm/logs"
      "${mediaDir}/media:/home/arm/media"
      "${mediaDir}/music:/home/arm/music"
    ];
    ports = [ "127.0.0.1:${toString port}:8080" ];
    # ── Privileged, deliberately ──
    # The container runs its own udev to catch disc insertion and mounts the
    # disc itself; upstream's only supported shape. It sees every host device
    # at container start, so a drive attached later (USB) needs a restart.
    extraOptions = [ "--privileged" ];
  };

  # No tsdproxy node, unlike memos.nix: ripping means standing at the drive.
  services.traefik.dynamicConfigOptions.http = {
    routers = {
      autoripper = {
        rule = "Host(`autoripper.internal`)";
        entrypoints = [ "websecure" ];
        tls = { };
        service = "autoripper-svc";
      };
      "autoripper-dev" = {
        rule = "Host(`autoripper.zjones.dev`)";
        entrypoints = [ "websecure" ];
        tls.certResolver = "letsencrypt";
        service = "autoripper-svc";
      };
    };
    services.autoripper-svc.loadBalancer.servers = [ { url = "http://127.0.0.1:${toString port}"; } ];
  };
}
