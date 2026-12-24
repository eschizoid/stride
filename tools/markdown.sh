#!/usr/bin/env sh
# Formats or checks every tracked Markdown file with rumdl, under `.rumdl.toml`.
#
#   sh tools/markdown.sh fmt     rewrites the files into rumdl's form (`just md-fmt`)
#   sh tools/markdown.sh check   changes nothing; fails naming each file and line not in
#                                that form (`just md-check`, and CI)
#
# The form: prose wrapped at 120 columns, every table aligned with each cell padded so
# the pipes line up, and the rules `.rumdl.toml` leaves on. The files are the ones git
# tracks, so nothing untracked, ignored or inside another checkout is touched;
# `.rumdl.toml` excludes the changelog, which release-please writes.
#
# The rumdl in use must be the release `tools/rumdl-release.sh` pins, since another
# release can wrap or align differently: `RUMDL=` names a binary, else the PATH's is
# used, and a missing or different one stops the run naming the install command.
set -eu
cd "$(dirname "$0")/.."

mode=${1:-}
case "$mode" in
  fmt | check) ;;
  *) echo "usage: markdown.sh fmt|check" >&2; exit 2 ;;
esac

want=$(sh tools/rumdl-release.sh)
rumdl=${RUMDL:-rumdl}
have=$("$rumdl" --version 2>/dev/null | sed -n 's/^rumdl \([0-9][0-9.]*\).*/\1/p' || true)
if [ "$have" != "$want" ]; then
  echo "markdown: rumdl $want is the pin, and '$rumdl' is ${have:-not an installed rumdl}." >&2
  echo "markdown: install it with: sh tools/rumdl-install.sh ~/.local/bin   (or name one with RUMDL=)" >&2
  exit 3
fi

files=$(git ls-files '*.md')
[ -n "$files" ] || { echo "markdown: git lists no Markdown file" >&2; exit 2; }
# The list is split on whitespace below, so a path holding a space would be read as two.
case "$files" in
  *" "* | *"	"*) echo "markdown: a tracked Markdown path holds whitespace, which this script cannot pass" >&2; exit 2 ;;
esac
# shellcheck disable=SC2086  # one tracked path per word, held above
"$rumdl" "$mode" --no-cache $files
