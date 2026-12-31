#!/usr/bin/env bash
# Starts the real window against every fake athlete tools/fake-athletes.sh
# built and captures the views named, through the window's own bus: for
# each view a directive (view, capture 'png') must close `applied` with a
# `result` naming a PNG written after it, which is copied to
# <out>/<shape>/<file>. The career view is captured once per page: the
# pages F cycles are every family with a trend, then every sport and place
# with a told share of work, then every family with sessions and none
# (Career.cycle_fams), counted here from the tables the window reads, and
# the window's focus row must name each page's family before its capture.
# The session trace is captured once per family with a detected work
# interval, on that family's newest such session, which the window's focus
# row must name before its capture, so the blocks show; an athlete with
# none is captured on the session the trace opens on. It is captured again
# on each family's newest session whose share of work is not told or that
# was not read, so its reason shows, and on the newest open-water swim
# with a told share. The lifts tab is captured on the athlete's own lifts,
# then on the coach's picks in four states (capture_picks). The map's
# routes mode (view 10) is captured for every athlete, its empty state for
# one whose sessions hold no route; its heat and play modes (11 and 12)
# are captured only for an athlete with a route (has_routes). The map's
# streets are tiles OpenFreeMap serves, so a run that captures it needs the
# network. A directive
# that closes any other way, a capture with no file, a page or session the
# focus never names, a window that ends, or a beginner whose lifts capture
# did not open its goblet squat from the library the launcher names (the
# window's "lift demo:" line) fails the run, naming the shape and the
# view, and prints the window's output.
#
# The window is started by a launcher with HOME set to the shape's home: the
# macOS bundle's Contents/MacOS/launcher, or the linux package's stride-app,
# either of which changes to that home, so captures land in its captures/
# folder. F reaches the window through `xdotool` under X (CI's viz-shapes
# jobs run this under xvfb-run) and through System Events on macOS, which needs
# the terminal to hold the Accessibility permission. The window runs still
# (STRIDE_VIZ_STILL=1, Ui.Model's `still`): its clock is the home's last sync,
# its animations hold their first phase, it reads no pointer and starts no
# sync, so two runs of one build over one home capture the same bytes.
#
# usage: bash tools/viz-shapes.sh <launcher> <homes dir> <out dir> [views] [shape ...]
#   views: a comma-separated list of view ids, default every view the
#   window publishes (0 to 12, 14 and 15); the career view is 8.
set -euo pipefail

[ $# -ge 3 ] || { echo "usage: bash tools/viz-shapes.sh <launcher> <homes dir> <out dir> [views] [shape ...]" >&2; exit 2; }
command -v sqlite3 >/dev/null 2>&1 || { echo "viz-shapes: needs sqlite3" >&2; exit 2; }
launcher="$1"
homes="$(cd "$2" && pwd -P)"
mkdir -p "$3"
out="$(cd "$3" && pwd -P)"
views="${4:-0,1,2,3,4,5,6,7,8,9,10,11,12,14,15}"
shift 3
[ $# -gt 0 ] && shift
[ -x "$launcher" ] || { echo "viz-shapes: $launcher is not an executable" >&2; exit 2; }
shapes="${*:-$(cd "$homes" && for d in */; do [ -f "$d.stride/db.sqlite" ] && printf '%s ' "${d%/}"; done)}"
[ -n "$shapes" ] || { echo "viz-shapes: no fake athlete under $homes (build them with tools/fake-athletes.sh)" >&2; exit 2; }
case "$(uname)" in
  Darwin) command -v osascript >/dev/null 2>&1 || { echo "viz-shapes: needs osascript to press F" >&2; exit 2; } ;;
  *) [ -n "${DISPLAY:-}" ] || { echo "viz-shapes: needs a display; run it under xvfb-run" >&2; exit 2; }
     command -v xdotool >/dev/null 2>&1 || { echo "viz-shapes: needs xdotool to press F" >&2; exit 2; } ;;
esac

limit="${STRIDE_SHAPES_TIMEOUT:-120}"
pid=""
shape=""
db=""
log=""
stop_window() {
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  pid=""
}
trap stop_window EXIT INT TERM

q() { sqlite3 -cmd '.timeout 5000' "$db" "$1"; }

fail() {
  echo "viz-shapes: FAIL $shape: $1" >&2
  echo "viz-shapes: the window's output:" >&2
  tail -n 40 "$log" >&2 2>/dev/null || true
  exit 1
}

