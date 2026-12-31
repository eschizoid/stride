# Offline checks of the forecast and of what the window and the engine share:
# capabilities, the tick, the show command, cross-surface agreement and zone reads.

import E2eKit exposing [Ctx, check!, fixture_tz, int_seq, lacks!, need, payload_conforms!, sfloat, sh!, sql!, str_to_i64, stride!, stride_human!, strjq!, validate_schema!]

E2eWindow :: [].{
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
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(1), "endurance", "Easy 60 min, conversational", "base"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(2), "recovery", "Easy spin on the bike", "base"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(3), "rest", "Off", "recover"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(4), "threshold", "Tempo 3x10", "build"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(6), "endurance", "Steady hour", "base", "1x1:00:00@HR125-147"])
		# the plan line the window shows with no coach agent, read from its
		# source and filled in with real words, plans a session: the command
		# it names takes those four words
		form = Str.trim(sh!("grep -o 'plan_add_form = \".*\"' src/viz/Plan.roc | head -1 | sed -e 's/^plan_add_form = \"//' -e 's/\"$//' -e 's/\\\\\"/\"/g'"))
		quoted = Str.split_on(Str.replace_each(Str.replace_each(form, "<date>", d!(5)), "<type>", "endurance"), "\"")
		words = List.drop_first(List.keep_if(Str.split_on(Str.trim(List.first(quoted) ?? ""), " "), |w| w != ""), 1)
		filled = List.concat(words, ["easy spin", "aerobic base"])
		added = stride!(fctx.bin, fctx.home, filled)
		check!("the window's plan line names a plan add that plans a session once its placeholders are filled (${Str.join_with(filled, " ")})", List.len(quoted) == 5 and List.len(filled) == 6 and Str.contains(added, "\"data\"") and !(Str.contains(added, "\"error\"")))?
		# the day it planned is the empty one below
		_ = sql!(fctx.db, "DELETE FROM planned_sessions WHERE target_date = '${d!(5)}';")
		six = d!(6)
		srcs = strjq!(fctx, ["project", six], "[.data.series[] | \"\\(.load_source):\\(.load * 100 | round / 100):\\(.load_known)\"] | join(\",\")")
		check!("a prose plan's days carry loads from the athlete's history, each by its rule (got ${srcs})", srcs == "estimate:60:true,estimate:40:true,rest:0:true,estimate:56.25:true,habit:40:true,estimate:60:true")?
		check!("...and the payload counts them by source", strjq!(fctx, ["project", six], ".data.load_sources | [.target, .estimate, .habit, .rest, .none] | map(tostring) | join(\",\")") == "0,4,1,1,0")?
		check!("...while the target coverage fields keep their meaning", strjq!(fctx, ["project", six], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.reason_code) | join(\";\"))] | map(tostring) | join(\",\")") == "5,0,no_target;no_target;no_target;no_target;no_hr_zones")?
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
		check!("...and project says there is too little history to check it", Str.contains(human!(["project", six]), "\n  too little history yet to check forecasts 2 weeks ahead"))?
		check!("...and doctor prints the same line", Str.contains(human!(["doctor"]), "\n  forecast check: too little history yet to check forecasts 2 weeks ahead\n"))?
		check!("...and carries the same check", strjq!(fctx, ["doctor"], ".data.forecast_check.horizons | map(.known) | any | tostring") == "false")?
		check!("the doctor payload conforms to its schema with the forecast check in it", validate_schema!(fctx, "doctor", "doctor") == "")?
		# a well-targeted plan: every session priced by its target, the rest
		# session still at rest and no day estimated
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(1), "endurance", "Easy 60 min, conversational", "base", "1x1:00:00@RPE5"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(2), "recovery", "Easy spin on the bike", "base", "1x1:00:00@RPE5"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(4), "threshold", "Tempo 3x10", "build", "1x1:00:00@RPE5"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(5), "recovery", "Walk", "base", "1x30:00@RPE4"])
		_ = stride!(fctx.bin, fctx.home, ["plan", "add", d!(6), "endurance", "Steady hour", "base", "1x1:00:00@RPE5"])
		tsrcs = strjq!(fctx, ["project", six], "[.data.series[] | \"\\(.load_source):\\(.load * 100 | round / 100)\"] | join(\",\")")
		check!("a well-targeted plan's days are all from targets but the rest session (got ${tsrcs})", tsrcs == "target:50,target:50,rest:0,target:50,target:20,target:50")?
		check!("...its target fields read as they always have", strjq!(fctx, ["project", six], "[.data.sessions_considered, .data.sessions_projected, (.data.unprojected | map(.date + \":\" + .reason_code) | join(\";\"))] | map(tostring) | join(\",\")") == "6,5,${d!(3)}:no_target")?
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
		_ = stride!(nctx.bin, nctx.home, ["plan", "add", d!(1), "endurance", "Easy run", "base"])
		_ = stride!(nctx.bin, nctx.home, ["plan", "add", d!(2), "endurance", "Easy run", "base"])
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
		line = "past forecasts 2 weeks ahead were off by 0.0 fitness on average over the 8 weeks to ${through}; guessing no change was off by 0.0"
		check!("...the newest checked fortnight ends on a Sunday (got ${through})", Str.trim(strjq!(cctx, ["project", ahead], ".data.forecast_check.horizons[1].last_base | strptime(\"%Y-%m-%d\") | mktime | strftime(\"%a\")")) == "Sun")?
		check!("...and project prints the check, its line, one row per distance with no change beside it, and the days checked", Str.contains(ph, "\n  ${line}\n    1 week ahead, forecast minus recorded: fitness off by 0.0 on average (0.0 if it stayed put), 0.0 at most, mean +0.0; form off by 0.0 on average (0.0 if it stayed put), 0.0 at most, mean +0.0\n") and Str.contains(ph, "\n    days checked 2 weeks ahead: 112 from your recent training"))?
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
		check!("summary names the training-block band at form -18.3, the band the window chip names for it", Str.contains(sum, "— fatigue typical of a training block"))?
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
		# of the window's Db modules rather than copied here, with the power
		# ladder's names put in for the key's and Ride for the binding, so the
		# text this runs IS the text the window runs; it must equal the CLI's
		# all-time Ride curve at every rung the CLI reports, and the rung list it
		# stands on must equal the unpivot's - a rung added to one and not the
		# other fails here by name
		prs_grep = "cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"WITH best AS[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//'"
		prs_q = Str.trim(sh!("${prs_grep} | sed 's/[$][{]lad[.]val[}]/watts/g; s/[$][{]lad[.]view[}]/activity_power_ladder/g; s/[$][{]lad[.]keycol[}]/sport_family/g; s/[$][{]lad[.]rungs[}]/power_ladder_rungs/g; s/[$][{]set_sql[}]//g' | sed \"s/:fam/'Ride'/\""))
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
		pace_q = Str.trim(sh!("${prs_grep} | sed 's/[$][{]lad[.]val[}]/speed * 1000.0/g; s/[$][{]lad[.]view[}]/activity_pace_ladder/g; s/[$][{]lad[.]keycol[}]/sport_type/g; s/[$][{]lad[.]rungs[}]/pace_ladder_rungs/g; s/[$][{]set_sql[}]//g' | sed \"s/:fam/'Run'/\""))
		pace_book = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(secs || ':' || w), '') FROM (${pace_q}) WHERE w > 0;"))
		cli_pace = strjq!(ctx, ["pace-curve", "3650", "Run"], "[.data.points[] | (.dur_s | tostring) + \":\" + ((.speed * 1000 | round) | tostring)] | join(\",\")")
		check!("the window's record-book query over the speed ladder equals the CLI's all-time Run pace curve at every rung (${pace_book})", !Str.is_empty(pace_book) and pace_book == cli_pace)?
		pace_rungs = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT rung, secs FROM pace_ladder_rungs ORDER BY secs);"))
		pace_unpivot = Str.trim(sql!(ctx.db, "SELECT group_concat(rung || '=' || secs) FROM (SELECT DISTINCT rung, secs FROM activity_pace_ladder ORDER BY secs);"))
		check!("the speed rung view and its unpivot name the same rungs (${pace_rungs})", pace_rungs == "5min=300,10min=600,20min=1200" and pace_rungs == pace_unpivot)?
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 9641; DELETE FROM activities WHERE id = 9641;")
		# the weeks tab's hours and the time no heart rate could split, and the
		# power tab's count of a pace sport's recorded sessions that hold no
		# best: each query is read out of the window's Db modules, so the text
		# this runs IS the text the window runs, and selecting its aliases by
		# name pins them to its decoder. A strapless swim on the newest week's
		# Monday, its metrics row holding no zone time, no split and no stream
		# average, adds its moving time to the week's hours and, with zones set,
		# to its time without heart rate; once its stream is stored it is a swim
		# with no best, and once it holds a 5-minute best it is not
		zw_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"WITH mondays\\(wk\\)[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//'"))
		ub_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"SELECT CAST\\(COUNT\\(\\*\\) AS INTEGER\\) AS n FROM activities a JOIN activity_metrics m[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//; s/[$][{][a-z_]*[}]//g' | sed \"s/:sp/'Swim'/\""))
		week_sums! = || Str.trim(sql!(ctx.db, "SELECT COALESCE(SUM(secs), 0) || '|' || COALESCE(SUM(nohr), 0) FROM (${zw_q});"))
		unbested! = || Str.trim(sql!(ctx.db, "SELECT n FROM (${ub_q});"))
		zones_on = Str.trim(sql!(ctx.db, "SELECT zones_set FROM hr_zone_config;")) == "1"
		weeks0 = week_sums!()
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) SELECT 96420,'Strapless Swim','Swim',(SELECT mon FROM week_bounds) || 'T07:00:00',1500,1500,0;")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,metrics_rev) VALUES (96420,1);")
		weeks1 = week_sums!()
		ub0 = unbested!()
		_ = sql!(ctx.db, "INSERT INTO streams (activity_id, raw_json) VALUES (96420, '[]');")
		ub1 = unbested!()
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_300s_speed = 1.1 WHERE activity_id = 96420;")
		ub2 = unbested!()
		_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id = 96420; DELETE FROM activity_metrics WHERE activity_id = 96420; DELETE FROM activities WHERE id = 96420;")
		sums = |s|
			match Str.split_on(s, "|") {
				[a, b] => { secs: I64.from_str(a) ?? -1, nohr: I64.from_str(b) ?? -1 }
				_ => { secs: -1, nohr: -1 }
			}
		w0 = sums(weeks0)
		w1 = sums(weeks1)
		check!("the window's zone-weeks query, read from its source, counts a strapless swim's 1500 s in its week's hours and, with zones set, in its time without heart rate (${weeks0} then ${weeks1})", !Str.is_empty(zw_q) and w0.secs >= 0 and w1.secs - w0.secs == 1500 and w1.nohr - w0.nohr == (if (zones_on) 1500 else 0))?
		check!("the window's unbested-sessions query, read from its source, counts a recorded swim with no best and stops counting it once it holds one (${ub0}, ${ub1}, ${ub2})", !Str.is_empty(ub_q) and I64.from_str(ub1) == I64.from_str(ub0).map_ok(|n| n + 1) and ub2 == ub0)?
		# A strapless indoor ride on the same Monday whose stored power split,
		# all of it hard, was read against an unjudged FTP: the weeks query
		# counts its moving time as not known, never as hard time
		split_sums! = || Str.trim(sql!(ctx.db, "SELECT COALESCE(SUM(hard), 0) || '|' || COALESCE(SUM(unj), 0) FROM (${zw_q});"))
		split0 = split_sums!()
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,trainer) SELECT 96421,'Strapless Spin','VirtualRide',(SELECT mon FROM week_bounds) || 'T08:00:00',1800,15000,0,1;")
		_ = sql!(ctx.db, "INSERT INTO activity_metrics (activity_id,metrics_rev,ftp_used,ftp_source_used,split_source_used,pi_easy_s,pi_moderate_s,pi_hard_s,watts_samples_total,watts_samples_dropped,load_model,tss) VALUES (96421,1,114.0,'unjudged','unjudged',0,0,1800,1800,0,'power_stream',52.0);")
		split1 = split_sums!()
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 96421; DELETE FROM activities WHERE id = 96421;")
		check!("the window's zone-weeks query, read from its source, counts a ride split against an unjudged FTP as time not known and not as hard (${split0} then ${split1})", sums(split1).secs - sums(split0).secs == 0 and sums(split1).nohr - sums(split0).nohr == 1800)?
		# the series clock and the family-month keys are views the window reads
		# rather than expressions it copies: each window query is read out of the
		# window's Db modules so the text this checks IS the text the window
		# runs, and the view's answer is compared with the expression it replaced
		stale_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"SELECT stale_days AS st FROM series_clock\"' | sed 's/^db\\.query!(\"//; s/\"$//'"))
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
		anchor_count = Str.trim(sh!("cat src/viz/Db*.roc | grep -c \"WITH anchor AS (SELECT today FROM series_clock)\""))
		check!("every window anchor on the series' today reads the clock view - three loaders spell the anchor, no query text names MAX(day) (${anchor_count})", anchor_count == "3" and Str.trim(sh!("cat src/viz/Db*.roc | grep -c 'db\\.query!(\"[^\"]*MAX(day)'")) == "0")?
		# the inputs that decide whether an easy/moderate boundary is an
		# estimate are read off views both surfaces share (hr_zone_config,
		# hr_zone_overrides, hr_zone_tests, hr_split_sessions): outside
		# src/cli/Schema.roc no engine or window module decodes a zone number
		# out of a per-sport key, reads the tt30 tests' thresholds out of
		# threshold_tests, or picks the sport types heart rate split out of
		# activity_intensity, and each surface reads each view
		zone_copies = Str.trim(sh!("ls src/cli/*.roc src/viz/*.roc | grep -v '/Schema[.]roc$' | xargs cat | grep -v '^[[:space:]]*#' | grep -c -e 'substr(CAST(key AS TEXT), 5, 1)' -e 'threshold_tests.*.tt30.' -e 'split_by = .hr..*sport_type' -e 'sport_type.*split_by = .hr.'"))
		zone_readers = Str.trim(sh!("for v in hr_zone_overrides hr_zone_tests hr_split_sessions; do for d in src/cli src/viz; do grep -l \"FROM $v\" $d/*.roc | grep -vc '/Schema[.]roc$'; done; done | tr '\\n' ' '"))
		check!("the zone estimate's inputs have one definition, the views both surfaces read: no copy of their SQL outside Schema.roc (${zone_copies}), and the engine and the window each read every view (${zone_readers})", zone_copies == "0" and List.len(Str.split_on(zone_readers, " ")) == 6 and List.all(Str.split_on(zone_readers, " "), |n| n != "0" and n != ""))?
		fam_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"SELECT CAST\\(fam AS TEXT\\) AS f[^\"]*monthly_family_load[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//'"))
		fam_view = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f || '/' || m || '=' || ld || ':' || n || ':' || s), '') FROM (${fam_q});"))
		fam_raw = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f || '/' || m || '=' || ld || ':' || n || ':' || s), '') FROM (SELECT CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT) AS f, substr(CAST(a.start_local AS TEXT), 1, 7) AS m, CAST(ROUND(COALESCE(SUM(am.tss), 0)) AS INTEGER) AS ld, COUNT(*) AS n, CAST(COALESCE(SUM(a.moving_time), 0) AS INTEGER) AS s FROM activities a JOIN activity_metrics am ON am.activity_id = a.id GROUP BY f, m ORDER BY f, m);"))
		fam_secs = Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM monthly_family_load WHERE secs > 0;"))
		check!("the window's family-month query, read from its source, reads the shared view and equals the grouping expression it replaced, its moving seconds included, with rows (${fam_view}) and months with time (${fam_secs})", !Str.is_empty(fam_q) and !Str.is_empty(fam_view) and fam_view == fam_raw and fam_secs != "0")?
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
		# each family's fitness and fatigue are the engine's CTL and ATL over that
		# family alone: the steps are linear, so on every month's closing day the
		# families' values sum to daily_load's ctl and atl, which the engine walked
		# in Roc; the window's query, read from its source, reads the view, and
		# more than one family is summed
		fit_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"SELECT CAST\\(fam AS TEXT\\) AS f[^\"]*monthly_family_fitness[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//'"))
		fit_sum = Str.trim(sql!(ctx.db, "SELECT COUNT(*) || '/' || SUM(CASE WHEN ABS(s - c) < 0.000001 AND ABS(sa - ca) < 0.000001 THEN 1 ELSE 0 END) || '/' || (SELECT COUNT(DISTINCT fam) FROM monthly_family_fitness) || '/' || (SELECT COUNT(*) FROM (${fit_q})) FROM (SELECT f.month AS month, SUM(f.fitness) AS s, SUM(f.fatigue) AS sa, (SELECT d.ctl FROM daily_load d WHERE substr(d.day, 1, 7) = f.month ORDER BY d.day DESC LIMIT 1) AS c, (SELECT d.atl FROM daily_load d WHERE substr(d.day, 1, 7) = f.month ORDER BY d.day DESC LIMIT 1) AS ca FROM monthly_family_fitness f GROUP BY f.month);"))
		check!(
			"monthly_family_fitness sums over the families to daily_load's ctl and atl at every month's close, and the window reads it (${fit_sum})",
			!Str.is_empty(fit_q) and (
				match Str.split_on(fit_sum, "/") {
					[n, ok, fams, w] => n != "0" and n == ok and fams != "0" and fams != "1" and w != "0"
					_ => Bool.False
				}
			),
		)?
		# and it has a row for every month of every family's walk, from the month
		# of its first scored session through the series' today, one per month,
		# the month still running included: a walk cut short at a family's last
		# session, or one that kept only some months, sums right on the months it
		# has and drops the others
		fit_rows = Str.trim(sql!(ctx.db, "WITH first AS (SELECT fm.fam AS fam, MIN(substr(CAST(a.start_local AS TEXT), 1, 7)) AS m FROM activity_family_month fm JOIN activities a ON a.id = fm.activity_id JOIN activity_metrics am ON am.activity_id = a.id GROUP BY fm.fam), span AS (SELECT fam, (CAST(substr(t.today, 1, 4) AS INTEGER) * 12 + CAST(substr(t.today, 6, 2) AS INTEGER)) - (CAST(substr(m, 1, 4) AS INTEGER) * 12 + CAST(substr(m, 6, 2) AS INTEGER)) + 1 AS n FROM first, series_clock t) SELECT (SELECT COUNT(*) FROM monthly_family_fitness) || '/' || (SELECT COUNT(*) FROM (SELECT DISTINCT fam, month FROM monthly_family_fitness)) || '/' || (SELECT SUM(n) FROM span) || '/' || (SELECT COUNT(*) FROM monthly_family_fitness WHERE month = (SELECT substr(today, 1, 7) FROM series_clock)) || '/' || (SELECT COUNT(*) FROM first);"))
		check!(
			"monthly_family_fitness holds one row per family per month from its first session through the series' today, the open month for every family (${fit_rows})",
			(
				match Str.split_on(fit_rows, "/") {
					[rows, distinct, want, open, fams] => rows == distinct and rows == want and open == fams and fams != "0" and rows != fams
					_ => Bool.False
				}
			),
		)?
		# every family with a session the engine has a metrics row for has a
		# fitness line, and every one with moving time has hours: a sum over the
		# families holds while a family whose sessions carry no load is missing,
		# which only a count per family sees, so the count is taken with one such
		# session of a family no other session has, deleted after
		_ = sql!(ctx.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (990001, 'unscored yoga', 'Yoga', (SELECT today FROM series_clock) || 'T07:00:00Z', 1800); INSERT INTO activity_metrics (activity_id) VALUES (990001);")
		fam_cover = Str.trim(sql!(ctx.db, "SELECT (SELECT COUNT(DISTINCT fm.fam) FROM activity_family_month fm JOIN activity_metrics am ON am.activity_id = fm.activity_id) || '/' || (SELECT COUNT(DISTINCT fam) FROM monthly_family_fitness) || '/' || (SELECT COUNT(DISTINCT fm.fam) FROM activity_family_month fm JOIN activities a ON a.id = fm.activity_id JOIN activity_metrics am ON am.activity_id = a.id WHERE COALESCE(a.moving_time, 0) > 0) || '/' || (SELECT COUNT(DISTINCT fam) FROM monthly_family_load WHERE secs > 0) || '/' || (SELECT COUNT(*) FROM monthly_family_fitness WHERE fam = 'Yoga');"))
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 990001; DELETE FROM activities WHERE id = 990001;")
		check!(
			"every family with a session has fitness rows, a family whose sessions carry no load included, and every one with moving time has hours (${fam_cover})",
			(
				match Str.split_on(fam_cover, "/") {
					[scored, fit, timed, hours, yoga] => scored == fit and timed == hours and scored != "0" and scored != "1" and yoga != "0"
					_ => Bool.False
				}
			),
		)?
		# Each family's fitness and fatigue today, three ways: `summary` lists
		# every family with load in its 90 days, fittest first, beside its last
		# loaded day; the window's query, read from its source and held to the
		# same 90 days as its widest range, reads the view; and `load`'s last row
		# walks the same families in Roc. A family whose only load is 200 days
		# old, inserted here and deleted after, has fitness in the view and is
		# named by none of the three, so the 90-day rule is what keeps it out,
		# and summary's earlier sports carry it with every other family the
		# window holds past those 90 days, to a thousandth of the view's values.
		_ = sql!(ctx.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time) VALUES (990002, 'old kayak', 'Kayaking', date((SELECT today FROM series_clock), '-200 days') || 'T07:00:00Z', 3600); INSERT INTO activity_metrics (activity_id, tss) VALUES (990002, 60.0);")
		ff_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"SELECT CAST\\(f\\.fam AS TEXT\\) AS f[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//'"))
		ff_window = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f || '=' || CAST(ROUND(v * 1000) AS INTEGER) || '/' || CAST(ROUND(a * 1000) AS INTEGER) || ':' || d, ','), '') FROM (${ff_q}) WHERE d >= date((SELECT today FROM series_clock), '-89 days');"))
		ff_all = Str.trim(sql!(ctx.db, "SELECT COALESCE(group_concat(f, ','), '') FROM (${ff_q});"))
		ff_rest = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(COALESCE(SUM(v), 0) * 1000) AS INTEGER) || '/' || CAST(ROUND(COALESCE(SUM(a), 0) * 1000) AS INTEGER) FROM (${ff_q}) WHERE d < date((SELECT today FROM series_clock), '-89 days');"))
		ff_cli = strjq!(ctx, ["summary"], "[.data.family_fitness[] | .family + \"=\" + ((.ctl * 1000 | round) | tostring) + \"/\" + ((.atl * 1000 | round) | tostring) + \":\" + .last_date] | join(\",\")")
		ff_load = strjq!(ctx, ["load", "90"], ".data[-1].families | sort_by(-.ctl) | map(.family + \"=\" + ((.ctl * 1000 | round) | tostring) + \"/\" + ((.atl * 1000 | round) | tostring)) | join(\",\")")
		ff_overall = strjq!(ctx, ["summary"], "(.data.ctl * 1000 | round | tostring) + \"/\" + ([.data.family_fitness[].ctl] | add * 1000 | round | tostring)")
		ff_earlier = strjq!(ctx, ["summary"], ".data.earlier_sports | ((.ctl * 1000 | round | tostring) + \"/\" + (.atl * 1000 | round | tostring) + \"/\" + (.known | tostring))")
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id = 990002; DELETE FROM activities WHERE id = 990002;")
		check!(
			"summary's family fitness and fatigue are the window's, read from its source, and load's last row, every family with load in 90 days and only those, fittest first; a family last loaded 200 days ago is in the view and in none of them, and the earlier sports carry every family the window holds past 90 days; the families sum to no more than the overall fitness, to a thousandth (${ff_cli} | ${ff_load} | ${ff_overall} | ${ff_earlier} against ${ff_rest})",
			!Str.is_empty(ff_q)
				and List.len(Str.split_on(ff_cli, ",")) >= 2
				and ff_cli == ff_window
				and Str.join_with(List.map(Str.split_on(ff_cli, ","), |r| (List.first(Str.split_on(r, ":"))) ?? ""), ",") == ff_load
				and Str.contains(ff_all, "Kayaking")
				and !(Str.contains(ff_cli, "Kayaking"))
				and ff_earlier == "${ff_rest}/true"
				and (
					match Str.split_on(ff_overall, "/") {
						[all, fams] => str_to_i64(fams) > 0 and str_to_i64(fams) <= str_to_i64(all) + 1
						_ => Bool.False
					}
				),
		)?
		# the window migrates a database behind the schema its loaders read
		# before reading it, so its copy of that schema is the engine's own
		schema_pair = Str.trim(sh!("grep -hoE '^[[:space:]]*(schema_version|engine_schema) = [0-9]+' src/cli/Db.roc src/viz/Db.roc | grep -oE '[0-9]+$' | tr '\\n' ' '"))
		check!(
			"the window's engine_schema is the engine's schema_version (${schema_pair})",
			(
				match Str.split_on(schema_pair, " ") {
					[a, b] => a == b and a != ""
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
		note_anchor = Str.trim(sh!("cat src/viz/Db*.roc | grep -c \"(SELECT date(today, '-400 days') FROM series_clock)\""))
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
		# a partial ladder: with every session's long rungs scored and
		# unrecorded (0 where analyze writes a rung beside no best, NULL for
		# the 20-minute best), the unpivot loses four rungs and the record
		# book must not - the rows stay, at zero, so the index-spaced ladder
		# never shrinks. A rung analyze has scored no row for, its column NULL
		# on every row as a column added since is until analyze fills it, has
		# no row in the record book, so the window says nothing of it. The
		# saved values live in a REAL table, not a TEMP one: every sql! is its
		# own sqlite3 process, and a temp table dies with the process that
		# made it, so a temp-table save leaves the restore with nothing to
		# restore
		_ = sql!(ctx.db, "CREATE TABLE cs_long AS SELECT activity_id, best_600s_w, best_900s_w, best_20min_w, best_3600s_w FROM activity_metrics; UPDATE activity_metrics SET best_600s_w = 0, best_900s_w = 0, best_20min_w = NULL, best_3600s_w = 0;")
		short_unpivot = Str.trim(sql!(ctx.db, "SELECT COUNT(DISTINCT rung) FROM activity_power_ladder;"))
		short_book = Str.trim(sql!(ctx.db, "SELECT COUNT(*) || '/' || SUM(CASE WHEN w = 0 THEN 1 ELSE 0 END) FROM (${prs_q});"))
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_900s_w = NULL;")
		unscored_book = Str.trim(sql!(ctx.db, "SELECT COUNT(*) || '/' || SUM(CASE WHEN secs = 900 THEN 1 ELSE 0 END) FROM (${prs_q});"))
		_ = sql!(ctx.db, "UPDATE activity_metrics SET best_600s_w = (SELECT best_600s_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id), best_900s_w = (SELECT best_900s_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id), best_20min_w = (SELECT best_20min_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id), best_3600s_w = (SELECT best_3600s_w FROM cs_long WHERE cs_long.activity_id = activity_metrics.activity_id); DROP TABLE cs_long;")
		check!("with the long rungs unrecorded the unpivot has five rungs and the record book still nine, four at zero (${short_unpivot} / ${short_book})", short_unpivot == "5" and short_book == "9/4")?
		check!("...and a rung no row is scored for has no row in it (${unscored_book})", unscored_book == "8/0")?
		# the plan strip's week is today's calendar week, the anchor the `week`
		# command uses, not week_bounds' (the series' last analyzed week): the
		# done count the window's query yields equals the `week` payload's
		# count of done rows
		# a done session is seeded on today so both sides count at least one -
		# 0 == 0 would hold with either anchor and prove nothing - and removed
		# after, since later fixtures count sessions by position
		mon_of_today = "date('${ctx.today}', '-' || ((CAST(strftime('%w','${ctx.today}') AS INTEGER) + 6) % 7) || ' days')"
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO activities (id, name, sport_type, start_local, moving_time, distance, elevation) VALUES (9502, 'cross-surface done ride', 'Ride', '${ctx.today}T07:00:00Z', 3600, 25000, 0);")
		cs_done = Str.trim(strjq!(ctx, ["plan", "add", "${ctx.today}", "endurance", "cross-surface done", "counted by both surfaces"], ".data.id"))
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
		plan_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'db\\.query!\\(\"WITH anchor AS \\(SELECT date\\(date\\(.now., ...today_mod..\\)[^\"]*plan_current[^\"]*\"' | sed 's/^db\\.query!(\"//; s/\"$//; s/..today_mod./${fx_mod}/'"))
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
		anchor_expr = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE \"date\\('now', '..today_mod.'\\)\" | head -1 | sed 's/..today_mod./840 minutes/'"))
		window_today = Str.trim(sh!("TZ=Etc/GMT+12 sqlite3 '${ctx.db}' \"SELECT ${anchor_expr};\""))
		athlete_today = Str.trim(sh!("TZ=Pacific/Kiritimati date +%F"))
		machine_today = Str.trim(sh!("TZ=Etc/GMT+12 date +%F"))
		anchor_sites = Str.trim(sh!("cat src/viz/Db*.roc | grep -c \"'now', '..today_mod.'\""))
		local_sites = Str.trim(sh!("cat src/viz/Db*.roc | grep -c \"'now', 'localtime')\\|date('now', '-'\\|strftime('%Y-%m', 'now')\""))
		check!("the window's calendar anchor, read from its source, names the athlete's day under a far zone and never the machine's (${window_today} vs ${athlete_today}/${machine_today})", !Str.is_empty(anchor_expr) and window_today == athlete_today and window_today != machine_today)?
		check!("...and every window loader that reads the calendar spells that anchor (the plan strip, the plan rows, the unlinked activities, the week's load strip, both curve windows, the most-trained family, the open month, the strength weeks, the strength month in progress, the lifts' trends' today, the lifts' next days in the plan and the coach corner's day); none anchors on localtime or on UTC's now (${anchor_sites}/${local_sites})", anchor_sites == "13" and local_sites == "0")?
		# the coach corner's day and time are the athlete's: the window's bus
		# note query, read from its source with the modifier a zone at UTC+14
		# resolves to, reads a directive five minutes past the athlete's
		# midnight as today at 00:05, though its UTC day is the day before, and
		# one five minutes before that midnight as yesterday at 23:55
		bus_q = Str.trim(sh!("cat src/viz/DbBus.roc | grep -oE \"SELECT CAST\\(CASE WHEN date\\(created_at[^\\\"]*FROM viz_directives ORDER BY id DESC LIMIT 1\" | head -1 | sed 's/..today_mod./840 minutes/g'"))
		local_midnight = "datetime(date('now', '840 minutes'), '-840 minutes')"
		note_at! = |at| Str.trim(sql!(ctx.db, "SELECT dy || '/' || tm FROM (WITH viz_directives AS (SELECT 1 AS id, datetime(${local_midnight}, '${at}') AS created_at, 0 AS view, -1 AS range, '' AS cursor_day) ${bus_q});"))
		after_midnight = note_at!("+5 minutes")
		before_midnight = note_at!("-5 minutes")
		yesterday = Str.trim(sql!(ctx.db, "SELECT strftime('%m-%d', date('now', '840 minutes', '-1 day'));"))
		check!("the coach corner, read by the window's bus note query from its source, names the athlete's day across their midnight (${after_midnight}, ${before_midnight})", !Str.is_empty(bus_q) and after_midnight == "/00:05" and before_midnight == "${yesterday}/23:55")?
		# end-of-week CTL: weekly_ramp's newest week vs the load series on that
		# week's last loaded day, both in thousandths
		wk_ctl = Str.trim(sql!(ctx.db, "SELECT CAST(ROUND(ctl_end * 1000) AS INTEGER) FROM weekly_ramp ORDER BY wk DESC LIMIT 1;"))
		wk_day = Str.trim(sql!(ctx.db, "SELECT MAX(dl.day) FROM daily_load dl, (SELECT wk FROM weekly_ramp ORDER BY wk DESC LIMIT 1) w WHERE dl.day >= w.wk AND dl.day < date(w.wk, '+7 days');"))
		cli_ctl = strjq!(ctx, ["load", "30"], "[.data[] | select(.day == \"${wk_day}\") | (.ctl * 1000 | round)] | first | tostring")
		check!("the CLI load series and weekly_ramp agree on end-of-week CTL (${wk_ctl} on ${wk_day})", !Str.is_empty(wk_day) and wk_ctl == cli_ctl)?
		# the four-week average: weekly_ramp's newest week judges the four
		# weeks to the series' last day, the figure `summary` prints as
		# ramp_28d_avg, both in thousandths; a view that leaves the week
		# unjudged (NULL) meets a summary that prints its 0 (ADR 0031)
		wk_four = Str.trim(sql!(ctx.db, "SELECT COALESCE(CAST(ROUND(ramp_4wk * 1000) AS INTEGER), 'null') FROM weekly_ramp ORDER BY wk DESC LIMIT 1;"))
		cli_four = strjq!(ctx, ["summary"], ".data.ramp_28d_avg * 1000 | round | tostring")
		check!("summary's 28-day ramp and weekly_ramp's four-week average for the running week agree (${wk_four} vs ${cli_four})", if (wk_four == "null") cli_four == "0" else !Str.is_empty(wk_four) and wk_four == cli_four)?
		# hard seconds through the LISTING (whose hard_s is the intensity view's
		# number; the detail command's hard_s is the HR-zone quantity, with the
		# power split under its own names) vs the view. The fixture's organic
		# sessions all classify easy here, so a known-hard one is seeded (pi_*
		# columns and no HR stream, so the view's power/pace arm is the one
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
		_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_focus_error (id INTEGER PRIMARY KEY CHECK (id = 1), failed_at TEXT NOT NULL, error TEXT NOT NULL); INSERT OR REPLACE INTO viz_focus_error (id, failed_at, error) VALUES (1, 'not a time', CAST(x'00ff' AS TEXT));")
		check!("doctor is unmoved by a hostile bus", strjq!(ctx, ["doctor"], ".data.activities") == base_acts)?
		check!("summary is unmoved by a hostile bus", strjq!(ctx, ["summary"], ".data | tojson") == base_ctl)?
		check!("plan still answers over a hostile bus", strjq!(ctx, ["plan"], ".data | has(\"summary\") | tostring") == "true")?
		check!("viz still refuses honestly over a hostile bus", strjq!(ctx, ["viz"], ".error.code") == "no_viz_capabilities")?
		# ...and with the bus tables deleted entirely
		_ = sql!(ctx.db, "DROP TABLE viz_directives;")
		_ = sql!(ctx.db, "DROP TABLE viz_focus;")
		_ = sql!(ctx.db, "DROP TABLE viz_focus_error;")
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
		# the payload's flagship guarantee is published == enforced. The range is
		# spelled four times: published (caps_fields) and refused (refusals_for)
		# in src/viz/Directive.roc, applied by the two directive.range arms in
		# src/viz/UpdateBoard.roc and src/viz/UpdateCurve.roc, and refused
		# before the write by `stride viz show` through core.Bus.range_days. This
		# compares the number sets across the four, so widening or narrowing any
		# one alone fails here by name.
		range_parity = Str.trim(sh!("caps=$(grep 'name: \"range\"' src/viz/Directive.roc | grep -oE '[0-9]+' | LC_ALL=C sort -n | tr '\\n' ' '); enf=$(grep 'not 30/60/90' src/viz/Directive.roc | grep -oE 'dv.range != [0-9]+' | grep -oE '[0-9]+$' | LC_ALL=C sort -nu | tr '\\n' ' '); appb=$(grep -oE 'directive.range == [0-9]+' src/viz/UpdateBoard.roc | grep -oE '[0-9]+$' | LC_ALL=C sort -nu | tr '\\n' ' '); appc=$(grep -oE 'directive.range == [0-9]+' src/viz/UpdateCurve.roc | grep -oE '[0-9]+$' | LC_ALL=C sort -nu | tr '\\n' ' '); bus=$(grep -F 'range_days = [' src/core/Bus.roc | grep -oE '[0-9]+' | LC_ALL=C sort -nu | tr '\\n' ' '); if [ -n \"$caps\" ] && [ -n \"$enf\" ] && [ -n \"$appb\" ] && [ -n \"$appc\" ] && [ \"$caps\" = \"$enf\" ] && [ \"$caps\" = \"$appb\" ] && [ \"$caps\" = \"$appc\" ] && [ \"$caps\" = \"$bus\" ]; then echo same; else echo \"caps=$caps enf=$enf board=$appb curve=$appc bus=$bus\"; fi"))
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
		# the coach panel's flag as the window published it, and unpublished
		# from a window that published none
		check!("viz reports the coach panel unpublished when the window published no flag", strjq!(ctx, ["viz"], ".data.coach_panel") == "unpublished")?
		_ = sql!(ctx.db, "INSERT INTO viz_capabilities (key, value) VALUES ('coach_panel','on');")
		check!("...and the flag the window published once it did", strjq!(ctx, ["viz"], ".data.coach_panel") == "on")?
		# a failed save of the window's layout, served from viz_state while the
		# window keeps its record, and none when it keeps none
		check!("viz reports no layout save failure when the window recorded none", strjq!(ctx, ["viz"], ".data | (.coach_panel_error_known | tojson) + \"/\" + .coach_panel_error + \"/\" + .coach_panel_error_at") == "false//")?
		_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL); INSERT OR REPLACE INTO viz_state (key, value) VALUES ('coach_save_error', 'database is locked'), ('coach_save_error_at', '2026-12-11 10:00:00');")
		check!("...and the failed save the window recorded, with its time", strjq!(ctx, ["viz"], ".data | (.coach_panel_error_known | tojson) + \"/\" + .coach_panel_error + \"/\" + .coach_panel_error_at") == "true/database is locked/2026-12-11 10:00:00")?
		_ = sql!(ctx.db, "DROP TABLE viz_state;")
		# the focus row, judged for the reader. Absent first: no table yet.
		check!("viz reports no focus when the window never wrote one", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.age_seconds | tostring)") == "false/false/-1")?
		check!("...and its human screen says so in words, and names a request as one", Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "focus: none - the window is not open") and Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "window protocol 1, published ") and !(Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "bus protocol")))?
		_ = sql!(ctx.db, "INSERT INTO viz_capabilities (key, value) VALUES ('focus_staleness_seconds','90');")
		check!("...and the focus staleness the window published, as a number", strjq!(ctx, ["viz"], ".data.focus_staleness_seconds | tojson") == "90")?
		_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER);")
		_ = sql!(ctx.db, "INSERT INTO viz_focus (id, updated_at, view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id) VALUES (1, datetime('now'), 2, 90, NULL, '2099-01-02', NULL, 4242, NULL);")
		check!("a row written just now is present and live, with its ids", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring) + \"/\" + (.trace_id | tostring) + \"/\" + (.ghost_id | tostring) + \"/\" + .trace_day") == "true/true/4242/-1/2099-01-02")?
		check!("...and its age is seconds, not minutes", sfloat(strjq!(ctx, ["viz"], ".data.focus.age_seconds")) < 30.0)?
		# the focused view is named beside its id from the list the window
		# published, empty when that list names no such id, so a reader never
		# maps the number to a tab by position
		check!("a focused view the published list lacks has an empty name", strjq!(ctx, ["viz"], ".data.focus | (.view | tostring) + \"/\" + (.view_name | tojson)") == "2/\"\"")?
		_ = sql!(ctx.db, "INSERT INTO viz_views (id, name) VALUES (6,'zones'); UPDATE viz_focus SET view = 6;")
		check!("...and one it lists is served by the name the window published for it", strjq!(ctx, ["viz"], ".data.focus | (.view | tostring) + \"/\" + .view_name") == "6/zones")?
		check!("...and the human screen names it beside the id", Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "focus: live - view 6 (zones), "))?
		_ = sql!(ctx.db, "DELETE FROM viz_views WHERE id = 6; UPDATE viz_focus SET view = 2;")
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
		# the map's open place and every place, read empty from a table without
		# their columns and served once the window writes them, the places one
		# to a line in the row and a list in the payload
		check!("a focus table without the place columns reads no place and no places", strjq!(ctx, ["viz"], ".data.focus | (.place | tojson) + \"/\" + (.places | tojson)") == "\"\"/[]")?
		_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN place TEXT; ALTER TABLE viz_focus ADD COLUMN places TEXT; UPDATE viz_focus SET place = 'Tripton 2, Dec 14', places = 'Homeville 3, Oct 20' || char(10) || 'Tripton 2, Dec 14';")
		check!("...and once the window writes them the open place and every place are served", strjq!(ctx, ["viz"], ".data.focus | .place + \"/\" + (.places | join(\"|\"))") == "Tripton 2, Dec 14/Homeville 3, Oct 20|Tripton 2, Dec 14")?
		# the window's own sync: a table without its columns reads none, and
		# what the window writes is served beside the engine's own last sync,
		# which is read from config whether or not a window reported anything
		prior_sync = Str.trim(sql!(ctx.db, "SELECT COALESCE((SELECT value FROM config WHERE key = 'last_sync_epoch'), 'none');"))
		_ = sql!(ctx.db, "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', '1764756000');")
		check!("a focus table without the sync columns reads the update as none, the last sync from config", strjq!(ctx, ["viz"], ".data.focus.sync | .state + \"/\" + (.new | tostring) + \"/\" + .last_sync") == "none/0/2025-12-03T10:00:00Z")?
		_ = sql!(ctx.db, "ALTER TABLE viz_focus ADD COLUMN sync_state TEXT; ALTER TABLE viz_focus ADD COLUMN sync_new INTEGER; UPDATE viz_focus SET sync_state = 'synced', sync_new = 3;")
		check!("...and once the window writes it the update is served", strjq!(ctx, ["viz"], ".data.focus.sync | .state + \"/\" + (.new | tostring)") == "synced/3")?
		_ = sql!(ctx.db, "DELETE FROM config WHERE key = 'last_sync_epoch';")
		check!("...and a database never synced serves no last sync", strjq!(ctx, ["viz"], ".data.focus.sync.last_sync | tojson") == "\"\"")?
		_ = sql!(ctx.db, if (prior_sync == "none") "DELETE FROM config WHERE key = 'last_sync_epoch';" else "INSERT OR REPLACE INTO config (key, value) VALUES ('last_sync_epoch', '${prior_sync}');")
		_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now', '-1000 seconds');")
		check!("a row older than the focus staleness is present but not live", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.live | tostring)") == "true/false")?
		# ...and the sync state a window wrote is served only while its row is
		# live: a window killed mid-run leaves running behind
		_ = sql!(ctx.db, "UPDATE viz_focus SET sync_state = 'running';")
		check!("...and its sync state reads none, never the running a dead window left", strjq!(ctx, ["viz"], ".data.focus.sync.state") == "none")?
		# the boundary is inclusive. The write stamps one clock and the read
		# computes the age from another, across a process spawn, so 89 s leaves
		# one second for the wall clock to tick between them; 1000 s above
		# already pins the far side, and 90 exactly would flake, never lie
		_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now', '-89 seconds');")
		check!("a row one second inside the staleness boundary is still live", strjq!(ctx, ["viz"], ".data.focus.live | tostring") == "true")?
		# a focus write the window could not make: it records the failure in
		# viz_focus_error, a table of its own since the write that failed may
		# be the row's, and the command serves it while it is current - stamped
		# at or after the row's last write - under a flag, never as a bare
		# empty string
		we_of = ".data.focus | (.write_error_known | tostring) + \"/\" + .write_error + \"/\" + .write_error_at"
		check!("a database whose window predates the record serves no write error", strjq!(ctx, ["viz"], we_of) == "false//")?
		_ = sql!(ctx.db, "CREATE TABLE IF NOT EXISTS viz_focus_error (id INTEGER PRIMARY KEY CHECK (id = 1), failed_at TEXT NOT NULL, error TEXT NOT NULL); INSERT INTO viz_focus_error (id, failed_at, error) VALUES (1, datetime('now'), 'database is locked');")
		we_at = Str.trim(sql!(ctx.db, "SELECT failed_at FROM viz_focus_error;"))
		check!("a failure recorded after the row's last write is served beside the row, with its time (${we_at})", we_at != "" and strjq!(ctx, ["viz"], we_of) == "true/database is locked/${we_at}")?
		check!("...and the human screen names it under the focus line", Str.contains(stride_human!(ctx.bin, ctx.home, ["viz"]), "focus write failed at ${we_at}: database is locked - the focus above may be behind the window"))?
		_ = sql!(ctx.db, "UPDATE viz_focus_error SET failed_at = (SELECT updated_at FROM viz_focus WHERE id = 1);")
		check!("a failure stamped in the row's own second is still served", strjq!(ctx, ["viz"], ".data.focus.write_error_known | tostring") == "true")?
		_ = sql!(ctx.db, "UPDATE viz_focus_error SET failed_at = datetime('now', '-200 seconds');")
		check!("a failure a later write overtook is not served", strjq!(ctx, ["viz"], we_of) == "false//")?
		check!("...nor named on the human screen", lacks!(stride_human!(ctx.bin, ctx.home, ["viz"]), "focus write failed"))?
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
		# with no row at all - the window's first write failed - a record is
		# current, so the coach reads why nothing is there
		_ = sql!(ctx.db, "UPDATE viz_focus_error SET failed_at = datetime('now', '-200 seconds'), error = 'disk I/O error';")
		check!("a failure recorded with no focus row is served", strjq!(ctx, ["viz"], ".data.focus | (.present | tostring) + \"/\" + (.write_error_known | tostring) + \"/\" + .write_error") == "false/true/disk I/O error")?
		_ = sql!(ctx.db, "DROP TABLE viz_focus_error;")
		_ = sql!(ctx.db, "DROP TABLE viz_focus;")
		# the NAMES the window publishes equal the directive columns the bus DDL
		# creates (the CREATE TABLE and every ADD COLUMN in core.Bus), minus the
		# row's own bookkeeping (id, created_at, consumed, status, error, applied_at,
		# result), in both directions, so a column added to the DDL and not
		# published fails here. Not pinned: the
		# accepts text (prose), and whether update!'s resolver acts on a field. An
		# empty extraction fails rather than matching empty against empty.
		field_parity = Str.trim(sh!("pub=$(awk '/^[[:space:]]*caps_fields = \\[/{p=1} p{print} p&&/\\]/{exit}' src/viz/Directive.roc | grep -oE 'name: \"[a-z_]+\"' | sed 's/name: \"//; s/\"//' | LC_ALL=C sort -u | tr '\\n' ' '); q=$({ grep 'CREATE TABLE IF NOT EXISTS viz_directives (' src/core/Bus.roc | sed 's/.*viz_directives (//; s/)[^)]*$//' | tr ',' '\\n' | awk '{print $1}'; grep -oE 'ALTER TABLE viz_directives ADD COLUMN [a-z_]+' src/core/Bus.roc | awk '{print $NF}'; } | grep -vxE 'id|created_at|consumed|status|error|applied_at|result' | LC_ALL=C sort -u | tr '\\n' ' '); if [ -n \"$pub\" ] && [ \"$pub\" = \"$q\" ]; then echo same; else echo \"pub=$pub q=$q\"; fi"))
		check!("the published field names equal the columns the poll reads (${field_parity})", field_parity == "same")?
		# the accepts text of every field is prose the binary never reads, so each
		# claim it makes that the code also makes is compared across the two
		# spellings, as the range set is above. The view ids: the view field's
		# accepts is view_accepts, written from the ids caps_views lists,
		# refusals_for refuses every id caps_views does not list, and caps_views
		# ends on last_view. The tabs that text names are pinned to caps_views by
		# the window's own expects.
		view_parity = Str.trim(sh!("acc=$(grep -E '^[[:space:]]*last_view = [0-9]+' src/viz/Directive.roc | grep -oE '[0-9]+$'); wired=$(grep -c 'name: \"view\", kind: \"integer\", accepts: view_accepts' src/viz/Directive.roc); from=$(grep -c 'view_accepts = \"[$][{]Str[.]join_with[(]List[.]map[(]caps_views, ' src/viz/Directive.roc); enf=$(grep -c 'dv[.]view >= 0 and !(List[.]any(caps_views, |cv| cv[.]id == dv[.]view))' src/viz/Directive.roc); lst=$(grep -oE 'caps_views = List\\.map\\(\\[[^]]*\\]' src/viz/Directive.roc | grep -oE '[0-9]+' | tail -1); if [ -n \"$acc\" ] && [ \"$wired\" = 1 ] && [ \"$from\" = 1 ] && [ \"$enf\" = 1 ] && [ \"$acc\" = \"$lst\" ]; then echo same; else echo \"acc=$acc wired=$wired from=$from enf=$enf list=$lst\"; fi"))
		check!("the published view ids equal the refused ids and the listed views (${view_parity})", view_parity == "same")?
		# each day and id field names WHERE a value must exist - the form-board
		# series or the trace picker - and its refusal names the same place. The
		# accepts side reads the FIRST of the two nouns it finds, so an accepts
		# string must name only the place its value lives in, never both.
		noun_parity = Str.trim(sh!("out=''; for f in cursor_day trace_day ghost_day trace_id ghost_id; do a=$(grep \"name: \\\"$f\\\"\" src/viz/Directive.roc | grep -oE 'series|picker' | head -1); r=$(grep -oE \"\\\"$f [$][{][^\\\"]*not in the (series|picker)\" src/viz/Directive.roc | grep -oE '(series|picker)$' | head -1); if [ -z \"$a\" ] || [ \"$a\" != \"$r\" ]; then out=\"$out $f:$a/$r\"; fi; done; if [ -z \"$out\" ]; then echo same; else echo \"$out\"; fi"))
		check!("every day and id field's accepts names the place its refusal names (${noun_parity})", noun_parity == "same")?
		# an id takes precedence over a day: both id accepts say so, and in both
		# resolvers the id branch is tried before the day branch
		prec_parity = Str.trim(sh!("ti=$(grep -nE 'directive\\.trace_id >= 0\\)? \\(sel_for_id' src/viz/UpdateTrace.roc | cut -d: -f1); td=$(grep -nE 'directive\\.trace_day != \"\"\\)? \\(sel_for_day' src/viz/UpdateTrace.roc | cut -d: -f1); gi=$(grep -nE 'directive\\.ghost_id >= 0\\)? \\(ghost_for_id' src/viz/UpdateTrace.roc | cut -d: -f1); gd=$(grep -nE 'directive\\.ghost_day != \"\"\\)? \\(ghost_for_day' src/viz/UpdateTrace.roc | cut -d: -f1); pr=$(grep -cE 'name: \"(trace_id|ghost_id)\".*precedence' src/viz/Directive.roc); if [ -n \"$ti\" ] && [ -n \"$td\" ] && [ -n \"$gi\" ] && [ -n \"$gd\" ] && [ \"$ti\" -lt \"$td\" ] && [ \"$gi\" -lt \"$gd\" ] && [ \"$pr\" = 2 ]; then echo same; else echo \"ti=$ti td=$td gi=$gi gd=$gd precedence=$pr\"; fi"))
		check!("an id resolves before a day in both resolvers, and both id accepts say so (${prec_parity})", prec_parity == "same")?
		# 'none' dismisses: both ghost accepts say so, the resolver has the
		# branch, and every ghost refusal segment stands down on it. A segment opens
		# with `(if (dv.ghost_...` on one line, or `(` alone with `if dv.ghost_... {`
		# on the next when its branch is a block; the pattern takes both. The six
		# segments are pinned, so a layout the pattern misses fails here rather than
		# shrinking both counts together.
		none_parity = Str.trim(sh!("na=$(grep -cE \"name: \\\"ghost_(day|id)\\\".*'none'\" src/viz/Directive.roc); nr=$(grep -c 'directive.ghost_day == \"none\"' src/viz/UpdateTrace.roc); m=$(grep -cE '(\\(|^[[:space:]]*)if \\(?dv\\.ghost_(id >= 0|day != \"\")' src/viz/Directive.roc); g=$(grep -E '(\\(|^[[:space:]]*)if \\(?dv\\.ghost_(id >= 0|day != \"\")' src/viz/Directive.roc | grep -c '!= \"none\"'); if [ \"$na\" = 2 ] && [ \"$nr\" = 1 ] && [ \"$m\" = 6 ] && [ \"$m\" = \"$g\" ]; then echo same; else echo \"accepts=$na resolver=$nr segments=$m guarded=$g\"; fi"))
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
		check!("...and each directive's view is named from the published list, empty for an id it lacks", strjq!(ctx, ["viz"], "[.data.history[] | (.view | tostring) + \"=\" + .view_name] | join(\",\")") == "0=form-board,2=")?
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
		cap_accepts = Str.trim(sh!("grep 'name: \"capture\"' src/viz/Directive.roc | grep -oE \"'(png|webm_start|webm_stop)'\" | LC_ALL=C sort -u | tr -d \"'\" | tr '\\n' ' '"))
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
		check!("viz payload conforms to its schema", payload_conforms!("stride viz", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz", ".data", "viz"))?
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
	# ── viz picks: the coach's picks for an ask, stored in the bus's
	# coordination tables, read back, refused when wrong, and steering a live
	# window that publishes exercise= to the first pick
	b_viz_picks! : Ctx => Try({}, _)
	b_viz_picks! = |ctx| {
		file = "${ctx.home}/e2e-picks.json"
		_ = sh!("printf '%s' '{\"asked\": \"some exercise for pulls $(touch e2e_ran) `touch e2e_ran`\", \"left_out\": \"left out: pull-ups, because you said they are out of reach yet\", \"picks\": [{\"id\": \"lat-pulldown\", \"reason\": \"a machine guides the pull\"}, {\"id\": \"band-row\", \"reason\": \"a band you said you own\"}, {\"id\": \"inverted-row\", \"reason\": \"a bar at hip height you have\"}]}' > '${file}'")
		# a window that has published its tables and no focus yet: the check
		# before this one drops them, and the picks check leaves them dropped
		_ = sql!(ctx.db, "DROP TABLE IF EXISTS viz_capabilities; DROP TABLE IF EXISTS viz_views; DROP TABLE IF EXISTS viz_fields; DROP TABLE IF EXISTS viz_focus; DROP TABLE IF EXISTS viz_picks; DROP TABLE IF EXISTS viz_ask; CREATE TABLE viz_capabilities (key TEXT PRIMARY KEY, value TEXT NOT NULL); CREATE TABLE viz_views (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE viz_fields (field TEXT PRIMARY KEY, kind TEXT NOT NULL, accepts TEXT NOT NULL); CREATE TABLE viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, trace_id INTEGER, ghost_id INTEGER); INSERT INTO viz_capabilities (key, value) VALUES ('protocol','1'),('staleness_seconds','600'),('focus_staleness_seconds','90'),('published_at',datetime('now')); INSERT INTO viz_views (id, name) VALUES (0,'form-board'),(9,'lifts');")
		check!("viz picks alone, before any set, answers known false", strjq!(ctx, ["viz", "picks"], ".data | [.known, (.picks | length)] | map(tostring) | join(\"/\")") == "false/0")?
		check!("the viz picks payload conforms to its schema", validate_schema!(ctx, "viz picks", "viz_picks") == "")?
		stored = strjq!(ctx, ["viz", "picks", file], ".data | [.shown_code, .directive_id, (.picks | map(.name) | join(\",\"))] | map(tostring) | join(\"/\")")
		check!("viz picks stores a set from a file, with no window running, steering nothing (${stored})", stored == "no_window/-1/Lat Pulldown,Band Row,Inverted Row")?
		raw = stride!(ctx.bin, ctx.home, ["viz", "picks"])
		check!("viz picks read back writes directive_id as a whole number", Str.contains(raw, "\"directive_id\":-1") and !(Str.contains(raw, "\"directive_id\":-1.")))?
		check!("viz picks of a stored set conforms to its schema", validate_schema!(ctx, "viz picks '${file}'", "viz_picks") == "")?
		back = strjq!(ctx, ["viz", "picks"], ".data | [.asked, .left_out, (.picks | map(.id) | join(\",\"))] | join(\"|\")")
		check!("...and reads it back as stored, the ask as text and left_out without its label (${back})", back == "some exercise for pulls $(touch e2e_ran) `touch e2e_ran`|pull-ups, because you said they are out of reach yet|lat-pulldown,band-row,inverted-row")?
		wrong = Str.trim(sh!("printf '%s' '{\"asked\": \"pulls\", \"left_out\": \"\", \"picks\": [{\"id\": \"lat-pulldown\", \"reason\": \"a\"}, {\"id\": \"Lat Pulldown\", \"reason\": \"b\"}, {\"id\": \"band-row\", \"reason\": \"c\"}]}' | HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz picks - | jq -r '.error.code + \"|\" + .error.message'; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz picks | jq -r '.data.picks[0].id'"))
		check!("viz picks refuses an id the library lacks, naming the pick, and keeps the last set (${wrong})", wrong == "bad_picks|pick 2: \"Lat Pulldown\" is no exercise of the library; `stride exercises` gives each one's id; nothing was stored\nlat-pulldown")?
		_ = sql!(ctx.db, "INSERT INTO viz_fields (field, kind, accepts) VALUES ('view', 'integer', 'x'), ('exercise', 'text', 'x'); INSERT OR REPLACE INTO viz_focus (id, updated_at, view, range) VALUES (1, datetime('now'), 0, 30);")
		steered = strjq!(ctx, ["viz", "picks", file], ".data | [.shown_code, .window_live] | map(tostring) | join(\"/\")")
		row = Str.trim(sql!(ctx.db, "SELECT view || '|' || exercise FROM viz_directives ORDER BY id DESC LIMIT 1;"))
		opened = strjq!(ctx, ["viz", "show", "exercise=band-row"], ".data.exercise")
		show_row = Str.trim(sql!(ctx.db, "SELECT exercise FROM viz_directives ORDER BY id DESC LIMIT 1;"))
		_ = sql!(ctx.db, "UPDATE viz_directives SET consumed = 1, status = 'superseded' WHERE consumed = 0; DROP TABLE viz_directives; DROP TABLE viz_focus; DROP TABLE viz_capabilities; DROP TABLE viz_views; DROP TABLE viz_fields;")
		check!("with a live window that publishes exercise=, viz picks steers the lifts tab to the first pick (${steered}, ${row})", steered == "steered/true" and row == "9|lat-pulldown")?
		check!("viz show exercise= writes the exercise of the library to open (${opened}, ${show_row})", opened == "band-row" and show_row == "band-row")?
		check!("...and nothing in the stored ask ran", Str.trim(sh!("test -e '${ctx.home}/e2e_ran' && echo ran; test -e e2e_ran && echo ran")) == "")
	}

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
		# a bus with every column and no record table gains the record table
		# on the next tick: the sentinel counts it
		_ = sql!(ctx.db, "DROP TABLE IF EXISTS viz_focus_error;")
		_ = strjq!(ctx, ["viz", "tick"], ".data.found")
		check!("a bus without the focus error table gains it on the next tick", Str.trim(sql!(ctx.db, "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'viz_focus_error';")) == "1")?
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
		# short is refused by name whatever its value, the refusal naming the
		# value asked
		_ = sql!(ctx.db, "INSERT INTO viz_directives (view, short) VALUES (1, 1);")
		check!("a directive asking for the short rungs is refused by name", strjq!(ctx, ["viz", "tick"], ".data | .status + \"/\" + .error") == "applied_partial/short 1 refused: the power view shows no duration under 5 minutes")?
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
		check!("viz tick payload conforms to its schema", payload_conforms!("stride viz tick", "HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz tick", ".data", "viz_tick"))?
		_ = sql!(ctx.db, "DROP TABLE viz_directives; DROP TABLE viz_focus;")
		Ok({})
	}

	# `stride viz show` writes one directive row with every value bound, and
	# refuses before the write anything the window would refuse: a database no
	# window has published to, a view it did not publish, and any value
	# outside its field's vocabulary. `--wait` reads the row until the window
	# closes it, here closed by `stride viz tick`, the window's own cycle run
	# headless; with no live window it answers at once, and with a live one
	# that never answers it gives up after its published wait.
	b_viz_show! : Ctx => Try({}, _)
	b_viz_show! = |ctx| {
		_ = sql!(ctx.db, "DROP TABLE IF EXISTS viz_directives; DROP TABLE IF EXISTS viz_focus; DROP TABLE IF EXISTS viz_capabilities; DROP TABLE IF EXISTS viz_views; DROP TABLE IF EXISTS viz_fields;")
		exit_of! = |args| Str.trim(sh!("HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${args} >/dev/null 2>&1; echo $?"))
		rows! = |{}| Str.trim(sql!(ctx.db, "SELECT count(*) FROM viz_directives;"))
		check!("viz show before any window publish answers no_viz_capabilities", strjq!(ctx, ["viz", "show", "view=0"], ".error.code") == "no_viz_capabilities")?
		check!("...exits 1 and writes nothing, not even the bus tables", exit_of!("viz show view=0") == "1" and Str.trim(sql!(ctx.db, "SELECT count(*) FROM sqlite_master WHERE name = 'viz_directives';")) == "0")?
		_ = sql!(ctx.db, "CREATE TABLE viz_capabilities (key TEXT PRIMARY KEY, value TEXT NOT NULL); CREATE TABLE viz_views (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE viz_fields (field TEXT PRIMARY KEY, kind TEXT NOT NULL, accepts TEXT NOT NULL); INSERT INTO viz_capabilities (key, value) VALUES ('protocol','1'),('staleness_seconds','600'),('focus_staleness_seconds','90'),('published_at',datetime('now')); INSERT INTO viz_views (id, name) VALUES (0,'form-board'),(1,'power'),(2,'session-trace'),(15,'settings');")
		# every field the command takes, written as one row and read back column by column
		shown = stride!(ctx.bin, ctx.home, ["viz", "show", "view=2", "trace_id=20355183143", "range=60", "cursor_day=2026-12-01", "ghost_day=none", "family=pace:Run@treadmill", "layers=blocks,heart_rate", "capture=png", "pane=coach", "setting=units=imperial", "place=1", "map_id=777"])
		id = Str.trim(sh!("printf '%s' '${shown}' | jq -r '.data.id'"))
		check!("viz show answers the row's id, pending, with no window live and no wait (${shown})", Str.trim(sh!("printf '%s' '${shown}' | jq -r '.data | [.status, .waited, .window_live, .view_name, .trace_id] | map(tostring) | join(\"/\")'")) == "pending/false/false/session-trace/20355183143")?
		row = Str.trim(sql!(ctx.db, "SELECT view || '|' || trace_id || '|' || range || '|' || cursor_day || '|' || ghost_day || '|' || family || '|' || layers || '|' || capture || '|' || pane || '|' || setting || '|' || place || '|' || map_id || '|' || (trace_day IS NULL) || (ghost_id IS NULL) || (short IS NULL) || '|' || status || '|' || consumed FROM viz_directives WHERE id = ${id};"))
		check!("...and the row holds every value exactly, NULL in each field not given (${row})", row == "2|20355183143|60|2026-12-01|none|pace:Run@treadmill|blocks,heart_rate|png|coach|units=imperial|1|777|111|pending|0")?
		check!("...its columns all there: the command migrated the bus before it wrote", Str.contains(sql!(ctx.db, "SELECT group_concat(name, ' ') FROM pragma_table_info('viz_directives');"), "setting"))?
		check!("the viz show payload conforms to its schema", validate_schema!(ctx, "viz show view=1", "viz_show") == "")?
		# a lift on record, named in another case, is written and answered as the
		# athlete logged it
		_ = sql!(ctx.db, "INSERT INTO activities (id, name, sport_type, start_local, moving_time, distance) VALUES (9981, 'lift for viz show', 'WeightTraining', '2026-12-01T07:00:00', 1800, 0); INSERT INTO strength_sets (activity_id, ordinal, exercise, sets, reps, weight_kg, source) VALUES (9981, 1, 'Goblet Squat', 3, 10, 16.0, 'manual');")
		logged = "Goblet Squat"
		asked = "goblet squat"
		lifted = stride!(ctx.bin, ctx.home, ["viz", "show", "lift=${asked}"])
		lift_id = Str.trim(sh!("printf '%s' '${lifted}' | jq -r '.data.id'"))
		answered = Str.trim(sh!("printf '%s' '${lifted}' | jq -r '.data.lift'"))
		stored = Str.trim(sql!(ctx.db, "SELECT lift FROM viz_directives WHERE id = ${lift_id};"))
		unknown = strjq!(ctx, ["viz", "show", "lift=goblet"], ".error.code + \"|\" + .error.message")
		# the row goes before the checks, which stop the suite at the first failure
		_ = sql!(ctx.db, "DELETE FROM strength_sets WHERE activity_id = 9981; DELETE FROM activities WHERE id = 9981;")
		check!("viz show writes a lift on record named in another case as the athlete logged it (${logged})", answered == logged and stored == logged)?
		check!("...and refuses a name no logged lift has, naming the logged names that hold it (${unknown})", unknown == "bad_directive|lift goblet is not a lift on record; names that hold it: Goblet Squat; nothing was written")?
		# a field the running window did not publish is refused, naming it, so
		# a window from before it never answers applied to what it cannot show
		_ = sql!(ctx.db, "INSERT INTO viz_fields (field, kind, accepts) VALUES ('view', 'integer', 'x'), ('range', 'integer', 'x'); DELETE FROM viz_focus; INSERT INTO viz_focus (id, updated_at, view, range) VALUES (1, datetime('now'), 0, 30);")
		outdated = strjq!(ctx, ["viz", "show", "view=1", "mistake=knees"], ".error.code + \"|\" + .error.message")
		# the list a closed window left says nothing of the next one
		_ = sql!(ctx.db, "UPDATE viz_focus SET updated_at = datetime('now', '-1 hour');")
		closed = strjq!(ctx, ["viz", "show", "view=1", "exercise=band-row"], "(.error.code // .data.status)")
		_ = sql!(ctx.db, "DELETE FROM viz_fields; DELETE FROM viz_focus; DELETE FROM viz_directives WHERE id = (SELECT MAX(id) FROM viz_directives);")
		check!("...and writes the request when no window runs, whatever fields an older one published (${closed})", closed == "pending")?
		check!("viz show refuses a field the running window did not publish and says to reopen Stride (${outdated})", outdated == "bad_directive|the running Stride window is older than mistake: quit Stride and open it again, then ask again; nothing was written")?
		# refusals: each is bad_directive, exit 1, and no row
		before = rows!({})
		refusals = [
			("view=7", "view 7 unknown: the window publishes 0 form-board, 1 power, 2 session-trace, 15 settings; nothing was written"),
			("range=45", "range 45 not 30/60/90; nothing was written"),
			("cursor_day=2026-02-30", "cursor_day 2026-02-30 is not a YYYY-MM-DD date; nothing was written"),
			("trace_id=abc", "trace_id abc is not an activity id; nothing was written"),
			("family=Bike", "family Bike not a sport family or pace:<sport>; nothing was written"),
			("capture=gif", "capture gif not png/webm_start/webm_stop; nothing was written"),
			("pane=Coach", "pane Coach not coach or views; nothing was written"),
			("setting=strava_refresh_token=x", "setting strava_refresh_token is not one the settings view writes; nothing was written"),
			("place=x", "place x is not a place index; nothing was written"),
			("form=right", "form right names no mistake: give mistake= too; nothing was written"),
			("short=1", "unknown field 'short'; the fields are view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, family, layers, capture, pane, setting, place, map_id, lift, mistake, form, muscle, exercise; nothing was written"),
		]
		wrong = List.join(List.map_try!(refusals, |(word, want)| Ok(if (strjq!(ctx, ["viz", "show", word], ".error.code + \"|\" + .error.message") == "bad_directive|${want}") [] else [word]))?)
		check!("viz show refuses each value the window would refuse, by name (wrong: ${Str.join_with(wrong, " ")})", List.is_empty(wrong))?
		check!("...each refusal exits 1 and writes no row", exit_of!("viz show range=45") == "1" and exit_of!("viz show view=7") == "1" and rows!({}) == before)?
		# --wait with no live window answers at once rather than waiting
		nowin = strjq!(ctx, ["viz", "show", "view=1", "--wait"], ".data | [.status, .waited, .window_live] | map(tostring) | join(\"/\")")
		check!("viz show --wait with no live window answers at once, pending (${nowin})", nowin == "pending/false/false")?
		check!("...and says so in its one line", Str.contains(stride_human!(ctx.bin, ctx.home, ["viz", "show", "view=1", "--wait"]), "written; no window is open, so it waits up to 600 seconds for one to start"))?
		# --wait with a live window: the window's cycle, run by viz tick, closes the row while the command reads it
		_ = sql!(ctx.db, "UPDATE viz_directives SET consumed = 1, status = 'superseded' WHERE consumed = 0; INSERT OR REPLACE INTO viz_focus (id, updated_at, view, range) VALUES (1, datetime('now'), 0, 30);")
		waited = Str.trim(sh!("( sleep 1; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz tick >/dev/null 2>&1 ) & HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz show view=1 range=90 --wait | jq -r '.data | [.status, .waited, .window_live, .error] | map(tostring) | join(\"/\")'; wait"))
		check!("viz show --wait with a live window reads the row until the window closes it (${waited})", waited == "applied/true/true/")?
		_ = sql!(ctx.db, "UPDATE viz_directives SET consumed = 1, status = 'superseded' WHERE consumed = 0;")
		waited_human = Str.trim(sh!("( sleep 1; HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz tick >/dev/null 2>&1 ) & HOME='${ctx.home}' STRIDE_FORMAT=human '${ctx.bin}' viz show view=1 capture=webm_stop --wait; wait"))
		check!("...and its one line names the window's verdict and refusal (${waited_human})", Str.ends_with(waited_human, " applied_partial: capture webm_stop refused: the headless tick has no window to capture") and Str.starts_with(waited_human, "request "))?
		# a live window that never answers: the wait is bounded by what the payload publishes
		_ = sql!(ctx.db, "UPDATE viz_directives SET consumed = 1, status = 'superseded' WHERE consumed = 0; INSERT OR REPLACE INTO viz_focus (id, updated_at, view, range) VALUES (1, datetime('now'), 0, 30);")
		bounded = Str.trim(sh!("s=$(date +%s); out=$(HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' viz show view=0 --wait | jq -r '.data | [.status, .waited, .wait_seconds] | map(tostring) | join(\"/\")'); e=$(date +%s); echo \"$out/$((e - s))\""))
		check!(
			"viz show --wait gives up pending after its published wait when the window never answers (${bounded})",
			match Str.split_on(bounded, "/") {
				["pending", "true", "10", secs] => str_to_i64(secs) >= 9 and str_to_i64(secs) <= 20
				_ => Bool.False
			},
		)?
		_ = sql!(ctx.db, "DROP TABLE viz_directives; DROP TABLE viz_focus; DROP TABLE viz_capabilities; DROP TABLE viz_views; DROP TABLE viz_fields;")
		Ok({})
	}

	# A configured zone is read once per command. Reading it starts a process
	# (`sh` here, PowerShell on Windows, whose start alone is slow), so a command
	# resolves the zone once and hands it down. A logging `sh` first on PATH
	# counts the runs of the zone script, the only `sh` call that names
	# zoneinfo; a broken shim counts 0, which fails as surely as a second read.
	b_zone_reads! : Ctx => Try({}, _)
	b_zone_reads! = |ctx| {
		shim = need("mktemp -d", Str.trim(sh!("mktemp -d")))?
		real = Str.trim(sh!("command -v sh"))
		_ = sh!("cat > '${shim}/sh' <<'SHIM'\n#!${real}\ncase \"$*\" in *zoneinfo*) echo z >> \"$(dirname \"$0\")/reads\" ;; esac\nexec ${real} \"$@\"\nSHIM\nchmod +x '${shim}/sh'")
		reads! = |args| {
			_ = sh!("rm -f '${shim}/reads'; PATH='${shim}':\"$PATH\" HOME='${ctx.home}' STRIDE_FORMAT=json '${ctx.bin}' ${args} >/dev/null 2>&1")
			n = Str.trim(sh!("[ -f '${shim}/reads' ] && wc -l < '${shim}/reads' || echo 0"))
			"${args}=${n}"
		}
		commands = ["doctor", "summary", "plan", "week", "stats", "season", "events", "zones", "'review' 'week'", "'power-curve' '30' 'Ride'", "'pace-curve' '30' 'Run'", "'project' '${ctx.d1}'", "analyze"]
		got = Str.join_with(List.map_try!(commands, |c| Ok(reads!(c)))?, " ")
		want = Str.join_with(List.map(commands, |c| "${c}=1"), " ")
		_ = sh!("rm -rf '${shim}'")
		check!("each command reads the configured zone once (${got})", got == want)
	}
}
