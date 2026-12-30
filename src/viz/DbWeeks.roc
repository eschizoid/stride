import core.Fmt
import core.Load
import core.ZoneSource
import rr.Sqlite

DbWeeks :: [].{
	# The weeks tab's queries, each beside its row decoder: the zones and
	# their split, the heart-rate zones in force, and the load weeks.

	# twelve Monday weeks of zone seconds and intensity classes, oldest first,
	# off the activity_intensity view - the shared per-activity intensity
	# classification (heart-rate zones first, the power or pace split for a
	# session whose heart rate cannot carry it) - with the week anchor from
	# week_bounds and empty weeks materialized as zero rows. Zone seconds
	# cover every activity; easy/moderate/hard cover only the activities the
	# view marks `polarized`, the population every share reads. `sessions`
	# counts the polarized sessions holding any easy, moderate or hard time,
	# and `easy_sessions` those of them the view does not call a hard session.
	# `days` is how many of the week's seven days the series covers, through
	# series_clock's today: 7 for every finished week, fewer for the current one.
	# `secs` is the moving time of every session in the week, lifting
	# included, the time `stride review` counts. `no_hr_s` is the moving time
	# of the polarized sessions the view split by nothing while heart-rate
	# zones are set and that carry no heart-rate stream: time a chest strap
	# would have split, and that no zone setting can. `unjudged_s` is the
	# moving time of the polarized sessions the view split against an FTP
	# heart rate judged none of the bests behind (`unjudged`), whose split is
	# not known and which the classes leave out. `lift_s` is the moving time
	# of the sessions the view leaves out of every share (not `polarized`:
	# strength, yoga and pilates), which `secs` holds and the classes do not.
	ZoneWeek : { wk : Str, days : I64, z1 : I64, z2 : I64, z3 : I64, z4 : I64, z5 : I64, easy : I64, moderate : I64, hard : I64, sessions : I64, easy_sessions : I64, secs : I64, no_hr_s : I64, unjudged_s : I64, lift_s : I64 }
	load_zone_weeks! : Sqlite.Database => List(ZoneWeek)
	load_zone_weeks! = |db|
		match db.query!("WITH mondays(wk) AS (SELECT date(mon, '-77 days') FROM week_bounds UNION ALL SELECT date(wk, '+7 days') FROM mondays WHERE wk < (SELECT mon FROM week_bounds)), agg AS (SELECT date(ai.day, '-6 days', 'weekday 1') AS awk, SUM(ai.z1_s) AS z1, SUM(ai.z2_s) AS z2, SUM(ai.z3_s) AS z3, SUM(ai.z4_s) AS z4, SUM(ai.z5_s) AS z5, SUM(CASE WHEN ai.polarized = 1 THEN ai.easy_s ELSE 0 END) AS easy, SUM(CASE WHEN ai.polarized = 1 THEN ai.moderate_s ELSE 0 END) AS moderate, SUM(CASE WHEN ai.polarized = 1 THEN ai.hard_s ELSE 0 END) AS hard, SUM(CASE WHEN ai.polarized = 1 AND ai.easy_s + ai.moderate_s + ai.hard_s > 0 THEN 1 ELSE 0 END) AS sess, SUM(CASE WHEN ai.polarized = 1 AND ai.easy_s + ai.moderate_s + ai.hard_s > 0 AND ai.hard_session = 0 THEN 1 ELSE 0 END) AS easy_sess, SUM(COALESCE(a.moving_time, 0)) AS secs, SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'none' AND hz.zones_set = 1 AND m.avg_hr_stream IS NULL THEN COALESCE(a.moving_time, 0) ELSE 0 END) AS nohr, SUM(CASE WHEN ai.polarized = 1 AND ai.split_by = 'unjudged' THEN COALESCE(a.moving_time, 0) ELSE 0 END) AS unj, SUM(CASE WHEN ai.polarized = 0 THEN COALESCE(a.moving_time, 0) ELSE 0 END) AS lift FROM activity_intensity ai JOIN activities a ON a.id = ai.activity_id LEFT JOIN activity_metrics m ON m.activity_id = ai.activity_id CROSS JOIN hr_zone_config hz WHERE ai.day >= (SELECT date(mon, '-77 days') FROM week_bounds) GROUP BY awk) SELECT CAST(m.wk AS TEXT) AS wk, CAST(MIN(7, MAX(0, julianday((SELECT today FROM series_clock)) - julianday(m.wk) + 1)) AS INTEGER) AS dys, CAST(COALESCE(g.z1, 0) AS INTEGER) AS z1, CAST(COALESCE(g.z2, 0) AS INTEGER) AS z2, CAST(COALESCE(g.z3, 0) AS INTEGER) AS z3, CAST(COALESCE(g.z4, 0) AS INTEGER) AS z4, CAST(COALESCE(g.z5, 0) AS INTEGER) AS z5, CAST(COALESCE(g.easy, 0) AS INTEGER) AS easy, CAST(COALESCE(g.moderate, 0) AS INTEGER) AS moderate, CAST(COALESCE(g.hard, 0) AS INTEGER) AS hard, CAST(COALESCE(g.sess, 0) AS INTEGER) AS sess, CAST(COALESCE(g.easy_sess, 0) AS INTEGER) AS easy_sess, CAST(COALESCE(g.secs, 0) AS INTEGER) AS secs, CAST(COALESCE(g.nohr, 0) AS INTEGER) AS nohr, CAST(COALESCE(g.unj, 0) AS INTEGER) AS unj, CAST(COALESCE(g.lift, 0) AS INTEGER) AS lift FROM mondays m LEFT JOIN agg g ON g.awk = m.wk ORDER BY m.wk ASC", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						wk = r.str("wk") ? |_| "bad"
						dy7 = r.i64("dys") ? |_| "bad"
						z1 = r.i64("z1") ? |_| "bad"
						z2 = r.i64("z2") ? |_| "bad"
						z3 = r.i64("z3") ? |_| "bad"
						z4 = r.i64("z4") ? |_| "bad"
						z5 = r.i64("z5") ? |_| "bad"
						ez = r.i64("easy") ? |_| "bad"
						mo = r.i64("moderate") ? |_| "bad"
						hd = r.i64("hard") ? |_| "bad"
						se = r.i64("sess") ? |_| "bad"
						es = r.i64("easy_sess") ? |_| "bad"
						secs = r.i64("secs") ? |_| "bad"
						nohr = r.i64("nohr") ? |_| "bad"
						unj = r.i64("unj") ? |_| "bad"
						lift = r.i64("lift") ? |_| "bad"
						Ok({ wk, days: dy7, z1, z2, z3, z4, z5, easy: ez, moderate: mo, hard: hd, sessions: se, easy_sessions: es, secs, no_hr_s: nohr, unjudged_s: unj, lift_s: lift })
					},
				)
		}

	# how the twelve weeks' split was classified: the polarized sessions in
	# them holding any easy, moderate or hard time, counted by whether
	# activity_intensity split each by heart rate or by power and pace, and
	# the polarized sessions it left unsplit, with heart-rate zones set, that
	# carry an average heart rate and no heart-rate stream: such a session
	# has no time in any zone, whatever its average. A session the view left
	# unsplit because no zones are set is not one of them, stream or not.
	# `unjudged` counts the polarized sessions it split against a threshold
	# heart rate judged none of the bests behind, whose split is not known,
	# and `unjudged_sports` names their sport types, each once. The
	# zones key names beats per minute only when some session was split by
	# them.
	ZoneBasis : { hr : I64, power_pace : I64, avg_only : I64, unjudged : I64, unjudged_sports : List(Str) }
	no_basis : ZoneBasis
	no_basis = { hr: 0, power_pace: 0, avg_only: 0, unjudged: 0, unjudged_sports: [] }

	load_zone_basis! : Sqlite.Database => ZoneBasis
	load_zone_basis! = |db|
		match db.query!("SELECT CAST(COALESCE(SUM(CASE WHEN i.split_by = 'hr' AND i.easy_s + i.moderate_s + i.hard_s > 0 THEN 1 ELSE 0 END), 0) AS INTEGER) AS zh, CAST(COALESCE(SUM(CASE WHEN i.split_by = 'power_pace' AND i.easy_s + i.moderate_s + i.hard_s > 0 THEN 1 ELSE 0 END), 0) AS INTEGER) AS zp, CAST(COALESCE(SUM(CASE WHEN i.split_by = 'none' AND hz.zones_set = 1 AND a.avg_hr IS NOT NULL AND m.avg_hr_stream IS NULL THEN 1 ELSE 0 END), 0) AS INTEGER) AS za, CAST(COALESCE(SUM(CASE WHEN i.split_by = 'unjudged' THEN 1 ELSE 0 END), 0) AS INTEGER) AS zu FROM activity_intensity i JOIN activities a ON a.id = i.activity_id LEFT JOIN activity_metrics m ON m.activity_id = i.activity_id CROSS JOIN hr_zone_config hz WHERE i.polarized = 1 AND i.day >= (SELECT date(mon, '-77 days') FROM week_bounds)", []) {
			Err(_) => no_basis
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) =>
						match (r.i64("zh"), r.i64("zp"), r.i64("za"), r.i64("zu")) {
							(Ok(h), Ok(p), Ok(av), Ok(u)) => { hr: h, power_pace: p, avg_only: av, unjudged: u, unjudged_sports: load_unjudged_sports!(db) }
							_ => no_basis
						}
					Err(_) => no_basis
				}
		}

	# the sport types of the polarized sessions in the twelve weeks whose
	# split is not known (`unjudged`), each once, in name order; none when
	# the view cannot be read
	load_unjudged_sports! : Sqlite.Database => List(Str)
	load_unjudged_sports! = |db|
		match db.query!("SELECT DISTINCT CAST(COALESCE(a.sport_type, '') AS TEXT) AS sp FROM activity_intensity i JOIN activities a ON a.id = i.activity_id WHERE i.polarized = 1 AND i.split_by = 'unjudged' AND i.day >= (SELECT date(mon, '-77 days') FROM week_bounds) ORDER BY sp", []) {
			Err(_) => []
			Ok(rows) => List.keep_if(List.keep_oks(rows, |r| r.str("sp")), |s| !(Str.is_empty(s)))
		}

	# the heart-rate zones the split was classified by, off the hr_zone_config
	# view, the one definition of whether zones are set: Set with the global
	# Z2 and Z3 ceilings, the bounds of the three classes, the sports a
	# per-sport key names, and which sports' easy/moderate boundary is an
	# estimate (core ZoneSource.estimate, read sport by sport as analyze
	# split the twelve weeks, the way the engine's summary reads its 28
	# days); NotSet when the four global ceilings are not all there; Unread
	# when the view cannot be read, which claims neither
	HrZones : [Set({ z2_max : F64, z3_max : F64, overrides : List(Str), estimate : ZoneSource.Estimate }), NotSet, Unread]
	load_hr_zones! : Sqlite.Database => HrZones
	load_hr_zones! = |db|
		match db.query!("SELECT CAST(zones_set AS INTEGER) AS zs, CAST(z1_max AS REAL) AS z1, CAST(z2_max AS REAL) AS z2, CAST(z3_max AS REAL) AS z3, CAST(z4_max AS REAL) AS z4, CAST(override_sports AS TEXT) AS ov FROM hr_zone_config", []) {
			Err(_) => Unread
			Ok(rows) =>
				match List.first(rows) {
					Err(_) => Unread
					Ok(r) =>
						match (r.i64("zs"), r.f64("z2"), r.f64("z3"), r.str("ov")) {
							(Ok(1), Ok(z2), Ok(z3), Ok(ov)) => {
								whole = |v| F64.round_to_i64_try(v) ?? 0
								bounds = List.map([r.f64("z1") ?? 0.0, z2, z3, r.f64("z4") ?? 0.0], whole)
								Set({ z2_max: z2, z3_max: z3, overrides: List.keep_if(Str.split_on(ov, ","), |s| !(Str.is_empty(s))), estimate: load_zone_estimate!(db, bounds) })
							}
							(Ok(_), Ok(_), Ok(_), Ok(_)) => NotSet
							_ => Unread
						}
				}
		}

	# What ZoneSource.estimate reads beside the global ceilings, off the
	# views the engine's summary reads them from too: each per-sport key's
	# zone, sport and ceiling (hr_zone_overrides); the sport types of the
	# sessions split by heart rate in the twelve weeks (hr_split_sessions);
	# every tt30 test's threshold heart rate, to the beat (hr_zone_tests);
	# and the configured age (hr_zone_config), 0 when none is set or it
	# cannot be read. A read that fails names no sport, so it estimates
	# nothing.
	load_zone_estimate! : Sqlite.Database, List(I64) => ZoneSource.Estimate
	load_zone_estimate! = |db, global| {
		overrides = match db.query!("SELECT CAST(zone AS INTEGER) AS n, CAST(sport AS TEXT) AS sport, CAST(ceiling AS INTEGER) AS v FROM hr_zone_overrides", []) {
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						n = r.i64("n") ? |_| BadRow
						sport = r.str("sport") ? |_| BadRow
						v = r.i64("v") ? |_| BadRow
						Ok({ n, sport, v })
					},
				)
			Err(_) => []
		}
		sports = match db.query!("SELECT DISTINCT CAST(sport_type AS TEXT) AS s FROM hr_split_sessions WHERE day >= (SELECT date(mon, '-77 days') FROM week_bounds) ORDER BY s", []) {
			Ok(rows) => List.keep_oks(rows, |r| r.str("s"))
			Err(_) => []
		}
		lthr = match db.query!("SELECT CAST(threshold_hr AS INTEGER) AS v FROM hr_zone_tests", []) {
			Ok(rows) => List.keep_oks(rows, |r| r.i64("v"))
			Err(_) => []
		}
		age = match db.query!("SELECT CAST(age AS INTEGER) AS v FROM hr_zone_config", []) {
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) => r.i64("v") ?? 0
					Err(_) => 0
				}
			Err(_) => 0
		}
		ZoneSource.estimate(global, overrides, sports, { lthr, age })
	}

	# twelve Monday weeks off the weekly_ramp view - the ONE definition of
	# weekly ramp - with fitness and its ramp in tenths, rounded by core
	# Fmt.tenths_of as the engine rounds what it prints.
	# `days` counts the week's days the series covers, the way ZoneWeek does.
	# `ctl_start` is the CTL the week started from, unrounded: the load mode
	# draws each week's change from it, and the focus line reads the hold
	# level (core.Load.hold) off it. `sessions` counts the activities that
	# started in the week, scored or not, so a week whose load is under one
	# point reads unscored when it held a session and rest when it held none
	# (core Load.day_load_text), never a measured-looking 0. `est` is the
	# part of the week's load, rounded, that its sessions scored at the
	# athlete's own median for their sport carry (load_model `imputed`), an
	# estimate the focus line and the note state (core Load.estimated_matters).
	RampWeek : { wk : Str, days : I64, tss : I64, ctl10 : I64, ramp10 : I64, ctl_start : F64, sessions : I64, est : I64, four : Four }

	# The CTL gained a week averaged over the four weeks that end on the
	# week's last day, the view's ramp_4wk (ADR 0031), unrounded: Judged for
	# a week whose four weeks lie inside the history, Unjudged for one whose
	# four weeks begin before it, where the view holds NULL.
	Four : [Judged(F64), Unjudged]

	# The CTL a week started from. The view's ramp is its end-of-week CTL less
	# the previous week's, so the start is the end less the ramp; but a week
	# that begins on or before the first day of history has no previous week,
	# and the view reports its ramp as zero there. Such a week started where
	# the engine started daily_load: the week holding the history's first day
	# from load_start's seed (zero unless the history opened with training
	# under way, ADR 0029), and a week wholly before it from zero.
	week_start_ctl : Bool, F64, F64, F64 -> F64
	week_start_ctl = |before_history, ctl_end, ramp, start| if (before_history) start else ctl_end - ramp

	# A week's fitness change in tenths, by the rule every surface prints a
	# change with (core Load.change_tenths): the difference of the week's end
	# and the end of the week before as they print, `stride load`'s "fitness
	# at end" and `stride review`'s start and end. A week before the first
	# day of history keeps the view's own zero.
	ramp_tenths : Bool, F64, F64 -> I64
	ramp_tenths = |before_history, ctl_end, ramp| if (before_history) Fmt.tenths_of(ramp) else Load.change_tenths(ctl_end, ramp)

	# 43.14 less 42.27 prints 43.1 less 42.3, a change of +0.8, where the
	# raw 0.87 would read +0.9; 48.42 less 48.95 is -0.6, not -0.5
	expect ramp_tenths(Bool.False, 43.1381585500629, 0.865744085332011) == 8 and ramp_tenths(Bool.False, 48.4228282382876, -0.529257869338991) == -6 and ramp_tenths(Bool.True, 12.0, 0.0) == 0

	load_ramp_weeks! : Sqlite.Database => List(RampWeek)
	load_ramp_weeks! = |db|
		match db.query!("SELECT CAST(wk AS TEXT) AS wk, CAST(MIN(7, MAX(0, julianday((SELECT today FROM series_clock)) - julianday(wk) + 1)) AS INTEGER) AS dys, CAST(ROUND(tss) AS INTEGER) AS tss, CAST(ctl_end AS REAL) AS ce, CAST(ramp AS REAL) AS rp, CAST(wk <= COALESCE((SELECT MIN(day) FROM daily_load), '') AS INTEGER) AS pre, CAST(COALESCE((SELECT s.seed FROM load_start s WHERE s.first_day >= weekly_ramp.wk AND s.first_day < date(weekly_ramp.wk, '+7 days')), 0) AS REAL) AS s0, (SELECT COUNT(*) FROM activities a WHERE substr(CAST(a.start_local AS TEXT), 1, 10) >= weekly_ramp.wk AND substr(CAST(a.start_local AS TEXT), 1, 10) < date(weekly_ramp.wk, '+7 days')) AS ns, CAST(ROUND(COALESCE((SELECT SUM(m.tss) FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE m.load_model = 'imputed' AND substr(CAST(a.start_local AS TEXT), 1, 10) >= weekly_ramp.wk AND substr(CAST(a.start_local AS TEXT), 1, 10) < date(weekly_ramp.wk, '+7 days')), 0)) AS INTEGER) AS est, CAST(COALESCE(ramp_4wk, 0) AS REAL) AS r4, CAST(ramp_4wk IS NOT NULL AS INTEGER) AS j4 FROM weekly_ramp ORDER BY wk ASC", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						wk = r.str("wk") ? |_| "bad"
						ts = r.i64("tss") ? |_| "bad"
						dy = r.i64("dys") ? |_| "bad"
						ce = r.f64("ce") ? |_| "bad"
						rp = r.f64("rp") ? |_| "bad"
						pre = r.i64("pre") ? |_| "bad"
						s0 = r.f64("s0") ? |_| "bad"
						ns = r.i64("ns") ? |_| "bad"
						est = r.i64("est") ? |_| "bad"
						r4 = r.f64("r4") ? |_| "bad"
						j4 = r.i64("j4") ? |_| "bad"
						Ok({ wk, days: dy, tss: ts, ctl10: Fmt.tenths_of(ce), ramp10: ramp_tenths(pre != 0, ce, rp), ctl_start: week_start_ctl(pre != 0, ce, rp, s0), sessions: ns, est, four: if (j4 != 0) Judged(r4) else Unjudged })
					},
				)
		}
}
