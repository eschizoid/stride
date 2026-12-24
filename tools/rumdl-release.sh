#!/usr/bin/env sh
# The one pin of rumdl, the Markdown formatter (https://github.com/rvben/rumdl), and the
# published sha256 of each release archive stride installs.
#
#   sh tools/rumdl-release.sh            prints the release, X.Y.Z
#   sh tools/rumdl-release.sh <target>   prints that target's archive sha256
#
# The digests are the ones the release page publishes beside each archive
# (`rumdl-v<release>-<target>.tar.gz.sha256`). To move the pin, change the release and
# every digest together, reading each from the new release's page; a digest left from
# the old release fails `tools/rumdl-install.sh` on that target, never installs it.
# Fails closed: an unknown target exits 4.
set -eu

release=0.4.3

if [ $# -eq 0 ]; then
  printf '%s\n' "$release"
  exit 0
fi

case "$1" in
  x86_64-unknown-linux-musl) echo e414f025a8577a63c4b635ecce610a40a28f3de7dc6a378f6ee08af5ae321431 ;;
  aarch64-unknown-linux-musl) echo 117b1350cd8ca846ebf93160c88940acbbbc2e6d7d7b4b69d92ef1b275ed468c ;;
  x86_64-apple-darwin) echo 27a943b7cf315b14e51465149217817dafb3d745b891779bba1ede5317396576 ;;
  aarch64-apple-darwin) echo 86e9f88c5790d9569b60808532c972774b19a7231435871f63a0bfefc8890fe6 ;;
  *) echo "rumdl-release: no pinned digest for target '$1'" >&2; exit 4 ;;
esac
