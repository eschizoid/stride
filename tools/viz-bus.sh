#!/usr/bin/env sh
# Drives the window headless (`--host-headless`, which draws nothing and
# needs no display) through its own bus against a fake home holding a short
# series and a written plan, and reads what the window wrote back: each
# directive's status, error and result, and the focus row. It proves the bus
# contract the window enforces, which a seeded e2e row cannot:
#
# - a row written before launch waits for the boot load: the engine's
#   `project` answers two seconds late here, so a poll that ran during the
#   boot would judge the day against the boot skeleton's empty series;
# - the boot load lands while `stride doctor` is still answering: the
#   health tab runs it in a task of its own, so no view waits for it;
# - a cursor_day on a projected day lands on the form board and focus
#   reports it;
# - a capture's result names a file only once one exists: a headless host
#   answers a screenshot without writing, so the PNG closes with its reason
#   and no result;
# - a view that draws no projection holds the latest measured day in place
#   of a projected one, refuses a projected cursor_day by name, and a day
#   past the projection is refused with the projection's last day, which
#   is the plan's last session although the engine walks on to an event;
# - a database a newer window meets before any `stride` command has migrated
#   it is migrated by the boot load itself, which runs `stride`: the
#   activity_hr view the day detail reads is back once the boot has landed.
# - the plan view, over a stored forecast the engine reads as current for
#   the configured place, closes a capture directive and names today's
#   weather in its focus row as it draws it; on a database an older engine
#   left (schema 54) with no `stride` able to migrate it, it still reads the
#   forecast, in the units config names; and with no forecast view to read,
#   it says so in words rather than drawing nothing. The window reads the
#   forecast from the database alone, with no network grant to fetch one.
# - the update: a window on a database never synced runs no sync on its
#   own; one opened more than an hour after the last sync runs exactly one,
#   as `stride sync --json`, reports it running and then synced in its focus
#   row, and a run that brought new activities reloads every view.
# - the health tab: a directive opens it and focus names it, the window
#   reads it from `stride doctor --json`, and `stride viz` lists it.
# - the trace's layers start as the blocks alone, a directive sets them,
#   the focus row names them, config keeps them, and a relaunched window
#   reads them back; a value outside their vocabulary is refused by name.
# - a directive naming RowingOnWater, the rows on the water's power
#   population, switches the power view to their curve, which focus names
#   as the rowing family at its water setting, Rowing@water.
# - a trace_id above 2^53 selects exactly that session over the newer one
#   at 2^53, the id a 64-bit float would round it to, and the focus row
#   names it back unchanged.
# - a focus write the database refuses is recorded in viz_focus_error and
#   served by `stride viz` beside the row it left behind; under a write lock
#   another connection holds past the window's busy wait the window keeps
#   running, and once the lock clears its next write lands and no failure
#   is current.
# - a writer holding the database across the window's boot load and its
#   polls, past its busy wait, delays the window's capabilities and loses
#   nothing: once it commits they are published whole, and a directive
#   written before the launch closes applied.
# - before any of that, the window's source: every transaction it runs
#   reaches SQLite as one script through Db.atomically!.
# - the coach panel: with its flag on and its open state kept in the
#   window's own table, the window opens with the panel beside the views,
#   reports it in its capabilities and through `stride viz`, starts the
#   panel's helper at the size of the panel's grid, captures a view beside
#   it, and applies a directive naming the panel; a directive's pane gives
#   the coach the keyboard, a pane outside its vocabulary or sent while the
#   panel is off is refused by name, the capabilities declare the field,
#   and the window keeps only the open state and the split.
# - the coach steering the views: with the keyboard on the coach, which the
#   focus row and `stride viz` report, each directive the coach writes, at
#   any point of the window's poll, closes applied within three quarters of
#   a second of its write: views switched, the weeks view on a day's week,
#   which the focus row then names by its Monday, a session's trace, which
#   the focus row then names with the keyboard still on the coach, and the
#   health tab, which the focus row names with no week and the keyboard
#   still on the coach.
# - `stride viz show`, the command the coach steers with: the row it writes
#   is applied by the real window, `--wait` returns the window's verdict, a
#   session id at 2^53 reaches the focus row exactly, and a session the
#   picker lacks comes back refused by name.
# - Control+backtick from the keyboard (roc-ray's --host-keys, which feeds
#   the same key record a window system's callbacks do): with Control coming
#   up in the frame the backtick goes down in, as a quick press lands
#   between two idle frames, the panel opens with the keyboard on the coach,
#   which the focus row and `stride viz` report, and stays kept open.
# - the settings view: a directive's setting writes through `stride config
#   set`, the focus row says it was saved and what it was, a value the
#   engine refuses leaves config as it was and the focus row carries the
#   engine's message, a relaunched window reads the setting back, and no
#   stored credential reaches the bus.
#
# usage: sh tools/viz-bus.sh <stride command> <window binary>
set -eu

