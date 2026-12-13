#!/usr/bin/env sh
# expects-ran: every expect the source declares in a scope is one the runner
# reported passing.
#
# Usage: sh tools/expects-ran.sh viz|engine|scope-viz|scope-engine LOG
#
# LOG is the output of one or more `roc test --verbose` runs, which report each
# top-level expect that passed as `PASS: <file>:<line>`. The DECLARED side is
# every line whose first word is `expect`, read from each file in the scope:
# - `viz`: every .roc file under src/viz and src/map, and every module
#   src/viz/main.roc reaches through its imports, read from the source
#   (`import pkg.Mod` through the app header's path packages, a bare
#   `import Mod` in the importer's folder), so a path dependency in src/core or
#   src/net is in scope whether or not the runner reported from it.
# - `engine`: every .roc file under src/cli, src/core, src/net and src/strength,
#   the modules `just test` is responsible for. LOG is the union of the recipe's
#   runs, so a module with expects that no run reaches fails, whichever run used
#   to reach it.
# `scope-viz` and `scope-engine` print the scope's files and exit.
#
# It fails when a declared expect has no PASS line (the runner skipped it, a
# module in scope is no longer reached, the test failed) and when a PASS line in
# a scoped file is on a line the scan does not read as an expect (the declared
# side was misread). Adding an expect needs no edit here.
#
# What it cannot see: an assertion inside one expect, since the runner reports
# per expect; an expect deleted from the source, which leaves both sides; and a
# path dependency the window stops importing, which leaves the scope. The
# counts tools/test-baseline.sh holds against the base branch cover those.
# An `expect` inside a function body is a runtime assertion the runner does not
# report as a test, so one in a scoped file is declared and fails the gate.
set -eu
export LC_ALL=C
cd "${STRIDE_ROOT:-$(dirname "$0")/..}"

kind=${1:-}
case "$kind" in viz|engine|scope-viz|scope-engine) ;; *)
  echo "usage: sh tools/expects-ran.sh viz|engine|scope-viz|scope-engine LOG" >&2; exit 2 ;;
esac

# The files src/viz/main.roc reaches: path packages from its app header, then
# every module import followed to its file.
viz_scope() {
  awk '
  function dir_of(f) { sub(/\/[^\/]*$/, "", f); return f }
  function add(f) { if (!(f in seen)) { seen[f] = 1; queue[++tail] = f } }
  BEGIN {
    add("src/viz/main.roc")
    while ((getline line < "src/viz/main.roc") > 0) {
      s = line
      while (match(s, /[a-z_][a-z0-9_]*: *"[^"]*package\.roc"/)) {
        m = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        name = m; sub(/:.*/, "", name)
        path = m; sub(/^[^"]*"/, "", path); sub(/"$/, "", path)
        p = "src/viz/" path; sub(/\/package\.roc$/, "", p)
        while (p ~ /\/[^\/]+\/\.\.\//) sub(/\/[^\/]+\/\.\.\//, "/", p)
        sub(/^src\/viz\/\.\.\//, "src/", p)
        pkg[name] = p
      }
    }
    close("src/viz/main.roc")
    head = 1
    while (head <= tail) {
      f = queue[head++]
      while ((getline line < f) > 0) {
        if (line !~ /^import [a-z_]*\.?[A-Z]/) continue
        m = line; sub(/^import /, "", m); sub(/[ \t].*/, "", m)
        n = split(m, parts, ".")
        if (n == 2 && (parts[1] in pkg)) target = pkg[parts[1]] "/" parts[2] ".roc"
        else if (n == 1) target = dir_of(f) "/" parts[1] ".roc"
        else continue
        if ((getline probe < target) >= 0) { close(target); add(target) }
      }
      close(f)
    }
    for (k = 1; k <= tail; k++) print queue[k]
  }'
}

engine_scope() {
  find src/cli src/core src/net src/strength -name '*.roc' 2>/dev/null
}

case "$kind" in
  scope-viz) { viz_scope; ls src/viz/*.roc src/map/*.roc; } | sort -u; exit 0 ;;
  scope-engine) engine_scope | sort; exit 0 ;;
esac

log=${2:-}
[ -r "$log" ] || { echo "expects-ran: cannot read the runner's log '$log'" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [ "$kind" = viz ]; then viz_scope; ls src/viz/*.roc src/map/*.roc; else engine_scope; fi | sort -u > "$tmp/scope"
while IFS= read -r f; do
  awk -v f="$f" '/^[ \t]*expect([ \t{(]|$)/ { print f ":" FNR }' "$f"
done < "$tmp/scope" | sort -u > "$tmp/declared"
sed -n 's/^PASS: \(.*:[0-9][0-9]*\)$/\1/p' "$log" | sort -u > "$tmp/ran"
# only the reports from scoped files are compared; the runner may report others
awk 'NR == FNR { keep[$0] = 1; next } { f = $0; sub(/:[0-9]*$/, "", f); if (f in keep) print }' "$tmp/scope" "$tmp/ran" > "$tmp/ran.scoped"
comm -23 "$tmp/declared" "$tmp/ran.scoped" > "$tmp/unrun"
comm -13 "$tmp/declared" "$tmp/ran.scoped" > "$tmp/undeclared"

fail=0
declared=$(wc -l < "$tmp/declared" | tr -d ' ')
if [ "$declared" = 0 ]; then
  echo "expects-ran: no expect was read from the $kind scope, so there is nothing to compare." >&2
  fail=1
fi
if [ -s "$tmp/unrun" ]; then
  echo "expects-ran: $(wc -l < "$tmp/unrun" | tr -d ' ') expect(s) the $kind source declares did not pass in this run:" >&2
  sed 's/^/  /' "$tmp/unrun" >&2
  fail=1
fi
if [ -s "$tmp/undeclared" ]; then
  echo "expects-ran: the runner reported tests on lines the source scan does not read as an expect:" >&2
  sed 's/^/  /' "$tmp/undeclared" >&2
  fail=1
fi
[ "$fail" = 0 ] || exit 1
echo "expects-ran: all $declared expects the $kind source declares passed, across $(wc -l < "$tmp/scope" | tr -d ' ') files"
