app [main!] {
	core: "../core/package.roc",
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	net: "../net/package.roc",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	strength: "../strength/package.roc",
}

# stride — a local-first multi-sport training engine.
#
# This module is argv -> dispatch, plus the handful of effects that have no better
# home yet (`init!` and the four `config_*` effects) and the platform imports they
# need. Every other effect lives with its concern — Db (SQLite + migrations), Strava (OAuth + sync), Analyze/Plan/
# Import, and the report family (Report plus ReportSessions/ReportHealth/
# ReportSeason, split by read-command family in #196). See ADR 0001.
#
# The logic worth testing lives in pure modules — the training math by concern
# (Scoring, Fitness, Curves, Thresholds and the rest, Metrics for what they share),
# Sports (sport vocabulary), Render and the Render* screen modules
# (tables/formatting), Command (argv parsing), Config, Csv, Streams and Drain.
# Schema (DDL) is pure but carries no expects; it is type-checked only, and is
# not in the `just test` recipe.
#
# Two consumers, one contract: humans get tables (with legends and a verdict),
# LLM coaches get JSON by ASKING for it (--json, else STRIDE_FORMAT=json —
# nothing is inferred from the environment). The engine
# computes deterministically; the coach reasons and writes the plan back
# through the coaching-log commands. Neither does the other's job.

import pf.Stdout
import pf.Stdin
import pf.Env
import pf.OsStr
import pf.Http
import http.Request
import http.Response
import http.Method
import pf.Utc
import pf.Sleep
import Sql
import pf.Cmd
import pf.Path
import Csv
import Streams
import Dates
import Command
import Config
import Schema
import Drain
import Db
import Output
import Strava
import OpenMeteo
import Analyze
import Report
import ReportHealth
import ReportStrength
import ReportReview
import Setup
import ReportSeason
import ReportSessions
import Plan
import ThresholdTest
import Import
import RenderDoctor
import net.Client
import net.Seam

version : Str
version = "stride 0.36.0" # x-release-please-version

