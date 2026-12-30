import core.Sports
import rr.Sqlite
import rr.Cmd
import DbKit

DbCareer :: [].{
	# The career view's queries, each beside its row decoder: the families'
	# monthly spines, their thresholds and tests, and the sports' totals.

	# The career, assembled from views: per-sport totals, the calendar-month
	# load, a family's month-close threshold and its fitness at each month's
	# close. Months come from monthly_load's rows only - a month with no
	# training anywhere produces no bar. A spine_v of 0 means "no threshold
	# measured that month", drawn as no dot; a fit of -1 means the family had
	# no session yet. partial marks the month still in progress.
	CareerMonth : { month : Str, load : I64, spine_v : I64, fit : I64, partial : Bool }
	# the spine family: whichever family has the most months of threshold data,
	# with the kind that says how to read and label it. An athlete who only
	# runs gets pace, one who only rides gets power, and the arc means the same
	# thing either way because the stored value is a SPEED in both.
	SpineFam : { fam : Str, kind : Str, months : I64 }
	# one family's whole arc, ready to draw. Every page F cycles is loaded at
	# launch (Career.cycle_fams names them: the threshold families widest
	# first, then the families with sessions and no threshold, whose kind
	# matches no threshold row and so reads 0 every month), so switching
	# between them is a memory read rather than a task round-trip - the same
	# reason the trace picker caches its sessions.
	CareerSpine : { fam : Str, kind : Str, rows : List(CareerMonth) }
	CareerSport : { sport : Str, sessions : I64, hours10 : I64, dist_m : F64 }
	# A pace spine is read at its family's default setting (Sports.settings:
	# outdoors, in a pool), where the engine keeps one per setting; the rows
	# of every other kind carry none.
	default_setting_sql : Str
	default_setting_sql = {
		heads = List.keep_oks(Sports.families, |f| List.first(f.sports))
		defaults = List.keep_oks(heads, |h| List.first(Sports.settings(h)))
		"COALESCE(setting, '') IN ('', ${Str.join_with(List.map(defaults, |s| "'${s}'"), ", ")})"
	}

	# Strength has its own tab, which reads lifts rather than monthly tonnage,
	# so the career spine leaves the tonnage kind out.
	load_spine_fams! : Sqlite.Database => List(SpineFam)
	load_spine_fams! = |db|
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(kind AS TEXT) AS k, COUNT(*) AS n FROM monthly_threshold WHERE kind <> 'tonnage' AND ${default_setting_sql} GROUP BY fam, kind ORDER BY n DESC, fam", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						k = r.str("k") ? |_| "bad"
						n = r.i64("n") ? |_| "bad"
						Ok({ fam: f, kind: k, months: n })
					},
				)
		}

	# every family's arc, from three reads however many families there are:
	# monthly_load (the ground, shared by every spine), monthly_threshold
	# (every family's month-close threshold) and monthly_family_fitness (every
	# family's fitness at each month's close) are each read once, and the
	# per-family rows are assembled in memory. spine_v is the threshold at its
	# kind's resolution (spine_value), 0 when the family had no threshold that
	# month; fit is the fitness in tenths, -1 before the family's first
	# session, when it has none. Families keep the input order (widest career
	# first, as load_spine_fams! sorts them); rows run month-ascending.
	load_career_spines! : Sqlite.Database, List(SpineFam), Str => List(CareerSpine)
	load_career_spines! = |db, fams, today_mod| {
		base = load_monthly_base_at!(db, today_mod)
		thr = load_all_thresholds!(db)
		fit = load_family_fitness!(db)
		List.map(
			fams,
			|f| {
				mine = List.keep_if(fit, |x| x.fam == f.fam)
				rows = List.map(
					base,
					|b| {
						spine_v = List.fold(thr, 0, |acc, x| if (x.fam == f.fam and x.kind == f.kind and x.month == b.month) x.spine_v else acc)
						fv = List.fold(mine, -1, |acc, x| if (x.month == b.month) x.fit else acc)
						{ month: b.month, load: b.load, spine_v, fit: fv, partial: b.partial }
					},
				)
				{ fam: f.fam, kind: f.kind, rows }
			},
		)
	}

	# every family's fitness at each month's close, in tenths, in one read of
	# monthly_family_fitness. A database no engine has migrated to the view
	# answers with an error, read as none.
	load_family_fitness! : Sqlite.Database => List({ fam : Str, month : Str, fit : I64 })
	load_family_fitness! = |db|
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(month AS TEXT) AS m, CAST(fitness AS REAL) AS v FROM monthly_family_fitness", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						m = r.str("m") ? |_| "bad"
						v = r.f64("v") ? |_| "bad"
						Ok({ fam: f, month: m, fit: (v * 10.0).round_to_i64_try().ok_or(0) })
					},
				)
		}

	# the spine ground, shared by every family: one row per month with its
	# total load and whether it is the still-open current month (partial). Read
	# once; the per-family arcs all stand on it.
	# the open month is the athlete's current month (today_mod!), not UTC's
	load_monthly_base_at! : Sqlite.Database, Str => List({ month : Str, load : I64, partial : Bool })
	load_monthly_base_at! = |db, today_mod|
		match db.query!("SELECT CAST(month AS TEXT) AS m, CAST(ROUND(load) AS INTEGER) AS ld, CASE WHEN month = strftime('%Y-%m', 'now', '${today_mod}') THEN 1 ELSE 0 END AS pt FROM monthly_load ORDER BY month ASC", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						m = r.str("m") ? |_| "bad"
						ld = r.i64("ld") ? |_| "bad"
						pt = r.i64("pt") ? |_| "bad"
						Ok({ month: m, load: ld, partial: pt == 1 })
					},
				)
		}

	# the months a marked threshold test (ADR 0020) sets a family's spine from,
	# with the threshold signal it sets (power or pace): power and pace tests
	# only, since a heart-rate test moves no spine. An engine older than the
	# tests table answers with an error, read as none.
	load_test_months! : Sqlite.Database => List({ fam : Str, month : Str, kind : Str, signal : Str })
	load_test_months! = |db|
		match db.query!("SELECT CAST(a.sport_family AS TEXT) AS f, substr(CAST(a.start_local AS TEXT), 1, 7) AS m, CAST(t.kind AS TEXT) AS k, CAST(t.signal AS TEXT) AS sg FROM threshold_tests t JOIN activities a ON a.id = t.activity_id WHERE t.signal <> 'hr' ORDER BY a.start_local", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						m = r.str("m") ? |_| "bad"
						k = r.str("k") ? |_| "bad"
						sg = r.str("sg") ? |_| "bad"
						Ok({ fam: f, month: m, kind: k, signal: sg })
					},
				)
		}

	# The words a mark on a family's spine names a told effort's months by
	# (ADR 0032): the month it starts setting the threshold, and the month a
	# measured threshold replaces it.
	told_start : Str
	told_start = "told"

	told_end : Str
	told_end = "replaces told"

	# The months a told effort starts and stops setting a family's spine,
	# per threshold signal, read off the sources the scored sessions store:
	# the month of the first session scored against it (`told_start`), and
	# the month of the first session after its last that a marked test or the
	# derivation scores in the same population (`told_end`), absent while
	# none has. The rows on the water stand apart from the erg's power, as
	# on the spine; a pace is read at each session's own setting, so a
	# treadmill run never replaces a road run's told pace. An engine older
	# than the source columns answers with an error, read as none.
	load_told_months! : Sqlite.Database => List({ fam : Str, month : Str, kind : Str, signal : Str })
	load_told_months! = |db| {
		fam = "CAST(COALESCE(a.sport_family, a.sport_type) AS TEXT)"
		power = "SELECT ${fam} AS fam, 'power' AS sg, '' AS st, CAST(a.start_local AS TEXT) AS s, COALESCE(CAST(m.ftp_source_used AS TEXT), '') AS src FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.ftp_used, 0) > 0 AND NOT ${Sports.on_water_sql("a")}"
		pace = "SELECT ${fam} AS fam, 'pace' AS sg, CAST(${Sports.session_setting_sql("a")} AS TEXT) AS st, CAST(a.start_local AS TEXT) AS s, COALESCE(CAST(m.pace_source_used AS TEXT), '') AS src FROM activities a JOIN activity_metrics m ON m.activity_id = a.id WHERE COALESCE(m.threshold_pace_used, 0) > 0"
		q = "WITH r AS (${power} UNION ALL ${pace}), t AS (SELECT fam, sg, st, MIN(s) AS s0, MAX(s) AS s1 FROM r WHERE src = '${told_source}' GROUP BY fam, sg, st) SELECT t.fam AS f, t.sg AS sg, substr(t.s0, 1, 7) AS m0, COALESCE((SELECT substr(MIN(r.s), 1, 7) FROM r WHERE r.fam = t.fam AND r.sg = t.sg AND r.st = t.st AND r.s > t.s1 AND r.src IN ('test', 'derived')), '') AS m1 FROM t ORDER BY t.s0"
		match db.query!(q, []) {
			Err(_) => []
			Ok(rows) =>
				List.join(
					List.keep_oks(
						rows,
						|r| {
							f = r.str("f") ? |_| "bad"
							sg = r.str("sg") ? |_| "bad"
							m0 = r.str("m0") ? |_| "bad"
							m1 = r.str("m1") ? |_| "bad"
							Ok(told_marks(f, sg, m0, m1))
						},
					),
				)
		}
	}

	# a told effort's marks on its family's spine: its start, and the month
	# a measured threshold replaces it when one has ("" while none has)
	told_marks : Str, Str, Str, Str -> List({ fam : Str, month : Str, kind : Str, signal : Str })
	told_marks = |fam, signal, start, end|
		List.concat([{ fam, month: start, kind: told_start, signal }], if (Str.is_empty(end)) [] else [{ fam, month: end, kind: told_end, signal }])

	# the source a scored session stores for a threshold a told effort set
	told_source : Str
	told_source = "self_reported"

	expect told_marks("Ride", "power", "2026-09", "2026-11") == [{ fam: "Ride", month: "2026-09", kind: "told", signal: "power" }, { fam: "Ride", month: "2026-11", kind: "replaces told", signal: "power" }]
	expect told_marks("Run", "pace", "2026-10", "") == [{ fam: "Run", month: "2026-10", kind: "told", signal: "pace" }]

	# How many units of a spine value one integer step is, per kind: watts and
	# kilograms are held in tenths, and pace, a speed in metres per second, at
	# 2^56 steps to the metre per second. An F64 of 1/16 m/s or more is a whole
	# multiple of 2^-56, so the speed analyze stored times 2^56 is an integer
	# that the I64 holds exactly and that reads back, divided by 2^56, as the
	# very F64 the engine formats: a pace label prints what the terminal
	# prints (core Units.sport_pace), where any decimal step rounds the speed
	# and can move a pace by a second. Below 128 m/s the value stays under
	# 2^63.
	spine_scale : Str -> I64
	spine_scale = |kind| if (kind == "pace") pace_scale else 10

	pace_scale : I64
	pace_scale = 72057594037927936

	# 2^56, the pace scale, is the power of two it says
	expect pace_scale == List.fold(List.repeat(2, 56), 1, |a, b| a * b)

	# a month-close value as the window holds it, at its kind's resolution
	spine_value : Str, F64 -> I64
	spine_value = |kind, v| (v * I64.to_f64(spine_scale(kind))).round_to_i64_try().ok_or(0)

	# every family's month-close threshold at its kind's resolution, every
	# kind, in ONE read of the expensive monthly_threshold view. A family can
	# carry two kinds (a run with a power meter has both a power and a pace
	# threshold), so a row names its kind. A month/family/kind with no
	# threshold has no row here, and the assembler above scores it 0.
	load_all_thresholds! : Sqlite.Database => List({ fam : Str, kind : Str, month : Str, spine_v : I64 })
	load_all_thresholds! = |db|
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(kind AS TEXT) AS k, CAST(month AS TEXT) AS m, CAST(value AS REAL) AS v FROM monthly_threshold WHERE ${default_setting_sql}", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						k = r.str("k") ? |_| "bad"
						m = r.str("m") ? |_| "bad"
						v = r.f64("v") ? |_| "bad"
						Ok({ fam: f, kind: k, month: m, spine_v: spine_value(k, v) })
					},
				)
		}

	# distance leaves SQL in METRES: rounding to a display unit here would bake
	# the athlete's setting into the loader, and the renderer is the last moment
	load_career_sports! : Sqlite.Database => List(CareerSport)
	load_career_sports! = |db|
		match db.query!("SELECT CAST(sport AS TEXT) AS s, sessions AS n, CAST(ROUND(secs / 360.0) AS INTEGER) AS h10, CAST(COALESCE(meters, 0) AS REAL) AS m FROM career_totals ORDER BY sessions DESC, sport", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						s = r.str("s") ? |_| "bad"
						n = r.i64("n") ? |_| "bad"
						h10 = r.i64("h10") ? |_| "bad"
						m = r.f64("m") ? |_| "bad"
						Ok({ sport: s, sessions: n, hours10: h10, dist_m: m })
					},
				)
		}

	# one family's own month: the load it carried, how many sessions built it
	# and their moving seconds. `monthly_load` pools every sport, which cannot
	# answer what the SELECTED family did - and a spine whose family has no
	# threshold data (strength before any sets are pasted) would otherwise put
	# nothing of its own on screen. Grouped on the stored `sport_family`
	# falling back to `sport_type`, the same expression monthly_threshold
	# groups on: a trigger canonicalizes the column on insert, and the
	# COALESCE covers a row written before it existed.
	FamMonth : { fam : Str, month : Str, load : I64, sessions : I64, secs : I64 }
	load_fam_months! : Sqlite.Database => List(FamMonth)
	load_fam_months! = |db|
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(month AS TEXT) AS m, load AS ld, sessions AS n, secs AS s FROM monthly_family_load ORDER BY f, m", []) {
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						m = r.str("m") ? |_| "bad"
						ld = r.i64("ld") ? |_| "bad"
						n = r.i64("n") ? |_| "bad"
						s = r.i64("s") ? |_| "bad"
						Ok({ fam: f, month: m, load: ld, sessions: n, secs: s })
					},
				)
			# a database no engine has migrated to the view's moving seconds
			# still reads its load and sessions, with no time in any month
			Err(_) =>
				match db.query!("SELECT CAST(month AS TEXT) AS m, CAST(fam AS TEXT) AS f, load AS ld, sessions AS n FROM monthly_family_load ORDER BY f, m", []) {
					Err(_) => []
					Ok(rows) =>
						List.keep_oks(
							rows,
							|r| {
								f = r.str("f") ? |_| "bad"
								m = r.str("m") ? |_| "bad"
								ld = r.i64("ld") ? |_| "bad"
								n = r.i64("n") ? |_| "bad"
								Ok({ fam: f, month: m, load: ld, sessions: n, secs: 0 })
							},
						)
				}
		}

	# A distance over the whole history, as the engine stored it per run
	# (the activity_race_bests view): the distance's key (core
	# Races.distances), its status (`timed`, else why it has no time), the
	# time in seconds (0 without one), the day of the run it lies in or the
	# status is about, and that run's whole distance in metres.
	RaceBest : { distance : Str, status : Str, secs : F64, day : Str, run_m : F64 }

	# The runs the race times read: the sport type `stride pace-curve N Run`
	# names, at the setting it reads by default (Sports.type_settings), so
	# the page and that command read one population.
	race_sport : Str
	race_sport = "Run"

	race_setting : Str
	race_setting = (List.first(Sports.type_settings(race_sport))) ?? ""

	# each distance's fastest run of the population, the earlier run first
	# among equal times, and for a distance no run timed the first status
	# that holds (not read yet, no distance stream, recorded and not timed,
	# just short), the
	# longest such run first; a distance no run came near has no row. A database no
	# engine has migrated to the view answers with an error, read as none.
	load_race_bests! : Sqlite.Database => List(RaceBest)
	load_race_bests! = |db|
		match db.query!("SELECT CAST(distance AS TEXT) AS d, CAST(status AS TEXT) AS st, CAST(COALESCE(secs, 0) AS REAL) AS s, CAST(day AS TEXT) AS dy, CAST(run_m AS REAL) AS rm FROM (SELECT distance, status, secs, day, run_m, ROW_NUMBER() OVER (PARTITION BY distance ORDER BY CASE status WHEN 'timed' THEN 0 WHEN 'not_scored' THEN 1 WHEN 'no_stream' THEN 2 WHEN 'not_timed' THEN 3 ELSE 4 END, COALESCE(secs, 0), run_m DESC, start_local, activity_id) AS rn FROM activity_race_bests WHERE sport_type = :sp COLLATE NOCASE AND (:set = '' OR setting = :set)) WHERE rn = 1", [{ name: ":sp", value: String(race_sport) }, { name: ":set", value: String(race_setting) }]) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						d = r.str("d") ? |_| "bad"
						st = r.str("st") ? |_| "bad"
						s = r.f64("s") ? |_| "bad"
						dy = r.str("dy") ? |_| "bad"
						rm = r.f64("rm") ? |_| "bad"
						Ok({ distance: d, status: st, secs: s, day: dy, run_m: rm })
					},
				)
		}

	# Each career page's threshold as the engine reads it today: for a page
	# whose sport has a threshold on `signal` ("power" or "pace"), the
	# engine's reason it is absent and what sets one, from its curve command
	# over the derivation's 60 days (DbKit.engine_why): `why` the reason,
	# `next` what sets one; each "" when the sport has one, when the page has
	# no threshold signal, and when the command fails.
	load_career_why! : Cmd.Runner, List({ fam : Str, signal : Str }) => List({ fam : Str, why : Str, next : Str })
	load_career_why! = |runner, pages| {
		one! = |p| {
			pace = p.signal == "pace"
			out = match runner.run_utf8!({ program: "stride", args: [if (pace) "pace-curve" else "power-curve", "60", p.fam, "--json"] }) {
				Ok(o) => if (o.status == Exited(0)) o.stdout else ""
				Err(_) => ""
			}
			w = DbKit.engine_why(out, if (pace) "threshold" else "ftp")
			{ fam: p.fam, why: w.why, next: w.next }
		}
		var $out = []
		for p in List.keep_if(pages, |pg| pg.signal != "") {
			$out = List.append($out, one!(p))
		}
		$out
	}
}
