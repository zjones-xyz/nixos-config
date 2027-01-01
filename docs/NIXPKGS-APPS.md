# The app lane (`nixpkgs-apps`)

The fleet runs on nixos-26.11. Apps that have to move faster than the
release, or that the release doesn't carry at all, come from a second nixpkgs
on nixos-unstable. This page holds the fleet-wide policy. The history of what
moved and why stays in `hosts/pegasus/DECISIONS.md`, where the lane started.

## Policy

- **Apps only.** Desktop or terminal apps are built against the lane, usually
  as `pkgsApps.<name>` (see Wiring for the other routes). The kernel,
  services and everything else stay on `nixpkgs`.
- **Never import modules from it.** Two nixpkgs' module sets collide on
  option definitions. For a newer service binary, set
  `services.<x>.package` instead.
- **One input, not a pin per app.** `nix flake update nixpkgs-apps` moves
  every app on the lane together. An app that has to hold back gets its own
  pin again, as the exception.
- **Leave once the release catches up.** When a stable release ships the
  app at a good enough version, move it back to plain `pkgs.<name>`.

## Wiring

There are two ways in.

**Home Manager (the usual one).** `flake.nix` defines `appsForHm system`. It
instantiates `nixpkgs-apps` for that system, with its own `allowUnfree`,
since a separate instance does not inherit `modules/nixos/common.nix`'s. It
passes the result to Home Manager as `pkgsApps`. Every host config includes
it except the live ISO, which has no Home Manager. `modules/home/common.nix`
takes `pkgsApps` as an argument, so a new host or standalone Home Manager
config that imports it needs `appsForHm` too, or evaluation fails with a
missing argument.

**System level (pegasus only).** `modules/nixos/hushmic.nix` reads
`self.inputs.nixpkgs-apps.legacyPackages` directly, and the `hushmic-nix`
input follows `nixpkgs-apps`. So a bump also rebuilds a NixOS-level package
on pegasus, not only its Home Manager profile. This is one of three
exceptions to the policy above. HushMic is still an app, but its package
reaches the host outside Home Manager, as a system package, and runs as a
systemd user service defined in this repo. It takes no modules from the lane.

The second is `modules/nixos/eval-sandbox`, which puts the lane's opencode and
herdr inside the eval VMs' image, read the same way. The VM's kernel, services
and modules all come from `nixpkgs`. A bump builds a new image, but existing
tasks keep the versions they were created with until `evalbox upgrade`.

The third is gputaskman: its `gputaskman` input follows `nixpkgs-apps` too,
and `hosts/pegasus/configuration.nix` installs it as a system package so
`sudo gputaskman` resolves (sudo doesn't see the Home Manager profile).

## Who uses it

| Scope | Apps | Since |
|---|---|---|
| Every host (`modules/home/common.nix`) | herdr | 2026-10-23, #218 |
| pegasus (`hosts/pegasus/home.nix`) | slicers, browsers, chat apps, ticktick | 2026-10-11/16 |
| pegasus (`hosts/pegasus/home.nix`) | coding agents: codex, copilot, opencode, pi, qwen | 2026-10-24 |
| pegasus (`kimi-cli` flake, following the lane) | Kimi Code | 2026-10-24 |
| pegasus (`hermes-agent` flake, on its own pin `nixpkgs-hermes`) | Hermes Agent: held back, its patchelf patch needs 0.19.2 and unstable reverted to 0.15.2 (#242) | 2026-10-24, pinned 2026-11-08 |
| pegasus (`modules/nixos/hushmic.nix`) | HushMic | 2026-10-14 |
| pegasus (`modules/nixos/eval-sandbox`), inside the VMs | opencode, herdr | 2026-12-24, #305 |
| pegasus (`gputaskman` flake, following the lane; system package) | gputaskman | 2026-11-09 |

On pegasus, "slicers" includes open-bamboo-networking (OrcaSlicer's network
plugin, `pkgsApps.callPackage`) and "chat apps" includes zoom-us. The
pegasus entries in its `DECISIONS.md` ("Desktop apps from `nixpkgs-apps`",
"Exposed apps on the fast lane", "HushMic as the noise-suppressed mic",
"Discord overrides from #290") list
the exact set and the overrides each one carries.

## Bumps

`.github/workflows/update-apps.yml` bumps `nixpkgs-apps` and the other
app-only inputs twice a week and opens an `[all] Bump app inputs` PR.
Merging and switching stay manual.

It also moves Opera, which isn't on the lane. nixpkgs dropped it, and the
`opera-flake` input is unmaintained, so `flake.nix` overrides that flake's
`.deb` with its own `version` and `hash`. Opera's CDN keeps only a handful
of recent builds, so a hand-set pin 404s within weeks.
`.github/scripts/opera-bump.sh` picks the newest version directory on the
CDN that has a Linux `.deb`, never older than the pin, and rewrites both
lines. The PR body says when it moved.

Because herdr is on every host, each bump changes every host's Home Manager
profile, servers and Pis included:

- **Switch the whole fleet after merging.** A host you skip keeps the old
  herdr. The Pis build through memory-alpha, per their `DEPLOY.md`.
- **A break on unstable stalls the whole lane.** The workflow evaluates every
  host before it opens a PR and stops at the first failure. An app in
  `modules/home/common.nix` (today, herdr) that fails to evaluate fails
  every host; a pegasus-only app fails just pegasus. Either way no bump PR
  opens until it's fixed. A failed scheduled run is the signal: hold that
  app back with its own pin, or wait for unstable to fix it.
- **Eval passing isn't enough.** A stale fixed-output hash (opencode's
  `node_modules`, #233) or a build that only fails at compile time (codex,
  #242) evaluates fine. So the workflow also dry-runs every host before and
  after the bump (`.github/scripts/lane-uncached.sh`). Fixed-output
  derivations whose *output* the bump newly leaves off cache.nixos.org are
  built, which fails the run on a hash mismatch. A derivation that merely
  changed hash, as every one built with a fetcher does when that fetcher
  changes, but still produces an output that was already uncached is
  skipped. The cost: a download whose content drifted under an unchanged
  hash is skipped too, and shows only on a fresh install or after a GC.
  Building one also builds any uncached input its fetcher needs, which is
  normally none. Only x86_64-linux ones are built, since the runner can't
  build the others.
  Other new local builds can't be told apart from Hydra just running behind,
  darwin's most of all, so they don't block: they're listed under
  "⚠ Newly built locally" in the PR body. Check those against Hydra or
  nixpkgs issues before switching.
- **What the check can't see.** That list compares package names, so a
  package that already built locally before the bump never appears in it,
  even when the bump breaks it. That includes, for example,
  Bambu Studio, open-bamboo-networking, HushMic, the overridden ticktick and
  Claude Desktop, unfree apps that are never cached (zoom-us, opera), and
  hermes-agent's own toolchain (#242's patchelf break was one). For those, a
  failure shows only at switch time, or earlier in pegasus's background
  prebuild (docs/PREBUILD.md).
- **Closure cost.** Lane packages link unstable's glibc and other libraries,
  so the first one on a host adds those beside the release's. For herdr on
  aarch64 that is about 87 MiB, which lands even on the Pis' SD cards.
- **Local compiles on pegasus.** Some lane apps there carry overrides or are
  unfree, so they build locally whenever a bump moves them (Bambu Studio,
  open-bamboo-networking, HushMic). Budget that time at switch, or
  let pegasus's background prebuild build them first (docs/PREBUILD.md). The
  list is in pegasus's
  `DECISIONS.md`, "Exposed apps on the fast lane" and "Lane exceptions from
  #242".