help_text =
	\\stride — a local-first, deterministic training analytics engine (built in Roc)
	\\Designed to be driven by an LLM coach (e.g. Claude Code) or by hand.
	\\
	\\USAGE
	\\    stride <command>
	\\
	\\Commands print human tables. Pass --json for machine output (or --human to
	\\force tables); nothing is inferred from the environment, so a tool asks.
	\\STRIDE_FORMAT=json sets a default for a whole shell session and the flag
	\\beats it. Use -- to end flag parsing when an argument is literally
	\\"--json": stride skip 5 --json -- --json
	\\
	\\SETUP (once)
	\\    setup [key=value]           the guided first run: Strava app, authorize, timezone,
	\\                                heart-rate zones, first sync; resumes where it stopped
	\\    init                        create ~/.stride and migrate the SQLite db
	\\    auth                        authorize with Strava (one-time paste flow; stores creds)
	\\    config                      list which keys are set (secrets marked);
	\\                                `config get` reads a value
	\\    config get <key>            read one key's value
	\\    config set <key> <value>    write one key (hr zone bounds, timezone, units, age,
	\\                                weather_lat, weather_lon, weather_place,
	\\                                strength_log_weight, workout_is_lifting, utc_offset_minutes,
	\\                                coach_panel, coach_agent, coach_resume)
	\\    config unset <key>          remove a key outright
	\\                                — FTP is derived, never set
	\\
	\\GET DATA
	\\    sync                        pull new activities + streams, and re-check the
	\\                                last 30 days for edits
	\\    sync --all                  re-read your whole Strava history from scratch (rarely needed)
	\\    weather [--refresh]         the 16-day forecast for your place, from Open-Meteo;
	\\                                fetched when the stored one is over three hours old
	\\    weather place <name> [--pick N]
	\\                                set the forecast's place by name; --pick chooses
	\\                                among the matches it lists
	\\    import <zip|dir>            load a Strava account export — no API creds needed
	\\    strength import <file|->    store strength sets from the JSON Strava's connector
	\\                                returned (`-` reads stdin)
	\\    analyze                     compute training metrics: load, zones, fitness,
	\\                                fatigue and form
	\\
	\\WHERE DO I STAND?
	\\    summary                     form, 7d/28d zones + polarization, derived FTP, per-sport
	\\    stats                       career + year-to-date totals per sport
	\\    doctor                      dataset health: coverage + how each activity was scored
	\\
	\\AM I IMPROVING?
	\\    tte <watts> [sport]         how long you could hold a power, from the critical power
	\\                                (CP) fit for the sport's family (default the ride family)
	\\    tte pace <pace> <sport>     the same from the critical-speed fit, at a pace
	\\                                like 4:10/km, 6:45/mi, 1:40/100m or 1:55/500m
	\\    reps [date]                 the same workout shape across sessions, rep by rep
	\\    progress [date] [asc|desc]  trend on a repeated workout, sport-aware lens
	\\                                (power→watts per heartbeat, distance→speed per
	\\                                heartbeat, rated→RPE);
	\\                                latest by default, oldest-first — desc reverses
	\\    compare [7d|28d]            the last 7 or 28 days vs the ones before (default 7d)
	\\    review [week|YYYY-MM-DD]    one Mon-Sun week: sessions and how they went, load, intensity, sports
	\\    season                      training blocks, monthly load, polarization, FTP
	\\    strength                    per-exercise top-set progression, e1RM trends + monthly
	\\                                tonnage, each with its coverage stated
	\\    exercises <words>...        the library's exercises your words find: a movement,
	\\                                muscle, equipment or name, e.g. pull with dumbbells;
	\\                                without=<words> leaves some out
	\\    top <metric> [n] [sport]    best sessions by a metric — hr, load, power,
	\\                                intensity, distance, time or output
	\\
	\\WHAT HAPPENED?
	\\    activities [limit] [sport]  recent sessions with metrics (default 30)
	\\    activity <id>               one session in depth: zones, bests, hard minutes
	\\    load [days]                 fitness/fatigue/form series (default 90)
	\\    power-curve [days] [sport] [setting]
	\\                                power-duration curve + Critical Power;
	\\                                a setting (indoor, outdoor) narrows the curve
	\\    pace-curve [days] [sport] [setting]
	\\                                speed-duration curve + Critical Speed; name a
	\\                                sport, and a setting (treadmill,
	\\                                open water) for the other one
	\\
	\\WHAT SHOULD I DO?
	\\    plan                        planning bundle: summary + open sessions + 14d
	\\    plan add <date> <type> <detail> <rationale> [target]
	\\                                add a planned session; the optional target is
	\\                                3x12:00@230W, 1x60:00@HR125-147, 1x90:00@Z2,
	\\                                1x45:00@RPE6, 5x4:00@4:10/km, 10x100m@1:40/100m
	\\                                or 6x500m@1:55/500m
	\\    week                        this week's sessions (Mon-Sun, all statuses)
	\\    week all                    upcoming + this week + last week
	\\    complete <session_id> [activity_id]
	\\                                mark done (bare = rest day)
	\\    complete latest             close the open session on the latest activity's
	\\                                day with that activity — the word, not an id
	\\    skip <session_id> <reason> [activity_id|none]
	\\                                mark skipped — name the activity done instead,
	\\                                or `none` to release an existing link
	\\    relabel <session_id> <type> <detail> [rationale]
	\\                                fix a session's label, any status — links,
	\\                                status and metrics stay untouched
	\\    rate <activity_id|latest> <1-10|none>
	\\                                session-RPE — scores strength honestly
	\\    mark <activity_id> <ftp20|ramp|cp3-12|tt30|css|5k|3k> [--apply-zones]
	\\                                mark a session as a threshold test; it sets
	\\                                that sport's threshold for 90 days
	\\    unmark <activity_id>        the session is no longer a threshold test
	\\    tell <run|ride|row|swim> <effort|none> [--date=YYYY-MM-DD] [--open-water]
	\\                                tell stride one recent best effort, which sets
	\\                                that sport's threshold until a hard session or
	\\                                a test replaces it; `none` says there is none
	\\    untell <run|ride|row|swim>  forget the effort you told for that sport
	\\    event add <date> <name>    record an event you are training for
	\\    event remove <event_id>    delete an event target
	\\    events                      projected fitness, fatigue and form on each event
	\\                                date, from the open plan's targets of every kind
	\\    project <date> [plan]       fitness, fatigue and form on a date — recorded
	\\                                plan, or a hypothetical one (date=target pairs, echoed
	\\                                back, never stored)
	\\
	\\REFERENCE
	\\    zones                       the heart-rate zones in force, and power-zone watt
	\\                                ranges (7) from your FTP
	\\    viz                         what the window can be asked to show: its views, the
	\\                                request fields and how long a request lasts (launch
	\\                                the app once first)
	\\    viz show <field=value>... [--wait]
	\\                                ask the window to show something: view=, range=,
	\\                                cursor_day=, trace_day=, ghost_day=, trace_id=,
	\\                                ghost_id=, family=, layers=, capture=, pane=,
	\\                                setting=, place=, map_id=, each checked before it
	\\                                is written;
	\\                                --wait waits up to 10 seconds for the window's answer
	\\    viz picks [file|-]          store the coach's picks for an ask, as JSON from a file
	\\                                or stdin, and open the lifts tab on the first; alone,
	\\                                read the last set back
	\\
	\\FLAGS
	\\    --json                      machine output (beats STRIDE_FORMAT)
	\\    --human                     human tables, even for tool callers
	\\    --help, -h                  show this help
	\\    --version                   show version
	\\    --all                       sync only — re-read the whole history
	\\    --                          end flag parsing, so a following
	\\                                --json is a literal value
	\\
	\\FIRST RUN
	\\    Run `stride setup` in a terminal. It creates the database, walks you through
	\\    a Strava API app and connecting your account, sets your timezone and
	\\    heart-rate zones, then syncs your history. Run it again and it carries on
	\\    where it stopped. An agent drives the same steps with `stride setup --json`.

