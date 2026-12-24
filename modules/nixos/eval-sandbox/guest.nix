{ config, pkgs, lib, net, evalSandbox, authorizedKeys, timeZone, ... }:

# ── The guest ────────────────────────────────────────────────────────────────
# Root is a tmpfs, so every boot starts clean. /task is the one persistent
# disk: home, Docker's data, /tmp and the SSH host key. No host shares.
let
  proxy = "http://${net.service}:${toString net.egressPort}";
  noProxy = "localhost,127.0.0.1,::1,${net.service}";
  proxyEnv = {
    HTTP_PROXY = proxy;
    HTTPS_PROXY = proxy;
    NO_PROXY = noProxy;
    http_proxy = proxy;
    https_proxy = proxy;
    no_proxy = noProxy;
  };

  # Tools that ignore the proxy variables. Copied into a new home once, so a
  # task can edit them.
  skel = pkgs.linkFarm "evalbox-skel" {
    ".docker/config.json" = pkgs.writeText "docker-config.json" (builtins.toJSON {
      proxies.default = {
        httpProxy = proxy;
        httpsProxy = proxy;
        inherit noProxy;
      };
    });
    ".m2/settings.xml" = pkgs.writeText "maven-settings.xml" ''
      <settings><proxies>${lib.concatMapStrings (p: ''
        <proxy><id>${p}</id><active>true</active><protocol>${p}</protocol><host>${net.service}</host><port>${toString net.egressPort}</port></proxy>
      '') [ "http" "https" ]}</proxies></settings>
    '';
    ".gradle/gradle.properties" = pkgs.writeText "gradle.properties"
      (lib.concatMapStrings (p: ''
        systemProp.${p}.proxyHost=${net.service}
        systemProp.${p}.proxyPort=${toString net.egressPort}
      '') [ "http" "https" ]);
    ".config/herdr/config.toml" = pkgs.writeText "herdr.toml" ''
      [update]
      version_check = false
      manifest_check = false
    '';
  };

  evalboxGuest = pkgs.writeShellApplication {
    name = "evalbox-guest";
    runtimeInputs = with pkgs; [ coreutils git jq zip gnutar gzip findutils evalSandbox.herdrPackage ];
    text = ''
      EVALBOX_SKEL=${skel}
    '' + builtins.readFile ./evalbox-guest.sh;
  };
in
{
  microvm = {
    hypervisor = "cloud-hypervisor";
    inherit (evalSandbox) vcpu;
    mem = evalSandbox.memoryMiB;
    socket = "api.sock";
    volumes = [{
      image = "disk.img";
      mountPoint = "/task";
      size = 0; # evalbox makes the image; see build_disk
      autoCreate = false;
    }];
    # See StandardOutput in default.nix.
    cloud-hypervisor.extraArgs = [ "--serial" "null" ];
  };

  networking = {
    hostName = "evalbox";
    useDHCP = false;
    useNetworkd = true;
    firewall.enable = false; # the host filters; Docker in here wants a free hand
    nameservers = [ ];
  };
  services.resolved.enable = false;
  systemd.network = {
    wait-online.enable = false;
    networks = lib.listToAttrs (map
      (s: lib.nameValuePair "10-${s.tap}" {
        matchConfig.MACAddress = s.mac;
        address = [ "${s.ip}/32" ];
        routes = [{ Destination = "${net.service}/32"; Scope = "link"; }];
        networkConfig = {
          LinkLocalAddressing = "no";
          IPv6AcceptRA = false;
        };
      })
      net.slots);
  };

  environment.sessionVariables = proxyEnv // {
    NODE_USE_ENV_PROXY = "1";
  };

  # ── User ────────────────────────────────────────────────────────────────────
  # Root inside the VM is not a boundary; the VM is.
  users.mutableUsers = false;
  users.users.dev = {
    isNormalUser = true;
    uid = 1000;
    home = "/task/home";
    createHome = false;
    extraGroups = [ "wheel" "docker" ];
    openssh.authorizedKeys.keys = authorizedKeys;
  };
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    hostKeys = [{ type = "ed25519"; path = "/task/ssh/host_ed25519"; }];
    # The second file holds evalbox's own key, put on the disk by the host.
    authorizedKeysFiles = [ "/task/ssh/authorized_keys" ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      X11Forwarding = false;
      AllowAgentForwarding = false;
      # "local": tunnels opened from outside (VS Code), never reverse ones.
      AllowTcpForwarding = "local";
    };
  };
  systemd.services.sshd.unitConfig.RequiresMountsFor = "/task";

  # ── First boot of a disk ────────────────────────────────────────────────────
  # Replays the seed (repos at their recorded commits). Runs before sshd's
  # users can, and only once per disk: `evalbox reset` makes a new disk.
  systemd.services.evalbox-provision = {
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    unitConfig = {
      RequiresMountsFor = "/task";
      ConditionPathExists = "!/task/state/provisioned";
    };
    serviceConfig = {
      Type = "oneshot";
      User = "dev";
      ExecStart = "${evalboxGuest}/bin/evalbox-guest provision";
    };
  };

  # On the disk, not in RAM: builds write a lot here.
  fileSystems."/tmp" = {
    device = "/task/tmp";
    fsType = "none";
    options = [ "bind" ];
    depends = [ "/task" ];
  };
  boot.tmp.cleanOnBoot = true;
  zramSwap.enable = true;

  # ── VS Code in the browser ──────────────────────────────────────────────────
  # Started by `evalbox code`; loopback only, reached through an SSH tunnel.
  systemd.services.evalbox-code = {
    environment = proxyEnv;
    path = [ "/run/wrappers" "/run/current-system/sw" ];
    serviceConfig = {
      User = "dev";
      WorkingDirectory = "/task/home/work";
      # Not code-server: Hydra doesn't build it on 26.11, so it would compile here.
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.openvscode-server}/bin/openvscode-server"
        "--host 127.0.0.1 --port 8443"
        "--connection-token-file /task/state/code-token"
        "--telemetry-level off --accept-server-license-terms"
      ];
    };
  };

  # ── Tools ───────────────────────────────────────────────────────────────────
  virtualisation.docker = {
    enable = true;
    daemon.settings.data-root = "/task/docker";
  };
  systemd.services.docker = {
    environment = proxyEnv;
    unitConfig.RequiresMountsFor = "/task";
  };

  programs.nix-ld.enable = true; # VS Code's server, uv's Pythons, npm binaries
  services.envfs.enable = true; # scripts with #!/bin/bash and friends
  programs.git = {
    enable = true;
    lfs.enable = true;
  };

  environment.systemPackages = with pkgs; [
    evalSandbox.opencodePackage
    evalSandbox.herdrPackage
    evalboxGuest

    # Build toolchains
    gcc
    clang
    gnumake
    cmake
    ninja
    pkg-config
    autoconf
    automake
    libtool
    python3
    uv
    nodejs
    pnpm
    yarn
    go
    rustc
    cargo
    rustfmt
    clippy
    jdk
    maven
    gradle
    docker-compose

    # Working in there
    curl
    wget
    fd
    file
    gdb
    htop
    jq
    lsof
    patch
    ripgrep
    rsync
    strace
    tree
    unzip
    vim
    zip
  ];

  time.timeZone = timeZone;
  environment.enableAllTerminfo = true;
  documentation.enable = false;
  nix.enable = false;
  services.journald.settings.Journal.Storage = "volatile";
  system.stateVersion = "26.05";
}
