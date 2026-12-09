#!/usr/bin/env sh
# Builds one fake athlete per data shape, each a sandboxed home whose
# database holds synthetic activities, streams, strength logs and ratings
# that `stride analyze` then scores, so every table the window reads is the
# engine's own answer to that shape. No network, no real data, no token: a
# home never holds Strava credentials, and each records a sync as of the
# build so a window opened on it right away runs none.
#
# The shapes:
#   new           two weeks, three sessions: a run, a ride, a logged lift
#   nopower       outdoor rides with heart rate and no power meter, three
#                 indoor power rides in one month, two rows on an erg and
#                 three timed runs in that month too, untimed runs, and
#                 strength unrated with each lift logged on one day
#   phone-runner  runs paced by the phone: distance, no heart rate
#   hr-only       rides, runs, swims and walks with heart rate alone
#   strength-only lifting alone, rated, every lift progressing
#   rower         rows on an erg with power, two years
#   flat          EVERY SESSION HARD: rides at the same power every week,
#                 each holding it for twenty minutes, and lifts at the
#                 same weight every session, a year of them
#   gaps          rides with power and timed runs, then six months with no
#                 session at all, then both again
#   single-sport  rides with power and nothing else, two years
#   rich          four years of every sport: rides with power and heart
#                 rate, timed runs, rows, swims, rated lifts, yoga, walks
#
# Every shape but flat trains the way most athletes do. A session lasts 30
# to 120 minutes, in 15-minute steps, and is one of three kinds, picked
# from its id: a quarter are hard, with 5 to 20 minutes at threshold after a
# 10-minute warm-up (every other hard session holds the full 20, so a
# 60-day window always finds a threshold); an eighth are moderate, with
# half the session in zone 3; the rest are easy throughout. A sport trained
# only every week or two makes every other session a twenty-minute effort
# instead (kind_of's sparse). Easy is heart rate 128 (zone 2), 60% of
# threshold power and 68% of threshold speed; moderate 152 (zone 3), 80%
# and 85%; hard 174 (zone 5), 100% of each.
#
# Dates are counted back from the day the build runs, read from SQLite's
# clock in UTC, and the months a shape needs whole (the one power month,
# the break) are anchored to calendar months, so a shape is the same story
# on any day it is built. Neither binary takes a fixed today, so the
# calendar under a shape moves with the build day and nothing else does.
#
# usage: sh tools/fake-athletes.sh <stride command> <out dir> [shape ...]
#   With no shape, builds every one. Each lands in <out dir>/<shape>, a home
#   whose .stride/db.sqlite the window opens; an existing one is replaced.
set -eu

all_shapes="new nopower phone-runner hr-only strength-only rower flat gaps single-sport rich"

[ $# -ge 2 ] || { echo "usage: sh tools/fake-athletes.sh <stride command> <out dir> [shape ...]" >&2; exit 2; }
command -v sqlite3 >/dev/null 2>&1 || { echo "fake-athletes: needs sqlite3" >&2; exit 2; }
abs() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")"); }
cli="$(abs "$1")"
[ -x "$cli" ] || { echo "fake-athletes: $cli is not an executable" >&2; exit 2; }
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
shift 2
shapes="${*:-$all_shapes}"
for s in $shapes; do
  case " $all_shapes " in *" $s "*) ;; *) echo "fake-athletes: no shape '$s' (have: $all_shapes)" >&2; exit 2 ;; esac
done

# ── the SQL every shape is written in ─────────────────────────────────────
# A shape writes its sessions into `sess`, one row each: the sport, the day,
# the seconds, a cruising speed for the distance of a session with no
# distance stream, the kind and its hard seconds, and the threshold power
# and speed the session is ridden against (NULL where it has none). The
# activities, their streams and their ratings are all read from it.
prelude() {
  cat <<'EOF'
CREATE TEMP TABLE sess (id INTEGER PRIMARY KEY, sport TEXT, day TEXT, secs INTEGER, cruise REAL, hr INTEGER, p REAL, v REAL, kind TEXT, hard_s INTEGER);
CREATE TEMP VIEW sess_x AS
SELECT *, CASE kind WHEN 'hard' THEN hard_s WHEN 'moderate' THEN secs / 2 ELSE 0 END AS l,
       CASE kind WHEN 'hard' THEN 174 ELSE 152 END AS hb,
       CASE kind WHEN 'hard' THEN 1.0 ELSE 0.8 END AS fp,
       CASE kind WHEN 'hard' THEN 1.0 ELSE 0.85 END AS fv
FROM sess;
EOF
}

