{ config, pkgs, lib, ... }:

{
  # ── sched-ext (scx) userspace scheduler — DISABLED, EEVDF for now ───────────
  # Disabled because pegasus crashed on game launches under it — a workaround,
  # not a verdict; the intent is to return. `scheduler` is deliberately left
  # set (inert while disabled) so the previously-running choice isn't lost.
  # With the service off the kernel simply runs its in-tree EEVDF default.
  services.scx-loader = {
    enable = false;
    config.default_sched = "scx_lavd";
  };

  # ── Memory pressure / swap ──────────────────────────────────────────────────
  # zram gives compressed in-RAM swap — far better than disk swap on a 64 GB box
  # for absorbing spikes (e.g. shader compilation, model loads). systemd-oomd
  # watches the user slices only: it kills a runaway desktop app, never a
  # build or system service (see DECISIONS.md, nix-daemon build limits).
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 90;
  };
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  # ── nix-daemon build limits ─────────────────────────────────────────────────
  # Compilers run in nix-daemon's cgroup, not under nixos-rebuild, so the limits
  # go here. batch, not idle: builds and the desktop split CPU by slice weight
  # either way, so idle would only starve builds behind other services. MemoryHigh
  # throttles rather than kills, so a switch never fails on it. See DECISIONS.md.
  nix.daemonCPUSchedPolicy = "batch";
  nix.daemonIOSchedClass = "idle";
  nix.settings = {
    max-jobs = 4;
    cores = 8;
  };
  systemd.services.nix-daemon.serviceConfig.MemoryHigh = "40G";

  # ananicy-cpp auto-applies nice/ioprio/cgroup rules per process (desktop
  # responsiveness under load). Rules: the nefelim4ag set the removed `ananicy`
  # package shipped — NOT CachyOS's, which idles nix-daemon (DECISIONS.md,
  # nix-daemon build limits).
  services.ananicy = {
    enable = true;
    package = pkgs.ananicy-cpp;
    rulesProvider = pkgs.runCommand "ananicy-rules-nefelim4ag" { } ''
      mkdir -p $out/etc
      cp -r ${pkgs.fetchFromGitHub {
        owner = "nefelim4ag";
        repo = "ananicy";
        rev = "1e2cc9a62ba3b6793e59da66aa0039f89e1ad49f";
        hash = "sha256-nHp47eYI36edka+cBMzayPHEflAzpgLx0VehhsyYpwI=";
      }}/ananicy.d $out/etc/ananicy.d
      chmod -R u+w $out/etc/ananicy.d
      # What upstream's Makefile never installed; ananicy-cpp would load these.
      rm -r $out/etc/ananicy.d/rules.broken $out/etc/ananicy.d/00-default/wine/README
    '';
  };

  services.fstrim.enable = true;

  # ── Never sleep ──────────────────────────────────────────────────────────────
  # pegasus runs Ollama and has LUKS remote-unlock wired up for headless/remote
  # access — an always-on workstation, not a laptop. enable = false symlinks
  # each target to /dev/null (confirmed via nixos/lib/systemd-unit-options.nix),
  # a real mask — blocks suspend from every trigger (idle timeout, power
  # button, KDE's own power-management GUI, a stray `systemctl suspend`), not
  # just whichever one you happened to test.
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # ── VM / kernel sysctls ─────────────────────────────────────────────────────
  # Modelled on the Garuda GNS performance-tweaks (used as a reference only — we
  # do NOT import garudaSystem). Tuned for a desktop with abundant RAM + zram.
  boot.kernel.sysctl = {
    # With zram doing the swapping, a high swappiness is desirable: prefer
    # compressing cold pages over evicting file cache.
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0; # zram is random-access; don't read-ahead swap pages
    "vm.vfs_cache_pressure" = 50;
    "vm.dirty_background_ratio" = 5;
    "vm.dirty_ratio" = 10;
    # Many games (and Proton/esync) need a high mmap count and fd limit.
    "vm.max_map_count" = 2147483642;
    "fs.file-max" = 2097152;
  };
}
