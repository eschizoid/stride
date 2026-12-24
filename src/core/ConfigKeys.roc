# stride-core: the config keys a person sets, as both surfaces state them.
#
# The engine validates every write (src/cli/Config.roc) and the window's
# settings view offers every key this module lists, each by the control its
# kind takes. Config's expects hold this list to the engine's own classes,
# so a key the engine starts to accept as settable, or stops accepting,
# fails there until it is listed here or removed.
import Bus
import Sports

ConfigKeys :: [].{
	# Credential keys: the engine stores them so sync can refresh its tokens,
	# and nothing reads them back out, neither `config get` nor any payload
	# nor the window. The explicit list, and any key ending in _token or
	# _secret, so a secret added later is redacted before it is listed.
	secret_keys : List(Str)
	secret_keys = ["strava_access_token", "strava_refresh_token", "strava_client_secret"]

	is_secret : Str -> Bool
	is_secret = |k|
		List.contains(secret_keys, k)
			or Str.ends_with(k, "_token")
			or Str.ends_with(k, "_secret")

	# How a settable key's value is written: one of a closed set of values,
	# on or off (with the value an absent key reads as), on or off with an
	# absent key read as whether the window found a coaching agent
	# (Bus.coach_offered), free words, a whole number, or a number that may
	# carry a decimal point.
	Kind : [Choice(List(Str)), OnOff(Str), OnOffFound, Words, Whole, Decimal]

	Setting : { key : Str, kind : Kind }

	# the heart-rate zones' tops, zone 1 to zone 4; zone 5 is everything above
	zone_keys : List(Str)
	zone_keys = ["hr_z1_max", "hr_z2_max", "hr_z3_max", "hr_z4_max"]

	# Every key a person sets, in the order the settings view groups them.
	# A zone key may also carry a sport (`hr_z2_max_ride`); those are read
	# as they are stored, beside the four listed here.
	settable : List(Setting)
	settable = List.join([
		[
			{ key: "units", kind: Choice(["metric", "imperial"]) },
			{ key: "timezone", kind: Words },
			{ key: "utc_offset_minutes", kind: Whole },
			{ key: "age", kind: Whole },
			{ key: "strength_log_weight", kind: Choice(["per_hand", "total"]) },
			{ key: Sports.workout_lifting_key, kind: OnOff("off") },
		],
		List.map(zone_keys, |k| { key: k, kind: Decimal }),
		[
			{ key: "weather_place", kind: Words },
			{ key: "weather_lat", kind: Decimal },
			{ key: "weather_lon", kind: Decimal },
			{ key: Bus.coach_key, kind: OnOffFound },
			{ key: Bus.agent_key, kind: Choice(Bus.agent_values) },
			{ key: Bus.resume_key, kind: OnOff("on") },
		],
	])

	# the kind a key is written in, a per-sport zone key's among them
	kind_of : Str -> Try(Kind, [NotSettable])
	kind_of = |k|
		match List.first(List.keep_if(settable, |s| s.key == k)) {
			Ok(s) => Ok(s.kind)
			Err(_) => if (sport_zone(k)) Ok(Decimal) else Err(NotSettable)
		}

	# a zone key with a sport after it: one of zone_keys, an underscore and
	# at least one lowercase character
	sport_zone : Str -> Bool
	sport_zone = |k|
		List.any(
			zone_keys,
			|z| {
				rest = Str.drop_prefix(k, "${z}_")
				Str.starts_with(k, "${z}_") and rest != "" and List.all(Str.to_utf8(rest), |c| c < 65 or c > 90)
			},
		)

	# stride's own bookkeeping the settings view shows and never writes: the
	# last sync, the day's Strava reads and their limit, and the trace's
	# layers the window keeps
	kept : List(Str)
	kept = ["last_sync_epoch", "strava_reads_today", "strava_reads_day", "strava_limit_day", Bus.layers_key]

	# The keys whose values the window reads: the settable keys and the
	# bookkeeping it shows. No secret is among them.
	readable : List(Str)
	readable = List.concat(List.map(settable, |s| s.key), kept)

	# what the engine needs stored to reach Strava; the window reads only
	# how many of them are stored, never a value
	auth_keys : List(Str)
	auth_keys = ["strava_access_token", "strava_refresh_token", "strava_expires_at"]

	# The Strava credentials: the API app's client id and secret the athlete
	# supplies, and the session `auth` writes and `sync` refreshes. A
	# command that writes one changes which Strava account and app every
	# later sync reaches, so the coach panel never lets an agent run one
	# without asking (Agent.asked).
	credential_keys : List(Str)
	credential_keys = List.concat(["strava_client_id", "strava_client_secret"], auth_keys)
}

# no key the window reads a value of is a secret, and every credential is
expect !(List.any(ConfigKeys.readable, ConfigKeys.is_secret)) and List.all(ConfigKeys.secret_keys, ConfigKeys.is_secret)

# the per-sport zone keys are a zone key, an underscore and a lowercase sport
expect ConfigKeys.kind_of("hr_z2_max_ride") == Ok(Decimal) and ConfigKeys.kind_of("hr_z2_max_Ride") == Err(NotSettable) and ConfigKeys.kind_of("hr_z2_max_") == Err(NotSettable) and ConfigKeys.kind_of("hr_z9_max_ride") == Err(NotSettable)

# every settable key is listed once
expect {
	keys = List.map(ConfigKeys.settable, |s| s.key)
	List.all(keys, |k| List.count_if(keys, |x| x == k) == 1) and List.len(keys) == 16
}
