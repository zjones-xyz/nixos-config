#!/usr/bin/env bash
# Moves flake.nix's operaBrowser override to the newest Opera stable .deb on
# Opera's CDN, which keeps only a handful of builds, so a pin 404s within
# weeks. Used by update-apps.yml; rationale in docs/NIXPKGS-APPS.md § Bumps.
#
#   opera-bump.sh [FLAKE]   rewrites version + hash in FLAKE (./flake.nix);
#                           prints "OLD -> NEW" on a bump, nothing otherwise
set -euo pipefail
export LC_ALL=C

flake=${1:-flake.nix}
cdn=https://download3.operacdn.com/ftp/pub/opera/desktop
deb() { echo "$cdn/$1/linux/opera-stable_$1_amd64.deb"; }

# The override block: from its opening line to the `});` that closes it.
block='/operaBrowser = opera-flake\./,/^[[:space:]]*[}][)];/'
current=$(sed -nE "${block}s/^[[:space:]]*version = \"([0-9.]+)\";.*/\1/p" "$flake")
[ -n "$current" ] || { echo "no operaBrowser version in $flake" >&2; exit 1; }

# Version directories, newest first. Some never get a Linux build (a
# Windows/macOS-only hotfix), so the newest one that has the .deb wins.
listing=$(curl -fsSL --retry 3 "$cdn/")
versions=$(grep -oE 'href="[0-9]+(\.[0-9]+)+/"' <<<"$listing" \
  | sed -E 's/^href="//; s|/"$||' | sort -uVr)
latest=
for v in $versions; do
  # Nothing older than the pin is worth probing: never downgrade.
  [ "$(printf '%s\n%s\n' "$v" "$current" | sort -V | tail -n1)" = "$v" ] || break
  if curl -fsI --retry 3 -o /dev/null "$(deb "$v")"; then latest=$v; break; fi
done
[ -n "$latest" ] || { echo "no Linux .deb at or above $current on the CDN" >&2; exit 1; }
[ "$latest" != "$current" ] || exit 0

b32=$(nix-prefetch-url --type sha256 "$(deb "$latest")" 2>/dev/null)
hash=$(nix hash convert --hash-algo sha256 --to sri "$b32")

sed -i -E "${block}{
  s/^([[:space:]]*version = \")[0-9.]+(\";)/\1$latest\2/
  s|^([[:space:]]*hash = \")sha256-[A-Za-z0-9+/=]+(\";)|\1$hash\2|
}" "$flake"
grep -qF "version = \"$latest\";" "$flake" && grep -qF "hash = \"$hash\";" "$flake" \
  || { echo "rewrite of $flake failed" >&2; exit 1; }

echo "$current -> $latest"
