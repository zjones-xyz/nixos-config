# lovelace-exp — decision log

Each entry gives **decision → alternatives → rationale.** The companion
documents are `HARDWARE-MAP.md` (what is in the box) and `MANUAL-STEPS.md`
(owner steps).

Dates are UTC.

---

## 1. Name and role: an x86 canary first, Home Assistant later

**lovelace** follows the computing-pioneer names the Pi canaries already use
(hopper, hamilton). The **`-exp`** suffix marks the host as experimental:
nothing on it is relied on yet. When it gets a production loadout, it will be
renamed to plain `lovelace`, probably with a reinstall. That means a new
hostname, flake attribute, `hosts/` directory, sops file and rule (a reinstall
also brings a new host key), DNS rewrite and DHCP reservation.

The host runs the fleet's shared base (`common.nix`,
`btrfs-snapshots.nix`, `luks-remote-unlock.nix`) and almost nothing else. It
gets switched first on `[all] …` flake-pin bumps.

*Alternatives:* leave canary duty with the Pis.

*Why:* the Pis are aarch64, run their own kernel pin (`rpi-common.nix`), and
are powered off (hopper DECISIONS §5). A broken x86 kernel, systemd or
nixpkgs module would get past them. With few services on top, a failure here
points at the bump, not at a service.

**Home Assistant is the expected next role**, but nothing is decided yet. When
it lands, it ends the "almost nothing else" part. Revisit §2 at that point.

## 2. LUKS root with initrd SSH unlock, not TPM or plaintext (2026-12-02)

*Alternatives:*
- TPM2 auto-unlock. Whether the board's fTPM works is still unconfirmed.
- No encryption.

*Why:* every other fleet root is LUKS. A canary that differs from the hosts it
protects tests less. TPM enrolment (`systemd-cryptenroll --tpm2-device=auto`)
can be added later without reinstalling.

*Cost:* every reboot and every power cut needs a person to unlock. A canary
can live with that. A Home Assistant box that must come back after an outage
may not, which is why §1 says to revisit this.

**initrd SSH is the real unlock path, not the NanoKVM.** The fleet has one
NanoKVM, and it moves between hosts. That is why MANUAL-STEPS gates moving it
on a successful port-2222 unlock.

## 3. Build elsewhere; zram for the evaluator

The A9-9425 has 2 cores, 2 threads and 8 GB of RAM. `nrs` on the box works,
because nearly everything comes from cache.nixos.org, but evaluation alone is
slow and uses a lot of memory. Deploys run from pegasus with
`--target-host`. `zramSwap` covers evaluation peaks.

The fleet binary-cache and deploy-tooling ideas would both help here. Neither
is built yet.

## 4. Deferred until after first boot: sops file, monitoring, Tailscale

- `secrets/lovelace-exp.yaml` and its `.sops.yaml` rule wait for the real host
  key, as galactica's did. Nothing needs a secret yet.
- `beszel-agent` and `scrutiny-collector` need per-host tokens from sops.
- `tailscale.nix` is shaped like hopper's exit node, so importing it as-is
  would make this host advertise itself as an exit node.