# main! stays thin: parse argv into a typed Command (pure, in Command.roc), then
# dispatch. All arity/count validation lives in the parser and is unit-tested there.
# Its type is inferred: on the pinned compiler an annotation of
# `List([Utf8(Str), UnixBytes(List(U8)), WindowsU16s(List(U16))]) => Try({}, _)`
# crashes type-checking, and the inferred type is the same one.
main! = |raw_args| {
	# basic-cli hands over the arguments the user typed — no program name at index 0 —
	# as an OS-native tag union: that union IS `OsStr`
	# (Utf8 | UnixBytes raw argv | WindowsU16s UTF-16 code units). OsStr.display decodes ALL
	# three, including Windows UTF-16, best-effort (invalid text -> U+FFFD). This is why macOS +
	# Linux + Windows all Just Work here: the platform owns the decoding, not us.
	args = List.map(raw_args, |a| OsStr.display(a))
	# explicit format flags (#162): --json / --human anywhere in argv beat the
	# environment. basic-cli has no setenv and json_mode! is consulted from
	# every error path, so rather than thread a mode through the whole output
	# layer, the flag re-execs THIS binary with STRIDE_FORMAT set for the child.
	# It is a shim, and an honest one: it costs ~10 ms and one extra process,
	# and it now OWNS the exit code of every flagged invocation, which is why
	# reexec_with_format! propagates the child's status verbatim (#163 made
	# those codes carry meaning, so the propagation is load-bearing, not tidy).
	#
	# The child's args are prefixed with `--` so its own parse treats every
	# token as literal: that is what makes recursion impossible AND what keeps
	# an escaped `stride skip 5 -- --human` from being re-read as a flag by the
	# child. Argv is re-encoded via OsStr.display,
	# which is lossy for non-UTF8 bytes — only on the flag path, and stride
	# arguments are ids, dates and words in practice.
	split = Command.split_format_args(args)
	match split.mode {
		Auto =>
			match Command.parse(split.rest) {
				# Asking what stride can do — bare, or `--help` — is a question,
				# not a failure, so it stays exit 0 in both modes (#163). A
				# machine asking it got a screen of prose it could not parse
				# (#180); it now gets the same question answered as DATA: the
				# command list. `--help` and a bare call are the same request,
				# so they get the same answer rather than one becoming an error.
				Err(ShowHelp) =>
					if Output.json_mode!({}) {
						# subcommands and flags separately: the unknown-command envelope says "run
						# `stride` for the list", so the list must lead to everything runnable,
						# --version included.
						# Records, not bare names (#219): a name list lets an agent enumerate and
						# nothing more — no argument shape, no mutates, no network, no schema. ADR 0000
						# s10 declines an MCP server because the CLI plus versioned JSON already IS the
						# agent interface; this is that claim made true.
						# `--` and `-h` are listed because the binary accepts them: `--` ends flag
						# parsing and is the ONLY way to pass an argument beginning with `--json`.
						# The flags are the global ones, as bare strings; a flag only one form
						# reads (`--all`, `--refresh`, `--wait`) is in that form's `args`.
						# `help`/`--help`/`-h` are filtered because they answer WITH this list (a loop);
						# `--version` because it belongs in `flags`.
						Output.emit_ok!({
							commands: List.keep_if(Command.specs, |s| !(Str.starts_with(s.name, "-")) and s.name != "help"),
							flags: ["--json", "--human", "--help", "-h", "--version", "--"],
							# once, not repeated on every form. A caller's effective set for
							# a form is this list PLUS that form's `error_codes` — the split
							# is the information: a database that will not open is not worth
							# retrying, and `no_power_data` on `tte` says something about the
							# data rather than the machine.
							universal_error_codes: Command.universal_error_codes,
						})
					} else {
						Stdout.line!(help_text)
					}
				# an unknown command is an invocation error (#163): machines get
				# an envelope, humans still get the help text, both exit non-zero
				Err(UnknownCmd(name)) =>
					if Output.json_mode!({}) {
						Output.err_out!("unknown_command", "no such command '${name}' — run `stride` for the list")
					} else {
						Stdout.line!(help_text)?
						Err(Exit(1))
					}
				Err(Usage(u)) => Output.usage!(u)
				Err(BadCount(s)) => Output.err_out!("bad_count", "expected a number, got '${s}'")
				Err(DidYouMean(s)) => Output.err_out!("usage", "did you mean `stride ${s}`?")
				Err(BadDirective(why)) => Output.err_out!("bad_directive", "${why}; nothing was written")
				Ok(cmd) => run_command!(cmd)

			}
		ForceJson => reexec_with_format!(split.rest, "json")
		ForceHuman => reexec_with_format!(split.rest, "human")
	}
}

# Re-run THIS executable with STRIDE_FORMAT pinned for the child; stdio is
# inherited, so output streams exactly as if the child were the process.
# The program is Env.exe_path!(), never the bare name: a name re-resolves
# through PATH for the child, so a shadowing entry could run a DIFFERENT binary
# than the one executing. Killing the parent orphans the child — inherent to
# re-exec, and the reason this stays a shim rather than growing features.
reexec_with_format! : List(Str), Str => Try({}, _)
reexec_with_format! = |cleaned, fmt| {
	self = Env.exe_path!()?
	# `--` first: the child parses every remaining token as literal
	child_args = List.prepend(List.map(cleaned, OsStr.from_str), OsStr.from_str("--"))
	match Cmd.new(Path.to_os_str(self)).args(child_args).env(OsStr.from_str("STRIDE_FORMAT"), OsStr.from_str(fmt)).call!() {
		Ok(_) => Ok({})
		# the child already printed its own error surface (envelope or human
		# text) — carry its STATUS verbatim and print nothing more. Exit(code)
		# is the one error the platform reports silently; anything else would
		# stack a Roc runtime banner on top of the child's own message. A child
		# killed by a signal exits 128 + the signal, as a shell reports it.
		Err(BadExitStatus(out)) =>
			match out.status {
				Exited(code) => Err(Exit(code))
				Signaled(signal) => Err(Exit(128 + signal))
			}
		Err(e) => Err(ReexecFailed(e))
	}
}

