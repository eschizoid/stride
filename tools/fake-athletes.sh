#!/usr/bin/env sh
# Builds one fake athlete per data shape, each a sandboxed home filled the
# way an athlete's is (ADR 0028 says why the shapes exist and how they
# change).
#
# The shapes are a grid of sport by level, and edge cases beside it. Every
# major sport has an athlete who trains it as most athletes do, hard
# sessions among the easy ones, and one who never trains hard, so a method
# checked on one is checked on the other; a new sport fills both columns.
#
#   sport           trained         never trains hard
#   cycling         rich            beginner
#   running         phone-runner    beginner (run/walks), indoor-runner
#                                   (her runs on a treadmill)
#   rowing          rower           beginner
#   swimming        swimmer         easy-swimmer
#   strength        strength-only   easy-hr
#   walking/hiking  rich            walker
#
#   edge case  the fault it catches
#   new        a history too short for a window, a trend or a fit
#   gaps       a six-month break: windows, trends and fits across months
#              with no session
#   nopower    an older schema's migration, the window opening a database
#              an older release wrote
#   flat       every session hard: nothing easy to split from, and a curve
#              that never moves
#   rich       every sport at once: families sharing zones, fitness and the
#              window's layouts
#   midblock   a history that begins while training is under way: fitness
#              and fatigue starting where the athlete stood, not from zero
#
#   load model  the question the history asks of it
#   two-signal  every session scored by more than one signal: power or
#               pace beside a heart rate that trails it, relative effort
#               and, on some, a rating, so the rungs meet on one session
#   ramp-low    a single spike week, a four-week build and a return after
#   ramp-high   a break, at a low fitness and at a high one: a ramp read
#               as a week's change in fitness at either size
#   odd-sports  the sports no rung was checked on: strapless walks and
#               hikes, a ski day with the lifts in its distance, a sail, a
#               soccer match, yoga at 80 to 100 bpm and unrated lifts
#               without heart rate, so hours of sessions carry no load
#   lifter      lifting as the bulk of the load, beside a run a week;
#               strength-only is the athlete who lifts alone, and midblock
#               the history that starts mid-training
#
# Each is filled through `stride sync` against a Strava that serves the
# shape, then `stride strength import` for the lifting logs and `stride
# rate` for the ratings, then `stride analyze`. The Strava is the e2e
# mock (tests/E2eMock.roc, E2E_MODE=mock) on a loopback port, answering from
# files this script writes (E2E_FIXTURE_DIR): the activity list's pages,
# each activity's streams, a swim's laps, the route of a session whose
# streams hold positions, the detail of each activity the shape gave a
# description or a rating on Strava's save screen, and a 404 for every
# other route and every other detail. It reports a read limit as high as
# stride accepts, so a shape syncs in one quarter-hour. No real network, no
# real data: the token is the mock's, and it and the app's credentials are
# deleted once the shape is built, leaving a sync recorded as of the build,
# so a window opened on the home right away runs none.
#
# The nopower shape is built entirely by the stride 0.29.0 release passed
# as --old, so its database is on that release's schema, and the window
# opened on it migrates it before it reads.
#
# The shapes:
#   new           two weeks, three sessions: a run, a ride, a logged lift
#   midblock      six weeks of rides with power and heart rate, one a day
#                 from the history's first day, at the load the athlete
#                 rode before the history began (shape_midblock)
#   nopower       outdoor rides with distance and heart-rate streams and
#                 no power meter, three indoor power rides in one
#                 month, two rows on an erg and three timed runs in
#                 that month too, untimed runs, and strength unrated
#                 with each lift logged on one day
#   phone-runner  runs paced by the phone's GPS: distance, no heart rate,
#                 sampled unevenly in coarse steps, with stops, some runs
#                 holding a threshold block and some five repeats, and a
#                 spell of easy runs alone longer than a threshold window;
#                 treadmill runs with no heart rate, a trail run and a
#                 virtual run every three weeks;
#                 and walks, hikes and ski days the phone records too, with
#                 distance, some with a chest strap's heart rate and the
#                 rest with none
#   strength-only lifting alone, every lift progressing, logged in Strava
#                 with heart rate on most sessions and a rating on about
#                 half, with rated classes from a strength app whose
#                 pasted sets include per-side reps, sets past 12 reps
#                 and holds, and a lift a week recorded as a Workout with
#                 heart rate and no sets
#   rower         rows on an erg with power and the distance the erg's
#                 monitor gives that power, two years, forty of them
#                 recorded a second time with the distance alone; the
#                 last four months of rows with a heart rate that sits
#                 lower than a ride's at the same effort, beside weekly
#                 rides with heart rate and no power meter
#   flat          EVERY SESSION HARD: rides at the same power every week,
#                 each holding it for twenty minutes, and lifts at the
#                 same weight every session, a year of them
#   gaps          rides with power and no heart rate, and timed runs, then
#                 six months with no session at all, then both again
#   rich          four years of every sport: rides with power and heart
#                 rate, timed runs, rows, swims, rated lifts, yoga, walks,
#                 and gravel rides on Strava's estimated power
#   swimmer       half a year of pool swims in 25 m and 25 yd pools,
#                 trained in sets with rests at the wall, with CSS tests,
#                 and twelve weeks of open-water swims on a wrist's GPS;
#                 heart rate on half of them (shape_swimmer says where
#                 each shape comes from)
#   beginner      five months of easy sessions only, her zones from an
#                 age formula: Couch to 5K runs and run/walks from a
#                 Garmin in Smart recording mode, indoor rides on a smart
#                 bike with power, a few erg rows, and lifts rated and
#                 unrated (shape_beginner says where each shape comes
#                 from)
#   indoor-runner the beginner with her runs of the last four weeks on a
#                 treadmill, listed with the indoor flag, on the same
#                 Garmin in Smart recording, with no positions
#                 (shape_indoor_runner)
#   easy-swimmer  twenty-two weeks of easy pool swims, repeats of 100 m
#                 and 200 m with long rests at the wall, a sample per
#                 length and a lap per interval and per rest, no test and
#                 no rating, a chest strap on every third swim, and three
#                 lake swims on a watch recording a sample every 150 s
#                 (shape_easy_swimmer)
#   walker        twenty-six weeks of walks and hikes on a phone's GPS,
#                 sampled unevenly, with stops and positions, a chest
#                 strap on some, a rating on Strava's save screen on
#                 some walks, her zones from an age formula
#                 (shape_walker)
#   easy-hr       twenty-six weeks in a gym with a chest strap and no
#                 power or distance: the elliptical, the stair machine,
#                 classes, lifting and yoga, all easy, nothing rated or
#                 logged (shape_easy_hr)
#   two-signal    twenty-six weeks of rides with power and runs with
#                 distance, each with a heart rate that trails the effort
#                 and Strava's relative effort, every third rated
#                 (shape_two_signal)
#   ramp-low      a year of rides with power and heart rate at a fitness
#   ramp-high     under 30 and over 45: twelve weeks off, a return, a
#                 spike week and a four-week build (ramp_rides)
#   odd-sports    twenty-six weeks of weekly rides with power beside
#                 strapless walks, hikes and sails, soccer, yoga, ski days
#                 and lifts with no signal at all (shape_odd_sports)
#   lifter        twenty-six weeks of lifting four days a week, logged,
#                 with a strap, half of it rated, and a run a week
#                 (shape_lifter)
#
# Some sessions of the trained shapes carry the habits real recordings
# have, so a number derived from those shapes meets them as it meets a real
# history (the recording habits, below the checks, say where each comes
# from):
#   two classes   a recording's halves need not hold the same output: every
#                 other indoor ride of rich runs on, after a minute's
#                 pause, into a second class at three quarters of the
#                 first's watts with its heart rate held (two_classes)
#   warm-up laps  a device's interval is every length between two rests:
#                 the swimmer swims the warm-up of her sets and of her
#                 1,500s straight into the hard swimming, and her sets'
#                 last group straight into the cool-down, so one lap holds
#                 easy and hard lengths (swim_unrested, swim_one_lap)
#   GPS samples   a watch's GPS samples every 1 to 3 s and steps its
#                 distance: rich's and gaps' outdoor runs are recorded that
#                 way (gps_runs), as phone-runner's runs are (gps_streams)
#   strap gaps    a chest strap starts dry and loses contact: some of
#                 rich's outdoor runs read no heart rate for their first
#                 minutes, others for three stretches of up to 90 s
#                 (hr_gaps)
#
# Every activity is listed with Strava's indoor flag and workout type, and
# a session with watts with its power-meter flag; each stream body holds the
# moving flag, and the grade and cadence where its sport records them
# (export_strava, streams). The mock answers a streams read with only the
# types it names, so the nopower shape, synced by a release that asked for
# fewer, stores no indoor flag, workout type or added type, reading them unknown,
# while every other shape's build fails unless its database holds them
# (fields_check).
#
# Every trained shape but flat trains the way most athletes do. A session
# lasts 30 to 120 minutes, in 15-minute steps, and is one of three kinds,
# picked from its id: a quarter are hard, with a 5- to 20-minute block
# after a 10-minute warm-up (every other hard session holds the full 20, so
# a 60-day window always finds a threshold); an eighth are moderate, with
# half the session in zone 3; the rest are easy throughout. A sport trained
# only every week or two makes every other session a twenty-minute effort
# instead (kind_of's sparse). Easy is heart rate 128 (zone 2), 60% of
# threshold power and 68% of threshold speed; moderate 152 (zone 3), 80%
# and 85%; hard 174 (zone 5), 100% of threshold speed and, in power, what a
# maximal effort of the block's length holds (wprime_s), which is threshold
# power over 20 minutes and more over a shorter block, against the zones
# every shape but the beginner and the walker sets. An erg row (`c2`) rows
# each of those powers at the speed Concept2's formula gives it, 84.3% and
# 92.8% of threshold speed easy and moderate. A session's `hro` moves its
# every heart rate by that many beats, for a sport whose heart rate sits at
# another height for the same effort. Flat makes every session hard.
#
# The four who never train hard (beginner, easy-swimmer, walker, easy-hr)
# are built apart, each in its own section below. The beginner's build fails
# unless her heart rate stays at or under her zone 3 ceiling, no stored
# session holds a second in zone 4 or 5, and her stored runs keep Smart
# recording's spacing and hold pace bests read between their samples
# (beginner_check), unless `stride summary` gives her riding a fitness of
# its own under her larger running one, the families adding up to her
# overall fitness, unless `stride doctor` says her running has no
# threshold pace because none of her judged bests was hard, with the span
# of those bests carried to its row and to her pace curve, and unless her
# runs, their heart rate taken away, still take no threshold pace, her
# run/walks left out beside her jogs. Each of the
# other three fails unless no stored heart-rate sample passes the zone 3
# ceiling, no session holds a second in zone 4 or 5 or the hard minutes of
# ADR 0024 in its best 20, and no session is scored against a derived
# threshold (easy_check), and unless it holds the sessions its section
# names.
#
# A shape whose runs are recorded by GPS (gps_streams) is held to what
# `stride analyze` detects and stores for them: its build fails unless
# each threshold block and each repeat is found where it is, and nothing
# in a steady run (detect_check), and unless no pace best is faster than
# the session was run and every derived threshold pace is the one the
# shape was built with (pace_check).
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
# (wprime_s, seconds of their 20-minute best), and the beginner and gaps,
# whose rides are easy or carry no heart rate, to no ride fit for want of a
# hard effort (curve_check).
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
# usage: sh tools/fake-athletes.sh <stride command> <e2e binary> <out dir> [--old <stride 0.29.0>] [shape ...]
#   With no shape, builds every one. Each lands in <out dir>/<shape>, a home
#   whose .stride/db.sqlite the window opens; an existing one is replaced.
#   The mock listens on a free port the system picks, or on FAKE_MOCK_PORT
#   when it is set. Each shape is the spec tests/athletes/<shape>.json,
#   checked against schemas/athlete.json and turned into its fixture's SQL
#   by the e2e harness's athlete role (tests/E2eAthlete.roc); with
#   FAKE_FROM_SHELL=1 its shape_<shape> function below writes that SQL
#   instead, so a build of each can be compared with the other.
#        sh tools/fake-athletes.sh --list
#   Prints every shape's name, one per line, in the order a build with no
#   shape builds them; CI's matrix of fake athletes is read from it.
set -eu

root="$(cd "$(dirname "$0")/.." && pwd -P)"
specs="$root/tests/athletes"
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
  bad="$(jq -r --slurpfile schema "$root/schemas/athlete.json" -f "$root/tools/validate.jq" "$specs/$s.json" 2>&1)" || bad="${bad:-jq could not read it}"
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

# ── the SQL every shape is written in ─────────────────────────────────────
# A shape writes its sessions into `sess`, one row each: the sport, the day,
# the seconds, a cruising speed for the distance of a session with no
# distance stream, the kind and its hard seconds, and the threshold power
# and speed the session is ridden against (NULL where it has none). A hard
# session's hard seconds are one block, or each of `reps` repeats with
# `rec` easy seconds between them; `stopped` is the seconds a session spent
# standing still on top of its moving seconds. `c2` marks an erg row whose
# distance is its monitor's restatement of its watts through Concept2's
# formula, watts = 2.80 / (seconds per metre)^3
# (concept2.com/training/watts-calculator), read on its own erg's scale:
# its threshold power is a constant times 2.80 v^3 for its threshold speed
# v, and each fraction of that power is rowed at the cube root of the
# fraction of v (`fe` easy, `fv` in the block), so its watts and distance
# streams record one effort. `twin` names the session a row records again,
# the same effort with another set of streams. The activity list, the
# streams, the logs and the ratings are all read from it, into a scratch
# database whose rows the mock serves as files. A shape whose sessions are
# not built from `sess` alone (the swimmer's) writes their streams and laps
# itself, and patches each one's listing (`list_patch_fx`, merged into the
# listing's JSON) with what its streams and laps fix.
#
# A session's key in `sess` and in every fixture table is small, since the
# shapes compute with it; the id Strava serves for it, everywhere the mock
# names an activity (the listing, the stream, route and laps files, a lap's
# activity, a log and a rating), is that key plus `id_base`, 2^53. Strava
# may send any 64-bit id, and past 2^53 a 64-bit float holds only the even
# integers, so a float anywhere on an id's path stores every other session
# under the wrong id. The checks below read the athlete's database through
# the same offset.
prelude() {
  cat <<EOF
CREATE TABLE sess (id INTEGER PRIMARY KEY, sport TEXT, day TEXT, secs INTEGER, cruise REAL, hr INTEGER, p REAL, v REAL, kind TEXT, hard_s INTEGER, reps INTEGER NOT NULL DEFAULT 1, rec INTEGER NOT NULL DEFAULT 0, stopped INTEGER NOT NULL DEFAULT 0, est_w REAL, hro INTEGER NOT NULL DEFAULT 0, trn INTEGER, c2 INTEGER NOT NULL DEFAULT 0, twin INTEGER);
CREATE TABLE stops_fx (id INTEGER, j INTEGER, at_m INTEGER, dur INTEGER, start_e INTEGER, PRIMARY KEY (id, j));
CREATE VIEW sess_x AS
SELECT *, CASE kind WHEN 'hard' THEN hard_s WHEN 'moderate' THEN secs / 2 ELSE 0 END AS l,
       CASE kind WHEN 'hard' THEN 174 ELSE 152 END + hro AS hb,
       128 + hro AS he,
       CASE kind WHEN 'hard' THEN 1.0 + $wprime_s * (1.0 / hard_s - 1.0 / 1200) ELSE 0.8 END AS fp,
       CASE WHEN kind = 'hard' AND c2 = 1 THEN pow(1.0 + $wprime_s * (1.0 / hard_s - 1.0 / 1200), 1.0 / 3) WHEN kind = 'hard' THEN 1.0 WHEN c2 = 1 THEN 0.928318 ELSE 0.85 END AS fv,
       CASE WHEN c2 = 1 THEN 0.843433 ELSE 0.68 END AS fe
FROM sess;
CREATE TABLE streams_fx (id INTEGER PRIMARY KEY, body TEXT);
CREATE TABLE logs_fx (id INTEGER PRIMARY KEY, body TEXT);
CREATE TABLE notes_fx (id INTEGER PRIMARY KEY, description TEXT);
CREATE TABLE rates_fx (id INTEGER PRIMARY KEY, rpe INTEGER);
CREATE TABLE strava_rates_fx (id INTEGER PRIMARY KEY, pe REAL, prefer INTEGER);
CREATE TABLE laps_fx (id INTEGER PRIMARY KEY, body TEXT);
CREATE TABLE list_patch_fx (id INTEGER PRIMARY KEY, patch TEXT);
CREATE TABLE erg_k_fx (k REAL);
CREATE TABLE id_base (v INTEGER NOT NULL);
INSERT INTO id_base (v) VALUES (9007199254740992);
CREATE TABLE wprime_fx (s INTEGER NOT NULL); INSERT INTO wprime_fx (s) VALUES ($wprime_s);
EOF
}

# The kind of a session and its hard seconds, by a key (its id unless
# given): `mixed` is the pattern every athlete but flat trains to; `sparse`
# is a sport trained every week or two, whose every other session is a
# twenty-minute effort, so each 60-day window still finds a threshold;
# `sparse-varied` is `sparse` for a sport trained often enough that every
# other hard session may be a 5- or 10-minute block instead, alternately,
# while a twenty-minute one still falls inside every 60 days (rich's rides,
# one every 11 days, hold one every 44), so its curve has a best of each
# length to fit; `hard` makes every session a twenty-minute effort, and
# `easy` every session easy throughout.
kind_of() {
  k=${2:-id}
  case "$1" in
    hard) echo "'hard'" ;;
    easy) echo "'easy'" ;;
    sparse|sparse-varied) echo "CASE WHEN ($k) % 2 = 0 THEN 'hard' WHEN ($k) % 4 = 1 THEN 'moderate' ELSE 'easy' END" ;;
    *) echo "CASE WHEN ($k) % 4 = 0 THEN 'hard' WHEN ($k) % 8 = 2 THEN 'moderate' ELSE 'easy' END" ;;
  esac
}
hard_of() {
  k=${2:-id}
  case "$1" in
    mixed) echo "CASE WHEN (($k) / 4) % 2 = 0 THEN 1200 ELSE 300 + ((($k) / 8) % 3) * 300 END" ;;
    sparse-varied) echo "CASE WHEN (($k) / 2) % 2 = 0 THEN 1200 ELSE 300 + ((($k) / 4) % 2) * 300 END" ;;
    *) echo 1200 ;;
  esac
}
secs_of="1800 + ((id * 37) % 7) * 900"

# A hard block is held at the power a maximal effort of its length holds,
# by Monod and Scherrer's two-parameter critical power model, P(t) = CP +
# W'/t, scaled so a 20-minute block holds the session's threshold power
# exactly: its fraction of that power (sess_x's `fp`) is 1 + wprime_s *
# (1/t - 1/1200), where wprime_s is W' as seconds of the 20-minute power.
# An erg row rows that fraction at the cube root of the same fraction of
# its threshold speed (`fv`), as Concept2's formula gives. The size of W'
# is an assumption a real athlete's tested curve confirms or corrects; the
# curve check holds each trained shape's fitted W' to within half of it.
wprime_s=80

