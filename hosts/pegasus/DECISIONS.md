# pegasus — decision log

Review surface for the autonomous authoring session that scaffolded `pegasus`
(AM4 Ryzen + RTX 4070, migrated from CachyOS) into the fleet flake. Each entry:
**decision → alternatives → rationale.** Nothing here was activated on hardware.

## Process / workflow

- **One feature branch (`pegasus-bringup`), per-phase commits** — *alt:* the five
  per-phase branches the brief suggested (`feat/pegasus-base`, …). *Why:* the
  repo's convention (and the `feedback_git_workflow` note) is one feature branch +
  one PR with a `[host]`-bracketed title; the phases are interdependent (they all
  touch `flake.nix`/`configuration.nix`), so stacked PRs would be noisy to review.
  Each commit is scoped to a phase and independently evaluates, preserving the
  per-phase history the brief wanted.
- **Validation = `nix flake check` + `nix eval` of each closure's `drvPath`** —
  *alt:* `nixos-rebuild build`. *Why:* this Mac is aarch64-darwin with no working
  Linux builder (the linux-builder VM is broken on macOS 26), so the x86_64-linux
  closure cannot be *built* here. Instantiation (eval to `.drv`) still fully checks
  module options and types, which is what catches drift. All five configs
  (pegasus, serenity, memory-alpha, hopper, hamilton) pass `nix flake check
  --no-build --all-systems`. Actually building pegasus is a MANUAL step.
- **Fleet conventions captured in root `CLAUDE.md`** — *alt:* extend
  `.claude/CLAUDE.md` (the existing team-shared project memory). *Why:* the brief
  asked for a root `CLAUDE.md` if absent; one was absent. It documents the
  module-per-concern layout, naming, and the staging/prod LE switch so future
  sessions stay consistent. `.claude/CLAUDE.md` remains the team instructions file.

## Locked decisions from the brief (implemented as-specified)

- **Stock latest kernel + `scx`**, no CachyOS/Chaotic kernel. `boot.kernelPackages
  = pkgs.linuxPackages_latest`. sched-ext is upstream since 6.12, so the stock
  kernel is sufficient; `services.scx` asserts kernel ≥ 6.12.
  **Kernel half changed 2026-10-11:** now the release's LTS (`linuxPackages`),
  still stock — see "Kernel → the release LTS" under Other decisions. The scx
  half is unaffected; 6.18 LTS meets its ≥ 6.12 floor.
- **GPU: RTX 4070 on the proprietary driver with OPEN kernel modules**
  (`hardware.nvidia.open = true`). No legacy pin.
- **Dual-GTX-1070 box stays separate** — not added here (Pascal would force the
  whole host onto the frozen 580 branch). It is a separate Ollama node reached
  over Tailscale, fronted by Olla.
- **Garuda GNS used as reference only** — the `vm.*` sysctls in
  `modules/nixos/performance.nix` are modelled on its performance-tweaks;
  `garudaSystem` is **not** imported (it would impose Lix/fish/`nh`).

## Make-and-log decisions

1. **NVIDIA driver channel → `production`** — *alt:* `latest`. *Why:* conservative
   default; well-tested. Ada is fully supported. One-line swap to `.latest` is
   documented in `modules/nixos/nvidia.nix`.
2. **scx scheduler → `scx_lavd`** — *alt:* `scx_rusty`, `scx_bpfland`, etc. *Why:*
   latency-aware, good for an interactive/gaming desktop. The option enum is drawn
   from `pkgs.scx.full.schedulers`; verified `scx_lavd` is valid in the pinned
   nixpkgs. Trivially swappable via `services.scx.scheduler`.
   **Reversed 2026-08-01 (temporarily):** `services.scx.enable = false` — pegasus
   crashes when games launch under its actual workload. With no BPF scheduler
   attached the kernel falls back to its in-tree default, EEVDF. The scheduler
   choice is left recorded in `modules/nixos/performance.nix` so returning to scx
   is a one-word change; whether `scx_lavd` specifically is the culprit, or scx
   in general, is untested.
   *26.11:* nixpkgs replaced `services.scx` with `services.scx-loader`; the
   choice now sits in `config.default_sched` and returning is still one word
   (`enable`). `scx_lavd` is in its default `scx.rustscheds` set.
3. **Router → Olla** — *alt:* LiteLLM (heavier; virtual keys/budgets). *Why:* the
   brief's choice; single Go binary, local-first, health-check failover. Packaged
   from source in `modules/nixos/olla-router.nix`. **Olla is not in nixpkgs.**
   Pinned to **v0.0.28** with a real `src.hash` (2026-07-03); only `vendorHash`
   is still a placeholder (needs an x86_64-linux build — resolves on first build
   on pegasus, see MANUAL-STEPS §5). The YAML config was verified against
   v0.0.28's shipped `config/config.yaml` + `internal/config/types.go`: endpoints
   use flat `model_url`/`health_check_url`/`check_interval`/`check_timeout`
   fields (the initial scaffold's nested `health_check: {path, interval}` was
   wrong), and `proxy.load_balancer` is set to `"priority"` — the default
   `least-connections` ignores endpoint priority, which would have broken the
   intended "prefer 4070, fail over to 1070" behaviour. Olla overlays the file
   onto `DefaultConfig()`, so the config only lists overrides.
4. **Deploy mechanism → `nixos-rebuild --flake` matching the repo**; for pegasus
   (an x86_64 box) builds are native, so no remote `--build-host` is needed (unlike
   the aarch64 Pis). Run deploys from the Mac or another host, never on pegasus
   while it reconfigures its own display/network.
5. **Shared HM layer → starship, direnv+nix-direnv, git, bash, vim, core CLI**
   (`modules/home/common.nix`). Host-specific bits kept out: `username`,
   `homeDirectory`, `stateVersion`, the `nrs`/`nrt`/`drs` rebuild aliases, and
   Plasma config. *Why:* these are the prefs that are identical on Linux and macOS.
   Matches the existing per-host `home.nix` style (memory-alpha/hopper).
6. **BTRFS subvolumes `@ @home @nix @snapshots @games`** — implemented per the
   brief in both the placeholder `hardware-configuration.nix` and a reference
   `disko.nix`. `disko.nix` is **not** imported into the closure (it would
   double-define `fileSystems.*` against the placeholder); it documents the
   intended install-time layout and can drive a declarative install.

## Other decisions

- **kitty layouts → `splits` first, then `*`; ctrl+shift+l is a zoom flip, not
  next_layout (2026-09-13).** *alt:* `enabled_layouts splits,stack`, which is
  what this started as. *Why the alt was wrong:* it rested on the belief that
  `splits` is absent from kitty's default `enabled_layouts`. It is not —
  the default is `*`, and `parse_layout_names` expands that to
  `sorted(all_layouts)`, which includes `Splits`. So naming two layouts never
  *enabled* splits; it disabled the other five.
  *What the option does earn:* `enabled_layouts` is an absolute list with no
  append syntax, and its first entry is the startup layout. Leading with
  `splits` matters because `launch --location=hsplit|vsplit` is, per kitty's
  own `launch.py`, "only used by the `splits` layout" — in any other layout the
  split binds would open a window in a layout-dependent spot instead. `*`
  after it restores the remaining six (expansion order verified against the
  real parser plus its order-preserving `uniq`: splits, fat, grid, horizontal,
  stack, tall, vertical).
  *Why the cycle is not simply shortened:* `enabled_layouts` gates both
  directions. `next_layout` walks the list by index with no skip mechanism,
  and `goto_layout` matches against the same list, logging
  `Unknown or disabled layout` otherwise. A three-entry list would therefore
  also make the other four unreachable by name. Rebinding ctrl+shift+l to
  `toggle_layout stack` buys the two-state flip without disabling anything;
  `ctrl+shift+m>…` covers explicit jumps.
  *Why the jumps are bound at all:* the command palette lists unmapped actions
  using bare action names (`add_unmapped_actions` sets
  `'definition': action.name`), so its free `goto_layout` entry would run
  without the layout name it requires. Only a *mapped* binding carries its
  argument into the palette (`'definition': definition`). Binding the seven
  makes them palette-searchable; `next_layout` needs no such help, since its
  `delta` argument defaults and the bare entry works.
  *The key audit* (against kitty 0.48.2, this flake's pin, reading
  `kitty/options/definition.py` at tag `v0.48.2`, where `kitty_mod` defaults to
  `ctrl+shift`). Free, shadowing nothing: `ctrl+shift+d` (hsplit),
  `ctrl+shift+backslash` (vsplit), the `ctrl+shift+m>…` jump prefix, and
  `ctrl+shift+space` — the `map kitty_mod+space` line in `definition.py` is a
  docs *example of unmapping*, not a default. Deliberately shadowing a stock
  bind, each leaving a fallback: the four arrows take `previous_tab`/`next_tab`
  (which keep `ctrl+shift+tab` and `ctrl+tab`) and `scroll_line_up`/`down`
  (which keep `ctrl+shift+k`/`j`); `ctrl+shift+space` takes the palette's own
  `ctrl+shift+f3`; `ctrl+shift+l` takes `next_layout`, still reachable from the
  palette per the paragraph above. Rejected for cause: `ctrl+shift+minus`, the
  intuitive hsplit key, is stock `decrease_font_size` whose only other Linux
  default is `ctrl+shift+kp_subtract` — numpad-only, and lopsided against
  `ctrl+shift+equal`; `ctrl+shift+p` is not a binding but a chord prefix with
  nine leaves (the hints/choose-files family), and the palette cannot give them
  back. Re-derived from definition lines only, the unused keys in the stock
  `ctrl+shift` space are `space`, `d`, `i`, `m`, `x`, `y` — `a` and `p` are
  chord prefixes, not bindings.

