# Offline checks of indoor and pool sessions and of progress.

import E2eKit exposing [Ctx, check!, check_near!, int_seq, is_nonempty, need, seed_hr_stream!, seed_interval_stream!, seed_pool_swim_stream!, seed_power_hr_stream!, seed_power_stream!, seed_ramp_stream!, seed_ride!, sfloat, sh!, sql!, stride!, stride_human!, strjq!, validate_schema!]
import E2eReports exposing [gate_home!, gate_session!]

E2eProgress :: [].{
	# ── where a session was recorded (Sports.setting): Strava's trainer flag, 1 on
	# a machine, 0 not, NULL when the list did not send it. Each case runs in a
	# home of its own with the threshold gate's zones and sessions: 1500 s at 1 Hz,
	# so a session's 20-minute best is its steady level and the threshold that
	# derives is 0.95 of the highest one. No session carries heart rate unless
	# its case says so, so every power window derives, and a run window derives
	# beside easy runs (Thresholds.pace_contrast).
	b_indoor! : Ctx => Try({}, _)
	b_indoor! = |ctx| {
		val! = |db, col, id| Str.trim(sql!(db, "SELECT COALESCE(CAST(${col} AS TEXT), 'null') FROM activity_metrics WHERE activity_id = ${I64.to_str(id)};"))
		flag! = |db, ids, v| sql!(db, "UPDATE activities SET trainer = ${v} WHERE id IN (${ids});")
		# ── treadmill runs form a speed population of their own
		# (Sports.indoor_run): road runs at 2 and 3 m/s set the road threshold
		# (2.85 m/s); treadmill runs at 2, 2 and 4 m/s store their own speed bests
		# and set their own (3.8 m/s), which neither raises the road's nor is
		# lowered by it; a run listed without the flag counts as the road runs do
		run = gate_home!(ctx.bin)?
		_ = gate_session!(run.db, 9698, "Run", "2026-02-26", 0, 2, 0)
		_ = gate_session!(run.db, 9699, "Run", "2026-02-28", 0, 2, 0)
		_ = gate_session!(run.db, 9701, "Run", "2026-03-02", 0, 3, 0)
		_ = gate_session!(run.db, 9702, "Run", "2026-03-04", 0, 3, 0)
		_ = gate_session!(run.db, 9705, "Run", "2026-03-01", 0, 2, 0)
		_ = gate_session!(run.db, 9706, "Run", "2026-03-03", 0, 2, 0)
		_ = gate_session!(run.db, 9707, "Run", "2026-03-05", 0, 2, 0)
		_ = gate_session!(run.db, 9703, "Run", "2026-03-06", 0, 4, 0)
		_ = flag!(run.db, "9698, 9699, 9701, 9702", "0")
		_ = flag!(run.db, "9703, 9705, 9706, 9707", "1")
		_ = stride!(ctx.bin, run.home, ["analyze"])
		check!("a treadmill run stores its speed best for the treadmill runs (${val!(run.db, "ROUND(best_20min_speed, 3)", 9703)})", val!(run.db, "ROUND(best_20min_speed, 3)", 9703) == "4.0" and val!(run.db, "ROUND(best_300s_speed, 3)", 9703) == "4.0")?
		check!("...is scored on pace against the threshold the treadmill runs set (${val!(run.db, "ROUND(threshold_pace_used, 3)", 9703)})", val!(run.db, "ROUND(threshold_pace_used, 3)", 9703) == "3.8" and val!(run.db, "load_model", 9703) == "rtss")?
		check!("...and the road runs keep the threshold their own bests set (${val!(run.db, "ROUND(threshold_pace_used, 3)", 9702)})", val!(run.db, "ROUND(threshold_pace_used, 3)", 9702) == "2.85")?
		check!("a treadmill run whose own runs set no threshold yet is scored against the road's, labelled, rather than left unscored (${val!(run.db, "load_model", 9707)}, own ${val!(run.db, "ROUND(threshold_pace_used, 3)", 9707)}, road ${val!(run.db, "ROUND(pace_cross_used, 3)", 9707)})", val!(run.db, "load_model", 9707) == "rtss_cross_setting" and val!(run.db, "ROUND(threshold_pace_used, 3)", 9707) == "0.0" and val!(run.db, "ROUND(pace_cross_used, 3)", 9707) == "2.85")?
		_ = gate_session!(run.db, 9704, "Run", "2026-03-08", 0, 4, 0)
		_ = stride!(ctx.bin, run.home, ["analyze"])
		check!("a run listed without the indoor flag keeps its speed best, and it sets the road threshold (${val!(run.db, "ROUND(threshold_pace_used, 3)", 9704)})", val!(run.db, "ROUND(best_20min_speed, 3)", 9704) == "4.0" and val!(run.db, "ROUND(threshold_pace_used, 3)", 9704) == "3.8")?
		check!("...and the treadmill run's flag reaches the row it scored (${val!(run.db, "trainer_used", 9703)}/${val!(run.db, "trainer_used", 9704)})", val!(run.db, "trainer_used", 9703) == "1" and val!(run.db, "trainer_used", 9704) == "-1")?
		# a pace test reads the session's speed and sets the threshold of the
		# population it stores its bests for: one on a treadmill run is marked,
		# and sets the treadmill runs' threshold alone
		marked = Str.trim(sh!("HOME='${run.home}' STRIDE_FORMAT=json '${ctx.bin}' mark 9703 5k 2>/dev/null | jq -r '.error.code // \"marked\"'"))
		check!("a pace test on a treadmill run is marked (${marked})", marked == "marked" and Str.trim(sql!(run.db, "SELECT COUNT(*) FROM threshold_tests WHERE activity_id = 9703 AND signal = 'pace';")) == "1")?
		_ = sql!(run.db, "UPDATE threshold_tests SET value = 5.0 WHERE activity_id = 9703;")
		_ = stride!(ctx.bin, run.home, ["analyze"])
		check!("...sets the treadmill runs' threshold and leaves the road's (${val!(run.db, "ROUND(threshold_pace_used, 3)", 9703)}/${val!(run.db, "ROUND(threshold_pace_used, 3)", 9704)})", val!(run.db, "ROUND(threshold_pace_used, 3)", 9703) == "5.0" and val!(run.db, "ROUND(threshold_pace_used, 3)", 9704) == "3.8")?
		# a flag a later sync fills changes the row's input, and the next analyze
		# rescores it: the unknown run read as a treadmill joins the treadmill
		# runs, and the road curve no longer holds its best
		_ = flag!(run.db, "9704", "1")
		_ = stride!(ctx.bin, run.home, ["analyze"])
		top! = |setting| strjq!({ ..ctx, home: run.home }, ["pace-curve", "400", "Run", setting], "[.data.points[] | select(.dur_s == 1200) | .speed] | map(tostring) | join(\",\")")
		check!("...a flag filled in later moves it to the treadmill runs on the next analyze (${val!(run.db, "ROUND(threshold_pace_used, 3)", 9704)}, road ${top!("outdoor")}, treadmill ${top!("treadmill")})", val!(run.db, "ROUND(best_20min_speed, 3)", 9704) == "4.0" and val!(run.db, "ROUND(threshold_pace_used, 3)", 9704) == "5.0" and top!("outdoor") == "3" and top!("treadmill") == "4")?
		_ = sh!("rm -rf '${run.home}'")
		# ── one pace population per setting (Sports.pace_population), the one
		# analyze scores by and doctor reads: road runs at 2 and 3 m/s set the road
		# threshold (2.85 m/s), which trail runs at 4 m/s, a population of their
		# own, never raise; virtual runs at 2 and 4 m/s are treadmill runs, so a
		# treadmill run beside them is scored against the threshold they set
		# (3.8 m/s) rather than across the split. In a home of its own, a
		# treadmill run with heart rate whose population sets no threshold scores
		# from its heart rate, and one without from its pace against the road's.
		pop = gate_home!(ctx.bin)?
		List.for_each!([(9720, "Run", "2026-02-26", 2), (9721, "Run", "2026-02-28", 3), (9722, "TrailRun", "2026-02-27", 4), (9723, "TrailRun", "2026-03-01", 4), (9724, "VirtualRun", "2026-02-27", 2), (9725, "VirtualRun", "2026-03-01", 4), (9726, "Run", "2026-03-04", 4), (9727, "Run", "2026-03-03", 3)], |t| gate_session!(pop.db, t.0, t.1, t.2, 0, t.3, 0))
		_ = flag!(pop.db, "9720, 9721, 9722, 9723, 9727", "0")
		_ = flag!(pop.db, "9726", "1")
		_ = stride!(ctx.bin, pop.home, ["analyze"])
		check!("a road run is scored against the road runs' threshold, which trail runs never raise (${val!(pop.db, "ROUND(threshold_pace_used, 3)", 9727)})", val!(pop.db, "ROUND(threshold_pace_used, 3)", 9727) == "2.85")?
		check!("...and a treadmill run against the threshold the virtual runs beside it set, on their own population (${val!(pop.db, "load_model", 9726)}, ${val!(pop.db, "ROUND(threshold_pace_used, 3)", 9726)})", val!(pop.db, "load_model", 9726) == "rtss" and val!(pop.db, "ROUND(threshold_pace_used, 3)", 9726) == "3.8")?
		_ = sh!("rm -rf '${pop.home}'")
		hr = gate_home!(ctx.bin)?
		List.for_each!([(9730, "2026-02-26", 2, 0), (9731, "2026-02-28", 3, 0), (9732, "2026-03-02", 2, 150), (9733, "2026-03-02", 2, 0)], |t| gate_session!(hr.db, t.0, "Run", t.1, 0, t.2, t.3))
		_ = flag!(hr.db, "9730, 9731", "0")
		_ = flag!(hr.db, "9732, 9733", "1")
		_ = stride!(ctx.bin, hr.home, ["analyze"])
		check!("a treadmill run with heart rate whose own runs set no threshold scores from its heart rate, the rung above the cross-setting pace (${val!(hr.db, "load_model", 9732)}, road ${val!(hr.db, "ROUND(pace_cross_used, 3)", 9732)})", List.contains(["hr_zones", "hr_avg"], val!(hr.db, "load_model", 9732)) and val!(hr.db, "ROUND(pace_cross_used, 3)", 9732) == "2.85")?
		check!("...and one without heart rate from its pace against the road's, labelled (${val!(hr.db, "load_model", 9733)})", val!(hr.db, "load_model", 9733) == "rtss_cross_setting")?
		_ = sh!("rm -rf '${hr.home}'")
		# ── every block of a speed curve reads one population: road runs at 3 m/s
		# and treadmill runs at 4 m/s, each with heart rate under zone 3 that
		# falls 5 bpm from the 60 to 30 days before today to the last 30, the
		# last road run 15 days ago and the last treadmill run 8. Each curve's
		# bests, threshold reason, efficiency, durability, the effort behind its
		# bests and the count across the split are its own population's, so a
		# block that read the other population fails its line here.
		split = gate_home!(ctx.bin)?
		sctx = { ..ctx, home: split.home, db: split.db }
		days_ago! = |n| Str.trim(sql!(split.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		List.for_each!([(9741, 50, 3, 140), (9742, 45, 3, 140), (9743, 20, 3, 135), (9744, 15, 3, 135), (9745, 48, 4, 150), (9746, 43, 4, 150), (9747, 18, 4, 145), (9748, 8, 4, 145)], |t| gate_session!(split.db, t.0, "Run", days_ago!(t.1), 0, t.2, t.3))
		_ = flag!(split.db, "9741, 9742, 9743, 9744", "0")
		_ = flag!(split.db, "9745, 9746, 9747, 9748", "1")
		_ = stride!(ctx.bin, split.home, ["analyze"])
		_ = sql!(split.db, "UPDATE activity_metrics SET after_30min_1200s_speed = 2.9 WHERE activity_id = 9744; UPDATE activity_metrics SET after_30min_1200s_speed = 3.9 WHERE activity_id = 9748;")
		blocks = "[.data.sport, .data.setting, (.data.points[] | select(.dur_s == 1200) | .speed), .data.threshold_reason_code, (.data.threshold_reason | test(\"5:33\")), (.data.threshold_reason | test(\"4:10\")), .data.efficiency.setting, (.data.efficiency.early * 100 | round), .data.bests_effort.now.sessions, (.data.durability[] | select(.threshold_s == 1800 and .dur_s == 1200) | .after_speed), .data.other_setting_sessions, .data.split_note] | map(tostring) | join(\"|\")"
		road = strjq!(sctx, ["pace-curve", "30", "Run"], blocks)
		tread = strjq!(sctx, ["pace-curve", "30", "Run", "treadmill"], blocks)
		check!("the road runs' curve reads the road runs in every block (${road})", road == "Run|outdoor|3|none_hard|true|false||129|2|2.9|2|")?
		check!("...and the treadmill runs' curve the treadmill runs in every block (${tread})", tread == "Run|treadmill|4|none_hard|false|true|indoor|160|2|3.9|2|")?
		conforms! = |schema, args| Str.trim(sh!("HOME='${split.home}' STRIDE_FORMAT=json '${ctx.bin}' ${args} | jq '.data' | jq -r --slurpfile schema schemas/v4/${schema}.json -f tools/validate.jq 2>&1")) == ""
		check!("...both conforming to their schema", conforms!("pace_curve", "pace-curve 30 Run") and conforms!("pace_curve", "pace-curve 30 Run treadmill"))?
		empty_road = strjq!(sctx, ["pace-curve", "10", "Run"], "[(.data.points | length), .data.other_setting_sessions, .data.split_note] | map(tostring) | join(\"|\")")
		check!("a window whose runs were all on the treadmill says so on the road curve and names the curve that draws them (${empty_road})", empty_road == "0|1|the last 10 days hold 1 session with a pace best, on a treadmill, whose pace stride keeps apart, so the running curve has none; `stride pace-curve 10 Run treadmill` draws theirs" and Str.contains(stride_human!(ctx.bin, split.home, ["pace-curve", "10", "Run"]), "so the running curve has none"))?
		rows! = || strjq!(sctx, ["doctor"], "[.data.areas[] | select(.area == \"THRESHOLDS\") | .items[] | \"\\(.label):\\(.reason_code)\"] | join(\",\")")
		check!("doctor gives the treadmill runs a threshold row of their own beside running's (${rows!()})", rows!() == "running:none_hard,treadmill running:none_hard" and conforms!("doctor", "doctor"))?
		_ = sql!(split.db, "UPDATE activities SET start_local = date('now', '-100 days') || 'T09:00:00Z' WHERE id IN (9741, 9742, 9743, 9744);")
		_ = stride!(ctx.bin, split.home, ["analyze"])
		check!("...and once every run of its 60 days is on the treadmill, running's row names the split (${rows!()})", rows!() == "running:other_setting,treadmill running:none_hard" and strjq!(sctx, ["pace-curve", "30", "Run"], ".data.threshold_reason_code") == "other_setting")?
		_ = sh!("rm -rf '${split.home}'")
		# ── race distances (core Races, ReportRaces): a run at 4 m/s, 6 km in
		# 1500 s with heart rate above zone 3 throughout, holds its own 1 km,
		# mile and 5 km, each hard by its own heart rate, so it predicts the
		# 10 km from its 5 km of 1250 s by Riegel's exponents, 2588 to 2643 s,
		# and nothing further; an easy run at 3 m/s beside it holds slower
		# bests, and a treadmill run at 5 m/s stays on the treadmill's curve.
		# Judged easy, the same bests predict nothing and say why; judged by no
		# heart rate, they say that.
		races = gate_home!(ctx.bin)?
		rctx = { ..ctx, home: races.home, db: races.db }
		race_day! = |n| Str.trim(sql!(races.db, "SELECT date('now', '-${U64.to_str(n)} days');"))
		_ = gate_session!(races.db, 9751, "Run", race_day!(10), 0, 4, 170)
		_ = gate_session!(races.db, 9752, "Run", race_day!(5), 0, 3, 130)
		_ = gate_session!(races.db, 9753, "Run", race_day!(7), 0, 5, 170)
		_ = sql!(races.db, "UPDATE activities SET trainer = CASE WHEN id = 9753 THEN 1 ELSE 0 END WHERE id IN (9751, 9752, 9753);")
		_ = stride!(ctx.bin, races.home, ["analyze"])
		race_q = "[.data.race_bests[] | \"\\(.distance):\\(.status):\\(.secs | round):\\(.activity_id):\\(.hard):\\(.run_m | round)\"] | join(\",\")"
		race_line = strjq!(rctx, ["pace-curve", "30", "Run"], race_q)
		check!("a run's race distances are its fastest time over each, beside the run it lies in (${race_line})", race_line == "1k:timed:250:9751:true:6000,mile:timed:402:9751:true:6000,5k:timed:1250:9751:true:6000,10k:not_run:0:0:false:0,half:not_run:0:0:false:0,marathon:not_run:0:0:false:0")?
		belt = strjq!(rctx, ["pace-curve", "30", "Run", "treadmill"], "[.data.race_bests[] | select(.known) | \"\\(.distance):\\(.secs | round):\\(.activity_id)\"] | join(\",\")")
		check!("...a treadmill run's are its setting's alone (${belt})", belt == "1k:200:9753,mile:322:9753,5k:1000:9753")?
		predicted = strjq!(rctx, ["pace-curve", "30", "Run"], "([.data.race_predictions[] | \"\\(.distance):\\(.from_distance):\\(.fast_s | round):\\(.slow_s | round):\\(.reads_fast)\"] | join(\",\")) + \"|\" + .data.race_reason_code")
		race_conforms! = || Str.trim(sh!("HOME='${races.home}' STRIDE_FORMAT=json '${ctx.bin}' pace-curve 30 Run | jq '.data' | jq -r --slurpfile schema schemas/v4/pace_curve.json -f tools/validate.jq 2>&1")) == ""
		check!("...and its hard 5 km predicts the 10 km over Riegel's range and nothing further (${predicted})", predicted == "10k:5k:2588:2643:false|" and race_conforms!())?
		_ = sql!(races.db, "UPDATE activity_metrics SET race_1k_z4_s = 0, race_mile_z4_s = 0, race_5k_z4_s = 0 WHERE activity_id = 9751;")
		judged_easy = strjq!(rctx, ["pace-curve", "30", "Run"], "[(.data.race_predictions | length), .data.race_reason_code] | map(tostring) | join(\"|\")")
		race_screen = stride_human!(ctx.bin, races.home, ["pace-curve", "30", "Run"])
		check!("...bests heart rate judged easy predict nothing, and the screen says why and names the distances not run (${judged_easy})", judged_easy == "0|no_hard_best" and Str.contains(race_screen, "no prediction: heart rate judged every run") and Str.contains(race_screen, "not run") and race_conforms!())?
		_ = sql!(races.db, "UPDATE activity_metrics SET race_1k_z4_s = NULL, race_mile_z4_s = NULL, race_5k_z4_s = NULL;")
		check!("...and bests no heart rate judged say that", strjq!(rctx, ["pace-curve", "30", "Run"], ".data.race_reason_code") == "unjudged")?
		_ = sql!(races.db, "UPDATE activity_metrics SET race_read = NULL, race_1k_s = NULL, race_mile_s = NULL, race_5k_s = NULL WHERE activity_id IN (9751, 9752);")
		unread = strjq!(rctx, ["pace-curve", "30", "Run"], "[(.data.race_bests[] | select(.distance == \"5k\") | .status), .data.race_reason_code] | join(\"|\")")
		check!("...runs analyze has not read for them are not scored yet, not unrun (${unread})", unread == "not_scored|not_scored")?
		check!("...while a ride's curve carries no race distances", strjq!(rctx, ["pace-curve", "30", "Ride"], "[(.data.race_bests | length), .data.race_reason_code] | map(tostring) | join(\"|\")") == "0|not_running")?
		_ = sh!("rm -rf '${races.home}'")
		# ── rows: erg rows at 240 W with a 4 m/s distance, rows on the water at
		# 200 W on their oarlocks with a 3 m/s distance, and a row listed without
		# the flag at 200 W and no distance. Two erg rows record both signals,
		# fewer than the scale needs, so they score and set their bests on the
		# Concept2 watts of 4 m/s (179.2 W) and the erg population derives 170 W
		# from them alone; the unflagged row records watts and no distance while
		# rows with a speed series exist, so it sets no best, scores on its watts
		# against 170 W labelled unverified, and its threshold speed is the speed
		# whose Concept2 watts are that FTP, 3.930 m/s. The water population
		# derives 190 W and no threshold speed.
		row = gate_home!(ctx.bin)?
		_ = gate_session!(row.db, 9711, "Rowing", "2026-03-02", 240, 4, 0)
		_ = gate_session!(row.db, 9712, "Rowing", "2026-03-04", 240, 4, 0)
		_ = gate_session!(row.db, 9713, "Rowing", "2026-03-06", 200, 3, 0)
		_ = gate_session!(row.db, 9714, "Rowing", "2026-03-08", 200, 3, 0)
		_ = gate_session!(row.db, 9715, "Rowing", "2026-03-10", 200, 0, 0)
		_ = flag!(row.db, "9711, 9712", "1")
		_ = flag!(row.db, "9713, 9714", "0")
		_ = stride!(ctx.bin, row.home, ["analyze"])
		check!("rows on the water form their own power population (${val!(row.db, "CAST(ftp_used AS INTEGER)", 9714)} W), apart from the erg's (${val!(row.db, "CAST(ftp_used AS INTEGER)", 9712)} W)", val!(row.db, "CAST(ftp_used AS INTEGER)", 9713) == "190" and val!(row.db, "CAST(ftp_used AS INTEGER)", 9714) == "190" and val!(row.db, "CAST(ftp_used AS INTEGER)", 9712) == "170")?
		check!("...a row on the water has no threshold speed and no speed best, and scores on its power", val!(row.db, "ROUND(threshold_pace_used, 3)", 9714) == "0.0" and val!(row.db, "best_20min_speed", 9714) == "null" and val!(row.db, "load_model", 9714) == "power_stream")?
		check!("...and a row listed without the flag and no distance is scored as an unverified erg row against the pace rows' FTP (${val!(row.db, "load_model", 9715)}, ${val!(row.db, "CAST(ftp_used AS INTEGER)", 9715)} W, ${val!(row.db, "ROUND(threshold_pace_used, 3)", 9715)} m/s, best ${val!(row.db, "best_20min_w", 9715)})", val!(row.db, "load_model", 9715) == "erg_unverified" and val!(row.db, "CAST(ftp_used AS INTEGER)", 9715) == "170" and val!(row.db, "ROUND(threshold_pace_used, 3)", 9715) == "3.93" and val!(row.db, "best_20min_w", 9715) == "null")?
		_ = sh!("rm -rf '${row.home}'")
		# ── an erg history before its scale is known: three rows from an erg
		# whose watts read 1.095 times Concept2's formula (196 W at 4 m/s) and
		# fifty rows of the same effort with distance alone. Fewer than five rows
		# record both signals, so every row scores and sets its bests on the
		# Concept2 watts of its pace, and the rows with watts score as the rows
		# without them do; read on their watts they would set the FTP 9.5% high
		# and score the pace-only rows at 0.83 of them.
		pm5 = gate_home!(ctx.bin)?
		day_of = |k| if (k < 31) "2026-03-${if (k < 9) "0" else ""}${U64.to_str(k + 1)}" else "2026-04-${if (k < 40) "0" else ""}${U64.to_str(k - 30)}"
		List.for_each!(int_seq(53), |k| gate_session!(pm5.db, 9900 + k.to_i64_wrap(), "Rowing", day_of(k), if (k % 18 == 0) 196 else 0, 4, 0))
		_ = sql!(pm5.db, "UPDATE activities SET trainer = 1 WHERE id BETWEEN 9900 AND 9952;")
		_ = stride!(ctx.bin, pm5.home, ["analyze"])
		pm5_ratio = Str.trim(sql!(pm5.db, "SELECT printf('%.3f', (SELECT AVG(tss) FROM activity_metrics WHERE activity_id BETWEEN 9900 AND 9952 AND (activity_id - 9900) % 18 <> 0 AND ftp_used > 0) / (SELECT AVG(tss) FROM activity_metrics WHERE activity_id BETWEEN 9900 AND 9952 AND (activity_id - 9900) % 18 = 0 AND ftp_used > 0)) || '/' || (SELECT group_concat(DISTINCT load_model) FROM activity_metrics WHERE activity_id BETWEEN 9900 AND 9952 AND ftp_used > 0) || '/' || (SELECT COUNT(*) FROM activity_metrics WHERE activity_id BETWEEN 9900 AND 9952 AND erg_scale IS NOT NULL);"))
		check!("with three rows of an erg's watts and fifty of its pace, every row scores on Concept2 watts and the pace-only rows score as the rows with watts do (${pm5_ratio})", pm5_ratio == "1.000/erg_pace/0")?
		_ = sh!("rm -rf '${pm5.home}'")
		# ── the erg scale's settle pass: six rows of an erg that records both
		# watts (196 W) and a 4 m/s distance. The first passes score them before
		# any ratio is stored, so none carries a scale; once their ratios land the
		# scale is known, every row is marked for rescoring and scored again. The
		# count is of distinct activities, 6, on the JSON and the human screen
		# alike; deleting the metrics rows puts the history back where the first
		# run found it.
		settle = gate_home!(ctx.bin)?
		List.for_each!(int_seq(6), |k| gate_session!(settle.db, 9980 + k.to_i64_wrap(), "Rowing", "2026-03-0${U64.to_str(k + 1)}", 196, 4, 0))
		_ = flag!(settle.db, "9980, 9981, 9982, 9983, 9984, 9985", "1")
		settle_json = strjq!({ ..ctx, home: settle.home }, ["analyze"], ".data.computed")
		settle_scaled = Str.trim(sql!(settle.db, "SELECT COUNT(*) FROM activity_metrics WHERE activity_id BETWEEN 9980 AND 9985 AND erg_scale > 0;"))
		_ = sql!(settle.db, "DELETE FROM activity_metrics;")
		settle_human = stride_human!(ctx.bin, settle.home, ["analyze"])
		check!("an analyze whose erg scale settles rescores every row and counts each activity once (computed ${settle_json}, ${settle_scaled} rows scaled)", settle_json == "6" and settle_scaled == "6" and Str.contains(settle_human, "computed metrics for 6 activities"))?
		_ = sh!("rm -rf '${settle.home}'")
		# ── watts alone beside pace alone, before the scale is known: three rows
		# of an erg's watts with no distance (196 W) and ten of the same effort
		# with distance alone (4 m/s). No row records both, so the FTP comes from
		# the pace rows alone (0.95 of 179.2 W, 170 W); the watts rows score on
		# their watts against it, set no best and are labelled unverified, and
		# doctor counts them.
		wo = gate_home!(ctx.bin)?
		List.for_each!(int_seq(13), |k| gate_session!(wo.db, 9960 + k.to_i64_wrap(), "Rowing", "2026-03-${if (k < 9) "0" else ""}${U64.to_str(k + 1)}", if (k % 4 == 0 and k < 12) 196 else 0, if (k % 4 == 0 and k < 12) 0 else 4, 0))
		_ = sql!(wo.db, "UPDATE activities SET trainer = 1 WHERE id BETWEEN 9960 AND 9972;")
		_ = stride!(ctx.bin, wo.home, ["analyze"])
		wo_got = Str.trim(sql!(wo.db, "SELECT (SELECT group_concat(DISTINCT load_model) FROM activity_metrics WHERE activity_id IN (9960, 9964, 9968) AND ftp_used > 0) || '/' || (SELECT COUNT(*) FROM activity_metrics WHERE activity_id IN (9960, 9964, 9968) AND best_20min_w IS NULL) || '/' || (SELECT group_concat(DISTINCT load_model) FROM activity_metrics WHERE activity_id BETWEEN 9960 AND 9972 AND activity_id NOT IN (9960, 9964, 9968) AND ftp_used > 0) || '/' || (SELECT group_concat(DISTINCT CAST(ftp_used AS INTEGER)) FROM activity_metrics WHERE activity_id BETWEEN 9960 AND 9972 AND ftp_used > 0);"))
		wo_doctor = strjq!({ ..ctx, home: wo.home }, ["doctor"], "[.data.scored_by[] | select(.model==\"erg_unverified\") | .n] | add // 0")
		check!("with watts-only and pace-only erg rows and no scale, the FTP is the pace rows' and the watts rows are scored unverified, counted by doctor (${wo_got}, ${wo_doctor})", wo_got == "erg_unverified/3/erg_pace/170" and wo_doctor == "3")?
		_ = sh!("rm -rf '${wo.home}'")
		# ── rides inside today's 60 days: an indoor class posted as Ride at 200 W
		# with a virtual 9 m/s, a road ride at 180 W and 6 m/s, a virtual ride the
		# flag calls outdoor at 10 m/s, and a ride listed without the flag at 170 W.
		# Only the road ride's speed is a speed number, and the FTP (190 W) is the
		# indoor class's
		ride = gate_home!(ctx.bin)?
		ago! = |n| Str.trim(sh!("date -u -v-${n}d +%F 2>/dev/null || date -u -d '-${n} days' +%F"))
		_ = gate_session!(ride.db, 9721, "Ride", ago!("12"), 200, 9, 0)
		_ = gate_session!(ride.db, 9722, "Ride", ago!("10"), 180, 6, 0)
		_ = gate_session!(ride.db, 9723, "VirtualRide", ago!("8"), 0, 10, 0)
		_ = gate_session!(ride.db, 9724, "Ride", ago!("6"), 170, 0, 0)
		_ = flag!(ride.db, "9721", "1")
		_ = flag!(ride.db, "9722, 9723", "0")
		_ = stride!(ctx.bin, ride.home, ["analyze"])
		speeds = Str.trim(sql!(ride.db, "SELECT group_concat(activity_id || ':' || CAST(ROUND(speed) AS INTEGER), ',') FROM (SELECT activity_id, speed FROM activity_pace_ladder WHERE rung = '20min' ORDER BY activity_id);"))
		check!("an indoor ride's virtual speed and a virtual ride's are in no speed number, a road ride's is (${speeds})", speeds == "9722:6")?
		set_json! = |cmd, path| Str.trim(sh!("HOME='${ride.home}' STRIDE_FORMAT=json '${ctx.bin}' ${cmd} 2>/dev/null | jq -c '${path} | [.set_by, .indoor, .outdoor, .unknown]'"))
		check!("power-curve says the FTP was set indoors, beside the window's rides by setting (${set_json!("power-curve 90 Ride", ".data.ftp_setting")})", set_json!("power-curve 90 Ride", ".data.ftp_setting") == "[\"indoor\",1,1,1]")?
		check!("...summary says the same of its estimate (${set_json!("summary", ".data.ftp.ftp_setting")})", set_json!("summary", ".data.ftp.ftp_setting") == "[\"indoor\",1,1,1]")?
		check!("...and so does doctor (${set_json!("doctor", ".data.ftp_setting")})", set_json!("doctor", ".data.ftp_setting") == "[\"indoor\",1,1,1]")?
		check!("...and the human summary says it under the FTP", Str.contains(stride_human!(ctx.bin, ride.home, ["summary"]), "set indoors · 20-min bests in the window: 1 indoor, 1 outdoor, 1 unflagged"))?
		# a road ride above the class moves the FTP outdoors
		_ = gate_session!(ride.db, 9725, "Ride", ago!("4"), 220, 6, 0)
		_ = flag!(ride.db, "9725", "0")
		_ = stride!(ctx.bin, ride.home, ["analyze"])
		check!("...and a road ride above the class sets it outdoors (${set_json!("power-curve 90 Ride", ".data.ftp_setting")})", set_json!("power-curve 90 Ride", ".data.ftp_setting") == "[\"outdoor\",1,2,1]")?
		# a marked test tied with the derivation in whole watts sets the FTP on
		# every surface: 0.95 x 220 W is 209 W, and the test says 209 W
		_ = sql!(ride.db, "INSERT INTO threshold_tests (activity_id, kind, signal, value, marked_at) VALUES (9721, 'ftp20', 'power', 209.0, '2026-12-01T00:00:00Z');")
		tie_pc = Str.trim(sh!("HOME='${ride.home}' STRIDE_FORMAT=json '${ctx.bin}' power-curve 90 Ride 2>/dev/null | jq -c '[.data.ftp_source, .data.ftp_setting.set_by]'"))
		tie_su = Str.trim(sh!("HOME='${ride.home}' STRIDE_FORMAT=json '${ctx.bin}' summary 2>/dev/null | jq -c '[.data.ftp.source, .data.ftp.ftp_setting.set_by]'"))
		tie_dr = Str.trim(sh!("HOME='${ride.home}' STRIDE_FORMAT=json '${ctx.bin}' doctor 2>/dev/null | jq -c '[\"test\", .data.ftp_setting.set_by]'"))
		check!("...a test tied with the derivation sets it in power-curve, summary and doctor alike (${tie_pc} ${tie_su} ${tie_dr})", tie_pc == "[\"test\",\"indoor\"]" and tie_su == tie_pc and tie_dr == tie_pc)?
		# ── the water's power population on every surface that reads power, inside
		# today's 60 days: erg rows at 240 W, rows on the water at 260 W
		water = gate_home!(ctx.bin)?
		ftps! = |what| Str.trim(sh!("HOME='${water.home}' STRIDE_FORMAT=json '${ctx.bin}' ${what} 2>/dev/null | jq -c '.data.ftp_derived_sports // .data.ftp_w'"))
		# a rower on the water alone: doctor counts one population with an FTP,
		# the one power-curve reports it under, and none for the rowing family
		_ = gate_session!(water.db, 9733, "Rowing", ago!("8"), 260, 3, 0)
		_ = gate_session!(water.db, 9734, "Rowing", ago!("6"), 260, 3, 0)
		_ = flag!(water.db, "9733, 9734", "0")
		_ = stride!(ctx.bin, water.home, ["analyze"])
		check!("a rower on the water alone has one FTP, under RowingOnWater and not Rowing (${ftps!("doctor")}/${ftps!("power-curve 90 RowingOnWater")}/${ftps!("power-curve 90 Rowing")})", ftps!("doctor") == "1" and ftps!("power-curve 90 RowingOnWater") == "247" and ftps!("power-curve 90 Rowing") == "0")?
		_ = gate_session!(water.db, 9731, "Rowing", ago!("12"), 240, 0, 0)
		_ = gate_session!(water.db, 9732, "Rowing", ago!("10"), 240, 0, 0)
		_ = flag!(water.db, "9731, 9732", "1")
		_ = stride!(ctx.bin, water.home, ["analyze"])
		check!("...and with erg rows beside them, doctor counts the two populations apart (${ftps!("doctor")})", ftps!("doctor") == "2")?
		curve! = |word| Str.trim(sh!("HOME='${water.home}' STRIDE_FORMAT=json '${ctx.bin}' power-curve 90 ${word} 2>/dev/null | jq -c '[(.data.points[] | select(.dur_s == 1200) | .watts), .data.ftp_w, .data.ftp_setting.set_by, .data.ftp_setting.outdoor]'"))
		check!("the rowing family's curve and FTP are the erg's (${curve!("Rowing")})", curve!("Rowing") == "[240,228,\"indoor\",0]")?
		check!("...the water's are their own, read by RowingOnWater (${curve!("rowingonwater")})", curve!("rowingonwater") == "[260,247,\"outdoor\",2]")?
		spine = Str.trim(sql!(water.db, "SELECT group_concat(DISTINCT CAST(value AS INTEGER)) FROM monthly_threshold WHERE fam = 'Rowing' AND kind = 'power';"))
		check!("...and the family's power spine carries the erg's FTP alone (${spine})", spine == "228")?
		_ = sh!("rm -rf '${water.home}'")
		_ = sh!("rm -rf '${ride.home}'")
		Ok({})
	}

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
		# 25 m every 28 s is 0.89 m/s
		check!("a pool swim streamed length by length yields its 20-minute pace best (${cm_s!("8201", "best_20min_speed")})", cm_s!("8201", "best_20min_speed") == "89" and cm_s!("8202", "best_20min_speed") == "89")?
		# a swim's threshold is critical swim speed through a hard swim's fastest
		# 400 m effort and a separate 200 m effort; these swims carry no heart
		# rate, so none shows a hard effort and none stores an effort
		covers = Str.trim(sql!(ctx.db, "SELECT group_concat(COALESCE(CAST(ROUND(best_400m_s) AS INTEGER), 'none') || '/' || COALESCE(CAST(ROUND(best_200m_s) AS INTEGER), 'none'), ',') FROM (SELECT * FROM activity_metrics WHERE activity_id IN (8201, 8202, 8205) ORDER BY activity_id);"))
		check!("...swims without heart rate store no efforts and derive no threshold pace (${cm_s!("8202", "threshold_pace_used")}, ${covers})", cm_s!("8201", "threshold_pace_used") == "0" and cm_s!("8202", "threshold_pace_used") == "0" and covers == "none/none,none/none,none/none")?
		models = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model, ',') FROM (SELECT load_model FROM activity_metrics WHERE activity_id BETWEEN 8201 AND 8205 ORDER BY activity_id);"))
		check!("...and a swim with no threshold, heart rate, rating or relative effort is unscored (${models})", models == "none,none,none,none,none")?
		why_unscored = strjq!(ctx, ["activity", "8201"], ".data.unscored_reason_code")
		check!("...and activity says it is for want of a threshold pace and of measured swims to fill from (${why_unscored})", why_unscored == "too_few_measured" and Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "8201"]), "no threshold pace") and Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "8201"]), "`stride mark 8201 css`"))?
		css_item = strjq!(ctx, ["doctor"], "[.data.areas[] | select(.area == \"SCORING\") | .items[] | select(.reason_code == \"too_few_measured\") | .next] | join(\"\")")
		css_n = strjq!(ctx, ["doctor"], ".data.swims_without_css | tostring")
		check!("...and doctor counts the unscored swims and names the css test beside the rating (${css_n})", Str.contains(css_item, "`stride mark <id> css`") and css_n != "0")?
		check!("a wall rest breaks the 20 minutes, leaving the 5-minute best between rests", cm_s!("8203", "best_20min_speed") == "0" and cm_s!("8203", "best_300s_speed") == "89")?
		check!("...while a turn's few seconds without distance do not", cm_s!("8204", "best_20min_speed") == "89")?
		# 25 m in 20 s is 1.25 m/s; stitched across its rests it would set the threshold
		check!("a sprint set with a rest after every length is no 20-minute swim, and sets no threshold (${cm_s!("8205", "best_20min_speed")}/${cm_s!("8205", "threshold_pace_used")})", cm_s!("8205", "best_20min_speed") == "0" and cm_s!("8205", "threshold_pace_used") == "0")?
		# the career page's other way to a swimming threshold: a 400 m and a
		# separate 200 m test, timed on a length-by-length stream. Marked on the
		# sets above, whose every length takes 28 s, its 200 m is no faster per
		# metre than its 400 m, which no pair of all-out swims is, and it is
		# refused; marked on a 400 m at 28 s a length and, after a rest, a 200 m
		# at 26 s a length, it sets 200 / (448 - 208)
		even = strjq!(ctx, ["mark", "8203", "css"], ".error.code")
		check!("a css test whose 200 m is no faster per metre than its 400 m is refused (${even})", even == "test_implausible")?
		test_pts = List.concat(List.concat(List.map(int_seq(17), |k| "${U64.to_str(28 * k)}:${U64.to_str(25 * k)}"), ["493:400"]), List.map(int_seq(8), |j| "${U64.to_str(493 + 26 * (j + 1))}:${U64.to_str(400 + 25 * (j + 1))}"))
		test_field = |k| Str.join_with(List.map(test_pts, |p| List.get(Str.split_on(p, ":"), k).ok_or("0")), ",")
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8210,'CSS Test','Swim','2019-06-03T07:00:00Z',656,600); INSERT INTO streams (activity_id, raw_json) VALUES (8210, '{\"time\":{\"data\":[${test_field(0)}]},\"distance\":{\"data\":[${test_field(1)}]}}');")
		css = strjq!(ctx, ["mark", "8210", "css"], "[.data.signal, .data.unit, (.data.value * 100 | round)] | map(tostring) | join(\",\")")
		check!("a 400 m and 200 m swim test marks from a length-by-length stream (${css})", css == "pace,m/s,83")?
		_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id = 8210; DELETE FROM streams WHERE activity_id = 8210; DELETE FROM activities WHERE id = 8210;")
		# a continuous swim holds no separate 200 m, and the test says its stream
		# covers no such distance rather than that it has no stream
		no_200 = strjq!(ctx, ["mark", "8201", "css"], ".error.code")
		check!("...while a css test on one continuous swim says the stream covers no separate 200 m (${no_200})", no_200 == "test_distance_not_covered")?
		_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id = 8203;")
		# Two swims of sets this week, read from their laps: 2 x 400 m in 360 s
		# on 30 s rest, then 2 x 200 m in 176 s on 20 s rest. Their fastest 400 m
		# is 360 s and their fastest 200 m 176 s, and critical swim speed through
		# them is 200 / (360 - 176) = 1.087 m/s.
		lap = |day, at, secs, m| "json_object('start_date_local', strftime('%Y-%m-%dT%H:%M:%SZ', ${day} || ' 07:00:00', '+${at} seconds'), 'elapsed_time', ${secs}, 'distance', ${m}, 'start_index', 0, 'end_index', 0)"
		sets = |day, t200| "json_array(${lap(day, "0", "360", "400.0")}, ${lap(day, "360", "30", "0.0")}, ${lap(day, "390", "360", "400.0")}, ${lap(day, "750", "30", "0.0")}, ${lap(day, "780", I64.to_str(t200), "200.0")}, ${lap(day, I64.to_str(780 + t200), "20", "0.0")}, ${lap(day, I64.to_str(800 + t200), I64.to_str(t200), "200.0")})"
		d6 = "date('${ctx.today}', '-3 days')"
		d7 = "date('${ctx.today}', '-1 days')"
		# each swim's heart rate holds 185 bpm, above the Z3 ceiling, so each is
		# judged a hard effort by ADR 0024's rule and its efforts count
		hr_times = Str.join_with(Iter.fold((0.I64..<121).iter(), [], |a, k| List.append(a, I64.to_str(k * 10))), ",")
		hr_bpms = Str.join_with(List.repeat("185", 121), ",")
		hard_hr = "{\"time\":{\"data\":[${hr_times}]},\"heartrate\":{\"data\":[${hr_bpms}]}}"
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8206,'Pool Sets','Swim',${d6} || 'T07:00:00Z',1072,1200); INSERT INTO laps (activity_id, raw_json) VALUES (8206, ${sets(d6, 176)});")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (8206, '${hard_hr}');")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		# doctor's threshold row for swimming is critical swim speed, and with one
		# swim holding a hard 400 m it says that one is not enough
		swim_row! = |q| strjq!(ctx, ["doctor"], "[.data.thresholds[] | select(.sport == \"Swim\" and .signal == \"pace\") | ${q}] | map(tostring) | join(\",\")")
		one = swim_row!("(.known, .reason_code, .efforts_400, .efforts_200)")
		check!("doctor's swimming row with one hard 400 m says critical swim speed needs two (${one})", one == "false,one_best,1,1")?
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8207,'Pool Sets','Swim',${d7} || 'T07:00:00Z',1072,1200); INSERT INTO laps (activity_id, raw_json) VALUES (8207, ${sets(d7, 176)});")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (8207, '${hard_hr}');")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		set_row = swim_row!("(.known, (.value * 100 | round), .source, .efforts_400, (.best_400_s | round), (.best_200_s | round))")
		check!("...and with two it shows the derived critical swim speed (${set_row})", set_row == "true,109,derived,2,360,176")?
		cover = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(best_400m_s) AS INTEGER) || '/' || CAST(ROUND(best_200m_s) AS INTEGER) FROM activity_metrics WHERE activity_id = 8207;"))
		check!("a swim read from its laps stores its fastest 400 m and 200 m swum between rests (${cover})", cover == "360/176")?
		check!("...and two of them derive critical swim speed through them, 200 / (360 - 176) (${cm_s!("8207", "threshold_pace_used")})", cm_s!("8207", "threshold_pace_used") == "109")?
		lap_models = Str.trim(sql!(ctx.db, "SELECT group_concat(load_model, ',') FROM (SELECT load_model FROM activity_metrics WHERE activity_id IN (8206, 8207) ORDER BY activity_id);"))
		check!("...which scores the second on pace, while the first, alone in its 60 days with no threshold, scores on its heart rate (${lap_models})", lap_models == "hr_zones,rtss")?
		spine = Str.trim(sql!(ctx.db, "SELECT fam || '/' || kind || '/' || CAST(ROUND(value * 100) AS INTEGER) FROM monthly_threshold WHERE month = substr('${ctx.today}', 1, 7) AND fam = 'Swim';"))
		check!("the month's swimming threshold reaches the career spine (${spine})", spine == "Swim/pace/109")?
		today_css = strjq!(ctx, ["pace-curve", "60", "Swim"], ".data.threshold_speed * 100 | round | tostring")
		check!("pace-curve's threshold today is the CSS analyze scored the swims against (${today_css})", today_css == "109")?
		# A device's interval is every length between two rests, so a warm-up
		# swum straight into a hard 100 m reaches Strava as one 500 m lap, here
		# in 450 s. The lap's average belongs to the lap as a whole: no 400 m is
		# timed inside it (spread over its seconds it would read 360 s, a 400 m
		# the swimmer never swam), while the 200 m lap after the rest is one.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8211,'Pool Sets','Swim',${d7} || 'T07:00:00Z',626,700); INSERT INTO laps (activity_id, raw_json) VALUES (8211, json_array(${lap(d7, "0", "450", "500.0")}, ${lap(d7, "450", "30", "0.0")}, ${lap(d7, "480", "176", "200.0")})); INSERT INTO streams (activity_id, raw_json) VALUES (8211, '${hard_hr}');")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		mixed = Str.trim(sql!(ctx.db, "SELECT COALESCE(CAST(ROUND(best_400m_s) AS INTEGER), 'none') || '/' || COALESCE(CAST(ROUND(best_200m_s) AS INTEGER), 'none') FROM activity_metrics WHERE activity_id = 8211;"))
		check!("a lap holding an easy warm-up and a hard 100 m times no 400 m inside it, and the 200 m lap after it is one (${mixed})", mixed == "none/176")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id = 8211; DELETE FROM activity_metrics WHERE activity_id = 8211; DELETE FROM laps WHERE activity_id = 8211; DELETE FROM streams WHERE activity_id = 8211; DELETE FROM activity_segments WHERE activity_id = 8211;")
		# an open-water swim is its own population: two this week holding faster
		# efforts (400 m in 300 s, 200 m in 140 s) move neither the pool's CSS
		# nor its threshold today, and derive their own
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (8208,'Lake','OpenWaterSwim',${d6} || 'T09:00:00Z',440,600),(8209,'Lake','OpenWaterSwim',${d7} || 'T09:00:00Z',440,600); INSERT INTO laps (activity_id, raw_json) VALUES (8208, json_array(${lap(d6, "7200", "300", "400.0")}, ${lap(d6, "7500", "30", "0.0")}, ${lap(d6, "7530", "140", "200.0")})), (8209, json_array(${lap(d7, "7200", "300", "400.0")}, ${lap(d7, "7500", "30", "0.0")}, ${lap(d7, "7530", "140", "200.0")}));")
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (8208, '${hard_hr}'), (8209, '${hard_hr}');")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		pool_today = strjq!(ctx, ["pace-curve", "60", "Swim"], ".data.threshold_speed * 100 | round | tostring")
		lake_today = strjq!(ctx, ["pace-curve", "60", "OpenWaterSwim"], ".data.threshold_speed * 100 | round | tostring")
		check!("open-water swims leave the pool's CSS and its threshold today alone, and derive their own (${cm_s!("8207", "threshold_pace_used")}, ${pool_today}, ${lake_today})", cm_s!("8207", "threshold_pace_used") == "109" and pool_today == "109" and lake_today == "125")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (8208, 8209); DELETE FROM activity_metrics WHERE activity_id IN (8208, 8209); DELETE FROM laps WHERE activity_id IN (8208, 8209); DELETE FROM streams WHERE activity_id IN (8208, 8209); DELETE FROM activity_segments WHERE activity_id IN (8208, 8209);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		lap_css = strjq!(ctx, ["mark", "8206", "css"], ".data.value * 100 | round | tostring")
		check!("a css test on a swim read from its laps times the same 400 m and 200 m (${lap_css})", lap_css == "109")?
		_ = sql!(ctx.db, "DELETE FROM threshold_tests WHERE activity_id = 8206;")
		# a swim without heart rate shows no hard effort by ADR 0024's rule, so
		# its efforts set no derived threshold; a marked css test still does
		_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (8206, 8207); DELETE FROM activity_metrics WHERE activity_id IN (8206, 8207);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		no_hr = Str.trim(sql!(ctx.db, "SELECT COALESCE(best_400m_s, 'none') || '/' || CAST(ROUND(threshold_pace_used * 100) AS INTEGER) FROM activity_metrics WHERE activity_id = 8207;"))
		check!("swims without heart rate store no efforts and derive no threshold pace (${no_hr})", no_hr == "none/0")?
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (8206, '${hard_hr}'), (8207, '${hard_hr}');")
		# the same two swims of sets with their 400s and 200s at other times
		sets4 = |day, t400, t200| "json_array(${lap(day, "0", I64.to_str(t400), "400.0")}, ${lap(day, I64.to_str(t400), "30", "0.0")}, ${lap(day, I64.to_str(t400 + 30), I64.to_str(t400), "400.0")}, ${lap(day, I64.to_str(2 * t400 + 30), "30", "0.0")}, ${lap(day, I64.to_str(2 * t400 + 60), I64.to_str(t200), "200.0")}, ${lap(day, I64.to_str(2 * t400 + 60 + t200), "20", "0.0")}, ${lap(day, I64.to_str(2 * t400 + 80 + t200), I64.to_str(t200), "200.0")})"
		reset_sets = |a, b| "UPDATE laps SET raw_json = ${a} WHERE activity_id = 8206; UPDATE laps SET raw_json = ${b} WHERE activity_id = 8207; DELETE FROM activity_metrics WHERE activity_id IN (8206, 8207);"
		# 400s in 396 s beside 200s in 176 s swim at 2 x 176 / 396 = 0.889 of
		# the 200s' speed, too slow beside them for two all-out swims
		# (Thresholds.css_all_out): no threshold pace, and doctor names the
		# pair and why
		_ = sql!(ctx.db, reset_sets(sets4(d6, 396, 176), sets4(d7, 396, 176)))
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		slow = swim_row!("(.known, .reason_code, (.best_400_s | round), (.best_200_s | round))")
		slow_why = swim_row!(".reason")
		check!("a 400 m too slow beside its 200 m for two all-out swims derives no threshold pace (${cm_s!("8207", "threshold_pace_used")}, ${slow})", cm_s!("8207", "threshold_pace_used") == "0" and slow == "false,not_all_out,396,176")?
		check!("...and doctor names the pair and why (${slow_why})", Str.starts_with(slow_why, "the fastest 400 m (6:36) is too slow beside the fastest 200 m (2:56) for two all-out swims"))?
		# 400s in 388 s beside the same 200s, a ratio of 0.907, are a pair
		# all-out swims reach, and derive 200 / (388 - 176)
		_ = sql!(ctx.db, reset_sets(sets4(d6, 388, 176), sets4(d7, 388, 176)))
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("...while 400s at a ratio of 0.907 to their 200s derive one (${cm_s!("8207", "threshold_pace_used")})", cm_s!("8207", "threshold_pace_used") == "94")?
		# One swim's own pair comes first: the first swim's 400s in 360 s and
		# 200s in 176 s give 200 / 184 = 1.087 m/s, where the second swim's
		# faster 400s (350 s) beside the first swim's 200s would give 1.149;
		# the second swim's own 200s (186 s) are no faster per metre than its
		# 400s
		_ = sql!(ctx.db, reset_sets(sets4(d6, 360, 176), sets4(d7, 350, 186)))
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		own = swim_row!("(.known, (.pair_400_s | round), (.pair_200_s | round), .pair_same_session, (.best_400_s | round))")
		own_today = strjq!(ctx, ["pace-curve", "60", "Swim"], ".data.threshold_speed * 100 | round | tostring")
		check!("one swim's own 400 m and 200 m set critical swim speed before the window's fastest of each (${cm_s!("8207", "threshold_pace_used")}, ${own_today}, ${own})", cm_s!("8207", "threshold_pace_used") == "109" and own_today == "109" and own == "true,360,176,true,350")?
		# without hard intervals there is no CSS: 200s swum at the 400s' pace
		# (180 s) put both covers on one pace, and the window derives nothing
		_ = sql!(ctx.db, "UPDATE laps SET raw_json = ${sets(d6, 180)} WHERE activity_id = 8206; UPDATE laps SET raw_json = ${sets(d7, 180)} WHERE activity_id = 8207; DELETE FROM activity_metrics WHERE activity_id IN (8206, 8207);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("200s swum at the 400s' pace are no hard pair, and derive no threshold pace (${cm_s!("8207", "threshold_pace_used")})", cm_s!("8207", "threshold_pace_used") == "0" and cm_s!("8206", "threshold_pace_used") == "0")?
		refused = strjq!(ctx, ["pace-curve", "60", "Swim"], ".data.threshold_speed | tostring")
		check!("...and pace-curve's threshold today refuses it too (${refused})", refused == "0")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (8201,8202,8203,8204,8205,8206,8207); DELETE FROM activity_metrics WHERE activity_id IN (8201,8202,8203,8204,8205,8206,8207); DELETE FROM streams WHERE activity_id IN (8201,8202,8203,8204,8205,8206,8207); DELETE FROM laps WHERE activity_id IN (8206,8207); DELETE FROM activity_segments WHERE activity_id IN (8206,8207);")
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
		# `schemas/v4/doctor.json` publishes as a guarantee about these two fields.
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
		# The gap marker folds over the UNFILTERED day series. Direct RenderActivity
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
		# to gaps (RenderActivity.roc carries the same coupling in its own expect).
		gap_marks = List.len(Str.split_on(prog_h, "···")) - 1
		check!("far-apart sessions show a gap ROW, not just the legend (marks: ${U64.to_str(gap_marks)})", gap_marks == 8)?
		# ...and the BOUNDARY that decides it, which the count above cannot see:
		# RenderActivity draws the row on `max_real_gap(...) > gap_days`, and this fixture's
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
		# an hour at 400 W after both: far more work above any CP the fixture fits
		# than a W' holds
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,avg_hr,device_watts) VALUES (1043,'Overdone','Ride','2025-07-17T10:00:00Z',3600,20000,170,1);")
		seed_power_stream!(ctx.db, 1043, 3600, 400)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		# until the ramp is judged hard no ride of the family's 90 days is: each carries a heart rate
		# and none a stored hard judgement, so the bests may all be easy and the balance
		# has no fit to spend, and says why
		wb975_easy = strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | (.known | tostring) + \"/\" + .fit_status + \"/\" + (.cp_used | tostring) + \"/\" + (.fit_reason | contains(\"cp3-12\") | tostring)")
		check!("a W-prime balance has no fit while no best of the family's window came from a hard effort, and says why (${wb975_easy})", wb975_easy == "false/no_hard_effort/0/true")?
		check!("...its reason is the fit's own, and it carries no number", strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | .reason == .fit_reason and .reason != \"\" and .min_j == 0 and .end_j == 0 and .model_exceeded == false") == "true")?
		# a hard 20 minutes alone admits its own 20-minute rung and not its 5- and
		# 10-minute bests, which are stretches of it rather than all-out efforts of
		# their own, so one rung qualifies and no fit stands
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_20min_z4_s = 600 WHERE activity_id = 1042;")
		wb975_twenty = strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | (.known | tostring) + \"/\" + .fit_status")
		check!("a hard 20 minutes does not admit its own 5- and 10-minute bests to the fit (${wb975_twenty})", wb975_twenty == "false/no_hard_effort")?
		# the ramp's best 20 minutes held ten minutes of heart rate above zone 3, a hard
		# effort, and its 5- and 10-minute bests their whole windows above zone 4,
		# all-out efforts, which is what lets each of its bests into the fit
		# (Curves.gated_fit)
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_20min_z4_s = 600, best_300s_w_z5_s = 300, best_600s_w_z5_s = 600 WHERE activity_id = 1042;")
		wb1041 = strjq!(ctx, ["activity", "1041"], ".data.w_prime_balance | (.known | tostring) + \"/\" + (.cp_used | round | tostring)")
		wb975 = strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | (.known | tostring) + \"/\" + (.cp_used | round | tostring)")
		check!("no W-prime balance is known for an estimated-watts ride, where the measured ride beside it has one against the same fit (${wb1041} vs ${wb975})", Str.starts_with(wb1041, "false/") and wb1041 != "false/0" and Str.starts_with(wb975, "true/") and wb975 != "true/0")?
		check!("...the estimated ride says its watts are an estimate, and the known balance has no reason and stays at or above zero", strjq!(ctx, ["activity", "1041"], ".data.w_prime_balance.reason | contains(\"estimate\")") == "true" and strjq!(ctx, ["activity", "975"], ".data.w_prime_balance | .reason == \"\" and .min_j >= 0 and .model_exceeded == false") == "true")?
		# a ride past the fit's W' is no balance of that fit: unknown, flagged as
		# exceeded with the depth kept, and the reason says by how much
		wb1043 = strjq!(ctx, ["activity", "1043"], ".data.w_prime_balance | (.known | tostring) + \"/\" + .fit_status + \"/\" + (.model_exceeded | tostring) + \"/\" + (.min_j < 0 | tostring) + \"/\" + (.reason | startswith(\"this ride did \") | tostring)")
		check!("a ride that takes the balance below zero has no W-prime balance, flagged as past the fit (${wb1043})", wb1043 == "false/fitted/true/true/true")?
		# the same window with no heart rate anywhere in it judges no session hard,
		# so its bests fit nothing until a session is marked as a test: a flat
		# line through unjudged bests is no model of anyone. The change is undone
		# from a backup before anything after it reads the database.
		strapless = Str.trim(sh!("db='${ctx.db}'; bk='${ctx.home}/strapless.sqlite'; sqlite3 \"$db\" \".backup '$bk'\"; sqlite3 \"$db\" 'UPDATE activities SET avg_hr = NULL; UPDATE activity_metrics SET z1_s = 0, z2_s = 0, z3_s = 0, z4_s = 0, z5_s = 0, best_20min_z4_s = NULL, best_300s_w_z5_s = NULL, best_600s_w_z5_s = NULL;'; a=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 975 2>/dev/null | jq -r '.data.w_prime_balance | (.known | tostring) + \"/\" + .fit_status'); sqlite3 \"$db\" \"INSERT INTO threshold_tests (activity_id, kind, signal, value) VALUES (1042, 'cp3-12', 'power', 250.0);\"; b=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' activity 975 2>/dev/null | jq -r '.data.w_prime_balance | (.known | tostring) + \"/\" + .fit_status'); sqlite3 \"$db\" \".restore '$bk'\"; rm -f \"$bk\"; echo \"$a $b\""))
		check!("with no heart rate in the window no best qualifies a fit, and a marked test does (${strapless})", strapless == "false/no_hard_effort true/fitted")?
		_ = sql!(ctx.db, "DELETE FROM activities WHERE id IN (1041, 1042, 1043); DELETE FROM activity_metrics WHERE activity_id IN (1041, 1042, 1043); DELETE FROM streams WHERE activity_id IN (1041, 1042, 1043); DELETE FROM activity_segments WHERE activity_id IN (1041, 1042, 1043);")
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
}