# Adds `n` sessions of one sport, one every `step` days, the newest `from`
# days ago, ids counting up from `id0`: `cruise` in m/s (NULL for no
# distance), `hr` 1 for a heart rate, `p` and `v` the threshold power and
# speed as SQL over `i` (0 is the newest; NULL for none), `mode` mixed,
# sparse, sparse-varied or hard (kind_of). A session's `est_w`, set apart,
# is the average watts Strava estimates for a ride with no power meter.
series() {
  id0=$1 sport=$2 n=$3 from=$4 step=$5 cruise=$6 hr=$7 p=$8 v=$9 mode=${10}
  cat <<EOF
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < $n),
x AS (SELECT i, $id0 + i AS id FROM k)
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT id, '$sport', date('now', '-' || ($from + i * $step) || ' days'), $secs_of, $cruise, $hr, $p, $v, $(kind_of "$mode"), $(hard_of "$mode") FROM x;
EOF
}

# Adds one session on a day expression, of a kind given outright: id,
# sport, day, seconds, cruise, hr, p, v, kind, hard seconds.
one() {
  printf "INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s) VALUES (%s, '%s', %s, %s, %s, %s, %s, %s, '%s', %s);\n" "$@"
}

# the distance, in metres, a session with threshold speed v has covered
# after t moving seconds: easy before and after the block, the block's own
# pace through it, and through each repeat after the first, `rec` easy
# seconds apart
dist_at() {
  later=""
  for k in 1 2 3 4; do
    later="$later + CASE WHEN reps > $k THEN MIN(MAX($1 - 600 - $k * (l + rec), 0), l) ELSE 0 END"
  done
  echo "(fe * v * MIN($1, 600) + fv * v * MIN(MAX($1 - 600, 0), l) + fe * v * MAX($1 - 600 - l, 0) + (fv - fe) * v * (0$later))"
}

# Writes what the mock serves for the shape into the directory `$1`: the
# activity list, newest first, as Strava pages it (100 to a page), with
# each field Strava sends only when the session has it and each listing
# patched by its row in `list_patch_fx`; every stream body; every laps
# body; the lifting logs as one list of the connector's workouts; and the
# ratings, one "id rpe" per line.
#
# SummaryActivity in Strava's API reference types `id` as a 64-bit integer
# and `id_str` as the same id in a string; each row carries both, as Strava
# sends them, and stride reads `id_str`. It types `trainer` as a boolean
# ("recorded on a training machine"), `device_watts` as a boolean ("false
# if estimated") and `workout_type` as an integer, which its list sample
# sends as null. A session's `trn` sets its flag: 1 on a machine, 0 not,
# and -1 leaves the field out of the listing, which stride reads as
# unknown, the state of a session it holds no flag for; with no `trn` an
# erg row and a virtual ride are on a machine and every other session is
# not. A ride with a power meter says device_watts
# true and one with Strava's estimate false; a hard run carries workout
# type 3 and a hard ride 12, and every other session null. The reference
# lists no workout type codes: 3 and 12 are assumed to be a run and a ride
# tagged as a workout, an assumption a real response confirms or corrects.
export_strava() {
  cat <<EOF
CREATE TABLE list_fx AS
WITH a AS (
  SELECT id, day, json_object('id', id + (SELECT v FROM id_base), 'id_str', CAST(id + (SELECT v FROM id_base) AS TEXT), 'name', sport || ' session ' || id, 'sport_type', sport,
           'start_date', day || 'T07:30:00Z', 'start_date_local', day || 'T07:30:00Z',
           'moving_time', secs, 'elapsed_time', secs + stopped,
           'distance', CASE WHEN v IS NOT NULL THEN ROUND($(dist_at secs), 1) WHEN cruise IS NOT NULL THEN ROUND(secs * cruise, 1) ELSE 0.0 END,
           'total_elevation_gain', 0.0,
           'trainer', json(CASE COALESCE(trn, CASE WHEN sport IN ('Rowing', 'VirtualRide') THEN 1 ELSE 0 END) WHEN 1 THEN 'true' ELSE 'false' END),
           'workout_type', CASE WHEN kind = 'hard' AND sport = 'Run' THEN 3 WHEN kind = 'hard' AND sport IN ('Ride', 'VirtualRide') THEN 12 END) AS j,
         CASE WHEN hr = 1 THEN ROUND((1.0 * he * (secs - l) + hb * l) / secs, 1) END AS ahr,
         CASE WHEN hr = 1 THEN CASE WHEN l > 0 THEN hb ELSE he + 7 END END AS mhr,
         CASE WHEN p IS NOT NULL THEN ROUND(p * (0.6 * (secs - l) + fp * l) / secs, 1) END AS aw,
         est_w, trn
  FROM sess_x),
b AS (
  SELECT id, day, trn,
         CASE WHEN aw IS NOT NULL THEN json_set(j2, '\$.average_watts', aw, '\$.weighted_average_watts', ROUND(aw * 1.05, 1), '\$.device_watts', json('true'))
              WHEN est_w IS NOT NULL THEN json_set(j2, '\$.average_watts', est_w, '\$.device_watts', json('false'))
              ELSE j2 END AS j
  FROM (SELECT id, day, aw, est_w, trn, CASE WHEN ahr IS NULL THEN j ELSE json_set(j, '\$.average_heartrate', ahr, '\$.max_heartrate', mhr + 0.0) END AS j2 FROM a))
SELECT id, day, CASE WHEN trn = -1 THEN json_remove(j, '$.trainer') ELSE j END AS j FROM b;
UPDATE list_fx SET j = json_patch(j, (SELECT patch FROM list_patch_fx p WHERE p.id = list_fx.id)) WHERE id IN (SELECT id FROM list_patch_fx);
WITH r AS (SELECT (row_number() OVER (ORDER BY day DESC, id DESC) - 1) / 100 + 1 AS page, row_number() OVER (ORDER BY day DESC, id DESC) AS ord, j FROM list_fx)
SELECT writefile('$1/page-' || page || '.json', (SELECT json_group_array(json(j)) FROM (SELECT j FROM r r2 WHERE r2.page = r1.page ORDER BY ord)))
FROM (SELECT DISTINCT page FROM r) r1;
SELECT writefile('$1/streams/' || (id + (SELECT v FROM id_base)) || '.json', body) FROM streams_fx;
SELECT writefile('$1/laps/' || (id + (SELECT v FROM id_base)) || '.json', (SELECT json_group_array(json_set(lap.value, '\$.activity.id', laps_fx.id + (SELECT v FROM id_base))) FROM (SELECT value FROM json_each(laps_fx.body) ORDER BY key) lap)) FROM laps_fx;
SELECT writefile('$1/logs.json', (SELECT json_group_array(json(body)) FROM (SELECT json_set(body, '\$.activity_id', CAST(id + (SELECT v FROM id_base) AS TEXT)) AS body FROM logs_fx ORDER BY id))) WHERE EXISTS (SELECT 1 FROM logs_fx);
SELECT writefile('$1/detail/' || (id + (SELECT v FROM id_base)) || '.json', json_object('id', id + (SELECT v FROM id_base), 'description', (SELECT n.description FROM notes_fx n WHERE n.id = u.id), 'perceived_exertion', (SELECT r.pe FROM strava_rates_fx r WHERE r.id = u.id), 'prefer_perceived_exertion', (SELECT CASE r.prefer WHEN 1 THEN json('true') WHEN 0 THEN json('false') END FROM strava_rates_fx r WHERE r.id = u.id))) FROM (SELECT id FROM notes_fx UNION SELECT id FROM strava_rates_fx) u;
SELECT writefile('$1/rates.txt', (SELECT group_concat((id + (SELECT v FROM id_base)) || ' ' || rpe, char(10)) || char(10) FROM rates_fx)) WHERE EXISTS (SELECT 1 FROM rates_fx);
EOF
}

# A 1 Hz stream over the whole of every session the WHERE clause (over
# sess) picks, as Strava keys it by type: power, heart rate and distance,
# each easy outside the session's block and at the block's own level
# through it, and the moving flag, grade and cadence where `kinds` names
# them. `hrlag` in place of `hr` gives a heart rate that trails the
# effort, closing on each new level with a 30-second time constant, so it
# stands within 5% of the gap after 90 s: an assumption standing for
# heart-rate kinetics at the start and end of a block, which a real
# recording confirms or corrects. The reference's stream models give the shapes: MovingStream is
# booleans, SmoothGradeStream floats in percent, CadenceStream integers in
# rotations per minute. The values are assumptions a real response
# confirms or corrects: a session with no stop is moving throughout, every
# shape is flat (no elevation gain), so its grade is 0, an altitude stream
# (`alt`) is a GPS's reading of flat water, swinging 1.5 m either way
# every 40 s with up to half a metre of jitter, and
# cadence is 85 easy and 92 in the block for a ride's pedalling, 22 and 28
# for a row's strokes and 82 and 88 for a run's steps per foot.
#
# An erg row's distance (`c2`) is the one its monitor records. Concept2's
# Logbook API lists a row as strokes, each with its running time in tenths
# of a second and its running distance in decimetres
# (log.concept2.com/developers/documentation), so the distance steps once
# a stroke, here every 2 or 3 s (24 a minute), holds between strokes and is
# rounded to 0.1 m; each stroke's distance sits up to 0.2 m either
# way of what the second's watts give, an assumption a real row's stroke
# data confirms or corrects. One real history's erg rows read watts 1.079 to
# 1.112 times Concept2's formula at their distance's pace over 30-second
# stretches (the 10th and 90th percentiles), so a row's watts and distance
# streams never agree second by second.
streams() {
  where=$1 kinds=$2
  fields=""
  inblock="t >= 600 AND t < 600 + l"
  case "$kinds" in *watts*) fields="$fields, 'watts', json_object('data', json_group_array(CAST(CASE WHEN $inblock THEN p * fp ELSE p * 0.6 END AS INTEGER)))" ;; esac
  case "$kinds" in
    *hrlag*) fields="$fields, 'heartrate', json_object('data', json_group_array(CAST(ROUND(CASE WHEN $inblock THEN hb - (hb - he) * exp(-(t - 600) / 30.0) WHEN l > 0 AND t >= 600 + l THEN he + (hb - he) * exp(-(t - 600 - l) / 30.0) ELSE he END) AS INTEGER)))" ;;
    *hr*) fields="$fields, 'heartrate', json_object('data', json_group_array(CASE WHEN $inblock THEN hb ELSE he END))" ;;
  esac
  stroke="((5 * (2 * t / 5) + 1) / 2)"
  stroke_err="CASE WHEN 2 * t / 5 = 0 THEN 0 ELSE ((((id * 7919 + (2 * t / 5) * 104729 + 12345) * 2654435761) % 4294967296) >> 22) % 5 * 0.1 - 0.2 END"
  case "$kinds" in *dist*) fields="$fields, 'distance', json_object('data', json_group_array(CASE WHEN c2 = 1 THEN ROUND($(dist_at "$stroke") + $stroke_err, 1) ELSE ROUND($(dist_at t), 1) END))" ;; esac
  case "$kinds" in *moving*) fields="$fields, 'moving', json_object('data', json_group_array(json('true')))" ;; esac
  case "$kinds" in *alt*) fields="$fields, 'altitude', json_object('data', json_group_array(ROUND(1.5 - ABS(t % 40 - 20) * 0.15 + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 22) % 11 * 0.1 - 0.5, 2)))" ;; esac
  case "$kinds" in *grade*) fields="$fields, 'grade_smooth', json_object('data', json_group_array(0.0))" ;; esac
  case "$kinds" in *cadence*) fields="$fields, 'cadence', json_object('data', json_group_array(CASE sport WHEN 'Rowing' THEN CASE WHEN $inblock THEN 28 ELSE 22 END WHEN 'Run' THEN CASE WHEN $inblock THEN 88 ELSE 82 END ELSE CASE WHEN $inblock THEN 92 ELSE 85 END END))" ;; esac
  cat <<EOF
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < (SELECT MAX(secs) FROM sess))
INSERT OR REPLACE INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t))$fields)
              FROM (SELECT t, x.id AS id, x.sport AS sport, x.p AS p, x.v AS v, x.l AS l, x.hb AS hb, x.he AS he, x.fp AS fp, x.fv AS fv, x.fe AS fe, x.reps AS reps, x.rec AS rec, x.c2 AS c2 FROM s WHERE t < x.secs ORDER BY t))
FROM sess_x x WHERE $where;
EOF
}

# A distance stream for every session the WHERE clause (over sess) picks,
# as a phone's GPS records one: a sample every 1 to 3 seconds, the
# distance in whole steps of 7 m, so a sample that comes before the next
# step repeats the last distance (about a quarter of them, as a watch's
# do), and four stops of 5 to 40 seconds (lights, turns) spread over the
# session, each adding its seconds to the session's elapsed time. The
# first and third stops are recorded, the distance standing still while
# the samples go on; the second and fourth are paused, with no sample
# inside them. The spacing and the stops are drawn from the session's id
# and the sample's index, so a build is the same stream every time. The
# moving flag is false on the samples inside a recorded stop and true on
# every other, and the grade is 0 on a flat course, assumptions about how
# Strava fills those streams that a real response confirms or corrects; a
# phone records no cadence.
gps_streams() {
  where=$1
  hash="(((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296)"
  cat <<EOF
CREATE TABLE IF NOT EXISTS gps_fx (id INTEGER, i INTEGER, e INTEGER, d REAL, PRIMARY KEY (id, i));
WITH RECURSIVE j(j) AS (SELECT 0 UNION ALL SELECT j + 1 FROM j WHERE j < 3),
st AS (SELECT id, j, (j + 1) * secs / 5 + ((id * 37 + j * 11) % 121) - 60 AS at_m, 5 + ((id * 7 + j * 13) % 36) AS dur FROM sess, j WHERE $where)
INSERT INTO stops_fx (id, j, at_m, dur, start_e)
SELECT id, j, at_m, dur, at_m + COALESCE(SUM(dur) OVER (PARTITION BY id ORDER BY j ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) FROM st;
UPDATE sess SET stopped = (SELECT SUM(dur) FROM stops_fx f WHERE f.id = sess.id) WHERE id IN (SELECT id FROM stops_fx);
WITH RECURSIVE g(id, i, e, last) AS (
  SELECT id, 0, 0, secs + stopped FROM sess WHERE $where
  UNION ALL
  SELECT id, i + 1, MIN(e + 1 + ($hash >> 20) % 3, last), last FROM g WHERE e < last),
m AS (SELECT g.id, g.i, g.e - (SELECT COALESCE(SUM(MIN(MAX(g.e - f.start_e, 0), f.dur)), 0) FROM stops_fx f WHERE f.id = g.id) AS t, g.e FROM g),
q AS (SELECT id, i, e, CAST($(dist_at t) / 7.0 AS INTEGER) * 7.0 AS q
      FROM (SELECT m.*, x.v AS v, x.fv AS fv, x.fe AS fe, x.l AS l, x.reps AS reps, x.rec AS rec FROM m JOIN sess_x x ON x.id = m.id))
INSERT INTO gps_fx (id, i, e, d)
SELECT id, i, e, q FROM q
WHERE NOT EXISTS (SELECT 1 FROM stops_fx f WHERE f.id = q.id AND f.j % 2 = 1 AND q.e > f.start_e AND q.e < f.start_e + f.dur);
INSERT OR REPLACE INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
                                 'moving', json_object('data', json_group_array(json(mv))), 'grade_smooth', json_object('data', json_group_array(0.0)))
              FROM (SELECT e, d, CASE WHEN EXISTS (SELECT 1 FROM stops_fx f WHERE f.id = g.id AND f.j % 2 = 0 AND g.e > f.start_e AND g.e < f.start_e + f.dur) THEN 'false' ELSE 'true' END AS mv
                    FROM gps_fx g WHERE g.id = x.id ORDER BY i))
FROM sess x WHERE $where;
EOF
}

# A strength log for an activity, as Strava's connector writes it: each
# "name:kg:reps" is three sets of that exercise.
log() {
  aid=$1; shift
  sets=""
  for spec in "$@"; do
    name=${spec%%:*}; rest=${spec#*:}; kg=${rest%%:*}; reps=${rest#*:}
    one_set="{\"exercise_name\":\"$name\",\"weight\":{\"value\":\"$kg kg\",\"unit\":\"Volume\"},\"reps\":{\"value\":\"$reps\",\"unit\":\"Steps\"}}"
    sets="$sets${sets:+,}$one_set,$one_set,$one_set"
  done
  printf "INSERT OR REPLACE INTO logs_fx (id, body) VALUES (%s, '{\"activity_id\":\"%s\",\"exercise_sets\":[%s]}');\n" "$aid" "$aid" "$sets"
}

# Logs every lifting session of a series, the weights rising by `rise` kg a
# session from the oldest (0 keeps them flat), each session a full body day.
logs() {
  id0=$1 n=$2 rise=$3
  i=0
  while [ "$i" -lt "$n" ]; do
    # i 0 is the newest, so the oldest lifts the least
    up=$(( (n - 1 - i) * rise ))
    log $((id0 + i)) "Back Squat:$((60 + up)):5" "Romanian Deadlift:$((50 + up)):8" "Bench Press:$((40 + up / 2)):6" "Pull Up:0:8"
    i=$((i + 1))
  done
}

# Pastes a strength app's share summary into the description of `n`
# sessions from id `id0` (0 the newest), as an athlete does who logs
# classes in Peloton's strength app: an exercise line, then a set line
# `S × R • W lbs`, with `reps/side` and `lbs/side` for single-side work and
# `sec/side` for a hold, the grammar src/strength/Peloton.roc pins with the
# app's own pastes (its `sample` and expects). Each class holds lunges at 8 a
# side with the dumbbell stepping up 5 lb every eighth class, rows at 12 a
# side (past the 10 reps an estimate is reliable to), swings at 15 (past
# the 12-rep ceiling) and a weighted plank held 30 s a side.
pastes() {
  id0=$1 n=$2
  cat <<EOF2
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < $n)
INSERT OR REPLACE INTO notes_fx (id, description)
SELECT $id0 + i, 'Block 1' || char(10) || 'Dumbbell Reverse Lunge' || char(10) || '3 × 8 reps/side • ' || (20 + (($n - 1 - i) / 8) * 5) || ' lbs/side'
  || char(10) || 'Dumbbell Iso Wide Grip Row' || char(10) || '3 × 12 reps/side • 30 lbs/side'
  || char(10) || 'Block 2' || char(10) || 'Kettlebell Swing' || char(10) || '3 × 15 • 35 lbs'
  || char(10) || 'Weighted Plank' || char(10) || '3 × 30 sec/side • 20 lbs'
FROM k;
EOF2
}

# rates every session the WHERE clause (over sess) picks by its kind:
# easy 4, moderate 6, hard 8
rate() { printf "INSERT OR REPLACE INTO rates_fx (id, rpe) SELECT id, CASE kind WHEN 'hard' THEN 8 WHEN 'moderate' THEN 6 ELSE 4 END FROM sess WHERE %s;\n" "$1"; }

