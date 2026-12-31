# Post-quantum migration: sops and SSH

Moving the fleet's secrets and SSH sessions to post-quantum (PQ) cryptography,
so that traffic and ciphertext recorded today can't be decrypted later by a
quantum computer ("harvest now, decrypt later").

Phase 1 is the PR that added this file (#297). Phases 2–4 are follow-ups,
listed in order at the end.

---

## 1. What is at risk, and what isn't

Quantum computers break the **public-key** parts: X25519, Ed25519, RSA,
ECDSA. Symmetric ciphers (AES-256-GCM, ChaCha20) are fine. Two things here
are exposed to recording now and decrypting later:

- **sops files.** This repo is public. Each `secrets/*` file encrypts its
  values with an AES-256-GCM data key (fine), then wraps that data key once per
  recipient with X25519 (not fine). Anyone who has cloned the repo already
  holds every past version.
- **SSH sessions.** A session is only as strong as its key exchange. The most
  valuable session in the fleet is the initrd unlock: `luks-unlock-remote.sh`
  types the LUKS passphrase over it.

**Signatures are not exposed this way.** Host keys and user keys only have to
resist forgery *at the moment of connecting*; a recording gives an attacker
nothing to forge later. Moving them is phase 4, the least urgent.

| Item | Before | After |
|---|---|---|
| sops host identity | X25519, from the SSH host key (`ssh-to-age`) | ML-KEM-768 + X25519 age key, `/var/lib/sops-nix/key.txt` |
| sops admin identities (serenity, pegasus) | X25519 | ML-KEM-768 + X25519 (`age-keygen -pq`) |
| sops data key | AES-256-GCM | unchanged, but **replaced** (phase 2: committed copies are wrapped classically) |
| sshd + initrd sshd key exchange | ML-KEM preferred, classical allowed | ML-KEM / sntrup hybrids **only** |
| SSH host keys | RSA, Ed25519 | + ML-DSA-44 + Ed25519 hybrid |
| SSH user keys | RSA (serenity), Ed25519 (pegasus) | ML-DSA-44 + Ed25519 (phase 4) |

## 2. What was checked, 2026-12-05, against the pinned flake

- age 1.3.2 `age-keygen -pq` and sops 3.13.3 encrypt and decrypt with
  `age1pq1…` keys. sops-nix's activation binary (`sops-install-secrets`,
  vendoring sops 3.13.3 / age 1.3.1) decrypts a PQ-only file from a PQ key file.
- sops will mix PQ and classical recipients in one file (it wraps per
  recipient), but such a file is still classically breakable. So phase 2
  swaps every recipient at once. The staging happens on the hosts instead:
  in phase 1 they hold both identities, so either kind of file decrypts.
- `sops updatekeys` reuses the existing data key; only `sops rotate` makes a
  new one (sops source: `updatekeys.go`, `rotate.go`). Both work on the binary
  `galactica-array.key`.
- OpenSSH 10.6p2 (fleet): with this PR's sshd settings, a test sshd accepted
  ML-KEM and sntrup (`@openssh.com` name, the macOS 9.x shape) clients and
  refused a curve25519-only client. ML-DSA-44 + Ed25519 worked for both host
  and user keys. The ML-DSA algorithm has been on by default since OpenSSH 10.6
  (2026-10-06); 10.4 had an experimental `@openssh.com` version.
- A 10.6 client learns a new host key through `UpdateHostKeys` on its
  **second** connection to an already-known host, not the first. Even then it
  keeps preferring Ed25519 unless configured otherwise. Preferring ML-DSA
  before the key has been learned fails with `REMOTE HOST IDENTIFICATION HAS
  CHANGED`. Phase 4's ordering exists because of this.

## 3. Not covered

- **Tailscale / WireGuard**, including the Proton WireGuard config:
  Curve25519 tunnels. Not checked here.
- **Beszel** hub-to-agent: its own Go SSH server, not sshd.
- **BorgBase**: borgmatic's client offers ML-KEM first, but BorgBase's
  server has to support it. The data is borg-encrypted (symmetric) before it
  travels anyway. OpenSSH 10.6 logs a `WarnWeakCrypto` warning when a
  connection falls back to a classical exchange.
