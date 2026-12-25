{ config, pkgs, lib, ... }:

let
  cfg = config.homelab.fleetSmoke;

  # Each default follows what the host already runs, so enabling the module is
  # usually all a host needs; `or` keeps it evaluating on hosts without nixflix,
  # Dux or Traefik's dashboard router.
  prowlarrOn = config.nixflix.prowlarr.enable or false;
  flaresolverrOn = config.nixflix.flaresolverr.enable or false;
  dmsOn = config.programs.dank-material-shell.enable or false;
  duxFilesOn = config.programs.dux-files.enable or false;

  nullable = lib.types.nullOr lib.types.str;
  orEmpty = v: if v == null then "" else v;

  settings = {
    SMOKE_TRAEFIK_API_HOST = orEmpty cfg.traefikApiHost;
    SMOKE_FLARESOLVERR_URL = orEmpty cfg.flaresolverrUrl;
    SMOKE_PROWLARR_URL = orEmpty cfg.prowlarr.url;
    SMOKE_PROWLARR_KEY_FILE = orEmpty cfg.prowlarr.apiKeyFile;
    SMOKE_OLLAMA_URL = orEmpty cfg.ollama.url;
    SMOKE_OLLAMA_GPU = lib.optionalString cfg.ollama.gpu "1";
    SMOKE_USER = orEmpty cfg.user;
    SMOKE_DMS_QT_SH = lib.optionalString cfg.duxShell
      "${config.programs.dank-material-shell.package}/share/quickshell/dms/scripts/qt.sh";
    SMOKE_DUX_FILES_PKG = lib.optionalString cfg.duxFiles "${config.programs.dux-files.package}";
    SMOKE_DUX_FILES_DESKTOP = "dev.duxlabs.files.desktop";
    SMOKE_HUSHMIC = lib.optionalString cfg.hushmic "1";
  };

  fleetSmoke = pkgs.writeShellApplication {
    name = "fleet-smoke";
    runtimeInputs =
      (with pkgs; [
        coreutils
        curl
        jq
        gawk
        gnugrep
        findutils
        util-linux
        systemd
        getent
      ])
      ++ lib.optionals (cfg.user != null) [ pkgs.xdg-utils pkgs.libnotify pkgs.pulseaudio ]
      ++ lib.optional cfg.duxShell config.programs.niri.package;
    text =
      lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${lib.escapeShellArg v}\n") settings)
      + builtins.readFile ./fleet-smoke.sh;
  };
in
{
  # ── fleet-smoke: post-switch checks ─────────────────────────────────────────
  # `ssh <host> fleet-smoke` after a switch. Automates the "after the switch,
  # check…" lists in PR bodies; what still needs a person is in
  # docs/POST-SWITCH-CHECKS.md. On demand only: run at boot, the services it
  # probes are still starting and it would cry wolf.

  options.homelab.fleetSmoke = {
    enable = lib.mkEnableOption "the fleet-smoke post-switch check command";

    user = lib.mkOption {
      type = nullable;
      default = null;
      description = "Graphical user whose session is checked; null skips session checks.";
    };

    traefikApiHost = lib.mkOption {
      type = nullable;
      default =
        let rule = config.services.traefik.dynamicConfigOptions.http.routers.dashboard.rule or null;
        in if rule == null then null else lib.head (builtins.match "Host\\(`([^`]+)`\\)" rule);
      defaultText = lib.literalMD "the host of the `dashboard` router, if any";
      description = "Host serving Traefik's API (api@internal) on :443; null skips the Traefik check.";
    };

    flaresolverrUrl = lib.mkOption {
      type = nullable;
      default =
        if flaresolverrOn then "http://127.0.0.1:${toString config.nixflix.flaresolverr.port}" else null;
      defaultText = lib.literalMD "nixflix's FlareSolverr, when enabled";
      description = "FlareSolverr base URL.";
    };

    prowlarr = {
      url = lib.mkOption {
        type = nullable;
        default =
          if prowlarrOn then "http://127.0.0.1:${toString config.nixflix.prowlarr.config.hostConfig.port}" else null;
        defaultText = lib.literalMD "nixflix's Prowlarr, when enabled";
        description = "Prowlarr base URL; its indexer test also exercises FlareSolverr.";
      };
      apiKeyFile = lib.mkOption {
        type = nullable;
        default = if prowlarrOn then config.sops.secrets."nixflix/prowlarrApiKey".path else null;
        defaultText = lib.literalMD "the `nixflix/prowlarrApiKey` sops secret";
        description = "File holding Prowlarr's API key.";
      };
    };

    ollama = {
      url = lib.mkOption {
        type = nullable;
        default =
          if config.services.ollama.enable then
            "http://${config.services.ollama.host}:${toString config.services.ollama.port}"
          else
            null;
        defaultText = lib.literalMD "the local Ollama, when enabled";
        description = "Ollama base URL.";
      };
      gpu = lib.mkOption {
        type = lib.types.bool;
        default = lib.elem "nvidia" config.services.xserver.videoDrivers;
        defaultText = lib.literalMD "true on NVIDIA hosts";
        description = "Fail when a model loads onto the CPU instead of the GPU.";
      };
    };

    duxShell = lib.mkOption {
      type = lib.types.bool;
      default = dmsOn && cfg.user != null;
      defaultText = lib.literalMD "true when Dux Shell is enabled and `user` is set";
      description = "Check Dux Shell's notifications, tray and Qt colour script in a niri session.";
    };

    duxFiles = lib.mkOption {
      type = lib.types.bool;
      default = duxFilesOn && cfg.user != null;
      defaultText = lib.literalMD "true when Dux Files is enabled and `user` is set";
      description = "Check Dux Files handles folders and \"show in folder\".";
    };

    hushmic = lib.mkOption {
      type = lib.types.bool;
      default = config.systemd.user.services ? hushmic && cfg.user != null;
      defaultText = lib.literalMD "true when the hushmic user service exists and `user` is set";
      description = "Check HushMic's virtual microphone is in PipeWire.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ fleetSmoke ];
  };
}
