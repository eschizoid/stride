#!/usr/bin/env sh
# e2e-checks: every check the e2e harness declares for a set of drivers reported
# passing as many times as the source says it runs.
#
# Usage: sh tools/e2e-checks.sh offline|sync LOG...
#        sh tools/e2e-checks.sh count
#
# The source is every .roc file in tests/, read as one text: the entry module
# tests/e2e.roc, which holds `program` and `init!`, and the modules beside it.
# A module's definitions sit one tab inside its `Name :: [].{ ... }` block, and
# the scan reads each line of the block one tab shallower, so a definition reads
# the same in a module as at the top of the entry. The modules call each other's
# definitions unqualified, through `import ... exposing [...]`, and an import
# line is no call. So a top-level name is defined once across tests/, and a
# definition is never named through its module (`E2eKit.sh!`); the scan fails
# on either, since it would misattribute the calls.
#
# The DECLARED side is read from the source. A check is a `check!(` or
# `check_near!(` call whose first argument is a string literal; its name becomes
# a pattern, each `${...}` interpolation standing for any text. A check belongs
# to the innermost definition around it: a top-level definition, or a closure
# defined inside one (`name! = |...|` on its own line, its body the lines
# indented under it). A check or a call is UNCONDITIONAL in its definition when
# its line sits at the definition's own body indent; anything indented deeper
# (an `if` branch, a `match` arm, a lambda) is conditional.
#
# How many times a check must report: a driver runs once per banner it printed
# (`ALL E2E CHECKS PASS` and the like, the `Stdout.line!` text each `run_*!`
# ends on, counted in the LOGs); any other definition runs once for each
# unconditional call of it, times the runs of the definition making the call.
# An unconditional check must report that many times; every check must report
# at least once. So a closure called five times with five labels owes five
# reports, a driver run six times owes its closing check six, and a check
# discarded with `_ =` that failed in one run comes up one short. `offline` is
# what `run_all!` reaches through the calls in the source; `sync` what the other
# `run_*!` drivers `init!` dispatches to reach. A `run_*!` that reaches no check
# is a role that drives none (the athlete roles print a program), so it owes no
# banner and is no driver of either set. A check in a definition no entry point
# of `program` reaches belongs to no driver and fails both sets.
#
# The RAN side is what the harness reports: the `  ok   <name>` line `check!`
# prints for each check that passed, read from the LOGs given. `check!` prints a
# newline in a name, its own or one an interpolated value carries, as `\n`, so
# each report is one line and a source `\n` is matched as those two characters.
# Every report must match exactly one declared pattern, so each report counts
# for one check: a report no pattern matches means the source scan misread,
# and one that two patterns match must be renamed until it names its check.
# Within one driver run (the lines up to its banner) no two reports may be the
# same line, so every case of a closure says which case it is.
#
# `count` prints the number of reports the source declares with every driver
# run once, which tools/test-baseline.sh holds against the base branch.
#
# What it cannot see:
# - A conditional check that ran fewer times than before: it owes one report.
# - A loop over a list (a `List.for_each!` lambda) owes one report per check in
#   its body, however long the list.
# - An unconditional call in a one-line `if ... else ...` counts as made, which
#   can only demand more reports than run.
# - Reachability is lexical: a mention of a definition's name inside a string
#   or a trailing comment counts as a call, which can only add checks to a set.
# - A check, or a call of a closure that checks, deleted from the source; the
#   count tools/test-baseline.sh e2e holds against the base branch drops.
set -eu
export LC_ALL=C
cd "${STRIDE_ROOT:-$(dirname "$0")/..}"

case "${1:-}" in
  offline|sync) set_name=$1; shift
    [ "$#" -gt 0 ] || { echo "e2e-checks: no log given" >&2; exit 2; } ;;
  count) set_name=count; shift ;;
  *) echo "usage: sh tools/e2e-checks.sh offline|sync LOG... | count" >&2; exit 2 ;;
esac
for log in "$@"; do
  [ -r "$log" ] || { echo "e2e-checks: cannot read $log" >&2; exit 2; }
done

