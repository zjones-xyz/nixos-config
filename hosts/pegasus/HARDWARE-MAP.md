# pegasus — hardware map

Disks installed in this machine, its controllers and cabling.

Naming and labelling rules are fleet-wide and live in `docs/DISK-LABELLING.md`.
Unassigned spare disks live in `docs/DISK-DRAWER.md`.

**Scope: platform-independent.** This describes hardware, not configuration. What
NixOS *does* with the one disk it owns is in `hardware-configuration.nix` and the
reference `disko.nix`; the other four disks are invisible to the closure entirely
and would otherwise be recorded nowhere.

⚠ **Created 2026-08-08 from a single `lsblk` reading.** Every disk row below is
sound, because serials and sizes came from the drives' own controllers over
native SATA/NVMe with no USB bridge in the path (`DISK-LABELLING.md` §1). This
file exists because `h-XDAS` is about to take a fleet role, and the convention
says that is the moment to write the row.

**Extended 2026-08-10** with the board, firmware, SATA port map, M.2 topology and
the corrected NIC (§4), plus `h-XDAS`'s health verification (§1) — all read
remotely over SSH; nothing here required anyone at the machine. **Physical bays
(§3) remain unrecorded**, because that one genuinely does need the case open.

Dates are UTC.

---

## 1. Installed disks

**Read from `lsblk -o NAME,SIZE,MODEL,SERIAL,TYPE,FSTYPE,MOUNTPOINT`, 2026-08-08.**

| ID | Device | Size | Full serial | Role | `sdX` | FS | Enc. |
|---|---|---|---|---|---|---|---|
| `m2-0257` | **PNY CS3250 2TB SSD** | 2 TB | `*0257` | **Root** | `nvme0n1` | LUKS → btrfs | **yes** |
| `h-XDAS` | **Toshiba DT01ACA300** | 3 TB | `*XDAS` | unassigned (parachute role never used — see §1a) | `sdb` | btrfs + exfat, **both empty** | **no** |
| `s-636E` | **Samsung SSD 860 QVO 1TB** | 1 TB | `*636E` | **Windows** | `sda` | ntfs (+ESP) | **no** |
| `h-P2NJ` | **WDC WD10EZEX-08WN4A0** | 1 TB | `WD-*P2NJ` | logs + Steam depot — "Spinner" | `sdb`/`sdc` | LUKS → btrfs | **yes** |

`sdd` is **not a disk** and is deliberately absent from this table — see below.

⚠ **`sdX` letters are not stable** across reboots or recabling. Recorded because
they came from the same reading; **map by serial, never by `sdX`.**

**Four-character suffixes are unique within this host** — `XDAS`, `636E`, `P2NJ`,
`0257`. No expansion needed (`DISK-LABELLING.md` §1).

### 1a. `h-XDAS` — the (never-used) parachute disk

🗑 **The parachute role never fired.** galactica's migration went
copy-back-from-`sidepool` instead (`hosts/galactica/DECISIONS.md` §8's banner),
so nothing below happened: no LUKS reformat, no copy. The disk is simply an
empty, untested, ~13-year-old spare. The section stands as written for if a
similar role ever comes up.

**Genuinely empty, confirmed 2026-08-08.** `btrfs filesystem usage` reports
320 KiB used against 2.34 TiB, and the 400 GB exfat partition holds 768 K — both
are formatted-and-never-filled, not "in use". So it is available without anyone
needing to adjudicate what is on it.

| Partition | Size | FS | Used |
|---|---|---|---|
| `sdb1` | **2.34 TiB** | btrfs | 320 KiB |
| `sdb2` | 400 GB | exfat | 768 K |

**Against galactica's measured 2.1 TiB parachute** (`hosts/galactica/DESIGN.md`
§6.3) that is roughly **10% headroom** on `sdb1` alone. It fits. If more margin
is wanted, `sdb2` is empty and reclaimable, taking the disk to ~2.73 TiB — but
that is a repartition on the disk holding the only offline copy of the Protected
tier, so it should happen *before* the copy or not at all.

