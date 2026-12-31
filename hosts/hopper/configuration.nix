{ config, pkgs, lib, ... }:

{
  imports = [
    ../../modules/nixos/common.nix
    ../../modules/nixos/rpi-common.nix
    ../../modules/nixos/tailscale.nix
    ../../modules/nixos/dns.nix
    ../../modules/nixos/nut.nix
    ../../modules/nixos/beszel.nix
    ../../modules/nixos/uptime-kuma.nix
    ../../modules/nixos/ntfy.nix
    ../../modules/nixos/homepage.nix
    # ../../modules/nixos/speedtest-tracker.nix # off until a PHP-patched image ships: CVE-2026-109618/-109619
    ../../modules/nixos/traefik-local.nix
  ];

  networking.hostName = "hopper";
  # DHCP reservation on the GL.iNet router is the source of truth for hopper's
  # IP — we don't pin a static address here. NetworkManager + DHCP is enough.
  networking.networkmanager.enable = true;

  # ── Raspberry Pi 4 ──────────────────────────────────────────────────────────
  # Board support comes from nixos-hardware's raspberry-pi-4 profile plus
  # nixpkgs' sd-image-aarch64 module (wired up in flake.nix). These supply
  # u-boot and the SD partition layout — there is no nixos-generate-config
  # hardware-configuration.nix on the Pi. Booting is from the SD card.
  # The mainline-kernel pin lives in the shared rpi-common.nix.

  # ── sops-nix ──────────────────────────────────────────────────────────────
  # Identity: the PQ key from modules/nixos/sops-age-pq.nix. The SSH-derived
  # key below stays only until docs/PQ-MIGRATION.md phase 2.
  # Enrolment after first boot: DEPLOY.md §2.
  sops = {
    defaultSopsFile = ../../secrets/hopper.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  };

  # ── home-manager ──────────────────────────────────────────────────────────
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.z = import ./home.nix;
  };

  system.stateVersion = "26.05";
}
