{
  config,
  pkgs,
  lib,
  ...
}:

# ─────────────────────────────────────────────────────────────────────────────
# galactica — Tower, bare-metal NixOS (Supermicro X9SCM-F, ex-Unraid).
# ─────────────────────────────────────────────────────────────────────────────
# Root: LUKS + btrfs on the NVMe (disko.nix), like the rest of the fleet.
# ZFS lives only in `tank`, the RAIDZ1 media array — DECISIONS.md §7,
# MANUAL-STEPS.md §9.
# ⚠ /boot is on the WD Blue's ESP, NOT the NVMe — the firmware can't UEFI-boot
# the NVMe or anything behind the HBA; hardware-configuration.nix's header has
# the story and is why canTouchEfiVariables is false below.

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/common.nix
    ../../modules/nixos/btrfs-snapshots.nix
    ../../modules/nixos/serial-console.nix
    ../../modules/nixos/luks-remote-unlock.nix
    ../../modules/nixos/beszel-agent.nix
    ../../modules/nixos/arcane-agent.nix
    ../../modules/nixos/scrutiny-collector.nix
    ../../modules/nixos/dns.nix
    ../../modules/nixos/adguardhome-sync.nix
    ../../modules/nixos/traefik-galactica.nix
    ../../modules/nixos/newt.nix
    ../../modules/nixos/tsdproxy.nix
    ./borgmatic.nix
    ./homepages.nix
    ./nixflix.nix
    ./unpackerr.nix
    ./bazarr.nix
    ./ferdium.nix
    ./karakeep.nix
    ./paperless.nix
    ./syncthing.nix
    # ./partdb.nix # off until a PHP-patched image ships: CVE-2026-109618/-109619
    ./homebox.nix
    ./spoolman.nix
    ./memos.nix
    ./arm.nix
    # The reading stack, split so the client and acquisition halves stay
    # separately readable — READING-STACK.md is the spec for both.
    ./reading-library.nix
    ./reading-acquisition.nix
  ];

  networking.hostName = "galactica";
  networking.networkmanager.enable = true;

  # Pinned to the uid `z` already has here (confirmed live, `id z`) — a no-op
  # for the running system, but it's what lets `config.users.users.z.uid`
  # evaluate at all: `isNormalUser` with no explicit uid leaves it `null` at
  # eval time (real allocation happens at activation), so anything in
  # ferdium.nix/karakeep.nix/paperless.nix/syncthing.nix that interpolates it
  # was silently rendering an empty string before this.
  users.users.z.uid = 1000;

  # BIOS SOL covers POST and the bootloader only — the kernel needs its own
  # console= or SOL goes dark when it takes over (live-iso.nix, PLATFORM.md §2).
  homelab.serialConsole.device = "ttyS1,115200n8";

  # ── AdGuard admin login — bcrypt hash, not a sops secret ────────────────────
  # Can't reference sops here: this file renders into AdGuardHome.yaml at
  # build time, before secrets decrypt on the target host (MANUAL-STEPS.md
  # §12). A bcrypt hash is the credential-safe form to commit directly.
  services.adguardhome.settings.users = [
    {
      name = "admin";
      password = "$2y$10$8TU89p4pf3Up.YCaKacwJe1kAkP2sQMu8xsXaL0TjYNVxD8hs4ybm";
    }
  ];

  # Query log retention — 60 days on this box specifically (not a fleet
  # default in dns.nix; hopper/hamilton's eventual RAM-only logging is a
  # different tradeoff). `interval` is a duration string, 1h–8760h.
  services.adguardhome.settings.querylog.interval = "1440h";

  # Stats retention (aggregated top-domains/clients, distinct from the raw
  # query log above) — 90 days, same per-host reasoning. Same duration-string
  # format/bounds as querylog.
  services.adguardhome.settings.statistics.interval = "2160h";

  # AdGuard's web UI defaults to 127.0.0.1:3000 only (confirmed live —
  # unreachable from the LAN until this). Routed via Traefik under
  # galactica.internal/galactica.zjones.dev — not arrExtraUpstreams, since
  # that publishes under arr.*, and AdGuard isn't part of the media stack.
  # *.galactica.internal/*.galactica.zjones.dev already resolve to galactica
  # (rewrites below), so no new DNS entry needed. ⚠ Unlike an arrExtraUpstreams
  # entry, the -dev router below has no matching wildcard cert to dedup
  # against (traefik-galactica.nix's `domains` only covers arr.zjones.dev),
  # so this requests its own single-name LE cert for
  # adguard.galactica.zjones.dev — a one-time, deliberate cost, not a
  # repeatable per-router one.
  services.traefik.dynamicConfigOptions.http = {
    routers = {
      adguard = {
        rule = "Host(`adguard.galactica.internal`)";
        entrypoints = [ "websecure" ];
        tls = { };
        service = "adguard-svc";
      };
      "adguard-dev" = {
        rule = "Host(`adguard.galactica.zjones.dev`)";
        entrypoints = [ "websecure" ];
        tls.certResolver = "letsencrypt";
        service = "adguard-svc";
      };
    };
    services.adguard-svc.loadBalancer.servers = [ { url = "http://127.0.0.1:3000"; } ];
  };

  # ── DNS rewrites — migrated off the router's AdGuard instance ──────────────
  # Previously only mutable router UI state. Grouped by physical box, not
  # alphabetically — several boxes answer to more than one name: galactica is
  # also `tower`/`arr` (legacy identities it absorbed, DECISIONS.md §2).
  #
  # `.xyz` names are externally-routable, terminated by Pangolin (not Traefik),
  # so no local router or cert is expected for them; jellyfin/guest get
  # split-horizon rewrites so LAN clients skip the tunnel, while homeassistant
  # and the `home` admin dashboard stay Tailscale/LAN-only with no `.xyz` name.
  # ⚠ `enabled = true` is mapped over every entry, not written per-line —
  # AdGuard has a per-rewrite enable toggle whose omitted bool renders as Go's
  # zero-value (false), silently disabling every rewrite.
  services.adguardhome.settings.filtering.rewrites = map (r: r // { enabled = true; }) [
    # router (GL.iNet)
    {
      domain = "router.internal";
      answer = "192.168.8.1";
    }

    # hopper
    {
      domain = "hopper.internal";
      answer = "192.168.8.10";
    }

    # pegasus
    {
      domain = "pegasus.internal";
      answer = "192.168.8.72";
    }

    # memory-alpha-2
    {
      domain = "memory-alpha-2.internal";
      answer = "192.168.8.98";
    }
    {
      domain = "*.memory-alpha-2.internal";
      answer = "192.168.8.98";
    }

    # memory-alpha (the legacy name "nixie" is retired, no longer in use)
    {
      domain = "memory-alpha.internal";
      answer = "192.168.8.99";
    }
    {
      domain = "*.memory-alpha.internal";
      answer = "192.168.8.99";
    }
    {
      domain = "*.memory-alpha.zjones.dev";
      answer = "192.168.8.99";
    }
    {
      domain = "*.monitor.zjones.dev";
      answer = "192.168.8.99";
    }
    # 3D printing (hosts/memory-alpha/bambuddy.nix).
    {
      domain = "*.3dp.zjones.dev";
      answer = "192.168.8.99";
    }
    # jellyfin.zjones.dev: flat name, not *.memory-alpha.zjones.dev — Traefik
    # (modules/nixos/traefik.nix, on memory-alpha) already routes it with its
    # own single-name LE cert; this rewrite was the only missing piece.
    {
      domain = "jellyfin.zjones.dev";
      answer = "192.168.8.99";
    }
    # jellyfin.zjones.xyz: split-horizon shortcut for the Pangolin-tunneled
    # public name — Newt runs on memory-alpha (jellyfin.nix), so this is a
    # LAN clients-only bypass, not a second route.
    {
      domain = "jellyfin.zjones.xyz";
      answer = "192.168.8.99";
    }

    # homeassistant
    {
      domain = "homeassistant.internal";
      answer = "192.168.8.142";
    }

    # towerbmc (Tower's physical BMC/IPMI — separate NIC from galactica itself)
    {
      domain = "towerbmc.internal";
      answer = "192.168.8.191";
    }

    # galactica (also answers to the legacy names "tower" and "arr")
    {
      domain = "galactica.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.galactica.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.galactica.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "tower.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.tower.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "tower.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "*.tower.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "arr.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.arr.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "arr.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "*.arr.zjones.dev";
      answer = "192.168.8.190";
    }
    # read.* — the reading stack's own group in the same Traefik instance
    # (READING-STACK.md §7), so its own wildcard rather than arr.*'s.
    {
      domain = "read.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.read.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "read.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "*.read.zjones.dev";
      answer = "192.168.8.190";
    }
    # The two dashboards (hosts/galactica/homepages.nix) — flat names, own
    # Traefik router pair each, not under arr.* or galactica.*.
    {
      domain = "home.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "home.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "guest.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "guest.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "guest.zjones.xyz";
      answer = "192.168.8.190";
    }

    # Ferdium/Karakeep/Paperless-ngx/Syncthing/Memos — same flat-name shape as
    # the dashboards above, own Traefik router pair each (ferdium.nix,
    # karakeep.nix, paperless.nix, syncthing.nix, memos.nix).
    {
      domain = "ferdium.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "ferdium.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "karakeep.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "karakeep.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "paperless.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "paperless.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "syncthing.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "syncthing.zjones.dev";
      answer = "192.168.8.190";
    }
    {
      domain = "memos.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "memos.zjones.dev";
      answer = "192.168.8.190";
    }
    # ARM (arm.nix) — same flat-name shape, named for what it does.
    {
      domain = "autoripper.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "autoripper.zjones.dev";
      answer = "192.168.8.190";
    }

    # PartDB/HomeBox/Spoolman (partdb.nix, homebox.nix, spoolman.nix) — a
    # real subdomain group, not flat names like everything else above, so
    # wildcards here rather than one rewrite per service.
    {
      domain = "*.maker.internal";
      answer = "192.168.8.190";
    }
    {
      domain = "*.maker.zjones.dev";
      answer = "192.168.8.190";
    }
  ];

  # ── AdGuardHome-Sync — galactica (origin) → router (first replica) ─────────
  # runOnStart is hardcoded true in the module, so a sync fires on every
  # deploy. hopper/hamilton join `replicas` once they're rebuilt as the
  # ephemeral resolvers discussed — not yet, since neither is in service.
  services.adguardhomeSync = {
    enable = true;
    originPasswordFile = config.sops.secrets."adguardhome-sync/originPassword".path;
    replicas = [
      {
        # :3000 directly, despite GL.iNet's wiki saying no port — the direct
        # port is what's proven to work against this router.
        url = "http://192.168.8.1:3000";
        # "adguardsync" is a user hand-created on the router (its bundled
        # AdGuard ships with users: [] — no login at all). ⚠ Auth only works
        # while the router's `--glinet` flag stays removed from its AdGuard
        # init script — MANUAL-STEPS.md tracks that removal's persistence.
        username = "adguardsync";
        passwordFile = config.sops.secrets."adguardhome-sync/routerPassword".path;
      }
    ];
  };

  # Resync AdGuard when settings update.
  systemd.services.adguardhome-sync.restartTriggers = [
    (builtins.toJSON config.services.adguardhome.settings)
  ];

  # Mandatory for ZFS. Derived from the hostname (`sha256sum
  # <<<"galactica.internal" | head -c8`) so it is reproducible; no other meaning.
  networking.hostId = "f9e250c9";

  boot.loader.systemd-boot.enable = true;
  # ⚠ FALSE, deliberately: this BIOS boots ONLY the removable-media fallback
  # path, the working NVRAM entry is hand-owned, and letting NixOS register
  # its own just adds an unbootable entry the firmware prunes at POST.
  # hardware-configuration.nix's /boot header is canonical.
  boot.loader.efi.canTouchEfiVariables = false;

  # ── ZFS (the RAIDZ1 array, built separately — see the header note) ─────────
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false; # root is btrfs, not ZFS — nothing to force here
  services.zfs.autoScrub = {
    enable = true;
    interval = "monthly";
  };
  # For the special vdev's deliberate overprovisioning to pay off, discards
  # must also pass the LUKS layer (`discard` in crypttab below) or dm-crypt
  # silently drops them.
  services.zfs.trim = {
    enable = true;
    interval = "weekly";
  };

  # ── tank import ordering (LUKS-under-ZFS) ──────────────────────────────────
  # (a) scan /dev/mapper, not the by-id default, or import finds nothing;
  # (b) order after each mapper unit BY NAME — `nofail` crypttab entries are
  #     not pulled in by cryptsetup.target, so that target alone can be reached
  #     with zero mappers open and only nixpkgs' 60s import-retry loop would
  #     save a slow cold boot;
  # (c) extraPools, because tank's datasets use native ZFS mountpoints, so
  #     nothing else triggers the import at boot.
  boot.zfs.devNodes = "/dev/mapper";
  boot.zfs.extraPools = [ "tank" ];
  systemd.services."zfs-import-tank" = {
    # Names must match the crypttab above; `-` escapes to \x2d in unit names.
    after = [
      "cryptsetup.target"
    ]
    ++ map (n: "systemd-cryptsetup@${lib.replaceString "-" "\\x2d" n}.service") [
      "array-HJDH"
      "array-NS3Y"
      "array-T97E"
      "array-YWAH"
      "special-3255"
      "special-3296"
      "special-768C"
      "special-8162"
    ];
  };

  # Pressure release valve, not a memory tier (swap partition: disko.nix).
  boot.kernel.sysctl."vm.swappiness" = 10;

  # ── crypttab: stage-2 LUKS opens (midden's log partition + tank) ───────────
  # Data disks, not root, so no initrd unlock — DECISIONS.md §7. Keyfiles come
  # from sops; MANUAL-STEPS.md §4/§9 carry the provisioning record.
  # ⚠ `discard` here is load-bearing: disko's allowDiscards only emits initrd
  # options, which never apply to these stage-2 devices — this crypttab flag
  # is the one place TRIM actually passes the dm-crypt layer.
  environment.etc."crypttab" = {
    text = ''
      cryptlogs UUID=b44e545c-b4b3-4037-a263-d5a522933b37 ${
        config.sops.secrets."luks/middenKeyFile".path
      } luks,discard,nofail

      # ── ZFS array `tank` — LUKS-under-ZFS members (MANUAL-STEPS.md §9) ────────
      # Opened in stage-2 (not initrd — data disks, not root, DECISIONS.md §7),
      # all keyed by the one sops arrayKeyFile. Mapper names match what `zpool
      # create` imported and what boot.zfs.devNodes = "/dev/mapper" re-imports
      # by. `nofail` on every line so a missing disk or keyfile degrades the
      # boot rather than blocking it — and so tank's import (ordered after
      # cryptsetup.target below) can proceed with whatever opened. `discard`
      # only on the three SSD special-vdev members; the four spinners get none
      # (TRIM is meaningless on an HDD, and they were opened without it).
      array-HJDH   UUID=0e3ffb41-6b97-4a7d-9581-27c6987ef21c ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,nofail
      array-NS3Y   UUID=d55d13e2-91b1-4bba-96da-2f25facee673 ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,nofail
      array-T97E   UUID=dbf28412-07e7-4b61-8afa-33c38bd6d1f6 ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,nofail
      # X4WE's replacement (MANUAL-STEPS.md §21). UUID set at luksFormat --uuid.
      array-YWAH   UUID=8688b77c-28d9-49a1-a1c5-75210cdc2d7f ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,nofail
      special-3255 UUID=016d6496-2bc1-456d-bdcc-21ca45436d5e ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,discard,nofail
      # s-768C's replacement (MANUAL-STEPS.md §#PRNUM). UUID set at luksFormat --uuid.
      special-3296 UUID=ca56976c-5883-453a-93f9-d6566551be5f ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,discard,nofail
      special-768C UUID=f0a8f677-290b-4607-9422-d3cbd43b7666 ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,discard,nofail
      special-8162 UUID=2fccd949-3fad-4a91-a218-c55aab11c553 ${
        config.sops.secrets."luks/arrayKeyFile".path
      } luks,discard,nofail
    '';
  };

  # Build scratch off the NVMe root. ⚠ `build-dir`, NOT `sandbox-build-dir` —
  # the latter is the path *inside* the sandbox, not where scratch lives.
  nix.settings.build-dir = "/var/cache/nix-build";

  # Container logs otherwise stay in /var/lib/docker on the NVMe, bypassing
  # the dedicated logs disk; journald routes them with everything else.
  virtualisation.docker.daemon.settings.log-driver = "journald";

  # ⚠ Pinning Docker's *default* bridge subnet, not changing it — read live off
  # `docker0` before writing it here. `reading-acquisition.nix` hardcodes this
  # literal twice (tinyproxy's allow-list and the namespace's return route), and
  # a default that silently moved would break both; this makes it true by
  # construction rather than by luck.
  virtualisation.docker.daemon.settings.bip = "172.17.0.1/16";

  # The fleet's 500M cap would waste the 48G logs partition. `mkAfter`, not
  # `mkForce`: journald.conf is last-key-wins, so this extends the fleet
  # default rather than replacing it — dropping this line falls back sanely.
  services.journald.extraConfig = lib.mkAfter ''
    SystemMaxUse=32G
    MaxRetentionSec=180day
  '';

  # ── LUKS SSH unlock (root only — DECISIONS.md §7) ──────────────────────────
  # Shared flow: modules/nixos/luks-remote-unlock.nix. The host piece is the
  # initrd NIC driver (e1000e — the onboard Intel 82574L, PLATFORM.md).
  boot.initrd.availableKernelModules = lib.mkAfter [ "e1000e" ];

  # ── Monitoring agents — report galactica to memory-alpha ────────────────────
  # Both hubs are on always-on memory-alpha, not backburnered hopper (whose
  # modules/nixos/{beszel,ntfy}.nix are hopper-shaped and unused here).
  # ⚠ Registration and secrets are owner steps: MANUAL-STEPS.md §7.
  services.beszelAgent = {
    enable = true;
    # The hub pulls from this agent over the LAN, so the port must be open.
    openFirewall = true;
    keyFile = config.sops.secrets."beszel/hubKey".path;
    tokenFile = config.sops.secrets."beszel/agentToken".path;
    # hubUrl / port / image default to the fleet's values — see beszel-agent.nix.
  };

  # Edge mode: dials out, no inbound port; the .zjones.dev name carries a
  # valid LE cert so agent TLS just works.
  services.arcaneAgent = {
    # managerUrl defaults to the fleet manager — see arcane-agent.nix.
    enable = true;
    tokenFile = config.sops.secrets."arcane/agentToken".path;
  };

  # SMART trend history → the Scrutiny hub on memory-alpha; smartd (below)
  # stays the local alerter.
  services.scrutinyCollector.enable = true;

  # ── Remote access for the dashboards (homepages.nix) ───────────────────────
  # Tailscale carries the admin homepage (and SSH) over the tailnet. authKeyFile
  # so a rebuilt host rejoins headless, same shape as hopper/pegasus/hamilton.
  # ⚠ The key must be in secrets/galactica.yaml *before* the first switch: a
  # sops key that isn't there fails activation, not eval (MANUAL-STEPS §13.1).
  services.tailscale = {
    enable = true;
    extraUpFlags = [ "--ssh" ];
    authKeyFile = config.sops.secrets."tailscale/authKey".path;
  };

  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  networking.firewall.allowedUDPPorts = [ config.services.tailscale.port ];

  # The admin dashboard gets its OWN tailnet name (home.<tailnet>.ts.net) via
  # tsdproxy, so galactica's own MagicDNS entry stays just the host's — SSH
  # and nothing else. Reuses the auth key above; a reusable key registers
  # many nodes. homepages.nix carries the labels that name it.
  homelab.tsdproxy.enable = true;

  # The guest homepage's door: Newt tunnels guest.zjones.xyz in from the
  # Pangolin VPS. ⚠ Commented until the Pangolin Site for galactica exists —
  # the id below is issued at creation (same reasoning as the NUT block: a
  # made-up id fails at service start, not eval, and would be easy to miss).
  # §13 has the steps, including the `newt/clientSecret` sops entry this
  # enables.
  # homelab.newt = {
  #   enable = true;
  #   id = "CONFIRM_ME_FROM_PANGOLIN"; # Pangolin → Sites → create "galactica"
  # };

  # ── NUT server — the rack UPS (APC BR1500G) is on galactica's USB ─────────
  # Not modules/nixos/nut.nix: that is hopper's own server, not a template.
  # memory-alpha's nut-client.nix hardcodes `ups@tower.internal` and `monuser`,
  # so neither name is free here. nixpkgs' ups-killpower cuts the UPS output at
  # the end of an FSD shutdown, so restore-on-AC-loss can bring the host back.
  power.ups = {
    enable = true;
    mode = "netserver";
    ups.ups = {
      driver = "usbhid-ups"; # checked against nut-scanner -U before the switch
      port = "auto";
      description = "Rack UPS (APC Back-UPS Pro BR1500G)";
    };
    upsd.listen = [ { address = "0.0.0.0"; } ]; # memory-alpha connects over the LAN
    openFirewall = true;
    upsmon.monitor.local = {
      system = "ups@localhost";
      type = "primary";
      user = "monuser";
      passwordFile = config.sops.secrets."nut/upsmonPassword".path;
    };
    users.monuser = {
      passwordFile = config.sops.secrets."nut/upsmonPassword".path;
      upsmon = "primary";
    };
  };

  # ── sops-nix ────────────────────────────────────────────────────────────────
  # x86_64, builds its own closure (unlike hopper/hamilton, which need
  # memory-alpha as aarch64 build+validation host) — so per DECISIONS.md §4
  # the recipients are *admin + *galactica, both in .sops.yaml since first boot.
  sops = {
    defaultSopsFile = ../../secrets/galactica.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    secrets = {
      "luks/middenKeyFile" = { };
      # Must equal memory-alpha's `nut/upsmonPassword` (its client logs in as monuser).
      "nut/upsmonPassword" = { };
      # owner = "z": each agent's compose invocation reads these.
      "beszel/hubKey".owner = "z";
      "beszel/agentToken".owner = "z";
      "arcane/agentToken".owner = "z";
      # Default owner (root) is fine — the adguardhome-sync systemd service
      # runs as root, no User= override.
      "adguardhome-sync/originPassword" = { };
      "adguardhome-sync/routerPassword" = { };
      # Reusable, non-ephemeral: galactica is a server that must rejoin on
      # its own after a rebuild, not a one-shot device.
      "tailscale/authKey" = { };
      # Raw keyfile for all seven array members (slot 0; every disk also
      # carries the fleet recovery passphrase in slot 1). `format = "binary"`
      # is the byte-exact round-trip for raw key material.
      "luks/arrayKeyFile" = {
        format = "binary";
        sopsFile = ../../secrets/galactica-array.key;
      };
    };
  };

  # smartd across the twelve-plus real disks; smart.nix ships the package.
  homelab.smart.monitor = true;
  # Weekly short (Sun 03:00), monthly long (15th 03:00). The 15th keeps the
  # ~20 h spinner long test clear of the scrub, which starts on the 1st and
  # runs ~12 h. No stagger: the index counts every disk, SSDs included.
  homelab.smart.selfTests = "(S/../../7/03|L/../15/./03)";
  # s-768C has read attr 5 FAILING_NOW (raw 0, spare pool 180 = 0) since before
  # the pool was built (HARDWARE-MAP.md). Ignore the stuck flag; warn when the
  # raw remap count moves. Listed before DEVICESCAN, which then skips it.
  services.smartd.devices = [{
    device = "/dev/disk/by-id/ata-CT480BX500SSD1_2422E8B6768C";
    options = "-i 5 -R 5!";
  }];

  # Flipped after staging issuance was proven (which is what the flag is
  # for). Separate cert storage per CA, so this is freely reversible.
  homelab.letsencryptStaging = false;

  # ── NFS server (re-exports the array to memory-alpha) ──────────────────────
  # 2049 only: memory-alpha mounts nfsvers=4. No export carries `fsid=0`, so
  # there is no pseudo-root and clients mount the full path, as under Unraid.
  #
  # ⚠ fsids 100 (`arr_media`) and 102 (`arr_managed_data`) are deliberately NOT
  # exported and stay reserved — reusing a number for different content hands a
  # client ESTALE. MANUAL-STEPS §8 has the table and the reasoning; scope and
  # `rw` are transcribed from the decision there, not re-decided here.
  services.nfs.server.enable = true;
  services.nfs.server.exports = ''
    # The *arr library. Thin until the staged media is imported — that is the
    # import pending, not a broken mount.
    /tank/nixflix_media/media     192.168.8.0/24(rw,sync,no_subtree_check,fsid=104)

    # The hand-curated library the *arrs do not manage — hence the client's
    # mountpoint name. Same share and consumer as under Unraid; path moved.
    /tank/media_staging/jellyfin  192.168.8.0/24(rw,sync,no_subtree_check,fsid=101)

    # Consumer unconfirmed (SHARES.md §4) — why the scope is LAN-wide.
    /tank/bambuddy_library        192.168.8.0/24(rw,sync,no_subtree_check,fsid=103)
  '';
  networking.firewall.allowedTCPPorts = [ 2049 ];

  # ── home-manager ──────────────────────────────────────────────────────────
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.z = import ./home.nix;
  };

  system.stateVersion = "26.05";
}
