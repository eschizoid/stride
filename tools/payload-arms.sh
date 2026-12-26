#!/usr/bin/env sh
# payload-arms: every form in the command table has its success payload
# validated against the schema the table names for it.
#
# Usage: sh tools/payload-arms.sh [--counts|--arms] HELP_JSON [LOOP_SKIPS]
#
# HELP_JSON is a file holding `stride --json --help`. LOOP_SKIPS is a
# comma-separated list of form names the table-driven conformance loop in
# tests/E2eAgent.roc runs but cannot validate (no payload on its fixture).
#
# A form is covered in one of two ways:
# - the conformance loop: its schema is not empty, it neither writes nor reaches
#   the network, every required argument has an example in the table, and it is
#   not in LOOP_SKIPS. These are the loop's own selection rules.
# - an explicit arm: a line in tests/*.roc that validates (it calls
#   validate.jq, validate_schema!, validate!, validate_file! or conforms!,
#   the last matching payload_conforms!, the shared helper in E2eKit),
#   names the form's schema (`<schema>.json` or `"<schema>"`) and names the form
#   itself. A line naming several forms counts for the longest, so a
#   `complete latest` arm covers `complete latest` and not `complete`.
#
# Default output: one line per form that is covered neither way, nothing when
# every form is. `--counts` prints `forms=N loop=L arms=A`; `--arms` prints the
# forms an explicit arm covers. Adding a form or an arm edits nothing here.
#
# What it cannot see: whether an arm runs, and whether it runs the form it
# names. tools/e2e-checks.sh holds that every check in the source is reported
# passing, which is what makes a declared arm a run one.
set -eu
export LC_ALL=C
cd "${STRIDE_ROOT:-$(dirname "$0")/..}"

mode=list
case "${1:-}" in --counts) mode=counts; shift ;; --arms) mode=arms; shift ;; esac
help=${1:-}
skips=${2:-}
[ -f "$help" ] || { echo "usage: sh tools/payload-arms.sh [--counts|--arms] HELP_JSON [LOOP_SKIPS]" >&2; exit 2; }

forms=$(mktemp)
trap 'rm -f "$forms"' EXIT
jq -r --arg skips "$skips" '
  ($skips | split(",") | map(select(. != ""))) as $skip
  | .data.commands[]
  | select(.schema != "")
  | [ .name,
      (.schema | sub("\\.json$"; "")),
      (if .mutates == false and .network == false
          and ([.args[] | select(.required) | select(.example == "")] | length) == 0
          and ((.name | IN($skip[])) | not)
       then "1" else "0" end) ]
  | @tsv' "$help" > "$forms"
[ -s "$forms" ] || { echo "payload-arms: $help lists no form with a schema" >&2; exit 4; }

cat tests/*.roc | awk -v mode="$mode" -F'\t' '
  FNR == NR { name[++n] = $1; schema[n] = $2; loop[n] = $3; next }
  function bounded(line, word,    rest, at, before, after, off) {
    rest = line; off = 0
    while ((at = index(rest, word)) > 0) {
      before = (off + at > 1) ? substr(line, off + at - 1, 1) : " "
      after = substr(line, off + at + length(word), 1)
      if (before !~ /[A-Za-z0-9_-]/ && after !~ /[A-Za-z0-9_-]/) return 1
      off += at; rest = substr(line, off + 1)
    }
    return 0
  }
  /validate\.jq|validate_schema!\(|validate!\(|validate_file!\(|conforms!\(/ {
    best = 0
    for (i = 1; i <= n; i++) {
      if (index($0, schema[i] ".json") == 0 && index($0, "\"" schema[i] "\"") == 0) continue
      if (!bounded($0, name[i])) continue
      if (best == 0 || length(name[i]) > length(name[best])) best = i
    }
    if (best) arm[best] = 1
  }
  END {
    nl = 0; na = 0
    for (i = 1; i <= n; i++) { if (loop[i] == "1") nl++; if (arm[i]) na++ }
    if (mode == "counts") { printf "forms=%d loop=%d arms=%d\n", n, nl, na; exit }
    for (i = 1; i <= n; i++) {
      if (mode == "arms") { if (arm[i]) print name[i] }
      else if (loop[i] != "1" && !arm[i]) print name[i]
    }
  }' "$forms" -
