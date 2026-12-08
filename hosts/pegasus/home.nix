{ config, osConfig, pkgs, lib, claudeDesktop, askimoDesktop, zenBrowser, operaBrowser, kimiCli, hermesAgent, pkgsApps, ... }:

let
  # Built against pkgsApps, the nixpkgs Orca comes from, so the plugin's
  # libstdc++/OpenSSL match the process that dlopens it.
  openBambooNetworking = pkgsApps.callPackage ../../pkgs/open-bamboo-networking.nix { };
  # Orca 2.5 keys the plugin by its AA.BB.CC series (02.03.00), not the build.
  orcaPluginSeries = lib.substring 0 8 openBambooNetworking.pluginVersion;
  # Stands in for libnvcuvid in Discord's sandbox: refuses NVDEC decoders and
  # passes everything else (NVENC's private calls) to the real library, which
  # the sandbox binds over lib/real/. 801 = CUDA_ERROR_NOT_SUPPORTED.
  nvcuvidNoDecode = pkgsApps.runCommandCC "libnvcuvid-nodecode" { } ''
    mkdir -p $out/lib/real
    : > empty.c
    $CC -shared -Wl,-soname,libnvcuvid-real.so -o $out/lib/real/libnvcuvid-real.so empty.c
    cat > shim.c <<'C'
    int cuvidCreateDecoder(void *decoder, void *info) { return 801; }
    int cuvidGetDecoderCaps(void *caps) { return 801; }
    C
    $CC -shared -fPIC -Wl,-soname,libnvcuvid.so.1 -Wl,--no-as-needed \
      -L$out/lib/real -lnvcuvid-real -Wl,-rpath,$out/lib/real \
      -o $out/lib/libnvcuvid.so.1 shim.c
  '';
