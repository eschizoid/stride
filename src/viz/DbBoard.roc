import core.Fmt
import core.Load
import rr.Sqlite
import rr.Cmd
import DbKit

DbBoard :: [].{
	# The form board's queries, each beside its row decoder: the load series,
	# the event ahead and the one just ridden, the families' fitness and
	# fatigue, and the projection the engine computes over the plan.

	Point : { ctl : F32, atl : F32, tsb : F32, tss : F32 }

	# a stored daily_load row as the series holds it: fitness, fatigue and
	# form at their tenth (core Fmt.tenths_of, the rounding the engine
	# prints them with), and the day's load as stored, which core
	# Load.day_load_text reads as the engine's load table does
	point_of : F64, F64, F64, F64 -> Point
	point_of = |ctl, atl, tsb, tss| { ctl: I64.to_f32(Fmt.tenths_of(ctl)) / 10.0, atl: I64.to_f32(Fmt.tenths_of(atl)) / 10.0, tsb: I64.to_f32(Fmt.tenths_of(tsb)) / 10.0, tss: F64.to_f32_wrap(tss) }

	Loaded : { data : List(Point), days : List(Str), last : { c : I64, a : I64, t : I64 }, err : Str }

	# what the board says when an event row cannot be read
	event_unreadable_text : Str
	event_unreadable_text = "event record unreadable"

	# what the board says when the daily load cannot be read, and the command
	# that rebuilds it
	load_error_text : Str
	load_error_text = "could not read your daily load - run stride analyze in a terminal, then press R"

	load_series! : Sqlite.Database => Loaded
	load_series! = |db| {
		# day is the engine-written PRIMARY KEY in canonical YYYY-MM-DD; for
		# ISO-8601 text, lexical order IS date order, and the bare column keeps
		# the primary-key index usable — wrapping it in date() would forfeit both.
		# The numeric columns are never NULL on the engine's write path (analyze
		# binds all five on every INSERT OR REPLACE), so a NULL is corruption:
		# the decode fails into the visible error state rather than plotting 0s.
		# The stored values arrive whole, and point_of holds them as the
		# engine prints them.
		q = "SELECT CAST(day AS TEXT) AS day, CAST(ctl AS REAL) AS c, CAST(atl AS REAL) AS a, CAST(tsb AS REAL) AS t, CAST(tss AS REAL) AS s FROM (SELECT day, ctl, atl, tsb, tss FROM daily_load ORDER BY day DESC LIMIT 90) ORDER BY day ASC"
		match db.query!(q, []) {
			Err(_) => { data: [], days: [], last: { c: 0, a: 0, t: 0 }, err: load_error_text }
			Ok(rows) => {
				decoded = List.map_try(
					rows,
					|r| {
						d = r.str("day") ? |_| "a daily load row with an unreadable day"
						c = r.f64("c") ? |_| "a daily load row with an unreadable fitness"
						a = r.f64("a") ? |_| "a daily load row with an unreadable fatigue"
						t = r.f64("t") ? |_| "a daily load row with an unreadable form"
						s = r.f64("s") ? |_| "a daily load row with an unreadable load"
						Ok({ d, p: point_of(c, a, t, s), c: Fmt.tenths_of(c), a: Fmt.tenths_of(a), t: Fmt.tenths_of(t) })
					},
				)
				match decoded {
					Err(why) => { data: [], days: [], last: { c: 0, a: 0, t: 0 }, err: why }
					Ok(raw) => {
						data = List.map(raw, |r| r.p)
						days = List.map(raw, |r| r.d)
						last = match List.last(raw) {
							Ok(l) => { c: l.c, a: l.a, t: l.t }
							Err(_) => { c: 0, a: 0, t: 0 }
						}
						{ data, days, last, err: "" }
					}
				}
			}
		}
	}

	Event : { day : Str, name : Str, ahead : I64, err : Str }

	# "today" is the series' own last day (MAX(day) rides the PK index), so the
	# marker and the plot share one clock; the wall clock only answers when
	# daily_load is empty. Stride's time-mode config can shift its current day
	# away from localtime, and daily_load is built against stride's day.
	# days the wall clock is past the series (0 when analyze ran today or the
	# table is empty; the clock view clamps at 0, and a missing row reads 0)
	load_stale! : Sqlite.Database => I64
	load_stale! = |db|
		match db.query!("SELECT stale_days AS st FROM series_clock", []) {
			Err(_) => 0
			Ok(rows) => match List.first(rows) {
				Err(_) => 0
				Ok(r) => match r.i64("st") {
					Ok(x) => if (x > 0) x else 0
					Err(_) => 0
				}
			}
		}

	# the most recent PAST event, for the "ridden" tile — same series clock
	Ridden : { day : Str, name : Str, ago : I64, err : Str }
	load_ridden! : Sqlite.Database => Ridden
	load_ridden! = |db|
		match db.query!("WITH anchor AS (SELECT today FROM series_clock) SELECT CAST(event_date AS TEXT) AS event_date, CAST(name AS TEXT) AS name, CAST(julianday(today) - julianday(event_date) AS INTEGER) AS ago FROM events, anchor WHERE event_date < today ORDER BY event_date DESC LIMIT 1", []) {
			Err(_) => { day: "", name: "", ago: -1, err: "events query failed" }
			Ok(rows) => match List.first(rows) {
				# no past event is a normal state, not an error
				Err(_) => { day: "", name: "", ago: -1, err: "" }
				Ok(r) => {
					d = match r.str("event_date") {
						Ok(x) => x
						Err(_) => ""
					}
					nm = match r.str("name") {
						Ok(x) => x
						Err(_) => ""
					}
					ag = match r.i64("ago") {
						Ok(x) => x
						Err(_) => -1
					}
					# a row that exists but will not decode is corruption — surface it,
					# same rule as load_event!
					if d == "" or nm == "" or ag < 0 {
						{ day: "", name: "", ago: -1, err: event_unreadable_text }
					} else {
						# the gate every drawn human-authored string passes: an
						# em-dash in an event name would render as unmapped glyphs do
						{ day: d, name: DbKit.named(nm, "event"), ago: ag, err: "" }
					}
				}
			}
		}

	load_event! : Sqlite.Database => Event
	load_event! = |db|
		match db.query!("WITH anchor AS (SELECT today FROM series_clock) SELECT CAST(event_date AS TEXT) AS event_date, CAST(name AS TEXT) AS name, CAST(julianday(event_date) - julianday(today) AS INTEGER) AS ahead FROM events, anchor WHERE event_date >= today ORDER BY event_date ASC LIMIT 1", []) {
			Err(_) => { day: "", name: "", ahead: 0, err: "events query failed" }
			Ok(rows) => match List.first(rows) {
				# no rows is the normal no-upcoming-event state, not an error
				Err(_) => { day: "", name: "", ahead: 0, err: "" }
				Ok(r) => {
					# a row that exists but does not decode is corruption, and the
					# board's rule is that corruption surfaces — same as load_series!
					decoded = match r.str("event_date") {
						Ok(d) => match r.str("name") {
							Ok(nm) => match r.i64("ahead") {
								Ok(ah) => { day: d, name: DbKit.named(nm, "event"), ahead: ah, err: "" }
								Err(_) => { day: "", name: "", ahead: 0, err: event_unreadable_text }
							}
							Err(_) => { day: "", name: "", ahead: 0, err: event_unreadable_text }
						}
						Err(_) => { day: "", name: "", ahead: 0, err: event_unreadable_text }
					}
					decoded
				}
			}
		}

	# One family's fitness and fatigue on the series' today beside the last
	# day it carried load: `fit` and `fat` are its CTL and ATL walked over
	# its own load alone, the values `stride summary` reports for it, and
	# `last` says whether the range on screen holds a day it trained.
	FamFit : { fam : Str, fit : F64, fat : F64, last : Str }

	# every family that ever carried load, from monthly_family_fitness's row
	# for the month still running, which is that family's values on the
	# series' today, fittest first. A database no engine has migrated to the
	# view answers with an error, read as none.
	load_family_today! : Sqlite.Database => List(FamFit)
	load_family_today! = |db|
		match db.query!("SELECT CAST(f.fam AS TEXT) AS f, CAST(f.fitness AS REAL) AS v, CAST(f.fatigue AS REAL) AS a, CAST(l.last AS TEXT) AS d FROM monthly_family_fitness f JOIN (SELECT fm.fam AS fam, MAX(substr(CAST(a.start_local AS TEXT), 1, 10)) AS last FROM activity_family_month fm JOIN activities a ON a.id = fm.activity_id JOIN activity_metrics m ON m.activity_id = a.id WHERE m.tss > 0 GROUP BY fm.fam) l ON l.fam = f.fam WHERE f.month = (SELECT substr(today, 1, 7) FROM series_clock) ORDER BY f.fitness DESC, f.fam", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						v = r.f64("v") ? |_| "bad"
						a = r.f64("a") ? |_| "bad"
						d = r.str("d") ? |_| "bad"
						Ok({ fam: f, fit: v, fat: a, last: d })
					},
				)
		}

	# CP / W' / r2 come from the ENGINE, not from a second regression here: the
	# fit is Curves.hyperbolic_fit's job and a copy would drift from it. The
	# engine binary is run directly, with no shell between: the window names
	# `stride` in its grants, so no interpreter is handed an argument here. A
	# field that does not parse is -1, and the view says the fit
	# is unavailable rather than drawing a fit of zeros.
	# The day the window's projection runs to (ADR 0022): the later of the
	# latest open session after series_clock's today and the next event on
	# or after it, or "" when neither exists. Days the plan leaves empty are
	# filled from the athlete's recent training, so an event past the
	# plan's end is reached and the event tile reads it; the board draws
	# only the plan's span of the walk (load_plan_end!, Board.plan_span).
	load_plan_horizon! : Sqlite.Database => Str
	load_plan_horizon! = |db|
		match db.query!("SELECT CAST(MAX(COALESCE((SELECT MAX(target_date) FROM planned_sessions WHERE COALESCE(status, 'open') = 'open' AND target_date > (SELECT today FROM series_clock)), ''), COALESCE((SELECT MIN(event_date) FROM events WHERE event_date >= (SELECT today FROM series_clock)), '')) AS TEXT) AS hz", []) {
			Err(_) => ""
			Ok(rows) => match List.first(rows) {
				Ok(r) => r.str("hz") ?? ""
				Err(_) => ""
			}
		}

	# The written plan's last day: the latest open session after
	# series_clock's today, a rest session included, or "" with none. The
	# board draws the projection through this day and no further.
	load_plan_end! : Sqlite.Database => Str
	load_plan_end! = |db|
		match db.query!("SELECT CAST(COALESCE((SELECT MAX(target_date) FROM planned_sessions WHERE COALESCE(status, 'open') = 'open' AND target_date > (SELECT today FROM series_clock)), '') AS TEXT) AS pe", []) {
			Err(_) => ""
			Ok(rows) => match List.first(rows) {
				Ok(r) => r.str("pe") ?? ""
				Err(_) => ""
			}
		}

	# `stride project <date>` read for the board: the engine's own walk over
	# the recorded plan, so the window shows exactly the numbers the command
	# returns. `considered` is the open sessions in the window, `projected`
	# the ones whose target the engine priced into a load, `days` the
	# payload's series, the walk day by day to the horizon, and `unpriced`
	# the days of the planned sessions it could not price (`unprojected`),
	# which the series marks with no load, as it does a day with no plan and
	# no recent training.
	Projection : { ok : Bool, ctl : F64, tsb : F64, considered : I64, projected : I64, days : List(ProjDay), unpriced : List(Str), check : ProjCheck }

	# the dates of the payload's `unprojected` rows, read from its top level,
	# where the series has been cut out (DbKit.json_rows)
	unpriced_days : Str -> List(Str)
	unpriced_days = |top|
		match Str.split_on(top, "\"unprojected\":[") {
			[_, rest] => List.keep_if(List.map(DbKit.json_rows(rest), |r| DbKit.json_string(r, "date")), |d| d != "")
			_ => []
		}

	# the forecast check (ADR 0022) at the distance the one-line check
	# states (core Load.check_line_days), in the fields core Load.check_text
	# reads; NoCheck when the payload carries none that reads
	ProjCheck : [NoCheck, Check({ known : Bool, weeks : U64, through : Str, days_out : I64, mae : F64, unchanged : F64 })]

	# one projected day: its date, state and load, whether that load is
	# known, and where it came from (target, estimate, habit, rest or none)
	ProjDay : { day : Str, ctl : F32, atl : F32, tsb : F32, tss : F32, known : Bool, source : Str }

	no_projection : Projection
	no_projection = { ok: Bool.False, ctl: 0.0, tsb: 0.0, considered: 0, projected: 0, days: [], unpriced: [], check: NoCheck }

	# The series array is cut out before the top-level keys are read: its
	# rows carry `ctl`, `atl` and `tsb` too, and a key scan reads the first
	# match. Its rows hold no nested array, so the first `]` closes it. A row
	# missing a field fails the whole series, its source included, and the
	# board then draws none.
	parse_projection : Str -> Projection
	parse_projection = |out| {
		cut = match Str.split_on(out, "\"series\":[") {
			[head, rest] =>
				match Str.split_first(rest, "]") {
					Ok({ before, after }) => { top: "${head}${after}", rows: before }
					Err(_) => { top: out, rows: "" }
				}

			_ => { top: out, rows: "" }
		}
		json_f64 = |key| F64.from_str(DbKit.json_number(cut.top, key))
		json_i64 = |key| I64.from_str(DbKit.json_number(cut.top, key))
		days = List.map_try(
			List.keep_if(Str.split_on(cut.rows, "},{"), |r| r != ""),
			|r| {
				json_f32 = |key| F32.from_str(DbKit.json_number(r, key))
				source = DbKit.json_string(r, "load_source")
				if (source == "") Err(NoSource) else Ok({ day: DbKit.json_string(r, "date"), ctl: json_f32("ctl")?, atl: json_f32("atl")?, tsb: json_f32("tsb")?, tss: json_f32("load")?, known: Str.contains(r, "\"load_known\":true"), source })
			},
		)
		match (json_f64("ctl"), json_f64("tsb"), json_i64("sessions_considered"), json_i64("sessions_projected"), days) {
			(Ok(c), Ok(t), Ok(sc), Ok(sp), Ok(ds)) => if (Str.contains(cut.top, "\"baseline_known\":true")) { ok: Bool.True, ctl: c, tsb: t, considered: sc, projected: sp, days: ds, unpriced: unpriced_days(cut.top), check: parse_check(cut.top) } else no_projection
			_ => no_projection
		}
	}

	# The check's row for the one-line distance, cut from the payload's
	# forecast_check. The encoder writes each row's keys in name order, so
	# the row opens on its days_out, and its first `}` closes load_sources,
	# the one nested object, which sorts after every key read here. A check
	# that did not run, lost its weeks, or a row that lost an error the
	# line states, is NoCheck: the board then prints no line.
	parse_check : Str -> ProjCheck
	parse_check = |top|
		match Str.split_on(top, "\"forecast_check\":{") {
			[_, fc] =>
				match Str.split_on(fc, "{\"days_out\":${Load.check_line_days.to_str()},") {
					[_, rest] =>
						match (Str.split_first(rest, "}"), U64.from_str(DbKit.json_number(fc, "weeks"))) {
							(Ok({ before: row, after: _ }), Ok(weeks)) if Str.contains(fc, "\"ran\":true") =>
								match (F64.from_str(DbKit.json_number(row, "fitness_mae")), F64.from_str(DbKit.json_number(row, "fitness_unchanged_mae"))) {
									(Ok(mae), Ok(unchanged)) => Check({ known: Str.contains(row, "\"known\":true"), weeks, through: DbKit.json_string(row, "last_base"), days_out: Load.check_line_days, mae, unchanged })
									_ => NoCheck
								}
							_ => NoCheck
						}
					_ => NoCheck
				}
			_ => NoCheck
		}

	load_projection! : Cmd.Runner, Str => Projection
	load_projection! = |runner, day| {
		out = match runner.run_utf8!({ program: "stride", args: ["project", day, "--json"] }) {
			Ok(o) => if (o.status == Exited(0)) o.stdout else ""
			Err(_) => ""
		}
		parse_projection(out)
	}

	find_idx = |days, target|
		List.fold(
			List.map_with_index(days, |d, i| { day: d, index: i }),
			{ found: Bool.False, idx: 0.U64 },
			|acc, x| if (x.day == target) ({ found: Bool.True, idx: x.index }) else acc,
		)
}

