{ config, pkgs, lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/common.nix
    ../../modules/nixos/btrfs-snapshots.nix
    ../../modules/nixos/luks-remote-unlock.nix
  ];

  networking.hostName = "lovelace-exp";
  # DHCP reservation on the router is the source of truth for the address.
  networking.networkmanager.enable = true;

  # ── Boot ──────────────────────────────────────────────────────────────────
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # ── Initrd SSH unlock ───────────────────────────────────────────────────────
  # The onboard NIC's driver, so luks-remote-unlock.nix's port-2222 server has a
  # link. Unknown until the install survey (MANUAL-STEPS.md); until then every
  # unlock needs a keyboard, and the one NanoKVM moves between hosts.
  # boot.initrd.availableKernelModules = lib.mkAfter [ "<driver>" ];

  # 8 GB RAM, and evaluating the flake alone takes a good share of it.
  zramSwap.enable = true;

  homelab.smart.monitor = true;

  # ── sops-nix ──────────────────────────────────────────────────────────────
  # No secrets yet, so no secrets/lovelace-exp.yaml and no .sops.yaml rule: both
  # are created after first boot with the real host key (MANUAL-STEPS.md).
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  # ── home-manager ──────────────────────────────────────────────────────────
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.z = import ./home.nix;
  };

  system.stateVersion = "26.05";
}