[ $# -eq 2 ] || { echo "usage: sh tools/viz-bus.sh <stride command> <window binary>" >&2; exit 2; }
command -v sqlite3 >/dev/null 2>&1 || { echo "viz-bus: needs sqlite3" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "viz-bus: needs jq" >&2; exit 2; }
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
cli="$(abs "$1")"
viz="$(abs "$2")"
[ -x "$cli" ] || { echo "viz-bus: $cli is not an executable" >&2; exit 2; }
[ -x "$viz" ] || { echo "viz-bus: $viz is not an executable" >&2; exit 2; }

# Every transaction the window runs reaches SQLite as one script through
# DbBus.atomically!, so it holds the write lock only while SQLite works and
# never across frames, however slowly the frame loop runs. A headless
# window draws its frames too fast for a transaction spread over a
# statement a frame to hold the lock long enough to measure, so this holds
# the source to that shape instead: outside comments, BEGIN is written once
# in the window's source, in atomically!'s script, and the capability
# publish and the panel's save, wherever among the Db modules each lives,
# each call atomically! and send no statement of their own through execute!.
atomic_shape() {
  begins="$(grep -n 'BEGIN' "$1"/*.roc | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' || true)"
  [ "$(printf '%s\n' "$begins" | grep -c .)" = 1 ] && printf '%s\n' "$begins" | grep -q '/DbBus.roc:.*execute_script!' ||
    { echo "BEGIN is written outside DbBus.atomically!'s script: $begins"; return 1; }
  for fn in publish_caps store_pane; do
    body="$(awk -v fn="$fn" '$0 ~ "^[[:space:]]*" fn "! = " { on = 1 } on && /^[[:space:]]*$/ { exit } on { print }' "$1"/Db[A-Z]*.roc)"
    [ -n "$body" ] || { echo "no Db module defines $fn!"; return 1; }
    printf '%s\n' "$body" | grep -q 'atomically!(' || { echo "$fn! does not run through atomically!"; return 1; }
    ! printf '%s\n' "$body" | grep -q 'execute!(' || { echo "$fn! sends a statement of its own through execute!"; return 1; }
  done
}
viz_src="$(cd "$(dirname "$0")/.." && pwd -P)/src/viz"
shape="$(atomic_shape "$(cd "$(dirname "$0")/.." && pwd -P)/src/viz")" || { echo "viz-bus: FAIL $shape" >&2; exit 1; }

# The grid the open panel's terminal holds at the split kept, by the
# window's own rule, from the constants in the window's source: the scale
# DisplayScale.layout fits to the headless window (Theme's default size),
# the coach's panel Pane.layout gives at that scale and split, the
# terminal's area inside it (TermView.area) and the cell, term_line tall
# and the data face's advance at term_size wide. The advance depends on the
# face the window loaded, so the columns are bounded by an advance between
# 0.5 and 0.65 of term_size, which holds the brand face's and the built-in
# face's; the rows are exact.
src_num() { sed -n "s/^[[:space:]]*$2 = \([0-9.]*\)\$/\1/p" "$viz_src/$1.roc" | head -n 1; }
panel_grid() {
  awk -v share="$1" -v w="$(src_num Theme win_w)" -v h="$(src_num Theme win_h)" \
    -v pct="$(src_num DisplayScale default_percent)" -v mw="$(src_num DisplayScale min_width)" -v mh="$(src_num DisplayScale min_height)" \
    -v edge="$(src_num Pane edge)" -v gap="$(src_num Pane gap)" -v vmin="$(src_num Pane views_min)" -v cmin="$(src_num Pane coach_min)" -v pad="$(src_num Pane coach_pad)" \
    -v top="$(src_num TermView top)" -v bottom="$(src_num TermView bottom)" -v line="$(src_num Theme term_line)" -v size="$(src_num Theme term_size)" '
    function min(a, b) { return a < b ? a : b }
    function max(a, b) { return a > b ? a : b }
    BEGIN {
      s = max(1, min(pct / 100, min(w / mw, h / mh)))
      fw = w / s; fh = h / s
      room = max(0, fw - 2 * edge - gap)
      hi = max(0, room - cmin); lo = min(vmin, hi)
      views = max(lo, min(hi, share * room))
      aw = room - views - 2 * pad
      ah = fh - 2 * edge - top - bottom
      printf "%d %d %d\n", int(aw / (0.65 * size)), int(aw / (0.5 * size)), int(ah / line)
    }'
}

work="$(mktemp -d)"
pid=""
cleanup() {
  [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
home="$work/home"; launch="$work/launch"; bin="$work/bin"
mkdir -p "$home" "$launch" "$bin"

# the window runs `stride` from its PATH; this one is the real command, made
# two seconds slow to answer `project`, which the boot load calls, and
# twenty slow to answer `doctor`, which the health tab's own task calls,
# leaving a mark once that wait is over. It logs every call the window
# makes, marks each call in flight with a running.<pid> file it removes as
# the call ends, and refuses `sync`, so no run of this suite can reach
# Strava
cat > "$bin/stride" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$work/stride.log"
[ "\${1:-}" = sync ] && { echo "viz-bus: a sync reached the refusing stride" >&2; exit 3; }
: > "$work/running.\$\$"
[ "\${1:-}" = project ] && sleep 2
[ "\${1:-}" = doctor ] && { sleep 20; : > "$work/doctor.done"; }
"$cli" "\$@"
rc=\$?
rm -f "$work/running.\$\$"
exit \$rc
EOF
chmod +x "$bin/stride"

HOME="$home" PATH="$bin:$PATH" stride init >/dev/null
# the coach panel off until the run that turns it on: unset, the window
# offers it when its PATH holds a coaching agent, which the caller's may
HOME="$home" PATH="$bin:$PATH" stride config set coach_panel off >/dev/null
db="$home/.stride/db.sqlite"
q() { sqlite3 -cmd '.timeout 5000' "$db" "$1"; }

fail() {
  echo "viz-bus: FAIL $1" >&2
  echo "viz-bus: the window's output:" >&2
  tail -n 40 "$work/window.log" >&2 2>/dev/null || true
  exit 1
}

# forty measured days ending today, four planned sessions after it, and an
# event past them that the engine walks to and the board does not draw
q "WITH RECURSIVE d(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM d WHERE n < 39)
   INSERT INTO daily_load (day, tss, ctl, atl, tsb)
   SELECT date('now', 'localtime', '-' || n || ' day'), 50.0, 40.0, 45.0, -5.0 FROM d;"
today="$(q "SELECT today FROM series_clock")"
day() { q "SELECT date('$today', '+$1 day')"; }
for n in 1 2 3 4; do
  HOME="$home" PATH="$bin:$PATH" stride plan add "$(day "$n")" ride "45 minutes easy" "base" 1x45:00@RPE6 >/dev/null
done
proj_day="$(day 3)"
plan_end="$(day 4)"
beyond="$(day 10)"
HOME="$home" PATH="$bin:$PATH" stride event add "$(day 20)" "a race past the plan" >/dev/null

# one ride on record, so the window is past its first run and the plan view
# draws its weather column
q "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9001, 'an easy ride', 'Ride', date('now', 'localtime', '-10 day') || 'T09:00:00Z', 3600, 30000);"

# two older rides with heart-rate streams, so the trace's picker holds them:
# one at 2^53 + 1 and one at 2^53, the pair a 64-bit float cannot tell apart
big=9007199254740993
near=9007199254740992
q "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES
   ($big, 'a ride past 2^53', 'Ride', date('now', 'localtime', '-14 day') || 'T09:00:00Z', 3600, 30000),
   ($near, 'a ride at 2^53', 'Ride', date('now', 'localtime', '-12 day') || 'T09:00:00Z', 3600, 30000);
   INSERT INTO streams (activity_id, raw_json) VALUES
   ($big, '{\"time\":{\"data\":[0,1,2,3]},\"heartrate\":{\"data\":[120,121,122,123]}}'),
   ($near, '{\"time\":{\"data\":[0,1,2,3]},\"heartrate\":{\"data\":[130,131,132,133]}}');"

# a place and a stored forecast for it, as a fetch would leave them: today
# rain, tomorrow a storm, and a day with no values at all. The engine must
# read it as current for the configured place, and so fetch nothing, before
# the window is asked to show it; its base names a loopback port nothing
# listens on, so a fetch it did attempt could reach no network
for kv in "weather_lat 41.88" "weather_lon -87.63" "weather_place Chicago"; do
  # shellcheck disable=SC2086
  HOME="$home" PATH="$bin:$PATH" stride config set $kv >/dev/null
done
q "INSERT INTO weather_fetch (id, fetched_at, req_lat, req_lon, req_timezone, config_tz, timezone, tz_source, utc_offset_seconds, place, attempted_at, last_error, days_fetched)
   VALUES (1, CAST(strftime('%s', 'now') AS INTEGER), '41.88', '-87.63', 'auto', '', 'America/Chicago', 'location', -21600, 'Chicago', CAST(strftime('%s', 'now') AS INTEGER), '', 3);
   INSERT INTO weather_days (date, temp_max_c, temp_min_c, feels_max_c, feels_min_c, precip_mm, rain_chance_pct, wind_max_ms, gust_max_ms, weather_code) VALUES
   (date('now'), 12.0, 4.0, 9.0, 1.0, 6.0, 60.0, 7.0, 14.0, 61),
   (date('now', '+1 day'), -12.4, -20.4, -18.0, -27.0, 0.0, 100.0, 33.4, 40.0, 95),
   (date('now', '+2 day'), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);"
wx="$(HOME="$home" PATH="$bin:$PATH" STRIDE_WEATHER_BASE=http://127.0.0.1:9 stride weather --json | jq -r '[.data.fetched, .data.fetch_reason_code, .data.matches_config, .data.days[0].forecast_known, .data.days[1].weather_code] | @tsv')"
[ "$wx" = "$(printf 'false\tfresh\ttrue\ttrue\t95')" ] || fail "the seeded forecast as the engine reads it: got '$wx'"

# two rows on the water with an oarlock's power: the power view draws their
# curve at the rowing family's water setting, apart from the erg's
q "INSERT INTO activities (id, name, sport_type, start_local, moving_time, trainer) VALUES
   (9201, 'a row on the water', 'Rowing', date('now', 'localtime', '-6 day') || 'T07:00:00Z', 2400, 0),
   (9202, 'a row on the water', 'Rowing', date('now', 'localtime', '-4 day') || 'T07:00:00Z', 2400, 0);
   INSERT INTO activity_metrics (activity_id, tss, metrics_rev, best_300s_w, best_20min_w) VALUES (9201, 40, 1, 200, 180), (9202, 40, 1, 205, 182);"

# the window creates the bus tables on its first poll; a coach writing before
# that creates them the same way
q "CREATE TABLE IF NOT EXISTS viz_directives (
     id INTEGER PRIMARY KEY AUTOINCREMENT,
     created_at TEXT NOT NULL DEFAULT (datetime('now')),
     view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT,
     ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER, capture TEXT,
     consumed INTEGER NOT NULL DEFAULT 0,
     status TEXT NOT NULL DEFAULT 'pending',
     error TEXT, result TEXT, applied_at TEXT);"

# writes a directive and prints its id
direct() { q "INSERT INTO viz_directives ($1) VALUES ($2); SELECT last_insert_rowid();"; }

# waits, while the window runs and at most `limit` seconds, for a query to
# print something, and leaves it in $answer
limit=60
await() {
  waited=0
  while [ "$waited" -lt "$limit" ]; do
    answer="$(q "$2" 2>/dev/null || true)"
    [ -n "$answer" ] && return 0
    kill -0 "$pid" 2>/dev/null || fail "the window ended while waiting for $1"
    sleep 1; waited=$((waited + 1))
  done
  fail "no answer within ${limit}s for $1"
}
closed() { await "directive $1 to close" "SELECT status || '|' || COALESCE(error, '') || '|' || COALESCE(result, '') FROM viz_directives WHERE id = $1 AND status <> 'pending'"; }
expect() { [ "$answer" = "$2" ] || fail "$1: got '$answer', want '$2'"; }

# the database as a release before the activity_hr view left it: the window
# starts on it before any `stride` command has run
q "DROP VIEW IF EXISTS activity_hr; PRAGMA user_version = 52;"
first="$(direct "view, cursor_day, capture" "0, '$proj_day', 'png'")"
cd "$launch"
HOME="$home" PATH="$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!

closed "$first"
[ ! -e "$work/doctor.done" ] || fail "the boot load waited for stride doctor, which the health tab runs in a task of its own"
expect "a capture written at launch, of a projected day on the board" "applied_partial|capture png failed: the host answered but wrote no file|"
await "the boot load to migrate the database it started on" "SELECT name FROM sqlite_master WHERE type = 'view' AND name = 'activity_hr'"
expect "the view the day detail reads, after the boot load" "activity_hr"
await "focus on the projected day" "SELECT view || '|' || cursor_day FROM viz_focus WHERE cursor_day = '$proj_day'"
expect "focus after the launch directive" "0|$proj_day"

id="$(direct "view" "3")"
closed "$id"
expect "the table after the board's projected day" "applied||"
await "focus on the table" "SELECT view || '|' || COALESCE(cursor_day, '') FROM viz_focus WHERE view = 3"
expect "the table holds the latest measured day" "3|$today"

id="$(direct "view, cursor_day" "3, '$proj_day'")"
closed "$id"
expect "a projected day on the table" "applied_partial|cursor_day $proj_day not in the series: a projected day, and this view draws no projection|"

id="$(direct "view, cursor_day" "0, '$beyond'")"
closed "$id"
expect "a day past the projection" "applied_partial|cursor_day $beyond not in the series: past the projection's last day, $plan_end|"

id="$(direct "view, capture" "4, 'png'")"
closed "$id"
expect "a capture of the plan view, its weather column over the stored forecast" "applied_partial|capture png failed: the host answered but wrote no file|"
await "focus on the plan view" "SELECT view FROM viz_focus WHERE view = 4"
expect "focus on the plan view" "4"
await "the plan's weather in focus" "SELECT weather FROM viz_focus WHERE view = 4 AND COALESCE(weather, '') <> ''"
expect "today's weather as the plan view draws it" "rain, 12° / 4° C, 60% rain, 25 km/h"

# the health tab: a directive opens it, focus names it, the window read
# doctor's answer through the engine, and `stride viz` lists the view by
# its id and name
id="$(direct "view" "14")"
closed "$id"
expect "a directive opening the health tab" "applied||"
await "focus on the health tab" "SELECT view FROM viz_focus WHERE view = 14"
expect "focus on the health tab" "14"
calls="$(cat "$work/stride.log")"
case "$calls" in *"doctor --json"*) ;; *) fail "the window never ran stride doctor --json" ;; esac
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.views[] | select(.id == 14) | .name')"
[ "$seen" = health ] || fail "stride viz lists view 14 as '$seen', not health"