# the engine's payload, as `stride project` prints it; a baseline it could
# not measure, or output that is not the payload, projects nothing
expect {
	p = DbBoard.parse_projection("{\"schema_version\":4,\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"days_away\":4,\"ftp_known\":true,\"hypothetical\":[],\"plan_source\":\"recorded\",\"projected_from\":\"2026-11-04\",\"sessions_considered\":4,\"sessions_projected\":1,\"target_date\":\"2026-11-08\",\"tsb\":7.42}}")
	p.ok and (p.ctl - 47.92).abs() < 0.001 and (p.tsb - 7.42).abs() < 0.001 and p.considered == 4 and p.projected == 1 and p.unpriced == []
}
expect !(DbBoard.parse_projection("{\"schema_version\":4,\"data\":{\"atl\":0,\"baseline_known\":false,\"ctl\":0,\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":0}}").ok)
expect !(DbBoard.parse_projection("").ok)

# the series is read row by row, each row's own fields and flag, and the
# top-level numbers stay the payload's own although every row carries the
# same keys and the series sorts before `tsb`
expect {
	p = DbBoard.parse_projection("{\"schema_version\":4,\"data\":{\"atl\":53.2,\"baseline_known\":true,\"ctl\":54.2,\"days_away\":3,\"ftp_known\":true,\"hypothetical\":[],\"plan_source\":\"recorded\",\"projected_from\":\"2026-11-25\",\"series\":[{\"atl\":55.35,\"ctl\":53.21,\"date\":\"2026-11-26\",\"load\":6.67,\"load_known\":true,\"load_source\":\"target\",\"tsb\":-2.14},{\"atl\":49.1,\"ctl\":52.0,\"date\":\"2026-11-27\",\"load\":0,\"load_known\":false,\"load_source\":\"none\",\"tsb\":2.9},{\"atl\":53.2,\"ctl\":54.2,\"date\":\"2026-11-28\",\"load\":81.5,\"load_known\":true,\"load_source\":\"estimate\",\"tsb\":1.0}],\"sessions_considered\":3,\"sessions_projected\":2,\"target_date\":\"2026-11-28\",\"tsb\":1.0,\"unprojected\":[{\"date\":\"2026-11-27\",\"reason\":\"no_target\",\"target_literal\":\"\"}]}}")
	near = |a, b| (a - b).abs() < 0.001
	p.ok
		and near(p.ctl, 54.2)
		and near(p.tsb, 1.0)
		and p.considered == 3
		and p.projected == 2
		and List.map(p.days, |d| d.day) == ["2026-11-26", "2026-11-27", "2026-11-28"]
		and List.map(p.days, |d| d.known) == [Bool.True, Bool.False, Bool.True]
		and List.map(p.days, |d| d.source) == ["target", "none", "estimate"] and p.unpriced == ["2026-11-27"]
		and List.all(List.map2(p.days, [{ c: 53.21, a: 55.35, t: -2.14, l: 6.67 }, { c: 52.0, a: 49.1, t: 2.9, l: 0.0 }, { c: 54.2, a: 53.2, t: 1.0, l: 81.5 }], |d, w| near(d.ctl, w.c) and near(d.atl, w.a) and near(d.tsb, w.t) and near(d.tss, w.l)), |ok| ok)
}

