#!/usr/bin/env bash
# A new athlete's first day, then every reading and writing command on a
# trained fake athlete's history, with a published stride command.
#
#   walk.sh first <stride> <e2e harness>   connect, first sync and first reads against the mock Strava
#   walk.sh commands <stride> <home>       the main commands on a fake athlete's home
set -uo pipefail
mode=$1
stride=$2
case "$(uname -s)" in MINGW* | MSYS*) win=1 ;; *) win="" ;; esac
native() { if [ -n "$win" ]; then cygpath -w "$1"; else printf '%s' "$1"; fi; }
run() { if [ -n "$win" ]; then env -u HOME USERPROFILE="$(native "$home")" "$stride" "$@"; else HOME="$home" "$stride" "$@"; fi; }
bad=0
ok() { echo "ok    $1"; }
no() { echo "::error::FAIL $1: $2"; bad=$((bad + 1)); }
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "expected '$3', got '$2'"; fi; }
# both forms of one command: the envelope conforms to its schema, and the
# screen prints and exits 0
both() {
  local schema=$1 out rc v
  shift
  out="$(run "$@" --json 2>"$tmp/err")"; rc=$?
  if [ $rc -ne 0 ]; then no "stride $* --json" "exit $rc: $(head -c 400 <<<"$out")$(head -c 200 "$tmp/err")"; return; fi
  [ "$(jq -r .schema_version <<<"$out" | tr -d '\r')" = 4 ] || { no "stride $* --json" "not envelope 4"; return; }
  v="$(jq .data <<<"$out" | jq -nr --slurpfile schema "schemas/v4/$schema.json" -f tools/validate.jq 2>&1)"
  [ -z "$v" ] || { no "stride $* --json" "$(head -c 400 <<<"$v")"; return; }
  if [ "${screen:-1}" = 1 ]; then
    run "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?
    [ $rc -eq 0 ] && [ -s "$tmp/out" ] || { no "stride $*" "exit $rc: $(head -c 300 "$tmp/out" "$tmp/err")"; return; }
  fi
  ok "stride $*"
}
pick() { jq -r "$1" | tr -d '\r'; }
tmp="$(mktemp -d)"
mpid=""
trap '[ -z "$mpid" ] || kill $mpid 2>/dev/null; rm -rf "$tmp"' EXIT

if [ "$mode" = first ]; then
  home="$tmp/athlete"; mkdir -p "$home"
  : > "$tmp/mock.log"
  E2E_MODE=mock MOCK_PORT=0 "$3" > "$tmp/mock.log" 2>&1 &
  mpid=$!
  base=""
  for _ in $(seq 1 300); do
    p="$(tr -d '\r' < "$tmp/mock.log" | sed -n 's|^Listening on <http://127\.0\.0\.1:\([0-9][0-9]*\)>.*|\1|p')"
    [ -z "$p" ] || { base="http://127.0.0.1:$p"; break; }
    kill -0 $mpid 2>/dev/null || break
    sleep 0.1
  done
  [ -n "$base" ] || { echo "::error::the mock Strava did not start"; cat "$tmp/mock.log"; exit 1; }
  export STRIDE_API_BASE="$base"
  step() { run setup "$@" --json 2>/dev/null | pick .data.next_step; }
  is "setup on an empty home asks for the Strava app" "$(step)" strava_app
  is "the client id alone is not enough" "$(step client_id=e2e-id)" strava_app
  is "the secret moves on to authorize" "$(step client_secret=e2e-secret)" authorize
  is "the redirected address authorizes" "$(step 'code=http://localhost/?state=&code=fakecode&scope=read,activity:read_all')" timezone
  is "a known timezone is taken" "$(step timezone=America/Chicago)" activities
  is "a bare call lists the activities and asks for zones" "$(step)" zones
  is "the proposed maximum heart rate is accepted" "$(step max_hr=175)" efforts
  is "a told ride is kept" "$(step ride_effort=20m/230W)" efforts
  is "a declined erg effort reaches the first sync" "$(step row_effort=none)" sync
  last="$(run setup --json 2>/dev/null)"
  is "the first sync completes setup" "$(pick '[(.data.ran | index("sync") != null), .data.complete, .data.next_step] | @tsv' <<<"$last")" "$(printf 'true\ttrue\tdone')"
  screen=1
  both summary summary
  both doctor doctor
  both activities activities
  both week week
  is "both sessions arrived" "$(run activities --json | pick '.data | length')" 2
  both sync sync
else
  home="$3"
  day() { date -u -d "$1 days" +%F 2>/dev/null || date -u -v"+$1d" +%F; }
  both analyze analyze
  for c in summary doctor stats season activities week plan events zones strength load; do both "$c" "$c"; done
  both activities activities 5 Ride
  both week week all
  both compare compare
  both compare compare 28d
  both review review
  both top top load 5
  both power_curve power-curve 365
  both pace_curve pace-curve 365 Run
  both tte tte 250
  both progress progress
  both reps reps
  both project project "$(day 21)"
  id="$(run activities 5 Ride --json | pick ".data[0].id")"
  case "$id" in [0-9]*) ok "a ride to work on ($id)" ;; *) no "a ride to work on" "no id: $id" ;; esac
  both activity activity "$id"
  d="$(day 40)"
  sid="$(run plan add "$d" endurance "easy hour" "audit" "1x60:00@Z2" --json | pick .data.id)"
  case "$sid" in [0-9]*) ok "stride plan add (session $sid)" ;; *) no "stride plan add" "no id: $sid" ;; esac
  screen=0
  both relabel relabel "$sid" endurance "easy ride" "audit"
  both skip skip "$sid" "audit"
  both rate rate "$id" 6
  both mark mark "$id" ftp20
  both unmark unmark "$id"
  both tell tell ride 20m/230W
  both untell untell ride
  eid="$(run event add "$d" "Audit race" --json | pick .data.id)"
  case "$eid" in [0-9]*) ok "stride event add (event $eid)" ;; *) no "stride event add" "no id: $eid" ;; esac
  screen=1
  both events events
  screen=0
  both event_remove event remove "$eid"
  for old in "test $id ftp20" "week add $d endurance a b"; do
    # shellcheck disable=SC2086
    if run $old --json >/dev/null 2>&1; then no "the old words: stride $old" "still accepted"; else ok "the old words are refused: stride ${old%% *}"; fi
  done
fi
[ "$bad" = 0 ] || { echo "$bad checks failed"; exit 1; }
echo "every check passed"