# the trace's layers: the blocks alone before the athlete chooses, a
# directive sets them exactly, the focus row names them and config keeps
# them for the next launch, and a value outside the vocabulary is refused
# by name
await "the default layers in focus" "SELECT layers FROM viz_focus WHERE layers = 'blocks'"
expect "the layers before any choice" "blocks"
id="$(direct "view, layers" "2, 'heart_rate'")"
closed "$id"
expect "a directive setting the layers" "applied||"
await "the layers in focus" "SELECT view || '|' || layers FROM viz_focus WHERE layers = 'heart_rate'"
expect "the layers the directive set" "2|heart_rate"
await "the layers kept for the next launch" "SELECT value FROM config WHERE key = 'trace_layers'"
expect "the layers config keeps" "heart_rate"
id="$(direct "layers" "'hr'")"
closed "$id"
expect "layers outside the vocabulary" "applied_partial|layers hr not a comma list of blocks/heart_rate/w_prime_balance with at most one of heart_rate and w_prime_balance, or none|"
id="$(direct "view, layers" "2, 'blocks,w_prime_balance'")"
closed "$id"
expect "a directive turning W' balance on" "applied||"
await "W' balance in focus" "SELECT layers FROM viz_focus WHERE layers = 'blocks,w_prime_balance'"
expect "the layers with W' balance" "blocks,w_prime_balance"
id="$(direct "view, layers" "2, 'heart_rate'")"
closed "$id"
await "the layers back on heart rate" "SELECT layers FROM viz_focus WHERE layers = 'heart_rate'"
id="$(direct "layers" "'heart_rate,w_prime_balance'")"
closed "$id"
expect "heart rate beside W' balance" "applied_partial|layers heart_rate,w_prime_balance not a comma list of blocks/heart_rate/w_prime_balance with at most one of heart_rate and w_prime_balance, or none|"
id="$(direct "pane" "'coach'")"
closed "$id"
expect "a pane while the coach panel is off" "applied_partial|pane coach refused: the coach panel is off|"