# THE boundary between platform failures and the published contract (#183).
#
# An uncaught platform error reaches main! as an opaque tag and the platform
# prints `Program exited with error: <Tag>` to STDERR with empty stdout — no
# code, no envelope, nothing a machine can branch on — and that is what a
# new user meets on a query before `stride init`. Catching here rather
# than at each of the many platform call sites means one place decides, and a failure
# that reaches a caller without a code is a missing arm in this match rather
# than a habit nobody enforced.
#
# Err(Exit(_)) passes through untouched: that is stride's own clean signal,
# raised by err_out! AFTER it has already printed the envelope. Converting it
# here would print a second one.
run_command! : Command.Command => Try({}, _)
run_command! = |cmd|
	match dispatch!(cmd) {
		Ok(_) => Ok({})
		Err(Exit(code)) => Err(Exit(code))
		# SQLite collapses "absent" and "present but unopenable" into one code,
		# and the remedy differs: `init` fixes the first and loops forever on the
		# second (permissions, a directory where the file should be, an immutable
		# flag, a folder this process may not write). Ask the filesystem which
		# one it is, and for a present one whether this process may write its
		# folder, where SQLite must create the database's -wal and -shm files.
		Err(SqliteErr(CanNotOpen, _)) => {
			p = Db.db_path!({})?
			# a directory at the db path answers False to is_file! but is very
			# much "present and unopenable" — the case `init` cannot fix either
			exists = ((Path.is_file!(Path.utf8(p))) ?? False) or ((Path.is_dir!(Path.utf8(p))) ?? False)
			if exists {
				unwritable = Db.unwritable_folder!({})
				Output.err_out!("unreadable_database", Output.unreadable_database_msg(p, unwritable, Str.is_empty(unwritable)))
			} else {
				w = (Db.elsewhere!({})) ?? { other_db: "", note: "" }
				if Str.is_empty(w.note) {
					Output.err_out!("no_database", "no database at ${p} yet — run `stride setup`: it creates the database, connects your Strava account and syncs your history (to load a Strava export instead, `stride init` creates an empty database for `stride import`)")
				} else {
					Output.err_out!("database_elsewhere", w.note)
				}
			}
		}
		# A stored config value the engine cannot parse. Converted HERE rather than at
		# each call site: several commands load config, and the remedy is identical for
		# all of them -- name the key, echo the stored text (#206).
		Err(UnreadableConfig(key, raw)) => Output.unreadable_config!(key, raw)
		# the home rule refused: its message names the variable and the value
		Err(NoHome(msg)) => Output.err_out!("no_home", msg)
		# the only database sits under the folder HOME names; nothing was created
		Err(DatabaseElsewhere(note)) => Output.err_out!("database_elsewhere", note)
		# ...and the sibling tag: a missing client credential surfaces here from any
		# command that refreshes a token, and its remedy is the setup instructions, not
		# `internal_error`.
		#
		# Safe to key on the TAG because `MissingEnv` has exactly one raiser,
		# `Strava.client_cred!`, and every call passes a client credential — so every
		# value this arm sees fits the remedy. Raise `MissingEnv` for some other
		# variable and this arm will hand out Strava setup instructions for it.
		Err(MissingEnv(name)) => Output.missing_client_creds!(name)
		# a test seam naming a host it may not: nothing was sent
		Err(RefusedApiBase) => Output.err_out!("refused_api_base", Seam.refusal("STRIDE_API_BASE", "Strava"))
		# A stored date the engine refuses to guess at. Converted HERE, at the one
		# boundary, because four commands can RAISE these tags and the remedy depends on
		# the TABLE rather than the command. One other reader still absorbs: `load`
		# collapses an unreadable day to epoch 0 (a fabricated 1969 week in the rollup
		# view). `stats` and `doctor` never parse a date — they compare start_local as
		# bytes in SQL, so an unreadable value joins or leaves a window by string order;
		# a different failure, named separately.
		Err(BadActivityDate(raw, id)) => Output.unreadable_activity_date!(raw, id)
		# Same CODE, different wording. The time half's `raw` is a COMPONENT of start_local,
		# never the column, so the date message's reproduction handle would name a string
		# that is not stored: `DELETE FROM activities WHERE start_local='T37:00:00'` matches
		# zero rows.
		Err(BadActivityTime(raw, id)) => Output.unreadable_activity_time!(raw, id)
		Err(BadDailyLoadDay(raw)) => Output.unreadable_daily_load_day!(raw)
		Err(SqliteErr(NotADatabase, _)) => {
			p = (Db.db_path!({})) ?? "the database"
			Output.err_out!("corrupt_database", "${p} is not a readable SQLite database — restore a backup or re-run `stride init` against a fresh path")
		}
		# another sync holds this database (Strava.one_sync!): nothing was asked
		# of Strava, and the running one carries on
		Err(SyncRunning(why)) => Output.err_out!("sync_running", why)
		# this sync went quiet past the staleness bound and another took the
		# database over; it stopped before its next request (Strava.keep_claim!)
		Err(LostSyncLock) => Output.err_out!("sync_lock_lost", "this sync went quiet for more than ten minutes and another sync took the database over, so it stopped before its next request; everything it fetched is stored")
		# A database opened read-only refuses every write with ReadOnly, which is
		# what a process that may read the stride folder but not write it meets
		# once the database's -wal and -shm files exist, so it says why.
		Err(SqliteErr(ReadOnly, msg)) =>
			Output.err_out!("database_error", Output.refused_msg("ReadOnly", msg, Db.unwritable_folder!({})))
		Err(SqliteErr(code, msg)) =>
			Output.err_out!("database_error", Output.refused_msg(Str.inspect(code), msg, ""))
		# Strava ANSWERED, with a status the caller must distinguish: an expired
		# or revoked token is the routine one and has a code already, rate limits
		# need their own so a caller can back off, and anything else is Strava's
		# problem rather than a stride bug. Without the split they all land in
		# internal_error, telling users to file an issue for an expired token.
		Err(HttpStatus(status, body)) =>
			if status == 401 or status == 403 {
				# `body` was bound and DISCARDED here, unlike the strava_error arm below.
				# That flattened two 401s with different causes and different
				# remedies into one message: a dead credential, where `stride auth` is
				# right, and a resource that keeps 401ing after the token was successfully
				# refreshed twice — a missing scope or a clock skew, where re-authing with
				# the same scope will not help. This arm's justification for flattening is
				# that the remedy is identical for all of them; that premise fails here,
				# so pass the diagnosis through rather than printing a fix that does not fit.
				Output.err_out!("not_authenticated", "Strava rejected the credentials (HTTP ${(status).to_str()}): ${clip_msg(body)}")
			} else if status == 429 {
				Output.err_out!("rate_limited", "Strava rate limit reached (HTTP 429) — wait for the window to reset and retry")
			} else {
				Output.err_out!("strava_error", "Strava returned HTTP ${(status).to_str()}: ${clip_msg(body)}")
			}
		# Strava answered a page of the activity list with a body the decoder
		# cannot read; the pages before it are stored, and the reason names
		# the field where one is to blame
		Err(ActivityDecodeFailed(page, why)) =>
			Output.err_out!("strava_error", "Strava's activity list, page ${page.to_str()}, did not decode: ${clip_msg(why)}")
		# Strava never answered: DNS, TLS, connection refused. Client.detail
		# words the failure the way the weather fetch words its own.
		Err(HttpErr(e)) =>
			Output.err_out!("network_unreachable", "could not reach the Strava API (${clip_msg(Client.detail(e))}) — check the connection and retry")
		# a paste flow with nothing on stdin
		Err(EndOfInput) =>
			Output.err_out!("stdin_closed", "stdin closed before input arrived — `stride auth` needs a terminal to paste into")
		# anything else still becomes an envelope rather than a runtime banner;
		# the inspected tag rides in the message so the report is actionable
		Err(other) =>
			Output.err_out!("internal_error", "unhandled failure: ${clip_msg(Str.inspect(other))} — please open an issue with the command you ran")
	}

