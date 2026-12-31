# pegasus — manual steps (gated on Zoe at the machine)

Everything below requires real hardware or secrets and was deliberately NOT done
by the authoring session. Roughly in order.

## 0. ✅ Pre-install survey of the running CachyOS system — moot

The install happened 2026-07-11 and the CachyOS drive was physically removed;
the gathered hardware values were folded into the config (see §1 and
`HARDWARE-MAP.md`). The read-only survey commands lived here and are in git
history if a similar pre-install pass is ever wanted for another box.

## 1. ✅ Bare-metal NixOS install — done 2026-07-11 (single NVMe, CachyOS drive removed)

**Superseded from the original dual-NVMe plan**: at install time, the CachyOS
drive was physically pulled entirely rather than dual-booted, so pegasus is
now single-NVMe with NixOS owning the whole disk. No more "which drive is
blank" step.

1. Boot the NixOS installer.
2. **Still identify the drive by `/dev/disk/by-id/`, not `/dev/nvmeXn1`**
   (`ls -l /dev/disk/by-id/ | grep nvme`) — cheap habit to keep even with one
   NVMe, in case more drives are added later. disko wipes whatever `device`
   points at, so don't run it against one of the SATA/USB Windows drives.
3. Partition + format via disko: edit `hosts/pegasus/disko.nix` so `device` is
   that `/dev/disk/by-id/...` path, then
   `nix run github:nix-community/disko -- --mode disko ./hosts/pegasus/disko.nix`.
   **First attempt (2026-07-11) skipped this step** and let the installer's
   own auto-partitioner run instead — wrong layout (no `@snapshots`/`@games`
   subvolumes, a dedicated LUKS swap partition instead of zram-only). Redo
   with disko before installing for real.
4. **Regenerate the real hardware config** (the committed one is a PLACEHOLDER
   with fake UUIDs):
   `nixos-generate-config --no-filesystems --root /mnt` then reconcile, OR
   `nixos-generate-config --root /mnt` and replace
   `hosts/pegasus/hardware-configuration.nix` with the result. Commit it.

## 2. ✅ First switch — done (all phases have long since been switched and exercised)

Bring up base + GPU + Plasma first, before gaming/perf/inference, so a bad GPU
or display-manager state doesn't lock you out:

- Temporarily comment the gaming/performance/ollama/olla imports in
  `hosts/pegasus/configuration.nix`, `nixos-rebuild switch --flake .#pegasus`,
  reboot, confirm a Wayland Plasma login and `nvidia-smi` works, then re-enable
  the imports and switch again. Run the switch from another host or a TTY — never
  over the very display/network pegasus is reconfiguring.

## 3. Hardware validation

- `nvidia-smi` shows the 4070; `nvidia-smi -q | grep -i "Driver Model"` etc.
- A Wayland session logs in (check `echo $XDG_SESSION_TYPE` = `wayland`).
- One Proton title launches (Steam → point the library at `/games`).
- `systemctl status scx` is **inactive** and `cat /sys/kernel/sched_ext/state`
  shows `disabled` — scx is off as of 2026-08-01 (game-launch crashes), so the
  box runs the kernel's in-tree EEVDF scheduler. See
  `modules/nixos/performance.nix`; re-check this step if scx is turned back on.
- `systemctl status ollama` healthy; `ollama run <model>` uses the GPU.

## 4. Steam library on @games

**Hit and fixed (2026-07-11)**: `/games` is a freshly created BTRFS subvolume
root, owned by `root:root` at 0755 like any subvolume root — Steam (running as
`z`) couldn't create a library there at all until `systemd.tmpfiles.rules` in
`hosts/pegasus/configuration.nix` fixed the ownership declaratively. After a
switch that includes that fix, add the library in Steam → Settings → Storage
so installs land on `/games` (survives reinstalls).

## 5. Olla router — DISABLED, needs re-enabling when you want it back

Done as of 2026-07-11: `modules/nixos/olla-router.nix`'s `version`, `src.hash`,
and `vendorHash` are all real now — the last one resolved from the actual
hash-mismatch error on pegasus's native x86_64 build, as planned. But the
import is currently **commented out** in `hosts/pegasus/configuration.nix`:
olla's own Go test suite includes a wall-clock throughput assertion
(`pkg/eventbus` `TestEventBus_HighVolumePublishing`) that fails under the Nix
sandbox's constrained CPU scheduling, not a real defect. To bring it back:

1. Uncomment the `../../modules/nixos/olla-router.nix` import in
   `hosts/pegasus/configuration.nix`.