# the rows on the water's power curve, named by its population key: the
# window takes it as the rowing family at its water setting, draws it and
# writes that key back in focus
id="$(direct "view, family" "1, 'RowingOnWater'")"
closed "$id"
expect "a directive naming the rows on the water's power curve" "applied||"
await "the water's curve in focus" "SELECT curve_family FROM viz_focus WHERE view = 1 AND curve_family = 'Rowing@water'"
expect "the curve family the window wrote back" "Rowing@water"

# a session named by an id above 2^53
id="$(direct "view, trace_id" "2, $big")"
closed "$id"
expect "a directive naming a session by its 64-bit id" "applied||"
await "the 64-bit id in focus" "SELECT trace_id FROM viz_focus WHERE view = 2 AND trace_id = $big"
expect "the trace_id the window wrote back" "$big"

# the window on a database an older engine left (schema 54: no
# units_evidence view) with a `stride` that cannot run, so nothing migrates
# it: the forecast still reads, in the units config names
stop_window() { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""; }
launch() {
  q "DELETE FROM viz_focus;"
  direct "view" "4" >/dev/null
  HOME="$home" PATH="$stub:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
  pid=$!
}
stop_window
stub="$work/stub"; mkdir -p "$stub"
printf '#!/bin/sh\nexit 1\n' > "$stub/stride"; chmod +x "$stub/stride"
# a call the stopped window started runs on after it, and every engine
# command migrates the database it opens, so the database is set back to
# schema 54 only once each call has ended
waited=0
while ls "$work"/running.* >/dev/null 2>&1; do
  [ "$waited" -lt "$limit" ] || fail "a stride call the window started was still running after ${limit}s: $(ls "$work" | grep running | tr '\n' ' ')"
  sleep 1; waited=$((waited + 1))
