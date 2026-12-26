#!/usr/bin/env bash
# The published window on a fake athlete's home: each lift asked for by name
# reaches the 3D body, a mistake is shown in both forms, and each is captured.
#   lifts.sh <stride-app folder> <home>
set -euo pipefail
app="$(cd "$1" && pwd)"
export HOME="$2" STRIDE_API_BASE=http://127.0.0.1:9
stride="$app/bin/stride"
"$app/stride-app" > window.log 2>&1 &
trap 'pkill -f "$app/stride-viz" || true; tail -20 window.log "$HOME/.stride/viz.log" 2>/dev/null || true' EXIT
until_ok() { local what=$1; shift; for _ in $(seq 1 120); do if "$@" >/dev/null 2>&1; then echo "ok    $what"; return; fi; sleep 1; done; echo "::error::FAIL $what"; "$stride" viz --json | jq -c .data.focus || true; exit 1; }
live() { [ "$("$stride" viz --json | jq -r '.data.focus.live')" = true ]; }
demo() { [ "$("$stride" viz --json | jq -r "$1")" = "$2" ]; }
keep() { local f; f="$("$stride" viz show capture=png --wait --json | jq -r .data.result)"; [ -s "$f" ] || { echo "::error::FAIL no picture for $1"; exit 1; }; mkdir -p kept; cp -f "$f" "$1"; echo "ok    $1"; }
until_ok "the window is live" live
for lift in "Goblet Squat" "Dumbbell Row"; do
  "$stride" viz show lift="$lift" --wait --json | jq -c '{status: .data.status, error: .data.error}'
  until_ok "$lift is on the body" demo '.data.focus.lift == "'"$lift"'" and (.data.focus.demo.exercise // "") != ""' true
  "$stride" viz --json | jq -c .data.focus.demo
  sleep 3
  keep 
| jq -c '{status: .data.status, error: .data.error, result: .data.result}'
  mkdir -p kept; command cp -f "$HOME/.stride/captures/lifts.png" "kept/${lift// /-}.png"
done
for form in wrong right; do
  "$stride" viz show lift="Goblet Squat" mistake=knees form=$form --wait --json | jq -c '{status: .data.status, error: .data.error}'
  until_ok "the knees mistake shows $form" demo '(.data.focus.demo.mistake // "") != "" and .data.focus.demo.form == "'$form'"' true
  sleep 3
  keep "kept/knees-$form.png"
done
