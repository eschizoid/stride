#!/usr/bin/env sh
# Runs the viz through roc. Every subcommand but `test` carries roc's own exit
# code, and roc exits 2 when a run has warnings and no errors, so a warning
# anywhere in the build, the platform's source included, fails it.
#
# A `test` run is `roc test --verbose` from two roots: the entry it is given,
# src/viz/main.roc, and the gates', src/viz/GateAll.roc, which the entry does
# not import, so the window builds without the fixtures. The two are held to
# three things:
# - in each, roc exits 0, prints no failure line, and its `All (N) tests
#   passed` summary counts exactly the `PASS:` lines it listed;
# - every expect the window's source declares, in src/viz, src/map and every
#   path dependency src/viz/main.roc imports, is one the runner listed passing
#   (tools/expects-ran.sh viz, whose header says what it reads);
# - the declared expects and assertion lines are no fewer than the
#   base, except what the branch states it removes (tools/test-baseline.sh viz).
# A skipped test, a module the runner stops reaching, a failing test, a deleted
# expect or assertion line, or a dropped import fails the run; adding a test
# needs no edit here.
#
# What it cannot see: an assertion deleted while another is added in the same
# change, since the baseline compares totals; and, where the base branch cannot
# be resolved, a deletion at all (the baseline says it was skipped, and CI's
# test-baseline job always resolves it).
set -eu

case "${1:-}" in test) ;; *)
  rc=0
  out=$("${ROC:-roc}" "$@" 2>&1) || rc=$?
  printf '%s\n' "$out"
  exit "$rc"
  ;;
esac

shift
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail=0
: > "$tmp/out"
# one root's run, its output added to the log the gates below read
from_root() {
  rc=0
  "${ROC:-roc}" test --verbose "$@" > "$tmp/run" 2>&1 || rc=$?
  cat "$tmp/run" >> "$tmp/out"
  # the per-test lines are the gate's input, not reading for a person
  grep -v '^PASS: ' "$tmp/run" || true
  if [ "$rc" != 0 ]; then
    echo "roc-viz: roc test exited $rc; the cause is in the output above." >&2
    fail=1
  fi
  if grep -q '^FAIL\|✗' "$tmp/run"; then
    echo "roc-viz: the runner reported a failing test." >&2
    fail=1
  fi
  listed=$(grep -c '^PASS: ' "$tmp/run" || true)
  summary=$(sed -n 's/^All (\([0-9]*\)) tests passed.*/\1/p' "$tmp/run" | head -1)
  if [ "${summary:-}" != "$listed" ]; then
    echo "roc-viz: the summary says '${summary:-absent}' tests passed and the runner listed $listed." >&2
    fail=1
  fi
}
from_root "$@"
from_root --main=src/viz/main.roc src/viz/GateAll.roc
sh tools/expects-ran.sh viz "$tmp/out" || fail=1
sh tools/test-baseline.sh viz || fail=1
[ "$fail" = 0 ] || exit 1
echo "roc-viz: every expect the window's source declares passed"
