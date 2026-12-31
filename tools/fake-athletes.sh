#!/usr/bin/env sh
# Builds one fake athlete per spec, each a sandboxed home filled the way an
# athlete's is (ADR 0028 says why the athletes exist and how they change).
#
# Each athlete is a spec, tests/athletes/<name>.json, checked against
# schemas/athlete.json before anything is built: what it holds and the
# fault it catches, the cells of the sport-by-level grid it fills and the
# edge cases it catches (tools/athlete-grid.sh fails when a cell or an edge
# case has no athlete), its heart-rate zones, the release that builds it
# where that is not this build's, and an ordered list of steps. The e2e
# harness's athlete role (tests/E2eAthlete.roc) turns the steps into the
# SQL program that writes the mock's fixtures into a scratch database; each
# step is a statement of tests/E2eAthleteSql.roc or a recording of
# tests/E2eAthleteRecordings.roc, which says where each of its assumptions
# comes from. The checks below read that database (`sess` and the tables
# the recordings write) beside the athlete's own.
#
# Each is filled through `stride sync` against a Strava that serves the
# athlete, then `stride strength import` for the lifting logs and `stride
# rate` for the ratings, then `stride analyze`, then `stride plan add`,
# `stride complete` and `stride skip` for the planned sessions its spec
# lists (the plan steps, which the program writes to plans.json beside the
# mock's files and the mock never serves). The Strava is the e2e
# mock (tests/E2eMock.roc, E2E_MODE=mock) on a loopback port, answering from
# the files the athlete's program writes (E2E_FIXTURE_DIR): the activity
# list's pages, each activity's streams, a swim's laps, the route of a
# session whose streams hold positions, the detail of each activity the
# spec gave a description or a rating on Strava's save screen, and a 404
# for every other route and every other detail. It reports a read limit as
# high as stride accepts, so an athlete syncs in one quarter-hour. No real
# network, no real data: the token is the mock's, and it and the app's
# credentials are deleted once the athlete is built, leaving a sync
# recorded as of the build, so a window opened on the home right away runs
# none.
#
# An athlete whose spec names a release (nopower, stride 0.29.0) is built
# entirely by that release passed as --old, so its database is on that
# release's schema, and the window opened on it migrates it before it
# reads.
#
# Some sessions of the trained athletes carry the habits real recordings
# have, so a number derived from them meets the habits as it meets a real
# history; each is a step of tests/E2eAthleteSql.roc, which says where it
# comes from, or a part of a recording:
#   two classes   a recording's halves need not hold the same output: every
#                 other indoor ride of rich runs on, after a minute's
#                 pause, into a second class at three quarters of the
#                 first's watts with its heart rate held (two_classes)
#   warm-up laps  a device's interval is every length between two rests:
#                 the swimmer swims the warm-up of her sets and of her
#                 1,500s straight into the hard swimming, and her sets'
#                 last group straight into the cool-down, so one lap holds
#                 easy and hard lengths (the pool_swimmer recording)
#   GPS samples   a watch's GPS samples every 1 to 3 s and steps its
#                 distance: rich's and gaps' outdoor runs are recorded that
#                 way (gps_runs), as phone-runner's runs are (gps_streams)
#   strap gaps    a chest strap starts dry and loses contact: some of
#                 rich's outdoor runs read no heart rate for their first
#                 minutes, others for three stretches of up to 90 s
#                 (hr_gaps)
#   altitude      a watch or a phone without a barometer reads its altitude
#                 from GPS, which wanders by metres within a minute: a hard
#                 road run of phone-runner's every twelve days holds such an
#                 altitude over a flat course (streams' `alt`), so a grade
#                 read from it meets the noise (pace_check)
#
# Every activity is listed with Strava's indoor flag and workout type, and
# a session with watts with its power-meter flag; each stream body holds the
# moving flag, and the grade and cadence where its sport records them
# (E2eAthleteSql's export_strava and streams). The mock answers a streams
# read with only the types it names, so the nopower athlete, synced by a
# release that asked for fewer, stores no indoor flag, workout type or added
# type, reading them unknown, while every other athlete's build fails unless
# its database holds them (fields_check).
#
# The athletes who never train hard (beginner, indoor-runner, easy-swimmer,
# walker, easy-hr) are each a recording of their own. The beginner's build
# fails unless her heart rate stays at or under her zone 3 ceiling, no
# stored session holds a second in zone 4 or 5, and her stored runs keep
# Smart recording's spacing and hold pace bests read between their samples
# (beginner_check), unless `stride summary` gives her riding a fitness of
# its own under her larger running one, the families adding up to her
# overall fitness, unless `stride doctor` says her running has no threshold
# pace because none of her judged bests was hard, with the span of those
# bests carried to its row and to her pace curve, and unless her runs,
# their heart rate taken away, still take no threshold pace, her run/walks
# left out beside her jogs. Each of the other three fails unless no stored
# heart-rate sample passes the zone 3 ceiling, no session holds a second in
# zone 4 or 5 or the hard minutes of ADR 0024 in its best 20, and no
# session is scored against a threshold a test or a derivation heart rate
# judged set (easy_check), and unless it holds the sessions its recording
# names.
#
# An athlete whose runs are recorded by a phone's GPS (a gps_streams step)
# is held to what `stride analyze` detects and stores for them: its build
# fails unless each threshold block and each repeat is found where it is,
# and nothing in a steady run (detect_check), and unless no pace best is
# faster than the session was run and every derived threshold pace is the
# one the athlete was built with (pace_check).
#
# The swimmer shape is held to what the engine reads from its laps: each
# pool swim's laps as its segments, its stretches ending at every rest, its
# split over swimming time alone and the pool it was built in (lap_check),
# and every swim scored against the critical swim speed its sets and tests
# hold (css_check). The rich shape's swims are steady and continuous, their
# pace drifting, half with heart rate in easy zones and half with none: no
# swim shows a hard effort, so none stores an effort and no threshold pace
# derives; its build fails unless those with heart rate score on it and
# `doctor` and `activity` say the rest are unscored and name what sets one.
#
# Every shape prints how its sessions were read as working and resting
# (WorkRest), by sport and signal, as soon as `stride analyze` has run. The
# sessions the reader reads by a GPS distance alone are held to it: the
# swimmer's open-water swims to swimming throughout, no lost fix a rest
# (open_water_work_check), and the walker's walks and hikes to moving
# against stopped, her stops at lights the rests (walk_work_check), each
# with the `activity` line that shows it, and the walker's `doctor` to
# reading her walks as trained without rests; the easy swimmer's lake
# swims to being too sparse to read, `activity` saying so. The beginner's
# rows, which her watch records with heart rate alone, store no signal as
# the reason they are unread, and `activity` says so (beginner_check).
#
# Every shape is held to scoring every session but its runs, rows and
# swims on power, heart rate, a rating or relative effort and never on
# speed (speed_check), to filling each session with none of them from the
# athlete's own median for its sport exactly when at least five measured
# sessions of that sport fall in the 90 days before it (fill_check), to
# scaling an unrated strength session's heart-rate load by the athlete's
# own ratings on the 20 rated sessions with heart rate of its family
# nearest to it exactly when at least five exist (calibration_check), and
# to scoring an erg row's pace as the Concept2 watts it restates, a row
# recorded with its distance alone within a few percent of the same row
# recorded with power (erg_check), after `stride analyze` from this build;
# the nopower shape, analyzed by the older release, is checked on a copy
# this build rescores, and must hold rides that a speed rung would have
# scored, the phone-runner shape must hold walks, hikes and ski days with a
# distance stream and no heart rate, and filled ones of each, the
# strength-only shape must hold rated lifts, calibrated unrated lifts and
# lifts with neither, and the rower shape must hold erg rows scored from
# their distance alone.
#
# Rich's rides and the rower's rows are held to a fit that stands on their
# hard blocks, with a W' within half of the one they were built with
# (E2eAthleteSql's wprime_s, in seconds of their 20-minute best, read
# from the fixture's wprime_fx), and the beginner and gaps, whose rides
# are easy or carry no heart rate, to no ride fit for want of a hard
# effort (curve_check).
#
# The rich shape, stored twice over to the size of a real athlete's years
# of history, is held to `stride doctor` answering it within
# doctor_bound_s seconds (doubled_sql).
#
# The load model's histories are held to what stride reports of them, so a
# change to the load model meets a check that names the history it moves:
# two-signal to scoring each session on its power or pace with its heart
# rate, relative effort and rating stored beside it, to a block's zone 5
# seconds showing the heart rate's lag, and to each of those signals' load
# against power or pace as `doctor` reports it; ramp-low and ramp-high to which
# weeks read as a fast build; odd-sports to the rung each sport
# scores on, the unscored ones included, and to the 28 days' load coverage
# reading whole beside its unscored sessions; and the lifter to her lifts'
# rungs and a lifting fitness above her running one.
#
# Dates are counted back from the day the build runs, read from SQLite's
# clock in UTC, and the months a shape needs whole (the one power month,
# the break) are anchored to calendar months, so a shape is the same story
# on any day it is built. Neither binary takes a fixed today, so the
# calendar under a shape moves with the build day and nothing else does.
#
# usage: sh tools/fake-athletes.sh <stride command> <e2e binary> <out dir> [--old <stride 0.29.0>] [athlete ...]
#   With no athlete, builds every one tests/athletes holds. Each lands in
#   <out dir>/<athlete>, a home whose .stride/db.sqlite the window opens; an
#   existing one is replaced. The mock listens on a free port the system
#   picks, or on FAKE_MOCK_PORT when it is set.
#        sh tools/fake-athletes.sh --list
#   Prints every athlete's name, one per line, in the order a build with no
#   athlete builds them; CI's matrix of fake athletes is read from it.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd -P)"
# the specs a build reads: tests/athletes, or FAKE_SPECS, the folder
# tools/random-athletes.sh writes the athletes it draws into
specs="$(cd "${FAKE_SPECS:-$root/tests/athletes}" && pwd -P)"
# the release a spec's `release` names, the one --old must be
old_release=0.29.0
all_shapes="$(for f in "$specs"/*.json; do basename "$f" .json; done)"
usage="usage: sh tools/fake-athletes.sh <stride command> <e2e binary> <out dir> [--old <stride $old_release>] [shape ...]
       sh tools/fake-athletes.sh --list"

if [ "$#" -eq 1 ] && [ "$1" = --list ]; then
  printf '%s\n' $all_shapes
  exit 0
fi

[ $# -ge 3 ] || { echo "$usage" >&2; exit 2; }
for t in sqlite3 curl jq; do
  command -v "$t" >/dev/null 2>&1 || { echo "fake-athletes: needs $t" >&2; exit 2; }
done
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
cli="$(abs "$1")"
mock="$(abs "$2")"
[ -x "$cli" ] || { echo "fake-athletes: $cli is not an executable" >&2; exit 2; }
[ -x "$mock" ] || { echo "fake-athletes: $mock is not an executable (build tests/e2e.roc)" >&2; exit 2; }
mkdir -p "$3"
out="$(cd "$3" && pwd -P)"
shift 3
old=""
if [ "${1:-}" = --old ]; then
  [ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
  old="$(abs "$2")"
  [ -x "$old" ] || { echo "fake-athletes: $old is not an executable" >&2; exit 2; }
  shift 2
fi
shapes="${*:-$all_shapes}"
for s in $shapes; do
  [ -f "$specs/$s.json" ] || { echo "fake-athletes: no shape '$s' (have: $(printf '%s ' $all_shapes))" >&2; exit 2; }
  # a spec the schema refuses is named before anything is built
  bad="$(jq -n -r --slurpfile schema "$root/schemas/athlete.json" -f "$root/tools/validate.jq" "$specs/$s.json" 2>&1)" || bad="${bad:-jq could not read it}"
  [ -z "$bad" ] || { echo "fake-athletes: tests/athletes/$s.json does not conform to schemas/athlete.json:
$bad" >&2; exit 2; }
  [ "$(jq -r '.name' "$specs/$s.json")" = "$s" ] || { echo "fake-athletes: tests/athletes/$s.json names another athlete" >&2; exit 2; }
  rel="$(jq -r '.release // ""' "$specs/$s.json")"
  case "$rel" in
    "") ;;
    "$old_release") [ -n "$old" ] || { echo "fake-athletes: $s is built by the stride $old_release release; pass it as --old" >&2; exit 2; } ;;
    *) echo "fake-athletes: $s names release $rel, and only $old_release can be passed as --old" >&2; exit 2 ;;
  esac
done
# 0 asks the system for a free port; each shape's mock reads back the one
# it was given
port="${FAKE_MOCK_PORT:-0}"

# What the beginner's Strava and database must hold, as SQL over the
# fixture with her database attached as `h`: no heart-rate sample above
# the zone 3 ceiling her zones set, no session stored with a second in
# zone 4 or 5, and every stored run stream spaced as Smart recording
# spaces it (1 to 20 s between samples, half or more of them 8 s or
# more). Every run is read as working and resting by its cadence, its
# running seconds within two seconds a repeat of those it was built with
# (n x r), its longest continuous run within two of one repeat (r), and
# the working stretches at the running speed within 0.05 m/s. Every run
# stores 5-, 10- and 20-minute pace bests read between its samples, each
# over its window or less than one 20 s interval more, beside a spacing of
# 6 to 20 s, its 20 minutes judged by the heart rate held across its
# samples, and a run without walks holds its 20 minutes within 0.05 m/s of
# its running speed. Such a run also holds one work segment, at that speed
# within 0.05 m/s, starting and lasting within 40 s, two of its longest
# steps, of the running it was built with, five minutes in. And the runs
# of her last four weeks ran a larger share of their time than those of
# her first four by more than 30 points, the progress Couch to 5K builds.
# Her rows, which her watch records with heart rate alone, are read by
# nothing and store the reason, no signal. Prints one line per difference,
# nothing when all agree.
beginner_check() {
  cat <<'EOF6'
WITH z3 AS (SELECT CAST(value AS INTEGER) AS v FROM h.config WHERE key = 'hr_z3_max'),
st AS (SELECT s.activity_id - (SELECT v FROM id_base) AS id, CAST(e.key AS INTEGER) AS k, e.value AS t
       FROM h.streams s JOIN h.activities a ON a.id = s.activity_id, json_each(CAST(s.raw_json AS TEXT), '$.time.data') e WHERE a.sport_type = 'Run'),
gap AS (SELECT id, t - LAG(t) OVER (PARTITION BY id ORDER BY k) AS g FROM st)
SELECT 'heart rate reaches ' || MAX(hr) || ' bpm, above the zone 3 ceiling of ' || COALESCE((SELECT v FROM z3), 'none')
FROM bhr HAVING MAX(hr) > COALESCE((SELECT v FROM z3), 0)
UNION ALL
SELECT 'session ' || (activity_id - (SELECT v FROM id_base)) || ': ' || (COALESCE(z4_s, 0) + COALESCE(z5_s, 0)) || ' s in zone 4 or 5'
FROM h.activity_metrics WHERE COALESCE(z4_s, 0) + COALESCE(z5_s, 0) > 0
UNION ALL
SELECT 'run ' || id || ': samples ' || MIN(g) || ' to ' || MAX(g) || ' s apart, ' || SUM(g >= 8) || ' of ' || COUNT(*) || ' gaps 8 s or more'
FROM gap WHERE g IS NOT NULL GROUP BY id HAVING MIN(g) < 1 OR MAX(g) > 20 OR SUM(g >= 8) * 2 < COUNT(*)
UNION ALL
SELECT 'no run stream stored' WHERE NOT EXISTS (SELECT 1 FROM st)
UNION ALL
SELECT 'run ' || b.id || ': read by ' || COALESCE(m.work_basis, 'nothing (' || COALESCE(m.work_reason, '') || ')') || ', ' || COALESCE(m.work_s, 0) || ' s working of the ' || (b.n * b.r) || ' it ran, longest ' || COALESCE(m.work_longest_s, 0) || ' s of ' || b.r || ', at ' || printf('%.2f', COALESCE(m.work_speed, 0)) || ' m/s of ' || printf('%.2f', b.rv)
FROM brun b LEFT JOIN h.activity_metrics m ON m.activity_id = b.id + (SELECT v FROM id_base)
WHERE m.work_basis IS NOT 'cadence' OR ABS(m.work_s - b.n * b.r) > 2 * b.n OR ABS(m.work_longest_s - b.r) > 2 OR ABS(m.work_speed - b.rv) > 0.05
UNION ALL
SELECT 'run ' || b.id || ': pace bests ' || CASE WHEN m.best_300s_speed IS NULL THEN 'none' ELSE printf('%.2f', m.best_300s_speed) END || ', ' || CASE WHEN m.best_600s_speed IS NULL THEN 'none' ELSE printf('%.2f', m.best_600s_speed) END || ', ' || CASE WHEN m.best_20min_speed IS NULL THEN 'none' ELSE printf('%.2f', m.best_20min_speed) END || ' m/s over ' || COALESCE(m.best_300s_span_s, 0) || ', ' || COALESCE(m.best_600s_span_s, 0) || ', ' || COALESCE(m.best_20min_span_s, 0) || ' s, samples ' || COALESCE(m.best_spacing_s, 0) || ' s apart, ' || COALESCE(m.best_20min_z4_s || ' s above zone 3', 'unjudged') || ', running at ' || printf('%.2f', b.rv)
FROM brun b LEFT JOIN h.activity_metrics m ON m.activity_id = b.id + (SELECT v FROM id_base)
WHERE m.best_300s_speed IS NULL OR m.best_600s_speed IS NULL OR m.best_20min_speed IS NULL
   OR COALESCE(m.best_300s_span_s, 0) NOT BETWEEN 300 AND 319 OR COALESCE(m.best_600s_span_s, 0) NOT BETWEEN 600 AND 619 OR COALESCE(m.best_20min_span_s, 0) NOT BETWEEN 1200 AND 1219
   OR COALESCE(m.best_spacing_s, 0) NOT BETWEEN 6 AND 20 OR m.best_20min_z4_s IS NULL
   OR (b.wk = 0 AND ABS(m.best_20min_speed - b.rv) > 0.05)
UNION ALL
SELECT 'run ' || b.id || ': work ' || COALESCE((SELECT group_concat(g.start_s || ' s for ' || g.dur_s || ' s at ' || printf('%.2f', g.avg_signal), ', ') FROM h.activity_segments g WHERE g.activity_id = b.id + (SELECT v FROM id_base) AND g.kind = 'work'), 'in no segment') || ', not 300 s for ' || (b.n * b.r) || ' s at ' || printf('%.2f', b.rv)
FROM brun b
WHERE b.wk = 0 AND (SELECT COUNT(*) = 1 AND MAX(ABS(g.start_s - 300)) <= 40 AND MAX(ABS(g.dur_s - b.n * b.r)) <= 40 AND MAX(ABS(g.avg_signal - b.rv)) <= 0.05 FROM h.activity_segments g WHERE g.activity_id = b.id + (SELECT v FROM id_base) AND g.kind = 'work') IS NOT 1
UNION ALL
SELECT 'runs of her last four weeks ran ' || printf('%.0f', late) || '% of their time, her first four ' || printf('%.0f', early) || '%'
FROM (SELECT AVG(CASE WHEN b.w >= 17 THEN 100.0 * m.work_s / (m.work_s + m.rest_s) END) AS late, AVG(CASE WHEN b.w <= 3 THEN 100.0 * m.work_s / (m.work_s + m.rest_s) END) AS early
      FROM brun b JOIN h.activity_metrics m ON m.activity_id = b.id + (SELECT v FROM id_base))
WHERE late IS NULL OR early IS NULL OR late - early <= 30
UNION ALL
SELECT 'row ' || (m.activity_id - (SELECT v FROM id_base)) || ': read by ' || COALESCE(m.work_basis, 'nothing') || ', reason ' || COALESCE(m.work_reason, 'none') || ', where a row with heart rate alone has no signal to read'
FROM h.activity_metrics m JOIN h.activities a ON a.id = m.activity_id
WHERE a.sport_type = 'Rowing' AND (m.work_basis IS NOT NULL OR m.work_reason IS NOT 'no_signal')
UNION ALL
SELECT 'no row stored' WHERE NOT EXISTS (SELECT 1 FROM h.activities WHERE sport_type = 'Rowing');
EOF6
}

# How the walker's walks and hikes are read as working and resting
# (WorkRest), as SQL over the fixture with her database attached as `h`:
# each by its speed, moving against stopped (`moving`), its seconds moving
# within a minute under and 45 s over the seconds it was walked (a pause of
# a few seconds the recording bridges reads as either), its seconds
# stopped no more than its stops' seconds and 10 s a stop for the step
# each holds up, and no fewer than its recorded stops of 25 s or more less
# 10 s: the rule a stretch without distance gained is read by reads a stop
# that long as a stop, whichever GPS step it falls in. Prints one line per
# difference, nothing when all agree.
walk_work_check() {
  cat <<'EOF9'
SELECT 'session ' || x.id || ' (' || x.sport || '): read by ' || COALESCE(m.work_basis, 'nothing (' || COALESCE(m.work_reason, '') || ')') || ', ' || COALESCE(m.work_s, 0) || ' s moving and ' || COALESCE(m.rest_s, 0) || ' s stopped, for ' || x.secs || ' s walked and ' || COALESCE(x.stopped, 0) || ' s of stops'
FROM sess x LEFT JOIN h.activity_metrics m ON m.activity_id = x.id + (SELECT v FROM id_base)
WHERE x.sport IN ('Walk', 'Hike')
  AND (m.work_basis IS NOT 'moving' OR m.work_s IS NULL OR m.work_s < x.secs - 60 OR m.work_s > x.secs + 45
       OR m.rest_s > COALESCE(x.stopped, 0) + 40
       OR m.rest_s < (SELECT COALESCE(SUM(f.dur), 0) FROM stops_fx f WHERE f.id = x.id AND f.j % 2 = 0 AND f.dur >= 25) - 10)
UNION ALL
SELECT 'no walk or hike built' WHERE NOT EXISTS (SELECT 1 FROM sess WHERE sport IN ('Walk', 'Hike'));
EOF9
}