# An inspected tag carries whatever payload it holds — a 200 KB error body
# produced a 200,157-byte single-line envelope in review, and response bodies
# can carry credentials. Clip before it reaches stdout.
clip_msg : Str -> Str
clip_msg = |s| {
	bytes = Str.to_utf8(s)
	if List.len(bytes) <= 200 {
		s
	} else {
		"${Str.from_utf8_lossy(List.take_first(bytes, 200))}… (truncated)"
	}
}

dispatch! : Command.Command => Try({}, _)
dispatch! = |cmd|
	match cmd {
		Command.Init => init!({})
		Command.Auth => Strava.auth!({})
		Command.Setup => Setup.setup!(None)
		Command.SetupWith(key, val) => Setup.setup!(Pair(key, val))
		Command.Sync(all) => Strava.sync!(all, |p| Analyze.settle!(p, Plan.refresh_all_target_results!))
		Command.WeatherShow(forced) => OpenMeteo.weather!(forced)
		Command.WeatherPlace(name, pick) => OpenMeteo.place_cmd!(name, pick)
		Command.Analyze => Analyze.analyze!(Plan.refresh_all_target_results!)
		Command.Summary => Report.summary!(ReportHealth.test_due!)
		Command.Stats => ReportHealth.stats!({})
		Command.Plan => Plan.plan_bundle!(ReportHealth.test_due!)
		Command.Doctor => ReportHealth.doctor!({})
		Command.Zones => ReportHealth.pz!({})
		Command.Strength => ReportStrength.strength!({})
		Command.Exercises(a) => ReportStrength.exercises!(a)
		Command.VizCaps => ReportHealth.viz_caps!({})
		Command.VizTick(t) => ReportHealth.viz_tick!(t)
		Command.VizPicks(src) => ReportHealth.viz_picks!(src, Import.read_text!(src))
		Command.VizPicksRead => ReportHealth.viz_picks_read!({})
		Command.VizShow(d) => ReportHealth.viz_show!(d, Command.given_fields(d))
		# a machine calls this alongside schema_version to negotiate, so it
		# answers in the envelope like every other query (#182)
		Command.Version => Output.out!({ version: Str.drop_prefix(version, "stride ") }, |p| "stride ${p.version}")
		Command.Compare(period) => Report.compare!(period)
		Command.Review(date) => ReportReview.review!(date)
		Command.Activities(c, sport) => ReportSessions.activities!(c, sport)
		Command.Top(metric, c, sport) => ReportSessions.top!(metric, c, sport)
		Command.Import(src) => Import.import_archive!(src)
		Command.StrengthImport(src) => Import.import_strength_log!(src)
		Command.Rate(target, rpe_str) => Plan.rate!(target, rpe_str)
		Command.Mark(id, kind, apply_zones) => ThresholdTest.mark!(id, kind, apply_zones)
		Command.Unmark(id) => ThresholdTest.unmark!(id)
		Command.Tell(sport, effort, date, open_water) => ThresholdTest.tell!(sport, effort, date, open_water)
		Command.Untell(sport) => ThresholdTest.untell!(sport)
		Command.Progress(name, sort) => ReportSessions.progress!(name, sort)
		Command.Tte(watts, sport) => ReportHealth.tte!(watts, sport)
		Command.TtePace(pace, sport) => ReportHealth.tte_pace!(pace, sport)
		Command.Reps(date) => ReportSessions.reps!(date)
		Command.Activity(id_str) => ReportSessions.activity!(id_str)
		Command.Load(days) => Report.load_series!(days)
		Command.PowerCurve(days, sport, setting) => ReportHealth.power_curve!(days, sport, setting)
		Command.PaceCurve(days, sport, setting) => ReportHealth.pace_curve!(days, sport, setting)
		Command.Season => ReportSeason.season!({})
		Command.WeekView => Plan.plan_view!(ThisWeek)
		Command.WeekViewAll => Plan.plan_view!(AllTime)
		Command.PlanAdd(date, session_type, detail, rationale) => Plan.plan_add!(date, session_type, detail, rationale, NoTarget)
		Command.PlanAddT(date, session_type, detail, rationale, target) => Plan.plan_add!(date, session_type, detail, rationale, Target(target))
		Command.Relabel(session_id, session_type, detail) => Plan.relabel!(session_id, session_type, detail, KeepRationale)
		Command.RelabelWith(session_id, session_type, detail, rationale) => Plan.relabel!(session_id, session_type, detail, SetRationale(rationale))
		Command.EventAdd(date, name) => Plan.event_add!(date, name)
		Command.EventRemove(event_id) => Plan.event_remove!(event_id)
		Command.Events => Plan.events!({})
		Command.Project(date) => Plan.project!(date, Recorded)
		Command.ProjectWith(date, plan) => Plan.project!(date, Hypothetical(plan))
		Command.Complete(session_id, activity_id) => Plan.complete!(session_id, activity_id)
		Command.CompleteRest(session_id) => Plan.complete_rest!(session_id)
		Command.CompleteLatest => Plan.complete_latest!({})
		Command.Skip(session_id, reason) => Plan.skip!(session_id, reason, NoSub)
		Command.SkipWith(session_id, reason, activity_id) => Plan.skip!(session_id, reason, Sub(activity_id))
		Command.ConfigList => config_list!({})
		Command.ConfigGet(key) => config_show!(key)
		Command.ConfigSet(key, val) => config_store!(key, val)
		Command.ConfigUnset(key) => config_unset!(key)

	}

