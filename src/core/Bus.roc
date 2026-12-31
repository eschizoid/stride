# stride-core: the viz bus's lifecycle as SQL, stated once.
#
# Two binaries execute this contract - the window, which polls it at least
# once a second for as long as it runs, and the CLI, whose `stride viz
# tick` runs one poll-and-mark cycle against a database without a window so
# the lifecycle can be tested where no window can open. Each binary binds
# its own platform's Sqlite; the statements, the constants and the sentinel
# arithmetic live here so the two can never disagree about what a
# directive's life is. ADR 0017 puts cross-surface READ semantics in views;
# the lifecycle is writes, and a view cannot hold an UPDATE, so its one
# definition is a pure module both import.
import Sports

Bus :: [].{
	# the freshness window the poll enforces and the number the window
	# publishes both read this, so the published contract cannot drift from
	# the enforced one
	stale_secs : I64
	stale_secs = 600

	# the focus row's liveness window: the window rewrites the row on change
	# and on a heartbeat every focus_beat_secs, so a row older than this was
	# written by a window no longer running. Three missed heartbeats, so one
	# slow frame cannot read as death.
	focus_stale_secs : I64
	focus_stale_secs = 90

	focus_beat_secs : I64
	focus_beat_secs = 30

	# The migration, in order. Every statement is safe to repeat: CREATE and
	# INDEX carry IF NOT EXISTS, and an ALTER on a column that already exists
	# fails and is discarded by the executor, by design. The LAST statement
	# creates viz_focus_error, and the sentinel below counts that table as
	# proof the whole list ran - so a new statement joins at the END and the
	# sentinel moves to it, or an existing database never gains it.
	ddl : List(Str)
	ddl = [
		"CREATE TABLE IF NOT EXISTS viz_directives (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL DEFAULT (datetime('now')), view INTEGER, range INTEGER, cursor_day TEXT, trace_day TEXT, ghost_day TEXT, consumed INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', error TEXT, applied_at TEXT)",
		# the poll runs at least once a second for as long as a window is
		# open: a partial index keeps the pending lookup flat no matter how
		# much consumed history accrues
		"CREATE INDEX IF NOT EXISTS viz_directives_pending ON viz_directives (id) WHERE consumed = 0",
		"ALTER TABLE viz_directives ADD COLUMN ghost_day TEXT",
		"ALTER TABLE viz_directives ADD COLUMN status TEXT NOT NULL DEFAULT 'pending'",
		"ALTER TABLE viz_directives ADD COLUMN error TEXT",
		"ALTER TABLE viz_directives ADD COLUMN applied_at TEXT",
		# a session named by activity id rather than by day: a day can carry
		# two stream-bearing sessions and name only one of them
		"ALTER TABLE viz_directives ADD COLUMN trace_id INTEGER",
		"ALTER TABLE viz_directives ADD COLUMN ghost_id INTEGER",
		# rows consumed before the lifecycle existed default to 'pending',
		# which contradicts consumed = 1 on read-back; their outcome is unknowable
		"UPDATE viz_directives SET status = 'unknown' WHERE consumed = 1 AND status = 'pending'",
		"CREATE TABLE IF NOT EXISTS viz_focus (id INTEGER PRIMARY KEY CHECK (id = 1), updated_at TEXT NOT NULL, view INTEGER NOT NULL, range INTEGER NOT NULL, cursor_day TEXT, trace_day TEXT, ghost_day TEXT)",
		"ALTER TABLE viz_focus ADD COLUMN ghost_day TEXT",
		"ALTER TABLE viz_focus ADD COLUMN trace_id INTEGER",
		"ALTER TABLE viz_focus ADD COLUMN ghost_id INTEGER",
		# a capture asked for through the bus (png, webm_start, webm_stop) and
		# the file the window wrote for it, reported with the terminal status
		"ALTER TABLE viz_directives ADD COLUMN capture TEXT",
		"ALTER TABLE viz_directives ADD COLUMN result TEXT",
		# what the athlete is looking at beyond the session: the table's open
		# panel day, the trace's sport filter, the career view's family
		"ALTER TABLE viz_focus ADD COLUMN detail_day TEXT",
		"ALTER TABLE viz_focus ADD COLUMN sport TEXT",
		"ALTER TABLE viz_focus ADD COLUMN family TEXT",
		# the power view's curve family: asked for by a directive, reported in
		# the focus row
		"ALTER TABLE viz_directives ADD COLUMN family TEXT",
		"ALTER TABLE viz_focus ADD COLUMN curve_family TEXT",
		# the short-rung columns: a directive's `short` and the focus row's
		# curve_short. The power view folds no rungs, so a `short` is refused
		# by name and curve_short stays NULL; the columns stay so an earlier
		# window or coach reading them still meets the shape it knows
		"ALTER TABLE viz_directives ADD COLUMN short INTEGER",
		"ALTER TABLE viz_focus ADD COLUMN curve_short INTEGER",
		# the session whose route the map's card is up for, by activity id
		"ALTER TABLE viz_focus ADD COLUMN map_id INTEGER",
		# what the plan view's weather column says for today: the sky, the
		# high and low, rain and wind as drawn, or why it shows no forecast
		"ALTER TABLE viz_focus ADD COLUMN weather TEXT",
		# the window's own sync of Strava data: what it is doing now, one
		# of sync_states, and how many new activities its last finished run
		# brought
		"ALTER TABLE viz_focus ADD COLUMN sync_state TEXT",
		"ALTER TABLE viz_focus ADD COLUMN sync_new INTEGER",
		# the trace's layers: asked for by a directive, reported in the
		# focus row, in the words layers_text writes
		"ALTER TABLE viz_directives ADD COLUMN layers TEXT",
		"ALTER TABLE viz_focus ADD COLUMN layers TEXT",
		# the side of the window with the keyboard while the coach panel is
		# open: asked for by a directive, reported in the focus row
		"ALTER TABLE viz_directives ADD COLUMN pane TEXT",
		"ALTER TABLE viz_focus ADD COLUMN pane TEXT",
		# the week picked on the weeks tab, by its Monday, reported in the
		# focus row while that tab shows
		"ALTER TABLE viz_focus ADD COLUMN week TEXT",
		# the settings view: a directive names a setting to select or to
		# write through the engine, and the focus row names the selected
		# setting, its value and what became of its last write
		"ALTER TABLE viz_directives ADD COLUMN setting TEXT",
		"ALTER TABLE viz_focus ADD COLUMN setting TEXT",
		# the text size the athlete asked for with Control and minus, equals
		# or 0, as a percent; the window may draw smaller when it is too
		# small to fit that size
		"ALTER TABLE viz_focus ADD COLUMN text_size INTEGER",
		# the map's places: a directive opens the map on a place, by its index
		# in the focus row's places, or on one session's route; the focus row
		# names the open place and every place, each as the map's row writes it
		"ALTER TABLE viz_directives ADD COLUMN place INTEGER",
		"ALTER TABLE viz_directives ADD COLUMN map_id INTEGER",
		"ALTER TABLE viz_focus ADD COLUMN place TEXT",
		"ALTER TABLE viz_focus ADD COLUMN places TEXT",
		# the lifts tab's lift: a directive opens the tab on one lift, by its name
		# as the athlete logged it, and the focus row names the lift open on it
		"ALTER TABLE viz_directives ADD COLUMN lift TEXT",
		"ALTER TABLE viz_focus ADD COLUMN lift TEXT",
		# the open lift's movement: a directive shows one of its mistakes, in
		# the wrong form or the right, or one of its muscles, and the focus row
		# names the exercise the body does, the mistake and form in view, the
		# muscle picked, or why no movement shows
		"ALTER TABLE viz_directives ADD COLUMN mistake TEXT",
		"ALTER TABLE viz_directives ADD COLUMN form TEXT",
		"ALTER TABLE viz_directives ADD COLUMN muscle TEXT",
		"ALTER TABLE viz_focus ADD COLUMN demo TEXT",
		"ALTER TABLE viz_focus ADD COLUMN demo_mistake TEXT",
		"ALTER TABLE viz_focus ADD COLUMN demo_form TEXT",
		"ALTER TABLE viz_focus ADD COLUMN demo_muscle TEXT",
		"ALTER TABLE viz_focus ADD COLUMN demo_why TEXT",
		# the exercise a directive opens on the lifts tab, by its id in the
		# library, whether or not the athlete logged it
		"ALTER TABLE viz_directives ADD COLUMN exercise TEXT",
		# the coach's last picks for an ask: the ask, the day it was made and
		# what the coach left out, one row, and the picks in the coach's order,
		# each an exercise of the library with the coach's reason. A new set
		# replaces the last in place; the window shows them and the coach
		# reads them back
		"CREATE TABLE IF NOT EXISTS viz_ask (id INTEGER PRIMARY KEY CHECK (id = 1), asked TEXT NOT NULL, asked_on TEXT NOT NULL, left_out TEXT NOT NULL)",
		"CREATE TABLE IF NOT EXISTS viz_picks (ord INTEGER PRIMARY KEY, exercise TEXT NOT NULL, reason TEXT NOT NULL)",
		# the window's last failed focus write, in a table of its own: the
		# write that failed may be the focus row's, so the record of it
		# cannot live in that row
		"CREATE TABLE IF NOT EXISTS viz_focus_error (id INTEGER PRIMARY KEY CHECK (id = 1), failed_at TEXT NOT NULL, error TEXT NOT NULL)",
	]

	# The every-second fast path: one read of the catalog, no schema lock.
	# Counts the four objects, then the appended COLUMNS it names on
	# each table as the catalog structures them - not as text in their
	# CREATE statements, which a comment or a renamed column could satisfy
	# without the column existing. Only a database that ran the whole list
	# to its last statement reaches sentinel_present; any older column set
	# re-enters the DDL. A table that does not exist contributes nothing.
	sentinel_sql : Str
	sentinel_sql = "SELECT (SELECT count(*) FROM sqlite_master WHERE name IN ('viz_directives', 'viz_focus', 'viz_directives_pending', 'viz_ask', 'viz_picks', 'viz_focus_error')) + (SELECT count(*) FROM pragma_table_info('viz_directives') WHERE name IN ('ghost_day', 'ghost_id', 'capture', 'result', 'family', 'short', 'layers', 'pane', 'setting', 'place', 'map_id', 'lift', 'mistake', 'form', 'muscle', 'exercise')) + (SELECT count(*) FROM pragma_table_info('viz_focus') WHERE name IN ('ghost_day', 'ghost_id', 'detail_day', 'sport', 'family', 'curve_family', 'curve_short', 'map_id', 'weather', 'sync_state', 'sync_new', 'layers', 'pane', 'week', 'setting', 'text_size', 'place', 'places', 'lift', 'demo', 'demo_mistake', 'demo_form', 'demo_muscle', 'demo_why')) AS c"

	# 6 objects (viz_directives, viz_focus, viz_directives_pending,
	# viz_focus_error, viz_ask, viz_picks) + ghost_day, ghost_id, capture,
	# result, family, short, layers, pane, setting, place, map_id, lift,
	# mistake, form, muscle and exercise on viz_directives (16) + ghost_day, ghost_id, detail_day, sport,
	# family, curve_family, curve_short, map_id, weather, sync_state,
	# sync_new, layers, pane, week, setting, text_size, place, places, lift,
	# demo, demo_mistake, demo_form, demo_muscle and demo_why on viz_focus
	# (24)
	sentinel_present : I64
	sentinel_present = 46

	# the coach's last picks as both apps read them: the ask's one row, and
	# the picks in the coach's order
	picks_ask_sql : Str
	picks_ask_sql = "SELECT CAST(asked AS TEXT) AS ask_text, CAST(asked_on AS TEXT) AS ask_day, CAST(left_out AS TEXT) AS ask_left FROM viz_ask WHERE id = 1"

	picks_rows_sql : Str
	picks_rows_sql = "SELECT CAST(exercise AS TEXT) AS pick_id, CAST(reason AS TEXT) AS pick_reason FROM viz_picks ORDER BY ord"

	# the whole set in one statement, so a store landing between two reads
	# never pairs one set's ask with another's picks: a row per pick in the
	# coach's order, each with the ask, or one row with no pick for a set of
	# none, and no row when no set is stored
	picks_set_sql : Str
	picks_set_sql = "SELECT CAST(a.asked AS TEXT) AS set_ask, CAST(a.asked_on AS TEXT) AS set_day, CAST(a.left_out AS TEXT) AS set_left, CAST(COALESCE(p.exercise, '') AS TEXT) AS set_pick, CAST(COALESCE(p.reason, '') AS TEXT) AS set_reason FROM viz_ask a LEFT JOIN viz_picks p ON 1 = 1 WHERE a.id = 1 ORDER BY p.ord"

	# a read gates the writes: a zero-row UPDATE still takes the write lock
	has_pending_sql : Str
	has_pending_sql = "SELECT EXISTS(SELECT 1 FROM viz_directives WHERE consumed = 0) AS e"

	# a directive written while no window was open must not seize the one
	# that eventually launches: anything past the freshness window closes as
	# stale, applied by nobody, after any note the window left on it (one it
	# held while the athlete typed says so). winner_sql refuses stale rows
	# independently, so one slipping past this sweep is labelled late but
	# never applied.
	stale_sweep_sql : Str
	stale_sweep_sql = "UPDATE viz_directives SET consumed = 1, status = 'stale', error = COALESCE(NULLIF(error, '') || '; ', '') || 'older than ' || ${stale_secs.to_str()} || ' seconds when read' WHERE consumed = 0 AND created_at < datetime('now', '-${stale_secs.to_str()} seconds')"

	# the newest fresh unconsumed row; -1 and '' stand for NULL (field not set)
	winner_sql : Str
	winner_sql = "SELECT id, COALESCE(view, -1) AS v, COALESCE(range, -1) AS rg, CAST(COALESCE(cursor_day, '') AS TEXT) AS cd, CAST(COALESCE(trace_day, '') AS TEXT) AS td, CAST(COALESCE(ghost_day, '') AS TEXT) AS gd, COALESCE(trace_id, -1) AS ti, COALESCE(ghost_id, -1) AS gi, CAST(COALESCE(family, '') AS TEXT) AS fm, COALESCE(short, -1) AS sh, CAST(COALESCE(capture, '') AS TEXT) AS cp, CAST(COALESCE(layers, '') AS TEXT) AS ly, CAST(COALESCE(pane, '') AS TEXT) AS pn, CAST(COALESCE(setting, '') AS TEXT) AS sg, COALESCE(place, -1) AS pl, COALESCE(map_id, -1) AS mp, CAST(COALESCE(lift, '') AS TEXT) AS lf, CAST(COALESCE(mistake, '') AS TEXT) AS mk, CAST(COALESCE(form, '') AS TEXT) AS fo, CAST(COALESCE(muscle, '') AS TEXT) AS mu, CAST(COALESCE(exercise, '') AS TEXT) AS ex FROM viz_directives WHERE consumed = 0 AND created_at >= datetime('now', '-${stale_secs.to_str()} seconds') ORDER BY id DESC LIMIT 1"

	# older unconsumed rows close as superseded; the winner stays PENDING
	# until the frame that applies it reports back through mark_sql, so a
	# crash between read and apply leaves it retryable within the window
	# the note a window leaves on a directive it holds, read first so a held
	# directive polled again writes nothing when the note stands
	held_note_sql : Str
	held_note_sql = "SELECT CAST(COALESCE(error, '') AS TEXT) AS hn FROM viz_directives WHERE id = :id AND consumed = 0"

	hold_sql : Str
	hold_sql = "UPDATE viz_directives SET error = :e WHERE id = :id AND consumed = 0"

	supersede_sql : Str
	supersede_sql = "UPDATE viz_directives SET consumed = 1, status = 'superseded' WHERE id < :id AND consumed = 0"

	# the terminal outcome, written by whoever applied the directive; :e
	# carries the refused fields, '' when every field was honoured, :r the
	# file a capture produced ('' when none), and the WHERE keeps a row
	# already closed by a later sweep from being reopened
	mark_sql : Str
	mark_sql = "UPDATE viz_directives SET consumed = 1, status = :st, error = NULLIF(:e, ''), result = NULLIF(:r, ''), applied_at = datetime('now') WHERE id = :id AND consumed = 0"

	# the same mark, returning the id it closed: a statement that returns no
	# row matched nothing, which means another executor closed the winner
	# between this one's select and its mark. An executor whose payload
	# reports the outcome reads this form, since a plain execute cannot tell
	# one row changed from none; the window, which reports nothing and polls
	# again, runs the plain form.
	mark_returning_sql : Str
	mark_returning_sql = Str.concat(mark_sql, " RETURNING id")

	mark_status : Str -> Str
	mark_status = |refused| if (refused == "") "applied" else "applied_partial"

	# the days a directive's range may name: the form board's and the power
	# view's windows
	range_days : List(I64)
	range_days = [30, 60, 90]

	# the refusal a range earns: -1 (NULL) asks for no change, a day count
	# range_days names passes, anything else is named with the vocabulary
	range_refusal : I64 -> Str
	range_refusal = |r| if (r == -1 or List.contains(range_days, r)) "" else "range ${r.to_str()} not ${Str.join_with(List.map(range_days, |d| d.to_str()), "/")}"

	# what a directive may ask the window to capture: a PNG of the current
	# view, or the start and the stop of a WebM recording of it; '' asks for
	# nothing
	capture_kinds : List(Str)
	capture_kinds = ["png", "webm_start", "webm_stop"]

	# the refusal a capture value earns before any window judges it: '' and
	# the three kinds pass, anything else is named with the vocabulary
	capture_refusal : Str -> Str
	capture_refusal = |c| if (c == "" or List.contains(capture_kinds, c)) "" else "capture ${c} not png/webm_start/webm_stop"

	# The curve a directive's `family` names: a sport family's head
	# ('Ride', 'Rowing', 'Run', ...) asks for that family's POWER curve, and
	# 'pace:' followed by a sport_type ('pace:Run', 'pace:Swim') asks for that
	# sport's SPEED curve. Speed is keyed by the exact sport type because
	# critical speed is fitted per sport: a pool swim and an open-water swim
	# do not share a speed model. Only the families whose speed is their
	# effort take a pace curve - a ride's speed follows the terrain. Either
	# may end in '@' and a setting of its sport (Sports.settings: 'Ride@indoor',
	# 'pace:Run@treadmill', 'Rowing@water'), the curve of that setting alone.
	pace_prefix : Str
	pace_prefix = "pace:"

	CurveKey : [Power(Str), Pace(Str)]

	curve_key : Str -> CurveKey
	curve_key = |k| {
		b = curve_base(k)
		if (Str.starts_with(b, pace_prefix)) Pace(Str.drop_prefix(b, pace_prefix))
		else Power(b)
	}

	# a curve key without its setting
	curve_base : Str -> Str
	curve_base = |k| (List.first(Str.split_on(k, "@"))).ok_or(k)

	# the setting a curve key names, "" for every setting
	curve_setting : Str -> Str
	curve_setting = |k|
		match Str.split_on(k, "@") {
			[_, s] => s
			_ => ""
		}

	# a curve key at a setting, its base alone for ""
	with_setting : Str, Str -> Str
	with_setting = |k, s| if (Str.is_empty(s)) curve_base(k) else "${curve_base(k)}@${s}"

	# the settings a curve key's sport can be at: a pace key's sport type's
	# (Sports.type_settings), a power key's family's, the rows on the water's
	# being the rowing family's
	key_settings : Str -> List(Str)
	key_settings = |k|
		match curve_key(k) {
			Pace(sp) => Sports.type_settings(sp)
			Power(fam) => Sports.settings(Sports.population_family(fam))
		}

	pace_key : Str -> Str
	pace_key = |sport_type| Str.concat(pace_prefix, sport_type)

	# the family heads Sports names, and the sport types of the families
	# Sports reads effort as pace for (Sports.pace_target_families). A
	# cycling type is never among them: a ride's speed follows the terrain.
	family_heads : List(Str)
	family_heads = List.keep_oks(Sports.families, |f| List.first(f.sports))

	# the power populations a power curve can be drawn for: every family head,
	# and the rows on the water, a population of their own (Sports.on_water_population)
	power_populations : List(Str)
	power_populations = List.append(family_heads, Sports.on_water_population)

	pace_sport_types : List(Str)
	pace_sport_types = List.keep_if(List.join(List.map(Sports.families, |f| f.sports)), |s| List.contains(Sports.pace_target_families, Sports.canonical(s)))

	# the refusal a directive's family earns before any window judges it:
	# '' asks for no change, a family head or a pace key over a pace sport
	# passes, anything else is named with the vocabulary. Whether the
	# athlete has data for a valid key is the window's judgement, since only
	# it holds the data
	family_refusal : Str -> Str
	family_refusal = |f|
		if (f == "") ""
		else if (!(Str.is_empty(curve_setting(f))) and !(List.contains(key_settings(f), curve_setting(f)))) "family ${f} names no setting of its sport (${Str.join_with(key_settings(f), ", ")})"
		else match curve_key(f) {
			Power(fam) => if (List.contains(power_populations, fam)) "" else "family ${f} not a sport family or pace:<sport>"
			Pace(sp) => if (List.contains(pace_sport_types, sp)) "" else "family ${f} not a pace sport"
		}

	# the refusal a directive's `short` earns: -1 (NULL) asks for nothing; the
	# power view shows no rungs under 5 minutes to fold or show, so any
	# value is refused by name
	short_refusal : I64 -> Str
	short_refusal = |v| if (v == -1) "" else "short ${v.to_str()} refused: the power view shows no duration under 5 minutes"

	focus_upsert_sql : Str
	focus_upsert_sql = "INSERT INTO viz_focus (id, updated_at, view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, detail_day, sport, family, curve_family, curve_short, map_id, weather, sync_state, sync_new, layers, pane, week, setting, text_size, place, places, lift, demo, demo_mistake, demo_form, demo_muscle, demo_why) VALUES (1, datetime('now'), :v, :rg, NULLIF(:cd, ''), NULLIF(:td, ''), NULLIF(:gd, ''), NULLIF(:ti, -1), NULLIF(:gi, -1), NULLIF(:dd, ''), NULLIF(:sp, ''), NULLIF(:fm, ''), NULLIF(:cf, ''), NULLIF(:cs, -1), NULLIF(:mi, -1), NULLIF(:wx, ''), NULLIF(:ss, ''), :sn, NULLIF(:ly, ''), NULLIF(:pn, ''), NULLIF(:wk, ''), NULLIF(:sg, ''), :ts, NULLIF(:pc, ''), NULLIF(:pa, ''), NULLIF(:lf, ''), NULLIF(:dm, ''), NULLIF(:dk, ''), NULLIF(:df, ''), NULLIF(:du, ''), NULLIF(:dw, '')) ON CONFLICT(id) DO UPDATE SET updated_at = excluded.updated_at, view = excluded.view, range = excluded.range, cursor_day = excluded.cursor_day, trace_day = excluded.trace_day, ghost_day = excluded.ghost_day, trace_id = excluded.trace_id, ghost_id = excluded.ghost_id, detail_day = excluded.detail_day, sport = excluded.sport, family = excluded.family, curve_family = excluded.curve_family, curve_short = excluded.curve_short, map_id = excluded.map_id, weather = excluded.weather, sync_state = excluded.sync_state, sync_new = excluded.sync_new, layers = excluded.layers, pane = excluded.pane, week = excluded.week, setting = excluded.setting, text_size = excluded.text_size, place = excluded.place, places = excluded.places, lift = excluded.lift, demo = excluded.demo, demo_mistake = excluded.demo_mistake, demo_form = excluded.demo_form, demo_muscle = excluded.demo_muscle, demo_why = excluded.demo_why"

	# ── the trace's layers ───────────────────────────────────────────────
	# The trace draws its primary signal always and three layers the
	# athlete turns on and off: the detected blocks shaded behind it, and
	# heart rate or W' balance on the axis at the plot's right, beside power
	# or pace. The right axis reads one scale, so heart rate and W' balance
	# are never on together. One spelling serves the directive that sets
	# them, the focus row that reports them and the config row that keeps
	# them across launches: the layers on, in the order layer_words names
	# them and joined by commas, or "none".
	Layers : { blocks : Bool, hr : Bool, wbal : Bool }

	# what a trace shows before the athlete has chosen: the blocks, and
	# nothing on the right axis
	default_layers : Layers
	default_layers = { blocks: Bool.True, hr: Bool.False, wbal: Bool.False }

	layer_words : List(Str)
	layer_words = ["blocks", "heart_rate", "w_prime_balance"]

	no_layers : Str
	no_layers = "none"

	layers_text : Layers -> Str
	layers_text = |l| {
		on = List.keep_oks([(l.blocks, "blocks"), (l.hr, "heart_rate"), (l.wbal, "w_prime_balance")], |p| if (p.0) Ok(p.1) else Err(Off))
		if (List.is_empty(on)) no_layers else Str.join_with(on, ",")
	}

	# The layers a text names, set exactly: every layer it names is on and
	# every other off. A word outside layer_words, a word named twice, an
	# empty item, "none" beside a layer, or heart rate beside W' balance
	# reads as nothing.
	layers_of : Str -> Try(Layers, [Unread])
	layers_of = |s|
		if (s == no_layers) Ok({ blocks: Bool.False, hr: Bool.False, wbal: Bool.False })
		else {
			words = Str.split_on(s, ",")
			known = List.all(words, |w| List.contains(layer_words, w))
			once = List.all(layer_words, |w| List.count_if(words, |x| x == w) <= 1)
			l = { blocks: List.contains(words, "blocks"), hr: List.contains(words, "heart_rate"), wbal: List.contains(words, "w_prime_balance") }
			if (known and once and !(List.is_empty(words)) and !(l.hr and l.wbal)) Ok(l) else Err(Unread)
		}

	# the layers with heart rate or W' balance turned on, the other turned
	# off, since the two share the right axis; any other change is as asked
	with_right : Layers, [Hr, Wbal] -> Layers
	with_right = |l, which|
		match which {
			Hr => if (l.hr) l else { ..l, hr: Bool.True, wbal: Bool.False }
			Wbal => if (l.wbal) l else { ..l, wbal: Bool.True, hr: Bool.False }
		}

	# the refusal a directive's layers earn: '' asks for no change, a text
	# layers_of reads passes, anything else is named with the vocabulary
	layers_refusal : Str -> Str
	layers_refusal = |s|
		if (s == "") ""
		else match layers_of(s) {
			Ok(_) => ""
			Err(_) => "layers ${s} not a comma list of blocks/heart_rate/w_prime_balance with at most one of heart_rate and w_prime_balance, or none"
		}

	# ── the window's own state ─────────────────────────────────────────
	# The window keeps its layout in viz_state, a table of keys and values
	# it creates. A save that fails leaves its reason and the time under
	# two keys of their own, which `stride viz` serves, until a later save
	# succeeds.
	state_error_key : Str
	state_error_key = "coach_save_error"

	state_error_at_key : Str
	state_error_at_key = "coach_save_error_at"

	state_error_record_sql : Str
	state_error_record_sql = "INSERT OR REPLACE INTO viz_state (key, value) VALUES ('${state_error_key}', :e), ('${state_error_at_key}', datetime('now'))"

	state_error_clear_sql : Str
	state_error_clear_sql = "DELETE FROM viz_state WHERE key IN ('${state_error_key}', '${state_error_at_key}')"

	state_error_read_sql : Str
	state_error_read_sql = "SELECT CAST(COALESCE((SELECT value FROM viz_state WHERE key = '${state_error_key}'), '') AS TEXT) AS se, CAST(COALESCE((SELECT value FROM viz_state WHERE key = '${state_error_at_key}'), '') AS TEXT) AS sa"

	# ── the coach panel's keyboard ──────────────────────────────────────
	# A directive may give the keyboard to one side of the window while the
	# coach panel is open: coach or views. '' asks for no change; anything
	# else is refused by name with the vocabulary.
	pane_words : List(Str)
	pane_words = ["coach", "views"]

	pane_refusal : Str -> Str
	pane_refusal = |s| if (s == "" or List.contains(pane_words, s)) "" else "pane ${s} not coach or views"

	# ── the lifts tab's lift ─────────────────────────────────────────────
	# A directive names a lift by its name as the athlete logged it: the
	# logged name it spells exactly, else, case and the spaces around it
	# aside, the first logged name that reads the same, so of two names that
	# differ only in case each is reached by its own spelling. A name that reads as no logged lift's is unknown, and
	# the refusal names up to three logged lifts whose names hold it, so a
	# coach that wrote part of a name learns the whole one. The CLI judges
	# a name before it writes the row and the window judges it again
	# against the lifts it holds, both by this rule.
	lift_named : List(Str), Str -> Try(Str, [Unknown(List(Str))])
	lift_named = |names, asked| {
		want = folded_name(asked)
		match List.find_first(names, |n| n == asked) {
			Ok(n) => Ok(n)
			Err(_) =>
				match List.find_first(names, |n| folded_name(n) == want) {
					Ok(n) => Ok(n)
					Err(_) => Err(Unknown(List.take_first(List.keep_if(names, |n| Str.contains(folded_name(n), want)), 3)))
				}
		}
	}

	# a lift's name as the rule compares it: trimmed, ASCII letters lower
	folded_name : Str -> Str
	folded_name = |s| Str.with_ascii_lowercased(Str.trim(s))

	# ── the movement's mistake ───────────────────────────────────────────
	# A directive may show one of the open lift's mistakes, by its label or
	# its id as the demo catalogue has it, in the wrong form or the right;
	# the form is wrong unless the directive says right, and a form with no
	# mistake shows nothing, so it is refused. The window judges the mistake
	# against the lift's movement, which only it holds.
	form_words : List(Str)
	form_words = ["wrong", "right"]

	form_refusal : Str, Str -> Str
	form_refusal = |form, mistake|
		if (form == "") ""
		else if (!(List.contains(form_words, form))) "form ${form} not wrong or right"
		else if (mistake == "") "form ${form} names no mistake: give mistake= too"
		else ""

	# the refusal a directive's lift earns against the lifts on record: ''
	# asks for no change, a name lift_named finds passes, and anything else
	# is named, with the near names when some hold it
	lift_refusal : List(Str), Str -> Str
	lift_refusal = |names, asked|
		if (asked == "") ""
		else match lift_named(names, asked) {
			Ok(_) => ""
			Err(Unknown([])) => if (List.is_empty(names)) "lift ${asked}: no lift is logged yet" else "lift ${asked} is not a lift on record"
			Err(Unknown(near)) => "lift ${asked} is not a lift on record; names that hold it: ${Str.join_with(near, ", ")}"
		}

	# The config key the window keeps the layers in, so a choice outlasts
	# the session and the launch. Absent or unreadable reads as
	# default_layers.
	layers_key : Str
	layers_key = "trace_layers"

	layers_stored : Str -> Layers
	layers_stored = |s| (layers_of(s)) ?? default_layers

	# ── the coach panel's flag ────────────────────────────────────────────
	# Whether the window offers the coach panel: its button on the title
	# row, its key and a directive naming it. `stride config set
	# coach_panel on` offers it whatever is installed, and `off` never
	# does. Unset, which nothing stores, offers it when the window finds a
	# coaching agent on its PATH (Claude Code, Codex or Antigravity) and
	# not otherwise. A value the window cannot read, or one it does not
	# know, offers nothing, so an athlete's `off` is never read as unset.
	# Offered is not opened: the panel stays closed, and no agent starts,
	# until the athlete opens it.
	coach_key : Str
	coach_key = "coach_panel"

	coach_values : List(Str)
	coach_values = ["on", "off"]

	CoachSetting : [On, Off, Unset]

	# the setting as read: Ok("") when config holds none, Err when the read
	# failed
	coach_setting : Try(Str, Str) -> CoachSetting
	coach_setting = |read|
		match read {
			Ok("on") => On
			Ok("") => Unset
			_ => Off
		}

	# whether the panel is offered, given the setting and whether the window
	# found an agent (false until its search has answered)
	coach_offered : CoachSetting, Bool -> Bool
	coach_offered = |setting, found|
		match setting {
			On => Bool.True
			Off => Bool.False
			Unset => found
		}

	# what unset means, in the words every surface that names the default
	# uses: `stride config`, the settings view and the docs
	coach_default_text : Str
	coach_default_text = "on when the window finds Claude Code, Codex or Antigravity, off when it finds none"

	# ── the coach panel's agent ───────────────────────────────────────────
	# The program the coach panel runs, as `stride config set coach_agent`
	# keeps it: Claude Code (`claude`), Codex (`codex`), Antigravity (`agy`)
	# or the system shell (`shell`). Absent, the window runs whichever of
	# the three agents it finds on the PATH, Claude Code first, then Codex,
	# and the shell when it finds none.
	agent_key : Str
	agent_key = "coach_agent"

	agent_values : List(Str)
	agent_values = ["claude", "codex", "agy", "shell"]

	# ── what the coach's commands are told after an update ────────────────
	# The window starts the coach's agent with the skill file it hands the
	# coach, that skill's mark and the marker file in the coach's folder,
	# which holds the mark of the skill the agent's conversation last read,
	# in these variables; every stride command the agent runs inherits them,
	# and the engine reads them to say once per update that the instructions
	# changed (cli Output.coach_notice!). Beside the marker, the file named
	# by notice_suffix holds the mark a notice stands for and when it first
	# stood; a fresh conversation removes it.
	coach_skill_var : Str
	coach_skill_var = "STRIDE_COACH_SKILL"

	coach_mark_var : Str
	coach_mark_var = "STRIDE_COACH_MARK"

	coach_marker_var : Str
	coach_marker_var = "STRIDE_COACH_MARKER"

	notice_suffix : Str
	notice_suffix = ".notice"

	# ── whether the coach picks up its last conversation ──────────────────
	# `stride config set coach_resume off` starts each coach with a new
	# conversation. Only "off" does: absent, "on" or unreadable, the panel
	# resumes the coach folder's last conversation, so a value the window
	# cannot read never loses one.
	resume_key : Str
	resume_key = "coach_resume"

	resume_values : List(Str)
	resume_values = ["on", "off"]

	resume_on : Try(Str, Str) -> Bool
	resume_on = |read| read != Ok("off")

	# what the focus row's sync_state says, the window's own run of `stride
	# sync`: idle (none run since the window opened), running, synced (the
	# run finished; sync_new counts the new activities it brought), limited
	# (Strava's 15-minute read limit stopped it), daily_limited (the daily
	# one did), not_authenticated (no Strava login), already_running
	# (another sync held the database) and failed (anything else)
	sync_states : List(Str)
	sync_states = ["idle", "running", "synced", "limited", "daily_limited", "not_authenticated", "already_running", "failed"]

	focus_clear_sql : Str
	focus_clear_sql = "DELETE FROM viz_focus WHERE id = 1"

	# The record of a focus write that failed: one row, the words the window
	# has for the failure and when the record landed. A reader judges it
	# against the focus row: a record stamped at or after the row's
	# updated_at is current, an older one was overtaken by a write that
	# landed. Both stamps are datetime('now') text on the database's one
	# clock, so they compare as text; within one second the order is
	# unknown, which the window settles by deleting the record when a write
	# lands after one it recorded.
	focus_error_record_sql : Str
	focus_error_record_sql = "INSERT INTO viz_focus_error (id, failed_at, error) VALUES (1, datetime('now'), :e) ON CONFLICT(id) DO UPDATE SET failed_at = excluded.failed_at, error = excluded.error"

	# what a reader serves: the record and whether it is current, 1 when it
	# was stamped at or after the focus row's updated_at or there is no row,
	# 0 when a write landed since. A table with no record reads no row.
	focus_error_read_sql : Str
	focus_error_read_sql = "SELECT CAST(e.error AS TEXT) AS we, CAST(e.failed_at AS TEXT) AS wa, CAST(CASE WHEN f.updated_at IS NULL OR e.failed_at >= f.updated_at THEN 1 ELSE 0 END AS INTEGER) AS wc FROM viz_focus_error e LEFT JOIN viz_focus f ON f.id = 1 WHERE e.id = 1"

	# deletes the record: a write that lands after a failure the window
	# recorded, and the window quitting by ESC, which takes the record
	# before the row since with no row left a record would read as current
	focus_error_clear_sql : Str
	focus_error_clear_sql = "DELETE FROM viz_focus_error WHERE id = 1"
}

