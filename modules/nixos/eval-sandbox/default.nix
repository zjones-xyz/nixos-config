{ config, pkgs, lib, self, ... }:

# ─────────────────────────────────────────────────────────────────────────────
# Eval sandbox — one disposable VM per task, driven by `evalbox`
# ─────────────────────────────────────────────────────────────────────────────
# For running other people's code, and less trusted models, under opencode.
# Design and threat model: hosts/pegasus/DECISIONS.md "Eval sandbox".
# Nothing about a client belongs in this repo: tasks, templates, allowlists
# and keys all live in `stateDir` on the host.
let
  cfg = config.homelab.evalSandbox;
  inherit (pkgs.stdenv.hostPlatform) system;
  lane = self.inputs.nixpkgs-apps.legacyPackages.${system};

  net = import ./addresses.nix { inherit lib; count = cfg.slots; };
  sshConfig = import ./ssh-config.nix;

  # Slots differ only in the runner's tap and MAC. The guest picks its address
  # from the MAC, so every slot shares one system closure and store image.
  guest = slot: self.inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    specialArgs = {
      inherit net;
      evalSandbox = cfg;
      authorizedKeys = config.users.users.${cfg.user}.openssh.authorizedKeys.keys;
      inherit (config.time) timeZone;
    };
    modules = [
      self.inputs.microvm.nixosModules.microvm
      ./guest.nix
      {
        microvm.interfaces = [{
          type = "tap";
          id = slot.tap;
          inherit (slot) mac;
        }];
      }
    ];
  };

  runners = pkgs.linkFarm "evalbox-runners" (map
    (slot: {
      name = toString slot.index;
      path = (guest slot).config.microvm.declaredRunner;
    })
    net.slots);

  evalboxCode = pkgs.writeShellApplication {
    name = "evalbox-code";
    runtimeInputs = [ pkgs.openssh pkgs.coreutils pkgs.gnused ];
    text = builtins.readFile ./evalbox-code.sh;
  };

  evalbox = pkgs.writeShellApplication {
    name = "evalbox";
    # jq programs hold literal `$`, and sed reads better for indenting.
    excludeShellChecks = [ "SC2001" "SC2016" ];
    runtimeInputs = with pkgs; [
      coreutils
      e2fsprogs
      findutils
      gawk
      git
      gnugrep
      gnused
      gnutar
      jq
      openssh
      socat
      systemd
      util-linux
      evalboxCode
    ];
    # sudo is a setuid wrapper, so it comes from the caller's PATH.
    text = ''
      EVALBOX_STATE=${cfg.stateDir}
      EVALBOX_USER=${cfg.user}
      EVALBOX_SLOTS=${toString cfg.slots}
      EVALBOX_SERVICE_IP=${net.service}
      EVALBOX_SLOT_PREFIX=${net.slotPrefix}
      EVALBOX_LLM_PORT=${toString net.llmPort}
      EVALBOX_RUNNERS=${runners}
      EVALBOX_NIX_STORE=${config.nix.package}/bin/nix-store
      EVALBOX_VERSIONS=${lib.escapeShellArg (builtins.toJSON {
        opencode = cfg.opencodePackage.version;
        herdr = cfg.herdrPackage.version;
        inherit (cfg) memoryMiB;
      })}
    '' + builtins.readFile ./evalbox.sh;
  };
