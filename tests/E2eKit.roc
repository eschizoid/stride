# What every role of the e2e harness shares: the scenario context, running stride,
# sqlite3 and the shell, seeding streams, validating a payload against its schema,
# and check! and check_near!, which print the report lines tools/e2e-checks.sh
# reads.

import pf.Stdout
import pf.Cmd
import pf.OsStr
import pf.Env

E2eKit :: [].{
	# `tz` rides on Ctx so every scenario that touches the clock reads the SAME zone the
	# dates were computed in. A second literal lets the two zones drift apart.
	Ctx : { bin : Str, home : Str, db : Str, today : Str, d1 : Str, d2 : Str, tz : Str }

	# The payload at `path` (`.data`, or `.` for a whole envelope) of the
	# envelope the shell line `src` prints, checked against
	# schemas/v4/<schema>.json by tools/validate.jq: one line per violation,
	# each naming `label`, the command the payload came from, and the empty
	# string only when the payload conforms. A line that prints nothing, or
	# prints no JSON, is a violation too: jq prints nothing over an empty input,
	# so without this a command that crashed before printing would read as a
	# payload that conforms.
	payload_violations! : Str, Str, Str, Str => Str
	payload_violations! = |label, src, path, schema| {
		got = Str.trim(sh!("e2e_envelope=$(${src}); if [ -z \"$e2e_envelope\" ]; then echo 'e2e:empty'; elif ! printf '%s' \"$e2e_envelope\" | jq empty >/dev/null 2>&1; then echo 'e2e:not-json'; else printf '%s' \"$e2e_envelope\" | jq '${path}' 2>&1 | jq -n -r --slurpfile schema schemas/v4/${schema}.json -f tools/validate.jq 2>&1; fi"))
		if got == "e2e:empty" {
			"${label}: printed nothing, so no payload was validated against ${schema}.json"
		} else if got == "e2e:not-json" {
			"${label}: printed no JSON, so no payload was validated against ${schema}.json"
		} else if Str.is_empty(got) {
			""
		} else {
			Str.join_with(List.map(Str.split_on(got, "\n"), |line| "${label}: ${line}"), "\n")
		}
	}

	# Prints the violations a check is about to judge, since the check prints
	# only its own name, and hands them on.
	reported! : Str => Str
	reported! = |violations|
		if Str.is_empty(violations) {
			violations
		} else {
			_ = Stdout.line!(Str.join_with(List.map(Str.split_on(violations, "\n"), |line| "  ↳ ${line}"), "\n"))
			violations
		}

	# payload_violations! as the condition of a check, each violation printed
	payload_conforms! : Str, Str, Str, Str => Bool
	payload_conforms! = |label, src, path, schema| Str.is_empty(reported!(payload_violations!(label, src, path, schema)))

	# payload_violations! over the payload of `stride <cmd>` run against the
	# scenario's HOME, each violation printed
	validate_schema! : Ctx, Str, Str => Str
	validate_schema! = |ctx, cmd, schema| reported!(payload_violations!("stride ${cmd}", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${cmd} 2>/dev/null", ".data", schema))

	# One run of a form whose payload is checked on its fields AND validated:
	# a form that writes answers differently the second time (`complete latest`
	# finds nothing left open, `unmark` finds no test), so both judgments
	# read the one output this keeps in a file. The caller removes the file.
	run_to_file! : Ctx, Str => Str
	run_to_file! = |ctx, cmd| {
		f = Str.trim(sh!("mktemp"))
		_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${cmd} > '${f}' 2>/dev/null")
		f
	}

	# validate_schema!'s judgment over a payload run_to_file! kept
	validate_file! : Str, Str => Str
	validate_file! = |file, schema| reported!(payload_violations!("${schema}, kept in ${file}", "cat '${file}'", ".data", schema))

	# one jq filter over a payload run_to_file! kept
	jq_file! : Str, Str => Str
	jq_file! = |file, filter| Str.trim(sh!("jq -r '${filter}' '${file}' 2>&1"))

	# ── helpers ──────────────────────────────────────────────────────────

	# The port a mock binds, which MOCK_PORT names. Unset, it is 0, and the system
	# picks a free port, which the host prints in its `Listening on` line. The files
	# a mock keeps for its drivers are keyed by it.
	mock_port! : {} => Str
	mock_port! = |{}| env_or!("MOCK_PORT", "0")

	# A value the harness hands a driver: a mock's base or port. Every mock binds a
	# port chosen per run, so none has a default, and a driver started without one
	# says which it lacks and stops.
	from_harness! : Str => Try(Str, [SetupFailed(Str)])
	from_harness! = |name| {
		v = env_or!(name, "")
		if Str.is_empty(v) {
			_ = Stdout.line!("${name} is not set: this driver runs against the mocks `just e2e-sync` starts, and that recipe sets it")
			Err(SetupFailed(name))
		} else {
			Ok(v)
		}
	}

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
	# here: a stride error exits non-zero, and the interesting output is the
	# envelope it printed on the way out, which the Err payload carries. A shell
	# the harness could not run to its end stops the run (unfinished!).
	sh! : Str => Str
	sh! = |script| sh_within!(script, shell_deadline_ms!({}))

	# sh! with a deadline of its own, in milliseconds, for a script that waits
	# longer than sh!'s
	sh_within! : Str, U64 => Str
	sh_within! = |script, deadline_ms|
		match Cmd.new(OsStr.from_str("sh")).args(List.map(["-c", script], OsStr.from_str)).with_timeout_millis(deadline_ms).exec_output!() {
			Ok(o) => o.stdout_utf8
			Err(NonZeroExitCode(e)) => e.stdout_utf8_lossy
			Err(CommandTimedOut(t)) => unfinished!("the shell", script, "the harness's ${(t.timeout_ms // 1000).to_str()} s command deadline ended it")
			Err(CommandSaturated(_)) => unfinished!("the shell", script, "the platform refused to spawn it, every command slot taken")
			Err(FailedToGetExitCode(_)) => unfinished!("the shell", script, "its exit code was lost")
			Err(StdoutContainsInvalidUtf8(_)) => unfinished!("the shell", script, "what it printed is not UTF-8")
			Err(StdoutLimitExceeded(_)) => unfinished!("the shell", script, "it printed more than the platform keeps")
			Err(StderrLimitExceeded(_)) => unfinished!("the shell", script, "it wrote more to stderr than the platform keeps")
		}

	# Stops the run when a command the harness started did not run to its end:
	# the deadline ended it, the platform refused to start it, or its output or
	# exit code was lost. Its output is then unknown, and handing back the empty
	# string would pass every check that reads silence as success (no violation,
	# no error line, a text that does not say something). The FAIL line names
	# the command and why, and tools/e2e-checks.sh then finds every later check
	# missing.
	unfinished! : Str, Str, Str => Str
	unfinished! = |what, command, why| {
		_ = Stdout.line!("  FAIL ${what} did not run to its end, so its output is unknown: ${why}: ${Str.from_utf8_lossy(List.take_first(Str.to_utf8(command), 400))}")
		crash "the e2e harness stopped: a command it started did not run to its end"
	}

	# The deadline, in milliseconds, of every command sh!, stride_env! and
	# exit_status! start: the platform's default, or the seconds
	# E2E_SHELL_DEADLINE_S names, for a machine so loaded that a loop of stride
	# runs outlasts the default. A command the deadline ends stops the run
	# (unfinished!), so the deadline decides whether a slow machine can run the
	# suite, never whether a check passes.
	shell_deadline_ms! : {} => U64
	shell_deadline_ms! = |{}|
		match U64.from_str(env_or!("E2E_SHELL_DEADLINE_S", "")) {
			Ok(secs) if secs > 0 => secs * 1000
			_ => Cmd.default_timeout_ms
		}

	# The exit status of a shell line's last command, as a FAIL line should show
	# it. A status past 128 is the shell reporting a child killed by a signal, and
	# names the signal. When the shell reports no status, the reason is named
	# instead: the command deadline ended the shell, the platform refused to
	# spawn it, its own exit code was lost, its output was too large or not
	# UTF-8, or it died before printing. exit_status! gives the shell the
	# deadline sh! gives (shell_deadline_ms!); exit_status_within! gives it
	# `secs`, for a run whose reads can outlast that on a loaded machine.
	exit_status! : Str => Str
	exit_status! = |script| exit_status_within!(script, shell_deadline_ms!({}) // 1000)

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
	# unrelated-looking assertion about state. A shell that never ran sqlite3
	# to its end stops the run in sh!, so it cannot pass for a write that
	# succeeded.
	#
	# fixture_tz is the fixture's one timezone, read by the context builder for
	# ctx.today and by sql! for every sqlite3 child, so a query the window runs
	# on date('now', 'localtime') names the same day the fixture calls today on
	# any machine — a UTC runner's evening is not the fixture's tomorrow.
	fixture_tz : Str
	fixture_tz = "America/Chicago"

	# Waits past a midnight that would fall inside the run. The scenarios read
	# today once, at the start, and compare it with the day each child process
	# reads later, on the fixture's zone and, in sqlite3's date('now'), on UTC. A
	# run that starts within `margin` seconds of either midnight starts just after
	# it, so the caller names a margin longer than its run takes. The two
	# midnights stand hours apart, so the shell waits for one of them at most,
	# and its deadline is the margin and half a minute.
	clear_of_midnight! : U64 => {}
	clear_of_midnight! = |margin| {
		note = Str.trim(sh_within!("for z in '${fixture_tz}' UTC; do set -- $(TZ=$z date '+%H %M %S'); s=$((86400 - (1$1 - 100) * 3600 - (1$2 - 100) * 60 - (1$3 - 100))); if [ $s -le ${U64.to_str(margin)} ]; then echo \"waited $s s for midnight in $z\"; sleep $((s + 1)); fi; done", (margin + 30) * 1000))
		if (Str.is_empty(note)) {} else {
			_ = Stdout.line!("  ${note}")
			{}
		}
	}

	sql! : Str, Str => Str
	sql! = |db, query|
		sh!("cat > '${sqlfail_log}.q' <<'SQLHEREDOC'\n${query}\nSQLHEREDOC\nTZ=${fixture_tz} sqlite3 -cmd '.timeout 5000' '${db}' < '${sqlfail_log}.q' 2>'${sqlfail_log}.err' || { echo \"sqlite3 failed on ${db}:\" >> '${sqlfail_log}'; cat '${sqlfail_log}.err' >> '${sqlfail_log}'; echo \"the write began: $(head -c 300 '${sqlfail_log}.q')\" >> '${sqlfail_log}'; }")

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
		cmd = List.fold(extra, base, |c, pair| c.env(OsStr.from_str(pair.0), OsStr.from_str(pair.1))).with_timeout_millis(shell_deadline_ms!({}))
		# An error exits non-zero, and the platform surfaces that as
		# Err(NonZeroExitCode), whose payload carries the stdout the checks read.
		# A run that did not reach its end stops the harness (unfinished!).
		named = "stride ${Str.join_with(sargs, " ")}"
		match cmd.exec_output!() {
			Ok(o) => o.stdout_utf8
			Err(NonZeroExitCode(e)) => e.stdout_utf8_lossy
			Err(CommandTimedOut(t)) => unfinished!(named, bin, "the harness's ${(t.timeout_ms // 1000).to_str()} s command deadline ended it")
			Err(CommandSaturated(_)) => unfinished!(named, bin, "the platform refused to spawn it, every command slot taken")
			Err(FailedToGetExitCode(_)) => unfinished!(named, bin, "its exit code was lost")
			Err(StdoutContainsInvalidUtf8(_)) => unfinished!(named, bin, "what it printed is not UTF-8")
			Err(StdoutLimitExceeded(_)) => unfinished!(named, bin, "it printed more than the platform keeps")
			Err(StderrLimitExceeded(_)) => unfinished!(named, bin, "it wrote more to stderr than the platform keeps")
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

	# Prints a check's result and aborts the run on the first failure. The
	# failing check is where a botched fixture write surfaces, so the fixture
	# log is printed beside it; check! knows no db and no HOME, and with one
	# fixed log path it does not need to.
	# The `  ok   <name>` line is the harness's report that a check ran and
	# passed: tools/e2e-checks.sh, which `just e2e` and `just e2e-sync` run on
	# the output, matches every `check!` the source declares against these lines,
	# so the prefix and the name printed whole are its input. A newline in the
	# name, its own or one an interpolated value carries, prints as `\n`, so each
	# report is one line.
	check! : Str, Bool => Try({}, _)
	check! = |name, cond|
		if cond {
			Stdout.line!("  ok   ${Str.replace_each(name, "\n", "\\n")}")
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

	# A text that says something, and does not say `needle`. A check that a
	# screen or payload leaves something out reads this rather than a negated
	# Str.contains, which an empty text, from a command that printed nothing,
	# passes. An empty text is reported as such before the check prints its
	# name.
	lacks! : Str, Str => Bool
	lacks! = |text, needle|
		if Str.is_empty(Str.trim(text)) {
			_ = Stdout.line!("  ↳ the text to look for \"${needle}\" in is empty: the command that should print it printed nothing")
			False
		} else {
			!(Str.contains(text, needle))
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
}