# the sentinel's proof is the migration's last statement: it CREATES
# viz_focus_error. A statement appended after it would never be counted, so
# this holds the two together.
expect {
	last = match List.last(Bus.ddl) {
		Ok(s) => s
		Err(_) => ""
	}
	Str.starts_with(last, "CREATE TABLE IF NOT EXISTS viz_focus_error (") and Str.contains(Bus.sentinel_sql, "'viz_focus_error')")
}

# the sentinel reads the catalog's column structure for both tables, not
# the text of a CREATE statement, and its target is the six objects plus
# the columns it names on each table: sixteen on viz_directives,
# twenty-four on viz_focus, each one a column some migration appended, named in the list
# of the table it belongs to
expect {
	parts = Str.split_on(Bus.sentinel_sql, "pragma_table_info('viz_focus')")
	directives_part = match List.first(parts) {
		Ok(p) => p
		Err(_) => ""
	}
	focus_part = match List.last(parts) {
		Ok(p) => p
		Err(_) => ""
	}
	Str.contains(directives_part, "pragma_table_info('viz_directives')")
		and List.len(parts) == 2
		and Bus.sentinel_present == 6 + 16 + 24
		and List.all(["'ghost_day'", "'ghost_id'", "'capture'", "'result'", "'family'", "'short'", "'layers'", "'pane'", "'setting'", "'place'", "'map_id'", "'lift'", "'mistake'", "'form'", "'muscle'", "'exercise'"], |c| Str.contains(directives_part, c))
		and List.all(["'ghost_day'", "'ghost_id'", "'detail_day'", "'sport'", "'family'", "'curve_family'", "'curve_short'", "'map_id'", "'weather'", "'sync_state'", "'sync_new'", "'layers'", "'pane'", "'week'", "'setting'", "'text_size'", "'place'", "'places'", "'lift'", "'demo'", "'demo_mistake'", "'demo_form'", "'demo_muscle'", "'demo_why'"], |c| Str.contains(focus_part, c))
		and Str.contains(Bus.winner_sql, "AS sg, COALESCE(place, -1) AS pl, COALESCE(map_id, -1) AS mp, CAST(COALESCE(lift, '') AS TEXT) AS lf, CAST(COALESCE(mistake, '') AS TEXT) AS mk, CAST(COALESCE(form, '') AS TEXT) AS fo, CAST(COALESCE(muscle, '') AS TEXT) AS mu, CAST(COALESCE(exercise, '') AS TEXT) AS ex FROM") and Str.contains(Bus.focus_upsert_sql, "setting = excluded.setting")
		and Str.contains(Bus.focus_upsert_sql, "text_size = excluded.text_size, place = excluded.place, places = excluded.places, lift = excluded.lift, demo = excluded.demo, demo_mistake = excluded.demo_mistake, demo_form = excluded.demo_form, demo_muscle = excluded.demo_muscle, demo_why = excluded.demo_why") and !Str.contains(directives_part, "'text_size'")
		and !Str.contains(focus_part, "'capture'") and !Str.contains(directives_part, "'sport'")
}

