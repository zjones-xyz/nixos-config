# Fleet refactoring plan: shared modules

What to extract into shared modules, in what order, and how to prove each
step changed nothing it should not have. Written against `main` at `16c2d7b`
and the open pull requests as of 2026-11-08, then revised against an
adversarial review of the first draft (its findings are folded in below; the
PR that carries this file has the review thread).

Refreshed on 2026-12-25 against `main` at `5dc50c4` and against the NixOS
26.11 upgrade branch (#280), which this plan's PR stacked on until it merged:
every item below is written for the fleet on 26.11. The refresh folded in the host work
merged since the first draft; #263 finished W5 outright, #294 did most of
W14, and the deployment decisions (6 and 10) moved. W26 was added the same
day: VM tests for the shared modules, so a behaviour change is exercised
before a physical host runs it.

Facts re-checked on 2026-12-31 against `main` at `bafc549`, the 26.11 branch
at `c9a8be1` and the open PRs. The plan itself did not change.

#280 merged on 2027-01-01 (`c615136`), so `main` is on 26.11 and this plan's
PR is based on `main` again. #307, the last 26.05 pin bump, merged the day
before.

This supersedes the survey in #39 and the checklist in #40: both predate
`luks-remote-unlock.nix`, the agent modules, the fleet registry (#107) and the
decision to rebuild the Pis as resolver replicas (`hosts/hopper/DECISIONS.md`
§5). Where this plan and `docs/FLEET-REGISTRY.md` (#232) describe the same
work, the registry doc owns the registry's shape and this one owns the order.

## 1. Ground rules

**One concern per PR, scoped as `CLAUDE.md` says.** Every item below is sized
to be one PR. An item that changes what a host runs names the hosts that must
switch, and its PR title names the host at risk first.

**Pure refactors are proven, not asserted.** The proof is that each host's
system closure is the same before and after. Two things make this harder than
it sounds, and both have bitten PRs here already:

- `toplevel.drvPath` is not a usable no-op check in this repo. `motd.nix`
  bakes the flake's source identity into the closure, so two byte-identical
  checkouts evaluate to different paths (#105 found this; #107 and #232 worked
  around it). The working method is: `git archive` both trees, evaluate each
  as a `path:` flake, and compare toplevel paths per host. `motd.nix` falls
  back to `"unknown"` when `self.rev` is absent, and nothing else reads `self`
  as a path, so the comparison is exact. For a change that is meant to be a
  no-op on some hosts and not others, the per-host table in #107's description
  is the shape to copy.
- galactica only evaluates where the private `nixflix` input can be fetched:
  in CI, which holds a token, or in a web session that has attached
  `zjones-xyz/nixflix-exp` (`CLAUDE.md`, Workflow). A session that has not
  cannot, and today CI does not compare anything: `nix-check.yml` evaluates
  each toplevel and builds memory-alpha, nothing more. So "CI is green" proves
  galactica evaluates, not that a refactor left it unchanged. W0 closes that
  gap with a CI job before any galactica refactor starts, and every galactica
  item below cites that job as its proof. The NixOS cloud environment now
  lists `nixflix-exp`, so a session started with it selected evaluates
  galactica without the manual attach. W20 removes the private input
  altogether.

**Delete before abstracting.** #39's one piece of advice that still holds. The
Pi era-1 modules are not refactor candidates; they are deletions waiting on the
resolver rebuild (W13), and no item below spends effort generalising them.

**galactica is on production Let's Encrypt.** `homelab.letsencryptStaging =
false` there. Any Traefik change that alters a router's `tls` block, its
`domains` list, or the resolver's name re-issues certificates against the
production limit of 50 per registered domain per week, with every group
sharing `zjones.dev`. W6 through W9 each say what they do to keep the TLS
configuration byte-identical.

**A VM first, then a deployed host.** W9, W10, W13, W14, W16a and W20
change what runs. A shared module whose behaviour changes is exercised in a
NixOS VM test before any host takes it (W26). A deployed host is still the
only test for what a VM cannot hold: real secrets, hardware, state already
on disk, and Let's Encrypt. So those items also carry deploy checklists and
go one host at a time.

**majel is the canary, under agent control.** majel (`hosts/majel/`,
onboarding plan in #253) joins the fleet early and holds nothing stateful:
porting Home Assistant to it is deferred (2026-12-25), so it is a canary and
nothing else. It is the first host to take every shared module it uses and
the first to run any deploy automation (W24, W25), and it is the one host an
agent session may deploy to without the owner in the loop, so a bad change
lands on a box that can be reimaged without losing anything. For now it runs
without LUKS, so it reboots unattended and can take kernel and initrd
changes first too. Two consequences the owner accepts: its sops age key sits
on plain disk, so it gets only its own secrets and never a fleet-wide one;
and the agent's path to it is comin tracking a branch (W24), since a cloud
session has no route to the LAN, with deploy-rs (W25) for a session that
runs on pegasus or serenity. galactica stays last in every rollout.

**Review cost is a design input.** Every PR here goes through
`merge-after-review`: a fresh adversarial reviewer plus CI, and a new
reviewer for every fix round. The follow-up commits after #244 and #245 were
all run-book wording caught on a second or third full review. W17 to W19
spend the reviewer's attention on what a machine cannot check, and the
"while I'm in here" addition that grows a PR past its item is the single
largest avoidable review cost, so it is out of scope for every item.

## 2. Open PRs this plan builds on, or retires

Re-checked on 2026-12-31. #280 aside, every open branch below last had `main`
merged into it on 2026-12-08, and each still merges clean against both `main`
and the 26.11 branch; the "vs main" column records state, not conflicts.

| PR | What it does | vs `main` | This plan |
|---|---|---|---|
| #280 | NixOS 26.11 upgrade: nixpkgs, home-manager and nix-darwin on their 26.11 branches; nixflix 7.1 from the fork's own bump (nixflix-exp#6, merged) | merged 2027-01-01 | Done. Every item below assumes it. The hosts still have to switch: each host's `MANUAL-STEPS.md` §#280. |
| #105 | Shared `homelab.letsencryptEmail` and `letsencryptCaServer` in all four Traefik modules | clean, marked ready for review | Merge first. W6 assumes it. |
| #107 | Fleet registry Phase 1: `fleet/{hosts,services,lib}.nix`, `modules/nixos/fleet.nix`, generated AdGuard rewrites | clean, draft | Merge first. W7 and W12 build on it. |
| #232 | Registry follow-ups: plane names `internal`/`private`/`public`, `docs/FLEET-REGISTRY.md` roadmap | stacked on #107, clean, draft | Merge after #107. |
| #205 | SSH public keys only, boot generation cap | stacked on #107 (its base is now #107's branch), clean, draft | Land after #107. Unrelated to this plan but touches `common.nix`, so before W4. |
| #207 | galactica beszel-agent via the socket proxy, proxy off the shared network | clean, draft; written before #263, but `main` has been merged in since | Merge before W10: it adds the `dockerHost` option W10 keeps. Its network wiring, read against #263, looks fine: the socket proxy leaves the `proxy` network but stays on its `homelab.dockerNetworks` list, which only keeps the network created. |
| #208 | memory-alpha socket proxy on its own compose network, pinned | clean, draft | Merge before W9, which replaces the compose file it edits. |
| #209 | `homelab.alerts`: ZED, smartd and failed-unit alerts to ntfy | clean, draft | Merge. W14 uses it instead of `nut.nix`'s own ntfy script. #293 is a second route to the same alerts (below). |
| #255 | Review friction: docs-only CI skip, union merges for run books, REST path in `merge-after-review`, branch hook | merged 2026-11-13 | Done. The CI skip and union merges pay back on every PR below. |
| #257 | `checks/lint`: shellcheck, actionlint, deadnix, statix in CI; ten findings fixed as no-ops | merged 2026-11-13 | Done. It is W17's lint half. |
| #139 | `nrs`/`nrt`/`drs` through `scripts/nrebuild.sh` with a branch banner | clean, draft | Decide before W3. W3 generates whatever alias shape #139 settles on. |
| #248 | pegasus Beszel agent on nixpkgs' native `services.beszel.agent`, reporting to the fleet hub | clean, draft | Merge before W10: it is W10's pegasus half and settles decision 5. |
| #36 | pegasus Beszel agent via nixpkgs' native `services.beszel.agent` | closed | Superseded by #248. |
| #84 | Colmena hive | clean | Close. Decision 6 settles on deploy-rs (W25) instead. |
| #141 | Home Assistant on memory-alpha as a compose-in-systemd container | clean, draft, large | Lands last: Home Assistant is the final piece of software to migrate, after W9, so it is rebased onto the shared Traefik module and the W8 helper rather than landing on the compose stack (decision 4). Its target host is open again now that majel's Home Assistant role is deferred. |
| #253 | majel: onboarding plan and decision log, written for the Home Assistant host | docs only, clean, draft | Merge early. Its DECISIONS §2 now records that Home Assistant is deferred and majel is the canary (2026-12-25). majel is the canary for this plan, for W24 and for W25. |
| #129 | Syncthing peers on pegasus and serenity | clean, draft | Adds to `hosts/serenity/home.nix` and pegasus's `configuration.nix`; land or close before W3 and W16 touch the first. #144 (ChatGPT desktop) is closed. |
| #261 | `nix-check.yml`: the docs-only skip diffs a PR against its merge parent | merged 2026-12-25 | Done. A one-hunk fix to #255's detection step. |
| #39 / #40 | Unification survey and tracking issue | #39 closed; #40 open | Replace #40's checklist with a pointer here, or close it. |

Everything else open on 2026-12-31 is host work or a pin bump, and no item
waits on it. Some of it does touch files an item rewrites:

- #293 (galactica's disk and pool faults to ntfy) covers the same ground as
  #209 by another route, and the two conflict in `smart.nix`.
- #265 (Prometheus and Grafana on memory-alpha) reworks the file-provider
  half of the compose `traefik.nix` that W9 replaces.
- #297 (post-quantum sops identities and SSH key exchange) edits `common.nix`,
  as W4 does, and conflicts with #205 there.
- #288 (`lovelace-exp`) adds a host to `flake.nix` (W4) and gives it the x86
  canary role this plan gives majel.
- #304 (pegasus shuts down before the desk UPS runs out) adds NUT to pegasus;
  see W14.
- #176, #227, #231, #236 and #237 edit pegasus's `home.nix`, and #236
  serenity's too (W3, W16). #26, #237 and #254 edit `flake.nix` (W4).
- #113 edits `scrutiny-collector.nix` (W10); #282 edits `partdb.nix` (W7, W8);
  #247 and #251 edit `prebuild.nix` (W24).

#303 (pegasus's spare HDD), #308 (the stable input bump on 26.11) and #309
(a pegasus GTK fix) touch nothing an item extracts. #307, the 26.05 bump,
merged on 2026-12-31.

Of the host work merged since the first draft, four PRs change items
below and are folded in where they apply: #263 (Docker networks, W5), #294
(galactica serves the UPS, W14), #277 (the Opera pin bumped from the
workflow, W21) and #279 (the Go toolchain on both desktops, W16).

## 3. Work items

Each item: what it extracts, the files it touches, what proves it, which hosts
switch, and what it depends on. "No-op" means every host's toplevel is
unchanged by the W0 check.

### W0. No-op proof: script and CI job

Two halves, one PR.

`scripts/eval-diff.sh <ref-a> <ref-b>`: `git archive` both refs into scratch
directories, evaluate every `nixosConfigurations.*` and
`darwinConfigurations.*` toplevel as a `path:` flake, and print a per-host
changed/unchanged table. Optional `--units` diffs `/etc/systemd/system` and
`/etc/systemd/user` between the two closures' `etc` outputs, which is the
useful view for a change that replaces one unit with another. Reuses the
git+https rewrite from `.claude/hooks/flake-check-sandboxed.sh` so it works
in a sandboxed session for every host, galactica included once the session
has attached `zjones-xyz/nixflix-exp`.

A CI job in `nix-check.yml`, on pull requests only, that runs the same script
on the PR's merge base against its head. CI holds `NIXFLIX_EXP_TOKEN`, so
galactica is always comparable there. The job posts the per-host table
as a step summary. It does not fail the run: a refactor PR cites the table as
its proof, a behaviour-changing PR cites it as its blast radius.

The registry roadmap's "CI no-op guard" (a flake check asserting galactica's
rewrite set) is a different thing and stays in W12.

- Files: `scripts/eval-diff.sh`, `.github/workflows/nix-check.yml`,
  `CLAUDE.md` (one line under Workflow).
- Proof: run it on `main` against `main`, every host unchanged; run it on
  #105's branch against its base, every host unchanged; run it on #107's
  branch, the table matches the one in #107's description.
- Hosts: none.
- Depends on: nothing. It is the first PR, before any of the open PRs in
  section 2 merge, so each of them gets a CI table too.

### W1. Tailscale client module

`modules/nixos/tailscale.nix` becomes `homelab.tailscale = { enable; exitNode
= false; ssh = true; }`. It owns the sops secret, `services.tailscale`,
`trustedInterfaces` and the UDP port. `useRoutingFeatures = "server"`, the
`--advertise-exit-node` flag and the two forwarding sysctls are gated on
`exitNode`; hopper sets it. pegasus and galactica drop their hand-written
blocks. hamilton has no `--ssh` today, so it sets `ssh = false` to stay a
no-op, with a one-line note that turning it on is a deliberate change. The
secret name stays `tailscale/authKey`, which `tsdproxy.nix` also reads by
default. pegasus's printer-discovery UDP ports stay in its configuration.

- Files: `modules/nixos/tailscale.nix`, four `configuration.nix`.
- Proof: no-op on all four hosts.
- Hosts: none switch for the refactor itself.
- Depends on: W0.

### W2. Borgmatic fleet module

`modules/nixos/borgmatic.nix`, `homelab.borgmatic`, owning what the three host
files share: the BorgBase repository URL built from an account id, the archive
name format derived from the label, `encryption_passcommand`, the `ssh_command`
with the pinned `known_hosts`, zstd, cache excludes, `skip_actions = compact`,
the `checks` list, both sops secrets at `/var/lib/borgmatic/ssh/`, the
`LoadCredentialEncrypted` reset and the `OnCalendar` reset. Per-host options:
`configName` (galactica and memory-alpha use `offsite`, pegasus uses
`pegasus-home`, and the rendered file is named after it), `repoAccount`,
`label`, `schedule`, `retention`, `secretsOwner`, a free `settings` attrset
merged last for the ZFS hook, the SQLite dumps and the path excludes, and a
`serviceConfig` passthrough for galactica's `PrivateDevices = mkForce false`
and each host's capability set.

`docs/BACKUP.md`'s `archive_name_format` warning stays. It is about several
per-service configs sharing one repository and how borgmatic derives
`match_archives`, an unverified hazard this module does not touch.

- Files: new module, three `hosts/*/borgmatic.nix` shrink to their
  differences.
- Proof: no-op on galactica, memory-alpha, pegasus. `services.borgmatic`
  renders each config to a store path, so the rendered YAML can be diffed
  directly as a second check.
- Hosts: none switch for the refactor itself.
- Depends on: W0.

### W3. Fleet rebuild aliases as a Home Manager module

`modules/home/fleet-aliases.nix` with options `flakeAttr` and `repoPath`,
generating `nrs`, `nrt`, `npull`, `npullnrs`, or `drs`/`npulldrs` on darwin.
`flakeAttr` is explicit rather than read from `osConfig.networking.hostName`:
serenity's hostname is `Serenity` and its flake attribute is `serenity`. The
`unlock-*` and `ipmi-tower-*` recovery aliases are generated from one list of
targets minus the host itself, so pegasus keeps not having `unlock-pegasus`
and serenity keeps all three; one definition, deliberately present on both
admin boxes (`hosts/galactica/PLATFORM.md` §2). galactica, hamilton, hopper
and memory-alpha `home.nix` reduce to a stateVersion and the module import.

- Files: new module, six `home.nix`.
- Proof: no-op on all hosts. The rendered `home.shellAliases` can be
  compared as a second check.
- Hosts: none.
- Depends on: W0, a decision on #139 (the alias target changes from
  `sudo nixos-rebuild` to `nrebuild.sh`), and #129 landed or closed since it
  adds to serenity's `home.nix`.

### W4. Host boilerplate and `mkHost`

Three mechanical lifts. `common.nix` derives `sops.defaultSopsFile` from the
hostname and sets `age.sshKeyPaths`. `common.nix` sets the home-manager
`useGlobalPkgs`/`useUserPackages` pair and each host keeps a one-line
`home-manager.users.z = import ./home.nix` (the path-from-hostname trick is
not worth a reader's lookup). `flake.nix` gains `mkHost { system; modules;
extraSpecialArgs ? {}; hmSharedModules ? [] }` wrapping `nixosSystem`,
home-manager, `appsForHm` and sops-nix, and exposes the per-host module list
as `self.lib.hostModules.<host>`. deploy-rs (W25) points its nodes at
`nixosConfigurations` and needs no module list, so nothing consumes it yet;
drop it if W25 lands first and nothing else asks for it.
pegasus's `hasSops` gate in its borgmatic file goes here if W2 has not already
removed it.

- Files: `flake.nix`, `modules/nixos/common.nix`, five `configuration.nix`,
  `hosts/pegasus/borgmatic.nix`.
- Proof: no-op on all hosts.
- Hosts: none.
- Depends on: W0; #205 merged first since it also edits `common.nix`.

### W5. Declarative Docker networks: done by #263

#263 landed `modules/nixos/docker-networks.nix` with a different design from
the one drafted here, and a better one. `homelab.dockerNetworks.<name> =
{ services; createOptions; }` makes every consuming service recreate its
network in its own `preStart` (`docker network create || docker network
inspect`), because the weekly `autoPrune` deletes any network with nothing
attached and a once-per-boot oneshot never notices. The `docker-proxy-network`
units are gone from both Traefik modules and from the Pi modules, consumers
add themselves, memory-alpha's `proxy` keeps its `br-proxy` bridge through
`createOptions`, and bambuddy's label-hash recreate logic lives in its own
`preStart`. galactica and memory-alpha have switched to it.

Nothing is left for W5. W6 no longer waits on it, and the adopt-versus-
recreate question this draft worried about is moot: the per-start ensure is
idempotent against an existing network, and the prune case is the one it was
built for.

- Status: merged as #263. No PR to write.

### W6. One Traefik module, galactica first

`traefik-galactica.nix` becomes `modules/nixos/traefik.nix`, option prefix
`homelab.traefik`, with: `domainGroups.<name> = { base; flat = false;
upstreams; }` generalising `mkDomainGroup`; `dashboard = { enable;
authSecret; }` for the memory-alpha style basic-auth dashboard;
`dockerProvider.enable`; `extraRouters` for the few hand-shaped routes like
`jellyfin-xyz`. `arrExtraUpstreams` and `readUpstreams` become
`domainGroups.arr.upstreams` and `domainGroups.read.upstreams`, with the old
names kept as aliases for one release. The old compose `traefik.nix` is
renamed `traefik-compose.nix` until W9 deletes it, so the name is free.

A `flat` group renders `name.internal` and `name.zjones.dev` and sets no
`tls.domains` on its `-dev` routers. That matches what every flat router on
galactica does today (its own single-name certificate) and is what keeps
this step from re-issuing anything against production. Wildcard groups keep
their `domains` list exactly as now.

- Files: `modules/nixos/traefik-galactica.nix` (renamed), `traefik.nix`
  (renamed), galactica's imports, `bazarr.nix`, `reading-*.nix`.
- Proof: no-op on galactica via the W0 CI table. Standalone eval of the
  module in a minimal NixOS config shows the rendered dynamic config identical
  for the `arr` and `read` groups and a flat group rendering with no
  `domains`. W26's Traefik test, written against the module before the
  rename, stays green with only its import path changed.
- Hosts: none switch.
- Depends on: W0, W26, #105. #263 already declares the `proxy` network the
  way this module expects.

### W7. galactica routes from the registry (registry Phase 2)

Every galactica service that today hand-writes a flat router pair registers an
upstream instead, and the module joins that with `fleet/services.nix` to
produce the routers: `homelab.traefik.routes.<name>.upstream = "http://
127.0.0.1:3020"` in the service's own file keeps the port written once where
the service is defined, and the registry stays the authority on names and
planes.

Assertions, scoped to what the registry can express: every registry service
with `scope = flat` or `host` whose `host` is this machine has a `routes`
entry here, and every `routes` entry names a registry service. The `arr`,
`read` and `maker` wildcard groups are `domainGroups`, outside the assertion,
because `fleet/lib.nix` has no wildcard scope until W12. `maker`'s three
upstreams move from their hand-written router blocks into
`domainGroups.maker.upstreams` in this step. `adguard`'s pair in
`configuration.nix` moves to `dns.nix` as `homelab.dns.adminRoute = true`,
since hopper and hamilton's Traefik modules hand-write the same pair.

This settles `docs/FLEET-REGISTRY.md`'s open decision 1: Phase 2 is galactica
routes from the registry; Phase 3 is memory-alpha and `jellyfin.internal`
(W9).

- Files: nine `hosts/galactica/*.nix`, `homepages.nix`, `configuration.nix`,
  `dns.nix`, `modules/nixos/traefik.nix`, `fleet/services.nix`,
  `docs/FLEET-REGISTRY.md`.
- Proof: no-op on galactica via the W0 CI table: same router names, same
  rules, same services, same `tls` blocks. Rendered `dynamicConfigOptions`
  compared sorted on a standalone eval as the second check. W26's Traefik
  test moves its routes to `homelab.traefik.routes` and still passes.
- Hosts: none switch.
- Depends on: W6, #107, #232.

### W8. Proxied-container helper

`homelab.containers.<name> = { image; port; containerPort; dataDir; owner ?
root; environment; secretEnv ? {}; templateName ? "<name>.env"; extraVolumes;
extraTmpfiles; tsdproxy ? true; }` generates the tmpfiles rule,
`RequiresMountsFor`, the loopback publish, the tsdproxy label triple, the
sops env template when `secretEnv` is non-empty, and the W7 route
registration. It asserts loopback ports are unique on the host, replacing the
"next free slot" comments.

Constraints the first consumers impose: `templateName` exists because
`flake.nix`'s `checks.homepage-config` reads `homepage-admin.env` and
`homepage-guest.env` by name; ferdium, memos and spoolman have no secrets and
must produce no template; partdb's four uid-33 directories go in
`extraTmpfiles`. karakeep and paperless use it for their web container and
keep their sidecars as plain `oci-containers`; syncthing stays hand-written
because of host networking; bambuddy on memory-alpha follows after W9. #141's
Home Assistant, #156's slicers and galactica's Automatic Ripping Machine
(`arm.nix`, #272, hand-written in exactly the pre-W8 shape) are later
consumers.

- Files: new `modules/nixos/containers.nix`, ten galactica files.
- Proof: no-op on galactica via the W0 CI table, container by container.
  This PR adds `checks/vm-containers/` on W26's harness: one helper-built
  container from a locally built image, asserting the directory and its
  owner, the loopback publish, the route through Traefik, and that a
  container with no secrets produces no env template.
- Hosts: none switch.
- Depends on: W7; W26 for the harness.

### W9. memory-alpha onto the shared Traefik module (registry Phase 3)

Replace the compose stack in `traefik-compose.nix` with `homelab.traefik` on
memory-alpha. This is the one Traefik step with runtime risk, so it is its own
PR with a deploy checklist in `hosts/memory-alpha/MANUAL-STEPS.md`:

- The resolver stays named `letsencrypt`: `acme.json` is keyed by resolver,
  and a rename re-issues everything. Before the switch, copy
  `/home/z/traefik/letsencrypt/acme.json` to `/var/lib/traefik/acme.json`,
  owner `traefik`, mode 0600. The staging flag's separate storage path makes a
  dry run against staging possible first.
- The three wildcard SANs (`memory-alpha`, `monitor`, `3dp`) become three
  `domainGroups` with the same `main`/`sans` each, so the `domains` lists
  Traefik sees are unchanged. `jellyfin` and `jellyfin-xyz` come from the
  registry's `private` and `public` planes via `routes`, and
  `jellyfin.internal` turns on, which is the registry roadmap's Phase 3 item.
- Middlewares change provider namespace. `secure-headers@docker` and
  `dashboard-auth@docker` become `@file`. Any label in `homelab-stacks` that
  references them (the Scrutiny hub's routers carry `dashboard-auth`) must be
  edited in the same cutover, so the checklist's first step is
  `grep -rn 'dashboard-auth\|secure-headers' ~/homelab-stacks/memory-alpha`.
- The Docker provider stays: Arcane and the `homelab-stacks` projects publish
  routes by label, and `--providers.docker.network=proxy` and the `br-proxy`
  trusted interface must survive. The socket proxy from #208 stays and moves
  to loopback as on galactica.
- `host.docker.internal:8096` becomes `127.0.0.1:8096`. `arcane.nix`'s
  `after = [ "traefik-docker.service" ]` becomes `traefik.service`.

- Files: `traefik-compose.nix` deleted, `hosts/memory-alpha/configuration.nix`,
  `jellyfin.nix`, `arcane.nix`, `fleet/services.nix`,
  `hosts/memory-alpha/MANUAL-STEPS.md`.
- Proof: not a no-op. The W0 `--units` diff shows `traefik-docker.service`
  gone and `traefik.service` added, and nothing else. The rendered dynamic
  config lists the same router rules and the same `domains` lists as the old
  compose labels, plus `jellyfin.internal`. Before the switch, this PR adds
  a memory-alpha-shaped case to W26's Traefik test: three domain groups, a
  middleware served from the file provider, and the Docker provider routing
  to a labelled stub container. Certificates and the acme.json copy stay
  host-only checks.
- Hosts: memory-alpha switches, with the acme.json copy and the
  `homelab-stacks` grep first. Expect one edge restart.
- Depends on: W6, W7, W26, #208. #141 follows W9 (decision 4), so W9 does
  not wait on it.
- PR title: `[memory-alpha] …`.

### W10. Agents off compose

Three of the four compose-in-systemd agents become plain containers;
the fourth stays.

- `beszel-agent.nix` moves to nixpkgs' `services.beszel.agent`, the shape
  #248 (open, draft) gives pegasus: KEY and TOKEN from a `sops.templates` env file,
  `HUB_URL` to the fleet hub, no Docker group. galactica differs in wanting
  the containers view, so its env file also carries `DOCKER_HOST` at #207's
  socket proxy; how a host-side unit reaches a proxy that lives on a Docker
  network is the one detail W10 has to settle.
- `arcane-agent.nix` and `scrutiny-collector.nix` become `oci-containers`
  entries with `sops.templates` env files, the shape `tsdproxy.nix` already
  uses. scrutiny keeps `--privileged` and its two capabilities in
  `extraOptions`. The compose wrapper, `ExecStop` and secret-export script
  go. The `dockerHost` option from #207 stays.
- `adguardhome-sync.nix` stays as it is. Its unit logs into the GL.iNet
  replica with curl at start to obtain a session cookie and then renders its
  config with `envsubst`; that is a real `preStart`, not an env file, and the
  compose wrapper is the least of it.

- Files: three modules.
- Proof: not a no-op. Per host, the W0 `--units` diff shows each `X.service`
  replaced by `docker-X.service`, and the rendered container environment
  matches the old compose environment key for key.
- Hosts: galactica and pegasus switch (memory-alpha's agents live in
  `homelab-stacks`, outside this repo). pegasus only for its Scrutiny
  collector; its Beszel agent is #248.
- Depends on: #207, #248; W8 only for consistency of shape.
- PR title: `[galactica, pegasus] …`.

### W11. NFS client mounts

`homelab.nfsMounts.<path> = { export; extraOptions ? []; }` with the fleet's
eleven default options. memory-alpha's two mounts and bambuddy's library mount
use it; bambuddy's missing `rsize`/`wsize`/`async`/`nconnect` become either an
explicit opt-out or are adopted, and the PR says which. serenity already has
the darwin counterpart, `modules/darwin/nfs-mounts.nix`
(`services.macNfsAutomounts`, refined in #269), so the NixOS module takes the
same per-mount fields (`mountPoint`, `export`, `options`) and the two read
alike even though the option names follow each platform's convention.

- Files: new `modules/nixos/nfs-mounts.nix`, `hosts/memory-alpha/
  configuration.nix`, `bambuddy.nix`.
- Proof: no-op if the options are kept per mount; otherwise the W0 `--units`
  diff shows only the three `.mount` units.
- Hosts: memory-alpha if options change.
- Depends on: W0.

### W12. Registry coverage

From `docs/FLEET-REGISTRY.md`: a wildcard-group scope so `*.maker`, `read.*`
and `*.3dp` come from the registry; host identities (`galactica`/`tower`/
`arr`, `hopper.internal`) from `hosts.nix`; and the rewrites-snapshot flake
check, the roadmap's "CI no-op guard". After this, galactica's hand-written
rewrite list is empty, the `maker` group in W7 collapses into the registry,
and W7's assertions extend to wildcard groups.

- Files: `fleet/*.nix`, `modules/nixos/fleet.nix`, `configuration.nix`,
  `modules/nixos/traefik.nix`, `checks/rewrites-snapshot/`,
  `.github/workflows/nix-check.yml` (a build step for the new check).
- Proof: no-op on galactica via the W0 CI table (rewrite set identical,
  compared sorted).
- Hosts: none.
- Depends on: W7, #232.

### W13. Pi era-1 modules: delete, after the resolver rebuild decision

`hosts/hopper/DECISIONS.md` §5 says the Pis return as ephemeral resolver
replicas and that the module set must be trimmed to resolver plus Tailscale.
Once that decision is executed, `beszel.nix`, `ntfy.nix`, `uptime-kuma.nix`,
`homepage.nix`, `speedtest-tracker.nix`, `traefik-local.nix`,
`traefik-hamilton.nix` and the rootless-Docker assumptions in them are
deleted. The Pis import `dns.nix` with `adminRoute` (W7) and the shared
Traefik module (W6) for that one pair, or no Traefik at all if the AdGuard UI
is reached over Tailscale only. `nut.nix` is deleted after W14 salvages it.

- Files: eight modules, two `configuration.nix`, `rpi-common.nix` stays.
- Proof: hopper and hamilton toplevels change; nothing else does.
- Hosts: the Pis, as part of their rebuild.
- Depends on: W1, W6, W7, W14, and the owner's decision in hopper DECISIONS
  §5 item 1.

### W14. NUT: galactica serves the UPS already; salvage the notify path

#294 made galactica the UPS server with a hand-written `power.ups` block in
its `configuration.nix` (`netserver`, `usbhid-ups`, `monuser`, listening on
the LAN, firewall open), and memory-alpha's `nut-client.nix` already points
at it. The server module this item planned has no second consumer: hopper's
`nut.nix` is dead config waiting on W13, and #304 (open) gives pegasus NUT in
standalone mode for the desk UPS, on loopback, so it serves no other host.
What remains is one shared piece, upsmon's notifications through
`homelab.alerts` (#209) instead of `nut.nix`'s own curl script, as a small
notify hook galactica sets and hopper loses with W13.

- Files: `hosts/galactica/configuration.nix` (the notify hook); `nut.nix`
  is deleted by W13.
- Proof: galactica changes only in the upsmon notify path (W0 `--units`).
  A W26 test with NUT's `dummy-ups` driver and a stub listener asserts that
  an on-battery event reaches `homelab.alerts`.
- Hosts: galactica switches.
- Depends on: #209; W13 deletes hopper's copy afterwards.

### W15. Move `service-hardening.nix` out of the host directory

`hosts/galactica/service-hardening.nix` is a generic systemd hardening set.
It moves to `modules/nixos/service-hardening.nix`, flat like every other
module, and the two importers update.

- Proof: no-op on galactica.
- Depends on: W0.

### W16. `modules/home/desktop.nix`

#40 step 4, still valid but smaller than #40 counted: the Home Manager
package overlap between pegasus and serenity is `sl`, `claude-code`,
`freeipmi`, `expect` and `unzip`, plus, since #279, an identical Go toolchain
block (`programs.go.enable` and `~/go/bin` on the session path). Java is
`programs.java` on both but with different JDKs (21 on pegasus for tech
screens, 25 on serenity), so it stays per host or becomes the module's one
parameter. `nmap`, `sops` and `_1password-cli` are
system-level on pegasus (`environment.systemPackages`, `common.nix`,
`programs._1password`) and moving them into Home Manager would change its
profile. GUI apps stay per host for the cask-versus-nixpkgs reason #40
records.

- Proof: no-op on pegasus and serenity.
- Depends on: W0; #129 landed or closed first. Independent of
  everything else.

### W16a. Shared terminal settings: `modules/home/kitty.nix`

The one place where "written once" pays off across pegasus and serenity
today is settings, not packages: `modules/home/common.nix` sets the fleet's
kitty colours in `programs.kitty.settings`, but nothing enables kitty on
serenity, whose kitty is the Homebrew cask, so the Mac gets none of it. A
shared module takes pegasus's kitty layout and keybindings and `common.nix`'s
colours, sets `programs.kitty.enable = true`, and on darwin `package = null`
so the cask keeps supplying the app. pegasus keeps its `shell`/`SHELL` lines.
The kitty comment in `modules/darwin/homebrew.nix` is corrected: Home
Manager's `targets.darwin.copyApps` (default on at serenity's
`stateVersion`) addresses the Spotlight indexing it cites.

A shared GUI *roster* was assessed and rejected: fourteen apps overlap, eight
are cask-only under different names, four carry pegasus-only GPU or version
overrides, and a roster makes nothing shorter. Revisit only if a third
desktop host appears. The real parity gap is the apps serenity has outside
nix (calibre, filebot, arduino-ide, proton-vpn, dropbox, zoom and others
under "Replicated from Serenity's /Applications" in pegasus's `home.nix`);
that is a list to decide cask-or-none on, not a module.

- Files: `modules/home/kitty.nix` (new), `modules/home/common.nix`,
  `hosts/pegasus/home.nix`, `hosts/serenity/home.nix`,
  `modules/darwin/homebrew.nix` (comment).
- Proof: no-op on pegasus (W0). On serenity, Home Manager gains
  `~/.config/kitty/kitty.conf` and nothing else; check that the ctrl+shift
  binds do not collide with macOS cmd binds.
- Hosts: serenity switches.
- Depends on: W0, W16.
- PR title: `[serenity] …`.

### W17. Lint and convention checks in CI

Two halves. The tooling half is merged as #257: `checks.x86_64-linux.lint`
(`checks/lint/`) runs shellcheck at warning severity as bash, actionlint,
deadnix with `--no-lambda-pattern-names` (otherwise every unused `lib`,
`pkgs` or `config` in the mandated module signature is a finding) and statix
with W20 `repeated_keys` disabled (the repo writes `boot.loader.x` and
`boot.binfmt.y` as separate keys so each carries its comment). One CI step
builds it right after the Nix install, before evaluation. The ten findings
on `main` were fixed in the same PR, and every host's toplevel drvPath was
shown identical on `git archive` exports of both trees.

The convention half is the rest of this item: the mechanical rules of
`CLAUDE.md` that no off-the-shelf tool knows, as a fast job in
`nix-check.yml` before the Nix install, so it answers in seconds and the
reviewer never spends a round on it:

- PR title scope against touched paths: a `[pegasus]` PR that edits
  `modules/nixos/` or `modules/home/` is misfiled; `/dashboard`, `/dns` and
  `/dhcp` suffixes present when and only when the matching entries change.
- A new `MANUAL-STEPS.md` section is keyed `## #<N>` with N the PR's own
  number, and its pending steps are `1. [ ]` checkboxes.
- Serial masking in the files that must mask (`*` plus four, with the
  disko and niri exceptions `CLAUDE.md` names).
- The existing dated-comment lint made blocking on *added* lines only, so the
  backlog stays a warning and new ones cannot land.
- Added Markdown lines over 80 columns, which was the one blocking finding
  in #219's four review rounds.

Any finding class a reviewer raises twice becomes a check here; a running
list of past findings is not kept. A formatter (nixfmt, RFC style) is a
separate decision: 88 of 109 `.nix` files would change, so adopting it is one
`[all]` reformat commit timed for when the open-PR queue is short, with the
check applying only to files a PR touches until then (decision 9).

- Files: `.github/workflows/nix-check.yml`, `.github/scripts/conventions.sh`;
  `checks/lint/` is #257.
- Proof: run against the diffs of the last twenty merged PRs. The ones that
  needed a follow-up doc commit for one of these reasons flag; the others
  pass. Fixtures for each rule under `checks/conventions/`.
- Hosts: none.
- Depends on: nothing now; #257, the lint half, is merged.

### W18. Review tiers and delta re-reviews

`merge-after-review` reads the W0 table and the diff's paths and picks the
review shape:

- One host changed, no file under `modules/` touched: one reviewer, the
  project's default subagent model, the same prompt.
- A shared module touched or two or more hosts changed, or any item this
  plan marks runtime: the Opus adversarial review as today.
- A fix round that changed only markdown gets a *delta* review: a new
  reviewer, given the previous findings and the fix diff, asked whether each
  finding is resolved. Any `.nix` change in the round means a full review.

The skill is executable markdown, so this is an `[all]` PR, not a doc commit.

- Files: `.claude/skills/merge-after-review/SKILL.md`.
- Proof: replay on three merged PRs: one single-host, one shared-module, one
  with a doc-only fix round. The tier chosen matches what the PR actually
  needed.
- Hosts: none.
- Depends on: W0, for the table.

### W19. Run-book sections with fixed slots and runnable checks

A `MANUAL-STEPS.md` section template in `CLAUDE.md`: preconditions, switch
order, verify, rollback, owner steps. A reviewer checks filled slots rather
than free prose. Every *verify* step is a command in a fenced block with the
line it should print, so the deployer runs it instead of reasoning about it.
The follow-ups after #244 (bytes versus units from `systemctl show`, the
first-run delay) are the kind of thing running the step would have shown.
An extractor that runs a section's fenced checks on the host is a possible
later step, not part of this item.

- Files: `CLAUDE.md`; the template applied to the next new section, not
  retrofitted.
- Proof: the next three runtime PRs use it, and their review
  rounds carry no run-book wording findings.
- Hosts: none.
- Depends on: nothing.

### W20. nixflix from upstream; indexer list as a runtime sops file

galactica's `DECISIONS.md` §10 already names the exit: upstream as the input,
the indexer list behind a runtime file. The correction worth recording: the
indexer *credentials* are already sops values passed as `{ _secret = path; }`.
What the private fork hides is which trackers are used, and upstream needs
`name` and `schemaName` at eval time, so no sops template can hide them
today. The fix is a small upstream option, `nixflix.prowlarr.config.indexersFile`
(nullable path), read at runtime, validated with `jq`, failing closed when
the file is missing, unreadable, invalid or empty so a decrypt failure cannot
repeat the #197 wipe. Upstream has no such option yet, in 7.2.0 or on its
`main` (2026-12-31). The whole list then becomes one opaque sops value,
`nixflix/indexers`, with `restartUnits = [ "prowlarr-indexers.service" ]`
since a list edit no longer changes the unit's store path.

Three steps, in order, so the module code at the end is exactly what was
rehearsed: contribute `indexersFile` upstream; do a normal fork bump to an
upstream commit that contains it and switch galactica on the fork (indexers
still from Nix, so nothing about them changes; the §10 reconciler check
covers whatever upstream added after 7.1, which must not be mixed into the
input swap); then swap the input to
`kiriwalawren/nixflix` at that same commit and move the list into sops. The
fork stays as the public release canary (26.11 now), since upstream CI only
runs on unstable: merge upstream into the fork, wait for its CI, pin this
repo to the upstream commit the merge brought in. Pinning discipline is
unchanged. Do not build a `mkForce` copy of the reconciler unless upstream
refuses the option.

Where the 26.11 upgrade leaves this: `main` is on nixflix 7.1 through
nixflix-exp#6, so 4.0.0's loopback-bind default is already dealt with. 7.2.0
has since added `<app>-importlists` and `<app>-releaseprofiles`, which delete
what is not declared, and deprecated `nixflix.sonarr-anime`, which galactica
uses. The fork also still holds one module change besides `galactica/`: a
longer *arr API wait (300 attempts, 360 s start timeout). §10 says the exit
has to send it upstream or carry it here.

What it buys: CI without `NIXFLIX_EXP_TOKEN`, no private input for
galactica (the `nixflix/githubAccessToken` secret and the `nix.conf`
`!include` go), every session evaluating galactica, and a flake anyone can
`nix flake check` and borrow from. At the switch only `prowlarr-indexers`
re-runs; if every `name` matches, each indexer is updated in place and
nothing is deleted or re-synced.

- Files: `flake.nix`, `flake.lock`; `hosts/galactica/nixflix.nix`;
  `.github/workflows/nix-check.yml`, `update-apps.yml`;
  `.claude/hooks/flake-check-sandboxed.sh` (comment); `CLAUDE.md` (last
  Workflow bullet); `hosts/galactica/DECISIONS.md` (a §10 successor);
  `hosts/galactica/MANUAL-STEPS.md` §#<PR>; this document's §1.
- Proof: W0 against the base shows galactica changing only in
  `prowlarr-indexers` and `nix.conf` (and in the *arr units, if the longer
  API wait is not upstream by then), every other host unchanged; CI green
  with the `NIXFLIX_EXP_TOKEN` secret deleted; a session without
  `nixflix-exp` evaluates galactica; after the switch,
  `journalctl -u prowlarr-indexers -b` shows every indexer updated and none
  deleted.
- Hosts: galactica switches.
- Depends on: the upstream `indexersFile` PR merged; the fork bump that
  contains it switched first; W0.
- Owner steps (the PR's MANUAL-STEPS section): open the upstream PR from a
  branch cut from `upstream/main`; the fork bump and switch; add
  `nixflix/indexers` to `secrets/galactica.yaml` with names copied exactly,
  before the switch; switch and check the journal and Prowlarr's Test All;
  delete the Actions secret and revoke the PAT, drop
  `nixflix/githubAccessToken`; delete `galactica/` from the fork, scrub it
  from the fork's git history, then make the fork public.
- PR title: `[galactica] nixflix from upstream; indexer list from sops`.

### W21. nvfetcher for the hand-maintained source pins

The pins that drift silently today are not flake inputs. They are
`version` + `hash` pairs written by hand in `.nix` files: the Jellyfin
PreTranscode `.dll` and the askimo `.deb` and suwayomi `.jar` from GitHub
releases, ticktick from CloudFront, the Opera CDN override in `flake.nix`
(the one pin with a bumper already: `.github/scripts/opera-bump.sh`, run from
`update-apps.yml` since #277),
dankcalendar's master commit, and the tag pins for olla and the
open-bamboo-networking trio. nvfetcher gives them the shape the app lane
already has: intent declared once in `nvfetcher.toml` (a version source,
such as "latest GitHub release" or a regex over a download page, and a
fetcher with `$ver`), a generated `_sources/generated.nix` nobody edits, and
a scheduled job that regenerates it and opens a PR with the version-change
list. Package files read `sources.<name>.src` and `.version` instead of
carrying literals.

Flake inputs stay in `flake.lock`; nvfetcher is not for them. olla's Go
`vendorHash` is outside what nvfetcher computes (it handles Cargo locks, not
Go vendoring), so olla pairs with `nix-update` or keeps a manual TOFU step.
The regex version sources (ticktick, Opera) are the brittle part: they break
loud when a vendor page changes, which is the right failure. Opera's bespoke
script is the precedent and the test case: nvfetcher replaces it with a
`src.webpage` entry over the same CDN listing, or the script stays if the
generic tool proves clumsier for that one pin.

npins was assessed for the same question and rejected: of the 21 flake
inputs only two frozen theme sources would fit, it pins source trees and
ignores GitHub release assets by design, and it would add a second lock file
and a fetch path outside the sandbox's git+https rewrite.

- Files: `nvfetcher.toml`, `_sources/` (generated), the eight package sites
  above, a second job in `.github/workflows/update-apps.yml` (or its own
  `update-sources.yml`) that runs `nvfetcher --changelog`, builds the new
  fixed-output derivations the way `lane-uncached.sh` does, and opens an
  `[all] Bump sources` PR separate from the app-lane bump; a keyfile line
  giving nvchecker the workflow's GitHub token.
- Proof: no-op on every host when the generated versions equal today's
  literals (W0). The job's first run opens a PR whose changelog lists only
  the pins that are actually behind; every new hash fetches in CI.
- Hosts: none for the adoption itself; later bump PRs switch whichever host
  owns the package, under that host's scope.
- Depends on: W0. Independent of everything else; Wave 1.

### W25. deploy-rs for push deploys

Decision 6, settled: deploy-rs replaces both the parked Colmena hive (#84,
which closes) and bare `nixos-rebuild --target-host` for every deploy a
person pushes, as distinct from the pull deploys comin (W24) may take over on
the automatic tiers. The push cases: Pi first boots and rebuilds
(`hosts/hamilton/DEPLOY.md`'s `--build-host memory-alpha` recipe), galactica
(never unattended), and any host in comin's `manual` tier when the owner
deploys from pegasus or serenity.

What it buys, from its README: magic rollback, which reverts the activation
unless the deployer reconnects within `confirmTimeout` (30 s by default), so
a change that breaks SSH, Tailscale or the firewall undoes itself;
`autoRollback` on a failed activation; `remoteBuild` per node, so the Pis'
aarch64 closures build where the deployer points; `activate.darwin` for
serenity; `sshUser`, `sudo` and `interactiveSudo` per node, which matters
where sudo wants a hardware key; and `deployChecks`, which validate the
`deploy` output under `nix flake check`. Nodes point at
`self.nixosConfigurations.<host>`, so `mkHost` (W4) is unaffected.

Limits: activation is `switch-to-configuration switch` unless the CLI gets
`--boot`, which is in 1.0.0 though not in its README. A deploy meant to take
effect at the next reboot can use that, `nixos-rebuild boot` or comin's
`boot` operation, but `--boot` skips magic rollback, and a reboot-and-unlock
flow is a separate script change. Magic rollback needs the deployer to stay
up and SSH back in to confirm, which from a phone means pegasus or
serenity. nixpkgs 26.11 carries deploy-rs 1.0.0; take the flake input for its
`lib` and the binary from `pkgs.deploy-rs` through the usual overlay, which
avoids rebuilding the Rust crate on every machine.

- Files: `flake.nix` (`deploy-rs` input, `deploy.nodes`, `checks` from
  `deployChecks`); `modules/home/fleet-aliases.nix` (W3) gains
  `deploy-<host>` aliases on the admin boxes; `hosts/hopper/DEPLOY.md` and
  `hosts/hamilton/DEPLOY.md` replace the `--target-host` recipe.
- Proof: `nix flake check` runs `deployChecks`; a no-op deploy to pegasus
  activates and confirms; on majel, a deliberate change that closes SSH is
  rolled back by magic rollback within the timeout.
- Hosts: none change by adoption; every later pushed deploy goes through it.
- Depends on: W0; W3 for the aliases; majel (#253) as the first target.
  Independent of W24.

### W26. VM tests for the shared modules

W0 proves a refactor changed nothing. Nothing in this plan proved that a
behaviour change works before a physical host ran it: W9's proof was a diff
of unit names and a comparison of rendered config, which shows what changed
and not whether Traefik still routes. This item closes that for the modules
a NixOS VM can hold. Each test boots a synthetic host, never a real host's
configuration, imports the shared module with a small fixture, and asserts
the module's contract from the outside.

It lands before W6 so the Traefik test exists first and the rename has to
keep it green. Two tests come with this PR, against code already on `main`:

- **Traefik.** Import `traefik-galactica.nix` with one flat route and one
  wildcard group pointing at a stub upstream on loopback. Request each name
  over HTTPS and assert the stub's body comes back; assert an unknown name
  does not route. Traefik serves its default certificate when issuance
  fails, so routing is tested and issuance is not: the resolver's name and
  each router's `domains` are asserted from the rendered config instead.
- **Docker networks.** Two consumers of one `homelab.dockerNetworks` entry
  start at once and both come up; then `docker network prune -f` runs and a
  restarted consumer comes back. That is #263's bug as a regression test.

What a VM test cannot have shapes the fixtures. There is no network, so
images come from `dockerTools` and are loaded from the store, and the
socket proxy's image is replaced by a stub. There is no host key, so the
sops fixture is built by a derivation that generates an age key and
encrypts a dummy secrets file with it at build time; no key is committed,
which keeps CLAUDE.md's rule. Tailscale, borgmatic against BorgBase, the
Beszel and Arcane agents and anything else that needs its far end are out
of reach and stay host-tested.

The rule for later items: a PR that changes the behaviour of a shared
module adds or extends that module's test in the same PR. W8, W9 and W14
name theirs. A pure refactor proven by W0 needs none.

- Files: `checks/vm-traefik/`, `checks/vm-docker-networks/`, a shared
  fixture file for the stub upstream, stub image and sops fixture,
  `flake.nix` (the two `checks.x86_64-linux.*` outputs), a `vm-tests` job in
  `nix-check.yml` beside the memory-alpha build and skipped on docs-only
  changes, a line in CLAUDE.md's Layout and Workflow sections.
- Proof: both green on `main`. Each is shown to fail for the right reason:
  the Traefik test goes red with a route's upstream port changed, the
  network test goes red on #263's parent commit. The job's first run prints
  `test -w /dev/kvm`; `install-nix-action` is expected to enable KVM on the
  hosted runner, and if it does not, the tests run on pegasus from
  `prebuild` instead and the CI job only evaluates them.
- Hosts: none.
- Depends on: nothing. It goes first in Wave 2, or anywhere in Wave 1.

### Deferred: deployment and test automation (W22 to W24)

The owner is deferring the decisions in these three items until closer to
implementation. They are recorded so the shape and the prerequisites are not
lost; nothing below is scheduled, and the tiers and tools named are the
assessment's recommendation, not a settled choice (decision 10).

The assessment's frame: every deploy today is a person typing `npullnrs`
on the host. Push tools (`--target-host`, deploy-rs, Colmena) need a machine
holding root SSH to every host, which from a phone means CI, and a fleet
deploy key in a public repo's Actions secrets is the wrong trade. Pull fits
how the owner works, and `modules/nixos/prebuild.nix` (#244) already does
the hard half on pegasus: hourly fetch, evaluate and build under memory caps,
GC root, notification. The missing step is the switch, and the owner's
current lean is comin for it (W24). Two rules hold
whatever is chosen: automation never reboots the three LUKS hosts (a switch
needs no unlock; a reboot does, so a kernel or initrd change switches and
notifies "reboot pending"), and `system.autoUpgrade` is unsuitable because
`allowReboot` reboots on exactly those changes with no health check and no
rollback. `MANUAL-STEPS.md` preconditions are prose no tool can read, so
automation needs two machine signals first: W22 and a declarative hold.

### W22. sops key-presence check (deferred)

sops keeps key names in plaintext, so a check can evaluate each host's
`config.sops.secrets` (`key`, `sopsFile`) and the placeholders in
`sops.templates`, and assert every key path exists in `secrets/<host>.yaml`.
Evaluating beats grepping because it catches computed keys. This is the most
common "before first switch" owner step (#197, #200, #248) caught at CI time
instead of at activation. Independent of any deploy decision and useful on
its own; deferred only because it was assessed alongside the rest.

- Files: `checks/sops-keys/` (an eval script plus `yq`), `flake.nix`,
  a step in `.github/workflows/nix-check.yml` beside W17's checks.
- Proof: green on `main`; fails on a fixture with one key deleted; replayed
  against #197's tree before its secrets landed, fails.
- Hosts: none.
- Depends on: nothing.

### W23. VM tests: initrd unlock and switch-twice (deferred)

Two NixOS VM tests for the failure classes this fleet has actually had at
switch or reboot time, run as a separate KVM job so they parallelise the
memory-alpha build. (1) Import `luks-remote-unlock.nix` into a VM with a
LUKS root and assert port 2222 answers over DHCP and the passphrase unlocks;
this is the one failure that turns automation into a site visit. (2) Start
a unit as a non-root UID owning a tmpfiles `d` directory, run
`switch-to-configuration` again, assert the owner and that the service still
runs (#221's MariaDB lockout). These two are host-lifecycle tests; the
shared modules' own behaviour is W26, which is scheduled and which this
item reuses for its harness and CI job. VM tests have no network, so the
compose-in-systemd agents are tested for their systemd wiring only.

- Files: `checks/vm-luks-unlock/`, `checks/vm-switch-twice/`, a KVM job in
  `nix-check.yml`.
- Proof: green; the unlock test goes red with the
  `99-ethernet-default-dhcp` network removed; the switch-twice test goes red
  on #221's parent commit.
- Hosts: none.
- Depends on: W26, which sets up the harness and the KVM job and confirms
  KVM on the runner.

### W24. Pull deploy with comin (deferred; owner leans yes)

The owner's current position: comin is the right shape, with the accepted
limitation that it never reboots. A kernel or initrd change is activated by
the switch and takes effect at the next reboot the owner performs, which on
galactica, memory-alpha and pegasus is also the LUKS unlock. That is the
behaviour wanted anyway (see the frame above), so the limitation costs
nothing.

Read against comin's current module (nlewo/comin `main`, 2026-11), the
assessment's three objections mostly dissolve:

- *No memory caps.* comin's own unit is an ordinary systemd service, so the
  host sets `MemoryMax` on `systemd.services.comin` to cap evaluation (the
  figure to copy is `services.prebuild.memoryMax`, which #260 tuned on
  pegasus), and
  the build itself runs in `nix-daemon` under the existing `nix.settings`
  cores and max-jobs limits, which is where prebuild's caps already bite.
  `evalTimeout`, `buildTimeout` and `buildAttemptsLimit` bound the rest.
- *Knows nothing about MANUAL-STEPS.* True, and the answer is two-part:
  W22 keeps a PR with missing secrets from merging at all, and
  `deployConfirmer.mode` (`without`, `auto` with a delay, or `manual`) is set
  per host in the *running* configuration, so a host whose owner steps are
  common simply never switches without a confirmation. A hold option in the
  new configuration cannot gate its own deployment, so the hold lives in the
  confirmer, not in the PR.
- *A third-party input.* Still true. comin is pinned like every other
  input, has a nix-darwin module (so serenity can take it too), signed-commit
  verification (`sshAllowedSignersPath`), a Prometheus exporter, and
  `postBuildCommand`/`postDeploymentCommand` hooks that carry the commit,
  generation and status for ntfy via `homelab.alerts`.

What comin adds that prebuild cannot: `testing-<hostname>` branches
deployed with `switch-to-configuration test` (no bootloader entry, gone at
the next boot), a deployment and boot-entry retention policy, and refusal of
force-pushed `main`. What prebuild keeps: building every open PR branch so
the store is warm and `nrs` is instant; comin's builder finds those paths
already built. The one gap comin leaves is automatic rollback on a failed
health check: `postDeploymentCommand` sees `COMIN_STATUS`, so a health script
can `switch-to-configuration switch` the previous profile itself, which is
the part this item has to write.

The per-host shape, deferred with decision 10 but drafted against comin's
modes: majel `without` from the day it joins, as the canary, since it holds
nothing stateful (Home Assistant is deferred) and runs without LUKS, so a
change that needs a reboot also lands there first; an agent session deploys
to it by pushing a `testing-majel` branch, which comin applies with `test`
and which a reboot discards; hopper and hamilton
`without` once ephemeral (§5), pulling the aarch64 closure from memory-alpha;
memory-alpha `auto` with a delay and the health hook, after a canary month on
majel; pegasus `manual` with `services.comin.desktop` notifications and a
one-command confirm; serenity `manual` through the darwin module; galactica
`manual`, or comin not installed there at all, since nothing on it should
switch unattended.

- Files: `flake.nix` (the `comin` input), `modules/nixos/comin.nix` (a
  `homelab.deploy` wrapper: confirmer mode, `MemoryMax`, the health and
  notify hooks, signed-commit trust), `modules/darwin/comin.nix`,
  `modules/nixos/prebuild.nix` (keeps branch prebuilds; drops nothing yet),
  `docs/PREBUILD.md` or a new `docs/DEPLOY.md`, a MANUAL-STEPS section per
  host it reaches (the commit-signing setup is an owner step).
- Proof: on pegasus in `manual` mode, a merged no-op produces a build and
  no prompt; a real change prompts and switches on confirm; a
  `testing-pegasus` branch deploys with `test` and vanishes at reboot. On
  memory-alpha, a deliberately failing unit makes the health hook switch
  back to the previous generation and notify.
- Hosts: majel first, then pegasus, memory-alpha and the Pis; galactica
  only in `manual` mode, if at all.
- Depends on: W0, W22, W4, majel joined (#253); the Pis also on the hopper
  §5 rebuild; and decision 10 for the per-host modes.

## 4. Dependency graph

PR nodes are the open pull requests this plan waits on. The dashed node is a
decision only the owner can make. Dashed edges are soft: the later item works
without the earlier one but is simpler after it.

```mermaid
graph TD
  classDef pr fill:#eef,stroke:#669,color:#000
  classDef decision fill:#fff,stroke:#999,stroke-dasharray:4 3,color:#000
  classDef runtime fill:#fee,stroke:#966,color:#000
  classDef deferred fill:#f6f6f6,stroke:#aaa,stroke-dasharray:2 2,color:#555
  classDef done fill:#e4f3ea,stroke:#2f7d4f,color:#000

  P280["#280 NixOS 26.11 upgrade: merged"]:::done
  P105["#105 shared LE options"]:::pr
  P107["#107 registry Phase 1"]:::pr
  P232["#232 registry follow-ups"]:::pr
  P205["#205 SSH keys only"]:::pr
  P207["#207 galactica socket proxy"]:::pr
  P208["#208 memory-alpha socket proxy"]:::pr
  P209["#209 homelab.alerts"]:::pr
  P139["#139 nrebuild.sh aliases"]:::pr
  P141["#141 Home Assistant (last)"]:::pr
  P253["#253 majel joins the fleet"]:::pr
  P129["#129 Syncthing peers"]:::pr
  PiDecision(["Pi resolver rebuild decision<br/>hopper DECISIONS §5"]):::decision
  UpstreamPR(["upstream nixflix indexersFile PR"]):::decision

  W0["W0 eval-diff script + CI job"]
  W1["W1 Tailscale module"]
  W2["W2 Borgmatic module"]
  W3["W3 Fleet aliases HM module"]
  W4["W4 mkHost + host boilerplate"]
  W5["W5 Docker networks: done, #263"]:::done
  W6["W6 Traefik module, galactica"]
  W7["W7 galactica routes from registry"]
  W8["W8 Proxied-container helper"]
  W9["W9 memory-alpha onto Traefik module"]:::runtime
  W10["W10 Agents off compose"]:::runtime
  W11["W11 NFS mounts option"]
  W12["W12 Registry coverage + CI guard"]
  W13["W13 Delete Pi era-1 modules"]:::runtime
  W14["W14 NUT notify hook"]:::runtime
  W15["W15 Move service-hardening"]
  W16["W16 home/desktop.nix"]
  W16a["W16a Shared kitty settings"]:::runtime
  W20["W20 nixflix from upstream + sops indexers"]:::runtime
  W21["W21 nvfetcher for in-tree pins"]
  W25["W25 deploy-rs for push deploys"]
  W26["W26 VM tests for shared modules"]
  W22["W22 sops key-presence check (deferred)"]:::deferred
  W23["W23 VM tests (deferred)"]:::deferred
  W24["W24 Pull deploy with comin (deferred)"]:::deferred
  P257["#257 checks/lint: merged"]:::done
  W17["W17 Lint + convention checks"]
  W18["W18 Review tiers + delta re-reviews"]
  W19["W19 Run-book slots + runnable checks"]

  W0 --> W1
  W0 --> W2
  W0 --> W3
  W0 --> W4
  W0 --> W11
  W0 --> W15
  W0 --> W16
  W16 --> W16a
  W0 --> W20
  W0 --> W21
  W0 --> W25
  W3 -.-> W25
  P253 -.-> W25
  P280 --> W0
  W22 --> W24
  W0 --> W24
  W4 --> W24
  W5 -.-> W23
  W23 -.-> W24
  PiDecision -.-> W24
  UpstreamPR --> W20
  W0 --> W18
  P257 --> W17
  W17 -.-> W18

  P139 -.-> W3
  P129 --> W3
  P129 --> W16
  P205 --> W4
  W2 -.-> W4
  P107 --> P232
  P105 --> W6
  W26 --> W6
  W26 --> W9
  W26 -.-> W8
  W26 -.-> W14
  W26 -.-> W23
  W5 --> W6
  W6 --> W7
  P107 --> W7
  P232 --> W7
  W5 --> W8
  W7 --> W8
  W6 --> W9
  W7 --> W9
  P208 --> W9
  W9 --> P141
  W8 -.-> P141
  P253 --> W24
  P207 --> W10
  P248["#248 pegasus Beszel agent"]:::pr
  P248 --> W10
  W8 -.-> W10
  W7 --> W12
  P232 --> W12
  P209 --> W14
  W1 --> W13
  W6 --> W13
  W7 --> W13
  W14 --> W13
  PiDecision --> W13
```

## 5. Sequence

Three waves. Items inside a wave are independent and can go in any order or
in parallel sessions.

**Wave 1, mechanical, all no-ops.** W0 first, so every later PR, including the
open ones, gets its CI table. Then merge #105, #107, #232, #205
(after #107), #207, #208, #209, #248; decide #139; land or close #129.
Then in any order W1, W2, W3, W4, W11, W15, W16. Each is one
`[all]` PR proven by W0, switched at leisure since nothing changes on the
hosts. W17, W19, W21 and W25 go anywhere in this wave, W18 as soon as W0
has produced its first tables; all five touch no host and pay back on every
later PR.

**Wave 2, galactica's Traefik.** W26, then W6, then W7, then W8, then W12;
#263 already did W5's work. W26 adds tests and changes no host. The other
four are no-ops on galactica, proven by the W0 CI table, with W26's Traefik
test green at every step.

**Wave 3, runtime changes, one host per PR.** W9 (memory-alpha's edge), W10
(agents on galactica and pegasus), W14 (the upsmon notify hook, now that
galactica serves the UPS), W13 when
the Pis are rebuilt, W16a (serenity's kitty), and W20 once the upstream
nixflix option has landed and the fork bump that carries it has been
switched. Each carries a deploy checklist in the PR body and a
`MANUAL-STEPS.md` section keyed by its PR number. Home Assistant (#141) is
the last piece of software to migrate and comes after everything above; its
host is open, since porting it to majel is deferred.

**Deferred, not in any wave.** W22, W23 and W24 wait on decision 10. W22
could join Wave 1 at any time if the owner wants the secrets check on its
own.

## 6. Not in scope

- Pegasus's desktop modules (`desktop-*`, `nvidia`, `gaming`, `performance`,
  `keyring`, `dankcalendar`, `dux-files`, `hushmic`, `nzxt-kraken`,
  `monitor-speakers`, `ollama`, `olla-router`, `keyboards`, `mouse-tools`,
  `printing`, `yubikey`, `virt-manager`): single consumer, host-shaped,
  correctly in `modules/` for readability. Nothing to extract.
- `luks-remote-unlock.nix`, `letsencrypt.nix`, `smart.nix`,
  `serial-console.nix`, `btrfs-snapshots.nix`, `rpi-common.nix`, `motd.nix`:
  already shared, leave alone.
- GUI app parity between pegasus and serenity: a roster problem, not a module
  problem (#40 step 5).
- `withBambuddyCa` in `flake.nix` and `modules/darwin/slicer-certs.nix`: two
  platforms' implementations of one idea, correctly separate.
- Generalising `traefik-local.nix`, `traefik-hamilton.nix` or any other Pi
  era-1 module: they are W13 deletions.

## 7. Open decisions

1. [ ] **#139 first or W3 first.** Recommendation: #139 first, so W3 generates
   the final alias shape once.
2. [ ] **W1 on hamilton.** Keep `ssh = false` for a strict no-op, or accept
   the change and turn Tailscale SSH on there like every other host.
   Recommendation: accept it, in W1's PR body as its one non-no-op line.
3. [ ] **W7's upstream location.** Port in the registry entry versus port in the
   service file joined by name. Recommendation: service file, as written above,
   so a port change is one edit where the service is defined.
4. [x] **W9 timing relative to #141.** Settled: after. Home Assistant is the
   last piece of software to migrate into the fleet, so #141 is rebased onto
   the shared Traefik module and the W8 helper once both exist, and W9 does
   not wait on it. Porting it to majel is deferred (2026-12-25); majel is
   the canary instead, and #141's host is decided when it lands.
5. [x] **W10's Beszel agent.** Native nixpkgs module or `oci-containers`.
   Settled by #248: the pinned nixpkgs has `services.beszel.agent` with an
   `environmentFile`, and pegasus runs it. W10 follows for galactica.
6. [x] **Whether #84 (Colmena) comes back after W4**, or deploys stay
   `nixos-rebuild --target-host`. Settled 2026-12-25: neither. deploy-rs
   takes every pushed deploy (W25), #84 closes, and comin (W24) stays the
   lean for pull under decision 10.
7. [ ] **W0's CI job as advisory or blocking.** Advisory as written. It could
   fail a PR whose title claims a refactor when the table shows a changed
   host, once there is a convention for marking refactor PRs.
8. [ ] **W18's single-host tier.** Whether a one-host, no-shared-module PR may
   skip the Opus review at all, or only drop to the cheaper model. The
   recommendation above is the cheaper model, never no review.
9. [ ] **nixfmt.** Adopt the RFC-style formatter with one reformat commit, or
   keep hand formatting. Recommendation: adopt, at the start of Wave 1 once
   the open-PR queue is short, since the reformat conflicts with every open
   PR that touches `.nix`.
10. [ ] **Deployment and test automation (W22 to W24).** Deferred by the
    owner until closer to implementation, with one lean recorded: comin is
    the pull tool, accepting that it never reboots, beside deploy-rs for
    pushed deploys (decision 6, settled). Settled on 2026-12-25: majel
    switches unattended, as the agent-controlled canary, without LUKS for
    now. Still open: which other hosts may ever switch unattended and under
    what health gate (the per-host confirmer modes in W24 are a draft); and
    whether W23's two host-lifecycle VM tests are worth their CI minutes.
    The module tests are not part of this question: W26 is scheduled.