done
q "DROP VIEW IF EXISTS units_evidence; INSERT OR REPLACE INTO config (key, value) VALUES ('units', 'imperial'); PRAGMA user_version = 54;"
launch
await "the plan's weather on an unmigrated database" "SELECT weather FROM viz_focus WHERE view = 4 AND COALESCE(weather, '') <> ''"
expect "today's weather on schema 54, in the configured units" "rain, 54° / 39° F, 60% rain, 16 mph"
[ "$(q "PRAGMA user_version")" = 54 ] || fail "the database migrated, so this run proved nothing about an unmigrated one"
await "the layers kept across the launch" "SELECT layers FROM viz_focus WHERE layers IS NOT NULL"
expect "the layers after a relaunch" "heart_rate"

# a database whose forecast view does not answer: the column says so
stop_window
q "DROP VIEW IF EXISTS weather_forecast;"
launch
await "the plan's weather with no forecast view" "SELECT weather FROM viz_focus WHERE view = 4 AND COALESCE(weather, '') <> ''"
expect "today's weather when the forecast cannot be read" "could not read the weather forecast - in a terminal: stride setup, then press U to update"

# the update: a window that opens more than an hour after the last sync on
# record runs one, once, as `stride sync --json`; a run that brought new
# activities reloads every view, which asks the engine for its projection
# again, and the focus row and `stride viz` say what the run did. This
# `stride` answers sync the way the engine answers a clean run with two new
# activities, two seconds late so the run is seen in flight, and records
# the sync's time where the engine does; it reaches no network
stop_window
syncbin="$work/syncbin"; mkdir -p "$syncbin"
cat > "$syncbin/stride" <<EOF
#!/bin/sh
printf '%s\\n' "\$*" >> "$work/stride.log"
if [ "\${1:-}" = sync ]; then
  sleep 2
  sqlite3 -cmd '.timeout 5000' "$db" "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', CAST(strftime('%s', 'now') AS TEXT));"
  echo '{"schema_version":4,"data":{"analyzed":true,"computed":2,"new_activities":2,"notes_fetched":0,"notes_skipped":0,"pending_notes":0,"pending_routes":0,"pending_streams":0,"pruned":0,"resumable":false,"resume_at":"","routes_fetched":0,"routes_skipped":0,"stopped":"complete","streams_fetched":2,"streams_skipped":0,"synced":2,"updated_activities":0,"weather":{"attempted":false,"days":0,"error":"","ok":false,"reason":"fresh"}}}'
  exit 0
fi
exec "$cli" "\$@"
EOF
chmod +x "$syncbin/stride"
[ "$(grep -c '^sync' "$work/stride.log" || true)" = 0 ] || fail "a window on a database that never synced ran a sync on its own"
: > "$work/stride.log"
q "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', CAST(strftime('%s', 'now', '-2 hours') AS TEXT)); DELETE FROM viz_focus;"
HOME="$home" PATH="$syncbin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
await "the update in flight" "SELECT sync_state FROM viz_focus WHERE sync_state = 'running'"
await "the update to land" "SELECT sync_state || '|' || sync_new FROM viz_focus WHERE sync_state = 'synced'"
expect "the update's state in the focus row" "synced|2"
# the reload: a projection asked for after the sync answered
waited=0
until awk '/^sync --json$/ { s = 1; next } s && /^project / { found = 1 } END { exit !found }' "$work/stride.log"; do
  [ "$waited" -lt "$limit" ] || fail "no reload after the update: the calls were $(tr '\n' ';' < "$work/stride.log")"
  sleep 1; waited=$((waited + 1))
done
sleep 3
calls="$(grep -c '^sync' "$work/stride.log" || true)"
[ "$calls" = 1 ] || fail "the window ran $calls syncs, want exactly one: $(grep '^sync' "$work/stride.log" | tr '\n' ';')"
[ "$(grep '^sync' "$work/stride.log")" = "sync --json" ] || fail "the update's command line: $(grep '^sync' "$work/stride.log")"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus.sync | [.state, .new, (.last_sync != "")] | @tsv')"
[ "$seen" = "$(printf 'synced\t2\ttrue')" ] || fail "stride viz's focus.sync: got '$seen'"

