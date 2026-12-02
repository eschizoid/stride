app [Context, program] {
	core: "../src/core/package.roc",
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
}

# The whole native-Roc test harness in ONE basic-webserver app. `E2E_MODE` picks a role:
#   • (default / "e2e") run the offline check suite in init!, then exit
#   • "sync"            drive the real sync path (token refresh + activity/stream pull)
#                       against a running mock, then exit
#   • "skips"           drive the undecodable-stream skip path against a mock serving one
#   • "stops"           drive the stop reasons and the remedies each one names
#   • "notes"           drive the strength-description drain
#   • "pace"            drive the waiting first sync against mocks sending Strava's
#                       read-limit headers
#   • "mock"            serve the Strava endpoints the drivers hit, and listen
# One binary — `just e2e` runs the offline suite; `just e2e-sync` starts the mock
# instances and points each driver at the one it needs.
#
# It shells out to the built `stride` binary plus `sqlite3`/`jq`/`mktemp`/`date`/`awk`
# via Cmd. It deliberately does NO Roc-side JSON DECODING: every value assertion
# extracts its field with `jq` in the same shell pipeline (`stride … | jq -r …`),
# because deriving a Roc `Json.parse` decoder per response shape triggers the
# compiler's SpecConstr blow-up (roc-lang/roc#10469) and stalls the build — one
# decoder builds in ~2s, a dozen never finish. jq extraction keeps the harness
# building in seconds while staying a native Roc program. (Same reason there's no
# `import pf.Sqlite`: its closure-in-record decoders trip the same bug.)
#
# WHY basic-webserver (not basic-cli): the offline suite fires MANY hundreds of
# subprocess spawns, and grows with every check added (it was ~350 when this was
# written and is well past that now -- which is why the number is not quoted).
# basic-cli's host loses a child's exit code intermittently under that volume
# (FailedToGetExitCode), which the harness reads as an empty result and a spurious
# failure (~2/3 of runs). basic-webserver's exec host reaps children cleanly (proven
# 300/300). So the suite runs every check in init! and exits WITHOUT ever listening;
# only "mock" mode actually serves (via respond!).
#
# Binary under test: $STRIDE_BIN (default ./stride). grep-style checks -> Str.contains on
# raw output; numeric/structural asserts -> jq field extraction + Roc comparison. Pure Roc
# (plus sqlite3/jq/curl CLIs); no other runtime.

import pf.Stdout
import pf.Cmd
import pf.OsStr
import pf.Env
import pf.Server
import pf.Sleep
import http.Response
import core.Words

# `tz` rides on Ctx so every scenario that touches the clock reads the SAME zone the
# dates were computed in. A second literal lets the two zones drift apart.
Ctx : { bin : Str, home : Str, db : Str, today : Str, d1 : Str, d2 : Str, tz : Str }

Context : {}

program = { init!, respond!, shutdown! }

# Run the entire suite in init!, then exit — the server never listens. Exit 0 on
# all-pass, 1 on the first failed check (which run_all! surfaces as an Err).
init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = ||
	match env_or!("E2E_MODE", "e2e") {
		# serve the mock Strava API (the sync test's counterpart); listen + serve
		"mock" => {
			port = match U16.from_str(env_or!("MOCK_PORT", "8799")) {
				Ok(p) => p
				Err(_) => 8799
			}
			Ok({ config: Server.default_config.with_listen({ host: "127.0.0.1", port }), context: {} })
		}
		# drive the sync integration test against a running mock, then exit
		"sync" =>
			match run_sync!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# drive the undecodable-stream skip path against a mock started with E2E_BAD_STREAM=1
		"skips" =>
			match run_skips!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# drive the budget_reached / rate_limited stop reasons (E2E_EXPECT_RATE_LIMIT
		# picks which, against a mock started with the matching E2E_RATE_LIMIT)
		"stops" =>
			match run_stops!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		"pace" =>
			match run_pace!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		"notes" =>
			match run_notes!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# default: run the offline suite, then exit (never listens)
		_ =>
			match run_all!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
	}

# ── mock mode: serve the four Strava endpoints sync/auth/ftp use ─────────────
# Deterministic fixtures; page 2+ is empty so fetch_pages! terminates. Routing
# matches the reconstructed path?query.
respond! : Server.Request, Context => Try(Server.Outcome, [ServerErr(Str)])
respond! = |req, _ctx| {
	uri =
		match req.target() {
			Resource({ raw_path, raw_query }) =>
				match raw_query {
					Present(q) => "${raw_path}?${q}"
					Absent => raw_path
				}
			_ => ""
		}
	# E2E_SLOW_READ_MS: every API read is answered that many milliseconds late,
	# so a read outlives a test day shorter than that
	match U64.from_str(env_or!("E2E_SLOW_READ_MS", "")) {
		Ok(ms) if Str.contains(uri, "/api/v3/") => Sleep.millis!(ms)
		_ => {}
	}
	resp = mock_response!(uri)?
	Ok(Server.respond(with_rate_headers!(uri, resp)))
}

# Strava's read-limit headers, on every API read when the mock is started with
# E2E_RATE_HEADERS=1: `X-ReadRateLimit-Usage: <window>,<day>` counts the reads
# this mock has served in its current window (E2E_WINDOW_SECONDS long, Strava's
# 900 by default) and in all, and `X-ReadRateLimit-Limit` is E2E_LIMIT_HEADER,
# Strava's documented 100,1000 by default. Two offsets stand for reads another
# app made on the same token, each reaching one side of the engine alone:
# E2E_EXTERNAL_READS is added to both counts on the per-activity reads the drain
# makes, and E2E_EXTERNAL_LIST_DAY to the day's count on the activity list. The
# count lives in a file beside the mock, keyed by its port, because a request
# handler keeps no state.
with_rate_headers! : Str, Response.Response => Response.Response
with_rate_headers! = |uri, resp|
	if env_or!("E2E_RATE_HEADERS", "") != "1" or !(Str.contains(uri, "/api/v3/")) {
		resp
	} else {
		w = env_or!("E2E_WINDOW_SECONDS", "900")
		listing = Str.contains(uri, "/athlete/activities")
		ext = if (listing) "0" else env_or!("E2E_EXTERNAL_READS", "0")
		ext_day = if (listing) env_or!("E2E_EXTERNAL_LIST_DAY", "0") else ext
		log = ".e2e-mock-reads.${env_or!("MOCK_PORT", "8799")}"
		usage = Str.trim(sh!("idx=$(( $(date +%s) / ${w} )); echo $idx >> '${log}'; n=$(grep -c \"^$idx\\$\" '${log}'); d=$(wc -l < '${log}' | tr -d ' '); echo \"$((n + ${ext})),$((d + ${ext_day}))\""))
		resp.add_header("X-ReadRateLimit-Usage", usage).add_header("X-ReadRateLimit-Limit", env_or!("E2E_LIMIT_HEADER", "100,1000"))
	}

mock_response! : Str => Try(Response.Response, [ServerErr(Str)])
mock_response! = |uri| {
	if Str.contains(uri, "/oauth/token") {
		if env_or!("E2E_ROTATING_TOKEN", "") == "1" {
			# A NEW access token every call, already expired — a provider that rotates on
			# every refresh, which real Strava does. Without it the refresh arm exits on
			# `fresh == token` after one call and the retry BOUND is never reached (with
			# the bound removed: 700 token requests in 12s against a rotating mock).
			# `expires_at: 0` is the load-bearing half — a future expiry serves from cache
			# and the arm is never re-entered.
			stamp = Str.trim(sh!("date +%s%N"))
			body = "{\"access_token\":\"rot-${stamp}\",\"refresh_token\":\"mock-refresh\",\"expires_at\":0}"
			Ok(mock_json(body))
		} else {
			body =
				\\{"access_token":"mock-access","refresh_token":"mock-refresh","expires_at":9999999999}
			Ok(mock_json(body))
		}
	} else if Str.contains(uri, "/api/v3/athlete/activities") {
		# 429 on the LISTING. Nothing exercised this before — the rate-limit arm
		# below refuses a STREAM read only, which is how the list path could abort the run
		# at exit 1 while a 429 twenty lines later stopped gracefully at exit 0, with no
		# test able to tell the two apart.
		if env_or!("E2E_LIST_RATE_LIMIT", "") == "1" {
			Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
		} else if env_or!("E2E_LIST_RATE_LIMIT", "") == "2" {
			# A FULL page, then a refusal. `=1` refuses page one, so nothing is ever
			# upserted and the carry mechanism goes unpinned — discarding the accumulator
			# outright passed every driver. per_page is 100, and fetch_pages! only recurses
			# on a FULL page, so every page before the refusal must be exactly 100 rows.
			#
			# TWO full pages, not one: with a single page, `synced`, `new_activities`,
			# `pending_streams`, the row count and per_page are ALL 100, so no single-page
			# fixture can separate them — shipping the LAST page's count instead of the
			# running total survived every driver. Two pages make the answer 200, which is
			# neither per_page nor any one page's count.
			#
			# `&page=1` with a boundary, NOT `page=1`: "per_page=100" CONTAINS "page=1",
			# so the loose test matched every page and this arm served a full page forever.
			# "page=10"/"page=100" are the same trap; the arm below had it too, latent
			# only because its page returns 2 rows and the recursion stopped anyway.
			if page_is(uri, 1) {
				Ok(mock_json(mock_page_one))
			} else if page_is(uri, 2) {
				Ok(mock_json(mock_page_two))
			} else {
				Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
			}
		} else if page_is(uri, 1) {
			# under the strength flag the page carries two MORE activities, both
			# Workouts: 503 dated outside the 31-day description window (its
			# stored note is permanent, the retire direction) and 504 dated two
			# days ago (inside it, the re-read direction). The standard page
			# stays two rows because every count the other drivers pin depends
			# on it.
			body =
				# E2E_ODD_MAX_HR: the standard two rows with a maximum heart rate the
				# decoder cannot read as a number, null on one and a string on the other
				if env_or!("E2E_ODD_MAX_HR", "") == "1" {
					"[{\"id\":501,\"name\":\"Mock Power Ride\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-07-28T10:00:00Z\",\"moving_time\":3600,\"distance\":30000.0,\"total_elevation_gain\":100.0,\"average_watts\":200.0,\"max_heartrate\":null}, {\"id\":502,\"name\":\"Mock HR Row\",\"sport_type\":\"Rowing\",\"start_date_local\":\"2026-07-29T10:00:00Z\",\"moving_time\":1800,\"distance\":5000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":150.0,\"max_heartrate\":\"175\"}]"
				} else if env_or!("E2E_STRENGTH", "") == "1" {
					recent = Str.trim(sh!("date -u -v-2d +%F 2>/dev/null || date -u -d '2 days ago' +%F"))
					"[{\"id\":501,\"name\":\"Mock Power Ride\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-07-28T10:00:00Z\",\"moving_time\":3600,\"distance\":30000.0,\"total_elevation_gain\":100.0,\"average_watts\":200.0,\"weighted_average_watts\":205.0,\"max_heartrate\":209.0}, {\"id\":502,\"name\":\"Mock HR Row\",\"sport_type\":\"Rowing\",\"start_date_local\":\"2026-07-29T10:00:00Z\",\"moving_time\":1800,\"distance\":5000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":150.0,\"max_heartrate\":175.0}, {\"id\":503,\"name\":\"Mock Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"2026-07-30T10:00:00Z\",\"moving_time\":2400,\"distance\":0.0,\"total_elevation_gain\":0.0}, {\"id\":504,\"name\":\"Mock Recent Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"${recent}T10:00:00Z\",\"moving_time\":2400,\"distance\":0.0,\"total_elevation_gain\":0.0}, {\"id\":505,\"name\":\"Mock Class Strength\",\"sport_type\":\"Workout\",\"start_date_local\":\"2026-07-29T09:00:00Z\",\"moving_time\":2700,\"distance\":0.0,\"total_elevation_gain\":0.0}]"
				} else {
					\\[{"id":501,"name":"Mock Power Ride","sport_type":"Ride","start_date_local":"2026-07-28T10:00:00Z","moving_time":3600,"distance":30000.0,"total_elevation_gain":100.0,"average_watts":200.0,"weighted_average_watts":205.0,"max_heartrate":209.0},
					\\ {"id":502,"name":"Mock HR Row","sport_type":"Rowing","start_date_local":"2026-07-29T10:00:00Z","moving_time":1800,"distance":5000.0,"total_elevation_gain":0.0,"average_heartrate":150.0,"max_heartrate":175.0}]
				}
			Ok(mock_json(body))
		} else {
			Ok(mock_json("[]"))
		}
	} else if Str.contains(uri, "/streams") {
		if Str.contains(uri, "/activities/501/") and env_or!("E2E_HTTP500", "") == "1" {
			# 500 on 501 ONLY, so the drain reaches store_stream_response!'s `else` arm and
			# raises HttpStatus(500) into the generic strava_error boundary — a production
			# path nothing else here exercises (the other drivers cover 401, 429 and an
			# undecodable body). 502 drains first (ORDER BY start_local DESC) and stores its
			# marker, so the error arrives with work already committed, which is the whole
			# point: it is what makes "everything already stored is saved" a claim rather
			# than a platitude.
			Ok(Response.from_status(500).with_body(Str.to_utf8("boom")))
		} else if Str.contains(uri, "/activities/501/") and env_or!("E2E_STREAM_401", "") == "1" {
			# 401 forever on 501 ONLY, so the drain enters the token-refresh arm. That
			# arm recurses on the SAME id with unchanged state, so without the bound
			# it would spend the daily read cap in under a minute with no
			# terminal state. 502 drains first (ORDER BY start_local DESC) and stores
			# its marker, so a bounded run still did work.
			Ok(Response.from_status(401).with_body(Str.to_utf8("unauthorized")))
		} else if Str.contains(uri, "/activities/501/") and env_or!("E2E_RATE_LIMIT", "") == "1" {
			# 429 forever on 501 ONLY. It has to be 501 rather than 502: missing_ids is
			# ORDER BY start_local DESC, so 502 drains first and stores its marker, and
			# the resulting streams_fetched:1 is what proves the counters survived the
			# Backoff rounds. A mock that 429s everything reports 0 and proves nothing.
			Ok(Response.from_status(429).with_body(Str.to_utf8("rate limited")))
		} else if Str.contains(uri, "/activities/501/") and Str.contains(uri, "keys=latlng") {
			# 501's route: three coordinates with their times, and the distance
			# stream Strava sends with every streams answer
			Ok(mock_json("{\"latlng\":{\"data\":[[41.88,-87.63],[41.89,-87.64],[41.9,-87.65]]},\"time\":{\"data\":[0,5,10]},\"distance\":{\"data\":[0,120,240]}}"))
		} else if Str.contains(uri, "/activities/501/") {
			# a realistic 1 Hz stream (constant 200W, HR sawtooth 120-179): long enough
			# that best_20min_w -> derived FTP 190 -> TSS ~110.8. 3600 samples, matching
			# 501's declared moving_time: at 1300 the stream spanned 0.36 of the session
			# and the stream-coverage gate refused it silently (501's assertions are all TSS).
			# Lengthened the STREAM rather than shortening moving_time, which would move
			# the pinned TSS.
			Ok(mock_json(mock_power_stream_json(3600, 200)))
		} else if Str.contains(uri, "/activities/509/") {
			# a 200 whose body IS UTF-8 but is not stream JSON. 509 is in no
			# listing; only run_skips! inserts it, so no other driver reads it.
			Ok(mock_json("not json at all"))
		} else if env_or!("E2E_BAD_STREAM", "") == "1" {
			# 200 with a body that is NOT UTF-8 — store_stream_response! stores
			# nothing and counts the failed fetch, so the id stays pending and
			# retries next run until the attempt cap. This is the only way to
			# reach `complete` with pending > 0, which is the state `resumable`
			# exists for. Served by a SECOND mock instance so the
			# 404-marker fixture above stays untouched.
			Ok(mock_bad_utf8)
		} else if Str.contains(uri, "/activities/502/") and Str.contains(uri, "keys=latlng") {
			# what Strava sends for an indoor session's route: a 200 carrying
			# the time and distance streams and no latlng key
			Ok(mock_json("{\"time\":{\"data\":[0,900,1800]},\"distance\":{\"data\":[0,2500,5000]}}"))
		} else {
			# 404 = "no streams recorded" — exercises the {} marker path
			Ok(mock_not_found("{}"))
		}
	} else if Str.contains(uri, "/api/v3/activities/503") {
		# the DETAIL endpoint — no /streams suffix, so the streams branch above
		# never claims it. The description is the issue's verbatim Peloton share
		# sample (JSON \n escapes; the × and • are the real multibyte glyphs).
		# Detail for any OTHER id falls to the 404 arm at the bottom, which is
		# itself a path the notes drain must survive (the '' marker).
		body = "{\"id\":503,\"description\":\"Block 1\\nDumbbell Crush Press\\n3 × 8 • 30 lbs/side\\nDumbbell Snatch Push Press\\n3 × 8 reps/side • 25 lbs/side\"}"
		Ok(mock_json(body))
	} else if Str.contains(uri, "/api/v3/activities/504") {
		# the in-window strength session: a plain-total swing plus a HEAVIER
		# repeat of 503's Crush Press. The repeat, on a second day, is what
		# gives the strength report a progression pair to publish — a single
		# day per exercise has no first-vs-latest to compare.
		body = "{\"id\":504,\"description\":\"Kettlebell Swing\\n2 × 10 • 20 lbs\\nDumbbell Crush Press\\n3 × 8 • 35 lbs\"}"
		Ok(mock_json(body))
	} else if Str.contains(uri, "/api/v3/activities/505") {
		# Strava's spelling of a BLANK description — null, not absent, not "".
		# The common real shape (most strength sessions have no paste), and the
		# one that must store the '' marker rather than skip: a skip here would
		# hold the id in pending forever with no error anywhere.
		body = "{\"id\":505,\"description\":null}"
		Ok(mock_json(body))
	} else if Str.contains(uri, "/api/v3/athlete") {
		# PUT ftp update (and GET athlete) — echo success
		body =
			\\{"id":1,"ftp":243}
		Ok(mock_json(body))
	} else {
		Ok(mock_not_found("not found"))
	}
}

mock_json : Str -> Response.Response
mock_json = |body|
	Response.from_status(200)
		.add_header("Content-Type", "application/json")
		.with_body(Str.to_utf8(body))

mock_not_found : Str -> Response.Response
mock_not_found = |body|
	Response.from_status(404).with_body(Str.to_utf8(body))

# a 200 whose body is not valid UTF-8 (a lone 0xff can never appear in UTF-8).
# Raw bytes deliberately — Str.to_utf8 cannot express this, which is the point.
mock_bad_utf8 : Response.Response
mock_bad_utf8 =
	Response.from_status(200)
		.add_header("Content-Type", "application/json")
		.with_body([0xff, 0xfe, 0xff, 0xfe])

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _ctx| Ok({})

run_all! : () => Try({}, _)
run_all! = || {
	# ── the litter sweep's safety property, exercised through the SHIPPED CALL
	# PATH. Sentinels are planted BEFORE `reset_checks!` and read after
	# it, so what is under test is "reset_checks! collects litter", not
	# "sweep_litter! would if called": a direct call passes with the call site
	# deleted. The sweep keys on pid liveness, not a blanket `rm -f`, because a
	# blanket delete removes a concurrent run's live tally.
	#
	# `${mode}-sweepprobe`, not bare `sweepprobe`: that IS a valid E2E_MODE, so
	# under `E2E_MODE=sweepprobe` the run's own tally would be the file the
	# probe deletes. Suffixing the mode can never equal
	# `.e2e-checks.<mode>.<pid>` for any mode, and still carries the two dots
	# the sweep's glob requires.
	probe_mypid = Str.trim(sh!("echo $PPID"))
	probe_mode = "${env_or!("E2E_MODE", "e2e")}-sweepprobe"
	_ = sh!("touch '.e2e-checks.${probe_mode}.${probe_mypid}' '.e2e-checks.${probe_mode}.999999' '.e2e-checks.${probe_mode}.notapid'")
	reset_checks!({})?
	check!("the litter sweep keeps a tally whose owner is still running", Str.trim(sh!("[ -e '.e2e-checks.${probe_mode}.${probe_mypid}' ] && echo kept || echo swept")) == "kept")?
	# ...CONDITIONALLY, because asserting collection unconditionally cancels the
	# `ps` guard on the one platform that guard exists for (on a PATH with no `ps`,
	# the suite died at its second check under a message about litter collection).
	# This asserts the DEGRADATION instead: where `ps -p` works, the dead owner's
	# file is collected; where it does not, nothing is — and the guard becomes
	# detectable on the degraded platform, where removing it deletes the LIVE
	# sentinel and fails check 1. Where `ps` works the guard stays undetectable,
	# which is inherent: detection lapses exactly where the thing detected stops
	# existing. `ps_usable!`, not a second copy of its probe: one definition.
	ps_ok = ps_usable!({})
	check!("...collects one whose owner is gone, or with no `ps` collects nothing at all", Str.trim(sh!("[ -e '.e2e-checks.${probe_mode}.999999' ] && echo kept || echo swept")) == (if (ps_ok) "swept" else "kept"))?
	# ...and leaves a suffix that is not a pid alone. That is the shape a quoting regression
	# produces — a literal `.e2e-checks.<mode>.$PPID` — and collecting it would hide exactly
	# the defect `tally_is_scoped!` exists to catch.
	check!("...and skips a suffix that is not a pid at all", Str.trim(sh!("[ -e '.e2e-checks.${probe_mode}.notapid' ] && echo kept || echo swept")) == "kept")?
	_ = sh!("rm -f '.e2e-checks.${probe_mode}.'*")
	reset_sqlite_errors!({})
	# ── the tally the guard at the end of this driver counts must belong to
	# THIS process — asserted rather than trusted, because the property was
	# documented for months while the code did not have it. Two halves, both
	# needed: the positive alone passes if the path gains a pid AND keeps the
	# shared name; the negative alone passes on any machine where no run has ever
	# created the shared file — on a fresh checkout, every machine.
	bin = env_or!("STRIDE_BIN", "./stride")
	home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	# Anchor the harness to the SAME clock the binary will use. These were computed
	# with `date -u` while the fixture configured `timezone America/Chicago`, so
	# between 00:00 and 05:00 UTC every remaining date check compared a UTC harness
	# date against a Chicago binary — a whole day apart, and `analyze` regenerates
	# daily_load to the BINARY's today, so the series came up one row short.
	# CI only saw it when a run landed in that window.
	tz = fixture_tz
	today = need("date +%F", Str.trim(sh!("TZ=${tz} date +%F")))?
	d1 = need("date -3d", Str.trim(sh!("TZ=${tz} date -v-3d +%F 2>/dev/null || TZ=${tz} date -d '3 days ago' +%F")))?
	d2 = need("date -1d", Str.trim(sh!("TZ=${tz} date -v-1d +%F 2>/dev/null || TZ=${tz} date -d '1 day ago' +%F")))?
	ctx = { bin, home, db: "${home}/.stride/db.sqlite", today, d1, d2, tz }
	b_init_config!(ctx)?
	# Pin the sandbox clock to the same zone the dates above were computed in,
	# BEFORE any date-dependent check runs. The three analyze calls before
	# b_seed_analyze! run with no parseable day row and never reach
	# Db.local_today_days!, but a date check added after this pin inherits a
	# zoned binary. Two windows are not covered: b_init_config! runs before this
	# pin, and b_config_ftp! strips the zone twice for its own assertions — both
	# stretches are effectively UTC.
	#
	# Everything that reads a clock in this harness must go through `tz` or
	# `ctx.today`: a second literal lets the fixture configure one zone and
	# compute its dates in another.
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", tz])
	match run_scenarios!(ctx) {
		Ok(_) => {}
		Err(e) => {
			# check! already said WHAT broke; name the sandbox it broke in, then propagate
			report_sandbox!(home)
			Err(e)?
		}
	}
	# an sqlite3 fixture write that ERRORED, in EITHER sandbox this run touched —
	# the log is run-scoped, so b_migration!'s second HOME is covered by this one check.
	# Checked here as well as on the abort path above, so a failure with no downstream
	# symptom is still named. The text is printed by check!, not spliced into the name.
	check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
	_ = sh!("rm -rf '${home}'")
	reset_sqlite_errors!({})
	tally_is_scoped!({})?
	checks_ran_exactly!(1629)?
	Stdout.line!("ALL E2E CHECKS PASS")
}

# the scenario chain, extracted so its Err path can report before propagating
run_scenarios! : Ctx => Try({}, _)
run_scenarios! = |ctx| {
	b_auth!(ctx)?
	b_first_run!(ctx)?
	b_config_ftp!(ctx)?
	b_cred_safety!(ctx)?
	b_seed_analyze!(ctx)?
	b_pz!(ctx)?
	b_narration!(ctx)?
	b_invalidation!(ctx)?
	b_plan!(ctx)?
	b_activities!(ctx)?
	b_top!(ctx)?
	b_load_stats!(ctx)?
	b_activity_detail!(ctx)?
	b_junk_filter!(ctx)?
	b_stream_retry!(ctx)?
	b_period_ftp!(ctx)?
	b_period_pace!(ctx)?
	b_pool_swim!(ctx)?
	b_progress_a!(ctx)?
	b_progress_b!(ctx)?
	b_progress_structure!(ctx)?
	b_import!(ctx)?
	b_rpe!(ctx)?
	b_compare!(ctx)?
	# b_device_watts! BEFORE b_doctor!: it seeds the only avg_watts-scored activity,
	# and doctor's confidence cross-check can only guard rungs that exist when it runs.
	# Reversed, that check silently stopped covering the avg_watts rung.
	b_device_watts!(ctx)?
	b_doctor!(ctx)?
	b_viz_caps!(ctx)?
	b_viz_tick!(ctx)?
	b_cross_surface!(ctx)?
	b_window_agrees!(ctx)?
	b_forecast!(ctx)?
	b_forecast_check!(ctx)?
	b_human!(ctx)?
	b_command_schemas!(ctx)?
	# LAST of the substantive scenarios: the loop needs a rich, analyzed fixture — real
	# activities to complete against and a populated adherence window — so it runs after
	# everything that builds one, and before the two that rebuild the database.
	b_agent_loop!(ctx)?
	# ...and immediately after it. NOT because it needs the loop's rich window — it seeds
	# three of its five compared rows itself and reads nothing from activity_metrics. Its
	# real dependencies are narrower and worth naming: b_plan!'s two skipped rows on
	# ctx.today, which supply the other 2 of the 5, and the three probe dates being free of
	# open sessions, which holds only because b_agent_loop! cleans up after itself.
	b_complete_latest!(ctx)?
	b_week_plan!(ctx)?
	b_relabel!(ctx)?
	b_targets!(ctx)?
	b_threshold_tests!(ctx)?
	b_events!(ctx)?
	b_strength_import!(ctx)?
	b_review!(ctx)?
	b_empty_reports!(ctx)?
	b_tte_families!(ctx)?
	b_concurrency!(ctx)?
	b_migration!(ctx)?
	Ok({})
}

# ── sync mode: drive the real sync path against a running mock (a sibling instance
# started with E2E_MODE=mock). Seeds an EXPIRED token so sync must refresh first,
# then asserts token refresh + activity/stream pull. Mirrors old tests/e2e_sync.sh.
# TSS uses each sport's DERIVED FTP — no ftp_<sport> key is set, because setting one is
# refused. The power Ride (501) scores from its own stream; the HR-only Rowing row (502)
# has no power, so it falls to HR. ───────────────────────────────────────────────────
run_sync! : () => Try({}, _)
run_sync! = || {
	reset_checks!({})?
	reset_sqlite_errors!({})
	bin = env_or!("STRIDE_BIN", "./stride")
	base = env_or!("STRIDE_API_BASE", "http://127.0.0.1:8799")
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
	check!("auth's success payload conforms to its schema", Str.trim(sh!("printf '%s' '${auth_ok}' | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/auth.json -f tools/validate.jq 2>&1")) == "")?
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
	# tail -1 | jq` while this driver still reports its exact count.
	auth_flag = Str.trim(sh!("echo fakecode | env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ahome}' STRIDE_API_BASE='${base}' '${bin}' auth --json 2>/dev/null | tail -1 | jq -r '.data.authorized'"))
	check!("...and --json, the flag the bug report names, survives its re-exec with stdin", auth_flag == "true")?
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
	check!("setup's payload conforms to its schema", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq '.data' | jq -r --slurpfile schema schemas/v3/setup.json -f tools/validate.jq 2>&1")) == "")?
	check!("...and a rerun repeats nothing", su!("", ".data.ran | length") == "0")?
	check!("one credential is not the app", su!("client_id=e2e-id", ".data.next_step") == "strava_app")?
	check!("both move on to authorize, with the client's authorize address", su!("client_secret=e2e-secret", "[.data.next_step, (.data.authorize_url | contains(\"client_id=e2e-id\"))] | @tsv") == "authorize\ttrue")?
	check!("doctor says no timezone is set yet", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.timezone_known'")) == "false")?
	check!("the redirected address authorizes and stores the tokens", su!("'code=http://localhost/?state=&code=fakecode&scope=read,activity:read_all'", ".data.next_step") == "timezone" and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key='strava_refresh_token';")) == "mock-refresh")?
	check!("an address with no code is refused, not sent", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 'code=http://localhost/?state=&error=access_denied' 2>/dev/null")), "\"code\":\"bad_value\""))?
	check!("a zone the system does not know is refused", Str.contains(Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup timezone=Not/AZone 2>/dev/null")), "\"code\":\"bad_value\""))?
	check!("a known zone is stored and the walk moves to the activity list", su!("timezone=America/Chicago", "[.data.next_step, (.data.needs | length)] | @tsv") == "activities\t0" and Str.trim(sql!(sdb, "SELECT value FROM config WHERE key='timezone';")) == "America/Chicago")?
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
	check!("the setup payload with a proposal conforms to its schema", Str.trim(sh!("HOME='${shome}' STRIDE_FORMAT=json '${bin}' setup 2>/dev/null | jq '.data' | jq -r --slurpfile schema schemas/v3/setup.json -f tools/validate.jq 2>&1")) == "")?
	check!("one threshold HR sets all four zone bounds and the walk reaches sync", su!("threshold_hr=165", "[.data.next_step, (.data.needs | length), .data.max_hr_proposed] | @tsv") == "sync\t0\t0" and Str.trim(sql!(sdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "140,147,155,163")?
	check!("...and accepting the proposal stores the zones it showed", su!("max_hr=175", ".data.next_step") == "sync" and Str.trim(sql!(sdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "134,141,149,156")?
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
	check!("...and that payload conforms to its schema", Str.trim(sh!("jq '.data' '${shome}/sync-step.json' | jq -r --slurpfile schema schemas/v3/setup.json -f tools/validate.jq 2>&1")) == "")?
	_ = sh!("rm -rf '${shome}'")
	# the human walk from the same point: Enter at the proposal accepts it, and the
	# first sync runs to its end inside setup
	hhome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	hdb = "${hhome}/.stride/db.sqlite"
	_ = sync_stride!(bin, hhome, base, ["init"])
	_ = sql!(hdb, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('timezone','America/Chicago');")
	walked = sh!("printf '\\n' | HOME='${hhome}' STRIDE_API_BASE='${base}' STRIDE_FORMAT=human '${bin}' setup 2>'${hhome}/setup.err'")
	check!("human setup proposes zones from the activities, naming the spike it set aside", Str.contains(walked, "maximum heart rate at 175 bpm") and Str.contains(walked, "209 bpm, in one session only, is set aside as a likely strap spike") and Str.contains(walked, "threshold heart rate of 158 bpm") and Str.contains(walked, "134 / 141 / 149 / 156"))?
	check!("...stores them on Enter", Str.trim(sql!(hdb, "SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('hr_z1_max','hr_z2_max','hr_z3_max','hr_z4_max') ORDER BY key);")) == "134,141,149,156")?
	check!("...saying they are saved without repeating the bounds it just showed", Str.contains(walked, "Zones saved.") and List.len(Str.split_on(walked, "134 / 141 / 149 / 156")) == 2)?
	listings = Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${hhome}/setup.err' | grep -c '^activity list .*checked'"))
	check!("...listing the activities once in the whole walk (${listings})", listings == "1")?
	check!("...and runs the first sync to the end, everything analyzed", Str.contains(walked, "everything analyzed") and Str.trim(sql!(hdb, "SELECT COUNT(*) FROM activity_metrics;")) == "2")?
	check!("...never telling the athlete to run sync again or analyze, or to wait a vague while", !(Str.contains(walked, "sync` again")) and !(Str.contains(walked, "`stride analyze`")) and !(Str.contains(walked, "15 minutes")) and !(Str.contains(walked, "tomorrow")))?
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
	# with nothing pending, doctor gives the count and no instruction
	dr_human = sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' doctor 2>/dev/null")
	check!("doctor names no sync to run when no stream or route is pending", Str.contains(dr_human, "streams still pending: 0\n") and Str.contains(dr_human, "GPS routes still pending: 0") and !(Str.contains(dr_human, "keep draining")))?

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
	check_near!("501 power streams score ~110.8 TSS (NP200 @ derived FTP190)", sfloat(sync_strjq!(bin, home, base, ["activity", "501"], ".data.tss")), 110.8, 1.0)?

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
	check!("sync conforms to its schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?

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

	check_near!("501's metrics are restored after the drain block", sfloat(sync_strjq!(bin, home, base, ["activity", "501"], ".data.tss")), 110.8, 1.0)?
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
	tally_is_scoped!({})?
	checks_ran_at_least!(84)?
	Stdout.line!("SYNC E2E CHECKS PASS")
}

# ── stream_errors counts only STORED bodies that will not decode, and each one is
# queued for the next sync. Its own HOME: the pending count below is exact, and the
# shared fixture's queue is whatever earlier scenarios left in it.
b_stream_retry! : Ctx => Try({}, _)
b_stream_retry! = |ctx| {
	rh = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	rctx = { ..ctx, home: rh, db: "${rh}/.stride/db.sqlite" }
	_ = stride!(rctx.bin, rctx.home, ["init"])
	_ = sql!(rctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
	# no streams row for either: 971 is one sync has not fetched yet, 973 has no
	# moving time, so sync never fetches it — neither is unreadable data
	_ = sql!(rctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (971,'never fetched','Run','${ctx.d1}T07:00:00Z',1800,150);")
	_ = sql!(rctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,relative_effort) VALUES (973,'no moving time','Run','${ctx.d1}T09:00:00Z',0,10);")
	check!("an activity with no stored stream is not counted as unreadable stream data, with or without moving time", strjq!(rctx, ["analyze"], ".data.stream_errors") == "0")?
	check!("...and only the one with moving time is pending", strjq!(rctx, ["doctor"], ".data.pending_streams") == "1")?
	check!("...and doctor reports no capped streams, printing no line for them", strjq!(rctx, ["doctor"], ".data.streams_retry_capped") == "0" and !(Str.contains(stride_human!(rctx.bin, rctx.home, ["doctor"]), "would not decode after")))?
	# 972 has a stored body that will not decode
	_ = sql!(rctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (972,'stored garbage','Run','${ctx.d2}T07:00:00Z',1800,150);")
	_ = sql!(rctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (972, 'not json at all');")
	human = stride_human!(rctx.bin, rctx.home, ["analyze"])
	check!("a stored body that will not decode is reported, with the retry its line promises", Str.contains(human, "⚠ 1 had unreadable stream data — computed from summary fields, will retry next sync"))?
	check!("...and analyze queues it for the next sync at a fresh attempt count", Str.trim(sql!(rctx.db, "SELECT activity_id || ':' || attempts FROM stream_retries;")) == "972:0")?
	check!("...so doctor's pending streams counts it beside the never-fetched one", strjq!(rctx, ["doctor"], ".data.pending_streams") == "2")?
	# a body that has failed the cap's worth of fetches leaves the plain-sync queue
	_ = sql!(rctx.db, "UPDATE stream_retries SET attempts = 3 WHERE activity_id = 972;")
	check!("an id at the attempt cap is no longer pending", strjq!(rctx, ["doctor"], ".data.pending_streams") == "1")?
	# ...and doctor is where it stays visible, with the command that fetches it again
	check!("...and doctor counts it as capped, naming `stride sync --all`", strjq!(rctx, ["doctor"], ".data.streams_retry_capped") == "1" and Str.contains(stride_human!(rctx.bin, rctx.home, ["doctor"]), "streams that would not decode after 3 or more fetches: 1 — plain syncs stopped asking; `stride sync --all` fetches them again"))?
	# ...and a rescore does not re-arm it: the count stays at the cap, and analyze
	# says which command fetches it again instead of promising the next sync
	_ = sql!(rctx.db, "DELETE FROM activity_metrics WHERE activity_id = 972;")
	check!("a rescore that meets a capped body counts it as capped, not as retrying", strjq!(rctx, ["analyze"], "[.data.stream_errors, .data.stream_errors_capped] | map(tostring) | join(\"/\")") == "1/1")?
	check!("...and leaves its count at the cap, so a rescore never re-arms the reads", Str.trim(sql!(rctx.db, "SELECT attempts FROM stream_retries WHERE activity_id = 972;")) == "3")?
	_ = sql!(rctx.db, "DELETE FROM activity_metrics WHERE activity_id = 972;")
	capped_h = stride_human!(rctx.bin, rctx.home, ["analyze"])
	check!("...and its human line names `stride sync --all`, not the next sync", Str.contains(capped_h, "⚠ 1 had unreadable stream data that failed 3 or more fetches — computed from summary fields; `stride sync --all` fetches them again") and !(Str.contains(capped_h, "will retry next sync")))?
	# a stored unreadable body on an activity with no moving time is promised the
	# same fetch, so it must be in the same queue
	_ = sql!(rctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,relative_effort) VALUES (974,'garbage, no moving time','Run','${ctx.d2}T09:00:00Z',0,10);")
	_ = sql!(rctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (974, 'not json at all');")
	check!("a zero-moving-time activity's unreadable stored body is reported", strjq!(rctx, ["analyze"], ".data.stream_errors") == "1")?
	# 971 (never fetched) and 974; 972 stays out at the cap
	check!("...and queued like any other, so its next-sync promise holds", strjq!(rctx, ["doctor"], ".data.pending_streams") == "2")?
	_ = sh!("rm -rf '${rh}'")
	# ── stream_errors counts ACTIVITIES. A first analyze scores 975-977 twice: the
	# first pass gives 975 and 976 their 20-minute bests, which moves the FTP in
	# force for all three, so a second pass rescores them. One bad body is still 1.
	dh = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	dctx = { ..ctx, home: dh, db: "${dh}/.stride/db.sqlite" }
	_ = stride!(dctx.bin, dctx.home, ["init"])
	_ = sql!(dctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175');")
	ptimes = Str.join_with(List.map(int_seq(1300), |i| U64.to_str(i)), ",")
	pwatts = Str.join_with(List.map(int_seq(1300), |_| "200"), ",")
	pjson = "{\"time\":{\"data\":[${ptimes}]},\"watts\":{\"data\":[${pwatts}]}}"
	_ = sql!(dctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,device_watts,avg_watts) VALUES (975,'p1','Ride','${ctx.d1}T06:00:00Z',1300,10000,1,200),(976,'p2','Ride','${ctx.d1}T08:00:00Z',1300,10000,1,200),(977,'bad','Ride','${ctx.d2}T06:00:00Z',1300,10000,1,200);")
	_ = sql!(dctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (975, '${pjson}'), (976, '${pjson}'), (977, 'not json at all');")
	twice = strjq!(dctx, ["analyze"], "[.data.computed, .data.stream_errors] | map(tostring) | join(\"/\")")
	check!("a bad body scored in two passes is one stream error, not two (computed/errors: ${twice})", twice == "6/1")?
	_ = sh!("rm -rf '${dh}'")
	Ok({})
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
	reset_checks!({})?
	# Every driver resets the run-scoped failure log on entry and asserts it empty
	# before finishing; a driver without both leaves fixture-write errors
	# unreported.
	reset_sqlite_errors!({})
	bin = env_or!("STRIDE_BIN", "./stride")
	base = env_or!("STRIDE_API_BASE", "http://127.0.0.1:8798")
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
	check!("sync conforms to its schema with the new key", Str.trim(sh!("jq '.data' '${home}/sync.out' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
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
	check!("the skip payload conforms to the schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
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
	tally_is_scoped!({})?
	checks_ran_at_least!(31)?
	Stdout.line!("SKIPS E2E CHECKS PASS")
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
	reset_checks!({})?
	reset_sqlite_errors!({})
	bin = env_or!("STRIDE_BIN", "./stride")
	base = env_or!("STRIDE_API_BASE", "http://127.0.0.1:8792")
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
	check!("the sync payload conforms to its schema with the notes keys", Str.trim(sh!("jq '.data' '${so}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
	check!("the stored note carries the pasted text", Str.contains(sql!(db, "SELECT description FROM strength_notes WHERE activity_id = 503;"), "Dumbbell Crush Press"))?
	# the two directions of the cache policy in one run: a description is
	# written AFTER the activity, so a stored copy inside the listing's rolling
	# window re-reads every sync, while one outside it is permanent
	_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
	check!("a second run re-reads only the in-window description — the aged row is retired", sq!(".data.notes_fetched") == "1" and sq!(".data.pending_notes") == "0")?
	check!("...and stays not resumable: the re-read is maintenance, not owed work", sq!(".data.resumable") == "false")?
	# an EDIT lands: tamper the stored copy and let the re-read overwrite it —
	# the failure this guards against is a paste that never counts because the
	# first fetch cached an empty description forever
	_ = sql!(db, "UPDATE strength_notes SET description = 'stale by hand' WHERE activity_id = 504;")
	_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${so}' 2>/dev/null")
	check!("an edited description reaches the store on the next sync", Str.contains(sql!(db, "SELECT description FROM strength_notes WHERE activity_id = 504;"), "Kettlebell Swing"))?
	notes_human = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' '${bin}' sync 2>/dev/null"))
	check!("the human line names what the steady-state run fetched, in the singular", Str.contains(notes_human, "1 strength description") and !(Str.contains(notes_human, "1 strength descriptions")))?
	# --all drops the window: an edit to a description OLDER than the window
	# is reachable from the CLI, without the raw-SQL delete
	_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync --all >'${so}' 2>/dev/null")
	check!("sync --all re-reads every stored description, window or not", sq!(".data.notes_fetched") == "3")?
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
	# no sport_family on the inserts: the activities family trigger
	# canonicalizes it from sport_type on every insert (Workout is a member
	# of the WeightTraining family), so the probes land in July's coverage
	# by the same mechanism a synced row does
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
	check!("the strength payload conforms to its schema", Str.trim(sh!("jq '.data' '${sto}' 2>&1 | jq -r --slurpfile schema schemas/v3/strength.json -f tools/validate.jq 2>&1")) == "")?
	# 30 lbs/side is one 30 lb dumbbell per hand, 13.6077711 kg top; 3*8*13.6078… = 326.59 kg·reps
	check!("a per-exercise point carries the day's top set and kg-reps", stq!("[.data.exercises[] | select(.exercise == \"Dumbbell Crush Press\") | .points[0] | ((.top_kg * 1000) | round), (.kg_reps | round)] | join(\"/\")") == "13608/327")?
	check!("a drawing month reports its tonnage with its denominators", stq!("[.data.monthly[] | select(.month == \"2026-07\") | (.kg | round), (.tonnage_known | tostring), .covered, .total] | join(\"/\")") == "871/true/1/2")?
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
	check!("a withheld month still appears, kg an impossible-zero behind its flag", stq!("[.data.monthly[] | select(.month == \"2026-07\") | (.kg | round), (.tonnage_known | tostring), .covered, .total] | join(\"/\")") == "0/false/1/4")?
	sthuman = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=human '${bin}' strength 2>/dev/null"))
	check!("the human table names the gap and both capabilities in one line", Str.contains(sthuman, "3 of 5 strength sessions have no recorded sets") and Str.contains(sthuman, "paste the set breakdown into the activity description") and Str.contains(sthuman, "`stride strength import`"))?
	check!("...renders the withheld month as a stated refusal, with its legend", Str.contains(sthuman, "no tonnage is claimed"))?
	check!("...and the progression table carries the exercise by name", Str.contains(sthuman, "Dumbbell Crush Press"))?
	_ = sql!(db, "DELETE FROM activities WHERE id IN (506, 507);")
	_ = sh!("rm -rf '${home}'")
	check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
	reset_sqlite_errors!({})
	tally_is_scoped!({})?
	checks_ran_at_least!(12)?
	Stdout.line!("NOTES E2E CHECKS PASS")
}

# ── the two non-complete stop reasons ─────────────────────────────────
# Until the read limits became env-overridable, reaching `budget_reached` honestly
# cost 940 reads and `rate_limited` cost two 15-minute sleeps — so of the three
# StopReason values only `complete` was ever observed, and a transposition in BOTH
# the WindowFull and DayFull arms (`stored: counted.skipped`) passed the entire suite.
# These two runs are what catches THAT (the check-count floor
# below catches a whole branch going dead, which is a different failure).
run_stops! : () => Try({}, _)
run_stops! = || {
	reset_checks!({})?
	# same contract as every other driver — see run_skips!
	reset_sqlite_errors!({})
	bin = env_or!("STRIDE_BIN", "./stride")
	base = env_or!("STRIDE_API_BASE", "http://127.0.0.1:8797")
	rate_limited = env_or!("E2E_EXPECT_RATE_LIMIT", "") == "1"
	home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	db = "${home}/.stride/db.sqlite"

	_ = wait_ready!(base, 50)
	check!("stop-reason mock came up on ${base}", mock_up!(base))?

	_ = sync_stride!(bin, home, base, ["init"])
	_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999');")
	# list the activities WITHOUT draining streams, so the drain has a full queue.
	# STRIDE_READS_PER_WINDOW=0 is rejected by the parser (must be > 0), so sync would
	# still drain; instead seed via sync and delete the rows it stored.
	_ = sync_stride!(bin, home, base, ["sync"])
	_ = sql!(db, "DELETE FROM streams;")
	# the seeding sync's reads are in this quarter-hour; each arm below starts in a
	# fresh window, the shape its seams are sized for
	next_window!(db)

	bo = "${home}/bf.out"
	bfq! = |filter| Str.trim(sh!("jq -r '${filter}' '${bo}' 2>&1"))
	# The two arms need DIFFERENT seams, and setting both breaks the rate-limited one:
	# with the budget seam the drain stops after 502 and never reaches 501's 429, so the
	# run reports budget_reached and the 429 arm is never entered.
	#   budget: two reads a window, the list's page and one stream, so the second
	#           queued id is never requested.
	#   rate:   the real window, so the drain DOES reach 501 and meets its 429.
	#           Nothing sleeps any more, so this costs milliseconds.
	daily_cap = env_or!("E2E_EXPECT_DAILY_CAP", "") == "1"
	# THREE seams now, mutually exclusive on purpose. The daily one needs the WINDOW left
	# at its default: set both and the window fires first, the run reports
	# budget_reached, and this arm tests the stop it is not about — which is exactly the
	# trap the budget/rate pair above already documents for itself.
	envs =
		if daily_cap {
			"STRIDE_READS_PER_DAY=1"
		} else if rate_limited {
			""
		} else {
			"STRIDE_READS_PER_WINDOW=2"
		}
	run_sync_bf! = |fmt| sh!("HOME='${home}' STRIDE_FORMAT=${fmt} STRIDE_API_BASE='${base}' ${envs} '${bin}' sync >'${bo}' 2>/dev/null")
	# the next midnight UTC as this sandbox's clock reads it: no timezone is set
	# here, so the local clock is UTC and the day is named because it is not today
	midnight_local! = |_| "00:00 on ${Str.trim(sh!("date -u -v+1d +%F 2>/dev/null || date -u -d tomorrow +%F"))}"
	midnight_iso! = |_| "${Str.trim(sh!("date -u -v+1d +%F 2>/dev/null || date -u -d tomorrow +%F"))}T00:00:10Z"
	# the budget seam's window is the quarter-hour, so the run starts clear of
	# its mark, past which it would rightly read on in a fresh window
	clear_of_quarter_mark!(10)
	bf_start = str_to_i64(Str.trim(sh!("date +%s")))
	_ = run_sync_bf!("json")
	bf_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - bf_start

	if env_or!("E2E_EXPECT_LIST_429", "") == "1" {
		# A 429 on the LISTING must behave like a 429 on a stream: a success
		# envelope, not exit 1, which breaks every cron wrapper. The two damage
		# assertions matter most: prune_deleted! removes what the listing did NOT
		# re-list, so running it against a partial list deletes activities that were
		# simply never reached, and the watermark must not advance past activities
		# the run never saw.
		#
		# SEEDED first: the mock 429s EVERY list request including the setup sync,
		# so without a seed this branch runs against an empty database and `pruned
		# == 0` compares 0 to 0. `synced_at` differs from any run stamp and
		# `start_local` is inside the 30-day window, which is exactly what makes a
		# row a prune victim: remove the early return and these rows die.
		bait_day = Str.trim(sh!("date +%F"))
		_ = sql!(db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,synced_at) VALUES (7001,'prune bait a','Ride','${bait_day}T10:00:00Z',3600,20000,1),(7002,'prune bait b','Ride','${bait_day}T11:00:00Z',3600,20000,1);")
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('last_sync_epoch','1700000000');")
		before_epoch = Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='last_sync_epoch'),'none');"))
		before_acts = Str.trim(sql!(db, "SELECT count(*) FROM activities;"))
		check!("the prune-bait rows are really there, so the next checks are not 0 == 0", before_acts != "0" and before_epoch != "none")?
		st429 = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>/dev/null; echo $?"))
		check!("a 429 on the activity list exits 0, like a 429 on a stream", st429 == "0")?
		check!("...reporting list_rate_limited, naming the LIST rather than the drain", bfq!(".data.stopped") == "list_rate_limited")?
		check!("...and resumable, so a caller knows to run it again", bfq!(".data.resumable") == "true")?
		check!("...with no error field at all", bfq!(".error") == "null")?
		# THE destructive one: a partial list must not drive a prune.
		check!("...pruning nothing, because a partial list is not evidence of deletion", bfq!(".data.pruned") == "0")?
		check!("...and deleting no activities", Str.trim(sql!(db, "SELECT count(*) FROM activities;")) == before_acts)?
		# ...and the watermark must not move past what was never listed.
		check!("...leaving last_sync_epoch where it was", Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='last_sync_epoch'),'none');")) == before_epoch)?
		# a human run refused on the list waits for the next window, shortened here,
		# and asks again; refused again in the fresh window, it ends
		check!("...and the human screen blames the LIST too, not the drain", Str.contains(sh!("HOME='${home}' STRIDE_API_BASE='${base}' STRIDE_WINDOW_SECONDS=2 '${bin}' sync 2>&1"), "the read window was spent before the activity list ended"))?
		# ...but with the day's allowance spent it is the DAILY cap, not the window. The
		# drain's 429 arm asks which limit refused and the list's did not, so the
		# fifteen-minute remedy must not leak in here, on the other endpoint that
		# can 429. Counter one below the cap, so the list read itself lands exactly on it,
		# which is where a real run ends up.
		lcap_day = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${lcap_day}'),('strava_reads_today','9'),('strava_reads_daywin_mark','${I64.to_str(str_to_i64(lcap_day) * 86400)}'),('strava_reads_daywin','9');")
		# Written to `$bo` rather than only captured, because the schema check below reads
		# that file — without this it validated the PREVIOUS run's payload and the new
		# enum value was emitted and never checked: deleting "list_daily_cap_reached"
		# from sync.json left every driver green, the identical gap recorded below for
		# "list_rate_limited".
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' STRIDE_READS_PER_DAY=10 '${bin}' sync >'${bo}' 2>/dev/null")
		lcap = Str.trim(sh!("jq -r '.data.stopped' '${bo}' 2>&1"))
		# EXACT, not `contains`. "list_daily_cap_reached" CONTAINS
		# "daily_cap_reached", so a substring test passes for the folded token and
		# the separate one alike, and this check exists to tell them apart.
		check!("a 429 on the LIST reads as the LIST daily cap once the allowance is spent", lcap == "list_daily_cap_reached")?
		# RE-SEEDED before the human run, one below Strava's own day of 1,000: the
		# list's read takes it there and is refused, the run waits for the daily
		# reset (shortened here to two seconds), and the real UTC day, which the
		# shortened one cannot reset, is still spent, so the run ends on the LIST
		# daily cap and names the real midnight.
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${lcap_day}'),('strava_reads_today','999'),('strava_reads_daywin_mark','${I64.to_str(str_to_i64(lcap_day) * 86400)}'),('strava_reads_daywin','999');")
		lcap_human = sh!("HOME='${home}' STRIDE_API_BASE='${base}' STRIDE_DAY_SECONDS=2 '${bin}' sync 2>&1")
		# BOTH facts on one screen, asserted separately, because either alone is satisfied
		# by a version that dropped the other: one could name the return time and lose
		# the listing, the other keep the listing and name the window's time instead.
		check!("...and its human line names the local time the allowance returns, midnight UTC", Str.contains(lcap_human, "it returns at ${midnight_local!({})}, midnight UTC"))?
		check!("...while still saying the listing is incomplete, the fact the fold lost", Str.contains(lcap_human, "refused the activity list") and Str.contains(lcap_human, "so it is incomplete"))?
		_ = sql!(db, "DELETE FROM config WHERE key IN ('strava_reads_day','strava_reads_today','strava_reads_daywin','strava_reads_daywin_mark');")
		# Validated against its schema like the three sibling stop-reason arms, and
		# it matters most here: this is the only arm in the suite that emits
		# "list_rate_limited", a value of sync.json's `stopped` enum, and emitting
		# it at all needs a list-429 mock that only these two halves have. Without
		# this check, deleting the value from the enum passes the suite.
		check!("the list-refused payload conforms to the schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
		# PARTIAL progress, against a second mock serving a full page then refusing.
		# Everything above runs on a page-one refusal, where nothing was upserted, so
		# `synced` is 0 whether the accumulator is carried out or thrown away.
		# per_page is 100 and fetch_pages! only recurses on a FULL page, so every page
		# before the refusal is exactly 100 rows. TWO of them, refused on the third:
		# 200 is neither per_page nor any single page's count, so `synced == 200` can
		# only come from a running total.
		# its own mock instance, since the one this driver runs against refuses page one
		part_base = env_or!("E2E_LIST_PARTIAL_BASE", "")
		part_home = Str.trim(sh!("mktemp -d"))
		part_db = "${part_home}/.stride/db.sqlite"
		_ = sh!("HOME='${part_home}' '${bin}' init >/dev/null 2>&1")
		_ = sql!(part_db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_access_token','t'),('strava_refresh_token','r'),('strava_expires_at','9999999999');")
		part_sync! = |_| sh!("HOME='${part_home}' STRIDE_FORMAT=json STRIDE_API_BASE='${part_base}' '${bin}' sync >'${part_home}/out.json' 2>/dev/null")
		_ = part_sync!({})
		pq! = |q| Str.trim(sh!("jq -r '${q}' '${part_home}/out.json' 2>/dev/null"))
		check!("a list refused on page THREE still reports both pages it kept", pq!(".data.synced") == "200")?
		check!("...counted as new, not silently dropped", pq!(".data.new_activities") == "200")?
		check!("...and those rows really are in the database", Str.trim(sql!(part_db, "SELECT count(*) FROM activities;")) == "200")?
		check!("...spanning BOTH pages, so the second one was stored and not just counted", Str.trim(sql!(part_db, "SELECT count(*) FROM activities WHERE id BETWEEN 20101 AND 20200;")) == "100")?
		check!("...still reporting the list stop, and still pruning nothing", pq!(".data.stopped") == "list_rate_limited" and pq!(".data.pruned") == "0")?
		# The queue at its MAXIMUM, which is the shape Render's tail comment is written
		# about and the reason the list arm is tested before pending_streams. The consumer
		# side pins it (Render's sync_screen expect carries pending_streams: 100); the
		# PRODUCER was unpinned, and zeroing this field passed all 19 checks.
		check!("...reporting the whole listed backlog as pending, not zero", pq!(".data.pending_streams") == "200")?
		# nothing was updated on a first run, and `updated_activities` survived being
		# replaced by `synced` because no check read it
		check!("...and nothing updated, because every row was new", pq!(".data.updated_activities") == "0")?
		check!("the partial-list payload conforms to the schema too", Str.trim(sh!("jq '.data' '${part_home}/out.json' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
		# Run it AGAIN against the same mock. `synced` is what was re-listed and
		# `new_activities` is what was inserted, and on the first run both are 200 — so
		# either one hardcoded to the other passes. The second run separates them: the same
		# 200 rows come back, none of them new. (The watermark never advanced, asserted
		# above, so the request is identical.)
		_ = part_sync!({})
		check!("re-listing the same refused pages re-counts them", pq!(".data.synced") == "200")?
		check!("...while reporting none of them as new, which is what splits synced from new", pq!(".data.new_activities") == "0")?
		check!("...and stores no duplicates", Str.trim(sql!(part_db, "SELECT count(*) FROM activities;")) == "200")?
		_ = sh!("rm -rf '${part_home}'")
	} else if env_or!("E2E_EXPECT_500", "") == "1" {
		# A drain that dies with rows already committed. Minus its
		# stored-count assertion: sync reports the queue total at the boundary, and the
		# per-id progress frame above it carries "how far did it get" at finer resolution.
		# a clean queue: the shared run above this if-chain already drained, so without
		# this the branch sees one id, dies on it immediately, and the frame never advances
		# past 0/1 — which would make the progress assertion below pass for the wrong
		# reason or not at all.
		_ = sql!(db, "DELETE FROM streams;")
		be500 = "${home}/500.err"
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>'${be500}'")
		err500 = sh!("cat '${be500}'")
		check!("a 5xx mid-drain arrives as an error envelope", bfq!(".error.code") == "strava_error")?
		check!("...and stdout carries nothing else", List.len(Str.split_on(Str.trim(sh!("cat '${bo}'")), "\n")) == 1)?
		check!("...with the partial-progress report naming how to continue", Str.contains(err500, "run `stride sync` again to continue"))?
		# the only assertion anywhere that verifies the CLAIM that message makes
		check!("...and a row really did survive the failed run", Str.trim(sql!(db, "SELECT count(*) FROM streams;")) == "1")?
		# the bar is the only carrier of "how far did it get" on the error path, so
		# deleting narrate! would otherwise pass the whole suite
		# "1/2", not merely "fetching streams" — the opening 0/total frame is emitted by a
		# DIFFERENT call, so matching the label alone passes with the per-id frame deleted.
		# That frame is the only carrier of "how far did it get" on the error path.
		check!("...and the progress frame recorded the id it retired", Str.contains(err500, "1/2"))?
	} else if daily_cap {
		# the remedy must fit the stop: the daily allowance returns at midnight UTC,
		# and the line names that moment on the athlete's clock rather than a vague
		# while, which on a spent day would have every read refused until then.
		check!("a run that spends the daily allowance says so", bfq!(".data.stopped") == "daily_cap_reached")?
		check!("...and is resumable, because the work is not finished", bfq!(".data.resumable") == "true")?
		# the EXIT CODE, actually read. This check was named for exit 0 and only looked at
		# `.error` — the one exit-code claim in this file not backed by an exit code, in
		# the branch this change added. The sibling 429 branch does it properly and this
		# now copies it.
		cap_st = Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' ${envs} '${bin}' sync >'${bo}' 2>/dev/null; echo $?"))
		check!("...at exit 0 with no error field, like every other stop reason", cap_st == "0" and bfq!(".error") == "null")?
		# THE point of the issue: two stops sharing one remedy, so the assertion has to be
		# that this one names its own time and does NOT carry the window's wording.
		# queue refilled first. The json run above spent the one allowed read on the last
		# queued id, so without this the human run finds pending_streams == 0, sync_screen
		# never consults drain_note, and the assertion below tests an empty tail rather
		# than the sentence. Written without it and it failed exactly that way.
		_ = sql!(db, "DELETE FROM streams;")
		# Strava's own day spent, as a header reporting it would leave it: a human run
		# that starts there makes no request, waits for the daily reset (shortened
		# here to two seconds), finds the day still spent, since the count belongs to
		# the real UTC day the shortened one cannot reset, and ends saying so, naming
		# the real midnight UTC. The count before it shows it asked for nothing.
		cap_today = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${cap_today}'),('strava_reads_today','1000'),('strava_reads_daywin_mark','${I64.to_str(str_to_i64(cap_today) * 86400)}'),('strava_reads_daywin','1000');")
		cap_before = str_to_i64(Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='strava_reads_today'),'0');")))
		human_cap = sh!("HOME='${home}' STRIDE_API_BASE='${base}' ${envs} STRIDE_DAY_SECONDS=2 '${bin}' sync 2>&1")
		check!("...a human run on a spent day waits once for the daily allowance", Str.contains(human_cap, "daily allowance     ") and Str.contains(human_cap, "was still spent after its reset"))?
		check!("...and a run with nothing it can do spends NOTHING finding that out", str_to_i64(Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='strava_reads_today'),'0');"))) == cap_before)?
		# ...and that payload CONFORMS. Every other stop-reason arm validates its payload
		# and this one did not — the one arm that added a value to a schemas/v3 enum. The
		# closed record annotation pins the shape at compile time (ADR 0000 section 9c), so
		# what this adds is that the `stopped` VALUE lands in the enum, which is precisely
		# what this change touched.
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' ${envs} '${bin}' sync >'${bo}' 2>/dev/null")
		check!("...and the daily-cap payload conforms to the sync schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
		check!("...naming the next midnight UTC as the time to continue", bfq!(".data.resume_at") == midnight_iso!({}))?
		check!("...and the human line names the local time the allowance returns", Str.contains(human_cap, "it returns at ${midnight_local!({})}, midnight UTC"))?
		# the run that started on a spent day asked Strava for nothing, and says so
		check!("...saying the run made no request rather than that nothing was new", Str.contains(human_cap, "nothing synced: this run made no request"))?
		# ...and no vague while anywhere, the narration included, which this capture holds too
		check!("...and never a vague while: no ~15 minutes, no tomorrow", !(Str.contains(human_cap, "15 minutes")) and !(Str.contains(human_cap, "tomorrow")))?
		# the counter is PERSISTED, which is what makes the cap mean anything across runs.
		# Both rows: a count without its day would never reset, and a day without a count
		# would pace from zero forever.
		cap_day = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
		check!("...and the read count is stored against today's UTC day", Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='strava_reads_day'),'none');")) == cap_day)?
		check!("...with a non-zero count", str_to_i64(Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='strava_reads_today'),'0');"))) > 0)?
		# ...and a STALE day resets it. That IS the reset mechanism — no scheduled
		# job, the stamp not being today is the reset — so it is asserted, not
		# described. Both day stamps backdated one day (Strava's and the paced day's,
		# one period outside a test), a run must start from zero, shown by draining
		# again rather than refusing on yesterday's total.
		#
		# Cap of THREE, load-bearing twice: at ONE, a reset count and a stale count
		# both stop after a single read, so a run ignoring the day stamp passes; at
		# TWO, the LIST read absorbs exactly the one-unit difference. At three,
		# reset spends list + 2 streams vs stale list + 1, so the fetched count
		# separates them. A DIFFERENCE would be a stronger assertion than a
		# constant, but the fixture has only two activities to drain.
		_ = sql!(db, "UPDATE config SET value = '${I64.to_str(str_to_i64(cap_day) - 1)}' WHERE key = 'strava_reads_day'; UPDATE config SET value = '${I64.to_str((str_to_i64(cap_day) - 1) * 86400)}' WHERE key = 'strava_reads_daywin_mark';")
		_ = sql!(db, "DELETE FROM streams;")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' STRIDE_READS_PER_DAY=3 '${bin}' sync >'${bo}' 2>/dev/null")
		# the COUNT, not the stamp. `save_reads_for_day!` writes the day unconditionally on
		# every read, so asserting the stamp holds whether the reset happened or not — it
		# survives the exact mutation it is named for. Same defect one line above the one
		# this arm already fixed.
		check!("a stale day stamp resets the count rather than needing a scheduled job", str_to_i64(Str.trim(sql!(db, "SELECT COALESCE((SELECT value FROM config WHERE key='strava_reads_today'),'0');"))) == 3)?
		check!("...and the run spent a FULL fresh allowance, not yesterday's remainder", bfq!(".data.streams_fetched") == "2")?
		# ...and it stopped on the DAY — the arm nothing else in this driver reaches.
		# Every other daily-cap assertion exercises the PRE-FLIGHT refusal (the seeding
		# sync leaves the counter at 3, so capped runs are refused before the first
		# request). `DayFull` — firing on the correct path, no 429, on the run that
		# actually exhausts the allowance — was pinned by nothing: reporting
		# `BudgetReached` instead left all checks green.
		check!("...and stopped on the DAILY cap, the one arm no 429 produces", bfq!(".data.stopped") == "daily_cap_reached")?
		# The count assertion above has the shape its own comment warns about, one
		# field over: a run that IGNORED the stamp also ends at the cap, because it stops
		# when it gets there. `streams_fetched == 2` is what discriminates, and this pins
		# the reason it stopped. Three assertions, three different failure modes.
	} else if env_or!("E2E_EXPECT_401", "") == "1" {
		# The refresh arm recurses on the SAME id. Seed a token the mock will not hand
		# back, so get_valid_token! genuinely rotates once and the arm is entered rather
		# than short-circuiting on `fresh == token`.
		_ = sql!(db, "UPDATE config SET value='stale-access' WHERE key='strava_access_token'; UPDATE config SET value='1' WHERE key='strava_expires_at';")
		started_at = str_to_i64(Str.trim(sh!("date +%s")))
		# HARD kill-after on the invocation itself (`timeout` is not on macOS). Without
		# it an unbounded loop never returns, the elapsed check below is never evaluated,
		# and the harness HANGS instead of failing — the failure mode of a latency
		# assertion that only manifests as CI looking slow. With it the run is killed, the
		# envelope is empty, and the checks go red.
		be401 = "${home}/401.err"
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' '${bin}' sync >'${bo}' 2>'${be401}' & p=$!; (sleep 25; kill -9 $p) >/dev/null 2>&1 & w=$!; wait $p >/dev/null 2>&1; kill $w >/dev/null 2>&1")
		elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - started_at
		out401 = Str.trim(sh!("cat '${bo}'"))
		# TERMINATION is the invariant. Unbounded, this ran at ~113 requests/second with
		# no terminal state — a wall-clock check turns that into a failing assertion
		# instead of a hung job that reads as infrastructure flake.
		check!("a persistent 401 terminates instead of hammering Strava", elapsed < 20)?
		check!("...as an auth error", bfq!(".error.code") == "not_authenticated")?
		# NOT "run `stride auth`". Refreshing worked — twice, with genuinely new
		# tokens — and Strava still refused, so the credential is not the problem
		# and re-authing with the same scope will not fix it. The diagnosis must
		# reach the user rather than flatten into the dead-credential message, and
		# this pins that it names a cause rather than offering a fix that does not
		# fit.
		check!("...naming the real cause, not the wrong remedy", Str.contains(out401, "activity:read_all scope") and !(Str.contains(out401, "run `stride auth`")))?
		check!("...not as a success envelope", bfq!(".data") == "null")?
		# THE bound, in both directions. Every assertion above reads stdout, and both
		# 401 exits are flattened by the boundary into the same envelope — so stdout
		# cannot tell a bounded run from one that never refreshed (bound set to 0
		# passed every check). The stderr count discriminates and tracks max_refreshes
		# exactly. The literal 2 is `max_refreshes` in src/cli/Strava.roc, coupled across a
		# module boundary with nothing linking them — the count is in the NAME so the
		# red explains itself; without it, 0 means "no refreshes" and "no file" alike.
		refreshes_seen = str_to_i64(Str.trim(sh!("grep -c 'refreshed, continuing' '${be401}' 2>/dev/null")))
		check!("...having spent exactly the bounded number of refreshes (${I64.to_str(refreshes_seen)} == 2)", refreshes_seen == 2)?
		# the boundary reporter fires on this path; nothing asserted it, so deleting it
		# passed the whole suite
		check!("...and the partial-progress report names the run", Str.contains(sh!("cat '${be401}'"), "everything already stored is saved"))?
	} else if rate_limited {
		# 501 429s forever. 502 drains first (ORDER BY start_local DESC) and stores
		# its 404 marker, so a surviving counter reads 1 and a reset one reads 0.
		#
		# WALL CLOCK. The no-sleep behaviour is only observable as latency: a sleep
		# here passes every other driver, and a return to the ~30-minute block would
		# read as CI being slow rather than as a failing check.
		check!("a rate-limited sync returns at once instead of sleeping", bf_elapsed < 10)?
		check!("a 429 stops the run outright", bfq!(".data.stopped") == "rate_limited")?
		# A rate-limited run is a PARTIAL SUCCESS: it did real work
		# before Strava capped it, so it exits 0 while the identically-named error code
		# exits 1. Nothing else in this suite asserts sync's exit code at all — sh! and
		# stride_env! both discard it — so a regression emitting the right payload and
		# exiting 1, which is the tempting reading of "something went wrong", would pass
		# every other check green.
		check!("...as a partial success: exit 0, unlike the error code of the same name", stride_status_env!(bin, home, ["sync"], [("STRIDE_FORMAT", "json"), ("STRIDE_API_BASE", base)]) == 0)?
		check!("...counting what it stored before the 429", bfq!(".data.streams_fetched") == "1")?
		check!("...leaving the 429'd id pending", bfq!(".data.pending_streams") == "1")?
		check!("...and resumable, because waiting will help", bfq!(".data.resumable") == "true")?
		check!("the rate-limited payload conforms to the schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
		# fresh queue: the JSON run above already stored one, so without this the
		# human run drains what is left and renders an EMPTY tail instead. A human run
		# waits for the next window, shortened here to two seconds, and a fresh window
		# that refuses its first read ends the run with the time it opens. Bounded at
		# 25 seconds, so a run that waited again and again fails this arm (alarm, exit
		# 142) instead of holding the suite.
		_ = sql!(db, "DELETE FROM streams;")
		rl_rc = exit_status!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' STRIDE_WINDOW_SECONDS=2 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${bo}' 2>'${home}/rl.err'")
		check!("a refused window waited for once ends the run within its bound (exit ${rl_rc})", rl_rc == "0")?
		rl_human = Str.trim(sh!("cat '${bo}'"))
		check!("a human run waits out the refused window once", Str.contains(sh!("cat '${home}/rl.err'"), "waiting for Strava"))?
		check!("...and ends when the fresh window refuses too, naming when the next one opens", Str.contains(rl_human, "Strava refused reads in a fresh window with ") and Str.contains(rl_human, " still owed; the next window opens at "))?
		check!("...never sending the athlete away for a vague while", !(Str.contains(rl_human, "15 minutes")) and !(Str.contains(rl_human, "again")))?
		# ...and once the day's allowance is spent the drain asks for nothing more:
		# seeded ONE BELOW the cap, the list's read takes the count to it, and the
		# drain's next read is refused before it is made, a daily stop rather than a
		# window one. (A 429 that arrives with the day spent is the same stop, pinned
		# by Drain's expects: stride's own count never lets the read reach Strava.)
		cap_now = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${cap_now}'),('strava_reads_today','9'),('strava_reads_daywin_mark','${I64.to_str(str_to_i64(cap_now) * 86400)}'),('strava_reads_daywin','9');")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=json STRIDE_API_BASE='${base}' STRIDE_READS_PER_DAY=10 '${bin}' sync >'${bo}' 2>/dev/null")
		check!("...and with the allowance spent the drain stops on the DAILY cap before its next read", bfq!(".data.stopped") == "daily_cap_reached")?
		# ...and a human run one below Strava's own day: the list's read spends it,
		# the run waits once for the reset (two seconds here) and, the real day still
		# spent, names its midnight
		_ = sql!(db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${cap_now}'),('strava_reads_today','999'),('strava_reads_daywin_mark','${I64.to_str(str_to_i64(cap_now) * 86400)}'),('strava_reads_daywin','999');")
		check!("...so the human line names the local time the allowance returns, midnight UTC", Str.contains(sh!("HOME='${home}' STRIDE_API_BASE='${base}' STRIDE_DAY_SECONDS=2 '${bin}' sync 2>/dev/null"), "it returns at ${midnight_local!({})}, midnight UTC"))?
	} else {
		# one read, two ids queued: stores the first, stops on the budget with one left
		check!("filling the 15-minute read window stops the run", bfq!(".data.stopped") == "budget_reached")?
		check!("...having stored exactly the one read it spent", bfq!(".data.streams_fetched") == "1")?
		check!("...with the untouched id still pending", bfq!(".data.pending_streams") == "1")?
		check!("...and resumable, because work remains", bfq!(".data.resumable") == "true")?

		# THE convergence proof, and the reason `backfill` could be deleted: a
		# first run that stops on the read budget is not a dead end. Run it again and it
		# finishes, with no flag, no second command, and nothing for the user to know.
		# Without this, every other check here is satisfied by a sync that stops forever.
		# ...once the window has turned over: inside the same window the counted read
		# refuses the rerun before it asks for anything. Started clear of the next
		# mark, past which the rerun's last read would find a window with room and
		# the run would end complete rather than on the budget.
		next_window!(db)
		clear_of_quarter_mark!(10)
		_ = run_sync_bf!("json")
		check!("running it again converges — nothing left pending", bfq!(".data.pending_streams") == "0")?
		# it still reports `budget_reached` — it DID stop on the budget, and the queue
		# happened to empty on that same read. This is the case that proves `resumable`
		# must be measured (pending > 0) rather than derived from `stopped`: derived, this
		# run would claim work remains and the caller would loop forever on an empty queue.
		check!("...still reporting the budget stop, honestly", bfq!(".data.stopped") == "budget_reached")?
		check!("...yet NOT resumable, because nothing is left", bfq!(".data.resumable") == "false")?
		check!("...having stored the id the first run could not reach", bfq!(".data.streams_fetched") == "1")?
		check!("the budget-stopped payload conforms to the schema", Str.trim(sh!("jq '.data' '${bo}' 2>&1 | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
		# fresh queue, same reason as the rate-limited branch above. A human run with
		# the window full WAITS for the next one, shortened here to five seconds, and
		# finishes the queue in the same command. Started just past a mark of that
		# window, so the list's read and the first stream's both land in one window:
		# two reads that straddled a mark would each find a window with room, and the
		# run would finish without the wait under test.
		_ = sql!(db, "DELETE FROM streams;")
		_ = sh!("perl -MTime::HiRes=time,sleep -e '$w = 5; $t = time; sleep($w - ($t - $w * int($t / $w)) + 0.1)'")
		_ = sh!("HOME='${home}' STRIDE_FORMAT=human STRIDE_API_BASE='${base}' ${envs} STRIDE_WINDOW_SECONDS=5 '${bin}' sync >'${bo}' 2>'${home}/bf.err'")
		def_human = Str.trim(sh!("cat '${bo}'"))
		def_err = sh!("cat '${home}/bf.err'")
		check!("a human run waits for the next window instead of stopping", Str.contains(def_err, "waiting for Strava") and Str.contains(def_err, "next batch started at"))?
		check!("...and finishes the queue in the same command", Str.contains(def_human, "streams for 2") and Str.trim(sh!("HOME='${home}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.pending_streams'")) == "0")?
		check!("...never telling the athlete to run it again", !(Str.contains(def_human, "again")) and !(Str.contains(def_human, "15 minutes")))?
	}

	_ = sh!("rm -rf '${home}'")
	check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
	reset_sqlite_errors!({})
	# Per MODE. run_stops! has three branches of very different size, and a single floor
	# has to be the smallest of them — which makes it loosest where the branch is biggest.
	# At a shared floor of 8 the budget branch could lose a third of its checks unseen.
	tally_is_scoped!({})?
	checks_ran_at_least!(
		if env_or!("E2E_EXPECT_LIST_429", "") == "1" {
			# its own floor: this branch returns before the shared drain assertions, so
			# the default arm's count would never be reachable here
			28
		} else if env_or!("E2E_EXPECT_DAILY_CAP", "") == "1" {
			# its own floor, and TIGHT: a floor below the arm's own count lets a check be
			# deleted unseen — the slack this floor's own doctrine forbids.
			19
		} else if env_or!("E2E_EXPECT_500", "") == "1" {
			9
		} else if env_or!("E2E_EXPECT_401", "") == "1" {
			10
		} else if rate_limited {
			17
		} else {
			16
		},
	)?
	Stdout.line!("STOP-REASON E2E CHECKS PASS")
}

# ── pace mode (ADR 0021): the waiting first sync, against mocks that send
# Strava's read-limit headers. STRIDE_API_BASE is a mock whose read window is two
# seconds long (E2E_WINDOW_SECONDS=2), matched by STRIDE_WINDOW_SECONDS=2 so the
# waits take seconds; E2E_HEADER_BASE is one whose headers report ninety reads
# another app already spent; E2E_PLAIN_BASE is the main mock, which sends none;
# E2E_STRENGTH_BASE lists three strength Workouts with descriptions;
# E2E_HIGH_LIMIT_BASE reports a limit of 300,3000 and E2E_LOW_LIMIT_BASE one of
# 100,10; E2E_SLOW_BASE is the main mock's fixture, every read answered 1.1
# seconds late; E2E_DAY_429_BASE reports a limit of 100,10 and 429s one stream
# read with the day spent; E2E_SLOW_LIST_BASE 429s every list read, 1.1
# seconds late.
run_pace! : () => Try({}, _)
run_pace! = || {
	reset_checks!({})?
	reset_sqlite_errors!({})
	bin = env_or!("STRIDE_BIN", "./stride")
	base = env_or!("STRIDE_API_BASE", "http://127.0.0.1:8806")
	hbase = env_or!("E2E_HEADER_BASE", "")
	pbase = env_or!("E2E_PLAIN_BASE", "")
	sbase = env_or!("E2E_STRENGTH_BASE", "")
	hibase = env_or!("E2E_HIGH_LIMIT_BASE", "")
	lobase = env_or!("E2E_LOW_LIMIT_BASE", "")
	slowbase = env_or!("E2E_SLOW_BASE", "")
	day429base = env_or!("E2E_DAY_429_BASE", "")
	slowlistbase = env_or!("E2E_SLOW_LIST_BASE", "")
	_ = wait_ready!(base, 50)
	check!("the two-second-window mock came up on ${base}", mock_up!(base))?
	_ = wait_ready!(hbase, 50)
	check!("the header mock came up on ${hbase}", mock_up!(hbase))?
	# a home with a token and zones, and six activities beyond the mock's two,
	# each answered 404 for its streams and route, so a first sync owes sixteen
	# reads
	token_rows = "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','mock-access'),('strava_refresh_token','mock-refresh'),('strava_expires_at','9999999999'),('hr_z1_max','123'),('hr_z2_max','153'),('hr_z3_max','168'),('hr_z4_max','183');"
	seeded! = |_| {
		h = Str.trim(sh!("mktemp -d"))
		_ = sh!("HOME='${h}' '${bin}' init >/dev/null 2>&1")
		_ = sql!("${h}/.stride/db.sqlite", "${token_rows} INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) WITH RECURSIVE seq(x) AS (SELECT 901 UNION ALL SELECT x+1 FROM seq WHERE x<906) SELECT x,'seed','Ride','2026-08-01T10:00:00Z',3600,1000.0,0.0,NULL FROM seq;")
		h
	}
	owed! = |h| Str.trim(sh!("HOME='${h}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.pending_streams + .data.pending_routes'"))
	scored! = |h| Str.trim(sql!("${h}/.stride/db.sqlite", "SELECT (SELECT COUNT(*) FROM activity_metrics) || '/' || (SELECT COUNT(*) FROM activities);"))
	seams = "STRIDE_WINDOW_SECONDS=2 STRIDE_READS_PER_WINDOW=4"

	# ── a first sync across several windows, waiting, to the end
	w = seeded!({})
	w_start = str_to_i64(Str.trim(sh!("date +%s")))
	w_rc = exit_status!("HOME='${w}' STRIDE_API_BASE='${base}' ${seams} '${bin}' sync >'${w}/out' 2>'${w}/err'")
	w_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - w_start
	w_out = Str.trim(sh!("cat '${w}/out'"))
	w_err = sh!("cat '${w}/err'")
	check!("a first sync owing several windows runs to its end in one command (exit ${w_rc})", w_rc == "0" and owed!(w) == "0")?
	check!("...waiting for the windows rather than stopping (${I64.to_str(w_elapsed)} s)", Str.contains(w_err, "waiting for Strava  ") and Str.contains(w_err, "next batch started at ") and w_elapsed >= 2)?
	check!("...and ends with everything analyzed, with no analyze call", Str.contains(w_out, "; everything analyzed") and scored!(w) == "8/8")?
	check!("...its summary line followed by the form verdict", Str.contains(w_out, "\n→ today: form "))?
	# the list first, scored at once, then the streams: summary-level load is there
	# from the first window on
	order = Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${w}/err' | grep -n -m1 -e '^scoring ' | cut -d: -f1; LC_ALL=C tr '\\r' '\\n' < '${w}/err' | grep -n -m1 -e '^streams ' | cut -d: -f1"))
	order_lines = Str.split_on(order, "\n")
	check!("...listing and scoring every activity before its first stream (lines ${Str.join_with(order_lines, " and ")})", List.len(order_lines) == 2 and str_to_i64(List.first(order_lines).ok_or("0")) > 0 and str_to_i64(List.first(order_lines).ok_or("0")) < str_to_i64(List.last(order_lines).ok_or("0")))?
	check!("...every step on one line, its label in the column", Str.contains(w_err, "activity list       2 checked, 2 new") and Str.contains(w_err, "streams             [") and Str.contains(w_err, "routes              ["))?
	check!("...and no rate-limit explanation in the narration", !(Str.contains(w_err, "15-minute")) and !(Str.contains(w_err, "several runs")) and !(Str.contains(w_err, "read budget")))?
	# the line the wait leaves behind is its own result, with nothing of the
	# longer frame it was drawn over showing past it. Read as a terminal shows it:
	# a `\r` returns to the line's start and the next text overwrites only its own
	# width, so each line is replayed segment by segment over what was there.
	leftover = Str.trim(sh!("LC_ALL=C awk '{ n = split($0, seg, \"\\r\"); shown = \"\"; for (i = 1; i <= n; i++) shown = seg[i] substr(shown, length(seg[i]) + 1); print shown }' '${w}/err' | grep 'next batch started at' | grep -c ' left'"))
	check!("...each wait ending on its result alone, no tail of the countdown left beside it (${leftover})", leftover == "0")?
	_ = sh!("rm -rf '${w}'")

	# ── Ctrl-C while it waits, then a rerun that resumes where it stopped. Job
	# control on, so the background run receives SIGINT as a terminal's Ctrl-C
	# would send it.
	k = seeded!({})
	# the mock's two-second window still counts the last arm's reads, and its
	# header would rightly fill this run's window at its first read; the next one
	# is clear
	_ = sh!("sleep 2.1")
	k_rc = Str.trim(sh!("set -m; HOME='${k}' STRIDE_API_BASE='${base}' STRIDE_WINDOW_SECONDS=4 STRIDE_READS_PER_WINDOW=4 '${bin}' sync >'${k}/out' 2>'${k}/err' & p=$!; i=0; while [ $i -lt 100 ] && ! grep -q 'waiting for Strava' '${k}/err' 2>/dev/null; do sleep 0.1; i=$((i+1)); done; kill -INT $p; wait $p; echo $?"))
	k_err = sh!("cat '${k}/err'")
	k_kept = Str.trim(sql!("${k}/.stride/db.sqlite", "SELECT COUNT(*) FROM streams;"))
	check!("Ctrl-C stops a waiting sync with the interrupted status (${k_rc})", k_rc == "130")?
	check!("...saying what it kept and how it resumes", Str.contains(k_err, "stopped — every fetch so far is stored, and the next `stride sync` resumes from there"))?
	check!("...having stored the window it finished (${k_kept} streams)", str_to_i64(k_kept) > 0 and owed!(k) != "0")?
	_ = sh!("HOME='${k}' STRIDE_API_BASE='${base}' ${seams} '${bin}' sync >/dev/null 2>&1")
	check!("...and the rerun finishes what the stopped run left", owed!(k) == "0" and scored!(k) == "8/8")?
	_ = sh!("rm -rf '${k}'")

	# ── the headers set the pace: ninety reads another app spent leave this run
	# five of its ninety-five, so it stops after the list and four fetches although
	# its own count is far below the window
	hd = seeded!({})
	hd_start = str_to_i64(Str.trim(sh!("date +%s")))
	_ = sh!("HOME='${hd}' STRIDE_FORMAT=json STRIDE_API_BASE='${hbase}' '${bin}' sync >'${hd}/out' 2>/dev/null")
	hd_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - hd_start
	hq! = |q| Str.trim(sh!("jq -r '${q}' '${hd}/out'"))
	# the header mock lists a maximum heart rate the decoder cannot read, null on one
	# activity and a string on the other: the page still lands, without it
	check!("a page whose max_heartrate is null or a string still lands, the value absent", Str.trim(sql!("${hd}/.stride/db.sqlite", "SELECT COUNT(*) || '/' || COUNT(max_hr) FROM activities WHERE id IN (501, 502);")) == "2/0")?
	check!("...and the header's usage stops the run where its own count would not", hq!(".data.stopped") == "budget_reached" and hq!(".data | .streams_fetched + .streams_skipped + .routes_fetched + .routes_skipped") == "4")?
	# the list's header reported 501 reads in the day, and the run spent four more
	check!("...and the day's stored count rises to what the list's header reported", Str.trim(sql!("${hd}/.stride/db.sqlite", "SELECT value FROM config WHERE key='strava_reads_today';")) == "505")?
	check!("...a --json run that never waits (${I64.to_str(hd_elapsed)} s)", hd_elapsed < 5)?
	check!("...naming the next window's opening instead", hq!(".data.resume_at | test(\"T[0-9]{2}:(00|15|30|45):10Z$\")") == "true" and hq!(".data.resumable") == "true")?
	check!("...in a payload that conforms to its schema", Str.trim(sh!("jq '.data' '${hd}/out' | jq -r --slurpfile schema schemas/v3/sync.json -f tools/validate.jq 2>&1")) == "")?
	_ = sh!("rm -rf '${hd}'")

	# ── with no headers, the engine's own count paces alone: the list and three
	# fetches fill a window of four. The window is the quarter-hour, so the run
	# starts clear of its mark, which would rightly open a fresh one.
	pl = seeded!({})
	clear_of_quarter_mark!(10)
	_ = sh!("HOME='${pl}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' STRIDE_READS_PER_WINDOW=4 '${bin}' sync >'${pl}/out' 2>/dev/null")
	pq! = |q| Str.trim(sh!("jq -r '${q}' '${pl}/out'"))
	check!("with no rate-limit headers the own count paces the run", pq!(".data.stopped") == "budget_reached" and pq!(".data | .streams_fetched + .streams_skipped + .routes_fetched + .routes_skipped") == "3")?
	_ = sh!("rm -rf '${pl}'")

	# ── `sync --all` re-reads every strength description, and a queue that keeps
	# the ids it re-reads must still let the queues after it run: each id is asked
	# for once a run. Against the strength mock (three Workouts), a window of three
	# and a day of forty, so a run that kept re-reading would end on the day with
	# the route still owed.
	sa = seeded!({})
	_ = sql!("${sa}/.stride/db.sqlite", "DELETE FROM activities WHERE id BETWEEN 901 AND 906;")
	_ = sh!("HOME='${sa}' STRIDE_API_BASE='${sbase}' STRIDE_WINDOW_SECONDS=2 STRIDE_READS_PER_WINDOW=3 '${bin}' sync >/dev/null 2>&1")
	_ = sql!("${sa}/.stride/db.sqlite", "DELETE FROM routes WHERE activity_id = 501;")
	_ = sh!("HOME='${sa}' STRIDE_API_BASE='${sbase}' STRIDE_WINDOW_SECONDS=2 STRIDE_READS_PER_WINDOW=3 STRIDE_READS_PER_DAY=40 '${bin}' sync --all >'${sa}/out' 2>'${sa}/err'")
	sa_out = Str.trim(sh!("cat '${sa}/out'"))
	sa_waits = str_to_i64(Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${sa}/err' | grep -c 'next batch started at'")))
	check!("sync --all reaches the route after re-reading every description", Str.trim(sh!("HOME='${sa}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.pending_routes'")) == "0" and !(Str.contains(sa_out, "allowance is used up")))?
	check!("...counting each description once (${sa_out})", Str.contains(sa_out, "3 strength descriptions"))?
	check!("...in the windows its six reads need, not one per re-read (${I64.to_str(sa_waits)} waits)", sa_waits <= 2)?
	_ = sh!("rm -rf '${sa}'")

	# ── the counts outlive the run: three --json runs back to back in one window
	# of four spend four reads between them, not four each. The window is the
	# quarter-hour, so the runs start clear of its mark, which would rightly open
	# a fresh one.
	bb = seeded!({})
	bb_run! = |_| sh!("HOME='${bb}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' STRIDE_READS_PER_WINDOW=4 '${bin}' sync >'${bb}/out' 2>/dev/null")
	clear_of_quarter_mark!(10)
	_ = bb_run!({})
	_ = bb_run!({})
	_ = bb_run!({})
	bb_spent = Str.trim(sql!("${bb}/.stride/db.sqlite", "SELECT value FROM config WHERE key = 'strava_reads_today';"))
	check!("back-to-back runs in one window spend that window once between them (${bb_spent} reads)", bb_spent == "4")?
	check!("...the later ones asking for nothing and naming when the next window opens", Str.trim(sh!("jq -r '[.data.stopped, .data.synced, (.data.resume_at != \"\")] | @tsv' '${bb}/out'")) == "list_rate_limited\t0\ttrue")?
	_ = sh!("rm -rf '${bb}'")

	# ── a shortened window shortens the wait and never the count: with
	# STRIDE_WINDOW_SECONDS=1 a run still stops at Strava's quarter-hour limit,
	# and a run a second later, in a fresh short window, asks for nothing. The
	# first run is given 120 seconds, past the harness's default command
	# deadline, which a loaded machine can spend on 95 reads, and the second,
	# which reads nothing, that default. Both must land in one quarter-hour, so
	# the arm starts further from the next mark than the two deadlines together,
	# and no pair of runs the deadlines let finish can cross one.
	qc_secs = 120
	clear_of_quarter_mark!(qc_secs + Cmd.default_timeout_ms // 1000 + 10)
	qc = seeded!({})
	_ = sql!("${qc}/.stride/db.sqlite", "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) WITH RECURSIVE seq(x) AS (SELECT 907 UNION ALL SELECT x+1 FROM seq WHERE x<1006) SELECT x,'seed','Ride','2026-08-01T10:00:00Z',3600,1000.0,0.0,NULL FROM seq;")
	qc_sync = "HOME='${qc}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' STRIDE_WINDOW_SECONDS=1 '${bin}' sync >'${qc}/out' 2>/dev/null"
	qc_rc = exit_status_within!(qc_sync, qc_secs)
	_ = sh!("sleep 1.2")
	qc_rc2 = exit_status!(qc_sync)
	qc_spent = Str.trim(sql!("${qc}/.stride/db.sqlite", "SELECT value FROM config WHERE key = 'strava_reads_today';"))
	check!("a one-second window still stops at Strava's quarter-hour limit across runs (exit ${qc_rc} then ${qc_rc2}, ${qc_spent} reads)", qc_rc == "0" and qc_rc2 == "0" and qc_spent == "95")?
	check!("...naming the quarter-hour's next mark, not the short window's", Str.trim(sh!("jq -r '.data.resume_at | test(\"T[0-9]{2}:(00|15|30|45):10Z$\")' '${qc}/out'")) == "true")?
	check!("...with no limit header ever seen, the documented caps, none stored", Str.trim(sql!("${qc}/.stride/db.sqlite", "SELECT COUNT(*) FROM config WHERE key LIKE 'strava_limit_%';")) == "0")?
	_ = sh!("rm -rf '${qc}'")

	# ── the limit Strava reports sets the caps, less a margin: a reported 300 a
	# quarter-hour is a cap of 285, where the documented 100 is one of 95. The
	# home's 148 activities, and those the list brings, owe a stream and a route
	# each, and the list's read besides, more than the cap, so the run stops on
	# it, and its count pins the cap exactly: one held anywhere else, the
	# documented 95 among them, stops at another count or completes. Each read
	# of the header mock costs it a shell, so on a loaded machine the run can
	# outlast the harness's default command deadline; it is given 120 seconds,
	# and a run still cut short names the deadline in its exit. A mark would
	# rightly open a fresh quarter-hour mid-run, so the run starts further from
	# the next one than its deadline.
	hi = seeded!({})
	_ = sql!("${hi}/.stride/db.sqlite", "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,synced_at) WITH RECURSIVE seq(x) AS (SELECT 907 UNION ALL SELECT x+1 FROM seq WHERE x<1048) SELECT x,'seed','Ride','2026-08-01T10:00:00Z',3600,1000.0,0.0,NULL FROM seq;")
	hi_q! = |q| Str.trim(sql!("${hi}/.stride/db.sqlite", q))
	check!("the high-limit home holds 148 activities before its sync", hi_q!("SELECT COUNT(*) FROM activities;") == "148")?
	hi_secs = 120
	clear_of_quarter_mark!(hi_secs + 10)
	hi_rc = exit_status_within!("HOME='${hi}' STRIDE_FORMAT=json STRIDE_API_BASE='${hibase}' '${bin}' sync >'${hi}/out' 2>/dev/null", hi_secs)
	hi_count! = |key| hi_q!("SELECT COALESCE((SELECT value FROM config WHERE key = '${key}'), 'none');")
	hi_out! = |q| Str.trim(sh!("jq -r '${q}' '${hi}/out'"))
	check!("a reported limit of 300 a quarter-hour paces one run to its cap of 285, past 95 (exit ${hi_rc}, ${hi_count!("strava_reads_quarter")} this quarter-hour, ${hi_count!("strava_reads_today")} today)", hi_rc == "0" and hi_out!(".data.stopped") == "budget_reached" and hi_out!(".data.pending_streams + .data.pending_routes > 0") == "true" and hi_count!("strava_reads_quarter") == "285" and hi_count!("strava_reads_today") == "285")?
	check!("...and the limit it reported is kept for the next run's first read", hi_q!("SELECT group_concat(value, ',') FROM (SELECT value FROM config WHERE key IN ('strava_limit_window', 'strava_limit_day') ORDER BY key DESC);") == "300,3000")?
	# ...for the app it was reported to: authorized with another app, the same
	# home paces by the documented caps again, stopping on a quarter-hour of 95
	# where the kept 300 would have let it run on. Read from the quarter-hour's
	# own count, the one the cap governs: a run that crosses a mark reads up to
	# 94 before it and 95 after, so the day's count is 95 only for a run clear of
	# a mark. The same activities owe more reads than those 189, so the run
	# stops on the cap wherever the mark falls.
	_ = sql!("${hi}/.stride/db.sqlite", "UPDATE config SET value = 'another-app' WHERE key = 'strava_client_id'; DELETE FROM config WHERE key LIKE 'strava_reads_%'; DELETE FROM streams; DELETE FROM routes;")
	ia_rc = exit_status_within!("HOME='${hi}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >'${hi}/out' 2>/dev/null", 120)
	check!("...and another app's run does not inherit it (exit ${ia_rc}, ${hi_count!("strava_reads_quarter")} this quarter-hour, ${hi_count!("strava_reads_today")} today)", ia_rc == "0" and hi_out!(".data.stopped") == "budget_reached" and hi_count!("strava_reads_quarter") == "95")?
	_ = sh!("rm -rf '${hi}'")

	# ── a damaged count row is read in the direction that cannot pass a limit,
	# and rewritten so it refuses no longer than its period: a quarter-hour mark
	# that is no mark keeps its count as this quarter-hour's, so a count at the
	# cap still refuses the run's first read, and the mark is rewritten with the
	# current one. Started clear of a quarter-hour mark, past which the count
	# would rightly read as the last quarter-hour's and the read would go.
	rp = seeded!({})
	_ = sql!("${rp}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_reads_quarter_mark', 'garbage'), ('strava_reads_quarter', '95');")
	clear_of_quarter_mark!(10)
	_ = sh!("HOME='${rp}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >'${rp}/out' 2>/dev/null")
	check!("a damaged quarter-hour mark keeps its count, refusing the read, and is rewritten with the current mark", Str.trim(sh!("jq -r '.data.stopped' '${rp}/out'")) == "list_rate_limited" and Str.trim(sql!("${rp}/.stride/db.sqlite", "SELECT COALESCE((SELECT value FROM config WHERE key = 'strava_reads_today'), '0') || '/' || (SELECT value GLOB '[1-9]*' AND CAST(value AS INTEGER) % 900 = 0 FROM config WHERE key = 'strava_reads_quarter_mark');")) == "0/1")?
	# ...and written back even by a run that makes no read, here one that starts
	# on a spent day
	_ = sql!("${rp}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_reads_quarter_mark', 'garbage'), ('strava_reads_quarter', '95'), ('strava_reads_today', '1000');")
	_ = sh!("HOME='${rp}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >/dev/null 2>&1")
	check!("...rewritten by a run that reads nothing", Str.trim(sql!("${rp}/.stride/db.sqlite", "SELECT (SELECT value FROM config WHERE key = 'strava_reads_today') || '/' || (SELECT value GLOB '[1-9]*' AND CAST(value AS INTEGER) % 900 = 0 FROM config WHERE key = 'strava_reads_quarter_mark');")) == "1000/1")?
	_ = sh!("rm -rf '${rp}'")

	# ── a reported day of 10 stops a run at its cap of 5, the list's read included
	lo = seeded!({})
	_ = sh!("HOME='${lo}' STRIDE_FORMAT=json STRIDE_API_BASE='${lobase}' '${bin}' sync >'${lo}/out' 2>/dev/null")
	lo_spent = Str.trim(sql!("${lo}/.stride/db.sqlite", "SELECT value FROM config WHERE key = 'strava_reads_today';"))
	check!("a reported day of 10 stops the run at 5 reads, not 1,000 (${lo_spent})", lo_spent == "5" and Str.trim(sh!("jq -r '.data.stopped' '${lo}/out'")) == "daily_cap_reached")?
	check!("...a --json run naming the day's return just past midnight UTC", Str.trim(sh!("jq -r '.data.resume_at | endswith(\"T00:00:10Z\")' '${lo}/out'")) == "true")?
	_ = sh!("rm -rf '${lo}'")

	# ── a human first sync waits through the daily reset as through a window: a
	# test day of three seconds allowing six reads, so seventeen reads span three
	# days, and the run ends with everything fetched and analyzed. Its waits are
	# for two test days at most, so it is bounded at 25 seconds: a run that waits
	# for anything longer fails this check (alarm, exit 142) inside the harness's
	# own command deadline, which would leave no exit status to report.
	dw = seeded!({})
	dw_start = str_to_i64(Str.trim(sh!("date +%s")))
	dw_rc = exit_status!("HOME='${dw}' STRIDE_API_BASE='${pbase}' STRIDE_DAY_SECONDS=3 STRIDE_READS_PER_DAY=6 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${dw}/out' 2>'${dw}/err'")
	dw_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - dw_start
	dw_err = sh!("cat '${dw}/err'")
	check!("a human sync spanning daily resets runs to its end in one command (exit ${dw_rc}, ${I64.to_str(dw_elapsed)} s)", dw_rc == "0" and owed!(dw) == "0" and scored!(dw) == "8/8" and Str.contains(Str.trim(sh!("cat '${dw}/out'")), "; everything analyzed"))?
	check!("...waiting for the daily allowance on the same line a window's wait takes", Str.contains(dw_err, "daily allowance     ") and Str.contains(dw_err, " left") and Str.contains(dw_err, "returned "))?
	_ = sh!("rm -rf '${dw}'")

	# ── a day that ends while the read that filled it is in flight: a mock
	# answering every read 1.1 seconds late, against a test day of one second
	# allowing one read, so each day's one read outlives it. Every wait is for
	# the day that read was counted in, which has already ended, and none for
	# the read window, whose next mark is a quarter-hour away. Bounded at 25
	# seconds, so a run that waits for that mark fails here (alarm, exit 142),
	# or names that wait if the mark is near.
	_ = wait_ready!(slowbase, 50)
	check!("the slow mock came up on ${slowbase}", mock_up!(slowbase))?
	sd = Str.trim(sh!("mktemp -d"))
	_ = sh!("HOME='${sd}' '${bin}' init >/dev/null 2>&1")
	_ = sql!("${sd}/.stride/db.sqlite", token_rows)
	sd_rc = exit_status!("HOME='${sd}' STRIDE_API_BASE='${slowbase}' STRIDE_DAY_SECONDS=1 STRIDE_READS_PER_DAY=1 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${sd}/out' 2>'${sd}/err'")
	sd_err = sh!("cat '${sd}/err'")
	check!("a day ending while its read is in flight is waited for as that day, to the end of the run (exit ${sd_rc})", sd_rc == "0" and owed!(sd) == "0" and scored!(sd) == "2/2" and Str.contains(sd_err, "daily allowance     returned "))?
	check!("...never as the read window's next mark", !(Str.contains(sd_err, "waiting for Strava")))?
	_ = sh!("rm -rf '${sd}'")

	# ── a 429 whose header reports the day spent waits for the day: a mock
	# reporting a day of 10, so a cap of 5, and another app's two reads on each
	# per-activity read, so its second stream read is a 429 counting the day's
	# fifth. Real periods, so the wait is for midnight UTC; the run is ended by
	# a 4-second alarm once its first frame has named that wait, or ends on its
	# own when midnight falls inside that alarm and the day is still spent.
	_ = wait_ready!(day429base, 50)
	check!("the day-spending 429 mock came up on ${day429base}", mock_up!(day429base))?
	dq = Str.trim(sh!("mktemp -d"))
	_ = sh!("HOME='${dq}' '${bin}' init >/dev/null 2>&1")
	_ = sql!("${dq}/.stride/db.sqlite", token_rows)
	dq_rc = exit_status!("HOME='${dq}' STRIDE_API_BASE='${day429base}' perl -e 'alarm 4; exec @ARGV' '${bin}' sync >'${dq}/out' 2>'${dq}/err'")
	dq_err = sh!("cat '${dq}/err'")
	check!("a 429 reporting the day spent waits for the daily allowance (exit ${dq_rc})", (dq_rc == "0" or Str.starts_with(dq_rc, "142:")) and Str.contains(dq_err, "daily allowance     ") and Str.contains(dq_err, " left"))?
	check!("...never for the read window", !(Str.contains(dq_err, "waiting for Strava")))?
	_ = sh!("rm -rf '${dq}'")

	# ── a refused list waits for the period the refusal was counted in: a mock
	# answering every list read 1.1 seconds late with a 429, against a test day
	# of one second allowing one read, so the day the refused read spent ends
	# while it is in flight. The wait is for that day, which has already ended,
	# and the run ends when the list is refused again; bounded at 25 seconds,
	# so a run that waits for the read window's next mark fails here or names
	# that wait.
	_ = wait_ready!(slowlistbase, 50)
	check!("the slow list-refusing mock came up on ${slowlistbase}", mock_up!(slowlistbase))?
	sl = seeded!({})
	sl_rc = exit_status!("HOME='${sl}' STRIDE_API_BASE='${slowlistbase}' STRIDE_DAY_SECONDS=1 STRIDE_READS_PER_DAY=1 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${sl}/out' 2>'${sl}/err'")
	sl_err = sh!("cat '${sl}/err'")
	check!("a list refused on a day ending in flight waits for that day, and the run ends (exit ${sl_rc})", sl_rc == "0" and Str.contains(sl_err, "daily allowance     returned "))?
	check!("...naming the day it was counted in as the limit that refused it", Str.contains(sh!("cat '${sl}/out'"), "Strava refused the activity list with today's read allowance used up"))?
	check!("...never for the read window", !(Str.contains(sl_err, "waiting for Strava")))?
	_ = sh!("rm -rf '${sl}'")

	# ── ...and a day that is still spent once its reset has passed (here Strava
	# reporting the day's reads spent, as another app on the token would) ends the
	# run naming that, rather than waiting day after day. Bounded at 25 seconds,
	# so a run that waited again after each two-second day fails this check
	# (alarm, exit 142) instead of holding the suite.
	gd = seeded!({})
	gd_start = str_to_i64(Str.trim(sh!("date +%s")))
	gd_rc = exit_status!("HOME='${gd}' STRIDE_API_BASE='${lobase}' STRIDE_DAY_SECONDS=2 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${gd}/out' 2>/dev/null")
	gd_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - gd_start
	check!("a day still spent after its reset ends the run after one wait (exit ${gd_rc}, ${I64.to_str(gd_elapsed)} s)", gd_rc == "0" and Str.contains(Str.trim(sh!("cat '${gd}/out'")), "was still spent after its reset, so another app on this token may be using it") and gd_elapsed < 20)?
	_ = sh!("rm -rf '${gd}'")

	# ── a routine human sync in a spent period, with nothing owed by the
	# activities it holds, ends at once and names the time: only the list would be
	# read, and a fresh look at it is not worth holding the shell until the period
	# opens. Each run is bounded at 25 seconds, so one that waited for midnight UTC
	# or for the quarter-hour's next mark fails its check instead of holding the
	# suite.
	nq = seeded!({})
	_ = sh!("HOME='${nq}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >/dev/null 2>&1")
	nq_day = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
	_ = sql!("${nq}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_day','${nq_day}'),('strava_reads_today','1000');")
	nq_rc = exit_status!("HOME='${nq}' STRIDE_API_BASE='${pbase}' perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${nq}/out' 2>/dev/null")
	nq_out = Str.trim(sh!("cat '${nq}/out'"))
	check!("a routine human sync on a spent day with nothing owed ends at once, naming the time (exit ${nq_rc})", nq_rc == "0" and owed!(nq) == "0" and Str.contains(nq_out, "this run made no request") and Str.contains(nq_out, "it returns at "))?
	# ...and in a spent quarter-hour, the run's first page refused before it is
	# asked for. Started clear of a quarter-hour mark, which would rightly open a
	# fresh window.
	clear_of_quarter_mark!(10)
	nq_mark = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 900) * 900 }'"))
	_ = sql!("${nq}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_reads_today','95'),('strava_reads_quarter_mark','${nq_mark}'),('strava_reads_quarter','95');")
	nw_rc = exit_status!("HOME='${nq}' STRIDE_API_BASE='${pbase}' perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${nq}/out' 2>/dev/null")
	nw_out = Str.trim(sh!("cat '${nq}/out'"))
	check!("...and in a spent quarter-hour it ends at once, naming when the next window opens (exit ${nw_rc})", nw_rc == "0" and Str.contains(nw_out, "this run made no request") and Str.contains(nw_out, "the next window opens at "))?
	_ = sh!("rm -rf '${nq}'")

	# ── Ctrl-C in the first sync setup runs names `stride setup`, which resumes it
	sc = seeded!({})
	_ = sql!("${sc}/.stride/db.sqlite", "DELETE FROM config WHERE key LIKE 'hr_z%'; INSERT OR REPLACE INTO config (key, value) VALUES ('timezone', 'America/Chicago');")
	_ = sh!("set -m; (printf '\\n' | HOME='${sc}' STRIDE_API_BASE='${base}' STRIDE_WINDOW_SECONDS=4 STRIDE_READS_PER_WINDOW=4 '${bin}' setup >'${sc}/out' 2>'${sc}/err') & p=$!; i=0; while [ $i -lt 100 ] && ! grep -q 'waiting for Strava' '${sc}/err' 2>/dev/null; do sleep 0.1; i=$((i+1)); done; kill -INT -- -$p 2>/dev/null; wait $p")
	check!("Ctrl-C during setup's first sync names the command that resumes it", Str.contains(sh!("cat '${sc}/err'"), "the next `stride setup` resumes from there"))?
	_ = sh!("rm -rf '${sc}'")

	# ── a kept limit set by hand past any I64 sum is held to the ceiling before
	# any arithmetic: it paces as 1,000 a quarter-hour less the margin, so a
	# quarter-hour count of 949 leaves the run exactly one read, and the run ends
	# without a crash. Started clear of a quarter-hour mark, which would rightly
	# open a fresh window.
	clear_of_quarter_mark!(10)
	hl = seeded!({})
	hl_set! = |kv| sh!("HOME='${hl}' '${bin}' config set ${kv} >/dev/null 2>&1; echo $?")
	hl_q! = |key| Str.trim(sql!("${hl}/.stride/db.sqlite", "SELECT COALESCE((SELECT value FROM config WHERE key = '${key}'), 'none');"))
	hl_mark = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 900) * 900 }'"))
	hl_sets = [hl_set!("strava_limit_app 1"), hl_set!("strava_limit_window 5000000000000000000"), hl_set!("strava_limit_day 5000000000000000000"), hl_set!("strava_reads_quarter_mark ${hl_mark}"), hl_set!("strava_reads_quarter 949")]
	hl_rc = exit_status!("HOME='${hl}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >'${hl}/out' 2>'${hl}/err'")
	check!("a huge kept limit paces at the ceiling with no crash: one read from 949 to its cap of 950 (exit ${hl_rc}, ${hl_q!("strava_reads_quarter")} this quarter-hour, ${hl_q!("strava_reads_today")} today)", List.all(hl_sets, |rc| Str.trim(rc) == "0") and hl_rc == "0" and hl_q!("strava_reads_quarter") == "950" and hl_q!("strava_reads_today") == "1" and !(Str.contains(sh!("cat '${hl}/err'"), "overflow")))?
	# ...and a negative quarter-hour count beside it reads as the quarter-hour
	# spent: the run asks for nothing, and the row is rewritten as the held
	# limit, not the one set by hand
	hl_neg = hl_set!("strava_reads_quarter -50")
	_ = sh!("HOME='${hl}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >'${hl}/out' 2>/dev/null")
	check!("a negative quarter-hour count refuses the run before any request and is repaired to the held limit (${hl_q!("strava_reads_quarter")} this quarter-hour, ${hl_q!("strava_reads_today")} today)", Str.trim(hl_neg) == "0" and Str.trim(sh!("jq -r '.data.stopped' '${hl}/out'")) == "list_rate_limited" and hl_q!("strava_reads_today") == "1" and hl_q!("strava_reads_quarter") == "1000" and hl_q!("strava_reads_quarter_mark") == hl_mark)?
	_ = sh!("rm -rf '${hl}'")

	# ── the two day rows: each counts every read of the UTC day and both are
	# checked before each read. A count no run could reach reads as the day
	# spent, names the row whose reset clears it while the other row still
	# counts today's reads, and the reset clears it without a second allowance.
	day_now = Str.trim(sh!("date -u +%s | awk '{ print int($1 / 86400) }'"))
	day_mark = I64.to_str(str_to_i64(day_now) * 86400)
	# each `key value` set through `stride config set`, one exit status per line
	set_all! = |h, kvs| Str.split_on(Str.trim(sh!("for kv in ${Str.join_with(List.map(kvs, |kv| "'${kv}'"), " ")}; do HOME='${h}' '${bin}' config set $kv >/dev/null 2>&1; echo $?; done")), "\n")
	row! = |h, key| Str.trim(sql!("${h}/.stride/db.sqlite", "SELECT COALESCE((SELECT value FROM config WHERE key = '${key}'), 'none');"))
	json_sync! = |h| sh!("HOME='${h}' STRIDE_FORMAT=json STRIDE_API_BASE='${pbase}' '${bin}' sync >'${h}/out' 2>'${h}/err'")
	stopped! = |h| Str.trim(sh!("jq -r '.data | [.stopped, .synced] | @tsv' '${h}/out'"))
	err! = |h| sh!("cat '${h}/err'")

	# a negative count for the UTC day, beside a paced-day count of today
	nd = seeded!({})
	nd_sets = set_all!(nd, ["strava_reads_day ${day_now}", "strava_reads_today -5", "strava_reads_daywin_mark ${day_mark}", "strava_reads_daywin 2"])
	_ = json_sync!(nd)
	check!("a negative count for the day refuses the run before any request and is repaired as the day spent (${row!(nd, "strava_reads_today")})", List.all(nd_sets, |rc| rc == "0") and row!(nd, "strava_reads_today") == "1000" and row!(nd, "strava_reads_daywin") == "2" and stopped!(nd) == "daily_cap_reached\t0")?
	check!("...naming its row's reset and the row that still counts the day", Str.contains(err!(nd), "cannot read today's Strava read count (strava_reads_today), so the day's allowance is taken as spent until midnight UTC; `stride config set strava_reads_today 0` clears it and cannot spend a second allowance, because strava_reads_daywin still counts today's reads"))?
	nd_hatch = set_all!(nd, ["strava_reads_today 0"])
	_ = json_sync!(nd)
	check!("...and the reset it names clears it (${row!(nd, "strava_reads_today")} today, ${row!(nd, "strava_reads_daywin")} paced)", nd_hatch == ["0"] and str_to_i64(row!(nd, "strava_reads_today")) > 0 and str_to_i64(row!(nd, "strava_reads_daywin")) > 2)?
	_ = sh!("rm -rf '${nd}'")

	# a negative paced-day count, with the UTC day's allowance truly spent: the
	# run refuses saying why, and the reset it names cannot spend a second
	# allowance, because the UTC day's count still stops the run
	pd = seeded!({})
	pd_sets = set_all!(pd, ["strava_reads_day ${day_now}", "strava_reads_today 1001", "strava_reads_daywin_mark ${day_mark}", "strava_reads_daywin -1"])
	_ = json_sync!(pd)
	check!("a negative paced-day count refuses the run before any request, saying why and naming its own row's reset", List.all(pd_sets, |rc| rc == "0") and stopped!(pd) == "daily_cap_reached\t0" and row!(pd, "strava_reads_today") == "1001" and Str.contains(err!(pd), "cannot read today's Strava read count (strava_reads_daywin), so the day's allowance is taken as spent until midnight UTC; `stride config set strava_reads_daywin 0` clears it and cannot spend a second allowance, because strava_reads_today still counts today's reads"))?
	pd_hatch = set_all!(pd, ["strava_reads_daywin 0"])
	_ = json_sync!(pd)
	check!("...and that reset spends no second allowance: the UTC day's count still refuses the run (${row!(pd, "strava_reads_today")})", pd_hatch == ["0"] and stopped!(pd) == "daily_cap_reached\t0" and row!(pd, "strava_reads_today") == "1001" and row!(pd, "strava_reads_daywin") == "0")?
	# ...an unreadable paced-day count is read the same way, and with the day
	# not spent its reset lets the run read again
	_ = sql!("${pd}/.stride/db.sqlite", "UPDATE config SET value = '4' WHERE key = 'strava_reads_today'; UPDATE config SET value = 'abc' WHERE key = 'strava_reads_daywin';")
	_ = json_sync!(pd)
	check!("an unreadable paced-day count refuses the run before any request, naming its own row's reset", stopped!(pd) == "daily_cap_reached\t0" and row!(pd, "strava_reads_today") == "4" and Str.contains(err!(pd), "`stride config set strava_reads_daywin 0` clears it"))?
	_ = set_all!(pd, ["strava_reads_daywin 0"])
	_ = json_sync!(pd)
	check!("...and the reset it names clears it (${row!(pd, "strava_reads_today")} today)", str_to_i64(row!(pd, "strava_reads_today")) > 4)?
	_ = sh!("rm -rf '${pd}'")

	# an unreadable day stamp keeps its count as today's, says so, and the run
	# goes on reading
	ds = seeded!({})
	_ = sql!("${ds}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_reads_day', 'abc'), ('strava_reads_today', '3');")
	_ = json_sync!(ds)
	ds_err = err!(ds)
	check!("an unreadable day stamp keeps its count as today's, saying so, and the stamp is rewritten as today (${row!(ds, "strava_reads_day")})", Str.contains(ds_err, "cannot read the day stamp on Strava's read count (strava_reads_day), so its count of 3 is taken as today's and the stamp is rewritten as today") and !(Str.contains(ds_err, "taken as spent")) and row!(ds, "strava_reads_day") == day_now)?
	check!("...and the run goes on reading (${row!(ds, "strava_reads_today")})", str_to_i64(row!(ds, "strava_reads_today")) > 3)?
	_ = sh!("rm -rf '${ds}'")

	check!("no fixture write errored", Str.is_empty(sqlite_errors!({})))?
	reset_sqlite_errors!({})
	tally_is_scoped!({})?
	checks_ran_exactly!(67)?
	Stdout.line!("PACE E2E CHECKS PASS")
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

# Which page a listing URI asks for. A BOUNDARY test, because the query string is
# `?per_page=100&page=N`: "per_page=100" contains "page=1", and "page=10"/"page=100"
# contain "page=1" as well, so `Str.contains(uri, "page=1")` is true for every page any
# caller will ever request. One function so the two arms above cannot drift, and so the
# next arm added gets the boundary for free instead of re-deriving it.
page_is : Str, I64 -> Bool
page_is = |uri, n| {
	tok = "&page=${n.to_str()}"
	Str.contains(uri, "${tok}&") or Str.ends_with(uri, tok)
}

# Two pages of 100 — each exactly per_page, so fetch_pages! sees a full page and asks for
# the next one, and the sum (200) is a number no single page and no constant can produce.
# Ids 20001+ are clear of every fixture range. Generated rather than written out because
# the only property that matters is the COUNT.
mock_page_one : Str
mock_page_one = "[${bulk_rows(20001, 20100)}]"

mock_page_two : Str
mock_page_two = "[${bulk_rows(20101, 20200)}]"

bulk_rows : I64, I64 -> Str
bulk_rows = |i, last| {
	row = "{\"id\":${(i).to_str()},\"name\":\"bulk ${(i).to_str()}\",\"sport_type\":\"Ride\",\"start_date_local\":\"2026-06-01T10:00:00Z\",\"moving_time\":3600,\"distance\":20000.0,\"total_elevation_gain\":0.0,\"average_heartrate\":140.0}"
	if (i >= last) row else "${row},${bulk_rows(i + 1, last)}"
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

# ── init + config ────────────────────────────────────────────────────
b_init_config! : Ctx => Try({}, _)
b_init_config! = |ctx| {
	check!("init reports initialized", Str.contains(stride!(ctx.bin, ctx.home, ["init"]), "initialized"))?
	# bumped to 2 when doctor renamed ftp_configured -> ftp_derived_sports: a renamed field
	# IS a shape change, and the envelope version is how a caller detects one
	check!("summary envelope is versioned", strjq!(ctx, ["summary"], ".schema_version") == "3")?
	check!("missing-config error code", Str.contains(stride!(ctx.bin, ctx.home, ["summary"]), "missing_config"))?
	# the MACHINE message must carry the same onboarding content the human help
	# does: an agent-driven install sees only this string. It points to setup,
	# which proposes the zones, and names the two keys that store them from one
	# number, as placeholders: a number here reads as advice
	mc_out = stride!(ctx.bin, ctx.home, ["summary"])
	check!("missing-config envelope points to setup and names the keys that store the zones", Str.contains(mc_out, "run `stride setup`") and Str.contains(mc_out, "stride setup threshold_hr=<bpm>") and Str.contains(mc_out, "stride setup max_hr=<bpm>"))?
	# ...and the HUMAN help says the same, offering no number to copy
	mc_human = stride_human!(ctx.bin, ctx.home, ["summary"])
	check!("human zone help points to setup and names the keys with placeholders", Str.contains(mc_human, "Run `stride setup`") and Str.contains(mc_human, "stride setup threshold_hr=<bpm>") and Str.contains(mc_human, "stride setup max_hr=<bpm>"))?
	check!("...and offers no example value", no_example_value(mc_human) and no_example_value(mc_out))?
	# doctor's MissingConfig arm, reached here because the harness is already in exactly
	# that state — no zones set. This is the first screen a new user sees, and this check
	# is the only thing holding its wording. Pinned at the FIELD, not the
	# bare phrase: the missing_config envelope opens with the same words, so a phrase-level
	# match could be satisfied by the wrong surface.
	check!("doctor names the absent zone bounds rather than reporting a count, and the command that sets them", Str.contains(stride!(ctx.bin, ctx.home, ["doctor"]), "\"config_error\":\"hr zone bounds are not set — run `stride setup`"))?
	# ── platform failures reach the caller as the contract ────────
	#
	# A query before `stride init` must answer with an envelope and a code, not
	# a `Program exited with error: SqliteErr(CanNotOpen, …)` banner on stderr
	# and EMPTY stdout: it is the first thing a new user meets. These run
	# against throwaway HOMEs so the suite's own db is untouched.
	nodb = "${ctx.home}/nodb-probe"
	_ = sh!("rm -rf '${nodb}' && mkdir -p '${nodb}'")
	check!("a missing database is an envelope, not a banner", Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "\"code\":\"no_database\""))?
	check!("...and says nothing on stderr", Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>&1 >/dev/null")) == "")?
	check!("...and exits 1", stride_status!(ctx.bin, nodb, ["summary"]) == 1)?
	check!("...and humans get the same guidance in prose", Str.contains(sh!("HOME='${nodb}' '${ctx.bin}' summary 2>/dev/null"), "run `stride setup`"))?
	corrupt = "${ctx.home}/corrupt-probe"
	_ = sh!("rm -rf '${corrupt}' && mkdir -p '${corrupt}/.stride' && printf 'definitely not sqlite' > '${corrupt}/.stride/db.sqlite'")
	check!("a corrupt database is an envelope too", Str.contains(sh!("HOME='${corrupt}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "\"code\":\"corrupt_database\""))?
	# the boundary must not swallow stride's OWN in-band errors, which have
	# already printed their envelope and raised Exit
	# Err(Exit(_)) MUST pass through the boundary untouched: err_out! already
	# printed the envelope and raised it, so converting it would print a second.
	# Asserting the code alone is vacuous — with the pass-through arm deleted the
	# doubled output still CONTAINS the code. Count the envelopes instead.
	_ = sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' init >/dev/null 2>&1")
	inband = sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null")
	check!("in-band errors still arrive as themselves", Str.contains(inband, "not_authenticated"))?
	check!("...exactly once — the boundary must not re-wrap Exit", Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null | grep -c schema_version")) == "1")?
	# `backfill` is retired — `sync` is the only command that pulls data, and
	# it answers `--json` with an envelope on every path including refusal. Asserting the
	# command is GONE rather than merely unused: a dispatch left behind would still run.
	bf_gone = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' backfill 2>/dev/null"))
	check!("the retired backfill command is refused, with a pointer at its replacement", Str.contains(bf_gone, "usage") and Str.contains(bf_gone, "`stride sync` drains all missing streams"))?
	check!("...and it is absent from the machine command list", !(Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null"), "\"backfill\"")))?
	# `basemap` is retired the same way: the window's map tab fetches its own
	# street map, so the verb answers with that pointer, at exit 1, and is
	# neither listed nor dispatched.
	bm_gone = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' basemap 2>/dev/null"))
	check!("the retired basemap command is refused, with a pointer at the map tab", Str.contains(bm_gone, "\"code\":\"usage\"") and Str.contains(bm_gone, "the map tab fetches its own street map") and stride_status!(ctx.bin, nodb, ["basemap"]) == 1)?
	check!("...and it is absent from the machine and human command lists", !(Str.contains(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null"), "\"basemap\"")) and !(Str.contains(sh!("HOME='${nodb}' '${ctx.bin}' --help 2>/dev/null"), "basemap")))?
	sync_unauth = Str.trim(sh!("HOME='${nodb}' STRIDE_FORMAT=json '${ctx.bin}' sync 2>/dev/null"))
	check!("sync refuses in-band, as one envelope", Str.contains(sync_unauth, "not_authenticated") and List.len(Str.split_on(sync_unauth, "\n")) == 1)?
	check!("...and exits non-zero", stride_status!(ctx.bin, nodb, ["sync"]) == 1)?
	_ = sh!("mkdir -p '${ctx.home}/freshinit'")
	check!("...and init on a fresh home still succeeds", stride_status!(ctx.bin, "${ctx.home}/freshinit", ["init"]) == 0)?
	_ = sh!("rm -rf '${nodb}' '${corrupt}' '${ctx.home}/freshinit'")
	# ── exit status: the envelope is unchanged, the STATUS now carries
	# success/failure so shell callers stop reading errors as success.
	check!("an error envelope exits non-zero", stride_status!(ctx.bin, ctx.home, ["summary"]) == 1)?
	check!("an unknown command is an invocation error", stride_status!(ctx.bin, ctx.home, ["wat"]) == 1)?
	check!("...and machines get an envelope, not help text", Str.contains(stride!(ctx.bin, ctx.home, ["wat"]), "unknown_command"))?
	check!("a bare invocation asks for help, which is not an error", stride_status!(ctx.bin, ctx.home, []) == 0)?
	# ...and neither is asking for it by name — the catch-all this change
	# replaced was silently serving --help, and deleting it made help an error
	check!("--help is not an error", stride_status!(ctx.bin, ctx.home, ["--help"]) == 0)?
	check!("-h and bare help are not errors either", stride_status!(ctx.bin, ctx.home, ["-h"]) == 0 and stride_status!(ctx.bin, ctx.home, ["help"]) == 0)?
	# a REAL command with wrong arguments must not claim the command is unknown
	argerr = stride!(ctx.bin, ctx.home, ["sync", "extra"])
	check!("wrong arity on a real command is a usage error, not 'unknown'", Str.contains(argerr, "sync") and !(Str.contains(argerr, "unknown_command")))?
	# ── every machine response is an envelope ─────────────────────
	# These were the last two paths that handed a tool caller bare prose: a
	# usage error printed `usage: stride ...` as text, and a bare invocation
	# printed the whole human help screen.
	# `config get` with no key, not bare `config`, which is now the listing. The
	# form still has to exist for this to test anything, so both halves moved together.
	check!("a usage error is an envelope for machines", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get"]), "\"code\":\"usage\""))?
	check!("...and stays a plain line for humans", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "get"]), "usage: stride config") and !(Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "get"]), "schema_version")))?
	# asking what stride can do is a QUESTION, not a failure: same exit 0 in
	# both modes, answered as data for machines and as the help screen for
	# humans — and `--help` is the same request, so it gets the same answer
	check!("a bare call answers with the command list, as data", strjq!(ctx, [], "[.data.commands[].name] | index(\"summary\") != null") == "true")?
	check!("--help answers identically for machines", strjq!(ctx, ["--help"], "[.data.commands[].name] | index(\"plan\") != null") == "true")?

	# ── the command table describes, it does not merely name ─────
	# A name list lets an agent enumerate and nothing more. These pin the four facts
	# it needs to CALL, and — more importantly — pin them against something other
	# than the table itself, because a table checked only against itself is a
	# restatement, not a test.
	cmdq! = |q| Str.trim(strjq!(ctx, [], q))
	check!("every form carries an argument shape", cmdq!("[.data.commands[] | select(.args == null)] | length") == "0")?
	check!("...and a schema or an explicit blank", cmdq!("[.data.commands[] | select(.schema == null)] | length") == "0")?
	# `week add` writes and `week` reads, which is the whole reason entries are per
	# callable FORM rather than per verb. If these ever collapse into one entry, the
	# payload starts answering `mutates` wrongly for one of them.
	check!("a verb with two forms is two entries", cmdq!("[.data.commands[].name] | (index(\"week\") != null) and (index(\"week add\") != null)") == "true")?
	check!("...that disagree about mutation, which is why they are separate", cmdq!("[.data.commands[] | select(.name == \"week\") | .mutates] == [false] and [.data.commands[] | select(.name == \"week add\") | .mutates] == [true]") == "true")?

	# Every schema a form names must EXIST. Read from the directory, so deleting a
	# schema file without updating the table fails here rather than at some caller.
	missing_schemas = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].schema | select(. != \"\")' | sort -u | while read -r f; do [ -f schemas/v3/\"$f\" ] || echo \"$f\"; done"))
	check!("every schema a form names exists in schemas/v3", missing_schemas == "")?
	# ...and the reverse: a schema nobody claims is a payload no agent can find its
	# way to. envelope.json is the wrapper every response shares, so it is claimed by
	# all of them and named by none.
	unclaimed = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].schema' | sort -u > /tmp/e2e-claimed.$$; ls schemas/v3 | grep -v '^envelope.json$' | while read -r f; do grep -qx \"$f\" /tmp/e2e-claimed.$$ || echo \"$f\"; done; rm -f /tmp/e2e-claimed.$$"))
	# Pinned as a VALUE, not waved through by an exclusion list: these two are reached
	# by flag rather than by subcommand — `--version` is listed under `flags`, and
	# commands.json is the schema of this very payload — so no command form names
	# them. Stating the exact set means a genuinely unclaimed schema changes the
	# string and fails, where an exclusion list would quietly absorb it.
	check!("the only schemas no command form claims are the two no SUBCOMMAND claims", unclaimed == "commands.json\nversion.json")?
	# The guard that makes the two lines above non-vacuous: if the jq produced nothing
	# at all, both comparisons are "" == "" and pass on an empty payload.
	check!("...and that pair was not comparing two empty lists", cmdq!("[.data.commands[] | select(.schema != \"\")] | length > 20") == "true")?

	# THE acceptance check: adding a command without describing it fails here.
	# Read from the PARSER, so the two are compared against each other instead of
	# the table against itself. Every arm yielding a real command contributes its
	# verb. The extraction is yield-blind, so Err(Usage) arms come along too:
	# arity-hint verbs coincide with their command's advertised verb and land in the
	# overlap, and the retired names are excluded by the value pin below — retiring
	# a command is a stated act. Verb level; the FORM level is the separate
	# comparison below, needed in both directions.
	#
	# NO PROCESS SUBSTITUTION: `sh!` spawns /bin/sh = bash 3.2 POSIX, where `<(...)`
	# is a syntax error — a `comm` written that way never runs and both comparisons
	# are "" == "", never executing once. Temp files.
	#
	# The extraction takes the FIRST LITERAL of every arm and ignores the yield:
	# keying on `=> Ok(` cannot see an arm that VALIDATES its argument (yields an
	# `if`, spans lines) — `reps` is written exactly that way and only survives
	# because a second arm contributes the same verb. Yield-blind extraction brings
	# retired names back, so the deliberately unadvertised names are pinned as a
	# VALUE below: retiring a command is a stated act, not a silent one.
	#
	# A match arm OPENS its line with the pattern's `[`, which is what separates it
	# from the `Command.parse([...])` calls in the expects further down the same
	# file — anchoring is the whole reason those hundreds of probe invocations do
	# not read as parser arms. Comments are stripped first, so a commented-out arm
	# cannot feed a verb in either. The character class is [A-Za-z0-9_-], not
	# [a-z-], so an arm named `zone2` or `power_curve` is visible. Whitespace inside
	# the pattern is tolerated, so the scan does not depend on how an arm is laid
	# out. LC_ALL=C for collation.
	verbs_dir = "${ctx.home}/.verbs"
	parser_verbs = "sed 's/#.*//' src/cli/Command.roc | grep -oE '^[[:space:]]*\\[[[:space:]]*\"[A-Za-z0-9_-]+\"' | sed 's/.*\"\\([A-Za-z0-9_-]*\\)\"/\\1/' | grep -v '^-' | grep -vx help | LC_ALL=C sort -u"
	spec_verbs = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[].name | split(\" \")[0]' | LC_ALL=C sort -u"
	_ = sh!("rm -rf '${verbs_dir}' && mkdir -p '${verbs_dir}' && ${parser_verbs} > '${verbs_dir}/parser' && ${spec_verbs} > '${verbs_dir}/spec'")
	# `backfill` and `basemap` and nothing else. They are the arms that answer a name
	# with a pointer instead of a command, so they must NOT be advertised — and
	# pinning them as a value means another undescribed command changes this string
	# and fails, where a filter rule would have quietly absorbed it.
	undescribed = Str.trim(sh!("LC_ALL=C comm -23 '${verbs_dir}/parser' '${verbs_dir}/spec' | tr '\\n' ' '"))
	check!("the parser accepts nothing the table omits, beyond deliberately retired names (got: ${undescribed})", undescribed == "backfill basemap")?
	unparsed = Str.trim(sh!("LC_ALL=C comm -13 '${verbs_dir}/parser' '${verbs_dir}/spec' | tr '\\n' ' '"))
	check!("...and every described command is one the parser accepts (extra: ${unparsed})", unparsed == "")?
	# The size of the command set: adding a described command changes a number a
	# reader sees. The value pin on `undescribed` already fails on an empty or broken `comm`.
	overlap = Str.trim(sh!("LC_ALL=C comm -12 '${verbs_dir}/parser' '${verbs_dir}/spec' | wc -l | tr -d ' '"))
	check!("...and the two lists genuinely overlap on all 38 verbs (got ${overlap})", overlap == "38")?
	_ = sh!("rm -rf '${verbs_dir}'")

	# ...and the HUMAN help names every command the table declares. `help_text`
	# is a hand-maintained string literal in main.roc while the JSON help is
	# generated from `Command.specs`, so nothing structural keeps them together:
	# a command can reach the parser and the JSON help while the human help
	# omits it. Matched on the command as a WHOLE WORD, not the whole usage
	# line: the help spells its arguments differently, and a SUBSTRING match is
	# vacuous for the three aliases that have no line of their own — `cs` would
	# be satisfied by "metrics", `pc` by "upcoming". They appear only in an
	# "(alias: pc)" parenthetical, which -w finds.
	help_dir = "${ctx.home}/.helpnames"
	spec_names = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help 2>/dev/null | jq -r '.data.commands[].name' | LC_ALL=C sort -u"
	human_help = "HOME='${ctx.home}' '${ctx.bin}' --help 2>/dev/null"
	_ = sh!("rm -rf '${help_dir}' && mkdir -p '${help_dir}' && ${spec_names} > '${help_dir}/spec' && ${human_help} > '${help_dir}/human'")
	# Fail-closed: an empty extraction on either side would make the loop below vacuous.
	help_sizes = Str.trim(sh!("wc -l < '${help_dir}/spec' | tr -d ' '"))
	check!("the help-name probe read a non-empty command table (got ${help_sizes})", help_sizes == "48")?
	missing_from_help = Str.trim(sh!("while IFS= read -r c; do grep -qw -- \"\$c\" '${help_dir}/human' || printf '%s ' \"\$c\"; done < '${help_dir}/spec'"))
	check!("every command in the table is named in `stride --help` (missing: ${missing_from_help})", missing_from_help == "")?
	_ = sh!("rm -rf '${help_dir}'")

	# The sub-form direction. `unknown_command` was the wrong discriminator (only an
	# unknown FIRST token produces it), so renaming a sub-form went undetected —
	# invoke each multi-word form WITH its declared required arguments and require
	# an answer that is not `usage`.
	# Run against a DISCARDED COPY: two of the three forms write, and probing
	# ctx.home inserted the suite's first planned_sessions row, colliding with a
	# stray-write guard far below (it passed by luck — the probe landed on a
	# date the next add revised in place). An INITIALISED copy, not a bare temp dir:
	# an empty HOME answers `no_database` to everything, which is also not usage,
	# and the check would pass on nothing.
	sub_probe = "${ctx.home}/.sub-probe"
	_ = sh!("rm -rf '${sub_probe}' && mkdir -p '${sub_probe}' && cp -R '${ctx.home}/.stride' '${sub_probe}/.stride'")
	subform_cmds = "jq -r '.data.commands[] | select(.name | test(\" \")) | [.name] + [.args[] | select(.required) | .name | if test(\"YYYY-MM-DD\") then \"${ctx.d1}\" else \"1\" end] | join(\" \")'"
	bad_forms = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${subform_cmds} | { while read -r line; do code=$(HOME='${sub_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' ' '"))
	check!("every multi-word form the table names is one the parser reaches (bad: ${bad_forms})", bad_forms == "")?
	n_multi = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[].name | select(test(\" \"))] | length'"))
	n_probed = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${subform_cmds} | wc -l | tr -d ' '"))
	check!("...and every multi-word form was probed (${n_probed} of ${n_multi})", n_probed == n_multi and n_multi != "0")?
	_ = sh!("rm -rf '${sub_probe}'")

	# parser->table at the FORM level: every two-literal arm the parser has must be
	# accounted for — as a multi-word form name, or as a literal argument of its
	# verb (the table models `week all` as `week`'s optional literal and `week add`
	# as its own form, so no rule guesses). The leftover is pinned as a VALUE: a new
	# entry there means a real sub-form was added without a table entry.
	pair_dir = "${ctx.home}/.pairs"
	# The arm's FULL leading literal run, not its first two: a capture fixed at two
	# literals sets the depth rather than removing it, so an arm like
	# `["week", "add", "bulk", p]` would contribute only `week add` — already
	# accounted for — and hide a real three-token form. Anchored at the line's
	# opening `[` for the same reason the verb extraction above is.
	parser_pairs = "sed 's/#.*//' src/cli/Command.roc | grep -oE '^[[:space:]]*\\[[[:space:]]*\"[A-Za-z0-9_-]+\"([[:space:]]*,[[:space:]]*\"[A-Za-z0-9_-]+\")+' | sed 's/^[[:space:]]*\\[[[:space:]]*//; s/\"//g; s/[[:space:]]*,[[:space:]]*/ /g' | grep ' ' | LC_ALL=C sort -u"
	# Enum placeholders are EXPANDED, so `<asc|desc>` accounts for `progress asc` and
	# `progress desc`. Without that they landed in the leftover list and the comment called
	# them "not commands" — but `["progress", "asc"] => Ok(...)` dispatches, so they are
	# commands the jq simply could not match. The list was conflating "not a command" with
	# "a command this extraction cannot see", and hard-coding the second as excused.
	table_pairs = "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '(.data.commands[] | select(.name|test(\" \")) | .name), (.data.commands[] | . as $c | .args[]? | .name | (if test(\"^<\") then (if test(\"[|]\") then (ltrimstr(\"<\")|rtrimstr(\">\")|split(\"|\")[]) else empty end) else . end) | select(test(\"^[A-Za-z0-9_-]+$\")) | \"\\($c.name) \\(.)\")' | LC_ALL=C sort -u"
	_ = sh!("rm -rf '${pair_dir}' && mkdir -p '${pair_dir}' && ${parser_pairs} > '${pair_dir}/parser' && ${table_pairs} > '${pair_dir}/table'")
	unaccounted = Str.trim(sh!("LC_ALL=C comm -23 '${pair_dir}/parser' '${pair_dir}/table' | tr '\\n' '|'"))
	# Two leftovers now, not four: the plan/week redirect arms. Those genuinely are not
	# commands — they answer a retired name with a pointer. The sort hints left the list
	# when the enum expansion started accounting for them.
	check!("every sub-form the parser has is accounted for, bar the two redirect arms (got: ${unaccounted})", unaccounted == "plan add|plan all|")?
	# Non-zero, not a literal count: a literal moves whenever the accounting does, and its
	# failure cannot say which direction to look. What this guards is that the accounted side produced
	# SOMETHING, so the comm above is not comparing against an empty file.
	check!("...and the table accounted for some of them, so that was not a comparison against nothing", Str.trim(sh!("wc -l < '${pair_dir}/table' | tr -d ' '")) != "0")?
	# The REVERSE direction. `comm -23` is parser-minus-table, so a token the
	# TABLE invents is invisible to it: giving `week` an `opt("recent")`
	# advertises a literal a user is told to type verbatim and the parser
	# refuses, with nothing failing. This pins that set as empty, names the
	# offender, and needs no bump when a command is added.
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | . as $c | .args[]? | select(.name|test(\"^<\")|not) | \"\\($c.name) \\(.name)\"' | LC_ALL=C sort -u > '${pair_dir}/literals'")
	unaccepted = Str.trim(sh!("LC_ALL=C comm -23 '${pair_dir}/literals' '${pair_dir}/parser' | tr '\\n' '|'"))
	check!("every literal argument the table advertises is one the parser accepts (got: ${unaccepted})", unaccepted == "")?
	check!("...and there were literal arguments to check", Str.trim(sh!("wc -l < '${pair_dir}/literals' | tr -d ' '")) != "0")?
	_ = sh!("rm -rf '${pair_dir}'")

	_ = sh!("rm -rf '${pair_dir}'")
	# The fixture must be untouched by the probe above — that is the property the earlier
	# version broke, so it is asserted rather than assumed.
	check!("...leaving the fixture's session log empty, as it was", Str.trim(sql!(ctx.db, "SELECT count(*) FROM planned_sessions;")) == "0")?

	# `mutates` CHECKED AGAINST BEHAVIOUR, not trusted: every form declaring
	# mutates:false runs against a copy and the database CONTENTS must not move.
	# Contents, not file bytes — WAL mode lets a committed write leave db.sqlite
	# byte-identical and land in the -wal sidecar, so hash `sqlite3 .dump`.
	#
	# Arguments come from the TABLE'S OWN `args`, one filler per required
	# argument: a blanket filler makes most forms a wrong arity, rejected before
	# dispatch, and the hash comparison then measures nothing. A wrong-TYPE
	# filler is rejected like an arity error (`reps 1` answers "not a date"); a
	# wrong-VALUE one still exercises the handler (`activity 1` reaching
	# activity_not_found has run it, which is the point).
	#
	# The probe database is SEEDED, not just copied: this block runs before the
	# fixture scenarios, and a command that writes only when there is data
	# cannot be caught on an empty database (`rate` finds no activity there and
	# returns). One activity closes that.
	ro_probe = "${ctx.home}/.ro-probe"
	_ = sh!("rm -rf '${ro_probe}' && mkdir -p '${ro_probe}' && cp -R '${ctx.home}/.stride' '${ro_probe}/.stride'")
	_ = sql!("${ro_probe}/.stride/db.sqlite", "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (1,'ro probe','Ride','${ctx.d1}T10:00:00Z',3600,20000,180,180,140);")
	# FROM THE TABLE, not from the placeholder TEXT: re-deriving a value per
	# shape here disagreed with `just schema-check`, so the safety proof and the
	# executed invocation were not the same call — the whole point.
	# `select(.example != "")` on required args: an empty example is `<activity_id>`,
	# whose value comes from the data; those forms drop out of the sweep rather than
	# being invoked with a guess — the boundary the type records.
	fillers = "jq -r '.data.commands[] | select(.mutates == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.required) | .example] | join(\" \")'"
	dirty = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${fillers} | while read -r line; do before=$(sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1); HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line >/dev/null 2>&1; after=$(sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1); [ \"$before\" = \"$after\" ] || echo \"$line\"; done; true"))
	check!("every form declaring mutates:false leaves the database contents unmoved", dirty == "")?
	# The guard that matters: how many forms REACHED their handler — counting the jq
	# list reports green on a sweep where every invocation bounced off the parser.
	# Compared to the OTHER COUNT from the same run, not a literal: a literal's natural
	# repair (edit the number) removes the guard. Two counts
	# cannot be reconciled that way, and a new read-only command needs no edit. The
	# loop names the forms that did not arrive.
	stalled = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | ${fillers} | { while read -r line; do code=$(HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' ' '"))
	declared_ro = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.mutates == false)] | length'"))
	check!("...and every read-only form actually reached its handler (stalled: ${stalled})", stalled == "")?
	check!("...with ${declared_ro} of them declared, and at least one to sweep", declared_ro != "0")?

	# COMMENTS STRIPPED FIRST: these grep the source, and a doc comment naming
	# `Http.send!` would make a module read as one that reaches the network.
	# `network` against the SOURCE, not against itself: Http.send! is the only way
	# out of the machine. It lives in exactly two functions, both in Strava.roc
	# (token exchange, bearer GET), reachable from auth, setup (a code exchange,
	# and the bare walk's first sync) and sync — so that is what the table must say.
	check!("the network set is exactly auth, setup and sync", cmdq!("[.data.commands[] | select(.network) | .name] | sort") == "[\n  \"auth\",\n  \"setup\",\n  \"sync\"\n]")?
	check!("...and Strava is still reachable from exactly two call sites", Str.trim(sh!("sed 's/#.*//' src/cli/Strava.roc | grep -c 'Http.send!'")) == "2")?
	check!("...with no other module able to reach one", Str.trim(sh!("for f in src/cli/*.roc; do sed 's/#.*//' $f | grep -q 'Http.send!' && printf '%s ' $f; done")) == "src/cli/Strava.roc")?
	# `interactive` the same way: Stdin is what blocking on a human looks like. It is
	# read in three places. The auth flow reads a pasted code from whoever is at the
	# terminal, and bare `setup` reads its prompts the same way. `strength import -`
	# reads stdin only because its caller passed `-`, so what arrives there is what
	# the caller piped, and the form is not interactive. All three reads are pinned,
	# so a fourth is a deliberate edit here and a decision about the `interactive`
	# column.
	check!("the interactive set is exactly auth and setup", cmdq!("[.data.commands[] | select(.interactive) | .name] | sort") == "[\n  \"auth\",\n  \"setup\"\n]")?
	check!("...and stdin is read from exactly one place in each of three modules", Str.trim(sh!("for f in src/cli/Strava.roc src/cli/Import.roc src/cli/Setup.roc; do sed 's/#.*//' $f | grep -c 'Stdin\\.'; done | tr '\\n' ' '")) == "1 1 1")?
	check!("...which are the only modules that read it", Str.trim(sh!("for f in src/cli/*.roc; do sed 's/#.*//' $f | grep -q 'Stdin\\.' && printf '%s ' $f; done")) == "src/cli/Import.roc src/cli/Setup.roc src/cli/Strava.roc")?
	# The mutation-proof for the sweep itself: a form that DOES write, run the same way,
	# must be caught. `week add` is declared mutates:true so it is not in the sweep, and
	# it is chosen over `rate` because it writes unconditionally — `rate` depends on the
	# fixture holding the activity id it is given, which makes a silent no-op possible
	# and would leave this proof asserting nothing.
	rate_before = Str.trim(sh!("sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1"))
	_ = sh!("HOME='${ro_probe}' STRIDE_FORMAT=json '${ctx.bin}' week add '${ctx.d2}' endurance 'ro probe' 'ro probe' >/dev/null 2>&1")
	rate_after = Str.trim(sh!("sqlite3 '${ro_probe}/.stride/db.sqlite' .dump | shasum | cut -d' ' -f1"))
	check!("...and the sweep's method detects a write, so passing it means something", rate_before != rate_after)?
	_ = sh!("rm -rf '${ro_probe}'")

	check!("-h and help answer the same way", strjq!(ctx, ["-h"], ".data.commands | length > 0") == "true" and strjq!(ctx, ["help"], ".data.commands | length > 0") == "true")?
	check!("...and all four stay exit 0", stride_status!(ctx.bin, ctx.home, []) == 0 and stride_status!(ctx.bin, ctx.home, ["--help"]) == 0 and stride_status!(ctx.bin, ctx.home, ["-h"]) == 0 and stride_status!(ctx.bin, ctx.home, ["help"]) == 0)?
	check!("humans still get the help screen", Str.contains(stride_human!(ctx.bin, ctx.home, []), "USAGE") and !(Str.contains(stride_human!(ctx.bin, ctx.home, []), "schema_version")))?
	check!("...and still exits non-zero", stride_status!(ctx.bin, ctx.home, ["sync", "extra"]) == 1)?
	# the FLAG path owns the exit code too (the re-exec wrapper): without
	# Err(Exit(child_code)) the parent collapses every child status to 1 and
	# stacks a platform banner on the child's own message. This check is the
	# only guard on that arm.
	check!("an error through --json propagates the child's status", stride_status!(ctx.bin, ctx.home, ["--json", "activity", "99999999"]) == 1)?
	# (a db-free success: at this point in the fixture almost every query is
	# legitimately an error, and --version exercises the same re-exec path)
	check!("...and success through --json still exits 0", stride_status!(ctx.bin, ctx.home, ["--json", "--version"]) == 0)?
	check!("...with no platform banner stacked on the envelope", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "99999999"]), "activity_not_found"))?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", "123"])
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max", "153"])
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z3_max", "168"])
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z4_max", "183"])
	# the "" arm: no activities yet, so TSB is unknown and analyze must say so
	# honestly — form_state "" (absent), never a fabricated band id
	check!("analyze form_state is honestly empty pre-data", strjq!(ctx, ["analyze"], ".data.form_state == \"\" and .data.form_tsb_known == false") == "true")?
	Ok({})
}

# ── auth without creds: setup guidance, not a raw MissingEnv crash ────
b_auth! : Ctx => Try({}, _)
b_auth! = |ctx| {
	# mirror the bash: unset any real creds (env -u) and feed EOF on stdin
	out = sh!("env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null")
	check!("credless auth gives setup guidance, naming `stride setup`", Str.contains(out, "missing_client_creds") and Str.contains(out, "run `stride setup`"))?
	# ...and SYNC does too: `MissingEnv` surfaces from `get_valid_token!`'s
	# refresh branch, and credless sync must answer with the same remedy as
	# `auth!`, not `internal_error … please open an issue` for a state one
	# `stride setup` fixes. (`internal_error` is universal, so that envelope
	# would validate.) Asserted on the CODE explicitly — the remedy text
	# is shared with the auth arm, so wording alone would pass if the catch-all
	# quoted it. Staged, because the path needs tokens PRESENT and creds ABSENT:
	# with no tokens sync short-circuits at not_authenticated and never reaches
	# the refresh. An EXPIRED token is what forces it. Reachable state: a db
	# authed before the creds were persisted, or a partial restore.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_access_token','stale'),('strava_refresh_token','r'),('strava_expires_at','1'); DELETE FROM config WHERE key IN ('strava_client_id','strava_client_secret');")
	sync_out = sh!("env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET STRIDE_API_BASE=http://127.0.0.1:1 HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' sync")
	check!("credless sync gives the same setup guidance, not internal_error", Str.contains(sync_out, "\"code\":\"missing_client_creds\"") and !(Str.contains(sync_out, "internal_error")))?
	# ...and names WHICH credential — the property the boundary arm depends on.
	# `"STRAVA_CLIENT_ID not set"`, not the bare name: the space before `not set`
	# ties the match to the interpolated name rather than to any mention of it.
	# Independent of the code check above: under arm-removal the message carries no
	# `... not set`, so this fails on its own. (`check!` is ?-chained — the first
	# failure aborts, so the two mutations each report exactly one FAIL.)
	check!("...and names the variable the caller has to set", Str.contains(sync_out, "STRAVA_CLIENT_ID not set"))?
	# ...and `sync` DECLARES the code it can now raise. Same construct as `load`'s
	# guard, because nothing else catches it: dropping `missing_client_creds`
	# from sync's `error_codes` left `just test`, `just command-claims` and `just
	# schema-check` all green. The two schema directions are DECLARED->CONTRACT and
	# CONTRACT->DECLARED, and the code stays attributed via `auth`, so both remain satisfied
	# while `sync` emits something it does not declare.
	check!("...and `sync` DECLARES the code it can raise", Str.contains(strjq!(ctx, ["--help"], "[.data.commands[] | select(.name == \"sync\") | .error_codes[]]"), "missing_client_creds"))?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key IN ('strava_access_token','strava_refresh_token','strava_expires_at');")
	# ── with creds present, auth reaches the paste prompt and then hits EOF —
	# `stdin_closed`, the code whose purpose is telling an UNATTENDED caller there
	# was no terminal, so the one most likely to be parsed rather than read.
	# stdout ALONE, deliberately: `sh!` merges streams elsewhere in this file, which
	# would hide the defect (the bytes were always present, on the wrong channel).
	# 2>/dev/null is what makes this check able to fail.
	creds = "env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret STRIDE_API_BASE=http://127.0.0.1:1 HOME='${ctx.home}'"
	auth_stdout = Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null"))
	check!("auth --json puts nothing but the envelope on stdout", Str.starts_with(auth_stdout, "{") and Str.ends_with(auth_stdout, "}"))?
	# ...and it is ONE line, which `starts_with {` alone does not establish: a
	# prompt written without a newline puts the envelope on its row and the
	# whole thing still ends in `}`. This is what `| tail -1 | jq` depends on.
	check!("...on one line, so `tail -1 | jq` parses it", Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null | wc -l | tr -d ' '")) == "1")?
	check!("...carrying the code that says why", Str.contains(auth_stdout, "stdin_closed"))?
	check!("...and it survives jq, which is the whole point", Str.trim(sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>/dev/null | tail -1 | jq -r '.error.code' 2>&1")) == "stdin_closed")?
	# the prose is not DELETED, only moved — a human running --json still needs to know
	# what to paste. Asserting its presence on stderr is what separates "moved" from
	# "suppressed", and a fix that just dropped the lines would pass every check above.
	auth_stderr = sh!("${creds} STRIDE_FORMAT=json '${ctx.bin}' auth < /dev/null 2>&1 1>/dev/null")
	check!("...while the paste instructions moved to stderr rather than vanishing", Str.contains(auth_stderr, "Copy the whole address") and Str.contains(auth_stderr, "code:"))?
	# HUMAN mode is unchanged: the instructions are this command's primary output there,
	# so they stay on stdout. Without this, "move the prose to stderr" unconditionally
	# would pass everything above and leave `stride auth` printing nothing to a human.
	auth_human = sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null")
	check!("...and human mode still prints the instructions on stdout", Str.contains(auth_human, "Copy the whole address"))?
	# ...as LINES, which `Str.contains` cannot see. Writing human mode with
	# `Stdout.write!` instead of `Stdout.line!` welds the whole screen into one
	# string — the authorize URL fused to the `2)` that follows it, so the
	# manual fallback the flow depends on is not even selectable as a URL.
	# Presence on a channel and legibility are different properties.
	#
	# EXACT, not a floor: a floor leaves mutants alive in the slack. Welding
	# only the second instruction block gives one line fewer, and turning
	# `human_write!`'s human branch into `Stdout.line!` — which takes the prompt
	# off the row the user types on — gives one more. This is a fixed block of
	# prose, not a growing tally, so the count changes only when someone edits
	# the screen, which is exactly when a look is wanted.
	check!("...as separate lines, not one welded string, and not one line more", Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | wc -l | tr -d ' '")) == "8")?
	check!("...with the authorize URL alone on its own line, since it is the manual fallback", Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | grep -c '^   https://www.strava.com/oauth/authorize' | tr -d ' '")) == "1")?
	# ...and the instruction numbered 1 comes first. The exact line count pins welding and
	# splitting and says nothing about ORDER: swapping the two numbered blocks keeps it at
	# 8, keeps the URL alone on its line, keeps every `contains` true — and puts "Click
	# Authorize in the browser tab that just opened (URL below if it didn't)" BELOW the URL
	# it points at.
	check!("...and the steps are in order, which a line count cannot see", Str.starts_with(Str.trim(sh!("${creds} STRIDE_FORMAT=human '${ctx.bin}' auth < /dev/null 2>/dev/null | head -1")), "1) "))?
	# ── the browser gate itself, in BOTH directions: `just test` must
	# open no browser tab, and a real user must get one.
	#
	# A stub `open` on PATH in a throwaway dir, touching a marker. `open` is
	# what `open_browser!` tries first and it succeeds, so `xdg-open` is never
	# reached.
	stub = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	_ = sh!("printf '#!/bin/sh\\ntouch \"${stub}/opened\"\\n' > '${stub}/open'; chmod +x '${stub}/open'")
	# Each probe reports the marker AND a word proving the binary actually ran, because
	# "no browser opened" is also what a command that never started looks like. The first
	# cut single-quoted `PATH="${stub}:$PATH"`, so sh took `$PATH` literally, `env` was not
	# on the path, the invocation failed — and the loopback probe passed anyway, on exactly
	# that vacuity. The real-base probe failing is the only reason it was noticed.
	check!("a loopback token endpoint opens no browser — nothing on this machine is authorizing", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" ${creds} '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "quiet")?
	# ...and `localhost`, the OTHER spelling the gate accepts and the suite never uses.
	# Every base string in this repo is `127.0.0.1` — the mock instances in the justfile
	# and the one above — so deleting the `localhost` disjunct was fully green while a
	# contributor pointing a mock at `localhost:8799`, a spelling `api_base_allowed`
	# explicitly permits, got a browser tab per run.
	check!("...and the localhost spelling of loopback too, which no fixture otherwise uses", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret STRIDE_API_BASE=http://localhost:1 HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "quiet")?
	# ...and the half that matters more, because the inversion passed everything else: a
	# REAL base must still open one. Without this, "never open a browser" is green.
	check!("...while a real base still does, which is the whole flow", Str.trim(sh!("rm -f '${stub}/opened'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { [ -e '${stub}/opened' ] && echo opened || echo quiet; } || echo 'auth did not run'")) == "opened")?
	# ...and the xdg-open FALLBACK. The b_auth! invocations all use the loopback base,
	# so the gate returns early for them, and probe 2 supplies a working `open`, so
	# nothing else in the suite reaches this arm on any platform, and it is the arm
	# carrying the documented hang hazard.
	#
	# A stub `open` that EXITS 1 drives it, with no PATH surgery beyond what is already
	# here — `open_browser!` tries `open` first and falls through on Err.
	_ = sh!("printf '#!/bin/sh\\nexit 1\\n' > '${stub}/open'; printf '#!/bin/sh\\ntouch \"${stub}/xdg\"\\n' > '${stub}/xdg-open'; chmod +x '${stub}/open' '${stub}/xdg-open'")
	# The stub is touched by a process this command SPAWNS, so its appearance
	# is concurrent with the command's own exit: a fixed sleep is a race whose
	# margin any change to startup cost can erase. Poll to a ceiling instead -
	# the assertion is unchanged, only the waiting is.
	check!("...and a failing `open` falls through to xdg-open, the arm nothing else reaches", Str.trim(sh!("rm -f '${stub}/xdg'; PATH=\"${stub}:$PATH\" env STRAVA_CLIENT_ID=e2e-id STRAVA_CLIENT_SECRET=e2e-secret HOME='${ctx.home}' '${ctx.bin}' auth < /dev/null 2>&1 | grep -qi 'stdin closed' && { i=0; while [ $i -lt 50 ] && [ ! -e '${stub}/xdg' ]; do sleep 0.1; i=$((i+1)); done; [ -e '${stub}/xdg' ] && echo fellthrough || echo quiet; } || echo 'auth did not run'")) == "fellthrough")?
	_ = sh!("rm -rf '${stub}'")
	Ok({})
}

# ── power zones: watt ranges from the DERIVED ride FTP (190, from b_seed_analyze!'s
# 200W stream). Runs after seed+analyze so a derived FTP exists. ──────────────────────
# ── the first run: every message a new athlete meets before setup has run
# points to `stride setup`. Each state lives in a throwaway HOME: no database
# at all, a database with nothing in it, and one holding a single ride. No
# Strava client credential is in the environment, and the API base is a port
# nothing listens on, so no check can reach the network.
b_first_run! : Ctx => Try({}, _)
b_first_run! = |ctx| {
	run = |home, args| "env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET HOME='${home}' STRIDE_API_BASE=http://127.0.0.1:1 STRIDE_FORMAT=human '${ctx.bin}' ${args}"
	none = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	nodb = sh!("${run(none, "summary")} 2>/dev/null")
	check!("no database: the message points to `stride setup`, which creates it", Str.contains(nodb, "run `stride setup`: it creates the database"))?
	check!("...and the envelope keeps its code", Str.contains(sh!("${run(none, "summary --json")} 2>/dev/null"), "\"code\":\"no_database\""))?
	help = sh!("${run(none, "--help")} 2>/dev/null")
	check!("the help's first-run stanza names `stride setup`, not a hand-run auth", Str.contains(help, "Run `stride setup` in a terminal") and !(Str.contains(help, "STRAVA_CLIENT_ID=")))?
	_ = sh!("rm -rf '${none}'")
	empty = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	_ = stride!(ctx.bin, empty, ["init"])
	one = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	_ = stride!(ctx.bin, one, ["init"])
	_ = sql!("${one}/.stride/db.sqlite", "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,max_hr) VALUES (7590,'first ride','Ride','${ctx.d1}T07:00:00Z',3600,30000.0,140,176);")
	state! = |label, home| {
		sync = sh!("${run(home, "sync")} 2>/dev/null")
		check!("${label}: sync before Strava is connected points to `stride setup`", Str.contains(sync, "run `stride setup`") and !(Str.contains(sync, "`stride auth`")))?
		check!("${label}: ...and keeps the code not_authenticated", Str.contains(sh!("${run(home, "sync --json")} 2>/dev/null"), "\"code\":\"not_authenticated\""))?
		summary = sh!("${run(home, "summary")} 2>/dev/null")
		check!("${label}: summary with no zones points to `stride setup`, offering no example value", Str.contains(summary, "Run `stride setup`") and no_example_value(summary))?
		plan = sh!("${run(home, "plan")} 2>/dev/null")
		check!("${label}: plan with no zones says the same", Str.contains(plan, "Run `stride setup`") and no_example_value(plan))?
		said = sh!("${run(home, "setup")} </dev/null 2>&1")
		rc = exit_status!("${run(home, "setup")} </dev/null >/dev/null 2>&1")
		check!("${label}: setup with no terminal exits non-zero (${rc}) and says how to run it", rc != "0" and Str.contains(said, "Run it in a terminal window") and Str.contains(said, "`stride setup --json`") and !(Str.contains(said, "`stride auth`")))?
		closed = sh!("${run(home, "setup")} <&- 2>&1")
		closed_rc = exit_status!("${run(home, "setup")} <&- >/dev/null 2>&1")
		check!("${label}: ...and with stdin closed outright, the same rather than internal_error (${closed_rc})", closed_rc != "0" and Str.contains(closed, "Run it in a terminal window") and !(Str.contains(closed, "unhandled failure")))?
		Ok({})
	}
	state!("empty database", empty)?
	state!("one ride", one)?
	# the help's one-number form stores the zones with no Strava connection
	# at all, which is the state an athlete who loaded an export is in
	keyed = sh!("${run(empty, "setup max_hr=180 --json")} 2>/dev/null | jq -r '.data.next_step'")
	check!("the zone help's own command stores the zones before any Strava step", Str.trim(keyed) == "strava_app" and Str.trim(sql!("${empty}/.stride/db.sqlite", "SELECT value FROM config WHERE key='hr_z4_max';")) != "")?
	# the walk stopped mid-way, at the zones it proposes from the ride, meets
	# the same end of input
	_ = sql!("${one}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','1'),('strava_client_secret','shh'),('strava_access_token','a'),('strava_refresh_token','r'),('strava_expires_at','9999999999'),('timezone','America/Chicago'),('last_sync_epoch','1');")
	mid = sh!("${run(one, "setup")} </dev/null 2>&1")
	mid_rc = exit_status!("${run(one, "setup")} </dev/null >/dev/null 2>&1")
	check!("one ride: setup at the zones step with no terminal exits non-zero (${mid_rc}) and says how to run it", mid_rc != "0" and Str.contains(mid, "heart rate") and Str.contains(mid, "Run it in a terminal window") and !(Str.contains(mid, "`stride auth`")))?
	_ = sh!("rm -rf '${empty}' '${one}'")
	# at the authorize step the walk would open the browser and wait on a
	# loopback listener for the redirect: with no terminal it stops before
	# either. The API base is Strava's own, since a loopback one opens no
	# browser at all, but nothing reaches it: no step before the code makes
	# a request, and `open` and `xdg-open` are stubs that record a call.
	auth = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	_ = stride!(ctx.bin, auth, ["init"])
	_ = sql!("${auth}/.stride/db.sqlite", "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_client_id','e2e-id'),('strava_client_secret','e2e-secret');")
	_ = sh!("mkdir -p '${auth}/stub'; for p in open xdg-open; do printf '#!/bin/sh\\ntouch \"${auth}/opened\"\\n' > '${auth}/stub/'$p; chmod +x '${auth}/stub/'$p; done")
	at_auth = "env -u STRAVA_CLIENT_ID -u STRAVA_CLIENT_SECRET -u STRIDE_API_BASE -u SSH_CONNECTION -u SSH_TTY PATH=\"${auth}/stub:$PATH\" HOME='${auth}' STRIDE_FORMAT=human perl -e 'alarm 30; exec @ARGV' '${ctx.bin}' setup"
	auth_rc = exit_status!("${at_auth} </dev/null >'${auth}/out' 2>&1")
	auth_out = sh!("cat '${auth}/out'; [ -e '${auth}/opened' ] && echo BROWSER-OPENED")
	check!("setup at the authorize step with no terminal exits 1 (${auth_rc}) before opening a browser", auth_rc == "1" and Str.contains(auth_out, "Run it in a terminal window") and !(Str.contains(auth_out, "BROWSER-OPENED")))?
	# ...and the human screen a key=value call prints there names no payload field
	keyed_human = sh!("${run(auth, "setup threshold_hr=150")} 2>/dev/null")
	check!("a human setup call answers in plain words, naming no payload field", Str.contains(keyed_human, "next: authorize") and Str.contains(keyed_human, "Run `stride setup` in a terminal") and !(Str.contains(keyed_human, "authorize_url")))?
	_ = sh!("rm -rf '${auth}'")
	Ok({})
}

# true when no zone key or setup key in `s` is followed by a number: a value
# printed beside a key reads as advice
no_example_value : Str -> Bool
no_example_value = |s| {
	keys = ["threshold_hr=", "max_hr=", "hr_z1_max ", "hr_z2_max ", "hr_z3_max ", "hr_z4_max "]
	digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
	!(List.any(keys, |k| List.any(digits, |d| Str.contains(s, "${k}${d}"))))
}

b_pz! : Ctx => Try({}, _)
b_pz! = |ctx| {
	check!("pz has 7 power zones", strjq!(ctx, ["pz"], ".data.zones | length") == "7")?
	check_near!("pz z4 lo ~173 (FTP 190)", sfloat(strjq!(ctx, ["pz"], ".data.zones[3].lo_w")), 172.9, 1.0)?
	check_near!("pz z4 hi ~200 (FTP 190)", sfloat(strjq!(ctx, ["pz"], ".data.zones[3].hi_w")), 199.5, 1.0)?
	check!("pz z1 opens at 0", strjq!(ctx, ["pz"], ".data.zones[0].lo_w") == "0")?
	check!("pz z7 open above (hi 0)", strjq!(ctx, ["pz"], ".data.zones[6].hi_w") == "0")?
	Ok({})
}

# ── config set/get: local key-value store. FTP keys are REFUSED (ADR 0005 — derived from
# power history, never configured). Everything else round-trips except two classes:
# validated keys reject malformed values (exponent zone bounds, an out-of-range or signed
# utc_offset_minutes), asserted in this function; and secret keys store but read back
# redacted, asserted in b_cred_safety! rather than here. ──────────────────────────────
b_config_ftp! : Ctx => Try({}, _)
b_config_ftp! = |ctx| {
	# FTP is DERIVED (ADR 0005): setting it must be refused, not silently
	# stored. A confirmation such as "ftp_ride = 195" would confirm a value the
	# engine never reads.
	set_out = stride!(ctx.bin, ctx.home, ["config", "set", "ftp_ride", "195"])
	check!("setting a derived key is refused", Str.contains(set_out, "derived_key"))?
	check!("refusal explains where FTP comes from", Str.contains(set_out, "power history"))?
	check!("reading a derived key is refused too", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "ftp_ride"]), "derived_key"))?
	# a numeric key is validated at the WRITE. Narrowing only the READ made
	# `config set hr_z1_max 1.18e2` succeed, echo back, and then report missing_config --
	# a stored value that parses nowhere, which is the same trap as one read nowhere.
	# `utc_offset_minutes +330` is the silent version: read back as UTC instead of +05:30.
	check!("a numeric key refuses exponent notation at set time", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", "1.18e2"]), "bad_value"))?
	# "+330" parses as an integer elsewhere but the READ in Db.roc does not accept it,
	# which is why the refusal has to live at the write.
	# the write gate must accept exactly what the READ can parse. It checked syntax only,
	# so an overflowing but well-formed integer stored fine and then failed every read --
	# a value permanently ignored, which is the trap this gate exists to prevent. Only the
	# INT side is pinned: I64 overflows at 19 digits, which a human can fat-finger, while
	# F64 needs 300+ and a literal that long says nothing a reader would learn from.
	check!("a value too large for the reader is refused at the write", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "utc_offset_minutes", "99999999999999999999"]), "bad_value"))?
	check!("...and refuses a leading +, which this narrowing would otherwise coalesce to 0", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "utc_offset_minutes", "+330"]), "bad_value"))?
	check!("...while the plain forms still store", strjq!(ctx, ["config", "set", "hr_z1_max", "118.5"], ".data.value") == "118.5")?
	check!("...and a free-text key is untouched by the rule", strjq!(ctx, ["config", "set", "timezone", ctx.tz], ".data.value") == ctx.tz)?
	# a LEGACY row -- written by SQL, as one written before the write-side
	# validation existed would be -- must be reported, not coalesced. `+330` parsed fine
	# on both compiler pins, so this is exactly what an athlete could have stored.
	_ = sql!(ctx.db, "DELETE FROM config WHERE key='timezone'; INSERT OR REPLACE INTO config VALUES ('utc_offset_minutes','+330');")
	check!("an unreadable stored offset is named, not silently UTC", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "not a whole number"))?
	check!("...and it fails time_ok rather than passing as a UTC setting", strjq!(ctx, ["doctor"], ".data.time_ok") == "false")?
	_ = sql!(ctx.db, "UPDATE config SET value='-300' WHERE key='utc_offset_minutes';")
	check!("...while a readable one still resolves", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "fixed offset -05:00"))?
	# an unreadable HR zone is NOT missing_config: the key is present and config get
	# echoes it, so telling the athlete to set it sends them to the wrong place
	_ = sql!(ctx.db, "DELETE FROM config WHERE key='utc_offset_minutes'; UPDATE config SET value='1.18e2' WHERE key='hr_z1_max';")
	check!("an unreadable zone bound says unreadable, not missing", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "unreadable_config"))?
	# ...and doctor's GLOBAL-key arm, the third of its three, reached from the same state.
	# `plan` exits 1 here; doctor degrades and names the key, which is the asymmetry the
	# schema describes.
	check!("doctor degrades on an unreadable GLOBAL zone key too", Str.contains(stride!(ctx.bin, ctx.home, ["doctor"]), "hr_z1_max is set to '1.18e2'"))?
	_ = sql!(ctx.db, "UPDATE config SET value='118' WHERE key='hr_z1_max';")
	# the PER-SPORT variant: an unreadable override silently used the global ceiling, so
	# the athlete's sport zones were ignored with nothing to see. Absent still falls back
	# -- that is designed -- so the next two lines pin both halves.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config VALUES ('hr_z2_max_soccer','1.5e2');")
	check!("an unreadable per-sport zone is refused, not silently globalised", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "unreadable_config"))?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key='hr_z2_max_soccer';")
	check!("...while an ABSENT per-sport zone still falls back to the global", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "\"computed\":"))?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])

	# the trap this closes: a db from before FTP was derived still holds an ftp_ride row.
	# Setting is refused, so only a LEGACY row can exist — and it must not be echoed back.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('ftp_ride','999');")
	legacy = stride!(ctx.bin, ctx.home, ["config", "get", "ftp_ride"])
	check!("a LEGACY stored value is not echoed", !(Str.contains(legacy, "999")))?
	check!("legacy read explains why", Str.contains(legacy, "derived_key"))?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key='ftp_ride';")

	# a configurable key still round-trips normally
	# config set success is now a JSON envelope for tools (matching the refusal path) —
	# assert the envelope, and the human line separately
	check!("config set emits the JSON envelope", strjq!(ctx, ["config", "set", "timezone", ctx.tz], ".data.value") == ctx.tz)?
	check!("config set human line", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz]), "timezone = ${ctx.tz}"))?
	check!("value stored + read back (human)", Str.trim(stride_human!(ctx.bin, ctx.home, ["config", "get", "timezone"])) == ctx.tz)?
	# ── explicit format flags: the flag beats the environment, works in
	# any argv position, last flag wins. stride_env! pins STRIDE_FORMAT so each
	# check is a real precedence fight. STRIDE_FORMAT is the ONLY
	# environment input to the mode — no other variable, whatever a harness
	# exports, may produce machine output.
	#
	# `env -u`, not the stride_env! helper: Cmd.env can only SET, and
	# STRIDE_FORMAT="" lands in the Ok arm of json_mode! and short-circuits
	# before any fallback, so a fallback on another variable (AGENT, which this
	# check sets) could not fail the check.
	ambient_sh = "env -u STRIDE_FORMAT AGENT=1 CI=true TERM=dumb CLAUDECODE=1 HOME='${ctx.home}' '${ctx.bin}' config get timezone"
	check!("no ambient variable selects JSON", !(Str.contains(sh!(ambient_sh), "schema_version")))?
	check!("...only the flag does, with the environment saying nothing", Str.contains(sh!("${ambient_sh} --json"), "schema_version"))?
	check!("--json beats STRIDE_FORMAT=human", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--json"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
	check!("--human beats STRIDE_FORMAT=json", !(Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--human"], [("STRIDE_FORMAT", "json")]), "schema_version")))?
	check!("flag position is free (before the subcommand)", Str.contains(stride_env!(ctx.bin, ctx.home, ["--json", "config", "get", "timezone"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
	check!("last flag wins", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--human", "--json"], [("STRIDE_FORMAT", "human")]), "schema_version"))?
	check!("args survive the strip (value intact)", Str.contains(stride_env!(ctx.bin, ctx.home, ["config", "get", "timezone", "--json"], [("STRIDE_FORMAT", "human")]), ctx.tz))?
	# `--` ends flag parsing, proven by ROUND TRIP rather than by absence: the
	# literal "--json" must land in the database as the skip reason, and the
	# requested format must survive the escape. Asserting only that the output is
	# neither JSON nor the config value passes against help text, and would pass
	# with `--` unimplemented.
	term_sess = Str.trim(strjq!(ctx, ["week", "add", "2099-06-06", "endurance", "terminator probe", "r"], ".data.id"))
	term_out = stride_env!(ctx.bin, ctx.home, ["--json", "skip", term_sess, "--", "--json"], [("STRIDE_FORMAT", "human")])
	check!("`--` protects a literal flag argument", Str.trim(sql!(ctx.db, "SELECT COALESCE(skipped_reason,'') FROM planned_sessions WHERE id = ${term_sess};")) == "--json")?
	check!("...and the requested format still wins", Str.contains(term_out, "schema_version"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${term_sess};")
	check!("config get json value", strjq!(ctx, ["config", "get", "timezone"], ".data.value") == ctx.tz)?
	# `nope` is not a key stride reads, and that is a different fact from
	# "this key is empty". Answering `not_set` for both would read as "the key
	# is fine, just empty" and send the reader to `config set nope <value>` — a
	# write nothing ever reads back. The pair below separates them, and BOTH
	# halves are load-bearing: the `unknown_key` check alone passes if
	# `known_key` returns False for everything, and the `not_set` check alone
	# passes if it returns True for everything.
	check!("config get unknown_key error on a key stride does not read", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "nope"]), "unknown_key"))?
	# ...and a key it DOES read, spelled right, is not swept in with it. `strava_reads_day`
	# is recognised and unwritten on this fixture, so this is the recognised-but-unset half
	# with no setup of its own.
	check!("...while a recognised key with no value is still not_set", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_reads_day"]), "not_set"))?
	# the per-sport zone family is a PATTERN, not a listed name — `hr_z2_max_ride` is never
	# written anywhere in the source, so a known-key set built by grepping for literals
	# would reject it and break a form the engine actually supports (ReportHealth counts
	# these with `key GLOB 'hr_z[1-4]_max_?*'`).
	check!("...and a per-sport zone override is recognised, not unknown", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z2_max_ride"]), "not_set"))?
	# a secret has to be recognised too: the read path REDACTS it, and it can only redact a
	# key it admits exists. Answering unknown_key here would leak that judgement instead.
	check!("...and a secret is recognised (redaction needs the key to exist)", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_access_token"]), "not_set"))?
	# ...but a TYPO of one is not. `known_key` borrowing `is_secret` fails here:
	# that `_token`/`_secret` suffix rule is deliberately fail-OPEN so an
	# unlisted future secret is still redacted — so every misspelling of a credential key
	# would answer "(not set)", the case this pins, in the family where
	# following that advice means pasting a real secret under a key nothing reads.
	check!("...while a TYPO of a secret is not recognised", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "strava_acess_token"]), "unknown_key"))?
	# ...and the same for the zone family, whose pattern must be exactly
	# `hr_z[1-4]_max_?*`; a looser `starts_with("hr_z") and contains("_max")` lets typos in.
	check!("...and a mistyped zone key is not recognised either", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z1_maxx"]), "unknown_key") and Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "hr_z9_max"]), "unknown_key"))?
	# ── the WRITE half. Guarding only `config get` is worse than guarding neither: the
	# CLI would confirm a write and then deny the key existed. Both verbs, one predicate.
	check!("config set refuses an unknown key rather than storing it", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", "America/Chicago"]), "unknown_key"))?
	check!("...and stores nothing, so get and set cannot disagree", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'timezon';")) == "0")?
	check!("...while a real key still writes", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max_ride", "155"]), "hr_z2_max_ride"))?
	# ...and it can be REMOVED, which is the case this pins: `config set
	# hr_z2_max_ride ""` answered `bad_value` (numeric_key calls `hr_z*` Decimal),
	# so sqlite3 was the only way to drop a per-sport override — and setting it to
	# the global value instead PINS the number, stopping later global changes from
	# propagating.
	# The MESSAGE is asserted on the branch that distinguishes it from a global
	# bound: both are zone keys, and one sentence for both ("stride will fall back
	# to its default") is true for one and false for the other.
	unset_out = stride!(ctx.bin, ctx.home, ["config", "unset", "hr_z2_max_ride"])
	check!("a per-sport override can be REMOVED, which `config set <key> \"\"` could not do", Str.contains(unset_out, "\"removed\":true"))?
	check!("...and the row is gone, not emptied", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'hr_z2_max_ride';")) == "0")?
	# Stored first: an absent key takes the not-stored branch, so the message under
	# test would never render and the check would assert the global-bound wording
	# against "was not stored".
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z3_max_ride", "165"])
	check!("...and it says the global applies again, not that a default does", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "hr_z3_max_ride"]), "global bound applies"))?
	# ...and the CLIENT-credential branch: `strava_client_id` must not fall to
	# the catch-all, whose "will re-fetch it as needed" is false for it — the
	# next sync asks the user to supply it by hand — and must say what its
	# sibling says. Both members are asserted, because the two are routed
	# separately.
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_id", "probe-id"])
	check!("removing a client credential says the user must supply it, not that stride will", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "strava_client_id"]), "until you supply it again"))?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_secret", "probe-secret"])
	check!("...and its sibling says the same thing", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "strava_client_secret"]), "until you supply it again"))?
	# ...and the SESSION credential that is not a secret: `strava_expires_at` is
	# the third member of the trio `auth` writes in one statement, but
	# `secret_keys` holds two (a timestamp is deliberately not redacted), and that
	# gap put it on the catch-all. `Strava.roc` reads it through the same
	# `token_field!` that maps a missing row to NotAuthed, so removing it breaks
	# sync exactly as removing the token does.
	# Probed in a scratch HOME: dropping this key in the shared fixture would leave
	# the suite's auth state at whatever the probe ended on.
	expires_msg = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; HOME=$h '${ctx.bin}' config set strava_expires_at 1 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config unset strava_expires_at 2>&1 | head -1"))
	check!("removing the session expiry says stride is no longer authenticated, as removing the token does", Str.contains(expires_msg, "no longer authenticated"))?
	# ...and the per-sport branch's OTHER half. "the global bound applies to this sport
	# again" is true only when a global bound exists; with none set, `summary` and `analyze`
	# answer `missing_config`, which is the opposite of a fallback. The check above pins the
	# PRESENT case against the fixture, which sets all four globals; a fresh HOME has none,
	# so the two together cover both sides of the condition rather than one.
	no_global_msg = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; HOME=$h '${ctx.bin}' config set hr_z2_max_ride 155 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config unset hr_z2_max_ride 2>&1 | head -1"))
	check!("...and with no global set it says so, instead of promising a fallback that is not there", Str.contains(no_global_msg, "no global bound is set"))?
	# ── The routing table itself, ENUMERATED from `Config.plain_keys` +
	# `Config.secret_keys` rather than named here: a hand-written check can only
	# name keys its author thought of, and the member that is missed is by
	# definition the one nobody thought of.
	#
	# `probed` is asserted, not just `unrouted`: if the awk range stops
	# matching, the loop runs zero times and `unrouted=0` is the same answer a
	# fully-routed build gives. The extraction is `"[^\"]*"`, which has no
	# alphabet to be wrong about: a character class without digits would drop a
	# member carrying one before `probed` counted it, and dropping one while
	# adding none leaves the count where it was. `config set` discards its exit
	# code, and a key never stored answers "was not stored, so there was nothing
	# to remove" — no routing sentence, scored as ROUTED — so `unseeded` is
	# asserted at 0: the probe must prove it could speak before its silence
	# counts.
	unset_sweep = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; { awk '/plain_keys = \\[/,/\\]/' src/cli/Config.roc; awk '/secret_keys = \\[/,/\\]/' src/cli/Config.roc; } | grep -o '\"[^\"]*\"' | tr -d '\"' > $h/keys; n=0; u=0; z=0; while read -r k; do n=$((n+1)); case \"$k\" in units) v=metric;; strength_log_weight) v=total;; *) v=7;; esac; HOME=$h '${ctx.bin}' config set \"$k\" \"$v\" >/dev/null 2>&1; m=$(HOME=$h '${ctx.bin}' config unset \"$k\" 2>&1 | head -1); case \"$m\" in *'starts refusing'*) u=$((u+1));; esac; case \"$m\" in *'was not stored'*) z=$((z+1));; esac; done < $h/keys; echo \"probed=$n unrouted=$u unseeded=$z\""))
	check!("every LISTED config key reaches a routed `config unset` branch, enumerated from Config.roc", unset_sweep == "probed=21 unrouted=0 unseeded=0")?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max_ride", "155"])
	# ── bare `config` lists what is set. Its first job is answering "which config do I
	# have?", which nothing did; its second is being the source `just schema-check` fills
	# `config get <key>` from, so that recipe can no longer skip on a stale literal.
	conf_list = strjq!(ctx, ["config"], "[.data.keys[].key] | join(\",\")")
	check!("bare config lists the key just written", Str.contains(conf_list, "hr_z2_max_ride"))?
	check!("...and the timezone the harness set", Str.contains(conf_list, "timezone"))?
	# a listing that returns every key regardless of value would pass the two checks above
	check!("...but not a key with no row", !(Str.contains(conf_list, "last_sync_epoch")))?
	# ...and not a key whose ROW EXISTS but is empty, which is a different
	# filter (`WHERE COALESCE(value,'') <> ''`) and the only check on it: every
	# other key here is either present-with-a-value or absent entirely. An empty
	# row is exactly what `config get` calls `not_set`, so listing it would make
	# the two commands contradict each other.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('utc_offset_minutes', '');")
	check!("...nor a key whose row exists but holds no value", !(Str.contains(strjq!(ctx, ["config"], "[.data.keys[].key] | join(\",\")"), "utc_offset_minutes")))?
	check!("...which is the same key config get calls not_set, so the two agree", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "not_set"))?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'utc_offset_minutes';")
	# VALUES are never in the listing — a listing that carried them would be one command
	# dumping every secret, going around the redaction `config get` enforces per key
	conf_raw = stride!(ctx.bin, ctx.home, ["config"])
	check!("...and no values, so it cannot become a credential dump", !(Str.contains(conf_raw, "America/")))?
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_access_token', 'sekrit-e2e');")
	conf_sec = stride!(ctx.bin, ctx.home, ["config"])
	check!("...naming a set secret without printing it", Str.contains(conf_sec, "strava_access_token") and Str.contains(conf_sec, "\"redacted\":true") and !(Str.contains(conf_sec, "sekrit-e2e")))?
	# ── rows the binary does not read are MARKED, not hidden. Filtering them instead
	# makes a leftover (`config set timezon x` once succeeded) unreadable,
	# unwritable AND unlistable — visible only to sqlite3. For an issue about a row nothing
	# reads, turning a visible dead row into an invisible one is the wrong direction.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('timezon', 'left over from before #254'), ('ftp_ride', '243');")
	check!("...while a row for a key stride does not read is SHOWN, marked unrecognised", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"timezon\") | .status] | join(\",\")") == "unrecognised")?
	# ...and the derived family gets its own marker rather than being lumped in. These are
	# the rows most likely to be on a real database, and `config get` has a better answer
	# for them than "unrecognised" — this is the listing agreeing with that answer.
	check!("...and a derived key is marked derived, not unrecognised", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"ftp_ride\") | .status] | join(\",\")") == "derived")?
	check!("...while a key the user sets is marked settable", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"timezone\") | .status] | join(\",\")") == "settable")?
	# ...and stride's OWN bookkeeping is a fourth state, not lumped in with the user's.
	# The listing marked all twelve read keys the same, so a reader could not tell which
	# four were theirs — while the `unknown_key` refusal beside it drew exactly that line.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', '1700000000');")
	check!("...and stride's own bookkeeping is marked managed, not settable", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"last_sync_epoch\") | .status] | join(\",\")") == "managed")?
	# ...and the human line carries the marker too, so the terminal reader sees
	# it. THREE arms: with only two, swapping the un-marked branch from
	# `settable` to `derived` passes while the derived rows lose their marker
	# and every settable key gains a noise suffix.
	conf_human = stride_human!(ctx.bin, ctx.home, ["config"])
	check!("...and the human listing marks an unrecognised row", Str.contains(conf_human, "timezon  (unrecognised, stride does not read it)"))?
	check!("...and a derived one", Str.contains(conf_human, "ftp_ride  (derived from your power history)"))?
	check!("...and leaves a settable key unmarked, which is what makes a marker mean anything", Str.contains(conf_human, "\ntimezone\n") or Str.starts_with(conf_human, "timezone\n"))?
	# ...and a marked row can be REMOVED, which is what makes marking honest:
	# refusing every write left a leftover unreachable — unreadable, unwritable,
	# unlistable — with sqlite3 the only way out.
	#
	# `config unset`, not `config set <key> ""`: that gesture meant THREE things by
	# key class (removal / bad_value / an empty WRITE that left a token row reading
	# as SET, costing sync a request to be told 401), and its removal payload
	# failed config.json's required `value`. One verb, one shape, own schema.
	# It DELETES rather than storing "": `numeric_key` calls `hr_z*` Decimal so an
	# empty value was refused, and `Analyze.load_config!` requires every `hr_z*`
	# key to parse as F64, so an empty row does not sit inert — it kills analyze.
	check!("...and clearing an unrecognised row is allowed", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "timezon"]), "\"removed\":true"))?
	check!("...which DELETES it rather than emptying it, so nothing can choke on the row", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'timezon';")) == "0")?
	check!("...and it reaches the zone misspellings, which an empty write could not", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "hr_z1_maxx"]), "\"removed\""))?
	# ...and the DERIVED family, which `is_derived` refuses on set but unset must
	# reach. Those are the rows the schema itself calls most likely to be on a real
	# database.
	check!("...and a derived row, which derived_key refused before it", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "ftp_ride"]), "\"removed\":true"))?
	check!("...leaving it gone rather than emptied", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'ftp_ride';")) == "0")?
	# ...while it is not an ENTRANCE. An empty write was `INSERT OR REPLACE`, so
	# `config set qwertyuiop ""` CREATED a row for a key that never existed — invisible in
	# the listing, unreadable by `config get`. The CLI could manufacture exactly the class
	# of row the marking exists to expose.
	check!("...and removing a key that was never there creates nothing", Str.contains(stride!(ctx.bin, ctx.home, ["config", "unset", "qwertyuiop"]), "\"removed\":false"))?
	check!("...and really creates nothing", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM config WHERE key = 'qwertyuiop';")) == "0")?
	check!("...while a NON-empty write to an unrecognised key is still refused", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", "again"]), "unknown_key"))?
	# ...and an empty value is refused for EVERY key class, not just the ones stride
	# reads.
	check!("...and an empty value is refused for EVERY key class now, pointing at the verb that removes", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "hr_z1_max", ""]), "config unset hr_z1_max") and Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "timezon", ""]), "config unset timezon"))?
	# `SELECT value`, not `COUNT(*)`. The count cannot see a VALUE, so it passes
	# on a build where the refusal ALSO writes `value=''`, leaving the row
	# reading `hr_z1_max|`.
	check!("...and it leaves the row it refused to write alone, value intact", Str.trim(sql!(ctx.db, "SELECT COALESCE(value,'(null)') FROM config WHERE key = 'hr_z1_max';")) != "" and Str.trim(sql!(ctx.db, "SELECT COALESCE(value,'(null)') FROM config WHERE key = 'hr_z1_max';")) != "(null)")?
	# ── the two cell shapes `Sqlite.str` cannot decode, both reachable because
	# `value` is TEXT with no NOT NULL and TEXT affinity converts INTEGER and REAL
	# but not blobs. Each answered `internal_error` about a fault that is entirely
	# the data, and each made `config get` disagree with the listing.
	# NULL is the half the first CAST missed: `CAST(NULL AS TEXT)` is still NULL,
	# so only the COALESCE closes it — dropping it from Db.config_get! was green.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('utc_offset_minutes', NULL);")
	check!("a NULL config cell reads as not_set, not as an engine bug", Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "not_set"))?
	check!("...and the listing agrees it is not set", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"utc_offset_minutes\")] | length") == "0")?
	_ = sql!(ctx.db, "UPDATE config SET value = X'00FF' WHERE key = 'utc_offset_minutes';")
	check!("...and a BLOB cell reports as data rather than an unhandled failure", !(Str.contains(stride!(ctx.bin, ctx.home, ["config", "get", "utc_offset_minutes"]), "internal_error")))?
	check!("...which the listing also shows, so the two cannot disagree", strjq!(ctx, ["config"], "[.data.keys[] | select(.key == \"utc_offset_minutes\")] | length") == "1")?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'utc_offset_minutes';")
	# SORTED, which the schema states in prose and only this check validates.
	# schema-check takes the first settable-or-managed entry as its filler, so
	# an unsorted listing makes that filler depend on SQLite's rowid order. This
	# is the only guard on `ORDER BY key`.
	check!("...and the listing is sorted, which schema-check's filler choice depends on", strjq!(ctx, ["config"], "[.data.keys[].key] == ([.data.keys[].key] | sort)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key IN ('hr_z2_max_ride', 'strava_access_token', 'timezon', 'ftp_ride', 'last_sync_epoch', 'hr_z1_maxx');")
	# delete the row rather than storing "" — not because they differ (Db.roc collapses
	# both to NoTz, and doctor reports the same UTC fallback for each; that equivalence
	# is pinned in b_doctor!) but because an absent row is the state a fresh install is
	# actually in.
	_ = sql!(ctx.db, "DELETE FROM config WHERE key='timezone';")
	# ...and ASSERT the absent path, which nothing did before: the DELETE sat as the last
	# statement of this function with no observation of its effect, so it proved nothing
	# while still changing the clock for every check that followed. With no timezone and
	# no utc_offset_minutes, doctor must report the UTC fallback rather than an error.
	check!("absent timezone falls back to UTC, not an error", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "UTC") and strjq!(ctx, ["doctor"], ".data.time_ok") == "true")?
	# ...then put it back, because the harness is anchored to ${tz}: an absent row
	# leaves the binary on UTC and the two disagree for the rest of the run.
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])
	Ok({})
}

# ── credential safety: secrets never surface, db is owner-only ────────
b_cred_safety! : Ctx => Try({}, _)
b_cred_safety! = |ctx| {
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('strava_access_token','SECRETVAL123');")
	sec_out = stride!(ctx.bin, ctx.home, ["config", "get", "strava_access_token"])
	check!("secret key reports redacted", Str.contains(sec_out, "\"redacted\":true"))?
	check!("secret VALUE never appears", !(Str.contains(sec_out, "SECRETVAL123")))?
	# the SET path must not leak either: it must not echo the raw value back
	set_sec = stride!(ctx.bin, ctx.home, ["config", "set", "strava_client_secret", "SETSECRET456"])
	check!("set never echoes a secret", !(Str.contains(set_sec, "SETSECRET456")))?
	check!("set reports redacted", Str.contains(set_sec, "redacted"))?
	check!("secret was still stored", Str.trim(sql!(ctx.db, "SELECT value FROM config WHERE key='strava_client_secret';")) == "SETSECRET456")?
	perms = Str.trim(sh!("stat -c '%a' '${ctx.db}' 2>/dev/null || stat -f '%Lp' '${ctx.db}' 2>/dev/null"))
	check!("db is chmod 600", perms == "600")?
	# The WAL sidecar holds recently written pages, and the write just above put the Strava
	# client secret in one of them — so it needs the same protection as the db itself. The
	# directory is the real guarantee (nobody else can traverse into 0700), which is why it
	# is hardened BEFORE the schema runs and can create these files.
	dperms = Str.trim(sh!("stat -c '%a' '${ctx.home}/.stride' 2>/dev/null || stat -f '%Lp' '${ctx.home}/.stride' 2>/dev/null"))
	check!("the .stride directory is chmod 700", dperms == "700")?
	# "absent" is a real, correct outcome: SQLite removes the -wal file when the
	# last connection closes cleanly, so this cannot demand the file exist. Say
	# which case ran rather than defaulting a missing file to "600", which would
	# pass while checking nothing.
	wperms = Str.trim(sh!("if [ -f '${ctx.db}-wal' ]; then stat -c '%a' '${ctx.db}-wal' 2>/dev/null || stat -f '%Lp' '${ctx.db}-wal' 2>/dev/null; else echo absent; fi"))
	check!("the WAL sidecar is chmod 600 when present", wperms == "600" or wperms == "absent")?
	Ok({})
}

# ── seed + analyze: TSS ladder + daily_load to today ─────────────────
b_seed_analyze! : Ctx => Try({}, _)
b_seed_analyze! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,weighted_avg_watts,avg_watts) VALUES (101,'power ride','Ride','${ctx.d1}T10:00:00Z',3600,30000,100,200,200);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (102,'hr row','Rowing','${ctx.d2}T10:00:00Z',3600,9000,0,150);")
	# a real 200W stream so the ride derives an FTP (best-20min 200 x 0.95 = 190).
	# FTP is derived from stream power, not config, so a summary-watts-only ride scores 0
	# only while its sport family has no stream power at all. Once this stream lands the
	# Ride family HAS a derived FTP, and a later summary-watts ride scores against it
	# (402, "NULL device_watts still scores as measured"). The Ski row later in this
	# function ("an out-of-family sport keeps its own empty window") is the genuinely
	# unscored case — a family with no stream anywhere.
	_ = seed_power_stream!(ctx.db, 101, 3600, 200)
	# the ride alone first: pass 1 scores both rows with no FTP, and pass 2 has
	# nothing to rescore because a lone session derives none: 2. The
	# summary measures its best and estimates no FTP from it
	check!("analyze computes 2 while the ride is alone (nothing to rescore without an FTP)", strjq!(ctx, ["analyze"], ".data.computed") == "2")?
	lone_ftp = strjq!(ctx, ["summary"], ".data.ftp | (.best_20min_w_60d | round | tostring) + \"/\" + (.estimated_ftp_w | round | tostring)")
	check!("a lone ride's best is measured but no FTP is estimated from it (${lone_ftp})", lone_ftp == "200/0")?
	lone_human = stride_human!(ctx.bin, ctx.home, ["summary"])
	check!("...and the human summary says an FTP needs two sessions rather than printing 0 W derived from 200 W", Str.contains(lone_human, "an FTP needs two") and !Str.contains(lone_human, "~0W"))?
	# an FTP needs two sessions of the family with a 20-minute best in the
	# trailing window, so a second, short power ride two hours BEFORE 101
	# on d1 sits inside 101's own window whatever older history later fixtures
	# seed. It carries about 40 TSS of its own, which the load checks below
	# count. The companion itself, the earlier of the pair, derives through the
	# family's first-60-days arm only while this pair is the family's oldest;
	# once b_progress_a! seeds 2024 rides it scores at FTP 0 for the rest of the
	# run, and no later check reads its load
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,weighted_avg_watts,avg_watts) VALUES (1031,'power ride two','Ride','${ctx.d1}T08:00:00Z',1300,10000,20,200,200);")
	_ = seed_power_stream!(ctx.db, 1031, 1300, 200)
	# the companion converges the derived FTP: pass 1 scores it (no best yet, so
	# no FTP), pass 2 rescores both rides once its best makes the pair: 1+2=3
	check!("analyze computes 3 with the companion (it, then both rides rescored onto FTP 190)", strjq!(ctx, ["analyze"], ".data.computed") == "3")?
	# the estimate reaches back 60 days like scoring and the plan, one day past
	# the inclusive 59-day window the raw best reads: a stronger ride exactly 60
	# days back lifts the estimate (300 x 0.95) while the displayed best stays
	# the window's 200, and the human line names the best the estimate stands
	# on. Removed and the load rebuilt before anything counts a 90-day window
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,weighted_avg_watts,avg_watts) VALUES (1034,'edge of the window','Ride',date('${ctx.today}', '-60 days') || 'T10:00:00Z',1300,10000,20,300,300);")
	_ = seed_power_stream!(ctx.db, 1034, 1300, 300)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	edge_ftp = strjq!(ctx, ["summary"], ".data.ftp | (.best_20min_w_60d | round | tostring) + \"/\" + (.estimated_ftp_w | round | tostring)")
	edge_human = stride_human!(ctx.bin, ctx.home, ["summary"])
	check!("a ride exactly 60 days back is inside the estimate's window and outside the displayed best's (${edge_ftp})", edge_ftp == "200/285" and Str.contains(edge_human, "~285W — derived from your best 20-min power 300W"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 1034; DELETE FROM activity_metrics WHERE activity_id = 1034; DELETE FROM streams WHERE activity_id = 1034;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# form_delta_known must be a JSON BOOLEAN, not the string "True". An
	# unconstrained Roc tag serializes as a quoted string, and analyze's payload
	# is encode-only so nothing constrains it. Asserting the TYPE rather than
	# the value: `jq -r` prints the string "True" as True, so `== "true"` would
	# catch THAT spelling, but it would still pass on a lowercase string, and on
	# null/absent. The type check catches every one.
	check!("analyze form_delta_known is a boolean, not a string", strjq!(ctx, ["analyze"], ".data.form_delta_known | type") == "boolean")?
	check!("analyze form_tsb_known is a boolean too", strjq!(ctx, ["analyze"], ".data.form_tsb_known | type") == "boolean")?
	check!("summary as_of is today", strjq!(ctx, ["summary"], ".data.as_of") == ctx.today)?
	# the stable machine id for the form band — one of the five enum values,
	# never prose, never coaching vocabulary
	check!("summary form_state is a stable band id", strjq!(ctx, ["summary"], ".data.form_state | IN(\"high_modeled_fatigue\",\"modeled_fatigue_building\",\"balanced\",\"fresh\",\"very_fresh\")") == "true")?
	# ── stimulus features: measurements only. Fixture 101 (power ride,
	# threshold-plus for an hour) is hard by the POWER-AWARE predicate; the flags
	# are typed booleans (the "True"-string trap), and window identities hold.
	check!("hard-session counts are live and d14 <= d28", strjq!(ctx, ["summary"], ".data.hard_days | (.d28 >= 1) and (.d14 <= .d28)") == "true")?
	check!("spacing flags are typed booleans", strjq!(ctx, ["summary"], ".data.hard_days | ((.spacing_known | type) == \"boolean\") and ((.days_since_known | type) == \"boolean\")") == "true")?
	check!("days-since-hard is known with a hard fixture", strjq!(ctx, ["summary"], ".data.hard_days | .days_since_known == true and .days_since_last >= 0") == "true")?
	check!("load windows carry raw deltas (identity, not judgment)", strjq!(ctx, ["summary"], ".data.load_windows | (.delta_7d == .d7 - .prior_d7) and (.delta_28d == .d28 - .prior_d28) and (.d90 >= .d28)") == "true")?
	check!("sports rows carry last_date", strjq!(ctx, ["summary"], "[.data.sports_28d[] | .last_date | length == 10] | all") == "true")?
	# the flag decodes the stored NULL: with no power anywhere in the prior 60d
	# window the fixture must read known=false AND value 0 — a genuinely
	# falsifiable pair, not a tautology of the implementation
	check!("ftp trajectory prior window is flagged honestly", strjq!(ctx, ["summary"], ".data.ftp | ((.prior_60d_known | type) == \"boolean\") and (.prior_60d_known == false) and (.prior_60d_best_20min_w == 0)") == "true")?
	# ── load coverage: TSS-weighted confidence tiers on the aggregates.
	# The invariant is EXACT-100 (largest-remainder rounding, pure-pinned in
	# Metrics); the fixture mixes power_stream and HR/RPE-scored rows so both
	# high and medium tiers are live, and known is a typed boolean (ADR 0009).
	check!("28d load coverage sums to exactly 100", strjq!(ctx, ["summary"], ".data.last_28d.load_coverage | (.high_pct + .medium_pct + .low_pct == 100) and .known == true") == "true")?
	# ── units: a DISPLAY preference, and the whole contract is that it changes the human
	# tables and NOTHING else. The JSON assertion below is the load-bearing one —
	# `distance_m` is a pinned field the coaching agent reads, so a setting that moved it
	# would make an agent's reasoning depend on how a human likes their numbers.
	units_si_metric = strjq!(ctx, ["summary"], ".data.last_7d.distance_m")
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "units", "imperial"])
	units_si_imperial = strjq!(ctx, ["summary"], ".data.last_7d.distance_m")
	check!("units=imperial leaves JSON distance_m untouched — SI is the contract", units_si_metric == units_si_imperial and units_si_metric != "")?
	units_human = sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' summary 2>&1")
	check!("...while the human summary switches to miles", Str.contains(units_human, " mi "))?
	check!("...and stops printing km, so the two systems are not mixed in one screen", !(Str.contains(units_human, " km ")))?
	units_bad = stride!(ctx.bin, ctx.home, ["config", "set", "units", "imperail"])
	check!("a misspelled system is refused rather than stored to silently render metric", Str.contains(units_bad, "takes metric or imperial"))?
	units_unset_msg = sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' config unset units 2>&1")
	check!("unsetting names what actually changes — rendering, not a command that starts refusing", Str.contains(units_unset_msg, "render in metric again"))?
	check!("...and the summary is metric again", Str.contains(sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' summary 2>&1"), " km "))?
	# Two auto-named rides within 10% of each other, so `progress` builds a
	# SimilarDistance group whose label carries a DISTANCE — the only shape that can
	# expose a units leak into the payload. Without them the sweep's `progress` leg runs
	# against labels holding no number and proves nothing, which is how the leak survived
	# a check written to catch it.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9001,'Morning Ride','Ride','${ctx.today}T09:00:00Z',3600,30000,50,150),(9002,'Morning Ride','Ride','${ctx.d1}T09:00:00Z',3600,31000,50,148);")
	# A THIRD synthetic ride, newer than 9001, carrying work segments — so the sweep's
	# `aid` resolves to it and the swept payload has a NON-EMPTY `interval_summary`.
	# Seeding 9001 instead would re-key progress's grouping to structure and kill the
	# `(~` the progress leg asserts; 9003 is outside 9001/9002's ±10% distance band and
	# differently named, so their SimilarDistance pairing is untouched.
	# Nothing between this insert and the delete below may be a `check!`. The window holds
	# a synthetic ride that is newest, so any assertion placed here observes it — sport
	# counts, the activities listing, load windows. Every check in this block fires AFTER
	# the delete, on a fixture without 9003, which is why its shape is free to be whatever
	# the sweep needs.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9003,'Track Session','Run','${ctx.today}T23:00:00Z',1800,8000,10,160);")
	# 9003 carries all three speed rungs so `pace-curve` has a REAL fit to sweep — the
	# units arm below is otherwise blind, since a payload of all zeros moves with no setting
	# and would certify nothing. All THREE rungs are seeded so `fit_points` reaches 3,
	# which is the only value at which `fit_r2` carries information — no integration test
	# reached that branch otherwise. Seeding best_20min_speed does NOT disturb the 60-day
	# threshold-pace derivation: no `analyze` runs between this insert and 9003's delete, so
	# period_threshold_sql never sees the row.
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed) VALUES (9003,40.0,190.0,1800,1,4.6667,4.1667,4.0);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (9003,1,'work',0,240,4.1667,'pace'),(9003,2,'work',300,240,4.13,'pace');")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (9001,50.0,190.0,3600,1),(9002,52.0,190.0,3600,1);")
	# ── The SI contract and its human mirror, both SWEPT rather than enumerated. Naming
	# commands only covers the ones I thought of, and both bugs this guards against are
	# ones I did not think of: `progress` fed its units-bearing group label into the
	# PAYLOAD, and `activity`/`top` kept printing kilometres while `summary` showed miles.
	#
	# The counters (`swept`, `screens`) are asserted alongside the findings, so a loop
	# that stops running commands cannot report the same clean answer a healthy tree does.
	#
	# The km match is a word-boundary REGEX, not a `case` on surrounding spaces. The
	# earlier `*' km '*` needed a trailing space and so was blind to a line ENDING in
	# `km` — which is exactly `activity`'s shape, the screen it was written to catch.
	# `ok` counts legs that actually returned a payload, and is asserted alongside the
	# rest. Without it this sweep had the same hole the human sweep's `activity` leg did:
	# a command that ERRORS returns the same envelope under both settings and scores
	# `differ=0`, indistinguishable from a leg that passed honestly. Measured on an empty
	# home, only 6 of 14 legs produce a payload — so the assertion was satisfiable with
	# most of it testing nothing. Every leg is live here (`blind=` is empty): the segments
	# seeded on 9003 give `reps` a payload it otherwise lacks. `blind` is an IDENTITY, not a
	# count, so a leg going quiet names itself rather than hiding in a total.
	# `activity` is swept because `interval_summary` is a REQUIRED payload field built
	# once in ReportSessions and used BOTH in the payload record and the human output — the
	# one-value-two-consumers shape progress's groups[].name also has, with
	# `units` already resolved at the top of that function.
	#
	# The sweep and the certificate below must exercise the SAME invocation. Two copies of
	# the string drift: pointing the sweep entry at a bare `pace-curve` while the
	# certificate calls something else lets a planted units leak pass with the
	# certificate still reporting ok, because it certifies its own hardcoded call.
	# One variable, both sites.
	pc_cmd = "pace-curve 90 Run"
	units_sweep = Str.trim(sh!("h='${ctx.home}'; aid=$(sqlite3 '${ctx.db}' 'SELECT id FROM activities ORDER BY start_local DESC LIMIT 1'); n=0; d=0; ok=0; blind=; for c in 'summary' 'stats' 'plan' 'activities' 'week' 'season' 'reps' 'progress' 'doctor' 'zones' 'load' 'top distance' '${pc_cmd}' \"activity $aid\"; do HOME=\"$h\" '${ctx.bin}' config set units metric >/dev/null 2>&1; raw=$(HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' $c 2>/dev/null); a=$(printf '%s' \"$raw\" | md5); case \"$raw\" in *'\"data\"'*) ok=$((ok+1));; *) blind=\"$blind$c \";; esac; HOME=\"$h\" '${ctx.bin}' config set units imperial >/dev/null 2>&1; rawb=$(HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' $c 2>/dev/null); b=$(printf '%s' \"$rawb\" | md5); n=$((n+1)); [ \"$a\" != \"$b\" ] && d=$((d+1)); done; HOME=\"$h\" '${ctx.bin}' config unset units >/dev/null 2>&1; echo \"swept=$n ok=$ok blind=$(echo $blind) differ=$d\""))
	units_iv_live = Str.trim(sh!("h='${ctx.home}'; reps=$(sqlite3 '${ctx.db}' \"SELECT count(*) FROM activity_segments WHERE activity_id=9003 AND kind='work'\"); HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' activity 9003 2>/dev/null | jq -r '.data.interval_summary // \"\"' | grep -qE '^'\"$reps\"'×\\[[0-9]+:[0-9]{2} @ [0-9]+:[0-9]{2}/km( / [0-9]+:[0-9]{2} easy)?\\]$' && echo \"reps=$reps shape-ok\" || echo \"reps=$reps shape-bad\""))
	units_swept_id = Str.trim(sh!("sqlite3 '${ctx.db}' 'SELECT id FROM activities ORDER BY start_local DESC LIMIT 1'"))
	units_probe_live = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' progress 2>/dev/null")
	# `plan` belongs here too: it renders summary_screen and therefore a
	# distance, and the two sweeps should agree about which screens carry a
	# distance.
	#
	# NOTE for whoever edits the fixture: the regex fires on any `km` bounded by
	# non-letters, so naming a seeded activity "10km Race" will trip this check
	# on the NAME rather than a unit. Rename the activity; the guard is not
	# wrong.
	#
	# CAPTURED BEFORE THE CLEANUP. 9003 is deleted below, and `pace-curve` is in
	# this sweep — reading it afterwards renders "no pace data in this window",
	# which contains no unit and so passes while testing nothing. A probe placed
	# at the assertion site rather than here sees exactly that. Same warning as
	# the swept-id note further down; it applies to this capture too.
	units_km_leak = Str.trim(sh!("h='${ctx.home}'; aid=$(sqlite3 '${ctx.db}' 'SELECT id FROM activities ORDER BY start_local DESC LIMIT 1'); HOME=\"$h\" '${ctx.bin}' config set units imperial >/dev/null 2>&1; n=0; k=0; for c in 'summary' 'stats' 'plan' 'activities' 'week' 'season' 'reps' 'progress' 'top distance' '${pc_cmd}' \"activity $aid\"; do n=$((n+1)); HOME=\"$h\" STRIDE_FORMAT=human '${ctx.bin}' $c 2>/dev/null | grep -qE '(^|[^a-z])km([^a-z]|$)|min/km' && k=$((k+1)); done; HOME=\"$h\" '${ctx.bin}' config unset units >/dev/null 2>&1; echo \"screens=$n metric_leaks=$k\""))
	# The `activity` leg's own liveness. Without this it can go silent exactly as the
	# progress leg did: an empty `aid` makes the loop run bare `stride activity`, which
	# prints a usage line, contains no km, and scores as clean while testing nothing.
	units_activity_live = Str.trim(sh!("h='${ctx.home}'; aid=$(sqlite3 '${ctx.db}' 'SELECT id FROM activities ORDER BY start_local DESC LIMIT 1'); HOME=\"$h\" STRIDE_FORMAT=human '${ctx.bin}' activity \"$aid\" 2>/dev/null | grep -cE '(^|[^a-z])km([^a-z]|$)'"))
	# MAGNITUDE, which the km sweep structurally cannot see. It proves no screen SAYS km;
	# it cannot prove a number was converted, so `dist_unit(units)` without
	# `dist_value(units)` — half of the original bug, and the half that is invisible —
	# passes every other assertion here. The band separates CONVERTED from not (r=1.0); it
	# does not pin the constant — `expect Render.dist_value(Imperial, 1609.344) == 1.0`
	# does that, and rejects `1600.0` which this band would admit. Nor does it cover every
	# call site: it reads the `last 7 days` line only, so it guards the mechanism rather
	# than the ten places `dist_value` is called.
	units_ratio = Str.trim(sh!("h='${ctx.home}'; HOME=\"$h\" '${ctx.bin}' config set units metric >/dev/null 2>&1; a=$(HOME=\"$h\" STRIDE_FORMAT=human '${ctx.bin}' summary 2>/dev/null | grep 'last 7 days' | grep -oE '[0-9.]+ km' | head -1 | cut -d' ' -f1); HOME=\"$h\" '${ctx.bin}' config set units imperial >/dev/null 2>&1; b=$(HOME=\"$h\" STRIDE_FORMAT=human '${ctx.bin}' summary 2>/dev/null | grep 'last 7 days' | grep -oE '[0-9.]+ mi' | head -1 | cut -d' ' -f1); HOME=\"$h\" '${ctx.bin}' config unset units >/dev/null 2>&1; awk -v x=\"$a\" -v y=\"$b\" 'BEGIN{ if (x==\"\" || y==\"\" || y+0==0) print \"unreadable\"; else { r=(x+0)/(y+0); print (r>1.55 && r<1.66) ? \"mile\" : \"wrong:\" r } }'"))
	# Cleanup runs BEFORE the assertions. All three use `?`, so asserting first would skip
	# the delete on any failure and leave these rows in the shared fixture for the 868
	# checks that follow — burying the real cause under a storm of unrelated failures.
	# ...and the pace-curve leg is LIVE. `swept=N ok=N differ=0` is satisfied by a payload of
	# all zeros: nothing in it moves with the units setting because nothing in it is a
	# measurement. A planted leak (cs *= 2.23694 under Imperial) survived the whole suite on
	# a build with rc=0 while this arm reported ok, which is what the certificate closes.
	# cs is METRES PER SECOND in both settings, so the VALUE is asserted, not merely that a
	# fit exists: 3.75 m/s from rungs 4.6667/4.1667/4.0, scaled x100 because an exact float
	# string is brittle. Three points is also the only count at which fit_r2 carries
	# information. The pace-curve SCREEN is swept below too, so the fit_points >= 3 branch is
	# exercised end to end on both sides — the payload here, the rendered line there. Before
	# that the screen was never rendered anywhere in e2e, only in Render expects.
	units_pc_live = Str.trim(sh!("h='${ctx.home}'; HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' ${pc_cmd} 2>/dev/null | jq -r '.data | \"cs=\\(.cs*100|round) pts=\\(.fit_points) r2=\\(.fit_r2*100|round)\"'"))
	check!("...and the swept pace-curve HAS a fit, else the units arm certifies a payload of zeros (${units_pc_live})", units_pc_live == "cs=375 pts=3 r2=99")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 9003; DELETE FROM activity_metrics WHERE activity_id IN (9001,9002,9003); DELETE FROM activities WHERE id IN (9001,9002,9003);")
	check!("the sweep's progress leg is LIVE — the fixture has a distance-keyed group label", Str.contains(units_probe_live, "(~"))?
	check!("no command's JSON moves with the units setting — SI is the contract, swept not enumerated", units_sweep == "swept=14 ok=14 blind= differ=0")?
	# A REGEX, and the couplings it went through are worth stating. `sed 's/[0-9]/N/g'`
	# was per-digit, so it pinned how MANY digits each field had — 10:00/km would fail a
	# check about FORMAT. Replacing it with an anchored regex fixed that and introduced a
	# second coupling: anchored to the no-recovery form, so a qualifying recovery segment
	# on 9003 would fail it for the same non-reason. The `( / [0-9]+:[0-9]{2} easy)?` clause accepts
	# both documented forms.
	#
	# The rep COUNT is derived from activity_segments rather than accepted as `[0-9]+×`,
	# which was a real hole: with `n` -> `n + 1` the payload becomes `3×[...]` and the old
	# probe still said shape-ok on a build with rc=0 and no warnings. Deriving it compares
	# two implementations of one rule (`kind='work'` in SQL, `s.kind == "work"` in Roc), so
	# the REGEX can never disagree with the fixture.
	#
	# The asserted string pins `reps=2` deliberately, and that is a third coupling rather
	# than an escape from the other two: adding a rep to 9003 fails this check. It is kept
	# for two reasons. It is how this leg already works (the `swept`, `screens` and
	# `examined` counts all pin the same way), and it is load-bearing for SAFETY — a `$reps`
	# containing a regex metacharacter would make the pattern accept a payload the count
	# does not justify, and only the echoed literal catches that. Unreachable today, since
	# sqlite3 writes errors to stderr and `count(*)` yields digits or nothing, but anyone
	# "simplifying" this back to `== "shape-ok"` reopens it. A fixture edit costs one
	# literal; the check name interpolates the derived value, so the failure prints
	# `(reps=3 shape-ok)` and points at the pin rather than at the payload. `check!` prints
	# only its NAME, never the compared value, so without that interpolation the message
	# would blame the one thing that was fine.
	#
	# What survives rejection: a wrong rep count, lost zero-padding (inside the optional
	# clause too), a wrong unit, a prefixed field, an empty payload. What does NOT: the
	# presence or absence of the recovery clause — deriving that means reimplementing
	# "recovery strictly between the first and last work ordinal" in SQL, duplicating the
	# rule predicate instead of sharing it. The Render expects pin that form, and `roc test`
	# runs before `just e2e`.
	check!("...and the swept payload matches the DOCUMENTED interval_summary shape, at the rep count the fixture declares (${units_iv_live})", units_iv_live == "reps=2 shape-ok")?
	# The probe reads 9003 by NAME while the sweep resolves `aid` dynamically. They are the
	# same row only because 9003 is newest — assert it rather than assume it, or the probe
	# certifies a row the sweep never visited. Captured BEFORE the cleanup, since 9003 is
	# deleted below and a check reading it afterwards resolves a different row entirely.
	check!("...and the row the sweep resolves IS the one the probe certifies", units_swept_id == "9003")?
	check!("with imperial set, no human screen still prints kilometres", units_km_leak == "screens=11 metric_leaks=0")?
	check!("...and the activity leg is LIVE — a bare `activity` with no id would test nothing", units_activity_live != "0")?
	check!("...and the NUMBERS convert, not just the labels — the ratio is the mile", units_ratio == "mile")?
	# The same invariant stated STATICALLY, over source rather than output. The runtime
	# ratio above reads one screen; this reads every site, as a predicate rather than a
	# list of places: a line that NAMES a unit and FORMATS a number must convert it.
	#
	# THREE counters, because each one silently permits a different edit:
	#   examined   a new unit-naming site, or the pattern matching nothing
	#   formatted  an EXISTING site rewritten out of the fmt shape while dropping the
	#              conversion — `unconverted` cannot see it, because the fmt filter
	#              `continue`s first, so this counter is the only guard against it
	#   unconverted the half-bug itself, at a site still in the fmt shape
	#
	# `src/cli/*.roc`, not a hand-listed set. Plan.roc and Report.roc both resolve `Db.units!`
	# and were missing from the first list — the files most likely to gain a distance
	# render, since `units` is already in scope there. A hand-list lets a whole FILE
	# escape, which is wider than what `formatted` closes.
	#
	# Five sites depend on this check rather than on expects: `activity`, `top`, `stats`,
	# the splits elevation cell (a `signed(` + `elev_unit(` line — both patterns are in
	# the filters for its sake), and `progress_section`'s distance cell — the last because
	# it lives in the `SpeedHr` arm and no `progress_section` expect passes `SpeedHr`, so
	# nothing reaches it. The
	# legend and `top`'s header name a unit and render no number. The rate column renders
	# one, a pace or a ride's speed, through core `Units.split_rate`, which converts inside
	# and which the filters name: `split_rate_head(` is a unit-naming site, `split_rate(`
	# formats, `split_rate(units` converts. `pace-curve` names its unit through core
	# `Units.pace_basis` and converts through `Units.sport_pace`, the sport's own distance
	# (a row per 500 m, a swim per 100 m), neither of which these filters match; both are
	# pinned by Render expects (metric, imperial and rowing arms) instead — and so is D′,
	# whose line writes the literal "m"/"yd" rather than calling a unit helper, so this
	# check cannot see it at all.
	#
	# `expect*` skips top-level expects, which is every unit expect that exists. It does
	# NOT skip a block-expect BODY (`expect {` on one line, `Render.dist_unit(...)` on the
	# next) — that line is indistinguishable from production at line granularity, and
	# separating them needs a brace-depth state machine over every block expect in the tree. Left
	# deliberately: triggering it needs a contrived pair, deleting a no-`fmt` site AND
	# adding a block expect that calls dist_unit directly.
	#
	# If a reformat WRAPS one of these lines, `formatted` drops and this fails with
	# nothing wrong — the sites run to 204 characters, so it is a live risk. Rejoin the
	# line; do not lower the number. A comment containing `dist_unit(` would also count
	# toward `examined`. Both are loud false positives, which is the safe direction.
	units_static = Str.trim(sh!("n=0; fmt=0; bad=0; for f in src/cli/*.roc; do while IFS= read -r l; do case \"$l\" in expect*) continue;; esac; case \"$l\" in *'dist_unit('*|*'pace_unit('*|*'seg_unit('*|*'elev_unit('*|*'split_rate_head('*) ;; *) continue;; esac; n=$((n+1)); case \"$l\" in *'fmt0('*|*'fmt1('*|*'fmt2('*|*'seg_value('*|*'signed('*|*'pace_per_dist('*|*'split_rate('*) fmt=$((fmt+1));; *) continue;; esac; case \"$l\" in *'dist_value(units'*|*'pace_per_dist(units'*|*'seg_value(units'*|*'elev_value(units'*|*'split_rate(units'*) ;; *) bad=$((bad+1));; esac; done < $f; done; echo \"examined=$n formatted=$fmt unconverted=$bad\""))
	check!("...and every site that names a unit converts the number beside it, checked in source", units_static == "examined=17 formatted=13 unconverted=0")?
	# The window's own half of the same rule. `src/cli/*.roc` above is non-recursive
	# on purpose, so src/viz never enters that sweep; since the window converts
	# (career card, pace spine, day-detail line, the map's route card) it needs
	# its own pins. Two counters: `sites` is the exact count of lines calling a
	# core.Units conversion, the pace label helper or core's pace basis - a
	# deleted call while the number beside it survives drops the count and fails
	# loud - and `literals` is zero lines carrying a hardcoded metric unit string.
	# Comment lines are skipped the same way as above.
	viz_units_static = Str.trim(sh!("s=0; l=0; for f in src/viz/*.roc; do while read -r ln; do case \"$ln\" in \\#*) continue;; esac; case \"$ln\" in expect*) continue;; esac; case \"$ln\" in *'Units.dist_value('*|*'Units.dist_unit('*|*'Units.pace_from_speed('*|*'Units.pace_per_dist('*|*'pace_label_for('*|*'Units.pace_basis'*) s=$((s+1));; esac; case \"$ln\" in *'km\"'*|*'\" km'*|*'/km'*|*'min/km'*) l=$((l+1));; esac; done < $f; done; echo \"sites=$s literals=$l\""))
	check!("the window names distance and pace units through core.Units, never a literal", viz_units_static == "sites=13 literals=0")?
	check!("coverage tiers discriminate (high and medium both live)", strjq!(ctx, ["summary"], ".data.last_28d.load_coverage | (.high_pct > 0) and (.medium_pct > 0)") == "true")?
	check!("form coverage carries the 90d window", strjq!(ctx, ["summary"], ".data.form_coverage_90d | (.high_pct + .medium_pct + .low_pct == 100) and ((.known | type) == \"boolean\")") == "true")?
	# with fixtures loaded TSB is known, so the enum arm is required here; the
	# ""-unknown arm is pinned separately on the pre-fixture empty db
	check!("analyze form_state is a stable band id once scored", strjq!(ctx, ["analyze"], ".data.form_state | IN(\"high_modeled_fatigue\",\"modeled_fatigue_building\",\"balanced\",\"fresh\",\"very_fresh\")") == "true")?
	# ── missing-vs-zero: the flags distinguish what the magnitudes cannot.
	# Activity 101 has a REAL power stream -> power_known true with np_w > 0;
	# activity 102 is HR-only -> power_known false AND np_w 0 (absence, not zero
	# watts); both flags are proper JSON booleans, never "True" strings.
	check!("power ride: power_known true", strjq!(ctx, ["activity", "101"], ".data.power_known") == "true")?
	check!("hr row: power absent is flagged, not zero-faked", strjq!(ctx, ["activity", "102"], "(.data.power_known == false) and (.data.np_w == 0)") == "true")?
	check!("hr row: hr_known true", strjq!(ctx, ["activity", "102"], ".data.hr_known") == "true")?
	check!("the flags are typed booleans", strjq!(ctx, ["activity", "101"], "(.data.power_known | type) == \"boolean\" and (.data.hr_known | type) == \"boolean\"") == "true")?
	check!("activities rows carry the flag set", strjq!(ctx, ["activities", "5"], "[.data[] | has(\"power_known\") and has(\"intensity_known\") and has(\"hr_known\") and has(\"zones_known\") and has(\"load_model\")] | all") == "true")?
	# F3 pin: 102 has a SUMMARY avg_hr but no HR stream — hr_known true while
	# zones_known false. Its all-zero z-vector is absence, not "0s in every zone".
	check!("summary-hr row: hr_known true but zones_known false", strjq!(ctx, ["activity", "102"], "(.data.hr_known == true) and (.data.zones_known == false)") == "true")?
	# F2 pin: tss 0 is read through load_model, and a scored row names its model
	check!("scored row names its load_model", strjq!(ctx, ["activity", "101"], "(.data.load_model | length) > 0 and .data.load_model != \"none\"") == "true")?
	# F1 pin: flags decode stored NULLs, so power_known and intensity_known are
	# SEPARATE — both true here (101 has power AND ftp by this point), both false
	# on the HR-only row.
	check!("hr row: intensity absent too", strjq!(ctx, ["activity", "102"], "(.data.intensity_known == false) and (.data.power_known == false)") == "true")?
	check!("top rows carry the trio", strjq!(ctx, ["top", "tss", "3"], "[.data[] | has(\"power_known\") and has(\"intensity_known\") and has(\"hr_known\")] | all") == "true")?
	# ...and `top hr` no longer ranks on presence alone. `WHERE ${col} > 0` is a presence
	# test, and `stride top hr 700` on the real database returned the same three readings
	# that `progress` and `activity` refuse — ordered so a
	# 250 bpm one leads, published as the athlete's BEST heart-rate session.
	#
	# 481 is out of band and must not appear; 482 is a plausible neighbour and must, which
	# is what proves the bound removed a row rather than the query returning nothing.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (481,'Top Bound Impossible','Ride','2025-11-01T08:00:00Z',3600,250),(482,'Top Bound Plausible','Ride','2025-11-08T08:00:00Z',3600,171);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	top_ids = strjq!(ctx, ["top", "hr", "400"], "[.data[].id] | join(\",\")")
	check!("top hr excludes an impossible reading", !(Str.contains(top_ids, "481")))?
	check!("...while its plausible neighbour still ranks, so the bound removed a row", Str.contains(top_ids, "482"))?
	# ...and the exclusion is STATED — refuse the number, state the refusal
	# (`progress` counts what it hides, `activities` marks what it cannot rank).
	# The COUNT, with a LEADING boundary: `Str.contains(h, "1 of this")` is
	# satisfied by "11 of this" — the newline pins the digit's left edge, the same
	# fix as "1 hidden" vs "11 hidden", the third such collision in this suite.
	check!("...and says how many it excluded, rather than dropping them silently", Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "400"]), "\n1 of this ranking's"))?
	# ...and a metric with NO bound stays silent. Genuinely a guard, not a structural
	# note: giving `tss` a bound makes this fail, so it pins that the feature stays
	# off for metrics without one.
	#
	# It needs a bound the fixture can actually violate: with `tss BETWEEN 35 AND 220`
	# and the three tss rows here at 110.8, 80.0 and 55.0 — all inside it — the suite
	# stays green and the label looks confirmed.
	check!("...and a metric without a bound says nothing", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "tss", "5"]), "of this ranking's")))?
	# ...and the count tracks a SPORT FILTER. This is the only check on
	# `${sport_where}` in the count query; without it `stride top hr 700 rowing`
	# prints its table and then dies with "unknown parameter: :sp0" at exit 1.
	check!("...and the count survives a sport filter", Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "400", "ride"]), "of this ranking's"))?
	# ...and the count is LIMIT-SCOPED, which nothing above can see: every check
	# above uses a limit larger than the eligible set, so without this the count
	# subquery could drop its `LIMIT` and `top hr 1` would announce three
	# exclusions above a one-row table. It needs a LOW-side out-of-band row: 481
	# is the fixture's maximum, inside every window; 483 at 20 bpm sorts last,
	# so a limit of 2 excludes it from the table the count is about. The two
	# plausible rowing neighbours make the limit bite rather than the sport
	# filter.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (483,'Low Bound Row','Rowing','2025-11-20T08:00:00Z',3600,20),(484,'Low Bound Peer A','Rowing','2025-11-21T08:00:00Z',3600,150),(485,'Low Bound Peer B','Rowing','2025-11-22T08:00:00Z',3600,160);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a low out-of-band row counts when the window reaches it", Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "400", "rowing"]), "of this ranking's"))?
	check!("...and does NOT when the limit stops above it, which is what limit-scoping means", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "2", "rowing"]), "of this ranking's")))?
	# ...and the ranking is ordered NUMERICALLY — separate from the bound, and
	# broken by fixing it: casting only inside the bound re-admits BLOB and
	# non-numeric TEXT rows while leaving them sorted RAW, and SQLite orders BLOB
	# above TEXT above every number, so the rescued rows sorted to rank 1 (`top hr
	# 3` led with a 100 bpm BLOB over a 171 bpm reading). Asserted through the
	# JSON: `rows` is computed before the human/json branch, so `.data[0]` IS rank
	# one, with none of the table-layout coupling.
	#
	# The BLOB row is what makes this check able to fail: with every in-range
	# avg_hr a plain number, raw and numeric ordering agree, and the check passes
	# against the very mutation it was written to catch. Bytes "100" ->
	# CAST 100.0: in band, below the 171 at rank 1, raw-sorted above every number.
	# No stride write path can produce this value (avg_hr binds through opt_real),
	# so the row models a hand-edit — and no numeric value can substitute, since
	# avg_hr is REAL-affinity and CAST(REAL AS REAL) is identity. Deleting the row
	# for looking artificial is what makes the check vacuous.
	#
	# 488 is the COUNT's witness and must be separate: 487 CASTs to 100, in band,
	# so both orderings put it in the same window. 488's bytes are "20" — out of
	# band and LOW, so only raw ordering hoists it into a limit-2 window. Scoped to
	# rowing, because 481 stores 250: unfiltered it is rank 1 by either ordering
	# AND out of band, so the count is 1 whatever the ORDER BY does — the unscoped
	# version failed on correct code.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (487,'Blob Bound Row','Ride','2025-11-24T08:00:00Z',3600,x'313030'),(488,'Blob Low Row','Rowing','2025-11-25T08:00:00Z',3600,x'3230');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the ranking sorts numerically, not by SQLite's raw type order", strjq!(ctx, ["top", "hr", "3"], ".data[0].id") == "482")?
	check!("the exclusion COUNT is ordered numerically too, which the table check cannot see", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "2", "rowing"]), "of this ranking's")))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (487,488); DELETE FROM activities WHERE id IN (487,488);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ...and the empty-result hint's new third explanation, which had no coverage at all: the
	# existing hint check uses `top power`, a metric with no bound, so it can never reach it.
	# It needs a sport whose every reading is out of band, and the fixture's two sports (Ride,
	# Rowing) both hold plausible rows, so this inserts a sport of its own.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (486,'All Bad Hike','Hike','2025-11-23T08:00:00Z',3600,15);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("an all-implausible sport says so, rather than denying the data exists", Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "5", "hike"]), "every reading is implausible"))?
	check!("...instead of the old line claiming the sport has no heart rate data at all", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "5", "hike"]), "none with heart rate (hr) data")))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 486; DELETE FROM activities WHERE id = 486;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (483,484,485); DELETE FROM activities WHERE id IN (483,484,485);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (481,482); DELETE FROM activities WHERE id IN (481,482);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("plan recent rows carry the flag set", strjq!(ctx, ["plan"], "[.data.recent_activities_14d[] | has(\"power_known\") and has(\"zones_known\") and has(\"load_model\")] | all") == "true")?

	# ── personal baselines: 101 vs its own prior comparables. Probe 99
	# sits 5 days earlier, same family (Ride) and duration band (3600s), with
	# summary watts + HR so it scores an np and an EF — one comparable.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr,device_watts) SELECT 99,'baseline probe','Ride',date(start_local,'-5 days')||'T09:00:00Z',3500,28000,180,180,140,1 FROM activities WHERE id=101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("baseline: np compares against the prior comparable", strjq!(ctx, ["activity", "101"], ".data.baselines.np | .known == true and .sample_count >= 1 and (.percentile | type) == \"number\"") == "true")?
	# 101 has power but NO avg_hr, while probe 99 carries both — so the ef
	# baseline EXISTS (sample_count 1) yet 101 cannot rank in it: known false
	# with a live sample_count is the honest split, not a fake p0
	check!("baseline: ef needs both signals on the CURRENT side too", strjq!(ctx, ["activity", "101"], ".data.baselines.ef | .known == false and .sample_count >= 1") == "true")?
	check!("baseline: comparability rule is visible", strjq!(ctx, ["activity", "101"], ".data.baselines | .window_days == 90 and .band_lo_s == 2700 and .band_hi_s == 4500") == "true")?
	check!("baseline: hr-only row has honest unknowns", strjq!(ctx, ["activity", "102"], ".data.baselines | .np.known == false and .ef.known == false") == "true")?
	# NO FUTURE LEAK: a monster ride AFTER 101 must not move 101's baseline
	check!("baseline sample count is exactly the one probe", strjq!(ctx, ["activity", "101"], ".data.baselines.np.sample_count") == "1")?
	# the probe lands BETWEEN 101's date and today, so a window anchored to
	# "now" would swallow it while the activity-anchored window must not — this
	# discriminates the two anchorings, not just far-future leakage; == 1 also
	# catches a <= upper bound (self-inclusion would read 2)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr,device_watts) SELECT 98,'future probe','Ride',date(start_local,'+1 days')||'T09:00:00Z',3600,30000,400,400,150,1 FROM activities WHERE id=101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("baselines never include later activities (activity-anchored, not today-anchored)", strjq!(ctx, ["activity", "101"], ".data.baselines.np.sample_count") == "1")?
	# family exclusion: a same-band Ski before 101 is not comparable
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr,device_watts) SELECT 97,'ski probe','Ski',date(start_local,'-4 days')||'T09:00:00Z',3600,0,300,300,150,1 FROM activities WHERE id=101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("comparability excludes other families", strjq!(ctx, ["activity", "101"], ".data.baselines.np.sample_count") == "1")?
	# ...and an IMPOSSIBLE heart rate is refused here too: the
	# `progress` lenses disbelieve these numbers, and `activity` must not build
	# a verdict on them — a rowing session averaging 18 bpm published `ef.current
	# 6.60`, `percentile 100`.
	# Probe 96 is comparable to 101 in every way that matters and differs only in
	# the 18 bpm average. Two sites must hold, separated by the two checks: the
	# `known` flag on the row's OWN block, and exclusion from a NEIGHBOUR's
	# comparables — the second matters more, because an impossible sample in the
	# comparables set moves the median every other session is ranked against.
	# (The block below adds the third site, `cur_ef`, which these two cannot see.)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr,device_watts) SELECT 96,'impossible hr probe','Ride',date(start_local,'-3 days')||'T09:00:00Z',3550,28000,185,185,18,1 FROM activities WHERE id=101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# THREE sites, not two. The `known` flag and the `cur_ef` arithmetic are
	# separate expressions, and each needs its own check: with only the flag
	# guarded, `activity 13048476454` can publish an `ef.current` computed from
	# the refused reading with `known: false` beside it. A flag that says "do
	# not trust this" does not make the value beside it harmless; something
	# reads the number.
	check!("an 18 bpm session publishes no EF verdict of its own", strjq!(ctx, ["activity", "96"], ".data.baselines.ef.known") == "false")?
	check!("...and no EF NUMBER either, which the flag alone does not guarantee", strjq!(ctx, ["activity", "96"], ".data.baselines.ef.current") == "0")?
	# ...and the LOAD LADDER's HR rung, guarded here at the binary level:
	# the pure expects pin the bound, but `src/cli/Analyze.roc` (the call site)
	# is not in the `roc test` list, so only this check stops an impossible
	# heart rate scoring training load.
	#
	# Two rows; the second is the non-vacuity half. 471 (impossible average)
	# must fall through to `relative_effort`; 472 (plausible) must reach
	# `hr_avg`, which proves the fixture gets to the HR rung at all. `m:
	# "hr_avg"` is emitted from exactly ONE site in src/, so `load_model ==
	# "hr_avg"` cannot pass without reaching that branch. No watts and no stream
	# on either — the rung is only reached with no zone seconds. NOT probe 96:
	# it carries watts and a derived FTP, so it scores through the power rung.
	# Absolute dates rather than ctx.d1/d2: these exist only to be scored and
	# deleted four lines down. A check inserted between insert and delete would
	# inherit an absolute-date neighbour in a relative fixture — convert first.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr,relative_effort) VALUES (471,'HR Rung Impossible','Workout','2025-10-01T08:00:00Z',2769,250,33),(472,'HR Rung Plausible','Workout','2025-10-08T08:00:00Z',2769,139.2,33);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("an impossible avg_hr falls through the load ladder's HR rung", strjq!(ctx, ["activity", "471"], ".data.load_model") == "relative_effort")?
	check!("...while a plausible one still reaches it, so the fixture proves it can", strjq!(ctx, ["activity", "472"], ".data.load_model") == "hr_avg")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (471,472); DELETE FROM activities WHERE id IN (471,472);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# `sample_count`, not the median: the count is what the comparables filter changes, and
	# it discriminates. Probe 96 carries real watts and a real duration, so with a plausible
	# heart rate it WOULD be 101's second EF comparable — measured, the same fixture with
	# `avg_hr` 140 instead of 18 reads 2 here.
	check!("...and its EF does not enter a neighbour's comparables, which would move the median", strjq!(ctx, ["activity", "101"], ".data.baselines.ef.sample_count") == "1")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (96,97,98,99); DELETE FROM activity_metrics WHERE activity_id IN (96,97,98,99); DELETE FROM activities WHERE id IN (96,97,98,99);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ── EF is scored from the STREAM's in-band mean, not the stored summary.
	# The 35-220 bound refuses an impossible STORED average and is blind to a
	# plausible one computed from broken data — on the real database 11 to 3
	# against (14 sessions store an average >15 bpm from their own in-band stream
	# mean; 11 sit inside the bound, one of them the highest remaining EF sample in
	# the motivating example).
	#
	# 611 stores 86 and streams 150. 86 is PLAUSIBLE — that is the point: the bound
	# cannot see this row, so a check that only pins the bound passes whether or
	# not the stream mean is used. moving_time 1300 matches the 1300-sample stream: the stream
	# must SPAN the session or the coverage gate refuses it (at 3600 s it would
	# span 0.36, under the 0.5 the gate wants).
	_ = seed_ride!(ctx.db, "611", "Stream HR Ride", "2026-02-10T09:00:00Z", "1300", "12000", "200", "86")
	_ = seed_power_hr_stream!(ctx.db, 611, 1300, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# 200/150 = 1.3333 from the stream; 200/86 = 2.3256 from the summary. Asserted as a
	# NUMBER rather than a bound, because "roughly right" would accept either divisor at a
	# loose enough tolerance and both are the same order of magnitude.
	check_near!("EF divides by the stream's in-band mean, not the stored average", sfloat(strjq!(ctx, ["activity", "611"], ".data.baselines.ef.current")), 200.0 / 150.0, 0.01)?
	# ...and the stored value is still what the payload PUBLISHES. The stream mean changes scoring only;
	# a reader comparing stride against Strava must still see the number the device reported,
	# and `activity` is one of the surfaces documented as echoing it raw.
	check!("...while the payload still publishes the stored average unchanged", strjq!(ctx, ["activity", "611"], ".data.avg_hr") == "86")?
	# 612 is the same shape with an IMPOSSIBLE stored average. It carries two properties 611
	# cannot: a row the bound already refused now scores, from its stream — and `hr_known`
	# has something to be wrong about. Asserted on 611, that field is vacuous: 86 is
	# plausible, so narrowing `_known` to mean usability would leave it true and the check
	# would pass on the drift it claims to catch. 18 is the value that discriminates.
	_ = seed_ride!(ctx.db, "612", "Stream HR Refused", "2026-02-11T09:00:00Z", "1300", "12000", "200", "18")
	_ = seed_power_hr_stream!(ctx.db, 612, 1300, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check_near!("a session the bound REFUSED scores too, once its stream is read", sfloat(strjq!(ctx, ["activity", "612"], ".data.baselines.ef.current")), 200.0 / 150.0, 0.01)?
	check!("...and it publishes an EF verdict again, which #305 had to withhold", strjq!(ctx, ["activity", "612"], ".data.baselines.ef.known") == "true")?
	# ...and `hr_known` still decodes from the stored NULL rather than
	# usability: the `cur_ef` gate has no `hr_known` conjunct (a session can
	# stream HR with a NULL summary), so this pins that the FIELD does not
	# follow the gate.
	#
	# ...and the PROGRESS site, where the user-visible change lives: the unit
	# expect pins `lens_score`'s field CHOICE, not that `progress` fills the
	# field from the stream, so this is the only check on `m.avg_hr_stream` in
	# that query. 612 stores 18: refused under the stored average (counted in
	# `hidden_lens`), scored 200/150 from its stream and in `sessions[]`. Both
	# halves asserted — `hidden_lens` alone passes if the row vanishes entirely.
	#
	# ...and the COMPARABLES site, the third scoring query: the checks above
	# read `ef.current` (the anchor's own divisor), never the comparables set.
	# 612's only comparable is 611, so its baseline median IS 611's EF sample —
	# exact, not statistical — and `sample_count` is pinned because a median
	# over the wrong NUMBER of rows can land right by coincidence.
	check!("...and 612 has exactly one comparable, which is what makes the median exact", strjq!(ctx, ["activity", "612"], ".data.baselines.ef.sample_count") == "1")?
	check_near!("the comparables site scores from the stream too, not the stored average", sfloat(strjq!(ctx, ["activity", "612"], ".data.baselines.ef.baseline_median")), 200.0 / 150.0, 0.001)?
	check_near!("progress scores the row from the stream too, not only activity", sfloat(strjq!(ctx, ["progress", "2026-02-11"], "[.data.groups[] | select(.name == \"Stream HR Refused\") | .sessions[0].score] | first")), 200.0 / 150.0, 0.01)?
	check!("...and it is in sessions[] rather than counted as hidden", strjq!(ctx, ["progress", "2026-02-11"], "[.data.groups[] | select(.name == \"Stream HR Refused\") | .hidden_lens] | first") == "0")?
	# ...and the hr COLUMN shows the divisor. Showing the stored 18 beside a score of 1.33
	# makes the legend under the table ("per heartbeat") false on that row, and puts the
	# divisor nowhere the reader can reach.
	check!("...and the payload publishes the divisor beside the stored reading", strjq!(ctx, ["progress", "2026-02-11"], "[.data.groups[] | select(.name == \"Stream HR Refused\") | .sessions[0] | \"\\(.avg_hr)/\\(.avg_hr_scored)\"] | first") == "18/150")?
	check!("...and the human hr column shows the scored one, which the legend describes", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "2026-02-11"]), "150"))?
	check!("...while hr_known still reports what was RECORDED, not what was usable", strjq!(ctx, ["activity", "612"], ".data.hr_known") == "true")?
	# ...and the COVERAGE GATE, which keeps the stream mean from re-admitting rows
	# the bound refuses. 613 is the shape the gate exists for: a 3600 s session whose
	# stream stops at 1300 s — a strap dying mid-ride. Its surviving samples
	# average a perfectly plausible 150, so no bound would question the number; it
	# is only unrepresentative. (Ungated, such a row replaced a 1.385 EF outlier
	# with a 1.400 one and fed a dead strap's first nine minutes to 33 other
	# sessions' comparables.)
	_ = seed_ride!(ctx.db, "613", "Stream HR Truncated", "2026-02-12T09:00:00Z", "3600", "30000", "200", "18")
	_ = seed_power_hr_stream!(ctx.db, 613, 1300, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a stream that stops early is refused, not averaged over its surviving prefix", strjq!(ctx, ["activity", "613"], ".data.baselines.ef.known") == "false")?
	check!("...and the row falls back to its stored reading, which the bound then refuses", strjq!(ctx, ["activity", "613"], ".data.baselines.ef.current") == "0")?
	# ...and the gate's UPPER edge, which 613 cannot reach: this pins that
	# something is ACCEPTED, so a raised threshold cannot silently refuse real
	# sessions. 614 is SPARSE: 289 samples every 5 s across 1440 s of a 2400 s
	# ride. Two properties in one row: span 0.6 (just over the threshold, so
	# raising it refuses); count 289 against 2400 s (so a count rule refuses
	# too) — the only fixture that can tell span from count, every other HR
	# stream being 1 Hz where the two are the same number.
	_ = seed_ride!(ctx.db, "614", "Stream HR Sparse", "2026-02-13T09:00:00Z", "2400", "20000", "200", "18")
	_ = seed_sparse_power_hr_stream!(ctx.db, 614, 289, 5, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check_near!("a sparse stream that COVERS the session is accepted, unlike a dense one that stops", sfloat(strjq!(ctx, ["activity", "614"], ".data.baselines.ef.current")), 200.0 / 150.0, 0.01)?
	check!("...and it publishes the divisor on the activity payload too, not only on progress", strjq!(ctx, ["activity", "614"], ".data.avg_hr_scored") == "150")?
	# ...and the human line names BOTH, because it shares a screen with an EF verdict and the
	# two numbers disagreeing with nothing to distinguish them is the gap this change opened.
	# `progress` and `activity` printed 148 and 86 for one session with no label on either.
	check!("...and the human line shows the scored average with the recorded one named", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "614"]), "avg 150 (recorded 18)"))?
	# ...and the window's day detail reads the same scored average from the activity_hr
	# view the CLI's session screens read, so its "bpm avg" is this line's number
	check!("...and the activity_hr view the window reads holds the CLI's scored 150 and the recorded 18 stays on the mirror", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(h.avg_hr_scored) AS INTEGER) || '/' || CAST(ROUND(a.avg_hr) AS INTEGER) FROM activity_hr h JOIN activities a ON a.id = h.activity_id WHERE h.activity_id = 614;")) == "150/18")?
	# ...and the LISTING carries it too, which is the only surface that answers the
	# question in one call. `activity` needs one invocation per id, and `progress` reports a
	# count with no ids at all. Applying the bound to `avg_hr` instead does not identify the
	# refused rows, since the engine scores from streams: 614 stores 18 and scores perfectly
	# well.
	check!("the listing publishes the divisor, so a refusal is predictable from one call", strjq!(ctx, ["activities", "400"], "[.data[] | select(.id == 614) | \"\\(.avg_hr)/\\(.avg_hr_scored)\"] | first") == "18/150")?
	# ...and the FALLBACK arm, the only check on `a.avg_hr` in the listing's
	# COALESCE: every other fixture reaching it carries a stream. A CSV import,
	# or a sync stopped by the rate limit before its streams drained (the state
	# `doctor` reports), produces a row with no usable stream and an in-band
	# stored reading, and every such row would otherwise publish `avg_hr_scored:
	# 0` and read as refused.
	#
	# 618 is that row: a plausible stored reading and no stream whatsoever.
	_ = seed_ride!(ctx.db, "618", "Listing No Stream", "2026-02-17T09:00:00Z", "1300", "12000", "200", "142")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a streamless session falls back to its stored reading on the listing, not to 0", strjq!(ctx, ["activities", "400"], "[.data[] | select(.id == 618) | \"\\(.avg_hr)/\\(.avg_hr_scored)\"] | first") == "142/142")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 618; DELETE FROM activities WHERE id = 618;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ...and the gate's DENOMINATOR, which is `max(stream extent, moving_time)`
	# rather than moving time alone; only a stream running longer than its
	# session can tell the two apart, and 615 is the only such fixture.
	#
	# 615 is the stop-heavy shape the max() is for — 1600 s of elapsed stream
	# against 600 s of moving time, a ride with a long stop in it. Its strap is
	# live for 500 s in the middle. Against moving_time alone that reads as
	# 500/600 = 0.83 and passes comfortably; against the stream's own extent it
	# is 500/1600 = 0.31 and is refused, which is the honest answer — 500
	# seconds of heart rate across a 1600-second recording is not coverage.
	_ = seed_ride!(ctx.db, "615", "Stream HR Paused", "2026-02-14T09:00:00Z", "600", "6000", "200", "18")
	_ = seed_windowed_hr_stream!(ctx.db, 615, 1601, 550, 1050, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# `avg_hr_scored` and `ef.current`, NOT `ef.known`: 615 has no comparables, so
	# `known` is false whatever the gate does, and a check on it passes against the
	# very mutation it was written to catch. `avg_hr_scored` states the gate's effect
	# directly: 18 means it fell back to the stored reading.
	check!("a long stop does not turn a short strap window into coverage", strjq!(ctx, ["activity", "615"], ".data.avg_hr_scored") == "18")?
	check!("...and nothing is scored from it, which is what falling back to an 18 bpm reading means", strjq!(ctx, ["activity", "615"], ".data.baselines.ef.current") == "0")?
	# ...and the two ways the recorded-note goes wrong, neither of which 614 can show: it
	# differs from its stored reading by 132 bpm, so the note fires under any rule.
	#
	# 616 stores 150.4 against a 150 stream. The values differ by 0.4 — enough for a float
	# comparison — but both RENDER as "150", so deciding on the unrounded pair prints
	# "avg 150 (recorded 150)". Measured on the real database, that fired on 490 activities
	# and said nothing on 336 of them.
	_ = seed_ride!(ctx.db, "616", "Stream HR Rounds Same", "2026-02-15T09:00:00Z", "1300", "12000", "200", "150.4")
	_ = seed_power_hr_stream!(ctx.db, 616, 1300, 200, 150)
	# 617 records NO average at all — a stream-only session. `COALESCE` makes that 0.0, so an
	# unguarded note prints "(recorded 0)", asserting a measurement of zero where `avg 0` had
	# merely read as absent. The numeric-0 invariant (Output.roc, ADR 0009) is that a stored 0
	# here means NOT AVAILABLE, and `hr_known` is the field that says so.
	_ = seed_ride!(ctx.db, "617", "Stream HR Unrecorded", "2026-02-16T09:00:00Z", "1300", "12000", "200", "150")
	_ = seed_power_hr_stream!(ctx.db, 617, 1300, 200, 150)
	_ = sql!(ctx.db, "UPDATE activities SET avg_hr = NULL WHERE id = 617;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# Each of these two checks depends on a fixture LITERAL, so the
	# preconditions are asserted from the same payload the checks already read:
	# retargeting 617's UPDATE to a nonexistent id makes its check pass by the
	# rounding path instead of the hr_known path, and changing 616's stored
	# 150.4 to 150 makes the unrounded-comparison check vacuous.
	check!("616 really does differ as a float while agreeing as a string, which is its whole point", strjq!(ctx, ["activity", "616"], ".data.avg_hr") == "150.4" and strjq!(ctx, ["activity", "616"], ".data.avg_hr_scored") == "150")?
	check!("...and 617 really recorded nothing, so its check runs the hr_known path", strjq!(ctx, ["activity", "617"], ".data.hr_known") == "false")?
	check!("the note stays silent when both values render the same", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "616"]), "(recorded")))?
	check!("...and a session that recorded nothing is not given a recorded ZERO", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "617"]), "(recorded")))?
	# ...and neither check is passing because the line vanished: 616 still prints its average.
	check!("...while both still print the scored average itself", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "616"]), "avg 150") and Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "617"]), "avg 150"))?
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (616,617); DELETE FROM activity_segments WHERE activity_id IN (616,617); DELETE FROM activity_metrics WHERE activity_id IN (616,617); DELETE FROM activities WHERE id IN (616,617);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 615; DELETE FROM activity_segments WHERE activity_id = 615; DELETE FROM activity_metrics WHERE activity_id = 615; DELETE FROM activities WHERE id = 615;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 614; DELETE FROM activity_segments WHERE activity_id = 614; DELETE FROM activity_metrics WHERE activity_id = 614; DELETE FROM activities WHERE id = 614;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 613; DELETE FROM activity_segments WHERE activity_id = 613; DELETE FROM activity_metrics WHERE activity_id = 613; DELETE FROM activities WHERE id = 613;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 612; DELETE FROM activity_segments WHERE activity_id = 612; DELETE FROM activity_metrics WHERE activity_id = 612; DELETE FROM activities WHERE id = 612;")
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 611; DELETE FROM activity_segments WHERE activity_id = 611; DELETE FROM activity_metrics WHERE activity_id = 611; DELETE FROM activities WHERE id = 611;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ramp carries BOTH fields, and a short history reports an honest 0 rather than
	# today's whole CTL — which is what treating "no data 7 days back" as a CTL of 0 would
	# produce. The fixture has only a couple of days, so 0 is the correct answer here.
	# `| type` rather than `has(...)`: the value check below compares against 0.0, and
	# sfloat of a missing field is ALSO 0.0 — so presence and value together would still
	# pass if the field vanished or came back null. Asserting the JSON type is what makes
	# the pair non-vacuous.
	check!("summary ramp_7d is a number", strjq!(ctx, ["summary"], ".data.ramp_7d | type") == "number")?
	check!("summary ramp_28d_avg is a number", strjq!(ctx, ["summary"], ".data.ramp_28d_avg | type") == "number")?
	check_near!("short history ramps to an honest 0", sfloat(strjq!(ctx, ["summary"], ".data.ramp_7d")), 0.0, 0.001)?
	check_near!("...and so does the 28d average", sfloat(strjq!(ctx, ["summary"], ".data.ramp_28d_avg")), 0.0, 0.001)?
	check!("ctl_warming_up agrees it is short", strjq!(ctx, ["summary"], ".data.ctl_warming_up") == "true")?
	# the form verdict carries a weekly delta. Same non-vacuity trick as the ramp
	# checks above — assert the JSON type, because sfloat of a missing field is also 0.0
	# and value-alone would pass if the field disappeared.
	check!("summary form_delta_7d is a number", strjq!(ctx, ["summary"], ".data.form_delta_7d | type") == "number")?
	# This fixture has only a couple of days, so nothing reaches back a week. The flag must
	# say so rather than the 0.0 being read as "form held level" — that distinction is the
	# whole reason the field exists.
	check!("summary form_delta_known is a boolean too", strjq!(ctx, ["summary"], ".data.form_delta_known | type") == "boolean")?

	# ── interval detection (ADR 0008) ──────────────────────────────
	# a stream with 3 clean 180s@250W reps over a 120s@100W floor must detect
	# EXACTLY 3 work segments; the constant-200W ride (101) must detect NONE —
	# a steady effort has no interval structure, and inventing reps there is the
	# failure mode the structure gates exist to prevent.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,weighted_avg_watts,avg_watts,device_watts) VALUES (103,'interval ride','Ride','${ctx.d2}T18:00:00Z',1500,15000,50,180,180,1)")
	_ = seed_interval_stream!(ctx.db, 103)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("interval ride detects exactly 3 work segments", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=103 AND kind='work';")) == "3")?
	check!("steady ride detects zero segments", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=101;")) == "0")?
	check!("work reps sit near 250W", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=103 AND kind='work' AND avg_signal BETWEEN 235 AND 265;")) == "3")?
	# the activity payload carries the structure — WIRING check (count + non-empty
	# summary), not just types: a type-only check passes on an unwired field
	check!("activity JSON carries 3 work segments", strjq!(ctx, ["activity", "103"], "[.data.segments[] | select(.kind == \"work\")] | length") == "3")?
	check!("activity JSON interval_summary is non-empty", strjq!(ctx, ["activity", "103"], ".data.interval_summary | length > 3") == "true")?
	check!("activity JSON says detection was attempted", strjq!(ctx, ["activity", "103"], ".data.detection_attempted") == "true")?
	# ordinal 0 is the warmup and ordinals ascend with start_s — a scrambled insert
	# order would flip the drift verdict's sign while every count check stays green
	check!("ordinal 0 is the warmup", Str.trim(sql!(ctx.db, "SELECT kind FROM activity_segments WHERE activity_id=103 AND ordinal=0;")) == "warmup")?
	check!("ordinals ascend with start_s", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM (SELECT ordinal, start_s, LAG(start_s) OVER (ORDER BY ordinal) AS prev FROM activity_segments WHERE activity_id=103) WHERE prev IS NOT NULL AND start_s <= prev;")) == "0")?
	# work durations, not just counts — the seeded reps are 180 s
	check!("work reps last ~180s", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=103 AND kind='work' AND dur_s BETWEEN 176 AND 184;")) == "3")?
	# the seeded stream has NO heartrate: HR columns must be NULL (honest absence),
	# never 0 posing as a measurement
	check!("absent HR stores NULL, not zero", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=103 AND kind='work' AND (peak_hr IS NOT NULL OR avg_hr IS NOT NULL OR rec_drop_60s IS NOT NULL);")) == "0")?
	# computed tier: segments live and die WITH the metrics row — every real
	# invalidation path (stream arrival, rating, prune) deletes both, and the next
	# analyze rebuilds both. Deleting segments alone is not a supported operation:
	# analyze keys recompute off the metrics row, and an empty segments set is a
	# legitimate result (steady ride), not a "please recompute" marker.
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id=103; DELETE FROM activity_metrics WHERE activity_id=103;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("segments rebuild with the metrics row", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments WHERE activity_id=103 AND kind='work';")) == "3")?
	# ── pace decoupling ─────────────────────────────────────
	# a run with pace+HR streams gets a real decoupling number (HR steps up in the
	# second half at constant speed => positive drift); a meter-less RIDE with the
	# same streams stays NULL — terrain speed over HR is not efficiency
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (104,'drift run','Run','${ctx.d2}T07:00:00Z',1300,4000,145);")
	_ = seed_pace_hr_stream!(ctx.db, 104, 1300, 3)
	# a comparable earlier run with the same name, so progress has a group to score
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (106,'drift run','Run','${ctx.d1}T07:00:00Z',1300,4000,144);")
	_ = seed_pace_hr_stream!(ctx.db, 106, 1300, 3)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (105,'meterless ride','Ride','${ctx.d2}T09:00:00Z',1300,9000);")
	_ = seed_pace_hr_stream!(ctx.db, 105, 1300, 7)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# F3 companion (see the flag block above): a row WITH an HR stream reads
	# zones_known true — 104's pace_hr stream carries in-band HR samples
	check!("streamed-hr row: zones_known true", strjq!(ctx, ["activity", "104"], ".data.zones_known") == "true")?
	run_drift = Str.trim(sql!(ctx.db, "SELECT ROUND(COALESCE(decoupling_pct, -999), 1) FROM activity_metrics WHERE activity_id=104;"))
	check!("run decoupling is computed and positive", sfloat(run_drift) > 0.0)?
	check!("meter-less ride decoupling stays NULL", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id=105 AND decoupling_pct IS NOT NULL;")) == "0")?
	check!("activity JSON labels the run drift as pace", strjq!(ctx, ["activity", "104"], ".data.decoupling_signal") == "pace")?
	# splits: 104 covers 3900m at 3 m/s, so three full kilometres and a 900m
	# partial tail; each full km crosses ~333-334s in, the HR stream fills
	# hr_known, and elev rides 104's altitude stream so elev_known is true
	check!("splits: 3.9km yields three full kms and a partial tail", strjq!(ctx, ["activity", "104"], ".data.splits | length") == "4")?
	check!("splits: a full km takes ~333s at 3 m/s and knows its HR", strjq!(ctx, ["activity", "104"], ".data.splits[0] | (.elapsed_s >= 333 and .elapsed_s <= 335 and .hr_known == true and .elev_known == true)") == "true")?
	check!("splits: the tail is partial, not padded to a full km", strjq!(ctx, ["activity", "104"], ".data.splits[3].distance_m < 950") == "true")?
	# an altitude-less run (a watch without a barometer — a REAL common case) still
	# gets its drift, labeled "speed" so nobody reads terrain effects as grade-adjusted
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (107,'barometerless run','Run','${ctx.d2}T05:00:00Z',1300,4000,140);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) SELECT 107, json_remove(raw_json, '$.altitude') FROM streams WHERE activity_id = 104;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("altitude-less run drift is known", strjq!(ctx, ["activity", "107"], ".data.decoupling_known") == "true")?
	check!("altitude-less run drift is labeled speed", strjq!(ctx, ["activity", "107"], ".data.decoupling_signal") == "speed")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id=107; DELETE FROM activity_segments WHERE activity_id=107; DELETE FROM streams WHERE activity_id=107; DELETE FROM activities WHERE id=107;")

	# a run whose stream CARRIES a watts channel flagged device_watts=0
	# must still label its drift "pace" — the label is stored provenance from
	# analyze's gated routing, never re-derived from the raw stream
	_ = sql!(ctx.db, "UPDATE activities SET device_watts = 0 WHERE id = 104;")
	_ = sql!(ctx.db, "UPDATE streams SET raw_json = (SELECT json_insert(raw_json, '$.watts', json('{\"data\": ' || (SELECT json_extract(raw_json,'$.heartrate.data') FROM streams WHERE activity_id=104) || '}')) FROM streams s2 WHERE s2.activity_id=104) WHERE activity_id = 104;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id=104; DELETE FROM activity_segments WHERE activity_id=104;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("estimated-watts run still labels drift as pace", strjq!(ctx, ["activity", "104"], ".data.decoupling_signal") == "pace")?
	# progress rows carry the per-session drift with its known flag, pinned
	# PER SESSION so a flag inversion cannot pass on some other session's row
	check!("the drift run's session is known and positive", strjq!(ctx, ["progress", "${ctx.d2}"], "[.data.groups[] | select(.name | contains(\"drift run\")) | .sessions[] | select(.date == \"${ctx.d2}\")] | .[0] | (.decoupling_known == true and .decoupling_pct > 0)") == "true")?
	# ...and every group publishes `hidden`, so `sessions | length` is never read
	# as the whole history — the payload is the half the coaching agent reads, and
	# a group holding one session with `hidden: 10` is a workout done eleven times
	# PRESENT-ON-EVERY-GROUP, not one: a producer emitting it for some
	# groups would satisfy a single-group check. `has("hidden")`, not `.hidden >=
	# 0`: absent reads as null, and `null >= 0` is false — the shape check is the
	# one that speaks.
	check!("every progress group publishes its hidden count", strjq!(ctx, ["progress", "${ctx.d2}"], "[.data.groups[] | has(\"hidden\")] | all") == "true")?
	# ...and it carries the COUNT, not just the key: pinning
	# `hidden: 0` in the payload left `just test` and `just schema-check` both green, because
	# every group in the fixture was already 0 and the value was never observed. One more row
	# of the same shape — same name, same date family, no `avg_hr`, so the EF lens refuses it
	# — makes the difference visible.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (108,'drift run','Run','${ctx.d1}T07:00:00Z',1300,4000);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and the count is the real number, not a constant", strjq!(ctx, ["progress", "${ctx.d2}"], "[.data.groups[] | select(.name | contains(\"drift run\")) | .hidden] | join(\",\")") == "1")?
	# ...and the SCOPE gate, which the checks above cannot reach: `drift run` is
	# an EXACT name, so anchor_filter never truncates and `scope_dropped` is 0
	# by construction, and `hidden` could shrink to `lens_dropped` alone without
	# them noticing, which would present a withheld session's group as starting
	# later than it did. An AUTO-NAMED group reaches it: anchor at 20 km,
	# sibling at 40 km, withheld by SCOPE while perfectly scorable. Both halves
	# asserted separately AND against their sum — with `hidden` reduced, both
	# split fields are untouched, so the identity is the ONLY assertion that
	# reads `hidden` itself.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (109,'Morning Ride','Ride','${ctx.d2}T06:00:00Z',3600,20000,140),(110,'Morning Ride','Ride','${ctx.d1}T06:00:00Z',3600,40000,141);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the scope gate is counted too, and reported apart from the lens gate", strjq!(ctx, ["progress", "${ctx.d2}"], "[.data.groups[] | select(.name | startswith(\"Morning Ride\")) | (.hidden_scope == 1) and (.hidden_lens == 0) and (.hidden == .hidden_scope + .hidden_lens)] | join(\",\")") == "true")?
	# ...and REBUILD, because `daily_load` is derived and keyed by day: deleting the
	# rows leaves their TSS behind — +55 TSS on each of d1 and d2 and CTL a third
	# higher, surviving out of this scenario into the 24 that share this database — reaching
	# no assertion today, because an intervening `analyze` happens to rebuild before the CTL
	# consumers run, and a trap for whoever adds the next CTL check in that window.
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (109,110); DELETE FROM activities WHERE id IN (109,110);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id=108; DELETE FROM activities WHERE id=108;")
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (104,105,106); DELETE FROM activity_metrics WHERE activity_id IN (104,105,106); DELETE FROM streams WHERE activity_id IN (104,105,106); DELETE FROM activities WHERE id IN (104,105,106);")

	# ── sport words: human words widen to Strava families, and an empty
	# result names the sports that exist instead of a silent empty table ──
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (310,'gravel jaunt','GravelRide','${ctx.d1}T10:00:00Z',3600,30000);")
	check!("'bike' finds Ride AND GravelRide", strjq!(ctx, ["top", "distance", "10", "bike"], "[.data[].sport] | unique | length >= 2") == "true")?
	check!("'BIKE' matches case-insensitively", strjq!(ctx, ["top", "distance", "10", "BIKE"], ".data | length >= 2") == "true")?
	check!("a non-family literal filters exactly", strjq!(ctx, ["top", "distance", "10", "GravelRide"], "[.data[].sport] | unique | join(\",\")") == "GravelRide")?
	# 'ride' IS a family key and deliberately widens — pinned so the semantic is
	# a documented choice, not an accident
	check!("'ride' widens to its family", strjq!(ctx, ["top", "distance", "10", "ride"], "[.data[].sport] | unique | length >= 2") == "true")?
	# empty because the METRIC is missing, not the sport: the hint must say so
	# instead of denying the sport exists while listing it
	metric_hint = stride_human!(ctx.bin, ctx.home, ["top", "power", "10", "gravelride"])
	check!("metric-empty hint blames the metric, not the sport", Str.contains(metric_hint, "but none with"))?
	# power-curve rides the same filter machinery — cover it at all (it had zero e2e)
	check!("power-curve has real points bare", strjq!(ctx, ["pc"], ".data.points | length > 0") == "true")?
	check!("a family word still reaches the curve's watts", strjq!(ctx, ["pc", "90", "bike"], "[.data.points[].watts] | max > 0") == "true")?
	unknown_top = stride_human!(ctx.bin, ctx.home, ["top", "distance", "10", "kayak"])
	check!("unknown sport names the sports that exist", Str.contains(unknown_top, "sports in your data") and Str.contains(unknown_top, "GravelRide"))?
	check!("activities honors the family too", strjq!(ctx, ["activities", "10", "bike"], "[.data[].sport] | unique | length >= 2") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 310;")

	# ── power population invariant: FTP derives from the sport FAMILY. A
	# GravelRide with no gravel power history inherits the family's 20-min best
	# (activity 101's 200W stream -> FTP 190) instead of scoring against an
	# empty window — the curve and the FTP it explains read the same population.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (320,'gravel loop','GravelRide','${ctx.d2}T15:00:00Z',3600,25000,180,180,1);")
	# the INSERT trigger canonicalized the family — the query population is the
	# stored COLUMN (sargable), never a CASE at query time
	check!("insert trigger stores the canonical family", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') FROM activities WHERE id=320;")) == "Ride")?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a family sport inherits the family FTP", Str.trim(sql!(ctx.db, "SELECT CAST(ftp_used AS INTEGER) FROM activity_metrics WHERE activity_id=320;")) == "190")?
	# ...and an out-of-family sport still derives from nothing but itself — the
	# guard against OVER-collapsing, which pins that the family rule widens no
	# population it shouldn't
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (321,'ski erg','Ski','${ctx.d2}T16:00:00Z',1800,0,150,150,1);")
	check!("non-family sport passes through as its own family", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') FROM activities WHERE id=321;")) == "Ski")?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("an out-of-family sport keeps its own empty window", Str.trim(sql!(ctx.db, "SELECT CAST(COALESCE(ftp_used,0) AS INTEGER) FROM activity_metrics WHERE activity_id=321;")) == "0")?
	# a sport_type EDIT re-canonicalizes through the UPDATE trigger
	_ = sql!(ctx.db, "UPDATE activities SET sport_type='TrailRun' WHERE id=321;")
	check!("update trigger re-canonicalizes the family", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') FROM activities WHERE id=321;")) == "Run")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (320,321); DELETE FROM activity_metrics WHERE activity_id IN (320,321); DELETE FROM activities WHERE id IN (320,321);")

	# ── skill contract drift guard: the coach skill is a CLIENT of the
	# CLI contract, so it must never instruct a command the CLI refuses, such as
	# `config set ftp_ride`. Retired interfaces must never reappear in the
	# shipped skill.
	skill_text = sh!("cat skills/stride/SKILL.md")
	# sh! swallows errors into "" — assert readability FIRST so a moved/renamed
	# skill file fails loudly here instead of green-lighting the negative checks
	check!("skill file is readable", !(Str.is_empty(skill_text)))?
	check!("skill never sets FTP via config", !(Str.contains(skill_text, "config set ftp")))?
	# banning exact spellings misses re-worded drift ("config vs
	# estimated" carried the same dead flags without any banned string) — ban the
	# SEMANTIC phrase too, and pin the real key names positively: a positive
	# assert catches wrong-key drift the denylist can never enumerate
	check!("skill carries no dead ftp.stale flag", !(Str.contains(skill_text, "ftp.stale")) and !(Str.contains(skill_text, "detraining: true")) and !(Str.contains(skill_text, "config vs estimated")))?
	check!("skill names the real ftp keys", Str.contains(skill_text, "best_20min_w_60d") and Str.contains(skill_text, "estimated_ftp_w"))?
	check!("skill names the real pc/summary keys", Str.contains(skill_text, "dur_s") and !(Str.contains(skill_text, "duration_s")) and Str.contains(skill_text, "form_delta_known") and !(Str.contains(skill_text, "form_delta_7d_known")))?
	check!("skill documents the envelope", Str.contains(skill_text, "schema_version"))?
	# derived from the engine's own platform URL, never pinned here: a pinned
	# string enforces whatever the skill said when the pin was written, so a
	# platform bump would pass while the skill kept naming the old version.
	# major.minor is the claim (a patch or rc suffix is not a different line).
	platform_mm = Str.trim(sh!("grep -o 'basic-cli/releases/download/[^/]*' src/cli/main.roc | head -1 |  cut -d/ -f4 | cut -d. -f1-2"))
	check!("the engine's platform version is readable at all", !(Str.is_empty(platform_mm)))?
	check!("skill names the current platform", Str.contains(skill_text, "basic-cli ${platform_mm}"))?
	# ...and the commands it teaches exist: spot-check the ones this guard grew from
	check!("skill documents the derived-key refusal", Str.contains(skill_text, "derived_key"))?
	# The Codex plugin manifest carries its OWN version, which is a second place the
	# released number can rot. Compared against `.release-please-manifest.json` rather
	# than against `src/cli/main.roc`'s string: the manifest is what release-please actually
	# writes, so this fails on the release PR itself if the bump did not reach the plugin,
	# rather than one release later when someone reads the plugin card and sees 0.9.0.
	# jq, not sed: a sed pattern returns "" on a minified file, a prerelease suffix, or
	# the +codex cachebuster the plugin update loop writes — all reported as the WRONG
	# version when the truth is "could not parse". jq reads the value however formatted.
	# `// empty`, not bare: jq prints the STRING "null" for an absent key at rc 0, so a
	# simultaneous two-file key loss would compare "null" == "null" and pass; with
	# `// empty` absence becomes "" and the readability check below catches it by design.
	rp_version = Str.trim(sh!("jq -r '.\".\" // empty' .release-please-manifest.json"))
	plugin_version = Str.trim(sh!("jq -r '.version // empty' .codex-plugin/plugin.json"))
	check!("the release version is readable at all", !(Str.is_empty(rp_version)))?
	check!("...and the Codex plugin manifest names that same version", plugin_version == rp_version)?
	# the Claude plugin manifest mirrors the Codex one - same canonical
	# skills/ directory, same release-written version, same rot risk
	claude_plugin_version = Str.trim(sh!("jq -r '.version // empty' .claude-plugin/plugin.json"))
	check!("...and the Claude plugin manifest names it too", claude_plugin_version == rp_version)?
	# the three manifest descriptions (claude plugin, marketplace entry, codex
	# plugin) are marketing copy, not routing - but they are the one ungated
	# triple-copy left, so equality is pinned in the shim-pin spirit
	desc_a = Str.trim(sh!("jq -r '.description // empty' .claude-plugin/plugin.json"))
	desc_b = Str.trim(sh!("jq -r '.plugins[0].description // empty' .claude-plugin/marketplace.json"))
	desc_c = Str.trim(sh!("jq -r '.description // empty' .codex-plugin/plugin.json"))
	check!("the three plugin-manifest descriptions are one string", !(Str.is_empty(desc_a)) and desc_a == desc_b and desc_a == desc_c)?
	# the in-checkout shim (.claude/skills) is RETIRED: the Claude plugin
	# resolves the canonical skills/ directory for every session, so the one
	# copy of the routing description is SKILL.md's own frontmatter. A shim
	# reappearing would resurrect the drift surface the plugin removed.
	check!("no repo-local Claude shim exists to drift", Str.is_empty(Str.trim(sh!("ls .claude/skills 2>/dev/null || true"))))?
	# the skill must TELL the coach to pass --json, and must not teach the
	# retired environment detection as a way to get machine output
	check!("skill instructs passing --json", Str.contains(skill_text, "PASS `--json` ON EVERY QUERY"))?
	# the skill must not teach ANY environment sniffing as a way to get machine
	# output — STRIDE_FORMAT is a session default, the flag is the instruction.
	# Exact-phrase bans miss paraphrase; the tree has zero occurrences of the
	# retired name, so banning the name itself is both free and airtight. The
	# help text is a doc too, and is held to the same ban.
	help_text_out = stride_human!(ctx.bin, ctx.home, ["--help"])
	check!("help text teaches no environment detection", !(Str.contains(help_text_out, "CLAUDECODE")) and !(Str.contains(help_text_out, "JSON for tools")))?
	check!("help text documents the flag", Str.contains(help_text_out, "--json"))?
	# analyze scores each session in TSS or session-RPE load, so the help names
	# what it computes load, not TSS
	check!("help text says analyze computes load, not TSS", Str.contains(help_text_out, "compute training metrics: load, zones, fitness,"))?
	# the help names each command in a new athlete's words: fitness, fatigue
	# and form rather than their acronyms, and no internal term at all
	check!("help text names fitness, fatigue and form in plain words", Str.contains(help_text_out, "projected fitness, fatigue and form on each event") and Str.contains(help_text_out, "fitness, fatigue and form on a date"))?
	check!("...and says what sync re-reads and what viz tick does", Str.contains(help_text_out, "re-check the\n") and Str.contains(help_text_out, "expire stale ones, set aside all but the newest"))?
	check!("...and uses no internal term, by the one list the window and the source guards share (${Str.join_with(Words.bare(help_text_out), ", ")})", List.is_empty(Words.bare(help_text_out)))?
	check!("skill teaches no environment detection", !(Str.contains(skill_text, "CLAUDECODE")) and !(Str.contains(skill_text, "detected automatically")))?

	# ── the JSON contract as a tested artifact ────────────────────
	#
	# schemas/v3/*.json is the ONE source of truth for the machine interface;
	# tools/validate.jq checks a payload and prints one line per violation.
	# additionalKeys:false is the drift catcher — a payload that GAINS a field
	# without a schema update fails here. An empty capture must not read as
	# "conforms" (a crashing binary leaves jq with nothing), and stderr stays
	# out of the pipe because commands that NARRATE to stderr by design (ADR
	# 0007) would corrupt the JSON; so fail explicitly on an empty payload.
	validate! = |cmd, schema| validate_schema!(ctx, cmd, schema)
	check!("summary conforms to its schema", validate!("summary", "summary") == "")?
	check!("plan conforms to its schema", validate!("plan", "plan") == "")?
	check!("activity conforms to its schema", validate!("activity 101", "activity") == "")?
	# 101 is the STEADY ride — zero segments, so its `segments` item schema (ten
	# required keys and two enums) passes vacuously on an empty array. 103 is the
	# interval ride and carries every segment kind, so it is what actually
	# exercises those declarations. It is deleted at the end of the schema block, far below.
	check!("interval activity conforms (non-empty segments)", validate!("activity 103", "activity") == "")?
	# ── spending the CP model ────────────────────────────────
	# The fixture has no 5/10/20-min power bests spread widely enough to fit a
	# CP model, so both features must REFUSE rather than invent one — which is
	# the behaviour that matters most, since a fabricated CP would silently
	# mis-scale every W' number downstream.
	check!("no CP fit is an in-band refusal, not a number", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "300"]), "no_cp_fit"))?
	# fit_points counts the bests AVAILABLE, on every command that publishes it,
	# even on a refused fit, so the key has one meaning; `cp` of 0 is the
	# refusal signal. This fixture refuses a fit while having bests, so it
	# distinguishes the two meanings.
	check!("a refused fit still counts the bests it had", strjq!(ctx, ["pc"], ".data | (.cp == 0) and (.fit_points > 0)") == "true")?
	check!("a non-numeric power is refused", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "abc"]), "bad_watts"))?
	check!("a negative power is refused", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "-50"]), "bad_watts"))?
	check!("an exponent power is refused", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "3e2"]), "bad_watts"))?
	# F64.from_str accepts nan/inf, and `w <= 0.0` is FALSE for NaN, so these
	# sailed past the guard: JSON mode died with JsonEncodeFailed(NaN) outside
	# the envelope, and human mode printed "~0:00" and exited 0. The refusal
	# must be an ENVELOPE, so assert the code AND that the output still parses
	# as the contract rather than merely lacking a number.
	nan_out = stride!(ctx.bin, ctx.home, ["tte", "nan"])
	check!("NaN is refused in-band, not at the encoder", Str.contains(nan_out, "bad_watts") and !(Str.contains(nan_out, "JsonEncodeFailed")))?
	check!("infinity is refused", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "Infinity"]), "bad_watts"))?
	check!("an absurd power is refused", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "1e9"]), "bad_watts"))?
	# 5000 reaches the RANGE guard; nan/Infinity/1e9 above do not, because
	# the strict arg_f64 refuses them at the parse layer first. This keeps the `w >
	# 3000.0` ceiling and the `!(w > 0.0)` form pinned.
	check!("a power over the ceiling is refused BY THE CEILING", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "5000"]), "under 3000"))?
	check!("...and zero is refused by the same guard", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "0"]), "positive number"))?
	check!("a plausible power is NOT refused by the ceiling", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "3000"]), "no_cp_fit"))?
	check!("without a fit, W' balance is flagged unknown rather than zeroed", strjq!(ctx, ["activity", "101"], ".data.w_prime_balance | (.known == false) and ((.known | type) == \"boolean\")") == "true")?
	check!("...and the fit it would have used travels with it", strjq!(ctx, ["activity", "101"], ".data.w_prime_balance | has(\"cp_used\") and has(\"fit_points\")") == "true")?
	# ── rep-level comparison ──────────────────────────────────────
	# 103 is the fixture's interval ride, so it anchors `reps`. The shape block
	# is the comparability rule made visible; a session whose rep COUNT or
	# rep-duration BAND differs must not appear beside it.
	check!("reps anchors on the interval ride", strjq!(ctx, ["reps"], ".data.anchor_activity_id") == "103")?
	# ...and an unrankable timestamp cannot steal that anchor: the date
	# guards inspect substr(start_local, 1, 10) only, so a valid date with
	# `T37:00:00` sails through and simply wins the `ORDER BY … LIMIT 1` — a
	# wrong anchor silently reframes every comparison. Of the sites ranking by
	# timestamp, this one is checked because its consequence is a wrong ANSWER,
	# not a wrong order.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (7710,'impossible-time interval','Ride',(SELECT substr(start_local,1,10) FROM activities WHERE id=103) || 'T37:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) SELECT 7710, ordinal, kind, start_s, dur_s, avg_signal, signal FROM activity_segments WHERE activity_id = 103;")
	check!("...and an unrankable timestamp cannot steal the reps anchor", strjq!(ctx, ["reps"], ".data.anchor_activity_id") == "103")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 7710; DELETE FROM activities WHERE id = 7710;")
	check!("reps states the shape it compared on", strjq!(ctx, ["reps"], ".data.shape | (.rep_count > 0) and (.band_hi_s > .band_lo_s)") == "true")?
	check!("every session shares the anchor's rep count", strjq!(ctx, ["reps"], "[.data.sessions[].rep_count] | unique | length == 1") == "true")?
	check!("...and every rep duration sits inside the stated band", strjq!(ctx, ["reps"], ".data as $d | [$d.sessions[].mean_dur_s | (. >= $d.shape.band_lo_s and . < $d.shape.band_hi_s)] | all") == "true")?
	# a second genuinely comparable session, so the rep-count and band
	# assertions above are not trivially true on a one-row result: a
	# single-session fixture cannot see the count filter, the rep ordering or
	# the fade sign
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts,avg_hr) VALUES (331,'earlier comparable','Ride','Ride',date('${ctx.d1}','-20 days')||'T06:00:00Z',1800,15000,200,200,1,150);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal,avg_hr) VALUES (331,0,'work',0,300,200.0,'power',140.0),(331,1,'work',400,300,190.0,'power',150.0),(331,2,'work',800,300,180.0,'power',160.0);")
	check!("a second comparable session appears", strjq!(ctx, ["reps"], ".data.sessions | length >= 2") == "true")?
	# fade SIGN: 331 descends 200->180, so its fade must be NEGATIVE. Flipping
	# the subtraction in Report.roc must fail here.
	check!("fade is last minus first, signed", strjq!(ctx, ["reps"], "[.data.sessions[] | select(.id == 331) | .fade_signal] | .[0] < 0") == "true")?
	# rep ORDER: reps must be in ordinal order, so the first is the 200W one
	check!("reps are in ordinal order", strjq!(ctx, ["reps"], "[.data.sessions[] | select(.id == 331) | .reps[0].avg_signal] | .[0] == 200") == "true")?
	check!("hr rise spans first to last rep", strjq!(ctx, ["reps"], "[.data.sessions[] | select(.id == 331) | .hr_rise_bpm] | .[0] == 20") == "true")?
	check!("each session reports its own dispersion", strjq!(ctx, ["reps"], "[.data.sessions[] | has(\"uniformity\") and has(\"min_dur_s\") and has(\"max_dur_s\")] | all") == "true")?
	check!("the payload discloses how many matched", strjq!(ctx, ["reps"], ".data.matched_total >= (.data.sessions | length)") == "true")?
	# ── each guarantee above gets a mutation-killing probe ─────────────
	# count: a 4-rep session whose mean duration sits in the SAME band must be
	# excluded, or `HAVING COUNT(*) = :reps` is untested (it was)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (332,'four reps','Ride','Ride',date('${ctx.d1}','-19 days')||'T06:00:00Z',1800,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (332,0,'work',0,300,200.0,'power'),(332,1,'work',400,300,200.0,'power'),(332,2,'work',800,300,200.0,'power'),(332,3,'work',1200,300,200.0,'power');")
	check!("a different rep COUNT is not comparable", strjq!(ctx, ["reps"], "[.data.sessions[].id] | index(332) == null") == "true")?
	# signal: watts and m/s must never share a column
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (333,'pace signal','Ride','Ride',date('${ctx.d1}','-18 days')||'T06:00:00Z',1800,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (333,0,'work',0,300,4.0,'pace'),(333,1,'work',400,300,4.0,'pace'),(333,2,'work',800,300,4.0,'pace');")
	check!("a different SIGNAL is not comparable", strjq!(ctx, ["reps"], "[.data.sessions[].id] | index(333) == null") == "true")?
	# hr span: HR on the MIDDLE rep only must read unknown, not a narrowed span
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (334,'middle hr','Ride','Ride',date('${ctx.d1}','-17 days')||'T06:00:00Z',1800,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal,avg_hr) VALUES (334,0,'work',0,300,200.0,'power',140.0),(334,1,'work',400,300,200.0,'power',150.0),(334,2,'work',800,300,200.0,'power',NULL);")
	# HR on reps 1 and 2 but NOT the last: a "first-to-last" rise must not be
	# reported from reps 1-2. Two HR-bearing reps is what makes this
	# discriminate — a single one reads unknown either way.
	check!("hr rise is unknown unless BOTH end reps carry it", strjq!(ctx, ["reps"], "[.data.sessions[] | select(.id == 334) | .hr_rise_known] | .[0] == false") == "true")?
	# ── the ranking itself, pinned ───────────────────────────────────────
	# A dedicated anchor (uniformity 1.36 — inside the 1.6x gate but NOT the most
	# uniform), ten candidates whose uniformity IMPROVES with age, six uneven
	# ones: rank order is the reverse of date order and the anchor sits mid-pack,
	# so ranking-by-uniformity, the anchor pin and the display re-sort can each
	# fail independently (all-1.0 probes with the anchor newest made every
	# ordering pick the same rows).
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (336,'ranking anchor','Ride','Ride','2099-06-01T06:00:00Z',3000,200,200,1),(340,'rank uniform 0','Ride','Ride','2099-01-02T06:00:00Z',3000,200,200,1),(341,'rank uniform 1','Ride','Ride','2099-01-03T06:00:00Z',3000,200,200,1),(342,'rank uniform 2','Ride','Ride','2099-01-04T06:00:00Z',3000,200,200,1),(343,'rank uniform 3','Ride','Ride','2099-01-05T06:00:00Z',3000,200,200,1),(344,'rank uniform 4','Ride','Ride','2099-01-06T06:00:00Z',3000,200,200,1),(345,'rank uniform 5','Ride','Ride','2099-01-07T06:00:00Z',3000,200,200,1),(346,'rank uniform 6','Ride','Ride','2099-01-08T06:00:00Z',3000,200,200,1),(347,'rank uniform 7','Ride','Ride','2099-01-09T06:00:00Z',3000,200,200,1),(348,'rank uniform 8','Ride','Ride','2099-01-10T06:00:00Z',3000,200,200,1),(349,'rank uniform 9','Ride','Ride','2099-02-02T06:00:00Z',3000,200,200,1),(360,'rank uneven 0','Ride','Ride','2099-05-20T06:00:00Z',3000,200,200,1),(361,'rank uneven 1','Ride','Ride','2099-05-21T06:00:00Z',3000,200,200,1),(362,'rank uneven 2','Ride','Ride','2099-05-22T06:00:00Z',3000,200,200,1),(363,'rank uneven 3','Ride','Ride','2099-05-23T06:00:00Z',3000,200,200,1),(364,'rank uneven 4','Ride','Ride','2099-05-24T06:00:00Z',3000,200,200,1),(365,'rank uneven 5','Ride','Ride','2099-05-25T06:00:00Z',3000,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (336,0,'work',0,700,260.0,'power'),(336,1,'work',900,800,255.0,'power'),(336,2,'work',1900,950,250.0,'power'),(340,0,'work',0,800,200.0,'power'),(340,1,'work',1000,800,200.0,'power'),(340,2,'work',2000,800,200.0,'power'),(341,0,'work',0,800,200.0,'power'),(341,1,'work',1000,800,200.0,'power'),(341,2,'work',2000,807,200.0,'power'),(342,0,'work',0,800,200.0,'power'),(342,1,'work',1000,800,200.0,'power'),(342,2,'work',2000,814,200.0,'power'),(343,0,'work',0,800,200.0,'power'),(343,1,'work',1000,800,200.0,'power'),(343,2,'work',2000,821,200.0,'power'),(344,0,'work',0,800,200.0,'power'),(344,1,'work',1000,800,200.0,'power'),(344,2,'work',2000,828,200.0,'power'),(345,0,'work',0,800,200.0,'power'),(345,1,'work',1000,800,200.0,'power'),(345,2,'work',2000,835,200.0,'power'),(346,0,'work',0,800,200.0,'power'),(346,1,'work',1000,800,200.0,'power'),(346,2,'work',2000,842,200.0,'power'),(347,0,'work',0,800,200.0,'power'),(347,1,'work',1000,800,200.0,'power'),(347,2,'work',2000,849,200.0,'power'),(348,0,'work',0,800,200.0,'power'),(348,1,'work',1000,800,200.0,'power'),(348,2,'work',2000,856,200.0,'power'),(349,0,'work',0,800,200.0,'power'),(349,1,'work',1000,800,200.0,'power'),(349,2,'work',2000,863,200.0,'power'),(360,0,'work',0,500,200.0,'power'),(360,1,'work',1200,800,200.0,'power'),(360,2,'work',2400,1100,200.0,'power'),(361,0,'work',0,500,200.0,'power'),(361,1,'work',1200,800,200.0,'power'),(361,2,'work',2400,1100,200.0,'power'),(362,0,'work',0,500,200.0,'power'),(362,1,'work',1200,800,200.0,'power'),(362,2,'work',2400,1100,200.0,'power'),(363,0,'work',0,500,200.0,'power'),(363,1,'work',1200,800,200.0,'power'),(363,2,'work',2400,1100,200.0,'power'),(364,0,'work',0,500,200.0,'power'),(364,1,'work',1200,800,200.0,'power'),(364,2,'work',2400,1100,200.0,'power'),(365,0,'work',0,500,200.0,'power'),(365,1,'work',1200,800,200.0,'power'),(365,2,'work',2400,1100,200.0,'power');")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (370,'ratio worse spread better','Ride','Ride','2099-04-01T06:00:00Z',3000,200,200,1),(371,'ratio better spread worse','Ride','Ride','2099-04-02T06:00:00Z',3000,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (370,0,'work',0,600,200.0,'power'),(370,1,'work',900,600,200.0,'power'),(370,2,'work',1900,680,200.0,'power'),(371,0,'work',0,800,200.0,'power'),(371,1,'work',900,800,200.0,'power'),(371,2,'work',1900,890,200.0,'power');")
	check!("the window caps at 12 rows", strjq!(ctx, ["reps", "2099-06-01"], ".data.sessions | length == 12") == "true")?
	check!("...and matched_total exceeds them, so truncation is visible", strjq!(ctx, ["reps", "2099-06-01"], ".data.matched_total > (.data.sessions | length)") == "true")?
	check!("the window keeps the most uniform, not the most recent", strjq!(ctx, ["reps", "2099-06-01"], "[.data.sessions[].id | select(. >= 360 and . <= 365)] | length == 0") == "true")?
	# WHICH dispersion metric ranks, not merely that one does. The pair disagrees
	# by construction: 600/600/680 has ratio 1.133 / spread 80 / max 680, while
	# 800/800/890 has ratio 1.1125 / spread 90 / max 890 — the RATIO prefers 371,
	# spread and max both prefer 370. Ten strictly-more-uniform candidates sit
	# above, so the window's last slot goes to exactly one of the pair. Swapping
	# the key silently readmits sessions at 6.9x uniformity.
	check!("ranking uses the RATIO, not absolute spread or max duration", strjq!(ctx, ["reps", "2099-06-01"], ".data as $d | ([$d.sessions[].id] | index(371) != null) and ([$d.sessions[].id] | index(370) == null)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (370,371); DELETE FROM activities WHERE id IN (370,371);")
	check!("the anchor keeps its row even when others are more uniform", strjq!(ctx, ["reps", "2099-06-01"], "[.data.sessions[].id] | index(336) != null") == "true")?
	check!("rows are displayed newest first, whatever the ranking", strjq!(ctx, ["reps", "2099-06-01"], "[.data.sessions[].date] == ([.data.sessions[].date] | sort | reverse)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id BETWEEN 336 AND 365; DELETE FROM activity_metrics WHERE activity_id BETWEEN 336 AND 365; DELETE FROM activities WHERE id BETWEEN 336 AND 365;")
	# the anchor gate: a session whose blocks are NOT one repeated shape cannot
	# be an anchor, and being the most recent must not change that
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (335,'irregular','Ride','Ride','2099-01-01T06:00:00Z',3000,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (335,0,'work',0,60,200.0,'power'),(335,1,'work',200,1800,200.0,'power'),(335,2,'work',2100,120,200.0,'power');")
	check!("an irregular session is refused as an anchor", Str.contains(stride!(ctx.bin, ctx.home, ["reps"]), "irregular_anchor"))?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id=335; DELETE FROM activities WHERE id=335;")
	# ...and the gate sits exactly where the constant says. Without a probe ON
	# THE BOUNDARY the literal in this effectful path can drift from the
	# constant a pure expect asserts, with the whole suite green. Reuses id 335
	# because that insert is proven to land above; a fresh id that silently does
	# not land would let the "accepted" assertion pass on `no_intervals_on_date`
	# instead.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (335,'gate probe','Ride','Ride','2099-01-01T06:00:00Z',3000,200,200,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (335,0,'work',0,100,200.0,'power'),(335,1,'work',300,160,200.0,'power');")
	# asserted POSITIVELY: the anchor must actually render at the boundary, not
	# merely avoid one error string
	check!("a spread of exactly the gate is accepted as an anchor", strjq!(ctx, ["reps", "2099-01-01"], ".data.anchor_activity_id") == "335")?
	_ = sql!(ctx.db, "UPDATE activity_segments SET dur_s = 161 WHERE activity_id = 335 AND ordinal = 1;")
	check!("one second past the gate is refused", Str.contains(stride!(ctx.bin, ctx.home, ["reps", "2099-01-01"]), "irregular_anchor"))?
	# the refusal quotes the gate it enforced rather than a literal that could
	# drift away from the number actually applied
	check!("the refusal quotes the gate it enforced", Str.contains(stride!(ctx.bin, ctx.home, ["reps", "2099-01-01"]), "1.6x"))?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id=335; DELETE FROM activities WHERE id=335;")
	check!("reps conforms to its schema", validate!("reps", "reps") == "")?
	check!("a date with no detected structure says so in band", Str.contains(stride!(ctx.bin, ctx.home, ["reps", "1999-01-01"]), "no_intervals_on_date"))?
	# comparability is not just the count: a same-count session whose reps sit
	# in a DIFFERENT duration band must be excluded, which is the whole reason
	# rep-scale bands exist rather than the session-scale ones
	before_n = Str.trim(strjq!(ctx, ["reps"], ".data.sessions | length"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (330,'short vo2','Ride','Ride','${ctx.d1}T05:00:00Z',1200,8000,240,240,1);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (330,0,'work',0,90,300.0,'power'),(330,1,'work',200,90,300.0,'power'),(330,2,'work',400,90,300.0,'power');")
	check!("a same-count session in another rep band is not comparable", Str.trim(strjq!(ctx, ["reps"], ".data.sessions | length")) == before_n)?
	# every probe activity leaves before the block ends — a later analyze would
	# otherwise score them and move CTL, which surfaced as an unrelated form
	# check failing later in the run
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (330,331,332,333,334); DELETE FROM activity_metrics WHERE activity_id IN (330,331,332,333,334); DELETE FROM activities WHERE id IN (330,331,332,333,334);")
	# --help rather than a bare call: interpolating a compile-time empty string
	# into the command slot crashed str_concat before roc#10595, and --help returns the
	# identical discovery payload
	check!("the command list conforms to its schema", validate!("--help", "commands") == "")?
	# the remaining query payloads (the coach reads all of these). Each
	# runs the real command against the fixture db.
	check!("activities conforms", validate!("activities 30", "activities") == "")?
	check!("top conforms", validate!("top tss 20", "top") == "")?
	check!("load conforms", validate!("load 90", "load") == "")?
	check!("stats conforms", validate!("stats", "stats") == "")?
	check!("doctor conforms", validate!("doctor", "doctor") == "")?
	check!("zones conforms", validate!("zones", "zones") == "")?
	check!("power-curve conforms", validate!("power-curve", "power_curve") == "")?
	# BOTH pace-curve forms. The FITTED one needs its own row: 9003 is deleted ~800 lines
	# earlier, so validating the fitted form against the ambient db checks an EMPTY payload
	# and never exercises properties.points.items — mutating items.speed.type to "string"
	# passed the whole suite that way. 9004 exists only for these two lines.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9004,'Schema Probe','Run','${ctx.today}T06:00:00Z',1800,8000,10,150);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed) VALUES (9004,40.0,190.0,1800,1,4.6667,4.1667,4.0);")
	# the no-sport refusal, which returns a
	# different-shaped payload (empty points, cs 0) and would otherwise be a never-validated
	# form — the §9c guard below is a hardcoded list and cannot see a new one.
	check!("pace-curve conforms — with rows, so points.items is exercised", validate!("pace-curve 90 Run", "pace_curve") == "")?
	check!("...and its no-sport refusal conforms too", validate!("pace-curve 90", "pace_curve") == "")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9004; DELETE FROM activities WHERE id = 9004;")
	# durability, read back per family from seeded post-threshold bests: a
	# ride and a row on the power side, a run and a swim on the pace side.
	# Each seeded fresh best sits far above anything a fixture session holds,
	# so it is the window's best for its family whatever else the db carries.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9041,'Durable Ride','Ride','${ctx.today}T06:00:00Z',7200,60000),(9042,'Durable Row','Rowing','${ctx.today}T07:00:00Z',5400,15000),(9043,'Durable Run','Run','${ctx.today}T08:00:00Z',7200,20000),(9044,'Durable Swim','Swim','${ctx.today}T09:00:00Z',5400,4000);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_w,best_20min_w,after_500kj_300s_w) VALUES (9041,100.0,1,9000.0,8000.0,7200.0),(9042,80.0,1,5000.0,4000.0,4500.0);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_speed,best_20min_speed,after_30min_300s_speed,after_60min_300s_speed) VALUES (9043,90.0,1,50.0,40.0,45.0,NULL),(9044,70.0,1,30.0,25.0,NULL,24.0);")
	dura! = |args, q| strjq!(ctx, args, "[.data.durability[] | ${q}] | tojson")
	check!("power-curve durability holds a ride's post-500 kJ best beside its fresh one", dura!(["pc", "90", "bike"], "select(.threshold_kj == 500 and .dur_s == 300) | [.known, .fresh_w, .after_w, (.ratio * 1000 | round), .sessions >= 1]") == "[[true,9000,7200,800,true]]")?
	check!("...and a row's, from its own family", dura!(["pc", "90", "row"], "select(.threshold_kj == 500 and .dur_s == 300) | [.known, .fresh_w, .after_w, (.ratio * 1000 | round)]") == "[[true,5000,4500,900]]")?
	check!("...flagging a threshold no row reached, its after and ratio 0 rather than readings", dura!(["pc", "90", "row"], "select(.threshold_kj == 2000) | [.known, .after_w, .ratio, .sessions]") == "[[false,0,0,0],[false,0,0,0]]")?
	check!("...with every threshold at 300 s then 1200 s, in order", dura!(["pc", "90", "row"], "[.threshold_kj, .dur_s]") == "[[500,300],[500,1200],[1000,300],[1000,1200],[2000,300],[2000,1200]]")?
	check!("pace-curve durability holds a run's post-30-minute best beside its fresh one", dura!(["pace-curve", "90", "Run"], "select(.threshold_s == 1800 and .dur_s == 300) | [.known, .fresh_speed, .after_speed, (.ratio * 1000 | round), .sessions >= 1]") == "[[true,50,45,900,true]]")?
	check!("...and a swim's after 60 minutes, while 30 minutes stays flagged", dura!(["pace-curve", "90", "Swim"], "select(.dur_s == 300 and .threshold_s <= 3600) | [.threshold_s, .known, (.ratio * 1000 | round)]") == "[[1800,false,0],[3600,true,800]]")?
	check!("...and refuses with the fit when no sport is named", dura!(["pace-curve", "90"], ".") == "[]")?
	check!("power-curve conforms with durability rows known", validate!("power-curve 90 row", "power_curve") == "")?
	check!("pace-curve conforms with durability rows known", validate!("pace-curve 90 Swim", "pace_curve") == "")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (9041, 9042, 9043, 9044); DELETE FROM activities WHERE id IN (9041, 9042, 9043, 9044);")
	check!("compare conforms", validate!("compare week", "compare") == "")?
	check!("progress conforms", validate!("progress", "progress") == "")?
	# `week` is the CURRENT Mon-Sun window, and the fixture's sessions are dated
	# relative to today — d1/d2 can both land in the PREVIOUS week, leaving the
	# payload empty and the item schema (15 required keys, one of them the status enum)
	# evaluated against nothing. Seed a session dated TODAY and assert the array
	# is non-empty before trusting the validation.
	wk_sess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "endurance", "week schema probe", "r"], ".data.id"))
	check!("the week payload has rows to validate", strjq!(ctx, ["week"], ".data | length > 0") == "true")?
	check!("week conforms (with rows)", validate!("week", "week") == "")?
	check!("week all conforms (with rows)", validate!("week all", "week") == "")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${wk_sess};")
	check!("version conforms", validate!("--version", "version") == "")?
	# the action payloads the coach consumes — week add's id is parsed back out,
	# complete/skip results are branched on, analyze's converged flag drives a
	# re-run. analyze NARRATES to stderr, which is exactly why validate! keeps
	# stderr out of the pipe.
	check!("analyze conforms", validate!("analyze", "analyze") == "")?
	# config SET rather than get: set always returns the payload, while get on a
	# key the fixture has not written is the not_set ERROR envelope (a different
	# shape). Re-setting the value the suite already configured is idempotent.
	# NOTE this validate! EXECUTES its argument, so it is a clock write, not a read:
	# it must set the same zone the harness is anchored to, or the binary and the
	# harness disagree on "today" for the rest of the run.
	check!("config conforms", validate!("config set timezone ${ctx.tz}", "config") == "")?
	# ...and the REMOVAL shape under its own schema. `schema-check` cannot cover it
	# (`config unset` is mutates: true, excluded by construction), and adding a
	# bogus payload field left every other gate green — the schema was decorative.
	# A key that is NOT stored, so the fixture is undisturbed and `removed: false`
	# — the branch a `removed: true` probe would leave unvalidated — is the one
	# under the schema.
	check!("config unset conforms", validate!("config unset nosuchkey_probe", "config_unset") == "")?
	act_sess = Str.trim(strjq!(ctx, ["week", "add", "2099-11-11", "endurance", "schema action probe", "r"], ".data.id"))
	check!("week add conforms", validate!("week add 2099-11-12 endurance d r", "week_add") == "")?
	check!("skip conforms", validate!("skip ${act_sess} \"probe reason\"", "skip") == "")?
	# `complete` — BOTH forms (ADR 0000 s9c counts it among the validated nine):
	# `just schema-check` and the conformance loop select `mutates == false`, so
	# init/rate/relabel/event add/event remove are validated by neither (the pinned
	# list in the contract-guards block). Each FORM is validated separately: a field
	# made REQUIRED on one arm (`replaced_activity` on the two-argument form) can
	# leave a sibling arm out of its own contract, and a misnamed field on one arm
	# (`skip`'s substitute form) passes while only the bare arm is exercised.
	rest_sess = Str.trim(strjq!(ctx, ["week", "add", "2099-11-13", "rest", "schema rest probe", "r"], ".data.id"))
	check!("complete (rest form) conforms", validate!("complete ${rest_sess}", "complete") == "")?
	done_sess = Str.trim(strjq!(ctx, ["week", "add", "2099-11-14", "endurance", "schema complete probe", "r"], ".data.id"))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9240,'schema complete probe','Ride','2099-11-14T09:00:00Z',3600,21000),(9241,'schema substitute probe','Ride','2099-11-15T09:00:00Z',3600,21000);")
	check!("complete (activity form) conforms", validate!("complete ${done_sess} 9240", "complete") == "")?
	sub_sess = Str.trim(strjq!(ctx, ["week", "add", "2099-11-15", "endurance", "schema substitute probe", "r"], ".data.id"))
	check!("skip (substitute form) conforms", validate!("skip ${sub_sess} \"did something else\" 9241", "skip") == "")?
	# ...and the two arms the four lines above do not reach: `skip`'s substitute
	# arm and its release arm. These are the only checks of `kept_substitute`
	# and `released_substitute_of` against skip.json.
	check!("skip (kept-substitute form) conforms", validate!("skip ${sub_sess} \"reworded, link kept\"", "skip") == "")?
	check!("skip (release form) conforms", validate!("skip ${sub_sess} \"changed my mind\" none", "skip") == "")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (9240, 9241);")
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date LIKE '2099-11-%';")
	# ...and an empty capture must FAIL rather than read as conformance, which
	# is what it did before (a crashed binary validated clean)
	check!("an empty payload is not conformance", Str.contains(Str.trim(sh!("out=$(false 2>/dev/null); if [ -z \"$out\" ]; then echo 'no output from `x` — nothing was validated'; fi")), "nothing was validated"))?
	# ...and neither is a TOOL that cannot see the difference: several checks
	# tell integer 0 from float 0.0 via `jq -r '… | tojson'`, because `contains
	# "\"k\":0"` accepts `0.0` by prefix and validate.jq's integer test is
	# floor($v) == $v, which accepts it too. `tojson` only discriminates on jq
	# >= 1.7 — jq 1.6 renders through a double and prints `0` for both — and CI
	# pins no jq version, so the assumption is asserted rather than trusted.
	check!("jq can tell an integer 0 from a float 0.0, which several checks below assume", Str.trim(sh!("echo '{\"a\":0.0}' | jq -r '.a | tojson'")) == "0.0")?
	# the error arm of the envelope, with its code vocabulary enumerated: an
	# error code that is not in the schema fails here, which is the same drift
	# bargain additionalKeys makes for payload keys
	check!("an error envelope conforms, code included", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 99999999 2>&1 | jq -r --slurpfile schema schemas/v3/envelope.json -f tools/validate.jq 2>&1")) == "")?
	# The enum is hand-maintained beside every emit site, so it drifts both ways:
	# a code the source no longer emits, or one it emits that the contract omits.
	# Set equality in BOTH directions, because a count check passes when one code
	# is swapped for another. The scan joins lines because err_out! calls wrap,
	# and takes `[[:space:]]*` after the paren because a wrapped call puts the
	# formatter's tabs before the code.
	code_diff = Str.trim(sh!("cat src/cli/*.roc | tr '\\n' ' ' | grep -oE '(err_out!|emit_err!)\\([[:space:]]*\"[a-z_]+\"' | grep -oE '\"[a-z_]+\"' | tr -d '\"' | sort -u > /tmp/stride_src_codes.$$; jq -r '.properties.error.properties.code.enum[]' schemas/v3/envelope.json | sort > /tmp/stride_enum_codes.$$; diff /tmp/stride_src_codes.$$ /tmp/stride_enum_codes.$$; rm -f /tmp/stride_src_codes.$$ /tmp/stride_enum_codes.$$"))
	check!("every error code the source emits is in the contract, and vice versa", code_diff == "")?
	# ── the 1.0 additivity guards (§9c). Set EQUALITY above cannot see a
	# coordinated DELETION — remove a code from the source and the enum together
	# and it stays green, for both error codes and command names. The frozen
	# baselines make that arithmetic: the live sets must be SUPERSETS of what
	# 1.0 shipped, so a caller branching on a 1.0 code or parsing a 1.0 command
	# name keeps working. Additions pass untouched; only removal fails.
	cmd_missing = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -r '.data.commands[].name' | LC_ALL=C sort -u > /tmp/stride_live_cmds.$$; LC_ALL=C comm -23 tools/commands-1.0.pins /tmp/stride_live_cmds.$$; rm -f /tmp/stride_live_cmds.$$"))
	check!("every 1.0 command name still parses (baseline superset; missing: ${cmd_missing})", cmd_missing == "")?
	code_missing = Str.trim(sh!("jq -r '.properties.error.properties.code.enum[]' schemas/v3/envelope.json | LC_ALL=C sort > /tmp/stride_live_codes.$$; LC_ALL=C comm -23 tools/error-codes-1.0.pins /tmp/stride_live_codes.$$; rm -f /tmp/stride_live_codes.$$"))
	check!("every 1.0 error code is still in the contract (baseline superset; missing: ${code_missing})", code_missing == "")?
	# ...and the baselines themselves can speak: an empty pins file would make both
	# supersets vacuously true, so their line counts are asserted alive
	check!("the 1.0 baselines are non-empty (${Str.trim(sh!("wc -l < tools/commands-1.0.pins | tr -d ' '"))} cmds, ${Str.trim(sh!("wc -l < tools/error-codes-1.0.pins | tr -d ' '"))} codes)", Str.trim(sh!("wc -l < tools/commands-1.0.pins | tr -d ' '")) == "38" and Str.trim(sh!("wc -l < tools/error-codes-1.0.pins | tr -d ' '")) == "48")?
	# ── §9c's coverage list, pinned to the e2e source itself. The ADR names the
	# forms validated by NO pass, and a hand-counted list drifts, so the list is
	# held against this file's own validate arms: each never-validated form must
	# have ZERO validate_schema! mentions here, and adding one (good!) fails
	# this check until the ADR's list and this pin move together.
	#
	# Matched by SCHEMA NAME, in the argument spelling every arm style shares:
	# both helpers end `…, "<schema>")`, and inline-jq arms (auth, sync) slurp
	# `<schema>.json`. A narrower pattern such as `validate_schema!(ctx, "` is
	# blind to the other arm styles, a house-style `validate!` arm among them.
	# Control: skip matches 4+1, auth matches by json — the probe demonstrably
	# speaks on validated forms.
	unvalidated = Str.trim(sh!("for f in init rate relabel event_add event_remove; do n=$(grep -cE \"\\\"$f\\\"\\)|$f\\.json\" tests/e2e.roc); [ \"$n\" = \"0\" ] || printf '%s has %s arms; ' \"$f\" \"$n\"; done"))
	check!("s9c's never-validated list matches this file's own arms (${unvalidated})", unvalidated == "")?
	# ── the two directions of the error-code declaration ─────────────────
	# Done in jq, NOT with `comm` and process substitution. `sh!` runs under /bin/sh, which
	# on macOS is bash 3.2 in POSIX mode, where `<(...)` is a SYNTAX ERROR — both
	# operands come back empty and `"" == ""` passes. This file has been bitten by
	# exactly that before.
	decl_f = Str.trim(sh!("mktemp"))
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -c '(.data.universal_error_codes // []) + [.data.commands[].error_codes[]?] | unique' > '${decl_f}'")
	ndecl = Str.trim(sh!("jq -r 'length' '${decl_f}' 2>/dev/null"))
	# the probe has to be able to speak: an empty declared set would make BOTH directions
	# below trivially satisfiable in one of the two, and a jq error yields "" not 0.
	check!("the declared error-code set is non-empty (got ${ndecl})", ndecl != "" and ndecl != "0")?
	# The selector is PINNED to the error-code enum's path rather than sweeping
	# every enum: enums are the house style where a field has a closed set, and
	# envelope.json is a likely home for a second whose members would be wrongly
	# folded into the contract set. A pinned path is only safe because of the
	# guard below — pinned and unguarded, a restructure that moved the enum would
	# silently empty the contract set and make contract->declared vacuous.
	# ...and the CONTRACT set too, symmetrically: without this, renaming the enum
	# key makes the selector yield [], which joins to "", which is the pass
	# condition — it held only through an undocumented coupling to the sibling
	# direction.
	ncontract = Str.trim(sh!("jq -r '.properties.error.properties.code.enum | length' schemas/v3/envelope.json 2>/dev/null"))
	check!("the contract error-code set is non-empty (got ${ncontract})", ncontract != "" and ncontract != "0")?
	# DECLARED -> CONTRACT. A typo, or a code deleted from the envelope but left declared.
	notin = Str.trim(sh!("jq -r --slurpfile d '${decl_f}' '.properties.error.properties.code.enum as $c | $d[0] | map(select(. as $x | ($c | index($x)) == null)) | join(\" \")' schemas/v3/envelope.json 2>&1"))
	check!("every declared error code exists in the envelope contract (stray: ${notin})", notin == "")?
	# CONTRACT -> DECLARED, which is the direction that matters. A code added to the
	# envelope and attributed to nothing is how a hand-maintained list rots; it fails here
	# instead of sitting undiscovered. `unknown_command` is the one exemption and it is a
	# real one — it is what you get when there IS no form, so naming a form would be false.
	unattr = Str.trim(sh!("jq -r --slurpfile d '${decl_f}' '.properties.error.properties.code.enum | unique | map(select(. as $x | ($d[0] | index($x)) == null)) | map(select(. != \"unknown_command\")) | join(\" \")' schemas/v3/envelope.json 2>&1"))
	check!("every contract error code is attributed to a form or to universal (unattributed: ${unattr})", unattr == "")?
	_ = sh!("rm -f '${decl_f}'")
	check!("...and an unknown code would be caught", Str.contains(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 99999999 2>&1 | jq '.error.code = \"not_a_real_code\"' 2>&1 | jq -r --slurpfile schema schemas/v3/envelope.json -f tools/validate.jq 2>&1"), "not in enum"))?
	check!("the envelope itself conforms", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>&1 | jq -r --slurpfile schema schemas/v3/envelope.json -f tools/validate.jq 2>&1")) == "")?
	# the summary EMBEDDED in the plan bundle is the same shape as the standalone
	# one — asserted, not assumed (plan.json types it loosely because the
	# validator has no $ref)
	check!("plan's embedded summary conforms to the summary schema", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan 2>&1 | jq '.data.summary' 2>&1 | jq -r --slurpfile schema schemas/v3/summary.json -f tools/validate.jq 2>&1")) == "")?
	# ...and the plan ARRAYS need rows, or their item schemas (5 and 9 required
	# keys, plus the status enum) pass on empty arrays exactly like segments did
	sch_done = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "schema probe done", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["complete", sch_done, "101"])
	sch_open = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "threshold", "schema probe open", "r"], ".data.id"))
	check!("plan arrays are populated for this check", strjq!(ctx, ["plan"], "(.data.open_sessions | length > 0) and (.data.plan_history_28d | length > 0)") == "true")?
	check!("plan with populated arrays conforms", validate!("plan", "plan") == "")?

	# ── data freshness ───────────────────────────────────────────
	# The schema check above proves SHAPE, and shape is exactly what a hardcoded zero
	# satisfies. These pin the counts to state the test controls, in both directions, so a
	# constant fails: the fixture is analyzed here, so metrics reads 0 and streams reads
	# its resting 1 (see below), then each moves when its underlying condition is created,
	# then returns.
	pf! = |q| Str.trim(strjq!(ctx, ["plan"], ".data.data_freshness.${q}"))
	check!("a current database is awaiting no metrics", pf!("activities_awaiting_metrics") == "0")?
	# 1 is the RESTING value here, not a bug — pinning 0 would pin a wish, and the
	# checks below move it to 2 and back, which a hardcoded field cannot survive.
	# WHICH row is named by assertion rather than comment — a comment naming a row
	# goes stale when the row is deleted. It is 102, the HR-only
	# Rowing row seeded without streams; asserting it tells anyone who adds an
	# unstreamed activity earlier exactly what changed.
	unstreamed = Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT COALESCE(group_concat(a.id),'') FROM activities a LEFT JOIN streams s ON s.activity_id = a.id WHERE s.activity_id IS NULL AND a.moving_time > 0;\""))
	check!("exactly one fixture activity has no streams, and it is 102 (got ${unstreamed})", unstreamed == "102")?
	check!("...so awaiting streams rests at 1", pf!("activities_awaiting_streams") == "1")?
	# ...and it is the same count doctor reports, which is what the schema claims and
	# nothing checked. A cross-COMMAND oracle: it catches one side drifting from the other —
	# a field wired to the wrong query, a stale copy, a type slip — and is blind BY
	# CONSTRUCTION to a bug inside the Strava.pending_streams! they both call, since both
	# payloads would move together and the equality would still hold.
	check!("...the same count doctor reports as pending_streams", pf!("activities_awaiting_streams") == Str.trim(strjq!(ctx, ["doctor"], ".data.pending_streams")))?
	# newest_activity read a second way, so a hardcoded date or a full timestamp fail — the
	# schema's "string" accepts both. Not "the wrong column": `activities` has exactly one
	# date column, so that is not a case this fixture can express.
	newest_sql = Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT COALESCE(MAX(substr(start_local,1,10)),'') FROM activities;\""))
	# ...and the fixture must actually HAVE activities, or the line above is "" == "" and
	# reports green on a field that was never computed.
	check!("the fixture has activities, so the next check is not \"\" == \"\"", newest_sql != "")?
	check!("newest_activity agrees with the database", pf!("newest_activity") == newest_sql)?
	# The oracle above is byte-identical SQL, so it catches plumbing errors and nothing the
	# two share. This anchors the oracle ITSELF to a date the harness computed independently
	# of any query.
	check!("...and that date is the fixture's own d2, not merely what sqlite agrees to", newest_sql == ctx.d2)?
	# as_of and newest_activity pinned side by side, as DIFFERENT dates with different
	# provenance: the gap between them is neither "days since the last ride" nor zero
	# on stale data, and only an assertion holds that. analyze has just run, so as_of is
	# floored at today while newest_activity stays on the last activity's own date, one
	# day earlier.
	check!("analyze floors as_of at today...", Str.trim(strjq!(ctx, ["plan"], ".data.summary.as_of")) == ctx.today)?
	check!("...while newest_activity stays on the last activity's date, a different day", pf!("newest_activity") == ctx.d2 and ctx.today != ctx.d2)?
	# ...and that as_of FREEZES when analyze does not run, which is the half the pair above
	# cannot see: recompute as_of from the clock at read time and both checks still pass,
	# while the reasoning that makes last_sync the primary signal goes silently dead.
	# Truncating daily_load is what "analyze has not run since" looks like to a reader.
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day > '${ctx.d1}';")
	check!("d1 is not today, so the next check cannot pass by the two dates coinciding", ctx.d1 != ctx.today)?
	check!("as_of is pinned to the last analyze, not recomputed from the clock", Str.trim(strjq!(ctx, ["plan"], ".data.summary.as_of")) == ctx.d1)?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and analyze puts it back on today", Str.trim(strjq!(ctx, ["plan"], ".data.summary.as_of")) == ctx.today)?
	# Bumping every stored metrics_rev is precisely what a release that changes the metric
	# definitions does, and it is the case doctor's `unanalyzed` cannot see: the rows still
	# have metrics, so `m.activity_id IS NULL` counts none of them.
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
	n_stale = pf!("activities_awaiting_metrics")
	check!("a stale metrics_rev puts every scored row back in the queue", n_stale != "0")?
	check!("...which doctor's `unanalyzed` still reads as 0, being a coverage number", Str.trim(strjq!(ctx, ["doctor"], ".data.unanalyzed")) == "0")?
	# ...and doctor's own awaiting_metrics DOES see it. Asserted equal to plan's,
	# not merely non-zero: the two commands answer the same question through the same
	# function, and a check that only said "> 0" would pass while they disagreed.
	check!("...while doctor's awaiting_metrics sees it, agreeing with plan exactly", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics")) == n_stale)?
	check!("...and reports the count as known", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics_known")) == "true")?
	check!("...with no config error to report", Str.trim(strjq!(ctx, ["doctor"], ".data.config_error")) == "")?
	# The HUMAN line too, against the same oracle, in the healthy state: a
	# screen reading "unknown" on every healthy install would pass a check that
	# ran only in the corrupt state. Terminated at end-of-line: without the \n
	# this is a prefix match, so appending a digit to the rendered number
	# ("…analyze: 37" against an expected 3) would pass.
	check!("...and doctor's human screen carries the same number", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' doctor 2>/dev/null"), "would be recomputed by analyze: ${n_stale}\n"))?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and running analyze returns it to zero", pf!("activities_awaiting_metrics") == "0")?
	# doctor's SECOND measurement point. One point let the count be hardcoded to the
	# fixture's value and survive; two, with different values, cannot be met by a constant.
	check!("...doctor's count returning with it", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics")) == "0")?
	# Same again for streams: a different predicate, on a different table. Done by ADDING a
	# row rather than deleting 101's, because 101's stored streams are what its power
	# metrics are computed from — dropping them, or restoring them as an empty marker,
	# would silently change every number the checks after this one read. This driver is
	# OFFLINE, so the row cannot be restored by re-syncing it.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9221,'freshness probe','Ride','2019-01-01T10:00:00Z',3600,20000);")
	check!("a second activity with no streams row raises the count", pf!("activities_awaiting_streams") == "2")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 9221;")
	# The probe must leave the fixture exactly as it found it: id assertions in this file
	# are positional and every later check reads the analyzed fixture.
	check!("the freshness probe left the fixture current", pf!("activities_awaiting_metrics") == "0")?
	check!("...on both counts", pf!("activities_awaiting_streams") == "1")?
	check!("...and newest_activity is back where it started", pf!("newest_activity") == newest_sql)?
	# The count needs the FULL zone config, including per-sport overrides, where the rest
	# of `plan` needs only the four global keys. Propagating that stricter read would kill
	# the whole command — no summary, no sessions, no adherence — on a database `plan`
	# otherwise reads fine. `config set` refuses this value, but the write gate is newer
	# than the key, so an older database can still hold one.
	check!("the metrics count is known on a healthy config", pf!("activities_awaiting_metrics_known") == "true")?
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z2_max_ride','1.6e2');")
	# Compared against `summary`, which is unaffected by this key, rather than merely
	# asserted non-empty: on an error envelope `.data.summary.as_of` is absent and `jq -r`
	# prints "null", so a `!= ""` test passes on exactly the failure it is meant to catch.
	check!("an unparseable per-sport zone override does not cost the planning bundle", strjq!(ctx, ["plan"], ".data.summary.as_of") == Str.trim(strjq!(ctx, ["summary"], ".data.as_of")))?
	check!("...and that comparison is against a real date, not null == null", !(Str.contains(Str.trim(strjq!(ctx, ["summary"], ".data.as_of")), "null")))?
	check!("...with the rest of the bundle intact", strjq!(ctx, ["plan"], ".data.adherence_28d.planned | type") == "number")?
	check!("...it reports the metrics count as UNKNOWN rather than a bare zero", pf!("activities_awaiting_metrics_known") == "false")?
	check!("...and `plan` still exits 0", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan >/dev/null 2>&1; echo $?")) == "0")?
	# ...and the human line SPEAKS on that state rather than staying silent, which is the
	# whole point of the known flag: the count is 0 there.
	check!("...and the human line names it instead of going quiet", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' plan 2>/dev/null"), "awaiting-metrics count unreadable"))?
	# ...and doctor NAMES THE KEY. `plan` degrades silently and correctly
	# — a planning read should not lecture about config — so doctor, the command
	# whose job is to say what is wrong with the installation, is where the
	# condition is reported.
	check!("doctor degrades on the same config rather than failing", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics_known")) == "false")?
	# The FULL sentence, remedy included. doctor carried a truncated copy of this string
	# until the pure half was extracted from Output.unreadable_config! — one that had
	# dropped the "fix it with" clause, which README says every gap states. Pinned whole
	# so the two renderings cannot drift apart again.
	check!("...and names the offending key, its value and the fix", Str.trim(strjq!(ctx, ["doctor"], ".data.config_error")) == "hr_z2_max_ride is set to '1.6e2', which is not a number — fix it with `stride config set hr_z2_max_ride <value>`")?
	check!("...while still reporting everything else it knows", Str.trim(strjq!(ctx, ["doctor"], ".data.activities | type")) == "number")?
	check!("...and exits 0, because a diagnosis is not a failure", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' doctor >/dev/null 2>&1; echo $?")) == "0")?
	# The WHOLE line, reason included: a `contains` on the "unknown" prefix let the
	# `— ${config_error}` suffix be deleted silently, and that suffix is the whole
	# justification for surfacing this in the diagnostic command.
	# The remedy half is OWNED by Output.unreadable_config_msg and pinned by three
	# checks in this file: reword it for `analyze`'s benefit and this fails under a
	# name pointing at doctor's rendering — that misdirection is the price of the
	# guard, not a reason to drop it.
	check!("...and its human screen says so too, with the reason attached", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' doctor 2>/dev/null"), "would be recomputed by analyze: unknown — hr_z2_max_ride is set to '1.6e2', which is not a number — fix it with `stride config set hr_z2_max_ride <value>`"))?
	# The schema says the count is 0 whenever the flag is false. Nothing asserted it, so a
	# degraded arm returning a stale or invented number passed.
	check!("...and the count really is zero, as the schema promises", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics")) == "0")?
	check!("...with the degraded payload still conforming", validate!("doctor", "doctor") == "")?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'hr_z2_max_ride';")
	check!("...and removing it restores doctor's count too", Str.trim(strjq!(ctx, ["doctor"], ".data.awaiting_metrics_known")) == "true")?
	check!("...and removing the bad override restores the count", pf!("activities_awaiting_metrics_known") == "true")?
	check!("...to a real zero, not merely a known one", pf!("activities_awaiting_metrics") == "0")?
	# ── last_sync ────────────────────────────────────────────────
	# This driver never syncs, so the CORRECT value here is "" — which is also what every
	# broken implementation produces. Asserting "" would be the vacuous absence check this
	# file warns about, and it showed: deleting the whole lookup, and returning the raw
	# stored epoch unconverted, BOTH passed the entire suite. The only real test is to
	# write the key, which costs one line.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('last_sync_epoch','1700000000');")
	check!("last_sync is the stored epoch as UTC ISO, not the raw value", pf!("last_sync") == "2023-11-14T22:13:20Z")?
	# arg_i64 takes plain integers only, so exponent notation is the unparseable case.
	_ = sql!(ctx.db, "UPDATE config SET value = '1e9' WHERE key = 'last_sync_epoch';")
	check!("...an unparseable one reads empty rather than failing plan", pf!("last_sync") == "")?
	# Negative is a THIRD arm, and the one that could emit
	# "1970-01-01T00:00:0-1Z" — a malformed string the schema's bare "string"
	# type accepts without complaint.
	_ = sql!(ctx.db, "UPDATE config SET value = '-1' WHERE key = 'last_sync_epoch';")
	check!("...and a negative one does not become a malformed timestamp", pf!("last_sync") == "")?
	_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'last_sync_epoch';")
	check!("...and with the key gone it is empty again", pf!("last_sync") == "")?
	# ── the human line ───────────────────────────────────────────
	# Render.freshness_note is called ONLY from the human path, so the pure expects prove
	# the formatting and nothing proves the wiring. Deleting the print block outright
	# passed the whole suite. The block already sits on non-zero state, so this costs one
	# line and pins the separator, the arm order and the call itself end to end.
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
	check!("the human line carries both arms, in order, with the separator", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' plan 2>/dev/null"), "DATA: 4 awaiting metrics (stride analyze) · 1 awaiting streams (stride sync)"))?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ...and it goes SILENT once there is nothing to say — the arm that runs on almost
	# every real invocation, and the one no "contains" check can see. Reaching it means
	# retiring the fixture's resting 1: giving 102 an empty-streams marker moves BOTH counts
	# — it leaves the `s.activity_id IS NULL` set, and stream_len_used goes 0 -> 2 so the row
	# goes pending — hence the analyze. `{}` is this codebase's 404 marker, not a real
	# stream, which is why it is written directly rather than fetched.
	# Both sides are then undone, and the resting state is re-asserted rather than assumed.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (102, '{}');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# Paired with a POSITIVE marker. On its own this was a pure absence assertion and it was
	# vacuous: deleting the HR zone bounds makes `plan` print the missing-config screen,
	# which contains no "DATA:" either, so the check reported ok on a command that produced
	# no bundle at all. "OPEN PLAN" is a heading only the real human bundle emits.
	plan_silent = sh!("HOME='${ctx.home}' '${ctx.bin}' plan 2>/dev/null")
	check!("...and says nothing at all once both counts are zero", !(Str.contains(plan_silent, "DATA:")) and Str.contains(plan_silent, "OPEN PLAN"))?
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 102;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and the fixture is back to its resting 1 awaiting stream", pf!("activities_awaiting_streams") == "1")?
	check!("...with nothing awaiting metrics", pf!("activities_awaiting_metrics") == "0")?

	# ── season: blocks bounded by absence (ADR 0011) ──────────────
	#
	# The fixture's dates exercise the boundary rule: a gap OPENS a block, a
	# one-week gap does NOT, and the count is a consequence of the dates. The
	# human screens have a 100-column budget (render_table's max_total),
	# asserted CLI-wide, because a guard on one command is a guard nobody
	# generalises. awk's length() counts BYTES on macOS (box glyphs are three
	# each), so `wc -m` is what measures a column. The list is every command
	# whose screen calls `render_table`, cross-checked against the source rather
	# than remembered. Listing a command that emits no table adds a vacuous
	# pass, so each entry that CAN render empty carries its own liveness check.
	#
	# 9005 exists only for the two lines below. `pace-curve` draws a table, and
	# the fixture here holds three activities, none with a speed ladder, so
	# without a row it would pass on a screen that renders no table — the
	# vacuous pass this sweep's own note warns about. Two rungs at distinct
	# durations are the minimum that reaches the table branch.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9005,'Width Probe','Run','${ctx.today}T07:00:00Z',1800,8000,10,150);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed) VALUES (9005,40.0,190.0,1800,1,4.6667,4.1667,4.0);")
	wide = Str.trim(sh!("for c in season activities plan week 'week all' compare progress load stats zones 'power-curve' 'pace-curve 90 Run' 'top tss'; do HOME='${ctx.home}' '${ctx.bin}' $c 2>/dev/null; done | grep -E '[│╭├╰]' | while IFS= read -r l; do printf '%s' \"$l\" | LC_ALL=en_US.UTF-8 wc -m; done | tr -d ' ' | awk '$1 > 100' | sort -rn | head -1"))
	check!("no human table exceeds the 100-column budget", wide == "")?
	# ...and that leg is LIVE. A screen that renders no table trivially fits the budget, so
	# without this the entry above would pass on an empty refusal exactly as it would on a
	# correct table. Counts the box-drawing rows the table itself emits.
	pc_rows = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' pace-curve 90 Run 2>/dev/null | grep -c '│' || true"))
	check!("...and the swept pace-curve DRAWS a table, else the width bound proves nothing (${pc_rows} rows)", pc_rows == "4")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9005; DELETE FROM activities WHERE id = 9005;")
	# ...and again with a cell that has NO break opportunity, which is what
	# gives the sweep above teeth: on the fixture every table sits inside the
	# budget, so it passes even on a binary whose squeeze does not work.
	# The lever is a user-supplied token — `week add`'s detail is free text, so
	# a hyphenated no-space phrase is one unbreakable word in the widest column.
	# Inflating daily_load does NOT work: season's block cell is a fixed-width
	# date span, so load widens only the numeric columns. A FAR-FUTURE date
	# through `week all`, not ctx.d1 through bare `week`: adding on an existing
	# date REVISES it in place, and bare `week` renders only the current Mon-Sun
	# window, so a date three days back can land in the previous week and never
	# appear. The row is deleted again — planned_sessions ids are positional in
	# this suite.
	_ = stride!(ctx.bin, ctx.home, ["week", "add", "2099-06-15", "endurance", "Z2-endurance-90min-outdoor-conversational-no-chasing-wheels-keep-it-truly-easy", "unbreakable-detail-probe"])
	wide_tok = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' week all 2>/dev/null | grep -E '[│╭├╰]' | while IFS= read -r l; do printf '%s' \"$l\" | LC_ALL=en_US.UTF-8 wc -m; done | tr -d ' ' | awk '$1 > 100' | sort -rn | head -1"))
	# The probe must have been INSERTED, asserted before the width is judged.
	# `wide_tok == ""` is satisfied by absence, so if `week add` ever stops
	# inserting -- a bad date, a changed arity -- the width check would pass
	# against a binary that fails it. Asserted against the ROW, not the rendered
	# text: at min_col the token is broken into twelve-column pieces, so no word
	# of it survives whole on one line — a grep for it fails against a working
	# binary.
	tok_rows = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE rationale = 'unbreakable-detail-probe';"))
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE rationale = 'unbreakable-detail-probe';")
	check!("the unbreakable-token probe was inserted", tok_rows == "1")?
	check!("...and none exceeds the budget when a detail is one unbreakable token", wide_tok == "")?
	# the stdlib's from_str accepts exponent notation, so without the strict parse
	# "1e1" becomes 10 and reaches MUTATING commands (`skip 1e1` would address planned
	# session 10, an unrecoverable judgment-tier write). The assertion is the
	# REFUSAL, so a stdlib change cannot quietly hand that back.
	# Assert the RESULT, not the envelope: `schema_version` appears in the error
	# arm too, so an envelope check stays green in exactly the state under test.
	check!("exponent notation is refused in a count arg", Str.contains(stride!(ctx.bin, ctx.home, ["activities", "1e1"]), "bad_count"))?
	check!("...while the plain integer it would have meant still works", Str.trim(strjq!(ctx, ["activities", "10"], ".data | length > 0")) == "true")?
	check!("exponent notation is refused by a judgment-tier write", Str.contains(stride!(ctx.bin, ctx.home, ["skip", "1e1", "probe"]), "bad_id"))?
	check!("...and a non-numeric arg is still refused", Str.contains(stride!(ctx.bin, ctx.home, ["activities", "ten"]), "bad_count"))?
	# The secret arm of `config get` is a DIFFERENT payload shape from the arm
	# already covered — it adds `redacted` — so it is validated on its own: an
	# undeclared key there would otherwise pass under additionalKeys:false.
	check!("config get on a secret conforms", validate!("config get strava_client_secret", "config") == "")?
	check!("...and it really is the redacting arm", Str.contains(strjq!(ctx, ["config", "get", "strava_client_secret"], ".data.redacted"), "true"))?
	check!("season conforms", validate!("season", "season") == "")?
	check!("season reports at least one block", strjq!(ctx, ["season"], ".data.blocks | length > 0") == "true")?
	check!("the gap threshold travels with the payload", strjq!(ctx, ["season"], ".data.gap_weeks") == "2")?
	# every block must have a start no later than its end, and a positive week
	# count -- a fabricated boundary usually shows up as one of these inverting
	# phrased as "no block violates" rather than "count of good == total":
	# after a pipe, jq's `.data.blocks` resolves against the piped array rather
	# than the root, so the comparison silently read `1 == 0`
	check!("blocks are well-formed spans", strjq!(ctx, ["season"], "[.data.blocks[] | select((.start_date <= .end_date | not) or .weeks <= 0)] | length == 0") == "true")?
	# under three weeks the trend is WITHHELD, not zero-with-confidence
	check!("short blocks withhold their trend", strjq!(ctx, ["season"], "[.data.blocks[] | select(.weeks < 3 and .trend_known)] | length == 0") == "true")?
	# a threshold range must name the family it belongs to, or a rowing threshold
	# and a cycling FTP get averaged into a number describing nobody.
	# The DESCRIPTION layer, not just the boundary: the easy/hard orientation, the
	# dominant-family rule and the block end date all survived the whole suite —
	# the e2e only guarded where blocks START and STOP. easy/moderate/hard must
	# land in that order (the call site reads `easy_pct: pcts.high_pct`, which
	# looks inverted and is not). Snapshot the ROW, not a joined string — the
	# first version restored only pi_easy_s and left the other two mutated.
	_ = sql!(ctx.db, "CREATE TABLE pi_bak AS SELECT activity_id, pi_easy_s, pi_moderate_s, pi_hard_s FROM activity_metrics WHERE activity_id = 101;")
	_ = sql!(ctx.db, "UPDATE activity_metrics SET pi_easy_s = 3600, pi_moderate_s = 600, pi_hard_s = 0 WHERE activity_id = 101;")
	check!("easy time is reported as easy, not transposed onto hard", strjq!(ctx, ["season"], "[.data.blocks[] | select(.polarization_known and .easy_pct > .hard_pct)] | length > 0") == "true")?
	# restore ALL THREE, or every check below this one runs on mutated state
	_ = sql!(ctx.db, "UPDATE activity_metrics SET pi_easy_s = (SELECT pi_easy_s FROM pi_bak), pi_moderate_s = (SELECT pi_moderate_s FROM pi_bak), pi_hard_s = (SELECT pi_hard_s FROM pi_bak) WHERE activity_id = 101; DROP TABLE pi_bak;")
	# the block must END on a training day, never later: ending on the Sunday
	# that closes the last training week would date an open block into the
	# future. Compared against ctx.today, not jq's `now | strftime` — jq
	# resolves strftime through gmtime and ignores TZ entirely, which would
	# compare a Chicago-anchored end_date against a UTC wall clock and be wrong
	# for any zone east of UTC.
	check!("no block ends after the last day it contains", strjq!(ctx, ["season"], "[.data.blocks[] | select(.end_date > \"${ctx.today}\")] | length == 0") == "true")?
	# trained weeks can never exceed the calendar weeks spanned
	check!("trained weeks never exceed the span", strjq!(ctx, ["season"], "[.data.blocks[] | select(.weeks > .span_weeks)] | length == 0") == "true")?
	# sessions counts ACTIVITIES. On THIS fixture the totals happen to agree,
	# which pins the join fix -- but equality is not an invariant in general
	# (see the absence case below), so this is a fixture pin, not a contract.
	check!("block and month session counts agree", strjq!(ctx, ["season"], "([.data.blocks[].sessions] | add) == ([.data.months[].sessions] | add)") == "true")?
	# ...including in the ordinary post-sync, pre-analyze state, where an
	# activity exists with no metrics row. Blocks used an inner join and months
	# a left join, so the two disagreed exactly there.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (921,'unscored probe','Ride','Ride','2010-01-05T06:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('2010-01-05', 30.0, 5.0, 5.0, 0.0);")
	check!("...and still agree when an activity has no metrics row yet", strjq!(ctx, ["season"], "([.data.blocks[].sessions] | add) == ([.data.months[].sessions] | add)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 921; DELETE FROM daily_load WHERE day = '2010-01-05';")
	# An activity that scored NO load inside an absence belongs to a month and
	# to no block -- correct, and the reason equality is not an invariant. No
	# daily_load row is inserted alongside the activity: one would put it inside
	# a block and guarantee the answer being checked.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (922,'unloaded in a gap','WeightTraining','WeightTraining','2010-06-15T06:00:00Z',3600);")
	# the month row itself comes from daily_load, so the month must EXIST for
	# the activity to be visible to it -- a zero-load day is exactly that:
	# present on the calendar, absent from training
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('2010-06-15', 0.0, 1.0, 1.0, 0.0);")
	check!("an activity inside an absence counts for its month, not a block", strjq!(ctx, ["season"], "([.data.months[].sessions] | add) > ([.data.blocks[].sessions] | add)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 922; DELETE FROM daily_load WHERE day = '2010-06-15';")
	# `closed` must be decided on the same axis the blocks were cut on. A
	# day-aligned test declares a block closed up to 7 days before a session
	# today would actually have opened a new one. Asserting "all but the last
	# are closed" against this fixture proves nothing -- every block in it is
	# historical, so it passes under any rule, including `closed = True`. The
	# discriminating probe replaces daily_load with ONE row on each side of the
	# boundary and restores it afterwards.
	dl_rows_before = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))
	_ = sql!(ctx.db, "CREATE TABLE dl_bak AS SELECT * FROM daily_load; DELETE FROM daily_load;")
	# anchored to ctx.today, NOT to SQLite's 'now': 'now' is UTC while the binary is on
	# ${tz}, so on a Monday between 00:00 and 05:00 UTC the harness's Monday and the
	# binary's this_week would be a week apart and the `closed` checks would fail.
	# Every clock read in this driver goes through ctx.today for the same reason.
	mon = "date('${ctx.today}', '-' || ((CAST(strftime('%w','${ctx.today}') AS INTEGER) + 6) % 7) || ' days')"
	# two clear weeks short of the gap: a session today would EXTEND this block
	_ = sql!(ctx.db, "INSERT INTO daily_load (day,tss,ctl,atl,tsb) VALUES (date(${mon}, '-14 days'), 50.0, 5.0, 5.0, 0.0);")
	check!("a block the gap has not yet closed reports open", strjq!(ctx, ["season"], ".data.blocks | last | .closed") == "false")?
	# exactly the gap: a session today would OPEN a new block, so this one is closed
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load (day,tss,ctl,atl,tsb) VALUES (date(${mon}, '-21 days'), 50.0, 5.0, 5.0, 0.0);")
	check!("a block the gap HAS closed reports closed", strjq!(ctx, ["season"], ".data.blocks | last | .closed") == "true")?
	# and training in the current week is unambiguously open
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load (day,tss,ctl,atl,tsb) VALUES (date('${ctx.today}'), 50.0, 5.0, 5.0, 0.0);")
	check!("training this week is never reported closed", strjq!(ctx, ["season"], ".data.blocks | last | .closed") == "false")?
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak; DROP TABLE dl_bak;")
	check!("daily_load is restored after the closed probe", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;")) == dl_rows_before)?
	# a malformed day must not become epoch 0 and publish a negative span_weeks
	# at exit 0; it must refuse loudly, the way summary already does
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('not-a-date', 30.0, 5.0, 5.0, 0.0);")
	bad_day = stride!(ctx.bin, ctx.home, ["season"])
	# The CODE is asserted, not `contains "error"`, which internal_error
	# satisfies: an "unhandled failure … please open an issue" answer
	# would pass. Asserting the CODE is the difference between "it refused" and
	# "it refused for the reason it names". A `contains` accepts every
	# superstring.
	check!("a malformed daily_load day is refused, not absorbed", !(Str.contains(bad_day, "span_weeks")) and Str.contains(bad_day, "error"))?
	check!("...naming the code, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_daily_load_day")?
	check!("...and quoting the unreadable day back", Str.contains(strjq!(ctx, ["season"], ".error.message"), "'not-a-date'"))?
	check!("...with a remedy that is a real command form", Str.contains(strjq!(ctx, ["season"], ".error.message"), "`stride analyze`"))?
	# ...and EVERY command that anchors on that day refuses it: `compare` ran the
	# identical query and collapsed the failure to epoch day 0 — which does not
	# fail, it ANSWERS (a real 28-day block came back has_data: false, every
	# figure 0, "fitness holding", while `summary` refused in the same run).
	# Pinned against `not-a-date`, NOT the non-canonical `2026-3-05` below: that
	# one PARSES, so this guard cannot fire on it — `season` refuses it through a
	# separate `is_canonical_date` test, and a check placed there asserts the
	# wrong mechanism and goes red.
	check!("...and `compare` refuses the same anchor rather than answering with an empty month", strjq!(ctx, ["compare", "month"], ".error.code") == "unreadable_daily_load_day")?
	# ...and `load`, the LAST reader of this column still absorbing: it
	# collapsed an unreadable day to epoch 0 and rendered a real-looking
	# `1969-12-29` week with real load numbers at exit 0, on the same database
	# where summary, compare and season all refused. A plausible wrong date is
	# worse than a missing one. Guarded in Report.load_series! rather than Render:
	# a pure renderer can DROP the row but cannot NAME it, and naming the row is
	# the whole point — dropping would also under-count the rollup silently.
	check!("...and `load` too, which invented a 1969 week rather than refusing", strjq!(ctx, ["load"], ".error.code") == "unreadable_daily_load_day")?
	check!("...so no fabricated week reaches the human table", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["load"]), "1969")))?
	# ...and the verdict LINE, not just the table row. `List.last(ordered)` made the
	# fabricated day `today`, so the form reading was computed from it — a poisoned day
	# measured `form -6 — modeled fatigue building` off a trend anchored at epoch. Fixing
	# only the row would have left the verdict lying, which is why this is a separate
	# assertion and not a second `contains` on the same string.
	check!("...nor a verdict computed from the invented day", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["load"]), "form")))?
	# `load` declares the code it can now raise. It was the only reader of daily_load that
	# did not, and the union check elsewhere in this file could not see the gap: summary,
	# plan and compare all declare it, so the union was satisfied by three other forms
	# while this one was wrong — green for the wrong reason.
	check!("...and `load` DECLARES the code it can raise", Str.contains(strjq!(ctx, ["--help"], "[.data.commands[] | select(.name == \"load\") | .error_codes[]]"), "unreadable_daily_load_day"))?
	# ...and a NULL day, the OTHER half of this column: a daily_load.day read
	# without a COALESCE fails the decode on NULL, so every guard above would be
	# unreachable and each reader would answer `internal_error` instead of naming
	# the row.
	_ = sql!(ctx.db, "CREATE TABLE dl_bak249n AS SELECT * FROM daily_load; DELETE FROM daily_load; INSERT INTO daily_load (day,tss,ctl,atl,tsb) VALUES (NULL, 30.0, 5.0, 5.0, 0.0);")
	check!("a NULL daily_load day refuses by name on every reader, not internal_error", strjq!(ctx, ["load"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["summary"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["compare", "month"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["season"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["plan"], ".error.code") == "unreadable_daily_load_day")?
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak249n; DROP TABLE dl_bak249n;")
	check!("...with daily_load restored, poisoned row and all", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load WHERE day = 'not-a-date';")) == "1")?

	# ── an unreadable date must not become a wrong ANSWER ──────────────────────
	#
	# The readers refuse a POISONED date. This is the other half: the sites that would
	# ABSORB one — into an empty string, an epoch day, a fabricated trend — and answer
	# at exit 0. The rule they follow is not "guard every read". It is a
	# SPLIT by what the command DOES with the date:
	#
	#   report — `activities` and `top` list or rank, so a wrong date cannot become a wrong
	#            answer; they show the row and let the reader act on its id
	#   refuse — `activity`, `reps`, `progress`, `week` and `analyze` compute from it (a
	#            90-day window, a comparables filter, a trend, an ordering key, a TSS), so
	#            a wrong date IS a wrong answer and they name the row instead
	#
	# Reporting everywhere instead would fabricate: in `progress` an empty date is not a
	# missing cell but a POSITION, and `ORDER BY a.name, a.start_local` sorts it first, so
	# the verdict shifts and `best:` prints an empty date, every number real and the
	# conclusion wrong with nothing marking it.
	#
	# A NULL start_local is the reachable form and needs hand-written SQL: the column is
	# nullable, and a `substr(start_local, 1, 10)` without a COALESCE fails the decode with
	# UnexpectedType(Null), which would surface as `internal_error` rather than a named row.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (940,'null date','Ride','Ride',NULL,3600);")
	check!("a NULL start_local does not answer internal_error", strjq!(ctx, ["activities"], ".error.code // \"none\"") != "internal_error")?
	check!("...and the row is listed with an empty date rather than an invented one", Str.contains(strjq!(ctx, ["activities"], "[.data[] | select(.id == 940) | .date]"), "\"\""))?
	# FIRST, and this is the assertion that makes "report" defensible at all. SQLite sorts
	# NULL last under DESC, so before the ordering fix this row landed at position 736 of
	# 736 on a real database and fell outside the default limit of 30 entirely — a listing
	# that "shows what is stored" hiding the one row that needs repair. The check above
	# passes either way, because it looks the row up by id rather than reading the listing
	# the user gets; this one is what pins visibility.
	check!("...at the TOP of the listing, where no default limit can hide it", strjq!(ctx, ["activities"], ".data[0].id") == "940")?
	# ...and the rest of the listing keeps its contract. Ordering asserted in jq, not Roc:
	# Str has no ordering operator here, and a check that cannot express the property it
	# names is how "newest-first" would have gone unverified while the CASE arm reordered
	# everything below it.
	# `length >= 3` is the anti-vacuity half, and it is a MEASURED floor rather than a
	# round number: this fixture's listing is four rows, three of them readable, two
	# distinct dates. That is enough for the assertion to bite — reversing the order gives
	# ["2026-08-21","2026-08-23","2026-08-23"], which is not its own sort|reverse — and a
	# fixture that shrank below it would fail here rather than pass on an empty comparison.
	# `>= 3`, matched to the fixture — a habitual `> 5` goes red on a listing that
	# was never that long, which is why the real number is written down.
	check!("...while the readable rows below it are still newest-first", strjq!(ctx, ["activities"], "[.data[1:][].date] | (length >= 3) and (. == (sort | reverse))") == "true")?
	# ...and the OTHER unreadable shapes — the hoist tests three of them, and testing
	# only NULL left a stored empty string at position 737 of 737
	# and '0000-0z-01…' at 745 — both outside the default limit, which is verbatim the
	# failure the paragraph above claims to have fixed. 'garbage-da' escaped only by sorting
	# high. Asserted as a SET so the four cannot be checked one at a time and pass by luck of
	# which one leads.
	#
	# '1000-02-30' is the fourth shape and it is here for a platform reason, not a date one:
	# it is IMPOSSIBLE but well FORMED, so the only thing that rejects it is the bundled
	# SQLite's date(), and the version bundled differs from the one on this machine's PATH
	# (3.49.1 vs 3.43.2 — the older returns it verbatim). The refusal rule is Roc and
	# version-independent; this visibility rule is not. This row is what holds them together
	# across a platform upgrade.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (941,'poisoned low','Ride','Ride','0000-0z-01T10:00:00Z',3600),(942,'stored empty','Ride','Ride','',3600),(947,'impossible low','Ride','Ride','1000-02-30T10:00:00Z',3600);")
	check!("...and an empty string, a lexically-low poisoned date and an impossible day surface too", strjq!(ctx, ["activities"], "[.data[0:4][].id] | sort | join(\",\")") == "940,941,942,947")?
	# ...and `date_known` agrees with the REFUSAL rule on the one input where the two can
	# diverge. '1000-02-30' is impossible but well FORMED, so no string inspection rejects
	# it — only the bundled SQLite's date() does, and only since 3.46. That makes it the
	# single input holding four SQL copies of the predicate to the Roc one, and it matters
	# more than it did for the hoist: `date_known` is a PUBLISHED boolean SKILL.md tells the
	# coach to trust for "is this date a hole", so a platform change that loosened date()
	# would ship `date_known: true` on a row every computing command refuses — a contract
	# statement contradicting the engine, where before it was only a sort order.
	check!("...and `date_known` is false for the impossible day, holding SQL to the Roc rule", strjq!(ctx, ["activities"], "[.data[] | select(.id == 947) | .date_known] | join(\",\")") == "false")?
	check!("...while a readable row says true, so the flag is not simply always false", strjq!(ctx, ["activities"], "[.data[] | select(.date_known == true)] | length > 0") == "true")?
	# ...and a BLOB `start_local`, which took the whole command down: `substr()` on
	# a BLOB returns a BLOB, so the decode raised UnexpectedType(Bytes) and
	# `activities` — the listing whose job is surfacing rows that need
	# repair — was the one command that could not open the file. `config get`
	# already reported the same class of cell as DATA, so the codebase had decided
	# the question and then contradicted itself one command over. CAST makes the
	# read total; the existing `date_known` predicate rejects the value on its own
	# terms.
	# id 952, not 951: 951 is the "impossible minute" fixture. Safe today only
	# because this block's DELETE runs first — a coupling nobody reading either
	# block would see.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (952,'blob date','Ride','Ride',CAST(x'DEADBEEF' AS BLOB),3600);")
	# The row-shape assertion runs FIRST. `check!` returns `Err` and the caller
	# uses `?`, so whichever check runs first SHADOWS the rest under any
	# mutation that breaks both — with the crash check first, a missing CAST
	# fails it and stops the run, so this one never executes and a mutation pass
	# cannot tell it from a vacuous check.
	check!("a BLOB start_local surfaces as unreadable rather than vanishing", strjq!(ctx, ["activities"], "[.data[] | select(.id == 952) | (.date_known == false) and (.rankable == false)] | join(\",\")") == "true")?
	check!("...and does not take the listing down", strjq!(ctx, ["activities"], ".data | length") != "" and !(Str.contains(strjq!(ctx, ["activities"], ".error.code // \"none\""), "internal_error")))?
	# ...and the SIX other commands that read the same column through different
	# queries — a fix applied where the issue was REPORTED, not everywhere the
	# column is projected, leaves six of seven crashing. Enumerated by
	# running every command against a planted BLOB, not by reading (the references
	# are spread across the tree and are not a list anyone reads correctly).
	# `unreadable_activity_date` is the project's own graceful-degradation code, so
	# this asserts the contract rather than the absence of a crash. The sharpest of
	# the seven: `guard_activity_dates!` itself — the guard whose job is turning an
	# unreadable date into that very code, killed by the thing it exists to catch.
	blob_cmds = Str.trim(sh!("for c in summary plan stats compare season week; do HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $c 2>&1 | jq -r '.error.code // \"ok\"'; done | sort -u | tr '\n' ' '"))
	# The exact SET is pinned, not just the absence of `internal_error`. Two
	# codes appear: `unreadable_activity_date` from the activity reads, and
	# `unreadable_daily_load_day` from the commands that go through
	# `daily_load`, whose `day` column is rebuilt from `start_local` and so
	# inherits the bad value. Both are the engine's own graceful codes.
	# Asserting the set rather than a negation means a change cannot pass by
	# swapping one handled code for another — it has to keep both, and a missing
	# CAST on any of the seven sites puts `internal_error` into the string.
	check!("...and the six other commands reading that column degrade instead of crashing", blob_cmds == "unreadable_activity_date unreadable_daily_load_day")?
	# ...and the CLASS: a blob is possible in every TEXT column,
	# and the same `Sqlite.str` decode crashes wherever it meets one. Planted in
	# three columns at once — the point is the class — and the assertion is that
	# NO command answers `internal_error` about a fault that is entirely the
	# data.
	#
	# This check does NOT discriminate every projection: most single-site CAST
	# removals still pass it. The lint (`tools/blob-safety.sh`) catches each
	# site — this guards the CLASS behaviourally, the lint guards each site, and
	# neither is sufficient alone.
	_ = sql!(ctx.db, "UPDATE activities SET sport_type = CAST(x'DEADBEEF' AS BLOB), name = CAST(x'C0FFEE' AS BLOB) WHERE id = 952;")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (954,'blob class','Ride','Ride','2026-04-01T08:00:00Z',3600);")
	_ = sql!(ctx.db, "UPDATE activities SET sport_type = CAST(x'DEADBEEF' AS BLOB) WHERE id = 954;")
	# In a scratch HOME with the UNDATEABLE ROWS REMOVED: the shared fixture
	# permanently holds four malformed dates, so `guard_activity_dates!` refuses
	# first and most of these ten commands would answer
	# `unreadable_activity_date` without ever projecting the blobbed column. The
	# daily_load guard is cleared too, for the same reason. Both, or the probe
	# measures whichever refuses first rather than the decodes.
	#
	# The blob is `CAST(<col> AS BLOB)` — bytes that ARE the valid value. Junk
	# like `x'DEADBEEF'` trips the content guards and degrades gracefully, never
	# reaching the decode; valid-bytes-as-blob is a bad import's shape.
	#
	# The DELETE filters on calendar VALIDITY, not just date shape — the clause
	# that makes this reach Plan.roc's `MAX(` site: `1000-02-30` matches the
	# shape GLOB (well-formed, impossible), so a shape-only filter leaves it in
	# and the guard refuses before the blobbed row is projected. The round-trip
	# goes through `julianday`, which normalises it to 1000-03-02 and flags the
	# mismatch.
	#
	# NOT covered: `Analyze.roc`'s `nullable_str` site — analyze prints progress
	# lines before its JSON, so jq cannot parse the stream and the result drops
	# from the count silently. That site is covered by `tools/blob-safety.sh`.
	class_codes = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; /bin/cp -f '${ctx.db}' $h/.stride/db.sqlite; sqlite3 $h/.stride/db.sqlite \"DELETE FROM activities WHERE start_local IS NULL OR start_local NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]*' OR COALESCE(strftime('%Y-%m-%d', julianday(substr(CAST(start_local AS TEXT),1,10))),'x') <> substr(CAST(start_local AS TEXT),1,10); DELETE FROM daily_load WHERE day IS NULL OR day NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'; UPDATE activities SET sport_type = CAST(sport_type AS BLOB), name = CAST(name AS BLOB), start_local = CAST(start_local AS BLOB) WHERE id = (SELECT id FROM activities ORDER BY start_local DESC LIMIT 1); UPDATE daily_load SET day = CAST(day AS BLOB) WHERE day = (SELECT MAX(day) FROM daily_load);\" >/dev/null 2>&1; for c in summary plan stats doctor activities progress season load compare week; do HOME=$h STRIDE_FORMAT=json '${ctx.bin}' $c 2>&1 | jq -r '.error.code // \"ok\"'; done | grep -c internal_error"))
	check!("a blob in any TEXT column crashes nothing, in a window where the date guard passes (got: ${class_codes})", class_codes == "0")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 954;")
	# deleted immediately: `doctor`'s undateable count is pinned at 4 just below, and
	# a probe row that outlives its own checks moves a number asserted for another reason.
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 952;")
	# `doctor`'s COUNT, which is the whole point and had nothing asserting its behaviour.
	# The schema loop validates the key's presence and type on `doctor` and `top`, so a
	# predicate that drifted to always-0 passed everything. All four SQL sites now share
	# `Report.date_known_sql`, so the fixture above holds them by construction — but the
	# count is a different CONSUMER of that predicate and could be wired wrong on its own.
	check!("`doctor` counts the undateable rows rather than reporting a clean engine", strjq!(ctx, ["doctor"], ".data.undateable_activities") == "4")?
	# ...and a READABLE lexically-low date is NOT hoisted, which is the other half of the
	# predicate. Without this the clause could hoist everything and still pass above.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (948,'readable low','Ride','Ride','1000-01-01T10:00:00Z',3600);")
	check!("...while a readable early date stays in date order, so the hoist is not hoisting everything", strjq!(ctx, ["activities"], "[.data[0:5][].id] | map(select(. == 948)) | length") == "0")?
	# ...and the SECONDARY key, which the hoist does not cover: among the
	# rows below the hoisted group the tie-break was the raw column, so a valid
	# date with an impossible TIME outranked every real row on its own day — and
	# `date_known` is 1 for it, so doctor's undateable count did not see it
	# either. Both halves closed and asserted below: `rankable` publishes the
	# predicate the hoist keys on, and `unrankable_activities` counts that same
	# population.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (949,'impossible time','Ride','Ride',(SELECT substr(start_local,1,10) FROM activities WHERE id=101) || 'T37:00:00Z',3600);")
	# `activities 3`, not the default 30. With a ten-row fixture there is no limit for a
	# sunk row to fall below, so this assertion could not show what its name claims, and
	# no other check covers the limit interaction. Three rows makes absence real.
	check!("...and an impossible TIME is HOISTED into view, not sunk below a small limit", strjq!(ctx, ["activities", "3"], "[.data[] | select(.id == 949)] | length") == "1")?
	# ...which is the property, not "it does not outrank": SINKING the row instead
	# puts it at position 737 of 737, outside the default limit, uncounted by
	# doctor, still `date_known: true` — three ways invisible, worse than doing
	# nothing for a listing whose job is surfacing repair.
	# `index(...) != null` FIRST: jq returns null for an absent row and
	# `str_to_i64("null")` is 0 — the BEST position — so a vanished row scored as
	# hoisted, blind to precisely the sunk-below-the-limit failure.
	check!("...ahead of every readable row, which is what the hoist is for", strjq!(ctx, ["activities"], "[.data[].id] | (index(949) != null) and (index(949) < index(101))") == "true")?
	# ...and the FLAGS say why, which is what the listing could not do before. `date_known`
	# stays TRUE on this row and that is correct — the date component really is readable —
	# so the pair is asserted together: a check on `rankable` alone would pass on a build
	# that had simply widened `date_known` and broken every existing consumer's reading of
	# it.
	check!("...and the row publishes date_known TRUE with rankable FALSE, so the pair says which half is broken", strjq!(ctx, ["activities"], "[.data[] | select(.id == 949) | (.date_known == true) and (.rankable == false)] | join(\",\")") == "true")?
	# ...and a readable row says true for BOTH, so neither flag is simply a constant.
	check!("...while a readable row is true on both halves", strjq!(ctx, ["activities"], "[.data[] | select(.id == 101) | (.date_known == true) and (.rankable == true)] | join(\",\")") == "true")?
	# ...and `doctor` COUNTS it. This is the half that reported a clean engine while the
	# listing led with the row: `undateable_activities` is `SUM(1 - date_known)`, which is 0
	# for a row whose date half is fine. `unrankable_activities` derives from the hoist's own
	# predicate, so it counts exactly what `activities` leads with, and the two counts
	# DIFFER on this fixture, so asserting both tells the two definitions apart.
	check!("`doctor` counts the unrankable rows, and separately from the undateable ones", strjq!(ctx, ["doctor"], "(.data.unrankable_activities > .data.undateable_activities) and (.data.undateable_activities == 4)") == "true")?
	# ...and the HUMAN screen carries both, the only check on the unrankable
	# conditional there. Both lines asserted TOGETHER against one render,
	# because the property is a relationship between them — "1 more" and "same
	# repair" must not point at a suppressed line — not a fault in either.
	doc_h = sh!("HOME='${ctx.home}' '${ctx.bin}' doctor 2>/dev/null")
	check!("doctor's human screen carries both date-health lines, the wider one as a remainder", Str.contains(doc_h, "activities with an unreadable date: 4 —") and Str.contains(doc_h, "cannot order in time: 1 more"))?
	# the repair it names is one stride has: `sync --all` replaces every row Strava
	# still lists. No stride command deletes a single activity, so no line may say to.
	check!("...the undateable line naming `stride sync --all` as its repair, and no line advising a delete", Str.contains(doc_h, "activities with an unreadable date: 4 — `stride activities` lists them first; `stride sync --all` replaces each one Strava still lists") and !(Str.contains(doc_h, "delete each")))?
	# ...and the ALONE branch, in its own database: the check above asserts the
	# undateable line, which only renders when `undateable > 0`, so it pins the
	# PAIRED branch by definition, and the dangling-reference case only exists
	# at 0. A separate HOME rather than deleting fixture rows later checks need.
	# The " more" absence is NARROWED to the whole clause, so a future "N more
	# sessions" line cannot turn it red. `—` anchors the undateable pin too:
	# unanchored, "unreadable date: 4" also matches 40 and 44.
	alone_home = Str.trim(sh!("mktemp -d"))
	_ = stride!(ctx.bin, alone_home, ["init"])
	_ = sql!("${alone_home}/.stride/db.sqlite", "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (960,'alone clock probe','Ride','2099-04-01T37:00:00Z',3600);")
	alone_h = sh!("HOME='${alone_home}' '${ctx.bin}' doctor 2>/dev/null")
	check!("...and stands on its own when nothing undateable precedes it", Str.contains(alone_h, "cannot order in time: 1 —") and Str.contains(alone_h, "`stride activities` lists them first") and !(Str.contains(alone_h, "cannot order in time: 1 more")) and !(Str.contains(alone_h, "unreadable date")))?
	check!("...carrying the same `stride sync --all` repair on its own", Str.contains(alone_h, "cannot order in time: 1 — a readable date with an unusable clock; `stride activities` lists them first; `stride sync --all` replaces each one Strava still lists"))?
	_ = sh!("rm -rf '${alone_home}'")
	# ...and one whose bad time sorts LOW — the half a `T37` fixture cannot see:
	# `T37:00:00` sorts HIGH, so under the defect it lands ahead of the readable
	# rows ANYWAY and both assertions pass on the code they were written to
	# reject. `T00:99:00` sorts BELOW every real row, so only a real hoist lifts
	# it.
	# The rule, both directions: PLANT A VALUE THAT SORTS INTO THE POSITION THE
	# DEFECT WOULD WRONGLY GIVE IT. A SINK site (unrankable must not win) needs a
	# HIGH-sorting value; a HOIST site (broken must not hide) needs a LOW one.
	# The shortlist and streak fixtures are sink sites and correctly plant `T37`;
	# this is a hoist site and needs `T00:99`.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (951,'impossible minute','Ride','Ride',(SELECT substr(start_local,1,10) FROM activities WHERE id=101) || 'T00:99:00Z',3600);")
	check!("...including one whose bad time sorts LOW, where only a real hoist lifts it", strjq!(ctx, ["activities"], "[.data[].id] | (index(951) != null) and (index(951) < index(101))") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 951;")
	# ...and a well-formed year below 1000 is undateable too. This holds the SQL
	# year bound (` OR substr(col,1,4) < '1000'`) to the Roc one, and is the
	# only check on it: every other sub-1000 fixture here is MALFORMED and so is
	# caught by the round-trip half instead. If the two bodies of the rule
	# drift, `week add 999-01-01` answers `bad_date` while every stored-date
	# guard accepts it, in one binary.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (950,'readable pre-1000','Ride','Ride','0999-06-15T10:00:00Z',3600);")
	check!("...and a well-formed year below 1000 is undateable, holding the SQL year bound to the Roc one", strjq!(ctx, ["activities"], "[.data[] | select(.id == 950) | .date_known] | join(\",\")") == "false")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 950;")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 949;")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (941,942,947,948);")
	# `top time`, NOT `top tss`: `top tss` filters on `m.tss > 0` and row 940 has
	# no metrics row yet, so it is absent from the result set entirely. `top time`
	# filters on `a.moving_time > 0`, which 940 satisfies.
	# A POSITIVE marker rather than "not unreadable_activity_date": that absence is
	# also satisfied by a crash, an empty payload, `bad_metric`, or deleting the
	# command. The row present WITH an empty date proves `top` reported rather
	# than refused.
	check!("...and `top` ranks on its metric, so it reports the row rather than refusing", Str.contains(strjq!(ctx, ["top", "time"], "[.data[] | select(.id == 940) | .date]"), "\"\""))?
	# The refusers. Each one COMPUTES from the date, and each was measured absorbing it.
	check!("`activity` refuses rather than dropping its comparison line", strjq!(ctx, ["activity", "940"], ".error.code") == "unreadable_activity_date")?
	check!("...naming the ROW, because a date is not something a caller can act on", Str.contains(strjq!(ctx, ["activity", "940"], ".error.message"), "940"))?
	# The MESSAGE distinguishes a NULL from a stored value. Quoting `('')` back
	# reads as though the empty string is what is in the column, which sends the
	# reader to `DELETE FROM activities WHERE start_local=''` — zero rows for a
	# NULL. Output.roc carries the same rule one value along, for 'garbage-da'.
	check!("...and says NULL rather than quoting an empty string back", Str.contains(strjq!(ctx, ["activity", "940"], ".error.message"), "no usable start_local"))?
	# ...and three more commands that read the same column, each checked while 940
	# exists (without its guard, `season` answers internal_error on this row). The
	# poisoned daily_load row has to come OUT for the duration: with it in place
	# all three refuse on `unreadable_daily_load_day` first — a correct refusal,
	# for the other column — so a check here would either go red or pass without
	# reaching the guard it names. compare/stats/week need no such care: their
	# activity sweep runs before they touch daily_load.
	_ = sql!(ctx.db, "CREATE TABLE dl_bak249a AS SELECT * FROM daily_load; DELETE FROM daily_load WHERE day = 'not-a-date';")
	check!("`season`, `summary` and `plan` refuse the same row by name", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date" and strjq!(ctx, ["summary"], ".error.code") == "unreadable_activity_date" and strjq!(ctx, ["plan"], ".error.code") == "unreadable_activity_date")?
	check!("...each naming the row, not just the class", Str.contains(strjq!(ctx, ["season"], ".error.message"), "940") and Str.contains(strjq!(ctx, ["summary"], ".error.message"), "940") and Str.contains(strjq!(ctx, ["plan"], ".error.message"), "940"))?
	# `compare` belongs INSIDE this scope for the same reason, and it is the reason the
	# sweep sits after the anchor read rather than at the top of the command: with the
	# poisoned day present it must answer `unreadable_daily_load_day`, exactly as `summary`
	# does, and a check placed outside here would have quietly pinned the opposite order.
	check!("`compare` refuses rather than publishing a verdict over a window a row left", strjq!(ctx, ["compare", "month"], ".error.code") == "unreadable_activity_date")?
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak249a; DROP TABLE dl_bak249a;")
	check!("...and the poisoned daily_load row is back, so the checks below still have it", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load WHERE day = 'not-a-date';")) == "1")?
	# The THIRD bucket, and the one a two-bucket split misses: `compare` and
	# `stats` use the date as a FILTER over an aggregate. `WHERE start_local >= :from` is
	# NULL-false, so the row does not produce a wrong value — it silently leaves the
	# set, and the failure is an ABSENCE: `compare` moved its verdict from
	# "load steady (4%)" to "load backed off (-16%)" and `stats` printed 474 sessions
	# under a heading that says ALL TIME while the database held 475. Both at exit 0, no
	# marker.
	check!("`stats` refuses rather than printing an ALL TIME total that is quietly short", strjq!(ctx, ["stats"], ".error.code") == "unreadable_activity_date")?
	# `week` too, with a NULL date, which reaches the whole-table guard in Plan.roc
	# on every week; a date-shaped corruption sorts inside the week only on some
	# calendars.
	check!("`week` refuses on any week, not only the ones the calendar allows", strjq!(ctx, ["week"], ".error.code") == "unreadable_activity_date")?
	# BOTH analyze runs rewrite daily_load, so the backup goes up before the FIRST:
	# even the refusing run reaches the rebuild (the policy is walk and write
	# every readable day, then refuse), so the refusal itself deletes the
	# 'not-a-date' row and the failure lands on checks tens of lines away, reading
	# as a bug in `compare`. The restore is asserted against the row COUNT taken
	# before anything ran.
	dl_249 = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))
	_ = sql!(ctx.db, "CREATE TABLE dl_bak249 AS SELECT * FROM daily_load;")
	check!("`analyze` refuses too — it is a WRITE, and an unplaceable row cannot be scored", strjq!(ctx, ["analyze"], ".error.code") == "unreadable_activity_date")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 940; DELETE FROM activities WHERE id = 940;")
	# `converged: true` ALONE is not the recovery — an empty database answers
	# exactly that at exit 0, and so does an analyze that changed nothing.
	# Paired with two positive markers: `form_tsb_known` is true here and false
	# on a database analyze did nothing to, and the rebuild really ran, which
	# the poisoned daily_load row being gone proves.
	check!("...and analyze recovers once the row is gone", strjq!(ctx, ["analyze"], ".data.converged") == "true" and strjq!(ctx, ["analyze"], ".data.form_tsb_known") == "true")?
	check!("...having actually rebuilt the table, not just exited 0 over it", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load WHERE day = 'not-a-date';")) == "0" and str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))) > 0)?
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak249; DROP TABLE dl_bak249;")
	check!("...with daily_load restored, so the probe leaves no state behind", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;")) == dl_249)?
	# `progress` groups by workout NAME, so an unreadable row only enters through a name it
	# SHARES with the anchor date's session — which is exactly what a repeated workout is.
	# Two rows, one dated and one not, is the smallest fixture that reaches it; a lone NULL
	# row is invisible to this command and a check built on one would pass without ever
	# exercising the guard.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance) VALUES (942,'repeat probe','Ride','Ride','${ctx.d1}T07:00:00Z',3600,20000),(943,'repeat probe','Ride','Ride',NULL,3600,20000);")
	check!("`progress` refuses rather than sorting an empty date to the front of its trend", strjq!(ctx, ["progress", ctx.d1], ".error.code") == "unreadable_activity_date" and Str.contains(strjq!(ctx, ["progress", ctx.d1], ".error.message"), "943"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (942,943);")
	# ...and the BARE form, which picks its own anchor and is a different guard
	# on a different query. Naming a date skips that subquery entirely, so the
	# check above cannot reach the anchor guard; one check cannot cover two
	# sites. The anchor is `ORDER BY start_local DESC LIMIT 1` over
	# scored activities and NULLs sort LAST there, so the unreadable row becomes
	# the anchor only when it is the only scored one; the probe clears
	# activity_metrics down to that and restores it.
	_ = sql!(ctx.db, "CREATE TABLE am_bak249 AS SELECT * FROM activity_metrics;")
	am_249 = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM am_bak249;"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance) VALUES (946,'anchor probe','Ride','Ride',NULL,3600,20000);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics; INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (946,40.0,111.0,3600,1);")
	check!("bare `progress` refuses when its own anchor is the unreadable row", strjq!(ctx, ["progress"], ".error.code") == "unreadable_activity_date" and Str.contains(strjq!(ctx, ["progress"], ".error.message"), "946"))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics; INSERT INTO activity_metrics SELECT * FROM am_bak249; DROP TABLE am_bak249; DELETE FROM activities WHERE id = 946;")
	check!("...with activity_metrics restored, so the probe leaves no state behind", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics;")) == am_249)?
	# `reps` anchors on the most recent work-segmented session, and `ORDER BY start_local
	# DESC` puts NULLs LAST — so the unreadable row wins only when it is the SOLE one. That
	# is a real state (one analyzed ride on a fresh database) and it is the only way to
	# reach this guard, so the probe clears the table and restores it.
	_ = sql!(ctx.db, "CREATE TABLE seg_bak249 AS SELECT * FROM activity_segments; DELETE FROM activity_segments;")
	seg_249 = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM seg_bak249;"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance) VALUES (944,'reps probe','Ride','Ride',NULL,3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (944,1,'work',0,720,200.0,'power'),(944,2,'work',900,720,200.0,'power'),(944,3,'work',1800,720,200.0,'power');")
	check!("`reps` refuses rather than answering 0 of 0 over a database that holds one", strjq!(ctx, ["reps"], ".error.code") == "unreadable_activity_date" and Str.contains(strjq!(ctx, ["reps"], ".error.message"), "944"))?
	# ...and a poisoned COMPARABLE — a different site from the anchor:
	# `reps` must refuse an unreadable comparable date as it refuses an
	# unreadable anchor date. The comparables query has NO lower date bound, so
	# a second work-segmented row sorting under the anchor reaches it — no
	# history needed. The assertion is that the message names the COMPARABLE: an
	# `.ok_or(0)` there would sort the row to the epoch and answer at exit 0.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance) VALUES (949,'reps comparable','Ride','Ride','0000-0z-01T10:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (949,1,'work',0,720,200.0,'power'),(949,2,'work',900,720,200.0,'power'),(949,3,'work',1800,720,200.0,'power');")
	_ = sql!(ctx.db, "UPDATE activities SET start_local = '${ctx.d1}T07:00:00Z' WHERE id = 944;")
	check!("...and a poisoned COMPARABLE is refused too, naming it rather than the anchor", strjq!(ctx, ["reps"], ".error.code") == "unreadable_activity_date" and Str.contains(strjq!(ctx, ["reps"], ".error.message"), "949") and !(Str.contains(strjq!(ctx, ["reps"], ".error.message"), "944")))?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 949; DELETE FROM activities WHERE id = 949; UPDATE activities SET start_local = NULL WHERE id = 944;")
	# `doctor`'s human screen keeps its SECTION SPACERS: the other checks reading this
	# screen are single-line contains, which a global empty-line filter would leave
	# green. FIVE, not six, and a FLOOR: the sixth spacer belongs to `hint`, which
	# does not fire in this fixture. Losing the spacers takes the count to zero, so a
	# floor discriminates completely.
	check!("doctor's human screen keeps its section spacers", str_to_i64(Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' doctor 2>/dev/null | grep -c '^$'"))) >= 5)?
	# ...and ONE named spacer by adjacency, which the floor cannot hold. A floor decays: if
	# this fixture ever gains an unrated strength session, `hint` fires, the count becomes 6,
	# and losing an unconditional spacer would then still clear 5. Asserting that a specific
	# section is preceded by a blank line is indifferent to the conditional block entirely.
	check!("...including the one before `load scored from`, which a floor alone cannot hold", Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' doctor 2>/dev/null | grep -B1 '^  load scored from' | head -1 | wc -c | tr -d ' '")) == "1")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments; INSERT INTO activity_segments SELECT * FROM seg_bak249; DROP TABLE seg_bak249; DELETE FROM activities WHERE id = 944;")
	check!("...with the segment table restored, so the probe leaves no state behind", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_segments;")) == seg_249)?
	# ...and the POISONED shape for `week`, beside the NULL one above: a date-shaped
	# corruption and a NULL take different routes in, and the guard sweeps the whole
	# table, so this probe holds on every calendar.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time,distance) VALUES (945,'poisoned week','Ride','Ride','2026-08-2xT09:00:00Z', 3600, 20000);")
	check!("`week` refuses a poisoned date too, on any calendar", strjq!(ctx, ["week"], ".error.code") == "unreadable_activity_date")?
	check!("...naming the row rather than listing it above the week with an empty day", Str.contains(strjq!(ctx, ["week"], ".error.message"), "945"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 945;")
	# the error code alone is not the assertion. A confident all-zero window is the
	# failure; the code is just how it surfaces. Paired with a POSITIVE marker, because
	# `.data.current.has_data == null` is also what a renamed field, a moved payload or any
	# other failure of `compare` returns — an absence on its own cannot tell those apart
	# from the thing it is here to catch. The pair does: the message must quote the day.
	check!("...publishing no all-zero window as if it had been measured", strjq!(ctx, ["compare", "month"], ".data.current.has_data") == "null")?
	check!("...and saying which day it choked on, so the absence above is not the whole claim", Str.contains(strjq!(ctx, ["compare", "month"], ".error.message"), "'not-a-date'"))?
	check!("...while `summary` refuses it too, which is where this guard already was", strjq!(ctx, ["summary"], ".error.code") == "unreadable_daily_load_day")?
	# ...and the remedy the message names actually clears it:
	# rebuild_daily_load! must reach its DELETE even when no activity date
	# parses, or `season` answers the same error forever while `analyze` exits
	# 0. Asserted as a LOOP: run the remedy, re-run the command that named it,
	# require the second answer to differ. Its OWN database: this fixture has
	# hundreds of parseable dates, so `analyze` here would clear the row through
	# the other branch. The no-parseable-date branch cannot be built in a shared
	# fixture without destroying it.
	an_home = Str.trim(sh!("mktemp -d"))
	an_db = "${an_home}/.stride/db.sqlite"
	_ = sh!("HOME='${an_home}' '${ctx.bin}' init >/dev/null 2>&1")
	# zones first: `analyze` refuses with missing_config BEFORE it reaches the rebuild, so
	# without these the remedy never runs and every check below would pass or fail for a
	# reason that has nothing to do with the branch under test. That refusal is itself the
	# second way the printed remedy can fail to work, and it is why this seeds a real
	# config rather than the bare `init` default.
	_ = sql!(an_db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','123'),('hr_z2_max','150'),('hr_z3_max','165'),('hr_z4_max','175');")
	_ = sql!(an_db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('not-a-date', 30.0, 5.0, 5.0, 0.0);")
	check!("a poisoned daily_load with no readable activity date is refused", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' season 2>/dev/null"), "unreadable_daily_load_day"))?
	an_out = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>/dev/null")
	# `analyze` exiting 0 is NOT the assertion — an analyze that changes nothing
	# also exits 0 with converged: true. The assertion is that the row is gone
	# and the command that named this remedy stops naming it.
	check!("...and `stride analyze`, the remedy it names, really does clear the row", Str.trim(sql!(an_db, "SELECT count(*) FROM daily_load WHERE day = 'not-a-date';")) == "0")?
	check!("...so re-running the command that sent you there no longer refuses", !(Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' season 2>/dev/null"), "unreadable_daily_load_day")))?
	# guards the two checks above against passing for the wrong reason: a row
	# that vanished because `analyze` errored out would satisfy both. This pins
	# that it SUCCEEDED. All four zone keys are needed to get here; with three,
	# `analyze` answers missing_config and the clear never runs.
	check!("...having actually run, not errored out before touching the table", Str.contains(an_out, "\"converged\":true"))?
	# ...and the OTHER shape of "nothing to walk" is not the same fact and must not get the
	# same answer. Rows exist and not one date parses: clearing the table is still right,
	# but reporting converged: true is not — the engine holds scored activities and would
	# then tell the athlete "no scored training days yet" while `stats` reports their
	# sessions in the same breath — the same defect one layer down, so `analyze` names
	# the row.
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (801,'unreadable','Ride','Ride','0000-0z-01T10:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (801,40.0,111.0,3600,1);")
	an_bad = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>/dev/null")
	check!("scored rows with no readable date make `analyze` refuse, not report converged", Str.contains(an_bad, "unreadable_activity_date"))?
	check!("...naming the row, and NOT claiming convergence over data it dropped", Str.contains(an_bad, "activity 801") and !(Str.contains(an_bad, "\"converged\":true")))?
	# ...and the PARTIAL case, which is the likely one: some dates read, one does not.
	# It refuses too — but only after writing what it could read, so a readable series is
	# not thrown away over one bad row. Both halves asserted, because either alone is
	# satisfiable the wrong way: refusing while wiping the table, or keeping the table and
	# saying nothing.
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (802,'readable','Ride','Ride','${ctx.d1}T07:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (802,40.0,111.0,3600,1);")
	an_part = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>/dev/null")
	check!("one unreadable date among readable ones still refuses, naming it", Str.contains(an_part, "unreadable_activity_date") and Str.contains(an_part, "activity 801"))?
	check!("...while keeping the series it COULD read, rather than discarding it all", str_to_i64(Str.trim(sql!(an_db, "SELECT count(*) FROM daily_load;"))) > 0)?
	# ...and a NON-CANONICAL date counts as unreadable here, which is the one that matters
	# most in this file because this is the writer. `date_str_to_days` alone accepts
	# "2026-3-05T" and the fold would then write 2026-03-05 back through days_to_date_str
	# — a perfectly canonical row invented from a malformed one, which every downstream
	# guard then trusts. Report.canonical_day cannot catch it: by the time the value
	# reaches daily_load it has already been laundered.
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 801; DELETE FROM activities WHERE id = 801;")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (803,'non-canonical','Ride','Ride','2026-3-05T10:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (803,40.0,111.0,3600,1);")
	an_lndr = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>/dev/null")
	check!("a non-canonical activity date is refused by the WRITER, not laundered into a real-looking day", Str.contains(an_lndr, "unreadable_activity_date") and Str.contains(an_lndr, "activity 803"))?
	check!("...so no invented day reaches daily_load", Str.trim(sql!(an_db, "SELECT count(*) FROM daily_load WHERE day = '2026-03-05';")) == "0")?
	# 803 goes now that it has done its job. Left in place it outlives its own check
	# and decides, by byte order, which row the sweep below names (803 instead of 811
	# in a 2027 fixture). The block was written to be
	# construction-safe and a leftover row put the calendar back into it.
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 803; DELETE FROM activities WHERE id = 803;")
	# ...and `summary`'s hard-session statistics refuse it too — the fifth site of this
	# class and the last one in Report.roc. It read activity dates with `keep_oks`, which
	# dropped an unparseable date silently AND accepted a non-canonical one, so the
	# fold both under-counted and mis-dated. One poisoned hard session:
	# hard_days.d14 fell 1 -> 0 and days_since_last rose 3 -> 172 with
	# days_since_known still TRUE — a fabricated number carrying a flag that certifies it,
	# and 172 days versus 3 is "badly overdue for intensity" versus "recovering".
	# pi_hard_s, not pi_easy_s: the row has to qualify as HARD or the fold never sees it.
	# Constructed, not a literal — same reasoning as the daily_load block below, plus one
	# more constraint: this row has to land inside summary's 28-day window or the fold
	# never sees it, so the date must be BOTH non-canonical AND recent.
	#
	# A single-digit DAY, not month. An unpadded month is only non-canonical from January
	# to September, so a test built on it would quietly stop testing anything for the last
	# quarter of every year. Every month has a 1st through a 9th, so stepping back to the
	# 5th (or the 1st, when today is earlier than the 5th) is always single-digit and
	# always within 28 days.
	hard_off = "D=$(TZ='${ctx.tz}' date +%-d); if [ \"$D\" -ge 5 ]; then echo $((D-5)); else echo $((D-1)); fi"
	hard_bad = Str.trim(sh!("TZ='${ctx.tz}' date -v-$(${hard_off})d '+%Y-%m-%-d' 2>/dev/null || TZ='${ctx.tz}' date -d \"$(${hard_off}) days ago\" '+%Y-%m-%-d'"))
	hard_pad = Str.trim(sh!("TZ='${ctx.tz}' date -v-$(${hard_off})d +%F 2>/dev/null || TZ='${ctx.tz}' date -d \"$(${hard_off}) days ago\" +%F"))
	# non-canonical BY CONSTRUCTION means it differs from the padded spelling of the same
	# day — asserted rather than assumed, because if the shell ever pads it anyway the row
	# becomes a perfectly ordinary activity and the two checks below pass on nothing.
	check!("the constructed hard-session date is genuinely non-canonical (got ${hard_bad} vs ${hard_pad})", hard_bad != hard_pad and hard_bad != "")?
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (804,'hard non-canonical','Ride','Ride','${hard_bad}T10:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_hard_s,metrics_rev) VALUES (804,40.0,111.0,3600,1);")
	an_hard = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null")
	check!("a non-canonical date on a HARD session refuses in summary rather than skewing its stats", Str.contains(an_hard, "unreadable_activity_date"))?
	check!("...naming that row, not just the date", Str.contains(an_hard, "activity 804"))?
	# ...and the two string MAXes that have no parse to guard. Both publish into fields the
	# schema calls dates and both were measured shipping malformed values at exit 0.
	# `last_hard_session_date` is ALL-TIME, so the 28-day fold above cannot see the row:
	# one malformed hard session older than the window, with none inside it, is an athlete
	# on a rest block. `sports_28d.last_date` needs no hard_expr at all, so any poisoned
	# activity sorting above the cutoff becomes its sport's "last seen".
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 804; DELETE FROM activities WHERE id = 804;")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (810,'old hard','Ride','Ride','0000-0z-02T10:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_hard_s,metrics_rev) VALUES (810,40.0,111.0,3600,1);")
	an_old = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null")
	check!("an unreadable hard session OUTSIDE the 28-day window is refused too, not published as last_hard_session_date", Str.contains(an_old, "unreadable_activity_date") and Str.contains(an_old, "activity 810"))?
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 810; DELETE FROM activities WHERE id = 810;")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (811,'easy run','Run','Run','${hard_bad}T10:00:00Z',3600);")
	_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (811,40.0,111.0,3600,1);")
	an_soft = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null")
	check!("...and a NON-hard unreadable activity too, rather than becoming its sport's last_date", Str.contains(an_soft, "unreadable_activity_date") and Str.contains(an_soft, "activity 811"))?
	# ...and `rate latest` resolves by PARSED day — the seventh site of this class
	# and the only one that WRITES: `MAX(start_local)` is a byte comparison, so a
	# malformed date outranked every real one and the rating landed on it, at exit
	# 0. Ratings are the one table prune will not touch (cannot be re-derived), so
	# this put unrecoverable judgment on the wrong session — and the printed
	# remedy, deleting the row by id, would destroy a rating meant for another
	# activity.
	an_rate = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 8 2>/dev/null")
	check!("`rate latest` refuses an unreadable date rather than rating the wrong session", Str.contains(an_rate, "unreadable_activity_date"))?
	check!("...and writes nothing", Str.trim(sql!(an_db, "SELECT count(*) FROM ratings;")) == "0")?
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 811; DELETE FROM activities WHERE id = 811;")
	# ...and with every date readable it picks the newest, not the highest-sorting string.
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (700,'older','Ride','Ride','${ctx.d1}T10:00:00Z',3600),(701,'newest','Ride','Ride','${ctx.d2}T10:00:00Z',3600);")
	check!("...and on readable dates rates the newest activity", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 7 2>/dev/null"), "\"rated\":701"))?
	# ...and on a TWO-A-DAY it rates the later session, not the higher id.
	# Ranking on the parsed day instead of the full timestamp manufactures a tie
	# and then breaks it by id, which has no relationship to time of day. The
	# evening ride here carries the LOWER id, because ids track upload order and
	# a backfill, a manual entry or an import all break that correlation; this
	# is the check that the morning session is not the one rated.
	_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (700,701);")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (800,'evening','Ride','Ride','${ctx.d1}T18:00:00Z',3600),(900,'morning','Ride','Ride','${ctx.d1}T08:00:00Z',3600);")
	check!("...and on a two-a-day rates the LATER session, not the higher id", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 6 2>/dev/null"), "\"rated\":800"))?
	# ...and a malformed TIME on a valid DATE is refused, not ranked. The guard
	# and the ranker must read the same span: a guard reading substr(1,10)
	# beside a ranker comparing the whole string lets an impossible hour pass on
	# its date part and then outrank a real session byte-wise — `T3` beats `T1`.
	# Not a hypothetical row shape: an export time such as "25:00:00 PM"
	# converts to T37 when its components are not range-checked.
	_ = sql!(an_db, "DELETE FROM ratings;")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (810,'impossible hour','Ride','Ride','${ctx.d1}T37:00:00Z',3600);")
	an_t37 = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 6 2>/dev/null")
	check!("an impossible HOUR on a valid date is refused, not ranked above a real session", Str.contains(an_t37, "unreadable_activity_date") and Str.contains(an_t37, "activity 810"))?
	# ...and the message names the half that FAILED. Handing back the date — a
	# perfectly readable '2026-08-24' — for a row whose fault is the hour quotes a
	# value the column does not hold, in the worst way: it quotes the half that is
	# correct.
	check!("...naming the TIME, not the date half that is perfectly readable", Str.contains(an_t37, "T37:00:00") and !(Str.contains(an_t37, "('${ctx.d1}')")))?
	_ = sql!(an_db, "DELETE FROM activities WHERE id = 810;")
	# ...and the ranker compares exactly the slice the guard validates. Anything past
	# position 19 is unvalidated, so ranking on the whole string let a lowercase 'z' in
	# position 20 outrank an uppercase 'Z' on an identical timestamp — bounded (it cannot
	# misorder rows that differ) but it silently overrode the documented tie-break, which
	# says MAX(id) decides identical stamps. Ranking on substr(1,19) makes the two domains
	# the same expression rather than two lists that have to agree, which is the invariant
	# this branch re-derived four times and came up short on every time.
	_ = sql!(an_db, "DELETE FROM ratings;")
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (830,'lower z','Ride','Ride','${ctx.d1}T18:00:00z',3600),(930,'upper Z','Ride','Ride','${ctx.d1}T18:00:00Z',3600);")
	check!("a byte past position 19 cannot override the tie-break", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 5 2>/dev/null"), "\"rated\":930"))?
	_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (830,930);")
	# ratings cleared just above, so this is "the refusal wrote nothing" rather than
	# "the table happens to be empty" — the distinction the whole block is about.
	check!("...and nothing was rated", Str.trim(sql!(an_db, "SELECT count(*) FROM ratings;")) == "0")?
	_ = sql!(an_db, "DELETE FROM activities WHERE id = 810;")
	# ...and a NULL start_local is NAMED rather than crashing the decoder: without the
	# COALESCE this write path answers `internal_error` instead of naming the row.
	_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (820,'null date','Ride','Ride',NULL,3600);")
	an_null = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 6 2>/dev/null")
	check!("a NULL start_local is named, not answered with internal_error", Str.contains(an_null, "unreadable_activity_date") and !(Str.contains(an_null, "internal_error")))?
	_ = sql!(an_db, "DELETE FROM activities WHERE id = 820;")
	_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (800,900);")
	# ...and the year bound is still in the shared guard. `date_str_to_days` parses the year
	# with arg_i64 and `days_to_date_str` emits it unpadded, so "999-01-01" round-trips —
	# and sorts ABOVE every real date under ORDER BY day DESC, which is the exact hazard
	# every caller of that guard exists to prevent. A rewrite that kept the round trip and
	# dropped the bound let `summary` anchor on year 999 and report it as as_of at exit 0.
	_ = sql!(an_db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('999-01-01', 30.0, 5.0, 5.0, 0.0);")
	check!("a year-999 day is refused, not accepted as canonical because it round-trips", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null"), "unreadable_daily_load_day"))?
	# ...and the OTHER definition of the rule agrees: `week add` and the stored-date
	# guards must hold the same bound, in one binary.
	check!("...and `week add` refuses the same year, so one rule means one answer", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' week add 999-01-01 endurance x y 2>/dev/null"), "bad_date"))?
	_ = sql!(an_db, "DELETE FROM daily_load WHERE day = '999-01-01';")
	_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (700,701);")
	_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 804; DELETE FROM activities WHERE id = 804;")
	_ = sh!("rm -rf '${an_home}'")
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = 'not-a-date';")
	# ...and the SEVENTH wrapped site, ReportSeason.roc, which nothing covered. It
	# goes HERE for a POSITION reason: a BLOB sorts above every TEXT value, so the
	# grouped walk reaches its group LAST, and `season` stops at the FIRST
	# unreadable date — any other bad date answers before the BLOB is projected,
	# and b_seed_analyze! carries four by design (four attempts to site the check
	# there were each vacuous). At this line every activity date is usable, and
	# that is asserted by the `activity 933` check below, which only passes while
	# 'garbage-da' is the LOWEST bad date present.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (953,'blob date','Ride','Ride',CAST(x'DEADBEEF' AS BLOB),3600);")
	check!("a BLOB activity date is refused by name on `season`, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date")?
	# The anti-vacuity half, and the half that makes the mutation bite: the code alone
	# would still read `unreadable_activity_date` if some OTHER row answered first, so
	# only naming the row proves the walk reached the BLOB group and decoded it.
	check!("...naming the BLOB row, which only a projection that reached it can do", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 953"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 953;")
	# ...and the SAME rule on the other date-parsing site. Absorbing this one
	# dropped the activity from sessions, polarization AND the threshold range
	# with no trace at exit 0 -- a silent wrong answer rather than a loud refusal.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (933,'bad date','Ride','Ride','garbage-date',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (933,40.0,300.0,3600,1);")
	bad_act = stride!(ctx.bin, ctx.home, ["season"])
	check!("a malformed activity date is refused, not absorbed", Str.contains(bad_act, "error") and !(Str.contains(bad_act, "blocks")))?
	check!("...naming the code, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date")?
	# THE point of the issue: a date is not something a caller can act on. The id is.
	check!("...and naming the ROW, so a caller can repair or delete it", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 933"))?
	# The quoted value, asserted — and asserted as a PREFIX claim. The query reads
	# `substr(start_local, 1, 10)`, so the message can only speak about the first ten
	# characters; it said "has start_local 'garbage-da'" and sent the user to a DELETE
	# matching zero rows. The daily_load arm quotes its column whole and has always been
	# asserted; this one was not, which is how the sentence stayed false.
	check!("...quoting the ten characters it actually read", Str.contains(strjq!(ctx, ["season"], ".error.message"), "start_local ('garbage-da')"))?
	# ...and the remedy is one stride has. `sync --all` replaces each row Strava lists
	# with Strava's copy, so it is conditional on Strava listing this one; no stride
	# command deletes a single activity, and the message says so instead of advising it.
	bad_msg = strjq!(ctx, ["season"], ".error.message")
	check!("...naming `stride sync --all` as the repair, conditional on Strava listing the activity", Str.contains(bad_msg, "`stride sync --all` replaces the row with Strava's copy if Strava still lists the activity"))?
	check!("...and stating that no command deletes one activity rather than advising a delete", Str.contains(bad_msg, "no stride command deletes a single activity") and !(Str.contains(bad_msg, "delete that row")))?
	# ...and PARSEABLE is not enough. "2026-3-01" parses fine and sorts after
	# every 2026-1x date, so it became ftp_end for its month AND its block and
	# published the threshold running backwards -- at exit 0, which is the
	# exact failure this round exists to prevent, arriving through the guard.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (934,'unpadded','Ride','Ride','2026-3-01T06:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (934,40.0,111.0,3600,1);")
	unpadded = stride!(ctx.bin, ctx.home, ["season"])
	check!("a non-canonical activity date is refused too", Str.contains(unpadded, "error") and !(Str.contains(unpadded, "blocks")))?
	check!("...with the same code as the unparseable one", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date")?
	# 934, not 933, and that is the assertion: both bad rows are in the table here, and
	# "2026-3-01T" sorts before "garbage-da" (ten-character prefixes — the query reads
	# substr(start_local, 1, 10), so those are the values compared), so the row named
	# must be the one the walk
	# actually met first. Naming a row that is merely bad, rather than the one that
	# stopped the run, sends the user to repair the wrong activity.
	check!("...naming the row the walk met FIRST, not merely a bad one", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 934"))?
	# ...and when the refused date is shared, the LOWEST id. The query groups by
	# (date, family), so one bad date can hold several rows and `example_id` has
	# to choose. MIN rather than any is what makes the answer reproducible — a
	# bug report that quotes a different id on every run is not a bug report.
	# With one row per group MIN, MAX and "whichever" are the same value, so
	# this needs a group of several.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (932,'same bad day','Ride','Ride','2026-3-01T06:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (932,40.0,111.0,3600,1);")
	check!("...and the LOWEST id when one bad date groups several rows", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 932"))?
	# ...and NOT the globally lowest id — the claim is easy to get backwards:
	# the grouping is (date, fam), so one bad date shared by a Run and a Ride is
	# TWO groups, and `fam` in the ORDER BY reaches "Ride" first — so 931, a Run
	# with a LOWER id on the same date, must NOT displace 932. The guarantee is
	# DETERMINISM, not global minimality: the same database names the same row
	# every time. Dropping `fam` from the ORDER BY hands the choice to SQLite;
	# dropping it from the GROUP BY makes the answer 931 and fails here.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (931,'same day other sport','Run','Run','2026-3-01T06:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (931,40.0,111.0,3600,1);")
	check!("...and a lower id in a later-sorting family does not displace it", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 932"))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 931; DELETE FROM activities WHERE id = 931;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 932; DELETE FROM activities WHERE id = 932;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 934; DELETE FROM activities WHERE id = 934;")
	# CONSTRUCTED, not a literal: these checks only work because the bad day
	# outranks every fixture day under byte order, and daily_load's max day is
	# roughly TODAY — a hardcoded '2026-3-05' stops outranking anything on 1 Jan
	# 2027, and the checks then go red by the command SUCCEEDING, which reads as
	# the guard being broken. Next year with an unpadded month is always
	# non-canonical and always above any current-year day; the shortcuts both
	# fail (unpadded month of today breaks every December, unpadded day works
	# only on the 1st-9th).
	late_day = "${Str.trim(sh!("TZ=${ctx.tz} date -v+1y +%Y 2>/dev/null || TZ=${ctx.tz} date -d '1 year' +%Y"))}-1-05"
	# asserted, not assumed: both properties this fixture depends on. The comparison runs
	# in SQL because Str has no ordering in Roc — and byte order is the property under
	# test anyway, so doing it in SQLite is the honest place for it.
	check!("the constructed day is non-canonical and really does sort above every fixture day", !(Str.contains(late_day, "-01-")) and Str.trim(sql!(ctx.db, "SELECT CASE WHEN '${late_day}' > COALESCE((SELECT MAX(day) FROM daily_load),'') THEN 'yes' ELSE 'no' END;")) == "yes")?
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('${late_day}', 30.0, 5.0, 5.0, 0.0);")
	unpadded_day = stride!(ctx.bin, ctx.home, ["season"])
	check!("a non-canonical daily_load day is refused too", Str.contains(unpadded_day, "error") and !(Str.contains(unpadded_day, "span_weeks")))?
	check!("...with the daily_load code, not the activity one", strjq!(ctx, ["season"], ".error.code") == "unreadable_daily_load_day")?
	check!("...quoting the day it refused", Str.contains(strjq!(ctx, ["season"], ".error.message"), "'${late_day}'"))?
	# ...and so do the other two, which is what "close the class" has to mean: both
	# were guarded with `date_str_to_days` alone, which ACCEPTS "2026-3-05" — and
	# the non-canonical day is the dangerous one, since `ORDER BY day DESC` is a
	# string sort and "2026-3-05" beats every "2026-08-xx". Measured pre-fix on
	# this value: summary reported as_of 2026-3-05 and compare published an
	# all-zero window, both exit 0, while season refused — half the class open
	# inside the sentence declaring it closed.
	check!("...and so does `summary`, on the non-canonical day and not just the unparseable one", strjq!(ctx, ["summary"], ".error.code") == "unreadable_daily_load_day")?
	check!("...and `compare` too, rather than anchoring on a day that sorts last", strjq!(ctx, ["compare", "month"], ".error.code") == "unreadable_daily_load_day")?
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = '${late_day}';")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 933; DELETE FROM activities WHERE id = 933;")
	# A CONTROLLED block, because the fixture's own data does not discriminate:
	# "end_date is not in the future" and "ftp_family is non-empty" both hold
	# even with the end date at the week end and the family picked by highest
	# threshold instead of most sessions. 2010-01-04 is a Monday; the last
	# training day is Thursday the 7th, so a block ending on its calendar week
	# would report the 10th.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('2010-01-04', 50.0, 5.0, 5.0, 0.0), ('2010-01-07', 50.0, 5.0, 5.0, 0.0);")
	# two Rides and one Rowing in that week; Rowing carries the HIGHER threshold,
	# so picking by threshold rather than by session count names the wrong sport
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (911,'probe ride a','Ride','Ride','2010-01-04T06:00:00Z',3600),(912,'probe ride b','Ride','Ride','2010-01-07T06:00:00Z',3600),(913,'probe row','Rowing','Rowing','2010-01-07T09:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,pi_moderate_s,pi_hard_s,z1_s,z2_s,z3_s,z4_s,z5_s,metrics_rev) VALUES (911,25.0,200.0,3000,400,200,0,0,0,0,0,1),(912,25.0,210.0,3000,400,200,0,0,0,0,0,1),(913,25.0,400.0,3000,400,200,0,0,0,0,0,1);")
	check!("a block ends on its last TRAINING day, not its last calendar week", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].end_date")) == "2010-01-07")?
	check!("the threshold names the family with the most sessions, not the highest number", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].ftp_family")) == "Ride")?
	check!("and reports that family's own range", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].ftp_hi")) == "210")?
	check!("the probe block counts activities, not days", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].sessions")) == "3")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (911,912,913); DELETE FROM activities WHERE id IN (911,912,913); DELETE FROM daily_load WHERE day IN ('2010-01-04','2010-01-07');")
	# The month FTP is chronological, not a min/max under chronological names: a
	# min/max makes every month non-decreasing BY CONSTRUCTION, so a falling
	# threshold would render as a rise. The probe forces a fall, which is
	# impossible to produce from a min/max.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,sport_family,start_local,moving_time) VALUES (931,'ftp high','Ride','Ride','2010-03-02T06:00:00Z',3600),(932,'ftp low','Ride','Ride','2010-03-20T06:00:00Z',3600);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (931,40.0,300.0,3600,1),(932,40.0,250.0,3600,1);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('2010-03-02',40.0,5.0,5.0,0.0),('2010-03-20',40.0,5.0,5.0,0.0);")
	check!("a month whose threshold FELL reports start > end", strjq!(ctx, ["season"], "[.data.months[] | select(.month == \"2010-03\")] | .[0] | (.ftp_start == 300 and .ftp_end == 250)") == "true")?
	# ...and the unordered range still reports the same two numbers the other way
	check!("...while lo/hi stay unordered", strjq!(ctx, ["season"], "[.data.months[] | select(.month == \"2010-03\")] | .[0] | (.ftp_lo == 250 and .ftp_hi == 300)") == "true")?
	# blocks were already correct; pin them so the two paths cannot diverge again
	check!("the block covering it agrees", strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date <= \"2010-03-02\" and .end_date >= \"2010-03-20\")] | .[0] | (.ftp_start == 300 and .ftp_end == 250)") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (931,932); DELETE FROM activities WHERE id IN (931,932); DELETE FROM daily_load WHERE day IN ('2010-03-02','2010-03-20');")
	check!("a known FTP range names its sport family", strjq!(ctx, ["season"], "[.data.blocks[] | select(.ftp_known and (.ftp_family | length == 0))] | length == 0") == "true")?
	# the boundary rule, end to end: insert a training day two clear weeks after
	# the last one and the block COUNT must rise by exactly one — asserted as an
	# equality against before+1, so "two new blocks" fails here too
	season_before = Str.trim(strjq!(ctx, ["season"], ".data.blocks | length"))
	last_day = Str.trim(strjq!(ctx, ["season"], ".data.blocks | last | .end_date"))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES (date('${last_day}', '+21 days'), 55.0, 10.0, 10.0, 0.0);")
	# `== before + 1`, not `!= before`: strjq! swallows stderr, so a crashed binary
	# yields "" — which satisfies any inequality and made this pass on a dead engine.
	check!("a gap of two clear weeks opens a new block", Str.trim(strjq!(ctx, ["season"], ".data.blocks | length == (${season_before} + 1)")) == "true")?
	# ...and a day only ONE week later joins the block instead of opening one
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = date('${last_day}', '+21 days');")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES (date('${last_day}', '+7 days'), 55.0, 10.0, 10.0, 0.0);")
	check!("a single week off does NOT open a block", Str.trim(strjq!(ctx, ["season"], ".data.blocks | length")) == season_before)?
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = date('${last_day}', '+7 days');")
	# A zero-load day is ABSENCE, not a light week -- daily_load carries rest
	# days so CTL can decay, and counting them as training would erase every
	# gap. Asserting "the count did not change" after inserting a lone zero day
	# proves nothing: it does not change under either rule. The discriminating
	# shape puts the zero week INSIDE what is otherwise a two-week gap --
	# absence keeps the split, training bridges it into one block.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES (date('${last_day}', '+7 days'), 0.0, 10.0, 10.0, 0.0);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES (date('${last_day}', '+21 days'), 55.0, 10.0, 10.0, 0.0);")
	check!("a zero-load week does not bridge a gap", Str.trim(strjq!(ctx, ["season"], ".data.blocks | length == (${season_before} + 1)")) == "true")?
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day IN (date('${last_day}', '+7 days'), date('${last_day}', '+21 days'));")
	check!("season is back to its original block count", Str.trim(strjq!(ctx, ["season"], ".data.blocks | length")) == season_before)?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${sch_done}, ${sch_open});")
	# ...and the validator is not a rubber stamp: each mutation MUST be caught,
	# or "conforms" above would mean nothing (a validator that passes everything
	# passes everything).
	mutate! = |filter| Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' summary | jq '.data | ${filter}' | jq -r --slurpfile schema schemas/v3/summary.json -f tools/validate.jq 2>&1"))
	check!("validator catches a MISSING required key", Str.contains(mutate!("del(.as_of)"), "missing required key"))?
	check!("validator catches a WRONG type", Str.contains(mutate!(".form_tsb = \"x\""), "expected number"))?
	check!("validator catches an UNDECLARED key (payload drift)", Str.contains(mutate!(".surprise = 1"), "absent from the schema"))?
	check!("validator catches a bad ENUM value", Str.contains(mutate!(".form_state = \"vibing\""), "not in enum"))?
	# the validator reads a documented SUBSET, and anything outside it is
	# silently ignored — so this is a WHITELIST over schema positions, not a
	# denylist of keywords. The case that matters: `additionalProperties: false`
	# is what a JSON-Schema-literate contributor writes instead of the house
	# `additionalKeys: false`; it looks right and would turn drift detection off.
	check!("schemas stay inside the validator's subset", Str.trim(sh!("for f in schemas/v3/*.json; do jq -r -f tools/schema-lint.jq \"$f\" 2>&1; done")) == "")?
	check!("...and the linter catches the dangerous look-alike", Str.contains(sh!("echo '{\"type\":\"object\",\"additionalProperties\":false}' | jq -r -f tools/schema-lint.jq 2>&1"), "additionalProperties"))?

	# keep later fixture-sensitive checks honest: remove the interval ride again
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id=103; DELETE FROM activity_metrics WHERE activity_id=103; DELETE FROM streams WHERE activity_id=103; DELETE FROM activities WHERE id=103;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("form_delta_known is false on a short history", strjq!(ctx, ["summary"], ".data.form_delta_known") == "false")?
	# the verdict NAMES the state and stops prescribing. Asserting the absence of the
	# old advice AND the presence of the label, so it cannot pass by the line disappearing.
	check!("form_band_days is a number", strjq!(ctx, ["summary"], ".data.form_band_days | type") == "number")?
	# The TYPE check alone is satisfied by a stub: a hard-coded `form_band_days:
	# 0` satisfies it, and band_days_phrase suppresses 0, so the feature could
	# be fully disconnected from days_in_band. The fixture's daily_load runs
	# consecutive days ending today, so a real streak is >= 1 — pin that it is
	# WIRED, and that the capped flag is a genuine boolean rather than another
	# stringified tag.
	check!("...and is wired to a real streak, not a stub", str_to_i64(strjq!(ctx, ["summary"], ".data.form_band_days")) >= 1)?
	check!("...with a boolean capped flag beside it", strjq!(ctx, ["summary"], ".data.form_band_days_capped | type") == "boolean")?
	summary_verdict = stride_human!(ctx.bin, ctx.home, ["summary"])
	# "→ form " — the ARROW is what makes this the verdict line. Plain "form " also
	# matches the header row above it ("fitness (CTL): ... form (TSB): ..."), so a plain
	# match passes even with the entire verdict deleted — exactly what this check exists
	# to prevent.
	check!("the verdict still names the state", Str.contains(summary_verdict, "→ form "))?
	check!("...and no longer prescribes training", !(Str.contains(summary_verdict, "favor easy work")) and !(Str.contains(summary_verdict, "good day for")))?
	check_near!("...and the delta itself is an honest 0", sfloat(strjq!(ctx, ["summary"], ".data.form_delta_7d")), 0.0, 0.001)?
	# reuses summary_verdict above rather than running `summary` a second time — one
	# invocation, several assertions about the same output
	check!("...and omits the week-ago clause when the trend is unknown", !(Str.contains(summary_verdict, "week ago")))?
	# power ride NP 200 @ derived FTP 190 => TSS ~110.8; its 21-min companion ~40; HR row ~55 => ~206
	check_near!("28d tss ~206 (111 + 40 power, 55 hr)", sfloat(strjq!(ctx, ["summary"], ".data.last_28d.tss")), 205.8, 1.0)?
	mp = sfloat(strjq!(ctx, ["summary"], ".data.last_28d.measured_pct"))
	check!("measured_pct ~73 (68..78)", mp >= 68.0 and mp <= 78.0)?
	# FTP is derived now (the config-FTP `stale` flag was removed )
	check_near!("derived FTP ~190 (best-20min 200 x 0.95)", sfloat(strjq!(ctx, ["summary"], ".data.ftp.estimated_ftp_w")), 190.0, 1.0)?
	check!("fitness_ctl > 0", sfloat(strjq!(ctx, ["summary"], ".data.fitness_ctl")) > 0.0)?
	check!("fatigue_atl > 0", sfloat(strjq!(ctx, ["summary"], ".data.fatigue_atl")) > 0.0)?
	Ok({})
}

# ── ADR 0007: analyze narrates progress on STDERR, and stdout stays byte-identical.
# Both streams are captured SEPARATELY here — each run redirects stderr and stdout to
# its OWN file (`2>'…err' >'…out'`) — because the point of the ADR is that the two
# never mix, and asserting that needs them held apart rather than interleaved.
b_narration! : Ctx => Try({}, _)
b_narration! = |ctx| {
	# Each capture gets its OWN forced invalidation, and each mode is run ONCE with
	# both streams saved to files. Re-running analyze per assertion quietly breaks
	# them: the first run rescores everything, so every later run has nothing pending
	# and narrates nothing — "machine mode emits no carriage returns" passes for the
	# wrong reason. One run, one capture, several assertions.
	ej = "${ctx.home}/narr-json.err"
	eh = "${ctx.home}/narr-human.err"
	oj = "${ctx.home}/narr-json.out"
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>'${ej}' >'${oj}'")
	narr_j = sh!("cat '${ej}'")
	check!("analyze narrates its scoring progress on stderr, the label in its column", Str.contains(narr_j, "scoring             "))?
	check!("analyze narrates the daily_load rebuild", Str.contains(narr_j, "rebuilding daily load"))?
	# a carriage return is garbage in a CI log, so machine mode must never emit one
	check!("machine-mode narration has no carriage returns", !(Str.contains(narr_j, "\r")))?
	# ...while human mode DOES redraw in place, and draws the bar with the table glyph
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' analyze 2>'${eh}' >/dev/null")
	narr_h = sh!("cat '${eh}'")
	check!("human narration draws the bar", Str.contains(narr_h, "█") or Str.contains(narr_h, "░"))?
	check!("human narration redraws in place", Str.contains(narr_h, "\r"))?
	# the contract that matters: narration NEVER reaches stdout, so machine consumers and
	# golden fixtures are untouched. stdout must still be exactly the envelope — asserted
	# on the SAME run whose stderr carried the narration above.
	out_only = Str.trim(sh!("cat '${oj}'"))
	# "nothing else" has to mean it: starts_with + "no scoring" would still accept any
	# amount of text appended AFTER the envelope. Pin both ends and the line count, so a
	# stray line anywhere in stdout fails rather than sneaking past on a substring miss.
	check!(
		"stdout carries the envelope and nothing else",
		Str.starts_with(out_only, "{\"schema_version\"")
			and Str.ends_with(out_only, "}")
			and List.len(Str.split_on(out_only, "\n")) == 1
			and !(Str.contains(out_only, "scoring"))
			and !(Str.contains(out_only, "rebuilding")),
	)?
	Ok({})
}

# ── zone + metrics_rev auto-invalidation. Config-FTP invalidation was removed
# (FTP is derived, not set); the derived-FTP recompute path is covered by
# b_seed_analyze!'s "computes 3 with the companion" convergence. ─────────────────────────────────────────
b_invalidation! : Ctx => Try({}, _)
b_invalidation! = |ctx| {
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max", "140"])
	check!("zone change recomputes all", strjq!(ctx, ["analyze"], ".data.computed") == "3")?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "hr_z2_max", "153"])
	check!("restoring zone recomputes again", strjq!(ctx, ["analyze"], ".data.computed") == "3")?
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
	check!("metrics_rev change recomputes all", strjq!(ctx, ["analyze"], ".data.computed") == "3")?
	rev = Str.trim(sql!(ctx.db, "SELECT DISTINCT metrics_rev FROM activity_metrics;"))
	check!("recomputed rows carry one nonzero rev", rev != "" and rev != "0" and !(Str.contains(rev, "\n")))?
	# a statement SQLite answers by ending the transaction itself leaves the
	# explicit ROLLBACK nothing to end; the error analyze reports must still
	# name the cause, and the rows it could not rewrite keep their values
	_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0; CREATE TRIGGER boom BEFORE INSERT ON activity_metrics BEGIN SELECT RAISE(ROLLBACK, 'boom: the original error'); END;")
	check!("an error that ended the transaction itself is the one analyze reports", Str.contains(strjq!(ctx, ["analyze"], ".error.message"), "boom: the original error"))?
	check!("...and the rows it could not rewrite keep their previous values", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE metrics_rev = 0;")) == "3")?
	_ = sql!(ctx.db, "DROP TRIGGER boom;")
	check!("...until an analyze that can write recomputes them", strjq!(ctx, ["analyze"], ".data.computed") == "3")?
	Ok({})
}

## The `schema` field's VALUE, checked by running each form. Its own scenario, and
## registered LATE, because it has to run where the fixture has data: sitting inside
## b_init_config! it validated only the seven commands that succeed on an empty database,
## and neither `pz` nor `stats` was among them — so pointing either at the wrong existing
## schema passed.
b_command_schemas! : Ctx => Try({}, _)
b_command_schemas! = |ctx| {
	# Not merely that the file exists — both prior checks pass with `pz` pointed at
	# activities.json. Of the six fields, `schema` was the purely asserted one, and
	# a wrong-but-existing filename looks exactly like a right one.
	# Driven from the TABLE, so the value is verified by the same act that
	# validates the payload; only argument-free forms that succeed are validated
	# (an error envelope conforms to no success schema).
	# READ-ONLY and OFFLINE, both stated: filtering on `mutates` alone excludes the
	# networked forms only because auth and sync both write today — and the first
	# version swept in `init` and `sync`, one writing to the fixture, one reaching
	# for the network from the offline driver.
	schema_mismatch = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.schema != \"\") | select(.mutates == false) | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | \"\\([.name] + [.args[] | select(.required) | .example] | join(\" \"))\\t\\(.schema)\"' | while IFS=$'\\t' read -r n sc; do out=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $n 2>/dev/null); echo \"$out\" | jq -e '.data' >/dev/null 2>&1 || continue; bad=$(echo \"$out\" | jq '.data' | jq -r --slurpfile schema schemas/v3/$sc -f tools/validate.jq 2>&1 | head -1); [ -z \"$bad\" ] || echo \"$n->$sc\"; done | tr '\\n' ' '"))
	check!("every form's payload conforms to the schema the TABLE names for it (bad: ${schema_mismatch})", schema_mismatch == "")?
	# ...and that loop validated a real number of forms rather than skipping them
	# all: `validated != "0"` cannot see 15 selected vs 13 validated, and the
	# `|| continue` drops any erroring form, so its schema goes unverified. FOUR
	# legitimate skips, pinned by NAME rather than absorbed into a count: `viz`
	# (its payload exists only after a window publish, and b_viz_caps! drops its
	# seeded tables so this driver stays in the window-never-ran state), `reps`
	# (no detected intervals here), `tte 300` (no CP fit) and `tte pace 4:10/km
	# Run` (no CS fit). Both tte forms are validated with a fit by b_tte_families!.
	schema_skipped = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.schema != \"\") | select(.mutates == false) | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | ([.name] + [.args[] | select(.required) | .example] | join(\" \"))' | while read -r n; do HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $n 2>/dev/null | jq -e '.data' >/dev/null 2>&1 || printf '%s ' \"$n\"; done"))
	check!("...and the only forms with no payload to validate are the four that legitimately have none (got: ${schema_skipped})", schema_skipped == "viz tte 300 tte pace 4:10/km Run reps")?

	# ── args arity, both bounds — the only dimension of the six with no
	# derivation check. Both probes run against a THROWAWAY COPY (`week add`
	# writes). Networked forms are excluded — filling `sync`'s arguments would
	# reach Strava from the OFFLINE driver; their arity is unchecked here. UPPER
	# bound: filling every declared argument must not be a usage error —
	# otherwise the table can advertise an argument the parser refuses.
	arity_probe = "${ctx.home}/.arity-probe"
	_ = sh!("rm -rf '${arity_probe}' && mkdir -p '${arity_probe}' && cp -R '${ctx.home}/.stride' '${arity_probe}/.stride'")
	# A LITERAL argument is passed verbatim, and that is now `example_of`'s job rather than
	# this jq's: a literal is its own example, so `sync --all` and `week all` come
	# back as themselves without a literal-vs-placeholder branch here.
	fill = "| .example"
	over = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.example != \"\") ${fill}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
	check!("filling every argument the table declares is never a usage error (bad: ${over})", over == "")?
	# ...and the line it built really did fill EVERY declared argument, pinned
	# by name where it legitimately cannot: the filter drops args with an empty
	# example, so a declared argument can vanish from the invocation silently
	# and a phantom argument would go unnoticed. An explicit exception list
	# rather than a silent drop: `progress` and `reps` are the two legitimate
	# ones (optional `<YYYY-MM-DD>`, not statically knowable).
	dropped = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | select([.args[] | select(.example == \"\")] | length > 0) | .name' | sort | tr '\\n' ' '"))
	check!("...and only two forms have an argument the fill must drop (got: ${dropped})", dropped == "progress reps")?
	# ── the ARITY bounds for EVERY non-network form, using a junk token.
	# The tension dissolves on one observation: `usage` is an ARITY verdict, not a
	# VALUE verdict — a token satisfying nothing still separates the bounds
	# (`activity x` -> activity_not_found; `activity x x` -> usage; likewise
	# complete/rate/skip/import). `usage` appears at declared-arity+1 and never at
	# or below it, so both bounds AND phantom protection are recoverable without
	# inventing a satisfying value; the requirement that a value SATISFY its
	# argument belongs to `badex`, the schema sweep and the mutation sweep.
	# Without this, a phantom optional argument on the five unknowable-arg forms
	# was invisible to every check in this file — the declared argument list not
	# corresponding to the parser.
	junk = "| .name | \"x\""
	phantom = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | [.name] + [.args[] ${junk}] + [\"x\"] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
	check!("one argument PAST what the table declares is always a usage error (bad: ${phantom})", phantom == "")?
	# ...and the LOWER bound, which is what actually catches a phantom: exactly the declared
	# count must NOT be a usage error. Without it, declaring one argument too many just
	# shifts both probes up together — `complete <session_id> <activity_id> <since>` makes
	# this build `complete x x x x`, still usage, still green, while `complete x x x` (the
	# arity the table now advertises) answers usage and nothing asks.
	shortfall = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | [.name] + [.args[] ${junk}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
	# FIVE named exceptions, because for these the parser validates the VALUE at parse
	# time, so `usage` there is a value verdict rather than an arity one — which is the
	# limit of the observation this whole block rests on. `viz tick` declares the literal
	# `--no-ack` and refuses anything else; `test` declares the literal `--apply-zones`
	# the same way; `week` declares the literal `all`; `reps` and `review` refuse a
	# non-date; `progress` has dedicated `asc`/`desc` arms and refuses a second token
	# that is neither. Pinned by name so a seventh is a line in the diff rather than a
	# silent member.
	check!("...and exactly what the table declares is never one, bar the six that parse-check their value (got: ${shortfall})", shortfall == "test x x x|viz tick x|review x|progress x x|reps x|week x|")?
	# ...and one REQUIRED argument short is always a usage error, which the total-
	# driven bounds cannot see: flipping an optional to required leaves both
	# unmoved — and declaring `complete <activity_id>` required erases
	# `CompleteRest`, a named constructor with its own parse arm and declared
	# code. NO exception list: every form with a required argument answers
	# `usage` one short — being one shy is unambiguously an arity fact in a way
	# that being one over is not.
	required_short = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required)] | length > 0) | [.name] + [.args[] | select(.required) ${junk}][1:] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
	check!("one REQUIRED argument short is always a usage error (bad: ${required_short})", required_short == "")?
	# ...and exactly R required arguments is NEVER a usage error — the other
	# half: `usage@R-1` pins only "the minimum is at least R", so
	# UNDER-declaring R moves the probe away from the boundary. Flipping skip's
	# `req(<reason>)` to opt leaves the total at 3 (both total-driven bounds
	# unmoved) and drops R to 1, so without this half the table could publish
	# exactly the shape whose consequence is recording an activity id as the
	# REASON. Bracketing R from both sides is also the only derived statement
	# that the R-arity form is REACHABLE (`CompleteRest`, `Skip`) — .args
	# records counts, not which arity belongs to which constructor.
	#
	# No exception list: at exactly R every non-network form answers a VALUE
	# verdict, not an arity one. The safety against mutating commands is NOT the
	# junk token alone: R=0 forms run bare, and `analyze` DOES write — those are
	# covered by the SANDBOX. A future mutating command with no required args
	# gets run for real. Endpoint-bracketing suffices only because every
	# accepted-arity set is CONTIGUOUS; nothing here asserts contiguity.
	required_exact = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | [.name] + [.args[] | select(.required) ${junk}] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] && echo \"$line\"; done; true; } | tr '\\n' '|'"))
	check!("...and exactly its required arguments is never a usage error (bad: ${required_exact})", required_exact == "")?
	check!("...and there were forms to test it on", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.network == false)] | length'")) != "0")?
	# ...and every declared example is a value the binary ACCEPTS, which the checks
	# above cannot tell (they assert not-usage, and every `bad_*` rejection passes
	# that): three examples corrupted at once left `just test` and `schema-check`
	# green while the binary refused the published value. The `example_of` expects
	# pin the DERIVED half; ten of twelve examples are hand-written and were
	# pinned by nothing — one already wrong (`<export.zip|dir>` derived to a
	# relative path this sweep would have executed against a probe db).
	# The rejected set, not just `usage`: a rejection is a rejection whichever
	# code carries it, and the import codes are here by measurement.
	# HAND-MAINTAINED — the one non-derived thing here: telling "argument
	# unusable" from "database has nothing to say" would need a `kind` per declared
	# error code, which the contract does not carry.
	badex = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + [.args[] | select(.example != \"\") | .example] | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); case \"$code\" in usage|bad_*|unknown_command|unknown_key|derived_key|unzip_failed|empty_csv|no_activities_csv) echo \"$line -> $code\" ;; esac; done; true; } | tr '\\n' '|'"))
	check!("every example the table declares is a value the binary accepts (bad: ${badex})", badex == "")?
	# LOWER bound: one FEWER than the declared required count must BE a usage error.
	# Declaring an optional argument required is the mutation this catches — and it is
	# worse than it looks, because the schema loop selects on "no required args", so
	# marking one required drops a form out of validation entirely and `schema_skipped`
	# never mentions it, since that only reports forms selected and then errored.
	under = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | select(.network == false) | select([.args[] | select(.required)] | length > 0) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0) | [.name] + ([.args[] | select(.required) ${fill}] | .[0:-1]) | join(\" \")' | { while read -r line; do code=$(HOME='${arity_probe}' STRIDE_FORMAT=json '${ctx.bin}' $line 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" = \"usage\" ] || echo \"$line\"; done; true; } | tr '\\n' '|'"))
	check!("...and one short of the required count always is (bad: ${under})", under == "")?
	check!("...with forms on both sides of that, so neither swept nothing", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[] | select(.required)] | length > 0) | select([.args[] | select(.required) | select(.example == \"\")] | length == 0)] | length'")) != "0")?
	# The NETWORK forms, which both probes skip, are pinned as a value rather than probed:
	# reaching them couples this check to the mock and loses the purely-offline property.
	# `sync --all` is a parser path the literal-argument check above verifies, `auth` takes
	# nothing, and `setup`'s one placeholder (`<key=value>`) is walked against the mock by
	# the sync driver. A new placeholder on any of them changes this string.
	netargs = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select(.network) | \"\\(.name)[\\([.args[].name] | join(\",\"))]\"] | sort | join(\"|\")'"))
	check!("the networked forms declare exactly their pinned arguments (got: ${netargs})", netargs == "auth[]|setup[<key=value>]|sync[--all]")?
	# ORDERING: required arguments must form a PREFIX. Both probes verify the
	# required COUNT, neither its position, so swapping a required and an optional
	# preserves both counts and passes. Not only a contract lie:
	# schemas/v3/commands.json states "required ones first" and THREE probes build
	# command lines with `select(.required)`, which silently drops an optional
	# sitting between required ones — asserting it makes those three sound rather
	# than lucky.
	# `!= (sort | reverse)` IS "required ones form a prefix". Asking whether the
	# first optional precedes the first required misses
	# `[req, opt, req]` — the one arg mutation whose consequence is a silent WRONG
	# WRITE: declaring skip's reason optional makes `stride skip 1 12345` record
	# 12345 as the REASON at exit 0 with no substitute link. jq orders false <
	# true, so this is locale-independent.
	misordered = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[].required] | . != (sort | reverse)) | .name] | join(\"|\")'"))
	check!("required arguments form a prefix — no optional one precedes a required one (bad: ${misordered})", misordered == "")?
	check!("...and there were forms with required arguments to order", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '[.data.commands[] | select([.args[] | select(.required)] | length > 0)] | length'")) != "0")?
	# The OTHER array: every field of `commands` is derived, and `flags` sits
	# beside it — same .data, same schema, same agent — so it is checked too: a
	# listed flag that answers unknown_command would otherwise pass. A listed
	# flag must be EITHER accepted bare OR a literal argument of some form;
	# literal arguments are already verified against the parser above, so this
	# leans on that. `--all` is the second case. No exception list.
	flag_dir = "${ctx.home}/.flags"
	_ = sh!("rm -rf '${flag_dir}' && mkdir -p '${flag_dir}' && HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.commands[] | . as $c | .args[]? | select(.name|test(\"^<\")|not) | .name' | LC_ALL=C sort -u > '${flag_dir}/literals'")
	unaccounted_flags = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.flags[]' | while read -r fl; do code=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' $fl 2>/dev/null | jq -r '.error.code // \"ok\"'); [ \"$code\" != \"unknown_command\" ] && continue; grep -qx -- \"$fl\" '${flag_dir}/literals' && continue; printf '%s ' \"$fl\"; done"))
	check!("every flag the table advertises is one the binary accepts (bad: ${unaccounted_flags})", unaccounted_flags == "")?
	check!("...and there were flags to check", Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' 2>/dev/null | jq -r '.data.flags | length'")) != "0")?
	_ = sh!("rm -rf '${flag_dir}'")
	_ = sh!("rm -rf '${arity_probe}'")
	Ok({})
}

## The closed agent loop: observe state, write intent, reconcile against real
## training, observe again — with the reconciliation reflected.
##
## Every leg of this is already covered by a per-command check. What is NOT covered, and
## what this exists for, is that the legs COMPOSE: that completing a session moves
## adherence in the direction it should, that the history row and the open-session list
## agree afterwards, and that a count derived from a DIFFERENT query moves with them. A
## per-command test cannot see a break there, because each payload is individually
## correct while the pair contradicts.
##
## Every expectation is computed from a baseline read at the top rather than hardcoded,
## so the scenario asserts DELTAS. Hardcoding would make it a second, weaker copy of the
## per-command checks and would rot the first time an earlier scenario adds a session.
b_agent_loop! : Ctx => Try({}, _)
b_agent_loop! = |ctx| {
	pj! = |q| Str.trim(strjq!(ctx, ["plan"], q))
	# The loop needs an activity NOT already telling another session's story: a completion
	# is permanent, and the fixture's 101 is linked by an earlier scenario. Seeded here
	# rather than borrowed, so this scenario does not depend on which activities earlier
	# ones happened to leave free — that dependency is invisible until it breaks, and it
	# broke on the first run of this test. Dated d2, one day AFTER the session it will be
	# completed against, so `completed_on` can be told apart from `target_date`.
	# Id 9220 is clear of the fixture's range and is deleted at the end.
	#
	# Dated d2 while the session below targets d1 — DELIBERATELY different days. With both
	# on the same date, `completed_on` could not tell "the date of the activity it was
	# completed against" from "the session's own target date", and the assertion that it
	# comes from the activity would have passed against either. Found by asking what
	# mutation it would catch, which was none.
	# Read BEFORE the seed as well as after: the cleanup deletes the probe activity, so
	# the state to return to is the one from before it existed, not the baseline the
	# deltas are measured against. Getting that wrong is a check that fails on its own
	# tidying rather than on anything the loop did.
	pre_unplanned = str_to_i64(Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities")))
	# ...and the same for planned, read before the BYSTANDER below exists. `base_planned`
	# is read after it, so it cannot answer "did this scenario put the plan back": the
	# bystander is a row this scenario created and must therefore remove. The end-state
	# check compares against this.
	pre_planned = str_to_i64(Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.planned")))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9220,'agent loop ride','Ride','${ctx.d2}T07:00:00Z',3600,25000,190,190,145);")
	# A BYSTANDER open session, created before the baselines so every delta
	# below is unaffected by it. It exists for one assertion, after the
	# completion: that the list still holds it.
	#
	# Without it the loop's own session is the ONLY open one when it completes,
	# and the check that it disappeared is `index(sid) == null` — which is also
	# what an EMPTY list returns, so filtering every row out of `open_p` once a
	# session is done would pass. An agent reading `plan` would see no open
	# sessions and conclude the week was finished.
	#
	# This failure shape is specific to negative membership. The plan_history
	# checks compare against non-empty expected values, so an emptied history
	# fails on its own. `index(...) == null` is the one that degenerates, and it
	# degenerates silently.
	#
	# Its OWN day, five back. `week add` revises rather than inserts when the
	# date already has an OPEN session — `plan_add_checked!` looks up `WHERE
	# target_date = :date AND status = 'open'` and takes the existing id — so
	# the bystander cannot share d1 with the session under test, and cannot
	# share d2 either, where an earlier scenario leaves one open. Sharing a date
	# would make `sid_other == sid`, and "leaves the OTHER session alone" would
	# mean "leaves itself alone", which passes by construction. Changing the
	# TYPE does not help, because the lookup keys on the date alone.
	#
	# Computed here rather than borrowed from an earlier scenario's leftovers,
	# for the reason the probe activity above is seeded rather than borrowed:
	# that dependency is invisible until it breaks.
	d5 = Str.trim(sh!("TZ=${ctx.tz} date -v-5d +%F 2>/dev/null || TZ=${ctx.tz} date -d '5 days ago' +%F"))
	sid_other = Str.trim(strjq!(ctx, ["week", "add", "${d5}", "endurance", "agent loop bystander", "not the session under test"], ".data.id"))
	check!("the bystander session exists, so the removal check below has something to survive it", sid_other != "" and sid_other != "null")?
	# ── leg 0: observe ──────────────────────────────────────────────────
	# Baselines read AFTER the seed, so the deltas below are the loop's own and not the
	# seed's — unplanned_activities in particular counts this new row.
	base_planned = str_to_i64(pj!(".data.adherence_28d.planned"))
	base_completed = str_to_i64(pj!(".data.adherence_28d.completed"))
	base_open = str_to_i64(pj!(".data.adherence_28d.still_open"))
	base_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
	base_open_len = str_to_i64(pj!(".data.open_sessions | length"))
	base_skipped_plain = str_to_i64(pj!(".data.adherence_28d.skipped")) - str_to_i64(pj!(".data.adherence_28d.substituted"))
	base_hist_len = str_to_i64(pj!(".data.plan_history_28d | length"))
	# The invariant SKILL.md states to the coach, asserted before anything moves so a
	# later failure is attributable to this scenario rather than inherited.
	check!("the adherence identity holds at the start", base_planned == base_completed + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + base_open)?

	# ── leg 1: write intent ─────────────────────────────────────────────
	# Dated d1: inside the 28-day adherence window, and a DIFFERENT day from the probe
	# activity above, which is what lets `completed_on` prove it comes from the activity
	# rather than from the session's own target.
	sid = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "agent loop probe", "closing the loop"], ".data.id"))
	check!("the loop's session was created", sid != "" and sid != "null")?
	check!("...and appears in open_sessions", pj!("[.data.open_sessions[].id] | index(${sid}) != null") == "true")?
	check!("...and in plan_history_28d, as open", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .status]") == "[\n  \"open\"\n]")?
	check!("...raising planned by exactly one", str_to_i64(pj!(".data.adherence_28d.planned")) == base_planned + 1)?
	check!("...and still_open by exactly one", str_to_i64(pj!(".data.adherence_28d.still_open")) == base_open + 1)?
	check!("...while completed did not move — planning is not completing", str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed)?
	check!("...and both lists grew by one", str_to_i64(pj!(".data.open_sessions | length")) == base_open_len + 1 and str_to_i64(pj!(".data.plan_history_28d | length")) == base_hist_len + 1)?
	# The identity asserted where `still_open` is at its highest (4/0/2/2). Not
	# all four terms — `completed` is necessarily 0 in leg 1, and no point in this
	# scenario has all four non-zero. Correct and cheap, NOT load-bearing: every
	# delta check fires first. (An earlier claim that this was "the ONLY moment
	# still_open is non-zero" went stale when the bystander session moved all
	# three measurement points — a comment describing which assertions are weak
	# must be re-derived when the fixture moves.)
	check!("...and the adherence identity holds with still_open actually non-zero", str_to_i64(pj!(".data.adherence_28d.still_open")) > 0 and str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?

	# ── leg 2: reconcile against real training ──────────────────────────
	# Asserted, not fired and forgotten: if the link is REFUSED — the activity already told another
	# session's story, say — every delta below would compare against an unchanged payload
	# and the failures would point at the assertions rather than at the cause.
	done_out = stride!(ctx.bin, ctx.home, ["complete", sid, "9220"])
	# ...and it reports having replaced NOTHING, which is the zero direction of the replaced-activity report. Both
	# directions are needed in one place, because a field that is always 0 — or always the
	# activity — satisfies exactly one of them. The re-complete below is the other half.
	check!("...reporting that this first completion replaced nothing, as an INTEGER 0", strjq!(ctx, ["complete", "${sid}", "9220"], ".data.replaced_activity | tojson") == "0")?
	check!("the session completes against a real activity (got ${Str.trim(done_out)})", Str.contains(done_out, "\"activity\":9220") and Str.contains(done_out, "\"completed_session\":${sid}"))?
	# The assertions a per-command test cannot make, because each of these
	# payload fields is computed by a DIFFERENT query and only their agreement is the
	# contract.
	check!("completing removes the session from open_sessions", pj!("[.data.open_sessions[].id] | index(${sid})") == "null")?
	# ...and removes ONLY it. The line above cannot tell "sid was removed" from "the list
	# is empty" — `index()` returns null for both — and the loop's session would be the
	# only open one without the bystander seeded above.
	check!("...and leaves the OTHER open session alone, so an emptied list is not mistaken for a removal", pj!("[.data.open_sessions[].id] | index(${sid_other}) != null") == "true")?
	# ...and the two really are distinct rows. Without this the check above degrades to
	# "the session is still there" the moment anything makes `week add` return an existing
	# id, which is exactly what it did on the first attempt.
	check!("...which is a DIFFERENT session from the one just completed", sid_other != sid)?
	# `done`, not `completed` — the status enum is open|done|skipped. Pinned against the
	# schema's own vocabulary, which is what a coach branches on.
	check!("...but keeps it in plan_history_28d, now done", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .status]") == "[\n  \"done\"\n]")?
	# ...and the completion REPORTS what it replaced: `complete` on an
	# already-done session overwrites, so a mistyped SESSION id must not report
	# plain success while rewriting real history. Both directions in one place,
	# because either alone is satisfied by a constant: 0 on a first completion
	# here, the prior id on the re-complete below.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9222,'recomplete probe','Ride','${ctx.d2}T09:00:00Z',3600,21000,185,185,142);")
	recomp = strjq!(ctx, ["complete", "${sid}", "9222"], ".data.replaced_activity")
	check!("...and a RE-complete names the activity whose completion it just erased", recomp == "9220")?
	# ...and the erased id is RECORDED, not just reported — the whole point: the
	# payload named it and the human line printed the restore command, but the
	# record lived in one line of stdout, once. Asserted on the COLUMN and the
	# PAYLOAD, because they fail apart: a written-but-unpublished column is
	# unreachable by any consumer; a published-but-unwritten field reports 0
	# forever.
	check!("...and records it on the row rather than only in the payload", Str.trim(sql!(ctx.db, "SELECT COALESCE(superseded_activity_id,0) FROM planned_sessions WHERE id = ${sid};")) == "9220")?
	check!("...and publishes it, so a consumer can read it back a week later", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${sid}) | .superseded_activity_id] | join(\",\")") == "9220")?
	# ...and a FIRST completion records nothing, which is what NULLIF is for: an
	# unset completion reads as 0 through COALESCE, and storing 0 would claim a
	# completion was erased when there was none. Its own session — `sid` is
	# completed twice by now, so it can only show the overwrite direction. Its
	# OWN activity, which exists at this point: completing with a missing one is
	# refused and writes nothing, so the check would pass on a never-completed
	# session. Asserted on the COLUMN with `typeof`, not the payload: the
	# payload publishes COALESCE(...,0), so a payload check erases exactly the
	# distinction under test.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9231,'first-completion probe','Ride','${ctx.d2}T06:30:00Z',1800,9000);")
	fresh_sid = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "endurance", "first-completion probe", "r"], ".data.id"))
	fresh_out = stride!(ctx.bin, ctx.home, ["complete", fresh_sid, "9231"])
	check!("...and the probe session really completed (got ${Str.trim(fresh_out)})", Str.contains(fresh_out, "\"activity\":9231"))?
	check!("...while a session completed once has NULL superseded, not 0", Str.trim(sql!(ctx.db, "SELECT typeof(superseded_activity_id) FROM planned_sessions WHERE id = ${fresh_sid};")) == "null")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${fresh_sid}; DELETE FROM activities WHERE id = 9231;")
	# ...and re-completing with the SAME activity replaces nothing, which is the
	# whole content of the `prior != activity_id` clause and the only case that
	# separates it from a bare `prior`: on a FIRST completion `prior` is already
	# 0, so the zero direction cannot tell the two apart. This is the input
	# where they differ — without the clause, re-running the same command
	# reports the activity as having replaced ITSELF, which reads as history
	# lost when nothing changed.
	check!("...while re-completing with the SAME activity replaces nothing", strjq!(ctx, ["complete", "${sid}", "9222"], ".data.replaced_activity") == "0")?
	# ...and the RECORD that re-run did not make still stands: the COLUMN, not
	# the payload, is what a no-op re-run could damage. An unconditional write
	# would overwrite the genuine erased id with the current one, so the record
	# would survive a week of scrollback and die to a repeated command. This is
	# the only read of the column after that call.
	check!("...and the record that re-run did not make still stands", Str.trim(sql!(ctx.db, "SELECT COALESCE(superseded_activity_id,0) FROM planned_sessions WHERE id = ${sid};")) == "9220")?
	# ...on the HUMAN line as well, which the JSON assertion above does not
	# reach. The note's guard and its VALUE must both read `replaced`: guarding
	# on `prior != 0` while printing `replaced` keeps the payload correct and
	# makes the sentence read "(replacing activity 0, whose completion of this
	# session is now gone)". The other human assertion here fires on the
	# different-activity case, so this branch needs its own check.
	check!("...and the human line stays silent about it too", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", "${sid}", "9222"]), "replacing activity")))?
	check!("...while the human line says so too, not just the payload", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", "${sid}", "9220"]), "replacing activity 9222"))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9222; DELETE FROM activities WHERE id = 9222;")
	check!("...linked to the activity it was completed against", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .completed_activity_id]") == "[\n  9220\n]")?
	check!("...and dated by that activity, not by the session's target", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .completed_on]") == "[\n  \"${ctx.d2}\"\n]")?
	check!("...which is a different day from the target, so that check can tell them apart", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .target_date]") == "[\n  \"${ctx.d1}\"\n]")?
	# ...and its own CONTENTS: `open_sessions` has its session_type and detail
	# pinned, and `plan_history_28d` needs the same, or a bogus type and detail
	# on every history row would pass. These are the two fields an agent
	# branches on to describe what was actually done.
	check!("...carrying the type and detail it was created with, which nothing read before", pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .session_type]") == "[\n  \"endurance\"\n]" and pj!("[.data.plan_history_28d[] | select(.id == ${sid}) | .detail]") == "[\n  \"agent loop probe\"\n]")?
	# `d1` is today-3 and `d2` today-1 by construction, so they can never
	# coincide, and asserting that they differ could not fail. What makes the
	# check above discriminating is that completed_on is d2 while target_date is
	# d1.
	check!("...moving completed up by one", str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed + 1)?
	check!("...and still_open back down to where it started", str_to_i64(pj!(".data.adherence_28d.still_open")) == base_open)?
	check!("...while planned stays put — a completion is not a new plan", str_to_i64(pj!(".data.adherence_28d.planned")) == base_planned + 1)?
	# The strongest coherence assertion here: unplanned_activities comes from an entirely
	# separate query over `activities`, counting those NOT linked to any session. Linking
	# 9220 has to move it, and nothing in a per-command test relates the two.
	check!("...and the activity stops counting as unplanned, a fact from another query", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == base_unplanned - 1)?
	# ...and the OTHER link. `Plan.roc`'s unplanned query excludes activities
	# referenced by EITHER link, and this is the only check on the substitute half.
	# A substitution is `skip <id> "<reason>" <activity>`: the session did not happen, the
	# activity did, and it stops being unplanned just the same.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (9221,'agent loop substitute','Ride','${ctx.d2}T08:00:00Z',3600,20000,180,180,140);")
	sub_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
	sid2 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "agent loop substitute probe", "closing the other half"], ".data.id"))
	# Asserted, for the same reason the completion above is: `skip` has five refusal paths,
	# and every one of them leaves `unplanned` unchanged — so the next check would fail
	# pointing at the assertion rather than at the cause, which is what the comment twenty
	# lines above forbids. Fired and forgotten is house style elsewhere in this file; the
	# block that sets the stricter standard should not be the one breaking it.
	sub_out = stride!(ctx.bin, ctx.home, ["skip", sid2, "did something else instead", "9221"])
	check!("...the substitution is accepted, not refused (got ${Str.trim(sub_out)})", Str.contains(sub_out, "\"substitute_activity_id\":9221") and Str.contains(sub_out, "\"skipped_session\":${sid2}"))?
	# ...and a SKIPPED session is not in the actionable list: the removal check
	# bounds `open_sessions` from BELOW, this bounds it from above. The gap: one
	# token (`= 'open'` -> `<> 'done'`) puts every skipped session back in the
	# list an agent branches on, and nothing noticed — base_open_len absorbed the
	# phantoms, leg 1's +1 held, still_open comes from a different query.
	# Negative membership is safe only because the bystander keeps the list
	# non-empty; without it, `index == null` passes on an emptied list too. The
	# two checks hold each other up.
	check!("...and the skipped session is NOT in the actionable list", pj!("[.data.open_sessions[].id] | index(${sid2})") == "null")?
	# ...and the rows carry their own CONTENTS, not just the right ids: across the
	# suite `open_sessions` was only ever read as `[].id` or `| length`, and the
	# schema pins types without patterns — replacing every row's target_date,
	# session_type and detail with garbage was exit 0. Those fields are exactly
	# what an agent branches on to decide what to do today.
	check!("...and the open row carries its own fields, not just its id", pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .target_date]") == "[\n  \"${d5}\"\n]")?
	check!("...including the type and detail it was created with", pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .session_type]") == "[\n  \"endurance\"\n]" and pj!("[.data.open_sessions[] | select(.id == ${sid_other}) | .detail]") == "[\n  \"agent loop bystander\"\n]")?
	check!("...and a SUBSTITUTED activity stops counting as unplanned too", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == sub_unplanned - 1)?
	# Named for what it asserts: that the PLAIN-skip count did not move. The new
	# skip is a substitution, so `skipped` and `substituted` must rise together.
	# The completed half is pinned by the checks above.
	check!("...and the plain-skip count is unmoved, so the new skip is a substitution", str_to_i64(pj!(".data.adherence_28d.skipped")) == str_to_i64(pj!(".data.adherence_28d.substituted")) + base_skipped_plain)?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${sid2}; DELETE FROM activity_metrics WHERE activity_id = 9221; DELETE FROM activities WHERE id = 9221;")
	check!("...with the identity still holding after all of it", str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?
	# completion_pct is derived from the counts above; asserted against them rather
	# than against a literal, so it cannot drift from its own inputs. The denominator
	# is planned MINUS rested — a rest day that passed with no load required no
	# action, so it is neutral to the ratio.
	check!("...and completion_pct agrees with the counts it is derived from", str_to_i64(pj!(".data.adherence_28d.completion_pct")) == ((str_to_i64(pj!(".data.adherence_28d.completed"))).to_f64() / (str_to_i64(pj!(".data.adherence_28d.planned")) - str_to_i64(pj!(".data.adherence_28d.rested"))).to_f64() * 100.0).round_to_i64_try().ok_or(-1))?

	# ── leg 2.5: an aged rest day the athlete in fact rested ─────
	# Rest is the one session type whose prescription is the absence of evidence,
	# so an open rest row whose date passed with no load on the day is resolved
	# in fact — the payload counts it `rested`, out of still_open and out of
	# completion_pct's denominator, and `week` shows `rested` while `status`
	# stays `open`. A rest day WITH load, and a rest day dated today, both stay
	# open: one is a deviation, the other is not over yet.
	# Ground truth measured, not assumed: the predicate reads daily_load, so the
	# dates chosen must actually differ on it. The empty day is d2 minus one
	# (today-2) — no scenario in this file puts an activity there — and the
	# loaded day is d2, which carries 9220. Both facts are asserted before the
	# deltas, so a future fixture landing on either date fails HERE, naming the
	# cause, not downstream in a delta.
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	d_empty = Str.trim(sql!(ctx.db, "SELECT date('${ctx.d2}', '-1 day');"))
	check!("rested ground truth: today-2 carries no load and d2 does", Str.trim(sql!(ctx.db, "SELECT (COALESCE((SELECT tss FROM daily_load WHERE day='${d_empty}'),0) < 1.0) AND (COALESCE((SELECT tss FROM daily_load WHERE day='${ctx.d2}'),0) >= 1.0);")) == "1")?
	pct_r = str_to_i64(pj!(".data.adherence_28d.completion_pct"))
	open_r = str_to_i64(pj!(".data.adherence_28d.still_open"))
	rested_r = str_to_i64(pj!(".data.adherence_28d.rested"))
	planned_r = str_to_i64(pj!(".data.adherence_28d.planned"))
	rid = Str.trim(strjq!(ctx, ["week", "add", "${d_empty}", "rest", "off", "recovery"], ".data.id"))
	check!("an aged zero-load rest row counts as rested", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1)?
	check!("...never entering still_open", str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r)?
	check!("...while planned still counts it", str_to_i64(pj!(".data.adherence_28d.planned")) == planned_r + 1)?
	# the sharp consequence: an aged zero-load rest row is excluded from
	# the denominator, so it cannot drag the pct down
	check!("...and completion_pct does not move — the rest owed nothing", str_to_i64(pj!(".data.adherence_28d.completion_pct")) == pct_r)?
	check!("...with the identity holding while rested is non-zero", str_to_i64(pj!(".data.adherence_28d.rested")) > 0 and str_to_i64(pj!(".data.adherence_28d.planned")) == str_to_i64(pj!(".data.adherence_28d.completed")) + str_to_i64(pj!(".data.adherence_28d.skipped")) + str_to_i64(pj!(".data.adherence_28d.rested")) + str_to_i64(pj!(".data.adherence_28d.still_open")))?
	# the week surface: display says rested, the lifecycle stays open
	check!("week shows the row as rested while status stays open", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid}) | .status + \"/\" + .status_shown] | join(\",\")") == "open/rested")?
	check!("...on the human table too", Str.contains(stride_human!(ctx.bin, ctx.home, ["week", "all"]), "rested"))?
	# the two rows that must NOT reframe: a rest day the athlete trained through,
	# and a rest day still in progress
	rid2 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "rest", "off", "recovery"], ".data.id"))
	check!("a rest day WITH load on it stays open — training through rest is a deviation", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1 and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 1)?
	check!("...and week does not reframe it", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid2}) | .status_shown] | join(\",\")") == "open")?
	rid3 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "rest", "off", "recovery"], ".data.id"))
	check!("a rest day dated today is not aged, so it stays open", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1 and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 2)?
	check!("...and week does not reframe it either", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid3}) | .status_shown] | join(\",\")") == "open")?
	# an UNKNOWN day is not a rested day: a date daily_load has not covered has no
	# row, and the COALESCEd 0 behind it means "the engine has not looked" — the
	# athlete may have trained hard there. daily_load is computed tier, so deleting
	# the row IS the uncovered state, not a simulation of it. Both surfaces must
	# refuse the reframe: week's day_load_known flag and the bundle's EXISTS clause
	# fail independently (one is a decoded column, the other is inside rested_sql).
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = '${d_empty}';")
	check!("a day the load series has not covered stays open in week — unknown is not rested", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${rid}) | .status_shown] | join(\",\")") == "open")?
	check!("...and leaves the bundle's rested count, from its own EXISTS clause", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r + 3)?
	# analyze rebuilds the computed tier, which restores the measured zero
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and analyze restores the measured zero, so the row reads rested again", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r + 1)?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${rid}, ${rid2}, ${rid3});")
	check!("...and the leg cleans up after itself", str_to_i64(pj!(".data.adherence_28d.rested")) == rested_r and str_to_i64(pj!(".data.adherence_28d.still_open")) == open_r)?

	# ── leg 3: the machine-mode error invariant ─────────────────────────
	# `run_command!` is the single boundary converting platform failures into
	# envelopes; in machine mode no handled failure may exit non-zero with empty
	# stdout — the shape an agent cannot branch on.
	# The EXPECTED CODE, not merely that one exists: shape-only cannot tell
	# "reached the failure this probe names" from "fell off the command table":
	# through a non-word-splitting shell every probe comes back `unknown_command`,
	# which a shape-only check accepts. The harness splices `${args}` unquoted, so a
	# future argument with a space would reroute a probe the same way, silently.
	err_probe! = |args, want, label| {
		out = "${ctx.home}/.err-probe.out"
		st = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${args} > '${out}' 2>/dev/null; echo $?"))
		code = Str.trim(sh!("jq -r '.error.code // \"\"' '${out}' 2>/dev/null"))
		check!("${label}: exits non-zero with `${want}` on stdout (exit ${st}, code '${code}')", st != "0" and code == want)
	}
	# OBSERVED -> DECLARED: every code a probe gets back must be one the
	# command table says that form can return — universal, or declared on the
	# form. The direction the schema-level checks cannot reach: nothing in a
	# static file knows what a command produces at runtime, so wiring it to the
	# probes makes completeness evidence grow with the suite. Takes the VERB,
	# because the table keys on the form name and a two-word form must match on
	# two words.
	declared_probe! = |args, want, label| {
		err_probe!(args, want, label)?
		# The form is resolved AGAINST THE TABLE by longest matching prefix — not an
		# awk hardcoding which verbs are two words. The awk version degraded silently:
		# when the extracted name matched nothing, jq yielded [] and `codes` fell back
		# to the six universal codes, so the check became "is `want` universal?".
		# `week` made that live: a one-word form that appears in the two-word list
		# because `week add` exists, so every bare `week` probe resolved to nothing.
		form = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -r --arg a '${args}' '[.data.commands[].name | . as $n | select(($a + \" \") | startswith($n + \" \"))] | (sort_by(length) | last) // \"\"'"))
		check!("...the probed form `${form}` is one the command table declares", form != "")?
		codes = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help | jq -r --arg f '${form}' '((.data.universal_error_codes // []) + ([.data.commands[] | select(.name == $f) | .error_codes // []] | flatten)) | unique | join(\" \")'"))
		check!("...and `${want}` is declared for `${form}` (declared: ${codes})", Str.contains(" ${codes} ", " ${want} "))
	}
	declared_probe!("activity 99999999", "activity_not_found", "unknown activity")?
	declared_probe!("tte notanumber", "bad_watts", "unparseable watts")?
	declared_probe!("config get nosuchkey", "unknown_key", "unrecognised config key")?
	# both codes `config get` can reach on an absent value, because they are now different
	# facts and the table has to attribute each. `strava_reads_day` is recognised and
	# unwritten on this fixture; `nosuchkey` is neither.
	declared_probe!("config get strava_reads_day", "not_set", "recognised but unset config key")?
	declared_probe!("top notametric", "bad_metric", "unknown metric")?
	declared_probe!("reps notadate", "usage", "unparseable date")?
	err_probe!("frobnicate", "unknown_command", "unknown command")?
	# The code alone does not pin the MESSAGE, and for `reps` the value is the
	# point: the arm exists because `reps asc` once answered "no detected interval
	# structure on asc" — a data fact about a date that does not exist. What this
	# catches is a message that still says "not a date" but drops the VALUE (the
	# Command.roc expects pin the phrase). `usage` is one code fed by dozens of distinct
	# raises, so `code == "usage"` proves only that SOME malformed invocation was
	# refused; the token is the only thing separating the date arm from the rest.
	check!("...and the date-refusal message names what it refused", Str.contains(stride!(ctx.bin, ctx.home, ["reps", "notadate"]), "notadate"))?
	_ = sh!("rm -f '${ctx.home}/.err-probe.out'")

	# ── the rows this scenario did NOT create ───────────────────────────
	#
	# Everything above pins facts about three known ids, leaving the payload
	# unconstrained wherever the loop did not put something: membership
	# pinned by naming ids cannot see a phantom that is none of them, so
	# `open_p` could serve skipped sessions and an agent would plan against a
	# session the athlete already skipped.
	#
	# BEFORE the cleanup: after it the loop's own open rows are gone,
	# `open_sessions` is empty, and the overlap is trivially zero — the check
	# passes having compared nothing.
	#
	# AGAINST THE TABLE, not the other array: `plan_history_28d` is windowed on
	# BOTH sides, so restricting to ids it mentions excludes every phantom
	# outside the window, such as one dated 2099. `planned_sessions` has no
	# window and is the thing the payload claims about, so the assertion is the
	# invariant itself: nothing `open_sessions` offers may be anything but open
	# in the table. That constrains rows nobody named without inheriting a
	# second query's date bounds.
	open_ids = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan 2>/dev/null | jq -r '[.data.open_sessions[].id] | join(\",\")'"))
	# THREE conjuncts, and the third is not a spare: `id IN (…)` is silent about an
	# offered id resolving to NO row (999999 matches nothing, COUNT stays 0).
	# Named-id checks close TRANSFORMATION; they structurally cannot close
	# ADDITION — a fabricated id is a phantom with no row behind it, and a
	# synthesised `UNION ALL SELECT 999999, …` row passed the whole suite while
	# producing an id the agent will try to `complete` and cannot.
	# The count equality closes DROPPED open rows too; both sides read live state
	# in the same breath, so nothing rots when a fixture edit adds a session.
	# Between them: promotion, fabrication, duplication, thinning. One residual
	# left alone: dropping one open row AND adding one fabricated id keeps the
	# count equal — no constructible mutation loses one and gains one, so that
	# term is deleted where the fabrication term is not.
	check!("nothing `open_sessions` offers is anything but open in planned_sessions, and it offers every one of them", open_ids != "" and Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE id IN (${open_ids}) AND COALESCE(status,'open') <> 'open';")) == "0" and str_to_i64(pj!(".data.open_sessions | length")) == str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE COALESCE(status,'open') = 'open';"))))?
	# The guard measures the population the CHECK depends on — the table, not
	# `plan_history_28d`, which is windowed both sides while the table is not.
	# What disarms this check is a table with nothing to promote, and that is
	# what is asserted (7 non-open rows at this point). No overlap conjunct:
	# after cleanup `open_sessions` is empty and `open_ids != ""` inside the
	# check already goes red.
	check!("...over a non-empty offer, against a table holding non-open rows to promote", open_ids != "" and str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE COALESCE(status,'open') <> 'open';"))) > 0)?

	# ── cleanup: the loop leaves no trace ───────────────────────────────
	# Deleted by id, and the deletion asserted — every counter this scenario moved has to
	# come back, or a later scenario inherits a session it never created.
	# The BYSTANDER goes too, and it is compared against `pre_planned` rather than
	# `base_planned` for the same reason `pre_unplanned` exists: the state to return to is
	# the one from before this scenario built anything, not the baseline the deltas are
	# measured against. `base_planned` is read AFTER the bystander, so comparing against it
	# let the bystander leak while the check reported the plan restored — measured, one row
	# and one open session inherited by every scenario after this one.
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${sid}; DELETE FROM planned_sessions WHERE id = ${sid_other}; DELETE FROM activity_metrics WHERE activity_id = 9220; DELETE FROM activities WHERE id = 9220;")
	check!("the loop left the plan exactly as it found it", str_to_i64(pj!(".data.adherence_28d.planned")) == pre_planned and str_to_i64(pj!(".data.adherence_28d.completed")) == base_completed and str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == pre_unplanned)?
	check!("...leaving no open session behind either, bystander included", str_to_i64(pj!(".data.open_sessions | length")) == base_open_len - 1)?
	Ok({})
}

# `week` and `plan` read the same two tables and answer the same question about them, and
# they are DELIBERATELY allowed to disagree in exactly one place. Nothing tested that.
#
# The assertion is not "they agree". It is: for every session in the shared window they
# classify identically, EXCEPT that an activity whose skip tombstone was superseded is
# `unplanned` to `week` and is not counted as unplanned by `plan`. Plan.roc states the
# divergence in a comment and gives the reason — for adherence, counting it would make one
# ride both substituted and unplanned.
#
# Its OWN scenario rather than a leg of the agent loop, which is the right home for it:
# that loop's thesis is that ONE payload is self-consistent, and a cross-command
# red there would be ambiguous between "plan drifted", "week drifted", and "the sanctioned
# difference moved".
#
# Runs AFTER b_agent_loop! and before the database rebuilds, for the same reason it does:
# the comparison needs a populated adherence window, and an empty one would make every set
# equality below true.
# ── `complete latest` resolves BOTH ids - the latest activity and the
# open session on that activity's own day - and hands them to the unchanged
# completion path. The checks below pin the resolution, not the completion:
# that it picks the right pair, refuses by name when the day holds no open
# session, and still carries the date guards `latest` has always carried.
b_complete_latest! : Ctx => Try({}, _)
b_complete_latest! = |ctx| {
	# An EMPTY database first, in its own sandbox: a first run is the state most
	# likely to meet these commands, and both must name it. No other check runs
	# either command against an empty database, and `internal_error` validates
	# against the envelope like any other code - so these two are the only gate
	# standing between a named refusal and the catch-all.
	ehome = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	_ = stride!(ctx.bin, ehome, ["init"])
	empty_rate = Str.trim(sh!("HOME='${ehome}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 5 | jq -r '.error.code'"))
	empty_done = Str.trim(sh!("HOME='${ehome}' STRIDE_FORMAT=json '${ctx.bin}' complete latest | jq -r '.error.code'"))
	check!("rate latest names an empty database rather than failing internally (${empty_rate})", empty_rate == "no_activities")?
	check!("...and so does complete latest (${empty_done})", empty_done == "no_activities")?
	_ = sh!("rm -rf '${ehome}'")

	# seeded on its own far-future day so nothing else in the run competes for
	# "latest", and removed at the end so later passes see the fixture as found
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9601,'resolver ride','Ride','2097-04-02T09:00:00Z',3600,30000,0);")
	check!("complete latest refuses by name when that day holds no open session", strjq!(ctx, ["complete", "latest"], ".error.code") == "no_open_session")?
	_ = stride!(ctx.bin, ctx.home, ["week", "add", "2097-04-02", "endurance", "Z2 60min", "resolver probe"])
	sid = Str.trim(sql!(ctx.db, "SELECT id FROM planned_sessions WHERE target_date='2097-04-02';"))
	check!("...and links that day's open session to that day's activity", strjq!(ctx, ["complete", "latest"], ".data.activity | tostring") == "9601")?
	check!("...the session it closed is the one seeded on the activity's day", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id=${sid};")) == "9601")?
	# a second run finds nothing open on that day - the same refusal, which is
	# also what makes the command safe to re-run
	check!("...and a re-run refuses rather than re-linking", strjq!(ctx, ["complete", "latest"], ".error.code") == "no_open_session")?
	# the date guards travel with the resolver: one malformed row anywhere
	# refuses the whole resolution rather than ranking around it
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9602,'bad clock','Ride','2097-04-03T37:00:00Z',3600,30000,0);")
	check!("complete latest carries the same date guard rate latest carries", strjq!(ctx, ["complete", "latest"], ".error.code") == "unreadable_activity_date")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date='2097-04-02'; DELETE FROM activities WHERE id IN (9601,9602);")
	Ok({})
}

b_week_plan! : Ctx => Try({}, _)
b_week_plan! = |ctx| {
	pj! = |q| Str.trim(strjq!(ctx, ["plan"], q))
	# ── half one: they agree everywhere else ────────────────────────────
	#
	# SEEDED, not borrowed. At this point in the run `plan_history_28d` holds
	# TWO rows, both skipped with neither link set — so a comparison over the
	# fixture as found would never exercise a `done` row, a
	# `completed_activity_id`, or a substitute link, which is three quarters of
	# what the two commands have to agree about.
	#
	# One session per classification, each on its OWN day: `week add` revises
	# rather than inserts when the date already holds an open session, so two
	# probes sharing a date collapse into one row and the set silently shrinks.
	# The highest id BEFORE this scenario builds anything is read, so the check
	# below can tell an INSERT from a revision of a foreign row: the three probe
	# dates are not this scenario's to reserve (wpa is today-3, which is
	# b_agent_loop!'s ctx.d1, and wpc is today-5, its bystander's day).
	# Comparing the three ids to EACH OTHER cannot see a revision — a foreign id
	# is still distinct from the other two — and the cleanup sweep at the end
	# would then DELETE another scenario's row.
	wp_max_before = str_to_i64(Str.trim(sql!(ctx.db, "SELECT COALESCE(MAX(id),0) FROM planned_sessions;")))
	wpa = Str.trim(sh!("TZ=${ctx.tz} date -v-3d +%F 2>/dev/null || TZ=${ctx.tz} date -d '3 days ago' +%F"))
	wpb = Str.trim(sh!("TZ=${ctx.tz} date -v-4d +%F 2>/dev/null || TZ=${ctx.tz} date -d '4 days ago' +%F"))
	wpc = Str.trim(sh!("TZ=${ctx.tz} date -v-5d +%F 2>/dev/null || TZ=${ctx.tz} date -d '5 days ago' +%F"))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,avg_hr) VALUES (9251,'wp done ride','Ride','${wpb}T07:00:00Z',3600,25000,190,145),(9252,'wp sub ride','Ride','${wpc}T07:00:00Z',3600,25000,190,145);")
	wp_open = Str.trim(strjq!(ctx, ["week", "add", "${wpa}", "endurance", "wp open", "stays open"], ".data.id"))
	wp_done = Str.trim(strjq!(ctx, ["week", "add", "${wpb}", "endurance", "wp done", "gets completed"], ".data.id"))
	_ = strjq!(ctx, ["complete", wp_done, "9251"], ".data.id")
	wp_skip = Str.trim(strjq!(ctx, ["week", "add", "${wpc}", "endurance", "wp skipped", "gets substituted"], ".data.id"))
	_ = strjq!(ctx, ["skip", wp_skip, "swapped", "9252"], ".data.id")
	check!("the three probe sessions are distinct rows, not one revised three times", wp_open != wp_done and wp_done != wp_skip and wp_open != wp_skip and wp_open != "" and wp_done != "" and wp_skip != "")?
	check!("...and all three are rows this scenario INSERTED, not foreign rows it revised", str_to_i64(wp_open) > wp_max_before and str_to_i64(wp_done) > wp_max_before and str_to_i64(wp_skip) > wp_max_before)?
	check!("...and they cover the two classifications with LINKS, which the fixture had none of", pj!("[.data.plan_history_28d[] | select(.id == ${wp_done}) | .status] | join(\",\")") == "done" and pj!("[.data.plan_history_28d[] | select(.id == ${wp_skip}) | .status] | join(\",\")") == "skipped")?
	# Compared as SETS through jq over both payloads at once, rather than field by field in
	# Roc. Two `strjq!` calls could not do it: `week all` covers the whole log while
	# `plan_history_28d` covers 28 days, so one side is a superset and the assertion is
	# "every plan row appears in week, unchanged" — a lookup per row, not a string equality.
	pf = Str.trim(sh!("mktemp"))
	wf = Str.trim(sh!("mktemp"))
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan > '${pf}' 2>/dev/null")
	_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' week all > '${wf}' 2>/dev/null")
	# `// 0` on all three link fields, on both sides, because null and absent must compare equal
	# here. Neither payload ever emits null — both queries COALESCE the links to 0 —
	# so this is a harmless no-op kept for the shape, not a fix for an observed
	# mismatch.
	mismatched = Str.trim(sh!("jq -rn --slurpfile p '${pf}' --slurpfile w '${wf}' '[$p[0].data.plan_history_28d[] | . as $s | (($w[0].data | map(select(.id == $s.id)) | first) // null) as $x | select($x == null or $x.status != $s.status or (($x.completed_activity_id // 0) != ($s.completed_activity_id // 0)) or (($x.substitute_activity_id // 0) != ($s.substitute_activity_id // 0)) or (($x.superseded_activity_id // 0) != ($s.superseded_activity_id // 0))) | ($s.id | tostring)] | join(\",\")'"))
	compared = Str.trim(sh!("jq -rn --slurpfile p '${pf}' '$p[0].data.plan_history_28d | length'"))
	# NON-EMPTY first: an empty history makes the set equality below vacuously
	# true. The floor is what this fixture actually holds at this point, not a
	# round number. BOTH payloads measured, not just the left one. `sh!` returns
	# stdout and discards the exit code, so if `wf` ends up without a `.data`
	# array — empty file, crash, or an error envelope — the jq expression fails
	# at `null | map(...)`, prints nothing, and `mismatched == ""` reads as
	# PERFECT AGREEMENT. `compared` reads only `pf`, so it alone would leave the
	# side the check is actually about unmeasured.
	week_rows = Str.trim(sh!("jq -rn --slurpfile w '${wf}' '$w[0].data | length'"))
	_ = sh!("rm -f '${pf}' '${wf}'")
	check!("the two commands have a shared window to disagree about", str_to_i64(compared) >= 5)?
	check!("...and both payloads were actually read, not just the left one", str_to_i64(week_rows) >= str_to_i64(compared))?
	check!("week and plan classify every session in it identically", mismatched == "")?

	# ── half two: the one sanctioned disagreement, in exactly its direction ──
	#
	# Built rather than borrowed. A superseded tombstone needs two sessions on ONE date: the
	# first skipped WITH a substitute, the second alive. `week add` revises rather than
	# inserts when the date already holds an OPEN session, so the order is load-bearing —
	# the first must be skipped BEFORE the second is added, or the second silently becomes a
	# revision of the first and there is only ever one row.
	# Read BEFORE the probe exists, so the restore check at the end compares against the
	# state to return TO rather than against a mid-probe number. Getting that wrong gives a
	# cleanup assertion that is satisfied by the probe still being linked — it would read
	# `base_unplanned - 1` either way, and could not tell a restored window from a leaked
	# one. The agent-loop scenario above records the same trap, in the same words.
	pre_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,avg_hr) VALUES (9250,'divergence probe','Ride','${ctx.today}T07:00:00Z',3600,25000,190,145);")
	base_unplanned = str_to_i64(pj!(".data.adherence_28d.unplanned_activities"))
	check!("the probe activity starts out unplanned to plan, so the divergence is a CHANGE", base_unplanned == pre_unplanned + 1)?
	dsid1 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "endurance", "divergence probe session", "the one that will be skipped"], ".data.id"))
	_ = strjq!(ctx, ["skip", dsid1, "swapped for the probe ride", "9250"], ".data.id")
	dsid2 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "endurance", "divergence successor", "supersedes the tombstone above"], ".data.id"))
	# `dsid1` gets the same INSERT-not-revision term the three agreement probes got, and it
	# needs it more than they do: it is added on ctx.today, a date that already holds two
	# rows, and it inserts only because both are SKIPPED. The moment an earlier scenario
	# leaves an OPEN session on today, `week add` revises it — `dsid1` becomes a foreign id,
	# `dsid1 != dsid2` still passes, and the cleanup sweep below deletes another scenario's
	# row. `dsid2` needs no term: `dsid1` is skipped by the time it is added, so it always
	# inserts.
	check!("the fixture really made two sessions on one date, not one revised twice", dsid1 != dsid2 and dsid1 != "" and dsid2 != "" and str_to_i64(dsid1) > wp_max_before)?
	# `week`, not `week all`: the unplanned merge is scoped to the current week by
	# construction (`WHERE :all = 0`), so `week all` never carries these rows at all.
	check!("`week` calls the superseded substitute unplanned", Str.trim(strjq!(ctx, ["week"], "[.data[] | select(.activity_id == 9250) | .status] | join(\",\")")) == "unplanned")?
	check!("...while `plan` does NOT count it, which is the sanctioned divergence", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == base_unplanned - 1)?
	# BOTH directions of that one row. Without this, `plan` dropping the activity for any
	# unrelated reason would satisfy the check above — the count falling by one is also what
	# a lost row looks like. The link is what makes it a substitution rather than an absence.
	check!("...because it is still linked as the substitution it was", pj!("[.data.plan_history_28d[] | select(.substitute_activity_id == 9250) | .status] | join(\",\")") == "skipped")?
	# Everything this scenario created, in one sweep: the divergence pair AND the three
	# agreement probes. Split across two cleanups earlier, and the second one silently did
	# not run when the first check failed — leaving five sessions and three activities for
	# every scenario after this to inherit. One `?` short-circuits the rest of the function.
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${dsid1}, ${dsid2}, ${wp_open}, ${wp_done}, ${wp_skip}); DELETE FROM activity_metrics WHERE activity_id IN (9250,9251,9252); DELETE FROM activities WHERE id IN (9250,9251,9252);")
	check!("the divergence probe left the window as it found it", str_to_i64(pj!(".data.adherence_28d.unplanned_activities")) == pre_unplanned)?
	# Negative membership, so it needs the companion: `length == "0"` is also what an
	# EMPTIED history returns, which is the degeneracy the agent-loop scenario documents at
	# its bystander. History holds b_plan!'s two rows at this moment, so the companion is
	# free.
	check!("...and no probe session survived it", pj!("[.data.plan_history_28d[] | select(.id == ${wp_open} or .id == ${wp_done} or .id == ${wp_skip} or .id == ${dsid1} or .id == ${dsid2})] | length") == "0" and str_to_i64(pj!(".data.plan_history_28d | length")) > 0)?
	Ok({})
}

# ── plan lifecycle: revise-in-place, skip, re-plan, done ─────────────
b_plan! : Ctx => Try({}, _)
b_plan! = |ctx| {
	# a bad date is refused at the door — planned_sessions is judgment tier,
	# so a typo there cannot be re-derived and would belong to no training week.
	# The rejects below include shapes that PARSE — the last two would be silently
	# normalized to a different day than the one typed.
	# Apostrophes must round-trip byte-for-byte: they guard against any code path that
	# splices text into SQL, and against ever reaching for a
	# splice again — a broken round trip either corrupts the text or fails the
	# INSERT loudly. stride! (direct exec) rather than strjq!: the sh-based jq
	# wrapper single-quotes its args, so an apostrophed arg breaks the TEST's own
	# quoting before stride ever sees it.
	apo_detail = "coach's 3x12' @ FTP — don''t skip; O'Brien's rule"
	apo_out = stride!(ctx.bin, ctx.home, ["week", "add", "2099-03-01", "threshold", apo_detail, "it's the plan"])
	check!("a detail full of apostrophes inserts", Str.contains(apo_out, "\"target_date\":\"2099-03-01\""))?
	apo_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions WHERE target_date = '2099-03-01';"))
	stored = Str.trim(sql!(ctx.db, "SELECT detail FROM planned_sessions WHERE id = ${apo_id};"))
	check!("...and round-trips byte-for-byte", stored == apo_detail)?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${apo_id};")

	check!("a non-date is refused", Str.contains(stride!(ctx.bin, ctx.home, ["week", "add", "tomorrow", "vo2max", "d", "r"]), "bad_date"))?
	check!("an unpadded date is refused", Str.contains(stride!(ctx.bin, ctx.home, ["week", "add", "2099-1-2", "vo2max", "d", "r"]), "bad_date"))?
	check!("an impossible day is refused", Str.contains(stride!(ctx.bin, ctx.home, ["week", "add", "2099-02-30", "vo2max", "d", "r"]), "bad_date"))?
	check!("a timestamp is refused", Str.contains(stride!(ctx.bin, ctx.home, ["week", "add", "2099-01-01T06:00:00Z", "vo2max", "d", "r"]), "bad_date"))?
	# refused means NOT WRITTEN — the guard runs before the db is opened, so the very
	# next add must still be id 1. Without that, this check would read id 5.
	check!("week add id 1", strjq!(ctx, ["week", "add", "2099-01-01", "vo2max", "d", "r"], ".data.id") == "1")?
	# re-planning an open date REVISES it in place (same id 1), not a refuse + tombstone
	check!("re-plan revises open in place", strjq!(ctx, ["week", "add", "2099-01-01", "threshold", "d", "r"], ".data.id") == "1")?
	check!("skip session", Str.contains(stride!(ctx.bin, ctx.home, ["skip", "1", "sick"]), "\"skipped_session\""))?
	check!("re-plan after skip id 2", strjq!(ctx, ["week", "add", "2099-01-01", "threshold", "d2", "r2"], ".data.id") == "2")?
	check!("complete session", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2", "101"]), "\"completed_session\""))?
	check!("session 1 skipped with reason", strjq!(ctx, ["week", "all"], ".data[] | select(.id==1) | .skipped_reason") == "sick")?
	check!("session 1 status skipped", strjq!(ctx, ["week", "all"], ".data[] | select(.id==1) | .status") == "skipped")?
	check!("session 2 done", strjq!(ctx, ["week", "all"], ".data[] | select(.id==2) | .status") == "done")?
	check!("session 2 completed activity 101", strjq!(ctx, ["week", "all"], ".data[] | select(.id==2) | .completed_activity_id") == "101")?
	check!("complete nonexistent session", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "999", "101"]), "session_not_found"))?
	# complete_rest! is a SEPARATE parse from the two-argument form above
	check!("an exponent id is refused by the rest-day complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2e0"]), "bad_id"))?
	# The strict id parse on the OTHER judgment-tier writes. `2e0` is session 2 and `3e2` is
	# activity 300 under the widened stdlib -- both real rows here, so these
	# fail if the narrowing goes instead of trading one error for another. NOT
	# `1.01e2`: a fractional mantissa does not parse either way, so that form
	# returns bad_id with or without the narrowing and proves nothing.
	check!("an exponent session id is refused by complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2e0", "101"]), "bad_id"))?

	check!("complete nonexistent activity", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "2", "88888"]), "activity_not_found"))?
	check!("skip nonexistent session", Str.contains(stride!(ctx.bin, ctx.home, ["skip", "999", "x"]), "session_not_found"))?
	# ── substitutions: a skip can name the activity that replaced the plan ──
	# today-dated so the ThisWeek window sees both the session and the activity
	today_sess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "threshold", "sub test", "r"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (300,'unplanned spin','Ride','${ctx.today}T08:00:00Z',3600,20000,120);")
	# 3e2 addresses a REAL id (300), not 1e1: that resolves to 10, absent from the
	# fixture, so both the narrowed and the widened binary answer activity_not_found
	# and the check proves nothing.
	check!("an exponent activity id is refused", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "3e2"]), "activity_not_found"))?
	# `complete!` validates the SESSION before the activity, so this needs a session that
	# EXISTS as well as activity 300. Placed earlier with session 3 absent, it returned
	# session_not_found and killed its mutant by accident, proving nothing about the
	# activity-id parse.
	ex_sess = Str.trim(sql!(ctx.db, "SELECT id FROM planned_sessions WHERE status='open' ORDER BY id LIMIT 1;"))
	check!("an exponent activity id is refused by complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", ex_sess, "3e2"]), "bad_id"))?
	check!("...while the id it would have meant does resolve", Str.contains(stride!(ctx.bin, ctx.home, ["--json", "activity", "300"]), "\"id\":300"))?
	# before any link: the activity surfaces as an UNPLANNED row in week
	check!("unlinked activity shows as unplanned", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "1")?
	# The label the athlete reads is `unlinked`, in the JSON `status_shown` and in the
	# table, while `status` keeps the v3 contract value `unplanned`. The table check
	# finds the activity's own line by its name and requires the label ON that line,
	# so a label printed elsewhere in the week cannot satisfy it.
	check!("an unclaimed activity reads unlinked in status_shown while status stays unplanned", strjq!(ctx, ["week"], "[.data[] | select(.activity_id == 300) | .status + \"/\" + .status_shown] | join(\",\")") == "unplanned/unlinked")?
	unlinked_lines = List.keep_if(Str.split_on(stride_human!(ctx.bin, ctx.home, ["week"]), "\n"), |l| Str.contains(l, "unplanned spin"))
	check!("...and the human week table labels its row unlinked", List.len(unlinked_lines) == 1 and List.all(unlinked_lines, |l| Str.contains(l, " unlinked ")))?
	# anti-stable-sort regression pin: today's SESSION row precedes today's
	# unplanned row — ties must order sessions first, never reversed
	check!("session precedes unplanned on the same day", strjq!(ctx, ["week"], "[.data[] | select(.target_date == \"${ctx.today}\") | .status] | index(\"unplanned\") > 0") == "true")?
	check!("skip with substitute refuses a bogus activity", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "x", "88888"]), "activity_not_found"))?
	# The strict id parse on skip's SUBSTITUTE id: 3e2 is activity 300, which the next line
	# links for real, so this fails if the narrowing goes rather than trading
	# one not-found for another.
	check!("skip refuses an exponent substitute id", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "x", "3e2"]), "bad_id"))?
	check!("skip with substitute links the activity", Str.contains(stride!(ctx.bin, ctx.home, ["skip", today_sess, "rode easy instead", "300"]), "\"substitute_activity_id\""))?
	check!("week carries the substitute id", strjq!(ctx, ["week"], "[.data[] | select(.substitute_activity_id == 300)] | length") == "1")?
	# once linked, the activity is no longer unplanned — one row, not two
	check!("linked substitute leaves no unplanned row", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "0")?
	# the HUMAN table renders the link as an arrow and unplanned ids as "-"
	human_week = stride_human!(ctx.bin, ctx.home, ["week"])
	check!("human week renders the substitute arrow", Str.contains(human_week, "→ 300"))?
	# one activity, one story: a LIVE claim (the visible skip on today) refuses a
	# second claim from another date, and the error names the blocking session
	extra_sess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "double claim probe", "r"], ".data.id"))
	dc_out = stride!(ctx.bin, ctx.home, ["skip", extra_sess, "x", "300"])
	check!("double-claiming a linked activity is refused", Str.contains(dc_out, "activity_already_linked"))?
	check!("...naming the blocking session", Str.contains(dc_out, "#${today_sess}"))?
	_ = stride!(ctx.bin, ctx.home, ["skip", extra_sess, "cleanup"])
	# re-planning the day must NOT hide the substitute: the superseded tombstone
	# keeps its reference invisible, so the activity RETURNS as an unplanned row
	# rather than vanishing from the week entirely
	replan = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "threshold", "re-planned", "r"], ".data.id"))
	check!("superseded substitute resurfaces as unplanned", strjq!(ctx, ["week"], "[.data[] | select(.status == \"unplanned\" and .activity_id == 300)] | length") == "1")?
	# ...and acting on the advertised-free activity SUCCEEDS: the claim steals
	# the display-dead tombstone link instead of refusing what week just
	# offered. ...and complete it ONCE first with a different activity, so the
	# steal lands on an already-done session — the only payload in the suite
	# carrying non-zero `replaced_activity` and `released_substitute_of`
	# together, the ReleasedFrom arm, and the only check on that arm.
	# TWO scenarios, not one fused: the fused state is UNREACHABLE through the
	# CLI — every write setting `completed_activity_id` NULLs
	# `substitute_activity_id` in the same statement, and `skip`'s Sub arm
	# refuses a done row — so `replaced_activity` and `dropped_substitute` are
	# mutually exclusive, and a check needing both would probe a hand-edited
	# database, exercising the arm only against impossible input. Scenario A: an
	# already-DONE victim, claimed by a tombstone-held activity — reports
	# `replaced_activity` + `released_substitute_of`.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (302,'first claim','Ride','${ctx.today}T05:00:00Z',1800,9000);")
	_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
	steal_json = stride!(ctx.bin, ctx.home, ["complete", replan, "300"])
	check!("claiming a tombstone-held activity steals the link", Str.contains(steal_json, "\"completed_session\""))?
	check!("...and the SAME payload names the completion it erased", Str.contains(steal_json, "\"replaced_activity\":302"))?
	check!("...alongside the session it stole the link from", Str.contains(steal_json, "\"released_substitute_of\""))?
	check!("...while dropping no substitute, which that row cannot hold", Str.trim(sh!("printf '%s' '${steal_json}' | jq -r '.data.dropped_substitute | tojson'")) == "0")?
	# ...and a steal payload is the one the schema has to admit. The four
	# conformance lines in the action block all land on non-steal arms, so this
	# is the only check of `released_substitute_of` against complete.json.
	check!("...and a steal payload conforms to complete.json", Str.trim(sh!("printf '%s' '${steal_json}' | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/complete.json -f tools/validate.jq 2>&1")) == "")?
	# ...and the human sentence carries BOTH clauses. The arm builds one string from two
	# independent notes, so a clause dropped there is invisible to any JSON assertion.
	# ...re-staged rather than re-read, because the steal CONSUMED the tombstone link: a
	# second `complete replan 300` takes the NothingReleased arm and would assert the
	# two-clause sentence against a one-clause one. Put 300 back on the tombstone and hand
	# `replan` back to 302, so the human run sees the same state the JSON run did.
	_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
	_ = sql!(ctx.db, "UPDATE planned_sessions SET substitute_activity_id = 300 WHERE id = ${today_sess};")
	steal_human = stride_human!(ctx.bin, ctx.home, ["complete", replan, "300"])
	check!("...and the human line carries both clauses at once", Str.contains(steal_human, "replacing activity 302") and Str.contains(steal_human, "released its old substitute link on session #${today_sess}"))?
	# ...and the REMEDY the note prints is asserted by RUNNING it, not by matching its text.
	# Swapping the two ids in that sentence — `stride complete <activity> <session>` — was
	# fully green and printed confidently wrong advice that answers `session_not_found`.
	# Running it is the stronger claim anyway: the overwrite is exactly invertible on this
	# row, because a row holding a completion cannot also hold a substitute (the
	# mutual-exclusivity note above), so nothing else on it is left un-restored.
	check!("...and the remedy it prints names the right two ids in the right order", Str.contains(steal_human, "`stride complete ${replan} 302`"))?
	# ...and separately, that its pronoun is SCOPED. Bundled into one check, a harmless
	# reword failed under a label about ids, pointing the next reader at ids that are fine.
	# This half is not decoration: the unscoped "puts it back" over-promised, because on
	# this arm the same call also clears a substitute link on a DIFFERENT session and
	# re-running does not bring that back.
	check!("...with the pronoun scoped, since the cross-session damage is NOT undone by it", Str.contains(steal_human, "puts this session's completion back"))?
	_ = stride!(ctx.bin, ctx.home, ["complete", replan, "302"])
	check!("...and running it verbatim restores the completion it named", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id = ${replan};")) == "302")?
	_ = stride!(ctx.bin, ctx.home, ["complete", replan, "300"])
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 302;")
	check!("the tombstone link was released", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE substitute_activity_id = 300;")) == "0")?
	# ── Scenario B: a victim SKIPPED WITH A SUBSTITUTE, claimed by a
	# tombstone-held activity. Reports `dropped_substitute` +
	# `released_substitute_of` — the arm nothing reached: a mutant reporting
	# `dropped_substitute` only when `replaced != 0` was fully green, because the
	# only test touching this arm used a hand-edited row holding both. Built with
	# ordinary commands end to end, because the point is that a user gets here in
	# four steps.
	# TWO trios, not one re-staged: the steal consumes both links and the victim
	# ends `done`, so `skip` refuses to re-stage — no CLI way, and raw SQL is what
	# produced the impossible fixture above. The victim and holder are on
	# DIFFERENT dates: `week add` on a date with a session supersedes it, which is
	# how the holder's tombstone is made; on the victim's date it would supersede
	# the victim.
	bstage! = |vday, hday, sub_act, claim_act| {
		vic = Str.trim(strjq!(ctx, ["week", "add", vday, "endurance", "B victim", "r"], ".data.id"))
		hold = Str.trim(strjq!(ctx, ["week", "add", hday, "endurance", "B holder", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["skip", vic, "did ${sub_act} instead", sub_act])
		_ = stride!(ctx.bin, ctx.home, ["skip", hold, "did ${claim_act} instead", claim_act])
		# ...and supersede the holder, so the claimant's link is display-dead and stealable
		sup = Str.trim(strjq!(ctx, ["week", "add", hday, "endurance", "B supersedes holder", "r"], ".data.id"))
		Ok({ vic, hold, sup })
	}
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (306,'B victim substitute','Ride','2099-10-01T07:00:00Z',1800,9000),(307,'B claimant','Ride','2099-10-02T08:00:00Z',1800,9000),(308,'B2 victim substitute','Ride','2099-10-03T07:00:00Z',1800,9000),(309,'B2 claimant','Ride','2099-10-04T08:00:00Z',1800,9000);")
	b1 = bstage!("2099-10-01", "2099-10-02", "306", "307")?
	b_json = stride!(ctx.bin, ctx.home, ["complete", b1.vic, "307"])
	check!("a claim on a substituted session names the substitute it destroyed", Str.contains(b_json, "\"dropped_substitute\":306"))?
	check!("...alongside the session it stole the claimant's link from", Str.contains(b_json, "\"released_substitute_of\":${b1.hold}"))?
	# ...and `replaced_activity` is 0 here, which is not a weaker assertion but the one that
	# proves the two fields are independent: a `dropped_substitute` wired to fire only when
	# `replaced_activity` does would report 0 on this payload, and that mutant was green.
	check!("...while replacing no completion, because a skipped row holds none", Str.trim(sh!("printf '%s' '${b_json}' | jq -r '.data.replaced_activity | tojson'")) == "0")?
	check!("...and the substitute link really is gone from the row", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${b1.vic};")) == "0")?
	check!("...and this payload conforms too", Str.trim(sh!("printf '%s' '${b_json}' | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/complete.json -f tools/validate.jq 2>&1")) == "")?
	b2 = bstage!("2099-10-03", "2099-10-04", "308", "309")?
	b_human = stride_human!(ctx.bin, ctx.home, ["complete", b2.vic, "309"])
	check!("...and the human line names both, on a fresh instance of the same state", Str.contains(b_human, "dropping substitute activity 308") and Str.contains(b_human, "released its old substitute link on session #${b2.hold}"))?
	check!("...without claiming a completion was replaced", !(Str.contains(b_human, "replacing activity")))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date LIKE '2099-10-%'; DELETE FROM activities WHERE id IN (306, 307, 308, 309);")
	# a bare re-skip PRESERVES a substitute link (judgment-tier survives wording fixes)
	resess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "reskip probe", "r"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (303,'probe spin','Ride','${ctx.d1}T09:00:00Z',1800,9000),(3050,'promotion probe act','Ride','${ctx.d2}T09:00:00Z',1800,9000),(3051,'promotion probe act 2','Ride','${ctx.d1}T10:00:00Z',1800,9000);")
	_ = stride!(ctx.bin, ctx.home, ["skip", resess, "first wording", "303"])
	reskip_out = stride!(ctx.bin, ctx.home, ["skip", resess, "second wording"])
	check!("bare re-skip keeps the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "303")?
	check!("...and says so in the output", Str.contains(reskip_out, "kept_substitute"))?
	# completing a substituted session clears the arrow — the completion IS the story
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (304,'real evidence','Ride','${ctx.d1}T18:00:00Z',1800,9000);")
	comp_sub = stride!(ctx.bin, ctx.home, ["complete", resess, "304"])
	check!("completion clears the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "0")?
	# ...and SAYS which link it destroyed. The clearing alone can pass while nothing
	# reports it, and reading only `completed_activity_id` makes that
	# worse rather than better: this call — which erases the only record that the athlete
	# did 303 in place of this session — answers `replaced_activity: 0`, an affirmative
	# "nothing was replaced". `skip` treats the same column as worth reporting in both
	# directions (`kept_substitute`, `released_substitute`) and calls it judgment-tier data
	# that is never silently destroyed by a wording fix; `complete` destroys it outright.
	check!("...and names the substitute it destroyed doing so", Str.contains(comp_sub, "\"dropped_substitute\":303"))?
	# re-staged like the steal above: the completion CONSUMED the link, so a bare
	# re-run asserts against a state with nothing to drop. The asymmetry is why
	# every negative check below needs its own re-stage while the
	# `replaced_activity` ones do not: a same-activity re-complete REWRITES
	# `completed_activity_id` to the same value (prior.p survives) but NULLs
	# `substitute_activity_id` (prior.s does not) — copying the shape one field
	# over without the re-stage yields an assertion that holds for every
	# implementation.
	# STAGED, not hand-edited: bolting `substitute_activity_id` onto a done row
	# creates the exact pairing Plan.roc declares impossible — the only place in
	# the suite creating the pair was a test asserting the code never creates it.
	# Its own session and activity: 304 and 300 are both taken
	# (`activity_already_linked`); 303 is free, consumed above as a substitute
	# rather than linked.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (3055,'human line drop probe','Ride','2099-11-02T07:00:00Z',1800,9000);")
	hsess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "endurance", "human line drop probe", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["skip", hsess, "did 303 instead", "303"])
	check!("...in the human line too", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", hsess, "3055"]), "dropping substitute activity 303"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${hsess}; DELETE FROM activities WHERE id = 3055;")
	# ...while a completion that destroyed no substitute says 0 rather than
	# going silent — the always-present half, without which a constant-303 field
	# passes the check above. `strjq!` with tojson, not a contains:
	# `"dropped_substitute":0` is a PREFIX of `:0.0`, so it accepts the float an
	# untyped literal produces, and the validator's floor($v) == $v accepts it
	# too — two gates aimed at one field, both blind to a float under an integer
	# key.
	check!("...while a completion with no substitute to drop reports integer 0", strjq!(ctx, ["complete", resess, "304"], ".data.dropped_substitute | tojson") == "0")?
	# ...and completing WITH the substitute is a promotion, not a loss: the caller
	# still holds the link, so naming it released would report a destruction that
	# did not happen. That is the whole content of `prior.s != activity_id`, and
	# the only input separating it from a bare `prior.s` — `released = prior.s`
	# survived both other checks. Staged through `skip`, NOT by bolting a
	# substitute onto this done row: a promotion is reachable in two commands,
	# and hand-editing probes the impossible pair one block below the comment
	# declaring it impossible.
	promosess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "endurance", "promotion probe", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["skip", promosess, "did 305p instead", "3050"])
	# ...and the payload is read from the run that HAD the substitute. `strjq!` re-invokes
	# the command, so using it here measured a SECOND run — by which time the first had
	# NULLed the link, making `dropped_substitute` 0 under every implementation. That is the
	# third vacuous check this file has grown while closing the previous one, and all three
	# were in EDITED assertions rather than new ones: a rewritten check carries the label
	# and comment of the one that worked, which is what makes it invisible.
	promo = stride!(ctx.bin, ctx.home, ["complete", promosess, "3050"])
	check!("...and promoting the substitute to the completion drops nothing", Str.trim(sh!("printf '%s' '${promo}' | jq -r '.data.dropped_substitute | tojson'")) == "0")?
	# ...and the HUMAN line needs its own staging for the same reason: after the
	# line above the substitute is NULL, so a re-run asserts nothing. The note's
	# guard and its value must both read `released`, or it prints "dropping
	# substitute activity 0".
	promo2 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "promotion probe 2", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["skip", promo2, "did 3051 instead", "3051"])
	check!("...nor says so in the human line", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", promo2, "3051"]), "dropping substitute")))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${promosess}, ${promo2}); DELETE FROM activities WHERE id IN (3050, 3051);")
	# the COMPLETION arm of the claim guard: an activity that already completed a
	# session refuses a second claim, naming the session and the permanence
	dc2sess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "endurance", "completion claim probe", "r"], ".data.id"))
	dc2 = stride!(ctx.bin, ctx.home, ["skip", dc2sess, "try to reclaim", "304"])
	check!("a completing activity refuses a second claim", Str.contains(dc2, "activity_already_linked") and Str.contains(dc2, "completions are permanent"))?
	_ = stride!(ctx.bin, ctx.home, ["skip", dc2sess, "cleanup"])
	# `none` is the explicit release path the refusal message points at
	relsess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "release probe", "r"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (305,'to be released','Ride','${ctx.d1}T06:00:00Z',1800,9000);")
	_ = stride!(ctx.bin, ctx.home, ["skip", relsess, "with sub", "305"])
	rel_out = stride!(ctx.bin, ctx.home, ["skip", relsess, "changed my mind", "none"])
	check!("skip none releases the link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${relsess};")) == "0")?
	check!("...and reports WHICH id it released, as a number", Str.contains(rel_out, "\"released_substitute\":305"))?
	# releasing when nothing is linked must not claim otherwise
	norel = stride!(ctx.bin, ctx.home, ["skip", relsess, "third wording", "none"])
	check!("none on an unlinked session claims nothing", !(Str.contains(norel, "released_substitute")))?
	# a steal is SURFACED, never silent: re-link 305, supersede, claim it elsewhere
	_ = stride!(ctx.bin, ctx.home, ["skip", relsess, "with sub again", "305"])
	relsup = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "supersedes release probe", "r"], ".data.id"))
	steal_out = stride!(ctx.bin, ctx.home, ["skip", relsup, "did 305 instead", "305"])
	check!("a steal names the session it released", Str.contains(steal_out, "released_substitute_of"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${relsess}, ${relsup}, ${dc2sess}); DELETE FROM activities WHERE id = 305;")

	# a DONE session refuses skip: flipping it would leave a skipped row
	# displaying a completion — falsified adherence, guarded at the mechanism
	done_skip = stride!(ctx.bin, ctx.home, ["skip", resess, "trying to unskip history"])
	check!("skipping a done session is refused, naming the activity", Str.contains(done_skip, "session_done") and Str.contains(done_skip, "activity 304"))?
	check!("...and the row is untouched", Str.trim(sql!(ctx.db, "SELECT status || '|' || COALESCE(completed_activity_id,0) FROM planned_sessions WHERE id = ${resess};")) == "done|304")?
	check!("skip none on a done session is refused too", Str.contains(stride!(ctx.bin, ctx.home, ["skip", resess, "x", "none"]), "session_done"))?

	# a rest day completed bare clears any lingering substitute the same way
	restsess = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "rest", "rest probe", "r"], ".data.id"))
	_ = sql!(ctx.db, "UPDATE planned_sessions SET substitute_activity_id = 303 WHERE id = ${restsess};")
	rest_out = stride!(ctx.bin, ctx.home, ["complete", restsess])
	check!("bare rest completion clears the substitute link", Str.trim(sql!(ctx.db, "SELECT COALESCE(substitute_activity_id,0) FROM planned_sessions WHERE id = ${restsess};")) == "0")?
	# ...and reports the same two fields as the activity form, because it is the SAME
	# command under the same schema. `replaced_activity` is honestly 0 here — a bare rest
	# completion links no activity — but `dropped_substitute` is not: this arm runs the
	# identical `substitute_activity_id = NULL`, so it destroys the link the same way.
	check!("...and reports the substitute it dropped", Str.contains(rest_out, "\"dropped_substitute\":303"))?
	check!("...with replaced_activity an INTEGER 0, a rest completion linking nothing", strjq!(ctx, ["complete", restsess], ".data.replaced_activity | tojson") == "0")?
	# the NULL-link arm: a completed rest day refuses skip with its own wording —
	# this also pins the COALESCE that keeps a NULL from hard-failing the decoder
	check!("a completed rest day refuses skip in the NULL-link wording", Str.contains(stride!(ctx.bin, ctx.home, ["skip", restsess, "x"]), "completed rest day"))?
	# ...and the INVARIANT the whole scenario leans on, measured rather than
	# claimed: a row cannot hold both a completion and a substitute (Plan.roc),
	# which is what makes the replace-and-restore remedy exactly invertible.
	#
	# The pairing count ALONE is not a measurement: every scenario above clears
	# the substitute link as it goes, so "none paired" over an empty half is true
	# of any implementation (comp=3, sub=0, pairs=0). So stage one
	# substitute-holding row reachably (`week add` + `skip`, no hand edit) and
	# assert all three numbers: both kinds present, none paired. `sub > 0` is
	# STAGED, so it only goes red if the staging breaks; `comp > 0` is INHERITED
	# from rows other scenarios left — if a cleanup upstream drops it, stage a
	# completed row, don't weaken the check.
	#
	# Activity 303, not 306: the B-scenario deletes 306-309 at its cleanup, and a
	# skip naming a deleted activity links nothing — exactly how the first staging
	# left sub=0 while looking staged. Whole-table scope: a later fixture that
	# legitimately hand-edits a paired row would trip this naming the plan
	# scenario — the cheap direction to be wrong in.
	inv_sub = Str.trim(strjq!(ctx, ["week", "add", "2099-10-09", "endurance", "invariant substitute holder", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["skip", inv_sub, "did 303 instead", "303"])
	inv_counts = Str.trim(sql!(ctx.db, "SELECT 'comp=' || SUM(c) || ' sub=' || SUM(s) || ' pairs=' || SUM(c*s) FROM (SELECT (COALESCE(completed_activity_id,0) <> 0) AS c, (COALESCE(substitute_activity_id,0) <> 0) AS s FROM planned_sessions);"))
	check!("no row holds both a completion and a substitute, over rows of both kinds (${inv_counts})", !(Str.contains(inv_counts, "comp=0 ")) and !(Str.contains(inv_counts, "sub=0 ")) and Str.ends_with(inv_counts, "pairs=0"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${inv_sub};")
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${today_sess}, ${extra_sess}, ${replan}, ${resess}, ${restsess}); DELETE FROM activities WHERE id IN (300, 303, 304);")

	# ── plan history + adherence: planned-vs-actual from ONE call.
	# Self-contained probes on in-window dates (the 2099 lifecycle sessions
	# above sit outside the 28d window on purpose), cleaned up after.
	ph1 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d1}", "endurance", "history probe skip", "r"], ".data.id"))
	ph2 = Str.trim(strjq!(ctx, ["week", "add", "${ctx.d2}", "threshold", "history probe sub", "r"], ".data.id"))
	_ = stride!(ctx.bin, ctx.home, ["skip", ph1, "weather"])
	_ = stride!(ctx.bin, ctx.home, ["skip", ph2, "did the row instead", "102"])
	check!("history row carries the skip reason", strjq!(ctx, ["plan"], ".data.plan_history_28d[] | select(.id == ${ph1}) | .status == \"skipped\" and .skipped_reason == \"weather\"") == "true")?
	check!("history row carries the substitute link AND its date", strjq!(ctx, ["plan"], ".data.plan_history_28d[] | select(.id == ${ph2}) | (.substitute_activity_id == 102) and (.completed_on | length == 10)") == "true")?
	# the adherence identity: every in-window session is exactly one of
	# completed / skipped / rested / still_open — leftover-proof, no magic totals
	check!("adherence counts partition the planned set", strjq!(ctx, ["plan"], ".data.adherence_28d | .planned == (.completed + .skipped + .rested + .still_open)") == "true")?
	check!("substituted is a subset of skipped", strjq!(ctx, ["plan"], ".data.adherence_28d | .substituted <= .skipped and .substituted >= 1") == "true")?
	check!("completion_pct is a raw number", strjq!(ctx, ["plan"], ".data.adherence_28d.completion_pct | type") == "number")?
	# 101 and 102 are both LINKED at this point (completion + substitute), so an
	# unplanned probe activity proves the counter counts only unreferenced work
	before_unplanned = Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (399,'unplanned probe','Ride','${ctx.d2}T12:00:00Z',1800);")
	after_unplanned = Str.trim(strjq!(ctx, ["plan"], ".data.adherence_28d.unplanned_activities"))
	check!("an unreferenced activity raises the unplanned count by one", sfloat(after_unplanned) == sfloat(before_unplanned) + 1.0)?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 399; DELETE FROM planned_sessions WHERE id IN (${ph1}, ${ph2});")

	check!("complete non-numeric id", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "abc", "101"]), "bad_id"))?
	check!("week add rest id 3", strjq!(ctx, ["week", "add", "2099-01-02", "rest", "planned rest", "recovery"], ".data.id") == "3")?
	check!("week add vo2max id 4", strjq!(ctx, ["week", "add", "2099-01-03", "vo2max", "intervals", "stimulus"], ".data.id") == "4")?
	check!("non-rest bare complete refused", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "4"]), "activity_required"))?
	# Refusing is not enough — the id lives in the database, and a message that names the
	# rule without naming the ids leaves the reader with no way forward short of opening
	# SQLite. The refusal must show the exact command AND the candidate activities.
	bare_refusal = stride!(ctx.bin, ctx.home, ["complete", "4"])
	check!("...and shows the command to run", Str.contains(bare_refusal, "stride complete 4 <activity_id>"))?
	# session 4 is 2099-01-03 and the fixture activity 101 is not within a day of it, so
	# this exercises the EMPTY branch — which must still hand the reader a next step
	check!("...and says what to do when nothing is near", Str.contains(bare_refusal, "No activities recorded within a day"))?
	# ...and the NON-empty branch, which is the whole point of the change: the
	# two checks above assert text that BOTH branches emit, so they cannot tell
	# a working lookup from a dead one that returns [] every time.
	near_date = Str.trim(sql!(ctx.db, "SELECT substr(start_local,1,10) FROM activities WHERE id=101;"))
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','${near_date}','endurance','needs an id','r','open');")
	near_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	near_refusal = stride!(ctx.bin, ctx.home, ["complete", near_id])
	check!("a refusal lists the activity ids actually near that date", Str.contains(near_refusal, "Activities near that date"))?
	check!("...naming the real activity, not a placeholder", Str.contains(near_refusal, "101"))?
	# ...and an UNRANKABLE timestamp cannot be candidate #1: this list is
	# the write path's shortlist — the pick becomes `completed_activity_id` — so
	# a valid date with an impossible time (`T37:00:00`) must not sort above
	# every real row. The guard's domain must equal its
	# consumer's — and unrankable rows sort LAST rather than being excluded: a
	# row that needs repair must stay visible.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (7701,'impossible time','Ride','${near_date}T37:00:00Z',3600,20000);")
	# Which id appears FIRST in the hint, read through the shell — the file has no
	# string-index helper and adding one for a single comparison is more surface than the
	# assertion is worth.
	first_cand = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' complete ${near_id} 2>&1 | grep -oE '^  (101|7701)  ' | head -1 | tr -d ' '"))
	check!("...ranking a real timestamp above an unrankable one", first_cand == "101")?
	check!("...while still LISTING the unrankable row, which needs repair rather than hiding", Str.contains(stride!(ctx.bin, ctx.home, ["complete", near_id]), "7701"))?
	# ...and a bad DATE with a fine time — the other half of the rule, which the
	# time half cannot subsume: `datetime('2026-02-30T09:00:00')` is non-NULL on
	# BOTH sqlite versions in play, so the row is rankable either way and only the
	# round-trip date test catches it.
	# ITS OWN SESSION, on a month boundary, or the probe is INERT:
	# candidate_activities! filters the window BEFORE it orders, so a `1000-02-30`
	# row planted against a 2026 session was discarded lexically and the assertion
	# could only ever see the real activity. A 2026-02-28 target gives the window
	# ['2026-02-27','2026-03-02'), which an impossible 2026-02-30 lands inside.
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 7701;")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (7702,'impossible date','Ride','2026-02-30T09:00:00Z',3600,20000),(7703,'real feb ride','Ride','2026-02-28T09:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('2026-02-28T00:00:00Z','2026-02-28','endurance','feb boundary probe','r','open');")
	feb_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	check!("...and BOTH candidates reach the ranker, so the next check is not vacuous", Str.contains(stride!(ctx.bin, ctx.home, ["complete", feb_id]), "7702") and Str.contains(stride!(ctx.bin, ctx.home, ["complete", feb_id]), "7703"))?
	check!("...with an unreadable DATE losing to a real one, not only an unreadable time", Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' complete ${feb_id} 2>&1 | grep -oE '^  (7702|7703)  ' | head -1 | tr -d ' '")) == "7703")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${feb_id};")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (7702, 7703);")
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${near_id};")
	check!("rest bare complete", Str.contains(stride!(ctx.bin, ctx.home, ["complete", "3"]), "\"rest\":true"))?
	check!("rest is done in db", Str.trim(sql!(ctx.db, "SELECT status FROM planned_sessions WHERE id=3;")) == "done")?
	_ = stride!(ctx.bin, ctx.home, ["skip", "4", "cleanup"])
	check!("pending_sessions 0", strjq!(ctx, ["summary"], ".data.pending_sessions") == "0")?
	check!("plan open_sessions empty", strjq!(ctx, ["plan"], ".data.open_sessions | length") == "0")?
	check!("bare week is week-scoped (no far-future 2099 sessions)", strjq!(ctx, ["week"], "[.data[].target_date] | map(select(. >= \"2099\")) | length") == "0")?
	# a day that ends up FULLY skipped shows only its FINAL tombstone. With no live session on
	# the date, supersession falls to the "is there a LATER row?" arm — without it every earlier
	# draft leaked through and a re-planned-then-missed day rendered as near-identical duplicate
	# rows. Dated ctx.today because the bare `week` view is scoped to the current week — and
	# ctx.today is the suite's ONE time source (captured once at startup), so these assertions
	# can't straddle a midnight boundary the way a freshly-sampled clock could.
	check!("today draft id 5", strjq!(ctx, ["week", "add", ctx.today, "strength", "draft", "r"], ".data.id") == "5")?
	_ = stride!(ctx.bin, ctx.home, ["skip", "5", "re-tag as upper body"])
	check!("today final id 6", strjq!(ctx, ["week", "add", ctx.today, "strength", "final", "r"], ".data.id") == "6")?
	_ = stride!(ctx.bin, ctx.home, ["skip", "6", "exhausted"])
	check!("fully-skipped day shows ONE row", strjq!(ctx, ["week"], "[.data[] | select(.target_date==\"${ctx.today}\")] | length") == "1")?
	check!("fully-skipped day shows the FINAL tombstone", strjq!(ctx, ["week"], ".data[] | select(.target_date==\"${ctx.today}\") | .id") == "6")?
	check!("week all keeps every draft", strjq!(ctx, ["week", "all"], "[.data[] | select(.target_date==\"${ctx.today}\")] | length") == "2")?
	# A session completed by an activity from ANOTHER day must not render exactly
	# like one completed on time, or the plan implies the work happened on the date
	# it was prescribed for. The completing activity's own day is shown when they differ.
	# Activity 101 lives on ctx.d1, so target a fixed date it cannot coincide with.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2025-01-15','endurance','early ride','r','open');")
	early_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	date_101 = Str.trim(sql!(ctx.db, "SELECT substr(start_local,1,10) FROM activities WHERE id=101;"))
	# 101 already completes session 2, and one activity tells one story:
	# the early session completes with its own activity on 101's date
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (302,'early evidence','Ride','${date_101}T08:00:00Z',1800,10000);")
	_ = stride!(ctx.bin, ctx.home, ["complete", early_id, "302"])
	# The control has to be an ON-TIME session checked BY ID. Asserting the output merely
	# contains "│ done " is a false positive: it is a prefix of "│ done (Fri ...", so the
	# check passed even when every row carried a date.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','${date_101}','endurance','same day ride','r','open');")
	ontime_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	# 101 already completes early_id, and one activity tells one story now
	# — the on-time control gets its own same-day activity
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (301,'same day spin','Ride','${date_101}T12:00:00Z',1800,10000);")
	_ = stride!(ctx.bin, ctx.home, ["complete", ontime_id, "301"])
	ontime_status = strjq!(ctx, ["week", "all"], ".data[] | select(.id==${ontime_id}) | .status_shown")
	early_status = strjq!(ctx, ["week", "all"], ".data[] | select(.id==${early_id}) | .status_shown")
	# Every assertion selects its OWN row by id. Matching the whole plan output for
	# "done (" proved nothing: session 2 is completed with activity 101 earlier in this
	# scenario, so that string is already present regardless of what this row renders.
	check!("an on-time session renders exactly done", ontime_status == "done")?
	check!("the early one carries its real completion date", Str.starts_with(early_status, "done (") and Str.contains(early_status, date_101))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${ontime_id}; DELETE FROM activities WHERE id IN (301, 302);")
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${early_id};")
	# `week all` sections. Partition is by WEEK so no row appears twice, and rows
	# older than last week are COUNTED rather than silently dropped — `week all` still
	# means all, and the JSON payload keeps every row.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2099-06-01','vo2max','far future session','r','open');")
	fut_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2020-01-06','rest','ancient session','r','skipped');")
	old_id = Str.trim(sql!(ctx.db, "SELECT MAX(id) FROM planned_sessions;"))
	all_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
	check!("week all has the three sections", Str.contains(all_h, "── upcoming ──") and Str.contains(all_h, "── this week ──") and Str.contains(all_h, "── last week ──"))?
	# Both ids are visible, because they are different things and the table was the only
	# place either appeared. Session 2 was completed by activity 101 above; asserting the
	# ACTIVITY id proves the new column carries a real value rather than a placeholder,
	# and the header proves the column exists at all even if no row happens to be done.
	check!("the week table has an activity column", Str.contains(all_h, "activity"))?
	check!("...showing the linked activity for a done session", Str.contains(all_h, "101"))?
	# anchor on the seeded target_date, not the detail text: `date` is its own
	# non-wrapping column, and 2099/2020 are sentinels that cannot appear by accident.
	# (The bare id would be worse than either — a 2-3 digit number matches digits in the
	# date and load cells of unrelated rows, so the negative check would go flaky.)
	check!("a future session lands in the table", Str.contains(all_h, "2099-06-01"))?
	check!("an ancient session is not rendered", !(Str.contains(all_h, "2020-01-06")))?
	check!("but it is counted, not dropped", Str.contains(all_h, "older session not shown"))?
	# sections partition by DATE ALONE. An open-only `upcoming` would leave a future-dated
	# skipped row in no section AND outside the hidden count — silently gone, which is the
	# one thing `week all` must never do. Skipping next week in advance is ordinary use.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','2099-06-02','rest','future skip','r','skipped');")
	skip_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
	check!("a future-dated skipped session still renders", Str.contains(skip_h, "2099-06-02"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = '2099-06-02';")
	# JSON stays a FLAT array carrying every row — sections are presentation only
	# an unparseable target_date belongs to no week. `week add` stores the date string
	# verbatim, so a typo reaches this code path; collapsing it to day 0 would count it
	# as "older" and claim it was in the past. It must be named as undated instead.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) VALUES ('0','tomorrow','vo2max','typo date','r','open');")
	undated_h = stride_human!(ctx.bin, ctx.home, ["week", "all"])
	check!("an undated session is counted as undated, not as older", Str.contains(undated_h, "1 undated"))?
	check!("and it is not silently filed under a week", !(Str.contains(undated_h, "typo date")))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = 'tomorrow';")
	check!("json still carries the ancient row", strjq!(ctx, ["week", "all"], "[.data[] | select(.id==${old_id})] | length") == "1")?
	check!("json carries the future row too", strjq!(ctx, ["week", "all"], "[.data[] | select(.id==${fut_id})] | length") == "1")?
	check!("bare week is unsectioned", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["week"]), "── upcoming ──")))?
	# `week all` must mean ALL — the older-count and its "json has every row"
	# pointer are both lies if the query truncates. Seed past 100 rows and check
	# nothing is dropped. A recursive CTE, not INSERT..SELECT FROM
	# planned_sessions: that only adds as many rows as already exist (~30 here),
	# never crosses 100, and the check would pass against a capped build.
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (created_at, target_date, session_type, detail, rationale, status) WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM c WHERE x<150) SELECT '0','2019-03-04','rest','bulk filler','r','skipped' FROM c;")
	total = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions;"))
	check!("week all returns every row past the old 100 cap", strjq!(ctx, ["week", "all"], ".data | length") == total)?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date = '2019-03-04';")
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (${fut_id}, ${old_id});")
	Ok({})
}

# ── relabel: label-only edit of a session in ANY status ─────────────────────
# The frozen case: a done session's label was uneditable — `week add` only revises OPEN
# dates, so a day-swap left "endurance / long easy ride" on a completed threshold and the
# only fixes were a duplicate row plus a skip tombstone, or hand-run SQL. Everything here
# is self-contained: the session id is CAPTURED from week add (never assumed), and every
# inserted row is deleted at the end per the positional-id rule.
b_relabel! : Ctx => Try({}, _)
b_relabel! = |ctx| {
	rid = Str.trim(strjq!(ctx, ["week", "add", "2099-05-05", "endurance", "long easy ride", "base"], ".data.id"))
	check!("the relabel fixture got a session id at all", !(Str.is_empty(rid)) and rid != "null")?
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (9330,'relabel evidence','Ride','2099-05-05T09:00:00Z',3600,30000,200,200,1);")
	_ = stride!(ctx.bin, ctx.home, ["complete", rid, "9330"])
	check!("...and it really is DONE before the label edit, or this block tests week add", Str.trim(sql!(ctx.db, "SELECT CAST(status AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "done")?
	# drain pending scoring FIRST, so the computed: 0 check below measures the relabel
	# and not the fixture's own arrival
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("relabel edits a DONE session's label and echoes the same id", strjq!(ctx, ["relabel", rid, "threshold", "3x12min @ 230W"], ".data.id") == rid)?
	check!("...and reports the untouched status, the proof the edit was cosmetic", strjq!(ctx, ["relabel", rid, "threshold", "3x12min @ 230W"], ".data.status") == "done")?
	check!("...and the new detail landed in the row", Str.trim(sql!(ctx.db, "SELECT CAST(detail AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "3x12min @ 230W")?
	# from the ROW, not the payload: the echoed type is read back now, but this check
	# must hold even if that echo ever regresses to echoing the input — a neutered
	# type-write passed all eleven original checks while the JSON claimed the edit
	check!("...and the new TYPE landed in the row — the edit this command exists for", Str.trim(sql!(ctx.db, "SELECT CAST(session_type AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "threshold")?
	check!("...and the completion link survived the edit", Str.trim(sql!(ctx.db, "SELECT COALESCE(completed_activity_id, 0) FROM planned_sessions WHERE id = ${rid};")) == "9330")?
	check!("...and an OMITTED rationale keeps the stored one", Str.trim(sql!(ctx.db, "SELECT CAST(rationale AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "base")?
	_ = stride!(ctx.bin, ctx.home, ["relabel", rid, "threshold", "3x12min @ 230W", "day-swapped with Sunday"])
	check!("...and a GIVEN rationale replaces it", Str.trim(sql!(ctx.db, "SELECT CAST(rationale AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "day-swapped with Sunday")?
	# cosmetic by construction: the UPDATE names three descriptive columns and nothing
	# else, so there is nothing for analyze to rescore
	check!("relabel triggers no recompute — analyze after it reports computed: 0", strjq!(ctx, ["analyze"], ".data.computed") == "0")?
	check!("an unknown id is refused, same code as complete/skip", strjq!(ctx, ["relabel", "99999", "endurance", "x"], ".error.code") == "session_not_found")?
	check!("...and a non-numeric id is bad_id, not a crash or a silent no-op", strjq!(ctx, ["relabel", "abc", "endurance", "x"], ".error.code") == "bad_id")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9330; DELETE FROM activities WHERE id = 9330; DELETE FROM planned_sessions WHERE id = ${rid};")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── structured prescription targets (ADR 0014) ────────────────────────────────
# Self-contained and LAST among the planned-session scenarios: every session id is
# CAPTURED from week add, every inserted row deleted at the end. Activity 977 gets its
# work segments inserted directly (the reps fixtures' pattern) and analyze is
# deliberately NOT run while they must survive — analyze deletes and re-detects
# segments for rows it scores, and 977 has no stream to re-detect from.
b_targets! : Ctx => Try({}, _)
b_targets! = |ctx| {
	tid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], ".data.id"))
	check!("a targeted week add echoes target_known", strjq!(ctx, ["week", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], ".data.target_known") == "true")?
	check!("...with the parsed magnitudes, not the literal", strjq!(ctx, ["week", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"], "[.data.target_reps, .data.target_dur_s, .data.target_watts] | join(\",\")") == "3,720,230")?
	# a revise REPLACES the prescription wholesale — omitting the target clears
	# it. Asserted from the ROW, not the echo: plan_echo reports the INPUT
	# (target_known false because none was passed), which is true of a correct
	# binary and still true of one whose UPDATE quietly keeps the old numbers.
	# The row is the evidence.
	check!("re-planning the date without a target CLEARS it (echo)", strjq!(ctx, ["week", "add", "2099-09-04", "threshold", "revised prose only", "r"], ".data.target_known") == "false")?
	check!("...and the ROW really lost the numbers, not just the echo", Str.trim(sql!(ctx.db, "SELECT COALESCE(target_reps, 0) FROM planned_sessions WHERE id = ${tid};")) == "0")?
	_ = stride!(ctx.bin, ctx.home, ["week", "add", "2099-09-04", "threshold", "3x12 for match", "build", "3x12:00@230W"])
	check!("a malformed literal is refused at the door", strjq!(ctx, ["week", "add", "2099-09-05", "vo2max", "bad", "r", "5x3:00@nonsense"], ".error.code") == "bad_target")?
	check!("plan's open sessions carry the standing target", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${tid})][0] | [.target_known, (.target_reps|tostring)] | join(\",\")") == "true,3")?
	# the actual side: three power work reps at 236/233/230 W, ~12:00 each
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (977,'match probe','Ride','2099-09-04T10:00:00Z',3600,30000),(978,'segmentless','Ride','2099-09-05T10:00:00Z',3600,30000);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (977,0,'warmup',0,300,120,'power'),(977,1,'work',300,720,236,'power'),(977,2,'recovery',1020,240,100,'power'),(977,3,'work',1260,715,233,'power'),(977,4,'recovery',1975,240,100,'power'),(977,5,'work',2215,725,230,'power');")
	check!("completing a targeted session reports both sides known", strjq!(ctx, ["complete", tid, "977"], "[.data.target_known, .data.detected_known] | join(\",\")") == "true,true")?
	check!("...reps_delta is arithmetic on the two rep counts", strjq!(ctx, ["complete", tid, "977"], ".data.reps_delta") == "0")?
	check!("...watts_pct is the detected mean against the target", strjq!(ctx, ["complete", tid, "977"], ".data.watts_pct | floor") == "101")?
	check!("...and the detected mean duration is the work-rep average", strjq!(ctx, ["complete", tid, "977"], ".data.detected_mean_dur_s") == "720")?
	check!("...and the human line states both sides as numbers", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", tid, "977"]), "(target 3x12:00@230W; detected 3×~12:00 @ 233W)"))?
	# a target with nothing to compare against says so instead of inventing zeros
	tid2 = Str.trim(strjq!(ctx, ["week", "add", "2099-09-06", "threshold", "another", "r", "4x8:00@250W"], ".data.id"))
	check!("a targeted session against a segment-less activity flags the absent side", strjq!(ctx, ["complete", tid2, "978"], "[.data.target_known, .data.detected_known, (.data.watts_pct|tostring)] | join(\",\")") == "true,false,0")?
	# ...and an untargeted completion carries no phantom numbers in either direction
	tid3 = Str.trim(strjq!(ctx, ["week", "add", "2099-09-07", "endurance", "plain", "r"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (979,'plain ride','Ride','2099-09-07T10:00:00Z',3600,30000);")
	check!("an untargeted completion reports both flags false", strjq!(ctx, ["complete", tid3, "979"], "[.data.target_known, .data.detected_known] | join(\",\")") == "false,false")?
	# ── every other signal (ADR 0019): a heart-rate band, an HR zone and a pace,
	# each scored on completion against the linked activity's own signal. Ids are
	# captured and every row this leg inserts is deleted with the rest below.
	hid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-08", "endurance", "z2 by heart rate", "base", "1x60:00@HR125-147"], ".data.id"))
	check!("an HR-band target echoes its kind and canonical literal", strjq!(ctx, ["week", "add", "2099-09-08", "endurance", "z2 by heart rate", "base", "1x60:00@HR125-147"], "[.data.target_known, .data.target_kind, .data.target_literal, .data.target_hr_lo, .data.target_hr_hi, .data.target_watts] | map(tostring) | join(\",\")") == "true,hr,1x1:00:00@HR125-147,125,147,0")?
	check!("...and stores the literal while the power columns stay empty", Str.trim(sql!(ctx.db, "SELECT CAST(target_literal AS TEXT) || ',' || COALESCE(target_reps, 0) || ',' || COALESCE(target_watts, 0) FROM planned_sessions WHERE id = ${hid};")) == "1x1:00:00@HR125-147,0,0")?
	check!("plan's open sessions carry an HR target's kind and band", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${hid})][0] | [.target_kind, .target_hr_lo, .target_hr_hi] | map(tostring) | join(\",\")") == "hr,125,147")?
	check!("...and the week view carries its literal", strjq!(ctx, ["week", "all"], "[.data[] | select(.id == ${hid})][0].target_literal") == "1x1:00:00@HR125-147")?
	check!("a zone target is refused unless it is a real zone", strjq!(ctx, ["week", "add", "2099-09-09", "endurance", "bad zone", "r", "1x90:00@Z7"], ".error.code") == "bad_target")?
	check!("...and a pace written in a unit no sport reads over", strjq!(ctx, ["week", "add", "2099-09-09", "endurance", "bad unit", "r", "5x4:00@4:10/furlong"], ".error.code") == "bad_target")?
	# the HR stream: t 0..40 at 120,130,140,150,150 bpm. The first sample only anchors
	# the clock, so 130 and 140 credit 10 s each inside 125-147 and the two 150s 10 s
	# each above it; the mean is over all five samples
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9801,'hr probe','Ride','2099-09-08T10:00:00Z',3600,30000),(9802,'no stream','Ride','2099-09-10T10:00:00Z',3600,30000);")
	_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9801, '{\"time\":{\"data\":[0,10,20,30,40]},\"heartrate\":{\"data\":[120,130,140,150,150]}}');")
	check!("completing an HR target reports seconds under, inside and over the band", strjq!(ctx, ["complete", hid, "9801"], "[.data.exec_known, .data.hr_under_s, .data.hr_in_s, .data.hr_over_s, (.data.hr_mean | round)] | map(tostring) | join(\",\")") == "true,0,20,20,138")?
	check!("...leaving the power comparison at its flagged zeros", strjq!(ctx, ["complete", hid, "9801"], "[.data.target_known, .data.reps_delta, .data.watts_pct] | map(tostring) | join(\",\")") == "true,0,0")?
	check!("...and the human line states the band's seconds", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", hid, "9801"]), "(target 1x1:00:00@HR125-147; HR in band 0:20, over 0:20, under 0:00, mean 138 bpm)"))?
	check!("...and stores that result on the session for the window's plan view", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${hid};")) == "HR in band 0:20, over 0:20, under 0:00, mean 138 bpm")?
	hid2 = Str.trim(strjq!(ctx, ["week", "add", "2099-09-10", "endurance", "hr, no strap", "r", "1x60:00@HR125-147"], ".data.id"))
	check!("an HR target on an activity with no HR stream names the gap", strjq!(ctx, ["complete", hid2, "9802"], "[.data.exec_known, .data.exec_reason, .data.hr_in_s] | map(tostring) | join(\",\")") == "false,no_hr_stream,0")?
	# the zone split comes from activity_metrics, as analyze stored it
	zid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-11", "endurance", "z2", "r", "1x90:00@Z2"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9803,'zone probe','Ride','2099-09-11T10:00:00Z',3600,30000); INSERT INTO activity_metrics (activity_id,z1_s,z2_s,z3_s,z4_s,z5_s,hr_samples_total,metrics_rev) VALUES (9803,100,200,300,50,10,660,1);")
	check!("completing a zone target splits time below, inside and above the zone", strjq!(ctx, ["complete", zid, "9803"], "[.data.exec_known, .data.target_zone, .data.zone_below_s, .data.zone_in_s, .data.zone_above_s] | map(tostring) | join(\",\")") == "true,2,100,200,360")?
	# `rate` invalidates the activity's metrics and segments; the stored result
	# must not be rebuilt from those emptied tables, only by the analyze that
	# recomputes them
	zone_result = Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${zid};"))
	_ = stride!(ctx.bin, ctx.home, ["rate", "9803", "5"])
	check!("rating a completed activity leaves its stored target result for analyze to refresh (got ${zone_result})", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${zid};")) == zone_result and Str.starts_with(zone_result, "in zone"))?
	_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id = 9803; INSERT OR REPLACE INTO activity_metrics (activity_id,z1_s,z2_s,z3_s,z4_s,z5_s,hr_samples_total,metrics_rev) VALUES (9803,100,200,300,50,10,660,1);")
	# pace: a run with no detected reps reads its whole moving portion (10 km in
	# 2500 s is 4.0 m/s, 4:10/km). A hill-rep run is the other basis: the detector's
	# segments carry GRADE-ADJUSTED speed (4.0 m/s, 4:10/km), while the distance
	# stream covers 1000 m in each 280 s rep, an actual 4:40/km. The detected basis
	# must report the actual pace, so 280 s/km and 89% of the target's speed.
	pid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-12", "threshold", "tempo", "r", "5x4:00@4:10/km"], ".data.id"))
	pid2 = Str.trim(strjq!(ctx, ["week", "add", "2099-09-13", "threshold", "reps", "r", "5x4:00@4:10/km"], ".data.id"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9804,'tempo run','Run','2099-09-12T10:00:00Z',2500,10000),(9805,'hill reps','Run','2099-09-13T10:00:00Z',2500,8000),(9806,'pool','Swim','2099-09-14T10:00:00Z',2000,2000),(9807,'easy run','Run','2099-09-15T10:00:00Z',1800,5000);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (9805,0,'work',300,280,4.0,'pace'),(9805,1,'work',700,280,4.0,'pace'),(9805,2,'work',1100,280,4.0,'pace'),(9805,3,'work',1500,280,4.0,'pace'),(9805,4,'work',1900,280,4.0,'pace');")
	_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9805, '{\"time\":{\"data\":[0,300,580,700,980,1100,1380,1500,1780,1900,2180,2500]},\"distance\":{\"data\":[0,1000,2000,2300,3300,3600,4600,4900,5900,6200,7200,8000]}}');")
	check!("a pace target with no detected reps reads the whole moving portion", strjq!(ctx, ["complete", pid, "9804"], "[.data.exec_known, .data.pace_basis, (.data.pace_actual_s | round), (.data.pace_pct | round), .data.pace_reps] | map(tostring) | join(\",\")") == "true,whole,250,100,0")?
	check!("...and detected hill reps report their ACTUAL pace, not the grade-adjusted one", strjq!(ctx, ["complete", pid2, "9805"], "[.data.pace_basis, (.data.pace_actual_s | round), (.data.pace_pct | round), .data.pace_reps, .data.pace_reps_delta] | map(tostring) | join(\",\")") == "detected,280,89,5,0")?
	# a swim set by distance against a pool session: 2000 m in 2000 s is 1:40/100m
	sid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-14", "threshold", "swim set", "r", "10x100m@1:40/100m"], ".data.id"))
	check!("a distance-rep swim target echoes its rep length", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${sid})][0] | [.target_dist_m, .target_dur_s, .target_pace_unit] | map(tostring) | join(\",\")") == "100,0,/100m")?
	check!("...and scores per 100 m against the pool session", strjq!(ctx, ["complete", sid, "9806"], "[.data.exec_known, (.data.pace_actual_s | round)] | map(tostring) | join(\",\")") == "true,100")?
	# a pace unit read over another sport family compares nothing, and says why
	sid2 = Str.trim(strjq!(ctx, ["week", "add", "2099-09-15", "threshold", "row split on a run", "r", "6x500m@1:55/500m"], ".data.id"))
	check!("a rowing split completed by a run names the unit mismatch", strjq!(ctx, ["complete", sid2, "9807"], "[.data.exec_known, .data.exec_reason] | map(tostring) | join(\",\")") == "false,pace_unit_mismatch")?
	# an RPE target is judged on the session's own rating: absent until `stride
	# rate` stores one, then reported beside the target. Strength has no stream, so
	# this is the one target a lifting day can carry.
	rid = Str.trim(strjq!(ctx, ["week", "add", "2099-09-16", "strength", "full body", "r", "1x45:00@RPE6"], ".data.id"))
	check!("an RPE target echoes its kind, literal and rating", strjq!(ctx, ["plan"], "[.data.open_sessions[] | select(.id == ${rid})][0] | [.target_kind, .target_literal, .target_rpe, .target_watts] | map(tostring) | join(\",\")") == "rpe,1x45:00@RPE6,6,0")?
	check!("...and a rating outside 1-10 is refused", strjq!(ctx, ["week", "add", "2099-09-17", "strength", "bad", "r", "1x45:00@RPE11"], ".error.code") == "bad_target")?
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (9808,'lift','WeightTraining','2099-09-16T10:00:00Z',2700);")
	check!("completing an RPE target before a rating names the gap", strjq!(ctx, ["complete", rid, "9808"], "[.data.exec_known, .data.exec_reason, .data.rpe_known, .data.rpe_actual] | map(tostring) | join(\",\")") == "false,no_rating,false,0")?
	_ = stride!(ctx.bin, ctx.home, ["rate", "9808", "7"])
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the analyze after a rating refreshes the session's stored result", Str.trim(sql!(ctx.db, "SELECT CAST(target_result AS TEXT) FROM planned_sessions WHERE id = ${rid};")) == "rated 7.0")?
	check!("...and once rated, reports the stored rating", strjq!(ctx, ["complete", rid, "9808"], "[.data.exec_known, .data.rpe_known, .data.rpe_actual, .data.target_rpe] | map(tostring) | join(\",\")") == "true,true,7,6")?
	check!("...and the human line states it", Str.contains(stride_human!(ctx.bin, ctx.home, ["complete", rid, "9808"]), "(target 1x45:00@RPE6; rated 7.0)"))?
	check!("the complete payload conforms to its schema with an RPE target", validate_schema!(ctx, "complete ${rid} 9808", "complete") == "")?
	_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id = 9808; DELETE FROM activity_metrics WHERE activity_id = 9808; DELETE FROM activities WHERE id = 9808; DELETE FROM planned_sessions WHERE id = ${rid};")
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 9805; DELETE FROM streams WHERE activity_id IN (9801, 9805); DELETE FROM activity_metrics WHERE activity_id = 9803; DELETE FROM activities WHERE id IN (9801, 9802, 9803, 9804, 9805, 9806, 9807); DELETE FROM planned_sessions WHERE id IN (${hid}, ${hid2}, ${zid}, ${pid}, ${pid2}, ${sid}, ${sid2});")
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id = 977; DELETE FROM activities WHERE id IN (977, 978, 979); DELETE FROM planned_sessions WHERE id IN (${tid}, ${tid2}, ${tid3});")
	Ok({})
}

# ── threshold tests (ADR 0020) ─────────────────────────────────
# Three sessions dated d1, deleted at the end with every row and config key the
# scenario writes: a Ride of one minute at 500 W then 100 W, at 160 bpm, for 1300 s;
# a Ride with no stream; and a Run that covers 5 km in 1000 s and then jogs for 400 s.
# The ride's ramp test is 75% of its best minute, 375 W, while its 20-minute best
# adds only 114 W to the derivation, so the test sits above every derived FTP the
# fixture holds and must set the ride's own ftp_used, the summary estimate, the zones
# and the power curve's test fields; unmarking must hand every one back to the
# derivation. The run's 5k test, 94% of 5 m/s, sits above what its 20-minute best
# adds to the derived threshold pace the same way.
b_threshold_tests! : Ctx => Try({}, _)
b_threshold_tests! = |ctx| {
	secs = |n| Iter.fold((0.I64..<n).iter(), [], |acc, t| List.append(acc, I64.to_str(t)))
	same = |n, v| Iter.fold((0.I64..<n).iter(), [], |acc, _| List.append(acc, v))
	watts = Iter.fold((0.I64..<1300).iter(), [], |acc, t| List.append(acc, if (t < 60) "500" else "100"))
	ride_json = "{\"time\":{\"data\":[${Str.join_with(secs(1300), ",")}]},\"watts\":{\"data\":[${Str.join_with(watts, ",")}]},\"heartrate\":{\"data\":[${Str.join_with(same(1300, "160"), ",")}]}}"
	run_dist = Iter.fold((0.I64..<1400).iter(), [], |acc, t| List.append(acc, I64.to_str(if (t <= 1000) t * 5 else 5000 + (t - 1000))))
	run_json = "{\"time\":{\"data\":[${Str.join_with(secs(1400), ",")}]},\"distance\":{\"data\":[${Str.join_with(run_dist, ",")}]}}"
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9901,'ftp test','Ride','${ctx.d1}T06:00:00Z',1300,10000),(9902,'no stream ride','Ride','${ctx.d1}T07:00:00Z',1300,10000),(9903,'5k test','Run','${ctx.d1}T08:00:00Z',1400,5400);")
	_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (9901, '${ride_json}'), (9903, '${run_json}');")
	# the ride's derived FTP before any test, the value removing the test must restore
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	before = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;"))
	marked = strjq!(ctx, ["test", "9901", "ramp"], "[.data.signal, (.data.value | round), .data.unit, .data.zones_applied, (.data.zone_sports | length)] | map(tostring) | join(\",\")")
	check!("a ramp test sets a power threshold of 75% of its best minute (got ${marked})", marked == "power,375,W,false,0")?
	until = Str.trim(sh!("TZ=${ctx.tz} date -j -v+90d -f %F ${ctx.d1} +%F 2>/dev/null || TZ=${ctx.tz} date -d '${ctx.d1} +90 days' +%F"))
	check!("...and is in force for 90 days from its own date", strjq!(ctx, ["test", "9901", "ramp"], ".data.in_force_until") == until)?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("analyze scores the test ride against its own test", Str.trim(sql!(ctx.db, "SELECT CAST(ftp_used AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;")) == "375")?
	check!("summary's FTP is the test's, and says so", strjq!(ctx, ["summary"], ".data.ftp | [(.estimated_ftp_w | round), .source, .test_known, .test_kind, .test_date] | map(tostring) | join(\",\")") == "375,test,true,ramp,${ctx.d1}")?
	check!("...while the derivation it beat stays visible beside it", sfloat(strjq!(ctx, ["summary"], ".data.ftp.derived_ftp_w")) < 375.0)?
	check!("the power zones read the test's FTP", strjq!(ctx, ["zones"], ".data | [.ftp, .source, .test_kind] | map(tostring) | join(\",\")") == "375,test,ramp")?
	check!("the ride power curve carries the test in force", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.test_known, (.test_value | round), .test_kind] | map(tostring) | join(\",\")") == "true,375,ramp")?
	check!("...and a curve over no named sport carries none", strjq!(ctx, ["power-curve"], ".data.test_known") == "false")?
	# the curve carries the family's FTP today and what set it, the very
	# number and source `zones` reports, which the window prints
	check!("the ride power curve's FTP and its source are the zones' own", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == strjq!(ctx, ["zones"], ".data | [.ftp, .source] | map(tostring) | join(\",\")"))?
	check!("the human summary names the test", Str.contains(stride_human!(ctx.bin, ctx.home, ["summary"]), "from your ramp test on ${ctx.d1}"))?
	removed = strjq!(ctx, ["test", "remove", "9901"], "[.data.activity_id, .data.removed] | map(tostring) | join(\",\")")
	check!("test remove unmarks the session", removed == "9901,true")?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	after = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id = 9901;"))
	check!("...and analyze hands the ride back to its derived FTP (before ${before}, after ${after})", after == before and after != "375")?
	check!("...as summary does", strjq!(ctx, ["summary"], ".data.ftp | [.source, .test_known] | map(tostring) | join(\",\")") == "derived,false")?
	check!("...and the ride power curve's FTP is the derived one zones reports", strjq!(ctx, ["power-curve", "90", "Ride"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == strjq!(ctx, ["zones"], ".data | [.ftp, .source] | map(tostring) | join(\",\")") and strjq!(ctx, ["zones"], ".data.source") == "derived")?
	check!("a curve over no named sport carries no FTP and no threshold speed", strjq!(ctx, ["power-curve"], ".data | [.ftp_w, .ftp_source] | map(tostring) | join(\",\")") == "0,derived" and strjq!(ctx, ["pace-curve"], ".data | [.threshold_speed, .threshold_source] | map(tostring) | join(\",\")") == "0,derived")?
	check!("removing a session that is no test is refused by name", strjq!(ctx, ["test", "remove", "9901"], ".error.code") == "test_not_found")?
	# tt30 is the best 20-minute heart rate; --apply-zones writes Friel's ceilings
	# (85/89/94/99% of 160) to every sport type of the ride family
	lthr = strjq!(ctx, ["test", "9901", "tt30", "--apply-zones"], "[.data.signal, (.data.value | round), .data.zones_applied, .data.zones.z1_max, .data.zones.z2_max, .data.zones.z3_max, .data.zones.z4_max, (.data.zone_sports | join(\"/\"))] | map(tostring) | join(\",\")")
	check!("a tt30 test with --apply-zones sets the family's zones from its LTHR (got ${lthr})", lthr == "hr,160,true,136,142,150,158,Ride/VirtualRide/GravelRide/MountainBikeRide")?
	check!("...writing the per-sport keys analyze reads", Str.trim(sql!(ctx.db, "SELECT value FROM config WHERE key = 'hr_z2_max_virtualride';")) == "142")?
	check!("a heart-rate test moves no power threshold", strjq!(ctx, ["summary"], ".data.ftp.source") == "derived")?
	check!("the flag belongs to tt30 alone", strjq!(ctx, ["test", "9901", "ftp20", "--apply-zones"], ".error.code") == "zones_need_lthr")?
	check!("a swim protocol on a ride is refused", strjq!(ctx, ["test", "9901", "css"], ".error.code") == "test_wrong_sport")?
	check!("...as is a run protocol", strjq!(ctx, ["test", "9901", "5k"], ".error.code") == "test_wrong_sport")?
	check!("an unknown kind is refused by name", strjq!(ctx, ["test", "9901", "ftp30"], ".error.code") == "bad_test_kind")?
	check!("a power test on a ride with no stream names the gap", strjq!(ctx, ["test", "9902", "ftp20"], ".error.code") == "test_needs_power")?
	check!("an id no activity holds is refused", strjq!(ctx, ["test", "424242", "ftp20"], ".error.code") == "activity_not_found")?
	# the 5k test: 94% of 5 m/s, scored on the run itself
	check!("a 5k test sets a threshold speed of 94% of the trial's", strjq!(ctx, ["test", "9903", "5k"], "[.data.signal, .data.unit, (.data.value * 1000 | round)] | map(tostring) | join(\",\")") == "pace,m/s,4700")?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and analyze scores the run against it", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(threshold_pace_used * 1000) AS INTEGER) FROM activity_metrics WHERE activity_id = 9903;")) == "4700")?
	check!("the run pace curve carries it", strjq!(ctx, ["pace-curve", "90", "Run"], ".data | [.test_known, .test_kind] | map(tostring) | join(\",\")") == "true,5k")?
	_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id IN (9901,9902,9903); DELETE FROM config WHERE key GLOB 'hr_z[1-4]_max_*ride'; DELETE FROM activity_segments WHERE activity_id IN (9901,9902,9903); DELETE FROM activity_metrics WHERE activity_id IN (9901,9902,9903); DELETE FROM streams WHERE activity_id IN (9901,9902,9903); DELETE FROM activities WHERE id IN (9901,9902,9903);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── event targets and the CTL/ATL/TSB projection (ADR 0010) ───────────────────
# Self-contained: event ids and session ids are captured, every inserted row deleted.
# The decay leg is pinned against the CLOSED FORM — ctl_n = ctl_0·(1-α)^n computed by
# sqlite's power() from the same daily_load row the projection starts from — so the
# recurrence cannot drift from the arithmetic it claims to be. Runs after b_targets!
# (needs the target columns) and before the two db-rebuilding blocks.
b_events! : Ctx => Try({}, _)
b_events! = |ctx| {
	check!("event add refuses a past date", strjq!(ctx, ["event", "add", "2020-01-01", "long gone"], ".error.code") == "bad_date")?
	check!("...and a malformed one", strjq!(ctx, ["event", "add", "not-a-date", "x"], ".error.code") == "bad_date")?
	eid = Str.trim(strjq!(ctx, ["event", "add", "2099-12-01", "Terminal Century"], ".data.id"))
	check!("the add echoes a real id", !(Str.is_empty(eid)) and eid != "null")?
	# the RECENT-TRAINING leg: no open session between the baseline and today+10
	# (every 2099-01 fixture row is outside a +10d window, and b_week_plan/b_targets
	# cleaned theirs), so every projected day carries the mean daily load of the 28
	# days ending on the baseline (ADR 0022), and the projection must equal that
	# constant load's closed form from the SAME baseline row, h + (ctl - h)(1-a)^10.
	# A hypothetical plan is taken as written, so the pure decay ctl(1-a)^10 is
	# pinned below for it.
	eid10 = Str.trim(strjq!(ctx, ["event", "add", ten_days_out!(ctx), "Decay Probe"], ".data.id"))
	# the closed forms as TEN explicit multiplications, not power(): macOS CI's system
	# sqlite3 ships without the math functions and the check failed closed there —
	# "6.78 vs " with the fixture-error report naming `no such function: power`
	r10 = "(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)*(1 - 0.0235283133)"
	expected_ctl = Str.trim(sql!(ctx.db, "SELECT round(ctl * ${r10}, 2) FROM daily_load ORDER BY day DESC LIMIT 1;"))
	expected_hab = Str.trim(sql!(ctx.db, "WITH b AS (SELECT day, ctl FROM daily_load ORDER BY day DESC LIMIT 1), h AS (SELECT AVG(COALESCE(dl.tss, 0)) AS m FROM daily_load dl, b WHERE dl.day >= date(b.day, '-27 days') AND dl.day <= b.day) SELECT round(h.m + (b.ctl - h.m) * ${r10}, 2) FROM b, h;"))
	got_ctl = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
	check!("a windowless projection IS the closed form of the recent daily mean (${got_ctl} vs ${expected_hab})", got_ctl == expected_hab)?
	check!("...and every one of its days says it came from recent training", strjq!(ctx, ["events"], "[.data.events[] | select(.id == ${eid10})][0].load_sources | (.habit > 0 and .habit == .target + .estimate + .habit + .rest + .none)") == "true")?
	check!("...projected from a computed baseline, and it says so", strjq!(ctx, ["events"], ".data.baseline_known") == "true")?
	# the TARGET leg: a targeted session inside the window takes its day's load
	# from its target iff an FTP exists, and from the athlete's history otherwise —
	# pin the fixture's actual ftp_known and the count with it
	tsid = Str.trim(strjq!(ctx, ["week", "add", five_days_out!(ctx), "threshold", "3x12 for projection", "build", "3x12:00@230W"], ".data.id"))
	fknown = Str.trim(strjq!(ctx, ["events"], ".data.ftp_known"))
	counted = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0] | \"\\(.planned_in_window),\\(.sessions_projected)\"'"))
	check!("the projection counts the window's plan and its own coverage (ftp_known ${fknown}, got ${counted})", if (fknown == "true") counted == "1,1" else counted == "1,0")?
	ctl2 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
	tsrc = strjq!(ctx, ["project", ten_days_out!(ctx)], ".data.series[] | select(.date == \"${five_days_out!(ctx)}\") | .load_source")
	check!("a session replaces its day's recent-training load, priced by its target when it can be (${tsrc}, ${ctl2} vs ${expected_hab})", ctl2 != expected_hab and (if (fknown == "true") tsrc == "target" else tsrc != "target"))?
	# ...and a DONE session's target must stop contributing, or the projection
	# double-counts: completed load is already inside the measured baseline.
	# Every non-open fixture row carries NULL targets, so the fixture alone
	# cannot see the status filter; this check stages the case it cannot.
	_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'done' WHERE id = ${tsid};")
	ctl3 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0].ctl * 100 | round / 100'"))
	counted3 = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' events | jq -r '[.data.events[] | select(.id == ${eid10})][0] | \"\\(.planned_in_window),\\(.sessions_projected)\"'"))
	check!("a DONE session's target stops contributing — the projection never double-counts", ctl3 == expected_hab and counted3 == "0,0")?
	check!("the events payload conforms to its schema", validate_schema!(ctx, "events", "events") == "")?
	check!("event remove refuses an unknown id", strjq!(ctx, ["event", "remove", "99999"], ".error.code") == "event_not_found")?
	check!("...and a non-numeric one", strjq!(ctx, ["event", "remove", "abc"], ".error.code") == "bad_id")?
	_ = stride!(ctx.bin, ctx.home, ["event", "remove", eid])
	_ = stride!(ctx.bin, ctx.home, ["event", "remove", eid10])
	check!("removal really removes — the listing is empty again", strjq!(ctx, ["events"], ".data.events | length") == "0")?
	# ── taper projection rides the same fixtures. tsid is DONE here (the
	# double-count check above marked it), so the +10d window holds no live target:
	# a bare project must equal the SAME closed form events was pinned against —
	# two commands, one arithmetic, cross-pinned through one expected value.
	p_ctl = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} | jq -r '.data.ctl * 100 | round / 100'"))
	check!("bare project agrees with events' closed form (${p_ctl} vs ${expected_hab})", p_ctl == expected_hab)?
	# re-open the targeted session: the recorded plan moves a bare project again...
	_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'open' WHERE id = ${tsid};")
	p_rec = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} | jq -r '.data.ctl * 100 | round / 100'"))
	check!("...a re-opened recorded session moves the bare projection", p_rec == ctl2)?
	# ...and a hypothetical plan REPLACES it and is taken as written: one pair
	# BEYOND the horizon carries no load and no day is filled from history, so the
	# projection must fall back to pure decay DESPITE the open recorded target —
	# proof the recorded plan left the walk entirely
	# the pair list probes BOTH window edges: one pair beyond the horizon, one ON the
	# base day. The walk starts at base+1 and stops at the horizon, so neither can
	# contribute ctl — the counts are each edge's only observable, and each edge has
	# had its own near-equivalent mutant (dropping `<= horizon`, then `>` -> `>=`)
	p_hyp = Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten_days_out!(ctx)} \"2099-12-25=3x12:00@230W,${ctx.today}=1x30:00@200W\" | jq -r '.data.ctl * 100 | round / 100'"))
	check!("a hypothetical plan REPLACES the recorded one in the walk", p_hyp == expected_ctl)?
	# ...and the beyond-horizon pair is OUTSIDE the window by the counts too. The ctl
	# check alone cannot see the window filter: the walk never reaches a day beyond
	# the horizon, so a filter-less binary produces the same arithmetic and differs
	# only here — a mutant dropping `<= horizon` survived every other check.
	check!("...and the window counts exclude BOTH edges", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=3x12:00@230W,${ctx.today}=1x30:00@200W"], "[.data.sessions_considered, .data.sessions_projected] | join(\",\")") == "0,0")?
	check!("...and is echoed back verbatim, never stored", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=3x12:00@230W"], ".data.hypothetical[0].date") == "2099-12-25" and Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM planned_sessions WHERE target_date = '2099-12-25';")) == "0")?
	check!("a malformed pair date refuses with the date's own code", strjq!(ctx, ["project", ten_days_out!(ctx), "junk=3x12:00@230W"], ".error.code") == "bad_date")?
	check!("...and a malformed pair target with the target's", strjq!(ctx, ["project", ten_days_out!(ctx), "2099-12-25=junk"], ".error.code") == "bad_target")?
	check!("the project payload conforms to its schema", validate_schema!(ctx, "project ${ten_days_out!(ctx)}", "project") == "")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${tsid};")
	# ── every target kind is priced (ADR 0019). Two run sessions inside the
	# 60-day window give the run family a threshold of 6.0 × 0.95 = 5.7 m/s, so
	# 2:55/km (1000/175 m/s) is intensity ~1.0: about 100 load for the hour. The
	# fixture's zones put an HR125-147 band's midpoint (136) in zone 2, 55 an hour,
	# and 45 minutes at RPE 6 is 45. One session at a time, the projection must
	# order exactly as those loads do, each above pure decay.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9811,'threshold run a','Run','${ctx.today}T06:00:00Z',1800,9000),(9812,'threshold run b','Run','${ctx.today}T07:00:00Z',1800,9000); INSERT INTO activity_metrics (activity_id,best_20min_speed,metrics_rev) VALUES (9811,6.0,1),(9812,6.0,1);")
	five = five_days_out!(ctx)
	ten = ten_days_out!(ctx)
	hyp_ctl! = |tgt| Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten} \"${five}=${tgt}\" | jq -r '.data.ctl'"))
	c_pace = hyp_ctl!("1x1:00:00@2:55/km")
	c_hr = hyp_ctl!("1x1:00:00@HR125-147")
	c_rpe = hyp_ctl!("1x45:00@RPE6")
	check!("a pace, an HR-band and an RPE target each raise the projection, ordered as their loads (${c_pace} > ${c_hr} > ${c_rpe} > ${expected_ctl})", sfloat(c_pace) > sfloat(c_hr) and sfloat(c_hr) > sfloat(c_rpe) and sfloat(c_rpe) > sfloat(expected_ctl))?
	check!("...and each counts as projected", strjq!(ctx, ["project", ten, "${five}=1x1:00:00@2:55/km"], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | length)] | map(tostring) | join(\",\")") == "1,1,0")?
	check!("...and the hypothetical echoes each target's kind and literal", strjq!(ctx, ["project", ten, "${five}=1x45:00@RPE6"], ".data.hypothetical[0] | [.target_kind, .target_literal] | join(\",\")") == "rpe,1x45:00@RPE6")?
	# the recorded plan: three targeted kinds and one untargeted session in the
	# window — three projected, and the untargeted one listed with its reason
	d2 = Str.trim(sh!("TZ='${ctx.tz}' date -v+2d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+2 days' +%F"))
	d3 = Str.trim(sh!("TZ='${ctx.tz}' date -v+3d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+3 days' +%F"))
	d4 = Str.trim(sh!("TZ='${ctx.tz}' date -v+4d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+4 days' +%F"))
	r1 = Str.trim(strjq!(ctx, ["week", "add", d2, "endurance", "z2", "r", "1x1:00:00@HR125-147"], ".data.id"))
	r2 = Str.trim(strjq!(ctx, ["week", "add", d3, "threshold", "tempo", "r", "1x1:00:00@2:55/km"], ".data.id"))
	r3 = Str.trim(strjq!(ctx, ["week", "add", d4, "strength", "lift", "r", "1x45:00@RPE6"], ".data.id"))
	r4 = Str.trim(strjq!(ctx, ["week", "add", five, "endurance", "untargeted", "r"], ".data.id"))
	check!("the recorded plan prices every targeted kind and names the untargeted day", strjq!(ctx, ["project", ten], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.date + \":\" + .reason) | join(\";\"))] | map(tostring) | join(\",\")") == "4,3,${five}:no_target")?
	kid = Str.trim(strjq!(ctx, ["event", "add", ten, "Kinds Probe"], ".data.id"))
	check!("...and events counts the same coverage", strjq!(ctx, ["events"], "[.data.events[] | select(.id == ${kid})][0] | [.planned_in_window, .sessions_projected] | map(tostring) | join(\",\")") == "4,3")?
	check!("the project payload conforms to its schema with every kind priced", validate_schema!(ctx, "project ${ten}", "project") == "")?
	# the series: the walk day by day from the day after the baseline through
	# the horizon, every day carrying a load and its source
	ends = strjq!(ctx, ["project", ten], "[(.data.projected_from | strptime(\"%Y-%m-%d\") | mktime + 86400 | strftime(\"%Y-%m-%d\")) == .data.series[0].date, .data.series[-1].date] | map(tostring) | join(\",\")")
	check!("the series runs from the day after the baseline to the horizon (got ${ends})", ends == "true,${ten}")?
	# the untargeted session is estimated from the athlete's history, which the
	# fixture holds enough scored sessions to estimate from; skipped, its day is
	# an empty one and carries the recent daily mean
	five_src = strjq!(ctx, ["project", ten], ".data.series[] | select(.date == \"${five}\") | \"\\(.load_source):\\(.load_known)\"")
	check!("the untargeted session's day is estimated from the fixture's scored history (got ${five_src})", five_src == "estimate:true")?
	_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'skipped' WHERE id = ${r4};")
	skipped_src = strjq!(ctx, ["project", ten], ".data.series[] | select(.date == \"${five}\") | .load_source")
	_ = sql!(ctx.db, "UPDATE planned_sessions SET status = 'open' WHERE id = ${r4};")
	check!("...and with the session skipped, the empty day carries recent training (got ${skipped_src})", skipped_src == "habit")?
	# every row is what `project` returns for its own date, so the series and
	# the command share one walk
	row_of = "\"\\(.date) \\(.load) \\(.load_known) \\(.load_source) \\(.ctl) \\(.atl) \\(.tsb)\""
	rows = Str.split_on(Str.trim(strjq!(ctx, ["project", ten], ".data.series[] | ${row_of} + \"|\\(.date) \\(.ctl) \\(.atl) \\(.tsb)\"")), "\n")
	answers = List.map_try!(
		rows,
		|row| {
			date = (List.first(Str.split_on(row, " "))) ?? ""
			Ok({ row, got: Str.trim(strjq!(ctx, ["project", date], "(.data.series[-1] | ${row_of}) + \"|\" + (.data | \"\\(.target_date) \\(.ctl) \\(.atl) \\(.tsb)\")")) })
		},
	)?
	mismatched = List.map(List.keep_if(answers, |a| a.got != a.row), |a| "${a.row} vs ${a.got}")
	check!("each of the ${U64.to_str(List.len(rows))} series days equals what project returns for that date (mismatched: ${Str.join_with(mismatched, "; ")})", List.len(rows) >= 4 and List.is_empty(mismatched))?
	check!("...and no day says its load is not known, every one carrying a load", strjq!(ctx, ["project", ten], "[.data.series[] | select(.load_known | not) | .date] | join(\",\")") == "")?
	_ = sql!(ctx.db, "DELETE FROM events WHERE name = 'Kinds Probe'; DELETE FROM planned_sessions WHERE id IN (${r1}, ${r2}, ${r3}, ${r4}); DELETE FROM activity_metrics WHERE activity_id IN (9811, 9812); DELETE FROM activities WHERE id IN (9811, 9812);")
	# a planned session names no sport: a power target is priced at the FTP of the
	# power family the athlete trains most. A rower with no ride power still gets
	# their power targets projected, at the rowing FTP.
	rhome = Str.trim(sh!("mktemp -d"))
	rdb = "${rhome}/.stride/db.sqlite"
	_ = stride!(ctx.bin, rhome, ["init"])
	_ = sql!(rdb, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9821,'row a','Rowing','${ctx.today}T06:00:00Z',3600,12000),(9822,'row b','Rowing','${ctx.today}T07:00:00Z',3600,12000); INSERT INTO activity_metrics (activity_id,best_20min_w,metrics_rev) VALUES (9821,231.6,1),(9822,231.6,1);")
	rowed = Str.trim(sh!("HOME='${rhome}' STRIDE_FORMAT=json '${ctx.bin}' project ${ten} \"${five}=4x8:00@200W\" | jq -r '[.data.sessions_projected, (.data.unprojected | length)] | map(tostring) | join(\",\")'"))
	check!("a rower's power target is priced at the rowing FTP, not left without one (got ${rowed})", rowed == "1,0")?
	_ = sh!("rm -rf '${rhome}'")
	Ok({})
}

# ten/five days past the LOCAL today the binary anchors on — computed the same way the
# fixture's other relative dates are, so the window arithmetic cannot straddle midnight
ten_days_out! : Ctx => Str
ten_days_out! = |ctx| Str.trim(sh!("TZ='${ctx.tz}' date -v+10d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+10 days' +%F"))

five_days_out! : Ctx => Str
five_days_out! = |ctx| Str.trim(sh!("TZ='${ctx.tz}' date -v+5d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '+5 days' +%F"))

# ── activities (+ sport filter) ──────────────────────────────────────
b_activities! : Ctx => Try({}, _)
b_activities! = |ctx| {
	check!("3 activities (the power ride, its companion, the HR row)", strjq!(ctx, ["activities"], ".data | length") == "3")?
	# NP 200 @ derived FTP 190 (config-FTP removed ): TSS ~110.8, IF ~1.05
	check_near!("101 tss ~111 (NP200 @ derived FTP 190)", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==101) | .tss")), 110.8, 1.0)?
	check_near!("101 intensity ~1.05 (200/190)", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==101) | .intensity")), 1.053, 0.02)?
	check_near!("102 hrTSS ~55", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==102) | .tss")), 55.0, 1.0)?
	check!("sport filter returns 1", strjq!(ctx, ["activities", "10", "rowing"], ".data | length") == "1")?
	check!("sport filter is 102", strjq!(ctx, ["activities", "10", "rowing"], ".data[0].id") == "102")?
	Ok({})
}

# ── top: ranked best-sessions view ───────────────────────────────────
b_top! : Ctx => Try({}, _)
b_top! = |ctx| {
	check!("top tss ranks power ride first", strjq!(ctx, ["top", "tss"], ".data[0].id") == "101")?
	check!("top hr only the HR activity (len 1)", strjq!(ctx, ["top", "hr"], ".data | length") == "1")?
	check!("top hr is 102", strjq!(ctx, ["top", "hr"], ".data[0].id") == "102")?
	check!("top sport filter len 1", strjq!(ctx, ["top", "tss", "5", "rowing"], ".data | length") == "1")?
	check!("top sport filter is 102", strjq!(ctx, ["top", "tss", "5", "rowing"], ".data[0].id") == "102")?
	check!("top output ranks 101", strjq!(ctx, ["top", "output"], ".data[0].id") == "101")?
	check_near!("top output kJ ~720", sfloat(strjq!(ctx, ["top", "output"], ".data[0].output_kj")), 720.0, 1.0)?
	check!("top rejects unknown metric", Str.contains(stride!(ctx.bin, ctx.home, ["top", "bogus"]), "bad_metric"))?
	Ok({})
}

# ── load + stats ─────────────────────────────────────────────────────
b_load_stats! : Ctx => Try({}, _)
b_load_stats! = |ctx| {
	check!("load >= 4 daily rows", sfloat(strjq!(ctx, ["load"], ".data | length")) >= 4.0)?
	# `ctx.today` is read once from `date +%F` when the fixture is built; the binary reads
	# its own clock when `load` runs, minutes later. A run crossing local midnight compared
	# two different days and failed with nothing wrong — observed 2026-09-02, passing on an
	# immediate re-run.
	#
	# The anchor stays a real CALENDAR day. Comparing the series end against `summary.as_of`
	# instead looked like it removed the harness clock, but both come from the same stored
	# row — Report reaches the latest day with `ORDER BY day DESC LIMIT`, twice, once for the
	# series and once for as_of — so no database state can make them disagree, and that check
	# could not see the series failing to reach today at all, which is the failure
	# this exists for.
	#
	# So: rebuild the series HERE, bracketed by two clock reads. `analyze` calls
	# rebuild_daily_load! unconditionally, so after it the series ends on
	# the binary's today by construction, and the comparison window shrinks from the whole
	# run to the ~0.2 s spanned by the two statements between the clock reads (`load` is
	# OUTSIDE the bracket on purpose: it reads no clock and cannot alter daily_load, so
	# including it could only widen the tolerance, never catch anything). When the two reads
	# agree — every run but the vanishingly rare one — the assertion is STRICT, with no
	# tolerance arm at all. Only when midnight fell inside that window is either day taken.
	#
	# The tolerance is NOT on `ctx.today`: there it would hide a genuine one-day lag on
	# most straddling runs, because the series end is frozen at an `analyze` far
	# upstream and a healthy series and a lagging one look alike. Rebuilding here removes
	# that, rather than widening what the check will accept.
	before_day = need("date +%F before rebuild", Str.trim(sh!("TZ=${ctx.tz} date +%F")))?
	# The rebuild's exit code is ASSERTED, not discarded. `stride!` returns
	# stdout even when the command exits non-zero — it captures
	# Err(NonZeroExitCode) as a string — so a failing `analyze` would be
	# swallowed here. The series would then be whatever it already was, the
	# comparison below would still pass on a healthy fixture, and the check
	# would stop measuring the rebuild while reporting ok. Folded into the
	# existing predicate, so the check count is unchanged.
	rebuild_rc = stride_status!(ctx.bin, ctx.home, ["analyze"])
	after_day = need("date +%F after rebuild", Str.trim(sh!("TZ=${ctx.tz} date +%F")))?
	load_last_day = strjq!(ctx, ["load"], ".data[-1].day")
	crossed = before_day != after_day
	check!(
		"load extends to today (${after_day}, rebuild exited ${(rebuild_rc).to_str()}${if (crossed) " — midnight fell inside the rebuild window, either day accepted" else ""})",
		rebuild_rc == 0 and (load_last_day == after_day or (crossed and load_last_day == before_day)),
	)?
	check!("load nonzero fitness", sfloat(strjq!(ctx, ["load"], ".data[-1].ctl")) > 0.0)?
	check!("Ride 2 sessions (the power ride and its companion)", strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Ride\") | .sessions") == "2")?
	check_near!("Ride ~1.36h (an hour plus the 21-min companion)", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Ride\") | .hours")), 1.361, 0.01)?
	check_near!("Ride ~40km (30 plus the companion's 10)", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Ride\") | .km")), 40.0, 0.1)?
	check!("Rowing 1 session", strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Rowing\") | .sessions") == "1")?
	check_near!("Rowing ~9km", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Rowing\") | .km")), 9.0, 0.1)?
	# One stored day read by both surfaces: the window's board reads this row
	# as Board's expect headed `the stored day the engine's e2e fixture writes`
	# does, and `load` and `summary` must print the same text for it - fitness,
	# fatigue and form to the tenth, the day's load whole or rest, and the band
	# of the form as printed (-4.96 prints -5.0, which is building). A row a
	# week back gives the week a fitness change.
	dl_rows_wmd = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))
	_ = sql!(ctx.db, "CREATE TABLE dl_bak_wmd AS SELECT * FROM daily_load; DELETE FROM daily_load; INSERT INTO daily_load (day,tss,ctl,atl,tsb) VALUES (date('${ctx.today}', '-7 day'), 50.0, 55.14, 50.0, 5.14), (date('${ctx.today}', '-1 day'), 209.84, 55.38, 66.88, -11.4968), (date('${ctx.today}'), 0.0, 54.0796, 57.9763, -4.96);")
	wmd_load = stride_human!(ctx.bin, ctx.home, ["load", "2"])
	wmd_sum = stride_human!(ctx.bin, ctx.home, ["summary"])
	wmd_cmp = stride_human!(ctx.bin, ctx.home, ["compare", "week"])
	_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak_wmd; DROP TABLE dl_bak_wmd;")
	check!("daily_load is restored after the shared-reading probe", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;")) == dl_rows_wmd)?
	check!(
		"load and summary print one stored day as the window's board does: 54.1, 58.0, -5.0, -11.5, a whole 210 and rest, and the printed form's band",
		Str.contains(wmd_load, "│ 210 ") and Str.contains(wmd_load, "│ rest ") and Str.contains(wmd_load, "│ 54.1 ") and Str.contains(wmd_load, "│ 58.0 ") and Str.contains(wmd_load, "│ -11.5 ")
			and Str.contains(wmd_load, "→ today: form -5.0") and Str.contains(wmd_load, "modeled fatigue building")
			and Str.contains(wmd_sum, "fitness (CTL): 54.1   fatigue (ATL): 58.0   form (TSB): -5.0") and Str.contains(wmd_sum, "→ form -5.0"),
	)?
	# fitness fell from 55.14 to 54.0796 over the week: the raw change of -1.06 would
	# round to -1.1, and both screens print the difference of the printed fitness
	# instead (core Load.change_tenths), which compare shows beside its two cells
	check!(
		"summary's 7-day fitness ramp and compare's week fitness row print one change, the difference of 55.1 and 54.1",
		Str.contains(wmd_sum, "fitness ramp: -1.0 in the last 7 days") and Str.contains(wmd_cmp, "│ 55.1 ") and Str.contains(wmd_cmp, "│ 54.1 ") and Str.contains(wmd_cmp, "│ -1.0 "),
	)?
	Ok({})
}

# ── activity detail ──────────────────────────────────────────────────
b_activity_detail! : Ctx => Try({}, _)
b_activity_detail! = |ctx| {
	check!("activity 101 id", strjq!(ctx, ["activity", "101"], ".data.id") == "101")?
	check_near!("activity 101 tss ~111 (NP200 @ derived FTP 190)", sfloat(strjq!(ctx, ["activity", "101"], ".data.tss")), 110.8, 1.0)?
	check_near!("activity 101 intensity ~1.05 (200/190)", sfloat(strjq!(ctx, ["activity", "101"], ".data.intensity")), 1.053, 0.02)?
	check!("101 w60 computed from stream = 200", strjq!(ctx, ["activity", "101"], ".data.power_bests.w60") == "200")?
	check!("no power streams -> w60 honest 0", strjq!(ctx, ["activity", "102"], ".data.power_bests.w60") == "0")?
	check!("activity not-found", Str.contains(stride!(ctx.bin, ctx.home, ["activity", "999"]), "activity_not_found"))?

	# ── aerobic decoupling ─────────────────────────────────────
	# 101 has power streams but NO heart rate, so drift is not computable. It must report
	# honest ABSENCE, not 0 — a 0 would render a session with no strap identically to a
	# perfectly steady ride, which is the whole reason the flag exists.
	check!("no HR -> decoupling is not known", strjq!(ctx, ["activity", "101"], ".data.decoupling_known") == "false")?
	check!("...and the human line omits it entirely", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "101"]), "drift")))?

	# A ride with FLAT 200W and HR stepping 130 -> 150 at the midpoint. Efficiency falls
	# from 200/130 to ~200/150, so the drift is ~13% — the same watts costing more
	# heartbeats. Pinning the value, not just its presence: a stub returning any constant
	# would satisfy "is a number".
	dtimes = Str.join_with(List.map(int_seq(600), |i| U64.to_str(i)), ",")
	dwatts = Str.join_with(List.map(int_seq(600), |_| "200"), ",")
	dhr = Str.join_with(List.map(int_seq(600), |i| if (i < 300) "130" else "150"), ",")
	draw = "{\"time\":{\"data\":[${dtimes}]},\"watts\":{\"data\":[${dwatts}]},\"heartrate\":{\"data\":[${dhr}]}}"
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance,device_watts) VALUES (777,'drift ride','Ride','${ctx.d1}T09:00:00Z',600,10000,1);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (777, '${draw}');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a drifting ride knows its decoupling", strjq!(ctx, ["activity", "777"], ".data.decoupling_known") == "true")?
	check_near!("...and reports ~13% Pw:HR drift", sfloat(strjq!(ctx, ["activity", "777"], ".data.decoupling_pct")), 13.3, 0.5)?
	check!("...and the human line shows it", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "777"]), "drift"))?
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 777;")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 777;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 777;")
	Ok({})
}

# ── power junk filter + corrupt-stream flag + count/date resilience ──
b_junk_filter! : Ctx => Try({}, _)
b_junk_filter! = |ctx| {
	spike = spike_json!({})
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (101, '${spike}');")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	w60 = sfloat(strjq!(ctx, ["activity", "101"], ".data.power_bests.w60"))
	check!("9999W spike filtered from bests", w60 >= 190.0 and w60 <= 210.0)?
	pisum = sfloat(strjq!(ctx, ["activity", "101"], ".data.power_intensity.easy_s + .data.power_intensity.moderate_s + .data.power_intensity.hard_s"))
	check!("power ride has power-intensity time", pisum > 0.0)?
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (101, 'not json at all');")
	check!("corrupt streams flagged unreadable", strjq!(ctx, ["activity", "101"], ".data.streams_unreadable") == "true")?
	# force 101 to recompute so analyze re-decodes the now-corrupt stream: the SQL stream
	# swap above bypassed store_streams! (which is what deletes metrics on stream change),
	# and config writes invalidate no metrics.
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 101;")
	check!("analyze reports stream decode errors", sfloat(strjq!(ctx, ["analyze"], ".data.stream_errors")) >= 1.0)?
	check!("activities non-numeric count", Str.contains(stride!(ctx.bin, ctx.home, ["activities", "banana"]), "bad_count"))?
	check!("load non-numeric count", Str.contains(stride!(ctx.bin, ctx.home, ["load", "abc"]), "bad_count"))?
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (103,'bad date','Ride','0000-0z-01T10:00:00Z',3600,150);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("malformed date does not explode daily_load", str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load"))) < 400)?
	# ...and remove it, as the neighbours below remove theirs. Left in the
	# fixture, the bad date breaks `stride season` for the rest of every offline
	# run — season is the one command that walks every activity date. A
	# malformed date reaching the boundary as the catch-all instead of a named
	# error is what this pins.
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 103; DELETE FROM activities WHERE id = 103;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and removing it lets season run again, which is how the leak was found", Str.contains(stride!(ctx.bin, ctx.home, ["season"]), "blocks"))?
	# restore 101's good stream so downstream tests (import, doctor) still see a clean
	# measured-power ride — the corruption above was only to exercise the unreadable flag,
	# and power now needs a derivable FTP to score as measured.
	_ = seed_power_stream!(ctx.db, 101, 3600, 200)
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 101;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── ADR 0005: FTP is period-accurate, so history stops moving ────────
#
# An activity is scored by the fitness in force WHEN it happened, so a later
# personal best cannot retroactively rewrite it, and a 2024 ride is not
# rescored every time a today-anchored 60-day window slides.
b_period_ftp! : Ctx => Try({}, _)
b_period_ftp! = |ctx| {
	# an FTP needs two sessions of the family in its window, so each era
	# has a mate five days earlier, and the checks pin the POWER rung with the
	# era's own FTP rather than a load any rung could produce
	_ = seed_ride!(ctx.db, "801", "Old Ride", "2024-01-10T09:00:00Z", "3600", "30000", "200", "150")
	_ = seed_power_stream!(ctx.db, 801, 1300, 200)
	_ = seed_ride!(ctx.db, "8011", "Old Ride Mate", "2024-01-05T09:00:00Z", "1300", "8000", "200", "150")
	_ = seed_power_stream!(ctx.db, 8011, 1300, 200)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	old_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"Old Ride\")][0].tss")
	check!("old ride scored on its era's power (${old_tss})", sfloat(old_tss) > 0.0 and Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id=801;")) == "power_stream/190")?

	# a much stronger ride, two years later — a genuine PR well outside the old ride's window
	_ = seed_ride!(ctx.db, "802", "New PR", "2026-01-10T09:00:00Z", "3600", "35000", "320", "150")
	_ = seed_power_stream!(ctx.db, 802, 1300, 320)
	_ = seed_ride!(ctx.db, "8021", "New PR Mate", "2026-01-05T09:00:00Z", "1300", "8000", "300", "150")
	_ = seed_power_stream!(ctx.db, 8021, 1300, 300)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	after_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"Old Ride\")][0].tss")
	check!("later PR does NOT rescore the old ride", (sfloat(old_tss) - sfloat(after_tss)).abs() < 0.01)?

	# ...and the new ride is scored on its own fitness, not the old ride's
	pr_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"New PR\")][0].tss")
	check!("new ride scored on its own window's power, not the old era's", sfloat(pr_tss) > 0.0 and Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id=802;")) == "power_stream/304")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (801,802,8011,8021);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (801,802,8011,8021);")
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (801,802,8011,8021);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── ADR 0005 (amended): the PACE threshold is period-accurate too ──
#
# The pace twin of b_period_ftp!. A faster swim two years later must not
# rescore the old one, as a single global threshold (best 20-min speed over
# the 60 days before TODAY) would, and deleting a recent row must not move
# one number and requeue all history.
b_period_pace! : Ctx => Try({}, _)
b_period_pace! = |ctx| {
	# a threshold needs two sessions in its window, so each swim has a mate
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (810,'Old Swim Mate','Swim','2024-02-03T09:00:00Z',1800,2400),(811,'Old Swim','Swim','2024-02-10T09:00:00Z',1800,2400);")
	_ = seed_pace_stream!(ctx.db, 810, 1300, 1)
	_ = seed_pace_stream!(ctx.db, 811, 1300, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	old = Str.trim(sql!(ctx.db, "SELECT ROUND(tss,3) FROM activity_metrics WHERE activity_id=811;"))
	check!("old swim scored on pace", sfloat(old) > 0.0)?

	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (809,'Fast Swim Mate','Swim','2026-02-03T09:00:00Z',1800,4800),(812,'Fast Swim','Swim','2026-02-10T09:00:00Z',1800,4800);")
	_ = seed_pace_stream!(ctx.db, 809, 1300, 2)
	_ = seed_pace_stream!(ctx.db, 812, 1300, 2)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	after = Str.trim(sql!(ctx.db, "SELECT ROUND(tss,3) FROM activity_metrics WHERE activity_id=811;"))
	check!("a later faster swim does NOT rescore the old one", old == after)?
	thr_old = sfloat(Str.trim(sql!(ctx.db, "SELECT ROUND(threshold_pace_used,3) FROM activity_metrics WHERE activity_id=811;")))
	thr_new = sfloat(Str.trim(sql!(ctx.db, "SELECT ROUND(threshold_pace_used,3) FROM activity_metrics WHERE activity_id=812;")))
	check!("each swim carries its OWN period threshold", thr_old < thr_new)?

	# The blast radius: sync deletes the metrics for its rolling window,
	# and that must requeue only the affected rows, not every activity of that
	# sport in history. A sentinel, not a count: `computed` accumulates across
	# fixed-point passes, so the dropped row legitimately recomputes more than
	# once. load_model is rewritten by any recompute and not read by the
	# invalidation WHERE, so it survives iff the old row was left alone.
	_ = sql!(ctx.db, "UPDATE activity_metrics SET load_model='SENTINEL' WHERE activity_id=811;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id=812;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("dropping a recent row leaves older rows untouched", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=811;")) == "SENTINEL")?
	check!("the dropped row itself is rescored", str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id=812;"))) == 1)?

	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (809,810,811,812);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (809,810,811,812);")
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (809,810,811,812);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])

	# A stalled stream - cumulative distance repeating every fifth second, the
	# shape every real outdoor run has - must still produce the pace ladder. The
	# sample count and stall rate are COUPLED to the 20-minute window: 1560
	# samples at one stall in five leaves 1248 moving seconds against the
	# 1200-second best, 48 seconds of headroom - thin, because the fixture must
	# be mostly holes to mean anything, so tightening the stall rate without
	# growing n makes this fail on correct code. grade_step drops each stalled
	# second, so the speed series carries scattered one-second holes, and a
	# wall-contiguity rolling best finds no window of any useful length in it.
	# The bests roll over moving seconds (bounded per break), so this fixture
	# pins the whole cascade: best 20-min speed present, a threshold derived
	# from it, and the session scored rtss rather than falling silently to a
	# lesser rung.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (813,'Stalled Run','Run','2026-03-01T09:00:00Z',1560,2496);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (818,'Companion Run','Run','2026-02-20T09:00:00Z',1500,4500);")
	_ = seed_steady_pace_stream!(ctx.db, 818, 1500, 1, 1)
	_ = seed_stalled_pace_stream!(ctx.db, 813, 1560, 2)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a stalled stream still yields a 20-min pace best", sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(best_20min_speed, 0) FROM activity_metrics WHERE activity_id=813;"))) > 0.0)?
	check!("...and a threshold pace derived from it", sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(threshold_pace_used, 0) FROM activity_metrics WHERE activity_id=813;"))) > 0.0)?
	check!("...and the session scores rtss, not a silent fallback", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=813;")) == "rtss")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (813,818); DELETE FROM activity_metrics WHERE activity_id IN (813,818); DELETE FROM streams WHERE activity_id IN (813,818);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])

	# The stroll shape, end to end: a stroll logged as a run must not turn a short
	# hard session into four-figure TSS. The stroll (40 min of stop-and-go,
	# 0.6 m/s on average but 1 m/s while moving, which is what its 20-minute
	# best measures) is the only best in the 15-minute session's trailing
	# window (900 moving seconds
	# is under the 1200-second best window, so the session has none of its own),
	# and one session cannot anchor a threshold: that arm yields nothing,
	# and the forward-fill arm scores the first sixty days of the sport against
	# the long control's honest best instead, so the short session carries the
	# same threshold the long run does and scores rtss at a sane magnitude. A
	# 2020 era so no other fixture's Run best sits inside these windows.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (814,'Stroll As Run','Run','2020-02-01T09:00:00Z',2400,1440,NULL),(815,'Short Hard Run','Run','2020-02-10T09:00:00Z',900,3600,150),(816,'Long Hard Run','Run','2020-02-12T09:00:00Z',2400,9600,NULL);")
	_ = seed_steady_pace_stream!(ctx.db, 814, 2400, 3, 5)
	_ = seed_steady_pace_stream!(ctx.db, 815, 900, 4, 1)
	_ = seed_steady_pace_stream!(ctx.db, 816, 2400, 4, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	thr_pair = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (815,816) ORDER BY activity_id);"))
	check!("a lone stroll cannot anchor a threshold: the short session carries the long run's and scores rtss (${thr_pair})", thr_pair == "rtss/380,rtss/380")?
	check!("...at a sane magnitude, nowhere near four figures", sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(tss,0) FROM activity_metrics WHERE activity_id=815;"))) < 100.0)?
	check!("a long run outvotes the stroll through its own best and still scores rtss", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=816;")) == "rtss")?
	tss816 = sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(tss,0) FROM activity_metrics WHERE activity_id=816;")))
	check!("...at a sane magnitude", tss816 > 60.0 and tss816 < 90.0)?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (814,815,816); DELETE FROM activity_metrics WHERE activity_id IN (814,815,816); DELETE FROM streams WHERE activity_id IN (814,815,816);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])

	# a lone session's threshold would be its own best, so a sport type with
	# ONE pace-bearing session in the window derives no threshold and falls to the
	# humble rungs; the second session gives both a threshold, and the first is
	# rescored through the threshold-change invalidation. A hike, so the class
	# gate is not what decides it.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (819,'Lone Hike','Hike','2020-03-01T09:00:00Z',2400,2400,120);")
	_ = seed_steady_pace_stream!(ctx.db, 819, 2400, 1, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	lone = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) FROM activity_metrics WHERE activity_id=819;"))
	check!("a lone hike derives no threshold and scores the HR rung, not its own pace (${lone})", lone == "hr_avg/0")?
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (820,'Second Hike','Hike','2020-03-05T09:00:00Z',2400,2400,120);")
	_ = seed_steady_pace_stream!(ctx.db, 820, 2400, 1, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	pair = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (819,820) ORDER BY activity_id);"))
	check!("the second hike gives both a threshold, and the first is rescored onto pace (${pair})", pair == "rtss/95,rtss/95")?
	# a lone hike years later is outside the sport's first 60 days, so the
	# cold-start arm does not hand it the 2020 pair's threshold either
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (822,'Lone Hike Years Later','Hike','2026-06-01T09:00:00Z',2400,3360,120);")
	_ = seed_steady_pace_stream!(ctx.db, 822, 2400, 7, 5)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	later = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) FROM activity_metrics WHERE activity_id=822;"))
	check!("a lone hike years after the sport's first pair takes no threshold from that first period (${later})", later == "hr_avg/0")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (819,820,822); DELETE FROM activity_metrics WHERE activity_id IN (819,820,822); DELETE FROM streams WHERE activity_id IN (819,820,822);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])

	# The walking-Workout shape, end to end: a strength-like session with a distance
	# stream (a Workout whose watch kept recording a walk) must score neither
	# the pace rung nor the pace intensity split from the threshold its sport
	# type derives. A second Workout with a stream sits beside it so the
	# threshold IS derived (the two-session rule is not what decides
	# this) and the check pins the class gate, not the absence of a threshold:
	# the session falls to the humble HR rung with no hard seconds from pace.
	# Same 2020 era so no other fixture's Workout sits inside the trailing window.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (817,'Watch Left Running','Workout','2020-03-01T09:00:00Z',2400,2400,101.6);")
	_ = seed_steady_pace_stream!(ctx.db, 817, 2400, 1, 1)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (821,'Watch Left Running Again','Workout','2020-03-05T09:00:00Z',2400,2400,101.6);")
	_ = seed_steady_pace_stream!(ctx.db, 821, 2400, 1, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	walk817 = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) || '/' || COALESCE(pi_hard_s, 0) || '/' || COALESCE(pi_easy_s, 0) FROM activity_metrics WHERE activity_id=817;"))
	check!(
		"a Workout with a distance stream derives a threshold but never scores by pace: HR rung, no pace split (${walk817})",
		(
			match Str.split_on(walk817, "/") {
				[m, thr, hard, easy] => m != "rtss" and thr != "0" and hard == "0" and easy == "0"
				_ => Bool.False
			}
		),
	)?
	check!("...and its intensity comes from HR, not from hours at its own threshold", Str.trim(sql!(ctx.db, "SELECT COALESCE(hard_s, 0) FROM activity_intensity WHERE activity_id=817;")) == "0")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (817,821); DELETE FROM activity_metrics WHERE activity_id IN (817,821); DELETE FROM streams WHERE activity_id IN (817,821);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])

	# The power mirror of the same failure: an FTP anchored by soft-pedalled
	# streams (40 min at 60 W -> FTP 57) meets a summary-only ride whose weighted
	# watts imply IF ~4.2. The power rung refuses, HR scores it, and - the leak
	# this pins - the refused ratio must not be stored as intensity_factor: a
	# NULL there is what keeps intensity_known honest in the payload. The
	# anchor itself scores power_stream at its own sane intensity (control).
	# First, alone: one powered session derives no FTP (the power twin of
	# two-session rule), so the anchor scores a lesser rung and the summary ride has no FTP
	# to be judged against; a second soft pedal gives the family its FTP 57.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,weighted_avg_watts,device_watts) VALUES (817,'Soft Pedal','Ride','2020-03-01T09:00:00Z',2400,10000,NULL,NULL,1),(818,'Summary Only Ride','Ride','2020-03-05T09:00:00Z',1800,15000,150,240,1);")
	_ = seed_power_stream!(ctx.db, 817, 2400, 60)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	lone817 = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(ftp_used, 0)) AS INTEGER) FROM activity_metrics WHERE activity_id=817;"))
	check!("a lone powered session derives no FTP and does not score its own stream against itself (${lone817})", !Str.starts_with(lone817, "power_stream/") and Str.ends_with(lone817, "/0"))?
	# a meter that reported zero for a whole ride stores a best of 0, which is
	# not a session with a best: beside two of them the soft pedal is still
	# alone. One sits before it, inside its trailing window, and one after,
	# inside the family's first 60 days, so each arm's count is the one that
	# would reach 2 if a zero best were counted
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,weighted_avg_watts,device_watts) VALUES (1032,'Dead Meter','Ride','2020-03-02T09:00:00Z',2400,10000,NULL,NULL,1),(1033,'Dead Meter Before','Ride','2020-02-28T09:00:00Z',2400,10000,NULL,NULL,1);")
	_ = seed_power_stream!(ctx.db, 1032, 2400, 0)
	_ = seed_power_stream!(ctx.db, 1033, 2400, 0)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	dead = Str.trim(sql!(ctx.db, "SELECT (SELECT CAST(ROUND(COALESCE(best_20min_w, -1)) AS INTEGER) FROM activity_metrics WHERE activity_id=1032) || '/' || (SELECT load_model || '/' || CAST(ROUND(COALESCE(ftp_used, 0)) AS INTEGER) FROM activity_metrics WHERE activity_id=817);"))
	check!("a zero-watt ride on either side stores a best of 0 and still leaves the soft pedal without an FTP (${dead})", Str.starts_with(dead, "0/") and !Str.contains(dead, "power_stream") and Str.ends_with(dead, "/0"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (1032, 1033); DELETE FROM activity_metrics WHERE activity_id IN (1032, 1033); DELETE FROM streams WHERE activity_id IN (1032, 1033);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,weighted_avg_watts,device_watts) VALUES (819,'Soft Pedal Again','Ride','2020-03-03T09:00:00Z',2400,10000,NULL,NULL,1);")
	_ = seed_power_stream!(ctx.db, 819, 2400, 60)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the second soft pedal gives the family its FTP and the first is rescored onto power", Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(ftp_used, 0)) AS INTEGER) FROM activity_metrics WHERE activity_id=817;")) == "power_stream/57")?
	# the session report's power split reads the FTP the session was scored
	# with: 60 W is hard against its era's 57 and easy against today's
	# 190, so the report's hard seconds equal the split analyze stored and are
	# not zero
	rep817 = Str.trim(strjq!(ctx, ["activity", "817"], ".data.power_intensity.hard_s | tostring"))
	st817 = Str.trim(sql!(ctx.db, "SELECT CAST(COALESCE(pi_hard_s, -1) AS INTEGER) FROM activity_metrics WHERE activity_id=817;"))
	check!("a session's power split is judged against the FTP it was scored with, not today's (${rep817}/${st817})", rep817 == st817 and rep817 != "0" and rep817 != "-1")?
	check!("a broken FTP cannot score a ride at an impossible intensity", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=818;")) == "hr_avg")?
	check!("...its load is the humble rung's", sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(tss,0) FROM activity_metrics WHERE activity_id=818;"))) < 100.0)?
	check!("...and the refused ratio is not stored as an intensity", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id=818 AND intensity_factor IS NULL;")) == "1")?
	check!("the anchor still scores its own stream at a sane intensity", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=817;")) == "power_stream")?
	# ...and the HUMAN line makes the same discrimination the payload does: np and
	# ftp are measurements and stay, but no "(if 0.00)" dressed as a reading
	act818 = stride_human!(ctx.bin, ctx.home, ["activity", "818"])
	check!("...and the human line withholds the impossible zero beside the real NP", Str.contains(act818, "@ ftp 57") and !Str.contains(act818, "(if "))?
	# a lone powered ride years later is outside the family's first 60 days, so
	# the cold-start arm does not hand it the 2020 pair's FTP either
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,weighted_avg_watts,device_watts) VALUES (820,'Soft Pedal Years Later','Ride','2026-06-01T09:00:00Z',2400,10000,NULL,NULL,1);")
	_ = seed_power_stream!(ctx.db, 820, 2400, 60)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	later820 = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(ftp_used, 0)) AS INTEGER) FROM activity_metrics WHERE activity_id=820;"))
	check!("a lone powered ride years after the family's first pair takes no FTP from that first period (${later820})", !Str.starts_with(later820, "power_stream/") and Str.ends_with(later820, "/0"))?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (817,818,819,820); DELETE FROM activity_metrics WHERE activity_id IN (817,818,819,820); DELETE FROM streams WHERE activity_id IN (817,818,819,820);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── a pool swim sets a threshold pace, as the career page promises ──
#
# Strava streams a pool swim one sample per length: the time stream steps by
# a length's duration (about half a minute), the distance stream by the pool
# length. Every interval is longer than the 1 Hz resampler's fill bound, so a
# pace path that treats each as an unrecorded gap sees no swimming at all,
# and no pool swim ever derives the threshold pace the career page says two
# 20-minute swims set. A recorded wall rest is a sample at the same distance,
# and a swim's continuous stretch survives up to 5 s without distance gained
# (a turn) and ends at 6 s (a rest), so a set of fast lengths with rests
# between them never reads as 20 sustained minutes at the lengths' speed.
b_pool_swim! : Ctx => Try({}, _)
b_pool_swim! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8201,'Pool Swim','Swim','2019-05-06T07:00:00Z',2520,2250),(8202,'Pool Swim','Swim','2019-05-13T07:00:00Z',2520,2250),(8203,'Pool Sets','Swim','2019-05-20T07:00:00Z',2520,2250),(8204,'Pool Turns','Swim','2019-05-27T07:00:00Z',2520,2250),(8205,'Sprint Set','Swim','2019-05-29T07:00:00Z',1600,2000);")
	_ = seed_pool_swim_stream!(ctx.db, 8201, 90, 28, 0, 0)
	_ = seed_pool_swim_stream!(ctx.db, 8202, 90, 28, 0, 0)
	_ = seed_pool_swim_stream!(ctx.db, 8203, 90, 28, 16, 45)
	_ = seed_pool_swim_stream!(ctx.db, 8204, 90, 28, 1, 5)
	_ = seed_pool_swim_stream!(ctx.db, 8205, 80, 20, 1, 29)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	cm_s! = |id, col| Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(COALESCE(${col}, 0) * 100) AS INTEGER) FROM activity_metrics WHERE activity_id=${id};"))
	# 25 m every 28 s is 0.89 m/s, and the threshold is 0.95 of that best
	check!("a pool swim streamed length by length yields its 20-minute pace best (${cm_s!("8201", "best_20min_speed")})", cm_s!("8201", "best_20min_speed") == "89" and cm_s!("8202", "best_20min_speed") == "89")?
	check!("...two of them within 60 days derive a threshold pace (${cm_s!("8202", "threshold_pace_used")})", cm_s!("8201", "threshold_pace_used") == "85" and cm_s!("8202", "threshold_pace_used") == "85")?
	models = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model, ',') FROM (SELECT load_model FROM activity_metrics WHERE activity_id BETWEEN 8201 AND 8205 ORDER BY activity_id);"))
	check!("...and every pool swim scores on pace (${models})", models == "rtss,rtss,rtss,rtss,rtss")?
	tss = sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(tss, 0) FROM activity_metrics WHERE activity_id=8202;")))
	check!("...at a sane magnitude for 42 minutes just over threshold (${Str.trim(sql!(ctx.db, "SELECT ROUND(tss, 1) FROM activity_metrics WHERE activity_id=8202;"))})", tss > 60.0 and tss < 100.0)?
	check!("a wall rest breaks the 20 minutes, leaving the 5-minute best between rests", cm_s!("8203", "best_20min_speed") == "0" and cm_s!("8203", "best_300s_speed") == "89")?
	check!("...while a turn's few seconds without distance do not", cm_s!("8204", "best_20min_speed") == "89")?
	# 25 m in 20 s is 1.25 m/s; stitched across its rests it would set the threshold
	check!("a sprint set with a rest after every length is no 20-minute swim, and sets no threshold (${cm_s!("8205", "best_20min_speed")}/${cm_s!("8205", "threshold_pace_used")})", cm_s!("8205", "best_20min_speed") == "0" and cm_s!("8205", "threshold_pace_used") == "85")?
	spine = Str.trim(sql!(ctx.db, "SELECT fam || '/' || kind || '/' || CAST(ROUND(value * 100) AS INTEGER) FROM monthly_threshold WHERE month = '2019-05' AND fam = 'Swim';"))
	check!("the month's swimming threshold reaches the career spine (${spine})", spine == "Swim/pace/85")?
	# the career page's other way to a swimming threshold: a 400 m and 200 m
	# test, timed on the same length-by-length stream
	css = strjq!(ctx, ["test", "8203", "css"], "[.data.signal, .data.unit, (.data.value * 100 | round)] | map(tostring) | join(\",\")")
	check!("a 400 m and 200 m swim test marks from a length-by-length stream (${css})", css == "pace,m/s,89")?
	_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id = 8203;")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (8201,8202,8203,8204,8205); DELETE FROM activity_metrics WHERE activity_id IN (8201,8202,8203,8204,8205); DELETE FROM streams WHERE activity_id IN (8201,8202,8203,8204,8205);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── progress A: EF lens, date -> workout, chronological, no-workout ──
b_progress_a! : Ctx => Try({}, _)
b_progress_a! = |ctx| {
	_ = seed_ride!(ctx.db, "201", "Test Class", "2025-01-01T10:00:00Z", "3600", "20000", "180", "150")
	_ = seed_ride!(ctx.db, "202", "Test Class", "2025-06-01T10:00:00Z", "3600", "20000", "210", "150")
	# Each ride carries its OWN power stream. Under period-accurate FTP (ADR
	# 0005) a ride is scored by the fitness in force in ITS era, so a 2025 ride
	# with no 20-min best anywhere near it derives FTP 0, the ladder skips the
	# power rungs, and np_w is never stored — the EF lens (NP per heartbeat)
	# then has nothing to read. Real power gives the lens real input.
	_ = seed_power_stream!(ctx.db, 201, 1300, 180)
	_ = seed_power_stream!(ctx.db, 202, 1300, 210)
	# an FTP needs two sessions of the family with a best in the window,
	# so each era gets a companion of its own class (Companion Spin cannot group
	# with Test Class) inside the trailing 60 days: the FTP those rides score by
	# is still their era's own, and the EF lens still has np_w to read
	_ = seed_ride!(ctx.db, "2031", "Companion Spin", "2024-12-20T10:00:00Z", "1300", "8000", "180", "150")
	_ = seed_ride!(ctx.db, "2032", "Companion Spin", "2025-05-20T10:00:00Z", "1300", "8000", "210", "150")
	_ = seed_power_stream!(ctx.db, 2031, 1300, 180)
	_ = seed_power_stream!(ctx.db, 2032, 1300, 210)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("progress anchor echoes date", strjq!(ctx, ["progress", "2025-06-01"], ".data.anchor_date") == "2025-06-01")?
	check!("progress 2 sessions", strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].sessions | length") == "2")?
	check!("progress group name", strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].name") == "Test Class")?
	check!("progress uses EF lens", strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].lens") == "ef")?
	check!("progress chronological (earliest first)", strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].sessions[0].date") == "2025-01-01")?
	check_near!("progress EF[0] ~1.20", sfloat(strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].sessions[0].score")), 1.20, 0.01)?
	check_near!("progress EF[1] ~1.40", sfloat(strjq!(ctx, ["progress", "2025-06-01"], ".data.groups[0].sessions[1].score")), 1.40, 0.01)?
	# a workout with only ONE session must say so in its own terms — "one
	# comparable session" read as though it pointed at some other session. Seeded
	# as its own uniquely-named class so it cannot group with Test Class.
	# id 204, not 203: b_progress_b! re-seeds 203 as a different activity, and
	# seed_ride! is a plain INSERT whose UNIQUE failure sql! would swallow — safe
	# today only because this block's DELETEs run first, a coupling that makes
	# correctness depend on cleanup that looks redundant.
	_ = seed_ride!(ctx.db, "204", "Solo Class", "2025-03-03T10:00:00Z", "3600", "20000", "190", "150")
	_ = seed_power_stream!(ctx.db, 204, 1300, 190)
	# its own era's companion, another class, so Solo Class stays lone
	_ = seed_ride!(ctx.db, "2041", "Companion Spin", "2025-02-20T10:00:00Z", "1300", "8000", "190", "150")
	_ = seed_power_stream!(ctx.db, 2041, 1300, 190)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	solo_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-03-03"])
	check!("a lone session says it is the first, not that it has a comparable", Str.contains(solo_h, "first session of this workout"))?
	# NOT `!contains("one comparable session")` — that is the mutually exclusive arm of the
	# same `if`, so proving the new string present already proves it absent and the check
	# could never fail independently. These two catch a different regression: the
	# single-session branch being removed entirely so a lone row falls through to the trend
	# arm, which would report a fabricated 0% change.
	check!("...and does not fall through to the trend arm", !(Str.contains(solo_h, "holding steady")) and !(Str.contains(solo_h, "(0%)")))?
	# remove the fixture and REBUILD daily_load — later checks assert on fitness numbers,
	# and an extra scored activity left behind silently moves them. A seeded row that
	# outlives its own check is how a suite starts testing the state of its neighbours.
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (204, 2041);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (204, 2041);")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (204, 2041);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("progress json no-workout error", Str.contains(stride!(ctx.bin, ctx.home, ["progress", "1999-01-01"]), "no_workout_on_date"))?
	Ok({})
}

# ── progress B: distance gate, bare anchor, last-vs-best rendering ──
b_progress_b! : Ctx => Try({}, _)
b_progress_b! = |ctx| {
	_ = seed_ride!(ctx.db, "211", "Morning Ride", "2025-03-01T08:00:00Z", "3600", "20000", "150", "140")
	_ = seed_ride!(ctx.db, "212", "Morning Ride", "2025-03-08T08:00:00Z", "3600", "21000", "160", "140")
	_ = seed_ride!(ctx.db, "213", "Morning Ride", "2025-03-15T08:00:00Z", "7200", "40000", "170", "140")
	# own streams, same reason as the block above: under ADR 0005 a ride is scored by the
	# fitness in force in its own era, so each fixture ride needs its own power basis.
	_ = seed_power_stream!(ctx.db, 211, 1300, 150)
	_ = seed_power_stream!(ctx.db, 212, 1300, 160)
	_ = seed_power_stream!(ctx.db, 213, 1300, 170)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("auto-name distance-gated to 2 sessions", strjq!(ctx, ["progress", "2025-03-01"], ".data.groups[0].sessions | length") == "2")?
	# ── an impossible heart rate is not a light session ─────────────────
	# `lens_score` tested `avg_hr > 0.0` while `valid_hr` (35-220) sat in the same
	# module and decoupling already applied it — the codebase disbelieved a number
	# in one place and built a training verdict on it in another: two rowing
	# sessions at 18.0 and 31.3 bpm produced "improving (221%)" and "88% below
	# your best" while the `drift` column printed `-` for exactly those rows.
	# 18 bpm here, not 34: a value just outside the bound would pass on an
	# off-by-one and says nothing about WHY the bound exists.
	_ = seed_ride!(ctx.db, "231", "HR Sanity Class", "2025-02-01T08:00:00Z", "3600", "20000", "150", "140")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (232,'HR Sanity Class','Ride','2025-02-08T08:00:00Z',3600,20000,155,155,18);")
	_ = seed_ride!(ctx.db, "233", "HR Sanity Class", "2025-02-15T08:00:00Z", "3600", "20000", "160", "145")
	_ = seed_power_stream!(ctx.db, 231, 1300, 150)
	_ = seed_power_stream!(ctx.db, 232, 1300, 155)
	_ = seed_power_stream!(ctx.db, 233, 1300, 160)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# the 18 bpm row would score 155/18 = 8.6 against ~1.1 for the real ones, so
	# under a presence-only predicate it becomes the "best" session and every trend reads
	# off it. `doctor` reads the same column, and `> 0` is a presence test where
	# this is a coverage measure — how many sessions the engine can USE a heart
	# rate from. What the change buys is not a smaller number (672 either
	# way): a `has_hr` that cannot disagree with `with_hr`, and a CAST that stops
	# a BLOB reading as strapless.
	#
	# Placed HERE, inside the HR-sanity fixture, where an out-of-band row exists —
	# building one in the doctor block polluted a planned-session check downstream
	# in EXECUTION order (it runs later, though it sits earlier in the file).
	#
	# A RELATION against SQL, so it cannot pollute and fails the moment the
	# predicate drifts from the one written here. Its limit: a relation restating
	# the implementation detects drift BETWEEN the two expressions, never a defect
	# they SHARE — the delta checks below cover that; this covers the count being
	# right for the wrong population. The SQL side carries the CAST and the ZONE
	# ARM because the implementation does; without the zone arm it still passes
	# here (the only out-of-band row at this point has no zone seconds) and would
	# break at the first upstream fixture carrying zone seconds without a valid
	# scalar, under a check name mentioning neither.
	check!("doctor counts usable heart rates, not merely present ones", strjq!(ctx, ["doctor"], ".data.with_hr") == Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE (CAST(a.avg_hr AS REAL) BETWEEN 35 AND 220 OR COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0) > 0);")))?
	# ...and the relation is not vacuous: with the 18 bpm row present the two predicates give
	# different answers, which is what makes the check above mean anything. Without
	# this the first check passes on any fixture where nothing is out of band — the
	# state of the fixture at the doctor block.
	check!("...and the fixture can tell the shipped predicate from the presence test it replaced", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities WHERE COALESCE(avg_hr,0) > 0;")) != Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE (CAST(a.avg_hr AS REAL) BETWEEN 35 AND 220 OR COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0) > 0);")))?
	# ...and both halves of the predicate, proven by DELTA rather than restating
	# the implementation's SQL: the relation above detects drift BETWEEN the two
	# expressions, never a defect they SHARE — and they shared one: without a CAST,
	# `avg_hr BETWEEN 35 AND 220` is FALSE for a BLOB (SQLite sorts BLOB above
	# every number) while `> 0` was TRUE for it, an over-count fixed by an
	# under-count on the same value class.
	# 235 is the stream case (impossible STORED average, clean 150 stream);
	# 236 is the CAST case (a BLOB of the bytes "100", which every other consumer
	# casts and treats as 100 bpm).
	before_hr = strjq!(ctx, ["doctor"], ".data.with_hr")
	# moving_time 1300 to match the 1300-sample stream. Declared at 3600 the
	# stream spans 0.36 of the session and the stream-coverage gate refuses it —
	# correctly, that is a strap that died a third of the way in — so the row
	# would fall back to its stored 18 and this check would measure a delta of 1
	# where it means to measure 2.
	_ = seed_ride!(ctx.db, "235", "Doctor Stream HR", "2025-02-16T09:00:00Z", "1300", "12000", "200", "18")
	_ = seed_power_hr_stream!(ctx.db, 235, 1300, 200, 150)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,weighted_avg_watts,avg_hr) VALUES (236,'Doctor Blob HR','Ride','2025-02-17T09:00:00Z',3600,30000,200,200,x'313030');")
	# POWER only, deliberately. Given an HR stream this row would be rescued by the stream
	# fallback and the CAST would never see the BLOB — which is exactly what the first
	# version did, and it passed against the missing-CAST mutation it exists to catch.
	_ = seed_power_stream!(ctx.db, 236, 1300, 200)
	# 239 is the ZONE arm. Stored average 18, and a stream that stops at 1300 s
	# of a 3600 s ride — span 0.36, so the stream-coverage gate refuses it and
	# `avg_hr_stream` is NULL. Neither scalar can classify it. But the analyzer
	# built zone seconds from those same samples, and the ladder scores load
	# from them, so the engine demonstrably CAN use a heart rate here.
	#
	# Without the zone arm `doctor` contradicts itself on such a row:
	# `load_model = 'hr_zones'`, counted in `medium (HR / RPE)` and excluded
	# from `with_hr` in the same run. Every other fixture reaching `with_hr` is
	# classified by a scalar, so this is the only check on that arm.
	_ = seed_ride!(ctx.db, "239", "Doctor Zone Only", "2025-02-19T09:00:00Z", "3600", "30000", "0", "18")
	_ = seed_hr_stream!(ctx.db, 239, 1300, 150)
	# NULL, not 0: `seed_ride!` writes both watts columns, and a stored 0 still satisfies the
	# ladder's `weighted_watts` rung, which then scored tss 0 through a power model on a
	# session with no meter. Absence has to be absence here for the HR rung to be reached.
	_ = sql!(ctx.db, "UPDATE activities SET avg_watts = NULL, weighted_avg_watts = NULL WHERE id = 239;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check_near!("a zone-classified, a BLOB-stored and an HR-only reading all count as usable", sfloat(strjq!(ctx, ["doctor"], ".data.with_hr")) - sfloat(before_hr), 3.0, 0.001)?
	# ...and 239 really is classified by the ZONE arm alone rather than by a scalar that
	# slipped through. Without this, the check above would still pass if the gate stopped
	# refusing that stream, and the zone arm would go back to being untested.
	check!("...and the zone-only row has no usable scalar, so only the zone arm can count it", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE a.id = 239 AND m.avg_hr_stream IS NULL AND NOT (CAST(a.avg_hr AS REAL) BETWEEN 35 AND 220) AND COALESCE(m.z1_s,0)+COALESCE(m.z2_s,0)+COALESCE(m.z3_s,0)+COALESCE(m.z4_s,0)+COALESCE(m.z5_s,0) > 0;")) == "1")?
	# ...and it is scored `hr_zones`, which is what makes it the live row's shape rather
	# than merely a row with zone seconds. Seeded with watts instead, the ladder takes the
	# power rung and the `hr_zones` claim describes a different row.
	# Scored this way it is the contradiction end to end: the same payload counts it in
	# `medium (HR / RPE)`, so `with_hr` must count it too.
	check!("...and its load really was computed FROM heart rate, which is the contradiction", strjq!(ctx, ["activity", "239"], ".data.load_model") == "hr_zones")?
	# ...and `has_hr` agrees. It is a separate query on a separate predicate,
	# and this is its only check. A row doctor calls strapless in one field
	# while counting it as usable in another would put two contradictory
	# sentences in one run.
	check!("...and the streak site agrees with the coverage site about the same rows", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "0")?
	# ...and that agreement is not free. The check above holds under `> 0` as
	# well — a BLOB is greater than 0 and so is a stored 18 — so on its own it
	# leaves `has_hr` uncovered. 237 is the row the two predicates answer
	# differently: an impossible stored average with NO stream, so nothing can
	# rescue it. `> 0` calls it strapped and resets the streak; the bound calls
	# it strapless and opens one. Dated TODAY, strictly past the fixture's
	# newest surviving row (102, d2 10:00): the streak walks newest-first, so a
	# row planted behind a strapped one is never reached and the check reads 0
	# whatever the predicate does. RELATIVE, not absolute: an absolute date rots
	# — the day d2 catches up to it, 102 outranks this row and the check fails
	# on unchanged code.
	_ = seed_ride!(ctx.db, "237", "Doctor Broken Strap", "${ctx.today}T09:00:00Z", "3600", "30000", "200", "18")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("an unusable reading OPENS a strapless streak rather than resetting it", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "1")?
	# ...and 238 covers the half 237 cannot: 237 has NO stream, so it exercises
	# only the scalar bound and cannot see the streak site's zone arm. 238 has
	# an impossible stored average AND a stream, so the ZONE arm is what
	# classifies it. Without 238 the row could be counted as usable by `with_hr`
	# while being called strapless by the streak, which is exactly what
	# `schemas/v3/doctor.json` publishes as a guarantee about these two fields.
	# Later the same day as 237, so 238 is the newest row and the walk starts on
	# it.
	_ = seed_ride!(ctx.db, "238", "Doctor Rescued Strap", "${ctx.today}T10:00:00Z", "1300", "12000", "200", "18")
	_ = seed_power_hr_stream!(ctx.db, 238, 1300, 200, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a session with usable zone seconds RESETS the streak, as the coverage count says", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "0")?
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 238; DELETE FROM activity_segments WHERE activity_id = 238; DELETE FROM activity_metrics WHERE activity_id = 238; DELETE FROM activities WHERE id = 238;")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 237; DELETE FROM activities WHERE id = 237;")
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (235,236,239); DELETE FROM activity_segments WHERE activity_id IN (235,236,239); DELETE FROM activity_metrics WHERE activity_id IN (235,236,239); DELETE FROM activities WHERE id IN (235,236,239);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("an 18 bpm ride is refused by the EF lens, not scored as the best session", strjq!(ctx, ["progress", "2025-02-15"], "[.data.groups[] | select(.name | startswith(\"HR Sanity\")) | .sessions | length] | join(\",\")") == "2")?
	check!("...and it is DECLARED withheld rather than silently dropped", strjq!(ctx, ["progress", "2025-02-15"], "[.data.groups[] | select(.name | startswith(\"HR Sanity\")) | .hidden_lens] | join(\",\")") == "1")?
	check!("...and no session scores off it", sfloat(strjq!(ctx, ["progress", "2025-02-15"], "[.data.groups[] | select(.name | startswith(\"HR Sanity\")) | .sessions[].score] | max")) < 3.0)?
	# ...and the SPEED/HR lens too, which the EF fixture cannot reach. Both arms
	# divide by the same number and are wrong in the same way, so each needs its
	# own oracle. A distance-carrying, power-free group takes that lens.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (241,'HR Sanity Row','Rowing','2025-02-01T09:00:00Z',3600,12000,140),(242,'HR Sanity Row','Rowing','2025-02-08T09:00:00Z',3600,12000,18),(243,'HR Sanity Row','Rowing','2025-02-15T09:00:00Z',3600,12000,145);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# the LENS is pinned alongside the count. Without it the check establishes only that a
	# row went missing, and the coupling to the speed/HR arm is carried by mutation rather
	# than by the assertion — true today, invisible to anyone reading the check tomorrow.
	check!("an 18 bpm row is refused by the speed/HR lens as well", strjq!(ctx, ["progress", "2025-02-15"], "[.data.groups[] | select(.name | startswith(\"HR Sanity Row\")) | \"\\(.lens)/\\(.sessions | length)\"] | join(\",\")") == "speed_hr/2")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (241,242,243); DELETE FROM activities WHERE id IN (241,242,243);")
	# ── the COMBINED reason. The agreement rule and both counts
	# are asserted only here. Reaching the both-causes arm needs an AUTO-NAMED
	# group (only those truncate by distance; `is_auto_name` keys on the first
	# word, so "Evening Ride" qualifies). A distinct prefix from the `Morning
	# Ride` fixtures — groups are keyed by NAME, so reusing it would change the
	# totals the scope-only check upstream pins.
	_ = seed_ride!(ctx.db, "271", "Evening Ride", "2025-05-02T18:00:00Z", "3600", "20000", "150", "140")
	_ = seed_ride!(ctx.db, "272", "Evening Ride", "2025-05-09T18:00:00Z", "3600", "20000", "155", "18")
	_ = seed_ride!(ctx.db, "273", "Evening Ride", "2025-05-16T18:00:00Z", "3600", "20000", "160", "145")
	_ = seed_ride!(ctx.db, "274", "Evening Ride", "2025-05-05T18:00:00Z", "3600", "40000", "150", "140")
	_ = seed_power_stream!(ctx.db, 271, 1300, 150)
	_ = seed_power_stream!(ctx.db, 272, 1300, 155)
	_ = seed_power_stream!(ctx.db, 273, 1300, 160)
	_ = seed_power_stream!(ctx.db, 274, 1300, 150)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# anchored on the 20 km ride: the 40 km one is outside the 10% band (SCOPE), the 18 bpm
	# one is inside it and refused by the lens (LENS). One of each, which is the arm that
	# renders both counts.
	ev_split = strjq!(ctx, ["progress", "2025-05-16"], "[.data.groups[] | select(.name | startswith(\"Evening Ride\")) | \"\\(.hidden_scope)/\\(.hidden_lens)/\\(.hidden)\"] | join(\",\")")
	check!("a group hidden by BOTH gates counts each cause, and they sum to the total", ev_split == "1/1/2")?
	ev_human = stride_human!(ctx.bin, ctx.home, ["progress", "2025-05-16"])
	# The counts are asserted IN the sentence, not just in the payload. "or" was compatible
	# with 1/1 and with 22/1 alike, which is the whole point: the machine surface knew the
	# split and the person was told a disjunction.
	check!("...and the human line carries both numbers, not a disjunction", Str.contains(ev_human, "(1 hidden: a different distance for this workout; 1 shown unscored: needs power and HR)"))?
	check!("...and does not offer the reader a guess between the two causes", !(Str.contains(ev_human, "a different distance for this workout, or")))?
	# ...and the AGREEMENT rule, on the boundary that decides it: a second
	# lens-dropped ride moves the count to 2 and the verb must move with it —
	# pinning only the singular case accepts the inverted rule, which renders
	# correctly for exactly one count. To re-prove either, mutate ONLY the verb
	# string it names (each then fails alone). Reverting the rule and
	# neutralising earlier checks does not work: `check!` returns Err into `?`,
	# so the first failure shadows everything after it, and DELETING a check
	# orphans its binding and turns the run into a build warning — rc 2, which
	# looks nothing like a failing suite.
	_ = seed_ride!(ctx.db, "275", "Evening Ride", "2025-05-12T18:00:00Z", "3600", "20000", "158", "20")
	_ = seed_power_stream!(ctx.db, 275, 1300, 158)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	ev_human2 = stride_human!(ctx.bin, ctx.home, ["progress", "2025-05-16"])
	check!("...and two lens-dropped rows take the plural verb, which the count-1 case cannot show", Str.contains(ev_human2, "(1 hidden: a different distance for this workout; 2 shown unscored: need power and HR)"))?
	# The needle carries the NEW wording, not "2 needs power and HR": the render can no
	# longer emit that for any input — `" shown unscored: "` always sits
	# between the count and the verb — so a check on it could not fail and was green on
	# the very inversion it names (inverting `lens_needs`' Ef plural arm printed ok).
	# A blanket reword hits the assertion and leaves the counter-example behind.
	check!("...and not the singular one the inverted rule would print here", !(Str.contains(ev_human2, "2 shown unscored: needs power and HR")))?
	# ...and the SpeedHr arm, the one a real database most often renders for
	# both-cause groups: `lens_needs` is a three-armed match, and a fixture on
	# one arm tests a SIBLING of the case the rule fires on, so each SpeedHr
	# string needs its own check. Rowing with distance and HR and no power takes
	# this lens.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (281,'Evening Row','Rowing','2025-06-02T18:00:00Z',3600,12000,140),(282,'Evening Row','Rowing','2025-06-09T18:00:00Z',3600,12000,18),(283,'Evening Row','Rowing','2025-06-16T18:00:00Z',3600,12000,145),(284,'Evening Row','Rowing','2025-06-05T18:00:00Z',3600,24000,140);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	row_human = stride_human!(ctx.bin, ctx.home, ["progress", "2025-06-16"])
	check!("the speed/HR arm renders its own singular verb, not the EF arm's", Str.contains(row_human, "(1 hidden: a different distance for this workout; 1 shown unscored: needs distance and HR)"))?
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (285,'Evening Row','Rowing','2025-06-12T18:00:00Z',3600,12000,20);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and its plural verb, which is what 27 of the 35 real groups print", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "2025-06-16"]), "(1 hidden: a different distance for this workout; 2 shown unscored: need distance and HR)"))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (281,282,283,284,285); DELETE FROM activities WHERE id IN (281,282,283,284,285);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ...and the THIRD arm. The Rpe combined arm is NOT unreachable — that
	# reasoning conflated a KIND with a LENS: the combined arm is reached through
	# `SimilarDistance`, and nothing about the lens decides which kind
	# anchor_filter returns. The real constraint shapes this fixture: NO row may
	# be SpeedHr-scorable, and every row carries distance and moving_time, so no
	# row may carry a valid HR — one strapped session anywhere takes the lens
	# away from Rpe. A pool swim logged without a strap, which is not contrived:
	# the real database has 20 rpe-lens groups.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (291,'Evening Swim','Swim','2025-07-01T18:00:00Z',3600,2000),(292,'Evening Swim','Swim','2025-07-08T18:00:00Z',3600,9000),(293,'Evening Swim','Swim','2025-07-15T18:00:00Z',3600,2000),(294,'Evening Swim','Swim','2025-07-22T18:00:00Z',3600,2000),(295,'Evening Swim','Swim','2025-07-29T18:00:00Z',3600,2000);")
	_ = sql!(ctx.db, "INSERT INTO ratings (activity_id,rpe,rated_at) VALUES (291,7.0,'2025-07-01'),(295,6.0,'2025-07-29');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the rpe arm renders its plural verb too", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "2025-07-29"]), "(1 hidden: a different distance for this workout; 2 shown unscored: need a rating)"))?
	_ = sql!(ctx.db, "INSERT INTO ratings (activity_id,rpe,rated_at) VALUES (294,5.0,'2025-07-22');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...and its singular verb, so all three lenses are pinned on both sides of the count", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "2025-07-29"]), "(1 hidden: a different distance for this workout; 1 shown unscored: needs a rating)"))?
	# `ratings` too — first fixture to write `ctx.db`'s `ratings`, which is the load-bearing
	# part and not the same as "first to write ratings at all": the `an_db` sandbox has its
	# own at ~3642, and the `rate` fixture below writes one on purpose and deliberately
	# asserts it SURVIVES. So no existing cleanup covers these rows, and without this line
	# three of them live on into every later check under a fully green suite — measured,
	# dropping just this clause leaves 940 == 940 while the residue dump grows by three
	# INSERTs.
	_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id IN (291,292,293,294,295); DELETE FROM activity_metrics WHERE activity_id IN (291,292,293,294,295); DELETE FROM activities WHERE id IN (291,292,293,294,295);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (271,272,273,274,275); DELETE FROM streams WHERE activity_id IN (271,272,273,274,275); DELETE FROM activities WHERE id IN (271,272,273,274,275);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (231,232,233); DELETE FROM streams WHERE activity_id IN (231,232,233); DELETE FROM activities WHERE id IN (231,232,233);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("40km ride excluded", sfloat(strjq!(ctx, ["progress", "2025-03-01"], ".data.groups[0].sessions | map(.distance_m) | max")) < 30000.0)?
	check!("progress human empty-date guard", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "1999-01-01"]), "no workout found"))?
	check!("unscorable workout explains lens", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", ctx.d1]), "can't be compared"))?
	check!("bare progress resolves an anchor", is_nonempty(strjq!(ctx, ["progress"], ".data.anchor_date")))?
	check!("bare progress has sessions", sfloat(strjq!(ctx, ["progress"], ".data.groups[0].sessions | length")) >= 1.0)?
	check!("rowing anchor uses speed_hr lens", strjq!(ctx, ["progress"], ".data.groups[0].lens") == "speed_hr")?
	check!("SpeedHr lens shows pace column", Str.contains(stride_human!(ctx.bin, ctx.home, ["progress"]), "pace (min/km)"))?
	# ── the gap fold END TO END ────────────────
	#
	# The gap marker folds over the UNFILTERED day series. Direct Render
	# calls with hand-built arguments cannot see the path from query through
	# keep_scored into the renderer, so this drives it end to end: with
	# `all_days = []` in ReportSessions.roc the fold runs over survivors on real
	# data. Three rides, the middle one with NO heart rate so the EF lens
	# refuses it. Real spacing is 62 then 41 days — neither a break; the two
	# SHOWN rows are 103 days apart, so a fold over survivors prints `···` and a
	# fold over the real series does not.
	_ = seed_ride!(ctx.db, "221", "Gap Probe Class", "2025-01-05T08:00:00Z", "3600", "20000", "150", "140")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts) VALUES (222,'Gap Probe Class','Ride','2025-03-08T08:00:00Z',3600,20000,155,155);")
	_ = seed_ride!(ctx.db, "223", "Gap Probe Class", "2025-04-18T08:00:00Z", "3600", "20000", "160", "145")
	_ = seed_power_stream!(ctx.db, 221, 1300, 150)
	_ = seed_power_stream!(ctx.db, 222, 1300, 155)
	_ = seed_power_stream!(ctx.db, 223, 1300, 160)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	gap_probe = stride_human!(ctx.bin, ctx.home, ["progress", "2025-04-18"])
	gp_marks = List.len(Str.split_on(gap_probe, "···")) - 1
	# 1 = the legend alone. Counted, not `Str.contains`, for the reason above.
	check!("a dropped ride does not fabricate a gap between the rows that remain (marks: ${U64.to_str(gp_marks)})", gp_marks == 1)?
	# ...and the dropped ride is DECLARED, so this is a filtered view rather than
	# a wrong one. The assertion pins the FULL clause, not "1 shown unscored": with
	# ten more HR-less rides the render says "(11 shown unscored: …)", which contains
	# "1 shown unscored", so only the FULL clause cannot pass on the 11-count form.
	check!("...and the group says one session was withheld", Str.contains(gap_probe, "(1 shown unscored: needs power and HR)"))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (221,222,223); DELETE FROM streams WHERE activity_id IN (221,222,223); DELETE FROM activities WHERE id IN (221,222,223);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = seed_ride!(ctx.db, "203", "Test Class", "2025-07-01T10:00:00Z", "3600", "20000", "150", "150")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	prog_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-07-01"])
	check!("weaker last shows below-your-best line", Str.contains(prog_h, "below your best"))?
	check!("verdict computes overall avg EF 1.20", Str.contains(prog_h, "(overall avg 1.20)"))?
	# the value and the FULL 12-block bar on one physical line — the bar column must
	# never be the one render_table squeezes and word-wraps (it was, before headers
	# went terse: the split bar looked broken and unreadable)
	check!("best session renders full ef bar unwrapped", Str.contains(prog_h, "1.40 ████████████"))?
	check!("asked-date row carries marker on the date", Str.contains(prog_h, "2025-07-01 ◀"))?
	# COUNTS the marker: `contains "···"` could never fail — the legend line
	# ends with `··· = a break over 90 days`, so the glyph is in every
	# rendering. 8 = one legend mention plus the gap row's seven cells — coupled
	# to the EF column count: add a column and this fails for a reason unrelated
	# to gaps (Render.roc carries the same coupling in its own expect).
	gap_marks = List.len(Str.split_on(prog_h, "···")) - 1
	check!("far-apart sessions show a gap ROW, not just the legend (marks: ${U64.to_str(gap_marks)})", gap_marks == 8)?
	# ...and the BOUNDARY that decides it, which the count above cannot see:
	# Render draws the row on `max_real_gap(...) > gap_days`, and this fixture's
	# gaps are 151 and 30 days, so no comparison lands on 90 and the operator is
	# free to move. A scratch HOME because the pair must be EXACTLY 90 days
	# apart, and adding it here would move `gap_marks` and the session counts.
	# 2025-01-01 to 2025-04-01 is 90 days: correct `> 90` draws NO row (probe
	# reads 1/2); a relaxed operator draws it (2/2).
	gap_90 = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; HOME=$h '${ctx.bin}' init >/dev/null 2>&1; HOME=$h '${ctx.bin}' config set hr_z1_max 130 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config set hr_z2_max 150 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config set hr_z3_max 165 >/dev/null 2>&1; HOME=$h '${ctx.bin}' config set hr_z4_max 180 >/dev/null 2>&1; sqlite3 $h/.stride/db.sqlite \"INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (961,'Boundary Class','Ride','2025-01-01T10:00:00Z',3600,20000,180,180,150),(962,'Boundary Class','Ride','2025-04-01T10:00:00Z',3600,20000,210,210,150);\" >/dev/null 2>&1; HOME=$h '${ctx.bin}' analyze >/dev/null 2>&1; out=$(HOME=$h '${ctx.bin}' progress 2025-04-01 2>&1); printf '%s/%s' \"$(printf '%s' \"$out\" | grep -c '···')\" \"$(printf '%s' \"$out\" | grep -c '^│ 2025-')\""))
	# BOTH numbers, and the second is the point: `1` alone means "one line holds
	# the glyph", equally true of a group holding ONE row where no 90-day
	# comparison happens — demonstrated by dropping avg_hr from ride 962, the
	# group fell to one row, and the check went green on the exact defect it
	# catches. The probe states both rides survived every gate before its mark
	# count means anything.
	# `1/2` = legend mention only, two rendered rows; a relaxed operator gives
	# `2/2`. `grep -c` counts LINES and the gap row is ONE line carrying seven
	# glyphs, so reachable values are 0/1/2 — never the glyph-count 8 of the
	# neighbouring checks.
	check!("a gap of exactly 90 days draws NO gap row, with both rides still rendered", gap_90 == "1/2")?
	check!("progress desc lists newest session first", strjq!(ctx, ["progress", "2025-07-01", "desc"], ".data.groups[0].sessions[0].date") == "2025-07-01")?
	# The verdict must be computed on the CHRONOLOGICAL series regardless of display order:
	# this fixture rises 1.20 -> 1.40 -> falls, and reads "declining" either way. Asserting
	# the trend LABEL, not the last-vs-best footer — the footer compares the final session
	# to the best one and would still read "below your best" even if reversing the list had
	# flipped the trend, so it could not catch the regression this check is named for.
	desc_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-07-01", "desc"])
	asc_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-07-01", "asc"])
	check!("progress desc keeps the chronological verdict", Str.contains(desc_h, "declining") and Str.contains(asc_h, "declining"))?
	check!("progress rejects a bad sort word", Str.contains(stride!(ctx.bin, ctx.home, ["progress", "2025-07-01", "sideways"]), "asc|desc"))?

	# the anchor session is not exempt from its own lens. Two rides sharing a name and
	# distance so they group together, neither with power so the lens is speed/HR: the anchor
	# has NO hr and drops out, the sibling stays. The group stays non-empty, so only the
	# anchor check tells the reader the asked-about session is not in the trend.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (215,'Anchor Probe Ride','Ride','2025-04-01T08:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (216,'Anchor Probe Ride','Ride','2025-04-20T08:00:00Z',3600,20000,140);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	anchor_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-04-01"])
	# The banner must not say the row "isn't shown in its own table":
	# the row is rendered, with its lens cells blank, so it says where to look
	# instead.
	check!("an unscorable anchor says it is shown WITHOUT a score, not that it is missing", Str.contains(anchor_h, "is shown below WITHOUT a score"))?
	check!("...and does not still claim the row is absent", !(Str.contains(anchor_h, "isn't shown in its own table")))?
	check!("and the table still shows the scorable sibling", Str.contains(anchor_h, "2025-04-20"))?
	# ...and the anchor ITSELF is in the table, which is the whole point and
	# what the banner now promises. Asserting the date alone would pass on the ⚠ line, which
	# names it — so this asserts the TABLE ROW, by its leading border glyph.
	check!("...and the unscorable anchor is rendered too, rather than dropped", Str.contains(anchor_h, "│ 2025-04-01 ◀"))?
	# ...with the lens cells blank rather than a fabricated score. `speed_hr` is the lens
	# here, so the row must carry "-" where the pace/HR figure would be; a `0.00` with an
	# empty bar would read as a measured worst-ever session rather than an absent one.
	check!("...with its lens cells blank, not a fabricated zero", !(Str.contains(anchor_h, "0.00")))?
	# ...and the same row as the NEWEST session — a different code path: if
	# `last_vs_best` read the unfiltered rows, an unscorable newest session would
	# produce "last: 0.00 — 100% below your best", a fabricated zero in a SENTENCE
	# two lines under a table printing "-" for it.
	# The fixture above cannot see it (its unscorable row is the OLDER one).
	# Two rows, both load-bearing: 218 is a SECOND scored session (with one, the
	# group takes the only-session arm and the line is absent — a check that
	# cannot fail), and its HR is 120 so it scores BETTER than 216: last-vs-best
	# is suppressed when last is also best, which it was on the first attempt,
	# green against a line that never rendered.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (218,'Anchor Probe Ride','Ride','2025-04-10T08:00:00Z',3600,20000,120);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (217,'Anchor Probe Ride','Ride','2025-05-01T08:00:00Z',3600,20000);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	newest_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-05-01"])
	check!("an unscorable NEWEST session leaves last-vs-best on the last SCORED one", Str.contains(newest_h, "last: 2.38 (2025-04-20)"))?
	check!("...rather than reporting it as 100% below your best", !(Str.contains(newest_h, "last: 0.00")))?
	# ...and the arm that fires when the lens scores exactly ONE row: it must count
	# the scored rows, not the unfiltered list, or a group with one scored and several
	# unscored falls to the TREND arm and prints "over 1 sessions … holding steady (0%)",
	# a value compared to itself read as a finding.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (251,'Lone Scored Ride','Ride','2025-06-01T08:00:00Z',3600,20000),(253,'Lone Scored Ride','Ride','2025-06-15T08:00:00Z',3600,0);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (252,'Lone Scored Ride','Ride','2025-06-08T08:00:00Z',3600,20000,140);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	lone_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-06-08"])
	check!("one scored row among unscored takes the only-session arm, not a trend", Str.contains(lone_h, "the only session shown"))?
	check!("...so no 0% verdict is computed from a single point", !(Str.contains(lone_h, "over 1 sessions")))?
	# ...and the BLANKING, which needs its own oracle: the behaviour is right
	# only while something stops it reverting. Ride 253 carries distance 0, so
	# its `km` cell is the blanked one; the pair is a positive and its
	# counter-example (present AND not `0.0`). `kJ` and `load` keep their bare 0
	# by design, so this asserts the km column specifically.
	check!("...and an unscored row with no distance shows the row", Str.contains(lone_h, "│ 2025-06-15"))?
	# The needle bakes in the column width — two trailing spaces, the padding
	# for a 4-wide `km` column whose widest cell is `20.0`. Widen this fixture's
	# distances past 100 km and an unblanked cell renders `│ 0.0 │`, the needle
	# stops matching, and the check goes quiet with its paired positive still
	# green. Whoever edits these distances has to re-check that the needle still
	# fails on an unblanked cell.
	check!("...with its km cell blank rather than a fabricated 0.0", !(Str.contains(lone_h, "│ 0.0  │")))?
	# ...and the other two blanked columns, which the group above cannot reach:
	# it takes the speed/HR lens, so its table has no `np (W)` or `duration`
	# column. Each blanked column needs its own check; one composite check makes
	# a fixture covering one third of the rule look like one covering it. An EF
	# group needs power somewhere, so 261 and 263 carry it and 262 does not.
	_ = seed_ride!(ctx.db, "261", "Power Gap Ride", "2025-08-01T08:00:00Z", "3600", "20000", "150", "140")
	_ = seed_ride!(ctx.db, "263", "Power Gap Ride", "2025-08-15T08:00:00Z", "3600", "20000", "160", "145")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (262,'Power Gap Ride','Ride','2025-08-08T08:00:00Z',3600,20000,142);")
	_ = seed_power_stream!(ctx.db, 261, 1300, 150)
	_ = seed_power_stream!(ctx.db, 263, 1300, 160)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	np_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-08-15"])
	check!("a row with no power renders in an EF table", Str.contains(np_h, "│ 2025-08-08"))?
	check!("...with its np cell blank rather than a fabricated 0", !(Str.contains(np_h, "│ 0      │")))?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (261,262,263); DELETE FROM streams WHERE activity_id IN (261,262,263); DELETE FROM activities WHERE id IN (261,262,263);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# ...and `duration`, on the case the comment beside it already describes: a RATED row —
	# so `lens_score(Rpe, r)` accepts it and it scores a full bar — carrying moving_time 0.
	# That is why its blanking cannot borrow the neighbours' "unreachable on a scored row"
	# argument, and why it needs its own oracle rather than theirs.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (264,'Mobility Block','Workout','2025-09-02T08:00:00Z',1800,0),(265,'Mobility Block','Workout','2025-09-09T08:00:00Z',0,0);")
	_ = sql!(ctx.db, "INSERT INTO ratings (activity_id,rpe,rated_at) VALUES (264,6.0,'2025-09-02'),(265,5.0,'2025-09-09');")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	dur_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-09-09"])
	check!("a rated row with no duration still scores, so it renders", Str.contains(dur_h, "│ 2025-09-09"))?
	# `│ 0m`, not `0m`: the sibling row is 1800 seconds and renders `30m`, which
	# CONTAINS `0m` — the same collision class as `"1 hidden"` matching `"11
	# hidden"`.
	check!("...with its duration cell blank rather than a fabricated 0m", !(Str.contains(dur_h, "│ 0m")))?
	_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id IN (264,265); DELETE FROM activity_metrics WHERE activity_id IN (264,265); DELETE FROM activities WHERE id IN (264,265);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (251,252,253); DELETE FROM activities WHERE id IN (251,252,253);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (217,218); DELETE FROM activities WHERE id IN (217,218);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("anchor_scored false when the anchor drops out", strjq!(ctx, ["progress", "2025-04-01"], ".data.anchor_scored") == "false")?
	check!("anchor_scored true when the anchor survives", strjq!(ctx, ["progress", "2025-04-20"], ".data.anchor_scored") == "true")?
	check!("a scorable anchor stays silent", !(Str.contains(stride_human!(ctx.bin, ctx.home, ["progress", "2025-04-20"]), "is shown below WITHOUT a score")))?

	# ...and one surviving group must not mask another that lost its anchor. Same date, a
	# SECOND workout that scores fine: asking whether ANY group still holds the date said
	# "all good" while the first group's anchor was missing from its own table.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (217,'Second Probe Ride','Ride','2025-04-01T18:00:00Z',3600,20000,145);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (218,'Second Probe Ride','Ride','2025-04-25T18:00:00Z',3600,20000,150);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	both_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-04-01"])
	check!("a scorable group does not mask an unscorable anchor", Str.contains(both_h, "is shown below WITHOUT a score"))?
	check!("the scorable group still renders", Str.contains(both_h, "Second Probe Ride"))?
	check!("anchor_scored false while any group lost its anchor", strjq!(ctx, ["progress", "2025-04-01"], ".data.anchor_scored") == "false")?
	# ...and a twin on the SAME date must not cover for the anchor. anchor_filter takes the
	# FIRST row on the date, so an unscorable anchor with a scorable same-day sibling was
	# still "present by date" — the check has to ask whether the anchor ROW itself scores.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (219,'Twin Probe Ride','Ride','2025-05-01T08:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (220,'Twin Probe Ride','Ride','2025-05-01T18:00:00Z',3600,20000,145);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (221,'Twin Probe Ride','Ride','2025-05-20T08:00:00Z',3600,20000,150);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	twin_h = stride_human!(ctx.bin, ctx.home, ["progress", "2025-05-01"])
	check!("a same-day twin does not cover for a dropped anchor", Str.contains(twin_h, "is shown below WITHOUT a score"))?
	check!("anchor_scored false when the anchor row itself cannot score", strjq!(ctx, ["progress", "2025-05-01"], ".data.anchor_scored") == "false")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (219,220,221);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (219,220,221);")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (217,218);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (217,218);")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (215,216);")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (215,216);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── structure-first progress grouping ─────────────────────────────────────────
# The two failure directions from the issue, reproduced in one fixture. NARROW: the same
# 3×3min power workout ridden under three DIFFERENT class names — name grouping shows a
# group of one, structure grouping must find all three. BROAD: a session SHARING the
# anchor's name but with no detected structure must not ride along in the structure
# trend, and the claimed name group must be dropped rather than duplicating it. A
# steady pair with its own name on the same anchor date proves the name fallback
# survives beside a structure group.
b_progress_structure! : Ctx => Try({}, _)
b_progress_structure! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (971,'Interval Alpha','Ride','2025-07-15T10:00:00Z',1500,15000,150),(972,'Interval Beta','Ride','2025-07-08T10:00:00Z',1500,15000,152),(973,'Interval Gamma','Ride','2025-07-01T10:00:00Z',1500,15000,155);")
	seed_interval_stream!(ctx.db, 971)
	seed_interval_stream!(ctx.db, 972)
	seed_interval_stream!(ctx.db, 973)
	# same NAME as the anchor, steady stream — the broad-name trap: it must not join the
	# structure trend, and its name group is claimed by the shaped anchor
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (974,'Interval Alpha','Ride','2025-07-10T10:00:00Z',3600,20000,150);")
	seed_power_stream!(ctx.db, 974, 3600, 200)
	# an unshaped pair on the anchor date under its own name — the fallback must
	# produce a plain name group NEXT TO the structure group
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (975,'Steady Solo','Ride','2025-07-15T17:00:00Z',3600,20000,148),(976,'Steady Solo','Ride','2025-07-05T10:00:00Z',3600,20000,151);")
	seed_power_stream!(ctx.db, 975, 3600, 190)
	seed_power_stream!(ctx.db, 976, 3600, 185)
	# a CP fit needs bests that fall with duration, which steady streams never
	# give: a ramp ride (five minutes at 320 W, then 200 W) on the 10th gives the
	# family best_300 320, best_600 260 and best_20min 230, so every ride dated
	# after it in the 90-day window fits a critical power. Against that fit the
	# tank model does not run on an estimated-watts stream: 1041 reads
	# not known while the measured 975 beside it is, so a missing fit cannot
	# pass the first half. Both the ramp and 1041 leave before the progress
	# checks below, and the rescore puts 975 and 976 back on their own FTP
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (1042,'Ramp','Ride','2025-07-10T06:00:00Z',3600,20000,150);")
	seed_ramp_stream!(ctx.db, 1042, 3600, 320, 300, 200)
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,device_watts) VALUES (1041,'Estimated Steady','Ride','2025-07-16T10:00:00Z',3600,20000,150,0);")
	seed_power_stream!(ctx.db, 1041, 3600, 200)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	wb1041 = strjq!(ctx, ["activity", "1041"], ".data.w_prime_balance | (.known | tostring) + \"/\" + (.cp_used | round | tostring)")
	wb975 = strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | (.known | tostring) + \"/\" + (.cp_used | round | tostring)")
	check!("no W-prime balance is known for an estimated-watts ride, where the measured ride beside it has one against the same fit (${wb1041} vs ${wb975})", Str.starts_with(wb1041, "false/") and wb1041 != "false/0" and Str.starts_with(wb975, "true/") and wb975 != "true/0")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (1041, 1042); DELETE FROM activity_metrics WHERE activity_id IN (1041, 1042); DELETE FROM streams WHERE activity_id IN (1041, 1042); DELETE FROM activity_segments WHERE activity_id IN (1041, 1042);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("the anchor day yields exactly one structure group", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"structure\")] | length") == "1")?
	check!("...holding all three same-shape sessions across three names", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"structure\")][0].sessions | length") == "3")?
	check!("...its label states the shape, not a class name", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"structure\")][0].name | startswith(\"3×[\")") == "true")?
	check!("...and the differently-named mates are really in it", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"structure\")][0].sessions | map(.date) | join(\",\")") == "2025-07-01,2025-07-08,2025-07-15")?
	# the same-name steady ride (974) matched by NAME but not by shape: absent from the
	# structure trend, and the "Interval Alpha" name group is claimed, not duplicated
	check!("a same-name session without the shape stays out of the structure trend", !(Str.contains(strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"structure\")][0].sessions | map(.date) | join(\",\")"), "2025-07-10")))?
	check!("...and the claimed name group is dropped rather than shown twice", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.name == \"Interval Alpha\")] | length") == "0")?
	check!("an unshaped session on the same day still name-groups beside it", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[] | select(.grouped_by == \"name\" and .name == \"Steady Solo\")][0].sessions | length") == "2")?
	check!("...and the payload discriminates the two keys", strjq!(ctx, ["progress", "2025-07-15"], "[.data.groups[].grouped_by] | sort | unique | join(\",\")") == "name,structure")?
	# ...and a payload CARRYING a structure group conforms to the schema — the other
	# progress conformance check runs after its fixture's segments are deleted, so it
	# only ever validates a name-grouped payload and the "structure" enum value passes
	# through no validator without this
	check!("a structure-grouped payload conforms to the progress schema", validate_schema!(ctx, "progress 2025-07-15", "progress") == "")?
	# ── the two ways a shaped anchor must NOT claim (both measured) ──────────────
	# A structure group that will DIE in scoring must not take its name group with it:
	# 981/982 are the same 4-rep shape under two names — a rep count NOTHING else in
	# this block carries, so the group's only members are these two — with no HR and no
	# rating (every lens refuses); 983 shares the anchor's name with HR. Pre-fix this date answered
	# unscorable over a db holding a scoreable name trend.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (981,'Claim Probe','Ride','2025-07-25T10:00:00Z',1500,15000),(982,'Claim Other','Ride','2025-07-18T10:00:00Z',1500,15000),(983,'Claim Probe','Ride','2025-07-20T10:00:00Z',3600,20000);")
	_ = sql!(ctx.db, "UPDATE activities SET avg_hr = 150 WHERE id = 983;")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (981,0,'work',0,180,250,'power'),(981,1,'recovery',180,120,100,'power'),(981,2,'work',300,180,250,'power'),(981,3,'recovery',480,120,100,'power'),(981,4,'work',600,180,250,'power'),(981,5,'recovery',780,120,100,'power'),(981,6,'work',900,180,250,'power'),(982,0,'work',0,180,250,'power'),(982,1,'recovery',180,120,100,'power'),(982,2,'work',300,180,250,'power'),(982,3,'recovery',480,120,100,'power'),(982,4,'work',600,180,250,'power'),(982,5,'recovery',780,120,100,'power'),(982,6,'work',900,180,250,'power');")
	check!("a structure group that dies in scoring leaves the name trend standing", strjq!(ctx, ["progress", "2025-07-25"], "[.data.groups[] | select(.name == \"Claim Probe\")] | length") == "1")?
	check!("...and the dead group is still counted against anchor_scored", strjq!(ctx, ["progress", "2025-07-25"], ".data.anchor_scored") == "false")?
	# An IRREGULAR anchor (work reps spread past reps' 1.6× uniformity bound) gets no
	# structure group at all — with rep count fixed, a mean band is just a total-work-
	# time band, and reps refuses the same anchor as irregular_anchor. Name fallback.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (985,'Ragged','Ride','2025-07-28T10:00:00Z',3600,20000,150),(986,'Ragged','Ride','2025-07-21T10:00:00Z',3600,20000,148);")
	_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (985,0,'work',0,60,250,'power'),(985,1,'recovery',60,120,100,'power'),(985,2,'work',180,600,240,'power'),(985,3,'recovery',780,120,100,'power'),(985,4,'work',900,1200,230,'power');")
	check!("an anchor reps would refuse as irregular gets no structure group", strjq!(ctx, ["progress", "2025-07-28"], "[.data.groups[] | select(.grouped_by == \"structure\")] | length") == "0")?
	check!("...and falls back to the name trend instead of refusing", strjq!(ctx, ["progress", "2025-07-28"], "[.data.groups[] | select(.grouped_by == \"name\" and .name == \"Ragged\")][0].sessions | length") == "2")?
	_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (981,982,985); DELETE FROM activity_metrics WHERE activity_id IN (981,982,983,985,986); DELETE FROM activities WHERE id IN (981,982,983,985,986);")
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (971,972,973,974,975,976); DELETE FROM activity_segments WHERE activity_id IN (971,972,973,974,975,976); DELETE FROM activity_metrics WHERE activity_id IN (971,972,973,974,975,976); DELETE FROM activities WHERE id IN (971,972,973,974,975,976);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	Ok({})
}

# ── import: Strava account export ────────────────────────────────────
validate_schema! : Ctx, Str, Str => Str
validate_schema! = |ctx, cmd, schema| Str.trim(sh!("out=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${cmd} 2>/dev/null); if [ -z \"$out\" ]; then echo \"no output from '${cmd}' — nothing was validated\"; else printf '%s' \"$out\" | jq '.data' 2>&1 | jq -r --slurpfile schema schemas/v3/${schema}.json -f tools/validate.jq 2>&1; fi"))

# ── time to exhaustion for every family: the power form's sport word, and the
# pace form against critical speed. Each family gets bests no other fixture
# session reaches, dated inside the 90-day window and before today, so each
# fit below is exactly the one its own rows define:
#   Ride     2200/2100/2050 W at 5/10/20 min: CP 2000 W, W' 60 kJ, on the line
#   Rowing   240/220/215 W: CP 205 W, W' 10285.7 J, OFF the line, so the 20-min
#            best outlasts the prediction at 215 W and refutes the fit
#   Kayaking 180/165/157.5 W: CP 150 W, W' 9 kJ, on the line, a sport outside
#            every family, stored in Strava's case
#   Run      4.8/4.4/4.2 m/s: CS 4.0 m/s, D' 240 m, on the line
# The rowing row is spelled VirtualRow, so naming the family by a word, by its
# head and by that member spelling all have to land on the same fit.
b_tte_families! : Ctx => Try({}, _)
b_tte_families! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9741,'TTE Ride','Ride','${ctx.d1}T06:00:00Z',3600,30000),(9742,'TTE Row','VirtualRow','${ctx.d1}T07:00:00Z',3600,12000),(9743,'TTE Run','Run','${ctx.d1}T08:00:00Z',3600,12000),(9744,'TTE Kayak','Kayaking','${ctx.d1}T09:00:00Z',3600,8000);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_w,best_600s_w,best_20min_w) VALUES (9741,100.0,1,2200.0,2100.0,2050.0),(9742,80.0,1,240.0,220.0,215.0),(9744,50.0,1,180.0,165.0,157.5);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed) VALUES (9743,60.0,1,4.8,4.4,4.2);")
	fit_of = "[.data.sport_family, (.data.cp | round), (.data.w_prime | round), .data.fit_points] | map(tostring) | join(\",\")"
	# the power form, ride family by default and by name
	check!("tte with no sport fits the ride family", strjq!(ctx, ["tte", "2150"], fit_of) == "Ride,2000,60000,3")?
	check!("...and 2150 W against it lasts 60000/150 = 400 s, in the model's band", strjq!(ctx, ["tte", "2150"], "[(.data.seconds | round), .data.status, .data.known] | map(tostring) | join(\",\")") == "400,in_model,true")?
	check!("...with the 5-minute 2200 W best as the longest held at or above it, which the prediction outlasts", strjq!(ctx, ["tte", "2150"], "[.data.demonstrated_s, .data.demonstrated_w, .data.demonstrated_known, .data.contradicts_model] | map(tostring) | join(\",\")") == "300,2200,true,false")?
	check!("naming the ride family answers exactly what the default does", strjq!(ctx, ["tte", "2150", "bike"], ".data") == strjq!(ctx, ["tte", "2150"], ".data") and strjq!(ctx, ["tte", "2150", "Ride"], ".data") == strjq!(ctx, ["tte", "2150"], ".data"))?
	check!("tte with no sport conforms to its schema", validate_schema!(ctx, "tte 2150", "tte") == "")?
	# the power form on the rowing family, from its own bests only
	check!("a rowing word fits the rowing family alone", strjq!(ctx, ["tte", "230", "rowing"], fit_of) == "Rowing,205,10286,3")?
	check!("...and the family's head and a member spelling name the same fit", strjq!(ctx, ["tte", "230", "Rowing"], ".data") == strjq!(ctx, ["tte", "230", "rowing"], ".data") and strjq!(ctx, ["tte", "230", "virtualrow"], ".data") == strjq!(ctx, ["tte", "230", "row"], ".data") and strjq!(ctx, ["tte", "230", "row"], ".data") == strjq!(ctx, ["tte", "230", "rowing"], ".data"))?
	check!("...230 W lasts 10285.7/25 = 411 s, against the row's own 240 W 5-minute best", strjq!(ctx, ["tte", "230", "row"], "[(.data.seconds | round), .data.status, .data.demonstrated_s, .data.demonstrated_w, .data.contradicts_model] | map(tostring) | join(\",\")") == "411,in_model,300,240,false")?
	check!("...and at 215 W the row's 20-minute best outlasts the 1029 s prediction, so the fit is refuted", strjq!(ctx, ["tte", "215", "rowing"], "[(.data.seconds | round), .data.demonstrated_s, .data.demonstrated_w, .data.contradicts_model] | map(tostring) | join(\",\")") == "1029,1200,215,true")?
	check!("...which the human screen says beside the number, for the family it fit", Str.contains(stride_human!(ctx.bin, ctx.home, ["tte", "215", "rowing"]), "(Rowing fit") and Str.contains(stride_human!(ctx.bin, ctx.home, ["tte", "215", "rowing"]), "on record: 215W for 20:00 in this window — LONGER than the model predicts"))?
	check!("the rowing answer conforms to the tte schema", validate_schema!(ctx, "tte 215 rowing", "tte") == "")?
	# a family with no power bests refuses by name rather than borrowing the ride fit
	swim_cp = stride!(ctx.bin, ctx.home, ["tte", "300", "swim"])
	check!("a family with no CP fit is refused with no_cp_fit, naming that family", Str.contains(swim_cp, "\"no_cp_fit\"") and Str.contains(swim_cp, "for the Swim family") and stride_status!(ctx.bin, ctx.home, ["tte", "300", "swim"]) == 1)?
	# a sport outside every family matches its stored spelling in any case,
	# as power-curve's sport filter does
	check!("a sport outside every family fits its own sessions, typed in Strava's case or lower case", strjq!(ctx, ["tte", "160", "kayaking"], fit_of) == "Kayaking,150,9000,3" and strjq!(ctx, ["tte", "160", "Kayaking"], fit_of) == "Kayaking,150,9000,3" and strjq!(ctx, ["tte", "160", "KAYAKING"], fit_of) == "Kayaking,150,9000,3")?
	check!("...and 160 W lasts 9000/10 = 900 s against it", strjq!(ctx, ["tte", "160", "kayaking"], "[(.data.seconds | round), .data.status] | map(tostring) | join(\",\")") == "900,in_model")?
	# a word no stored family carries is refused as that, not as a fit that failed
	bogus = stride!(ctx.bin, ctx.home, ["tte", "300", "bogus"])
	check!("a word naming no stored family is refused with no_cp_fit saying nothing is on record under it", Str.contains(bogus, "\"no_cp_fit\"") and Str.contains(bogus, "no session on record belongs to a family named 'bogus'"))?
	# the pace form, on one exact sport's critical speed
	pace_of! = |args| strjq!(ctx, args, "[(.data.cs * 1000 | round), (.data.d_prime | round), (.data.cs_pace_s | round), (.data.seconds | round), .data.status, .data.known, .data.sport, .data.pace_unit] | map(tostring) | join(\",\")")
	check!("tte pace fits the run's CS 4.0 m/s and D' 240 m, and 3:45/km lasts 240/0.444 = 540 s", pace_of!(["tte", "pace", "3:45/km", "Run"]) == "4000,240,250,540,in_model,true,Run,/km")?
	check!("...the CS it spends is the one pace-curve prints for the sport over the same 90 days", strjq!(ctx, ["tte", "pace", "3:45/km", "Run"], ".data | [.cs, .d_prime, .fit_r2, .fit_points]") == strjq!(ctx, ["pace-curve", "90", "Run"], ".data | [.cs, .d_prime, .fit_r2, .fit_points]"))?
	check!("...with the 5-minute 4.8 m/s best as the longest at or faster than the pace", strjq!(ctx, ["tte", "pace", "3:45/km", "Run"], "[.data.demonstrated_s, .data.demonstrated_speed, .data.demonstrated_known, .data.contradicts_model] | map(tostring) | join(\",\")") == "300,4.8,true,false")?
	check!("4:00/km lasts 1440 s, labelled outside the band, and the sport matches regardless of case", pace_of!(["tte", "pace", "4:00/km", "run"]) == "4000,240,250,1440,outside_model,true,run,/km")?
	check!("5:00/km is slower than CS: no limit, the arithmetic flagged as not run", pace_of!(["tte", "pace", "5:00/km", "Run"]) == "4000,240,250,0,below_cs,false,Run,/km")?
	check!("a mile pace is read in miles, and CS comes back in the caller's unit", strjq!(ctx, ["tte", "pace", "6:00/mi", "Run"], "[(.data.pace_s | round), (.data.speed * 1000 | round), (.data.cs_pace_s | round)] | map(tostring) | join(\",\")") == "360,4470,402")?
	check!("the pace answer conforms to its schema, in and below the band", validate_schema!(ctx, "tte pace 3:45/km Run", "tte_pace") == "" and validate_schema!(ctx, "tte pace 5:00/km Run", "tte_pace") == "")?
	check!("...and the human screen reads every pace in the caller's unit", Str.contains(stride_human!(ctx.bin, ctx.home, ["tte", "pace", "3:45/km", "Run"]), "at 3:45/km against your critical speed (CS) 4:10/km (Run fit, D′ 240 m from 3 of the 5/10/20-min speed bests over 90d"))?
	swim_cs = stride!(ctx.bin, ctx.home, ["tte", "pace", "1:40/100m", "Swim"])
	check!("a sport with no CS fit is refused with no_cs_fit, naming that sport", Str.contains(swim_cs, "\"no_cs_fit\"") and Str.contains(swim_cs, "for Swim") and stride_status!(ctx.bin, ctx.home, ["tte", "pace", "1:40/100m", "Swim"]) == 1)?
	check!("...and the pace fit does not pool a family: TrailRun has no speed bests of its own", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "pace", "3:45/km", "TrailRun"]), "\"no_cs_fit\""))?
	check!("a pace without a unit is refused with bad_pace", Str.contains(stride!(ctx.bin, ctx.home, ["tte", "pace", "3:45", "Run"]), "\"bad_pace\"") and stride_status!(ctx.bin, ctx.home, ["tte", "pace", "3:45", "Run"]) == 1)?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (9741, 9742, 9743, 9744); DELETE FROM activities WHERE id IN (9741, 9742, 9743, 9744);")
	check!("...and the scenario leaves no tte fixture behind", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities WHERE id IN (9741, 9742, 9743, 9744);")) == "0" and Str.contains(stride!(ctx.bin, ctx.home, ["tte", "230", "rowing"]), "\"no_cp_fit\""))?
	Ok({})
}

b_import! : Ctx => Try({}, _)
b_import! = |ctx| {
	expdir = Str.trim(sh!("mktemp -d"))
	_ = write_csv!(expdir)
	imp = stride!(ctx.bin, ctx.home, ["import", expdir])
	check!("import 2 + skip 12", Str.contains(imp, "\"imported\":2") and Str.contains(imp, "\"skipped\":12"))?
	check!("a poison row skips rather than crashing the whole import", Str.contains(imp, "\"imported\":"))?
	check!("an exponent id is skipped, not upserted over id 700", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities WHERE id IN (700, 7);")) == "0")?
	# scoped to the IMPORT fixture (ids 9000+): activity 103 carries a deliberately
	# malformed date for the bad-date path. GLOB the WHOLE column, not
	# substr(...,1,10): the substring form truncated "2025-07-100T…" to a valid
	# shape and matched — green on the exact poison it was written to catch.
	# Defence in depth on STORED shape. What pins each component parse is the row
	# COUNT above (widen one and the poison row imports instead of skipping);
	# this check guards the older failure — a component interpolated verbatim into
	# start_local — since widened parses now yield VALID-but-wrong times through
	# pad2. Shape plus a julianday round trip, because the GLOB alone passes
	# Feb 30: SQLite normalises an impossible date, so the round-trip differs.
	check!("no imported date is stored non-canonical", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities WHERE id >= 9000 AND (start_local NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z' OR strftime('%Y-%m-%dT%H:%M:%SZ', julianday(start_local)) IS NOT start_local);")) == "0")?
	check!("import conforms to its schema", validate_schema!(ctx, "import ${expdir}", "import") == "")?
	row9001 = Str.trim(sql!(ctx.db, "SELECT name || '|' || sport_type || '|' || start_local || '|' || moving_time || '|' || CAST(distance AS INT) || '|' || weighted_avg_watts FROM activities WHERE id=9001;"))
	check!("imported 9001 row exact", row9001 == "Morning ride, easy one|Ride|2025-07-01T06:30:00Z|3600|20100|190.0")?
	check!("HR-only 9002 keeps avg_hr", Str.trim(sql!(ctx.db, "SELECT avg_hr FROM activities WHERE id=9002;")) == "145.0")?
	check!("analyze after import", Str.contains(stride!(ctx.bin, ctx.home, ["analyze"]), "\"computed\":"))?
	tss9001 = Str.trim(sql!(ctx.db, "SELECT ROUND(tss) FROM activity_metrics WHERE activity_id=9001;"))
	check!("imported power ride gets TSS", tss9001 != "" and tss9001 != "0.0")?
	# invalidation must fire on a REAL change, not on every re-write. `sync` re-lists
	# a rolling 30-day window every run, so invalidating on re-list deleted a month of
	# metrics per sync and left reports under-reporting load until the next analyze.
	# `import` shares upsert_activity!, so it exercises the same mechanism without network.
	before = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id IN (9001,9002);"))
	_ = stride!(ctx.bin, ctx.home, ["import", expdir])
	check!("re-import idempotent (2 rows)", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activities WHERE id IN (9001, 9002);")) == "2")?
	after = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id IN (9001,9002);"))
	# `before == "2"` matters as much as the equality: if both were 0 this would pass while
	# proving nothing
	check!("a no-op re-import keeps the computed metrics", before == "2" and after == "2")?
	# ...and the other half: a GENUINE change must still be rescored, or the no-op
	# check above could be satisfied by never invalidating anything. Staleness
	# lives in analyze (input comparison), so the row is rescored on the next
	# analyze, not deleted on write. The edit is +7s duration and -1m distance ON
	# PURPOSE: a hash-based signature cancelled exactly on that pair.
	# sed rather than a second CSV helper (another top-level function segfaults
	# the compiler; this file sits near the limit). `sed -i.bak … && rm` rather
	# than `sed -i ''`: the empty-argument form is BSD-only, and CI runs macOS,
	# which is exactly how a GNU break would go unnoticed.
	_ = sh!("sed -i.bak '/^9001,/ s/,55,3600,20100\\.0,/,55,3607,20099.0,/' '${expdir}/activities.csv' && rm -f '${expdir}/activities.csv.bak'")
	_ = stride!(ctx.bin, ctx.home, ["import", expdir])
	check!("an edited row keeps its metrics row until analyze runs", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id=9001;")) == "1")?
	check!("analyze rescores the edited row", strjq!(ctx, ["analyze"], ".data.computed") != "0")?
	check!("and the stored duration now matches the edit", Str.trim(sql!(ctx.db, "SELECT mt_used FROM activity_metrics WHERE activity_id=9001;")) == "3607")?
	check!("and it settles instead of rescoring forever", strjq!(ctx, ["analyze"], ".data.computed") == "0")?
	_ = sh!("cd '${expdir}' && zip -q export.zip activities.csv 2>/dev/null")
	check!("import from zip", Str.contains(stride!(ctx.bin, ctx.home, ["import", "${expdir}/export.zip"]), "\"imported\":2"))?
	check!("missing export explains itself", Str.contains(stride_human!(ctx.bin, ctx.home, ["import", "/nonexistent-dir-xyz"]), "no activities.csv"))?
	_ = sh!("rm -rf '${expdir}'")
	Ok({})
}

# ── strength import: Strava's structured strength log, via the connector ──
# The fixture is the connector's own JSON: one workout with nine sets, and one
# with none. Its two activity ids are seeded here as strength sessions; a third
# session (9713) carries only a Peloton paste. 20590139628 carries the SAME
# paste as a description, so its rows say which source the rebuild read: a
# description that parses for 9713 and does not reach 20590139628 is the
# log winning, not the paste failing.
b_strength_import! : Ctx => Try({}, _)
b_strength_import! = |ctx| {
	fx = "tests/fixtures/strava-strength-log.json"
	paste = "Block 1\nDumbbell Crush Press\n3 × 8 • 30 lbs/side"
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (20590139628, 'connector lift', 'WeightTraining', '2018-06-04T07:00:00Z', 3600, 0), (20575593919, 'connector empty lift', 'WeightTraining', '2018-06-02T07:00:00Z', 3600, 0), (9713, 'pasted lift', 'WeightTraining', '2018-06-06T07:00:00Z', 3600, 0), (9714, 'unpasted lift', 'WeightTraining', '2018-06-08T07:00:00Z', 3600, 0), (9715, 'partly logged lift', 'WeightTraining', '2018-06-10T07:00:00Z', 3600, 0), (9716, 'unreadable lift', 'WeightTraining', '2018-06-12T07:00:00Z', 3600, 0), (9718, 'not a lift', 'Ride', '2018-06-14T07:00:00Z', 3600, 20000), (9719, 'twice-sent lift', 'WeightTraining', '2018-06-16T07:00:00Z', 3600, 0), (9721, 'push day', 'WeightTraining', '2018-07-01T07:00:00Z', 3600, 0), (9722, 'push day again', 'WeightTraining', '2018-07-04T07:00:00Z', 3600, 0), (9723, 'empty then logged', 'WeightTraining', '2018-07-06T07:00:00Z', 3600, 0), (9724, 'logged then empty', 'WeightTraining', '2018-07-08T07:00:00Z', 3600, 0), (9725, 'hold day', 'WeightTraining', '2018-07-10T07:00:00Z', 3600, 0), (9726, 'longer hold day', 'WeightTraining', '2018-07-12T07:00:00Z', 3600, 0); INSERT OR REPLACE INTO strength_notes (activity_id, description) VALUES (20590139628, '${paste}'), (9713, '${paste}'), (9718, '${paste}');")
	check!("strength import stores the workout with sets and skips the empty one", strjq!(ctx, ["strength", "import", fx], ".data | tojson") == "{\"imported\":[{\"activity_id\":20590139628,\"dropped\":[],\"rows\":3,\"sets\":9,\"zeroed\":[{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":4},{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":5},{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":6}]}],\"skipped\":[{\"activity_id\":\"20575593919\",\"dropped\":[],\"reason\":\"no_sets\"}]}")?
	check!("...as the folded rows, each naming strava as its source", Str.trim(sql!(ctx.db, "SELECT group_concat(ordinal || ':' || exercise || ':' || sets || 'x' || reps || '@' || weight_kg || ':' || source, '|') FROM (SELECT * FROM strength_sets WHERE activity_id = 20590139628 ORDER BY ordinal);")) == "0:Neutral Grip Dumbbell Bench Press:3x8@13.6:strava|1:Push Up:3x8@0.0:strava|2:Lateral Raise:3x12@5.9:strava")?
	check!("...while the same paste still parses where no log exists, so the log won rather than the paste failing", Str.trim(sql!(ctx.db, "SELECT COUNT(*) || ':' || MIN(source) FROM strength_sets WHERE activity_id = 9713;")) == "1:peloton")?
	check!("the stored payload is the one workout object, its activity id included", Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT payload FROM strength_logs WHERE activity_id = 20590139628;\" | jq -r '.activity_id + \":\" + (.exercise_sets | length | tostring)'")) == "20590139628:9")?
	# bodyweight is zeroed in the derived rows only: the log keeps what Strava
	# recorded, so the rule can change without a re-import
	check!("...keeping the Push Up's recorded weight that the set rows count as 0 kg", Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT payload FROM strength_logs WHERE activity_id = 20590139628;\" | jq -r '[.exercise_sets[] | select(.exercise_name == \"Push Up\") | .weight.value] | unique | join(\",\")'")) == "79.4 kg")?
	check!("...stamped with a UTC import time, and nothing stored for the skipped workout", Str.trim(sql!(ctx.db, "SELECT COUNT(*) || ':' || SUM(imported_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z') FROM strength_logs WHERE activity_id IN (20590139628, 20575593919);")) == "1:1")?
	check!("strength import conforms to its schema", validate_schema!(ctx, "strength import ${fx}", "strength-import") == "")?
	check!("...and the human line names each workout's outcome", Str.trim(stride_human!(ctx.bin, ctx.home, ["strength", "import", fx])) == "imported 20590139628: 3 rows, 9 sets\n  counted at 0 kg as bodyweight: Push Up, 3 sets (recorded 79.4 kg)\nskipped 20575593919: no_sets")?
	# a lone workout object on stdin, same activity, different sets: the log
	# and the rows are replaced, not appended to
	reimport = "{\"activity_id\":\"20590139628\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"22 lb\"},\"reps\":{\"value\":\"10\"}},{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"22 lb\"},\"reps\":{\"value\":\"10\"}}]}"
	check!("a lone workout on stdin re-imports", Str.trim(sh!("printf '%s' '${reimport}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data.imported'")) == "[{\"activity_id\":20590139628,\"dropped\":[],\"rows\":1,\"sets\":2,\"zeroed\":[]}]")?
	check!("...replacing the activity's log and its rows", Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM strength_logs WHERE activity_id = 20590139628) || ':' || group_concat(exercise || ':' || sets || 'x' || reps || '@' || CAST(ROUND(weight_kg * 1000) AS INTEGER), '|') FROM strength_sets WHERE activity_id = 20590139628;")) == "1:Curl:2x10@9979")?
	unplaceable = "[{\"activity_id\":\"99999999999\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"lift-7\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"exercise_sets\":[]}]"
	check!("an unknown activity, a non-numeric id and a missing one are skipped with their reasons", Str.trim(sh!("printf '%s' '${unplaceable}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[],\"skipped\":[{\"activity_id\":\"99999999999\",\"dropped\":[],\"reason\":\"unknown_activity\"},{\"activity_id\":\"lift-7\",\"dropped\":[],\"reason\":\"bad_activity_id\"},{\"activity_id\":\"\",\"dropped\":[],\"reason\":\"bad_activity_id\"}]}")?
	check!("...storing nothing for them", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM strength_logs WHERE activity_id = 99999999999;")) == "0")?
	# bodyweight progression: two Push Up sessions at the log's 79.4 kg, the
	# second with more reps. Both store 0 kg, so only reps can show the gain.
	pu = |aid, reps| "{\"activity_id\":\"${aid}\",\"exercise_sets\":[{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}},{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}},{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}}]}"
	_ = sh!("printf '%s' '[${pu("9721", "8")},${pu("9722", "12")}]' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	check!("a bodyweight exercise progresses in reps: top set and total per day, its kg figures 0", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Push Up\")] | tojson") == "[{\"exercise\":\"Push Up\",\"measure\":\"reps\",\"points\":[{\"date\":\"2018-07-01\",\"e1rm_kg\":0,\"e1rm_known\":false,\"e1rm_reps\":0,\"kg_reps\":0,\"top_hold_s\":0,\"top_kg\":0,\"top_reps\":8,\"total_hold_s\":0,\"total_reps\":24},{\"date\":\"2018-07-04\",\"e1rm_kg\":0,\"e1rm_known\":false,\"e1rm_reps\":0,\"kg_reps\":0,\"top_hold_s\":0,\"top_kg\":0,\"top_reps\":12,\"total_hold_s\":0,\"total_reps\":36}]}]")?
	check!("...while a weighted exercise keeps its kg measure", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .measure] | unique | join(\",\")") == "kg")?
	# 22 lb is 9.979 kg, and Epley at 10 reps adds a third: 13.305 kg
	check!("...and carries an Epley one-rep max from its best set, with that set's reps", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .points[] | [.date, .e1rm_known, (.e1rm_kg * 1000 | round), .e1rm_reps]] | tojson") == "[[\"2018-06-04\",true,13305,10]]")?
	check!("...and the human table shows the bodyweight top set as reps", Str.contains(stride_human!(ctx.bin, ctx.home, ["strength"]), "2018-07-01  8 reps") and Str.contains(stride_human!(ctx.bin, ctx.home, ["strength"]), "2018-07-04  12 reps"))?
	# holds: three one-minute Curl holds at 9.1 kg, logged with a duration and
	# no reps, beside rep-counted Curls in the same workout. The holds fold into
	# one row at 0 reps with their seconds, add no tonnage, and report as their
	# own entry measured in time, apart from the Curls lifted for reps.
	ch = "{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"9.1 kg\",\"unit\":\"Volume\"},\"duration\":{\"value\":\"1m 0s\",\"unit\":\"Time\"}}"
	cr = "{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"11.3 kg\",\"unit\":\"Volume\"},\"reps\":{\"value\":\"12\",\"unit\":\"Steps\"}}"
	holds = "{\"activity_id\":\"9725\",\"exercise_sets\":[${ch},${ch},${ch},${cr}]}"
	check!("a duration-only set imports as a hold, not a dropped set", Str.trim(sh!("printf '%s' '${holds}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data.imported'")) == "[{\"activity_id\":9725,\"dropped\":[],\"rows\":2,\"sets\":4,\"zeroed\":[]}]")?
	check!("...folded into one row at 0 reps carrying its held seconds", Str.trim(sql!(ctx.db, "SELECT group_concat(exercise || ':' || sets || 'x' || reps || ':' || hold_s || 's@' || weight_kg, '|') FROM (SELECT * FROM strength_sets WHERE activity_id = 9725 ORDER BY ordinal);")) == "Curl:3x0:60s@9.1|Curl:1x12:0s@11.3")?
	check!("...adding no tonnage", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(SUM(sets * reps * weight_kg) * 10) AS INTEGER) FROM strength_sets WHERE activity_id = 9725;")) == "1356")?
	check!("...and reported as its own entry measured in time", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\" and .measure == \"hold\") | .points[] | select(.date == \"2018-07-10\") | [.top_hold_s, .total_hold_s, .top_reps, .total_reps, .kg_reps, (.top_kg * 10 | round)]] | tojson") == "[[60,180,0,0,0,91]]")?
	check!("...while the Curls lifted for reps keep their kg entry", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .measure] | join(\",\")") == "kg,hold")?
	# the day's only rep set ran to 12 reps, past the ceiling an estimate is
	# trusted to, and a hold has no rep count at all
	check!("a 12-rep day and a hold day carry no one-rep max, flagged rather than 0 as a reading", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .points[] | select(.date == \"2018-07-10\") | [.e1rm_known, .e1rm_kg, .e1rm_reps]] | tojson") == "[[false,0,0],[false,0,0]]")?
	check!("strength conforms to its schema with a hold in it", validate_schema!(ctx, "strength", "strength") == "")?
	# a second hold day, held longer, makes the hold a repeated exercise the
	# human table shows first and latest. A shorter, heavier hold beside the
	# longest one must not lend it its weight: the time and the weight shown
	# together come from one hold.
	_ = sh!("printf '%s' '{\"activity_id\":\"9726\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"9.1 kg\"},\"duration\":{\"value\":\"1m 15s\"}},{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"15 kg\"},\"duration\":{\"value\":\"20s\"}}]}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	check!("a hold day's top weight is its longest hold's, not a shorter heavier one's", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\" and .measure == \"hold\") | .points[] | select(.date == \"2018-07-12\") | [.top_hold_s, .total_hold_s, (.top_kg * 10 | round)]] | tojson") == "[[75,95,91]]")?
	# read in kilograms, whatever unit the stored weights would pick with
	# `units` unset: this check is about the hold row, not the unit rule
	units_before = Str.trim(sql!(ctx.db, "SELECT COALESCE((SELECT value FROM config WHERE key = 'units'), '');"))
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "units", "metric"])
	held = stride_human!(ctx.bin, ctx.home, ["strength"])
	_ = if (units_before == "") sql!(ctx.db, "DELETE FROM config WHERE key = 'units';") else stride!(ctx.bin, ctx.home, ["config", "set", "units", units_before])
	check!("...and the human table names the hold with its first and latest time", Str.contains(held, "Curl (hold)") and Str.contains(held, "2018-07-10  60 s @ 9.1 kg") and Str.contains(held, "2018-07-12  75 s @ 9.1 kg"))?
	# only a STORED workout claims its activity, in either order: an empty one
	# before a valid one claims nothing, and a stored one makes a later one a
	# duplicate
	claim = "[{\"activity_id\":\"9723\",\"exercise_sets\":[]},{\"activity_id\":\"9723\",\"exercise_sets\":[{\"exercise_name\":\"Row\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"9724\",\"exercise_sets\":[{\"exercise_name\":\"Row\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"9724\",\"exercise_sets\":[]}]"
	claimed = Str.trim(sh!("printf '%s' '${claim}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '[(.data.imported[] | \"\\(.activity_id):imported\"), (.data.skipped[] | \"\\(.activity_id):\\(.reason)\")]'"))
	check!("an empty workout before a valid one for the same activity claims nothing, so the valid one lands", Str.contains(claimed, "\"9723:imported\"") and Str.contains(claimed, "\"9723:no_sets\"") and !(Str.contains(claimed, "9723:duplicate_activity")))?
	check!("...and a stored workout makes a later one for its activity a duplicate", Str.contains(claimed, "\"9724:imported\"") and Str.contains(claimed, "\"9724:duplicate_activity\""))?
	# a log for an activity with no stored description at all: the rebuild reads
	# logs that have no strength_notes row beside them too
	_ = sh!("printf '%s' '{\"activity_id\":\"9714\",\"exercise_sets\":[{\"exercise_name\":\"Goblet Squat\",\"weight\":{\"value\":\"20 kg\"},\"reps\":{\"value\":\"12\"}}]}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	check!("a log with no description beside it still yields rows", Str.trim(sql!(ctx.db, "SELECT COUNT(*) || ':' || MIN(source) FROM strength_sets WHERE activity_id = 9714;")) == "1:strava")?
	check!("input that is not workout JSON is bad_json", Str.trim(sh!("printf 'Curl\\n3 x 12 • 15 lbs' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -r '.error.code'")) == "bad_json")?
	check!("a file that cannot be read is unreadable_file", strjq!(ctx, ["strength", "import", "${ctx.home}/no-such-log.json"], ".error.code") == "unreadable_file")?
	check!("no file argument is a usage error, not the strength report", strjq!(ctx, ["strength", "import"], ".error.code") == "usage")?
	check!("...and neither is a second one", strjq!(ctx, ["strength", "import", fx, fx], ".error.code") == "usage")?
	# a stored workout whose sets are partly unreadable: the kept set lands,
	# and each left-out set is NAMED with its position and reason
	partial = "{\"activity_id\":\"9715\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"20 kg\"},\"reps\":{\"value\":\"10\"}},{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"44 stone\"},\"reps\":{\"value\":\"10\"}},{\"exercise_name\":\"Plank\",\"duration\":{\"value\":\"60\",\"unit\":\"Seconds\"}}]}"
	check!("a workout with unreadable sets lands its readable one and names each set it left out", Str.trim(sh!("printf '%s' '${partial}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[{\"activity_id\":9715,\"dropped\":[{\"exercise\":\"Curl\",\"reason\":\"unknown_weight_unit\",\"set\":2},{\"exercise\":\"Plank\",\"reason\":\"bad_duration\",\"set\":3}],\"rows\":1,\"sets\":1,\"zeroed\":[]}],\"skipped\":[]}")?
	check!("...and the human answer says so too, in the singular where it is one", Str.trim(sh!("printf '%s' '${partial}' | HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' strength import -")) == "imported 9715: 1 row, 1 set\n  left out set 2 (Curl): unknown_weight_unit\n  left out set 3 (Plank): bad_duration")?
	# one batch holding every way a workout can fail beside one that lands: a
	# bare-number id with a null weight (lands), a non-object, a workout whose
	# every set is unreadable, a Ride, and a second workout for the first id
	mixed = "[{\"activity_id\":9719,\"exercise_sets\":[{\"exercise_name\":\"Deadlift\",\"weight\":null,\"reps\":{\"value\":\"5\"}}]},42,{\"activity_id\":\"9716\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"8-10\"}}]},{\"activity_id\":\"9718\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"9719\",\"exercise_sets\":[{\"exercise_name\":\"Squat\",\"reps\":{\"value\":\"5\"}}]}]"
	check!("one bad workout costs only itself: the good one lands and each other names its reason", Str.trim(sh!("printf '%s' '${mixed}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[{\"activity_id\":9719,\"dropped\":[],\"rows\":1,\"sets\":1,\"zeroed\":[]}],\"skipped\":[{\"activity_id\":\"\",\"dropped\":[],\"reason\":\"undecodable_workout\"},{\"activity_id\":\"9716\",\"dropped\":[{\"exercise\":\"Curl\",\"reason\":\"bad_reps\",\"set\":1}],\"reason\":\"no_usable_sets\"},{\"activity_id\":\"9718\",\"dropped\":[],\"reason\":\"not_strength\"},{\"activity_id\":\"9719\",\"dropped\":[],\"reason\":\"duplicate_activity\"}]}")?
	check!("...the first workout for an activity is the one kept, at 0 kg for its null weight", Str.trim(sql!(ctx.db, "SELECT group_concat(exercise || ':' || sets || 'x' || reps || '@' || weight_kg, '|') FROM strength_sets WHERE activity_id = 9719;")) == "Deadlift:1x5@0.0")?
	# 9718 also carries a parseable paste, so this holds only while the
	# rebuild reads strength-family activities alone
	check!("...and nothing is stored for the Ride, from its log or its pasted description", Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM strength_logs WHERE activity_id = 9718) + (SELECT COUNT(*) FROM strength_sets WHERE activity_id = 9718);")) == "0")?
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id IN (20590139628, 20575593919, 9713, 9714, 9715, 9716, 9718, 9719, 9721, 9722, 9723, 9724, 9725, 9726); DELETE FROM strength_logs WHERE activity_id IN (20590139628, 20575593919, 9714, 9715, 9716, 9718, 9719, 9721, 9722, 9723, 9724, 9725, 9726); DELETE FROM strength_notes WHERE activity_id IN (20590139628, 9713, 9718); DELETE FROM activities WHERE id IN (20590139628, 20575593919, 9713, 9714, 9715, 9716, 9718, 9719, 9721, 9722, 9723, 9724, 9725, 9726);")
	# a log and a description whose activity no longer exists: strength_sets
	# references activities, so the rebuild must not read them, or analyze
	# fails as a whole on the insert
	_ = sql!(ctx.db, "INSERT INTO strength_logs (activity_id, payload, imported_at) VALUES (9999917, '{\"activity_id\":\"9999917\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"3\"}}]}', '2026-01-01T00:00:00Z'); INSERT INTO strength_notes (activity_id, description) VALUES (9999918, '${paste}');")
	check!("an orphaned log or description does not fail analyze, and yields no rows", strjq!(ctx, ["analyze"], "(.data.computed | type) + \":\" + (.error.code // \"none\")") == "number:none" and Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM strength_sets WHERE activity_id IN (9999917, 9999918);")) == "0")?
	_ = sql!(ctx.db, "DELETE FROM strength_logs WHERE activity_id = 9999917; DELETE FROM strength_notes WHERE activity_id = 9999918;")
	# polarization leaves out lifting always and another strength-like type
	# when it has recorded sets, in every share reader, while zone time and
	# hard-day predicates keep every session. In today's window: 9730 a
	# Workout with sets, 9731 a Workout without, 9732 a WeightTraining
	# without, and 9733 a Ride.
	today = Str.trim(sql!(ctx.db, "SELECT today FROM series_clock;"))
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9730, 'logged workout', 'Workout', '${today}T12:00:00Z', 3600, 0), (9731, 'unlogged class', 'Workout', '${today}T13:00:00Z', 3600, 0), (9732, 'unlogged lift', 'WeightTraining', '${today}T14:00:00Z', 3600, 0), (9733, 'easy spin', 'Ride', '${today}T15:00:00Z', 3600, 20000); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9730, 0, 'Curl', 3, 8, 10.0, 'strava');")
	check!("a workout with sets and any lift are out of polarization, a workout without sets and a ride are in", Str.trim(sql!(ctx.db, "SELECT group_concat(activity_id || ':' || polarized, '|') FROM (SELECT activity_id, polarized FROM activity_intensity WHERE activity_id IN (9730, 9731, 9732, 9733) ORDER BY activity_id);")) == "9730:0|9731:1|9732:0|9733:1")?
	check!("...and nothing in the fixture is a hard session today yet", strjq!(ctx, ["summary"], ".data.last_hard_session_date") != today)?
	# the lift alone: an hour of easy time and ten hard minutes
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activity_metrics (activity_id, tss, z1_s, z2_s, z3_s, z4_s, z5_s) VALUES (9730, 10, 100000, 0, 0, 600, 0);")
	check!("the lift's zone time still reaches summary's zone mix", sfloat(strjq!(ctx, ["summary"], ".data.last_7d.z1_s")) >= 100000.0)?
	check!("...and its hard minutes still make today a hard day", strjq!(ctx, ["summary"], ".data.last_hard_session_date") == today)?
	# a moderate ride beside it: every share reader must read the ride alone
	# while the lift has sets, and the lift's easy time once it has none
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activity_metrics (activity_id, tss, z1_s, z2_s, z3_s, z4_s, z5_s) VALUES (9733, 20, 0, 0, 1000, 0, 0);")
	shares! = |_| [strjq!(ctx, ["summary"], ".data.last_7d.easy_pct"), strjq!(ctx, ["compare", "week"], ".data.current.easy_pct"), strjq!(ctx, ["season"], ".data.blocks | max_by(.end_date) | .easy_pct")]
	check!("summary's polarization_known is a boolean, true with a ride in the window", strjq!(ctx, ["summary"], ".data.last_7d.polarization_known | tostring") == "true")?
	with_sets = shares!({})
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id = 9730;")
	without_sets = shares!({})
	rose = |ix| sfloat(List.get(without_sets, ix).ok_or("")) > sfloat(List.get(with_sets, ix).ok_or(""))
	check!("summary's easy share counts the workout's easy time only once it has no sets", rose(0))?
	check!("...and so does compare's", rose(1))?
	check!("...and so does season's", rose(2))?
	# a window of lifting alone: a load day ahead of every fixture activity moves
	# the series clock there, so summary's 7-day window holds one lifted workout
	# and nothing polarized. The lift carries an HR stream, so the window has
	# intensity streams; deleting its sets afterwards must turn the flag true,
	# which ties the false value to this lift's sets and not to a missing row.
	_ = sql!(ctx.db, "INSERT INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('2099-06-15', 10.0, 1.0, 1.0, 0.0); INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9734, 'lone lift', 'Workout', '2099-06-15T12:00:00Z', 3600, 0); INSERT INTO activity_metrics (activity_id, tss, z1_s, z2_s, z3_s, z4_s, z5_s) VALUES (9734, 10, 3000, 0, 0, 0, 0); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9734, 0, 'Curl', 3, 8, 10.0, 'strava'); INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (9734, '{\"time\":{\"data\":[0,1]},\"heartrate\":{\"data\":[110,111]}}');")
	check!("...the lone lift's window has an intensity stream", strjq!(ctx, ["summary"], ".data.last_7d.intensity_streams") == "1")?
	lone = strjq!(ctx, ["summary"], ".data | \"\\(.last_7d.polarization_known)|\\(.last_7d.z1_s)|\\(.as_of)\"")
	check!("a window of lifting alone reports no polarization, not a 0% one", List.get(Str.split_on(lone, "|"), 0).ok_or("") == "false")?
	check!("...though the window holds exactly the lift's zone time, on the moved clock", List.get(Str.split_on(lone, "|"), 1).ok_or("") == "3000" and List.get(Str.split_on(lone, "|"), 2).ok_or("") == "2099-06-15")?
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id = 9734;")
	check!("...and the same window is polarized once the lift has no sets", strjq!(ctx, ["summary"], ".data.last_7d.polarization_known | tostring") == "true")?
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id = 9734; DELETE FROM streams WHERE activity_id = 9734; DELETE FROM activity_metrics WHERE activity_id = 9734; DELETE FROM activities WHERE id = 9734; DELETE FROM daily_load WHERE day = '2099-06-15';")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (9730, 9731, 9732, 9733); DELETE FROM activities WHERE id IN (9730, 9731, 9732, 9733);")
	# strength sessions still missing their sets, dated on the real clock because the
	# list is a window ending at the local today: a pasted lift (9781), a logged one
	# (9782), one with neither (9783), a family member under another sport type with
	# neither (9784), a ride (9785) and a lift older than the window (9786). Only the
	# ids in this range are read, since earlier fixtures may hold recent lifts too.
	day = |n| "strftime('%Y-%m-%dT07:00:00Z', 'now', '-${n} days')"
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9781, 'pasted recent lift', 'WeightTraining', ${day("3")}, 3600, 0), (9782, 'logged recent lift', 'WeightTraining', ${day("4")}, 3600, 0), (9783, 'bare recent lift', 'WeightTraining', ${day("1")}, 3600, 0), (9784, 'bare recent workout', 'Workout', ${day("2")}, 3600, 0), (9785, 'recent ride', 'Ride', ${day("5")}, 3600, 20000), (9786, 'old bare lift', 'WeightTraining', ${day("40")}, 3600, 0); INSERT OR REPLACE INTO strength_notes (activity_id, description) VALUES (9781, '${paste}');")
	curl_log = |aid| "{\"activity_id\":\"${aid}\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"10 kg\"},\"reps\":{\"value\":\"10\"}}]}"
	_ = sh!("printf '%s' '${curl_log("9782")}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	mine = "[.[] | select(. >= 9781 and . <= 9786)] | map(tostring) | join(\",\")"
	check!("doctor lists the recent strength sessions with no sets, newest first, whatever their sport type", strjq!(ctx, ["doctor"], ".data.strength_without_sets_ids | ${mine}") == "9783,9784")?
	check!("...and its count is the list's length", strjq!(ctx, ["doctor"], ".data | (.strength_without_sets == (.strength_without_sets_ids | length)) | tostring") == "true")?
	check!("...plan carries the same list in data_freshness", strjq!(ctx, ["plan"], ".data.data_freshness.strength_without_sets_ids | tojson") == strjq!(ctx, ["doctor"], ".data.strength_without_sets_ids | tojson"))?
	check!("doctor conforms to its schema with the list populated", validate_schema!(ctx, "doctor", "doctor") == "")?
	check!("plan conforms to its schema with the list populated", validate_schema!(ctx, "plan", "plan") == "")?
	check!("...the doctor screen names the ids to import", Str.contains(stride_human!(ctx.bin, ctx.home, ["doctor"]), "9783, 9784"))?
	_ = sh!("printf '%s' '${curl_log("9783")}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	check!("an imported log takes its session off the list", strjq!(ctx, ["doctor"], ".data.strength_without_sets_ids | ${mine}") == "9784")?
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id BETWEEN 9781 AND 9786; DELETE FROM strength_logs WHERE activity_id BETWEEN 9781 AND 9786; DELETE FROM strength_notes WHERE activity_id BETWEEN 9781 AND 9786; DELETE FROM activity_metrics WHERE activity_id BETWEEN 9781 AND 9786; DELETE FROM activities WHERE id BETWEEN 9781 AND 9786;")
	# set lines a paste holds but no adapter can read are reported, not lost: a
	# recent lift (9771) whose paste carries the app's no-load block, read at
	# 0 kg, beside a line in a unit no grammar knows; an older lift (9772) with
	# the same unreadable line falls outside the window
	unread_before = I64.from_str(strjq!(ctx, ["doctor"], ".data.strength_unread_lines")) ?? -1
	unread_paste = "Block 3\nCircuit • 3 rounds\nAssisted Pull Up\n3 × 6 • 0 lbs\nCurl\n3 × 12 • 15 stone"
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9771, 'unread recent lift', 'WeightTraining', ${day("2")}, 3600, 0), (9772, 'unread old lift', 'WeightTraining', ${day("40")}, 3600, 0); INSERT OR REPLACE INTO strength_notes (activity_id, description) VALUES (9771, '${unread_paste}'), (9772, 'Curl\n3 × 12 • 15 stone');")
	unread_mine = "[.[] | select(. >= 9771 and . <= 9772)] | map(tostring) | join(\",\")"
	check!("doctor names the recent session holding an unreadable set line, and not the older one", strjq!(ctx, ["doctor"], ".data.strength_unread_ids | ${unread_mine}") == "9771")?
	check!("...and counts its one unreadable line", unread_before >= 0 and strjq!(ctx, ["doctor"], ".data.strength_unread_lines") == (unread_before + 1).to_str())?
	check!("doctor conforms to its schema with the unread list populated", validate_schema!(ctx, "doctor", "doctor") == "")?
	check!("...the doctor screen names the session to fix", Str.contains(stride_human!(ctx.bin, ctx.home, ["doctor"]), "could not be read") and Str.contains(stride_human!(ctx.bin, ctx.home, ["doctor"]), "9771"))?
	# an import rebuilds every session's sets, as analyze does, without
	# moving the load series later scenarios read
	_ = sh!("printf '%s' '${curl_log("9772")}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	check!("the rebuild stores the no-load move at 0 kg and leaves the unreadable line out", Str.trim(sql!(ctx.db, "SELECT group_concat(exercise || ':' || sets || 'x' || reps || '@' || CAST(weight_kg AS INTEGER), ',') FROM strength_sets WHERE activity_id = 9771;")) == "Assisted Pull Up:3x6@0")?
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id IN (9771, 9772); DELETE FROM strength_logs WHERE activity_id IN (9771, 9772); DELETE FROM strength_notes WHERE activity_id IN (9771, 9772); DELETE FROM activity_metrics WHERE activity_id IN (9771, 9772); DELETE FROM activities WHERE id IN (9771, 9772);")
	# one weight convention across sources: the same 25 lb dumbbells pasted as
	# `25 lbs/side` (9791) and logged per hand as `25 lb` (9792) store the same
	# per-hand weight, so the exercise's top_kg series is flat. Under
	# strength_log_weight=total the logged dumbbell weight halves and a logged
	# barbell total does not; a typo is refused at the write.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9791, 'pasted curls', 'WeightTraining', '2019-03-04T07:00:00Z', 1800, 0), (9792, 'logged curls', 'WeightTraining', '2019-03-11T07:00:00Z', 1800, 0); INSERT OR REPLACE INTO strength_notes (activity_id, description) VALUES (9791, 'Dumbbell Hammer Curl\n3 × 10 • 25 lbs/side');")
	hammer_log = "{\"activity_id\":\"9792\",\"exercise_sets\":[{\"exercise_name\":\"Dumbbell Hammer Curl\",\"weight\":{\"value\":\"25 lb\"},\"reps\":{\"value\":\"10\"}},{\"exercise_name\":\"Barbell Row\",\"weight\":{\"value\":\"40 kg\"},\"reps\":{\"value\":\"8\"}}]}"
	_ = sh!("printf '%s' '${hammer_log}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
	hammer = "[.data.exercises[] | select(.exercise == \"Dumbbell Hammer Curl\") | .points[] | select(.date | startswith(\"2019-03\")) | ((.top_kg * 100) | round | tostring)] | join(\",\")"
	check!("a /side paste and a per-hand log of the same dumbbells read the same top_kg", strjq!(ctx, ["strength"], hammer) == "1134,1134")?
	check!("strength_log_weight refuses a value outside per_hand and total", Str.contains(stride!(ctx.bin, ctx.home, ["config", "set", "strength_log_weight", "pair"]), "takes per_hand or total"))?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "strength_log_weight", "total"])
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("...total halves the logged dumbbell weight and leaves the paste per hand", strjq!(ctx, ["strength"], hammer) == "1134,567")?
	check!("...and leaves a logged barbell total whole", Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(weight_kg * 100) AS INTEGER) FROM strength_sets WHERE activity_id = 9792 AND exercise = 'Barbell Row';")) == "4000")?
	check!("unsetting it says logged weights read per hand again", Str.contains(stride_human!(ctx.bin, ctx.home, ["config", "unset", "strength_log_weight"]), "per hand again"))?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id IN (9791, 9792); DELETE FROM strength_logs WHERE activity_id IN (9791, 9792); DELETE FROM strength_notes WHERE activity_id IN (9791, 9792); DELETE FROM activity_metrics WHERE activity_id IN (9791, 9792); DELETE FROM activities WHERE id IN (9791, 9792);")
	Ok({})
}

# ── session-RPE: the athlete scores what sensors can't ──────────────
b_rpe! : Ctx => Try({}, _)
b_rpe! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (301,'Heavy Lift','WeightTraining','2025-05-05T18:00:00Z',2700);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("sensorless strength scores none", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=301;")) == "none")?
	check!("rpe over 10 refused", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "11"]), "bad_rpe"))?
	# The strict-parse headline case: `1e1` parses to 10.0, clears the 1..10 range guard, and
	# writes a rating -- judgment-tier data that cannot be re-derived. The id argument
	# of this same command is narrowed the same way.
	check!("an exponent RPE is refused", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "1e1"]), "bad_rpe"))?
	check!("an exponent activity id is refused by rate", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "3e2", "5"]), "bad_id"))?
	check!("...and a fractional RPE still works", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "7.5"]), "\"rated\":301"))?
	check!("rate confirms", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "7"]), "\"rated\":301"))?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("45min @ RPE 7 => session_rpe 52.5", Str.trim(sql!(ctx.db, "SELECT load_model || '|' || ROUND(tss, 1) FROM activity_metrics WHERE activity_id=301;")) == "session_rpe|52.5")?
	# a rated session's score is session-RPE load, not TSS, and its line says so
	act301 = stride_human!(ctx.bin, ctx.home, ["activity", "301"])
	check!("a rated session's load line says load, never TSS", Str.contains(act301, "load   53 load") and !(Str.contains(act301, "TSS")))?
	_ = stride!(ctx.bin, ctx.home, ["rate", "301", "5"])
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("re-rate to 5 rescores to 37.5", Str.trim(sql!(ctx.db, "SELECT ROUND(tss, 1) FROM activity_metrics WHERE activity_id=301;")) == "37.5")?
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time) VALUES (301,'Heavy Lift','WeightTraining','2025-05-05T18:00:00Z',2700);")
	check!("rating survives mirror replace", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM ratings WHERE activity_id=301;")) == "1")?
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("rated strength uses RPE lens", strjq!(ctx, ["progress", "2025-05-05"], ".data.groups[0].lens") == "rpe")?
	check_near!("RPE score is the rating (5.0)", sfloat(strjq!(ctx, ["progress", "2025-05-05"], ".data.groups[0].sessions[0].score")), 5.0, 0.01)?
	Ok({})
}

# ── compare: this window vs the prior one ───────────────────────────
b_compare! : Ctx => Try({}, _)
b_compare! = |ctx| {
	cmp_raw = stride!(ctx.bin, ctx.home, ["compare", "week"])
	check!("compare period week", Str.contains(cmp_raw, "\"period\":\"week\""))?
	check!("compare window 7d", Str.contains(cmp_raw, "\"window_label\":\"7d\""))?
	check!("compare current has >=1 session", sfloat(strjq!(ctx, ["compare", "week"], ".data.current.sessions")) >= 1.0)?
	check!("compare exposes a prior window", is_nonempty(strjq!(ctx, ["compare", "week"], ".data.prior.sessions")))?
	check!("compare current carries all metric fields", strjq!(ctx, ["compare", "week"], ".data.current | [has(\"tss\"),has(\"sessions\"),has(\"hard_min\"),has(\"easy_pct\"),has(\"ctl\"),(.polarization_known | type == \"boolean\")] | all") == "true")?
	check!("compare prior carries all metric fields", strjq!(ctx, ["compare", "week"], ".data.prior | [has(\"tss\"),has(\"sessions\"),has(\"hard_min\"),has(\"easy_pct\"),has(\"ctl\"),(.polarization_known | type == \"boolean\")] | all") == "true")?
	check!("compare rejects unknown period", Str.contains(stride!(ctx.bin, ctx.home, ["compare", "year"]), "bad_period"))?
	# polarization_known derives from the window's zone seconds, so it must FLIP in
	# both directions - pinning only one value would also pass a discriminator
	# hardcoded to it, which is the dishonest-zero bug returning silently. The
	# probe seeds its OWN zone-bearing session (the fixture's window is not
	# trusted to carry zone seconds), proves the flag lit, zeroes every zone
	# column, proves it dark, restores, proves it lit again, and deletes what
	# it seeded. compare only READS activity_metrics, so the restore below is
	# sufficient - ON THE PASSING PATH. A failing check!'s ? returns before
	# the restore runs, so a red run leaves every zone column zeroed and the
	# seed in place, and later zone checks cascade: read the FIRST failure,
	# not the pile behind it.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9602,'zone probe ride','Ride','${ctx.today}T04:00:00Z',3600,30000,0);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,z2_s,metrics_rev) VALUES (9602,40.0,190.0,1200,1);")
	check!("polarization_known lights when the window holds zone seconds", strjq!(ctx, ["compare", "week"], ".data.current.polarization_known") == "true")?
	_ = sql!(ctx.db, "CREATE TABLE zsave AS SELECT activity_id, z1_s, z2_s, z3_s, z4_s, z5_s FROM activity_metrics;")
	_ = sql!(ctx.db, "UPDATE activity_metrics SET z1_s=0, z2_s=0, z3_s=0, z4_s=0, z5_s=0;")
	check!("compare discriminates a zoneless window (both sides false)", strjq!(ctx, ["compare", "week"], "[.data.current.polarization_known, .data.prior.polarization_known] | all(. == false)") == "true")?
	_ = sql!(ctx.db, "UPDATE activity_metrics SET z1_s=(SELECT z1_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z2_s=(SELECT z2_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z3_s=(SELECT z3_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z4_s=(SELECT z4_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z5_s=(SELECT z5_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id);")
	_ = sql!(ctx.db, "DROP TABLE zsave;")
	check!("polarization_known lights back up once the zone seconds return", strjq!(ctx, ["compare", "week"], ".data.current.polarization_known") == "true")?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9602; DELETE FROM activities WHERE id = 9602;")
	Ok({})
}

# ── a forecast fills what the plan leaves unpriced (ADR 0022) ──────────────
# A home of its own whose history is exactly what each estimate reads: 28
# computed days alternating 30 and 50 (a mean of 40) ending today at fitness
# 40 and fatigue 45, three runs that completed planned endurance sessions at
# 50, 60 and 70 load for an hour each, and three half-hour rides at 40 load
# (80 an hour). The plan is written the way a coach writing prose writes
# it: no targets, a rest session, an empty day and a heart-rate band with no
# zones to price it. Each projected day's load is then a number the rule
# fixes: the endurance median 60, the ride rate over the rides' median half
# hour 40, rest 0, the median of every session 75 an hour over their median
# 45 minutes 56.25, the recent mean 40, and the endurance median at the
# band's own hour 60.
b_forecast! : Ctx => Try({}, _)
b_forecast! = |ctx| {
	fh = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	fctx = { ..ctx, home: fh, db: "${fh}/.stride/db.sqlite" }
	_ = stride!(fctx.bin, fctx.home, ["init"])
	_ = sql!(fctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('timezone','${ctx.tz}');")
	day! = |n| Str.trim(sh!("TZ='${ctx.tz}' date -v${n}d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '${n} days' +%F"))
	today = ctx.today
	d! = |n| day!("+${I64.to_str(n)}")
	human! = |args| stride_human!(fctx.bin, fctx.home, args)
	_ = sql!(fctx.db, "WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 27) INSERT INTO daily_load (day, tss, ctl, atl, tsb) SELECT date('${today}', '-' || i || ' day'), CASE WHEN i % 2 = 0 THEN 30.0 ELSE 50.0 END, 40.0, 45.0, -5.0 FROM n;")
	_ = sql!(fctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9951,'run a','Run','${day!("-10")}T07:00:00Z',3600,10000),(9952,'run b','Run','${day!("-9")}T07:00:00Z',3600,10000),(9953,'run c','Run','${day!("-8")}T07:00:00Z',3600,10000),(9954,'ride a','Ride','${day!("-7")}T07:00:00Z',1800,15000),(9955,'ride b','Ride','${day!("-6")}T07:00:00Z',1800,15000),(9956,'ride c','Ride','${day!("-5")}T07:00:00Z',1800,15000); INSERT INTO activity_metrics (activity_id,tss,load_model,metrics_rev) VALUES (9951,50.0,'hr_avg',1),(9952,60.0,'hr_avg',1),(9953,70.0,'hr_avg',1),(9954,40.0,'hr_avg',1),(9955,40.0,'hr_avg',1),(9956,40.0,'hr_avg',1); INSERT INTO planned_sessions (created_at,target_date,session_type,detail,rationale,status,completed_activity_id) VALUES ('2099-01-01','${day!("-10")}','endurance','easy run','base','done',9951),('2099-01-01','${day!("-9")}','endurance','easy run','base','done',9952),('2099-01-01','${day!("-8")}','endurance','easy run','base','done',9953);")
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(1), "endurance", "Easy 60 min, conversational", "base"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(2), "recovery", "Easy spin on the bike", "base"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(3), "rest", "Off", "recover"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(4), "threshold", "Tempo 3x10", "build"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(6), "endurance", "Steady hour", "base", "1x1:00:00@HR125-147"])
	six = d!(6)
	srcs = strjq!(fctx, ["project", six], "[.data.series[] | \"\\(.load_source):\\(.load * 100 | round / 100):\\(.load_known)\"] | join(\",\")")
	check!("a prose plan's days carry loads from the athlete's history, each by its rule (got ${srcs})", srcs == "estimate:60:true,estimate:40:true,rest:0:true,estimate:56.25:true,habit:40:true,estimate:60:true")?
	check!("...and the payload counts them by source", strjq!(fctx, ["project", six], ".data.load_sources | [.target, .estimate, .habit, .rest, .none] | map(tostring) | join(\",\")") == "0,4,1,1,0")?
	check!("...while the target coverage fields keep their meaning", strjq!(fctx, ["project", six], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.reason) | join(\";\"))] | map(tostring) | join(\",\")") == "5,0,no_target;no_target;no_target;no_target;no_hr_zones")?
	check!("the project payload conforms to its schema with every source in it", validate_schema!(fctx, "project ${six}", "project") == "")?
	# the same plan read the old way, every untargeted day at zero, is pure
	# decay: a hypothetical naming one session past the horizon reproduces it
	before = strjq!(fctx, ["project", six, "2099-01-01=1x30:00@RPE3"], "[.data.ctl, .data.tsb] | map(. * 100 | round / 100 | tostring) | join(\",\")")
	after = strjq!(fctx, ["project", six], "[.data.ctl, .data.tsb] | map(. * 100 | round / 100 | tostring) | join(\",\")")
	split = |s| List.map(Str.split_on(s, ","), sfloat)
	check!(
		"the prose plan holds fitness where decay would drop it, and keeps form from soaring (before ${before}, after ${after})",
		match (split(before), split(after)) {
			([bc, bt], [ac, at]) => ac > bc and at < bt and ac > 39.0
			_ => Bool.False
		},
	)?
	ph = human!(["project", six])
	check!("project says where the projected days came from, and names only the target it could not price", Str.contains(ph, "\n  6 projected days: 4 estimated from your history, 1 from your recent training, 1 rest\n  not from its target: ${six} 1x1:00:00@HR125-147: no heart-rate zones set") and !(Str.contains(ph, "no target")))?
	_ = stride!(fctx.bin, fctx.home, ["event", "add", d!(20), "Near Race"])
	check!("events counts an event's days by source, the days after the plan from recent training", strjq!(fctx, ["events"], ".data.events[0] | [.load_sources.estimate, .load_sources.habit, .load_sources.rest, .plan_end.known, .plan_end.date] | map(tostring) | join(\",\")") == "4,15,1,true,${six}")?
	check!("...and says so in words", Str.contains(human!(["events"]), "\n      20 projected days: 4 estimated from your history, 15 from your recent training, 1 rest"))?
	check!("the events payload conforms to its schema with every source in it", validate_schema!(fctx, "events", "events") == "")?
	# 28 recorded days are too few to check the forecast at any distance:
	# every distance says so with no number, and both screens print the line
	check!("too short a record checks no distance of the forecast and states no error", strjq!(fctx, ["project", six], ".data.forecast_check | [.weeks, (.horizons | map(\"\\(.days_out):\\(.known):\\(.fitness_mae):\\(.fitness_max)\") | join(\";\"))] | map(tostring) | join(\",\")") == "8,7:false:0:0;14:false:0:0;28:false:0:0")?
	check!("...and project says there is too little history to check it", Str.contains(human!(["project", six]), "\n  too little history yet to check the forecast at 2 weeks out"))?
	check!("...and doctor prints the same line", Str.contains(human!(["doctor"]), "\n  forecast check: too little history yet to check the forecast at 2 weeks out\n"))?
	check!("...and carries the same check", strjq!(fctx, ["doctor"], ".data.forecast_check.horizons | map(.known) | any | tostring") == "false")?
	check!("the doctor payload conforms to its schema with the forecast check in it", validate_schema!(fctx, "doctor", "doctor") == "")?
	# a well-targeted plan: every session priced by its target, the rest
	# session still at rest and no day estimated
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(1), "endurance", "Easy 60 min, conversational", "base", "1x1:00:00@RPE5"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(2), "recovery", "Easy spin on the bike", "base", "1x1:00:00@RPE5"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(4), "threshold", "Tempo 3x10", "build", "1x1:00:00@RPE5"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(5), "recovery", "Walk", "base", "1x30:00@RPE4"])
	_ = stride!(fctx.bin, fctx.home, ["week", "add", d!(6), "endurance", "Steady hour", "base", "1x1:00:00@RPE5"])
	tsrcs = strjq!(fctx, ["project", six], "[.data.series[] | \"\\(.load_source):\\(.load * 100 | round / 100)\"] | join(\",\")")
	check!("a well-targeted plan's days are all from targets but the rest session (got ${tsrcs})", tsrcs == "target:50,target:50,rest:0,target:50,target:20,target:50")?
	check!("...its target fields read as they always have", strjq!(fctx, ["project", six], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.date + \":\" + .reason) | join(\";\"))] | map(tostring) | join(\",\")") == "6,5,${d!(3)}:no_target")?
	th = human!(["project", six])
	check!("...and the screen says so, with no target it could not price", Str.contains(th, "\n  6 projected days: 5 from targets, 1 rest") and !(Str.contains(th, "not from its target")))?
	# a hypothetical day holding a priced session rating beside a heart-rate
	# band no zones price carries the rating's load under its source, and
	# flags the part it could not see
	mixed = strjq!(fctx, ["project", d!(1), "${d!(1)}=1x45:00@RPE6,${d!(1)}=1x1:00:00@HR125-147"], ".data.series[0] | \"\\(.load_source):\\(.load):\\(.load_known)\"")
	check!("a day mixing a priced and an unpriced session counts the priced load and flags the rest (got ${mixed})", mixed == "target:45:false")?
	_ = sh!("rm -rf '${fh}'")
	# no history at all: nothing to estimate from, and the projection says so
	# rather than inventing a load
	nh = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	nctx = { ..ctx, home: nh, db: "${nh}/.stride/db.sqlite" }
	_ = stride!(nctx.bin, nctx.home, ["init"])
	_ = sql!(nctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('timezone','${ctx.tz}');")
	_ = stride!(nctx.bin, nctx.home, ["week", "add", d!(1), "endurance", "Easy run", "base"])
	_ = stride!(nctx.bin, nctx.home, ["week", "add", d!(2), "endurance", "Easy run", "base"])
	check!("with no history, an untargeted day and an empty one carry nothing and are flagged", strjq!(nctx, ["project", d!(3)], "[.data.series[] | \"\\(.load_source):\\(.load):\\(.load_known)\"] | join(\",\")") == "none:0:false,none:0:false,none:0:false")?
	check!("...and the screen names it", Str.contains(stride_human!(nctx.bin, nctx.home, ["project", d!(3)]), "\n  3 projected days: 3 with nothing to estimate from"))?
	_ = sh!("rm -rf '${nh}'")
	Ok({})
}

# ── how close the forecast has been (ADR 0022) ─────────────────────────────
# A home whose record is a steady 60 a day for 130 days, fitness and
# fatigue held at 60: every forecast from the recent mean meets the record
# exactly, so the check is known at every distance with no error. A rest
# session done twenty days ago, written long before, is part of the plan
# as it stood for the weeks before it, so the forecasts across it fall
# below the record; written after those weeks it is not, and the check
# reads no error again. The creation time reads in either stored form.
b_forecast_check! : Ctx => Try({}, _)
b_forecast_check! = |ctx| {
	h = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	cctx = { ..ctx, home: h, db: "${h}/.stride/db.sqlite" }
	_ = stride!(cctx.bin, cctx.home, ["init"])
	_ = sql!(cctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('timezone','${ctx.tz}');")
	today = ctx.today
	_ = sql!(cctx.db, "WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 129) INSERT INTO daily_load (day, tss, ctl, atl, tsb) SELECT date('${today}', '-' || i || ' day'), 60.0, 60.0, 60.0, 0.0 FROM n;")
	ahead = Str.trim(sh!("TZ='${ctx.tz}' date -v+7d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '7 days' +%F"))
	rows = ".data.forecast_check.horizons | map(\"\\(.days_out):\\(.known):\\(.weeks_checked):\\(.fitness_max * 1000 | round)\") | join(\";\")"
	check!("a steady record checks every distance over all 8 weeks with no error", strjq!(cctx, ["project", ahead], rows) == "7:true:8:0;14:true:8:0;28:true:8:0")?
	ph = stride_human!(cctx.bin, cctx.home, ["project", ahead])
	through = Str.trim(strjq!(cctx, ["project", ahead], ".data.forecast_check.horizons[1].last_base | .[5:]"))
	line = "8 weeks to ${through}, 2 weeks out: fitness forecast off by 0.0 on average, 0.0 if fitness stayed put"
	check!("...the newest checked fortnight ends on a Sunday (got ${through})", Str.trim(strjq!(cctx, ["project", ahead], ".data.forecast_check.horizons[1].last_base | strptime(\"%Y-%m-%d\") | mktime | strftime(\"%a\")")) == "Sun")?
	check!("...and project prints the check, its line, one row per distance with no change beside it, and the days checked", Str.contains(ph, "\n  ${line}\n    1 week out, forecast minus recorded: fitness off by 0.0 on average (0.0 if it stayed put), 0.0 at most, mean +0.0; form off by 0.0 on average (0.0 if it stayed put), 0.0 at most, mean +0.0\n") and Str.contains(ph, "\n    days checked 2 weeks out: 112 from your recent training"))?
	check!("...and doctor prints its line", Str.contains(stride_human!(cctx.bin, cctx.home, ["doctor"]), "\n  forecast check: ${line}\n"))?
	_ = sql!(cctx.db, "INSERT INTO planned_sessions (created_at,target_date,session_type,detail,rationale,status) VALUES ('2000-01-01T00:00:00Z', date('${today}', '-20 day'), 'rest', 'Off', 'recover', 'done');")
	early = strjq!(cctx, ["project", ahead], ".data.forecast_check.horizons[1] | [.known, .fitness_max > 0.5, .fitness_bias < 0, .fitness_bias == -.fitness_mae] | map(tostring) | join(\",\")")
	check!("a rest session written before the weeks it falls in pulls their forecasts below the record (got ${early})", early == "true,true,true,true")?
	_ = sql!(cctx.db, "UPDATE planned_sessions SET created_at = '946684800';")
	check!("...the same when its creation time is stored as seconds", strjq!(cctx, ["project", ahead], ".data.forecast_check.horizons[1] | [.fitness_max > 0.5, .fitness_bias < 0] | map(tostring) | join(\",\")") == "true,true")?
	_ = sql!(cctx.db, "UPDATE planned_sessions SET created_at = '${today}T00:00:00Z';")
	check!("...and written after those weeks it is not part of their plan", strjq!(cctx, ["project", ahead], rows) == "7:true:8:0;14:true:8:0;28:true:8:0")?
	check!("the project payload conforms to its schema with a known check", validate_schema!(cctx, "project ${ahead}", "project") == "")?
	# an old planned row whose target counts hold text, bytes or a fraction
	# reads as numbers, so the check still runs and the forecast stands
	bad! = |v| {
		_ = sql!(cctx.db, "UPDATE planned_sessions SET target_reps = ${v}, target_dur_s = ${v};")
		strjq!(cctx, ["project", ahead], "[.data.forecast_check.ran, (.data.forecast_check.horizons | map(.known) | all), (.data.series | length > 0)] | map(tostring) | join(\",\")")
	}
	bads = [bad!("'abc'"), bad!("X'01'"), bad!("1.5")]
	check!("a malformed old planned row neither stops project nor its check (got ${Str.join_with(bads, " ")})", bads == ["true,true,true", "true,true,true", "true,true,true"])?
	# a check that cannot run says why, and the forecast and the diagnosis
	# carry on without it
	_ = sql!(cctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','1.6e2'),('hr_z3_max','160'),('hr_z4_max','175');")
	check!("doctor says the check could not run and why, rather than too little history", Str.contains(stride_human!(cctx.bin, cctx.home, ["doctor"]), "\n  forecast check: the forecast could not be checked: the heart-rate zones or thresholds could not be read ("))?
	check!("...and its payload says it did not run", strjq!(cctx, ["doctor"], "[.data.forecast_check.ran, (.data.forecast_check.problem | length > 0)] | map(tostring) | join(\",\")") == "false,true")?
	check!("the doctor payload conforms to its schema with a check that did not run", validate_schema!(cctx, "doctor", "doctor") == "")?
	_ = sh!("rm -rf '${h}'")
	Ok({})
}

# ── the window and the CLI agree: each value the window formats through a
# core rule is fed here through the CLI, in a home of its own so no other
# scenario's rows move the result, and the CLI's text is pinned to the very
# string the window's own expect pins for the same value (Strength, Board,
# Hud, Zones, Ramp and Curve each name their twin) ──────────────────────────
b_window_agrees! : Ctx => Try({}, _)
b_window_agrees! = |ctx| {
	wh = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	wctx = { ..ctx, home: wh, db: "${wh}/.stride/db.sqlite" }
	_ = stride!(wctx.bin, wctx.home, ["init"])
	_ = sql!(wctx.db, "INSERT OR REPLACE INTO config (key,value) VALUES ('hr_z1_max','120'),('hr_z2_max','140'),('hr_z3_max','160'),('hr_z4_max','175'),('timezone','${ctx.tz}');")
	day! = |n| Str.trim(sh!("TZ='${ctx.tz}' date -v${n}d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '${n} days' +%F"))
	today = ctx.today
	ago7 = day!("-7")
	ago28 = day!("-28")
	plan_last = day!("+10")
	event_day = day!("+60")
	human! = |args| stride_human!(wctx.bin, wctx.home, args)
	# lift units: with `units` unset, two days logged in whole pounds read in
	# pounds, whole pounds, as the window's lifts tab reads them
	_ = sql!(wctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9901,'lift a','WeightTraining','${ago28}T07:00:00Z',2700,0),(9902,'lift b','Workout','${ago7}T07:00:00Z',2700,0); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9901, 0, 'Floor Press', 3, 8, 13.6077711, 'strava'), (9902, 0, 'Floor Press', 3, 8, 15.8757329, 'strava'), (9901, 1, 'Hammer Curl', 3, 10, 5.669904625, 'strava'), (9902, 1, 'Hammer Curl', 3, 10, 5.669904625, 'strava');")
	lifts = human!(["strength"])
	check!("with units unset, strength reads pound logs in pounds at their entered precision, as the lifts tab does (\"30 lb to 35 lb\", \"12.5 lb\")", Str.contains(lifts, "${ago28}  30 lb") and Str.contains(lifts, "${ago7}  35 lb") and Str.contains(lifts, "${ago7}  12.5 lb") and !(Str.contains(lifts, "13.6 kg")))?
	# one plain name per sport: Workout and WeightTraining are one strength row
	stats = human!(["stats"])
	check!("stats names each strength spelling in the window's plain words: a lift is strength, a generic Workout a workout", Str.contains(stats, "│ strength ") and Str.contains(stats, "│ workout ") and !(Str.contains(stats, "Workout")) and !(Str.contains(stats, "WeightTraining")))?
	# shares: a week 81.5% easy reads 81, the window tile's 81/19
	_ = sql!(wctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9903,'split week','Ride','2001-03-06T07:00:00Z',17244,100000); INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,pi_moderate_s,pi_hard_s,metrics_rev) VALUES (9903,200.0,200.0,14054,2845,345,1);")
	week = human!(["review", "2001-03-05"])
	check!("review floors the easy share and the three sum to 100, the split the weeks tile reads as 81/19", Str.contains(week, "intensity  easy 81%  moderate 17%  hard 2%"))?
	check!("...and names the week's ride by its plain word", Str.contains(week, "  cycling: 1 sessions"))?
	check!("...and names an unlinked ride by the plain word the window's week list uses", Str.contains(week, "2001-03-06 cycling — unlinked, ") and !(Str.contains(week, "Ride — unlinked")))?
	check!("...and counts the planned sessions whose load comes from a target in words", Str.contains(week, " from targets)  actual ") and !(Str.contains(week, "priced")))?
	# form and ramp: today's form -18.3 and a 3.9 rise over the last 7 days
	_ = sql!(wctx.db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('${ago28}',0.0,30.0,30.0,0.0),('${ago7}',0.0,36.1,40.0,-3.9),('${today}',0.0,40.0,58.3,-18.3);")
	sum = human!(["summary"])
	check!("summary says \"high modeled fatigue\" at form -18.3, the window chip's words for it", Str.contains(sum, "— high modeled fatigue"))?
	check!("summary's ramp reads to a tenth and names its span, as the ramp card names its own", Str.contains(sum, "fitness ramp: +3.9 in the last 7 days · +2.5 a week averaged in the last 28 days"))?
	# the event card: the plan stops 10 days out and the event is 60 days out
	_ = sql!(wctx.db, "INSERT INTO planned_sessions (id,created_at,target_date,session_type,detail,rationale,status,skipped_reason,target_literal) VALUES (9911,'2099-01-01','${plan_last}','strength','lift','r','open','','1x45:00@RPE6'); INSERT INTO events (created_at,event_date,name) VALUES ('2099-01-01','${event_day}','Far Race');")
	proj_line = Str.trim(sh!("HOME='${wctx.home}' STRIDE_FORMAT=human '${wctx.bin}' project ${plan_last} | sed -n 2p | sed 's/ (fatigue.*//'"))
	evs = human!(["events"])
	check!("events names the plan's last day with the numbers `project` returns for it, the text the event card reads (${proj_line})", Str.starts_with(proj_line, "${plan_last}: fitness ") and Str.contains(evs, "plan's last day ${proj_line} (fatigue"))?
	check!("...and names the event day its own numbers are for", Str.contains(evs, "event day ${event_day}: fitness ") and !(Str.contains(evs, "ctl ")))?
	check!("events' plan_end carries the plan's last day in JSON", strjq!(wctx, ["events"], ".data.events[0].plan_end | [.known, .date] | @tsv") == "true\t${plan_last}")?
	# power: a ride whose only watts are Strava's estimate
	_ = sql!(wctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_watts,weighted_avg_watts,device_watts) VALUES (9904,'estimated','Ride','${today}T06:00:00Z',3600,30000,150,150,0);")
	doc = human!(["doctor"])
	check!("doctor counts an estimated-only ride as estimated power, not power", Str.contains(doc, "with power from a power meter: 0") and Str.contains(doc, "estimated power only (no power meter): 1") and strjq!(wctx, ["doctor"], ".data | [.with_power, .with_estimated_power] | @tsv") == "0\t1")?
	pc = human!(["power-curve", "3650", "Ride"])
	check!("power-curve says estimated power only, in the words the power tab's empty note uses", Str.contains(pc, "estimated power only (no power meter) in this window: 1 session carries") and !(Str.contains(pc, "no power data")) and strjq!(wctx, ["power-curve", "3650", "Ride"], ".data.estimated_sessions") == "1")?
	# ride splits: two rides at 6 m/s carrying time and distance streams
	times = Str.join_with(List.map(int_seq(1300), |i| U64.to_str(i)), ",")
	dists = Str.join_with(List.map(int_seq(1300), |i| U64.to_str(i * 6)), ",")
	hrs = Str.join_with(List.map(int_seq(1300), |_| "130"), ",")
	sj = "{\"time\":{\"data\":[${times}]},\"distance\":{\"data\":[${dists}]},\"heartrate\":{\"data\":[${hrs}]}}"
	_ = sql!(wctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (9905,'Lakefront spin','Ride','${ago7}T09:00:00Z',1300,7794,130),(9906,'Lakefront spin','Ride','${today}T09:00:00Z',1300,7794,130); INSERT INTO streams (activity_id, raw_json) VALUES (9905, '${sj}'), (9906, '${sj}');")
	_ = stride!(wctx.bin, wctx.home, ["analyze"])
	act = human!(["activity", "9906"])
	check!("a ride's splits read as speed, not minutes per kilometre", Str.contains(act, "speed (km/h)") and Str.contains(act, "21.6") and !(Str.contains(act, "min/km")))?
	prog = human!(["progress", today])
	check!("progress reads a ride's sessions as speed too", Str.contains(prog, "speed (km/h)") and !(Str.contains(prog, "min/km")))?
	_ = sh!("rm -rf '${wh}'")
	Ok({})
}

# ── doctor: coverage + provenance + honest gaps + time mode ─────────
# ── the numbers both surfaces publish, asserted equal through both, and
# a hostile bus that must not move the CLI. The window itself cannot run here,
# but every cross-surface value has ONE definition in a SQL view, so
# parity is provable as CLI JSON vs the very SELECTs the loaders run. The
# window-side application of hostile directives is refusals_for's job — its
# range set is the one the parity pin in b_viz_caps! gates; THIS pass
# proves the engine's answers do not move no matter what lands on the bus.
b_cross_surface! : Ctx => Try({}, _)
b_cross_surface! = |ctx| {
	# the CLI's power curve vs the ladder view, same cutoff, same family word,
	# every rung the window would draw — both sides in tenths of a watt
	cli_curve = strjq!(ctx, ["power-curve", "3650", "Ride"], "[.data.points[] | select(.watts > 0) | (.dur_s | tostring) + \":\" + ((.watts * 10 | round) | tostring)] | join(\",\")")
	view_curve = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(s), '') FROM (SELECT secs || ':' || CAST(ROUND(MAX(watts) * 10) AS INTEGER) AS s FROM activity_power_ladder WHERE sport_family = 'Ride' AND start_local >= date('${ctx.today}', '-3650 days') GROUP BY rung, secs ORDER BY secs);"))
	check!("the CLI power curve equals the ladder view at every rung (${cli_curve})", !Str.is_empty(cli_curve) and cli_curve == view_curve)?
	# the window's record book joins a curve's record per rung onto the
	# ladder's own rungs view, the key bound as :fam. Its query is read out
	# of src/viz/Db.roc rather than copied here, with the power ladder's
	# names put in for the key's and Ride for the binding, so the text this
	# runs IS the text the window runs; it must equal the CLI's all-time
	# Ride curve at every rung the CLI reports, and the rung list it stands
	# on must equal the unpivot's - a rung added to one and not the other
	# fails here by name
	prs_grep = "grep -oE 'db\\.query!\\(\"WITH best AS[^\"]*\"' src/viz/Db.roc | sed 's/^db\\.query!(\"//; s/\"$//'"
	prs_q = Str.trim(sh!("${prs_grep} | sed 's/[$][{]lad[.]val[}]/watts/g; s/[$][{]lad[.]view[}]/activity_power_ladder/g; s/[$][{]lad[.]keycol[}]/sport_family/g; s/[$][{]lad[.]rungs[}]/power_ladder_rungs/g' | sed \"s/:fam/'Ride'/\""))
	book = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(secs || ':' || w), '') FROM (${prs_q});"))
	cli_book = strjq!(ctx, ["power-curve", "3650", "Ride"], "[.data.points[] | (.dur_s | tostring) + \":\" + ((.watts | round) | tostring)] | join(\",\")")
	check!("the window's record-book query, read from its source, equals the CLI's all-time Ride curve at every rung (${book})", !Str.is_empty(prs_q) and !Str.is_empty(book) and book == cli_book)?
	rung_list = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT rung, secs FROM power_ladder_rungs ORDER BY secs);"))
	unpivot_list = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT DISTINCT rung, secs FROM activity_power_ladder ORDER BY secs);"))
	check!("the rung view and the unpivot name the same rungs (${rung_list})", !Str.is_empty(rung_list) and rung_list == unpivot_list)?
	# the same query over the speed ladder: the pace key's names put in and
	# Run for the binding, it must equal the CLI's all-time Run pace curve
	# at every rung the CLI reports, in millimetres per second; and the
	# speed ladder's rung view and unpivot name the same rungs
	# a run carrying all three speed rungs, inserted here and deleted after
	# the comparison, so the parity reads real rows whatever ran before
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9641,'Pace Ladder','Run','${ctx.today}T22:00:00Z',1800,8000,10,160);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed) VALUES (9641,40.0,190.0,1800,1,4.6667,4.1667,4.0);")
	pace_q = Str.trim(sh!("${prs_grep} | sed 's/[$][{]lad[.]val[}]/speed * 1000.0/g; s/[$][{]lad[.]view[}]/activity_pace_ladder/g; s/[$][{]lad[.]keycol[}]/sport_type/g; s/[$][{]lad[.]rungs[}]/pace_ladder_rungs/g' | sed \"s/:fam/'Run'/\""))
	pace_book = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(secs || ':' || w), '') FROM (${pace_q}) WHERE w > 0;"))
	cli_pace = strjq!(ctx, ["pace-curve", "3650", "Run"], "[.data.points[] | (.dur_s | tostring) + \":\" + ((.speed * 1000 | round) | tostring)] | join(\",\")")
	check!("the window's record-book query over the speed ladder equals the CLI's all-time Run pace curve at every rung (${pace_book})", !Str.is_empty(pace_book) and pace_book == cli_pace)?
	pace_rungs = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT rung, secs FROM pace_ladder_rungs ORDER BY secs);"))
	pace_unpivot = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT DISTINCT rung, secs FROM activity_pace_ladder ORDER BY secs);"))
	check!("the speed rung view and its unpivot name the same rungs (${pace_rungs})", pace_rungs == "5min=300,10min=600,20min=1200" and pace_rungs == pace_unpivot)?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9641; DELETE FROM activities WHERE id = 9641;")
	# the series clock and the family-month keys are views the window reads
	# rather than expressions it copies: each window query is read out of
	# src/viz/Db.roc so the text this checks IS the text the window runs, and
	# the view's answer is compared with the expression it replaced
	stale_q = Str.trim(sh!("grep -oE 'db\\.query!\\(\"SELECT stale_days AS st FROM series_clock\"' src/viz/Db.roc | sed 's/^db\\.query!(\"//; s/\"$//'"))
	clock_pair = Str.trim(sql!(ctx.db, "SELECT (SELECT today FROM series_clock) || '|' || COALESCE(MAX(day), date('now', 'localtime')) || '|' || (SELECT mon FROM week_bounds) || '|' || date(COALESCE(MAX(day), date('now', 'localtime')), '-6 days', 'weekday 1') FROM daily_load;"))
	check!(
		"the window's staleness query, read from its source, reads the series clock; the clock's today and week_bounds' Monday equal the expressions they replaced (${clock_pair})",
		!Str.is_empty(stale_q) and (
			match Str.split_on(clock_pair, "|") {
				[a, b, c, d] => a == b and c == d
				_ => Bool.False
			}
		),
	)?
	anchor_count = Str.trim(sh!("grep -c \"WITH anchor AS (SELECT today FROM series_clock)\" src/viz/Db.roc"))
	check!("every window anchor on the series' today reads the clock view - three loaders spell the anchor, no query text names MAX(day) (${anchor_count})", anchor_count == "3" and Str.trim(sh!("grep -c 'db\\.query!(\"[^\"]*MAX(day)' src/viz/Db.roc")) == "0")?
	fam_q = Str.trim(sh!("grep -oE 'db\\.query!\\(\"SELECT CAST\\(fam AS TEXT\\) AS f[^\"]*monthly_family_load[^\"]*\"' src/viz/Db.roc | sed 's/^db\\.query!(\"//; s/\"$//'"))
	fam_view = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f || '/' || m || '=' || ld || ':' || n), '') FROM (${fam_q});"))
	fam_raw = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f || '/' || m || '=' || ld || ':' || n), '') FROM (SELECT CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT) AS f, substr(CAST(a.start_local AS TEXT), 1, 7) AS m, CAST(ROUND(COALESCE(SUM(am.tss), 0)) AS INTEGER) AS ld, COUNT(*) AS n FROM activities a JOIN activity_metrics am ON am.activity_id = a.id GROUP BY f, m ORDER BY f, m);"))
	check!("the window's family-month query, read from its source, reads the shared view and equals the grouping expression it replaced, with rows (${fam_view})", !Str.is_empty(fam_q) and !Str.is_empty(fam_view) and fam_view == fam_raw)?
	key_pair = Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM monthly_threshold WHERE kind <> 'tonnage') || '|' || (SELECT COUNT(*) FROM (SELECT DISTINCT fam, month FROM activity_family_month fm JOIN activity_metrics m ON m.activity_id = fm.activity_id WHERE COALESCE(m.ftp_used, 0) > 0 OR COALESCE(m.threshold_pace_used, 0) > 0));"))
	check!(
		"monthly_threshold keys its spine on the same family-month view: one threshold row per keyed month (${key_pair})",
		(
			match Str.split_on(key_pair, "|") {
				[a, b] => a == b and a != "0"
				_ => Bool.False
			}
		),
	)?
	# the three rewritten views, row for row against the definitions they
	# replaced (spelled here as main had them), on the suite's own rows: an
	# EXCEPT empty both ways, and a count so an empty EXCEPT is never vacuous
	mt_old = "SELECT substr(CAST(a.start_local AS TEXT), 1, 7) AS month, CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT) AS fam, CASE WHEN COALESCE(m.ftp_used, 0) > 0 THEN 'power' ELSE 'pace' END AS kind, CAST(CASE WHEN COALESCE(m.ftp_used, 0) > 0 THEN m.ftp_used ELSE m.threshold_pace_used END AS REAL) AS value FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE (COALESCE(m.ftp_used, 0) > 0 OR COALESCE(m.threshold_pace_used, 0) > 0) AND a.id = (SELECT a2.id FROM activities a2 JOIN activity_metrics m2 ON m2.activity_id = a2.id WHERE (COALESCE(m2.ftp_used, 0) > 0 OR COALESCE(m2.threshold_pace_used, 0) > 0) AND COALESCE(a2.sport_family, a2.sport_type) = COALESCE(a.sport_family, a.sport_type) AND substr(CAST(a2.start_local AS TEXT), 1, 7) = substr(CAST(a.start_local AS TEXT), 1, 7) ORDER BY a2.start_local DESC, a2.id DESC LIMIT 1)"
	mt_diff = Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM (SELECT month, fam, kind, value FROM monthly_threshold WHERE kind <> 'tonnage' EXCEPT ${mt_old})) || '/' || (SELECT COUNT(*) FROM (${mt_old} EXCEPT SELECT month, fam, kind, value FROM monthly_threshold WHERE kind <> 'tonnage')) || '/' || (SELECT COUNT(*) FROM monthly_threshold WHERE kind <> 'tonnage') || '/' || (SELECT COUNT(*) FROM (${mt_old}));"))
	check!(
		"monthly_threshold's spine arms equal the definition they replaced, row for row, with rows (${mt_diff})",
		(
			match Str.split_on(mt_diff, "/") {
				[a, b, n, o] => a == "0" and b == "0" and n != "0" and n == o
				_ => Bool.False
			}
		),
	)?
	sc_old = "SELECT substr(CAST(a.start_local AS TEXT), 1, 7) AS month, CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT) AS fam, SUM(CASE WHEN EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) THEN 1 ELSE 0 END) AS covered, COUNT(*) AS total FROM activities a WHERE COALESCE(a.sport_family, a.sport_type) = 'WeightTraining' GROUP BY substr(CAST(a.start_local AS TEXT), 1, 7), COALESCE(a.sport_family, a.sport_type)"
	sc_diff = Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM (SELECT month, fam, covered, total FROM strength_coverage EXCEPT ${sc_old})) || '/' || (SELECT COUNT(*) FROM (${sc_old} EXCEPT SELECT month, fam, covered, total FROM strength_coverage)) || '/' || (SELECT COUNT(*) FROM strength_coverage) || '/' || (SELECT COUNT(*) FROM (${sc_old}));"))
	check!(
		"strength_coverage equals the definition it replaced, row for row, with rows (${sc_diff})",
		(
			match Str.split_on(sc_diff, "/") {
				[a, b, n, o] => a == "0" and b == "0" and n != "0" and n == o
				_ => Bool.False
			}
		),
	)?
	rf_old = "SELECT substr(CAST(a.start_local AS TEXT), 1, 7) AS month, CAST(m.ftp_used AS REAL) AS ftp FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.ftp_used, 0) > 0 AND a.sport_family = 'Ride' AND a.id = (SELECT a2.id FROM activities a2 JOIN activity_metrics m2 ON m2.activity_id = a2.id WHERE COALESCE(m2.ftp_used, 0) > 0 AND a2.sport_family = 'Ride' AND substr(CAST(a2.start_local AS TEXT), 1, 7) = substr(CAST(a.start_local AS TEXT), 1, 7) ORDER BY a2.start_local DESC, a2.id DESC LIMIT 1)"
	rf_diff = Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM (SELECT month, ftp FROM monthly_ride_ftp EXCEPT ${rf_old})) || '/' || (SELECT COUNT(*) FROM (${rf_old} EXCEPT SELECT month, ftp FROM monthly_ride_ftp)) || '/' || (SELECT COUNT(*) FROM monthly_ride_ftp) || '/' || (SELECT COUNT(*) FROM (${rf_old}));"))
	check!(
		"monthly_ride_ftp equals the definition it replaced, row for row, with rows (${rf_diff})",
		(
			match Str.split_on(rf_diff, "/") {
				[a, b, n, o] => a == "0" and b == "0" and n != "0" and n == o
				_ => Bool.False
			}
		),
	)?
	# the note strip spells its anchor as a window on the clock's today; a
	# loader moved back onto the wall clock would pass the MAX(day) guard,
	# so its text is pinned by name
	note_anchor = Str.trim(sh!("grep -c \"(SELECT date(today, '-400 days') FROM series_clock)\" src/viz/Db.roc"))
	check!("the note strip's 400-day window anchors on the clock view (${note_anchor})", note_anchor == "1")?
	# a series ahead of the wall clock reads fresh, not negative: the clamp
	# is only observable with a future day, which the sandbox never has
	_ = sql!(ctx.db, "INSERT INTO daily_load (day, tss, ctl, atl, tsb) VALUES (date('${ctx.today}', '+30 days'), 0, 0, 0, 0);")
	ahead = Str.trim(sql!(ctx.db, "SELECT today || '|' || stale_days FROM series_clock;"))
	_ = sql!(ctx.db, "DELETE FROM daily_load WHERE day = date('${ctx.today}', '+30 days');")
	check!(
		"a load day ahead of the wall clock is the series' today and reads 0 stale days, not negative (${ahead})",
		(
			match Str.split_on(ahead, "|") {
				[d, st] => d != ctx.today and st == "0"
				_ => Bool.False
			}
		),
	)?
	# the tonnage arm on a covered month: one strength session with sets in
	# a month no other strength session shares, so coverage is whole and the
	# arm yields exactly that month's lifted mass on the shared keys
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance, elevation) VALUES (9601, 'cross-surface lift', 'WeightTraining', '2019-01-15T07:00:00Z', 3600, 0, 0); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9601, 1, 'squat', 3, 5, 100.0, 'e2e'), (9601, 2, 'bench', 4, 5, 60.0, 'e2e');")
	tonnage = Str.trim(sql!(ctx.db, "SELECT COUNT(*) || '/' || COALESCE(MAX(CAST(value AS INTEGER)), 0) || '/' || (SELECT covered || ':' || total FROM strength_coverage WHERE month = '2019-01') FROM monthly_threshold WHERE kind = 'tonnage' AND month = '2019-01' AND fam = 'WeightTraining';"))
	_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id = 9601; DELETE FROM activities WHERE id = 9601;")
	check!("the spine's tonnage arm sums a covered month's sets on the shared keys: 3x5x100 + 4x5x60 (${tonnage})", tonnage == "1/2700/1:1")?
	# a partial ladder: with every session's long rungs unrecorded, the
	# unpivot loses three rungs and the record book must not - the rows
	# stay, at zero, so the index-spaced ladder never shrinks. The saved
	# values live in a REAL table, not a TEMP one: every sql! is its own
	# sqlite3 process, and a temp table dies with the process that made it,
	# so a temp-table save leaves the restore with nothing to restore
	_ = sql!(ctx.db, "CREATE TABLE cs_long AS SELECT activity_id, best_600s_w, best_20min_w, best_3600s_w FROM activity_metrics; UPDATE activity_metrics SET best_600s_w = NULL, best_20min_w = NULL, best_3600s_w = NULL;")
	short_unpivot = Str.trim(sql!(ctx.db, "SELECT COUNT(DISTINCT rung) FROM activity_power_ladder;"))
	short_book = Str.trim(sql!(ctx.db, "SELECT COUNT(*) || '/' || SUM(CASE WHEN w = 0 THEN 1 ELSE 0 END) FROM (${prs_q});"))
	_ = sql!(ctx.db, "UPDATE activity_metrics SET best_600s_w = (SELECT best_600s_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id), best_20min_w = (SELECT best_20min_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id), best_3600s_w = (SELECT best_3600s_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id); DROP TABLE cs_long;")
	check!("with the long rungs unrecorded the unpivot has five rungs and the record book still eight, three at zero (${short_unpivot} / ${short_book})", short_unpivot == "5" and short_book == "8/3")?
	# the plan strip's week is today's calendar week, the anchor the `week`
	# command uses, not week_bounds' (the series' last analyzed week): the
	# done count the window's query yields equals the `week` payload's
	# count of done rows
	# a done session is seeded on today so both sides count at least one -
	# 0 == 0 would hold with either anchor and prove nothing - and removed
	# after, since later fixtures count sessions by position
	mon_of_today = "date('${ctx.today}', '-' || ((CAST(strftime('%w','${ctx.today}') AS INTEGER) + 6) % 7) || ' days')"
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance, elevation) VALUES (9502, 'cross-surface done ride', 'Ride', '${ctx.today}T07:00:00Z', 3600, 25000, 0);")
	cs_done = Str.trim(strjq!(ctx, ["week", "add", "${ctx.today}", "endurance", "cross-surface done", "counted by both surfaces"], ".data.id"))
	_ = strjq!(ctx, ["complete", cs_done, "9502"], ".data.id")
	# the two anchors coincide whenever the last analyzed day is in today's
	# week - six days of seven, since the fixture analyzed yesterday - so the
	# load frontier is moved a week back for the check and restored after;
	# week_bounds then names LAST week's Monday and only today's anchor
	# still counts the seeded session
	_ = sql!(ctx.db, "CREATE TABLE cs_dl AS SELECT * FROM daily_load WHERE day >= date('${ctx.today}', '-8 days'); DELETE FROM daily_load WHERE day >= date('${ctx.today}', '-8 days');")
	anchors = Str.trim(sql!(ctx.db, "SELECT (SELECT mon FROM week_bounds) || '|' || ${mon_of_today};"))
	# the window's own query, read out of its source so the text this runs is
	# the text the window runs - a loader moved onto week_bounds fails here
	# by name; its dn column is the strip's numerator. It anchors 'now' on the
	# modifier the window resolves from config (Db.today_mod!), spelled as an
	# interpolation in the source; the harness fills in the fixture zone's
	# offset the way the window does, so the anchor and ctx.today name the
	# same day on any machine
	fx_mod = Str.trim(sh!("off=$(TZ=${fixture_tz} date +%z); s=$(printf %s \"$off\" | cut -c1); h=$(printf %s \"$off\" | cut -c2-3); m=$(printf %s \"$off\" | cut -c4-5); n=$((10#$h * 60 + 10#$m)); if [ \"$s\" = - ]; then n=$((-n)); fi; echo \"$n minutes\""))
	plan_q = Str.trim(sh!("grep -oE 'db\\.query!\\(\"WITH anchor AS \\(SELECT date\\(date\\(.now., ...today_mod..\\)[^\"]*plan_current[^\"]*\"' src/viz/Db.roc | sed 's/^db\\.query!(\"//; s/\"$//; s/..today_mod./${fx_mod}/'"))
	strip_done = Str.trim(sql!(ctx.db, "SELECT COALESCE(dn, 0) FROM (${plan_q});"))
	bounds_done = Str.trim(sql!(ctx.db, "WITH anchor AS (SELECT mon FROM week_bounds) SELECT COALESCE(CAST(SUM(CASE WHEN COALESCE(status,'') = 'done' THEN 1 ELSE 0 END) AS INTEGER), 0) FROM plan_current, anchor WHERE target_date >= mon AND target_date < date(mon, '+7 days');"))
	week_done = strjq!(ctx, ["week"], "[.data[] | select(.status == \"done\")] | length | tostring")
	_ = sql!(ctx.db, "INSERT INTO daily_load SELECT * FROM cs_dl; DROP TABLE cs_dl;")
	check!(
		"with the load frontier a week back the two anchors differ (${anchors})",
		Str.contains(anchors, "|") and (
			match Str.split_on(anchors, "|") {
				[a, b] => a != b
				_ => Bool.False
			}
		),
	)?
	check!("the window's plan-strip query, read from its source, counts what the week command counts, with a done session seeded (${strip_done})", !Str.is_empty(plan_q) and strip_done != "0" and strip_done == week_done)?
	check!("...and week_bounds' anchor would NOT count it, which is why the strip stays on the calendar (${bounds_done})", bounds_done == "0")?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${cs_done}; DELETE FROM activities WHERE id = 9502;")
	# the window's anchor is the ATHLETE's day, not the machine's. What
	# this pins is the anchor's shape and sqlite's arithmetic on it: the
	# expression read from the window's source, with the modifier a zone at
	# UTC+14 resolves to (840 minutes), evaluated by a sqlite3 whose own zone is
	# 26 hours west (Etc/GMT+12 is UTC-12), names Kiritimati's civil day and
	# never the machine's; the two dates never agree at any hour. The offset
	# parse and the integer rule are pinned by the viz expects; the config
	# read, the zone lookup and the fallbacks run only in the window, and no
	# gate exercises them
	anchor_expr = Str.trim(sh!("grep -oE \"date\\('now', '..today_mod.'\\)\" src/viz/Db.roc | head -1 | sed 's/..today_mod./840 minutes/'"))
	window_today = Str.trim(sh!("TZ=Etc/GMT+12 sqlite3 '${ctx.db}' \"SELECT ${anchor_expr};\""))
	athlete_today = Str.trim(sh!("TZ=Pacific/Kiritimati date +%F"))
	machine_today = Str.trim(sh!("TZ=Etc/GMT+12 date +%F"))
	anchor_sites = Str.trim(sh!("grep -c \"'now', '..today_mod.'\" src/viz/Db.roc"))
	local_sites = Str.trim(sh!("grep -c \"'now', 'localtime')\\|date('now', '-'\\|strftime('%Y-%m', 'now')\" src/viz/Db.roc"))
	check!("the window's calendar anchor, read from its source, names the athlete's day under a far zone and never the machine's (${window_today} vs ${athlete_today}/${machine_today})", !Str.is_empty(anchor_expr) and window_today == athlete_today and window_today != machine_today)?
	check!("...and every window loader that reads the calendar spells that anchor (the plan strip, the plan rows, the unlinked activities, the week's load strip, both curve windows, the most-trained family, the open month, the strength weeks and the strength month in progress); none anchors on localtime or on UTC's now (${anchor_sites}/${local_sites})", anchor_sites == "10" and local_sites == "0")?
	# end-of-week CTL: weekly_ramp's newest week vs the load series on that
	# week's last loaded day, both in thousandths
	wk_ctl = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ctl_end * 1000) AS INTEGER) FROM weekly_ramp ORDER BY wk DESC LIMIT 1;"))
	wk_day = Str.trim(sql!(ctx.db, "SELECT MAX(dl.day) FROM daily_load dl, (SELECT wk FROM weekly_ramp ORDER BY wk DESC LIMIT 1) w WHERE dl.day >= w.wk AND dl.day < date(w.wk, '+7 days');"))
	cli_ctl = strjq!(ctx, ["load", "30"], "[.data[] | select(.day == \"${wk_day}\") | (.ctl * 1000 | round)] | first | tostring")
	check!("the CLI load series and weekly_ramp agree on end-of-week CTL (${wk_ctl} on ${wk_day})", !Str.is_empty(wk_day) and wk_ctl == cli_ctl)?
	# hard seconds through the LISTING (whose hard_s is the intensity view's
	# number; the detail command's hard_s is deliberately the HR-zone
	# quantity, with the power split under its own names) vs the view. The
	# fixture's organic sessions all classify easy here, so a known-hard one
	# is seeded (pi_* columns, so the view's pi-over-zones arm is the one
	# exercised) and removed after — 0 == 0 cannot satisfy this vacuously.
	_ = sql!(ctx.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance, elevation) VALUES (9501, 'cross-surface hard ride', 'Ride', '${ctx.d2}T09:00:00Z', 3600, 30000, 0);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id, pi_easy_s, pi_moderate_s, pi_hard_s) VALUES (9501, 1800, 600, 1234);")
	view_hard = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(hard_s) AS INTEGER) FROM activity_intensity WHERE activity_id = 9501;"))
	cli_hard = strjq!(ctx, ["activities", "30"], "[.data[] | select(.id == 9501) | .hard_s | round | tostring] | first")
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9501;")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 9501;")
	check!("a hard session's listed hard seconds match its activity_intensity row (${cli_hard})", view_hard == "1234" and cli_hard == "1234")?

	# ── the hostile matrix: nothing on the bus may move an engine answer.
	# Baselines first, then every hostile shape the issue names, then the
	# same questions again.
	base_acts = strjq!(ctx, ["doctor"], ".data.activities")
	# summary is compared as the WHOLE payload (sorted), so any field moving
	# under a poisoned bus fails, not just the sentinel; doctor keeps a scalar
	# because its payload carries a wall-clock field
	base_ctl = strjq!(ctx, ["summary"], ".data | tojson")
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, applied_at TEXT, trace_id INTEGER, ghost_id INTEGER);")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (99);")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, cursor_day) VALUES (0, '2099-13-45');")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (trace_day) VALUES ('1970-01-01');")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, created_at) VALUES (1, datetime('now', '-1 hour'));")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES ('banana');")
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER);")
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO viz_focus (id, updated_at, view, range) VALUES (1, 'not a timestamp', -7, 12345);")
	check!("doctor is unmoved by a hostile bus", strjq!(ctx, ["doctor"], ".data.activities") == base_acts)?
	check!("summary is unmoved by a hostile bus", strjq!(ctx, ["summary"], ".data | tojson") == base_ctl)?
	check!("plan still answers over a hostile bus", strjq!(ctx, ["plan"], ".data | has(\"summary\") | tostring") == "true")?
	check!("viz still refuses honestly over a hostile bus", strjq!(ctx, ["viz"], ".error.code") == "no_viz_capabilities")?
	# ...and with the bus tables deleted entirely
	_ = sql!(ctx.db, "DROP TABLE viz_directives;")
	_ = sql!(ctx.db, "DROP TABLE viz_focus;")
	check!("summary is unmoved by the bus tables vanishing", strjq!(ctx, ["summary"], ".data | tojson") == base_ctl)?
	Ok({})
}

# ── bus capability discovery is served from the DATABASE, never a doc.
# The window cannot run headless here, so this pass plays the window's part:
# it writes a small publish in publish_caps!'s exact shape and spellings (a
# 2-view/1-field subset, not the full eight-and-five) and asserts the CLI
# relays it — and that every absence shape gets the refusal, not a crash.
b_viz_caps! : Ctx => Try({}, _)
b_viz_caps! = |ctx| {
	check!("viz before any window publish answers no_viz_capabilities", strjq!(ctx, ["viz"], ".error.code") == "no_viz_capabilities")?
	# the payload's flagship guarantee is published == enforced, and the range
	# row once claimed a "-1 clears" the binary never performed. Both spellings
	# live in src/viz/main.roc (caps_fields and refusals_for); this compares the
	# number sets across all three spellings — published (caps_fields), refused
	# (refusals_for) and applied (the two directive.range arms) — so widening
	# or narrowing any one alone fails here by name.
	range_parity = Str.trim(sh!("caps=$(grep 'name: \"range\"' src/viz/main.roc | grep -oE '[0-9]+' | LC_ALL=C sort -n | tr '\\n' ' '); enf=$(grep 'not 30/60/90' src/viz/main.roc | grep -oE 'dv.range != [0-9]+' | grep -oE '[0-9]+$' | LC_ALL=C sort -nu | tr '\\n' ' '); app=$(grep -oE 'directive.range == [0-9]+' src/viz/main.roc | grep -oE '[0-9]+$' | LC_ALL=C sort -nu | tr '\\n' ' '); if [ -n \"$caps\" ] && [ \"$caps\" = \"$enf\" ] && [ \"$caps\" = \"$app\" ]; then echo same; else echo \"caps=$caps enf=$enf app=$app\"; fi"))
	check!("the published range set equals the enforced range set (${range_parity})", range_parity == "same")?
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_capabilities (key TEXT PRIMARY KEY, value TEXT NOT NULL);")
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_views (id INTEGER PRIMARY KEY, name TEXT NOT NULL);")
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_fields (field TEXT PRIMARY KEY, kind TEXT NOT NULL, accepts TEXT NOT NULL);")
	_ = sql!(ctx.db, "INSERT INTO viz_capabilities (key, value) VALUES ('protocol','1'),('staleness_seconds','600'),('published_at',datetime('now'));")
	_ = sql!(ctx.db, "INSERT INTO viz_views (id, name) VALUES (0,'form-board'),(1,'power');")
	_ = sql!(ctx.db, "INSERT INTO viz_fields (field, kind, accepts) VALUES ('view','integer','0..7');")
	check!("viz serves the published protocol as a NUMBER", strjq!(ctx, ["viz"], ".data.protocol | tojson") == "1")?
	check!("...and the staleness as one", strjq!(ctx, ["viz"], ".data.staleness_seconds | tojson") == "600")?
	check!("...every view row, id-ordered", strjq!(ctx, ["viz"], "[.data.views[] | (.id | tostring) + \":\" + .name] | join(\",\")") == "0:form-board,1:power")?
	check!("...and the field row verbatim", strjq!(ctx, ["viz"], ".data.fields[0] | .name + \"/\" + .kind + \"/\" + .accepts") == "view/integer/0..7")?
	# the focus row, judged for the reader. Absent first: no table yet.
	check!("viz reports no focus when the window never wrote one", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.age_seconds | tostring)") == "false/false/-1")?
	check!("...and its human screen says so in words, and names a request as one", Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "focus: none - the window is not open") and Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "window protocol 1, published ") and !(Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "bus protocol")))?
	_ = sql!(ctx.db, "INSERT INTO viz_capabilities (key, value) VALUES ('focus_staleness_seconds','90');")
	check!("...and the focus staleness the window published, as a number", strjq!(ctx, ["viz"], ".data.focus_staleness_seconds | tojson") == "90")?
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER);")
	_ = sql!(ctx.db, "INSERT INTO viz_focus (id, updated_at, view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id) VALUES (1, datetime('now'), 2, 90, NULL, '2099-01-02', NULL, 4242, NULL);")
	check!("a row written just now is present and live, with its ids", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.trace_id | tostring) + \"/\" + (.ghost_id | tostring) + \"/\" + .trace_day") == "true/true/4242/-1/2099-01-02")?
	check!("...and its age is seconds, not minutes", sfloat(strjq!(ctx, ["viz"], ".data.focus.age_seconds")) < 30.0)?
	# the row names more than the session: the table's open panel day,
	# the trace's sport filter and the career family travel with it, read
	# empty from a table a window from before the columns created, and served
	# beside the ids once written
	check!("a focus table from before the identity columns reads them empty, the row still present", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.detail_day | tojson) + \"/\" + (.sport | tojson) + \"/\" + (.family | tojson)") == "true/\"\"/\"\"/\"\"")?
	_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN detail_day TEXT; ALTER TABLE viz_focus ADD COLUMN sport TEXT; ALTER TABLE viz_focus ADD COLUMN family TEXT; UPDATE viz_focus SET detail_day = '2099-01-02', sport = 'Ride', family = 'Rowing';")
	check!("...and once the window writes them they are served beside the ids", strjq!(ctx, ["viz"], ".data.focus | .detail_day + \"/\" + .sport + \"/\" + .family + \"/\" + (.trace_id | tostring)") == "2099-01-02/Ride/Rowing/4242")?
	# the session the map's card is up for, read -1 from a table without its
	# column and served once the window writes it
	check!("a focus table without map_id reads it -1", strjq!(ctx, ["viz"], ".data.focus.map_id | tostring") == "-1")?
	_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN map_id INTEGER; UPDATE viz_focus SET map_id = 777;")
	check!("...and once the window writes it the card's session is served", strjq!(ctx, ["viz"], ".data.focus.map_id | tostring") == "777")?
	_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now', '-1000 seconds');")
	check!("a row older than the focus staleness is present but not live", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring)") == "true/false")?
	# the boundary is inclusive. The write stamps one clock and the read
	# computes the age from another, across a process spawn, so 89 s leaves
	# one second for the wall clock to tick between them; 1000 s above
	# already pins the far side, and 90 exactly would flake, never lie
	_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now', '-89 seconds');")
	check!("a row one second inside the staleness boundary is still live", strjq!(ctx, ["viz"], ".data.focus.live | tostring") == "true")?
	# a table a window from before the id columns created still reads: the
	# row is present, its ids unknown, never reported absent
	_ = sql!(ctx.db, "ALTER TABLE viz_focus DROP COLUMN trace_id;")
	_ = sql!(ctx.db, "ALTER TABLE viz_focus DROP COLUMN ghost_id;")
	_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now');")
	check!("a focus table without the id columns is present and live with ids -1", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.trace_id | tostring)") == "true/true/-1")?
	_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN trace_id INTEGER;")
	_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN ghost_id INTEGER;")
	_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = 'not a timestamp';")
	check!("a row with no readable timestamp is present, not live, age -1", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.age_seconds | tostring)") == "true/false/-1")?
	_ = sql!(ctx.db, "DELETE FROM viz_focus;")
	check!("a cleared row - the window quit - reads as no focus", strjq!(ctx, ["viz"], ".data.focus.present | tostring") == "false")?
	_ = sql!(ctx.db, "DROP TABLE viz_focus;")
	# the NAMES the window publishes equal the directive columns the bus DDL
	# creates (the CREATE TABLE and every ADD COLUMN in core.Bus), minus the
	# row's own bookkeeping (id, created_at, consumed, status, error, applied_at,
	# result), in both directions, so a column added to the DDL and not
	# published fails here. Not pinned: the
	# accepts text (prose), and whether update!'s resolver acts on a field. An
	# empty extraction fails rather than matching empty against empty.
	field_parity = Str.trim(sh!("pub=$(awk '/^caps_fields = \\[/{p=1} p{print} p&&/\\]/{exit}' src/viz/main.roc | grep -oE 'name: \"[a-z_]+\"' | sed 's/name: \"//; s/\"//' | LC_ALL=C sort -u | tr '\\n' ' '); q=$({ grep 'CREATE TABLE IF NOT EXISTS viz_directives (' src/core/Bus.roc | sed 's/.*viz_directives (//; s/)[^)]*$//' | tr ',' '\\n' | awk '{print $1}'; grep -oE 'ALTER TABLE viz_directives ADD COLUMN [a-z_]+' src/core/Bus.roc | awk '{print $NF}'; } | grep -vxE 'id|created_at|consumed|status|error|applied_at|result' | LC_ALL=C sort -u | tr '\\n' ' '); if [ -n \"$pub\" ] && [ \"$pub\" = \"$q\" ]; then echo same; else echo \"pub=$pub q=$q\"; fi"))
	check!("the published field names equal the columns the poll reads (${field_parity})", field_parity == "same")?
	# the accepts text of every field is prose the binary never reads, so each
	# claim it makes that the code also makes is compared across the two
	# spellings, as the range set is above. The view bound: accepts says
	# 0..N, refusals_for refuses above N, caps_views lists 0..N.
	view_parity = Str.trim(sh!("acc=$(grep 'name: \"view\"' src/viz/main.roc | grep -oE '0\\.\\.[0-9]+' | grep -oE '[0-9]+$'); enf=$(grep -oE 'dv\\.view > [0-9]+' src/viz/main.roc | grep -oE '[0-9]+$'); lst=$(grep -oE 'caps_views = List\\.map\\(\\[[^]]*\\]' src/viz/main.roc | grep -oE '[0-9]+' | tail -1); if [ -n \"$acc\" ] && [ \"$acc\" = \"$enf\" ] && [ \"$acc\" = \"$lst\" ]; then echo same; else echo \"acc=$acc enf=$enf list=$lst\"; fi"))
	check!("the published view bound equals the refused bound and the listed views (${view_parity})", view_parity == "same")?
	# each day and id field names WHERE a value must exist - the form-board
	# series or the trace picker - and its refusal names the same place. The
	# accepts side reads the FIRST of the two nouns it finds, so an accepts
	# string must name only the place its value lives in, never both.
	noun_parity = Str.trim(sh!("out=''; for f in cursor_day trace_day ghost_day trace_id ghost_id; do a=$(grep \"name: \\\"$f\\\"\" src/viz/main.roc | grep -oE 'series|picker' | head -1); r=$(grep -oE \"\\\"$f [$][{][^\\\"]*not in the (series|picker)\" src/viz/main.roc | grep -oE '(series|picker)$' | head -1); if [ -z \"$a\" ] || [ \"$a\" != \"$r\" ]; then out=\"$out $f:$a/$r\"; fi; done; if [ -z \"$out\" ]; then echo same; else echo \"$out\"; fi"))
	check!("every day and id field's accepts names the place its refusal names (${noun_parity})", noun_parity == "same")?
	# an id takes precedence over a day: both id accepts say so, and in both
	# resolvers the id branch is tried before the day branch
	prec_parity = Str.trim(sh!("ti=$(grep -nE 'directive\\.trace_id >= 0\\)? \\(sel_for_id' src/viz/main.roc | cut -d: -f1); td=$(grep -nE 'directive\\.trace_day != \"\"\\)? \\(sel_for_day' src/viz/main.roc | cut -d: -f1); gi=$(grep -nE 'directive\\.ghost_id >= 0\\)? \\(ghost_for_id' src/viz/main.roc | cut -d: -f1); gd=$(grep -nE 'directive\\.ghost_day != \"\"\\)? \\(ghost_for_day' src/viz/main.roc | cut -d: -f1); pr=$(grep -cE 'name: \"(trace_id|ghost_id)\".*precedence' src/viz/main.roc); if [ -n \"$ti\" ] && [ -n \"$gi\" ] && [ \"$ti\" -lt \"$td\" ] && [ \"$gi\" -lt \"$gd\" ] && [ \"$pr\" = 2 ]; then echo same; else echo \"ti=$ti td=$td gi=$gi gd=$gd precedence=$pr\"; fi"))
	check!("an id resolves before a day in both resolvers, and both id accepts say so (${prec_parity})", prec_parity == "same")?
	# 'none' dismisses: both ghost accepts say so, the resolver has the
	# branch, and every ghost refusal segment stands down on it. A segment opens
	# with `(if (dv.ghost_...` on one line, or `(` alone with `if dv.ghost_... {`
	# on the next when its branch is a block; the pattern takes both. The six
	# segments are pinned, so a layout the pattern misses fails here rather than
	# shrinking both counts together.
	none_parity = Str.trim(sh!("na=$(grep -cE \"name: \\\"ghost_(day|id)\\\".*'none'\" src/viz/main.roc); nr=$(grep -c 'directive.ghost_day == \"none\"' src/viz/main.roc); m=$(grep -cE '(\\(|^[[:space:]]*)if \\(?dv\\.ghost_(id >= 0|day != \"\")' src/viz/main.roc); g=$(grep -E '(\\(|^[[:space:]]*)if \\(?dv\\.ghost_(id >= 0|day != \"\")' src/viz/main.roc | grep -c '!= \"none\"'); if [ \"$na\" = 2 ] && [ \"$nr\" = 1 ] && [ \"$m\" = 6 ] && [ \"$m\" = \"$g\" ]; then echo same; else echo \"accepts=$na resolver=$nr segments=$m guarded=$g\"; fi"))
	check!("'none' dismisses in the accepts, the resolver, and every ghost refusal segment (${none_parity})", none_parity == "same")?
	# the directive history, newest first, capped at ten: an agent reads its
	# outcome from the payload rather than from the table. No table, or a
	# table with no rows, is an empty list, not a refusal.
	check!("viz history is empty before the window ever created the table", strjq!(ctx, ["viz"], ".data.history | length") == "0")?
	_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, capture TEXT, result TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, applied_at TEXT, trace_id INTEGER, ghost_id INTEGER);")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, trace_id, consumed, status, error, applied_at) VALUES (2, 1, 1, 'applied_partial', 'trace_id 1 not in the picker', datetime('now'));")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (0);")
	check!("history lists newest first with status, error and ids", strjq!(ctx, ["viz"], "[.data.history[] | (.id | tostring) + \":\" + .status + \":\" + .error + \":\" + (.trace_id | tostring)] | join(\",\")") == "2:pending::-1,1:applied_partial:trace_id 1 not in the picker:1")?
	check!("...and applied_at is a string, empty until the frame reports", strjq!(ctx, ["viz"], "[.data.history[] | (.applied_at | length > 0 | tostring)] | join(\",\")") == "false,true")?
	# a capture travels with its directive: history carries what was asked and
	# the file the window wrote, and `captures` lists only the directives that
	# asked for one, newest first, so an agent reads a file path without
	# scanning the table
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, capture, consumed, status, result, applied_at) VALUES (1, 'png', 1, 'applied', 'captures/power.png', datetime('now'));")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (capture, consumed, status, error, applied_at) VALUES ('webm_stop', 1, 'applied_partial', 'capture webm_stop: no recording is running', datetime('now'));")
	check!("history carries each directive's capture and result, empty for the rest", strjq!(ctx, ["viz"], "[.data.history[] | .capture + \"=\" + .result] | join(\",\")") == "webm_stop=,png=captures/power.png,=,=")?
	check!("captures lists only the directives that asked for one, newest first, with status, error and result", strjq!(ctx, ["viz"], "[.data.captures[] | (.id | tostring) + \":\" + .capture + \":\" + .status + \":\" + .result + \":\" + .error] | join(\",\")") == "4:webm_stop:applied_partial::capture webm_stop: no recording is running,3:png:applied:captures/power.png:")?
	# the field the window publishes for it names the three kinds the bus
	# vocabulary holds; the parity pin below keeps the field itself beside the
	# column the poll reads, this keeps its accepts beside Bus.capture_kinds
	cap_accepts = Str.trim(sh!("grep 'name: \"capture\"' src/viz/main.roc | grep -oE \"'(png|webm_start|webm_stop)'\" | LC_ALL=C sort -u | tr -d \"'\" | tr '\\n' ' '"))
	cap_kinds = Str.trim(sh!("grep -oE 'capture_kinds = \\[[^]]*\\]' src/core/Bus.roc | grep -oE '\"[a-z_]+\"' | tr -d '\"' | LC_ALL=C sort -u | tr '\\n' ' '"))
	check!("the capture field's accepts names every kind the bus vocabulary holds (${cap_accepts}| ${cap_kinds})", !Str.is_empty(cap_kinds) and cap_accepts == cap_kinds)?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (0),(0),(0),(0),(0),(0),(0),(0),(0),(0),(0);")
	check!("history is capped at ten and keeps the newest", strjq!(ctx, ["viz"], "(.data.history | length | tostring) + \"/\" + (.data.history[0].id | tostring)") == "10/15")?
	# a hostile row - text where an integer belongs, which a raw INSERT can
	# write - keeps its id and every readable field and erases nothing
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES ('banana');")
	check!("a directive with text in an integer column still lists, that field -1, the nine around it intact", strjq!(ctx, ["viz"], "(.data.history | length | tostring) + \"/\" + (.data.history[0] | (.id | tostring) + \":\" + (.view | tostring) + \":\" + .status)") == "10/16:-1:pending")?
	# a table with the id columns but not yet the capture columns - a bus
	# the previous build's window created, read before anything migrates
	# it - keeps its ids rather than reading them as unknown
	_ = sql!(ctx.db, "ALTER TABLE viz_directives DROP COLUMN capture;")
	_ = sql!(ctx.db, "ALTER TABLE viz_directives DROP COLUMN result;")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, trace_id) VALUES (2, 4242);")
	check!("a directive table with ids but no capture column lists its ids, capture empty", strjq!(ctx, ["viz"], ".data.history[0] | (.id | tostring) + \":\" + (.trace_id | tostring) + \":\" + .capture + \":\" + .result") == "17:4242::")?
	# a table from before the id columns: the history still lists, ids -1
	_ = sql!(ctx.db, "ALTER TABLE viz_directives DROP COLUMN trace_id;")
	_ = sql!(ctx.db, "ALTER TABLE viz_directives DROP COLUMN ghost_id;")
	check!("a directive table without the id columns still lists its rows, ids -1", strjq!(ctx, ["viz"], "(.data.history | length | tostring) + \"/\" + ([.data.history[] | .trace_id] | unique | tostring) + \"/\" + (.data.history[0].id | tostring)") == "10/[-1]/17")?
	check!("viz payload conforms to its schema", Str.is_empty(Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz | jq '.data' | jq -r --slurpfile schema schemas/v3/viz.json -f tools/validate.jq 2>&1"))))?
	# a HALF-written publish — tables present, scalars gone — must refuse the
	# same way as no publish at all: protocol 0 is not a protocol
	_ = sql!(ctx.db, "DELETE FROM viz_capabilities;")
	check!("a publish with no scalars refuses with the same code", strjq!(ctx, ["viz"], ".error.code") == "no_viz_capabilities")?
	# leave no trace: later passes assert against the window-never-ran state
	_ = sql!(ctx.db, "DROP TABLE viz_capabilities;")
	_ = sql!(ctx.db, "DROP TABLE viz_views;")
	_ = sql!(ctx.db, "DROP TABLE viz_fields;")
	Ok({})
}

# The directive lifecycle, headless: `stride viz tick` runs the window's
# poll-and-mark cycle through the same core.Bus statements, so every state
# ADR 0015 promises - stale, superseded, pending-until-reported, applied -
# is driven here without a window. The sentinel that migrates an existing
# database is exercised on purpose: it has failed once.
b_viz_tick! : Ctx => Try({}, _)
b_viz_tick! = |ctx| {
	# a database that predates the bus: the tick creates it, and finds nothing
	_ = sql!(ctx.db, "DROP TABLE IF EXISTS viz_directives; DROP TABLE IF EXISTS viz_focus;")
	check!("tick on a database with no bus creates it and finds nothing", strjq!(ctx, ["viz", "tick"], ".data | (.found | tostring) + \"/\" + (.acked | tostring) + \"/\" + .status") == "false/false/none")?
	cols = sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_directives');")
	check!("...and the tables it created carry every column the migration adds (${Str.trim(cols)})", Str.contains(cols, "capture") and Str.contains(cols, "result") and Str.contains(cols, "trace_id") and Str.contains(cols, "ghost_id") and Str.contains(cols, "applied_at"))?
	# the sentinel: a bus from a window that predates the id columns is
	# migrated by the next tick, not skipped as already migrated
	_ = sql!(ctx.db, "DROP TABLE viz_directives; DROP TABLE viz_focus;")
	_ = sql!(ctx.db, "CREATE TABLE viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, applied_at TEXT);")
	_ = sql!(ctx.db, "CREATE INDEX viz_directives_pending ON viz_directives (id) WHERE consumed = 0;")
	_ = sql!(ctx.db, "CREATE TABLE viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT);")
	_ = strjq!(ctx, ["viz", "tick"], ".data.found")
	cols2 = sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_directives');")
	fcols = sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_focus');")
	check!("a bus from before the id columns gains them on the next tick, both tables", Str.contains(cols2, "capture") and Str.contains(cols2, "result") and Str.contains(cols2, "trace_id") and Str.contains(cols2, "ghost_id") and Str.contains(fcols, "trace_id") and Str.contains(fcols, "ghost_id") and Str.contains(fcols, "detail_day") and Str.contains(fcols, "sport") and Str.contains(fcols, "family") and Str.contains(fcols, "curve_family") and Str.contains(fcols, "curve_short") and Str.contains(fcols, "map_id") and Str.contains(cols2, " family") and Str.contains(cols2, " short"))?
	# a focus table the previous builds created - every column through the
	# ids, none of the identity columns - gains all four on the next tick
	_ = sql!(ctx.db, "ALTER TABLE viz_focus DROP COLUMN curve_family; ALTER TABLE viz_focus DROP COLUMN family; ALTER TABLE viz_focus DROP COLUMN sport; ALTER TABLE viz_focus DROP COLUMN detail_day;")
	fcols1 = Str.concat(" ", Str.trim(sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_focus');")))
	check!("...the four are gone before the tick runs, so the gain below is the migration's", Str.contains(fcols1, " trace_id") and !Str.contains(fcols1, " detail_day") and !Str.contains(fcols1, " sport") and !Str.contains(fcols1, " family") and !Str.contains(fcols1, " curve_family"))?
	_ = strjq!(ctx, ["viz", "tick"], ".data.found")
	fcols2 = Str.concat(" ", Str.trim(sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_focus');")))
	check!("a focus table with the ids but none of the identity columns gains all four on the next tick", Str.contains(fcols2, " trace_id") and Str.contains(fcols2, " detail_day") and Str.contains(fcols2, " sport") and Str.contains(fcols2, " family") and Str.contains(fcols2, " curve_family"))?
	# stale: a row older than the window closes as stale, applied by nobody,
	# and a fresh row beside it is the winner
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, created_at) VALUES (3, datetime('now', '-1 hour'));")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, range, trace_day, trace_id) VALUES (2, 60, '2099-01-02', 4242);")
	check!("a fresh row wins over a stale one and is applied with every field", strjq!(ctx, ["viz", "tick"], ".data | (.found | tostring) + \"/\" + .status + \"/\" + (.view | tostring) + \"/\" + (.range | tostring) + \"/\" + .trace_day + \"/\" + (.trace_id | tostring)") == "true/applied/2/60/2099-01-02/4242")?
	check!("...the stale row closed as stale, with its age named", Str.trim(sql!(ctx.db, "SELECT status || '|' || error FROM viz_directives WHERE view = 3;")) == "stale|older than 600 seconds when read")?
	check!("...and the winner closed as applied with an applied_at stamp", Str.trim(sql!(ctx.db, "SELECT status || '|' || (applied_at IS NOT NULL) || '|' || consumed FROM viz_directives WHERE view = 2;")) == "applied|1|1")?
	# supersede: two fresh rows, the newest wins, the older closes as superseded
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (4);")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (5);")
	check!("the newest of two fresh rows wins", strjq!(ctx, ["viz", "tick"], ".data.view") == "5")?
	check!("...and the older closed as superseded", Str.trim(sql!(ctx.db, "SELECT status FROM viz_directives WHERE view = 4;")) == "superseded")?
	# a human tick names the request, and only the fields its row set
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (9);")
	tick_human = stride_human!(ctx.bin, ctx.home, ["viz", "tick"])
	check!("a human tick names the request and only the fields it set, never a -1 id (${tick_human})", Str.contains(tick_human, "tick: request ") and Str.contains(tick_human, " applied (view 9)") and !(Str.contains(tick_human, "-1")))?
	# the power view's curve: a directive naming any sport family's head, or
	# pace: and a sport whose effort is its pace, passes the vocabulary - the
	# headless tick holds no data, so whether the athlete has that curve is
	# the window's judgement - and anything else is refused by name
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, family) VALUES (1, 'Rowing');")
	check!("a directive naming a curve family is applied with it", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .family") == "applied/Rowing")?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, family) VALUES (1, 'pace:TrailRun');")
	check!("...a pace key over a pace sport is applied with it", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .family") == "applied/pace:TrailRun")?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, family) VALUES (1, 'Bike');")
	check!("...and a family outside the vocabulary is refused by name", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .error") == "applied_partial/family Bike not a sport family or pace:<sport>")?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, family) VALUES (1, 'pace:Ride');")
	check!("...as is a pace key over a sport whose speed is not its effort", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .error") == "applied_partial/family pace:Ride not a pace sport")?
	# the power view's short rungs: the view folds none, so a directive's
	# short is refused by name whatever its value, and the tick still echoes
	# what was asked
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, short) VALUES (1, 1);")
	check!("a directive asking for the short rungs is refused by name, its value echoed", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + (.short | tostring) + \"/\" + .error") == "applied_partial/1/short 1 refused: the power view shows no duration under 5 minutes")?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, short) VALUES (1, 0);")
	check!("...and so is one folding them", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .error") == "applied_partial/short 0 refused: the power view shows no duration under 5 minutes")?
	# pending until reported: a cycle that does not ack leaves the winner
	# pending, and the next cycle returns the SAME row - a crash between
	# apply and report retries rather than loses the directive
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (6);")
	first = strjq!(ctx, ["viz", "tick", "--no-ack"], ".data | (.id | tostring) + \"/\" + .status + \"/\" + (.acked | tostring)")
	check!("an unacked cycle leaves the winner pending (${first})", Str.ends_with(first, "/pending/false"))?
	second = strjq!(ctx, ["viz", "tick", "--no-ack"], ".data | (.id | tostring) + \"/\" + .status + \"/\" + (.acked | tostring)")
	check!("...and the next cycle returns the same row again", first == second)?
	check!("...still pending in the table", Str.trim(sql!(ctx.db, "SELECT status || '|' || consumed FROM viz_directives WHERE view = 6;")) == "pending|0")?
	check!("...until a cycle acks it", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + (.acked | tostring)") == "applied/true")?
	# the nothing-pending fast path after everything is closed
	check!("with every row closed a tick finds nothing", strjq!(ctx, ["viz", "tick"], ".data.found") == "false")?
	# a capture needs a frame, which the tick has not: a valid kind is refused
	# by name, a misspelt one with the vocabulary, and the mark records the
	# refusal with no file
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, capture) VALUES (1, 'png');")
	check!("the headless tick refuses a capture by name and marks the row partial with no file", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .capture + \"/\" + .error") == "applied_partial/png/capture png refused: the headless tick has no window to capture" and Str.trim(sql!(ctx.db, "SELECT status || '|' || COALESCE(error, '') || '|' || COALESCE(result, 'NULL') FROM viz_directives WHERE capture = 'png';")) == "applied_partial|capture png refused: the headless tick has no window to capture|NULL")?
	_ = sql!(ctx.db, "INSERT INTO viz_directives (capture) VALUES ('gif');")
	check!("...and a kind outside the vocabulary is refused with the vocabulary", strjq!(ctx, ["viz", "tick"], ".data.error") == "capture gif not png/webm_start/webm_stop")?
	# a winner left pending that ages past the window before any cycle acks
	# it is retired by the next cycle's sweep, which runs before the winner
	# select, so no mark ever reaches it. (The mark's own consumed = 0 guard
	# is not reached by a single sequential executor; it exists for a
	# concurrent closer, which this harness does not construct.)
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (7);")
	_ = strjq!(ctx, ["viz", "tick", "--no-ack"], ".data.found")
	_ = sql!(ctx.db, "UPDATE viz_directives SET created_at = datetime('now', '-1 hour') WHERE view = 7;")
	check!("a pending row that went stale before its ack is swept, not applied, by the next cycle", strjq!(ctx, ["viz", "tick"], ".data.found") == "false" and Str.trim(sql!(ctx.db, "SELECT status FROM viz_directives WHERE view = 7;")) == "stale")?
	# a hostile row - a non-integer in an INTEGER column, which affinity
	# stores as text - is consumed field by field as the window consumes it,
	# never wedging the lifecycle for one executor and not the other
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view, trace_day) VALUES ('banana', '2099-02-03');")
	check!("a row with an unreadable field is consumed with that field unset, not a crash", strjq!(ctx, ["viz", "tick"], ".data | (.found | tostring) + \"/\" + .status + \"/\" + (.view | tostring) + \"/\" + .trace_day") == "true/applied/-1/2099-02-03")?
	# the payload echoes the row read into memory; the table says whether the
	# mark reached THAT row
	check!("...and the table agrees the hostile row was the one marked", Str.trim(sql!(ctx.db, "SELECT status || '|' || consumed FROM viz_directives WHERE trace_day = '2099-02-03';")) == "applied|1")?
	# a write that does not land is an error, never a cycle reported as
	# done: a trigger refuses the mark, and the tick must say so, exit 1,
	# and leave the row pending for a cycle that can write
	_ = sql!(ctx.db, "CREATE TRIGGER no_ack BEFORE UPDATE ON viz_directives WHEN NEW.status = 'applied' BEGIN SELECT RAISE(ABORT, 'mark refused'); END;")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (10);")
	check!("a mark the database refuses is an error envelope, not an applied payload", strjq!(ctx, ["viz", "tick"], ".error.code") == "database_error")?
	check!("...and the row it could not mark stays pending", Str.trim(sql!(ctx.db, "SELECT status || '|' || consumed FROM viz_directives WHERE view = 10;")) == "pending|0")?
	_ = sql!(ctx.db, "DROP TRIGGER no_ack;")
	check!("...until a cycle that can write marks it", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + (.view | tostring)") == "applied/10")?
	# two executors on one table: another closer taking the winner between
	# this cycle's select and its mark leaves the mark matching no row. A
	# trigger on the supersede plays that closer deterministically; the
	# cycle must report that it lost the race, never a write it did not make
	_ = sql!(ctx.db, "CREATE TRIGGER racer AFTER UPDATE OF status ON viz_directives WHEN NEW.status = 'superseded' BEGIN UPDATE viz_directives SET consumed = 1, status = 'applied', applied_at = 'by the other executor' WHERE consumed = 0 AND id = (SELECT MAX(id) FROM viz_directives WHERE consumed = 0); END;")
	_ = sql!(ctx.db, "INSERT INTO viz_directives (view) VALUES (11); INSERT INTO viz_directives (view) VALUES (12);")
	check!("a winner another executor closed first is reported as raced, not applied", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + (.acked | tostring) + \"/\" + (.view | tostring)") == "raced/false/12")?
	check!("...and the table carries the other executor's mark, untouched by this cycle", Str.trim(sql!(ctx.db, "SELECT status || '|' || applied_at FROM viz_directives WHERE view = 12;")) == "applied|by the other executor")?
	_ = sql!(ctx.db, "DROP TRIGGER racer;")
	check!("viz tick payload conforms to its schema", Str.is_empty(Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz tick | jq '.data' | jq -r --slurpfile schema schemas/v3/viz-tick.json -f tools/validate.jq"))))?
	_ = sql!(ctx.db, "DROP TABLE viz_directives; DROP TABLE viz_focus;")
	Ok({})
}

b_doctor! : Ctx => Try({}, _)
b_doctor! = |ctx| {
	check!("doctor activities > 0", sfloat(strjq!(ctx, ["doctor"], ".data.activities")) > 0.0)?
	# the human screen names each scoring step and each dropped sample in
	# words, never the stored model name or an internal term
	doc_human = stride_human!(ctx.bin, ctx.home, ["doctor"])
	check!("doctor names how each load was scored in words", Str.contains(doc_human, "  load scored from:") and Str.contains(doc_human, "implausible heart-rate and power samples dropped (30d)") and !(Str.contains(doc_human, "provenance")) and !(Str.contains(doc_human, "junk")) and !(Str.contains(doc_human, "power_stream:")) and List.is_empty(Words.bare(doc_human)))?
	# the season table names its fit and its intensity split in words
	sea_human = stride_human!(ctx.bin, ctx.home, ["season"])
	check!("season names its fit and intensity split in words", Str.contains(sea_human, "intensity = easy/moderate/hard time %") and Str.contains(sea_human, "fit = how much of the week-to-week scatter") and !(Str.contains(sea_human, "r2")) and !(Str.contains(sea_human, "e/m/h")) and List.is_empty(Words.bare(sea_human)))?
	# The junk-data watchdog. Every assertion selects its OWN field with jq rather than matching the
	# whole report, so a number appearing elsewhere cannot satisfy it by accident.
	# Seeded dated AFTER the fixture activities so they are genuinely the most recent —
	# the streak is a newest-first walk, and rows seeded in the past would prove nothing.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9401,'strapless ride 1','Ride','2099-03-01T10:00:00Z',3600,30000,0);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9402,'strapless ride 2','Ride','2099-03-02T10:00:00Z',3600,30000,0);")
	check!("two strapless rides make a streak of 2", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "2")?
	# a lifting session with no strap sits between them and must NOT reset the streak —
	# strength routinely runs strapless, and counting it would hide the endurance gap
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9403,'lift','WeightTraining','2099-03-03T10:00:00Z',2700,0,0);")
	check!("a strapless lift neither counts nor resets the streak", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "2")?
	# ...and a strapped ride on top resets it to 0
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9404,'strapped ride','Ride','2099-03-04T10:00:00Z',3600,30000,0,140);")
	check!("a strapped ride resets the streak", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "0")?

	# ...and an UNRANKABLE timestamp cannot head that walk — the site where
	# a wrong order is a wrong ANSWER: the streak is a leading-prefix fold over
	# `ORDER BY … LIMIT 200`, so the published number is a function of the order.
	# A strapless row with an impossible time on the newest day sorts to the head
	# and reopens a streak a real strapped ride had closed. The last of the eight
	# sites whose consequence is an answer; of the five unchecked, three have no
	# observable consequence at all (order discarded, fixed-point convergence, or
	# a consumer reading only the date half).
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) SELECT 9405,'strapless impossible time','Ride', substr(start_local,1,10) || 'T37:00:00Z',3600,20000,100 FROM activities WHERE id = 9404;")
	check!("...and an unrankable timestamp cannot head the streak walk and reopen it", strjq!(ctx, ["doctor"], ".data.hr_missing_streak") == "0")?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 9405;")
	# device_watts = 0 is Strava flagging ESTIMATED watts; dated today so it lands in 30d
	est_before = sfloat(strjq!(ctx, ["doctor"], ".data.estimated_power_count_30d"))
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_watts,device_watts) VALUES (9405,'estimated watts','Ride','${ctx.today}T09:00:00Z',3600,30000,0,180,0);")
	est_after = sfloat(strjq!(ctx, ["doctor"], ".data.estimated_power_count_30d"))
	check_near!("an estimated-power ride is counted in 30d", est_after, est_before + 1.0, 0.001)?
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (9401,9402,9403,9404,9405);")
	# junk%: pooled share over the window AND the worst single session, which answer
	# different questions — pooled is the trend, worst is the incident. Counters are
	# written where valid_hr / valid_watts run, so they are seeded directly here rather
	# than by re-analyzing.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9410,'clean','Ride','${ctx.today}T07:00:00Z',3600,30000,0);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9411,'junky','WeightTraining','${ctx.today}T08:00:00Z',600,0,0);")
	# Counts deliberately far larger than anything the fixture's own activities carry, so
	# the pooled figure is dominated by these two and the assertion tests the pooling rule
	# rather than whatever the rest of the fixture happens to contribute.
	# 9410: 100k of 1M HR samples dropped (10%). 9411: 100k of 200k dropped (50%).
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,hr_samples_total,hr_samples_dropped,watts_samples_total,watts_samples_dropped,metrics_rev) VALUES (9410,1000000,100000,0,0,0);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,hr_samples_total,hr_samples_dropped,watts_samples_total,watts_samples_dropped,metrics_rev) VALUES (9411,200000,100000,0,0,0);")
	# pooled = 200k dropped / 1.2M total = 16.67%. A per-session MEAN would give 30% —
	# the assertion fails against that, which is the whole point of choosing pooled.
	check_near!("junk pct pools across the window", sfloat(strjq!(ctx, ["doctor"], ".data.junk_filtered_pct_30d")), 16.667, 0.5)?
	# worst session = 100/200 = 50%, which pooling alone would have hidden
	check_near!("worst session is reported separately", sfloat(strjq!(ctx, ["doctor"], ".data.junk_worst_session_pct_30d")), 50.0, 0.05)?
	_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (9410,9411);")
	_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (9410,9411);")
	check!("doctor rated 1", strjq!(ctx, ["doctor"], ".data.rated") == "1")?
	check!("doctor strength_unrated 0", strjq!(ctx, ["doctor"], ".data.strength_unrated") == "0")?
	check!("doctor scored_by session_rpe 1", strjq!(ctx, ["doctor"], "[.data.scored_by[] | select(.model==\"session_rpe\") | .n] | add // 0") == "1")?
	check!("doctor conf_high >= 1", sfloat(strjq!(ctx, ["doctor"], ".data.conf_high")) >= 1.0)?
	check!("doctor conf_medium >= 1", sfloat(strjq!(ctx, ["doctor"], ".data.conf_medium")) >= 1.0)?
	ch = strjq!(ctx, ["doctor"], ".data.conf_high")
	# This must enumerate EVERY rung the code maps to `high`, including rtss: a
	# rung missing from this list leaves the mapping free to drop it.
	powr = strjq!(ctx, ["doctor"], "[.data.scored_by[] | select(.model==\"power_stream\" or .model==\"weighted_watts\" or .model==\"avg_watts\" or .model==\"rtss\") | .n] | add // 0")
	check!("conf_high == every rung mapped to high", ch == powr)?
	# The guard is only as strong as the rungs that EXIST when it runs: a rung
	# with zero rows leaves both sides of the equality unchanged, so dropping it
	# from the mapping is invisible. That is an ordering property, not a fixture
	# property — a rung is uncovered whenever the body seeding it runs after
	# b_doctor!. Pin the coverage so a reorder that re-hides a rung fails HERE
	# rather than silently weakening the check above.
	covered = strjq!(ctx, ["doctor"], "[.data.scored_by[] | select(.n > 0) | .model] | sort | join(\",\")")
	check!("every power rung the mapping names exists by the time doctor measures it", Str.contains(covered, "power_stream") and Str.contains(covered, "weighted_watts") and Str.contains(covered, "avg_watts") and Str.contains(covered, "rtss"))?
	check!("doctor reports sports with a DERIVED ftp", sfloat(strjq!(ctx, ["doctor"], ".data.ftp_derived_sports")) >= 1.0)?
	check!("doctor zones_set true", strjq!(ctx, ["doctor"], ".data.zones_set") == "true")?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])
	check!("valid tz time_ok", strjq!(ctx, ["doctor"], ".data.time_ok") == "true")?
	dtime = strjq!(ctx, ["doctor"], ".data.time")
	check!("a valid tz is reported DST-aware", Str.contains(dtime, ctx.tz) and Str.contains(dtime, "DST-aware"))?
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", "Not/ARealZone"])
	check!("bad tz not ok", strjq!(ctx, ["doctor"], ".data.time_ok") == "false")?
	check!("bad tz shows UNKNOWN", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "UNKNOWN"))?
	# an empty value and an absent row are the SAME state — Db.roc collapses both
	# to NoTz. That equivalence was assumed elsewhere and asserted nowhere; on
	# main this write was the LAST statement of the body, leaking the blank zone
	# into every scenario after it. Staged with SQL rather than `config set
	# timezone ""` (now refused for every key class): the equivalence is
	# about how Db.roc READS the column, and an older stride or a restored
	# database can still hold an empty cell.
	_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('timezone', '');")
	check!("empty timezone is the absent state, not an invalid one", strjq!(ctx, ["doctor"], ".data.time_ok") == "true" and Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "UTC"))?
	# restore before returning: three scenarios run after this one, and leaving the zone
	# blank -- or on the unresolvable name set just above, which also resolves to UTC --
	# hands them a binary on a different clock than the harness, a trap for any
	# date-sensitive check appended to the suite.
	_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])
	Ok({})
}

# ── estimated watts must not outrank honest fallbacks ──────────
# Twin rides on ctx.d1 (ride 101's derived FTP 190 is in force): identical watts/HR,
# only the device_watts flag differs. NULL (legacy rows, CSV imports) = measured;
# 0 = Strava's estimate, which must fall through to the HR rung.
b_device_watts! : Ctx => Try({}, _)
b_device_watts! = |ctx| {
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_watts,avg_hr,device_watts) VALUES (401,'estimated ride','Ride','${ctx.d1}T12:00:00Z',3600,200,150,0);")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_watts,avg_hr) VALUES (402,'meterless-flag ride','Ride','${ctx.d1}T14:00:00Z',3600,200,150);")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("estimated watts fall through to HR", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=401;")) == "hr_avg")?
	check!("NULL device_watts still scores as measured", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=402;")) == "avg_watts")?
	# an estimated-watts STREAM is a model's output too: analyze drops it before
	# any power figure, and the session report drops it the same way, so the
	# report's split equals the stored one (both empty) rather than a split of
	# Strava's estimate against the family's FTP. The stream leaves
	# with the check; 401 stays as it was
	_ = seed_power_stream!(ctx.db, 401, 1300, 200)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	rep401 = Str.trim(strjq!(ctx, ["activity", "401"], ".data.power_intensity.hard_s | tostring"))
	# the stored FTP is in the message and the condition: against 0 the ungated
	# report would also find no hard seconds, and the check would say nothing
	st401 = Str.trim(sql!(ctx.db, "SELECT CAST(COALESCE(pi_hard_s, -1) AS INTEGER) || '/' || CAST(ROUND(COALESCE(ftp_used, 0)) AS INTEGER) FROM activity_metrics WHERE activity_id=401;"))
	check!("the session report drops an estimated-watts stream as analyze does, so its split is the stored empty one, against a real FTP (${rep401} vs ${st401})", rep401 == "0" and st401 == "0/190")?
	_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 401;")
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	# one pace-scored activity that SURVIVES to b_doctor!, so the confidence
	# cross-check can guard the rtss rung — b_period_pace! seeds one and deletes
	# it, so the rung is invisible there. A threshold speed needs two sessions
	# of the sport in its window, so the swim has a mate two days
	# earlier. This row is the only guard on 'rtss' in high_models_sql.
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (404,'doctor pace swim mate','Swim',date('${ctx.d1}', '-2 days') || 'T05:00:00Z',1800,2400),(403,'doctor pace swim','Swim','${ctx.d1}T05:00:00Z',1800,2400);")
	_ = seed_pace_stream!(ctx.db, 404, 1300, 1)
	_ = seed_pace_stream!(ctx.db, 403, 1300, 1)
	_ = stride!(ctx.bin, ctx.home, ["analyze"])
	check!("a pace-scored activity survives to doctor", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=403;")) == "rtss")?
	Ok({})
}

# ── human output mode ────────────────────────────────────────────────
b_human! : Ctx => Try({}, _)
b_human! = |ctx| {
	check!("human week all header", Str.contains(stride_human!(ctx.bin, ctx.home, ["week", "all"]), "status"))?
	check!("human activities header", Str.contains(stride_human!(ctx.bin, ctx.home, ["activities"]), "sport"))?
	check!("human load verdict line", Str.contains(stride_human!(ctx.bin, ctx.home, ["load", "7"]), "today: form"))?
	check!("human stats section", Str.contains(stride_human!(ctx.bin, ctx.home, ["stats"]), "ALL TIME"))?
	check!("human activity zones row", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "101"]), "Z1"))?
	# one session's load line names its unit by the rung that scored it: a
	# power ride scores in TSS
	act101 = stride_human!(ctx.bin, ctx.home, ["activity", "101"])
	tss101 = strjq!(ctx, ["activity", "101"], ".data.tss | round")
	check!("a power ride's load line says TSS", strjq!(ctx, ["activity", "101"], ".data.load_model") == "power_stream" and Str.contains(act101, "load   ${tss101} TSS"))?
	check!("human summary banner", Str.contains(stride_human!(ctx.bin, ctx.home, ["summary"]), "stride report"))?
	# `plan` is the priciest read in the suite, so every HUMAN-mode assertion here shares
	# one capture rather than shelling out again — two copies of the same output can drift
	# apart. The JSON-mode checks still invoke it separately: a different output mode
	# cannot reuse this capture. (No count here on purpose — one that says "three
	# assertions" goes stale the next time somebody adds a fourth.)
	plan_h = stride_human!(ctx.bin, ctx.home, ["plan"])
	check!("human plan bundle", Str.contains(plan_h, "OPEN PLAN"))?
	# the 14-day table is a DATE RANGE: a day with nothing on it is information, and week
	# boundaries are drawn as full-width rules
	check!("days with no activity are shown, not skipped over", Str.contains(plan_h, "(no activity)"))?
	# A full-width RULE in the table's own border glyphs, not dotted cells: `···`
	# reads as data, and `progress` uses it to mean a GAP in time.
	# Scoped to the RECENT block and COUNTED: `contains "├────"` is satisfied by
	# every table's header rule, and `!contains "│ ··· │"` never matched because
	# cells are padded — both passed against the dotted version. A ruled table has
	# 2+ mid-borders, a dotted one exactly 1, so >= 2 discriminates; NOT >= 3,
	# because an anchor-Sunday suppresses the first divider and the count drops
	# to 2 — that check would have failed every Sunday in CI.
	# ONE block, header asserted FIRST: splitting on an absent marker returns the
	# whole output, and every assertion below would measure the wrong table.
	check!("the recent-activity section is present", Str.contains(plan_h, "RECENT 14 DAYS"))?
	recent_block = List.last(Str.split_on(plan_h, "RECENT 14 DAYS")).ok_or("")
	rule_count = List.len(Str.split_on(recent_block, "├────")) - 1
	check!("week boundaries are drawn as full-width rules", rule_count >= 2)?
	check!("and no dotted cells remain anywhere in the table", !(Str.contains(recent_block, "···")))?
	# The window has to be as wide as its name. Both the header and the JSON field say 14,
	# so the oldest day rendered is anchor-13 — an inclusive `>= anchor - 14` spans fifteen.
	oldest_in = Str.trim(sql!(ctx.db, "SELECT date(MAX(day), '-13 days') FROM daily_load;"))
	first_out = Str.trim(sql!(ctx.db, "SELECT date(MAX(day), '-14 days') FROM daily_load;"))
	check!("the 14-day table reaches back exactly 13 days", Str.contains(recent_block, oldest_in))?
	check!("and stops there — anchor-14 is outside the window", !(Str.contains(recent_block, first_out)))?
	# ...and the JSON stays a list of REAL activities — no pseudo-rows without an id
	check!("json recent list has no placeholder rows", strjq!(ctx, ["plan"], "[.data.recent_activities_14d[] | select(.id == null or .id == 0)] | length") == "0")?
	# the bundle exists to answer a planning question in ONE call, so its
	# activity rows carry the fields `activities` returns for the same rows —
	# avg_hr above all, since "was that ride actually easy" is an average-HR
	# question. Assert every row carries the full shape, not just the first.
	check!("bundle rows carry the same fields as activities", strjq!(ctx, ["plan"], "[.data.recent_activities_14d[] | select((has(\"avg_hr\") and has(\"np_w\") and has(\"relative_effort\") and has(\"distance_m\")) | not)] | length") == "0")?
	check!("uppercase STRIDE_FORMAT selects JSON", Str.contains(stride_env!(ctx.bin, ctx.home, ["summary"], [("STRIDE_FORMAT", "JSON")]), "\"schema_version\""))?
	Ok({})
}

# ── a reader must never be able to abort a writer ─────────────
# analyze rebuilds daily_load in one transaction. Under the rollback journal that locked
# the whole db, and with busy_timeout 0 a concurrent reader failed instantly — a single
# `stride week` in another terminal killed a running analyze and discarded its work.
# ── review (#640): one Mon-Sun week, every sport, beside the payloads it
# summarizes. A week two weeks back carries its own seeds: a ride and a run that
# complete planned sessions, a skipped day, an unplanned swim, and a rated lift
# that completes an RPE-targeted session. Every id is explicit and deleted at
# the end, so the planned_sessions rowid sequence later scenarios count on is
# untouched. The totals are asserted against `activities` and `load` on the
# same week, not against seeded numbers, so the fixture's own rows in that week
# cannot make the check pass or fail by coincidence.
b_review! : Ctx => Try({}, _)
b_review! = |ctx| {
	ref = Str.trim(sh!("TZ='${ctx.tz}' date -v-14d +%F 2>/dev/null || TZ='${ctx.tz}' date -d '14 days ago' +%F"))
	mon = Str.trim(sql!(ctx.db, "SELECT date('${ref}', 'weekday 0', '-6 days');"))
	day! = |n| Str.trim(sql!(ctx.db, "SELECT date('${mon}', '+${n} days');"))
	tue = day!("1")
	wed = day!("2")
	thu = day!("3")
	sat = day!("5")
	sun = day!("6")
	_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9701,'review ride','Ride','${mon}T07:00:00Z',3600,30000,0),(9702,'review run','Run','${tue}T07:00:00Z',2400,8000,0),(9704,'review swim','Swim','${thu}T07:00:00Z',1800,1500,0),(9705,'review lift','WeightTraining','${sat}T07:00:00Z',2700,0,0);")
	_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,load_model,z2_s,z4_s,hr_samples_total,metrics_rev) VALUES (9701,60.0,190.0,'power_stream',3000,600,3600,1),(9702,40.0,0.0,'hr_zones',2400,0,2400,1),(9704,30.0,0.0,'hr_zones',1800,0,1800,1),(9705,45.0,0.0,'session_rpe',0,0,0,1);")
	_ = sql!(ctx.db, "INSERT INTO ratings (activity_id,rpe,rated_at) VALUES (9705,6,'2099-01-01T00:00:00Z');")
	_ = sql!(ctx.db, "INSERT INTO planned_sessions (id,created_at,target_date,session_type,detail,rationale,status,skipped_reason,target_literal) VALUES (9801,'2099-01-01','${mon}','endurance','ride','r','open','',NULL),(9802,'2099-01-01','${tue}','endurance','run','r','open','','1x40:00@Z2'),(9803,'2099-01-01','${wed}','endurance','ride','r','skipped','sick',NULL),(9805,'2099-01-01','${sat}','strength','lift','r','open','','1x45:00@RPE6');")
	_ = stride!(ctx.bin, ctx.home, ["complete", "9801", "9701"])
	zone_in = strjq!(ctx, ["complete", "9802", "9702"], ".data.zone_in_s")
	_ = stride!(ctx.bin, ctx.home, ["complete", "9805", "9705"])
	rv! = |filter| strjq!(ctx, ["review", mon], filter)
	check!("review conforms to its schema", validate_schema!(ctx, "review ${mon}", "review") == "")?
	check!("review names the Monday of the week holding any of its days", strjq!(ctx, ["review", thu], ".data.week_start") == mon and rv!(".data.week_end") == sun)?
	check!("review lists seven days, Monday first", rv!("[(.data.days | length), .data.days[0].day] | @tsv") == "7\t${mon}")?
	check!("review carries each seeded session with its status", rv!("[.data.sessions[] | select(.id >= 9801 and .id <= 9805) | \"\\(.id):\\(.status)\"] | join(\",\")") == "9801:done,9802:done,9803:skipped,9805:done")?
	check!("review's zone execution is what complete reported (got ${zone_in})", zone_in == "2400" and rv!(".data.sessions[] | select(.id == 9802) | [.execution.exec_known, .execution.zone_in_s] | @tsv") == "true\t2400")?
	check!("review prices the RPE target and reads its rating", rv!(".data.sessions[] | select(.id == 9805) | [.planned_load, .planned_load_known, .execution.rpe_actual] | @tsv") == "45\ttrue\t6")?
	check!("a skipped session has no execution to measure", rv!(".data.sessions[] | select(.id == 9803) | [.execution.exec_known, .execution.exec_reason] | @tsv") == "false\tnot_done")?
	check!("an untargeted session is unpriced, with the reason", rv!(".data.sessions[] | select(.id == 9801) | [.planned_load_known, .unprojected_reason] | @tsv") == "false\tno_target")?
	check!("the unclaimed swim is unplanned and the linked ride is not", rv!("[.data.unplanned[] | .activity_id] | (index(9704) != null) and (index(9701) == null)") == "true")?
	in_week = strjq!(ctx, ["activities", "1000"], "[.data[] | select(.date >= \"${mon}\" and .date <= \"${sun}\")] | length")
	check!("review's sport rows count every activity in the week (activities says ${in_week})", rv!("[.data.sports[].sessions] | add") == in_week)?
	check!("review's sport rows include a swim family row", rv!("[.data.sports[] | select(.family == \"Swim\")] | length") == "1")?
	lifts = strjq!(ctx, ["activities", "1000", "strength"], "[.data[] | select(.date >= \"${mon}\" and .date <= \"${sun}\")] | length")
	check!("review's strength count is the strength family's activities in the week (${lifts})", rv!(".data.strength.sessions | tostring") == lifts)?
	load_sum = strjq!(ctx, ["load", "60"], "[.data[] | select(.day >= \"${mon}\" and .day <= \"${sun}\") | .tss] | add // 0")
	check!("review's actual load is daily_load's over the same days (load says ${load_sum})", (sfloat(rv!(".data.load.actual_total")) - sfloat(load_sum)).abs() < 0.01)?
	check!("review's planned total is the sum of its priced sessions", rv!("(.data.load.planned_total - ([.data.sessions[].planned_load] | add)) | fabs < 0.01") == "true")?
	check!("a day holding 5+ hard minutes is a hard day", rv!(".data.intensity.hard_days | index(\"${mon}\") != null") == "true")?
	check!("review refuses a word that is not a date", Str.contains(stride!(ctx.bin, ctx.home, ["review", "lastweek"]), "\"code\":\"usage\""))?
	check!("review speaks to humans too", Str.contains(sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' review ${mon}"), "week ${mon} .. ${sun}"))?
	_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id IN (9801,9802,9803,9805); DELETE FROM ratings WHERE activity_id = 9705; DELETE FROM activity_metrics WHERE activity_id IN (9701,9702,9704,9705); DELETE FROM activities WHERE id IN (9701,9702,9704,9705);")
	Ok({})
}

# ── every report with nothing to show says so in one sentence ───────────
# A throwaway HOME walks a new athlete's first two states: a database with
# no activity, where every report names `stride setup` instead of drawing a
# header row over nothing or naming a command that has nothing to work on,
# and one with a single ride, where a report with nothing of its kind names
# the session that fills it and one that reads scored history names
# `stride analyze`. A success payload keeps its shape throughout, so an
# empty list stays an empty list; an error envelope keeps its code and
# carries the sentence the screen prints. A week is Monday to Sunday and
# holds what was done on its days beside what was planned, so `week` and
# `week all`'s this-week section list the same unlinked ride.
b_empty_reports! : Ctx => Try({}, _)
b_empty_reports! = |ctx| {
	probe = "${ctx.home}/empty-reports"
	_ = sh!("rm -rf '${probe}' && mkdir -p '${probe}'")
	_ = stride!(ctx.bin, probe, ["init"])
	_ = stride!(ctx.bin, probe, ["config", "set", "timezone", ctx.tz])
	# zones set, so summary and plan reach the load series rather than
	# stopping at the missing zone bounds
	_ = stride!(ctx.bin, probe, ["config", "set", "hr_z1_max", "123"])
	_ = stride!(ctx.bin, probe, ["config", "set", "hr_z2_max", "153"])
	_ = stride!(ctx.bin, probe, ["config", "set", "hr_z3_max", "168"])
	_ = stride!(ctx.bin, probe, ["config", "set", "hr_z4_max", "183"])
	human! = |args| Str.trim(stride_human!(ctx.bin, probe, args))
	json_err! = |args| Str.trim(sh!("HOME='${probe}' STRIDE_FORMAT=json '${ctx.bin}' ${args} | jq -r '.error.code + \": \" + .error.message'"))
	first_run = "no activities yet — run `stride setup`: it connects your Strava account and syncs your history"
	check!("an empty database's stats is the first-run sentence, not two empty tables", human!(["stats"]) == first_run)?
	check!("...and so is its activities list", human!(["activities"]) == first_run)?
	check!("...a sport-filtered list names no empty sport list", human!(["activities", "5", "Run"]) == first_run)?
	check!("...a top board", human!(["top", "tss"]) == first_run)?
	check!("...the load series", human!(["load"]) == first_run)?
	check!("...this week", human!(["week"]) == first_run)?
	check!("...and the whole plan log", human!(["week", "all"]) == first_run)?
	check!("...the summary", human!(["summary"]) == first_run)?
	check!("...the planning bundle", human!(["plan"]) == first_run)?
	check!("...a period comparison", human!(["compare", "week"]) == first_run)?
	check!("...the season", human!(["season"]) == first_run)?
	check!("...the strength log", human!(["strength"]) == first_run)?
	check!("...the progress table", human!(["progress"]) == first_run)?
	check!("...the power zones", human!(["zones"]) == first_run)?
	check!("...a week's review", human!(["review", "week"]) == first_run)?
	check!("...the power curve", human!(["power-curve", "30", "Ride"]) == first_run)?
	check!("...the pace curve", human!(["pace-curve", "30", "Run"]) == first_run)?
	check!("...time to exhaustion at a power", human!(["tte", "300", "Ride"]) == first_run)?
	check!("...time to exhaustion at a pace", human!(["tte", "pace", "4:10/km", "Run"]) == first_run)?
	check!("...the interval reps", human!(["reps"]) == first_run)?
	check!("...an activity looked up by id", human!(["activity", "9901"]) == first_run)?
	check!("...doctor's activity count", Str.contains(human!(["doctor"]), "activities: 0 (${first_run})"))?
	check!("...and a projection over no history names setup beside analyze", Str.contains(human!(["project", "2099-01-01"]), "with activities on record `stride analyze` builds it, and with none `stride setup` syncs your history"))?
	_ = stride!(ctx.bin, probe, ["event", "add", "2099-01-01", "Probe race"])
	check!("...as does an event projection over no history", Str.contains(human!(["events"]), "with activities on record `stride analyze` builds it, and with none `stride setup` syncs your history"))?
	_ = sql!("${probe}/.stride/db.sqlite", "DELETE FROM events;")
	check!("a zero-day load window is an empty table, not a claim about the history", Str.starts_with(human!(["load", "0"]), "╭"))?
	check!("the error envelopes of the empty reports keep their codes and carry the first-run sentence", json_err!("compare week") == "no_data: ${first_run}" and json_err!("season") == "no_activities: ${first_run}" and json_err!("progress") == "no_scorable_workouts: ${first_run}" and json_err!("zones") == "no_power_data: ${first_run}" and json_err!("reps") == "no_detected_intervals: ${first_run}")?
	# a plan with no activity on record: the empty this-week section names
	# setup as what brings activities in
	_ = sql!("${probe}/.stride/db.sqlite", "INSERT INTO planned_sessions (id,created_at,target_date,session_type,detail,rationale,status,skipped_reason,target_literal) VALUES (9912,'2099-01-01','2099-01-01','endurance','probe ride','r','open','',NULL);")
	check!("`week all` with a plan and no activity names setup in its empty this week", Str.contains(human!(["week", "all"]), "── this week ──\nnothing planned or recorded — `stride week add` plans a session, and `stride setup` syncs the activities that list here"))?
	_ = sql!("${probe}/.stride/db.sqlite", "DELETE FROM planned_sessions WHERE id = 9912;")
	check!("the JSON of the empty reports keeps its shape: empty lists stay empty lists", Str.trim(sh!("for c in 'stats' 'activities' 'top tss' 'load' 'week' 'week all'; do HOME='${probe}' STRIDE_FORMAT=json '${ctx.bin}' $c | jq -c '.data'; done | tr '\\n' ' '")) == "{\"all_time\":[],\"ytd\":[],\"ytd_year\":${Str.trim(sh!("TZ='${ctx.tz}' date +%Y"))}} [] [] [] [] []")?
	# one ride today, one the week before, neither claimed by a plan
	db = "${probe}/.stride/db.sqlite"
	last_week = Str.trim(sql!(db, "SELECT date('${ctx.today}', '-7 days');"))
	_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9901,'Probe ride','Ride','${ctx.today}T07:00:00Z',3600,30000,0,140),(9902,'Earlier probe ride','Ride','${last_week}T07:00:00Z',3600,30000,0,140);")
	check!("a load series analyze has not built names analyze", human!(["load"]) == "no load history yet — run `stride analyze` to score your activities")?
	check!("a filtered list with no such sport lists the sports there are", human!(["activities", "5", "Run"]) == "no 'Run' activities — sports in your data: Ride")?
	check!("a top board no session carries names the session that fills it", human!(["top", "power"]) == "no session carries power (np) data yet — a ride recorded with a power meter fills it, once `stride analyze` scores it")?
	check!("a summary over activities analyze has not scored names analyze", human!(["summary"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
	check!("...the planning bundle", human!(["plan"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
	check!("...and so does a period comparison", human!(["compare", "week"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
	check!("...the season", human!(["season"]) == "no scored training days yet — run `stride analyze` to score your activities")?
	check!("...and the progress table", human!(["progress"]) == "nothing to compare yet — run `stride analyze` to score your activities (and `stride rate` your strength sessions)")?
	check!("...and their error envelopes name analyze too, codes unchanged", json_err!("compare week") == "no_data: nothing analyzed yet — run `stride analyze` to score your activities" and json_err!("season") == "no_activities: no scored training days yet — run `stride analyze` to score your activities")?
	check!("a strength log with rides on record says where strength sessions come from", human!(["strength"]) == "no strength sessions yet — they arrive with `stride sync` like every other activity")?
	week = human!(["week"])
	all = human!(["week", "all"])
	this_week = (List.first(Str.split_on((List.get(Str.split_on(all, "── this week ──"), 1)) ?? "", "── last week ──"))) ?? ""
	gone_by = (List.get(Str.split_on(all, "── last week ──"), 1)) ?? ""
	# the window's week strip, its query read from the window's source with
	# the fixture zone's offset filled in, counts this week's ride as unscored
	# before analyze has run, so the strip names analyze instead of a 0
	strip_mod = Str.trim(sh!("off=$(TZ=${fixture_tz} date +%z); s=$(printf %s \"$off\" | cut -c1); h=$(printf %s \"$off\" | cut -c2-3); m=$(printf %s \"$off\" | cut -c4-5); n=$((10#$h * 60 + 10#$m)); if [ \"$s\" = - ]; then n=$((-n)); fi; echo \"$n minutes\""))
	strip_q = Str.trim(sh!("grep -oE 'WITH anchor AS \\(SELECT date\\(date\\(.now., ...today_mod..\\), .-6 days., .weekday 1.\\) AS mon\\) SELECT CAST\\(ROUND\\(SUM[^\"]*AS un FROM anchor[^\"]*' src/viz/Db.roc | sed 's/..today_mod./${strip_mod}/'"))
	check!("the window's week strip reads an unanalyzed ride as unscored, not as 0 load", !(Str.is_empty(strip_q)) and Str.trim(sql!(db, "SELECT un FROM (${strip_q});")) == "1")?
	check!("`week` lists this week's unlinked ride", Str.contains(week, "9901") and Str.contains(week, "unlinked") and !(Str.contains(week, "9902")))?
	check!("`week all`'s this week is the same week, the ride included", Str.contains(this_week, "9901") and Str.contains(this_week, "unlinked") and !(Str.contains(this_week, "9902")))?
	check!("...its last week holds last week's ride", Str.contains(gone_by, "9902") and !(Str.contains(gone_by, "9901")))?
	check!("...and the days ahead, holding no plan, say what fills them", Str.contains(all, "── upcoming ──\nnothing planned past this week — `stride week add` plans a session"))?
	check!("`week all`'s payload stays the session log", Str.trim(sh!("HOME='${probe}' STRIDE_FORMAT=json '${ctx.bin}' week all | jq -c '.data'")) == "[]")?
	# last week reads like this week: days in calendar order, and a day's
	# session before the activity no plan claims on it
	lw_sun = Str.trim(sql!(db, "SELECT date('${ctx.today}', '-6 days', 'weekday 1', '-1 days');"))
	_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9903,'Sunday probe ride','Ride','${lw_sun}T09:00:00Z',3600,30000,0,140); INSERT INTO planned_sessions (id,created_at,target_date,session_type,detail,rationale,status,skipped_reason,target_literal) VALUES (9911,'2099-01-01','${lw_sun}','endurance','probe ride','r','open','',NULL);")
	lw = (List.get(Str.split_on(human!(["week", "all"]), "── last week ──"), 1)) ?? ""
	before_sunday_ride = (List.first(Str.split_on(lw, "9903"))) ?? ""
	check!("`week all`'s last week runs Monday first, a day's session before its unlinked ride", Str.contains(lw, "9903") and Str.contains(before_sunday_ride, "9911") and Str.contains(before_sunday_ride, "9902"))?
	_ = sql!(db, "DELETE FROM planned_sessions WHERE id = 9911; DELETE FROM activities WHERE id = 9903;")
	_ = sql!(db, "DELETE FROM activities WHERE id = 9901;")
	check!("an empty week with history on record names what fills it", Str.starts_with(human!(["week"]), "nothing planned or recorded this week (") and Str.ends_with(human!(["week"]), ") — `stride week add` plans a session, and an activity recorded this week lists here"))?
	_ = stride!(ctx.bin, probe, ["analyze"])
	check!("a plan with no open session says what opens one", Str.contains(human!(["plan"]), "OPEN PLAN\nno open session — `stride week add` plans one\n"))?
	check!("a zero-day load window over an analyzed history is an empty table, not missing history", Str.starts_with(human!(["load", "0"]), "╭") and !(Str.contains(human!(["load", "0"]), "no load history")))?
	_ = sh!("rm -rf '${probe}'")
	Ok({})
}

b_concurrency! : Ctx => Try({}, _)
b_concurrency! = |ctx| {
	# A lock held DETERMINISTICALLY, not a race against a real analyze: the
	# sandbox db computes in well under a second, so a racing reader never
	# overlaps the transaction. A background sqlite3 keeps a transaction open,
	# since its connection lives as long as its stdin does.
	check!("journal mode is WAL", Str.trim(sql!(ctx.db, "PRAGMA journal_mode;")) == "wal")?
	# Clear what analyze must rebuild. Without this the "it wrote" check below passed on
	# rows left by earlier scenarios, so it proved nothing about the run under contention.
	_ = sql!(ctx.db, "DELETE FROM activity_metrics;")
	_ = sql!(ctx.db, "DELETE FROM daily_load;")
	# WAITS FOR THE LOCK, not the clock. This was `sleep 1`, and on a loaded
	# runner sqlite3 may not have applied its BEGIN within that second — then all
	# three assertions below pass against no contention at all. The holder now
	# ANNOUNCES itself from inside the transaction (`SELECT 987654321` after
	# BEGIN, stdout captured); a bare number because 'HOLDER-READY' would need
	# three levels of quote nesting. BOUNDED and LOUD: 100 polls at 0.1s, then
	# HOLDSTATE=timeout and a failing check — a fractional-sleep platform spins
	# its 100 iterations and goes RED, loudly wrong.
	#
	# PROOF THE SIGNAL MEANS WHAT IT CLAIMS: driven on a scratch db,
	# journal_mode=delete blocks a second-connection write (`database is locked`)
	# while WAL succeeds — so the lock is real, and the green this scenario
	# asserts is WAL's doing rather than an absence of contention.
	#
	# A FIFO, not a backgrounded pipeline: `$!` on a pipeline is the last command
	# in some shells and the subshell in others, so `kill $!` could leave sqlite3
	# alive holding the transaction. Fed from a fifo it is a single background
	# command; holding fd 3 open keeps the transaction exactly as long as needed.
	# No `set -e`: a failing analyze would exit before the fifo cleanup and hang
	# every later check — a stuck suite instead of a failed assertion.
	# STRIDE_FORMAT pinned because this bypasses stride! — this check once
	# depended on a variable exported in the developer's shell and not CI.
	held = Str.trim(sh!("f='${ctx.home}/hold.fifo'; o='${ctx.home}/hold.out'; rm -f \"$f\" \"$o\"; mkfifo \"$f\"; sqlite3 '${ctx.db}' < \"$f\" > \"$o\" 2>&1 & holder=$!; exec 3> \"$f\"; printf 'BEGIN;\\nSELECT COUNT(*) FROM activities;\\nSELECT 987654321;\\n' >&3; i=0; while [ $i -lt 100 ]; do grep -q 987654321 \"$o\" 2>/dev/null && break; i=$((i+1)); sleep 0.1; done; grep -q 987654321 \"$o\" 2>/dev/null && echo HOLDSTATE=ready || echo HOLDSTATE=timeout; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' analyze > '${ctx.home}/held.out' 2>&1; exec 3>&-; wait $holder 2>/dev/null; rm -f \"$f\" \"$o\"; cat '${ctx.home}/held.out'"))
	# NOT schema_version: the ERROR envelope carries that too, so matching it would accept
	# the very failure this scenario exists to catch. `converged` appears only in analyze's
	# success payload, and daily_load — emptied above, rebuilt by analyze alone — proves
	# THIS run wrote under contention rather than some earlier one.
	check!("the reader really held the lock before analyze ran", Str.contains(held, "HOLDSTATE=ready"))?
	check!("analyze finishes while a reader holds the db", Str.contains(held, "\"converged\":true"))?
	check!("no busy error under a held read lock", !(Str.contains(held, "Busy")) and !(Str.contains(held, "locked")) and !(Str.contains(held, "\"error\"")))?
	check!("and it rebuilt daily_load under contention", str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))) > 0)?
	# doctor must report the mode actually in force, not assume it engaged
	check!("doctor reports concurrent reads ok", strjq!(ctx, ["doctor"], ".data.concurrent_reads_ok") == "true")?
	check!("doctor reports the journal mode", strjq!(ctx, ["doctor"], ".data.journal_mode") == "wal")?
	Ok({})
}

# ── schema migration: a legacy db upgrades with data intact ──────────
b_migration! : Ctx => Try({}, _)
b_migration! = |ctx| {
	mighome = Str.trim(sh!("mktemp -d"))
	migdb = "${mighome}/.stride/db.sqlite"
	# the one fixture write that does not go through sql! — it reads a FILE rather than a
	# heredoc — so it gets the same timeout and logs to the same run-scoped file by hand
	# rather than being the single unguarded sqlite3 write left in the file it is hardening
	_ = sh!("mkdir -p '${mighome}/.stride' && sqlite3 -cmd '.timeout 5000' '${migdb}' 2>'${sqlfail_log}.err' < tests/fixtures/db/v1-legacy.sql || { echo \"sqlite3 failed seeding the v1 fixture into ${migdb}:\" >> '${sqlfail_log}'; cat '${sqlfail_log}.err' >> '${sqlfail_log}'; }")
	check!("fixture starts at user_version 1", Str.trim(sql!(migdb, "PRAGMA user_version;")) == "1")?
	# any command that OPENS the db runs migrations. Not `config get ftp_ride`:
	# a derived key is refused before open_db!, so it never touches the db and
	# would not exercise the migration path.
	_ = stride!(ctx.bin, mighome, ["config", "get", "timezone"])
	migv = str_to_i64(Str.trim(sql!(migdb, "PRAGMA user_version;")))
	check!("migration advances schema version", migv > 1)?
	check!("rename preserves planned session row", Str.trim(sql!(migdb, "SELECT session_type FROM planned_sessions WHERE id=1;")) == "vo2max")?
	# §9c's judgment-tier promise covers config too, and the fixture carries rows —
	# planned_sessions was the only judgment table the migration block re-asserted,
	# so a migration that wiped config passed this suite (audit finding)
	check!("migration preserves judgment-tier config rows", Str.trim(sql!(migdb, "SELECT value FROM config WHERE key='hr_z2_max';")) == "153")?
	check!("ratings table created", Str.contains(sql!(migdb, "SELECT 1 FROM ratings LIMIT 0; SELECT 'ok';"), "ok"))?
	check!("strength_logs table created, with its three columns", Str.trim(sql!(migdb, "SELECT group_concat(name, ',') FROM pragma_table_info('strength_logs');")) == "activity_id,payload,imported_at")?
	check!("metric provenance columns added", Str.contains(sql!(migdb, "SELECT load_model, metrics_rev, zones_used FROM activity_metrics LIMIT 0; SELECT 'ok';"), "ok"))?
	check!("weighted_avg_watts column added", Str.contains(sql!(migdb, "SELECT weighted_avg_watts FROM activities LIMIT 0; SELECT 'ok';"), "ok"))?
	check!("activities survive migration", Str.trim(sql!(migdb, "SELECT COUNT(*) FROM activities;")) == "2")?
	# the idempotency re-run must OPEN the db; ftp_ride no longer does (refused before
	# open_db!), so it would test nothing here — timezone still goes through the db
	_ = stride!(ctx.bin, mighome, ["analyze"])
	_ = stride!(ctx.bin, mighome, ["config", "get", "timezone"])
	check!("re-run idempotent (version stable)", str_to_i64(Str.trim(sql!(migdb, "PRAGMA user_version;"))) == migv)?
	check!("re-run keeps data", Str.trim(sql!(migdb, "SELECT COUNT(*) FROM activities;")) == "2")?
	# No guard of its own: migdb is a SECOND sandbox, and a per-db log needed a per-db
	# check here to be read at all before this `rm -rf` deleted it. The run-scoped log
	# made that check redundant — run_all!'s single one covers this sandbox too, and
	# covers it on the ABORT path as well, which a check placed here never could.
	_ = sh!("rm -rf '${mighome}'")
	# ── v38 to v39: a body stored before stride refused unreadable ones. v39 adds
	# only stream_retries, so a v38 database is a current one without that table.
	v38home = Str.trim(sh!("mktemp -d"))
	v38db = "${v38home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v38home, ["init"])
	_ = sql!(v38db, "DROP TABLE stream_retries; PRAGMA user_version = 38; INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (981,'stored before v39','Ride','${ctx.d1}T07:00:00Z',1800),(982,'readable','Ride','${ctx.d2}T07:00:00Z',1800); INSERT INTO streams (activity_id, raw_json) VALUES (981, 'not json at all'), (982, '{}');")
	_ = stride!(ctx.bin, v38home, ["config", "get", "timezone"])
	check!("migrating a v38 database queues its stored body that is not JSON, and only that one", Str.trim(sql!(v38db, "SELECT group_concat(activity_id || ':' || attempts) FROM stream_retries;")) == "981:0")?
	check!("...so the next plain sync owes it a fetch", strjq!({ ..ctx, home: v38home, db: v38db }, ["doctor"], ".data.pending_streams") == "1")?
	_ = sh!("rm -rf '${v38home}'")
	# ── v44 to v45: a v44 database has the threshold-test table but not the
	# plan's target_result column, which the window's plan view selects; a
	# version that did not move past it would leave every plan row unreadable.
	v44home = Str.trim(sh!("mktemp -d"))
	v44db = "${v44home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v44home, ["init"])
	_ = sql!(v44db, "ALTER TABLE planned_sessions DROP COLUMN target_result; PRAGMA user_version = 44;")
	_ = stride!(ctx.bin, v44home, ["config", "get", "timezone"])
	check!("migrating a v44 database adds the plan's target_result column", Str.trim(sql!(v44db, "SELECT count(*) FROM pragma_table_info('planned_sessions') WHERE name = 'target_result';")) == "1")?
	_ = sh!("rm -rf '${v44home}'")
	# ── v45 to v46: the monthly_threshold view is rebuilt. A v45 database keeps
	# whatever view it was built with until the version moves; the new one finds
	# each month's last session in one grouped pass (no correlated scan) and
	# keeps rides out of the pace spine.
	v45home = Str.trim(sh!("mktemp -d"))
	v45db = "${v45home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v45home, ["init"])
	_ = sql!(v45db, "DROP VIEW monthly_threshold; CREATE VIEW monthly_threshold AS SELECT '2000-01' AS month, 'Ride' AS fam, 'pace' AS kind, 1.0 AS value; PRAGMA user_version = 45;")
	_ = sql!(v45db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9831,'ride with speed','Ride','2026-05-02T08:00:00Z',3600,30000),(9832,'run','Run','2026-05-03T08:00:00Z',1800,6000); INSERT INTO activity_metrics (activity_id,ftp_used,threshold_pace_used,metrics_rev) VALUES (9831,240,8.0,1),(9832,0,3.6,1);")
	_ = stride!(ctx.bin, v45home, ["config", "get", "timezone"])
	check!("migrating a v45 database rebuilds the monthly_threshold view", Str.contains(Str.trim(sql!(v45db, "SELECT sql FROM sqlite_master WHERE name = 'monthly_threshold';")), "pc_last"))?
	# a correlated subquery that SCANS is a full pass per outer row (quadratic);
	# one that SEARCHES an index, as strength_coverage's EXISTS does, is a lookup
	check!("...whose plan scans nothing per row", Str.trim(sh!("sqlite3 '${v45db}' 'EXPLAIN QUERY PLAN SELECT * FROM monthly_threshold;' | awk '/CORRELATED/{c=1; next} c && /SCAN/{bad=1} {c=0} END{print (bad ? \"scan\" : \"ok\")}'")) == "ok")?
	check!("...and whose pace spine leaves rides out", Str.trim(sql!(v45db, "SELECT group_concat(fam || ':' || kind, ',') FROM (SELECT fam, kind FROM monthly_threshold WHERE month = '2026-05' AND kind <> 'tonnage' ORDER BY fam, kind);")) == "Ride:power,Run:pace")?
	_ = sh!("rm -rf '${v45home}'")
	# v47 adds the routes mirror. A v46 database has no routes table, so the
	# migration creates it, and a sync's routes drain finds every activity
	# owed rather than failing on a missing table.
	v46home = Str.trim(sh!("mktemp -d"))
	v46db = "${v46home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v46home, ["init"])
	_ = sql!(v46db, "DROP TABLE routes; PRAGMA user_version = 46; INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9841,'ride before routes','Ride','2026-05-04T08:00:00Z',3600,30000);")
	_ = stride!(ctx.bin, v46home, ["config", "get", "timezone"])
	check!("migrating a v46 database creates the routes table and owes its ride a route", Str.trim(sql!(v46db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'routes';")) == "1" and Str.trim(sh!("HOME='${v46home}' STRIDE_FORMAT=json '${ctx.bin}' doctor 2>/dev/null | jq -r '.data.pending_routes'")) == "1")?
	_ = sh!("rm -rf '${v46home}'")
	# v50 drops the base map's two tables, which the retired `basemap` filled,
	# and keeps the routes the map still draws. A v49 database holding both,
	# with rows, loses them; its route stays.
	v49home = Str.trim(sh!("mktemp -d"))
	v49db = "${v49home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v49home, ["init"])
	_ = sql!(v49db, "CREATE TABLE map_ways (way_id INTEGER PRIMARY KEY, kind TEXT NOT NULL, points TEXT NOT NULL); CREATE TABLE map_blocks (lat_block INTEGER NOT NULL, lng_block INTEGER NOT NULL, fetched_at TEXT NOT NULL, PRIMARY KEY (lat_block, lng_block)); INSERT INTO map_ways VALUES (11, 'arterial', '[41.88,-87.63,41.89,-87.64]'); INSERT INTO map_blocks VALUES (418, -877, '2026-11-19'); INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9851,'ride with a route','Ride','2026-05-04T08:00:00Z',3600,30000); INSERT INTO routes (activity_id, raw_json) VALUES (9851, '{}'); PRAGMA user_version = 49;")
	_ = stride!(ctx.bin, v49home, ["config", "get", "timezone"])
	check!("migrating a v49 database drops the base map's two tables and keeps its routes", Str.trim(sql!(v49db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN ('map_ways', 'map_blocks');")) == "0" and Str.trim(sql!(v49db, "SELECT COUNT(*) FROM routes WHERE activity_id = 9851;")) == "1" and Str.trim(sql!(v49db, "PRAGMA user_version;")) == "53")?
	_ = sh!("rm -rf '${v49home}'")
	# v51 adds each session's maximum heart rate to the activity mirror: a v50
	# database gains the column, its rows keep every other field, and NULL there
	# reads as no heart-rate data for the zone proposal until the next sync
	v50home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
	v50db = "${v50home}/.stride/db.sqlite"
	_ = stride!(ctx.bin, v50home, ["init"])
	_ = sql!(v50db, "ALTER TABLE activities DROP COLUMN max_hr; PRAGMA user_version = 50; INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (9861,'ride before max_hr','Ride','2026-05-04T08:00:00Z',3600,140);")
	_ = stride!(ctx.bin, v50home, ["config", "get", "timezone"])
	check!("migrating a v50 database adds the max_hr mirror column, NULL on the rows it had", Str.trim(sql!(v50db, "SELECT (SELECT COUNT(*) FROM pragma_table_info('activities') WHERE name = 'max_hr') || '/' || (SELECT COALESCE(max_hr, 'null') || ',' || CAST(avg_hr AS INTEGER) FROM activities WHERE id = 9861) || '/' || (SELECT user_version FROM pragma_user_version);")) == "1/null,140/53")?
	_ = sh!("rm -rf '${v50home}'")
	Ok({})
}

# ── helpers ──────────────────────────────────────────────────────────

env_or! : Str, Str => Str
env_or! = |name, dflt|
	match Env.var_str!(OsStr.from_str(name)) {
		Ok(v) if !(Str.is_empty(v)) => v
		_ => dflt
	}

# a required setup value: empty (a failed mktemp/date shellout) aborts the run instead
# of silently building bad paths like "/.stride/db.sqlite" or seeding empty dates
need : Str, Str -> Try(Str, [SetupFailed(Str)])
need = |what, v| if (Str.is_empty(v)) Err(SetupFailed(what)) else Ok(v)

# stdout of a shell one-liner. The script's own exit status is NOT the assertion
# here — a stride error exits non-zero, and the interesting output is
# the envelope it printed on the way out, which the Err payload carries.
sh! : Str => Str
sh! = |script|
	match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", script], OsStr.from_str)).exec_output!() {
		Ok(o) => o.stdout_utf8
		Err(NonZeroExitCode(e)) => e.stdout_utf8_lossy
		Err(_) => ""
	}

# The exit status of a shell line's last command, as a FAIL line should show
# it. A status past 128 is the shell reporting a child killed by a signal, and
# names the signal. When the shell reports no status, the reason is named
# instead: the platform's command deadline ended the shell, the platform
# refused to spawn it, its own exit code was lost, its output was too large or
# not UTF-8, or it died before printing. exit_status! gives the shell Cmd's
# default deadline, as sh! does; exit_status_within! gives it `secs`, for a
# run whose reads can outlast that default on a loaded machine.
exit_status! : Str => Str
exit_status! = |script| exit_status_within!(script, Cmd.default_timeout_ms // 1000)

exit_status_within! : Str, U64 => Str
exit_status_within! = |script, secs|
	match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", "${script}; echo $?"], OsStr.from_str)).with_timeout_millis(secs * 1000).exec_output!() {
		Ok(o) => status_named(Str.trim(o.stdout_utf8), "0")
		Err(NonZeroExitCode(e)) => status_named(Str.trim(e.stdout_utf8_lossy), e.exit_code.to_str())
		Err(CommandTimedOut(t)) => "none: the harness's ${(t.timeout_ms // 1000).to_str()} s command deadline ended the shell"
		Err(CommandSaturated(_)) => "none: the platform refused to spawn the shell, every command slot taken"
		Err(FailedToGetExitCode(_)) => "none: the shell's exit code was lost"
		Err(_) => "none: the shell's output could not be read"
	}

# `printed` is what the shell's `echo $?` printed, `shell` the shell's own
# exit code
status_named : Str, Str -> Str
status_named = |printed, shell|
	match I64.from_str(printed) {
		Ok(n) if n > 128 => "${printed}: killed by ${signal_name(n - 128)}"
		Ok(_) => printed
		Err(_) => "none: the shell exited ${shell} before printing it"
	}

signal_name : I64 -> Str
signal_name = |n|
	match n {
		2 => "SIGINT"
		6 => "SIGABRT, a crash"
		9 => "SIGKILL"
		11 => "SIGSEGV, a crash"
		14 => "SIGALRM, the arm's alarm"
		15 => "SIGTERM"
		_ => "signal ${n.to_str()}"
	}

# run SQL against the db. The query is fed via a quoted heredoc so it can
# contain BOTH single quotes (SQL literals) and double quotes (embedded JSON
# fixtures) without shell-quoting breakage. Two guards: `.timeout
# 5000`, because the sqlite3 CLI defaults to busy_timeout 0; and the failure
# log, because a failing write is otherwise invisible three times over
# (sqlite3 reports on stderr, sh! discards stderr AND the exit code, and
# most call sites discard the return), surfacing later as an
# unrelated-looking assertion about state. sh!'s `Err(_) => ""` arm can also
# fire when a child's exit code is lost, and then sqlite3 never runs and
# sql! returns "", indistinguishable from success.
#
# fixture_tz is the fixture's one timezone, read by the context builder for
# ctx.today and by sql! for every sqlite3 child, so a query the window runs
# on date('now', 'localtime') names the same day the fixture calls today on
# any machine — a UTC runner's evening is not the fixture's tomorrow.
fixture_tz : Str
fixture_tz = "America/Chicago"

sql! : Str, Str => Str
sql! = |db, query|
	sh!("TZ=${fixture_tz} sqlite3 -cmd '.timeout 5000' '${db}' 2>'${sqlfail_log}.err' <<'SQLHEREDOC' || { echo \"sqlite3 failed on ${db}:\" >> '${sqlfail_log}'; cat '${sqlfail_log}.err' >> '${sqlfail_log}'; }\n${query}\nSQLHEREDOC")

# ONE log for the whole run, at a FIXED path — not `<db>.sqlfail` beside each
# database, which failed three ways: only a scenario holding that db's path
# could read it (b_migration!'s sandbox deleted the evidence with `rm -rf`);
# the abort-path reporter could only speak for the sandbox it was handed; and
# a mistyped path logged where nobody reads — or could not even open the log,
# recording NOTHING. The fixed path always exists, and naming the db in the
# line makes a typo visible. Cwd-relative (the harness runs from the repo
# root), gitignored, safe to share because drivers run sequentially and each
# resets it on entry.
sqlfail_log : Str
sqlfail_log = ".e2e-sqlfail"

# Truncate before the first fixture write of a run. The cleanup at the end of a scenario
# chain is skipped when a check aborts, so without this a log left by a previously FAILED
# run would fail every later run at a write that never happened — and a guard that cries
# wolf about someone else's run is a guard that gets deleted.
reset_sqlite_errors! : {} => {}
reset_sqlite_errors! = |{}| {
	_ = sh!("rm -f '${sqlfail_log}' '${sqlfail_log}.err'")
	{}
}

# sqlite3's own words for every fixture write that ERRORED in this run, or "" if none did.
#
# "errored", not "happened": a syntactically valid statement whose WHERE matches nothing
# exits 0 and is invisible here. That shape is real in this file — there are UPDATEs
# against config rows that may be absent — so the name says what an exit code can prove
# and no more.
sqlite_errors! : {} => Str
sqlite_errors! = |{}| Str.trim(sh!("cat '${sqlfail_log}' 2>/dev/null"))

# `check!` already printed sqlite3's words; this adds the one thing it cannot know, the
# sandbox HOME. An abort skips the `rm -rf`, so the whole database is still on disk — but
# in a `mktemp -d` directory whose path the harness otherwise never says out loud —
# undebuggable even with the cause recorded, unless the path is printed.
# Only speaks when there IS a fixture error, so an ordinary assertion failure is
# not buried under paths nobody needs.
report_sandbox! : Str => {}
report_sandbox! = |home| {
	errs = sqlite_errors!({})
	say! = |line|
		match Stdout.line!(line) {
			Ok(_) => {}
			Err(_) => {}
		}
	if Str.is_empty(errs) {
		{}
	} else {
		say!("  ↳ sandbox kept for inspection: ${home}")
	}
}

# pace + HR stream: constant speed, HR drifting up in the second half — the
# shape pace decoupling exists to measure.
seed_pace_hr_stream! : Str, I64, U64, U64 => {}
seed_pace_hr_stream! = |db, id, n, mps| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	dist = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i * mps)), ",")
	hr = Str.join_with(List.map(int_seq(n), |i| U64.to_str(if (i * 2 < n) 140 else 150)), ",")
	# flat measured altitude: real outdoor streams carry one, and only the
	# GRADE-ADJUSTED pace arm requires a graded triple. An altitude-less run
	# still gets a known drift — it is just labeled "speed" rather than pace,
	# so nobody reads terrain effects as grade-adjusted (activity 107 pins this)
	alt = Str.join_with(List.map(int_seq(n), |_| "100"), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"distance\":{\"data\":[${dist}]},\"altitude\":{\"data\":[${alt}]},\"heartrate\":{\"data\":[${hr}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# a pace stream: time + CUMULATIVE distance at constant speed, no altitude —
# the flat-triple path a swim or indoor row produces.
seed_pace_stream! : Str, I64, U64, U64 => {}
seed_pace_stream! = |db, id, n, mps| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	dist = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i * mps)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"distance\":{\"data\":[${dist}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# the same pace stream with a one-second stall every fifth sample: cumulative
# distance repeats, so grade_step's Stopped arm drops that second and the
# speed series carries scattered one-second holes - the shape every real
# outdoor run has (GPS quantization, stoplights) and the clean seeder above
# can never produce
seed_stalled_pace_stream! : Str, I64, U64, U64 => {}
seed_stalled_pace_stream! = |db, id, n, mps| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	dist = Str.join_with(List.map(int_seq(n), |i| U64.to_str((i - (i // 5)) * mps)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"distance\":{\"data\":[${dist}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# seed a pool swim the way Strava streams one: a sample at the end of each
# 25 m length, `secs` apart, so the time stream steps by a length's duration
# and the distance stream by 25. With `rest_every` above zero, a wall rest of
# `rest_s` seconds follows every `rest_every`-th length as one more sample at
# the same distance, which is how a recorded stop at the wall reads.
seed_pool_swim_stream! : Str, I64, U64, U64, U64, U64 => {}
seed_pool_swim_stream! = |db, id, lengths, secs, rest_every, rest_s| {
	pts = List.fold(
		int_seq(lengths),
		{ t: 0.U64, d: 0.U64, out: ["0:0"] },
		|acc, i| {
			t = acc.t + secs
			d = acc.d + 25
			swum = List.append(acc.out, "${U64.to_str(t)}:${U64.to_str(d)}")
			if rest_every > 0 and (i + 1) % rest_every == 0 and i + 1 < lengths {
				{ t: t + rest_s, d, out: List.append(swum, "${U64.to_str(t + rest_s)}:${U64.to_str(d)}") }
			} else {
				{ t, d, out: swum }
			}
		},
	).out
	field = |k| Str.join_with(List.map(pts, |p| List.get(Str.split_on(p, ":"), k).ok_or("0")), ",")
	raw = "{\"time\":{\"data\":[${field(0)}]},\"distance\":{\"data\":[${field(1)}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# seed a pace stream (n 1 Hz samples whose cumulative distance is (i * num) // den
# metres) as Strava-style raw_json - the clean-motion counterpart of the
# stalled seed above. With num below den the stream is stop-and-go: each second
# moves 0 or 1 m, the pace stream drops the stopped seconds, and the measured
# speed is 1 m/s while the average is num/den (3/5 is what the stroll
# scenario seeds). With num at or above den every second moves and the two agree.
seed_steady_pace_stream! = |db, id, n, num, den| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	dist = Str.join_with(List.map(int_seq(n), |i| U64.to_str((i * num) // den)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"distance\":{\"data\":[${dist}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# seed a constant-power stream (n 1 Hz samples at w watts) as Strava-style
# raw_json, so an analyzed ride computes best_20min_w -> a derived per-sport
# FTP (, FTP derives from stream power, not config). Inserted via the
# heredoc sql! — the JSON's double-quotes sit fine inside the single-quoted
# SQL literal.
seed_power_stream! : Str, I64, U64, U64 => {}
seed_power_stream! = |db, id, n, w| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# a ramp: the first hi_s samples at w_hi, the rest at w_lo, so the bests fall
# with duration the way a critical-power fit needs
seed_ramp_stream! : Str, I64, U64, U64, U64, U64 => {}
seed_ramp_stream! = |db, id, n, w_hi, hi_s, w_lo| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |i| U64.to_str(if (i < hi_s) w_hi else w_lo)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# power + HR where the HR is in band only inside a WINDOW, the rest of the samples reading 0.
# The stream's extent and its usable span are then different numbers, which is the only way to
# exercise the coverage gate's denominator: everywhere else the two coincide and `moving_time`
# versus `max(extent, moving_time)` cannot be told apart.
seed_windowed_hr_stream! : Str, I64, U64, U64, U64, U64, U64 => {}
seed_windowed_hr_stream! = |db, id, n, lo, hi, w, hr| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
	hrs = Str.join_with(List.map(int_seq(n), |i| U64.to_str(if (i >= lo and i < hi) hr else 0)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]},\"heartrate\":{\"data\":[${hrs}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# power + HR at a SPARSE cadence: one sample every `step` seconds. Two things need this and
# neither can be built from a 1 Hz stream. It separates SPAN from COUNT — every other HR
# fixture here is 1 Hz, where the two are the same number, so the coverage gate's central
# design decision was untestable — and it reaches the gate's upper edge, which a dense stream
# can only approach by being short, which is the low edge again.
seed_sparse_power_hr_stream! : Str, I64, U64, U64, U64, U64 => {}
seed_sparse_power_hr_stream! = |db, id, n, step, w, hr| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i * step)), ",")
	watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
	hrs = Str.join_with(List.map(int_seq(n), |_| U64.to_str(hr)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]},\"heartrate\":{\"data\":[${hrs}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# HR ONLY — no watts. Zeroing the summary avg_watts is not enough to reach the ladder's HR
# rungs: the ladder scores from the STREAM, so a watts stream keeps the power rung whatever the
# summary says. A session with a strap and no meter is the only way to make `hr_zones` win.
seed_hr_stream! : Str, I64, U64, U64 => {}
seed_hr_stream! = |db, id, n, hr| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	hrs = Str.join_with(List.map(int_seq(n), |_| U64.to_str(hr)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"heartrate\":{\"data\":[${hrs}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# power + HR stream: constant watts and constant HR. The point of the pair is that the
# ride's STORED summary avg_hr is set independently by the fixture, so a check can make the
# two disagree — which is the whole point. In the real data they disagree because of
# dropout (a session storing 86.4 whose own stream means 147.7 across 42% missing samples);
# a constant stream reproduces the disagreement without reproducing the dropout.
seed_power_hr_stream! : Str, I64, U64, U64, U64 => {}
seed_power_hr_stream! = |db, id, n, w, hr| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
	hrs = Str.join_with(List.map(int_seq(n), |_| U64.to_str(hr)), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]},\"heartrate\":{\"data\":[${hrs}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# interval-shaped power stream: warmup, reps x (work_s @ work_w / rec_s @ rec_w), cooldown
seed_interval_stream! : Str, I64 => {}
seed_interval_stream! = |db, id| {
	wtt = |i| {
		# 300s warmup @120, 3x(180s @250 / 120s @100), then cooldown @110
		rel = if (i >= 300) (i - 300) % 300 else 0
		if (i < 300) 120 else if (i < 1200) (if (rel < 180) 250 else 100) else 110
	}
	n : U64
	n = 1500
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |i| U64.to_str(wtt(i))), ",")
	raw = "{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]}}"
	_ = sql!(db, "INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '${raw}');")
	{}
}

# [0, 1, .., n-1]
int_seq : U64 -> List(U64)
int_seq = |n| int_seq_go(n, [])

int_seq_go : U64, List(U64) -> List(U64)
int_seq_go = |n, acc| if (n == 0) acc else int_seq_go(n - 1, List.prepend(acc, n - 1))

# a 1 Hz power stream as JSON for the mock endpoint: time 0..n-1, constant w watts, and a
# repeating HR sawtooth (120 + i%60, so 120–179 cycling every 60 s — enough for HR zones).
# n must be >= 1200 so best_20min_w (and thus the derived FTP) is computed — the http twin of
# seed_power_stream!. A sparse stream (30 s steps) would not do: resample_1s treats 30 s gaps
# as pauses, leaving < 1200 samples, so the 20-min best never populates and TSS reads 0.
mock_power_stream_json : U64, U64 -> Str
mock_power_stream_json = |n, w| {
	times = Str.join_with(List.map(int_seq(n), |i| U64.to_str(i)), ",")
	watts = Str.join_with(List.map(int_seq(n), |_| U64.to_str(w)), ",")
	hrs = Str.join_with(List.map(int_seq(n), |i| U64.to_str(120 + (i % 60))), ",")
	"{\"time\":{\"data\":[${times}]},\"watts\":{\"data\":[${watts}]},\"heartrate\":{\"data\":[${hrs}]}}"
}

stride! : Str, Str, List(Str) => Str
stride! = |bin, home, sargs|
	stride_env!(bin, home, sargs, [("STRIDE_FORMAT", "json")])

stride_human! : Str, Str, List(Str) => Str
stride_human! = |bin, home, sargs|
	stride_env!(bin, home, sargs, [("STRIDE_FORMAT", "human")])

stride_env! : Str, Str, List(Str), List((Str, Str)) => Str
stride_env! = |bin, home, sargs, extra| {
	base = Cmd.new(OsStr.from_str(bin))
		.args(List.map(sargs, OsStr.from_str))
		.env(OsStr.from_str("HOME"), OsStr.from_str(home))
	cmd = List.fold(extra, base, |c, pair| c.env(OsStr.from_str(pair.0), OsStr.from_str(pair.1)))
	# errors now exit non-zero and the platform surfaces that as
	# Err(NonZeroExitCode) — whose payload CARRIES the stdout we assert on. A
	# bare Err(_) => "" would blind every error-code check in this suite.
	match cmd.exec_output!() {
		Ok(o) => o.stdout_utf8
		Err(NonZeroExitCode(e)) => e.stdout_utf8_lossy
		Err(_) => ""
	}
}

# exit STATUS of a stride invocation: 0 on success, 1 on any error
# envelope. Separate from the output helpers so a check can assert the process
# contract without re-deriving it from text.
# stride_status! cannot reach the mock — it sets only HOME and STRIDE_FORMAT — so no
# exit code has ever been asserted against a mock-backed run. This mirrors stride_env!'s
# extra-env fold so any driver can pin one.
stride_status_env! : Str, Str, List(Str), List((Str, Str)) => I32
stride_status_env! = |bin, home, sargs, extra| {
	base = Cmd.new(OsStr.from_str(bin))
		.args(List.map(sargs, OsStr.from_str))
		.env(OsStr.from_str("HOME"), OsStr.from_str(home))
	cmd = List.fold(extra, base, |c, pair| c.env(OsStr.from_str(pair.0), OsStr.from_str(pair.1)))
	match cmd.exec_output!() {
		Ok(_) => 0
		Err(NonZeroExitCode(e)) => e.exit_code
		Err(_) => -1
	}
}

stride_status! : Str, Str, List(Str) => I32
stride_status! = |bin, home, sargs| {
	cmd = Cmd.new(OsStr.from_str(bin))
		.args(List.map(sargs, OsStr.from_str))
		.env(OsStr.from_str("HOME"), OsStr.from_str(home))
		.env(OsStr.from_str("STRIDE_FORMAT"), OsStr.from_str("json"))
	match cmd.exec_output!() {
		Ok(_) => 0
		Err(NonZeroExitCode(e)) => e.exit_code
		Err(_) => -1
	}
}

# run `stride <args>` in json mode against the sandbox HOME and pipe stdout through
# a jq filter; returns the trimmed extracted field. Args are single-quoted for the
# shell (none of the test args contain a single quote); the filter is single-quoted
# too, so it may use double quotes freely (e.g. select(.sport=="Ride")).
strjq! : Ctx, List(Str), Str => Str
strjq! = |ctx, args, filter| {
	argstr = List.fold(args, "", |acc, a| "${acc} '${a}'")
	Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${argstr} | jq -r '${filter}' 2>/dev/null"))
}

seed_ride! : Str, Str, Str, Str, Str, Str, Str, Str => Str
seed_ride! = |db, id, name, date, secs, meters, watts, hr|
	sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,avg_hr) VALUES (${id},'${name}','Ride','${date}',${secs},${meters},${watts},${watts},${hr});")

# the 9999W-spike stream fixture (1300 samples @200W, index 60 spiked), built by
# awk in the shell — NOT by a recursive Roc closure (that would trip roc#10469).
spike_json! : {} => Str
spike_json! = |{}|
	# 1300 samples (>= the 1200-sample best_20min_w window) so the ride derives an FTP
	# (FTP now comes from stream power, not config); one 9999W spike at i=60 to
	# verify junk-power filtering. Baseline 200W -> best_20min_w 200 -> derived FTP 190.
	Str.trim(sh!("awk 'BEGIN{t=\"\";w=\"\";for(i=0;i<1300;i++){if(i>0){t=t\",\";w=w\",\"} t=t i; w=w (i==60?\"9999.0\":\"200.0\")} printf \"{\\\"time\\\":{\\\"data\\\":[%s]},\\\"watts\\\":{\\\"data\\\":[%s]}}\", t, w}'"))

# write the realistic Strava-export CSV (duplicate headers, quoted comma, junk row)
write_csv! : Str => Str
write_csv! = |dir| {
	h = "Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Relative Effort,Moving Time,Distance,Elevation Gain,Average Heart Rate,Average Watts,Weighted Average Power"
	r1 = "9001,\\\"Jul 1, 2025, 6:30:00 AM\\\",\\\"Morning ride, easy one\\\",Ride,3700,20.10,55,3600,20100.0,150,,180,190"
	r2 = "9002,\\\"Jul 2, 2025, 7:00:00 PM\\\",Evening Row,Rowing,1900,5.00,30,1800,5000.0,0,145,,"
	junk = "junk,not a date,Broken Row,Ride,x,y,z,q,w,e,r,t,y"
	# an exponent in the ID imported as 700 on the widened stdlib, and
	# upsert_activity! is an UPSERT on that key -- it would overwrite whatever real
	# activity holds id 700. An exponent in the DATE stored start_local as
	# "2025-07-100T...", which every week filter compares as a STRING while
	# date_str_to_days normalises it to a different month. All four poison rows must be
	# skipped: exponent id, exponent day, exponent hour, exponent year.
	exp_id = "7e2,\\\"Jul 3, 2025, 6:00:00 AM\\\",Exp Id Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# 1e1 (=10), NOT 1e2 (=100): a 100th day is calendar-invalid and would be rejected
	# whether or not the parse is narrowed, so it pinned nothing. Day 10 is valid, so
	# only the exponent refusal can keep this row out.
	exp_day = "9003,\\\"Jul 1e1, 2025, 6:00:00 AM\\\",Exp Day Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	exp_hour = "9004,\\\"Jul 3, 2025, 1e1:00:00 AM\\\",Exp Hour Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# 2e3, not 1e3: 1000 is also caught by the 1900-2999 range check, so a
	# broken PARSE would still skip the row. 2000 is in range.
	exp_year = "9005,\\\"Jul 3, 2e3, 6:00:00 AM\\\",Exp Year Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# plain digits, out of range: parsing is not enough, pad2 pads but never truncates,
	# so "Jul 100" stored 2025-07-100 and "25:00:00 PM" stored T37. Both imported clean
	# and then broke `season` with BadActivityDate.
	big_day = "9006,\\\"Jul 100, 2025, 6:00:00 AM\\\",Big Day Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	big_hour = "9007,\\\"Jul 3, 2025, 25:00:00 PM\\\",Big Hour Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	feb30 = "9008,\\\"Feb 30, 2025, 6:00:00 AM\\\",Feb30 Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# minute and second were interpolated verbatim -- never parsed, never bounded
	exp_min = "9009,\\\"Jul 3, 2025, 6:1e1:00 AM\\\",Exp Min Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	big_sec = "9010,\\\"Jul 3, 2025, 6:00:99 AM\\\",Big Sec Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# 1e1 (=10) is an IN-RANGE second, so only the exponent refusal can reject it --
	# 6:00:99 above pins the range check instead, and pinned nothing about the parse.
	exp_sec = "9012,\\\"Jul 3, 2025, 6:00:1e1 AM\\\",Exp Sec Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	# a large plain-digit hour must not overflow U64 in the +12 and crash the
	# import
	ovf_hour = "9011,\\\"Jul 3, 2025, 18446744073709551615:00:00 PM\\\",Overflow Probe,Ride,3600,10.00,20,3600,10000.0,0,140,,"
	sh!("mkdir -p '${dir}' && printf '%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n%s\\n' \"${h}\" \"${r1}\" \"${r2}\" \"${junk}\" \"${exp_id}\" \"${exp_day}\" \"${exp_hour}\" \"${exp_year}\" \"${big_day}\" \"${big_hour}\" \"${feb30}\" \"${exp_min}\" \"${big_sec}\" \"${ovf_hour}\" \"${exp_sec}\" > '${dir}/activities.csv'")
}

sfloat : Str -> F64
sfloat = |s| F64.from_str(Str.trim(s)).ok_or(0.0)

str_to_i64 : Str -> I64
str_to_i64 = |s| I64.from_str(Str.trim(s)).ok_or(0)

is_nonempty : Str -> Bool
is_nonempty = |s| !(Str.is_empty(Str.trim(s))) and Str.trim(s) != "null"

# print a check result; abort the run on the first failure.
# the failing check is where a botched fixture write SURFACES, so the
# real cause is printed here — check! knows no db and no HOME, and with one
# fixed log path it does not need to.
# ONE line per check that PASSED (a failing check aborts anyway), so a driver
# can assert it ran the checks it contains. Costs ~12ms per assertion (+15%
# on the offline suite), accepted: a whole `else if` branch in this file went
# dead — six assertions silently stopped running while the driver printed
# PASS — and counting is the only thing that catches that shape (`if/else if`
# on a Bool gets no redundancy analysis; a `match` on a tag would have been a
# build error).
# PER PROCESS, not a fixed path: `sh` is a child of this binary, so
# `$PPID` in the script is this driver's pid — each invocation gets its own
# tally. Roles repeat (`E2E_MODE=stops` runs six times per `just e2e-sync`), so
# the mode was never a per-run identity: two drivers on one file inflate each
# other's counts, and a mid-run reset produces `498 == 774` with all 774
# printing ok — indistinguishable from the silent-removal regression the
# guard exists to catch. `$PPID` and not mktemp: the path must be recomputed
# identically by check!, reset_checks! and checks_ran_exactly! without
# threading state; the MODE stays in the name so a leftover says which driver.
checks_log! : {} => Str
checks_log! = |{}| ".e2e-checks.${env_or!("E2E_MODE", "e2e")}.$PPID"

# Asserts on the FILE, not the string checks_log! returns: resolving the path in a
# separate `sh -c` never observes the file the appends land in, and single-quoting
# the path would stop `$PPID` expanding, so every run would append to one file
# literally named `.e2e-checks.e2e.$PPID` while these checks still printed ok.
# So: look for the file whose name carries this process's pid, require it
# non-empty — only the real append path makes that true — at the END of a
# driver, after hundreds of appends (at the start reset_checks! just deleted
# it, so any statement is true under every implementation). The absence half
# is the old shared tally name: reset removes it on entry, so finding it here
# means something in THIS run wrote it. Called by every driver: the floor
# drivers are exactly the ones that structurally cannot notice a shared tally.
tally_is_scoped! : {} => Try({}, _)
tally_is_scoped! = |{}| {
	mypid = Str.trim(sh!("echo $PPID"))
	mode = env_or!("E2E_MODE", "e2e")
	check!("this driver's appends landed in a tally named for its own process", mypid != "" and Str.trim(sh!("[ -s '.e2e-checks.${mode}.${mypid}' ] && echo yes || echo no")) == "yes")?
	check!("...and the shared name two runs would collide on is unused in this directory", Str.trim(sh!("[ -e '.e2e-checks.${mode}' ] && echo shared || echo scoped")) == "scoped")
}

# Fails LOUDLY: sh! swallows exit codes, and a reset that silently does not
# happen leaves a stale tally that makes the floor pass for a driver that
# ran nothing — so verify the file is gone. The litter collector is its own
# function, so the probe exercises the SHIPPED code rather than a copy — a
# re-derived copy agrees with itself while the real path is wrong.
# `.e2e-checks.*.*` needs TWO dots, so the legacy name is never a candidate;
# the numeric `case` skips a non-pid suffix, keeping a literal `.$PPID` file
# (a quoting fault's shape) from being collected. The sweep's run-condition
# is ONE definition with two call sites, so an edit to it cannot leave the
# probe asserting the wrong world.
#
# Probe the CAPABILITY, not the binary's existence: a `ps` that exists but
# rejects `-p` passes `command -v`, and the sweep would then delete every
# tally including a live owner's. `$$` is the probing shell, guaranteed
# alive. `$$` and NOT `$PPID`: real hidepid discriminates on UID and a
# spawned shell inherits the driver's uid, so the two forms are
# byte-identical on every shape tied to a real mechanism, and $$ needs one
# assumption fewer (PPID is not updated on reparenting).
#
# NOT covered, not fixable from here: a tally owned by ANOTHER USER's live
# run under uid-restricted /proc — invisible to ps, judged dead, deleted.
# Another user's LIVE process can be indistinguishable from a dead one. Also
# not covered: a ps that accepts -p, ignores it, exits 0 — tolerable because
# it fails LOUDLY at check 2 and destroys nothing.
ps_usable! : {} => Bool
ps_usable! = |{}| Str.trim(sh!("ps -p $$ >/dev/null 2>&1 && echo yes || echo no")) == "yes"

sweep_litter! : {} => {}
sweep_litter! = |{}| {
	if ps_usable!({}) {
		_ = sh!("for f in .e2e-checks.*.*; do [ -e \"$f\" ] || continue; p=$(printf %s \"$f\" | sed 's/.*\\.//'); case \"$p\" in ''|*[!0-9]*) continue ;; esac; ps -p \"$p\" >/dev/null 2>&1 || rm -f \"$f\"; done")
		{}
	} else {
		{}
	}
}

reset_checks! : {} => Try({}, _)
reset_checks! = |{}| {
	_ = sh!("rm -f ${checks_log!({})}")
	# ...and the old shared tally name, once, on entry: every checkout that ran the old
	# code holds a stale `.e2e-checks.<mode>`, so
	# the end-of-driver absence assertion would fire on the first run after
	# upgrading, in a worktree where nothing wrote it. Removing HERE and asserting
	# absence at the END makes the assertion mean "this run did not write it".
	# QUOTED, unlike checks_log!'s sites (which must expand $PPID): unquoted,
	# `E2E_MODE='*'` makes this `rm -f .e2e-checks.*`, deleting every concurrent
	# run's tally. Not reachable from the justfile — which is the argument this
	# file exists to distrust.
	_ = sh!("rm -f '.e2e-checks.${env_or!("E2E_MODE", "e2e")}'")
	# ...and sweep tallies whose OWNER IS GONE: a run interrupted before its guard
	# leaks its pid-named file, pids never repeat, and a blanket `rm -f` would
	# delete a concurrent run's live tally — so the sweep asks whether each owner
	# is alive.
	#
	# `ps -p`, NOT `kill -0`: on this platform `kill -0` exits 1 for EPERM,
	# indistinguishable from ESRCH (POSIX: the utility fails when the signal could
	# not be SENT), so it treated "alive but not mine" as dead. Measured against
	# pid 1: kill -0 -> 1, ps -p -> 0.
	#
	# GUARDED on `ps -p` WORKING via ps_usable!: unguarded, a non-zero `ps -p`
	# fires the loop's own `|| rm -f`, so every tally goes, live ones included —
	# the guard's `||` bails instead. Two operators, opposite effects; read each
	# site. Stated as an EXIT-STATUS PARTITION: every non-zero exit from the guard
	# bails (missing, flag-rejecting, visibility-restricted); only exit 0
	# proceeds. Measured degradations: no ps -> live AND dead both kept (leaks,
	# never destroys); ps present -> live kept, dead collected.
	#
	# The sweep is the only form reaching the interrupt path (Ctrl-C mid-suite);
	# pid reuse is why this is a tidy-up, not correctness — the scoped `rm -f`
	# above already removes THIS pid's file on entry.
	sweep_litter!({})
	left = Str.trim(sh!("wc -l 2>/dev/null < ${checks_log!({})} || echo 0"))
	if left == "0" {
		Ok({})
	} else {
		Stdout.line!("  FAIL could not reset the check tally — the floor guard would be meaningless")?
		Err(CheckFailed("could not reset the check tally"))
	}
}

# A floor, NOT an exact count — `>=`, so setting one to today's count does not
# make it exact: adding checks never fails it. It must be TIGHT (a floor far BELOW
# the actual count lets that many checks vanish silently); a tight
# floor only needs touching when checks are REMOVED, exactly the event that
# should force a conversation. run_all uses checks_ran_exactly!; the mock
# drivers keep floors. A tight floor costs something: one lost tally append
# (check!'s `echo x >>` under sh!'s swallowed exit code) reddens the run
# rather than being absorbed — loud is the right default for a guard.
# A driver that forgets reset_checks! or this call gets NO guard, silently.
checks_ran_at_least! : I64 => Try({}, _)
checks_ran_at_least! = |floor| {
	ran = str_to_i64(Str.trim(sh!("wc -l 2>/dev/null < ${checks_log!({})} || echo 0")))
	res = check!("this driver ran its checks (${I64.to_str(ran)} >= ${I64.to_str(floor)})", ran >= floor)
	_ = sh!("rm -f ${checks_log!({})}")
	res
}

# The EXACT variant, for a driver whose count is pinned rather than floored.
# A tight `>=` floor is not an exact one: `>=` never fails on a check ADDED, so
# a driver set to its exact count drifts back into slack silently (two checks
# added against a floor of 595 ran 597 and passed). `==` costs a deliberate
# bump per added check — but a forgotten bump FAILS THE RUN, where decay is
# silent.
# Both variants REMOVE the tally when done: per-process paths mean one file
# per invocation, and `just e2e-sync` starts fifteen with pids that never repeat.
# Deleted AFTER the guard's own `check!` (which appends a line); the result is
# bound and returned rather than ?-chained, so a failing guard still cleans up.
checks_ran_exactly! : I64 => Try({}, _)
checks_ran_exactly! = |expected| {
	ran = str_to_i64(Str.trim(sh!("wc -l 2>/dev/null < ${checks_log!({})} || echo 0")))
	res = check!("this driver ran exactly its checks (${I64.to_str(ran)} == ${I64.to_str(expected)})", ran == expected)
	_ = sh!("rm -f ${checks_log!({})}")
	res
}

check! : Str, Bool => Try({}, _)
check! = |name, cond|
	if cond {
		_ = sh!("echo x >> ${checks_log!({})}")
		Stdout.line!("  ok   ${name}")
	} else {
		Stdout.line!("  FAIL ${name}")?
		errs = sqlite_errors!({})
		_ =
			if Str.is_empty(errs) {
				Ok({})
			} else {
				Stdout.line!("  ↳ a fixture write ERRORED during this run — likely the real cause:\n${errs}")
			}
		Err(CheckFailed(name))
	}

# float check with tolerance: float equality is exact, so rounding fails it
check_near! : Str, F64, F64, F64 => Try({}, _)
check_near! = |name, got, want, tol|
	check!(name, (got - want).abs() < tol)

# Stands for the read window turning over: the counts stride keeps of the
# current window and quarter-hour are gone, as they are once the mark passes.
# A driver whose runs follow each other in seconds calls it where it means the
# next run to have a fresh window.
next_window! : Str => {}
next_window! = |db| {
	_ = sql!(db, "DELETE FROM config WHERE key IN ('strava_reads_window', 'strava_reads_window_mark', 'strava_reads_quarter', 'strava_reads_quarter_mark');")
	{}
}

# Strava's quarter-hour turns at :00, :15, :30 and :45 by the wall clock, and a
# run that crosses a mark rightly starts a fresh window and reads on in it, so a
# count that must land in one quarter-hour holds only for runs clear of a mark.
# Called where such an arm starts, with `secs` the longest its runs may take
# before their count is read: that long or more before the next mark it
# returns at once, and nearer than that it sleeps until just past the mark. An
# arm whose runs are given a deadline passes more than the deadlines summed,
# so no run allowed to finish crosses a mark. The sleep can outlast the
# harness's default command deadline, which would end it early and start the
# arm near the mark, so the shell is given a deadline past the longest sleep.
clear_of_quarter_mark! : U64 => {}
clear_of_quarter_mark! = |secs| {
	_ = exit_status_within!("s=$(( $(date +%s) % 900 )); if [ $s -gt ${(900 - secs).to_str()} ]; then sleep $(( 902 - s )); fi", secs + 10)
	{}
}
