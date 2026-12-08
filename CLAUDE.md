# Fleet conventions

Conventions for this flake, inferred from the existing hosts so future sessions
stay consistent. This file documents the repo's structure and patterns.

## Layout

- **`flake.nix`** — one `nixosConfigurations.<host>` per machine (+
  `darwinConfigurations.<host>` for Macs). nixpkgs pinned to `nixos-26.05`;
  home-manager and sops-nix follow it. Apps (desktop or terminal) that must
  move faster than the release come from `nixpkgs-apps` (nixos-unstable),
  handed to every host's Home Manager as `pkgsApps` (`appsForHm`) — apps
  only, never the kernel, services or modules (policy:
  `docs/NIXPKGS-APPS.md`). Hosts run the release's LTS kernel: nixpkgs
  deletes non-LTS kernels at EOL even on stable, so pinning one freezes the
  shared nixpkgs for the whole fleet (`hosts/pegasus/DECISIONS.md`).
- **`hosts/<host>/`** — `configuration.nix` (host wiring), `hardware-configuration.nix`,
  `home.nix` (per-host Home Manager). Pi hosts also have `DEPLOY.md`/`bootstrap.sh`.
  A host directory may exist as **documentation only**, before any config is written
  — `hosts/galactica/` spent months in that state (its `DECISIONS.md` §3 records
  why). Don't "fix" a missing `configuration.nix` without reading that host's
  `DECISIONS.md`.
- **`modules/nixos/<concern>.nix`** — one concern per module (e.g. `traefik.nix`,
  `arcane.nix`, `nvidia.nix`, `gaming.nix`). Hosts import the modules they need.
- **`modules/home/<name>.nix`** — Home Manager modules shared across hosts/platforms
  (e.g. `common.nix`, consumed by both a NixOS host and a darwin host).
- **`secrets/<host>.yaml`** — sops-encrypted, per host. Policy in `.sops.yaml`.
- **`checks/<name>/`** — a `checks.<system>.<name>` flake output and whatever it
  runs (linter config, validator script). For app config the fleet hand-maintains
  as data rather than Nix — e.g. `checks/homepage-config` over
  `hosts/galactica/homepage/*.yaml` — and for the repo's own code, e.g.
  `checks/lint` (shellcheck, actionlint, deadnix, statix over the tree).
  ⚠ `nix flake check --no-build` only
  *evaluates* these; anything that has to actually run needs its own
  `nix build .#checks.…` step in `.github/workflows/nix-check.yml`.
- **`.github/scripts/`** — scripts the workflows run that are too long to
  inline, e.g. `lane-uncached.sh` for `update-apps.yml`.
- **`certs/`** — public certificates more than one host trusts (e.g.
  `bambuddy-vp-ca.crt`, appended to OrcaSlicer's `printer.cer` on serenity and,
  inside a bwrap wrapper, on pegasus). Certificates only, never keys.
- **`fleet/`** — the fleet registry, plain data exposed read-only as
  `homelab.fleet.*` by `modules/nixos/fleet.nix`. `hosts.nix` names the fixed
  LAN addresses that need a name (hosts, but also the router, BMC, containers);
  `services.nix` lists single-host services and the DNS planes they answer on.
  A new flat-name service gets a `services.nix` entry, not a hand-written AdGuard
  rewrite: galactica generates its rows. A new fixed address goes in `hosts.nix`
  only; AdGuard's client list follows it, ordered by IP.
  Wildcard groups and host identities stay hand-written in galactica's
  `configuration.nix`. Design, roadmap and open decisions:
  `docs/FLEET-REGISTRY.md`.
- **`docs/<topic>.md`** — fleet-wide documentation that belongs to no single host
  (e.g. `DISK-LABELLING.md`, the physical disk naming and cable-labelling
  convention; `DISK-DRAWER.md`, unassigned spare disks; `BACKUP.md`, which host
  owes what an offsite copy; `NIXPKGS-APPS.md`, the unstable app lane).
  Per-host hardware inventories stay in `hosts/<host>/HARDWARE-MAP.md` and
  reference these.

