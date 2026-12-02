#!/usr/bin/env sh
# Prints the repo's one compiler pin: the `roc-release` input's default in the
# `setup-roc` composite action, a roc-lang/roc release tag. pin-check.sh and
# roc-version-check.sh both read the pin through this script, so the place it
# lives is parsed in one spot. Fails closed: no well-formed tag, exit 4.
set -eu

action=.github/actions/setup-roc/action.yml
[ -f "$action" ] || { echo "roc-release: $action is missing" >&2; exit 4; }

# the first `default:` after the `roc-release:` input line
release=$(awk '/^  roc-release:/ { f = 1; next } f && /^    default:/ { print $2; exit }' "$action")
printf '%s\n' "$release" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9_.-]*$' ||
  { echo "roc-release: could not read a release tag as the roc-release default in $action" >&2; exit 4; }
printf '%s\n' "$release"