# the sweep and the winner enforce the one published window
expect Str.contains(Bus.stale_sweep_sql, "-600 seconds") and Str.contains(Bus.winner_sql, "-600 seconds")

# the returning form is the mark and nothing else, so the two executors
# close a row by one statement
expect Bus.mark_returning_sql == Str.concat(Bus.mark_sql, " RETURNING id")

expect Bus.mark_status("") == "applied"
expect Bus.mark_status("trace_day 2026-01-01 not in the picker") == "applied_partial"

# the mark carries the capture's file beside the refusal, and the winner
# reads what was asked for
expect Str.contains(Bus.mark_sql, "result = NULLIF(:r, '')") and Str.contains(Bus.winner_sql, "AS cp, ")

# the range vocabulary: nothing asked, the three windows, and anything else
# refused in the window's words
expect Bus.range_refusal(-1) == "" and List.all(Bus.range_days, |d| Bus.range_refusal(d) == "") and Bus.range_refusal(45) == "range 45 not 30/60/90" and Bus.range_refusal(0) == "range 0 not 30/60/90"

# the capture vocabulary: nothing asked, the three kinds, and a misspelling
expect Bus.capture_refusal("") == "" and Bus.capture_refusal("png") == "" and Bus.capture_refusal("webm_start") == "" and Bus.capture_refusal("webm_stop") == ""
expect Bus.capture_refusal("gif") == "capture gif not png/webm_start/webm_stop"

