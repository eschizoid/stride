#!/usr/bin/env bash
# analyze-tables: the engine computes the same tables from the same data on
# every operating system.
#
#   analyze-tables.sh reset <home> <out home>
#       copies <home>/.stride/db.sqlite to <out home>/.stride/db.sqlite with
#       every computed table emptied, so the next `stride analyze` there
#       scores every session from the stored streams and settings
#   analyze-tables.sh dump <db>
#       prints every table of <db>, each under its name, its rows ordered by
#       every column, each value as SQLite quotes it
#   analyze-tables.sh diff <db a> <db b>
#       fails, printing the first differences, unless the two dumps are equal
#       and <db a>'s activity_metrics holds at least one row
#
# CI resets the beginner's and the phone runner's homes (tools/fake-athletes.sh)
# on Linux, analyzes one copy there with the Linux command and another on
# Windows with the command the Windows package carries, and diffs the two on
# Windows. Both dumps are written by one sqlite3, so a value prints the same
# way on both sides only when it is the same value; SQLite's quote mode
# prints a REAL with as many digits as it takes to read it back exactly.
# SQLITE3 names the sqlite3 to run (default: the one on the PATH).
#
# The computed tables are the ones `stride analyze` rebuilds: activity_metrics,
# activity_segments, daily_load and strength_sets. activity_metrics'
# computed_at is the clock time of the run, so the dump leaves it out. daily_load
# runs to the day of the analyze, so when midnight falls between the two runs one
# holds a day more; `diff` compares it up to the last day both hold, and fails when
# their last days are more than one apart or either holds none.
#
# What this cannot see: a computed table missing from that list keeps the rows the
# Linux build wrote in both copies, so a new computed table joins the list in
# `reset`; and a number the engine computes at read time without storing it
# (a command's payload) is outside every table.
set -euo pipefail

sq="${SQLITE3:-sqlite3}"
computed="activity_metrics activity_segments daily_load strength_sets"
usage="usage: analyze-tables.sh reset <home> <out home> | dump <db> | diff <db a> <db b>"

dump() {
  db="$1"
  through="${2:-9999-12-31}"
  for t in $("$sq" "$db" "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name" | tr -d '\r'); do
    cols=$("$sq" "$db" "SELECT group_concat('\"' || name || '\"', ', ') FROM (SELECT name FROM pragma_table_info('$t') WHERE name != 'computed_at' ORDER BY cid)" | tr -d '\r')
    n=$("$sq" "$db" "SELECT COUNT(*) FROM pragma_table_info('$t') WHERE name != 'computed_at'" | tr -d '\r')
    order=$(seq 1 "$n" | paste -sd, -)
    echo "== $t"
    where=""
    [ "$t" = daily_load ] && where="WHERE day <= '$through'"
    "$sq" -cmd ".mode quote" "$db" "SELECT $cols FROM \"$t\" $where ORDER BY $order" | tr -d '\r'
  done
}

case "${1:-}" in
  reset)
    [ $# -eq 3 ] || { echo "$usage" >&2; exit 2; }
    src="$2/.stride/db.sqlite"
    [ -f "$src" ] || { echo "analyze-tables: no database at $src" >&2; exit 2; }
    mkdir -p "$3/.stride"
    out="$3/.stride/db.sqlite"
    rm -f "$out" "$out-wal" "$out-shm"
    "$sq" "$src" ".backup '$out'"
    for t in $computed; do "$sq" "$out" "DELETE FROM $t"; done
    left=$("$sq" "$out" "SELECT (SELECT COUNT(*) FROM activity_metrics) + (SELECT COUNT(*) FROM activity_segments) + (SELECT COUNT(*) FROM daily_load) + (SELECT COUNT(*) FROM strength_sets)" | tr -d '\r')
    [ "$left" = 0 ] || { echo "analyze-tables: $out still holds $left computed rows" >&2; exit 1; }
    ;;
  dump)
    [ $# -eq 2 ] || { echo "$usage" >&2; exit 2; }
    dump "$2"
    ;;
  diff)
    [ $# -eq 3 ] || { echo "$usage" >&2; exit 2; }
    scored=$("$sq" "$2" "SELECT COUNT(*) FROM activity_metrics" | tr -d '\r')
    [ "$scored" -gt 0 ] || { echo "analyze-tables: $2 holds no scored session, so there is nothing to compare" >&2; exit 1; }
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    last_a=$("$sq" "$2" "SELECT MAX(day) FROM daily_load" | tr -d '\r')
    last_b=$("$sq" "$3" "SELECT MAX(day) FROM daily_load" | tr -d '\r')
    gap=$("$sq" ":memory:" "SELECT COALESCE(ABS(julianday('$last_a') - julianday('$last_b')) <= 1, 0)" | tr -d '\r')
    [ "$gap" = 1 ] || { echo "analyze-tables: daily_load ends on '$last_a' in $2 and '$last_b' in $3, more than a midnight apart" >&2; exit 1; }
    through="$last_a"
    if [ "$last_b" '<' "$last_a" ]; then through="$last_b"; fi
    dump "$2" "$through" > "$tmp/a"
    dump "$3" "$through" > "$tmp/b"
    if cmp -s "$tmp/a" "$tmp/b"; then
      echo "analyze-tables: the same $(wc -l < "$tmp/a" | tr -d ' ') lines, $scored sessions scored, in $2 and $3"
    else
      echo "analyze-tables: $2 and $3 differ ($(diff "$tmp/a" "$tmp/b" | grep -c '^[<>]') lines):" >&2
      diff "$tmp/a" "$tmp/b" | head -n 60 >&2 || true
      exit 1
    fi
    ;;
  *)
    echo "$usage" >&2
    exit 2
    ;;
esac