config_show! : Str => Try({}, _)
config_show! = |key|
	# A derived key must not be READ back either: pre-derivation databases still
	# hold ftp_ride rows, and echoing the stored value keeps the "looks like it
	# worked" trap alive — a number the engine never consults. Refusing to set while
	# still printing is half a fix. `known_key` deliberately excludes the derived
	# family so the two cannot both claim a key.
	if (Config.is_derived(key))
		Output.err_out!(
			"derived_key",
			"${key} is derived from your power history, not configured. Any value stored under this key is ignored (older databases may still hold one). `stride summary` shows the value actually in use.",
		)
	# ...and a key the engine looks up NOTHING for is its own answer, not `not_set`: that
	# reads as "the key is fine, it is just empty" and invites storing a value nothing reads.
	#
	# Before the db is opened, because whether the binary recognises a key is a fact about
	# the BINARY: a typo gets the same answer on a fresh install as on a populated one.
	else if (!(Config.known_key(key)))
		Output.err_out!("unknown_key", unknown_key_message(key))
	else {
		# only the paths that actually read a value open the db
		path = Db.open_db!({})?
		if (Config.is_secret(key))
		# confirm set-ness without leaking the value
			match Db.config_opt!(path, key)? {
				# redacted must be Bool-TYPED, not a bare `True` tag: the new builtin JSON
				# serializes a bare tag as the string "True". Config.is_secret(key) is Bool
				# and is True here (we're inside the is_secret branch).
				# An EMPTY value is `not_set`, not a set-but-blank secret. Same rule as the
				# non-secret arm below, and for the same reason.
				Found(v) =>
					if (v == "")
						Output.err_out!("not_set", "(not set)")
					else
						Output.out!({ key, value: "<redacted>", redacted: Config.is_secret(key) }, |_| "${key} = <redacted> (secret — stored in the db, not shown)")

				NotFound => Output.err_out!("not_set", Config.not_set_text(key))
			}
		else
			match Db.config_opt!(path, key)? {
				# An empty ROW is not a set key. Every read path in the engine already says
				# so — `Db.roc` collapses `''` and absent to the same `NoTz`, and `doctor`
				# reports the identical UTC fallback for each — so `config get` answering
				# success with `value: ""` is the outlier: it makes this command
				# disagree with bare `config`, which lists only keys holding a value.
				Found(v) =>
					if (v == "")
						Output.err_out!("not_set", Config.not_set_text(key))
					else
						Output.out!({ key, value: v }, |p| p.value)

				NotFound => Output.err_out!("not_set", Config.not_set_text(key))
			}
	}

# Bare `config`: the keys that hold a value, in reading order — "which config do
# I have set?" (`doctor` reports counts, not names).
#
# Values are NOT returned: a listing that returned them would dump every secret,
# defeating `config get`'s redaction by going around it. `redacted` marks which
# entries `config get` would refuse, so "set, and I may read it" is separable
# without a call per key.
#
# Every row that holds a value, MARKED, not filtered: a row the engine does not
# read stays visible, so a dead row can be seen and removed. `status` says which:
# `settable`, `managed` (stride's own bookkeeping), `derived` (stored, ignored),
# `unrecognised` (a retired name or a typo). `just schema-check` selects the settable/managed rows rather than
# trusting an upstream filter. The emptiness test is the SAME rule `config get`
# uses, decided in SQL once.
config_list! : {} => Try({}, _)
config_list! = |{}| {
	path = Db.open_db!({})?
	rows = Sql.query_many!({
		path: Path.utf8(path),
		query: "SELECT COALESCE(CAST(key AS TEXT), '') AS k FROM config WHERE COALESCE(CAST(value AS TEXT), '') <> '' ORDER BY key",
		bindings: [],
		rows: Sql.str("k"),
	})?
	entries = List.map(
		rows,
		|k| {
			key: k,
			status: if (Config.is_derived(k)) "derived" else if (Config.user_settable(k)) "settable" else if (Config.known_key(k)) "managed" else "unrecognised",
			redacted: Config.is_secret(k),
		},
	)
	Output.out!(
		{ keys: entries },
		|p| RenderDoctor.config_screen(p.keys),
	)
}

