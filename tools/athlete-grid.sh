#!/usr/bin/env sh
# The fake athletes' grid (ADR 0028), read from their specs: every major
# sport has an athlete who trains it as most athletes do, hard sessions
# among the easy ones, and one who never trains hard, and every edge case
# has an athlete that catches it, each saying which fault. The sports, the
# levels and the edge cases are the enums of `grid` and `edges` in
# schemas/athlete.json, so a sport added there demands both columns and an
# edge case added there demands its athlete.
#
# Fails, naming each, when a spec does not conform to schemas/athlete.json,
# when a cell of sport by level or an edge case has no athlete, when an
# edge case's athlete states no fault it catches, or when an athlete fills
# no cell and no edge case. What a spec claims is held by its build in
# tools/fake-athletes.sh (an athlete who never trains hard fails its build
# if a session reads as hard); this gate holds only that the grid is whole.
#
# usage: sh tools/athlete-grid.sh
set -eu
root="$(cd "$(dirname "$0")/.." && pwd -P)"
schema="$root/schemas/athlete.json"
specs="$root/tests/athletes"
command -v jq > /dev/null 2>&1 || { echo "athlete-grid: needs jq" >&2; exit 2; }
set -- "$specs"/*.json
[ -f "$1" ] || { echo "athlete-grid: no spec under tests/athletes" >&2; exit 1; }

fail=""
for f in "$@"; do
  bad="$(jq -n -r --slurpfile schema "$schema" -f "$root/tools/validate.jq" "$f" 2>&1)" || bad="${bad:-jq could not read it}"
  [ -z "$bad" ] || fail="$fail
tests/athletes/$(basename "$f") does not conform to schemas/athlete.json:
$bad"
done
[ -z "$fail" ] || { echo "athlete-grid:$fail" >&2; exit 1; }

missing="$(jq -rn --slurpfile schema "$schema" '
  [inputs | {name, grid: (.grid // []), edges: (.edges // [])}] as $all
  | $schema[0].properties.grid.items.properties as $cell
  | $schema[0].properties.edges.items.properties.case.enum as $cases
  | ([$cell.sport.enum[] as $sport | $cell.level.enum[] as $level
      | select([$all[].grid[] | select(.sport == $sport and .level == $level)] | length == 0)
      | "no athlete fills \($sport) at the level \($level)"]
    + [$cases[] as $c | select([$all[].edges[] | select(.case == $c)] | length == 0)
      | "no athlete catches the edge case \($c)"]
    + [$all[] | .name as $n | .edges[] | select((.catches // "") | test("^ *$"))
      | "\($n) names the edge case \(.case) and states no fault it catches"]
    + [$all[] | select((.grid | length) == 0 and (.edges | length) == 0)
      | "\(.name) fills no cell of the grid and catches no edge case"])[]' "$@")"
[ -z "$missing" ] || { printf 'athlete-grid: %s\n' "$missing" >&2; exit 1; }