# waits, while the window runs and at most $limit seconds, for a query to
# print something, and leaves it in $answer
await() {
  local waited=0
  while [ "$waited" -lt "$limit" ]; do
    answer="$(q "$2" 2>/dev/null || true)"
    [ -n "$answer" ] && return 0
    kill -0 "$pid" 2>/dev/null || fail "the window ended while waiting for $1"
    sleep 1; waited=$((waited + 1))
  done
  fail "no answer within ${limit}s for $1"
}

# presses F in the window
press_f() {
  case "$(uname)" in
    Darwin)
      osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true" \
        -e 'delay 0.3' -e 'tell application "System Events" to keystroke "f"' >/dev/null ||
        fail "System Events could not press F (the terminal needs the Accessibility permission)" ;;
    *)
      local w
      w="$(xdotool search --onlyvisible --name '^Stride$' 2>/dev/null | head -n 1 || true)"
      [ -n "$w" ] || fail "no window named Stride to press F in"
      xdotool windowfocus --sync "$w" key f ;;
  esac
}

# writes a directive and waits for it to close applied, with no error
direct() {
  local what="$1" fields="$2" values="$3" id status err
  id="$(q "INSERT INTO viz_directives ($fields) VALUES ($values); SELECT last_insert_rowid();")"
  await "$what to close" "SELECT status || '|' || COALESCE(result, '') || '|' || COALESCE(error, '') FROM viz_directives WHERE id = $id AND status <> 'pending'"
  IFS='|' read -r status result err <<<"$answer"
  [ "$status" = applied ] && [ -z "$err" ] || fail "$what: the directive closed $status: ${err:-no error given}"
}

# captures the view a directive lands on and copies the PNG to <out
# dir>/<shape>/<name>, the window's own file name when `name` is empty
capture() {
  local what="$1" view="$2" name="$3" mark
  mark="$(mktemp)"
  # a second between the mark and the directive, so a file system that
  # compares whole seconds still orders the capture after it
  sleep 1
  direct "$what" "view, capture" "$view, 'png'"
  [ -s "$result" ] || fail "$what: no file at '$result', the file the directive names"
  [ "$result" -nt "$mark" ] || fail "$what: $result was not written after the directive"
  rm -f "$mark"
  command cp -f "$result" "$out/$shape/${name:-$(printf '%02d' "$view")-$(basename "$result")}"
  echo "viz-shapes: $shape: ${name:-$(printf '%02d' "$view")-$(basename "$result")}"
}

# the sessions the trace is captured on: each family's newest session with a
# detected work interval, as family|activity id, so its blocks show
trace_sessions() {
  q "SELECT fam || '|' || id FROM (
       SELECT COALESCE(sport_family, sport_type) AS fam, id,
         ROW_NUMBER() OVER (PARTITION BY COALESCE(sport_family, sport_type) ORDER BY start_local DESC, id DESC) AS rn
       FROM activities WHERE id IN (SELECT activity_id FROM activity_segments WHERE kind = 'work'))
     WHERE rn = 1 ORDER BY fam"
}

# Every session of a family the work-share reader reads (core
# WorkShare.read_families) with what it stored, and the place it was
# recorded in as core Sports.place_sql states it: water for a row on the
# water, '' where the session's speed is its own, indoor otherwise.
works_sql="SELECT a.id AS id, a.start_local AS start_local, a.sport_family AS fam, a.sport_type AS sport,
       CASE WHEN (a.sport_type = 'Rowing' AND a.trainer IS 0) THEN 'water'
            WHEN (CASE WHEN a.sport_type = 'Rowing' THEN a.trainer IS NOT 0 WHEN a.sport_type IN ('VirtualRun', 'VirtualRow') THEN 1
                       ELSE NOT (a.sport_type IN ('VirtualRide', 'VirtualRun', 'VirtualRow') OR a.trainer IS 1) END) THEN ''
            ELSE 'indoor' END AS place,
       COALESCE(m.work_basis, '') <> '' AND m.work_s IS NOT NULL AS told, COALESCE(m.work_reason, '') AS reason,
       COALESCE(m.route_gps_used, 0) AS gps
     FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
     WHERE a.sport_family IN ('Ride', 'Run', 'Rowing', 'Swim', 'Walk') AND (m.work_basis IS NOT NULL OR m.work_reason IS NOT NULL)"

