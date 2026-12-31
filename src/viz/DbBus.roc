import core.Bus
import rr.Sqlite
import DbKit

DbBus :: [].{
	# The coach-window bus (ADR 0015) and the writes that must land whole.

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
	# three tables are rewritten wholesale after every model load - they
	# always describe the build that last ran - and the CLI serves them
	# read-only, treating their absence as "the window never ran against
	# this database". coach_panel says whether the window offers the coach
	# panel (core Bus.coach_offered): on, the window lays the coach beside
	# the views on Ctrl+` and on a directive naming the panel's number. The
	# rewrite is one transaction, so a reader sees the last build's tables
	# or this one's, never a mix.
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
	Directive : { id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str, place : I64, map_id : I64, lift : Str, mistake : Str, form : Str, muscle : Str, exercise : Str }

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
						sg = match r.str("sg") {
							Ok(x) => x
							Err(_) => ""
						}
						pl = match r.i64("pl") {
							Ok(x) => x
							Err(_) => -1
						}
						mp = match r.i64("mp") {
							Ok(x) => x
							Err(_) => -1
						}
						lf = match r.str("lf") {
							Ok(x) => x
							Err(_) => ""
						}
						mk = r.str("mk") ?? ""
						fo = r.str("fo") ?? ""
						mu = r.str("mu") ?? ""
						ex = r.str("ex") ?? ""
						if (id < 0) None
						else {
							# older unconsumed rows are closed as superseded; the
							# winning row stays PENDING until the frame that applies
							# it reports back - a crash between read and apply
							# leaves it retryable instead of silently lost
							_ = db.execute!(Bus.supersede_sql, [{ name: ":id", value: Integer(id) }])
							Some({ id, view: v, range: rg, cursor_day: cd, trace_day: td, ghost_day: gd, trace_id: ti, ghost_id: gi, capture: cp, family: fm, short: sh, layers: ly, pane: pn, setting: sg, place: pl, map_id: mp, lift: lf, mistake: mk, form: fo, muscle: mu, exercise: ex })
						}
					}
				}
			}
		}
	}

	# the note on a directive the window holds, written only when it is not
	# the one standing, so a held directive polled again writes nothing
	note_held! : Sqlite.Database, I64, Str => {}
	note_held! = |db, id, note| {
		standing = match db.query!(Bus.held_note_sql, [{ name: ":id", value: Integer(id) }]) {
			Ok(rs) => (List.first(rs)).map_ok(|r| r.str("hn") ?? "") ?? note
			Err(_) => note
		}
		if standing != note {
			_ = db.execute!(Bus.hold_sql, [{ name: ":e", value: String(note) }, { name: ":id", value: Integer(id) }])
			{}
		} else {
			{}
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
	Focus : { view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, detail_day : Str, sport : Str, family : Str, curve_family : Str, curve_short : I64, map_id : I64, weather : Str, sync_state : Str, sync_new : I64, layers : Str, pane : Str, week : Str, setting : Str, text_size : I64, place : Str, places : Str, lift : Str, demo : Str, demo_mistake : Str, demo_form : Str, demo_muscle : Str, demo_why : Str }

	# every placeholder the upsert names, bound from the row
	focus_bindings : Focus -> List({ name : Str, value : Sqlite.Value })
	focus_bindings = |f| [{ name: ":v", value: Integer(f.view) }, { name: ":rg", value: Integer(f.range) }, { name: ":cd", value: String(f.cursor_day) }, { name: ":td", value: String(f.trace_day) }, { name: ":gd", value: String(f.ghost_day) }, { name: ":ti", value: Integer(f.trace_id) }, { name: ":gi", value: Integer(f.ghost_id) }, { name: ":dd", value: String(f.detail_day) }, { name: ":sp", value: String(f.sport) }, { name: ":fm", value: String(f.family) }, { name: ":cf", value: String(f.curve_family) }, { name: ":cs", value: Integer(f.curve_short) }, { name: ":mi", value: Integer(f.map_id) }, { name: ":wx", value: String(f.weather) }, { name: ":ss", value: String(f.sync_state) }, { name: ":sn", value: Integer(f.sync_new) }, { name: ":ly", value: String(f.layers) }, { name: ":pn", value: String(f.pane) }, { name: ":wk", value: String(f.week) }, { name: ":sg", value: String(f.setting) }, { name: ":ts", value: Integer(f.text_size) }, { name: ":pc", value: String(f.place) }, { name: ":pa", value: String(f.places) }, { name: ":lf", value: String(f.lift) }, { name: ":dm", value: String(f.demo) }, { name: ":dk", value: String(f.demo_mistake) }, { name: ":df", value: String(f.demo_form) }, { name: ":du", value: String(f.demo_muscle) }, { name: ":dw", value: String(f.demo_why) }]

	# a failed write in words: SQLite's own message for a refusal it names
	# (a lock reads "database is locked"), printable ASCII, and fixed words
	# for the refusals the platform makes before SQLite runs
	write_why : Sqlite.ExecuteError -> Str
	write_why = |err|
		match err {
			SqliteError(_, msg) => {
				m = Str.trim(DbKit.ascii_safe(msg))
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

	# The coach corner's state: no directive has ever been written, the
	# newest one described, or a read of the bus that failed. Only the first
	# draws nothing; a failed read is not an empty table. A directive is what
	# the coach did, as the words after "the coach", and when: its local
	# time, and its day where that is not today; either is "" where unknown.
	NoteText : { what : Str, day : Str, time : Str }
	BusNote : [NoDirective, Note(NoteText), Unreadable]

	# the newest-row read the corner makes, over any row type: a failed query
	# is Unreadable, no row is NoDirective, a row is its description
	bus_note_from : Try(List(r), e), (r -> NoteText) -> BusNote
	bus_note_from = |res, describe|
		match res {
			Err(_) => Unreadable
			Ok(rows) => match List.first(rows) {
				Err(_) => NoDirective
				Ok(r) => Note(describe(r))
			}
		}

	# a YYYY-MM-DD day as month-day, any other text as it is
	month_day : Str -> Str
	month_day = |day| if (Str.count_utf8_bytes(day) == 10) Str.from_utf8_lossy(List.drop_first(Str.to_utf8(day), 5)) else day

	# one directive told as the corner tells it: the view it opened, by the
	# name its tab carries, the days it showed and the day it put the cursor
	# on, and when it was written. View -1 and range -1 are absent fields; a
	# view the window does not draw is named as one it does not draw, and a
	# directive naming no view steered the window.
	directive_text : { day : Str, time : Str, view : I64, range : I64, cursor_day : Str } -> NoteText
	directive_text = |d| {
		v = d.view
		vn = if (v == 0) "form" else if (v == 1) "power" else if (v == 2) "trace" else if (v == 3) "the plan's log" else if (v == 4) "plan" else if (v == 5) "the plan's year" else if (v == 6) "weeks" else if (v == 7) "weeks' load" else if (v == 8) "career" else if (v == 9) "lifts" else if (v == 10) "map" else if (v == 11) "the map's heat" else if (v == 12) "the map's play" else if (v == 14) "health" else if (v == 15) "settings" else ""
		range = if (d.range > 0) " over ${I64.to_str(d.range)} days" else ""
		# the day the coach pointed at, month-day as the line's own day reads
		cursor = if (d.cursor_day != "") " for ${month_day(d.cursor_day)}" else ""
		what =
			if (vn != "") "opened ${vn}${range}${cursor}"
			else if (v >= 0) "asked for view ${I64.to_str(v)}, which the window does not draw"
			else "steered the window${range}${cursor}"
		{ what, day: d.day, time: d.time }
	}

	# the coach corner: the newest directive (consumed or not), with its
	# time in the athlete's zone (DbKit.today_mod!) and, where it is not the
	# athlete's today, its day
	load_bus_note! : Sqlite.Database, Str => BusNote
	load_bus_note! = |db, today_mod| {
		ensure_bus!(db)
		bus_note_from(
			db.query!("SELECT CAST(CASE WHEN date(created_at, '${today_mod}') = date('now', '${today_mod}') THEN '' ELSE COALESCE(strftime('%m-%d', created_at, '${today_mod}'), '') END AS TEXT) AS dy, CAST(COALESCE(strftime('%H:%M', created_at, '${today_mod}'), '') AS TEXT) AS tm, CAST(COALESCE(view, -1) AS INTEGER) AS v, CAST(COALESCE(range, -1) AS INTEGER) AS rg, CAST(COALESCE(cursor_day, '') AS TEXT) AS cd FROM viz_directives ORDER BY id DESC LIMIT 1", []),
			|r| {
				day = match r.str("dy") {
					Ok(x) => x
					Err(_) => ""
				}
				time = match r.str("tm") {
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
				directive_text({ day, time, view, range, cursor_day })
			},
		)
	}

	step! : Sqlite.Database, Str, List(Sqlite.Binding) => Try({}, [WriteFailed(Str)])
	step! = |db, sql, binds|
		match db.execute!(sql, binds) {
			Ok(_) => Ok({})
			Err(e) => Err(WriteFailed(write_why(e)))
		}
}

# the upsert and its bindings agree: every placeholder the SQL names is
# bound under its own name (a named parameter left unbound binds NULL without
# an error, and two bindings of one name leave the other NULL), there
# are no more bindings than placeholders, and every column the INSERT
# names is carried into the row on conflict
expect {
	blank = { view: 0, range: 0, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "", setting: "", text_size: -1, place: "", places: "", lift: "", demo: "", demo_mistake: "", demo_form: "", demo_muscle: "", demo_why: "" }
	sql = Bus.focus_upsert_sql
	names = List.map(DbBus.focus_bindings(blank), |b| b.name)
	colons = List.count_if(Str.to_utf8(sql), |c| c == ':')
	cols = ["view", "range", "cursor_day", "trace_day", "ghost_day", "trace_id", "ghost_id", "detail_day", "sport", "family", "curve_family", "curve_short", "map_id", "weather", "sync_state", "sync_new", "layers", "pane", "week", "setting", "text_size", "place", "places", "lift", "demo", "demo_mistake", "demo_form", "demo_muscle", "demo_why"]
	bound = List.all(names, |nm| Str.contains(sql, Str.concat(nm, ",")) or Str.contains(sql, Str.concat(nm, ")")))
	inserted = List.all(cols, |c| Str.contains(sql, " ${c},") or Str.contains(sql, " ${c})"))
	carried = List.all(cols, |c| Str.contains(sql, "${c} = excluded.${c}"))
	distinct = List.len(List.fold(names, [], |acc, nm| if (List.contains(acc, nm)) acc else List.append(acc, nm))) == List.len(names)
	bound and distinct and colons == List.len(names) and inserted and carried
}

# the coach corner's read: a failed query is not an empty table, no row is
# no directive, and a row is told by its description
expect DbBus.bus_note_from(Err(Locked), |r| { what: r, day: "", time: "" }) == Unreadable
expect DbBus.bus_note_from(Ok([]), |r| { what: r, day: "", time: "" }) == NoDirective
expect DbBus.bus_note_from(Ok(["newest", "older"]), |r| { what: r, day: "", time: "" }) == Note({ what: "newest", day: "", time: "" })

# a directive names its view by its tab, its days and its cursor day; an
# absent field drops out, a view the window does not draw is said as such,
# and a directive naming no view steered the window
expect DbBus.directive_text({ day: "11-12", time: "08:14", view: 4, range: 30, cursor_day: "" }) == { what: "opened plan over 30 days", day: "11-12", time: "08:14" }
expect (DbBus.directive_text({ day: "", time: "08:14", view: 0, range: -1, cursor_day: "2026-11-10" })).what == "opened form for 11-10"
expect (DbBus.directive_text({ day: "", time: "08:14", view: 42, range: -1, cursor_day: "" })).what == "asked for view 42, which the window does not draw"
expect (DbBus.directive_text({ day: "", time: "", view: -1, range: -1, cursor_day: "" })).what == "steered the window"

# a failed write is said in SQLite's own words when SQLite refused it, in
# printable ASCII, and in fixed words when the platform refused it first
expect DbBus.write_why(SqliteError(Busy, "database is locked")) == "database is locked" and DbBus.write_why(SqliteError(Constraint, "focus refused\u(2014)by a trigger")) == "focus refused-by a trigger"
expect DbBus.write_why(SqliteError(IOErr, "  ")) == "the database refused the write" and DbBus.write_why(PermissionDenied) == "no permission to write the database" and DbBus.write_why(WorkerPoolFull) == "too many database jobs at once" and DbBus.write_why(UnknownParameter(":e")) == "the write failed"
