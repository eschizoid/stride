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
#   flat          rides at the same power every week and lifts at the same
#                 weight every session, a year of them
#   gaps          rides with power and timed runs, then six months with no
#                 session at all, then both again
#   single-sport  rides with power and nothing else, two years
#   rich          four years of every sport: rides with power and heart
#                 rate, timed runs, rows, swims, rated lifts, yoga, walks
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
# a day counted back from today, as start_local stores it
ago() { printf "date('now', '-%s days') || 'T07:30:00Z'" "$1"; }

# Inserts `n` sessions of one sport, one every `step` days, the newest
# `from` days ago, ids counting up from `id0`. The remaining arguments are
# SQL expressions over `i` (0 is the newest) for moving_time, distance,
# avg_hr and the power the session is ridden at (NULL for none).
series() {
  id0=$1 sport=$2 n=$3 from=$4 step=$5 secs=$6 dist=$7 hr=$8 watts=$9
  cat <<EOF
WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE i + 1 < $n)
INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, avg_hr, avg_watts, weighted_avg_watts, device_watts, synced_at)
SELECT $id0 + i, '$sport session ' || ($n - i), '$sport', date('now', '-' || ($from + i * $step) || ' days') || 'T07:30:00Z',
       $secs, $dist, $hr, $watts, $watts, CASE WHEN ($watts) IS NULL THEN NULL ELSE 1 END, 0
FROM k;
EOF
}

# Inserts one session dated by a day expression, for the sessions a shape
# places on the calendar rather than in a series.
one() {
  printf "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, avg_hr, avg_watts, weighted_avg_watts, device_watts, synced_at) VALUES (%s, '%s session', '%s', %s || 'T07:30:00Z', %s, %s, %s, %s, %s, %s, 0);\n" \
    "$1" "$2" "$2" "$3" "$4" "$5" "$6" "$7" "$7" "$( [ "$7" = NULL ] && echo NULL || echo 1 )"
}

# A stream for every activity the WHERE clause picks, 1 Hz over its first
# thirty minutes: five easy minutes, twenty hard ones, five easy. The power
# stream rides the activity's stored power hard and 60% of it easy; the
# heart-rate stream sits in zone 5 while hard; the distance stream runs the
# activity's own mean speed over the hard part and 80% of it easy.
streams() {
  where=$1 kinds=$2
  fields=""
  case "$kinds" in *watts*) fields="$fields, 'watts', json_object('data', json_group_array(CASE WHEN t >= 300 AND t < 1500 THEN p ELSE CAST(p * 0.6 AS INTEGER) END))" ;; esac
  case "$kinds" in *hr*) fields="$fields, 'heartrate', json_object('data', json_group_array(CASE WHEN t >= 300 AND t < 1500 THEN 174 ELSE 132 END))" ;; esac
  case "$kinds" in *dist*) fields="$fields, 'distance', json_object('data', json_group_array(ROUND(CASE WHEN t < 300 THEN 0.8 * v * t WHEN t < 1500 THEN 240.0 * v + v * (t - 300) ELSE 1440.0 * v + 0.8 * v * (t - 1500) END, 1)))" ;; esac
  cat <<EOF
WITH RECURSIVE s(t) AS (SELECT 0 UNION ALL SELECT t + 1 FROM s WHERE t + 1 < 1800)
INSERT OR REPLACE INTO streams (activity_id, raw_json)
SELECT a.id, (SELECT json_object('time', json_object('data', json_group_array(t))$fields)
              FROM (SELECT t, CAST(COALESCE(a.weighted_avg_watts, 0) AS INTEGER) AS p, COALESCE(a.distance, 0) / 1680.0 AS v FROM s ORDER BY t))
FROM activities a WHERE $where;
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

# rates every session the WHERE clause picks
rate() { printf "INSERT OR REPLACE INTO ratings (activity_id, rpe, rated_at) SELECT id, %s, datetime('now') FROM activities WHERE %s;\n" "$2" "$1"; }

