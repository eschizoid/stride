#!/usr/bin/env sh
# Prints the Zig release stride-term builds with: the `minimum_zig_version`
# in term/build.zig.zon, which term/build.zig holds as the exact version.
# The setup-zig action and term-pin-check.sh read the pin through this
# script, so the place it lives is parsed in one spot. Fails closed: no
# well-formed release, exit 4.
set -eu

zon=term/build.zig.zon
[ -f "$zon" ] || { echo "zig-release: $zon is missing" >&2; exit 4; }

lines=$(grep -c '^[[:space:]]*\.minimum_zig_version[[:space:]]*=' "$zon" || true)
[ "$lines" = 1 ] || { echo "zig-release: $zon must name minimum_zig_version once ($lines found)" >&2; exit 4; }
release=$(sed -n 's/^[[:space:]]*\.minimum_zig_version[[:space:]]*=[[:space:]]*"\([^"]*\)",[[:space:]]*$/\1/p' "$zon")
printf '%s\n' "$release" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' ||
  { echo "zig-release: could not read a release (X.Y.Z) as minimum_zig_version in $zon" >&2; exit 4; }
printf '%s\n' "$release"