# ── the shapes ─────────────────────────────────────────────────────────────
# Each prints the SQL that fills its sessions, streams, logs and ratings.
shape_new() {
  one 1 Run "date('now', '-12 days')" 2400 NULL 0 NULL 3.2 easy 0
  one 2 Ride "date('now', '-7 days')" 3600 7.8 1 NULL NULL moderate 0
  one 3 WeightTraining "date('now', '-2 days')" 2700 NULL 0 NULL NULL easy 0
  streams "id = 1" "dist moving grade"
  log 3 "Back Squat:60:5" "Bench Press:40:8"
}

# A history that begins mid-training, as an athlete's does who trained
# before recording on Strava: from its first day the opening carries the
# load of the weeks after it, so fitness and fatigue start from the
# opening's mean load rather than from zero (ADR 0029), and the first
# weeks read neither as a fatigue debt nor as a ramp. The build fails
# unless `stride summary` says the series started seeded, its form is in
# neither fatigue band (below -10), and its 28-day ramp is not a fast
# build.
shape_midblock() {
  series 1000 Ride 42 1 1 8.0 1 250 NULL mixed
  streams "sport = 'Ride'" "watts hr moving cadence"
}

# ── the load model's histories ─────────────────────────────────────────────
# Each holds what one question about the load model needs to be asked of:
# a session scored by more than one signal, a ramp at two sizes of fitness,
# the sports no rung was checked on, and lifting as the bulk of the load.
# The build loop states what stride reports on each.
#
# Two signals on one session. A rider and runner, twenty-six weeks, a ride
# and a run every three days each, trained as every trained shape is
# (kind_of's mixed): the rides carry power and the runs a 1 Hz distance,
# and every one a chest strap's heart rate that trails the effort
# (streams' hrlag). Every third session is rated besides. Strava lists a
# session's relative effort as `suffer_score`, which stride stores from the
# listing; its formula is unpublished, so each session's is Edwards'
# summated heart-rate zone score (minutes in each zone times the zone's
# number; Edwards 1993, The Heart Rate Monitor Book) at the zones every
# shape sets, halved: an assumption a real listing confirms or corrects.
shape_two_signal() {
  series 1000 Ride 60 1 3 8.0 1 250 NULL mixed
  series 2000 Run 60 2 3 NULL 1 NULL 3.6 mixed
  streams "sport = 'Ride'" "watts hrlag moving cadence"
  streams "sport = 'Run'" "dist hrlag moving grade cadence"
  rate "id % 3 = 0"
  cat <<'EOF'
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('suffer_score', ROUND(((secs - l) * 2 + l * CASE kind WHEN 'hard' THEN 5 ELSE 3 END) / 120.0)) FROM sess_x WHERE hr = 1;
EOF
}

# The ramp. Two cyclists ride with power and heart rate through the same
# year at two sizes, so a week's ramp is read at a low fitness and at a
# high one. In weeks counted back from the current one (0), each rides her
# usual week from week 48 to 41, takes twelve weeks off (40 to 29), rides
# her usual week again for seventeen (28 to 12), adds a second ride to each
# riding day of one week (11, the spike), rides her usual week for three,
# builds for four (7 to 4) with a second ride on each riding day, longer
# each week, and rides her usual week again to the current one. A usual
# ride trains as every trained shape does (kind_of's mixed); a second ride
# is easy throughout.
#   ramp-low   four rides a week (Tuesday, Thursday, Saturday and Sunday)
#              of 45 minutes, against a threshold of 180 W; second rides of
#              45 minutes in the spike and of 60 to 75 in the build
#   ramp-high  six rides a week (all but Monday) of 90 minutes, against
#              300 W; second rides of 120 minutes in the spike and of 100
#              to 150 in the build
# Weeks are counted from Monday, as stride's are.
ramp_rides() {
  days=$1 s1=$2 p=$3 spike=$4 b7=$5 b6=$6 b5=$7 b4=$8
  cat <<EOF
CREATE TABLE ramp_days AS
WITH RECURSIVE k(d) AS (SELECT 0 UNION ALL SELECT d + 1 FROM k WHERE d < 48 * 7 + 6)
SELECT d, date('now', '-' || d || ' days') AS day,
       CAST(ROUND((julianday(date('now', '-6 days', 'weekday 1')) - julianday(date('now', '-' || d || ' days', '-6 days', 'weekday 1'))) / 7) AS INTEGER) AS w,
       CAST(strftime('%w', 'now', '-' || d || ' days') AS INTEGER) AS dow
FROM k;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT 1000 + d, 'Ride', day, $s1, 8.0, 1, $p, NULL, $(kind_of mixed "1000 + d"), $(hard_of mixed "1000 + d")
FROM ramp_days WHERE $days AND w <= 48 AND w NOT BETWEEN 29 AND 40;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT 2000 + d, 'Ride', day, CASE w WHEN 11 THEN $spike WHEN 7 THEN $b7 WHEN 6 THEN $b6 WHEN 5 THEN $b5 ELSE $b4 END, 8.0, 1, $p, NULL, 'easy', 0
FROM ramp_days WHERE $days AND w IN (11, 7, 6, 5, 4);
EOF
  streams "sport = 'Ride'" "watts hr moving cadence"
}
shape_ramp_low() { ramp_rides "dow IN (2, 4, 6, 0)" 2700 180 2700 3600 3900 4200 4500; }
shape_ramp_high() { ramp_rides "dow <> 1" 5400 300 7200 6000 7000 8000 9000; }

# The sports no load rung was checked on, beside a weekly ride with power
# and heart rate, for twenty-six weeks: walks every three days and hikes of
# three to four and a half hours every other week, both on a phone's GPS
# with no strap (gps_streams); a sail of three hours every other week, its
# distance a phone's GPS's too; a soccer match every week and a yoga class
# every week, each with a chest strap and no distance; a lifting session
# every week with neither a strap nor a rating nor a log; and four
# consecutive ski days of five hours, with a strap, five weeks back.
# Strava's API reference lists Walk, Hike, Sail, Soccer, Yoga,
# WeightTraining and AlpineSki among its sport types. A ski day's distance
# counts the lifts: twenty-minute cycles of twelve minutes riding a lift at
# 3.5 m/s, its heart rate 95 bpm, and eight skiing down at 9 m/s, at 140. A
# match warms up from 100 to 150 bpm over ten minutes, then holds 150 with
# a 40-second sprint at 172 every four minutes; a class holds 82 bpm, and
# 96 through a four-minute flow every ten. Each heart rate carries up to 3
# bpm of noise. The levels are assumptions a real recording confirms or
# corrects.
shape_odd_sports() {
  series 1000 Ride 26 3 7 8.0 1 240 NULL sparse
  streams "sport = 'Ride'" "watts hr moving cadence"
  # an easy session's distance runs at 0.68 of `v` (sess_x's `fe`), so each
  # `v` is its moving speed over 0.68
  series 2000 Walk 60 1 3 NULL 0 NULL 2.06 easy
  series 3000 Hike 13 6 14 NULL 0 NULL 1.62 easy
  series 5000 Sail 13 13 14 NULL 0 NULL 4.12 easy
  echo "UPDATE sess SET secs = 10800 + (id % 3) * 2700 WHERE sport = 'Hike'; UPDATE sess SET secs = 10800 WHERE sport = 'Sail';"
  gps_streams "sport IN ('Walk', 'Hike', 'Sail')"
  series 6000 Soccer 26 4 7 NULL 1 NULL NULL easy
  series 7000 Yoga 26 5 7 NULL 1 NULL NULL easy
  series 8000 WeightTraining 26 6 7 NULL 0 NULL NULL easy
  echo "UPDATE sess SET secs = 5400 WHERE sport = 'Soccer'; UPDATE sess SET secs = 3600 WHERE sport = 'Yoga'; UPDATE sess SET secs = 3000 WHERE sport = 'WeightTraining';"
  series 4000 AlpineSki 4 35 1 5.7 1 NULL NULL easy
  echo "UPDATE sess SET secs = 18000 WHERE sport = 'AlpineSki';"
  cat <<'EOF'
CREATE TABLE odd_hr AS
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 18000),
x AS (SELECT x.id, x.sport, s.t, ((((x.id * 7919 + s.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS noise
      FROM sess x JOIN s ON s.t < x.secs WHERE x.sport IN ('AlpineSki', 'Soccer', 'Yoga'))
SELECT id, sport, t,
       CASE sport WHEN 'AlpineSki' THEN CASE WHEN t % 1200 < 720 THEN 95 ELSE 140 END
                  WHEN 'Soccer' THEN CASE WHEN t < 600 THEN CAST(100 + 50.0 * t / 600 AS INTEGER) WHEN t % 240 < 40 THEN 172 ELSE 150 END
                  ELSE CASE WHEN t % 600 >= 120 AND t % 600 < 360 THEN 96 ELSE 82 END END + noise AS hr,
       CASE WHEN sport = 'AlpineSki' THEN (t / 1200) * 6840.0 + CASE WHEN t % 1200 < 720 THEN (t % 1200) * 3.5 ELSE 2520 + (t % 1200 - 720) * 9.0 END END AS d
FROM x;
CREATE INDEX odd_hr_by_id ON odd_hr (id, t);
INSERT OR REPLACE INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
                                 'moving', json_object('data', json_group_array(json('true'))))
              FROM (SELECT t, hr FROM odd_hr o WHERE o.id = x.id ORDER BY t))
FROM sess x WHERE x.sport IN ('AlpineSki', 'Soccer', 'Yoga');
UPDATE streams_fx SET body = json_set(body, '$.distance', json_object('data', (SELECT json_group_array(ROUND(d, 1)) FROM (SELECT d FROM odd_hr o WHERE o.id = streams_fx.id ORDER BY t))))
WHERE id IN (SELECT id FROM sess WHERE sport = 'AlpineSki');
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('average_heartrate', ROUND(AVG(hr), 1), 'max_heartrate', MAX(hr) + 0.0) FROM odd_hr GROUP BY id;
UPDATE list_patch_fx SET patch = json_set(patch, '$.distance', (SELECT ROUND(MAX(d), 1) FROM odd_hr o WHERE o.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM sess WHERE sport = 'AlpineSki');
EOF
}

# Lifting as the bulk of the load: twenty-six weeks of an hour's lifting on
# Monday, Tuesday, Thursday and Friday, logged in Strava with a chest strap,
# the heart rate 25 beats under the other sports' as strength-only's is
# (that shape says why), every lift's sets logged with the weights rising,
# and every other lift rated, so each unrated one has rated ones near it to
# be calibrated by; beside them a run a week, with distance and heart rate,
# trained as a sport trained weekly is (kind_of's sparse).
shape_lifter() {
  cat <<EOF
WITH RECURSIVE k(d) AS (SELECT 0 UNION ALL SELECT d + 1 FROM k WHERE d < 26 * 7 - 1),
x AS (SELECT d, date('now', '-' || d || ' days') AS day FROM k WHERE CAST(strftime('%w', 'now', '-' || d || ' days') AS INTEGER) IN (1, 2, 4, 5)),
y AS (SELECT 1000 + row_number() OVER (ORDER BY d) - 1 AS id, day FROM x)
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, hro)
SELECT id, 'WeightTraining', day, 3600, NULL, 1, NULL, NULL, $(kind_of mixed), $(hard_of mixed), -25 FROM y;
EOF
  streams "sport = 'WeightTraining'" "hr moving"
  logs 1000 104 1
  rate "sport = 'WeightTraining' AND id % 2 = 0"
  series 2000 Run 26 2 7 NULL 1 NULL 3.4 sparse
  streams "sport = 'Run'" "dist hr moving grade cadence"
}

# the one month the indoor rides, the erg rows and the timed runs fall in:
# ten months back, and no session of those families for the 75 days after,
# so no later session carries its threshold
nopower_month="date('now', 'start of month', '-10 months')"
shape_nopower() {
  # outdoor rides recorded with distance and heart rate, weekly, either
  # side of the quiet spell
  series 1000 Ride 30 1 7 NULL 1 NULL 7.8 mixed
  series 1100 Ride 60 420 7 NULL 1 NULL 7.6 mixed
  streams "id BETWEEN 1000 AND 1199" "hr dist moving grade"
  # three indoor rides on a trainer with power, in the one month: two
  # twenty-minute efforts and an easy spin
  one 1204 VirtualRide "date($nopower_month, '+4 days')" 2700 8.0 1 210 NULL hard 1200
  one 1211 VirtualRide "date($nopower_month, '+11 days')" 2700 8.0 1 210 NULL easy 0
  one 1218 VirtualRide "date($nopower_month, '+18 days')" 3600 8.0 1 210 NULL hard 1200
  streams "id BETWEEN 1200 AND 1299" "watts hr moving cadence"
  # two erg rows with power in the same month, and none again for months
  one 1306 Rowing "date($nopower_month, '+6 days')" 1800 3.3 0 170 NULL hard 1200
  one 1320 Rowing "date($nopower_month, '+20 days')" 2700 3.3 0 170 NULL easy 0
  streams "id BETWEEN 1300 AND 1399" "watts moving cadence"
  # timed runs in that month, then runs with no stream long after
  one 1402 Run "date($nopower_month, '+2 days')" 2400 NULL 0 NULL 3.4 hard 1200
  one 1409 Run "date($nopower_month, '+9 days')" 3600 NULL 0 NULL 3.4 easy 0
  one 1423 Run "date($nopower_month, '+23 days')" 2700 NULL 0 NULL 3.4 moderate 0
  streams "id BETWEEN 1400 AND 1499" "dist moving grade cadence"
  series 1500 Run 22 3 9 2.9 1 NULL NULL mixed
  # unrated strength, each session logging lifts no other session logs
  series 1600 WeightTraining 50 2 9 NULL 0 NULL NULL mixed
  log 1600 "Goblet Squat:24:10" "Dumbbell Row:22:10"
  log 1609 "Kettlebell Swing:20:15"
  log 1620 "Landmine Press:15:8" "Split Squat:16:10"
}

shape_phone_runner() {
  # a run every three days for eighteen months, getting faster, each
  # recorded by a phone's GPS; every fourth hard one is five repeats of
  # three minutes with two minutes easy between, and lasts at least 45
  # minutes, so all five fit after the warm-up
  series 1000 Run 180 1 3 NULL 0 NULL "3.6 - i * 0.002" mixed
  echo "UPDATE sess SET reps = 5, rec = 120, hard_s = 180, secs = MAX(secs, 2700) WHERE kind = 'hard' AND (id / 4) % 4 = 3;"
  # a spell of easy running alone, from 292 to 406 days back (runs 1097 to
  # 1135), as a runner without a strap may keep between seasons: no block
  # and no tempo, so each run more than 60 days into it stands in a window
  # holding no hard effort and no heart rate, and the run that ends it
  # (1096, a twenty-minute block) is the first hard one in its window
  echo "UPDATE sess SET kind = 'easy', hard_s = 0, reps = 1, rec = 0 WHERE sport = 'Run' AND id BETWEEN 1097 AND 1135;"
  # two runs of the spell are rated, as an athlete who reads doctor's
  # unscored line rates them: a run with no threshold pace scores on its
  # rating (session-RPE) where the rest of the spell stays unscored
  rate "id IN (1100, 1105)"
  gps_streams "sport = 'Run' AND trn IS NULL"
  # a treadmill run every twelve days, each a twenty-minute effort. Strava
  # lists one as Run with trainer true (the reference's trainer: "whether
  # this activity was recorded on a training machine"), its distance the
  # belt's or a footpod's, one sample a second with no stop and no GPS. Its
  # speed is 12% above the road's at the same effort, faster than any road
  # run: an assumption standing for an uncalibrated belt and the air a belt
  # does not push against, since a 1% incline is what matches the energy
  # cost of running outdoors (Jones and Doust 1996,
  # doi.org/10.1080/02640419608727729)
  series 2000 Run 40 2 12 NULL 0 NULL "(3.6 - i * 0.008) * 1.12" hard
  echo "UPDATE sess SET trn = 1 WHERE id BETWEEN 2000 AND 2099;"
  streams "id BETWEEN 2000 AND 2099" "dist moving cadence"
  # a trail run and a virtual run every three weeks, each a twenty-minute
  # effort kept in a speed population of its own by its sport type: a trail
  # on the phone's GPS at the road's effort and 15% slower for the ground,
  # and a virtual run (Zwift's VirtualRun, a treadmill by its name) with a
  # footpod's distance one sample a second
  series 2100 TrailRun 12 4 21 NULL 0 NULL "(3.6 - i * 0.006) * 0.85" hard
  gps_streams "id BETWEEN 2100 AND 2199"
  series 2200 VirtualRun 12 9 21 NULL 0 NULL "(3.6 - i * 0.006) * 1.10" hard
  streams "id BETWEEN 2200 AND 2299" "dist moving cadence"
  # the same phone on walks, hikes and a winter of ski days, some with a
  # chest strap paired and the rest without. Strava's API reference lists
  # Walk, Hike and AlpineSki among its sport types; an activity recorded
  # with a heart-rate monitor is listed with average_heartrate and
  # max_heartrate and its streams hold heartrate (beats per minute), and
  # one recorded without is listed with neither and its streams hold
  # distance, the moving flag and the grade alone. A ski day's distance can
  # count the lifts, so its speed is gravity's and the lift's. The strap is
  # on for every third walk, three hikes in four and every other ski day,
  # so the measured sessions in the 90 days before a strapless one number
  # five or more for most and fewer for some.
  series 3000 Walk 60 2 4 NULL 0 NULL 1.45 mixed
  series 3200 Hike 20 5 14 NULL 0 NULL 1.2 mixed
  series 3400 AlpineSki 12 40 7 NULL 0 NULL 5.0 mixed
  echo "UPDATE sess SET hr = 1 WHERE (sport = 'Walk' AND id % 3 = 0) OR (sport = 'Hike' AND id % 4 <> 1) OR (sport = 'AlpineSki' AND id % 2 = 0);"
  streams "id BETWEEN 3000 AND 3499 AND hr = 1" "hr dist moving grade"
  streams "id BETWEEN 3000 AND 3499 AND hr = 0" "dist moving grade"
}

# Lifting logged in Strava every three days, with a chest strap on most
# sessions and a rating on about half, so an unrated lift has rated ones
# with heart rate near it to be calibrated by; and a class from a
# strength app every ninth day between them, rated and without a strap,
# its sets pasted into the description. Strava's API reference lists an
# activity recorded with a heart-rate monitor with average_heartrate and
# max_heartrate and its streams holding heartrate in beats per minute;
# one recorded without lists neither. Heart rate reads lifting low
# against a rating: it has no input for the load on the bar, which a
# session rating rises with even as total work falls (Sweet et al. 2004,
# J Strength Cond Res 18(4):796), and on one real lifter's history the
# heart-rate rung scored 0.69 of the load their own rating scored on the
# sessions carrying both. The logged lifts sit 25 beats under the other
# sports' heart rate (easy 103, Z1; moderate 127, Z2; hard 149, Z3), and
# an easy lift is rated 4, or 5 one time in three, a moderate one 6 and a
# hard one 8, so heart rate scores 0.6 to 0.75 of an easy or moderate
# rating and less of a hard one. Their ratings come in runs, six sessions
# rated and five not, whatever the kind; every twentieth logged lift,
# counted from the seventh, has neither a strap nor a rating. Every tenth,
# counted from the third, is listed with a power meter's average and
# weighted watts and no watts stream, so it carries a normalized power and
# no FTP to score it, and heart rate or its rating scores it. A lift a
# week, the newest five days ago, is recorded under Strava's generic
# `Workout` type, which the API reference's SportType enum lists beside
# `WeightTraining`, with the strap at the logged lifts' heart rate, no
# sets logged or pasted and no rating: the lifting an athlete records
# under a type that holds classes worked by heart rate too, and which
# `workout_is_lifting` declares lifting.
shape_strength_only() {
  series 1000 WeightTraining 120 1 3 NULL 1 NULL NULL mixed
  echo "UPDATE sess SET hr = CASE WHEN id % 20 = 7 THEN 0 ELSE 1 END, hro = -25;"
  streams "sport = 'WeightTraining' AND hr = 1" "hr moving"
  echo "UPDATE sess SET p = 150 WHERE id BETWEEN 1000 AND 1199 AND id % 10 = 3;"
  logs 1000 120 1
  printf "INSERT OR REPLACE INTO rates_fx (id, rpe) SELECT id, CASE kind WHEN 'hard' THEN 8 WHEN 'moderate' THEN 6 ELSE CASE WHEN id %% 3 = 0 THEN 5 ELSE 4 END END FROM sess WHERE id BETWEEN 1000 AND 1199 AND id %% 11 < 6 AND id %% 20 <> 7;\n"
  # a fifth of the rated lifts rated on Strava's save screen too, two
  # points harder and asking Strava to score from it: `stride rate` wins
  printf "INSERT OR REPLACE INTO strava_rates_fx (id, pe, prefer) SELECT id, MIN(rpe + 2, 10), 1 FROM rates_fx WHERE id %% 5 = 0;\n"
  series 1200 WeightTraining 40 2 9 NULL 0 NULL NULL mixed
  pastes 1200 40
  rate "id BETWEEN 1200 AND 1299"
  series 1300 Workout 26 5 7 NULL 1 NULL NULL mixed
  echo "UPDATE sess SET hro = -25 WHERE sport = 'Workout';"
  streams "sport = 'Workout'" "hr moving"
}

# The rows of the last four months carry a heart rate 19 beats below a
# ride's at the same effort, so a hard row peaks at 155, under the Z3
# ceiling of 158 the zones set from the athlete's higher riding range: the
# shape mirrors rowing's lower heart rate at the same effort. 19 is an
# assumption one real athlete's rows bear out (their hardest 20 minutes of
# rowing average about 157 bpm under that same ceiling); a real athlete's
# rows confirm or correct it. The athlete sets rowing zones of their own,
# the riding ones 19 beats lower (rower_zones), so a hard row reaches Z5
# under them and a trained rower's threshold and critical power stand on
# it. Weekly rides with heart rate and no power meter keep the global zones.
rower_zones="hr_z1_max_rowing 106 hr_z2_max_rowing 126 hr_z3_max_rowing 139 hr_z4_max_rowing 149"

# Every erg row carries a distance stream beside its watts, one sample a
# second, as a real history's erg rows do, holding the distance its
# monitor gives it through Concept2's formula (`c2`), stepped once a stroke
# and off by up to 0.2 m a stroke (streams). The erg is not a Concept2: its
# watts read `erg_k` times Concept2's formula at the same pace, the median
# one real history's erg rows hold over 19,761 thirty-second stretches, so
# each row's threshold power is erg_k * 2.80 v^3 for its threshold speed v,
# 186 to 232 W.
erg_k=1.095
erg_v="(3.93 + (200 - i) * 0.0015)"
shape_rower() {
  series 1000 Rowing 200 1 4 NULL 0 "$erg_k * 2.8 * $erg_v * $erg_v * $erg_v" "$erg_v" mixed
  echo "UPDATE sess SET c2 = 1 WHERE id BETWEEN 1000 AND 1199;"
  echo "INSERT INTO erg_k_fx (k) VALUES ($erg_k);"
  echo "UPDATE sess SET hr = 1, hro = -19 WHERE sport = 'Rowing' AND day >= date('now', '-120 days');"
  # every tenth erg row listed without the indoor flag, which stride reads
  # as unknown and scores as an erg row
  echo "UPDATE sess SET trn = -1 WHERE sport = 'Rowing' AND id % 10 = 3;"
  # forty erg rows of the months before the strap, each recorded a second
  # time with its distance and no power (`twin`): the same day, length,
  # kind and distance stream, as an erg posts a row its power does not
  # reach Strava with. Strava's API reference lists average_watts and
  # device_watts on an activity with power, and a streams read holds only
  # the streams the activity recorded, so such a row is listed with neither
  # and its streams hold no watts.
  echo "INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn, hro, c2, twin) SELECT id + 3000, sport, day, secs, cruise, hr, NULL, v, kind, hard_s, trn, hro, c2, id FROM sess WHERE id BETWEEN 1040 AND 1079;"
  # a row on the water every week for twenty weeks. Strava lists a boat row
  # as Rowing, the sport type an erg row has, with trainer false. A single
  # scull moves at about 4 m/s at threshold, its distance a GPS's and its
  # altitude the flat water's noise (streams' alt), and its watts an
  # oarlock meter's, read here 20% below the erg's for the same effort:
  # against a reference, oarlock meters read 8 to 48% low (Holt et al.
  # 2021, doi.org/10.3389/fphys.2021.758015). The speed and the 20% are
  # assumptions a real boat row confirms or corrects.
  water_v="(3.93 + (200 - (2 + 7 * i) / 4) * 0.0015)"
  series 3000 Rowing 20 3 7 4.0 0 "0.8 * $erg_k * 2.8 * $water_v * $water_v * $water_v" 4.0 mixed
  echo "UPDATE sess SET trn = 0 WHERE id BETWEEN 3000 AND 3099;"
  streams "id BETWEEN 3000 AND 3099" "watts dist alt moving cadence"
  streams "sport = 'Rowing' AND hr = 0 AND id < 3000" "watts dist moving cadence"
  streams "sport = 'Rowing' AND hr = 1 AND id < 3000" "watts hr dist moving cadence"
  streams "id BETWEEN 4000 AND 4099" "dist moving cadence"
  series 2000 Ride 17 2 7 7.5 1 NULL NULL mixed
  streams "sport = 'Ride'" "hr moving cadence"
}

# every ride hard on purpose, at one power: the flat threshold, and the
# weeks tab's split with no easy time in it
shape_flat() {
  series 1000 Ride 52 1 7 8.0 0 250 NULL hard
  streams "sport = 'Ride'" "watts moving cadence"
  series 2000 WeightTraining 52 3 7 NULL 0 NULL NULL hard
  logs 2000 52 0
  rate "sport = 'WeightTraining'"
}

# the break: six whole calendar months with no session, ending three
# months back; rides with power and timed runs alternate every four days
# on either side of it
gap_end="date('now', 'start of month', '-3 months')"
gap_start="date('now', 'start of month', '-9 months')"
gaps_side() {
  id0=$1 kexpr=$2 dayexpr=$3 p=$4
  cat <<EOF
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE $kexpr),
x AS (SELECT i, $id0 + i AS id FROM k)
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT id, CASE WHEN i % 2 = 0 THEN 'Ride' ELSE 'Run' END, $dayexpr, $secs_of, CASE WHEN i % 2 = 0 THEN 8.0 END, 0,
       CASE WHEN i % 2 = 0 THEN $p END, CASE WHEN i % 2 = 1 THEN 3.4 END, $(kind_of mixed "i / 2"), $(hard_of mixed "i / 2") FROM x;
EOF
}
shape_gaps() {
  gaps_side 1000 "date($gap_end, '+' || ((i + 1) * 4) || ' days') <= date('now')" "date($gap_end, '+' || (i * 4) || ' days')" "200 + i"
  gaps_side 2000 "i < 89" "date($gap_start, '-' || ((i + 1) * 4) || ' days')" "240 - i / 3"
  streams "sport = 'Ride'" "watts moving cadence"
  streams "sport = 'Run'" "dist moving grade cadence"
  # the runs, recorded by a watch's GPS
  gps_runs "sport = 'Run'"
}

