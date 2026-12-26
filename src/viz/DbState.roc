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

	# the coach panel's flag as config keeps it (core Bus.coach_setting):
	# unset when no row holds it, on when it says on, and off when it says
	# anything else or the read failed
	load_coach! : Sqlite.Database => Bus.CoachSetting
	load_coach! = |db| Bus.coach_setting(DbKit.config_read!(db, Bus.coach_key))

	# ── the window's own state ──────────────────────────────────────────────
	# viz_state holds the window's layout as the athlete left it between
	# launches, the coach panel's open state and split (Pane), the body the
	# lift demo is shown on, and the reason and time of a failed save until
	# a later save succeeds (core Bus). The window creates it and alone
	# writes it; `stride viz` reads the failure.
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

	# Whether the panel has said which agent it runs and on whose account
	# (Agent.told_text), which it says once: the key's row in viz_state,
	# written when an agent first starts in the panel. A table that is
	# deleted or cannot be read says it again, which costs one line.
	told_key : Str
	told_key = "coach_told"

	told! : Sqlite.Database => Bool
	told! = |db| state_value!(db, told_key) == "1"

	# records that the line was said; whether the write landed
	store_told! : Sqlite.Database => Bool
	store_told! = |db| {
		_ = db.execute!(state_ddl, [])
		match db.execute!("INSERT OR REPLACE INTO viz_state (key, value) VALUES (:k, '1')", [{ name: ":k", value: String(told_key) }]) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
	}

	# The body the lift demo is shown on, as the athlete left it: `male`
	# when the row says so, `female` otherwise, as when no row holds it.
	demo_body_key : Str
	demo_body_key = "demo_body"

	load_demo_body! : Sqlite.Database => Str
	load_demo_body! = |db| if (state_value!(db, demo_body_key) == "male") "male" else "female"

	# keeps the body for the next launch; whether the write landed
	store_demo_body! : Sqlite.Database, Str => Bool
	store_demo_body! = |db, body| {
		_ = db.execute!(state_ddl, [])
		match db.execute!("INSERT OR REPLACE INTO viz_state (key, value) VALUES (:k, :v)", [{ name: ":k", value: String(demo_body_key) }, { name: ":v", value: String(body) }]) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
	}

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
