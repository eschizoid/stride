import core.ConfigKeys
import rr.Cmd
import rr.Sqlite
import DbHealth

DbSettings :: [].{
	# The settings view's data: the stored value of every key it shows, read
	# by name from core.ConfigKeys' list, and whether Strava is connected,
	# read as a count of the stored credentials and never as a value. The
	# window writes no config row itself: every change runs `stride config
	# set` or `stride config unset` (write!), so the engine validates it
	# exactly as on the command line.

	# `values` holds each readable key that is stored, per-sport zone keys
	# among them; `connected` is whether every key the engine needs to reach
	# Strava is stored; `utc_day` is the database's UTC day, which the day's
	# Strava read count is stamped with; `read` is whether the database
	# answered at all.
	SettingsRead : { values : List({ key : Str, value : Str }), connected : Bool, utc_day : Str, read : Bool }

	no_settings : SettingsRead
	no_settings = { values: [], connected: Bool.False, utc_day: "", read: Bool.False }

	# a key as a JSON string; every key is a plain identifier
	quoted : Str -> Str
	quoted = |k| "\"${k}\""

	# the keys whose values are read, as one bound JSON array
	readable_json : Str
	readable_json = "[${Str.join_with(List.map(ConfigKeys.readable, quoted), ",")}]"

	auth_json : Str
	auth_json = "[${Str.join_with(List.map(ConfigKeys.auth_keys, quoted), ",")}]"

	# every readable key's row and every per-sport zone key's; the GLOB is
	# the zone keys' shape, and the secret suffixes are refused besides, so
	# no credential's value can be selected whatever the lists hold
	values_sql : Str
	values_sql = "SELECT CAST(key AS TEXT) AS k, CAST(value AS TEXT) AS v FROM config WHERE (key IN (SELECT value FROM json_each(:keys)) OR key GLOB 'hr_z[1-4]_max_?*') AND key NOT LIKE '%\\_token' ESCAPE '\\' AND key NOT LIKE '%\\_secret' ESCAPE '\\' ORDER BY key"

	# how many of the credentials are stored, and the UTC day
	connected_sql : Str
	connected_sql = "SELECT CAST((SELECT COUNT(*) FROM config WHERE key IN (SELECT value FROM json_each(:auth)) AND COALESCE(value, '') <> '') AS INTEGER) AS n, CAST(date('now') AS TEXT) AS d"

	load_settings! : Sqlite.Database => SettingsRead
	load_settings! = |db| {
		values = match db.query!(values_sql, [{ name: ":keys", value: String(readable_json) }]) {
			Ok(rows) =>
				Ok(
					List.keep_oks(
						rows,
						|r|
							match (r.str("k"), r.str("v")) {
								(Ok(k), Ok(v)) if !(ConfigKeys.is_secret(k)) => Ok({ key: k, value: DbHealth.plain(v) })
								_ => Err(Unread)
							},
					),
				)
			Err(_) => Err(Unread)
		}
		auth = match db.query!(connected_sql, [{ name: ":auth", value: String(auth_json) }]) {
			Ok(rows) =>
				match List.first(rows) {
					Ok(r) => { n: r.i64("n") ?? 0, day: r.str("d") ?? "" }
					Err(_) => { n: 0, day: "" }
				}
			Err(_) => { n: 0, day: "" }
		}
		match values {
			Ok(vs) => { values: vs, connected: auth.n == (U64.to_i64_try(List.len(ConfigKeys.auth_keys)) ?? 0), utc_day: auth.day, read: Bool.True }
			Err(_) => no_settings
		}
	}

	# what a write answered: the value the engine stored (a coordinate is
	# stored rounded), the key removed, or the engine's refusal in its own
	# words
	Written : [Stored(Str), Removed, Refused(Str)]

	# how long a write may take: the engine opens the database and answers
	write_timeout_ms : U64
	write_timeout_ms = 30 * 1000

	# A write as the engine's command takes it: an empty value is the key
	# removed, since the engine refuses an empty value for every key; `--`
	# ends the flags, so a value that begins with dashes is still the value.
	write_command : Str, Str -> Cmd
	write_command = |key, value|
		if (value == "") { program: "stride", args: ["--json", "config", "unset", key], timeout_ms: write_timeout_ms }
		else { program: "stride", args: ["--json", "config", "set", key, "--", value], timeout_ms: write_timeout_ms }

	write! : Cmd.Runner, Str, Str => Written
	write! = |runner, key, value|
		match runner.run_utf8!(write_command(key, value)) {
			Ok(o) => parse_written(o.stdout)
			Err(e) => Refused(DbHealth.run_why(e))
		}

	# The envelope's answer: a set's stored value, an unset's removal, or
	# the error envelope's message; anything else says the answer could not
	# be read.
	parse_written : Str -> Written
	parse_written = |out| {
		stored : Try({ data : { value : Str } }, _)
		stored = Json.parse(out)
		removed : Try({ data : { removed : Bool } }, _)
		removed = Json.parse(out)
		refused : Try({ error : { message : Str } }, _)
		refused = Json.parse(out)
		match (stored, removed, refused) {
			(Ok(s), _, _) => Stored(DbHealth.plain(s.data.value))
			(_, Ok(_), _) => Removed
			(_, _, Ok(r)) => Refused(DbHealth.plain(r.error.message))
			_ => if (Str.is_empty(Str.trim(out))) Refused("stride answered nothing") else Refused("stride's answer could not be read")
		}
	}
}

# a set answers the stored value, an unset the removal, a refusal the
# engine's own message, and nothing at all says so
expect DbSettings.parse_written("{\"schema_version\":3,\"data\":{\"key\":\"weather_lat\",\"value\":\"41.88\"}}") == Stored("41.88")
expect DbSettings.parse_written("{\"schema_version\":3,\"data\":{\"key\":\"units\",\"removed\":true}}") == Removed
expect DbSettings.parse_written("{\"error\":{\"code\":\"bad_value\",\"message\":\"age takes whole years from 1 to 120 — got '210'\"},\"schema_version\":3}") == Refused("age takes whole years from 1 to 120 — got '210'")
expect DbSettings.parse_written("") == Refused("stride answered nothing")

# a set ends the flags before its value, and an empty value is an unset
expect (DbSettings.write_command("utc_offset_minutes", "-300")).args == ["--json", "config", "set", "utc_offset_minutes", "--", "-300"]
expect (DbSettings.write_command("units", "")).args == ["--json", "config", "unset", "units"]

# The read names no secret: every key it binds is one core.ConfigKeys lets
# the window read and none is a credential, the credentials are bound only
# to be counted, and the SQL refuses the secret suffixes whatever is bound.
expect !(List.any(ConfigKeys.readable, ConfigKeys.is_secret)) and !(List.any(ConfigKeys.secret_keys, |k| Str.contains(DbSettings.readable_json, "\"${k}\"")))
expect Str.contains(DbSettings.connected_sql, "COUNT(*)") and !(Str.contains(DbSettings.connected_sql, "value AS")) and Str.contains(DbSettings.values_sql, "NOT LIKE '%\\_token'") and Str.contains(DbSettings.values_sql, "NOT LIKE '%\\_secret'")
