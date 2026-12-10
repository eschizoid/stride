# stride-core: the viz bus's lifecycle as SQL, stated once.
#
# Two binaries execute this contract - the window, which polls it every
# second, and the CLI, whose `stride viz tick` runs one poll-and-mark cycle
# against a database without a window so the lifecycle can be tested where
# no window can open. Each binary binds its own platform's Sqlite; the
# statements, the constants and the sentinel arithmetic live here so the
# two can never disagree about what a directive's life is. ADR 0017 puts
# cross-surface READ semantics in views; the lifecycle is writes, and a view
# cannot hold an UPDATE, so its one definition is a pure module both import.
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
		# the poll runs every second forever: a partial index keeps the
		# pending lookup flat no matter how much consumed history accrues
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
	sentinel_sql = "SELECT (SELECT count(*) FROM sqlite_master WHERE name IN ('viz_directives', 'viz_focus', 'viz_directives_pending', 'viz_focus_error')) + (SELECT count(*) FROM pragma_table_info('viz_directives') WHERE name IN ('ghost_day', 'ghost_id', 'capture', 'result', 'family', 'short')) + (SELECT count(*) FROM pragma_table_info('viz_focus') WHERE name IN ('ghost_day', 'ghost_id', 'detail_day', 'sport', 'family', 'curve_family', 'curve_short', 'map_id', 'weather', 'sync_state', 'sync_new')) AS c"

	# 4 objects (viz_directives, viz_focus, viz_directives_pending,
	# viz_focus_error) + ghost_day, ghost_id, capture, result, family and
	# short on viz_directives (6) + ghost_day, ghost_id, detail_day, sport,
	# family, curve_family, curve_short, map_id, weather, sync_state and
	# sync_new on viz_focus (11)
	sentinel_present : I64
	sentinel_present = 21

	# a read gates the writes: a zero-row UPDATE still takes the write lock
	has_pending_sql : Str
	has_pending_sql = "SELECT EXISTS(SELECT 1 FROM viz_directives WHERE consumed = 0) AS e"

	# a directive written while no window was open must not seize the one
	# that eventually launches: anything past the freshness window closes as
	# stale, applied by nobody. winner_sql refuses stale rows independently,
	# so one slipping past this sweep is labelled late but never applied.
	stale_sweep_sql : Str
	stale_sweep_sql = "UPDATE viz_directives SET consumed = 1, status = 'stale', error = 'older than ' || ${stale_secs.to_str()} || ' seconds when read' WHERE consumed = 0 AND created_at < datetime('now', '-${stale_secs.to_str()} seconds')"

	# the newest fresh unconsumed row; -1 and '' stand for NULL (field not set)
	winner_sql : Str
	winner_sql = "SELECT id, COALESCE(view, -1) AS v, COALESCE(range, -1) AS rg, CAST(COALESCE(cursor_day, '') AS TEXT) AS cd, CAST(COALESCE(trace_day, '') AS TEXT) AS td, CAST(COALESCE(ghost_day, '') AS TEXT) AS gd, COALESCE(trace_id, -1) AS ti, COALESCE(ghost_id, -1) AS gi, CAST(COALESCE(family, '') AS TEXT) AS fm, COALESCE(short, -1) AS sh, CAST(COALESCE(capture, '') AS TEXT) AS cp FROM viz_directives WHERE consumed = 0 AND created_at >= datetime('now', '-${stale_secs.to_str()} seconds') ORDER BY id DESC LIMIT 1"

	# older unconsumed rows close as superseded; the winner stays PENDING
	# until the frame that applies it reports back through mark_sql, so a
	# crash between read and apply leaves it retryable within the window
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
	# effort take a pace curve - a ride's speed follows the terrain.
	pace_prefix : Str
	pace_prefix = "pace:"

	CurveKey : [Power(Str), Pace(Str)]

	curve_key : Str -> CurveKey
	curve_key = |k|
		if (Str.starts_with(k, pace_prefix)) Pace(Str.drop_prefix(k, pace_prefix))
		else Power(k)

	pace_key : Str -> Str
	pace_key = |sport_type| Str.concat(pace_prefix, sport_type)

	# the family heads Sports names, and the sport types of the families
	# Sports reads effort as pace for (Sports.pace_target_families). A
	# cycling type is never among them: a ride's speed follows the terrain.
	family_heads : List(Str)
	family_heads = List.keep_oks(Sports.families, |f| List.first(f.sports))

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
		else match curve_key(f) {
			Power(fam) => if (List.contains(family_heads, fam)) "" else "family ${f} not a sport family or pace:<sport>"
			Pace(sp) => if (List.contains(pace_sport_types, sp)) "" else "family ${f} not a pace sport"
		}

	# the refusal a directive's `short` earns: -1 (NULL) asks for nothing; the
	# power view shows no rungs under 5 minutes to fold or show, so any
	# value is refused by name
	short_refusal : I64 -> Str
	short_refusal = |v| if (v == -1) "" else "short ${v.to_str()} refused: the power view shows no duration under 5 minutes"

	focus_upsert_sql : Str
	focus_upsert_sql = "INSERT INTO viz_focus (id, updated_at, view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, detail_day, sport, family, curve_family, curve_short, map_id, weather, sync_state, sync_new) VALUES (1, datetime('now'), :v, :rg, NULLIF(:cd, ''), NULLIF(:td, ''), NULLIF(:gd, ''), NULLIF(:ti, -1), NULLIF(:gi, -1), NULLIF(:dd, ''), NULLIF(:sp, ''), NULLIF(:fm, ''), NULLIF(:cf, ''), NULLIF(:cs, -1), NULLIF(:mi, -1), NULLIF(:wx, ''), NULLIF(:ss, ''), :sn) ON CONFLICT(id) DO UPDATE SET updated_at = excluded.updated_at, view = excluded.view, range = excluded.range, cursor_day = excluded.cursor_day, trace_day = excluded.trace_day, ghost_day = excluded.ghost_day, trace_id = excluded.trace_id, ghost_id = excluded.ghost_id, detail_day = excluded.detail_day, sport = excluded.sport, family = excluded.family, curve_family = excluded.curve_family, curve_short = excluded.curve_short, map_id = excluded.map_id, weather = excluded.weather, sync_state = excluded.sync_state, sync_new = excluded.sync_new"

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
# the text of a CREATE statement, and its target is the four objects plus
# the columns it names on each table: six on viz_directives, eleven on
# viz_focus, each one a column some migration appended, named in the list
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
		and Bus.sentinel_present == 4 + 6 + 11
		and List.all(["'ghost_day'", "'ghost_id'", "'capture'", "'result'", "'family'", "'short'"], |c| Str.contains(directives_part, c))
		and List.all(["'ghost_day'", "'ghost_id'", "'detail_day'", "'sport'", "'family'", "'curve_family'", "'curve_short'", "'map_id'", "'weather'", "'sync_state'", "'sync_new'"], |c| Str.contains(focus_part, c))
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
expect Str.contains(Bus.mark_sql, "result = NULLIF(:r, '')") and Str.contains(Bus.winner_sql, "AS cp FROM")