- **Storage / OS layout → drive-per-OS, not shared partitions.** *alt:* shrink
  CachyOS's existing LUKS+btrfs NVMe and carve partitions for NixOS (and later
  Windows) out of it. *Why:* CachyOS's free space is inside the encrypted btrfs
  volume, so making room means resizing an in-use LUKS container — risky and
  unnecessary. Instead:
  - **NixOS → its own second NVMe** (added for bring-up). CachyOS's drive is
    never touched; NixOS installs to a blank drive identified by
    `/dev/disk/by-id/` serial (see MANUAL-STEPS §1 and `disko.nix`). Once NixOS
    is proven, the CachyOS drive can be pulled, freeing its M.2 slot.
  - **SUPERSEDED 2026-07-11**: at install time, Zoe pulled the CachyOS drive
    entirely instead of dual-booting it alongside NixOS — no more shared box,
    no more "which NVMe is blank" ambiguity to navigate. pegasus is now
    single-NVMe. `disko.nix` and `MANUAL-STEPS.md` §1 have been updated to
    match (still identify the drive by `/dev/disk/by-id/`, just without the
    two-drive caution). This also frees the second M.2 slot the Windows/SATA
    decision below was partly based on — not revisited yet, flagging for
    later.
  - **Windows → its own SATA SSD** (LOCKED 2026-07-03). *alt:* a partition on
    the NixOS NVMe. *Why:* Windows Update rewrites the ESP/boot order and clobbers
    other OSes' entries; a separate drive with its own ESP contains that to a
    one-line firmware boot-order fix. Also, most AM4 boards have only two M.2
    slots — both used by CachyOS + NixOS during bring-up — so a SATA SSD is the
    slot that's actually free. Windows is occasional-use (things Linux can't do
    at all), so it doesn't need NVMe speed. Notes for when it's installed: enable
    fTPM + UEFI (Win11); expect to keep Secure Boot *off* (the NixOS kernel's
    out-of-tree NVIDIA module isn't signed without lanzaboote); disable Windows
    Fast Startup; reconcile the RTC (Windows localtime vs Linux UTC) via
    `time.hardwareClockInLocalTime = true;` or a Windows registry tweak. None of
    this touches the pegasus closure today — systemd-boot auto-discovers the
    Windows entry via firmware boot order when the time comes.
- **Tailscale inline, not via `modules/nixos/tailscale.nix`** — that module is
  hopper-flavoured (advertises an exit node). pegasus is a plain tailnet member
  (inference endpoint), so it enables Tailscale directly with `--ssh` only.
- **sops/tailscale-authKey gated on `builtins.pathExists secrets/pegasus.yaml`** —
  the encrypted secrets file can't be created without Zoe's age key and must not
  be fabricated. The wiring is present and correct in `configuration.nix` but
  inert until the file exists, so eval stays green. See SECRETS-TODO.md.
- **darwin host named `serenity`** — inferred from the existing SSH key comment
  `z@Serenity.local`. **Confirm** with `scutil --get LocalHostName` before
  activating. nix-darwin pinned to the `nix-darwin-26.05` release branch (its
  release check rejects master/26.11 against nixpkgs 26.05). `nix.enable = false`
  so it coexists with the Determinate Nix install on the Mac.
- **Gaming GPU drain via a symmetric `ollama-pause` oneshot**, hooked to
  gamemode's `custom.start`/`end`. The "what counts as a game launching" signal is
  a documented stub — confirm/replace per MANUAL-STEPS.
- **LUKS SSH remote unlock, added 2026-07-11** (requested mid-bring-up — Zoe
  wanted to be able to unlock from serenity without walking over). Mirrors
  memory-alpha's `boot.initrd.network.ssh` setup almost verbatim; two
  deliberate simplifications since pegasus has one stock onboard NIC instead
  of two renamed USB dongles: (1) no `systemd.network.links` MAC-pinning, (2)
  the pre-switch-root DHCP-flush oneshot loops over any `type ether`
  interface instead of hardcoding names. The one thing memory-alpha's
  writeup flagged as needing verification — whether the onboard NIC's driver
  needs adding to `boot.initrd.availableKernelModules` — turned out yes:
  the first real reboot test hit exactly this (initrd SSH timed out with
  pegasus confirmed sitting at the LUKS prompt on-screen, not just "not
  booted yet"). `r8169` (Realtek), confirmed via
  `readlink -f /sys/class/net/enp42s0/device/driver`, added via
  `lib.mkAfter`.
- **Desktop apps, added 2026-07-11** (requested batch): vscode, google-chrome,
  firefox, vivaldi, 1Password (gui+cli), claude-code, discord, ferdium,
  bambu-studio, orca-slicer, openscad, obsidian, spotify, ticktick,
  prusa-slicer, jellyfin-desktop, vlc — all confirmed present in the pinned
  nixpkgs before adding (queried directly rather than assumed from memory).
  `streamdeck-ui` added for the Elgato Stream Deck, with its udev rule
  registered via `services.udev.packages` for non-root access.
  Brain.fm was requested but has **no nixpkgs package and no native Linux
  client anywhere** (subscription web app only) — left out, usable via a
  browser.
- **Claude Desktop, added 2026-07-11 via a new flake input.** Anthropic has
  no nixpkgs package (their official Linux beta only shipped 2026-06-30,
  too recent to have landed upstream). *alt considered:* the older
  community pattern of patching the Windows/macOS Electron build to run on
  Linux (e.g. `k3d3/claude-desktop-linux-flake`) — rejected once the
  official beta's existence was confirmed, in favor of
  `aaddrick/claude-desktop-debian`, which as of its v3.0.0 release
  repackages that *official* `.deb` directly (same pattern nixpkgs itself
  uses for `google-chrome`/`spotify` — wrapping an upstream binary, not
  reverse-engineering one). Actively maintained (123 releases, latest
  v3.1.0 this month). Added as `inputs.claude-desktop-debian` with
  `inputs.nixpkgs.follows = "nixpkgs"`; the package itself
  (`claude-desktop-fhs`, the FHS-wrapped variant — needed for MCP servers,
  which shell out to `npx`/`uvx`/etc. expecting a standard filesystem
  layout) is passed into `hosts/pegasus/home.nix` via
  `home-manager.extraSpecialArgs` in `flake.nix`, since it has no
  home-manager module of its own, just a package output.
  - **Declared as `git+https://github.com/aaddrick/claude-desktop-debian.git`,
    not `github:aaddrick/claude-desktop-debian`** — this authoring session's
    GitHub access is scoped to `zjones-xyz/nixos-config` only, so the
    `github:` tarball-API fetch 403s here (it works fine anywhere with
    normal GitHub access, e.g. on pegasus itself). `git+https` uses plain
    git protocol instead, sidestepping the issue permanently rather than
    just working around it for this one session — see
    `.claude/hooks/flake-check-sandboxed.sh`, which does the equivalent for
    every other input.
  - **`flake.lock` was NOT fully resolved from this session** — the input's
    own transitive dependency (`hercules-ci/flake-parts`) still hits the
    same `github:` tarball-API 403 one level deeper, and this session's
    `add_repo` tool is explicitly restricted to only fire on an explicit
    user request, not autonomously to route around a validation gap. Every
    other part of the change was verified via the same deep-eval technique
    used throughout this branch (forcing
    `config.system.build.toplevel.drvPath`) — the trace confirms the *only*
    unresolved piece is that one fetch. Run `nix flake lock` (or just the
    next `nixos-rebuild switch --flake .#pegasus`, which auto-updates the
    lock for new inputs) on pegasus itself — full internet, no scope
    restriction — then commit the resulting `flake.lock` diff.
    **Resolved 2026-07-11** — `nix flake lock` run on pegasus itself, pushed,
    and re-verified end-to-end from this session (nested
    `--override-input` paths for `flake-parts`/`nixpkgs-lib`, since they're
    transitive to `claude-desktop-debian` rather than direct root inputs).
- **Opera, Zen, Floorp, added 2026-09-12** (requested batch, alongside the
  existing firefox/vivaldi/google-chrome). None of the three could just be
  added to `home.packages` like the 2026-07-11 batch above — each is missing
  from the pinned nixpkgs in a different way, checked directly rather than
  assumed:
  - **Floorp** — nixpkgs' own `floorp` derivation now throws, pointing at
    `floorp-bin` ("building from upstream sources has become unfeasible
    starting with version 12.x"). `floorp-bin` is free (MPL-2.0/MIT, no
    `allowUnfree` needed) and already in the pinned nixpkgs — just swapped
    the package name, no new input.
    **Removed 2026-12-10:** nixpkgs dropped `floorp-bin` from both 26.05 and
    unstable ("limited maintainer capacity"). Dropped rather than vendored
    into `pkgs/`, since that would mean maintaining a browser package that
    nixpkgs gave up on.
  - **Opera** — nixpkgs dropped `opera` outright ("removed due to lack of
    maintenance"); the attribute still exists only as a throw. *alt
    considered:* hand-writing a derivation from Opera's `.deb` in `pkgs/`
    (the askimo.nix pattern) — rejected in favor of
    `YisuiDenghua/opera-flake`, which already **is** that derivation (same
    shape as nixpkgs' former `opera.nix`: unpack the official `.deb`,
    `autoPatchelfHook`), carried forward by one of `opera`'s own former
    nixpkgs maintainers rather than reinvented here. Added as
    `inputs.opera-flake` with `inputs.nixpkgs.follows = "nixpkgs"`; unfree,
    needs the global `allowUnfree` pegasus already sets.
  - **Zen** — no nixpkgs package at all, not even a removed stub. Added as
    `inputs.zen-browser` (`0xc000022070/zen-browser-flake`, the
    community-maintained flake nixpkgs discussions point to for Zen on
    NixOS), `inputs.nixpkgs.follows = "nixpkgs"`. Used its `packages.default`
    (the `beta` channel — twilight/twilight-official also exist in the flake
    but weren't asked for).
  - Both new flakes' packages are passed into `hosts/pegasus/home.nix` via
    `home-manager.extraSpecialArgs` in `flake.nix` as `operaBrowser`/
    `zenBrowser` — same "no HM module, just a package" shape as
    `claudeDesktop`/`askimoDesktop` above, since neither flake ships one.
  - **`git+https`, not `github:`, for both new inputs** — same reasoning as
    `claude-desktop-debian` above. Unlike that input, `nix flake lock` and
    `nix flake check` (via `.claude/hooks/flake-check-sandboxed.sh`) both
    resolved cleanly from this authoring session with no manual follow-up
    needed — this session's GitHub scoping didn't 403 the fetch the way an
    earlier session's did for `claude-desktop-debian`/`flake-parts`.
- **COSMIC, added 2026-07-11 as a secondary session, not primary DE.**
  `services.desktopManager.cosmic` has been a first-class NixOS module since
  25.05 (well before this flake's 26.05 pin) — no third-party flake needed.
  Added via a new `modules/nixos/desktop-cosmic.nix`, deliberately *not*
  enabling `services.displayManager.cosmic-greeter` — SDDM (from
  `desktop-plasma.nix`) stays the sole display manager, and just gains a
  second selectable "COSMIC" session alongside Plasma, since NixOS
  desktop-manager modules install session files any active display manager
  picks up. *Why not primary:* as of COSMIC Epoch 1.2.0 (2026-06-30, ~2
  weeks old at time of writing) there's no `plasma-manager` equivalent yet
  — anything customized in COSMIC lives unmanaged in `~/.config/cosmic/`,
  not declared in this repo — and VRR/HDR still haven't landed, which
  matters concretely here since `gamescopeSession` in `gaming.nix` was
  specifically chosen for NVIDIA + VRR. Revisit primary-DE status once
  those land.
- **`programs.plasma.hotkeys.commands` (plasma-manager) is broken — don't use
  it, 2026-07-13.** Confirmed hands-on after an extremely long debugging saga
  (Vicinae's global toggle hotkey, bound via this module, appeared to fire —
  correct entry in `kglobalshortcutsrc`, "Started Plasma Manager" in the
  journal — but the actual window just flashed in the dock and closed a
  second later, no matter the key). Root cause: this module synthesizes a
  hidden multi-action desktop entry (one `.desktop` file, N actions), and
  KGlobalAccel doesn't correctly resolve the shortcut to the specific named
  action — it launches the entry's own (empty) main `Exec` instead. This
  matches the open upstream issue nix-community/plasma-manager#571 exactly
  ("app flashes briefly in the taskbar, keybind doesn't function").
  Confirmed via a clean A/B test: binding the identical command through
  System Settings' native "Add Custom Shortcut" flow (Plasma 6.1+) worked
  with zero glitching.
  **Fix/pattern going forward:** don't use `hotkeys.commands` at all. Use a
  plain, standalone, single-`Exec` desktop entry (`xdg.desktopEntries`) for
  the *launch target* — but do NOT rely on `X-KDE-Shortcuts` in that entry
  to bind the actual key. That was this session's first attempt and it's
  *also* unreliable: rebuilding ksycoca (needed for KGlobalAccel to
  discover the new entry at all) appears to make KDE treat previously-known
  services as newly-discovered and auto-apply their compiled-in default
  shortcuts — clobbering unrelated overrides already sitting in
  `kglobalshortcutsrc` (confirmed: this silently reset KRunner's shortcut
  back to its default) — while the new entry's own `X-KDE-Shortcuts`
  *didn't* reliably get auto-applied either.
  Next attempt: write `kglobalshortcutsrc` explicitly for every binding
  (`programs.plasma.shortcuts."services/<name>.desktop"._launch`), ordered
  *after* the `kbuildsycoca6` rebuild rather than before. This is the
  pattern used in `hosts/pegasus/home.nix` (daily-driver session) and it's
  fine there — but for Dragonized specifically, **it still wasn't enough**:
  KRunner's shortcut kept resetting regardless of ordering. Best working
  theory: because Dragonized wipes its whole profile on *every* login (not
  just once, ever), KDE's "is this a service I've seen before" bookkeeping
  never persists, so it looks like a first-ever login every single time —
  no ordering trick inside one script run can outrun that.
  **Final fix for Dragonized (`modules/nixos/desktop-dragonized.nix`):**
  stopped fighting it declaratively. `kglobalshortcutsrc` is now exempted
  from the wipe — backed up before `rm -rf`, restored after the session's
  setup completes. Configure shortcuts once through System Settings'
  native GUI (proven to work cleanly throughout this entire saga, every
  single time it was tried) and they persist across logins from then on,
  while everything else in the profile still gets the normal clean reset.
  This whole saga was also tangled up with an unrelated, genuinely separate
  bug (see MANUAL-STEPS.md §13/14) — Dragonized's isolated
  `XDG_CONFIG_HOME` meant the *first* few fix attempts were silently
  targeting the wrong session's config entirely, which delayed finding
  the real bugs considerably. If debugging a Dragonized-session
  shortcut/config issue again: verify against the actual running store
  path (`find /nix/store -maxdepth 1 -iname "*<name>*"` + compare hashes)
  before assuming a fix didn't work — and remember the isolated profile is
  wiped every login, which defeats any "first-run only" assumption KDE's
  own subsystems make.
- **Niri, added 2026-08-10 as a fourth selectable SDDM session (bare, no
  shell layered on yet).** Same additive pattern as COSMIC — SDDM stays the
  sole display manager, `defaultSession` stays "plasma-dragonized", Niri just
  gains an entry in the session picker. Used nixpkgs' own `programs.niri`
  module (`nixos/modules/programs/wayland/niri.nix`, confirmed against the
  `release-26.05` branch, not niri-flake) — Niri is packaged directly in
  nixpkgs, no third-party flake input needed, unlike Dragonized's fetchGit
  sources or Claude Desktop's flake input. The module already registers its
  own session file (via `services.displayManager.sessionPackages`) and wires
  up the upstream-recommended portal config (xdg-desktop-portal-gnome +
  gnome-keyring + a Nautilus dbus-service backend for the FileChooser
  portal), so `modules/nixos/desktop-niri.nix` only needed two lines:
  `programs.niri.enable = true;` and `xwayland-satellite` in
  `environment.systemPackages` (Niri, unlike KWin/Mutter, has no built-in
  Xwayland — it auto-integrates xwayland-satellite once the binary is on
  PATH; needed for the X11-only apps already in daily use here — Discord,
  some Steam titles, Bambu Studio/OpenSCAD).
  *NVIDIA fit, confirmed on real hardware 2026-08-10:* explicit sync (fixes
  flicker/stutter on NVIDIA Wayland) needs driver >=555 and kernel >=6.8 —
  both already satisfied by this host's existing `nvidia.nix`/kernel choice,
  made for Plasma/COSMIC/Dragonized, so no changes needed there. Niri uses
  smithay, not wlroots, so none of the wlroots-specific NVIDIA env-var
  workarounds apply. First login confirmed clean rendering (1920x1080@60Hz,
  no EGL/DRM errors) and `xwayland-satellite` working (Discord spawned and
  tiled normally). The known cosmetic quirk flagged upstream — driver
  doesn't release VRAM properly under Niri, idles near ~1 GiB instead of
  ~100 MiB — was NOT hit in its severe form here (idle baseline measured at
  392 MiB); worth re-checking after extended real use. Full verification
  log in MANUAL-STEPS.md §15, including how the physical console's black
  screen from the switch below was diagnosed and fixed.
  *Deliberately deferred:* no shell (DankMaterialShell or Noctalia) layered
  on top yet — bare Niri first, to confirm the compositor+NVIDIA session is
  solid on real hardware before adding Quickshell's dependency footprint.
  Both candidate shells need extra flake inputs to reach on this repo's
  pinned `nixos-26.05` (Noctalia's nixpkgs package is unstable-only; DMS
  ships as its own flake, no nixpkgs package at all) — same shape as the
  `claude-desktop-debian` input already in this repo, deferred until a shell
  is actually chosen.
- **DankMaterialShell chosen over Noctalia, 2026-08-11, once bare Niri was
  confirmed solid on real hardware.** Both are Quickshell-based, both ~13
  months old at decision time. Checked actual community signal rather than
  guessing: GitHub activity (Noctalia: 9,423 stars/683 forks/222 open
  issues ≈2.4% of stars; DMS: 7,553 stars/471 forks/427 open issues ≈5.7%
  of stars — Noctalia has more traction and a lower issue ratio, though DMS
  has more surface area by design: bar, launcher, notification center,
  control center, lock screen, plugin system, Go backend, vs Noctalia's
  deliberately minimal "quiet by design" scope); a [HN
  thread](https://news.ycombinator.com/item?id=46841741) ("DMS... works
  better on NixOS out of the box... Noctalia [suits] slimmer builds");
  and a [hands-on comparison](https://www.logctl.com/posts/why-i-chose-niri-dms/)
  where the author ran Noctalia on a simple single-monitor laptop
  successfully but had it "not work out as smoothly as expected" on a
  complex multi-monitor desktop, where DMS "came together surprisingly
  smoothly" instead. Deciding factor: pegasus is going multi-monitor soon,
  which is Noctalia's one concretely documented weak spot in everything
  checked.
  *Implementation, `modules/nixos/desktop-niri.nix`:* added
  `dank-material-shell` as a flake input (`git+https://` for the same
  sandboxed-GitHub-access reason as `claude-desktop-debian`; unlike that
  precedent, DMS's transitive `github:` inputs — `dank-qml-common`,
  `flake-compat` — resolved fine from here, no follow-up lock needed on
  pegasus itself), `inputs.nixpkgs.follows = "nixpkgs"`. Used DMS's
  **`nixosModules.dank-material-shell`**, not its home-manager module — it
  matches how every other `desktop-*.nix` on this host is wired
  (Plasma/COSMIC/Dragonized are all NixOS-level), and it avoids needing a
  `programs.quickshell` home-manager option this repo doesn't otherwise
  pull in (the NixOS module just does `environment.systemPackages` +
  `systemd.user.services.dms` directly). Quickshell itself (the QML engine
  DMS runs on) is already in nixpkgs 26.05 at exactly 0.3.0 — DMS's own
  stated minimum — so no separate quickshell flake input was needed,
  confirmed by checking the actual `version` in nixpkgs'
  `pkgs/by-name/qu/quickshell/package.nix` on the `release-26.05` branch
  rather than assuming from an out-of-date `dms doctor` report (0.2.1) seen
  during research.
  *Deliberately skipped: DMS's `homeModules.niri` keybind-injection layer*
  (would bind `Mod+Space` → launcher, `Mod+N` → notifications, etc.). That
  module writes into `programs.niri.settings`, an option that only exists
  under **niri-flake**'s home-manager module — this host deliberately uses
  plain nixpkgs' `programs.niri` instead (see the earlier bare-Niri entry
  above), so adopting it would mean pulling in niri-flake just to get
  keybinds, a bigger architectural change than "add a shell." This repo
  already has a precedent for not fighting declarative keybind config for
  a shell layer — see the `programs.plasma.hotkeys.commands is broken`
  entry below, where Dragonized's shortcuts ended up configured live
  instead of declaratively. Same call here: DMS's keybinds get hand-added
  to `~/.config/niri/config.kdl` after first login — see MANUAL-STEPS.md
  §16 for the exact lines (sourced directly from DMS's own `niri.nix`
  module so they match what it would have generated).
  *Not verified — needs a real x86_64-linux build on pegasus:* the
  `dms-shell` package is a Go build with a pinned `vendorHash`; `nix flake
  check`/forced `drvPath` eval both pass clean from this Mac (no Linux
  builder here), but a vendorHash mismatch only surfaces at actual build
  time, same caveat as Olla's packaging in this repo.
- **Two general "additive session" gotchas found during Niri's first
  real-hardware test, 2026-08-10 — relevant to COSMIC and any future
  session too, not Niri-specific:**
  1. **`nixos-rebuild switch` can crash an already-logged-in graphical
     session on this host**, not just fail to affect it. A Dragonized
     session had been logged in since Aug 8 (two days) when the switch
     that added Niri ran; activation's user-unit reload
     ("restarting the following user units: nixos-activation.service...")
     crashed it outright (`sddm-helper... crashed exit code 1`), and no
     new greeter re-spawned afterward — full black screen on the physical
     KVM feed, `display-manager.service` itself never restarted so it
     looked "fine" from a pure systemd-status check. Fixed with
     `sudo systemctl restart display-manager` (no reboot needed — nothing
     salvageable was left running). *Takeaway: before switching, check
     `loginctl list-sessions` for an active graphical session, not just
     whether whoever's driving the switch is physically at the console* —
     asking "are you logged in locally right now" isn't sufficient, a
     stale session from days earlier is invisible unless you actually look.
  2. **Long-lived, D-Bus-activated user services don't pick up a new
     session's environment just because you switched sessions live.**
     `xdg-desktop-portal.service` had been running since that same Aug-8
     Dragonized login and never restarted when Niri started, so its own
     process environment (confirmed via `/proc/<pid>/environ`) was still
     `XDG_CURRENT_DESKTOP=KDE` even though `systemctl --user
     show-environment` correctly showed the session-wide value as `niri`
     — portal calls from Niri apps would have been routed against a
     desktop that was no longer active. Fixed with
     `systemctl --user restart xdg-desktop-portal.service`, confirmed via
     `busctl --user call ... Screenshot`. Same mechanism would affect any
     other long-lived `--user` service that reads `XDG_CURRENT_DESKTOP`
     once at startup — worth checking for on the next live session switch
     (COSMIC or otherwise), not just after a fresh reboot.
- **niri-flake adopted for declarative config, 2026-08-11 — but only its
  `homeModules.config`, not the full `nixosModules.niri`.** Motivation: the
  hand-edited `~/.config/niri/config.kdl` (natural-scroll disabled by hand,
  DMS's keybinds still not wired in) was unmanaged, unversioned state
  sitting only on pegasus's disk — real drift/loss risk if the disk is ever
  wiped or reinstalled. Checked what adopting niri-flake would actually
  cost before doing it (see `sodiboo/niri-flake`'s actual source, not just
  its reputation):
  - `nixosModules.niri` is a **hard replacement**, not an addition — it
    literally sets `disabledModules = [ "programs/wayland/niri.nix" ]`,
    turning off nixpkgs' module and installing niri-flake's own
    from-source build instead. Rejected: its "stable" track is pinned to
    `v25.08`, while nixpkgs 26.05's niri self-reports as version **26.04**
    — nixpkgs is currently *ahead*, so this would be a downgrade, not the
    usual "niri-flake tracks upstream faster" benefit. It would also mean
    either compiling niri from source or opting into a third-party binary
    cache (`niri.cachix.org`, run by the flake's maintainer) — a new trust
    boundary this repo hasn't taken on anywhere else — and it runs its own
    polkit agent alongside whatever Plasma already runs, untested here.
  - `homeModules.config` (used instead) is genuinely additive per its own
    README: "won't install niri by itself, but it does set the package
    version used for build-time validation." It only adds
    `programs.niri.settings` (declarative, KDL-validated at build time)
    and `config.lib.niri.actions`. `programs.niri.enable` from nixpkgs
    (above in `desktop-niri.nix`) is completely unchanged — set
    `programs.niri.package = pkgs.niri;` so niri-flake validates against
    the niri actually installed, not its own build.
  - ⚠ **Divergence risk, explicitly asked to be tracked**: niri-flake's own
    README states `programs.niri.settings`'s schema "is not guaranteed to
    be compatible with niri versions other than the two [niri-flake]
    provides," and that nixpkgs' niri is fine "unless running old versions
    2+ releases behind." True today (nixpkgs is ahead, not behind), but if
    that flips — nixpkgs lags, or niri-flake's schema changes out from
    under an unbumped input — expect either an eval error naming an
    unknown niri action, or worse, a config that builds but silently
    doesn't do what's declared. See the divergence-risk comment at the top
    of `hosts/pegasus/niri-settings.nix` for the full note kept next to
    the actual settings.
  - Concretely hit and fixed migrating the hand-tuned binds: **4 of the
    ~90 action names used aren't in niri-flake's `config.lib.niri.actions`
    cache** (`screenshot`, `screenshot-screen`, `screenshot-window`,
    `move-column-to-workspace` — all take optional properties or a
    non-trivial argument type the cache's generator apparently skips),
    caught as Nix eval errors (`undefined variable`) and fixed by using
    the documented `action.<name> = value` attrset form for just those
    four instead of the `with config.lib.niri.actions;` bare-name form
    used everywhere else. Also: `hotkey-overlay.title` doesn't accept
    `null` for hiding a bind from the overlay — that's
    `hotkey-overlay.hidden = true;` instead. All caught by `nix flake
    check`/forced eval before ever reaching pegasus — see
    `hosts/pegasus/niri-settings.nix`.
  - **Not using DMS's own `homeModules.niri`** (which would auto-generate
    DMS's keybinds) — that module needs DMS's `homeModules.dank-material-
    shell` also imported at the home-manager level for its `cfg.enable`
    reference to resolve, which reintroduces the exact `programs.
    quickshell` HM-option exposure avoided by using DMS's NixOS module
    (see the earlier DMS entry above). DMS's ~8 keybinds are hand-
    transcribed into `niri-settings.nix` instead, matching upstream's own
    bind list. Doing this surfaced **3 real key conflicts** between niri's
    own suggested defaults and what DMS wanted the same key for:
    `Mod+Comma` (niri: consume-window-into-column; DMS: settings panel —
    niri's moved to `Mod+Shift+Comma`), `Mod+V` (niri: toggle-window-
    floating; DMS: clipboard manager — niri's moved to `Mod+Ctrl+V`,
    paired with the existing `Mod+Shift+V`), and the six volume/brightness
    media keys (niri's raw `wpctl`/`brightnessctl` calls replaced with
    DMS's own `dms ipc audio/brightness ...` so DMS's on-screen indicators
    actually fire — media *transport* keys like play/pause have no DMS
    equivalent and were left as niri's original `playerctl` bindings).
  - **Not verified on real hardware.** `nix flake check` and a forced
    `system.build.toplevel.drvPath` eval both pass clean, but niri-flake's
    own build-time KDL validation (`validated-config-for`, which actually
    runs niri's validator against the generated config) only executes
    during a real derivation *build*, which this Mac can't do for
    x86_64-linux. The Nix-level checks catch wrong option names/types
    (as they did, four times, above) but not e.g. a syntactically-valid-
    to-Nix KDL value that niri itself would still reject. First real
    `nixos-rebuild switch` on pegasus is the actual test.
  - Also: the pre-existing hand-edited `~/.config/niri/config.kdl` isn't
    home-manager-owned, so it collides with home-manager now declaring
    that same path — added `home-manager.backupFileExtension =
    "pre-declarative-niri-config";` for pegasus (matching the pattern
    already used for serenity's pre-existing dotfiles) so activation
    renames rather than aborts on it. The old file will sit there
    afterward as `config.kdl.pre-declarative-niri-config` — home-manager
    doesn't clean these up on its own.
  - **First real `nixos-rebuild switch` attempt, 2026-08-11: niri-flake's
    KDL build-time validation passed clean** — `config.kdl.drv` built with
    no error, meaning every one of the ~90 transcribed binds (plus the
    touchpad settings and window-rule) validated against real niri. The
    switch still failed, but on something unrelated to niri or this
    file: DMS's Go build (`dms-shell`) needs Go ≥1.26.4, and this repo's
    then-pinned `nixpkgs` (2026-06-11) only had 1.26.3. Not a DMS commit
    problem — checked, `go.mod` had required 1.26.4 for a while already —
    just a stale lock; the `nixos-26.05` branch tip already had 1.26.5.
    **Fixed by bumping `nixpkgs` forward within the same `nixos-26.05`
    branch** (2026-06-11 → 2026-08-09; cascades to every `.follows`-linked
    input: home-manager, sops-nix, nix-darwin, plasma-manager,
    claude-desktop-debian, dank-material-shell, niri-flake). `nix flake
    check` re-run clean across all five hosts after the bump before
    retrying on pegasus.
  - **Second switch attempt, same day, succeeded** — `Done.`, new
    generation activated. Notably `niri.service` was NOT restarted as
    part of activation (this switch didn't touch niri's own package),
    which is exactly why the already-logged-in Niri session on the
    physical console survived intact this time — contrast with the
    Niri-install switch in the entry above, which crashed the
    then-running Dragonized session.
  - **But two things still needed manual intervention post-switch, both
    now confirmed fixed and worth remembering for next time:**
    1. **Niri didn't live-reload the new config** — home-manager
       activation swaps `~/.config/niri/config.kdl`'s *symlink target*
       atomically (unlink + new symlink), not an in-place file edit.
       Niri's config file-watcher apparently doesn't pick this up the
       same way it does an in-place edit (confirmed: zero niri journal
       activity after the switch, versus a clear `loaded config from
       ...` log line during earlier hand-edit testing). Fixed with
       `systemctl --user restart niri.service` — this DOES restart the
       compositor (closes windows, black screen briefly), so only do
       this when nothing valuable is open, or expect users logged in
       physically to lose their session. After restart, journal showed
       `loaded config from "/home/z/.config/niri/config.kdl"` with no
       errors, confirming the full ~90-bind config validated at runtime
       too, not just at build time.
    2. **`dms.service` never auto-started, even after the niri restart
       above** — root cause is different from #1: `dms.service` is
       `WantedBy=graphical-session.target`, but that target had been
       continuously active since the *original* Niri login (Aug 10) and
       never itself stopped/restarted — restarting a sibling unit
       (`niri.service`) doesn't restart the target it belongs to, so a
       brand-new unit `WantedBy` an already-active target never gets an
       automatic start trigger. This is a generic systemd gotcha for any
       unit newly introduced by a switch into an already-running
       session's target graph, not niri- or DMS-specific. Fixed with a
       direct `systemctl --user start dms.service` — came up clean,
       quickshell + the Go backend both initialized without error
       (bluetooth/network/clipboard managers all fine). One harmless
       warning: `Failed to watch config directory: no such file or
       directory` — `~/.config/DankMaterialShell/` doesn't exist since
       `programs.dank-material-shell.settings` was never set; DMS just
       runs on its own defaults until/unless that's configured.
    **Takeaway for any future switch that adds a new `WantedBy=graphical-
    session.target` unit to an already-logged-in session: don't assume
    it auto-starts. Check `systemctl --user status <unit>` after
    switching, and `systemctl --user start` it directly if it's sitting
    `inactive (dead)`.**
- **Remote desktop → xrdp + xorgxrdp (Plasma-over-X11, independent session
  per connection), tailscale0-gated, added 2026-07-16/17.** *Real motivation
  surfaced mid-implementation:* this is meant to eventually replace the
  physical IP-KVM (until pegasus is wired into a desk KVM switch), which
  changes the requirement from "view my live desktop remotely" to "get a
  working desktop after any reboot/logout, with no dependency on the
  physical console's state."
  *First attempt: KRDP* (KWin's built-in RDP server, ships with
  `services.desktopManager.plasma6.enable`, no packaging needed) — chosen
  initially for being Wayland-native and mirroring the actual live session.
  **Ruled out once the real requirement surfaced**: KRDP only shares an
  *already-logged-in* KWin session — confirmed via KDE's own discussion
  forum that it has no headless mode and no plans for one. It also has
  real hardware-encode fragility on virtual/headless outputs (reaches for
  VAAPI first; sessions can collapse outright if no VAAPI encoder is
  present). A follow-up idea — SSH-triggering a headless `kwin_wayland
  --virtual` instance as a systemd `--user` service for krdpserver to
  attach to — was researched and dropped for the same reason: fighting an
  explicitly-unsupported upstream path, plus added NVIDIA-proprietary +
  virtual-output risk on top.
  *Why xrdp instead:* mature, fully declarative NixOS module
  (`services.xrdp`), and this nixpkgs's `xrdp` package already strips every
  sesman backend except `[Xorg]` (uses the bundled `xorgxrdp` driver) — so
  `defaultWindowManager = "startplasma-x11"` is the entire config. Each RDP
  connection gets its own independent Xorg/Plasma session, decoupled from
  SDDM and the physical seat entirely — reachable identically whether the
  console is at the greeter, locked, or logged out, with **no autologin
  needed** (autologin was considered and explicitly declined — see below).
  Trade-off accepted: it's Plasma over X11, a second session, not a mirror
  of the physical Wayland one.
  *Access-model:* `tailscale0` only, via the existing `trustedInterfaces`
  (not `xrdp.openFirewall`) — same boundary SSH already rides on. The
  `services.xrdp` module has no per-interface bind option, so (as with the
  superseded KRDP attempt) this is enforced at the firewall, not the
  listen socket.
  *Auth:* PAM against z's real account password (`z/hashedPassword`,
  already sops-provisioned for console/SDDM login) — no new credential to
  provision, and RDP still has no notion of pubkey auth, so as with KRDP
  the "pubkey-gated" property is Tailscale's device-key trust at the
  network layer, not the RDP handshake.
  *Autologin — considered and declined 2026-07-17*: SDDM autologin into the
  daily-driver session would have closed KRDP's post-reboot blind window,
  but was rejected — leaves the physical console password-free at boot,
  which was an unwanted trade purely to work around a KRDP limitation.
  Moot now that xrdp doesn't share the SDDM-managed session at all.
  *Genuinely out of scope for any software remote desktop* (KRDP or xrdp):
  BIOS/UEFI screens, the boot-loader menu, kernel panics/hangs — none of
  that has a Linux graphics stack yet for RDP to attach to. That gap is
  what the eventual physical desk KVM switch is for, not this. LUKS unlock
  is the one boot-time gap already closed, separately, via
  `boot.initrd.network.ssh` (pre-existing).
  **Not yet verified on real hardware** — xorgxrdp's driver is
  self-contained (doesn't touch the nvidia DDX) so is expected to coexist
  fine with the proprietary driver, but this needs an actual RDP connection
  test on pegasus to confirm. See `hosts/pegasus/MANUAL-STEPS.md` §14.
- **iDrive — deferred, not packaged yet, 2026-07-13.** Not in nixpkgs.
  Investigated packaging `IDriveForLinux.deb` (v1.8.0, direct download from
  `idrivedownloads.com` — this session's environment can't fetch that URL
  itself, policy-blocked at the proxy; user downloaded and provided
  `sha256sum`/`dpkg-deb -I`/`dpkg-deb -c` output instead). Turns out to be a
  much bigger lift than the other Electron-app packages in this repo
  (Discord, Ferdium, etc.): its declared `Depends:` include
  `redis-server|valkey`, `cron`, `python3-nautilus`, `python3-pip`,
  `python3-watchdog`, `python3-psutil`, `gir1.2-nautilus-4.0`, `rsync`,
  `attr`, `xdotool` — a Redis-backed background daemon, cron-scheduled
  backups, and a Nautilus (file manager) right-click extension, all wired
  up by a 900-line `postinst` script doing real system-level setup
  (Nautilus extension registration, likely `pip install` of Python deps,
  cron configuration) at install time. A simple `home.nix` Electron-wrapper
  package (the pattern used for every other unfree Electron app here) would
  only get the GUI window running — scheduled backups, Nautilus
  integration, and the daemon itself would silently not work.
  **Decided:** worth doing properly as a real NixOS module (a redis/valkey
  service, Nautilus extension wiring, bundled Python deps via
  `python3.withPackages`, cron/systemd-timer handling) — closer in scope to
  `ollama.nix` than a package add — rather than a late-night rush job. Not
  started. Package name reference if picked up later: `idriveforlinux`,
  main binary `/opt/IDriveForLinux/idriveforlinux %U`, icon
  `idriveforlinux`, `StartupWMClass=IDriveForLinux`.
- **dankcalendar added 2026-08-11, chosen over sticking with khal+vdirsyncer
  alone.** Standalone calendar app (Local/Google/Microsoft/CalDAV/iCloud)
  from the same "Dank" suite as DMS — not a khal replacement, a genuinely
  separate app with its own daemon, tray icon, and native OAuth. Compared
  against khal directly before deciding: khal is already the lower-effort
  path (in nixpkgs, already wired as the backend for DMS's own calendar
  widget via `enableCalendarEvents`), but was still inert on this host —
  nothing had configured `vdirsyncer` to actually sync a real calendar into
  it. dankcalendar's native OAuth (no manual CalDAV URL/auth wrangling) and
  broader account support (iCloud, which khal+vdirsyncer doesn't cover as
  cleanly) won out, accepting that it runs *alongside* khal rather than
  replacing it — DMS's own widget still reads from khal, dankcalendar is a
  separate surface.
  *Packaging, `modules/nixos/dankcalendar.nix`:* no upstream Nix packaging
  exists (Flatpak/AUR/source-only at time of writing) — packaged from
  scratch, `buildGoModule` + the quickshell UI tree baked in via
  `go:embed`, following the exact shape of DMS's own package build.
  Pinned to master HEAD (`a57a8790`, no tagged release exists yet).
  Genuinely nontrivial part: replicating `core/Makefile`'s `sync-shell`
  target (copies `quickshell/` into `internal/shellembed/dist`, the
  `go:embed` target for the `withshell` build tag) — including resolving
  the `DankCommon` submodule symlink to `dank-qml-common`'s real content,
  since `go:embed` rejects symlinks (same reason the Makefile dereferences
  it via `tar -h`). Wrapped with the same Qt/QML plugin paths DMS's own
  package uses (`kirigami`, `sonnet`, `qtmultimedia`, `qtimageformats`,
  `kimageformats`) since both apps share the `dank-qml-common` widget
  library, plus an explicit `quickshell` on `PATH` rather than relying on
  it already being there system-wide via DMS's module.
  *All three hashes (dankcalendar source, dank-qml-common source, Go
  `vendorHash`) were resolved locally on this Mac* rather than round-
  tripping to pegasus for each — fetching and Go module vendoring are both
  architecture-independent operations (no actual compilation happens),
  confirmed by forcing each fixed-output derivation to build against
  `aarch64-darwin`'s own nixpkgs with `lib.fakeHash` and reading the real
  hash out of the resulting mismatch error. Only the final compile (`go
  build -tags withshell`) genuinely needed x86_64-linux.
  **First real build, 2026-08-11: succeeded on the first attempt** — no
  vendorHash mismatch, no embed-step failure, no compile error. Confirmed
  working end-to-end: `dcal version` reports the correct ldflags-injected
  version string, `dcal.service` starts clean and correctly spawns
  `quickshell` as a subprocess against the runtime-unpacked embedded UI
  (`/run/user/1000/dankcal-shell/...`), IPC socket comes up. One benign
  warning in the log (`Failed to register with host portal... Connection
  already associated with an application ID`) — same class of harmless
  D-Bus name-registration warning already seen from niri's own screensaver/
  keyboard-monitor services; service stayed active, not a crash.
  Same `graphical-session.target`-already-active gotcha as `dms.service`
  applied here too (see the niri-flake switch entry above) — needed a
  direct `systemctl --user start dcal.service`, didn't auto-start on its
  own.
  **Not yet done:** actually adding a calendar account (`dcal account`) —
  needs an interactive login (Google/Microsoft OAuth, or a CalDAV/iCloud
  app-password flow), can't be driven from this SSH session. See
  MANUAL-STEPS.md §18.

- **Keyring (Secret Service) → gnome-keyring, declared; KWallet's PAM unlock
  turned off.** *alt:* KWallet as the single provider, or leave both as-is.
  *Why:* nothing in the config named a keyring, yet three modules each pulled
  one in — `desktop-plasma.nix` (Plasma 6's kwalletd6 + ksecretd, with
  `pam_kwallet` wired into the `login` stack by nixpkgs' plasma6 module, which
  SDDM substacks), `desktop-cosmic.nix` and `desktop-niri.nix` (both
  `services.gnome.gnome-keyring.enable = lib.mkDefault true`, the latter also
  pinning `xdg.portal.config.niri."org.freedesktop.impl.portal.Secret"` to
  gnome-keyring). Evaluating the pre-change closure confirmed **both** were
  enabled and both auto-unlocked at every graphical login. Only one can own
  `org.freedesktop.secrets`, so which store the browsers and every Electron
  app actually wrote to was decided by startup order.
  That is sharper on this host than it sounds, because the `systemd --user`
  manager and `graphical-session.target` persist across session switches (the
  same property behind the `dms.service`/`dcal.service` auto-start gotcha
  above): the winner holds the bus name until a full logout or reboot, so
  secrets stored under one owner silently vanish under the other — presenting
  as "the browser forgot my logins", not as a keyring fault.
  gnome-keyring was picked because Niri is the daily-driver session and both
  it and COSMIC already default to it, niri's Secret portal is already pinned
  to it, and it is the only one of the two that needs no per-session glue in
  all four sessions. KWallet outside Plasma would need two pieces Plasma
  supplies for free: `ksecretd` started by hand (its D-Bus activation name is
  `org.kde.secretservicecompat`, never the `org.freedesktop.secrets` that apps
  request) and `plasma-kwallet-pam.service` given a `WantedBy` (it ships with
  `PartOf=graphical-session.target` and nothing else).
  Cost accepted: a KDE app in the Plasma/Dragonized sessions that genuinely
  wants the wallet now prompts rather than opening silently. Nothing on this
  host does — wired ethernet, no KDE PIM. Reversing the decision is the two
  `mkForce` lines in `modules/nixos/keyring.nix` plus disabling gnome-keyring.
  **Not verified on hardware** — the switch, and which daemon ends up owning
  the bus name afterward, still needs a real login. See MANUAL-STEPS.md §19.
- **Dual-head bring-up, 2026-08-18 — the pre-existing DP KVM abandoned for
  now, and a QuickShell crash found and traced along the way.** Root cause
  and current state are in `HARDWARE-MAP.md` §8 (a ~10 ft passive DisplayPort
  run from the GPU to the KVM, exceeding what passive DP can carry for 4K60
  once the switch's own mux and the second cable segment are counted in the
  same channel); logged here because of what it says about the
  DankMaterialShell decision above, not for the cabling itself.
  *The QuickShell crash:* toggling the KVM's input to test the diagnosis
  repeatedly hotplugged a display, and each hotplug also makes the GPU's
  DisplayPort-embedded audio sink (an IEC958/S-PDIF-style device) appear and
  disappear. One of those churns crashed Quickshell — `systemd-coredump`
  caught a `QAudioContext` thread, stack trace bottoming out in
  `libpipewire-module-protocol-native`'s event demarshalling, immediately
  after a `spaVisitChoice: parse error` on that sink's `Spa:Enum:ParamId:
  EnumFormat`. DMS's `systemd --user` service restarted it within a couple of
  seconds without help.
  *Why this doesn't reverse the decision above, but does qualify it:* the
  crash is in Qt Multimedia's PipeWire audio path, not in DMS's own
  screen-hotplug handling — `ShellCore`'s surface-recovery logging (`Screen
  reconnect detected`, `Surface recovery triggered by: screen-reconnect`)
  ran correctly through the same events and never dropped a bar. So the
  multi-monitor case DMS was chosen for is still solid; what's now known is
  that *any* DP hotplug on this host — a KVM switch, unplugging a monitor,
  eventually a capture card or a different KVM — can take Quickshell down as
  a side effect, via audio, not video. Expect it, don't chase it: DMS's own
  restart is the recovery, `systemctl --user restart dms.service` if it
  doesn't come back on its own. Not root-caused past "PipeWire's protocol
  parser doesn't like something about this sink's format announcement" —
  could be Qt Multimedia, Quickshell, or PipeWire itself; not filed upstream.
  *The output layout, declared afterward:* niri auto-picked mode/scale/
  position before this, which produced a real error on first bring-up — the
  LG came up at 1920x1080 on its 4K panel while the Dell took its preferred
  3840x2160@59.997, at different scales, so windows resized crossing between
  them. `niri-settings.nix`'s `outputs` block now declares both explicitly,
  keyed on EDID identity rather than connector name — during this same
  bring-up the same monitor appeared as `DP-2` and then `DP-3` across a
  recabling, which a `DP-N`-keyed config would have silently stopped
  matching. Scale 1.25 on both gives matching logical heights
  (3840x2160 / 1.25 = 3072x1728) despite the panels' different physical PPI
  (LG 31.5" ≈140, Dell 27" ≈163). VRR left off deliberately — the Dell
  reports it supported-but-disabled and the LG doesn't support it at all, so
  enabling it is a decision to make on purpose later, not a byproduct of
  declaring the layout. DMS also drives outputs via wlr-output-management
  and keeps its own `DisplayConfigState` profile; the niri block is meant to
  be authoritative — clear DMS's saved profile if the two disagree rather
  than editing both.

- **DMS settings.json → snapshot/restore script, not a Home-Manager symlink**
  (2026-08-21). *alt:* `config.lib.file.mkOutOfStoreSymlink` pointing
  `~/.config/DankMaterialShell/settings.json` at a repo-tracked file, for
  live GUI edits to land directly in the git working tree. *Why rejected:*
  DMS persists settings via Quickshell's `FileView { atomicWrites: true }`
  (`Common/SettingsData.qml`), which writes a temp file and `rename()`s it
  over the target path. `rename()` onto a symlinked path replaces the
  symlink itself rather than following it to the target — so the first
  setting toggled through the DMS GUI would silently detach
  `settings.json` from the repo and turn it back into an ordinary file, with
  no error surfaced. `home.file`'s in-store form has the same problem plus
  it's read-only to begin with (DMS does detect that case — `onSaveFailed`
  sets an internal read-only flag — but that only means it fails safe, not
  that edits reach git).
  Went with `scripts/dms-settings.sh snapshot|restore` instead: `snapshot`
  copies the live file to `hosts/pegasus/dms-settings.json` for manual
  review/commit, `restore` copies it back (refuses to clobber an existing
  live file unless `FORCE=1`). `home.nix`'s `seedDmsSettings` activation
  script additionally seeds a *fresh* host (no live file yet) from that
  checkpoint, so a rebuild-from-scratch starts from the last-known-good
  config rather than DMS's defaults — it never touches an already-existing
  live file, so it can't clobber an in-progress GUI experiment.
  Checked the settings schema for anything that shouldn't be committed in
  plaintext: nothing secret (one unrelated `lockScreenShowPasswordField`
  bool); it does capture `weatherLocation`/`weatherCoordinates` if those get
  set, worth knowing before committing.
  **No checkpoint committed yet** — `hosts/pegasus/dms-settings.json` only
  exists after `dms-settings-snapshot` is run on real hardware with a DMS
  config worth keeping; nothing here fabricates one. *(Superseded: the
  checkpoints were committed later and moved to private `dux-state` on
  2026-10-25; see that entry.)*
  **Extended 2026-08-23** to also cover `plugin_settings.json` (per-plugin
  enabled flag + config — a second file DMS saves the same atomic way,
  separate from `settings.json`), and added a `diff` action (compares live
  vs. checkpoint without touching either — what `snapshot` would capture or
  `restore` would overwrite). `snapshot`/`restore`/`diff` all now take an
  optional `[settings|plugins|all]` target, defaulting to `all`; `home.nix`'s
  `seedDmsSettings` seeds both checkpoints independently, same never-clobber
  rule as before.

- **Bambu Studio blank build plate (Prepare/Preview tabs), 2026-08-22 — fixed
  via `overrideAttrs` in `hosts/pegasus/home.nix`, routing its OpenGL canvas
  through Mesa + Zink instead of the NVIDIA vendor GL libs.** *alt 1:* bump
  this flake's shared `nixpkgs` input to a post-2026-05-27 `release-26.05`
  revision and use the real `withNvidiaGLWorkaround` package arg upstream
  shipped for exactly this. *Why not:* `nixpkgs` is a single input shared by
  every host in the fleet (`hosts/*`), so that bump would move package
  versions fleet-wide just to fix one desktop app on one host — too broad a
  blast radius for this. *alt 2:* switch to the Flatpak build (several
  reports it renders fine on identical NixOS/NVIDIA hardware) or to
  OrcaSlicer. *Why not:* this repo has no Flatpak plumbing, and OrcaSlicer is
  a separate app already installed alongside Bambu Studio, not a substitute
  for Bambu-specific cloud features.
  *Why the bug happens:* not niri/xwayland-satellite-specific — Bambu
  Studio's wxWidgets OpenGL canvas is broadly fragile against NVIDIA's
  proprietary GL on Linux; the toolbars/panels are plain widgets and render
  fine, only the GL-backed 3D canvas doesn't. Same symptom reported across
  Hyprland, GNOME, KDE X11, and Docker+NVIDIA — tracked upstream at
  https://github.com/NixOS/nixpkgs/issues/498311. nixpkgs fixed it via a
  `withNvidiaGLWorkaround` package arg
  (https://github.com/NixOS/nixpkgs/pull/522161, merged + backported to
  `release-26.05` 2026-05-27) that sets four env vars forcing the GL context
  through Mesa's Zink driver (OpenGL-over-Vulkan, still hardware-accelerated
  via NVIDIA's own Vulkan ICD) instead of NVIDIA's GLX/EGL vendor libs. This
  flake's `nixpkgs` was locked 2026-01-08, well before that merge, so the
  fix is hand-applied via `overrideAttrs` appending the same
  `gappsWrapperArgs` the upstream fix uses, rather than waiting for the pin
  to catch up.
  **Confirmed on hardware, same day:** the build plate renders correctly
  after `nixos-rebuild switch` on pegasus.

  **Superseded same day** by pulling `bambu-studio` from a second, standalone
  `nixpkgs-bambu-studio` flake input pinned to commit `13b979d` (2026-05-27,
  `git+https://github.com/NixOS/nixpkgs.git?rev=13b979d75662827615c1de6dd22f87e6296ba71d`)
  instead of the hand-rolled `overrideAttrs`. That commit both bumps
  `bambu-studio` to 02.05.00.67 (from this flake's pinned 02.03.01.51 — two
  version bumps: 02.04.00.70, then 02.05.00.67) *and* already carries the
  real `withNvidiaGLWorkaround` package arg, so `hosts/pegasus/home.nix` now
  just does `pkgs'.bambu-studio.override { withNvidiaGLWorkaround = true; }`
  against that pinned `pkgs'` — the actual upstream fix, not a hand-copied
  reimplementation of it — while keeping the same "don't touch the shared
  `nixpkgs` input" reasoning above (same blast-radius argument, this is a
  second isolated input, not a bump of the fleet-wide one).
  One gotcha hit doing this: `nixpkgs-bambu-studio.legacyPackages.<system>`
  (unlike the main `nixpkgs`, which gets `nixpkgs.config.allowUnfree = true`
  fleet-wide via `modules/nixos/common.nix`) has `allowUnfree` unset, and
  `bambu-studio` was marked `agpl3Plus unfree` in nixpkgs the same day as the
  GL fix (commit `4acf48b`) — evaluating it through plain `legacyPackages`
  throws. Fixed by constructing the pkgs set explicitly in `flake.nix`
  (`import nixpkgs-bambu-studio { system = ...; config.allowUnfree = true; }`)
  instead of using `legacyPackages` directly.
  Validated with `.claude/hooks/flake-check-sandboxed.sh` (`nix flake check`
  against every input rewritten to git+https at its exact locked rev, to
  route around this sandboxed session's GitHub-tarball-fetch 403 — see that
  script's own header comment) — exits 0 across all five configs. Actual
  `nixos-rebuild switch` + relaunch on pegasus still needed to confirm this
  refactor didn't change runtime behavior versus the already-confirmed
  hand-rolled version.
  **Superseded 2026-10-11:** bambu-studio now comes from `nixpkgs-apps`,
  workaround kept — see "Desktop apps from `nixpkgs-apps`" below.

- **OrcaSlicer bumped 2.3.1 -> 2.3.2, 2026-08-22** — pulled from a third
  standalone flake input, `nixpkgs-orca-slicer`, pinned to nixpkgs commit
  `e749b91` (2026-03-23, the exact commit that bumped `orca-slicer` in
  nixpkgs), for the same reason and via the same mechanism as
  `nixpkgs-bambu-studio` above. *alt considered:* hand-override
  `version`/`src`/hash to chase OrcaSlicer's actual upstream latest stable
  (v2.4.2, 2026-07-07) directly, skipping nixpkgs entirely. *Why not, for
  now:* nixpkgs hasn't packaged anything past 2.3.2 yet (checked
  `release-26.05` HEAD 2026-08-22), so there's no already-vetted patch set
  for 2.4.x to build against — this repo's existing patches (webkit linking,
  opencv, cmake4, gcc15 stdint) are pinned to what 2.3.x needs, and
  reworking them by hand with no build/eval access in this session to
  validate against was judged not worth the risk for a UI that (confirmed on
  hardware, same day) already renders correctly at 2.3.1 — unlike Bambu
  Studio, this one isn't fixing a real bug, just chasing a newer version.
  No GL workaround applied here: OrcaSlicer's own NVIDIA/Zink route has a
  documented regression risk the Bambu Studio one doesn't (Zink reportedly
  breaks OrcaSlicer's Home/Device/Project pages and printer/filament preset
  dialogs on some driver versions — see
  https://github.com/OrcaSlicer/OrcaSlicer/issues/9474, closed
  not-planned/stale) — moot here since this host's viewport already works
  without it.
  Validated the same way as `nixpkgs-bambu-studio` above
  (`flake-check-sandboxed.sh`, exit 0). Not yet confirmed with a real
  `nixos-rebuild switch` on pegasus.
  **Superseded 2026-10-11:** orca-slicer now comes from `nixpkgs-apps`, at
  2.4.2 — see "Desktop apps from `nixpkgs-apps`" below.

- **Opened UDP 2021 + 1900 on the firewall for Bambu printer LAN
  auto-discovery, 2026-08-22.** Bambu/Orca don't send a discovery query —
  the printer periodically broadcasts its presence over UDP (source port
  1900), and the slicer just listens for it on 2021. `networking.firewall.
  enable = true` is set fleet-wide (`modules/nixos/common.nix`), and until
  now nothing on pegasus opened either port, so that unsolicited inbound
  broadcast was silently dropped — the printer likely wasn't appearing on
  its own in LAN-only mode. *alt considered:* skip the firewall change
  entirely and add the printer manually by IP + access code in Bambu
  Studio (Device tab), since every actual data-plane connection — file
  send over FTPS, MQTT status, camera stream — is outbound from the
  slicer and was already unaffected by the firewall. *Why not:* Zoe wants
  real auto-discovery, not just a workaround.
  Requires the printer to be on the same L2 broadcast domain as pegasus —
  confirmed same VLAN, bridged across a LAN/WLAN boundary (i.e. wired
  pegasus, printer on Wi-Fi, same AP/VLAN) rather than crossing an actual
  router/VLAN boundary, which broadcast wouldn't survive without a relay
  (e.g. https://github.com/inindev/bambu-bridge). If discovery still
  doesn't work after this, suspect client isolation on the AP (common on
  guest/IoT SSIDs, blocks broadcast between wireless clients even on the
  same subnet) before assuming the firewall rule is wrong.
  Validated with `flake-check-sandboxed.sh` (exit 0). Not yet confirmed on
  hardware — needs `nixos-rebuild switch` + checking whether the printer
  now appears automatically in Bambu Studio's device list.

- **Signal Desktop added, 2026-08-25.** `signal-desktop` confirmed present in
  the pinned nixpkgs (v7.83.0, license AGPL-3.0-only — free, no
  `allowUnfree` needed) before adding, same practice as the original
  2026-07-11 desktop-apps batch. Added to `home.packages` alongside the
  other chat clients (discord, ferdium). No further wiring needed —
  Signal's own account linking (scan a QR code from an existing mobile
  install) happens interactively on first launch, same as Discord/Ferdium
  needed no declarative account setup.
  Validated with `flake-check-sandboxed.sh`. Not yet confirmed on hardware.

- **Kernel pinned to 7.1 (`linuxPackages_7_1`), was `linuxPackages_latest`,
  2026-08-25.** A routine flake bump moved `linuxPackages_latest` from
  7.1.7 to 7.2, which broke the NVIDIA production driver two different
  ways on real hardware:
  1. Kernel 7.2 dropped `strncpy()`'s declaration from `<linux/string.h>`
     entirely (only `strscpy()` remains). Fixable — patched via a local
     compat shim (`#define strncpy nv_compat_strncpy`) into the four
     nvidia-open files that call it directly.
  2. With (1) fixed, the build got further and hit kernel 7.2 renaming
     `struct drm_atomic_state` to `struct drm_atomic_commit` and
     removing/renaming its lifecycle functions
     (`drm_atomic_state_alloc/_free/_put/_init/_default/_clear`) — a real
     DRM-subsystem API restructure, 44 call sites across 7 files in
     nvidia-open's `kernel-open/nvidia-drm/`. Unlike (1), this isn't a
     safe rename-only shim candidate: it's not verifiable from the kernel
     header alone whether object allocation/ownership semantics changed
     along with the names, and a wrong guess risks a driver that
     *compiles* but misbehaves at runtime (KMS/Wayland corruption, hangs).
  *alt tried:* fall back to `hardware.nvidia.open = false` (the closed/
  proprietary kernel module) instead of chasing (2), on the theory that
  its kernel-interface glue might have dodged the break. *Why not:*
  confirmed on real hardware — the closed driver has its own separate
  `kernel/` source tree (bundled inside the `.run` installer, distinct
  from nvidia-open's `kernel-open/` GitHub tree) and it hit the identical
  strncpy issue in its own copy of `os-interface.c`. Given that, and
  that the closed tree's source isn't inspectable at all without a real
  `download.nvidia.com` fetch (unfree, no public mirror), continuing to
  patch blind against a wall already too risky to hand-patch in the
  *readable* open tree was judged worse than just pinning the kernel back.
  Pinning to 7.1 needs no driver-source patches at all — `hardware.nvidia`
  in `modules/nixos/nvidia.nix` is back to its original clean state
  (`open = true`, no `postPatch` overrides). Bump `boot.kernelPackages`
  back to `linuxPackages_latest` once nixpkgs/NVIDIA ship a real 7.2 fix;
  nothing in `nvidia.nix` needs to change when that happens.
  Confirmed on real hardware: the strncpy fix and the drm_atomic_state
  break were both hit via actual `nrs` runs on pegasus (not just eval).
  The 7.1 kernel pin itself was validated with `flake-check-sandboxed.sh`
  (exit 0) but not yet confirmed with a real `nixos-rebuild switch`.
  **Superseded 2026-10-11** by "Kernel → the release LTS" below.

- **SDDM `defaultSession` switched from "plasma-dragonized" to "niri",
  2026-09-01.** Niri (added 2026-08-10, see above) is now the daily driver;
  Plasma/Dragonized/COSMIC stay registered as selectable SDDM sessions,
  they're just no longer pre-selected at the greeter. "niri" is nixpkgs'
  niri package's declared `passthru.providedSessions` value (confirmed
  against `nixos/modules/programs/wayland/niri.nix` and
  `pkgs/by-name/ni/niri/package.nix` on the `release-26.05` branch) — the
  same session name `programs.niri.enable` already registers via
  `services.displayManager.sessionPackages`, so no new session wiring was
  needed, just the one-line `defaultSession` change in
  `desktop-plasma.nix` (SDDM's own module stays the owner of that option,
  same as before). Not yet confirmed on real hardware.

- **Convention (Zoe, 2026-09-06): prefer GUI tools on pegasus, but not
  dogmatically.** When a tool exists in both GUI and headless/CLI form (as
  with Proton Bridge above), default to the GUI variant. *Why:* Zoe's
  stated rationale — a GUI usually surfaces errors and warnings visibly on
  the desktop she's actually sitting at, where a background service fails
  silently unless someone thinks to check `systemctl`/logs. She's not
  opposed to non-GUI tooling; propose it where it genuinely fits better,
  with the caveat called out: a headless service only alerts if monitoring
  is wired up, and a tray app only alerts if it's actually autostarted and
  running.
- **DDC/CI switching research, 2026-09-07 — findings recorded ahead of the
  actual script, not yet a decision.** The plan under consideration: replace
  a hardware KVM with `ddcutil` (already wired in via `hardware.i2c.enable`
  and the NVIDIA `RMUseSwI2c` fix, both `modules/nixos/nvidia.nix`/
  `hosts/pegasus/configuration.nix`) commanding a monitor's own input-select
  VCP feature (0x60) to switch which machine it's showing, for sharing with
  the Mac and/or a future work laptop. Third monitor for this is a **Dell
  S2722QC** (corrected from an initial S2721QC guess) — same panel family as
  the existing S2721QS, but adds USB-C (DP Alt Mode + 65W PD), a USB-A
  upstream hub, HDMI 2.1, and Dell's own "Auto Select" KVM firmware. The
  4070 has no native USB-C output, so feeding its USB-C port from pegasus
  needs a DP-to-USB-C cable — likely unnecessary, since that port reads as
  intended for the Mac/laptop side, with pegasus on DP or HDMI instead.
  *DDC/CI only works on the currently active input* — confirmed independently
  twice, not just inferred: general community consensus, and
  [`i3v/monitor_input_control`](https://github.com/i3v/monitor_input_control),
  a prior-art project doing the same kind of switching, which had to run a
  script on *both* connected PCs because the inactive one can't reliably
  reach the monitor over DDC. Plan around this from the start rather than
  discovering it after wiring up pegasus alone.
  *Auto Select can fight a scripted switch.* Dell's community threads
  describe the S2722QC-family's own KVM auto-detect firmware disagreeing
  with an external DDC command about which input should be active. Set
  Auto Select to **Off** in the OSD (not "Prompt") before relying on
  `ddcutil` — several reported fixes only worked after that.
  *A real conflict to watch for, not yet hit:* Dell has a documented bug
  ([KB000197189](https://www.dell.com/support/kbdoc/en-us/000197189)) where
  the S2722QC flickers with Apple Silicon Macs set to "Variable" (40-60 Hz)
  refresh — fixed by macOS ≥13.0.1 and forcing a fixed 60 Hz on the Mac
  (has to be reset after every Mac reboot, per Dell). One community-reported
  workaround for the same flicker is **disabling DDC/CI on the monitor** —
  which would break the switching script for that machine. If the flicker
  shows up, use the fixed-60Hz fix, not the DDC/CI one.
  *Lower-confidence, not acted on:* the S2721QS is DisplayPort 1.2, not 1.4
  — HBR2×4 still comfortably covers the 4K60 8-bit mode already running, but
  it's a hard ceiling on that monitor, unrelated to the GPU or any cable.
  Scattered independent reports of a low-brightness flicker on some S2721QS
  units (unrelated to PWM, which rtings measured as genuinely absent) —
  sounds like a firmware/batch issue, not confirmed as universal; try
  maximum brightness as a first diagnostic step if it's ever seen.
  *Not yet identified:* the existing left-hand monitor reports only
  `"LG Electronics LG HDR 4K"` over EDID — confirmed to be a generic string
  LG's GoldStar (`GSM`) vendor code reuses across multiple actual models,
  not a real model number. No monitor-specific research possible until the
  real model number comes off the unit itself.
- **NanoKVM dropped, 2026-09-08 — reversing this repo's own "do not reclaim
  it" position, with the cost accepted.** The third monitor (Dell S2722QC)
  took `HDMI-A-1`, and the 4070 has exactly one HDMI output, so an HDMI
  capture device and a third display cannot both exist on this host.
  *What this gives up:* the xrdp decision above is explicit that BIOS/UEFI
  screens, the boot-loader menu and kernel panics are out of scope for any
  software remote desktop, and `HARDWARE-MAP.md` §1 called the NanoKVM
  "load-bearing, not incidental" for exactly that reason. Dropping it leaves
  pegasus with **no out-of-band console**: a failed boot, a firmware menu or
  a panic now requires being physically at the machine. That is a real
  regression in recoverability, taken knowingly rather than overlooked.
  *Why it was acceptable anyway:* pegasus is a desk machine that its owner
  sits at, not a headless server in another room — the fleet hosts where
  out-of-band access actually matters (galactica, memory-alpha) have their
  own paths, and this host's LUKS remote-unlock over initrd SSH covers the
  one recurring remote case. `boot.kernel.sysctl."kernel.panic" = 600`
  stays as the concession that matters: ten minutes to read a panic before
  the box reboots.
  *The exit, if it is ever wanted back:* DP-3 is free, so a DP→HDMI adapter
  would restore it without displacing a monitor — or move the S2722QC to
  DP-3 (it has a DisplayPort input) and give `HDMI-A-1` back. The latter
  would also change that output's declared refresh from 60.000 to whatever
  DP negotiates; see the comment in `niri-settings.nix`.
- **DMS's `session.json` checkpointed too, wholesale rather than filtered
  (2026-09-09).** Extends the snapshot/restore decision above, which only
  ever covered two of DMS's three persisted files. The third,
  `$XDG_STATE_HOME/DankMaterialShell/session.json`, is misnamed for what it
  holds: despite the state directory it carries durable configuration —
  `isLightMode`, the wallpaper (including per-monitor and separate
  light/dark wallpapers), the night-mode and auto-theme schedules, pinned
  dock and bar apps, tray order, `recentColors`. 110 persisted properties in
  all, confirmed against `quickshell/Common/SessionData.qml` at the revision
  in `flake.lock`; the path is set at its line 1590 from
  `StandardPaths.GenericStateLocation`. Left unhandled, a rebuild from
  scratch came up with none of it, which is precisely what `seedDmsSettings`
  exists to prevent.
  *Wholesale, not a curated subset.* Some of those 110 are genuinely
  transient — `monitorScrollPositions`, the runtime-discovered
  `installedTerminals`, the computed `themeModeNextTransition` — so a filter
  down to the durable ones was the obvious alternative, and would give
  cleaner diffs. Rejected because the filter is the same bug in a new place:
  it needs updating every time DMS adds a property, and when it inevitably
  drifts the failure is silent — a new setting simply is not captured, and
  nobody finds out until a rebuild loses it. That is the exact failure this
  entry is fixing. A faithful copy cannot drift. Restoring a stale
  `monitorScrollPositions` is also harmless in a way that failing to restore
  a wallpaper is not, so the asymmetry favours copying everything.
  *Location data, handled by surfacing rather than stripping.* `session.json`
  carries `latitude`/`longitude` once night mode's location automation is
  used, and `settings.json` carries `weatherLocation`/`weatherCoordinates` —
  flagged in the entry above as worth knowing before committing. Filtering
  them out would have made `restore` a half-restore, so instead
  `dms-settings.sh` now names them at snapshot time, on stderr, while the
  diff is still under review. The workflow already required a human to look
  before committing; this makes that look an informed one rather than one
  that depends on remembering. ⟨No checkpoint with real coordinates has been
  committed — `hosts/pegasus/dms-session.json` does not exist until someone
  runs `snapshot` on the host.⟩ *(Corrected 2026-10-25: false. Three
  2026-09-08 commits carry full-precision coordinates; see the `dux-state`
  entry.)*
- **`qt.platformTheme = "qt5ct"` set system-wide, accepting that it changes
  Qt theming in the Plasma and Dragonized sessions too, 2026-09-09.**
  DMS's "apply colours to Qt" button reported `failed to apply Qt colors`.
  The cause is not subtle: DMS's `quickshell/scripts/qt.sh` writes
  `custom_palette=true` + `color_scheme_path=…/DankMatugen.colors` into
  `qt5ct.conf`/`qt6ct.conf`, and `exit 1`s outright if neither a `qt5ct`
  nor a `qt6ct` binary is on `PATH`. Neither was installed anywhere in this
  flake.
  *Why the NixOS `qt` module rather than an ad-hoc package + env var:*
  `qt.platformTheme = "qt5ct"` is the single value that installs *both*
  `libsForQt5.qt5ct` and `qt6Packages.qt6ct` and sets
  `QT_QPA_PLATFORMTHEME` to the key both plugins register under —
  home-manager's own `qt` module independently maps its `qtct` theme to the
  same string, which is the corroboration that the Qt6 plugin answers to
  the Qt5 name. `qt.enable` is set explicitly even though `plasma6.nix`
  already sets it, so Qt theming does not quietly stop working the day the
  Plasma session is removed.
  *Why system-wide and not in niri's `environment` block, where DMS's docs
  put it:* it cannot honestly be scoped there. `niri-settings.nix` already
  documents that this host's `systemd --user` manager is shared and
  persistent across session switches and that `niri-session` imports into
  it — so a "niri-only" `QT_QPA_PLATFORMTHEME` would leak anyway, just
  non-deterministically, depending on whether a niri session had run since
  boot. `configuration.nix` states the real scope.
  *The cost, taken knowingly:* the comment this replaces in
  `niri-settings.nix` refused `QT_QPA_PLATFORMTHEME=gtk3` precisely because
  leaking it would displace Plasma's native theming, and that reasoning
  still holds for `qt5ct` — `plasma-workspace`'s `startplasma.cpp` sets no
  `QT_QPA_PLATFORMTHEME` of its own, so nothing in the Plasma session wins
  the argument back. Qt apps under Plasma/Dragonized will take qt6ct's
  matugen palette instead of Breeze's. Accepted because those sessions are
  no longer in daily use here (niri has been `defaultSession` since
  2026-09-01). It is not a lock-in: deleting the `qt` block restores the
  previous behaviour on the next rebuild.
  *Still unverified:* the Plasma-side effect above is reasoned from
  upstream source, not observed. Worth one look at a Plasma session after
  the first rebuild.
  *Deliberately left unset:* `qt.style`. It would export
  `QT_STYLE_OVERRIDE`, which sits on top of the very palette DMS is trying
  to apply.
- **DMS's `scripts/qt.sh` is patched in-package (2026-09-08), rather than
  worked around in the config** — the palette DMS generates for Qt apps had
  never applied, on this host or any other. Two independent upstream bugs,
  both in that one script:
  *1. The palette is written to a file qt6ct cannot parse.* `qt.sh`
  hardcodes `color_scheme_path` to `$HOME/.local/share/color-schemes/`
  `DankMatugen.colors` — the **kcolorscheme** template's output, in KDE
  format (`[KDE]`, `[General]`, `[Colors:*]`). qt6ct's own plugin reads
  `custom_palette` and `color_scheme_path`, then parses the target for
  `[ColorScheme]` / `active_colors` / `disabled_colors` /
  `inactive_colors` (all four strings are present in
  `libqt6ct-common.so.0.11`). The KDE file has none of them, so the palette
  comes back empty and Qt apps fall back to stock Fusion grey — with the
  button still reporting success. Meanwhile each tool's *own* matugen
  template (`matugen/configs/qt{5,6}ct.toml`, both fed by
  `templates/qtct-colors.conf`) already writes a correct 21-field
  `[ColorScheme]` file to `$XDG_CONFIG_HOME/qt{5,6}ct/colors/matugen.conf`,
  and always has: on this host both files carry the same mtime as
  `DankMatugen.colors`, i.e. every matugen run has been generating them.
  The patch shadows `color_scheme_path` inside `update_qt_config` with a
  path derived from the config file being written, so each tool gets its
  own scheme.
  *2. The from-scratch write emits a literal `\n`.* When `qt5ct.conf` /
  `qt6ct.conf` doesn't exist yet, `qt.sh` creates it with a `printf` whose
  format string is single-quoted `\\n` — so the file lands as one
  unparseable line. Masked on any machine where the qt6ct GUI has run
  once, which is why it survived upstream; it fires on exactly the
  rebuild-from-scratch case the DMS checkpointing exists to protect. Found
  while testing fix 1 against a scratch `$HOME`, not by inspection.
  *Why patch the package, not manage the config declaratively:*
  `qt{5,6}ct.conf` is not ours to own — qt6ct writes fonts and its own
  window geometry back into it at runtime, so it cannot be a read-only
  home-manager symlink, and `qt.sh` `sed`s over the file on every "apply
  colours to Qt" regardless. Fixing the writer is the only durable place.
  *Why `--replace-fail` and not a patch file:* both anchors are single
  lines, unique in the file, and the build fails loudly if upstream
  changes either — which is the desired behaviour, since the shim should
  be deleted the moment upstream fixes this rather than silently
  no-op'ing.
  *Upstream status, checked 2026-09-08:* unfixed at master HEAD
  (`8fe918ff`). Only two commits have ever touched `qt.sh` — `24e80050`
  (monorepo move) and `7c88865d` (pre-commit refactor), both structural —
  so bumping the flake input will not fix it. No issue or PR reports
  either bug. Issue #2951 (closed/completed, a different complaint about
  the template's `BrightText` mapping) is corroboration rather than a
  duplicate: its reporter's environment block quotes
  `color_scheme_path=~/.config/qt6ct/colors/matugen.conf`, so upstream has
  already accepted that as the correct wiring. PR #3019 (merged, qtengine
  support) states outright that "`qt.sh` is unchanged" and routes around
  its failure instead.
  *Verified:* the built script rewritten as intended, and run end-to-end
  against a scratch `$HOME` with stub `qt5ct`/`qt6ct` binaries — the
  pre-existing-config path rewrites `color_scheme_path` to
  `…/qt6ct/colors/matugen.conf`, the from-scratch path writes a proper
  three-line `[Appearance]` block, and each tool gets its own scheme file.
  Then confirmed on the hardware after a `nixos-rebuild test` (2026-09-08):
  both configs held the old `DankMatugen.colors` path before pressing
  **apply colours to Qt** and each held its own
  `~/.config/qt{5,6}ct/colors/matugen.conf` after. Whether the palette then
  renders in a Qt app was then confirmed too: qt6ct shows the matugen
  palette instead of stock Fusion grey. The feature has never worked on this
  host until now.
  *Update 2026-10-21, Dux 2.0:* upstream fixed bug 2 on its own
  (`49a639a3`, "qt: write real newlines…", upstream issue #3457, shipped in
  v2.0.0), so its substitution stopped matching and was dropped — issue
  #110's case 1, for that half only. Bug 1 is unchanged in 2.0: `qt.sh` still
  hardcodes `DankMatugen.colors`, while matugen still writes the correct
  `qt{5,6}ct/colors/matugen.conf`. That substitution stays.
- **Plasma and COSMIC to be removed, deferred 2026-09-09 — and `desktop-plasma.nix`
  is not the file to delete when that happens.** Neither session is in daily use
  since niri became `defaultSession` (2026-09-01) and both had degraded; the
  removal was scoped, then deliberately postponed until there is time for the
  downstream work. This entry exists so that work does not have to be
  rediscovered — and so the trap below is not walked into.
  *The trap:* `modules/nixos/desktop-plasma.nix` is named for Plasma but owns
  four unrelated concerns, and exactly **one line** of it is Plasma
  (`services.desktopManager.plasma6.enable`). The other three are load-bearing
  for niri: `services.displayManager.sddm` (the sole display manager on this
  host — no other module enables one), `services.displayManager.defaultSession
  = "niri"`, and the entire audio stack (`services.pipewire`,
  `security.rtkit.enable`, `services.pulseaudio.enable = false`). Deleting the
  file to "remove Plasma" would leave the host with no way to log in and no
  audio — the latter being the same subsystem whose failure took DMS/QuickShell
  down during the multi-monitor bring-up. Removing Plasma means editing that
  file, not deleting it; the SDDM/session/audio blocks want rehoming first.
  *COSMIC, by contrast, is genuinely trivial:* `desktop-cosmic.nix` is a single
  option, owns nothing shared, and can go with its import line whenever.
  *Dragonized goes with Plasma, not separately:* its start script execs
  `startplasma-wayland` from `kdePackages.plasma-workspace`, so it is a Plasma
  session wearing a theme. Removing it also frees the `dr460nized-src` and
  `window-title-applet-src` flake inputs and `modules/nixos/dragonized/`.
  *What disappears silently:* Okular and Ark arrive via plasma6's default app
  set, not via any explicit package entry. Two `home.nix` comments are written
  around them — the `unrar` entry explains that it fixes RAR *in Ark*, and the
  `zathura` entry explains that zathura is deliberately the lightweight
  alternative to Okular rather than a replacement. Both comments become wrong
  the moment plasma6 goes, so re-add whichever apps are wanted explicitly and
  fix the comments in the same change.
  *The rest of the surface:* `home.nix`'s `programs.plasma` block, its
  vicinae-toggle desktop entry and `kbuildsycoca6` activation step, and
  `flake.nix`'s `plasma-manager` input together with its
  `home-manager.sharedModules` entry. Only pegasus imports any of the four
  `desktop-*.nix` modules, so nothing fleet-wide is affected.
  *Already paid forward:* the qt5ct/qt6ct change sets `qt.enable = true`
  explicitly rather than relying on `plasma6.nix` setting it (see that entry),
  so Qt theming survives Plasma's removal untouched.
- **DMS's generated `niri/dms/colors.kdl` is deliberately not included
  (2026-09-08).** DMS writes `$XDG_CONFIG_HOME/niri/dms/colors.kdl` on every
  matugen run, carrying `focus-ring`, `border`, `shadow`, `tab-indicator` and
  `insert-hint` colours, and its header invites you to `include` it. Nothing in
  this host's `config.kdl` does, so the focus ring stays niri's default blue
  rather than tracking the wallpaper. That is a decision, not an oversight —
  don't "fix" it without reading this.
  *Why not:* niri treats a missing `include` as a hard parse error, not a
  skipped line (`failed to read included config … error parsing KDL`,
  confirmed with `niri validate`). Two consequences. First, niri-flake runs
  `niri validate -c` on the generated config inside a Nix sandbox
  (`validated-config-for` in its flake, wired into
  `xdg.configFile.niri-config.source`), where no `$HOME` exists and the include
  can never resolve — so the build would fail on every rebuild. Working around
  that means overriding `xdg.configFile."niri/config.kdl"` with `mkForce` to
  sidestep validation entirely. Second, at runtime any moment the file is
  absent — fresh install before DMS's first matugen run, or
  `matugenTemplateNiri` turned off — invalidates the whole config and takes
  every keybind with it, needing a `home.activation` stub to paper over.
  *The trade rejected:* build-time validation is what turns a bad `binds` entry
  into a failed build instead of a broken session. Trading that for wallpaper-
  tracking ring colours is a bad exchange on a host whose entire niri config is
  declarative. If the colours are ever wanted, hardcoding the accent as
  `focus-ring.active.color` in `niri-settings.nix` gets most of the look at
  none of the cost — it just won't follow a retheme.
- **Monitors are referred to through `let` bindings, not repeated identity
  strings (2026-09-09).** `niri-settings.nix` now opens with `monLeft` /
  `monCentre` / `monRight`, and the `outputs` attrset is keyed `mon-left` /
  `mon-centre` / `mon-right` with the identity string moved to niri-flake's
  `name` attribute.
  *Why:* niri has no output-alias concept — `outputs`, `open-on-output` and
  window rules each take a raw connector name or `make model serial` string,
  so a three-monitor host repeats each panel's identity once per reference.
  Nothing validates those strings at build time, and both failure modes are
  silent: a typo in an `outputs` entry leaves that panel on its preferred
  mode, and one in `open-on-output` drops the window on the focused output
  instead. One binding per panel makes that a single point of edit when a
  monitor is replaced, and the readable `outputs` keys say which panel is
  which without decoding a serial. niri-flake's key/name split (`outputs.<key>.name`,
  defaulting to the key) is what makes the rekeying behaviour-neutral — the
  key never reaches niri, it only sorts the emitted `output` nodes and breaks
  ties for `focus-at-startup`, which this host doesn't set.
  *Scope limit:* the bindings are file-local. If a monitor identity is ever
  needed outside `niri-settings.nix` (a DMS setting, Plasma's output config),
  promote them to a `homelab.*` option rather than copying the strings.
- **Thunderbird is routed to `Mail` unconditionally, TickTick only at startup
  (2026-09-09).** The named workspace `Mail` exists to hold Thunderbird, so
  its window rule carries no `at-startup` matcher — a mid-session launch
  belongs there too. TickTick's does: "the right monitor's first workspace"
  is a login-time arrangement, and a rule without `at-startup` would fling
  every later launch onto another monitor.
  *The fragile half:* TickTick is placed with `open-on-output` alone, which
  targets whatever workspace is *active* on that monitor. That is the first
  one only because nothing else is homed there at login. Home any named
  workspace to the right monitor and TickTick starts landing on it instead
  — at which point give TickTick its own named workspace and switch the rule
  to `open-on-workspace`. Chosen over declaring that workspace now because
  it keeps the bar to one name; MANUAL-STEPS.md §25 carries the check.
  *Focus:* both login instances set `open-focused = false`. niri won't focus
  a window opening on a non-focused output anyway, but which output is
  focused at startup isn't pinned on this host (no `focus-at-startup`), so
  without it the choice of which app steals the cursor at login is luck.
- **ferdium 7.2.3 comes from its own pinned nixpkgs, not the shared one
  (2026-09-18).** `nixpkgs-ferdium` in `flake.nix` pins the exact commit that
  bumped ferdium 7.2.2 -> 7.2.3, consumed as `ferdiumNewer` via
  `home-manager.extraSpecialArgs` — the same shape as `nixpkgs-orca-slicer`
  and `nixpkgs-bambu-studio`.
  *Why a pin was forced, not merely preferred:* unlike those two, where a
  shared-nixpkgs bump was simply disproportionate, here it is impossible.
  26.05 removed the EOL 7.1 kernel *before* the ferdium bump landed on the
  branch, and this host pins 7.1 (see the kernel entry above), so no single
  revision of the shared nixpkgs carries both. Verified rather than assumed:
  at the ferdium-7.2.3 commit `linuxPackages_7_1` already evaluates to
  "linux 7.1 was removed because it has reached its end of life upstream".
  *The 7.2 blocker is still live, re-checked at this nixpkgs:* building
  `linuxPackages_7_2.nvidia_x11_production.open` still fails on the same
  implicit-`strncpy` error in `nvidia/os-interface.c`, with the driver at the
  same 595.71.05 and no new patches upstream — i.e. nothing has changed since
  the kernel pin was taken, and the `drm_atomic_state` break behind it is
  untouched.
  *Exit:* when NVIDIA/nixpkgs ship a real 7.2 fix, the kernel unpins, the
  shared nixpkgs bumps normally, and this input and its `ferdiumNewer`
  plumbing all come back out in one commit.
  *Alt rejected:* repinning the host to `linuxPackages` (6.18.52 LTS), where
  the NVIDIA open module is already prebuilt in cache.nixos.org, which would
  have let the shared nixpkgs move. Rejected as a kernel downgrade on the
  daily driver in service of one chat app.
  Validated by eval only (`nix flake check`, ferdium resolves to 7.2.3, kernel
  still 7.1.9); not yet confirmed by a real `nixos-rebuild switch`.
  **Superseded 2026-10-11:** the kernel is now LTS and ferdium comes from
  `nixpkgs-apps` — both entries below.

- **Kernel → the release LTS (`linuxPackages`, 6.18), was pinned
  `linuxPackages_7_1`, 2026-10-11.** nixpkgs deletes non-LTS kernels at
  upstream EOL *even on a stable release*: `linux_7_1` became a throw on
  2026-09-02. The pin therefore held the **shared** nixpkgs at 2026-08-20 —
  the last revision that still had 7.1 — freezing every host in the fleet
  for this one, while pegasus itself ran a kernel getting no more fixes
  (7.1.9). LTS is the only kernel nixpkgs keeps for a whole release, so it is
  the only choice that cannot recreate this freeze. Stock kernel either way;
  the brief's "no CachyOS/Chaotic" still holds.
  *Reverses the ferdium entry's "Alt rejected" above.* That weighed a kernel
  downgrade against one chat app; the real cost was the whole fleet's
  nixpkgs plus an EOL kernel on the daily driver.
  *Checked for an NVIDIA or scheduler reason against LTS — found none:*
  - The 7.1 pin's only reason was that NVIDIA 595.71.05 does not build against
    **7.2** (the strncpy and `drm_atomic_state` breaks above). Nothing in the
    repo, its history or the run book ties NVIDIA to 7.x over 6.18; the open
    module evaluates against 6.18.45 and is prebuilt in cache.nixos.org (per
    the ferdium entry). §21's lockups are userspace (Discord,
    xwayland-satellite, gamescope), not kernel.
  - The scheduler in force is **EEVDF** — scx has been off since 2026-08-01
    (game-launch crashes) — and EEVDF is the in-tree default since 6.6.
    "Latest" in the brief was only ever for sched-ext's ≥ 6.12 floor; nixpkgs
    enables `SCHED_CLASS_EXT` from 6.12, and pegasus with `scx_lavd` forced on
    evaluates cleanly against 6.18.45. Whether the crash was `scx_lavd`, scx
    in general, or kernel-specific remains untested on either kernel.
  - No out-of-tree modules besides NVIDIA (`extraModulePackages = [ ]`, no
    ZFS); all hardware (B550, RTL8125, MT7921K, Ada) predates 6.18.
  *Not done here:* bumping the shared nixpkgs. This change makes it possible
  without moving it — that is its own `[all]` PR.
  Validated by eval: pegasus toplevel instantiates (6.18.45, NVIDIA
  595.71.05 open, scx off); every other host's system is identical to main's
  once motd's revision stamp is held constant. Real switch: MANUAL-STEPS §27.

- **Desktop apps from `nixpkgs-apps` (nixos-unstable), 2026-10-11** —
  replacing the per-app `nixpkgs-orca-slicer`, `nixpkgs-bambu-studio` and
  `nixpkgs-ferdium` pins with one input, instantiated once in `flake.nix` as
  `pkgsApps` (with its own `allowUnfree` — a separate instance does not
  inherit `modules/nixos/common.nix`'s) and passed to `home.nix`.
  *Policy:* a desktop app that has to move faster than the 26.05 release
  comes from `pkgsApps.<name>`. Kernel, services and everything else stay on
  `nixpkgs`. Never import NixOS *modules* from it — two nixpkgs' module sets
  collide on option definitions; for a newer service binary use
  `services.<x>.package` instead. This is the common community layering
  (stable system, second nixpkgs for apps) rather than a pin per app.
  **Widened 2026-10-23:** terminal apps too, on every host. The policy now
  lives in `docs/NIXPKGS-APPS.md`; see also the herdr entry below.
  *What moved:* ferdium 7.2.3 (unchanged); bambu-studio 02.05.00.67 →
  02.08.00.50, `withNvidiaGLWorkaround` kept (verified: the installed
  derivation is the override's, not plain); orca-slicer 2.3.2 → 2.4.2 —
  2.4.x was deferred above for lack of a vetted nixpkgs patch set, which
  unstable now carries. ticktick keeps its `overrideAttrs` (now on
  `pkgsApps`): unstable is still at 8.0.11, behind the override's 8.0.20.
  *Trade-off accepted:* apps on this input can no longer be bumped one at a
  time — `nix flake update nixpkgs-apps` moves them together. A single app
  that must hold back gets its own pin again, as the exception.
  *Risk to watch:* apps now link a newer graphics stack than the NVIDIA
  userspace from the system nixpkgs. Newer app over older driver is the
  direction that usually works (the driver's libraries load fine under a
  newer glibc), but it is the first suspect if one of these apps stops
  rendering. The remaining Electron apps (discord, slack, signal-desktop,
  obsidian, …) stay on the shared nixpkgs; moving one is a one-word change.
  **Superseded 2026-10-16:** discord, slack and signal-desktop moved to
  `nixpkgs-apps` with the browsers and zoom-us — see "Exposed apps on the
  fast lane" below.
  Validated by eval; real switch: MANUAL-STEPS §27.
  *Found on the hardware, 2026-10-11 (6.18.45):*
  - **OrcaSlicer 2.4.2's WebKit pages render black on NVIDIA** (Home page,
    Setup Wizard). 2.4 moved to wxWidgets 3.3 and a newer WebKitGTK; nixpkgs
    sets `WEBKIT_DISABLE_DMABUF_RENDERER=1` for Orca only inside
    `withNvidiaGLWorkaround`, which stays off here (its Zink route is the
    regression above). Setting just that variable fixed it — Wizard and 3D
    viewport both confirmed. Applied as a `symlinkJoin` + `wrapProgram` wrapper
    in `home.nix` rather than `overrideAttrs`, so the cached build is reused
    instead of compiling Orca locally. (The same wrapper now also carries
    #166's CA; see "Bambuddy's CA via a bwrap bind-mount" below.)
  - **OrcaSlicer 2.4.2 aborts at startup once Bambu's stock network plugin is
    installed** (`free(): invalid size`, on Wayland and X11). First diagnosed
    as 2.3's data dir — wrong: a fresh data dir launched once, Orca downloaded
    `libbambu_networking_02.03.00.62.so` (plus the Agora RTC libraries) into
    `plugins/`, and every later launch aborted; removing `plugins/` alone
    brought it back. Not a version mismatch — 02.03.00.62 is the version 2.4.2
    asks for — and not NVIDIA: the same build, without the plugin, launches
    repeatedly on Mesa/Xvfb. Orca 2.4.2's own plugin table already warns that a
    stock version "may crash on startup due to Bambu Lab's signature
    verification". Interim: keep `plugins/` out (MANUAL-STEPS §27 step 7).
    Follow-up: replace it with open-bamboo-networking, an open-source drop-in
    that is LAN-first and speaks the protocol Bambuddy's virtual printers
    emulate. Done in the entry below. (The 2.3 data dir was reset along the way; that turned out to be
    unnecessary but harmless — kept as `OrcaSlicer.2.3-bak`.)
  - The old Orca 2.3.2 segfaulted on opening a file on this boot. Moot now; it
    was never confirmed on the hardware (see the 2.3.2 entry above).
  - Bambu Studio's toolbar/tooltip strobing is **not** from this entry: 02.05
    strobes too on the same boot, under `GDK_BACKEND=x11`, and on the 7.1.9
    generation. Deferred to #177.

- **OrcaSlicer's network plugin → open-bamboo-networking 2.2.0, built from
  source, 2026-10-12.** Replaces Bambu's stock plugin, which aborts Orca 2.4.2
  at startup (entry above). OBN exports the same `dlsym` ABI. Orca loads it as
  `plugins/libbambu_networking_02.03.00.99.so` (`.99` is upstream's
  convention for "newer than any stock build" in the 02.03.00 series Orca has
  asked for since 2.3.2), with OBN's own `libBambuSource.so`/`liblive555.so`
  beside it. `pkgs/open-bamboo-networking.nix` builds it against `pkgsApps`,
  the nixpkgs Orca comes from, and `home.nix` links the three libraries into
  `~/.config/OrcaSlicer/plugins/` and sets four `OrcaSlicer.conf` keys
  (`installed_networking`, `network_plugin_version`,
  `network_plugin_remind_later`, `update_network_plugin`) the way upstream's
  own installer does. Orca owns the rest of that file, so it is patched, not
  managed.
  *Alt rejected:* upstream's prebuilt release tarball plus
  `autoPatchelfHook`. Less to maintain, but binaries built on another distro
  against other OpenSSL/libstdc++ builds, loaded into a nixpkgs process. The
  source build is small (one CMake project; mosquitto and cJSON, which it
  vendors via FetchContent, are fetched by Nix and handed over).
  *Alt rejected:* OBN for Bambu Studio too. Studio's stock plugin works on
  this host, and OBN's Studio build tracks Studio's own version, so it would
  need rebuilding on every Studio bump. Revisit if Studio's plugin breaks.
  Cloud printing is not used, so OBN's own defaults stand: `block_cloud = 1`
  keeps printing and telemetry on the LAN (only sign-in and preset sync may
  reach Bambu), and `obn.conf` is left to the plugin, which writes it on first
  launch.
  Note that OBN verifies printer TLS against the slicer's own
  `cert/printer.cer`, so the Bambuddy CA (#166) still has to land there.
  Validated here: the package builds, and upstream's `probe_plugin` loads it
  (version `02.03.00.99`, all 108 + 21 ABI symbols present). Not yet run
  inside Orca: MANUAL-STEPS §29.
- **nix-daemon builds run at batch priority, bounded in memory; oomd watches
  user slices only (2026-10-11).** Local builds (Bambu Studio, OrcaSlicer)
  took over the desktop during `nixos-rebuild switch`. The config is in
  `modules/nixos/performance.nix`.
  *Why on the daemon:* `nixos-rebuild` only asks nix-daemon to build; every
  compiler runs inside `nix-daemon.service`'s cgroup. `nice`/`systemd-run`
  around `nixos-rebuild` changes nothing.
  *CPU — `batch`, after `idle` turned out not to reach the desktop:*
  `nix.daemonCPUSchedPolicy = "batch"`: a waking build task never preempts
  the running task, but builds still get CPU under contention. The first draft used `idle` plus
  `CPUWeight = "idle"` (cgroup `cpu.idle`), and review showed it does not do
  what it was meant to. The cpu controller is already on (systemd's
  `user@.service` delegates `cpu`), so at the root the scheduler compares
  `system.slice` against `user.slice`, each at weight 100. A per-task
  SCHED_IDLE, or `cpu.idle` set on a unit *inside* `system.slice`, only ranks
  builds against other system services, and the build keeps roughly half of
  every contested CPU either way. So `idle` would not have stopped builds
  for the desktop. Its one real effect was builds losing to Ollama and
  docker. `batch` gets about the same share against the desktop without
  starving builds behind other services, and is the honest description.
  *Alt kept in reserve:* if builds must truly yield to the desktop, move
  nix-daemon to its own root-level slice with `CPUWeight = "idle"`
  (`systemd.slices.nixbuild` + `Slice = "nixbuild.slice"`; no dash in the
  name, or it nests). That puts `cpu.idle` level with `user.slice`, at the
  cost of builds all but stopping while a game runs.
  *I/O:* `daemonIOSchedClass = "idle"` is kept but is probably a no-op. The
  NVMe uses the `none` scheduler, which ignores ioprio, and dm-crypt's
  workqueues drop the submitter's priority anyway. It matters only if BFQ is
  ever enabled.
  ananicy-cpp was checked for a fight: its rule set (nefelim4ag/ananicy at
  the pinned rev) types `gcc`/`g++`/`make`/`ninja`/`cargo`/`rustc` as
  `compiler` = nice 1, with no `sched`, `ioclass` or `cgroup` key, and has
  no rule for `cc1plus` or `nix-daemon`. Nothing is moved out of the
  daemon's cgroup or re-policied.
  *26.11:* nixpkgs removed the `ananicy` package that supplied those rules,
  so `performance.nix` now builds the same rev's `ananicy.d` itself
  (byte-identical to what 26.05 installed). CachyOS's rule set, the packaged
  alternative, was rejected: it types `nix` and `nix-daemon` as `BG_CPUIO`
  (nice 16, `ioclass` idle, `sched` idle), the idle-class build policy
  rejected above. `system76-scheduler`, which 26.11's COSMIC module enables
  by default, is off for the same reason (`desktop-cosmic.nix`): its stock
  rules put compilers in an idle-class `batch` profile and renice the rest of
  `system.slice`, and it would fight ananicy over the same processes.
  *Memory:* `max-jobs × cores` is the real cap — each C++ compiler process
  is ~1–2 GB. Was `auto × 0` = 16 jobs × 16 threads, up to 256 compilers.
  Now `max-jobs = 4`, `cores = 8`: at most 32 compiler processes (2× the
  thread count, so the CPU stays full), and a single big build still gets 8
  threads. `MemoryHigh = 40G` backs that up by throttling and reclaiming,
  never killing. `MemoryMax` was rejected because a kill fails the switch
  partway. It is a soft bound, not a hard one. Pages reclaimed into zram
  leave the build's `memory.current`, but zram's compressed store is not
  charged to the cgroup, so a build past 40G still grows in system RAM via
  zram. If a hard bound is ever needed, `MemorySwapMax=` on the daemon is
  the lever.
  *oomd:* it was enabled with every slice option false, so it watched
  nothing despite the comment claiming otherwise. Now `enableUserSlices`
  only: kill once memory pressure stays at 80% for 30 s, systemd's default.
  It kills the descendant cgroup with the most reclaim activity. That is
  usually an app scope, but `session.slice` (the compositor) is in scope
  too, so in the worst case oomd ends the session rather than one app.
  Under global pressure from a build, oomd's only targets are desktop apps,
  never the build. That is the accepted cost of the next point.
  `system.slice` was rejected on purpose. The throttling that `MemoryHigh`
  applies shows up as memory pressure, so oomd there would kill exactly the
  heavy build `MemoryHigh` is meant to slow down. The root slice was
  rejected for the same reason. *Alt kept in reserve:* oomd on
  `system.slice` with `ManagedOOMPreference = "omit"` on nix-daemon, if a
  system service (Ollama, docker) ever runs away.
  Validated by eval and an independent review; MANUAL-STEPS.md §30 carries
  the on-hardware checks.

- **HushMic as the noise-suppressed mic, 2026-10-14** —
  `modules/nixos/hushmic.nix`. HushMic adds a PipeWire virtual source,
  "HushMic", that runs the DPDFNet model over the real mic (80 ms added
  latency, CPU only). Apps that should get the clean voice pick it as their
  input. The system default input stays the raw mic unless the tray's "Set
  as default microphone" is turned on.
  *Packaging:* not in nixpkgs. The `hushmic-nix` input is the upstream
  author's own flake. It builds from source, which NixOS needs because the
  prebuilt binaries won't run there. Its nixpkgs follows `nixpkgs-apps`,
  since it is a desktop app and its own CI builds against unstable. (This
  makes it the lane's one exception: a system package and user service, not
  Home Manager. See `docs/NIXPKGS-APPS.md`, Wiring.) The flake has a bot
  that bumps it daily; `flake.lock` pins the commit, so a bump only lands
  through `nix flake update hushmic-nix`. Upstream's `package.nix` still
  takes the `xorg` set, which unstable now deprecates. The module overrides
  that argument with the renamed attributes (`libx11`, …) to silence the eval
  warnings. The output path is unchanged. Drop the override once upstream
  moves to the new names.
  *Started as a NixOS user unit with `--tray`,* the same shape as `dcal`
  (`dankcalendar.nix`). Upstream's shipped unit runs `--headless` on
  `default.target`. Upstream offers the tray only through the
  `~/.config/autostart` entry its "Start on login" writes. A declared unit
  replaces that entry here, and the tray is HushMic's whole UI: mic choice,
  suppress/bypass/mute, model, strength and the A/B test. A tray process
  needs the display, so the unit binds to `graphical-session.target` and the
  virtual mic stops at logout. That is fine on a desktop. The rest is
  upstream's: `KillMode=mixed`, so the `pipewire -c` child can restore the
  previous default mic; `Restart=on-failure`, because "already running"
  exits 0; and `session.slice`, where session-critical services sit beside
  the compositor rather than among the apps in `app.slice`.
  *Left mutable:* `~/.config/hushmic/config.toml`. The tray writes it on
  every change, so it is runtime state and Home Manager does not own it.
  *Alt rejected:* EasyEffects with HushMic's LADSPA plugin. That is a full
  effects suite to run just to get one filter.
  Validated by eval and a local build of the package. On pegasus, keyboard
  noise is gone on a Discord call (MANUAL-STEPS.md §#186).

- **Exposed apps on the fast lane, 2026-10-16** — browsers and web-facing
  Electron apps carry the most attack surface on this host, so they join
  `pkgsApps`: vivaldi, google-chrome, discord, slack, signal-desktop and
  zoom-us. None needs a real compile: the five unfree ones repackage
  upstream binaries locally (unpack and patchelf), and signal-desktop builds
  from source but comes from Hydra's cache. Firefox stays on `pkgs`, because
  stable backports its security releases.
  *Speed comes from cadence, not channel.* An app is only as fresh as
  `flake.lock`, which was bumped by hand. `.github/workflows/update-apps.yml`
  now bumps `nixpkgs-apps`, `zen-browser`, `opera-flake` and
  `claude-desktop-debian` twice a week and opens a PR. Merging and switching
  stay manual. `nixpkgs`, the kernel and service inputs stay out of it.
  *Cost of each bump:* `nixpkgs-apps` also carries things pegasus builds
  itself. OrcaSlicer no longer does: the Bambuddy CA (#166) is a bwrap
  wrapper over the cached build (entry below). Bambu Studio is
  unfree and overridden, so it compiles locally. open-bamboo-networking
  and HushMic build against the same input. Budget that time at switch. A newer
  Signal, Slack or Discord can also upgrade its profile on first run, so
  rolling back past a bump may leave the app unable to open it.
  Since herdr (entry below), each bump also changes every host's Home
  Manager profile, so the bump PR is scoped `[all]`.
  *Why not nixpkgs master:* it has no Hydra cache and no channel testing. It
  would be days faster at best, at the cost of local builds and untested
  revisions. For Electron apps the vendor picks the bundled Chromium anyway,
  so a faster channel only delivers the vendor's build sooner.
  *ticktick* keeps its hand override: its fixed `src` hash can't follow an
  automated bump. It is a first-party to-do client, so low exposure. Drop the
  override once unstable passes it.
  *Claude Desktop:* `claude-desktop-debian` tracks its default branch, so the
  scheduled bump keeps it current. Replace it when a vendor-backed source for
  the official Linux build appears (a verified Flathub listing, an official
  repo or flake).
  *Rules for later (nothing enabled now):*
  - **Flatpak** only for a verified, vendor-published Flathub app that keeps
    outpacing unstable, or that refuses to run once outdated. Never a
    browser: Chromium's own sandbox degrades to zypak under Flatpak. Declare
    it with `nix-flatpak`, never by hand. Flatpak's real advantage is the
    sandbox, but apps often punch holes in it, it lives outside `flake.lock`,
    and NVIDIA needs a GL extension that matches the driver exactly.
  - **Snaps** are out: NixOS has no supported snapd module.
  - **AppImage for trials.** To try an app before packaging it, run the
    vendor's AppImage through `programs.appimage` (`enable` + `binfmt`,
    added when the first trial happens). Trial only: no updates, no sandbox,
    usually unsigned. An app that stays gets a Nix package, or
    `appimageTools` wrapping the same file.
- **DankMaterialShell → Dux Shell 2.0, 2026-10-21 (same project, renamed).**
  Upstream rebranded to Dux Labs and moved to `duxlabs-dev/dux-shell`; the
  flake input follows it. Nothing Nix-facing was renamed: the flake still
  exports `nixosModules.dank-material-shell`, the option is still
  `programs.dank-material-shell`, and the binary is still `dms`.
  *Config dir:* `~/.config/DankMaterialShell` becomes `~/.config/dms` (and
  likewise under state, cache and data). Dux does the move itself on first
  launch (`core/internal/utils/dirs.go`, `MigrateLegacyDirs`): a rename plus
  a symlink at the old path. If *both* dirs already exist, it merges what
  doesn't collide into `dms/`. On a file that differs, the `dms/` copy wins,
  the legacy copy is left behind, and the old path never becomes a symlink
  (only a journal warning says so). So `seedDmsSettings` and `dms-settings.sh` pick `dms/` unless only
  the legacy dir exists yet. Seeding `dms/` on the first switch, before Dux
  has run, would create exactly that conflicting pair.
  *Why not nixpkgs' `dms-shell`:* still 1.6.3 on nixpkgs master, and its
  module is a different one (`programs.dms-shell`, whose own option set is
  changing in 26.11 — see issue #213).
  *Aqueous:* Dux 2.0 supports the Aqueous compositor in full. Trialling it
  on this host waits for 26.11 (it needs wayland-protocols ≥ 1.49), tracked
  in issue #213.
- **Dux Files as the default file manager, 2026-10-22.** The Dux suite's
  own file manager (`duxlabs-dev/dux-files`, `dfiles`), from its flake's
  `nixosModules.dux-files` — the same pattern as Dux Shell. It builds with
  `go_1_27`, which 26.05 already has. It handles `inode/directory` and
  "show in folder" (`org.freedesktop.FileManager1`), and runs as a
  session-long user service (`dfiles.service`) so windows open instantly.
  Nemo, Nautilus and Thunar stay installed.
  *FileManager1 is pinned per user, not left to the bus.* Nautilus and Dux
  Files both ship an activation file for that name. dbus-broker keeps the
  first one it reads, and the per-user profile (which holds Nautilus) is
  read before the system service dirs. `$XDG_DATA_HOME/dbus-1/services` is
  read before both (`standard_session_servicedirs`, which NixOS's
  session.conf keeps), so home.nix places Dux Files' file there. A running
  Nautilus that already owns the name still beats activation (dfiles queues
  behind it); the session-start `dfiles.service` normally gets there first.
  *Archives stay with Ark.* The Dux Files desktop entry also claims zip/tar/
  7z/rar and friends, sorts ahead of Ark in `mimeinfo.cache`, and extracts
  on open by default. home.nix pins those types to Ark.
  *PATH:* upstream's module sets `path = [ quickshell ]`, which writes a PATH
  that replaces the session's. The daemon launches every "open with" from
  bare desktop-entry Execs, so dux-files.nix forces `path = [ ]`, as Dux
  Shell's own module does for `dms.service`.
  *Every session, not just niri.* The mime default, the FileManager1
  override and `dfiles.service` (wanted by `graphical-session.target`) are
  per-user, so Plasma and COSMIC get Dux Files for folders too, ahead of
  Dolphin and cosmic-files. Accepted, since both sessions are slated for
  removal (entry above).
  *Open/save dialogs stay with Nautilus.* Dux Files' FileChooser portal is
  installed with the package but not preferred: niri's `portals.conf`
  picks gnome/gtk. Preferring it (`programs.dux-files.portal`) changes every
  app's dialog at once, so it waits until the file manager has proven out.

- **`pkgsApps` fleet-wide, for herdr, 2026-10-23** (policy now in
  `docs/NIXPKGS-APPS.md`). herdr (terminal agent multiplexer) is not in
  26.05 at all, only unstable (0.9.5), and belongs on every host — so
  `pkgsApps` is now handed to every host's Home Manager (`appsForHm` in
  `flake.nix`), not just pegasus's, and `modules/home/common.nix` installs
  `pkgsApps.herdr`. The policy above is unchanged apart from scope:
  apps only, never modules or services; a terminal app counts as an app.
  The one exception is HushMic (entry above), whose lane-built package is
  a system package run as a user service defined here.
  *Cost:* every host now evaluates a second nixpkgs, and herdr's closure pulls
  unstable's glibc and friends (~87 MiB on aarch64, more than the binary
  itself) — paid even on the Pis. Cached on cache.nixos.org for
  x86_64-linux, aarch64-linux and aarch64-darwin, so nothing builds locally.
  The scheduled bump PR (`update-apps.yml`) is now `[all]` and says to switch
  the whole fleet. Every `home.nix` importing `common.nix` needs `appsForHm`.
  Once a release ships herdr, move it to plain `pkgs.herdr`.

- **Dux checkpoints moved to the private `dux-state` repo, 2026-10-25** —
  supersedes where the checkpoints live in the `dms-settings.sh` entries
  above: `hosts/pegasus/dms-*.json` are gone from this public repo.
  `scripts/dms-settings.sh` now writes
  `~/dux-state/hosts/<host>/{settings,plugin-settings,session}.json`, a
  clone of private `zjones-xyz/dux-state` (`DMS_CHECKPOINT_REPO`
  overrides). `seedDmsSettings` reads from the same place.
  *Why:* these files are whatever Dux's GUI chooses to write, and they
  carry more than config. The near-miss that settled it was a
  `session.json` snapshot carrying `builtInPluginState`, the Notepad's
  full text, which was caught before commit. Location had already needed
  rounding. Reviewing every snapshot for leaks is a control that fails the
  one time it's skipped. A private repo means a miss stays under the
  owner's control.
  *No flake input.* Nothing in Nix reads the checkpoints. The script and
  the activation seed both read them at runtime from `$HOME`, so the
  private repo never enters evaluation, CI or other hosts.
  *Scrubbing kept as defence in depth:* snapshot rounds latitude/longitude
  and `weatherCoordinates` to one decimal (since #214; the earlier
  surface-only approach is gone). It now also drops `builtInPluginState`,
  and restore keeps the live copy of that key.
  *Amends "session.json checkpointed too, wholesale rather than filtered"*
  (2026-09-09): that entry rejected filtering because a faithful copy can't
  drift. Dropping `builtInPluginState` is a filter. The cost is that Dux
  merges that key into its built-in plugins' settings, so if a built-in
  plugin ever keeps settings there, a rebuilt host won't get them back.
  Today it holds only the Notepad's content.
  *Public history is not clean.* Older commits of the three files remain
  in this repo's history. Three from 2026-09-08 (`843d171`, `adf48eb`,
  `854c3af`) predate rounding and carry a full-precision
  latitude/longitude. Whether to rewrite history is an open call for the
  owner. The Notepad text was never committed.
  *Cost:* a rebuilt pegasus needs `~/dux-state` cloned before Dux first
  starts, then the seed re-run, since Home Manager activates at boot before
  any login (MANUAL-STEPS.md §#226). Without it, Dux starts on its
  defaults, and nothing fails.

- **Monitor speakers as one L/R sink, 2026-10-25** —
  `hosts/pegasus/monitor-speakers.nix`. The left and right Dells
  (S2722QC, S2721QS) both have speakers. "Monitor Speakers (L/R)" is a
  PipeWire combine-stream sink that sends the left channel to both left-Dell
  speakers and the right channel to both right-Dell speakers.
  *Every monitor as its own sink.* The 4070's HDA controller offers each
  HDMI/DP output as a separate, mutually exclusive profile, so only one
  monitor could play at a time. A custom ACP profile set
  (`/etc/alsa-card-profile/…/pegasus-hdmi-all.conf`) `.include`s the stock
  `default.conf` and adds `output:hdmi-all`, which opens all four HDMI PCMs at
  priority 10000. WirePlumber's find-best-profile then picks it on its own,
  but only while no profile is stored for the card. A profile picked by hand
  (Plasma's sound settings, pavucontrol) is saved in
  `~/.local/state/wireplumber/default-profile`. WirePlumber's
  find-stored-profile restores it before priority is ever considered, and
  the combine sinks go silent. Recovery: MANUAL-STEPS §#225 step 3.
  *One clock.* The four outputs share one controller clock, so the
  channels can't drift apart.
  *Matched by monitor name, not node.name.* The driver hands out PCM slots
  to monitors dynamically. Right now the HDMI-attached QC is on `hdmi:0` and
  the QS is on `hdmi:1`, which isn't connector order. Slots can move after
  replugs or reboots, so the combine rules match `node.nick`, which comes
  from the monitor's ELD when the sink is created.
  *Degrading.* ACP marks a multi-port profile unavailable only when *all*
  its ports are, so one Dell going dark leaves the profile and both sinks in
  place. The other Dell keeps playing, and the dark one resumes when it
  returns. If every monitor drops, WirePlumber falls back to another profile
  and the combine streams go with the sinks. They come back when the
  monitors do. The combine sink itself always exists, so a default set to it
  never jumps elsewhere. niri's power-off-monitors (DPMS) doesn't drop ELD
  on any of the three panels; tested live 2026-10-25.
  *Hotplug churn:* every monitor power cycle now adds and removes more
  audio nodes. The Quickshell crash recorded under "Dual-head bring-up,
  2026-08-18" was triggered by exactly this kind of churn, so if Dux drops
  out while a monitor is cycling, that is the likely cause. Recovery is the
  same: `systemctl --user restart dms.service`.
  *Keyed to the PCI address:* both the profile rule
  (`alsa_card.pci-0000_2b_00.1`) and Dux's hidden list (`alsa_output.pci-
  0000_2b_00.1.*`) name the 4070's audio function by PCI address. If the
  card moves slots or the BIOS renumbers the bus, both stop matching with
  no error: there's one HDMI sink again, and all four outputs show up in
  Dux. Update both to the new address.
  *Known gap:* `node.nick` is fixed when the sink is created. A Dell that was
  off or disconnected when PipeWire started, or that came back on a
  different slot, isn't matched until the sinks are recreated
  (`systemctl --user restart wireplumber`). A WirePlumber hook re-matching on
  route changes would close it if this happens in practice.
  *Alt rejected:* `pro-audio`. It also exposes every PCM, but drops the ELD
  names and jack detection the matching depends on.
  *Centre on trial (2026-10-25).* The LG between them (32UN880-B, 2 × 5 W)
  leaves a hole in the middle, so two variants sit beside the plain L/R sink
  to compare by ear: **L/R + centre fill**, where the LG plays the ordinary
  stereo mix, and **3.0 L/C/R**, where the LG plays FC only. Both stay for
  now (owner's call, 2026-10-25). For stereo sources the 3.0 sink needs an FC to be
  synthesised. audioconvert's built-in defaults are `upmix = none` and
  `fc-cutoff = 0`; client.conf's `#channelmix.upmix = true` is a
  commented-out example, not a live setting. So the module sets upmix
  (`psd`, FC lowpassed at 12 kHz) in `stream.properties` for native and
  Pulse clients. Upmixing happens in each app's stream, which is why the
  setting can't be scoped to one sink. It only acts when a sink has channels
  the source lacks: here that's the 3.0 sink, or an HDMI surround profile if
  one is ever picked. Drop it if the 3.0 variant is ever removed.
  *Raw HDMI sinks hidden in Dux.* The four per-monitor sinks must exist for
  the combine streams, so they are hidden with Dux's own
  `hiddenOutputDeviceNames`, not removed in PipeWire. Set this through Dux
  Settings → Audio. Editing `session.json` by hand doesn't work: this build
  doesn't reload the file on change, and its next save puts the old list
  back. Fresh seeds get the list from the Dux checkpoints, which now live
  in the private `dux-state` repo (#226).
  Hiding is by `node.name`, so it covers all four slots. Their volumes stay
  reachable through Dux Settings → Audio → Hidden, or through `wpctl`.
- **Lane exceptions from #242, 2026-11-08** — two departures from
  `docs/NIXPKGS-APPS.md`'s "one input, not a pin per app", both taken to
  get pegasus switching after the #233 bump. Removal is tracked in #252,
  because neither goes away on its own.
  *codex override.* nixos-unstable `f4a03c0` added a `cargoUseSystemLibs`
  hook to `cargo-setup-hook.sh`. It exports `AWS_LC_SYS_USE_SYSTEM`,
  `RUSTONIG_SYSTEM_LIBONIG`, `LIBSQLITE3_SYS_USE_PKG_CONFIG` and
  `ZSTD_SYS_USE_PKG_CONFIG`, but codex 0.167.0's package didn't provide those
  libraries, so `aws-lc-sys`'s build script panicked. NixOS/nixpkgs#584667
  adds them to `buildInputs`; `home.nix` does the same with `overrideAttrs`
  until the lane carries it. Side effect: codex is never cached while the
  override stands, so every bump compiles it locally (a large Rust build).
  Dropped in #256 (2026-11-12): the lane's codex 0.167.1 carries the fix and
  is cached again.
  *hermes-agent pin.* Hermes's `nix/pm-packages.nix` patches patchelf with
  NixOS/patchelf@59acc3d, written for 0.19.2. Between `1d06008` and `f4a03c0`
  unstable reverted patchelf to 0.15.2, where the patch fails, taking hermes's
  pinned node and ffmpeg down with it. Hermes's own `main` carries the same
  patch, so an older hermes rev doesn't help. Hermes therefore follows
  `nixpkgs-hermes`, pinned at `1d06008`, the last lane rev on 0.19.2. Cost:
  a second unstable nixpkgs in the closure, for hermes only, and the
  scheduled bump can't move it (the rev is in the URL).
  *Alt rejected:* pinning the whole lane back to `1d06008` and overriding
  opencode's `node_modules` hash there. That would have frozen every lane
  app to fix two, against the policy's "an app that has to hold back gets
  its own pin".
- **Background prebuild with hard limits, 2026-11-09 (#244)** — a second
  build path beside `nrs`: `modules/nixos/prebuild.nix` builds the bump PR
  and `main` hourly, so a broken lane bump shows before merging and the
  switch finds its packages built. Details in `docs/PREBUILD.md`.
  *Why the opposite choices to the nix-daemon entry above:* that entry keeps
  `nrs` builds soft-limited (`MemoryHigh` only, `batch`) because a kill fails
  a switch partway. Nobody waits on a prebuild and a kill costs one retry, so
  it runs with `NIX_REMOTE=local` (root builds in its own cgroup, not the
  daemon's), hard caps (`MemoryMax = 16G`, `MemorySwapMax = 2G`), and that
  entry's reserve CPU option, a root-level `prebuild.slice` with
  `CPUWeight = idle`. oomd stays off it for the same reason it stays off the
  daemon: `MemoryHigh`'s throttling reads as pressure. (`MemoryHigh` was
  dropped three days later; see the next entry.)
  *What a kill costs:* `OOMPolicy = continue` keeps the script alive to
  report it, and the commit is retried at 1 job × 2 cores before **out of
  memory** is reported. A package that never fits is left to `nrs`.
  *Switches:* `restartIfChanged = false`, as nixpkgs does for nix-gc. A
  switch neither restarts a running prebuild nor waits for it to finish.
- **Prebuild: no `MemoryHigh`; a memory stall counts as an OOM, 2026-11-12
  (#260)** — the #244 prebuild had `MemoryHigh = 12G` under
  `MemoryMax = 16G`, and its 1 × 2 retry fired only on an OOM kill.
  *What happened:* a codex build (an uncached `overrideAttrs`, removed in
  #252) ran `cargo -j 4`, four rustc processes of 1.3–4.6 GB each. The
  cgroup sat at 12.0G of 12G for about 8 hours: `memory.events` showed
  ~128M `high` events and 0 `max`/`oom`, `memory.pressure` "full" held
  ~9.5%, and it swapped to zram. It never reached `MemoryMax`, so it never
  retried or notified. `MemoryHigh` throttles, it never kills, so a build
  big enough to need the retry parks at the throttle instead.
  *Fix, two parts:* `MemoryHigh` is gone, so a build that outgrows the cap
  reaches `MemoryMax` and the kernel kills it. That alone doesn't cover
  thrashing *at* `MemoryMax`: with `MemorySwapMax` full, reclaim can keep
  evicting and refaulting file pages, which counts as progress, so the
  OOM killer may never fire. So the script also watches the cgroup's PSI:
  "full" memory stall at 5% or more of a 30-minute window gets `nix` a
  SIGTERM and is judged like an OOM kill (retry at 1 × 2, then **out of
  memory**). 5% is about half what the stalled codex build showed; a
  healthy build is near 0.
  *Why PSI, not the alternatives:* `memory.events` `high` only counts while
  `MemoryHigh` exists. A wall-clock budget can't tell a stall from a build
  that is only CPU-starved, which `CPUWeight = idle` makes normal while
  a game runs; PSI memory stall ignores CPU waits. Capping cargo's `-j`
  separately isn't needed: `--cores` already sets it, and the 1 × 2 retry
  is that cap. Raising `MemoryHigh` to just under `MemoryMax` would leave
  the same parking zone, only smaller. oomd on the unit would kill the
  script too, so nothing would retry or notify.
  *Desktop:* 16G of a 64 GB host is still the hard bound, as before.
  `MemoryHigh` was never what protected the session; it only slowed the
  build.

- **Beszel agent: nixpkgs' native `services.beszel.agent`, not the fleet's
  compose module (2026-11-08).** *alt:* `services.beszelAgent` from
  `modules/nixos/beszel-agent.nix`, the shape galactica uses and the one
  memory-alpha's own agent runs. *Why:* two things pegasus wants that the
  compose shape can't give it without widening root-equivalent surface.
  *Docker stats.* The module on `main` mounts `/run/docker.sock:ro`, and
  `:ro` on a socket restricts nothing: the image has the whole Docker API,
  which is root on the host. #207 fixes that on galactica by pointing the
  agent at the read-only socket proxy Traefik already runs there. pegasus
  has no Traefik and no proxy, and its only long-lived container is the
  Scrutiny collector, so a proxy would exist to populate a containers tab
  nobody will open. The native module adds the agent to `docker` whenever
  Docker is enabled, which is the same access by another route, so
  `SupplementaryGroups` is forced empty: no Docker stats, no socket.
  *GPU.* The agent image is Alpine; `nvidia-smi` is glibc and won't run in
  it. Upstream's `beszel-agent-nvidia` image needs the NVIDIA container
  toolkit on the host, another root-side component. The native module
  already puts `hardware.nvidia.package`'s `bin` on the unit's PATH when
  `videoDrivers` has `nvidia`, so the 4070 reports for free, with one
  override: the module's `PrivateDevices=true` hides `/dev/nvidia*`
  (nixpkgs issue 507976), so the unit gets the real `/dev` plus a
  `DeviceAllow` for the two nodes `nvidia-smi` needs, which is upstream's
  own binary-agent recipe.
  *What was verified about the pin:* nixpkgs at `flake.lock`'s `nixos-26.05`
  rev (`da6dc0e7`) has `nixos/modules/services/monitoring/beszel-agent.nix`
  with `enable`, `package`, `openFirewall`, `smartmon`, `environment`
  (freeform, lands in the store), `environmentFile` and `extraPath`;
  `pkgs.beszel` is 0.18.7. The unstable lane (`nixpkgs-apps`) carries the
  identical module and beszel 0.21.1. HUB_URL goes in `environment`; KEY
  and TOKEN go through `sops.templates` as an `EnvironmentFile`, which
  systemd reads as root before dropping to the unit's `DynamicUser`, so the
  secrets stay root-only. Same two secret names as galactica, so the hub's
  "Add system" dialog feeds both hosts the same way.
  *Costs accepted:* the fleet now has two agent shapes. The agent follows
  the release branch and lags the hub (0.18.7 against the 0.21.0 the hub
  stack pins). The release notes from 0.18.8 to 0.21.1 flag no agent-side
  break; 0.19.0's one warning is that agents now verify the hub's HTTPS
  certificate, which the `.zjones.dev` LE cert satisfies. If the hub ever
  does refuse an older agent, `services.beszel.agent.package` from
  `nixpkgs-apps` is the escape hatch `docs/NIXPKGS-APPS.md` already names
  for a service binary.
  No containers tab for pegasus in the hub.
  *Firewall:* `openFirewall = true`, as on galactica. With HUB_URL and
  TOKEN the agent dials the hub over a WebSocket, and the hub's inbound
  pull on 45876 is the fallback. Keeping the port open keeps both paths
  working, and the hub's "Add system" entry for pegasus can use the LAN
  address like galactica's does.
  *Not affected by #207:* pegasus doesn't import `beszel-agent.nix`, so the
  image pin, `dockerHost` option and dropped socket mount change nothing
  here.
  *Re-verified on 26.11 (2027-01-01, after #280).* nixpkgs `02a9f7a5` ships
  beszel 0.21.2, level with the hub, so the version-skew caveat above is
  moot. Its module grew `GPU_COLLECTOR`, defaulting to `nvidia-smi` when
  `videoDrivers` has `nvidia`, and for that collector it opens
  `char-nvidia*` to the unit and turns `PrivateDevices` off itself, so the
  two GPU overrides are gone (nixpkgs issue 507976 is fixed there). It also
  puts the agent in `systemd-journal` for per-service logs, so the Docker
  override now pins the unit's groups to that one instead of emptying them.
- **`mimeapps.list` is forced, and drift is saved, 2026-11-04.** Apps that
  "set as default" or "always open with" swap Home Manager's link for a
  plain file. The next switch then backs it up under the host's single
  `backupFileExtension`, and fails once a backup by that name already
  exists. With `force`, the switch overwrites the file instead. That covers
  both copies Home Manager links, `~/.config` and the older
  `~/.local/share/applications`. Before that,
  an activation step saves the app's copy and a diff against the declared
  file to `~/.local/state/mimeapps-drift/` and sends a desktop notification.
  The notification is needed because `nrs` only prints the Home Manager
  unit's output when it fails. Wanted entries go into `xdg.mimeApps`; the
  first drift copy added the Ferdium handler and two "open with" entries,
  and the 2026-12-24 one added `.docx`.
  `force` is set on `home.file` with `mkForce`: `xdg.configFile` is
  assigned wholesale for OrcaSlicer, and xdg.nix passes its own
  `force = false` through.
  *Alt rejected:* `backupCommand` with a timestamp. It would also fix the
  failing switch, but it applies to every file Home Manager manages, and it
  only moves the drift aside without showing it.
- **Bambuddy's CA via a bwrap bind-mount, not an `overrideAttrs`,
  2026-12-02.** Orca's network plugin (OBN) trusts printers only via
  `printer.cer` in Orca's resources dir, and `SLIC3R_FHS` compiles that dir
  into the binary as `<orca>/share/OrcaSlicer`. No env var, `SSL_CERT_FILE` or
  system CA store reaches it, and a `symlinkJoin` copy is never read. So the
  old `withBambuddyCa` patched the file inside the package, which changed
  Orca's hash and recompiled it locally on every `nixpkgs-apps` bump.
  `home.nix` now wraps the cached `pkgsApps.orca-slicer`: `bin/orca-slicer`
  runs `bwrap --dev-bind / / --ro-bind <patched printer.cer> <orca>/…/printer.cer`.
  Only the cert and the wrapper build (seconds). Inside the namespace
  `printer.cer` has 6 certs, the last being Bambuddy's CA (checked by hand,
  MANUAL-STEPS §#166 step 3; the build only concatenates the files).
  *Build-time guard (added after #286):* the cert's build fails unless a file
  in Orca's `bin/` names `<orca>/share/OrcaSlicer`. A missing `printer.cer`
  already fails it (`cat`), and bwrap refuses to start if the mount target
  is gone. The one silent case is a future Orca that stops reading from the
  FHS path (e.g. built without `SLIC3R_FHS`). bwrap would then cover a file
  nothing reads, and the CA would be gone with no error until `code=-1`.
  Checked in a cloud session: it passes on 2.4.2. Against a stand-in package
  whose binary lacks the path, it fails with "binary no longer names …".
  *Cost:* Orca and everything it spawns (xdg-open, file dialogs, browsers it
  launches) run in a private mount namespace that is otherwise a full view of
  `/`. Unprivileged user namespaces must stay enabled on pegasus.
  *Runner-up:* patch OBN's `bambu_ca_bundle_path()` to honour an env var and
  set it in the wrapper. That is upstreamable and needs no namespace, but it
  carries a source patch on OBN. *Revisit if* upstream OBN or Orca gains a
  configurable CA path, or the namespace breaks something Orca spawns.
  GUI check: MANUAL-STEPS §#166 steps 3–5. serenity is unaffected
  (`modules/darwin/slicer-certs.nix` patches the cask in place).
- **OrcaSlicer 2.5.3 (#278); its network plugin linked under the series
  name, 2026-12-05.** On 2.4.2 the print dialog opened once and never again
  after being closed. This was wxWidgets #27215: a reused modal dialog stops
  appearing after its first use, and Orca reuses its print dialog. Forcing
  X11 and running without bwrap made no difference. nixpkgs' 2.5.3 patches
  its wxWidgets for this, and with #278 it reopens every time. nixos-26.11
  ships 2.4.2 unpatched, so Orca stays on the lane past the 26.11 move.
  2.5 stores the plugin as its `AA.BB.CC` series (`02.03.00`) and at startup
  renames a build-named file (`…_02.03.00.99.so`) to the series name. Left
  alone, that and the activation script would undo each other on every
  switch and launch. So `home.nix` links OBN's `02.03.00.99` build as
  `libbambu_networking_02.03.00.so` and sets `network_plugin_version` to
  `02.03.00`. The library still reports `02.03.00.99`, and Orca compares only
  the series. 2.5.3 still whitelists `02.03.00` (its `V0203` ABI). OBN stays
  at 2.2.0, which builds against #278's lane. Upstream has 2.4.1 for later.
  *Revisit:* 2.5 has a per-printer "HTTPS CA File" that writes its own
  `printer.cer` with extra CAs. It might replace the bwrap wrapper (entry
  above), but it's untested here.
- **Discord overrides from #290, 2026-12-04.** `home.nix` carried two
  overrides on the lane's `discord`. Only the `libnvcuvid` shim remains.
  *`build_info.json` backport — removed 2026-12-12 (#299),* once the lane
  carried NixOS/nixpkgs#596428. What it did: from 1.0.171 Discord loads its bundled
  modules only when `resources/build_info.json` sets `disableUpdater` and
  `localModulesRoot`, and the lane's package didn't write them yet. Without
  them Discord stops at launch with "Cannot find module
  'discord_desktop_core'". The override added them with `jq`.
  *`libnvcuvid` shim.* This replaces the §21 `/dev/null` mask and stays. Discord 1.0.171 asks niri for DMA-BUF frames only when it finds
  an H.264 encoder. The full mask also took NVENC, so every share failed at
  once. The shim refuses NVDEC decoder creation and passes everything else
  through to the real library. Inside Discord's sandbox, NVENC then works and
  decoding runs on the CPU (MANUAL-STEPS.md §21).
  *Runner-up:* Vesktop (§21 step 2). It's held back because the shim works
  with stock Discord, and Vesktop is a modified client.
  *Revisit if* a driver update fixes the NVDEC crash, or the driver starts
  creating decoders through an entry point other than `cuvidCreateDecoder`.

- **Limo as the mod manager, 2026-11-21 (#266)** — for Skyrim SE, Starfield and
  Cyberpunk 2077. *alt:* Vortex, which is Windows-only. Nexus has said a
  Linux build will target SteamOS and Steam hardware only, and it has not
  shipped. *alt:* the Nexus Mods App, which is packaged in nixpkgs (0.21.1)
  but Nexus stopped developing it in January 2026 to focus on Vortex.
  *alt:* Mod Organizer 2 under Proton via a community installer, which most
  Bethesda modding guides assume. It lives outside Nix and is fiddlier.
  Keep it as the fallback if Limo falls short on Starfield.
  *Why Limo:* native Qt app with Nexus API downloads and LOOT load-order
  sorting. Skyrim SE has built-in support; Starfield and Cyberpunk are set
  up as generic games.
  *From `pkgs`, not `pkgsApps`:* 26.05 and unstable both carry 1.2.2, and
  upstream's last release was May 2025, so the app lane buys nothing
  (`docs/NIXPKGS-APPS.md`). Move it there only if a newer release lands on
  unstable first.

- **Amethyst beside Limo, 2026-12-11 (#302)** — a second native mod
  manager, alongside Limo rather than replacing it. *alt:* Deployd
  (Rust/GTK4, Bethesda and REDEngine games), which was asked for first. Its
  author withdrew it: the GitHub repo is gone and the Nexus page has been
  hidden since 2026-10-24. Only a third-party copy of the 0.9.1 beta
  survives, with no one to fix it.
  *Why Amethyst:* packaged in nixpkgs, actively released (2.6.4), Qt with
  Nexus downloads, LOOT and umu/Proton tool launching.
  *`-unfree` variant:* identical but for RAR support in its bundled 7zz;
  many Nexus mods ship as `.rar`. Unfree, so Hydra doesn't cache it and it
  builds on the host.
  *From `pkgs`, not `pkgsApps`:* 26.11 carries 2.6.4, the same as unstable,
  so the app lane buys nothing (`docs/NIXPKGS-APPS.md`).

## Eval sandbox (#305, 2026-12-24)

`modules/nixos/eval-sandbox`, driven by `evalbox`. It runs other people's
repos, and models that may be less trusted, under opencode. opencode's own
`SECURITY.md` says it is not a sandbox, and pegasus holds SSH keys, 1Password
and tailnet access.

**What it defends.** The host, LAN, tailnet, other tasks and the client's API
key, against code running as root in a VM.
**What it doesn't.** An allowed domain can still receive uploads, so the
allowlist narrows leaks without ruling them out. The VM can spend money
through the key proxy, so use spend-capped keys. A hypervisor escape is out
of scope.

- **One VM per task.** *alt:* a container. Docker here is rootful with no user
  namespace remapping, and tasks need Docker themselves. A VM also makes
  "reset" a matter of replacing one disk file.
- **microvm.nix's guest module, our own service.** Its host module restarts
  VMs whenever the guest closure changes, which is most `nixpkgs-apps` bumps,
  and restarts a guest that powered itself off. Each task pins its VM build
  with a GC root, so results stay comparable until `evalbox upgrade`. The cost
  is about 4 GB of store per build still in use.
- **No route and no DNS in the VM.** It reaches two host ports: Squid (domain
  allowlist per task) and Caddy (adds the API key, model-call paths only).
  *alt:* NAT with a firewall. Domain rules need name resolution, and DNS is
  itself a way out.
- **A separate nftables table beside the iptables firewall.** The host opens
  SSH, mosh and slicer ports on every interface, and Docker enables
  forwarding, so "not in `trustedInterfaces`" isn't enough. Don't turn on
  `networking.nftables` for this: it would break Docker's rules.
  The table covers the whole host, so its rules for the proxy must match the
  proxy's uid. Accepting "every other uid" first and rejecting the rest also
  rejects what the kernel sends itself, and took IPv6 neighbour discovery,
  and so all of the host's IPv6, with it.
- **`load` sends only the chosen commit and its ancestors.** A plain clone
  carries every branch, and in an eval a later commit may hold the answer.
  `--all-refs` opts out.
- **`reset` rebuilds the disk from host-side copies.** The host never mounts a
  disk that a VM has written to, so there are no snapshots to roll back.
- **herdr attaches over plain SSH** (`herdr --remote eval-<task>`). A hostile
  VM can still set the clipboard and draw anything in that window.
- **VS Code opens in a caged browser by default.** An ordinary browser would
  give the VM's page the LAN and every localhost service, and Ollama accepts
  any localhost page. The one outside host it can use is Microsoft's
  `vscode-cdn.net`, static files that preview panes load from. *alt:*
  code-server, which bundles those, but Hydra doesn't build it on 26.11, so
  each bump would compile it here. Remote-SSH (`--desktop`) is opt-in because
  a hostile server can run code in the local editor.
- **State in its own btrfs subvolume**, logs included. btrbk skips nested
  subvolumes and Borg only reads `/home/z`, so client data reaches neither.
- **Expected eval warning:** "cloud-hypervisor supports systemd-notify via
  vsock". Setting a CID would silence it by opening another host-guest channel.

*Revisit if* 12 GB per VM is too little (`homelab.evalSandbox.memoryMiB`, then
`evalbox upgrade`), or a project has to build with Nix inside the VM, which
needs a writable store.
- **Cloud Hypervisor dropped from libvirtd rather than permitted** (#307).
  nixpkgs 26.05 marked `cloud-hypervisor-53.1` insecure (GHSA-v7p5-939x-236r,
  host file exfiltration through guest-corrupted QCOW2 metadata). Its
  libvirtd module puts that package on `virtchd`'s PATH whether or not the
  Cloud Hypervisor driver is used, so pegasus stopped evaluating.
  `modules/nixos/virt-manager.nix` empties that PATH, which takes the package
  out of the system closure. *alt:* `permittedInsecurePackages`, which keeps
  a known-vulnerable VMM installed for a driver nothing here uses.
  *Cost:* a `ch:///system` libvirt connection can't start guests. Every guest
  on pegasus is `qemu:///system`. Remove the override once the libvirtd
  module makes the driver optional or the package is fixed. 26.11 (#280)
  ships 55.0, which isn't marked insecure, but still adds it unconditionally;
  the override stays because nothing uses the driver.