# the family vocabulary: nothing asked, any family head, a pace key over a
# pace sport, and anything else refused by name; the winner reads what was
# asked for
expect Bus.family_refusal("RowingOnWater") == "" and Bus.family_refusal("rowingonwater") == "family rowingonwater not a sport family or pace:<sport>"
expect Bus.family_refusal("") == "" and Bus.family_refusal("Ride") == "" and Bus.family_refusal("Rowing") == "" and Bus.family_refusal("Run") == "" and Bus.family_refusal("Swim") == ""
expect Bus.family_refusal("pace:Run") == "" and Bus.family_refusal("pace:OpenWaterSwim") == "" and Bus.family_refusal("pace:VirtualRow") == "" and Bus.family_refusal("pace:Hike") == ""
expect Bus.family_refusal("Bike") == "family Bike not a sport family or pace:<sport>" and Bus.family_refusal("GravelRide") == "family GravelRide not a sport family or pace:<sport>"
expect Bus.family_refusal("pace:Ride") == "family pace:Ride not a pace sport" and Bus.family_refusal("pace:") == "family pace: not a pace sport"
# no cycling type takes a pace curve, whatever its name
expect List.all(Sports.family("bike"), |s| Bus.family_refusal(Bus.pace_key(s)) == "family pace:${s} not a pace sport")
expect Bus.curve_key("pace:Swim") == Pace("Swim") and Bus.curve_key("Ride") == Power("Ride") and Bus.pace_key("Run") == "pace:Run"
expect Bus.curve_key("pace:Run@treadmill") == Pace("Run") and Bus.curve_setting("pace:Run@treadmill") == "treadmill" and Bus.curve_setting("Ride") == "" and Bus.curve_base("Ride@indoor") == "Ride" and Bus.with_setting("Ride@indoor", "outdoor") == "Ride@outdoor" and Bus.with_setting("Ride@indoor", "") == "Ride"
expect Bus.family_refusal("Ride@indoor") == "" and Bus.family_refusal("Rowing@water") == "" and Bus.family_refusal("pace:Swim@open water") == "" and Bus.family_refusal("pace:VirtualRun@treadmill") == "" and Bus.family_refusal("pace:Run@pool") == "family pace:Run@pool names no setting of its sport (outdoor, treadmill)"
expect Str.contains(Bus.winner_sql, "AS fm, ")
# a directive asking nothing of the short rungs passes; any value is refused
expect Bus.short_refusal(-1) == "" and Bus.short_refusal(1) == "short 1 refused: the power view shows no duration under 5 minutes" and Bus.short_refusal(0) == "short 0 refused: the power view shows no duration under 5 minutes" and Bus.short_refusal(2) == "short 2 refused: the power view shows no duration under 5 minutes"
expect Str.contains(Bus.winner_sql, "AS sh, ") and Str.contains(Bus.focus_upsert_sql, "curve_short = excluded.curve_short") and Str.contains(Bus.focus_upsert_sql, "map_id = excluded.map_id") and Str.contains(Bus.focus_upsert_sql, "weather = excluded.weather") and Str.contains(Bus.focus_upsert_sql, "sync_state = excluded.sync_state") and Str.contains(Bus.focus_upsert_sql, "sync_new = excluded.sync_new")
# the record replaces itself, one row, and a reader judges it current only
# at or after the focus row's stamp, or with no row at all
expect Str.contains(Bus.focus_error_record_sql, "ON CONFLICT(id) DO UPDATE SET failed_at = excluded.failed_at, error = excluded.error") and Str.contains(Bus.focus_error_read_sql, "f.updated_at IS NULL OR e.failed_at >= f.updated_at THEN 1 ELSE 0")