# the entry first, then every module beside it
[ -r tests/e2e.roc ] || { echo "e2e-checks: cannot read tests/e2e.roc" >&2; exit 2; }
srcs=tests/e2e.roc
for f in tests/*.roc; do
  [ "$f" = tests/e2e.roc ] || srcs="$srcs $f"
done

# shellcheck disable=SC2086
awk -v set_name="$set_name" -v srcs="$srcs" -v src="tests/*.roc" '
# W marks an interpolation in a pattern: a control character no check name holds.
BEGIN {
  W = "\037"; top = ""; depth = 0; pending = 0; run = 1
  n = split(srcs, sl, " "); for (k = 1; k <= n; k++) issrc[sl[k]] = 1
}

function indent(s,    n) { n = 0; while (substr(s, n + 1, 1) == "\t") n++; return n }

# ── the RAN side: every passing check line from the logs, split into runs ──
!(FILENAME in issrc) {
  if (substr($0, 1, 7) == "  ok   ") {
    name = substr($0, 8); ran[++nran] = name
    if (((run, name) in inrun) && !(name in dupseen)) { dupseen[name] = 1; dup[++ndup] = name }
    inrun[run, name] = 1
  } else if ($0 ~ / CHECKS PASS$/) { banners[$0]++; run++ }
  next
}

# ── the DECLARED side ──
# the block of a module opens and closes at the margin; the lines inside it are read
# one tab shallower
FNR == 1 { inblock = 0 }
/^[A-Z][A-Za-z0-9_]* :: \[\]\.\{ *$/ {
  m = $0; sub(/ ::.*/, "", m); module[m] = 1
  inblock = 1; top = ""; depth = 0; next
}
inblock && /^\} *$/ { inblock = 0; top = ""; depth = 0; next }
{
  line = $0
  if (inblock) sub(/^\t/, "", line)
  ind = indent(line)
  blank = (line ~ /^[ \t]*$/)
  comment = (line ~ /^[ \t]*#/)
  if (line ~ /^program = \{/) {
    s = line; sub(/^program = \{/, "", s); sub(/\}.*/, "", s)
    n = split(s, parts, /[ ,]+/)
    for (k = 1; k <= n; k++) if (parts[k] != "") entries[parts[k]] = 1
  }
  # a top-level definition starts; any closure stack ends
  if (line ~ /^[a-z_][a-z0-9_]*!? = /) {
    top = line; sub(/ = .*/, "", top)
    if (top in at) bad[++nbad] = FILENAME ":" FNR " (" top "): defined again, after " at[top] "; a name is defined once across tests/"
    defined[top] = FNR; at[top] = FILENAME ":" FNR; depth = 0
    base[top] = 1
  } else if (line ~ /^[A-Za-z_]/) {
    top = ""; depth = 0
  }
  # a closure ends at the first code line indented no deeper than its own line
  if (!blank && !comment) while (depth > 0 && ind <= cl_ind[depth]) depth--
  # a closure defined on this line
  is_def = 0; one = ""
  if (top != "" && line ~ /^\t+[a-z_][a-z0-9_]*! = \|/) {
    cname = line; sub(/^\t+/, "", cname); sub(/ = .*/, "", cname)
    id = top "::" cname
    defined[id] = FNR; is_def = 1
    scope[top, cname] = id
    if (line ~ /[{|] *$/) { depth++; stack[depth] = id; cl_ind[depth] = ind; base[id] = -1 }
    else one = id
  } else if (depth > 0 && base[stack[depth]] == -1 && !blank && !comment) {
    base[stack[depth]] = ind + (line ~ /^\t+\{ *$/ ? 1 : 0)
  }
  if (comment) next
  # every `Name.member` this line holds, kept to hold against the modules
  s = line
  while (match(s, /[A-Z][A-Za-z0-9_]*\.[a-z_]/)) {
    before = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
    q = substr(s, RSTART, RLENGTH - 2)
    s = substr(s, RSTART + RLENGTH)
    if (before !~ /[A-Za-z0-9_.]/) { nq++; q_mod[nq] = q; q_at[nq] = FILENAME ":" FNR }
  }
  # who runs this line, and whether every run of it reaches the line
  if (one != "") { owner = one; uncond = 1 }
  else {
    owner = (depth > 0 && !is_def) ? stack[depth] : top
    if (is_def && depth > 1) owner = stack[depth - 1]
    uncond = (ind == base[owner]) || (owner == top && FNR == defined[top])
  }
  if (owner == "") next
  # every effectful name this line mentions: a call, or a reference
  s = line; skipdef = is_def
  while (match(s, /[a-z_][a-z0-9_]*!/)) {
    tok = substr(s, RSTART, RLENGTH)
    before = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
    s = substr(s, RSTART + RLENGTH)
    if (before ~ /[A-Za-z0-9_.]/) continue
    if (skipdef) { skipdef = 0; continue }
    callee = ((top, tok) in scope) ? scope[top, tok] : tok
    ncall++; call_from[ncall] = owner; call_to[ncall] = callee; call_uncond[ncall] = uncond
    mentions[top] = mentions[top] " " tok
  }
  # a check call left its first argument for this line
  if (pending) {
    t = line; sub(/^[ \t]+/, "", t)
    if (t != "") { site(pend_line, pend_def, pend_uncond, t); pending = 0 }
  }
  s = line
  while (match(s, /check(_near)?!\(/)) {
    before = RSTART > 1 ? substr(s, RSTART - 1, 1) : ""
    rest = substr(s, RSTART + RLENGTH)
    s = rest
    if (before ~ /[A-Za-z0-9_.]/) continue
    t = rest; sub(/^[ \t]+/, "", t)
    if (t == "") { pending = 1; pend_line = FILENAME ":" FNR; pend_def = owner; pend_uncond = uncond; continue }
    site(FILENAME ":" FNR, owner, uncond, t)
  }
  # the banner a driver ends on
  if (top ~ /^run_[a-z_]*!$/ && match(line, /Stdout\.line!\("[^"]*CHECKS PASS"\)/))
    banner_of[top] = substr(line, RSTART + 14, RLENGTH - 16)
}

# Records a check at line ln in definition d whose first argument starts text t.
function site(ln, d, u, t,    pat) {
  if (substr(t, 1, 1) != "\"") {
    if (d !~ /(^|::)check/) bad[++nbad] = ln " (" d "): a check named by an expression, not a literal, cannot be matched to its report"
    return
  }
  pos = 2
  pat = str_body(t)
  nsites++
  site_line[nsites] = ln; site_def[nsites] = d; site_pat[nsites] = pat; site_uncond[nsites] = u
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
function skip_interp(t,    dep, c) {
  dep = 1
  while (pos <= length(t)) {
    c = substr(t, pos, 1)
    if (c == "\"") { pos++; str_body(t); continue }
    if (c == "{") dep++
    else if (c == "}") { dep--; if (dep == 0) { pos++; return } }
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

function top_of(d) { sub(/::.*/, "", d); return d }

function reach(root,    queue, head, tail, d, n, toks, k) {
  head = 1; tail = 0
  if ((root in defined) && !(root in seen)) { seen[root] = 1; queue[++tail] = root }
  while (head <= tail) {
    d = queue[head++]; mark[d] = 1
    n = split(mentions[d], toks, " ")
    for (k = 1; k <= n; k++)
      if ((toks[k] in defined) && !(toks[k] in seen)) { seen[toks[k]] = 1; queue[++tail] = toks[k] }
  }
}

# Whether a definition reaches a check, through every definition it names:
# a `run_*!` that reaches none drives no check, and is a role, not a driver.
function reaches_check(root,    queue, head, tail, d, n, toks, k, been) {
  head = 1; tail = 0
  if (!(root in defined)) return 0
  been[root] = 1; queue[++tail] = root
  while (head <= tail) {
    d = queue[head++]
    if (d in has_site) return 1
    n = split(mentions[d], toks, " ")
    for (k = 1; k <= n; k++)
      if ((toks[k] in defined) && !(toks[k] in been)) { been[toks[k]] = 1; queue[++tail] = toks[k] }
  }
  return 0
}

# How many times definition d runs: a driver by its banners, anything else by
# the unconditional calls made to it.
function runs(d,    total, c) {
  if (d in memo) return memo[d]
  if (d in busy) return 0
  busy[d] = 1
  if (d in isdriver) total = drv_runs[d]
  else {
    total = 0
    for (c = 1; c <= ncall; c++)
      if (call_to[c] == d && call_uncond[c] && call_from[c] != d) total += runs(call_from[c])
  }
  delete busy[d]
  memo[d] = total
  return total
}

END {
  for (k = 1; k <= nq; k++)
    if (q_mod[k] in module) bad[++nbad] = q_at[k] ": names a definition through its module " q_mod[k] "; import it with exposing, since the scan reads no qualified call"
  for (e in entries) reach(e)
  for (d in mark) live[d] = 1
  for (d in mark) delete mark[d]
  for (k in seen) delete seen[k]
  for (i = 1; i <= nsites; i++) has_site[site_def[i]] = 1
  n = split(mentions["init!"], toks, " ")
  ndrivers = 0
  for (k = 1; k <= n; k++) {
    dr = toks[k]
    if (dr !~ /^run_[a-z_]*!$/ || !(dr in defined) || (dr in isdriver)) continue
    if (!reaches_check(dr)) continue
    if (set_name != "count" && (set_name == "offline") != (dr == "run_all!")) continue
    isdriver[dr] = 1; ndrivers++; reach(dr)
    if (set_name == "count") { drv_runs[dr] = 1; continue }
    if (!(dr in banner_of)) { bad[++nbad] = at[dr] " (" dr "): this driver prints no `... CHECKS PASS` banner, so its runs cannot be counted"; continue }
    drv_runs[dr] = banners[banner_of[dr]] + 0
    if (drv_runs[dr] == 0) bad[++nbad] = at[dr] " (" dr "): the logs hold no run of this driver (no \"" banner_of[dr] "\" line)"
  }
  if (ndrivers == 0) { print "e2e-checks: init! dispatches to no " set_name " driver in " src; exit 1 }

  for (i = 1; i <= nsites; i++) {
    d = site_def[i]; t = top_of(d)
    if (!(t in live)) { bad[++nbad] = site_line[i] " (" d "): no entry point of program reaches this definition, so no driver runs its checks"; continue }
    if (!(t in mark)) continue
    p = site_pat[i]
    need = site_uncond[i] ? runs(d) : 0
    if (need < 1) need = 1
    declared += need
    want[p] += need
    lines[p] = lines[p] " " site_line[i]
    if (index(p, W)) wild[p] = 1
  }
  if (set_name == "count") {
    if (nbad > 0) { for (i = 1; i <= nbad; i++) print "e2e-checks: " bad[i] > "/dev/stderr"; exit 1 }
    print declared + 0; exit 0
  }

  # attribute every report to the one pattern it matches
  for (r = 1; r <= nran; r++) {
    nm = ran[r]; hit = ""; other = ""; nhit = 0
    if (nm in want) { hit = nm; nhit = 1 }
    for (p in wild) if (matches(nm, p)) { nhit++; if (hit == "") hit = p; else other = p }
    if (nhit == 1) have[hit]++
    else if (nhit == 0) bad[++nbad] = src ": a report no declared check matches, so the source scan misread: \"" nm "\""
    else if (!((hit, other) in ambiguous)) {
      ambiguous[hit, other] = 1
      a = hit; gsub(W, "*", a); o = other; gsub(W, "*", o)
      bad[++nbad] = substr(lines[hit], 2) " and" lines[other] ": \"" a "\" and \"" o "\" both match the report \"" nm "\"; rename one so each report names its check"
    }
  }
  for (k = 1; k <= ndup; k++) bad[++nbad] = src ": one driver run reported \"" dup[k] "\" twice; name each case so every report is its own"
  for (p in want) {
    if ((have[p] + 0) < want[p]) {
      shown = p; gsub(W, "*", shown)
      bad[++nbad] = substr(lines[p], 2) ": declares \"" shown "\" to report " want[p] " time(s), and the run reported it " (have[p] + 0)
    }
  }
  if (nbad > 0) {
    print "e2e-checks: " nbad " problem(s) with the checks " src " declares for the " set_name " drivers:"
    for (i = 1; i <= nbad; i++) print "  " bad[i]
    exit 1
  }
  if (declared == 0) { print "e2e-checks: the " set_name " drivers declare no checks in " src "; the scan read nothing"; exit 1 }
  print "e2e-checks: all " declared " reports the " set_name " drivers declare came in (" nran " passing reports)"
}
' $srcs "$@"
