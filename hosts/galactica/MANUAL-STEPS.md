# galactica — manual steps (gated on being physically at Tower, or on the ISO)

galactica is installed and in the flake: `nixosConfigurations.galactica`
evaluates with the real `hardware-configuration.nix`, and the host is live.
The steps below record the bring-up, roughly in order — done ones are checked
or ✅-marked; unchecked items are still pending.

An opus review agent independently checked this whole plan on 2026-08-31 —
several fixes below exist because of it, credited inline where they matter.

## 1. ✅ Device identities — confirmed 2026-08-31, run directly on Unraid

All three resolved (Unraid is Linux too — no need to wait for the ISO for
read-only discovery like this):

| What | Confirmed value |
|---|---|
| NVMe root | `nvme-SPCC_M.2_PCIe_SSD_*0206` |
| midden (formerly Unraid's `fastservices` pool) | `ata-SATA_SSD_*9545` |
| Onboard NIC driver | `e1000e` |

Both `disko.nix` and `configuration.nix` already have these baked in. Still
worth a last-look `ls -l /dev/disk/by-id/` right before actually running
disko, on the ISO with both HBA cables disconnected (sidepool on one, the
three SATA SSD pools on the other) — belt-and-suspenders against anything
having shifted, since disko wipes whatever `device` points at.

## 2. Run disko, then generate real hardware-configuration.nix

Boot `galactica-live-iso` (rebuild it first — it now carries `disko` and
`git`, added specifically to drive this step rather than just diagnose
hardware):
```bash
nix build .#nixosConfigurations.galactica-live-iso.config.system.build.isoImage
```
Get the repo onto the booted ISO. Simplest: from pegasus or serenity, which
already have both the repo and standing SSH access to the ISO's root
account (`live-iso.nix`'s `authorizedKeys`) — no need for the ISO itself to
have outbound GitHub credentials, or to know/care whether the repo is
public:
```bash
rsync -a -e "ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" ~/nixos-config/ root@<tower-ip>:~/nixos-config/
```
`StrictHostKeyChecking=no`/`UserKnownHostsFile=/dev/null` since the ISO gets
a fresh SSH host key every boot (tmpfs root) — nothing worth remembering in
your real `known_hosts`. Then, on the booted ISO:
```bash
cd nixos-config
chown -R root:root ~/nixos-config
disko --mode disko ./hosts/galactica/disko.nix
nixos-generate-config --no-filesystems --root /mnt
```
`chown` because `rsync -a` as root preserves the *source's* ownership
(pegasus/serenity's `z` user, UID 1000) rather than defaulting to root —
without this, `nixos-install`'s flake fetcher refuses to trust the repo
later (libgit2's ownership check, same protection `git` itself added a few
years back). Cheapest to just do it every time you re-sync, rather than
find out again at install time.

⚠ **On this board, the NVMe will very likely not show up as a UEFI boot
target at all** — discovered live during this install, not a hypothetical.
`PLATFORM.md` §11 had flagged this as genuinely open; it's now answered,
negatively. If `disko --mode disko` above puts the ESP on the NVMe as
written, expect to redo it: see §2b below for the live fix that was
actually applied, and consider just starting there instead of installing
onto the NVMe's ESP first and discovering the problem after the fact.

## 2b. What actually happened this time — ESP moved to midden

After `nixos-install` completed once (onto the NVMe's ESP), the BIOS boot
menu's UEFI filesystem browser only ever listed the USB installer stick —
never the NVMe, across multiple attempts. Fix applied live: carved a new 1G
ESP out of `midden`'s `nixBuildScratch` allocation (shrunk from `"100%"` to
`"-1G"`, still empty at the time so a reformat cost nothing), reopened the
existing LUKS containers and remounted everything under `/mnt` **without**
the NVMe's ESP this time, then re-ran `nixos-install` against the corrected
layout. `disko.nix` and `hardware-configuration.nix` now reflect this as
the real, current state — the NVMe's original ESP partition is still
physically there but unused (vestigial, see disko.nix's warning comment).

**This is deliberately temporary.** `midden` is the one disk in this whole
design explicitly expected to fail within about a year (§10's reasoning,
originally about the Kingston, carried over when the plan moved to
`fastservices`/`midden` instead) — tying the machine's ability to boot at
all to that disk is worse than what its failure was supposed to cost. See
§9 for the plan to migrate this onto MX100 once the special-vdev disks are
reconnected.

Copy the generated `hardware-configuration.nix` into
`hosts/galactica/hardware-configuration.nix`, reconciling `fileSystems.*`
against what disko already declared (same reconciliation pegasus's disko.nix
comment describes) — **and don't stop at a clean diff**, three things the
generator will NOT reproduce on its own, all caught by the opus review:

- **`allowDiscards` on root.** `nixos-generate-config` emits
  `boot.initrd.luks.devices."cryptroot".device` but never carries over
  disko's `settings.allowDiscards = true`. Add it by hand — pegasus's own
  `hardware-configuration.nix` already does exactly this, with a comment
  explaining why; copy that pattern.
- **Swap won't come back as encrypted, or possibly at all.** disko's
  `randomEncryption = true` swap partition has no persistent on-disk
  signature (the signature lives on the ephemeral `/dev/mapper` device that
  exists only after each boot's fresh random key), so the generator can't
  detect or reproduce it. Hand-add:
  ```nix
  swapDevices = [ { device = "/dev/disk/by-partlabel/disk-main-swap"; randomEncryption.enable = true; } ];
  ```
  Skip this and the 32G partition just sits unused.
- **`allowDiscards` on the four special-vdev member disks**, once those are
  set up (see §7) — the overprovisioning/endurance plan for those depends on
  discards actually reaching the physical disks, same mechanism as root.

## 3. ✅ Wire the flake up — done (galactica is in `flake.nix`, age key enrolled)

The steps as they were, for the record:

- Add `galactica` to `nixosConfigurations` in `flake.nix`, matching
  `memory-alpha`'s shape (no extra inputs needed — it's a plain x86_64-linux
  host like memory-alpha/pegasus).
- Add the `galactica` age key staging to `.sops.yaml`: `*admin` only for now
  (this host builds its own closure, so it doesn't need `*memory-alpha` the
  way hopper/hamilton do — DECISIONS.md §4). After first boot:
  ```bash
  ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub
  ```
  paste as `&galactica` in `.sops.yaml`, add it to the `secrets/galactica\.yaml$`
  rule, then `sops updatekeys secrets/galactica.yaml`.
- Generate the initrd SSH host key (unencrypted, outside LUKS — same as
  memory-alpha/pegasus):
  ```bash
  ssh-keygen -t ed25519 -N "" -f /etc/secrets/initrd/ssh_host_ed25519_key
  ```

`nix flake check` should be clean at this point — validate before the first
`nixos-rebuild switch`. (It was NOT clean as of 2026-08-31 even before this
step — see the crypttab fix already applied to configuration.nix, caught by
the opus review before it could bite here.)

## 4. ✅ midden's logs keyfile — done (crypttab carries the real UUID, `luks/middenKeyFile` is in sops)

Only `cryptlogs` needed this — `/var/cache/nix-build` is unencrypted
(reversed 2026-08-31, see disko.nix's `nixBuildScratch` comment for why).
Once `disko.nix` has run and the LUKS partition exists:

```bash
head -c 4096 /dev/urandom > midden-keyfile
cryptsetup luksAddKey /dev/disk/by-id/<midden-logs-partition> midden-keyfile
blkid /dev/disk/by-id/<midden-logs-partition>      # get cryptlogs' UUID
```

Put the UUID into `configuration.nix`'s `environment.etc."crypttab"` entry
(replacing `CONFIRM_ME_LIVE_LOGS`), then `sops secrets/galactica.yaml` and
add `midden-keyfile`'s contents as `luks/middenKeyFile`.

## 5. ✅ journald's retention cap — decided 2026-08-31

`SystemMaxUse=32G` / `MaxRetentionSec=180day`, via `lib.mkAfter` in
`configuration.nix` so it extends rather than replaces `common.nix`'s
fleet-wide default. Leaves headroom on the 48G partition; retention is
generous now that space isn't the binding constraint.

Still worth knowing, not yet acted on: journald's default
`RateLimitBurst=10000` per 30s will start dropping messages from chatty
containers once the *arr stack is running, independent of the size cap.

## 6. Tower's UPS

➜ **Superseded by §#294**, which adopts this draft and runs it in one window with the `s-768C` swap.

galactica is to be the NUT server (the UPS plugs in here; memory-alpha is
already a live client via `modules/nixos/nut-client.nix`). The config below
was drafted in `configuration.nix` and moved here until the hardware step is
done — a wrong driver name fails at service start, not at eval, so nothing is
guessed.

⚠ **Naming is constrained by the live client.** memory-alpha hardcodes
`system = "ups@tower.internal"` and `user = "monuser"` — the server-side UPS
must be named `ups` and the monitor user `monuser`, or the client silently
fails to connect. (An earlier draft said `tower`/`upsmon`; caught in review.)

1. [ ] `nut-scanner -U` on galactica → real `driver`/`port` values.
2. [ ] Add to `configuration.nix` (filling in the driver):
   ```nix
   power.ups = {
     enable = true;
     mode = "netserver";
     ups.ups = {
       driver = "<from nut-scanner>";
       port = "auto";
       description = "Tower UPS";
     };
     # memory-alpha needs LAN access, unlike hopper's local-only default.
     upsd.listen = [ { address = "0.0.0.0"; } ];
     upsmon.monitor.local = {
       system = "ups@localhost";
       type = "primary";
       user = "monuser";
       passwordFile = config.sops.secrets."nut/upsmonPassword".path;
     };
     users.monuser = {
       passwordFile = config.sops.secrets."nut/upsmonPassword".path;
       upsmon = "primary";
     };
   };
   sops.secrets."nut/upsmonPassword" = { };
   ```
3. [ ] Open the NUT port by adding `3493` to the **existing**
   `networking.firewall.allowedTCPPorts` list in the NFS section — a second
   definition of the same attribute path in one attrset is a hard
   duplicate-key eval error.
4. [ ] `sops secrets/galactica.yaml` → `nut/upsmonPassword`, **identical** to
   `nut/upsmonPassword` in `secrets/memory-alpha.yaml`.

## 7. Monitoring agents (Beszel + Arcane)

Both are configured (`modules/nixos/beszel-agent.nix`, `arcane-agent.nix`,
wired in `configuration.nix`) and both hubs run on memory-alpha. The owner
steps, done once per agent before its first activation:

1. [x] **Beszel:** on memory-alpha's hub, "Add system" → copy the shared KEY
   and the per-agent TOKEN → `sops secrets/galactica.yaml`: `beszel/hubKey`,
   `beszel/agentToken` (raw values, no prefixes).
2. [x] **Arcane:** on the memory-alpha manager, Settings → Environments → add
   galactica → copy the AGENT_TOKEN → add as `arcane/agentToken`.

## 8. memory-alpha's NFS mounts — the cutover (planned 2026-08-31, written 2026-09-05)

`hosts/memory-alpha/configuration.nix` mounts `tower.internal:/mnt/user/jellyfin`
and `tower.internal:/mnt/user/arr_managed_data` over NFSv4, and `README.md`
confirms `tower.internal` keeps resolving to this box. The mounts are `soft`
+ `x-systemd.automount` + `noauto`, so memory-alpha degrades rather than
hangs when Unraid goes away — but Jellyfin's library and the *arr stack's
managed data stay empty until galactica exports the equivalent paths again.

**Now written**, in `hosts/galactica/configuration.nix` (exports) and
`hosts/memory-alpha/configuration.nix` (mounts). What the plan above could not
decide — the pool name and dataset paths — is decided; what it recorded as an
open question is still open, and that shaped the result.

### What is exported, and what is not

| fsid | Path | Consumer |
|---|---|---|
| 104 | `/tank/nixflix_media/media` | memory-alpha `/mnt/media` — the *arr library galactica now manages |
| 101 | `/tank/media_staging/jellyfin` | memory-alpha `/mnt/unmanaged` — the hand-curated library the *arrs don't touch |
| 103 | `/tank/bambuddy_library` | unconfirmed; LAN-wide, which is why §8 chose LAN scope |
| ~~100~~ | `arr_media` | **not exported** — reserved |
| ~~102~~ | `arr_managed_data` | **not exported** — reserved |

**Why two are held back.** Preserving an `fsid` means never reusing the number
for different content, so an unexported one stays reserved rather than
recycled. `arr_media` has no dataset of that name after the migration, and
SHARES.md §3's open question — which of `arr_media`/`arr_managed_data` was the
library and which the downloads — was never answered; pointing 100 at a guess
is how a client silently gets the wrong tree. `arr_managed_data` still exists
as `tank/media_staging/arr_managed_data`, but its only known consumer was
memory-alpha's *arr stack, and that stack runs on galactica now.

**The new library takes a new fsid (104), not 100.** Same reasoning: 100's
content is unconfirmed, so it is not free to take.

**memory-alpha's `/mnt/arr_managed_data` is removed, not re-pointed** — it
existed to serve the *arr stack that has moved. Its data is still on the array
if it turns out to matter.

### Doing the cutover

1. [x] **galactica first.** The mounts are `access denied` until the exports
   exist:
   ```bash
   sudo nixos-rebuild switch --flake .#galactica
   sudo exportfs -v          # expect the three paths above, with their fsids
   ```
2. [x] **Then memory-alpha** (both switched — the cutover is live, per the
   NFS-mounts note in `hosts/memory-alpha/configuration.nix`):
   ```bash
   sudo nixos-rebuild switch --flake .#memory-alpha
   ls /mnt/media /mnt/unmanaged    # automount triggers on access
   findmnt -t nfs4
   ```
3. [ ] **Point Jellyfin at the new paths.** Its libraries are configured in its
   own UI, not in Nix — the old ones reference the dead
   `tower.internal:/mnt/user/…` mounts. `/mnt/media` is the path
   `modules/nixos/jellyfin.nix` already documents.
4. [ ] **Expect `/mnt/media` to be thin until the staged media is imported.**
   The *arr library fills from `tank/media_staging` when the media-stack run
   book's import step runs; that step arrives with the *arr stack, separately
   from this cutover. A sparse library here is that import pending, not a
   broken mount — check `/mnt/unmanaged`, which has content today, to tell the
   two apart.

⚠ `x-systemd.automount` is restored on both mounts, having been dropped while
the exports did not exist: with it, a consumer touching the mountpoint during a
switch fires a synchronous mount, and a failing mount lands the `.mount` unit
in `failed`, which makes `nixos-rebuild switch` exit non-zero. `soft` and
`nofail` stay for the case galactica is simply down — degrade, don't hang,
don't fail the switch.

⚠ Scope is `192.168.8.0/24` and mode is `rw`, both transcribed from the
decision above rather than re-decided. The *arr library is arguably a candidate
for `ro` now that galactica owns every write to it — Jellyfin only needs write
there if you turn on saving NFO/artwork beside the media. That is a change of
decision; make it deliberately or not at all.

## 9. The array itself

### ✅ Built and cold-boot-verified — 2026-09-01

The array now exists, and its config is declared and proven across a cold boot:

- **Pool `tank`** — RAIDZ1 over the four 12 TB spinners + a **3-way mirror**
  special vdev over the three healthy SSDs (WD Blue + both BX500s), all
  **LUKS-under-ZFS** (`ashift=12` forced — these are 512e drives; one sops
  `luks/arrayKeyFile` in slot 0 + a fleet recovery passphrase in slot 1 per
  disk). The MX100 hard-failed on its first write and was dropped (project
  memory `project-galactica-mx100-failed-3way-pivot`), which is why the
  special vdev is 3-way, not the planned 2×2 — a forward path to 2×2 exists
  (`zpool detach` + `add`) if a 4th SSD arrives.
- **Config** — crypttab (7 members, `nofail`, `discard` on the SSDs only),
  `zfs-import-tank` ordered `after cryptsetup.target`, `devNodes=/dev/mapper`,
  `extraPools=["tank"]`. Committed and **cold-boot verified**: the array
  auto-unlocks and imports from a power-cycle. `tank` ≈ 31.6 TiB usable.
- **`tank/appdata`** created, forced onto the special vdev
  (`special_small_blocks == recordsize == 64K`).
- **✅ ESP migrated off midden onto the WD Blue.** The WD Blue (+ both BX500s)
  were on the **LSI HBA** (PCI `02:00.0`), which this BIOS can't UEFI-boot
  (nor the NVMe — firmware pruned explicit NVRAM entries for both at POST).
  Fix: the WD Blue was physically **recabled from the LSI to onboard C204 port
  `ata1`**, after which it boots. `/boot` is now `0B82-159C` (WD Blue).
  Config: `canTouchEfiVariables = false` (this BIOS boots only the
  `\EFI\BOOT\BOOTX64.EFI` fallback, so the NVRAM entry "galactica-wdblue" is
  hand-owned); midden's ESP kept as a bootable fallback. See
  `hardware-configuration.nix`'s `/boot` header for the manual re-create
  command if NVRAM is ever cleared.

**Since done (2026-09-02):** the **dataset tree** — ~30 datasets organized by
content with backup tier as an inherited `homelab:tier` user property (not
tier-based paths; see the media-stack project memory), `tank/appdata` on the
special vdev, `tank/sort/*` as staging. And the **copy-back**: sidepool
reconnected on the LSI, mounted read-only, all 24 shares rsync'd in (~21 h,
every share rc=0), crown jewels (documents/photos/appdata) checksum-verified
against the source, plus the Unraid flash+config insurance into
`tank/backups/unraid`.

**Still to do:**

1. [x] Sweep the media datasets into `tank/media_staging/*` (zfs renames) so
   the media stack gets a clean library root; collections re-enter via *arr
   imports. (Said "nixarr" when written — the stack chosen since is nixflix,
   and the library root landed on `/tank/nixflix_media/media`; see §12.)
   ✅ 2026-09-02 — all seven (8.94 T) staged; `tank/media`/`tank/books` empty.
2. [x] Retire sidepool *logically*: unmounted + all four LUKS mappers closed
   2026-09-02 — disks are inert (LUKS-closed, nothing references them).
3. [x] Pull sidepool's drives during the next in-case session (deliberately
   deferred with other case cleanup: the dead MX100 wants pulling too, the
   WD Blue's cable label is stale post-recable, and HARDWARE-MAP §3/§7's
   cage/port enumeration needs eyes-in-the-case anyway). Disks return to
   the drawer after a cooling-off period.
   ✅ 2026-10-06 — sidepool's four disks and the MX100 pulled.
   > **2026-09-03 — data-safety precondition met; the pull leaves nothing
   > behind.** sidepool was reopened one last time (read-only: `cryptsetup
   > open --readonly` ×4 + `mount -o ro,rescue=nologreplay`) and its `pools/`
   > directory — 117 GB, the Unraid `cache`/`fastservices`/`services` pool
   > appdata plus `unraid_config` and `unraid_flash.img`, none of which were
   > array shares in the copy-back — was rsynced to
   > `tank/backups/sidepool-pools` and `--checksum`-verified byte-identical
   > (silent verify pass). `move_aside/` was confirmed to be only the already
   > migrated array shares. So only the physical case work remains; nothing on
   > sidepool is still needed. Mappers closed again afterward.
4. [x] **NFS re-exports** — live; §8 carries the export table, the two
   fsids held back and why, and the switch-galactica-first sequence.

The original forward-looking notes below are now mostly satisfied; kept for
provenance.

---

Not part of this install at all — built afterward, per the migration
handoff's step 8, once `sidepool`'s cables are reconnected and its contents
reconfirmed readable. Its ZFS datasets and mountpoints land in a follow-up
commit to `configuration.nix` once the pool exists and dataset names are
settled, same "no config for a layout that doesn't exist yet" reasoning
`DECISIONS.md` §3 already applied to the whole host before this file existed.

Three things the opus review flagged to remember when writing that config,
forward-looking rather than blocking now:

- `zfs-import-<pool>.service` has no ordering against `cryptsetup.target` by
  default — add `systemd.services."zfs-import-<pool>".after =
  ["cryptsetup.target"];` so import doesn't race the four LUKS opens on
  first boot after a cold start.
- Prefer `boot.zfs.pools.<name>.devNodes = "/dev/mapper";` explicitly rather
  than relying on the `/dev/disk/by-id` default — dm-crypt mappings do
  appear there, but the mapper path is the less ambiguous one to import by.
- `boot.zfs.extraPools` will be needed if any dataset uses a ZFS-native
  mountpoint rather than a `fileSystems.*` entry — nothing else triggers the
  import at boot in that case.
- **`appdata` as a ZFS dataset, forced onto the special vdev** (decided
  2026-08-31, reversing the migration handoff's original "NVMe: appdata,
  Docker volumes, swap" plan — see §10). Create `tank/appdata` (name TBD)
  with `special_small_blocks` set at or above its `recordsize`, so every
  block lands on the special vdev's mirrored SSDs rather than the RAIDZ1
  spinners — real redundancy for the host's most irreplaceable mutable
  state, which a single unmirrored NVMe subvolume never gave it. Needs its
  own snapshot policy via native `zfs snapshot`/`zfs destroy` (a timer, or
  sanoid), not `btrbk` — `DECISIONS.md` §7 already flagged needing "a
  snapshot mechanism that is not btrbk" for the photo tier; same need, one
  dataset earlier. Consequence, accepted knowingly: Docker/appdata-dependent
  services can't start until the array — special vdev included — is fully
  built. No interim NVMe home, on purpose.
- **Future, explicitly deferred — an NVMe acceleration/hot tier for `tank`
  (discussed 2026-09-02).** The idea: use the root NVMe (much faster than the
  SATA special-vdev SSDs) as a tier above them. Conclusions:
  - ZFS has **no automatic heat-based tiering** — the special vdev is the only
    automatic placement and it is *size*-based (`special_small_blocks`), not
    access-frequency-based. So a self-promoting hot-NVMe layer isn't a native
    option (would need bcache/dm-cache under ZFS — not worth it).
  - **L2ARC** (`zpool add tank cache <nvme-part>`) is the closest — a
    redundancy-neutral read cache above everything. Judged **marginal for this
    workload**: metadata + all of `appdata` already live on the special vdev,
    media reads are sequential (L2ARC skips those), and 32 GB ARC already
    covers most of the random-read window. Also needs a partition carved from
    the root NVMe (currently `cryptroot`+swap, no free partition). Low-risk to
    try later (removable) but **measure hit rate before committing space**.
  - **SLOG** helps only sync writes — negligible here. Skip.
  - **Direct placement is the real path** (and the same idea as the bullet
    below): promote specific latency-bound databases *onto* the NVMe (a small
    second pool/dataset), trading ZFS redundancy for backups. Per-service,
    measured, once real workloads exist — not a pool-wide tier.
- **Future, explicitly deferred:** individual databases may later get
  "promoted" back onto the NVMe for latency, relying on backups rather than
  ZFS redundancy for those specific ones. Not designed yet — a per-service
  decision for whoever's doing the appdata tiering once real workloads
  exist to measure.
- **⚠ Degraded-disk contingency (RAIDZ1 = 1-disk tolerance), 2026-09-02.**
  If a 12 TB member fails, the pool stays online + readable degraded; the only
  danger is a *second* failure before resilver. A replacement must be ≥ 12 TB
  (no smaller disk, no drawer spare qualifies, no raidz-shrink), and **recert
  12 TB enterprise drives are ~$350 (2026-09)** — a real cost, so a cold spare
  is **budgeted-when-affordable, not on hand**. Interim plan for a degraded
  window:
  - The offsite borg backup (`precious`+`critical`) survives even a double
    failure, and the `reacquirable` media is re-downloadable — so a degraded
    window risks a *painful media re-download*, not irreplaceable loss.
  - **Keep sidepool's disks as the zero-cost hedge.** When sidepool is retired
    (migration step 6), consider NOT reclaiming its 4 disks: hold them
    (old/partly-SMR — fine for temporary use) as an emergency `zfs send`
    target for the non-offsite `reacquirable` datasets if `tank` ever goes
    degraded. **This is a decision to make AT retirement time**, not purely
    deferred — flagged here so the retirement step weighs it.
  - **Do NOT concat those small disks into a fake 12 TB member.** Considered
    (`mdadm --level=linear` / LVM / RAID0 → `zpool replace tank <failed>
    /dev/md0`) and rejected: a no-redundancy concat makes the logical member
    die the instant *any one* of its 3–4 disks dies — **3–4× the failure
    probability, on the member you least want fragile**, which in a degraded
    pool is what takes the whole pool down. Resilvering onto SMR drives is
    days-to-weeks of punishment while they're your only parity margin, and
    LUKS → md/LVM → ZFS layering adds boot-assembly fragility (and 3 × 3.6 TB
    = 10.9 < 12, so it needs all four disks anyway). It restores vdev parity
    only on a foundation likely to re-degrade you. **Same disks, as the
    `zfs send` copy target above, have the opposite risk profile** — a
    small-disk failure costs part of a recoverable copy, not the pool. Use
    them as a copy, never as a member.
  - Weekly scrub + SMART (both on) to catch a second disk degrading early.
- **A candidate successor for `midden`, not a decision — noted 2026-09-05.**
  `midden` (`s-9545`, generic 224 GB SATA SSD) is the one disk in this design
  explicitly expected to fail within about a year (§2b), and when it does, its
  two roles need a home: `/var/log/journal` and `nix.settings.build-dir`.
  `h25-8SRC` — a 2.5" 7 mm WD Black WD5000LPLX, 500 GB, 7200 rpm CMR, now in
  `docs/DISK-DRAWER.md` — fits that slot on every axis except speed:
  - **Sized comfortably.** `midden`'s split is 48 G logs / ~175 G scratch;
    500 GB is roomy for both.
  - **Mounting is already solved.** `HARDWARE-MAP.md` §3 records five stock
    2.5" positions in the chassis floor, owner-observed 2026-08-09 and
    currently unused — the SSDs all sit in the owner-printed cage instead. It
    inherits `midden`'s SATA port rather than costing a new one.
  - **The roles tolerate a low-trust disk**, which is the entire reason
    `midden` is a no-name SSD in the first place. Both datasets are disposable
    by design.
  - ⚠ **The real cost is build scratch on a spinner.** journald will not
    notice; a kernel or large-package build does a lot of small scattered I/O
    and will. This trades build speed for expected remaining service life, and
    which side wins depends on how often heavy derivations actually get built
    on this host — which nobody has measured yet.
  - ⚠ **Blocked on SMART, not on the decision.** Manufacture date is 2018 but
    the wear figures are unread; a mobile WD Black's `Load_Cycle_Count` can
    disqualify it outright. See that disk's section in `DISK-DRAWER.md` for
    the three attributes to read. **Do not plan around this disk until they
    are.**

  Explicitly **not** a role for it: anything on `tank`. A spinner cannot
  supplement the SSD special vdev — as a fourth mirror leg it becomes the
  write-latency floor for all pool metadata, and as a second special vdev it
  becomes a non-redundant single point of failure for the whole pool. Neither
  is undoable: ZFS does not support top-level vdev removal from a pool that
  contains a raidz vdev, so a mistaken `zpool add tank special <disk>` here is
  permanent short of destroy-and-restore. L2ARC and SLOG are separately ruled
  out above.
- **Migrate `/boot`'s ESP from `midden` to MX100** (see §2b — this is not
  optional cleanup, `midden` is expected to fail within about a year and
  currently hosts the only way this machine boots at all). Once the four
  special-vdev disks are reconnected:
  1. Identify MX100's by-id path (largest of the four, ~477GiB raw).
  2. Partition **around** any special-vdev allocation already planned for
     it — do NOT `blkdiscard` the whole disk. A 1G ESP plus its eventual
     420G special-vdev partition both fit with room to spare; the
     overprovisioning math barely moves (~56GB reserved instead of ~57GB).
  3. `mkfs.vfat`, copy the bootloader over (`bootctl install` from a
     booted system, or another `nixos-install` pass with `/boot`
     re-pointed), verify it actually boots from MX100 before touching
     `midden`'s copy.
  4. Update `fileSystems."/boot"` in `hardware-configuration.nix` to the
     new device, remove the ESP partition from `disko.nix`'s `disk.midden`
     (or leave it vestigial, matching how the NVMe's original ESP was
     handled — don't blindly wipe it without checking nothing still
     references it first).

## 10. `@appdata` — moved off the NVMe entirely (see §9)

Originally landed here as a plain btrfs subvolume, which turned out to have
a real gap: `modules/nixos/btrfs-snapshots.nix` only snapshots `@` and
`@home` (subvolumes are snapshot boundaries), so it had zero snapshot
coverage on the one subvolume most likely to hold irreplaceable state.
Rather than patch that gap in place, the whole subvolume was dropped from
`disko.nix` — `appdata` now belongs on the array's special vdev instead,
which gets it real mirrored redundancy AND a natural place for ZFS-native
snapshots, solving both problems at once rather than bolting `btrbk`
coverage onto a single-disk subvolume. See §9 for the actual plan.
Not fixed yet; needs a decision on the right mechanism, not just the intent.

## 11. ✅ DNS on `enp0s25` — RESOLVED & verified 2026-09-01

First real boot: `nmcli device status` showed `enp0s25` stuck as
`connected (externally)`, `/etc/resolv.conf` empty, worked around that
session with a manual `nameserver` line.

**Root cause found 2026-09-01:** `flush-network-before-switch-root` enumerated
interfaces with `awk`, but gawk was never in `boot.initrd.systemd.storePaths`
(only `ip` was). `path = [ … ]` only sets `$PATH` in a systemd initrd — it does
**not** copy the binary into the initrd image; only `storePaths` does. So `awk`
was "command not found", the `$(ip … | awk …)` list was empty, the loop never
ran, and nothing was ever flushed (`|| true` hid it) — the exact footgun
memory-alpha documented for `ip`, reintroduced by the generic loop. Commit
`9558203` drops awk and iterates `/sys/class/net/*` with pure shell `${p##*/}`,
so the script depends only on `ip`.

**Verified on the confirming reboot (2026-09-01):**

```
$ sudo dmesg | grep flush-network
[   80.340724] flush-network-before-switch-root: starting
[   80.514645] flush-network-before-switch-root: done      # ← ran, finally
$ nmcli device status
enp0s25  ethernet  connected  Wired connection 2            # ← not "externally"
$ cat /etc/resolv.conf
nameserver 192.168.8.1
nameserver fd2e:7702:f2a4::1                                # ← real, NM-generated
```

No manual `nameserver` workaround needed anymore. Lesson for the rest of the
fleet: any `boot.initrd.systemd.services.*` script that calls a non-systemd,
non-`ip` binary must add that binary to `storePaths` or it silently no-ops.

## 12. The *arr media stack (nixflix) — owner steps before first switch

Declared in `hosts/galactica/nixflix.nix` and wired into the flake, but
**nothing here activates until the secrets below exist** — sops-nix fails
activation on a missing secret, so `nrs` will refuse until step 2 is done.

Deliberately a **clean rebuild**: the old Unraid `arr_config` appdata is not
restored (it stays in `tank/backups/` as insurance only). Indexers, quality
profiles and download-client settings are re-entered through each service's
own UI; collections re-enter via *arr imports from `tank/media_staging`
(§9). Jellyfin and Seerr stay OFF on this host — no GPU, so playback remains
memory-alpha's job over the §8 NFS mounts.

### The one layout rule that matters

`media/` and `downloads/` must be **plain directories inside a single
dataset**, not datasets of their own. Hardlinks cannot cross a ZFS dataset
boundary, and the *arrs hardlink completed downloads into the library — split
them and nothing errors, imports just silently become full copies (double
disk for anything seeding, and slow). Do not "tidy up" by creating
`tank/nixflix_media/downloads` later.

1. [x] **Create the one dataset.** That is the whole step — one command:
   ```bash
   sudo zfs create tank/nixflix_media
   ```
   **Do not `mkdir` the directories underneath it.** nixflix creates every one
   of them at activation via systemd-tmpfiles, with ownership that a manual
   `mkdir` gets wrong (`root:media 0775` for the library and downloads roots,
   then per-service subdirectories owned `sonarr:media`, `qbittorrent:media`,
   `sabnzbd:media` and so on). A hand-made `root:root 0755` has no group write
   for `media`; tmpfiles does correct that on the next switch, so it is not
   destructive, just pointless work that obscures the real state if something
   misbehaves later. `/tank/appdata/nixflix` is likewise created for you —
   `tank/appdata` already exists (§9/§10) and is forced onto the special vdev's
   SSD mirror, which is why the *arr databases live there.

   The dataset itself is the exception because it is the one thing nixflix
   *cannot* make: the modules create directories, not ZFS datasets. Skip this
   and tmpfiles would quietly create `/tank/nixflix_media` as a plain directory
   inside the `tank` root dataset — which puts the library and downloads on
   different filesystems from each other only if you later split them, but
   more importantly loses the dataset's own properties and snapshot boundary.

2. [x] **Add the secrets** — `sops secrets/galactica.yaml`, all under a
   `nixflix:` key:

   | Secret | How to produce it |
   |---|---|
   | `protonWgConf` | The whole wg-quick file from Proton's portal, as a multi-line YAML value. ⚠ Must be a **P2P server that supports port forwarding**, or the NAT-PMP sidecar below has nothing to map. |
   | `prowlarrApiKey`, `sonarrApiKey`, `sonarrAnimeApiKey`, `radarrApiKey`, `lidarrApiKey` | `openssl rand -hex 16` each |
   | `sabnzbdApiKey`, `sabnzbdNzbKey` | `openssl rand -hex 16` each |
   | `arrPassword` | Any strong password — shared web-UI login (`admin`) across the *arrs |
   | `navidromePassword` | Any strong password — Navidrome's `z` admin login. ⚠ Applied at user **creation** only; changing it later needs Navidrome's own UI, not this secret. |
   | `qbittorrentPassword` | Any strong password — **plain text**, and must match the hash in step 3 |

   `openssl` is not installed everywhere in the fleet (serenity, notably).
   Where it is missing, these need nothing but coreutils:
   ```bash
   head -c 4000 /dev/urandom | LC_ALL=C tr -dc 'a-f0-9'    | head -c 32   # a 32-char hex API key
   head -c 4000 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | head -c 24   # a 24-char password
   ```
   The 4000-byte input is deliberate: `tr -dc` keeps only ~6% of random
   bytes for the hex class, so a smaller read silently yields a *short*
   key rather than failing.

3. [x] **Check qBittorrent's WebUI hash against the secret.** The
   `qbittorrentPassword` secret is what the *arrs and the NAT-PMP sidecar
   authenticate *with*; qBittorrent's own login is set separately, by
   `serverConfig.Preferences.WebUI.Password_PBKDF2` in `nixflix.nix`. That
   hash is **already committed** — it only needs regenerating if you change
   `qbittorrentPassword`:
   ```bash
   nix run git+https://codeberg.org/feathecutie/qbittorrent_password -- --password '<the same password>'
   ```
   (Codeberg has been flaky; the same digest is PBKDF2-HMAC-SHA512, 100000
   iterations, 64-byte key, random 16-byte salt, formatted
   `@ByteArray(<base64 salt>:<base64 key>)` — a dozen lines of Python's
   `hashlib` if the flake is unreachable.)

   ⚠ If the hash and the secret disagree, every *arr grab fails
   authentication and the sidecar never publishes a port — and neither
   failure is loud. Regenerate *both together* or neither.

4. [x] **Then switch**, and verify the pieces that can only be checked live:
   ```bash
   systemctl status wg.service qbittorrent sabnzbd sonarr sonarr-anime radarr lidarr prowlarr flaresolverr navidrome
   sudo ip netns exec wg curl -s -4 ifconfig.me  # ← Proton's IP, NOT the house IP
   curl -s -4 ifconfig.me                        # ← the house IP (host is untunnelled)
   journalctl -u protonvpn-natpmp -f             # ← "published forwarded port NNNNN"
   ```
   The second and third lines together are the kill-switch check: torrent
   traffic leaves via Proton while NFS/SSH/monitoring stay on the LAN.

   **Inbound is its own check** — the port has to be *leased*, *listened on*
   and *accepted*, and the first two can both be right while the third is
   not. That reads as "downloads fine, tracker says unconnectable", because
   outbound-initiated peers ride the namespace's `ESTABLISHED,RELATED` rule
   and never touch the inbound path:
   ```bash
   sudo ip netns exec wg natpmpc -a 1 0 tcp 60 -g 10.2.0.1   # ← leased: "Mapped public port NNNNN"
   sudo ip netns exec wg iptables -L natpmp -v -n            # ← accepted: the same NNNNN, tcp AND udp
   ```
   The `natpmp` chain is the sidecar's, rebuilt on every port change;
   `nixflix.vpn.allowedTCPPorts` is empty on purpose and must stay that
   way — it takes a static port, and Proton has none. qBittorrent's own view
   is Settings → Connection, and it must show the same number.

   ⚠ `ip netns exec` needs root — without `sudo` it fails with `setting the
   network namespace "wg" failed: Operation not permitted`, which reads like
   a broken namespace and isn't. The other three lines are fine unprivileged.

   After that, `protonvpn-healthcheck` is the standing answer to the same
   question — a timer that reads wg0's last handshake age every 60s and
   fails the unit once it passes 240s:
   ```bash
   systemctl status protonvpn-healthcheck.timer
   systemctl start protonvpn-healthcheck && journalctl -u protonvpn-healthcheck -n 5
   ```
   A tunnel that dies *after* boot is otherwise silent: `wg.service` is a
   `RemainAfterExit` oneshot, so it keeps reporting `active (exited)` while
   qBittorrent's traffic is black-holed. The check turns that into a unit
   in `systemctl --failed`, which clears itself on the first run that passes.

   ⚠ `-4` is not decoration. Without it curl inside the namespace prefers
   IPv6 and reports a `2a02:6ea0:…` Proton address — reassuring, but it
   answers the wrong question: BitTorrent peer connections and the NAT-PMP
   forward are both IPv4, so IPv4 is the path the kill-switch check has to
   cover. Pin the family on *both* lines so the two results are comparable.

5. [x] **Add the twelfth secret and the DNS records, for Traefik.** The web
   UIs are reachable at `https://<service>.arr.internal` and
   `https://<service>.arr.zjones.dev` — `prowlarr`, `sonarr`, `sonarr-anime`,
   `radarr`, `lidarr`, `navidrome`, `sabnzbd`, `qbittorrent`, and `traefik`
   for the dashboard — plus `bazarr` and `bazarr-anime`, added after this step
   was done (step 9). The firewall opens **only 80 and 443**; the service
   ports are not reachable directly, by design.

   ⚠ **The usernames are not all the same.** Eight of the nine log in as
   `admin`; Navidrome logs in as **`z`**. That is deliberate — Navidrome is a
   personal listening account, with playlists, favourites and play counts
   bound to the user, rather than a service admin — but it is exactly the kind
   of difference that reads as a wrong password.

   | Service | User | Secret under `nixflix:` |
   |---|---|---|
   | Prowlarr, Sonarr, sonarr-anime, Radarr, Lidarr | `admin` | `arrPassword` (one value, shared) |
   | qBittorrent | `admin` | `qbittorrentPassword` |
   | **Navidrome** | **`z`** | `navidromePassword` |
   | SABnzbd | *(no login)* | API key only |
   | Traefik dashboard | *(no auth)* | — |

   Read any of them without opening the editor:
   ```bash
   sudo cat /run/secrets/nixflix/navidromePassword; echo
   ```
   The `echo` matters — the values carry no trailing newline, so the prompt
   lands on the same line and it is easy to copy one character short.

   Two prerequisites, neither of which the switch can do for itself:

   1. [x] `sops secrets/galactica.yaml` → add `cloudflare/apiToken`, the same
      DNS-edit token the other three Traefik hosts already use. Activation
      fails without it, like any other missing secret. Only the
      `*.arr.zjones.dev` certificates need it; `*.arr.internal` is served
      from Traefik's own self-signed cert and works with no token at all.
   2. [x] In AdGuard on hopper, point `*.arr.internal` and `*.arr.zjones.dev`
      at **192.168.8.190**. Until then the names do not resolve and nothing
      loads — which looks exactly like Traefik being broken.

   `homelab.letsencryptStaging` is still `true`, so the first certificates
   come from Let's Encrypt's **staging** CA and browsers will warn on the
   `.zjones.dev` names. That is the intended order: prove issuance works,
   then set it `false` for this host. Staging and production certs use
   separate storage (`acme-staging.json` / `acme.json`), so flipping never
   requires deleting anything.

   ⚠ Names are `*.arr.*`, not `*.galactica.*` like the rest of the fleet.
   They follow the media **stack** rather than the host, so moving it later
   is a DNS change instead of re-entering every URL in Prowlarr's
   application list and each *arr's cross-references.

   Verified live once both were in place — all nine names answer through
   Traefik, `302` for the *arrs, Navidrome and the dashboard, `303` for
   SABnzbd, `200` for qBittorrent. The last two are the ones worth noting:
   SABnzbd would have returned `403 Access denied - Hostname verification
   failed` without its `host_whitelist`, and qBittorrent `401 Unauthorized`
   without `HostHeaderValidation = false`, so those two settings are
   confirmed rather than assumed. Handy re-check, no DNS needed:
   ```bash
   for h in prowlarr sonarr sonarr-anime radarr lidarr navidrome sabnzbd qbittorrent traefik; do
     printf '%-14s %s\n' "$h" \
       "$(curl -k -sS -o /dev/null -w '%{http_code}' --max-time 5 "https://$h.arr.internal/" 2>&1)"
   done
   ```

6. [x] **Prove one wildcard issuance, then leave staging.** The first switch
   issued per-subdomain certificates alongside the wildcard, because Traefik
   skips a domain only once a covering cert is already stored — so on a cold
   start the subdomain routers won the race. Every `-dev` router now names the
   same `main`+`sans`, which dedupes them. To confirm before the CA changes:
   ```bash
   sudo rm /var/lib/traefik/acme-staging.json
   sudo systemctl restart traefik
   journalctl -u traefik -f
   ```
   Exactly one issuance for `arr.zjones.dev` + `*.arr.zjones.dev`, and no
   per-subdomain requests, means it holds.

   Confirmed on 2026-09-04: one `Obtaining bundled SAN certificate` for the
   pair, two DNS-01 challenges (the base name and the wildcard each need
   their own TXT), one `Server responded with a certificate`, and no
   per-subdomain issuance at all — against the first run, where `lidarr` and
   `sonarr-anime` were issued individually before the wildcard arrived.
   `homelab.letsencryptStaging = false` is now set in `configuration.nix`.
   Production uses `acme.json`, a separate file from `acme-staging.json`, so
   the switch needs nothing deleted and flipping back is enough to undo it.
   Worth having got right first: production allows 50 certificates per
   registered domain per week, and the un-deduped form spent ten.

7. [ ] **Let Recyclarr build the profiles before importing.** It syncs the
   TRaSH guides into Sonarr, sonarr-anime and Radarr — custom formats, scores,
   quality definitions, and one quality profile each — so the profiles the
   import needs are created rather than hand-entered:

   | Instance | Profile it creates |
   |---|---|
   | Sonarr | `WEB-1080p (Alternative)` |
   | sonarr-anime | `[Anime] Remux-1080p` |
   | Radarr | `[SQP] SQP-1 (1080p)` |

   It runs daily on a timer and once at boot, after each *arr's `-config`
   service. To do it now rather than wait:
   ```bash
   sudo systemctl start recyclarr && journalctl -u recyclarr -n 40
   ```
   Then check the profiles exist in each UI before step 8. Indexers still have
   to be added to Prowlarr by hand — Recyclarr does profiles, not indexers.

   ⚠ Recyclarr takes ownership of custom formats and scores
   (`delete_old_custom_formats` and `reset_unmatched_scores` are both on), so
   hand-edits to those are reverted on its next run. Quality profiles you make
   yourself are safe — `cleanupUnmanagedProfiles` is deliberately off, and
   turning it on would delete every profile the managed list does not name.

   To move to 4K, set `sonarrQuality`/`radarrQuality` in `nixflix.nix`; the new
   profile appears on the next run and existing files are untouched, so only
   newly-grabbed releases follow it.

8. [ ] **Import the staged media** — point Sonarr/Radarr at
   `tank/media_staging/*` and run their import, which hardlinks into
   `/tank/nixflix_media/media/{tv,movies}`. Only destroy the staging datasets
   once the libraries look right; that is the last undo.

9. [ ] **Wire up the two Bazarrs.** Both are running after the switch but
   neither knows about anything yet — Bazarr keeps its configuration in its
   own database, not in Nix, so this part is genuinely by hand.

   | Instance | URL | Talks to |
   |---|---|---|
   | `bazarr` | `https://bazarr.arr.internal` | Sonarr (`127.0.0.1:8989`) + Radarr (`127.0.0.1:7878`) |
   | `bazarr-anime` | `https://bazarr-anime.arr.internal` | sonarr-anime (`127.0.0.1:8990`) only |

   ⚠ **There are two because Bazarr only speaks to one Sonarr and one
   Radarr.** Its config schema has scalar `sonarr.ip` / `radarr.ip` keys, and
   upstream has closed the multi-instance request as "won't happen" — the
   sanctioned answer is a second instance. `hosts/galactica/bazarr.nix`
   records the alternatives that were weighed and why none of them fit.

   1. [x] ⚠ **BLOCKING — set a login first, on both.** Settings → General →
      Security. Bazarr ships with authentication **off**, so from the moment
      the routes are live, anyone on the LAN can drive both instances through
      Traefik — and Bazarr's settings page shows the Sonarr/Radarr API keys in
      cleartext. None of the other services here behave this way. Do this
      before anything else in this step.
   2. [x] **Point each at its *arr(s).** Settings → Sonarr / Settings → Radarr:
      host `127.0.0.1`, the port from the table, SSL off, and the API key.
      Read the keys without opening the editor:
      ```bash
      for k in sonarrApiKey sonarrAnimeApiKey radarrApiKey; do
        printf '%-20s %s\n' "$k" "$(sudo cat /run/secrets/nixflix/$k)"
      done
      ```
      On `bazarr-anime`, leave Radarr **disabled** — enabling it there would
      have two instances managing the same films.
   3. [x] **Leave path mappings empty.** This is the classic Bazarr
      misconfiguration, and it does not apply here: Bazarr runs on the same
      host and the same filesystem as the *arrs, so the path Sonarr reports is
      the path Bazarr opens. Mappings are for the split-container case.
   4. [x] **Add providers and a languages profile.** Settings → Providers
      needs your own subtitle-site accounts; Settings → Languages defines a
      profile, which then has to be set as the default for series/movies or it
      applies to nothing new. Providers used: OpenSubtitles.com, Gestdown
      (Addic7ed proxy — no login needed, so it stood in for Addic7ed itself,
      which wanted either a paid captcha solver or a manually-refreshed
      cookie), subf2m.co, subsource.net, Subdl.

      ⚠ **The default-profile toggle only applies to shows/movies added to
      Bazarr *after* it's turned on** — this host's whole library was already
      imported (step 8), so the existing catalog needs the profile applied
      retroactively: Series/Movies list pages → select all → mass-edit →
      assign the language profile. Done without this, nothing already in the
      library gets searched at all.
   5. [ ] **Check what it writes**, once one subtitle has landed:
      ```bash
      ls -l /tank/nixflix_media/media/tv/*/*/*.srt | head
      ```
      Expect `bazarr media` and mode `-rw-rw-r--`. Group-writable is the point
      — a subtitle the *arrs cannot move is one a later rename leaves behind.
      That comes from `UMask=0002` plus `media` as Bazarr's primary group;
      both are in `bazarr.nix` and both are load-bearing.

   Reachability re-check, no DNS needed:
   ```bash
   for h in bazarr bazarr-anime; do
     printf '%-14s %s\n' "$h" \
       "$(curl -k -sS -o /dev/null -w '%{http_code}' --max-time 5 "https://$h.arr.internal/" 2>&1)"
   done
   ```
   ✅ Both `200`.

   Jellyfin notifications (optional, not blocking): Settings → Jellyfin
   Media Server on `bazarr` points at memory-alpha's Jellyfin with a
   dedicated API key (Dashboard → API Keys), so a subtitle download
   refreshes that item's metadata immediately instead of waiting on
   Jellyfin's own scan. Not yet mirrored onto `bazarr-anime`.

10. [ ] **One-time repair of the download tree's permissions.** Needed once,
   alongside the switch that carries the qBittorrent `UMask = "0002"` fix in
   `nixflix.nix` (since #197, upstream nixflix's own). A umask only applies to newly created files, so the fix
   covers new downloads and nothing already on disk.

   What went wrong: qBittorrent ran at the default 0022 and created every
   release directory `0755 qbittorrent:media`, so nothing else in the `media`
   group could write inside one. Unpackerr extracted sixteen RAR'd Sonarr
   grabs correctly and then failed every move back with `permission denied`.
   Sonarr imports needing to write there would have failed the same way.

   1. [x] Switch first, so new downloads stop reproducing it:
      ```bash
      sudo nixos-rebuild switch --flake .#galactica
      systemctl show qbittorrent -p UMask   # expect UMask=0002
      ```
   2. [x] Fix what is already there. `chmod -R g+w` adds group write and
      touches nothing else — it does not make files executable:
      ```bash
      sudo chmod -R g+w /tank/nixflix_media/downloads/torrent
      ```
   3. [x] Clear Unpackerr's abandoned output. It writes into
      `<release>_unpackerred/` beside each release; the sixteen from the
      failed run are stale and regenerable, since the `.rar` files are all
      still there. **Look before deleting:**
      ```bash
      sudo find /tank/nixflix_media/downloads/torrent -maxdepth 2 -type d -name '*_unpackerred' -print
      sudo find /tank/nixflix_media/downloads/torrent -maxdepth 2 -type d -name '*_unpackerred' -exec rm -rf {} +
      ```
      ✅ Returned nothing on this run — the sixteen had already cleared
      (imported or self-resolved) before this repair, so there was nothing
      left to delete.
   4. [x] Restart Unpackerr. It had exhausted `max_retries = 3` on all
      sixteen (`48 retries, 16 failed`), so it will not pick them up again on
      its own — the counters are in memory:
      ```bash
      sudo systemctl restart unpackerr
      journalctl -u unpackerr -f
      ```
      Expect `Extracted` rather than `Extraction Failed`, then Sonarr
      importing them within a few minutes.

      ✅ Not needed on this run — `0 extracting, 0 failed` in the queue
      summary confirmed nothing was stuck on extraction. ⚠ The four items
      that *were* sitting in the queue as "Completed item still waiting... no
      extractable files found" are a separate, unrelated snag: Sonarr/Lidarr
      rejecting the match (invalid episode, ID-only match, track-count or
      match-percentage below threshold), not an Unpackerr or permissions
      problem. "No extractable files found" there just means the release
      isn't an archive — nothing to unpack. Resolve those in each *arr's own
      Manual Import screen, not here.

11. [ ] **Bumping nixflix later is a deliberate, two-step move**, not a
   `nix flake update`. Since #197 the input is the `zjones-xyz/nixflix-exp`
   fork itself, pinned to an exact revision its CI has cleared against 26.11.
   To move it: merge upstream into the fork, let its CI go green, then set the
   fork's merge commit here. `DECISIONS.md` §10 has the procedure. A bare
   branch URL would let a routine update pull an unrehearsed revision into
   the fleet, which is precisely what the canary exists to prevent.

### Anime

`sonarr-anime` is enabled — a second Sonarr on port 8990 with its own root
folder (`media/anime`), which nixflix treats as a first-class service:
Prowlarr registers it as its own application and both download clients get a
matching category, so anime stays separated end to end.

**There is no `radarr-anime` here.** nixflix has shipped one since 6.1, but
upstream already deprecates both `-anime` modules after 7.1 in favour of anime
folders on the main Sonarr and Radarr, so don't add one. `sonarr-anime` will
need that migration at a later bump.

So anime films start in the **existing Radarr**, using their own root folder
(e.g. `media/anime-movies`) and an anime quality profile — the common
arrangement, since anime films are a far smaller category than series and
Radarr applies profiles per-movie. If that proves insufficient, a local
`radarr-anime` module plus the category/application wiring is the next step,
and would be a good upstream contribution: it fills a real asymmetry.

### Music — Lidarr and Navidrome, and the one real hazard

Navidrome (port 4533) streams the library; Lidarr (8686) acquires into it.
Navidrome runs *here* rather than on memory-alpha, unlike Jellyfin: audio
transcoding is cheap enough for this CPU, so the no-GPU argument that exiles
video playback does not apply, and serving from local disk skips an NFS hop.
Navidrome's `MusicFolder` follows Lidarr's root folder automatically, so the
two cannot drift apart.

⚠ **The existing music collection is the one genuinely irreplaceable thing in
this migration.** SHARES.md marks `music` 🛡 Protected, and the re-acquirable
table deliberately omits it — unlike `arr_media`, it cannot be re-downloaded.
Lidarr is not a read-only cataloguer: within its root folder it renames,
moves, and on upgrade deletes files.

So the config points Lidarr at a **fresh** `media/music`, and the old
collection stays where it is in `tank/media_staging`. When you do bring it
across, copy rather than move, and keep the staging copy until Lidarr has
matched the library and you have listened to a few albums:

```bash
# copy, do not move — the staging copy is the undo
rsync -a --info=progress2 /tank/media_staging/music/ /tank/nixflix_media/media/music/
```

Navidrome only ever reads the folder, so pointing *it* at the library is
risk-free; all the write authority is Lidarr's. If you would rather have
streaming now and defer the acquisition question, set
`nixflix.lidarr.enable = false` and give Navidrome an explicit
`settings.MusicFolder` pointing at the staging path — it does not need Lidarr
to work.

### Setup jobs that failed at boot

`prowlarr-indexers` and the `*-notifications` units wait up to 2 minutes for
DNS and for ntfy on memory-alpha (`nixflix-boot-waits.nix`). If memory-alpha
was down for longer, they fail while the apps themselves run fine. Once it is
up, re-run whatever `systemctl --failed` lists, then the ready targets:

```
sudo systemctl restart lidarr-notifications prowlarr-indexers   # as listed
sudo systemctl start {sonarr,sonarr-anime,radarr,lidarr,prowlarr}-ready.target
```

### FlareSolverr

Its startup includes a cold Chromium launch, measured at 43s on a *modern*
cloud runner, and a failed readiness probe kills the unit. Upstream now allows
120s inside a 180s start timeout, so the local overrides are gone (#280). If
this 2012 Xeon overruns that, raise `ExecStartPost` and `TimeoutStartSec`
together in `nixflix.nix`, both with `lib.mkForce`. `prowlarr-indexer-proxies`
requires FlareSolverr, so after a failed first start run
`sudo systemctl start prowlarr-ready.target` once it is up.

Worth confirming on first boot: `journalctl -u flaresolverr` should show it
becoming ready once, not looping, and Prowlarr's Settings → Indexer Proxies
should list a `FlareSolverr` entry tagged `flaresolverr`.

**Both since enabled:** `lidarr` (SHARES.md marks `music` 🛡 Protected, so
automating it was its own decision — taken, with `media/music` starting empty
and the existing collection imported rather than migrated in place) and
`recyclarr` (TRaSH profile sync, step 7).
SABnzbd is deliberately **outside** the VPN — usenet is already TLS to a paid
provider, so the tunnel would only cap throughput; `nixflix.nix` says so at
the option.

## 13. The homepages — tailnet + Pangolin (owner steps)

`hosts/galactica/homepages.nix` declares both dashboards (Tower's old
`homelab-stacks tower/homepage` and `tower/guesthome`, dead since the
bare-metal cutover) as pinned Homepage containers on loopback ports —
admin on `127.0.0.1:3010`, guest on `127.0.0.1:3011`. What each dashboard
*shows* is plain YAML in `hosts/galactica/homepage/{common,admin,guest}/`,
bind-mounted read-only; edit there and `nrs`, no Nix involved. CI lints
those files and checks them against each other (`checks/homepage-config`),
so a bad edit fails the PR rather than the dashboard. The switch itself
reuses the existing `nixflix/*` sops entries for the widget keys. What the
nix config cannot do is mint credentials and create Pangolin objects — that
is this section.

Both instances are already routed by the host's own Traefik —
`home.internal` / `home.zjones.dev` for admin, `guest.internal` /
`guest.zjones.dev` for guest — with matching AdGuard rewrites
(§14) pointing all four at galactica's LAN IP, so LAN access to both
works as soon as the switch lands. Steps below are for the tailnet
(admin) and public (guest) halves.

1. [x] **Tailnet auth key in sops — done.** A reusable, non-ephemeral key
   (admin console → Settings → Keys) is in `secrets/galactica.yaml` as
   `tailscale/authKey`, encrypted to all three recipients the `.sops.yaml`
   rule names, galactica's own host key included. ⚠ This had to land *before*
   the switch: `configuration.nix` references that key, and a sops entry whose
   key is absent from the file fails **activation**, not eval.

2. [x] **Switch — tailnet access confirmed.** Both halves happen on `nrs`
   with no interactive step: `authKeyFile` joins galactica itself (`--ssh`),
   and `homelab.tsdproxy` registers a *separate* node named `home` for the
   admin dashboard, so `https://home.peacock-koi.ts.net` serves it while
   galactica's own MagicDNS entry stays just the host's. Verified live.

   Why a second node rather than `tailscale serve`: MagicDNS maps names to
   devices and the `ts.net` zone has no alias, so serve can only ever answer
   on the node's own name. `modules/nixos/tsdproxy.nix` has the details.

   Two things this cost on the way in, both now fixed in-tree, recorded so
   the next host does not repeat them:

   - tsdproxy runs with host networking, so its dashboard shares the host's
     port space. Upstream's default 8080 is SABnzbd's on any nixflix host —
     the same collision `modules/nixos/adguardhome-sync.nix` documents. It
     now defaults to 8091 via `homelab.tsdproxy.port`.
   - `tsdproxy.port.1` takes the **published** host port, not the container's
     internal one: `443/https:3010/http` against a container publishing
     `127.0.0.1:3010:3000`. The stacks this replaced published `3000:3000`,
     so they could not distinguish the two.

3. [x] **Key expiry disabled — on `galactica` *and* on `home`.** Both done in
   the admin console (Machines → … → Disable key expiry). Servers, not
   laptops, and genuinely console-only: expiry is a control-plane property of
   the machine, not something a node can set about itself. ⚠ Two devices, not
   one — every name tsdproxy registers is its own Tailscale device with its
   own expiry, so anything added to `homelab.tsdproxy` later needs the same
   treatment or it silently drops off the tailnet in ~6 months.

Steps 1-3 above are done: the admin dashboard is on the LAN and the tailnet,
and the guest one is on the LAN. What remains — 4-8 below, the public
`guest.zjones.xyz` door — is tracked as **issue #124**, which carries the same
checklist plus the two traps worth knowing before starting: the sops entry in
step 5 must exist *before* the switch that references it (a missing key fails
activation, not eval), and `guest.zjones.xyz` has a LAN rewrite but no Traefik
router, so step 6 should be tested from on-network as well as off; step 6a
adds that router.

4. [ ] **Create the Pangolin Site.** Pangolin admin → Sites → create
   `galactica` (Newt connector). Copy the issued **id** and **secret**.

5. [ ] **Wire Newt up.** `sops secrets/galactica.yaml` → add the secret as
   `newt/clientSecret`; put the id in the `homelab.newt` block in
   `configuration.nix` and uncomment it; `nrs`. `systemctl status newt`
   should show the tunnel registered.

6. [ ] **Re-point the guest Resource.** Pangolin admin → Resources →
   `guesthome.zjones.xyz` → rename to `guest.zjones.xyz` and move it onto
   the `galactica` site with target `http://localhost:3011`
   (host-resolvable — Newt runs on the host, so container names do NOT
   resolve; `localhost:<published port>` does, same as memory-alpha's
   Jellyfin resource). Keep whatever auth/SSO the old Tower resource had.
   Verify from off-LAN (phone on cellular).

6a. [ ] **Add a `guest-xyz` Traefik router** (a `.nix` change, so a PR). In
   `homepages.nix`, add a router for ``Host(`guest.zjones.xyz`)`` on
   `websecure` with `tls.certResolver = "letsencrypt"`, pointing at
   `guest-svc`, the same fix memory-alpha uses for `jellyfin.zjones.xyz`
   (`jellyfin-xyz` in `modules/nixos/traefik.nix`). Without it, the LAN
   split-horizon rewrite sends LAN clients to galactica, where no router
   matches. The cert is a DNS-01 order in the `zjones.xyz` zone, so check
   galactica's `cloudflare/apiToken` can edit DNS there before switching.
   Keep it a separate router with no shared SANs, so a failed `.xyz` order
   can't touch the `guest.zjones.dev` cert. Verify from a LAN client:
   `curl -sI https://guest.zjones.xyz` returns the dashboard, not a 404.

7. [ ] **Verify the guest links actually work from outside.** The guest
   dashboard currently lists only Jellyfin (`jellyfin.zjones.dev`) — confirm
   that name resolves and routes publicly (it is also a Pangolin resource);
   if the public name differs, fix the href in
   `homepage/guest/services.yaml`. The other
   Tower-era guest links (Audiobookshelf, Grimmory, Shelfmark, 13ft) return
   as those services are re-homed.

8. [ ] **Retire the Tower stacks.** In homelab-stacks, delete (or mark
   migrated) `tower/homepage`, `tower/guesthome` and `tower/pangolin-newt`,
   and delete the old `tower` Site in Pangolin once nothing references it.

## 14. AdGuard/Unbound DNS — declarative config, migrating off the router

`configuration.nix` now imports `modules/nixos/dns.nix` and declares the
rewrites that previously lived only in the router's (GL.iNet, AdGuard bundled
in its firmware) mutable UI state. `mutableSettings = false` on that module
means AdGuard here won't accept UI edits that survive a rebuild — by design,
this is meant to become the one declarative source of truth, with
AdGuardHome-Sync replicating it out to the router (and later hopper/hamilton)
rather than each instance being hand-edited.

1. [x] **Set AdGuard admin credentials.** Done — `services.adguardhome.settings
   .users` declares `admin` with a bcrypt hash (`htpasswd -B -C 10 -n -b`),
   committed directly in `configuration.nix` per the reasoning above (can't be
   a sops secret: this config renders at build time, before secrets decrypt on
   the target host). Confirm login works after the first deploy, then change
   the password through the AdGuard UI is *not* an option under
   `mutableSettings = false` — a real rotation means generating a new hash and
   redeploying.
2. [x] **`.xyz` split-horizon scope — decided.** `.xyz` is the owner's
   convention for externally-routable names, terminated by Pangolin via a
   Newt tunnel — not Traefik, so the earlier "no Traefik router" framing here
   was checking the wrong layer. Resolved: `arr.zjones.xyz` is dropped
   entirely (the *arr stack doesn't need off-network access). `jellyfin` and
   the guest homepage (`guest.zjones.xyz` — renamed from `guesthome`, §13)
   keep the split-horizon treatment — meant to work both on- and
   off-network without Tailscale, so the AdGuard rewrite is a LAN-side
   shortcut alongside Pangolin's tunnel, not a replacement for it.
   `homeassistant` and the admin homepage (`home.*`, §13) deliberately get
   no `.xyz` name at all — stay Tailscale/LAN-only. Still worth confirming
   in Pangolin's own admin config (not this repo) that `jellyfin.zjones.xyz`
   and `guest.zjones.xyz` actually have resources configured, pointing at
   the right targets (memory-alpha for jellyfin, galactica for guest) — Newt
   itself only runs on memory-alpha in this repo today (`newt.nix`), which
   is fine since Newt's targets aren't restricted to localhost.
3. [x] **Deploy and verify — done 2026-09-06.** Deployed, then two real bugs
   found live and fixed (see git history): every rewrite loaded
   `enabled: false` (an undocumented per-rewrite toggle, Go bool zero-value
   when omitted), and OISD's filter URL had moved (`basic` renamed
   `small`). After both fixes, exact-match and wildcard rewrites
   (`tower.internal`, `jellyfin.zjones.dev`, `traefik.galactica.zjones.dev`,
   `memory-alpha.internal`) all confirmed resolving correctly via
   `dig @127.0.0.1`. AdGuard's web UI, found stuck on loopback-only, is now
   routed through Traefik at
   `adguard.galactica.internal`/`adguard.galactica.zjones.dev`.
4. [x] **AdGuardHome-Sync — confirmed working end-to-end 2026-09-07.**
   `modules/nixos/adguardhome-sync.nix` + galactica's own
   `services.adguardhomeSync` block: galactica as origin, the router as the
   first replica. Only syncs rewrites, filter lists, and client names —
   deliberately not `dns.serverConfig`/`dhcp.*`, since the router has its
   own upstream/DHCP needs that shouldn't be overwritten by galactica's.
   hopper/hamilton join `replicas` once they're rebuilt as the ephemeral
   resolvers discussed — not yet, neither exists.

   Getting the router side actually authenticating took a long chain of real
   bugs, found live, in order: (1) `network_mode: host` was missing, so the
   container's `127.0.0.1` was its own loopback, not galactica's; (2) the
   sync tool's own status-API port was never wired to `cfg.port` and
   defaulted to 8080, colliding with SABnzbd under host networking; (3) an
   empty replica `username` rendered as bare YAML (`username: `), parsing
   as `null` and failing the tool's own schema validation; (4) GL.iNet's
   bundled AdGuard ships with `users: []` — no default login at all, so
   every credential we tried (`admin`, empty, `root`) correctly failed
   against nothing; (5) hand-editing the router's `users:` block to add a
   real `adguardsync` user initially split into two malformed YAML list
   entries (name and password as separate `-` items) instead of one; (6)
   the module's `sed`-based secret substitution treated `&`/`\` in a
   password as sed metacharacters, silently corrupting it — replaced with
   `envsubst`; (7) the real, final blocker: GL.iNet's bundled AdGuard runs
   with a `--glinet` flag that routes *all* auth through the router's own
   webui login, so every one of AdGuard's own auth paths (Basic Auth, even
   a genuinely valid `/control/login` session cookie) 401'd regardless of
   correct credentials. Removing `--glinet` from `/etc/init.d/adguardhome`
   on the router restored normal AdGuard auth, and plain Basic Auth
   (matching how origin auth already works) then succeeded. A real sync run
   confirmed live: rewrites, filters, and client settings all applied to
   the router with no errors.

   Full CRUD confirmed live, not just adds: dropping the retired
   `nixie.internal`/`*.nixie.internal` rewrites from galactica's declared
   list (memory-alpha's old name) was deliberately used as a delete-path
   test — the very next cron cycle cleanly deleted both from the router,
   no errors, no oscillation.

   Two loose ends from that chain, now resolved or downgraded:
   - The `--glinet` removal was done interactively via SSH and wasn't
     persistent — confirmed the hard way when a router firmware update
     rebooted it and auth broke again exactly as predicted. Fixed
     properly now; see item 5.
   - The router's bundled AdGuard (`0.107.73`) is older than galactica's
     (`0.107.78`); a firmware update was applied hoping to close that gap,
     but it didn't change AdGuard's version — apparently the newest GL.iNet
     currently ships. One rewrite (`arr.zjones.dev`) was seen deleted then
     re-added across two early cycles, but that window coincided with the
     still-unresolved auth debugging, not a repeatable pattern — several
     clean cycles since (including the nixie delete test) show no further
     oscillation. Not chasing this further unless it actually recurs;
     downgrading galactica's own AdGuard to match would trade a real
     version back for a cosmetic match, which isn't worth it for a WARN
     that hasn't caused any actual sync failure.
5. [x] **`--glinet` removal survives a reboot — verified 2026-09-08.** Fixed
   in `/etc/rc.local` (a first attempt via `vi` split the `sed` command
   across two lines, silently breaking it — rewritten with a `cat` heredoc
   instead to avoid the interactive-editor pitfall):
   ```
   sed -i "s/--glinet //g" /etc/init.d/adguardhome
   service adguardhome restart
   ```
   above `exit 0`. Deliberately rebooted the router to confirm rather than
   wait for an incidental one — `rc.local` correctly stripped `--glinet`
   again on boot, and Basic Auth against the router's AdGuard still
   succeeded afterward. Tradeoff accepted knowingly: this also drops the
   AdGuard stats widget from the GL.iNet router's own dashboard (that
   integration depends on `--glinet`).
7. [x] **Fleet-wide inter-host DNS outage, root-caused and fixed —
   2026-09-08.** SSH to `memory-alpha.internal` started failing the
   morning after §14 item 4 was confirmed working. Long diagnostic chain,
   in order, each one ruled out before finding the real cause: dnsmasq's
   forward-to-AdGuard config (`server=127.0.0.1#3053` — fine), AdGuard's
   own DNS cache (cleared it, still broken), the `--glinet` flag
   (temporarily restored it as a test — no effect, ruled out; then
   discovered it had been left restored from that test and was quietly
   breaking sync auth again, stripped a second time). The actual cause:
   `dns.nix`'s `clients.persistent` list never set `use_global_settings`,
   which defaults to Go's zero-value `false` — disabling AdGuard filtering
   (rewrites included, since they're implemented as part of the filtering
   subsystem) specifically for queries sourced *from* the 8 listed fleet
   IPs, while any unlisted device resolved normally the whole time. This
   almost certainly broke galactica's own inter-host resolution from the
   day `clients.persistent` was first added — unnoticed because most
   testing went through `127.0.0.1`, which isn't on the list. The router
   replica inherited the identical bug via AdGuardHome-Sync, since sync
   just mirrors whatever origin reports.
   Fixed in `dns.nix` (every client now gets `use_global_settings = true`,
   PR #102) and confirmed live: `dig @192.168.8.1 memory-alpha.internal`
   resolving correctly, `ssh memory-alpha.internal` working again.
   Also added: `systemd.services.adguardhome-sync.restartTriggers` on
   AdGuard's own settings, so a rewrite/client/filter change from `nrs`
   reaches the router immediately instead of waiting up to 10 minutes for
   the next cron tick.
8. [ ] **Repoint DHCP later, not yet.** Once galactica's AdGuard is confirmed
   correct and stable, add it to the GL.iNet DHCP DNS server list (primary or
   alongside the router) — a separate, deliberate cutover step, not part of
   this change.
   Idea for whenever this happens: DHCP hostname reservations (the
   `dhcp-host=` lines rendered into the router's dnsmasq config) and
   AdGuard's rewrites are currently two independently hand-maintained lists
   that happen to agree — no single source of truth ties a lease's name to
   its rewrite. Worth figuring out then whether AdGuard's own DHCP handling
   (`dns.serverConfig`/`dhcp.*`, deliberately excluded from what
   AdGuardHome-Sync propagates today, per item 4) could take over DHCP
   entirely and derive rewrites from leases, or whether reservations should
   just get declared in Nix alongside `clients.persistent` so a name only
   has to be typed once.

## 15. Ferdium, Karakeep, Paperless-ngx, Syncthing — owner steps before first switch

`hosts/galactica/{ferdium,karakeep,paperless,syncthing}.nix` declare all
four as containers, routed by this host's Traefik (`*.internal`/`*.zjones.dev`,
matching rewrites in §14/`configuration.nix`) and given their own tsdproxy
tailnet node each (§13 has the "why a separate node per name" reasoning).

**The inventory pass (2026-09-13) found the real Unraid appdata backup at
`/tank/sort/unraid_appdata/<service>`, NOT `tank/backups/sidepool-pools`** —
that path was the raw drive image; `unraid_appdata` is the already-extracted,
organized copy. Sizes: `karakeep` 67M, `ferdium-server` 275M, `paperless` 9.0K
(leftover container config only — see item 5), `syncthing` 126K
(owner-confirmed junk, matches the earlier decision to leave it dropped).

1. [x] **Secrets generated and `sops`-ed in.** `karakeep/nextAuthSecret`,
   `karakeep/meiliMasterKey`, `paperless/secretKey`, and
   `paperless/adminPassword` are in `secrets/galactica.yaml` (random,
   `openssl rand`). ⚠ This had to land *before* the switch, same reasoning as
   every other sops-backed secret on this host: a referenced key missing from
   the file fails **activation**, not eval. Ferdium and Syncthing need no
   secrets of their own.
2. [x] **First switch — done and verified, 2026-09-13.** All seven
   containers came up healthy; all eight routes (`*.internal` +
   `*.zjones.dev` × four services) returned correct codes; all four LE
   certs issued cleanly. Hit one real, unrelated incident along the way —
   a stray, Nix-untracked `tailscale serve` config on galactica's own
   tailnet identity blocked Traefik's port 443 rebind — fixed live and
   the stray config since cleared.
3. [x] **Confirm logins, then lock signups down — all done 2026-09-13.**
   Restored data (item 4) meant the original Unraid-era accounts came back
   with it — the plan changed from "create a new account" to "confirm the
   old one still logs in," per the reasoning worked out live before the
   restore. (Paperless-ngx's own admin-login confirmation is tracked
   separately under item 5 — its data was never touched by a restore, so
   it was never in scope here.)
   - [x] **Ferdium — confirmed working, 2026-09-13.**
     `IS_REGISTRATION_ENABLED` flipped to `"false"` in `ferdium.nix`.
   - [x] **Karakeep — confirmed working, 2026-09-13.**
     `DISABLE_SIGNUPS=true` set in `karakeep.nix`'s `karakeep-web`
     environment.
   - [x] **Syncthing GUI password set, 2026-09-13.** Was unauthenticated by
     default; now has one, since its GUI is reachable over the tailnet.
4. [x] **Ferdium + Karakeep restore — done 2026-09-13.** Both got their own
   ZFS datasets (not directories in the shared `tank/appdata`), tagged
   `homelab:tier=precious` + `org.torsion.borgmatic:backup=auto`
   (`BACKUP-BORG.md`'s "First appdata subtrees promoted" section). The
   ~10 minutes of fresh throwaway state each had generated since the first
   switch (empty sqlite DBs, Ferdium's JWT keys) was discarded — nothing
   in it was worth keeping — then the real Unraid backups were copied in
   from `/tank/sort/unraid_appdata/{ferdium-server,karakeep}` and both
   containers restarted.

   Two wrinkles hit during the restore, recorded so they aren't a surprise
   next time:
   - Karakeep's backup folder turned out to have **two** copies of
     `db.db`/`queue.db` — the real ones at the top level (1.68M, matches
     Karakeep's documented `DATA_DIR/db.db` layout) and a second, smaller
     (585K) pair nested one level down in the backup's own stray `data/`
     subdirectory — almost certainly orphaned cruft from an earlier
     Karakeep version's storage layout, not the live data. The top-level
     pair is what `karakeep.nix`'s mount actually reads; the nested copy
     landed alongside it harmlessly (Karakeep never looks there) and was
     deleted for hygiene.
   - Ferdium's backup `data/` subfolder also had its own leftover
     `.tailscale_state` (an Unraid-side sidecar, unrelated to this host's
     tsdproxy) — copied in by the broad `cp -a`, then deleted; harmless,
     just clutter.

   Verified live: Ferdium repackaged 441 real recipes from the restored
   bundle on startup; Karakeep started clean against the restored DB and
   Meilisearch index. Both containers healthy, both routes responding.
5. [ ] **Paperless-ngx — not a restore, already repointed.** The Unraid
   `appdata` share's paperless folder was only leftover container config
   (9.0K); the real, live instance was already sitting at
   `/tank/documents/paperless/{data,media,export}` (real `db.sqlite3`, real
   archived documents) — likely mounted there directly on the old setup
   rather than through the appdata share. `paperless.nix` now points its
   bind mounts there instead of a fresh `tank/appdata/paperless` tree, so
   there is nothing to copy for those three. **Before the first switch:**
   - [x] **Pre-switch backup — done.** A fresh `borgmatic` offsite run plus
     `zfs snapshot tank/documents@pre-paperless-nixos`, both against the
     live data, before the container comes up.
   - [ ] **Admin login — credentials retrieved from 1Password, login not
     yet confirmed.** `PAPERLESS_ADMIN_USER=z` / the generated password in
     `secrets/galactica.yaml` only ever *creates* a user; it will not touch
     or reset the existing one, so it's a fallback only in case the
     restored DB turns out to have no superuser.
   - [x] **Chowned the existing tree to match `USERMAP_UID`/`GID` — done
     2026-09-13.** Not previously set — the paperless-ngx image defaults to
     a baked-in `1000:1000`, but `paperless.nix` now sets both to user
     `z`'s uid/gid so the container can also write into the new
     NFS-exported inbox (below).
     `chown -R z:users /tank/documents/paperless/{data,media,export}`
     before first switch, or the webserver may not be able to read/write
     its own existing files.

   **Scan inbox — new, resolved 2026-09-13:** owner's call, scans land in
   `/inbox/paperless` on the NVMe root (`fileSystems."/"`, NOT `tank`) —
   fast, and no redundancy/offsite needed since dropped files are consumed
   into `tank/documents` (which IS backed up) within moments.
   `paperless.nix` creates the directory, mounts it as the container's
   `/usr/src/paperless/consume`, and NFS-exports it (`192.168.8.0/24`,
   `async` — durability is deliberately traded for speed here, see the
   file's header). SMB is planned but not built yet; add it when it
   actually matters, in whatever module ends up owning Samba fleet-wide
   (none does yet).
6. [x] **Key expiry disabled on the four new tsdproxy nodes — done
   2026-09-13.** Same trap §13 already hit: every `homelab.tsdproxy`-
   registered name is its own Tailscale device with its own expiry.
   `ferdium`, `karakeep`, `paperless`, and `syncthing` all set in the
   admin console alongside `home`.
7. [x] **Dashboard icons — confirmed rendering, 2026-09-13.**
   `homepage/admin/services.yaml`'s new `Apps` group's four icons
   (`ferdium.png`, `karakeep.png`, `paperless-ngx.png`, `syncthing.png`,
   pulled from walkxcode/dashboard-icons at runtime) all render correctly.
8. [x] **Three real bugs found by review, fixed and verified — done
   2026-09-14.**
   - **Syncthing was running as root.** `config.users.users.z.uid`
     evaluates to `null` (normal users get their uid at activation, not
     eval), so `PUID`/`USERMAP_UID`/every tmpfiles rule referencing it
     were silently rendering an empty string. Paperless came out fine by
     coincidence (its entrypoint falls back to a baked-in uid 1000, which
     happens to equal `z`'s real one); Syncthing has no such fallback and
     ran fully as root under `--network=host` — confirmed via `docker top`.
     Fixed by pinning `users.users.z.uid = 1000` in `configuration.nix`
     (matches the uid `z` already had — a no-op for the running system,
     but now gives Nix eval a real value). One follow-up the fix itself
     caused: `/tank/appdata/syncthing`'s config/certs/db had all been
     created while it ran as root, so once it correctly started dropping
     to uid 1000 it couldn't read its own files and crash-looped —
     `chown -R z:users /tank/appdata/syncthing` once, live, resolved it.
   - **Paperless login 403'd on two of its three hostnames.** Only
     `PAPERLESS_URL` was set, so Django's `CSRF_TRUSTED_ORIGINS` held only
     `paperless.zjones.dev` — confirmed live with a raw login POST:
     `paperless.internal` (and by the same mechanism, the dashboard's own
     `paperless.peacock-koi.ts.net` link) hit a hard `403 CSRF
     verification failed`; `paperless.zjones.dev` passed clean. Fixed with
     `PAPERLESS_CSRF_TRUSTED_ORIGINS` (all three names) and
     `PAPERLESS_PROXY_SSL_HEADER` (Django couldn't otherwise tell the
     Traefik-terminated request was HTTPS).
   - **None of the four services declared a dependency on `tank` being
     mounted**, unlike the established `nixflix.nix`/`bazarr.nix` pattern.
     Every crypttab entry for `tank` is deliberately `nofail`, so a
     degraded boot with the array unimported is a real, supported state on
     this host — in it, these containers would start anyway and
     Paperless would run its migrations into a fresh empty database over
     the live document archive. Added `RequiresMountsFor` to every
     container unit that touches a `/tank` path, matching the existing
     pattern.

   Also cleaned up stale comments in `ferdium.nix`/`karakeep.nix` that
   still described the appdata as fresh/deferred after the restore landed,
   and trimmed `paperless.nix`'s header, which had drifted well past this
   repo's comment-budget convention.

## 16. Part-DB, HomeBox, Spoolman — owner steps before first switch

`hosts/galactica/{partdb,homebox,spoolman}.nix` declare all three as
containers, same shape as §15's four: Traefik router pair, tsdproxy tailnet
node, appdata restored from the Unraid backup. New this time: a real
subdomain grouping, `*.maker.{internal,zjones.dev}` — confirmed live that
tsdproxy rejects dotted node names (`partdb.maker` fails RFC 1123
validation), so the tailnet name stays flat (`partdb.peacock-koi.ts.net`)
while Traefik/DNS get the grouping. `configuration.nix` wildcard-rewrites
`*.maker.{internal,zjones.dev}` rather than one entry per service, and all
three `-dev` routers request the same `maker.zjones.dev` wildcard cert
(dedup, same mechanism as `arr.zjones.dev`) instead of three single-name
certs.

⚠ **Deliberately NOT promoted off the default appdata tier this time** —
unlike ferdium/karakeep, these three stay as plain directories in the
shared `tank/appdata` dataset (parity only, no offsite). Part-DB already
had this decided in `SHARES.md`'s tier table (🛡 Protected); HomeBox and
Spoolman just default the same way since nothing this time asked for the
opposite. Revisit per-service if that changes.

⚠ **Spoolman has no authentication at all**, by upstream design — owner's
call to leave it behind tsdproxy/Traefik only for now. A Traefik BasicAuth
middleware is the natural fix if that's ever wanted; not built.

1. [x] **Secrets generated and `sops`-ed in.** `partdb/appSecret` (random,
   `openssl rand -hex 32`) and `homebox/apiKeyPepper` (random, `openssl
   rand -base64 48`) are in `secrets/galactica.yaml`. The pepper wasn't
   originally planned — HomeBox panics on startup without
   `HBOX_AUTH_API_KEY_PEPPER` set to ≥32 bytes, confirmed live, undocumented
   in any compose example checked beforehand. Spoolman needs no secret.
2. [x] **First switch — done and verified, 2026-09-15/16.** All three
   containers came up; `*.maker.internal`/`*.maker.zjones.dev` all
   returned correct codes once the HomeBox pepper fix landed; the shared
   `maker.zjones.dev` wildcard cert issued cleanly (one cert covering all
   three, confirmed in the Traefik log — the dedup worked as designed).
3. [x] **Appdata restored — done 2026-09-15/16.** Stopped all three,
   copied in from `/tank/sort/unraid_appdata/{partdb,homebox,spoolman}`
   (Part-DB: only `db/app.db` existed in the backup, no uploads/media were
   ever populated; HomeBox: the whole backup folder was already shaped
   like the container's `/data`, its `.tailscale_state` dropped; Spoolman:
   same, then `chown -R z:users` since the image runs as a fixed uid 1000
   — deliberately, matching `z` now, not a coincidence this time), restarted.
   Part-DB went from a hard 500 (`no such table: users` — expected on an
   empty fresh DB) to a clean 302 once restored.
   - [ ] **Confirm Part-DB/HomeBox logins** with whatever credentials you
     used on the old Unraid setup — not yet done, only the restore itself
     was verified (the routes respond, not that a specific login works).
     Spoolman has no login to confirm.
4. [x] **Verified container UIDs, per the §15 lesson — done.** `docker top
   <name> aux` for each: Part-DB runs as `www-data` (uid 33, the image's
   own default, matches the backup's ownership via `cp -a`), HomeBox runs
   as root (its own documented default — no privilege-drop mechanism
   exists for it, unlike Syncthing), Spoolman runs as `z` (uid 1000,
   deliberate). No mismatch found this time.
5. [ ] **Key expiry disabled on the three new tsdproxy nodes** —
   `partdb`, `homebox`, `spoolman` — same trap as every prior batch.
6. [ ] **Dashboard icons.** New `Maker` group references `part-db.png`,
   `homebox.png`, `spoolman.png` — confirm they render; walkxcode/
   dashboard-icons naming doesn't always match the project's own name
   exactly.

---

## 17. Power draw — the measurements this box has never taken

`PLATFORM.md` §13 is the analysis: an estimated **~90–140 W at the wall** (it was
~105–155 W before the 2026-10-06 pull), with the reclaimable share now
concentrated in two places — §13c item 2's unverified BIOS idle configuration and
item 3's LSI. **Nothing here blocks anything**; it is queued work, ordered so each
step makes the next one interpretable.

⚠ **Still not one measured watt.** Every figure in §13 is a datasheet estimate,
including the ~13 W that item 1 has now collected. Step 1 is what changes that,
and it is free.

⛔ **The array spins continuously, decided 2026-10-29** — `PLATFORM.md` §13f is
closed and items 6–9 below retired with it. §13e is still the reason, and still
what to read before anyone proposes parking a disk here again.

1. [ ] **Baseline at the wall.** ✅ Unblocked: #294 made galactica the NUT
   server, so `upsc ups` now reports `ups.load` and usually `ups.realpower`. Record the
   idle figure here before changing anything else, or every later number is
   uninterpretable. The BMC cannot substitute: this board has no PSU power
   sensor.
2. [ ] **Read the CPU's idle behaviour.** Needs no hardware and can happen
   today (`linuxPackages.cpupower`, `linuxPackages.turbostat`):
   ```sh
   cpupower idle-info
   cpupower frequency-info | head -20
   turbostat --quiet --show PkgWatt,CPU%c1,CPU%c6,Pkg%pc6 sleep 60
   ```
   Record `PkgWatt` and `Pkg%pc6` at idle. Deep-idle residency near zero with
   `PkgWatt` in the twenties means the BIOS is restricting C-states, which is
   step 3.
3. [ ] **Check `Power Technology`** on the next trip into BIOS setup
   (`Advanced → CPU Configuration`). Worth 10–20 W if it is restricted —
   `PLATFORM.md` §13c item 2. Re-run step 2 afterwards; that is the
   confirmation, not the setup screen. Already added to §5's post-CMOS-clear
   checklist so a battery change does not silently undo it.
4. [x] **✅ Interim: park `sidepool`'s four disks — overtaken by the pull, done
   2026-10-06.** This step existed only for the case where §9 step 3 was weeks
   out. It was not: all four disks and the written-off MX100 left the case in the
   same session that brought `h-YWAH` in, so the ~13 W was collected the durable
   way and there is nothing left to park. ⚠ The `hdparm -S`/`-y` procedure that
   stood here is deliberately *not* kept for reuse — nothing else in this chassis
   can be parked without touching a live `tank` member, which `PLATFORM.md` §13d
   rejects. It also carried four full serials, which the repo's masking
   convention no longer allows.

   One thing from it is worth keeping, because it outlives the disks: `hdparm`
   on this HBA can return `SG_IO: bad/missing sense data`, meaning the SAT layer
   is not passing ATA through. `sg_start --stop` (`sg3_utils`) or
   `sdparm --command=stop` issue SCSI START STOP UNIT instead, which mpt3sas
   translates — but neither has an equivalent of `-S`, so a re-arm would need a
   systemd timer. `PLATFORM.md` §13e records why that matters generally.

5. [ ] **Weigh the LSI — now the largest item left.** ⭐ The precondition is met:
   `sidepool`'s disks and the MX100 came out 2026-10-06, so ports 2–7 are empty
   and the card drives two SSDs while still drawing ~9 W. `PLATFORM.md` §13c item 3
   has the port arithmetic; the short version is that the ASM1166 is a proven
   replacement (§6e: Gen3 x2, no downgrade marker) and the real trade is that it
   needs two BIOS settings held where the LSI needs none — §1's landmine. Not a
   decision to make from the desk.
   ⭐ **Bundle it with §5's coin cell and the BIOS rows.** The battery is the
   failure that landmine is exposed to, and steps 3 and 5 here want the same
   case-open visit. Doing them together is what makes the controller swap safe
   rather than a new dependency on an unreplaced 2011 cell.
   ⭐ **Nothing in §21 stands in the way, and this item claimed one step did.**
   §21 step 10 records the pull as done 2026-10-11; its box is open only for the
   `h-YWAH` caddy label, which has no bearing on the card. §3's initrd
   verification (first run 2026-10-25) confirms it: nine disks, X4WE not among
   them, two BX500s on the LSI. The card already drives those two and nothing
   else, so this measurement waits on nothing but the next case-open visit.
   `PLATFORM.md` §13c item 3 carries the correction.
6. [x] **~~Measure the seed set.~~ RETIRED 2026-10-29** with §13f — it existed
   to size the seed tier. If the question ever returns: the number wanted is the
   *active seed* total (`du -sh /tank/nixflix_media/downloads` plus
   qBittorrent's own), it includes book and manga torrents since the reading
   stack shares `downloadsDir`, and since #206 it converges on 14 days of
   everything plus the one indefinitely-seeding indexer.
7. [x] **~~Count concurrently seeded torrents.~~ RETIRED 2026-10-29** with §13f
   — it only ever picked `h-SDCP` over a bought SSD.
8. [x] **~~Burn `h-SDCP` in before trusting it.~~ RETIRED 2026-10-29** with
   §13f. The disk stays in the drawer uncommitted, where `docs/DISK-DRAWER.md`
   and `PLATFORM.md` §12 already require a burn-in before it is trusted.
9. [x] **~~Settle the blockers §13f does not remove.~~ RETIRED 2026-10-29** —
   they were blockers only to a spin-down, and §13e keeps every one as a fact
   about the host. One survives for a different reason: **Paperless-ngx's
   SQLite database and Whoosh index are on the RAIDZ1 spinners**
   (`/tank/documents/paperless`, §15), restored in place rather than onto the
   special vdev. That is a latency question now, not a power one, and moving
   just its `data` dir to `tank/appdata` is still the small fix.
10. [ ] **Check whether borgmatic's nightly run re-reads everything.** Its ZFS
    hook mounts each snapshot at a fresh path per run and borg's files cache is
    path-keyed; if that defeats the cache, 01:30 is hours of reading the whole
    Critical + Precious set rather than a metadata sweep (§13e item 3). ⭐ Kept
    after §13f closed because it was never really a power item: a backup that
    re-reads everything nightly is a duration and array-load problem on a pool
    that stays spinning either way. Compare the job's duration and read volume
    against the amount of data that actually changed that day.

---

## 18. The reading stack — owner steps

⚠ **§18, not §17**, and deliberately leaving a gap: PR #113 (galactica's idle
power draw) has carried its own §17 since 2026-09-10, with five `PLATFORM.md`
pointers into it. Renumbering here rather than there is the cheaper of the two,
and a gap is harmless where a duplicate section number is not — that exact
collision has already merged silently into this file twice, per #113's own notes.

Written alongside `READING-STACK.md`; deployed in the order below.

1. [x] ⚠ **Watch the first certificate issuance — all six services register in
   one switch.** ⟨An earlier draft of this item said to land one service first.
   That is not achievable as the change is shaped: both halves are imported
   together and every service registers in `homelab.readUpstreams` at once. The
   check below is the real safeguard.⟩

   The `read.*` group requests **no certificate at all while it is empty**, so
   the wildcard is issued the moment that switch lands — and
   `homelab.letsencryptStaging = false` is already set here, so it goes straight
   to **production**. There is no per-group staging dry-run: flipping the flag
   would move the *media* stack's certs to staging storage too and warn on every
   `*.arr.zjones.dev` name meanwhile.

   The budget is shared: production allows 50 certificates per **registered
   domain** per week, and `read.zjones.dev` and `arr.zjones.dev` are both
   `zjones.dev` — the allowance §12 item 6 records spending **ten** of, when
   `arr`'s un-deduped first switch issued per-subdomain certs ahead of the
   wildcard. Watch it happen:

   ```bash
   journalctl -u traefik -f
   ```

   What good looks like: exactly one `Obtaining bundled SAN certificate` for
   `read.zjones.dev` + `*.read.zjones.dev`, two DNS-01 challenges (the base name
   and the wildcard each need their own TXT), and **no per-subdomain requests**.
   All six `-dev` routers name an identical SAN set, so the dedup should hold —
   the residual risk is the cold-start race, where routers start ACME orders
   before the first covering cert is stored.

   ⚠ **If it does race**, you spend up to six certificates rather than one and
   the wildcard is stored regardless, so it is self-correcting rather than
   fatal — but it eats shared budget, so check before doing anything else that
   issues. Nothing to undo either way.

   ✅ **Watched on the live host 2026-09-17: it did not race.** Exactly one
   `Obtaining bundled SAN certificate` for `read.zjones.dev, *.read.zjones.dev`,
   two DNS-01 challenges, no per-subdomain requests. One certificate spent, and
   `acme.json` carries the wildcard.
2. [ ] **Point the tailnet at AdGuard** — ⚠ possibly already done; check
   before changing anything. A container on galactica resolved
   `audiobookshelf.read.zjones.dev` to `192.168.8.190` through MagicDNS on
   2026-09-17, and no public resolver can return a private address, so the
   tailnet already reaches something that knows the rewrite.

   If it turns out not to be set: Tailscale admin console → DNS → nameservers.
   Without it none of the `.zjones.dev` names resolve off-LAN and the Tailscale
   half of `READING-STACK.md` §7 does nothing. Not expressible in Nix, which is
   why it is here.
3. [x] **Create the datasets, before anything starts — including before the
   first `nixos-rebuild switch`.** ⚠ Two things will occupy the mountpoint if the
   dataset is not there first: Docker materialises a missing bind-mount source as
   an empty root-owned directory, **and `systemd-tmpfiles` creates
   `/tank/books/library/{ebooks,audiobooks,manga}` on every run** — those three
   are declared in `reading-acquisition.nix`, so a switch is enough to do it.
   ⚠ `tank/books` **already exists** — created 2026-09-02 during the array
   build, empty, with `homelab:tier=protected` already set `local`. So its two
   commands are no-ops; only the podcasts dataset and the subdirectories are new.
   All of this needs `sudo`.
   ```bash
   sudo mkdir -p /tank/books/library /tank/books/bookdrop
   # Podcasts are Re-acquirable, and tier is a dataset property — so NOT under
   # tank/books, which would back up re-downloadable audio as Protected forever.
   sudo zfs create tank/podcasts
   sudo zfs set homelab:tier=re-acquirable tank/podcasts
   ```
   `/tank/books/staging` is deliberately absent here: `systemd-tmpfiles` creates
   it at switch, owned by a user that does not exist yet.
   `bookdrop` is a **sibling** of `library`, not inside it, so a half-imported
   drop is never scanned as library content.

   ✅ **Verified 2026-09-17**, after the switch: `tank/books` is `protected` and
   `tank/podcasts` `re-acquirable`, and `library` carries its three
   subdirectories with `staging` beside it as `shelfmark:media 0775`.
4. [x] **Own the library tree, and check the two numbers first.** Group ownership
   of what Grimmory writes comes from the **setgid bit**, not from a `GROUP_ID` —
   there is no numeric `media` gid to hand it (`READING-STACK.md` §4.7).
   ```bash
   getent group media        # confirm it exists; note its number
   id -u z                   # confirm 1000 before using it below
   chown 1000:media /tank/books/library /tank/books/bookdrop
   chmod 2775 /tank/books/library /tank/books/bookdrop
   ```
   ⚠⚠ **Read `READING-STACK.md` §4.7 before this step — it is blocking.** Two
   nixflix modules `mkForce` the `media` group to an empty set, so it has **no
   gid** and `z` is **not a member**, both of which affect the existing media
   stack too. Until that is resolved the acquisition services cannot write to the
   shared trees. Start by capturing the live state, which every option below
   depends on:
   ✅ **Read on the live host 2026-09-17:** `media:x:991:unpackerr` — gid **991**
   (not nixflix's 169, which is why the resolver reads `getent` at unit-start
   instead of trusting the constant), and `z` is **not a member**
   (`uid=1000(z) gid=100(users)`). The uid is 1000 as assumed.
   Superseded since: #222 pinned the gid to 991 and #228 removed the resolver,
   so Grimmory now also gets `GROUP_ID=991` directly (`READING-STACK.md` §4.7).
   ```bash
   sudo chown 1000:media /tank/books/library /tank/books/bookdrop
   sudo chmod 2775 /tank/books/library /tank/books/bookdrop
   ```
   ✅ **Verified 2026-09-17:** both are `1000:991` and `drwxrwsr-x` — the setgid
   bit is really set, which is the half that carries group ownership.

   ⚠ Still outstanding, and it affects the *existing* media stack rather than
   this one: `users.users.z.extraGroups = [ "media" ];` so you can write the
   media trees as yourself. One line, worth doing on its own — and the reason
   `/tank/appdata/suwayomi` reads as `Permission denied` to you today.
5. [x] **Create the five sops secrets** in `secrets/galactica.yaml`. ⚠ All must
   exist *before* the switch or sops-nix fails it — the nixflix precedent.
   - `reading/grimmoryDbPassword` — one value, rendered into both Grimmory's
     `DATABASE_PASSWORD` and MariaDB's `MARIADB_PASSWORD`.
   - `reading/grimmoryDbRootPassword` — also the account a borgmatic dump uses.
   - `reading/bookbridgeSecretKey` — the Fernet key (§4.5: it must not be
     generated into `/data`, beside the ciphertext it protects).
   - `reading/bookbridgeWebSecretKey` — so sessions survive a restore.
   - `reading/chaptarrApiKey` — ⚠ also the value to paste into Chaptarr's UI. If
     Chaptarr generates its own instead, Prowlarr's application entry mismatches.
   ✅ **Done 2026-09-17**, all five — the switch reaching activation at all is
   the proof, since sops-nix fails it otherwise.

   ⚠ MariaDB reads its two values **only while initialising an empty datadir**;
   rotating either afterwards is an `ALTER USER` inside the database, not a
   switch. And no template carries `restartUnits` (matching `homepages.nix` and
   `nixflix.nix`), so rotating any of these needs a manual container restart.
6. [x] **Expect Grimmory to fail once on first boot**, and do not chase it.
   `oci-containers` has no equivalent of compose's `depends_on: service_healthy`,
   so its first start races MariaDB initialising its datadir. The restart *is*
   the wait loop (`RestartSec = 15`, paced so the start limit cannot make a slow
   first boot fatal).

   ⚠ **That wait loop did not cover the case it was written for, and the code
   changed 2026-09-17.** `dependsOn` renders `Requires=` as well as `After=`,
   and Requires *propagates stops* — so a flapping MariaDB cycled Grimmory at
   systemd's own ~2s pace, ignoring `RestartSec` entirely and burning its start
   limit in 13 seconds. Grimmory's journal showed only `status=143` (SIGTERM)
   and `Dependency failed`, which reads like Grimmory's problem and is not.
   MariaDB is now ordered with `after` alone, so its restarts no longer touch
   Grimmory and the 15-second loop does the waiting it was meant to.

   ⚠ **If MariaDB itself will not start, read its journal before touching
   anything.** Seen once, after a container stop during a switch left its
   transaction-coordinator log corrupt:

   ```
   [ERROR] Bad magic header in tc log
   [ERROR] Crash recovery failed. … delete tc log and …
   [ERROR] Can't init tc log
   ```

   InnoDB recovered cleanly on its own (`End of log at LSN=…`, rollback
   segments active), so only `tc.log` was damaged and deleting it is MariaDB's
   documented remedy — it is recreated on start, and with no prepared
   transactions there is nothing to lose. Stop both units, `rm` it,
   `systemctl reset-failed` both, start MariaDB, wait for `ready for
   connections`, then start Grimmory. ⚠ Do **not** wipe the datadir for this:
   `mariadb_upgrade_info` and `mysql/` predating the failure prove the
   initialisation and the secrets were fine.

   ✅ **Recovered 2026-09-17** exactly that way — `tc.log` deleted, MariaDB up,
   Grimmory serving. **Recurred 2026-10-22** on the flake-update switch (#216),
   recovered the same way 2026-10-23.

   **Cause, found on the recurrence (#221):** nothing killed it. The shutdown
   was clean and took under a second, but logged `Permission denied` on
   `ib_buffer_pool.incomplete` and `Error on delete of './tc.log'`. tmpfiles
   declared the datadir `root:root 0700`, and a `d` entry re-applies its owner
   to an existing directory on every switch — so each switch locked the running
   MariaDB (uid 999) out of its datadir, and the entrypoint's chown on the next
   start hid it unless a stop came first. #221 declares it `999:999` instead; a
   longer stop timeout would not have helped. If it recurs anyway, check
   `stat -c '%u:%g %a' /tank/appdata/grimmory-mariadb` (expect `999:999 700`)
   before anything else.

   ⟨The datadir listing as owned by `btrbk` is that same uid: the container's
   `mysql` (999) landing on whichever host user holds 999 — these containers
   share the host's uid namespace. Expected, and since #221 also what tmpfiles
   declares.⟩
7. [x] ⚠ **Verify BookBridge can actually reach Audiobookshelf** — it may not,
   and it is the whole point of running it. `READING-STACK.md` §4.6 has the two
   levers. Grimmory it reaches as `http://grimmory:6060` on the `proxy` network;
   Audiobookshelf is native on loopback, and a container cannot dial that.

   ✅ **It can — verified 2026-09-17, and neither lever was needed.** `/ping`
   answers `200` from inside the container. §4.6 now records why: this host's
   `resolv.conf` is Tailscale's rather than a loopback nameserver, so Docker's
   resolver had a legitimate upstream to forward to.
8. [x] **Own `/tank/podcasts` — AFTER the switch, not before.** `zfs create`
   leaves it `root:root 0755` and Audiobookshelf cannot write there. ⚠ But the
   `audiobookshelf` user does not exist until the switch that declares the
   service has run, so `chown audiobookshelf:media` before it fails with
   `invalid user`. Switch first, then:
   ```bash
   sudo chown -R audiobookshelf:media /tank/podcasts
   sudo chmod 2775 /tank/podcasts
   ```
   ✅ **Owned 2026-09-17:** `audiobookshelf:media`, `drwxrwsr-x`. Creating the
   libraries in the UI is still to do — the module has no option for them.
9. [x] ⚠ **Pin the Docker bridge subnet.** `reading-acquisition.nix` hardcodes
   `172.17.0.0/16` — Docker's default — and two things depend on it being true
   (tinyproxy's allow-list and the namespace's return route). Read the live value
   (`ip -4 addr show docker0`), then pin it with
   `virtualisation.docker.daemon.settings.bip` so the literal is true by
   construction rather than by luck.

   ✅ **Read live 2026-09-17: `172.17.0.1/16`** — the hardcoded literal was
   already true, so the pin in `configuration.nix` changes nothing at runtime.
   ⚠ It does rewrite `daemon.json`, so the switch that lands it **restarts
   dockerd and bounces every container on the host**, the media stack included.
   Land it when a blip is acceptable, not mid-import.
10. [x] ⚠ **The acceptance test for the whole egress design** (§5a/§5c/§5d):
    ```bash
    docker exec shelfmark curl -s https://ifconfig.me   # must be the Proton exit
    ip netns exec wg curl -s https://ifconfig.me        # the same address
    curl -s https://ifconfig.me                         # the house IP
    ```
    If the first shows the house IP, the proxy is not carrying it. The failure
    mode is fail-closed (with `HTTP_PROXY` set and the proxy unreachable
    `requests` raises rather than going direct), so a *broken* proxy shows as
    errors, not as a silent leak.

    ✅ **Passed 2026-09-17.** Namespace and container share one Proton exit —
    `212.104.215.98` (v4) and `2a02:6ea0:510c:6110::22` (v6) — against a house
    IP of `24.16.37.249`.

    ⚠ **Comparing the two needs care, and `-4` will not do it.** The container
    answered over IPv6 while the namespace curl picked IPv4, so the first
    comparison was across address families and proved nothing on its own. With
    `HTTPS_PROXY` set, `curl -4` constrains the hop *to tinyproxy*, not
    tinyproxy's onward connection — the proxy still resolves and chooses for
    itself. Force the family at the far end instead: an A-only endpoint
    (`https://api.ipify.org`) out of the container, and `curl -6` inside the
    namespace.
11. [x] **Add Chaptarr's download clients by hand**, at
    `http://192.168.8.190:8080` (SABnzbd) and `http://192.168.15.1:8282`
    (qBittorrent). ⚠ **Not `localhost`** — inside the container that is the
    container. These two addresses are the likeliest thing to get wrong.

    ✅ **Added 2026-09-17.** Which also means Chaptarr's own login exists, so
    that much of item 12 is done too.
12. [x] **First-run accounts**, none of which can come from Nix: Chaptarr's login
    (its `AuthOptions` has no username/password env path at all), Shelfmark's
    builtin-auth admin, and Grimmory's, Audiobookshelf's and BookBridge's first
    users. ⚠ Do **not** set `Chaptarr__Auth__Method` to force Forms first — env
    wins on every start and would lock you out of creating the account.

    ✅ **Created 2026-09-21**, alongside Audiobookshelf's two libraries —
    audiobooks (Book type) on the tree Grimmory also indexes, and podcasts
    (Podcast type) on its own dataset. ⚠ BookBridge's own login is the one that
    matters most despite being the smallest service: it holds credentials for
    both libraries (§4.5), so a weak password there compromises everything else
    in this stack.
13. [x] **Verify Suwayomi's extension repo loaded.** The repo itself is now
    declared in Nix (Keiyoushi), so there is nothing to add by hand — ⚠ and it
    had to be declared: the module re-renders `server.conf` from the Nix
    settings on **every start**, so a repo added in the WebUI is reverted at the
    next restart, silently. The same is true of any other server setting changed
    there. After the switch, Browse should list sources.

    ⚠ **Second finding, once 2.3.2243 was running: the Extension stores page
    was empty even though the URL was declared.** 2.3 renamed the setting to
    `extensionStores`, and the server **rewrites `server.conf` itself** into its
    reference format at runtime — dropping the deprecated `extensionRepos`
    rather than migrating its value, so the URL simply vanished. Renamed in the
    config, with an assertion so it cannot silently regress.

    ⟨`webUIChannel = "BUNDLED"` was set at the same time but was **not** the
    cause — UI and server were both 2.3. It closes a separate hole: the default
    downloads the interface into the data dir and re-checks every 23 hours, so
    the UI drifts from the pinned jar on its own.⟩

    ✅ **Loaded 2026-09-17 — and found two stubs, which is the real finding.**
    Browse showed `Outdated App` and `Update to Mihon 0.20.1+` and nothing else.
    Not a filter: that is all `index.min.json` contains now. It sent item 17
    from a preference to a blocker, and the package is pinned ahead of the
    channel as a result.

    ✅ **Closed 2026-09-18: Browse lists real sources.** It took all three
    changes together — the 2.3.2243 pin, the `extensionStores` rename, and the
    URL itself. Any one of them missing gives an empty list and no error, which
    is why this took three passes to corner.

14. [x] ⚠ **Test the Prowlarr → Chaptarr sync early** — §5b calls it the single
    biggest risk here, with two open upstream bugs on the path. When registering
    the application, **widen the synced categories to include `3000` and `3030`**
    or audiobook search issues zero queries and reports "no results",
    indistinguishable from an empty shelf. Hand-entered Newznab/Torznab indexers
    in Chaptarr are the fallback if the sync will not come up.

    ✅ **It works — torrent and usenet both, 2026-09-21.** The single biggest
    risk in the spec, retired: neither Chaptarr bug on the sync path (#84, #131)
    blocks it in practice, and the fallback was not needed.

    ⚠ **Worth knowing for the next app, because it cost a debugging cycle:**
    usenet indexers appeared not to sync while torrents did, which looked like a
    protocol-specific defect. It was not. Chaptarr was simply not finished being
    set up — its own quickstart checklist and, in particular, **root folders**
    were still missing, and it cannot act on a synced indexer with nowhere to
    put the result. Finish the app's own setup before diagnosing its integrations.
15. [x] **Confirm the dashboard icons render**, as §15 item 7 did for the
    last batch. All six come from selfh.st and every name was confirmed `200`
    on the CDN first, so a miss here means the `sh-` resolution rather than a
    wrong name — ⚠ note BookBridge's and Chaptarr's `.svg` do **not** exist, so
    those two must keep their explicit `.png`.

    ✅ **All six render, 2026-09-18.**
16. [ ] **`CopyUsingHardlinks` is not declarable** — it lives in Chaptarr's
    SQLite `Config` table, and env only reaches `config.xml`-level settings.
    Leave it at its default (`true`, harmless across datasets: one `link()` that
    fails `EXDEV` per import) or change it in the UI.
17. [x] **Suwayomi 2.3.2243 — decided by item 13, and taken.** The question was
    whether the update the UI advertises was cosmetic. It is not: on 2.1.1867
    Keiyoushi yields **zero** usable extensions, so manga acquisition does not
    work at all. The bump is the fix, not an upgrade, and it is now in
    `reading-acquisition.nix` as an `overrideAttrs` on the channel's package.

    ⚠ **What this costs, since it is real debt:** the package is pinned ahead of
    nixpkgs, so a later channel bump stops applying until the override is
    removed, and it skips the `nixosTests` nixpkgs runs against the version it
    ships. Revisit when nixpkgs catches up — `nix eval` the channel's
    `suwayomi-server.version` and drop the override once it is ≥ 2.3.2243.

    ⚠ 2.3 also renamed `extensionRepos` → `extensionStores`. An unknown key is
    ignored rather than rejected, so an assertion in `reading-acquisition.nix`
    ties the key to the package version — otherwise dropping this override once
    nixpkgs catches up would silently return manga to zero extensions.

    Pre-flight done before pushing: every `server.conf` key this host sets
    (`extensionRepos`, `downloadAsCbz`, `downloadsPath`, `basicAuthEnabled`,
    `initialOpenInBrowserEnabled`) exists identically in both jars, so the
    settings carry over; the overridden package builds and its wrapper resolves
    to the 2.3.2243 jar.

---

## 19. Memos — owner steps before first switch

`hosts/galactica/memos.nix` declares it as a container, same shape as §15's
four: Traefik router pair, tsdproxy tailnet node. New appdata (no Unraid
backup to restore — this is a fresh install, not a migration). No secret
needed: upstream has no signing-key env var.

Unlike §16's PartDB/HomeBox/Spoolman batch, `tank/appdata/memos` is promoted
straight to its own ZFS dataset rather than staying a directory in the
shared `tank/appdata` — same exception as ferdium/karakeep
(`SHARES.md`, `BACKUP-BORG.md`), on the grounds that notes are a real loss.
Must happen **before** the first switch, since `zfs create` on a path that
already exists as a plain directory needs the directory empty/absent first.

1. [ ] **Create and tag the dataset** — `zfs create tank/appdata/memos`,
   then `zfs set homelab:tier=precious tank/appdata/memos` and
   `zfs set org.torsion.borgmatic:backup=auto tank/appdata/memos`
   (`BACKUP-BORG.md`'s Memos section has the exact commands).
2. [ ] **First switch.** Confirm the container starts, `memos.internal` and
   `memos.zjones.dev` both return the setup wizard, and the LE cert issues
   cleanly.
3. [ ] **Create the first (admin) account** through the setup wizard —
   Memos' own first-run flow, not a Nix-declared credential.
4. [ ] **Key expiry disabled on the new `memos` tsdproxy node** — same trap
   as every prior batch.
5. [ ] **Dashboard icon.** `Apps` group now references `memos.png` —
   confirm it renders (dashboard-icons carries it as of this writing).
6. [ ] **Confirm the dataset is picked up by borgmatic** — after the next
   nightly run, check the BorgBase archive contents (or `borgmatic list`)
   for `tank/appdata/memos`; the property-driven autoscan (`BACKUP-BORG.md`)
   needs no config change, but worth verifying once rather than assuming.

---

## 20. Part-DB — promote to offsite backup (Precious tier)

`SHARES.md` §5 had Part-DB sitting on the default `appdata` tier deliberately
(parity only, no offsite) — the owner's call at the time, per §16. Revisited:
same reasoning as ferdium/karakeep/memos applies (a real, non-reacquirable
loss), so `tank/appdata/partdb` gets the same promotion.

Unlike memos, this is **not** a fresh install — real, live data already sits
in `/tank/appdata/partdb` as a plain directory inside the shared `tank/appdata`
dataset, and the container is actively serving from it. `zfs create` refuses a
path that already exists, so the directory has to move out of the way and back
in, not just get created fresh. Do this **after** the tmpfiles-ownership fix
(#150) has been switched and the container confirmed healthy again — cp -a
below relies on the on-disk ownership already being correct (`33:33`), and
migrating a currently-500ing service first just compounds the state to sort out.

1. [x] **Stop the container** — `systemctl stop docker-partdb`.
2. [x] **Move the existing directory aside** —
   `mv /tank/appdata/partdb /tank/appdata/partdb.pre-dataset`.
3. [x] **Create and tag the dataset** (mounts empty at the same path the
   container already expects — `dataDir` in `partdb.nix` does not change):
   ```
   zfs create tank/appdata/partdb
   zfs set homelab:tier=precious tank/appdata/partdb
   zfs set org.torsion.borgmatic:backup=auto tank/appdata/partdb
   ```
4. [x] **Copy the data back in, preserving ownership** —
   `cp -a /tank/appdata/partdb.pre-dataset/. /tank/appdata/partdb/`.
5. [x] **Verify before deleting anything** — `diff -rq /tank/appdata/partdb.pre-dataset /tank/appdata/partdb`
   should report no differences.
6. [x] **Restart and confirm — done 2026-09-26.** `partdb.maker.zjones.dev`,
   `partdb.maker.internal`, and the direct container port all confirmed 302;
   dashboard dot confirmed green after a refresh.

   ⚠ **One real, unrelated wrinkle hit along the way — since generalized to a
   known tsdproxy bug, not specific to Part-DB.** The tsdproxy-managed
   `partdb` tailnet node came up in Tailscale's `NoState` (its stored session
   was gone) and got stuck retrying rather than auto-using its authkey
   (`TSNET_FORCE_LOGIN=1` would force it, per tsnet's own log message). At
   the time this looked fully explained by a stale, offline device from the
   decommissioned Unraid host squatting on the `partdb` name/IP — deleting
   it and restarting `tsdproxy` did fix `partdb`. But the *same afternoon*,
   `home` (long-lived, no duplicate device, nothing Unraid-related) hit the
   identical `NoState` after an unrelated `docker restart tsdproxy`, and
   needed a second `docker restart tsdproxy` to recover — no admin-console
   cleanup involved that time. That rules out "stale duplicate" as the root
   cause; it's `modules/nixos/tsdproxy.nix`'s header comment now documents
   this as an open upstream bug
   (https://github.com/almeidapaulopt/tsdproxy/issues/496). **Recovery, in
   order:** `docker restart tsdproxy` (may need a second try) → check the
   admin console for a stale duplicate device on that name and delete it if
   present → `docker restart tsdproxy` again.
7. [ ] **Remove the pre-dataset copy** — `rm -rf /tank/appdata/partdb.pre-dataset`,
   once fully comfortable it's no longer needed as a fallback.
8. [ ] **Confirm the dataset is picked up by borgmatic** — same check as
   memos' item 6, after the next nightly run.
9. [x] **`SHARES.md` and `BACKUP-BORG.md` updated — done 2026-09-26**, same
   shape as the ferdium/karakeep and memos entries.

## 21. Replace `h-X4WE` — a failing `tank` member (opened 2026-10-02)

Scrutiny flagged `h-X4WE` (serial `*X4WE`, mapper `array-X4WE`, Unraid's old
Parity 1) **Failed** on 2026-10-01. Read with `smartctl` on 2026-10-02: **197
Current_Pending_Sector 184**, **198 Offline_Uncorrectable 46** (Scrutiny showed
23 the day before), 5 Reallocated 7, 10 Spin_Retry 0, 199 UDMA_CRC 0, helium
100, overall health PASSED, 34,745 power-on hours. The SMART error log holds a
single UNC from hour 24,414, unrelated. No self-test had run since hour 29,132;
the fix for that is a smartd self-test schedule
(`homelab.smart.selfTests`).

The pool has not noticed. `tank` is ONLINE with zero READ/WRITE/CKSUM on every
member, `zpool events` has no I/O or checksum events, the kernel log has no ATA
errors for the week, and the monthly scrub that finished 2026-10-01 16:56
repaired 0 B with 0 errors. The bad sectors sit where ZFS has not read, which
is why the drive's offline scan found them rather than the scrub. The other
three spinners read 0 on 5/197/198/199. So `tank` is fully redundant, and this
is a replace-within-weeks disk, not an emergency.

**Escalate** if 197 or 198 keep climbing fast, `zpool status` shows any READ or
CKSUM on `array-X4WE`, or another spinner's 5/197/198 leaves zero. Escalating
means copying the `reacquirable` media onto sidepool's disks *before* anything
else, per §9's degraded-disk contingency (a `zfs send` target, never a pool
member).

1. [x] **Order the replacement.** ≥ 12 TB, CMR, ideally not this batch; no drawer
   spare qualifies (§9). ✅ `h-YWAH`, an HPE-branded HC520 (`HARDWARE-MAP.md`),
   in the case 2026-10-06; used (hours reset, ≈ 255 TB written), same capacity as X4WE.
2. [x] **Watch X4WE in Scrutiny every few days** until the new disk is in.
   ✅ Held at 5 = 14, 197 = 184, 198 = 70 through the resilver, with 0 READ
   errors in `zpool status`.
3. [x] **Burn the new disk in before it touches `tank`.** On the bare disk,
   destructive: `sudo badblocks -wsv -b 4096 -t 0 /dev/disk/by-id/<new>`
   (one write + read pass, about 1.5 days at 12 TB), then
   `sudo smartctl -t long`. 5/197/198 must all still read 0.
   ✅ YWAH 2026-10-08/09: badblocks 0 bad blocks (1d20h), long test completed
   without error at hour 65; 5/196 and every devstat error counter 0.
4. [x] **Find X4WE's bay in cage A by serial.** Cage A's port-to-bay mapping is
   still open (`HARDWARE-MAP.md` §7). Fill that table while doing this.
   ✅ 2026-10-11: bay `A4` (onboard `ata4`); cage A table filled in `HARDWARE-MAP.md` §3.
5. [x] **Swap bays, powered off: YWAH into X4WE's cage-A bay, X4WE onto YWAH's
   loose LSI lead.** Both stay connected, so `tank` keeps full redundancy; ZFS
   finds members by mapper name, not port. At the initrd unlock prompt, before
   the passphrase, `ls /dev/disk/by-id/` must show both `…_*YWAH` and
   `…_*X4WE`. YWAH missing = cage A's backplane feeds 3.3 V to the
   power-disable pin: power off, Kapton pins 1–3, retry. Nothing is degraded.
   ✅ 2026-10-11. YWAH came up in `A4` (the backplane carries no 3.3 V). X4WE was
   the one missing at initrd: on the loose lead it needed the power-disable
   adapter cable too, so ALE601s honour the pin.
6. [x] **LUKS it like the other members** (§9: whole-disk LUKS,
   `luks/arrayKeyFile` in slot 0, the fleet recovery passphrase in slot 1).
   Copy cipher and sector size from an existing member's `cryptsetup luksDump`
   rather than trusting defaults. Open it as `array-<last 4 of serial>`.
   ✅ 2026-10-11: `array-YWAH`, parameters copied from T97E, UUID preset with
   `luksFormat --uuid`; `luksDump` showed slots 0 and 1.
7. [x] **`[galactica]` PR: add the new member** — its crypttab line (new LUKS
   UUID) and its `zfs-import-tank` ordering entry in `configuration.nix`.
   Switch *before* step 8, so a reboot mid-resilver reopens both disks.
   ✅ #170, switched 2026-10-11.
8. [x] **`sudo zpool replace tank array-X4WE array-<last4>`**, then watch
   `zpool status` until the resilver completes. X4WE detaches by itself at the
   end. ✅ Started 2026-10-10 21:41; resilvered 4.32T in 18:53:42 with 0 errors,
   finished 2026-10-11 16:34. `array-YWAH` is a plain raidz1 member.
9. [x] **Follow-up PR: remove `array-X4WE`'s crypttab line and ordering
   entry.** Switch, then cold-boot once to prove `tank` imports with the new
   member. ✅ #179, switched 2026-10-11; the cold boot imported `tank` ONLINE
   with all seven members and no errors.
10. [ ] **Pull X4WE off the loose LSI lead** (the new disk is already in its
    bay, step 5). Update `HARDWARE-MAP.md` §1 with the new row and ID, and
    print its caddy label (`docs/DISK-LABELLING.md`).
    Pulled and `HARDWARE-MAP.md` updated 2026-10-11; **the `h-YWAH` caddy label
    is still to print.**
11. [ ] **RMA X4WE to the seller.** Warranty claim approved 2026-10-09; RMA
    number, address and terms are in `fleet-inventory`. Only after step 8's
    resilver: `cryptsetup luksErase` (destroys the keyslots, which is enough
    since everything on it is ciphertext), photograph the drive and its pins,
    pack it padded in an anti-static bag, keep the tracking number. It does not
    go in the drawer; whatever comes back is a new disk with its own ID.
    `luksErase` done 2026-10-11, before the cold boot; photos, packing and
    shipping remain.

## #197 nixflix from the private fork — token, indexer secrets, first switch

Background: `DECISIONS.md` §10. `prowlarr-indexers` deletes every indexer not
declared, so the list now lives in `zjones-xyz/nixflix-exp`'s
`galactica/indexers.nix`, and fetching that private input needs a token.
Order matters: CI on #198 stays red until step 2. galactica cannot even build
until step 3, because sops-nix checks the keys at build time. CI only
evaluates, so it goes green without them.

1. [x] **Create a fine-grained PAT.** Resource owner `zjones-xyz`, only
   `nixflix-exp`, Repository permissions → Contents: read-only. Take the
   longest expiry allowed and set a renewal reminder: when it lapses, every
   eval fails to fetch the input with a 404 that looks like a bad pin.
2. [x] **Add it to nixos-config as the Actions secret `NIXFLIX_EXP_TOKEN`**
   (Settings → Secrets and variables → Actions), then re-run #198's CI.
3. [x] **`sops secrets/galactica.yaml`:** add `nixflix/indexer1Key`,
   `indexer2Key` and `indexer3Key` (which indexer each one is: the fork's
   `galactica/indexers.nix`, deliberately not here), and
   `nixflix/githubAccessToken` = the PAT from step 1.
4. [x] **Merge the fork PR (zjones-xyz/nixflix-exp#3) once its CI is green,**
   and repin `flake.nix` to the merge commit if it differs from the pin.
5. [x] **Before the switch: record each *arr's Settings → Connect and
   Settings → Metadata.** The nixflix merge brings two more reconcilers.
   `lidarr-notifications` (on because Navidrome is) deletes every Lidarr
   Connect entry except its own Subsonic one. The `*-metadata` units set
   every metadata consumer nixflix doesn't declare to off, on every run. If
   either screen has anything in use, declare it first (`nixflix.notif`,
   `nixflix.<arr>.config.metadata`), or it is gone after the switch.
   ✅ Checked before the first switch: none of Sonarr, Sonarr-anime, Radarr
   or Lidarr had Connect or Metadata entries, so nothing to declare. (The
   Bazarrs do, but they are `bazarr.nix`'s, not nixflix's, and untouched.)
6. [x] **First switch, with the token passed by hand.** The `nix.conf`
   include only exists after this switch renders it. Pass the token in the
   environment of a root shell, not as `--option`: argv is readable by every
   local user via `ps`, the environment only by its owner. ⚠ Type the lines
   one at a time: pasted as a block, `sudo -i` swallows everything after it.
   ```sh
   sudo -i
   read -rs T
   NIX_CONFIG="access-tokens = github.com=$T" nixos-rebuild switch --flake /home/z/nixos-config#galactica; unset T
   exit
   ```
   Every later switch is a plain `nrs`.

   ✅ **Switched 2026-10-18**, with a short-lived read-only PAT standing in for
   the sops one, which could not be decrypted elsewhere that night. Three
   indexers were created; the fourth failed because Prowlarr refuses to save an
   indexer it cannot reach, and the site timed out. Nothing was wrong with the
   config: `systemctl restart prowlarr-indexers` a few minutes later created it.
7. [ ] **Verify.** `journalctl -u prowlarr-indexers -b` shows each indexer
   processed and no failure. Prowlarr lists all four in the declared priority
   order, and Test All passes. Each *arr's Settings → Indexers shows them
   again; if not, use Prowlarr's Settings → Apps → Sync App Indexers.

   ✅ **Unit clean on the retry, 2026-10-18.** The UI half is still open.
8. [ ] **Anything you had tuned per indexer is back at schema defaults**
   (seed ratio, limits, categories, tags, including `flaresolverr`). Declare
   those as extra attributes in `indexers.nix`, not in the UI. The unit
   re-applies the declared config each time it runs, so a UI edit lasts until
   the next boot, or the next switch that changes the unit.
9. [ ] **Chaptarr's Prowlarr app is declared now** (`reading-acquisition.nix`).
   It was hand-added in the UI (§18 step 14), so `prowlarr-applications` would
   have deleted it at the next boot, as `prowlarr-indexers` did the indexers.
   After the switch that lands it: `journalctl -u prowlarr-applications -b`
   shows Chaptarr processed and no failure, and Settings → Apps lists five
   apps, Chaptarr once. If the hand-made entry had another name, the unit
   deletes it and creates `Chaptarr`; that is expected. Then check Chaptarr
   still shows its indexers, and that audiobook search returns results (the
   3000/3030 categories).

## #200 qBittorrent's WebUI API key from sops — owner steps after the switch

qBittorrent's conf is reinstalled from the store on every start, so the key
generated in the WebUI was wiped by the #198 switch, and homepage's widget
went to `403`. `nixflix.nix` now writes `nixflix/qbittorrentApiKey` into the
conf after each install. The full reasoning is in that PR.

1. [ ] **Switch, then test the key**, keeping the secret out of argv:
   ```sh
   { printf 'Authorization: Bearer '; sudo cat /run/secrets/nixflix/qbittorrentApiKey; } | curl -sS -m5 -H @- -o /dev/null -w '%{http_code}\n' http://192.168.15.1:8282/api/v2/app/version
   ```
   `200` and a working homepage widget mean done. A `403` means the stored
   value is not `qbt_` + 28 characters, which qBittorrent silently ignores:
   rotate the key in the WebUI, put the new value in sops, and switch again.
2. [ ] **Chaptarr's qBittorrent client** (entered by hand, §18 step 11) also
   failed after that switch. If it still fails once step 1 passes, it is not
   using the key: set it to username `admin` and the
   `nixflix/qbittorrentPassword` value, which survives restarts.
3. [ ] ⚠ **Never rotate the key in the WebUI without updating sops.** The
   next restart puts the sops value back.

## #206 Radarr min score, *arr ntfy, seed limits, fork bump — owner steps

qBittorrent now has default share limits (ratio 3.0 or 14 days, whichever is
first). They apply to every torrent without limits of its own, **including
torrents already in the client**. One torrent indexer gets per-torrent "never"
limits from Prowlarr, but only on grabs after this change: its existing torrents
have no limits of their own, so the defaults would stop them too, and the *arrs
would then remove them. Step 2 exempts them first.

1. [ ] **Before merging: merge zjones-xyz/nixflix-exp#5** with a merge commit
   or fast-forward, never a squash, so the pinned commit stays on the fork's
   `main`.
2. [ ] **Before the switch: exempt the seed-forever indexer's existing
   torrents.** On galactica, with `HOST` set to part of that tracker's
   announce hostname (which tracker it is: the fork's `galactica/indexers.nix`):
   ```sh
   HOST=…   # part of the tracker's announce hostname
   Q=http://192.168.15.1:8282; C=$(mktemp)
   sudo cat /run/secrets/nixflix/qbittorrentPassword | curl -sS -c "$C" --data-urlencode username=admin --data-urlencode password@- $Q/api/v2/auth/login; echo
   H=$(curl -sS -b "$C" $Q/api/v2/torrents/info | jq -r --arg h "$HOST" '[.[] | select(.tracker | contains($h)) | .hash] | join("|")')
   echo "$H" | tr '|' '\n' | grep -c .   # how many matched
   curl -sS -b "$C" --data "hashes=$H&ratioLimit=-1&seedingTimeLimit=-1&inactiveSeedingTimeLimit=-1&shareLimitAction=Default" $Q/api/v2/torrents/setShareLimits; echo
   rm -f "$C"
   ```
   ⚠ `tracker` is empty for a torrent that has not reached its tracker yet;
   check the count against the client's tracker filter.
3. [ ] **Expect a cleanup on the first switch.** Every other torrent already
   past ratio 3.0 or 14 days stops at once, and the *arrs remove it and its
   download copy. Library copies are hardlinks and stay.
4. [ ] **After the switch, ntfy.** Each `*-notifications` unit should show the
   ntfy entry created:
   ```sh
   journalctl -b --since -15min -u sonarr-notifications -u sonarr-anime-notifications -u radarr-notifications -u lidarr-notifications | grep -i -E 'ntfy|error'
   ```
   ⚠ The *arrs send a test message before saving. If the server refuses
   anonymous publishing to `nixflix`, these units fail: give the topic a
   token, put it in sops and set `notif.ntfy.accessToken`.
5. [ ] **Seed limits.** In Prowlarr → Indexers, the torrent indexer shows the
   new seed ratio and seed time; each *arr's copy matches after the next app
   sync. In qBittorrent, Options → BitTorrent → Seeding Limits shows 3.0 and
   20160 minutes.
6. [ ] **Recyclarr.** After its next sync, Radarr's SQP-1 profile has a minimum
   custom-format score of 180. Too much junk getting through → set it to 1000
   in `nixflix.nix`.

## #262 Karakeep on Gemini — owner steps

`karakeep.nix` reads `karakeep/geminiApiKey`. A missing key fails
**activation**, so step 2 had to happen before the switch.

Switched from the PR branch on 2026-11-12. That switch also failed five
containers on missing Docker networks, which the weekly `docker system prune`
had deleted; recovered by restarting the network oneshots. Not caused by this
PR; the lasting fix is pending in #263.

1. [x] **Get a Gemini API key** at <https://aistudio.google.com/apikey>
   **and attach billing to its project.** On the free tier Google may use the
   requests (bookmark text and images) to improve its products. Billing on
   2026-11-12; the bookmarks saved before that went out under free-tier terms.
   No spending cap is configured: set a budget alert in the project.
2. [x] **Add it to sops** on galactica or serenity, the only hosts that can
   decrypt `secrets/galactica.yaml`, under the existing `karakeep:` key:
   ```sh
   SOPS_AGE_KEY=$(sudo ssh-to-age -private-key -i /etc/ssh/ssh_host_ed25519_key) \
     sops secrets/galactica.yaml
   ```
   ```yaml
   karakeep:
       geminiApiKey: <the key>
   ```
   Went to `main` as edd567e and was merged into the PR branch.
3. [x] **Switch, then check tagging.** Add a bookmark; within a minute it
   should carry AI tags. Verified 2026-11-12. If not:
   ```sh
   journalctl -u docker-karakeep-web --since -10min | grep -i -E 'inference|embedding|error'
   ```
   ⚠ A 404 naming the model means the model ID was retired: pick a current
   Flash-Lite ID from <https://ai.google.dev/gemini-api/docs/models>.
4. [ ] **Check embeddings separately.** Tags prove nothing about them:
   tagging and embedding are separate jobs, so one can work while the other
   fails. Look for successful embedding jobs and no errors, then try a
   semantic search:
   ```sh
   journalctl -u docker-karakeep-web --since -1h | grep -i embedding
   ```
   Embeddings verified 2026-11-12: two new bookmarks generated and indexed
   3072-dimension vectors, no errors. Still to do: a semantic search query.
   ⚠ Karakeep drops semantic hits scoring under 0.75 in Meilisearch, so an
   empty result can mean low scores rather than a broken index.
   ⚠ Karakeep sends up to 8000 characters (`EMBEDDING_CONTEXT_LENGTH`),
   close to gemini-embedding-001's input limit. If long pages fail, lower it.
5. [ ] **Backfill old bookmarks.** Admin → Background jobs: regenerate AI
   tags and re-run embeddings for all bookmarks. Roughly $0.001–0.004 per
   bookmark at 2026-11 prices. ⚠ If the Unraid-era instance had AI tagging,
   regenerating replaces those AI-attached tags with Gemini's; tags you added
   by hand stay.

Later, if needed:
- **Rotating the key:** update `karakeep/geminiApiKey` in sops and switch,
  then `sudo systemctl restart docker-karakeep-web`. The switch rewrites the
  env file but does not restart the container.
- **Long pages come back with no tags:** `gemini-3.5-flash-lite` reasons
  before answering, and the reasoning counts against Karakeep's 2048-token
  output cap. Set `OPENAI_REASONING_EFFORT = "low"` in `karakeep.nix`; it
  also lowers cost.

## #272 ARM (Automatic Ripping Machine) — owner steps before first switch

`hosts/galactica/arm.nix` runs ARM as a privileged container at
`autoripper.{internal,zjones.dev}`. Upstream supports only that shape: the
container runs its own udev to notice a disc and mounts it itself. Both names
are LAN-only: split-horizon rewrites, no Pangolin route, no tailnet node.
State lives in a plain directory, `tank/appdata/arm`. Rips go to a new
dataset, `tank/arm`. It takes the Unraid `arm` share's place, but not its
tier: it is Regenerable (`SHARES.md` §5, owner's call 2026-11-28). Rips pass
through on their way to the library and can be redone from the disc.

The dataset has to exist **before** the first switch. Otherwise tmpfiles
creates `/tank/arm` as a plain directory on tank's root dataset.

1. [x] **Confirm the drive is visible.** `lsscsi` isn't installed; util-linux
   covers it. `lsblk -S -o NAME,TYPE,TRAN,MODEL` should list the BD-ROM as
   `sr0`, type `rom`, transport `sata`.
   `ls -d /sys/class/scsi_generic/*/device/block/sr*` names its `sg` node.
   ARM uses whatever the container sees at start, so no device path is
   configured.
   ✅ Checked 2026-11-28, after the switch: `sr0` answers on `sg2`.
2. [x] **Create and tag the dataset:**
   ```sh
   sudo zfs create tank/arm
   sudo zfs set homelab:tier=regenerable tank/arm
   ```
   No `org.torsion.borgmatic:backup` tag: nothing here goes offsite.
3. [ ] **Old Unraid rips, if any were kept:** copy them into
   `/tank/arm/media/completed/` (music into `/tank/arm/music/`) and chown to
   `z:users`. Skip this if the share was never carried over.
4. [x] **First switch.** Confirm `docker-arm` starts (`journalctl -u
   docker-arm`; a UID/GID complaint there means a volume isn't owned by `z`),
   that `autoripper.internal` and `autoripper.zjones.dev` serve the login page,
   and that the LE cert issues.
   ✅ 2026-11-28: container up, drive detected, login page served with a valid cert.
5. [x] **Change the admin password.** Upstream ships `admin` / `password`.
   Change it in ARM's UI on first login.
6. [x] **OMDb key into sops — before the next switch.** `arm.nix` writes
   `RIPMETHOD`, `SKIP_TRANSCODE`, `METADATA_PROVIDER` and `OMDB_API_KEY` into
   `/tank/appdata/arm/config/arm.yaml` on every container start, so editing
   those keys by hand doesn't stick. Every other key stays ARM's to edit in that
   file. The API key comes from sops, and a key missing from
   `secrets/galactica.yaml` fails activation:
   1. [x] Get a free key at <https://www.omdbapi.com/apikey.aspx>.
   2. [x] `sops secrets/galactica.yaml` and add it under `arm: omdbApiKey:`.
   3. [x] Switch, then check `grep -E '^(RIPMETHOD|SKIP_TRANSCODE|METADATA_PROVIDER):' /tank/appdata/arm/config/arm.yaml`.
   To change the key later, edit sops, switch, then
   `sudo systemctl restart docker-arm`; a secret change alone doesn't restart it.
   ✅ 2026-11-28: switched; the three keys read `mkv` / `true` / `omdb`.
   `APPRISE` (ntfy) is still a hand edit: it points at
   `/etc/arm/config/apprise.yaml`, whose `NTFY_*` keys take the topic and URL.
7. [ ] **MakeMKV key.** ARM fetches the free beta key itself. If you've bought
   one, put it in `MAKEMKV_PERMA_KEY`; that stops the beta-key refresh.
8. [x] **Test rip.** Insert a DVD, then a Blu-ray. Each should appear as a job
   in the UI within a minute and land in `/tank/arm/media/completed/`. If
   nothing happens, `docker exec arm ls -l /dev/sr0 /dev/sg*` shows whether
   the container sees the drive. ⚠ UHD discs need LibreDrive-capable firmware on the drive.
   ✅ 2026-11-28: owner's test rip works.
9. [ ] **Get rips into the library.** `completed/` is not a library path, so
   nothing picks rips up automatically. Move them by hand into
   `/tank/media_staging/jellyfin`, or use Radarr's manual import.
   Later, owner's intent: open file access to `tank/arm` from other machines
   (an NFS export or SMB share), so rips can be fetched without SSH. Not yet
   scoped.
10. [ ] **Dashboard.** Confirm the `ARM` entry in Media Management renders
    (`sh-automatic-ripping-machine.png`) and its status dot is green.

## #294 Replace `s-768C` with `s-0057`; galactica serves the UPS — one maintenance window

Two changes that share one power-off. `s-0057` (Patriot P210 512 GB) takes
`s-768C`'s place in `tank`'s special vdev, by the §21 procedure: open the new
disk beside the old one, `zpool replace`, then retire the old one. Only ~9 GiB
lives on the special vdev, so the resilver takes minutes. The rack UPS, an APC
Back-UPS Pro BR1500G (secondhand, new battery), moves onto galactica's USB and
galactica becomes the NUT server. This replaces §6, whose draft this PR adopts.
Only steps 4–8 need the machine off; everything else runs live.

**Before the window**

1. [x] **`nut/upsmonPassword` into `secrets/galactica.yaml`**, the same value as
   in `secrets/memory-alpha.yaml`. Pegasus's admin key opens both files, so it
   was copied there with `sops -d --extract … | jq -R . | sops set
   --value-stdin …`. Without this key the system will not build.
2. [x] **Pre-build on galactica** so a mistake shows up before the downtime:
   `git fetch && git switch galactica-special-swap-ups && sudo nixos-rebuild
   build --flake .#galactica`. Don't switch yet: the crypttab line's disk doesn't
   exist. ⚠ `sudo` even for a build: the private nixflix input's token file is
   root-only, so without it the fetch fails with a 404.
3. [x] **Data cable.** The BR1500G's data port is RJ45-shaped but needs APC's
   USB cable (`940-0127`); an Ethernet cable will not work.
4. [ ] **Decide what goes on the battery outlets.** galactica, plus memory-alpha
   and the switch between them if memory-alpha is to shut down cleanly too:
   its FSD signal arrives over the network, so the switch has to stay up.

**Downtime**

5. [ ] Power off (memory-alpha first if it is moving). Put `s-0057` on a free
   LSI lead (ports 2–7). **Leave `s-768C` connected.** Move the power cords to
   the battery outlets and connect the USB data cable.
6. [x] **BIOS: restore on AC power loss = Power On** (on Supermicro X9 boards,
   usually Advanced → Boot Feature). `ups-killpower` turns the UPS output off at
   the end of an FSD shutdown; this setting is what brings the host back when
   mains returns. Root is LUKS, so it then waits for `unlock-tower`.
7. [x] Boot and unlock. **Read the P210's serial.** It reports `P210…0057`,
   not the label's `*3296`, so the ID is `s-0057` (`docs/DISK-DRAWER.md`) and
   both PRs were renamed to match.
8. [x] **`nut-scanner -U`** must show `driver = "usbhid-ups"` (vendor `051D`).
   Anything else: change `driver` in `configuration.nix`.

**Live — no further downtime**

9. [x] **Partition, a byte-for-byte copy of `s-8162`'s layout** (420 GiB from
   sector 2048, LUKS type, the rest left free as overprovisioning). This
   overwrites the P210's partition table, so check `$d` first:
   ```sh
   d=$(ls /dev/disk/by-id/ata-Patriot_P210_512GB_*0057)
   printf 'label: gpt\nstart=2048, size=880803840, type=CA7D7CCB-63ED-4C53-861C-1742536059CC, name=galactica-special-0057\n' \
     | sudo sfdisk "$d"
   ```
10. [x] **LUKS it like the other members**, with the UUID this PR's crypttab
    line expects. Parameters are `s-8162`'s, read 2026-12-05:
    ```sh
    sudo cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512 \
      --sector-size 512 --pbkdf argon2id --uuid ca56976c-5883-453a-93f9-d6566551be5f \
      --key-file /run/secrets/luks/arrayKeyFile "$d-part1"
    sudo cryptsetup luksAddKey --key-file /run/secrets/luks/arrayKeyFile "$d-part1"  # slot 1: fleet recovery passphrase
    sudo cryptsetup luksDump "$d-part1"   # slots 0 and 1; compare with special-8162's
    sudo cryptsetup open --allow-discards --key-file /run/secrets/luks/arrayKeyFile "$d-part1" special-0057
    ```
11. [x] **Switch** (`sudo nixos-rebuild switch --flake .#galactica`). Before
    the replace, so a reboot during it reopens both disks.
12. [x] **`sudo zpool replace tank special-768C /dev/mapper/special-0057`**, then
    `zpool status tank` until the resilver finishes. `special-768C` detaches by
    itself at the end.
13. [x] **The UPS answers.** `upsc ups@localhost` reads `ups.status: OL` with a
    sane `battery.charge` and `battery.runtime`. On memory-alpha,
    `upsc ups@tower.internal` reads the same and `journalctl -u upsmon -b` shows
    it logged in. Optional: pull the UPS's mains plug for a minute and watch
    `OB` then `OL` on both. Don't run `upsmon -c fsd` unless you want everything
    to shut down.

**Retire `s-768C`**

14. [ ] **#295: drop `special-768C`** (crypttab line, import ordering,
    smartd override). Switch, then cold-boot once, pulling `s-768C` off its LSI
    lead while powered off. Before that, `sudo cryptsetup close special-768C` and
    `sudo cryptsetup luksErase` its partition. `tank` must import ONLINE with
    `special-0057`.

    Switched, closed and erased on 2026-12-24; the switch did not close the
    mapping itself. Until the disk comes out, the SSH login message shows
    smartd's attr-5 warning for it, since the override is gone; that clears
    itself 3 days after the pull.
    1. [ ] Cold boot with `s-768C` pulled; `tank` imports ONLINE.
15. [ ] **Docs** (straight to `main`): `HARDWARE-MAP.md` rows and port for
    `s-0057` in and `s-768C` out, its §5 caddy label list; `DISK-DRAWER.md`
    rows swapped, keeping `s-768C`'s attr-5 note; `fleet-inventory` locations.
    Print the `s-0057` caddy label.

**Optional, after the window — small files onto the special vdev** (`DECISIONS.md` §#294)

16. [ ] **Set the threshold pool-wide.** `tank/appdata` keeps its own `64K`:
    ```sh
    sudo zfs set special_small_blocks=32K tank
    zfs get -r -o name,value,source special_small_blocks tank   # appdata 64K local, the rest 32K inherited
    ```
    Only new writes follow it.
17. [ ] **Move existing small files**, one dataset at a time, on the ones you
    browse. Read the special vdev's `ALLOC` in `zpool list -v tank` before and
    after; expect a few GiB, not tens.
    ```sh
    sudo zfs rewrite -P -r -x /tank/sort/public
    sudo zfs rewrite -P -r -x /tank/photos/immich_archived
    ```
    `-P` keeps blocks' logical birth times (`physical_rewrite` is enabled on
    `tank`), so they don't show up as changed in snapshots or incremental sends.
    Skip the cold `backups/*` unless browsing them turns out to be slow.

## #280 NixOS 26.11 — owner steps around the switch

galactica switches last. It is the only live resolver (hopper and hamilton
aren't in service), so AdGuard 0.107 → 1.0 gets its first run here. nixflix
goes from 3.2 to 7.1 with it (zjones-xyz/nixflix-exp#6, whose description has
the full list of changes).

**Before switching**

1. [x] **Merge nixflix-exp#6** as a merge commit, with `[skip ci]` in its
   message. The pin is that PR's head, so nothing here moves.
2. [ ] **Lidarr's naming.** Settings → Media Management: compare the track
   formats and "Rename Tracks" with nixflix's defaults, which now replace them
   on every run. To keep yours, set `nixflix.lidarr.config.naming` first.
   Defaults, single and multi-disc:
   ```
   {Album Title} ({Release Year})/{Artist Name} - {Album Title} - {track:00} - {Track Title}
   {Album Title} ({Release Year})/{Medium Format} {medium:00}/{Artist Name} - {Album Title} - {track:00} - {Track Title}
   ```
3. [ ] **What the new units delete unless it is declared.** Check that none of
   these holds anything you want:
   - Prowlarr → Settings → Notifications.
   - Navidrome's libraries, apart from the first. Files are never touched.
   - Prowlarr → Settings → Download Clients → Mapped Categories, which are
     reset to nixflix's own list.
4. [ ] **FlareSolverr's start time.** `journalctl -u flaresolverr` around the
   last boot: well under 120s from Starting to Started. If not, see §12
   "FlareSolverr".
5. [ ] **Snapshot the *arr and Navidrome state.** The databases migrate on
   first start, one way (Navidrome 0.66 converts its timestamps).
   `zfs list /tank/appdata/nixflix` names the dataset; then
   `sudo zfs snapshot -r <dataset>@pre-26.11`.
6. [ ] **Audiobookshelf 2.36 → 3.0**, a major upgrade that drops the legacy
   per-user API token. BookBridge stores a token (`READING-STACK.md` §4.5): if
   it is the legacy one, make an API key first, under Settings → Users → API
   Keys; keys made on 2.36 keep working. Snapshot its state dataset too, as in
   step 5. Since 2.38, a user limited to chosen libraries with none chosen
   sees none.
7. [ ] **Have a second resolver ready** on the client you are switching from,
   in case AdGuard 1.0 doesn't come up.

**After switching**

8. [x] Reboot with `unlock-tower` and the BMC console ready. systemd goes
   260 → 262 and the kernel changes; root waits at LUKS.
9. [ ] **AdGuard 1.0:** the web UI loads, `dig @192.168.8.190 example.com`
   answers, and `systemctl status adguardhome-sync` shows the router replica
   still syncing.
10. [ ] **nixflix:** `systemctl --failed` is empty and
   `systemctl list-units '*-ready.target'` shows every app active. Prowlarr
   still lists its indexers and five apps, Chaptarr included. Test one indexer
   tagged for FlareSolverr, which runs on a newer Chromium.
11. [ ] **Lidarr → Settings → Metadata:** "Tag Audio Files" is Never and
    "Scrub Existing Tags" is off.
12. [ ] **Containers:** Test in Chaptarr's and Shelfmark's settings reaches
    Prowlarr and SABnzbd. The other *arrs now answer only through Traefik, so
    `192.168.8.190:<port>` no longer opens them.
13. [ ] **ntfy:** use Test on each *arr's ntfy entry under Settings → Connect.
14. [ ] **VPN:** `systemctl status wg-tunnel protonvpn-healthcheck` is clean and
    qBittorrent shows a listen port.
15. [ ] **Bazarr:** both instances still download and write subtitles. 26.11
    runs them under tighter sandboxing.
16. [x] **UPS (#294):** `upsc -l` still lists the UPS.
17. [ ] **Audiobookshelf:** `https://audiobookshelf.read.zjones.dev` loads and
    shows the library. Put the new API key into BookBridge if it needed one,
    then run a sync. Phone apps may need a fresh login.
