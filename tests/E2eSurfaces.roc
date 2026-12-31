# Offline checks of doctor, the offline weather refusal, device watts, human
# output, review and the empty reports.

import core.Words
import E2eKit exposing [Ctx, check!, check_near!, fixture_tz, lacks!, seed_pace_stream!, seed_power_stream!, sfloat, sh!, sql!, stride!, stride_env!, stride_human!, stride_status!, strjq!, validate_schema!]

E2eSurfaces :: [].{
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
		# `with_streams` counts a stored body other than '{}', the marker stored
		# when Strava has no streams for an activity: the marker and a NULL body
		# count as none, and a two-byte body that is not the marker counts like a
		# longer one
		ws_before = sfloat(strjq!(ctx, ["doctor"], ".data.with_streams"))
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation) VALUES (9420,'marker body','Ride','${ctx.today}T05:00:00Z',600,0,0),(9421,'null body','Ride','${ctx.today}T05:10:00Z',600,0,0),(9422,'two-byte body','Ride','${ctx.today}T05:20:00Z',600,0,0),(9423,'longer body','Ride','${ctx.today}T05:30:00Z',600,0,0); INSERT INTO streams (activity_id, raw_json) VALUES (9420,'{}'),(9421,NULL),(9422,'[]'),(9423,'{\"time\":{\"data\":[0,1]}}');")
		check_near!("doctor counts every stored stream body but the '{}' marker and NULL", sfloat(strjq!(ctx, ["doctor"], ".data.with_streams")), ws_before + 2.0, 0.001)?
		_ = sql!(ctx.db, "DELETE FROM streams WHERE activity_id IN (9420,9421,9422,9423); DELETE FROM activities WHERE id IN (9420,9421,9422,9423);")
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
		# every rung mapped to high reads high against a judged threshold, so the
		# fixture's unjudged ones are read as judged for this count and put back
		_ = sql!(ctx.db, "UPDATE activity_metrics SET ftp_source_used = 'e2e_judged' WHERE ftp_source_used = 'unjudged'; UPDATE activity_metrics SET pace_source_used = 'e2e_judged' WHERE pace_source_used = 'unjudged';")
		ch = strjq!(ctx, ["doctor"], ".data.coverage.total.high.sessions")
		_ = sql!(ctx.db, "UPDATE activity_metrics SET ftp_source_used = 'unjudged' WHERE ftp_source_used = 'e2e_judged'; UPDATE activity_metrics SET pace_source_used = 'unjudged' WHERE pace_source_used = 'e2e_judged';")
		check!("doctor counts a high-confidence session", sfloat(ch) >= 1.0)?
		check!("doctor counts a medium-confidence session", sfloat(strjq!(ctx, ["doctor"], ".data.coverage.total.medium.sessions")) >= 1.0)?
		# This must enumerate EVERY rung the code maps to `high`, including rtss and
		# erg_pace: a rung missing from this list leaves the mapping free to drop it.
		powr = strjq!(ctx, ["doctor"], "[.data.scored_by[] | select(.model==\"power_stream\" or .model==\"weighted_watts\" or .model==\"avg_watts\" or .model==\"rtss\" or .model==\"erg_pace\") | .n] | add // 0")
		check!("the high tier holds every rung mapped to high", ch == powr)?
		# coverage counts activities, not metrics rows: every session and its
		# moving time, each in one tier, the families adding up to the total
		cov_adds = strjq!(ctx, ["doctor"], ".data | .coverage.total as $t | [$t.sessions == .activities, $t.high.sessions + $t.medium.sessions + $t.low.sessions + $t.unscored.sessions == $t.sessions, $t.high.moving_time + $t.medium.moving_time + $t.low.moving_time + $t.unscored.moving_time == $t.moving_time, ([.coverage.families[].moving_time] | add // 0) == $t.moving_time, $t.estimated.sessions <= $t.low.sessions] | all")
		check!("doctor's coverage counts every activity once, its tiers and families adding up to it (${cov_adds})", cov_adds == "true")?
		# The guard is only as strong as the rungs that EXIST when it runs: a rung
		# with zero rows leaves both sides of the equality unchanged, so dropping it
		# from the mapping is invisible. That is an ordering property, not a fixture
		# property — a rung is uncovered whenever the body seeding it runs after
		# b_doctor!. Pin the coverage so a reorder that re-hides a rung fails HERE
		# rather than silently weakening the check above.
		covered = strjq!(ctx, ["doctor"], "[.data.scored_by[] | select(.n > 0) | .model] | sort | join(\",\")")
		check!("every power rung the mapping names exists by the time doctor measures it", Str.contains(covered, "power_stream") and Str.contains(covered, "weighted_watts") and Str.contains(covered, "avg_watts") and Str.contains(covered, "rtss") and Str.contains(covered, "erg_pace"))?
		# the erg rows b_device_watts! seeds for the mapping above go here, so the
		# scenarios after this one run on the rows they were written against: an
		# erg row carries both an FTP and a threshold speed, which the spine
		# checks' one-kind-per-session definitions do not hold
		_ = sql!(ctx.db, "DELETE FROM activity_metrics WHERE activity_id IN (405, 406); DELETE FROM streams WHERE activity_id IN (405, 406); DELETE FROM activities WHERE id IN (405, 406);")
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("doctor reports sports with a DERIVED ftp", sfloat(strjq!(ctx, ["doctor"], ".data.ftp_derived_sports")) >= 1.0)?
		check!("doctor zones_set true", strjq!(ctx, ["doctor"], ".data.zones_set") == "true")?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", ctx.tz])
		check!("valid tz time_ok", strjq!(ctx, ["doctor"], ".data.time_ok") == "true")?
		dtime = strjq!(ctx, ["doctor"], ".data.time")
		check!("a valid tz is reported DST-aware", Str.contains(dtime, ctx.tz) and Str.contains(dtime, "DST-aware"))?
		_ = stride!(ctx.bin, ctx.home, ["config", "set", "timezone", "Not/ARealZone"])
		check!("bad tz not ok", strjq!(ctx, ["doctor"], ".data.time_ok") == "false")?
		check!("a bad tz is named as one this system cannot place", Str.contains(strjq!(ctx, ["doctor"], ".data.time"), "'Not/ARealZone' is not a zone this system can place"))?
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
	# ── weather, offline (ADR 0023): the fixture sets no place, so nothing is
	# fetched and every surface that carries the forecast says why it has none.
	# The suite runs with STRIDE_WEATHER_BASE at a loopback port nothing listens
	# on (asserted in run_all!), so a fetch that should not happen fails rather
	# than reaching the internet.
	b_weather_offline! : Ctx => Try({}, _)
	b_weather_offline! = |ctx| {
		check!("weather with no place set exits 0 and fetches nothing", stride_status!(ctx.bin, ctx.home, ["weather"]) == 0 and strjq!(ctx, ["weather"], "[.data.fetched, .data.fetch_reason_code, .data.place_known] | @tsv") == "false\tno_place\tfalse")?
		check!("...and records no attempt", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM weather_fetch;")) == "0")?
		check!("plan carries the weather block with every day absent for want of a place", strjq!(ctx, ["plan"], "[.data.weather.place_known, ([.data.weather.days[] | select(.forecast_known or .absent_reason_code != \"no_place\")] | length), (.data.weather.days[0].date == \"${ctx.today}\")] | @tsv") == "false\t0\ttrue")?
		check!("...and says so on the human screen", Str.contains(stride_human!(ctx.bin, ctx.home, ["plan"]), "WEATHER: no weather place set — `stride weather place <name>` sets one"))?
		check!("doctor reports no place, in its payload and its line", strjq!(ctx, ["doctor"], "[.data.weather.place_known, .data.weather.fetched_known, .data.weather.days_stored] | @tsv") == "false\tfalse\t0" and Str.contains(stride_human!(ctx.bin, ctx.home, ["doctor"]), "  weather: no weather place set"))?
		check!("the view every surface reads the forecast through exists, empty", Str.trim(sql!(ctx.db, "SELECT COUNT(*) FROM weather_forecast;")) == "0")?
		Ok({})
	}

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
		# it, so the rung is invisible there. Neither swim carries heart rate to
		# judge an effort by, so no threshold derives from them; a css test marked
		# on the mate two days earlier, from its laps (400 m in 360 s, a 30 s
		# rest, 200 m in 176 s), sets the threshold the swim scores against. This
		# row is the only guard on 'rtss' in high_models_sql.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (404,'doctor pace swim mate','Swim',date('${ctx.d1}', '-2 days') || 'T05:00:00Z',1800,2400),(403,'doctor pace swim','Swim','${ctx.d1}T05:00:00Z',1800,2400);")
		doc_laps = |day| "json_array(json_object('start_date_local', ${day} || 'T05:00:00Z', 'elapsed_time', 360, 'distance', 400.0, 'start_index', 0, 'end_index', 0), json_object('start_date_local', strftime('%Y-%m-%dT%H:%M:%SZ', ${day} || ' 05:00:00', '+360 seconds'), 'elapsed_time', 30, 'distance', 0.0, 'start_index', 0, 'end_index', 0), json_object('start_date_local', strftime('%Y-%m-%dT%H:%M:%SZ', ${day} || ' 05:00:00', '+390 seconds'), 'elapsed_time', 176, 'distance', 200.0, 'start_index', 0, 'end_index', 0))"
		d404 = "date('${ctx.d1}', '-2 days')"
		d403 = "'${ctx.d1}'"
		_ = sql!(ctx.db, "INSERT INTO laps (activity_id, raw_json) VALUES (404, ${doc_laps(d404)}), (403, ${doc_laps(d403)});")
		_ = seed_pace_stream!(ctx.db, 404, 1300, 1)
		_ = seed_pace_stream!(ctx.db, 403, 1300, 1)
		_ = stride!(ctx.bin, ctx.home, ["mark", "404", "css"])
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		check!("a pace-scored activity survives to doctor", Str.trim(sql!(ctx.db, "SELECT load_model FROM activity_metrics WHERE activity_id=403;")) == "rtss")?
		# one erg row scored from its pace alone that survives to b_doctor!, the
		# only guard on 'erg_pace' in high_models_sql, with a mate two days earlier
		# for its FTP. Both row at 4 m/s with no watts: their pace read as
		# Concept2 watts (179.2 W) feeds the erg's one population, so the FTP is
		# 0.95 of it, 170 W in whole watts, and the threshold speed, in the stored
		# row and in pace-curve's figure for the family today, is the speed whose
		# Concept2 watts are that FTP.
		_ = sql!(ctx.db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance) VALUES (406,'doctor erg row mate','Rowing',date('${ctx.d1}', '-2 days') || 'T05:30:00Z',1300,5200),(405,'doctor erg row','Rowing','${ctx.d1}T05:30:00Z',1300,5200);")
		_ = seed_pace_stream!(ctx.db, 406, 1300, 4)
		_ = seed_pace_stream!(ctx.db, 405, 1300, 4)
		_ = stride!(ctx.bin, ctx.home, ["analyze"])
		erg = Str.trim(sql!(ctx.db, "SELECT load_model || '/' || CAST(ftp_used AS INTEGER) || '/' || printf('%.3f', threshold_pace_used) FROM activity_metrics WHERE activity_id=405;"))
		check!("an erg row with pace alone scores as Concept2 watts against the FTP its pace feeds, and its threshold speed is that FTP's (${erg})", erg == "erg_pace/170/3.930")?
		erg_thr = strjq!(ctx, ["pace-curve", "60", "Rowing"], ".data.threshold_speed * 1000 | round")
		check!("pace-curve reports the speed of the erg's FTP as its threshold speed today (${erg_thr})", erg_thr == "3930")?
		Ok({})
	}

	# ── human output mode ────────────────────────────────────────────────
	b_human! : Ctx => Try({}, _)
	b_human! = |ctx| {
		check!("human week all header", Str.contains(stride_human!(ctx.bin, ctx.home, ["week", "all"]), "status"))?
		check!("human activities header", Str.contains(stride_human!(ctx.bin, ctx.home, ["activities"]), "sport"))?
		check!("human load verdict line", Str.contains(stride_human!(ctx.bin, ctx.home, ["load", "7"]), "today: form"))?
		check!("human stats section", Str.contains(stride_human!(ctx.bin, ctx.home, ["stats"]), "ALL TIME"))?
		check!("human activity zones row", Str.contains(stride_human!(ctx.bin, ctx.home, ["activity", "101"]), "\nzones  "))?
		# one session's load line names its unit by the rung that scored it: a
		# power ride scores in TSS
		act101 = stride_human!(ctx.bin, ctx.home, ["activity", "101"])
		tss101 = strjq!(ctx, ["activity", "101"], ".data.load | round")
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
		check!("and no dotted cells remain anywhere in the table", lacks!(recent_block, "···"))?
		# The window has to be as wide as its name. Both the header and the JSON field say 14,
		# so the oldest day rendered is anchor-13 — an inclusive `>= anchor - 14` spans fifteen.
		oldest_in = Str.trim(sql!(ctx.db, "SELECT date(MAX(day), '-13 days') FROM daily_load;"))
		first_out = Str.trim(sql!(ctx.db, "SELECT date(MAX(day), '-14 days') FROM daily_load;"))
		check!("the 14-day table reaches back exactly 13 days", Str.contains(recent_block, oldest_in))?
		check!("and stops there — anchor-14 is outside the window", lacks!(recent_block, first_out))?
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
		check!("a skipped session has no execution to measure", rv!(".data.sessions[] | select(.id == 9803) | [.execution.exec_known, .execution.exec_reason_code] | @tsv") == "false\tnot_done")?
		check!("an untargeted session is unpriced, with the reason", rv!(".data.sessions[] | select(.id == 9801) | [.planned_load_known, .unprojected_reason_code] | @tsv") == "false\tno_target")?
		check!("the unclaimed swim is unplanned and the linked ride is not", rv!("[.data.unplanned[] | .activity_id] | (index(9704) != null) and (index(9701) == null)") == "true")?
		in_week = strjq!(ctx, ["activities", "1000"], "[.data[] | select(.date >= \"${mon}\" and .date <= \"${sun}\")] | length")
		check!("review's sport rows count every activity in the week (activities says ${in_week})", rv!("[.data.sports[].sessions] | add") == in_week)?
		check!("review's sport rows include a swim family row", rv!("[.data.sports[] | select(.family == \"Swim\")] | length") == "1")?
		lifts = strjq!(ctx, ["activities", "1000", "strength"], "[.data[] | select(.date >= \"${mon}\" and .date <= \"${sun}\")] | length")
		check!("review's strength count is the strength family's activities in the week (${lifts})", rv!(".data.strength.sessions | tostring") == lifts)?
		load_sum = strjq!(ctx, ["load", "60"], "[.data[] | select(.day >= \"${mon}\" and .day <= \"${sun}\") | .load] | add // 0")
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
		check!("...a top board", human!(["top", "load"]) == first_run)?
		check!("...the load series", human!(["load"]) == first_run)?
		check!("...this week", human!(["week"]) == first_run)?
		check!("...and the whole plan log", human!(["week", "all"]) == first_run)?
		check!("...the summary", human!(["summary"]) == first_run)?
		check!("...the planning bundle", human!(["plan"]) == first_run)?
		check!("...a period comparison", human!(["compare", "7d"]) == first_run)?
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
		check!("the error envelopes of the empty reports keep their codes and carry the first-run sentence", json_err!("compare 7d") == "no_data: ${first_run}" and json_err!("season") == "no_activities: ${first_run}" and json_err!("progress") == "no_scorable_workouts: ${first_run}" and json_err!("zones") == "no_power_data: ${first_run}" and json_err!("reps") == "no_detected_intervals: ${first_run}")?
		# a plan with no activity on record: the empty this-week section names
		# setup as what brings activities in
		_ = sql!("${probe}/.stride/db.sqlite", "INSERT INTO planned_sessions (id,created_at,target_date,session_type,detail,rationale,status,skipped_reason,target_literal) VALUES (9912,'2099-01-01','2099-01-01','endurance','probe ride','r','open','',NULL);")
		check!("`week all` with a plan and no activity names setup in its empty this week", Str.contains(human!(["week", "all"]), "── this week ──\nnothing planned or recorded — `stride plan add` plans a session, and `stride setup` syncs the activities that list here"))?
		_ = sql!("${probe}/.stride/db.sqlite", "DELETE FROM planned_sessions WHERE id = 9912;")
		check!("the JSON of the empty reports keeps its shape: empty lists stay empty lists", Str.trim(sh!("for c in 'stats' 'activities' 'top load' 'load' 'week' 'week all'; do HOME='${probe}' STRIDE_FORMAT=json '${ctx.bin}' $c | jq -c '.data'; done | tr '\\n' ' '")) == "{\"all_time\":[],\"ytd\":[],\"ytd_year\":${Str.trim(sh!("TZ='${ctx.tz}' date +%Y"))}} [] [] [] [] []")?
		# one ride today, one the week before, neither claimed by a plan
		db = "${probe}/.stride/db.sqlite"
		last_week = Str.trim(sql!(db, "SELECT date('${ctx.today}', '-7 days');"))
		_ = sql!(db, "INSERT INTO activities (id,name,sport_type,start_local,moving_time,distance,elevation,avg_hr) VALUES (9901,'Probe ride','Ride','${ctx.today}T07:00:00Z',3600,30000,0,140),(9902,'Earlier probe ride','Ride','${last_week}T07:00:00Z',3600,30000,0,140);")
		check!("a load series analyze has not built names analyze", human!(["load"]) == "no load history yet — run `stride analyze` to score your activities")?
		check!("a filtered list with no such sport lists the sports there are", human!(["activities", "5", "Run"]) == "no 'Run' activities — sports in your data: Ride")?
		check!("a top board no session carries names the session that fills it", human!(["top", "power"]) == "no session carries power (np) data yet — a ride recorded with a power meter fills it, once `stride analyze` scores it")?
		check!("a summary over activities analyze has not scored names analyze", human!(["summary"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
		check!("...and so does the planning bundle", human!(["plan"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
		check!("...and so does a period comparison", human!(["compare", "7d"]) == "nothing analyzed yet — run `stride analyze` to score your activities")?
		check!("...and the season names analyze", human!(["season"]) == "no scored training days yet — run `stride analyze` to score your activities")?
		check!("...and the progress table", human!(["progress"]) == "nothing to compare yet — run `stride analyze` to score your activities (and `stride rate` your strength sessions)")?
		check!("...and their error envelopes name analyze too, codes unchanged", json_err!("compare 7d") == "no_data: nothing analyzed yet — run `stride analyze` to score your activities" and json_err!("season") == "no_activities: no scored training days yet — run `stride analyze` to score your activities")?
		check!("a strength log with rides on record says where strength sessions come from", human!(["strength"]) == "no strength sessions yet — they arrive with `stride sync` like every other activity")?
		week = human!(["week"])
		all = human!(["week", "all"])
		this_week = (List.first(Str.split_on((List.get(Str.split_on(all, "── this week ──"), 1)) ?? "", "── last week ──"))) ?? ""
		gone_by = (List.get(Str.split_on(all, "── last week ──"), 1)) ?? ""
		# the window's week strip, its query read from the window's source with
		# the fixture zone's offset filled in, counts this week's ride as unscored
		# before analyze has run, so the strip names analyze instead of a 0
		strip_mod = Str.trim(sh!("off=$(TZ=${fixture_tz} date +%z); s=$(printf %s \"$off\" | cut -c1); h=$(printf %s \"$off\" | cut -c2-3); m=$(printf %s \"$off\" | cut -c4-5); n=$((10#$h * 60 + 10#$m)); if [ \"$s\" = - ]; then n=$((-n)); fi; echo \"$n minutes\""))
		strip_q = Str.trim(sh!("cat src/viz/Db*.roc | grep -oE 'WITH anchor AS \\(SELECT date\\(date\\(.now., ...today_mod..\\), .-6 days., .weekday 1.\\) AS mon\\) SELECT CAST\\(ROUND\\(SUM[^\"]*AS un FROM anchor[^\"]*' | sed 's/..today_mod./${strip_mod}/'"))
		check!("the window's week strip reads an unanalyzed ride as unscored, not as 0 load", !(Str.is_empty(strip_q)) and Str.trim(sql!(db, "SELECT un FROM (${strip_q});")) == "1")?
		check!("`week` lists this week's unlinked ride", Str.contains(week, "9901") and Str.contains(week, "unlinked") and !(Str.contains(week, "9902")))?
		check!("`week all`'s this week is the same week, the ride included", Str.contains(this_week, "9901") and Str.contains(this_week, "unlinked") and !(Str.contains(this_week, "9902")))?
		check!("...its last week holds last week's ride", Str.contains(gone_by, "9902") and !(Str.contains(gone_by, "9901")))?
		check!("...and the days ahead, holding no plan, say what fills them", Str.contains(all, "── upcoming ──\nnothing planned past this week — `stride plan add` plans a session"))?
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
		check!("an empty week with history on record names what fills it", Str.starts_with(human!(["week"]), "nothing planned or recorded this week (") and Str.ends_with(human!(["week"]), ") — `stride plan add` plans a session, and an activity recorded this week lists here"))?
		_ = stride!(ctx.bin, probe, ["analyze"])
		check!("a plan with no open session says what opens one", Str.contains(human!(["plan"]), "OPEN PLAN\nno open session — `stride plan add` plans one\n"))?
		check!("a zero-day load window over an analyzed history is an empty table, not missing history", Str.starts_with(human!(["load", "0"]), "╭") and !(Str.contains(human!(["load", "0"]), "no load history")))?
		_ = sh!("rm -rf '${probe}'")
		Ok({})
	}
}
