import core.Fmt
import core.Load
import core.Sports
import core.Units
import core.WorkShare
import rr.Sqlite
import rr.Cmd
import Emoji
import Glyphs
import Platform

DbKit :: [].{
	# What the window's queries share: the text helpers that make engine and
	# athlete text drawable, config and the athlete's today, the units, the
	# day notes, the filled sessions several views count, and the readers of
	# the engine's JSON.

	# Human-authored text (plan details, session names, rationales) as the
	# window draws it: every character the window carries a glyph for
	# (Glyphs.drawable: ASCII, accented letters, dashes, arrows, ticks,
	# ellipses) as itself; an emoji it carries none for left out, with the
	# space that set it apart, since the words beside it say the same and a
	# question mark would say something else; and any other character as the
	# question mark the face would draw for it. So what the measure and the
	# gate read is what is drawn.
	drawn : Str -> Str
	drawn = |s|
		if List.all(Str.to_utf8(s), |c| c < 0x80) {
			s
		} else {
			# an emoji the coach panel would draw as its nearest mark, ❤ as a
			# dot, says nothing in a name; ✔ draws as the tick it is
			as_dot = |cp| cp != 0x2714 and Glyphs.stand_in(cp) != cp and Emoji.holds(cp)
			kept = List.fold(
				Glyphs.points(s),
				{ out: [], after_emoji: Bool.False },
				|acc, p|
					if p.cp == 0x20 and acc.after_emoji and (List.last(acc.out) ?? ' ') == ' ' {
						acc
					} else if p.cp < 0x80 or (Glyphs.drawable(p.cp) and !(as_dot(p.cp))) {
						{ out: List.concat(acc.out, p.bytes), after_emoji: acc.after_emoji and p.cp == 0x20 }
					} else if Emoji.emblem(p.cp) {
						{ out: acc.out, after_emoji: Bool.True }
					} else {
						{ out: List.append(acc.out, '?'), after_emoji: Bool.False }
					},
			)
			text = Str.from_utf8_lossy(kept.out)
			if (kept.after_emoji) Str.trim_end(text) else text
		}

	# A name as the window draws it: what it names, a session's sport in
	# plain words or `event` or `lift`, for a name made of emoji alone, so
	# the thing is still named. An empty name stays empty, which each view
	# words itself.
	named : Str, Str -> Str
	named = |name, what| {
		text = drawn(name)
		if (text == "" and name != "") Sports.plain_name(what) else text
	}

	expect drawn("Café — 1–10 → ✓") == "Café — 1–10 → ✓" and drawn("ride 中") == "ride ?" and drawn("plain") == "plain"
	# an emoji at the end, the start, the middle or against a word; one with
	# a skin tone, a family joined into one, a flag and a keycap
	expect drawn("Morning run 🏃") == "Morning run" and drawn("🏃 Morning run") == "Morning run" and drawn("Morning 🏃 run") == "Morning run" and drawn("Morning run🏃🚴 easy") == "Morning run easy"
	expect drawn("Run 🏃🏽‍♀️ with 👨‍👩‍👧 in 🇲🇽") == "Run with in" and drawn("5️⃣k") == "5k" and drawn("Ride 中 🚴") == "Ride ?"
	expect drawn("Ride ❤️") == "Ride" and drawn("✨ Easy ✨") == "Easy" and drawn("Done ✔️ early") == "Done ✔ early" and drawn("Done ✓ ⚡ ride") == "Done ✓ ⚡ ride"
	# spaces the athlete typed away from an emoji are theirs
	expect drawn("Café  ride") == "Café  ride" and drawn("Café ride ") == "Café ride "
	expect named("🏃🏃", "Run") == Sports.plain_name("Run") and named("🏋️", "WeightTraining") == Sports.plain_name("WeightTraining") and named("Tempo 🔥", "Run") == "Tempo" and named("", "Run") == "" and named("🏁", "event") == "event"

	# Text the window states in ASCII, the sync chip's clause and SQLite's
	# own words: the dashes and arrows mapped to the ASCII a reader expects
	# of them.
	ascii_safe : Str -> Str
	ascii_safe = |s|
		Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(s, "—", "-"), "–", "-"), "→", "->"), "←", "<-"), "✓", "ok"), "≤", "<="), "≥", ">="), "·", "-"), "…", "...")

	# the ellipsis and the em dash are the two glyphs human-authored text
	# carries most often; both map, each to the ASCII a reader expects of it
	expect ascii_safe("wait… — done") == "wait... - done"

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

	# The most recent activity that HAS detected work blocks — the only kind this
	# view can say anything about. Its id anchors both loaders below.
	# one line per day: what was actually done, for tooltips and the table,
	# each session by its name as the window draws it, its sport in plain
	# words for a name of emoji alone (named), so a day with load never
	# reads as empty. Joined against the series by DAY STRING, so a day with
	# no activity is simply absent and reads as rest.
	load_day_notes! : Sqlite.Database => List({ day : Str, note : Str })
	load_day_notes! = |db| (load_day_sessions!(db)).notes

	# The same read as two answers: each day's line (day_notes) and each
	# day's sessions with how many of them have no load yet (day_counts),
	# apart by what gives them one: `unscored` those analyze scored with no
	# load, their `load_model` empty or `none`, which a rating scores, and
	# `waiting` those with no metrics row yet, which analyze scores. The pages
	# that ask whether a session stood on a day, and whether it has a load,
	# read one query.
	DaySessions : { day : Str, sessions : I64, unscored : I64, waiting : I64 }

	load_day_sessions! : Sqlite.Database => { notes : List({ day : Str, note : Str }), counts : List(DaySessions) }
	load_day_sessions! = |db|
		match db.query!("SELECT CAST(substr(a.start_local, 1, 10) AS TEXT) AS day, CAST(COALESCE(a.name, '') AS TEXT) AS name, CAST(COALESCE(a.sport_type, '') AS TEXT) AS sport, CASE WHEN m.activity_id IS NULL THEN 2 WHEN COALESCE(m.load_model, '') IN ('', 'none') THEN 1 ELSE 0 END AS u FROM activities a LEFT JOIN activity_metrics m ON m.activity_id = a.id WHERE a.start_local >= (SELECT date(today, '-400 days') FROM series_clock) ORDER BY a.start_local, a.id", []) {
			Err(_) => { notes: [], counts: [] }
			Ok(rows) => {
				sessions = List.keep_oks(
					rows,
					|r| {
						dy = r.str("day") ? |_| "bad day"
						nm = r.str("name") ? |_| "bad name"
						sp = r.str("sport") ? |_| "bad sport"
						u = r.i64("u") ? |_| "bad flag"
						Ok({ day: dy, name: nm, sport: sp, unscored: u == 1, waiting: u == 2 })
					},
				)
				{ notes: day_notes(List.map(sessions, |s| { day: s.day, name: s.name, sport: s.sport })), counts: day_counts(sessions) }
			}
		}

	# sessions in day order folded into a count a day, with those scored
	# with no load and those not scored yet
	day_counts : List({ day : Str, name : Str, sport : Str, unscored : Bool, waiting : Bool }) -> List(DaySessions)
	day_counts = |sessions|
		List.fold(
			sessions,
			[],
			|acc, s| {
				u = if (s.unscored) 1 else 0
				w = if (s.waiting) 1 else 0
				match List.last(acc) {
					Ok(d) if d.day == s.day => (List.set(acc, List.len(acc) - 1, { ..d, sessions: d.sessions + 1, unscored: d.unscored + u, waiting: d.waiting + w })) ?? acc
					_ => List.append(acc, { day: s.day, sessions: 1, unscored: u, waiting: w })
				}
			},
		)

	expect day_counts([{ day: "2026-12-01", name: "a", sport: "Run", unscored: Bool.False, waiting: Bool.False }, { day: "2026-12-01", name: "b", sport: "Yoga", unscored: Bool.True, waiting: Bool.False }, { day: "2026-12-03", name: "c", sport: "Yoga", unscored: Bool.True, waiting: Bool.False }, { day: "2026-12-03", name: "d", sport: "Ride", unscored: Bool.False, waiting: Bool.True }])
		== [{ day: "2026-12-01", sessions: 2, unscored: 1, waiting: 0 }, { day: "2026-12-03", sessions: 2, unscored: 1, waiting: 1 }]

	# sessions in day order folded into one line a day, their drawn names
	# joined by " + ", a name that draws as nothing left out
	day_notes : List({ day : Str, name : Str, sport : Str }) -> List({ day : Str, note : Str })
	day_notes = |sessions|
		List.fold(
			sessions,
			[],
			|acc, s| {
				said = named(s.name, s.sport)
				match List.last(acc) {
					Ok(d) if d.day == s.day => if (said == "") acc else (List.set(acc, List.len(acc) - 1, { day: d.day, note: if (d.note == "") said else "${d.note} + ${said}" })) ?? acc
					_ => List.append(acc, { day: s.day, note: said })
				}
			},
		)

	expect day_notes([{ day: "2026-12-01", name: "🏃🏃", sport: "Run" }, { day: "2026-12-01", name: "Tempo 🔥", sport: "Ride" }, { day: "2026-12-02", name: "🏋️", sport: "WeightTraining" }])
		== [{ day: "2026-12-01", note: "running + Tempo" }, { day: "2026-12-02", note: "strength" }]

	# "today" for the calendar questions below (the plan strip's week, the
	# plan rows' today flag): the athlete's civil day, resolved the way the
	# CLI resolves it - config `timezone` (IANA, its offset now asked of the
	# operating system, so DST-correct; Platform.zone_offset_now!) first, then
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
		else match Platform.zone_offset_now!(runner, tz) {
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

	# a plain integer: an optional minus, then digits only, the rule the CLI
	# reads config integers by, so "+330" and " 5" are unreadable on both sides
	plain_int : Str -> Try(I64, [NotAnInt])
	plain_int = |s| {
		bytes = Str.to_utf8(s)
		digits = if (Str.starts_with(s, "-")) List.drop_first(bytes, 1) else bytes
		if (!(List.is_empty(digits)) and List.all(digits, |b| b >= 48 and b <= 57)) (I64.from_str(s).map_err(|_| NotAnInt)) else Err(NotAnInt)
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

	# The days a session with no load yet fell on, scored with none or not
	# scored yet, each once, oldest first (day_counts' days holding one), so
	# the form board's mark and its note read the query day_notes comes from.
	unloaded_days : List(DaySessions) -> List(Str)
	unloaded_days = |counts| List.keep_oks(counts, |d| if (d.unscored + d.waiting > 0) Ok(d.day) else Err(Scored))

	expect unloaded_days([{ day: "2026-12-01", sessions: 2, unscored: 1, waiting: 0 }, { day: "2026-12-02", sessions: 1, unscored: 0, waiting: 0 }, { day: "2026-12-03", sessions: 1, unscored: 0, waiting: 1 }]) == ["2026-12-01", "2026-12-03"]

	# How much of each session was work, as the engine stored it (core
	# WorkShare), for every session of a family the reader reads that holds
	# a reading or the reason it has none, oldest first: the session's id,
	# day, sport and the place it was recorded in (core Sports.place_sql).
	# The session trace shows the one on screen and the career view draws
	# each sport and place's sessions. A database that predates the columns
	# reads as none.
	Work : { id : I64, day : Str, sport : Str, place : Str, stored : WorkShare.Stored }

	works_q : Str
	works_q =
		\\SELECT a.id AS id, CAST(substr(CAST(a.start_local AS TEXT), 1, 10) AS TEXT) AS d, CAST(COALESCE(a.sport_type, '') AS TEXT) AS s,
		\\       CAST(${Sports.place_sql("a")} AS TEXT) AS pl,
		\\       COALESCE(CAST(m.work_basis AS TEXT), '') AS wb, COALESCE(CAST(m.work_reason AS TEXT), '') AS wr,
		\\       COALESCE(m.work_s, 0) AS ws, COALESCE(m.rest_s, 0) AS rs, COALESCE(m.work_longest_s, 0) AS ls,
		\\       CASE WHEN m.work_s IS NULL THEN 0 ELSE 1 END AS wt, COALESCE(m.work_err_s, 0) AS we, COALESCE(m.work_longest_err_s, 0) AS le, COALESCE(m.work_spacing_s, 0) AS sp,
		\\       CAST(COALESCE(m.work_speed, 0) AS REAL) AS v, CASE WHEN m.work_speed IS NULL THEN 0 ELSE 1 END AS vk,
		\\       CAST(COALESCE(m.work_watts, 0) AS REAL) AS w, CASE WHEN m.work_watts IS NULL THEN 0 ELSE 1 END AS wk,
		\\       CAST(COALESCE(m.work_hr, 0) AS REAL) AS h, CASE WHEN m.work_hr IS NULL THEN 0 ELSE 1 END AS hk
		\\FROM activities a JOIN activity_metrics m ON m.activity_id = a.id
		\\WHERE a.sport_family IN (${WorkShare.read_families_sql}) AND (m.work_basis IS NOT NULL OR m.work_reason IS NOT NULL)
		\\ORDER BY a.start_local, a.id

	load_works! : Sqlite.Database => List(Work)
	load_works! = |db|
		match db.query!(works_q, []) {
			Err(_) => []
			Ok(rows) => List.keep_oks(rows, work_row)
		}

	work_row : Sqlite.Row -> Try(Work, Str)
	work_row = |r| {
		id = r.i64("id") ? |_| "bad id"
		day = r.str("d") ? |_| "bad day"
		sport = r.str("s") ? |_| "bad sport"
		place = r.str("pl") ? |_| "bad place"
		basis = r.str("wb") ? |_| "bad basis"
		reason = r.str("wr") ? |_| "bad reason"
		working_s = r.i64("ws") ? |_| "bad work"
		resting_s = r.i64("rs") ? |_| "bad rest"
		longest_s = r.i64("ls") ? |_| "bad longest"
		told = r.i64("wt") ? |_| "bad told"
		err_s = r.i64("we") ? |_| "bad error"
		longest_err_s = r.i64("le") ? |_| "bad longest error"
		spacing_s = r.i64("sp") ? |_| "bad spacing"
		speed = r.f64("v") ? |_| "bad speed"
		speed_k = r.i64("vk") ? |_| "bad speed flag"
		watts = r.f64("w") ? |_| "bad watts"
		watts_k = r.i64("wk") ? |_| "bad watts flag"
		hr = r.f64("h") ? |_| "bad heart rate"
		hr_k = r.i64("hk") ? |_| "bad heart rate flag"
		Ok({ id, day, sport, place, stored: { basis, reason, share_known: told == 1, working_s, resting_s, longest_s, err_s, longest_err_s, spacing_s, speed, speed_known: speed_k == 1, watts, watts_known: watts_k == 1, hr, hr_known: hr_k == 1 } })
	}

	# the reading of one session, if it holds one
	work_of : List(Work), I64 -> Try(Work, [NoReading])
	work_of = |works, id| List.find_first(works, |w| w.id == id).map_err(|_| NoReading)

	# Where the engine started fitness and fatigue when it seeded them (ADR
	# 0029): the seed, the history's first day and the days from it to the
	# series' today. A start from zero, a database no engine has judged, or a
	# failed read is the zero seed, which no view labels.
	Seed : { seed : F64, first : Str, age : I64 }

	load_seed! : Sqlite.Database => Seed
	load_seed! = |db|
		match db.query!("SELECT CAST(seed AS REAL) AS v, CAST(first_day AS TEXT) AS d, CAST(julianday((SELECT today FROM series_clock)) - julianday(first_day) AS INTEGER) AS a FROM load_start WHERE start = 'seeded' LIMIT 1", []) {
			Ok([r, ..]) =>
				match (r.f64("v"), r.str("d"), r.i64("a")) {
					(Ok(v), Ok(d), Ok(a)) => { seed: v, first: d, age: a }
					_ => { seed: 0.0, first: "", age: 0 }
				}

			_ => { seed: 0.0, first: "", age: 0 }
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

	# a day's note from load_day_notes!, or the honest default
	note_for : List({ day : Str, note : Str }), Str -> Str
	note_for = |notes, dy|
		List.fold(notes, "rest day", |acc, x| if (x.day == dy) x.note else acc)

	# whether the day held a session: load_day_notes! lists every day an
	# activity sits on, scored or not
	held : List({ day : Str, note : Str }), Str -> Bool
	held = |notes, dy| List.any(notes, |x| x.day == dy and x.note != not_yet)

	# today's note while nothing is recorded on it: the day is not over, so
	# it is no rest day yet
	not_yet : Str
	not_yet = "nothing yet today"

	# the notes with today's, the series' last day, where no session sits
	with_today : List({ day : Str, note : Str }), Str -> List({ day : Str, note : Str })
	with_today = |notes, today| if (today == "" or List.any(notes, |x| x.day == today)) notes else List.append(notes, { day: today, note: not_yet })

	# a day's load as its row and its card write it: load_text, and "-" on a
	# today with nothing recorded yet
	load_cell : List({ day : Str, note : Str }), Str, F32 -> Str
	load_cell = |notes, dy, tss| if (note_for(notes, dy) == not_yet) "-" else load_text(tss, held(notes, dy))

	expect {
		notes = with_today([{ day: "2026-11-28", note: "Run session 1" }], "2026-11-30")
		note_for(notes, "2026-11-30") == not_yet and !(held(notes, "2026-11-30")) and load_cell(notes, "2026-11-30", 0.0) == "-"
			and note_for(notes, "2026-11-29") == "rest day" and load_cell(notes, "2026-11-29", 0.0) == "rest"
			and with_today(notes, "2026-11-28") == notes
	}

	expect held([{ day: "2026-11-28", note: "Run session 1" }], "2026-11-28") and !(held([{ day: "2026-11-28", note: "Run session 1" }], "2026-11-29"))

	# A name longer than 52 bytes is cut to at most 48 and MARKED: Strava
	# names are unbounded free text, the header draws the name right-aligned
	# on the same line as the subtitle, so an uncapped name overruns it at
	# narrow widths, and a bare cut reads as a complete name that is wrong.
	# The cut falls on a code point boundary, so no character is split. A
	# byte count over-counts a character past ASCII, which is cut harder
	# than its display width requires: the bound holds for every input,
	# which is the property the layout needs.
	cap_name : Str -> Str
	cap_name = |s| {
		b = Str.to_utf8(s)
		if List.len(b) > 52 {
			starts = |i| ((List.get(b, i)) ?? 0) < 0x80 or ((List.get(b, i)) ?? 0) >= 0xC0
			cut = List.fold(List.map_with_index(List.repeat(0.U8, 48), |_, i| i + 1), 0, |at, i| if (starts(i)) i else at)
			Str.concat(Str.from_utf8_lossy(List.take_first(b, cut)), "..")
		} else {
			s
		}
	}

	expect {
		cap_name("short") == "short"
			# 52 exactly passes untouched: the cap marks only what it shortens
			and cap_name(Str.repeat("a", 52)) == Str.repeat("a", 52)
			and cap_name(Str.repeat("a", 53)) == Str.concat(Str.repeat("a", 48), "..")
			# the marker fits INSIDE the bound rather than pushing past it
			and Str.count_utf8_bytes(cap_name(Str.repeat("a", 200))) == 50
			# and a cut that would land mid-character falls before it
			and cap_name(Str.concat("a", Str.repeat("é", 26))) == Str.concat(Str.concat("a", Str.repeat("é", 23)), "..")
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

	# The objects of a JSON array, each as its own text, from the text that
	# follows the array's `[` to the `]` that closes it. Braces and brackets
	# inside a string, as a planned session's target can hold, close nothing.
	json_rows : Str -> List(Str)
	json_rows = |rest| {
		read = List.fold(
			Str.to_utf8(rest),
			{ rows: [], cur: [], depth: 0.U64, text: Bool.False, esc: Bool.False, done: Bool.False },
			|a, b|
				if a.done {
					a
				} else if a.text {
					{ ..a, cur: List.append(a.cur, b), esc: b == 92 and !(a.esc), text: a.esc or b != 34 }
				} else if b == 93 and a.depth == 0 {
					{ ..a, done: Bool.True }
				} else if b == 123 {
					{ ..a, cur: List.append(a.cur, b), depth: a.depth + 1 }
				} else if b == 125 and a.depth <= 1 {
					{ ..a, rows: List.append(a.rows, Str.from_utf8_lossy(List.append(a.cur, b))), cur: [], depth: 0 }
				} else if b == 125 {
					{ ..a, cur: List.append(a.cur, b), depth: a.depth - 1 }
				} else if a.depth == 0 {
					a
				} else {
					{ ..a, cur: List.append(a.cur, b), text: b == 34 }
				},
		)
		if (read.done) read.rows else []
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

	# the engine's reason a curve's threshold is absent and what sets one, as
	# its `<prefix>_reason` and `<prefix>_next` say them, apart and in the
	# characters the window draws, commands still marked (stepped); both ""
	# when it gave no reason
	engine_why : Str, Str -> { why : Str, next : Str }
	engine_why = |out, prefix| {
		why = stepped(json_string(out, "${prefix}_reason"))
		{ why, next: if (Str.is_empty(why)) "" else stepped(json_string(out, "${prefix}_next")) }
	}

	# Engine text as the window draws it: the backticks that mark a command
	# in a terminal dropped, a control character a space, and every other
	# character as `drawn` has it.
	plain : Str -> Str
	plain = |s| stepped(Str.replace_each(s, "`", ""))

	# Engine text that names a step, read with its commands still marked, so
	# the view says the step for a coach or a terminal (core Say.step), which
	# drops the marks: a control character a space, and every other character
	# as `drawn` has it.
	stepped : Str -> Str
	stepped = |s| Str.from_utf8_lossy(List.map(Str.to_utf8(drawn(s)), |b| if (b < 32) ' ' else b))

	# an engine's clause as a sentence that stands alone: plain, its first
	# letter upper-cased, ending in a full stop; "" stays ""
	sentence : Str -> Str
	sentence = |s| {
		t = Str.trim(plain(s))
		up = match Str.to_utf8(t) {
			[b, .. as rest] if b >= 'a' and b <= 'z' => Str.from_utf8_lossy(List.prepend(rest, b - 32))
			_ => t
		}
		if (Str.is_empty(up) or Str.ends_with(up, ".")) up else "${up}."
	}
}

# a threshold's reason and what sets it reach the window with the commands
# still marked, for the view to say for a coach or a terminal, and an
# engine's clause stands as a sentence of its own
expect DbKit.engine_why("{\"ftp_reason\":\"no ride holds one\",\"ftp_next\":\"a marked test: `stride mark <id> ftp20`\"}", "ftp") == { why: "no ride holds one", next: "a marked test: `stride mark <id> ftp20`" }
	and DbKit.engine_why("{\"ftp_reason\":\"\",\"ftp_next\":\"x\"}", "ftp") == { why: "", next: "" }
expect DbKit.sentence("2 steady walking sessions carry `heart rate`") == "2 steady walking sessions carry heart rate." and DbKit.sentence("Done.") == "Done." and DbKit.sentence("") == ""

expect DbKit.plain_int("330") == Ok(330)
expect DbKit.plain_int("-360") == Ok(-360)
expect DbKit.plain_int("+330") == Err(NotAnInt)
expect DbKit.plain_int(" 5") == Err(NotAnInt)
expect DbKit.plain_int("") == Err(NotAnInt)

# the engine's power-curve JSON, read one key at a time: the value that
# follows the key, stopping at the byte that ends the number, and "" for a
# key the document does not carry
expect DbKit.json_number("{\"cp\":243.5,\"w_prime\":21000.0}", "cp") == "243.5"
expect DbKit.json_number("{\"cp\":243.5,\"w_prime\":21000.0}", "w_prime") == "21000.0"
expect DbKit.json_number("{\"fit_r2\":-1.25e-3}", "fit_r2") == "-1.25e-3"
expect DbKit.json_number("{\"cp\":243.5}", "fit_points") == ""
# a key whose value is not a number yields "", never the text beside it
expect DbKit.json_number("{\"model\":\"power_stream\",\"cp\":9}", "model") == ""
# ...and its string twin: the text between the quotes, "" for an absent key
# or a value that is not a string
expect DbKit.json_string("{\"test_kind\":\"cp3-12\",\"test_date\":\"2026-11-11\"}", "test_date") == "2026-11-11"
expect DbKit.json_string("{\"test_kind\":\"\",\"x\":1}", "test_kind") == ""
expect DbKit.json_string("{\"cp\":243.5}", "cp") == "" and DbKit.json_string("{\"cp\":243.5}", "test_kind") == ""

# thousands group in threes from the right, a sign stays in front, and a
# unit sits one space after the number
expect DbKit.grouped(0) == "0" and DbKit.grouped(999) == "999" and DbKit.grouped(1000) == "1,000" and DbKit.grouped(13201) == "13,201" and DbKit.grouped(1000000) == "1,000,000"
expect DbKit.grouped(-1234) == "-1,234" and DbKit.grouped(-999) == "-999" and DbKit.grouped(-9_223_372_036_854_775_807 - 1) == "-9,223,372,036,854,775,808"
expect DbKit.num_unit(447, "h") == "447 h" and DbKit.num_unit(13201, "mi") == "13,201 mi"

# the window reads the shared rule: a set units config decides, in any case;
# unset, three whole-pound weights and twice as many as kilogram ones decide,
# and a single pound weight decides nothing
expect (Units.resolve("metric", [11.34, 22.68])).units == Metric and (Units.resolve("Imperial", [10.0, 20.0])).units == Imperial
expect (Units.resolve("", [11.3398, 22.6796, 20.4117, 10.0])).units == Imperial
expect (Units.resolve("", [10.0, 20.0, 12.5, 11.3398])).units == Metric and (Units.resolve("", [11.3398])).units == Metric

# a database only the window has opened holds its bus tables and no series;
# one the engine wrote holds daily_load, whatever else it holds
expect DbKit.unwritten([]) and DbKit.unwritten(["viz_capabilities", "viz_directives", "viz_focus", "viz_views", "viz_fields"]) and !(DbKit.unwritten(["activities", "daily_load", "viz_focus"]))
