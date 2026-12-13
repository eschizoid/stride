#!/usr/bin/env sh
# test-baseline: the tests the source declares are no fewer than the base
# branch declares, unless a commit on this branch says why.
#
# Usage: sh tools/test-baseline.sh [viz|engine|e2e|blob]...   (all four by default)
#
# The declared-versus-ran gates (tools/expects-ran.sh, tools/e2e-checks.sh, the
# cross-check in tools/blob-safety.sh) catch a test that stops running; none of
# them can see a test deleted from the source, because a deletion moves both of
# their sides. This gate holds the source's own counts against the base branch,
# each computed by the same scripts from this tree and from the base's:
# - viz: the expects and the assertion lines (each line whose first word is
#   `expect` or `and`) in the window's scope, `tools/expects-ran.sh scope-viz`;
# - engine: the same in `tools/expects-ran.sh scope-engine`, the modules
#   `just test` runs;
# - e2e: the reports tests/e2e.roc declares with each driver run once,
#   `tools/e2e-checks.sh count`;
# - blob: the TEXT decodes the source declares, `tools/blob-safety.sh count`.
# A count that grows or holds passes with nothing to edit. A count that drops
# fails unless a commit between the base and HEAD carries a line
# `Removes-tests: <why>`, which makes the removal a stated decision in the
# history instead of a number to keep in step.
#
# The base is $STRIDE_BASE when set (CI sets it to the pull request's base
# branch), else the merge-base of HEAD and origin/main. Where neither resolves
# (a shallow clone, no remote) the gate says it was skipped and passes, unless
# STRIDE_BASELINE_REQUIRED=1, as CI's test-baseline job sets.
#
# What it cannot see: a test deleted while another is added in the same branch,
# since it compares totals; an assertion line rewritten to assert less; a second
# drop on a branch that already carries a `Removes-tests:` line, which covers
# every drop between the base and HEAD; and, with no base resolved, any drop.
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

base=${STRIDE_BASE:-}
if [ -z "$base" ]; then
  base=$(git merge-base HEAD origin/main 2>/dev/null || true)
fi
if [ -z "$base" ] || ! git rev-parse --verify -q "$base^{commit}" > /dev/null; then
  if [ "${STRIDE_BASELINE_REQUIRED:-}" = 1 ]; then
    echo "test-baseline: the base '${base:-origin/main}' does not resolve, and this run requires it." >&2
    exit 1
  fi
  echo "test-baseline: skipped, no base branch to compare with (set STRIDE_BASE, or fetch origin/main)"
  exit 0
fi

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
      echo "expects $(grep -cE '^[[:space:]]*expect([[:space:]{(]|$)' "$tmp/text.$2" || true)"
      echo "assertion_lines $(grep -cE '^[[:space:]]*(expect([[:space:]{(]|$)|and )' "$tmp/text.$2" || true)"
      ;;
    e2e) echo "reports $(STRIDE_ROOT="$root" sh "$here/tools/e2e-checks.sh" count)" ;;
    blob) echo "decodes $(STRIDE_ROOT="$root" sh "$here/tools/blob-safety.sh" count)" ;;
  esac
}

note=$(git log --format=%B "$base..HEAD" | grep -E '^Removes-tests: *[^ ]' || true)
fail=0
for k in $kinds; do
  counts "$here" "$k" > "$tmp/head.$k"
  counts "$tmp/base" "$k" > "$tmp/base.$k"
  while read -r label now; do
    was=$(awk -v l="$label" '$1 == l { print $2 }' "$tmp/base.$k")
    case "$now$was" in *[!0-9]*|'') echo "test-baseline: $k: could not count $label (now '$now', base '$was')" >&2; fail=1; continue ;; esac
    if [ "$now" -lt "$was" ]; then
      if [ -n "$note" ]; then
        echo "test-baseline: $k: $now $label, $((was - now)) fewer than $(git rev-parse --short "$base"), as a commit states:"
        printf '%s\n' "$note" | sed 's/^/  /'
      else
        echo "test-baseline: $k: $now $label, $((was - now)) fewer than $(git rev-parse --short "$base"). If the removal is meant, say why in a commit line 'Removes-tests: <why>'." >&2
        fail=1
      fi
    else
      echo "test-baseline: $k: $now $label (base $was)"
    fi
  done < "$tmp/head.$k"
done
exit "$fail"