# The kind of a session and its hard seconds, by a key (its id unless
# given): `mixed` is the pattern every athlete but flat trains to; `sparse`
# is a sport trained every week or two, whose every other session is a
# twenty-minute effort, so each 60-day window still finds a threshold;
# `hard` makes every session a twenty-minute effort.
kind_of() {
  k=${2:-id}
  case "$1" in
    hard) echo "'hard'" ;;
    sparse) echo "CASE WHEN ($k) % 2 = 0 THEN 'hard' WHEN ($k) % 4 = 1 THEN 'moderate' ELSE 'easy' END" ;;
    *) echo "CASE WHEN ($k) % 4 = 0 THEN 'hard' WHEN ($k) % 8 = 2 THEN 'moderate' ELSE 'easy' END" ;;
  esac
}
hard_of() {
  k=${2:-id}
  case "$1" in
    mixed) echo "CASE WHEN (($k) / 4) % 2 = 0 THEN 1200 ELSE 300 + ((($k) / 8) % 3) * 300 END" ;;
    *) echo 1200 ;;
  esac
}
secs_of="1800 + ((id * 37) % 7) * 900"

# Adds `n` sessions of one sport, one every `step` days, the newest `from`
# days ago, ids counting up from `id0`: `cruise` in m/s (NULL for no
# distance), `hr` 1 for a heart rate, `p` and `v` the threshold power and
# speed as SQL over `i` (0 is the newest; NULL for none), `mode` mixed,
# sparse or hard (kind_of).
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
# after t seconds: easy before and after the block, the block's own pace
# through it
dist_at() { echo "(0.68 * v * MIN($1, 600) + fv * v * MIN(MAX($1 - 600, 0), l) + 0.68 * v * MAX($1 - 600 - l, 0))"; }

# turns every session into an activity
materialize() {
  cat <<EOF
INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, avg_hr, avg_watts, weighted_avg_watts, device_watts, synced_at)
SELECT id, sport || ' session ' || id, sport, day || 'T07:30:00Z', secs,
       CASE WHEN v IS NOT NULL THEN ROUND($(dist_at secs), 1) WHEN cruise IS NOT NULL THEN ROUND(secs * cruise) END,
       CASE WHEN hr = 1 THEN ROUND((128.0 * (secs - l) + hb * l) / secs) END,
       CASE WHEN p IS NOT NULL THEN ROUND(p * (0.6 * (secs - l) + fp * l) / secs) END,
       CASE WHEN p IS NOT NULL THEN ROUND(p * (0.6 * (secs - l) + fp * l) / secs * 1.05) END,
       CASE WHEN p IS NOT NULL THEN 1 END, 0
FROM sess_x;
EOF
}

# A 1 Hz stream over the whole of every session the WHERE clause (over
# sess) picks: power, heart rate and distance, each easy outside the
# session's block and at the block's own level through it.
streams() {
  where=$1 kinds=$2
  fields=""
  inblock="t >= 600 AND t < 600 + l"
  case "$kinds" in *watts*) fields="$fields, 'watts', json_object('data', json_group_array(CAST(CASE WHEN $inblock THEN p * fp ELSE p * 0.6 END AS INTEGER)))" ;; esac
  case "$kinds" in *hr*) fields="$fields, 'heartrate', json_object('data', json_group_array(CASE WHEN $inblock THEN hb ELSE 128 END))" ;; esac
  case "$kinds" in *dist*) fields="$fields, 'distance', json_object('data', json_group_array(ROUND($(dist_at t), 1)))" ;; esac
  cat <<EOF
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 7200)
INSERT OR REPLACE INTO streams (activity_id, raw_json)
SELECT x.id, (SELECT json_object('time', json_object('data', json_group_array(t))$fields)
              FROM (SELECT t, x.p AS p, x.v AS v, x.l AS l, x.hb AS hb, x.fp AS fp, x.fv AS fv FROM s WHERE t < x.secs ORDER BY t))