# a focus write the database refuses: two triggers fail every write to the
# focus row while every other write lands, so the window records the
# failure in viz_focus_error and `stride viz` serves it beside a row that
# still names the screen before
q "CREATE TRIGGER viz_bus_refuse_insert BEFORE INSERT ON viz_focus BEGIN SELECT RAISE(ABORT, 'focus refused by viz-bus'); END;
   CREATE TRIGGER viz_bus_refuse_update BEFORE UPDATE ON viz_focus BEGIN SELECT RAISE(ABORT, 'focus refused by viz-bus'); END;"
id="$(direct "view" "3")"
closed "$id"
await "the refused focus write's record" "SELECT error FROM viz_focus_error WHERE error = 'focus refused by viz-bus'"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus | [.write_error_known, .write_error, (.write_error_at != ""), (.view != 3)] | @tsv')"
[ "$seen" = "$(printf 'true\tfocus refused by viz-bus\ttrue\ttrue')" ] || fail "stride viz's write error while focus writes are refused: got '$seen'"

# a real lock: another connection holds a write transaction past the
# window's busy wait, twice over, so a focus write and its record both
# meet it; the transaction drops the triggers, so once it commits the
# next write lands. The window keeps running throughout, the row catches
# up to the screen, and no failure is current. The lock's own words
# cannot be read back here: recording them is a write the same lock refuses
{ echo "BEGIN IMMEDIATE;"; echo "DROP TRIGGER viz_bus_refuse_insert;"; echo "DROP TRIGGER viz_bus_refuse_update;"; sleep 12; echo "COMMIT;"; } | sqlite3 -cmd '.timeout 5000' "$db" &
holder=$!
wait "$holder" || fail "the lock holder could not take or release its write transaction"
kill -0 "$pid" 2>/dev/null || fail "the window ended while another connection held the database"
await "the focus row to catch up after the lock" "SELECT view FROM viz_focus WHERE view = 3"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus | [.live, .view, .write_error_known, .write_error] | @tsv')"
[ "$seen" = "$(printf 'true\t3\tfalse\t')" ] || fail "stride viz's focus after the lock: got '$seen'"

# a writer holding the database across the window's boot load and its
# polls, for longer than two of the window's busy waits: the boot load's
# publish of the capabilities meets the lock and fails, and the window
# tries it again each second, so once the writer commits the capabilities
# are published whole, and a directive written before the launch closes
# applied. The capability tables are dropped first, so nothing an earlier
# window published can stand in for this one's.
stop_window
q "DROP TABLE IF EXISTS viz_capabilities; DROP TABLE IF EXISTS viz_views; DROP TABLE IF EXISTS viz_fields; DELETE FROM viz_focus;"
id="$(direct "view" "6")"
{ echo "BEGIN IMMEDIATE;"; echo "DELETE FROM viz_focus;"; sleep 16; echo "COMMIT;"; } | sqlite3 -cmd '.timeout 5000' "$db" &
holder=$!
waited=0
until [ -n "$(sqlite3 "$db" "BEGIN IMMEDIATE; ROLLBACK;" 2>&1)" ]; do
  [ "$waited" -lt 100 ] || fail "the writer did not take the database's write lock"
  sleep 0.1; waited=$((waited + 1))
done
HOME="$home" PATH="$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
wait "$holder" || fail "the writer could not take or release its write transaction"
kill -0 "$pid" 2>/dev/null || fail "the window ended while a writer held the database"
closed "$id"
expect "a directive written before a launch a writer held" "applied||"
await "the capabilities once the writer let go" "SELECT value FROM viz_capabilities WHERE key = 'protocol'"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data | [.protocol, ((.views | length) > 0), ((.fields | length) > 0), .coach_panel] | @tsv')"
[ "$seen" = "$(printf '1\ttrue\ttrue\toff')" ] || fail "stride viz's capabilities after the writer let go: got '$seen'"

# the coach panel: with its flag on and its open state and split in the
# window's own table, the window opens with the panel beside the views. Its
# capabilities report the panel, it starts the panel's helper at the size
# the panel's grid holds (this stride-term only records how it was run and
# fails, so the terminal stops and the window runs on), a capture of a
# view beside the panel closes as a headless capture does, and a directive
# naming the panel's number is applied. The panel stays open: the window
# rewrites none of its state while nothing moves it.
stop_window
termbin="$work/termbin"; mkdir -p "$termbin"
cat > "$termbin/stride-term" <<EOF2
#!/bin/sh
printf '%s\\n' "\$*" >> "$work/term.log"
exit 1
EOF2
chmod +x "$termbin/stride-term"
HOME="$home" PATH="$bin:$PATH" stride config set coach_panel on >/dev/null
q "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '1'), ('coach_split', '0.625'); DELETE FROM viz_focus;"
HOME="$home" PATH="$termbin:$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
await "the capabilities to report the panel" "SELECT value FROM viz_capabilities WHERE key = 'coach_panel' AND value = 'on'"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.coach_panel')"
[ "$seen" = on ] || fail "stride viz's coach_panel with the flag on: got '$seen'"
waited=0
until [ -s "$work/term.log" ]; do
  [ "$waited" -lt "$limit" ] || fail "the open panel started no helper"
  sleep 1; waited=$((waited + 1))
