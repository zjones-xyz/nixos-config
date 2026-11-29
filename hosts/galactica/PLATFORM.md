# Tower — platform notes (Supermicro X9SCM-F, Xeon E3-1230 v2)

What this machine *is*, as opposed to what is being installed on it. Everything
here is true whether the box runs Unraid, NixOS, or a live USB — BIOS behaviour,
BMC access, controller firmware, and the bus speeds that bound what any of it
can move.

It is split out from the deployment runbook deliberately. The runbook gets
rewritten every time the plan changes; these facts were expensive to learn and
should not be rewritten with it. Several of them cost hours.

> **Dates in this document are UTC**, matching the git commit timestamps. The
> fleet operates in US Pacific, so an entry stamped with a given date may refer
> to work done the previous evening locally.

### Companion documents

| File | Answers |
|---|---|
| **`PLATFORM.md`** (this) | *What the machine does.* BIOS quirks, BMC access, controller firmware, bus speeds, and how to tell which of them is the limit. |
| **`HARDWARE-MAP.md`** | *What is plugged into what.* Disks, cages, controllers, ports, and the label strings for each. |
| **`DESIGN.md`** | *What was built and why.* The case against staying on Unraid. Its SnapRAID/mergerfs storage half is superseded (the array is ZFS RAIDZ1) and archived in `ARCHIVE-DESIGN-snapraid.md`. |
| **`DECISIONS.md`** | *Why it is this way.* Decision → alternatives → rationale, plus what is still open. |

Fleet-wide disk naming and labelling conventions live in `docs/DISK-LABELLING.md`;
unassigned disks in `docs/DISK-DRAWER.md`.

---

## 1. The ASMedia disappearing act — read this before touching the BIOS

> ⚠ **Scope corrected 2026-08-09.** This section was titled "the ASM1166
> disappearing act" and written as a fact about that one card. **It is a fact
> about the board, and it takes every ASMedia add-in card with it** — measured,
> see below. The old title was actively misleading: it implied swapping the
> ASM1166 out would remove the problem.

ASMedia add-in cards are **completely invisible** — no POST banner, absent from
`lspci` entirely — unless **both** of these are set under
*Advanced → Integrated IO Configuration*:

| Setting | Value |
|---|---|
| `PCI Express Port - Gen X` | **`Gen3`** — the point is that it is *explicit*. Anything but `Auto` |
| `Detect Non-Compliance Device` | **Enabled** |

### What was measured, 2026-08-09

Same machine, one boot session, nothing physically moved, `Detect Non-Compliance
Device` **Enabled throughout**, LSI option ROM disabled. The only variable was
`PCI Express Port - Gen X`:

| `Gen X` | `lspci -nn -d 1b21:` |
|---|---|
| `Auto` | `04:00.0` ASM1064 **only** |
| `Gen2` | ASM1166 `01:00.0`, ASM1042 `03:00.0`, ASM1064 `04:00.0` |
| **`Gen3`** | **all three, and the ASM1166 links at `8GT/s x2`** |

**Two cards vanish at `Auto`, not one** — the ASM1166 *and* the ASM1042 USB3
controller. Only the ASM1064, which hangs off a PCH port rather than a CPU one,
survives either way.

⚠ **`Auto` is the fault. The generation is not.** The long-standing explanation
was "the slot is Gen3-capable and the card cannot train at Gen3" — and it is
wrong twice over:

- **The ASM1166 trains at Gen3 happily** when told to explicitly, at full width
  and with no downgrade marker (§6e).
- **The ASM1042 has no Gen3 to fail at.** Its root port `00:06.0` reports
  `LnkCap: Speed 5GT/s`, so Gen2 is that port's hardware ceiling and nothing ever
  asked it to train higher. It disappears at `Auto` anyway.

So whatever this setting does to the root complex, it is **not** link-speed
negotiation, and "Gen2" was never the operative value — *explicitness* was.
⟨Mechanism unexplained; the table is the reliable part.⟩

**Prefer `Gen3`**, since it is no less explicit and costs nothing: at `Gen2` the
ASM1166 is held to ~1.0 GB/s and a future NVMe root to ~2 GB/s, both of which
double at `Gen3` (§6e). The LSI is a Gen2 part and is unaffected either way.

⚠ **`Detect Non-Compliance Device` was never isolated.** It was `Enabled` in all
three runs, so these results show an explicit `Gen X` is *necessary* and say
nothing at all about whether the second setting is. Do not read the table as
evidence it is redundant.

**A CMOS clear or a dead coin-cell resets both settings and makes the cards
vanish.** It looks exactly like hardware failure — check this before suspecting a
card, the cables, or the drives. This board is from 2011; §5 covers the coin
cell, which was replaced 2026-08-09 and whose `VBAT` now reads a healthy 3.20 V.

**How bad that is depends on what the cards are carrying at the time.** As of
2026-08-09 the array is on onboard SATA and the ASM1166 holds nothing, so the
fault presents merely as cards missing from `lspci`. Two ways that gets worse:

- **Once disks move onto the ASM1166**, the same fault presents as *the array
  disappeared and the controller looks dead* — a much worse thing to be
  diagnosing at 3am. Do not treat "the array is fine" as evidence the BIOS
  settings survived; today it is evidence of nothing, because the array does not
  depend on them.
- **The ASM1042 going with it takes all USB3** — the C204 is EHCI-only
  (`DESIGN.md` §5.5), so that card is the machine's only USB 3.0 host. A CMOS
  clear silently demotes every USB3 port to USB2, which is the kind of fault that
  gets blamed on a cable for a week.

---

## 2. Driving the box remotely

**FreeIPMI, not ipmitool** — this BMC needs FreeIPMI's quirks handling. Run
these from a machine that is *not* Tower; both serenity and pegasus carry the
package, deliberately, so neither one being down blocks recovering the other.

```sh
ipmiconsole -h 192.168.8.191 -u ADMIN -P              # serial-over-LAN console
ipmipower   -h 192.168.8.191 -u ADMIN -P --stat       # --off / --reset also
```