## Style

- Module signature `{ config, pkgs, lib, ... }:`. 2-space indent.
- Lead non-obvious blocks with a `# ── Section ──` banner and a comment explaining
  *why*, not just what. Match the density of the surrounding files.
- **Comment budget.** A banner gets ~5 lines. If the reasoning needs more, it
  belongs in the host's `DECISIONS.md` or `MANUAL-STEPS.md`, and the comment is
  one line pointing there. Beware the ratchet: "surrounding files" means the
  repo's established density, not the last file the same author wrote.
- **No incident narrative in `.nix` files.** Dates, journal excerpts, error
  strings and "observed on the hardware" go in the run book and the commit
  message. Comment the surprise — the thing a reader would otherwise undo — not
  the story of finding it.
- Each host sets `system.stateVersion`; don't bump it casually.

## Serial numbers

- **This repo is public, so serials are masked:** `*` plus the last four
  characters (`*X4WE`), more only where four collide. Full serials, purchase,
  warranty and RMA records live in the private `zjones-xyz/fleet-inventory`,
  keyed by the same fleet IDs.
- The `*` doubles as a shell glob, so documented commands still run:
  `/dev/disk/by-id/ata-*_*X4WE`.
- Exception: a `.nix` file that must match a device (disko `by-id` paths,
  niri output serials) keeps the full string. Prefer a UUID where one exists.
- WWNs, MACs and LUKS UUIDs are not masked.
- **New equipment → prompt for its records.** When the user mentions buying or
  receiving hardware, remind them to log it in `fleet-inventory`: invoice
  (`raw/invoices/`), full serial, seller, order #, warranty card and terms, and
  label photo. Secondhand gear often has no receipt or warranty: log the serial,
  source, date and price paid, and "none" for warranty rather than leaving it
  blank. External PSU or adapter: its output volts/amps/watts, plug/tip type
  and maker, and whether it carries a label naming the item it belongs to.
  Offer a `send_later` reminder if they can't do it then.

## Secrets (sops-nix)

- The host's SSH ed25519 key is its age identity
  (`sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ]`).
- After a host's first boot: `ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub`,
  put the pubkey in `.sops.yaml`, add the host to its creation rule, then
  `sops updatekeys secrets/<host>.yaml`.
- Never commit `keys/`, `*.qcow2`, plaintext secrets, or SSH host private keys.

## TLS / Let's Encrypt

`homelab.letsencryptStaging` (default `true`) switches the LE CA for the Traefik
modules. Staging and production certs use separate storage, so flipping never
requires deleting cached certs. Set `= false` per host once issuance is verified.

## Workflow

- `.md`/comment/bootstrap-script changes *may* go straight to `main`. Prefer
  the branch when they belong to work already on one (a PR's run-book
  section, a plan a PR is discussing), so the change and its review travel
  together. CI runs on them either way but skips the memory-alpha build
  when a change touches only Markdown, `docs/` or `.claude/`.
  Exception: `.claude/skills/**/SKILL.md` is executable markdown — an agent
  acts on it — so skill changes take the `.nix` route below, as `[all] …`.
- Pending human/manual steps in markdown (`SECRETS-TODO.md`, `MANUAL-STEPS.md`,
  `DEPLOY.md`, etc.) use numbered checkboxes (`1. [ ]`, `2. [ ]`, …), not plain
  numbers or dashes, so they can be checked off as done while keeping sequence
  for order-dependent steps. Narrative/history — what already happened, what
  was verified on real hardware — stays prose; only actually-pending action
  items get a checkbox.