config_unset! : Str => Try({}, _)
config_unset! = |key| {
	path = Db.open_db!({})?
	existed =
		match Db.config_opt!(path, key)? {
			Found(_) => 1 == 1
			NotFound => 1 == 2
		}
	# Q1: a per-sport override falls back to the GLOBAL bound — when one exists. Read that
	# before the closure, beside `existed`, and let the message capture it: the payload and
	# `config_unset.json` stay a two-field `{key, removed}`. The read does not need to
	# live inside the message closure at all.
	global_present =
		match Str.split_first(key, "_max_") {
			Ok({ before, .. }) =>
				match Db.config_opt!(path, "${before}_max")? {
					Found(_) => True
					NotFound => False
				}

			Err(_) => False
		}
	Db.config_delete!(path, key)?
	# ONE branch per OUTCOME, not per key class: keyed on `known_key`, every
	# recognised key was told "stride will fall back to its default" — false for
	# half (removing hr_z1_max exits 1 with missing_config; hr_z2_max_ride really
	# does fall back). A per-sport override is `hr_zN_max_<sport>`; the underscore
	# AFTER `max` separates it from the global (#276).
	Output.out!(
		{ key, removed: existed },
		|p|
			if !(p.removed) {
				"${p.key} was not stored, so there was nothing to remove"
			} else if Config.is_derived(p.key) {
				"${p.key} removed — stride derives it from your power history anyway; `stride summary` shows the current value"
			} else if Config.is_client_credential(p.key) {
				# BOTH client credentials, by predicate rather than name-and-position:
				# `strava_client_id` must not fall to the `known_key` catch-all, which
				# never says the thing that matters: the next sync asks the user to
				# supply it by hand. Ordering cannot carry this: below `is_secret` such an
				# arm is unreachable.
				"${p.key} removed — stride cannot re-authenticate until you supply it again and run `stride auth`"
			} else if Config.is_session_credential(p.key) or Config.is_secret(p.key) {
				"${p.key} removed — stride is no longer authenticated; run `stride auth` to reconnect"
			} else if Config.is_zone_key(p.key) and Str.contains(p.key, "_max_") and global_present {
				"${p.key} removed — the global bound applies to this sport again"
			} else if Config.is_zone_key(p.key) and Str.contains(p.key, "_max_") {
				"${p.key} removed — and no global bound is set for that zone, so `summary` and `analyze` refuse until one is"
			} else if Config.is_zone_key(p.key) {
				"${p.key} removed — stride needs this bound; `summary` and `analyze` refuse until it is set again"
			} else if p.key == "timezone" or p.key == "utc_offset_minutes" {
				# `utc_offset_minutes` belongs HERE, not in the catch-all. It is user config —
				# one of the three settable families — never recomputed and never re-fetched,
				# and removing it collapses to the same state as removing `timezone`.
				"${p.key} removed — stride reads dates as UTC until a zone or offset is set"
			} else if p.key == "age" {
				"${p.key} removed — the zone check names no age formula"
			} else if p.key == "units" {
				# Its own branch rather than the catch-all, which would say "run `stride
				# doctor` if a command starts refusing" — nothing refuses. Removing this key
				# cannot break a command, it only changes how numbers are printed, and the
				# message says exactly that.
				"${p.key} removed — screens read in the units your logged lifting weights were entered in, metric until enough of them show which (`stride doctor` names it)"
			} else if p.key == "weather_lat" or p.key == "weather_lon" {
				"${p.key} removed — sync and `stride weather` fetch no forecast until a place is set again (`stride weather place <name>`)"
			} else if p.key == "weather_place" {
				"${p.key} removed — the forecast is shown by its coordinates"
			} else if p.key == "strength_log_weight" {
				"${p.key} removed — Strava-log weights read as per hand again from the next analyze"
			} else if p.key == "workout_is_lifting" {
				"${p.key} removed — Workouts with no recorded sets count in the easy, moderate and hard split again"
			} else if p.key == "trace_layers" {
				"${p.key} removed — the window's trace shows the blocks, with nothing on its right axis, from its next launch"
			} else if p.key == "coach_panel" {
				Config.coach_unset_text
			} else if p.key == "coach_agent" {
				"${p.key} removed — the coach panel runs whichever of Claude Code, Codex and Antigravity it finds, or the shell, from its next start"
			} else if p.key == "coach_resume" {
				"${p.key} removed — the coach panel reopens the coach's last conversation as it was left from its next start"
			} else if Config.is_bookkeeping(p.key) {
				"${p.key} removed — stride recomputes or re-fetches this one as needed"
			} else if Config.known_key(p.key) {
				# The catch-all is the SAFE default rather than the unrouted default. A
				# promise of "recompute or re-fetch" is false for any `known_key` member
				# not yet routed to its own arm. The sentence below is true of EVERY key
				# that reaches it, so a member added tomorrow and not routed inherits a
				# weaker message rather than a lie.
				"${p.key} removed — stride reads this key; run `stride doctor` if a command starts refusing"
			} else {
				"${p.key} removed — stride does not read it"
			},
	)
}

unknown_key_message : Str -> Str
unknown_key_message = |key|
	"${key} is not a key stride reads. ${Config.zone_key_hint(key)}${Config.known_key_summary} `stride config` lists what this database has set."

numeric_refusal : Str, Str -> Str
# arg_i64/arg_f64, NOT is_plain_int/is_plain_decimal. The predicates check SYNTAX; the
# readers use arg_*, which is the predicate PLUS from_str -- and from_str also rejects
# overflow. On the syntax half alone `config set utc_offset_minutes 99999999999999999999`
# would store a value unparseable at every read, so ignored forever. The write must accept
# exactly what the read can parse, so it calls the same function the read does.
numeric_refusal = |key, val|
	match Config.numeric_key(key) {
		Free => ""
		Int =>
			if (Dates.arg_i64(val).is_ok()) "" else "${key} takes a whole number — got '${val}'"
		Decimal =>
			if (Dates.arg_f64(val).is_ok()) "" else "${key} takes a number — got '${val}'"
	}

