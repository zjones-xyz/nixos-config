# lovelace-exp — hardware map

What is in the box. Naming and labelling rules live in
`docs/DISK-LABELLING.md`. Serials are masked (`*` plus the last four
characters). Full records are in `fleet-inventory`.

Dates are UTC.

---

## 1. System

⚠ **Pending the install survey** (MANUAL-STEPS §#288 step 6). The rows below
are what's known before install.

| Item | Value |
|---|---|
| Model | Lenovo IdeaCentre (exact model TBD from `dmidecode`) |
| Serial | TBD |
| CPU | AMD A9-9425 (Stoney Ridge): 2C/2T, 15 W |
| GPU | Radeon R5 (integrated, `amdgpu`). Unused; the host is headless |
| RAM | 8 GB. memtest started 2026-12-02 |
| NIC | TBD (model, MAC, driver). The driver goes in `configuration.nix` |
| Console | The fleet's one NanoKVM, attached only during bring-up |

## 2. Disks

| ID | Device | Size | Serial | Role | FS | Enc. |
|---|---|---|---|---|---|---|
| TBD | SATA SSD (model TBD) | 120 GB | TBD | **Root** | LUKS → btrfs | **yes** |

It has one disk, so there's nothing to tell apart and nothing to label
physically. The ID is only for inventory.