# ── the shapes ─────────────────────────────────────────────────────────────
# Each prints the SQL that fills its database.
shape_new() {
  one 1 Run "date('now', '-12 days')" 1800 5040 NULL NULL
  one 2 Ride "date('now', '-7 days')" 3600 28000 138 NULL
  one 3 WeightTraining "date('now', '-2 days')" 2700 NULL NULL NULL
  streams "id = 1" dist
  log 3 "Back Squat:60:5" "Bench Press:40:8"
}

# the one month the indoor rides, the erg rows and the timed runs fall in:
# ten months back, and no session of those families for the 75 days after,
# so no later session carries its threshold
nopower_month="date('now', 'start of month', '-10 months')"
shape_nopower() {
  # outdoor rides with heart rate, weekly, either side of the quiet spell
  series 1000 Ride 30 1 7 5400 42000 141 NULL
  series 1100 Ride 60 420 7 5400 40000 139 NULL
  # three indoor rides on a trainer with power, in the one month
  for d in 4 11 18; do one $((1200 + d)) VirtualRide "date($nopower_month, '+$d days')" 2700 22000 150 210; done
  streams "id BETWEEN 1200 AND 1299" "watts hr"
  # two erg rows with power in the same month, and none again for months
  for d in 6 20; do one $((1300 + d)) Rowing "date($nopower_month, '+$d days')" 1800 6000 148 170; done
  streams "id BETWEEN 1300 AND 1399" watts
  # timed runs in that month, then runs with no stream long after
  for d in 2 9 23; do one $((1400 + d)) Run "date($nopower_month, '+$d days')" 1800 5400 NULL NULL; done
  streams "id BETWEEN 1400 AND 1499" dist
  series 1500 Run 22 3 9 2400 6500 150 NULL
  # unrated strength, each session logging lifts no other session logs
  series 1600 WeightTraining 50 2 9 2700 NULL NULL NULL
  log 1600 "Goblet Squat:24:10" "Dumbbell Row:22:10"
  log 1609 "Kettlebell Swing:20:15"
  log 1620 "Landmine Press:15:8" "Split Squat:16:10"
}

shape_phone_runner() {
  # a run every three days for eighteen months, getting faster
  series 1000 Run 180 1 3 1800 "5600 - i * 4" NULL NULL
  streams "sport_type = 'Run'" dist
}

shape_hr_only() {
  series 1000 Ride 100 1 7 4800 36000 140 NULL
  series 1200 Run 100 3 7 2700 7500 152 NULL
  series 1400 Swim 60 5 10 2400 1800 128 NULL
  series 1600 Walk 80 2 8 3600 5000 104 NULL
  streams "id BETWEEN 1000 AND 1799" hr
}

shape_strength_only() {
  series 1000 WeightTraining 120 1 3 3000 NULL NULL NULL
  logs 1000 120 1
  rate "sport_type = 'WeightTraining'" 7
}

shape_rower() {
  series 1000 Rowing 200 1 4 1800 6800 NULL "160 + (200 - i) / 5"
  streams "sport_type = 'Rowing'" watts
}

shape_flat() {
  series 1000 Ride 52 1 7 3600 30000 NULL 250
  streams "sport_type = 'Ride'" watts
  series 2000 WeightTraining 52 3 7 2700 NULL NULL NULL
  logs 2000 52 0
  rate "sport_type = 'WeightTraining'" 6
}