FROM sess_x x WHERE $where;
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
  printf "INSERT OR REPLACE INTO strength_logs (activity_id, payload, imported_at) VALUES (%s, '{\"activity_id\":\"%s\",\"exercise_sets\":[%s]}', datetime('now'));\n" "$aid" "$aid" "$sets"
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

# rates every session the WHERE clause (over sess) picks by its kind:
# easy 4, moderate 6, hard 8
rate() { printf "INSERT OR REPLACE INTO ratings (activity_id, rpe, rated_at) SELECT id, CASE kind WHEN 'hard' THEN 8 WHEN 'moderate' THEN 6 ELSE 4 END, datetime('now') FROM sess WHERE %s;\n" "$1"; }

# ── the shapes ─────────────────────────────────────────────────────────────
# Each prints the SQL that fills its sessions, streams, logs and ratings.
shape_new() {
  one 1 Run "date('now', '-12 days')" 2400 NULL 0 NULL 3.2 easy 0
  one 2 Ride "date('now', '-7 days')" 3600 7.8 1 NULL NULL moderate 0
  one 3 WeightTraining "date('now', '-2 days')" 2700 NULL 0 NULL NULL easy 0
  streams "id = 1" dist
  log 3 "Back Squat:60:5" "Bench Press:40:8"
}

# the one month the indoor rides, the erg rows and the timed runs fall in:
# ten months back, and no session of those families for the 75 days after,
# so no later session carries its threshold
nopower_month="date('now', 'start of month', '-10 months')"
shape_nopower() {
  # outdoor rides with heart rate, weekly, either side of the quiet spell
  series 1000 Ride 30 1 7 7.8 1 NULL NULL mixed
  series 1100 Ride 60 420 7 7.6 1 NULL NULL mixed
  # three indoor rides on a trainer with power, in the one month: two
  # twenty-minute efforts and an easy spin
  one 1204 VirtualRide "date($nopower_month, '+4 days')" 2700 8.0 1 210 NULL hard 1200
  one 1211 VirtualRide "date($nopower_month, '+11 days')" 2700 8.0 1 210 NULL easy 0
  one 1218 VirtualRide "date($nopower_month, '+18 days')" 3600 8.0 1 210 NULL hard 1200
  streams "id BETWEEN 1200 AND 1299" "watts hr"
  # two erg rows with power in the same month, and none again for months
  one 1306 Rowing "date($nopower_month, '+6 days')" 1800 3.3 0 170 NULL hard 1200
  one 1320 Rowing "date($nopower_month, '+20 days')" 2700 3.3 0 170 NULL easy 0
  streams "id BETWEEN 1300 AND 1399" watts
  # timed runs in that month, then runs with no stream long after
  one 1402 Run "date($nopower_month, '+2 days')" 2400 NULL 0 NULL 3.4 hard 1200
  one 1409 Run "date($nopower_month, '+9 days')" 3600 NULL 0 NULL 3.4 easy 0
  one 1423 Run "date($nopower_month, '+23 days')" 2700 NULL 0 NULL 3.4 moderate 0
  streams "id BETWEEN 1400 AND 1499" dist
  series 1500 Run 22 3 9 2.9 1 NULL NULL mixed
  # unrated strength, each session logging lifts no other session logs
  series 1600 WeightTraining 50 2 9 NULL 0 NULL NULL mixed
  log 1600 "Goblet Squat:24:10" "Dumbbell Row:22:10"
  log 1609 "Kettlebell Swing:20:15"
  log 1620 "Landmine Press:15:8" "Split Squat:16:10"
}