in
{
  imports = [ ./network.nix ];

  options.homelab.evalSandbox = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "z";
      description = "Who drives evalbox: owns exports, and whose git credentials fetch repos.";
    };
    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/eval-sandbox";
      readOnly = true;
      description = "Everything client-related. Its own subvolume, so btrbk skips it.";
    };
    slots = lib.mkOption {
      type = lib.types.ints.between 1 9;
      default = 2;
      description = "How many task VMs can run at once.";
    };
    memoryMiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 12288;
      description = "Memory per VM. Existing tasks keep theirs until `evalbox upgrade`.";
    };
    vcpu = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = "vCPUs per VM.";
    };
    opencodePackage = lib.mkOption {
      type = lib.types.package;
      default = lane.opencode;
      defaultText = "nixpkgs-apps' opencode";
      description = "The harness under test. Pin this if the client names a version.";
    };
    herdrPackage = lib.mkOption {
      type = lib.types.package;
      default = lane.herdr;
      defaultText = "nixpkgs-apps' herdr";
      description = "herdr inside the VM.";
    };
  };

  config = {
    environment.systemPackages = [ evalbox evalboxCode ];

    users.groups.evalbox = { };
    users.users.evalbox = {
      isSystemUser = true;
      group = "evalbox";
      description = "Eval sandbox hypervisor";
    };

    # ── State ─────────────────────────────────────────────────────────────────
    # `v` makes a nested subvolume: btrbk snapshots don't descend into one, so
    # client data stays out of them. Borg only reads /home/z. NOCOW because
    # VM images fragment badly otherwise. 0711: hostkey.pub and the hypervisor
    # need traversal; everything private is locked down one level below.
    systemd.tmpfiles.rules = [
      "v ${cfg.stateDir} 0711 root root - -"
      "d ${cfg.stateDir}/tasks 0711 root root - -"
      "h ${cfg.stateDir}/tasks - - - - +C"
      "d ${cfg.stateDir}/templates 0700 root root - -"
      "d ${cfg.stateDir}/providers 0750 root evalbox-llm - -"
      "d ${cfg.stateDir}/incoming 0700 ${cfg.user} users 1d -"
      "d ${cfg.stateDir}/exports 0700 ${cfg.user} users - -"
      "d /run/evalbox 0755 root root - -"
    ];

    # ── VM service ────────────────────────────────────────────────────────────
    # Ours rather than microvm.nix's host module: that one restarts declarative
    # VMs whenever the guest closure changes, i.e. on most app-lane bumps, and
    # restarts a guest that powered itself off. `evalbox start` fills
    # /run/evalbox/<slot> with the task's disk and its pinned runner.
    systemd.services."evalbox-vm@" = {
      description = "Eval sandbox VM, slot %i";
      requires = [ "evalbox-net.service" ];
      wants = [ "evalbox-egress.service" "evalbox-llm.service" ];
      after = [ "evalbox-net.service" "evalbox-egress.service" "evalbox-llm.service" ];
      restartIfChanged = false;
      serviceConfig = {
        User = "evalbox";
        Group = "evalbox";
        SupplementaryGroups = [ "kvm" ];
        WorkingDirectory = "/run/evalbox/%i/vm";
        # `+`: reads the ruleset as root. No filter, no VM.
        ExecStartPre = "+${pkgs.nftables}/bin/nft list table inet evalbox";
        ExecStart = "/run/evalbox/%i/runner/bin/microvm-run";
        ExecStop = "/run/evalbox/%i/runner/bin/microvm-shutdown";
        TimeoutStopSec = 60;
        Restart = "no";
        # Guest-controlled text must not reach the journal (which btrbk keeps).
        # The runner's serial console is off as well (guest.nix).
        StandardOutput = "null";

        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        ReadWritePaths = [ "/run/evalbox/%i/vm" "${cfg.stateDir}/tasks" ];
        InaccessiblePaths = [ "${cfg.stateDir}/providers" "-/run/secrets" "-/run/docker.sock" ];
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        DevicePolicy = "closed";
        DeviceAllow = [ "/dev/kvm rw" "/dev/net/tun rw" ];
        LimitNOFILE = 65536;
      };
    };

    # ── SSH names ─────────────────────────────────────────────────────────────
    programs.ssh.extraConfig = sshConfig {
      proxyCommand = "/run/current-system/sw/bin/evalbox connect %n";
      knownHostsCommand = "/run/current-system/sw/bin/evalbox hostkey %H";
    };
  };
}
