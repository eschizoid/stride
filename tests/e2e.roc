app [Context, program] {
	core: "../src/core/package.roc",
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-webserver/releases/download/0.22.0/BM2BUXA8mwbcoKPUfRV8cLtsUdnsSBPwjNLPRUJQAQ7Q.tar.zst",
}

# The whole native-Roc test harness is ONE basic-webserver app, and this module is
# its entry. `E2E_MODE` picks a role:
#   • (default / "e2e") run the offline check suite in init!, then exit
#   • "sync"            drive the real sync path (token refresh + activity/stream pull)
#                       against a running mock, then exit
#   • "skips"           drive the undecodable-stream skip path against a mock serving one
#   • "stops"           drive the stop reasons and the remedies each one names
#   • "notes"           drive the strength-description drain
#   • "laps"            drive a pool swim's laps against a mock serving a fixture folder
#   • "ids"             drive 64-bit activity ids from `id_str` through every surface
#   • "weather"         drive the forecast fetch and the place search against
#                       mocked Open-Meteo instances, one per answer shape
#   • "pace"            drive the waiting first sync against mocks sending Strava's
#                       read-limit headers
#   • "athlete"         print the SQL program that writes a fake athlete's fixtures from its
#                       spec (E2E_SPEC), the mock's files going to E2E_FIXTURE_DIR
#   • "random-athlete"  print a fake athlete's spec drawn from a seed (E2E_SEED)
#   • "mock"            serve the Strava endpoints the drivers hit, and Open-Meteo's
#                       two, and listen
# One binary — `just e2e` runs the offline suite; `just e2e-sync` starts the mock
# instances and points each driver at the one it needs.
#
# Each role is a module beside this one: E2eOffline runs the offline suite, E2eSync,
# E2eStops and E2eWeather hold the drivers, and E2eMock the mock's answers. The offline
# suite's checks live in one module per command group, which run_scenarios! calls in
# order, and E2eKit holds what every module shares, check! included. A new check goes
# in its group's module; tools/e2e-checks.sh reads every tests/*.roc as one source.
#
# The seams the drivers set, and humans never do:
#   • STRIDE_API_BASE points stride at the mock Strava; STRIDE_WEATHER_BASE at a
#     mocked Open-Meteo, one instance per answer shape, and STRIDE_WEATHER_TIMEOUT_MS
#     shortens the forecast timeout. The offline suite points STRIDE_WEATHER_BASE at a
#     loopback port nothing listens on, and asserts nothing does, so no run reaches the
#     real API.
#   • STRIDE_READS_PER_WINDOW and STRIDE_READS_PER_DAY shrink the rate-limit pacing, so
#     an arm that would cost a full read window is reachable in milliseconds, and
#     STRIDE_WINDOW_SECONDS shortens the read window and the wait a sync makes for the
#     next one.
#   • A limit seam can only LOWER a limit or SHORTEN the window: one able to raise it
#     would let a typo or a copied command line exhaust the athlete's own Strava API
#     app. A base seam set to a host its allow-list refuses fails the request loudly
#     (`refused_api_base`, or a weather fetch failed with the reason) and never falls
#     back to the real host.
# `just e2e-sync` starts several mock instances, varied by E2E_* flags; the recipe is the
# list. Each binds a free port the recipe picks for this run and hands to its drivers
# (MOCK_PORT, STRIDE_API_BASE and the per-driver bases, none of which has a default), so
# runs in two checkouts on one machine never meet. It needs no network and no
# credential (loopback mocks, a fake token row in a sandboxed HOME), runs in CI, and
# runs single-shot with no retries, so a flake is a defect to find.
#
# Every string the mock serves is short enough to live inline in a RocStr, so these
# drivers cannot see a heap-string bug: a change to the sync decode or bind path is run
# against real Strava data before it is called working.
#
# Scenario ids are positional: a `planned_sessions` row inserted mid-scenario shifts the
# auto-increment under every later fixed-id check (find them with
# `grep -nE '\["(complete|skip)", "[0-9]' tests/*.roc`). Add fixtures at the END of a
# scenario, and delete what you insert.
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
import pf.Server
import pf.Sleep
import E2eAthlete exposing [run_athlete!]
import E2eRandom exposing [run_random_athlete!]
import E2eKit exposing [env_or!, mock_port!]
import E2eMock exposing [mock_response!, with_rate_headers!]
import E2eOffline exposing [run_all!]
import E2eStops exposing [run_pace!, run_stops!]
import E2eSync exposing [run_ids!, run_laps!, run_notes!, run_skips!, run_sync!]
import E2eWeather exposing [run_weather!]

Context : {}

program = { init!, respond!, shutdown! }

# Run the entire suite in init!, then exit — the server never listens. Exit 0 on
# all-pass, 1 on the first failed check (which run_all! surfaces as an Err).
init! : () => Try({ config : Server.Config, context : Context }, [Exit(I64)])
init! = ||
	match env_or!("E2E_MODE", "e2e") {
		# serve the mock Strava API (the sync test's counterpart); listen + serve
		"mock" =>
			match U16.from_str(mock_port!({})) {
				Ok(port) => Ok({ config: Server.default_config.with_listen({ host: "127.0.0.1", port }), context: {} })
				Err(_) => {
					_ = Stdout.line!("MOCK_PORT is not a port number: ${mock_port!({})}")
					Err(Exit(2))
				}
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
		"laps" =>
			match run_laps!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		"ids" =>
			match run_ids!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# drive the weather fetch, the place search and their failure shapes
		# against the mocked Open-Meteo instances
		"weather" =>
			match run_weather!() {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# print a fake athlete's spec drawn from a seed
		"random-athlete" =>
			match run_random_athlete!({}) {
				Ok(_) => Err(Exit(0))
				Err(_) => Err(Exit(1))
			}
		# print the SQL program that writes a fake athlete's fixtures
		"athlete" =>
			match run_athlete!({}) {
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

shutdown! : Server.ShutdownReason, Context => Try({}, [Exit(I64)])
shutdown! = |_reason, _ctx| Ok({})
