#!/usr/bin/env sh
# judgment-rows: every judgment-tier row of one database is in another,
# unchanged (ADR 0000 §3: judgment-tier data survives every upgrade).
#
# Usage: sh tools/judgment-rows.sh BEFORE AFTER
#
# BEFORE and AFTER are SQLite files: typically a release's database as that
# release left it, and the same database once the current stride has migrated
# it. The judgment tier is `config`, `planned_sessions` (named `prescriptions`
# before the rename migration), `ratings`, `rating_declined`, `events`, `threshold_tests` and
# `told_efforts`. For each of those BEFORE has, every column BEFORE's table has
# must still exist in AFTER's, and every row of BEFORE must be a row of AFTER on
# those columns, each value compared as SQLite's own literal (quote()). AFTER
# may hold more rows and more columns: a migration adds, it never takes away.
#
# Prints one line per missing table, missing column or missing or changed row,
# and nothing when every row survived. Exit 0 either way; 4 when a file cannot
# be read.
set -eu
export LC_ALL=C

before=${1:-}
after=${2:-}
[ -f "$before" ] && [ -f "$after" ] || { echo "usage: sh tools/judgment-rows.sh BEFORE AFTER" >&2; exit 2; }
sqlite3 "$before" "SELECT 1" >/dev/null 2>&1 || { echo "judgment-rows: cannot read $before" >&2; exit 4; }
sqlite3 "$after" "SELECT 1" >/dev/null 2>&1 || { echo "judgment-rows: cannot read $after" >&2; exit 4; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

table_in() { sqlite3 "$1" "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = '$2'"; }

for t in config planned_sessions ratings rating_declined events threshold_tests told_efforts; do
  src=$t
  if [ "$t" = planned_sessions ] && [ "$(table_in "$before" planned_sessions)" = 0 ]; then src=prescriptions; fi
  [ "$(table_in "$before" "$src")" = 1 ] || continue
  if [ "$(table_in "$after" "$t")" = 0 ]; then
    echo "$t: the table is gone"
    continue
  fi
  cols=$(sqlite3 "$before" "SELECT name FROM pragma_table_info('$src') ORDER BY cid")
  kept=" $(sqlite3 "$after" "SELECT name FROM pragma_table_info('$t')" | tr '\n' ' ') "
  expr=""
  gone=0
  for c in $cols; do
    case "$kept" in *" $c "*) ;; *)
      echo "$t.$c: the column is gone"
      gone=1
      ;;
    esac
    expr="$expr${expr:+ || '|' || }'$c=' || quote($c)"
  done
  [ "$gone" = 0 ] || continue
  sqlite3 "$before" "SELECT $expr FROM $src" | sort > "$work/before"
  sqlite3 "$after" "SELECT $expr FROM $t" | sort > "$work/after"
  comm -23 "$work/before" "$work/after" | sed "s/^/$t: missing or changed: /"
done
