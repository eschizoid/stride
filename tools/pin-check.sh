#!/usr/bin/env sh
# The compiler pin has ONE definition: the `roc-release` input's default in the
# `setup-roc` composite action, a roc-lang/roc release tag. Every workflow job
# takes it through that action, and the justfile's local viz default names the
# same release. roc-ray names no compiler, so the viz app header carries none; a
# `roc:` field there would be a second definition that nothing keeps in step.
# Sibling of command-claims.sh: fail-closed extraction, POSIX sh.
set -eu

action=.github/actions/setup-roc/action.yml

# the first `default:` after the `roc-release:` input line
default=$(awk '/^  roc-release:/ { f = 1; next } f && /^    default:/ { print $2; exit }' "$action")
printf '%s\n' "$default" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9._-]*$' ||
  { echo "pin-check: could not read a release tag as the roc-release default in $action"; exit 4; }

# The action is the one place setup-roc is called, and a nightly named there
# would install a second compiler beside the release.
nightly=$(grep -n 'nightly' "$action" | grep -v '^[0-9]*:[[:space:]]*#' || true)
if [ -n "$nightly" ]; then
  echo "pin-check: $action names a nightly - the pin is a release, installed by its tag:"
  echo "$nightly"
  exit 1
fi

# A per-job input would be a second pin, and a job calling setup-roc itself
# would bypass the action, so either one anywhere in a workflow is drift.
strays=$(grep -rnE 'roc-release:|nightly-tag:|roc-lang/setup-roc' .github/workflows/ || true)
if [ -n "$strays" ]; then
  echo "pin-check: a workflow chooses its own compiler - one compiler means one release, taken from ./.github/actions/setup-roc:"
  echo "$strays"
  exit 1
fi

headers=$(grep -cE '(^|[{,[:space:]])roc: *"' src/viz/main.roc || true)
[ "$headers" = "0" ] || { echo "pin-check: src/viz/main.roc's app header names a compiler; roc-ray takes the repo pin, so delete the roc: field"; exit 1; }

# the directory a local install of the pinned release lives in, as viz_pin names it
local_pin=$(grep -E '^viz_pin := ' justfile | grep -oE '/\.local/share/roc/[^/"]+/roc' | cut -d/ -f5 | head -1)
[ -n "$local_pin" ] || { echo "pin-check: could not read the release viz_pin names from the justfile"; exit 4; }
if [ "$local_pin" != "$default" ]; then
  echo "pin-check: the justfile's viz_pin names $local_pin but the compiler pin is $default - one compiler means one release"
  exit 1
fi
echo "pin-check: every workflow and the justfile's viz_pin take the one compiler pin ($default), and the viz header names none"
