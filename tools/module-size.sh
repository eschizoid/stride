#!/bin/sh
# module-size: no Roc module under src/ is longer than the line budget. A
# file that holds several reasons to change is read whole by every agent
# that changes any of them, and collides with every other open change to it
# (ADR 0016: a split earns its cost when it gives a file one reason to
# change).
#
# What it reads: every .roc file under src/, all six homes (cli, viz, core,
# net, map, strength), counted in lines as `wc -l` counts them, comments and
# expects included, since an agent reads all of them. A run prints the
# largest module, so the room left under the budget is visible.
#
# What it cannot see: tests/e2e.roc, the e2e harness, which is one binary in
# several roles (its header) and no module of either app; and a file under
# the budget that still holds two reasons to change.
#
# A file over the budget is split along its reasons to change: move one
# concern into a module beside it, register the new module where AGENTS.md's
# "Where code goes" says, and keep each function's body as it is. Raising
# `limit` is a change to this script made on purpose, with the measured sizes
# that justify it.
set -eu
cd "$(dirname "$0")/.."

limit=3000

# prints `lines file` for every file in $@ longer than $limit; dies if a
# count cannot be read, since a gate that could not count must not be green
over() {
  for f in "$@"; do
    n=$(wc -l < "$f" | tr -d ' ') || { echo "module-size: could not count $f" >&2; exit 1; }
    case "$n" in ''|*[!0-9]*) echo "module-size: $f gave no line count" >&2; exit 1 ;; esac
    [ "$n" -le "$limit" ] || echo "$n $f"
  done
}

# ── self-test: a file of exactly the budget passes and one line more fails ──
probe=$(mktemp "${TMPDIR:-/tmp}/module-size.XXXXXX")
trap 'rm -f "$probe"' EXIT
awk -v n="$limit" 'BEGIN { for (i = 0; i < n; i++) print "x" }' > "$probe"
[ -z "$(over "$probe")" ] || { echo "module-size: SELF-TEST FAILED, a file of $limit lines was flagged" >&2; exit 1; }
echo x >> "$probe"
[ -n "$(over "$probe")" ] || { echo "module-size: SELF-TEST FAILED, a file of $((limit + 1)) lines passed" >&2; exit 1; }

files=$(find src -name '*.roc' | sort)
count=$(printf '%s\n' "$files" | grep -c . || true)
[ "$count" -gt 0 ] || { echo "module-size: found no .roc file under src/, refusing to pass blind" >&2; exit 1; }

# shellcheck disable=SC2086
found=$(over $files)
if [ -n "$found" ]; then
  echo "module-size: these modules are longer than the $limit-line budget:" >&2
  printf '%s\n' "$found" | sort -rn | while read -r n f; do echo "  $f: $n lines, $((n - limit)) over" >&2; done
  echo "Split each along its reasons to change: move one concern into a module beside it, registered as AGENTS.md's \"Where code goes\" says, keeping each function's body as it is. Raise the budget in tools/module-size.sh only on purpose, with the measured sizes that justify it." >&2
  exit 1
fi

largest=$(for f in $files; do printf '%s %s\n' "$(wc -l < "$f" | tr -d ' ')" "$f"; done | sort -rn | head -1)
echo "module-size: all $count modules under src/ are within $limit lines; the largest is ${largest#* } at ${largest%% *}"