shape_phone_runner() {
  # a run every three days for eighteen months, getting faster
  series 1000 Run 180 1 3 NULL 0 NULL "3.6 - i * 0.002" mixed
  streams "sport = 'Run'" dist
}

shape_hr_only() {
  series 1000 Ride 100 1 7 7.5 1 NULL NULL mixed
  series 1200 Run 100 3 7 2.8 1 NULL NULL mixed
  series 1400 Swim 60 5 10 0.8 1 NULL NULL mixed
  series 1600 Walk 80 2 8 1.4 1 NULL NULL mixed
  streams "id BETWEEN 1000 AND 1799" hr
}

shape_strength_only() {
  series 1000 WeightTraining 120 1 3 NULL 0 NULL NULL mixed
  logs 1000 120 1
  rate "sport = 'WeightTraining'"
}

shape_rower() {
  series 1000 Rowing 200 1 4 3.4 0 "170 + (200 - i) / 5" NULL mixed
  streams "sport = 'Rowing'" watts
}

# every ride hard on purpose, at one power: the flat threshold, and the
# weeks tab's split with no easy time in it
shape_flat() {
  series 1000 Ride 52 1 7 8.0 0 250 NULL hard
  streams "sport = 'Ride'" watts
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
  streams "sport = 'Ride'" watts
  streams "sport = 'Run'" dist
}

shape_single_sport() {
  series 1000 Ride 220 1 3 8.0 0 "230 + ((i / 20) % 4) * 8" NULL mixed
  streams "sport = 'Ride'" watts
}

shape_rich() {
  series 10000 Ride 420 1 3 8.2 1 "260 - ((i / 30) % 5) * 9" NULL mixed
  streams "sport = 'Ride' AND id % 3 = 0" "watts hr"
  series 20000 Run 300 2 5 NULL 1 NULL "4.0 - ((i / 25) % 4) * 0.08" mixed
  streams "sport = 'Run'" "dist hr"
  series 30000 Rowing 120 4 12 3.5 0 "200 + ((i / 15) % 3) * 6" NULL sparse
  streams "sport = 'Rowing'" watts
  series 40000 Swim 100 6 14 NULL 0 NULL "1.30 + ((i / 12) % 4) * 0.03" sparse
  streams "sport = 'Swim'" dist
  series 50000 WeightTraining 200 3 7 NULL 1 NULL NULL mixed
  logs 50000 60 1
  rate "sport = 'WeightTraining'"
  series 60000 Yoga 60 5 20 NULL 1 NULL NULL mixed
  series 70000 Walk 80 2 15 1.4 1 NULL NULL mixed
}

# ── build ─────────────────────────────────────────────────────────────────
for s in $shapes; do
  home="$out/$s"
  rm -rf "$home"
  mkdir -p "$home"
  HOME="$home" "$cli" init >/dev/null
  db="$home/.stride/db.sqlite"
  # heart-rate zones, so a heart-rate stream judges its hard minutes
  for kv in "hr_z1_max 125" "hr_z2_max 145" "hr_z3_max 158" "hr_z4_max 168"; do
    # shellcheck disable=SC2086
    HOME="$home" "$cli" config set $kv >/dev/null
  done
  fn="shape_$(printf %s "$s" | tr - _)"
  { prelude; "$fn"; materialize; } > "$home/shape.sql"
  sqlite3 -bail "$db" < "$home/shape.sql"
  HOME="$home" "$cli" analyze > "$home/analyze.log" 2>&1 || { cat "$home/analyze.log" >&2; echo "fake-athletes: $s: stride analyze failed" >&2; exit 1; }
  # a sync as of now: the window runs its own only an hour after the last
  sqlite3 "$db" "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', CAST(strftime('%s', 'now') AS TEXT));"
  n="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities")"
  t="$(sqlite3 "$db" "SELECT COALESCE(group_concat(fam || ' ' || kind || ' ' || n, ', '), 'none') FROM (SELECT fam, kind, COUNT(*) AS n FROM monthly_threshold GROUP BY fam, kind ORDER BY fam, kind)")"
  echo "fake-athletes: $s: $n activities; months of each trend: $t"
done
