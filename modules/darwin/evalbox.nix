{ pkgs, ... }:

# ── Eval sandbox, from the Mac ───────────────────────────────────────────────
# The VMs and `evalbox` itself live on pegasus (modules/nixos/eval-sandbox).
# Here: the `eval-<task>` SSH names, and an `evalbox` that opens VS Code
# locally and passes every other command over SSH.
let
  pegasus = "z@pegasus.internal";
  remote = "/usr/bin/ssh ${pegasus} evalbox";

  # ssh comes from macOS, not nixpkgs, so Keychain options in ~/.ssh/config
  # keep working.
  evalboxCode = pkgs.writeShellApplication {
    name = "evalbox-code";
    text = builtins.readFile ../nixos/eval-sandbox/evalbox-code.sh;
  };

  evalbox = pkgs.writeShellApplication {
    name = "evalbox";
    runtimeInputs = [ evalboxCode ];
    text = ''
      if [ "''${1:-}" = code ]; then
        shift
        exec evalbox-code "$@"
      fi
      [ $# -gt 0 ] || set -- help
      # Runs on pegasus: paths in arguments, and in what it prints, are there.
      # shellcheck disable=SC2029
      exec /usr/bin/ssh -t ${pegasus} "evalbox $(printf '%q ' "$@")"
    '';
  };
in
{
  environment.systemPackages = [ evalbox evalboxCode ];

  programs.ssh.extraConfig = import ../nixos/eval-sandbox/ssh-config.nix {
    proxyCommand = "${remote} connect %n";
    knownHostsCommand = "${remote} hostkey %H";
  };
}
