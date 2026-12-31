# Tower — hardware map

Disks installed in this machine, its controllers, bays and cabling.

Naming and labelling rules are fleet-wide and live in `docs/DISK-LABELLING.md`.
Unassigned spare disks live in `docs/DISK-DRAWER.md`.

**Scope: platform-independent.** This describes hardware, not configuration, and
holds whether the box stays on Unraid or becomes bare-metal NixOS per
`DESIGN.md`. It is filed under `hosts/galactica/` because that is the fleet
identity Tower's NixOS host will carry; the disks and cages do not care.

BIOS quirks, BMC access, controller firmware and bus speeds are in
`PLATFORM.md` — this file says *what is plugged into what*, that one says *what
the machine does with it*.

Dates are UTC.

---

## 1. Installed disks

**Read from Unraid's Main tab, 2026-08-07** — roles, filesystems, encryption and
usage are all as that page reported them, not inferred. All error counts zero;
temperatures 30–39 °C.

| ID | Device | Size | Full serial | Role | `sdX` | FS | Used / free | Enc. |
|---|---|---|---|---|---|---|---|---|
| `h-X4WE` | HGST HUH721212ALE601 | 12 TB | `*X4WE` | **Parity** | `sde` | — | — | n/a |
| `h-HJDH` | HGST HUH721212ALE601 | 12 TB | `*HJDH` | **Parity 2** | `sdd` | — | — | n/a |
| `h-T97E` | HGST HUH721212ALE601 | 12 TB | `*T97E` | **Disk 1** (data) | `sdf` | btrfs | 9.05 TB / 2.95 TB | **yes** |
| `h-NS3Y` | HGST HUH721212ALE601 | 12 TB | `*NS3Y` | **Disk 2** (data) | `sdg` | btrfs | 8.06 TB / 3.94 TB | **yes** |
| `s-3255` | WD Blue SA510 | 500 GB | `*3255` | **Cache** pool | `sdb` | btrfs | 9.31 GB / 487 GB | **yes** |
| `s-9545` | SATA SSD (generic) | 240 GB | `*9545` | **Fastservices** pool | `sdc` | btrfs | 38.5 GB / 199 GB | **yes** |
| `s-768C` | Crucial BX500 | 480 GB | `*768C` | **Services** pool, dev 1 | `sdh` | btrfs | 240 GB / 239 GB | **yes** |
| `s-8162` | Crucial BX500 | 480 GB | `*8162` | **Services** pool, dev 2 | `sdi` | *(same pool)* | *(same pool)* | **yes** |
| `s-3100` | Crucial MX100 | 512 GB | `*3100` | ⚠ **unassigned** | `sdj` | **ntfs** | not mounted | **no** |
| `s-5509` | Kingston SH103S3120G | 120 GB | `*5509` | ⚠ **Boot pool slot** — see below | `sdk` | unmountable | — | **no** |

**Array total: 24 TB, 17.1 TB used, 6.88 TB free.** That is the number the
migration plan turns on — see `DESIGN.md` §6, where it closes an assumption.

### 2026-09-01 — current physical/logical state, read live under NixOS

Read directly on the booted NixOS system (`lsblk`, `/dev/disk/by-id`) after the
SATA/SAS cables were reconnected for the array build. **This is the source of
truth for the ZFS pool config**, superseding the Unraid-era roles above (kept
for provenance).

