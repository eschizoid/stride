#!/usr/bin/env bash
# Compares two builds of one fake athlete, the first from its shape_<name>
# function in tools/fake-athletes.sh and the second from its spec in
# tests/athletes/, table by table: every row of every table, each column
# but the times of writing (a column named *_at, and the config rows
# whose key ends in _at, _epoch or _mark: a sync's time and its read
# windows), sorted. Prints each table that differs with its
# first differing rows and exits 1; prints nothing and exits 0 when every
# table holds the same rows.
#
# usage: bash tools/athlete-port-check.sh <shell home> <spec home>
set -eu
[ $# -eq 2 ] || { echo "usage: bash tools/athlete-port-check.sh <shell home> <spec home>" >&2; exit 2; }
a="$1/.stride/db.sqlite" b="$2/.stride/db.sqlite"
for f in "$a" "$b"; do [ -s "$f" ] || { echo "athlete-port-check: no database at $f" >&2; exit 2; }; done
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM
tables() { sqlite3 "$1" "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"; }
[ "$(tables "$a")" = "$(tables "$b")" ] || { echo "the two databases hold different tables:"; diff <(tables "$a") <(tables "$b") || true; exit 1; }
rc=0
for t in $(tables "$a"); do
  cols="$(sqlite3 "$a" "SELECT group_concat(quote(name), ', ') FROM pragma_table_xinfo('$t') WHERE name NOT LIKE '%\_at' ESCAPE '\\'")"
  [ -n "$cols" ] || continue
  keep="1"
  [ "$t" = config ] && keep="key NOT LIKE '%\_at' ESCAPE '\\' AND key NOT LIKE '%\_epoch' ESCAPE '\\' AND key NOT LIKE '%\_mark' ESCAPE '\\'"
  for side in a b; do
    eval "db=\$$side"
    sqlite3 "$db" "SELECT $(printf '%s' "$cols" | sed "s/'\([^']*\)'/quote(\"\1\")/g") FROM \"$t\" WHERE $keep" | LC_ALL=C sort > "$work/$side"
  done
  if ! cmp -s "$work/a" "$work/b"; then
    rc=1
    echo "table $t differs ($(wc -l < "$work/a" | tr -d ' ') rows from the shell, $(wc -l < "$work/b" | tr -d ' ') from the spec):"
    diff "$work/a" "$work/b" | head -n 6 | cut -c1-300
  fi
done
exit $rc