# What a shape of an athlete who never trains hard must hold, as SQL over
# the fixture with the athlete's database attached as `h`: no stored
# heart-rate sample above the zone 3 ceiling her zones set, no session with
# a second in zone 4 or 5, and no best 20 minutes holding the five minutes
# above zone 3 that make a session hard (ADR 0024). So no session is scored
# against a threshold a marked test or a judged derivation set. One may be
# scored against an unjudged derivation (the source `unjudged`, a window of
# bests heart rate judged none of, ADR 0032's update of 2026-12-24), which
# stands on her easy sessions and is labelled so, but only when the session
# carries no judged best on that signal, since a judged best in the window
# would make heart rate its judge. An erg row's threshold speed is its FTP's
# and follows its FTP's source. With the argument `strapped` the shape must
# also hold at least one heart-rate stream, the strap that judges her bests.
# Prints one line per difference, nothing when all agree.
easy_check() {
  cat <<'EOF7'
WITH z3 AS (SELECT CAST(value AS INTEGER) AS v FROM h.config WHERE key = 'hr_z3_max')
SELECT 'session ' || (s.activity_id - (SELECT v FROM id_base)) || ': heart rate reaches ' || MAX(e.value) || ' bpm, above the zone 3 ceiling of ' || COALESCE((SELECT v FROM z3), 'none')
FROM h.streams s, json_each(CAST(s.raw_json AS TEXT), '$.heartrate.data') e
GROUP BY s.activity_id HAVING MAX(e.value) > COALESCE((SELECT v FROM z3), 0)
UNION ALL
SELECT 'session ' || (activity_id - (SELECT v FROM id_base)) || ': ' || (COALESCE(z4_s, 0) + COALESCE(z5_s, 0)) || ' s in zone 4 or 5'
FROM h.activity_metrics WHERE COALESCE(z4_s, 0) + COALESCE(z5_s, 0) > 0
UNION ALL
SELECT 'session ' || (activity_id - (SELECT v FROM id_base)) || ': its best 20 minutes hold ' || best_20min_z4_s || ' s above zone 3'
FROM h.activity_metrics WHERE COALESCE(best_20min_z4_s, 0) >= 300
UNION ALL
SELECT 'session ' || (activity_id - (SELECT v FROM id_base)) || ': scored against an FTP of ' || COALESCE(ftp_used, 0) || ' W (' || COALESCE(ftp_source_used, '') || ') and a threshold pace of ' || COALESCE(threshold_pace_used, 0) || ' m/s (' || COALESCE(pace_source_used, '') || ')'
FROM h.activity_metrics
WHERE (COALESCE(ftp_used, 0) > 0 AND (COALESCE(ftp_source_used, '') <> 'unjudged' OR (COALESCE(best_20min_w, 0) > 0 AND best_20min_z4_s IS NOT NULL)))
   OR (COALESCE(threshold_pace_used, 0) > 0 AND NOT (COALESCE(pace_source_used, '') = '' AND COALESCE(ftp_source_used, '') = 'unjudged') AND (COALESCE(pace_source_used, '') <> 'unjudged' OR (COALESCE(best_20min_speed, 0) > 0 AND best_20min_z4_s IS NOT NULL)))
EOF7
  if [ "${1:-}" = strapped ]; then
    cat <<'EOF7'
UNION ALL
SELECT 'no heart-rate stream stored' WHERE NOT EXISTS (SELECT 1 FROM h.streams WHERE json_type(CAST(raw_json AS TEXT), '$.heartrate') IS NOT NULL);
EOF7
  else
    echo ";"
  fi
}

# What the engine must detect in a GPS-recorded session (gps_streams), as
# SQL over the fixture with the athlete's database attached as `h`: a hard
# session's block or each of its repeats as one work segment, starting
# within half a minute of where its moving seconds put it on the clock and
# lasting within a minute and a half of its seconds (each stop inside it is
# credited at most 30 s), and an easy or moderate session none. Prints one
# line per session that differs, nothing when all agree.
detect_check() {
  cat <<'EOF'
WITH RECURSIVE k(k) AS (SELECT 0 UNION ALL SELECT k + 1 FROM k WHERE k < 4),
want AS (SELECT x.id, k.k, 600 + k.k * (x.l + x.rec) AS m, x.l FROM sess_x x, k WHERE x.kind = 'hard' AND k.k < x.reps AND x.id IN (SELECT id FROM stops_fx)),
want_e AS (SELECT id, k, m + (SELECT COALESCE(SUM(dur), 0) FROM stops_fx f WHERE f.id = want.id AND f.at_m <= want.m) AS e, l FROM want),
got AS (SELECT activity_id - (SELECT v FROM id_base) AS id, row_number() OVER (PARTITION BY activity_id ORDER BY start_s) - 1 AS k, start_s, dur_s FROM h.activity_segments WHERE kind = 'work' AND activity_id - (SELECT v FROM id_base) IN (SELECT id FROM stops_fx)),
n AS (SELECT x.id, x.kind, CASE WHEN x.kind = 'hard' THEN x.reps ELSE 0 END AS want_n, (SELECT COUNT(*) FROM got WHERE got.id = x.id) AS got_n FROM sess_x x WHERE x.id IN (SELECT id FROM stops_fx))
SELECT 'session ' || id || ' (' || kind || '): ' || got_n || ' work segments, not ' || want_n FROM n WHERE got_n <> want_n
UNION ALL
SELECT 'session ' || w.id || ' work ' || (w.k + 1) || ': at ' || g.start_s || ' s for ' || g.dur_s || ' s, not ' || w.e || ' s for ' || w.l || ' s'
FROM want_e w JOIN got g ON g.id = w.id AND g.k = w.k
WHERE ABS(g.start_s - w.e) > 30 OR g.dur_s < w.l - 30 OR g.dur_s > w.l + 90;
EOF
}