> **Updated 2026-09-01 — the array is built and cold-boot-verified.** The table
> below originally recorded *intended* roles read on the ISO before pool
> creation; it now records the roles as built. Pool `tank` = RAIDZ1 over the
> four 12 TB spinners + a **3-way mirror special vdev** over three SSDs, every
> member **LUKS-under-ZFS** (`MANUAL-STEPS.md` §9, `DECISIONS.md` §7). Two
> things changed from the plan during the build, both reflected below:
>
> - **The MX100 (`s-3100`) hard-failed on its first write** and was dropped, so
>   the special vdev is a **3-way mirror** (WD Blue + both BX500s), not the
>   planned 2×2. A forward path to 2×2 (`zpool detach` + `add`) exists if a
>   fourth healthy SSD arrives.
> - **`/boot` went to the WD Blue's ESP, not the MX100's.** This board's AMI
>   BIOS UEFI-boots only the onboard C204, so the WD Blue was physically
>   **recabled from the LSI HBA to onboard port `ata1`** and now carries `/boot`
>   (`hardware-configuration.nix`'s `/boot` header, `MANUAL-STEPS.md` §9).
>   `midden` no longer hosts `/boot`.
>
> `sidepool` is now **reconnected on the LSI HBA** (it was kept physically out
> during destructive pool creation) and is currently **mounted read-only** for
> the copy-back of its staged contents onto `tank`; see its section below. The
> Kingston `s-5509` boot-pool disk stays absent, not reconnected.

`sdX` names are noted only as they enumerated on the build boot; they are *not*
stable across reboots. The pool is built against the `by-id` paths, which are
serial-derived and stable.

| ID | Model | Serial | `by-id` (stable) | Build-boot `sdX` | Role (built) |
|---|---|---|---|---|---|
| `h-HJDH` | HGST HUH721212ALE601 12 TB | `*HJDH` | `ata-HUH721212ALE601_*HJDH` | `sdc` | `tank` RAIDZ1 member |
| `h-NS3Y` | HGST HUH721212ALE601 12 TB | `*NS3Y` | `ata-HUH721212ALE601_*NS3Y` | `sde` | `tank` RAIDZ1 member |
| `h-X4WE` | HGST HUH721212ALE601 12 TB | `*X4WE` | `ata-HUH721212ALE601_*X4WE` | `sdg` | ✖ **replaced by `h-YWAH` 2026-10-11** — failing (below); LUKS-erased, pulled, RMA to seller (`MANUAL-STEPS.md` §21) |
| `h-YWAH` | HPE MB012000GWDFE (= HUH721212ALE604) 12 TB | `*YWAH` | `ata-MB012000GWDFE_*YWAH` | — | `tank` RAIDZ1 member since 2026-10-11, cage A bay `A4`. Used, SMART hours reset; HPE firmware has no 197, so its early warning is `smartctl -l devstat`, scrubs and self-tests |
| `h-T97E` | HGST HUH721212ALE601 12 TB | `*T97E` | `ata-HUH721212ALE601_*T97E` | `sdi` | `tank` RAIDZ1 member |
| `s-768C` | Crucial BX500 480 GB | `*768C` | `ata-CT480BX500SSD1_*768C` | `sdb` | `tank` special-vdev mirror member (on LSI). ⚠ Attr 5 reads `000 FAILING_NOW` with raw 0, already so in `hardware-profile-2026-08-31.txt`: its spare pool (attr 180) reads 0, where `s-8162`'s reads 28. Every other counter is clean, so smartd ignores the flag and warns only if raw 5 moves (`configuration.nix`). First to come out when a 4th SSD arrives: `s-0057` (P210 512 GB, bought 2026-12-05; on the LSI since 2026-12-22, not yet in the pool) |
| `s-8162` | Crucial BX500 480 GB | `*8162` | `ata-CT480BX500SSD1_*8162` | `sdf` | `tank` special-vdev mirror member (on LSI) |
| `s-3255` | WD Blue SA510 500 GB | `*3255` | `ata-WD_Blue_SA510_2.5_500GB_*3255` | `sda` | `tank` special-vdev mirror member **+ `/boot` ESP** (recabled to onboard `ata1`) |
| `s-3100` | Crucial MX100 512 GB | `*3100` | `ata-Crucial_CT512MX100SSD1_*3100` | `sdd` | ✖ **written off 2026-10-06** — failed on first write; pulled 2026-10-06 |
| `s-9545` | SATA SSD (generic) 224 GB | `*9545` | `ata-SATA_SSD_*9545` | `sdh` | **midden** — `/var/log/journal` + nix build scratch (no longer `/boot`) |
| — | SPCC M.2 PCIe SSD 932 GB | `*0206` | `nvme-SPCC_M.2_PCIe_SSD_*0206` | `nvme0n1` | LUKS root (`cryptroot`) + swap + vestigial ESP |

Notes on the built pool:
- **`tank` ≈ 31.6 TiB usable.** `ashift=12` (forced — these are 512e drives with
  4 K physical sectors), `compression` lz4 (zstd on some datasets), `atime=off`,
  `xattr=sa`, `acltype=posixacl`. Encryption is **LUKS underneath ZFS**, not
  ZFS-native — one sops `luks/arrayKeyFile` in slot 0 of all seven members plus a
  fleet recovery passphrase in slot 1, opened in stage-2 crypttab. See
  `DECISIONS.md` §7 for why LUKS-under-ZFS rather than native crypto.
- **The two BX500s carry distinct serials**, so a future 2×2 layout (one BX500 per
  mirror leg, each paired with a non-BX500) stays cleanly expressible by `by-id`.
- **The special-vdev SSDs are split across controllers now.** The two BX500s are
  on the **LSI HBA** (`02:00.0` — the SAS2008, *not* an ASMedia part; the ASM1064
  moves to `04:00.0` when the LSI is present, §4). The WD Blue was recabled off
  the LSI to onboard `ata1` so the firmware can UEFI-boot its ESP.
- `s-3100` (MX100) carried leftover Unraid-era partitions and was earmarked to host
  both `/boot` and a special-vdev partition; **it failed on its first write**, so
  it hosts neither. **Written off 2026-10-06** — not retested, not a spare.
  Pulled 2026-10-06 with sidepool's disks.
- The four 12 TB spinners' original array data was copied to `sidepool` before the
  destructive RAIDZ1 create; that copy is what is now being read back (read-only)
  onto `tank`.

> **⚠ 2026-10-02 — `h-X4WE` is failing; replacement tracked in `MANUAL-STEPS.md`
> §21.** Scrutiny flagged it Failed on 2026-10-01. Read with `smartctl` the next
> day: **197 Current_Pending 184**, **198 Offline_Uncorrectable 46** (23 a day
> earlier), 5 Reallocated 7, at 34,745 power-on hours. Overall health still
> reads PASSED, which is the drive's own loose threshold, not reassurance. The
> pool has not noticed: `tank` ONLINE, zero READ/WRITE/CKSUM on every member, and
> the monthly scrub that finished 2026-10-01 repaired 0 B. The bad sectors sit
> where ZFS has not read; the drive's own offline scan found them. The other
> three spinners read 0 on 5/197/198/199, so this is one disk wearing out, not
> the batch.
>
> **Resolved 2026-10-11:** `zpool replace` onto `h-YWAH` resilvered 4.32T in
> 18:53:42 with 0 errors; X4WE gave no READ errors throughout (5 = 14, 197 = 184,
> 198 = 70 at the end). Cold boot afterwards imported `tank` with the new member.

### `sidepool` — a fifth pool, missing from the 2026-08-07 Main-tab reading above

**Not read from Unraid's Main tab like the rest of §1** — discovered
2026-08-31 from a live NixOS boot (`hosts/galactica/live-iso.nix`), by
`lsblk`-ing the whole machine and finding four `crypto_LUKS` disks that
matched none of the serials above. Called `sidepool` by the owner; functions
as Unraid's staging area for the migration.

> **Update 2026-10-06 — pulled.** All four disks left the case (with the MX100);
> LSI ports 2–7 are now empty. Contents already live in `tank/backups/sidepool-pools`.

> **Update 2026-09-01 — reconnected on the LSI HBA for the copy-back.** Kept
> physically out during `tank`'s destructive create, `sidepool`'s four disks are
> now cabled back onto the LSI and **mounted read-only** while their staged
> contents are copied onto `tank`'s datasets. Read-only is deliberate: it is
> still the only copy of the migrated data until the copy-back completes and is
> verified, so nothing writes to it until then.

| Serial | Size | Model | LUKS |
|---|---|---|---|
| `*XDAS` | 2.7 TB | TOSHIBA DT01ACA300 | yes |
| `WD-*CY72` | 3.6 TB | WDC WD40EFAX-68JH4N1 | yes |
| `WD-*3V35` | 3.6 TB | WDC WD40EFPX-68C6CN0 | yes |
| `WD-*CJE9` | 3.6 TB | WDC WD40EFAX-68JH4N1 | yes |

**One btrfs filesystem spanning all four** (`blkid` shows a shared `UUID` plus
a per-device `UUID_SUB` — btrfs's own multi-device signature), ~13.5 TB raw,
10.56 TiB used. Confirmed 2026-08-31: opens with the same passphrase as the
main array, and mounts **read-only** cleanly and completely — `btrfs
filesystem show` lists all four devices present, none missing.

Two top-level directories once mounted:

- **`pools/`** — `cache`, `fastservices`, `services` (names matching the three
  real pools above), plus `unraid_config` (root-only) and
  `unraid_flash.img` — **30,752,636,928 bytes, exactly the documented size of
  the Unraid boot flash** (§1 above — the SanDisk Ultra, 28.6 GB), with an
  mtime from the day it was checked. A current, full image backup of the boot
  media.
- **`move_aside/`** — directories matching real share names from `SHARES.md`
  (`arr_media`, `documents`, `immich_photos`, `jellyfin`, `music`, `books`,
  `ha_backup`, etc.), plus dated `ab_2026MMDD_*` folders — almost certainly
  weekly appdata-backup snapshots.

⚠ **Relevant to `DESIGN.md`'s Phase 0 backup concern about the Unraid flash
and config being unrecoverable** (§6.2 step 1) — at least that half of the
insurance already exists here and looked current as of this reading. Worth
confirming it's still being refreshed before leaning on it, but this changes
"we need to back this up" to "confirm this backup stays good."

The WD40EFAX model matches `PLATFORM.md` §7b's drawer-spare disks exactly,
consistent with `sidepool` being built from drawer disks as its name implies.

⚠ **`sdX` letters are not stable** across reboots or recabling. They are recorded
because they were captured in the same reading as everything else and make the
sysfs port lookup in §3 cheaper; **map by serial, never by `sdX`.**

**The Services pool is a two-device btrfs mirror.** 479 GB usable from two 480 GB
devices is raid1 by arithmetic — a stripe would show ~960 GB. So the pair is
redundant, not aggregated, and losing one BX500 costs no data.

⚠ **`s-3100` (MX100) is out of the array entirely** and now carries an **NTFS**
filesystem, unmounted, listed under Unassigned Devices. This retires the open
question about `btrfs device remove missing /mnt/services`: the Services pool
shows both BX500s online and healthy, so **that operation completed** and the
MX100 was reformatted afterwards. It also explains the earlier `lsblk` reading of
"two partitions, 476 G + 468 M" with no `crypt` layer — that is an ordinary NTFS
layout with a Microsoft reserved partition, not a damaged pool member.

⚠ **`s-5509` (Kingston) is assigned to Unraid's `Boot` pool slot**, reporting
*"Unmountable: unsupported or no file system"*, while the page also says *"Internal
Boot: No internal boot setup detected."* So Unraid 7's internal-boot feature was
started and never completed, and the disk still carries the previous Linux install:
1 M BIOS boot, 510 M vfat ESP, **111.3 G `zfs_member`**, 1.4 M remainder. The root
was **ZFS**, not ext4 or btrfs — worth knowing before assuming a stray `mount` will
read it, and worth a `zpool import -N` look if anything on it is wanted before the
disk is wiped.

**This matters for retirement.** The Kingston is not merely unused — it is
*assigned in Unraid's configuration*. Unassign it there before repurposing the
disk, so a fallback boot into Unraid does not come up referencing a device that
has been wiped and handed to NixOS.

### Not yet installed

| ID | Device | Size | Full serial | Notes |
|---|---|---|---|---|
| `m2-140B` | **Silicon Power UD90**, M.2 **2230**, NVMe PCIe Gen 4 ×4, on a PCIe adapter | 1 TB | `*140B` | Intended root, replacing `s-5509`. **No physical label** — no cable to trace, unambiguous by location, and no room on the card. Identifier is for inventory only. |

Read off the drive's own label 2026-08-07 and confirmed by the owner. **2230, not
2242** as an earlier revision recorded.

Two characteristics worth having on record:

- **Controller is a Silicon Motion SM2269XT** (PCB silkscreen
  `SM2269XT_M2-30_W067A_V0C_1130Y22`, one BGA272 NAND package). It is
  **DRAM-less**, using host memory buffer — unremarkable with 32 GB of RAM, but a
  property of the root device worth knowing rather than discovering.
- **PCIe Gen 4 ×4.** On this board's forced Gen2 (§0) that is roughly 2 GB/s
  assuming the adapter and slot both give ×4; about 3.9 GB/s if the Gen3 test in
  `PLATFORM.md` §6e succeeds. Either is several times the Kingston it replaces.
  **The Gen 4 is dormant** — this platform has no Gen4 anywhere, the CPU tops out
  at Gen3 and the C204 at Gen2. Not a bad buy (Gen4 is the current market and is
  backwards compatible), just not a property this machine can use.
- ⚠ **A PCH slot would cost more than the halved link suggests**, because that
  traffic then crosses **DMI 2.0** — also ~2 GB/s, and shared with the onboard SATA
  carrying the array. Prefer a CPU-attached slot; `PLATFORM.md` §7b has the
  topology test that distinguishes them.

### Not a disk, but on the bus

The Unraid licence flash is a SanDisk Ultra, 28.6 GB, `0781:5581`, on the
**internal USB header** (moved there from a rear port on 2026-08-07). USB, not
SATA, so it takes no port from the budget. Relevant only while Unraid is in play.

---

## 2. Encryption

Everything is LUKS **except where the platform prohibits it**, and there are two
such cases.

**Confirmed against Unraid's Main tab, 2026-08-07.** This section was previously
inferred from `lsblk` device-mapper layers; the Main tab shows a padlock on both
data disks and on all three pools, and no filesystem at all on either parity disk.
**The inference was right in every particular** — recorded because a confirmed
reading and a lucky guess are worth distinguishing.

**The two 12TB data disks are encrypted**, as are **all three pools** — Cache,
Fastservices and Services. Under `lsblk` the data disks surface as `md1p1` and
`md2p1` with `crypt` layers, Unraid's md devices sitting over the raw members.

**The two 12TB parity disks are not, and cannot be.** Unraid parity is raw
block-level parity with no filesystem on it — there is nothing to encrypt. This
is the "Unraid prohibited it" case.

> This does **not** leak anything today. Unraid computes parity over the
> *encrypted* blocks, so the parity disks hold combinations of ciphertext, never
> plaintext.
>
> ⚠ **That property does not survive a move to SnapRAID.** SnapRAID runs in
> userspace and computes parity over *files* on *mounted* filesystems — i.e. over
> plaintext — then writes it to a file on the parity disk. If that parity disk is
> not itself encrypted, the parity content is derived from plaintext and can leak.
> **Under SnapRAID the parity disk must be LUKS-encrypted too.** Recorded in
> `DESIGN.md` §5.5.

**The flash drive is not encryptable.** Unraid's boot device holds the licence and
config and must be readable by the bootloader. The second prohibited case.

**`s-3100` (MX100) is unencrypted, and no longer part of anything** — unassigned,
NTFS, unmounted (§1). The `btrfs device remove missing /mnt/services` question it
was entangled with is closed: the Services pool is a healthy two-device mirror
and this disk is out of it.

**`s-5509` (Kingston) is not encrypted** and carries a previous Linux install — a
1 M BIOS boot partition, a 510 M vfat ESP, a 111.3 G **`zfs_member`** partition and
a 1.4 M remainder. Still occupying Unraid's `Boot` pool slot (§1); being retired
regardless.

---

## 3. Cages

### System identity — read 2026-08-09, `dmidecode`

**This is an integrator build, not a Supermicro barebones and not a whitebox.**
Worth stating because it decides where documentation comes from.

| Field | Value |
|---|---|
| System manufacturer | **Seneca** (Seneca Data, a US integrator) |
| System product | **`pro499926`** |
| System serial | `*2363` |
| Baseboard | Supermicro **X9SCL/X9SCM**, version `1.11A`, serial `*9088` |
| Chassis, **actual** | **Chenbro `SR20969`** — SR209-series ATX tower. Suffix read as `-01`, ⚠ last character uncertain |
| Originally sold as | A **Windows Storage Server 2012 Workgroup** appliance |

⚠ **SMBIOS reports the chassis as `Supermicro / Type: Desktop`, and that is
wrong.** It is board-supplied default data — the same defaulting that leaves the
chassis *Version* and *Serial* fields reading `0123456789`. **The case is a
Chenbro.** That mistake cost a search for a `CSE-` sticker which does not exist;
**trust the printed part number over SMBIOS.**

⟨A Supermicro logo on the front panel was reported and then doubted by the same
observer within the hour, so it is recorded as *not evidence* in either direction
rather than quietly dropped. It has no bearing on the identification, which rests
on the part number and the bay count below.⟩

**Corroborated physically, which is what settles it.** The SR209 specification
lists **three external 5.25" bays**, and this chassis has three. Combined with the
four hot-swap 3.5" bays, that is two independent structural matches against the
part number — evidence that does not depend on anyone's recollection of a badge.

⚠ **The Seneca product number is a dead end.** Seneca Data was acquired by Arrow
Electronics in 2014 and has since exited that line; `pro499926` returns nothing.
It is an integrator SKU, not a chassis model.

**`SR20969` is the useful identifier**, and it is the confident part — it matched
a real Chenbro family on the first search, which a misread would not have.

**Chenbro is still trading and hosts its own archive**, which beats the manual
scraper sites:

| | |
|---|---|
| SR209 user manual | `chenbro.com/en-US/DownloadFile/download/987` |
| SR209 **Plus** manual | `chenbro.com/en-US/DownloadFile/download/1645` |
| Download centre | `chenbro.com/en-US/Support/download_center/Page/1?p_cat_sn=234&p_sn=271&cat_sn=1126` |

⟨**Links unverified.** The session that found them could not open `chenbro.com`
— egress-blocked — so these come from search results rather than from reading the
documents. Confirm the bay counts on the first page before trusting anything
inside.⟩

⚠ **SR209 and SR209 *Plus* are separate products.** This chassis is `SR20969`
with no `+`, and listings pair `SR20969-C0` with the base SR209 series while
`SR20969+` is the Plus — so the base manual is the likely match.

⚠ **The suffix is the uncertain part** — read as `-01`, last character not
confidently. It denotes the drive configuration, and the family ships several
(`-C0`, `-C4+`, Plus). **Do not resolve this from a listing for a sibling SKU.**

**And it barely matters**, because the layout has already been observed directly:
four hot-swap 3.5" bays (cage A) plus five 2.5" positions in the floor. Counting
what is physically bolted in beats a SKU lookup, and the manual is wanted for
*how the mounts work*, not for how many there are.

**Original licence ceiling explains the build.** WSS 2012 Workgroup permits one
socket, 32 GB RAM and six disks — and this machine reports exactly one physical
CPU and exactly 32768 MB. It was specced to the licence, not generously.
⚠ It now carries **eleven** SATA disks, so most of what is installed today sits
outside anything the original configuration accounted for. That is the likely
reason §3's cages resisted enumeration: past the stock bays, placement was
improvised.

### 2.5" mounting

**The chassis floor carries five 2.5" mounting positions** — owner-observed
2026-08-09, tabs positioned for 2.5" drives.

⚠ **They are not currently in use.** The SSDs sit in an **owner-printed cage**,
not stock mounting. Worth knowing before anyone plans around either: the printed
cage is not in any manual, and the five stock positions are free.

---

**Tower has more than one cage.** Bay numbers are therefore namespaced by a
per-cage letter (`docs/DISK-LABELLING.md` §3), so a bay is `A1`, `B2` and a cable
label reads `I-SATA2→A1`.

| Cage | Description | Arrangement | Type | Bays |
|---|---|---|---|---|
| **A** | Built-in hotswap cage — **primary** | **single column of 4** | **opposed** | `A1`–`A4` |
| ⟨TBD⟩ | ⟨other cages / brackets — enumerate⟩ | ⟨TBD⟩ | ⟨TBD⟩ | |

**Cage A is the primary.** Informal reference resolves to it — "bay 1" said
aloud, or written on a note during a swap, means `A1`. Printed labels stay
qualified regardless.

⚠ **The other cages are unenumerated.** Six of the ten installed disks currently
sit somewhere recorded only as "internal" in §1. Identify them, assign letters,
and give each its arrangement and type.

### Cage A — built-in hotswap

Confirmed 2026-08-07: **single column of four, opposed** (drives pulled from the
front, cables on a backplane behind). Currently holds the four 12 TB disks,
though that is not fixed — a different spinner can occupy a bay if the layout
calls for it.

**Bays run `A1` at the top down to `A4`.** The convention's left-to-right clause
is moot for a single column.

> **This cage is immune to the mirrored-rear problem**, despite being opposed.
> Walking round to the backplane flips left and right; it does not flip top and
> bottom. With one column there is no left/right to confuse, so `A1` is the top
> from either side.

**Read by label, 2026-10-11** (case open for the X4WE→YWAH swap, MANUAL-STEPS
§21; label photos in `fleet-inventory`); ports from sysfs the same day. The
bays do not map to ports in order, so trust this table, not the pattern:

| Bay | Feeding port | Disk |
|---|---|---|
| `A1` | onboard C204 `ata5` | `h-HJDH` (HGST label) |
| `A2` | onboard C204 `ata6` | `h-T97E` (WD label) |
| `A3` | onboard C204 `ata3` | `h-NS3Y` (HGST label) |
| `A4` | onboard C204 `ata4` | `h-YWAH` (HPE label) — `h-X4WE`'s bay until 2026-10-11 |

**The backplane carries no 3.3 V** — it is fed by Molex. So power-disable (SATA
pin 3) never engages in this cage, and that is the only reason it went unnoticed:
both `h-YWAH` (ALE604) *and* `h-X4WE` (ALE601) stay dark on a PSU SATA lead and
only spin up in the cage or on a no-3.3 V adapter. Assume every HC520 here
honours it.

**Fill the port column by measurement.** Hotswap makes it directly observable,
and it is quicker than tracing:

```sh
dmesg -w                                  # insert into a bay; note which sdX appears
readlink -f /sys/block/sdX/device         # → …/0000:00:1f.2/ata7/… — controller and port
```

If the four 12 TB caddies get labelled first, the insertions are unnecessary:
read each disk's `sdX` from its serial and resolve the controller from sysfs
directly.

### Verifying every disk from the initrd

Before any boot that follows cabling work, check the disks at the unlock prompt,
before the passphrase. It only reads, so nothing changes, and a fault found
here costs a power-off, not a degraded `tank`. First run 2026-10-25: every
check passed and every port matched the expected column below.

⚠ **The initrd has no `grep`, `lsblk`, `blkid`, `smartctl`, `cryptsetup` or
`zpool`.** It ships bash, coreutils, `find`, `less`, systemd (`udevadm`,
`journalctl`), kmod, lvm2 and btrfs-progs. Everything below is plain bash over
`/dev/disk/by-*`, `/sys` and the kernel journal.

```sh
ssh -p 2222 root@galactica.internal          # plain ssh, not unlock-galactica
udevadm settle --timeout=60                  # the LSI probes slower than onboard
```

**1. Presence, by serial.** Nine `OK` lines: four RAIDZ1 spinners, three
special-vdev SSDs (3255 also holds `/boot`), midden and the NVMe root. The
patterns end in the serial, so `-part*` links don't match.

```sh
for d in ata-*_*HJDH ata-*_*NS3Y ata-*_*T97E ata-*_*YWAH \
         ata-*_*768C ata-*_*8162 ata-*_*3255 ata-*_*9545 nvme-*_*0206; do
  set -- /dev/disk/by-id/$d
  if [ -e "$1" ]; then echo "OK    $d -> $(readlink -f "$1")"
  else                 echo "MISS  $d"; fi
done
```

**2. Readable headers, by UUID.** udev reads the LUKS and filesystem headers
itself, so a UUID link means the disk answers reads, not just that it is on the
bus. In order: cryptroot; HJDH, NS3Y, T97E, YWAH, 3255, 768C, 8162 (crypttab in
`configuration.nix`); cryptlogs; nix-build scratch; the `/boot` ESP.

```sh
for u in 0f3c74bc-87df-4c14-915f-c46741962b38 \
         0e3ffb41-6b97-4a7d-9581-27c6987ef21c d55d13e2-91b1-4bba-96da-2f25facee673 \
         dbf28412-07e7-4b61-8afa-33c38bd6d1f6 8688b77c-28d9-49a1-a1c5-75210cdc2d7f \
         016d6496-2bc1-456d-bdcc-21ca45436d5e f0a8f677-290b-4607-9422-d3cbd43b7666 \
         2fccd949-3fad-4a91-a218-c55aab11c553 b44e545c-b4b3-4037-a263-d5a522933b37 \
         644dbaff-563a-415f-877b-11d41ed8cb89 0B82-159C; do
  [ -e /dev/disk/by-uuid/$u ] && echo "OK    $u" || echo "MISS  $u"
done
```

**3. Ports.** Compare against cage A's table above and the expected column
below. The LSI shows as `hostN`, not `ataN`.

```sh
re='(0000:[0-9a-f:.]+)/(ata[0-9]+|host[0-9]+)'
for b in /sys/block/sd*; do
  [[ $(readlink -f $b/device) =~ $re ]]
  printf '%-5s %-28s %s %s\n' "${b##*/}" "$(cat $b/device/model)" \
    "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
done
```

| Disk | Expected |
|---|---|
| `h-HJDH`, `h-T97E`, `h-NS3Y`, `h-YWAH` | `00:1f.2` `ata5`, `ata6`, `ata3`, `ata4` (cage A) |
| `s-3255` | `00:1f.2` `ata1`. Required: the BIOS UEFI-boots only the C204 |
| `s-9545` | `00:1f.2` `ata2` |
| `s-768C`, `s-8162` | LSI `02:00.0`, `hostN` |

**4. Link speed and errors.** `ata1`/`ata2` should read `6.0 Gbps` and
`ata3`–`ata6` `3.0 Gbps` (§4: that is this board, not a fault). The second loop
should print nothing; a line naming an `ataN` points at that cable or caddy.

```sh
ok='SATA link|Attached SCSI disk|LSISAS'
journalctl -k -b --no-pager -o cat | while IFS= read -r l; do
  [[ $l =~ $ok ]] && echo "$l"; done
bad='hard resetting|serror|exception emask|failed command|link is slow|i/o error'
shopt -s nocasematch
journalctl -k -b --no-pager -o cat | while IFS= read -r l; do
  [[ $l =~ $bad ]] && echo "$l"; done
shopt -u nocasematch
```

**Reading a failure:**

- **An HC520 is missing from step 1** with its bay looking fine: power-disable,
  as above. Power off, then use the cage or a no-3.3 V adapter.
- **In step 1 but not step 2:** it answers but its header doesn't read. Don't
  unlock; power off and reseat it.
- **A `tank` member is missing:** unlocking is still safe. Every crypttab line
  is `nofail`, so `tank` imports degraded. Fix it before the next scrub.
- **`s-3255` is missing:** the firmware stops before the initrd, since it holds
  `/boot`.

**After the unlock** the initrd's blind spots are visible: `zpool status -v
tank` (7 members ONLINE, 0/0/0) and `ls /dev/mapper/` (cryptroot, cryptlogs,
the 7 `array-*`/`special-*`).

---

## 4. Controllers and ports

| Controller | Ports | Speed | Notes |
|---|---|---|---|
| Onboard Intel C204 | 6 | **2× 6Gb/s + 4× 3Gb/s** | Confirmed 2026-08-07. Not six alike. Silkscreened `I-SATA0`…`I-SATA5`. |
| ASM1166 (PCIe) | 6 | 6Gb/s all six | Shares one PCIe link — Gen2 x2 ≈ 1.0 GB/s today, ~1.97 GB/s if it trains Gen3 on the new firmware. Flashed to ECS06 (2021-11-08) on 2026-08-07. |
| ASM1064 (PCIe x1) | 4 | 6Gb/s | ~500 MB/s shared across all four. Slated for removal under the bare-metal layout. |
| ASM1042 (PCIe **x1**, unmeasured) | — | USB3 | Not storage, but **load-bearing**: the C204 is EHCI only, so this card is the machine's only USB3, and the BD-ROM enclosure wants it. x1 is the chip's spec and is *well matched* — PCIe 2.0 x1 ≈ 500 MB/s against USB 3.0's own ~500 MB/s ceiling, so there is no bandwidth to reclaim. ⚠ **May be pulled 2026-08-08** for a slot cooler beside the LSI; a x1 riser relocates it instead and is the preferred endgame (`PLATFORM.md` §7b). ⟨Confirm `LnkCap`/`LnkSta`; never read on this machine.⟩ |

### Measured device-to-port mapping (sysfs, 2026-08-07)

`readlink -f /sys/block/sdX/device` on the live machine. **Two controllers are
in use; the ASM1166 carries nothing** and does not appear (it was pulled for the
firmware flash and had only the BD-ROM before that).

| `sdX` | Disk | PCI path | Controller | Port |
|---|---|---|---|---|
| `sdb` | `s-3255` Cache | `00:1f.2` | onboard | `ata1` |
| `sdc` | `s-9545` Fastservices | `00:1f.2` | onboard | `ata2` |
| `sdd` | `h-HJDH` **parity-2** | `00:1f.2` | onboard | `ata3` |
| `sde` | `h-X4WE` **parity** | `00:1f.2` | onboard | `ata4` |
| `sdf` | `h-T97E` **disk-1** | `00:1f.2` | onboard | `ata5` |
| `sdg` | `h-NS3Y` **disk-2** | `00:1f.2` | onboard | `ata6` |
| `sdh` | `s-768C` Services 1 | `00:1c.0 → 02:00.0` | **ASM1064** | `ata7` |
| `sdi` | `s-8162` Services 2 | `00:1c.0 → 02:00.0` | **ASM1064** | `ata8` |
| `sdj` | `s-3100` MX100 (unassigned) | `00:1c.0 → 02:00.0` | **ASM1064** | `ata9` |
| `sdk` | `s-5509` Kingston | `00:1c.0 → 02:00.0` | **ASM1064** | `ata10` |

The ASM1064 sits behind PCH root port `00:1c.0` at `02:00.0`. Note the address
differs from what earlier VFIO-era notes recorded — **which is the documented
reason the fleet binds PCI devices by vendor:device ID rather than by address.**

> ⭐ **That reasoning got a second, cleaner demonstration on 2026-08-09.** Adding
> the LSI to a slot renumbered the ASM1064 from `02:00.0` to **`04:00.0`**, because
> the LSI took `02:00.0`. Nothing about the ASM1064 changed — a card was added
> somewhere else in the machine. **And every `sdX` letter shifted by one** as the
> LSI's disk claimed `sda`: the cache SSD moved `sdb`→`sdc`, parity-2 `sdd`→`sde`,
> and so on down the table above. Identities were re-confirmed by serial, and the
> mapping otherwise holds exactly. Bind by ID, never by address or by letter.

### Slot electrical widths — measured 2026-08-09

`lspci -vv` `LnkCap`/`LnkSta` during the §7b cold pass, which closes the gap this
section previously flagged as never read on this machine.

| Root port | Electrical | Max speed | Occupant, 2026-08-09 |
|---|---|---|---|
| `00:01.0` | **x8** | 8 GT/s (Gen3) | untrained — `Width x0` |
| `00:01.1` | **x8** | 8 GT/s (Gen3) | **LSI SAS2008**, negotiated **Gen2 x8** |
| `00:06.0` | **x4** | 5 GT/s (Gen2) | untrained — `Width x0` |
| `00:1c.0` | x1 (PCH) | 5 GT/s | **ASM1064**, Gen2 x1 (`LnkCap` 8 GT/s, capped by the port) |
| `00:1c.4` | x1 (PCH) | 5 GT/s | onboard 82574L NIC, 2.5 GT/s x1 |

**The two x8 slots come off the CPU and are Gen3-capable**; `00:06.0` is a Gen2 x4.
So the LSI is in the right kind of slot and is not slot-limited — a SAS2008 is a
Gen2 part, so `Gen2 x8` is its ceiling, not a downgrade.

⚠ **`00:01.0` and `00:06.0` reporting `Width x0` is a signal, not just an empty
slot.** `PLATFORM.md` §10 records that this board hides root ports with nothing
behind them, so a port that is *visible but untrained* suggests a card present and
failing to link — which is the ASM1166's §1 signature. It was in a slot for this
run and did not enumerate. See `PLATFORM.md` §6e; that result is confounded and
is not yet a verdict on the card.

### Slot connectors and the PSU — owner-stated 2026-11-24

| Fact | Value | Status |
|---|---|---|
| Physical slot connectors | **All four x8** | Confirmed by the owner, and it agrees with the Supermicro manual |
| Open-ended? | ⟨unchecked⟩ | **Open** — see §7 |
| PSU | **420 W** | Wattage only. Make, model, 12 V rail rating and spare PCIe aux leads are ⟨unrecorded⟩ |

⚠ **Whether a slot is open-ended decides whether a GPU can go in at all.**
Nearly every GPU has a physical x16 connector. A closed x8 slot needs a riser
or a card with a genuinely narrower edge. 420 W is already carrying the Xeon,
eight 3.5" spinners, the SSDs and the LSI, so budget a slot-powered card
(≤75 W) unless the spare aux leads are confirmed. This settles the "PSU headroom
unrecorded" gap in `docs/LOCAL-INFERENCE.md` §5.

### ✅ The current cabling is already the bare-metal optimum — do not re-run it

`ata1`/`ata2` are the C204's two **6 Gb/s** ports and `ata3`–`ata6` its four
**3 Gb/s** ports. So the machine as wired today puts:

- **both SSDs on the two fast ports**, where SATA 3.0 is worth having, and
- **all four 12 TB spinners on the slow ports**, where SATA 2.0's ~275 MB/s still
  clears their ~250 MB/s peak with room (`PLATFORM.md` §8).

That is exactly the placement the bare-metal design argues for, arrived at
independently. **The array needs no recabling to move to NixOS** — a step the
retired VFIO plan required, and one of the more disruptive ones. Only the
ASM1064's four devices are in play, and three of those four are being retired or
relocated anyway.

⚠ This also confirms the port budget is *currently* full at ten devices across
two controllers, with the ASM1166's six ports entirely spare.

### ⚠ The slot widths are the real unknown, and `lspci` cannot tell you

`PLATFORM.md` §10 records **four PCIe slots, visually confirmed identical** — but
that is the *physical* connector. Their **electrical** widths are not recorded
anywhere, and on this board they cannot be discovered by inspection: Supermicro
hides root ports with nothing behind them, so an **empty slot does not appear in
`lspci` at all**. Populate it or read the manual; there is no third option.

That gap is newly load-bearing. `DESIGN.md` §6.7 may add an **x8** LSI HBA, and
§5.5 already wants an **x4** NVMe adapter — so slot assignment now matters, and a
**x1 card sitting in the widest slot would waste it**. The ASM1042 is the x1 card;
put it in whichever slot is electrically narrowest.

Read what is actually negotiated, per card:

```sh
# LnkCap = what the card is capable of; LnkSta = what it negotiated in this slot
for d in $(lspci -D -d 1b21: | cut -d' ' -f1); do
  echo "== $d"; sudo lspci -vvs "$d" | grep -E "LnkCap:|LnkSta:"
done
```

⚠ **`LnkCap` settles the card, `LnkSta` settles the pairing.** A card reporting
`LnkCap … x1` is x1 no matter which slot it occupies — so a narrow `LnkSta` is
only evidence about the *slot* when `LnkCap` is wider.

**Port budget is 12** with the ASM1064 removed (onboard 6 + ASM1166 6), against 12
devices under the bare-metal layout. Zero headroom. See `DESIGN.md` §5.5.

⚠ **The `ata` column above only works for onboard AHCI ports.** If the LSI HBA
(`PLATFORM.md` §7b) goes in, its disks arrive via `mpt3sas` as SCSI devices with
no `ataN` equivalent — start from `lsblk -S -o NAME,HCTL,SERIAL,MODEL` and
establish the mapping empirically. Its cable leads label as `0P1`…`1P4` per
`docs/DISK-LABELLING.md` §3.

**The ASM1166 has no silkscreen port numbers.** If cables run to it, assign a
convention — likely counting from the bracket end — and record it here.

### Optical

The BD-ROM moves to an **external USB3 enclosure** and does not return to SATA.
That frees the SATA port the port budget above depends on, so it is not optional.

Today it is still on SATA (owner-stated 2026-11-28; port unrecorded), and ARM
rips from it there (`arm.nix`). The container finds the drive by itself, so the
move to USB needs no config change, only a `docker-arm` restart after plugging in.

⚠ The C204 has no USB3 of its own — it exists on this machine only via the
ASM1042 add-in card (`PLATFORM.md` §10). On an onboard port the enclosure runs at
USB2, roughly 35 MB/s against a BD-ROM's ~54 MB/s at 12x: fine for playback,
mildly slower for ripping.

---

## 5. Label strings

### Caddy labels — ready to print

```
h-HJDH
h-YWAH
h-T97E
h-NS3Y
s-3255
s-9545
s-768C
s-8162
s-3100
```

`s-5509` omitted — retiring. `m2-140B` takes no physical label. Drawer disks are
pending serials, in `docs/DISK-DRAWER.md`.

### Cable and bay labels — pending

Bay numbering is settled (§3); these are blocked only on the **port-to-bay
mapping**, which is a measurement rather than a decision. Form is `<port>→<bay>`,
printed twice per cable:

```
I-SATA?→A1
I-SATA?→A2
I-SATA?→A3
I-SATA?→A4
```

Bay labels (`A1`…`A4`) only if the cage does not already carry printed numbers.
The other cages need enumerating before their cables can be labelled at all.

---

## 6. Machine-readable inventory

```csv
id,form,recording,serial_suffix,serial_full,model,size,location,role,colour,physical_label
h-HJDH,hdd35,cmr,HJDH,*HJDH,HUH721212ALE601,12TB,cage-A,array,,yes
h-X4WE,hdd35,cmr,X4WE,*X4WE,HUH721212ALE601,12TB,rma,retired,,yes
h-YWAH,hdd35,cmr,YWAH,*YWAH,MB012000GWDFE,12TB,cage-A,array,,no
h-T97E,hdd35,cmr,T97E,*T97E,HUH721212ALE601,12TB,cage-A,array,,yes
h-NS3Y,hdd35,cmr,NS3Y,*NS3Y,HUH721212ALE601,12TB,cage-A,array,,yes
s-3255,ssd25,,3255,*3255,WD Blue SA510,500GB,internal,cache,,yes
s-9545,ssd25,,9545,*9545,SATA SSD,223.6GB,internal,fastservices,,yes
s-768C,ssd25,,768C,*768C,Crucial BX500,480GB,internal,pool,,yes
s-8162,ssd25,,8162,*8162,Crucial BX500,480GB,internal,pool,,yes
s-3100,ssd25,,3100,*3100,Crucial MX100,512GB,internal,unassigned,,yes
s-5509,ssd25,,5509,*5509,Kingston SH103S3120G,120GB,internal,retiring,,no
m2-140B,m2-nvme,,140B,*140B,Silicon Power UD90 2230,1TB,pcie-adapter,root,,no
```

**All four 12 TB disks are CMR** — the HGST Ultrastar He12 line is conventional
throughout, so none takes the `-smr` marker (`DISK-LABELLING.md` §1). That is a
model-number lookup, not a measurement; it is the safe direction to be wrong in,
since the marker is only ever added, never assumed away. `recording` is empty for
the SSDs and the NVMe, where the field does not apply.

⚠ Worth knowing because **the drawer is not all CMR**: four of the twelve spares
are shingled (`docs/DISK-DRAWER.md`). If one of these array disks ever fails, the
replacement question is not only "is it big enough" — and at 12 TB nothing in the
drawer is, so the answer is currently no on both counts.

---

## 7. Open items

| Item | Source | Blocks |
|---|---|---|
| ~~Which 12TB is parity / parity-2 / disk-1 / disk-2~~ | ~~Unraid Main tab~~ | **Closed 2026-08-07** — see §1 |
| ~~Confirm the encryption inferences in §2~~ | ~~Unraid Main tab~~ | **Closed 2026-08-07** — all confirmed |
| ~~MX100 / `btrfs device remove missing` state~~ | ~~Unraid~~ | **Closed 2026-08-07** — completed; disk unassigned |
| **Enumerate the non-primary cages** | Case open | Six installed disks recorded only as "internal" |
| ~~Port-to-bay mapping for cage A~~ | ~~sysfs from serial~~ | **Closed 2026-10-11** — §3 table |
| ~~`s-3100` actual state after the `/mnt/services` btrfs removal~~ | ~~Unraid, `btrfs filesystem show`~~ | **Closed 2026-08-07** — duplicate of the row above; §1 and §2 both carry the answer (unassigned, NTFS, unmounted) |
| Enumerate the other cages — letters, arrangement, type | Eyes | Bay identifiers and cable labels for six of ten disks |
| Port-to-bay mapping | Measure it — hotswap insertion + sysfs, see §3 | All cable labels |
| Which two onboard ports are 6Gb/s | Board manual or silkscreen | Final disk placement |
| ASM1166 port numbering convention | A decision, if cables run there | Any ASM1166 cable labels |
| Are any PCIe slots open-ended? PSU make/model and spare aux leads | Eyes, case open | Any GPU purchase (§4) |

The first three are readable from the running machine. The rest need the case
open, and the natural moment is whichever service window does the recabling.