# the break: six whole calendar months with no session, ending three
# months back
gap_end="date('now', 'start of month', '-3 months')"
gap_start="date('now', 'start of month', '-9 months')"
shape_gaps() {
  # after the break: rides and runs from its end to today
  printf "WITH RECURSIVE k(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM k WHERE date(%s, '+' || ((i + 1) * 4) || ' days') <= date('now'))\n" "$gap_end"
  printf "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, avg_hr, avg_watts, weighted_avg_watts, device_watts, synced_at)\n"
  printf "SELECT 1000 + i, 'after the break ' || i, CASE WHEN i %% 2 = 0 THEN 'Ride' ELSE 'Run' END, date(%s, '+' || (i * 4) || ' days') || 'T07:30:00Z', 1800, CASE WHEN i %% 2 = 0 THEN 15000 ELSE 5200 END, NULL, CASE WHEN i %% 2 = 0 THEN 200 + i ELSE NULL END, CASE WHEN i %% 2 = 0 THEN 200 + i ELSE NULL END, CASE WHEN i %% 2 = 0 THEN 1 ELSE NULL END, 0 FROM k;\n" "$gap_end"
  # before the break: a year of the same, ending the day it starts
  printf "WITH RECURSIVE k(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM k WHERE i < 90)\n"
  printf "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, avg_hr, avg_watts, weighted_avg_watts, device_watts, synced_at)\n"
  printf "SELECT 2000 + i, 'before the break ' || i, CASE WHEN i %% 2 = 0 THEN 'Ride' ELSE 'Run' END, date(%s, '-' || (i * 4) || ' days') || 'T07:30:00Z', 1800, CASE WHEN i %% 2 = 0 THEN 15000 ELSE 5400 END, NULL, CASE WHEN i %% 2 = 0 THEN 240 - i / 3 ELSE NULL END, CASE WHEN i %% 2 = 0 THEN 240 - i / 3 ELSE NULL END, CASE WHEN i %% 2 = 0 THEN 1 ELSE NULL END, 0 FROM k;\n" "$gap_start"
  streams "sport_type = 'Ride'" watts
  streams "sport_type = 'Run'" dist
}

shape_single_sport() {
  series 1000 Ride 220 1 3 3600 32000 NULL "230 + ((i / 20) % 4) * 8"
  streams "sport_type = 'Ride'" watts
}

shape_rich() {
  series 10000 Ride 420 1 3 3600 34000 150 "260 - ((i / 30) % 5) * 9"
  streams "sport_type = 'Ride' AND id % 2 = 0" "watts hr"
  series 20000 Run 300 2 5 2400 "6800 - ((i / 25) % 4) * 150" 156 NULL
  streams "sport_type = 'Run' AND id % 2 = 0" "dist hr"
  series 30000 Rowing 120 4 12 1800 7000 NULL "200 + ((i / 15) % 3) * 6"
  streams "sport_type = 'Rowing'" watts
  series 40000 Swim 100 6 14 2400 2200 NULL NULL
  streams "sport_type = 'Swim'" dist
  series 50000 WeightTraining 200 3 7 3000 NULL 120 NULL
  logs 50000 60 1
  rate "sport_type = 'WeightTraining'" 7
  series 60000 Yoga 60 5 20 3600 NULL 95 NULL
  series 70000 Walk 80 2 15 3600 5000 98 NULL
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
  "$fn" > "$home/shape.sql"
  sqlite3 -bail "$db" < "$home/shape.sql"
  HOME="$home" "$cli" analyze > "$home/analyze.log" 2>&1 || { cat "$home/analyze.log" >&2; echo "fake-athletes: $s: stride analyze failed" >&2; exit 1; }
  # a sync as of now: the window runs its own only an hour after the last
  sqlite3 "$db" "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', CAST(strftime('%s', 'now') AS TEXT));"
  n="$(sqlite3 "$db" "SELECT COUNT(*) FROM activities")"
  t="$(sqlite3 "$db" "SELECT COALESCE(group_concat(fam || ' ' || kind || ' ' || n, ', '), 'none') FROM (SELECT fam, kind, COUNT(*) AS n FROM monthly_threshold GROUP BY fam, kind ORDER BY fam, kind)")"
  echo "fake-athletes: $s: $n activities; months of each trend: $t"
done