# What the engine must store as the pace of a run recorded by GPS
# (gps_streams), as SQL over the fixture with the athlete's database
# attached as `h`: no 5- or 20-minute best faster than the fastest that many
# seconds the run was run at by more than 3% (its block, or as many repeat
# seconds as the window holds, and easy for the rest), and a derived
# threshold pace on every run whose 60 days up to it hold a hard road run,
# none faster than 0.95 of the threshold speed it was built with by more
# than 3%, and all of them within 5% of it on average. A road run whose
# stream holds an altitude (a watch without a barometer on a flat course,
# streams' `alt`) is a hard road run among them, and its own 20-minute best
# is held to its block's speed within 3% too: read between neighbouring
# samples, that altitude raises the best and every threshold derived from
# it by more. With no heart rate to judge them, a run whose 60 days hold
# easy runs alone has no threshold pace (Thresholds.pace_contrast), past
# the shape's first 60 days, where the cold-start arm carries the first
# window's threshold back. A run whose 60 days hold a moderate run and no
# hard one may derive from the moderate run's pace, below the built
# threshold, and is held only to not being faster than it. A walk or a hike
# scores on no pace, so it holds none of this. Prints one line per
# difference, nothing when all agree.
pace_check() {
  cat <<'EOF2'
WITH w(w) AS (SELECT 300 UNION ALL SELECT 1200),
x AS (SELECT * FROM sess_x WHERE id IN (SELECT id FROM stops_fx) AND sport = 'Run'),
xa AS (SELECT * FROM sess_x WHERE sport = 'Run' AND id IN (SELECT id FROM streams_fx WHERE json_type(body, '$.altitude') IS NOT NULL)),
road AS (SELECT * FROM x UNION ALL SELECT * FROM xa),
f AS (SELECT x.id, w.w, x.v, x.fv, x.fe,
             CASE WHEN x.l = 0 THEN 0 ELSE MIN(x.reps * x.l, (w.w / (x.l + x.rec)) * x.l + MIN(w.w % (x.l + x.rec), x.l)) END AS hs
      FROM x, w
      UNION ALL
      SELECT xa.id, 1200, xa.v, xa.fv, xa.fe,
             CASE WHEN xa.l = 0 THEN 0 ELSE MIN(xa.reps * xa.l, (1200 / (xa.l + xa.rec)) * xa.l + MIN(1200 % (xa.l + xa.rec), xa.l)) END
      FROM xa),
best AS (SELECT f.id, f.w, (f.hs * f.fv * f.v + (f.w - f.hs) * f.fe * f.v) / f.w AS want,
                CASE f.w WHEN 300 THEN m.best_300s_speed ELSE m.best_20min_speed END AS got
         FROM f JOIN h.activity_metrics m ON m.activity_id = f.id + (SELECT v FROM id_base)),
thr AS (SELECT x.id, m.threshold_pace_used / (0.95 * x.v) AS r,
               EXISTS (SELECT 1 FROM road x2 WHERE x2.kind = 'hard' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days')) AS hard,
               NOT EXISTS (SELECT 1 FROM road x2 WHERE x2.kind <> 'easy' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days'))
                 AND x.day > date((SELECT MIN(day) FROM x), '+60 days') AS easy_only
        FROM road x JOIN h.activity_metrics m ON m.activity_id = x.id + (SELECT v FROM id_base))
SELECT 'session ' || id || ': best ' || (w / 60) || '-minute speed ' || printf('%.3f', got) || ' m/s, run at most ' || printf('%.3f', want) FROM best WHERE got > want * 1.03
UNION ALL
SELECT 'session ' || id || ': threshold pace ' || printf('%.3f', r) || ' of 0.95 x its threshold speed' FROM thr WHERE hard AND (COALESCE(r, 0) = 0 OR r > 1.03)
UNION ALL
SELECT 'session ' || id || ': threshold pace ' || printf('%.3f', r) || ' of 0.95 x its threshold speed, from 60 days of easy runs' FROM thr WHERE easy_only AND COALESCE(r, 0) <> 0
UNION ALL
SELECT 'session ' || id || ': threshold pace ' || printf('%.3f', r) || ' of 0.95 x its threshold speed' FROM thr WHERE NOT hard AND r > 1.03
UNION ALL
SELECT 'threshold pace averages ' || printf('%.3f', AVG(r)) || ' of 0.95 x the threshold speed' FROM thr WHERE hard HAVING ABS(AVG(r) - 1) > 0.05;
EOF2
}

# What the athlete's database (attached as `h`) must hold of the Strava
# fields the list and the streams carried, as SQL over the fixture: each
# activity's indoor flag, power-meter flag and workout type as its listing
# sent them (unknown where the listing sent null or nothing), its
# distance, every stream type its served body held but positions, which
# are read as the route, and a route with positions wherever the body held
# them. Prints one line per difference, nothing when all agree.
fields_check() {
  cat <<'EOF3'
SELECT 'session ' || l.id || ': stored trainer, device_watts, workout_type ' || COALESCE(a.trainer, 'unknown') || ', ' || COALESCE(a.device_watts, 'unknown') || ', ' || COALESCE(a.workout_type, 'unknown')
FROM list_fx l JOIN h.activities a ON a.id = l.id + (SELECT v FROM id_base)
WHERE a.trainer IS NOT json_extract(l.j, '$.trainer')
   OR a.device_watts IS NOT json_extract(l.j, '$.device_watts')
   OR a.workout_type IS NOT json_extract(l.j, '$.workout_type')
UNION ALL
SELECT 'session ' || l.id || ': stored distance ' || a.distance || ', listed ' || json_extract(l.j, '$.distance')
FROM list_fx l JOIN h.activities a ON a.id = l.id + (SELECT v FROM id_base)
WHERE ABS(a.distance - json_extract(l.j, '$.distance')) > 0.05
UNION ALL
SELECT 'session ' || f.id || ': the stored stream has no ' || k.key
FROM streams_fx f JOIN json_each(f.body) k JOIN h.streams st ON st.activity_id = f.id + (SELECT v FROM id_base)
WHERE k.key <> 'latlng' AND json_type(CAST(st.raw_json AS TEXT), '$.' || k.key) IS NULL
UNION ALL
SELECT 'session ' || f.id || ': no route stored with its positions'
FROM streams_fx f WHERE json_type(f.body, '$.latlng') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM h.routes r WHERE r.activity_id = f.id + (SELECT v FROM id_base) AND json_type(CAST(r.raw_json AS TEXT), '$.latlng') IS NOT NULL)
UNION ALL
SELECT 'session ' || f.id || ': no stream stored' FROM streams_fx f WHERE f.id + (SELECT v FROM id_base) NOT IN (SELECT activity_id FROM h.streams);
EOF3
}

# What the athlete's database (attached as `h`) must hold of the ids the
# list served, as SQL over the fixture: every activity under the id its
# `id_str` named, no activity under any other, and every rating and lifting
# log under the id of the session it was written for. Prints one line per
# difference, nothing when all agree.
ids_check() {
  cat <<'EOF4'
SELECT 'session ' || l.id || ': listed as ' || json_extract(l.j, '$.id_str') || ', not stored under that id'
FROM list_fx l WHERE CAST(json_extract(l.j, '$.id_str') AS INTEGER) NOT IN (SELECT id FROM h.activities)
UNION ALL
SELECT 'activity ' || a.id || ': stored under an id the list never served'
FROM h.activities a WHERE a.id NOT IN (SELECT CAST(json_extract(l.j, '$.id_str') AS INTEGER) FROM list_fx l)
UNION ALL
SELECT 'session ' || r.id || ': its rating is not stored under ' || (r.id + (SELECT v FROM id_base))
FROM rates_fx r WHERE r.id + (SELECT v FROM id_base) NOT IN (SELECT activity_id FROM h.ratings)
UNION ALL
SELECT 'session ' || g.id || ': its lifting log is not stored under ' || (g.id + (SELECT v FROM id_base))
FROM logs_fx g WHERE g.id + (SELECT v FROM id_base) NOT IN (SELECT activity_id FROM h.strength_logs);
EOF4
}

# What the swimmer's Strava and database must hold, as SQL over the
# fixture with the athlete's database attached as `h`: every swim's laps
# summing to its listing (the distance, the elapsed time, and the moving
# time as the laps with distance), a rest lap on every pool swim, the
# listing's moving time stored; every step of a pool stream one length,
# half a length (into and out of a rest) or none (the last sample), with
# two half steps for each rest lap; no stored route with positions for a
# pool swim; and every open-water stream sampled 1 to 3 s apart, with its
# distance held across at least one lost fix. Prints one line per
# difference, nothing when all agree.
swim_check() {
  cat <<'EOF4'
WITH lap AS (SELECT f.id, json_extract(v.value, '$.distance') AS d, json_extract(v.value, '$.elapsed_time') AS el FROM laps_fx f, json_each(f.body) v),
tot AS (SELECT id, SUM(d) AS d, SUM(el) AS el, SUM(CASE WHEN d > 0 THEN el ELSE 0 END) AS mv, SUM(d = 0) AS rests FROM lap GROUP BY id),
step AS (SELECT s.id, s.d - LAG(s.d) OVER (PARTITION BY s.id ORDER BY s.i) AS st, p.pool_m FROM pool_smp s JOIN pool_fx p ON p.id = s.id),
gap AS (SELECT id, e - LAG(e) OVER (PARTITION BY id ORDER BY i) AS g, d = LAG(d) OVER (PARTITION BY id ORDER BY i) AS held FROM ow_smp)
SELECT 'session ' || t.id || ': laps sum to ' || ROUND(t.d, 1) || ' m, ' || t.el || ' s, ' || t.mv || ' s moving; listed ' || json_extract(l.j, '$.distance') || ' m, ' || json_extract(l.j, '$.elapsed_time') || ' s, ' || json_extract(l.j, '$.moving_time') || ' s'
FROM tot t JOIN list_fx l ON l.id = t.id
WHERE ABS(t.d - json_extract(l.j, '$.distance')) > 0.1 OR t.el <> json_extract(l.j, '$.elapsed_time') OR t.mv <> json_extract(l.j, '$.moving_time')
UNION ALL
SELECT 'session ' || id || ': no lap served' FROM list_fx WHERE id NOT IN (SELECT id FROM laps_fx)
UNION ALL
SELECT 'session ' || id || ': a pool swim with no rest lap' FROM tot WHERE id IN (SELECT id FROM pool_fx) AND rests = 0
UNION ALL
SELECT 'session ' || l.id || ': stored moving time ' || a.moving_time || ', listed ' || json_extract(l.j, '$.moving_time')
FROM list_fx l JOIN h.activities a ON a.id = l.id + (SELECT v FROM id_base) WHERE a.moving_time IS NOT json_extract(l.j, '$.moving_time')
UNION ALL
SELECT 'session ' || id || ': a pool sample steps ' || st || ' m' FROM step WHERE st IS NOT NULL AND ABS(st - pool_m) > 0.001 AND ABS(st - pool_m / 2) > 0.001 AND st <> 0
UNION ALL
SELECT 'session ' || t.id || ': ' || COUNT(*) || ' half-length steps for ' || t.rests || ' rest laps' FROM tot t JOIN step s ON s.id = t.id
WHERE ABS(s.st - s.pool_m / 2) < 0.001 GROUP BY t.id, t.rests HAVING COUNT(*) <> 2 * t.rests
UNION ALL
SELECT 'session ' || (r.activity_id - (SELECT v FROM id_base)) || ': a pool swim with a stored route' FROM h.routes r
WHERE r.activity_id - (SELECT v FROM id_base) IN (SELECT id FROM pool_fx) AND json_type(CAST(r.raw_json AS TEXT), '$.latlng') IS NOT NULL
UNION ALL
SELECT 'session ' || id || ': open-water samples ' || MIN(g) || ' to ' || MAX(g) || ' s apart, ' || SUM(held) || ' held'
FROM gap WHERE g IS NOT NULL GROUP BY id HAVING MIN(g) < 1 OR MAX(g) > 3 OR SUM(held) = 0;
EOF4
}

# How the swimmer's open-water swims are read as working and resting
# (WorkRest), as SQL over the fixture with her database attached as `h`:
# each by its GPS distance (`gps`), and, swum without a stop, swimming
# throughout, its fixes lost under water no rest: its working seconds the
# seconds it lasted within 3, no resting second, and its longest
# continuous swim the whole of it. Prints one line per difference,
# nothing when all agree.
open_water_work_check() {
  cat <<'EOF8'
SELECT 'open-water swim ' || o.id || ': read by ' || COALESCE(m.work_basis, 'nothing (' || COALESCE(m.work_reason, '') || ')') || ', ' || COALESCE(m.work_s, 0) || ' s swimming and ' || COALESCE(m.rest_s, 0) || ' s resting of the ' || o.secs || ' s it swam without a stop, longest ' || COALESCE(m.work_longest_s, 0) || ' s'
FROM ow_fx o LEFT JOIN h.activity_metrics m ON m.activity_id = o.id + (SELECT v FROM id_base)
WHERE m.work_basis IS NOT 'gps' OR m.rest_s IS NOT 0 OR m.work_s IS NULL OR ABS(m.work_s - o.secs) > 3 OR m.work_longest_s IS NOT m.work_s
UNION ALL
SELECT 'no open-water swim built' WHERE NOT EXISTS (SELECT 1 FROM ow_fx);
EOF8
}

# What the engine must store for the swimmer's swims once sync has read
# their laps, as SQL over the fixture with the athlete's database attached
# as `h`: every swim's laps stored, one per lap served; each pool swim's segments
# its laps, one per lap in order, an interval as work and a rest as a
# recovery, each starting and lasting as its lap does; a 20-minute best on
# a pool swim exactly when one of its intervals lasts 20 minutes, since a
# rest lap ends a stretch; a pool swim scored against a threshold speed
# split over its intervals' seconds and none of its rests; the pool
# length the swim was built in; and no pool length on an open-water
# swim. Prints one line per difference, nothing when all agree.
lap_check() {
  cat <<'EOF5'
WITH seg AS (SELECT activity_id - (SELECT v FROM id_base) AS id, ordinal + 1 AS n, kind, start_s, dur_s FROM h.activity_segments),
want AS (SELECT l.id, l.n, CASE WHEN l.dist > 0 THEN 'work' ELSE 'recovery' END AS kind, l.ts, l.te - l.ts AS dur FROM pool_lap l),
m AS (SELECT activity_id - (SELECT v FROM id_base) AS id, best_20min_speed AS b20, pool_length_m AS pool, threshold_pace_used AS thr, pi_easy_s + pi_moderate_s + pi_hard_s AS split FROM h.activity_metrics)
SELECT 'session ' || id || ': laps not stored as served' FROM laps_fx f
WHERE NOT EXISTS (SELECT 1 FROM h.laps g WHERE g.activity_id = f.id + (SELECT v FROM id_base) AND json_array_length(CAST(g.raw_json AS TEXT)) = json_array_length(f.body))
UNION ALL
SELECT 'session ' || w.id || ': lap ' || w.n || ' is ' || w.kind || ' at ' || w.ts || ' s for ' || w.dur || ' s, segment ' || COALESCE(s.kind || ' at ' || s.start_s || ' s for ' || s.dur_s || ' s', 'none')
FROM want w LEFT JOIN seg s ON s.id = w.id AND s.n = w.n
WHERE s.kind IS NOT w.kind OR s.start_s IS NOT w.ts OR s.dur_s IS NOT w.dur
UNION ALL
SELECT 'session ' || s.id || ': ' || COUNT(*) || ' segments past its laps' FROM seg s
WHERE s.id IN (SELECT id FROM pool_fx) AND s.n > (SELECT COUNT(*) FROM pool_lap l WHERE l.id = s.id) GROUP BY s.id
UNION ALL
SELECT 'session ' || p.id || ': a 20-minute best of ' || COALESCE(m.b20, 'none') || ' where its longest interval lasts ' || (SELECT MAX(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0) || ' s'
FROM pool_fx p JOIN m ON m.id = p.id
WHERE (m.b20 IS NOT NULL) <> ((SELECT MAX(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0) >= 1200)
UNION ALL
SELECT 'session ' || p.id || ': split over ' || m.split || ' s, its intervals last ' || (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0) || ' s'
FROM pool_fx p JOIN m ON m.id = p.id WHERE m.thr > 0 AND m.split <> (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0)
UNION ALL
SELECT 'session ' || p.id || ': pool length ' || COALESCE(m.pool, 'none') || ', built in ' || p.pool_m
FROM pool_fx p JOIN m ON m.id = p.id WHERE m.pool IS NULL OR ABS(m.pool - p.pool_m) > 0.005
UNION ALL
SELECT 'session ' || o.id || ': an open-water swim with pool length ' || m.pool FROM ow_fx o JOIN m ON m.id = o.id WHERE m.pool IS NOT NULL;
EOF5
}

# The swimmer's threshold, as SQL over the fixture with the athlete's
# database attached as `h`: every swim scored against a critical swim speed
# no more than 3% below the 1.10 m/s the shape is built at and no more than
# 1% above it, which a set's fastest 400 and 200 read (1.087 m/s) and a
# test's two all-out swims read to the second's rounding, where 0.95 of a
# 20-minute best, the derivation of every other sport, reads 1.045 m/s
# from the monthly 1,500 at CSS. A pool swim is scored against the pool's
# own, and an open-water swim, whose swims hold no pair of hard efforts
# between rests to set open water's own, against the pool's, read from
# the other setting (pace_cross_used). Only a swim whose heart rate shows
# a hard effort stores its efforts: a 200 m effort on every set in a
# metres pool with heart rate, none on a steady swim, whose heart rate
# stays under the Z3 ceiling, and none on any swim without heart rate.
# Prints one line per difference, nothing when all agree.
css_check() {
  cat <<'EOF6'
WITH m AS (SELECT activity_id - (SELECT v FROM id_base) AS id, CASE WHEN COALESCE(threshold_pace_used, 0) > 0 THEN threshold_pace_used ELSE pace_cross_used END AS thr, best_400m_s AS c400, best_200m_s AS c200 FROM h.activity_metrics)
SELECT 'session ' || m.id || ': threshold ' || COALESCE(m.thr, 'none') || ' m/s against a CSS of 1.10'
FROM m WHERE m.id IN (SELECT id FROM pool_fx UNION ALL SELECT id FROM ow_fx) AND NOT (COALESCE(m.thr, 0) BETWEEN 1.10 * 0.97 AND 1.10 * 1.01)
UNION ALL
SELECT 'session ' || m.id || ': a set in a metres pool with heart rate and no 200 m effort stored' FROM m JOIN pool_fx p ON p.id = m.id WHERE p.pool_m = 25.0 AND p.plan = 'sets' AND p.hr = 1 AND m.c200 IS NULL
UNION ALL
SELECT 'session ' || m.id || ': a steady swim storing an effort' FROM m JOIN pool_fx p ON p.id = m.id WHERE p.plan = 'steady' AND (m.c400 IS NOT NULL OR m.c200 IS NOT NULL)
UNION ALL
SELECT 'session ' || m.id || ': a swim without heart rate storing an effort' FROM m WHERE m.id IN (SELECT id FROM pool_fx WHERE hr = 0 UNION ALL SELECT id FROM ow_fx WHERE hr = 0) AND (m.c400 IS NOT NULL OR m.c200 IS NOT NULL);
EOF6
}

# What the engine must store for every session of a sport that is not a
# run, a row or a swim, as SQL over the athlete's database attached as
# `h`: none scored on pace, none carrying a threshold speed, none without
# power split by its speed, every endurance session without power that has
# a heart rate scored from it unless the athlete asked Strava to score it
# from their rating (strava_rating_check holds those), and every session
# with no power, heart rate, rating of either source or relative effort
# unscored or filled from the median (fill_check holds which). Prints one
# line per session that differs, nothing when all agree.
speed_check() {
  cat <<'EOF3'
WITH r AS (
  SELECT a.id, a.sport_type AS sport, m.load_model AS model, COALESCE(m.threshold_pace_used, 0) AS thr,
         COALESCE(m.pi_easy_s, 0) + COALESCE(m.pi_moderate_s, 0) + COALESCE(m.pi_hard_s, 0) AS split,
         m.load_model IN ('power_stream', 'weighted_watts', 'avg_watts') AS powered, a.avg_hr IS NOT NULL AS has_hr,
         a.sport_type IN ('WeightTraining', 'Workout', 'Crossfit', 'HighIntensityIntervalTraining', 'Yoga', 'Pilates') AS strength,
         EXISTS (SELECT 1 FROM h.session_ratings t WHERE t.activity_id = a.id) OR a.relative_effort IS NOT NULL AS judged,
         EXISTS (SELECT 1 FROM h.activity_details d WHERE d.activity_id = a.id AND d.perceived_exertion IS NOT NULL AND d.prefer_perceived_exertion = 1) AS preferred
  FROM h.activities a JOIN h.activity_metrics m ON m.activity_id = a.id
  WHERE a.sport_type NOT IN ('Run', 'VirtualRun', 'TrailRun', 'Rowing', 'VirtualRow', 'Swim', 'OpenWaterSwim'))
SELECT 'session ' || id || ' (' || sport || '): scored ' || model || ', threshold speed ' || printf('%.3f', thr) || ', speed split ' || split || ' s'
FROM r WHERE model = 'rtss' OR thr <> 0 OR (NOT powered AND split > 0)
   OR (NOT powered AND NOT strength AND has_hr AND NOT preferred AND model NOT IN ('hr_zones', 'hr_avg'))
   OR (NOT powered AND NOT has_hr AND NOT judged AND model NOT IN ('none', 'imputed'));
EOF3
}

# What the engine must store for a session by where it was recorded, as SQL
# over the athlete's database attached as `h`, where a session is indoors
# when its type is virtual or its trainer flag is true, outdoors when the
# flag is false, and unknown when it has none, and its speed population is
# its type, or the treadmill runs' for a Run or a VirtualRun indoors: no
# speed best of any length for a session that stores none (a row on the
# water, and any other indoor session of a type that is not Run, VirtualRun
# or VirtualRow); a 5-minute speed best for every unknown session of a type
# that scores on speed whose stored stream holds distance over five minutes
# or more, so an unknown flag counts, and for every treadmill run's stream
# that does too; no run scored against a threshold speed above 0.95 of the
# best 20 minutes a run of its own population ever stored, so a treadmill
# never raises the road's threshold nor the road a treadmill's; every
# treadmill run without power that has a threshold of its own in force
# scored on pace against it, and every one with only the road's in force
# scored on its heart rate when it has heart rate and on its pace against
# the road's, labelled, when it has none; no row on the water carrying a
# threshold speed or a pace score; and every row scored against an FTP no
# higher than 0.95 of the best 20-minute power its own population ever
# stored (rows on the water, or every other row), so oarlock watts and erg
# watts never share a MAX. Prints one line per session that differs,
# nothing when all agree.
indoor_check() {
  cat <<'EOF5'
WITH r AS (
  SELECT a.id, a.sport_type AS sport,
         CASE WHEN a.sport_type IN ('VirtualRide', 'VirtualRun', 'VirtualRow') OR a.trainer IS 1 THEN 'indoor' WHEN a.trainer IS 0 THEN 'outdoor' ELSE 'unknown' END AS place,
         a.moving_time AS mt, m.load_model AS model, COALESCE(m.threshold_pace_used, 0) AS thr, COALESCE(m.pace_cross_used, 0) AS xthr, COALESCE(m.ftp_used, 0) AS ftp,
         a.avg_hr IS NOT NULL AS hr,
         COALESCE(m.best_20min_w, 0) AS b20w, COALESCE(m.best_20min_speed, 0) AS b20s, COALESCE(m.best_300s_speed, 0) AS b5s,
         MAX(COALESCE(m.best_300s_speed, 0), COALESCE(m.best_600s_speed, 0), COALESCE(m.best_20min_speed, 0),
             COALESCE(m.after_30min_300s_speed, 0), COALESCE(m.after_30min_1200s_speed, 0), COALESCE(m.after_60min_300s_speed, 0),
             COALESCE(m.after_60min_1200s_speed, 0), COALESCE(m.after_90min_300s_speed, 0), COALESCE(m.after_90min_1200s_speed, 0)) AS any_speed,
         EXISTS (SELECT 1 FROM h.streams st WHERE st.activity_id = a.id AND json_type(CAST(st.raw_json AS TEXT), '$.distance') IS NOT NULL) AS dist
  FROM h.activities a JOIN h.activity_metrics m ON m.activity_id = a.id),
c AS (SELECT *, CASE WHEN sport = 'Rowing' THEN place <> 'outdoor' WHEN sport IN ('VirtualRun', 'VirtualRow', 'Run') THEN 1 ELSE place <> 'indoor' END AS stores,
             sport = 'Rowing' AND place = 'outdoor' AS water,
             sport IN ('Run', 'VirtualRun') AND place = 'indoor' AS treadmill,
             CASE WHEN sport IN ('Run', 'VirtualRun') AND place = 'indoor' THEN 'Run treadmill' ELSE sport END AS pop FROM r)
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (' || sport || ', ' || place || '): a speed best of ' || printf('%.3f', any_speed) || ' m/s stored, though it stores none'
FROM c WHERE NOT stores AND any_speed > 0
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (' || sport || ', ' || place || '): no 5-minute speed best from its distance stream'
FROM c WHERE (place = 'unknown' OR treadmill) AND dist AND mt >= 300 AND b5s = 0 AND sport IN ('Run', 'VirtualRun', 'TrailRun', 'Rowing', 'VirtualRow', 'Swim', 'OpenWaterSwim')
UNION ALL
SELECT 'session ' || (c.id - (SELECT v FROM id_base)) || ' (' || c.sport || ', ' || c.place || '): threshold speed ' || printf('%.3f', c.thr) || ' m/s, above 0.95 of its population''s best 20 minutes'
FROM c WHERE c.sport IN ('Run', 'VirtualRun', 'TrailRun') AND c.thr > 0.95 * COALESCE((SELECT MAX(c2.b20s) FROM c c2 WHERE c2.pop = c.pop AND c2.stores), 0) * 1.001
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (treadmill): scored ' || model || ' with a threshold speed of ' || printf('%.3f', thr) || ' m/s in force'
FROM c WHERE treadmill AND thr > 0 AND model NOT IN ('power_stream', 'weighted_watts', 'avg_watts', 'rtss')
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (treadmill, ' || CASE WHEN hr THEN 'heart rate' ELSE 'no heart rate' END || '): scored ' || model || ' with only the road''s threshold speed of ' || printf('%.3f', xthr) || ' m/s in force'
FROM c WHERE treadmill AND thr = 0 AND xthr > 0 AND model NOT IN ('power_stream', 'weighted_watts', 'avg_watts') AND NOT ((hr AND model IN ('hr_zones', 'hr_avg')) OR (NOT hr AND model = 'rtss_cross_setting'))
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (on the water): scored ' || model || ' with a threshold speed of ' || printf('%.3f', thr) || ' m/s'
FROM c WHERE water AND (thr <> 0 OR model = 'rtss')
UNION ALL
SELECT 'session ' || (c.id - (SELECT v FROM id_base)) || ' (' || c.sport || ', ' || c.place || '): FTP ' || printf('%.0f', c.ftp) || ' W, above 0.95 of its population''s best 20 minutes'
FROM c WHERE c.sport IN ('Rowing', 'VirtualRow') AND c.ftp > 0.95 * COALESCE((SELECT MAX(c2.b20w) FROM c c2 WHERE c2.sport IN ('Rowing', 'VirtualRow') AND c2.water = c.water), 0) + 1;
EOF5
}

# What the engine must store for every session the ladder leaves with
# nothing to read (no power number, and unscored or filled), a run, a row
# or a swim with no threshold pace included, as SQL over the athlete's
# database attached as `h`: the median load per hour of the sessions of
# its sport type scored by anything else that started in the 90 days
# before it, times its moving time, under `imputed`, when there are five
# or more of them, and an unscored 0 under `none` when there are fewer.
# The median is computed here in SQL, apart from the engine's. Prints one
# line per session that differs, nothing when all agree.
fill_check() {
  cat <<'EOF4'
WITH s AS (
  SELECT a.id, a.sport_type AS sport, CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) AS at, COALESCE(a.moving_time, 0) AS mt,
         COALESCE(m.tss, 0) AS tss, m.load_model AS model, m.np_source
  FROM h.activities a JOIN h.activity_metrics m ON m.activity_id = a.id),
o AS (SELECT * FROM s WHERE model IN ('none', 'imputed') AND np_source IS NULL),
r AS (SELECT o.id, x.tss * 3600.0 / x.mt AS rate FROM o JOIN s x
      ON x.sport = o.sport AND x.at < o.at AND x.at >= o.at - 90 * 86400 AND x.mt > 0 AND x.model NOT IN ('none', 'imputed')),
k AS (SELECT id, rate, row_number() OVER (PARTITION BY id ORDER BY rate) AS rn, COUNT(*) OVER (PARTITION BY id) AS n FROM r),
med AS (SELECT id, n, AVG(rate) AS med FROM k WHERE rn IN ((n + 1) / 2, (n + 2) / 2) GROUP BY id, n),
want AS (SELECT o.id, o.sport, o.model, o.tss, CASE WHEN COALESCE(med.n, 0) >= 5 AND o.mt > 0 THEN med.med * o.mt / 3600.0 END AS fill
         FROM o LEFT JOIN med ON med.id = o.id)
SELECT 'session ' || id || ' (' || sport || '): ' || model || ' ' || printf('%.2f', tss) || ', the median fills ' || COALESCE(printf('%.2f', fill), 'nothing')
FROM want
WHERE (fill IS NULL AND (model <> 'none' OR tss <> 0)) OR (fill IS NOT NULL AND (model <> 'imputed' OR ABS(tss - fill) > 0.01));
EOF4
}


# What the engine must store for every strength-class session, as SQL over
# the athlete's database attached as `h`. A session with zone seconds
# carries the heart-rate load the zones score (30, 55, 70, 80 and 100 an
# hour in Z1 to Z5). A rated one scores its rating times its hours times
# 10. One with heart rate and no rating that power did not score, a power
# number with no FTP to score it included, scores its heart-rate load
# times the median of (rating load / heart-rate load) over the 20 rated
# sessions of its family with heart rate and a moving time that power did
# not score, nearest to it in start time, earlier or later, the earlier
# and then the lower id first at an equal distance, under `calibrated_hr`,
# when there are five or more of them, and its heart-rate load under
# `hr_strength`, heart rate alone on a strength session, when there are
# fewer, whichever heart-rate rung read it.
# The median is computed here in SQL, apart from the engine's. Prints one
# line per session that differs, nothing when all agree.
calibration_check() {
  cat <<'EOF5'
WITH s AS (
  SELECT a.id, a.sport_type AS sport, a.sport_family AS fam, CAST(strftime('%s', substr(a.start_local, 1, 19)) AS INTEGER) AS at, COALESCE(a.moving_time, 0) AS mt,
         COALESCE(m.tss, 0) AS tss, m.load_model AS model, m.load_model IN ('power_stream', 'weighted_watts', 'avg_watts') AS powered, COALESCE(m.hr_load, 0) AS hrl,
         COALESCE(m.z1_s, 0) + COALESCE(m.z2_s, 0) + COALESCE(m.z3_s, 0) + COALESCE(m.z4_s, 0) + COALESCE(m.z5_s, 0) AS zs,
         (COALESCE(m.z1_s, 0) * 30.0 + COALESCE(m.z2_s, 0) * 55.0 + COALESCE(m.z3_s, 0) * 70.0 + COALESCE(m.z4_s, 0) * 80.0 + COALESCE(m.z5_s, 0) * 100.0) / 3600.0 AS zload,
         (SELECT t.rpe FROM h.ratings t WHERE t.activity_id = a.id) AS rpe, a.avg_hr IS NOT NULL AS has_hr
  FROM h.activities a JOIN h.activity_metrics m ON m.activity_id = a.id
  WHERE a.sport_type IN ('WeightTraining', 'Workout', 'Crossfit', 'HighIntensityIntervalTraining', 'Yoga', 'Pilates')),
o AS (SELECT * FROM s WHERE rpe IS NULL AND NOT powered AND hrl > 0),
r AS (SELECT o.id, x.tss / x.hrl AS k, row_number() OVER (PARTITION BY o.id ORDER BY ABS(x.at - o.at), x.at, x.id) AS near FROM o JOIN s x
      ON x.fam = o.fam AND x.rpe IS NOT NULL AND NOT x.powered AND x.hrl > 0 AND x.mt > 0),
q AS (SELECT id, k, row_number() OVER (PARTITION BY id ORDER BY k) AS rn, COUNT(*) OVER (PARTITION BY id) AS n FROM r WHERE near <= 20),
med AS (SELECT id, n, AVG(k) AS med FROM q WHERE rn IN ((n + 1) / 2, (n + 2) / 2) GROUP BY id, n),
want AS (SELECT o.*, CASE WHEN COALESCE(med.n, 0) >= 5 THEN o.hrl * med.med END AS cal FROM o LEFT JOIN med ON med.id = o.id)
SELECT 'session ' || id || ' (' || sport || '): ' || model || ' ' || printf('%.2f', tss) || ', calibrated ' || COALESCE(printf('%.2f', cal), 'not at all') || ' from heart-rate load ' || printf('%.2f', hrl)
FROM want
WHERE (cal IS NULL AND (model <> 'hr_strength' OR ABS(tss - hrl) > 0.01))
   OR (cal IS NOT NULL AND (model <> 'calibrated_hr' OR ABS(tss - cal) > 0.01))
UNION ALL
SELECT 'session ' || id || ' (' || sport || '): heart-rate load ' || printf('%.2f', hrl) || ', its zones score ' || printf('%.2f', zload) FROM s WHERE zs > 0 AND ABS(hrl - zload) > 0.01
UNION ALL
SELECT 'session ' || id || ' (' || sport || '): rated ' || rpe || ', scored ' || model || ' ' || printf('%.2f', tss) FROM s
WHERE rpe IS NOT NULL AND NOT powered AND (model <> 'session_rpe' OR ABS(tss - rpe * mt / 3600.0 * 10.0) > 0.01)
UNION ALL
SELECT 'session ' || id || ' (' || sport || '): heart rate, no rating, scored ' || model FROM s
WHERE has_hr AND rpe IS NULL AND NOT powered AND hrl = 0;
EOF5
}

# A session the athlete rated on Strava's save screen, as stride reads it
# from the activity's detail. Sync reads the detail of a session of the last
# 31 days, and of a strength-class session of any date with its description;
# an older session's rating is not read, so it scores as if unrated. Of a
# read session, the rating in force is the one given with `stride rate` when
# there is one, scored as `session_rpe`, and otherwise the Strava rating,
# scored as `strava_rpe`, either at hours × rating × 10. It scores a
# strength-class session, a session without heart rate, and a session whose
# Strava rating asks Strava to score from it; any other keeps a heart-rate
# rung. The stored detail holds the rating and the ask as served. The window
# is read from the build's sync start, and a session within an hour of its
# edge is left out, since the sync read the window a moment later. The
# shapes rate on Strava only sessions without power or pace. Prints one line
# per session that differs, nothing when all agree.
strava_rating_check() {
  cat <<'EOF5'
WITH b AS (SELECT CAST((SELECT value FROM h.config WHERE key = 'last_sync_epoch') AS INTEGER) AS t),
x AS (
  SELECT r.id, r.pe, r.prefer, a.moving_time AS mt, a.avg_hr IS NOT NULL AS has_hr,
         a.sport_type IN ('WeightTraining', 'Workout', 'Crossfit', 'HighIntensityIntervalTraining', 'Yoga', 'Pilates') AS strength,
         a.start_local >= datetime((SELECT t FROM b) + 3600, 'unixepoch', '-31 days') AS recent,
         a.start_local < datetime((SELECT t FROM b) - 3600, 'unixepoch', '-31 days') AS older,
         t.rpe AS stride_rpe, m.load_model AS model, m.tss, d.perceived_exertion AS stored_pe, d.prefer_perceived_exertion AS stored_prefer
  FROM strava_rates_fx r
  JOIN h.activities a ON a.id = r.id + (SELECT v FROM id_base)
  LEFT JOIN h.activity_metrics m ON m.activity_id = a.id
  LEFT JOIN h.ratings t ON t.activity_id = a.id
  LEFT JOIN h.activity_details d ON d.activity_id = a.id)
SELECT 'session ' || id || ': ' || COALESCE(model, 'unscored') || ' ' || COALESCE(ROUND(tss, 2), '-') || ' (stored ' || COALESCE(stored_pe, '-') || '/' || COALESCE(stored_prefer, '-') || ')'
FROM x
WHERE ((strength OR recent) AND (stored_pe IS NOT pe OR stored_prefer IS NOT prefer
   OR CASE WHEN strength OR prefer = 1 OR NOT has_hr
           THEN model IS NOT (CASE WHEN stride_rpe IS NOT NULL THEN 'session_rpe' ELSE 'strava_rpe' END)
                OR ABS(tss - COALESCE(stride_rpe, pe) * mt / 3600.0 * 10.0) > 0.01
           ELSE model NOT IN ('hr_zones', 'hr_avg') END))
   OR (NOT strength AND older AND (stored_pe IS NOT NULL OR model IS 'strava_rpe'))
ORDER BY id;
EOF5
}
# What the engine must store for every row of the rowing family that is not
# on the water, as SQL over the fixture with the athlete's database attached
# as `h`: one threshold, the FTP, with the stored threshold speed the one
# whose Concept2 watts are that FTP over the row's erg scale; a row with no
# power score, an FTP in force and a distance stream scored as the Concept2
# watts its pace restates (`erg_pace`), and no row scored on the squared
# pace rule (`rtss`); every row recorded a second time with its distance
# alone (`twin`) scored with an erg scale within 2% of the constant the
# shape's erg reads (`erg_k_fx`), and within 3% of the load its twin with
# power scored, though the twin's distance is stepped and off by the stroke
# (streams) and its watts are not; and the easy share of those rows'
# splits within 2 points of their twins'. The share is held over all of
# them rather than each second, since the stroke's error moves single
# seconds across a band and this shape's watts carry no such error.
# Prints one line per session that differs, nothing when all agree.
erg_check() {
  cat <<'EOF6'
WITH r AS (
  SELECT a.id, a.sport_type AS sport, m.load_model AS model, COALESCE(m.tss, 0) AS tss,
         COALESCE(m.threshold_pace_used, 0) AS thr, COALESCE(m.ftp_used, 0) AS ftp, COALESCE(m.erg_scale, 1.0) AS sc, m.erg_scale AS scale,
         m.load_model IN ('power_stream', 'weighted_watts', 'avg_watts') AS powered, COALESCE(a.moving_time, 0) AS mt,
         COALESCE(m.pi_easy_s, 0) AS e, COALESCE(m.pi_moderate_s, 0) AS mo, COALESCE(m.pi_hard_s, 0) AS hd,
         EXISTS (SELECT 1 FROM h.streams st WHERE st.activity_id = a.id AND json_type(CAST(st.raw_json AS TEXT), '$.distance') IS NOT NULL) AS dist
  FROM h.activities a JOIN h.activity_metrics m ON m.activity_id = a.id
  WHERE a.sport_type IN ('Rowing', 'VirtualRow') AND NOT (a.sport_type = 'Rowing' AND a.trainer IS 0)),
t AS (SELECT s.id, s.twin, p.model AS pm, p.tss AS pt, p.e AS pe, p.mo AS pmo, p.hd AS phd, q.model AS qm, q.tss AS qt, q.e AS qe, q.mo AS qmo, q.hd AS qhd, q.mt, q.scale AS qs
      FROM sess s JOIN r q ON q.id = s.id + (SELECT v FROM id_base) JOIN r p ON p.id = s.twin + (SELECT v FROM id_base)
      WHERE s.twin IS NOT NULL)
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (' || sport || '): threshold speed ' || printf('%.4f', thr) || ' m/s is ' || printf('%.2f', 2.8 * thr * thr * thr) || ' W, FTP ' || printf('%.1f', ftp) || ' W'
FROM r WHERE ABS(2.8 * thr * thr * thr * sc - ftp) > 0.01
UNION ALL
SELECT 'session ' || id || ': recorded with distance alone, scored at erg scale ' || COALESCE(printf('%.4f', qs), 'none') || ', the shape''s erg reads ' || (SELECT k FROM erg_k_fx)
FROM t WHERE EXISTS (SELECT 1 FROM erg_k_fx) AND (qs IS NULL OR ABS(qs / (SELECT k FROM erg_k_fx) - 1) > 0.02)
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (' || sport || '): scored ' || model || ' with no power score and an FTP of ' || printf('%.0f', ftp) || ' W'
FROM r WHERE NOT powered AND ftp > 0 AND dist AND model <> 'erg_pace'
UNION ALL
SELECT 'session ' || (id - (SELECT v FROM id_base)) || ' (' || sport || '): scored on the squared pace rule' FROM r WHERE model = 'rtss'
UNION ALL
SELECT 'session ' || id || ': recorded with distance alone, scored ' || qm || ' ' || printf('%.1f', qt) || ' (split ' || qe || '/' || qmo || '/' || qhd || ' s), its twin ' || twin || ' with power ' || pm || ' ' || printf('%.1f', pt) || ' (split ' || pe || '/' || pmo || '/' || phd || ' s)'
FROM t
WHERE pm NOT IN ('power_stream', 'weighted_watts', 'avg_watts') OR qm <> 'erg_pace' OR pt <= 0 OR ABS(qt / pt - 1) > 0.03
UNION ALL
SELECT 'the rows recorded with distance alone split ' || printf('%.1f', 100.0 * SUM(qe) / SUM(qe + qmo + qhd)) || '% easy, their twins with power ' || printf('%.1f', 100.0 * SUM(pe) / SUM(pe + pmo + phd)) || '%'
FROM t HAVING SUM(qe + qmo + qhd) > 0 AND SUM(pe + pmo + phd) > 0 AND ABS(1.0 * SUM(qe) / SUM(qe + qmo + qhd) - 1.0 * SUM(pe) / SUM(pe + pmo + phd)) > 0.02;
EOF6
}

# ── the invariants a random athlete is held to ────────────────────────────
# An athlete drawn from a seed (tools/random-athletes.sh) is held, beside
# every check an athlete of tests/athletes meets, to the engine's
# invariants, each printed one line per breach, nothing when all hold:
#
#   payloads   every read-only command the command table gives a schema,
#              run with its table's example arguments, and `activity` on
#              every activity, answers a payload that validates against
#              schemas/v4, or an error the table's commands answer when
#              there is nothing to say (the codes `just schema-check`
#              skips); any other error is a breach
#   reasons    every missing number has a stated reason (ADR 0026): an
#              item of `doctor` or `summary` whose `known` is false carries
#              a reason code, a sport with unscored sessions an unscored
#              reason, a power or pace curve with no fit its status, and a
#              session not read as working and resting its reason
#   absence    absence is never zeroed (ADR 0009): no stored heart rate,
#              watts, normalized power or intensity is 0, a session stores a
#              heart rate and watts exactly when its listing carried them,
#              a scored session's load is above 0, and `activities` flags
#              each absent number (hr_known, power_known, intensity_known,
#              zones_known) exactly where its value reads 0
#   labels     a threshold heart rate judged none of the bests behind is
#              named so on every surface (ADR 0032's update of 2026-12-24):
#              no threshold row of `doctor` or `summary` that a derivation
#              sets reads `derived` when its window holds no judged best, a
#              swim's critical swim speed aside, every row reading
#              `unjudged` says what settles it, and `activity` names the
#              source `unjudged` for a load scored against one
#
# The athlete who never trains hard reads none as hard: the build loop holds
# her to easy_check, as it holds the athletes of tests/athletes who never do.
random_invariants() {
  skip_codes=" no_activities no_data no_power_data no_cp_fit no_cs_fit missing_config no_scorable_workouts no_workout_on_date no_detected_intervals no_intervals_on_date unscorable irregular_anchor no_viz_capabilities "
  HOME="$home" STRIDE_FORMAT=json "$cli" --help > "$fx/help.json" 2>/dev/null || { echo "stride --help failed"; return 0; }
  jq -r '.data.commands[] | select(.mutates == false and .network == false and .interactive == false and .schema != "" and .name != "activity")
    | .name as $n | [$n, .schema, ([.args[]? | select(.required) | (if .name == "<key>" then "hr_z1_max" else .example end)] | join(" "))] | @tsv' "$fx/help.json" > "$fx/forms.tsv"
  [ -s "$fx/forms.tsv" ] || echo "the command table gives no read-only form with a schema"
  HOME="$home" STRIDE_FORMAT=json "$cli" activities 10000 2>/dev/null | jq -r '.data[]?.id' | sed 's/^/activity	activity.json	/' >> "$fx/forms.tsv"
  while IFS="$(printf '\t')" read -r c schema args; do
    # shellcheck disable=SC2086
    out="$(HOME="$home" STRIDE_FORMAT=json "$cli" $c $args < /dev/null 2>/dev/null)" || true
    code="$(printf '%s' "$out" | jq -r '.error.code // empty' 2>/dev/null)" || { echo "$c $args: no JSON answer"; continue; }
    if [ -n "$code" ]; then
      case "$skip_codes" in *" $code "*) ;; *) echo "$c $args: refused with $code: $(printf '%s' "$out" | jq -r '.error.message')" ;; esac
      continue
    fi
    errs="$(printf '%s' "$out" | jq '.data' | jq -n -r --slurpfile schema "$root/schemas/v4/$schema" -f "$root/tools/validate.jq" 2>&1)" || errs="the payload is not JSON: $out"
    [ -z "$errs" ] || printf '%s %s does not validate against schemas/v4/%s:\n%s\n' "$c" "$args" "$schema" "$errs"
  done < "$fx/forms.tsv"
  for c in doctor summary; do
    HOME="$home" STRIDE_FORMAT=json "$cli" $c 2>/dev/null | jq -r --arg c "$c" '[paths(objects) as $p | getpath($p) as $o
      | (select($o.known? == false and ($o | has("reason_code")) and (($o.reason_code // "") == "")) | "\($c): \($p | map(tostring) | join(".")) is unknown with no reason code"),
        (select(($o | has("unscored_reason_code")) and ($o.unscored_sessions? // 0) > 0 and ($o.unscored_reason_code == "")) | "\($c): \($p | map(tostring) | join(".")) holds unscored sessions with no reason")][]'
  done
  for c in doctor summary; do
    HOME="$home" STRIDE_FORMAT=json "$cli" $c 2>/dev/null | jq -r --arg c "$c" '.data.thresholds[]? | select(.known == true)
      | (select(.source == "derived" and .judged == 0 and ((.sport | test("Swim")) | not)) | "\($c): the \(.name) threshold reads derived though heart rate judged none of its \(.bests) bests"),
        (select(.source == "unjudged" and ((.next // "") == "")) | "\($c): the \(.name) threshold reads unjudged and says nothing settles it")'
  done
  for id in $(sqlite3 "$db" "SELECT a.id FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE (m.load_model IN ('power_stream', 'weighted_watts', 'avg_watts', 'erg_pace') AND m.ftp_source_used = 'unjudged') OR (m.load_model = 'rtss' AND m.pace_source_used = 'unjudged') ORDER BY a.start_local DESC LIMIT 3"); do
    named="$(HOME="$home" STRIDE_FORMAT=json "$cli" activity "$id" 2>/dev/null | jq -r '.data.threshold_source')"
    [ "$named" = unjudged ] || echo "activity $id: scored against an unjudged threshold, which it names '$named'"
  done
  for fam in $(sqlite3 "$db" "SELECT DISTINCT sport_family FROM activities WHERE avg_watts IS NOT NULL AND sport_family IN ('Ride', 'Rowing')"); do
    HOME="$home" STRIDE_FORMAT=json "$cli" power-curve 90 "$fam" 2>/dev/null | jq -r --arg f "$fam" 'select(.data.fit_known == false and ((.data.fit_status // "") == "")) | "power-curve \($f): no fit and no status"'
  done
  if [ "$(sqlite3 "$db" "SELECT COUNT(*) FROM activities WHERE sport_family = 'Run' AND COALESCE(distance, 0) > 0")" -gt 0 ]; then
    HOME="$home" STRIDE_FORMAT=json "$cli" pace-curve 90 Run 2>/dev/null | jq -r 'select(.data.fit_known? == false and ((.data.fit_status // "") == "")) | "pace-curve Run: no fit and no status"'
  fi
  sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h;
SELECT 'session ' || (m.activity_id - (SELECT v FROM id_base)) || ': not read as working and resting, with no reason' FROM h.activity_metrics m WHERE m.work_basis IS NULL AND COALESCE(CAST(m.work_reason AS TEXT), '') = ''
UNION ALL SELECT 'session ' || (a.id - (SELECT v FROM id_base)) || ': a stored ' || CASE WHEN a.avg_hr = 0 THEN 'heart rate' WHEN a.max_hr = 0 THEN 'maximum heart rate' WHEN a.avg_watts = 0 THEN 'average watts' ELSE 'weighted watts' END || ' of 0' FROM h.activities a WHERE a.avg_hr = 0 OR a.max_hr = 0 OR a.avg_watts = 0 OR a.weighted_avg_watts = 0
UNION ALL SELECT 'session ' || (m.activity_id - (SELECT v FROM id_base)) || ': a stored ' || CASE WHEN m.normalized_power = 0 THEN 'normalized power' WHEN m.intensity_factor = 0 THEN 'intensity' ELSE 'stream heart rate' END || ' of 0' FROM h.activity_metrics m WHERE m.normalized_power = 0 OR m.intensity_factor = 0 OR m.avg_hr_stream = 0
UNION ALL SELECT 'session ' || (m.activity_id - (SELECT v FROM id_base)) || ': scored as ' || m.load_model || ' with a load of ' || COALESCE(m.tss, 0) FROM h.activity_metrics m WHERE COALESCE(m.load_model, '') NOT IN ('', 'none') AND COALESCE(m.tss, 0) <= 0
UNION ALL SELECT 'session ' || l.id || ': ' || CASE WHEN (json_type(l.j, '\$.average_heartrate') IS NULL) <> (a.avg_hr IS NULL) THEN 'its listing''s heart rate and the stored one disagree on whether it has one' ELSE 'its listing''s watts and the stored ones disagree on whether it has them' END
  FROM list_fx l JOIN h.activities a ON a.id = l.id + (SELECT v FROM id_base)
  WHERE (json_type(l.j, '\$.average_heartrate') IS NULL) <> (a.avg_hr IS NULL) OR (json_type(l.j, '\$.average_watts') IS NULL) <> (a.avg_watts IS NULL);"
  HOME="$home" STRIDE_FORMAT=json "$cli" activities 10000 2>/dev/null | jq -r '.data[]? | . as $a
    | (select($a.hr_known != ($a.avg_hr > 0)) | "activities \($a.id): hr_known \($a.hr_known) beside a heart rate of \($a.avg_hr)"),
      (select($a.power_known != ($a.np_w > 0)) | "activities \($a.id): power_known \($a.power_known) beside a normalized power of \($a.np_w)"),
      (select($a.intensity_known != ($a.intensity > 0)) | "activities \($a.id): intensity_known \($a.intensity_known) beside an intensity of \($a.intensity)"),
      (select($a.zones_known == false and ($a.z1_s + $a.z2_s + $a.z3_s + $a.z4_s + $a.z5_s) > 0) | "activities \($a.id): zones unknown beside seconds in them")'
}

# ── told efforts (ADR 0032) ───────────────────────────────────────────────
# Seven athletes tell stride one recent best effort for each sport they
# train, each on a copy of their built home, which `stride analyze` then
# rescores: the new athlete, the beginner, the walker, the easy swimmer,
# two-signal (an intermediate whose hard sessions set every threshold), rich
# (a trained athlete in every sport) and strapless-easy (an erg rower and
# indoor rider with no strap who trains easy, whose bests derive unjudged
# FTPs). Gaps, whose rides carry power and no heart rate, tells a ride on
# the first day back from its break twice, once faster and once slower than
# the unjudged threshold its rides then derive. For each told sport the
# build fails unless the told threshold scores exactly the sessions of its
# population it reaches (told_span_check, which says how the reach is read
# from the home as built, before anything was told) and leaves every other
# session as it was. The new athlete's told efforts must survive another
# analyze, a sync and a migration; on another copy she declines both her
# sports, which must score nothing and leave setup asking nothing more. The
# beginner tells a ride her smart bike beats, which doctor must say.
# Strapless-easy's build fails unless, before she tells anything, setup asks
# for both her efforts and doctor names both FTPs unjudged with what settles
# them. Each prints its first day and its told populations before and after
# (told_report).
#
# a told sport's population over activities alias `a`, as the engine keys it
# (Told.population): road runs, the ride family, erg rows, pool swims
told_pop_sql() {
  case "$1" in
    run) echo "a.sport_type = 'Run' AND a.trainer IS NOT 1" ;;
    ride) echo "a.sport_family = 'Ride'" ;;
    row) echo "a.sport_family = 'Rowing' AND NOT (a.sport_type = 'Rowing' AND a.trainer IS 0)" ;;
    swim) echo "a.sport_type = 'Swim' AND NOT EXISTS (SELECT 1 FROM routes g WHERE g.activity_id = a.id AND json_type(CAST(g.raw_json AS TEXT), '\$.latlng') IS NOT NULL)" ;;
  esac
}
# the threshold column and its source column a told sport scores through
told_cols() {
  case "$1" in
    ride|row) echo "ftp_used ftp_source_used" ;;
    *) echo "threshold_pace_used pace_source_used" ;;
  esac
}

# a copy of the built home, for one told story; prints its path
told_home() {
  th="$fx/told-$1"
  rm -rf "$th"
  mkdir -p "$th/.stride"
  sqlite3 "$db" ".backup '$th/.stride/db.sqlite'"
  printf '%s\n' "$th"
}

# tells one effort on a home, as the coach does: HOME SPORT EFFORT
# EFFORT_DATE, the words `stride tell` takes; the threshold it sets is
# kept in <home>/told-<sport>, which told_span_check reads
tell() {
  HOME="$1" STRIDE_FORMAT=json "$cli" tell "$2" "$3" "--date=$4" 2>> "$fx/tell.log" | jq -r '.data.threshold // empty' > "$1/told-$2" || fail "stride tell $2 $3 --date=$4 failed: $(tail -n 1 "$fx/tell.log")"
  [ -s "$1/told-$2" ] || fail "stride tell $2 $3 --date=$4 answered no threshold: $(tail -n 1 "$fx/tell.log")"
}

# unknown_split NAME TYPES: fails unless every session of the sport types
# TYPES (a quoted SQL list's inside) on the built home has a split that is
# not known (`unjudged`), none of them a hard session, and summary's 28
# days hold no share while counting them
unknown_split() {
  got="$(sqlite3 "$db" "SELECT COUNT(*) || '/' || COALESCE(SUM(ai.split_by = 'unjudged'), 0) || '/' || COALESCE(SUM(ai.hard_session), 0) FROM activity_intensity ai JOIN activities a ON a.id = ai.activity_id WHERE a.sport_type IN ('$2')")"
  n="${got%%/*}"
  [ "$n" -gt 0 ] && [ "$got" = "$n/$n/0" ] || fail "$1's sessions without heart rate do not all read as not known (sessions / unjudged / hard: $got)"
  pol="$(HOME="$home" STRIDE_FORMAT=json "$cli" summary 2> /dev/null | jq -r '.data.last_28d | "\(.polarization_known)/\(.split_unjudged_sessions > 0)"')"
  [ "$pol" = "false/true" ] || fail "$1's summary reads a share of sessions whose split is not known (polarization_known / any left out: $pol)"
}

# legacy_split_check NAME TYPES: a row scored before split_source_used
# existed holds it NULL until analyze rescores it, and the view reads it
# by the threshold sources the row did store. On a copy of the built home
# with that column NULL, every session of the sport types TYPES (a quoted
# SQL list's inside) must still read as not known.
legacy_split_check() {
  lh="$fx/legacy-$1.sqlite"
  rm -f "$lh"
  sqlite3 "$db" ".backup '$lh'"
  got="$(sqlite3 "$lh" "UPDATE activity_metrics SET split_source_used = NULL; SELECT COUNT(*) || '/' || COALESCE(SUM(ai.split_by = 'unjudged'), 0) FROM activity_intensity ai JOIN activities a ON a.id = ai.activity_id WHERE a.sport_type IN ('$2')")"
  rm -f "$lh"
  [ "${got%%/*}" -gt 0 ] && [ "${got%%/*}" = "${got##*/}" ] || fail "legacy ($1): with no stored split source, sessions without heart rate do not all read as not known (sessions / unjudged: $got)"
}

# arrival_check NAME: what a home reads must not depend on the order its
# sessions arrived in. On a copy of the built home, copies of its easy runs
# of the last 25 days move onto a treadmill, a setting that sets no
# threshold of its own (no recovery jog among them for a contrast), so
# each is scored against the road's unjudged threshold pace; after an
# analyze, one easy run 30 days ago arrives with a heart-rate strap
# reading 170 bpm throughout, above Z4's floor, and its speed best is no
# faster than the road's fastest, so the road's threshold keeps its value
# and only its source turns from unjudged to derived. A second analyze
# must give every treadmill run the split, its source and load model a
# home built with the strapped run from the start gives it, and the
# strapped run must settle some of them.
arrival_check() {
  ah="$fx/arrival-$1"
  rm -rf "$ah" "$ah-whole"
  mkdir -p "$ah/.stride" "$ah-whole/.stride"
  adb="$ah/.stride/db.sqlite"
  sqlite3 "$db" ".backup '$adb'"
  sqlite3 -bail "$adb" "
    CREATE TEMP TABLE t AS SELECT * FROM activities WHERE sport_type = 'Run' AND start_local >= date('now', '-25 days') AND distance / moving_time > 2.2;
    UPDATE t SET id = id + 500000, trainer = 1, name = 'treadmill ' || name;
    ALTER TABLE t DROP COLUMN sport_family;
    INSERT INTO activities SELECT * FROM t;
    INSERT INTO streams (activity_id, raw_json) SELECT s.activity_id + 500000, s.raw_json FROM streams s WHERE s.activity_id + 500000 IN (SELECT id FROM t);" || fail "arrival ($1): copying its runs onto a treadmill failed"
  treads="$(sqlite3 "$adb" "SELECT COUNT(*) FROM activities WHERE name LIKE 'treadmill %'")"
  [ "$treads" -gt 0 ] || fail "arrival ($1): no easy run in the last 25 days to copy onto a treadmill"
  HOME="$ah" "$cli" analyze > "$fx/arrival-$1.log" 2>&1 || fail "arrival ($1): stride analyze before the strapped run failed"
  sqlite3 -bail "$adb" "
    CREATE TEMP TABLE h AS SELECT * FROM activities WHERE sport_type = 'Run' AND COALESCE(trainer, 0) = 0 AND distance / moving_time > 2.2 ORDER BY ABS(julianday(substr(start_local, 1, 10)) - julianday('now', '-30 days')) LIMIT 1;
    INSERT INTO streams (activity_id, raw_json) SELECT 600001, json_set(s.raw_json, '$.heartrate', json_object('data', json((SELECT json_group_array(170) FROM json_each(s.raw_json, '$.time.data'))))) FROM streams s WHERE s.activity_id = (SELECT id FROM h);
    UPDATE h SET id = 600001, avg_hr = 170, name = 'strapped ' || name;
    ALTER TABLE h DROP COLUMN sport_family;
    INSERT INTO activities SELECT * FROM h;" || fail "arrival ($1): adding the strapped run failed"
  HOME="$ah" "$cli" analyze >> "$fx/arrival-$1.log" 2>&1 || fail "arrival ($1): stride analyze after the strapped run failed"
  sqlite3 "$adb" ".backup '$ah-whole/.stride/db.sqlite'"
  sqlite3 -bail "$ah-whole/.stride/db.sqlite" "DELETE FROM activity_metrics" || fail "arrival ($1): clearing the whole home's metrics failed"
  HOME="$ah-whole" "$cli" analyze >> "$fx/arrival-$1.log" 2>&1 || fail "arrival ($1): stride analyze of the whole home failed"
  q="SELECT group_concat(v, ';') FROM (SELECT a.id || ':' || ai.split_by || ':' || COALESCE(m.split_source_used, '') || ':' || COALESCE(m.load_model, '') AS v FROM activities a JOIN activity_intensity ai ON ai.activity_id = a.id JOIN activity_metrics m ON m.activity_id = a.id WHERE a.name LIKE 'treadmill %' ORDER BY a.id)"
  late="$(sqlite3 "$adb" "$q")"
  whole="$(sqlite3 "$ah-whole/.stride/db.sqlite" "$q")"
  [ "$late" = "$whole" ] || fail "arrival ($1): the treadmill runs read otherwise when the strapped run arrives after them than when it was there from the start
  arrived after: $late
  from the start: $whole"
  settled="$(sqlite3 "$adb" "SELECT COUNT(*) FROM activity_intensity WHERE activity_id IN (SELECT id FROM activities WHERE name LIKE 'treadmill %') AND split_by = 'power_pace'")"
  [ "$settled" -gt 0 ] || fail "arrival ($1): the strapped run settles none of the $treads treadmill runs, so the check above proves nothing (treadmill runs: $whole)"
  echo "fake-athletes: $s: $treads treadmill runs read alike whichever order the strapped run arrived in, $settled of them split by pace"
  rm -rf "$ah" "$ah-whole"
}

# Prints one line per session the told threshold of SPORT, told for
# EFFORT_DATE, scores that it should not, or should score and does not, or
# whose threshold or source it changed where it should not: AFTER is the
# told home's database, BEFORE the same history as built. Nothing when the
# told threshold scored exactly its reach. Its reach, read from BEFORE (ADR
# 0032 and its update of 2026-12-24): the sessions of its population from
# 60 days before its date to 90 days after that no threshold scored or an
# unjudged one no higher than the told one did, compared in whole watts or
# thousandths of a m/s, before the first day on or after its date that a
# session proves more on, scored against a test or a judged derivation, or
# an unjudged one above the told threshold. The told threshold is the one
# `tell` kept beside AFTER's home.
told_span_check() {
  set -- "$1" "$2" "$3" "$4" $(told_cols "$3")
  pop="$(told_pop_sql "$3")"
  told="$(cat "$(dirname "$(dirname "$1")")/told-$3" 2>/dev/null)"
  [ -n "$told" ] || told=0
  case "$3" in ride|row) per=1 ;; *) per=1000 ;; esac
  sqlite3 "$1" "ATTACH '$2' AS b;
WITH r AS (SELECT COALESCE(MIN(date(a.start_local)), '9999-12-31') AS d FROM b.activities a JOIN b.activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= '$4' AND COALESCE(m.$5, 0) > 0 AND (COALESCE(m.$6, '') IN ('test', 'derived') OR (COALESCE(m.$6, '') = 'unjudged' AND ROUND(m.$5 * $per) > ROUND($told * $per)))),
e AS (SELECT a.id FROM b.activities a JOIN b.activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= date('$4', '-60 days') AND date(a.start_local) <= date('$4', '+90 days') AND date(a.start_local) < (SELECT d FROM r) AND (COALESCE(m.$5, 0) = 0 OR (COALESCE(m.$6, '') = 'unjudged' AND ROUND(m.$5 * $per) <= ROUND($told * $per)))),
t AS (SELECT m.activity_id AS id FROM main.activity_metrics m JOIN main.activities a ON a.id = m.activity_id WHERE $pop AND m.$6 = 'self_reported')
SELECT 'session ' || id || ' is in its reach and not scored against it' FROM e WHERE id NOT IN (SELECT id FROM t)
UNION ALL SELECT 'session ' || id || ' is scored against it outside its reach' FROM t WHERE id NOT IN (SELECT id FROM e)
UNION ALL SELECT 'the sessions it scores read ' || COUNT(DISTINCT CAST(ROUND($5 * 1000) AS INTEGER)) || ' thresholds, not one above 0' FROM main.activity_metrics WHERE activity_id IN (SELECT id FROM t) HAVING COUNT(*) > 0 AND (COUNT(DISTINCT CAST(ROUND($5 * 1000) AS INTEGER)) <> 1 OR MIN($5) <= 0)
UNION ALL SELECT 'session ' || m.activity_id || ' moved from ' || COALESCE(o.$5, 0) || ' (' || COALESCE(o.$6, '') || ') to ' || COALESCE(m.$5, 0) || ' (' || COALESCE(m.$6, '') || ')'
  FROM main.activity_metrics m JOIN b.activity_metrics o ON o.activity_id = m.activity_id JOIN activities a ON a.id = m.activity_id
  WHERE a.sport_family = (CASE '$3' WHEN 'run' THEN 'Run' WHEN 'ride' THEN 'Ride' WHEN 'row' THEN 'Rowing' ELSE 'Swim' END) AND m.activity_id NOT IN (SELECT id FROM t) AND (CAST(ROUND(COALESCE(m.$5, 0) * 1000) AS INTEGER) <> CAST(ROUND(COALESCE(o.$5, 0) * 1000) AS INTEGER) OR COALESCE(m.$6, '') <> COALESCE(o.$6, ''));" || fail "the told span check's SQL failed"
}

# Prints how a told sport's population read in its reach, from 60 days
# before EFFORT_DATE on: BEFORE and AFTER as in told_span_check
told_report() {
  set -- "$1" "$2" "$3" "$4" $(told_cols "$3")
  pop="$(told_pop_sql "$3")"
  q="SELECT COUNT(*) || ' sessions, ' || COALESCE(SUM(COALESCE(m.$5, 0) > 0), 0) || ' against a threshold, ' || printf('%.1f', COALESCE(SUM(m.tss), 0)) || ' load' FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= date('$4', '-60 days')"
  first="SELECT COALESCE((SELECT substr(a.start_local, 1, 10) || ' ' || m.load_model || ' ' || printf('%.1f', m.tss) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= date('$4', '-60 days') ORDER BY a.start_local LIMIT 1), 'none')"
  told="$(sqlite3 "$1" "SELECT COALESCE((SELECT printf('%.3f', m.$5) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE $pop AND m.$6 = 'self_reported' LIMIT 1), 'none')")"
  echo "fake-athletes: $s: told $3 on $4 (threshold $told): before, $(sqlite3 "$2" "$q"), first $(sqlite3 "$2" "$first"); after, $(sqlite3 "$1" "$q"), first $(sqlite3 "$1" "$first")"
}

# fitness on the last day of the series, for a home's database
told_fitness() { sqlite3 "$1" "SELECT COALESCE((SELECT printf('%.1f', ctl) FROM daily_load ORDER BY day DESC LIMIT 1), 'none')"; }
# Each athlete's told efforts, the words its sport's question asks for, at
# the fitness its shape was built with: the threshold its sessions are
# built against where it has one, else one its easy sessions sit well
# under (the beginner's jogs and smart-bike rides, the easy swimmer's
# repeats), else ADR 0032's worked numbers for its level. Each is told
# seven days before the build, gaps's on the first day back from its break,
# on a copy, analyzed and checked.
told_stories() {
  week="$(sqlite3 "$db" "SELECT date('now', '-7 days')")"
  case "$s" in
    new)
      told_one new "$week" "run 5k/25:00" "ride 20m/230W"
      told_one new-declined "$week" "run none" "ride none"
      ;;
    beginner)
      told_one beginner "$week" "run 5k/30:00" "ride 20m/170W" "row 4000m/20:00"
      # a told ride well under what her smart bike records: doctor says her
      # rides are harder than it allows, and nothing else: her heart rate calls
      # none of them hard
      told_one beginner-low "$week" "ride 20m/80W"
      ;;
    walker) told_one walker "$week" "run 5k/25:00" ;;
    easy-swimmer) told_one easy-swimmer "$week" "swim 400m/7:00,200m/3:20" ;;
    strapless-easy)
      # before anything is told, her easy strapless sessions derive unjudged
      # FTPs, which doctor names with what settles them, and setup still asks
      asked="$(HOME="$home" "$cli" setup --json 2> /dev/null < /dev/null | jq -r '[.data.steps[] | select(.step == "efforts") | .done] | map(tostring) | join(",")')"
      [ "$asked" = false ] || fail "setup counts its efforts step done, though an unjudged FTP leaves both efforts owed (done: $asked)"
      named="$(HOME="$home" STRIDE_FORMAT=json "$cli" doctor 2> /dev/null | jq -r '[.data.thresholds[] | select(.signal == "power") | "\(.sport):\(.source):\(.next | contains("settles it"))"] | sort | join(",")')"
      [ "$named" = "Ride:unjudged:true,Rowing:unjudged:true" ] || fail "doctor does not name both strapless FTPs unjudged with what settles them (names: $named)"
      # and the split of each easy session against those FTPs is not known:
      # no session reads hard, and summary holds no share (ADR 0025's update)
      unknown_split strapless-easy "VirtualRide', 'Rowing"
      legacy_split_check strapless-easy "VirtualRide', 'Rowing"
      echo "fake-athletes: $s: before telling, setup's efforts step reads done $asked and doctor names $named"
      told_one strapless-easy "$week" "row 6000m/24:00" "ride 20m/200W"
      ;;
    strapless-runner)
      # doctor's easy-work step names the told effort of the one sport that
      # waits, with a real example, never the form's blank words
      step="$(HOME="$home" STRIDE_FORMAT=json "$cli" doctor 2> /dev/null | jq -r '[.data.areas[] | select(.area == "EASY WORK") | .items[] | select(.reason_code == "split_unjudged") | .next | contains("with your own numbers: `stride tell run 5k/25:00`")] | "\(length):\(all)"')"
      [ "$step" = "2:true" ] || fail "doctor's easy-work step does not name a run's told effort for both markers ($step)"
      # her recovery jogs pass the pace contrast, so her windows derive an
      # unjudged threshold pace slower than her easy runs: the split read
      # against it is not known, never hard; a told 5 km settles it, and
      # her easy runs then read easy
      unknown_split strapless-runner "Run"
      legacy_split_check strapless-runner "Run"
      told_one strapless-runner "$week" "run 5k/25:00"
      settled="$(sqlite3 "$fx/told-strapless-runner/.stride/db.sqlite" "SELECT COUNT(*) || '/' || COALESCE(SUM(ai.split_by = 'power_pace'), 0) || '/' || COALESCE(SUM(ai.hard_session), 0) FROM activity_intensity ai JOIN activity_metrics m ON m.activity_id = ai.activity_id WHERE m.pace_source_used = 'self_reported'")"
      case "$settled" in
        0/*) fail "her told 5 km scored no run (told runs / split by pace / hard: $settled)" ;;
        *) [ "${settled%%/*}" = "$(echo "$settled" | cut -d/ -f2)" ] && [ "${settled##*/}" = 0 ] || fail "her told 5 km leaves a run it scored unsplit or hard (told runs / split by pace / hard: $settled)" ;;
      esac
      echo "fake-athletes: $s: before telling, every run's split is not known; after, told runs / split by pace / hard: $settled"
      arrival_check strapless-runner
      ;;
    two-signal) told_one two-signal "$week" "run 5k/25:00" "ride 20m/230W" ;;
    rich) told_one rich "$week" "run 10k/36:00" "ride 20m/320W" "row 6000m/20:30" "swim 400m/5:00,200m/2:24" ;;
    gaps)
      # its first session back is the break's side after it, on the break's
      # last day (tests/athletes/gaps.json)
      back="$(sqlite3 "$fx/fixture.sqlite" "SELECT MIN(day) FROM sess WHERE id BETWEEN 1000 AND 1999")"
      # the rides back from the break are built at 200 W and up, so these
      # tell one 20% faster and one 20% slower than the first of them
      told_one gaps-faster "$back" "ride 60m/240W"
      told_one gaps-slower "$back" "ride 60m/160W"
      ;;
  esac
}

