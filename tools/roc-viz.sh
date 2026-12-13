#!/usr/bin/env sh
# Runs the viz through roc. Every subcommand but `test` carries roc's own exit
# code, and roc exits 2 when a run has warnings and no errors, so a warning
# anywhere in the build, the platform's source included, fails it.
#
# A `test` run is held to the tests the source declares. `roc test --verbose`
# reports each top-level expect it ran as `PASS: <file>:<line>` and ends with
# an `All (N) tests passed` summary. The DECLARED side is every line whose
# first word is `expect`, read from each file in scope: every .roc file under
# src/viz and src/map (the window and the package only it imports), and every
# file the runner reported a test from (the path dependencies the window
# reaches, src/core and src/net among them). The gate passes only when roc
# exits 0, the set of declared `<file>:<line>` equals the set the runner
# reported passing, the summary's count equals the size of that set, and no
# failure line appears. A test the runner skipped, a window module no longer
# imported, or a test that ran and failed makes the two sides differ; adding a
# test changes both sides and needs no edit here.
#
# What it cannot see:
# - An assertion inside one expect. The runner reports per expect, so a line
#   deleted from inside a multi-line `expect` block leaves both sides equal.
# - A path dependency the window stops importing. Its file leaves the runner's
#   report and so leaves the scope; only src/viz and src/map stay in scope
#   whatever the runner reports.
# - An expect deleted from the source, which leaves both sides.
# An `expect` inside a function body is a runtime assertion the runner does not
# report as a test, so one in a file in scope is declared and fails the gate.
set -eu

case "${1:-}" in test) ;; *)
  rc=0
  out=$("${ROC:-roc}" "$@" 2>&1) || rc=$?
  printf '%s\n' "$out"
  exit "$rc"
  ;;
esac

shift
rc=0
out=$("${ROC:-roc}" test --verbose "$@" 2>&1) || rc=$?
# the per-test lines are the gate's input, not reading for a person
printf '%s\n' "$out" | grep -v '^PASS: ' || true

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf '%s\n' "$out" | sed -n 's/^PASS: \(.*:[0-9][0-9]*\)$/\1/p' | sort -u > "$tmp/ran"
{
  sed 's/:[0-9]*$//' "$tmp/ran"
  ls src/viz/*.roc src/map/*.roc
} | sort -u > "$tmp/scope"
while IFS= read -r f; do
  [ -f "$f" ] || continue
  awk -v f="$f" '/^[ \t]*expect([ \t{(]|$)/ { print f ":" FNR }' "$f"
done < "$tmp/scope" | sort -u > "$tmp/declared"

declared=$(wc -l < "$tmp/declared" | tr -d ' ')
ran=$(wc -l < "$tmp/ran" | tr -d ' ')
summary=$(printf '%s\n' "$out" | sed -n 's/^All (\([0-9]*\)) tests passed.*/\1/p' | head -1)
comm -23 "$tmp/declared" "$tmp/ran" > "$tmp/unrun"
comm -13 "$tmp/declared" "$tmp/ran" > "$tmp/undeclared"

fail=0
if [ "$rc" != 0 ]; then
  echo "roc-viz: roc test exited $rc; the cause is in the output above." >&2
  fail=1
fi
if printf '%s\n' "$out" | grep -q '^FAIL\|✗'; then
  echo "roc-viz: the runner reported a failing test." >&2
  fail=1
fi
if [ -s "$tmp/unrun" ]; then
  echo "roc-viz: $(wc -l < "$tmp/unrun" | tr -d ' ') expect(s) the source declares did not pass in this run:" >&2
  sed 's/^/  /' "$tmp/unrun" >&2
  fail=1
fi
if [ -s "$tmp/undeclared" ]; then
  echo "roc-viz: the runner reported tests on lines the source scan does not read as an expect:" >&2
  sed 's/^/  /' "$tmp/undeclared" >&2
  fail=1
fi
if [ "$declared" = 0 ]; then
  echo "roc-viz: no expect was read from the source, so there is nothing to compare." >&2
  fail=1
fi
if [ "${summary:-}" != "$ran" ]; then
  echo "roc-viz: the summary says '${summary:-absent}' tests passed and the runner listed $ran." >&2
  fail=1
fi
[ "$fail" = 0 ] || exit 1
echo "roc-viz: all $declared expects the source declares passed"
