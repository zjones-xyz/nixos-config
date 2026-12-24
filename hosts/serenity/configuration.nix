{ config, pkgs, lib, ... }:

# ─────────────────────────────────────────────────────────────────────────────
# Serenity — nix-darwin config for Zoe's Mac (aarch64-darwin / Apple Silicon).
# ─────────────────────────────────────────────────────────────────────────────
# Build/activate on the Mac itself:
#   nix run nix-darwin -- switch --flake .#serenity
# (The flake attribute stays lowercase `serenity` for ergonomics; the machine
# name below is the capitalised "Serenity".)
{
  imports = [
    ../../modules/darwin/evalbox.nix
    ../../modules/darwin/homebrew.nix
    ../../modules/darwin/nfs-mounts.nix
    ../../modules/darwin/slicer-certs.nix
  ];

  networking.hostName = "Serenity";
  networking.computerName = "Serenity";

  # This Mac runs Determinate Nix, which manages the Nix installation itself.
  # nix-darwin must NOT also manage nix or the two fight over /etc/nix and the
  # daemon. Let Determinate own it.
  nix.enable = false;

  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfree = true;

  # Home Manager's darwin integration derives home.homeDirectory from this.
  users.users.z = {
    name = "z";
    home = "/Users/z";
  };

  # The user that per-user options (homebrew, system.defaults, …) apply to.
  # Not strictly required yet, but the homebrew module — next on the list for
  # the Brewfile — asserts on it, so set it now.
  system.primaryUser = "z";

  # Minimal baseline. Grow as Zoe migrates Mac config into nix-darwin.
  # (vim isn't listed here — it's already provided per-user via
  # programs.vim.enable in modules/home/common.nix.)
  environment.systemPackages = with pkgs; [
    git
  ];

  # System-level zsh integration so /etc/zshrc sources the nix-darwin
  # environment (PATH to systemPackages, etc.). Determinate still owns the
  # Nix-specific shell hooks.
  programs.zsh.enable = true;

  # …but leave compinit to Home Manager. Both /etc/zshrc (this module) and
  # ~/.zshrc (programs.zsh.enableCompletion, on by default) run it otherwise,
  # and the second call re-walks all of $fpath for nothing. modules/home/zsh.nix
  # owns the surviving call and caches its dump.
  programs.zsh.enableGlobalCompInit = false;

  # NFS auto-mounts (modules/darwin/nfs-mounts.nix) — none wired up yet; add
  # `services.macNfsAutomounts = [ { mountPoint = …; export = …; } ];` when a
  # share is wanted here.

  # nix-darwin state version (integer, unlike NixOS). 7 is the current max for
  # nix-darwin-26.05 (config.system.maxStateVersion); valid range is 1–7.
  system.stateVersion = 7;
}