config_store! : Str, Str => Try({}, _)
config_store! = |key, val|
	# An empty value is REFUSED for every key class: it is not a write, and removal is
	# `config unset`. Accepting it would leave a row that reads as SET, so `sync` would
	# spend a round trip on an empty credential to be told 401.
	if (val == "")
		Output.err_out!(
			"bad_value",
			"an empty value is not a setting — use `stride config unset ${key}` to remove the row, or give ${key} a value",
		)
	# refuse the keys the engine derives — storing one would confirm a change that never
	# happens, since sport_ftp! reads power history and not config (ADR 0005)
	else if (Config.is_derived(key))
		Output.err_out!(
			"derived_key",
			"${key} is derived from your power history, not configured — stride uses the sport family's best 20-min power x 0.95 over the 60 days up to each activity, once one of those rides was hard by heart rate or none recorded it. Nothing to set; `stride summary` shows the current value, and `stride mark <activity_id> ftp20` marks an all-out session when there is none.",
		)
	# A write to a key the engine never reads is refused, matching `config get`: storing
	# it would confirm a value nothing will ever consult. Internal writers call
	# `Db.config_set!` directly and never pass through here.
	else if (!(Config.known_key(key)))
		Output.err_out!("unknown_key", unknown_key_message(key))
	# The enum half of the rule numeric_refusal enforces for numbers: `units`,
	# `strength_log_weight`, `trace_layers`, `coach_panel`, `coach_agent`,
	# `coach_resume` and `workout_is_lifting` take closed value sets. Refused
	# here so a typo cannot be stored, because every read resolves an
	# unrecognised value to its default (metric, per_hand, the blocks alone,
	# off, the agent the window finds, on, off), so a typo would echo back
	# and then do nothing.
	else if (key == "units" and !(Config.is_unit_value(val)))
		Output.err_out!(
			"bad_value",
			"units takes metric or imperial — got '${val}'",
		)
	else if (key == "strength_log_weight" and !(Config.is_log_weight_value(val)))
		Output.err_out!(
			"bad_value",
			"strength_log_weight takes per_hand or total — got '${val}'",
		)
	else if (key == "trace_layers" and !(Config.is_layers_value(val)))
		Output.err_out!(
			"bad_value",
			"trace_layers takes blocks, and heart_rate or w_prime_balance, joined by a comma, or none — got '${val}'",
		)
	else if (key == "coach_panel" and !(Config.is_coach_value(val)))
		Output.err_out!(
			"bad_value",
			"coach_panel takes on or off — got '${val}'",
		)
	else if (key == "coach_agent" and !(Config.is_agent_value(val)))
		Output.err_out!(
			"bad_value",
			"coach_agent takes claude, codex, agy or shell — got '${val}'",
		)
	else if (key == "coach_resume" and !(Config.is_resume_value(val)))
		Output.err_out!(
			"bad_value",
			"coach_resume takes on or off — got '${val}'",
		)
	else if (key == "workout_is_lifting" and !(Config.is_workout_lifting_value(val)))
		Output.err_out!(
			"bad_value",
			"workout_is_lifting takes on or off — got '${val}'",
		)
	else if (numeric_refusal(key, val) != "")
	# a stored value that parses nowhere is the same trap as one that is read
	# nowhere (Config.is_derived's comment) -- refuse it here rather than let
	# `config get` echo it back as though it took. numeric_refusal is pure and
	# called twice rather than bound, because the body is an if-expression and
	# a binding would need a block around the whole thing for no real gain.
		Output.err_out!("bad_value", numeric_refusal(key, val))
	else if (key == "age" and (((Dates.arg_i64(val)) ?? 0) < 1 or ((Dates.arg_i64(val)) ?? 0) > 120))
		Output.err_out!("bad_value", "age takes whole years from 1 to 120 — got '${val}'")
	# a weather coordinate: in range, and stored to two decimals, which the
	# write echoes so the athlete sees what the forecast will be asked for
	else if ((key == "weather_lat" or key == "weather_lon") and Config.coord_refusal(key, (Dates.arg_f64(val)) ?? 0.0) != "")
		Output.err_out!("bad_value", "${Config.coord_refusal(key, (Dates.arg_f64(val)) ?? 0.0)} — got '${val}'")
	else if key == "weather_lat" or key == "weather_lon" {
		path = Db.open_db!({})?
		stored = Config.coord_stored((Dates.arg_f64(val)) ?? 0.0)
		Db.config_set!(path, key, stored)?
		Output.out!({ key, value: stored }, |p| "${p.key} = ${p.value}")
	} else if key == "units" {
		# stored and echoed in its canonical spelling, whatever case it was typed in
		path = Db.open_db!({})?
		stored = Config.unit_canonical(val)
		Db.config_set!(path, key, stored)?
		Output.out!({ key, value: stored }, |p| "${p.key} = ${p.value}")
	} else {
		path = Db.open_db!({})?
		Db.config_set!(path, key, val)?
		# same contract as every query command: JSON envelope for tools, plain line for
		# humans. The refusal above already emits the envelope, so success must too. And a
		# SECRET is never echoed back — not to the terminal (shell history, CI logs) and
		# not into the JSON envelope — matching the redaction config get enforces.
		(if (Config.is_secret(key))
			Output.out!({ key, value: "<redacted>", redacted: Config.is_secret(key) }, |p| "${p.key} = <redacted> (stored)")
		else
			Output.out!({ key, value: val }, |p| "${p.key} = ${p.value}"))
	}

init! : {} => Try({}, _)
init! = |{}| {
	Db.refuse_if_elsewhere!({})?
	dir = Db.stride_dir!({})?
	# ignore AlreadyExists — idempotent init
	_ = Path.create_dir!(Path.utf8(dir))
	path = Db.db_path!({})?
	# Harden the directory BEFORE the schema runs, for the same reason open_db! does:
	# ensure_schema! enables WAL, which creates the -wal/-shm sidecars, and those hold
	# recently written pages. This is the very first run, so it is the one call where the
	# files do not exist yet — hardening only afterwards would leave the whole of init
	# as the exposure window it is meant to close.
	Db.secure_perms!(dir)?
	Db.ensure_schema!(path)?
	Db.secure_perms!(dir)?
	# init goes through Output.out! like every other command. The skill states an
	# absolute — "EVERY machine response is a versioned envelope" — which is only
	# true if the setup step honors it too.
	Output.out!({ database_path: path }, |p| "initialized ${p.database_path}")
}
