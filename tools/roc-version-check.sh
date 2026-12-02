#!/usr/bin/env sh
# Usage: roc-version-check.sh <roc>
# Fails unless <roc> reports the repo's pinned release (tools/roc-release.sh),
# so a local gate cannot pass on a compiler CI does not run. A bare `roc` is
# whatever the PATH finds, usually the ~/.local/bin/roc symlink, which outlives
# a bump of the pin.
set -eu

roc="${1:?usage: roc-version-check.sh <roc>}"
release=$(sh tools/roc-release.sh)
want="Roc compiler version $release"
have=$("$roc" version 2>&1) || have="(could not run: '$roc version' exited non-zero)"
if [ "$have" != "$want" ]; then
  echo "roc-version-check: '$roc' reports '$have', but the pinned compiler is Roc $release." >&2
  echo "  Install it from https://github.com/roc-lang/roc/releases/tag/$release at ~/.local/share/roc/$release/roc" >&2
  echo "  and relink: ln -sf ~/.local/share/roc/$release/roc ~/.local/bin/roc (or point ROC= and ROC_VIZ= at it)." >&2
  exit 1
fi
