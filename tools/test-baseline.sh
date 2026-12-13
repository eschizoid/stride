#!/usr/bin/env sh
# test-baseline: the tests the source declares are no fewer than the base
# declares, except by what a commit on the branch states it removes.
#
# Usage: sh tools/test-baseline.sh [viz|engine|e2e|blob]...   (all four by default)
#
# The declared-versus-ran gates (tools/expects-ran.sh, tools/e2e-checks.sh, the
# cross-check in tools/blob-safety.sh) catch a test that stops running; none of
# them can see a test deleted from the source, because a deletion moves both of
# their sides. This gate holds the source's own counts against the base, each
# computed by this tree's scripts from this tree and from the base's:
# - viz-expects, viz-asserts: the expects and the assertion lines (each line
#   whose first word is `expect` or `and`) in the window's scope,
#   `tools/expects-ran.sh scope-viz`;
# - engine-expects, engine-asserts: the same in `tools/expects-ran.sh
#   scope-engine`, the modules tools/engine-tests.sh runs;
# - e2e-reports: the reports tests/e2e.roc declares with each driver run once,
#   `tools/e2e-checks.sh count`;
# - blob-decodes: the TEXT decodes the source declares, `tools/blob-safety.sh
#   count`.
# A count that grows or holds passes with nothing to edit. A count that drops
# fails unless the commits between the base and HEAD, merge commits left out,
# carry lines `Removes-tests: <kind> <count> <why>` for that kind whose counts
# add up to at least the drop. A line with another kind, a count that is not a
# positive whole number, or no reason excuses nothing and is reported. So a
# removal is a stated decision in the history, scoped to what it removed,
# rather than a number kept in step in a file.
#
# The base: $STRIDE_BASE when it names a commit (CI sets the pull request's
# base branch, or a push's previous tip), else the merge-base of HEAD and
# origin/main; a base that is HEAD itself, as on main, becomes HEAD's first
# parent. Where none resolves (a shallow clone, no remote) the gate says it was
# skipped and passes, unless STRIDE_BASELINE_REQUIRED=1, as CI's test-baseline
# job sets. On a push to main the commits checked are the pushed ones, so a
# squash merge of a branch that removes tests keeps its `Removes-tests:` lines
# in the squashed commit's body.
#
# What it cannot see: a test deleted while another is added in its place, since
# it compares totals of a kind; an assertion line rewritten to assert less; and,
# with no base resolved, any drop.
set -eu
export LC_ALL=C
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"

kinds=${*:-viz engine e2e blob}
for k in $kinds; do
  case "$k" in viz|engine|e2e|blob) ;; *)
    echo "usage: sh tools/test-baseline.sh [viz|engine|e2e|blob]..." >&2; exit 2 ;;
  esac
done

resolves() { [ -n "$1" ] && git rev-parse --verify -q "$1^{commit}" > /dev/null 2>&1; }
base=${STRIDE_BASE:-}
case "$base" in *[!0]*) ;; *) base= ;; esac
resolves "$base" || base=$(git merge-base HEAD origin/main 2>/dev/null || true)
if resolves "$base" && [ "$(git rev-parse "$base^{commit}")" = "$(git rev-parse HEAD)" ]; then
  base=$(git rev-parse -q --verify HEAD^ 2>/dev/null || true)
fi
if ! resolves "$base"; then
  if [ "${STRIDE_BASELINE_REQUIRED:-}" = 1 ]; then
    echo "test-baseline: no base resolves ('${STRIDE_BASE:-}', the merge-base with origin/main, HEAD^), and this run requires one." >&2
    exit 1
  fi
  echo "test-baseline: skipped, no base to compare with (set STRIDE_BASE, or fetch origin/main)"
  exit 0
fi
short=$(git rev-parse --short "$base")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/base"
git archive "$base" src tests | tar -x -C "$tmp/base"

# counts ROOT KIND: prints "label count" lines for one tree
counts() {
  root=$1
  case "$2" in
    viz|engine)
      STRIDE_ROOT="$root" sh "$here/tools/expects-ran.sh" "scope-$2" > "$tmp/scope.$2"
      ( cd "$root" && while IFS= read -r f; do [ -f "$f" ] && cat "$f"; done < "$tmp/scope.$2" ) > "$tmp/text.$2"
      echo "$2-expects $(grep -cE '^[[:space:]]*expect([[:space:]{(]|$)' "$tmp/text.$2" || true)"
      echo "$2-asserts $(grep -cE '^[[:space:]]*(expect([[:space:]{(]|$)|and )' "$tmp/text.$2" || true)"
      ;;
    e2e) echo "e2e-reports $(STRIDE_ROOT="$root" sh "$here/tools/e2e-checks.sh" count)" ;;
    blob) echo "blob-decodes $(STRIDE_ROOT="$root" sh "$here/tools/blob-safety.sh" count)" ;;
  esac
}

# The removals the branch states, summed per kind; a malformed line is shown
# and excuses nothing.
git log --no-merges --format=%B "$base..HEAD" | grep -E '^Removes-tests:' > "$tmp/notes" || true
awk '
{
  rest = $0; sub(/^Removes-tests:[ \t]*/, "", rest)
  n = split(rest, w, /[ \t]+/)
  kind = w[1]; count = w[2]
  reason = rest; sub(/^[^ \t]*[ \t]*[^ \t]*[ \t]*/, "", reason)
  ok = kind ~ /^(viz-expects|viz-asserts|engine-expects|engine-asserts|e2e-reports|blob-decodes)$/ && count ~ /^[1-9][0-9]*$/ && reason ~ /[A-Za-z]/
  if (ok) print "ok", kind, count
  else print "bad", $0
}' "$tmp/notes" > "$tmp/stated"
while IFS= read -r line; do
  echo "test-baseline: ignored '${line#bad }': the form is 'Removes-tests: <kind> <count> <why>', kind one of viz-expects viz-asserts engine-expects engine-asserts e2e-reports blob-decodes" >&2
done <<EOF
$(grep '^bad ' "$tmp/stated" || true)
EOF

fail=0
for k in $kinds; do
  counts "$here" "$k" > "$tmp/head.$k"
  counts "$tmp/base" "$k" > "$tmp/base.$k"
  while read -r label now; do
    was=$(awk -v l="$label" '$1 == l { print $2 }' "$tmp/base.$k")
    case "$now$was" in *[!0-9]*|'') echo "test-baseline: could not count $label (now '$now', base '$was')" >&2; fail=1; continue ;; esac
    if [ "$now" -ge "$was" ]; then
      echo "test-baseline: $label $now (base $short: $was)"
      continue
    fi
    drop=$((was - now))
    allowed=$(awk -v l="$label" '$1 == "ok" && $2 == l { s += $3 } END { print s + 0 }' "$tmp/stated")
    if [ "$drop" -le "$allowed" ]; then
      echo "test-baseline: $label $now, $drop fewer than $short, within the $allowed the branch's commits state they remove"
    else
      echo "test-baseline: $label $now, $drop fewer than $short, and the branch's commits state $allowed. If the removal is meant, add a commit line 'Removes-tests: $label $drop <why>'." >&2
      fail=1
    fi
  done < "$tmp/head.$k"
done
exit "$fail"