- **GitHub SSH**: keep Ed25519 keys there unless GitHub accepts ML-DSA.
- **TLS** (Traefik, browsers): Go and current browsers negotiate
  X25519MLKEM768 by default. Not checked host by host.

---

## 4. Procedure

### Phase 0: before merging #297

1. [ ] **Every SSH client that logs in to a fleet host must offer a PQ key
   exchange**, or the switch locks it out. On serenity, and on every other
   client (phone or tablet apps, scripts on other machines), this must print
   at least one line:

   ```sh
   ssh -Q kex | grep -E '^(mlkem768x25519-sha256|sntrup761x25519-sha512(@openssh\.com)?)$'
   ```

   OpenSSH 8.5 or later passes. NixOS hosts run 10.6. A client that fails
   either gets upgraded, or that host keeps a classical fallback (append
   `"curve25519-sha256"` to `KexAlgorithms` in `modules/nixos/common.nix`).
2. [ ] **Admin PQ keys.** On serenity and on pegasus, as z, check age is ≥ 1.3
   (`age-keygen --help | grep -- -pq`), then append a new key next to the old
   one. sops tries every identity in the file. The public key goes to stderr:
   note it for step 7.

   ```sh
   age-keygen -pq >> ~/.config/sops/age/keys.txt
   ```

   Back the new private key up wherever the old one's backup lives. Keep the
   old key in the file until step 13.

### Phase 1: merge #297 and switch every host

3. [ ] Merge, then switch in this order: pegasus (local console), memory-alpha,
   galactica. Keep one SSH session open across each switch and open a fresh one
   before closing it. hopper and hamilton pick this up on their next switch or
   first boot.
4. [ ] On each switched host:

   ```sh
   sudo age-keygen -y /var/lib/sops-nix/key.txt | cut -c1-7   # age1pq1
   ls /etc/ssh/ssh_host_mldsa44_ed25519_key.pub
   ```

   The switch must print no `sops-install-secrets` error. If the host key is
   missing, run `sudo systemctl start sshd-keygen` and then
   `sudo systemctl restart sshd`. From serenity and from pegasus:

   ```sh
   ssh -v <host> true 2>&1 | grep 'kex: algorithm'   # mlkem768x25519… or sntrup761…
   ```

5. [ ] **LUKS hosts (memory-alpha, pegasus, galactica):** the initrd sshd
   gets the PQ-only list in its next boot image. At each host's next planned
   reboot, unlock as usual (`unlock-*`). The machine running the unlock passes
   step 1, but have the NanoKVM or a console on that host anyway: the first
   PQ-only unlock is exactly the boot a mistake would strand.
6. [ ] From pegasus (10.6), connect to each host **twice** so `UpdateHostKeys`
   records its ML-DSA key. Then this prints a non-zero count for each host:

   ```sh
   ssh-keygen -F <host> | grep -c mldsa44
   ```

### Phase 2: PQ recipients, new data keys (one follow-up PR)

Start only after every host with a sops file has finished phase 1.

7. [ ] Collect the host public keys:
   `ssh <host> sudo age-keygen -y /var/lib/sops-nix/key.txt` for memory-alpha,
   pegasus and galactica.
