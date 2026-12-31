# lovelace-exp — manual steps

Owner steps that config can't do. Pending items are numbered checkboxes;
history stays prose.

## #288 Induction — from memtest to first unattended reboot

The PR that adds this host brings these steps. Steps 1–4 come before
anything is installed.

⚠ **The NanoKVM is the fleet's only one.** It stays on lovelace-exp until step 13
passes. After that, the only way to unlock is initrd SSH on port 2222.

### Before install

1. [ ] Log it in `fleet-inventory`: full serial, seller, order #, price paid,
   invoice and warranty (write "none" if secondhand), label photo. Record the
   external PSU's output V/A/W, tip type, maker, and whether its label names
   this machine.
2. [ ] Let memtest finish at least one full clean pass. Overnight is better.
3. [ ] Optional: a BIOS update. There's no Windows on the box, and Lenovo's
   updaters are Windows `.exe`s.
   - Read the current version from the UEFI setup screen, or from
     `dmidecode -t bios` in the installer.
   - Compare it with Lenovo's support page for the model, and update only if
     a listed fix matters for this box.
   - To update, first try `fwupdmgr get-updates` from the installer. If LVFS
     doesn't carry this board, boot a WinPE image through the NanoKVM's image
     mount and run the `.exe` there.
4. [ ] UEFI settings:
   - Secure Boot **off**, because the fleet uses systemd-boot.
   - USB boot **on**.
   - **After Power Loss → Power On**.
   - Wake-on-LAN on, if offered.

### Install

5. [ ] Boot the NixOS 26.05 installer from the NanoKVM's image mount. The ISO
   is already loaded there, and the board sees it as a USB mass-storage
   device. Pick it from the one-time boot menu (F12 on most IdeaCentres).
6. [ ] Run the survey. Copy the results into `HARDWARE-MAP.md` §1 with
   serials masked:
   ```bash
   sudo dmidecode -t system | grep -E 'Manufacturer|Product|Version|Serial'
   lsblk -o NAME,SIZE,MODEL,SERIAL,TYPE
   ls -l /dev/disk/by-id/ | grep ata
   lspci -nn
   ip -br link
   readlink -f /sys/class/net/<nic>/device/driver
   ```
7. [ ] Clone the branch and partition. First set `device` in `disko.nix` to
   the SSD's full `/dev/disk/by-id/ata-…` path (the full serial stays in the
   `.nix` file):
   ```bash
   nix-shell -p git --run 'git clone -b feat/lovelace-host https://github.com/zjones-xyz/nixos-config'
   cd nixos-config
   sudo nix --experimental-features 'nix-command flakes' run github:nix-community/disko -- --mode disko ./hosts/lovelace-exp/disko.nix
   ```
8. [ ] Run `sudo nixos-generate-config --no-filesystems --root /mnt`. Fold
   its module lists into `hardware-configuration.nix`. Replace the fake UUIDs
   with values from `lsblk -f`: the LUKS partition and the ESP.
9. [ ] In `configuration.nix`, uncomment the initrd NIC line and fill in the
   driver from step 6. It is probably `r8169`, but confirm it.
10. [ ] Create the initrd SSH host key. It goes inside `/mnt`, because
    `nixos-install` reads it from within the chroot:
    ```bash
    sudo mkdir -p /mnt/etc/secrets/initrd
    sudo ssh-keygen -t ed25519 -N "" -f /mnt/etc/secrets/initrd/ssh_host_ed25519_key
    ```
11. [ ] Run `sudo nixos-install --flake .#lovelace-exp`. Unmount the ISO in the
    NanoKVM, then reboot. If it's left mounted, the board can boot back into
    the installer instead of the SSD.
12. [ ] Commit steps 6–9 to the branch. Push from pegasus, since the installer
    has no push key.

### First boot

13. [ ] Check the unlock path: reboot, then unlock from pegasus over
    `ssh -p 2222` without touching the console. Don't move the NanoKVM until
    this works.
14. [ ] Set up sops:
    - Get the host key with `ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub`.
    - Add `&lovelace-exp` and a `secrets/lovelace-exp.yaml` creation rule to
      `.sops.yaml` (admin, admin-pegasus, lovelace-exp).
    - Create the file directly, as galactica did. There is no placeholder to
      `updatekeys`.
15. [ ] Add a DHCP reservation and the AdGuard rewrite `lovelace-exp.internal`, as
    a `[lovelace-exp/dns/dhcp]` PR.

### Deploying from then on

Build on pegasus, not on the A9 (DECISIONS.md §3):

```bash
nixos-rebuild switch --flake .#lovelace-exp --target-host z@lovelace-exp.internal --sudo
```