# the capture vocabulary: nothing asked, the three kinds, and a misspelling
expect Bus.capture_refusal("") == "" and Bus.capture_refusal("png") == "" and Bus.capture_refusal("webm_start") == "" and Bus.capture_refusal("webm_stop") == ""
expect Bus.capture_refusal("gif") == "capture gif not png/webm_start/webm_stop"

# the family vocabulary: nothing asked, any family head, a pace key over a
# pace sport, and anything else refused by name; the winner reads what was
# asked for
expect Bus.family_refusal("") == "" and Bus.family_refusal("Ride") == "" and Bus.family_refusal("Rowing") == "" and Bus.family_refusal("Run") == "" and Bus.family_refusal("Swim") == ""
expect Bus.family_refusal("pace:Run") == "" and Bus.family_refusal("pace:OpenWaterSwim") == "" and Bus.family_refusal("pace:VirtualRow") == "" and Bus.family_refusal("pace:Hike") == ""
expect Bus.family_refusal("Bike") == "family Bike not a sport family or pace:<sport>" and Bus.family_refusal("GravelRide") == "family GravelRide not a sport family or pace:<sport>"
expect Bus.family_refusal("pace:Ride") == "family pace:Ride not a pace sport" and Bus.family_refusal("pace:") == "family pace: not a pace sport"
# no cycling type takes a pace curve, whatever its name
expect List.all(Sports.family("bike"), |s| Bus.family_refusal(Bus.pace_key(s)) == "family pace:${s} not a pace sport")
expect Bus.curve_key("pace:Swim") == Pace("Swim") and Bus.curve_key("Ride") == Power("Ride") and Bus.pace_key("Run") == "pace:Run"
expect Str.contains(Bus.winner_sql, "AS fm, ")
# a directive asking nothing of the short rungs passes; any value is refused
expect Bus.short_refusal(-1) == "" and Bus.short_refusal(1) == "short 1 refused: the power view shows no duration under 5 minutes" and Bus.short_refusal(0) == "short 0 refused: the power view shows no duration under 5 minutes" and Bus.short_refusal(2) == "short 2 refused: the power view shows no duration under 5 minutes"
expect Str.contains(Bus.winner_sql, "AS sh, ") and Str.contains(Bus.focus_upsert_sql, "curve_short = excluded.curve_short") and Str.contains(Bus.focus_upsert_sql, "map_id = excluded.map_id") and Str.contains(Bus.focus_upsert_sql, "weather = excluded.weather") and Str.contains(Bus.focus_upsert_sql, "sync_state = excluded.sync_state") and Str.contains(Bus.focus_upsert_sql, "sync_new = excluded.sync_new")
# the record replaces itself, one row, and a reader judges it current only
# at or after the focus row's stamp, or with no row at all
expect Str.contains(Bus.focus_error_record_sql, "ON CONFLICT(id) DO UPDATE SET failed_at = excluded.failed_at, error = excluded.error") and Str.contains(Bus.focus_error_read_sql, "f.updated_at IS NULL OR e.failed_at >= f.updated_at THEN 1 ELSE 0")
