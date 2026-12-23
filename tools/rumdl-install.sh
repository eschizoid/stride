#!/usr/bin/env sh
# Installs the pinned rumdl into a folder: `sh tools/rumdl-install.sh <dir>` downloads the
# release `tools/rumdl-release.sh` names for this machine's system and processor, checks
# the archive against the sha256 pinned there, and only then unpacks the `rumdl` binary
# into <dir>. An archive whose digest differs is refused and nothing is written to <dir>.
# Linux takes the static (musl) build, so it runs on any distribution. Needs the network,
# curl, tar, and sha256sum or shasum.
set -eu
cd "$(dirname "$0")/.."

[ $# -eq 1 ] || { echo "usage: rumdl-install.sh <dir>" >&2; exit 2; }
dest=$1

case "$(uname -s)" in
  Linux) sys=unknown-linux-musl ;;
  Darwin) sys=apple-darwin ;;
  *) echo "rumdl-install: no pinned build for $(uname -s); install rumdl $(sh tools/rumdl-release.sh) by hand" >&2; exit 4 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) cpu=x86_64 ;;
  arm64 | aarch64) cpu=aarch64 ;;
  *) echo "rumdl-install: no pinned build for $(uname -m)" >&2; exit 4 ;;
esac
target="$cpu-$sys"
release=$(sh tools/rumdl-release.sh)
want=$(sh tools/rumdl-release.sh "$target")
archive="rumdl-v$release-$target.tar.gz"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/$archive" "https://github.com/rvben/rumdl/releases/download/v$release/$archive"
if command -v sha256sum >/dev/null 2>&1; then
  got=$(sha256sum "$tmp/$archive" | cut -d' ' -f1)
else
  got=$(shasum -a 256 "$tmp/$archive" | cut -d' ' -f1)
fi
if [ "$got" != "$want" ]; then
  echo "rumdl-install: $archive has sha256 $got, the pin says $want; refusing it" >&2
  exit 1
fi
mkdir -p "$tmp/x" "$dest"
tar -xzf "$tmp/$archive" -C "$tmp/x" rumdl
mv "$tmp/x/rumdl" "$dest/rumdl"
chmod +x "$dest/rumdl"
echo "rumdl-install: rumdl $release ($target) in $dest"