# the layers' one spelling: each layer on in layer_words' order, or none;
# a text names the layers on exactly, and a misspelling, a repeat or an
# empty item reads as nothing and is refused by name
expect Bus.layers_text({ blocks: Bool.True, hr: Bool.True, wbal: Bool.False }) == "blocks,heart_rate" and Bus.layers_text(Bus.default_layers) == "blocks" and Bus.layers_text({ blocks: Bool.False, hr: Bool.True, wbal: Bool.False }) == "heart_rate" and Bus.layers_text({ blocks: Bool.False, hr: Bool.False, wbal: Bool.False }) == "none"
expect Bus.layers_text({ blocks: Bool.True, hr: Bool.False, wbal: Bool.True }) == "blocks,w_prime_balance" and Bus.layers_text({ blocks: Bool.False, hr: Bool.False, wbal: Bool.True }) == "w_prime_balance"
expect List.all([{ blocks: Bool.True, hr: Bool.True, wbal: Bool.False }, { blocks: Bool.True, hr: Bool.False, wbal: Bool.False }, { blocks: Bool.False, hr: Bool.True, wbal: Bool.False }, { blocks: Bool.False, hr: Bool.False, wbal: Bool.False }, { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }, { blocks: Bool.False, hr: Bool.False, wbal: Bool.True }], |l| Bus.layers_of(Bus.layers_text(l)) == Ok(l))
expect Bus.layers_of("heart_rate,blocks") == Ok({ blocks: Bool.True, hr: Bool.True, wbal: Bool.False }) and Bus.layers_of("hr") == Err(Unread) and Bus.layers_of("blocks,blocks") == Err(Unread) and Bus.layers_of("blocks,") == Err(Unread) and Bus.layers_of("none,blocks") == Err(Unread) and Bus.layers_of("") == Err(Unread)
# heart rate and W' balance share the right axis, so a text naming both
# reads as nothing, and turning one on turns the other off
expect Bus.layers_of("w_prime_balance,blocks") == Ok({ blocks: Bool.True, hr: Bool.False, wbal: Bool.True }) and Bus.layers_of("heart_rate,w_prime_balance") == Err(Unread) and Bus.layers_of("blocks,heart_rate,w_prime_balance") == Err(Unread)
expect Bus.with_right({ blocks: Bool.True, hr: Bool.True, wbal: Bool.False }, Wbal) == { blocks: Bool.True, hr: Bool.False, wbal: Bool.True } and Bus.with_right({ blocks: Bool.False, hr: Bool.False, wbal: Bool.True }, Hr) == { blocks: Bool.False, hr: Bool.True, wbal: Bool.False } and Bus.with_right(Bus.default_layers, Hr) == { blocks: Bool.True, hr: Bool.True, wbal: Bool.False }
expect Bus.layers_refusal("") == "" and Bus.layers_refusal("none") == "" and Bus.layers_refusal("blocks,heart_rate") == "" and Bus.layers_refusal("blocks,w_prime_balance") == "" and Bus.layers_refusal("hr") == "layers hr not a comma list of blocks/heart_rate/w_prime_balance with at most one of heart_rate and w_prime_balance, or none"
# a stored value nothing reads leaves the defaults: blocks on, nothing on the right axis
expect Bus.layers_stored("") == { blocks: Bool.True, hr: Bool.False, wbal: Bool.False } and Bus.layers_stored("heart_rate") == { blocks: Bool.False, hr: Bool.True, wbal: Bool.False } and Bus.layers_stored("HR") == Bus.default_layers and Bus.layers_stored("heart_rate,w_prime_balance") == Bus.default_layers
# The coach panel is offered when config says on, never when it says off,
# and with nothing stored only when the window found an agent. A value the
# window does not know, or a read that failed, offers nothing.
expect Bus.coach_setting(Ok("on")) == On and Bus.coach_setting(Ok("off")) == Off and Bus.coach_setting(Ok("")) == Unset
	and Bus.coach_setting(Ok("ON")) == Off and Bus.coach_setting(Ok("yes")) == Off and Bus.coach_setting(Err("database is locked")) == Off
	and Bus.coach_offered(On, Bool.False) and Bus.coach_offered(On, Bool.True)
	and !(Bus.coach_offered(Off, Bool.True)) and !(Bus.coach_offered(Off, Bool.False))
	and Bus.coach_offered(Unset, Bool.True) and !(Bus.coach_offered(Unset, Bool.False))
	and List.all(Bus.coach_values, |v| Bus.coach_setting(Ok(v)) != Unset)

