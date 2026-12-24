# The stops and pace drivers: the reasons a sync stops with the remedy each names,
# and the first sync that waits on Strava's read-limit headers.

import pf.Stdout
import pf.Cmd
import E2eKit exposing [check!, clear_of_quarter_mark!, env_or!, exit_status!, exit_status_within!, from_harness!, need, next_window!, reset_sqlite_errors!, sh!, sql!, sqlite_errors!, str_to_i64, stride_status_env!]
import E2eSync exposing [mock_up!, sync_stride!, wait_ready!]

E2eStops :: [].{
	# ── the two non-complete stop reasons ─────────────────────────────────
	# Until the read limits became env-overridable, reaching `budget_reached` honestly
	# cost 940 reads and `rate_limited` cost two 15-minute sleeps — so of the three
	# StopReason values only `complete` was ever observed, and a transposition in BOTH
	# the WindowFull and DayFull arms (`stored: counted.skipped`) passed the entire suite.
	# These runs are what catch THAT; tools/e2e-checks.sh, run on every stops run's
	# output together, catches a whole branch going dead, which is a different failure.
	run_stops! : () => Try({}, _)
	run_stops! = || {
		# same contract as every other driver — see run_skips!
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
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
			# The queue at its MAXIMUM, which is the shape RenderSync's tail comment is written
			# about and the reason the list arm is tested before pending_streams. The consumer
			# side pins it (RenderSync's sync_screen expect carries pending_streams: 100); the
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
		reset_sqlite_errors!({})
		bin = env_or!("STRIDE_BIN", "./stride")
		base = from_harness!("STRIDE_API_BASE")?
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

		# ── a re-read of an unrated detail is maintenance, so a human run never
		# waits a read window for one. Six rides of two days ago, their streams
		# stored and their details read a day ago without a rating, beside the
		# plain mock's two new activities, against a window of eight reads: the
		# list and the four owed stream and route reads fit, a few re-reads fit
		# after them, and the run ends rather than waiting for the rest. The
		# window is the quarter-hour, and the run starts clear of its mark, so no
		# window opens while it runs and refills the count; a run that waited for
		# the next one would outlast the deadline the check gives it.
		rr = Str.trim(sh!("mktemp -d"))
		_ = sh!("HOME='${rr}' '${bin}' init >/dev/null 2>&1")
		_ = sql!("${rr}/.stride/db.sqlite", "${token_rows} INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) WITH RECURSIVE seq(x) AS (SELECT 921 UNION ALL SELECT x+1 FROM seq WHERE x<926) SELECT x,'recent','Ride',strftime('%Y-%m-%dT10:00:00Z','now','-2 days'),3600,0.0,0.0 FROM seq; INSERT INTO streams (activity_id, raw_json) SELECT id, '{}' FROM activities WHERE id BETWEEN 921 AND 926; INSERT INTO activity_details (activity_id, perceived_exertion, prefer_perceived_exertion, fetched_at) SELECT id, NULL, NULL, 0 FROM activities WHERE id BETWEEN 921 AND 926;")
		clear_of_quarter_mark!(60)
		rr_rc = exit_status_within!("HOME='${rr}' STRIDE_API_BASE='${pbase}' STRIDE_READS_PER_WINDOW=8 '${bin}' sync >'${rr}/out' 2>'${rr}/err'", 45)
		rr_err = sh!("cat '${rr}/err'")
		rr_read = Str.trim(sql!("${rr}/.stride/db.sqlite", "SELECT COUNT(*) FROM activity_details WHERE activity_id BETWEEN 921 AND 926 AND fetched_at > 0;"))
		check!("a human sync owing only re-reads of unrated details ends rather than waiting a read window (exit ${rr_rc}, ${rr_read} re-read)", rr_rc == "0" and !(Str.contains(rr_err, "waiting for Strava")) and rr_read != "0" and rr_read != "6")?
		_ = sh!("rm -rf '${rr}'")

		# ── `sync --all` re-reads every strength description, and a queue that keeps
		# the ids it re-reads must still let the queues after it run: each id is asked
		# for once a run. Against the strength mock (three Workouts, and three other
		# activities whose details `--all` reads again), a window of three and a day
		# of forty, so a run that kept re-reading would end on the day with the route
		# still owed. Its eight reads (the list, three descriptions, the route and
		# three details) fill three windows, and a fourth when the run starts in a
		# window the sync before it partly spent.
		sa = seeded!({})
		_ = sql!("${sa}/.stride/db.sqlite", "DELETE FROM activities WHERE id BETWEEN 901 AND 906;")
		_ = sh!("HOME='${sa}' STRIDE_API_BASE='${sbase}' STRIDE_WINDOW_SECONDS=2 STRIDE_READS_PER_WINDOW=3 '${bin}' sync >/dev/null 2>&1")
		_ = sql!("${sa}/.stride/db.sqlite", "DELETE FROM routes WHERE activity_id = 501;")
		_ = sh!("HOME='${sa}' STRIDE_API_BASE='${sbase}' STRIDE_WINDOW_SECONDS=2 STRIDE_READS_PER_WINDOW=3 STRIDE_READS_PER_DAY=40 '${bin}' sync --all >'${sa}/out' 2>'${sa}/err'")
		sa_out = Str.trim(sh!("cat '${sa}/out'"))
		sa_waits = str_to_i64(Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${sa}/err' | grep -c 'next batch started at'")))
		check!("sync --all reaches the route after re-reading every description", Str.trim(sh!("HOME='${sa}' STRIDE_FORMAT=json '${bin}' doctor 2>/dev/null | jq -r '.data.pending_routes'")) == "0" and !(Str.contains(sa_out, "allowance is used up")))?
		check!("...counting each description once (${sa_out})", Str.contains(sa_out, "3 strength descriptions"))?
		check!("...in the windows its eight reads need, not one per re-read (${I64.to_str(sa_waits)} waits)", sa_waits <= 3)?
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
		# days, and the run ends with everything fetched and analyzed, each wait
		# ending on the daily allowance's line. Its waits are for two test days at
		# most, so it is bounded at 25 seconds: a run that waits for anything longer
		# fails this check (alarm, exit 142) inside the harness's own command
		# deadline, which would leave no exit status to report. A wait is timed from
		# the day its reads were counted in, and a three-second day can end during
		# the scoring between the stop and the wait, leaving that wait no time to
		# count down, so its countdown is read from the next arm instead.
		dw = seeded!({})
		dw_start = str_to_i64(Str.trim(sh!("date +%s")))
		dw_rc = exit_status!("HOME='${dw}' STRIDE_API_BASE='${pbase}' STRIDE_DAY_SECONDS=3 STRIDE_READS_PER_DAY=6 perl -e 'alarm 25; exec @ARGV' '${bin}' sync >'${dw}/out' 2>'${dw}/err'")
		dw_elapsed = str_to_i64(Str.trim(sh!("date +%s"))) - dw_start
		dw_err = sh!("cat '${dw}/err'")
		check!("a human sync spanning daily resets runs to its end in one command (exit ${dw_rc}, ${I64.to_str(dw_elapsed)} s)", dw_rc == "0" and owed!(dw) == "0" and scored!(dw) == "8/8" and Str.contains(Str.trim(sh!("cat '${dw}/out'")), "; everything analyzed"))?
		check!("...each daily wait ending on the daily allowance's line", Str.contains(dw_err, "daily allowance     returned ") and Str.contains(dw_err, "; next batch started"))?
		_ = sh!("rm -rf '${dw}'")

		# ── the daily wait counts down on the line a window's wait takes: a human
		# sync allowed six reads in Strava's own UTC day stops on that cap and waits
		# for the next midnight UTC, which is at least the day mark's ten-second
		# margin away, so its first frame always has time left to show. The run is
		# stopped as Ctrl-C stops it once that frame is drawn, with job control on
		# so the background run receives SIGINT as a terminal would send it. The
		# frames are read one per line, a `\r` ending each.
		dc = seeded!({})
		dc_rc = Str.trim(sh!("set -m; HOME='${dc}' STRIDE_API_BASE='${pbase}' STRIDE_READS_PER_DAY=6 '${bin}' sync >'${dc}/out' 2>'${dc}/err' & p=$!; i=0; while [ $i -lt 200 ] && ! grep -q ' left' '${dc}/err' 2>/dev/null; do sleep 0.1; i=$((i+1)); done; kill -INT $p; wait $p; echo $?"))
		dc_frames = Str.trim(sh!("LC_ALL=C tr '\\r' '\\n' < '${dc}/err' | grep -c '^daily allowance     . returns .*, .* left'"))
		check!("...waiting for the daily allowance on the same line a window's wait takes (exit ${dc_rc}, ${dc_frames} frames)", str_to_i64(dc_frames) > 0)?
		_ = sh!("rm -rf '${dc}'")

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

		# ── one sync at a time (Strava.one_sync!): two `--json` syncs started
		# together against the slow mock, every read 1.1 seconds late, so the one
		# that claims the database still holds it when the other asks. Exactly
		# one reads Strava: the pair's home counts the reads a lone sync of the
		# same fixture counts, and the other answers sync_running at exit 1
		# having asked for nothing. Each run is bounded at 60 seconds.
		lone = Str.trim(sh!("mktemp -d"))
		_ = sh!("HOME='${lone}' '${bin}' init >/dev/null 2>&1")
		_ = sql!("${lone}/.stride/db.sqlite", token_rows)
		_ = sh!("HOME='${lone}' STRIDE_API_BASE='${slowbase}' perl -e 'alarm 60; exec @ARGV' '${bin}' sync --json >/dev/null 2>&1")
		reads! = |h| Str.trim(sql!("${h}/.stride/db.sqlite", "SELECT COALESCE((SELECT value FROM config WHERE key = 'strava_reads_today'), '0');"))
		lone_reads = reads!(lone)
		pair = Str.trim(sh!("mktemp -d"))
		_ = sh!("HOME='${pair}' '${bin}' init >/dev/null 2>&1")
		_ = sql!("${pair}/.stride/db.sqlite", token_rows)
		one! = |name| "(HOME='${pair}' STRIDE_API_BASE='${slowbase}' perl -e 'alarm 60; exec @ARGV' '${bin}' sync --json >'${pair}/${name}.json' 2>/dev/null; echo $? >'${pair}/${name}.rc')"
		_ = sh!("${one!("a")} & ${one!("b")} & wait")
		answer! = |name| Str.trim(sh!("printf '%s:' \"$(cat '${pair}/${name}.rc')\"; jq -r 'if .error then .error.code else .data.stopped end' '${pair}/${name}.json' 2>/dev/null"))
		answers = [answer!("a"), answer!("b")]
		check!("two syncs at once: one finishes, the other answers sync_running at exit 1 (${Str.join_with(answers, ", ")})", List.contains(answers, "0:complete") and List.contains(answers, "1:sync_running"))?
		check!("...and only one read Strava: the pair counts the reads a lone sync counts (${reads!(pair)} vs ${lone_reads})", reads!(pair) == lone_reads and lone_reads != "0")?
		check!("...and the finished sync gave the database back", Str.trim(sql!("${pair}/.stride/db.sqlite", "SELECT COUNT(*) FROM sync_lock;")) == "0")?
		# a claim with a recent beat holds; one whose beat is past the staleness
		# bound, a sync that was killed, does not
		_ = sql!("${pair}/.stride/db.sqlite", "INSERT INTO sync_lock (id, holder, started_at, beat_at) VALUES (1, 'another', CAST(strftime('%s', 'now') AS INTEGER), CAST(strftime('%s', 'now') AS INTEGER));")
		held = Str.trim(sh!("HOME='${pair}' STRIDE_API_BASE='${slowbase}' perl -e 'alarm 60; exec @ARGV' '${bin}' sync --json 2>/dev/null | jq -r '.error.code + \"|\" + .error.message'"))
		check!("a sync whose claim beat just now holds the database: sync_running, naming when the holder started and when its hold clears (${held})", Str.starts_with(held, "sync_running|a sync started at ") and Str.contains(held, " is still running, or stopped without finishing; it clears by ") and Str.trim(sql!("${pair}/.stride/db.sqlite", "SELECT holder FROM sync_lock;")) == "another")?
		_ = sql!("${pair}/.stride/db.sqlite", "UPDATE sync_lock SET beat_at = CAST(strftime('%s', 'now') AS INTEGER) - 700;")
		stale_rc = exit_status!("HOME='${pair}' STRIDE_API_BASE='${slowbase}' perl -e 'alarm 60; exec @ARGV' '${bin}' sync --json >'${pair}/stale.json' 2>/dev/null")
		check!("...and one whose beat is older than the staleness bound does not block (exit ${stale_rc})", stale_rc == "0" and Str.trim(sh!("jq -r '.data.stopped' '${pair}/stale.json'")) == "complete" and Str.trim(sql!("${pair}/.stride/db.sqlite", "SELECT COUNT(*) FROM sync_lock;")) == "0")?
		# a sync whose claim another took over while it ran (as one that went
		# quiet past the staleness bound would find) stops before its next
		# request: the slow mock holds its first read 1.1 seconds, the claim is
		# taken in that time, and the sync ends there with sync_lock_lost, having
		# made that one read, leaving the new holder's row as it found it
		lost = Str.trim(sh!("mktemp -d"))
		_ = sh!("HOME='${lost}' '${bin}' init >/dev/null 2>&1")
		_ = sql!("${lost}/.stride/db.sqlite", token_rows)
		_ = sh!("(HOME='${lost}' STRIDE_API_BASE='${slowbase}' perl -e 'alarm 60; exec @ARGV' '${bin}' sync --json >'${lost}/out.json' 2>/dev/null; echo $? >'${lost}/rc') & sleep 0.5; sqlite3 -cmd '.timeout 5000' '${lost}/.stride/db.sqlite' \"UPDATE sync_lock SET holder = 'usurper', beat_at = CAST(strftime('%s', 'now') AS INTEGER);\"; wait")
		lost_answer = Str.trim(sh!("printf '%s:' \"$(cat '${lost}/rc')\"; jq -r '.error.code // .data.stopped' '${lost}/out.json' 2>/dev/null"))
		check!("a sync whose claim was taken over stops before its next request: sync_lock_lost at exit 1 (${lost_answer})", lost_answer == "1:sync_lock_lost")?
		check!("...having made only the read it was on, and leaving the new holder's row", reads!(lost) == "1" and Str.trim(sql!("${lost}/.stride/db.sqlite", "SELECT holder FROM sync_lock;")) == "usurper")?
		_ = sh!("rm -rf '${lost}'")
		_ = sh!("rm -rf '${lone}' '${pair}'")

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
		check!("...never for the read window on a 429 with the day spent", !(Str.contains(dq_err, "waiting for Strava")))?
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
		check!("...never for the read window on a refused list", !(Str.contains(sl_err, "waiting for Strava")))?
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
		_ = sql!("${sc}/.stride/db.sqlite", "DELETE FROM config WHERE key LIKE 'hr_z%'; INSERT OR REPLACE INTO config (key, value) VALUES ('timezone', 'America/Chicago'); INSERT INTO told_efforts (sport, relation, told_on) VALUES ('run','declined','2026-01-01'),('ride','declined','2026-01-01'),('row','declined','2026-01-01'),('swim','declined','2026-01-01');")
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
		Stdout.line!("PACE E2E CHECKS PASS")
	}
}