# told_one NAME EFFORT_DATE "SPORT EFFORT"...: tells each on one copy,
# analyzes it, checks each and reports it; the walker, who trains none of
# the four sports, must read as built
told_one() {
  name="$1" eff="$2"
  shift 2
  th="$(told_home "$name")"
  for words in "$@"; do
    tell "$th" "${words%% *}" "${words#* }" "$eff"
  done
  HOME="$th" "$cli" analyze > "$fx/told-$name.log" 2>&1 || fail "stride analyze after telling ($name) failed"
  for words in "$@"; do
    sport="${words%% *}"
    # a declined sport sets nothing, which the count below holds
    [ "${words#* }" = none ] && continue
    off="$(told_span_check "$th/.stride/db.sqlite" "$db" "$sport" "$eff")"
    [ -z "$off" ] || fail "the told $sport effort ($name) does not score exactly its reach:
$off"
    told_report "$th/.stride/db.sqlite" "$db" "$sport" "$eff"
  done
  n_told="$(sqlite3 "$th/.stride/db.sqlite" "SELECT COUNT(*) FROM activity_metrics WHERE ftp_source_used = 'self_reported' OR pace_source_used = 'self_reported'")"
  case "$name" in
    new|beginner|easy-swimmer|strapless-easy|strapless-runner|gaps-faster|gaps-slower) [ "$n_told" -gt 0 ] || fail "nothing it told ($name) scored a session, though its history holds sessions no threshold scores" ;;
    walker) [ "$n_told" = 0 ] || fail "the walker's told run scored $n_told sessions of a sport she does not train" ;;
    new-declined)
      [ "$n_told" = 0 ] || fail "declined sports scored $n_told sessions"
      # setup keeps a declined sport answered, so it asks no more
      asked="$(HOME="$th" "$cli" setup --json 2> /dev/null | jq -r '[(.data.steps[] | select(.step == "efforts") | .done), ([.data.needs[] | select(endswith("_effort"))] | join(","))] | map(tostring) | join("/")')"
      [ "$asked" = "true/" ] || fail "setup asks again for sports the athlete declined (efforts done/needs: $asked)"
      ;;
  esac
  echo "fake-athletes: $s: told ($name): fitness on the last day $(told_fitness "$db") before, $(told_fitness "$th/.stride/db.sqlite") after"
  if [ "$name" = beginner-low ]; then
    HOME="$th" "$cli" doctor --json > "$fx/told-doctor.json" 2>> "$fx/told-$name.log" || fail "stride doctor after telling ($name) failed"
    found="$(jq -r '[.data.areas[] | select(.area == "THRESHOLDS") | .items[] | select(.label == "told cycling effort") | .reason_code] | join(",")' "$fx/told-doctor.json")"
    [ "$found" = told_exceeded ] || fail "doctor does not say alone that her rides beat the told ride, her easy heart rate calling none of them hard (found: $found)"
    echo "fake-athletes: $s: told ($name): doctor: $(jq -r '[.data.areas[] | select(.area == "THRESHOLDS") | .items[] | select(.label == "told cycling effort") | "\(.value): \(.evidence)"] | join(" | ")' "$fx/told-doctor.json")"
  fi
  if [ "$name" = new ]; then
    words_before="$(sqlite3 "$th/.stride/db.sqlite" "SELECT * FROM told_efforts ORDER BY sport")"
    for step in analyze sync migration; do
      case "$step" in
        analyze) HOME="$th" "$cli" analyze > /dev/null 2>&1 || fail "a second analyze after telling failed" ;;
        sync) { HOME="$th" STRIDE_API_BASE="$base" "$cli" sync --json > /dev/null 2>&1 && HOME="$th" "$cli" analyze > /dev/null 2>&1; } || fail "a sync after telling failed" ;;
        migration) { sqlite3 "$th/.stride/db.sqlite" "PRAGMA user_version = $((current - 1))" && HOME="$th" "$cli" analyze > /dev/null 2>&1; } || fail "a migration after telling failed" ;;
      esac
      [ "$(sqlite3 "$th/.stride/db.sqlite" "SELECT * FROM told_efforts ORDER BY sport")" = "$words_before" ] || fail "the told efforts did not survive a $step"
      for words in "$@"; do
        sport="${words%% *}"
        off="$(told_span_check "$th/.stride/db.sqlite" "$db" "$sport" "$eff")"
        [ -z "$off" ] || fail "after a $step, the told $sport effort does not score exactly its reach:
$off"
      done
    done
  fi
}

# The rich shape's history twice over: its activities, with their stream,
# route and laps bodies and their scores, copied once under ids past its
# last, so each copied score still matches the inputs it was computed
# from. `stride doctor` answers the copy within doctor_bound_s seconds.
doctor_bound_s=15
doubled_sql() {
  off="$(sqlite3 "$1" "SELECT MAX(id) FROM activities")"
  for tk in "activities id" "streams activity_id" "routes activity_id" "laps activity_id" "activity_metrics activity_id"; do
    t="${tk% *}" k="${tk#* }"
    cols="$(sqlite3 "$1" "SELECT group_concat(name, ', ') FROM pragma_table_xinfo('$t') WHERE hidden = 0 AND name <> '$k'")"
    echo "INSERT INTO $t ($k, $cols) SELECT $k + $off, $cols FROM $t;"
  done
}

# ── build ─────────────────────────────────────────────────────────────────
work="$(mktemp -d)"
mpid=""
cleanup() {
  if [ -n "$mpid" ]; then kill "$mpid" 2>/dev/null || true; fi
  rm -rf "$work"
}
trap cleanup EXIT INT TERM

# the schema this build's stride creates, which --old must be older than
mkdir -p "$work/probe"
HOME="$work/probe" "$cli" init > /dev/null
current="$(sqlite3 "$work/probe/.stride/db.sqlite" "PRAGMA user_version")"

