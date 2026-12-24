#!/usr/bin/env sh
# release-fixtures: a database made by a released stride's own binary, one per
# released schema version, for the e2e arm that migrates each to the current
# schema (tests/E2eDatabase.roc, b_release_migrations!).
#
# Usage: sh tools/release-fixtures.sh OUT TAG...
#
# For each TAG it downloads that release's CLI for this host with
# `gh release download` (the network and gh are needed), runs the release's
# `init` in a sandboxed HOME, writes the synthetic rows below into the tables
# that release created, runs the release's own `analyze`, and writes
# OUT/schema-<N>.sql: a `sqlite3 .dump` of the database followed by the
# release's `PRAGMA user_version`. It prints one line per TAG,
# `TAG<TAB>N<TAB>schema-<N>.sql`, the row tests/fixtures/db/releases.tsv holds
# for it. Two releases on one schema version write the same file name; the
# later TAG given keeps it.
#
# The rows are synthetic, never an athlete's:
# - mirror tier: four activities (two rides, a run, a lift), so that analyze
#   and summary have a history to read;
# - judgment tier: the four heart-rate zone ceilings, a timezone, fake Strava
#   tokens and app credentials, planned sessions open (with a target), done,
#   done without an activity (a rest day), skipped, and skipped with a
#   substitute, a rating, an event, a threshold test and a told effort.
# Each row is written with the columns the release's table has and nothing
# else, so a release that predates a column, a status or a table simply lacks
# it. A table that needs a NOT NULL column the seed does not give fails the
# run, naming the table and the column.
#
# No real data and no live ~/.stride: every HOME is a fresh mktemp folder.
set -eu
export LC_ALL=C