# the coach resumes unless config says "off", a setting it cannot read
# included
expect Bus.resume_on(Ok("")) and Bus.resume_on(Ok("on")) and !(Bus.resume_on(Ok("off"))) and Bus.resume_on(Err("database is locked")) and List.all(Bus.resume_values, |v| Bus.resume_on(Ok(v)) == (v == "on"))
expect Str.contains(Bus.winner_sql, "AS ly, ") and Str.contains(Bus.winner_sql, "AS pn, ") and Str.contains(Bus.focus_upsert_sql, "layers = excluded.layers, pane = excluded.pane")

# a directive's pane names one side of the window or asks for no change,
# and anything else is refused with the vocabulary
expect Bus.pane_refusal("") == "" and Bus.pane_refusal("coach") == "" and Bus.pane_refusal("views") == "" and Bus.pane_refusal("Coach") == "pane Coach not coach or views"

# a directive's lift names a logged lift case and the spaces around it
# aside, and an unknown name is refused by name, with the logged names that
# hold it when some do, or with no lift logged at all said as that
expect {
	names = ["Goblet Squat", "Goblet Hold", "Back Squat", "Dumbbell Row"]
	Bus.lift_named(names, "goblet squat") == Ok("Goblet Squat") and Bus.lift_named(names, "  Back Squat ") == Ok("Back Squat")
		and Bus.lift_refusal(names, "") == "" and Bus.lift_refusal(names, "DUMBBELL ROW") == ""
		and Bus.lift_refusal(names, "goblet") == "lift goblet is not a lift on record; names that hold it: Goblet Squat, Goblet Hold"
		and Bus.lift_refusal(names, "Bench Press") == "lift Bench Press is not a lift on record"
		and Bus.lift_refusal([], "Bench Press") == "lift Bench Press: no lift is logged yet"
		and Bus.lift_named(names, "squat") == Err(Unknown(["Goblet Squat", "Back Squat"]))
}
# two logged names that differ only in case are each reached by their own
# spelling, and a third spelling reaches the first of them
expect Bus.lift_named(["Goblet Squat", "Goblet squat"], "Goblet squat") == Ok("Goblet squat") and Bus.lift_named(["Goblet Squat", "Goblet squat"], "Goblet Squat") == Ok("Goblet Squat") and Bus.lift_named(["Goblet Squat", "Goblet squat"], "GOBLET SQUAT") == Ok("Goblet Squat")
	and Bus.lift_named(["Squat 🔥", "Squat"], "Squat 🔥") == Ok("Squat 🔥")

# a form is wrong or right, and needs a mistake to show
expect Bus.form_refusal("", "") == "" and Bus.form_refusal("right", "knees") == "" and Bus.form_refusal("wrong", "Knees cave in") == ""
	and Bus.form_refusal("Right", "knees") == "form Right not wrong or right" and Bus.form_refusal("right", "") == "form right names no mistake: give mistake= too"