in
{
  imports = [
    ../../modules/home/common.nix
    ./niri-settings.nix
  ];

  home.username = "z";
  home.homeDirectory = "/home/z";

  home.sessionVariables = {
    SOPS_AGE_KEY_FILE = "${config.home.homeDirectory}/.config/sops/age/keys.txt";
  };

  # Host-specific aliases, layered on modules/home/common.nix's shared set.
  # home.shellAliases, NOT programs.bash.shellAliases — interactive-zsh.nix
  # execs every interactive bash into zsh, so bash-specific aliases never fire.
  programs.bash.enable = true;
  #
  # ⚠ The ipmi-tower-*/unlock-* recovery aliases are deliberately duplicated
  # with hosts/serenity/home.nix (different repo paths anyway), so neither
  # admin box being down blocks recovering the others — hosts/galactica/
  # PLATFORM.md §2 has the rationale and the raw BMC address fallback.
  home.shellAliases = {
    nrs = "sudo nixos-rebuild switch --flake ~/nixos-config#pegasus";
    nrt = "sudo nixos-rebuild test --flake ~/nixos-config#pegasus";
    npull = "~/nixos-config/scripts/npull.sh";
    # A script, not "npull && nrs" — an alias would put the PR number on nrs.
    npullnrs = "~/nixos-config/scripts/npull-rebuild.sh nixos-rebuild pegasus";
    ipmi-tower = ''~/nixos-config/scripts/ipmi-remote.sh run towerbmc.internal "op://System Keys/tower ipmi/password"'';
    ipmi-tower-open-tty = ''~/nixos-config/scripts/ipmi-remote.sh console towerbmc.internal "op://System Keys/tower ipmi/password"'';
    ipmi-tower-set-bios-next-boot = ''~/nixos-config/scripts/ipmi-remote.sh bios-next-boot towerbmc.internal "op://System Keys/tower ipmi/password"'';
    # "tower", not "galactica" — these aliases are about the physical box, and
    # the fleet name / service name are deliberately decoupled (galactica's
    # DECISIONS.md §2).
    unlock-tower = ''~/nixos-config/scripts/luks-unlock-remote.sh tower.internal "op://System Keys/tower luks/password"'';
    unlock-memory-alpha = ''~/nixos-config/scripts/luks-unlock-remote.sh memory-alpha.internal "op://System Keys/memory-alpha luks/password"'';
    dms-settings-snapshot = "~/nixos-config/scripts/dms-settings.sh snapshot";
    dms-settings-restore = "~/nixos-config/scripts/dms-settings.sh restore";
    dms-settings-diff = "~/nixos-config/scripts/dms-settings.sh diff";
  };

  # ── Desktop apps ────────────────────────────────────────────────────────────
  # allowUnfree is already set globally in modules/nixos/common.nix, which
  # pegasus imports — vscode/google-chrome/vivaldi/1Password/discord/spotify/
  # obsidian/operaBrowser are all unfree and need it; firefox/signal-desktop/
  # openscad/streamdeck-ui/floorp-bin/zenBrowser are free/open. `pkgsApps.*`
  # (the nixpkgs-apps input, see flake.nix) is a separate instance with its
  # own allowUnfree — ticktick and bambu-studio there are unfree. Browsers
  # and web-facing Electron apps come from it too (DECISIONS.md: "Exposed
  # apps on the fast lane").
  #
  # Brain.fm was left out — no nixpkgs package, no native Linux client
  # anywhere (subscription web app only); usable via firefox/chrome.
  home.packages = with pkgs; [
    sl # for the inevitable `sl` typo
    vscode
    pkgsApps.google-chrome
    firefox
    pkgsApps.vivaldi
    # nixpkgs' upstream `floorp` was replaced with this prebuilt variant —
    # building it from source became unfeasible starting with its 12.x line.
    floorp-bin
    claude-code
    antigravity
    # Google's terminal coding agent, the CLI counterpart to claude-code
    # above — nixpkgs' own npm-sourced build (gemini-cli-bin, the prebuilt
    # binary variant, also exists but isn't used here for the same
    # build-from-source-when-available reason claude-code isn't the -bin
    # variant either).
    gemini-cli
    # More terminal coding agents. On the app lane: they ship weekly and the
    # release's copies are months behind. Kimi and Hermes aren't in nixpkgs
    # and come from their upstream flakes (flake.nix; Hermes on its own pin).
    pkgsApps.codex
    pkgsApps.github-copilot-cli
    pkgsApps.opencode
    pkgsApps.pi-coding-agent
    pkgsApps.qwen-code
    kimiCli
    hermesAgent
    # ChatGPT desktop: nixpkgs' `chatgpt` package unpacks a .dmg and is
    # darwin-only (see hosts/serenity, via modules/darwin/homebrew.nix) —
    # OpenAI ships no official Linux client. The only Linux option is a
    # third-party repackaging of the extracted macOS Electron app, which
    # re-hosts a proprietary binary outside OpenAI's own build pipeline —
    # not worth the trust trade for a client that's also just a browser tab
    # away. Same call as Brain.fm below: web app via firefox/chrome.

    # NVDEC segfaults Discord's renderer mid-call, so inside Discord's sandbox
    # only, libnvcuvid is swapped for nvcuvidNoDecode: decode falls back to
    # software, NVENC keeps working, and 1.0.171's screenshare needs NVENC
    # (MANUAL-STEPS.md §21). bwrap won't mount over a symlink, hence readlink
    # at launch.
    (pkgsApps.discord.override {
      buildFHSEnv = args: pkgsApps.buildFHSEnv (args // {
        extraBwrapArgs = [
          ''--ro-bind "$(${pkgs.coreutils}/bin/readlink -f /run/opengl-driver/lib/libnvcuvid.so.1)" ${nvcuvidNoDecode}/lib/real/libnvcuvid-real.so''
          ''--ro-bind ${nvcuvidNoDecode}/lib/libnvcuvid.so.1 "$(${pkgs.coreutils}/bin/readlink -f /run/opengl-driver/lib/libnvcuvid.so.1)"''
        ];
      });
      # The build_info.json half of nixpkgs#596428: from 1.0.171 Discord only
      # finds its bundled modules through it. Drop once the lane carries it (#291).
      unwrappedDiscord = pkgsApps.discord.unwrappedDiscord.overrideAttrs (old: {
        nativeBuildInputs = old.nativeBuildInputs ++ [ pkgsApps.jq ];
        postInstall = (old.postInstall or "") + ''
          for app in $out/opt/*/; do
            jq --arg root "''${app}modules" '. + { disableUpdater: true, localModulesRoot: $root }' \
              "$app/resources/build_info.json" > build_info.json
            install -m444 build_info.json "$app/resources/build_info.json"
          done
        '';
      });
    })
    pkgsApps.ferdium
    pkgsApps.signal-desktop
    pkgsApps.slack
    openscad
    obsidian
    spotify
    # Ahead of nixpkgs-apps (8.0.11 on unstable) — drop once it catches up.
    (pkgsApps.ticktick.overrideAttrs (finalAttrs: _old: {
      version = "8.0.20";
      src = fetchurl {
        url = "https://d2atcrkye2ik4e.cloudfront.net/download/linux/linux_deb_x64/ticktick-${finalAttrs.version}-amd64.deb";
        hash = "sha256-+XDYvG0qR9P2S68Rd+z3RhLD/jvGB3a7nDyvj2awNGc=";
      };
    }))
    prusa-slicer
    jellyfin-desktop
    vlc

    thunderbird
    protonmail-bridge-gui

    # file managers
    nemo
    nautilus
    thunar

    # itch.io's official client — handles login/library/downloads/updates.
    # lutris has no native itch.io integration (no account sync), so this is
    # the actual client, not a duplicate of lutris's job.
    itch

    # Qt6 build (not plain libreoffice) for native Plasma 6 theming/integration
    # rather than pulling in GTK.
    libreoffice-qt6
    gnumeric

    # Elgato Stream Deck control — needs the udev rule in
    # hosts/pegasus/configuration.nix for non-root USB access.
    streamdeck-ui

    # Streaming/capture — added alongside streamdeck-ui, which is otherwise a
    # control surface with nothing to control.
    obs-studio

    # GPU monitoring — htop-equivalent for the 4070, useful for confirming
    # ollama.nix's gaming-drain oneshot is actually freeing VRAM/compute.
    nvtopPackages.nvidia

    # Monitor control over DDC/CI (brightness, input source, etc. from the
    # CLI, no on-screen-display fumbling). Needs the hardware.i2c.enable
    # wiring in hosts/pegasus/configuration.nix and the NVIDIA software-I2C
    # registry fix in modules/nixos/nvidia.nix — see those for why.
    ddcutil

    # IPMI/BMC out-of-band management client — ipmi-sensors, ipmipower,
    # ipmiconsole (SOL), bmc-info. Same toolset as on serenity. Pegasus is a
    # consumer desktop board with no BMC, so this is the LAN client for
    # reaching other machines' BMCs, not local hardware monitoring; the
    # local-access tools would additionally need /dev/ipmi0, which means the
    # ipmi kernel modules and root (or a udev rule) — deliberately not wired
    # up here since there's nothing on this box to talk to.
    #
    # On both this machine and serenity deliberately, so neither one being
    # down blocks recovering the other — which is the case that matters, since
    # the thing being recovered is Tower's LUKS prompt over serial-over-LAN.
    # See hosts/galactica/PLATFORM.md §2 for the invocations and the
    # FreeIPMI-not-ipmitool rationale.
    freeipmi

    expect

    # Desktop GUI for Borg.
    vorta

    # Archive handling — wasn't anywhere in the package set (system or home).
    unzip
    p7zip

    # RAR extraction — NOT covered by p7zip above (nixpkgs strips its RAR
    # codec, so `7z x foo.rar` fails confusingly) nor by bsdtar (no RAR5).
    # Also what makes RAR appear in Ark, whose cli plugin shells out to the
    # `unrar` binary on $PATH. Unfree, extract-only by license.
    unrar

    # Winetricks operations scoped to a specific Proton prefix — common
    # companion to protonup-qt/lutris for troubleshooting individual games.
    protontricks

    # Epic/GOG/Amazon Prime Gaming — same rationale as itch above: lutris has
    # no native store integration for these either.
    heroic

    # Native mod manager (Nexus downloads, LOOT load order) for Skyrim SE,
    # Starfield and Cyberpunk. Vortex is Windows-only and the Nexus Mods App
    # was discontinued — DECISIONS.md "Limo as the mod manager".
    limo

    # Parametric GUI CAD, pairs with openscad (script-only) in the 3D-printing
    # pipeline.
    freecad

    # General-Wine-prefix tooling (not Steam/Proton — protontricks above
    # covers that). Needed for the Lutris-managed Fusion 360 install: yad
    # resolves some known installer issues, winetricks handles dependency
    # setup outside a Proton prefix.
    winetricks
    yad

    # GPU-accelerated terminal emulators. kitty itself is declared via
    # programs.kitty below now (not here) — see that block for why.
    ghostty

    # Terminal multiplexer — mosh (hosts/pegasus/configuration.nix) survives
    # roaming/sleep but not a dropped SSH-adjacent connection outright; zellij
    # keeps panes/sessions alive across either.
    zellij

    # Doxie Q2 (DX320) scan management — the scanner itself needs no driver
    # (mounts as plain USB mass storage; Wi-Fi direct-to-cloud setup is the
    # one piece still gated behind the proprietary Mac/Windows app). naps2
    # covers the rest of what Doxie's own desktop app would otherwise do:
    # organizing/renaming/combining scans into PDFs.
    naps2

    # PDF reading — Okular (full-featured: annotation, forms, signing) already
    # rides in for free via services.desktopManager.plasma6.enable in
    # modules/nixos/desktop-plasma.nix (confirmed against nixpkgs' plasma6.nix
    # module: it's in plasma6's default optionalPackages set, and this repo
    # never sets environment.plasma6.excludePackages). Zathura is the
    # deliberate lightweight/keyboard-driven alternative for quick reads under
    # niri — not a duplicate, a different tool for a different moment.
    zathura

    # wl-paste, for the swappy screenshot-annotation bind below — niri's own
    # wiki examples use wl-clipboard the same way (piping wl-paste into
    # another program). See programs.swappy below and the Mod+Shift+S bind in
    # niri-settings.nix.
    wl-clipboard

    # ── Replicated from Serenity's /Applications ──────────────────────────────
    calibre # ebook library management
    # makemkv parked: upstream's download origin is unreachable, which fails
    # the source fetch and blocks nrs. Re-add once it fetches again.
    filebot # media file renaming/organizing, same media stack
    arduino-ide
    proton-vpn # renamed from protonvpn-gui upstream
    protonmail-desktop
    dropbox
    pkgsApps.zoom-us # NOT `zoom` — that's an unrelated Z-code/interactive-fiction player
    prismlauncher # Minecraft — better-maintained than the bare official launcher on Linux
    zeal # offline API docs, the real Linux equivalent of Dash
    speedtest-cli
    jetbrains-toolbox
    teams-for-linux # Microsoft dropped their own Linux client; this is the maintained community one
    android-file-transfer
    affine

    # Local LLM inference GUI — pairs with the RTX 4070 and the existing
    # ollama.nix setup for a GUI-driven alternative to the CLI.
    lmstudio

    # ykman CLI — Yubico dropped the GUI (yubikey-manager-qt) upstream in
    # favor of this; pairs with the PAM/udev setup in modules/nixos/yubikey.nix.
    yubikey-manager

    # Logitech webcam control. cameractrls has a genuine Logitech extension
    # (BRIO field-of-view, LED mode/frequency, relative pan/tilt, PTZ
    # presets) — the real equivalent of Logi Tune/Logitech Capture's settings
    # panel, not just a generic V4L2 GUI. v4l-utils underneath it for
    # v4l2-ctl (scripting/one-off tweaks). webcamoid for background-blur/
    # virtual-background effects on video calls outside OBS.
    cameractrls-gtk4
    v4l-utils
    webcamoid

    # Alfred-style launchers — both installed to compare hands-on. See
    # DECISIONS.md for the writeup: Albert
    # relicensed to proprietary freeware at v0.21.0 (disputed legitimacy,
    # hence nixpkgs' license = unfree), Vicinae is GPL-3.0 and runs actual
    # Raycast extensions natively.
    albert
    vicinae
  ] ++ [
    # Claude Desktop — not in nixpkgs (Anthropic's official Linux beta only
    # shipped 2026-06-30, too recent). claudeDesktop comes from the
    # claude-desktop-debian flake input via home-manager.extraSpecialArgs in
    # flake.nix — the FHS-wrapped variant, needed for MCP servers to work
    # (they shell out to npx/uvx/etc. expecting a standard FHS layout).
    # Upstream's env has no python3 and no hook to add packages, so it rides
    # in on the `uv` argument — the env's /usr/bin gets both.
    (claudeDesktop.override {
      uv = pkgs.symlinkJoin { name = "uv-with-python3"; paths = [ pkgs.uv pkgs.python3 ]; };
    })
    # Askimo — multi-LLM desktop chat client (ChatGPT/Claude/Gemini/Ollama),
    # not in nixpkgs. askimoDesktop comes from pkgs/askimo.nix via
    # home-manager.extraSpecialArgs in flake.nix — see that file's comment
    # and pkgs/askimo.nix itself for why it's a hand-written derivation
    # rather than a flake input like claudeDesktop above.
    askimoDesktop
    # Zen — no nixpkgs package at all. zenBrowser comes from the zen-browser
    # flake input via home-manager.extraSpecialArgs in flake.nix — see that
    # file's comment.
    zenBrowser
    # Opera — nixpkgs dropped its own `opera` derivation outright. operaBrowser
    # comes from the opera-flake input (the same derivation, carried forward
    # by a former nixpkgs maintainer) via home-manager.extraSpecialArgs in
    # flake.nix.
    operaBrowser
    # withNvidiaGLWorkaround fixes the blank Prepare/Preview build plate on
    # this host's NVIDIA GPU (nixpkgs#522161) — keep it.
    (pkgsApps.bambu-studio.override { withNvidiaGLWorkaround = true; })
    # No GL workaround (its Zink route regresses Orca; DECISIONS.md), but its
    # WebKit pages render black on NVIDIA without this one variable.
    # Bambuddy's CA: Orca's network plugin trusts printers only via the
    # printer.cer under its compiled-in resources dir, so bwrap binds a patched
    # copy over it and the cached package is kept (DECISIONS.md, MANUAL-STEPS §#166).
    (let
      orca = pkgsApps.orca-slicer;
      cer = "${orca}/share/OrcaSlicer/cert/printer.cer";
      patchedCer = pkgs.runCommand "orca-printer.cer" { } ''
        # Else bwrap would cover a printer.cer Orca no longer reads.
        grep -rqF "${orca}/share/OrcaSlicer" ${orca}/bin \
          || { echo "orca-slicer: binary no longer names ${orca}/share/OrcaSlicer" >&2; exit 1; }
        cat ${cer} > $out
        [ -z "$(tail -c1 $out)" ] || echo >> $out
        cat ${../../certs/bambuddy-vp-ca.crt} >> $out
      '';
    in pkgs.symlinkJoin {
      inherit (orca) name meta;
      paths = [ orca ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        rm $out/bin/orca-slicer
        makeWrapper ${pkgs.bubblewrap}/bin/bwrap $out/bin/orca-slicer \
          --add-flags "--dev-bind / / --ro-bind ${patchedCer} ${cer} -- ${orca}/bin/orca-slicer" \
          --set WEBKIT_DISABLE_DMABUF_RENDERER 1
      '';
    })
  ];

  # ── Java 21 (LTS) for tech screens ──────────────────────────────────────────
  # programs.java rather than a bare package so JAVA_HOME is set for IDEs and
  # build tools. Release nixpkgs: a toolchain, not an app-lane app.
  programs.java = {
    enable = true;
    package = pkgs.jdk21;
  };

  # ── Go toolchain ────────────────────────────────────────────────────────────
  # Release nixpkgs, like Java above: a toolchain, not an app-lane app.
  # `go install` lands in ~/go/bin, which HM's module doesn't put on PATH.
  programs.go.enable = true;
  home.sessionPath = [ "${config.home.homeDirectory}/go/bin" ];

  # ── kitty: launch zsh directly, not the login shell ─────────────────────────
  # Login shell stays bash (predictable non-interactive `ssh z@host cmd`
  # semantics — interactive-zsh.nix) and interactive bash execs into zsh
  # anyway; pointing kitty at zsh directly just skips that hop. But skipping
  # the hop also skips the `export SHELL=zsh` that lives in that bash exec, so
  # $SHELL would otherwise still read the inherited login-shell value (bash);
  # set it explicitly here to match the shell kitty actually runs.
  programs.kitty = {
    enable = true;
    settings.shell = "${pkgs.zsh}/bin/zsh";
    environment.SHELL = "${pkgs.zsh}/bin/zsh";

    # ── tmux-style directional splits ─────────────────────────────────────────
    # `splits` leads enabled_layouts: it is the startup layout, and
    # --location=hsplit/vsplit are ignored by every other layout. `*` keeps the
    # rest reachable by name. --cwd=current makes a pane inherit the cwd, not
    # $HOME. The arrows and ctrl+shift+l shadow stock binds, each of which
    # keeps a fallback — DECISIONS.md has the key audit.
    settings.enabled_layouts = "splits,*";
    keybindings = {
      "ctrl+shift+d" = "launch --location=hsplit --cwd=current";
      "ctrl+shift+backslash" = "launch --location=vsplit --cwd=current";
      "ctrl+shift+left" = "neighboring_window left";
      "ctrl+shift+right" = "neighboring_window right";
      "ctrl+shift+up" = "neighboring_window up";
      "ctrl+shift+down" = "neighboring_window down";

      # Rebound from kitty's own ctrl+shift+f3 — keeps the palette off the
      # F-key row and matches the Alt+Space launcher bind above.
      "ctrl+shift+space" = "command_palette";

      # Layout switching. ctrl+shift+l replaces stock next_layout with a
      # two-state zoom flip; the jumps are bound rather than left to the
      # palette because only a mapped binding carries its argument there.
      "ctrl+shift+l" = "toggle_layout stack";
      "ctrl+shift+m>s" = "goto_layout splits";
      "ctrl+shift+m>t" = "goto_layout tall";
      "ctrl+shift+m>f" = "goto_layout fat";
      "ctrl+shift+m>g" = "goto_layout grid";
      "ctrl+shift+m>v" = "goto_layout vertical";
      "ctrl+shift+m>h" = "goto_layout horizontal";
      "ctrl+shift+m>k" = "goto_layout stack";
    };
  };

  # ── Screenshot annotation (swappy) ──────────────────────────────────────────
  # niri's own Print/Ctrl+Print/Alt+Print binds (niri-settings.nix) already do
  # the actual *capturing* — niri implements screenshot capture itself at the
  # compositor level (confirmed against niri's own wiki, Configuration:-Key-
  # Bindings.md: "The screenshot is both stored to the clipboard and saved to
  # disk"), so no grim/slurp is needed here, unlike on sway/Hyprland. swappy
  # only adds a markup step on top: Mod+Shift+S (niri-settings.nix) pipes
  # whatever niri just put on the clipboard into swappy for annotation
  # (arrows/boxes/text/blur); swappy's own Ctrl+S then saves the edited copy
  # to save_dir below, separately from niri's own screenshot-path.
  programs.swappy = {
    enable = true;
    settings.Default = {
      save_dir = "$HOME/Pictures/Screenshots";
      save_filename_format = "swappy-%Y%m%d-%H%M%S.png";
    };
  };

  # ── Declarative Plasma 6 (plasma-manager) ───────────────────────────────────
  # plasma-manager's HM module is wired in via home-manager.sharedModules in
  # flake.nix. This is a minimal starting point — Plasma writes a lot of state,
  # so grow this incrementally (export current settings with `plasma-manager`'s
  # rc2nix). See hosts/pegasus/DECISIONS.md.
  programs.plasma = {
    enable = true;
    workspace.lookAndFeel = "org.kde.breezedark.desktop";

    # Freed up for Albert/Vicinae (2026-07-12) — both installed above.
    krunner.shortcuts = {
      launch = "none";
      runCommandOnClipboard = "none";
    };

    # Kickoff's "Activate Application Launcher" action — registered as a
    # plain KGlobalAccel shortcut on the plasmashell component (confirmed via
    # plasma-workspace's shellcorona.cpp: default binds both Meta and
    # Alt+F1), not a KWin-level "modifier-only" mechanism. Clearing this
    # frees the bare Meta key for Vicinae below.
    shortcuts."plasmashell" = {
      "activate application launcher" = "none";
    };

    # vicinae-toggle's binding, explicit — NOT via X-KDE-Shortcuts on the
    # desktop entry below: that auto-application is unreliable AND resets
    # other services' shortcuts whenever ksycoca rebuilds. Writing
    # kglobalshortcutsrc explicitly is the one mechanism proven reliable.
    shortcuts."services/vicinae-toggle.desktop" = {
      _launch = "Alt+Space";
    };
  };

  # ── Default browser: Vivaldi ───────────────────────────────────────────────
  # Nothing in the fleet defined a default browser, so links from other apps
  # had no handler at all. The desktop id is `vivaldi-stable.desktop`, not
  # `vivaldi.desktop`: nixpkgs rewrites the contents of the .deb's desktop
  # file but never renames it. Pairs with the Mod+B bind in niri-settings.nix.
  xdg.mimeApps =
    let
      vivaldi = [ "vivaldi-stable.desktop" ];
      # Dux Files claims these too and sorts ahead of Ark in mimeinfo.cache,
      # where it would extract on open instead of showing the archive.
      archives = lib.genAttrs [
        "application/zip" "application/x-tar" "application/gzip"
        "application/x-compressed-tar" "application/x-bzip2"
        "application/x-bzip2-compressed-tar" "application/x-xz"
        "application/x-xz-compressed-tar" "application/zstd"
        "application/x-zstd-compressed-tar" "application/x-lzma"
        "application/x-lzma-compressed-tar" "application/x-7z-compressed"
        "application/vnd.rar" "application/x-cpio"
      ] (_: [ "org.kde.ark.desktop" ]);
    in
    {
      enable = true;
      defaultApplications = {
        "text/html" = vivaldi;
        "x-scheme-handler/http" = vivaldi;
        "x-scheme-handler/https" = vivaldi;
        "x-scheme-handler/about" = vivaldi;
        "x-scheme-handler/unknown" = vivaldi;
        # Dux Files (modules/nixos/dux-files.nix) opens folders.
        "inode/directory" = [ "dev.duxlabs.files.desktop" ];
        # Ferdium's login callback.
        "x-scheme-handler/ferdium" = [ "ferdium.desktop" ];
      } // archives;
      # "Open with" entries, not defaults.
      associations.added = {
        "application/pdf" = [ "com.google.Chrome.desktop" ];
        "application/x-extension-ics" = [ "thunderbird.desktop" ];
      };
    };

  # ── mimeapps.list: Home Manager wins, but keeps what it overwrites ─────────
  # Apps' "set as default" and "always open with" replace the link with a
  # file, which used to fail the switch on the backup name. Now the switch
  # overwrites it, after saving the app's copy and a diff against the declared
  # one to ~/.local/state/mimeapps-drift/ and sending a notification. Copy
  # anything worth keeping into xdg.mimeApps above.
  # Set on home.file (xdg.configFile is assigned wholesale for Orca below);
  # mkForce because xdg.nix passes its own force = false through.
  home.file."${config.xdg.configHome}/mimeapps.list".force = lib.mkForce true;
  home.activation.saveMimeappsDrift = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
    f=${lib.escapeShellArg "${config.xdg.configHome}/mimeapps.list"}
    if [[ -f "$f" && ! -L "$f" && ! -v DRY_RUN ]]; then
      dir=${lib.escapeShellArg "${config.xdg.stateHome}/mimeapps-drift"}
      saved="$dir/mimeapps.list.$(date +%Y%m%d-%H%M%S)"
      mkdir -p "$dir"
      cp "$f" "$saved"
      ${pkgs.diffutils}/bin/diff -u --label declared --label "$f" \
        "$newGenPath/home-files/${lib.removePrefix "${config.home.homeDirectory}/" config.xdg.configHome}/mimeapps.list" \
        "$f" > "$saved.diff" || true
      warnEcho "mimeapps.list was changed outside Home Manager and will be overwritten."
      warnEcho "The app's copy: $saved (diff: $saved.diff)"
      cat "$saved.diff"
      bus="/run/user/$(id -u)/bus"
      if [[ -S "$bus" ]]; then
        DBUS_SESSION_BUS_ADDRESS="unix:path=$bus" ${pkgs.libnotify}/bin/notify-send \
          -a "Home Manager" "mimeapps.list overwritten" \
          "An app changed default apps. Its copy and a diff: $saved.diff" || true
      fi
    fi
  '';

  # ── "Show in folder" → Dux Files, not Nautilus ─────────────────────────────
  # Both ship a D-Bus activation file for org.freedesktop.FileManager1, and
  # Nautilus's in the profile dirs would be read first and win. dbus-broker
  # reads $XDG_DATA_HOME before those, so this copy wins instead. Nautilus
  # stays installed: niri's GNOME portal uses it for open/save dialogs.
  xdg.dataFile."dbus-1/services/org.freedesktop.FileManager1.service".source =
    "${osConfig.programs.dux-files.package}/share/dbus-1/services/dev.duxlabs.files.FileManager1.service";

  # Vicinae has no built-in global-shortcut support by design — the DE's own
  # shortcut mechanism binds its CLI toggle. A plain single-Exec desktop
  # entry, deliberately NOT plasma-manager's hotkeys.commands (broken:
  # nix-community/plasma-manager#571 — see DECISIONS.md); the shortcut is
  # bound explicitly above via programs.plasma.shortcuts.
  xdg.desktopEntries.vicinae-toggle = {
    name = "Vicinae Toggle";
    type = "Application";
    exec = "${pkgs.vicinae}/bin/vicinae toggle";
    noDisplay = true;
  };

  # ksycoca needs to know about the new/changed desktop entry above (and any
  # other desktop-entry-based shortcut) before KGlobalAccel can resolve it —
  # rebuild on every activation rather than requiring a full logout each
  # time this changes.
  home.activation.rebuildKSycoca = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.kdePackages.kservice}/bin/kbuildsycoca6 $VERBOSE_ARG
  '';

  # ── Dux Shell (DMS) settings: seed-only-if-missing ──────────────────────────
  # Not Home-Manager-managed: Dux's atomic rename-writes sever symlinks. Seeds
  # each missing live file from the PRIVATE dux-state checkpoints at
  # ~/dux-state (no clone, no seed); never touches an existing file. Changes
  # flow only via dms-settings-snapshot/-restore/-diff. See DECISIONS.md.
  home.activation.seedDmsSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # Dux 2.0 renamed DankMaterialShell/ to dms/ and migrates on first launch.
    # Until it has, keep writing to the legacy dir: seeding dms/ alongside it
    # would make that migration a merge with conflicting settings.json files.
    seed_dms_dir() { if [ -e "$1/dms" ] || [ ! -e "$1/DankMaterialShell" ]; then echo "$1/dms"; else echo "$1/DankMaterialShell"; fi; }
    DMS_DIR="$(seed_dms_dir "''${XDG_CONFIG_HOME:-$HOME/.config}")"
    # session.json lives under XDG_STATE_HOME, not XDG_CONFIG_HOME — see
    # scripts/dms-settings.sh for what it holds and why it is checkpointed.
    DMS_STATE_DIR="$(seed_dms_dir "''${XDG_STATE_HOME:-$HOME/.local/state}")"
    CHECKPOINTS="''${DMS_CHECKPOINT_REPO:-$HOME/dux-state}/hosts/${osConfig.networking.hostName}"

    if [ ! -e "$DMS_DIR/settings.json" ] && [ -e "$CHECKPOINTS/settings.json" ]; then
      $DRY_RUN_CMD mkdir -p "$DMS_DIR"
      $DRY_RUN_CMD cp "$CHECKPOINTS/settings.json" "$DMS_DIR/settings.json"
    fi

    if [ ! -e "$DMS_DIR/plugin_settings.json" ] && [ -e "$CHECKPOINTS/plugin-settings.json" ]; then
      $DRY_RUN_CMD mkdir -p "$DMS_DIR"
      $DRY_RUN_CMD cp "$CHECKPOINTS/plugin-settings.json" "$DMS_DIR/plugin_settings.json"
    fi

    if [ ! -e "$DMS_STATE_DIR/session.json" ] && [ -e "$CHECKPOINTS/session.json" ]; then
      $DRY_RUN_CMD mkdir -p "$DMS_STATE_DIR"
      $DRY_RUN_CMD cp "$CHECKPOINTS/session.json" "$DMS_STATE_DIR/session.json"
    fi
  '';

  # ── OrcaSlicer: open-bamboo-networking instead of Bambu's plugin ──────────
  # Bambu's stock network plugin aborts Orca 2.4.2 at startup (DECISIONS.md).
  # Orca dlopens plugins/libbambu_networking_<network_plugin_version>.so from
  # its data dir, so the open build is linked there and OrcaSlicer.conf is
  # pointed at it. Both use the series name: Orca renames anything else at
  # startup. Orca owns the conf, so only these keys are set, and only once it
  # exists. Run book: MANUAL-STEPS.md §29.
  xdg.configFile = lib.mapAttrs' (link: so: {
    name = "OrcaSlicer/plugins/${link}";
    value.source = "${openBambooNetworking}/plugins/${so}";
  }) {
    "libbambu_networking_${orcaPluginSeries}.so" =
      "libbambu_networking_${openBambooNetworking.pluginVersion}.so";
    "libBambuSource.so" = "libBambuSource.so";
    "liblive555.so" = "liblive555.so";
  };

  home.activation.orcaNetworkPlugin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    conf="${config.xdg.configHome}/OrcaSlicer/OrcaSlicer.conf"
    if [ -f "$conf" ]; then
      tmp=$(mktemp)
      # network_plugin_skipped_versions is a ';'-joined string, not an array.
      ${pkgs.jq}/bin/jq --arg v "${orcaPluginSeries}" '
        .app.installed_networking = "true"
        | .app.network_plugin_version = $v
        | .app.network_plugin_remind_later = "true"
        | .app.update_network_plugin = "false"
        | if (.app.network_plugin_skipped_versions | type) == "string"
          then .app.network_plugin_skipped_versions |=
            (split(";") | map(select(. != "" and . != $v)) | join(";"))
          else . end
      ' "$conf" > "$tmp"
      if cmp -s "$tmp" "$conf"; then rm -f "$tmp"; else $DRY_RUN_CMD mv "$tmp" "$conf"; fi
    fi
  '';

  home.stateVersion = "26.05";
}