out=${1:-}
[ -n "$out" ] && [ $# -ge 2 ] || { echo "usage: sh tools/release-fixtures.sh OUT TAG..." >&2; exit 2; }
shift
mkdir -p "$out"
command -v gh >/dev/null || { echo "release-fixtures: gh is not installed" >&2; exit 4; }
command -v sqlite3 >/dev/null || { echo "release-fixtures: sqlite3 is not installed" >&2; exit 4; }

case "$(uname -s)" in
  Darwin) os=macos ;;
  Linux) os=linux ;;
  *) echo "release-fixtures: runs on macOS or Linux" >&2; exit 4 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=x86_64 ;;
  arm64 | aarch64) arch=arm64 ;;
  *) echo "release-fixtures: no release binary for $(uname -m)" >&2; exit 4 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for tag in "$@"; do
  dir="$work/$tag"
  mkdir -p "$dir/home"
  # the CLI asset's name changed when the window's packages joined the release
  bin=""
  for asset in "stride-cli-$os-$arch" "stride-$os-$arch"; do
    if gh release download "$tag" -R eschizoid/stride -p "$asset" -D "$dir" >/dev/null 2>&1; then
      bin="$dir/$asset"
      break
    fi
  done
  [ -n "$bin" ] || { echo "release-fixtures: $tag has no CLI for $os-$arch" >&2; exit 4; }
  chmod +x "$bin"

  HOME="$dir/home" "$bin" init >/dev/null 2>&1 || { echo "release-fixtures: $tag: init failed" >&2; exit 4; }
  db="$dir/home/.stride/db.sqlite"
  [ -f "$db" ] || { echo "release-fixtures: $tag: init made no database" >&2; exit 4; }

  # one row into a table, with the columns the table has
  put() {
    t=$1
    shift
    present=" $(sqlite3 "$db" "SELECT name FROM pragma_table_info('$t')" | tr '\n' ' ') "
    names=""
    vals=""
    for pair in "$@"; do
      c=${pair%%=*}
      v=${pair#*=}
      case "$present" in *" $c "*)
        names="$names${names:+, }$c"
        vals="$vals${vals:+, }$v"
        ;;
      esac
    done
    need=$(sqlite3 "$db" "SELECT name FROM pragma_table_info('$t') WHERE \"notnull\" = 1 AND dflt_value IS NULL AND pk = 0")
    for c in $need; do
      case ", $names," in *", $c,"*) ;; *)
        echo "release-fixtures: $tag: $t needs $c, which the seed does not give" >&2
        exit 4
        ;;
      esac
    done
    sqlite3 "$db" "INSERT OR REPLACE INTO $t ($names) VALUES ($vals)"
  }
  has() { [ "$(sqlite3 "$db" "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = '$1'")" = 1 ]; }

  put activities id=1001 "name='Fixture ride'" "sport_type='Ride'" "start_local='2026-06-01T07:00:00Z'" moving_time=3600 distance=30000 elevation=150 avg_watts=200 avg_hr=140 device_watts=1 trainer=0
  put activities id=1002 "name='Fixture run'" "sport_type='Run'" "start_local='2026-06-03T07:00:00Z'" moving_time=2700 distance=7500 elevation=40 avg_hr=150 trainer=0
  put activities id=1003 "name='Fixture lift'" "sport_type='WeightTraining'" "start_local='2026-06-05T18:00:00Z'" moving_time=2400 distance=0 elevation=0 trainer=0
  put activities id=1004 "name='Fixture long ride'" "sport_type='Ride'" "start_local='2026-06-07T07:00:00Z'" moving_time=5400 distance=45000 elevation=300 avg_watts=180 avg_hr=135 device_watts=1 trainer=0

  for kv in hr_z1_max=130 hr_z2_max=145 hr_z3_max=160 hr_z4_max=172 timezone=America/Chicago \
    strava_access_token=fixture-access-token strava_refresh_token=fixture-refresh-token \
    strava_expires_at=1767225600 strava_client_id=12345 strava_client_secret=fixture-client-secret; do
    put config "key='${kv%%=*}'" "value='${kv#*=}'"
  done

  if has planned_sessions; then plan=planned_sessions; else plan=prescriptions; fi
  put "$plan" id=1 "created_at='2026-06-01T00:00:00Z'" "target_date='2026-06-10'" "session_type='threshold'" "detail='Ride 3x12 min'" "rationale='build'" "status='open'" target_reps=3 target_dur_s=720 target_watts=230 "target_literal='3x12:00@230W'"
  put "$plan" id=2 "created_at='2026-06-01T00:00:00Z'" "target_date='2026-06-07'" "session_type='endurance'" "detail='Ride 90 min'" "rationale='base'" completed_activity_id=1004 "status='done'"
  put "$plan" id=3 "created_at='2026-06-01T00:00:00Z'" "target_date='2026-06-06'" "session_type='rest'" "detail='Rest day'" "rationale='recover'" "status='done'"
  put "$plan" id=4 "created_at='2026-06-01T00:00:00Z'" "target_date='2026-06-04'" "session_type='threshold'" "detail='Ride 2x20 min'" "rationale='build'" "status='skipped'" "skipped_reason='travel'"
  put "$plan" id=5 "created_at='2026-06-01T00:00:00Z'" "target_date='2026-06-03'" "session_type='vo2max'" "detail='Ride 5x4 min'" "rationale='top end'" "status='skipped'" "skipped_reason='ran instead'" substitute_activity_id=1002
  if has ratings; then put ratings activity_id=1003 rpe=7 "rated_at='2026-06-05T20:00:00Z'"; fi
  if has rating_declined; then put rating_declined activity_id=1002 "declined_at='2026-06-03T20:00:00Z'"; fi
  if has events; then put events id=1 "created_at='2026-06-01T00:00:00Z'" "event_date='2026-09-20'" "name='Autumn century'"; fi
  if has threshold_tests; then put threshold_tests activity_id=1001 "kind='ftp20'" "signal='power'" value=250 "marked_at='2026-06-01T09:00:00Z'"; fi
  if has told_efforts; then put told_efforts "sport='run'" "relation='riegel_hour'" "setting=''" metres=5000 seconds=1500 "effort_date='2026-05-30'" "told_on='2026-06-01'"; fi

  analyzed=0
  HOME="$dir/home" "$bin" analyze >/dev/null 2>&1 || analyzed=$?
  version=$(sqlite3 "$db" "PRAGMA user_version")
  sqlite3 "$db" "PRAGMA wal_checkpoint(TRUNCATE)" >/dev/null
  file="schema-$version.sql"
  {
    printf -- '-- A database made by stride %s (schema %s) with tools/release-fixtures.sh: its own\n' "$tag" "$version"
    printf -- '-- init, the synthetic rows that script writes, then its own analyze (exit %s).\n' "$analyzed"
    sqlite3 "$db" .dump
    printf 'PRAGMA user_version = %s;\n' "$version"
  } > "$out/$file"
  printf '%s\t%s\t%s\n' "$tag" "$version" "$file"
done
