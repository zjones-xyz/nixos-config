# ─────────────────────────────────────────────────────────────────────────────
# Reference disko spec for lovelace-exp — NOT imported into the system closure,
# same as pegasus's (hosts/pegasus/DECISIONS.md explains why).
# ─────────────────────────────────────────────────────────────────────────────
# At install time, set `device` from `ls -l /dev/disk/by-id/ | grep ata` —
# disko wipes whatever it points at — then:
#   nix run github:nix-community/disko -- --mode disko ./hosts/lovelace-exp/disko.nix
{
  disko.devices = {
    disk.main = {
      type = "disk";
      # 120 GB SATA SSD. Full by-id path at install (a .nix device match keeps
      # the full serial — CLAUDE.md § Serial numbers).
      device = "/dev/disk/by-id/ata-REPLACE_AT_INSTALL";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "fmask=0077" "dmask=0077" ];
            };
          };
          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "cryptroot";
              settings.allowDiscards = true;
              content = {
                type = "btrfs";
                extraArgs = [ "-f" ];
                subvolumes = {
                  "@" = { mountpoint = "/"; mountOptions = [ "compress=zstd" "noatime" ]; };
                  "@home" = { mountpoint = "/home"; mountOptions = [ "compress=zstd" "noatime" ]; };
                  "@nix" = { mountpoint = "/nix"; mountOptions = [ "compress=zstd" "noatime" ]; };
                  "@snapshots" = { mountpoint = "/.snapshots"; mountOptions = [ "compress=zstd" "noatime" ]; };
                };
              };
            };
          };
        };
      };
    };
  };
}
