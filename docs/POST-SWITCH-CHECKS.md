# Post-switch checks (`fleet-smoke`)

`fleet-smoke` checks a host after a switch and prints one `PASS`, `FAIL` or
`SKIP` line per check. It exits non-zero if any check failed. It comes from
`modules/nixos/fleet-smoke.nix`; a host opts in with
`homelab.fleetSmoke.enable = true`.

```bash
ssh galactica fleet-smoke
```

It re-runs itself under `sudo`, which needs no password on the fleet. Each
check is on when the host runs the service it probes, so the module rarely
needs more settings than `enable` and, on a desktop, `user`.

## What it checks

| Host | Check |
|---|---|
| every host | No failed system units. |
| galactica | Every Traefik router is enabled, and every `Host()` route on `websecure` answers without a 5xx. |
| galactica | FlareSolverr is ready. |
| galactica | Prowlarr's "Test All" passes, which tests FlareSolverr through the indexers that use it. |
| pegasus | `nvidia-smi` works; Ollama answers a one-token prompt and loads the model onto the GPU. |
| pegasus | No failed user units for `z`. |
| pegasus | Dux Shell: `dms.service` is up, owns notifications and the tray watcher, and shows a test notification popup. |
| pegasus | "Apply colours to Qt": the patched `qt.sh` writes the matugen `color_scheme_path` (a scratch home, not yours). |
| pegasus | Dux Files: `dfiles.service` is up, opens folders, and answers "show in folder" (`org.freedesktop.FileManager1`). |
| pegasus | HushMic's virtual mic is in PipeWire. |

The session checks are skipped when `z` isn't logged in. The Dux Shell
checks are also skipped when the session is Plasma or COSMIC rather than
niri. Log in to niri before running it on pegasus.

## Still by hand

- Lock and unlock: unlocking needs the password.
- How the bar looks, and whether Qt apps pick up the colours.

## Test before switching

`nixos-rebuild test` activates a configuration without making it the boot
default. Running the checks between `test` and `switch` means a failure
costs only a reboot or a `switch` back:

```bash
nixos-rebuild test --flake .#pegasus --target-host pegasus --sudo
```

```bash
ssh pegasus fleet-smoke
```

```bash
nixos-rebuild switch --flake .#pegasus --target-host pegasus --sudo
```

A kernel or driver update only takes effect after a reboot, so run
`fleet-smoke` again once the host is back up.