# the trace's further sessions: each family's newest session whose share is
# not told or that was not read, for a reason the engine words, and the
# newest open-water swim with a told share, as family|activity id|file
work_trace_sessions() {
  q "SELECT fam || '|' || id || '|' || f FROM (
       SELECT fam, id, '02-trace-' || fam || '-no-share.png' AS f,
         ROW_NUMBER() OVER (PARTITION BY fam ORDER BY start_local DESC, id DESC) AS rn
       FROM ($works_sql) WHERE NOT told AND reason IN ('uncertain_speed', 'too_coarse', 'too_sparse', 'no_signal')
       UNION ALL
       SELECT fam, id, '02-trace-Swim-open-water.png',
         ROW_NUMBER() OVER (ORDER BY start_local DESC, id DESC)
       FROM ($works_sql) WHERE fam = 'Swim' AND told AND gps = 1)
     WHERE rn = 1 ORDER BY f"
}

# the career view's pages as Career.cycle_fams orders them: each family and
# kind with a trend, the most months first; then each sport and place with
# a told share of work, the most told sessions first and, among equals, the
# one told first (CareerWork.pages); then each family with sessions and no
# trend, the most sessions first
career_pages() {
  q "SELECT fam || '|' || kind FROM (
       SELECT fam, kind, COUNT(*) AS n, 0 AS part, '' AS f0 FROM monthly_threshold WHERE kind <> 'tonnage' GROUP BY fam, kind
       UNION ALL
       SELECT fam, 'work-' || sport || CASE WHEN place = '' THEN '' ELSE '-' || place END, COUNT(*), 1, MIN(start_local || printf('%020d', id))
       FROM ($works_sql) WHERE told GROUP BY fam, sport, place
       UNION ALL
       SELECT 'Run', 'races', 1, 2, '' WHERE EXISTS (SELECT 1 FROM activity_race_bests WHERE sport_type = 'Run' COLLATE NOCASE AND setting = 'outdoor')
       UNION ALL
       SELECT COALESCE(sport_family, sport_type), 'none', COUNT(*), 3, '' FROM activities
       WHERE COALESCE(sport_family, sport_type) NOT IN (SELECT fam FROM monthly_threshold WHERE kind <> 'tonnage')
       GROUP BY COALESCE(sport_family, sport_type))
     ORDER BY part, n DESC, f0, fam"
}

# The lifts tab's coach's picks (LiftPicks), after its own lifts: a set
# written as `stride viz picks` stores it, four picks with a left-out line,
# opens the picks on the first by itself, which the focus row's demo names;
# a logged pick asked by its id with a mistake, which demo_mistake names; a
# set the coach answered with no pick; and, the set taken away, the mode
# before any ask, which nothing in the focus row names, so it is captured
# once two polls have passed.
capture_picks() {
  q "BEGIN; DELETE FROM viz_picks; INSERT OR REPLACE INTO viz_ask (id, asked, asked_on, left_out) VALUES (1, 'something for my legs', date('now'), '2 that need a leg-press machine, which your gym doesn''t have'); INSERT INTO viz_picks (ord, exercise, reason) VALUES (1, 'barbell-squat', 'the same squat as your Goblet Squat, with the bar on your back; you said the gym has a rack'), (2, 'dumbbell-goblet-squat', 'you already log it every week; the other picks work your legs in other ways'), (3, 'bulgarian-split-squat', 'one leg at a time, with the dumbbells you have'), (4, 'glute-bridge', 'it needs nothing but the floor'); COMMIT;"
  await "the coach's picks to open on the first" "SELECT 1 FROM viz_focus WHERE view = 9 AND demo = 'Barbell Squat'"
  capture "the coach's picks" 9 "09-lifts-suggested.png"
  # taken while its clip opens, so it closes applied_partial; the focus row
  # says when the mistake shows
  q "INSERT INTO viz_directives (exercise, mistake) VALUES ('dumbbell-goblet-squat', 'knees');"
  await "the goblet squat's mistake to show" "SELECT 1 FROM viz_focus WHERE view = 9 AND demo_mistake = 'Knees cave in'"
  capture "a logged pick with a mistake" 9 "09-lifts-suggested-mistake.png"
  q "BEGIN; DELETE FROM viz_picks; INSERT OR REPLACE INTO viz_ask (id, asked, asked_on, left_out) VALUES (1, 'something for my legs', date('now'), 'everything for your legs, until you tell the coach what makes your knee hurt'); COMMIT;"
  await "an ask with no pick to show" "SELECT 1 FROM viz_focus WHERE view = 9 AND COALESCE(demo, '') = ''"
  capture "an ask with no pick" 9 "09-lifts-suggested-nothing.png"
  q "BEGIN; DELETE FROM viz_picks; DELETE FROM viz_ask; COMMIT;"
  sleep 3
  capture "the coach's picks before any ask" 9 "09-lifts-suggested-empty.png"
}