- **`MANUAL-STEPS.md` sections are keyed by issue/PR number**, not numbered in
  sequence: `## #155 Bambuddy + Obico — owner steps before first switch`, cited
  as `MANUAL-STEPS.md` §#155. Use the PR that brought the steps. If there is no
  PR, as with a straight-to-`main` doc commit, use the issue that tracks them,
  and open one if none exists. The point is that nothing ever gets renumbered:
  a key stays put when a section is added, dropped or reordered, so citations
  don't go stale. It also leads back to the reasoning. A second section from the same
  PR in the same file takes a letter (`#155b`). New sections go at the end.
  Sections written before this rule keep their `§1`… numbers, so the many
  existing cross-references stay valid. `DECISIONS.md` and `MANUAL-STEPS.md`
  merge with `merge=union` (`.gitattributes`): two branches each appending a
  section never conflict, but two edits to the same existing section are
  combined silently, so read the result when both sides changed one.
- `.nix`/config changes → feature branch + PR, title prefixed with the host scope
  in brackets, e.g. `[memory-alpha] …`, `[pegasus] …`, `[all] …`.
- **Entry-only suffixes.** `/dashboard`, `/dns` and `/dhcp` after the host mark
  a PR that also changes *entries* elsewhere. The host named first is the node
  at risk.
  - `/dashboard`: a service or bookmark in `hosts/galactica/homepage/`. A
    widget's `HOMEPAGE_VAR_*` line in `homepages.nix`, and its sops secret,
    count too.
  - `/dns`: an AdGuard rewrite on galactica, including a `fleet/services.nix`
    change that alters the rows it generates.
  - `/dhcp`: a DHCP reservation or pool exclusion. These live on the router
    for now, so the PR body says what to set.
  - `[memory-alpha/dashboard/dns] …`: the real change is on memory-alpha.
  - `[galactica/dashboard] …`: only dashboard entries change.
  - Changing the plumbing is not an entry: the rest of `homepages.nix`, the
    homepage modules, `checks/homepage-config`, AdGuard's own settings. It
    takes the plain host scope, `[galactica] …`.
  - Suffixes go in the order `dashboard`, `dns`, `dhcp`.
  - When the switch order matters, the PR body says it, e.g. "switch
    memory-alpha, then galactica".
- **Branch names carry no agent prefix and no generated words.** `nfs-cutover`,
  not `claude/nfs-cutover`, `claude/nice-wozniak-vp619a` or `ccr-72fc92fc-…` —
  name the branch for the work, not for who did it. A session spawning another
  names the branch up front (`create_session`'s `outcome_branch`); the
  generated shape is only what you get when nobody passes one. A session
  already holding such a branch renames it before opening the PR, via GitHub's
  branches page so an open PR follows — pushing the new name and deleting the
  old one closes that PR instead.
- **No branch name given? Name it from the request.** A session started
  without one inherits a generated `claude/<words>-<id>` or `ccr-<hex>-<id>`
  branch. Before the first push, pick a short descriptive name from the
  user's first message (`nfs-cutover`), state it in the first reply, and push
  there. No confirmation is needed; a name in the request itself
  (`work on branch …`) wins. Naming conventions (prefixes, scopes) will be
  listed here once the owner sets them. `.claude/hooks/no-agent-branch.sh`
  enforces the ban: it blocks creating, renaming to, or first-pushing a
  generated name, and lets pushes to ones already on origin through.
- Validate with `nix flake check` / `nix eval`. On the Mac (aarch64-darwin) the
  Linux closures can be *evaluated* but not *built* (no Linux builder); building
  and every `switch` happen on the target host. The lint check runs locally
  with `nix build .#checks.x86_64-linux.lint`.
- **In a Claude Code web session**, run `.claude/hooks/flake-check-sandboxed.sh`
  instead: it refetches every flake input over git+https, which the session's
  GitHub proxy allows where the `github:` tarball fetch gets a 403. The
  private `nixflix` input needs `zjones-xyz/nixflix-exp` on the session; the
  NixOS cloud environment lists it, so a session started with it selected
  checks galactica too. A session without it fails on that one input: say
  so and ask for the attach (`add_repo`, which the owner approves) rather
  than stubbing the input, which would leave galactica unchecked.
