# Offline checks of the seeded fixture and analyze: the load ladder, the analyze
# narration and automatic invalidation.

import core.Words
import E2eKit exposing [Ctx, check!, check_near!, lacks!, payload_conforms!, payload_violations!, seed_interval_stream!, seed_pace_hr_stream!, seed_power_hr_stream!, seed_power_stream!, seed_ride!, seed_sparse_power_hr_stream!, seed_windowed_hr_stream!, sfloat, sh!, sql!, str_to_i64, stride!, stride_human!, strjq!, validate_schema!]

E2eAnalyze :: [].{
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
		# no FTP), pass 2 rescores both rides once its best makes the pair. The
		# count is of distinct activities, the companion and the ride: 2
		check!("analyze computes 2 with the companion (it and the ride, each counted once though the companion is scored twice)", strjq!(ctx, ["analyze"], ".data.computed") == "2")?
		# the estimate reaches back 60 days like scoring and the plan, one day past
		# the inclusive 59-day window the raw best reads: a stronger ride exactly 60
		# days back lifts the estimate (300 x 0.95) while the displayed best stays
		# the window's 200, and the human line names the best the estimate stands
		# on. Removed and the load rebuilt before anything counts a 90-day window.
		#
		# Both windows count back from daily_load's last day, which analyze writes
		# from the binary's clock at the moment it runs, and ctx.today is a reading
		# of the same zone taken when the suite started: a local midnight between the
		# two puts the ride a day outside the estimate's window. So the ride is dated
		# from daily_load itself, again after the analyze that writes the day the
		# summary anchors on. Its 20-minute best does not depend on its date.
		edge_start = "(SELECT date(MAX(day), '-60 days') FROM daily_load) || 'T10:00:00Z'"
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,weighted_avg_watts,avg_watts) VALUES (1034,'edge of the window','Ride',${edge_start},1300,10000,20,300,300);")
		_ = seed_power_stream!(ctx.db, 1034, 1300, 300)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		_ = sql!(ctx.db, "UPDATE activities SET start_local = ${edge_start} WHERE id = 1034;")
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
		check!("analyze tsb_known is a boolean too", strjq!(ctx, ["analyze"], ".data.tsb_known | type") == "boolean")?
		check!("summary as_of is today", strjq!(ctx, ["summary"], ".data.as_of") == ctx.today)?
		# the stable machine id for the form band — one of the five enum values,
		# never prose, never coaching vocabulary
		check!("summary form_state is a stable band id", strjq!(ctx, ["summary"], ".data.form_state | IN(\"high_modeled_fatigue\",\"modeled_fatigue_building\",\"balanced\",\"fresh\",\"very_fresh\",\"fitness_falling\")") == "true")?
		# ── stimulus features: measurements only. Fixture 101 (power ride,
		# threshold-plus for an hour) has no heart rate, and neither has the
		# companion, so the FTP it is split against stands on bests no heart rate
		# judged: how hard it was is not known, and no day counts hard (ADR
		# 0025's update of 2026-12-26). The flags are typed booleans (the
		# "True"-string trap), and an unknown gap reads absent, never 0.
		check!("a power ride split against an FTP no heart rate judged makes no hard day", strjq!(ctx, ["summary"], ".data.hard_days | (.d28 == 0) and (.d14 == 0)") == "true")?
		check!("spacing flags are typed booleans", strjq!(ctx, ["summary"], ".data.hard_days | ((.spacing_known | type) == \"boolean\") and ((.days_since_known | type) == \"boolean\")") == "true")?
		check!("days-since-hard is unknown, never 0, while no session is known hard", strjq!(ctx, ["summary"], ".data.hard_days | .days_since_known == false and .days_since_last == 0") == "true")?
		# With the split's threshold judged, as a strap on one hard ride would
		# make it, 101 is hard by its power: the counts are live, d14 <= d28, and
		# days-since-hard is known, before the source is put back
		_ = sql!(ctx.db, "UPDATE activity_metrics SET split_source_used = 'derived' WHERE activity_id IN (101, 1031);")
		check!("hard-session counts are live and d14 <= d28", strjq!(ctx, ["summary"], ".data.hard_days | (.d28 >= 1) and (.d14 <= .d28) and (.unjudged_d28 == 0)") == "true")?
		check!("days-since-hard is known with a hard fixture", strjq!(ctx, ["summary"], ".data.hard_days | .days_since_known == true and .days_since_last >= 0") == "true")?
		_ = sql!(ctx.db, "UPDATE activity_metrics SET split_source_used = 'unjudged' WHERE activity_id IN (101, 1031);")
		check!("...and with it unjudged again, summary counts the sessions whose hardness is not known", strjq!(ctx, ["summary"], ".data.hard_days | (.unjudged_d28 >= 1) and (.unjudged_d14 <= .unjudged_d28)") == "true")?
		check!("load windows carry raw deltas (identity, not judgment)", strjq!(ctx, ["summary"], ".data.load_windows | (.delta_7d == .d7 - .prior_d7) and (.delta_28d == .d28 - .prior_d28) and (.d90 >= .d28)") == "true")?
		check!("sports rows carry last_date", strjq!(ctx, ["summary"], "[.data.sports_28d[] | .last_date | length == 10] | all") == "true")?
		# the flag decodes the stored NULL: with no power anywhere in the prior 60d
		# window the fixture must read known=false AND value 0 — a genuinely
		# falsifiable pair, not a tautology of the implementation
		check!("ftp trajectory prior window is flagged honestly", strjq!(ctx, ["summary"], ".data.ftp | ((.prior_60d_known | type) == \"boolean\") and (.prior_60d_known == false) and (.prior_60d_best_20min_w == 0)") == "true")?
		# ── load coverage: TSS-weighted confidence tiers on the aggregates.
		# The invariant is EXACT-100 (largest-remainder rounding, pure-pinned in
		# Scoring); the fixture mixes power_stream and HR/RPE-scored rows so both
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
		check!("...and stops printing km, so the two systems are not mixed in one screen", lacks!(units_human, " km "))?
		units_bad = stride!(ctx.bin, ctx.home, ["config", "set", "units", "imperail"])
		check!("a misspelled system is refused rather than stored to silently render metric", Str.contains(units_bad, "takes metric or imperial"))?
		units_unset_msg = sh!("HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' config unset units 2>&1")
		check!("unsetting names what actually changes — rendering, not a command that starts refusing", Str.contains(units_unset_msg, "screens read in the units your logged lifting weights were entered in"))?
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
		# period_threshold_sql never sees the row. Its best 20 minutes hold 600 s above zone 3, a
		# hard session, and its 5- and 10-minute bests hold their whole windows above zone 4,
		# all-out efforts, which is what lets each rung into the fit (Curves.gated_fit).
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed,best_20min_z4_s,best_300s_speed_z5_s,best_600s_speed_z5_s,best_300s_speed_wall_s,best_600s_speed_wall_s) VALUES (9003,40.0,190.0,1800,1,4.6667,4.1667,4.0,600,300,600,300,600);")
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
		# `doctor` publishes `units` itself, the setting in force, so its leg compares
		# the payload without that one key; every other key of it must hold still.
		units_sweep = Str.trim(sh!("units_free() { if [ \"$c\" = doctor ]; then jq -c 'del(.data.units)'; else cat; fi; }; h='${ctx.home}'; aid=$(sqlite3 '${ctx.db}' 'SELECT id FROM activities ORDER BY start_local DESC LIMIT 1'); n=0; d=0; ok=0; blind=; for c in 'summary' 'stats' 'plan' 'activities' 'week' 'season' 'reps' 'progress' 'doctor' 'zones' 'load' 'top distance' '${pc_cmd}' \"activity $aid\"; do HOME=\"$h\" '${ctx.bin}' config set units metric >/dev/null 2>&1; raw=$(HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' $c 2>/dev/null); a=$(printf '%s' \"$raw\" | units_free | md5); case \"$raw\" in *'\"data\"'*) ok=$((ok+1));; *) blind=\"$blind$c \";; esac; HOME=\"$h\" '${ctx.bin}' config set units imperial >/dev/null 2>&1; rawb=$(HOME=\"$h\" STRIDE_FORMAT=json '${ctx.bin}' $c 2>/dev/null); b=$(printf '%s' \"$rawb\" | units_free | md5); n=$((n+1)); [ \"$a\" != \"$b\" ] && d=$((d+1)); done; HOME=\"$h\" '${ctx.bin}' config unset units >/dev/null 2>&1; echo \"swept=$n ok=$ok blind=$(echo $blind) differ=$d\""))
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
		# that the screen was never rendered anywhere in e2e, only in RenderFitness expects.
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
		# rule predicate instead of sharing it. The RenderActivity expects pin that form, and `roc test`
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
		# pinned by RenderFitness expects (metric, imperial and rowing arms) instead — and so is D′,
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
		check!("...and every site that names a unit converts the number beside it, checked in source", units_static == "examined=18 formatted=12 unconverted=0")?
		# The window's own half of the same rule. `src/cli/*.roc` above is non-recursive
		# on purpose, so src/viz never enters that sweep; since the window converts
		# (career card, pace spine, day-detail line, the map's route card) it needs
		# its own pins. Two counters: `sites` is the exact count of lines calling a
		# core.Units conversion, the pace label helper or core's pace basis - a
		# deleted call while the number beside it survives drops the count and fails
		# loud - and `literals` is zero lines carrying a hardcoded metric unit string.
		# Comment lines are skipped, and so is every expect with its body: the expect
		# line, the lines under it indented deeper, and a block's closing brace at
		# the expect's own indent.
		viz_units_static = Str.trim(sh!("awk 'FNR==1{skip=-1} {match($0,/^[ \\t]*/); ind=RLENGTH; t=substr($0,ind+1); if (skip>=0) {if (t==\"\" || ind>skip || (ind==skip && t==\"}\")) next; skip=-1}; if (t ~ /^#/) next; if (t ~ /^expect/) {skip=ind; next}; if (index(t,\"Units.dist_value(\") || index(t,\"Units.dist_unit(\") || index(t,\"Units.pace_from_speed(\") || index(t,\"Units.pace_per_dist(\") || index(t,\"Units.sport_pace(\") || index(t,\"pace_label_for(\") || index(t,\"Units.pace_basis\")) s++; if (index(t,\"km\\\"\") || index(t,\"\\\" km\") || index(t,\"/km\")) l++} END {print \"sites=\" s+0 \" literals=\" l+0}' src/viz/*.roc"))
		check!("the window names distance and pace units through core.Units, never a literal", viz_units_static == "sites=23 literals=0")?
		# the fixture's rides carry no heart rate, so the FTP they score against is
		# unjudged and their load medium; read as judged, the same load is high
		soft_cov = strjq!(ctx, ["summary"], ".data.last_28d.load_coverage | .high_pct")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET ftp_source_used = 'e2e_judged' WHERE ftp_source_used = 'unjudged';")
		judged_cov = strjq!(ctx, ["summary"], ".data.last_28d.load_coverage | (.high_pct > ${soft_cov}) and (.medium_pct > 0)")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET ftp_source_used = 'unjudged' WHERE ftp_source_used = 'e2e_judged';")
		check!("coverage tiers discriminate: load on a judged FTP is high, on an unjudged one medium (${soft_cov})", judged_cov == "true")?
		check!("form coverage carries the 90d window", strjq!(ctx, ["summary"], ".data.form_coverage_90d | (.high_pct + .medium_pct + .low_pct == 100) and ((.known | type) == \"boolean\")") == "true")?
		# with fixtures loaded TSB is known, so the enum arm is required here; the
		# ""-unknown arm is pinned separately on the pre-fixture empty db
		check!("analyze form_state is a stable band id once scored", strjq!(ctx, ["analyze"], ".data.form_state | IN(\"high_modeled_fatigue\",\"modeled_fatigue_building\",\"balanced\",\"fresh\",\"very_fresh\",\"fitness_falling\")") == "true")?
		# ── missing-vs-zero: the flags distinguish what the magnitudes cannot.
		# Activity 101 has a REAL power stream -> power_known true with np_w > 0;
		# activity 102 is HR-only -> power_known false AND np_w 0 (absence, not zero
		# watts); both flags are proper JSON booleans, never "True" strings.
		check!("power ride: power_known true", strjq!(ctx, ["activity", "101"], ".data.power_known") == "true")?
		check!("hr row: power absent is flagged, not zero-faked", strjq!(ctx, ["activity", "102"], "(.data.power_known == false) and (.data.np_w == 0)") == "true")?
		check!("hr row: hr_known true", strjq!(ctx, ["activity", "102"], ".data.hr_known") == "true")?
		check!("the flags are typed booleans", strjq!(ctx, ["activity", "101"], "(.data.power_known | type) == \"boolean\" and (.data.hr_known | type) == \"boolean\"") == "true")?
		# SQLite from 3.55 hands a subquery's JSON on as text, so an aggregate
		# nested in another JSON call is wrapped in json(); without it the array
		# is stored as a string and reads as no samples.
		bare_json = Str.trim(sh!("grep -hE 'json_(object|set|array)[(].*, [(]SELECT json_(group_array|object)' tests/*.roc | wc -l | tr -d ' '"))
		check!("every JSON aggregate the tests nest in a JSON call goes through json()", bare_json == "0")?
		# cadence, read when asked from the stored stream: a ride whose
		# streams hold none says so and gives no 0, a row whose streams
		# stride does not hold has no line at all, and a ride with cadence
		# reads its mean over the seconds that turn, each sample held: ten
		# minutes coasting at 0, twenty at 84 and thirty at 96 read 91.2
		check!("a ride whose stored streams hold no cadence says so and gives no 0", strjq!(ctx, ["activity", "101"], ".data.cadence | .known == false and .reason_code == \"no_cadence_stored\" and .per_min == 0") == "true")?
		check!("...and a row whose streams stride does not hold prints no stroke-rate line", strjq!(ctx, ["activity", "102"], ".data.cadence.reason_code") == "no_streams" and !(Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "102"]), "stroke rate")))?
		_ = sql!(ctx.db, "UPDATE streams SET raw_json = json_set(raw_json, '$.cadence', json_object('data', json((SELECT json_group_array(CASE WHEN CAST(j.key AS INTEGER) < 600 THEN 0 WHEN CAST(j.key AS INTEGER) < 1800 THEN 84 ELSE 96 END) FROM json_each(streams.raw_json, '$.time.data') AS j)))) WHERE activity_id = 101;")
		check!("a ride's cadence is its mean over the seconds that turn, coasting left out", strjq!(ctx, ["activity", "101"], ".data.cadence | .known and .unit_code == \"rpm\" and .per_min > 91.19 and .per_min < 91.21") == "true")?
		check!("...and the human screen prints it on its own line", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "101"]), "\ncadence 91 rpm while pedalling\n"))?
		_ = sql!(ctx.db, "UPDATE streams SET raw_json = json_remove(raw_json, '$.cadence') WHERE activity_id = 101;")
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
		check!("top rows carry the trio", strjq!(ctx, ["top", "load", "3"], "[.data[] | has(\"power_known\") and has(\"intensity_known\") and has(\"hr_known\")] | all") == "true")?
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
		check!("top hr excludes an impossible reading", lacks!(top_ids, "481"))?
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
		check!("...and a metric without a bound says nothing", lacks!(stride_human!(ctx.bin, ctx.home, ["top", "load", "5"]), "of this ranking's"))?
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
		check!("...and does NOT when the limit stops above it, which is what limit-scoping means", lacks!(stride_human!(ctx.bin, ctx.home, ["top", "hr", "2", "rowing"]), "of this ranking's"))?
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
		check!("the exclusion COUNT is ordered numerically too, which the table check cannot see", lacks!(stride_human!(ctx.bin, ctx.home, ["top", "hr", "2", "rowing"]), "of this ranking's"))?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (487,488); DELETE FROM activities WHERE id IN (487,488);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		# ...and the empty-result hint's new third explanation, which had no coverage at all: the
		# existing hint check uses `top power`, a metric with no bound, so it can never reach it.
		# It needs a sport whose every reading is out of band, and the fixture's two sports (Ride,
		# Rowing) both hold plausible rows, so this inserts a sport of its own.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr) VALUES (486,'All Bad Hike','Hike','2025-11-23T08:00:00Z',3600,15);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("an all-implausible sport says so, rather than denying the data exists", Str.contains(stride_human!(ctx.bin, ctx.home, ["top", "hr", "5", "hike"]), "every reading is implausible"))?
		check!("...instead of the old line claiming the sport has no heart rate data at all", lacks!(stride_human!(ctx.bin, ctx.home, ["top", "hr", "5", "hike"]), "none with heart rate (hr) data"))?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,avg_hr,relative_effort) VALUES (471,'HR Rung Impossible','Elliptical','2025-10-01T08:00:00Z',2769,250,33),(472,'HR Rung Plausible','Elliptical','2025-10-08T08:00:00Z',2769,139.2,33);")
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
		check!("the note stays silent when both values render the same", lacks!(stride_human!(ctx.bin, ctx.home, ["activity", "616"]), "(recorded"))?
		check!("...and a session that recorded nothing is not given a recorded ZERO", lacks!(stride_human!(ctx.bin, ctx.home, ["activity", "617"]), "(recorded"))?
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
		check!("power-curve has real points bare", strjq!(ctx, ["power-curve"], ".data.points | length > 0") == "true")?
		check!("a family word still reaches the curve's watts", strjq!(ctx, ["power-curve", "90", "bike"], "[.data.points[].watts] | max > 0") == "true")?
		unknown_top = stride_human!(ctx.bin, ctx.home, ["top", "distance", "10", "kayak"])
		check!("unknown sport names the sports that exist", Str.contains(unknown_top, "sports in your data") and Str.contains(unknown_top, "GravelRide"))?
		check!("activities honors the family too", strjq!(ctx, ["activities", "10", "bike"], "[.data[].sport] | unique | length >= 2") == "true")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 310;")

		# ── power population invariant: FTP derives from the sport FAMILY. A
		# GravelRide with no gravel power history inherits the family's 20-min best
		# (activity 101's 200W stream -> FTP 190) instead of scoring against an
		# empty window — the curve and the FTP it explains read the same population.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (320,'gravel loop','GravelRide','${ctx.d2}T15:00:00Z',3600,25000,180,180,1);")
		# SQLite computed the family from sport_type, with no trigger on the
		# table — the query population is the indexed COLUMN (sargable), never a
		# CASE at query time
		check!("an inserted activity reads its canonical family with no trigger on the table", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') || '/' || (SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND tbl_name = 'activities') FROM activities WHERE id=320;")) == "Ride/0")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("a family sport inherits the family FTP", Str.trim(sql!(ctx.db, "SELECT CAST(ftp_used AS INTEGER) FROM activity_metrics WHERE activity_id=320;")) == "190")?
		# ...and an out-of-family sport still derives from nothing but itself — the
		# guard against OVER-collapsing, which pins that the family rule widens no
		# population it shouldn't
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (321,'ski erg','Ski','${ctx.d2}T16:00:00Z',1800,0,150,150,1);")
		check!("non-family sport passes through as its own family", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') FROM activities WHERE id=321;")) == "Ski")?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("an out-of-family sport keeps its own empty window", Str.trim(sql!(ctx.db, "SELECT CAST(COALESCE(ftp_used,0) AS INTEGER) FROM activity_metrics WHERE activity_id=321;")) == "0")?
		# a sport_type EDIT moves the family with it
		_ = sql!(ctx.db, "UPDATE activities SET sport_type='TrailRun' WHERE id=321;")
		check!("a sport_type edit re-canonicalizes the family", Str.trim(sql!(ctx.db, "SELECT COALESCE(sport_family,'?') FROM activities WHERE id=321;")) == "Run")?
		_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id IN (320,321); DELETE FROM activity_metrics WHERE activity_id IN (320,321); DELETE FROM activities WHERE id IN (320,321);")

		# ── skill contract drift guard: the coach skill is a CLIENT of the
		# CLI contract, so it must never instruct a command the CLI refuses, such as
		# `config set ftp_ride`. Retired interfaces must never reappear in the
		# shipped skill.
		# The skill is a core SKILL.md and the reference files it links, so the
		# checks below read them as one text: a rule moved between files is still
		# the skill's. Every run of whitespace reads as one space, so a phrase the
		# checks look for is found, or banned, however the Markdown is wrapped.
		skill_text = sh!("cat skills/stride/SKILL.md skills/stride/references/*.md | tr -s '[:space:]' ' '")
		core_text = sh!("cat skills/stride/SKILL.md | tr -s '[:space:]' ' '")
		# sh! swallows errors into "" — assert readability FIRST so a moved/renamed
		# skill file fails loudly here instead of green-lighting the negative checks
		check!("skill file is readable", !(Str.is_empty(skill_text)) and !(Str.is_empty(core_text)))?
		# Antigravity inlines a SKILL.md body only up to 24,000 bytes and its plugin
		# validation warns past it; the core is held under that whole, frontmatter
		# included.
		core_bytes = str_to_i64(Str.trim(sh!("wc -c < skills/stride/SKILL.md")))
		check!("the skill's core stays under 24,000 bytes (${I64.to_str(core_bytes)})", core_bytes > 0 and core_bytes < 24000)?
		# An agent reads a reference only through the core's link to it, so a
		# reference file the core never links is unreachable. An absent references
		# folder leaves its glob literal, which is reported as unlinked.
		unlinked = Str.trim(sh!("cd skills/stride && for f in references/*.md; do grep -F \"]($f)\" SKILL.md > /dev/null || echo \"$f\"; done"))
		check!("every reference file is linked from the skill's core (unlinked: ${unlinked})", Str.is_empty(unlinked))?
		check!("skill never sets FTP via config", lacks!(skill_text, "config set ftp"))?
		# banning exact spellings misses re-worded drift ("config vs
		# estimated" carried the same dead flags without any banned string) — ban the
		# SEMANTIC phrase too, and pin the real key names positively: a positive
		# assert catches wrong-key drift the denylist can never enumerate
		check!("skill carries no dead ftp.stale flag", lacks!(skill_text, "ftp.stale") and lacks!(skill_text, "detraining: true") and lacks!(skill_text, "config vs estimated"))?
		check!("skill names the real ftp keys", Str.contains(skill_text, "best_20min_w_60d") and Str.contains(skill_text, "estimated_ftp_w"))?
		check!("skill names the real pc/summary keys", Str.contains(skill_text, "dur_s") and !(Str.contains(skill_text, "duration_s")) and Str.contains(skill_text, "form_delta_known") and !(Str.contains(skill_text, "form_delta_7d_known")))?
		check!("skill documents the envelope", Str.contains(skill_text, "schema_version"))?
		# The platform version is a contributor's fact, so AGENTS.md states it and
		# the coach skill does not. It is derived from the engine's own platform URL,
		# never pinned here: a pinned string enforces whatever the doc said when the
		# pin was written, so a platform bump would pass while AGENTS.md kept naming
		# the old version. major.minor is the claim (a patch or rc suffix is not a
		# different line). Whitespace runs read as one space, as in the skill's text.
		agents_text = sh!("cat AGENTS.md | tr -s '[:space:]' ' '")
		check!("AGENTS.md is readable", !(Str.is_empty(agents_text)))?
		platform_mm = Str.trim(sh!("grep -o 'basic-cli/releases/download/[^/]*' src/cli/main.roc | head -1 |  cut -d/ -f4 | cut -d. -f1-2"))
		check!("the engine's platform version is readable at all", !(Str.is_empty(platform_mm)))?
		check!("AGENTS.md names the current platform", Str.contains(agents_text, "basic-cli ${platform_mm}"))?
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
		# and the Antigravity one, at the path Antigravity reads in a repository
		# that also ships other tools' plugins; the skills it loads are the same
		# canonical skills/ directory at the plugin root
		agy_plugin_version = Str.trim(sh!("jq -r '.version // empty' .antigravity-plugin/plugin.json"))
		check!("...and the Antigravity plugin manifest names it too", agy_plugin_version == rp_version)?
		check!("...which release-please writes, as it writes the other two", Str.trim(sh!("jq -r '[.packages[\".\"][\"extra-files\"][] | objects | .path] | sort | join(\",\")' release-please-config.json")) == ".antigravity-plugin/plugin.json,.claude-plugin/plugin.json,.codex-plugin/plugin.json")?
		# the four manifest descriptions (claude plugin, marketplace entry, codex
		# plugin, antigravity plugin) are marketing copy, not routing, but they
		# are the one ungated copy left, so equality is pinned in the shim-pin
		# spirit
		desc_a = Str.trim(sh!("jq -r '.description // empty' .claude-plugin/plugin.json"))
		desc_b = Str.trim(sh!("jq -r '.plugins[0].description // empty' .claude-plugin/marketplace.json"))
		desc_c = Str.trim(sh!("jq -r '.description // empty' .codex-plugin/plugin.json"))
		desc_d = Str.trim(sh!("jq -r '.description // empty' .antigravity-plugin/plugin.json"))
		check!("the four plugin-manifest descriptions are one string", !(Str.is_empty(desc_a)) and desc_a == desc_b and desc_a == desc_c and desc_a == desc_d)?
		# the in-checkout shim (.claude/skills) is RETIRED: the Claude plugin
		# resolves the canonical skills/ directory for every session, so the one
		# copy of the routing description is SKILL.md's own frontmatter. A shim
		# reappearing would resurrect the drift surface the plugin removed.
		check!("no repo-local Claude shim exists to drift", Str.is_empty(Str.trim(sh!("ls .claude/skills 2>/dev/null || true"))))?
		# the skill's core, which every session reads, must TELL the coach to pass
		# --json, and the skill must not teach the retired environment detection as a
		# way to get machine output
		check!("the skill's core instructs passing --json", Str.contains(core_text, "PASS `--json` ON EVERY QUERY"))?
		# the skill must not teach ANY environment sniffing as a way to get machine
		# output — STRIDE_FORMAT is a session default, the flag is the instruction.
		# Exact-phrase bans miss paraphrase; the tree has zero occurrences of the
		# retired name, so banning the name itself is both free and airtight. The
		# help text is a doc too, and is held to the same ban.
		help_text_out = stride_human!(ctx.bin, ctx.home, ["--help"])
		check!("help text teaches no environment detection", lacks!(help_text_out, "CLAUDECODE") and lacks!(help_text_out, "JSON for tools"))?
		check!("help text documents the flag", Str.contains(help_text_out, "--json"))?
		# analyze scores each session in TSS or session-RPE load, so the help names
		# what it computes load, not TSS
		check!("help text says analyze computes load, not TSS", Str.contains(help_text_out, "compute training metrics: load, zones, fitness,"))?
		# the help names each command in a new athlete's words: fitness, fatigue
		# and form rather than their acronyms, and no internal term at all
		check!("help text names fitness, fatigue and form in plain words", Str.contains(help_text_out, "projected fitness, fatigue and form on each event") and Str.contains(help_text_out, "fitness, fatigue and form on a date"))?
		# `viz tick` is a test seam outside the contract (ADR 0000 §9c): the
		# command table keeps it for the tests, the human help leaves it out
		check!("...and says what sync re-reads, and leaves the test seam viz tick out", Str.contains(help_text_out, "re-check the\n") and !(Str.contains(help_text_out, "viz tick")))?
		check!("...and uses no internal term, by the one list the window and the source guards share (${Str.join_with(Words.bare(help_text_out), ", ")})", List.is_empty(Words.bare(help_text_out)))?
		check!("skill teaches no environment detection", lacks!(skill_text, "CLAUDECODE") and lacks!(skill_text, "detected automatically"))?

		# ── the JSON contract as a tested artifact ────────────────────
		#
		# schemas/v4/*.json is the ONE source of truth for the machine interface;
		# tools/validate.jq checks a payload and prints one line per violation.
		# additionalKeys:false is the drift catcher: a payload that GAINS a field
		# without a schema update fails here. Every arm goes through
		# payload_violations!, which reads an empty or unreadable capture as a
		# violation naming its command, and stderr stays out of the pipe because
		# commands that NARRATE to stderr by design (ADR 0007) would corrupt the
		# JSON.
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
		check!("a refused fit still counts the bests it had", strjq!(ctx, ["power-curve"], ".data | (.cp == 0) and (.fit_points > 0)") == "true")?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts,avg_hr) VALUES (331,'earlier comparable','Ride',date('${ctx.d1}','-20 days')||'T06:00:00Z',1800,15000,200,200,1,150);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (332,'four reps','Ride',date('${ctx.d1}','-19 days')||'T06:00:00Z',1800,200,200,1);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (332,0,'work',0,300,200.0,'power'),(332,1,'work',400,300,200.0,'power'),(332,2,'work',800,300,200.0,'power'),(332,3,'work',1200,300,200.0,'power');")
		check!("a different rep COUNT is not comparable", strjq!(ctx, ["reps"], "[.data.sessions[].id] | index(332) == null") == "true")?
		# signal: watts and m/s must never share a column
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (333,'pace signal','Ride',date('${ctx.d1}','-18 days')||'T06:00:00Z',1800,200,200,1);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (333,0,'work',0,300,4.0,'pace'),(333,1,'work',400,300,4.0,'pace'),(333,2,'work',800,300,4.0,'pace');")
		check!("a different SIGNAL is not comparable", strjq!(ctx, ["reps"], "[.data.sessions[].id] | index(333) == null") == "true")?
		# hr span: HR on the MIDDLE rep only must read unknown, not a narrowed span
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (334,'middle hr','Ride',date('${ctx.d1}','-17 days')||'T06:00:00Z',1800,200,200,1);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (336,'ranking anchor','Ride','2099-06-01T06:00:00Z',3000,200,200,1),(340,'rank uniform 0','Ride','2099-01-02T06:00:00Z',3000,200,200,1),(341,'rank uniform 1','Ride','2099-01-03T06:00:00Z',3000,200,200,1),(342,'rank uniform 2','Ride','2099-01-04T06:00:00Z',3000,200,200,1),(343,'rank uniform 3','Ride','2099-01-05T06:00:00Z',3000,200,200,1),(344,'rank uniform 4','Ride','2099-01-06T06:00:00Z',3000,200,200,1),(345,'rank uniform 5','Ride','2099-01-07T06:00:00Z',3000,200,200,1),(346,'rank uniform 6','Ride','2099-01-08T06:00:00Z',3000,200,200,1),(347,'rank uniform 7','Ride','2099-01-09T06:00:00Z',3000,200,200,1),(348,'rank uniform 8','Ride','2099-01-10T06:00:00Z',3000,200,200,1),(349,'rank uniform 9','Ride','2099-02-02T06:00:00Z',3000,200,200,1),(360,'rank uneven 0','Ride','2099-05-20T06:00:00Z',3000,200,200,1),(361,'rank uneven 1','Ride','2099-05-21T06:00:00Z',3000,200,200,1),(362,'rank uneven 2','Ride','2099-05-22T06:00:00Z',3000,200,200,1),(363,'rank uneven 3','Ride','2099-05-23T06:00:00Z',3000,200,200,1),(364,'rank uneven 4','Ride','2099-05-24T06:00:00Z',3000,200,200,1),(365,'rank uneven 5','Ride','2099-05-25T06:00:00Z',3000,200,200,1);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (336,0,'work',0,700,260.0,'power'),(336,1,'work',900,800,255.0,'power'),(336,2,'work',1900,950,250.0,'power'),(340,0,'work',0,800,200.0,'power'),(340,1,'work',1000,800,200.0,'power'),(340,2,'work',2000,800,200.0,'power'),(341,0,'work',0,800,200.0,'power'),(341,1,'work',1000,800,200.0,'power'),(341,2,'work',2000,807,200.0,'power'),(342,0,'work',0,800,200.0,'power'),(342,1,'work',1000,800,200.0,'power'),(342,2,'work',2000,814,200.0,'power'),(343,0,'work',0,800,200.0,'power'),(343,1,'work',1000,800,200.0,'power'),(343,2,'work',2000,821,200.0,'power'),(344,0,'work',0,800,200.0,'power'),(344,1,'work',1000,800,200.0,'power'),(344,2,'work',2000,828,200.0,'power'),(345,0,'work',0,800,200.0,'power'),(345,1,'work',1000,800,200.0,'power'),(345,2,'work',2000,835,200.0,'power'),(346,0,'work',0,800,200.0,'power'),(346,1,'work',1000,800,200.0,'power'),(346,2,'work',2000,842,200.0,'power'),(347,0,'work',0,800,200.0,'power'),(347,1,'work',1000,800,200.0,'power'),(347,2,'work',2000,849,200.0,'power'),(348,0,'work',0,800,200.0,'power'),(348,1,'work',1000,800,200.0,'power'),(348,2,'work',2000,856,200.0,'power'),(349,0,'work',0,800,200.0,'power'),(349,1,'work',1000,800,200.0,'power'),(349,2,'work',2000,863,200.0,'power'),(360,0,'work',0,500,200.0,'power'),(360,1,'work',1200,800,200.0,'power'),(360,2,'work',2400,1100,200.0,'power'),(361,0,'work',0,500,200.0,'power'),(361,1,'work',1200,800,200.0,'power'),(361,2,'work',2400,1100,200.0,'power'),(362,0,'work',0,500,200.0,'power'),(362,1,'work',1200,800,200.0,'power'),(362,2,'work',2400,1100,200.0,'power'),(363,0,'work',0,500,200.0,'power'),(363,1,'work',1200,800,200.0,'power'),(363,2,'work',2400,1100,200.0,'power'),(364,0,'work',0,500,200.0,'power'),(364,1,'work',1200,800,200.0,'power'),(364,2,'work',2400,1100,200.0,'power'),(365,0,'work',0,500,200.0,'power'),(365,1,'work',1200,800,200.0,'power'),(365,2,'work',2400,1100,200.0,'power');")
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (370,'ratio worse spread better','Ride','2099-04-01T06:00:00Z',3000,200,200,1),(371,'ratio better spread worse','Ride','2099-04-02T06:00:00Z',3000,200,200,1);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (335,'irregular','Ride','2099-01-01T06:00:00Z',3000,200,200,1);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (335,0,'work',0,60,200.0,'power'),(335,1,'work',200,1800,200.0,'power'),(335,2,'work',2100,120,200.0,'power');")
		check!("an irregular session is refused as an anchor", Str.contains(stride!(ctx.bin, ctx.home, ["reps"]), "irregular_anchor"))?
		_ = sql!(ctx.db, "DELETE FROM activity_segments WHERE activity_id=335; DELETE FROM activities WHERE id=335;")
		# ...and the gate sits exactly where the constant says. Without a probe ON
		# THE BOUNDARY the literal in this effectful path can drift from the
		# constant a pure expect asserts, with the whole suite green. Reuses id 335
		# because that insert is proven to land above; a fresh id that silently does
		# not land would let the "accepted" assertion pass on `no_intervals_on_date`
		# instead.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,weighted_avg_watts,avg_watts,device_watts) VALUES (335,'gate probe','Ride','2099-01-01T06:00:00Z',3000,200,200,1);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,weighted_avg_watts,avg_watts,device_watts) VALUES (330,'short vo2','Ride','${ctx.d1}T05:00:00Z',1200,8000,240,240,1);")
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
		check!("top conforms", validate!("top load 20", "top") == "")?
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
		# the no-sport refusal returns a different-shaped payload (empty points,
		# cs 0), so it is validated beside the fitted one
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
		check!("power-curve durability holds a ride's post-500 kJ best beside its fresh one", dura!(["power-curve", "90", "bike"], "select(.threshold_kj == 500 and .dur_s == 300) | [.known, .fresh_w, .after_w, (.ratio * 1000 | round), .sessions >= 1]") == "[[true,9000,7200,800,true]]")?
		check!("...and a row's, from its own family", dura!(["power-curve", "90", "row"], "select(.threshold_kj == 500 and .dur_s == 300) | [.known, .fresh_w, .after_w, (.ratio * 1000 | round)]") == "[[true,5000,4500,900]]")?
		check!("...flagging a threshold no row reached, its after and ratio 0 rather than readings", dura!(["power-curve", "90", "row"], "select(.threshold_kj == 2000) | [.known, .after_w, .ratio, .sessions]") == "[[false,0,0,0],[false,0,0,0]]")?
		check!("...with every threshold at 300 s then 1200 s, in order", dura!(["power-curve", "90", "row"], "[.threshold_kj, .dur_s]") == "[[500,300],[500,1200],[1000,300],[1000,1200],[2000,300],[2000,1200]]")?
		check!("pace-curve durability holds a run's post-30-minute best beside its fresh one", dura!(["pace-curve", "90", "Run"], "select(.threshold_s == 1800 and .dur_s == 300) | [.known, .fresh_speed, .after_speed, (.ratio * 1000 | round), .sessions >= 1]") == "[[true,50,45,900,true]]")?
		check!("...and a swim's after 60 minutes, while 30 minutes stays flagged", dura!(["pace-curve", "90", "Swim"], "select(.dur_s == 300 and .threshold_s <= 3600) | [.threshold_s, .known, (.ratio * 1000 | round)]") == "[[1800,false,0],[3600,true,800]]")?
		check!("...and refuses with the fit when no sport is named", dura!(["pace-curve", "90"], ".") == "[]")?
		check!("power-curve conforms with durability rows known", validate!("power-curve 90 row", "power_curve") == "")?
		check!("pace-curve conforms with durability rows known", validate!("pace-curve 90 Swim", "pace_curve") == "")?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (9041, 9042, 9043, 9044); DELETE FROM activities WHERE id IN (9041, 9042, 9043, 9044);")
		check!("compare conforms", validate!("compare 7d", "compare") == "")?
		check!("progress conforms", validate!("progress", "progress") == "")?
		# `week` is the CURRENT Mon-Sun window, and the fixture's sessions are dated
		# relative to today — d1/d2 can both land in the PREVIOUS week, leaving the
		# payload empty and the item schema (15 required keys, one of them the status enum)
		# evaluated against nothing. Seed a session dated TODAY and assert the array
		# is non-empty before trusting the validation.
		wk_sess = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "endurance", "week schema probe", "r"], ".data.id"))
		check!("the week payload has rows to validate", strjq!(ctx, ["week"], ".data | length > 0") == "true")?
		check!("week conforms (with rows)", validate!("week", "week") == "")?
		check!("week all conforms (with rows)", validate!("week all", "week") == "")?
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE id = ${wk_sess};")
		check!("version conforms", validate!("--version", "version") == "")?
		# the action payloads the coach consumes — plan add's id is parsed back out,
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
		act_sess = Str.trim(strjq!(ctx, ["plan", "add", "2099-11-11", "endurance", "schema action probe", "r"], ".data.id"))
		check!("plan add conforms", validate!("plan add 2099-11-12 endurance d r", "plan_add") == "")?
		check!("skip conforms", validate!("skip ${act_sess} \"probe reason\"", "skip") == "")?
		# `complete`, both forms. `just schema-check` and the conformance loop select
		# `mutates == false`, so a form that writes is validated only by an explicit arm,
		# and tools/payload-arms.sh fails when one has none. Each FORM is validated
		# separately: a field made REQUIRED on one arm (`replaced_activity` on the
		# two-argument form) can leave a sibling arm out of its own contract, and a
		# misnamed field on one arm (`skip`'s substitute form) passes while only the
		# bare arm is exercised.
		rest_sess = Str.trim(strjq!(ctx, ["plan", "add", "2099-11-13", "rest", "schema rest probe", "r"], ".data.id"))
		check!("complete (rest form) conforms", validate!("complete ${rest_sess}", "complete") == "")?
		done_sess = Str.trim(strjq!(ctx, ["plan", "add", "2099-11-14", "endurance", "schema complete probe", "r"], ".data.id"))
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9240,'schema complete probe','Ride','2099-11-14T09:00:00Z',3600,21000),(9241,'schema substitute probe','Ride','2099-11-15T09:00:00Z',3600,21000);")
		check!("complete (activity form) conforms", validate!("complete ${done_sess} 9240", "complete") == "")?
		sub_sess = Str.trim(strjq!(ctx, ["plan", "add", "2099-11-15", "endurance", "schema substitute probe", "r"], ".data.id"))
		check!("skip (substitute form) conforms", validate!("skip ${sub_sess} \"did something else\" 9241", "skip") == "")?
		# ...and the two arms the four lines above do not reach: `skip`'s substitute
		# arm and its release arm. These are the only checks of `kept_substitute`
		# and `released_substitute_of` against skip.json.
		check!("skip (kept-substitute form) conforms", validate!("skip ${sub_sess} \"reworded, link kept\"", "skip") == "")?
		check!("skip (release form) conforms", validate!("skip ${sub_sess} \"changed my mind\" none", "skip") == "")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (9240, 9241);")
		_ = sql!(ctx.db, "DELETE FROM planned_sessions WHERE target_date LIKE '2099-11-%';")
		# An empty or unreadable capture is a violation naming its command, never
		# conformance: jq prints nothing over an empty input, the same as over a
		# payload that conforms. Each case below is a command emptied on purpose.
		emptied = payload_violations!("stride summary, emptied on purpose", "true", ".data", "summary")
		check!("a payload emptied on purpose fails, naming its command (${emptied})", emptied == "stride summary, emptied on purpose: printed nothing, so no payload was validated against summary.json")?
		garbled = payload_violations!("stride summary, garbled on purpose", "echo not-json", ".data", "summary")
		check!("...and so does one that is not JSON (${garbled})", Str.starts_with(garbled, "stride summary, garbled on purpose: printed no JSON"))?
		# ...and validate.jq refuses an empty input on its own, so a caller that
		# skips the helper cannot read silence as conformance either; run without
		# -n it reports every payload missing, so such a caller cannot pass at all
		check!("...and validate.jq itself reports an empty input as no payload", Str.contains(sh!("printf '' | jq -n -r --slurpfile schema schemas/v4/summary.json -f tools/validate.jq 2>&1"), "summary: no payload to validate"))?
		check!("...and a caller that runs it without -n fails on a payload that conforms", Str.contains(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' summary | jq '.data' | jq -r --slurpfile schema schemas/v4/summary.json -f tools/validate.jq 2>&1"), "summary: no payload to validate"))?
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
		check!("an error envelope conforms, code included", payload_conforms!("stride activity 99999999", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 99999999 2>&1", ".", "envelope"))?
		# The enum is hand-maintained beside every emit site, so it drifts both ways:
		# a code the source no longer emits, or one it emits that the contract omits.
		# Set equality in BOTH directions, because a count check passes when one code
		# is swapped for another. The scan joins lines because err_out! calls wrap,
		# and takes `[[:space:]]*` after the paren because a wrapped call puts the
		# formatter's tabs before the code.
		code_diff = Str.trim(sh!("cat src/cli/*.roc | tr '\\n' ' ' | grep -oE '(err_out!|emit_err!)\\([[:space:]]*\"[a-z_]+\"' | grep -oE '\"[a-z_]+\"' | tr -d '\"' | sort -u > /tmp/stride_src_codes.$$; jq -r '.properties.error.properties.code.enum[]' schemas/v4/envelope.json | sort > /tmp/stride_enum_codes.$$; diff /tmp/stride_src_codes.$$ /tmp/stride_enum_codes.$$; rm -f /tmp/stride_src_codes.$$ /tmp/stride_enum_codes.$$"))
		check!("every error code the source emits is in the contract, and vice versa", code_diff == "")?
		# ── every form's payload is validated (§9c). The command table names each
		# form and its schema; tools/payload-arms.sh reads it beside every module of
		# the e2e source and prints each form that neither the conformance loop in
		# E2eAgent.roc nor an explicit arm validates. The loop skips are the four
		# forms that loop names as having no payload on its fixture.
		arms_help = Str.trim(sh!("mktemp"))
		_ = sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' --help > '${arms_help}' 2>/dev/null")
		loop_skips = "viz,tte,tte pace,reps"
		unarmed = Str.trim(sh!("sh tools/payload-arms.sh '${arms_help}' '${loop_skips}' 2>&1 | tr '\\n' ',' | sed 's/,$//'"))
		check!("every form in the command table has its payload validated (unvalidated: ${unarmed})", unarmed == "")?
		# ...and the scan can speak: both kinds of coverage count above zero, an arm
		# for a form that shares its schema with another is found as that form's, and
		# a form the table gains with no arm is named.
		arm_counts = Str.trim(sh!("sh tools/payload-arms.sh --counts '${arms_help}' '${loop_skips}' 2>&1"))
		check!("the scan counts forms, loop-validated forms and armed forms, none zero (${arm_counts})", Str.trim(sh!("printf '%s' '${arm_counts}' | awk '{ ok = (NF == 3); for (i = 1; i <= NF; i++) { split($i, a, \"=\"); if (a[2] + 0 == 0) ok = 0 } print ok }'")) == "1")?
		check!("...it finds the complete latest arm as that form's, not complete's", Str.contains(sh!("sh tools/payload-arms.sh --arms '${arms_help}' '${loop_skips}'"), "complete latest\n"))?
		ghost = Str.trim(sh!("f=$(mktemp); jq '.data.commands += [{\"name\": \"ghost form\", \"schema\": \"ghost.json\", \"mutates\": true, \"network\": false, \"interactive\": false, \"args\": [], \"error_codes\": []}]' '${arms_help}' > \"$f\"; sh tools/payload-arms.sh \"$f\" '${loop_skips}'; rm -f \"$f\""))
		check!("...and it names a form the table gains with no arm (${ghost})", ghost == "ghost form")?
		_ = sh!("rm -f '${arms_help}'")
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
		ncontract = Str.trim(sh!("jq -r '.properties.error.properties.code.enum | length' schemas/v4/envelope.json 2>/dev/null"))
		check!("the contract error-code set is non-empty (got ${ncontract})", ncontract != "" and ncontract != "0")?
		# DECLARED -> CONTRACT. A typo, or a code deleted from the envelope but left declared.
		notin = Str.trim(sh!("jq -r --slurpfile d '${decl_f}' '.properties.error.properties.code.enum as $c | $d[0] | map(select(. as $x | ($c | index($x)) == null)) | join(\" \")' schemas/v4/envelope.json 2>&1"))
		check!("every declared error code exists in the envelope contract (stray: ${notin})", notin == "")?
		# CONTRACT -> DECLARED, which is the direction that matters. A code added to the
		# envelope and attributed to nothing is how a hand-maintained list rots; it fails here
		# instead of sitting undiscovered. `unknown_command` is the one exemption and it is a
		# real one — it is what you get when there IS no form, so naming a form would be false.
		unattr = Str.trim(sh!("jq -r --slurpfile d '${decl_f}' '.properties.error.properties.code.enum | unique | map(select(. as $x | ($d[0] | index($x)) == null)) | map(select(. != \"unknown_command\")) | join(\" \")' schemas/v4/envelope.json 2>&1"))
		check!("every contract error code is attributed to a form or to universal (unattributed: ${unattr})", unattr == "")?
		_ = sh!("rm -f '${decl_f}'")
		check!("...and an unknown code would be caught", Str.contains(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 99999999 2>&1 | jq '.error.code = \"not_a_real_code\"' 2>&1 | jq -n -r --slurpfile schema schemas/v4/envelope.json -f tools/validate.jq 2>&1"), "not in enum"))?
		check!("the envelope itself conforms", payload_conforms!("stride summary", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>&1", ".", "envelope"))?
		# the summary EMBEDDED in the plan bundle is the same shape as the standalone
		# one — asserted, not assumed (plan.json types it loosely because the
		# validator has no $ref)
		check!("plan's embedded summary conforms to the summary schema", payload_conforms!("stride plan", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' plan 2>&1", ".data.summary", "summary"))?
		# ...and the plan ARRAYS need rows, or their item schemas (5 and 9 required
		# keys, plus the status enum) pass on empty arrays exactly like segments did
		sch_done = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d1}", "endurance", "schema probe done", "r"], ".data.id"))
		_ = stride!(ctx.bin, ctx.home, ["complete", sch_done, "101"])
		sch_open = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.d2}", "threshold", "schema probe open", "r"], ".data.id"))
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
		check!("...with no config error to report", Str.trim(strjq!(ctx, ["doctor"], ".data.config_error | tojson")) == "\"\"")?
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
		check!("...and that comparison is against a real date, not null == null", lacks!(Str.trim(strjq!(ctx, ["summary"], ".data.as_of")), "null"))?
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
		# RenderPlan.freshness_note is called ONLY from the human path, so the pure expects prove
		# the formatting and nothing proves the wiring. The block already sits on non-zero
		# state, so this costs one line and pins the separator, the arm order and the call
		# itself end to end. The streams arm names a sync only with a Strava account
		# connected, so a refresh token stands for one here, and without it the line
		# keeps the metrics arm alone.
		_ = sql!(ctx.db, "UPDATE activity_metrics SET metrics_rev = 0;")
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('strava_refresh_token', 'e2e-refresh');")
		check!("the human line carries both arms, in order, with the separator", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' plan 2>/dev/null"), "DATA: 4 awaiting metrics (stride analyze) · 1 awaiting streams (stride sync)"))?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'strava_refresh_token';")
		check!("...and with no account connected, the metrics arm alone, naming no sync", Str.contains(sh!("HOME='${ctx.home}' '${ctx.bin}' plan 2>/dev/null"), "DATA: 4 awaiting metrics (stride analyze)\n"))?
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
		wide = Str.trim(sh!("for c in season activities plan week 'week all' compare progress load stats zones 'power-curve' 'pace-curve 90 Run' 'top load'; do HOME='${ctx.home}' '${ctx.bin}' $c 2>/dev/null; done | grep -E '[│╭├╰]' | while IFS= read -r l; do printf '%s' \"$l\" | LC_ALL=en_US.UTF-8 wc -m; done | tr -d ' ' | awk '$1 > 100' | sort -rn | head -1"))
		check!("no human table exceeds the 100-column budget", wide == "")?
		# ...and that leg is LIVE. A screen that renders no table trivially fits the budget, so
		# without this the entry above would pass on an empty refusal exactly as it would on a
		# correct table. Counts the box-drawing rows the screen's tables emit: the speed table's
		# head and its three rungs, and the race distances' head and its five distances.
		pc_rows = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' pace-curve 90 Run 2>/dev/null | grep -c '│' || true"))
		check!("...and the swept pace-curve DRAWS a table, else the width bound proves nothing (${pc_rows} rows)", pc_rows == "10")?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9005; DELETE FROM activities WHERE id = 9005;")
		# ...and again with a cell that has NO break opportunity, which is what
		# gives the sweep above teeth: on the fixture every table sits inside the
		# budget, so it passes even on a binary whose squeeze does not work.
		# The lever is a user-supplied token — `plan add`'s detail is free text, so
		# a hyphenated no-space phrase is one unbreakable word in the widest column.
		# Inflating daily_load does NOT work: season's block cell is a fixed-width
		# date span, so load widens only the numeric columns. A FAR-FUTURE date
		# through `week all`, not ctx.d1 through bare `week`: adding on an existing
		# date REVISES it in place, and bare `week` renders only the current Mon-Sun
		# window, so a date three days back can land in the previous week and never
		# appear. The row is deleted again — planned_sessions ids are positional in
		# this suite.
		_ = stride!(ctx.bin, ctx.home, ["plan", "add", "2099-06-15", "endurance", "Z2-endurance-90min-outdoor-conversational-no-chasing-wheels-keep-it-truly-easy", "unbreakable-detail-probe"])
		wide_tok = Str.trim(sh!("HOME='${ctx.home}' '${ctx.bin}' week all 2>/dev/null | grep -E '[│╭├╰]' | while IFS= read -r l; do printf '%s' \"$l\" | LC_ALL=en_US.UTF-8 wc -m; done | tr -d ' ' | awk '$1 > 100' | sort -rn | head -1"))
		# The probe must have been INSERTED, asserted before the width is judged.
		# `wide_tok == ""` is satisfied by absence, so if `plan add` ever stops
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
		# The ride's FTP stands on bests no heart rate judged, which holds its
		# split unknown, so the mutation also names the FTP derived from judged
		# bests, and the restore puts its source back.
		_ = sql!(ctx.db, "CREATE TABLE pi_bak AS SELECT activity_id, pi_easy_s, pi_moderate_s, pi_hard_s, split_source_used FROM activity_metrics WHERE activity_id = 101;")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET pi_easy_s = 3600, pi_moderate_s = 600, pi_hard_s = 0, split_source_used = 'derived' WHERE activity_id = 101;")
		check!("easy time is reported as easy, not transposed onto hard", strjq!(ctx, ["season"], "[.data.blocks[] | select(.polarization_known and .easy_pct > .hard_pct)] | length > 0") == "true")?
		# restore ALL FOUR, or every check below this one runs on mutated state
		_ = sql!(ctx.db, "UPDATE activity_metrics SET pi_easy_s = (SELECT pi_easy_s FROM pi_bak), pi_moderate_s = (SELECT pi_moderate_s FROM pi_bak), pi_hard_s = (SELECT pi_hard_s FROM pi_bak), split_source_used = (SELECT split_source_used FROM pi_bak) WHERE activity_id = 101; DROP TABLE pi_bak;")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (921,'unscored probe','Ride','2010-01-05T06:00:00Z',3600);")
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day, tss, ctl, atl, tsb) VALUES ('2010-01-05', 30.0, 5.0, 5.0, 0.0);")
		check!("...and still agree when an activity has no metrics row yet", strjq!(ctx, ["season"], "([.data.blocks[].sessions] | add) == ([.data.months[].sessions] | add)") == "true")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 921; DELETE FROM daily_load WHERE day = '2010-01-05';")
		# An activity that scored NO load inside an absence belongs to a month and
		# to no block -- correct, and the reason equality is not an invariant. No
		# daily_load row is inserted alongside the activity: one would put it inside
		# a block and guarantee the answer being checked.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (922,'unloaded in a gap','WeightTraining','2010-06-15T06:00:00Z',3600);")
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
		check!("...naming the code unreadable_daily_load_day, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_daily_load_day")?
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
		check!("...and `compare` refuses the same anchor rather than answering with an empty month", strjq!(ctx, ["compare", "28d"], ".error.code") == "unreadable_daily_load_day")?
		# ...and `load`, the LAST reader of this column still absorbing: it
		# collapsed an unreadable day to epoch 0 and rendered a real-looking
		# `1969-12-29` week with real load numbers at exit 0, on the same database
		# where summary, compare and season all refused. A plausible wrong date is
		# worse than a missing one. Guarded in Report.load_series! rather than RenderFitness:
		# a pure renderer can DROP the row but cannot NAME it, and naming the row is
		# the whole point — dropping would also under-count the rollup silently.
		check!("...and `load` too, which invented a 1969 week rather than refusing", strjq!(ctx, ["load"], ".error.code") == "unreadable_daily_load_day")?
		check!("...so no fabricated week reaches the human table", lacks!(stride_human!(ctx.bin, ctx.home, ["load"]), "1969"))?
		# ...and the verdict LINE, not just the table row. `List.last(ordered)` made the
		# fabricated day `today`, so the form reading was computed from it — a poisoned day
		# measured `form -6 — modeled fatigue building` off a trend anchored at epoch. Fixing
		# only the row would have left the verdict lying, which is why this is a separate
		# assertion and not a second `contains` on the same string.
		check!("...nor a verdict computed from the invented day", lacks!(stride_human!(ctx.bin, ctx.home, ["load"]), "form"))?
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
		check!("a NULL daily_load day refuses by name on every reader, not internal_error", strjq!(ctx, ["load"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["summary"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["compare", "28d"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["season"], ".error.code") == "unreadable_daily_load_day" and strjq!(ctx, ["plan"], ".error.code") == "unreadable_daily_load_day")?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (940,'null date','Ride',NULL,3600);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (941,'poisoned low','Ride','0000-0z-01T10:00:00Z',3600),(942,'stored empty','Ride','',3600),(947,'impossible low','Ride','1000-02-30T10:00:00Z',3600);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (952,'blob date','Ride',CAST(x'DEADBEEF' AS BLOB),3600);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (954,'blob class','Ride','2026-04-01T08:00:00Z',3600);")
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
		class_codes = Str.trim(sh!("h=$(mktemp -d); mkdir -p $h/.stride; /bin/cp -f '${ctx.db}' $h/.stride/db.sqlite; sqlite3 $h/.stride/db.sqlite \"DELETE FROM activities WHERE start_local IS NULL OR start_local NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]*' OR COALESCE(strftime('%Y-%m-%d', julianday(substr(CAST(start_local AS TEXT),1,10))),'x') <> substr(CAST(start_local AS TEXT),1,10); DELETE FROM daily_load WHERE day IS NULL OR day NOT GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'; UPDATE activities SET sport_type = CAST(sport_type AS BLOB), name = CAST(name AS BLOB), start_local = CAST(start_local AS BLOB) WHERE id = (SELECT id FROM activities ORDER BY start_local DESC LIMIT 1); UPDATE daily_load SET day = CAST(day AS BLOB) WHERE day = (SELECT MAX(day) FROM daily_load);\" >/dev/null 2>&1; for c in summary plan stats doctor activities progress season load compare 7d; do HOME=$h STRIDE_FORMAT=json '${ctx.bin}' $c 2>&1 | jq -r '.error.code // \"ok\"'; done | grep -c internal_error"))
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (948,'readable low','Ride','1000-01-01T10:00:00Z',3600);")
		check!("...while a readable early date stays in date order, so the hoist is not hoisting everything", strjq!(ctx, ["activities"], "[.data[0:5][].id] | map(select(. == 948)) | length") == "0")?
		# ...and the SECONDARY key, which the hoist does not cover: among the
		# rows below the hoisted group the tie-break was the raw column, so a valid
		# date with an impossible TIME outranked every real row on its own day — and
		# `date_known` is 1 for it, so doctor's undateable count did not see it
		# either. Both halves closed and asserted below: `rankable` publishes the
		# predicate the hoist keys on, and `unrankable_activities` counts that same
		# population.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (949,'impossible time','Ride',(SELECT substr(start_local,1,10) FROM activities WHERE id=101) || 'T37:00:00Z',3600);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (951,'impossible minute','Ride',(SELECT substr(start_local,1,10) FROM activities WHERE id=101) || 'T00:99:00Z',3600);")
		check!("...including one whose bad time sorts LOW, where only a real hoist lifts it", strjq!(ctx, ["activities"], "[.data[].id] | (index(951) != null) and (index(951) < index(101))") == "true")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 951;")
		# ...and a well-formed year below 1000 is undateable too. This holds the SQL
		# year bound (` OR substr(col,1,4) < '1000'`) to the Roc one, and is the
		# only check on it: every other sub-1000 fixture here is MALFORMED and so is
		# caught by the round-trip half instead. If the two bodies of the rule
		# drift, `plan add 999-01-01` answers `bad_date` while every stored-date
		# guard accepts it, in one binary.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (950,'readable pre-1000','Ride','0999-06-15T10:00:00Z',3600);")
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
		check!("`compare` refuses rather than publishing a verdict over a window a row left", strjq!(ctx, ["compare", "28d"], ".error.code") == "unreadable_activity_date")?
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
		# Paired with two positive markers: `tsb_known` is true here and false
		# on a database analyze did nothing to, and the rebuild really ran, which
		# the poisoned daily_load row being gone proves.
		check!("...and analyze recovers once the row is gone", strjq!(ctx, ["analyze"], ".data.converged") == "true" and strjq!(ctx, ["analyze"], ".data.tsb_known") == "true")?
		check!("...having actually rebuilt the table, not just exited 0 over it", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load WHERE day = 'not-a-date';")) == "0" and str_to_i64(Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;"))) > 0)?
		_ = sql!(ctx.db, "DELETE FROM daily_load; INSERT INTO daily_load SELECT * FROM dl_bak249; DROP TABLE dl_bak249;")
		check!("...with daily_load restored, so the probe leaves no state behind", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM daily_load;")) == dl_249)?
		# `progress` groups by workout NAME, so an unreadable row only enters through a name it
		# SHARES with the anchor date's session — which is exactly what a repeated workout is.
		# Two rows, one dated and one not, is the smallest fixture that reaches it; a lone NULL
		# row is invisible to this command and a check built on one would pass without ever
		# exercising the guard.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (942,'repeat probe','Ride','${ctx.d1}T07:00:00Z',3600,20000),(943,'repeat probe','Ride',NULL,3600,20000);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (946,'anchor probe','Ride',NULL,3600,20000);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (944,'reps probe','Ride',NULL,3600,20000);")
		_ = sql!(ctx.db, "INSERT INTO activity_segments (activity_id,ordinal,kind,start_s,dur_s,avg_signal,signal) VALUES (944,1,'work',0,720,200.0,'power'),(944,2,'work',900,720,200.0,'power'),(944,3,'work',1800,720,200.0,'power');")
		check!("`reps` refuses rather than answering 0 of 0 over a database that holds one", strjq!(ctx, ["reps"], ".error.code") == "unreadable_activity_date" and Str.contains(strjq!(ctx, ["reps"], ".error.message"), "944"))?
		# ...and a poisoned COMPARABLE — a different site from the anchor:
		# `reps` must refuse an unreadable comparable date as it refuses an
		# unreadable anchor date. The comparables query has NO lower date bound, so
		# a second work-segmented row sorting under the anchor reaches it — no
		# history needed. The assertion is that the message names the COMPARABLE: an
		# `.ok_or(0)` there would sort the row to the epoch and answer at exit 0.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (949,'reps comparable','Ride','0000-0z-01T10:00:00Z',3600,20000);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (945,'poisoned week','Ride','2026-08-2xT09:00:00Z', 3600, 20000);")
		check!("`week` refuses a poisoned date too, on any calendar", strjq!(ctx, ["week"], ".error.code") == "unreadable_activity_date")?
		check!("...naming the row rather than listing it above the week with an empty day", Str.contains(strjq!(ctx, ["week"], ".error.message"), "945"))?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 945;")
		# the error code alone is not the assertion. A confident all-zero window is the
		# failure; the code is just how it surfaces. Paired with a POSITIVE marker, because
		# `.data.current.has_data == null` is also what a renamed field, a moved payload or any
		# other failure of `compare` returns — an absence on its own cannot tell those apart
		# from the thing it is here to catch. The pair does: the message must quote the day.
		check!("...publishing no all-zero window as if it had been measured", strjq!(ctx, ["compare", "28d"], ".data.current.has_data") == "null")?
		check!("...and saying which day it choked on, so the absence above is not the whole claim", Str.contains(strjq!(ctx, ["compare", "28d"], ".error.message"), "'not-a-date'"))?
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
		check!("...so re-running the command that sent you there no longer refuses", lacks!(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' season 2>/dev/null"), "unreadable_daily_load_day"))?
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (801,'unreadable','Ride','0000-0z-01T10:00:00Z',3600);")
		_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (801,40.0,111.0,3600,1);")
		an_bad = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' analyze 2>/dev/null")
		check!("scored rows with no readable date make `analyze` refuse, not report converged", Str.contains(an_bad, "unreadable_activity_date"))?
		check!("...naming the row, and NOT claiming convergence over data it dropped", Str.contains(an_bad, "activity 801") and !(Str.contains(an_bad, "\"converged\":true")))?
		# ...and the PARTIAL case, which is the likely one: some dates read, one does not.
		# It refuses too — but only after writing what it could read, so a readable series is
		# not thrown away over one bad row. Both halves asserted, because either alone is
		# satisfiable the wrong way: refusing while wiping the table, or keeping the table and
		# saying nothing.
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (802,'readable','Ride','${ctx.d1}T07:00:00Z',3600);")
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (803,'non-canonical','Ride','2026-3-05T10:00:00Z',3600);")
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (804,'hard non-canonical','Ride','${hard_bad}T10:00:00Z',3600);")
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (810,'old hard','Ride','0000-0z-02T10:00:00Z',3600);")
		_ = sql!(an_db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_hard_s,metrics_rev) VALUES (810,40.0,111.0,3600,1);")
		an_old = sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null")
		check!("an unreadable hard session OUTSIDE the 28-day window is refused too, not published as last_hard_session_date", Str.contains(an_old, "unreadable_activity_date") and Str.contains(an_old, "activity 810"))?
		_ = sql!(an_db, "DELETE FROM activity_metrics WHERE activity_id = 810; DELETE FROM activities WHERE id = 810;")
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (811,'easy run','Run','${hard_bad}T10:00:00Z',3600);")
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (700,'older','Ride','${ctx.d1}T10:00:00Z',3600),(701,'newest','Ride','${ctx.d2}T10:00:00Z',3600);")
		check!("...and on readable dates rates the newest activity", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 7 2>/dev/null"), "\"activity_id\":701"))?
		# ...and on a TWO-A-DAY it rates the later session, not the higher id.
		# Ranking on the parsed day instead of the full timestamp manufactures a tie
		# and then breaks it by id, which has no relationship to time of day. The
		# evening ride here carries the LOWER id, because ids track upload order and
		# a backfill, a manual entry or an import all break that correlation; this
		# is the check that the morning session is not the one rated.
		_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (700,701);")
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (800,'evening','Ride','${ctx.d1}T18:00:00Z',3600),(900,'morning','Ride','${ctx.d1}T08:00:00Z',3600);")
		check!("...and on a two-a-day rates the LATER session, not the higher id", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 6 2>/dev/null"), "\"activity_id\":800"))?
		# ...and a malformed TIME on a valid DATE is refused, not ranked. The guard
		# and the ranker must read the same span: a guard reading substr(1,10)
		# beside a ranker comparing the whole string lets an impossible hour pass on
		# its date part and then outrank a real session byte-wise — `T3` beats `T1`.
		# Not a hypothetical row shape: an export time such as "25:00:00 PM"
		# converts to T37 when its components are not range-checked.
		_ = sql!(an_db, "DELETE FROM ratings;")
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (810,'impossible hour','Ride','${ctx.d1}T37:00:00Z',3600);")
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
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (830,'lower z','Ride','${ctx.d1}T18:00:00z',3600),(930,'upper Z','Ride','${ctx.d1}T18:00:00Z',3600);")
		check!("a byte past position 19 cannot override the tie-break", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' rate latest 5 2>/dev/null"), "\"activity_id\":930"))?
		_ = sql!(an_db, "DELETE FROM ratings; DELETE FROM activities WHERE id IN (830,930);")
		# ratings cleared just above, so this is "the refusal wrote nothing" rather than
		# "the table happens to be empty" — the distinction the whole block is about.
		check!("...and nothing was rated", Str.trim(sql!(an_db, "SELECT count(*) FROM ratings;")) == "0")?
		_ = sql!(an_db, "DELETE FROM activities WHERE id = 810;")
		# ...and a NULL start_local is NAMED rather than crashing the decoder: without the
		# COALESCE this write path answers `internal_error` instead of naming the row.
		_ = sql!(an_db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (820,'null date','Ride',NULL,3600);")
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
		# ...and the OTHER definition of the rule agrees: `plan add` and the stored-date
		# guards must hold the same bound, in one binary.
		check!("...and `plan add` refuses the same year, so one rule means one answer", Str.contains(sh!("HOME='${an_home}' STRIDE_FORMAT=json '${ctx.bin}' plan add 999-01-01 endurance x y 2>/dev/null"), "bad_date"))?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (953,'blob date','Ride',CAST(x'DEADBEEF' AS BLOB),3600);")
		check!("a BLOB activity date is refused by name on `season`, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date")?
		# The anti-vacuity half, and the half that makes the mutation bite: the code alone
		# would still read `unreadable_activity_date` if some OTHER row answered first, so
		# only naming the row proves the walk reached the BLOB group and decoded it.
		check!("...naming the BLOB row, which only a projection that reached it can do", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 953"))?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 953;")
		# ...and the SAME rule on the other date-parsing site. Absorbing this one
		# dropped the activity from sessions, polarization AND the threshold range
		# with no trace at exit 0 -- a silent wrong answer rather than a loud refusal.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (933,'bad date','Ride','garbage-date',3600);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (933,40.0,300.0,3600,1);")
		bad_act = stride!(ctx.bin, ctx.home, ["season"])
		check!("a malformed activity date is refused, not absorbed", Str.contains(bad_act, "error") and !(Str.contains(bad_act, "blocks")))?
		check!("...naming the code unreadable_activity_date, not internal_error", strjq!(ctx, ["season"], ".error.code") == "unreadable_activity_date")?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (934,'unpadded','Ride','2026-3-01T06:00:00Z',3600);")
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (932,'same bad day','Ride','2026-3-01T06:00:00Z',3600);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (932,40.0,111.0,3600,1);")
		check!("...and the LOWEST id when one bad date groups several rows", Str.contains(strjq!(ctx, ["season"], ".error.message"), "activity 932"))?
		# ...and NOT the globally lowest id — the claim is easy to get backwards:
		# the grouping is (date, fam), so one bad date shared by a Run and a Ride is
		# TWO groups, and `fam` in the ORDER BY reaches "Ride" first — so 931, a Run
		# with a LOWER id on the same date, must NOT displace 932. The guarantee is
		# DETERMINISM, not global minimality: the same database names the same row
		# every time. Dropping `fam` from the ORDER BY hands the choice to SQLite;
		# dropping it from the GROUP BY makes the answer 931 and fails here.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (931,'same day other sport','Run','2026-3-01T06:00:00Z',3600);")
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
		check!("...and `compare` too, rather than anchoring on a day that sorts last", strjq!(ctx, ["compare", "28d"], ".error.code") == "unreadable_daily_load_day")?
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
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (911,'probe ride a','Ride','2010-01-04T06:00:00Z',3600),(912,'probe ride b','Ride','2010-01-07T06:00:00Z',3600),(913,'probe row','Rowing','2010-01-07T09:00:00Z',3600);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,pi_moderate_s,pi_hard_s,z1_s,z2_s,z3_s,z4_s,z5_s,metrics_rev) VALUES (911,25.0,200.0,3000,400,200,0,0,0,0,0,1),(912,25.0,210.0,3000,400,200,0,0,0,0,0,1),(913,25.0,400.0,3000,400,200,0,0,0,0,0,1);")
		check!("a block ends on its last TRAINING day, not its last calendar week", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].end_date")) == "2010-01-07")?
		check!("the threshold names the family with the most sessions, not the highest number", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].ftp_family")) == "Ride")?
		check!("and reports that family's own range", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].ftp_hi_w")) == "210")?
		check!("the probe block counts activities, not days", Str.trim(strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date == \"2010-01-04\")] | .[0].sessions")) == "3")?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (911,912,913); DELETE FROM activities WHERE id IN (911,912,913); DELETE FROM daily_load WHERE day IN ('2010-01-04','2010-01-07');")
		# The month FTP is chronological, not a min/max under chronological names: a
		# min/max makes every month non-decreasing BY CONSTRUCTION, so a falling
		# threshold would render as a rise. The probe forces a fall, which is
		# impossible to produce from a min/max.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time) VALUES (931,'ftp high','Ride','2010-03-02T06:00:00Z',3600),(932,'ftp low','Ride','2010-03-20T06:00:00Z',3600);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,pi_easy_s,metrics_rev) VALUES (931,40.0,300.0,3600,1),(932,40.0,250.0,3600,1);")
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO daily_load (day,tss,ctl,atl,tsb) VALUES ('2010-03-02',40.0,5.0,5.0,0.0),('2010-03-20',40.0,5.0,5.0,0.0);")
		check!("a month whose threshold FELL reports start > end", strjq!(ctx, ["season"], "[.data.months[] | select(.month == \"2010-03\")] | .[0] | (.ftp_start_w == 300 and .ftp_end_w == 250)") == "true")?
		# ...and the unordered range still reports the same two numbers the other way
		check!("...while lo/hi stay unordered", strjq!(ctx, ["season"], "[.data.months[] | select(.month == \"2010-03\")] | .[0] | (.ftp_lo_w == 250 and .ftp_hi_w == 300)") == "true")?
		# blocks were already correct; pin them so the two paths cannot diverge again
		check!("the block covering it agrees", strjq!(ctx, ["season"], "[.data.blocks[] | select(.start_date <= \"2010-03-02\" and .end_date >= \"2010-03-20\")] | .[0] | (.ftp_start_w == 300 and .ftp_end_w == 250)") == "true")?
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
		mutate! = |filter| Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' summary | jq '.data | ${filter}' | jq -n -r --slurpfile schema schemas/v4/summary.json -f tools/validate.jq 2>&1"))
		check!("validator catches a MISSING required key", Str.contains(mutate!("del(.as_of)"), "missing required key"))?
		check!("validator catches a WRONG type", Str.contains(mutate!(".tsb = \"x\""), "expected number"))?
		check!("validator catches an UNDECLARED key (payload drift)", Str.contains(mutate!(".surprise = 1"), "absent from the schema"))?
		check!("validator catches a bad ENUM value", Str.contains(mutate!(".form_state = \"vibing\""), "not in enum"))?
		# the validator reads a documented SUBSET, and anything outside it is
		# silently ignored — so this is a WHITELIST over schema positions, not a
		# denylist of keywords. The case that matters: `additionalProperties: false`
		# is what a JSON-Schema-literate contributor writes instead of the house
		# `additionalKeys: false`; it looks right and would turn drift detection off.
		check!("schemas stay inside the validator's subset", Str.trim(sh!("for f in schemas/v4/*.json; do jq -r -f tools/schema-lint.jq \"$f\" 2>&1; done")) == "")?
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
		check!("...and no longer prescribes training", lacks!(summary_verdict, "favor easy work") and lacks!(summary_verdict, "good day for"))?
		check_near!("...and the delta itself is an honest 0", sfloat(strjq!(ctx, ["summary"], ".data.form_delta_7d")), 0.0, 0.001)?
		# reuses summary_verdict above rather than running `summary` a second time — one
		# invocation, several assertions about the same output
		check!("...and omits the week-ago clause when the trend is unknown", lacks!(summary_verdict, "week ago"))?
		# power ride NP 200 @ derived FTP 190 => TSS ~110.8; its 21-min companion ~40; HR row ~55 => ~206
		check_near!("28d tss ~206 (111 + 40 power, 55 hr)", sfloat(strjq!(ctx, ["summary"], ".data.last_28d.load")), 205.8, 1.0)?
		mp = sfloat(strjq!(ctx, ["summary"], ".data.last_28d.measured_pct"))
		check!("measured_pct ~73 (68..78)", mp >= 68.0 and mp <= 78.0)?
		# FTP is derived now (the config-FTP `stale` flag was removed )
		check_near!("derived FTP ~190 (best-20min 200 x 0.95)", sfloat(strjq!(ctx, ["summary"], ".data.ftp.estimated_ftp_w")), 190.0, 1.0)?
		check!("ctl > 0", sfloat(strjq!(ctx, ["summary"], ".data.ctl")) > 0.0)?
		check!("atl > 0", sfloat(strjq!(ctx, ["summary"], ".data.atl")) > 0.0)?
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

	# ── the fill reaches a swim: a swim with a distance and nothing else the
	# ladder reads, no heart rate, rating, relative effort or threshold pace,
	# fills from the athlete's own median for swimming once five measured swims
	# started in the 90 days before it (ADR 0003). The measured swims score
	# their relative effort over an hour each, so each one's load per hour is
	# its relative effort; their median is 30.
	b_pace_fill! : Ctx => Try({}, _)
	b_pace_fill! = |ctx| {
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,relative_effort) VALUES (6941,'Swim Ten','Swim','2017-03-01T07:00:00Z',3600,3000,10),(6942,'Swim Twenty','Swim','2017-03-08T07:00:00Z',3600,3000,20),(6943,'Swim Thirty','Swim','2017-03-15T07:00:00Z',3600,3000,30),(6944,'Swim Forty','Swim','2017-03-22T07:00:00Z',3600,3000,40);")
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (6946,'Strapless Swim','Swim','2017-04-05T07:00:00Z',2400,2000);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		fill! = |{}| Str.trim(sql!(ctx.db, "SELECT load_model || '/' || printf('%.2f', COALESCE(tss, 0)) FROM activity_metrics WHERE activity_id = 6946;"))
		four = fill!({})
		why4 = strjq!(ctx, ["activity", "6946"], ".data.unscored_reason_code")
		check!("four measured swims leave a strapless swim with no threshold pace unscored, for want of measured swims to fill from (${four}, ${why4})", four == "none/0.00" and why4 == "too_few_measured")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,relative_effort) VALUES (6945,'Swim Fifty','Swim','2017-03-29T07:00:00Z',3600,3000,50);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		five = fill!({})
		check!("a fifth measured swim fills it at the median per hour times its 40 minutes (${five})", five == "imputed/20.00")?
		human = stride_human!(ctx.bin, ctx.home, ["activity", "6946"])
		check!("...and activity calls its load an estimate and names the rating and the css test that score it instead", Str.contains(human, "estimated: ") and Str.contains(human, "`stride rate 6946 <1-10>`") and Str.contains(human, "`stride mark 6946 css`"))?
		named = strjq!(ctx, ["doctor"], "[.data.areas[] | select(.area == \"SCORING\") | .items[] | select(.reason_code == \"imputed\") | .next] | join(\"\")")
		check!("...and doctor's SCORING names the estimated sessions and the css test for a swim", Str.contains(named, "`stride mark <id> css`"))?
		# the week holds the filled swim alone, so its whole load is estimated
		week = strjq!(ctx, ["review", "2017-04-05"], "\"\\(.data.load.imputed_sessions)/\\(.data.load.imputed_load | round)/\\(.data.sports[0].imputed_sessions)\"")
		review = stride_human!(ctx.bin, ctx.home, ["review", "2017-04-05"])
		check!("...and review counts it in the week's load and its sport, says the week's load is all estimate and names the css test (${week})", week == "1/20/1" and Str.contains(review, "actual 20, 20 of it estimated") and Str.contains(review, "20 of the week's 20 load (100%) on 1 session") and Str.contains(review, "unlinked, 20 load, estimated") and Str.contains(review, "`stride mark <id> css`"))?
		day = strjq!(ctx, ["load", "5000"], "[.data[] | select(.day == \"2017-04-05\") | \"\\(.imputed_sessions)/\\(.imputed_load | round)\"] | join(\"\")")
		check!("...and load counts it on its day (${day})", day == "1/20")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id BETWEEN 6941 AND 6946; DELETE FROM activity_metrics WHERE activity_id BETWEEN 6941 AND 6946;")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		Ok({})
	}
}