# four years of every sport, few enough sessions that the whole history
# syncs inside one quarter-hour's reads
shape_rich() {
  series 10000 Ride 130 1 11 8.2 1 "260 - ((i / 12) % 5) * 9" NULL sparse-varied
  # every third ride indoors on a connected bike, listed as Ride with
  # trainer true, the way an indoor bike's classes post, with the bike's
  # virtual distance at 34 km/h, faster than any road ride; the road rides
  # carry a GPS distance at 25 km/h
  echo "UPDATE sess SET trn = 1, v = 9.4 WHERE sport = 'Ride' AND id % 3 = 0;"
  echo "UPDATE sess SET v = 7.0 WHERE sport = 'Ride' AND trn IS NULL;"
  # the rides' heart rate trails each effort (streams' hrlag), so a 5- or
  # 10-minute all-out block reaches its level a minute in, as a real one
  # does, and is a real test of the rule that admits it to the curve's fit
  streams "sport = 'Ride'" "watts hrlag dist moving cadence"
  series 20000 Run 90 2 16 NULL 1 NULL "4.0 - ((i / 10) % 4) * 0.08" sparse
  # every fifth run on a treadmill, its belt 12% faster than the road at
  # the same effort (shape_phone_runner says why), and every fifth run
  # besides listed without the indoor flag, which stride reads as unknown
  echo "UPDATE sess SET trn = 1, v = v * 1.12 WHERE sport = 'Run' AND id % 5 = 0;"
  echo "UPDATE sess SET trn = -1 WHERE sport = 'Run' AND id % 5 = 1;"
  streams "sport = 'Run'" "dist hr moving grade cadence"
  series 30000 Rowing 60 4 24 3.5 0 "200 + ((i / 8) % 3) * 6" NULL sparse
  streams "sport = 'Rowing'" "watts moving cadence"
  series 40000 Swim 52 6 28 NULL 0 NULL "1.30 + ((i / 6) % 4) * 0.03" sparse
  streams "sport = 'Swim'" "dist moving"
  # Its swims are steady and continuous, as a swimmer swims who never
  # stops at the wall and never swims hard: no laps, no rest, a 1 Hz
  # distance stream at the shape's easy pace throughout. Their pace drifts
  # as a distance swim's does: Lipinska, Allen and Hopkins model 1500 m lap
  # times with a quadratic term in lap number, the first, second,
  # penultimate and last laps faster than the rest, and a lap-time
  # variability of their own (doi.org/10.1123/ijspp.2015-0117). The sizes
  # here are assumptions a real swim confirms or corrects: the start and
  # the finish 4% faster than the middle along a parabola over the swim,
  # and each 50 m within 1.5% either side of that. Every other swim carries
  # a heart rate, held at the swimmer shape's easy swimming level (118 to
  # 122 bpm, under the athlete's land easy level of 128, for the reasons
  # that shape's heart-rate paragraph cites) with up to 6 bpm of noise, in
  # zone 1 to 2 throughout; the rest carry none.
  cat <<'EOF'
CREATE TABLE rich_swim AS
WITH RECURSIVE g(id, t, d, secs, v) AS (
  SELECT id, 0, 0.0, secs, v FROM sess_x WHERE sport = 'Swim'
  UNION ALL
  SELECT id, t + 1,
         d + 0.68 * v
           * (1.0 + 0.04 * (2.0 * t / secs - 1.0) * (2.0 * t / secs - 1.0))
           * (0.985 + (((((id * 7919 + CAST(d / 50 AS INTEGER) * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 31) / 1000.0),
         secs, v
  FROM g WHERE t + 1 < secs)
SELECT id, t, d, 120 + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr FROM g;
INSERT OR REPLACE INTO streams_fx (id, body)
SELECT id, json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(ROUND(d, 1))),
                       'moving', json_object('data', json_group_array(json('true'))))
FROM (SELECT id, t, d FROM rich_swim ORDER BY id, t) GROUP BY id;
UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', (SELECT json_group_array(hr) FROM (SELECT hr FROM rich_swim r WHERE r.id = streams_fx.id ORDER BY t))))
WHERE id IN (SELECT id FROM sess WHERE sport = 'Swim' AND id % 2 = 0);
INSERT OR REPLACE INTO list_patch_fx (id, patch) SELECT id, json_object('distance', ROUND(MAX(d), 1)) FROM rich_swim GROUP BY id;
UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM rich_swim r WHERE r.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM rich_swim r WHERE r.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM sess WHERE sport = 'Swim' AND id % 2 = 0);
EOF
  series 50000 WeightTraining 60 3 24 NULL 1 NULL NULL mixed
  logs 50000 40 1
  rate "sport = 'WeightTraining'"
  series 60000 Yoga 15 5 90 NULL 1 NULL NULL mixed
  series 70000 Walk 20 2 70 1.4 1 NULL NULL mixed
  # gravel rides with no power meter, whose watts are Strava's estimate
  series 80000 GravelRide 12 9 60 6.5 1 NULL NULL mixed
  echo "UPDATE sess SET est_w = 140.0 WHERE id BETWEEN 80000 AND 80099;"
  streams "id BETWEEN 80000 AND 80099" "hr moving"
  # the recording habits: every other indoor ride (each of them easy or
  # moderate) runs on into a second class, and the outdoor runs, those
  # flagged outdoors and those listed without the flag, are recorded by GPS,
  # with a strap that starts late on some and drops out on others
  two_classes "sport = 'Ride' AND trn = 1 AND id % 2 = 1"
  hr_gaps "sport = 'Run' AND COALESCE(trn, 0) <> 1 AND id % 7 = 3" "sport = 'Run' AND COALESCE(trn, 0) <> 1 AND id % 7 = 5"
  gps_runs "sport = 'Run' AND COALESCE(trn, 0) <> 1"
}

# ── the beginner ───────────────────────────────────────────────────────────
# An athlete five months into training who never trains hard: three or four
# sessions a week, every one easy, her heart rate in zones 1 to 3 and never
# above the zone 3 ceiling her zones set (beginner_check holds both).
#
# Zones. She sets them as `stride setup max_hr=` sets them from a maximum,
# and her maximum is Tanaka's age formula, 208 - 0.7 x age (Tanaka,
# Monahan and Seals 2001, J Am Coll Cardiol 37(1):153,
# doi.org/10.1016/S0735-1097(00)01054-8), at 40, so 180 bpm; her age is
# set too, so stride reads her zones as an age formula's.
beginner_age=40
beginner_max_hr=180
#
# Weeks. Twenty-one, the newest the current one; each holds two runs, an
# indoor ride and, in three weeks of four, a lifting session or, in every
# third week, a row on the gym's erg. Ids are 1000 + 2w + j for the runs,
# 2000 + w for the rides, 3000 + w for the rows and 4000 + w for the lifts.
#
# Runs. Couch to 5K, the NHS's beginner programme, starts with a brisk
# 5-minute walk and then 60 s of running and 90 s of walking for 20
# minutes, and ends with a 30-minute run, each session ending with a
# 5-minute walk (nhs.uk/live-well/exercise/running-and-aerobic-exercises/
# get-running-with-couch-to-5k). She follows it from that start to that end
# at her own pace, over the twenty-one weeks in `c25k`'s stages, the
# second run of a week one repeat (or five minutes) longer. She runs at 2.30
# m/s, 0.01 m/s faster each week, and walks at 1.45 m/s; her heart rate
# runs at 145 bpm, 0.15 a week lower, drifting up 3 bpm over the first 30
# minutes, and walks at 122, taking 40 s to move between the two, with up
# to 2 bpm of noise on each sample. Strava lists each as Run, outdoors.
#
# Recording. She records runs, rows and lifts on a Garmin watch set to
# Smart recording, which "records key points where you change direction,
# pace, or heart rate", where Every Second "records points every second"
# (Garmin, Forerunner 230 owner's manual, System Settings, Data Recording
# Settings, www8.garmin.com/manuals/webhelp/forerunner230/EN-US). Strava's
# streams hold the samples the device recorded, so a sample comes 8 to 20
# s after the last on a steady stretch, 1 to 4 s after it one time in six
# (a turn, a change of pace), and 1 s after every change between running
# and walking: a spacing assumed from the manual's rule, which a real
# Smart-mode response confirms or corrects. A run's samples carry time,
# distance, heart rate, cadence (80
# running and 56 walking, steps per foot), positions round a 1,200 m loop
# with up to 3 m of noise, the moving flag (true throughout) and a flat
# grade. A row is listed as Rowing on a machine with a distance and
# streams heart rate alone, at 132 bpm: the manual's topics name a run, a
# ride and training indoors and no rowing profile or stroke rate, so a row
# on the watch holds no stroke and no distance, an assumption a real row
# recorded on such a watch confirms or corrects; a lift streams heart rate alone,
# 100 bpm between sets and 118 in a 45-second set every three minutes.
#
# Rides. On a smart bike whose own app posts each ride with one sample a
# second: Strava lists it as Ride with trainer true and device_watts true,
# its distance the app's virtual 7 m/s. She rides at 60% of a threshold
# that rises from 140 W by 1 W a week, with up to 8 W of noise, her heart
# rate rising from 95 to 124 bpm over 5 minutes and drifting 6 bpm an hour,
# so her watts at the same heart rate climb with the weeks.
#
# Ratings. Every lift but one week in four is rated 4, or 5 in odd weeks,
# and two rows are rated 4; each lift logs four exercises, the dumbbells
# heavier as the weeks go.
#
# Names. Every session of a kind carries one name, as an athlete's do who
# never renames them: the watch's runs "Philadelphia Running", rows "Indoor
# Rowing" and lifts "Strength", and the bike's rides "Morning Ride". The
# names are assumptions in the shape Garmin Connect and Strava give
# untitled activities, which a real export confirms or corrects.
shape_beginner() {
  cat <<'EOF'
CREATE TABLE bw (w INTEGER PRIMARY KEY);
WITH RECURSIVE k(w) AS (SELECT 0 UNION ALL SELECT w + 1 FROM k WHERE w < 20) INSERT INTO bw SELECT w FROM k;
CREATE TABLE c25k (w0 INTEGER, r INTEGER, wk INTEGER, n INTEGER);
INSERT INTO c25k VALUES (0, 60, 90, 8), (2, 90, 120, 6), (4, 180, 90, 5), (6, 300, 120, 4), (8, 480, 120, 3), (10, 600, 90, 2), (12, 1200, 0, 1), (14, 1500, 0, 1), (17, 1800, 0, 1);
-- one row per run: its seconds of running (r) and walking (wk) in each of
-- its n repeats, its two speeds and its running heart rate
CREATE TABLE brun (id INTEGER PRIMARY KEY, w INTEGER, r INTEGER, wk INTEGER, n INTEGER, rv REAL, wv REAL, run_hr REAL);
INSERT INTO brun
SELECT 1000 + 2 * bw.w + jj.j, bw.w, c.r + CASE WHEN c.wk = 0 AND jj.j = 1 THEN 300 ELSE 0 END, c.wk, c.n + CASE WHEN c.wk > 0 AND jj.j = 1 THEN 1 ELSE 0 END,
       2.30 + 0.01 * bw.w, 1.45, 145 - 0.15 * bw.w
FROM bw, (SELECT 0 AS j UNION ALL SELECT 1) jj, c25k c
WHERE c.w0 = (SELECT MAX(w0) FROM c25k WHERE w0 <= bw.w);
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
SELECT id, 'Run', date('now', '-' || ((20 - w) * 7 + CASE (id - 1000) % 2 WHEN 0 THEN 6 ELSE 2 END) || ' days'), 600 + n * (r + wk), NULL, 0, NULL, NULL, 'easy', 0, 0 FROM brun;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
SELECT 2000 + w, 'Ride', date('now', '-' || ((20 - w) * 7 + 4) || ' days'), 1800 + (w % 3) * 900, 7.0, 0, 140 + w, NULL, 'easy', 0, 1 FROM bw;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT CASE WHEN w % 3 = 0 THEN 3000 ELSE 4000 END + w, CASE WHEN w % 3 = 0 THEN 'Rowing' ELSE 'WeightTraining' END,
       date('now', '-' || ((20 - w) * 7 + 1) || ' days'),
       CASE WHEN w % 3 = 0 THEN 1200 + (w % 2) * 600 ELSE 2400 + (w % 2) * 600 END,
       CASE WHEN w % 3 = 0 THEN 2.5 END, 0, NULL, NULL, 'easy', 0
FROM bw WHERE w % 4 <> 3;

-- the Garmin's samples: a run's land 1 s after each change between running
-- and walking, and every session's come 8 to 20 s apart, or 1 to 4 s one
-- time in six
CREATE TABLE bt (id INTEGER, i INTEGER, t INTEGER, PRIMARY KEY (id, i));
WITH RECURSIVE g(id, i, t, secs, r, c, me) AS (
  SELECT s.id, 0, 0, s.secs, COALESCE(b.r, 0), COALESCE(b.r + b.wk, 1), CASE WHEN b.id IS NULL THEN 0 ELSE 300 + b.n * (b.r + b.wk) END
  FROM sess s LEFT JOIN brun b ON b.id = s.id WHERE s.sport IN ('Run', 'Rowing', 'WeightTraining')
  UNION ALL
  SELECT id, i + 1,
         MIN(t + CASE WHEN ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 12) % 6 = 0
                      THEN 1 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 4
                      ELSE 8 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 END,
             CASE WHEN me = 0 OR t >= me THEN secs WHEN t < 300 THEN 301
                  ELSE t - (t - 300) % c + CASE WHEN (t - 300) % c < r THEN r ELSE c END + 1 END,
             secs),
         secs, r, c, me
  FROM g WHERE t < secs)
INSERT INTO bt (id, i, t) SELECT id, i, t FROM g;

-- each sample's heart rate, and a run's distance, cadence and position
CREATE TABLE bsmp AS
WITH x AS (SELECT p.id, p.i, p.t, s.sport, b.r, b.wk, b.n, b.rv, b.wv, b.run_hr, b.r + b.wk AS c, 300 + b.n * (b.r + b.wk) AS me,
                  ((((p.id * 7919 + p.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) AS h
           FROM bt p JOIN sess s ON s.id = p.id LEFT JOIN brun b ON b.id = p.id),
y AS (SELECT *, (t - 300) / c AS k, (t - 300) % c AS ph,
             CASE WHEN r IS NULL THEN sport WHEN t < 300 THEN 'warm' WHEN t >= me THEN 'cool' WHEN (t - 300) % c < r THEN 'run' ELSE 'walk' END AS seg FROM x),
z AS (SELECT *, CASE seg WHEN 'cool' THEN me WHEN 'run' THEN 300 + k * c WHEN 'walk' THEN 300 + k * c + r ELSE 0 END AS s0,
             CASE seg WHEN 'cool' THEN n * r WHEN 'run' THEN k * r + ph WHEN 'walk' THEN (k + 1) * r ELSE 0 END AS run_s,
             run_hr + 3.0 * MIN(t / 1800.0, 1.0) AS rh FROM y),
v AS (SELECT id, i, t, seg,
             CAST(ROUND(CASE seg
               WHEN 'run' THEN 122 + (rh - 122) * MIN((t - s0) / 40.0, 1.0)
               WHEN 'warm' THEN 92 + 30 * MIN(t / 60.0, 1.0)
               WHEN 'walk' THEN rh + (122 - rh) * MIN((t - s0) / 40.0, 1.0)
               WHEN 'cool' THEN rh + (122 - rh) * MIN((t - s0) / 40.0, 1.0)
               WHEN 'Rowing' THEN 92 + 40 * MIN(t / 120.0, 1.0)
               ELSE CASE WHEN t % 180 < 45 THEN 118 ELSE 100 END END) AS INTEGER) + h % 5 - 2 AS hr,
             CASE WHEN r IS NULL THEN NULL ELSE ROUND(rv * run_s + wv * (t - run_s), 1) END AS d
      FROM z)
SELECT v.*, v.d - 1200 * CAST(v.d / 1200 AS INTEGER) AS lap_m,
       ((((id * 313 + t * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS jx,
       ((((id * 571 + t * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS jy
FROM v;

INSERT INTO streams_fx (id, body)
SELECT b.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
                                 'heartrate', json_object('data', json_group_array(hr)),
                                 'cadence', json_object('data', json_group_array(CASE seg WHEN 'run' THEN 80 ELSE 56 END)),
                                 'latlng', json_object('data', json_group_array(json_array(
                                    ROUND(39.97 + (CASE WHEN lap_m < 400 THEN 0 WHEN lap_m < 600 THEN lap_m - 400 WHEN lap_m < 1000 THEN 200 ELSE 1200 - lap_m END + jy) / 111320.0, 6),
                                    ROUND(-75.19 + (CASE WHEN lap_m < 400 THEN lap_m WHEN lap_m < 600 THEN 400 WHEN lap_m < 1000 THEN 1000 - lap_m ELSE 0 END + jx) / 85200.0, 6)))),
                                 'moving', json_object('data', json_group_array(json('true'))),
                                 'grade_smooth', json_object('data', json_group_array(0.0)))
              FROM (SELECT * FROM bsmp s WHERE s.id = b.id ORDER BY i))
FROM brun b;
INSERT INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
                                 'moving', json_object('data', json_group_array(json('true'))))
              FROM (SELECT * FROM bsmp s WHERE s.id = x.id ORDER BY i))
FROM sess x WHERE x.sport IN ('Rowing', 'WeightTraining');

-- the rides, one sample a second
CREATE TABLE bride AS
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 3600)
SELECT x.id, s.t,
       CAST(ROUND(x.p * 0.6) AS INTEGER) + (((((s.t * s.t) % 65521 * 7919 + x.id * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS watts,
       CAST(ROUND(95 + (29 + 6.0 * s.t / 3600) * MIN(s.t / 300.0, 1.0)) AS INTEGER) + ((((x.id * 313 + s.t * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 5 - 2 AS hr,
       84 + ((((x.id * 571 + s.t * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 5 AS cad
FROM sess x JOIN s ON s.t < x.secs WHERE x.sport = 'Ride';
INSERT INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'watts', json_object('data', json_group_array(watts)),
                                 'heartrate', json_object('data', json_group_array(hr)), 'cadence', json_object('data', json_group_array(cad)),
                                 'distance', json_object('data', json_group_array(ROUND(7.0 * t, 1))),
                                 'moving', json_object('data', json_group_array(json('true'))))
              FROM (SELECT * FROM bride r WHERE r.id = x.id ORDER BY t))
FROM sess x WHERE x.sport = 'Ride';

-- the listing's distance, watts and heart rate, which the samples fix; a
-- device's average heart rate is over time, so each sample holds until the
-- next
CREATE TABLE bhr AS
SELECT id, hr, COALESCE(LEAD(t) OVER (PARTITION BY id ORDER BY t), t + 1) - t AS dt FROM bsmp
UNION ALL
SELECT id, hr, 1 FROM bride;
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('average_heartrate', ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1), 'max_heartrate', MAX(hr) + 0.0) FROM bhr GROUP BY id;
UPDATE list_patch_fx SET patch = json_set(patch, '$.distance', (SELECT d FROM bsmp s WHERE s.id = list_patch_fx.id ORDER BY i DESC LIMIT 1))
WHERE id IN (SELECT id FROM brun);
UPDATE list_patch_fx SET patch = json_set(patch, '$.average_watts', (SELECT ROUND(AVG(watts), 1) FROM bride r WHERE r.id = list_patch_fx.id),
                                         '$.weighted_average_watts', (SELECT ROUND(AVG(watts) * 1.02, 1) FROM bride r WHERE r.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM sess WHERE sport = 'Ride');
UPDATE list_patch_fx SET patch = json_set(patch, '$.name', (SELECT CASE sport WHEN 'Run' THEN 'Philadelphia Running' WHEN 'Ride' THEN 'Morning Ride' WHEN 'Rowing' THEN 'Indoor Rowing' ELSE 'Strength' END FROM sess WHERE sess.id = list_patch_fx.id));
INSERT OR REPLACE INTO rates_fx (id, rpe)
SELECT id, CASE WHEN (id - 4000) % 2 = 1 THEN 5 ELSE 4 END FROM sess WHERE sport = 'WeightTraining' AND (id - 4000) % 4 <> 2
UNION ALL
SELECT id, 4 FROM sess WHERE id IN (3000, 3012);
EOF
  for w in 1 2 4 5 8 10 13 14 16 17 20; do
    log $((4000 + w)) "Goblet Squat:$((8 + w / 2)):10" "Dumbbell Row:$((6 + w / 4)):10" "Dumbbell Bench Press:$((6 + w / 4)):10" "Glute Bridge:0:12"
  done
}

# ── the indoor runner ──────────────────────────────────────────────────────
# The beginner, her runs of the last four weeks moved onto a treadmill for
# the winter: everything shape_beginner builds, the same Couch to 5K at the
# same speeds and heart rate on the same Garmin in Smart recording, and her
# rides, rows and lifts as they are. Garmin records a run with GPS off as
# "Treadmill Running", its speed and distance from the watch's
# accelerometer, which the manual says calibrates itself and grows more
# accurate after a few outdoor runs with GPS (Forerunner 230 owner's
# manual, Training Indoors, www8.garmin.com/manuals/webhelp/forerunner230/
# EN-US), so the treadmill's speed here is her outdoor speed, an assumption
# a real treadmill run's distance confirms or corrects. Strava lists each as
# Run with trainer true, with time, distance, heart rate and cadence
# samples and no positions or grade. Ids are the beginner's.
shape_indoor_runner() {
  shape_beginner
  cat <<'EOF'
UPDATE sess SET trn = 1 WHERE id IN (SELECT id FROM brun WHERE w >= 17);
UPDATE streams_fx SET body = json_remove(body, '$.latlng', '$.grade_smooth') WHERE id IN (SELECT id FROM brun WHERE w >= 17);
UPDATE list_patch_fx SET patch = json_set(patch, '$.name', 'Treadmill Running') WHERE id IN (SELECT id FROM brun WHERE w >= 17);
EOF
}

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
# its running speed. And the runs of her last four weeks ran a larger
# share of their time than those of her first four by more than 30
# points, the progress Couch to 5K builds. Her rows, which her watch
# records with heart rate alone, are read by nothing and store the
# reason, no signal. Prints one line per difference, nothing when all
# agree.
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

# ── the swimmer ────────────────────────────────────────────────────────────
# Swims in a pool and in open water, built in the shapes Strava returns
# them, each shape's assumption beside the SQL that builds it with its
# source. The swimmer's critical swim speed (CSS) is 1.10 m/s, 1:31 per
# 100 m, the same in every pool and every week, and every pace below is an
# offset from it in seconds per 100 m: easy CSS + 12, steady CSS + 6, pull
# CSS + 8, and in a set the 100s CSS - 2, the 200s CSS - 3 and the 400s
# CSS - 1. Swim Smooth defines CSS as "the pace you can sustain over 1500m
# at max effort", calculated "using a 400m and 200m time trial", with
# "Easy efforts (CSS +8-10s)", "Steady efforts (CSS +6s), e.g. 10x400m with
# 30s rest" and "Hard zone work at CSS pace", such as a set of 100s, 200s,
# 300s and a 400 (blog.swimsmooth.com/p/understanding-training-zones). The
# set's paces faster than CSS, shorter repeats swum faster, are an
# assumption that page does not settle; under the critical speed model
# below each repeat is well inside what the swimmer can hold (a 200 at
# CSS - 3 for 176 s of the 533 s it could last, a 400 at CSS - 1 for 360 s
# of 1,634). A test's two all-out swims follow that model, speed = CS +
# D'/t, with CS 1.10 m/s and D' 20 m, so a 400 m takes 345 s and a 200 m
# 164 s, and TrainingPeaks' critical velocity, (400 - 200) / (t400 -
# t200), reads 1.10 m/s back from them
# (trainingpeaks.com/learn/articles/calculating-swimming-tss-score/). The
# same formula through a set's fastest 400 and 200, 200 / (360 - 176),
# reads 1.087 m/s. A swim's speed in m/s is the same in a yards pool as in
# a metres one.
#
# Sport type. Strava's API reference lists `Swim` as the only swimming
# value of SportType (developers.strava.com/swagger/sport_type.json), and
# its help centre's list of sport types names no other
# (support.strava.com/en-us/articles/15402005), so a pool swim and an
# open-water swim are both listed as `Swim`. What tells them apart is GPS:
# "Indoor swims on Strava will not display a map; instead, a laps view will
# be displayed", while an outdoor swim is recorded with GPS and shows a map
# (support.strava.com/en-us/articles/15401830-swim-activities-on-strava). A
# pool swim's route read here finds no `latlng` stream; an open-water
# swim's finds one.
#
# Pool swims. Garmin calls a length "one trip down the pool" and an
# interval "one or more consecutive lengths. A new interval starts after a
# rest" (www8.garmin.com/manuals/webhelp/marqexpedition, swim terms). Strava
# computes a pool swim's distance by "adding up the lap distances" and its
# moving time by adding the timer time of each lap "more than zero yards"
# (the swim article above), so the device's laps reach Strava with a rest
# as a lap of no distance whose timer time is the rest's: here every run of
# lengths between two rests is one lap, easy and hard lengths alike, and
# every rest another, laps carrying the Lap model's fields
# (developers.strava.com/swagger/lap.json; no cadence or pace zone, since
# no stroke or zone data is built), and the listing's distance and moving
# time are the laps' sums. The stream follows a pool swim's time and
# distance streams quoted on Strava's developer forum
# (communityhub.strava.com/developers-api-7/how-to-interpret-detailed-activity-data-from-activity-streams-1849):
# time [0, 28, 57, 85, ...] and distance [0, 25, 50, 75, ...], one sample
# per length; across a 41 s rest after 400 m it reads 400 at 404 s, 412.5
# at 446 s and 425 at 479 s, so a rest has no sample of its own, and the
# sample at its end reads half a length on; and it ends [..., 4287, 4299]
# with [..., 3200, 3200], a last sample after the last length with the
# distance held. That is one device's swim, and a real swim from another
# device confirms or corrects it. The moving flag is true on every sample
# that gains distance and on the first, and false on the last, an
# assumption the reference does not settle: MovingStream is booleans and
# says no more.
#
# Pool sessions, three a week for half a year, in 25 m and in 25 yd
# (22.86 m) pools: sets (400 easy; 10 x 100 at CSS - 2 on 15 s rest; 4 x 200
# at CSS - 3 on 20 s rest; 2 x 400 at CSS - 1 on 30 s rest; 200 easy), an
# endurance swim (300 easy, 1,500 steady, 4 x 100 pull on 15 s rest, 200
# easy), once a month a 1,500 at CSS in its place, and every seventh week a
# CSS test in place of the yards sets (400 easy, 60 s rest, 400 all-out,
# 300 s rest, 200 all-out, 200 easy), in metres and in yards in turn.
# Distances are in the pool's own unit: a 100 in a yards pool is four
# lengths, 91.44 m.
#
# Open water. Suunto: "GPS signal will be lost every time the watch is
# underwater as the signal does not travel under the surface of the water"
# (suunto.com, how-to-get-more-accurate-open-water-swim-tracking). DC
# Rainmaker's test: the watch regains a fix "for about 1 second" each time
# the arm clears the water, raw points can be "perhaps 10 meters
# incorrect", and recent watches read a swim's distance within 1 to 3%
# while older ones were 15 to 20% out, partly from phantom out-and-back
# trips (dcrainmaker.com/2021/08/massive-openwater-accuracy.html). So a
# sample comes every 1 to 3 s; in every 30 s the fix is lost for 2 to 15 s,
# the distance and position holding and then jumping on at the next fix;
# each position is up to 8 m off the line swum; and half the swims read 3%
# more distance than was swum, the zig-zag a track adds. The distance
# stream is the device's, not recomputed from the positions, and the
# moving flag is true throughout (Strava reads an outdoor swim's moving time
# from GPS, the swim article above). Open water is swum weekly for twelve
# weeks, a steady swim of 30 to 50 minutes at CSS + 6 or a varied one (10
# minutes easy, five times 3 minutes at CSS and 2 easy, 10 minutes easy);
# each is one lap, as the reference's sample lists one.
#
# Heart rate. A wrist sensor under water reads low: against a chest strap,
# a Polar M600 at the wrist read maximal and mean heart rate significantly
# lower, with limits of agreement of -53.0 to 33.9 bpm (Olstad and Zinner
# 2020, doi.org/10.1371/journal.pone.0231522), and maximal heart rate
# swimming was 6.7 +/- 5.3 bpm below running (Olstad et al. 2019,
# doi.org/10.3390/sports7110235). Half the swims carry a heart rate, held
# a little under the levels the other shapes' sessions on land hold (easy
# 128, moderate 152, hard 174): easy 118 to 122, steady 134 to 142, sets
# 146 to 150, efforts at CSS 158 to 160, and 166 to 172 on repeats faster
# than CSS, which end above the Z3 ceiling of 158 as a hard effort does,
# with up to 6 bpm of noise on each sample; the rest carry none, and half
# of those are rated.
shape_swimmer() {
  cat <<'EOF'
CREATE TABLE plan_fx (plan TEXT, j INTEGER, reps INTEGER, lengths INTEGER, off REAL, maxeff INTEGER, rest INTEGER, after INTEGER, hb INTEGER);
INSERT INTO plan_fx VALUES
  ('sets', 0, 1, 16, 12, 0, 0, 30, 120), ('sets', 1, 10, 4, -2, 0, 15, 30, 150), ('sets', 2, 4, 8, -3, 0, 20, 30, 168), ('sets', 3, 2, 16, -1, 0, 30, 30, 166), ('sets', 4, 1, 8, 12, 0, 0, 0, 118),
  ('steady', 0, 1, 12, 12, 0, 0, 30, 120), ('steady', 1, 1, 60, 6, 0, 0, 60, 142), ('steady', 2, 4, 4, 8, 0, 15, 30, 138), ('steady', 3, 1, 8, 12, 0, 0, 0, 118),
  ('tempo', 0, 1, 16, 12, 0, 0, 60, 120), ('tempo', 1, 1, 60, 0, 0, 0, 120, 160), ('tempo', 2, 1, 8, 12, 0, 0, 0, 118),
  ('css', 0, 1, 16, 12, 0, 0, 60, 120), ('css', 1, 1, 16, 0, 1, 0, 300, 170), ('css', 2, 1, 8, 0, 1, 0, 60, 172), ('css', 3, 1, 8, 12, 0, 0, 0, 118);
CREATE TABLE pool_fx (id INTEGER PRIMARY KEY, day TEXT, pool_m REAL, hr INTEGER, plan TEXT);
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 78),
x AS (SELECT i, i / 3 AS w, i % 3 AS s FROM k)
INSERT INTO pool_fx (id, day, pool_m, hr, plan)
SELECT 1000 + i, date('now', '-' || (1 + w * 7 + s * 2) || ' days'),
       CASE WHEN s = 1 AND (w % 7 <> 3 OR (w / 7) % 2 = 1) THEN 22.86 ELSE 25.0 END,
       CASE WHEN i % 2 = 0 THEN 1 ELSE 0 END,
       CASE WHEN s = 1 AND w % 7 = 3 THEN 'css' WHEN s = 2 AND w % 4 = 1 THEN 'tempo' WHEN s = 2 THEN 'steady' ELSE 'sets' END
FROM x;
EOF
  swim_unrested
  cat <<'EOF'
-- one row per interval, in order (k), with its speed, its seconds and the
-- rest after it; t0 is when it starts and d0 the distance before it
CREATE TABLE rep_fx AS
WITH RECURSIVE n(r) AS (SELECT 0 UNION ALL SELECT r + 1 FROM n WHERE r < 9),
a AS (SELECT p.id, p.pool_m, f.j, n.r, f.lengths, f.hb, f.lengths * p.pool_m AS dist,
             CASE WHEN f.maxeff = 1 THEN f.lengths * p.pool_m * 1.10 / (f.lengths * p.pool_m - 20.0) ELSE 100.0 / (100.0 / 1.10 + f.off) END AS v,
             CASE WHEN n.r = f.reps - 1 THEN f.after ELSE f.rest END AS rest_after
      FROM pool_fx p JOIN plan_fx f ON f.plan = p.plan JOIN n ON n.r < f.reps),
b AS (SELECT *, dist / v AS dur, row_number() OVER (PARTITION BY id ORDER BY j, r) AS k FROM a)
SELECT *, COALESCE(SUM(dur + rest_after) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS t0,
       COALESCE(SUM(dist) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS d0,
       k = MAX(k) OVER (PARTITION BY id) AS last
FROM b;
EOF
  pool_laps
  swim_one_lap
  cat <<'EOF'
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, stopped)
SELECT p.id, 'Swim', p.day, (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0), NULL, 0, NULL, NULL,
       CASE p.plan WHEN 'sets' THEN 'moderate' WHEN 'steady' THEN 'easy' ELSE 'hard' END, 0,
       (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist = 0)
FROM pool_fx p;

CREATE TABLE ow_fx (id INTEGER PRIMARY KEY, day TEXT, secs INTEGER, varied INTEGER, zig REAL, hr INTEGER);
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 12)
INSERT INTO ow_fx (id, day, secs, varied, zig, hr)
SELECT 3000 + i, date('now', '-' || (62 + i * 7) || ' days'),
       CASE WHEN i % 2 = 1 THEN 2700 ELSE 1800 + ((i / 2) % 3) * 600 END,
       i % 2, CASE WHEN i % 4 IN (1, 2) THEN 1.03 ELSE 1.0 END, CASE WHEN (i / 2) % 2 = 0 THEN 1 ELSE 0 END
FROM k;
-- the swum distance after e seconds: steady at CSS + 6, or easy at CSS + 12
-- with five 3-minute efforts at CSS from the tenth minute, 2 minutes apart
CREATE TABLE ow_smp AS
WITH RECURSIVE g(id, i, e, last) AS (
  SELECT id, 0, 0, secs FROM ow_fx
  UNION ALL
  SELECT id, i + 1, MIN(e + 1 + ((((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 3, last), last FROM g WHERE e < last),
f AS (SELECT g.id, g.i, g.e, (g.e / 30) * 30 + ((((g.id * 131 + (g.e / 30) * 7177 + 99) * 2654435761) % 4294967296) >> 20) % 10 AS lo,
             2 + ((((g.id * 977 + (g.e / 30) * 4513 + 7) * 2654435761) % 4294967296) >> 20) % 14 AS ln FROM g),
h AS (SELECT f.id, f.i, f.e, CASE WHEN f.e > f.lo AND f.e <= f.lo + f.ln THEN f.lo ELSE f.e END AS fix FROM f),
m AS (SELECT h.*, o.varied, o.zig, o.hr AS has_hr,
             CASE WHEN o.varied = 1 THEN 100.0 / (100.0 / 1.10 + 12) * h.fix
                    + (1.10 - 100.0 / (100.0 / 1.10 + 12)) * (MIN(MAX(h.fix - 600, 0), 180) + MIN(MAX(h.fix - 900, 0), 180) + MIN(MAX(h.fix - 1200, 0), 180) + MIN(MAX(h.fix - 1500, 0), 180) + MIN(MAX(h.fix - 1800, 0), 180))
                  ELSE 100.0 / (100.0 / 1.10 + 6) * h.fix END AS swum,
             CASE WHEN o.varied = 1 AND h.e >= 600 AND h.e < 2100 AND (h.e - 600) % 300 < 180 THEN 158 WHEN o.varied = 1 THEN 122 ELSE 134 END AS hb
      FROM h JOIN ow_fx o ON o.id = h.id)
SELECT id, i, e, ROUND(swum * zig, 1) AS d, swum, fix,
       hb + ((((id * 7919 + e * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr,
       ((((id * 313 + fix * 2731 + 5) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS jx,
       ((((id * 571 + fix * 1453 + 3) * 2654435761) % 4294967296) >> 20) % 17 - 8 AS jy
FROM m;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT id, 'Swim', day, secs, NULL, 0, NULL, NULL, CASE WHEN varied = 1 THEN 'moderate' ELSE 'easy' END, 0 FROM ow_fx;

-- the open-water streams, with their positions, swum out and back along a
-- 500 m line 20 m apart in a lake, and the heart rate where the swim has one
INSERT INTO streams_fx (id, body)
SELECT o.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
                                 'moving', json_object('data', json_group_array(json('true'))),
                                 'latlng', json_object('data', json_group_array(json_array(
                                    ROUND(41.9 + (CASE WHEN CAST(swum / 500 AS INTEGER) % 2 = 0 THEN 0 ELSE 20 END + jy) / 111320.0, 6),
                                    ROUND(-87.59 + (CASE WHEN CAST(swum / 500 AS INTEGER) % 2 = 0 THEN swum - 500 * CAST(swum / 500 AS INTEGER) ELSE 500 - (swum - 500 * CAST(swum / 500 AS INTEGER)) END + jx) / 82920.0, 6)))))
              FROM (SELECT e, d, swum, jx, jy FROM ow_smp s WHERE s.id = o.id ORDER BY i))
FROM ow_fx o;
UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', (SELECT json_group_array(hr) FROM (SELECT hr FROM ow_smp s WHERE s.id = streams_fx.id ORDER BY i))))
WHERE id IN (SELECT id FROM ow_fx WHERE hr = 1);

-- the open-water laps, as the reference's Lap model, and the listing's
-- distance and heart rate, which the lap and the stream fix
INSERT INTO laps_fx (id, body)
SELECT o.id, json_array(json_object('id', o.id * 1000 + 1, 'resource_state', 2, 'name', 'Lap 1',
                     'activity', json_object('id', o.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
                     'elapsed_time', o.secs, 'moving_time', o.secs,
                     'start_date', o.day || 'T07:30:00Z', 'start_date_local', o.day || 'T07:30:00Z',
                     'distance', (SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1),
                     'start_index', 0, 'end_index', (SELECT MAX(i) FROM ow_smp s WHERE s.id = o.id), 'total_elevation_gain', 0.0,
                     'average_speed', ROUND((SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1) / o.secs, 3),
                     'max_speed', ROUND(1.10 * o.zig, 3), 'lap_index', 1, 'split', 1))
FROM ow_fx o;
INSERT INTO list_patch_fx (id, patch)
SELECT o.id, json_object('distance', (SELECT d FROM ow_smp s WHERE s.id = o.id ORDER BY i DESC LIMIT 1)) FROM ow_fx o;
UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM ow_smp s WHERE s.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM ow_smp s WHERE s.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM ow_fx WHERE hr = 1);
EOF
  pool_fixtures
  rate "id IN (SELECT id FROM pool_fx WHERE hr = 0 AND id % 4 = 1 UNION ALL SELECT id FROM ow_fx WHERE hr = 0 AND id % 4 = 2)"
}

# A pool swim's samples and laps, from `rep_fx`, one row per interval in its
# order (k), with its pool, lengths, speed, seconds, heart rate and the rest
# after it, t0 when it starts and d0 the distance before it, and `last` on
# the final one: the samples as the swimmer's paragraph on pool swims gives
# them, and each interval a lap, with the rest after it a lap of its own.
pool_laps() {
  cat <<'EOF'
-- the stream's samples: the start, the end of every length, half a length
-- on a second after every rest, and the distance held 12 s after the last
-- length
CREATE TABLE pool_smp AS
WITH RECURSIVE q(q) AS (SELECT 1 UNION ALL SELECT q + 1 FROM q WHERE q < 60),
s AS (
  SELECT id, 0 AS t, 0.0 AS d, hb, 'start' AS what FROM rep_fx WHERE k = 1
  UNION ALL
  SELECT r.id, CAST(ROUND(r.t0 + CASE WHEN q.q = r.lengths THEN r.dur ELSE q.q * r.pool_m / r.v END) AS INTEGER), r.d0 + q.q * r.pool_m, r.hb, 'length' FROM rep_fx r JOIN q ON q.q <= r.lengths
  UNION ALL
  SELECT id, CAST(ROUND(t0 + dur + rest_after) AS INTEGER) + 1, d0 + dist + pool_m / 2, hb - 10, 'rest' FROM rep_fx WHERE rest_after > 0 AND NOT last
  UNION ALL
  SELECT id, CAST(ROUND(t0 + dur) AS INTEGER) + 12, d0 + dist, hb - 10, 'end' FROM rep_fx WHERE last)
SELECT id, row_number() OVER (PARTITION BY id ORDER BY t) - 1 AS i, t, d, what,
       hb + ((((id * 7919 + t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 13 - 6 AS hr
FROM s;
-- the laps: each interval, then the rest after it as a lap of its own
CREATE TABLE pool_lap AS
WITH l AS (
  SELECT id, 2 * k - 1 AS ord, CAST(ROUND(t0) AS INTEGER) AS ts, CAST(ROUND(t0 + dur) AS INTEGER) + CASE WHEN last THEN 12 ELSE 0 END AS te, dist, v FROM rep_fx
  UNION ALL
  SELECT id, 2 * k, CAST(ROUND(t0 + dur) AS INTEGER), CAST(ROUND(t0 + dur + rest_after) AS INTEGER), 0.0, 0.0 FROM rep_fx WHERE rest_after > 0 AND NOT last)
SELECT l.id, row_number() OVER (PARTITION BY l.id ORDER BY l.ord) AS n, l.ts, l.te, l.dist, l.v,
       (SELECT MAX(i) FROM pool_smp s WHERE s.id = l.id AND s.t <= l.ts + CASE WHEN l.dist > 0 THEN 1 ELSE 0 END) AS si,
       (SELECT MAX(i) FROM pool_smp s WHERE s.id = l.id AND s.t <= l.te + CASE WHEN l.dist > 0 THEN 0 ELSE 1 END) AS ei
FROM l;
EOF
}

# What the mock serves for every pool swim in `pool_fx` (id, day, pool_m,
# hr), from its samples and laps: the stream's time, distance and moving
# flag, its heart rate where the swim has one, its laps as the reference's
# Lap model, and the listing's distance and heart rate, which the laps and
# the stream fix.
pool_fixtures() {
  cat <<'EOF'
INSERT INTO streams_fx (id, body)
SELECT p.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
                                 'moving', json_object('data', json_group_array(json(CASE WHEN what = 'end' THEN 'false' ELSE 'true' END))))
              FROM (SELECT t, d, what FROM pool_smp s WHERE s.id = p.id ORDER BY i))
FROM pool_fx p;
UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', (SELECT json_group_array(hr) FROM (SELECT hr FROM pool_smp s WHERE s.id = streams_fx.id ORDER BY i))))
WHERE id IN (SELECT id FROM pool_fx WHERE hr = 1);
INSERT INTO laps_fx (id, body)
SELECT p.id, (SELECT json_group_array(json(lap)) FROM (
  SELECT json_object('id', l.id * 1000 + l.n, 'resource_state', 2, 'name', 'Lap ' || l.n,
                     'activity', json_object('id', l.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
                     'elapsed_time', l.te - l.ts, 'moving_time', l.te - l.ts,
                     'start_date', strftime('%Y-%m-%dT%H:%M:%SZ', p.day || ' 07:30:00', '+' || l.ts || ' seconds'),
                     'start_date_local', strftime('%Y-%m-%dT%H:%M:%SZ', p.day || ' 07:30:00', '+' || l.ts || ' seconds'),
                     'distance', ROUND(l.dist, 2), 'start_index', l.si, 'end_index', l.ei, 'total_elevation_gain', 0.0,
                     'average_speed', ROUND(l.dist / (l.te - l.ts), 3), 'max_speed', ROUND(l.v, 3), 'lap_index', l.n, 'split', l.n) AS lap
  FROM pool_lap l WHERE l.id = p.id ORDER BY l.n))
FROM pool_fx p;
INSERT INTO list_patch_fx (id, patch)
SELECT p.id, json_object('distance', ROUND((SELECT SUM(dist) FROM pool_lap l WHERE l.id = p.id), 1)) FROM pool_fx p;
UPDATE list_patch_fx SET patch = json_set(patch, '$.average_heartrate', (SELECT ROUND(AVG(hr), 1) FROM pool_smp s WHERE s.id = list_patch_fx.id), '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM pool_smp s WHERE s.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM pool_fx WHERE hr = 1);
EOF
}

# ── the easy swimmer ───────────────────────────────────────────────────────
# An adult who swims easy laps twice a week for twenty-two weeks in a 25 m
# pool and never swims hard or tests: a 200 m warm-up, repeats of 100 m or,
# on alternate swims, 200 m, then a 100 m cool-down, resting at the wall
# between every two, the repeats growing from four 100s or two 200s to ten
# and five over the weeks. She swims her repeats at 0.72 m/s, 0.002 m/s
# faster each week (2:19 to 2:12 per 100 m), the warm-up at 0.96 of that and
# the cool-down at 0.94; she rests 40 to 120 s after each repeat, and once a
# swim, after the middle one, 3 to 4 minutes. A chest strap that reads under
# water is on every third swim: 112 bpm in the warm-up, 120 to 123 in the
# repeats and 110 in the cool-down, 10 lower at the wall, with up to 6 bpm of
# noise, in zones 1 and 2 throughout; she rates none. The paces and heart
# rates are assumptions a real easy swimmer's history confirms or corrects.
# Every pool swim is recorded as the swimmer's pool swims are, a sample per
# length and a lap per interval and per rest (the swimmer's paragraph on
# pool swims cites each part), so the swimmer's swim and lap checks hold
# her pool swims too; her lengths take about 35 s, so her pool streams'
# samples fall more than 30 s apart.
#
# In her last six weeks she also swims three times in a lake, 30 minutes
# at 0.75 m/s, on a watch in a battery-saving mode. Garmin's UltraTrac
# "records track points and sensor data less frequently", one point a
# minute by default and an interval the athlete may set
# (www8.garmin.com/manuals/webhelp/fenix2, About UltraTrac); these swims
# record a sample every 150 s, an interval set longer, past the 120 s a
# pool length may last, an assumption a real recording confirms or
# corrects. Each is listed as `Swim` with a route holding positions, as
# the swimmer's open-water swims are, and one lap, with no heart rate.
shape_easy_swimmer() {
  cat <<'EOF'
CREATE TABLE pool_fx (id INTEGER PRIMARY KEY, day TEXT, pool_m REAL, hr INTEGER, plan TEXT);
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 44)
INSERT INTO pool_fx (id, day, pool_m, hr, plan)
SELECT 1000 + i, date('now', '-' || ((21 - i / 2) * 7 + CASE i % 2 WHEN 0 THEN 4 ELSE 1 END) || ' days'), 25.0,
       CASE WHEN i % 3 = 0 THEN 1 ELSE 0 END, CASE WHEN i % 2 = 0 THEN '100s' ELSE '200s' END
FROM k;
-- one row per interval: the warm-up (j 0), each repeat (j 1, r its
-- number) and the cool-down (j 2), with its lengths, speed and heart rate
-- and the rest after it
CREATE TABLE es_int AS
WITH RECURSIVE n(r) AS (SELECT 0 UNION ALL SELECT r + 1 FROM n WHERE r < 11),
p AS (SELECT id, pool_m, plan, 0.72 + 0.002 * ((id - 1000) / 2) AS v,
             CASE plan WHEN '100s' THEN 4 + ((id - 1000) / 2) * 6 / 21 ELSE 2 + ((id - 1000) / 2) * 3 / 21 END AS reps
      FROM pool_fx)
SELECT id, pool_m, 0 AS j, 0 AS r, 8 AS lengths, v * 0.96 AS v, 112 AS hb, 60 + (id * 7) % 31 AS rest_after FROM p
UNION ALL
SELECT p.id, p.pool_m, 1, n.r, CASE p.plan WHEN '100s' THEN 4 ELSE 8 END, p.v, 120 + p.id % 4,
       CASE WHEN n.r = p.reps / 2 THEN 180 + (p.id * 13) % 61 ELSE 40 + ((((p.id * 7919 + n.r * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 81 END
FROM p JOIN n ON n.r < p.reps
UNION ALL
SELECT id, pool_m, 2, 0, 4, v * 0.94, 110, 0 FROM p;
CREATE TABLE rep_fx AS
WITH b AS (SELECT *, lengths * pool_m AS dist, lengths * pool_m / v AS dur, row_number() OVER (PARTITION BY id ORDER BY j, r) AS k FROM es_int)
SELECT *, COALESCE(SUM(dur + rest_after) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS t0,
       COALESCE(SUM(dist) OVER (PARTITION BY id ORDER BY k ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS d0,
       k = MAX(k) OVER (PARTITION BY id) AS last
FROM b;
EOF
  pool_laps
  cat <<'EOF'
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, stopped)
SELECT p.id, 'Swim', p.day, (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist > 0), NULL, 0, NULL, NULL, 'easy', 0,
       (SELECT SUM(te - ts) FROM pool_lap l WHERE l.id = p.id AND l.dist = 0)
FROM pool_fx p;
-- no open water: the swim and lap checks read these and find nothing
CREATE TABLE ow_fx (id INTEGER PRIMARY KEY, day TEXT, secs INTEGER, varied INTEGER, zig REAL, hr INTEGER);
CREATE TABLE ow_smp (id INTEGER, i INTEGER, e INTEGER, d REAL);
EOF
  pool_fixtures
  cat <<'EOF'
-- three lake swims on the older watch: 30 minutes at 0.75 m/s, a sample
-- every 150 s along a line in a lake, one lap, no heart rate
CREATE TABLE lake_fx (id INTEGER PRIMARY KEY, day TEXT);
INSERT INTO lake_fx (id, day) VALUES (2000, date('now', '-38 days')), (2001, date('now', '-24 days')), (2002, date('now', '-10 days'));
CREATE TABLE lake_smp AS
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i < 12)
SELECT l.id, k.i, k.i * 150 AS e, ROUND(0.75 * k.i * 150, 1) AS d FROM lake_fx l, k;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s)
SELECT id, 'Swim', day, 1800, NULL, 0, NULL, NULL, 'easy', 0 FROM lake_fx;
INSERT INTO streams_fx (id, body)
SELECT l.id, (SELECT json_object('time', json_object('data', json_group_array(e)), 'distance', json_object('data', json_group_array(d)),
                                 'moving', json_object('data', json_group_array(json('true'))),
                                 'latlng', json_object('data', json_group_array(json_array(41.9, ROUND(-87.59 + d / 82920.0, 6)))))
              FROM (SELECT e, d FROM lake_smp s WHERE s.id = l.id ORDER BY i))
FROM lake_fx l;
INSERT INTO laps_fx (id, body)
SELECT l.id, json_array(json_object('id', l.id * 1000 + 1, 'resource_state', 2, 'name', 'Lap 1',
                     'activity', json_object('id', l.id, 'resource_state', 1), 'athlete', json_object('id', 1, 'resource_state', 1),
                     'elapsed_time', 1800, 'moving_time', 1800,
                     'start_date', l.day || 'T07:30:00Z', 'start_date_local', l.day || 'T07:30:00Z',
                     'distance', 1350.0, 'start_index', 0, 'end_index', 12, 'total_elevation_gain', 0.0,
                     'average_speed', 0.75, 'max_speed', 0.75, 'lap_index', 1, 'split', 1))
FROM lake_fx l;
INSERT INTO list_patch_fx (id, patch) SELECT id, json_object('distance', 1350.0) FROM lake_fx;
EOF
}

# ── the walker ─────────────────────────────────────────────────────────────
# A walker of 64 who walks four days a week and hikes every other Saturday,
# for twenty-six weeks, recording both on a phone, and never trains hard. She
# sets her zones as `stride setup max_hr=` sets them from a maximum, Tanaka's
# age formula (the beginner's paragraph cites it) at her age, so 163 bpm,
# and her age too.
walker_age=64
walker_max_hr=163
#
# Walks last 30 to 60 minutes at 1.38 to 1.56 m/s, a little faster over the
# weeks, and hikes 90 to 150 minutes at 1.10 to 1.16 m/s. The phone records
# each as gps_streams records a phone's GPS: samples 1 to 3 s apart, the
# distance in 7 m steps, and four stops, two recorded and two paused. Its
# positions follow that distance round a 2,000 m loop in a park for a walk,
# 600 m by 400 m, and out and back along a straight trail for a hike, each
# up to 5 m off the line, and Strava lists each as Walk or Hike, outdoors,
# with the stream's last distance and its default name for a morning
# session. A chest strap is on every fourth walk and on two hikes in three:
# on a walk it rises from 84 bpm to 102 to 108 over five minutes, and on a
# hike it swings from 116 to 128 and back every 30 minutes, the climbs, with
# up to 3 bpm of noise, under her zone 3 ceiling throughout; the rest carry
# none. She rates some walks on Strava's save screen and none with `stride
# rate`: a walk without a strap, and a strapped walk that asks Strava to
# score it from the rating and one that does not. The speeds, the loop, the
# heart rates and the ratings are assumptions a real walker's history
# confirms or corrects.
shape_walker() {
  cat <<'EOF'
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 104)
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
SELECT 1000 + i, 'Walk', date('now', '-' || ((25 - i / 4) * 7 + CASE i % 4 WHEN 0 THEN 7 WHEN 1 THEN 5 WHEN 2 THEN 3 ELSE 1 END) || ' days'),
       1800 + ((i * 37) % 5) * 450, NULL, CASE WHEN i % 4 = 1 THEN 1 ELSE 0 END, NULL, (1.38 + 0.0008 * i + ((i * 13) % 5) * 0.02) / 0.68, 'easy', 0, 0
FROM k;
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < 13)
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
SELECT 2000 + i, 'Hike', date('now', '-' || (2 + (12 - i) * 14) || ' days'), 5400 + (i % 3) * 1800, NULL,
       CASE WHEN i % 3 <> 1 THEN 1 ELSE 0 END, NULL, (1.10 + (i % 3) * 0.03) / 0.68, 'easy', 0, 0
FROM k;
-- her ratings on Strava's save screen: 3 of 10, on every walk with i % 4 = 3,
-- which carries no strap, and on every strapped walk with i % 8 = 1, asking
-- Strava to score it from the rating, or i % 8 = 5, not asking
INSERT INTO strava_rates_fx (id, pe, prefer)
SELECT id, 3.0, CASE WHEN (id - 1000) % 8 = 1 THEN 1 ELSE 0 END FROM sess WHERE sport = 'Walk' AND (id - 1000) % 4 IN (1, 3);
EOF
  # an easy session's distance runs at 0.68 of `v` (sess_x's `fe`), so each
  # `v` above is its walking speed over 0.68
  gps_streams "sport IN ('Walk', 'Hike')"
  cat <<'EOF'
CREATE TABLE walk_smp AS
WITH hv AS (SELECT id, MAX(d) / 2 AS half FROM gps_fx GROUP BY id),
g AS (SELECT g.id, g.i, g.e, g.d, s.sport, s.hr AS has_hr, hv.half,
             ((((g.id * 7919 + g.i * 104729 + 12345) * 2654435761) % 4294967296) >> 20) AS h
      FROM gps_fx g JOIN sess s ON s.id = g.id JOIN hv ON hv.id = g.id),
p AS (SELECT *, d - 2000 * CAST(d / 2000 AS INTEGER) AS lap_m, CASE WHEN d <= half THEN d ELSE 2 * half - d END AS along FROM g)
SELECT id, i, e, d, sport,
       CASE WHEN has_hr = 0 THEN NULL
            WHEN sport = 'Walk' THEN CAST(ROUND(84 + (102 + id % 7 - 84) * MIN(e / 300.0, 1.0)) AS INTEGER) + h % 7 - 3
            ELSE CAST(ROUND(84 + (116 + 12 * ABS(e % 1800 - 900) / 900.0 - 84) * MIN(e / 300.0, 1.0)) AS INTEGER) + h % 7 - 3 END AS hr,
       CASE WHEN sport = 'Walk' THEN CASE WHEN lap_m < 600 THEN lap_m WHEN lap_m < 1000 THEN 600 WHEN lap_m < 1600 THEN 1600 - lap_m ELSE 0 END ELSE along * 0.8 END
         + ((h >> 4) % 11) - 5 AS x,
       CASE WHEN sport = 'Walk' THEN CASE WHEN lap_m < 600 THEN 0 WHEN lap_m < 1000 THEN lap_m - 600 WHEN lap_m < 1600 THEN 400 ELSE 2000 - lap_m END ELSE along * 0.6 END
         + ((h >> 8) % 11) - 5 AS y
FROM p;
CREATE INDEX walk_smp_by_id ON walk_smp (id, i);
UPDATE streams_fx SET body = json_set(body, '$.latlng', json_object('data', (SELECT json_group_array(json_array(ROUND(45.52 + y / 111320.0, 6), ROUND(-122.68 + x / 78050.0, 6))) FROM (SELECT x, y FROM walk_smp w WHERE w.id = streams_fx.id ORDER BY i))))
WHERE id IN (SELECT id FROM walk_smp);
UPDATE streams_fx SET body = json_set(body, '$.heartrate', json_object('data', (SELECT json_group_array(hr) FROM (SELECT hr FROM walk_smp w WHERE w.id = streams_fx.id ORDER BY i))))
WHERE id IN (SELECT id FROM sess WHERE hr = 1);
-- the listing's distance is the stream's last, its heart rate over time
-- (each sample holding until the next), and its name Strava's default
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('distance', (SELECT d FROM walk_smp w WHERE w.id = s.id ORDER BY i DESC LIMIT 1), 'name', 'Morning ' || sport) FROM sess s;
UPDATE list_patch_fx SET patch = json_set(patch,
  '$.average_heartrate', (SELECT ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1) FROM (SELECT hr, COALESCE(LEAD(e) OVER (ORDER BY i), e + 1) - e AS dt FROM walk_smp w WHERE w.id = list_patch_fx.id)),
  '$.max_heartrate', (SELECT MAX(hr) + 0.0 FROM walk_smp w WHERE w.id = list_patch_fx.id))
WHERE id IN (SELECT id FROM sess WHERE hr = 1);
EOF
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

# ── the heart-rate-only gym-goer ───────────────────────────────────────────
# A gym-goer who trains by a chest strap paired to a watch and has no power
# meter and no distance: for twenty-six weeks, the elliptical on Mondays (30
# to 45 minutes), lifting on Wednesdays (40 or 50), a group class on
# Saturdays (45 or 60), yoga on Thursdays every other week (60) and the stair
# machine on Tuesdays in the weeks between (20 to 30), all easy. Strava lists
# the elliptical and the stair machine as Elliptical and StairStepper with
# trainer true, the class as Workout, the lifting as WeightTraining and the
# yoga as Yoga with trainer false, each with no distance and Strava's default
# name for a morning session, and the watch records one sample a second:
# time, heart rate and the moving flag, true throughout. Her zones are the
# ones every shape but the beginner and the walker sets; she rates nothing
# and logs no sets.
#
# Her heart rate, with up to 3 bpm of noise on each sample: on the elliptical
# it rises from 88 to 124 to 128 bpm over six minutes and drifts 4 bpm a half
# hour, and on the stair machine from 90 to 132 to 135 over five, drifting 3;
# in a class it rises from 92 to 120 over a five-minute warm-up, then holds
# four minutes at 146, in zone 3, and four at 120 in turn, and falls to 102
# over a five-minute cool-down; lifting, 98 between sets and 120 in a
# 45-second set every two and a half minutes; yoga, 82, and 94 through a
# four-minute flow every ten. The strap starts dry on every fifth session,
# reading 0 bpm for its first one to three minutes (hr_gaps says why), and
# the listing's average is over the samples it delivered. The levels are
# assumptions a real gym-goer's history confirms or corrects.
shape_easy_hr() {
  cat <<'EOF'
CREATE TABLE ew (w INTEGER PRIMARY KEY);
WITH RECURSIVE k(w) AS (SELECT 0 UNION ALL SELECT w + 1 FROM k WHERE w < 25) INSERT INTO ew SELECT w FROM k;
INSERT INTO sess (id, sport, day, secs, cruise, hr, p, v, kind, hard_s, trn)
SELECT 1000 + w, 'Elliptical', date('now', '-' || ((25 - w) * 7 + 7) || ' days'), 1800 + (w % 3) * 450, NULL, 1, NULL, NULL, 'easy', 0, 1 FROM ew
UNION ALL
SELECT 2000 + w, 'WeightTraining', date('now', '-' || ((25 - w) * 7 + 5) || ' days'), 2400 + (w % 2) * 600, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew
UNION ALL
SELECT 3000 + w, 'Workout', date('now', '-' || ((25 - w) * 7 + 2) || ' days'), 2700 + (w % 2) * 900, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew
UNION ALL
SELECT 4000 + w, 'Yoga', date('now', '-' || ((25 - w) * 7 + 4) || ' days'), 3600, NULL, 1, NULL, NULL, 'easy', 0, 0 FROM ew WHERE w % 2 = 0
UNION ALL
SELECT 5000 + w, 'StairStepper', date('now', '-' || ((25 - w) * 7 + 6) || ' days'), 1200 + (w % 3) * 300, NULL, 1, NULL, NULL, 'easy', 0, 1 FROM ew WHERE w % 2 = 1;
CREATE TABLE ehr AS
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 3600),
x AS (SELECT x.id, x.sport, x.secs, s.t, (s.t - 300) % 480 AS ph,
             ((((x.id * 7919 + s.t * 104729 + 12345) * 2654435761) % 4294967296) >> 20) % 7 - 3 AS noise
      FROM sess x JOIN s ON s.t < x.secs)
SELECT id, t,
       CASE WHEN id % 5 = 2 AND t < 60 + (id % 3) * 60 THEN 0
            ELSE CAST(ROUND(CASE sport
              WHEN 'Elliptical' THEN 88 + (124 + id % 5 - 88) * MIN(t / 360.0, 1.0) + 4.0 * t / 1800
              WHEN 'StairStepper' THEN 90 + (132 + id % 4 - 90) * MIN(t / 300.0, 1.0) + 3.0 * t / 1800
              WHEN 'Workout' THEN CASE WHEN t < 300 THEN 92 + 28.0 * t / 300
                                       WHEN t >= secs - 300 THEN 120 - 18.0 * (t - secs + 300) / 300
                                       WHEN ph < 240 THEN 120 + 26 * MIN(ph / 40.0, 1.0)
                                       ELSE 146 - 26 * MIN((ph - 240) / 40.0, 1.0) END
              WHEN 'WeightTraining' THEN CASE WHEN t < 120 THEN 85 + 13.0 * t / 120 WHEN t % 150 < 45 THEN 120 ELSE 98 END
              ELSE CASE WHEN t % 600 >= 120 AND t % 600 < 360 THEN 94 ELSE 82 END END) AS INTEGER) + noise END AS hr
FROM x;
CREATE INDEX ehr_by_id ON ehr (id, t);
INSERT INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'heartrate', json_object('data', json_group_array(hr)),
                                 'moving', json_object('data', json_group_array(json('true'))))
              FROM (SELECT t, hr FROM ehr e WHERE e.id = x.id ORDER BY t))
FROM sess x;
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('average_heartrate', ROUND(AVG(CASE WHEN hr > 0 THEN hr END), 1), 'max_heartrate', MAX(hr) + 0.0) FROM ehr GROUP BY id;
UPDATE list_patch_fx SET patch = json_set(patch, '$.name', (SELECT 'Morning ' || CASE sport WHEN 'WeightTraining' THEN 'Weight Training' WHEN 'StairStepper' THEN 'Stair-Stepper' ELSE sport END FROM sess WHERE sess.id = list_patch_fx.id));
EOF
}

# What a shape of an athlete who never trains hard must hold, as SQL over
# the fixture with the athlete's database attached as `h`: no stored
# heart-rate sample above the zone 3 ceiling her zones set, no session with
# a second in zone 4 or 5, no best 20 minutes holding the five minutes above
# zone 3 that make a session hard (ADR 0024), so no session scored against a
# derived FTP or threshold pace, and at least one heart-rate stream stored.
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
SELECT 'session ' || (activity_id - (SELECT v FROM id_base)) || ': scored against an FTP of ' || COALESCE(ftp_used, 0) || ' W and a threshold pace of ' || COALESCE(threshold_pace_used, 0) || ' m/s'
FROM h.activity_metrics WHERE COALESCE(ftp_used, 0) > 0 OR COALESCE(threshold_pace_used, 0) > 0
UNION ALL
SELECT 'no heart-rate stream stored' WHERE NOT EXISTS (SELECT 1 FROM h.streams WHERE json_type(CAST(raw_json AS TEXT), '$.heartrate') IS NOT NULL);
EOF7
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
# than 3%, and all of them within 5% of it on average. With no heart rate to
# judge them, a run whose 60 days hold easy runs alone has no threshold
# pace (Thresholds.pace_contrast), past the shape's first 60 days, where the
# cold-start arm carries the first window's threshold back. A run whose 60
# days hold a moderate run and no hard one may derive from the moderate
# run's pace, below the built threshold, and is held only to not being
# faster than it. A walk or a hike scores on no pace, so it holds none of
# this. Prints one line per difference, nothing when all agree.
pace_check() {
  cat <<'EOF2'
WITH w(w) AS (SELECT 300 UNION ALL SELECT 1200),
x AS (SELECT * FROM sess_x WHERE id IN (SELECT id FROM stops_fx) AND sport = 'Run'),
f AS (SELECT x.id, w.w, x.v, x.fv, x.fe,
             CASE WHEN x.l = 0 THEN 0 ELSE MIN(x.reps * x.l, (w.w / (x.l + x.rec)) * x.l + MIN(w.w % (x.l + x.rec), x.l)) END AS hs
      FROM x, w),
best AS (SELECT f.id, f.w, (f.hs * f.fv * f.v + (f.w - f.hs) * f.fe * f.v) / f.w AS want,
                CASE f.w WHEN 300 THEN m.best_300s_speed ELSE m.best_20min_speed END AS got
         FROM f JOIN h.activity_metrics m ON m.activity_id = f.id + (SELECT v FROM id_base)),
thr AS (SELECT x.id, m.threshold_pace_used / (0.95 * x.v) AS r,
               EXISTS (SELECT 1 FROM x x2 WHERE x2.kind = 'hard' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days')) AS hard,
               NOT EXISTS (SELECT 1 FROM x x2 WHERE x2.kind <> 'easy' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days'))
                 AND x.day > date((SELECT MIN(day) FROM x), '+60 days') AS easy_only
        FROM x JOIN h.activity_metrics m ON m.activity_id = x.id + (SELECT v FROM id_base))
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

# ── the recording habits ──────────────────────────────────────────────────
# Each prints SQL that a shape runs over its own sessions after building
# their streams, so a session carries the habit as Strava serves it: its
# streams, and its listing patched with what they fix (`list_patch_fx`).

# Two classes in one recording, for every ride the WHERE clause (over sess)
# picks, whose stream holds watts, heart rate, distance, the moving flag and
# cadence one sample a second: the ride runs on into a second class of 45
# or 60 minutes, as an indoor bike's classes are, at 75% of the first
# class's easy watts. Between the two the rider stands for a minute
# choosing it, at 0 W and 0 rpm with the moving flag false and the heart
# rate falling 10 beats, and in the second class the heart rate is back at
# the first class's last level within three minutes and holds there. One
# real ride recorded that way, two endurance classes back to back, held
# 197 W at 141 bpm over its first half and 151 W at 147 bpm over its
# second; the levels here are assumptions in that ride's shape, which other
# real rides confirm or correct. The bike's virtual distance runs on at
# 0.9 of the first class's easy speed, the cube root of the watts' 75%.
two_classes() {
  cat <<EOF
CREATE TABLE class2_fx AS
WITH RECURSIVE s(k) AS (SELECT 0 UNION ALL SELECT k + 1 FROM s WHERE k + 1 < 3600),
x AS (SELECT x.id, x.secs, x.p, x.v, x.fe, CASE WHEN (x.id / 2) % 2 = 0 THEN 2700 ELSE 3600 END AS c2s,
             json_extract(f.body, '\$.distance.data[#-1]') AS d_end, json_extract(f.body, '\$.heartrate.data[#-1]') AS hr_end
      FROM sess_x x JOIN streams_fx f ON f.id = x.id WHERE x.id IN (SELECT id FROM sess WHERE $1))
SELECT x.id, s.k, x.secs + s.k AS t, CASE WHEN s.k < 60 THEN 'false' ELSE 'true' END AS mv,
       CASE WHEN s.k < 60 THEN 0 ELSE CAST(x.p * 0.6 * 0.75 AS INTEGER) END AS w,
       CAST(ROUND(CASE WHEN s.k < 60 THEN x.hr_end - 10.0 * s.k / 60 WHEN s.k < 240 THEN x.hr_end - 10 + 10.0 * (s.k - 60) / 180 ELSE x.hr_end END) AS INTEGER) AS hr,
       CASE WHEN s.k < 60 THEN 0 ELSE 80 END AS cad,
       ROUND(x.d_end + MAX(s.k - 59, 0) * 0.9 * x.fe * x.v, 1) AS d
FROM x JOIN s ON s.k < x.c2s;
CREATE INDEX class2_by_id ON class2_fx (id, k);
UPDATE streams_fx SET body = json_set(body,
  '\$.time.data', (SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '\$.time.data') UNION ALL SELECT 1000000 + k, t FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)),
  '\$.watts.data', (SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '\$.watts.data') UNION ALL SELECT 1000000 + k, w FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)),
  '\$.heartrate.data', (SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '\$.heartrate.data') UNION ALL SELECT 1000000 + k, hr FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)),
  '\$.distance.data', (SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '\$.distance.data') UNION ALL SELECT 1000000 + k, d FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)),
  '\$.cadence.data', (SELECT json_group_array(v) FROM (SELECT CAST(key AS INTEGER) AS o, value AS v FROM json_each(streams_fx.body, '\$.cadence.data') UNION ALL SELECT 1000000 + k, cad FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)),
  '\$.moving.data', (SELECT json_group_array(json(v)) FROM (SELECT CAST(key AS INTEGER) AS o, CASE type WHEN 'true' THEN 'true' ELSE 'false' END AS v FROM json_each(streams_fx.body, '\$.moving.data') UNION ALL SELECT 1000000 + k, mv FROM class2_fx c WHERE c.id = streams_fx.id ORDER BY o)))
WHERE id IN (SELECT id FROM class2_fx);
INSERT INTO list_patch_fx (id, patch)
SELECT f.id, json_object('elapsed_time', json_extract(f.body, '\$.time.data[#-1]') + 1, 'moving_time', mt, 'distance', json_extract(f.body, '\$.distance.data[#-1]'),
                         'average_watts', ROUND(1.0 * sw / mt, 1), 'weighted_average_watts', ROUND(1.05 * sw / mt, 1), 'average_heartrate', ahr)
FROM (SELECT f.id, f.body, (SELECT COUNT(*) FROM json_each(f.body, '\$.moving.data') WHERE type = 'true') AS mt,
             (SELECT SUM(value) FROM json_each(f.body, '\$.watts.data')) AS sw,
             (SELECT ROUND(AVG(value), 1) FROM json_each(f.body, '\$.heartrate.data')) AS ahr
      FROM streams_fx f WHERE f.id IN (SELECT id FROM class2_fx)) f;
EOF
}

# A chest strap's lost samples, for the sessions gps_runs records: on every
# session the first WHERE clause (over sess) picks, a strap that starts late,
# reading nothing for its first 2 to 6 minutes; on every one the second
# picks, three dropouts of 20 to 90 seconds spread over the session. A strap
# reads through the skin's moisture at its electrodes, which its makers say
# to wet before a session, and loses contact when the strap shifts, so a
# dry start and a few lost stretches are common on a real history. A sample
# the strap did not deliver reads 0 bpm in the stream: an assumption about
# how Strava fills a heart-rate stream across a lost sample, which a real
# response confirms or corrects. The listing's average heart rate is over
# the samples the strap delivered.
hr_gaps() {
  cat <<EOF
CREATE TABLE IF NOT EXISTS hrgap_fx (id INTEGER, s0 INTEGER, s1 INTEGER);
INSERT INTO hrgap_fx (id, s0, s1) SELECT id, 0, 120 + ((id * 13) % 5) * 60 FROM sess WHERE $1;
WITH RECURSIVE j(j) AS (SELECT 0 UNION ALL SELECT j + 1 FROM j WHERE j < 2),
g AS (SELECT id, (j + 1) * secs / 4 + ((id * 37 + j * 11) % 121) - 60 AS s0, 20 + ((id * 7 + j * 13) % 71) AS dur FROM sess, j WHERE $2)
INSERT INTO hrgap_fx (id, s0, s1) SELECT id, s0, s0 + dur FROM g;
EOF
}

# Runs a watch records by GPS, for every session the WHERE clause (over
# sess) picks: a sample every 1 to 3 seconds and the distance in whole steps
# of 7 m, so a sample that comes before the next step repeats the last
# distance, as gps_streams records a phone's, with no stop; the heart rate
# where the session has one, less what hr_gaps lost, and the cadence, grade
# and moving flag `streams` gives a run. The spacing is drawn from the
# session's id and the sample's index, so a build is the same stream every
# time. The listing's distance is the stream's last.
gps_runs() {
  h="(((id * 7919 + i * 104729 + 12345) * 2654435761) % 4294967296)"
  cat <<EOF
CREATE TABLE IF NOT EXISTS hrgap_fx (id INTEGER, s0 INTEGER, s1 INTEGER);
CREATE TABLE IF NOT EXISTS gpsrun_fx (id INTEGER, i INTEGER, t INTEGER, d REAL, hr INTEGER, cad INTEGER, PRIMARY KEY (id, i));
WITH RECURSIVE g(id, i, e, last) AS (
  SELECT id, 0, 0, secs - 1 FROM sess WHERE $1
  UNION ALL
  SELECT id, i + 1, MIN(e + 1 + ($h >> 20) % 3, last), last FROM g WHERE e < last),
m AS (SELECT g.id, g.i, g.e AS t, x.v, x.fv, x.fe, x.l, x.reps, x.rec, x.hb, x.he, x.hr AS has_hr FROM g JOIN sess_x x ON x.id = g.id)
INSERT INTO gpsrun_fx (id, i, t, d, hr, cad)
SELECT id, i, t, CAST($(dist_at t) / 7.0 AS INTEGER) * 7.0,
       CASE WHEN has_hr = 0 THEN NULL
            WHEN EXISTS (SELECT 1 FROM hrgap_fx z WHERE z.id = m.id AND m.t >= z.s0 AND m.t < z.s1) THEN 0
            WHEN t >= 600 AND t < 600 + l THEN hb ELSE he END,
       CASE WHEN t >= 600 AND t < 600 + l THEN 88 ELSE 82 END
FROM m;
INSERT OR REPLACE INTO streams_fx (id, body)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t)), 'distance', json_object('data', json_group_array(d)),
                                 'moving', json_object('data', json_group_array(json('true'))), 'grade_smooth', json_object('data', json_group_array(0.0)),
                                 'cadence', json_object('data', json_group_array(cad)))
              FROM (SELECT t, d, cad FROM gpsrun_fx g WHERE g.id = x.id ORDER BY i))
FROM sess x WHERE $1;
UPDATE streams_fx SET body = json_set(body, '\$.heartrate', json_object('data', (SELECT json_group_array(hr) FROM (SELECT hr FROM gpsrun_fx g WHERE g.id = streams_fx.id ORDER BY i))))
WHERE id IN (SELECT id FROM gpsrun_fx WHERE hr IS NOT NULL);
INSERT INTO list_patch_fx (id, patch)
SELECT id, json_object('distance', (SELECT d FROM gpsrun_fx g WHERE g.id = s.id ORDER BY i DESC LIMIT 1)) FROM sess s WHERE $1;
UPDATE list_patch_fx SET patch = json_set(patch, '\$.average_heartrate',
  (SELECT ROUND(SUM(hr * dt) * 1.0 / SUM(dt), 1) FROM (SELECT hr, COALESCE(LEAD(t) OVER (ORDER BY i), t + 1) - t AS dt FROM gpsrun_fx g WHERE g.id = list_patch_fx.id) WHERE hr > 0))
WHERE id IN (SELECT id FROM hrgap_fx) AND id IN (SELECT id FROM gpsrun_fx);
EOF
}

# A device's interval is every length swum between two rests (Garmin's swim
# terms, in the swimmer's paragraph on pool swims), so a swimmer who swims
# her warm-up straight into a set, or a set straight into her cool-down,
# records easy and hard lengths in one lap. The swimmer swims each warm-up
# of her sets and of her monthly 1,500 straight into what follows it, and
# the last hard group of her sets straight into the cool-down; she rests
# after the 1,500 and around every test. swim_unrested takes those rests
# out of the plans, and swim_one_lap joins every run of intervals with no
# rest between them into one lap.
swim_unrested() {
  cat <<'EOF2'
UPDATE plan_fx SET after = 0 WHERE (plan IN ('sets', 'tempo') AND j = 0) OR (plan = 'sets' AND j = (SELECT MAX(p.j) FROM plan_fx p WHERE p.plan = 'sets') - 1);
EOF2
}
swim_one_lap() {
  cat <<'EOF'
CREATE TABLE pool_lap_one AS
WITH f AS (SELECT *, CASE WHEN dist = 0 OR LAG(dist, 1, 0) OVER (PARTITION BY id ORDER BY n) = 0 THEN 1 ELSE 0 END AS starts FROM pool_lap),
g AS (SELECT *, SUM(starts) OVER (PARTITION BY id ORDER BY n) AS grp FROM f)
SELECT id, grp AS n, MIN(ts) AS ts, MAX(te) AS te, SUM(dist) AS dist, MAX(v) AS v, MIN(si) AS si, MAX(ei) AS ei FROM g GROUP BY id, grp;
DELETE FROM pool_lap;
INSERT INTO pool_lap (id, n, ts, te, dist, v, si, ei) SELECT id, n, ts, te, dist, v, si, ei FROM pool_lap_one;
DROP TABLE pool_lap_one;
EOF
}

# ── told efforts (ADR 0032) ───────────────────────────────────────────────
# Six athletes tell stride one recent best effort for each sport they train,
# each on a copy of their built home, which `stride analyze` then rescores:
# the new athlete, the beginner, the walker, the easy swimmer, two-signal
# (an intermediate whose hard sessions set every threshold) and rich (a
# trained athlete in every sport). Gaps tells a ride on the first day back
# from its break twice, once faster and once slower than the threshold its
# rides then derive. For each told sport the build fails unless the told
# threshold scores exactly the sessions of its population that its sport's
# derivation and tests left without one, from 60 days before its effort
# date to the day the first session on or after that date is scored against
# a test or a derivation (read from the home as built, before anything was
# told), and leaves every other session as it was (told_span_check). The
# new athlete's told efforts must survive another analyze, a sync and a
# migration; on another copy she declines both her sports, which must score
# nothing and leave setup asking nothing more. The beginner tells a ride her
# smart bike beats, which doctor must say. Each prints its first day and its
# told populations before and after (told_report).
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
# EFFORT_DATE, the words `stride test report` takes
tell() {
  HOME="$1" "$cli" test report "$2" "$3" "--date=$4" > /dev/null 2>> "$fx/tell.log" || fail "stride test report $2 $3 --date=$4 failed: $(tail -n 1 "$fx/tell.log")"
}

# Prints one line per session the told threshold of SPORT, told for
# EFFORT_DATE, scores that it should not, or should score and does not, or
# whose threshold or source it changed where it should not: AFTER is the
# told home's database, BEFORE the same history as built. Nothing when the
# told threshold scored exactly its reach.
told_span_check() {
  set -- "$1" "$2" "$3" "$4" $(told_cols "$3")
  pop="$(told_pop_sql "$3")"
  sqlite3 "$1" "ATTACH '$2' AS b;
WITH r AS (SELECT COALESCE(MIN(date(a.start_local)), '9999-12-31') AS d FROM b.activities a JOIN b.activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= '$4' AND COALESCE(m.$5, 0) > 0),
e AS (SELECT a.id FROM b.activities a JOIN b.activity_metrics m ON m.activity_id = a.id WHERE $pop AND date(a.start_local) >= date('$4', '-60 days') AND date(a.start_local) <= date('$4', '+90 days') AND date(a.start_local) < (SELECT d FROM r) AND COALESCE(m.$5, 0) = 0),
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
    two-signal) told_one two-signal "$week" "run 5k/25:00" "ride 20m/230W" ;;
    rich) told_one rich "$week" "run 10k/36:00" "ride 20m/320W" "row 6000m/20:30" "swim 400m/5:00,200m/2:24" ;;
    gaps)
      back="$(sqlite3 "$db" "SELECT $gap_end")"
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
    new|beginner|easy-swimmer|gaps-faster|gaps-slower) [ "$n_told" -gt 0 ] || fail "nothing it told ($name) scored a session, though its history holds sessions no threshold scores" ;;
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
  fx="$work/$s"
  mkdir -p "$fx/strava/streams" "$fx/strava/laps" "$fx/strava/detail"
  fail() {
    echo "fake-athletes: $s: $1" >&2
    for l in "$fx"/*.log; do [ -s "$l" ] && { echo "--- $l" >&2; tail -n 20 "$l" >&2; }; done
    exit 1
  }
  run() { HOME="$home" STRIDE_API_BASE="$base" "$bin" "$@"; }

  # the shape's Strava, written out for the mock
  if [ "${FAKE_FROM_SHELL:-}" = 1 ]; then
    fn="shape_$(printf %s "$s" | tr - _)"
    { prelude; "$fn"; export_strava "$fx/strava"; } > "$fx/shape.sql"
  else
    E2E_MODE=athlete E2E_SPEC="$spec_file" E2E_FIXTURE_DIR="$fx/strava" "$mock" > "$fx/shape.sql" 2> "$fx/athlete.log" || fail "the athlete role refused tests/athletes/$s.json: $(cat "$fx/athlete.log")"
  fi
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
  # no hard run, so the check above holds each of them to no threshold pace
  if [ "$s" = phone-runner ]; then
    easy_only="$(sqlite3 "$fx/fixture.sqlite" "SELECT COUNT(*) FROM sess x WHERE x.sport = 'Run' AND x.id IN (SELECT id FROM stops_fx) AND NOT EXISTS (SELECT 1 FROM sess x2 WHERE x2.sport = 'Run' AND x2.id IN (SELECT id FROM stops_fx) AND x2.kind <> 'easy' AND x2.day <= x.day AND x2.day >= date(x.day, '-60 days'))")"
    [ "$easy_only" -gt 0 ] || fail "no run stands in 60 days of easy runs alone, so nothing holds a strapless window without evidence to no threshold"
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
  # the midblock athlete's history opens mid-training (shape_midblock):
  # its fitness starts seeded, its form is in neither fatigue band, and
  # its fitness over the last 28 days, averaged a week, is not a fast
  # build: no more than 7 a week at its tenth (core Load.fast_build_limit)
  if [ "$s" = midblock ]; then
    started="$(HOME="$home" STRIDE_FORMAT=json "$cli" summary 2>/dev/null | jq -r '[.data.fitness_start.start, .data.form_state, ((.data.ramp_28d_avg * 10 | round) <= 70)] | map(tostring) | join("/")')"
    case "$started" in
      seeded/high_modeled_fatigue/*|seeded/modeled_fatigue_building/*) fail "a history that opens mid-training reads as fatigued (start/form/not a fast build: $started)" ;;
      seeded/*/true) ;;
      *) fail "a history that opens mid-training reads as a start from nothing (start/form/not a fast build: $started)" ;;
    esac
  fi
  # The load model's histories (shape_two_signal and the three after it),
  # each held to what stride reports of it.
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
    [ "$row_work" = "work   not read: no stroke-rate stream, nor a distance stream from an erg's monitor (a total distance alone places no stroke)" ] || fail "activity $row_id does not say her row was recorded without the signal a row is read by (work line: '$row_work')"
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
    spanned="$(jq -r '[.data.thresholds[] | select(.sport == "Run") | .best_span_s > 1200] | map(tostring) | join(",")' "$fx/doctor.json"),$(jq -r '.data | [(.points | length > 0 and all(.span_s > .dur_s)), (.bests_span_note | startswith("Read between a sparse recording"))] | map(tostring) | join(",")' "$fx/pace-curve.json")"
    [ "$spanned" = "true,true,true" ] || fail "her bests' spans are not carried to doctor's running row, the pace curve's points and its sentence: $spanned"
    # the athlete, not each session, decides: a 5 km test on her run 37
    # days ago (1031), early in the window's later half, scores every
    # run after it against a threshold pace, and
    # her line still shows with every later run in it
    mkdir -p "$fx/tested/.stride"
    sqlite3 "$db" ".backup '$fx/tested/.stride/db.sqlite'"
    base_id="$(sqlite3 "$fx/fixture.sqlite" "SELECT v FROM id_base")"
    HOME="$fx/tested" "$cli" test $((base_id + 1031)) 5k > "$fx/tested.log" 2>&1 || fail "stride test 5k on run 1031 failed"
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
    tread="$(jq -r '.data | [.sport, .setting, (.points | length > 0 and all(.span_s > .dur_s)), (.bests_span_note | startswith("Read between a sparse recording")), .efficiency.known, .efficiency.setting, .threshold_reason_code] | map(tostring) | join(",")' "$fx/pace-tread.json")"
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
    lapped="$(jq -r --argjson s "$long_s" --arg t "$long_t" '.data | [([.points[] | select(.dur_s == 600 or .dur_s == 1200) | .span_s == $s] | length == 2 and all), (.bests_span_note | contains("Read from a swim'"'"'s laps, which record only their average: ") and contains("the 20-minute best over \($t)")), ([.points[] | select(.span_s == .dur_s) | "the \(.dur_s / 60)-minute best"] as $own | .bests_span_note as $n | all($own[]; . as $b | $n | contains($b) | not))] | map(tostring) | join(",")' "$fx/pace-swim.json"),$(grep -c "the 20-minute best over $long_t" "$fx/pace-swim.txt" || true)"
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
      [ "$lake_work" = "work   not read: most samples lie further apart than the longest gap stride bridges" ] || fail "activity $((base_id + 2000)) does not say her lake swim is too sparse to read (work line: '$lake_work')"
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
  # the three who never train hard: each is held to easy_check, and each
  # must hold the sessions its paragraph says, so the check reads them
  case "$s" in
    easy-swimmer) held="SELECT (SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim' AND avg_hr IS NOT NULL) > 0 AND (SELECT COUNT(*) FROM activities WHERE sport_type = 'Swim' AND avg_hr IS NULL) > 0" ;;
    walker) held="SELECT (SELECT COUNT(DISTINCT sport_type) FROM activities WHERE sport_type IN ('Walk', 'Hike') AND avg_hr IS NOT NULL) = 2 AND (SELECT COUNT(DISTINCT sport_type) FROM activities WHERE sport_type IN ('Walk', 'Hike') AND avg_hr IS NULL) = 2 AND (SELECT COUNT(*) FROM routes WHERE json_type(CAST(raw_json AS TEXT), '\$.latlng') IS NOT NULL) > 0" ;;
    easy-hr) held="SELECT (SELECT COUNT(*) FROM activities WHERE avg_hr IS NULL OR COALESCE(distance, 0) > 0 OR avg_watts IS NOT NULL) = 0 AND (SELECT COUNT(DISTINCT sport_type) FROM activities) = 5" ;;
    *) held="" ;;
  esac
  if [ -n "$held" ]; then
    [ "$(sqlite3 "$db" "$held")" = 1 ] || fail "the shape does not hold the sessions its paragraph says ($held)"
    hard="$(sqlite3 "$fx/fixture.sqlite" "ATTACH '$db' AS h; $(easy_check)")" || fail "the easy check's SQL failed"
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
    case "${one#* }:$said" in imputed:*"estimated: "*"stride test ${one% *} css"*|none:*"no threshold pace"*"stride test ${one% *} css"*) ;; *) fail "activity ${one% *} (${one#* }) does not say whether its load is an estimate or why it is unscored, with the css test" ;; esac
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
