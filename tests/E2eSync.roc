# The sync drivers (sync, skips, laps, notes, ids), each run against the mock
# instance the e2e-sync recipe starts for it, and the helpers every driver uses to
# reach a mock.

import pf.Stdout
import pf.Cmd
import pf.OsStr
import pf.Sleep
import E2eKit exposing [check!, check_near!, clear_of_midnight!, clear_of_quarter_mark!, env_or!, exit_status_within!, from_harness!, need, next_window!, reset_sqlite_errors!, seed_power_hr_stream!, seed_power_stream!, sfloat, sh!, sql!, sqlite_errors!, str_to_i64, stride!, stride_env!]

E2eSync :: [].{
	# ── sync mode: drive the real sync path against a running mock (a sibling instance
	# started with E2E_MODE=mock). Seeds an EXPIRED token so sync must refresh first,
	# then asserts token refresh + activity/stream pull. Mirrors old tests/e2e_sync.sh.
	# TSS uses each sport's DERIVED FTP — no ftp_<sport> key is set, because setting one is
	# refused. The power Ride (501) scores from its own stream; the HR-only Rowing row (502)
	# has no power, so it falls to HR. ───────────────────────────────────────────────────
	run_sync! : () => Try({}, _)
	run_sync! = || {
		clear_of_midnight!(480)
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"

		_ = wait_ready!(base, 50)
		check!("mock strava came up on ${base}", mock_up!(base))?

		_ = sync_stride!(bin, home, base, ["init"])
		_ = sync_stride!(bin, home, base, ["config", "set", "hr_z1_max", "123"])
		_ = sync_stride!(bin, home, base, ["config", "set", "hr_z2_max", "153"])
		_ = sync_stride!(bin, home, base, ["config", "set", "hr_z3_max", "168"])
		_ = sync_stride!(bin, home, base, ["config", "set", "hr_z4_max", "183"])

		# ── auth, end to end against the mock. The ONE payload path no other
		# pass reaches: `just schema-check` selects mutates/network/interactive ==
		# false, and auth sets all three the other way (the ADR 0000 s9c set), so
		# without this arm the success envelope is pinned by nothing. HERE rather than
		# b_auth! because it needs the mock's /oauth/token; b_auth! keeps the refusal
		# paths, which need no network.
		ahome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = sync_stride!(bin, ahome, base, ["init"])
		auth_ok = Str.trim(sh!("echo fakecode | env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ahome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=json '${bin}' auth 2>/dev/null"))
		check!("auth's success payload conforms to its schema", Str.trim(sh!("printf '%s' '${auth_ok}' | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v4/auth.json -f tools/validate.jq 2>&1")) == "")?
		check!("...reporting the authorization it actually performed", Str.trim(sh!("printf '%s' '${auth_ok}' | jq -r '.data.authorized'")) == "true")?
		# `tojson`, NOT `== "9999999999"`: the validator's integer test is `floor($v) == $v`,
		# which `9999999999.0` passes, and a `"expires_at":9` substring passes too. The record
		# literal carries no annotation and its render closure is `|_|`, so nothing in the
		# source pins the type — the only thing making this an integer is `TokenResp.expires_at`
		# two hops away in `decode_tokens`. The mock's value is deliberately not 0 or 1.
		check!("...with an expiry the validator itself cannot type-check", Str.trim(sh!("printf '%s' '${auth_ok}' | jq -r '.data.expires_at | tojson'")) == "9999999999")?
		# ...and the EFFECT, not just the envelope: `authorized: true` is a claim about
		# database state, and deleting `save_tokens!` left the envelope checks green
		# while auth stored nothing and the next sync answered not_authenticated.
		# These replace a `!contains(out, "mock-access")` check that was an absence
		# assertion three ways over (passed on an error envelope, empty string, crash;
		# redundant beside additionalKeys: false; fixture-coupled to the mock's token
		# name). The pair asserts the tokens ARE in the db and the schema keeps them
		# OUT of the payload.
		adb = "${ahome}/.stride/db.sqlite"
		check!("...and the tokens it says it stored are actually in the db", Str.trim(sql!(adb, "SELECT value FROM config WHERE key='strava_access_token';")) == "mock-access")?
		check!("...both of them, since a dead refresh token bricks the next sync", Str.trim(sql!(adb, "SELECT value FROM config WHERE key='strava_refresh_token';")) == "mock-refresh")?
		check!("...and the expiry it REPORTED is the one it persisted", Str.trim(sql!(adb, "SELECT value FROM config WHERE key='strava_expires_at';")) == "9999999999")?
		# ...and the CLIENT CREDS, written by the two lines immediately after save_tokens!.
		# Deleting those left all three checks above green, and the failure is delayed, which
		# is worse: sync works that afternoon on the still-fresh access token, and the next
		# morning the refresh path raises MissingEnv and the user is told to open an issue.
		check!("...and the client creds beside them, whose loss surfaces a day later as a bug report", Str.trim(sql!(adb, "SELECT value FROM config WHERE key='strava_client_id';")) == "e2e-id")?
		check!("...both, since either one missing breaks the refresh", Str.trim(sql!(adb, "SELECT value FROM config WHERE key='strava_client_secret';")) == "e2e-secret")?
		# ...and the `--json` form itself. Every check above uses
		# STRIDE_FORMAT=json, which never reaches `--json`'s re-exec in main.roc — a
		# different mechanism that has to preserve stdin (the paste), stdout (the
		# envelope) and the exit code. A break there breaks `stride auth --json |
		# tail -1 | jq` while every check above still passes.
		auth_flag = Str.trim(sh!("echo fakecode | env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ahome}' STRIDE_API_BASE='${base}' '${bin}' auth --json 2>/dev/null | tail -1 | jq -r '.data.authorized'"))
		check!("...and --json, the flag the bug report names, survives its re-exec with stdin", auth_flag == "true")?
		# a STRIDE_API_BASE naming another host is refused before anything is sent:
		# never replaced by real Strava, so a misconfigured test cannot reach it
		refused_sync = Str.trim(sh!("HOME='${ahome}' STRIDE_API_BASE='http://strava.invalid' STRIDE_FORMAT=json '${bin}' sync 2>/dev/null; echo \" $?\""))
		check!("a disallowed STRIDE_API_BASE refuses sync loudly (${refused_sync})", Str.contains(refused_sync, "\"code\":\"refused_api_base\"") and Str.ends_with(refused_sync, " 1"))?
		refused_auth = Str.trim(sh!("echo fakecode | env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ahome}' STRIDE_API_BASE='http://strava.invalid' STRIDE_FORMAT=json '${bin}' auth 2>/dev/null"))
		check!("...and the token exchange the same way", Str.contains(refused_auth, "\"code\":\"refused_api_base\""))?
		_ = sh!("rm -rf '${ahome}'")

		# ── setup (#644), end to end against the mock from an EMPTY home: no init, no
		# environment credentials. Each call supplies one value and is answered with
		# the next step, so the walk is driven the way a coach drives it. The code
		# arrives as the whole redirected address, the shape a paste takes.
		shome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		sdb = "${shome}/.stride/db.sqlite"
		su! = |args, filter| Str.trim(sh!("HOME='${shome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=json '${bin}' setup ${args} 2>/dev/null | jq -r '${filter}'"))
		first = su!("", "[.data.next_step, .data.interactive, (.data.ran | join(\",\")), (.data.steps[0] | \"\\(.step):\\(.done)\")] | @tsv")
		check!("setup on an empty home creates the database and asks for the Strava app (${first})", first == "strava_app\ttrue\tinit\tinit:true")?
		check!("setup's payload conforms to its schema", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq '.data' | jq -r --slurpfile schema schemas/v4/setup.json -f tools/validate.jq 2>&1")) == "")?
		check!("...and a rerun repeats nothing", su!("", ".data.ran | length") == "0")?
		check!("one credential is not the app", su!("client_id=e2e-id", ".data.next_step") == "strava_app")?
		check!("both move on to authorize, with the client's authorize address", su!("client_secret=e2e-secret", "[.data.next_step, (.data.authorize_url | contains(\"client_id=e2e-id\"))] | @tsv") == "authorize\ttrue")?
		check!("doctor says no timezone is set yet", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.timezone_known'")) == "false")?
		check!("the redirected address authorizes and stores the tokens", su!("'code=http://localhost/?state=&code=fakecode&scope=read,activity:read_all'", ".data.next_step") == "timezone" and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key='strava_refresh_token';")) == "mock-refresh")?
		check!("an address with no code is refused, not sent", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 'code=http://localhost/?state=&error=access_denied' 2>/dev/null")), "\"code\":\"bad_value\""))?
		check!("a zone the system does not know is refused", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup timezone=Not/AZone 2>/dev/null")), "\"code\":\"bad_value\""))?
		check!("a known zone is stored and the walk moves to the activity list", su!("timezone=America/Chicago", "[.data.next_step, (.data.needs | length)] | @tsv") == "activities\t0" and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key='timezone';")) == "America/Chicago")?
		check!("...asking nothing about units: a scripted setup stores no units row", Str.trim(sql!(sdb, "SELECT COUNT(*) FROM config WHERE key = 'units';")) == "0")?
		check!("...and doctor now reports the timezone known", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.timezone_known'")) == "true")?
		check!("a key setup does not take is refused by name", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup bogus=1 2>/dev/null")), "\"code\":\"unknown_key\""))?
		check!("an implausible heart rate is refused", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup threshold_hr=500 2>/dev/null")), "\"code\":\"bad_value\""))?
		# a call with no value RUNS the step that needs none: the activity list, before
		# any stream, and the zones step then proposes from its heart rates. 501 carries
		# a strap spike (209) no other session reaches, so the proposal is 502's 175
		# and the zones it gives come from the max-HR rule.
		listed = su!("", "[(.data.ran | index(\"activities\") != null), .data.next_step, .data.max_hr_proposed, (.data.zone_bounds_proposed | map(tostring) | join(\",\"))] | @tsv")
		check!("a bare call lists the activities and proposes zones from them, ignoring one session's strap spike (${listed})", listed == "true\tzones\t175\t134,141,149,156")?
		check!("...listing every activity before fetching any stream", Str.trim(sql!(sdb, "SELECT (SELECT COUNT(*) FROM activities) || '/' || (SELECT COUNT(*) FROM streams);")) == "2/0")?
		check!("...with each session's maximum heart rate in the mirror", Str.trim(sql!(sdb, "SELECT group_concat(CAST(max_hr AS INTEGER), ',') FROM (SELECT max_hr FROM activities ORDER BY id);")) == "209,175")?
		check!("...and an instruction an agent can act on, naming the value to accept", Str.contains(su!("", ".data.instruction"), "stride setup max_hr=175"))?
		check!("the setup payload with a proposal conforms to its schema", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq '.data' | jq -r --slurpfile schema schemas/v4/setup.json -f tools/validate.jq 2>&1")) == "")?
		check!("one threshold HR sets all four zone bounds and the walk reaches the told efforts, asking for the ride and the erg row the list holds", su!("threshold_hr=165", "[.data.next_step, (.data.needs | join(\",\")), .data.max_hr_proposed] | @tsv") == "efforts\tride_effort,row_effort\t0" and Str.trim(sql!(sdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "140,147,155,163")?
		check!("...and accepting the proposal stores the zones it showed", su!("max_hr=175", ".data.next_step") == "efforts" and Str.trim(sql!(sdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "134,141,149,156")?
		# the told efforts (ADR 0032): each answer is kept in the athlete's words,
		# a refused one is refused by name and kept nowhere, and `none` keeps a
		# declined sport, after which the walk reaches the first sync
		check!("the efforts step tells the agent never to invent an effort", Str.contains(su!("", ".data.instruction"), "Never invent one"))?
		check!("the setup payload at the efforts step conforms to its schema", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq '.data' | jq -r --slurpfile schema schemas/v4/setup.json -f tools/validate.jq 2>&1")) == "")?
		# a ride scored against a threshold stride measured: the athlete is not
		# asked for a number the training already gave
		_ = sql!(sdb, "INSERT INTO activity_metrics (activity_id, ftp_source_used) SELECT MIN(id), 'derived' FROM activities WHERE sport_family = 'Ride';")
		check!("a sport stride measured a threshold for is not asked about", su!("max_hr=175", "[.data.next_step, (.data.needs | join(\",\"))] | @tsv") == "efforts\trow_effort")?
		_ = sql!(sdb, "DELETE FROM activity_metrics WHERE ftp_source_used = 'derived';")
		check!("a told ride is kept and the step asks for the erg row alone", su!("ride_effort=20m/230W", "[.data.next_step, (.data.needs | join(\",\"))] | @tsv") == "efforts\trow_effort" and Str.trim(sql!(sdb, "SELECT relation || ',' || CAST(watts AS INTEGER) FROM told_efforts WHERE sport = 'ride';")) == "ftp20,230")?
		check!("a 2,000 m erg piece is refused by name and kept nowhere", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup row_effort=2000m/8:10 2>/dev/null")), "\"code\":\"effort_out_of_range\"") and Str.trim(sql!(sdb, "SELECT COUNT(*) FROM told_efforts WHERE sport = 'row';")) == "0")?
		check!("`none` keeps the erg row declined and the walk reaches sync", su!("row_effort=none", ".data.next_step") == "sync" and Str.trim(sql!(sdb, "SELECT relation FROM told_efforts WHERE sport = 'row';")) == "declined")?
		# read from a call that supplies a value, which only applies it: a bare call
		# here would RUN the sync step
		sync_instr = su!("max_hr=175", ".data.instruction")
		check!("the sync step never sends the agent to a separate sync or analyze", !(Str.contains(sync_instr, "stride sync")) and !(Str.contains(sync_instr, "stride analyze")))?
		check!("...and tells it not to call again before resume_at", Str.contains(sync_instr, "Do not call it again before resume_at"))?
		_ = sh!("HOME='${shome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=json '${bin}' setup >'${shome}/sync-step.json' 2>/dev/null")
		sq! = |q| Str.trim(sh!("jq -r '${q}' '${shome}/sync-step.json'"))
		sync_step = sq!("[(.data.ran | index(\"sync\") != null), .data.complete, .data.next_step, ([.data.steps[].done] | all), .data.owed, (.data.resume_at == \"\")] | @tsv")
		check!("a bare call at the sync step runs the first sync and setup is complete (${sync_step})", sync_step == "true\ttrue\tdone\ttrue\t0\ttrue")?
		check!("...analyzed inside it, with no analyze call", Str.trim(sql!(sdb, "SELECT COUNT(*) FROM activity_metrics;")) == "2")?
		check!("...and that payload conforms to its schema", Str.trim(sh!("jq '.data' '${shome}/sync-step.json' | jq -r --slurpfile schema schemas/v4/setup.json -f tools/validate.jq 2>&1")) == "")?
		_ = sh!("rm -rf '${shome}'")
		# the human walk from the same point: Enter at the proposal accepts it, and the
		# first sync runs to its end inside setup
		hhome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		hdb = "${hhome}/.stride/db.sqlite"
		_ = sync_stride!(bin, hhome, base, ["init"])
		_ = sql!(hdb, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('timezone','America/Chicago');")
		walked = sh!("printf '\\n\\n\\n' | HOME='${hhome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=human '${bin}' setup 2>'${hhome}/setup.err'")
		check!("human setup proposes zones from the activities, naming the spike it set aside", Str.contains(walked, "maximum heart rate at 175 bpm") and Str.contains(walked, "209 bpm, in one session only, is set aside as a likely strap spike") and Str.contains(walked, "threshold heart rate of 158 bpm") and Str.contains(walked, "134 / 141 / 149 / 156"))?
		check!("...stores them on Enter", Str.trim(sql!(hdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "134,141,149,156")?
		check!("...saying they are saved without repeating the bounds it just showed", Str.contains(walked, "Zones saved.") and List.len(Str.split_on(walked, "134 / 141 / 149 / 156")) == 2)?
		listings = Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${hhome}/setup.err' | grep -c '^activity list .*checked'"))
		check!("...listing the activities once in the whole walk (${listings})", listings == "1")?
		check!("...and runs the first sync to the end, everything analyzed", Str.contains(walked, "everything analyzed") and Str.trim(sql!(hdb, "SELECT COUNT(*) FROM activity_metrics;")) == "2")?
		check!("...never telling the athlete to run sync again or analyze, or to wait a vague while", !(Str.contains(walked, "sync` again")) and !(Str.contains(walked, "`stride analyze`")) and !(Str.contains(walked, "15 minutes")) and !(Str.contains(walked, "tomorrow")))?
		check!("...asks the told efforts in plain words, keeping each sport skipped at Enter as declined", Str.contains(walked, "Cycling: your best recent 20-minute (or 60-minute) average power from a power meter") and Str.contains(walked, "Rowing (erg): a recent hard piece of 20 minutes or more") and Str.trim(sql!(hdb, "SELECT group_concat(sport || ':' || relation, ',') FROM (SELECT sport, relation FROM told_efforts ORDER BY sport);")) == "ride:declined,row:declined")?
		check!("...and leaves setup complete", Str.trim(sh!("HOME='${hhome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq -r '.data.complete'")) == "true")?
		_ = sh!("rm -rf '${hhome}'")
		# the secret through the environment, as the strava_app instruction tells a
		# coach to pass it: setup stores it, so a later call without the variable
		# still finds the app and can authorize
		ehome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		eu! = |envs, args, filter| Str.trim(sh!("HOME='${ehome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=json ${envs} '${bin}' setup ${args} 2>/dev/null | jq -r '${filter}'"))
		_ = eu!("", "client_id=e2e-id", ".data.next_step")
		check!("a secret given through STRAVA_CLIENT_SECRET is stored by setup", eu!("STRAVA_CLIENT_SECRET=e2e-secret", "", "[.data.next_step, (.data.ran | index(\"client_secret\") != null)] | @tsv") == "authorize\ttrue")?
		check!("...so a call without the variable still moves on from the app", eu!("", "", ".data.next_step") == "authorize")?
		check!("...and the code exchange finds both credentials", eu!("", "'code=http://localhost/?state=&code=fakecode'", ".data.next_step") == "timezone")?
		_ = sh!("rm -rf '${ehome}'")

		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','stale-access'),('strava_refresh_token','stale-refresh'),('strava_expires_at','1');")

		first_sync = sync_stride!(bin, home, base, ["sync"])
		tok = Str.trim(sql!(db, "SELECT value FROM config WHERE key='strava_access_token';"))
		check!("expired token refreshed via /oauth/token (stale-access -> mock-access)", tok == "mock-access")?

		# the first sync sees both mock activities for the first time, so both are NEW.
		# Asserting 2/0 rather than just "some number" — a classifier stuck on Updated, or one
		# that counted every re-listed row as new, would both pass a looser check.
		check!("first sync reports 2 new", Str.contains(first_sync, "\"new_activities\":2"))?
		check!("...and 0 updated", Str.contains(first_sync, "\"updated_activities\":0"))?
		# sync analyzes as data lands: no analyze call has run in this home yet
		check!("the first sync analyzed everything it fetched, with no analyze call", Str.contains(first_sync, "\"analyzed\":true") and Str.trim(sql!(db, "SELECT COUNT(*) FROM activity_metrics;")) == "2")?
		check!("...and owes nothing, so it names no time to continue", Str.contains(first_sync, "\"resume_at\":\"\""))?
		# one read for the list's page and one for each stream and route asked
		# for: the moving, grade and cadence streams ride the streams read
		reads_first = Str.trim(sql!(db, "SELECT value FROM config WHERE key='strava_reads_today';"))
		check!("the first sync spends one read on the list and one per stream and route, asking for no read of its own for the added stream types (${reads_first})", reads_first == "5")?
		# the list's indoor flag, power-meter flag and workout type, as the mock
		# lists them: set on 501; on 502 the flag is set, the workout type null
		# and the power-meter flag left out, so those two read unknown
		flags = Str.trim(sql!(db, "SELECT group_concat(COALESCE(trainer, 'null') || ',' || COALESCE(device_watts, 'null') || ',' || COALESCE(workout_type, 'null'), '/') FROM (SELECT * FROM activities ORDER BY id);"))
		check!("sync stores the list's trainer, device_watts and workout_type, and reads a null or absent one as unknown (${flags})", flags == "0,1,12/1,null,null")?
		# the streams read asks for the moving, grade and cadence types, which the
		# mock answers only when asked, and the stored body keeps each as sent
		extra = Str.trim(sql!(db, "SELECT json_array_length(raw_json, '$.moving.data') || ',' || json_extract(raw_json, '$.moving.data[1800]') || ',' || json_extract(raw_json, '$.moving.data[0]') || ',' || json_extract(raw_json, '$.grade_smooth.data[1]') || ',' || json_extract(raw_json, '$.cadence.data[3]') FROM streams WHERE activity_id = 501;"))
		check!("sync stores the moving, grade_smooth and cadence streams beside the others (${extra})", extra == "3600,0,1,-0.5,88")?
		# each session is read as working and resting stretches by its sport's
		# signal: the power ride by its watts, all of it pedalling; the row has
		# no stream stored, so it is not read and says so
		work_of! = |id| Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' activity ${id} 2>/dev/null | jq -r '.data.work | [.read, .basis, .reason_code, .working_s, .resting_s, .longest_s, .watts_known, .per_beat_lens] | map(tostring) | join(\",\")'"))
		work501 = work_of!("501")
		check!("`activity` reads a power ride's work by its watts (${work501})", work501 == "true,power,,3599,0,3599,true,power")?
		work502 = work_of!("502")
		check!("...and says a row with no stream stored has none to read (${work502})", work502 == "false,,no_streams,0,0,0,false,")?
		act501 = sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 501 2>/dev/null")
		check!("...and the human screen gives the share, the longest stretch and the watts", Str.contains(act501, "work   100% pedalling (59:59 of 59:59) · longest continuous 59:59 · "))?
		fields_dr = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '[.data.strava_fields | .trainer, .device_watts, .workout_type, .moving, .grade_smooth, .cadence] | @csv'"))
		check!("doctor counts the activities carrying each stored Strava field (${fields_dr})", fields_dr == "2,1,1,1,1,1")?
		# with nothing pending, doctor gives the count and no instruction
		dr_human = sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' doctor 2>/dev/null")
		check!("doctor names no sync to run when no stream or route is pending", Str.contains(dr_human, "streams still pending: 0\n") and Str.contains(dr_human, "GPS routes still pending: 0") and !(Str.contains(dr_human, "keep draining")))?
		check!("...and the human screen gives the same field counts", Str.contains(dr_human, "with Strava's indoor flag: 2 · power-meter flag: 1 · workout type: 1") and Str.contains(dr_human, "streams with the moving flag: 1 · grade: 1 · cadence: 1"))?

		# ONE further sync, not two: each extra `sync` adds another exposure
		# to a flaky mock round-trip, so this driver keeps to the fewest syncs it needs.
		# Edit 501 locally to stand in for a Strava-side edit: the next sync re-lists
		# the mock's ORIGINAL name and must see it differ. 502 stays untouched in the
		# same run, so one sync proves three things — a changed row counts as updated,
		# an unchanged row does not (updated is 1, not 2), and neither is miscounted as
		# new. Without the edited row the feature passes by never classifying; without
		# the untouched one, by counting every re-listed row.
		_ = sql!(db, "UPDATE activities SET name='edited upstream' WHERE id=501;")
		second_sync = sync_stride!(bin, home, base, ["sync"])
		check!("an edited row counts as updated", Str.contains(second_sync, "\"updated_activities\":1"))?
		check!("...the untouched row does not (1, not 2)", !(Str.contains(second_sync, "\"updated_activities\":2")))?
		check!("...and nothing is miscounted as new", Str.contains(second_sync, "\"new_activities\":0"))?
		check!("...while both rows are still re-checked", Str.contains(second_sync, "\"synced\":2"))?

		_ = sync_stride!(bin, home, base, ["analyze"])
		check!("2 mock activities synced", sync_strjq!(bin, home, base, ["activities"], ".data | length") == "2")?
		# an FTP needs two sessions of the family with a best, so 501 gets a
		# mate the mock never lists: `synced_at NULL` exempts it from prune_deleted!
		# on every later sync (incremental and --all), its stream is seeded here and
		# again after the drain block's unscoped wipe, and its no-GPS route marker
		# here, so no drain ever fetches it and the fetch counts stay the mock's,
		# and it leaves once 501's last TSS check has run, before the drain
		# scenarios that count fetches by id
		_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) VALUES (599,'Mock Power Ride Mate','Ride','2026-07-20T10:00:00Z',1300,8000.0,0.0,NULL); INSERT INTO routes (activity_id, raw_json) VALUES (599, '{}');")
		_ = seed_power_stream!(db, 599, 1300, 200)
		_ = sync_stride!(bin, home, base, ["analyze"])
		# 501's mock streams are a constant 200W. FTP is DERIVED, not configured: best 20-min
		# power 200 x 0.95 = 190, so NP 200 @ derived FTP 190 => IF 1.053, TSS ~110.8 for the hour.
		# Pin the exact value (not just >0) so the whole stream->best20->deriveFTP->NP->TSS path is checked.
		check_near!("501 power streams score ~110.8 TSS (NP200 @ derived FTP190)", sfloat(sync_strjq!(bin, home, base, ["activity", "501"], ".data.load")), 110.8, 1.0)?
		# a third ride two days after 501, ridden at more power and a Z2 heart rate, is
		# judged not hard (no second above the Z3 ceiling); with 501's hard best in its
		# window, the window's highest best still sets the FTP, so it scores against
		# 0.95 x 220 = 209 (ADR 0024). Unlisted and route-marked like 599, and gone
		# again before anything reads 501 or counts fetches.
		_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) VALUES (598,'Mock Easy Ride','Ride','2026-07-30T10:00:00Z',1300,8000.0,0.0,NULL); INSERT INTO routes (activity_id, raw_json) VALUES (598, '{}');")
		_ = seed_power_hr_stream!(db, 598, 1300, 220, 140)
		_ = sync_stride!(bin, home, base, ["analyze"])
		check!("a synced family's not-hard best above its hard one raises the FTP", Str.trim(sql!(db, "SELECT COALESCE(best_20min_z4_s, -1) || '/' || CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id = 598;")) == "0/209")?
		_ = sql!(db, "DELETE FROM activities WHERE id = 598; DELETE FROM activity_metrics WHERE activity_id = 598; DELETE FROM streams WHERE activity_id = 598; DELETE FROM routes WHERE activity_id = 598;")
		_ = sync_stride!(bin, home, base, ["analyze"])

		# ── sync's machine contract ──────────────────────────────────
		#
		# The stream drain goes through out! like every query command, with progress
		# on stderr (ADR 0007), so `--json` delivers an envelope for it. HERE rather
		# than the offline suite because sync needs a token and an API: `just
		# e2e-sync`, which runs in CI.
		bo = "${home}/bf.out"
		be = "${home}/bf.err"
		sync_run! = |fmt| sh!("HOME='${home}' STRIDE_FORMAT=${fmt} STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>'${be}'")
		bfq! = |filter| Str.trim(sh!("jq -r '${filter}' '${bo}' 2>&1"))

		_ = sync_run!("json")
		bf_out = Str.trim(sh!("cat '${bo}'"))
		# pin BOTH ends and the line count: starts_with alone would still accept
		# prose appended after the envelope.
		check!(
			"sync's stdout is the envelope and nothing else",
			Str.starts_with(bf_out, "{\"schema_version\"")
				and Str.ends_with(bf_out, "}")
				and List.len(Str.split_on(bf_out, "\n")) == 1,
		)?
		check!("...while its progress narrates on stderr, the list as its result line", Str.contains(sh!("cat '${be}'"), "activity list       2 checked"))?
		check!("...and that narration never reaches stdout", !(Str.contains(bf_out, "activity list")))?
		check!("sync conforms to its schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v4/sync.json -f tools/validate.jq 2>&1")) == "")?

		# sync already drained both activities' streams, so this run has nothing to
		# fetch. `resumable` is the field a caller acts on -- pin it directly rather
		# than leaving it inferred from the counts.
		check!("a run with nothing to do reports complete", bfq!(".data.stopped") == "complete")?
		check!("...is not resumable", bfq!(".data.resumable") == "false")?
		check!("...and fetched nothing", bfq!(".data.streams_fetched") == "0")?
		# 502's streams 404 here, which STORES a `{}` marker — so it is not pending:
		# an activity Strava has no streams for does NOT stay pending. This pins
		# that.
		check!("...with a 404-marked activity counted as done, not pending", bfq!(".data.pending_streams") == "0")?
		check!("...nothing pruned, since the mock still lists both", bfq!(".data.pruned") == "0")?
		check!("...and nothing skipped on a clean run", bfq!(".data.streams_skipped") == "0")?
		check!("sync stored 501's GPS route as Strava sent it", Str.trim(sql!(db, "SELECT json_extract(raw_json, '$.latlng.data[2][1]') || '/' || json_array_length(raw_json, '$.time.data') FROM routes WHERE activity_id = 501;")) == "-87.65/3")?
		# 502 is a rowing machine: its route answer carries no latlng, which
		# stores the no-GPS marker rather than the body and retires it
		check!("...and the no-GPS marker for 502, an indoor row", Str.trim(sql!(db, "SELECT raw_json FROM routes WHERE activity_id = 502;")) == "{}")?
		check!("...so the second run owes no routes and asked for none", bfq!(".data.pending_routes") == "0" and bfq!(".data.routes_fetched") == "0")?

		# drop one stored stream and one stored route and re-run, so the counts
		# have to MOVE. Without this every check above would pass just as well
		# against a sync that never fetched anything at all.
		_ = sql!(db, "DELETE FROM streams WHERE activity_id=501; DELETE FROM routes WHERE activity_id=501;")
		_ = sync_run!("json")
		check!("a run with work to do fetches it", bfq!(".data.streams_fetched") == "1")?
		check!("...and the deleted route with it", bfq!(".data.routes_fetched") == "1" and bfq!(".data.pending_routes") == "0")?
		# the queue's sport, distance and moving-time rules, read through doctor's
		# count: a virtual ride's coordinates belong to a game map, and a session
		# with no distance or no moving time has no route, so only the outdoor ride
		# is owed
		_ = sql!(db, "INSERT INTO activities (id, sport_type, moving_time, distance) VALUES (595, 'Ride', 0, 1000.0), (596, 'Ride', 600, 1000.0), (597, 'VirtualRide', 600, 1000.0), (598, 'WeightTraining', 600, 0.0);")
		check!("doctor owes a route for an outdoor ride only, not a virtual ride or a session with no distance or no moving time", Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.pending_routes'")) == "1")?
		_ = sql!(db, "DELETE FROM activities WHERE id IN (595, 596, 597, 598);")
		check!("...and reports complete once drained", bfq!(".data.stopped") == "complete")?
		check!("...still not resumable, having finished the queue", bfq!(".data.resumable") == "false")?

		# ── the drain has NO per-run cap ────────────────────────────────────
		# The invariant that justified retiring `backfill`: the queue query carried
		# `LIMIT 60`, and restoring it passed every driver, because with two fixture
		# activities any residual cap of 2+ is structurally invisible. Seed past it:
		# SEVENTY rows (the cap guarded against was 60; a 22-row seed passed the
		# mutation). The mock 404s unknown ids, storing an empty marker per row, so
		# they cost milliseconds; the opening wipe re-queues the two real fixtures,
		# hence 72 expected stores. Deleted at the end of the block (fixtures LAST,
		# remove what you add).
		#
		# `synced_at NULL` is load-bearing, the mirror of the deliberate `synced_at 1`
		# on the `--all` fixture below: NULL exempts these rows from prune_deleted!,
		# which runs BEFORE the drain — and it is what makes the seed date a free
		# choice, since the queue query carries no date predicate.
		_ = sql!(db, "DELETE FROM streams;")
		# the mate's stream comes back at once, so the drain below has nothing of
		# its own to fetch and 72 stays the mock's count
		_ = seed_power_stream!(db, 599, 1300, 200)
		_ = sql!(db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) WITH RECURSIVE seq(x) AS (SELECT 901 UNION ALL SELECT x+1 FROM seq WHERE x<970) SELECT x,'seed','Ride','2026-08-01T10:00:00Z',3600,1000.0,0.0,NULL FROM seq;")
		# The seed asserted BEFORE the run: `pending_streams == 0` below is a pure
		# absence, and a seed that silently did nothing satisfies it perfectly.
		# It moves the failure to where it happens; it does not close the absence hole —
		# `streams_fetched == 72` remains the one load-bearing assertion (rows seeded
		# with `moving_time = 0` pass three checks before dying at the store count).
		# Closing that would re-encode the production WHERE clause in the fixture, the
		# hazard the queue query's own comment warns about, so it is left knowingly.
		check!("the 70 seed rows landed", Str.trim(sql!(db, "SELECT count(*) FROM activities WHERE id BETWEEN 901 AND 970;")) == "70")?
		# the reads earlier syncs in this home spent sit in the same quarter-hour, and
		# this run needs the window to itself, as it has once the mark passes. It is
		# given 120 seconds, past the harness's default command deadline, which a
		# loaded machine can spend on a window's 95 reads, and starts further than
		# that from the next mark, past which it would rightly read on in a fresh
		# window, so no run the deadline lets finish can cross one.
		next_window!(db)
		window_secs = 120
		clear_of_quarter_mark!(window_secs + 10)
		window_rc = exit_status_within!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>'${be}'", window_secs)
		# The streams queue holds 72 here, under the 95-read window, so the streams
		# drain clears it in this one run. A per-run cap would stop it short, and so
		# would a lowered window; the window's own share is checked right after.
		check!("the streams drain cleared a 72-row queue in one run, past any old LIMIT (exit ${window_rc})", window_rc == "0" and bfq!(".data.streams_fetched") == "72" and bfq!(".data.pending_streams") == "0")?
		# The streams, notes and routes drains share one read window, and the activity
		# list's read is in it too, so the routes drain gets only what the list and the
		# first two drains left of it, and the run stops on the budget with routes still
		# owed. Every drain read lands in exactly one of the six counts summed here (a
		# 404 stores a marker and counts as fetched), so they add up to the window less
		# the one list page.
		check!("...and the routes drain spent only what was left of the same window, the list's read included", bfq!(".data | .streams_fetched + .streams_skipped + .notes_fetched + .notes_skipped + .routes_fetched + .routes_skipped") == "94" and bfq!(".data.stopped") == "budget_reached" and bfq!(".data.pending_routes > 0") == "true")?
		check!("...storing the no-GPS marker for each of the 22 routes the mock answered 404", bfq!(".data.routes_fetched") == "22" and Str.trim(sql!(db, "SELECT count(*) FROM routes WHERE activity_id BETWEEN 901 AND 970 AND raw_json = '{}';")) == "22")?
		# a --json run that fills the window never waits: it names the time the next
		# window opens, just past the next quarter-hour mark, as ISO-8601 UTC
		resume_left = str_to_i64(Str.trim(sh!("t=$(jq -r '.data.resume_at' '${bo}'); e=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' \"$t\" +%s 2>/dev/null || date -u -d \"$t\" +%s); echo $((e - $(date +%s)))")))
		check!("...naming the next window's opening, past a quarter-hour mark and within one window (${I64.to_str(resume_left)} s)", resume_left > 0 and resume_left <= 910 and Str.trim(sh!("jq -r '.data.resume_at | test(\"T[0-9]{2}:(00|15|30|45):10Z$\")' '${bo}'")) == "true")?
		_ = sql!(db, "DELETE FROM streams WHERE activity_id >= 901; DELETE FROM routes WHERE activity_id >= 901; DELETE FROM activities WHERE id >= 901;")
		# Nothing else asserts this block tidies up: prune_deleted! skips `synced_at IS
		# NULL`, exactly what these rows carry, so a leak survives every later run
		# invisibly and turns into metrics rows once analyze runs.
		#
		# All three tables, because deleting any one alone still passes: the declared
		# REFERENCES on streams and routes is unenforced (no PRAGMA foreign_keys) and
		# declares no ON DELETE, so child rows never go with the parent, the same
		# reason prune_txn! deletes by hand. activity_metrics needs no clause only
		# because of where this sits: no analyze runs between seed and cleanup, so
		# there is nothing there.
		#
		# Compared as STRINGS: str_to_i64 maps "" to 0, so a swallowed sqlite error
		# would read as a passing zero on the one check whose job is leftover state.
		# "" == "0" is False, which is the answer we want.
		check!("...and the seeded fixtures left nothing behind, in any table", Str.trim(sql!(db, "SELECT (SELECT count(*) FROM activities WHERE id >= 901) + (SELECT count(*) FROM streams WHERE activity_id >= 901) + (SELECT count(*) FROM routes WHERE activity_id >= 901);")) == "0")?
		# ...and the next syncs here start in the next window, as they would
		next_window!(db)

		_ = sync_run!("human")
		bf_human = Str.trim(sh!("cat '${bo}'"))
		check!("humans get the summary line, with the analysis sync ran", Str.starts_with(bf_human, "synced") and Str.contains(bf_human, "; everything analyzed"))?
		check!("...and the form verdict after it, since sync analyzes", Str.contains(bf_human, "\n→ today: form "))?
		check!("...with no envelope in it", !(Str.contains(bf_human, "schema_version")))?
		# refetching streams above ran invalidate_metrics!, dropping the metrics rows for BOTH
		# 501 and 502 — the wipe that opens the cap block is unscoped, where the earlier one
		# took only 501. Nothing later in this scenario reads them today, which is exactly why
		# it is worth restoring: a future check placed after this block would otherwise fail
		# for a reason that has nothing to do with what it is testing.
		_ = sync_stride!(bin, home, base, ["analyze"])
		# ── `sync --all`
		# ────────────────────────────────────────────────────
		#
		# The flag's entire job is the UNBOUNDED prune: an incremental run only
		# prunes inside the window it re-listed, so a deletion in old history is
		# invisible to it forever. This is the only check that observes the flag: a
		# no-op flag passes every other driver. `synced_at` is load-bearing here —
		# prune_deleted! exempts NULL, so a raw insert without it passes for the
		# wrong reason.
		_ = sql!(db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) VALUES (777,'deleted upstream','Ride','2020-01-01T10:00:00Z',3600,30000.0,0.0,1);")
		# a capped stream_retries row references the activity, so the prune must delete
		# it too or the activity's DELETE fails and the whole prune with it
		_ = sql!(db, "INSERT OR REPLACE INTO stream_retries (activity_id, attempts) VALUES (777, 3);")
		# ...carrying a row in each strength table, which all reference activities:
		# the prune must take them with it or its DELETE of the activity fails
		_ = sql!(db, "INSERT INTO strength_notes (activity_id, description) VALUES (777, 'x'); INSERT INTO strength_logs (activity_id, payload, imported_at) VALUES (777, '{}', '2020-01-02T00:00:00Z'); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (777, 0, 'Curl', 1, 1, 1.0, 'strava');")
		_ = sync_run!("json")
		check!("an incremental sync leaves old history alone", bfq!(".data.pruned") == "0")?
		check!("...so a row outside the window survives it", Str.trim(sql!(db, "SELECT count(*) FROM activities WHERE id=777;")) == "1")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync --all >'${bo}' 2>/dev/null")
		check!("--all re-lists everything, so the stale row is pruned", bfq!(".data.pruned") == "1")?
		check!("...and it is really gone from the database", Str.trim(sql!(db, "SELECT count(*) FROM activities WHERE id=777;")) == "0")?
		check!("...along with its stream_retries row", Str.trim(sql!(db, "SELECT count(*) FROM stream_retries WHERE activity_id=777;")) == "0")?
		check!("...along with its strength description, log and sets", Str.trim(sql!(db, "SELECT (SELECT count(*) FROM strength_notes WHERE activity_id=777) + (SELECT count(*) FROM strength_logs WHERE activity_id=777) + (SELECT count(*) FROM strength_sets WHERE activity_id=777);")) == "0")?

		check_near!("501's metrics are restored after the drain block", sfloat(sync_strjq!(bin, home, base, ["activity", "501"], ".data.load")), 110.8, 1.0)?
		# the mate leaves here: the drain scenarios below count fetches by id
		_ = sql!(db, "DELETE FROM activities WHERE id = 599; DELETE FROM activity_metrics WHERE activity_id = 599; DELETE FROM streams WHERE activity_id = 599; DELETE FROM routes WHERE activity_id = 599;")

		# ── a STORED stream analyze cannot decode is fetched again by the next sync,
		# and the fetched copy replaces it: the promise analyze's warning line makes
		_ = sql!(db, "UPDATE streams SET raw_json = 'not json at all' WHERE activity_id = 501; DELETE FROM activity_metrics WHERE activity_id = 501;")
		flagged = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' '${bin}' analyze 2>/dev/null"))
		check!("analyze reports the stored body it cannot decode, promising the next sync", Str.contains(flagged, "1 had unreadable stream data — computed from summary fields, will retry next sync"))?
		_ = sync_run!("json")
		check!("...and the next sync keeps that promise, fetching it again", bfq!(".data.streams_fetched") == "1")?
		check!("...replacing the unreadable body and clearing its retry row", Str.trim(sql!(db, "SELECT (SELECT substr(raw_json, 1, 8) FROM streams WHERE activity_id = 501) || '/' || (SELECT count(*) FROM stream_retries);")) == "{\"time\":/0")?
		_ = sync_stride!(bin, home, base, ["analyze"])
		check_near!("...so 501 reads its stream again: the constant 200 W shows as its 60 s best", sfloat(sync_strjq!(bin, home, base, ["activity", "501"], ".data.power_bests.w60")), 200.0, 1.0)?
		# ── the date-error remedy is real: `sync --all` replaces a listed row with
		# Strava's copy, which is the repair the unreadable-date message names
		_ = sql!(db, "UPDATE activities SET start_local = 'garbage-date' WHERE id = 501;")
		check!("a garbled start_local on a listed activity is refused by name", sync_strjq!(bin, home, base, ["season"], ".error.code") == "unreadable_activity_date")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync --all >'${bo}' 2>/dev/null")
		check!("...and the `stride sync --all` its message names restores Strava's date", Str.trim(sql!(db, "SELECT start_local FROM activities WHERE id = 501;")) == "2026-07-28T10:00:00Z")?

		# the two config reads on the SYNC path. Both swallowed an unreadable
		# value — last_sync_epoch folded into "never synced" (a silent full re-pull,
		# conservative and therefore invisible), strava_expires_at raised a tag nothing
		# handled (internal_error about the athlete's own config). Written with sql!
		# because that is how a legacy row arrives; `config set` refuses these at the
		# write. Mock-backed, so `just e2e-sync` only (which runs in CI).
		_ = sql!(db, "UPDATE config SET value='1e9' WHERE key='last_sync_epoch';")
		bad_epoch = sync_stride!(bin, home, base, ["sync"])
		check!("an unreadable last_sync_epoch is named, not a silent full re-pull", Str.contains(bad_epoch, "unreadable_config") and Str.contains(bad_epoch, "last_sync_epoch"))?
		_ = sql!(db, "DELETE FROM config WHERE key='last_sync_epoch';")
		check!("...while an ABSENT one still means never-synced and syncs", Str.contains(sync_stride!(bin, home, base, ["sync"]), "\"new_activities\""))?
		_ = sql!(db, "UPDATE config SET value='99999999999999999999' WHERE key='strava_expires_at';")
		bad_exp = sync_stride!(bin, home, base, ["sync"])
		check!("an unreadable strava_expires_at is named, not internal_error", Str.contains(bad_exp, "unreadable_config") and Str.contains(bad_exp, "strava_expires_at"))?
		check!("...and never tells the athlete to open an issue", !(Str.contains(bad_exp, "please open an issue")))?

		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		_ = sh!("rm -rf '${home}'")
		reset_sqlite_errors!({})
		Stdout.line!("SYNC E2E CHECKS PASS")
	}

	# ── sync against a mock whose stream bodies do not decode ───────
	# The one state run_sync! cannot reach: a run that DRAINS its queue and still has
	# work left. store_stream_response! stores no body it cannot decode and counts the
	# failed fetch, so that id stays pending and retries next run — making `complete`
	# with pending > 0 reachable, and `resumable` TRUE after it — until it has failed
	# Strava.stream_attempt_cap (3) fetches, when a plain sync stops asking and
	# `sync --all` still asks. `resumable` is the one field SKILL.md tells agents to
	# branch on. Runs under `just e2e-sync` (in CI).
	run_skips! : () => Try({}, _)
	run_skips! = || {
		# Every driver resets the run-scoped failure log on entry and asserts it empty
		# before finishing; a driver without both leaves fixture-write errors
		# unreported.
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"

		_ = wait_ready!(base, 50)
		check!("bad-stream mock came up on ${base}", mock_up!(base))?

		creds = "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999');"
		_ = sync_stride!(bin, home, base, ["init"])
		_ = sql!(db, creds)
		# fetch 1 of 502: 501's streams store, 502's body does not decode. The skip is
		# counted, named on stderr and carried in the payload, because sync is the
		# command that runs daily and `pending_streams` alone cannot tell a skip from a
		# rate-limited partial.
		sync_err = "${home}/sync.err"
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${home}/sync.out' 2>'${sync_err}'")
		syncq! = |filter| Str.trim(sh!("jq -r '${filter}' '${home}/sync.out' 2>&1"))
		check!("sync counts the undecodable body", syncq!(".data.streams_skipped") == "1")?
		check!("...and stores only the one that decoded", syncq!(".data.streams_fetched") == "1")?
		check!("...naming it on stderr, with the activity id and the retry", Str.contains(sh!("cat '${sync_err}'"), "502: stream data would not decode — skipped, retries next run"))?
		# 502's route gets the same body, and its line names the route, so the stream
		# line above cannot be standing in for it
		check!("...and its route skip on a line of its own, counted in the payload", Str.contains(sh!("cat '${sync_err}'"), "502: route data would not decode — skipped, retries next run") and syncq!(".data.routes_skipped") == "1")?
		check!("...while its stdout stays exactly the envelope", Str.starts_with(Str.trim(sh!("cat '${home}/sync.out'")), "{\"schema_version\"") and List.len(Str.split_on(Str.trim(sh!("cat '${home}/sync.out'")), "\n")) == 1)?
		check!("sync conforms to its schema with the new key", Str.trim(sh!("jq '.data' '${home}/sync.out' 2>&1 | jq -r --slurpfile schema schemas/v4/sync.json -f tools/validate.jq 2>&1")) == "")?
		check!("...so the activity stays pending", syncq!(".data.pending_streams") == "1")?
		# the queue emptied, so the drain IS complete — and there is still work to do.
		# Deriving `resumable` from `stopped` would report false here, about a row
		# stride itself intends to retry.
		check!("the queue drained, so stopped is complete", syncq!(".data.stopped") == "complete")?
		check!("...yet the run is resumable, because that id retries next run", syncq!(".data.resumable") == "true")?

		# fetch 2 of 502, rendered for a human
		human = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' '${bin}' sync 2>/dev/null"))
		check!("humans are told the data was unreadable", Str.contains(human, "unreadable stream data"))?
		# this mock lists no strength activities, so both notes counts are 0 and
		# the clause must not appear — a standing "0 descriptions" would be noise
		# about a feature this athlete does not use
		check!("...and nothing about strength descriptions, which do not exist here", !(Str.contains(human, "strength descriptions")))?
		# a run that skipped unreadable streams must not also claim the queue is drained
		check!("...and told they retry on the next sync", Str.contains(human, "retry on the next sync"))?

		# fetch 3 of 502: the cap. It is still fetched, and this failure retires it.
		bo = "${home}/bf.out"
		be = "${home}/bf.err"
		bfq! = |filter| Str.trim(sh!("jq -r '${filter}' '${bo}' 2>&1"))
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>'${be}'")
		check!("a later run re-attempts the skipped id rather than retiring it at once", bfq!(".data.streams_skipped") == "1" and bfq!(".data.streams_fetched") == "0")?
		check!("...and on the cap's failure says plain syncs stop asking and names `sync --all`", Str.contains(sh!("cat '${be}'"), "502: stream data would not decode — skipped after 3 failed fetches; plain syncs stop asking, `stride sync --all` asks again"))?
		check!("...leaving nothing pending and the run not resumable", bfq!(".data.pending_streams") == "0" and bfq!(".data.resumable") == "false" and bfq!(".data.stopped") == "complete")?
		# 502's route request gets the same non-UTF-8 body: the route keeps no
		# body and counts its failed fetches to the same cap, after which a plain
		# sync stops owing it
		check!("...and 502's route stopped at the same cap, with no body kept and none owed", Str.trim(sql!(db, "SELECT attempts || '/' || (raw_json IS NULL) FROM routes WHERE activity_id = 502;")) == "3/1" and bfq!(".data.pending_routes") == "0")?
		check!("...saying so on its own line, and doctor counts it as a capped route", Str.contains(sh!("cat '${be}'"), "502: route data would not decode — skipped after 3 failed fetches") and Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.routes_retry_capped'")) == "1" and Str.contains(Str.trim(sh!("HOME='${home}' '${bin}' doctor 2>/dev/null")), "GPS routes that would not decode after 3 or more fetches: 1"))?
		check!("the skip payload conforms to the schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v4/sync.json -f tools/validate.jq 2>&1")) == "")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>/dev/null")
		check!("a retired id costs a plain sync no read", bfq!(".data.streams_skipped") == "0" and bfq!(".data.streams_fetched") == "0" and bfq!(".data.routes_skipped") == "0" and bfq!(".data.routes_fetched") == "0")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync --all >'${bo}' 2>'${be}'")
		check!("`sync --all` asks again past the cap", bfq!(".data.streams_skipped") == "1" and Str.contains(sh!("cat '${be}'"), "502: stream data would not decode — skipped after 4 failed fetches"))?
		check!("...for the route as well", bfq!(".data.routes_skipped") == "1" and Str.contains(sh!("cat '${be}'"), "502: route data would not decode — skipped after 4 failed fetches"))?
		_ = sh!("rm -rf '${home}'")
		# ── the read budget cannot be spent on a failing id ahead of new work. At one
		# stream read a window (the list's page takes the other), 502 (the newest) is
		# read first; it fails, and the next window's one read goes to 501 instead of
		# re-reading 502. The window is the quarter-hour, so both runs start clear of
		# its mark, which would rightly open a fresh one mid-run.
		sh2 = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db2 = "${sh2}/.stride/db.sqlite"
		o2 = "${sh2}/sync.out"
		q2! = |filter| Str.trim(sh!("jq -r '${filter}' '${o2}' 2>&1"))
		_ = sync_stride!(bin, sh2, base, ["init"])
		_ = sql!(db2, creds)
		clear_of_quarter_mark!(10)
		_ = sh!("HOME='${sh2}' STRIDE_FORMAT=json STRIDE_READS_PER_WINDOW=2 STRIDE_API_BASE='${base}' '${bin}' sync >'${o2}' 2>/dev/null")
		check!("at one stream read a window, the newest id is read first and fails", q2!(".data.streams_skipped") == "1" and q2!(".data.stopped") == "budget_reached")?
		# the next run is in the next window, as it would be once the mark passed
		next_window!(db2)
		_ = sh!("HOME='${sh2}' STRIDE_FORMAT=json STRIDE_READS_PER_WINDOW=2 STRIDE_API_BASE='${base}' '${bin}' sync >'${o2}' 2>/dev/null")
		check!("...and the next window's read goes to the id that has not failed", q2!(".data.streams_fetched") == "1" and q2!(".data.streams_skipped") == "0")?
		# a UTF-8 body that is not stream JSON is refused the same way as a non-UTF-8
		# one: not stored, counted. 509 exists only here, and this mock serves it that
		# body for its streams and its route alike; synced_at stays NULL, so no prune
		# touches it.
		_ = sql!(db2, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (509,'garbled stream','Ride','2026-08-01T10:00:00Z',3600,30000.0);")
		_ = sh!("HOME='${sh2}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${o2}' 2>/dev/null")
		check!("a UTF-8 body that will not decode is not stored, and its failed fetch is counted", Str.trim(sql!(db2, "SELECT (SELECT count(*) FROM streams WHERE activity_id = 509) || '/' || (SELECT attempts FROM stream_retries WHERE activity_id = 509);")) == "0/1")?
		check!("...and the same body as a route answer keeps no body and counts its failed fetch", Str.trim(sql!(db2, "SELECT (raw_json IS NULL) || '/' || attempts FROM routes WHERE activity_id = 509;")) == "1/1")?
		_ = sh!("rm -rf '${sh2}'")

		# ── the read bound holds across the daily loop. A stored body analyze cannot
		# decode gets a retry row once; each sync's failed fetch counts against the cap,
		# and analyze never resets an existing row's count, even when it rescores the
		# activity. After the cap, an analyze-then-sync cycle spends no read on that id.
		sh3 = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db3 = "${sh3}/.stride/db.sqlite"
		o3 = "${sh3}/sync.out"
		_ = sync_stride!(bin, sh3, base, ["init"])
		_ = sql!(db3, creds)
		_ = sql!(db3, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
		_ = sh!("HOME='${sh3}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >/dev/null 2>&1")
		_ = sql!(db3, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (502, 'not json at all'); DELETE FROM stream_retries;")
		cycle! = |_| sh!("HOME='${sh3}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1; HOME='${sh3}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${o3}' 2>/dev/null")
		_ = cycle!(1)
		_ = cycle!(2)
		_ = cycle!(3)
		_ = cycle!(4)
		check!("after the cap, an analyze-then-sync cycle spends no read on a body analyze already reported", Str.trim(sh!("jq -r '.data.streams_skipped' '${o3}'")) == "0" and Str.trim(sql!(db3, "SELECT attempts FROM stream_retries WHERE activity_id = 502;")) == "3")?
		# a zone edit rescores every activity, 502 included, and must not re-arm it
		_ = sync_stride!(bin, sh3, base, ["config", "set", "hr_z4_max", "184"])
		_ = cycle!(5)
		check!("...and a rescore between capped syncs re-arms nothing: 502 rescored, no read, count still at the cap", Str.contains(sql!(db3, "SELECT zones_used FROM activity_metrics WHERE activity_id = 502;"), "184") and Str.trim(sh!("jq -r '.data.streams_skipped' '${o3}'")) == "0" and Str.trim(sql!(db3, "SELECT attempts FROM stream_retries WHERE activity_id = 502;")) == "3")?
		_ = sh!("rm -rf '${sh3}'")

		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		reset_sqlite_errors!({})
		Stdout.line!("SKIPS E2E CHECKS PASS")
	}

	# ── a pool swim's laps (#887) ───────────────────────────────────────
	# Against a mock serving tests/fixtures/pool-swim (E2E_FIXTURE_DIR): six
	# swims in the shape the swimmer fake athlete is built in (the pool_swimmer
	# recording in tests/E2eAthleteRecordings.roc): one sample per length, no
	# sample inside a rest, the sample a second after a rest reading half a
	# length on, and the distance held 12 s after the last length. 601 is 6 x
	# 400 m in a 25 m pool on 20 s rests, 602 is 4 x 100 yd in a 25 yd pool on
	# 15 s rests, each with one lap per interval and one per rest; 603 carries
	# 601's stream and no laps, so Strava answers its laps read with a 404.
	# 601's stream bridges every rest, since each rest's interval gains half a
	# length, so read as recorded its stretches run the whole session; its laps
	# end one at every rest. 604, 605 and 606 carry 602's stream: 604's laps
	# answer is a JSON error body, not laps, on every read; 605's second
	# interval starts two seconds before the rest before it ends, and 606's one
	# second, the most whole-second rounding of a lap's start and its elapsed
	# time can make.
	run_laps! : () => Try({}, _)
	run_laps! = || {
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		_ = wait_ready!(base, 50)
		check!("pool-swim mock came up on ${base}", mock_up!(base))?
		_ = sync_stride!(bin, home, base, ["init"])
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
		so = "${home}/sync.out"
		sq! = |filter| Str.trim(sh!("jq -r '${filter}' '${so}' 2>&1"))
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("every swim's laps are read, one read each, and a body that is not laps is counted and owed", sq!(".data.laps_fetched") == "5" and sq!(".data.pending_laps") == "1" and sq!(".data.laps_skipped") == "1")?
		check!("the sync payload conforms to its schema with the laps keys", Str.trim(sh!("jq '.data' '${so}' 2>&1 | jq -r --slurpfile schema schemas/v4/sync.json -f tools/validate.jq 2>&1")) == "")?
		check!("the laps are stored as Strava sent them, and a 404 as the empty marker", Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || json_array_length(raw_json), ',') FROM (SELECT * FROM laps WHERE activity_id IN (601, 602, 603) ORDER BY activity_id);")) == "601:11,602:7,603:0")?
		check!("lap_rows places each lap on the session's clock", Str.trim(sql!(db, "SELECT group_concat(start_s || '/' || elapsed_s || '/' || CAST(distance_m AS INTEGER), ',') FROM (SELECT * FROM lap_rows WHERE activity_id = 601 AND ord < 3 ORDER BY ord);")) == "0/336/400,336/20/0,356/336/400")?
		# the intervals are the segments, each lap where Strava put it
		check!("each interval lap is a work segment and each rest a recovery", Str.trim(sql!(db, "SELECT group_concat(kind || '@' || start_s || '+' || dur_s, ',') FROM (SELECT * FROM activity_segments WHERE activity_id = 601 ORDER BY ordinal);")) == "work@0+336,recovery@336+20,work@356+336,recovery@692+20,work@712+336,recovery@1048+20,work@1068+336,recovery@1404+20,work@1424+336,recovery@1760+20,work@1780+348")?
		check!("...each work segment at its lap's speed", Str.trim(sql!(db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id = 601 AND kind = 'work' AND ordinal < 10 AND ABS(avg_signal - 400.0 / 336.0) < 0.0001;")) == "5")?
		# the rests end the stretches: the longest is one 336 s interval
		check!("a rest lap ends a stretch: no 20- or 10-minute best, a 5-minute best at the intervals' speed", Str.trim(sql!(db, "SELECT (best_20min_speed IS NULL) || (best_600s_speed IS NULL) || '/' || CAST(ROUND(best_300s_speed * 10000) AS INTEGER) FROM activity_metrics WHERE activity_id = 601;")) == "11/11905")?
		check!("...while the same stream without laps runs through every rest", Str.trim(sql!(db, "SELECT (best_20min_speed IS NOT NULL) FROM activity_metrics WHERE activity_id = 603;")) == "1" and Str.trim(sql!(db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id = 603 AND kind = 'recovery' AND dur_s = 20;")) == "0")?
		check!("the pool length is read from the laps and the per-length stream", Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || COALESCE(pool_length_m, 'none'), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (601, 602, 603) ORDER BY activity_id);")) == "601:25.0,602:22.86,603:none")?
		ao = "${home}/activity.out"
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' activity 602 >'${ao}' 2>/dev/null")
		check!("`activity` reports the pool length and its flag", Str.trim(sh!("jq -r '[.data.pool_length_m, .data.pool_length_known] | map(tostring) | join(\"/\")' '${ao}' 2>&1")) == "22.86/true")?
		check!("...in a payload that conforms to its schema", Str.trim(sh!("jq '.data' '${ao}' 2>&1 | jq -r --slurpfile schema schemas/v4/activity.json -f tools/validate.jq 2>&1")) == "")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' activity 603 >'${ao}' 2>/dev/null")
		check!("...and a swim with no laps reports none, flagged", Str.trim(sh!("jq -r '[.data.pool_length_m, .data.pool_length_known] | map(tostring) | join(\"/\")' '${ao}' 2>&1")) == "0/false")?
		check!("the human screen names a yards pool in yards", Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 602 2>/dev/null"), " · pool 25 yd") and Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 601 2>/dev/null"), " · pool 25 m"))?
		# a stored answer is final, and deleting it is the manual refresh
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("a second sync reads no laps", sq!(".data.laps_fetched") == "0")?
		# where the rests came from, said on every swim: from the laps where they
		# mark rests, from the stream where the laps are absent, unreadable or
		# overlap past the rounding of whole seconds
		rests! = |id| Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' activity ${id} 2>/dev/null | jq -r '.data.rests_from'"))
		check!("`activity` says where each swim's rests were read from", rests!("601") == "laps" and rests!("603") == "stream" and rests!("604") == "stream")?
		check!("...and a session that is not a swim says nothing", Str.trim(sql!(db, "SELECT COUNT(*) FROM activity_metrics WHERE rests_from IS NOT NULL AND activity_id NOT IN (SELECT id FROM activities WHERE sport_type = 'Swim');")) == "0")?
		check!("the human screen says when a swim's rests come from its stream", Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 604 2>/dev/null"), "rests read from the stream") and !(Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 601 2>/dev/null"), "rests read from")))?
		check!("laps a second apart by rounding are read; two seconds apart they are refused and the stream is read", rests!("606") == "laps" and rests!("605") == "stream" and Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || n, ',') FROM (SELECT activity_id, COUNT(*) AS n FROM activity_segments WHERE activity_id IN (605, 606) AND kind = 'recovery' AND dur_s = 15 GROUP BY activity_id ORDER BY activity_id);")) == "606:3")?
		_ = sql!(db, "DELETE FROM laps WHERE activity_id = 601; DELETE FROM activity_segments WHERE activity_id = 601;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1")
		check!("without its laps the swim reads its stream again", Str.trim(sql!(db, "SELECT (best_20min_speed IS NOT NULL) || '/' || COALESCE(pool_length_m, 'none') FROM activity_metrics WHERE activity_id = 601;")) == "1/none")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		# the third read of 604's laps reaches the cap: no longer owed, counted
		# by doctor, and the swim keeps its stream's rests, flagged
		do = "${home}/doctor.out"
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor >'${do}' 2>/dev/null")
		check!("laps that will not read stop being owed after three fetches, and doctor counts them", sq!(".data.pending_laps") == "0" and Str.trim(sh!("jq -r '[.data.pending_laps, .data.laps_retry_capped] | map(tostring) | join(\"/\")' '${do}' 2>&1")) == "0/1" and rests!("604") == "stream")?
		check!("...in a doctor payload that conforms to its schema, with a line saying so", Str.trim(sh!("jq '.data' '${do}' 2>&1 | jq -r --slurpfile schema schemas/v4/doctor.json -f tools/validate.jq 2>&1")) == "" and Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' doctor 2>/dev/null"), "swims whose laps would not decode after 3 or more fetches: 1"))?
		check!("...and the next sync reads them back, rescoring it", sq!(".data.laps_fetched") == "1" and Str.trim(sql!(db, "SELECT (best_20min_speed IS NULL) || '/' || pool_length_m || '/' || (SELECT COUNT(*) FROM activity_segments WHERE activity_id = 601) FROM activity_metrics WHERE activity_id = 601;")) == "1/25.0/11")?
		# a swim retyped as another sport keeps its stored laps, and nothing reads
		# them: lap_rows holds rows for swims alone, which both binaries read
		_ = sql!(db, "UPDATE activities SET sport_type = 'Run' WHERE id = 602;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1")
		check!("a swim retyped as a run keeps its laps row and reads none of it", Str.trim(sql!(db, "SELECT (SELECT COUNT(*) FROM laps WHERE activity_id = 602) || '/' || (SELECT COUNT(*) FROM lap_rows WHERE activity_id = 602) || '/' || COALESCE((SELECT rests_from FROM activity_metrics WHERE activity_id = 602), 'none') || '/' || (SELECT COUNT(*) FROM activity_segments WHERE activity_id = 602 AND kind = 'recovery');")) == "1/0/none/0")?
		_ = sh!("rm -rf '${home}'")
		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		reset_sqlite_errors!({})
		Stdout.line!("LAPS E2E CHECKS PASS")
	}

	# ── the notes drain: a strength session's pasted set breakdown ────────
	# Against a mock whose page carries a Workout (id 503) and whose detail endpoint
	# serves the issue's verbatim Peloton share text. The chain under test spans
	# three stages that only agree end-to-end: sync stores the description (and
	# retires the id), analyze parses it into strength_sets with the /side
	# semantics resolved, and the monthly_threshold view then carries a tonnage
	# row the career spine can draw.
	run_notes! : () => Try({}, _)
	run_notes! = || {
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		_ = wait_ready!(base, 50)
		check!("strength mock came up on ${base}", mock_up!(base))?
		_ = sync_stride!(bin, home, base, ["init"])
		# zone bounds included: analyze refuses to run without them, and this
		# driver's last stage is an analyze
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
		so = "${home}/sync.out"
		sq! = |filter| Str.trim(sh!("jq -r '${filter}' '${so}' 2>&1"))
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("all three strength sessions' descriptions are fetched", sq!(".data.notes_fetched") == "3")?
		# the null-description session stored the '' marker — Strava's spelling of
		# a blank one — and, being out of window, is retired by it: the second-run
		# count below is what proves it does not re-read and does not stay pending
		check!("a null description stores the empty marker", Str.trim(sql!(db, "SELECT COUNT(*) || '/' || COALESCE((SELECT length(description) FROM strength_notes WHERE activity_id = 505), -1) FROM strength_notes WHERE activity_id = 505;")) == "1/0")?
		check!("...leaving no notes pending and none skipped", sq!(".data.pending_notes") == "0" and sq!(".data.notes_skipped") == "0")?
		check!("...with the run complete and not resumable", sq!(".data.stopped") == "complete" and sq!(".data.resumable") == "false")?
		# the details drain reads the detail of each other activity of the last 31
		# days for the rating given in Strava, a strength session's coming with its
		# description read; the older ride and row are left to `--all`
		check!("only the recent walk's detail is read for its Strava rating", sq!(".data.details_fetched") == "1" and sq!(".data.pending_details") == "0" and sq!(".data.details_skipped") == "0")?
		check!("...storing its rating with its ask, and each strength session's from its description read, while the older history has no detail", Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || COALESCE(perceived_exertion, '-') || ':' || COALESCE(prefer_perceived_exertion, '-'), ',') FROM (SELECT * FROM activity_details ORDER BY activity_id);")) == "503:7.0:0,504:-:-,505:-:-,510:5.0:0")?
		check!("the sync payload conforms to its schema with the notes keys", Str.trim(sh!("jq '.data' '${so}' 2>&1 | jq -r --slurpfile schema schemas/v4/sync.json -f tools/validate.jq 2>&1")) == "")?
		check!("the stored note carries the pasted text", Str.contains(sql!(db, "SELECT description FROM strength_notes WHERE activity_id = 503;"), "Dumbbell Crush Press"))?
		# the two directions of the cache policy in one run: a description is
		# written AFTER the activity, so a stored copy inside the listing's rolling
		# window re-reads every sync, while one outside it is permanent
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("a second run re-reads only the in-window description — the aged row is retired", sq!(".data.notes_fetched") == "1" and sq!(".data.pending_notes") == "0")?
		check!("...and stays not resumable: the re-read is maintenance, not owed work", sq!(".data.resumable") == "false")?
		check!("...and reads no detail again: a stored rating is final, and the older history is not owed", sq!(".data.details_fetched") == "0")?
		# a rating set in Strava after the first read: an unrated stored detail
		# inside the window is read again, but not before a day has passed since
		# its last read
		_ = sql!(db, "UPDATE activity_details SET perceived_exertion = NULL, prefer_perceived_exertion = NULL WHERE activity_id = 510;")
		# an EDIT lands: tamper the stored copy and let the re-read overwrite it —
		# the failure this guards against is a paste that never counts because the
		# first fetch cached an empty description forever
		_ = sql!(db, "UPDATE strength_notes SET description = 'stale by hand' WHERE activity_id = 504;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("an edited description reaches the store on the next sync", Str.contains(sql!(db, "SELECT description FROM strength_notes WHERE activity_id = 504;"), "Kettlebell Swing"))?
		check!("an unrated detail read less than a day ago is not read again", sq!(".data.details_fetched") == "0" and Str.trim(sql!(db, "SELECT COALESCE(perceived_exertion, 'none') FROM activity_details WHERE activity_id = 510;")) == "none")?
		check!("...nor owed, so the run is not resumable for it", sq!(".data.pending_details") == "0" and sq!(".data.resumable") == "false")?
		_ = sql!(db, "UPDATE activity_details SET fetched_at = fetched_at - 86400 WHERE activity_id = 510;")
		notes_human = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' '${bin}' sync 2>/dev/null"))
		check!("a day after its last read the unrated detail is read again, and the rating set since lands", Str.trim(sql!(db, "SELECT perceived_exertion FROM activity_details WHERE activity_id = 510;")) == "5.0" and Str.contains(notes_human, "activity details for 1"))?
		check!("the human line names what the steady-state run fetched, in the singular", Str.contains(notes_human, "1 strength description") and !(Str.contains(notes_human, "1 strength descriptions")))?
		# --all drops the window: an edit to a description OLDER than the window
		# is reachable from the CLI, without the raw-SQL delete
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync --all >'${so}' 2>/dev/null")
		check!("sync --all re-reads every stored description, window or not", sq!(".data.notes_fetched") == "3")?
		check!("...and every detail too, the older history's included", sq!(".data.details_fetched") == "3" and Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || COALESCE(perceived_exertion, '-') || ':' || COALESCE(prefer_perceived_exertion, '-'), ',') FROM (SELECT * FROM activity_details WHERE activity_id IN (501, 502) ORDER BY activity_id);")) == "501:-:-,502:6.0:1")?
		# the manual refresh stays safe: deleting a row is the
		# not-yet-fetched state, and the next run refetches it (plus the in-window
		# re-read — two rows, which is what tells this apart from the steady state)
		_ = sql!(db, "DELETE FROM strength_notes WHERE activity_id = 503;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
		check!("deleting a stored row re-queues it, out-of-window or not", sq!(".data.notes_fetched") == "2")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1")
		check!("analyze parses the note into two set rows", Str.trim(sql!(db, "SELECT COUNT(*) FROM strength_sets WHERE activity_id = 503;")) == "2")?
		# ordinal 1 is the reps/side • lbs/side line: 8 reps/side -> 16 total, at
		# the per-hand 25 lbs = 11.33980925 kg (asserted at gram precision through
		# an integer, since float equality is exact in SQL as in Roc)
		check!("...with the /side semantics resolved at parse time", Str.trim(sql!(db, "SELECT sets || '/' || reps || '/' || CAST(ROUND(weight_kg * 1000) AS INTEGER) FROM strength_sets WHERE activity_id = 503 AND ordinal = 1;")) == "3/16/11340")?
		check!("...each row naming its provenance", Str.trim(sql!(db, "SELECT COUNT(DISTINCT source) || ':' || MIN(source) FROM strength_sets WHERE activity_id = 503;")) == "1:peloton")?
		check!("...while the null-description session contributes no rows — the honest gap", Str.trim(sql!(db, "SELECT COUNT(*) FROM strength_sets WHERE activity_id = 505;")) == "0")?
		# 3*8*13.6078 + 3*16*11.3398 = 870.90… in 503's July (per-hand weights);
		# 504's month sums
		# its swing and its heavier Crush repeat to 562.45 — two months, each the
		# sum of ITS sessions, which is what makes the spine an arc rather than a
		# total. July is 1 of 2
		# covered (503 carries sets, 505's null description never can) — above the
		# one-third bar, so it draws; the bar itself is pinned by the probes below.
		check!("the aged month earns a tonnage spine row", Str.trim(sql!(db, "SELECT kind || '/' || fam || '/' || CAST(ROUND(value) AS INTEGER) FROM monthly_threshold WHERE kind = 'tonnage' AND month = '2026-07';")) == "tonnage/WeightTraining/871")?
		check!("...and the recent month its own, at full coverage", Str.trim(sql!(db, "SELECT CAST(ROUND(value) AS INTEGER) FROM monthly_threshold WHERE kind = 'tonnage' AND month <> '2026-07';")) == "562")?
		check!("...with the coverage view stating both denominators", Str.trim(sql!(db, "SELECT covered || '/' || total FROM strength_coverage WHERE month = '2026-07';")) == "1/2")?
		# the one-third bar, pinned from BOTH sides: a third July session that
		# never carries sets makes 1 of 3 — exactly a third, the month that must
		# STILL draw (the >= direction) — and a fourth tips it under, where the
		# biased sample must vanish from the spine rather than read as a decline,
		# while the other month, untouched, keeps its row. The refusal lives in
		# the VIEW, so these assertions cover the CLI and the window at once.
		# no sport_family on the inserts: SQLite computes the family from
		# sport_type (Workout is a member of the WeightTraining family), so the
		# probes land in July's coverage by the same mechanism a synced row does
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (506, 'coverage probe class', 'Workout', '2026-07-31T09:00:00Z', 2700);")
		check!("a month at exactly a third coverage still draws", Str.trim(sql!(db, "SELECT COUNT(*) || '/' || (SELECT covered || '/' || total FROM strength_coverage WHERE month = '2026-07') FROM monthly_threshold WHERE kind = 'tonnage' AND month = '2026-07';")) == "1/1/3")?
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (507, 'coverage probe class 2', 'Workout', '2026-07-31T10:00:00Z', 2700);")
		check!("a month tipped under a third leaves the spine", Str.trim(sql!(db, "SELECT COUNT(*) FROM monthly_threshold WHERE kind = 'tonnage' AND month = '2026-07';")) == "0")?
		check!("...while the fully covered month keeps its row", Str.trim(sql!(db, "SELECT COUNT(*) FROM monthly_threshold WHERE kind = 'tonnage' AND month <> '2026-07';")) == "1")?
		_ = sql!(db, "DELETE FROM activities WHERE id IN (506, 507);")
		check!("...and returns when the coverage does", Str.trim(sql!(db, "SELECT COUNT(*) FROM monthly_threshold WHERE kind = 'tonnage' AND month = '2026-07';")) == "1")?
		# a family can hold two threshold kinds: a run scored with both a power and
		# a pace threshold puts one spine row of each kind in its month, each the
		# value its own kind's last session carried
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (508, 'run with a power meter', 'Run', '2026-06-10T10:00:00Z', 3600), (509, 'run without one', 'Run', '2026-06-20T10:00:00Z', 3600); INSERT INTO activity_metrics (activity_id, ftp_used, threshold_pace_used, metrics_rev) VALUES (508, 280, 3.9, 1), (509, 0, 4.0, 1);")
		check!("a run family with power and pace thresholds carries one spine row per kind", Str.trim(sql!(db, "SELECT group_concat(kind || '=' || value, ',') FROM (SELECT kind, value FROM monthly_threshold WHERE fam = 'Run' AND month = '2026-06' ORDER BY kind);")) == "pace=4.0,power=280.0")?
		_ = sql!(db, "DELETE FROM activity_metrics WHERE activity_id IN (508, 509); DELETE FROM activities WHERE id IN (508, 509);")
		# ── the strength report reads the same truths back ──────────
		# per-exercise points, the monthly table INCLUDING withheld months, and
		# the session counts that make the gaps visible — each against values
		# this driver planted, so a report drifting from its views fails here
		sto = "${home}/strength.out"
		stq! = |filter| Str.trim(sh!("jq -r '${filter}' '${sto}' 2>&1"))
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' strength >'${sto}' 2>/dev/null")
		check!("the strength payload conforms to its schema", Str.trim(sh!("jq '.data' '${sto}' 2>&1 | jq -r --slurpfile schema schemas/v4/strength.json -f tools/validate.jq 2>&1")) == "")?
		# 30 lbs/side is one 30 lb dumbbell per hand, 13.6077711 kg top; 3*8*13.6078… = 326.59 kg·reps
		check!("a per-exercise point carries the day's top set and kg-reps", stq!("[.data.exercises[] | select(.exercise == \"Dumbbell Crush Press\") | .points[0] | ((.top_kg * 1000) | round), (.kg_reps | round)] | join(\"/\")") == "13608/327")?
		check!("a drawing month reports its tonnage with its denominators", stq!("[.data.monthly[] | select(.month == \"2026-07\") | (.tonnage_kg | round), (.tonnage_known | tostring), .covered, .total] | join(\"/\")") == "871/true/1/2")?
		check!("the session counts split the gaps into their kinds", stq!("[.data.sessions.total, .data.sessions.with_sets, .data.sessions.pasted_unparsed] | join(\"/\")") == "3/2/0")?
		# a paste that parsed to NOTHING is a different fact from no paste, and
		# the count sees it without an analyze: it reads notes against sets
		_ = sql!(db, "UPDATE strength_notes SET description = 'total garbage no adapter reads' WHERE activity_id = 505;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' strength >'${sto}' 2>/dev/null")
		check!("an unparsed paste is counted as its own kind of gap", stq!(".data.sessions.pasted_unparsed") == "1")?
		_ = sql!(db, "UPDATE strength_notes SET description = '' WHERE activity_id = 505;")
		# a month the spine refuses still appears HERE, flagged not measured —
		# a table can qualify a number where a curve cannot
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (506, 'coverage probe class', 'Workout', '2026-07-31T09:00:00Z', 2700), (507, 'coverage probe class 2', 'Workout', '2026-07-31T10:00:00Z', 2700);")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' strength >'${sto}' 2>/dev/null")
		check!("a withheld month still appears, kg an impossible-zero behind its flag", stq!("[.data.monthly[] | select(.month == \"2026-07\") | (.tonnage_kg | round), (.tonnage_known | tostring), .covered, .total] | join(\"/\")") == "0/false/1/4")?
		sthuman = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' strength 2>/dev/null"))
		check!("the human table names the gap and both capabilities in one line", Str.contains(sthuman, "3 of 5 strength sessions have no recorded sets") and Str.contains(sthuman, "paste the set breakdown into the activity description") and Str.contains(sthuman, "`stride strength import`"))?
		check!("...renders the withheld month as a stated refusal, with its legend", Str.contains(sthuman, "no tonnage is claimed"))?
		check!("...and the progression table carries the exercise by name", Str.contains(sthuman, "Dumbbell Crush Press"))?
		_ = sql!(db, "DELETE FROM activities WHERE id IN (506, 507);")
		# precedence: a rating given in Strava scores only what nothing better
		# scores, unless the athlete asked Strava to score from it (502, over its
		# heart rate); a strength session's outranks heart rate; `stride rate`
		# outranks a rating given in Strava
		models = Str.trim(sql!(db, "SELECT group_concat(activity_id || ':' || load_model || ':' || (CAST(ROUND(tss * 10) AS INTEGER) * (load_model <> 'hr_avg')), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (502, 503, 510) ORDER BY activity_id);"))
		check!("a Strava rating scores the row that asked for it over its heart rate, and the lift, while heart rate keeps the walk (${models})", models == "502:strava_rpe:300,503:strava_rpe:467,510:hr_avg:0")?
		doc_out = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '[.data.scored_by[] | select(.model == \"strava_rpe\") | .n] | join(\",\")'"))
		check!("doctor counts the sessions scored from a rating given in Strava", doc_out == "2")?
		check!("an unscored session's screen names a rating on Strava's save screen beside `stride rate`", Str.contains(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' activity 505 2>/dev/null"), "a rating on Strava's save screen or `stride rate 505 <1-10>` scores it from your rating"))?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' rate 503 4 >/dev/null 2>&1")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1")
		check!("`stride rate` outranks the rating given in Strava", Str.trim(sql!(db, "SELECT load_model || ':' || CAST(ROUND(tss * 10) AS INTEGER) FROM activity_metrics WHERE activity_id = 503;")) == "session_rpe:267" and Str.trim(sql!(db, "SELECT perceived_exertion FROM activity_details WHERE activity_id = 503;")) == "7.0")?
		_ = sh!("rm -rf '${home}'")
		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		reset_sqlite_errors!({})
		Stdout.line!("NOTES E2E CHECKS PASS")
	}

	# ── ids: 64-bit activity ids, from Strava's `id_str` to every surface ──────
	# Against the `big` mock (STRIDE_API_BASE) a ride listed with `id_str`
	# 9007199254740993 and `id` 9007199254740992, and a lift at
	# 9223372036854775807, are followed through sync, the database, every
	# command that takes or prints an activity id and the window's bus. Every id
	# assertion compares raw output text, never a jq number: jq releases before
	# 1.7 parse JSON numbers as 64-bit floats, which would round the very value
	# under test. E2E_IDS_MISSING_BASE and E2E_IDS_OVERFLOW_BASE name the
	# `missing` and `overflow` mocks, whose list pages must fail the sync.
	run_ids! : () => Try({}, _)
	run_ids! = || {
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
		missing_base = from_harness!("E2E_IDS_MISSING_BASE")?
		overflow_base = from_harness!("E2E_IDS_OVERFLOW_BASE")?
		ride = "9007199254740993"
		lift = "9223372036854775807"
		_ = wait_ready!(base, 50)
		check!("the ids mock came up on ${base}", mock_up!(base))?
		seed! = |h| {
			_ = sync_stride!(bin, h, base, ["init"])
			sql!("${h}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
		}
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		_ = seed!(home)
		synced = sync_stride!(bin, home, base, ["sync"])
		check!("a sync of the 64-bit ids completes", Str.contains(synced, "\"stopped\":\"complete\"") and Str.contains(synced, "\"new_activities\":2"))?
		check!("...fetching the ride's stream, route and the lift's description under their id_str", Str.contains(synced, "\"streams_fetched\":2") and Str.contains(synced, "\"notes_fetched\":1") and Str.contains(synced, "\"routes_fetched\":1"))?
		check!("the database holds each id_str exactly, as an integer", Str.trim(sql!(db, "SELECT group_concat(id || ':' || typeof(id), ',') FROM (SELECT id FROM activities ORDER BY id);")) == "${ride}:integer,${lift}:integer")?
		check!("...and the ride's stream, route and the lift's note under those ids", Str.trim(sql!(db, "SELECT (SELECT activity_id FROM streams WHERE json_extract(raw_json, '$.watts.data') IS NOT NULL) || ',' || (SELECT activity_id FROM routes) || ',' || (SELECT activity_id FROM strength_notes WHERE description LIKE 'Kettlebell%');")) == "${ride},${ride},${lift}")?
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' analyze >/dev/null 2>&1")
		check!("analyze reads the power stream stored under the ride's id", Str.trim(sql!(db, "SELECT activity_id || ':' || watts_samples_total || ':' || CAST(best_20min_w AS INTEGER) FROM activity_metrics WHERE activity_id = ${ride};")) == "${ride}:3600:200")?
		shown = stride!(bin, home, ["activity", ride])
		check!("stride activity takes the id and prints it exactly", Str.contains(shown, "\"id\":${ride}") and Str.contains(shown, "Big Id Ride"))?
		check!("...while the number the `id` key held names no activity", Str.contains(stride!(bin, home, ["activity", "9007199254740992"]), "\"code\":\"activity_not_found\""))?
		listed = stride!(bin, home, ["activities"])
		check!("stride activities prints both ids exactly", Str.contains(listed, "\"id\":${ride}") and Str.contains(listed, "\"id\":${lift}"))?
		rated = stride!(bin, home, ["rate", lift, "7"])
		check!("stride rate takes the largest id and echoes it", Str.contains(rated, "\"activity_id\":${lift}"))?
		check!("...and stores the rating under it", Str.trim(sql!(db, "SELECT activity_id || ':' || CAST(rpe AS INTEGER) FROM ratings;")) == "${lift}:7")?
		sid = Str.trim(sql!(db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2026-07-28','endurance','the big id ride','r','open'); SELECT last_insert_rowid();"))
		completed = stride!(bin, home, ["complete", sid, ride])
		check!("stride complete links the ride by its id", Str.contains(completed, "\"activity_id\":${ride}"))?
		check!("...and the session stores it", Str.trim(sql!(db, "SELECT completed_activity_id || ':' || status FROM planned_sessions WHERE id = ${sid};")) == "${ride}:done")?
		logs = "${home}/logs.json"
		_ = sh!("printf '%s' '{\"activity_id\":\"${lift}\",\"exercise_sets\":[{\"exercise_name\":\"Back Squat\",\"weight\":{\"value\":\"60 kg\",\"unit\":\"Volume\"},\"reps\":{\"value\":\"5\",\"unit\":\"Steps\"}}]}' > '${logs}'")
		imported = stride!(bin, home, ["strength", "import", logs])
		check!("stride strength import places a log whose activity_id is the id as text", Str.contains(imported, "\"activity_id\":${lift}"))?
		_ = sh!("printf '%s' '{\"activity_id\":${lift},\"exercise_sets\":[{\"exercise_name\":\"Back Squat\",\"weight\":{\"value\":\"62 kg\",\"unit\":\"Volume\"},\"reps\":{\"value\":\"5\",\"unit\":\"Steps\"}}]}' > '${logs}'")
		imported_n = stride!(bin, home, ["strength", "import", logs])
		check!("...and one whose activity_id is the id as a bare number", Str.contains(imported_n, "\"activity_id\":${lift}"))?
		check!("...storing the log under the id", Str.trim(sql!(db, "SELECT activity_id || ':' || (instr(CAST(payload AS TEXT), '62 kg') > 0) FROM strength_logs;")) == "${lift}:1")?
		_ = stride!(bin, home, ["viz", "tick"])
		_ = sql!(db, "INSERT INTO viz_directives (view, trace_id, ghost_id) VALUES (2, ${lift}, ${ride});")
		ticked = stride!(bin, home, ["viz", "tick"])
		check!("stride viz tick carries a directive's trace_id and ghost_id exactly", Str.contains(ticked, "\"trace_id\":${lift}") and Str.contains(ticked, "\"ghost_id\":${ride}"))?
		# the window's part, as it would write it: its capabilities and a focus
		# row on the trace view naming both sessions
		_ = sql!(db, "CREATE TABLE IF NOT EXISTS viz_capabilities (key TEXT PRIMARY KEY, value TEXT NOT NULL); CREATE TABLE IF NOT EXISTS viz_views (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE IF NOT EXISTS viz_fields (field TEXT PRIMARY KEY, kind TEXT NOT NULL, accepts TEXT NOT NULL); INSERT OR REPLACE INTO viz_capabilities (key, value) VALUES ('protocol','1'),('staleness_seconds','600'),('focus_staleness_seconds','90'),('published_at',datetime('now'));")
		_ = sql!(db, "INSERT OR REPLACE INTO viz_focus (id, updated_at, view, range, trace_id, ghost_id) VALUES (1, datetime('now'), 2, 90, ${lift}, ${ride});")
		focus = stride!(bin, home, ["viz"])
		check!("stride viz serves the focus row's ids exactly", Str.contains(focus, "\"trace_id\":${lift}") and Str.contains(focus, "\"ghost_id\":${ride}"))?
		check!("...and the directive history beside it, so each id appears twice", List.len(Str.split_on(focus, "\"trace_id\":${lift}")) == 3 and List.len(Str.split_on(focus, "\"ghost_id\":${ride}")) == 3)?
		# a list page that cannot give an id fails the sync, naming the field, and
		# stores nothing from that page
		mhome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = seed!(mhome)
		_ = wait_ready!(missing_base, 50)
		no_id = Str.trim(sh!("HOME='${mhome}' STRIDE_FORMAT=json STRIDE_API_BASE='${missing_base}' '${bin}' sync 2>/dev/null; echo \" $?\""))
		check!("a listed activity without id_str fails the sync as strava_error, naming the field", Str.contains(no_id, "\"code\":\"strava_error\"") and Str.contains(no_id, "Missing field: id_str") and Str.ends_with(no_id, " 1"))?
		check!("...storing no row of that page, though `id` was there", Str.trim(sql!("${mhome}/.stride/db.sqlite", "SELECT COUNT(*) FROM activities;")) == "0")?
		ohome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		_ = seed!(ohome)
		_ = wait_ready!(overflow_base, 50)
		too_big = Str.trim(sh!("HOME='${ohome}' STRIDE_FORMAT=json STRIDE_API_BASE='${overflow_base}' '${bin}' sync 2>/dev/null; echo \" $?\""))
		check!("an id_str past the largest I64 fails the sync with its value", Str.contains(too_big, "\"code\":\"strava_error\"") and Str.contains(too_big, "9223372036854775808") and Str.contains(too_big, "larger than a 64-bit id") and Str.ends_with(too_big, " 1"))?
		check!("...storing no row of that page", Str.trim(sql!("${ohome}/.stride/db.sqlite", "SELECT COUNT(*) FROM activities;")) == "0")?
		_ = sh!("rm -rf '${home}' '${mhome}' '${ohome}'")
		check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
		reset_sqlite_errors!({})
		Stdout.line!("IDS E2E CHECKS PASS")
	}

	# stride against the sandbox HOME + mock API base; local commands ignore the base
	sync_stride! : Str, Str, Str, List(Str) => Str
	sync_stride! = |bin, home, base, args|
		stride_env!(bin, home, args, [("STRIDE_FORMAT", "json"), ("STRIDE_API_BASE", base)])

	sync_strjq! : Str, Str, Str, List(Str), Str => Str
	sync_strjq! = |bin, home, base, args, filter| {
		argstr = List.fold(args, "", |acc, a| "${acc} '${a}'")
		Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' ${argstr} | jq -r '${filter}' 2>/dev/null"))
	}

	# poll the mock until it answers (pure Roc: curl via Cmd + Sleep, no shell loop)
	wait_ready! : Str, U64 => {}
	wait_ready! = |base, tries|
		if tries == 0 {
			{}
		} else if mock_up!(base) {
			{}
		} else {
			Sleep.millis!(200)
			wait_ready!(base, tries - 1)
		}

	mock_up! : Str => Bool
	mock_up! = |base|
		match Cmd.new(OsStr.from_str("curl")).args(List.map(["-sf", "-m", "1", "-X", "POST", "${base}/oauth/token"], OsStr.from_str)).exec_output!() {
			Ok(_) => True
			Err(_) => False
		}
}
