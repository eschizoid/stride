import core.Fmt
import core.Load
import core.Units
import core.Weather
import rr.Sqlite
import DbKit

DbDays :: [].{
	# The day tab's queries, each beside its row decoder: the week's plan and
	# its forecast, the log's day detail, and the year's heat calendar.

	DayLine : { title : Str, stats : Str, extra : Str, zones : List(I64) }

	# The Monday-aligned CURRENT week's completion count, the quest strip's
	# numerator and denominator. The week is TODAY's, the anchor the engine's
	# `week` command uses (today minus its Monday offset), not week_bounds',
	# which is the week of the last analyzed day. The two differ by a week
	# when analyze has not run since Monday, and every number on the week
	# tab, the load strip's included, reads the calendar week.
	load_plan_week_at! : Sqlite.Database, Str => { done : I64, total : I64 }
	load_plan_week_at! = |db, today_mod|
		match db.query!("WITH anchor AS (SELECT date(date('now', '${today_mod}'), '-6 days', 'weekday 1') AS mon) SELECT CAST(SUM(CASE WHEN COALESCE(status,'') = 'done' THEN 1 ELSE 0 END) AS INTEGER) AS dn, COUNT(*) AS tot FROM plan_current, anchor WHERE target_date >= mon AND target_date < date(mon, '+7 days')", []) {
			Err(_) => { done: 0, total: 0 }
			Ok(rows) => match List.first(rows) {
				Err(_) => { done: 0, total: 0 }
				Ok(r) => {
					dn = match r.i64("dn") {
						Ok(x) => x
						Err(_) => 0
					}
					tot = match r.i64("tot") {
						Ok(x) => x
						Err(_) => 0
					}
					{ done: dn, total: tot }
				}
			}
		}

	# One plan_current row, with what the athlete did about it. `wi` is the
	# day's offset from this week's Monday (0..6 inside the week, 7+ for the
	# days ahead the ladder also lists). `act_*` describe the activity a done
	# session links; `sub_*` the substitute a skipped one names. The target and
	# the detected work reps are the two structured records `stride complete`
	# compares (target_match!), read the same way: power work segments of the
	# linked activity. `day_load_known` separates a measured zero-load day from
	# a day daily_load has not covered yet.
	PlanRow : {
		day : Str,
		wi : I64,
		typ : Str,
		detail : Str,
		rationale : Str,
		status : Str,
		reason : Str,
		today : Bool,
		past : Bool,
		done_day : Str,
		act_name : Str,
		act_secs : I64,
		act_load : I64,
		# whether the activity's load is a measurement: analyze scored it under
		# a load model. Unscored, act_load is a 0 that measures nothing (ADR
		# 0009: tss is read through load_model).
		act_load_known : Bool,
		sub_id : I64,
		sub_name : Str,
		tgt_reps : I64,
		tgt_dur_s : I64,
		tgt_watts : F64,
		# the target as the engine stores it, any signal; '' when none
		tgt_lit : Str,
		# that target's result on its own signal as `complete` stored it; '' when
		# the session was completed without one
		tgt_res : Str,
		det_reps : I64,
		det_dur_s : I64,
		det_watts : F64,
		day_load_known : Bool,
		day_load : F64,
	}

	# The current Mon-Sun week, plus the six days ahead of the athlete's civil
	# today (today_mod!), so a day late in the week still shows what comes
	# next. Prescriptions are calendar items read on the real day, so this
	# view runs on the civil clock, not the series clock the PMC reads keep.
	# The Monday is the one load_plan_week_at! and the engine's `week` use.
	load_plan_at! : Sqlite.Database, Str => List(PlanRow)
	load_plan_at! = |db, today_mod|
		match db.query!("WITH anchor AS (SELECT date('now', '${today_mod}') AS today, date(date('now', '${today_mod}'), '-6 days', 'weekday 1') AS mon), seg AS (SELECT activity_id, COUNT(*) AS n, AVG(dur_s) AS du, AVG(avg_signal) AS w FROM activity_segments WHERE kind = 'work' AND signal = 'power' AND activity_id IN (SELECT pc.completed_activity_id FROM plan_current pc, anchor an WHERE pc.target_date >= an.mon AND pc.target_date <= date(an.today, '+6 days')) GROUP BY activity_id) SELECT CAST(p.target_date AS TEXT) AS d, CAST(julianday(p.target_date) - julianday(a.mon) AS INTEGER) AS wi, CAST(COALESCE(p.session_type, '') AS TEXT) AS t, CAST(COALESCE(p.detail, '') AS TEXT) AS dt, CAST(COALESCE(p.rationale, '') AS TEXT) AS ra, CAST(COALESCE(p.status, 'open') AS TEXT) AS pst, CAST(COALESCE(p.skipped_reason, '') AS TEXT) AS prs, (p.target_date = a.today) AS td, (p.target_date < a.today) AS pps, CAST(COALESCE(substr(ca.start_local, 1, 10), '') AS TEXT) AS cdd, CAST(COALESCE(ca.name, '') AS TEXT) AS can, CAST(COALESCE(ca.moving_time, 0) AS INTEGER) AS cam, CAST(ROUND(COALESCE(cm.tss, 0)) AS INTEGER) AS cal, CASE WHEN COALESCE(CAST(cm.load_model AS TEXT), '') IN ('', 'none') THEN 0 ELSE 1 END AS clk, CAST(COALESCE(sa.id, 0) AS INTEGER) AS sid, CAST(COALESCE(sa.name, '') AS TEXT) AS snm, CAST(COALESCE(p.target_reps, 0) AS INTEGER) AS ptr, CAST(COALESCE(p.target_dur_s, 0) AS INTEGER) AS ptd, CAST(COALESCE(p.target_watts, 0) AS REAL) AS ptw, CAST(COALESCE(p.target_literal, '') AS TEXT) AS ptl, CAST(COALESCE(p.target_result, '') AS TEXT) AS ptx, CAST(COALESCE(sg.n, 0) AS INTEGER) AS sgn, CAST(COALESCE(sg.du, 0) AS INTEGER) AS sgd, CAST(COALESCE(sg.w, 0) AS REAL) AS sgw, (dl.day IS NOT NULL) AS dlk, CAST(COALESCE(dl.tss, 0) AS REAL) AS dlt FROM plan_current p CROSS JOIN anchor a LEFT JOIN activities ca ON ca.id = p.completed_activity_id AND COALESCE(p.status, '') = 'done' LEFT JOIN activity_metrics cm ON cm.activity_id = ca.id LEFT JOIN seg sg ON sg.activity_id = ca.id LEFT JOIN activities sa ON sa.id = p.substitute_activity_id AND COALESCE(p.status, '') = 'skipped' LEFT JOIN daily_load dl ON dl.day = p.target_date WHERE p.target_date >= a.mon AND p.target_date <= date(a.today, '+6 days') ORDER BY p.target_date, p.id", []) {
			Err(_) => []
			Ok(rows) =>
				List.map(
					rows,
					|r| match decode_plan_row(r) {
						Ok(row) => row
						Err(_) => { day: "?", wi: -1, typ: "?", detail: "plan record unreadable", rationale: "", status: "open", reason: "", today: Bool.False, past: Bool.False, done_day: "", act_name: "", act_secs: 0, act_load: 0, act_load_known: Bool.False, sub_id: 0, sub_name: "", tgt_reps: 0, tgt_dur_s: 0, tgt_watts: 0.0, tgt_lit: "", tgt_res: "", det_reps: 0, det_dur_s: 0, det_watts: 0.0, day_load_known: Bool.False, day_load: 0.0 }
					},
				)
		}

	# This week's activities no planned session claims (the
	# unclaimed_activities view the engine's `week` reads), as ladder rows of
	# status "unlinked", so the tab shows what was done on the week's days
	# beside what was planned, as `week` does. Same civil anchor as
	# load_plan_at!.
	load_unlinked_at! : Sqlite.Database, Str => List(PlanRow)
	load_unlinked_at! = |db, today_mod|
		match db.query!("WITH anchor AS (SELECT date('now', '${today_mod}') AS today, date(date('now', '${today_mod}'), '-6 days', 'weekday 1') AS mon) SELECT CAST(substr(a.start_local, 1, 10) AS TEXT) AS d, CAST(julianday(substr(a.start_local, 1, 10)) - julianday(an.mon) AS INTEGER) AS wi, CAST(COALESCE(a.sport_type, '') AS TEXT) AS sp, CAST(COALESCE(a.name, '') AS TEXT) AS nm, CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS mt, CAST(ROUND(COALESCE(m.tss, 0)) AS INTEGER) AS ld, CASE WHEN COALESCE(CAST(m.load_model AS TEXT), '') IN ('', 'none') THEN 0 ELSE 1 END AS lk, (substr(a.start_local, 1, 10) = an.today) AS td, (substr(a.start_local, 1, 10) < an.today) AS pst FROM activities a CROSS JOIN anchor an LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE a.id IN (SELECT id FROM unclaimed_activities) AND a.start_local >= an.mon AND a.start_local < date(an.mon, '+7 days') ORDER BY a.start_local, a.id", []) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, decode_unlinked_row)
		}

	# an unlinked row's type is the activity's sport type as Strava spells
	# it, which the tab names in plain words (Plan.chip_text)
	decode_unlinked_row : Sqlite.Row -> Try(PlanRow, [BadRow])
	decode_unlinked_row = |r| {
		day = r.str("d") ? |_| BadRow
		wi = r.i64("wi") ? |_| BadRow
		sport = r.str("sp") ? |_| BadRow
		name = r.str("nm") ? |_| BadRow
		secs = r.i64("mt") ? |_| BadRow
		load = r.i64("ld") ? |_| BadRow
		lk = r.i64("lk") ? |_| BadRow
		td = r.i64("td") ? |_| BadRow
		ps = r.i64("pst") ? |_| BadRow
		Ok({ day, wi, typ: sport, detail: unlinked_detail(DbKit.named(name, sport), secs, load), rationale: "", status: "unlinked", reason: "", today: td == 1, past: ps == 1, done_day: "", act_name: DbKit.named(name, sport), act_secs: secs, act_load: load, act_load_known: lk == 1, sub_id: 0, sub_name: "", tgt_reps: 0, tgt_dur_s: 0, tgt_watts: 0.0, tgt_lit: "", tgt_res: "", det_reps: 0, det_dur_s: 0, det_watts: 0.0, day_load_known: Bool.False, day_load: 0.0 })
	}

	# an unlinked activity's line, with what the engine's `week` row
	# writes: the name, its time and, once scored, the load. The time reads
	# in the window's duration form (duration_text). The dash is ASCII.
	unlinked_detail : Str, I64, I64 -> Str
	unlinked_detail = |name, secs, load| {
		time = DbKit.duration_text(secs)
		if (load >= 1) "${name} - ${time}, ${I64.to_str(load)} load" else "${name} - ${time}"
	}

	expect unlinked_detail("Morning Ride", 16440, 235) == "Morning Ride - 4 h 34, 235 load"
	expect unlinked_detail("Walk", 1790, 0) == "Walk - 30 min"
	# the minute rule is core Fmt.minutes, which the engine's Render.mins
	# shares, so both surfaces round a session's minutes alike
	expect List.map([16470, 16499, 16500, 59, 0], |s| unlinked_detail("Ride", s, 0)) == ["Ride - 4 h 35", "Ride - 4 h 35", "Ride - 4 h 35", "Ride - 1 min", "Ride - 0 min"]

	decode_plan_row : Sqlite.Row -> Try(PlanRow, [BadRow])
	decode_plan_row = |r| {
		day = r.str("d") ? |_| BadRow
		wi = r.i64("wi") ? |_| BadRow
		typ = r.str("t") ? |_| BadRow
		detail = r.str("dt") ? |_| BadRow
		rationale = r.str("ra") ? |_| BadRow
		status = r.str("pst") ? |_| BadRow
		reason = r.str("prs") ? |_| BadRow
		td = r.i64("td") ? |_| BadRow
		ps = r.i64("pps") ? |_| BadRow
		done_day = r.str("cdd") ? |_| BadRow
		act_name = r.str("can") ? |_| BadRow
		act_secs = r.i64("cam") ? |_| BadRow
		act_load = r.i64("cal") ? |_| BadRow
		clk = r.i64("clk") ? |_| BadRow
		sub_id = r.i64("sid") ? |_| BadRow
		sub_name = r.str("snm") ? |_| BadRow
		tgt_reps = r.i64("ptr") ? |_| BadRow
		tgt_dur_s = r.i64("ptd") ? |_| BadRow
		tgt_watts = r.f64("ptw") ? |_| BadRow
		tgt_lit = r.str("ptl") ? |_| BadRow
		tgt_res = r.str("ptx") ? |_| BadRow
		det_reps = r.i64("sgn") ? |_| BadRow
		det_dur_s = r.i64("sgd") ? |_| BadRow
		det_watts = r.f64("sgw") ? |_| BadRow
		dlk = r.i64("dlk") ? |_| BadRow
		day_load = r.f64("dlt") ? |_| BadRow
		Ok({ day, wi, typ, detail: DbKit.drawn(detail), rationale: DbKit.drawn(rationale), status, reason: DbKit.drawn(reason), today: td == 1, past: ps == 1, done_day, act_name: DbKit.drawn(act_name), act_secs, act_load, act_load_known: clk == 1, sub_id, sub_name: DbKit.drawn(sub_name), tgt_reps, tgt_dur_s, tgt_watts, tgt_lit, tgt_res: DbKit.drawn(tgt_res), det_reps, det_dur_s, det_watts, day_load_known: dlk == 1, day_load })
	}

	# This week's load beside last week's, the progress strip's two numbers,
	# with what the first one is made of. The week is the civil
	# Monday-to-Sunday the ladder above the strip lists and the engine's
	# `week` and `review` read, so one tab never shows two weeks under the
	# one name. `analyzed` is false while an activity of the week has no
	# metrics row or its day has no daily_load row: analyze has not yet
	# counted it, so the week's sum is not its load. `sessions` counts the
	# week's activities and `unscored` those analyze scored with no load
	# model, whose 0 in the sum is no measurement (ADR 0009: tss 0 is read
	# through load_model, and "" or "none" is unscored).
	WeekLoad : { this : I64, last : I64, analyzed : Bool, sessions : I64, unscored : I64 }

	no_week_load : WeekLoad
	no_week_load = { this: 0, last: 0, analyzed: Bool.True, sessions: 0, unscored: 0 }

	load_week_tss! : Sqlite.Database, Str => WeekLoad
	load_week_tss! = |db, today_mod|
		match db.query!("WITH anchor AS (SELECT date(date('now', '${today_mod}'), '-6 days', 'weekday 1') AS mon) SELECT CAST(ROUND(SUM(CASE WHEN day >= mon AND day < date(mon, '+7 days') THEN tss ELSE 0 END)) AS INTEGER) AS tw, CAST(ROUND(SUM(CASE WHEN day >= date(mon, '-7 days') AND day < mon THEN tss ELSE 0 END)) AS INTEGER) AS lw, (SELECT COUNT(*) FROM activities a WHERE a.start_local >= mon AND a.start_local < date(mon, '+7 days')) AS ns, (SELECT COUNT(*) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE a.start_local >= mon AND a.start_local < date(mon, '+7 days') AND COALESCE(CAST(m.load_model AS TEXT), '') IN ('', 'none')) AS nu, (SELECT COUNT(*) FROM activities a WHERE a.start_local >= mon AND a.start_local < date(mon, '+7 days') AND (a.id NOT IN (SELECT activity_id FROM activity_metrics) OR NOT EXISTS (SELECT 1 FROM daily_load dl WHERE dl.day = substr(a.start_local, 1, 10)))) AS un FROM anchor LEFT JOIN daily_load ON 1 = 1", []) {
			Err(_) => no_week_load
			Ok(rows) => match List.first(rows) {
				Err(_) => no_week_load
				Ok(r) => {
					int = |k| r.i64(k) ?? 0
					{ this: int("tw"), last: int("lw"), analyzed: int("un") == 0, sessions: int("ns"), unscored: int("nu") }
				}
			}
		}

	# a year of (day, load, weekday) for the heatmap grid, oldest first, plus
	# up to six spare days the view may shed aligning its first column to Monday;
	# %w is 0=Sunday..6=Saturday, the view maps it to Monday-first rows. The
	# load is the whole number the engine's load table prints for the day
	# (core Load.day_load_whole), 0 for a rest day
	HeatDay : { day : Str, tss : I64, dow : I64 }
	load_heat! : Sqlite.Database => List(HeatDay)
	load_heat! = |db|
		match db.query!("SELECT CAST(day AS TEXT) AS d, CAST(COALESCE(tss, 0) AS REAL) AS t, CAST(strftime('%w', day) AS INTEGER) AS w FROM (SELECT day, tss FROM daily_load ORDER BY day DESC LIMIT 372) ORDER BY day ASC", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						dy = r.str("d") ? |_| "bad"
						ts = Load.day_load_whole(r.f64("t") ? |_| "bad")
						w = r.i64("w") ? |_| "bad"
						Ok({ day: dy, tss: ts, dow: w })
					},
				)
		}

	# The stored forecast as the plan view reads it (ADR 0023): only from the
	# `weather_forecast` view, never from the network. `today` is the civil
	# day the plan's ladder counts from; `readable` is whether the clock, the
	# view and its days all answered, so a database the window cannot read
	# says so rather than reading as no forecast; `place_known` is whether
	# config names both coordinates as numbers, as the CLI requires; the
	# fetch row's state beside it, with `fetched_local` its time on the
	# athlete's clock (MM-DD HH:MM); `days_stored`, `first` and `last` count
	# and bound every stored day; `days` holds the stored days from today on,
	# each group's flag read from its stored NULL. A view with no fetch row
	# answers as no forecast fetched.
	Forecast : {
		today : Str,
		readable : Bool,
		place_known : Bool,
		fetched_known : Bool,
		matches_config : Bool,
		stale : Bool,
		fetched_local : Str,
		last_error : Str,
		days_stored : I64,
		first : Str,
		last : Str,
		days : List({ date : Str, day : Weather.Day }),
	}

	no_forecast : Forecast
	no_forecast = { today: "", readable: Bool.True, place_known: Bool.False, fetched_known: Bool.False, matches_config: Bool.False, stale: Bool.False, fetched_local: "", last_error: "", days_stored: 0, first: "", last: "", days: [] }

	# a coordinate config holds as a number, as `config set` writes one
	coord_known : Str -> Bool
	coord_known = |s|
		match F64.from_str(Str.trim(s)) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	expect coord_known("41.88") and coord_known(" -87.63") and !(coord_known("")) and !(coord_known("north"))

	load_forecast! : Sqlite.Database, Str => Forecast
	load_forecast! = |db, today_mod| {
		place_known = coord_known(DbKit.config_value!(db, "weather_lat")) and coord_known(DbKit.config_value!(db, "weather_lon"))
		unread = { ..no_forecast, readable: Bool.False, place_known }
		clock = match db.query!("SELECT CAST(date('now', :mod) AS TEXT) AS today, CAST(strftime('%s', 'now') AS INTEGER) AS now", [{ name: ":mod", value: String(today_mod) }]) {
			Ok(rows) => match List.first(rows) {
				Ok(r) => match (r.str("today"), r.i64("now")) {
					(Ok(today), Ok(now)) => Ok({ today, now })
					_ => Err(Unreadable)
				}
				Err(_) => Err(Unreadable)
			}
			Err(_) => Err(Unreadable)
		}
		match clock {
			Err(_) => unread
			Ok(c) => {
				base = { ..no_forecast, today: c.today, place_known }
				match db.query!("SELECT CASE WHEN fetched_at IS NULL THEN 0 ELSE 1 END AS fk, CAST(COALESCE(fetched_at, 0) AS INTEGER) AS fa, CAST(COALESCE(MAX(matches_config), 0) AS INTEGER) AS mc, COALESCE(CAST(last_error AS TEXT), '') AS err, COUNT(date) AS n, COALESCE(MIN(CAST(date AS TEXT)), '') AS first, COALESCE(MAX(CAST(date AS TEXT)), '') AS last, COALESCE(CAST(strftime('%m-%d %H:%M', fetched_at, 'unixepoch', :mod) AS TEXT), '') AS fl FROM weather_forecast GROUP BY fetched_at, last_error", [{ name: ":mod", value: String(today_mod) }]) {
					Err(_) => { ..unread, today: c.today }
					Ok(rows) => match List.first(rows) {
						# the view answered with no fetch row: nothing fetched yet
						Err(_) => base
						Ok(r) => {
							fetched_known : Bool
							fetched_known = (r.i64("fk") ?? 0) != 0
							matches_config : Bool
							matches_config = (r.i64("mc") ?? 0) != 0
							stale : Bool
							stale = fetched_known and Weather.stale(r.i64("fa") ?? 0, c.now)
							st = { ..base, fetched_known, matches_config, stale, fetched_local: r.str("fl") ?? "", last_error: DbKit.drawn(r.str("err") ?? ""), days_stored: r.i64("n") ?? 0, first: r.str("first") ?? "", last: r.str("last") ?? "" }
							match forecast_days!(db, c.today) {
								Ok(days) => { ..st, days }
								Err(_) => { ..unread, today: c.today }
							}
						}
					}
				}
			}
		}
	}

	# the stored days from `today` on, a row that will not decode left out;
	# Err when the view does not answer
	forecast_days! : Sqlite.Database, Str => Try(List({ date : Str, day : Weather.Day }), [Unreadable])
	forecast_days! = |db, today|
		match db.query!("SELECT CAST(date AS TEXT) AS d, CASE WHEN temp_max_c IS NULL OR temp_min_c IS NULL THEN 0 ELSE 1 END AS tk, CAST(COALESCE(temp_max_c, 0) AS REAL) AS tmax, CAST(COALESCE(temp_min_c, 0) AS REAL) AS tmin, CASE WHEN feels_max_c IS NULL OR feels_min_c IS NULL THEN 0 ELSE 1 END AS fk, CAST(COALESCE(feels_max_c, 0) AS REAL) AS fmax, CAST(COALESCE(feels_min_c, 0) AS REAL) AS fmin, CASE WHEN precip_mm IS NULL THEN 0 ELSE 1 END AS pk, CAST(COALESCE(precip_mm, 0) AS REAL) AS pmm, CASE WHEN rain_chance_pct IS NULL THEN 0 ELSE 1 END AS rk, CAST(COALESCE(rain_chance_pct, 0) AS REAL) AS rpct, CASE WHEN wind_max_ms IS NULL OR gust_max_ms IS NULL THEN 0 ELSE 1 END AS wk, CAST(COALESCE(wind_max_ms, 0) AS REAL) AS wmax, CAST(COALESCE(gust_max_ms, 0) AS REAL) AS gmax, CASE WHEN weather_code IS NULL THEN 0 ELSE 1 END AS ck, CAST(COALESCE(weather_code, 0) AS INTEGER) AS code FROM weather_forecast WHERE date IS NOT NULL AND date >= :today ORDER BY date", [{ name: ":today", value: String(today) }]) {
			Err(_) => Err(Unreadable)
			Ok(rows) => Ok(List.keep_oks(rows, decode_forecast_day))
		}

	decode_forecast_day : Sqlite.Row -> Try({ date : Str, day : Weather.Day }, [BadRow])
	decode_forecast_day = |r| {
		flag = |name| r.i64(name).map_ok(|v| v != 0).map_err(|_| BadRow)
		date = r.str("d") ? |_| BadRow
		temp_known : Bool
		temp_known = flag("tk")?
		feels_known : Bool
		feels_known = flag("fk")?
		precip_known : Bool
		precip_known = flag("pk")?
		rain_chance_known : Bool
		rain_chance_known = flag("rk")?
		wind_known : Bool
		wind_known = flag("wk")?
		code_known : Bool
		code_known = flag("ck")?
		Ok({
			date,
			day: {
				temp_known,
				temp_max_c: r.f64("tmax") ? |_| BadRow,
				temp_min_c: r.f64("tmin") ? |_| BadRow,
				feels_known,
				feels_max_c: r.f64("fmax") ? |_| BadRow,
				feels_min_c: r.f64("fmin") ? |_| BadRow,
				precip_known,
				precip_mm: r.f64("pmm") ? |_| BadRow,
				rain_chance_known,
				rain_chance_pct: r.f64("rpct") ? |_| BadRow,
				wind_known,
				wind_max_ms: r.f64("wmax") ? |_| BadRow,
				gust_max_ms: r.f64("gmax") ? |_| BadRow,
				code_known,
				weather_code: r.i64("code") ? |_| BadRow,
			},
		})
	}

	# event days inside the heat window only - the grid spans at most 372 days
	# back from MAX(day), so anything outside that range could never ring a cell
	load_event_days! : Sqlite.Database => List(Str)
	load_event_days! = |db|
		match db.query!("WITH anchor AS (SELECT today FROM series_clock) SELECT DISTINCT CAST(event_date AS TEXT) AS d FROM events, anchor WHERE event_date >= date(today, '-372 days') AND event_date <= today", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						d = r.str("d") ? |_| "bad"
						Ok(d)
					},
				)
		}

	# a session's numbers line in the detail panel: its time, distance, its
	# load, and normalized power when a meter measured it. The load is the
	# session's under whichever model scored it (power or HR TSS, session-RPE
	# for a rated lift), so the line names it load, never TSS.
	stats_line : { secs : I64, dist : Str, load : I64, np : I64 } -> Str
	stats_line = |s| {
		head = "${DbKit.duration_text(s.secs)}  ${s.dist}  ${DbKit.num_unit(s.load, "load")}"
		if (s.np > 0) "${head}  ${DbKit.num_unit(s.np, "W")} normalized" else head
	}

	# one day's full story for the detail panel: each activity with its type,
	# duration, distance and load - pre-formatted lines, coach-legible, in the
	# athlete's own units (distance arrives in SI metres and converts here)
	decode_activity_row : [Metric, Imperial], Sqlite.Row -> Try(DayLine, [BadRow])
	decode_activity_row = |units, r| {
		nm = r.str("name") ? |_| BadRow
		sp = r.str("sport") ? |_| BadRow
		secs = r.i64("secs") ? |_| BadRow
		dist_m = r.f64("dist_m") ? |_| BadRow
		tss = r.i64("tss") ? |_| BadRow
		np = r.i64("np") ? |_| BadRow
		if100 = r.i64("if100") ? |_| BadRow
		hr = r.i64("hr") ? |_| BadRow
		hr_rec = r.i64("hr_rec") ? |_| BadRow
		hr_known = r.i64("hr_known") ? |_| BadRow
		rpe = r.str("rpe") ? |_| BadRow
		z1 = r.i64("z1") ? |_| BadRow
		z2 = r.i64("z2") ? |_| BadRow
		z3 = r.i64("z3") ? |_| BadRow
		z4 = r.i64("z4") ? |_| BadRow
		z5 = r.i64("z5") ? |_| BadRow
		dk = Fmt.tenths((Units.dist_value(units, dist_m) * 10.0).round_to_i64_try().ok_or(0))
		du = Units.dist_unit(units)
		stats = stats_line({ secs, dist: "${dk} ${du}", load: tss, np })
		# if100 is intensity_factor * 100 rounded: 98 -> "intensity 0.98", 105 -> "intensity 1.05"
		p1 = if (if100 > 0) "intensity ${Fmt.hundredths(if100)}" else ""
		p2 = if (hr > 0) "${I64.to_str(hr)} bpm avg${Fmt.recorded_note(hr, hr_rec, hr_known == 1)}" else ""
		p3 = if (rpe != "0.0" and rpe != "0") "rpe ${rpe}" else "unrated"
		extra = Str.join_with(List.keep_if([p1, p2, p3], |s| s != ""), "   ")
		Ok({ title: "${DbKit.named(nm, sp)} [${DbKit.drawn(sp)}]", stats, extra, zones: [z1, z2, z3, z4, z5] })
	}

	# one day's sessions as the detail panel reads them: the average heart rate
	# is the scored one every CLI session screen shows (the activity_hr view),
	# and the recorded one rides beside it for the note core Fmt.recorded_note
	# writes; the rating is the one in force from either source, `stride rate`
	# or Strava's save screen (the session_ratings view)
	day_detail_q : Str
	day_detail_q = "SELECT CAST(a.name AS TEXT) AS name, CAST(a.sport_type AS TEXT) AS sport, CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS secs, CAST(COALESCE(a.distance, 0) AS REAL) AS dist_m, CAST(ROUND(COALESCE(m.tss, 0)) AS INTEGER) AS tss, CAST(ROUND(COALESCE(m.normalized_power, 0)) AS INTEGER) AS np, CAST(ROUND(COALESCE(m.intensity_factor, 0) * 100) AS INTEGER) AS if100, CAST(ROUND(COALESCE(ah.avg_hr_scored, 0)) AS INTEGER) AS hr, CAST(ROUND(COALESCE(a.avg_hr, 0)) AS INTEGER) AS hr_rec, CASE WHEN a.avg_hr IS NULL THEN 0 ELSE 1 END AS hr_known, CAST(ROUND(COALESCE(r.rpe, 0), 1) AS TEXT) AS rpe, CAST(COALESCE(m.z1_s, 0) AS INTEGER) AS z1, CAST(COALESCE(m.z2_s, 0) AS INTEGER) AS z2, CAST(COALESCE(m.z3_s, 0) AS INTEGER) AS z3, CAST(COALESCE(m.z4_s, 0) AS INTEGER) AS z4, CAST(COALESCE(m.z5_s, 0) AS INTEGER) AS z5 FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id LEFT JOIN activity_hr ah ON ah.activity_id = a.id LEFT JOIN session_ratings r ON r.activity_id = a.id WHERE a.start_local >= :d AND a.start_local < date(:d, '+1 day') ORDER BY a.start_local"

	expect Str.contains(day_detail_q, "CAST(ROUND(COALESCE(ah.avg_hr_scored, 0)) AS INTEGER) AS hr,") and Str.contains(day_detail_q, "LEFT JOIN activity_hr ah ON ah.activity_id = a.id") and Str.contains(day_detail_q, "CAST(ROUND(COALESCE(a.avg_hr, 0)) AS INTEGER) AS hr_rec,")

	# what the detail panel says when the day cannot be read: the engine's
	# next command brings the database up to date, so it names one
	detail_error_text : Str
	detail_error_text = "could not read this day - run stride analyze in a terminal, then pick the day again"

	load_day_detail! : Sqlite.Database, [Metric, Imperial], Str => List(DayLine)
	load_day_detail! = |db, units, day|
		match db.query!(day_detail_q, [{ name: ":d", value: String(day) }]) {
			Err(_) => [{ title: detail_error_text, stats: "", extra: "", zones: [] }]
			Ok(rows) =>
				if (List.is_empty(rows)) [{ title: "no activities on this day", stats: "", extra: "", zones: [] }]
				else
				# corruption surfaces PER ROW: an unreadable activity renders as
				# its own error line while its neighbors still show
					List.map(
						rows,
						|r| match decode_activity_row(units, r) {
							Ok(line) => line
							Err(_) => { title: "activity record unreadable", stats: "", extra: "", zones: [] }
						},
					)
		}
}

# a session's numbers line names its load as load, and adds normalized
# power only when a meter measured it
expect DbDays.stats_line({ secs: 3720, dist: "42.1 km", load: 85, np: 230 }) == "1 h 02  42.1 km  85 load  230 W normalized"
expect DbDays.stats_line({ secs: 2700, dist: "0.0 km", load: 1250, np: 0 }) == "45 min  0.0 km  1,250 load"
