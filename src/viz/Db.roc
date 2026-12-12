import core.Bus
import core.Fmt
import core.Laps
import core.RepMax
import core.Load
import core.Series
import core.Sports
import core.Route
import core.Units
import core.Weather
import core.Zone
import core.ZoneSource
import rr.Sqlite
import rr.Cmd
import Geo
import Motion
import Pane
import Tiles

Db :: [].{
	CurvePt : { dur_s : I64, watts : F32 }
	DayLine : { title : Str, stats : Str, extra : Str, zones : List(I64) }

	# the brand atlases carry ASCII; human-authored text (plan details, session
	# names, rationales) arrives with em-dashes, arrows, checkmarks and
	# ellipses that would render as '?'. One gate maps them to ASCII at load
	# time. The window's OWN literals must not rely on it either: a glyph the
	# atlas lacks draws as '?' wherever it is written, so a literal carries
	# three dots, never the single ellipsis character.
	ascii_safe : Str -> Str
	ascii_safe = |s|
		Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(s, "—", "-"), "–", "-"), "→", "->"), "←", "<-"), "✓", "ok"), "≤", "<="), "≥", ">="), "·", "-"), "…", "...")

	# the ellipsis and the em dash are the two glyphs human-authored text
	# carries most often; both map, each to the ASCII a reader expects of it
	expect ascii_safe("wait… — done") == "wait... - done"
	Seg : { kind : Str, start_s : I64, dur_s : I64 }
	Fit : { cp : F32, w_prime : F32, r2 : F32, points : F32, ok : Bool }
	# a marked test in force for the curve's family (ADR 0020): its threshold
	# in the fit's own units (watts, or a speed in m/s), 0 when none is
	TestAnchor : { value : F32, kind : Str, date : Str }

	# what the power tab's top line reads: the engine's answer for the curve
	# (parse_fit)
	CurveInfo : FitRead

	Point : { ctl : F32, atl : F32, tsb : F32, tss : F32 }

	# a stored daily_load row as the series holds it: fitness, fatigue and
	# form at their tenth (core Fmt.tenths_of, the rounding the engine
	# prints them with), and the day's load as stored, which core
	# Load.day_load_text reads as the engine's load table does
	point_of : F64, F64, F64, F64 -> Point
	point_of = |ctl, atl, tsb, tss| { ctl: I64.to_f32(Fmt.tenths_of(ctl)) / 10.0, atl: I64.to_f32(Fmt.tenths_of(atl)) / 10.0, tsb: I64.to_f32(Fmt.tenths_of(tsb)) / 10.0, tss: F64.to_f32_wrap(tss) }
	# integer tenths -> "41.9" / "-8.9"; the rule lives in core.Fmt so the CLI
	# and the window cannot drift on the zero-crossing sign
	fmt1 : I64 -> Str
	fmt1 = |t| Fmt.tenths(t)

	# F32 -> "41.9", through the same integer-tenths door as fmt1
	# The window's one rule for a whole number a person reads: thousands
	# grouped with commas (13,201), and a unit, when it has one, one space
	# after the number (447 h). Axis tick labels and dates keep their short
	# forms, and nothing published on the bus or written to a capture's
	# status row passes through here.
	grouped : I64 -> Str
	grouped = |n| {
		# the sign comes off the string, not the number: negating I64.min
		# overflows, its text does not
		txt = I64.to_str(n)
		digits = Str.to_utf8(Str.drop_prefix(txt, "-"))
		len = List.len(digits)
		out = List.join(List.map_with_index(digits, |d, i| if (i > 0 and (len - i) % 3 == 0) [',', d] else [d]))
		"${if (n < 0) "-" else ""}${Str.from_utf8_lossy(out)}"
	}

	num_unit : I64, Str -> Str
	num_unit = |n, unit| "${grouped(n)} ${unit}"

	# The window's one rule for a duration a person reads: whole minutes
	# under an hour ("45 min"), then hours and two-digit minutes ("1 h 30",
	# "4 h 05"), and the hours alone on the hour ("2 h"). The minute is core
	# Fmt.minutes', so a session's time rounds as the engine's tables round
	# it.
	duration_text : I64 -> Str
	duration_text = |secs| {
		mins = Fmt.minutes(secs)
		h = mins // 60
		mm = mins % 60
		if (h == 0) "${I64.to_str(mm)} min" else if (mm == 0) num_unit(h, "h") else "${grouped(h)} h ${if (mm < 10) "0" else ""}${I64.to_str(mm)}"
	}

	expect duration_text(2700) == "45 min" and duration_text(5400) == "1 h 30" and duration_text(3900) == "1 h 05" and duration_text(7200) == "2 h"
	expect duration_text(59) == "1 min" and duration_text(0) == "0 min" and duration_text(3599) == "1 h" and duration_text(16470) == "4 h 35"

	# A COUNT, not a magnitude: fmt_f would render 3 bests as "3.0".
	fmt_i : F32 -> Str
	fmt_i = |v| match F32.round_to_i64_try(v) {
		Ok(n) => I64.to_str(n)
		Err(_) => "?"
	}

	fmt_f : F32 -> Str
	fmt_f = |v| match F32.round_to_i64_try(v * 10.0) {
		Ok(t) => fmt1(t)
		Err(_) => "?"
	}

	# a fitness, fatigue or form value held at its tenth, read the way the
	# engine prints it (core Load.reading)
	reading : F32 -> Str
	reading = |v| Load.reading(F32.to_f64(v))

	# a day's load, read the way the engine's load table prints it: a
	# whole number, or, under one point, unscored on a day that held a
	# session (`held`) and rest on a day that held none (core
	# Load.day_load_text)
	load_text : F32, Bool -> Str
	load_text = |v, had| Load.day_load_text(F32.to_f64(v), had)

	expect reading(54.1) == "54.1" and reading(-3.9) == "-3.9" and reading(-5.0) == "-5.0" and load_text(48.2, Bool.False) == "48" and load_text(209.8, Bool.True) == "210" and load_text(0.0, Bool.False) == "rest" and load_text(0.0, Bool.True) == "unscored"

	Loaded : { data : List(Point), days : List(Str), last : { c : I64, a : I64, t : I64 }, err : Str }

	# the tables the database holds
	table_names! : Sqlite.Database => Try(List(Str), [Unreadable])
	table_names! = |db|
		match db.query!("SELECT CAST(name AS TEXT) AS name FROM sqlite_master WHERE type = 'table'", []) {
			Ok(rows) => Ok(List.keep_oks(rows, |r| r.str("name")))
			Err(_) => Err(Unreadable)
		}

	# a database no `stride` command has written: the window opened it before
	# the first setup, so it holds no series and nothing has failed. The engine
	# creates every table at once, daily_load among them; the window's own bus
	# tables say nothing about it
	unwritten : List(Str) -> Bool
	unwritten = |tables| !(List.contains(tables, "daily_load"))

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
						{ day: d, name: ascii_safe(nm), ago: ag, err: "" }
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
								Ok(ah) => { day: d, name: ascii_safe(nm), ahead: ah, err: "" }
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

	# The ladder a curve key reads. A family head reads the power ladder by
	# family, in watts; a pace key reads the speed ladder by exact sport
	# type, in millimetres per second, so both curves travel through the
	# same integer rungs. The view and column names are this module's own
	# literals, so splicing them is safe; the key itself is always bound.
	Ladder : { view : Str, rungs : Str, val : Str, keycol : Str, key : Str }

	ladder_of : Str -> Ladder
	ladder_of = |curve|
		match Bus.curve_key(curve) {
			Pace(sp) => { view: "activity_pace_ladder", rungs: "pace_ladder_rungs", val: "speed * 1000.0", keycol: "sport_type", key: sp }
			Power(fam) => { view: "activity_power_ladder", rungs: "power_ladder_rungs", val: "watts", keycol: "sport_family", key: fam }
		}

	expect ladder_of("pace:Run").view == "activity_pace_ladder" and ladder_of("pace:Run").key == "Run" and ladder_of("pace:Run").keycol == "sport_type"
	expect ladder_of("Rowing").view == "activity_power_ladder" and ladder_of("Rowing").keycol == "sport_family"

	# The curve: the window's best per rung off the key's ladder view, and
	# the same over the window before it, [2N days ago, N days ago), which
	# each row's change is measured from. CAST(ROUND(..)) because a bare CAST
	# truncates and would print the whole row a unit low. A rung with no
	# effort in a window emits no row there, which the view reads as no
	# best. today_mod is the athlete's today as a sqlite modifier
	# (today_mod!), which the windows' days count back from.
	load_curve! : Sqlite.Database, I64, Str, Str => List(CurvePt)
	load_curve! = |db, days, today_mod, curve| {
		lad = ladder_of(curve)
		q = "SELECT secs AS d, CAST(ROUND(MAX(${lad.val})) AS INTEGER) AS p FROM ${lad.view} WHERE ${lad.keycol} = :fam AND start_local >= date('now', '${today_mod}', '-' || :d || ' days') GROUP BY secs ORDER BY secs"
		curve_rows(db.query!(q, [{ name: ":d", value: Integer(days) }, { name: ":fam", value: String(lad.key) }]))
	}

	load_curve_prev! : Sqlite.Database, I64, Str, Str => List(CurvePt)
	load_curve_prev! = |db, days, today_mod, curve| {
		lad = ladder_of(curve)
		q = "SELECT secs AS d, CAST(ROUND(MAX(${lad.val})) AS INTEGER) AS p FROM ${lad.view} WHERE ${lad.keycol} = :fam AND start_local >= date('now', '${today_mod}', '-' || :d2 || ' days') AND start_local < date('now', '${today_mod}', '-' || :d || ' days') GROUP BY secs ORDER BY secs"
		curve_rows(db.query!(q, [{ name: ":d", value: Integer(days) }, { name: ":d2", value: Integer(days * 2) }, { name: ":fam", value: String(lad.key) }]))
	}

	# a curve query's rows as points, the rows it cannot read left out
	curve_rows = |res|
		match res {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						d = r.i64("d") ? |_| BadRow
						p = r.i64("p") ? |_| BadRow
						Ok({ dur_s: d, watts: I64.to_f32(p) })
					},
				)
		}

	# The curves the athlete has data for, most-used first: every family
	# with measured power on record, then every family whose only watts are
	# Strava's estimate (its page says so rather than leaving the athlete's
	# sport out of the chips), then every pace sport with speed on record. A
	# family's or sport's place in its list is its count of ladder rows, so
	# the one trained most leads. Rides are absent from the pace list: a
	# ride's speed follows the terrain, not the effort.
	CurveKeys : { power : List(Str), pace : List(Str) }
	load_curve_keys! : Sqlite.Database => CurveKeys
	load_curve_keys! = |db| {
		read! = |q|
			match db.query!(q, []) {
				Err(_) => []
				Ok(rows) => List.keep_oks(rows, |r| r.str("k"))
			}
		power = read!("SELECT CAST(sport_family AS TEXT) AS k FROM activity_power_ladder WHERE sport_family IS NOT NULL GROUP BY sport_family ORDER BY COUNT(*) DESC, sport_family")
		pace = List.keep_if(read!("SELECT CAST(sport_type AS TEXT) AS k FROM activity_pace_ladder WHERE sport_type IS NOT NULL GROUP BY sport_type ORDER BY COUNT(*) DESC, sport_type"), |s| List.contains(Bus.pace_sport_types, s))
		estimated = List.keep_if(load_estimated_power!(db), |f| !(List.contains(power, f)))
		{ power: List.concat(power, estimated), pace: List.map(pace, Bus.pace_key) }
	}

	# The power families whose sessions carry watts only Strava estimated:
	# the curve's empty note names that state, in the words `doctor` and
	# `power-curve` use, instead of saying the family has no power at all.
	load_estimated_power! : Sqlite.Database => List(Str)
	load_estimated_power! = |db|
		match db.query!("SELECT CAST(COALESCE(sport_family, sport_type) AS TEXT) AS k FROM activities WHERE COALESCE(avg_watts, weighted_avg_watts, 0) > 0 AND NOT (${Sports.measured_watts_sql("device_watts")}) AND COALESCE(sport_family, sport_type) IS NOT NULL GROUP BY k", []) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, |r| r.str("k"))
		}

	# the family the athlete trained most in the last 90 days, by moving
	# time, among every activity; '' when there is none
	load_top_family! : Sqlite.Database, Str => Str
	load_top_family! = |db, today_mod|
		match db.query!("SELECT CAST(COALESCE(sport_family, sport_type, '') AS TEXT) AS f FROM activities WHERE start_local >= date('now', '${today_mod}', '-90 days') GROUP BY COALESCE(sport_family, sport_type) ORDER BY SUM(COALESCE(moving_time, 0)) DESC LIMIT 1", []) {
			Err(_) => ""
			Ok(rows) => match List.first(rows) {
				Ok(r) => r.str("f") ?? ""
				Err(_) => ""
			}
		}

	# the curve the window opens on: the most-trained family's power curve
	# when it has one, else its most-used pace sport, else the first curve
	# on record of either kind, else the ride power curve (which draws its
	# own empty note)
	default_curve : CurveKeys, Str -> Str
	default_curve = |keys, top|
		if (List.contains(keys.power, top)) top
		else match List.first(List.keep_if(keys.pace, |k| Sports.canonical(Str.drop_prefix(k, Bus.pace_prefix)) == top)) {
			Ok(k) => k
			Err(_) => match List.first(keys.power) {
				Ok(k) => k
				Err(_) => (List.first(keys.pace)).ok_or("Ride")
			}
		}

	expect default_curve({ power: ["Ride", "Rowing"], pace: ["pace:Rowing", "pace:Run"] }, "Rowing") == "Rowing"
	expect default_curve({ power: ["Ride"], pace: ["pace:TrailRun", "pace:Run"] }, "Run") == "pace:TrailRun"
	expect default_curve({ power: [], pace: ["pace:Swim"] }, "WeightTraining") == "pace:Swim"
	expect default_curve({ power: ["Ride"], pace: [] }, "Swim") == "Ride"
	expect default_curve({ power: [], pace: [] }, "") == "Ride"

	# The most recent activity that HAS detected work blocks — the only kind this
	# view can say anything about. Its id anchors both loaders below.
	# one line per day: what was actually done, for tooltips and the table.
	# Joined against the series by DAY STRING, so a day with no activity is
	# simply absent and reads as rest.
	load_day_notes! : Sqlite.Database => List({ day : Str, note : Str })
	load_day_notes! = |db|
		match db.query!("SELECT CAST(substr(start_local, 1, 10) AS TEXT) AS day, CAST(group_concat(name, ' + ') AS TEXT) AS note FROM activities WHERE start_local >= (SELECT date(today, '-400 days') FROM series_clock) GROUP BY day", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						dy = r.str("day") ? |_| "bad day"
						nt = r.str("note") ? |_| "bad note"
						Ok({ day: dy, note: ascii_safe(nt) })
					},
				)
		}

	# ── the coach-window bus (ADR 0015: pixels for the human, state for the
	# coach, the database as the bus). The window owns these two tables:
	# directives flow coach → window and are consumed on read; focus flows
	# window → coach as a single upserted row. Either side creates the tables,
	# so writes can precede the window's first launch.
	ensure_bus! : Sqlite.Database => {}
	ensure_bus! = |db| {
		# every-second callers take this read-only fast path; the DDL runs only
		# while the objects are actually missing — IF NOT EXISTS still contends
		# for the schema write lock, a plain sqlite_master read never does. The
		# sentinel and its target are core.Bus's, beside the statement list
		# they prove ran.
		present = match db.query!(Bus.sentinel_sql, []) {
			Err(_) => 0
			Ok(rows) => match List.first(rows) {
				Err(_) => 0
				Ok(r) => match r.i64("c") {
					Ok(c) => c
					Err(_) => 0
				}
			}
		}
		if (present == Bus.sentinel_present) {} else ensure_bus_ddl!(db)
	}

	# the migration is core.Bus's statement list, executed in order; an ALTER
	# on a column that already exists fails and the _ discards that, by design
	ensure_bus_ddl! : Sqlite.Database => {}
	ensure_bus_ddl! = |db|
		List.for_each!(
			Bus.ddl,
			|q| {
				_ = db.execute!(q, [])
			},
		)

	# ── writes that must land whole ─────────────────────────────────────────
	# Each statement a task sends parks the task until the frame loop
	# resumes it, so a transaction spread over several statements holds
	# SQLite's write lock across as many frames. The system slows the frame
	# loop of a window it is not showing (hidden, covered, asleep), and while
	# the lock is held every other writer, the engine's commands among them,
	# fails at its busy wait. So the window runs every transaction here, as
	# one script and one host job: its values are staged first in temp
	# tables, which belong to the connection alone and take no lock on the
	# database, and the script moves them in between BEGIN IMMEDIATE and
	# COMMIT. A script that stops part-way leaves its transaction open, so it
	# is rolled back before the failure returns; a ROLLBACK that cannot run
	# closes the connection, which rolls the transaction back, so a caller
	# hands this a connection of its own that it does not use afterwards.
	atomically! : Sqlite.Database, Str => Try({}, [WriteFailed(Str)])
	atomically! = |db, script|
		match db.execute_script!("BEGIN IMMEDIATE; ${script} COMMIT;") {
			Ok(_) => Ok({})
			Err(e) => {
				if !(rollback_ended(db.execute!("ROLLBACK", []))) {
					_ = db.close!()
				}
				Err(WriteFailed(script_why(e)))
			}
		}

	# whether a ROLLBACK left the connection outside a transaction: it ran,
	# or SQLite answered that none was open, which is the answer when the
	# script stopped at its BEGIN
	rollback_ended : Try(Sqlite.Outcome, Sqlite.ExecuteError) -> Bool
	rollback_ended = |r|
		match r {
			Ok(_) => Bool.True
			Err(SqliteError(_, msg)) => Str.contains(msg, "no transaction is active")
			Err(_) => Bool.False
		}

	# a ROLLBACK that ran or had nothing to end leaves the connection open;
	# one the platform refused, interrupted or locked out leaves it inside
	# the transaction, which only closing ends
	expect rollback_ended(Ok({ changes: 0, last_insert_rowid: 0 })) and rollback_ended(Err(SqliteError(Error, "cannot rollback - no transaction is active")))
	expect !(rollback_ended(Err(WorkerPoolFull))) and !(rollback_ended(Err(SqliteError(Interrupt, "interrupted")))) and !(rollback_ended(Err(SqliteError(Busy, "database is locked"))))

	# a failed script in the words write_why gives a failed statement
	script_why : Sqlite.StatusError -> Str
	script_why = |err|
		match err {
			SqliteError(code, msg) => write_why(SqliteError(code, msg))
			PermissionDenied => write_why(PermissionDenied)
			WorkerPoolFull => write_why(WorkerPoolFull)
		}

	# temp tables made empty for staging: a script of the window's own DDL
	staged! : Sqlite.Database, Str => Try({}, [WriteFailed(Str)])
	staged! = |db, ddl|
		match db.execute_script!(ddl) {
			Ok(_) => Ok({})
			Err(e) => Err(WriteFailed(script_why(e)))
		}

	# rows into a staging table in one statement, every value bound: row i's
	# value j is bound to :r<i>c<j>
	stage_rows! : Sqlite.Database, Str, List(List(Sqlite.Value)) => Try({}, [WriteFailed(Str)])
	stage_rows! = |db, target, rows|
		if (List.is_empty(rows)) Ok({})
		else {
			ins = staged_insert(target, rows)
			step!(db, ins.sql, ins.binds)
		}

	staged_insert : Str, List(List(Sqlite.Value)) -> { sql : Str, binds : List(Sqlite.Binding) }
	staged_insert = |target, rows| {
		mark = |i, j| ":r${U64.to_str(i)}c${U64.to_str(j)}"
		marks = Str.join_with(List.map_with_index(rows, |row, i| "(${Str.join_with(List.map_with_index(row, |_, j| mark(i, j)), ", ")})"), ", ")
		binds = List.join(List.map_with_index(rows, |row, i| List.map_with_index(row, |v, j| { name: mark(i, j), value: v })))
		{ sql: "INSERT INTO ${target} VALUES ${marks}", binds }
	}

	# two rows of two values: one placeholder per value, named for its row
	# and column, in row order
	expect {
		ins = staged_insert("temp.t (k, v)", [[String("a"), Integer(1)], [String("b"), Integer(2)]])
		ins.sql == "INSERT INTO temp.t (k, v) VALUES (:r0c0, :r0c1), (:r1c0, :r1c1)"
			and List.map(ins.binds, |b| b.name) == [":r0c0", ":r0c1", ":r1c0", ":r1c1"]
	}

	# the window's half of capability discovery: what an agent may put
	# on the bus is a fact about THIS binary, so this binary states it. The
	# three tables are rewritten wholesale on every model load - they always
	# describe the build that last ran - and the CLI serves them read-only,
	# treating their absence as "the window never ran against this database".
	# coach_panel says whether the coach panel's flag read on at that load:
	# on, the window lays the coach beside the views on Ctrl+` and on a
	# directive naming the panel's number. The rewrite is one transaction, so
	# a reader sees the last build's tables or this one's, never a mix.
	publish_caps! : Sqlite.Database, List({ id : I64, name : Str }), List({ name : Str, kind : Str, accepts : Str }), Bool => Try({}, [WriteFailed(Str)])
	publish_caps! = |db, views, fields, coach| {
		staged!(db, "DROP TABLE IF EXISTS temp.viz_caps_stage; DROP TABLE IF EXISTS temp.viz_views_stage; DROP TABLE IF EXISTS temp.viz_fields_stage; CREATE TEMP TABLE viz_caps_stage (key TEXT, value TEXT); CREATE TEMP TABLE viz_views_stage (id INTEGER, name TEXT); CREATE TEMP TABLE viz_fields_stage (field TEXT, kind TEXT, accepts TEXT);")?
		stage_rows!(db, "temp.viz_caps_stage (key, value)", [[String("protocol"), String("1")], [String("staleness_seconds"), String(I64.to_str(stale_secs))], [String("focus_staleness_seconds"), String(I64.to_str(focus_stale_secs))], [String("coach_panel"), String(if (coach) "on" else "off")]])?
		stage_rows!(db, "temp.viz_views_stage (id, name)", List.map(views, |v| [Integer(v.id), String(v.name)]))?
		stage_rows!(db, "temp.viz_fields_stage (field, kind, accepts)", List.map(fields, |f| [String(f.name), String(f.kind), String(f.accepts)]))?
		atomically!(db, "CREATE TABLE IF NOT EXISTS viz_capabilities (key TEXT PRIMARY KEY, value TEXT NOT NULL); CREATE TABLE IF NOT EXISTS viz_views (id INTEGER PRIMARY KEY, name TEXT NOT NULL); CREATE TABLE IF NOT EXISTS viz_fields (field TEXT PRIMARY KEY, kind TEXT NOT NULL, accepts TEXT NOT NULL); DELETE FROM viz_capabilities; DELETE FROM viz_views; DELETE FROM viz_fields; INSERT INTO viz_capabilities (key, value) SELECT key, value FROM temp.viz_caps_stage; INSERT INTO viz_capabilities (key, value) VALUES ('published_at', datetime('now')); INSERT INTO viz_views (id, name) SELECT id, name FROM temp.viz_views_stage; INSERT INTO viz_fields (field, kind, accepts) SELECT field, kind, accepts FROM temp.viz_fields_stage;")
	}

	# the bus's constants are core.Bus's, stated once for both binaries: the
	# window enforces and publishes them, the CLI's headless tick enforces the
	# same, so the published contract cannot drift from either enforcement
	stale_secs : I64
	stale_secs = Bus.stale_secs

	focus_stale_secs : I64
	focus_stale_secs = Bus.focus_stale_secs

	focus_beat_secs : I64
	focus_beat_secs = Bus.focus_beat_secs

	# -1 in an id field and "" in a day field mean "not set" (SQL NULL). An id
	# names one session exactly; a day names whichever session on that day
	# sorts first, and when both are given the id is the one that counts.
	Directive : { id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str }

	# the newest fresh unconsumed directive. Rows past the freshness window are
	# consumed as read (marked stale), and rows older than the winner are
	# consumed as superseded — but the WINNING row is left PENDING here, and
	# the frame that applies it writes its terminal outcome through
	# mark_directive!. So a window that crashes between reading a directive and
	# applying it leaves that directive retryable within the freshness window,
	# not dropped. -1/"" mean "field not set" (SQL NULL): the coach steers only
	# what it names.
	poll_directive! : Sqlite.Database => [Some(Directive), None]
	poll_directive! = |db| {
		ensure_bus!(db)
		# a read gates the writes below: a zero-row UPDATE still takes the
		# write lock, and this path runs every second forever
		has_pending = match db.query!(Bus.has_pending_sql, []) {
			Err(_) => Bool.False
			Ok(prows) => match List.first(prows) {
				Err(_) => Bool.False
				Ok(pr) => (
					match pr.i64("e") {
						Ok(e9) => e9
						Err(_) => 0
					}
				) == 1
			}
		}
		if (!has_pending) None
		else {
			# a directive written while no window was open must not seize the one
			# that eventually launches: anything past the freshness window closes
			# as stale, applied by nobody. The SELECT below refuses stale rows
			# independently, so one slipping past this sweep is labeled late but
			# never applied.
			_ = db.execute!(Bus.stale_sweep_sql, [])
			match db.query!(Bus.winner_sql, []) {
				Err(_) => None
				Ok(rows) => match List.first(rows) {
					Err(_) => None
					Ok(r) => {
						id = match r.i64("id") {
							Ok(x) => x
							Err(_) => -1
						}
						v = match r.i64("v") {
							Ok(x) => x
							Err(_) => -1
						}
						rg = match r.i64("rg") {
							Ok(x) => x
							Err(_) => -1
						}
						cd = match r.str("cd") {
							Ok(x) => x
							Err(_) => ""
						}
						td = match r.str("td") {
							Ok(x) => x
							Err(_) => ""
						}
						gd = match r.str("gd") {
							Ok(x) => x
							Err(_) => ""
						}
						ti = match r.i64("ti") {
							Ok(x) => x
							Err(_) => -1
						}
						gi = match r.i64("gi") {
							Ok(x) => x
							Err(_) => -1
						}
						cp = match r.str("cp") {
							Ok(x) => x
							Err(_) => ""
						}
						fm = match r.str("fm") {
							Ok(x) => x
							Err(_) => ""
						}
						sh = match r.i64("sh") {
							Ok(x) => x
							Err(_) => -1
						}
						ly = match r.str("ly") {
							Ok(x) => x
							Err(_) => ""
						}
						pn = match r.str("pn") {
							Ok(x) => x
							Err(_) => ""
						}
						if (id < 0) None
						else {
							# older unconsumed rows are closed as superseded; the
							# winning row stays PENDING until the frame that applies
							# it reports back - a crash between read and apply
							# leaves it retryable instead of silently lost
							_ = db.execute!(Bus.supersede_sql, [{ name: ":id", value: Integer(id) }])
							Some({ id, view: v, range: rg, cursor_day: cd, trace_day: td, ghost_day: gd, trace_id: ti, ghost_id: gi, capture: cp, family: fm, short: sh, layers: ly, pane: pn })
						}
					}
				}
			}
		}
	}

	# the directive's terminal outcome, written by the frame that applied it.
	# error carries which fields were refused ('' = all honoured); result the
	# file a capture produced ('' when it asked for none, or failed).
	mark_directive! : Sqlite.Database, I64, Str, Str => {}
	mark_directive! = |db, id, refused, result| {
		st = Bus.mark_status(refused)
		_ = db.execute!(Bus.mark_sql, [{ name: ":st", value: String(st) }, { name: ":e", value: String(refused) }, { name: ":r", value: String(result) }, { name: ":id", value: Integer(id) }])
	}

	# the window's answer: what the human is looking at, one row, upserted
	Focus : { view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, detail_day : Str, sport : Str, family : Str, curve_family : Str, curve_short : I64, map_id : I64, weather : Str, sync_state : Str, sync_new : I64, layers : Str, pane : Str, week : Str }

	# every placeholder the upsert names, bound from the row
	focus_bindings : Focus -> List({ name : Str, value : Sqlite.Value })
	focus_bindings = |f| [{ name: ":v", value: Integer(f.view) }, { name: ":rg", value: Integer(f.range) }, { name: ":cd", value: String(f.cursor_day) }, { name: ":td", value: String(f.trace_day) }, { name: ":gd", value: String(f.ghost_day) }, { name: ":ti", value: Integer(f.trace_id) }, { name: ":gi", value: Integer(f.ghost_id) }, { name: ":dd", value: String(f.detail_day) }, { name: ":sp", value: String(f.sport) }, { name: ":fm", value: String(f.family) }, { name: ":cf", value: String(f.curve_family) }, { name: ":cs", value: Integer(f.curve_short) }, { name: ":mi", value: Integer(f.map_id) }, { name: ":wx", value: String(f.weather) }, { name: ":ss", value: String(f.sync_state) }, { name: ":sn", value: Integer(f.sync_new) }, { name: ":ly", value: String(f.layers) }, { name: ":pn", value: String(f.pane) }, { name: ":wk", value: String(f.week) }]

	# a failed write in words: SQLite's own message for a refusal it names
	# (a lock reads "database is locked"), printable ASCII, and fixed words
	# for the refusals the platform makes before SQLite runs
	write_why : Sqlite.ExecuteError -> Str
	write_why = |err|
		match err {
			SqliteError(_, msg) => {
				m = Str.trim(ascii_safe(msg))
				if (m == "") "the database refused the write" else m
			}
			PermissionDenied => "no permission to write the database"
			WorkerPoolFull => "too many database jobs at once"
			_ => "the write failed"
		}

	write_focus! : Sqlite.Database, Focus => Try({}, [WriteFailed(Str)])
	write_focus! = |db, f| {
		ensure_bus!(db)
		res = db.execute!(Bus.focus_upsert_sql, focus_bindings(f))
		match res {
			Ok(_) => Ok({})
			Err(e) => Err(WriteFailed(write_why(e)))
		}
	}

	# the failed write's record, in its own table and its own statement,
	# since the write that failed was the focus row's; whether it landed
	record_focus_error! : Sqlite.Database, Str => Bool
	record_focus_error! = |db, why|
		match db.execute!(Bus.focus_error_record_sql, [{ name: ":e", value: String(why) }]) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	# deletes the record; whether the delete ran
	clear_focus_error! : Sqlite.Database => Bool
	clear_focus_error! = |db|
		match db.execute!(Bus.focus_error_clear_sql, []) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	# the window's last word on quitting: no row means "nobody is looking",
	# which a coach can read without judging an age. Only the ESC path can
	# reach this - the OS close button and a crash leave the last row behind,
	# and the focus staleness window is what retires those. The record of a
	# failed write goes first, since with no row a record reads as current.
	clear_focus! : Sqlite.Database => Try({}, [WriteFailed])
	clear_focus! = |db| {
		_ = clear_focus_error!(db)
		match db.execute!(Bus.focus_clear_sql, []) {
			Ok(_) => Ok({})
			Err(_) => Err(WriteFailed)
		}
	}

	# "today" for the calendar questions below (the plan strip's week, the
	# plan rows' today flag): the athlete's civil day, resolved the way the
	# CLI resolves it - config `timezone` (IANA, its offset now asked of the
	# operating system, so DST-correct; zone_offset_now!) first, then
	# `utc_offset_minutes`, then UTC. The machine clock's zone is not
	# consulted, so the window and `stride week` name the same Monday on a
	# laptop set to another zone. The value is a sqlite modifier,
	# "<minutes east of UTC> minutes", applied to 'now'.
	today_mod! : Cmd.Runner, Sqlite.Database => Str
	today_mod! = |runner, db| "${I64.to_str(local_offset_minutes!(runner, db))} minutes"

	local_offset_minutes! : Cmd.Runner, Sqlite.Database => I64
	local_offset_minutes! = |runner, db| {
		# the CLI reads the offset as a plain integer (an optional minus, then
		# digits) and treats anything else as unreadable, which scores as 0
		fixed = match plain_int(config_value!(db, "utc_offset_minutes")) {
			Ok(n) => n
			Err(_) => 0
		}
		tz = config_value!(db, "timezone")
		if (tz == "") fixed
		else match zone_offset_now!(runner, tz) {
			Ok(off) => off
			# an unknown zone falls back to the fixed offset, as the CLI does
			Err(_) => fixed
		}
	}

	# a config value as stored, untrimmed as the CLI reads it, or "" when the
	# key is absent or unreadable; the keys are compile-time constants
	config_value! : Sqlite.Database, Str => Str
	config_value! = |db, key|
		match db.query!("SELECT CAST(value AS TEXT) AS v FROM config WHERE key = '${key}';", []) {
			Ok(rows) => match List.first(rows) {
				Ok(r) => match r.str("v") {
					Ok(v) => v
					Err(_) => ""
				}
				Err(_) => ""
			}
			Err(_) => ""
		}

	# A config value as config_value! reads it, with a failed read told
	# apart from an absent key: Ok("") when no row holds the key, and Err
	# with SQLite's own words when the query or the value could not be read.
	config_read! : Sqlite.Database, Str => Try(Str, Str)
	config_read! = |db, key|
		match db.query!("SELECT CAST(value AS TEXT) AS v FROM config WHERE key = '${key}';", []) {
			Ok(rows) => match List.first(rows) {
				Ok(r) => match r.str("v") {
					Ok(v) => Ok(v)
					Err(_) => Err("its stored value is not text")
				}
				Err(_) => Ok("")
			}
			Err(SqliteError(_, msg)) => Err(if (Str.trim(ascii_safe(msg)) == "") "the database refused the read" else Str.trim(ascii_safe(msg)))
			Err(_) => Err("the database refused the read")
		}

	# the last sync on record, in seconds since 1970: the epoch `stride sync`
	# writes once its activity list is complete, the value `stride plan`
	# reports as data_freshness.last_sync. -1 when no sync has written one,
	# or the value is not a plain non-negative integer
	last_sync! : Sqlite.Database => I64
	last_sync! = |db|
		match plain_int(config_value!(db, "last_sync_epoch")) {
			Ok(n) => if (n >= 0) n else -1
			Err(_) => -1
		}

	# the window's working directory, the base the platform resolves its
	# relative capture directory against; `fallback` when `sh` cannot say
	working_dir! : Cmd.Runner, Str => Str
	working_dir! = |runner, fallback|
		match runner.run_utf8!({ program: "sh", args: ["-c", "pwd -P"] }) {
			Ok(out) => {
				here = Str.trim(out.stdout)
				if (Str.starts_with(here, "/")) here else fallback
			}
			Err(_) => fallback
		}

	# The zone's offset right now, asked of the operating system as the CLI
	# asks it. roc-ray names no operating system, so the window tries the
	# POSIX way first: the system tz db has the DST rules, and `date +%z`
	# under TZ reports the offset in force, the zone name travelling as a
	# positional argument so a hostile string cannot break out of the quoting.
	# When that yields nothing (no `sh`, or no tz db, as on Windows) it asks
	# Windows through core.Zone: a name CLDR does not map runs nothing, so a
	# misspelt zone stays unknown on every system.
	zone_offset_now! : Cmd.Runner, Str => Try(I64, [BadTz])
	zone_offset_now! = |runner, tz| {
		cmd = "if [ -f \"/usr/share/zoneinfo/$1\" ]; then TZ=\"$1\" date +%z; else echo INVALID; fi"
		posix = match runner.run_utf8!({ program: "sh", args: ["-c", cmd, "sh", tz] }) {
			Ok(out) => parse_utc_offset(out.stdout)
			Err(_) => Err(BadTz)
		}
		match posix {
			Ok(off) => Ok(off)
			Err(_) => windows_zone_offset!(runner, tz)
		}
	}

	# only exit 0 with a readable number is an offset; PowerShell's error for
	# an id this Windows lacks stays in the captured stderr
	windows_zone_offset! : Cmd.Runner, Str => Try(I64, [BadTz])
	windows_zone_offset! = |runner, tz| {
		id = Zone.windows_id(tz).map_err(|_| BadTz)?
		match runner.run_utf8!({ program: Zone.powershell, args: Zone.powershell_args, envs: [{ name: Zone.id_variable, value: id }] }) {
			Ok(out) =>
				match out.status {
					Exited(0) => Zone.parse_minutes(out.stdout).map_err(|_| BadTz)
					_ => Err(BadTz)
				}
			Err(_) => Err(BadTz)
		}
	}

	# a plain integer: an optional minus, then digits only, the rule the CLI
	# reads config integers by, so "+330" and " 5" are unreadable on both sides
	plain_int : Str -> Try(I64, [NotAnInt])
	plain_int = |s| {
		bytes = Str.to_utf8(s)
		digits = if (Str.starts_with(s, "-")) List.drop_first(bytes, 1) else bytes
		if (!(List.is_empty(digits)) and List.all(digits, |b| b >= 48 and b <= 57)) (I64.from_str(s).map_err(|_| NotAnInt)) else Err(NotAnInt)
	}

	# "+HHMM" / "-HHMM", what `date +%z` prints, to minutes east of UTC
	parse_utc_offset : Str -> Try(I64, [BadTz])
	parse_utc_offset = |raw|
		match Str.trim(raw).to_utf8() {
			[sign, h1, h2, m1, m2] => {
				digit = |b| if (b >= 48 and b <= 57) Ok(b.to_i64() - 48) else Err(BadTz)
				hh = (digit(h1)? * 10) + digit(h2)?
				mm = (digit(m1)? * 10) + digit(m2)?
				mag = (hh * 60) + mm
				if (sign == 45) Ok(-mag) else if (sign == 43) Ok(mag) else Err(BadTz)
			}
			_ => Err(BadTz)
		}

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
		Ok({ day, wi, typ: sport, detail: unlinked_detail(ascii_safe(name), secs, load), rationale: "", status: "unlinked", reason: "", today: td == 1, past: ps == 1, done_day: "", act_name: ascii_safe(name), act_secs: secs, act_load: load, act_load_known: lk == 1, sub_id: 0, sub_name: "", tgt_reps: 0, tgt_dur_s: 0, tgt_watts: 0.0, tgt_lit: "", tgt_res: "", det_reps: 0, det_dur_s: 0, det_watts: 0.0, day_load_known: Bool.False, day_load: 0.0 })
	}

	# an unlinked activity's line, with what the engine's `week` row
	# writes: the name, its time and, once scored, the load. The time reads
	# in the window's duration form (duration_text). The dash is ASCII,
	# since the brand atlases carry no em dash.
	unlinked_detail : Str, I64, I64 -> Str
	unlinked_detail = |name, secs, load| {
		time = duration_text(secs)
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
		Ok({ day, wi, typ, detail: ascii_safe(detail), rationale: ascii_safe(rationale), status, reason: ascii_safe(reason), today: td == 1, past: ps == 1, done_day, act_name: ascii_safe(act_name), act_secs, act_load, act_load_known: clk == 1, sub_id, sub_name: ascii_safe(sub_name), tgt_reps, tgt_dur_s, tgt_watts, tgt_lit, tgt_res: ascii_safe(tgt_res), det_reps, det_dur_s, det_watts, day_load_known: dlk == 1, day_load })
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

	# A session whose load the engine approximated rather than read whole
	# from what the session recorded (ADR 0003): one filled from the
	# athlete's own median for its sport (load_model `imputed`), or an
	# unrated lift whose heart-rate load is scaled by the athlete's own
	# ratings (`calibrated_hr`, `scaled` true). Its sport type and its day; a
	# view that draws load or fitness counts the ones it holds
	# (Chrome.filled_note).
	Filled : { sport : Str, day : Str, scaled : Bool }

	# every such session, oldest first; a database with none, or one no
	# engine has scored, reads as none
	load_filled! : Sqlite.Database => List(Filled)
	load_filled! = |db|
		match db.query!("SELECT CAST(COALESCE(a.sport_type, '') AS TEXT) AS s, CAST(substr(a.start_local, 1, 10) AS TEXT) AS d, CASE WHEN m.load_model = 'calibrated_hr' THEN 1 ELSE 0 END AS c FROM activity_metrics m JOIN activities a ON a.id = m.activity_id WHERE m.load_model IN ('imputed', 'calibrated_hr') ORDER BY a.start_local", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						s = r.str("s") ? |_| "bad"
						d = r.str("d") ? |_| "bad"
						c = r.i64("c") ? |_| "bad"
						Ok({ sport: s, day: d, scaled: c == 1 })
					},
				)
		}

	# The coach corner's state: no directive has ever been written, the
	# newest one described, or a read of the bus that failed. Only the first
	# draws nothing; a failed read is not an empty table.
	BusNote : [NoDirective, Note(Str), Unreadable]

	# the newest-row read the corner makes, over any row type: a failed query
	# is Unreadable, no row is NoDirective, a row is its description
	bus_note_from : Try(List(r), e), (r -> Str) -> BusNote
	bus_note_from = |res, describe|
		match res {
			Err(_) => Unreadable
			Ok(rows) => match List.first(rows) {
				Err(_) => NoDirective
				Ok(r) => Note(describe(r))
			}
		}

	# one directive told as the corner tells it: when it was written, the
	# view and range it asked for, and the day it put the cursor on. View -1
	# and range -1 are absent fields; a view the window does not draw is
	# named as ignored.
	directive_text : { at : Str, view : I64, range : I64, cursor_day : Str } -> Str
	directive_text = |d| {
		v = d.view
		vn = if (v == 0) "form" else if (v == 1) "power" else if (v == 2) "trace" else if (v == 3) "table" else if (v == 4) "plan" else if (v == 5) "heat" else if (v == 6) "zones" else if (v == 7) "ramp" else if (v == 8) "career" else if (v == 9) "lifts" else if (v == 10) "map" else if (v == 11) "map heat" else if (v == 12) "map play" else if (v == 14) "health" else if (v >= 0) "view ${I64.to_str(v)} (ignored)" else ""
		rgp = if (d.range > 0) "${I64.to_str(d.range)}d" else ""
		joined = Str.join_with(List.keep_if([vn, rgp], |s2| s2 != ""), " / ")
		parts = if (joined == "") "steer" else joined
		if (d.cursor_day != "") "${d.at}  ->  ${parts} @ ${d.cursor_day}" else "${d.at}  ->  ${parts}"
	}

	# the coach corner: the newest directive (consumed or not), timestamped
	load_bus_note! : Sqlite.Database => BusNote
	load_bus_note! = |db| {
		ensure_bus!(db)
		bus_note_from(
			db.query!("SELECT CAST(strftime('%m-%d %H:%M', created_at, 'localtime') AS TEXT) AS at, CAST(COALESCE(view, -1) AS INTEGER) AS v, CAST(COALESCE(range, -1) AS INTEGER) AS rg, CAST(COALESCE(cursor_day, '') AS TEXT) AS cd FROM viz_directives ORDER BY id DESC LIMIT 1", []),
			|r| {
				at = match r.str("at") {
					Ok(x) => x
					Err(_) => ""
				}
				view = match r.i64("v") {
					Ok(x) => x
					Err(_) => -1
				}
				range = match r.i64("rg") {
					Ok(x) => x
					Err(_) => -1
				}
				cursor_day = match r.str("cd") {
					Ok(x) => x
					Err(_) => ""
				}
				directive_text({ at, view, range, cursor_day })
			},
		)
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
	ZoneWeek : { wk : Str, days : I64, z1 : I64, z2 : I64, z3 : I64, z4 : I64, z5 : I64, easy : I64, moderate : I64, hard : I64, sessions : I64, easy_sessions : I64 }
	load_zone_weeks! : Sqlite.Database => List(ZoneWeek)
	load_zone_weeks! = |db|
		match db.query!("WITH mondays(wk) AS (SELECT date(mon, '-77 days') FROM week_bounds UNION ALL SELECT date(wk, '+7 days') FROM mondays WHERE wk < (SELECT mon FROM week_bounds)), agg AS (SELECT date(day, '-6 days', 'weekday 1') AS awk, SUM(z1_s) AS z1, SUM(z2_s) AS z2, SUM(z3_s) AS z3, SUM(z4_s) AS z4, SUM(z5_s) AS z5, SUM(CASE WHEN polarized = 1 THEN easy_s ELSE 0 END) AS easy, SUM(CASE WHEN polarized = 1 THEN moderate_s ELSE 0 END) AS moderate, SUM(CASE WHEN polarized = 1 THEN hard_s ELSE 0 END) AS hard, SUM(CASE WHEN polarized = 1 AND easy_s + moderate_s + hard_s > 0 THEN 1 ELSE 0 END) AS sess, SUM(CASE WHEN polarized = 1 AND easy_s + moderate_s + hard_s > 0 AND hard_session = 0 THEN 1 ELSE 0 END) AS easy_sess FROM activity_intensity WHERE day >= (SELECT date(mon, '-77 days') FROM week_bounds) GROUP BY awk) SELECT CAST(m.wk AS TEXT) AS wk, CAST(MIN(7, MAX(0, julianday((SELECT today FROM series_clock)) - julianday(m.wk) + 1)) AS INTEGER) AS dys, CAST(COALESCE(a.z1, 0) AS INTEGER) AS z1, CAST(COALESCE(a.z2, 0) AS INTEGER) AS z2, CAST(COALESCE(a.z3, 0) AS INTEGER) AS z3, CAST(COALESCE(a.z4, 0) AS INTEGER) AS z4, CAST(COALESCE(a.z5, 0) AS INTEGER) AS z5, CAST(COALESCE(a.easy, 0) AS INTEGER) AS easy, CAST(COALESCE(a.moderate, 0) AS INTEGER) AS moderate, CAST(COALESCE(a.hard, 0) AS INTEGER) AS hard, CAST(COALESCE(a.sess, 0) AS INTEGER) AS sess, CAST(COALESCE(a.easy_sess, 0) AS INTEGER) AS easy_sess FROM mondays m LEFT JOIN agg a ON a.awk = m.wk ORDER BY m.wk ASC", []) {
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
						Ok({ wk, days: dy7, z1, z2, z3, z4, z5, easy: ez, moderate: mo, hard: hd, sessions: se, easy_sessions: es })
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
	# The zones key names beats per minute only when some session was split
	# by them.
	ZoneBasis : { hr : I64, power_pace : I64, avg_only : I64 }
	no_basis : ZoneBasis
	no_basis = { hr: 0, power_pace: 0, avg_only: 0 }

	load_zone_basis! : Sqlite.Database => ZoneBasis
	load_zone_basis! = |db|
		match db.query!("SELECT CAST(COALESCE(SUM(CASE WHEN i.split_by = 'hr' AND i.easy_s + i.moderate_s + i.hard_s > 0 THEN 1 ELSE 0 END), 0) AS INTEGER) AS zh, CAST(COALESCE(SUM(CASE WHEN i.split_by = 'power_pace' AND i.easy_s + i.moderate_s + i.hard_s > 0 THEN 1 ELSE 0 END), 0) AS INTEGER) AS zp, CAST(COALESCE(SUM(CASE WHEN i.split_by = 'none' AND hz.zones_set = 1 AND a.avg_hr IS NOT NULL AND m.avg_hr_stream IS NULL THEN 1 ELSE 0 END), 0) AS INTEGER) AS za FROM activity_intensity i JOIN activities a ON a.id = i.activity_id LEFT JOIN activity_metrics m ON m.activity_id = i.activity_id CROSS JOIN hr_zone_config hz WHERE i.polarized = 1 AND i.day >= (SELECT date(mon, '-77 days') FROM week_bounds)", []) {
			Err(_) => no_basis
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) =>
						match (r.i64("zh"), r.i64("zp"), r.i64("za")) {
							(Ok(h), Ok(p), Ok(av)) => { hr: h, power_pace: p, avg_only: av }
							_ => no_basis
						}
					Err(_) => no_basis
				}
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

	# What ZoneSource.estimate reads beside the global ceilings: each
	# per-sport key's zone, sport and ceiling; the sport types of the
	# polarized sessions the activity_intensity view split by heart rate in
	# the twelve weeks; every tt30 test's threshold heart rate, to the beat;
	# and the configured age, 0 when none is set or it cannot be read. A
	# read that fails names no sport, so it estimates nothing.
	load_zone_estimate! : Sqlite.Database, List(I64) => ZoneSource.Estimate
	load_zone_estimate! = |db, global| {
		overrides = match db.query!("SELECT CAST(substr(CAST(key AS TEXT), 5, 1) AS INTEGER) AS n, CAST(substr(CAST(key AS TEXT), 11) AS TEXT) AS sport, CAST(ROUND(CAST(value AS REAL)) AS INTEGER) AS v FROM config WHERE key GLOB 'hr_z[1-4]_max_?*' AND CAST(key AS TEXT) = lower(CAST(key AS TEXT)) AND CAST(value AS REAL) > 0", []) {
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
		sports = match db.query!("SELECT DISTINCT CAST(a.sport_type AS TEXT) AS s FROM activity_intensity ai JOIN activities a ON a.id = ai.activity_id WHERE ai.day >= (SELECT date(mon, '-77 days') FROM week_bounds) AND ai.split_by = 'hr' AND ai.polarized = 1 AND COALESCE(a.sport_type, '') <> '' ORDER BY s", []) {
			Ok(rows) => List.keep_oks(rows, |r| r.str("s"))
			Err(_) => []
		}
		lthr = match db.query!("SELECT CAST(ROUND(value) AS INTEGER) AS v FROM threshold_tests WHERE kind = 'tt30'", []) {
			Ok(rows) => List.keep_oks(rows, |r| r.i64("v"))
			Err(_) => []
		}
		age = match db.query!("SELECT CAST(value AS TEXT) AS v FROM config WHERE key = 'age'", []) {
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) => I64.from_str(Str.trim(r.str("v") ?? "")) ?? 0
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
	# (core Load.day_load_text), never a measured-looking 0.
	RampWeek : { wk : Str, days : I64, tss : I64, ctl10 : I64, ramp10 : I64, ctl_start : F64, sessions : I64 }

	# The CTL a week started from. The view's ramp is its end-of-week CTL less
	# the previous week's, so the start is the end less the ramp; but a week
	# that begins on or before the first day of history has no previous week,
	# and the view reports its ramp as zero there. The engine walks daily_load
	# from zero, so such a week started at zero.
	week_start_ctl : Bool, F64, F64 -> F64
	week_start_ctl = |before_history, ctl_end, ramp| if (before_history) 0.0 else ctl_end - ramp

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
		match db.query!("SELECT CAST(wk AS TEXT) AS wk, CAST(MIN(7, MAX(0, julianday((SELECT today FROM series_clock)) - julianday(wk) + 1)) AS INTEGER) AS dys, CAST(ROUND(tss) AS INTEGER) AS tss, CAST(ctl_end AS REAL) AS ce, CAST(ramp AS REAL) AS rp, CAST(wk <= COALESCE((SELECT MIN(day) FROM daily_load), '') AS INTEGER) AS pre, (SELECT COUNT(*) FROM activities a WHERE substr(CAST(a.start_local AS TEXT), 1, 10) >= weekly_ramp.wk AND substr(CAST(a.start_local AS TEXT), 1, 10) < date(weekly_ramp.wk, '+7 days')) AS ns FROM weekly_ramp ORDER BY wk ASC", []) {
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
						ns = r.i64("ns") ? |_| "bad"
						Ok({ wk, days: dy, tss: ts, ctl10: Fmt.tenths_of(ce), ramp10: ramp_tenths(pre != 0, ce, rp), ctl_start: week_start_ctl(pre != 0, ce, rp), sessions: ns })
					},
				)
		}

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
	# Strength has its own tab, which reads lifts rather than monthly tonnage,
	# so the career spine leaves the tonnage kind out.
	load_spine_fams! : Sqlite.Database => List(SpineFam)
	load_spine_fams! = |db|
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(kind AS TEXT) AS k, COUNT(*) AS n FROM monthly_threshold WHERE kind <> 'tonnage' GROUP BY fam, kind ORDER BY n DESC, fam", []) {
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

	# One family's fitness on the series' today beside the last day it
	# carried load: `fit` is its CTL walked over its own load alone, the value
	# `stride summary` reports for it, and `last` says whether the range on
	# screen holds a day it trained.
	FamFit : { fam : Str, fit : F64, last : Str }

	# every family that ever carried load, from monthly_family_fitness's row
	# for the month still running, which is that family's value on the
	# series' today, fittest first. A database no engine has migrated to the
	# view answers with an error, read as none.
	load_family_today! : Sqlite.Database => List(FamFit)
	load_family_today! = |db|
		match db.query!("SELECT CAST(f.fam AS TEXT) AS f, CAST(f.fitness AS REAL) AS v, CAST(l.last AS TEXT) AS d FROM monthly_family_fitness f JOIN (SELECT fm.fam AS fam, MAX(substr(CAST(a.start_local AS TEXT), 1, 10)) AS last FROM activity_family_month fm JOIN activities a ON a.id = fm.activity_id JOIN activity_metrics m ON m.activity_id = a.id WHERE m.tss > 0 GROUP BY fm.fam) l ON l.fam = f.fam WHERE f.month = (SELECT substr(today, 1, 7) FROM series_clock) ORDER BY f.fitness DESC, f.fam", []) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						f = r.str("f") ? |_| "bad"
						v = r.f64("v") ? |_| "bad"
						d = r.str("d") ? |_| "bad"
						Ok({ fam: f, fit: v, last: d })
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

	# How many units of a spine value one integer step is, per kind: watts and
	# kilograms are held in tenths, and pace, a speed in metres per second, in
	# thousandths. A swimming threshold sits near 1 m/s, where a tenth of a
	# metre per second is about ten seconds per 100 m: at tenths a swimmer's
	# season would draw as two or three steps and label as values never held.
	spine_scale : Str -> I64
	spine_scale = |kind| if (kind == "pace") 1000 else 10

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
		match db.query!("SELECT CAST(fam AS TEXT) AS f, CAST(kind AS TEXT) AS k, CAST(month AS TEXT) AS m, CAST(value AS REAL) AS v FROM monthly_threshold", []) {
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

	# The unit system every view renders in, by core Units.resolve over the
	# `units_evidence` view: the rule and the rows `stride` reads, so a `units`
	# config that reads as metric or imperial wins, else the stored lifting
	# weights decide when they give real evidence, else it is Metric. On a
	# database no engine has migrated to the view, the same rule reads the
	# config alone, so a set `units` still decides; a failed read of both
	# lands on Metric, the storage unit - the same honest floor every loader
	# here takes, and a display preference must never be the reason a view
	# fails.
	units! : Sqlite.Database => [Metric, Imperial]
	units! = |db|
		match db.query!("SELECT CAST(COALESCE(config, '') AS TEXT) AS c, CAST(COALESCE(w, 0) AS REAL) AS w FROM units_evidence", []) {
			Err(_) => (Units.resolve(config_value!(db, "units"), [])).units
			Ok(rows) => {
				cfg = (List.first(rows)).map_ok(|r| r.str("c") ?? "").ok_or("")
				(Units.resolve(cfg, List.keep_oks(rows, |r| r.f64("w")))).units
			}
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
		place_known = coord_known(config_value!(db, "weather_lat")) and coord_known(config_value!(db, "weather_lon"))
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
							st = { ..base, fetched_known, matches_config, stale, fetched_local: r.str("fl") ?? "", last_error: ascii_safe(r.str("err") ?? ""), days_stored: r.i64("n") ?? 0, first: r.str("first") ?? "", last: r.str("last") ?? "" }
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

	# every record on the key's ladder: the best-ever value per duration
	# rung. The rung list is the ladder's own rungs view - every rung the
	# ladder has, whether or not any session recorded one - and the record
	# per rung joins onto it from the unpivot, so a rung added to the schema
	# reaches the record book with no edit in this file. A rung no session
	# has recorded keeps its row at w 0, which tells the view which rows a
	# curve has and whether a row has ever had a best. The query runs once
	# per load (launch, R and a chip), never per frame.
	PrRung : { secs : I64, w : I64 }
	load_prs! : Sqlite.Database, Str => List(PrRung)
	load_prs! = |db, curve| {
		lad = ladder_of(curve)
		match db.query!("WITH best AS (SELECT rung, MAX(${lad.val}) AS v FROM ${lad.view} WHERE ${lad.keycol} = :fam GROUP BY rung) SELECT CAST(r.secs AS INTEGER) AS secs, CAST(COALESCE(ROUND(b.v), 0) AS INTEGER) AS w FROM ${lad.rungs} r LEFT JOIN best b ON b.rung = r.rung ORDER BY r.secs ASC", [{ name: ":fam", value: String(lad.key) }]) {
			Err(_) => []
			Ok(rows) =>
				List.keep_oks(
					rows,
					|r| {
						sc = r.i64("secs") ? |_| "bad"
						w9 = r.i64("w") ? |_| "bad"
						Ok({ secs: sc, w: w9 })
					},
				)
		}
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

	# a day's note from load_day_notes!, or the honest default
	note_for : List({ day : Str, note : Str }), Str -> Str
	note_for = |notes, dy|
		List.fold(notes, "rest day", |acc, x| if (x.day == dy) x.note else acc)

	# whether the day held a session: load_day_notes! lists every day an
	# activity sits on, scored or not
	held : List({ day : Str, note : Str }), Str -> Bool
	held = |notes, dy| List.any(notes, |x| x.day == dy)

	expect held([{ day: "2026-11-28", note: "Run session 1" }], "2026-11-28") and !(held([{ day: "2026-11-28", note: "Run session 1" }], "2026-11-29"))

	# a session's numbers line in the detail panel: its time, distance, its
	# load, and normalized power when a meter measured it. The load is the
	# session's under whichever model scored it (power or HR TSS, session-RPE
	# for a rated lift), so the line names it load, never TSS.
	stats_line : { secs : I64, dist : Str, load : I64, np : I64 } -> Str
	stats_line = |s| {
		head = "${duration_text(s.secs)}  ${s.dist}  ${num_unit(s.load, "load")}"
		if (s.np > 0) "${head}  ${num_unit(s.np, "W")} normalized" else head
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
		Ok({ title: ascii_safe("${nm} [${sp}]"), stats, extra, zones: [z1, z2, z3, z4, z5] })
	}

	# one day's sessions as the detail panel reads them: the average heart rate
	# is the scored one every CLI session screen shows (the activity_hr view),
	# and the recorded one rides beside it for the note core Fmt.recorded_note
	# writes
	day_detail_q : Str
	day_detail_q = "SELECT CAST(a.name AS TEXT) AS name, CAST(a.sport_type AS TEXT) AS sport, CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS secs, CAST(COALESCE(a.distance, 0) AS REAL) AS dist_m, CAST(ROUND(COALESCE(m.tss, 0)) AS INTEGER) AS tss, CAST(ROUND(COALESCE(m.normalized_power, 0)) AS INTEGER) AS np, CAST(ROUND(COALESCE(m.intensity_factor, 0) * 100) AS INTEGER) AS if100, CAST(ROUND(COALESCE(ah.avg_hr_scored, 0)) AS INTEGER) AS hr, CAST(ROUND(COALESCE(a.avg_hr, 0)) AS INTEGER) AS hr_rec, CASE WHEN a.avg_hr IS NULL THEN 0 ELSE 1 END AS hr_known, CAST(ROUND(COALESCE(r.rpe, 0), 1) AS TEXT) AS rpe, CAST(COALESCE(m.z1_s, 0) AS INTEGER) AS z1, CAST(COALESCE(m.z2_s, 0) AS INTEGER) AS z2, CAST(COALESCE(m.z3_s, 0) AS INTEGER) AS z3, CAST(COALESCE(m.z4_s, 0) AS INTEGER) AS z4, CAST(COALESCE(m.z5_s, 0) AS INTEGER) AS z5 FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id LEFT JOIN activity_hr ah ON ah.activity_id = a.id LEFT JOIN ratings r ON r.activity_id = a.id WHERE a.start_local >= :d AND a.start_local < date(:d, '+1 day') ORDER BY a.start_local"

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
				if (List.is_empty(rows)) [{ title: "rest day - no activities", stats: "", extra: "", zones: [] }]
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

	# How many sessions the picker offers. The bound is about how far back a
	# comparison can reach: a season's worth of sessions is what makes "the
	# same workout in the spring" a question the window can answer at all.
	# Every one is downsampled in the boot task, three queries per session,
	# so the bound is also that task's cost — linear in the count.
	trace_menu_limit : I64
	trace_menu_limit = 120

	# The sessions the picker offers, newest first. The gate is "carries a
	# stream this window can plot", NOT "has detected work blocks": the
	# detector finds no structure in a large share of real sessions, and a
	# ride held at one effort is still a ride worth looking at. Gating on
	# blocks would also hide any sport whose sessions rarely trip the detector.
	#
	# `chan` is decided per ROW by which stream that session actually carries,
	# preferring power, rather than guessed from the sport. Sports do not
	# divide cleanly: strength work carries heart rate and never watts, but a
	# run may carry either, and picking by sport draws an empty plot for
	# whichever sessions the guess gets wrong. `sport` still rides along, for
	# the picker's filter rather than for the channel.
	# A pace-family session carrying a distance stream plots PACE - what a
	# runner actually reads - even when it also carries heart rate; power
	# still outranks everything (a meter is the most direct measurement on
	# the chart). The family gate keeps rides off the pace channel: a ride's
	# distance stream is real but nobody reads a ride in min/km.
	# the families whose trace is pace when no power stream exists: every
	# family a pace target can be written for (Sports.pace_target_families),
	# as an SQL list, so adding a pace family there adds its trace here
	pace_trace_fams_sql : Str
	pace_trace_fams_sql = Str.join_with(List.map(Sports.pace_target_families, |f| "'${f}'"), ",")

	expect pace_trace_fams_sql == "'Run','Walk','Swim','Rowing'"

	trace_menu_from : Str
	trace_menu_from = "SELECT a.id AS id, CAST(substr(a.start_local, 1, 10) AS TEXT) AS day, CAST(COALESCE(a.name,'') AS TEXT) AS name, CAST(COALESCE(a.sport_family,'') AS TEXT) AS sport, CASE WHEN json_extract(st.raw_json,'$.watts.data') IS NOT NULL THEN '$.watts.data' WHEN a.sport_family IN (${pace_trace_fams_sql}) AND json_extract(st.raw_json,'$.distance.data') IS NOT NULL AND json_extract(st.raw_json,'$.time.data') IS NOT NULL THEN 'pace' ELSE '$.heartrate.data' END AS chan FROM activities a JOIN streams st ON st.activity_id = a.id WHERE json_extract(st.raw_json,'$.watts.data') IS NOT NULL OR json_extract(st.raw_json,'$.heartrate.data') IS NOT NULL OR (a.sport_family IN (${pace_trace_fams_sql}) AND json_extract(st.raw_json,'$.distance.data') IS NOT NULL AND json_extract(st.raw_json,'$.time.data') IS NOT NULL)"

	trace_menu_q : Str
	trace_menu_q = "${trace_menu_from} ORDER BY a.start_local DESC LIMIT :lim"

	# one session's picker row, by the menu's own rule, whatever its age
	trace_one_q : Str
	trace_one_q = "SELECT id, day, name, sport, chan FROM (${trace_menu_from}) WHERE id = :id"

	# The cap runs AFTER the ascii_safe gate, because the gate can grow what
	# it maps (an arrow becomes "->"): capping first would let a gated name
	# outgrow the bound the cap exists to hold. A capped name is MARKED -
	# Strava names are unbounded free text, the header draws the name
	# right-aligned on the same line as the subtitle, so an uncapped name
	# overruns it at narrow widths, and a bare cut reads as a complete name
	# that is wrong. ".." rather than an ellipsis glyph because the brand
	# atlases carry ASCII. The count is BYTES, taking 48 so the bound
	# survives the worst input: a cut landing mid-sequence becomes a 3-byte
	# replacement character, and 48 + 3 + 2 marker bytes still sits inside
	# the 52-byte budget. A glyph a byte count over-counts is cut harder
	# than its display width requires - the bound holds for every input,
	# which is the property the layout needs.
	cap_name : Str -> Str
	cap_name = |s|
		if (Str.count_utf8_bytes(s) > 52) (Str.concat(Str.from_utf8_lossy(List.take_first(Str.to_utf8(s), 48)), "..")) else s

	expect {
		cap_name("short") == "short"
			# 52 exactly passes untouched: the cap marks only what it shortens
			and cap_name(Str.repeat("a", 52)) == Str.repeat("a", 52)
			and cap_name(Str.repeat("a", 53)) == Str.concat(Str.repeat("a", 48), "..")
			# the marker fits INSIDE the bound rather than pushing past it
			and Str.count_utf8_bytes(cap_name(Str.repeat("a", 200))) == 50
			# and the bound holds when the cut lands mid-sequence: the partial
			# character becomes a 3-byte replacement, not an overrun
			and Str.count_utf8_bytes(cap_name(Str.concat("a", Str.repeat("é", 26)))) <= 52
	}

	watts_chan : Str
	watts_chan = "$.watts.data"

	hr_chan : Str
	hr_chan = "$.heartrate.data"

	# NOT a json path: the pace channel reads two arrays (time + distance)
	# and differences them, so the loader branches on this sentinel instead
	# of binding it into json_extract.
	pace_chan : Str
	pace_chan = "pace"

	# The y axis names what the chosen channel counts, so the label cannot
	# disagree with the samples underneath it. Pace speaks the sport's own
	# unit - per 100 m for a swim, per 500 m on the erg, the athlete's
	# kilometre or mile on foot - and the samples stay SI m/s, only the label
	# converts.
	trace_unit : Str, [Metric, Imperial], Str -> Str
	trace_unit = |chan, units, sport|
		if (chan == hr_chan) ("bpm")
		else if (chan == pace_chan) (if (fixed_pace_fam(sport)) (Str.concat("min", Sports.pace_unit(Sports.canonical(sport)).label)) else Units.pace_unit(units))
		else "W"

	# a family paced over a fixed distance in every unit culture (Sports
	# pace_label_for): the swim's 100 m and the erg's 500 m
	fixed_pace_fam : Str -> Bool
	fixed_pace_fam = |sport| {
		fam = Sports.canonical(sport)
		fam == "Swim" or fam == "Rowing"
	}

	swim_pace_unit : Str
	swim_pace_unit = Str.concat("min", Sports.pace_unit("Swim").label)

	# a split is one pace unit's distance: 100 m for a swim, 500 m on the
	# erg, the athlete's kilometre or mile on foot
	split_len_for : [Metric, Imperial], Str -> F64
	split_len_for = |units, sport|
		if (fixed_pace_fam(sport)) (I64.to_f64(Sports.pace_unit(Sports.canonical(sport)).dist_m)) else Units.split_len(units)

	expect split_len_for(Imperial, "Swim") == 100.0 and split_len_for(Metric, "VirtualRow") == 500.0 and split_len_for(Imperial, "TrailRun") == 1609.344

	expect trace_unit(watts_chan, Metric, "Ride") == "W"
	expect trace_unit(hr_chan, Imperial, "Run") == "bpm"
	expect trace_unit(pace_chan, Metric, "Run") == Units.pace_unit(Metric)
	expect trace_unit(pace_chan, Imperial, "TrailRun") == Units.pace_unit(Imperial)
	expect trace_unit(pace_chan, Imperial, "OpenWaterSwim") == "min/100m" and trace_unit(pace_chan, Metric, "Swim") == swim_pace_unit
	expect trace_unit(pace_chan, Imperial, "Rowing") == "min/500m"

	# the channel said as a word - for prose (the subtitle, a ghost refusal)
	# where a unit string would beg the units question prose does not have
	chan_name : Str -> Str
	chan_name = |chan|
		if (chan == hr_chan) ("heart rate") else if (chan == pace_chan) ("pace") else "power"

	expect chan_name(watts_chan) == "power"
	expect chan_name(hr_chan) == "heart rate"
	expect chan_name(pace_chan) == "pace"

	load_trace_ids! : Sqlite.Database => List({ id : I64, day : Str, name : Str, sport : Str, chan : Str })
	load_trace_ids! = |db|
		match db.query!(trace_menu_q, [{ name: ":lim", value: Integer(trace_menu_limit) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, trace_row)
		}

	trace_row : Sqlite.Row -> Try({ id : I64, day : Str, name : Str, sport : Str, chan : Str }, Str)
	trace_row = |r| {
		i = r.i64("id") ? |_| "bad id"
		d = r.str("day") ? |_| "bad day"
		nm = r.str("name") ? |_| "bad name"
		sp = r.str("sport") ? |_| "bad sport"
		ch = r.str("chan") ? |_| "bad chan"
		# names pass the ascii_safe gate - the brand atlases carry
		# ASCII, and an unmapped glyph draws as '?'. Gate first,
		# THEN cap: the gate can grow what it maps
		Ok({ id: i, day: d, name: cap_name(ascii_safe(nm)), sport: sp, chan: ch })
	}

	# the picker row of one session, for a session the map opens that the
	# picker does not hold; NoTrace when its stream carries nothing the trace
	# can plot, or the read fails
	load_trace_one! : Sqlite.Database, I64 => Try({ id : I64, day : Str, name : Str, sport : Str, chan : Str }, [NoTrace])
	load_trace_one! = |db, id|
		match db.query!(trace_one_q, [{ name: ":id", value: Integer(id) }]) {
			Ok(rows) =>
				match List.first(List.keep_oks(rows, trace_row)) {
					Ok(row) => Ok(row)
					Err(_) => Err(NoTrace)
				}
			Err(_) => Err(NoTrace)
		}

	# One session's trace, DOWNSAMPLED in SQL to ~800 points. A 45-minute ride
	# carries ~2700 samples against ~830 pixels of plot, so drawing them all costs
	# three line segments per pixel and shows nothing more. json_each reads the
	# stored stream directly — SQLite has JSON1, and this platform has no JSON
	# decoder. `chan` is one of watts_chan / hr_chan, picked per picker row by
	# trace_menu_q's CASE, and BOUND rather than spliced — json_extract takes
	# its path as an ordinary expression.
	#
	# The sample count is read first, by its own query, and the keep-every-kth
	# step is bound into the second. A single statement that derives the count
	# from the same json_each it filters (a CTE read twice, or a correlated
	# MAX) lets the bundled SQLite re-run json_extract over the whole stream
	# document once per sample, which is quadratic in the session's length:
	# a 4-hour ride then holds the boot task for minutes. Two statements keep
	# both reads linear.
	load_trace! : Sqlite.Database, I64, Str => List(F32)
	load_trace! = |db, aid, chan| {
		if chan == pace_chan {
			load_trace_pace!(db, aid)
		} else {
			count = match db.query!("SELECT COALESCE(json_array_length(raw_json, :chan), 0) AS c FROM streams WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }, { name: ":chan", value: String(chan) }]) {
				Ok(rows) =>
					match List.first(rows) {
						Ok(r) => r.i64("c") ?? 0
						Err(_) => 0
					}
				Err(_) => 0
			}
			q = "SELECT CAST(j.value AS INTEGER) AS v FROM streams, json_each(json_extract(streams.raw_json, :chan)) AS j WHERE streams.activity_id = :aid AND j.key % :k = 0 ORDER BY j.key"
			match db.query!(q, [{ name: ":aid", value: Integer(aid) }, { name: ":chan", value: String(chan) }, { name: ":k", value: Integer(trace_step(count)) }]) {
				Err(_) => []
				Ok(rows) => List.keep_oks(
					rows,
					|r| {
						v = r.i64("v") ? |_| "bad v"
						Ok(I64.to_f32(v))
					},
				)
			}
		}
	}

	# keep every kth sample so a trace draws about trace_points of them; a
	# stream at or under that length keeps every sample
	trace_points : I64
	trace_points = 800

	trace_step : I64 -> I64
	trace_step = |count| if (count <= trace_points) 1 else count // trace_points
	# The pace channel's samples: (time, distance) pairs read together,
	# differenced to per-second SPEED by the same core.Series discipline the
	# engine scores with (gaps over max_fill_gap are pauses and emit
	# nothing), then drawn as pace_line says. One json_each per query,
	# zipped in Roc - the single-table shape load_trace! runs, so the pace
	# channel puts no query shape of its own through the platform.
	# Positional zip is correct because both arrays come from the same
	# stream document: Strava emits them index-aligned, and a length
	# mismatch truncates to the shorter side.
	load_stream_arr! : Sqlite.Database, I64, Str => List(F64)
	load_stream_arr! = |db, aid, path| {
		q = "SELECT CAST(json_each.value AS REAL) AS v FROM streams, json_each(json_extract(streams.raw_json, :p)) WHERE streams.activity_id = :aid ORDER BY json_each.key"
		match db.query!(q, [{ name: ":aid", value: Integer(aid) }, { name: ":p", value: String(path) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					v = r.f64("v") ? |_| "bad v"
					Ok(v)
				},
			)
		}
	}

	# the (elapsed_second, cumulative_metres) pairs both pace consumers read
	load_dist_pairs! : Sqlite.Database, I64 => List({ t : I64, v : F64 })
	load_dist_pairs! = |db, aid| {
		times = load_stream_arr!(db, aid, "$.time.data")
		dists = load_stream_arr!(db, aid, "$.distance.data")
		List.map2(times, dists, |tt, dv| { t: (tt).round_to_i64_try().ok_or(0), v: dv })
	}

	# A swim whose laps mark a rest is drawn from its laps: every second of an
	# interval at that lap's pace and every rest a gap, the intervals and
	# rests as Strava marks them, one second each rather than a window's mean,
	# since a lap's pace is already its mean. Any other session is drawn from
	# its stream.
	load_trace_pace! : Sqlite.Database, I64 => List(F32)
	load_trace_pace! = |db, aid| {
		if draws_laps((load_stored!(db, aid)).rests) {
			pace_line(Laps.speed_1s(load_laps!(db, aid)), 1, 800)
		} else {
			pairs = load_dist_pairs!(db, aid)
			pace_line(Series.speed_1s(pairs), pace_window(pairs), 800)
		}
	}

	# a swim's laps as the engine's lap_rows view reads them, in Strava's
	# order; none when the view is absent or the swim has none stored
	load_laps! : Sqlite.Database, I64 => List(Laps.Lap)
	load_laps! = |db, aid|
		match db.query!("SELECT start_s, elapsed_s, CAST(distance_m AS REAL) AS distance_m, start_index, end_index FROM lap_rows WHERE activity_id = :aid ORDER BY ord", [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					s = r.i64("start_s") ? |_| "bad start"
					e = r.i64("elapsed_s") ? |_| "bad elapsed"
					d = r.f64("distance_m") ? |_| "bad distance"
					si = r.i64("start_index") ? |_| "bad start index"
					ei = r.i64("end_index") ? |_| "bad end index"
					Ok({ start_s: s, elapsed_s: e, distance_m: d, start_index: si, end_index: ei })
				},
			)
		}

	# The trace's lap column: a swim's laps when analyze read its rests from
	# them, and the pool's length as a swimmer names it when analyze read one
	# ("" when it did not); no laps for any other session. `rests` is where
	# analyze read the session's rests from, the stored value `stride
	# activity` reports: "laps", "stream" for a swim read from its stream,
	# "" for any other sport. The window decides nothing about the laps
	# itself, so laps stored after the last analyze are not drawn until
	# analyze reads them.
	LapPanel : { pool : Str, laps : List(Laps.Lap), rests : Str }

	no_laps : LapPanel
	no_laps = { pool: "", laps: [], rests: "" }

	load_lap_panel! : Sqlite.Database, I64 => LapPanel
	load_lap_panel! = |db, aid| {
		stored = load_stored!(db, aid)
		lap_panel_of(stored, if (draws_laps(stored.rests)) load_laps!(db, aid) else [])
	}

	# whether the trace is drawn from the laps: only when analyze read the
	# rests from them
	draws_laps : Str -> Bool
	draws_laps = |rests| rests == "laps"

	lap_panel_of : { pool : Str, rests : Str }, List(Laps.Lap) -> LapPanel
	lap_panel_of = |stored, laps| if (draws_laps(stored.rests) and !(List.is_empty(laps))) { pool: stored.pool, laps, rests: stored.rests } else { ..no_laps, rests: stored.rests }

	# a swim whose laps sync stored after the last analyze still reads its
	# stream there, so the window draws no laps for it however they read
	expect {
		laps = [{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 }, { start_s: 80, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 }, { start_s: 100, elapsed_s: 80, distance_m: 100.0, start_index: 5, end_index: 9 }]
		Laps.marks_rest(laps) and lap_panel_of({ pool: "", rests: "stream" }, laps) == { pool: "", laps: [], rests: "stream" } and !(draws_laps("stream"))
			and lap_panel_of({ pool: "25 m", rests: "laps" }, laps) == { pool: "25 m", laps, rests: "laps" } and draws_laps("laps")
	}

	# what analyze stored for the session: its pool as a swimmer names it and
	# where its rests were read from
	load_stored! : Sqlite.Database, I64 => { pool : Str, rests : Str }
	load_stored! = |db, aid|
		match db.query!("SELECT COALESCE(CAST(pool_length_m AS REAL), 0.0) AS p, (pool_length_m IS NOT NULL) AS pk, COALESCE(CAST(rests_from AS TEXT), '') AS rf FROM activity_metrics WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }]) {
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) => { pool: if ((r.i64("pk") ?? 0) == 1) Laps.pool_label(r.f64("p") ?? 0.0) else "", rests: r.str("rf") ?? "" }
					Err(_) => { pool: "", rests: "" }
				}
			Err(_) => { pool: "", rests: "" }
		}

	# The heart rate drawn beside a trace's power or pace, on that trace's
	# own time base, so a beat stands under the effort that raised it.
	# Beside power the stream's samples are kept by index, every kth as
	# the watts are (load_trace!). Beside pace they are held to 1 Hz by
	# their own seconds and averaged in the runs pace_line cuts the pace
	# into (hr_line). A trace that is heart rate already, or a stream that
	# carries none, has no second line.
	load_trace_hr! : Sqlite.Database, I64, Str => List(F32)
	load_trace_hr! = |db, aid, chan|
		if chan == hr_chan {
			[]
		} else if chan == pace_chan {
			times = load_stream_arr!(db, aid, "$.time.data")
			beats = load_stream_arr!(db, aid, hr_chan)
			hr_line(List.map2(times, beats, |tt, b| { t: (tt).round_to_i64_try().ok_or(0), v: b }), 800)
		} else {
			load_trace!(db, aid, hr_chan)
		}

	# heart rate as a pace trace's time base draws it: one entry per second
	# from the first, a beat held across a gap the 1 Hz discipline fills
	# and a pause left out, then cut into at most `cap` runs as pace_line
	# cuts the pace, each the mean of its beats
	hr_line : List({ t : I64, v : F64 }), U64 -> List(F32)
	hr_line = |pairs, cap| bucket_moving(pace_seconds(Series.resample_1s_pairs(pairs, Hold)), cap)

	# beats every two seconds hold through the second between them, so a
	# five-minute stream keeps its level at every point of a line cut to
	# a hundred, and a pause longer than the fill bound is a gap of zeros
	expect {
		pairs = List.map(seconds(0, 150), |k| { t: k * 2, v: if (k < 75) 120.0 else 160.0 })
		line = hr_line(pairs, 100)
		List.len(line) == 100 and List.all(List.take_first(line, 40), |v| (v - 120.0).abs() < 0.01) and List.all(List.drop_first(line, 60), |v| (v - 160.0).abs() < 0.01)
			and List.any(hr_line([{ t: 0, v: 130.0 }, { t: 1, v: 130.0 }, { t: 200, v: 130.0 }, { t: 201, v: 130.0 }], 1000), |v| v == 0.0)
	}

	# the trace layers config keeps (core Bus.layers_key), the defaults when
	# none is stored or the stored text reads as nothing
	load_layers! : Sqlite.Database => Bus.Layers
	load_layers! = |db| Bus.layers_stored(config_value!(db, Bus.layers_key))

	# the coach panel's flag as config keeps it (core Bus.coach_key): off
	# when none is stored or it says anything but on
	load_coach! : Sqlite.Database => Bool
	load_coach! = |db| Bus.coach_on(config_value!(db, Bus.coach_key))

	# ── the window's own state ──────────────────────────────────────────────
	# viz_state holds the window's layout as the athlete left it between
	# launches, the coach panel's open state and split (Pane), and the
	# reason and time of a failed save until a later save succeeds (core Bus). The
	# window creates it and alone writes it; `stride viz` reads the failure.
	# Deleted, or unreadable, the layout returns to its defaults, the panel
	# closed at the default split. It is not training judgment, so it never
	# belongs in config.
	state_ddl : Str
	state_ddl = "CREATE TABLE IF NOT EXISTS viz_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)"

	state_value! : Sqlite.Database, Str => Str
	state_value! = |db, key|
		match db.query!("SELECT CAST(value AS TEXT) AS v FROM viz_state WHERE key = :k", [{ name: ":k", value: String(key) }]) {
			Ok(rows) => match List.first(rows) {
				Ok(r) => match r.str("v") {
					Ok(v) => v
					Err(_) => ""
				}
				Err(_) => ""
			}
			Err(_) => ""
		}

	load_pane! : Sqlite.Database => Pane.State
	load_pane! = |db| Pane.stored(state_value!(db, Pane.open_key), state_value!(db, Pane.split_key))

	# Keeps the panel's open state and split for the next launch in one
	# transaction, so two saves never interleave and a save that fails
	# leaves the stored pair as it was. A save that lands deletes the
	# record of an earlier failure in the same transaction.
	store_pane! : Sqlite.Database, Pane.State => Try({}, [WriteFailed(Str)])
	store_pane! = |db, s| {
		staged!(db, "DROP TABLE IF EXISTS temp.viz_state_stage; CREATE TEMP TABLE viz_state_stage (key TEXT, value TEXT);")?
		stage_rows!(db, "temp.viz_state_stage (key, value)", [[String(Pane.open_key), String(Pane.open_text(s))], [String(Pane.split_key), String(Pane.split_text(s))]])?
		atomically!(db, "${state_ddl}; INSERT OR REPLACE INTO viz_state (key, value) SELECT key, value FROM temp.viz_state_stage; ${Bus.state_error_clear_sql};")
	}

	step! : Sqlite.Database, Str, List(Sqlite.Binding) => Try({}, [WriteFailed(Str)])
	step! = |db, sql, binds|
		match db.execute!(sql, binds) {
			Ok(_) => Ok({})
			Err(e) => Err(WriteFailed(write_why(e)))
		}

	# a failed save's record, in its own statement after the transaction
	# has gone, where `stride viz` reads it; whether it landed
	record_pane_error! : Sqlite.Database, Str => Bool
	record_pane_error! = |db, why| {
		_ = db.execute!(state_ddl, [])
		match db.execute!(Bus.state_error_record_sql, [{ name: ":e", value: String(why) }]) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
	}

	# keeps the layers for the next launch, in Bus's one spelling; whether
	# the write landed
	store_layers! : Sqlite.Database, Bus.Layers => Bool
	store_layers! = |db, l|
		match db.execute!("INSERT OR REPLACE INTO config (key, value) VALUES (:k, :v)", [{ name: ":k", value: String(Bus.layers_key) }, { name: ":v", value: String(Bus.layers_text(l)) }]) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	# The pace line a trace draws, for the drawing alone: the splits and
	# every computed number read the stream itself. A speed read from a
	# distance that advances in steps is only as fine as its steps. A watch's
	# GPS distance moves a few metres at a time, one or two seconds apart,
	# and repeats its last value between moves, so the speed of one second
	# swings between nothing and twice the pace held. An erg's distance moves
	# every second by the stroke. Over a window of ten of the stream's own
	# distance moves, one move more or less shifts the mean by about a tenth,
	# so each second is drawn as the mean speed of the moving seconds within
	# half that window of it: about half a minute on a watch, ten seconds on
	# an erg, bounded by pace_window_least and pace_window_most. A second the
	# stream holds no speed for, a pause, is 0 and draws as a gap.
	pace_line : List({ t : I64, v : F64 }), I64, U64 -> List(F32)
	pace_line = |speeds, window, cap| bucket_moving(rolling_moving(pace_seconds(speeds), window), cap)

	# the window pace_line means over, in seconds: ten of the stream's
	# distance moves, counted over its moving stretches
	pace_window : List({ t : I64, v : F64 }) -> I64
	pace_window = |pairs| {
		steps = List.keep_if(List.map2(pairs, List.drop_first(pairs, 1), |a, b| { dt: b.t - a.t, dd: b.v - a.v }), |st| st.dt >= 1 and st.dt <= Series.max_fill_gap)
		span = List.fold(steps, 0, |acc, st| acc + st.dt)
		moves = U64.to_i64_wrap(List.count_if(steps, |st| st.dd > 0.0))
		if (moves == 0) pace_window_least
		else I64.min(pace_window_most, I64.max(pace_window_least, (pace_moves * span + moves // 2) // moves))
	}

	pace_moves : I64
	pace_moves = 10

	pace_window_least : I64
	pace_window_least = 5

	pace_window_most : I64
	pace_window_most = 60

	# one entry per second from the first second to the last speed, -1 for
	# a second the stream holds no speed for
	pace_seconds : List({ t : I64, v : F64 }) -> List(F64)
	pace_seconds = |speeds|
		(
			List.fold(
				speeds,
				{ out: [], next: 1 },
				|st, p| {
					gap = if (p.t > st.next) List.repeat(-1.0, I64.to_u64_wrap(p.t - st.next)) else []
					{ out: List.append(List.concat(st.out, gap), p.v), next: p.t + 1 }
				},
			)
		).out

	# Each second the mean of the seconds within half the window of it that
	# hold a speed; a second holding none stays 0.
	rolling_moving : List(F64), I64 -> List(F64)
	rolling_moving = |xs, window| {
		half = I64.to_u64_wrap(I64.max(0, window // 2))
		n = List.len(xs)
		pre = List.fold(
			xs,
			{ sums: [0.0.F64], counts: [0.U64], s: 0.0.F64, c: 0.U64 },
			|st, x| {
				s = if (x >= 0.0) st.s + x else st.s
				c = if (x >= 0.0) st.c + 1 else st.c
				{ sums: List.append(st.sums, s), counts: List.append(st.counts, c), s, c }
			},
		)
		List.map_with_index(
			xs,
			|x, i|
				if x < 0.0 {
					0.0
				} else {
					lo = if (i > half) i - half else 0
					hi = U64.min(n, i + half + 1)
					sum = (List.get(pre.sums, hi) ?? 0.0) - (List.get(pre.sums, lo) ?? 0.0)
					count = (List.get(pre.counts, hi) ?? 0) - (List.get(pre.counts, lo) ?? 0)
					if (count == 0) 0.0 else sum / (count).to_f64()
				},
		)
	}

	# The line cut to at most `cap` points, each the mean of one run of
	# consecutive seconds, so a noisy series keeps its level rather than a
	# sampled second's jitter. A run mostly in a gap is 0, and any other the
	# mean of its moving seconds, so a gap's edge draws no half-speed dip.
	bucket_moving : List(F64), U64 -> List(F32)
	bucket_moving = |xs, cap| {
		n = List.len(xs)
		if n == 0 or cap == 0 {
			[]
		} else {
			size = (n + cap - 1) // cap
			one = |b| {
				moving = List.keep_if(b, |v| v > 0.0)
				m = List.len(moving)
				if (m * 2 < List.len(b) or m == 0) 0.0 else mean_mm(List.fold(moving, 0.0.F64, |a, v| a + v), m)
			}
			List.map(List.chunks_of(xs, size), one)
		}
	}

	# a watch's distance moving 7 m every other second gives a twenty-second
	# window; an erg's moving every second gives ten; a stream that never
	# moves gives the least
	expect pace_window(List.map(seconds(0, 300), |k| { t: k, v: 7.0 * (k // 2).to_f64() })) == 20
		and pace_window(List.map(seconds(0, 300), |k| { t: k, v: 3.3 * k.to_f64() })) == 10
		and pace_window([{ t: 0, v: 0.0 }, { t: 1, v: 0.0 }]) == pace_window_least

	# GPS's alternating nothing and twice the pace draws as the pace held,
	# a pause draws as a gap, and its seconds keep the line on the clock
	expect {
		jitter = List.map(seconds(1, 61), |k| { t: k, v: if (k % 2 == 0) 6.0 else 0.0 })
		after = List.map(seconds(91, 151), |k| { t: k, v: 3.0 })
		line = pace_line(List.concat(jitter, after), 20, 1000)
		List.len(line) == 150
			and List.all(List.sublist(line, { start: 10, len: 40 }), |v| (v - 3.0).abs() < 0.2)
			and List.all(List.sublist(line, { start: 60, len: 30 }), |v| v == 0.0)
			and List.all(List.sublist(line, { start: 100, len: 50 }), |v| (v - 3.0).abs() < 0.01)
	}

	# a minute on and a minute off at 1 Hz keeps both levels through a
	# ten-second window, with only the changeovers softened
	expect {
		reps = List.map(seconds(1, 241), |k| { t: k, v: if ((k - 1) // 60 % 2 == 0) 4.5 else 3.0 })
		line = pace_line(reps, 10, 1000)
		List.all(List.sublist(line, { start: 10, len: 40 }), |v| (v - 4.5).abs() < 0.01)
			and List.all(List.sublist(line, { start: 70, len: 40 }), |v| (v - 3.0).abs() < 0.01)
	}

	expect bucket_moving([2.0, 4.0, 0.0, 0.0, 0.0, 6.0], 3) == [3.0, 0.0, 6.0] and bucket_moving([], 800) == []

	# the whole seconds from a up to b, b left out
	seconds : I64, I64 -> List(I64)
	seconds = |a, b| List.map_with_index(List.repeat({}, I64.to_u64_wrap(I64.max(0, b - a))), |_u, k| a + U64.to_i64_wrap(k))

	# the same rows the CLI's activity screen prints, computed by the same
	# core.Series body; the split length comes from the caller, who owns the
	# athlete's units. Altitude and HR pass empty - the panel beside a trace
	# says distance and pace, and the trace itself already tells the effort.
	# A strength session's stored sets, in the order strength_sets keeps them
	# (one row per run of identical sets, as either adapter writes it), and
	# whether its description holds text that yielded no rows: the fact
	# `stride strength` counts as pasted_unparsed, distinct from never pasted.
	# `per_side` marks a set written for each side in turn, whose stored
	# count covers both sides; a row stored before that was kept reads
	# False, and prints as stored until the next analyze rebuilds it.
	SetRow : { exercise : Str, sets : I64, reps : I64, kg : F64, hold_s : I64, per_side : Bool }
	StrengthLog : { rows : List(SetRow), pasted : Bool }
	load_sets! : Sqlite.Database, I64 => StrengthLog
	load_sets! = |db, aid| {
		rows = match db.query!("SELECT CAST(exercise AS TEXT) AS sx, CAST(COALESCE(sets, 0) AS INTEGER) AS sn, CAST(COALESCE(reps, 0) AS INTEGER) AS sr, CAST(COALESCE(weight_kg, 0) AS REAL) AS skg, CAST(COALESCE(hold_s, 0) AS INTEGER) AS shs, CAST(COALESCE(per_side, 0) AS INTEGER) AS sps FROM strength_sets WHERE activity_id = :a ORDER BY ordinal", [{ name: ":a", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("sx") ? |_| "bad sx"
						sn = r.i64("sn") ? |_| "bad sn"
						sr = r.i64("sr") ? |_| "bad sr"
						kg = r.f64("skg") ? |_| "bad skg"
						hs = r.i64("shs") ? |_| "bad shs"
						sps = r.i64("sps") ? |_| "bad sps"
						Ok({ exercise: ascii_safe(ex), sets: sn, reps: sr, kg, hold_s: hs, per_side: sps == 1 })
					},
				)
		}
		pasted = match db.query!("SELECT (COALESCE(CAST(description AS TEXT), '') <> '') AS pz FROM strength_notes WHERE activity_id = :a", [{ name: ":a", value: Integer(aid) }]) {
			Ok(rs) => match List.first(rs) {
				Ok(r) => (r.i64("pz") ?? 0) == 1
				Err(_) => Bool.False
			}
			Err(_) => Bool.False
		}
		{ rows, pasted }
	}

	# ── the strength view's data. The strength family is Sports' own, under
	# its head sport type, the same head activity_family_month files every
	# strength session under, so Workout and WeightTraining read as one.
	LiftPt : { day : Str, kg : F64 }

	# A lift's latest estimated one-rep max (core.RepMax): the estimate of the
	# newest day that gives one, with the reps it was made from and whether
	# they are past the reliable range. With none: every rep set ran past
	# the rep ceiling, the lift was only held, or a set's sides are unknown
	# because it was stored before that was kept.
	E1rm : [Est({ kg : F64, reps : I64, approx : Bool }), OverCeiling, HoldsOnly, Unread]

	Lift : { exercise : Str, points : List(LiftPt), e1rm : E1rm }

	# one loaded rep set of a lift on a day, as the estimate reads it
	RepRow : { exercise : Str, day : Str, set : RepMax.Logged }
	StrengthWeek : { mon : Str, total : I64, with_sets : I64 }
	TonMonth : { month : Str, kg : F64, covered : I64, total : I64, partial : Bool }
	LastLift : { id : I64, day : Str, name : Str, log : StrengthLog }
	Unlogged : { day : Str, name : Str }
	StrengthView : { lifts : List(Lift), last : LastLift, unlogged : List(Unlogged), weeks : List(StrengthWeek), tonnage : List(TonMonth), mass : [Metric, Imperial] }

	empty_strength_view : StrengthView
	empty_strength_view = { lifts: [], last: { id: -1, day: "", name: "", log: { rows: [], pasted: Bool.False } }, unlogged: [], weeks: [], tonnage: [], mass: Metric }

	# Which session the strength view shows: the newest one with sets stored,
	# and every newer session that has none, so a class taken without logging
	# never hides the last lifting the athlete did record. Sessions arrive
	# newest first; with none logged the newest is shown with its absence.
	RecentLift : { id : I64, day : Str, name : Str, has_sets : Bool }
	pick_last : List(RecentLift) -> { shown : [Shown(RecentLift), NoneYet], newer : List(Unlogged) }
	pick_last = |recent| {
		newer = List.map(List.take_first(recent, (List.find_first_index(recent, |r| r.has_sets)).ok_or(0)), |r| { day: r.day, name: r.name })
		shown = match List.find_first(recent, |r| r.has_sets) {
			Ok(r) => Shown(r)
			Err(_) =>
				match List.first(recent) {
					Ok(r) => Shown(r)
					Err(_) => NoneYet
				}
		}
		{ shown, newer }
	}

	strength_head : Str
	strength_head = (List.first(Sports.family("strength"))).ok_or("WeightTraining")

	# rows of (exercise, day, heaviest weight that day), ordered by exercise
	# then day, folded into one Lift per exercise, each with its latest
	# estimated one-rep max from its loaded rep sets (`latest_e1rm`). Every
	# lift is kept, one logged on a single day among them: it has no
	# direction yet, and the view draws it without one.
	lifts_from_rows : List({ exercise : Str, day : Str, kg : F64 }), List(RepRow) -> List(Lift)
	lifts_from_rows = |rows, reps| {
		by_lift = List.fold(
			rows,
			[],
			|acc, r|
				match List.last(acc) {
					Ok(l) if l.exercise == r.exercise => List.append(List.take_first(acc, List.len(acc) - 1), { ..l, points: List.append(l.points, { day: r.day, kg: r.kg }) })
					_ => List.append(acc, { exercise: r.exercise, points: [{ day: r.day, kg: r.kg }], e1rm: HoldsOnly })
				},
		)
		keyed = List.map_with_index(by_lift, |l, i| { l, rank: lift_rank(l, i) })
		in_order = List.all(List.map2(keyed, List.drop_first(keyed, 1), |a, b| lift_order(a.rank, b.rank) != After), |ok| ok)
		List.map(if (in_order) keyed else List.sort_with(keyed, |a, b| lift_order(a.rank, b.rank)), |e| { ..e.l, e1rm: latest_e1rm(List.keep_if(reps, |r| r.exercise == e.l.exercise)) })
	}

	# One lift's latest estimated one-rep max from its loaded rep sets, in
	# any order: the newest day whose sets give an estimate (RepMax.best).
	# With none, a set whose sides are unknown makes it Unread, any other
	# rep set means every one ran past the ceiling, and no rep set at all
	# means the lift was only held.
	latest_e1rm : List(RepRow) -> E1rm
	latest_e1rm = |reps| {
		days = List.fold(reps, [], |acc, r| if (List.contains(acc, r.day)) acc else List.append(acc, r.day))
		found = List.fold(
			days,
			Err(NoneYet),
			|acc, d|
				match RepMax.best(List.map(List.keep_if(reps, |r| r.day == d), |r| r.set)) {
					Ok(b) =>
						match acc {
							Ok(prev) if day_key(prev.day) > day_key(d) => acc
							_ => Ok({ day: d, best: b })
						}
					Err(_) => acc
				},
		)
		match found {
			Ok(f) => Est({ kg: f.best.kg, reps: f.best.reps, approx: f.best.approx })
			Err(_) =>
				if List.any(reps, |r| r.set.per_side == Unknown) {
					Unread
				} else if List.is_empty(reps) {
					HoldsOnly
				} else {
					OverCeiling
				}
		}
	}

	# a YYYY-MM-DD day as the number YYYYMMDD, for ordering
	day_key : Str -> I64
	day_key = |d| I64.from_str(Str.replace_each(d, "-", "")) ?? 0

	# what orders the lifts list: the days a lift was trained, the latest of
	# them as YYYYMMDD, and its place in the rows, which arrive ordered by
	# exercise name, so the place is the name's order
	LiftRank : { days : U64, last : I64, at : U64 }

	lift_rank : Lift, U64 -> LiftRank
	lift_rank = |l, i| {
		last = match List.last(l.points) {
			Ok(p) => I64.from_str(Str.replace_each(p.day, "-", "")) ?? 0
			Err(_) => 0
		}
		{ days: List.len(l.points), last, at: i }
	}

	# the lift trained most recently first, so the latest session's lifts
	# lead; among lifts last trained on the same day, the one trained on
	# more days; then the name's order. Same only for one place, so the
	# order is strict and every input sorts one way.
	lift_order : LiftRank, LiftRank -> [Before, Same, After]
	lift_order = |a, b| {
		r = b.last.order_relative_to(a.last)
		if (r != Same) r else {
			d = b.days.order_relative_to(a.days)
			if (d != Same) d else a.at.order_relative_to(b.at)
		}
	}

	load_strength_view! : Sqlite.Database, Str => StrengthView
	load_strength_view! = |db, today_mod| {
		head = strength_head
		# a set charts when it moved a weight, for reps or held for a time; a
		# bodyweight set has no weight to chart
		lift_rows = match db.query!("SELECT CAST(s.exercise AS TEXT) AS lx, CAST(substr(a.start_local, 1, 10) AS TEXT) AS ld, CAST(MAX(s.weight_kg) AS REAL) AS lkg FROM strength_sets s JOIN activities a ON a.id = s.activity_id WHERE s.weight_kg > 0 AND (s.reps > 0 OR s.hold_s > 0) GROUP BY s.exercise, substr(a.start_local, 1, 10) ORDER BY s.exercise, substr(a.start_local, 1, 10)", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("lx") ? |_| "bad lx"
						d = r.str("ld") ? |_| "bad ld"
						kg = r.f64("lkg") ? |_| "bad lkg"
						Ok({ exercise: ascii_safe(ex), day: d, kg })
					},
				)
		}
		# every loaded rep set, for each lift's estimated one-rep max: a hold
		# has no reps and a bodyweight set no weight to estimate from, and a
		# row stored before per_side was kept reads its sides unknown
		rep_rows = match db.query!("SELECT CAST(s.exercise AS TEXT) AS rx, CAST(substr(a.start_local, 1, 10) AS TEXT) AS rd, CAST(s.reps AS INTEGER) AS rr, CAST(s.weight_kg AS REAL) AS rkg, CAST(COALESCE(s.per_side, -1) AS INTEGER) AS rs FROM strength_sets s JOIN activities a ON a.id = s.activity_id WHERE s.weight_kg > 0 AND s.reps > 0 AND COALESCE(s.hold_s, 0) = 0 ORDER BY s.exercise, substr(a.start_local, 1, 10)", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						ex = r.str("rx") ? |_| "bad rx"
						d = r.str("rd") ? |_| "bad rd"
						reps = r.i64("rr") ? |_| "bad rr"
						kg = r.f64("rkg") ? |_| "bad rkg"
						side = r.i64("rs") ? |_| "bad rs"
						Ok({ exercise: ascii_safe(ex), day: d, set: { reps, weight_kg: kg, per_side: if (side == 1) Yes else if (side == 0) No else Unknown } })
					},
				)
		}
		recent = match db.query!("SELECT a.id AS sid, CAST(substr(a.start_local, 1, 10) AS TEXT) AS sd, CAST(COALESCE(a.name, '') AS TEXT) AS sn, EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) AS shs FROM activities a JOIN activity_family_month fm ON fm.activity_id = a.id WHERE fm.fam = :h ORDER BY a.start_local DESC LIMIT 30", [{ name: ":h", value: String(head) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						sid = r.i64("sid") ? |_| "bad sid"
						sd = r.str("sd") ? |_| "bad sd"
						sn = r.str("sn") ? |_| "bad sn"
						hs = r.i64("shs") ? |_| "bad shs"
						Ok({ id: sid, day: sd, name: ascii_safe(sn), has_sets: hs == 1 })
					},
				)
		}
		picked = pick_last(recent)
		last = match picked.shown {
			Shown(r) => { id: r.id, day: r.day, name: r.name, log: load_sets!(db, r.id) }
			NoneYet => empty_strength_view.last
		}
		weeks = match db.query!("WITH RECURSIVE w(mon, k) AS (SELECT date(date('now', '${today_mod}'), '-6 days', 'weekday 1'), 0 UNION ALL SELECT date(mon, '-7 days'), k + 1 FROM w WHERE k < 11), s AS (SELECT date(substr(a.start_local, 1, 10), '-6 days', 'weekday 1') AS m, CASE WHEN EXISTS (SELECT 1 FROM strength_sets ss WHERE ss.activity_id = a.id) THEN 1 ELSE 0 END AS ws FROM activities a JOIN activity_family_month fm ON fm.activity_id = a.id WHERE fm.fam = :h) SELECT CAST(w.mon AS TEXT) AS wm, CAST(COUNT(s.m) AS INTEGER) AS wn, CAST(COALESCE(SUM(s.ws), 0) AS INTEGER) AS wws FROM w LEFT JOIN s ON s.m = w.mon GROUP BY w.mon ORDER BY w.mon", [{ name: ":h", value: String(head) }]) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						m = r.str("wm") ? |_| "bad wm"
						n = r.i64("wn") ? |_| "bad wn"
						ws = r.i64("wws") ? |_| "bad wws"
						Ok({ mon: m, total: n, with_sets: ws })
					},
				)
		}
		tonnage = match db.query!("SELECT CAST(c.month AS TEXT) AS tm, CAST(c.covered AS INTEGER) AS tc, CAST(c.total AS INTEGER) AS tt, CAST(COALESCE((SELECT SUM(s.sets * s.reps * s.weight_kg) FROM strength_sets s JOIN activity_family_month f2 ON f2.activity_id = s.activity_id WHERE f2.fam = c.fam AND f2.month = c.month), 0) AS REAL) AS tkg, (c.month = strftime('%Y-%m', date('now', '${today_mod}'))) AS tp FROM strength_coverage c ORDER BY c.month", []) {
			Err(_) => []
			Ok(rs) =>
				List.keep_oks(
					rs,
					|r| {
						m = r.str("tm") ? |_| "bad tm"
						cv = r.i64("tc") ? |_| "bad tc"
						tt = r.i64("tt") ? |_| "bad tt"
						kg = r.f64("tkg") ? |_| "bad tkg"
						pt = r.i64("tp") ? |_| "bad tp"
						Ok({ month: m, kg, covered: cv, total: tt, partial: pt == 1 })
					},
				)
		}
		{ lifts: lifts_from_rows(lift_rows, rep_rows), last, unlogged: picked.newer, weeks, tonnage: List.take_last(tonnage, 12), mass: units!(db) }
	}

	load_splits! : Sqlite.Database, I64, F64 => List(Series.Split)
	load_splits! = |db, aid, split_m|
		Series.splits(load_dist_pairs!(db, aid), [], [], split_m)

	# F64 reaches F32 through a millimetre-per-second integer - this
	# toolchain has no direct narrowing, and mm/s sits far beneath what a
	# 1 Hz GPS speed actually carries
	mean_mm : F64, U64 -> F32
	mean_mm = |s, m|
		I64.to_f32(((s / (m).to_f64()) * 1000.0).round_to_i64_try().ok_or(0)) / 1000.0

	# The detector's blocks for the same activity, in seconds from the start.
	load_segs! : Sqlite.Database, I64 => List(Seg)
	load_segs! = |db, aid| {
		q = "SELECT CAST(kind AS TEXT) AS kind, start_s, dur_s FROM activity_segments WHERE activity_id = :aid ORDER BY ordinal"
		match db.query!(q, [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => []
			Ok(rows) => List.keep_oks(
				rows,
				|r| {
					k = r.str("kind") ? |_| "bad kind"
					s = r.i64("start_s") ? |_| "bad start"
					d = r.i64("dur_s") ? |_| "bad dur"
					Ok({ kind: k, start_s: s, dur_s: d })
				},
			)
		}
	}

	# The session's own duration, from the stream's last timestamp. BOTH axes in the
	# trace view divide by this: the segments are in seconds and the trace is a
	# uniform downsample of the same session, so sharing one denominator is what
	# keeps the shading aligned with the line. Deriving it from the SEGMENTS instead
	# would stretch partial coverage across the full width; on a fully covered
	# session the two agree to within a second, so only partial coverage shows
	# the difference.
	load_dur! : Sqlite.Database, I64 => F32
	load_dur! = |db, aid|
		match db.query!("SELECT CAST(json_extract(raw_json,'$.time.data[#-1]') AS INTEGER) AS t FROM streams WHERE activity_id = :aid", [{ name: ":aid", value: Integer(aid) }]) {
			Err(_) => 1.0
			Ok(rows) => match List.first(rows) {
				Err(_) => 1.0
				Ok(r) => match r.i64("t") {
					Ok(v) => if (v > 0) (I64.to_f32(v)) else 1.0
					Err(_) => 1.0
				}
			}
		}

	# The number that follows `"<key>":` in a JSON object, as text. A scan for
	# one key rather than a parse of the whole document, and one key at a time,
	# so key ORDER cannot silently break it. "" when the key is absent, which
	# the caller reads as "the engine did not answer" rather than as a zero.
	# the string value that follows a key, up to its closing quote, and "" for a
	# key the document does not carry or whose value is not a string. The
	# engine's values here are test kinds and dates, which hold no escapes.
	json_string : Str, Str -> Str
	json_string = |doc, key|
		match Str.split_on(doc, "\"${key}\":\"") {
			[_, rest, ..] =>
				match Str.split_on(rest, "\"") {
					[v, ..] => v
					_ => ""
				}

			_ => ""
		}

	json_number : Str, Str -> Str
	json_number = |doc, key|
		match Str.split_on(doc, "\"${key}\":") {
			[_, rest, ..] => {
				# the run of numeric bytes that opens the remainder; `done`
				# freezes the accumulator at the first byte that cannot be part
				# of a JSON number, so a later digit elsewhere is never joined on
				taken = List.fold(
					Str.to_utf8(rest),
					{ out: [], done: Bool.False },
					|acc, b|
						if acc.done {
							acc
						} else if (b >= '0' and b <= '9') or b == '-' or b == '+' or b == '.' or b == 'e' or b == 'E' {
							{ ..acc, out: List.append(acc.out, b) }
						} else {
							{ ..acc, done: Bool.True }
						},
				)
				match Str.from_utf8(taken.out) {
					Ok(s) => s
					Err(_) => ""
				}
			}
			_ => ""
		}

	# CP / W' / r2 come from the ENGINE, not from a second regression here: the
	# fit is Metrics.hyperbolic_fit's job and a copy would drift from it. The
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
	# the ones whose target the engine priced into a load, and `days` the
	# payload's series, the walk day by day to the horizon.
	Projection : { ok : Bool, ctl : F64, tsb : F64, considered : I64, projected : I64, days : List(ProjDay), check : ProjCheck }

	# the forecast check (ADR 0022) at the distance the one-line check
	# states (core Load.check_line_days), in the fields core Load.check_text
	# reads; NoCheck when the payload carries none that reads
	ProjCheck : [NoCheck, Check({ known : Bool, weeks : U64, through : Str, days_out : I64, mae : F64, unchanged : F64 })]

	# one projected day: its date, state and load, whether that load is
	# known, and where it came from (target, estimate, habit, rest or none)
	ProjDay : { day : Str, ctl : F32, atl : F32, tsb : F32, tss : F32, known : Bool, source : Str }

	no_projection : Projection
	no_projection = { ok: Bool.False, ctl: 0.0, tsb: 0.0, considered: 0, projected: 0, days: [], check: NoCheck }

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
		json_f64 = |key| F64.from_str(json_number(cut.top, key))
		json_i64 = |key| I64.from_str(json_number(cut.top, key))
		days = List.map_try(
			List.keep_if(Str.split_on(cut.rows, "},{"), |r| r != ""),
			|r| {
				json_f32 = |key| F32.from_str(json_number(r, key))
				source = json_string(r, "load_source")
				if (source == "") Err(NoSource) else Ok({ day: json_string(r, "date"), ctl: json_f32("ctl")?, atl: json_f32("atl")?, tsb: json_f32("tsb")?, tss: json_f32("load")?, known: Str.contains(r, "\"load_known\":true"), source })
			},
		)
		match (json_f64("ctl"), json_f64("tsb"), json_i64("sessions_considered"), json_i64("sessions_projected"), days) {
			(Ok(c), Ok(t), Ok(sc), Ok(sp), Ok(ds)) => if (Str.contains(cut.top, "\"baseline_known\":true")) { ok: Bool.True, ctl: c, tsb: t, considered: sc, projected: sp, days: ds, check: parse_check(cut.top) } else no_projection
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
						match (Str.split_first(rest, "}"), U64.from_str(json_number(fc, "weeks"))) {
							(Ok({ before: row, after: _ }), Ok(weeks)) if Str.contains(fc, "\"ran\":true") =>
								match (F64.from_str(json_number(row, "fitness_mae")), F64.from_str(json_number(row, "fitness_unchanged_mae"))) {
									(Ok(mae), Ok(unchanged)) => Check({ known: Str.contains(row, "\"known\":true"), weeks, through: json_string(row, "last_base"), days_out: Load.check_line_days, mae, unchanged })
									_ => NoCheck
								}
							_ => NoCheck
						}
					_ => NoCheck
				}
			_ => NoCheck
		}

	# The database schema the window's queries read: the engine's
	# `schema_version`, which the e2e suite holds this copy equal to. The
	# engine migrates a database whenever it opens one, and the window only
	# reads, so a database an older engine last wrote lacks the views the
	# window's loaders query until some `stride` command opens it.
	engine_schema : I64
	engine_schema = 74

	# Brings a database behind engine_schema up to it before the window
	# reads it, by having the engine open it once with a command that
	# changes nothing else; a database already current is left alone. A
	# `stride` that cannot run, or is older than the window, leaves the
	# database where it was, and the loaders take their fallbacks.
	migrate_first! : Cmd.Runner, Sqlite.Database => {}
	migrate_first! = |runner, db| {
		version = match db.query!("SELECT user_version AS v FROM pragma_user_version", []) {
			Ok(rows) => (List.first(rows)).map_ok(|r| r.i64("v") ?? 0).ok_or(0)
			Err(_) => 0
		}
		if version < engine_schema {
			_ = runner.run_utf8!({ program: "stride", args: ["config", "get", "timezone"] })
			{}
		}
	}

	load_projection! : Cmd.Runner, Str => Projection
	load_projection! = |runner, day| {
		out = match runner.run_utf8!({ program: "stride", args: ["project", day, "--json"] }) {
			Ok(o) => if (o.status == Exited(0)) o.stdout else ""
			Err(_) => ""
		}
		parse_projection(out)
	}

	# the engine's fit for a curve key: CP and W' from `stride power-curve`
	# for a family, critical speed (m/s) and D' (m) from `stride pace-curve`
	# for a pace sport, carried in the same four fields; the test in force;
	# and the family's threshold today as the engine scores with it (FTP in
	# watts, or a threshold speed in m/s), with whether the test set it
	load_fit! : Cmd.Runner, I64, Str => FitRead
	load_fit! = |runner, days, curve| {
		args = match Bus.curve_key(curve) {
			Pace(sp) => ["pace-curve", I64.to_str(days), sp, "--json"]
			Power(fam) => ["power-curve", I64.to_str(days), fam, "--json"]
		}
		out = match runner.run_utf8!({ program: "stride", args }) {
			Ok(o) => if (o.status == Exited(0)) o.stdout else ""
			Err(_) => ""
		}
		parse_fit(out, Str.starts_with(curve, Bus.pace_prefix))
	}

	# Each career page's threshold as the engine reads it today: for a page
	# whose sport has a threshold on `signal` ("power" or "pace"), the
	# engine's reason it is absent and what sets one, from its curve command
	# over the derivation's 60 days (engine_why); "" when the sport has one,
	# when the page has no threshold signal, and when the command fails.
	load_career_why! : Cmd.Runner, List({ fam : Str, signal : Str }) => List({ fam : Str, why : Str })
	load_career_why! = |runner, pages| {
		one! = |p| {
			pace = p.signal == "pace"
			out = match runner.run_utf8!({ program: "stride", args: [if (pace) "pace-curve" else "power-curve", "60", p.fam, "--json"] }) {
				Ok(o) => if (o.status == Exited(0)) o.stdout else ""
				Err(_) => ""
			}
			{ fam: p.fam, why: engine_why(out, if (pace) "threshold" else "ftp") }
		}
		var $out = []
		for p in List.keep_if(pages, |pg| pg.signal != "") {
			$out = List.append($out, one!(p))
		}
		$out
	}

	# what a curve command's JSON says, or what is missing from it. A failed
	# call leaves the text empty, and a `stride` that predates the threshold
	# fields answers without them: either way the threshold is not known,
	# which is its own state, never a threshold of 0. A threshold the engine
	# answered with 0 is known: the family has none, and `why` is the
	# engine's reason for that and what sets one, "" when it gave none.
	# `eff` is the engine's efficiency across the two windows (parse_eff)
	# and `bests` its reading of how hard the sessions behind each window's
	# bests were: "easy", "hard_now_only", "hard_before_only" or "compare".
	# `easy_only` is the engine saying its fit is absent because too few
	# of the window's 5- to 20-minute bests came from a hard effort (its
	# `fit_status` `no_hard_effort`); a `stride` that predates the field
	# never says so.
	FitRead : { fit : Fit, test : TestAnchor, thr : F32, thr_known : Bool, from_test : Bool, why : Str, eff : CurveEff, bests : Str, easy_only : Bool }

	parse_fit : Str, Bool -> FitRead
	parse_fit = |out, pace| {
		num = |key| match F32.from_str(json_number(out, key)) {
			Ok(v) => v
			Err(_) => -1.0
		}
		cp = num(if (pace) "cs" else "cp")
		wp = num(if (pace) "d_prime" else "w_prime")
		r2 = num("fit_r2")
		fp = num("fit_points")
		tv = num("test_value")
		thr = num(if (pace) "threshold_speed" else "ftp_w")
		{
			fit: { cp, w_prime: wp, r2, points: fp, ok: cp >= 0.0 and wp >= 0.0 and r2 >= 0.0 and fp >= 0.0 },
			test: { value: if (tv > 0.0) tv else 0.0, kind: json_string(out, "test_kind"), date: json_string(out, "test_date") },
			thr: if (thr > 0.0) thr else 0.0,
			thr_known: thr >= 0.0,
			from_test: json_string(out, if (pace) "threshold_source" else "ftp_source") == "test",
			why: engine_why(out, if (pace) "threshold" else "ftp"),
			eff: parse_eff(out),
			# what the two windows' bests can say (the engine's `bests_reading`),
			# read as they are when the engine gave no reading
			bests: if (Str.is_empty(json_string(out, "bests_reading"))) "compare" else json_string(out, "bests_reading"),
			easy_only: json_string(out, "fit_status") == "no_hard_effort",
		}
	}

	# What the engine's curve command says easy training changed: power or
	# speed per heartbeat on steady sessions of the sport, its window against
	# the window before (its `efficiency`), with the sport and place it read
	# in words. Not known when the command failed, predates the field, or had
	# too few steady sessions to compare.
	CurveEff : { known : Bool, delta_pct : F32, name : Str, lens : Str }

	no_eff : CurveEff
	no_eff = { known: Bool.False, delta_pct: 0.0, name: "", lens: "" }

	parse_eff : Str -> CurveEff
	parse_eff = |out|
		match Str.split_on(out, "\"efficiency\":{") {
			[_, rest, ..] => {
				body = (List.first(Str.split_on(rest, "}"))) ?? ""
				match F32.from_str(json_number(body, "delta_pct")) {
					Ok(d) if Str.contains(body, "\"known\":true") => { known: Bool.True, delta_pct: d, name: json_string(body, "name"), lens: json_string(body, "lens") }
					_ => no_eff
				}
			}
			_ => no_eff
		}

	expect parse_eff("{\"data\":{\"cp\":96.0,\"efficiency\":{\"delta_pct\":6.2,\"early\":0.7,\"known\":true,\"lens\":\"power\",\"name\":\"indoor cycling\",\"since\":\"2026-09-14\"},\"fit_points\":3}}") == { known: Bool.True, delta_pct: 6.2, name: "indoor cycling", lens: "power" }
	expect parse_eff("{\"data\":{\"efficiency\":{\"delta_pct\":0,\"known\":false,\"lens\":\"\",\"name\":\"\"},\"ftp_w\":0}}") == no_eff and parse_eff("{\"data\":{\"ftp_w\":0}}") == no_eff and parse_eff("") == no_eff

	# the engine's reason a curve's threshold is absent and what sets one, as
	# its `<prefix>_reason` and `<prefix>_next` say them; "" when it gave no reason
	engine_why : Str, Str -> Str
	engine_why = |out, prefix| {
		reason = json_string(out, "${prefix}_reason")
		next = json_string(out, "${prefix}_next")
		if (Str.is_empty(reason)) "" else if (Str.is_empty(next)) reason else "${reason}; ${next}"
	}

	# ── the health view's data: `stride doctor --json` ─────────────────────
	# The view draws doctor's own reading of the data, so the window holds no
	# second copy of doctor's rules. An area is one of DATA, SCORING, SYNC,
	# THRESHOLDS, ZONES and EASY WORK: its verdict (sound, attention or
	# problem), a one-line summary, and the items it names, each a label, a
	# value, the evidence and what sets or fixes it. THRESHOLDS carries one
	# item per threshold, its reason_code empty when the threshold is set.
	HealthItem : { label : Str, value : Str, evidence : Str, next : Str, reason_code : Str }

	HealthArea : { area : Str, verdict : Str, summary : Str, items : List(HealthItem) }

	# What easy training shows, as doctor's markers carry it. A marker whose
	# `known` is false has its numbers at 0, which the view never prints, and
	# durability's `reason` says why it is absent, "" when doctor names none.
	HealthMarkers : {
		efficiency : { known : Bool, name : Str, lens : Str, delta_pct : F64 },
		durability : { known : Bool, drift_pct : F64, held : Bool, reason : Str },
		zone_check : { known : Bool, z4_start : I64 },
	}

	Doctor : { verdict : Str, areas : List(HealthArea), markers : HealthMarkers }

	# the payload's fields every doctor that carries areas answers with
	DoctorWire : {
		verdict : Str,
		areas : List(HealthArea),
		markers : {
			efficiency : { known : Bool, name : Str, lens : Str, delta_pct : F64 },
			durability : { known : Bool, drift_pct : F64, held : Bool },
			zone_check : { known : Bool, z4_start : I64 },
		},
	}

	# Unasked until doctor's answer lands; Unread with what happened when the
	# command could not run, ran past its deadline, answered with an error
	# envelope, or answered without the fields above, as a `stride` older
	# than the areas does
	HealthRead : [Unasked, Unread(Str), Read(Doctor)]

	# how long the window waits for doctor before it says so; doctor reads
	# the whole history, so a long one takes far longer than a curve command
	health_timeout_ms : U64
	health_timeout_ms = 2 * 60 * 1000

	health_command : Cmd
	health_command = { program: "stride", args: ["doctor", "--json"], timeout_ms: health_timeout_ms }

	# Runs doctor, off the frame loop in its own task (main.roc's
	# health_task!), so no other view waits for it.
	load_health! : Cmd.Runner => HealthRead
	load_health! = |runner|
		match runner.run_utf8!(health_command) {
			Ok(o) => parse_health(o.stdout)
			Err(e) => Unread(run_why(e))
		}

	# why the command gave no answer to read, in plain words
	run_why : Cmd.RunError -> Str
	run_why = |e|
		match e {
			Timeout(_) => "stride doctor did not answer within ${U64.to_str(health_timeout_ms / 60_000)} minutes"
			CommandNotFound => "stride is not installed where the window looks for it"
			Busy => "the window is running as many programs as it allows"
			PermissionDenied | AccessRefused | SpawnFailed | InvalidEnvName(_) => "stride could not be started"
			Unavailable => "the window is closing"
			OutputNotUtf8 | StdoutLimitExceeded | StderrLimitExceeded | LimitExceedsMax(_) => "stride doctor's answer could not be read"
		}

	# The envelope's data, decoded by the builtin JSON parser, which takes
	# the keys the record names and leaves every other key alone. A
	# durability marker's reason is read apart, so a payload without one
	# still reads. An error envelope's message is the reason it did not
	# read. Every string is made one the font atlases draw (plain).
	parse_health : Str -> HealthRead
	parse_health = |out| {
		got : Try({ data : DoctorWire }, _)
		got = Json.parse(out)
		why : Try({ data : { markers : { durability : { reason : Str } } } }, _)
		why = Json.parse(out)
		refused : Try({ error : { message : Str } }, _)
		refused = Json.parse(out)
		match got {
			Ok(d) => {
				item = |i| { label: plain(i.label), value: plain(i.value), evidence: plain(i.evidence), next: plain(i.next), reason_code: i.reason_code }
				area = |a| { area: a.area, verdict: a.verdict, summary: plain(a.summary), items: List.map(a.items, item) }
				m = d.data.markers
				reason = match why {
					Ok(w) => plain(w.data.markers.durability.reason)
					Err(_) => ""
				}
				du = m.durability
				Read({ verdict: plain(d.data.verdict), areas: List.map(d.data.areas, area), markers: { efficiency: { ..m.efficiency, name: plain(m.efficiency.name) }, durability: { known: du.known, drift_pct: du.drift_pct, held: du.held, reason }, zone_check: m.zone_check } })
			}

			Err(_) =>
				match refused {
					Ok(r) => Unread(plain(r.error.message))
					Err(_) => if (Str.is_empty(Str.trim(out))) Unread("stride doctor answered nothing") else Unread("this stride answers doctor without the areas the window reads - update stride")
				}
		}
	}

	# Engine text as the window draws it: the backticks that mark a command
	# in a terminal dropped, the punctuation ascii_safe knows mapped, every
	# other character the atlases lack a `?`, and a control character a space.
	plain : Str -> Str
	plain = |s| {
		bytes = Str.to_utf8(ascii_safe(Str.replace_each(s, "`", "")))
		kept = List.keep_oks(bytes, |b| if (b >= 0x80 and b < 0xC0) Err(Continuation) else if (b >= 0xC0) Ok('?') else if (b < 32) Ok(' ') else Ok(b))
		Str.from_utf8_lossy(kept)
	}

	# whether doctor found anything to check: some area's verdict other than
	# sound, which lights the health tab's gold dot
	health_flagged : HealthRead -> Bool
	health_flagged = |h|
		match h {
			Read(d) => List.any(d.areas, |a| a.verdict != "sound")
			_ => Bool.False
		}

	# doctor's answer is read whole, whatever else the envelope holds: a
	# threshold's reason and what sets it arrive with the command's
	# backticks dropped, and the zone check's numbers with their flags
	expect {
		doc = "{\"schema_version\":\"3\",\"data\":{\"activities\":3,\"scored_by\":[{\"model\":\"hr\",\"n\":1}],\"areas\":[{\"area\":\"DATA\",\"items\":[],\"summary\":\"3 activities, each dated and scored\",\"verdict\":\"sound\"},{\"area\":\"THRESHOLDS\",\"items\":[{\"evidence\":\"one running session in 60 days holds a 20-minute best\",\"label\":\"running\",\"next\":\"a second session sets it; `stride test <id> 5k` marks one\",\"reason_code\":\"one_best\",\"value\":\"no pace\"}],\"summary\":\"0 of 1 set; none yet for running\",\"verdict\":\"attention\"}],\"markers\":{\"durability\":{\"date\":\"\",\"drift_pct\":0,\"held\":false,\"known\":false,\"moving_time\":0,\"name\":\"\",\"sport\":\"\"},\"efficiency\":{\"delta_pct\":6.4,\"early\":1.2,\"early_sessions\":3,\"known\":true,\"late\":1.3,\"late_sessions\":4,\"lens\":\"power\",\"name\":\"indoor cycling\",\"place\":\"indoor\",\"since\":\"2026-09-14\",\"sport\":\"VirtualRide\"},\"zone_check\":{\"age\":0,\"age_known\":false,\"basis\":\"setting\",\"finding\":\"fits\",\"implied_max\":189,\"known\":true,\"recorded_known\":true,\"recorded_max\":181,\"sessions_in_z4\":2,\"tanaka_max\":0,\"z4_start\":159}},\"verdict\":\"your data is sound; no threshold is set yet.\"}}"
		match parse_health(doc) {
			Read(d) =>
				List.map(d.areas, |a| a.area) == ["DATA", "THRESHOLDS"]
					and List.map(List.join(List.map(d.areas, |a| a.items)), |i| i.next) == ["a second session sets it; stride test <id> 5k marks one"]
					and d.markers.efficiency.known and d.markers.efficiency.lens == "power" and (d.markers.efficiency.delta_pct - 6.4).abs() < 0.001
					and !(d.markers.durability.known) and d.markers.zone_check.z4_start == 159
					and health_flagged(Read(d))
			_ => Bool.False
		}
	}

	# an empty answer, a `stride` that answers without the areas and an
	# error envelope each read as unread with what happened, never as a
	# sound report; a command that could not run says why
	expect {
		said = |h|
			match h {
				Unread(why) => why
				_ => ""
			}
		said(parse_health("")) == "stride doctor answered nothing"
			and said(parse_health("{\"schema_version\":\"3\",\"data\":{\"activities\":3}}")) == "this stride answers doctor without the areas the window reads - update stride"
			and said(parse_health("{\"schema_version\":3,\"error\":{\"code\":\"database_error\",\"message\":\"database is locked\"}}")) == "database is locked"
			and run_why(CommandNotFound) == "stride is not installed where the window looks for it"
			and run_why(Busy) == "the window is running as many programs as it allows"
			and !(health_flagged(parse_health("")))
	}

	# doctor runs exactly, under the two-minute deadline docs/viz.md states
	expect health_command.program == "stride" and health_command.args == ["doctor", "--json"] and health_command.timeout_ms == 120_000

	# engine text reaches the atlases as printable ASCII
	expect plain("`stride sync` fetches them—nowé\n") == "stride sync fetches them-now? "

	find_idx = |days, target|
		List.fold(
			List.map_with_index(days, |d, i| { day: d, index: i }),
			{ found: Bool.False, idx: 0.U64 },
			|acc, x| if (x.day == target) ({ found: Bool.True, idx: x.index }) else acc,
		)

	# ── the map view's data ────────────────────────────────────────────────
	# one session's route as the map draws it, in metres from the map's
	# origin, in the style its kind names (Map.style), with its extent for
	# culling. `pts` keeps no two points closer than two metres, `far` none
	# closer than forty, for the zooms where forty metres is a few pixels: a
	# full backfill holds millions of points, and every repaint walks the
	# list it draws. A route with times keeps each kept point's seconds since
	# its start in `ts` and `fts`, aligned with `pts` and `far`, for
	# playback; one without times keeps none. `bands` and `fbands` hold each
	# segment's speed band for the two lists (Motion.banded), empty until
	# playback first shows the map (with_bands), so the routes and the heat
	# never pay for them. `session` is the session the route belongs to, as
	# a click on the route names it (RouteSession).
	MapLine : { kind : U8, pts : List(Geo.Pt), ts : List(F32), far : List(Geo.Pt), fts : List(F32), bands : List(U8), fbands : List(U8), box : Geo.Bounds, session : RouteSession }

	# A route's session as the map's card states it: the activity id; its
	# start in seconds since 1970, read from Strava's local start, the only
	# start an activity row stores, and the key the most recent of several
	# routes under one click wins by; its name, day and sport type; its
	# distance in metres and moving time in seconds; and its average watts,
	# 0 when none were recorded or Strava marked them estimated
	# (device_watts 0). Analyze reads an unmarked row's watts as measured
	# and scores nothing from an estimate, and so does the card.
	RouteSession : { id : I64, start : I64, name : Str, day : Str, sport : Str, dist_m : F64, moving_s : I64, watts : I64 }

	no_session : RouteSession
	no_session = { id: -1, start: 0, name: "", day: "", sport: "", dist_m: 0.0, moving_s: 0, watts: 0 }

	# every route, all relative to one origin, and that origin in projected
	# metres, which places the street map's tiles; the routes' extent, which
	# the map opens on; where the routes gather, for when that extent is too
	# wide to show (Geo.opening); why a read failed, empty when none did;
	# and, for a map with no route to draw, why it has none (RouteGap)
	MapData : { routes : List(MapLine), origin : { x : F64, y : F64 }, fit : Geo.Bounds, focus : Geo.Focus, err : Str, gap : RouteGap }

	no_map : MapData
	no_map = { routes: [], origin: { x: 0.0, y: 0.0 }, fit: Geo.no_box, focus: { box: Geo.no_box, anchor: { x: 0.0, y: 0.0 } }, err: "", gap: Owed }

	# Why a map holds no route, from the engine's route_state view: no
	# activity synced at all; a candidate whose route sync has not asked for
	# yet (Owed, which the next sync fetches); an answer that would not
	# decode (Unread, which `stride sync --all` asks for again); or every
	# candidate answered with no GPS, or no candidate at all, as an indoor
	# or lifting athlete's sessions are (NoGps). A database the view cannot
	# be read from reads as Owed.
	RouteGap : [NothingSynced, Owed, Unread, NoGps]

	route_gap : I64, I64, I64 -> RouteGap
	route_gap = |activities, owed, unread|
		if (activities == 0) NothingSynced
		else if (owed > 0) Owed
		else if (unread > 0) Unread
		else NoGps

	expect route_gap(0, 0, 0) == NothingSynced and route_gap(3, 1, 1) == Owed and route_gap(3, 0, 1) == Unread and route_gap(3, 0, 0) == NoGps

	route_gap_sql : Str
	route_gap_sql = "SELECT (SELECT COUNT(*) FROM activities) AS n, (SELECT COUNT(*) FROM route_state WHERE asked = 0) AS owed, (SELECT COUNT(*) FROM route_state WHERE unread = 1) AS unread"

	load_route_gap! : Sqlite.Database => RouteGap
	load_route_gap! = |db|
		match db.query!(route_gap_sql, []) {
			Ok(rows) => (List.first(rows)).map_ok(|r| route_gap(r.i64("n") ?? 0, r.i64("owed") ?? 0, r.i64("unread") ?? 0)).ok_or(Owed)
			Err(_) => Owed
		}

	route_kind : U8
	route_kind = 9

	# the spacing, in metres, of a map line's near and far point lists
	near_step : F32
	near_step = 2.0

	far_step : F32
	far_step = 40.0

	# the projected line of a list of coordinates, with each one's seconds
	# since the start when the route has times and none when it has not;
	# fewer than two points draw nothing, so they make no line
	map_line : { x : F64, y : F64 }, U8, List({ lat : F64, lng : F64 }), List(F32) -> Try(MapLine, [TooShort])
	map_line = |origin, kind, coords, times|
		if List.len(coords) < 2 {
			Err(TooShort)
		} else if List.is_empty(times) {
			pts = Geo.thin(List.map(coords, |c| Geo.rel(origin, c.lat, c.lng)), near_step)
			Ok({ kind, pts, ts: [], far: Geo.thin(pts, far_step), fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: no_session })
		} else {
			near = Geo.thin_timed(List.map(coords, |c| Geo.rel(origin, c.lat, c.lng)), times, near_step)
			far = Geo.thin_timed(near.pts, near.ts, far_step)
			Ok({ kind, pts: near.pts, ts: near.ts, far: far.pts, fts: far.ts, bands: [], fbands: [], box: Geo.box_of(near.pts), session: no_session })
		}

	# every route's speed bands for both of its lists, each measured against
	# the route's moving speed over its far list; a route without times
	# keeps none
	with_bands : MapData -> MapData
	with_bands = |m| {
		..m,
		routes: List.map(
			m.routes,
			|l|
				if List.is_empty(l.ts) {
					l
				} else {
					ref = Motion.moving_speed(l.far, l.fts)
					{ ..l, bands: Motion.banded(l.pts, l.ts, ref), fbands: Motion.banded(l.far, l.fts, ref) }
				},
		),
	}

	# a failed read, named for the athlete
	query_err : Str, Sqlite.QueryError -> Str
	query_err = |what, e|
		match e {
			SqliteError(_, msg) => "could not read ${what}: ${msg}"
			ResultTooLarge => "could not read ${what}: one page is larger than the window reads at once"
			_ => "could not read ${what}"
		}

	# The window's SQLite binding refuses a query whose result passes a byte
	# budget rather than returning part of it, and one stored route answer
	# runs to hundreds of kilobytes, so routes are read in pages keyed by
	# id. A page of routes is decoded by the engine's own rule (core.Route)
	# as it lands, keeping the coordinates and their times, beside the
	# session each belongs to (route_session). A route whose session row is
	# missing keeps its id and reads empty.
	route_page_size : I64
	route_page_size = 16

	Track : { coords : List({ lat : F64, lng : F64 }), times : List(F32), session : RouteSession }

	route_page_sql : Str
	route_page_sql = "SELECT r.activity_id AS id, CAST(r.raw_json AS TEXT) AS j, CAST(COALESCE(strftime('%s', a.start_local), 0) AS INTEGER) AS t, CAST(COALESCE(a.name, '') AS TEXT) AS nm, CAST(COALESCE(substr(a.start_local, 1, 10), '') AS TEXT) AS dy, CAST(COALESCE(a.sport_type, '') AS TEXT) AS sp, CAST(COALESCE(a.distance, 0) AS REAL) AS dm, CAST(COALESCE(a.moving_time, 0) AS INTEGER) AS mt, CAST(CASE WHEN COALESCE(a.device_watts, 1) <> 0 THEN ROUND(COALESCE(a.avg_watts, 0)) ELSE 0 END AS INTEGER) AS w FROM routes r LEFT JOIN activities a ON a.id = r.activity_id WHERE r.raw_json IS NOT NULL AND r.raw_json <> '{}' AND r.activity_id > :a ORDER BY r.activity_id LIMIT :n"

	# a route row's session; its names pass the same gate and cap the trace
	# picker's do, since the brand atlases carry ASCII
	route_session : I64, Sqlite.Row -> RouteSession
	route_session = |id, r| {
		id,
		start: r.i64("t") ?? 0,
		name: cap_name(ascii_safe(r.str("nm") ?? "")),
		day: r.str("dy") ?? "",
		sport: r.str("sp") ?? "",
		dist_m: r.f64("dm") ?? 0.0,
		moving_s: r.i64("mt") ?? 0,
		watts: r.i64("w") ?? 0,
	}

	route_pages! : Sqlite.Database, I64, List(Track) => Try(List(Track), Str)
	route_pages! = |db, after, acc|
		match db.query!(route_page_sql, [{ name: ":a", value: Integer(after) }, { name: ":n", value: Integer(route_page_size) }]) {
			Err(e) => Err(query_err("the routes", e))
			Ok(rs) =>
				match List.last(rs) {
					Err(_) => Ok(acc)
					Ok(last) => {
						tracks = List.keep_oks(
							rs,
							|r| {
								b = r.str("j") ? |_| BadBody
								id = r.i64("id") ? |_| BadId
								match Route.decode_route(b) {
									Points(ps) => Ok({ coords: List.map(ps, |p| { lat: p.lat, lng: p.lng }), times: List.map(ps, |p| I64.to_f32(p.t)), session: route_session(id, r) })
									_ => Err(NoGps)
								}
							},
						)
						match last.i64("id") {
							Ok(id) => route_pages!(db, id, List.concat(acc, tracks))
							Err(_) => Err("could not read the routes: a route row has no id")
						}
					}
				}
		}

	# A database without the routes table holds no route yet, and draws the
	# empty-map note, which says why from the route gap (load_route_gap!).
	# Any other failed read is named on the map. The origin is the first
	# route point: anything near the data keeps the F32 metres small. A
	# route is unwrapped across the antimeridian before it is projected.
	load_map! : Sqlite.Database => MapData
	load_map! = |db| {
		has_routes = match db.query!("SELECT COUNT(*) AS n FROM sqlite_master WHERE type = 'table' AND name = 'routes'", []) {
			Ok(rs) => (List.first(rs)).map_ok(|r| r.i64("n") ?? 0).ok_or(0) > 0
			Err(_) => Bool.False
		}
		tracks = if (has_routes) route_pages!(db, -9223372036854775807, []) else Ok([])
		ts = List.map(tracks ?? [], |tr| { ..tr, coords: Geo.unwrap(tr.coords) })
		origin = match List.first(ts) {
			Ok(tr) =>
				match List.first(tr.coords) {
					Ok(c) => Geo.merc(c.lat, c.lng)
					Err(_) => { x: 0.0, y: 0.0 }
				}
			Err(_) => { x: 0.0, y: 0.0 }
		}
		routes = List.keep_oks(ts, |tr| map_line(origin, route_kind, tr.coords, tr.times).map_ok(|l| { ..l, session: tr.session }))
		err = match tracks {
			Err(e) => e
			Ok(_) => ""
		}
		gap = load_route_gap!(db)
		{
			routes,
			origin,
			fit: List.fold(routes, Geo.no_box, |b, l| Geo.union(b, l.box)),
			focus: Geo.focus(List.keep_oks(routes, |l| (List.first(l.pts)).map_ok(|p| { start: p, box: l.box }))),
			err,
			gap,
		}
	}

	# ── the street map's tile cache ────────────────────────────────────────
	# Every tile the window fetches is kept raw in map_tiles, keyed by its
	# zoom, column and row alone, beside the planet build it came from, when
	# it was fetched and when it was last used, both in seconds since 1970;
	# Tiles says why the build is not part of the key, and how the table is
	# held to its budget (Tiles.evicted), which every store enforces. The
	# window is the table's one reader and writer. It creates the table
	# before its first write, and a database without it reads as holding no
	# tile. Like the other mirror tables it holds nothing that cannot be
	# fetched again.
	tiles_ddl : Str
	tiles_ddl = "CREATE TABLE IF NOT EXISTS map_tiles (z INTEGER NOT NULL, x INTEGER NOT NULL, y INTEGER NOT NULL, build TEXT NOT NULL, fetched INTEGER NOT NULL, used INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY (z, x, y))"

	tile_read_sql : Str
	tile_read_sql = "SELECT data AS d, CAST(strftime('%s', 'now') AS INTEGER) - fetched AS age FROM map_tiles WHERE z = :z AND x = :x AND y = :y"

	tile_store_sql : Str
	tile_store_sql = "INSERT INTO map_tiles (z, x, y, build, fetched, used, data) VALUES (:z, :x, :y, :b, CAST(strftime('%s', 'now') AS INTEGER), CAST(strftime('%s', 'now') AS INTEGER), :d) ON CONFLICT (z, x, y) DO UPDATE SET build = excluded.build, fetched = excluded.fetched, used = excluded.used, data = excluded.data"

	# a read marks the tile used, but writes only when its mark is older
	# than Tiles.touch_secs, so panning over cached ground rarely writes
	tile_touch_sql : Str
	tile_touch_sql = "UPDATE map_tiles SET used = CAST(strftime('%s', 'now') AS INTEGER) WHERE z = :z AND x = :x AND y = :y AND used < CAST(strftime('%s', 'now') AS INTEGER) - :t"

	# every stored tile's size and last use; length() of a blob is read from
	# the row's header, never from the bytes
	tile_sizes_sql : Str
	tile_sizes_sql = "SELECT z AS z, x AS x, y AS y, length(data) AS n, used AS u FROM map_tiles"

	tile_drop_sql : Str
	tile_drop_sql = "DELETE FROM map_tiles WHERE z = :z AND x = :x AND y = :y"

	tile_bindings : Tiles.Key -> List({ name : Str, value : Sqlite.Value })
	tile_bindings = |k| [{ name: ":z", value: Integer(U64.to_i64_wrap(k.z)) }, { name: ":x", value: Integer(U64.to_i64_wrap(k.x)) }, { name: ":y", value: Integer(U64.to_i64_wrap(k.y)) }]

	# a cached tile's bytes and its age in seconds; a tile stored with no
	# bytes, as a 204 answer is, reads back as no bytes. A tile found is
	# marked used.
	read_tile! : Sqlite.Database, Tiles.Key => Try({ data : List(U8), age : I64 }, [Absent])
	read_tile! = |db, k| {
		found = match db.query!(tile_read_sql, tile_bindings(k)) {
			Ok(rs) =>
				match List.first(rs) {
					Ok(r) =>
						match (r.nullable_bytes("d"), r.i64("age")) {
							(Ok(Bytes(d)), Ok(a)) => Ok({ data: d, age: a })
							(Ok(Null), Ok(a)) => Ok({ data: [], age: a })
							_ => Err(Absent)
						}
					Err(_) => Err(Absent)
				}
			Err(_) => Err(Absent)
		}
		match found {
			Ok(_) => {
				_ = db.execute!(tile_touch_sql, List.append(tile_bindings(k), { name: ":t", value: Integer(Tiles.touch_secs) }))
				found
			}
			Err(_) => found
		}
	}

	# the table's columns as SQLite reports them
	tile_columns_sql : Str
	tile_columns_sql = "SELECT CAST(name AS TEXT) AS c FROM pragma_table_info('map_tiles')"

	# What brings a map_tiles of an older shape up to tiles_ddl's: a table
	# made before the cache recorded last use lacks `used`, and CREATE TABLE
	# IF NOT EXISTS leaves an existing table as it is, so the column is
	# added, every row reading as never used and so the first to go. The
	# cached tiles are kept: the column is the only difference.
	tiles_upgrade : List(Str) -> List(Str)
	tiles_upgrade = |columns| if (List.contains(columns, "used")) [] else ["ALTER TABLE map_tiles ADD COLUMN used INTEGER NOT NULL DEFAULT 0"]

	# the cache's failures, named for the athlete
	cache_err : Str, [SqliteError(Sqlite.ErrorCode, Str), ..] -> Str
	cache_err = |what, e|
		match e {
			SqliteError(_, msg) => "could not ${what}: ${msg}"
			_ => "could not ${what}"
		}

	# The table made and brought to the current shape (tiles_upgrade).
	ensure_tiles! : Sqlite.Database => Try({}, Str)
	ensure_tiles! = |db| {
		_ = db.execute!(tiles_ddl, []).map_err(|e| cache_err("make the street-map cache", e))?
		columns = match db.query!(tile_columns_sql, []) {
			Ok(rs) => List.keep_oks(rs, |r| r.str("c"))
			Err(e) => return Err(cache_err("read the street-map cache's shape", e))
		}
		var $out = Ok({})
		for sql in tiles_upgrade(columns) {
			match db.execute!(sql, []) {
				Ok(_) => {}
				Err(e) => {
					$out = Err(cache_err("update the street-map cache", e))
				}
			}
		}
		$out
	}

	# A tile stored, then the table held to its budget. A failure of either
	# is answered by name, for the map to show; its caller still draws the
	# tile, and a trim that fails leaves the table to the next store.
	store_tile! : Sqlite.Database, Tiles.Key, Str, List(U8) => Try({}, Str)
	store_tile! = |db, k, build, data| {
		ensure_tiles!(db)?
		_ = db.execute!(tile_store_sql, List.concat(tile_bindings(k), [{ name: ":b", value: String(build) }, { name: ":d", value: Bytes(data) }])).map_err(|e| cache_err("keep a street-map tile", e))?
		trim_tiles!(db, Tiles.cache_budget)
	}

	trim_tiles! : Sqlite.Database, U64 => Try({}, Str)
	trim_tiles! = |db, budget|
		match db.query!(tile_sizes_sql, []) {
			Ok(rs) => {
				rows = List.keep_oks(
					rs,
					|r| {
						z = r.i64("z")?
						x = r.i64("x")?
						y = r.i64("y")?
						n = r.i64("n")?
						u = r.i64("u")?
						Ok({ key: { z: I64.to_u64_wrap(z), x: I64.to_u64_wrap(x), y: I64.to_u64_wrap(y) }, bytes: I64.to_u64_wrap(n), used: u })
					},
				)
				var $out = Ok({})
				for k in Tiles.evicted(rows, budget) {
					match db.execute!(tile_drop_sql, tile_bindings(k)) {
						Ok(_) => {}
						Err(e) => {
							$out = Err(cache_err("trim the street-map cache", e))
						}
					}
				}
				$out
			}
			Err(e) => Err(cache_err("trim the street-map cache", e))
		}
}
# the tile cache's statements and their bindings agree: every placeholder
# each statement names is bound under its own name, the store binds the
# build and the bytes beside the key and sets the last use, the touch binds
# its interval, the key is the table's whole primary key, and the sizes
# read back carry every column the trim decodes
expect {
	names = List.map(Db.tile_bindings({ z: 14, x: 4203, y: 6088 }), |b| b.name)
	store = List.concat(names, [":b", ":d"])
	touch = List.append(names, ":t")
	placeholders = |sql| List.count_if(Str.to_utf8(sql), |c| c == ':')
	names == [":z", ":x", ":y"] and placeholders(Db.tile_read_sql) == 3 and placeholders(Db.tile_store_sql) == 5 and placeholders(Db.tile_touch_sql) == 4 and placeholders(Db.tile_drop_sql) == 3
		and List.all(names, |nm| Str.contains(Db.tile_read_sql, nm) and Str.contains(Db.tile_drop_sql, nm)) and List.all(store, |nm| Str.contains(Db.tile_store_sql, nm)) and List.all(touch, |nm| Str.contains(Db.tile_touch_sql, nm))
		and Str.contains(Db.tiles_ddl, "PRIMARY KEY (z, x, y)") and Str.contains(Db.tile_store_sql, "ON CONFLICT (z, x, y)") and Str.contains(Db.tile_store_sql, "used = excluded.used")
		and List.all(["AS z", "AS x", "AS y", "AS n", "AS u"], |a| Str.contains(Db.tile_sizes_sql, a))
}

expect Db.parse_utc_offset("-0500") == Ok(-300)
expect Db.parse_utc_offset("+0530") == Ok(330)
expect Db.parse_utc_offset("+0000") == Ok(0)
expect Db.parse_utc_offset("INVALID") == Err(BadTz)
expect Db.plain_int("330") == Ok(330)
expect Db.plain_int("-360") == Ok(-360)
expect Db.plain_int("+330") == Err(NotAnInt)
expect Db.plain_int(" 5") == Err(NotAnInt)
expect Db.plain_int("") == Err(NotAnInt)

# the upsert and its bindings agree: every placeholder the SQL names is
# bound under its own name (a named parameter left unbound binds NULL without
# an error, and two bindings of one name leave the other NULL), there
# are no more bindings than placeholders, and every column the INSERT
# names is carried into the row on conflict
expect {
	blank = { view: 0, range: 0, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "" }
	sql = Bus.focus_upsert_sql
	names = List.map(Db.focus_bindings(blank), |b| b.name)
	colons = List.count_if(Str.to_utf8(sql), |c| c == ':')
	cols = ["view", "range", "cursor_day", "trace_day", "ghost_day", "trace_id", "ghost_id", "detail_day", "sport", "family", "curve_family", "curve_short", "map_id", "weather", "sync_state", "sync_new", "layers", "pane", "week"]
	bound = List.all(names, |nm| Str.contains(sql, Str.concat(nm, ",")) or Str.contains(sql, Str.concat(nm, ")")))
	inserted = List.all(cols, |c| Str.contains(sql, " ${c},") or Str.contains(sql, " ${c})"))
	carried = List.all(cols, |c| Str.contains(sql, "${c} = excluded.${c}"))
	distinct = List.len(List.fold(names, [], |acc, nm| if (List.contains(acc, nm)) acc else List.append(acc, nm))) == List.len(names)
	bound and distinct and colons == List.len(names) and inserted and carried
}
# the engine's power-curve JSON, read one key at a time: the value that
# follows the key, stopping at the byte that ends the number, and "" for a
# key the document does not carry
expect Db.json_number("{\"cp\":243.5,\"w_prime\":21000.0}", "cp") == "243.5"
expect Db.json_number("{\"cp\":243.5,\"w_prime\":21000.0}", "w_prime") == "21000.0"
expect Db.json_number("{\"fit_r2\":-1.25e-3}", "fit_r2") == "-1.25e-3"
expect Db.json_number("{\"cp\":243.5}", "fit_points") == ""
# a key whose value is not a number yields "", never the text beside it
expect Db.json_number("{\"model\":\"power_stream\",\"cp\":9}", "model") == ""
# ...and its string twin: the text between the quotes, "" for an absent key
# or a value that is not a string
expect Db.json_string("{\"test_kind\":\"cp3-12\",\"test_date\":\"2026-11-11\"}", "test_date") == "2026-11-11"
expect Db.json_string("{\"test_kind\":\"\",\"x\":1}", "test_kind") == ""
expect Db.json_string("{\"cp\":243.5}", "cp") == "" and Db.json_string("{\"cp\":243.5}", "test_kind") == ""

# the engine's payload, as `stride project` prints it; a baseline it could
# not measure, or output that is not the payload, projects nothing
expect {
	p = Db.parse_projection("{\"schema_version\":3,\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"days_away\":4,\"ftp_known\":true,\"hypothetical\":[],\"plan_source\":\"recorded\",\"projected_from\":\"2026-11-04\",\"sessions_considered\":4,\"sessions_projected\":1,\"target_date\":\"2026-11-08\",\"tsb\":7.42}}")
	p.ok and (p.ctl - 47.92).abs() < 0.001 and (p.tsb - 7.42).abs() < 0.001 and p.considered == 4 and p.projected == 1
}
expect !(Db.parse_projection("{\"schema_version\":3,\"data\":{\"atl\":0,\"baseline_known\":false,\"ctl\":0,\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":0}}").ok)
expect !(Db.parse_projection("").ok)

# the series is read row by row, each row's own fields and flag, and the
# top-level numbers stay the payload's own although every row carries the
# same keys and the series sorts before `tsb`
expect {
	p = Db.parse_projection("{\"schema_version\":3,\"data\":{\"atl\":53.2,\"baseline_known\":true,\"ctl\":54.2,\"days_away\":3,\"ftp_known\":true,\"hypothetical\":[],\"plan_source\":\"recorded\",\"projected_from\":\"2026-11-25\",\"series\":[{\"atl\":55.35,\"ctl\":53.21,\"date\":\"2026-11-26\",\"load\":6.67,\"load_known\":true,\"load_source\":\"target\",\"tsb\":-2.14},{\"atl\":49.1,\"ctl\":52.0,\"date\":\"2026-11-27\",\"load\":0,\"load_known\":false,\"load_source\":\"none\",\"tsb\":2.9},{\"atl\":53.2,\"ctl\":54.2,\"date\":\"2026-11-28\",\"load\":81.5,\"load_known\":true,\"load_source\":\"estimate\",\"tsb\":1.0}],\"sessions_considered\":3,\"sessions_projected\":2,\"target_date\":\"2026-11-28\",\"tsb\":1.0,\"unprojected\":[{\"date\":\"2026-11-27\",\"reason\":\"no_target\",\"target_literal\":\"\"}]}}")
	near = |a, b| (a - b).abs() < 0.001
	p.ok
		and near(p.ctl, 54.2)
		and near(p.tsb, 1.0)
		and p.considered == 3
		and p.projected == 2
		and List.map(p.days, |d| d.day) == ["2026-11-26", "2026-11-27", "2026-11-28"]
		and List.map(p.days, |d| d.known) == [Bool.True, Bool.False, Bool.True]
		and List.map(p.days, |d| d.source) == ["target", "none", "estimate"]
		and List.all(List.map2(p.days, [{ c: 53.21, a: 55.35, t: -2.14, l: 6.67 }, { c: 52.0, a: 49.1, t: 2.9, l: 0.0 }, { c: 54.2, a: 53.2, t: 1.0, l: 81.5 }], |d, w| near(d.ctl, w.c) and near(d.atl, w.a) and near(d.tsb, w.t) and near(d.tss, w.l)), |ok| ok)
}

# an empty series parses to no days; a row that lost a field drops the
# whole projection rather than drawing a day of zeros, and a row with
# every number but no source drops it too
expect {
	p = Db.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[],\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":7.42}}")
	p.ok and List.is_empty(p.days) and (p.tsb - 7.42).abs() < 0.001
}
expect !(Db.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[{\"atl\":1.0,\"date\":\"2026-11-26\",\"load\":0,\"load_known\":true,\"tsb\":1.0}],\"sessions_considered\":1,\"sessions_projected\":1,\"tsb\":7.42}}").ok)
expect !(Db.parse_projection("{\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"series\":[{\"atl\":1.0,\"ctl\":2.0,\"date\":\"2026-11-26\",\"load\":0,\"load_known\":true,\"tsb\":1.0}],\"sessions_considered\":1,\"sessions_projected\":1,\"tsb\":7.42}}").ok)

# the forecast check is read from the two-week row of the payload's
# forecast_check, the other rows ignored; a check that did not run, one
# without its weeks, or a row without the errors the line states is no
# check, and the projection still reads
expect {
	row = |d, known, mae| "{\"days_out\":${d},\"fatigue_bias\":0.1,\"fatigue_mae\":3.2,\"fatigue_max\":9.5,\"fatigue_unchanged_mae\":3.0,\"fitness_bias\":-0.7,\"fitness_mae\":${mae},\"fitness_max\":6.15,\"fitness_unchanged_mae\":2.08,\"form_bias\":0.3,\"form_mae\":8.1,\"form_max\":16.5,\"form_unchanged_mae\":7.0,\"known\":${known},\"last_base\":\"2026-11-08\",\"load_sources\":{\"estimate\":2,\"habit\":109,\"none\":0,\"rest\":0,\"target\":1},\"weeks_checked\":8}"
	doc = |check| "{\"schema_version\":3,\"data\":{\"atl\":40.5,\"baseline_known\":true,\"ctl\":47.92,\"days_away\":3,${check}\"ftp_known\":true,\"series\":[],\"sessions_considered\":0,\"sessions_projected\":0,\"tsb\":7.42}}"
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
	p = Db.parse_projection(full)
	p.ok
		and (
			match p.check {
				Check(c) => c.known and c.weeks == 8 and c.days_out == 14 and c.through == "2026-11-08" and (c.mae - 2.14).abs() < 0.000001 and (c.unchanged - 2.08).abs() < 0.000001
				NoCheck => Bool.False
			}
		)
		and (
			match Db.parse_projection(short).check {
				Check(c) => !(c.known)
				NoCheck => Bool.False
			}
		)
		and none(Db.parse_projection(noweeks).check)
		and Db.parse_projection(noweeks).ok
		and none(Db.parse_projection(notrun).check)
		and none(Db.parse_projection(doc("")).check)
}

# thousands group in threes from the right, a sign stays in front, and a
# unit sits one space after the number
expect Db.grouped(0) == "0" and Db.grouped(999) == "999" and Db.grouped(1000) == "1,000" and Db.grouped(13201) == "13,201" and Db.grouped(1000000) == "1,000,000"
expect Db.grouped(-1234) == "-1,234" and Db.grouped(-999) == "-999" and Db.grouped(-9_223_372_036_854_775_807 - 1) == "-9,223,372,036,854,775,808"
expect Db.num_unit(447, "h") == "447 h" and Db.num_unit(13201, "mi") == "13,201 mi"
expect Db.trace_step(0) == 1 and Db.trace_step(800) == 1 and Db.trace_step(1599) == 1 and Db.trace_step(1600) == 2 and Db.trace_step(14349) == 17

# lifts fold per exercise in day order and every lift is kept, a lift
# logged on one day among them; the lift trained most recently leads, a
# tie goes to the lift trained on more days, then to the name
expect {
	row = |ex, d, kg| { exercise: ex, day: d, kg }
	ls = Db.lifts_from_rows([row("Curl", "2026-10-01", 9.0), row("Curl", "2026-10-08", 11.0), row("Jerk", "2026-12-08", 13.6), row("Lunge", "2026-12-08", 10.0), row("Press", "2026-10-01", 20.0), row("Row", "2026-09-01", 13.0), row("Row", "2026-09-08", 13.0), row("Row", "2026-10-08", 15.0), row("Squat", "2026-10-01", 40.0), row("Squat", "2026-10-15", 45.0)], [])
	List.map(ls, |l| l.exercise) == ["Jerk", "Lunge", "Squat", "Row", "Curl", "Press"]
		and List.map(ls, |l| List.len(l.points)) == [1, 1, 2, 3, 2, 1]
		and List.map(ls, |l| l.points) == [[{ day: "2026-12-08", kg: 13.6 }], [{ day: "2026-12-08", kg: 10.0 }], [{ day: "2026-10-01", kg: 40.0 }, { day: "2026-10-15", kg: 45.0 }], [{ day: "2026-09-01", kg: 13.0 }, { day: "2026-09-08", kg: 13.0 }, { day: "2026-10-08", kg: 15.0 }], [{ day: "2026-10-01", kg: 9.0 }, { day: "2026-10-08", kg: 11.0 }], [{ day: "2026-10-01", kg: 20.0 }]]
}
expect List.map(Db.lifts_from_rows([{ exercise: "Jerk", day: "2026-12-08", kg: 13.6 }], []), |l| l.exercise) == ["Jerk"]
# a lift's e1RM is the newest day's that gives one, read on one side's reps
# for a per-side set: the newer day's 8 a side at 30 kg (38 kg) stands over
# the older day's 5 at 35 kg, and the newest day, all past 12 reps, gives
# none
expect {
	r = |d, reps, kg, side| { exercise: "Lunge", day: d, set: { reps, weight_kg: kg, per_side: side } }
	match Db.latest_e1rm([r("2026-10-01", 5, 35.0, No), r("2026-10-08", 16, 30.0, Yes), r("2026-10-15", 15, 25.0, No)]) {
		Est(e) => (e.kg - 38.0).abs() < 0.001 and e.reps == 8 and !(e.approx)
		_ => False
	}
}
# with no day giving one: every set past 12 reps, a set whose sides are
# unknown, or no rep set at all, each its own state; a lift's own sets are
# the only ones read
expect {
	r = |ex, reps, side| { exercise: ex, day: "2026-10-01", set: { reps, weight_kg: 20.0, per_side: side } }
	ls = Db.lifts_from_rows([{ exercise: "Curl", day: "2026-10-01", kg: 20.0 }, { exercise: "Hold", day: "2026-10-01", kg: 20.0 }, { exercise: "Lunge", day: "2026-10-01", kg: 20.0 }, { exercise: "Row", day: "2026-10-01", kg: 20.0 }], [r("Curl", 15, No), r("Lunge", 26, Yes), r("Row", 8, Unknown), r("Row", 20, No)])
	List.map(ls, |l| l.e1rm) == [OverCeiling, HoldsOnly, OverCeiling, Unread]
}
# the lifts' order is strict: a rank is Same only to itself, and any two
# ranks, equal latest day and equal days included, order one way each way
expect {
	ranks = [{ days: 1, last: 20261208, at: 2 }, { days: 2, last: 20261015, at: 5 }, { days: 3, last: 20261008, at: 4 }, { days: 2, last: 20261008, at: 0 }, { days: 2, last: 20261008, at: 1 }, { days: 1, last: 20261001, at: 3 }]
	flip = |o|
		match o {
			Before => After
			After => Before
			Same => Same
		}
	List.all(
		List.map_with_index(ranks, |a, i| { a, i }),
		|x| List.all(
			List.map_with_index(ranks, |b, j| { b, j }),
			|y|
				if (x.i == y.j) Db.lift_order(x.a, y.b) == Same
				else Db.lift_order(x.a, y.b) != Same and Db.lift_order(x.a, y.b) == flip(Db.lift_order(y.b, x.a)),
		),
	)
		and List.all(List.map2(ranks, List.drop_first(ranks, 1), |a, b| Db.lift_order(a, b)), |o| o == Before)
}
expect Db.strength_head == "WeightTraining"
# the newest session with sets is shown, and the newer unlogged ones are
# named; with nothing logged the newest is shown as it is
expect {
	r = |id, d, hs| { id, day: d, name: "s${I64.to_str(id)}", has_sets: hs }
	p = Db.pick_last([r(3, "2026-11-07", Bool.False), r(2, "2026-11-04", Bool.False), r(1, "2026-11-01", Bool.True)])
	p.shown == Shown(r(1, "2026-11-01", Bool.True)) and List.map(p.newer, |u| u.day) == ["2026-11-07", "2026-11-04"]
}
expect {
	r = |id, d, hs| { id, day: d, name: "s", has_sets: hs }
	p = Db.pick_last([r(2, "2026-11-07", Bool.True), r(1, "2026-11-01", Bool.True)])
	p.shown == Shown(r(2, "2026-11-07", Bool.True)) and List.is_empty(p.newer)
}
expect {
	p = Db.pick_last([{ id: 5, day: "2026-11-07", name: "s", has_sets: Bool.False }])
	p.shown == Shown({ id: 5, day: "2026-11-07", name: "s", has_sets: Bool.False }) and List.is_empty(p.newer)
}
expect Db.pick_last([]).shown == NoneYet
# the window reads the shared rule: a set units config decides, in any case;
# unset, three whole-pound weights and twice as many as kilogram ones decide,
# and a single pound weight decides nothing
expect (Units.resolve("metric", [11.34, 22.68])).units == Metric and (Units.resolve("Imperial", [10.0, 20.0])).units == Imperial
expect (Units.resolve("", [11.3398, 22.6796, 20.4117, 10.0])).units == Imperial
expect (Units.resolve("", [10.0, 20.0, 12.5, 11.3398])).units == Metric and (Units.resolve("", [11.3398])).units == Metric

# a single coordinate makes no line. Fifty points 0.0001 degrees of latitude
# apart, about fifteen projected metres each, keep every point in the near
# list and every third, with the last, in the far list, and the box holds
# them all
expect {
	o = Geo.merc(41.88, -87.63)
	coords = List.map_with_index(List.repeat(0, 50), |_, i| { lat: 41.88 + U64.to_f64(i) * 0.0001, lng: -87.63 })
	short = match Db.map_line(o, 1, [{ lat: 41.88, lng: -87.63 }], []) {
		Ok(_) => Bool.False
		Err(TooShort) => Bool.True
	}
	match Db.map_line(o, 1, coords, []) {
		Ok(l) => short and List.len(l.pts) == 50 and List.len(l.far) == 18 and l.box.y1 > 700.0 and l.box.y0.abs() < 0.001
		Err(_) => Bool.False
	}
}

# a route's line keeps each kept point's time beside it, in both lists, and
# no speed bands; with_bands then bands each list segment by segment (a
# steady route at its own speed throughout), and a line with no times keeps
# no times and gets no bands
expect {
	o = Geo.merc(41.88, -87.63)
	coords = List.map_with_index(List.repeat(0, 50), |_, i| { lat: 41.88 + U64.to_f64(i) * 0.0001, lng: -87.63 })
	times = List.map_with_index(coords, |_, i| U64.to_f32(i) * 3.0)
	match (Db.map_line(o, Db.route_kind, coords, times), Db.map_line(o, 1, coords, [])) {
		(Ok(r), Ok(w)) => {
			b = Db.with_bands({ ..Db.no_map, routes: [r, w] })
			rb = (List.first(b.routes)) ?? w
			wb = (List.last(b.routes)) ?? r
			r.ts == times and List.len(r.fts) == List.len(r.far) and List.first(r.fts) == Ok(0.0) and List.last(r.fts) == Ok(147.0) and List.get(r.fts, 1) == Ok(9.0) and List.is_empty(r.bands) and List.is_empty(r.fbands)
				and rb.bands == List.repeat(2, List.len(r.pts) - 1) and rb.fbands == List.repeat(2, List.len(r.far) - 1) and rb.pts == r.pts
				and List.is_empty(w.ts) and List.is_empty(w.fts) and List.is_empty(wb.bands) and List.is_empty(wb.fbands)
		}
		_ => Bool.False
	}
}

# a map_tiles made before last use was recorded gains the column, its rows
# kept, and one of the current shape is left as it is; the column added is
# the one the store and the trim read
expect {
	old = ["z", "x", "y", "build", "fetched", "data"]
	up = Db.tiles_upgrade(old)
	up == ["ALTER TABLE map_tiles ADD COLUMN used INTEGER NOT NULL DEFAULT 0"] and Db.tiles_upgrade(List.append(old, "used")) == []
		and Str.contains(Db.tiles_ddl, "used INTEGER NOT NULL") and Str.contains(Db.tile_sizes_sql, "used AS u")
}

# the coach corner's read: a failed query is not an empty table, no row is
# no directive, and a row is told by its description
expect Db.bus_note_from(Err(Locked), |r| r) == Unreadable
expect Db.bus_note_from(Ok([]), |r| r) == NoDirective
expect Db.bus_note_from(Ok(["newest", "older"]), |r| r) == Note("newest")

# a directive names its view, range and cursor day; an absent field drops
# out, a view the window does not draw is named as ignored, and a directive
# naming nothing is a bare steer
expect Db.directive_text({ at: "11-12 08:14", view: 4, range: 30, cursor_day: "" }) == "11-12 08:14  ->  plan / 30d"
expect Db.directive_text({ at: "11-12 08:14", view: 0, range: -1, cursor_day: "2026-11-10" }) == "11-12 08:14  ->  form @ 2026-11-10"
expect Db.directive_text({ at: "11-12 08:14", view: 42, range: -1, cursor_day: "" }) == "11-12 08:14  ->  view 42 (ignored)"
expect Db.directive_text({ at: "11-12 08:14", view: -1, range: -1, cursor_day: "" }) == "11-12 08:14  ->  steer"

# a session's numbers line names its load as load, and adds normalized
# power only when a meter measured it
expect Db.stats_line({ secs: 3720, dist: "42.1 km", load: 85, np: 230 }) == "1 h 02  42.1 km  85 load  230 W normalized"
expect Db.stats_line({ secs: 2700, dist: "0.0 km", load: 1250, np: 0 }) == "45 min  0.0 km  1,250 load"

# a database only the window has opened holds its bus tables and no series;
# one the engine wrote holds daily_load, whatever else it holds
expect Db.unwritten([]) and Db.unwritten(["viz_capabilities", "viz_directives", "viz_focus", "viz_views", "viz_fields"]) and !(Db.unwritten(["activities", "daily_load", "viz_focus"]))

# a failed write is said in SQLite's own words when SQLite refused it, in
# printable ASCII, and in fixed words when the platform refused it first
expect Db.write_why(SqliteError(Busy, "database is locked")) == "database is locked" and Db.write_why(SqliteError(Constraint, "focus refused\u(2014)by a trigger")) == "focus refused-by a trigger"
expect Db.write_why(SqliteError(IOErr, "  ")) == "the database refused the write" and Db.write_why(PermissionDenied) == "no permission to write the database" and Db.write_why(WorkerPoolFull) == "too many database jobs at once" and Db.write_why(UnknownParameter(":e")) == "the write failed"