for s in $shapes; do
  home="$out/$s"
  rm -rf "$home"
  mkdir -p "$home"
  db="$home/.stride/db.sqlite"
  bin="$cli"
  [ -n "$(jq -r '.release // ""' "$specs/$s.json")" ] && bin="$old"
  spec_file="$specs/$s.json"
  # an athlete drawn from a seed, rebuilt exactly from that seed alone
  spec_seed="$(jq -r '.seed // ""' "$spec_file")"
  fx="$work/$s"
  mkdir -p "$fx/strava/streams" "$fx/strava/laps" "$fx/strava/detail"
  fail() {
    echo "fake-athletes: $s: $1" >&2
    for l in "$fx"/*.log; do [ -s "$l" ] && { echo "--- $l" >&2; tail -n 20 "$l" >&2; }; done
    if [ -n "$spec_seed" ]; then
      echo "fake-athletes: $s was drawn from seed $spec_seed; sh tools/random-athletes.sh <stride command> <e2e binary> <out dir> $spec_seed rebuilds it, from this spec:" >&2
      cat "$spec_file" >&2
    fi
    exit 1
  }
  run() { HOME="$home" STRIDE_API_BASE="$base" "$bin" "$@"; }

  # the shape's Strava, written out for the mock
  E2E_MODE=athlete E2E_SPEC="$spec_file" E2E_FIXTURE_DIR="$fx/strava" "$mock" > "$fx/shape.sql" 2> "$fx/athlete.log" || fail "the athlete role refused tests/athletes/$s.json: $(cat "$fx/athlete.log")"
  sqlite3 -bail "$fx/fixture.sqlite" < "$fx/shape.sql" > /dev/null || fail "the fixture's SQL failed"

  # the mock, started in its own folder so the reads it reports start at
  # none. Its host prints the port it bound in its `Listening on` line,
  # which is how a mock bound to port 0 names the one the system gave it.
  # Its log is created first: a background job opens its own redirect only
  # once it runs, and the wait below reads the log at once, which under
  # `set -e` ends the build when the file is not there yet.
  : > "$fx/mock.log"
  (cd "$fx" && E2E_MODE=mock MOCK_PORT="$port" E2E_FIXTURE_DIR="$fx/strava" E2E_RATE_HEADERS=1 E2E_LIMIT_HEADER=1000,10000 exec "$mock") > "$fx/mock.log" 2>&1 &
  mpid=$!
  waited=0
  base=""
  while [ -z "$base" ]; do
    bound="$(sed -n 's|^Listening on <http://127\.0\.0\.1:\([0-9][0-9]*\)>.*|\1|p' "$fx/mock.log")"
    if [ -n "$bound" ]; then base="http://127.0.0.1:$bound"; break; fi
    kill -0 "$mpid" 2>/dev/null || fail "the mock ended before it listened"
    [ "$waited" -lt 300 ] || fail "the mock did not listen within 30s"
    sleep 0.1; waited=$((waited + 1))
  done

  # the athlete's own steps: a database, heart-rate zones (so a heart-rate
  # stream judges its hard minutes), set from a maximum and an age through
  # setup where the spec's `zones` gives them, or key by key where its
  # `config` does, an authorization, a sync, the lifting logs, the ratings
  # and an analyze
  run init > /dev/null || fail "stride init failed"
  max_hr="$(jq -r '.zones.max_hr // ""' "$spec_file")"
  age="$(jq -r '.zones.age // ""' "$spec_file")"
  config="$(jq -r '(.config // {}) | to_entries[] | "\(.key) \(.value)"' "$spec_file")"
  if [ -n "$max_hr" ] && [ -n "$age" ] && [ -z "$config" ]; then
    run setup --json max_hr="$max_hr" > "$fx/setup.log" 2>&1 || fail "stride setup max_hr=$max_hr failed"
    run config set age "$age" > /dev/null || fail "stride config set age $age failed"
  elif [ -z "$max_hr" ] && [ -z "$age" ] && [ -n "$config" ]; then
    printf '%s\n' "$config" > "$fx/config.txt"
    while read -r key value; do
      run config set "$key" "$value" > /dev/null || fail "stride config set $key $value failed"
    done < "$fx/config.txt"
  else
    fail "tests/athletes/$s.json sets its zones by neither a maximum and an age (zones) nor key by key (config), or by both"
  fi
  echo fakecode | STRAVA_CLIENT_ID=fake-athletes STRAVA_CLIENT_SECRET=fake-athletes run auth > "$fx/auth.log" 2>&1 || fail "stride auth failed"
  run sync --json > "$fx/sync.json" 2> "$fx/sync.log" || fail "stride sync failed: $(cat "$fx/sync.json")"
  got="$(jq -r '.data | [.stopped, .pending_streams, .pending_routes, .pending_notes] | @tsv' "$fx/sync.json")"
  [ "$got" = "$(printf 'complete\t0\t0\t0')" ] || fail "the sync did not finish its drain: $got"
  if [ -f "$fx/strava/logs.json" ]; then
    run strength import "$fx/strava/logs.json" > "$fx/import.log" 2>&1 || fail "stride strength import failed"
  fi
  if [ -f "$fx/strava/rates.txt" ]; then
    while read -r id rpe; do
      run rate "$id" "$rpe" > /dev/null 2>> "$fx/rate.log" || fail "stride rate $id $rpe failed"
    done < "$fx/strava/rates.txt"
  fi
  run analyze > "$fx/analyze.log" 2>&1 || fail "stride analyze failed"
  # the planned sessions, in the spec's order, each recorded with `stride
  # plan add` and closed as its step says: done with the activity it names,
  # skipped for its reason, or left open. Fields are split on the unit
  # separator, which no spec's text holds, so an empty one keeps its place.
  if [ -f "$fx/strava/plans.json" ]; then
    us="$(printf '\037')"
    jq -r '.[] | [(.day // ""), .intent, .detail, .rationale, .target, .status, .activity, .reason] | join("\u001f")' "$fx/strava/plans.json" > "$fx/plans.txt" ||
      fail "the planned sessions could not be read"
    while IFS="$us" read -r pday intent detail rationale target status act reason; do
      [ -n "$pday" ] || fail "a planned session done with session $act names a session the athlete does not hold"
      if [ -n "$target" ]; then
        said="$(STRIDE_FORMAT=json run plan add "$pday" "$intent" "$detail" "$rationale" "$target" 2>> "$fx/plan.log")" || fail "stride plan add $pday $intent failed: $said"
      else
        said="$(STRIDE_FORMAT=json run plan add "$pday" "$intent" "$detail" "$rationale" 2>> "$fx/plan.log")" || fail "stride plan add $pday $intent failed: $said"
      fi
      sid="$(printf '%s' "$said" | jq -r '.data.id')"
      case "$status" in
        done) run complete "$sid" "$act" > /dev/null 2>> "$fx/plan.log" || fail "stride complete $sid $act failed" ;;
        skipped) run skip "$sid" "$reason" > /dev/null 2>> "$fx/plan.log" || fail "stride skip $sid failed" ;;
      esac
    done < "$fx/plans.txt"
  fi
  # how each sport's sessions were read as working and resting (WorkRest):
  # by which signal, or why not, how many, and their mean share of work
  # where it is told, printed before any check so a build that fails one
  # still shows it
  worked="$(sqlite3 "$db" "SELECT COALESCE(group_concat(line, '; '), 'none') FROM (SELECT COALESCE(CAST(a.sport_type AS TEXT), '?') || ' ' || COALESCE(CAST(m.work_basis AS TEXT), 'unread ' || COALESCE(CAST(m.work_reason AS TEXT), '')) || ' ' || COUNT(*) || CASE WHEN COUNT(m.work_s) > 0 THEN ' at ' || printf('%.1f', AVG(100.0 * m.work_s / NULLIF(m.work_s + m.rest_s, 0))) || '%' ELSE '' END AS line FROM activities a JOIN activity_metrics m ON m.activity_id = a.id GROUP BY a.sport_type, m.work_basis, m.work_reason ORDER BY a.sport_type, m.work_basis, m.work_reason)" 2>/dev/null)" || worked="not stored by the release that analyzed it"
  echo "fake-athletes: $s: work by sport: $worked"
  missed="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(detect_check)")" || fail "the detection check's SQL failed"
  [ -z "$missed" ] || fail "detected work differs from the shape's:
$missed"
  paced="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(pace_check)")" || fail "the pace check's SQL failed"
  [ -z "$paced" ] || fail "stored pace differs from the shape's:
$paced"
  # the phone-runner's spell of easy running holds runs whose 60 days hold
  # no hard run, so the check above holds each of them to no threshold pace,
  # and its hard road runs on a watch without a barometer hold an altitude,
  # so the check above holds a flat course's altitude noise to no climbing
  if [ "$s" = phone-runner ]; then
    roads="(x2.id IN (SELECT id FROM stops_fx) OR x2.id IN (SELECT id FROM streams_fx WHERE json_type(body, '\$.altitude') IS NOT NULL))"
    easy_only="$(sqlite3 "$fx/fixture.sqlite" "SELECT COUNT(*) FROM sess x WHERE x.sport = 'Run' AND x.id IN (SELECT id FROM stops_fx) AND NOT EXISTS (SELECT 1 FROM sess x2 WHERE x2.sport = 'Run' AND $roads AND x2.kind <> 'easy' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days'))")"
    [ "$easy_only" -gt 0 ] || fail "no run stands in 60 days of easy runs alone, so nothing holds a strapless window without evidence to no threshold"
    noisy="$(sqlite3 "$fx/fixture.sqlite" "SELECT COUNT(*) FROM sess WHERE sport = 'Run' AND kind = 'hard' AND id IN (SELECT id FROM streams_fx WHERE json_type(body, '\$.altitude') IS NOT NULL)")"
    [ "$noisy" -gt 0 ] || fail "no hard road run holds an altitude, so nothing holds a flat course's altitude noise to no climbing"
    # its two rated runs score on their ratings, with no threshold pace, and
    # each of the spell's other runs either fills from the median of the
    # runs before it or, with too few, is one doctor counts as unscored for
    # want of a threshold pace
    base_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT v FROM id_base")"
    rated="$(sqlite3 "$db" "SELECT group_concat(m.load_model || '/' || CAST(COALESCE(m.threshold_pace_used, 0) AS INTEGER), ',') FROM activity_metrics m WHERE m.activity_id IN ($((base_id + 1100)), $((base_id + 1105)))")"
    [ "$rated" = "session_rpe/0,session_rpe/0" ] || fail "a rated run with no threshold pace does not score on its rating (load model/threshold: $rated)"
    unrated="$(HOME="$home" STRIDE_FORMAT=json "$cli" doctor 2>/dev/null | jq -r '.data.runs_without_threshold')"
    bare="$(sqlite3 "$db" "SELECT SUM(m.load_model = 'imputed') || '/' || COUNT(*) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_family = 'Run' AND COALESCE(a.distance, 0) > 0 AND COALESCE(m.threshold_pace_used, 0) = 0 AND m.load_model IN ('none', 'imputed')")"
    [ "${bare#*/}" -gt 0 ] && [ "$(( ${bare%/*} + unrated ))" = "${bare#*/}" ] || fail "the runs with no threshold pace and nothing else to score them are not each filled or counted by doctor (filled/all: $bare, doctor counts $unrated)"
    # its virtual and trail runs keep curves of their own, by their sport
    # types, a virtual run at the treadmill setting by its name
    kept="$(HOME="$home" STRIDE_FORMAT=json "$cli" pace-curve 180 VirtualRun | jq -r '[.data.setting, (.data.points | length > 0)] | map(tostring) | join(",")'),$(HOME="$home" STRIDE_FORMAT=json "$cli" pace-curve 180 TrailRun | jq -r '[.data.setting, (.data.points | length > 0)] | map(tostring) | join(",")')"
    [ "$kept" = "treadmill,true,outdoor,true" ] || fail "its virtual and trail runs do not keep curves of their own (setting, points: $kept)"
    # its treadmill runs, with no heart rate and no threshold of their own,
    # score against the road's, labelled, and none is left unscored while the
    # road holds one
    cross="$(sqlite3 "$db" "SELECT SUM(m.load_model = 'rtss_cross_setting') || '/' || SUM(m.load_model = 'none' AND COALESCE(m.pace_cross_used, 0) > 0) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Run' AND a.trainer = 1")"
    case "$cross" in 0/*|*/[1-9]*) fail "its treadmill runs are not scored against the road's threshold where theirs is missing (cross-scored/unscored with one: $cross)" ;; esac
    # its virtual runs are treadmill runs, one population with them
    # (Sports.pace_population), so with no threshold of their own they score
    # against the road's as the treadmill runs do; doctor reads the same
    # populations analyze scores by: the running row is the road runs'
    # threshold, which no virtual run's speed raises, and its trail runs and
    # treadmill runs have rows of their own
    vr="$(sqlite3 "$db" "SELECT SUM(m.load_model = 'rtss_cross_setting') || '/' || SUM(m.load_model = 'none') FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'VirtualRun'")"
    case "$vr" in 0/*|*/[1-9]*) fail "its virtual runs are not scored against the road's threshold with the treadmill runs (cross-scored/unscored: $vr)" ;; esac
    road="$(sqlite3 "$db" "SELECT printf('%.3f', m.threshold_pace_used) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Run' AND a.trainer = 0 AND m.threshold_pace_used > 0 ORDER BY a.start_local DESC LIMIT 1")"
    rows="$(HOME="$home" STRIDE_FORMAT=json "$cli" doctor | jq -r '[.data.thresholds[] | select(.signal == "pace") | "\(.name):\(.value * 1000 | round / 1000)"] | join(",")')"
    [ "$rows" = "running:$(printf '%s' "$road" | sed 's/0*$//'),treadmill running:0,trail running:0" ] || fail "doctor's pace rows are not the populations analyze scores by (rows: $rows; newest road run scored at $road)"
  fi
  # the midblock athlete's history opens mid-training
  # (tests/athletes/midblock.json): its fitness starts seeded, its form is
  # in neither fatigue band, and its fitness over the last 28 days,
  # averaged a week, is not a fast build: no more than 7 a week at its
  # tenth (core Load.fast_build_limit)
  if [ "$s" = midblock ]; then
    started="$(HOME="$home" STRIDE_FORMAT=json "$cli" summary 2>/dev/null | jq -r '[.data.fitness_start.start, .data.form_state, ((.data.ramp_28d_avg * 10 | round) <= 70)] | map(tostring) | join("/")')"
    case "$started" in
      seeded/high_modeled_fatigue/*|seeded/modeled_fatigue_building/*) fail "a history that opens mid-training reads as fatigued (start/form/not a fast build: $started)" ;;
      seeded/*/true) ;;
      *) fail "a history that opens mid-training reads as a start from nothing (start/form/not a fast build: $started)" ;;
    esac
  fi
  # The load model's histories (two-signal, ramp-low, ramp-high, odd-sports
  # and lifter), each held to what stride reports of it.
  #
  # two-signal: every ride and run carries a heart rate and a relative
  # effort beside its power or pace, every third a rating too, and each
  # scores on its power or pace once a hard session has set a threshold,
  # the first two of each sport on their heart rate before one has; a
  # twenty-minute block's heart rate reaches zone 5 only once it has closed
  # on the block's level, so every such session stores less than the block
  # and no more than 90 s less in zone 5. `doctor` reads each other signal's
  # load against the power or pace load of the sessions carrying both, to
  # two places: the heart rate's, the relative effort's and the rating's,
  # rides then runs.
  if [ "$s" = two-signal ]; then
    signals="$(sqlite3 "$db" "SELECT group_concat(r, ', ') FROM (SELECT a.sport_type || ' ' || m.load_model || ' ' || COUNT(*) || '/' || SUM(a.avg_hr IS NOT NULL) || '/' || SUM(COALESCE(a.relative_effort, 0) > 0) || '/' || SUM(r.activity_id IS NOT NULL) AS r FROM activities a JOIN activity_metrics m ON m.activity_id = a.id LEFT JOIN ratings r ON r.activity_id = a.id GROUP BY a.sport_type, m.load_model ORDER BY a.sport_type, m.load_model)")"
    [ "$signals" = "Ride hr_zones 2/2/2/0, Ride power_stream 58/58/58/20, Run hr_zones 2/2/2/1, Run rtss 58/58/58/19" ] || fail "its sessions do not score on their power or pace with a heart rate, a relative effort and, on every third, a rating beside it (sport, load model, sessions/with heart rate/with relative effort/rated: $signals)"
    lag="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; SELECT COUNT(*) || '/' || COALESCE(SUM(m.z5_s < 1200 AND m.z5_s >= 1200 - 90), 0) FROM sess x JOIN h.activity_metrics m ON m.activity_id = x.id + (SELECT v FROM id_base) WHERE x.kind = 'hard' AND x.hard_s = 1200")"
    case "$lag" in 0/*) fail "it holds no twenty-minute block" ;; "${lag#*/}/${lag#*/}") ;; *) fail "a twenty-minute block's zone 5 seconds do not show its heart rate trailing it (blocks/within 90 s under the block: $lag)" ;; esac
    run doctor --json > "$fx/doctor.json" 2> "$fx/doctor.log" || fail "stride doctor --json failed"
    rungs="$(jq -r '[.data.rung_ratios.families[] | "\(.family) \(.sessions): " + ([.rungs[] | "\(.rung) \(.sessions) \(if .known then (.ratio * 100 | round / 100 | tostring) else .reason_code end)"] | join(", "))] | join("; ")' "$fx/doctor.json")"
    [ "$rungs" = "Ride 58: heart_rate 58 1.22, relative_effort 58 1.4, rating 20 1.11; Run 58: heart_rate 58 1.01, relative_effort 58 1.16, rating 19 0.92" ] || fail "doctor does not read each signal's load against power or pace on the sessions carrying both as its sessions give it (family sessions: signal sessions ratio: $rungs)"
  fi
  # Every shape this build analyzed (the older release behind nopower has a
  # weekly_ramp with no ramp_4wk): the four-week average, fitness at the end
  # of each Monday week less fitness 28 days before, over four, computed
  # here over every week of the history. The view's ramp_4wk holds that
  # figure for each week it shows, and holds NULL, unjudged, exactly where the
  # history has no day 28 days before the week's end, so no week is judged
  # whose four weeks begin before the history. A week whose average passes
  # 7 a week (core Load.fast_build_limit), at the tenth it prints, is a
  # fast build (ADR 0031): on ramp-low, beginner, lifter, midblock, gaps
  # and rich no week is.
  fourwk="WITH wk AS (SELECT CAST(ROUND((julianday((SELECT mon FROM week_bounds)) - julianday(date(day, '-6 days', 'weekday 1'))) / 7) AS INTEGER) AS w, date(day, '-6 days', 'weekday 1') AS mon, MAX(day) AS last FROM daily_load GROUP BY 1, 2),
    r AS (SELECT a.w, a.mon, da.ctl - pb.ctl AS ramp, (da.ctl - p4.ctl) / 4.0 AS four, da.ctl AS ctl FROM wk a JOIN daily_load da ON da.day = a.last LEFT JOIN wk b ON b.w = a.w + 1 LEFT JOIN daily_load pb ON pb.day = b.last LEFT JOIN daily_load p4 ON p4.day = date(a.last, '-28 days'))"
  if [ "$s" != nopower ]; then
    fours="$(sqlite3 "$db" "$fourwk SELECT COALESCE((SELECT group_concat(w, ',') FROM (SELECT w FROM r WHERE CAST(ROUND(four * 10) AS INTEGER) > 70 ORDER BY w DESC)), '') || '|'
      || (SELECT COUNT(*) FROM weekly_ramp v LEFT JOIN r ON r.mon = v.wk WHERE NOT ((v.ramp_4wk IS NULL AND r.four IS NULL) OR ABS(v.ramp_4wk - r.four) < 0.001)) || '|'
      || (SELECT COUNT(*) FROM weekly_ramp v WHERE v.ramp_4wk IS NOT NULL AND date(v.wk, '+6 days', '-28 days') < (SELECT MIN(day) FROM daily_load)) || '|'
      || (SELECT COUNT(*) FROM weekly_ramp WHERE ramp_4wk IS NOT NULL)")" || fail "the four-week check's SQL failed"
    flagged="${fours%%|*}" rest="${fours#*|}"
    [ "$rest" = "0|0|${rest##*|}" ] || fail "the weekly_ramp view's four-week average is not the one computed over its history, or judges a week whose four weeks begin before it (weeks that disagree, judged before history, judged: $rest)"
    case "$s" in
      ramp-low|beginner|lifter|midblock|gaps|rich) [ -z "$flagged" ] || fail "a week reads as a fast build (weeks back from the current one: $flagged)" ;;
    esac
  fi
  # ramp-low and ramp-high: the weekly ramp, fitness at the end of a week
  # less fitness at the end of the week before, the view's ramp, and the
  # four-week average above. The high rider's spike week gains more than
  # 7 in the week and averages under 7 over its four, her first two weeks
  # back from the break gain much and average under 7, and her build
  # averages near 8 a week, so the fast build is the week that completes
  # it (week 4) and no other. No week of the low rider's is one, though her
  # build grows her fitness by a larger share of itself each week. Her
  # fitness before the spike is held under 30 (low) or over 45 (high), as
  # the list of shapes says, and the view's row for the spike week to the
  # ramp computed here.
  case "$s" in
    ramp-low|ramp-high)
      ramps="$(sqlite3 "$db" "$fourwk SELECT printf('spike %.1f over the week and %.1f over four, build %.1f to %.1f over the week and %.1f over four, back %.1f and %.1f over the week and %.1f and %.1f over four, fitness %.1f, view %.1f',
          (SELECT ramp FROM r WHERE w = 11), (SELECT four FROM r WHERE w = 11), (SELECT MIN(ramp) FROM r WHERE w BETWEEN 4 AND 7), (SELECT MAX(ramp) FROM r WHERE w BETWEEN 4 AND 7), (SELECT four FROM r WHERE w = 4),
          (SELECT ramp FROM r WHERE w = 28), (SELECT ramp FROM r WHERE w = 27), (SELECT four FROM r WHERE w = 28), (SELECT four FROM r WHERE w = 27), (SELECT ctl FROM r WHERE w = 12),
          (SELECT ramp FROM weekly_ramp WHERE wk = date((SELECT mon FROM week_bounds), '-77 days')))
        || '|' || ((SELECT ramp FROM r WHERE w = 11) > 7) || ((SELECT MIN(ramp) FROM r WHERE w BETWEEN 4 AND 7) > 7) || ((SELECT ramp FROM r WHERE w = 28) > 7)
        || ((SELECT ctl FROM r WHERE w = 12) > 45) || ((SELECT ctl FROM r WHERE w = 12) < 30)
        || (ABS((SELECT ramp FROM r WHERE w = 11) - (SELECT ramp FROM weekly_ramp WHERE wk = date((SELECT mon FROM week_bounds), '-77 days'))) < 0.01)")" || fail "the ramp check's SQL failed"
      # the spike, every build week and the first week back each gain more
      # than 7 in the week, fitness over 45, under 30, the view agrees
      case "$s" in ramp-low) want=000011; wflag="" ;; *) want=111101; wflag=4 ;; esac
      [ "${ramps#*|}" = "$want" ] || fail "its year does not read as stated (${ramps%|*}; spike, build and first week back past 7 in the week, fitness over 45, under 30, view agrees: ${ramps#*|}, want $want)"
      [ "$flagged" = "$wflag" ] || fail "the fast build is not the week that completes the build alone (${ramps%|*}; weeks read as a fast build: ${flagged:-none}, want ${wflag:-none})"
      ;;
  esac
  # odd-sports: each sport scores on the rung its signals allow, its yoga,
  # unrated with heart rate and no rated yoga to scale it, on heart rate
  # alone under `hr_strength`, and those with no signal (the strapless
  # walks, hikes and sails, and the lifts with neither a strap nor a rating
  # nor a log) go unscored, none of them having a measured session of its
  # sport to be filled from. The 28 days' load coverage shares out the
  # scored load alone, so it reads known and whole, and beside it the same
  # block counts the unscored sessions and their hours as the database
  # holds them; `doctor` counts the history's, in all and per family, and
  # its SCORING summary gives them in hours.
  if [ "$s" = odd-sports ]; then
    models="$(sqlite3 "$db" "SELECT group_concat(r, ', ') FROM (SELECT sport_type || ':' || group_concat(load_model, '+') AS r FROM (SELECT DISTINCT a.sport_type, m.load_model FROM activities a JOIN activity_metrics m ON m.activity_id = a.id ORDER BY a.sport_type, m.load_model) GROUP BY sport_type ORDER BY sport_type)")"
    [ "$models" = "AlpineSki:hr_zones, Hike:none, Ride:power_stream, Sail:none, Soccer:hr_zones, Walk:none, WeightTraining:none, Yoga:hr_strength" ] || fail "its sports do not score on the rungs their signals allow (sport:load models: $models)"
    cutoff="$(HOME="$home" STRIDE_FORMAT=json "$cli" summary 2>/dev/null | jq -r '.data.as_of')"
    want_28="$(sqlite3 "$db" "SELECT SUM(CASE WHEN m.load_model = 'none' THEN 1 ELSE 0 END) || ' ' || SUM(CASE WHEN m.load_model = 'none' THEN a.moving_time ELSE 0 END) || ' ' || COUNT(*) || ' ' || SUM(a.moving_time) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.start_local >= date('$cutoff', '-27 days')")"
    read_28="$(HOME="$home" STRIDE_FORMAT=json "$cli" summary 2>/dev/null | jq -r '.data.last_28d | [.load_coverage.known, (.load_coverage.high_pct + .load_coverage.medium_pct + .load_coverage.low_pct), .unscored_sessions, .load_coverage.unscored.sessions, .load_coverage.unscored.moving_time, .load_coverage.sessions, .load_coverage.moving_time] | map(tostring) | join(" ")')"
    [ "$read_28" = "true 100 ${want_28%% *} $want_28" ] || fail "summary's 28 days do not count their unscored sessions and hours beside a whole load coverage (known, coverage, unscored, unscored sessions and seconds, sessions and seconds: $read_28; the database: $want_28)"
    none_all="$(sqlite3 "$db" "SELECT COUNT(*) || ' ' || SUM(a.moving_time) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE m.load_model = 'none'")"
    run doctor --json > "$fx/doctor-coverage.json" 2> "$fx/doctor-coverage.log" || fail "stride doctor failed"
    read_all="$(jq -r '.data | [.coverage.total.unscored.sessions, .coverage.total.unscored.moving_time, ([.coverage.families[].unscored.moving_time] | add), ([.coverage.families[].sessions] | add) == .coverage.total.sessions] | map(tostring) | join(" ")' "$fx/doctor-coverage.json")"
    [ "$read_all" = "$none_all ${none_all#* } true" ] || fail "doctor does not count the history's unscored sessions and hours, in all and per family, as the database holds them (unscored sessions and seconds, the families' unscored seconds, families add up: $read_all; the database: $none_all)"
    said="$(jq -r '.data.areas[] | select(.area == "SCORING") | .summary' "$fx/doctor-coverage.json")"
    case "$said" in *" sessions scored ("*" of "*" h), "*) ;; *) fail "doctor's SCORING summary does not give the scored hours ($said)" ;; esac
  fi
  # lifter: rated lifts score on their ratings and unrated ones on their
  # heart rate scaled by the ratings near them, her runs on their pace, and
  # `summary` gives the lifting a fitness of its own above her running's,
  # the families adding up to her overall fitness.
  if [ "$s" = lifter ]; then
    models="$(sqlite3 "$db" "SELECT group_concat(r, ', ') FROM (SELECT sport_type || ':' || group_concat(load_model, '+') AS r FROM (SELECT DISTINCT a.sport_type, m.load_model FROM activities a JOIN activity_metrics m ON m.activity_id = a.id ORDER BY a.sport_type, m.load_model) GROUP BY sport_type ORDER BY sport_type)")"
    [ "$models" = "Run:rtss, WeightTraining:calibrated_hr+session_rpe" ] || fail "her lifts and runs do not score on the rungs their signals allow (sport:load models: $models)"
    run summary --json > "$fx/summary.json" 2> "$fx/summary.log" || fail "stride summary failed"
    split="$(jq -r '.data | ([(.family_fitness // [])[] | {key: .family, value: .ctl}] | from_entries) as $f | [($f.WeightTraining // 0) > ($f.Run // 0), ($f.Run // 0) > 0, ((([(.family_fitness // [])[].ctl] | add // 0) - .ctl) | fabs) < 0.05] | map(tostring) | join(" ")' "$fx/summary.json")"
    [ "$split" = "true true true" ] || fail "her fitness per sport is not a lifting fitness above a running one, adding up to her overall fitness (lifting > run, run > 0, sum = overall: $split; $(jq -c '[.data.ctl, .data.family_fitness]' "$fx/summary.json"))"
  fi
  # easy-hr: nothing is rated, so her lifts, classes and yoga, each with a
  # chest strap and no rated session of its kind to scale it, score on
  # heart rate alone under `hr_strength`, low confidence, while the
  # elliptical and the stair machine keep a heart-rate rung; `doctor`
  # counts them under that model, and `activity` says under a lift's load
  # that heart rate reads it low.
  if [ "$s" = easy-hr ]; then
    rungs="$(sqlite3 "$db" "SELECT group_concat(r, ', ') FROM (SELECT DISTINCT CASE WHEN a.sport_type IN ('WeightTraining', 'Workout', 'Yoga') THEN 'strength' ELSE 'other' END || ':' || m.load_model AS r FROM activities a JOIN activity_metrics m ON m.activity_id = a.id ORDER BY r)")"
    [ "$rungs" = "other:hr_zones, strength:hr_strength" ] || fail "her unrated sessions with a strap do not score on heart rate alone as lifting and on the heart-rate rung otherwise (kind:load model: $rungs)"
    run doctor --json > "$fx/doctor-hr-strength.json" 2> "$fx/doctor-hr-strength.log" || fail "stride doctor --json failed"
    lifts="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities WHERE sport_type IN ('WeightTraining', 'Workout', 'Yoga')")"
    counted="$(jq -r '[([.data.scored_by[] | select(.model == "hr_strength") | .n] | add // 0), .data.coverage.total.low.sessions] | map(tostring) | join(" ")' "$fx/doctor-hr-strength.json")"
    [ "$counted" = "$lifts $lifts" ] || fail "doctor does not count her $lifts strength sessions under hr_strength at low confidence (hr_strength, low: $counted)"
    lift="$(sqlite3 "$db" "SELECT id FROM activities WHERE sport_type = 'WeightTraining' ORDER BY start_local DESC LIMIT 1")"
    said="$(run activity "$lift" 2>/dev/null)"
    case "$said" in *"read from heart rate alone, which reads strength work low; "*"stride rate $lift <1-10>"*) ;; *) fail "activity $lift does not say its load is heart rate alone on a lift, and what scores it" ;; esac
  fi
  # strength-only: her weekly Workouts carry heart rate and no sets, and
  # every other session of hers is lifting, so as built, with
  # `workout_is_lifting` unset, each Workout counts in the easy, moderate
  # and hard split, with seconds in it, and they are the whole of it. On a
  # copy with the switch on, read at once with no analyze, none counts and
  # the split holds nothing, `summary` saying its 28 days have none and
  # `doctor` naming them read as lifting where it named them in the split;
  # an analyze with the switch on moves no session's load, label or
  # family; and switched off again the split is the one built.
  if [ "$s" = strength-only ]; then
    split_sql="SELECT COUNT(*) || '/' || COALESCE(SUM(ai.polarized), 0) || '/' || COALESCE(SUM(ai.polarized = 1 AND ai.easy_s + ai.moderate_s + ai.hard_s > 0), 0) || '/' || (SELECT COUNT(*) FROM activity_intensity x JOIN activities b ON b.id = x.activity_id WHERE x.polarized = 1 AND b.sport_type <> 'Workout') FROM activities a JOIN activity_intensity ai ON ai.activity_id = a.id WHERE a.sport_type = 'Workout' AND NOT EXISTS (SELECT 1 FROM strength_sets ss WHERE ss.activity_id = a.id)"
    rows_sql="SELECT group_concat(r, ',') FROM (SELECT a.id || ':' || COALESCE(m.load_model, '-') || ':' || printf('%.4f', COALESCE(m.tss, 0)) || ':' || COALESCE(a.sport_family, '-') AS r FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id ORDER BY a.id)"
    built="$(sqlite3 "$db" "$split_sql")"
    nw="${built%%/*}"
    [ "$nw" -gt 0 ] && [ "$built" = "$nw/$nw/$nw/0" ] || fail "her Workouts without sets are not the whole of her split with the switch unset (Workouts/in the split/with seconds in it/other sessions in it: $built)"
    run doctor --json > "$fx/doctor-workouts.json" 2> "$fx/doctor-workouts.log" || fail "stride doctor --json failed"
    told="$(jq -r '[.data.areas[] | select(.area == "SCORING") | .items[] | select(.label == "workouts") | .value] | join(",")' "$fx/doctor-workouts.json")"
    [ "$told" = "$nw in the split" ] || fail "doctor does not name her $nw Workouts without sets as in the split (workouts item: $told)"
    known="$(run summary --json 2>/dev/null | jq -r '.data.last_28d.polarization_known')"
    [ "$known" = true ] || fail "summary's 28 days hold no split from her Workouts with the switch unset (polarization_known: $known)"
    mkdir -p "$fx/lifting/.stride"
    sqlite3 "$db" ".backup '$fx/lifting/.stride/db.sqlite'"
    lifting() { HOME="$fx/lifting" "$cli" "$@"; }
    lifting config set workout_is_lifting on > "$fx/lifting.log" 2>&1 || fail "stride config set workout_is_lifting on failed: $(cat "$fx/lifting.log")"
    on="$(sqlite3 "$fx/lifting/.stride/db.sqlite" "$split_sql")"
    [ "$on" = "$nw/0/0/0" ] || fail "with the switch on her Workouts still count in the split (Workouts/in the split/with seconds in it/other sessions in it: $on)"
    known_on="$(lifting summary --json 2>/dev/null | jq -r '.data.last_28d.polarization_known')"
    [ "$known_on" = false ] || fail "summary's 28 days still hold a split with the switch on (polarization_known: $known_on)"
    told_on="$(lifting doctor --json 2>/dev/null | jq -r '[.data.areas[] | select(.area == "SCORING") | .items[] | select(.label == "workouts") | .value] | join(",")')"
    [ "$told_on" = "$nw read as lifting" ] || fail "doctor does not name her $nw Workouts read as lifting with the switch on (workouts item: $told_on)"
    lifting analyze >> "$fx/lifting.log" 2>&1 || fail "analyze with the switch on failed"
    [ "$(sqlite3 "$fx/lifting/.stride/db.sqlite" "$rows_sql")" = "$(sqlite3 "$db" "$rows_sql")" ] || fail "an analyze with the switch on moved a session's load, label or family"
    lifting config set workout_is_lifting off >> "$fx/lifting.log" 2>&1 || fail "stride config set workout_is_lifting off failed"
    off="$(sqlite3 "$fx/lifting/.stride/db.sqlite" "$split_sql")"
    [ "$off" = "$built" ] || fail "switched off again her split is not the one built ($off, built $built)"
  fi
  misfiled="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(ids_check)")" || fail "the ids check's SQL failed"
  [ -z "$misfiled" ] || fail "stored ids differ from the ids the mock served:
$misfiled"
  if [ "$s" != nopower ]; then
    unstored="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(fields_check)")" || fail "the fields check's SQL failed"
    [ -z "$unstored" ] || fail "stored Strava fields differ from what the mock served:
$unstored"
  else
    asked_old="$(sqlite3 "$db" "SELECT COUNT(*) FROM streams WHERE instr(CAST(raw_json AS TEXT), '\"moving\"') > 0")"
    [ "$asked_old" = 0 ] || fail "$asked_old streams hold a type the release that synced them never asked for"
  fi
  scored="$db"
  if [ "$bin" != "$cli" ]; then
    sped="$(sqlite3 "$db" "SELECT COUNT(*) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_type LIKE '%Ride' AND m.load_model = 'rtss'")"
    [ "$sped" -gt 0 ] || fail "the older release scored no ride on speed, so its speed check would hold nothing"
    mkdir -p "$fx/rescore/.stride"
    sqlite3 "$db" ".backup '$fx/rescore/.stride/db.sqlite'"
    HOME="$fx/rescore" "$cli" analyze > "$fx/rescore.log" 2>&1 || fail "this build's analyze of the older release's database failed"
    scored="$fx/rescore/.stride/db.sqlite"
  fi
  if [ "$s" = strength-only ]; then
    sides="$(sqlite3 "$db" "SELECT COUNT(*) || ' ' || SUM(per_side = 1 AND hold_s = 0) || ' ' || SUM(per_side = 1 AND hold_s > 0) || ' ' || SUM(per_side = 0 AND reps > 12) FROM strength_sets WHERE source = 'peloton'")"
    [ "$sides" = "160 80 40 40" ] || fail "the pasted classes did not store 160 rows (40 classes of four), 80 per-side rep rows, 40 per-side holds and 40 rows past 12 reps (stored: $sides)"
  fi
  if [ "$s" = beginner ]; then
    unlike="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(beginner_check)")" || fail "the beginner check's SQL failed"
    [ -z "$unlike" ] || fail "the beginner differs from her shape:
$unlike"
    # `activity` says why a row of hers has no work share: the signal a row
    # is read by was not recorded
    row_id="$(sqlite3 "$db" "SELECT id FROM activities WHERE sport_type = 'Rowing' ORDER BY start_local LIMIT 1")"
    row_work="$(run activity "$row_id" 2> "$fx/activity-row.log" | grep '^work ' || true)"
    [ "$row_work" = "work   rowing or resting: can't tell - no stroke rate was recorded, nor a distance from an erg's monitor" ] || fail "activity $row_id does not say her row was recorded without the signal a row is read by (work line: '$row_work')"
    # her fitness per sport, as `summary` reports it: her runs (two a week)
    # and her rides (one) each carry a fitness of their own, the riding one
    # smaller than the running one, and every family she trains is inside
    # summary's 90 days, so the families add up to her overall fitness
    run summary --json > "$fx/summary.json" 2> "$fx/summary.log" || fail "stride summary failed"
    split="$(jq -r '.data | ([(.family_fitness // [])[] | {key: .family, value: .ctl}] | from_entries) as $f | [($f.Ride // 0) > 0, ($f.Run // 0) > ($f.Ride // 0), ((([(.family_fitness // [])[].ctl] | add // 0) - .ctl) | fabs) < 0.05] | map(tostring) | join(" ")' "$fx/summary.json")"
    [ "$split" = "true true true" ] || fail "the beginner's fitness per sport is not a riding fitness above zero under a larger running one, adding up to her overall fitness (ride > 0, run > ride, sum = overall: $split; $(jq -c '[.data.ctl, .data.family_fitness]' "$fx/summary.json"))"
    # her progress where she looks: doctor's work-share marker reads her
    # runs, the later half of the window running a larger share of each
    # than the earlier, and running longer without a break
    run doctor --json > "$fx/doctor.json" 2> "$fx/doctor.log" || fail "stride doctor --json failed"
    share="$(jq -r '.data.markers.work_share | [.known, .sport, (.late_pct > .early_pct), (.late_longest_s > .early_longest_s)] | map(tostring) | join(",")' "$fx/doctor.json")"
    [ "$share" = "true,Run,true,true" ] || fail "doctor's work share does not show her runs' progress (known, sport, share grew, longest grew: $share)"
    # with no hard session she has no threshold, so no session of hers scores
    # on power or pace, and doctor reads no other signal against one: too
    # few sessions carry two signals
    rungs="$(jq -r '.data.rung_ratios | [.known, .sessions, (.families | length)] | map(tostring) | join(",")' "$fx/doctor.json")"
    [ "$rungs" = "false,0,0" ] || fail "doctor reads a signal against power or pace for an athlete with no session scored on either (known, sessions, families: $rungs)"
    # her runs' 20-minute bests, read between her Smart recording's samples,
    # are judged by the heart rate held across them, and none is hard: doctor
    # says so, rather than that her pace is unreadable or, with her bests
    # unjudged, deriving a threshold pace from her easy running
    running="$(jq -r '[.data.areas[] | select(.area == "THRESHOLDS") | .items[] | select(.label == "running") | .reason_code] | join(",")' "$fx/doctor.json")"
    [ "$running" = none_hard ] || fail "doctor's running threshold reads '$running', not none_hard (her bests judged, none hard)"
    # and every surface her bests feed says they cover more than their
    # windows: doctor's running row and each point of her pace curve carry
    # the span, and the curve names it in its sentence
    run pace-curve 90 Run --json > "$fx/pace-curve.json" 2> "$fx/pace-curve.log" || fail "stride pace-curve 90 Run --json failed"
    spanned="$(jq -r '[.data.thresholds[] | select(.sport == "Run") | .best_span_s > 1200] | map(tostring) | join(",")' "$fx/doctor.json"),$(jq -r '.data | [(.points | length > 0 and all(.span_s > .dur_s)), (.bests_span_note | startswith("Your recordings have few points"))] | map(tostring) | join(",")' "$fx/pace-curve.json")"
    [ "$spanned" = "true,true,true" ] || fail "her bests' spans are not carried to doctor's running row, the pace curve's points and its sentence: $spanned"
    # the athlete, not each session, decides: a 5 km test on her run 37
    # days ago (1031), early in the window's later half, scores every
    # run after it against a threshold pace, and
    # her line still shows with every later run in it
    mkdir -p "$fx/tested/.stride"
    sqlite3 "$db" ".backup '$fx/tested/.stride/db.sqlite'"
    base_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT v FROM id_base")"
    HOME="$fx/tested" "$cli" mark $((base_id + 1031)) 5k > "$fx/tested.log" 2>&1 || fail "stride mark 5k on run 1031 failed"
    HOME="$fx/tested" "$cli" analyze >> "$fx/tested.log" 2>&1 || fail "analyze after the 5 km test failed"
    after_test="$(sqlite3 "$fx/tested/.stride/db.sqlite" "SELECT COUNT(*) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_type = 'Run' AND a.id > $((base_id + 1031)) AND m.threshold_pace_used > 0")"
    [ "$after_test" -gt 0 ] || fail "the 5 km test scored no later run against a threshold pace"
    untested="$(jq -r '.data.markers.work_share | [.known, .sport, .late_sessions] | map(tostring) | join(",")' "$fx/doctor.json")"
    tested="$(HOME="$fx/tested" STRIDE_FORMAT=json "$cli" doctor | jq -r '.data.markers.work_share | [.known, .sport, .late_sessions] | map(tostring) | join(",")')"
    [ "$tested" = "$untested" ] || fail "her work share changed once a test set her threshold mid-window (known, sport, later runs read: $tested, before the test $untested)"
    # Her runs without a strap: a Couch to 5K window holds run/walks, whose
    # best 20 minutes hold their walks, beside her continuous jogs, and with
    # no heart rate it must still find no hard effort in them, leaving each
    # run/walk out of the comparison (Thresholds.contrast_window), so none
    # of her runs takes a threshold pace
    mkdir -p "$fx/strapless/.stride"
    sqlite3 "$db" ".backup '$fx/strapless/.stride/db.sqlite'"
    sqlite3 "$fx/strapless/.stride/db.sqlite" "UPDATE streams SET raw_json = json_remove(CAST(raw_json AS TEXT), '\$.heartrate') WHERE activity_id IN (SELECT id FROM activities WHERE sport_type = 'Run'); UPDATE activities SET avg_hr = NULL WHERE sport_type = 'Run';" || fail "stripping her runs' heart rate failed"
    HOME="$fx/strapless" "$cli" analyze > "$fx/strapless.log" 2>&1 || fail "analyze of her runs without heart rate failed"
    strapless="$(sqlite3 "$fx/strapless/.stride/db.sqlite" "SELECT COUNT(*) || '/' || SUM(COALESCE(m.threshold_pace_used, 0) > 0) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE a.sport_type = 'Run' AND m.best_20min_z4_s IS NULL")"
    case "$strapless" in
      0/*|*/[1-9]*) fail "without heart rate her easy runs set a threshold pace (runs unjudged/with a threshold: $strapless)" ;;
    esac
  fi
  if [ "$s" = indoor-runner ]; then
    unlike="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(beginner_check)")" || fail "the beginner check's SQL failed"
    [ -z "$unlike" ] || fail "the indoor runner differs from the beginner's shape she shares:
$unlike"
    # her road curve over her last four weeks, all on the treadmill, holds
    # no best and says where her runs went, naming the curve that draws them
    run pace-curve 28 Run --json > "$fx/pace-road.json" 2> "$fx/pace-road.log" || fail "stride pace-curve 28 Run --json failed"
    road="$(jq -r '.data | [.setting, (.points | length), .other_setting_sessions, (.split_note | test("on a treadmill") and test("stride pace-curve 28 Run treadmill"))] | map(tostring) | join(",")' "$fx/pace-road.json")"
    [ "$road" = "outdoor,0,8,true" ] || fail "her road curve over four weeks on the treadmill does not name the treadmill runs (place, points, across the split, named: $road)"
    # her treadmill curve holds her treadmill runs' bests, read between her
    # Smart recording's samples as her road runs' are, its efficiency and
    # its threshold reason her treadmill runs' alone: two weeks of them
    # against the two before, and none of them hard
    run pace-curve 14 Run treadmill --json > "$fx/pace-tread.json" 2> "$fx/pace-tread.log" || fail "stride pace-curve 14 Run treadmill --json failed"
    tread="$(jq -r '.data | [.sport, .setting, (.points | length > 0 and all(.span_s > .dur_s)), (.bests_span_note | startswith("Your recordings have few points")), .efficiency.known, .efficiency.setting, .threshold_reason_code] | map(tostring) | join(",")' "$fx/pace-tread.json")"
    [ "$tread" = "Run,treadmill,true,true,true,indoor,none_hard" ] || fail "her treadmill curve is not her treadmill runs' (sport, setting, spans read between samples, sentence, efficiency known, its place, threshold reason: $tread)"
    # her road curve over 90 days is her road runs' alone: its 20 minutes
    # are the fastest a road run of hers stored in that window
    run pace-curve 90 Run --json > "$fx/pace-road90.json" 2> "$fx/pace-road90.log" || fail "stride pace-curve 90 Run --json failed"
    shown="$(jq -r '[.data.points[] | select(.dur_s == 1200) | .speed * 1000 | round] | map(tostring) | join(",")' "$fx/pace-road90.json")"
    stored="$(sqlite3 "$db" "SELECT CAST(ROUND(MAX(m.best_20min_speed) * 1000) AS INTEGER) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Run' AND a.trainer = 0 AND a.start_local >= date('now', '-90 days')")"
    [ "$shown" = "$stored" ] || fail "her 90-day road curve's 20 minutes ($shown mm/s) are not her road runs' fastest ($stored mm/s)"
    # doctor gives her treadmill runs a threshold row of their own, judged
    # by her heart rate and none hard, beside running's
    run doctor --json > "$fx/doctor.json" 2> "$fx/doctor.log" || fail "stride doctor --json failed"
    rows="$(jq -r '[.data.areas[] | select(.area == "THRESHOLDS") | .items[] | select(.label == "running" or .label == "treadmill running") | "\(.label):\(.reason_code)"] | join(",")' "$fx/doctor.json")"
    [ "$rows" = "running:none_hard,treadmill running:none_hard" ] || fail "doctor's running rows read '$rows', not running and treadmill running, each none_hard"
  fi
  # The work share reads sessions of working and resting with no threshold
  # in force: the beginner's run/walks above, and the easy swimmer's swims,
  # her repeats at the wall a larger share of each swim in the later half of
  # the window than the earlier as her sets grow. Every other shape trains
  # without rests, or against a threshold, and its doctor shows none; the
  # walker's walks are read and say so, trained without rests, her stops at
  # lights too short a part of each walk to measure.
  run doctor --json > "$fx/doctor.json" 2> "$fx/doctor.log" || fail "stride doctor --json failed"
  case "$s" in
    beginner) ;;
    walker)
      share="$(jq -r '.data.markers.work_share | [.known, .reason_code, .sport] | map(tostring) | join(",")' "$fx/doctor.json")"
      [ "$share" = "false,no_rests,Walk" ] || fail "doctor's work share does not read her walks and find them trained without rests (known, reason, sport: $share)" ;;
    indoor-runner)
      # her outdoor runs' work share, read apart from her treadmill runs'
      share="$(jq -r '.data.markers.work_share | [.known, .sport, .setting] | map(tostring) | join(",")' "$fx/doctor.json")"
      [ "$share" = "true,Run," ] || fail "doctor's work share does not read her outdoor runs apart from her treadmill runs (known, sport, place: $share)" ;;
    easy-swimmer)
      share="$(jq -r '.data.markers.work_share | [.known, .sport, (.late_pct > .early_pct)] | map(tostring) | join(",")' "$fx/doctor.json")"
      [ "$share" = "true,Swim,true" ] || fail "doctor's work share does not show her swims' progress (known, sport, share grew: $share)" ;;
    *)
      shown="$(jq -r '.data.markers.work_share.known // false' "$fx/doctor.json")"
      [ "$shown" = false ] || fail "doctor shows a work share for an athlete who trains without rests or against a threshold: $(jq -c '.data.markers.work_share' "$fx/doctor.json")" ;;
  esac
  # Fitness and fatigue by sport add up to the totals on every shape. Each
  # family is the combined recurrence walked over its own load, and a
  # surface lists only the families with load in its span, so what it leaves
  # out is carried by the remainder, `earlier_sports`. `summary`, and every
  # day `load` returns at window lengths from one day to the whole history,
  # give families and remainder summing to the combined fitness and fatigue
  # within 1e-6 before rounding, a remainder not known holding zero. No
  # family and no remainder carries a form of its own, and no screen writes
  # one: form is read only from the totals (ADR 0030). The screens split by
  # sport where two families are listed, and say nothing of a split where
  # the athlete's history holds one family. Read over the database this
  # build scored (`scored`), so the shape an older release built is held to
  # it on the copy this build rescored.
  split_run() { HOME="$(dirname "$(dirname "$scored")")" STRIDE_API_BASE="$base" "$cli" "$@" 2> "$fx/split.log"; }
  split_jq='def gap(a; b): (a - b) as $d | (if $d < 0 then -$d else $d end) >= 0.000001;
    def rest: (.earlier_sports // {known: false, ctl: 0, atl: 0});
    def form_keys: [.[] | keys[] | select(test("tsb|form"))] | length;'
  split_run summary --json > "$fx/split-summary.json" || fail "this build's stride summary --json failed"
  summed="$(jq -r "$split_jq"' .data | rest as $e | [
      gap(([.family_fitness[].ctl] | add // 0) + $e.ctl; .ctl),
      gap(([.family_fitness[] | .atl // 0] | add // 0) + $e.atl; .atl),
      (($e.known | not) and ($e.ctl != 0 or $e.atl != 0)),
      (([.family_fitness[]] + [rest]) | form_keys > 0)
    ] | map(tostring) | join(",")' "$fx/split-summary.json")"
  [ "$summed" = "false,false,false,false" ] || fail "summary's fitness and fatigue by sport and the earlier sports do not sum to the totals within 1e-6, or carry a form (fitness off, fatigue off, an unknown remainder holding load, a form key: $summed): $(jq -c '.data | {ctl, atl, family_fitness, earlier_sports}' "$fx/split-summary.json")"
  fams="$(jq -r '.data.family_fitness | length' "$fx/split-summary.json")"
  ever="$(sqlite3 "$scored" "SELECT COUNT(DISTINCT COALESCE(a.sport_family, a.sport_type, '')) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE m.tss > 0")"
  split_run summary > "$fx/split-summary.txt" || fail "this build's stride summary failed"
  formed="$(grep 'by sport' "$fx/split-summary.txt" | grep -ci 'form' || true)"
  [ "$formed" = 0 ] || fail "summary's screen writes a form by sport: $(grep 'by sport' "$fx/split-summary.txt")"
  if [ "$fams" -ge 2 ]; then
    [ "$(grep -c '^  fitness by sport: ' "$fx/split-summary.txt" || true)/$(grep -c '^  fatigue by sport: ' "$fx/split-summary.txt" || true)" = 1/1 ] || fail "summary lists $fams families and its screen does not write fitness and fatigue by sport: $(grep 'by sport' "$fx/split-summary.txt")"
  elif [ "$ever" -le 1 ]; then
    [ "$(grep -c '^  fatigue by sport: ' "$fx/split-summary.txt" || true)" = 0 ] || fail "an athlete of one sport sees a split of fatigue by sport: $(grep 'by sport' "$fx/split-summary.txt")"
  fi
  for days in 1 2 7 14 15 28 90 365 36500; do
    split_run load "$days" --json > "$fx/split-load.json" || fail "this build's stride load $days --json failed"
    off="$(jq -r "$split_jq"' [.data[] | . as $r | rest as $e
        | select(gap(([$r.families[].ctl] | add // 0) + $e.ctl; $r.ctl) or gap(([$r.families[].atl] | add // 0) + $e.atl; $r.atl)
            or (($e.known | not) and ($e.ctl != 0 or $e.atl != 0)) or (($r.families + [rest]) | form_keys > 0))
        | .day] | "\(length) \(first // "")"' "$fx/split-load.json")"
    [ "${off%% *}" = 0 ] || fail "load $days: on ${off%% *} days, the first ${off#* }, the families and the earlier sports do not sum to the day's fitness and fatigue within 1e-6, or carry a form: $(jq -c --arg d "${off#* }" '.data[] | select(.day == $d) | {ctl, atl, families, earlier_sports}' "$fx/split-load.json")"
  done
  for days in 7 90; do
    split_run load "$days" > "$fx/split-load.txt" || fail "this build's stride load $days failed"
    formed="$(grep 'by sport' "$fx/split-load.txt" | grep -ci 'form' || true)"
    [ "$formed" = 0 ] || fail "load $days's screen writes a form by sport: $(grep 'by sport' "$fx/split-load.txt")"
    if [ "$ever" -le 1 ]; then
      [ "$(grep -c 'by sport: ' "$fx/split-load.txt" || true)" = 0 ] || fail "load $days shows an athlete of one sport a split by sport: $(grep 'by sport' "$fx/split-load.txt")"
    fi
  done
  # Only the easy swimmer records a session too sparse for a best, her
  # three lake swims: the beginner's Smart recording samples under 30 s
  # apart, and a pool swim's stream, which steps by a length, is never
  # counted as sparse, her own pool swims' lengths more than 30 s apart
  # included. Doctor counts the lake swims and names them as why her open
  # water swimming has no critical swim speed, her pool row stating its own
  # reason, and `activity` says so on each of them and on none of her pool
  # swims. Read by this build's doctor over
  # the database it scored (`scored`), so the shape an older release
  # built is held to it too, on the copy this build rescored.
  HOME="$(dirname "$(dirname "$scored")")" STRIDE_API_BASE="$base" "$cli" doctor --json > "$fx/doctor-now.json" 2> "$fx/doctor-now.log" || fail "this build's stride doctor --json failed"
  sparse="$(jq -r '[.data.thresholds[] | .too_sparse] | add // 0' "$fx/doctor-now.json")"
  if [ "$s" = easy-swimmer ]; then
    named="$sparse,$(jq -r '[.data.thresholds[] | select(.sport == "Swim") | "\(.setting):\(.reason_code)"] | join(",")' "$fx/doctor-now.json")"
    [ "$named" = "3,pool:no_hard_400,open water:too_sparse" ] || fail "doctor does not count her three lake swims too sparse and name it for swimming (count, reason: $named): $(jq -c '[.data.thresholds[] | {sport, too_sparse, reason_code}]' "$fx/doctor-now.json")"
    base_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT v FROM id_base")"
    told=""
    for id in $(sqlite3 "$fx/fixture.sqlite" "SELECT id FROM lake_fx UNION ALL SELECT id FROM pool_fx ORDER BY id"); do
      told="$told$(HOME="$(dirname "$(dirname "$scored")")" STRIDE_FORMAT=json "$cli" activity $((base_id + id)) 2>/dev/null | jq -r '.data.pace_bests.reason_code'),"
    done
    want="$(sqlite3 "$fx/fixture.sqlite" "SELECT group_concat(r, ',') || ',' FROM (SELECT CASE WHEN id IN (SELECT id FROM lake_fx) THEN 'too_sparse' ELSE '' END AS r FROM (SELECT id FROM lake_fx UNION ALL SELECT id FROM pool_fx) ORDER BY id)")"
    [ "$told" = "$want" ] || fail "activity's pace bests name too_sparse on other swims than her lake swims (by id: $told, want $want)"
  else
    [ "$sparse" = 0 ] || fail "doctor counts $sparse sessions too sparse for a best: $(jq -c '[.data.thresholds[] | {sport, too_sparse}]' "$fx/doctor-now.json")"
  fi
  if [ "$s" = swimmer ] || [ "$s" = easy-swimmer ]; then
    unswum="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(swim_check)")" || fail "the swim check's SQL failed"
    [ -z "$unswum" ] || fail "the swims differ from their shape:
$unswum"
    unlapped="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(lap_check)")" || fail "the lap check's SQL failed"
    [ -z "$unlapped" ] || fail "the swims' laps are not what the engine read:
$unlapped"
    # the laps as the mock answers them, which sync stores as sent,
    # under the activity's served id, and each lap naming that activity
    for id in $(sqlite3 "$fx/fixture.sqlite" "SELECT id + (SELECT v FROM id_base) FROM laps_fx"); do
      served="$(curl -s "$base/api/v3/activities/$id/laps" | jq -cS .)" || fail "the mock's laps for $id are not JSON"
      [ "$served" = "$(jq -cS . "$fx/strava/laps/$id.json")" ] || fail "the mock served laps for $id that differ from the shape's"
      strays="$(sqlite3 :memory: "SELECT COUNT(*) FROM json_each(readfile('$fx/strava/laps/$id.json')) WHERE json_extract(value, '\$.activity.id') IS NOT $id")"
      [ "$strays" = 0 ] || fail "$strays laps served for $id name another activity"
    done
  fi
  if [ "$s" = swimmer ]; then
    uncss="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(css_check)")" || fail "the css check's SQL failed"
    [ -z "$uncss" ] || fail "the swims' threshold is not the critical swim speed their laps hold:
$uncss"
    # a best read inside a longer lap keeps the lap's average and says how
    # long the lap covers: the monthly 1,500 swum straight on from its
    # warm-up is one lap, which holds her 10- and 20-minute bests, and the
    # pace curve's points, its sentence and its screen give that lap's
    # time, while a best covering its own duration goes unnamed
    long_s="$(sqlite3 "$fx/fixture.sqlite" "SELECT MAX(l.te - l.ts) FROM pool_lap l JOIN pool_fx p ON p.id = l.id WHERE p.plan = 'tempo' AND l.dist > 0 AND p.day >= date('now', '-90 days')")"
    long_t="$(printf '%d:%02d' $((long_s / 60)) $((long_s % 60)))"
    run pace-curve 90 Swim --json > "$fx/pace-swim.json" 2> "$fx/pace-swim.log" || fail "stride pace-curve 90 Swim --json failed"
    run pace-curve 90 Swim > "$fx/pace-swim.txt" 2> "$fx/pace-swim-screen.log" || fail "stride pace-curve 90 Swim failed"
    lapped="$(jq -r --argjson s "$long_s" --arg t "$long_t" '.data | [([.points[] | select(.dur_s == 600 or .dur_s == 1200) | .span_s == $s] | length == 2 and all), (.bests_span_note | (capture("Swims record only each lap'"'"'s average, so (these bests are|this best is) measured over (?<s>[^.]*?) of moving time") | .s | gsub(" and "; ", ") | split(", ")) | index($t) != null), ([.points[] | select(.span_s == .dur_s) | "\(.dur_s / 60)"] as $own | (.bests_span_note | capture("rather than exactly (?<m>[^.]*) minute").m | gsub(" and "; ", ") | split(", ")) as $n | all($own[]; . as $b | $n | index($b) == null))] | map(tostring) | join(",")' "$fx/pace-swim.json"),$(grep -c "measured over .*$long_t" "$fx/pace-swim.txt" || true)"
    [ "$lapped" = "true,true,true,1" ] || fail "her bests inside the $long_t lap do not say they cover it in pace-curve's points, sentence and screen ($lapped): $(jq -c '.data | {points, bests_span_note}' "$fx/pace-swim.json")"
  fi
  # Each sport the work reader reads by its GPS distance alone: the
  # swimmer's open-water swims, swimming throughout, and `activity` saying
  # so; the easy swimmer's lake swims, whose samples 150 s apart are past
  # any bridge, unread and `activity` saying why; the walker's walks and
  # hikes, moving against stopped, and `activity` naming each one's
  # walking or hiking.
  case "$s" in
    swimmer)
      unworked="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(open_water_work_check)")" || fail "the open-water work check's SQL failed"
      [ -z "$unworked" ] || fail "an open-water swim is not read as its swimming:
$unworked"
      ow_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT MIN(id) + (SELECT v FROM id_base) FROM ow_fx")"
      ow_work="$(run activity "$ow_id" 2> "$fx/activity-ow.log" | grep '^work ' || true)"
      case "$ow_work" in "work   100% swimming ("*) ;; *) fail "activity $ow_id does not show its open-water swim as all swimming (work line: '$ow_work')" ;; esac
      ;;
    easy-swimmer)
      base_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT v FROM id_base")"
      unread="$(sqlite3 "$db" "SELECT COUNT(*) FROM activity_metrics WHERE activity_id IN ($((base_id + 2000)), $((base_id + 2001)), $((base_id + 2002))) AND work_basis IS NULL AND work_reason = 'too_sparse'")"
      [ "$unread" = 3 ] || fail "$unread of her three lake swims store no work share for being too sparse"
      lake_work="$(run activity $((base_id + 2000)) 2> "$fx/activity-lake.log" | grep '^work ' || true)"
      [ "$lake_work" = "work   swimming or resting: can't tell - the recording's points are too far apart to read" ] || fail "activity $((base_id + 2000)) does not say her lake swim is too sparse to read (work line: '$lake_work')"
      ;;
    walker)
      unworked="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(walk_work_check)")" || fail "the walk work check's SQL failed"
      [ -z "$unworked" ] || fail "a walk or a hike is not read as moving against stopped:
$unworked"
      for kind in Walk Hike; do
        k_id="$(sqlite3 "$db" "SELECT id FROM activities WHERE sport_type = '$kind' ORDER BY start_local LIMIT 1")"
        k_work="$(run activity "$k_id" 2> "$fx/activity-$kind.log" | grep '^work ' || true)"
        verb="walking"; [ "$kind" = Hike ] && verb="hiking"
        case "$k_work" in "work   "[0-9]*"% "*"$verb ("*" · longest continuous "*" · pace "*) ;; *) fail "activity $k_id does not show its share $verb, longest continuous stretch and pace (work line: '$k_work')" ;; esac
      done
      ;;
  esac
  # the three who never train hard: each is held to easy_check with its
  # strap, and each must hold the sessions its paragraph says, so the check
  # reads them
  strap=strapped
  case "$s" in
    easy-swimmer) held="SELECT (SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim' AND avg_hr IS NOT NULL) > 0 AND (SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim' AND avg_hr IS NULL) > 0" ;;
    walker) held="SELECT (SELECT COUNT(DISTINCT sport_type) FROM activities WHERE sport_type IN ('Walk', 'Hike') AND avg_hr IS NOT NULL) = 2 AND (SELECT COUNT(DISTINCT sport_type) FROM activities WHERE sport_type IN ('Walk', 'Hike') AND avg_hr IS NULL) = 2 AND (SELECT COUNT(*) FROM routes WHERE json_type(CAST(raw_json AS TEXT), '\$.latlng') IS NOT NULL) > 0" ;;
    easy-hr) held="SELECT (SELECT COUNT(*) FROM activities WHERE avg_hr IS NULL OR COALESCE(distance, 0) > 0 OR avg_watts IS NOT NULL) = 0 AND (SELECT COUNT(DISTINCT sport_type) FROM activities) = 5" ;;
    *) held="" ;;
  esac
  # an athlete drawn from a seed whose every sport is never trained hard is
  # held to easy_check too, with or without a strap: her draws decide whether
  # she wears one, and without one her bests derive unjudged thresholds,
  # which random_invariants holds every surface to labelling
  if [ -n "$spec_seed" ] && [ "$(jq -r '[.grid[]?.level] | length > 0 and all(. == "never-hard")' "$spec_file")" = true ]; then
    held="SELECT 1"
    strap=""
  fi
  if [ -n "$held" ]; then
    [ "$(sqlite3 "$db" "$held")" = 1 ] || fail "the shape does not hold the sessions its paragraph says ($held)"
    hard="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(easy_check "$strap")")" || fail "the easy check's SQL failed"
    [ -z "$hard" ] || fail "an athlete who never trains hard reads as one who does:
$hard"
  fi
  # the rich shape's swims are steady, with no laps, rating or relative
  # effort: those with heart rate hold it in easy zones, so none shows a
  # hard effort (ADR 0024), none stores a 400 m or 200 m effort and no
  # critical swim speed derives. Those with heart rate score on it; those
  # without fill from the median of the swims before them (fill_check
  # holds the load) or, with too few, are unscored, and doctor and activity
  # say which and what scores one from the swim itself
  if [ "$s" = rich ]; then
    swims="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim'")"
    bare="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim' AND avg_hr IS NULL")"
    [ "$bare" -gt 0 ] && [ "$bare" -lt "$swims" ] || fail "the shape holds $bare of $swims swims without heart rate, so its steady-swim check would not hold both kinds"
    off="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Swim' AND (m.best_400m_s IS NOT NULL OR m.best_200m_s IS NOT NULL OR COALESCE(m.threshold_pace_used, 0) > 0 OR (a.avg_hr IS NOT NULL AND m.load_model NOT LIKE 'hr%') OR (a.avg_hr IS NULL AND m.load_model NOT IN ('none', 'imputed')))")"
    [ "$off" = 0 ] || fail "$off steady swims store an effort, carry a threshold pace or score on something but their heart rate, the median or nothing"
    open="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Swim' AND a.avg_hr IS NULL AND m.load_model = 'none'")"
    named="$(HOME="$home" STRIDE_FORMAT=json "$cli" doctor 2>/dev/null | jq -r '.data.swims_without_css')"
    [ "$named" = "$open" ] || fail "doctor names $named swims unscored for want of a threshold pace, of $open steady swims without heart rate left unscored"
    # the latest of them names the css test beside its load: an estimate
    # when it filled, else why it is unscored
    one="$(sqlite3 "$db" "SELECT a.id || ' ' || m.load_model FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.sport_type = 'Swim' AND a.avg_hr IS NULL ORDER BY a.start_local DESC LIMIT 1")"
    said="$(HOME="$home" "$cli" activity "${one% *}" 2>/dev/null)"
    case "${one#* }:$said" in imputed:*"estimated: "*"stride mark ${one% *} css"*|none:*"no threshold pace"*"stride mark ${one% *} css"*) ;; *) fail "activity ${one% *} (${one#* }) does not say whether its load is an estimate or why it is unscored, with the css test" ;; esac
  fi
  if [ "$s" = phone-runner ]; then
    afoot="$(sqlite3 "$db" "SELECT group_concat(sport_type, ' ') FROM (SELECT DISTINCT a.sport_type FROM activities a JOIN streams st ON st.activity_id = a.id WHERE a.sport_type IN ('Walk', 'Hike', 'AlpineSki') AND a.avg_hr IS NULL AND json_extract(st.raw_json, '\$.distance.data') IS NOT NULL ORDER BY a.sport_type)")"
    [ "$afoot" = "AlpineSki Hike Walk" ] || fail "the shape holds no walk, hike and ski day with a distance stream and no heart rate (has: $afoot), so its speed check would hold nothing"
    filled="$(sqlite3 "$db" "SELECT group_concat(sport_type, ' ') FROM (SELECT DISTINCT a.sport_type FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE m.load_model = 'imputed' AND a.sport_type IN ('Walk', 'Hike', 'AlpineSki') ORDER BY a.sport_type)")"
    [ "$filled" = "AlpineSki Hike Walk" ] || fail "the shape fills no walk, hike and ski day from the median (has: $filled), so its fill check would hold nothing"
  fi
  if [ "$s" = strength-only ]; then
    lifts="$(sqlite3 "$db" "SELECT group_concat(load_model, ' ') FROM (SELECT DISTINCT load_model FROM activity_metrics ORDER BY load_model)")"
    [ "$lifts" = "calibrated_hr imputed session_rpe" ] || fail "the shape does not hold rated lifts, calibrated unrated lifts and lifts with neither (has: $lifts), so its calibration check would hold too little"
    powered="$(sqlite3 "$db" "SELECT group_concat(load_model, ' ') FROM (SELECT DISTINCT load_model FROM activity_metrics WHERE np_source IS NOT NULL ORDER BY load_model)")"
    [ "$powered" = "calibrated_hr session_rpe" ] || fail "the shape does not hold rated and calibrated lifts with a power number and no FTP (has: $powered), so its calibration check would not cover them"
  fi
  offspeed="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(speed_check)")" || fail "the speed check's SQL failed"
  [ -z "$offspeed" ] || fail "a session that is not a run, a row or a swim is scored on speed:
$offspeed"
  misfilled="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(fill_check)")" || fail "the fill check's SQL failed"
  [ -z "$misfilled" ] || fail "a session with nothing to read is not filled from the median as the rule says:
$misfilled"
  case "$s" in
    phone-runner|indoor-runner) held="SELECT COUNT(*) FROM activities WHERE sport_type = 'Run' AND trainer = 1" ;;
    rower) held="SELECT MIN((SELECT COUNT(*) FROM activities WHERE sport_type = 'Rowing' AND trainer = 0), (SELECT COUNT(*) FROM activities WHERE sport_type = 'Rowing' AND trainer IS NULL))" ;;
    rich) held="SELECT MIN((SELECT COUNT(*) FROM activities WHERE sport_type = 'Ride' AND trainer = 1), (SELECT COUNT(*) FROM activities WHERE sport_type = 'Run' AND trainer = 1), (SELECT COUNT(*) FROM activities WHERE sport_type = 'Run' AND trainer IS NULL))" ;;
    *) held="" ;;
  esac
  if [ -n "$held" ]; then
    n_held="$(sqlite3 "$db" "$held")"
    [ "$n_held" -gt 0 ] || fail "the shape lacks the treadmill runs, rows on the water, indoor rides or unflagged sessions its indoor check reads"
  fi
  misplaced="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(indoor_check)")" || fail "the indoor check's SQL failed"
  [ -z "$misplaced" ] || fail "a session is scored against the rule for where it was recorded:
$misplaced"
  miscalibrated="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(calibration_check)")" || fail "the calibration check's SQL failed"
  [ -z "$miscalibrated" ] || fail "a strength session is not scored by its rating or its calibrated heart rate as the rule says:
$miscalibrated"
  misrated="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(strava_rating_check)")" || fail "the Strava rating check's SQL failed"
  [ -z "$misrated" ] || fail "a session rated on Strava's save screen is not scored by the rating the rule says:
$misrated"
  if [ "$s" = walker ]; then
    kinds="$(sqlite3 "$scored" "SELECT (SELECT COUNT(*) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE m.load_model = 'strava_rpe' AND a.avg_hr IS NULL) > 0 AND (SELECT COUNT(*) FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE m.load_model = 'strava_rpe' AND a.avg_hr IS NOT NULL) > 0 AND (SELECT COUNT(*) FROM activity_metrics m JOIN activity_details d ON d.activity_id = m.activity_id WHERE d.perceived_exertion IS NOT NULL AND m.load_model IN ('hr_zones', 'hr_avg')) > 0")"
    [ "$kinds" = 1 ] || fail "the walker lacks a Strava-rated walk without heart rate, one that asks over its heart rate, or one that does not ask"
  fi
  if [ "$s" = rower ]; then
    ergs="$(sqlite3 "$db" "SELECT COUNT(*) FROM activity_metrics WHERE load_model = 'erg_pace'")"
    [ "$ergs" -gt 0 ] || fail "the shape holds no erg row scored from its distance alone, so its erg check would hold nothing"
  fi
  misrowed="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$scored' AS h; $(erg_check)")" || fail "the erg check's SQL failed"
  [ -z "$misrowed" ] || fail "an erg row is not scored as the Concept2 watts its pace restates:
$misrowed"
  # curve_check: a trained shape's fit stands on its hard blocks, with a W'
  # within half of wprime_s either way as seconds of its 20-minute best (its
  # bests come from sessions at different threshold powers, so the fit is
  # near the built W' rather than on it): rich's rides, and the rower's rows
  # under the rowing zones it sets. The beginner, who never rides hard, and
  # gaps, whose rides carry power with no heart rate and no marked test,
  # have none and are told why.
  case "$s" in
    rich) want="fitted" fam=Ride ;;
    rower) want="fitted" fam=Rowing ;;
    beginner|indoor-runner|gaps) want="no_hard_effort" fam=Ride ;;
    *) want="" fam="" ;;
  esac
  if [ -n "$want" ]; then
    fit="$(HOME="$home" "$cli" power-curve 90 "$fam" --json | jq -r --argjson k "$(sqlite3 "$fx/fixture.sqlite" 'SELECT s FROM wprime_fx')" '.data | if .fit_known then ((.w_prime / ([.points[] | select(.dur_s == 1200) | .watts][0])) as $s | if ($s >= $k / 2 and $s <= $k * 3 / 2) then "fitted" else "fitted with a W'"'"' of \($s | round) s of the 20-minute best" end) else .fit_status end')"
    [ "$fit" = "$want" ] || fail "the $fam fit is '$fit', not '$want'"
  fi
  if [ "$s" = rich ]; then
    sized="$fx/sized"
    mkdir -p "$sized/.stride"
    sqlite3 "$db" ".backup '$sized/.stride/db.sqlite'"
    sqlite3 -bail "$sized/.stride/db.sqlite" "$(doubled_sql "$sized/.stride/db.sqlite")" || fail "the doubled history's SQL failed"
    n_sized="$(sqlite3 "$sized/.stride/db.sqlite" "SELECT COUNT(*) FROM activities")"
    [ "$n_sized" -eq $((2 * $(sqlite3 "$db" "SELECT COUNT(*) FROM activities"))) ] || fail "the doubled history holds $n_sized activities, not twice the shape's"
    t0="$(date +%s)"
    HOME="$sized" "$cli" doctor --json > "$fx/doctor-sized.json" 2> "$fx/doctor-sized.log" || fail "stride doctor on the doubled history failed"
    took=$(($(date +%s) - t0))
    [ "$took" -le "$doctor_bound_s" ] || fail "stride doctor took ${took}s on $n_sized activities, past its bound of ${doctor_bound_s}s"
  fi
  # an athlete drawn from a seed, held to the engine's invariants
  # (random_invariants)
  if [ -n "$spec_seed" ]; then
    breached="$(random_invariants)" || fail "the invariants did not run through: $breached"
    [ -z "$breached" ] || fail "an athlete drawn from seed $spec_seed breaks the engine's invariants:
$breached"
    echo "fake-athletes: $s: seed $spec_seed holds every invariant, over $(wc -l < "$fx/forms.tsv" | tr -d " ") payloads"
  fi
  # the told efforts, each on a copy of the home, while the mock still serves
  # the sync one of them runs
  told_stories
  kill "$mpid" 2>/dev/null || true
  wait "$mpid" 2>/dev/null || true
  mpid=""

  # the mock's token and the app's credentials go; the sync's time stays,
  # so a window opened now runs no sync of its own
  sqlite3 "$db" "DELETE FROM config WHERE key IN ('strava_access_token', 'strava_refresh_token', 'strava_expires_at', 'strava_client_id', 'strava_client_secret'); INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', CAST(strftime('%s', 'now') AS TEXT));"
  n="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities")"
  v="$(sqlite3 "$db" "PRAGMA user_version")"
  t="$(sqlite3 "$db" "SELECT COALESCE(group_concat(fam || ' ' || kind || ' ' || n, ', '), 'none') FROM (SELECT fam, kind, COUNT(*) AS n FROM monthly_threshold GROUP BY fam, kind ORDER BY fam, kind)")"
  if [ "$s" = nopower ] && [ "$v" -ge "$current" ]; then fail "--old left schema $v, not one older than this build's $current"; fi
  # the sessions this build's analyze scored, by load model, read from the
  # database it scored
  lm="$(sqlite3 "$scored" "SELECT COALESCE(group_concat(load_model || ' ' || n, ', '), 'none') FROM (SELECT load_model, COUNT(*) AS n FROM activity_metrics GROUP BY load_model ORDER BY load_model)")"
  echo "fake-athletes: $s: $n activities, schema $v; months of each trend: $t; sessions by load model: $lm"
done
