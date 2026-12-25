{ config, pkgs, lib, ... }:

# ── Eval sandbox: network ────────────────────────────────────────────────────
# A VM reaches two ports on a host-only address and nothing else: an
# allowlisting proxy, and a reverse proxy that adds the client's API key.
let
  cfg = config.homelab.evalSandbox;
  net = import ./addresses.nix { inherit lib; count = cfg.slots; };
  ip = "${pkgs.iproute2}/bin/ip";
  # Not /var/log or the journal: btrbk snapshots those.
  logs = "${cfg.stateDir}/logs";

  eachSlot = f: lib.concatMapStrings (s: f (toString s.index) s.ip) net.slots;
  privateNets = lib.concatStringsSep " " blocked;
  blocked = [
    "0.0.0.0/8"
    "10.0.0.0/8"
    "100.64.0.0/10"
    "127.0.0.0/8"
    "169.254.0.0/16"
    "172.16.0.0/12"
    "192.0.0.0/24"
    "192.168.0.0/16"
    "198.18.0.0/15"
    "224.0.0.0/3"
  ];

  # Its own table, at a priority ahead of the iptables firewall: that one opens
  # SSH, mosh and the slicer ports on *every* interface, and Docker turns on
  # forwarding. A drop here is final whatever those say. (networking.nftables
  # would replace the iptables firewall and break Docker, so it stays off.)
  ruleset = pkgs.writeText "evalbox.nft" ''
    table inet evalbox
    delete table inet evalbox
    table inet evalbox {
      chain input {
        type filter hook input priority -150; policy accept;
        ip daddr ${net.service} iifname != "evalbox*" iifname != "lo" drop
        iifname != "evalbox*" accept
    ${lib.concatMapStrings (s: ''
      ${"    "}iifname "${s.tap}" ip saddr != ${s.ip} drop
    '') net.slots}    meta nfproto ipv6 drop
        ct state established accept
        ip daddr ${net.service} tcp dport { ${toString net.egressPort}, ${toString net.llmPort} } accept
        drop
      }
      chain forward {
        type filter hook forward priority -150; policy accept;
        iifname "evalbox*" drop
        oifname "evalbox*" drop
      }
      # The egress proxy resolves names itself, so an allowed name could point
      # at the LAN or tailnet. Checked here, on the address really dialled.
      chain egress {
        ct state established accept
        meta l4proto { tcp, udp } th dport 53 accept
        meta nfproto ipv6 reject
        ip daddr { ${lib.concatStringsSep ", " blocked} } reject
        tcp dport { 80, 443 } accept
        reject
      }
      # ⚠ Match the proxy's uid, never `skuid != … accept`: packets the kernel
      # sends itself have no uid and match neither, so the host's IPv6 neighbour
      # discovery would land in the rejects.
      chain output {
        type filter hook output priority -150; policy accept;
        meta skuid "evalbox-egress" jump egress
      }
    }
  '';

  # Idempotent, so a reload never pulls a tap out from under a running VM.
  netUp = pkgs.writeShellScript "evalbox-net-up" ''
    set -euo pipefail
    ${pkgs.nftables}/bin/nft -f ${ruleset}
    [ -e /sys/class/net/evalbox-svc ] || ${ip} link add evalbox-svc type dummy
    ${ip} addr replace ${net.service}/32 dev evalbox-svc
    ${ip} link set evalbox-svc up
    ${lib.concatMapStrings (s: ''
      [ -e /sys/class/net/${s.tap} ] \
        || ${ip} tuntap add name ${s.tap} mode tap user evalbox vnet_hdr ${lib.optionalString (cfg.vcpu > 1) "multi_queue"}
      echo 1 > /proc/sys/net/ipv6/conf/${s.tap}/disable_ipv6 || true
      ${ip} link set ${s.tap} up
      ${ip} route replace ${s.ip}/32 dev ${s.tap} src ${net.service}
    '') net.slots}
  '';

  squidConf = pkgs.writeText "evalbox-squid.conf" ''
    http_port ${net.service}:${toString net.egressPort}
    pid_filename none
    cache deny all
    cache_log /dev/null
    access_log stdio:${logs}/egress/access.log
    coredump_dir /var/empty
    shutdown_lifetime 1 seconds
    forwarded_for delete
    via off

    acl web port 80 443
    acl tls port 443
    acl CONNECT method CONNECT
    http_access deny !web
    http_access deny CONNECT !tls
    # -n: match the name as given, never by reverse lookup.
    ${eachSlot (n: ip: ''
      acl slot${n} src ${ip}/32
      acl allow${n} dstdomain -n "/run/evalbox/${n}/allow"
      http_access deny slot${n} !allow${n}
    '')}
    # The packet filter enforces this too; here it fails at once, with a reason.
    acl private dst ${privateNets} ::1 fc00::/7 fe80::/10
    http_access deny private
    ${eachSlot (n: _: "http_access allow slot${n}\n")}
    http_access deny all
  '';

  # `evalbox provider add` writes providers/<name>.caddy and <name>.key. The
  # key is read per request through {file.…}, so it is never part of a config
  # Caddy could save (persist_config) or hand out (admin).
  caddyfile = pkgs.writeText "evalbox-llm.caddyfile" ''
    {
      admin off
      persist_config off
      auto_https off
      log {
        output file ${logs}/llm/error.log
        level ERROR
      }
    }
    http://${net.service}:${toString net.llmPort} {
      bind ${net.service}
      log {
        output file ${logs}/llm/access.log {
          roll_size 20MiB
          roll_keep 5
        }
        format filter {
          request>headers delete
          resp_headers delete
          request>uri query {
            delete key
          }
        }
      }
      @vm remote_ip ${lib.concatMapStringsSep " " (s: s.ip) net.slots}
      handle @vm {
        import ${cfg.stateDir}/providers/*.caddy
        respond "evalbox: no such model provider" 404
      }
      abort
    }
  '';

  hardened = {
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    ProtectControlGroups = true;
    RestrictNamespaces = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
    RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" ];
  };
in
{
  users.groups = {
    evalbox-egress = { };
    evalbox-llm = { };
  };
  users.users = {
    evalbox-egress = {
      isSystemUser = true;
      group = "evalbox-egress";
    };
    evalbox-llm = {
      isSystemUser = true;
      group = "evalbox-llm";
    };
  };

  networking.networkmanager.unmanaged = [ "interface-name:evalbox*" ];

  # The iptables firewall still has its own say after the table above.
  networking.firewall.interfaces = lib.listToAttrs (map
    (s: lib.nameValuePair s.tap {
      allowedTCPPorts = [ net.egressPort net.llmPort ];
    })
    net.slots);

  systemd.tmpfiles.rules = [
    "d ${logs} 0711 root root - -"
    "d ${logs}/egress 0750 evalbox-egress evalbox-egress - -"
    "d ${logs}/llm 0750 evalbox-llm evalbox-llm - -"
  ] ++ lib.concatMap
    (s: [
      "d /run/evalbox/${toString s.index} 0755 root root - -"
      "d /run/evalbox/${toString s.index}/vm 0750 evalbox evalbox - -"
      "f /run/evalbox/${toString s.index}/allow 0644 root root - -"
    ])
    net.slots;

  systemd.services = {
    evalbox-net = {
      description = "Eval sandbox links and packet filter";
      after = [ "network-pre.target" "firewall.service" ];
      wantedBy = [ "multi-user.target" ];
      reloadIfChanged = true;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = netUp;
        ExecReload = netUp;
      };
    };

    evalbox-egress = {
      description = "Eval sandbox allowlisting proxy";
      requires = [ "evalbox-net.service" ];
      after = [ "evalbox-net.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = hardened // {
        User = "evalbox-egress";
        Group = "evalbox-egress";
        ReadWritePaths = [ "${logs}/egress" ];
        ExecStart = "${pkgs.squid}/bin/squid -N -f ${squidConf}";
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
        Restart = "on-failure";
      };
    };

    evalbox-llm = {
      description = "Eval sandbox model-API proxy";
      requires = [ "evalbox-net.service" ];
      after = [ "evalbox-net.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      environment.XDG_DATA_HOME = "/run/evalbox-llm";
      serviceConfig = hardened // {
        User = "evalbox-llm";
        Group = "evalbox-llm";
        RuntimeDirectory = "evalbox-llm";
        ReadWritePaths = [ "${logs}/llm" ];
        ExecStart = "${pkgs.caddy}/bin/caddy run --adapter caddyfile --config ${caddyfile}";
        Restart = "on-failure";
      };
    };
  };
}
