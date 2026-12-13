#!/usr/bin/env sh
# e2e-checks: every check tests/e2e.roc declares for a set of drivers is a check
# those drivers reported passing.
#
# Usage: sh tools/e2e-checks.sh offline|sync LOG...
#
# The DECLARED side is read from the source. A check is a `check!(` or
# `check_near!(` call whose first argument is a string literal; its name becomes
# a pattern, each `${...}` interpolation standing for any text. A top-level
# definition's checks belong to every driver that reaches it through the calls
# in the source: `offline` is everything `run_all!` reaches, `sync` everything
# the other `run_*!` drivers `init!` dispatches to reach. A check in a definition
# no entry point of `program` reaches belongs to no driver and fails both sets.
#
# The RAN side is what the harness reports: the `  ok   <name>` line `check!`
# prints for each check that passed, read from the LOGs given. `check!` prints a
# newline in a name, its own or one an interpolated value carries, as `\n`, so
# each report is one line and a source `\n` is matched as those two characters.
# `just e2e` passes the offline suite's output; `just e2e-sync` passes every
# driver run's output together, so a check in one branch of a driver run several
# times with different flags (`run_stops!`) counts when any of those runs
# reached it.
#
# The gate fails when a declared check has fewer passing reports than the
# source has checks with that same pattern: a scenario call removed from its
# driver, a branch that stopped being taken, a check whose result is discarded
# with `_ =` and fails, a loop over a list that came up empty. Adding a check
# needs no edit here. A check whose name is not a literal cannot be matched to
# its report and fails the gate, except inside a `check*!` helper that passes
# its caller's name through; the helper's call sites are the checks.
#
# What it cannot see:
# - How many times a check ran. A check in a loop that ran three times instead
#   of five, or a check two drivers share that ran in only one of them, passes.
# - Which of several checks with the same name ran. Checks whose patterns are
#   equal are counted together, and a report matching two different patterns
#   counts for both, so a broad pattern (a name that is mostly interpolation)
#   can be satisfied by another check's report.
# - Reachability is lexical: a mention of a definition's name inside a string
#   or a trailing comment counts as a call, which can only add checks to a set.
# - A check deleted from the source is not reported; nothing in the run can
#   say it was ever there.
set -eu
export LC_ALL=C
cd "$(dirname "$0")/.."

case "${1:-}" in
  offline|sync) set_name=$1 ;;
  *) echo "usage: sh tools/e2e-checks.sh offline|sync LOG..." >&2; exit 2 ;;
esac
shift
[ "$#" -gt 0 ] || { echo "e2e-checks: no log given" >&2; exit 2; }
for log in "$@"; do
  [ -r "$log" ] || { echo "e2e-checks: cannot read $log" >&2; exit 2; }
done

awk -v set_name="$set_name" -v src=tests/e2e.roc '
# W marks an interpolation in a pattern: a control character no check name holds.
BEGIN { W = "\037"; cur = ""; pending = 0 }

# ── the RAN side: every passing check line from the logs ──
FILENAME != src {
  if (substr($0, 1, 7) == "  ok   ") { name = substr($0, 8); ran[++nran] = name; exact[name]++ }
  next
}

