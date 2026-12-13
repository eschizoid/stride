import core.Bus
import rr.Sqlite
import DbBus
import DbKit
import Pane

DbState :: [].{
	# The window's own state: the layout, the coach panel and the trace's
	# layers as the athlete left them.

	# the trace layers config keeps (core Bus.layers_key), the defaults when
	# none is stored or the stored text reads as nothing
	load_layers! : Sqlite.Database => Bus.Layers
	load_layers! = |db| Bus.layers_stored(DbKit.config_value!(db, Bus.layers_key))

	# the coach panel's flag as config keeps it (core Bus.coach_key): off
	# when none is stored or it says anything but on
	load_coach! : Sqlite.Database => Bool
	load_coach! = |db| Bus.coach_on(DbKit.config_value!(db, Bus.coach_key))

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
		DbBus.staged!(db, "DROP TABLE IF EXISTS temp.viz_state_stage; CREATE TEMP TABLE viz_state_stage (key TEXT, value TEXT);")?
		DbBus.stage_rows!(db, "temp.viz_state_stage (key, value)", [[String(Pane.open_key), String(Pane.open_text(s))], [String(Pane.split_key), String(Pane.split_text(s))]])?
		DbBus.atomically!(db, "${state_ddl}; INSERT OR REPLACE INTO viz_state (key, value) SELECT key, value FROM temp.viz_state_stage; ${Bus.state_error_clear_sql};")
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
}
