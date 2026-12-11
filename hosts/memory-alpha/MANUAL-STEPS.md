# memory-alpha — manual steps

Owner steps that config can't do. Pending items are numbered checkboxes;
history stays prose.

## 1. Bambuddy + Obico — owner steps before first switch

`bambuddy.nix` and `obico.nix` (PR #155) port two homelab-stacks compose stacks into Nix:
Bambuddy from the never-merged `feat/bambuddy-migrate-to-memory-alpha` branch,
Obico's ML API from `memory-alpha/obico` on `main`. The slicer sidecars
(`memory-alpha/orca-slicer-api`) follow in §2.

**Why memory-alpha, not galactica** (where the rest of the Maker group lives):
the printer network needs a spare NIC to parent an ipvlan on (`eth-secondary`,
pinned by MAC in `configuration.nix`), and failure detection runs vision
inference that wants this board's AVX-512/iGPU rather than galactica's 2012
Xeon. Bambuddy was confirmed not running anywhere before the port, so it starts
from an empty database.

**No `MFA_ENCRYPTION_KEY`.** Bambuddy uses it to encrypt TOTP and OIDC
secrets at rest. Left unset, Bambuddy generates `data/.mfa_encryption_key`
(mode 0600) on first start, and its own backup ZIPs carry that file. Pinning it
in sops would only keep it out of borg's copy, and Bambuddy's ZIPs bundle it
anyway. (The old compose stacks' `openssl rand -hex 32` was also the wrong
format: Bambuddy wants a Fernet key and ignores a hex string.)

**Jellyfin keeps priority.** Both containers run in `system-maker.slice`
(`configuration.nix`): CPU and IO weight 20 against Jellyfin's default 100. On
top of that, a 150% CPU quota caps the slice at 1.5 of the host's 8 threads,
so a busy Obico can't eat the package power budget (HARDWARE-MAP.md §4) that
Quick Sync transcodes share. The quota is deliberately stingy: raise it if
slicing or detection is too slow. Obico is CPU-only, so
the iGPU itself is never contended.

1. [ ] Router DHCP. The auto-assign pool is .100–.169, so .95–.98 need no
   exclusion. Delete the `memory-alpha-2` reservation on .98. The host no
   longer takes a lease on `eth-secondary` (NetworkManager leaves it
   unmanaged), and Bambuddy's .98 is static.
2. [ ] Run `id -u z` on memory-alpha and check it prints 1000. z's uid isn't
   pinned, and `bambuddy.nix` hardcodes `PUID=1000`. Then, on galactica,
   confirm uid 1000 can write `/tank/bambuddy_library`.
   Also confirm nothing on the LAN uses .80–.87. That is `bambuddy-lan`'s
   auto-assign range, and although nothing should auto-assign, it keeps
   accidents off live addresses.
3. [ ] Stop the compose Obico stack (Dockge, or
   `docker compose -f ~/homelab-stacks/memory-alpha/obico/compose.yaml down`).
   The Nix container reuses the name `obico-ml-api`, and Docker refuses a
   duplicate.
4. [ ] `nixos-rebuild switch` on memory-alpha, then on galactica (the
   dashboard entry and the `*.3dp.zjones.dev` AdGuard rewrite).
5. [ ] Verify the plumbing:
   ```sh
   docker info --format '{{.CgroupDriver}}'            # → systemd (--cgroup-parent needs it)
   systemd-cgls -u system-maker.slice                  # both containers listed
   docker network inspect bambuddy-lan --format '{{json .Options}}'
   #   → {"ipvlan_mode":"l2","parent":"eth-secondary"}
   systemctl status bambuddy-vp-ips                    # "VP addresses attached to …"
   docker exec bambuddy ip -4 -o addr | grep -E '192\.168\.8\.9[5-8]'   # four lines
   curl -sI https://bambuddy.3dp.zjones.dev | head -1
   docker exec bambuddy python3 -c "import urllib.request as u; print(u.urlopen('http://obico-ml-api:3333/hc/').read())"
   #   Obico has no Traefik route; only the proxy network reaches it
   ```
   From another LAN host, `ping` .95–.98 — all four should answer.
6. [ ] Restart resilience. Run the `docker exec … ip addr` check again after
   each of these:
   - `systemctl restart docker-bambuddy` (a planned restart).
   - `docker kill bambuddy` (a crash, so systemd's automatic restart does the
     work).
   A new container is a new network namespace, and `bambuddy-vp-ips` must
   have re-attached the three VP addresses both times.
7. [ ] Bambuddy UI (these are database settings, not env vars):
   - Settings → Network → External URL: `https://bambuddy.3dp.zjones.dev`
   - Settings → Failure Detection → Obico ML API URL: `http://obico-ml-api:3333`
     (same `proxy` network, so no Traefik hop is needed)
   - Add the physical printer, then Settings → Virtual Printer → VP-athena /
     VP-conway / VP-queue, bound to .95 / .96 / .97.
   - Home Assistant (optional): Settings → Network → Home Assistant,
     `http://homeassistant.internal:8123` with a long-lived token.
8. [ ] From a desktop slicer, send a small test file to each of .95, .96 and
   .97 in turn. Confirm each one lands in the matching VP's queue, not a
   different one. Bambuddy has shipped a bug that cross-wired VPs before.
9. [ ] homelab-stacks: delete `memory-alpha/obico/` and the dead
    `tower/bambuddy/`, and close `feat/bambuddy-migrate-to-memory-alpha`.

## 2. Slicer sidecars — owner steps before first switch

`slicers.nix` (the PR stacked on #155) ports homelab-stacks
`memory-alpha/orca-slicer-api` into Nix: `orca-slicer-api` and
`bambu-studio-api`, HTTP wrappers around each slicer's CLI that Bambuddy's
"Slice" action calls. Needs §1 done first.

**They run only on demand** (DECISIONS.md §3). A systemd socket listens on
host ports 13003 (OrcaSlicer) and 13001 (BambuStudio). The first connection
starts the container, waits for `/health`, and proxies to it. After 30 minutes
without a connection the proxy exits and the container stops. Bambuddy calls
`http://host.docker.internal:1300x`. The firewall admits those ports only from
`br-proxy` and loopback. There is no Traefik route: stopped containers carry no
labels, so a route would 404 whenever the sidecars were idle.

Images are pinned to `bambuddy-<version>`, upstream's tag for the sidecar that
shipped with that Bambuddy release. `slicers.nix` takes the version from
Bambuddy's image, so a Bambuddy bump moves them too. `slicer-images.service`
pulls them at boot and on any switch that changes the tag (that switch waits
for the pull), so a cold start never waits on a download.
Data stays in `/home/z/orca-slicer-api` and `/home/z/bambu-studio-api`, the
compose paths.

1. [ ] Stop the compose stack (Arcane, or
   `docker compose -f ~/homelab-stacks/memory-alpha/orca-slicer-api/compose.yaml down`).
   The Nix containers reuse both names, and their pre-start runs
   `docker rm -f <name>`: the first cold start would silently delete a
   compose container still running under that name.
2. [ ] `nixos-rebuild switch` on memory-alpha. Bambuddy restarts too: it
   gains `SLICER_API_URL`, `BAMBU_STUDIO_API_URL` and a
   `host.docker.internal` entry.
3. [ ] Verify idle, then a cold start:
   ```sh
   systemctl status slicer-images                       # both images present
   systemctl list-sockets 'slicer-*'                    # 13001 and 13003 listening
   docker ps --filter name=-api                         # only obico-ml-api
   time curl -s localhost:13003/health                  # cold: note the time
   time curl -s localhost:13001/health
   systemd-cgls -u system-maker.slice                   # now four containers
   docker exec bambuddy getent hosts host.docker.internal
   ```
   Bambuddy's first calls from the slice dialog (`/health`, bundled
   profiles) time out at 10 s. If a cold start takes longer, the first
   attempt after an idle spell fails once and the retry works. The slice
   itself waits out any cold start. A support bundle taken while idle always
   reports the sidecars unreachable (its probe gives up after 2 s).
   Note the times here, and if they are close to 10 s, say so in DECISIONS.md §3.
4. [ ] About 30 minutes later: `docker ps` shows no sidecars again, and
   `systemctl status slicer-orca-slicer-api docker-orca-slicer-api` shows
   both inactive, not failed.
5. [ ] Bambuddy UI, Settings → Slicer: turn on Use Slicer API, pick the
   preferred slicer, and leave its Sidecar URL blank so it uses the env
   defaults (or enter `http://host.docker.internal:13003` / `:13001`). Then
   slice a small model once with each slicer, one of them from cold.
6. [ ] homelab-stacks: delete `memory-alpha/orca-slicer-api/`.

## 3. Dockge decommission (on the hardware, after switching)

Arcane already manages the stacks tree Dockge used to; this cleans up what
the flake switch cannot reach itself.

1. [ ] `nixos-rebuild switch` — removing the unit stops it, and the old
   unit's `ExecStop` runs `docker compose down`, taking the container with
   it. If one lingers: `docker rm -f dockge`.
2. [ ] `docker compose ls` — any project whose config path still points
   under `/opt/stacks/` gets one redeploy from Arcane. Expect a container
   recreate, not an error: the compose working-dir label changes from the
   symlinked path to the real one.
3. [ ] `sudo rm /opt/stacks && sudo rmdir /opt` (if otherwise empty) — the
   tmpfiles symlink outlives the rule that created it.
4. [ ] `rm -rf /home/z/dockge` once satisfied nothing in it is wanted.

## #141 Home Assistant — bringing the migrated config across

`modules/nixos/home-assistant.nix` is live on this host, so after a switch
there is a **running but empty** Home Assistant on `ha.memory-alpha.internal`.
That is the intended state: §11 of the migration doc builds the new instance
alongside the Pi, which stays authoritative until step 1.9 below.

⚠ **Nothing here touches the Pi's live instance until 1.9.** Steps 1.1–1.8 are
reversible by deleting a directory.

### 1.1 Prerequisites, still open

1. [ ] Confirm whether Zigbee runs through **ZHA or a Zigbee2MQTT add-on** —
   decides whether the mesh restores with `/config` or needs
   `services.zigbee2mqtt`. Either way, **do not change stacks during the
   move** (migration doc §7.1).
2. [ ] Identify the **Zigbee coordinator chip**, which sets how cleanly a
   network restore lands on a replacement coordinator (§6.1).
3. [ ] List the **add-ons in use** and which hold state worth carrying. This is
   the only part of the migration with no shortcut (§8).

### 1.2 Copy the config off the Pi

4. [ ] Take a **full backup** from the Pi's UI and land the tarball on
   `ha_backup` on `tank` — the share exists for this.
   ⚠ **Disable encryption on the backup, or retrieve the emergency-kit key
   first.** HA has encrypted backups by default since 2025.1; the inner members
   are `securetar` AES streams and a plain `tar xzf` yields garbage.
5. [ ] **Stop Home Assistant on the Pi** before copying. `docs/BACKUP.md` §4d:
   a file-level copy of a live SQLite database is not a backup, and `/config`
   holds two (the recorder DB, and `zigbee.db` under ZHA).
6. [ ] Copy `/config` into `/home/z/home-assistant/config` on this host —
   either from the Pi's Samba/SSH add-on, or by extracting the backup
   tarball's inner `homeassistant.tar.gz` — which unpacks to a **`data/`
   directory whose contents** are `/config`, not to `/config` itself.
   ⚠ `.storage/` is the part that matters: config entries, long-lived tokens,
   and the ZHA network state that saves re-pairing the mesh. Preserve it.
   The module creates the directory but never chowns it — HA runs as root in
   the container and owns `/config`, so copy as root and leave it that way.

### 1.3 Two edits the module cannot make

`/config` is migrated mutable state, so `configuration.yaml` is not managed by
Nix under this deployment form. These are hand-edits, once.

7. [ ] **Point `external_url` / `internal_url`** (in `.storage/core.config`)
   at this host — they still name the Pi, and the companion app's URL logic and
   any OAuth-style integration follow them.
8. [ ] **Tell HA it is behind a proxy**, or every request through Traefik comes
   back 400:

   ```yaml
   http:
     use_x_forwarded_for: true
     trusted_proxies:
       - 172.16.0.0/12   # the docker bridge Traefik reaches it from
       - 127.0.0.1
   ```

9. [ ] **Extract the plaintext `secrets.yaml`** that arrives with the migrated
   config into `secrets/memory-alpha.yaml` (sops). ⚠ **Before the first
   borgmatic run after step 6**, not after: the nightly job will otherwise have
   written the plaintext into an archive that then has to be dealt with
   separately. ⚠ Needs a mechanism, not just intent — sops-nix renders to
   `/run/secrets-rendered/…` and the container only bind-mounts
   `/home/z/home-assistant/config`, so this wants a second bind mount readable
   by root in the container, with the unit ordered after sops activation.

### 1.4 Then, and only then

10. [ ] **Uncomment the recorder DB** in `hosts/memory-alpha/borgmatic.nix` —
    it is commented precisely because borgmatic's sqlite hook fails the whole
    nightly run on a missing file, which would take every other database on
    this host down with it. Uncomment in the PR that lands the migrated
    config, not before. ⚠ Verify the dump actually **succeeds** rather than
    just adding the line: this unit already needed `CAP_DAC_OVERRIDE`
    hand-added for `sqlite3 .backup` on WAL databases, and HA's is held open
    by a container running as root.
11. [ ] Verify against the **still-running Pi**: integrations loaded, no repair
    warnings, automations listed, history present, discovery populated (the
    test for whether host networking is doing its job), mobile app
    reconnecting. ⚠ Expect the `hassio` integration to fail and raise a repair
    issue, and any add-on-created entry pointing at a Supervisor DNS name (the
    Mosquitto add-on's `core-mosquitto`) to need re-pointing — so the bar is
    "no repair warnings *beyond these*".
12. [ ] Move the `homeassistant.internal` rewrite in
    `hosts/galactica/configuration.nix` from `192.168.8.142` to
    `192.168.8.99`. ⚠ **Last**, after verification — it is the cutover, and
    also the whole rollback.
13. [ ] Keep the Pi shut down but **intact** through at least one full cold
    boot of this host. That boot is the event the migration doc's §3.1 is
    about, and the Pi is a complete rollback for the price of one DNS line.

### 1.5 Not done here, on purpose

- **The admin homepage entry** (`hosts/galactica/homepage/admin/services.yaml`)
  is deliberately not added yet — it would link a service that is empty until
  step 1.2. Add it with the cutover.
- **Bluetooth and Zigbee** are not plumbed into the container at all. Neither
  radio moves to this host: Zigbee gets a network-attached coordinator,
  Bluetooth gets ESPHome proxies. `home-assistant.nix` says so where someone
  would otherwise "fix" the omission; migration doc §6 has the argument.
- **`services.esphome`**, which the Bluetooth proxies need, is not yet on this
  host. ⚠ And it provides the *dashboard* only — no declarative device config,
  so git-tracking the proxy firmware is separate work (migration doc §6.2).
- **Network-attaching the Zigbee coordinator** is deliberately *after* the
  cutover, not before: it is the point at which the Pi stops being a rollback
  for Zigbee (migration doc §11).
- **Tailscale** on this host is a container from `homelab-stacks`, not
  `services.tailscale`. Moving it into this repo is a cutover with its own
  planning, and ⚠ **not** an import of `modules/nixos/tailscale.nix`, which is
  hopper's exit-node flavour.