> ⚠ **It is unencrypted, and that is a downgrade it must not carry into service.**
> Tower's data disks are LUKS; the Protected tier is plaintext on them today only
> behind that encryption. A parachute copy onto a bare btrfs partition would strip
> 2.1 TiB of it back to plaintext-at-rest on a disk in a different room.
>
> This is the same trap `DESIGN.md` §5.5 documents for the SnapRAID parity disk —
> a property that held under the old arrangement and silently does not survive the
> new one. **Reformat `sdb1` as LUKS + btrfs before the copy.** It costs nothing
> now, because the partition is empty, and cannot be fixed cheaply later.

**Recording technology is inferred, not measured.** The DT01ACA300 is Toshiba's
2012-era 7200 rpm desktop line and is conventional; it predates consumer SMR
entirely. That is method 1 of the two in `DISK-LABELLING.md` §1 — a model-number
lookup — so it means "not on any SMR list I checked", not "measured".

### ✅ Health-verified 2026-08-10 — passive attributes *and* a full surface scan

**Both readings passed.** They are recorded separately because they are not the
same kind of evidence, and the difference is the whole point.

**Passive attributes** (`smartctl -a`, 14:39 PDT). Overall `PASSED`, no errors
logged, link negotiated at full SATA 6.0 Gb/s:

| Attribute | Raw |
|---|---|
| `Power_On_Hours` | **26,571** |
| `Reallocated_Sector_Ct` | 0 |
| `Current_Pending_Sector` | 0 |
| `UDMA_CRC_Error_Count` | 0 |
| `Offline_Uncorrectable` | 0 |
| `Seek_Error_Rate` / `Spin_Retry_Count` | 0 / 0 |

⭐ **The age was misleading.** 26,571 hours is ~3.0 years of *spinning*, not the
~13 years of calendar age the model implies. Start/stop 1829 and load cycles 2002
are trivially low. It has spent most of its life powered off.

⚠ **But those numbers were nearly meaningless on their own**, and this is the
trap worth naming: SMART's passive counters only reflect sectors the drive has
actually *touched*. `h-XDAS` holds 320 KiB on a 2.34 TiB filesystem (§1) — almost
none of that platter had been read in years. Zero reallocations was therefore
equally consistent with "healthy" and with "nobody has looked". For a disk whose
entire job is *being readable after everything else has gone wrong*, that is not
a distinction to leave open.

**Extended surface scan** (`smartctl -t long`, 366 min, completed 20:47 PDT):

```
Num  Test_Description   Status                   Remaining  LifeTime(hours)  LBA_of_first_error
# 1  Extended offline   Completed without error        00%            26577  -
```

**All 3 TB read end to end, no error, no first-error LBA.** `LifeTime 26577`
against the 26,571 at start confirms the full ~6 h run rather than an early exit.
That converts "no bad sectors recorded" into "the whole surface was read", which
is the claim the parachute role actually needs.

⟨Method note for future disks: run the long test *before* trusting a disk that
has been sitting idle. The passive read costs seconds and tells you little; the
scan costs 6 unattended hours and is the one that counts.⟩

**Re-reading it later.** `smartmontools` entered this host's closure in #44
(merged 2026-08-09) along with `smartd`, so once pegasus is rebuilt `smartctl` is
on `$PATH`. ⚠ **Merged is not deployed** — the running system dates from 2026-08-07
and predates that merge, which is why both readings above used the one-off form:

```sh
sudo nix shell nixpkgs#smartmontools -c smartctl -a /dev/sdb
sudo nix shell nixpkgs#smartmontools -c smartctl -l selftest /dev/sdb
```

⚠ **512e geometry** — 512-byte logical, 4096-byte physical. Align partitions to
4K when `sdb1` is reformatted as LUKS (§7).

### The other three

**`s-636E` carries a Windows installation** — a 100 MB vfat ESP, a 16 MB Microsoft
reserved partition, a 930.9 GB NTFS volume and a 505 MB recovery partition. That
is the standard Win10/11 layout, so this executes the "Windows → its own SATA SSD"
decision locked 2026-07-03 (`DECISIONS.md`). ⟨Inferred from the partition table;
nobody has booted it to confirm.⟩

⚠ It is a **QLC** drive. Fine for an occasional-use OS, poor for sustained writes
once the SLC cache is exhausted — worth knowing before it is ever considered for
a storage role.