# whether a session of the home holds a route the map draws (DbMap's
# route_page_sql reads the same rows)
has_routes() {
  [ "$(q "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'routes'")" != 0 ] &&
    [ "$(q "SELECT COUNT(*) FROM routes WHERE raw_json IS NOT NULL AND raw_json <> '{}'")" != 0 ]
}

for shape in $shapes; do
  home="$homes/$shape"
  db="$home/.stride/db.sqlite"
  [ -f "$db" ] || { echo "viz-shapes: no database at $db" >&2; exit 2; }
  mkdir -p "$out/$shape"
  log="$out/$shape/window.log"
  # the window recreates its bus tables on its first poll
  q "DROP TABLE IF EXISTS viz_focus; DROP TABLE IF EXISTS viz_directives;"
  rm -rf "$home/captures"
  HOME="$home" STRIDE_VIZ_STILL=1 "$launcher" > "$log" 2>&1 &
  pid=$!
  await "the window's first bus poll" "SELECT 1 FROM sqlite_master WHERE name = 'viz_directives'"
  await "its boot load to land" "SELECT 1 FROM viz_focus WHERE COALESCE(curve_family, '') <> ''"
  # the window reads the pointer as resting on its centre until a motion
  # event says otherwise, which opens the form board's day card and the
  # weeks tab's week line in every capture: under X the pointer moves onto
  # the window's top left corner, above every plot, where it opens nothing;
  # on macOS the captures keep the card
  if [ "$(uname)" != Darwin ]; then
    w="$(xdotool search --onlyvisible --name '^Stride$' 2>/dev/null | head -n 1 || true)"
    [ -n "$w" ] || fail "no window named Stride to move the pointer onto"
    xdotool mousemove --window "$w" 200 200
    xdotool mousemove --window "$w" 4 4
  fi
  IFS=',' read -r -a want <<<"$views"
  for v in "${want[@]}"; do
    if [ "$v" = 8 ]; then
      # land on the view first, so F reaches the career view
      direct "a move to the career view" "view" "8"
      i=0
      while IFS='|' read -r fam kind; do
        [ -n "$fam" ] || continue
        if [ "$i" -gt 0 ]; then
          press_f
          # two pages can share a family, so the focus row alone cannot
          # tell a press that has not landed from one that has
          sleep 1
        fi
        await "the career view's page $i to name $fam" "SELECT 1 FROM viz_focus WHERE view = 8 AND family = '$fam'"
        capture "the career view's $fam $kind page" 8 "08-career-$i-$fam-$kind.png"
        i=$((i + 1))
      done <<<"$(career_pages)"
      [ "$i" -gt 0 ] || capture "the career view" 8 ""
    elif [ "$v" = 2 ]; then
      i=0
      while IFS='|' read -r fam aid; do
        [ -n "$fam" ] || continue
        direct "a move to the trace of $fam session $aid" "view, trace_id" "2, $aid"
        await "the trace to show $fam session $aid" "SELECT 1 FROM viz_focus WHERE view = 2 AND trace_id = $aid"
        capture "the trace of $fam session $aid" 2 "02-trace-$fam.png"
        i=$((i + 1))
      done <<<"$(trace_sessions)"
      [ "$i" -gt 0 ] || capture "the trace view" 2 ""
      while IFS='|' read -r fam aid file; do
        [ -n "$fam" ] || continue
        direct "a move to the trace of $fam session $aid" "view, trace_id" "2, $aid"
        await "the trace to show $fam session $aid" "SELECT 1 FROM viz_focus WHERE view = 2 AND trace_id = $aid"
        capture "the trace of $fam session $aid" 2 "$file"
      done <<<"$(work_trace_sessions)"
    elif { [ "$v" = 11 ] || [ "$v" = 12 ]; } && ! has_routes; then
      echo "viz-shapes: $shape: no session holds a route, so the map's mode $v is not captured"
    elif [ "$v" = 9 ]; then
      capture "view 9" 9 ""
      capture_picks
    else
      capture "view $v" "$v" ""
    fi
  done
  # the beginner logs a goblet squat first, which the name table joins: its
  # lifts capture draws that movement from the library the launcher names
  # by its full path, not from a checkout's assets/demo/data
  if [ "$shape" = beginner ] && [[ ",$views," == *",9,"* ]]; then
    opened="$(grep '^lift demo: ' "$log" || true)"
    grep -q '^lift demo: dumbbell-goblet-squat-[a-z]*\.bin opened from /.*/demo/data$' <<<"$opened" ||
      fail "the beginner's lifts capture drew no movement from the launcher's library: ${opened:-the window logged no clip}"
  fi
  stop_window
done
echo "viz-shapes: every view of every shape captured under $out"
