{ config, pkgs, lib, ... }:

{
  imports = [
    ./docker-networks.nix
    ./letsencrypt.nix
    ./motd.nix
    ./smart.nix
    ./sops-age-pq.nix
  ];

  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      # Scheduled optimise (below), not auto-optimise-store: the latter
      # hardlink-dedupes inside every build's critical path.
      auto-optimise-store = false;
      # Default is 1 MiB per download: a busy host drains it too slowly, the
      # transfer stalls and the cache drops the connection. ×25 connections.
      download-buffer-size = lib.mkDefault (32 * 1024 * 1024);
    };
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };
  };

  nixpkgs.config.allowUnfree = lib.mkDefault true;

  # ── Persistent journald ─────────────────────────────────────────────────────
  # Default (volatile/RAM-only) storage means any hard crash or panic loses the
  # crashed boot's log entirely — see docs/runbooks/unexpected-reboot.md. Cap
  # growth so persistence doesn't accumulate unbounded: whichever limit hits
  # first wins.
  services.journald.storage = lib.mkDefault "persistent";
  services.journald.extraConfig = ''
    SystemMaxUse=500M
    MaxRetentionSec=2week
  '';

  # ── Kernel panic → auto-reboot ──────────────────────────────────────────────
  # Default kernel.panic=0 means a panicking host hangs at the panic screen
  # until someone power-cycles it — bad for headless fleet members. mkDefault
  # so a host overrides with a plain set (pegasus wants a longer window).
  boot.kernel.sysctl."kernel.panic" = lib.mkDefault 10;

  time.timeZone = "America/Los_Angeles";

  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS        = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT    = "en_US.UTF-8";
    LC_MONETARY       = "en_US.UTF-8";
    LC_NAME           = "en_US.UTF-8";
    LC_NUMERIC        = "en_US.UTF-8";
    LC_PAPER          = "en_US.UTF-8";
    LC_TELEPHONE      = "en_US.UTF-8";
    LC_TIME           = "en_US.UTF-8";
  };

  # Terminfo entries only (a few KB each), not the emulators — so SSHing into a
  # fleet host from kitty/wezterm/etc. doesn't hit "unknown terminal type" the
  # moment anything pages.
  environment.enableAllTerminfo = true;

  # ── FHS-style shebangs ───────────────────────────────────────────────────────
  # NixOS has no /bin or /usr/bin, so scripts with a hardcoded shebang
  # (#!/bin/bash, #!/usr/bin/env python3) fail outright. envfs mounts a
  # synthetic /usr/bin (bind-mounted to /bin) that resolves each lookup
  # dynamically against the calling process's PATH.
  services.envfs.enable = true;

  security.sudo.wheelNeedsPassword = lib.mkDefault false;

  users.users.z = {
    isNormalUser = true;
    # `docker` grants access to the rootful daemon socket (/run/docker.sock).
    # NOTE: docker-group membership is root-equivalent — keep this list tight.
    extraGroups = [ "wheel" "networkmanager" "docker" ];
    # Login/non-interactive shell — see modules/home/interactive-zsh.nix
    # (pulled in via sharedModules below) for the interactive-session default.
    # Plain set, not mkDefault: users-groups.nix's useDefaultShell path already
    # defines shell at mkDefault priority, and two mkDefaults conflict.
    shell = pkgs.bash;
    openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCfTHdojQvKOlTaaTYT2RmYMNKQ/6rBQwn6V+bPnrtASaI/G5E7RW67XGbZHi3K7EctyB9UP9Uw54sayEu4ebixI/dNFVVWeZ2byBQ49FoXh5o9Cfok0Qwf0QM7g9Td8O6Iu2ElnI8e+9cr8ThrfPpKmP68e6mpuYDvhQb4omcx8kRhxnsuNxkL2xCTNVxG/jw68o/1KHX++6tRqf0E3PBCjZ3Z8HMTdS8ouEBa8Y96GGeUvslwDJ9cUtLNCUhR5t3mGu3iSS9RYpFg/JujyTT9yhe2O/0og+OhBeSayGZMOXGWngGUEItExlbq2I4rMV5pFB1q+OyqksvlUfkJ/j3yJOii5uwonYvkWLZfR02yhn2b/bgOfYaimO5rfKj5jAC8bMRnWqLJAiG2qRDwtJT+ijyYlTKgLpz73sOGAQVvZygq11Vc35cZMFojlMeqAHdZMGi6XkUHnfZt8gyplw6VPV5EQnyDI4bRfY9sknuFvjHqdEzNyNrIEXtlmIB870s= z@Serenity.local"
      # pegasus's outbound key (2026-07-11) — sops-managed there, see
      # hosts/pegasus/configuration.nix. Added here rather than per-host
      # since this module is already shared by every NixOS host.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICjzi98Mik0CUMxSpUBf7+LA8co0grMtDb5NqwhVZ7nF z@pegasus"
    ];
  };

  # Applies to every home-manager user on any NixOS host importing this
  # module — currently just `z`, but future users get the same interactive
  # zsh default without an explicit per-host opt-in.
  home-manager.sharedModules = [
    ../home/interactive-zsh.nix
  ];

  # ── zsh completions on $fpath ───────────────────────────────────────────────
  # Home Manager enables zsh per-user and its .zshrc scans
  # $profile/share/zsh/site-functions for every entry in $NIX_PROFILES. But the
  # profiles themselves (/run/current-system/sw and, because useUserPackages is
  # on, /etc/profiles/per-user/z) are buildEnv'd from environment.pathsToLink —
  # and /share/zsh is only added there by NixOS' *system* zsh module, which we
  # don't enable (login shell stays bash, see users.users.z.shell). Result
  # without this line: compinit runs but no package-shipped completion function
  # is reachable — not docker's, not gh's, not even the nix-zsh-completions
  # that Home Manager installs for you. Only zsh's own bundled completions
  # work, since those resolve through a direct store path.
  environment.pathsToLink = [ "/share/zsh" ];

  environment.systemPackages = with pkgs; [
    git
    wget
    curl
    htop
    screen
    vim
    age
    ssh-to-age
    sops

    # In systemPackages rather than home-manager on purpose. `jq` is already in
    # modules/home/common.nix, but that puts it on `z`'s PATH only — so it
    # disappears under `sudo`, which is exactly when it is wanted, since every
    # sops-provisioned secret and API key on these hosts is root-readable.
    # `openssl` was absent fleet-wide; both have now cost a detour mid-task.
    # `python3` likewise: pegasus's lives inside uv's wrapper, invisible to root.
    jq
    openssl
    python3

    dnsutils

    # Edit this host's own secrets/<host>.yaml with its own root-only identities
    # (the PQ key, plus the SSH-derived one until docs/PQ-MIGRATION.md phase 2;
    # sops loads both): `sops-hostkey secrets/galactica.yaml`.
    #
    # ⚠ Not sops's own SOPS_AGE_SSH_PRIVATE_KEY_FILE — that path derives no
    # usable identity from an ed25519 key on this sops build. Convert it
    # ourselves, as sops-nix does at boot. The trailing `sops-hostkey` is
    # argv[0]; without it `bash -c` swallows the first argument.
    (writeShellScriptBin "sops-hostkey" ''
      exec sudo env EDITOR="$EDITOR" SOPS_AGE_KEY_FILE=${config.sops.age.keyFile} ${bash}/bin/bash -c \
        'SOPS_AGE_KEY=$(${ssh-to-age}/bin/ssh-to-age -private-key < /etc/ssh/ssh_host_ed25519_key) exec ${sops}/bin/sops "$@"' \
        sops-hostkey "$@"
    '')
  ];

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      # ── Post-quantum key exchange only ──────────────────────────────────────
      # No classical fallback, so a recorded session can't be decrypted later.
      # The initrd unlock sshd copies this list: it guards the LUKS passphrase
      # too. The @openssh.com name keeps OpenSSH 8.5–9.8 clients (macOS)
      # working. docs/PQ-MIGRATION.md.
      KexAlgorithms = [
        "mlkem768x25519-sha256"
        "sntrup761x25519-sha512"
        "sntrup761x25519-sha512@openssh.com"
      ];
    };
    # NixOS's two defaults plus the hybrid ML-DSA-44 + Ed25519 key (on by
    # default since OpenSSH 10.6). Clients learn it through UpdateHostKeys.
    hostKeys = [
      { type = "rsa"; bits = 4096; path = "/etc/ssh/ssh_host_rsa_key"; }
      { type = "ed25519"; path = "/etc/ssh/ssh_host_ed25519_key"; }
      { type = "mldsa44-ed25519"; path = "/etc/ssh/ssh_host_mldsa44_ed25519_key"; }
    ];
  };

  networking.firewall.enable = true;

  # Rootful Docker. Daemon runs as root; socket at /run/docker.sock (root:docker).
  # We moved off rootless because the uid-mapping / bind-mount-ownership friction
  # (the /run/user/1000 socket, ExecStartPre chown dances, secret-copy hacks) was
  # not worth the isolation it bought. The main rootful risk — socket access being
  # root-equivalent — is mitigated for the public-facing reverse proxy by fronting
  # the socket with a hardened proxy (see traefik.nix). A userns-remap follow-up is
  # planned to restore uid isolation once stack data ownership is normalized.
  virtualisation.docker.enable = lib.mkDefault true;

  virtualisation.docker.autoPrune = {
    enable = true;
    dates = "weekly";
  };
}