8. [ ] On a branch, in `.sops.yaml`, replace the *value* of `&admin`
   (serenity's new key), `&admin-pegasus`, `&memory-alpha`, `&pegasus` and
   `&galactica`. Anchors and rules stay as they are. hopper and hamilton keep
   their placeholders until enrolled (their `DEPLOY.md` §2).
9. [ ] Re-encrypt every file, on serenity or pegasus (old and new admin keys
   both loaded):

   ```sh
   for f in secrets/*; do sops updatekeys -y "$f" && sops rotate -i "$f"; done
   ```

   ⚠ Both commands, in this order. `updatekeys` alone wraps the **same** data
   key for the new recipients, and the X25519-wrapped copy of that key is
   already public in git history.
10. [ ] Confirm nothing classical is left. Every count must be on an
    `age1pq1` line:

    ```sh
    grep -ho 'recipient.\{0,4\}age1[0-9a-z]\{3\}' secrets/* | sort | uniq -c
    ```

    Then on each host, from a checkout of the branch, decrypt with the PQ
    key alone:

    ```sh
    sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops decrypt secrets/<host>.yaml >/dev/null && echo ok
    ```

11. [ ] Code, in the same PR:
    - `modules/nixos/sops-age-pq.nix`: add `sops.age.sshKeyPaths = [ ];`.
      Deleting the host lines alone isn't enough: sops-nix's default is the
      host's Ed25519 key.
    - Delete `age.sshKeyPaths = [ … ];` and the "stays only until phase 2"
      comment from the five `hosts/*/configuration.nix`.
    - `sops-hostkey` in `common.nix`: drop the `ssh-to-age` half and its
      `SOPS_AGE_SSH_PRIVATE_KEY_FILE` note. `SOPS_AGE_KEY_FILE` alone remains.
    - Drop the "until phase 2" warnings in `.sops.yaml` and CLAUDE.md
      (Secrets).
12. [ ] Merge, switch every host, and check that no switch reports a
    `sops-install-secrets` error.
13. [ ] Retire the old admin keys from `~/.config/sops/age/keys.txt` on
    serenity and pegasus, once nothing else is encrypted to them. Check the
    other repos first (`fleet-inventory`, anything else using sops).

### Phase 3: replace secret values that will outlive the old encryption

Phase 2 protects what is committed from now on. Every value committed before
it stays in public history, wrapped classically, forever. A value needs
replacing only if it will still matter when a large quantum computer exists.
Nobody knows when that will be; most estimates say the 2030s.

14. [ ] **LUKS keyfiles:** galactica's `luks/middenKeyFile` and
    `secrets/galactica-array.key`. An attacker also needs the disks, so this
    matters for any disk that leaves the house (RMA, sale, the disk drawer).
    Add a new key with `cryptsetup luksAddKey` on every member, switch, unlock
    with it, *then* `luksKillSlot` the old one. Do this as its own PR with its
    own `MANUAL-STEPS.md` section: a mistake here locks the array.
15. [ ] **Borg passphrases** (`borgmatic/passphrase` on galactica,
    memory-alpha and pegasus): `borg key change-passphrase`. Exposure also
    needs the repository itself.
16. [ ] **Private keys:** the three `borgmatic/ssh_key` entries and pegasus's
    `ssh/z_ed25519`. Generate new pairs. z's can become the ML-DSA key from
    step 18.
17. [ ] **Everything else** (Cloudflare, *arr API keys, app secrets, Tailscale
    auth key): replace at the next natural occasion. Anything effectively
    permanent belongs with 14–16. ⚠ Some keys encrypt stored data
    (`arcane/encryptionKey`, `paperless/secretKey`, `homebox/apiKeyPepper`).
    Read the app's docs before changing those, or stored data becomes
    unreadable.

### Phase 4: SSH authentication keys (signatures)

Least urgent, as explained in section 1: nothing recorded today helps an
attacker here.

18. [ ] **User keys.** On pegasus: `ssh-keygen -t mldsa44-ed25519 -C z@pegasus`.
    Store the private key in `secrets/pegasus.yaml` as
    `ssh/z_mldsa44_ed25519`, with path `/home/z/.ssh/id_mldsa44_ed25519`,
    like `ssh/z_ed25519`. Add the public key to both `authorizedKeys` lists:
    `common.nix` and `luks-remote-unlock.nix`. Serenity's built-in ssh is
    older than 10.6, so it can't use these keys yet. Decide between
    nixpkgs `openssh` through Home Manager there (macOS's `UseKeychain` then
    becomes an unknown option) and an Ed25519 key that at least replaces the
    RSA one.
19. [ ] **Prefer ML-DSA host keys**, only after step 6 shows every host
    learned: in `common.nix`, `programs.ssh.extraConfig` with
    `Host *.internal` / `HostKeyAlgorithms ^ssh-mldsa44-ed25519`.
20. [ ] **initrd host keys.** On each LUKS host *first*:
    `sudo ssh-keygen -t mldsa44-ed25519 -N "" -f /etc/secrets/initrd/ssh_host_mldsa44_ed25519_key`.
    *Then* add that path to `hostKeys` in `luks-remote-unlock.nix`. A path
    missing on any host fails that host's switch.
21. [ ] Once the new keys work everywhere, initrd unlock included, remove the
    RSA and old Ed25519 public keys from both `authorizedKeys` lists.
