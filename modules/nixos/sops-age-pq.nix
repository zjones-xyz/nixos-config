{ config, pkgs, lib, ... }:

let
  keyFile = config.sops.age.keyFile;
in
{
  # ── Post-quantum sops identity ──────────────────────────────────────────────
  # Each host decrypts with its own hybrid ML-KEM-768 + X25519 age key
  # (`age1pq1…`). The SSH-host-key identity can't be made PQ: ssh-to-age only
  # yields X25519. sops-nix's generateKey runs plain `age-keygen`, so its script
  # is replaced by the -pq one; keeping its name keeps it ordered before
  # setupSecrets and setupSecretsForUsers. Rollout: docs/PQ-MIGRATION.md.
  sops.age = {
    keyFile = "/var/lib/sops-nix/key.txt";
    generateKey = true;
  };

  system.activationScripts.generate-age-key = lib.mkForce (lib.stringAfter [ ] ''
    if [[ ! -f ${lib.escapeShellArg keyFile} ]]; then
      echo generating post-quantum sops age key...
      install -d -m 0700 "$(dirname ${lib.escapeShellArg keyFile})"
      ${pkgs.age}/bin/age-keygen -pq -o ${lib.escapeShellArg keyFile}
    fi
  '');
}