# an empty series parses to no days; a row that lost a field drops the
# whole projection rather than drawing a day of zeros, and a row with
# every number but no source drops it too
expect {
	p = DbBoard.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[],\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":7.42}}")
	p.ok and List.is_empty(p.days) and (p.tsb - 7.42).abs() < 0.001
}
expect !(DbBoard.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[{\"atl\":1.0,\"date\":\"2026-11-26\",\"load\":0,\"load_known\":true,\"tsb\":1.0}],\"sessions_considered\":1,\"sessions_projected\":1,\"tsb\":7.42}}").ok)
expect !(DbBoard.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[{\"atl\":1.0,\"ctl\":2.0,\"date\":\"2026-11-26\",\"load\":0,\"load_known\":true,\"tsb\":1.0}],\"sessions_considered\":1,\"sessions_projected\":1,\"tsb\":7.42}}").ok)

# the forecast check is read from the two-week row of the payload's
# forecast_check, the other rows ignored; a check that did not run, one
# without its weeks, or a row without the errors the line states is no
# check, and the projection still reads
expect {
	row = |d, known, mae| "{\"days_out\":${d},\"fatigue_bias\":0.1,\"fatigue_mae\":3.2,\"fatigue_max\":9.5,\"fatigue_unchanged_mae\":3.0,\"fitness_bias\":-0.7,\"fitness_mae\":${mae},\"fitness_max\":6.15,\"fitness_unchanged_mae\":2.08,\"form_bias\":0.3,\"form_mae\":8.1,\"form_max\":16.5,\"form_unchanged_mae\":7.0,\"known\":${known},\"last_base\":\"2026-11-08\",\"load_sources\":{\"estimate\":2,\"habit\":109,\"none\":0,\"rest\":0,\"target\":1},\"weeks_checked\":8}"
	doc = |check| "{\"schema_version\":4,\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"days_away\":3,${check}\"ftp_known\":true,\"series\":[],\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":7.42}}"
	check = |rows, tail| "\"forecast_check\":{\"horizons\":[${rows}],\"problem\":\"\",${tail}},"
	full = doc(check("${row("7", "true", "4.1")},${row("14", "true", "2.14")},${row("28", "false", "0")}", "\"ran\":true,\"weeks\":8"))
	short = doc(check("${row("7", "false", "0")},${row("14", "false", "0")},${row("28", "false", "0")}", "\"ran\":true,\"weeks\":8"))
	noweeks = doc(check(row("14", "true", "2.14"), "\"ran\":true"))
	notrun = doc(check(row("14", "false", "0"), "\"ran\":false,\"weeks\":8"))
	none = |c|
		match c {
			NoCheck => Bool.True
			Check(_) => Bool.False
		}
	p = DbBoard.parse_projection(full)
	p.ok
		and (
			match p.check {
				Check(c) => c.known and c.weeks == 8 and c.days_out == 14 and c.through == "2026-11-08" and (c.mae - 2.14).abs() < 0.000001 and (c.unchanged - 2.08).abs() < 0.000001
				NoCheck => Bool.False
			}
		)
		and (
			match DbBoard.parse_projection(short).check {
				Check(c) => !(c.known)
				NoCheck => Bool.False
			}
		)
		and none(DbBoard.parse_projection(noweeks).check)
		and DbBoard.parse_projection(noweeks).ok
		and none(DbBoard.parse_projection(notrun).check)
		and none(DbBoard.parse_projection(doc("")).check)
}

# the days of sessions the plan could not price are read whole whatever a
# target's words hold: brackets, braces, commas and escaped quotes
expect {
	top = "\"tsb\":1.0,\"unprojected\":[{\"date\":\"2026-11-27\",\"reason_code\":\"unpriced\",\"target_literal\":\"3x10 [Z2], then {easy},{easy}\"},{\"date\":\"2026-11-29\",\"reason_code\":\"unpriced\",\"target_literal\":\"\\\"hard\\\" ]\"}],\"z\":[1]"
	DbBoard.unpriced_days(top) == ["2026-11-27", "2026-11-29"]
		and DbBoard.unpriced_days("\"unprojected\":[],\"z\":[{\"date\":\"2026-11-30\"}]") == []
		and DbBoard.unpriced_days("\"tsb\":1.0") == []
}