2. Add `doCheck = false;` to the `olla = pkgs.buildGoModule` derivation in
   `modules/nixos/olla-router.nix` (skips upstream's test suite — standard
   practice for packaging a binary you don't maintain), or file the test's
   flakiness upstream first if you'd rather not skip it.
3. **Set the real hostname of the 1070 node** (placeholder: `gpu1070.internal`)
   in `ollaConfig` — still outstanding regardless of the above.

To bump Olla's version later: change `version`, re-run
`nix-prefetch-github thushan olla --rev vX.Y.Z` for the new `src.hash`, then a
`lib.fakeHash` build cycle for the new `vendorHash`.

## 6. Inference behaviour

- Confirm the gaming drain: launch a gamemode-aware title and check
  `systemctl status ollama` goes inactive, then returns on exit. If your games
  don't trigger gamemode, replace the hook in `modules/nixos/ollama.nix`
  (`programs.gamemode.settings.custom.start/end`) with a Steam launch wrapper or
  gamescope-session hook.
- Overnight batch: edit the stub script in `modules/nixos/olla-router.nix`
  (`ollama-batch`) to run real jobs. If pegasus sleeps overnight, schedule an
  `rtcwake` the evening before or set a BIOS RTC wake — the timer alone won't wake
  the box, and global suspend behaviour was deliberately left unchanged.

## 7. ✅ Secrets — done

`secrets/pegasus.yaml` exists and pegasus's age key is in `.sops.yaml`;
`SECRETS-TODO.md` tracks the couple of BorgBase follow-ups still open.

## 8. Mac (serenity) — nix-darwin activation

Already done (PR #7) — pegasus's bring-up doesn't need to touch this. For
reference: `scutil --get LocalHostName` confirmed the hostname; bootstrapped
via `nix run nix-darwin -- switch --flake ~/nixos-config#serenity`.

## 9. LUKS remote unlock (SSH-in-initrd)

Added 2026-07-11, mirroring memory-alpha's setup. Before the next
`nixos-rebuild switch` that includes this change:

1. **Generate the dedicated initrd-only SSH host key** (on pegasus, as root —
   this must exist on disk before the closure can build, since
   `boot.initrd.network.ssh.hostKeys` reads it at build time):
   ```
   sudo mkdir -p /etc/secrets/initrd
   sudo ssh-keygen -t ed25519 -N "" -f /etc/secrets/initrd/ssh_host_ed25519_key
   ```
   This is deliberately a *different* key from the main host SSH key — it
   lives unencrypted outside the LUKS volume (initrd runs before unlock), so
   keeping it separate limits the blast radius if it ever leaks. Never commit
   this key anywhere.
2. `nixos-rebuild switch --flake .#pegasus`, then reboot to actually test it
   (a `switch` alone doesn't touch the initrd you boot into next time until
   you reboot).
3. **Verify the initrd SSH server comes up at all**: from serenity,
   `ssh -p 2222 root@pegasus.internal` while pegasus is confirmed (on-screen)
   sitting at the LUKS prompt — a plain timeout is indistinguishable from
   "not booted that far yet," so don't trust it without eyes on the KVM.
   **Already hit and fixed (2026-07-11)**: the onboard NIC (`r8169`, Realtek)
   wasn't in `boot.initrd.availableKernelModules` by default and needed
   adding explicitly — done via `lib.mkAfter` in
   `hosts/pegasus/configuration.nix`. If a future kernel/hardware change
   ever breaks this again, `readlink -f /sys/class/net/<iface>/device/driver`
   while booted normally is the fast way to re-identify the driver.
   ⚠ **`r8169` does not tell you which NIC it is** — that driver binds RTL8111
   (1 GbE) and RTL8125 (2.5 GbE) alike. `lspci -nn` is what identifies the part,
   and `pciutils` **is** in this host's closure (`configuration.nix`), so it is on
   `$PATH` — this step used to say otherwise and was wrong. See
   `HARDWARE-MAP.md` §4 for what the parts actually are.
4. Once confirmed, unlock from serenity with `unlock-pegasus` (needs
   `pegasus.internal` to resolve — add an AdGuard DNS rewrite for it if it
   doesn't yet, same as the other `.internal` hosts; substitute the raw LAN
   IP in the meantime). Optionally add the LUKS passphrase to 1Password as
   `System Keys/pegasus luks/password` for the fully automated path — without
   it, the script just prompts you interactively instead.

## 10. Lock the claude-desktop-debian flake input (done 2026-07-11)

`flake.lock` doesn't have a resolved entry for `claude-desktop-debian` yet —
this authoring session's GitHub access is scoped to this repo only, and the
input's own transitive dependency (`flake-parts`) couldn't be fetched from
here. On pegasus (normal internet, no scope restriction):
```
cd ~/nixos-config
nix flake lock
```
(or just run the next `nixos-rebuild switch --flake .#pegasus` — it
auto-updates the lock file for inputs that aren't pinned yet). Then:
```
git add flake.lock
git commit -m "Lock claude-desktop-debian"
git push origin pegasus-bringup
```

## 11. Dragonized theme — deferred, revisit once at the desktop

Requested 2026-07-11, held off for now. Findings, so this doesn't need
re-researching:

- "Dragonized" (Garuda Linux's "Dr460nized" theme) isn't one downloadable
  package — it's an assembled look: a top panel + bottom dock both rendered
  by **Latte Dock**, the Sweet Plasma theme, a matching icon set, custom
  SDDM/GRUB/Plymouth themes, plus `kwin-effects-forceblur` and rounded
  corners.
- **Latte Dock isn't supported on Plasma 6.** The original KDE project
  stopped porting it. Garuda's own migration guide for it is literally
  titled "Dr460nized Plasma 6 migration (**Deprecated 2025-01-01**)" —
  Garuda themselves moved off the classic Latte-based layout for their own
  Plasma 6 port.
- Two community successors fill the same niche on Plasma 6/Wayland —
  **Krema** and **Latte Dock NG** — but neither is in nixpkgs; either would
  need the same from-source custom packaging treatment as Olla or Claude
  Desktop, with no way to verify from here whether the result actually
  reproduces Garuda's look well.
- Options, roughly in order of confidence:
  1. **Theme/colors/icons only** via a Global Theme package (KDE Store has
     a "Dragon global theme" — store.kde.org/p/1389264), applied through
     `programs.plasma.workspace.lookAndFeel` like the current
     `org.kde.breezedark.desktop`. Skips the Latte panel restructuring
     entirely — you'd get Dragonized colors/icons on a normal single-panel
     layout, not the dual-panel look. Needs packaging as a custom Nix
     derivation since KDE Store isn't a plain fetchable URL (resolved
     through their API).
  2. **Chase the full panel layout** with Krema or Latte Dock NG — closer
     to the real thing, unproven, more packaging work.
  3. Skip it.

**Superseded 2026-07-11** — none of the above was needed. Garuda's *actual
current* Dr460nized package (v4.7.1) already uses native Plasma 6 panels,
not Latte Dock at all — the deferral above was based on the old,
now-replaced setup. Implemented as a "fast subset" — see §12.

## 12. Dragonized fast-subset session — verify on first login

Added 2026-07-11 as a third selectable SDDM session, "Plasma (Dragonized)"
— fully isolated from the daily-driver Plasma session (separate
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`/`XDG_CACHE_HOME`), can't affect it.
Packages Garuda's real `garuda-dr460nized` v4.7.1 source (native Plasma 6
panels) plus `org.kde.windowtitle` (pure QML). Deferred: `org.kde.windowbuttons`,
`luisbocanegra.panel.colorizer`, and the `a2n.blur` wallpaper plugin — all
three need a compiled C++ backend, not just QML/JSON data, and are a
separate follow-up if the fast subset looks worth finishing.

Verified from the authoring session: both custom derivations (the theme
data pack and the window-title applet) actually built — not just
evaluated — via a standalone `nix-build`, output structure spot-checked,
patched layout scripts confirmed to have dropped the deferred-plasmoid
references and the Arch-only pinned taskbar launchers. The full flake
evaluates clean end-to-end including this module.

**Round 1 (2026-07-11): crashed straight back to the login screen.** Root
cause: the wrapper script called `plasma-apply-lookandfeel` *before*
`exec startplasma-wayland` — that tool needs an already-running Wayland
compositor to talk to (it applies a change to a live session), so it had
nothing to connect to and aborted (confirmed by running it standalone over
SSH with no display: identical abort). Fixed by pre-seeding `kdeglobals`'
`LookAndFeelPackage` key instead — the actual mechanism KDE uses to
auto-apply a theme on a fresh profile's first login, no live session
needed. Verified this time by physically building the wrapper script and
inspecting the rendered output, not just reasoning about the Nix string
handling. Also now wipes the isolated profile dirs on every login instead
of just `mkdir -p`, so stale state from the crashed round 1 attempt won't
carry forward.

**Round 2 (2026-07-11): it worked.** Logged in successfully — top panel,
bottom dock, Kickoff launcher, Malefor wallpaper all present. Confirms
`X-Plasma-Shell: "plasma-garuda"` does **not** block `loadTemplate()` —
that was purely GUI-picker metadata, as suspected but unconfirmed before.

Two cosmetic gaps found and fixed from that login:
- Kickoff's category icons rendered as plain dots →
  `kdeglobals[Icons] Theme=BeautyLine` (set by the look-and-feel's own
  `defaults` file) had no icon theme installed to satisfy it. Added
  `pkgs.beauty-line-icon-theme`.
- Panel clock rendered tiny → configured with `autoFontAndSize = false`
  and `fontFamily "Fira Sans ExtraBold"`, which wasn't installed. Added
  `pkgs.fira-sans` via `fonts.packages` (not `environment.systemPackages`
  — fontconfig won't discover it from there).

**Round 2 also surfaced two bugs, both fixed:**
- Window Title applet crashed outright ("module
  org.kde.plasma.private.appmenu is not installed") — confirmed nixpkgs'
  `plasma-workspace` genuinely doesn't build that QML plugin, and confirmed
  the applet's own source never actually uses it anywhere else in the
  file (dead leftover import). Stripped via `sed` in the derivation build.
- Window minimize/maximize/close controls were missing entirely, not just
  differently styled — KWin couldn't load the Sweet-Dark aurorae theme
  (part of the still-unpackaged "Sweet KDE" suite, see below) and fell
  back to no decoration at all. Patched the look-and-feel's `defaults`
  file to use `org.kde.breeze` instead — same decoration already proven
  working on the daily-driver session. Also fixed the lock-screen
  wallpaper in the same file, which pointed at a nonexistent Arch
  filesystem path.

**Found but not yet fixed** — that same `defaults` file also sets
`cursorTheme=Sweet-cursors`, `ColorScheme=Sweet`, and (now overridden)
the `Sweet-Dark` decoration, all from a separate "Sweet KDE" theme suite
that isn't packaged anywhere in this repo — Garuda's own
`garuda-dr460nized` source only ships a small config *override* for
Sweet-Dark (`usr/share/aurorae/themes/Sweet-Dark/Sweet-Darkrc-dr460nized`),
not the actual theme (aurorae SVGs, cursor theme, color scheme). Expect
cursor/colors to be using whatever fallback is active rather than the
intended look, until this is sourced and packaged separately.

**Still not wired in this pass:**
1. Kickoff launcher icon (`distributor-logo-garuda`) — cosmetic, not
   packaged.
2. SDDM theme selection — the packaged `Dr460nized`/`Dr460nized-Sugar-Candy`
   SDDM themes are available under
   `/run/current-system/sw/share/sddm/themes/` but
   `services.displayManager.sddm` still uses its default theme. Set
   `services.displayManager.sddm.theme = "Dr460nized";` (or the
   Sugar-Candy variant) if wanted.
3. Kvantum theme is packaged and the `defaults` file does set
   `kvantum.kvconfig[General] theme=Dr460nized` (applied automatically,
   same mechanism as the icon theme), but whether the Kvantum Qt style
   itself is actually selected as the active Qt platform theme inside the
   isolated session hasn't been confirmed visually yet.

Report back what actually happens — this determines whether to invest in
the three deferred compiled plasmoids next, or reconsider.

## 13. YubiKey enrollment (after switching to modules/nixos/yubikey.nix)

The module (udev rules + pam-u2f on sudo/polkit-1) is declarative, but
registering the actual physical key is not — `pamu2fcfg` needs the key
plugged in and touched interactively. With the key connected:

```
mkdir -p ~/.config/Yubico
pamu2fcfg > ~/.config/Yubico/u2f_keys
```

Touch the key when it flashes. That's the whole enrollment — no rebuild
needed afterward, `pam_u2f` reads the file live. `sudo` and any KDE
polkit prompt ("Authentication is required to...") will then accept a
touch as an alternative to typing the password. Password alone still
works if the file is missing or the key isn't present — `security.pam.u2f`
is left at its default `control = "sufficient"` on purpose, so this can
never turn into a lockout the way the earlier no-password bug did.

To add a second key (backup, or a work/personal split), re-run
`pamu2fcfg -n` and append its output line to the same file rather than
overwriting it — see `pamu2fcfg --help`.

## 14. Remote Desktop (xrdp) — verify on first connection

Fully declarative (`services.xrdp` in `hosts/pegasus/configuration.nix`) —
no manual enable step, unlike the superseded KRDP attempt (see
DECISIONS.md). `xrdp`/`xrdp-sesman` start automatically at boot; a
self-signed TLS cert/key is generated on first activation
(`/etc/xrdp/{cert,key}.pem`). Still needs a first-connection check on real
hardware, nothing here was verified beyond forced-eval from the authoring
session:

1. From another tailnet machine, connect an RDP client (Microsoft Remote
   Desktop, Remmina, etc.) to `pegasus.peacock-koi.ts.net:3389` (or the
   Tailscale IP). Accept the self-signed cert prompt (expected — nothing to
   fix, no CA behind it by design, same trust-on-first-use model as an SSH
   host key).
2. Log in as `z` with the normal account password (the same one used at
   the console/SDDM — PAM, not a separate credential).
3. Confirm this spins up an independent Plasma-over-X11 session — should
   work identically whether the physical console is sitting at the SDDM
   greeter, locked, or mid-session; it does not touch or depend on that
   session at all.
4. Watch for NVIDIA-specific glitches: xorgxrdp's Xorg driver is
   self-contained (doesn't touch the nvidia DDX), so this is expected to be
   fine, but hasn't been confirmed hands-on against the proprietary driver
   yet. If Plasma fails to start or renders garbled, check
   `journalctl -u xrdp-sesman` and `~/.xorgxrdp.*.log`.

No firewall changes needed — `tailscale0` is already a trusted interface
(`openFirewall` is left `false`), so port 3389 is reachable over the
tailnet the moment `xrdp.service` is up, and nowhere else.

## 15. Niri — verified 2026-08-10

Added as a fourth SDDM session (`modules/nixos/desktop-niri.nix`), bare — no
shell (waybar/DMS/Noctalia/etc.) layered on yet, just the compositor. First
real-hardware test done 2026-08-10, over SSH + the NanoKVM (no local keyboard
— see the IPC note below). Results:

1. **Login works.** Picked "Niri" at the SDDM greeter (`defaultSession` is
   still `plasma-dragonized`, unchanged — has to be picked manually each
   time). niri auto-generated a default `~/.config/niri/config.kdl` on this
   first-ever launch and briefly showed its built-in keybind cheat-sheet —
   expected first-run behaviour, not an error.
2. **NVIDIA rendering confirmed clean.** `journalctl --user -u niri` shows
   it finding the render node, binding EGL, and picking up `HDMI-A-1` at
   1920x1080@60Hz with no errors. Two harmless `WARN`s (niri's
   screensaver/keyboard-monitor D-Bus names already held by a leftover KDE
   service) and one informational vblank-throttle warning that's very
   likely an artifact of watching this through the NanoKVM's HDMI capture
   path rather than the real monitor's timing — not investigated further.
3. **VRAM quirk: not hit, at least not the severe form.** Idle baseline
   (niri running, zero windows open) measured at **392 MiB**, not the ~100
   MiB the wiki calls ideal, but nowhere near the ~1 GiB "known bug"
   threshold either. Worth re-checking after extended real use rather than
   a fresh login; not addressed further here.
4. **`xwayland-satellite` confirmed working.** Spawned Discord (an X11
   app) via `niri msg action spawn -- discord` — `xwayland-satellite`
   auto-started on demand (no manual step, matches upstream's claim) and
   Discord appeared as a normal tiled window (`App ID: discord`).
5. **Portal confirmed working — but only after fixing a live-session
   gotcha.** `xdg-desktop-portal.service` had been running continuously
   since the *previous* (Dragonized) session logged in on Aug 8 and never
   restarted when Niri started, so it was still carrying
   `XDG_CURRENT_DESKTOP=KDE` in its own process environment (confirmed via
   `/proc/<pid>/environ`) even though the systemd --user manager's global
   environment had correctly updated to `niri`. **This generalizes beyond
   Niri** — see the new DECISIONS.md entry. Fix used here:
   `systemctl --user restart xdg-desktop-portal.service`. After that, a
   real `org.freedesktop.portal.Desktop.Screenshot` D-Bus call was
   accepted and correctly activated `xdg-desktop-portal-gnome.service` —
   confirms the module's portal config (gnome + gtk + Nautilus backend) is
   wired correctly.
6. **Driving the session without a keyboard.** The NanoKVM's virtual
   keyboard couldn't reliably send Super/Mod, which blocks every default
   niri keybinding. Niri's own IPC (`niri msg`) doesn't need it — used
   `niri msg action spawn -- <cmd>`, `niri msg windows`, and
   `niri msg action close-window --id <id>` over the existing SSH session
   to open/close apps and verify window state directly. Socket path is
   `/run/user/1000/niri.wayland-<pid>.sock` (find the pid via
   `pgrep -a niri`); `NIRI_SOCKET` must be exported for `niri msg` to find
   it from an SSH shell (it's not inherited there the way it is inside the
   graphical session).
7. Not yet tested: Steam/gamescope and xrdp coexistence with a live Niri
   session (§4 and §14's independence claims are architectural, not yet
   hands-on confirmed under Niri specifically).

**Also hit and fixed during this test, unrelated to Niri's own config:**
the `nixos-rebuild switch` that installed this module ran while an
already-logged-in Dragonized session (since Aug 8) was still active on the
physical console — activation's user-unit reload crashed that session
(`sddm-helper... crashed exit code 1` in the journal) and nothing
re-spawned a greeter afterward, producing a fully black KVM feed. Fixed
with `sudo systemctl restart display-manager` (no reboot needed — the dead
session had nothing left to lose). **Lesson for future switches on this
host:** check `loginctl list-sessions` for an active graphical session
before switching, not just whether *you* are physically at the console —
this one had been sitting logged in for two days.

## 16. DankMaterialShell — verify on first login

Added 2026-08-11 (`programs.dank-material-shell` in
`modules/nixos/desktop-niri.nix`), layered on the bare Niri session from
§15. `systemd.enable = true` means `dms.service` should start automatically
once Niri activates `graphical-session.target` — no manual step needed just
to get the shell's bar/UI to appear. Not yet tested on real hardware
(added after the §15 session ended). On first login:

1. Confirm `dms.service` actually came up:
   `systemctl --user status dms.service` should be active, and DMS's bar
   should be visible without doing anything else.
2. Keybinds are now declarative — see §17, this superseded the original
   hand-edit-`config.kdl` plan from earlier the same day.
3. **Magic Trackpad:** Lightning-generation, run wired through a USB KVM
   switch — no Bluetooth pairing needed (see chat history 2026-08-11 for
   why: Magic Trackpad, unlike Magic Mouse, genuinely supports wired USB
   HID, confirmed via Linux's in-tree `hid-magicmouse` driver). Confirm
   it's recognized once plugged in: `libinput list-devices` should list
   it, or check `lsusb` / `/proc/bus/input/devices`. Tap-to-click and
   scroll direction are now declared in `hosts/pegasus/niri-settings.nix`
   (`tap = true; natural-scroll = false;`) rather than left to niri's own
   auto-generated default — see §17.
4. Not yet checked: any of DMS's optional features that assume dependencies
   this host may not have wired up the same way as a typical DMS install
   (VPN widget via NetworkManager — already present; dynamic theming via
   matugen; audio wavelength via cava; calendar via khal — all pulled in
   automatically by the module's defaults, but none exercised hands-on yet).

## 17. Declarative niri config (niri-flake) — switched 2026-08-11, verified

Migrated the hand-edited `~/.config/niri/config.kdl` from §15/§16 into
`hosts/pegasus/niri-settings.nix` via niri-flake's `homeModules.config` —
see DECISIONS.md for the full reasoning (why `homeModules.config` and not
the full `nixosModules.niri`, the divergence risk, the key conflicts
found between niri's own defaults and DMS's wanted keybinds) and for the
blow-by-blow of getting this switch to actually succeed (a stale-nixpkgs
Go version blocker, unrelated to niri).

**Confirmed working, real hardware, 2026-08-11:**

1. **File-collision handling worked as designed.** The old plain
   `config.kdl` got renamed to `config.kdl.pre-declarative-niri-config`
   (not cleaned up automatically — safe to delete once you're confident
   in the new setup, or keep for reference/diffing); the new path is a
   symlink into the Nix store, home-manager-owned.
2. **niri-flake's build-time KDL validation passed clean** — confirms all
   ~90 transcribed binds, the touchpad settings, and the window-rule are
   genuinely valid to real niri, not just Nix-type-checked.
3. **Niri did NOT pick up the new config automatically** — the symlink
   swap doesn't trigger niri's file-watcher the way an in-place edit
   does (see DECISIONS.md). Needed `systemctl --user restart niri.service`
   to force a reload — this restarts the whole compositor (closes
   windows), so plan around that on future switches, it isn't automatic.
   After the restart: `loaded config from "/home/z/.config/niri/config.kdl"`
   in the journal, zero errors, same clean rendering as every prior test.
4. **`dms.service` did not auto-start**, even after the niri restart —
   different root cause (see DECISIONS.md: `graphical-session.target` had
   been continuously active since the original login, so a brand-new
   `WantedBy` unit never got an automatic start trigger). Needed a direct
   `systemctl --user start dms.service` — came up clean once triggered.
   **General lesson for future switches:** don't assume a new
   `graphical-session.target`-bound unit auto-starts in an already-logged-
   in session — check and start it manually if needed.

**Still not checked hands-on** (nobody's actually pressed these keys yet
— everything above was verified via journal/IPC over SSH, not physical
input):
- The conflict-resolved keybinds specifically: `Mod+Comma` (DMS settings,
  displaced niri's `consume-window-into-column` to `Mod+Shift+Comma`),
  `Mod+V` (DMS clipboard, displaced niri's `toggle-window-floating` to
  `Mod+Ctrl+V`), `Super+Alt+L` (DMS lock screen), the six volume/
  brightness media keys (should trigger DMS's on-screen indicators, not
  just silently change volume), and `Mod+Escape` (keyboard-shortcuts
  inhibitor toggle — the escape hatch for exactly the KVM-input situation
  this has all been tested under).
- The trackpad's `tap`/`natural-scroll` behavior through an actual
  physical trackpad interaction (confirmed only that the generated KDL
  matches what was live-tested by hand in §16 — same values, now
  declared instead of hand-edited).

## 18. dankcalendar — add an account (needs interactive login)

Added and confirmed running 2026-08-11 (`modules/nixos/dankcalendar.nix`)
— see DECISIONS.md for the packaging writeup. `dcal.service` is active
and healthy, but it's an empty calendar until an account is actually
added, which needs a real login flow this SSH session can't drive:

1. At the physical console (or wherever you're actually using pegasus),
   open the calendar: `dcal show`, or trigger it from wherever DMS/niri
   ends up launching it (no keybind wired for this yet — see below).
2. Add an account: `dcal account add` (or through the UI's account
   settings) — Google and Microsoft go through a real OAuth browser
   flow; CalDAV/iCloud need the server URL + an app-specific password
   (both Google and iCloud require generating one of these separately in
   the account's own security settings, not your normal login password).
3. Confirm sync: `dcal sync`, then `dcal events` or `dcal reminders`
   should show real data.
4. **No niri keybind wired for dankcalendar** — unlike DMS's own
   features, `niri-settings.nix` doesn't bind anything to
   `dcal toggle`/`dcal show`. Add one if you want a shortcut; wasn't
   done here since it wasn't asked for and there's no obvious key that
   doesn't collide with something already in use (see the cheat sheet
   artifact for what's taken).
5. Worth knowing: DMS's own calendar widget (Mod+N notifications area)
   is still backed by khal, not dankcalendar — the two aren't linked.
   Adding an account to dankcalendar does not populate DMS's widget, and
   vice versa. See DECISIONS.md for why they were kept separate rather
   than trying to unify them.

## 19. Keyring — verify after the next switch

`modules/nixos/keyring.nix` makes gnome-keyring the single Secret Service
provider and stops KWallet auto-unlocking (see DECISIONS.md for why). Nothing
here was verified on hardware — the reasoning came from evaluating the closure
and reading the packaging, not from a real login.

1. **A full logout is required, not just a switch.** Both the PAM change and
   the daemon that owns `org.freedesktop.secrets` are established at login,
   and this host's `systemd --user` manager and `graphical-session.target`
   survive session switches — the same trap `dms.service` and `dcal.service`
   both hit. A `nixos-rebuild switch` alone will leave the *old* owner running
   and make it look as though nothing changed. Log out fully (or reboot).

2. **Confirm who owns the bus name**, from a terminal in the Niri session:
   ```
   busctl --user list | grep -iE 'secrets|kwallet'
   ```
   Expected: `org.freedesktop.secrets` owned by `gnome-keyring-daemon`, and no
   `ksecretd`. If KWallet still holds it, something started `kwalletd6` before
   gnome-keyring came up — check `systemctl --user status app-gnome\\x2dkeyring*`
   and whether the XDG autostart entries ran at all.

3. **Confirm the store actually works** — write and read a secret without
   involving a browser:
   ```
   secret-tool store --label=probe test probe   # prompts for a value
   secret-tool lookup test probe
   ```
   (`secret-tool` is in `pkgs.libsecret`; `nix run nixpkgs#libsecret -- …` if
   it isn't installed.) Then `secret-tool clear test probe` to clean up.

4. **If a password prompt appears at first use instead of unlocking silently**,
   an old `login` keyring exists whose password isn't z's account password
   (likely created interactively before this was declarative). Either enter the
   old password once and change it to match, or delete
   `~/.local/share/keyrings/login.keyring` and log out/in to have
   `pam_gnome_keyring` recreate it — **deleting it destroys whatever it holds**,
   so check with `secret-tool search --all` first.

5. **Anything already stored in KWallet does not migrate.** If Chrome/Vivaldi
   or an Electron app lost a saved login after this change, that secret is in
   `~/.local/share/kwalletd/kdewallet.kwl` and needs re-entering (or exporting
   via `kwallet-query` first, with `pam_kwallet` temporarily re-enabled to open
   it). Expected to be near-empty in practice — gnome-keyring appears to have
   been the winner already under Niri — but confirm before assuming.

6. **Dragonized session caveat**, if you still use it: it redirects
   `XDG_DATA_HOME` to `~/.local/share-dragonized` and wipes it on every login
   (`modules/nixos/desktop-dragonized.nix`), which is also where keyrings live.
   Whether that session gets an empty keyring each login or inherits the
   already-running daemon from the shared user manager wasn't determined —
   check with step 2 from inside that session if it matters.

## 20. Thunderbird + Proton Bridge — first-run login (interactive)

Added `thunderbird` and `protonmail-bridge-gui` to `hosts/pegasus/home.nix`.
The packages install declaratively; wiring them to a live Proton mailbox is a
one-time interactive flow this session can't drive. After the next switch:

1. **Launch the Bridge and sign in.** Run `protonmail-bridge-gui` (the GUI
   tray app; the bare `protonmail-bridge` binary is the headless variant and
   isn't installed) and log in with the Proton account — a paid plan is required; Bridge is
   not available on free Proton. On first launch it stores its own credentials
   and mailbox keys in the Secret Service, i.e. the **gnome-keyring** daemon
   from §19 — so do this from a session where §19 is confirmed working
   (`busctl --user list | grep secrets` shows `org.freedesktop.secrets` owned
   by `gnome-keyring-daemon`). If the keyring isn't up, Bridge falls back to
   prompting on every start.

2. **Copy the Bridge's local IMAP/SMTP settings.** In the Bridge window, open
   the account's Mailbox details — it shows a `127.0.0.1` host, the IMAP and
   SMTP ports, and a **Bridge-generated password** (this is NOT the Proton
   account password; it's unique per client and only valid against the local
   Bridge). Leave the Bridge running — it must stay up for Thunderbird to send
   or receive, since it's the proxy.

3. **Add the account in Thunderbird** using those values: server `127.0.0.1`,
   the IMAP/SMTP ports and Bridge password from step 2, connection security
   **STARTTLS**, auth **normal password**. Thunderbird will warn about the
   Bridge's self-signed certificate on first connect — expected (the TLS is
   purely loopback), accept/trust it. Or use the Bridge's "Configure
   automatically" export if Thunderbird's autoconfig is offered.

4. **Autostart — declared, just verify it.** Mail only flows while the Bridge
   is running, so it's started with every Niri session via `spawn-at-startup`
   in `niri-settings.nix` (`protonmail-bridge-gui --no-window`: tray only, no
   window popping up at login). Nothing to enable by hand — on the next login
   after the switch, confirm the Bridge tray icon is present. Leave the
   Bridge's own "Start on login" settings toggle off: it writes an XDG
   autostart entry, which Niri ignores anyway — but it *is* the mechanism
   that would cover the Plasma/COSMIC sessions, if one of those ever becomes
   a daily driver again.

## 21. Two known lockups — Discord screenshare, unfocused games (workarounds)

Both observed by Zoe on real hardware, 2026-09-06. Neither is a pegasus
misconfiguration: the session already runs Electron apps native-Wayland with
the GNOME portal (`NIXOS_OZONE_WL`/`ELECTRON_OZONE_PLATFORM_HINT` in
`niri-settings.nix`), so the standard "fix your portals/ozone flags" advice
is already satisfied — these are upstream bugs with documented workarounds.

**Discord locks up mid-screenshare.** Closest documented match: Discord's
`2026-03-linux-vulkan-capture` experiment breaks capture sessions under niri
(https://github.com/niri-wm/niri/discussions/3921 — portal tweaks and
hardware-accel toggles did *not* help there). Stock Discord exposes no way to
opt out of an experiment; the confirmed fix was Vesktop, which does.
Interim workaround that already works here: restart Discord right before a
screenshare.

**Update 2026-10-25 — the lockups here are crashes in NVIDIA's decoder.**
Four Discord renderer SIGSEGVs in one hour of calls while sharing a Chrome
window (`coredumpctl list`), each a few minutes into a share. All four fault
at the same offset, and the one with symbols resolves it to
`libnvcuvid.so.595.71.05 + 0x19fc1` (NVDEC, hardware video decode, driver
595.71.05). Discord's crash log shows the pattern the user sees: the
renderer goes `unresponsive`, then `render-process-gone { reason: 'crashed',
exitCode: 139 }`. Its voice log advertised experimental H.265 and AV1 next
to H.264 on every connection, and only NVDEC can decode those (OpenH264 is
H.264 only), though no log line names the codec each stream negotiated.
Linux Discord has no H.264 hardware-acceleration toggle under Voice & Video
→ Advanced (only OpenH264 and diagnostics), so the fix is declarative:
`home.nix` binds `/dev/null` over `libnvcuvid` inside Discord's bwrap
sandbox, and nothing else on the system loses it. Trade-off:
`libnvidia-encode` links `libnvcuvid`, so NVENC goes too, and both decoding
and encoding stream video fall back to the CPU. If that load is too high,
revert the override and try step 2 below.

**Update 2026-12-04 (#290): the mask now blocks only NVDEC, not all of
`libnvcuvid`.** Discord 1.0.171 made the `linux-vulkan-capture` path the
default, and it only asks niri for DMA-BUF frames when it finds an
H.264-capable GPU. With NVENC gone it asked for shared memory only, which
niri 26.04 never offers, so every share died at once (PipeWire: `no more
input formats`). An empty stub isn't enough either: NVENC calls two private
`libnvcuvid` symbols at runtime. So `home.nix` now binds a shim over the
driver file. Its `cuvidCreateDecoder` and `cuvidGetDecoderCaps` return
`CUDA_ERROR_NOT_SUPPORTED`, and every other symbol passes through to the real
library, which is bound aside inside the shim's own store path. Verified in
Discord's sandbox with ffmpeg: `h264_nvenc` encodes, while `h264_cuvid` and
`-hwaccel cuda` decode are refused and software decode works. Keep OpenH264 on
(Voice & Video → Advanced): it is the H.264 decoder left in Discord's sandbox.
A 30+ minute share on 2026-12-04 with the shim in place left no new
coredumps.

**Update 2026-12-12 (#280): NixOS 26.11 moves the driver to 620.73.04.**
The shim's sandboxed ffmpeg check was done on 595.71/595.112 only. On 620 the
evidence so far is a working share after the post-switch reboot, with no
coredumps since. Steps 5 and 6 close that gap. Before the reboot every share
died with the #290 signature (`no more input formats`). The cause was the
595 kernel module still loaded under 620 userspace, which kills NVENC
system-wide. Judge NVIDIA apps only after rebooting into a new driver major.

**Some games freeze within the first minute or two if unfocused on start.**
Matches the open bug https://github.com/Supreeeme/xwayland-satellite/issues/201 —
X11 games under xwayland-satellite desync when unfocused and can freeze
permanently after ~10–15s without focus; no upstream fix yet. Niri's own
documented answer for game issues is gamescope
(https://github.com/niri-wm/niri/wiki/Application-Issues), which brings its
own Xwayland and takes satellite out of the loop; `gaming.nix` already
installs it. Interim workaround: keep a freshly launched game focused for
its first minute or two.

**Launch options now live in `docs/runbooks/steam-launch-options.md`** — go
there when setting up any new Steam title. Both halves were verified against
ACE COMBAT 8 on the hardware, 2026-10-08: `gamemoderun %command%` works and is
what the `ollama-pause` GPU drain depends on, **per-game**, because Proton
titles never request gamemode themselves — so the drain stays dead for any
title whose launch options lack it. gamescope does *not* work here: it crashes
on teardown in both backends, taking Electron/CEF windows with it, so it trades
an occasional freeze for a reliable crash. The runbook carries the crash
signatures and retry command, the Proton `winewayland.drv` finding, the polkit
prompt that still gates the drain, and the VRAM ceiling that decides whether a
game fits at all.

To try, roughly cheapest-first:

1. [ ] Confirm the shim is the `libnvcuvid` Discord loads. The 30+ minute
   share is done (see the #290 update above); this check and the CPU watch
   are what's left. After a switch, fully quit and relaunch Discord
   (tray → Quit; an already-running instance keeps the old sandbox). During
   a call with a share running, compare inodes, since the shim shows up
   under the driver's own path: in
   `f=$(readlink -f /run/opengl-driver/lib/libnvcuvid.so.1); p=$(pgrep -f 'Discord-wrapped --type=renderer' | head -1); grep -F "$f" /proc/$p/maps | awk '{print $5; exit}'; stat -c %i "$f"`
   the two numbers differ, or the first is empty. Run it in a normal
   terminal as `z`. From a sandbox such as Claude Desktop's, `/proc/$p/maps`
   can't be read, so the first number comes out empty and looks like a pass.
   Watch CPU while sharing: decoding runs on the CPU (encoding is back on
   NVENC since #290).
   If Discord crashes later (`coredumpctl list | grep -i discord`), run
   `coredumpctl info <pid>` before blaming NVDEC: only a top frame in
   `libnvcuvid` means the mask failed. Discord crashes for other reasons
   too. Both dumps from 2026-12-04 20:36 (1.0.168, during a shutdown) were
   in `discord_krisp.node` and `discord_utils.node`.
2. [ ] Only if the crashes continue with the mask in place: try Vesktop
   (it decodes through Chromium's own path, not Discord's voice module)
   without installing: `nix run nixpkgs#vesktop`, sign in, then
   Settings → Vencord → enable the "Experiments" plugin → restart → set
   the `2026-03-linux-vulkan-capture` experiment to "not eligible", and
   test a screenshare. If it holds up, have the config session declare
   `vesktop` in `home.nix` (keep or drop `discord` — either works; note
   Discord's ToS technically frowns on modified clients, enforcement against
   plain client mods has historically been nil, judgement call).
3. [ ] Native Wayland — `PROTON_ENABLE_WAYLAND=1 gamemoderun %command%`.
   Avoids the satellite bug at its root rather than working around it, per
   the issue reporter, and needs no nested compositor. **Blocked on the
   Proton build:** none of the three installed here ship `winewayland.drv`,
   so the flag is inert — install Proton Experimental first (Steam →
   Properties → Compatibility), then re-check for the driver before trusting
   it. Which builds were checked, and how to tell native Wayland from
   Xwayland afterwards, are in `docs/runbooks/steam-launch-options.md`.
4. [ ] Check https://github.com/Supreeeme/xwayland-satellite/issues/201
   occasionally; once fixed and the nixpkgs package carries it, step 3
   becomes unnecessary for the unfocused-freeze.
5. [ ] On driver 620, repeat #290's sandboxed check: ffmpeg inside the
   built Discord bwrap wrapper. `h264_nvenc` should encode, while
   `h264_cuvid` and `-hwaccel cuda` decode are refused
   (`CUDA_ERROR_NOT_SUPPORTED`). Software decode should still work.
6. [ ] On driver 620, run a 30+ minute share, then check
   `coredumpctl list | grep -i discord`. Read any dump as step 1 describes:
   only a top frame in `libnvcuvid` means the shim failed.

## 22. Stream privacy block-outs — verify app-ids on real hardware

`niri-settings.nix` now blocks these out of screencasts (`block-out-from =
"screencast"`): 1Password, Signal, Discord, Ferdium, Thunderbird, the Proton
Bridge window, gnome-keyring unlock prompts, and DMS's notification
popups/center + polkit prompt (layer rules). The DMS layer namespaces and the
Bridge's `ch.proton.bridge-gui` app-id were verified against pinned sources;
the Electron/Mozilla app-ids could NOT be — Electron picks its own id at
runtime, so those rules are case-insensitive suffix regexes that need one
real-hardware check:

1. [ ] With the apps open, run `niri msg windows` and confirm each of
   1Password / Signal / Discord / Ferdium / Thunderbird reports an app-id
   the rules match (`1password$`, `signal$`, `discord$`, `ferdium$`,
   `thunderbird$`, all case-insensitive). Trigger a keyring unlock (e.g.
   first Bridge start after a fresh login) and check the prompt's app-id
   against `gcr.*prompt`. Fix any regex that misses in
   `niri-settings.nix` and note it here.
2. [ ] Live test: start a monitor screencast (OBS, or a Discord share) and
   confirm each blocked window renders as black/blank in the *cast* while
   staying visible on the physical screen — including a notification popup
   (send yourself a Signal/Discord message mid-cast).
3. [ ] Remember the accepted trade-off: normal screenshots still capture
   these windows, and a third-party screenshot tool's frozen fullscreen
   overlay could briefly leak them into an active cast — mid-stream, prefer
   niri's built-in screenshot (`Print` binds).

## 23. Qt platform theme (qt5ct/qt6ct) — verify after the next switch

`qt.platformTheme = "qt5ct"` in `configuration.nix` exists to make DMS's
"apply colours to Qt" work; the trade-off it accepts is a Qt theming change
in the other sessions. Both halves want confirming on real hardware — see
`DECISIONS.md` for why each is expected.

1. [x] In niri, press DMS's **apply colours to Qt** button again. It should
   no longer report `failed to apply Qt colors`, and
   `~/.config/qt6ct/qt6ct.conf` should gain `custom_palette=true` plus a
   `color_scheme_path` pointing at `~/.config/qt6ct/colors/matugen.conf`
   (see §24 — before the `qt.sh` patch this pointed at `DankMatugen.colors`,
   which is why the palette never applied).
2. [x] Open a Qt app under niri (`qt6ct` itself will do) and confirm it
   picks up the matugen palette rather than the default grey.
3. [ ] Log into the **Plasma** session once and look at a Qt dialog. The
   expectation is that Breeze's palette is displaced by qt6ct's — that is
   the accepted cost, not a bug. If it is worse than expected, deleting the
   `qt` block in `configuration.nix` reverts it on the next rebuild.

## 24. DMS `qt.sh` patch — confirm, then file upstream

`modules/nixos/desktop-niri.nix` patched two bugs in DMS's
`scripts/qt.sh` at build time (full reasoning in `DECISIONS.md`). Both were
confirmed on the hardware: the palette renders in Qt apps, and it survives
a full logout/login (2026-09-08) — DMS regenerates its matugen output at
session start and leaves `color_scheme_path` alone. Upstream fixed the
literal-`\n` bug itself in Dux 2.0 (its #3457), so since #214 only the
`color_scheme_path` substitution remains. That one is still unreported
upstream; only the filing below is left.

1. [x] After the next switch, press **apply colours to Qt** and check that
   `~/.config/qt6ct/qt6ct.conf` and `~/.config/qt5ct/qt5ct.conf` each point
   `color_scheme_path` at their *own* `colors/matugen.conf`.
2. [x] Open a Qt app and confirm the matugen palette actually renders. This
   is the step that has never once passed on this host.
3. [ ] File the upstream issue against `duxlabs-dev/dux-shell` (formerly
   `AvengeMedia/DankMaterialShell`) — draft at `~/dms-qt-issue-draft.md`,
   unsent. Trim it to the `color_scheme_path` bug first: upstream fixed the
   literal-`\n` one itself in 2.0 (its issue #3457).
4. [ ] Once upstream fixes it, delete the `package` override in
   `desktop-niri.nix`. It is `--replace-fail`-anchored, so a rebuild will
   fail loudly rather than silently no-op if upstream edits that line
   first — that failure is the signal to remove the shim, not to repair it.
   Issue #110 records the exact failure text and the three cases it can be.

## 25. Named workspace `Mail` + login placement — verify on real hardware

`niri-settings.nix` now declares a named workspace `Mail` homed to the left
monitor, spawns Thunderbird and TickTick at login, and routes both with window
rules (Thunderbird → `Mail` always; TickTick → right monitor, at-startup only).
The Mozilla/Electron app-ids could not be verified from source — same
limitation as §22 — and TickTick's placement additionally assumes the right
monitor has exactly one workspace at login, which stops being true the day a
named workspace is homed there.

1. [ ] With both apps open, run `niri msg windows` and confirm the app-ids
   match `(?i)thunderbird$` and `(?i)ticktick$`. Fix any regex that misses in
   `niri-settings.nix` and note it here.
2. [ ] Log out and back in. Thunderbird should land on `Mail` (left monitor,
   its first workspace) *without* taking focus; TickTick on the right
   monitor's first workspace.
3. [ ] Mid-session, launch Thunderbird by hand: it should still go to `Mail`,
   focused this time. Launch TickTick by hand: it should open on the current
   workspace, not jump to the right monitor.
4. [ ] Unplug and replug the left monitor with `Mail` empty. It should come
   back to the left monitor rather than staying on whichever monitor adopted
   it — that is the named-workspace behaviour the whole design leans on.
5. [ ] Optional, cosmetic: DMS shows workspace *names* only with Settings →
   Workspaces → "Workspace Names" on (off in the `dux-state`
   checkpoint), or by giving `Mail` an icon under "Named Workspace
   Icons" — that card only appears once niri reports a named workspace. If
   either is turned on, capture it with `dms-settings-snapshot`.

## 26. Kali VM for class — first use

Added `modules/nixos/virt-manager.nix` (libvirtd + qemu_kvm + virt-manager,
imported in `configuration.nix`) so a Kali guest can run under KVM instead of
needing a second machine. Nothing in it downloads or configures Kali itself —
that's the interactive part below. OpenVPN is *not* set up on the host at
all: the plan is to run the OpenVPN client inside the Kali guest (it ships
with `openvpn` already), which only needs the guest to reach the internet —
libvirt's default NAT network (created automatically once `libvirtd` is
enabled) covers that with no extra host config.

1. [ ] `nixos-rebuild switch --flake .#pegasus`, then log out/in (or reboot)
       so the `libvirtd` group membership actually takes effect for `z` —
       group changes need a fresh login session, same trap as `docker`.
2. [ ] Confirm access without `sudo`: `virsh -c qemu:///system list --all`
       should run cleanly (no polkit prompt/permission error), and
       `virsh net-list --all` should show `default` as `active`/`autostart`
       — a fresh libvirtd occasionally needs a one-time
       `virsh net-start default && virsh net-autostart default` before the
       guest has any network at all. Catching that here beats debugging it
       from inside the Kali installer in step 4.
3. [ ] Download the Kali ISO (installer or live) from kali.org and create the
       VM in virt-manager: File → New Virtual Machine → point at the ISO. UEFI
       vs. BIOS and the disk size are whatever the class asks for; nothing
       here dictates it.
4. [ ] Inside the installed guest, verify it has a normal internet route
       (`ping -c1 1.1.1.1`), then bring in the class's `.ovpn` profile and
       any auth files and run `sudo openvpn --config class.ovpn` (or import
       it into NetworkManager's OpenVPN plugin, already present on Kali, for
       a GUI toggle instead of a foreground terminal command).
5. [ ] If the class's VPN concentrator instead requires the VM to appear as
       its own device on the LAN (rather than NAT'd behind pegasus's IP),
       that needs a bridged libvirt network instead of the default NAT
       one — not set up here since it wasn't asked for; revisit only if the
       NAT setup actually fails for that reason.

## 27. LTS kernel + `nixpkgs-apps` — verify after the next switch

The kernel moves from 7.1.9 to the 6.18 LTS, and four apps now come from
`nixpkgs-apps` (see `DECISIONS.md`: "Kernel → the release LTS" and "Desktop
apps from `nixpkgs-apps`"). Both were validated by eval only. The same switch
is also the first build of Claude Desktop 2.31226.1 (#171): its `.deb` host
was outside the authoring session's network, so nothing has fetched it yet.
The 7.1.9 generation stays in the systemd-boot menu as the rollback until the
next garbage collection.

1. [x] Switch from another host or a TTY (decision 4 in `DECISIONS.md`), then
   **reboot** — a kernel change only takes effect on boot.
2. [x] `uname -r` shows `6.18.x`.
3. [x] `nvidia-smi` shows the 4070 on driver 595.71.05, and the niri Wayland
   session logs in.
4. [x] Scheduler: `cat /sys/kernel/sched_ext/state` shows `disabled` and
   `systemctl status scx` is inactive, i.e. EEVDF (same as §3).
5. [x] One Proton title launches and plays for a few minutes.
6. [x] Bambu Studio (now 02.08): the Prepare/Preview build plate renders
   rather than going blank — that is the NVIDIA GL workaround still working.
   Separately, the toolbar and tooltips strobe on hover. That predates this
   change: it happens on 02.05 too, under `GDK_BACKEND=x11` too, and on the
   7.1.9 generation too. Deferred to #177 (suspect: the workaround's zink path).
7. [x] OrcaSlicer (now 2.4.2). The stock Bambu network plugin Orca downloads
   into `~/.config/OrcaSlicer/plugins/` makes every later launch abort
   (`free(): invalid size`), so keep it out until the open-source replacement
   lands: `mv ~/.config/OrcaSlicer/plugins ~/.config/OrcaSlicer/plugins.stock-crashes`,
   and dismiss the "Bambu Network Plug-in Required" dialog (✕) on each start
   rather than letting it download again. Launched normally (the wrapper sets
   `WEBKIT_DISABLE_DMABUF_RENDERER`), check: the Home page and Setup Wizard
   render rather than black, the 3D viewport renders, the Device/Project pages
   and preset dialogs open — and it **survives a second launch**. Without the
   plugin, Orca can slice but cannot reach Bambu printers or Bambuddy.
   Passed with `plugins/` moved aside, second launch included.
8. [x] ferdium and ticktick open (same versions, rebuilt against unstable).
9. [x] Claude Desktop (now 2.31226.1, up from 1.34493.1) launches, and its MCP
   servers start — Settings → Developer lists them as running. A 1.x → 2.x
   jump is where an MCP config-format change would show up. Pegasus had no MCP
   servers configured; a throwaway `npx` filesystem server came up running,
   which exercises the FHS wrapper's `npx` path.
10. [ ] If anything above fails: boot the previous generation from the
    systemd-boot menu, note here what broke, and leave the PR's fix to a
    config session rather than patching on the host.

## 29. OrcaSlicer on open-bamboo-networking — verify after the next switch

`home.nix` links open-bamboo-networking (OBN) into `~/.config/OrcaSlicer/plugins/`
and points `OrcaSlicer.conf` at it (`DECISIONS.md`: "OrcaSlicer's network
plugin → open-bamboo-networking"). The activation step only edits an existing
`OrcaSlicer.conf`, and Orca rewrites that file when it exits, so quit Orca
before switching.

1. [x] Quit OrcaSlicer. Move aside anything left in `plugins/` from the stock
       plugin, or Home Manager refuses to replace `libBambuSource.so`:
       `mv ~/.config/OrcaSlicer/plugins ~/.config/OrcaSlicer/plugins.stock-$(date +%F)`
       (§27 step 7 may already have done this).
2. [x] Switch. `ls -l ~/.config/OrcaSlicer/plugins/` shows three links into
       the store, and
       `jq '.app | {installed_networking, network_plugin_version, update_network_plugin}' ~/.config/OrcaSlicer/OrcaSlicer.conf`
       shows `"true"`, `"02.03.00.99"`, `"false"`.
3. [x] Launch Orca from a terminal. stderr shows
       `[obn] Loaded Open Bamboo Networking plugin, version v2.2.0`, there is
       no "Bambu Network Plug-in Required" dialog, and it **survives a second
       launch**.
4. [x] Device tab: add a printer by IP and access code and confirm it
       connects. A Bambuddy virtual printer also needs Bambuddy's CA in
       Orca's `printer.cer` (§#166).

## 30. nix-daemon build limits + oomd — verify during a big build

`modules/nixos/performance.nix` now runs nix-daemon builds at `batch` CPU
priority with `MemoryHigh=40G`, `max-jobs = 4`, `cores = 8`, and turns oomd on
for the user slices (it previously watched nothing). Evaluated only, never
switched; reasoning in DECISIONS.md (nix-daemon build limits).

Steps 1–3 verified after the switch (2026-10-12): values exactly as listed,
and `oomctl` monitors `/user.slice` and its descendants (`app.slice`,
`background.slice`, `session.slice`) at 80% / 30 s, with no system or root
slice and no swap-monitored cgroups.

1. [x] After the switch, confirm the unit picked it up:
   `systemctl show nix-daemon -p MemoryHigh -p CPUSchedulingPolicy -p IOSchedulingClass`
   → `MemoryHigh=42949672960`, `CPUSchedulingPolicy=3` (batch),
   `IOSchedulingClass=3` (idle).
2. [x] `nix config show | grep -E '^(max-jobs|cores) '` → `4` / `8`.
3. [x] `oomctl` lists `user.slice` (and the user manager's slices) under
   monitored memory-pressure cgroups, and does **not** list `system.slice`
   or `-.slice`.
4. [ ] Force a big local build (e.g. `nix build --rebuild` of Bambu Studio
   or OrcaSlicer, or the next `nixos-rebuild switch` that compiles one). While
   it runs: the desktop, video playback and a game stay responsive;
   `pid=$(pgrep -n cc1plus) && chrt -p "$pid"` reports `SCHED_BATCH`;
   `pgrep -c cc1plus` stays at or under ~32.
5. [ ] During that build, watch `systemctl status nix-daemon` (the `Memory:`
   line) and `cat /sys/fs/cgroup/system.slice/nix-daemon.service/memory.events`.
   A rising `high` count is the throttle working; the build should finish,
   just slower. If it crawls for long stretches, lower `cores` before
   raising `MemoryHigh`.
6. [ ] Run a game during a build. Check whether the build keeps moving at
   about half speed and the game holds its frame rate. If the game stutters,
   switch to the root-level idle slice described in the DECISIONS entry and
   record the result here.

## #166 Bambuddy's CA in OrcaSlicer's `printer.cer`

`home.nix` wraps the cached `pkgsApps.orca-slicer`: `bin/orca-slicer` runs it
under `bwrap`, which bind-mounts a copy of `printer.cer` with
`certs/bambuddy-vp-ca.crt` appended over the package's own. Without it,
connecting to a Bambuddy virtual printer fails with `code=-1`. Until
#286, `flake.nix`'s `withBambuddyCa` appended
the CA inside the package instead, which compiled Orca locally on every bump.
Steps 1–2 verified that version; 3–5 re-verify the wrapper.

1. [x] Switch, then check the last entry is `CN=Virtual Printer CA …` with the
       fingerprint Bambuddy shows (old in-package append).
2. [x] Connect OrcaSlicer to a virtual printer and confirm it no longer fails
       with `code=-1`. This goes through open-bamboo-networking (§29), which
       checks the printer against this same `printer.cer`.
3. [x] Switch. The patched file is visible only inside the wrapper's
       namespace, so check it there:
       ```sh
       w=$(readlink -f "$(which orca-slicer)")
       read -r bw patched cer < <(awk '/^exec/ { gsub(/"/, ""); print $2, $7, $8 }' "$w")
       "$bw" --dev-bind / / --ro-bind "$patched" "$cer" -- sh -c \
         'while openssl x509 -noout -subject -sha256 -fingerprint; do :; done < "$1"' _ "$cer"
       ```
       The loop ends with `Could not find certificate from <stdin>`; that
       is end of file, not an error.
4. [x] Repeat step 2 through the wrapper.
5. [x] Spot-check things Orca spawns, which now start inside the same mount
       namespace: open a file dialog, and a link that goes through
       `xdg-open` (e.g. Help → a wiki link). Both should behave as before.

Verified on pegasus with VP-queue (queue mode, .97): OBN logs `insecure=0`
and `mqtt connect callback rc=0 (accepted)`. Test with a queue- or
archive-mode VP: a proxy-mode VP announces the real printer's serial, so Orca
treats the two as one device and connects to the printer directly.
The bwrap wrapper was verified on pegasus on 2026-12-02: 6 certs inside the
namespace, ending with Bambuddy's CA (`DC:D0:0A:…:5A:5A`), and Orca
connects to the virtual printer. File dialogs and `xdg-open` links work as
before.

## #186 HushMic — verify after the next switch

`modules/nixos/hushmic.nix` runs `hushmic --tray` as a user unit. It adds a
"HushMic" PipeWire source, and apps that should get the cleaned voice pick it
as their input. The first switch compiles HushMic locally (Rust, a few
minutes). Rationale: DECISIONS.md, "HushMic as the noise-suppressed mic".

1. [x] Start it, then check it is running and the tray icon shows up in
       DMS. A switch does not start a new user unit; it starts by itself
       from the next login on.
       ```sh
       systemctl --user start hushmic
       systemctl --user status hushmic
       hushmic status
       ```
2. [ ] Pick the real microphone in the tray menu. Then use **Test my mic** to
       record a sample and compare the raw and cleaned playback.
3. [x] Select **HushMic** as the input in Discord (or another app) and
       confirm the other side hears the cleaned voice.
4. [ ] Leave the tray's **Start on login** off. The unit already starts
       HushMic at login, and a second instance would lose the
       single-instance lock. If `~/.config/autostart/hushmic.desktop` exists,
       run `hushmic config set autostart false`.

Verified on pegasus, 2026-10-14: after a manual `start` the unit is active and
the tray icon shows in DMS. On a Discord call with HushMic as the input, the
other side could not hear the keyboard. At first the voice came through
quiet: the mic's input volume was low, and the default strength (100 dB)
damped speech too. Both were fixed from the tray. These settings are runtime
state, not Nix: HushMic keeps the strength per mic in
`~/.config/hushmic/config.toml`, and WirePlumber remembers the input volume.

## #193 Exposed apps on the fast lane — owner steps and first switch

Vivaldi, Chrome, Discord, Slack, Signal and Zoom now come from `nixpkgs-apps`,
and `.github/workflows/update-apps.yml` bumps the app inputs twice a week.
Rationale: DECISIONS.md, "Exposed apps on the fast lane".

1. [ ] In the repo's Settings → Actions → General, turn on "Allow GitHub
       Actions to create and approve pull requests". Without it the
       workflow can't open its bump PR.
2. [ ] Optional: add a fine-grained PAT (contents + pull requests, this repo
       only) as the `APP_BUMP_TOKEN` secret. Bump PRs opened with the default
       token don't trigger `nix-check.yml`. The workflow runs the same evals
       itself, but `flake-check` never reports on the PR.
3. [ ] Start one run by hand (Actions → "Bump app inputs" → Run workflow) and
       confirm it opens a `[pegasus] Bump app inputs` PR, or none if nothing
       moved.
4. [ ] Switch pegasus (`npullnrs`), then open Vivaldi, Chrome, Discord,
       Slack, Signal and Zoom. A newer app over the system's NVIDIA userspace
       is the first suspect if one fails to render.

## #214 Dux Shell 2.0 — verify after the first switch

The first launch of Dux 2.0 moves `DankMaterialShell/` to `dms/` under
config, state, cache and data. If a file differs between the two, the merge
is only partial and nothing but the journal says so. The `dms` unit also
becomes `Type=notify`. Reasoning in `DECISIONS.md` (DankMaterialShell → Dux
Shell entry).

1. [x] Switch, then log out and back into niri. Bar, wallpaper (per monitor,
   light/dark) and pinned apps should look as they did before.
2. [x] `ls -la ~/.config ~/.local/state ~/.cache ~/.local/share | grep -i -e dms -e DankMaterialShell`.
   Each `DankMaterialShell` should be a symlink to `dms`. A real
   `DankMaterialShell` dir next to `dms/` means the merge stopped partway.
   Compare the two, keep the right files in `dms/`, then remove the legacy
   dir and run `dms` once so it can create the symlink.
3. [x] `journalctl --user -u dms -b | grep -i -e migrat -e 'dms dir'` shows no
   migration warnings, and `systemctl --user status dms` shows it active
   (it should not be stuck in "activating" now that it is `Type=notify`).
4. [x] The four plugins still load: `dankLauncherKeys`, `dcalUpcoming`,
   `dmsThemeSync`, `qcalCalendar`. Dux 2.0 keeps compatibility shims for
   the old `Dank*` widget names but logs a deprecation error for each, so
   `journalctl --user -u dms -b | grep -i deprecat` shows which plugins
   are on borrowed time.
5. [x] `dms-settings-diff all` shows no unexpected drift against the
   checkpoints.
6. [x] Press **apply colours to Qt** and confirm a Qt app still renders the
   matugen palette (§24.1–2).

Dux Files arrives in the same switch (`modules/nixos/dux-files.nix`):

7. [x] `systemctl --user status dfiles` is active, and `dfiles show` brings
   up a window at once. `dfiles ipc devices.list` lists the drives (udisks2)
   and `dfiles ipc network.mounts` answers without an error (gvfs).
8. [x] From a Dux Files window, double-click a text file and a PDF, and use
   "Open terminal here". All three must launch. This is the check for the
   daemon's PATH (DECISIONS.md, Dux Files entry).
9. [x] `xdg-mime query default inode/directory` prints
   `dev.duxlabs.files.desktop`, and `xdg-mime query default application/zip`
   prints `org.kde.ark.desktop`.
10. [x] "Show in folder" goes to Dux Files: from Vivaldi's downloads list, or
    `dfiles ipc system.fileManager.get` reports it owns the name. If it
    reports queued behind Nautilus, check for a leftover Nautilus process
    from before the switch and log out and back in.
11. [x] An open/save dialog (Ctrl+O in any GTK app) is still Nautilus's and
    still works. The portal was deliberately left alone.

All eleven verified on pegasus after the first switch (2026-10-21): both
dirs migrated cleanly to symlinks, no migration warnings, `dms.service`
active as `Type=notify`. For step 4, `dcalUpcoming` and `dmsThemeSync`
still use `DankIcon`/`DankListView` in their bar widgets, and
`dankLauncherKeys` only in its settings page; `qcalCalendar` is clean.
They work through the shims for now. The step 5 diff was 2.0's settings
rewrite (`configVersion` 16 → 42) plus checkpoint drift from before the
upgrade; nothing was lost.

12. [x] `dms-settings-snapshot all` and commit the refreshed
    `hosts/pegasus/dms-*.json`, so a rebuilt host is seeded with 2.0-format
    settings.
13. [ ] Move `dcalUpcoming` and `dmsThemeSync` (and `dankLauncherKeys`'s
    settings page) to `qs.DCommon.Widgets` and the `D*` names
    (`DankIcon` → `DIcon`, `DankListView` → `DListView`) before upstream
    removes the shims.

## #226 Dux checkpoints in private `dux-state` — fresh-host bootstrap

The current pegasus needs nothing: `~/dux-state` is cloned, and its first
commit is the live state as of 2026-10-25. These steps are for a
rebuild-from-scratch.

1. [ ] Clone the private repo before Dux first starts. Home Manager's
   activation (`home-manager-z.service`) runs at boot, before any login,
   so on a fresh install: log in on a TTY, clone, then re-run the seed with
   `sudo systemctl restart home-manager-z.service`, all before the first
   graphical login. `gh` may not be installed yet; either
   `nix shell nixpkgs#gh -c sh -c 'gh auth login && gh repo clone zjones-xyz/dux-state ~/dux-state'`
   or, with an SSH key GitHub knows,
   `git clone git@github.com:zjones-xyz/dux-state.git ~/dux-state`.
   If Dux started first, step 2's fallback applies.
2. [ ] After the switch, Dux comes up with the checkpointed bar, theme,
   wallpaper and pinned apps rather than its defaults. If it doesn't, check
   that `~/dux-state/hosts/pegasus/*.json` exist. The seed only fills in
   files that are missing, so remove the live ones (or use
   `FORCE=1 dms-settings-restore all`) and then
   `systemctl --user restart dms.service`.

## #225 Monitor Speakers (L/R) — first switch and degradation tests

A switch doesn't restart the user's audio daemons. Steps 2–3 interrupt
playback for a second or two.

1. [ ] `sudo nixos-rebuild switch --flake .#pegasus`
2. [ ] `systemctl --user restart pipewire pipewire-pulse wireplumber`
3. [ ] `wpctl status` lists a sink per monitor under Sinks (AD104 … HDMI,
   HDMI 2, HDMI 3, HDMI 4). The three Monitor Speakers outputs are under
   **Filters**, by node name: `monitor_speakers_lr`, `_lr_fill` and `_lcr`,
   each followed by one `output.…` stream per monitor it feeds (two, three,
   three).
   `pactl list cards | grep 'Active Profile'` shows `output:hdmi-all` for
   the AD104. If it shows a single-HDMI profile instead, a stored profile is
   overriding it (DECISIONS.md, monitor speakers). Remove the AD104's line
   from `~/.local/state/wireplumber/default-profile`, then
   `systemctl --user restart wireplumber`.
4. [ ] Pick **Monitor Speakers (L/R)** in Dux's output menu.
   `pw-play` a left/right test file, or use `speaker-test -D pipewire -c 2 -t wav`.
   "Front Left" plays from both speakers of the left Dell only, and
   "Front Right" from the right Dell only.
5. [ ] Turn the **left** Dell off at its power button, with audio playing.
   The right Dell keeps playing. Turn it back on, and the left resumes
   within a few seconds with nothing touched.
6. [ ] Repeat step 5 for the **right** Dell.
7. [ ] Repeat steps 5–6 with an input switch instead of power-off.
8. [ ] Turn both Dells off, then turn them on in the *opposite* order
   (right first). Check that left/right didn't swap. If either side stays
   silent or the sides are swapped, run
   `systemctl --user restart wireplumber` and tell Claude. That is the
   known gap in DECISIONS.md, and it would justify the re-matching hook.
9. [ ] Centre trial (after steps 1–2). Match the LG output's volume to
   the Dells'. Slots move, so find the LG by
   name, not by "HDMI n":
   `pw-dump | jq '.[] | select(.info.props["node.nick"]=="LG HDR 4K") | .id'`
   → `wpctl set-volume <id> 0.79`.
10. [ ] Compare **Monitor Speakers (L/R + centre fill)** and
    **Monitor Speakers (3.0 L/C/R)**, with both music and a 5.1 film in
    Jellyfin. 3.0 is hidden in Dux (step 12). Unhide it under Settings →
    Audio → Hidden, or select it with `wpctl set-default` and the id shown
    beside `monitor_speakers_lcr` under Filters in `wpctl status`.
    With 3.0, `speaker-test -D pipewire -c 3 -t wav` puts "Front Center" on
    the LG alone. Also check a mono source, such as a call or
    `speaker-test -D pipewire -c 1 -t wav`: it should play on all three
    monitors, not only the LG.
11. [x] Pick one. Both kept for now, for experimenting (2026-10-25). If 3.0
    is ever dropped, the FC upmix goes with it.
12. [x] Hide the four raw HDMI outputs in Dux Settings → Audio. Done
    2026-10-25 through the UI. A hand edit to `session.json` before that
    didn't take, because Dux doesn't reload the file. **3.0 L/C/R** was
    hidden in the same pass, so Dux shows "Hidden (5)". Unhide it there if
    that wasn't intended.
13. [ ] After any change to the hidden list, run `dms-settings-snapshot`
    and commit in `~/dux-state` (the private repo, #226), so a fresh seed
    matches.

## #245 Bump cache check — first run

`update-apps.yml` now dry-runs every host before and after the bump and builds
fixed-output derivations with new uncached outputs (docs/NIXPKGS-APPS.md
§ Bumps). It had never run in Actions when it merged.

1. [x] Merge #242 first, so the first run's bump PR doesn't conflict with
       it on `flake.lock`. Done: #242 merged 2026-11-08.
2. [ ] Start one run by hand (Actions → "Bump app inputs" → Run workflow).
       Check that "Uncached before bump" and "Uncached after bump" finish
       well inside the 60-minute limit, and note how many fixed-output
       derivations the after step builds.
3. [ ] Read the bump PR's "⚠ Newly built locally" list, if any, against
       hydra.nixos.org before switching.

## #244 Prebuild — first run on the hardware

`modules/nixos/prebuild.nix` builds the bump PR and `main` in the background
(docs/PREBUILD.md). Its limits and notifications were only tested with stubs.

1. [x] Before switching: if `bump-app-inputs` on origin still points at an
       already-merged bump, delete it, or the first run builds that old
       commit and reports on a closed PR. Then turn on "Automatically delete
       head branches" (repo Settings → General) so merged branches go away.
       Done 2026-11-09: branch deleted, auto-delete on.
2. [ ] Switch. The switch starts a first run within about 10 minutes
       (`RandomizedDelaySec`); follow it with
       `journalctl -fu prebuild`, or start one with `prebuild now -f`.
       `prebuild status` should then show each branch as built or failed.
3. [ ] Confirm the run is in its own cgroup: while it builds,
       `systemd-cgls /prebuild.slice` shows the compilers, not
       `nix-daemon.service`.
4. [ ] Confirm the caps: `systemctl show prebuild -p MemoryHigh -p MemoryMax
       -p MemorySwapMax -p OOMPolicy` reads `infinity`, `17179869184`,
       `2147483648` (bytes: 16G, 2G) and `continue`, and `oomctl` does
       not list `prebuild.service`. (`MemoryHigh` was 12G until #260.)
5. [ ] Confirm a desktop notification reaches the Dux session ("pegasus
       prebuild ready" or "failed") while you're logged in.
6. [ ] If a build hits the 16G cap (Bambu Studio or codex), the
       log shows "OOM at 2 jobs x 4 cores" and a 1 × 2 retry. Only if that is
       killed too do you get one "out of memory" notification. Either way
       `systemctl status prebuild` must not say `oom-kill`.
7. [ ] Run `nrs` once while a prebuild is running: the switch must not
       restart the prebuild or wait for it to finish (`restartIfChanged =
       false`). It can still wait on a derivation both are building at that
       moment; that's the lock wait in docs/PREBUILD.md, not this.

## #260 Prebuild — memory stall counts as an OOM

The prebuild no longer sets `MemoryHigh`, and a watchdog stops a build that
stalls on memory (docs/PREBUILD.md). Tested only with a stub `nix` and a
fake `memory.pressure`.

1. [ ] After the switch, if a prebuild from before it is still running
       (`restartIfChanged = false` keeps it), it still has the old 12G
       `MemoryHigh`: `prebuild stop`, then `prebuild now -f`.
2. [ ] Check `systemctl show prebuild -p MemoryHigh` reads `infinity`.
3. [ ] On the next big build (codex until #252 lands, Bambu
       Studio), watch
       `cat /sys/fs/cgroup/prebuild.slice/prebuild.service/memory.pressure`.
       Then read the log, `/var/lib/prebuild/<branch>.log`. It should end
       in one of three ways: built, "OOM at 2 jobs x 4 cores", or "memory
       stall at 2 jobs x 4 cores", each of the last two followed by a 1 × 2
       retry. It must not sit at 16G for hours.
4. [ ] If a healthy build is ever stopped as a "memory stall", note the
       "full" `avg300` it showed and raise `memoryStall.percent` above it.

## #289 OrcaSlicer plugin under its series name — verify after the switch

Orca 2.5 keys the network plugin by its series, so `home.nix` now links
OBN as `libbambu_networking_02.03.00.so` and sets the conf to `02.03.00`
(`DECISIONS.md`: "OrcaSlicer 2.5.3 (#278)").

1. [ ] Quit OrcaSlicer, then switch.
2. [ ] `ls -l ~/.config/OrcaSlicer/plugins/` shows `libbambu_networking_02.03.00.so`,
       `libBambuSource.so` and `liblive555.so` as links into the store, and no
       `libbambu_networking_02.03.00.99.so`.
3. [ ] `jq -r .app.network_plugin_version ~/.config/OrcaSlicer/OrcaSlicer.conf`
       prints `02.03.00`.
4. [ ] Launch Orca, then quit it and repeat steps 2–3. Nothing has been
       renamed and the version is unchanged.
5. [ ] Print once to the Bambuddy virtual printer. Close the print dialog
       first and reopen it, to recheck the #278 fix.

## #235 Ferdium + Claude Desktop at login — verify after the next switch

Both now start with the niri session. Ferdium shares TickTick's at-startup
rule (right monitor) and Claude Desktop has its own (centre monitor). Claude
Desktop's app-id is already verified; Ferdium's is the unverified
`(?i)ferdium$` from §22.

1. [ ] With Ferdium open, check `niri msg windows`: its app-id should match
   `(?i)ferdium$`. Fix the regex in `niri-settings.nix` if it doesn't (the
   §22 block-out uses the same one).
2. [ ] Log out and back in. Ferdium should open on the right monitor and
   Claude Desktop on the centre one, neither of them focused.
3. [ ] Mid-session, quit and relaunch each by hand. Each should open on the
   current workspace, focused.

## #280 NixOS 26.11 — after the next switch

pegasus has run 26.11 since 2026-12-12. Its driver checks are §21 steps 5–6.

1. [ ] `systemctl status system76-scheduler` says the unit is gone. The first
   26.11 switch started it through the COSMIC module. Log out and back in, or
   reboot, so desktop processes lose the priorities it set.
2. [ ] §30's build check still passes: during a build,
   `pid=$(pgrep -n cc1plus) && chrt -p "$pid"` reports `SCHED_BATCH`.
3. [ ] Reboot after the switch that brings driver 620.85.02 (from 620.73.04),
   before judging NVIDIA apps: `cat /proc/driver/nvidia/version` shows it.
4. [ ] IPv6 still works with the eval sandbox's filter loaded: `ping -6 -c3`
   to the router's `fe80::…%<nic>` address answers. Skip if the LAN has none.

## #305 Eval sandbox — prove the isolation before any client data goes in

Why it's built this way: `DECISIONS.md`, "Eval sandbox". `evalbox help` lists
the commands. Use neutral task names: shell history is backed up.

Not tested before merge, because CI has no KVM: cloud-hypervisor itself, the
systemd hardening on the three services, btrfs, and everything on the Mac and
phone. The guest, `evalbox`, proxies and filter were tested under emulation.

**Setup**

1. [ ] Switch pegasus, then serenity.
2. [ ] `systemctl status evalbox-net` is active, and
   `sudo btrfs subvolume show /var/lib/eval-sandbox` succeeds. If it isn't a
   subvolume, stop: client data would land in btrbk's snapshots.
3. [ ] `evalbox new probe` ends with "is running in slot 1".

**Isolation** — run in `evalbox shell probe`. Every one of these must fail.

4. [ ] `curl --noproxy '*' -m5 http://10.213.0.1:11434` (Ollama) and
   `ssh -o ConnectTimeout=5 10.213.0.1` (pegasus).
5. [ ] The same `ssh` to pegasus's LAN address, its tailnet address, and
   another LAN host.
6. [ ] `sudo ip route add default via 10.213.0.1 onlink dev <nic>`, then
   `curl --noproxy '*' -m5 https://1.1.1.1` and step 5 again.
7. [ ] `curl -m5 https://example.com` returns 403 from Squid. After
   `evalbox allow probe example.com` on pegasus it works.

**Model access**

8. [ ] Create a spend-capped key with the client's provider, then
   `evalbox provider add <id> --kind openai|anthropic|google --url <base URL>`.
   `<id>` is the provider's name in opencode's config. The key is prompted for.
9. [ ] In the VM, `opencode run "say hi"` answers, and
   `sudo grep -rl <first 12 characters of the key> /task /etc /run` finds
   nothing except the VM's journal, which logs that very command.

**Attach**

10. [ ] `herdr --remote eval-probe` from pegasus and from serenity. Start
    something slow, close the window, reopen: it's still running.
11. [ ] Phone: SSH to pegasus, then `evalbox attach probe`.
12. [ ] `evalbox code probe` on pegasus and on serenity. On serenity this uses
    Opera, where the browser flags are untested. In the page's developer
    console, `fetch('http://127.0.0.1:11434', {mode: 'no-cors'})` must fail.
    If it succeeds, don't use that browser for this. Then open a Markdown
    file and its preview (Ctrl+Shift+V), which loads from `vscode-cdn.net`.
13. [ ] `evalbox code probe --desktop`: opens `~/work`, and shows no GitHub
    account.

**Work**

14. [ ] `evalbox template add <name> <directory>`, read its report, then
    `evalbox new <task> --template <name>`.
15. [ ] `evalbox load <task>` with a private repo. The printed SHA matches the
    git host.
16. [ ] Build it (`evalbox allow <task> npm dockerhub debian`, or whichever
    presets it needs), including a `docker build`.
17. [ ] `evalbox export <task>`, open the zip on serenity. Then
    `evalbox reset <task>`: same SHAs, and the edits are gone.
18. [ ] After the next hourly btrbk run, the newest `@` snapshot has an empty
    `var/lib/eval-sandbox`.
19. [ ] `evalbox destroy probe`.

## #303 Spinner — logs and Steam depot: one-off setup before the switch

Do these in a real terminal (Claude Desktop sessions have no root), **before**
switching to this PR. Spinner is `h-P2NJ`, currently mounted by the desktop at
`/run/media/z/spinner` with the top level (`subvolid=5`) showing.

1. [ ] Make a keyfile on the root and enrol it. The passphrase stays as slot 0.
       ```
       sudo install -d -m 0700 /etc/secrets
       sudo dd if=/dev/urandom of=/etc/secrets/spinner.key bs=64 count=1
       sudo chmod 0400 /etc/secrets/spinner.key
       sudo cryptsetup luksAddKey /dev/disk/by-uuid/c0396944-0704-43c2-aa01-e718145ff2cc /etc/secrets/spinner.key
       ```
2. [ ] Create the subvolumes on the mounted top level.
       ```
       sudo btrfs subvolume create /run/media/z/spinner/@logs
       sudo btrfs subvolume create /run/media/z/spinner/@steam
       sudo chown z:users /run/media/z/spinner/@steam
       ```
3. [ ] Copy the current logs across so history carries over.
       ```
       sudo rsync -aHAX /var/log/ /run/media/z/spinner/@logs/
       ```
4. [ ] Unmount Spinner from the desktop and close it (the switch reopens it as
       `/dev/mapper/spinner`):
       `udisksctl unmount -b /dev/mapper/luks-c0396944-0704-43c2-aa01-e718145ff2cc`,
       then `sudo cryptsetup close luks-c0396944-0704-43c2-aa01-e718145ff2cc`.
5. [ ] Switch, then **reboot** (a live switch mounts over the busy `/var/log`
       and leaves running daemons writing to the old files).
6. [ ] After the reboot: `findmnt /var/log /mnt/spinner/steam` shows both on
       `/dev/mapper/spinner`, and `journalctl -b | head -1` shows this boot.
       No passphrase prompt other than the root's.
7. [ ] Fallback check, when convenient: unplug Spinner's SATA data cable and
       boot. Boot finishes in about 10 s extra, `/var/log` is the SSD
       directory, and `journalctl --flush` works once the disk is back.
8. [ ] Optional, once happy: free the SSD copy of the old logs. Bind-mount the
       root somewhere (`sudo mount --bind / /mnt/rootview`) and empty
       `/mnt/rootview/var/log`, which the live mount hides.
9. [ ] Steam → Settings → Storage → **+ Add Drive** → *Let me choose another
       location* → `/mnt/spinner/steam`. Select it and choose *Make default*
       so new installs and download staging go there. Leave `/games` listed:
       Cyberpunk 2077 (pinned to 2.50 via its `appmanifest_1091500.acf`)
       lives there and must stay put. Steam keeps the library list in
       `libraryfolders.vdf`, which is why Nix can't declare it.
10. [ ] Install something small to confirm: files appear under
        `/mnt/spinner/steam/steamapps/`, and `/games` is unchanged.
