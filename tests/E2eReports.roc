# Offline checks of the read commands: activities, top, load and stats, activity
# detail, the stream retry, the junk filter, the threshold in force, zones, the
# easy-hard split and the reasons a number is missing.

import E2eKit exposing [Ctx, check!, check_near!, int_seq, lacks!, need, payload_conforms!, seed_pace_stream!, seed_power_stream!, seed_ride!, seed_stalled_pace_stream!, seed_steady_pace_stream!, sfloat, sh!, spike_json!, sql!, str_to_i64, stride!, stride_human!, stride_status!, strjq!, validate_schema!]

E2eReports :: [].{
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
		# ── computed and stream_errors count ACTIVITIES. A first analyze scores
		# 975-977 twice: the first pass gives 975 and 976 their 20-minute bests,
		# which moves the FTP in force for all three, so a second pass rescores
		# them. Three activities are 3 computed, and one bad body is 1 error.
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
		check!("three activities scored in two passes are 3 computed, and a bad body among them is one stream error, not two (computed/errors: ${twice})", twice == "3/1")?
		_ = sh!("rm -rf '${dh}'")
		Ok({})
	}

	# ── activities (+ sport filter) ──────────────────────────────────────
	b_activities! : Ctx => Try({}, _)
	b_activities! = |ctx| {
		check!("3 activities (the power ride, its companion, the HR row)", strjq!(ctx, ["activities"], ".data | length") == "3")?
		# NP 200 @ derived FTP 190 (config-FTP removed ): TSS ~110.8, IF ~1.05
		check_near!("101 tss ~111 (NP200 @ derived FTP 190)", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==101) | .load")), 110.8, 1.0)?
		check_near!("101 intensity ~1.05 (200/190)", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==101) | .intensity")), 1.053, 0.02)?
		check_near!("102 hrTSS ~55", sfloat(strjq!(ctx, ["activities"], ".data[] | select(.id==102) | .load")), 55.0, 1.0)?
		check!("sport filter returns 1", strjq!(ctx, ["activities", "10", "rowing"], ".data | length") == "1")?
		check!("sport filter is 102", strjq!(ctx, ["activities", "10", "rowing"], ".data[0].id") == "102")?
		Ok({})
	}

	# ── top: ranked best-sessions view ───────────────────────────────────
	b_top! : Ctx => Try({}, _)
	b_top! = |ctx| {
		check!("top load ranks power ride first", strjq!(ctx, ["top", "load"], ".data[0].id") == "101")?
		check!("top hr only the HR activity (len 1)", strjq!(ctx, ["top", "hr"], ".data | length") == "1")?
		check!("top hr is 102", strjq!(ctx, ["top", "hr"], ".data[0].id") == "102")?
		check!("top sport filter len 1", strjq!(ctx, ["top", "load", "5", "rowing"], ".data | length") == "1")?
		check!("top sport filter is 102", strjq!(ctx, ["top", "load", "5", "rowing"], ".data[0].id") == "102")?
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
		# existing predicate, so the check stays one check.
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
		check_near!("Ride ~1.36h (an hour plus the 21-min companion)", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Ride\") | .moving_time / 3600")), 1.361, 0.01)?
		check_near!("Ride ~40km (30 plus the companion's 10)", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Ride\") | .distance_m / 1000")), 40.0, 0.1)?
		check!("Rowing 1 session", strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Rowing\") | .sessions") == "1")?
		check_near!("Rowing ~9km", sfloat(strjq!(ctx, ["stats"], ".data.all_time[] | select(.sport==\"Rowing\") | .distance_m / 1000")), 9.0, 0.1)?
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
		wmd_cmp = stride_human!(ctx.bin, ctx.home, ["compare", "7d"])
		_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak_wmd; DROP TABLE dl_bak_wmd;")
		check!("daily_load is restored after the shared-reading probe", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;")) == dl_rows_wmd)?
		check!(
			"load and summary print one stored day as the window's board does: 54.1, 58.0, -5.0, -11.5, a whole 210 and rest, and the printed form's band",
			Str.contains(wmd_load, "│ 210 ") and Str.contains(wmd_load, "│ rest ") and Str.contains(wmd_load, "│ 54.1 ") and Str.contains(wmd_load, "│ 58.0 ") and Str.contains(wmd_load, "│ -11.5 ")
				and Str.contains(wmd_load, "→ today: form -5.0") and Str.contains(wmd_load, " — balanced")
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
		check_near!("activity 101 tss ~111 (NP200 @ derived FTP 190)", sfloat(strjq!(ctx, ["activity", "101"], ".data.load")), 110.8, 1.0)?
		check_near!("activity 101 intensity ~1.05 (200/190)", sfloat(strjq!(ctx, ["activity", "101"], ".data.intensity")), 1.053, 0.02)?
		check!("101 w60 computed from stream = 200", strjq!(ctx, ["activity", "101"], ".data.power_bests.w60") == "200")?
		check!("no power streams -> w60 honest 0", strjq!(ctx, ["activity", "102"], ".data.power_bests.w60") == "0")?
		check!("activity not-found", Str.contains(stride!(ctx.bin, ctx.home, ["activity", "999"]), "activity_not_found"))?

		# ── aerobic decoupling ─────────────────────────────────────
		# 101 has power streams but NO heart rate, so drift is not computable. It must report
		# honest ABSENCE, not 0 — a 0 would render a session with no strap identically to a
		# perfectly steady ride, which is the whole reason the flag exists.
		check!("no HR -> decoupling is not known", strjq!(ctx, ["activity", "101"], ".data.decoupling_known") == "false")?
		check!("...and the human line omits it entirely", lacks!(stride_human!(ctx.bin, ctx.home, ["activity", "101"]), "drift"))?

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
		# the split analyze stores, past the spike: the report shows none of it
		# while the ride's FTP stands on bests no heart rate judged
		pisum = sfloat(Str.trim(sql!(ctx.db, "SELECT COALESCE(pi_easy_s, 0) + COALESCE(pi_moderate_s, 0) + COALESCE(pi_hard_s, 0) FROM activity_metrics WHERE activity_id = 101;")))
		check!("power ride stores its power-intensity time", pisum > 0.0)?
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
		old_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"Old Ride\")][0].load")
		check!("old ride scored on its era's power (${old_tss})", sfloat(old_tss) > 0.0 and Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id=801;")) == "power_stream/190")?

		# a much stronger ride, two years later — a genuine PR well outside the old ride's window
		_ = seed_ride!(ctx.db, "802", "New PR", "2026-01-10T09:00:00Z", "3600", "35000", "320", "150")
		_ = seed_power_stream!(ctx.db, 802, 1300, 320)
		_ = seed_ride!(ctx.db, "8021", "New PR Mate", "2026-01-05T09:00:00Z", "1300", "8000", "300", "150")
		_ = seed_power_stream!(ctx.db, 8021, 1300, 300)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		after_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"Old Ride\")][0].load")
		check!("later PR does NOT rescore the old ride", (sfloat(old_tss) - sfloat(after_tss)).abs() < 0.01)?

		# ...and the new ride is scored on its own fitness, not the old ride's
		pr_tss = strjq!(ctx, ["activities", "50"], "[.data[] | select(.name==\"New PR\")][0].load")
		check!("new ride scored on its own window's power, not the old era's", sfloat(pr_tss) > 0.0 and Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(ftp_used) AS INTEGER) FROM activity_metrics WHERE activity_id=802;")) == "power_stream/304")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (801,802,8011,8021);")
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (801,802,8011,8021);")
		_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (801,802,8011,8021);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		Ok({})
	}

	# ── ADR 0005 (amended): the PACE threshold is period-accurate too ──
	#
	# The pace twin of b_period_ftp!. A faster run two years later must not
	# rescore the old one, as a single global threshold (best 20-min speed over
	# the 60 days before TODAY) would, and deleting a recent row must not move
	# one number and requeue all history.
	b_period_pace! : Ctx => Try({}, _)
	b_period_pace! = |ctx| {
		# a threshold needs two sessions in its window, so each run has a mate, and
		# with no heart rate a window derives only when its fastest best stands
		# above most of its bests (Thresholds.pace_contrast), so each era holds
		# one hard run beside two easy ones
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (810,'Old Run Mate','Run','2024-02-03T09:00:00Z',1800,3600),(811,'Old Run','Run','2024-02-10T09:00:00Z',1800,3600),(8101,'Old Hard Run','Run','2024-02-06T09:00:00Z',1800,5400);")
		_ = seed_pace_stream!(ctx.db, 810, 1300, 2)
		_ = seed_pace_stream!(ctx.db, 8101, 1300, 3)
		_ = seed_pace_stream!(ctx.db, 811, 1300, 2)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		old = Str.trim(sql!(ctx.db, "SELECT ROUND(tss,3) FROM activity_metrics WHERE activity_id=811;"))
		check!("old run scored on pace", sfloat(old) > 0.0)?

		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (809,'Fast Run Mate','Run','2026-02-03T09:00:00Z',1800,7200),(812,'Fast Run','Run','2026-02-10T09:00:00Z',1800,7200),(8091,'Fast Hard Run','Run','2026-02-06T09:00:00Z',1800,10800);")
		_ = seed_pace_stream!(ctx.db, 809, 1300, 4)
		_ = seed_pace_stream!(ctx.db, 8091, 1300, 6)
		_ = seed_pace_stream!(ctx.db, 812, 1300, 4)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		after = Str.trim(sql!(ctx.db, "SELECT ROUND(tss,3) FROM activity_metrics WHERE activity_id=811;"))
		check!("a later faster run does NOT rescore the old one", old == after)?
		thr_old = sfloat(Str.trim(sql!(ctx.db, "SELECT ROUND(threshold_pace_used,3) FROM activity_metrics WHERE activity_id=811;")))
		thr_new = sfloat(Str.trim(sql!(ctx.db, "SELECT ROUND(threshold_pace_used,3) FROM activity_metrics WHERE activity_id=812;")))
		check!("each run carries its OWN period threshold", thr_old < thr_new)?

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

		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (809,810,811,812,8091,8101);")
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (809,810,811,812,8091,8101);")
		_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (809,810,811,812,8091,8101);")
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
		# humble rungs; the second session, run at one and a half times the first's
		# speed so the pair holds a hard effort (Thresholds.pace_contrast), gives both
		# a threshold, and the first is rescored through the threshold-change
		# invalidation. A virtual run, a sport type no other fixture holds, so no
		# other session sits in its window.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (819,'Lone Treadmill Run','VirtualRun','2020-03-01T09:00:00Z',2400,2400,120);")
		_ = seed_steady_pace_stream!(ctx.db, 819, 2400, 1, 1)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		lone = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) FROM activity_metrics WHERE activity_id=819;"))
		check!("a lone virtual run derives no threshold and scores the HR rung, not its own pace (${lone})", lone == "hr_avg/0")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (820,'Second Treadmill Run','VirtualRun','2020-03-05T09:00:00Z',2400,3600,120);")
		_ = seed_steady_pace_stream!(ctx.db, 820, 2400, 3, 2)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		pair = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (819,820) ORDER BY activity_id);"))
		check!("the second virtual run gives both a threshold, and the first is rescored onto pace (${pair})", pair == "rtss/143,rtss/143")?
		# a lone virtual run years later is outside the sport's first 60 days, so the
		# cold-start arm does not hand it the 2020 pair's threshold either
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (822,'Lone Treadmill Run Years Later','VirtualRun','2026-06-01T09:00:00Z',2400,3360,120);")
		_ = seed_steady_pace_stream!(ctx.db, 822, 2400, 7, 5)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		later = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) FROM activity_metrics WHERE activity_id=822;"))
		check!("a lone virtual run years after the sport's first pair takes no threshold from that first period (${later})", later == "hr_avg/0")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (819,820,822); DELETE FROM activity_metrics WHERE activity_id IN (819,820,822); DELETE FROM streams WHERE activity_id IN (819,820,822);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])

		# The walking-Workout shape, end to end: a strength-like session with a distance
		# stream (a Workout whose watch kept recording a walk) must score neither
		# the pace rung nor the pace intensity split, and its speed sets no
		# threshold. A second Workout with a stream sits beside it, so the two
		# sessions a derivation needs are there and the check pins the speed gate,
		# not the two-session rule: no threshold is stored, and the session falls
		# to the humble HR rung with no hard seconds from pace.
		# Same 2020 era so no other fixture's Workout sits inside the trailing window.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (817,'Watch Left Running','Workout','2020-03-01T09:00:00Z',2400,2400,101.6);")
		_ = seed_steady_pace_stream!(ctx.db, 817, 2400, 1, 1)
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (821,'Watch Left Running Again','Workout','2020-03-05T09:00:00Z',2400,2400,101.6);")
		_ = seed_steady_pace_stream!(ctx.db, 821, 2400, 1, 1)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		walk817 = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) || '/' || COALESCE(pi_hard_s, 0) || '/' || COALESCE(pi_easy_s, 0) FROM activity_metrics WHERE activity_id=817;"))
		check!("a Workout with a distance stream sets no threshold and never scores by pace: HR rung, no pace split (${walk817})", walk817 == "hr_strength/0/0/0")?
		check!("...and its intensity comes from HR, not from hours at its own threshold", Str.trim(sql!(ctx.db, "SELECT COALESCE(hard_s, 0) FROM activity_intensity WHERE activity_id=817;")) == "0")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (817,821); DELETE FROM activity_metrics WHERE activity_id IN (817,821); DELETE FROM streams WHERE activity_id IN (817,821);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])

		# A ride's speed follows wind, grade, drafting and surface more than effort, so
		# no cycling type scores on it. Two meterless gravel rides with distance
		# streams would derive a threshold speed and score each other on pace; they
		# store no threshold, split nothing by speed, and score their heart rate.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr) VALUES (825,'Meterless Gravel','GravelRide','2019-06-01T09:00:00Z',2400,16800,140),(826,'Meterless Gravel Again','GravelRide','2019-06-05T09:00:00Z',2400,16800,140);")
		_ = seed_steady_pace_stream!(ctx.db, 825, 2400, 7, 1)
		_ = seed_steady_pace_stream!(ctx.db, 826, 2400, 7, 1)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		gravel = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) || '/' || (COALESCE(pi_easy_s, 0) + COALESCE(pi_moderate_s, 0) + COALESCE(pi_hard_s, 0)), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (825,826) ORDER BY activity_id);"))
		check!("a meterless ride never scores on speed: no threshold speed, no speed split, its heart rate scores it (${gravel})", gravel == "hr_avg/0/0,hr_avg/0/0")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (825,826); DELETE FROM activity_metrics WHERE activity_id IN (825,826); DELETE FROM streams WHERE activity_id IN (825,826);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])

		# Only runs, rows and swims score on speed. A walk's and a hike's speed
		# follows the ground and a ski day's gravity and lifts; two of each, recorded
		# by GPS without a strap, would derive a threshold speed and score each other
		# on pace. They store no threshold, split nothing by speed, and with no heart
		# rate, rating or relative effort are unscored.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (825,'Strapless Walk','Walk','2019-06-01T09:00:00Z',2400,3600),(826,'Strapless Walk Again','Walk','2019-06-05T09:00:00Z',2400,3600),(827,'Strapless Hike','Hike','2019-06-02T09:00:00Z',2400,3000),(828,'Strapless Hike Again','Hike','2019-06-06T09:00:00Z',2400,3000),(829,'Ski Day','AlpineSki','2019-06-03T09:00:00Z',2400,19200),(830,'Ski Day Again','AlpineSki','2019-06-07T09:00:00Z',2400,19200);")
		_ = seed_steady_pace_stream!(ctx.db, 825, 2400, 3, 2)
		_ = seed_steady_pace_stream!(ctx.db, 826, 2400, 3, 2)
		_ = seed_steady_pace_stream!(ctx.db, 827, 2400, 5, 4)
		_ = seed_steady_pace_stream!(ctx.db, 828, 2400, 5, 4)
		_ = seed_steady_pace_stream!(ctx.db, 829, 2400, 8, 1)
		_ = seed_steady_pace_stream!(ctx.db, 830, 2400, 8, 1)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		afoot = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || CAST(ROUND(COALESCE(threshold_pace_used, 0) * 100) AS INTEGER) || '/' || (COALESCE(pi_easy_s, 0) + COALESCE(pi_moderate_s, 0) + COALESCE(pi_hard_s, 0)) || '/' || CAST(ROUND(COALESCE(tss, 0)) AS INTEGER), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id BETWEEN 825 AND 830 ORDER BY activity_id);"))
		check!("a strapless walk, hike or ski day never scores on speed: no threshold speed, no speed split, unscored with nothing else (${afoot})", afoot == "none/0/0/0,none/0/0/0,none/0/0/0,none/0/0/0,none/0/0/0,none/0/0/0")?
		# A session with nothing to read fills from the athlete's own median for its
		# sport once five measured sessions of the sport started in the 90 days
		# before it (ADR 0003). The measured walks score Strava's relative effort over
		# an hour each, so each one's load per hour is its relative effort. One
		# walk 91 days before the first strapless walk, at 1000 an hour, is outside
		# every window; four inside it are under the floor.
		cols825! = |{}| Str.trim(sql!(ctx.db, "SELECT COALESCE(best_20min_speed, -1) || '/' || COALESCE(best_300s_speed, -1) || '/' || COALESCE(threshold_pace_used, -1) || '/' || COALESCE(pi_easy_s, -1) || '/' || COALESCE(decoupling_pct, -1) || '/' || COALESCE(z1_s, -1) FROM activity_metrics WHERE activity_id=825;"))
		unfilled825 = cols825!({})
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,relative_effort) VALUES (831,'Walk Ten','Walk','2019-05-01T09:00:00Z',3600,10),(832,'Walk Twenty','Walk','2019-05-08T09:00:00Z',3600,20),(833,'Walk Thirty','Walk','2019-05-15T09:00:00Z',3600,30),(834,'Walk Forty','Walk','2019-05-22T09:00:00Z',3600,40),(837,'Walk Long Ago','Walk','2019-03-02T09:00:00Z',3600,1000);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		fills! = |{}| Str.trim(sql!(ctx.db, "SELECT group_concat(load_model || '/' || printf('%.2f', COALESCE(tss, 0)), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (825,826) ORDER BY activity_id);"))
		four = fills!({})
		check!("four measured walks in the window leave a strapless walk unscored, and one 91 days before counts for nothing (${four})", four == "none/0.00,none/0.00")?
		# the fifth measured walk is a session the median reads at the next analyze:
		# both strapless walks take 30 an hour over their 40 minutes. A walk between
		# them, at 60, is before the second and after the first, so it moves only
		# the second's median, to 35
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,relative_effort) VALUES (835,'Walk Fifty','Walk','2019-05-29T09:00:00Z',3600,50);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		five = fills!({})
		check!("a fifth measured walk fills both strapless walks at the median per hour times their duration (${five})", five == "imputed/20.00,imputed/20.00")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,relative_effort) VALUES (836,'Walk Sixty','Walk','2019-06-03T09:00:00Z',3600,60);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		moved = fills!({})
		check!("a measured walk entering only the second walk's window moves only its median (${moved})", moved == "imputed/20.00,imputed/23.33")?
		# the fill is load and nothing else: the day's load carries it, every other
		# column of the row is what the ladder stored before the fill, and no
		# ranking of best sessions by load lists it
		day825 = Str.trim(sql!(ctx.db, "SELECT printf('%.2f', tss) FROM daily_load WHERE day = '2019-06-01';"))
		check!("the filled walk's load is its day's load (${day825})", day825 == "20.00")?
		filled825 = cols825!({})
		check!("the fill touches no best, threshold, split, decoupling or zone column (${unfilled825} / ${filled825})", filled825 == unfilled825)?
		ranked = Str.trim(strjq!(ctx, ["top", "load", "1000", "walk"], "[.data[].id | select(. >= 825 and . <= 837)] | sort | map(tostring) | join(\",\")"))
		check!("`top load` ranks the measured walks and never a filled one (${ranked})", ranked == "831,832,833,834,835,836,837")?
		# anything measured on the session replaces the fill: a rating scores it
		_ = stride!(ctx.bin, ctx.home, ["rate", "826", "5"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		rated = fills!({})
		check!("a rating on a filled walk replaces the fill with session-RPE (${rated})", rated == "imputed/20.00,session_rpe/33.33")?
		_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id = 826; DELETE FROM activities WHERE id BETWEEN 831 AND 837; DELETE FROM activity_metrics WHERE activity_id BETWEEN 831 AND 837;")
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id BETWEEN 825 AND 830; DELETE FROM activity_metrics WHERE activity_id BETWEEN 825 AND 830; DELETE FROM streams WHERE activity_id BETWEEN 825 AND 830;")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])

		# An unrated lift with heart rate scores its heart-rate load times the
		# median of (rating load / heart-rate load) over the athlete's 20 rated
		# lifts with heart rate nearest to it in date, earlier or later, once at
		# least five of them exist (ADR 0003). Every lift here is an hour at an
		# average 100 bpm, Z1, so its heart-rate load is 30 and a rating of r
		# scores 10r. Four rated lifts before the unrated one are under the floor.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (851,'Lift Four','WeightTraining','2019-09-01T09:00:00Z',3600,100),(852,'Lift Five','WeightTraining','2019-09-02T09:00:00Z',3600,100),(853,'Lift Six','Workout','2019-09-03T09:00:00Z',3600,100),(854,'Lift Nine','WeightTraining','2019-09-04T09:00:00Z',3600,100),(856,'Lift A Year Later','WeightTraining','2020-09-30T09:00:00Z',3600,100),(857,'Unrated Lift','WeightTraining','2019-09-30T09:00:00Z',3600,100);")
		_ = stride!(ctx.bin, ctx.home, ["rate", "851", "4"])
		_ = stride!(ctx.bin, ctx.home, ["rate", "852", "5"])
		_ = stride!(ctx.bin, ctx.home, ["rate", "853", "6"])
		_ = stride!(ctx.bin, ctx.home, ["rate", "854", "9"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		lift857! = |{}| Str.trim(sql!(ctx.db, "SELECT load_model || '/' || printf('%.2f', COALESCE(tss, 0)) FROM activity_metrics WHERE activity_id = 857;"))
		cols857! = |{}| Str.trim(sql!(ctx.db, "SELECT COALESCE(best_20min_w, -1) || '/' || COALESCE(ftp_used, -1) || '/' || COALESCE(threshold_pace_used, -1) || '/' || COALESCE(pi_easy_s, -1) || '/' || COALESCE(decoupling_pct, -1) || '/' || COALESCE(z1_s, -1) || '/' || printf('%.2f', COALESCE(hr_load, -1)) FROM activity_metrics WHERE activity_id = 857;"))
		under = lift857!({})
		uncal857 = cols857!({})
		check!("four rated lifts leave an unrated lift on its heart-rate load, labelled as heart rate alone on a lift (${under})", under == "hr_strength/30.00")?
		# a fifth rating, on a lift a year AFTER the unrated one, calibrates it at
		# the next analyze: ratios 4/3, 5/3, 2, 3 and 7/3, median 2, a Workout
		# among them as lifting
		_ = stride!(ctx.bin, ctx.home, ["rate", "856", "7"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		cal = lift857!({})
		check!("a rating on a later lift calibrates the earlier unrated one at its heart-rate load times the median ratio (${cal})", cal == "calibrated_hr/60.00")?
		day857 = Str.trim(sql!(ctx.db, "SELECT printf('%.2f', tss) FROM daily_load WHERE day = '2019-09-30';"))
		check!("the calibrated lift's load is its day's load (${day857})", day857 == "60.00")?
		cal857 = cols857!({})
		check!("the calibration touches no best, threshold, split, decoupling, zone or heart-rate load column (${uncal857} / ${cal857})", cal857 == uncal857)?
		ranked_lifts = Str.trim(strjq!(ctx, ["top", "load", "1000", "lifting"], "[.data[].id | select(. >= 851 and . <= 857)] | map(tostring) | join(\",\")"))
		check!("`top load` ranks the calibrated lift by the load its heart rate read, below every rated lift (${ranked_lifts})", ranked_lifts == "854,856,853,852,851,857")?
		# a changed rating on the later lift moves the earlier one at the next
		# analyze: 4/3, 4/3, 5/3, 2 and 3 have the median 5/3
		_ = stride!(ctx.bin, ctx.home, ["rate", "856", "4"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		moved_cal = lift857!({})
		check!("a changed rating on a later lift moves the earlier calibration at the next analyze (${moved_cal})", moved_cal == "calibrated_hr/50.00")?
		# a rating on the lift itself replaces the calibration
		_ = stride!(ctx.bin, ctx.home, ["rate", "857", "3"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		rated857 = lift857!({})
		check!("a rating on a calibrated lift replaces the calibration with session-RPE (${rated857})", rated857 == "session_rpe/30.00")?
		_ = sql!(ctx.db, "DELETE FROM ratings WHERE activity_id BETWEEN 851 AND 857; DELETE FROM activities WHERE id BETWEEN 851 AND 857; DELETE FROM activity_metrics WHERE activity_id BETWEEN 851 AND 857;")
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
		# with: 60 W is hard against its era's 57 and easy against today's 190.
		# That FTP stands on two rides no heart rate judged, so the report holds
		# the split as not known (ADR 0025's update of 2026-12-26); with it named
		# judged, as a strap on one hard ride would make it, the report's hard
		# seconds equal the split analyze stored and are not zero
		st817 = Str.trim(sql!(ctx.db, "SELECT CAST(COALESCE(pi_hard_s, -1) AS INTEGER) FROM activity_metrics WHERE activity_id=817;"))
		unk817 = Str.trim(strjq!(ctx, ["activity", "817"], "[.data.split_unjudged, .data.power_intensity.hard_s, .data.hard_by_power_s] | map(tostring) | join(\"/\")"))
		check!("a session split against an unjudged era FTP holds its power split unknown (${unk817}, stored ${st817})", unk817 == "true/0/0" and st817 != "0" and st817 != "-1")?
		_ = sql!(ctx.db, "UPDATE activity_metrics SET split_source_used = 'derived' WHERE activity_id = 817;")
		rep817 = Str.trim(strjq!(ctx, ["activity", "817"], ".data.power_intensity.hard_s | tostring"))
		_ = sql!(ctx.db, "UPDATE activity_metrics SET split_source_used = 'unjudged' WHERE activity_id = 817;")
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
	# ── ADR 0024: a threshold derives only from a window of sessions that holds
	# threshold evidence (Thresholds.threshold_evidence_sql): a best its own session's
	# heart rate judged hard, or no judged best at all. Each case runs in a home of
	# its own, so a family's derivation sees exactly the sessions the case seeds.
	# Zones: Z3 ceiling 158, so HR 165 is Z4 and HR 135 is Z2. A session holds 200 W
	# unless it says otherwise, or 3 m/s for the pace twin, for 1500 s: its 20-minute
	# best is 200 W (3 m/s), and the threshold that derives is 190 W (2.85 m/s).
	b_threshold_gate! : Ctx => Try({}, _)
	b_threshold_gate! = |ctx| {
		gate_val! = |db, col, id| Str.trim(sql!(db, "SELECT COALESCE(CAST(${col} AS TEXT), 'null') FROM activity_metrics WHERE activity_id = ${I64.to_str(id)};"))
		# ── power: a family ridden only at Z2 derives no FTP; its split and load are HR's
		easy = gate_home!(ctx.bin)?
		_ = gate_session!(easy.db, 9601, "Ride", "2026-03-02", 200, 0, 135)
		_ = gate_session!(easy.db, 9602, "Ride", "2026-03-04", 200, 0, 135)
		_ = stride!(ctx.bin, easy.home, ["analyze"])
		check!("a power family ridden only at Z2 holds no second of its bests in Z4", gate_val!(easy.db, "best_20min_z4_s", 9601) == "0" and gate_val!(easy.db, "best_20min_z4_s", 9602) == "0")?
		check!("...derives no FTP, so ftp_used is the absent 0", gate_val!(easy.db, "CAST(ftp_used AS INTEGER)", 9602) == "0")?
		check!("...scores its load by HR rather than an invented intensity", gate_val!(easy.db, "load_model", 9602) == "hr_zones" and gate_val!(easy.db, "intensity_factor", 9602) == "null")?
		check!("...splits its time by HR: all easy, none hard", Str.trim(sql!(easy.db, "SELECT easy_s || '/' || hard_s FROM activity_intensity WHERE activity_id = 9602;")) == "1499/0")?
		check!("...and keeps its normalized power's source for the EF lens", gate_val!(easy.db, "np_source", 9602) == "power_stream")?
		_ = sh!("rm -rf '${easy.home}'")
		# ── power: the same family at Z4 derives exactly the FTP it derived before
		hard = gate_home!(ctx.bin)?
		_ = gate_session!(hard.db, 9611, "Ride", "2026-03-02", 200, 0, 165)
		_ = gate_session!(hard.db, 9612, "Ride", "2026-03-04", 200, 0, 165)
		_ = stride!(ctx.bin, hard.home, ["analyze"])
		check!("a power family with a real hard 20 minutes judges its bests hard", gate_val!(hard.db, "best_20min_z4_s", 9612) == "1200")?
		check!("...and derives the FTP of its best, 0.95 x 200", gate_val!(hard.db, "CAST(ftp_used AS INTEGER)", 9612) == "190")?
		check!("...scoring by power and splitting by it", gate_val!(hard.db, "load_model", 9612) == "power_stream" and Str.trim(sql!(hard.db, "SELECT hard_s FROM activity_intensity WHERE activity_id = 9612;")) == "1499")?
		_ = sh!("rm -rf '${hard.home}'")
		# ── power without HR: an unjudged best stays a candidate...
		bare = gate_home!(ctx.bin)?
		_ = gate_session!(bare.db, 9621, "Ride", "2026-03-02", 200, 0, 0)
		_ = gate_session!(bare.db, 9622, "Ride", "2026-03-04", 200, 0, 0)
		_ = stride!(ctx.bin, bare.home, ["analyze"])
		check!("a best with no HR to judge it is stored unjudged", gate_val!(bare.db, "best_20min_z4_s", 9622) == "null")?
		check!("...and a window with no HR in it at all derives as it always did", gate_val!(bare.db, "CAST(ftp_used AS INTEGER)", 9622) == "190")?
		_ = sh!("rm -rf '${bare.home}'")
		# ── each 5- and 10-minute power best stores the heart rate over its own
		# window: an all-out 5 minutes at 400 W and a 10-minute block at 300 W,
		# heart rate trailing each from 130 with a 30-second time constant, to
		# 180 and to 175. Above the Z4 ceiling of 168 the 5 minutes hold more
		# than half their window and less than all of it, heart rate reaching
		# the ceiling a minute in, and the 10 minutes more than half of theirs
		lagged = gate_home!(ctx.bin)?
		_ = lagged_ride!(lagged.db, 9605, "2026-03-04")
		_ = stride!(ctx.bin, lagged.home, ["analyze"])
		z5 = Str.trim(sql!(lagged.db, "SELECT COALESCE(best_300s_w_z5_s, -1) || '/' || COALESCE(best_600s_w_z5_s, -1) || '=' || (best_300s_w_z5_s BETWEEN 150 AND 299) || (best_600s_w_z5_s BETWEEN 300 AND 599) || (best_300s_w_z5_s + 200 < best_600s_w_z5_s) FROM activity_metrics WHERE activity_id = 9605;"))
		check!("a ride's 5- and 10-minute bests each store the seconds above the Z4 ceiling in their own window (${z5})", Str.ends_with(z5, "=111"))?
		_ = sh!("rm -rf '${lagged.home}'")
		# ...while one judged easy does not, so an unjudged best beside an easy one is
		# the family's only candidate, and one is not enough
		mixed = gate_home!(ctx.bin)?
		_ = gate_session!(mixed.db, 9631, "Ride", "2026-03-02", 200, 0, 135)
		_ = gate_session!(mixed.db, 9632, "Ride", "2026-03-04", 200, 0, 0)
		_ = stride!(ctx.bin, mixed.home, ["analyze"])
		check!("a window whose only judged best is easy holds no evidence, even beside an unjudged one", gate_val!(mixed.db, "CAST(ftp_used AS INTEGER)", 9632) == "0")?
		_ = sh!("rm -rf '${mixed.home}'")
		# ── with evidence, the threshold is the highest best in the window, whatever its
		# heart rate: more power at a lower heart rate is evidence of a higher threshold
		lift = gate_home!(ctx.bin)?
		_ = gate_session!(lift.db, 9691, "Ride", "2026-03-02", 200, 0, 165)
		_ = gate_session!(lift.db, 9692, "Ride", "2026-03-04", 220, 0, 135)
		_ = gate_session!(lift.db, 9693, "Ride", "2026-03-06", 240, 0, 0)
		_ = stride!(ctx.bin, lift.home, ["analyze"])
		check!("a higher best judged not hard raises the FTP once a hard best is in the window", gate_val!(lift.db, "CAST(ROUND(ftp_used) AS INTEGER)", 9692) == "209")?
		check!("...and so does a higher best with no HR to judge it", gate_val!(lift.db, "CAST(ROUND(ftp_used) AS INTEGER)", 9693) == "228")?
		_ = sh!("rm -rf '${lift.home}'")
		# ── the cold-start arm: a family's first session has no trailing window of its own
		# and is carried back to the first 60 days' threshold (ADR 0005), while a session
		# whose own window holds two easy bests is unknown, not filled from a hard best
		# ridden after it
		cold = gate_home!(ctx.bin)?
		_ = gate_session!(cold.db, 9701, "Ride", "2026-03-02", 200, 0, 135)
		_ = gate_session!(cold.db, 9702, "Ride", "2026-03-04", 200, 0, 135)
		_ = gate_session!(cold.db, 9703, "Ride", "2026-03-20", 220, 0, 165)
		_ = stride!(ctx.bin, cold.home, ["analyze"])
		check!("a later hard best fills only a session with no trailing window, never an easy one", Str.trim(sql!(cold.db, "SELECT group_concat(CAST(ROUND(ftp_used) AS INTEGER), '/') FROM (SELECT ftp_used FROM activity_metrics WHERE activity_id IN (9701, 9702, 9703) ORDER BY activity_id);")) == "209/0/209")?
		_ = sh!("rm -rf '${cold.home}'")
		# ── the sport's own zones judge: 150 bpm is Z3 globally and Z4 for rowing once
		# its Z3 ceiling is 145, and the zone edit re-judges the stored bests
		row = gate_home!(ctx.bin)?
		_ = gate_session!(row.db, 9641, "Rowing", "2026-03-02", 200, 0, 150)
		_ = gate_session!(row.db, 9642, "Rowing", "2026-03-04", 200, 0, 150)
		_ = stride!(ctx.bin, row.home, ["analyze"])
		check!("150 bpm under the global zones is not hard, and no FTP derives", gate_val!(row.db, "best_20min_z4_s", 9642) == "0" and gate_val!(row.db, "CAST(ftp_used AS INTEGER)", 9642) == "0")?
		_ = sql!(row.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z3_max_rowing', '145');")
		_ = stride!(ctx.bin, row.home, ["analyze"])
		check!("...under a per-sport rowing Z3 ceiling of 145 it is, and the FTP derives", gate_val!(row.db, "best_20min_z4_s", 9642) == "1200" and gate_val!(row.db, "CAST(ftp_used AS INTEGER)", 9642) == "190")?
		_ = sh!("rm -rf '${row.home}'")
		# ── the 60-day window: hard efforts in January carry a February session, and
		# no longer an April one, whose own window holds only easy bests
		aged = gate_home!(ctx.bin)?
		_ = gate_session!(aged.db, 9651, "Ride", "2026-01-05", 200, 0, 165)
		_ = gate_session!(aged.db, 9652, "Ride", "2026-01-07", 200, 0, 165)
		_ = gate_session!(aged.db, 9653, "Ride", "2026-02-01", 180, 0, 135)
		_ = gate_session!(aged.db, 9654, "Ride", "2026-04-01", 200, 0, 135)
		_ = gate_session!(aged.db, 9655, "Ride", "2026-04-03", 200, 0, 135)
		_ = stride!(ctx.bin, aged.home, ["analyze"])
		check!("an easy session inside the hard efforts' window is scored against them", gate_val!(aged.db, "CAST(ftp_used AS INTEGER)", 9653) == "190" and gate_val!(aged.db, "load_model", 9653) == "power_stream")?
		check!("...and one past the 60 days, among easy bests only, has no FTP", gate_val!(aged.db, "CAST(ftp_used AS INTEGER)", 9655) == "0" and gate_val!(aged.db, "load_model", 9655) == "hr_zones")?
		_ = sh!("rm -rf '${aged.home}'")
		# ── the pace twin: runs at 3 m/s
		jog = gate_home!(ctx.bin)?
		_ = gate_session!(jog.db, 9661, "Run", "2026-03-02", 0, 3, 135)
		_ = gate_session!(jog.db, 9662, "Run", "2026-03-04", 0, 3, 135)
		_ = stride!(ctx.bin, jog.home, ["analyze"])
		check!("a pace sport run only at Z2 judges its bests not hard", gate_val!(jog.db, "best_20min_z4_s", 9662) == "0")?
		check!("...derives no threshold pace", gate_val!(jog.db, "ROUND(threshold_pace_used, 3)", 9662) == "0.0")?
		check!("...and scores and splits by HR", gate_val!(jog.db, "load_model", 9662) == "hr_zones" and Str.trim(sql!(jog.db, "SELECT easy_s || '/' || hard_s FROM activity_intensity WHERE activity_id = 9662;")) == "1499/0")?
		_ = sh!("rm -rf '${jog.home}'")
		tempo = gate_home!(ctx.bin)?
		_ = gate_session!(tempo.db, 9671, "Run", "2026-03-02", 0, 3, 165)
		_ = gate_session!(tempo.db, 9672, "Run", "2026-03-04", 0, 3, 165)
		_ = stride!(ctx.bin, tempo.home, ["analyze"])
		check!("a pace sport with a real hard 20 minutes derives 0.95 x its best speed", gate_val!(tempo.db, "best_20min_z4_s", 9672) == "1200" and gate_val!(tempo.db, "ROUND(threshold_pace_used, 3)", 9672) == "2.85")?
		check!("...and scores by it", gate_val!(tempo.db, "load_model", 9672) == "rtss")?
		_ = sh!("rm -rf '${tempo.home}'")
		strapless = gate_home!(ctx.bin)?
		_ = gate_session!(strapless.db, 9681, "Run", "2026-03-02", 0, 3, 0)
		_ = gate_session!(strapless.db, 9682, "Run", "2026-03-04", 0, 3, 0)
		_ = stride!(ctx.bin, strapless.home, ["analyze"])
		check!("runs with no HR anywhere in the window and none faster than the rest derive no threshold pace", gate_val!(strapless.db, "best_20min_z4_s", 9682) == "null" and gate_val!(strapless.db, "ROUND(threshold_pace_used, 3)", 9682) == "0.0")?
		_ = sh!("rm -rf '${strapless.home}'")
		# with no heart rate, a run half again as fast as the easy runs beside it
		# is the window's hard effort (Thresholds.pace_contrast), and the window
		# derives 0.95 x its best speed
		contrast = gate_home!(ctx.bin)?
		_ = gate_session!(contrast.db, 9691, "Run", "2026-03-02", 0, 2, 0)
		_ = gate_session!(contrast.db, 9692, "Run", "2026-03-04", 0, 2, 0)
		_ = gate_session!(contrast.db, 9693, "Run", "2026-03-06", 0, 3, 0)
		_ = stride!(ctx.bin, contrast.home, ["analyze"])
		check!("runs with no HR whose fastest stands well above the easy ones derive the threshold from it", gate_val!(contrast.db, "best_20min_z4_s", 9693) == "null" and gate_val!(contrast.db, "ROUND(threshold_pace_used, 3)", 9693) == "2.85")?
		_ = sh!("rm -rf '${contrast.home}'")
		Ok({})
	}

	# ── doctor names the families that share the global zones: rides hard at 165
	# bpm and rows at 150, which the global Z3 ceiling of 158 reads as easy, so the
	# rows' FTP is refused, the first row's by the cold-start arm and the second's
	# by its trailing window. A ride older than the window leaves the first
	# window ride alone in its 60 days and outside the family's first 60, so it
	# has no FTP for want of a second best, which is no refusal. A lift with
	# heart rate and a strapless run are beside them and counted nowhere. Dates
	# count back from today, since the window does.
	b_global_zones! : Ctx => Try({}, _)
	b_global_zones! = |ctx| {
		g = gate_home!(ctx.bin)?
		gctx = { ..ctx, home: g.home, db: g.db }
		ftp! = |id| Str.trim(sql!(g.db, "SELECT COALESCE(CAST(CAST(ftp_used AS INTEGER) AS TEXT), 'null') FROM activity_metrics WHERE activity_id = ${I64.to_str(id)};"))
		ago! = |n| Str.trim(sql!(g.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		_ = gate_session!(g.db, 9741, "Rowing", ago!(20), 200, 0, 150)
		_ = gate_session!(g.db, 9742, "Rowing", ago!(15), 200, 0, 150)
		_ = gate_session!(g.db, 9743, "Ride", ago!(20), 200, 0, 165)
		_ = gate_session!(g.db, 9744, "Ride", ago!(15), 200, 0, 165)
		_ = gate_session!(g.db, 9745, "Ride", ago!(120), 200, 0, 165)
		_ = gate_session!(g.db, 9746, "WeightTraining", ago!(10), 0, 0, 120)
		_ = gate_session!(g.db, 9747, "Run", ago!(10), 0, 3, 0)
		_ = stride!(ctx.bin, g.home, ["analyze"])
		fams! = || strjq!(gctx, ["doctor"], "[.data.global_zones.families[] | .family + \":\" + (.sports | join(\"+\")) + \":\" + (.sessions | tostring) + \":\" + (.refused | tostring) + \":\" + (.keys | length | tostring)] | join(\",\")")
		conforms! = || payload_conforms!("stride doctor", "HOME='${g.home}' STRIDE_FORMAT=json '${ctx.bin}' doctor", ".data", "doctor")
		check!("rows refused an FTP on the global zones while hard rides derive one", ftp!(9741) == "0" and ftp!(9742) == "0" and ftp!(9744) == "190")?
		check!("...and a ride alone in its window has none either", ftp!(9743) == "0")?
		check!("doctor names both families on the shared global zones, rows first with both sessions refused (${fams!()})", fams!() == "Rowing:Rowing:2:2:4,Ride:Ride:2:0:4")?
		check!("...over its window, counted back from today", strjq!(gctx, ["doctor"], ".data.global_zones.window_days") == "90")?
		check!("...naming the exact keys that give rowing zones of its own", strjq!(gctx, ["doctor"], ".data.global_zones.families[0].keys | join(\",\")") == "hr_z1_max_rowing,hr_z2_max_rowing,hr_z3_max_rowing,hr_z4_max_rowing")?
		check!("...in a payload that conforms to its schema", conforms!())?
		shown = stride_human!(ctx.bin, g.home, ["doctor"])
		check!("...and to a human, with the counts, the keys and the test that sets them", Str.contains(shown, "    Rowing: 2 sessions with heart rate, 2 refused a threshold for too little time above Z3 · keys for zones of its own: hr_z1_max_rowing, hr_z2_max_rowing, hr_z3_max_rowing, hr_z4_max_rowing") and Str.contains(shown, "    Ride: 2 sessions with heart rate, none refused a threshold") and Str.contains(shown, "tt30 --apply-zones"))?
		_ = stride!(ctx.bin, g.home, ["config", "set", "hr_z1_max_rowing", "125"])
		_ = stride!(ctx.bin, g.home, ["config", "set", "hr_z2_max_rowing", "135"])
		_ = stride!(ctx.bin, g.home, ["config", "set", "hr_z3_max_rowing", "145"])
		_ = stride!(ctx.bin, g.home, ["config", "set", "hr_z4_max_rowing", "160"])
		_ = stride!(ctx.bin, g.home, ["analyze"])
		check!("rows on zones of their own derive the FTP", ftp!(9742) == "190")?
		check!("...and leave the rides alone on the global zones, which makes them the rides' own: doctor names nothing (${fams!()})", fams!() == "")?
		check!("...in a payload that still conforms", conforms!())?
		check!("...and prints no line for it", lacks!(stride_human!(ctx.bin, g.home, ["doctor"]), "sharing the global heart-rate zones"))?
		_ = gate_session!(g.db, 9748, "Run", ago!(5), 0, 3, 165)
		_ = stride!(ctx.bin, g.home, ["analyze"])
		check!("a run with heart rate shares the global zones with the rides again, and both are named, not the rows (${fams!()})", fams!() == "Ride:Ride:2:0:4,Run:Run:1:0:4")?
		_ = sh!("rm -rf '${g.home}'")
		Ok({})
	}

	# ── ADR 0025: the easy/moderate/hard split is read from heart-rate zones for
	# every sport, under each sport's own zones, and from the power or pace split
	# only for a session whose heart rate cannot carry it. One week holds a power
	# sport and a pace sport, each hard by its threshold and easy by heart rate,
	# beside a strapless ride, sessions at a zone ceiling, and a rowing session
	# with zones of its own. Zones: Z2 ceiling 145, Z3 ceiling 158.
	b_hr_split! : Ctx => Try({}, _)
	b_hr_split! = |ctx| {
		h = gate_home!(ctx.bin)?
		row! = |id| Str.trim(sql!(h.db, "SELECT easy_s || '/' || moderate_s || '/' || hard_s || '/' || split_by || '/' || hard_session || '/' || polarized FROM activity_intensity WHERE activity_id = ${I64.to_str(id)};"))
		pi! = |id| Str.trim(sql!(h.db, "SELECT COALESCE(pi_hard_s, 0) FROM activity_metrics WHERE activity_id = ${I64.to_str(id)};"))
		# hard rides and runs first, so the family's FTP and the run's threshold pace derive
		_ = gate_session!(h.db, 9801, "Ride", "2026-03-02", 200, 0, 165)
		_ = gate_session!(h.db, 9802, "Ride", "2026-03-03", 200, 0, 165)
		_ = gate_session!(h.db, 9805, "Run", "2026-03-02", 0, 3, 165)
		_ = gate_session!(h.db, 9806, "Run", "2026-03-03", 0, 3, 165)
		_ = gate_session!(h.db, 9803, "Ride", "2026-03-04", 200, 0, 135)
		_ = gate_session!(h.db, 9804, "Run", "2026-03-05", 0, 3, 135)
		_ = gate_session!(h.db, 9807, "Ride", "2026-03-06", 200, 0, 0)
		_ = gate_session!(h.db, 9812, "Run", "2026-03-06", 0, 3, 0)
		_ = gate_session!(h.db, 9808, "Ride", "2026-03-07", 0, 0, 158)
		_ = gate_session!(h.db, 9809, "Ride", "2026-03-07", 0, 0, 145)
		_ = gate_session!(h.db, 9810, "Rowing", "2026-03-08", 0, 0, 150)
		_ = stride!(ctx.bin, h.home, ["analyze"])
		check!("a ride hard by power with its heart rate in Z2 splits easy by heart rate (${row!(9803)}, power hard ${pi!(9803)} s)", row!(9803) == "1499/0/0/hr/0/1" and pi!(9803) != "0")?
		check!("...and so does a run hard by pace in the same week (${row!(9804)}, pace hard ${pi!(9804)} s)", row!(9804) == "1499/0/0/hr/0/1" and pi!(9804) != "0")?
		check!("a hard session by heart rate is a hard session (${row!(9801)})", row!(9801) == "0/0/1499/hr/1/1")?
		check!("a ride with no heart rate falls back to its power split and still counts (${row!(9807)})", row!(9807) == "0/0/${pi!(9807)}/power_pace/1/1" and pi!(9807) != "0")?
		check!("a run with no heart rate, beside runs heart rate judged hard, keeps its pace split (${row!(9812)})", Str.ends_with(row!(9812), "/power_pace/1/1") and Str.trim(sql!(h.db, "SELECT split_source_used FROM activity_metrics WHERE activity_id = 9812;")) == "derived")?
		check!("heart rate at the Z3 ceiling is moderate, not hard (${row!(9808)})", row!(9808) == "0/1499/0/hr/0/1")?
		check!("heart rate at the Z2 ceiling is easy (${row!(9809)})", row!(9809) == "1499/0/0/hr/0/1")?
		check!("150 bpm under the global zones is moderate for a rowing session (${row!(9810)})", row!(9810) == "0/1499/0/hr/0/1")?
		cfg! = |_| Str.trim(sql!(h.db, "SELECT zones_set || '/' || CAST(z2_max AS INTEGER) || '/' || CAST(z3_max AS INTEGER) || '/' || override_sports FROM hr_zone_config;"))
		check!("the zone config view reads the global set with no sport of its own (${cfg!({})})", cfg!({}) == "1/145/158/")?
		_ = sql!(h.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z3_max_rowing', '145');")
		_ = stride!(ctx.bin, h.home, ["analyze"])
		check!("...and under rowing's own Z3 ceiling of 145 the same session is hard (${row!(9810)})", row!(9810) == "0/0/1499/hr/1/1")?
		check!("...which the zone config view names as a sport with zones of its own (${cfg!({})})", cfg!({}) == "1/145/158/rowing")?
		# a per-sport zone key spelled with capitals is read by nothing, since
		# analyze lowercases the sport it reads zones for: config set refuses it,
		# and the zone config view ignores one already stored
		set_mixed = stride!(ctx.bin, h.home, ["config", "set", "hr_z2_max_Ride", "150"])
		check!("config set refuses a zone key spelled with capitals, naming the lowercase key analyze reads", Str.contains(set_mixed, "unknown_key") and Str.contains(set_mixed, "hr_z2_max_ride"))?
		_ = sql!(h.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z2_max_Ride', '150');")
		check!("...and the zone config view ignores one already stored, as analyze does (${cfg!({})})", cfg!({}) == "1/145/158/rowing")?
		_ = sql!(h.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z4_max_rowing', '0');")
		ovr = Str.trim(sql!(h.db, "SELECT COALESCE(group_concat(zone || '/' || sport || '/' || ceiling, ','), '') FROM hr_zone_overrides;"))
		check!("...and the per-sport zone view reads rowing's Z3 key alone, past a key spelled with capitals and one holding no positive ceiling (${ovr})", ovr == "3/rowing/145")?
		_ = sql!(h.db, "DELETE FROM config WHERE key = 'hr_z4_max_rowing';")
		_ = sql!(h.db, "DELETE FROM config WHERE key = 'hr_z2_max_Ride';")
		# a strap that drops out after 600 of 1500 seconds covers under half the
		# session, so its zone seconds do not carry the split and the power does
		_ = gate_session!(h.db, 9811, "Ride", "2026-03-09", 200, 0, 0)
		prefix = Str.join_with(List.map(int_seq(1500), |i| if (i < 600) "135" else "0"), ",")
		_ = sql!(h.db, "UPDATE streams SET raw_json = substr(raw_json, 1, length(raw_json) - 1) || ',\"heartrate\":{\"data\":[${prefix}]}}' WHERE activity_id = 9811;")
		_ = stride!(ctx.bin, h.home, ["analyze"])
		zone_s = Str.trim(sql!(h.db, "SELECT z1_s + z2_s FROM activity_metrics WHERE activity_id = 9811;"))
		check!("a ride whose heart rate covers under half of it splits by its power, not by its ${zone_s} zone seconds (${row!(9811)})", row!(9811) == "0/0/${pi!(9811)}/power_pace/1/1" and pi!(9811) != "0" and zone_s != "0")?
		# with no zones set, the stored zone seconds were classified by zones no
		# longer configured: only the power or pace split counts
		_ = sql!(h.db, "DELETE FROM config WHERE key LIKE 'hr_z%';")
		check!("with no zones set the view says so (${cfg!({})})", cfg!({}) == "0/0/0/")?
		check!("...the power-hard ride reads its power split (${row!(9803)})", row!(9803) == "0/0/${pi!(9803)}/power_pace/1/1")?
		check!("...and a session with heart rate alone holds no split rather than a zero share (${row!(9808)})", row!(9808) == "0/0/0/none/0/1")?
		_ = sh!("rm -rf '${h.home}'")
		# compare reads the same classes: a strapless ride is its week's only
		# session, and its power split counts there (two hard rides weeks earlier
		# give the family its FTP, outside both of compare's windows)
		cmp = gate_home!(ctx.bin)?
		ago! = |n| Str.trim(sh!("date -v-${n}d +%F 2>/dev/null || date -d '${n} days ago' +%F"))
		_ = gate_session!(cmp.db, 9821, "Ride", ago!("20"), 200, 0, 165)
		_ = gate_session!(cmp.db, 9822, "Ride", ago!("18"), 200, 0, 165)
		_ = gate_session!(cmp.db, 9823, "Ride", ago!("3"), 200, 0, 0)
		_ = stride!(ctx.bin, cmp.home, ["analyze"])
		week = strjq!({ ..ctx, home: cmp.home, db: cmp.db }, ["compare", "7d"], ".data.current | [.sessions, .polarization_known, (if .hard_s <= 0 then 0 else ((.hard_s + 30) / 60 | floor) end), .easy_pct] | map(tostring) | join(\"/\")")
		check!("compare counts a strapless ride's power split in its week (${week})", week == "1/true/25/0" or week == "1/true/24/0")?
		_ = sh!("rm -rf '${cmp.home}'")
		Ok({})
	}

	# ── an athlete who trains easy only: two rides at 200 W and two runs at 3
	# m/s in the last 60 days, heart rate held at 135 (zone 2 of the gate's
	# zones), so every 20-minute best is judged and none spent a second above
	# the Z3 ceiling. Every threshold doctor lists is absent, each with its
	# reason, its sentence and what sets it, and every surface that shows a
	# threshold says the same; one hard ride then sets the ride's FTP alone.
	b_threshold_reasons! : Ctx => Try({}, _)
	b_threshold_reasons! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		ago! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		conforms! = |schema, args| payload_conforms!("stride ${args}", "HOME='${e.home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE=http://127.0.0.1:9 '${ctx.bin}' ${args}", ".data", schema)
		_ = gate_session!(e.db, 9761, "Ride", ago!(20), 200, 0, 135)
		_ = gate_session!(e.db, 9762, "Ride", ago!(10), 200, 0, 135)
		_ = gate_session!(e.db, 9763, "Run", ago!(15), 0, 3, 135)
		_ = gate_session!(e.db, 9764, "Run", ago!(5), 0, 3, 135)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		rows = strjq!(ectx, ["doctor"], "[.data.thresholds[] | .sport + \":\" + .signal + \":\" + (.known | tostring) + \":\" + .reason_code] | join(\",\")")
		check!("doctor lists every threshold of an easy-only athlete as absent, each with its reason (${rows})", rows == "Ride:power:false:none_hard,Run:pace:false:none_hard")?
		check!("...each with a sentence and what sets it", strjq!(ectx, ["doctor"], "[.data.thresholds[] | select((.known | not) and (.reason | length) > 0 and (.next | length) > 0)] | length") == "2")?
		check!("...and the seconds above zone 3 measured as none, against the five minutes needed", strjq!(ectx, ["doctor"], "[.data.thresholds[] | [.max_z4_s, .max_z4_known, .needed_s, .bests, .judged, .hard] | map(tostring) | join(\"/\")] | join(\",\")") == "0/true/300/2/2/0,0/true/300/2/2/0")?
		check!("...its THRESHOLDS area names none set, with the codes", strjq!(ectx, ["doctor"], ".data.areas[] | select(.area == \"THRESHOLDS\") | .state + \":\" + .summary + \":\" + ([.items[].reason_code] | join(\"+\"))") == "check:0 of 2 set; none yet for cycling, running:none_hard+none_hard")?
		check!("...and its verdict says no threshold is set", Str.contains(strjq!(ectx, ["doctor"], ".data.verdict"), "no threshold is set yet"))?
		check!("...in a doctor payload with no threshold that conforms to its schema", conforms!("doctor", "doctor"))?
		shown = stride_human!(ctx.bin, e.home, ["doctor"])
		check!("...and to a human, the area, the reason and the test that sets it", Str.contains(shown, "THRESHOLDS  check    0 of 2 set; none yet for cycling, running") and Str.contains(shown, "your best 20 minutes, 200 W, spent no time above zone 3; an FTP needs a 20-minute best with 5:00 above zone 3") and Str.contains(shown, "-> one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"))?
		check!("summary carries the same rows", strjq!(ectx, ["summary"], "[.data.thresholds[] | .reason_code] | join(\",\")") == "none_hard,none_hard" and conforms!("summary", "summary"))?
		check!("...and leads with the reason, then what easy training shows", Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "\n  cycling: no FTP — your best 20 minutes, 200 W") and Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "\n  durability: "))?
		check!("power-curve names the ride's reason", strjq!(ectx, ["power-curve", "60", "Ride"], ".data.ftp_reason_code") == "none_hard" and conforms!("power_curve", "power-curve 60 Ride"))?
		check!("pace-curve names the run's", strjq!(ectx, ["pace-curve", "60", "Run"], ".data.threshold_reason_code") == "none_hard" and conforms!("pace_curve", "pace-curve 60 Run"))?
		check!("zones gives the same reason beside the heart-rate zones in force, since these rides carry power", strjq!(ectx, ["zones"], ".data | [.ftp_known, .power_reason_code, .hr_zones.set] | map(tostring) | join(\",\")") == "false,none_hard,true" and Str.contains(stride_human!(ctx.bin, e.home, ["zones"]), "(none_hard)") and conforms!("zones", "zones"))?
		# an erg rower with no power meter has an FTP read from the erg's pace (an
		# erg's one threshold), so rowing has a power row and no pace row; and a
		# swim with no stream is not missing its pace: with no Strava account
		# connected it is an export's, and with one it waits for its stream
		_ = gate_session!(e.db, 9766, "Rowing", ago!(12), 0, 3, 135)
		_ = gate_session!(e.db, 9767, "Rowing", ago!(6), 0, 3, 135)
		_ = sql!(e.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9768, 'swim 9768', 'Swim', '${ago!(4)}T07:00:00Z', 1800, 1500);")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		rows3 = strjq!(ectx, ["doctor"], "[.data.thresholds[] | select(.sport == \"Rowing\" or .sport == \"Swim\") | .sport + \":\" + .signal + \":\" + .reason_code] | join(\",\")")
		check!("an erg rower without power is judged on the FTP her pace gives, with no pace row (${rows3})", Str.contains(rows3, "Rowing:power:none_hard") and !(Str.contains(rows3, "Rowing:pace")))?
		check!("...and with no Strava account connected, a swim with no stream is an export's, never awaited", Str.contains(rows3, "Swim:pace:export_only"))?
		# a connected account owes the swim its stream: it waits for it
		_ = sql!(e.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_refresh_token', 'e2e-refresh');")
		check!("...while a connected account's swim still owed its stream is waiting for it", Str.contains(strjq!(ectx, ["doctor"], "[.data.thresholds[] | select(.sport == \"Swim\") | .signal + \":\" + .reason_code] | join(\",\")"), "pace:awaiting_streams"))?
		_ = sql!(e.db, "DELETE FROM config WHERE key = 'strava_refresh_token'; DELETE FROM activities WHERE id IN (9766, 9767, 9768); DELETE FROM activity_metrics WHERE activity_id IN (9766, 9767, 9768); DELETE FROM streams WHERE activity_id IN (9766, 9767);")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		_ = sql!(e.db, "UPDATE activities SET max_hr = 140;")
		_ = stride!(ctx.bin, e.home, ["config", "set", "age", "40"])
		check!("an age names Tanaka's maximum beside zones set by hand", strjq!(ectx, ["doctor"], ".data.markers.zone_check | [.basis, .age, .tanaka_max, .finding] | map(tostring) | join(\",\")") == "setting,40,180,zone4_never_reached")?
		check!("...and an age outside whole years is refused", Str.contains(stride!(ctx.bin, e.home, ["config", "set", "age", "0"]), "bad_value"))?
		_ = gate_session!(e.db, 9765, "Ride", ago!(3), 210, 0, 165)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		rows2 = strjq!(ectx, ["doctor"], "[.data.thresholds[] | .sport + \":\" + (.known | tostring) + \":\" + .reason_code] | join(\",\")")
		check!("one hard ride sets the ride's FTP and leaves the runs' reason (${rows2})", rows2 == "Ride:true:,Run:false:none_hard")?
		check!("...and the area counts it, the one ride being too few to check the FTP by, so a test is due", strjq!(ectx, ["doctor"], ".data.areas[] | select(.area == \"THRESHOLDS\") | .summary") == "1 of 2 set; none yet for running; test due for cycling")?
		due = strjq!(ectx, ["doctor"], "[.data.thresholds[] | select(.sport == \"Ride\") | [.test_due, .test_due_code] | map(tostring) | join(\":\")] | join(\",\")")
		check!("...and the ride's row says a test is due, and why, as power-curve does for the same FTP whatever its window (${due})", Str.starts_with(due, "true:") and strjq!(ectx, ["power-curve", "30", "Ride"], "[.data.test_due, .data.test_due_code] | map(tostring) | join(\":\")") == due and strjq!(ectx, ["doctor"], "[.data.thresholds[] | select(.sport == \"Ride\") | .test_due_reason] | join(\"\")") != "")?
		_ = sh!("rm -rf '${e.home}'")
		Ok({})
	}

	# An athlete who trains easily reads as easy training, not as gaps to fix:
	# with no hard session and no threshold, summary writes what her easy
	# training shows where a zone gap would stand; zones from an age formula
	# name the easy/moderate boundary an estimate, sport by sport as analyze
	# split them, and only where heart rate split anything; and the curve
	# commands carry power per heartbeat on steady sessions and how hard the
	# sessions behind each window's bests were. Zones set by hand name no
	# estimate, and one hard session brings the gap back and makes the two
	# windows' bests incomparable.
	b_easy_verdicts! : Ctx => Try({}, _)
	b_easy_verdicts! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		ago! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		conforms! = |schema, args| payload_conforms!("stride ${args}", "HOME='${e.home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE=http://127.0.0.1:9 '${ctx.bin}' ${args}", ".data", schema)
		# the zones `stride setup max_hr=180` stores, 180 being Tanaka's maximum at 40
		age_zones = "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z1_max', '138'), ('hr_z2_max', '144'), ('hr_z3_max', '152'), ('hr_z4_max', '160');"
		_ = sql!(e.db, age_zones)
		_ = stride!(ctx.bin, e.home, ["config", "set", "age", "40"])
		_ = gate_session!(e.db, 9781, "Ride", ago!(50), 180, 0, 135)
		_ = gate_session!(e.db, 9782, "Ride", ago!(40), 180, 0, 135)
		_ = gate_session!(e.db, 9783, "Ride", ago!(20), 190, 0, 135)
		_ = gate_session!(e.db, 9784, "Ride", ago!(10), 190, 0, 135)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		shown = stride_human!(ctx.bin, e.home, ["summary"])
		check!("an easy-only athlete's summary flags her easy and her zones estimated", strjq!(ectx, ["summary"], "[.data.easy_only, .data.zones_estimated, .data.markers.zone_check.basis, (.data.zones_estimate.sports | join(\"+\")), .data.zones_estimate.all] | map(tostring) | join(\",\")") == "true,true,age_formula,Ride,true" and conforms!("summary", "summary"))?
		check!("...writes what easy training shows where a zone gap would stand, never the gap", !(Str.contains(shown, "zone gap")) and Str.contains(shown, "\n    easy training: no hard session in 28 days and no threshold set, so no time in zone 5"))?
		check!("...and names the easy/moderate boundary an estimate", Str.contains(shown, "\n    easy/moderate boundary: estimated, your zones come from an age formula, not a test\n"))?
		eff = strjq!(ectx, ["power-curve", "30", "Ride"], ".data.efficiency | [.known, .lens, .early_sessions, .late_sessions, (.delta_pct | round)] | map(tostring) | join(\",\")")
		check!("power-curve reads power per heartbeat on steady rides, this window against the one before (${eff})", eff == "true,power,2,2,6" and conforms!("power_curve", "power-curve 30 Ride"))?
		check!("...and says it to a human", Str.contains(stride_human!(ctx.bin, e.home, ["power-curve", "30", "Ride"]), "\n\nsteady sessions: +6% power per heartbeat on steady cycling against the 30 days before"))?
		bike = strjq!(ectx, ["power-curve", "30", "bike"], ".data.efficiency | [.known, .lens, .early_sessions, .late_sessions, (.delta_pct | round)] | map(tostring) | join(\",\")")
		check!("...the same trend for the family word bike (${bike})", bike == eff)?
		water = strjq!(ectx, ["power-curve", "30", "Rowing", "water"], ".data.efficiency | [.known, .reason_code] | map(tostring) | join(\",\")")
		check!("...rows on the water with no steady row read as too few, never as a sport the trend does not read (${water})", water == "false,too_few")?
		walk = strjq!(ectx, ["pace-curve", "30", "walk"], ".data.efficiency | [.known, .reason_code] | map(tostring) | join(\",\")")
		check!("...and a walk's pace curve says the trend never reads walks (${walk})", walk == "false,sport_not_read")?
		easy_bests = strjq!(ectx, ["power-curve", "30", "Ride"], ".data | [.bests_reading, .bests_effort.now.sessions, .bests_effort.now.hard, .bests_effort.before.sessions, .bests_effort.before.hard] | map(tostring) | join(\",\")")
		check!("...and reads both windows' bests as easy efforts, none hard behind them (${easy_bests})", easy_bests == "easy,2,0,2,0")?
		check!("...with no efficiency line for a pooled curve, which names no sport", strjq!(ectx, ["power-curve", "30"], ".data.efficiency.known | tostring") == "false" and !(Str.contains(stride_human!(ctx.bin, e.home, ["power-curve", "30"]), "steady sessions:")))?
		check!("pace-curve carries the same fields", conforms!("pace_curve", "pace-curve 30 Run") and strjq!(ectx, ["pace-curve", "30", "Run"], ".data.bests_reading") == "compare")?
		_ = sql!(e.db, "UPDATE config SET value = '146' WHERE key = 'hr_z2_max';")
		check!("zones set by hand name no estimate", strjq!(ectx, ["summary"], ".data.zones_estimated | tostring") == "false" and !(Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "easy/moderate boundary")))?
		_ = sql!(e.db, age_zones)
		# zones 3 and 4 set by hand over a zone 2 from the formula: the estimate
		# is that zone 2 ceiling alone
		_ = sql!(e.db, "UPDATE config SET value = '155' WHERE key = 'hr_z3_max'; UPDATE config SET value = '165' WHERE key = 'hr_z4_max';")
		check!("zones 3 and 4 set by hand still name the zone 2 ceiling an estimate", strjq!(ectx, ["summary"], ".data.zones_estimate | [.all, .partial] | map(tostring) | join(\",\")") == "true,true" and Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "\n    easy/moderate boundary: estimated, your zone 2 ceiling comes from an age formula, not a test\n"))?
		_ = sql!(e.db, age_zones)
		# a marked 30-minute test whose threshold heart rate, to the beat, gives
		# these ceilings makes the zone check's basis a test's, while their zone
		# 2 ceiling, the one Tanaka's maximum at her age gives, stays an
		# estimate; an age stored as no whole number is no age
		_ = sql!(e.db, "INSERT INTO threshold_tests (activity_id, kind, signal, value) VALUES (9781, 'tt30', 'hr', 161.6);")
		tested = strjq!(ectx, ["summary"], ".data | [.zones_estimated, .markers.zone_check.basis] | map(tostring) | join(\",\")")
		tested_hr = Str.trim(sql!(e.db, "SELECT group_concat(threshold_hr) FROM hr_zone_tests;"))
		check!("a tt30 test at 161.6 bpm, 162 to the beat, makes the zone check's basis a test's, the zone 2 ceiling still an estimate (${tested}, ${tested_hr})", tested == "true,test" and tested_hr == "162")?
		_ = sql!(e.db, "DELETE FROM threshold_tests WHERE activity_id = 9781;")
		ages = Str.trim(sql!(e.db, "SELECT (SELECT age FROM hr_zone_config); UPDATE config SET value = '40 years' WHERE key = 'age'; SELECT (SELECT age FROM hr_zone_config); UPDATE config SET value = '40' WHERE key = 'age';"))
		check!("the zone config view reads the configured age, and 0 for one stored as no whole number (${ages})", ages == "40\n0")?
		# runs on the global age-formula zones beside rides on zones of their own
		# set by hand: only running's boundary is the estimate
		_ = gate_session!(e.db, 9786, "Run", ago!(15), 0, 3, 135)
		_ = gate_session!(e.db, 9787, "Run", ago!(8), 0, 3, 135)
		_ = sql!(e.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z1_max_ride', '120'), ('hr_z2_max_ride', '145'), ('hr_z3_max_ride', '158'), ('hr_z4_max_ride', '168');")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		per_sport = strjq!(ectx, ["summary"], ".data | [.zones_estimated, (.zones_estimate.sports | join(\"+\")), .zones_estimate.all] | map(tostring) | join(\",\")")
		check!("a sport whose zones were set by hand drops out of the estimate (${per_sport})", per_sport == "true,Run,false" and Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "\n    easy/moderate boundary: estimated for running, whose zones come from an age formula, not a test\n"))?
		_ = sql!(e.db, "DELETE FROM config WHERE key GLOB 'hr_z[1-4]_max_ride'; DELETE FROM activities WHERE id IN (9786, 9787); DELETE FROM activity_metrics WHERE activity_id IN (9786, 9787); DELETE FROM streams WHERE activity_id IN (9786, 9787);")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		# 25 minutes at 156 bpm sits in zone 4: a hard session with no zone 5 time
		_ = gate_session!(e.db, 9785, "Ride", ago!(5), 190, 0, 156)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		check!("one hard session makes her no longer easy-only, and the zone gap returns", strjq!(ectx, ["summary"], ".data.easy_only | tostring") == "false" and Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "zone gap: no Z5"))?
		check!("...and makes the two windows' bests incomparable", strjq!(ectx, ["power-curve", "30", "Ride"], ".data.bests_reading") == "hard_now_only")?
		_ = sh!("rm -rf '${e.home}'")
		# rides with power and no heart rate, under the same zones: heart rate
		# split nothing, so no heart-rate boundary is estimated
		n = gate_home!(ctx.bin)?
		nctx = { ..ctx, home: n.home, db: n.db }
		n_ago! = |d| Str.trim(sql!(n.db, "SELECT date('now', '-${U64.to_str(d)} days');"))
		_ = sql!(n.db, age_zones)
		_ = stride!(ctx.bin, n.home, ["config", "set", "age", "40"])
		_ = gate_session!(n.db, 9791, "Ride", n_ago!(20), 180, 0, 0)
		_ = gate_session!(n.db, 9792, "Ride", n_ago!(10), 180, 0, 0)
		_ = stride!(ctx.bin, n.home, ["analyze"])
		no_hr = strjq!(nctx, ["summary"], ".data | [.zones_estimated, .last_28d.hr_streams] | map(tostring) | join(\",\")")
		check!("with no heart-rate stream no boundary is estimated (${no_hr})", no_hr == "false,0" and !(Str.contains(stride_human!(ctx.bin, n.home, ["summary"]), "easy/moderate boundary")))?
		_ = sh!("rm -rf '${n.home}'")
		Ok({})
	}

	# ── durability reads drift only from a session that held its output, after
	# its warm-up: a 50-minute ride at 200 W for its first half and 150 W for its
	# second, heart rate 135 throughout, stores a drift of 25%, all of it the
	# easier second half. Alone, it leaves the marker absent with its reason.
	# Beside it, a 40-minute ride held at 200 W whose heart rate climbs from 95
	# to 135 over its first eight minutes stores the drift that climb makes,
	# and durability reads it as none, since its warm-up is left out.
	b_steady_drift! : Ctx => Try({}, _)
	b_steady_drift! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		ago! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		conforms! = |schema, args| payload_conforms!("stride ${args}", "HOME='${e.home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE=http://127.0.0.1:9 '${ctx.bin}' ${args}", ".data", schema)
		series = |n, f| Str.join_with(List.map(int_seq(n), f), ",")
		ride! = |id, name, day, n, watts, beats| sql!(e.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (${I64.to_str(id)}, '${name}', 'Ride', '${day}T09:00:00Z', ${U64.to_str(n)}, 0); INSERT INTO streams (activity_id, raw_json) VALUES (${I64.to_str(id)}, '{\"time\":{\"data\":[${series(n, |i| U64.to_str(i))}]},\"watts\":{\"data\":[${series(n, watts)}]},\"heartrate\":{\"data\":[${series(n, beats)}]}}');")
		stored! = |id| Str.trim(sql!(e.db, "SELECT CAST(ROUND(decoupling_pct) AS INTEGER) FROM activity_metrics WHERE activity_id = ${I64.to_str(id)};"))
		_ = ride!(9771, "easier second half", ago!(8), 3000, |i| if (i < 1500) "200" else "150", |_| "135")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		dura = strjq!(ectx, ["doctor"], ".data.markers.durability | [.known, .reason_code] | map(tostring) | join(\",\")")
		check!("a ride whose second half is easier at the same heart rate stores ${stored!(9771)}% drift, and durability reads none from it (${dura})", stored!(9771) == "25" and dura == "false,output_not_held")?
		check!("...in doctor and summary payloads that conform to their schemas", conforms!("doctor", "doctor") and conforms!("summary", "summary"))?
		check!("...and a human reads why", Str.contains(stride_human!(ctx.bin, e.home, ["doctor"]), "the one steady session in 90 days with a heart-rate drift reading did not hold its output within 5.0% between its halves"))?
		_ = ride!(9772, "warm-up", ago!(4), 2400, |_| "200", |i| U64.to_str(if (i < 480) 95 + 40 * i // 480 else 135))
		_ = stride!(ctx.bin, e.home, ["analyze"])
		held = strjq!(ectx, ["doctor"], ".data.markers.durability | [.known, .moving_time, .drift_pct, .output_change_pct] | map(tostring) | join(\",\")")
		check!("...while a steady ride whose heart rate climbs in its first minutes stores ${stored!(9772)}% drift and is read after its warm-up as none (${held})", stored!(9772) == "6" and held == "true,2400,0,0")?
		_ = sh!("rm -rf '${e.home}'")
		Ok({})
	}

	# a fresh home holding only the zones b_threshold_gate! judges by
	gate_home! : Str => Try({ home : Str, db : Str }, _)
	gate_home! = |bin| {
		home = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		db = "${home}/.stride/db.sqlite"
		_ = stride!(bin, home, ["init"])
		_ = sql!(db, "INSERT OR REPLACE INTO config (key, value) VALUES ('hr_z1_max', '120'), ('hr_z2_max', '145'), ('hr_z3_max', '158'), ('hr_z4_max', '168');")
		Ok({ home, db })
	}

	# one 1500 s session of `sport` at 1 Hz: constant watts when `w` > 0, a distance
	# stream at `mps` metres per second when `mps` > 0, constant HR when `hr` > 0
	gate_session! : Str, I64, Str, Str, U64, U64, U64 => {}
	gate_session! = |db, id, sport, day, w, mps, hr| {
		n : U64
		n = 1500
		series = |f| Str.join_with(List.map(int_seq(n), f), ",")
		times = "\"time\":{\"data\":[${series(|i| U64.to_str(i))}]}"
		watts = if (w > 0) ",\"watts\":{\"data\":[${series(|_| U64.to_str(w))}]}" else ""
		dist = if (mps > 0) ",\"distance\":{\"data\":[${series(|i| U64.to_str(i * mps))}]}" else ""
		hrs = if (hr > 0) ",\"heartrate\":{\"data\":[${series(|_| U64.to_str(hr))}]}" else ""
		sid = I64.to_str(id)
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (${sid}, 'gate ${sid}', '${sport}', '${day}T09:00:00Z', ${U64.to_str(n)}, ${U64.to_str(n * mps)}); INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${sid}, '{${times}${watts}${dist}${hrs}}');")
		{}
	}

	# one 2400 s Ride at 1 Hz: 150 W, with 400 W from 300 to 599 s and 300 W
	# from 1200 to 1799 s, its heart rate trailing each change of effort from
	# 130 bpm with a 30-second time constant, towards 180 in the first block
	# and 175 in the second, so its 5-minute best is the first block and its
	# 10-minute best the second
	lagged_ride! : Str, I64, Str => {}
	lagged_ride! = |db, id, day| {
		n : U64
		n = 2400
		series = |f| Str.join_with(List.map(int_seq(n), f), ",")
		e = |x| (2.718281828459045.F64).pow(0.0 - x / 30.0)
		hr_at = |i| {
			t = i.to_f64()
			if (t < 300.0) 130.0
			else if (t < 600.0) 180.0 - 50.0 * e(t - 300.0)
			else if (t < 1200.0) 130.0 + 50.0 * e(t - 600.0)
			else if (t < 1800.0) 175.0 - 45.0 * e(t - 1200.0)
			else 130.0 + 45.0 * e(t - 1800.0)
		}
		times = "\"time\":{\"data\":[${series(|i| U64.to_str(i))}]}"
		watts = ",\"watts\":{\"data\":[${series(|i| if (i >= 300 and i < 600) "400" else if (i >= 1200 and i < 1800) "300" else "150")}]}"
		hrs = ",\"heartrate\":{\"data\":[${series(|i| I64.to_str((hr_at(i).round_to_i64_try()).ok_or(0)))}]}"
		sid = I64.to_str(id)
		_ = sql!(db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (${sid}, 'lagged ${sid}', 'Ride', '${day}T09:00:00Z', ${U64.to_str(n)}, 0); INSERT OR REPLACE INTO streams (activity_id, raw_json) VALUES (${sid}, '{${times}${watts}${hrs}}');")
		{}
	}

	# ── an unscored session reads unscored, never 0 (ADR 0009): a ride scored by
	# its heart rate nine days ago, then a lift and a walk with no heart rate,
	# rating or threshold in the last week. Every surface that sums or compares
	# load counts the two apart and says why and what scores one; the sessions
	# with no heart-rate stream show no zone minutes and no hard minutes; zones
	# shows the heart-rate zones in force.
	b_unscored_states! : Ctx => Try({}, _)
	b_unscored_states! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		ago! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		conforms! = |schema, args| payload_conforms!("stride ${args}", "HOME='${e.home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE=http://127.0.0.1:9 '${ctx.bin}' ${args}", ".data", schema)
		human! = |args| stride_human!(ctx.bin, e.home, args)
		_ = gate_session!(e.db, 9851, "Ride", ago!(9), 0, 0, 130)
		_ = gate_session!(e.db, 9852, "WeightTraining", ago!(2), 0, 0, 0)
		_ = gate_session!(e.db, 9853, "Walk", ago!(3), 0, 1, 0)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		models = strjq!(ectx, ["activities"], "[.data[] | .load_model] | join(\",\")")
		check!("the lift and the walk are unscored and the ride is scored (${models})", models == "none,none,hr_zones")?
		cmp = human!(["compare", "7d"])
		check!("compare counts the two unscored sessions and draws no load trend from their 0", strjq!(ectx, ["compare", "7d"], ".data | [.current.unscored_sessions, .prior.unscored_sessions] | map(tostring) | join(\",\")") == "2,0" and Str.contains(cmp, "→ load not compared: 2 sessions the last 7d unscored") and !(Str.contains(cmp, "backed off")) and conforms!("compare", "compare 7d"))?
		summ = human!(["summary"])
		lift = strjq!(ectx, ["summary"], ".data.sports_28d[] | select(.sport == \"WeightTraining\") | [.unscored_sessions, .unscored_reason_code] | map(tostring) | join(\",\")")
		check!("summary counts the lift unscored with its reason and the command that scores it, with no distance cell (${lift})", lift == "1,too_few_measured" and strjq!(ectx, ["summary"], ".data.last_7d.unscored_sessions | tostring") == "2" and Str.contains(summ, "    strength: 1 sessions · 0.4h · unscored\n      unscored: no power, heart rate or rating, and fewer than 5 measured strength sessions in the 90 days before it to fill its load from; a rating on Strava's save screen or `stride rate <id> <1-10>` scores it from your rating") and Str.contains(summ, "fitness by sport: cycling 0.") and Str.contains(summ, " unscored in the 28 days (sport mix below)") and conforms!("summary", "summary"))?
		day = strjq!(ectx, ["load", "14"], ".data[] | select(.day == \"${ago!(2)}\") | [.sessions, .unscored_sessions, .load] | map(tostring) | join(\",\")")
		check!("load counts the lift's day as a session with no load, not a rest day (${day})", day == "1,1,0" and Str.contains(human!(["load", "30"]), "unscored") and conforms!("load", "load 30"))?
		check!("activities flags the hard minutes of a session with no heart-rate stream as absent", strjq!(ectx, ["activities"], "[.data[] | .hard_known | tostring] | join(\",\")") == "false,false,true" and Str.contains(human!(["activities"]), "│ 25m  │ -    │ -              │ -    │") and conforms!("activities", "activities"))?
		act = human!(["activity", "9852"])
		check!("activity says why the lift carries no load and what scores it, and that it holds no heart-rate stream", Str.contains(act, "       no power, heart rate or rating, and fewer than 5 measured strength sessions in the 90 days before it to fill its load from; a rating on Strava's save screen or `stride rate 9852 <1-10>` scores it from your rating") and Str.contains(act, "zones  no heart-rate stream; a chest strap or a watch") and Str.contains(act, "hard   not read: no heart-rate stream") and !(Str.contains(act, "Z1 0m")))?
		rev = human!(["review", ago!(2)])
		check!("review reads the unlinked lift as unscored with its reason, never 0 load", Str.contains(rev, "strength — unlinked, unscored: no power, heart rate or rating, and fewer than 5 measured strength sessions in the 90 days before it to fill its load from; a rating on Strava's save screen or `stride rate 9852 <1-10>`") and !(Str.contains(rev, "0 load")) and conforms!("review", "review ${ago!(2)}"))?
		doc = human!(["doctor"])
		scoring = strjq!(ectx, ["doctor"], "[.data.areas[] | select(.area == \"SCORING\") | .items[] | select(.reason_code != \"\") | .reason_code + \"|\" + .value] | join(\",\")")
		check!("doctor names the unscored lift and walk by their reason, with what scores one (${scoring})", scoring == "too_few_measured|2 sessions, 0.8 h" and Str.contains(doc, "walking and strength with no power, heart rate, rating or relative effort, and fewer than 5 measured sessions of its sport in the 90 days before each to fill its load from") and Str.contains(doc, "-> a rating on Strava's save screen (\"How did that activity feel?\") or `stride rate <id> <1-10>` scores one from your rating; with 5 measured sessions") and conforms!("doctor", "doctor"))?
		# the lift and the walk are 50 of the 75 minutes: the scored session
		# share reads that in hours, in doctor's SCORING summary and its
		# coverage, and in summary's week, which holds no load to share out
		said = strjq!(ectx, ["doctor"], ".data.areas[] | select(.area == \"SCORING\") | .summary")
		walk = strjq!(ectx, ["doctor"], ".data.coverage.families[] | select(.family == \"Walk\") | [.sessions, .moving_time, .unscored.sessions, .unscored.moving_time] | map(tostring) | join(\",\")")
		week = strjq!(ectx, ["summary"], ".data.last_7d.load_coverage | [.known, .sessions, .moving_time, .unscored.sessions, .unscored.moving_time] | map(tostring) | join(\",\")")
		check!("doctor and summary count the unscored sessions in hours as well as sessions (${said}; ${walk}; ${week})", said == "1 of 3 sessions scored (0.4 of 1.3 h), mostly on heart rate" and walk == "1,1500,1,1500" and week == "false,2,3000,2,3000" and Str.contains(doc, "    all: 1 of 3 sessions scored, 0.4h of 1.3h · heart rate or rating 0.4h · unscored 0.8h") and Str.contains(summ, "    unscored: 2 of 3 sessions, 0.8 of 1.3h, with no load in the numbers above") and conforms!("summary", "summary"))?
		marks = strjq!(ectx, ["doctor"], ".data.markers | [.efficiency.reason_code, .durability.reason_code] | join(\",\")")
		check!("doctor's markers say the steady ride carries heart rate and no power to set it against (${marks})", marks == "no_output,no_output" and Str.contains(doc, "1 steady cycling session in 90 days carries heart rate and no power or speed to set it against"))?
		zones = human!(["zones"])
		check!("zones shows the heart-rate zones in force beside the missing FTP's reason", strjq!(ectx, ["zones"], ".data | [.ftp_known, .hr_zones.z2_max] | map(tostring) | join(\",\")") == "false,145" and Str.contains(zones, "│ Z2   │ 121-145 │") and Str.contains(zones, "power zones: none — ") and conforms!("zones", "zones"))?
		Ok({})
	}

	# ── how today felt (Report.ask_effort!): summary asks about today's lift
	# with nothing to score it, today's lift scored on heart rate alone and
	# today's walk, and about no session a rating would not change, none from
	# another day, none whose streams or whose Strava detail is still to come
	# and none rated in Strava. An answer or a `none` takes a session off for
	# good.
	b_ask_effort! : Ctx => Try({}, _)
	b_ask_effort! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		day! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		asked! = || strjq!(ectx, ["summary"], "[.data.ask_effort[] | .id | tostring] | join(\",\")")
		one! = |q| Str.trim(sql!(e.db, q))
		_ = gate_session!(e.db, 9861, "Ride", day!(0), 0, 0, 130)
		_ = gate_session!(e.db, 9862, "WeightTraining", day!(0), 0, 0, 0)
		_ = gate_session!(e.db, 9863, "WeightTraining", day!(0), 0, 0, 125)
		_ = gate_session!(e.db, 9864, "Walk", day!(0), 0, 1, 0)
		_ = gate_session!(e.db, 9865, "WeightTraining", day!(1), 0, 0, 0)
		_ = gate_session!(e.db, 9866, "WeightTraining", day!(0), 0, 0, 0)
		_ = gate_session!(e.db, 9867, "Yoga", day!(0), 0, 0, 0)
		_ = gate_session!(e.db, 9868, "Walk", day!(0), 0, 1, 0)
		_ = sql!(e.db, "DELETE FROM streams WHERE activity_id = 9866; INSERT INTO activity_details (activity_id, fetched_at) SELECT id, 0 FROM activities WHERE id BETWEEN 9861 AND 9867;")
		_ = stride!(ctx.bin, e.home, ["analyze"])
		# the rating reaches the detail after the session was scored without it
		_ = sql!(e.db, "UPDATE activity_details SET perceived_exertion = 4 WHERE activity_id = 9867;")
		first = asked!()
		check!("summary asks about today's lifts and walk that a rating would score, and about none scored, older, rated in Strava or still to be read (${first})", first == "9862,9863,9864" and one!("SELECT load_model FROM activity_metrics WHERE activity_id = 9867;") == "none")?
		check!("...in the athlete's words, naming the answer and the way out", Str.contains(stride_human!(ctx.bin, e.home, ["summary"]), "  how hard was today's strength (25m)? 1 is easy, 10 is all you had: `stride rate 9862 <1-10>`, or `none` to leave it"))?
		check!("summary with sessions to ask about conforms to its schema", validate_schema!(ectx, "summary", "summary") == "")?
		# every rung a rating replaces is asked about and no other is, read off
		# one lift given each rung in turn
		rungs = ["none", "imputed", "relative_effort", "hr_strength", "calibrated_hr", "hr_zones", "power_stream", "rtss", "rtss_cross_setting", "erg_pace", "erg_unverified", "session_rpe", "strava_rpe"]
		var $wanted = []
		for m in rungs {
			_ = sql!(e.db, "UPDATE activity_metrics SET load_model = '${m}' WHERE activity_id = 9862;")
			$wanted = List.append($wanted, if (Str.contains(asked!(), "9862")) m else "")
		}
		_ = sql!(e.db, "UPDATE activity_metrics SET load_model = 'none' WHERE activity_id = 9862;")
		asked_rungs = Str.join_with(List.keep_if($wanted, |m| m != ""), ",")
		check!("only the rungs a rating replaces are asked about (${asked_rungs})", asked_rungs == "none,imputed,relative_effort,hr_strength,calibrated_hr")?
		check!("a declined rating conforms to rate's schema and says so", validate_schema!(ectx, "rate 9862 none", "rate") == "" and strjq!(ectx, ["rate", "9862", "none"], ".data | [.rpe, .declined] | map(tostring) | join(\",\")") == "0,true")?
		_ = stride!(ctx.bin, e.home, ["rate", "9863", "7"])
		_ = stride!(ctx.bin, e.home, ["analyze"])
		check!("neither the declined lift nor the rated one is asked about again", asked!() == "9864")?
		check!("declining scores nothing and stores no rating", one!("SELECT (SELECT load_model FROM activity_metrics WHERE activity_id = 9862) || '|' || (SELECT COUNT(*) FROM ratings WHERE activity_id = 9862);") == "none|0")?
		_ = stride!(ctx.bin, e.home, ["rate", "9863", "none"])
		_ = stride!(ctx.bin, e.home, ["analyze"])
		check!("declining a rated lift keeps its rating and its load", one!("SELECT (SELECT rpe FROM ratings WHERE activity_id = 9863) || '|' || (SELECT load_model FROM activity_metrics WHERE activity_id = 9863);") == "7.0|session_rpe")?
		_ = stride!(ctx.bin, e.home, ["rate", "9862", "6"])
		_ = stride!(ctx.bin, e.home, ["analyze"])
		check!("a rating given after declining still scores the lift", one!("SELECT load_model FROM activity_metrics WHERE activity_id = 9862;") == "session_rpe" and strjq!(ectx, ["rate", "9862", "6"], ".data.declined | tostring") == "false")?
		check!("`none` for no activity is refused by name", Str.contains(stride!(ctx.bin, e.home, ["rate", "1", "none"]), "activity_not_found"))?
		_ = sh!("rm -rf '${e.home}'")
		Ok({})
	}

	# ── what scores an unrated lift (Scoring.calibration_ratio): three lifts
	# with heart rate and no rating score on heart rate alone, and doctor says
	# so without naming ratings the athlete has not given; five rated lifts with
	# heart rate beside them scale the three by those ratings, and doctor says
	# that instead.
	b_lift_ratings! : Ctx => Try({}, _)
	b_lift_ratings! = |ctx| {
		e = gate_home!(ctx.bin)?
		ectx = { ..ctx, home: e.home, db: e.db }
		ago! = |n| Str.trim(sql!(e.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		conforms! = |schema, args| payload_conforms!("stride ${args}", "HOME='${e.home}' STRIDE_FORMAT=json STRIDE_WEATHER_BASE=http://127.0.0.1:9 '${ctx.bin}' ${args}", ".data", schema)
		scoring! = || strjq!(ectx, ["doctor"], ".data.areas[] | select(.area == \"SCORING\") | .summary + \"|\" + ([.items[] | select(.label == \"ratings\") | .evidence] | join(\",\"))")
		_ = gate_session!(e.db, 9871, "WeightTraining", ago!(2), 0, 0, 125)
		_ = gate_session!(e.db, 9872, "WeightTraining", ago!(4), 0, 0, 125)
		_ = gate_session!(e.db, 9873, "WeightTraining", ago!(6), 0, 0, 125)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		alone = scoring!()
		check!("doctor says unrated lifts score on heart rate alone when the athlete has rated none (${alone})", alone == "every session scored, mostly on estimates|strength sessions scored on heart rate alone, since you have rated none; 5 rated with heart rate would scale the rest by your ratings" and conforms!("doctor", "doctor"))?
		List.for_each!(
			int_seq(5),
			|k| {
				id = 9874 + k.to_i64_wrap()
				gate_session!(e.db, id, "WeightTraining", ago!(8 + k), 0, 0, 125)
				_ = stride!(ctx.bin, e.home, ["rate", I64.to_str(id), "6"])
				{}
			},
		)
		_ = stride!(ctx.bin, e.home, ["analyze"])
		scaled = scoring!()
		check!("...and that they are scaled by the athlete's ratings once five rated lifts with heart rate stand beside them (${scaled})", scaled == "every session scored, mostly on heart rate or your ratings|strength sessions scored from heart rate scaled by your other ratings")?
		_ = sh!("rm -rf '${e.home}'")
		Ok({})
	}
}
