# ── pegasus — "Spinner" (h-P2NJ): logs + Steam depot disk ─────────────────────
# WD Blue 1 TB, whole-disk LUKS2 → btrfs, label `spinner`. Rationale, failure
# modes and the one-off setup: DECISIONS.md "Spinner", MANUAL-STEPS.md §#303.
_:

let
  luksUuid = "c0396944-0704-43c2-aa01-e718145ff2cc";
  # nofail: a missing/locked Spinner must never block boot. The device timeout
  # stops a dead disk costing the default 90 s per mount.
  common = [ "compress=zstd" "noatime" "nofail" "x-systemd.device-timeout=10s" ];
in
{
  # Stage-2 crypttab, not boot.initrd.luks: the keyfile sits on the already
  # unlocked root, never in the initrd on the unencrypted ESP.
  environment.etc.crypttab.text = ''
    spinner UUID=${luksUuid} /etc/secrets/spinner.key luks,nofail,x-systemd.device-timeout=10s
  '';

  # A mount unit, not fileSystems: NixOS marks /var/log x-initrd.mount, which
  # would try to mount it in the initrd, before this disk is unlocked.
  # The 10 s device timeout comes from the steam entry's fstab option below
  # (the generator puts it on the shared mapper device unit).
  systemd.mounts = [{
    what = "/dev/mapper/spinner";
    where = "/var/log";
    type = "btrfs";
    options = "subvol=@logs,compress=zstd,noatime";
    wantedBy = [ "local-fs.target" ];
    before = [ "local-fs.target" ];
  }];

  fileSystems."/mnt/spinner/steam" = {
    device = "/dev/mapper/spinner";
    fsType = "btrfs";
    options = [ "subvol=@steam" ] ++ common;
  };
}