# ── the DECLARED side: definitions, the names each one mentions, its checks ──
{
  line = $0
  if (line ~ /^program = \{/) {
    s = line; sub(/^program = \{/, "", s); sub(/\}.*/, "", s)
    n = split(s, parts, /[ ,]+/)
    for (k = 1; k <= n; k++) if (parts[k] != "") entries[parts[k]] = 1
  }
  if (line ~ /^[a-z_][a-z0-9_]*!? = /) {
    cur = line; sub(/ = .*/, "", cur); defined[cur] = FNR
  } else if (line ~ /^[A-Za-z_]/) {
    cur = ""
  }
  if (line ~ /^[ \t]*#/) next
  # every effectful name this line mentions
  s = line
  while (match(s, /[a-z_][a-z0-9_]*!/)) {
    tok = substr(s, RSTART, RLENGTH)
    before = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
    if (before !~ /[A-Za-z0-9_.]/ && cur != "") mentions[cur] = mentions[cur] " " tok
    s = substr(s, RSTART + RLENGTH)
  }
  # a check call left its first argument for this line
  if (pending) {
    t = line; sub(/^[ \t]+/, "", t)
    if (t != "") { site(pend_line, pend_def, t); pending = 0 }
  }
  s = line
  while (match(s, /check(_near)?!\(/)) {
    before = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
    rest = substr(s, RSTART + RLENGTH)
    s = rest
    if (before ~ /[A-Za-z0-9_.]/) continue
    t = rest; sub(/^[ \t]+/, "", t)
    if (t == "") { pending = 1; pend_line = FNR; pend_def = cur; continue }
    site(FNR, cur, t)
  }
}

# Records a check at line ln in definition d whose first argument starts text t.
function site(ln, d, t,    pat) {
  if (substr(t, 1, 1) != "\"") {
    if (d !~ /^check/) bad[++nbad] = ln " (" d "): a check named by an expression, not a literal, cannot be matched to its report"
    return
  }
  pos = 2
  pat = str_body(t)
  nsites++
  site_line[nsites] = ln; site_def[nsites] = d; site_pat[nsites] = pat
}

# Reads a string literal body from t starting at global pos (just past the
# opening quote), returning its pattern; leaves pos just past the closing quote.
function str_body(t,    out, c, nx) {
  out = ""
  while (pos <= length(t)) {
    c = substr(t, pos, 1)
    if (c == "\"") { pos++; return collapse(out) }
    if (c == "\\") {
      nx = substr(t, pos + 1, 1)
      if (nx == "n") out = out "\\n"
      else if (nx == "t") out = out "\t"
      else if (nx == "u") { out = out W; pos += 2; while (pos <= length(t) && substr(t, pos, 1) != ")") pos++; pos++; continue }
      else out = out nx
      pos += 2; continue
    }
    if (c == "$" && substr(t, pos + 1, 1) == "{") { pos += 2; skip_interp(t); out = out W; continue }
    out = out c; pos++
  }
  return collapse(out)
}

# Skips an interpolation body from global pos to just past its closing brace,
# stepping over nested braces and the string literals inside it.
function skip_interp(t,    depth, c) {
  depth = 1
  while (pos <= length(t)) {
    c = substr(t, pos, 1)
    if (c == "\"") { pos++; str_body(t); continue }
    if (c == "{") depth++
    else if (c == "}") { depth--; if (depth == 0) { pos++; return } }
    pos++
  }
}

function collapse(p) { while (index(p, W W)) sub(W W, W, p); return p }

# Does name n match pattern p, each W standing for any text?
function matches(n, p,    k, segs, i, at, rest, first, last) {
  k = split(p, segs, W)
  if (k == 1) return n == p
  first = segs[1]; last = segs[k]
  if (substr(n, 1, length(first)) != first) return 0
  if (length(n) < length(first) + length(last)) return 0
  if (last != "" && substr(n, length(n) - length(last) + 1) != last) return 0
  rest = substr(n, length(first) + 1, length(n) - length(first) - length(last))
  for (i = 2; i < k; i++) {
    if (segs[i] == "") continue
    at = index(rest, segs[i])
    if (at == 0) return 0
    rest = substr(rest, at + length(segs[i]))
  }
  return 1
}

function reach(root,    queue, head, tail, d, n, toks, k) {
  head = 1; tail = 0
  if (root in defined && !((root, "") in seen)) { seen[root, ""] = 1; queue[++tail] = root }
  while (head <= tail) {
    d = queue[head++]; mark[d] = 1
    n = split(mentions[d], toks, " ")
    for (k = 1; k <= n; k++)
      if ((toks[k] in defined) && !((toks[k], "") in seen)) { seen[toks[k], ""] = 1; queue[++tail] = toks[k] }
  }
}

END {
  # every definition a program entry point reaches
  for (e in entries) reach(e)
  for (d in mark) live[d] = 1
  for (d in mark) delete mark[d]
  for (k in seen) delete seen[k]
  # the drivers of this set: run_all! offline, the other run_*! init! names for sync
  n = split(mentions["init!"], toks, " ")
  ndrivers = 0
  for (k = 1; k <= n; k++) {
    if (toks[k] !~ /^run_[a-z_]*!$/ || !(toks[k] in defined) || (toks[k] in isdriver)) continue
    if ((set_name == "offline") == (toks[k] == "run_all!")) { isdriver[toks[k]] = 1; ndrivers++; reach(toks[k]) }
  }
  if (ndrivers == 0) { print "e2e-checks: init! dispatches to no " set_name " driver in " src; exit 1 }

  for (i = 1; i <= nsites; i++) {
    d = site_def[i]
    if (!(d in live)) { bad[++nbad] = site_line[i] " (" d "): no entry point of program reaches this definition, so no driver runs its checks"; continue }
    if (!(d in mark)) continue
    p = site_pat[i]
    declared++
    want[p]++
    lines[p] = lines[p] " " site_line[i]
  }
  for (p in want) {
    have = 0
    if (index(p, W) == 0) have = exact[p] + 0
    else for (r = 1; r <= nran; r++) if (matches(ran[r], p)) have++
    if (have < want[p]) {
      shown = p; gsub(W, "*", shown)
      bad[++nbad] = substr(lines[p], 2) ": declares \"" shown "\" " want[p] " time(s), and the run reported it passing " have " time(s)"
    }
  }
  if (nbad > 0) {
    print "e2e-checks: " nbad " declared check(s) in " src " the " set_name " drivers did not report passing:"
    for (i = 1; i <= nbad; i++) print "  " src ":" bad[i]
    exit 1
  }
  if (declared == 0) { print "e2e-checks: the " set_name " drivers declare no checks in " src "; the scan read nothing"; exit 1 }
  if (nran == 0) { print "e2e-checks: the logs hold no passing check"; exit 1 }
  print "e2e-checks: every one of the " declared " checks the " set_name " drivers declare reported passing (" nran " passing reports)"
}
' tests/e2e.roc "$@"