done
set -- $(head -n 1 "$work/term.log")
[ "$#" -ge 7 ] && [ "$6" = sh ] || fail "the panel ran its helper as '$(head -n 1 "$work/term.log")'"
cols="$4"; rows="$5"
set -- $(panel_grid 0.625)
[ "$cols" -ge "$1" ] && [ "$cols" -le "$2" ] && [ "$rows" -eq "$3" ] || fail "the panel's terminal is ${cols}x${rows}, not the grid of a panel beside the views at the split kept ($1 to $2 columns, $3 rows)"
id="$(direct "view, capture" "6, 'png'")"
closed "$id"
expect "a capture of the weeks view beside the coach panel" "applied_partial|capture png failed: the host answered but wrote no file|"
await "focus on the weeks view beside the panel" "SELECT view FROM viz_focus WHERE view = 6"
id="$(direct "view" "13")"
closed "$id"
expect "a directive naming the coach panel with its flag on" "applied||"
id="$(direct "view, pane" "6, 'coach'")"
closed "$id"
expect "a directive giving the coach the keyboard" "applied||"
id="$(direct "pane" "'Coach'")"
closed "$id"
expect "a pane outside the vocabulary" "applied_partial|pane Coach not coach or views|"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.fields[] | select(.name == "pane") | .kind')"
[ "$seen" = text ] || fail "the capabilities do not declare the pane field: got '$seen'"
[ "$(q "SELECT count(*) FROM viz_state WHERE key NOT IN ('coach_open', 'coach_split')")" = 0 ] || fail "the window kept more than the panel's open state and split: $(q "SELECT group_concat(key) FROM viz_state")"
[ "$(q "SELECT value FROM viz_state WHERE key = 'coach_open'")" = 1 ] || fail "the panel's open state did not stay kept"
kill -0 "$pid" 2>/dev/null || fail "the window ended with the panel's helper refused"

# the coach steering the views from the panel: with the keyboard on the
# coach, every directive it writes closes applied within the bound, at
# whatever point of the window's poll it was written, and the keyboard
# stays with the coach. A directive closes just after the poll that read
# it, and each write follows the last one's close by a different fraction
# of a second, from none to half a second, so the writes fall at different
# points of the poll's period. A headless window draws its frames unpaced,
# so what is left of the wait is the poll's period on the wall clock and
# the database's busy waits, which this script's own reads can cause: the
# bound is three quarters of a second, which the open panel's period meets
# at every point with room for those waits, and a once-a-second poll misses
# just after a poll. A window on a display adds its idle frames, which the
# expect under bus_period_ms keeps inside a second. The times are SQLite's
# clock, read to the millisecond
await "the keyboard on the coach in the focus row" "SELECT pane FROM viz_focus WHERE pane = 'coach'"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus.pane')"
[ "$seen" = coach ] || fail "stride viz's focus.pane with the keyboard on the coach: got '$seen'"
bound=750; slowest=0
now_ms() { q "SELECT CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)"; }
steer() {
  sid="$(direct "$1" "$2")"
  sent="$(now_ms)"
  while :; do
    took=$(( $(now_ms) - sent ))
    answer="$(q "SELECT status || '|' || COALESCE(error, '') FROM viz_directives WHERE id = $sid AND status <> 'pending'")"
    [ -n "$answer" ] && break
    [ "$took" -le "$bound" ] || fail "$3: no answer within ${bound} ms of its write"
    sleep 0.02
  done
  [ "$took" -le "$bound" ] || fail "$3: closed after ${took} ms, past the ${bound} ms bound"
  expect "$3" "applied|"
  [ "$took" -le "$slowest" ] || slowest="$took"
}
steer "view" "7" "the weeks view's load mode"
for gap in 0 1 2 3 4 5; do
  sleep "0.$gap"
  v=$((6 + gap % 2))
  steer "view" "$v" "view $v written $((gap * 100)) ms after the last directive closed"
done
steer "view, cursor_day" "6, '$today'" "the weeks view on today's week"
# the day picks the Monday week holding it, which the focus row names
monday="$(q "SELECT date('$today', 'weekday 0', '-6 day')")"
await "the picked week in focus" "SELECT week FROM viz_focus WHERE view = 6 AND week IS NOT NULL"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus | [.view_name, .week] | @tsv')"
[ "$seen" = "$(printf 'zones\t%s' "$monday")" ] || fail "stride viz's focus after a cursor_day on the weeks view: got '$seen', want the week of $monday"
steer "view, trace_id" "2, $big" "a session's trace"
await "the steered session in focus" "SELECT view || '|' || trace_id FROM viz_focus WHERE view = 2 AND trace_id = $big"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus | [.live, .view_name, .pane] | @tsv')"
[ "$seen" = "$(printf 'true\tsession-trace\tcoach')" ] || fail "stride viz's focus after the coach steered the views: got '$seen', want the trace beside the coach's keyboard"
steer "view" "14" "the health tab"
await "the health tab in focus" "SELECT view FROM viz_focus WHERE view = 14 AND week IS NULL"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus | [.view_name, .pane, (if .week == "" then "none" else .week end)] | @tsv')"
[ "$seen" = "$(printf 'health\tcoach\tnone')" ] || fail "stride viz's focus after the coach steered to the health tab: got '$seen', want health beside the coach's keyboard with no week"
# the coach steering through `stride viz show`, the command the panel lets
# it run without a prompt: the row it writes is applied by the window, and
# `--wait` returns the window's verdict; the session id at 2^53 reaches
# the window and the focus row exactly
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz show view=2 trace_id=$near --wait --json | jq -r '.data | [.status, .waited, .window_live] | map(tostring) | join("|")')"
[ "$seen" = "applied|true|true" ] || fail "stride viz show --wait beside the open panel: got '$seen'"
await "the session stride viz show named in focus" "SELECT view || '|' || trace_id FROM viz_focus WHERE view = 2 AND trace_id = $near"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz show view=2 trace_id=1 --wait --json | jq -r '.data | [.status, .error] | join("|")')"
[ "$seen" = "applied_partial|trace_id 1 not in the picker" ] || fail "stride viz show naming a session the picker lacks: got '$seen'"