**`h-P2NJ`** ("Spinner") was a Windows game disk until 2026-08-31, when it was
wiped to whole-disk LUKS2 (no partition table) → btrfs, label `spinner`
(LUKS UUID `c0396944-…`). It now holds the `@logs` subvolume mounted at
`/var/log` and `@steam` at `/mnt/spinner/steam`, unlocked at boot by a keyfile
on the root (`hosts/pegasus/spinner.nix`; `DECISIONS.md` "Spinner"). It is a
**WD Blue WD10EZEX**, CMR by the same model-lookup method as above. Note
`docs/DISK-DRAWER.md` holds `h-NYXN`, a WD10EZEX of a *different* revision
(`-00BN5A0` against this one's `-08WN4A0`); they are separate drives and the
suffixes do not collide.

### Not a disk, but on the bus

**`sdd` (111.6 GB, exfat) is the NanoKVM's emulated mass-storage device** —
owner-confirmed 2026-08-08. It is the IP-KVM's virtual-media surface, the thing
you attach an ISO to in order to boot pegasus from it remotely. The capacity is
the NanoKVM's own storage, not a disk belonging to this machine.

**It takes no identifier and no label**, for the same reason galactica's Unraid
licence flash does not: an inventory of *disks the fleet owns* should not carry a
peripheral that merely presents as one. It appears here so the next person reading
`lsblk` does not have to work out what it is — which is precisely the job this
file exists to do.

> ⚠ **`0123456789ABCDEF` is not the `wtf?` case**, and reading it as one would be
> a mistake worth naming. `DISK-LABELLING.md` §1 treats a generic serial as a
> *trust* marker — a device that misreports its identity invites the question of
> what else it misreports. That reasoning applies to a drive claiming to be
> something it is not. **An emulated device has no identity to report**, so a
> placeholder is the honest output, not a red flag. The `f3probe` capacity check
> the convention calls for is meaningless against virtual media.
>
> The general lesson: `wtf?` is for a device that *should* have a serial and does
> not. Establish what a device is before applying it.

⚠ **Removed for good, 2026-09-08 — `sdd` no longer appears at all.** It came out
on 2026-08-18 to rule it out while diagnosing the DP KVM fault (§8) and is not
going back: the third monitor now occupies `HDMI-A-1`, the 4070's only HDMI
output, and the NanoKVM is an HDMI capture device. The description above is kept
because an `lsblk` capture predating this date will still show `sdd`, and the
next reader should not have to work out what it was.

**What that costs, stated plainly.** `DECISIONS.md` records that xrdp was added
partly to replace the physical IP-KVM, and is explicit that BIOS/UEFI screens,
the boot-loader menu and kernel panics are out of scope for any software remote
desktop. This host now has **no out-of-band console at all** — recovering a
failed boot or reading a panic means being physically at the machine. That was
a documented reason not to reclaim this hardware, and the decision to drop it
anyway is recorded in `DECISIONS.md`. `boot.kernel.sysctl."kernel.panic" = 600`
(`configuration.nix`) is now the only concession to reading a panic screen: ten
minutes to walk over before it reboots.

---

## 2. Encryption

**The root NVMe and Spinner (`h-P2NJ`) are encrypted.** `m2-0257` carries a 1 GB vfat ESP and a LUKS2
container holding btrfs subvolumes `@`, `@home`, `@nix`, `@snapshots`, `@games`
(`hardware-configuration.nix`; LUKS UUID `be8611f1-…`, ESP `FCCA-8FEB`).
`allowDiscards` is on, matching `disko.nix`, so `fstrim` passes through.

Spinner is LUKS2 → btrfs, unlocked after root by a keyfile in `/etc/secrets`.
**Everything else is plaintext** — the Windows NTFS volumes, the exfat partition
on `h-XDAS` and its btrfs. For the Windows and data disks that is expected and
outside this fleet's control. For `h-XDAS` it is a live problem the moment it
takes the parachute role; see §1.

LUKS unlock is available pre-boot over SSH (`boot.initrd.network.ssh`, added
2026-07-11), so a headless unlock does not require walking over.

---

## 3. Cages and bays

⟨Unenumerated.⟩ pegasus is a desktop tower with no hotswap cage on record, so the
per-cage bay namespacing in `DISK-LABELLING.md` §3 may not be warranted here at
all — a decision to take with the case open, not from a `lsblk` reading.

Three 3.5"/2.5" SATA devices plus the NVMe is a small enough set that "the 3 TB
spinner" is unambiguous in conversation. **Bay identifiers earn their place when
there are enough disks to confuse**, and it is not obvious this host clears that
bar. Revisit if it does.

---

## 4. Controllers and ports

**Read 2026-08-10** from `dmidecode -t baseboard -t bios`, `lspci -nn` and
`/dev/disk/by-path`, over SSH — no case opening was needed. This closes what §7
listed as *"Board model, SATA port mapping"*.

### The board

**MSI MAG B550 TOMAHAWK MAX WIFI (MS-7C91)**, board rev 1.0.
**B550 chipset**, socket AM4 — consistent with the `kvm-amd` / AMD-microcode
wiring in `hardware-configuration.nix`.

| | |
|---|---|
| Firmware | American Megatrends, **version 2.50, dated 2023-07-03** |
| ROM | 32 MiB, socketed; UEFI, upgradeable |
| Onboard audio | Realtek ALC1200 @ `0000:2d:00.4` |

⚠ **The firmware is not current** — 2.50 is from mid-2023 and MSI has shipped
later AGESA builds for this board. Nothing on this host is known to need them;
recorded so a future session comparing against a fix list starts from the right
baseline rather than assuming latest.

### Storage ports

All three SATA devices hang off the B550 chipset controller at `0000:02:00.1`.
**Mapped by serial via `/dev/disk/by-path`, 2026-08-10:**

| Port | `sdX` | Disk | Role |
|---|---|---|---|
| `ata-1` | `sda` | `s-636E` — Samsung 860 QVO | Windows |
| `ata-2` | `sdc` | `h-P2NJ` — WDC WD10EZEX | data ("Spinner") |
| `ata-3` | `sdb` | `h-XDAS` — Toshiba DT01ACA300 | parachute (earmarked) |

⚠ **`sdX` is still not stable** (§1) — this table is anchored on the port, and
the disk column is the serial-backed ID. Re-read `by-path` after any recabling.

**The root NVMe `m2-0257` is at `0000:01:00.0`** — a low bus number, i.e. the
**CPU-attached M.2 slot**, PCIe 4.0 x4 on B550.

**The free M.2 slot is therefore the chipset-attached one** — the second slot on
this board runs **PCIe 3.0 x4**, not 4.0. This supersedes the earlier
"most AM4 boards have two, so this is very likely the only spare", which was an
inference; two slots is now the board's own spec. The slot was vacated 2026-07-11
when the CachyOS drive was pulled (`DECISIONS.md`).

⚠ **It is the slower slot, and that is new information for a decision already
taken.** The Windows-on-SATA choice was made partly on the belief that both M.2
slots were occupied — a premise `DECISIONS.md` flags as not revisited. Anyone
revisiting it should know the spare is PCIe 3.0, and should check the board manual
for SATA-port sharing before populating it: on many B550 designs the chipset M.2
disables SATA ports when occupied, which here would mean evicting a disk.
⟨Sharing behaviour unverified — the manual settles it.⟩

### Network

**Realtek RTL8125 — 2.5 GbE** `[10ec:8125]` rev 05, at `0000:2a:00.0` → `enp42s0`,
driver `r8169`. In `boot.initrd.availableKernelModules` because initrd SSH needs
it. One wired NIC, no bond.

**Onboard WiFi is present**: MediaTek MT7921K (RZ608) Wi-Fi 6E at `0000:29:00.0`.
It enumerates but nothing in the closure configures it, and no `wlp*` interface is
on record. Noted for inventory completeness — it is a radio on a host otherwise
reached over the tailnet.

> ⚠ **Do not trust this board's DMI onboard-device strings.** `dmidecode -t 41`
> reports `RTL8111E Giga LAN` at `0000:29:00.0` — **wrong on both counts**. That
> address is the *WiFi* card, and the Ethernet part is an RTL8125 (2.5 GbE), not
> an RTL8111E (1 GbE). MSI appears to have carried a stale reference designation
> forward from a template BIOS. `lspci -nn` is the authority; DMI is not.
>
> `r8169` does not disambiguate either — that driver binds RTL8125 and RTL8111
> alike, so the driver name recorded in `DECISIONS.md` was never evidence of link
> speed. This is a general trap: a Realtek NIC on `r8169` can be anything from
> 100 Mb to 2.5 Gb.

⚠ **The 2.5 GbE figure is the *controller*, not the negotiated link.** A 2.5 GbE
NIC in a gigabit switch runs at 1000. `ethtool` is **not in this host's closure**,
so read it from sysfs, which needs no package:

```sh
cat /sys/class/net/enp42s0/speed
```

⟨Negotiated speed still unread as of 2026-08-10.⟩ See §7 — it sets the parachute
copy time.

---

## 5. Label strings

### Caddy labels — not yet printed

```
h-XDAS
s-636E
h-P2NJ
```

`m2-0257` takes no physical label (`DISK-LABELLING.md` §2 — M.2 cards). The
NanoKVM's emulated device takes none because it is not a disk (§1).

⚠ **Print `h-XDAS` before it leaves the desk**, not after. It is the one disk here
about to acquire a role that a future session will need to find by name.

### Cable and bay labels

**§4 is no longer the blocker** — there is now a port map, so SATA cables can be
labelled at the board end:

```
ata-1 → s-636E
ata-2 → h-P2NJ
ata-3 → sdb / h-XDAS
```

⚠ **`ata-N` is the kernel's port numbering, not silkscreen.** It is stable across
reboots (unlike `sdX`), which is what makes it labellable, but it does not
necessarily match the `SATA1`–`SATA6` printed on the board. Reconcile with the
silkscreen before printing, with the case open — otherwise the label points at a
port the next person cannot find.

Bay labels remain blocked on §3, which is a decision rather than a reading.

---

## 6. Machine-readable inventory

```csv
id,form,recording,serial_suffix,serial_full,model,size,location,role,colour,physical_label
m2-0257,m2-nvme,,0257,*0257,PNY CS3250 2TB SSD,2TB,m2-slot,root,,no
h-XDAS,hdd35,cmr,XDAS,*XDAS,TOSHIBA DT01ACA300,3TB,internal,parachute-earmarked,,yes
s-636E,ssd25,,636E,*636E,Samsung SSD 860 QVO 1TB,1TB,internal,windows,,yes
h-P2NJ,hdd35,cmr,P2NJ,WD-*P2NJ,WDC WD10EZEX-08WN4A0,1TB,internal,data,,yes
```

Both `cmr` values are **model-number lookups, not measurements**
(`DISK-LABELLING.md` §1, method 1). Neither drive is close to a documented SMR
line, but the column records how it was established rather than presenting
inference as fact. `recording` is empty where it does not apply.

**The NanoKVM's `sdd` is deliberately absent.** It is a peripheral that presents
as a disk, not a disk (§1), and putting it here would mean every consumer of this
inventory has to learn to filter it back out.

---

## 7. Open items

| Item | Source | Blocks |
|---|---|---|
| ⚠ **LUKS `sdb1` before any copy** | A decision, then `cryptsetup` | Protected-tier data leaving Tower unencrypted |
| **Reclaim `sdb2`?** | A decision | Only if 10% headroom is judged too thin |
| **NIC *negotiated* link speed** | `cat /sys/class/net/enp42s0/speed` (§4) | Parachute copy-time estimate |
| **Where is the pulled CachyOS NVMe?** | Ask | It is in neither this file nor `docs/DISK-DRAWER.md` |
| Contents of `h-P2NJ` ("Spinner") | Mount and look | Whether it is a third reusable disk |
| M.2/SATA port sharing on the free slot | Board manual | Whether populating it evicts a disk (§4) |
| SATA silkscreen ↔ `ata-N` reconciliation | Case open | Printing cable labels (§5) |
| Whether bay identifiers are warranted at all | A decision | §3 |
| ⚠ **DP KVM: cable-run length vs. link training** | Dissecting the 10 ft GPU→KVM run (§8) | Reintroducing the KVM for either monitor |

⛔ **Dropped 2026-09-08, not resolved:** *Reconnect the NanoKVM.* The third
monitor took `HDMI-A-1`, the only HDMI output this host has, so there is nowhere
to put it. Listed here rather than deleted because it leaves a real gap — no
out-of-band console — that a future session should meet as a known decision
rather than an oversight. See §1 and `DECISIONS.md`.

✅ **Closed 2026-08-10:** *SMART health on `h-XDAS`* — passive attributes clean
**and** a full 366-minute extended surface scan completed without error (§1). The
disk is cleared for the parachute role on health grounds. ⚠ **`sdb1` is still
plaintext**, which is now the only thing standing between it and service.

✅ **Closed 2026-08-10:** *Board model and SATA port mapping* — read over SSH via
`dmidecode`/`lspci`/`by-path`, no case opening needed. §4 now carries the board,
firmware version, port map and M.2 topology.

✅ **Closed 2026-08-10:** *NIC part and generation* — RTL8125, **2.5 GbE**, not the
1 GbE the DMI table claims. The remaining question is only what it negotiates,
which is why the row above survives in narrowed form.

✅ **Closed 2026-08-09:** *`smartmontools` absent from the closure* — fixed fleet-wide
in #44, which also enables `smartd` on this host. Takes effect on the next rebuild.

⚠ **`ethtool` is absent from this host's closure**, and two documents used to
direct a future session to run it. Both now use the sysfs read instead. This is
the same shape as the `smartmontools` gap #44 closed — a doc naming a tool the
host does not have. Adding `ethtool` fleet-wide is a reasonable follow-up, but it
is a `.nix` change and therefore a PR, so it has deliberately not been bundled
into this documentation commit.

The first two gate the parachute and are worth doing in that order — there is no
point encrypting a disk that is about to fail its health check.

⚠ **The pulled CachyOS NVMe is a genuine inventory gap.** It was removed from this
machine on 2026-07-11 and belongs either in a host map or in `docs/DISK-DRAWER.md`;
it is in neither, which means the fleet has lost track of a working NVMe. One
question to the owner closes it.

---

## 8. Displays, the GPU's outputs, and the KVM

**No integrated graphics.** `lspci -nnk`, 2026-08-18, shows exactly one display
controller on this host:

```
2b:00.0 VGA compatible controller [0300]: NVIDIA Corporation AD104 [GeForce RTX 4070] [10de:2786] (rev a1)
	Kernel driver in use: nvidia
```

This is an AM4 socket with no APU installed (§4 already has the board as a plain
B550 desktop chipset, not an APU platform) — the 4070 is the *only* possible
source of a display signal on this machine. ⟨Whether this board's rear I/O
carries its own DP/HDMI headers at all was never checked — moot either way,
since nothing would be driving them. Flagging so a future session doesn't
spend time chasing a "motherboard video port" that was never confirmed to
exist and couldn't do anything if it did.⟩

The 4070 itself exposes four outputs: `DP-1`, `DP-2`, `DP-3`, `HDMI-A-1`
(`/sys/class/drm/card1-*`) — the standard Ada desktop-card layout, 3×DP 1.4a +
1×HDMI 2.1.

### Usable VRAM is ~11.87 GiB, not the nameplate 12

`nvidia-smi` reports `12282 MiB` total, but `memory.used + memory.free` only
ever sums to about **11,874 MiB** — roughly 400 MiB is driver/firmware
reserved and never allocatable. Sampled every few seconds across a ~40-minute
load on 2026-10-08; the gap held at every sample, so it is a fixed reserve
rather than transient.

This is the real budget for anything sized against "12 GB of VRAM", the
models in `modules/nixos/ollama.nix` included — something picked against the
nameplate figure has ~400 MiB less room than it thinks.

⚠ **Exhaustion logs an `*ERROR*`, not an Xid.** Filling the card shows up as

```
[drm:nv_drm_gem_alloc_nvkms_memory_ioctl [nvidia_drm]] *ERROR* [nvidia-drm]
[GPU ID 0x00002b00] Failed to allocate NVKMS memory for GEM object
```

and, once the driver spills to host memory, `NV_ERR_NO_MEMORY` from
`system_mem.c` followed by `dmaAllocMapping_GM107: can't update VA space`.
**No Xid is logged** — the GPU never faulted, an allocation just failed — so
grepping only for `Xid` reads as a clean log while the card is actually full.
Observed 2026-10-08 when a game's working set crossed the ceiling: the screen
stopped updating while audio and controller input carried on, because the
render path could not get a buffer while nothing else needed one. The failure
shape and the game-side resolution are in `MANUAL-STEPS.md` §21.

### Current displays

Two identical-resolution, differently-sized 4K panels, both `3840x2160`,
confirmed via `niri msg outputs` (EDID-sourced make/model/serial — see
`hosts/pegasus/niri-settings.nix` for the declarative layout, added the same
day):

| Panel | Model | Serial | Size | Active area | PPI | Native mode |
|---|---|---|---|---|---|---|
| LG UltraFine Ergo | **32UN880-B** | `*X460` | 31.5″ | 697 × 392 mm | **140** | `3840x2160@59.997` (preferred) |
| Dell | **S2721QS** | `*9513` | 27″ | 598 × 336 mm | **163** | `3840x2160@59.997` (preferred) |

⚠ **The LG's EDID does not carry its model number.** It reports only
`LG Electronics LG HDR 4K` — a generic string LG's GoldStar (`GSM`) vendor
code reuses across several unrelated models, so `niri msg outputs` cannot
identify this panel. `32UN880-B` came from the owner reading the unit itself,
2026-09-07, and is recorded here because there is no way to recover it from
the running system. It is the USB-C variant (60 W PD), 60 Hz, IPS.

**PPI is computed, not measured** — from the diagonal and pixel grid, assuming
square pixels: 31.5″ 16:9 at 3840×2160 → 139.9, and 27″ at the same resolution
→ 163.2. The LG's figure cross-checks against the 700 × 400 mm its EDID
reports, which agrees within EDID's centimetre rounding. The ~17% density gap
is why `niri-settings.nix` scales both at 1.25 rather than matching either
panel exactly — see that file, and `DECISIONS.md`.

Both are wired **directly to the GPU** as of 2026-08-18, bypassing a
DisplayPort KVM switch that had been in the LG's path. Which two of `DP-1`/
`DP-2`/`DP-3` each currently occupies is not recorded here on purpose — see
§1's warning about `sdX` for the same reasoning applied to connectors: it
tracks whatever port a cable happens to be in today, not a durable fact about
the machine. `niri-settings.nix` keys on the serials above rather than the
connector name for exactly this reason.

### The KVM: symptom, diagnosis, and where it stands

**Symptom, 2026-08-18:** with the LG routed through the KVM, the working head
capped at `3840x2160@30` instead of its preferred `@59.997`, and a second
monitor added to the KVM's other output never came up at all —
`/sys/class/drm/card1-*/status` reported it `disconnected`, agreeing with
`niri msg outputs` seeing only one screen.

**Ruled out before blaming the cable:** compositor and shell were checked
first, not last, since a display "not appearing" is at least as often a niri/
DMS state problem as a wiring one. Neither was — `niri msg outputs` and
`journalctl --user -u dms.service` both showed correct behaviour throughout
(DMS's `ShellCore` even recovered its bar surfaces cleanly on a screen
reconnect: `Surface recovery triggered by: screen-reconnect`). `/sys/class/
drm/.../status` reading `disconnected` is a kernel statement about the
physical link — no amount of compositor or shell configuration produces that
reading; only the absence of the link does.

**Isolated to the KVM path, not the monitor or the ports:** moving the same
monitor and the same cable straight into the GPU (bypassing the KVM entirely)
produced a clean `3840x2160@59.997` immediately, on a connector that had read
`disconnected` seconds earlier through the switch.

**Root cause, narrowed but not yet confirmed:** the GPU→KVM run measures
**10 feet (~3 m)** of passive DisplayPort. Passive DP is reliably good for
roughly 2 m at the link rate 4K60 8-bit needs (HBR2×4, ≈17.3 Gb/s of payload
against a ≈12.8 Gb/s requirement) — a KVM is not a repeater, so its own
internal mux and the extra pair of connector transitions add to that budget
rather than resetting it, and the monitor-side cable segment is *also* part
of the same electrical channel. A channel this length training down to 4K30
(consistent with falling back to HBR×4 or HBR2×2, both of which land at
almost exactly the 4K30 payload) fits. A degraded AUX channel — the sideband
that carries EDID and link training, and which degrades on a long run the
same way the main lanes do — would explain the second head never being read
at all, independent of bandwidth.

⚠ **Not yet confirmed which segment is at fault**, and possibly moot: the run
may not be one continuous cable — Zoe's plan is to physically open up the run
and check, since a passive coupler joining two shorter cables mid-run would
be an additional lossy, unpowered connector pair on top of the length itself,
and would need replacing as a unit rather than patched at one end.

**Current state: the KVM is out of the signal path entirely.** Both monitors
are direct-to-GPU. Reintroducing it — for this pair of monitors, or for the
Mac/future-work-laptop sharing setup under discussion (see `DECISIONS.md`) —
is blocked on the cable-run finding above, not on replacing the switch itself;
nothing here vindicates or condemns the KVM's own quality, since it has never
yet been tested within a channel length it could plausibly carry.
