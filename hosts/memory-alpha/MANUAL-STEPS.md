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

## #280 NixOS 26.11 — owner steps around the switch

Jellyfin goes 10.11 → 12.4 and its database migration is one-way: rolling the
generation back does not roll the database back.

1. [ ] **Before switching:** `sudo systemctl start borgmatic` and check the run
   finished. `/var/lib/jellyfin` is in it.
2. [ ] Switch, then reboot at the console or with `unlock-memory-alpha` ready.
   systemd goes 260 → 262 and the kernel changes; root waits at LUKS.
3. [ ] **Jellyfin → Dashboard → Plugins:** Pre-Transcode (a DLL built for 10.11)
   and Intro Skipper both load. If either shows as not supported, disable it
   until it has a 12.x build.
4. [ ] Run borgmatic again and check it succeeds: it dumps `jellyfin.db` by
   path.

## #265 Prometheus + Grafana — owner steps after first switch

Nothing is needed before switching: Grafana generates its own secrets on
first start (DECISIONS.md §4). After `nixos-rebuild switch` (memory-alpha,
then galactica for the homepage tile):

1. [ ] `systemctl status prometheus prometheus-node-exporter grafana` — all
   three active.
2. [ ] `sudo cat /var/lib/grafana/secrets/admin_password` — log in at
   `https://grafana.monitor.zjones.dev` as `admin` with it. Store it in the
   password manager. Changing it in the UI is fine: Grafana never re-reads
   the file once the DB exists.
3. [ ] Connections → Data sources → Prometheus → **Test** succeeds.
4. [ ] Dashboards → Fleet → Node Exporter Full shows memory-alpha with data.
5. [ ] Both scrape targets are `up`: in Grafana's Explore, run
   `up` and expect `prometheus` and `node` at 1.
6. [ ] `https://jellyfin.zjones.dev` still loads. Its route moved onto
   `homelab.traefik.fileConfigs` in this PR.