# Control+backtick from the keyboard, as a window drawing its idle frames
# reads a quick press: Control goes down on one frame and comes up on the
# next, the frame the backtick goes down and up in, so Control is up when
# that frame ends. The window reads the chord from the order of the frame's
# key events, opens the panel with the keyboard on the coach and keeps it
# open. The script's frames fall after the boot load lands and while the
# health tab's slow stride doctor keeps the headless host on paced frames.
stop_window
q "INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_open', '0'); DELETE FROM viz_focus;"
HOME="$home" PATH="$termbin:$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 --host-keys=900:341,901:96~ "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
await "the panel opened by Control+backtick" "SELECT pane FROM viz_focus WHERE pane = 'coach'"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus.pane')"
[ "$seen" = coach ] || fail "stride viz's focus.pane after Control+backtick: got '$seen'"
await "the panel's open state kept" "SELECT value FROM viz_state WHERE key = 'coach_open' AND value = '1'"

# The settings view: a directive's setting writes through the engine's own
# `stride config set`, so the row lands in config as the command line would
# leave it, the focus row says it was saved and what it was, and a
# relaunched window reads it back. A value the engine refuses leaves config
# as it was, and the focus row carries the engine's message. A key the view
# does not show is refused by name. The Strava connection reads connected
# while its credentials are stored, and no credential's value reaches the
# focus row, the window's own table, the directives or `stride viz`.
stop_window
q "DELETE FROM viz_focus; DELETE FROM config WHERE key = 'units'; INSERT OR REPLACE INTO config (key, value) VALUES ('age', '41'), ('strava_access_token', 'tok-s3cr3t-access'), ('strava_refresh_token', 'tok-s3cr3t-refresh'), ('strava_expires_at', '2000000000'), ('strava_client_secret', 'tok-s3cr3t-client');"
id="$(direct "view, setting" "15, 'units=imperial'")"
HOME="$home" PATH="$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
closed "$id"
expect "a setting written from the settings view" "applied||"
await "the engine storing the setting" "SELECT value FROM config WHERE key = 'units' AND value = 'imperial'"
grep -qx -- "--json config set units -- imperial" "$work/stride.log" || fail "the window did not write the setting through stride config set"
await "the write's outcome in focus" "SELECT setting FROM viz_focus WHERE view = 15 AND setting LIKE 'units=imperial saved%'"
expect "the focus row after the write" "units=imperial saved, was not set"
id="$(direct "setting" "'age=210'")"
closed "$id"
expect "an age the engine refuses, as the window takes it" "applied||"
await "the engine's refusal in focus" "SELECT setting FROM viz_focus WHERE view = 15 AND setting LIKE 'age=% refused %'"
expect "the refused age" "age=41 refused 210: age takes whole years from 1 to 120 — got '210'"
[ "$(q "SELECT value FROM config WHERE key = 'age'")" = 41 ] || fail "a refused age changed config"
id="$(direct "setting" "'stravaa=on'")"
closed "$id"
expect "a key the settings view does not show" "applied_partial|setting stravaa is not one the settings view writes|"
id="$(direct "setting" "'strava'")"
closed "$id"
await "the Strava connection in focus" "SELECT setting FROM viz_focus WHERE view = 15 AND setting LIKE 'strava=%'"
expect "the Strava connection" "strava=connected"
stop_window
q "DELETE FROM viz_focus;"
id="$(direct "view, setting" "15, 'units'")"
HOME="$home" PATH="$bin:$PATH" "$viz" --host-headless --host-headless-frames=1000000 "$home/.stride" "$launch" > "$work/window.log" 2>&1 &
pid=$!
closed "$id"
await "the setting read back after a relaunch" "SELECT setting FROM viz_focus WHERE view = 15 AND setting LIKE 'units=%'"
expect "units after a relaunch" "units=imperial"
seen="$(HOME="$home" PATH="$bin:$PATH" stride viz --json | jq -r '.data.focus.setting')"
[ "$seen" = "units=imperial" ] || fail "stride viz's focus.setting after a relaunch: got '$seen'"
leaked="$(q "SELECT (SELECT COUNT(*) FROM viz_focus WHERE COALESCE(setting, '') LIKE '%s3cr3t%' OR COALESCE(weather, '') LIKE '%s3cr3t%') + (SELECT COUNT(*) FROM viz_state WHERE value LIKE '%s3cr3t%') + (SELECT COUNT(*) FROM viz_directives WHERE COALESCE(error, '') LIKE '%s3cr3t%')")"
[ "$leaked" = 0 ] || fail "a stored credential reached the window's tables"
viz_out="$(HOME="$home" PATH="$bin:$PATH" stride viz --json)"
case "$viz_out" in *s3cr3t*) fail "a stored credential reached stride viz" ;; esac

echo "viz-bus: the window waited for its boot load, held the bus contract on the board, the table and the plan, read the forecast on a migrated, an unmigrated and an unreadable database, kept the trace's layers across a launch, selected a session by an id above 2^53, named no file it did not write, ran no sync on a database never synced, and ran one sync on opening an hour past the last, which reloaded the views and reached the bus, named a refused focus write through stride viz, outlasted a held write lock, published its capabilities once a writer holding the database across its boot let go, and opened the coach panel it kept, reported it, sized its terminal to it and captured a view beside it, and answered the coach steering the views within three quarters of a second (the slowest in ${slowest} ms) with the keyboard left on the coach, and opened the panel on a Control+backtick whose Control came up in the frame the backtick went down in, and wrote a setting through stride config set, said what the engine refused, read the setting back after a relaunch and let no stored credential reach the bus"