⚠ **SOL confirmed non-functional, 2026-08-31 — root cause still open.** Tested
during the `galactica-live-iso` boot test: BIOS's `SOL → Console Redirection`
was `Enabled` at 115200-8-N-1 with `Redirection After BIOS POST: Always
Enable`, and the NixOS side had a matching `console=ttyS1,115200n8` kernel
parameter (`homelab.serialConsole.device`, `modules/nixos/serial-console.nix`)
— but SOL showed **nothing at all**, not even during POST, before any OS code
ran. Writing directly to `/dev/ttyS0`, `/dev/ttyS1`, and `/dev/ttyS2` from a
booted shell produced no output on SOL either, and a fresh `ipmiconsole`
session didn't help. Since the blackout starts before POST, this rules out
the OS/kernel config as the cause (already confirmed correct) — the fault is
somewhere below that, most likely the BMC itself (stuck SOL payload, a
firmware quirk given this BMC's already-documented FreeIPMI-specific
handling above). **Not yet root-caused** — SSH stayed reliable throughout, so
this didn't block testing, but don't rely on SOL to catch a POST hang (§7b's
warning about the LSI's option ROM) until this is actually fixed.

Three argument-parsing traps, each of which reads as a broken BMC:

- **`-p` and `-P` collide** in FreeIPMI's parser. Use `-P` alone and let it
  prompt.
- **`ipmi-config` whole-file commits fail** on this BMC. Use minimal
  section-only files.
- **`--section` does not scope `--commit`.** Naming a section does not restrict
  what a commit writes. ⚠ It *does* scope `--checkout` correctly — the trap is
  specific to commit, and treating checkout as equally unsafe costs you the one
  safe way to read current state.

### Rebooting into BIOS remotely — and the tool that does *not* do it

**`ipmi-chassis` has no boot-device option.** Its entire option set is
`--get-chassis-capabilities`, `--get-chassis-status`, `--chassis-control`,
`--chassis-identify`, `--get-system-restart-cause` and
`--get-power-on-hours-counter`. Reaching for it and getting `unrecognized option`
looks like a version mismatch or a BMC quirk; it is neither. The boot override
lives in `ipmi-config` under the `chassis` category:

```sh
# read current state first — -S scopes checkout, per the trap above
ipmi-config -h 192.168.8.191 -u ADMIN -P -g chassis -o -S Chassis_Boot_Flags

# then set the override, then reset as a SEPARATE command
ipmi-config -h 192.168.8.191 -u ADMIN -P -g chassis \
  -c -e "Chassis_Boot_Flags:Boot_Device=BIOS-SETUP"
ipmipower   -h 192.168.8.191 -u ADMIN -P --reset
```

⭐ **Use `-e`, not `-n`, and this is the point of the whole block.** A key-pair
commit writes exactly one key with no file involved, which routes around *both*
`ipmi-config` traps above rather than working within them. It is strictly better
than the "minimal section-only file" advice those traps otherwise leave you with.

**The override is one-shot** — it applies to the next boot only, so it cannot
strand the machine in setup. Values verified against FreeIPMI 1.6.18's binary
rather than recalled: `NO-OVERRIDE`, `PXE`, `HARD-DRIVE`, `HARD-DRIVE-SAFE-MODE`,
`DIAGNOSTIC-PARTITION`, `CD-DVD`, `BIOS-SETUP`, `FLOPPY`, `PRIMARY-REMOTE-MEDIA`,
`REMOTE-CD-DVD`, `REMOTE-FLOPPY`, `REMOTE-HARD-DRIVE`. `HARD-DRIVE` is the one
§11's boot-order fallback needs.

⚠ **Keep the reset on its own line, and know what it does.** `ipmipower --reset`
is a hard reset, not a shutdown — on a running Unraid server with the array
mounted that is an unclean shutdown and a parity check on next boot. Pasting it
on the line after a command that might fail means it runs anyway. Confirm the
override took, *then* reset.

`systemctl reboot --firmware-setup` is not an alternative here: Unraid is not
systemd-managed, and until §11 was answered there was no guarantee of efivars to
set the flag in.

The BMC lives at **`192.168.8.191`**, and as of 2026-08-09 also answers to
**`towerbmc.internal`** — an AdGuard rewrite provisioned out-of-band, like every
other `.internal` name in this fleet; nothing in this repo declares it.

⚠ **The commands in this section deliberately keep the raw address.** A BMC is
what you reach when the machine is unreachable, and DNS is perfectly capable of
being the broken part — AdGuard is itself a service on this network. A recovery
document that only works when name resolution works is a recovery document with a
dependency it cannot afford. Use `towerbmc.internal` interactively (the
`ipmi-tower-*` shell aliases do); keep the address here.

Serial-over-LAN is on **COM2 (`ttyS1`) at
115200** by convention on Supermicro X9 boards — but the BIOS setting under
*Advanced → Serial Port Console Redirection* is authoritative, and a mismatch
gives you a blank IPMI console indistinguishable from a hung machine. Read it
out of BIOS rather than assuming.

`modules/nixos/serial-console.nix` exists to make that value a single overridable
option rather than a hardcoded `boot.kernelParams` entry, for exactly this
reason.

### Storing the password — and why FreeIPMI's own default cannot work here

`-P` prompting every time gets old, and `-p SECRET` is worse than it looks: it
puts the password in the process list. FreeIPMI's answer is a config file —
`freeipmi.conf(5)` says in as many words that it exists to keep "usernames,
passwords, and other sensitive information from the `ps(1)` command". Format is
two lines:

```
username ADMIN
password …
```

⚠ **But the default location is unusable under Nix, so it must be passed
explicitly with `--config-file`.** The only paths compiled into the binary are
store-resident:

```
/nix/store/…-freeipmi-1.6.18/etc/freeipmi//freeipmi.conf     -r--r--r--
```

Read-only by construction. **And there is no `~/.freeipmi.conf` fallback** —
checked against the 1.6.18 binary, which contains no home-directory string at
all. So the advice every guide gives, "drop your credentials in the default
config file", cannot work on this fleet, and failing to notice that costs a
confusing half hour: the file you created is simply never read, and the tool
prompts as though it were not there.

`scripts/ipmi-remote.sh` is the fleet's answer. It tries 1Password first
(materialising a `0600` file for the life of the command and removing it on
exit), then `$IPMI_REMOTE_CONFIG` or `~/.config/freeipmi/<host>.conf`, then falls
back to prompting — and passes `--config-file` in every case.

⚠ Whichever route, **never combine it with `-p`** — see the parser collision
above.

## 3. The BMC's clock cannot be set — measured 2026-08-09, not merely unset

Every SEL entry was timestamped `Feb-07-2106 02:29:xx` — the 32-bit `time_t`
rollover, i.e. uninitialised. `Last Power Event` reads `unknown`.

**So the SEL carries no usable timeline.** For any before/after comparison, use
event *IDs*, which are sequential, and ignore the timestamps entirely. This is
also the reason not to treat any BMC power-bookkeeping field as evidence of
anything — see §4.

> ⚠ **Corrected 2026-08-09.** An earlier revision of this section said *"it is one
> command to fix, and nobody had written down which one"* and gave
> `bmc-device --set-sel-time=now`. That was written from the tool's help text
> rather than from a run against this BMC. **It does not work here.** Everything
> below was measured.

### What this BMC actually does

| Command | Result |
|---|---|
| `--get-sel-time` | works |
| `--set-sel-time=now` | accepted with no error, **silently ignored** |
| `--set-sel-time="MM/DD/YYYY - HH:MM:SS"` (absolute UTC) | accepted with no error, **silently ignored** |
| `--get-sel-time-utc-offset` | `privilege level insufficient` |
| `--set-sel-time-utc-offset` | same, at default privilege *and* `-l ADMIN` |

**The clock free-runs at the correct rate.** Two `--get-sel-time` reads taken two
minutes apart returned `12/31/2008 - 20:40:06` and `12/31/2008 - 20:42:06`. This
is not a stopped clock — it ticks correctly from an epoch nothing can move.

⚠ **`privilege level insufficient` is a misleading completion code here**, not a
permissions problem. *Reading* the UTC offset fails identically to writing it, and
a BMC that could report an offset but refuse to set one would be strange. The
feature is absent — 2011-era BMCs commonly reject unimplemented optional IPMI 2.0
commands this way. Do not spend a fourth command discovering that again.

### ⭐ The coin cell backs the BMC's RTC, not just CMOS

**The readout moved from `Feb-07-2106` to `12/31/2008` across the CR2032
replacement (§5).** No IPMI write achieved that, because none of them took. So the
cell that holds CMOS also holds the BMC's clock, and pulling it reset the BMC to a
firmware default epoch.

Worth knowing beyond curiosity: §5's battery is load-bearing for BMC timekeeping
as well as BIOS settings — and it explains why this clock has "never been set" in
any durable sense, since anything ever set would have been lost at the next cell
change regardless.

### What has not been tried

**The BMC's own web UI**, at `https://192.168.8.191` → *Configuration → Date and
Time*, which on Supermicro X9 carries NTP server fields and a timezone selector.
That is the vendor's intended path and does not route through the IPMI command
being ignored. The BIOS also has an **IPMI** tab, visible on the Main tab
screenshot, worth a look while in setup. ⟨Both untested — if either works, this
section gets much shorter.⟩

**Until one of them does, the event-ID rule is permanent rather than pending.**
That is the practically important sentence in this section.

## 4. Power-restore: closed, and it was never a real problem

`ipmi-chassis --get-chassis-status` reports `Power restore policy : Always off`,
which contradicts the BIOS setting `Restore on AC Power Loss = Power On`.

**The contradiction is a reporting artifact.** AC-loss behaviour on this board is
implemented by BIOS via the PCH, and BIOS never writes the IPMI field — it sits
at its power-on default forever. Observed behaviour follows BIOS, and the machine
does autoboot.

⚠ **Do not "fix" it with `--set-power-restore-policy`.** Writing that field has
no upside and can only perturb something that currently works.

This was carried as a blocking prerequisite for a while on the strength of a
second claim — that the machine had once failed to autoboot after a full drain.
Asked directly on 2026-08-07, the only person who could have witnessed that does
not recall it ever happening; the sentence had been carried as fact since the
first commit of the original host directory without ever having been observed.
Most likely the cosmetic "Always off" readout was read as evidence of a behaviour
nobody had seen. **Closed.** If the machine ever does fail to come back after an
outage, reopen it — and record whether the outage was an ordinary cut or a full
drain, because only the latter implicates the cell.

---

## 5. CMOS battery

The board is from 2011. The battery is very likely original. A CR2032 costs
almost nothing. Replace it.

**This is preventive, not diagnostic.** Nothing is currently misbehaving in a way
it would fix (§4). What justifies it is §1: a dead cell wipes the two settings
the ASM1166 needs to be visible at all, and that latent fault gets worse as more
disks move onto that card.

So it does not need a service window of its own — do it in one where the case is
already open, and prefer a window where the §1 settings have to be re-entered and
verified anyway.

✅ **Resolved 2026-08-09 — the sensor reads the cell, and `VBAT` is a usable
signal.** This block previously warned that `VBAT = 3.04 V` was *not* evidence
about the cell: the reading is taken on standby when the cell carries nothing, and
3.04 V is exactly what a 3.3 V standby rail reads through a Schottky drop (`VSB`
reads 3.33 V on the same list). Plausible, and wrong.

**The replacement settled it by moving the number.** With a fresh CR2032 seated,
`ipmi-sensors` reports **`VBAT = 3.20 V`**, against the 3.04 V it had reported for
the original cell. A sensor wired to the standby rail could not have moved, so it
is reading the battery.

Two consequences, and the second is the useful one:

- **3.04 V was a real reading of a worn cell.** A CR2032 sits at ~3.2–3.3 V fresh,
  and 3.04 V open-circuit is a decade of self-discharge showing. The replacement
  was mildly overdue rather than purely preventive — the opposite of what the top
  of this section assumed.
- ⭐ **`VBAT` is worth monitoring.** It tracked a real change, so it is a working
  early warning for exactly the failure this section exists to prevent, and it
  costs nothing to sample. **Baseline for a fresh cell on this board: 3.20 V.**

⚠ **Replacing the battery clears CMOS**, so everything below has to be set again
afterwards:

- [ ] `PCI Express Port - Gen X` = **Gen3** (explicitly, not Auto — §6e's test
      answered this: Gen3 strictly dominates Gen2 on this board)
- [ ] `Detect Non-Compliance Device` = **Enabled**
- [ ] Boot order — the Unraid flash ahead of, or trivially selectable against,
      the NixOS root disk
- [ ] Serial Port Console Redirection — note the unit and baud (§2)
- [ ] `Restore on AC Power Loss` = **Power On**
- [ ] `Power Technology` — and, if it reads `Custom`, C1E and the package
      C-state limit under it. Note them *before* the clear. §13c item 2:
      the difference between C1-only and package C6 idle is 10–20 W on this
      CPU, and nothing in the running system surfaces a silent revert.
- [ ] `Legacy USB Support` / `Port 60/64 Emulation` — note the values. They
      govern whether a USB keyboard works in BIOS setup at all, which is a bad
      thing to discover after a CMOS clear.

**Verify the ASM1166 reappears in `lspci` before going any further.** That is the
check that proves the re-entry took.

---

## 6. ASM1166 firmware — done, and the part nobody documents

**Flashed 2026-08-07** on pegasus: `20 11 05 00 00 00` → `21 11 08 00 00 00`.
The six bytes are a date, `YY MM DD HH MM SS`, so that is 2020-11-05 → 2021-11-08
— the Silverstone ECS06 image, which is community-standard for these cards.

What it buys: **ASPM support** (absent on many stock builds, and its absence
blocks deep C-states on a 24/7 box), **hot-swap** (broken on some stock builds,
`221118-0048-00` specifically), **stability** including "link down" flapping
traceable to firmware, and — the reason it is interesting here — **improved PCIe
link training on older boards**, which is what §6e tests.

**Flashed on pegasus rather than in situ**, for three reasons in order of weight:
a brick then happens on a machine that is not holding the array; this board
barely enumerates the card at all (§1) and flashing where it is marginal adds a
variable to an operation that should be boring; and the one documented "card will
not appear in the flash tool" platform issue is Intel 600-series and newer, which
AM4 pegasus is clear of.

### 6a. Tooling

The mainstream path is `RomUpdWin.exe`, which is Windows-only, and there is no
Windows machine in this fleet. The Linux path is `116xfwdl`, distributed by Radxa
for their hexa-SATA adapter:

```sh
wget https://dl.radxa.com/accessories/m2-to-hexa-sata-adapter/tools/116xfwdl_bin_v1110_x86_64.zip
unzip 116xfwdl_bin_v1110_x86_64.zip
```

That directory holds exactly three files: `116xfwdl_bin_v1000_ARM.zip`,
`116xfwdl_bin_v1110_x86_64.zip`, and `ASM1166_10250005.ROM`. Take the **x86_64**
build — it is also the newer tool (v1.1.1.0 against ARM's v1.0.0.0).

`dl.radxa.com` is **not reachable from an agent session** (the egress proxy
blocks it); the listing above was confirmed from pegasus on 2026-08-07.

⚠ **Radxa's ROM is not the one to use.** `ASM1166_10250005.ROM` sits in the same
directory as the tool and is a *different image* from `11080000.ROM`, the ECS06
firmware. Do not substitute one for the other because they downloaded together.
The ECS06 file ships in the [Silverstone package](https://www.silverstonetek.com/en/product/info/expansion-cards/ECS06/),
with an Internet Archive mirror in Sources below.

**The zip ships the vendor manual** — `ASM116xfwdl_UserManual.pdf`, ASMedia Rev
1.0, 2021-07-13 — and it is the authoritative source for the flags, disagreeing
with every third-party guide. Extract with `pdftotext -layout`; the document
carries a vertical "ASMedia Confidential" watermark that interleaves into the
text stream and makes the output look like garbage. It is not. There is one
operational section, documenting exactly two commands:

```sh
# 1. Show firmware version. Run this FIRST, before flashing anything.
sudo ./116xfwdl -s

# 2. Update firmware. The ROM must be in the same directory as the binary.
sudo ./116xfwdl -u 11080000.ROM
# then REBOOT — the vendor requires it, "to reload binary".
```

⚠ **The flags are lowercase.** Third-party guides say `-S` and `-U`; ASMedia's
own manual says `-s` and `-u`. Both cases were run with no card attached on
2026-08-07 and produced identical output — banner, then `Cannot found device` —
so that test cannot distinguish a parsed flag from an ignored one, and the
uppercase forms have never been confirmed to do anything at all. On a tool whose
only other operation overwrites firmware with no rollback, this is not a coin
worth flipping.

(The manual writes item 2 as `116flash -s`. That is a copy-paste slip in
ASMedia's document; the shipped binary is `116xfwdl`.)

**There is no read-back, backup or verify command.** The manual documents update
and show-version and nothing else — so `-s` after the mandatory reboot is the
*only* verification available, and there is no image to roll back to.

Two findings from exercising the tool on pegasus before the card was installed:

- **It is statically linked** (`ldd` → "not a dynamic executable"), so it runs on
  NixOS as-is — no `steam-run` or FHS wrapper. Worth knowing because a
  vendor-shipped prebuilt binary usually *does* need one, and the failure mode is
  misleading: a dynamic ELF fails with `No such file or directory` naming a file
  that is plainly present, which means the missing loader.
- **With no card attached it prints `Cannot found device`** (sic). That is the
  negative-control baseline. The same line *with* the card installed means
  detection — seating, slot, cables — not the tool.

Two gotchas that come up repeatedly:

- **Unplug every SATA cable from the card before flashing.** Cards reportedly
  fail to appear in the flash tool with drives attached.
- **CSM — try without it, and think before enabling it.** The guides recommending
  CSM are concerned with the card's *legacy option ROM* executing. `116xfwdl`
  talks to the PCI device directly and the card enumerates whether or not its ROM
  runs. ⚠ On many boards — MSI included — the setting is a **toggle between UEFI
  and CSM**, not an additive checkbox, so flipping it makes the flashing machine
  unbootable; every host in this fleet boots UEFI from an ESP. *Confirmed
  unnecessary 2026-08-07:* the flash succeeded on pegasus with CSM untouched and
  the card's option ROM present but disabled.

### 6b. ⚠ Unbind the storage driver before `-u`, or the tool segfaults

**This is not optional and nothing upstream mentions it.** Diagnosed on pegasus
2026-08-07.

`116xfwdl -u` maps the card's BAR0 through `/dev/mem`. While `ahci` is bound it
has claimed that region via `pci_request_regions`, and `CONFIG_IO_STRICT_DEVMEM`
refuses the mapping with `EPERM`. **The tool does not check `mmap`'s return
value**, stores `MAP_FAILED` (`-1`) in a global, dereferences it, and dies:

```
116xfwdl[4364]: segfault at 1b03 ip 0000000000402941 error 4 in 116xfwdl
```

There is no error message. The symptom is a firmware tool crashing on a card
mid-flash, which reads exactly like a brick and is nothing of the sort. **`-s`
keeps working throughout**, because config-space reads take a different,
unrestricted path — so "the card still reports a version but `-u` crashes" is the
signature of this rather than of hardware trouble.

```sh
# Release the BAR. Safe: no drives attached, and a reboot restores it.
echo 0000:04:00.0 | sudo tee /sys/bus/pci/drivers/ahci/unbind

# Unbind also runs pci_disable_device, which clears bus master. Memory Space
# Enable survives, but restore the pre-unbind state so a DMA write cannot fail
# silently — a partial write is the one outcome with no rollback.
sudo setpci -s 04:00.0 COMMAND=0x07          # I/O + Memory + BusMaster
sudo lspci -s 04:00.0 -vv | grep Control:    # want I/O+ Mem+ BusMaster+

sudo ./116xfwdl -u 11080000.ROM
```

Substitute the card's real address; it was `04:00.0` on pegasus. `ahci` rebinds
by itself on the reboot that `-u` requires anyway.

To confirm the diagnosis rather than guess at it, `strace` names the failing call
directly:

```sh
sudo strace -e trace=openat,mmap,ioctl ./116xfwdl -u 11080000.ROM 2>&1 | tail -20
```

If the `EPERM` survives an unbind, the remaining lever is booting with
`iomem=relaxed`, which disables the enforcement globally. That is a rebuild and a
reboot, and it was not needed here.

### 6c. Risks, one of which is worse than it is usually described

⚠ **An unrecognised flash chip does NOT stop the tool.** It is commonly claimed
this "fails safe — will not flash rather than brick". **That is wrong, and was
disproved on 2026-08-07.** This card's chip is not in the tool's table; it
announced so and then erased it anyway:

```
Find a SPI flash ROM ID : A1h, 31h, 11h is not in Supported List!!!
Try to program...
ASM116UpdateSpiFlashRom: Chip Erase status = 0
ASM116UpdateSpiFlashRom: Blank Check status = 0
ASM116UpdateSpiFlashRom: Write Data status = 0
Update SPI flash ROM......PASS!!!
```

It worked — generic SPI commands were compatible, blank check confirmed the erase
reached real silicon, and the card came back on the newer firmware. But **treat
that message as "about to erase an unknown chip", not as a warning that anything
will stop.** There is no prompt and no abort. `A1h` is Fudan Microelectronics,
the sort of budget flash a generic card carries — the common case, not an exotic
one.

**ASPM on a 2011 platform can itself cause instability.** Ivy Bridge plus a
budget controller with newly-enabled power management is exactly the combination
that produces intermittent dropouts.

*Partly de-risked 2026-08-07:* `LnkCtl` read `ASPM Disabled` both before and
after the flash on pegasus, so **ECS06 does not turn ASPM on by itself.** Not
conclusive for this machine — ASPM is negotiated with the root port under host
policy, and both differ here — so re-read `LnkCtl` once the card is back in
Tower. But the flash is not silently arming it.

### 6d. What the flash did and did not change

Measured on pegasus 2026-08-07 in a modern B550 slot — i.e. the card's
*capability*, unconstrained — both before and after:

| | Pre-flash (2020-11-05 fw) | Post-flash (2021-11-08 fw) |
|---|---|---|
| `LnkCap` / `LnkSta` | **8GT/s, Width x2** — full capability | **unchanged** |
| `LnkCap2` supported speeds | 2.5–8GT/s (Gen1/2/3) | unchanged |
| `LnkSta2` | `EqualizationComplete+`, phases 1/2/3 `+` | unchanged |
| `LaneErrStat` | 0 | 0 |
| AER `UESta` / `CESta` | all clear | all clear |
| `LnkCtl` ASPM | **Disabled** | **Disabled** |
| Expansion ROM | present, 512K, disabled (UEFI, no CSM) | unchanged |

**Nothing changed electrically** — same link, no errors, clean equalization — so
the card is healthy on both firmwares and nothing regressed.

But note what this could *not* test: **pegasus's slot was never the constraint**,
so there was no headroom in which improved link training could show itself. The
question that matters for Tower is untouched by these numbers.

### 6e. ⚠ The Gen3 retest — still owed, and cheap

**The single highest-value experiment left on this machine.** §1 forces
`PCI Express Port - Gen X = Gen2` because the card could not train at Gen3 on its
original firmware. Improved link training on older boards is one of ECS06's
reported benefits. **So set the BIOS back to `Auto` and see whether the card still
enumerates.**

Three things ride on that one reboot, not one, because **`PCI Express Port -
Gen X` almost certainly governs the slots globally rather than per-port**:

| | Gen2 forced (today) | Gen3, if it trains |
|---|---|---|
| ASM1166 link | ~1.0 GB/s shared across 6 ports | ~1.97 GB/s |
| Four spinners streaming at once | ≈1.0 GB/s — the link is a live constraint | comfortable headroom |
| A PCIe NVMe root on an x4 adapter | ~2 GB/s | ~4 GB/s |

**The failure mode is immediately visible, but it is not neutral** — corrected
2026-08-09, having previously read "set it back to Gen2 and nothing is lost".

⚠ **The owner's rule is that the ASM1166 is returned if it does not work at
Gen3.** Needing the Gen2 pin is itself the disqualifying property, because that
pin *is* §1's landmine: a card that only appears while the BIOS is held in a
non-default state is one CMOS clear or one dead coin cell away from presenting as
dead hardware. **So read this test as pass/return, not pass/fall-back-to-Gen2.**
Setting Gen2 again restores today's working state and is the right move on the
day, but it is a holding action, not a resolution.

A Gen3 result removes the §1 landmine for good and removes the link as a design
constraint.

⚠ **The test needs the card in the case**, so parking `PCI Express Port - Gen X`
at `Auto` while it is removed does not run it — that only sets the state the test
starts from.

#### ✅ ANSWERED 2026-08-09 — it trains at Gen3. `Auto` was the broken setting.

**Three runs, one session, nothing physically moved**, `Detect Non-Compliance
Device` `Enabled` throughout, LSI slot option ROM `Disabled`. The only variable
was `PCI Express Port - Gen X`. An earlier run without those controls was
discarded rather than trusted.

| `Gen X` | ASM1166 | Its link |
|---|---|---|
| `Auto` | **absent** | root port `00:01.0` sits at `Width x0` |
| `Gen2` | present | `5GT/s (downgraded), Width x2` |
| **`Gen3`** | **present** | **`8GT/s, Width x2` — no downgrade marker** |

⭐ **The card trains at Gen3 and runs at full capability.** The *absent*
`(downgraded)` annotation is the tell: `LnkSta` equals `LnkCap`, so this is the
ASM1166 at its own ceiling rather than a negotiated compromise.

> ⚠ **So this section's founding premise was wrong, and had been since it was
> written.** It said `Auto` fails "because the card could not train at Gen3". It
> trains at Gen3 fine. **What it cannot survive is `Auto` specifically** — and
> §1's ASM1042 evidence points the same way, since that card's root port caps at
> Gen2 in hardware and it vanishes at `Auto` regardless. The failing variable is
> the *absence of an explicit setting*, not the generation being asked for.

⟨Mechanism still unexplained — something about how this BIOS configures the root
complex under `Auto` stops these devices being enumerated at all. Recorded as an
observation, not a theory.⟩

**Consequences, all of them good:**

| | `Gen2` pin (the old plan) | **`Gen3` pin (now available)** |
|---|---|---|
| ASM1166, six ports | ~1.0 GB/s shared | **~1.97 GB/s** |
| Four spinners streaming at once | ≈1.0 GB/s — a live constraint | comfortable headroom |
| NVMe root on an x4 adapter | ~2 GB/s | **~4 GB/s** |
| LSI SAS2008 | `5GT/s x8` — already its ceiling | unchanged; it is a Gen2 part |

**Set `Gen X = Gen3` explicitly.** It strictly dominates `Gen2` — every device on
this board either improves or is unaffected, and none regress.

⚠ **This resolves the return question in the ASM1166's favour.** `DECISIONS.md`
carries the rule that the card goes back if it does not work at Gen3. It works at
Gen3, at full width, with no downgrade.

⚠ **The landmine is untouched, though — and earlier drafts of this section
implied otherwise.** `Gen3` is exactly as non-default as `Gen2` was. A CMOS clear
still drops to `Auto` and still hides both ASMedia cards. What changed is the
*cost* of the pin, which is now zero; not its existence. Anything treating
"retire the ASM1166" as equivalent to "delete the landmine" is still wrong
(`DESIGN.md` §6.7), because the ASM1042 triggers it independently.

⟨**Trained is not the same as stable, and that gap is untested.** This is a 2011
board driving Gen3 to an inexpensive controller — precisely where marginal signal
integrity shows up under sustained load rather than at POST. Before trusting it
with array disks, run a long read across all six ports and watch
`dmesg | grep -i aer` for correctable-error storms. A link that trains at 8 GT/s
and then logs AER corrections all day is worse than one honestly pinned at Gen2.⟩

**Run this before finalising any disk placement.**

### Sources

Read at least the first two before flashing anything else:
[Phil Barker — Upgrading ASM1166 Firmware for Unraid](https://docs.phil-barker.com/posts/upgrading-ASM1166-firmware-for-unraid/) ·
[Steak's Docs — Updating firmware on ASMedia 106x cards](https://thunderysteak.github.io/upgrading-asmedia-106x-cards) ·
[Win-Raid — Latest Firmware for ASM1064/1166](https://winraid.level1techs.com/t/latest-firmware-for-asm1064-1166-sata-controllers/98543) ·
[Unraid forums — ASM1166/ASM1064 flashen mit der ECS06-Firmware](https://forums.unraid.net/topic/141770-asm1166asm1064-flashen-mit-der-firmware-der-silverstone-ecs06-karte-sata-kontroller/) ·
[Unraid forums — ASM1064: Test der Firmwares](https://forums.unraid.net/topic/185255-asm1064-test-der-firmwares/) ·
[Bennett Piater — Fixing SATA hot plug on an ASM1166 HBA](https://bennett.piater.name/blog/linux/2025/06/13/fixing-asm1166-hba-hot-plug/) ·
[Silverstone ECS06](https://www.silverstonetek.com/en/product/info/expansion-cards/ECS06/) ·
[Internet Archive — ECS06 firmware mirror](https://archive.org/details/ecs-06-firmware-for-intel-600series-chipset)

---

## 7. The ASM1064 — recommended NOT to flash

Researched separately rather than assumed to mirror the ASM1166. The conclusion
came out the other way:

- **The headline ASM1064 fix does not apply here.** It is Intel 600-series
  compatibility. This board is Intel C204, from 2011 — not remotely in scope.
- **The other documented ASM1064 firmware finding is a *regression*, not a fix:**
  `221118-0048-00` throws PCIe bus errors when ASPM L1 substates are enabled. L1
  substates are a much later PCIe feature this board almost certainly does not
  implement, so the finding is moot here — but it points the risk in the wrong
  direction.
- **Cross-flashing is community practice, not vendor-sanctioned.** ASM1166
  firmware is *reported* compatible with the ASM1064, which is a bigger leap than
  putting ECS06 firmware on a generic ASM1166 (identical chip). More brick risk
  for less benefit.
- **It holds the SSD pools**, which are the latency-sensitive ones.
  Destabilising them buys nothing.

**Flash it only if it is actually symptomatic** — ATA/UDMA CRC errors, dropouts,
or hot-plug problems traced to it under load.

---

## 7b. Verifying an LSI SAS2008 card — "already flashed" is a claim, not a fact

Written 2026-08-08 for the 9240-8i (`DESIGN.md` §6.7), whose vendor states it is
already crossflashed. **Two independent questions hide inside "is it legit":**
did the flash happen and to what, and is the hardware genuine. Answer them
separately — a genuine card can carry the wrong firmware, and a counterfeit can
carry the right one.

### Step 1 — did the flash happen? One command, zero risk

The firmware personality **changes the PCI device ID**, so this is decisive
before any tooling is installed. Verified against `pciutils` 3.15.0's `pci.ids`:

| ID | Meaning |
|---|---|
| **`1000:0073`** | `MegaRAID SAS 2008 [Falcon]` — **stock 9240 firmware. The claim is false.** |
| **`1000:0072`** | `SAS2008 PCI-Express Fusion-MPT SAS-2 [Falcon]` — MPT firmware, so it *was* reflashed |

```sh
lspci -nn -d 1000:          # device ID — 0072 vs 0073 settles it
lspci -nnk -d 1000:         # driver: mpt3sas = MPT, megaraid_sas = MegaRAID
```

**Negative test, and both tools are packaged:** `storcli show` or
`megacli -AdpAllInfo -aALL`. If either enumerates the card, **it is not in IT
mode**, whatever the listing said.

### Step 2 — IT or IR? `0072` covers both

Within the MPT personality the discriminator is the firmware product ID —
**`0x2213` = IT, `0x2214` = IR** — normally read with `sas2flash -list`.

⚠ **`sas2flash` is NOT in nixpkgs** (checked). It comes from Broadcom's support
site as a zip, so plan for an FHS wrapper or a live environment rather than
expecting `nix shell`. **`lsiutil` 1.72 *is* packaged** and speaks to MPT
controllers directly, which covers most of the same identification.

Behavioural tells that need no vendor tooling at all:

- **IT firmware cannot create RAID volumes.** If the BIOS-time option ROM or the
  tooling offers volume creation, it is IR or MegaRAID.
- **`smartctl -a /dev/sdX` returns real data directly.** Needing
  `smartctl -d megaraid,N` is itself proof you are not in IT mode.

### Step 3 — authenticity, and what is *not* evidence of a fake

⚠ **A non-LSI subsystem ID is normal, not suspicious.** Most cheap IT-mode
SAS2008 cards are legitimate OEM rebadges. From the same `pci.ids`, all genuine:

| Subsystem | Card |
|---|---|
| `1000:3020` | **LSI 9211-8i** — the usual identity after a 9240 crossflash |
| `1028:1f1d`–`1f22` | Dell PERC H200 family |
| `1014:03ca` | IBM 9212-4i4e |
| `1734:1177` | Fujitsu D2607 |
| `1bd4:000d`/`000e` | Inspur — note the vendor literally names these `SAS2008IT` / `SAS2008IR` |

**The strongest single authenticity signal is the SAS address.** Genuine cards
carry a unique address in LSI's OUI range (`500605b…`). Clones and botched
flashes commonly show all zeros or an obviously duplicated default.

⚠ **A zeroed SAS address does not distinguish "counterfeit" from "the vendor
flashed it badly" — erasing it is the classic self-inflicted injury of this
procedure.** Either way it must be fixed before the card is trusted, because a
zero address causes erratic enumeration. Treat it as *disqualifying until
repaired*, not as proof of fraud.

Also check the **board assembly and tracer numbers** (`sas2flash -list`, or the
physical sticker); blank or zeroed fields are a common clone tell.

### Step 3b — this specific card, identified from photographs (2026-08-08)

**Verdict: genuine, and an OEM-channel card rather than a clone.** The evidence
is consistent in the way counterfeits usually are not:

| Marking | Reading |
|---|---|
| Board assembly | `MR SAS 9240-8i`, **`L3-25083-12F`** — the real LSI assembly number |
| Tracer | `SP41724979` (printed label, with barcode) |
| Silkscreen | `LSI` logo, **`PCIe2 x8`**, `6Gb/s SAS`, `(c) 2009 LSI Corp`, `ASSEMBLED IN THAILAND` |
| OEM identity | **`FRU 03T6739`** with an `11S…` barcode — IBM/Lenovo part numbering |
| Regulatory | UL, FCC, CE, `CLASS B ICES-003`, and a **KC** mark (`L82-8AS9240-8I(B)`) |
| Ports | `PORT 0` (`J4`), `PORT 1` (`J5`), vertical SFF-8087 |

`PCIe2 x8` in silkscreen also **confirms the link width from the card itself** —
PCIe 2.0 x8, as §7b's bandwidth argument assumed.

A red **信** QC sticker indicates the card passed through the secondary market,
which is consistent with a seller who flashes cards. Not a fault.

⚠ **The photographs cannot settle the firmware, and the label is a trap.** The
sticker reads `MR SAS 9240-8i` — MR for MegaRAID — but **that is the hardware
identity and does not change when the card is crossflashed.** A successfully
IT-flashed card carries exactly the same sticker. The only weak signal is a
negative: sellers who flash cards often add an "IT MODE" label and this one has
none. **Step 1's `lspci` check remains the only real test.**

#### ⭐ The SAS address sticker is the most valuable thing on the card

It reads **`5006058 0-07E4-1650`**, i.e. almost certainly
**`500605B0-07E4-1650`** — and `500605B` is **LSI's OUI**, so this is a properly
populated factory address rather than the zeros this section warns about.

⚠ **But it is not evidence of the card's current state.** It records what the
card left the factory with; a botched crossflash can zero the address in NVRAM
while the sticker still reads perfectly. That inverts what it is for:

> **The sticker is not proof — it is the restore value.** If the card comes up
> with a zeroed or default SAS address, this is how you put the right one back.
> **Photograph it and keep the photograph** before the card goes into service.

### ⚡ The cold pass — steps 1–3 need no drives, no cables, no load, no thermometer

**Clarified 2026-08-08**, because the ordering above can read as one gated
procedure and it is not. Everything up to and including identification is
**thermally free** and can happen the moment the card is in hand:

| Needs | Steps 1–3 (identify) | Step 4 (validate) |
|---|---|---|
| Drives attached | ❌ *(but see below — one is now worth it)* | ✅ all of them |
| SFF-8087 breakout cables | ❌ | ✅ |
| Sustained load | ❌ | ✅ |
| IR thermometer | ❌ | ✅ |

**The chip's heat problem is a sustained-load problem.** POST, boot, and reading
`lspci` is minutes near idle — the regime where a passive SAS2008 is
uncontroversial. Leave the case open if it makes you happier; do not wait on a
thermometer for this.

**What the cold pass answers, with nothing attached:**

- **The enumeration question** — the disqualifying one, and the one only this
  machine can answer (see below).
- **The firmware question** — `1000:0072` vs `1000:0073`, and IT-vs-IR from
  `lsiutil` or the absence of `storcli`/`megacli` recognising it.
- ⭐ **Whether the crossflash wiped the SAS address.** The controller reports its
  own address with no disks present, so compare what software says against the
  `500605B0-07E4-1650` sticker (Step 3b). This is the check that turns that
  sticker from a curiosity into a verdict, and it costs nothing.
- ⭐ **The slot electrical widths** (`HARDWARE-MAP.md` §4's open gap). The card is
  going in anyway — read `LnkCap`/`LnkSta` in whichever slot you use, and if you
  try two slots you have characterised two. Read the ASM1042 and ASM1064 while
  the case is open and the gap closes entirely.

⚠ **The real risk on this trip is not heat, it is POST.** A SAS2008 option ROM
runs at power-on and can lengthen POST noticeably or, on a board with limited
legacy option-ROM space, hang it. It is fully recoverable by pulling the card —
but **have IPMI serial-over-LAN open before you power on** (§2), so a hang is
something you can watch rather than guess at. Do not power-cycle impatiently
during a first POST that is merely slow.

**Capture a `before` `lspci` too.** §10 notes that Supermicro hides root ports
with nothing behind them, so a *new root port* should appear once the slot is
populated — a before/after diff makes that unambiguous rather than a memory test.

**Do not, on this trip:** attach array disks, flash anything, or clear CMOS.

#### The breakouts shipped with the card (2026-08-08) — so add one disk

With cables in hand, **one spare drawer disk fits inside the cold pass** and buys
the check that `lspci` cannot give you. A single idle-to-lightly-read disk is
nowhere near the sustained-load thermal regime, so this does not become step 4.

What it adds:

- ⭐ **Behavioural proof of IT mode.** The disk should appear as a plain
  `/dev/sdX`, and **`smartctl -a /dev/sdX` should work with no `-d megaraid,N`.**
  The device ID tells you the firmware personality; this tells you the
  personality *behaves*, which is the thing you actually depend on.
- **First entries in the `0P1`…`1P4` mapping** (`docs/DISK-LABELLING.md` §3),
  established empirically as that section requires — and on an HBA it is the only
  method, since there is no `ataN` column.

⚠ **Confirm the cables are FORWARD breakout, not reverse.** They are physically
identical and differently wired: forward runs SFF-8087 *host* → 4× SATA *targets*
(what an HBA needs); reverse runs 4× SATA host ports → an SFF-8087 backplane.
**A reverse cable presents as "no disks detected"** — which is exactly the
symptom you would otherwise blame on a dead card, a bad flash, or §1. Cables
bundled with an HBA are almost always forward, so this is a glance rather than an
investigation, but know the failure signature before you are debugging it.

📦 **The Samsung 2 TB (`h-8742`) is archival as of 2026-08-08 and out of the pool
entirely**, so it is not a candidate here or anywhere — the HD204UI firmware
defect (a SMART command during a write can corrupt data) made it a poor fit for a
fleet that polls SMART constantly. Use any other drawer disk; prefer one that
needs burn-in anyway. See `docs/DISK-DRAWER.md`.

### ✅ Cold pass result — run 2026-08-09

Run on Tower with a WD40EFAX drawer disk attached to the card. **The vendor's
claim is true: the crossflash happened, and the card works.** One defect, below.

| Check | Result |
|---|---|
| Device ID (Step 1) | **`1000:0072`** — MPT firmware, not `0073` stock MegaRAID ✅ |
| Driver (Step 1) | `mpt3sas` ✅ |
| Firmware | **`20.00.07.00`** — P20, the recommended terminal IT release ✅ |
| IT-mode behaviour (⭐) | `smartctl -a /dev/sda` returns full SMART with **no `-d megaraid,N`** ✅ |
| Disk passthrough | `sda` enumerates as a plain block device on `host0` ✅ |
| Link | `LnkCap`/`LnkSta` both **Gen2 x8** — full width, no downgrade ✅ |
| Subsystem | `1734:1177` Fujitsu D2607 — on Step 3's list of genuine OEM rebadges ✅ |
| **SAS address** | **`500605B0:07E41650`** — matches the Step 3b sticker exactly ✅ |
| Adapter identity | Firmware reports **`SAS9211-8i`**, `NVDATA 14.01.00.08` ✅ |
| Firmware mode, stated | **`20.00.07.00-IT`** — the option ROM says `-IT` outright ⭐ |
| `storcli` / `megacli` negative test | ⚠ **Not performed.** Neither is packaged in Unraid, so `command not found` proves nothing either way — and it is moot now the firmware names its own mode |

**Verdict: the card passes.** Genuine, correctly crossflashed, correct SAS
address, current firmware, full link width, clean SATA passthrough. Nothing
outstanding.

**Read the last three rows from the card's own option ROM** — *Avago Technologies
Config Utility*, reached with `Ctrl-C` at POST. It states adapter model, SAS
address, firmware revision *with the `-IT` suffix*, and NVDATA version on one
screen, which is more direct evidence than any amount of `lspci` inference. ⚠ It
needs the card's option ROM enabled to appear, so it is unavailable in exactly the
configuration §6e's test wants (OPROM off) — a reason to read it *before*
disabling, not after.

⚠ **Two naming traps that cost time here, in case they cost it again:**

- **`mpt3sas` is the module; SAS2 hardware registers as `mpt2sas_cm0`.** So
  `dmesg | grep mpt3sas` returns only the version banner and an ASPM warning, and
  looks exactly like a controller that never initialised. It had. Grep for
  `LSISAS|sas_address|mpt2sas` as well, or the card looks broken when it is fine.
- The subsystem being **Fujitsu** rather than the `1000:3020` LSI 9211-8i identity
  Step 3 lists as "the usual identity after a 9240 crossflash" simply means
  whoever flashed it used a D2607 image. It does not conflict with Step 3b's
  Lenovo `FRU 03T6739` board identification — the subsystem ID follows the
  *firmware*, the FRU follows the *board*.

#### ⚠ `4433221100000000` in `dmesg` is NOT the controller — a false alarm, recorded

This line was read as a wiped SAS address on 2026-08-09. A full repair procedure
was written up before the card's own option ROM disproved it:

```
mpt2sas_cm0: handle(0x9) sas_address(0x4433221103000000) port_type(0x1)
```

**It is a *device* line, not the controller's**, and `handle()` is the giveaway.
`0x4433221100000000` plus a phy index is what LSI firmware **synthesises for a
direct-attached SATA drive**, which has no SAS address of its own. `sda` is a SATA
disk on phy 3 — hence `…03000000`. The controller's real address never appeared in
that output at all, and its absence was mistaken for a defect.

| To learn | Look at |
|---|---|
| The **controller's** SAS address | The option ROM's *Adapter Properties* (`Ctrl-C` at POST) |
| Whether a **SATA** disk is attached | A `4433221100000000`-family address — normal, expected, not a fault |

⚠ **Step 3's warning about zeroed or default SAS addresses is still correct in
general** — botched crossflashes really do erase them, and a bogus address really
does cause erratic enumeration. It simply is not what happened here. **Never
diagnose a wiped address from a `handle(…)` line**; read the option ROM, which
states it unambiguously.

#### Reference — restoring a SAS address, if one is ever genuinely wiped

⚠ **Not needed for this card.** Kept because the procedure is correct, its traps
are expensive to rediscover, and this fleet may yet crossflash another SAS2008.
The 2026-08-09 card's address was never wiped — see the false alarm above.

⚠ **It would want a boot of its own**, separate from §6e's ASM1166 test: that test
wants the LSI's option ROM *disabled*, while `sas2flash.efi` may need the card's
UEFI driver *present* to find it at all.

**Try the Linux binary first — it costs two minutes.** Broadcom ships an x86_64
Linux `sas2flash` beside the EFI one, and Unraid gives you a root shell already:

```sh
./sas2flash -listall
```

Expect `Failed to initialize PAL` — the Linux build is widely reported to fail on
modern kernels, and this host runs 6.18. If it works, the UEFI dance is skipped
entirely. This is also why Step 2's note that `sas2flash` is not in nixpkgs
matters less than it looks: an FHS wrapper would not fix a PAL failure.

**Otherwise, the UEFI route.** Available at all only because §11 confirmed this
board does UEFI. On a **FAT32** USB stick:

1. `sas2flash.efi`, from Broadcom's **P20 UEFI installer** package — the same
   generation as the firmware already on the card.
2. ⚠ **A UEFI Shell *v1* binary** at `EFI/BOOT/BOOTX64.EFI`. **Not v2.**

⚠ **Shell v1 versus v2 is the single biggest trap here.** `sas2flash.efi` is built
against the older EFI shell protocol, and under Shell v2 it typically finds no
controller at all — which reads as a dead card, a bad flash, or §1, and is none of
them. It is the most commonly reported cause of a spurious "no controllers found".

```
fs0:                                       # whichever maps to the stick
sas2flash.efi -listall                     # confirm the card, read current address
sas2flash.efi -o -sasadd 500605b007e41650
sas2flash.efi -listall                     # verify it took
```

`-o` is advanced mode, which is what exposes `-sasadd`. The argument is the Step 3b
sticker value with separators stripped: `500605B0-07E4-1650` → `500605b007e41650`.

#### ⚠ Do NOT run the erase step, whatever the guides say

Every crossflash walkthrough opens with `-o -e 6` followed by `-o -f <fw>.bin`.
**This card is not being crossflashed** — it already carries the firmware you
want. Running an erase converts a one-field repair into a full reflash of a
working card.

**The distinction that matters:** `-e 6` erases firmware while *preserving* the
manufacturing area; `-e 7` takes the manufacturing area with it. That is how SAS
addresses get lost in the first place. ⟨An earlier revision asserted this card's
vendor had used `-e 7` — wrong, and it was inference dressed as history. Its
address was intact all along.⟩

Also worth heeding from the community guides: **disconnect or ignore other drives**
— some SSD controllers can be caught by a mis-targeted flash. With `-sasadd` alone
the exposure is small, but confirm the controller index from `-listall` before
issuing anything with `-o`.

⟨**One detail unverified.** Broadcom's own *SAS2Flash Utility Quick Reference
Guide* was unreachable from the session that wrote this (egress-blocked), and one
secondary source hinted at a form that splits the high 28 bits into a separate
parameter. **Run `sas2flash.efi -o -help` and confirm `-sasadd` takes a single
16-hex-digit argument** before committing. Ten seconds, and it is the only step
here not corroborated by two sources.⟩

Sources: [TrueNAS — flashing a 9211-8i via EFI shell](https://www.truenas.com/community/threads/how-to-flash-lsi-9211-8i-using-efi-shell.50902/),
[UEFI Shell v1 and other gotchas](https://totophe.com/2025/09/08/flash_lsi_hba_it_mode_with_header/),
[SAS2Flash Quick Reference Guide v2.1](https://downloads.sandisk.com/downloads/ess/utilities/sas2flash_referenceguide.pdf),
[zetterberg123/LSI-92108i-flash](https://github.com/zetterberg123/LSI-92108i-flash),
[techmattr — SAS HBA crossflashing](https://techmattr.wordpress.com/2013/08/30/sas-hba-crossflashing-or-flashing-to-it-mode/).

✅ **Closed 2026-08-09 — there was nothing to repair and nothing to return.** The
"erased SAS address" was a misread `dmesg` line, disproved by the card's own
option ROM within the hour. The vendor's listing was accurate: genuine OEM board,
correctly crossflashed to P20 IT, SAS address intact. **The only work still owed
on this card is thermal** (Step 4), not firmware.

### Step 4 — test it in Tower first, and additively

> ⚠ **Corrected 2026-08-08.** An earlier revision said "test it on pegasus, not
> on Tower", on the assumption that installing it in Tower meant pulling the
> ASM1166 and disturbing a working array. **That assumption was wrong on both
> counts**, and the owner's counterpoint is the stronger argument.

**It is not a swap — and as of 2026-08-08 it is not even a coexistence problem.**
⚠ **The ASM1166 is currently out of the case** (owner, 2026-08-08; it came out to
be flashed and has not gone back). Combined with §4's measured port map, which
puts **all four array spinners and both SSDs on onboard SATA**, the consequence
is worth stating plainly:

> **Nothing in Tower currently depends on an add-in storage controller.** The
> array is running entirely on the PCH. There is no card to remove, no array to
> disturb, and — with the ASM1166 out and the ASM1064 due to be pulled anyway —
> effectively two free slots for an x8 card.

This is the **cheapest possible moment to test an HBA in this machine**, and it
will not recur once the layout is committed.

**And enumeration is board-specific, so pegasus cannot answer the first
question.** §1 of this document is the proof: the ASM1166 is **completely
invisible on this board** unless two obscure BIOS settings are right. That is a
Tower fact, not a card fact — §6e explicitly notes that *"pegasus's slot was
never the constraint."* If the X9SCM does not enumerate the LSI, every later
test is wasted effort, so **that is the test to run first and it can only be run
here.**

**The order that follows:**

1. **Record the current BIOS settings before touching anything** — see the
   warning below. Then power down, insert the LSI in the free slot, boot Unraid
   normally.
2. `lspci -nn -d 1000:` — does it appear at all? Also watch for a **new root
   port**: §10 notes Supermicro hides root ports with nothing behind them, so
   one should materialise once the slot is populated.
3. **If it does not enumerate**, try the §1 remedies (forcing the slot's link
   generation, `Detect Non-Compliance Device`). If it still does not appear,
   **stop and return it.** Nothing further is worth doing.
4. **If it does enumerate**, run steps 1–3 above for firmware and authenticity,
   then load-test it — still additively, on drawer disks, with the array
   untouched.

⚠ **Record §1's two BIOS settings before changing anything — the risk is
deferred, not absent.** Normally those settings are what make the *array*
controller visible, and losing them presents as the ASM1166 having died. With
the ASM1166 out of the case they currently protect nothing, so **this is also
the safest window this machine will ever offer for experimenting with PCIe link
settings.** The exposure is later: if the LSI fails validation and the ASM1166
goes back in, those settings have to be right again, and rediscovering them cost
a day the first time (§1).

⚠ **Option ROM space is a real constraint on a 2011 board.** The SAS2008 carries
a large boot ROM, and legacy option ROM space is finite — exhausting it causes
POST hangs or cards silently failing to initialise, which looks exactly like the
§1 failure and is not. **Disable the LSI's boot support** (it is not a boot
device here) if anything odd appears at POST. Note this pressure is *lower right
now* than it will be later, with the ASM1166 out and the ASM1064 still due to be
pulled — another reason to test before the slots refill.

#### The two OPROM controls, and which one to reach for

Confirmed on the board 2026-08-09: **this BIOS has both**, and they stack.

| Control | Where | Scope |
|---|---|---|
| `Launch Storage OpROM Policy` | *Advanced → CSM Configuration* | **Global.** Picks the *flavour*: `Do not launch` / `UEFI only` / `Legacy only` / `Legacy first` / `UEFI first` |
| Per-slot OPROM enable/disable | *Advanced → PCIe/PCI/PnP Configuration* | **One slot.** Whether that slot's ROM launches at all |

**Reach for the per-slot switch.** It is the surgical one — the 2026-08-09 §6e run
disabled the LSI's slot OPROM and left everything else untouched, which is what
made that a controlled experiment rather than a second variable.

**A controller with no option ROM still works fine under Linux.** The ROM only
provides boot-time access; `mpt3sas` and `ahci` do not need it. That is why
disabling the LSI's was free — it is not a boot device here, since Unraid boots
the USB flash.

⚠ **Do not solve ROM pressure by setting the global policy to `Do not launch` or
`Legacy only`.** `DESIGN.md` §5.5's NixOS plan puts the **ESP on a SATA device**
with root and `/nix` on the NVMe, and booting that ESP needs a **UEFI** storage
OpROM from the onboard AHCI controller. Get this wrong and the ESP simply never
appears in the boot menu — which reads as a broken install, not a CSM setting.
`UEFI first` is the likely landing spot once the NVMe work starts (§11 confirmed
this board does Dual). Unraid's USB-flash boot goes through a different path and
is not affected either way.

**Combine the load test with the drawer burn-in (§12), because they are the same
job.** The drawer's twelve untested spinners need burn-in before anything trusts
them, and the HBA needs eight ports under sustained load. Running both at once
tests each with the other and costs one setup instead of two. Watch for:

- disks enumerating individually, with SMART passthrough, no RAID abstraction
- `dmesg | grep -i mpt3sas` — resets or timeouts under load are disqualifying.
  ⚠ Disqualifying when present; **not reassuring when absent**, and never a
  temperature reading — see the thermal block below.
- controller temperature: **SAS2008 expects server airflow and runs hot
  passively**

#### ⚠ The fan is what creates the clearance problem — so decide whether it is needed

**Test the temperature before adding a fan.** The "SAS2008 needs a fan" advice
comes overwhelmingly from desktop cases with stagnant air; in a chassis with real
front-to-back airflow it is frequently unnecessary. Adding one anyway is not
free, because it is the fan — not the card — that costs a slot position.

⚠ **Be honest about the measurement: there is no reliable in-band temperature
sensor for SAS2008 in IT mode.** `storcli`/`megacli` can read a ROC temperature
in *MegaRAID* mode, which is the personality you do not want. So the practical
signals are indirect and worth stating so nobody hunts for a sensor that is not
there:

- `dmesg | grep -i mpt3sas` under sustained load — IOC faults, diag resets, task
  aborts. ⚠ **Read the next block before treating this as a thermal test**; it is
  much weaker than it looks.
- an IR thermometer, or a careful touch on the heatsink after a long run

⚠ **`dmesg` cannot detect an overheating SAS2008, and it is important not to use
it as if it could.** Corrected 2026-08-08 after the claim was overstated in this
section. Two independent problems, and the second is the dangerous one:

- **Not specific.** The driver has no temperature to report on this card. The
  `MPI2_EVENT_TEMP_THRESHOLD` event that produces real "Temperature Threshold
  exceeded" lines in `mpt3sas` is a SAS3-era (12 Gb, SAS3008 and later) feature;
  SAS2008 IT firmware does not raise it. So heat never appears *as heat* — only as
  IOC faults, diag resets and aborts, which are equally what a marginal PCIe link,
  a bad SFF-8087 cable, a failing drive or a power problem produce. A fault tells
  you something is wrong, not that it is hot.
- **Not symmetric, and this is the trap.** ⚠ **Silence is not evidence of a safe
  temperature.** These cards run happily at 90–100 °C and fault at none of it. The
  failure this cooling is meant to prevent is not "resets when hot" — it is
  cumulative degradation and a card that dies months later, having logged nothing
  at all. A clean `dmesg` after a load run is close to zero information about
  thermal margin.

**So an IR thermometer is not a nicety here; it is the only real measurement**,
and the heatsink touch test is the only free approximation (can't hold a finger on
it for five seconds ≈ over ~60 °C). Free and worth one attempt on the cold pass:
check whether `sas2ircu 0 DISPLAY` or `lsiutil` surfaces any temperature field on
this firmware — expect nothing, but it costs a command.

**If the fan is needed, it makes the card physically 2-slot.** A 40 mm fan
strapped to the heatsink protrudes into the neighbouring slot's space, so the LSI
occupies its own position *plus* one adjacent. Check which side it protrudes
toward and seat the card so the overhang lands on an end position or a slot being
left empty.

**Then the slot budget closes exactly, with nothing spare:**

| Card | Slot positions |
|---|---|
| LSI 9240-8i **with fan** | **2** |
| ASM1042 (USB3, x1) | 1 |
| NVMe adapter (x4) | 1 |
| **Total** | **4 of 4** |

**This is why the ASM1042's width matters mechanically rather than
electrically.** It is a x1 card (`HARDWARE-MAP.md` §4), so **a x1 riser can
relocate it out of the slot stack entirely** — which is the difference between
the configuration fitting comfortably and fitting exactly. Relocating it also
opens airflow around the LSI, which may remove the need for the fan that caused
the problem.

⚠ Two cautions on the riser: a card on a ribbon still needs **mechanical
support** — an unsecured board next to a fan is a bad idea — and cheap flexible
risers can cost **signal integrity**. At PCIe 2.0 x1 that is usually fine, and
the failure is visible: `LnkSta` training below spec, or USB devices dropping
under load.

Note this also means **a fan-modded LSI and a returning ASM1166 cannot coexist**
— five positions against four. They are alternatives anyway, so this is
confirmation rather than a constraint.

#### Interim plan 2026-08-08: a slot cooler card, ASM1042 out

Owner's call — fit a PCIe **slot cooler card** next to the LSI now and run without
USB3 until the thermometer arrives. The ordering is right: with no way to measure
yet, over-cooling is the safe direction, and it unblocks the step-4 load test
instead of holding it ~2 days for a borrowed instrument.

**It also dissolves the clearance objection this section raised**, because a
cooler card is *not* the device analysed above. The problem was a 40 mm fan
strapped to the heatsink, protruding from the component side toward the slot
above — straight at the NVMe under the agreed order. A separate cooler card never
touches the heatsink, so **the LSI stays physically 1-slot and "NVMe top, LSI
below" stops conflicting with cooling.** That was the one open objection to the
slot assignment; it is now moot for this arrangement.

⚠ **Which means the arithmetic no longer forces USB3 out — check before giving it
up.** With the LSI back to one position: LSI 1 + cooler 1 + NVMe 1 + ASM1042 1 =
**4 of 4**. It fits. USB3 is only lost if the cooler is physically thicker than
one position, or needs an empty neighbour to draw air — both common, neither
certain. **Worth a look at the actual card before pulling the ASM1042**, since the
cost of pulling it is larger than "USB is slower for a while" (below).

**What losing the ASM1042 actually costs.** The C204 is EHCI-only, so this card
is the machine's *only* USB3 (`HARDWARE-MAP.md` §4). Two consequences:

- **The BD-ROM plan is parked, not merely slowed.** `DESIGN.md` §5.5 moves the
  BD-ROM to an external USB3 enclosure and off SATA permanently. With the card
  out there is no USB3 host for it.
- **Anything `usb3-` / `usb3adap-` drops to USB2** — roughly 5× slower. Check this
  against drawer burn-in before it bites: burn-in over the LSI's own ports is
  unaffected, but a USB dock would be. At 18 TB of staging against 17.1 TB used
  (§`DISK-DRAWER.md`), burn-in throughput is not a free variable.

**Just leave the cooler in — do not try to measure your way out of it.**
⚠ Corrected 2026-08-08: an earlier version of this block proposed a load run with
the cooler unplugged, watching `dmesg`, as a free way to decide whether the fan was
needed. **That test does not work** — see the asymmetry above. A quiet log would
have been read as "the fan is unnecessary" when it is equally consistent with a
card sitting at 95 °C and degrading silently.

The decision is asymmetric in a way that settles it without measurement. The
cooler costs one slot, and possibly USB3 — recoverable via the x1 riser above.
Running hot costs the card, discovered late, plausibly taking array availability
with it. **A cheap, reversible mitigation against an expensive, silent, deferred
failure is worth keeping even unmeasured.**

That leaves the thermometer a genuinely useful job, just not the one previously
stated. It should not ask *"can the cooler come out?"* — assume it cannot — but
**"is the card in a safe range even with the cooler in?"** That question is
actionable: a heatsink still hot *with* airflow means the case has an airflow
problem the cooler is not solving, and no amount of slot juggling fixes it.

**The x1 riser above remains the better endgame either way** — it returns USB3
without touching the slot stack, and it is the one option where the cooler and the
ASM1042 coexist regardless of how thick the cooler turns out to be.

#### Slot assignment — NVMe in the top slot, LSI below it

**Owner's plan, 2026-08-08, and it is right on bandwidth grounds** — for a reason
worth stating, because the intuitive argument runs the other way ("give the x8
card the x8 slot").

| Card | Needs | Verdict |
|---|---|---|
| **LSI**, 6–8 spinners at ~250 MB/s | ~1.5–2 GB/s | Gen2 **x4** (≈2 GB/s) already suffices; x8 is luxury |
| **NVMe** on a x4 adapter | 2 GB/s at Gen2 x4, ~3.9 GB/s at Gen3 x4 | **Actually constrained by the slot** |

**So the NVMe benefits more from a CPU-attached Gen3 slot than the LSI benefits
from eight lanes.** Give the NVMe the best slot; the LSI can take a lesser one
without the array noticing.

⚠ **Revisited 2026-08-08 — "a lesser slot" hides a second variable, and it bites
the LSI harder than the NVMe.** The table above compares slot *width and
generation*. It does not account for **where the slot hangs**, and on this board
that is the larger effect:

| | CPU-attached | PCH-attached |
|---|---|---|
| Link | PCIe **3.0** (Gen3-capable) | PCIe **2.0** only |
| x4 ceiling | ~3.9 GB/s | ~2.0 GB/s |
| Path to CPU | direct | **across DMI 2.0** |

**DMI 2.0 is itself only ~2 GB/s, and everything on the PCH shares it** — the six
onboard SATA ports, both NICs, USB, and any PCH-attached slot. `DESIGN.md` §7
already puts the **4× 12 TB array on onboard SATA2**, i.e. on the PCH. So a
PCH-attached slot is not merely half-speed; it is half-speed *contending with the
array's own traffic*.

**That inverts the priority.** Root-filesystem and `/nix` workloads never approach
2 GB/s — the NVMe's ceiling is largely theoretical on this machine, and its real
argument for a CPU slot is latency isolation, not throughput. The LSI's 6–8
spinners at ~1.5–2 GB/s **do** approach it, and during a SnapRAID sync or scrub —
the one workload that reads every disk at once — LSI traffic plus four onboard
array disks would both be crossing a single ~2 GB/s uplink.

**Preferred assignment, if two CPU-attached slots exist: NVMe *and* LSI both
CPU-attached.** The ASM1042 is the natural PCH occupant — it is x1 and USB 3.0
tops out near 500 MB/s, so it loses nothing there. The cooler takes whatever
remains. ⟨Contingent on the widths below.⟩

#### A 10G NIC offered 2026-08-08 — it fits, but only by evicting something

A friend has offered a 10G card. It reshapes the slot problem rather than adding
to it, because **the budget was already exactly full**: LSI 1 + cooler 1 + NVMe 1
+ ASM1042 1 = 4 of 4. A fifth card means something leaves. Realistically the
ASM1042, making the USB3 loss permanent rather than interim — unless the x1 riser
above works, which is now the difference between losing USB3 and keeping it.

**⚠ Check the far end before spending a slot on it.** Nothing in this fleet has
10G today — no switch, no second 10G host recorded anywhere. A free card is only
free if the path exists, and 10G switching is neither cheap nor cool-running.
Whether it is SFP+ (DAC, cheap, cooler) or 10GBASE-T (Cat6a, hotter, ~13 W on an
X540) also changes both cost and the thermal picture beside an already-marginal
LSI.

**⚠ And be clear about what 10G can actually buy on this array: less than it
looks.** mergerfs does not stripe — a file lives on exactly one disk, so a
single-stream read comes off **one spinner at ~250 MB/s ≈ 2 Gb/s**. That is a
fifth of 10G, and 2.5GbE would already cover it. The card pays off on three things
only: the NVMe and SSD pools, several concurrent clients, and the one-time
migration staging copy. It will not make a movie file copy off the array faster.

**Where it does change the calculus is DMI, and it sharpens the rule rather than
muddying it.** The four onboard array disks are on PCH SATA and cannot move, so
during a sync they already commit ~1 GB/s of DMI *upstream*. Adding traffic:

| Card on PCH | DMI cost | Verdict |
|---|---|---|
| **LSI** (6–8 spinners) | +1.5–2 GB/s **upstream**, atop the onboard disks' ~1 GB/s | ❌ blows a ~2 GB/s budget outright |
| **10G NIC** serving reads | +1.25 GB/s **downstream** | ⚠ opposite direction, so it does not collide — but ~70% of practical DMI |
| **NVMe** (root, `/nix`) | small random I/O, nowhere near the ceiling | ✅ the safe concession |

**So the assignment resolves cleanly, and the NVMe is the one that yields:**
CPU slots to the **LSI** and the **10G NIC**; **NVMe to PCH**. The LSI's case is
now firm rather than preferential — it is the only device whose PCH placement
breaks the uplink arithmetic on its own.

⚠ **One physical conflict to watch.** The cooler must sit *adjacent* to the LSI,
and the LSI is now pinned to a CPU slot. If the two CPU slots are neighbours — the
usual layout — the cooler could land on the second one and evict the 10G card to
PCH, undoing the plan. **Seat the LSI in whichever CPU slot has a PCH slot on its
cooler side**, so the fan position costs a slot the plan was spending anyway.

#### How to tell a CPU slot from a PCH slot — and the trap in the obvious method

⚠ **Do not use `LnkCap` speed for this.** The intuitive test — Gen3 means CPU,
since the C204 is Gen2-only — is **contaminated by §1**, where `PCI Express Port -
Gen X` is forced to **Gen2** for the ASM1166, and §6e notes that setting almost
certainly applies globally rather than per-port. A CPU slot will happily report
Gen2 because BIOS told it to.

**Use the topology instead — it is immune to the forcing:**

```sh
lspci -tv            # tree; note the bridge each card sits under
```

On this platform CPU-attached root ports enumerate as **`00:01.x`** (the PEG
ports) and PCH root ports as **`00:1c.x`**. A card under `00:01.x` is
CPU-attached, whatever generation it negotiated. That reading costs one command,
resolves `HARDWARE-MAP.md` §4's unrecorded-widths gap in the part that actually
matters, and settles whether the assignment above is even available. **Add it to
the cold pass** — it is the same trip as the `LnkCap`/`LnkSta` reads.

⭐ **With the 10G card in play this is no longer a preference to confirm but a
three-way conflict to arbitrate**, and how many CPU-attached slots exist decides
it. Two means the assignment above; **one means the 10G card and the NVMe both go
to PCH**, and the NIC's ~70% DMI figure becomes the binding question rather than a
footnote. Read the topology before accepting the card. (`HARDWARE-MAP.md` §1 already records the ~3.9 GB/s
Gen3 figure as conditional on both adapter and slot giving x4.)

⚠ **Two things to check before committing to that order:**

1. **The electrical widths are still unrecorded** (`HARDWARE-MAP.md` §4), and on
   this board an empty slot does not appear in `lspci` at all. The plan assumes
   the top slot is the fast one — likely, since it is CPU-attached, but assumed.
2. ⚠ **Fan clearance runs the wrong way for this order** — *but only for a
   heatsink-strapped fan.* Such a fan protrudes from the card's component side,
   which in a conventional tower faces the slot *above*, i.e. straight at the NVMe
   adapter; adjacent is the one arrangement a fan-modded LSI cannot have.
   **Resolved for the 2026-08-08 interim plan**, which uses a separate slot cooler
   card instead: nothing mounts to the heatsink, so the order stands. This caution
   applies again only if the strapped-fan option comes back.

**If the thermal test says no fan is needed, both concerns evaporate** and the
plan is unconditionally fine — which is one more reason to measure before
modifying. An IR thermometer on the heatsink after a sustained run is the check.

**pegasus is now the fallback bench, not the primary** — useful only if Tower
cannot be powered down at all, and explicitly unable to answer step 2.

**If the LSI validates, the cleanest outcome is that the ASM1166 simply never
goes back in.** That deletes §1's landmine by omission rather than by a swap —
no CMOS-clear failure mode, no forced link generation, no `Detect Non-Compliance
Device`. Worth weighing against the return window: the ASM1166 is the card with
the trap, and it is already out.

⚠ **The return window is still the deadline.** Identification is minutes;
validation is a sustained load test, and a boot-and-see proves nothing about a
card that fails hot.

### ✅ In-machine confirmation — run 2026-08-31

Card seated in Tower for a live NixOS boot-test (`hosts/galactica/live-iso.nix`,
`galactica-live-iso`), not just bench-tested — and driving **all eight** 3.5"
spinners at once (the main array's four plus `sidepool`'s four), none left on
onboard SATA at the time. Full capture in
`hardware-profile-2026-08-31.txt`.

| Check | Result |
|---|---|
| Device ID | `1000:0072` — MPT firmware, identical to the cold pass ✅ |
| Driver / firmware | `mpt3sas`, `20.00.07.00` — identical to the cold pass ✅ |
| Subsystem | `1734:1177` Fujitsu D2607 — identical ✅ |
| SAS address | `500605b007e41650` — identical to the cold pass and the Step 3b sticker ✅ |
| `storcli show` | `Number of Controllers = 0` — the negative test now passes live, not just on the bench ✅ |
| `MegaCli64` | not run this time — `capture-hardware-profile` invoked it as `megacli`, which isn't the binary nixpkgs' `megacli` package installs (it's `MegaCli64`); fixed in the script for next time |
| All 8 disks | enumerate individually, `smartctl -a` returns full data with no `-d megaraid,N`, no RAID abstraction anywhere ✅ |
| SMART health | all 8 disks report `PASSED`. One data point worth a watch, not urgent: the Parity disk (`*X4WE`) now shows `Reallocated_Sector_Ct` = 1, where the 2026-08-07 Unraid-side reading (`HARDWARE-MAP.md` §1) had it at 0 |

**Still open from Step 4's plan:** this was incidental to an array/`sidepool`
mount test, not a dedicated burn-in — no sustained-load run, no thermal
check. The card's real-world enumeration and identity are now about as
confirmed as they can be; whether it runs hot under load is still unmeasured.

---

## 8. Bus speeds: what this machine can actually move

The numbers that bound every storage layout. Three separate limits, and they are
easy to confuse with each other and with software overhead.

### Onboard SATA is split — 2× 6Gb/s and 4× 3Gb/s

The C204 PCH gives **two SATA 3.0 (6 Gb/s) ports and four SATA 2.0 (3 Gb/s)
ports**. That asymmetry decides which disks belong where.

| Link | Raw | After 8b/10b + protocol overhead |
|---|---|---|
| SATA 3.0, 6 Gb/s | 600 MB/s | ~550 MB/s |
| SATA 2.0, 3 Gb/s | 300 MB/s | **~275 MB/s** |

**The 12TB HUH721212ALE601s stream about 250 MB/s at their fastest**, on the
outer tracks, falling to roughly half that on the inner ones. So **a SATA 2.0
port does not bottleneck a 12TB spinner** — ~275 MB/s against a ~250 MB/s peak,
with the drive below that ceiling for most of its surface.

This inverts the intuition that the add-in card is the "fast" home for the array.
It is not. Onboard SATA2 gives each drive a **dedicated** ~275 MB/s link, where
the ASM1166 gives all six ports a **shared** ~1.0 GB/s at Gen2. Put the SSDs on
the two 6 Gb/s ports, where the difference is real — a SATA SSD does saturate
SATA 2.0 — and the spinners wherever is convenient.

The shared limit upstream of all six onboard ports is **DMI 2.0**, 4 lanes at
5 GT/s ≈ **2 GB/s** each direction. Four spinners at 250 MB/s is 1.0 GB/s, half
of it. Onboard is not the constraint.

### The ASM1166 link

The card is capable of **Gen3 x2**; §1 currently forces the slot to Gen2.

- Gen3 x2, 128b/130b encoding → **~1.97 GB/s**
- Gen2 x2, 8b/10b encoding → **~1.0 GB/s**

Roughly half, and the difference is encoding as much as clock. Four 12TB drives
reading at once is ≈1.0 GB/s — **essentially the entire Gen2 x2 budget** — so a
parity check or a SnapRAID sync with the array on this card at Gen2 may be
*link*-limited rather than disk-limited.

§6e is the test that could remove this constraint entirely.

### The ASM1064 link

A PCIe **x1** controller feeding four SATA ports — roughly **500 MB/s shared
across all four** at Gen2, which a *single* SATA SSD nearly saturates.

**Confirm what it actually negotiates before relying on it:**

```sh
sudo lspci -vv -d 1b21:1064 | grep -E "LnkCap|LnkSta"
```

If those four ports are all SSDs, that is a topology bottleneck no firmware
change will fix, and it needs to be on the record before anything else gets
blamed for it.

---

## 9. Reading a slow parity or scrub run: three candidate bottlenecks

**The array is 2 parity + 2 data**, not 1 + 3 — so it tolerates two simultaneous
failures, and the second-parity computation is a candidate bottleneck in its own
right. Both Unraid's Q parity and SnapRAID's second parity are Galois-field
arithmetic rather than the plain XOR used for the first, and both are markedly
more expensive.

The E3-1230 v2 is a 2012 Ivy Bridge part: four cores, SSE/SSSE3 and AVX, but
**no AVX2**. Both Unraid and SnapRAID ship AVX2 paths that this CPU cannot take,
so it falls back to SSSE3. **On this hardware the CPU is a genuine candidate for
the limiting factor, not a theoretical one.**

So a slow run has three plausible causes, and they are distinguishable if you
look while it runs:

| Limit | Signature |
|---|---|
| **PCIe link** (ASM1166 at Gen2 x2, ~1.0 GB/s) | throughput plateaus near 1.0 GB/s; CPU well below saturation; individual drives below their solo speed |
| **CPU** (second-parity Galois-field arithmetic) | cores pegged; aggregate throughput *below* both the link ceiling and the drives' combined capability |
| **Disks** | throughput ≈ sum of solo drive speeds; neither link nor CPU saturated |

**Capture CPU utilisation alongside throughput, or the number is
uninterpretable.** This is the single most common way to misdiagnose this
machine: all three limits are properties of the hardware, present regardless of
what software is computing the parity, and any of them will happily be blamed on
whatever changed most recently.

**Historical parity-check times are not comparable** to anything measured after
the disks move. Any figure remembered from before this project belongs to a
different topology.

---

## 10. USB: the C204 is EHCI-only

This board is a 2011 design. **The chipset has no USB3 at all** — USB3 exists on
this machine solely because of the ASM1042 add-in card.

That matters for anything hung off USB. An external enclosure on an onboard port
gets USB2, roughly **35 MB/s**; a BD-ROM reads about 54 MB/s at 12x, so ripping
is mildly slower and playback is unaffected. Also check whether an enclosure is
bus-powered: a slimline drive usually is, a full-height 5.25" unit will want a
brick.

The C204 exposes **two EHCI controllers** and splits ports between them:

| Controller | Physical | Note |
|---|---|---|
| `00:1a.0` EHCI #2 | **internal header** | also carries the BMC's virtual keyboard and mouse |
| `00:1d.0` EHCI #1 | rear panel / other | no BMC device |

The Unraid licence flash currently lives on the **internal header** (moved there
2026-08-07) — inside the case, not bumpable, not pullable. `lsusb` shows it
(`0781:5581`, SanDisk Ultra) sharing that bus with `0557:2221`, the ATEN Winbond
Hermon virtual HID.

Supermicro hides root ports with nothing behind them, so a slot's root port only
appears in `lspci` once it is populated. The board has **four PCIe slots,
visually confirmed identical**: two CPU-attached, one PCH-attached, one free.

> A dead end worth recording so nobody re-walks it: `lspci` shows an `00:1e.0`
> 82801 PCI bridge with a Matrox G200eW at `05:03.0` behind it, which looks like
> evidence of a legacy PCI slot. It is not — that is the WPCM450 BMC's onboard
> video on an internal PCI bus, which server boards routinely carry with no
> physical connector.

---

## 11. Bootloader: Dual — answered 2026-08-09

**The BIOS offers UEFI *and* legacy boot options.** Read out of the BIOS by the
owner during the LSI cold pass, rather than inferred from the board's age — which
is what this section previously had to do, since X9SCM UEFI support varies by BIOS
revision and this board's had never been checked.

**The revision, now checked: `2.3a`, build date `2021-01-06`** (Main tab, reported
`Supermicro X9SCL(+)/X9SCM` — the BIOS image is shared across that family, so it
does not print the `-F` suffix; the BMC is what identifies this as the `-F`).

⚠ **Do not record `2.15.1234` as the BIOS revision.** That is the AMI Aptio setup
utility's own core version, rendered along the bottom of every screen
(`Version 2.15.1234. Copyright (C) 2012 American Megatrends, Inc.`), and it is
identical across thousands of unrelated boards from that era. It caught us on
2026-08-09. The revision this section means is on the **Main** tab, next to
*Build Date*.

⚠ **A 2021 build on a 2011 board is almost certainly the last revision Supermicro
shipped**, which matters beyond bookkeeping: **"flash a newer BIOS" is not a
remaining lever.** If the ASM1166 will not train at Gen3 on `2.3a` (§6e), there is
no firmware upgrade left to rescue it, and the return rule in `DECISIONS.md`
applies with nothing further to try. ⟨Confirm against Supermicro's download page
before treating this as settled.⟩

**So take the Dual path.** NixOS boots UEFI from its own root disk under
systemd-boot, while the Unraid flash keeps booting legacy exactly as it does
today — the least disruptive option, and the one that keeps the fallback trivial.
~~If it must stay legacy-only, the host needs GRUB rather than systemd-boot.~~
That branch is dead; **the host does not need GRUB.**

The 1 MB BIOS boot partition is now belt-and-braces rather than insurance against
a live risk. Still 1 MB, still worth provisioning if the partitioning is scripted
anyway, but nothing depends on it.

⚠ **This does not answer whether the NVMe is bootable — that is a separate
question** (~~still open~~ — answered negatively below, 2026-08-31). UEFI support and an NVMe DXE driver in
firmware are independent: a 2011 board can offer UEFI and still not enumerate an
NVMe namespace as a boot target, because the standard postdates the firmware. So
§5.5's workaround stands until tested with the adapter physically installed —
**ESP on a SATA device, root and `/nix` on the NVMe.** It costs no port, and
systemd-boot only needs firmware to reach the ESP; the initrd loads `nvme` and
pivots.

#### ✅ Answered 2026-08-31 — the NVMe does not enumerate as a UEFI boot target

Tested during the actual install with the adapter physically installed: UEFI
itself works fine on this firmware (`UEFI: USB` boots the install media
successfully, confirmed as boot option #1), but the boot-option filesystem
browser never listed the NVMe as a candidate, across multiple attempts —
only the USB stick. The predicted failure mode landed exactly as described
above: a working UEFI implementation with no NVMe boot driver behind it.

**§5.5's workaround is now the actual layout, not a contingency.** ESP
moved onto a SATA-attached disk (`hosts/galactica/disko.nix`,
`hosts/galactica/MANUAL-STEPS.md` §2b) — root and `/nix` stay on the NVMe,
initrd loads `nvme` and pivots, exactly as anticipated. One refinement the
original workaround didn't specify: *which* SATA disk matters. It initially
landed on `midden` (the disk repurposed for disposable logs/build-scratch,
already connected at install time) as a stopgap, with a planned migration
to one of the special-vdev candidate disks once those are reconnected —
`midden` is explicitly expected to fail within about a year, and a disk
that's supposed to be safely disposable shouldn't also be the one thing the
whole machine's ability to boot depends on.

**The fallback that matters: the Unraid flash still boots this machine bare
metal.** Nothing in any NixOS install touches the flash or its boot entry. Keep
it ahead of, or trivially selectable against, the NixOS root disk in the boot
order — and **confirm that selection works over IPMI SoL**, since that is how you
will do it when you are not in the room.

---

## 12. Shakedown tests worth running before trusting the hardware

Cheap ASMedia cards behave differently under sustained load than at idle, and any
cabling or controller problem should surface while there is exactly one variable.
Run these **after** any recabling and **after** the firmware work, since firmware
moves ASPM and link behaviour.

**Watch for ATA/UDMA CRC errors throughout.** Those mean a cable, not a disk.

```sh
dmesg -w | grep -iE "ata[0-9]|link|reset|failed command"
```

**Baseline SMART attribute 199, `UDMA_CRC_Error_Count`, before and after.** It
counts link and cable errors specifically, so its delta is the cleanest available
signal about the controller and cabling rather than the drives:

```sh
for d in /dev/sdX /dev/sdY /dev/sdZ; do
  echo "== $d"
  sudo smartctl -A "$d" | grep -E "UDMA_CRC_Error_Count|Reallocated_Sector"
done
```

Then saturate **all drives on a controller at once** — the point is to load the
shared link, not each drive in isolation:

```sh
# One per drive, backgrounded, then wait. Run for hours, not minutes: the
# failure mode here is thermal and sustained, not instantaneous.
sudo fio --name=load --filename=/dev/sdX --rw=read --bs=1M --iodepth=32 \
  --ioengine=libaio --direct=1 --runtime=4h --time_based --group_reporting &
```

> ⚠ **`--rw=read` deliberately.** Live pool data is on several of these drives
> and a write test would destroy it. Read-only is sufficient: SATA link CRC
> errors surface on reads exactly as they do on writes, so a read-saturation test
> exercises the controller, the cable and the link — which is what is being
> tested. Only run write tests against a drive whose contents are genuinely
> expendable.

**Pass criteria:**

- [ ] `UDMA_CRC_Error_Count` unchanged on every drive — *any* increase means a
      cable or link problem, worth reseating and re-running before going further
- [ ] No ATA link resets, "hard resetting link", or failed commands in `dmesg`
- [ ] Aggregate throughput lands near the negotiated link ceiling rather than
      well under it, and the reason it does not is identified against §9

**New and drawer drives get burned in before they are trusted.** `badblocks -wsv`
on a blank drive, or `f3` (already in serenity's package set), plus a SMART long
test. `docs/DISK-DRAWER.md` covers why an untested spare is a guess.

---

## 13. Power draw — where the watts go, and which of them are reclaimable

This box runs 24/7 and has never had its consumption measured. Investigated
2026-09-10 from the desk: every number below is a datasheet estimate laid over
the measured inventory (`hardware-profile-2026-08-31.txt`, `HARDWARE-MAP.md`
§1/§4), **not a reading**. §13a says how to get real numbers, and it turns out
to be nearly free.

The question this section answers is deliberately narrow: *what can be given up
without giving up reliability?* §13d is the half of the answer that says "no".

### 13a. There is no wattmeter on this machine — and the pending UPS is one

The X9SCM-F's BMC has no PSU power sensor (no PMBus on this board; `ipmi-sensors`
gives fans, voltages and temperatures, never wattage), so §2's IPMI access cannot
answer this. The instrument is already queued for another reason: `MANUAL-STEPS.md`
§6 is waiting to make galactica the NUT server, and once `power.ups` is up,
`upsc ups` reports `ups.load` and — on most models — `ups.realpower`. That is the
before/after meter this whole section wants, arriving with work already on the
list.

`turbostat` is the second instrument and needs nothing at all: this generation
reports package power over RAPL, so the CPU half of §13c item 2 can be measured
today.

### 13b. The estimated idle budget

Idle, DC side, everything as it stands today. Ranges are honest uncertainty, not
load variation. Still every figure a datasheet estimate: **nothing here has been
measured**, including the one row that has since been collected.

| Item | Est. idle | Basis |
|---|---|---|
| Xeon E3-1230 v2 package | **8–28 W** | The spread *is* the finding — see §13c item 2 |
| Board + C204 + BMC (AST2300) + 82574L | 20–25 W | Platform floor; the BMC alone is ~5 W and is not optional |
| 4× 8 GB dual-rank DDR3-1333 ECC UDIMM | ~12 W | `dmidecode`: four dual-rank sticks at 1333 MT/s |
| 4× HGST He12 12 TB (`tank`), idle spinning | ~20 W | 5.0 W idle each |
| ~~4× `sidepool` spinners, idle spinning~~ | ~~~13 W~~ | ✅ **Pulled 2026-10-06** — §13c item 1, collected |
| 4× SATA SSD + 1× NVMe | ~3 W | Idle. The MX100 left with sidepool, so this row's count is now right; it was one device short before |
| LSI SAS2008 (Fujitsu D2607) | ~9 W | Fixed, independent of how many disks it drives — and it now drives two SSDs (§13c item 3) |
| ASM1064 + ASM1042 | ~2 W | |
| Chassis + CPU fans | 5–15 W | Unknown fan count and BMC fan mode (§13c item 4) |
| **DC subtotal** | **~77–117 W** | Was ~90–130 W before the pull |
| PSU conversion loss | +13–21 W | Assuming ~85 %; 420 W unit, so idle sits near a quarter load, where cheap supplies fall short of that. Make and model still unrecorded (`HARDWARE-MAP.md` §7) |
| **At the wall** | **~90–140 W** | ≈ 790–1,230 kWh/yr. Was ~105–155 W ≈ 920–1,360 |

### 13c. ✅ Worth doing, in order

#### 1. ✅ `sidepool`'s four disks were spinning for nothing — ~13 W, BANKED 2026-10-06

`MANUAL-STEPS.md` §9 step 2 closed their LUKS mappers on 2026-09-02, and step 3's
2026-09-03 note established that nothing on them is still needed. Nothing in the
running system references them. **But nothing spins a disk down on its own
either** — Linux arms no standby timer by default and these drives ship with
none, so all four have been idling at full RPM ever since. Their own counters
agree that this is their normal state: `Start_Stop_Count` is 23–35 on the three
WDs, i.e. they effectively never stop.

So §9 step 3 — "pull sidepool's drives during the next in-case session" — was not
only case tidiness. It was **the single largest reclaimable load on the machine**,
~13 W ≈ 115 kWh/yr.

✅ **Done 2026-10-06.** All four left the case, along with the written-off MX100,
in the same session that brought `h-YWAH` in as X4WE's replacement — which is the
consolidation the struck-through note below was arguing for. LSI ports 2–7 are
now empty. This is the only item in §13 that has actually been collected; §13b's
subtotal is updated for it.

⭐ **Pulling them does not cost the degraded-pool hedge.** §9's "keep sidepool's
disks as the zero-cost hedge" reasoning wants them available as an emergency
`zfs send` target if `tank` ever runs degraded. A drive in the drawer serves that
exactly as well as a drive spinning in the chassis, and arrives with less wear on
it. The hedge and the watts are not in tension.

~~⚠ It is no longer the first thing to do, though~~ — written 2026-10-02, when
§21 had just opened and the pull looked like it should wait behind the
replacement. It did not have to: both happened in one session, so the argument
was for a sequence that the event overtook.

⚠ **One residual, and it is the real cost of having done it.** §21's escalation
path copies the re-acquirable media onto sidepool's disks *before anything else*.
Those disks are now in the drawer, so that hedge costs a re-attach where it used
to cost a command. It remains a sound hedge — a drawer drive is as good a
`zfs send` target as a spinning one — but if §21 escalates while `tank` is still
one-tolerant, the screwdriver comes first. `MANUAL-STEPS.md` §21's escalation
trigger is the thing to watch, not this section.

The interim spin-down `MANUAL-STEPS.md` §17 used to carry is retired with the
disks; nothing left in the chassis is parkable without touching a live pool.

#### 2. The BIOS's idle configuration is unverified, and it is the biggest unknown — 10–20 W

**EIST is definitely on.** The 2026-08-31 profile's `lscpu` reports `CPU min MHz
1600 / CPU max MHz 3700` with `CPU(s) scaling MHz: 62%` — a live frequency
sitting between the floor and the turbo ceiling, which only happens with
SpeedStep enabled and a scaling driver loaded.

**What is not established is idle.** On this BIOS, `Advanced → CPU Configuration →
Power Technology` gates C1E and the package C-state limit separately from EIST,
and Supermicro server boards ship it at `Disable` or `Custom` about as often as
at `Energy Efficient`. An Ivy Bridge E3 that never leaves C1 idles roughly
15–20 W above one that reaches package C6 — on a 24/7 box, 130–175 kWh/yr riding
on a setup-screen toggle. That is why the CPU row in §13b spans 8–28 W.

⚠ **C-states are not ASPM.** §6c's warning about power management on this
platform is specifically about *PCIe link-state* power management on a budget
SATA controller. CPU C-states are a different mechanism on a different bus with
none of that history. Do not let §6c rule this out; it does not apply.

Read what the kernel actually gets (both tools live in the kernel package set,
`linuxPackages.cpupower` / `linuxPackages.turbostat`):

```sh
cpupower idle-info                       # driver, and which C-states are exposed
cpupower frequency-info | head -20       # intel_pstate or acpi-cpufreq, and the governor
turbostat --quiet --show PkgWatt,CPU%c1,CPU%c6,Pkg%pc6 sleep 60
```

Deep-idle residency near zero with `PkgWatt` in the twenties is the "restricted
in BIOS" signature; `Pkg%pc6` in the high tens with `PkgWatt` under ten is the
healthy one.

⚠ **Add whatever is found to §5's post-CMOS-clear checklist.** A battery change
wipes it, and it is exactly the kind of setting nobody re-checks.

#### 3. The LSI's slot has stopped paying for itself — ~9 W, and now the largest item left

⭐ **The precondition is met as of 2026-10-06**: with sidepool and the MX100 out,
LSI ports 2–7 are empty. With item 1 collected this is the biggest single
reclaimable load remaining, behind only item 2's unmeasured BIOS spread.

§7b put the card in to drive eight spinners at once. **It now drives two: the
BX500 pair in `tank`'s special vdev** — three for a day during §21's bay swap,
which put YWAH into X4WE's cage-A bay and X4WE onto YWAH's old loose lead. A
SAS2008 draws ~9–11 W whether it is feeding eight disks or two — the largest
*fixed* load on the machine after the CPU and the array.

⭐ **There is no gate left on this item, and this section said otherwise for a
fortnight.** It read that X4WE stays on the loose lead "until §21 step 10 pulls
it for the RMA", making step 10 the blocker. Step 10's own body has said the
opposite since 2026-10-12: *"Pulled and `HARDWARE-MAP.md` updated
2026-10-11."* Its box is open only because the `h-YWAH` **caddy label** is still
to print — a label, not a disk, and nothing to do with the card.
`HARDWARE-MAP.md` §3's initrd verification (first run 2026-10-25) is the
independent confirmation: nine disks, X4WE not among them, and only the two
BX500s on the LSI. So the ~9 W has been reclaimable since 2026-10-11; what
stands between it and the wall is the decision below, not a disk.

The port arithmetic even works out, and that same run confirms it from the
machine rather than from §4's map. The onboard C204's six ports are full
(`ata1` WD Blue, `ata2` midden, `ata3`–`ata6` the four He12s), so the two BX500s
need a controller — and §4's own bare-metal port budget already assumes
**onboard 6 + ASM1166 6, with the ASM1064 removed**: a layout with no LSI in it.

⚠ **This is a question for the in-case session, not a recommendation to pull the
card** — but it is a narrower question than it first looks, because the obvious
blocker is already closed:

- ✅ **The ASM1166 is proven, and §6e settled it on 2026-08-09.** It trains at
  **Gen3 x2 with no downgrade marker** — `LnkSta` equal to `LnkCap`, the card at
  its own ceiling — which is ~1.97 GB/s across its six ports. That is a
  comfortable home for a special vdev. (§4's controller table still carries the
  older "~1.97 GB/s *if* it trains Gen3" phrasing, written before the test;
  **§6e is authoritative**.) The `Width x0` reading in §4's slot table was the
  `Auto` run, and §6e's finding is precisely that `Auto` — the *absence* of an
  explicit setting — is the broken variable, not the generation being asked for.
- ⚠ **The ASM1064 is a poor fallback for this particular job**, if it is ever
  the candidate instead. §8: PCIe x1 Gen2, ~500 MB/s shared across four ports,
  "which a *single* SATA SSD nearly saturates". The special vdev carries all of
  `tank`'s metadata plus all of `tank/appdata` — the latency-critical device in
  the pool, not a bulk one.

**So the real trade is not "does the card work". It is a dependency swap.** The
LSI needs no BIOS state to be seen. The ASM1166 needs two settings held —
explicit `Gen X`, `Detect Non-Compliance Device Enabled` — and §1 is emphatic
that this is a landmine: a CMOS clear or a dead coin cell makes the card vanish
and presents as dead hardware. Moving the special vdev onto it spends ~9 W of
savings against that dependency.

⭐ **Which is an argument for doing all of this in one visit, not against doing
it.** §5 already wants the 2011-vintage coin cell replaced, and that is the
failure this dependency is exposed to; §5's checklist now carries the `Gen X`,
`Detect Non-Compliance Device` and (from this section) `Power Technology` rows
together. One trip with the case open covers the `sidepool` pull, the battery,
the BIOS settings and the controller swap — and each one makes the others safer
to have done.

⚠ Two things still genuinely unsettled, and they are physical: **the ASM1166 is
not currently installed** (§4 records it carrying nothing; the 2026-08-31 build
put all eight spinners on the LSI), and §7b's own open item is that **whether
the LSI runs hot under load has never been measured** — which is worth knowing
before deciding it is the card that stays.

#### 4. Fan mode — plausible, but this chassis has less headroom than it looks

The BMC exposes a fan mode the board holds independently of anything the OS does
(`ipmi-raw 0x00 0x30 0x45 0x00` to read on the FreeIPMI tooling §2 already
establishes). If it is sitting in Full Speed, moving to a managed mode is worth
5–10 W and a lot of noise.

⚠ **But the drives argue against it.** The He12s' SMART logs record lifetime
maxima of **52–57 °C** against a 60 °C spec limit. Those peaks are historical —
they cover the Unraid years and the migration's 21-hour copy-back — and the
2026-08-31 spot readings were a comfortable 33–37 °C. A fan-speed reduction is
precisely the change that turns a 55 °C peak into a 60 °C one, and §7b's own
still-open item is that *whether the LSI runs hot under load has never been
measured* — and it sits in the same air.

Verdict: the one item here that trades directly against disk life. **Not before
there is a sustained-load temperature baseline** — §12's read-saturation test
produces one as a side effect. ⚠ The resilver that made this acutely
bad finished 2026-10-12, so what is left is the standing thermal argument rather
than a live one — but a resilver is still the hottest this chassis gets, which is
worth remembering the next time a disk is replaced rather than re-derived then.

### 13d. ⚠ Rejected — recorded so they are not re-proposed

**Spinning `tank` down — as the stack stands today.** Nominally the biggest
number on the page: 4× He12 from 5.0 W idle to ~1.0 W standby is ~16 W. It does
not work *against the current layout*, for reasons that are structural rather
than tunable:

> ⛔ **DECIDED 2026-10-29: the array spins continuously.** §13f's seed tier was
> the one change that would have dissolved the first bullet; the owner's call is
> not to build it, so §13f is closed and this rejection now rests on a decision
> as well as on the layout. The other bullets are unchanged either way.

- **qBittorrent seeds out of `/tank/nixflix_media/downloads`.** That is a plain
  subdirectory of the media dataset, deliberately (`nixflix.nix`'s layout rule:
  hardlinks cannot cross datasets). A seeding client is a permanent trickle of
  random reads against the spinners.
- **RAIDZ1 has no idle members.** Any read touches every data disk in the vdev,
  so there is no partial win — it is all four or none. `DESIGN.md`'s spin-down
  row was written about the retired mergerfs/SnapRAID design, where per-disk
  spin-down was a real option; RAIDZ1 removed it.
- memory-alpha's Jellyfin mounts the library over NFS and runs its own scheduled
  scans, and the five *arrs run refresh/rescan tasks on theirs. Chaptarr and
  Audiobookshelf now do the same over `tank/books`.

⭐ The design already banked the version of this win that was available: **`tank/
appdata` lives on the special vdev's SSDs** (`DECISIONS.md` §7,
`MANUAL-STEPS.md` §10), so the *arr databases — much the busiest small-random
workload on the box — never touch a spinner at all. That was decided for
redundancy; the idle spinners are a side effect of it. Six of the seven apps
added since (ferdium, karakeep, partdb, homebox, spoolman, syncthing) follow the
same rule, and so do Memos and every service in the reading stack.

⚠ **Paperless-ngx is the exception, and it is a deliberate one.** Its live
`data`/`media` sit on `/tank/documents/paperless` — restored in place from the
Unraid instance rather than moved (`paperless.nix`, `MANUAL-STEPS.md` §15) — and
that `data` dir holds both the SQLite database and the Whoosh search index. So
there is now a small-random workload on the **spinners**, which is exactly what
the appdata decision had otherwise kept off them. Its consumption inbox is on
the NVMe, deliberately; the archive and index are not.

⚠ **The reading stack is a second exception, of a different kind.** Its *state*
follows the rule, but its *content* does not: `tank/books` — library, bookdrop
and staging — is its own dataset on the spinners, because `homelab:tier` is a
dataset property and books had to be able to carry their own
(`READING-STACK.md` §6). That is bulk data rather than Paperless's small-random
index, so it does not undo the appdata decision the way Paperless does; what it
adds is another thing that wakes a disk (§13e item 5).

**ASPM, and `powerManagement.powertop.enable`.** §6c is explicit: Ivy Bridge plus
a budget controller with newly-enabled link power management is the combination
that produces intermittent dropouts, and `LnkCtl` reads `ASPM Disabled` today.
The NixOS option is a wrapper around `powertop --auto-tune`, which turns ASPM on
across every device that will accept it, plus USB autosuspend and SATA link power
management. On a machine whose entire job is holding an array, that is trading
the thing being protected for the thing being saved. **This is the line the
request drew.**

**Disk APM (`hdparm -B`) on the He12s.** Their `Load_Cycle_Count` is 1,031–1,334
against 34k–47k power-on hours — about one head-unload per 35 hours, i.e. APM is
effectively off and they sit in full idle. An aggressive APM level buys perhaps
0.5 W per drive and starts accumulating load cycles on the four disks the pool is
least able to lose: RAIDZ1 tolerates one, and `MANUAL-STEPS.md` §9 records that a
~$350 replacement is explicitly *not* on the shelf. ~2 W is not worth spending
there.

~~⚠ And that one-disk tolerance is now spent in advance~~ — true 2026-10-02 to
2026-10-12, while `h-X4WE` was failing inside the pool. **The resilver onto
`h-YWAH` finished 2026-10-12 and X4WE is out of `tank`** (§21 steps 8–9), so the
tolerance is restored and the rejection goes back to resting on its own
arithmetic rather than on an emergency. It still has no cold spare behind it:
X4WE leaves under RMA, and whatever returns is a new disk, not a shelf spare.

**Setting `powerManagement.cpuFreqGovernor`.** Nothing to gain. `intel_pstate`
drives Ivy Bridge in active mode with `powersave` as its default governor, which
is already the efficient choice, and this generation has no HWP for the setting
to influence. Worth *reading* to confirm which driver is loaded — if it is
`acpi-cpufreq` rather than `intel_pstate` that is a signal about the BIOS, and
the fix is still in the BIOS, not in Nix.

**Anything involving suspend.** galactica is the fleet's DNS origin (with the
router as a sync replica), the NFS server memory-alpha mounts, and the
acquisition half of the media stack. There is no idle window to suspend into.

### 13e. Nine things independently wake a sleeping disk on this host

Written as the test any spin-down had to survive — all nine, or it looks like
it worked for half an hour and then quietly stops. ⭐ Since 2026-10-29 it is the
*reason* the array spins rather than a list to clear: three are fixed hours, one
lives on another machine, none is cheap to move. Kept because most are facts
about this host whatever it does with its disks, and because reopening §13f
means answering them again.

1. **smartd, every 30 minutes.** `modules/nixos/smart.nix` monitors with `-a`,
   which issues a full attribute read to every autodetected disk — spinning a
   standby drive straight back up. This is why `homelab.smart.standbyAware`
   exists; the module explains the flag. ⛔ **galactica no longer sets it**
   (2026-10-29): nothing here parks a disk, so the clause would be inert, and
   config that claims otherwise is worse than silence. The option stays in the
   module, default false.
   > ⚠ **The flag does not cover `-o on`**, which stays in the monitored
   > string. On some drives the firmware's armed offline-collection routine
   > spins the disk up by itself, which would defeat the spin-down from the
   > drive side, with smartd no longer the cause. Unverified here — watch the
   > skipped-poll log line and `Start_Stop_Count` on the first parked disk,
   > which is the cheapest test available and needs no extra tooling.
   > ⭐ **`-o on` has since earned its place.** `h-X4WE`'s 184 pending and 46
   > offline-uncorrectable sectors were found by the drive's own offline scan —
   > *not* by the 2026-10-01 scrub, which repaired 0 B (§21). Whatever the
   > directive costs in spin-ups, it is what noticed a member wearing out before
   > ZFS did. It is also why `-n standby`'s missing `,N` is tolerable only on
   > disks awaiting removal, and never on a live pool member.
   > ⚠ **The replacement does not report the same way.** `h-YWAH` has been a
   > `tank` member since the 2026-10-12 resilver, and its HPE firmware omits
   > SMART 197 and 198 altogether. devstat (GP log 0x04) carries
   > equivalents for 198, 199 and 5 — but **197, the pending-sector count that
   > flagged X4WE first, has no devstat equivalent at all**. Once YWAH joins
   > `tank`, the attribute that gave this pool its earliest warning is simply
   > absent on one of its four members, and scheduled self-tests are what is
   > left in its place. The gap is already observable rather than theoretical:
   > §21 step 3's acceptance check is written as "5/197/198 must all still read
   > 0", and YWAH's passing burn-in could only be recorded against 5/196 plus
   > the devstat counters. ⭐ **That gap is the stated reason `homelab.smart.selfTests`
   > now exists** (#162): a long test exercises the media the attributes cannot
   > report on, which is the one check that reaches YWAH's blind spot.
2. **The Scrutiny collector, daily at 01:00.** It runs privileged with every
   block device visible and sweeps them all, with no standby awareness and no
   per-device exclusion. One guaranteed spin-up per disk per day. The wear is
   negligible (one start/stop cycle a day against a 50k rating) — the problem is
   that **the drive does not go back down**, because nothing re-arms the standby
   timer. A spin-down meant to hold has to arm the drive's *own* timer
   (`hdparm -S`), not just issue one standby command.
   > Moved off the upstream midnight default so it lands in the same night-time
   > window as borgmatic's 01:30 rather than opening a second one. ⚠ That is
   > only true because the module now sets the container's `TZ`; the collector's
   > cron reads UTC otherwise, and a schedule written as local time fires hours
   > off with nothing visible to say so.
   > **Adjacent is not yet merged**, though: with a 10-minute standby timer the
   > disks would sleep at ~01:10 and wake again at 01:30. Closing the gap (01:25,
   > or a timer longer than the gap) folds the two into one wake — worth doing
   > when the spin-down is actually armed, not before.
3. **borgmatic, nightly at 01:30.** Its scope is property-driven
   (`org.torsion.borgmatic:backup=auto` — `BACKUP-BORG.md`). On the spinners
   that is `tank/documents` and `tank/photos/immich*`. The scope has since grown
   to `tank/appdata/{ferdium,karakeep,memos,partdb}` as well, but those are
   promoted datasets on the special vdev's mirror: they add archive time without
   adding a spin-up. ⭐ And `tank/books` is Protected rather than Precious
   (`SHARES.md` §5), so the reading stack's bulk content stays out of this
   entirely. Bounded, and unavoidable — but it is a nightly wake, so no
   spin-down plan gets a full 24-hour idle window.
   > ⟨Worth measuring rather than assuming: borgmatic's ZFS hook mounts each
   > snapshot at a fresh path per run, and borg's files cache is path-keyed. If
   > that defeats the cache, the nightly run re-reads the whole Critical +
   > Precious set instead of only changed files — the difference between a
   > metadata sweep and hours of spinning. `MANUAL-STEPS.md` §17 item 10.⟩
4. **Paperless-ngx**, whenever it is used or runs a periodic task. Its SQLite
   database and Whoosh index live on `/tank/documents/paperless` (§13d), so
   indexing, OCR of a consumed document, a sanity check or a classifier run all
   land on the spinners. Bursty rather than continuous — an unused Paperless is
   quiet — but it is not something a seed tier moves.
5. **The reading stack**, whenever a book is played, imported or fetched. Its
   *state* is on the special vdev with the rest of `tank/appdata`, which keeps
   it out of Paperless's class — but its **content is not**: `tank/books` is its
   own dataset on the RAIDZ1 spinners, because `homelab:tier` is a dataset
   property and books had to carry their own (`READING-STACK.md` §6).
   Audiobookshelf streams out of `/tank/books/library`, Suwayomi downloads manga
   into it, and Chaptarr's imports and Shelfmark's bookdrop land in the sibling
   directories. Bursty rather than continuous, like Paperless, and like
   Paperless not something a seed tier moves.
6. **NFS clients on other hosts**, which wake the array with nothing running on
   galactica at all. All three exports are on the spinners: the \*arr library,
   the hand-curated Jellyfin staging, and `tank/bambuddy_library` — which #155
   turned from an export with no confirmed consumer into memory-alpha's Bambuddy
   library. The first two were already implicit in §13d's scan caveat; the third
   is new, and it is a separate dataset, so no amount of metadata on the special
   vdev serves a content read from it.
   > ⚠ The hardest of the nine to reason about, because the access does not
   > appear in galactica's own process list — the waking process is on another
   > machine. `nfsstat -s` on the server and the client's own timers are where it
   > shows. #155 also makes the mount `wanted` rather than `required`, so
   > Bambuddy runs while galactica is down: absence of complaints is not evidence
   > the library is idle.
7. **smartd's own self-test schedule**, as of #162 — weekly short on Sundays at
   03:00 and monthly long on the 15th at 03:00, set by `homelab.smart.selfTests`.
   A long test on a 12 TB spinner runs for hours, so once a month this is the
   longest deliberate wake on the box. ⚠ And unlike item 1's poll, **no flag
   suppresses it**: a scheduled test has to spin the disk up to run, exactly as
   the armed offline collection does, so `standbyAware` cannot cover it — the
   module's option description says so.
   > ⭐ It is still the right trade, and it closes a gap rather than opening one.
   > The `-n standby` directive this section asked for comes without a `,N`
   > count, so a parked disk would otherwise go unchecked indefinitely; a
   > self-test schedule is what examines the media regardless. #162's own
   > reasoning is that X4WE's bad sectors were found only by the drive's offline
   > scan after ~5,600 power-on hours with no self-test — §21 is the case for it.
   > What it costs is a third fixed hour (03:00) that any spin-down plan has to
   > work around, alongside item 2's 01:00 and item 3's 01:30.
8. **The rest of the workload**, for `tank` — §13d, and §13f for the part of it
   that can be moved.
   > ⭐ **#206 bounded the seeding part of it without removing it.** qBittorrent
   > now stops a torrent at ratio 3.0 or 14 days, whichever comes first, and the
   > \*arrs remove it once stopped, so the swarm is a rolling window rather than
   > an ever-growing set. But a *bounded* continuous load is still a continuous
   > load: the window is always occupied, per-indexer Prowlarr limits override
   > the default, and one indexer seeds indefinitely by design. Nothing here
   > ages down to an idle pool on its own — which is why §13f is still the
   > change that would let `tank` sleep, and why the limits are a retention
   > policy rather than a spin-down.

9. **The Automatic Ripping Machine**, whenever a disc goes in — #272. Its job
   DB and state live on `tank/appdata/arm`, the SSD mirror, but `/tank/arm`'s
   raw, transcode and completed trees are on the spinners, so a rip writes bulk
   sequential data to `tank` for as long as it runs.

⚠ **The ATA standby timer is volatile.** `hdparm -S` does not survive a power
cycle or a controller reset. That was the second reason the durable answer for
`sidepool` was a screwdriver rather than a systemd unit — which is how it was
settled on 2026-10-06. The point survives the example: any spin-down armed this
way has to be re-armed after every reset, which is why §13f is about moving a
workload rather than about a timer.

### 13f. ❌ A separate seed tier — closed 2026-10-29, kept for the reasoning

⛔ **DECIDED AGAINST.** This was the one change that would have let `tank`
sleep. Nothing below is wrong; it is simply not being done, and it is kept so
the idea is not re-proposed from scratch. In the section's own terms the call is
easy to agree with: it is "necessary but not sufficient", it is the only item in
§13 needing new hardware and a copy instead of a hardlink on every \*arr import,
and §13e bounds the windows it could ever have bought — while §13c's two largest
remaining items need none of it. ⭐ It also drops a reliability cost rather than
buying one: no spin-up or load/unload accumulation on the four disks a
one-tolerance pool can least afford, which is §13d's APM argument.

**What would reopen it:** the spinners' continuous load changing shape — the
seed set leaving `tank` for other reasons, or Paperless's index and `tank/books`
both moving off. Then §13e is the list to re-answer. `MANUAL-STEPS.md` §17
items 6–9 retired with this section; item 10 stayed, for a non-power reason.

**The original analysis follows.** Its preconditions were §17 items 6–10.

§13d rejects `tank` spin-down because qBittorrent seeds out of
`/tank/nixflix_media/downloads`. That path is a plain subdirectory of the media
dataset *on purpose* — hardlinks cannot cross datasets, so the \*arrs' imports
would otherwise become copies (`nixflix.nix`'s layout rule). Move the seed set
onto its own device and the trickle of random reads stops; the accepted price is
that every import becomes a **copy** instead of a hardlink.

⚠ **This was written when seeding was the only continuous load on the spinners.
It no longer is.** Paperless-ngx's database and search index landed on
`/tank/documents/paperless` (§13d), so there is a second small-random workload
that a seed tier does not touch. That does not sink the idea — Paperless is
bursty where seeding is constant, so the idle windows still open — but it does
mean the seed tier alone buys *shorter* windows than this section originally
implied, and that §17's measurements should be read against a Paperless that is
actually in use.

That price is smaller than it sounds: an import is one sequential write that
spins the pool up for a couple of minutes and lets it go again. The continuous
load is what blocks spin-down, not the occasional one.

⭐ **The reading stack has since made the same trade deliberately, which is the
closest thing to evidence this section has.** `tank/books` is its own dataset, so
every Chaptarr and Shelfmark import across it is already a copy rather than a
hardlink — `reading-acquisition.nix` calls that out as intended and "cheap for
books". The hardlink objection therefore applies to nixflix alone, not to the
box as a whole, and one half of the stack is already running on the arrangement
§13f proposes for the other.

The same merge also widens what a seed tier would cover: the reading services
share nixflix's qBittorrent *and* its `downloadsDir`, so book and manga torrents
seed out of `/tank/nixflix_media/downloads` alongside the media ones. Moving
that directory moves all of it.

⭐ **#206 bounded the seed set, which changes this section's arithmetic rather
than its conclusion.** The default share limits stop a torrent at ratio 3.0 or
14 days, whichever is first, and the \*arrs then remove it. Two consequences,
pulling opposite ways:

- It does **not** remove the need for a seed tier. A rolling 14-day window is
  permanently occupied, per-indexer limits override the default, and one indexer
  seeds indefinitely — so the continuous trickle of random reads off the
  spinners persists.
- It does make the device easier to pick. Both tables below were sized against
  an unbounded seed set; against a bounded one the total converges and the
  concurrent count stops growing, which pushes §17 item 7 toward its "a few
  dozen" end and so toward `h-SDCP` over a bought SSD. ⚠ Only once the window
  has turned over, though — §17 items 6–7 carry the timing.

It also makes the import-is-a-copy price easier to pay. With the downloads on
their own device, the \*arrs' removal of a stopped torrent is what reclaims that
device's space; against an unbounded seed set a 2 TB tier fills and stays full,
so the retention policy is part of what makes 2 TB plausible at all.

#### What it does and does not buy

| | |
|---|---|
| Removes | The largest and steadiest toucher of the spinners |
| Does **not** remove | §13e's other seven — smartd (fixed), the Scrutiny sweep (**not** fixed), borgmatic's nightly window, Paperless's index and database, the reading stack's content on `tank/books`, the three NFS exports memory-alpha mounts, and smartd's 03:00 self-test schedule |
| Untested | Whether Jellyfin's and the \*arrs' scheduled scans stay metadata-only. All metadata is on the special vdev, so a stat-walk of an unchanged library *should* be served from SSD + ARC without waking a spinner — plausible, unverified, and decisive |

So this is **necessary but not sufficient**. Two config items stand between it
and a pool that actually sleeps: the Scrutiny collector needs standby awareness
or a re-arm, and the scan behaviour needs confirming.

#### Candidate devices

`h-SDCP` (the drawer's WD Blue WD20EZRZ, 2 TB, CMR, made 2017) against a bought
2 TB SATA SSD:

| | `h-SDCP` | 2 TB SATA SSD |
|---|---|---|
| Saved while `tank` sleeps | −16 W | −16 W |
| Cost of the seed tier itself | +3.3 W | +0.5 W |
| **Net** | **≈ −12.6 W** | ≈ −15.5 W |
| Money | none — already owned | ~$100–150 |
| Concurrency | ~75–100 IOPS; a large swarm is seek-bound | not a constraint |
| Age | 9 years, never burned in | new |

⭐ **On watts alone the spinner wins and it is not close.** The SSD's extra ~3 W
is ~25 kWh/yr — call it $7 at local rates, against $100–150. Fifteen-plus-year
payback.

⚠ **The argument for the SSD is not power, it is the other two rows.** A single
5400-class disk serving a large actively-seeded swarm is seek-bound, which caps
upload *and* contends with in-flight download writes; and this design makes the
seed tier the one device that is permanently awake, so picking the oldest disk in
the building for that role puts the most duty on the most likely thing to fail.
Neither objection bites at a few dozen torrents. Both bite at several hundred —
hence §17 item 7.

⭐ **`h-SDCP` is genuinely uncommitted.** Its only other candidacy was
`DESIGN.md` §5's 2 TB photo-tier mirror, which is dead twice over: its proposed
partner `h-8742` was designated archival 2026-08-08 for the SMART-write firmware
defect, and the whole two-disk btrfs photo tier was superseded when photos landed
on `tank/photos/immich*` in the ZFS array. Nothing live is waiting on this disk.

#### If it gets built

- **ext4, not btrfs.** Torrent writes on a CoW filesystem fragment savagely
  without `chattr +C` on the target directory. midden is the precedent — both
  its partitions are ext4 + `noatime`.
- **LUKS via the stage-2 crypttab**, sops keyfile, `nofail` — the `cryptlogs`
  pattern exactly.
- **No redundancy, on purpose.** Downloads are reacquirable by definition, so a
  single disk is the right risk profile: a failure costs re-downloading and the
  seed history, not data.
- **Ports and bays fit after the `sidepool` pull**, which frees four 3.5"
  positions and four ports; that puts the machine at eight SATA devices against
  onboard 6 + the HBA. Before the pull it does not fit.
- **2 TB is a ceiling, not headroom** — §17 item 6 is what says whether it
  clears the seed set at all.
