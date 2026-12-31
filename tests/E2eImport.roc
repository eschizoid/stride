# Offline checks of time to exhaustion, the account import, strength import,
# session RPE and compare.

import E2eKit exposing [Ctx, check!, check_near!, is_nonempty, sfloat, sh!, sql!, stride!, stride_human!, stride_status!, strjq!, validate_schema!, write_csv!]

E2eImport :: [].{
	# ── time to exhaustion for every family: the power form's sport word, and the
	# pace form against critical speed. Each family gets bests no other fixture
	# session reaches, dated inside the 90-day window and before today, so each
	# fit below is exactly the one its own rows define:
	#   Ride     2100/2050/2025 W at 5/10/20 min: CP 2000 W, W' 30 kJ, on the line
	#   Rowing   240/220/215 W: CP 205 W, W' 10285.7 J, OFF the line, so the 20-min
	#            best outlasts the prediction at 215 W and refutes the fit
	#   Kayaking 180/165/157.5 W: CP 150 W, W' 9 kJ, on the line, a sport outside
	#            every family, stored in Strava's case
	#   Run      4.8/4.4/4.2 m/s: CS 4.0 m/s, D' 240 m, on the line
	# The rowing row is spelled VirtualRow, so naming the family by a word, by its
	# head and by that member spelling all have to land on the same fit. Each
	# session's best 20 minutes hold 600 s above zone 3, a hard one, and its 5-
	# and 10-minute bests their whole windows above zone 4, all-out efforts, so
	# every rung qualifies for the fit (Curves.gated_fit).
	b_tte_families! : Ctx => Try({}, _)
	b_tte_families! = |ctx| {
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9741,'TTE Ride','Ride','${ctx.d1}T06:00:00Z',3600,30000),(9742,'TTE Row','VirtualRow','${ctx.d1}T07:00:00Z',3600,12000),(9743,'TTE Run','Run','${ctx.d1}T08:00:00Z',3600,12000),(9744,'TTE Kayak','Kayaking','${ctx.d1}T09:00:00Z',3600,8000);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_w,best_600s_w,best_20min_w,best_20min_z4_s,best_300s_w_z5_s,best_600s_w_z5_s) VALUES (9741,100.0,1,2100.0,2050.0,2025.0,600,300,600),(9742,80.0,1,240.0,220.0,215.0,600,300,600),(9744,50.0,1,180.0,165.0,157.5,600,300,600);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,metrics_rev,best_300s_speed,best_600s_speed,best_20min_speed,best_20min_z4_s,best_300s_speed_z5_s,best_600s_speed_z5_s,best_300s_speed_wall_s,best_600s_speed_wall_s) VALUES (9743,60.0,1,4.8,4.4,4.2,600,300,600,300,600);")
		fit_of = "[.data.sport_family, (.data.cp | round), (.data.w_prime | round), .data.fit_points] | map(tostring) | join(\",\")"
		# the power form, ride family by default and by name
		check!("tte with no sport fits the ride family", strjq!(ctx, ["tte", "2075"], fit_of) == "Ride,2000,30000,3")?
		check!("...and 2075 W against it lasts 30000/75 = 400 s, in the model's band", strjq!(ctx, ["tte", "2075"], "[(.data.seconds | round), .data.status, .data.known] | map(tostring) | join(\",\")") == "400,in_model,true")?
		check!("...with the 5-minute 2100 W best as the longest held at or above it, which the prediction outlasts", strjq!(ctx, ["tte", "2075"], "[.data.demonstrated_s, .data.demonstrated_w, .data.demonstrated_known, .data.contradicts_model] | map(tostring) | join(\",\")") == "300,2100,true,false")?
		check!("naming the ride family answers exactly what the default does", strjq!(ctx, ["tte", "2075", "bike"], ".data") == strjq!(ctx, ["tte", "2075"], ".data") and strjq!(ctx, ["tte", "2075", "Ride"], ".data") == strjq!(ctx, ["tte", "2075"], ".data"))?
		check!("tte with no sport conforms to its schema", validate_schema!(ctx, "tte 2075", "tte") == "")?
		# a 15-minute best stands on the power curve and outside the fit: one
		# under the curve, as a stretch of a 20-minute effort is, moves neither
		# CP nor W'
		pc_fit = "[(.data.cp | round), (.data.w_prime | round), .data.fit_points, .data.fit_qualified_points] | map(tostring) | join(\",\")"
		without = strjq!(ctx, ["power-curve", "90", "Ride"], pc_fit)
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_900s_w = 2000.0 WHERE activity_id = 9741;")
		fifteen = strjq!(ctx, ["power-curve", "90", "Ride"], "[.data.points[] | select(.dur_s == 900) | .watts | round] | map(tostring) | join(\",\")")
		with_fifteen = strjq!(ctx, ["power-curve", "90", "Ride"], pc_fit)
		fifteen_tte = strjq!(ctx, ["tte", "2075"], fit_of)
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_900s_w = NULL WHERE activity_id = 9741;")
		check!("a 15-minute best is a point of the power curve and no rung of its fit (${fifteen}; ${without} then ${with_fifteen}; ${fifteen_tte})", fifteen == "2000" and with_fifteen == without and fifteen_tte == "Ride,2000,30000,3")?
		# the power form on the rowing family, from its own bests only
		check!("a rowing word fits the rowing family alone", strjq!(ctx, ["tte", "230", "rowing"], fit_of) == "Rowing,205,10286,3")?
		check!("...and the family's head and a member spelling name the same fit", strjq!(ctx, ["tte", "230", "Rowing"], ".data") == strjq!(ctx, ["tte", "230", "rowing"], ".data") and strjq!(ctx, ["tte", "230", "virtualrow"], ".data") == strjq!(ctx, ["tte", "230", "row"], ".data") and strjq!(ctx, ["tte", "230", "row"], ".data") == strjq!(ctx, ["tte", "230", "rowing"], ".data"))?
		check!("...230 W lasts 10285.7/25 = 411 s, against the row's own 240 W 5-minute best", strjq!(ctx, ["tte", "230", "row"], "[(.data.seconds | round), .data.status, .data.demonstrated_s, .data.demonstrated_w, .data.contradicts_model] | map(tostring) | join(\",\")") == "411,in_model,300,240,false")?
		check!("...and at 215 W the row's 20-minute best outlasts the 1029 s prediction, so the fit is refuted", strjq!(ctx, ["tte", "215", "rowing"], "[(.data.seconds | round), .data.demonstrated_s, .data.demonstrated_w, .data.contradicts_model] | map(tostring) | join(\",\")") == "1029,1200,215,true")?
		check!("...which the human screen says beside the number, for the family it fit", Str.contains(stride_human!(ctx.bin, ctx.home, ["tte", "215", "rowing"]), "(Rowing fit") and Str.contains(stride_human!(ctx.bin, ctx.home, ["tte", "215", "rowing"]), "on record: 215W for 20:00 in this window — LONGER than the model predicts"))?
		check!("the rowing answer conforms to the tte schema", validate_schema!(ctx, "tte 215 rowing", "tte") == "")?
		# the same erg row with speed bests a flat run of noisy distance gives,
		# 4.0, 3.99 and 3.985 m/s: a D' of about 6 m, which restates a W' under
		# 1 kJ through Concept2's formula, so the erg's critical speed is refused
		# while its power fit stands
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_300s_speed = 4.0, best_600s_speed = 3.99, best_20min_speed = 3.985, best_300s_speed_z5_s = 300, best_600s_speed_z5_s = 600, best_300s_speed_wall_s = 300, best_600s_speed_wall_s = 600 WHERE activity_id = 9742;")
		erg_cs = strjq!(ctx, ["pace-curve", "90", "VirtualRow"], "[.data.fit_status, (.data.cs | tostring), .data.fit_known] | map(tostring) | join(\",\")")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_300s_speed = NULL, best_600s_speed = NULL, best_20min_speed = NULL, best_300s_speed_z5_s = NULL, best_600s_speed_z5_s = NULL, best_300s_speed_wall_s = NULL, best_600s_speed_wall_s = NULL WHERE activity_id = 9742;")
		check!("an erg's flat speed bests fit no critical speed while its power fit stands (${erg_cs})", erg_cs == "implausible,0,false" and strjq!(ctx, ["tte", "230", "rowing"], ".data.cp | round") == "205")?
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

	# ── import: Strava account export ────────────────────────────────────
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
		# an export loaded into a home with no Strava account connected: its
		# sessions never get a stream, so no surface says they wait on Strava
		# or points at a sync, and unset zones name the one heart rate first
		home2 = Str.trim(sh!("mktemp -d"))
		ex = { ..ctx, home: home2, db: "${home2}/.stride/db.sqlite" }
		_ = stride!(ctx.bin, home2, ["init"])
		_ = stride!(ctx.bin, home2, ["import", expdir])
		unset = strjq!(ex, ["summary"], "[.error.code, .error.message] | join(\"|\")")
		check!("an export-only home without zones is offered the one heart rate, the maximum first, and never bare setup", Str.starts_with(unset, "missing_config|your heart-rate zones are not set — give one heart rate and all four bounds follow: `stride setup max_hr=<bpm>`"))?
		unset_screen = stride_human!(ctx.bin, home2, ["summary"])
		check!("...and its screen does the same", Str.contains(unset_screen, "Give one heart rate") and !(Str.contains(unset_screen, "Run `stride setup`")))?
		check!("...as doctor's zone check does", strjq!(ex, ["doctor"], ".data.areas[] | select(.area == \"ZONES\") | .items[0].next") == "give one heart rate and all four bounds follow: `stride setup max_hr=<bpm>` (your maximum heart rate) or `stride setup threshold_hr=<bpm>` (your average over an all-out 30 to 60 minute effort)")?
		_ = stride!(ctx.bin, home2, ["setup", "max_hr=185"])
		_ = sql!(ex.db, "UPDATE activities SET start_local = '${ctx.d1}T06:30:00Z' WHERE id IN (9001, 9002);")
		_ = stride!(ctx.bin, home2, ["analyze"])
		check!("an export-only home's thresholds are absent for the export's lack, counted, never awaited", strjq!(ex, ["summary"], "[.data.thresholds[] | \"\\(.reason_code):\\(.exported):\\(.awaiting)\"] | unique | join(\",\")") == "export_only:1:0")?
		check!("...the ride's row names the told effort that sets its threshold", Str.contains(strjq!(ex, ["summary"], ".data.thresholds[] | select(.sport == \"Ride\") | .next"), "`stride tell ride 20min/210W`"))?
		check!("doctor says no Strava account is connected, with nothing waiting and a sound SYNC area", strjq!(ex, ["doctor"], "[.data.strava_connected, (.data.areas[] | select(.area == \"SYNC\") | .state, .summary)] | map(tostring) | join(\"|\")") == "false|sound|no Strava account connected: a Strava export carries no second-by-second data")?
		check!("the plan's count of streams not held stays the one doctor reports", strjq!(ex, ["plan"], ".data.data_freshness.activities_awaiting_streams") == strjq!(ex, ["doctor"], ".data.pending_streams"))?
		screens = Str.join_with([stride_human!(ctx.bin, home2, ["summary"]), stride_human!(ctx.bin, home2, ["doctor"]), stride_human!(ctx.bin, home2, ["plan"]), stride_human!(ctx.bin, home2, ["zones"])], "\n")
		check!("no screen of an export-only home points at a sync or says a session waits on Strava", Str.contains(screens, "a Strava export carries no second-by-second data") and !(Str.contains(screens, "stride sync")) and !(Str.contains(screens, "from Strava, so")))?
		check!("an export-only home's doctor conforms to its schema", validate_schema!(ex, "doctor", "doctor") == "")?
		check!("...and so does its summary", validate_schema!(ex, "summary", "summary") == "")?
		_ = sh!("rm -rf '${home2}'")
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
		check!("strength import stores the workout with sets and skips the empty one", strjq!(ctx, ["strength", "import", fx], ".data | tojson") == "{\"imported\":[{\"activity_id\":20590139628,\"dropped\":[],\"rows\":3,\"sets\":9,\"zeroed\":[{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":4},{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":5},{\"exercise\":\"Push Up\",\"recorded\":\"79.4 kg\",\"set\":6}]}],\"skipped\":[{\"activity_id\":\"20575593919\",\"dropped\":[],\"reason_code\":\"no_sets\"}]}")?
		check!("...as the folded rows, each naming strava as its source", Str.trim(sql!(ctx.db, "SELECT group_concat(ordinal || ':' || exercise || ':' || sets || 'x' || reps || '@' || weight_kg || ':' || source, '|') FROM (SELECT * FROM strength_sets WHERE activity_id = 20590139628 ORDER BY ordinal);")) == "0:Neutral Grip Dumbbell Bench Press:3x8@13.6:strava|1:Push Up:3x8@0.0:strava|2:Lateral Raise:3x12@5.9:strava")?
		check!("...while the same paste still parses where no log exists, so the log won rather than the paste failing", Str.trim(sql!(ctx.db, "SELECT COUNT(*) || ':' || MIN(source) FROM strength_sets WHERE activity_id = 9713;")) == "1:peloton")?
		check!("the stored payload is the one workout object, its activity id included", Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT payload FROM strength_logs WHERE activity_id = 20590139628;\" | jq -r '.activity_id + \":\" + (.exercise_sets | length | tostring)'")) == "20590139628:9")?
		# bodyweight is zeroed in the derived rows only: the log keeps what Strava
		# recorded, so the rule can change without a re-import
		check!("...keeping the Push Up's recorded weight that the set rows count as 0 kg", Str.trim(sh!("sqlite3 '${ctx.db}' \"SELECT payload FROM strength_logs WHERE activity_id = 20590139628;\" | jq -r '[.exercise_sets[] | select(.exercise_name == \"Push Up\") | .weight.value] | unique | join(\",\")'")) == "79.4 kg")?
		check!("...stamped with a UTC import time, and nothing stored for the skipped workout", Str.trim(sql!(ctx.db, "SELECT COUNT(*) || ':' || SUM(imported_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z') FROM strength_logs WHERE activity_id IN (20590139628, 20575593919);")) == "1:1")?
		check!("strength import conforms to its schema", validate_schema!(ctx, "strength import ${fx}", "strength_import") == "")?
		check!("...and the human line names each workout's outcome", Str.trim(stride_human!(ctx.bin, ctx.home, ["strength", "import", fx])) == "imported 20590139628: 3 rows, 9 sets\n  counted at 0 kg as bodyweight: Push Up, 3 sets (recorded 79.4 kg)\nskipped 20575593919: no_sets")?
		# the logged Push Up is the library's push-up, through stride's table of
		# names, so the exercise search says when it was last logged
		check!("exercises reads a logged lift as its library exercise, with its day and sessions", strjq!(ctx, ["exercises", "push", "up"], ".data.exercises[] | select(.id == \"push-up\") | \"\\(.logged):\\(.last_logged):\\(.sessions)\"") == "true:2018-06-04:1")?
		# the pasted Dumbbell Crush Press is no exercise of the library, and the
		# hand list holds its closest movement, which the payload flags and
		# names with what differs
		check!("exercises names a lift the library lacks with its closest movement, flagged as not the same", strjq!(ctx, ["exercises", "push", "up"], ".data.not_in_library[] | select(.name == \"Dumbbell Crush Press\") | \"\\(.closest_known):\\(.closest_id):\\(.closest_name):\\(.closest_differs)\"") == "true:neutral-grip-dumbbell-bench-press:Neutral-Grip Dumbbell Bench Press:yours squeezes the dumbbells together throughout")?
		# an ask that says what not to do or speaks of pain is refused, exit 1,
		# and what to leave out goes in without=
		check!("exercises refuses words of pain and of leaving out, and reads without= instead", Str.trim(sh!("o=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' exercises my knee hurts); echo \"$? $(printf '%s' \"$o\" | jq -r .error.code)\"; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' exercises legs but no squats | jq -r .error.code; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' exercises legs without=squats | jq -r '[.data.without[0].read_as, ([.data.exercises[] | select(.name | test(\"squat\"; \"i\"))] | length)] | @tsv'")) == "1 pain_in_words\nnegation_in_words\nmovement\t0")?
		# a lone workout object on stdin, same activity, different sets: the log
		# and the rows are replaced, not appended to
		reimport = "{\"activity_id\":\"20590139628\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"22 lb\"},\"reps\":{\"value\":\"10\"}},{\"exercise_name\":\"Curl\",\"weight\":{\"value\":\"22 lb\"},\"reps\":{\"value\":\"10\"}}]}"
		check!("a lone workout on stdin re-imports", Str.trim(sh!("printf '%s' '${reimport}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data.imported'")) == "[{\"activity_id\":20590139628,\"dropped\":[],\"rows\":1,\"sets\":2,\"zeroed\":[]}]")?
		check!("...replacing the activity's log and its rows", Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(*) FROM strength_logs WHERE activity_id = 20590139628) || ':' || group_concat(exercise || ':' || sets || 'x' || reps || '@' || CAST(ROUND(weight_kg * 1000) AS INTEGER), '|') FROM strength_sets WHERE activity_id = 20590139628;")) == "1:Curl:2x10@9979")?
		unplaceable = "[{\"activity_id\":\"99999999999\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"lift-7\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"exercise_sets\":[]}]"
		check!("an unknown activity, a non-numeric id and a missing one are skipped with their reasons", Str.trim(sh!("printf '%s' '${unplaceable}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[],\"skipped\":[{\"activity_id\":\"99999999999\",\"dropped\":[],\"reason_code\":\"unknown_activity\"},{\"activity_id\":\"lift-7\",\"dropped\":[],\"reason_code\":\"bad_activity_id\"},{\"activity_id\":\"\",\"dropped\":[],\"reason_code\":\"bad_activity_id\"}]}")?
		check!("...storing nothing for them", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM strength_logs WHERE activity_id = 99999999999;")) == "0")?
		# bodyweight progression: two Push Up sessions at the log's 79.4 kg, the
		# second with more reps. Both store 0 kg, so only reps can show the gain.
		pu = |aid, reps| "{\"activity_id\":\"${aid}\",\"exercise_sets\":[{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}},{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}},{\"exercise_name\":\"Push Up\",\"weight\":{\"value\":\"79.4 kg\"},\"reps\":{\"value\":\"${reps}\"}}]}"
		_ = sh!("printf '%s' '[${pu("9721", "8")},${pu("9722", "12")}]' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
		check!("a bodyweight exercise progresses in reps: top set and total per day, its kg figures 0", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Push Up\")] | tojson") == "[{\"exercise\":\"Push Up\",\"measure\":\"reps\",\"points\":[{\"date\":\"2018-07-01\",\"e1rm_approx\":false,\"e1rm_kg\":0,\"e1rm_known\":false,\"e1rm_reps\":0,\"kg_reps\":0,\"top_hold_s\":0,\"top_kg\":0,\"top_per_side\":false,\"top_reps\":8,\"total_hold_s\":0,\"total_reps\":24},{\"date\":\"2018-07-04\",\"e1rm_approx\":false,\"e1rm_kg\":0,\"e1rm_known\":false,\"e1rm_reps\":0,\"kg_reps\":0,\"top_hold_s\":0,\"top_kg\":0,\"top_per_side\":false,\"top_reps\":12,\"total_hold_s\":0,\"total_reps\":36}],\"trend\":{\"absent_reason_code\":\"no_estimate\",\"approx_days\":0,\"days\":0,\"direction\":\"\",\"end_kg\":0,\"from\":\"\",\"hi_kg_per_week\":0,\"kg_per_week\":0,\"known\":false,\"lo_kg_per_week\":0,\"span_days\":0,\"start_kg\":0,\"to\":\"\"}}]")?
		check!("...while a weighted exercise keeps its kg measure", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .measure] | unique | join(\",\")") == "kg")?
		# 22 lb is 9.979 kg, and Epley at 10 reps adds a third: 13.305 kg
		check!("...and carries an Epley one-rep max from its best set, with that set's reps", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .points[] | [.date, .e1rm_known, (.e1rm_kg * 1000 | round), .e1rm_reps]] | tojson") == "[[\"2018-06-04\",true,13305,10]]")?
		check!("...and, its one day years before today, a trend that is stale and names that day", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .trend | [.known, .absent_reason_code, .to, .direction]] | tojson") == "[[false,\"stale\",\"2018-06-04\",\"\"]]")?
		check!("...and the human table shows the bodyweight top set as reps", Str.contains(stride_human!(ctx.bin, ctx.home, ["strength"]), "2018-07-01  8 reps") and Str.contains(stride_human!(ctx.bin, ctx.home, ["strength"]), "2018-07-04  12 reps"))?
		check!("every month with tonnage carries it per session that lifted a weight, and a month whose sessions lifted none says it has no such figure", strjq!(ctx, ["strength"], "[.data.monthly[] | select(.tonnage_known)] | (length > 0) and all(.[]; if .lifted > 0 then .tonnage_per_session_known and (((.tonnage_per_session_kg * .lifted - .tonnage_kg) | fabs) < 0.001) else (.tonnage_per_session_known | not) end)") == "true")?
		# a month of one loaded session and one of bodyweight sets counts one
		# session that lifted under its two with sets
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (9790,'loaded','WeightTraining','2017-03-06T07:00:00Z',2700,0),(9791,'bodyweight','WeightTraining','2017-03-08T07:00:00Z',2700,0); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9790, 0, 'Goblet Squat', 3, 8, 16.0, 'strava'), (9791, 0, 'Push Up', 3, 10, 0, 'strava');")
		check!("...a session of bodyweight sets has sets but lifted nothing, so it is not counted under the tonnage per session", strjq!(ctx, ["strength"], "[.data.monthly[] | select(.month == \"2017-03\") | [.covered, .lifted]] | tojson") == "[[2,1]]")?
		_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id IN (9790, 9791); DELETE FROM activities WHERE id IN (9790, 9791);")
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
		# the day's only rep set ran to 12 reps, the ceiling an estimate is made
		# to and past the 10 the accuracy studies advise, so its estimate is
		# flagged an approximation; a hold has no rep count at all
		check!("a 12-rep day carries a one-rep max flagged approximate, and a hold day none, flagged rather than 0 as a reading", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Curl\") | .points[] | select(.date == \"2018-07-10\") | [.e1rm_known, (.e1rm_kg * 1000 | round), .e1rm_reps, .e1rm_approx]] | tojson") == "[[true,15820,12,true],[false,0,0,false]]")?
		# per-side reps, as the app writes them: a lunge at 8 a side is stored as
		# 16 reps for tonnage and estimated on one side's 8 (20 lb is 9.072 kg,
		# Epley at 8 adds 8/30: 11.491 kg); swings at 15 a set pass the ceiling
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9727, 'per-side lift', 'WeightTraining', '2018-07-20T07:00:00Z', 3600, 0); INSERT OR REPLACE INTO strength_notes (activity_id, description) VALUES (9727, 'Lunge' || char(10) || '3 × 8 reps/side • 20 lbs/side' || char(10) || 'Kettlebell Swing' || char(10) || '3 × 15 • 35 lbs');")
		_ = sh!("printf '[]' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
		check!("a per-side set is stored with both sides' reps and the flag, a plain one without", Str.trim(sql!(ctx.db, "SELECT group_concat(exercise || ':' || sets || 'x' || reps || ':' || per_side, '|') FROM (SELECT * FROM strength_sets WHERE activity_id = 9727 ORDER BY ordinal);")) == "Lunge:3x16:1|Kettlebell Swing:3x15:0")?
		check!("...and its one-rep max is estimated on one side's reps, while sets past 12 reps give none", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Lunge\" or .exercise == \"Kettlebell Swing\") | .points[] | select(.date == \"2018-07-20\") | [.e1rm_known, (.e1rm_kg * 1000 | round), .e1rm_reps, .total_reps]] | tojson") == "[[false,0,0,45],[true,11491,8,48]]")?
		check!("...its top set reads as logged, one side's 8 marked per side, beside a plain 15", strjq!(ctx, ["strength"], "[.data.exercises[] | select(.exercise == \"Lunge\" or .exercise == \"Kettlebell Swing\") | .points[] | select(.date == \"2018-07-20\") | [.top_reps, .top_per_side]] | tojson") == "[[15,false],[8,true]]")?
		_ = sql!(ctx.db, "DELETE FROM strength_notes WHERE activity_id = 9727;")
		_ = sh!("printf '[]' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - >/dev/null")
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 9727;")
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
		claimed = Str.trim(sh!("printf '%s' '${claim}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '[(.data.imported[] | \"\\(.activity_id):imported\"), (.data.skipped[] | \"\\(.activity_id):\\(.reason_code)\")]'"))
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
		check!("a workout with unreadable sets lands its readable one and names each set it left out", Str.trim(sh!("printf '%s' '${partial}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[{\"activity_id\":9715,\"dropped\":[{\"exercise\":\"Curl\",\"reason_code\":\"unknown_weight_unit\",\"set\":2},{\"exercise\":\"Plank\",\"reason_code\":\"bad_duration\",\"set\":3}],\"rows\":1,\"sets\":1,\"zeroed\":[]}],\"skipped\":[]}")?
		check!("...and the human answer says so too, in the singular where it is one", Str.trim(sh!("printf '%s' '${partial}' | HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' strength import -")) == "imported 9715: 1 row, 1 set\n  left out set 2 (Curl): unknown_weight_unit\n  left out set 3 (Plank): bad_duration")?
		# one batch holding every way a workout can fail beside one that lands: a
		# bare-number id with a null weight (lands), a non-object, a workout whose
		# every set is unreadable, a Ride, and a second workout for the first id
		mixed = "[{\"activity_id\":9719,\"exercise_sets\":[{\"exercise_name\":\"Deadlift\",\"weight\":null,\"reps\":{\"value\":\"5\"}}]},42,{\"activity_id\":\"9716\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"8-10\"}}]},{\"activity_id\":\"9718\",\"exercise_sets\":[{\"exercise_name\":\"Curl\",\"reps\":{\"value\":\"10\"}}]},{\"activity_id\":\"9719\",\"exercise_sets\":[{\"exercise_name\":\"Squat\",\"reps\":{\"value\":\"5\"}}]}]"
		check!("one bad workout costs only itself: the good one lands and each other names its reason", Str.trim(sh!("printf '%s' '${mixed}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' strength import - | jq -c '.data'")) == "{\"imported\":[{\"activity_id\":9719,\"dropped\":[],\"rows\":1,\"sets\":1,\"zeroed\":[]}],\"skipped\":[{\"activity_id\":\"\",\"dropped\":[],\"reason_code\":\"undecodable_workout\"},{\"activity_id\":\"9716\",\"dropped\":[{\"exercise\":\"Curl\",\"reason_code\":\"bad_reps\",\"set\":1}],\"reason_code\":\"no_usable_sets\"},{\"activity_id\":\"9718\",\"dropped\":[],\"reason_code\":\"not_strength\"},{\"activity_id\":\"9719\",\"dropped\":[],\"reason_code\":\"duplicate_activity\"}]}")?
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
		shares! = |_| [strjq!(ctx, ["summary"], ".data.last_7d.easy_pct"), strjq!(ctx, ["compare", "7d"], ".data.current.easy_pct"), strjq!(ctx, ["season"], ".data.blocks | max_by(.end_date) | .easy_pct")]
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
		check!("...and a fractional RPE still works", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "7.5"]), "\"activity_id\":301"))?
		check!("rate confirms", Str.contains(stride!(ctx.bin, ctx.home, ["rate", "301", "7"]), "\"activity_id\":301"))?
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("45min @ RPE 7 => session_rpe 52.5", Str.trim(sql!(ctx.db, "SELECT load_model || '|' || ROUND(tss, 1) FROM activity_metrics WHERE activity_id=301;")) == "session_rpe|52.5")?
		# a rated session's score is session-RPE load, not TSS, and its line says so
		act301 = stride_human!(ctx.bin, ctx.home, ["activity", "301"])
		check!("a rated session's load line says load, never TSS", Str.contains(act301, "load   53 load") and !(Str.contains(act301, "TSS")))?
		check!("rate's payload conforms to its schema", validate_schema!(ctx, "rate 301 5", "rate") == "")?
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
		cmp_raw = stride!(ctx.bin, ctx.home, ["compare", "7d"])
		check!("compare period 7d", Str.contains(cmp_raw, "\"period\":\"7d\""))?
		check!("compare 28d names its window", Str.contains(stride!(ctx.bin, ctx.home, ["compare", "28d"]), "\"period\":\"28d\""))?
		check!("compare current has >=1 session", sfloat(strjq!(ctx, ["compare", "7d"], ".data.current.sessions")) >= 1.0)?
		check!("compare exposes a prior window", is_nonempty(strjq!(ctx, ["compare", "7d"], ".data.prior.sessions")))?
		check!("compare current carries all metric fields", strjq!(ctx, ["compare", "7d"], ".data.current | [has(\"load\"),has(\"sessions\"),has(\"hard_s\"),has(\"easy_pct\"),has(\"ctl\"),(.polarization_known | type == \"boolean\")] | all") == "true")?
		check!("compare prior carries all metric fields", strjq!(ctx, ["compare", "7d"], ".data.prior | [has(\"load\"),has(\"sessions\"),has(\"hard_s\"),has(\"easy_pct\"),has(\"ctl\"),(.polarization_known | type == \"boolean\")] | all") == "true")?
		check!("compare rejects unknown period", Str.contains(stride!(ctx.bin, ctx.home, ["compare", "year"]), "bad_period"))?
		# polarization_known derives from the window's intensity seconds (the
		# activity_intensity view's split, from zone seconds or the power/pace
		# split), so it must FLIP in both directions - pinning only one value would
		# also pass a discriminator hardcoded to it, which is the dishonest-zero bug
		# returning silently. The probe seeds its OWN zone-bearing session (the
		# fixture's window is not trusted to carry zone seconds), proves the flag
		# lit, zeroes every zone and split column, proves it dark, restores, proves
		# it lit again, and deletes what it seeded. compare only READS
		# activity_metrics, so the restore below is sufficient - ON THE PASSING
		# PATH. A failing check!'s ? returns before the restore runs, so a red run
		# leaves every zone and split column zeroed and the seed in place, and later
		# zone checks cascade: read the FIRST failure, not the pile behind it.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9602,'zone probe ride','Ride','${ctx.today}T04:00:00Z',3600,30000,0);")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,tss,ftp_used,z2_s,metrics_rev) VALUES (9602,40.0,190.0,1200,1);")
		check!("polarization_known lights when the window holds zone seconds", strjq!(ctx, ["compare", "7d"], ".data.current.polarization_known") == "true")?
		_ = sql!(ctx.db, "CREATE TABLE zsave AS SELECT activity_id, z1_s, z2_s, z3_s, z4_s, z5_s, pi_easy_s, pi_moderate_s, pi_hard_s FROM activity_metrics;")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET z1_s=0, z2_s=0, z3_s=0, z4_s=0, z5_s=0, pi_easy_s=0, pi_moderate_s=0, pi_hard_s=0;")
		check!("compare discriminates a zoneless window (both sides false)", strjq!(ctx, ["compare", "7d"], "[.data.current.polarization_known, .data.prior.polarization_known] | all(. == false)") == "true")?
		_ = sql!(ctx.db, "UPDATE activity_metrics SET z1_s=(SELECT z1_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z2_s=(SELECT z2_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z3_s=(SELECT z3_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z4_s=(SELECT z4_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), z5_s=(SELECT z5_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), pi_easy_s=(SELECT pi_easy_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), pi_moderate_s=(SELECT pi_moderate_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id), pi_hard_s=(SELECT pi_hard_s FROM zsave WHERE zsave.activity_id=activity_metrics.activity_id);")
		_ = sql!(ctx.db, "DROP TABLE zsave;")
		check!("polarization_known lights back up once the zone seconds return", strjq!(ctx, ["compare", "7d"], ".data.current.polarization_known") == "true")?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9602; DELETE FROM activities WHERE id = 9602;")
		Ok({})
	}
}
