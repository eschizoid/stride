import core.Bus
import core.Units
import core.ZoneSource
import net.Seam

## Credential config keys. These live in the db so sync can auto-refresh tokens,
## but they must NEVER be surfaced back through `config get` or any JSON payload —
## reading them through the query interface would defeat storing them at all. This
## list is the single source of truth for that rule (pure + tested here, so a new
## secret can't be added in one place and forgotten in the redaction check).
Config :: [].{

	secret_keys : List(Str)
	secret_keys = ["strava_access_token", "strava_refresh_token", "strava_client_secret"]

	# Fail CLOSED: the explicit list PLUS any key ending in _token / _secret, so a future
	# secret key is redacted even if someone forgets to add it to secret_keys. (Public keys
	# like strava_client_id / strava_expires_at end in _id / _at, so they're never swept in.)
	is_secret : Str -> Bool
	is_secret = |k|
		List.contains(secret_keys, k)
			or Str.ends_with(k, "_token")
			or Str.ends_with(k, "_secret")

	# Keys the engine LOOKS UP A VALUE FOR. Absent from this and `config get`/`set`
	# answer `unknown_key` rather than `not_set`/plain success (#254): `not_set`
	# says the key is fine and merely empty, which invites `config set timezon
	# <value>` — both halves of the round trip agreeing the key is real while
	# nothing ever reads it.
	#
	# The DERIVED family is deliberately NOT here: both verbs test `is_derived`
	# first, so a clause for it would be unreachable — and a rule no test can
	# falsify is not a guard. `known_key("ftp_ride") == False` is load-bearing.
	# `secret_keys` directly, NOT `is_secret`: that suffix rule is fail-OPEN so an
	# unlisted future secret still redacts, and reusing it here inverts that into
	# fail-open RECOGNITION — `config get strava_acess_token` (a typo, #254's own
	# scenario) answered "(not set)" again.
	#
	# The cost of a MISSING entry is that a read key absent from this list is reported
	# as "stride does not read it" — a lie the CLI tells confidently. `model_<sport>` is
	# documented but, per ADR 0003 Decision 3, shipped differently: there is no such key
	# and none is planned. `threshold_pace_<sport>` shipped as a stored derivation
	# instead. Whoever wires either up MUST add it here in the same commit as the key
	# itself.
	# The reverse trap is why this derives from READ SITES, not docs: `metrics_rev`
	# sat here for one revision on the strength of an AGENTS.md sentence and has
	# never been read from config.
	# Hoisted out of `known_key` so it can be ENUMERATED: `config unset` writes one
	# sentence per key, and a membership typed from memory drifts from the routed
	# branches. `tests/e2e.roc` walks this list and asserts every member reaches a
	# routed branch.
	plain_keys : List(Str)
	plain_keys = [
		"timezone",
		"units",
		"strength_log_weight",
		"utc_offset_minutes",
		"age",
		"last_sync_epoch",
		"strava_client_id",
		"strava_expires_at",
		"strava_reads_today",
		"strava_reads_day",
		"strava_reads_window",
		"strava_reads_window_mark",
		"strava_reads_quarter",
		"strava_reads_quarter_mark",
		"strava_reads_daywin",
		"strava_reads_daywin_mark",
		"strava_limit_window",
		"strava_limit_day",
		"strava_limit_app",
		"weather_lat",
		"weather_lon",
		"weather_place",
		"trace_layers",
		"coach_panel",
		"coach_agent",
	]

	known_key : Str -> Bool
	known_key = |k|
		List.contains(secret_keys, k)
			or List.contains(plain_keys, k)
			or is_zone_key(k)

	# Of the keys the engine reads, the ones a PERSON sets. The rest — `last_sync_epoch`,
	# the `strava_*` family — are stride's own bookkeeping, writable so a broken one can be
	# repaired but not things anyone configures.
	#
	# The line already existed in `known_key_summary`'s two groups; this makes it a value
	# the listing can show. Without it, `stride config` marked all twelve `read`, so a user
	# scanning it could not tell which four were theirs — the `unknown_key` refusal drew the
	# distinction and the listing beside it did not.
	user_settable : Str -> Bool
	user_settable = |k| k == "timezone" or k == "age" or k == "units" or k == "strength_log_weight" or k == "utc_offset_minutes" or k == Bus.coach_key or k == Bus.agent_key or is_weather_key(k) or is_zone_key(k)

	# the forecast's place: its coordinates and the name it is shown by (ADR 0023)
	is_weather_key : Str -> Bool
	is_weather_key = |k| k == "weather_lat" or k == "weather_lon" or k == "weather_place"

	# What the `unknown_key` refusal tells the reader, in one place beside the predicate it
	# describes. Naming a subset (four keys, while `config set` accepted twelve) is the
	# same "advice pointing where the answer is not" the message was written to replace,
	# and it contradicted the listing, which shows `last_sync_epoch` and the `strava_*` keys
	# as set config. Two groups, because the distinction is real: the first are yours, the
	# second are stride's bookkeeping and are writable only so a broken one can be repaired.
	#
	# Pinned against `known_key` below: every literal that predicate accepts has an expect
	# asserting it appears here, so the two cannot drift.
	known_key_summary : Str
	known_key_summary = "Settable: timezone, units (metric|imperial), strength_log_weight (per_hand|total), utc_offset_minutes, age (whole years, read by the zone check beside Tanaka's formula), weather_lat (-90..90), weather_lon (-180..180), weather_place (the name the forecast is shown by), hr_z1_max..hr_z4_max (optionally per sport, e.g. hr_z2_max_ride), coach_panel (on|off: the window's coach panel, off unless on), coach_agent (claude|codex|shell: what the coach panel runs, else whichever agent is installed). Written by stride and rarely set by hand: last_sync_epoch, strava_client_id, strava_expires_at, strava_reads_today, strava_reads_day, strava_reads_window(_mark), strava_reads_quarter(_mark), strava_reads_daywin(_mark), strava_limit_window, strava_limit_day, strava_limit_app, strava_access_token, strava_refresh_token, strava_client_secret, trace_layers (the trace layers the window shows: blocks, heart_rate, both joined by a comma, or none). FTP is derived, never set."

	# The one key whose value is an ENUM rather than a number or free text. Validated at
	# the WRITE for the same reason numeric_key is: a value nothing recognises would be
	# read as unset at every read, which is a setting that appears to take and then does
	# nothing — the "stored and permanently ignored" trap #206 is about. Case and
	# surrounding spaces are not part of the value (core Units.parse), and the row
	# stores the canonical spelling.
	is_unit_value : Str -> Bool
	is_unit_value = |v| unit_canonical(v) != ""

	# the spelling a `units` value is stored as, "" for one that reads as neither
	unit_canonical : Str -> Str
	unit_canonical = |v|
		match Units.parse(v) {
			Known(u) => Units.name(u)
			Unread => ""
		}

	# `strength_log_weight` is the other closed set: how the athlete enters a
	# dumbbell's weight in the Strava app's log, per hand or as the pair's
	# total (Strength.per_hand reads it). Gated at the write like `units`.
	log_weight_values : List(Str)
	log_weight_values = ["per_hand", "total"]

	is_log_weight_value : Str -> Bool
	is_log_weight_value = |v| List.contains(log_weight_values, v)

	# `trace_layers` is the third closed set: the trace layers the window
	# shows, written by the window when the athlete turns one on or off and
	# read back at its next launch, in core Bus's one spelling. Gated at the
	# write like `units`.
	is_layers_value : Str -> Bool
	is_layers_value = |v| Bus.layers_of(v).is_ok()

	# `coach_panel` is the fourth: the window's coach panel, on or off
	# (core Bus.coach_values). Gated at the write like `units`, since any
	# value but on reads as off.
	is_coach_value : Str -> Bool
	is_coach_value = |v| List.contains(Bus.coach_values, v)

	# `coach_agent` is the fifth: what the coach panel runs (core
	# Bus.agent_values). Gated at the write like `units`, since the window
	# reads any other value as unset and picks an agent itself.
	is_agent_value : Str -> Bool
	is_agent_value = |v| List.contains(Bus.agent_values, v)

	# Absent, empty or unrecognised all read as Metric. The write gate above rejects a bad
	# value, so an unrecognised one here means a row written before this key existed or by
	# something bypassing `config set` — metric is what the docs promise as the default, so
	# it is what an unreadable setting must resolve to rather than an error at render time.
	# The resolution itself lives in core.Units: the window reads the same row, and two
	# copies of the rule is how the two surfaces disagree about one athlete's setting.
	units_of : Str -> [Metric, Imperial]
	units_of = Units.units_of

	# `hr_z1_max` .. `hr_z4_max`, optionally suffixed with a sport family
	# (`hr_z2_max_ride`) — exactly what `Metrics.hr_zone_key_global` and
	# `Metrics.hr_zone_key` build, and exactly what `ReportHealth` counts with
	# `key GLOB 'hr_z[1-4]_max_?*'`.
	#
	# Written out rather than `starts_with("hr_z") and contains("_max")`, which is not the
	# GLOB's shape: it admits `hr_z9_max`, `hr_zz_max`, `hr_z1_maximum` and `hr_z1_maxx`,
	# none of which any read site produces, so a mistyped zone key would answer "(not set)".
	is_zone_key : Str -> Bool
	is_zone_key = |k| zone_shape(Str.to_utf8(k))

	# A CLIENT credential is one the user supplies; a SESSION credential is one stride
	# obtains and refreshes for itself. Both are secrets and both redact, but they differ in
	# the only thing a removal message cares about: what happens next. Deleting a session
	# token means re-authenticate; deleting a client credential means the user has to hand it
	# back before `auth` can even run.
	#
	# An EXPLICIT list, not a suffix rule, for the reason `known_key`'s own comment already
	# gives about `is_secret`: that rule is deliberately fail-OPEN so an unlisted future
	# secret is still redacted, and reusing it to pick a SENTENCE inverts a harmless
	# over-redaction into a false statement. Picking wording is recognition, not redaction.
	is_client_credential : Str -> Bool
	is_client_credential = |k| List.contains(["strava_client_id", "strava_client_secret"], k)

	# ...and the SESSION half: what `auth` writes and `sync` refreshes. Three keys, not the
	# two `is_secret` covers — `strava_expires_at` is read through the same `token_field!`
	# that maps `NotFound` to `NotAuthed`, and `auth` writes all three in one statement, so
	# deleting it produces the same news as deleting the token itself.
	#
	# It is deliberately NOT in `secret_keys`: it is a timestamp, and putting it there to
	# reach this branch would change REDACTION to fix WORDING. Two lists, because the two
	# questions are different.
	is_session_credential : Str -> Bool
	is_session_credential = |k| List.contains(["strava_access_token", "strava_refresh_token", "strava_expires_at"], k)

	# stride's own bookkeeping: the keys it really does recompute or re-fetch. Named
	# EXPLICITLY so the catch-all below stops being where unrouted keys land — that is what
	# let `strava_client_id`, `utc_offset_minutes` and `strava_expires_at` each inherit a
	# false sentence in three consecutive rounds, every time because a hand-typed list of
	# `known_key`'s members was one short.
	is_bookkeeping : Str -> Bool
	is_bookkeeping = |k| List.contains(["last_sync_epoch", "strava_reads_today", "strava_reads_day", "strava_reads_window", "strava_reads_window_mark", "strava_reads_quarter", "strava_reads_quarter_mark", "strava_reads_daywin", "strava_reads_daywin_mark", "strava_limit_window", "strava_limit_day", "strava_limit_app"], k)

	# bytes: h r _ z <digit> _ m a x, then either end-of-key or `_` and a non-empty suffix
	zone_shape : List(U8) -> Bool
	zone_shape = |b|
		match b {
			[104, 114, 95, 122, d, 95, 109, 97, 120, .. as rest] =>
				d >= 49 and d <= 52 and zone_suffix(rest)

			_ => False
		}

	# the GLOB's `_?*`: an underscore followed by at least one byte. A bare trailing `_`
	# (`hr_z1_max_`) is not a sport and no builder emits it. The sport is lowercase:
	# `Metrics.hr_zone_key` lowercases the sport it reads for, so a key spelled
	# `hr_z2_max_Ride` is read by nothing.
	zone_suffix : List(U8) -> Bool
	zone_suffix = |b|
		match b {
			[] => True
			[95, _, ..] => List.all(b, |c| c < 65 or c > 90)
			_ => False
		}

	# the refusal's pointer for a zone key spelled with capitals: the lowercase
	# key analyze reads, or "" when lowercasing would not make it a zone key
	zone_key_hint : Str -> Str
	zone_key_hint = |k| {
		lower = Str.with_ascii_lowercased(k)
		if (lower != k and is_zone_key(lower)) "Zone keys name the sport in lowercase: `${lower}`. " else ""
	}

	# Keys the engine DERIVES and never reads from config. Accepting one would be worse
	# than refusing it: `config set ftp_ride 250` would succeed, print a confirmation,
	# and change nothing, because Db.sport_ftp! computes FTP from the athlete's own power
	# history (ADR 0002, ADR 0005) and never consults config. A stored value that is
	# silently ignored is a trap, so setting one is rejected with the reason.
	is_derived : Str -> Bool
	is_derived = |k| k == "ftp" or Str.starts_with(k, "ftp_")

	# Keys whose value the engine parses as a NUMBER. Same reasoning as is_derived, one
	# step further in: a value that parses nowhere is as much a trap as a value that is
	# read nowhere, and it is a worse one, because `config get` echoes it back and looks
	# like proof it took.
	#
	# This exists because #201's narrowing created exactly that trap. Refusing exponent
	# notation at the READ sites ALONE would mean `config set hr_z1_max 1.18e2` succeeds,
	# echoes `1.18e2`, and then makes `summary` report missing_config -- the value WAS
	# set. And `utc_offset_minutes +330` would read as UTC instead of +05:30, because
	# that path coalesces a parse failure to 0. Validating at the WRITE makes the
	# refusal loud and keeps the read sites honest.
	numeric_key : Str -> [Int, Decimal, Free]
	numeric_key = |k|
		if (k == "utc_offset_minutes" or k == "age" or k == "last_sync_epoch" or Str.starts_with(k, "strava_reads_") or k == "strava_limit_window" or k == "strava_limit_day" or Str.ends_with(k, "_expires_at"))
			Int
		else if (Str.starts_with(k, "hr_z") or k == "weather_lat" or k == "weather_lon")
			Decimal
		else
			Free

	# A weather coordinate outside its range is refused at the write: "" when
	# the value is in range, else the refusal. The value has already parsed as
	# a number (numeric_key).
	coord_refusal : Str, F64 -> Str
	coord_refusal = |key, v| {
		bound : I64
		bound = if (key == "weather_lat") 90 else 180
		if (v < (0 - bound).to_f64() or v > bound.to_f64()) "${key} takes a value from -${bound.to_str()} to ${bound.to_str()}" else ""
	}

	# A coordinate as stored: rounded to two decimals, about 1.1 km north to
	# south. A forecast grid cell is a kilometre or more across, so nothing a
	# forecast resolves is lost, and the request never carries the athlete's
	# exact address.
	coord_stored : F64 -> Str
	coord_stored = |v| {
		h = (v * 100.0).round_to_i64_try().ok_or(0)
		whole = h // 100
		frac = (h % 100).abs()
		sign = if (h < 0 and whole == 0) "-" else ""
		"${sign}${whole.to_str()}.${if (frac < 10) "0" else ""}${frac.to_str()}"
	}

	# STRIDE_WEATHER_BASE points both Open-Meteo paths, the forecast and the
	# place search, at one base. It is honoured only for Open-Meteo's own two
	# hosts or loopback (Seam.admits), so a typo or a copied command line
	# cannot send the athlete's place anywhere else.
	weather_base_allowed : Str -> Bool
	weather_base_allowed = |b| Seam.admits(["https://api.open-meteo.com", "https://geocoding-api.open-meteo.com"], b)

	# STRIDE_API_BASE is a test seam that points sync at a local mock. The token
	# exchange/refresh POST carries the client_secret + rotating refresh token, so an
	# unvalidated base would exfiltrate them to an attacker-controlled host. TLS does
	# NOT make that safe — an https attacker endpoint still RECEIVES the secrets — so the
	# allow-list is EXACT hosts (real Strava, or http to loopback for the e2e mock), not
	# "any https".
	api_base_allowed : Str -> Bool
	api_base_allowed = |b| Seam.admits(["https://www.strava.com"], b)

	# ── first-run setup (#644) ──────────────────────────────────────────
	#
	# The order `stride setup` walks, and what satisfies each step. A step is
	# done when the database already holds what it would write, so a rerun
	# resumes at the first unmet step and repeats nothing.
	#   init        the database exists
	#   strava_app  a client id and secret are stored (or set in the environment)
	#   authorize   a refresh token is stored
	#   timezone    `timezone` is set
	#   activities  the activity list has been fetched (last_sync_epoch is set)
	#   zones       hr_z1_max..hr_z4_max are all set
	#   sync        the activity list is fetched and no stream, description or
	#               route is still owed
	# Zones come after the activity list because the list carries each
	# session's maximum heart rate, which is what setup proposes zones from.
	setup_steps : List(Str)
	setup_steps = ["init", "strava_app", "authorize", "timezone", "activities", "zones", "sync"]

	SetupState : { db : Bool, client : Bool, token : Bool, timezone : Bool, listed : Bool, zones : Bool, synced : Bool }

	setup_done : SetupState, Str -> Bool
	setup_done = |s, step|
		match step {
			"init" => s.db
			"strava_app" => s.client
			"authorize" => s.token
			"timezone" => s.timezone
			"activities" => s.listed
			"zones" => s.zones
			"sync" => s.synced
			_ => True
		}

	# the first unmet step, or "done"
	setup_next : SetupState -> Str
	setup_next = |s| (List.first(List.drop_if(setup_steps, |step| setup_done(s, step)))).ok_or("done")

	# The next step in plain words, for the human screen: the machine
	# `instruction` names payload fields a person never sees. `detected` is
	# the system's zone or "", `max_hr` the proposed maximum or 0, `bounds`
	# the zone bounds it gives.
	setup_human : Str, Str, I64, List(I64) -> Str
	setup_human = |next, detected, max_hr, bounds|
		if next == "strava_app" {
			"Create a Strava API app at https://www.strava.com/settings/api: any Application Name, Category \"Training\", Website http://localhost, Authorization Callback Domain localhost. Then run `stride setup` in a terminal and paste its Client ID and Client Secret when it asks."
		} else if next == "authorize" {
			"Run `stride setup` in a terminal: it opens Strava's authorize page and takes the code when you click Authorize. Without a browser on this machine, open the address below, click Authorize, and pass the address the browser lands on, quoted: `stride setup 'code=<address>'`."
		} else if next == "timezone" {
			if detected == "" {
				"Set your timezone by its Area/City name: `stride setup timezone=<Area/City>`."
			} else {
				"Run `stride setup` in a terminal to confirm your timezone (this system says ${detected}), or set it with `stride setup timezone=<Area/City>`."
			}
		} else if next == "activities" {
			"Run `stride setup` in a terminal: it lists your activities from Strava and proposes heart-rate zones from them."
		} else if next == "zones" {
			if max_hr > 0 {
				"Your activities put your maximum heart rate at ${max_hr.to_str()} bpm, which gives zone upper bounds of ${Str.join_with(List.map(bounds, |b| b.to_str()), " / ")} bpm. Accept them with `stride setup max_hr=${max_hr.to_str()}`, or give your threshold heart rate with `stride setup threshold_hr=<bpm>`."
			} else {
				"Give one heart rate and the four zone bounds follow from it: `stride setup threshold_hr=<bpm>` (your average over an all-out 30 to 60 minute effort) or `stride setup max_hr=<bpm>`."
			}
		} else if next == "sync" {
			"Run `stride setup` in a terminal: it runs the first sync to its end, waiting for Strava's read windows."
		} else {
			"Setup is complete. `stride doctor` shows the database's health."
		}

	# The authorization code from what the athlete pastes: the bare code, or the
	# whole URL the browser landed on (`http://localhost/?state=&code=abc&scope=...`),
	# whose `code` query parameter is taken. Empty input, or a URL with no code
	# (Strava's `error=access_denied` redirect), has none.
	oauth_code : Str -> Try(Str, [NoCode])
	oauth_code = |raw| {
		t = Str.trim(raw)
		if t == "" or !(redirect_host_ok(t)) {
			Err(NoCode)
		} else if Str.contains(t, "?") or Str.contains(t, "&") or Str.contains(t, "code=") {
			(oauth_param(t, "code")).map_err(|_| NoCode)
		} else {
			Ok(t)
		}
	}

	# one query parameter of a redirected address (or a bare `k=v&...` string);
	# an empty value counts as absent
	oauth_param : Str, Str -> Try(Str, [Missing])
	oauth_param = |raw, key| {
		t = Str.trim(raw)
		query = (Str.split_first(t, "?")).map_ok(|p| p.after).ok_or(t)
		found = List.keep_oks(
			Str.split_on(query, "&"),
			|kv|
				match Str.split_first(kv, "=") {
					Ok({ before, after: v }) if before == key => if (Str.trim(v) == "") Err(Empty) else Ok(Str.trim(v))
					_ => Err(Other)
				},
		)
		(List.first(found)).map_err(|_| Missing)
	}

	# a redirected address carrying a code must point back at this machine: the
	# API app's callback domain is localhost, so any other host is not Strava's
	# redirect. A string without a scheme is a bare code or query and passes.
	redirect_host_ok : Str -> Bool
	redirect_host_ok = |t|
		match Str.split_first(t, "://") {
			Err(_) => Bool.True
			Ok({ before: _, after }) => {
				host_port = (Str.split_first(after, "/")).map_ok(|p| p.before).ok_or((Str.split_first(after, "?")).map_ok(|p| p.before).ok_or(after))
				host = (Str.split_first(host_port, ":")).map_ok(|p| p.before).ok_or(host_port)
				host == "localhost" or host == "127.0.0.1"
			}
		}

	# An IANA name from the target of the /etc/localtime link, which macOS and
	# Linux point into a zoneinfo directory (/usr/share/zoneinfo/America/Chicago,
	# /var/db/timezone/zoneinfo/Europe/Madrid). The name is what follows the last
	# `zoneinfo/`; `posix/` and `right/` subtrees name the same zones.
	tz_from_link : Str -> Try(Str, [NoZone])
	tz_from_link = |target| {
		parts = Str.split_on(Str.trim(target), "zoneinfo/")
		tail = (List.last(parts)).ok_or("")
		name =
			if Str.starts_with(tail, "posix/") {
				Str.drop_prefix(tail, "posix/")
			} else if Str.starts_with(tail, "right/") {
				Str.drop_prefix(tail, "right/")
			} else {
				tail
			}
		if (List.len(parts) < 2 or name == "" or Str.starts_with(name, "/")) Err(NoZone) else Ok(name)
	}

	# An IANA name from the TZ environment variable: `America/Chicago`, or the
	# `:America/Chicago` form, or a zoneinfo path. POSIX rule strings such as
	# `CST6CDT` or `EST5EDT,M3.2.0,M11.1.0` name no IANA zone and are left out.
	tz_from_env : Str -> Try(Str, [NoZone])
	tz_from_env = |raw| {
		v = Str.drop_prefix(Str.trim(raw), ":")
		if Str.contains(v, "zoneinfo/") {
			tz_from_link(v)
		} else if v == "UTC" or (Str.contains(v, "/") and !(Str.contains(v, ",")) and !(Str.starts_with(v, "/"))) {
			Ok(v)
		} else {
			Err(NoZone)
		}
	}

	# Whether the system zone database names a zone, from its entries at the
	# name and at UTC. A link is a zone as a file is: Debian's and Ubuntu's
	# tzdata keep UTC and every alias as links (UTC to Etc/UTC). With no entry
	# at UTC there is no database to ask, and any name of the IANA shape passes.
	zone_in_database : Str, [File, Link, Absent], [File, Link, Absent] -> Bool
	zone_in_database = |name, at_utc, at_name| {
		present = |entry|
			match entry {
				Absent => False
				_ => True
			}
		if name == "UTC" {
			True
		} else if !(Str.contains(name, "/")) or Str.contains(name, "..") {
			False
		} else if present(at_utc) {
			present(at_name)
		} else {
			True
		}
	}

	# The IANA zone for a Windows time zone name (`tzutil /g`), for the zones
	# Windows names most often; any other answers NoZone and setup asks.
	windows_zones : List({ windows : Str, iana : Str })
	windows_zones = [
		{ windows: "UTC", iana: "UTC" },
		{ windows: "GMT Standard Time", iana: "Europe/London" },
		{ windows: "W. Europe Standard Time", iana: "Europe/Berlin" },
		{ windows: "Romance Standard Time", iana: "Europe/Paris" },
		{ windows: "Central Europe Standard Time", iana: "Europe/Budapest" },
		{ windows: "E. Europe Standard Time", iana: "Europe/Chisinau" },
		{ windows: "FLE Standard Time", iana: "Europe/Kiev" },
		{ windows: "Eastern Standard Time", iana: "America/New_York" },
		{ windows: "Central Standard Time", iana: "America/Chicago" },
		{ windows: "Mountain Standard Time", iana: "America/Denver" },
		{ windows: "US Mountain Standard Time", iana: "America/Phoenix" },
		{ windows: "Pacific Standard Time", iana: "America/Los_Angeles" },
		{ windows: "Alaskan Standard Time", iana: "America/Anchorage" },
		{ windows: "Hawaiian Standard Time", iana: "Pacific/Honolulu" },
		{ windows: "Central Standard Time (Mexico)", iana: "America/Mexico_City" },
		{ windows: "E. South America Standard Time", iana: "America/Sao_Paulo" },
		{ windows: "Argentina Standard Time", iana: "America/Buenos_Aires" },
		{ windows: "SA Pacific Standard Time", iana: "America/Bogota" },
		{ windows: "Tokyo Standard Time", iana: "Asia/Tokyo" },
		{ windows: "China Standard Time", iana: "Asia/Shanghai" },
		{ windows: "India Standard Time", iana: "Asia/Calcutta" },
		{ windows: "AUS Eastern Standard Time", iana: "Australia/Sydney" },
		{ windows: "New Zealand Standard Time", iana: "Pacific/Auckland" },
		{ windows: "South Africa Standard Time", iana: "Africa/Johannesburg" },
	]

	tz_from_windows : Str -> Try(Str, [NoZone])
	tz_from_windows = |name| {
		n = Str.trim(name)
		(List.first(List.keep_if(windows_zones, |z| z.windows == n))).map_ok(|z| z.iana).map_err(|_| NoZone)
	}

	# The directory `.stride` sits under, the variable that named it, the
	# separator its paths join with, and `other`: the directory HOME names when
	# USERPROFILE decided over a different one, "" otherwise. The window's
	# Windows launcher opens `%USERPROFILE%\.stride`, so on Windows USERPROFILE
	# decides and HOME is read only when USERPROFILE is unset. MSYS2 and Git for
	# Windows shells export HOME as `/c/Users/x`, which no native Windows program
	# can open; `windows_path` turns it into `C:\Users\x`, and holds USERPROFILE
	# to the same test. Elsewhere HOME decides alone. An empty variable reads as
	# an unset one; an unreadable one, or a Windows value that is no absolute
	# path, is refused with a message naming the variable and its value.
	home_rule : { windows : Bool, home : EnvValue, userprofile : EnvValue } -> Try({ dir : Str, variable : Str, sep : Str, other : Str }, [NoHome(Str)])
	home_rule = |env| {
		home = if (env.home == Set("")) Unset else env.home
		userprofile = if (env.userprofile == Set("")) Unset else env.userprofile
		if env.windows {
			set_up = "set USERPROFILE to your profile folder, such as C:\\Users\\you"
			match userprofile {
				Unreadable => Err(NoHome("USERPROFILE is set but its value is not readable text; ${set_up}"))
				Set(v) =>
					match windows_path(v) {
						Ok(dir) => {
							other =
								match home {
									Set(h) =>
										match windows_path(h) {
											Ok(hd) if !(same_windows_dir(hd, dir)) => hd
											_ => ""
										}
									_ => ""
								}
							Ok({ dir, variable: "USERPROFILE", sep: "\\", other })
						}
						Err(_) => Err(NoHome("USERPROFILE is '${v}', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); ${set_up}"))
					}
				Unset =>
					match home {
						Unreadable => Err(NoHome("USERPROFILE is unset and HOME is set but its value is not readable text; ${set_up}"))
						Unset => Err(NoHome("neither USERPROFILE nor HOME is set; ${set_up}"))
						Set(h) =>
							match windows_path(h) {
								Ok(dir) => Ok({ dir, variable: "HOME", sep: "\\", other: "" })
								Err(_) => Err(NoHome("USERPROFILE is unset and HOME is '${h}', which names no Windows folder; ${set_up}"))
							}
					}
			}
		} else {
			match home {
				Set(h) => Ok({ dir: h, variable: "HOME", sep: "/", other: "" })
				Unreadable => Err(NoHome("HOME is set but its value is not readable text; set HOME to your home directory"))
				Unset => Err(NoHome("HOME is not set; set HOME to your home directory"))
			}
		}
	}

	# An environment variable as the home rule reads it.
	EnvValue : [Set(Str), Unset, Unreadable]

	# Windows compares paths without regard to ASCII case, to which slash
	# separates them, to a run of separators, or to a trailing one.
	same_windows_dir : Str, Str -> Bool
	same_windows_dir = |a, b| {
		norm = |s| Str.join_with(List.keep_if(Str.split_on(Str.with_ascii_lowercased(Str.replace_each(s, "/", "\\")), "\\"), |part| !(Str.is_empty(part))), "\\")
		norm(a) == norm(b)
	}

	# A variable's value as a native Windows path. `/c/Users/x` and
	# `/cygdrive/c/Users/x` become `C:\Users\x`; a drive path (`C:\Users\x`,
	# `C:/Users/x`) or a UNC path (`\\host\share`) keeps its text with every
	# slash a backslash. Anything else names no directory a native program can
	# open: a relative path, a bare `C:` (the current folder on that drive), an
	# MSYS root path like `/home/x`, or a value holding `"`, which no Windows
	# path can contain and which a shell's quoting leaves behind.
	windows_path : Str -> Try(Str, [NotNative])
	windows_path = |raw| {
		fwd = Str.replace_each(raw, "\\", "/")
		p = if (Str.starts_with(fwd, "/cygdrive/")) Str.drop_prefix(fwd, "/cygdrive") else fwd
		back = |s| Str.replace_each(s, "/", "\\")
		letter = |b| (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
		bytes = Str.to_utf8(p)
		n = List.len(bytes)
		b0 = List.get(bytes, 0) ?? 0
		b1 = List.get(bytes, 1) ?? 0
		b2 = List.get(bytes, 2) ?? 0
		if Str.contains(p, "\"") {
			Err(NotNative)
		} else if Str.starts_with(p, "//") and n > 2 {
			Ok(back(p))
		} else if b0 == 47 {
			# `/x` or `/x/...`, where x must be a single drive letter
			if letter(b1) and (n == 2 or b2 == 47) {
				drive = (Str.from_utf8([if (b1 >= 97) b1 - 32 else b1, 58])) ?? ""
				rest = (Str.drop_first_bytes(p, 2)) ?? ""
				Ok(if (Str.is_empty(rest)) "${drive}\\" else "${drive}${back(rest)}")
			} else {
				Err(NotNative)
			}
		} else if letter(b0) and b1 == 58 and b2 == 47 {
			Ok(back(p))
		} else {
			Err(NotNative)
		}
	}

	# `name` inside `dir`, with one separator between them however `dir` ends
	join_path : Str, Str, Str -> Str
	join_path = |dir, sep, name| if (Str.ends_with(dir, sep)) "${dir}${name}" else "${dir}${sep}${name}"

	# What to say when USERPROFILE's folder holds no database and the folder HOME
	# names, `other`, holds one: an earlier stride, which read HOME first, kept
	# it there. Names both files and the one PowerShell command that moves the
	# database and its journal files; "" in every other case. Nothing is moved
	# for the athlete.
	elsewhere_note : { dir : Str, other : Str, db_exists : Bool, other_exists : Bool } -> Str
	elsewhere_note = |w|
		if Str.is_empty(w.other) or w.db_exists or !(w.other_exists) {
			""
		} else {
			q = |s| Str.replace_each(s, "'", "''")
			mine = join_path(w.dir, "\\", ".stride")
			theirs = join_path(w.other, "\\", ".stride")
			"no database at ${mine}\\db.sqlite, where USERPROFILE places it, but one exists at ${theirs}\\db.sqlite, under the folder HOME names, where earlier versions of stride kept it. Close the Stride app, then move it in PowerShell: Get-ChildItem -LiteralPath '${q(theirs)}' -Filter 'db.sqlite*' | Move-Item -Destination (New-Item -ItemType Directory -Force -Path '${q(mine)}').FullName"
		}

	# HR zone upper bounds (hr_z1_max..hr_z4_max, bpm) from one number, by the
	# one rule core ZoneSource states: 85, 89, 94 and 99 percent of a threshold
	# heart rate (the average HR of an all-out 30 to 60 minute effort, in any
	# sport), a maximum standing for the threshold at 90 percent of it, so the
	# two inputs describe one zone system. Zone 5 is everything above
	# hr_z4_max. Neither rule names a sport, and per-sport overrides
	# (`hr_z2_max_run`) stay the way to tune one.
	zone_bounds : [Threshold(I64), Max(I64)] -> List(I64)
	zone_bounds = |basis|
		match basis {
			Threshold(t) => ZoneSource.bounds_of_threshold(t)
			Max(m) => ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(m))
		}

	# the threshold heart rate a maximum one stands for (core ZoneSource)
	threshold_from_max : I64 -> I64
	threshold_from_max = ZoneSource.threshold_from_max

	# a heart rate a person can hold, the plausible band analyze also filters to
	plausible_hr : I64 -> Bool
	plausible_hr = |bpm| bpm >= 35 and bpm <= 220

	# A maximum heart rate estimated from the activity list's per-session
	# maxima: the second-highest of them. A chest strap that spikes does so in
	# one session, and that session's value is the one set aside; when two
	# sessions share the top value, that value is the estimate and nothing is set
	# aside. `set_aside` is the value dropped, 0 when none was. Maxima outside the
	# plausible band are dropped first. Fewer than two plausible sessions give no
	# estimate, and setup then asks for a number instead.
	max_hr_estimate : List(F64) -> [Estimate({ max : I64, set_aside : I64 }), NoEstimate]
	max_hr_estimate = |maxima| {
		top_two = List.fold(
			maxima,
			{ first: 0, second: 0, n: 0 },
			|acc, raw| {
				bpm = (raw).round_to_i64_try().ok_or(0)
				if !(plausible_hr(bpm)) {
					acc
				} else if bpm >= acc.first {
					{ first: bpm, second: acc.first, n: acc.n + 1 }
				} else if bpm > acc.second {
					{ ..acc, second: bpm, n: acc.n + 1 }
				} else {
					{ ..acc, n: acc.n + 1 }
				}
			},
		)
		if top_two.n >= 2 {
			Estimate({ max: top_two.second, set_aside: if (top_two.first > top_two.second) top_two.first else 0 })
		} else {
			NoEstimate
		}
	}

	# what setup says about where the estimate came from
	estimate_basis : { max : I64, set_aside : I64 } -> Str
	estimate_basis = |e|
		if e.set_aside == 0 {
			"the highest your sessions reached, in two of them"
		} else {
			"the second-highest session maximum; ${e.set_aside.to_str()} bpm, in one session only, is set aside as a likely strap spike"
		}

	# What the athlete typed at setup's zone proposal: Enter or y uses the
	# proposed zones, n asks for a number as setup does without data, a bare
	# number is a threshold heart rate, and `max <bpm>` a maximum one.
	zone_answer : Str -> [Accept, Decline, Threshold(I64), Max(I64), Unreadable]
	zone_answer = |raw| {
		t = Str.with_ascii_lowercased(Str.trim(raw))
		bpm_of = |s|
			match I64.from_str(Str.trim(s)) {
				Ok(b) if plausible_hr(b) => Ok(b)
				_ => Err(Implausible)
			}
		if t == "" or t == "y" or t == "yes" {
			Accept
		} else if t == "n" or t == "no" {
			Decline
		} else if Str.starts_with(t, "max") {
			match bpm_of(Str.drop_prefix(t, "max")) {
				Ok(b) => Max(b)
				Err(_) => Unreadable
			}
		} else {
			match bpm_of(t) {
				Ok(b) => Threshold(b)
				Err(_) => Unreadable
			}
		}
	}

}

# numeric_key: every clause pinned, mutation-checked one at a time. It has no `_max`
# suffix clause: every key ending `_max` also starts `hr_z`, so such a clause would be
# unreachable, and a rule no test can falsify is decoration, not a guard.
expect Config.numeric_key("utc_offset_minutes") == Int
expect Config.numeric_key("last_sync_epoch") == Int
expect Config.numeric_key("strava_expires_at") == Int
expect Config.numeric_key("hr_z1_max") == Decimal
# the per-sport zone keys, which the `_max` suffix does NOT reach -- `hr_z` is the only
# clause that classifies them, and dropping it left the whole suite green
expect Config.numeric_key("hr_z2_max_soccer") == Decimal
expect Config.numeric_key("hr_z4_max_ride") == Decimal
expect Config.numeric_key("timezone") == Free
expect Config.numeric_key("strava_access_token") == Free
expect Config.numeric_key("strava_client_id") == Free

# known_key: the keys the engine looks up a value for. Every clause was mutation-checked
# ALONE — a union of predicates makes it very easy to write an expect that some OTHER
# clause satisfies, so deleting the clause under test leaves the suite green.
expect Config.known_key("timezone") == True
expect Config.known_key("units") == True
# Free, not Int or Decimal — the enum is gated by is_unit_value at the write, and
# numeric_refusal must not also claim "units takes a number".
expect Config.numeric_key("units") == Free
# The write gate: two systems, case and surrounding spaces aside, and everything else
# refused. An unreadable stored value is read as unset, so the refusal is what keeps a
# typo from silently doing nothing while `config get units` echoes the typo back.
expect Config.is_unit_value("metric") == True
expect Config.is_unit_value("imperial") == True
expect Config.is_unit_value("Imperial") == True and Config.unit_canonical(" Imperial ") == "imperial"
expect Config.is_unit_value("miles") == False and Config.is_unit_value("imperal") == False and Config.unit_canonical("us") == ""
expect Config.is_unit_value("") == False
expect Config.known_key("strength_log_weight") and Config.user_settable("strength_log_weight") and Config.numeric_key("strength_log_weight") == Free
expect Config.is_log_weight_value("per_hand") and Config.is_log_weight_value("total") and !(Config.is_log_weight_value("Total")) and !(Config.is_log_weight_value(""))
expect Str.contains(Config.known_key_summary, "strength_log_weight")
expect Config.units_of("imperial") == Imperial
expect Config.units_of("metric") == Metric
expect Config.units_of("") == Metric
expect Config.units_of("nonsense") == Metric
expect Config.known_key("utc_offset_minutes") == True
expect Config.known_key("last_sync_epoch") == True
expect Config.known_key("strava_client_id") == True
expect Config.known_key("strava_expires_at") == True
expect Config.known_key("strava_reads_today") == True
expect Config.known_key("strava_reads_day") == True

# the three real secrets, via `secret_keys` — the read path redacts them and can only
# redact a key it admits exists. Deleting that clause leaves every literal above still
# True, so these are the only lines that kill it.
expect Config.known_key("strava_access_token") == True
expect Config.known_key("strava_refresh_token") == True
expect Config.known_key("strava_client_secret") == True

# ...but NOT through `is_secret`'s fail-open suffix rule.
# `is_secret` returns True for anything ending `_token` / `_secret` on
# purpose, so a future secret is redacted even if unlisted; borrowing it here turned that
# into fail-open RECOGNITION and let typos of the credential keys keep answering
# "(not set)" — issue #254's own scenario, in the family where it matters most.
expect Config.is_secret("strava_acess_token") == True
expect Config.known_key("strava_acess_token") == False
expect Config.known_key("stava_access_token") == False
expect Config.known_key("some_api_token") == False
expect Config.known_key("random_secret") == False

# the DERIVED family is deliberately absent: `config get`/`config set` refuse it by name
# before this predicate runs, so a clause here would be unreachable from every caller.
expect Config.known_key("ftp") == False
expect Config.known_key("ftp_ride") == False

# the zone family, exactly as `Metrics.hr_zone_key_global` and `hr_zone_key` build it. The
# per-sport suffix is the case a literal list cannot cover: `hr_z2_max_ride` appears
# nowhere in the source.
expect Config.known_key("hr_z1_max") == True
expect Config.known_key("hr_z4_max") == True
expect Config.known_key("hr_z2_max_ride") == True
expect Config.known_key("hr_z3_max_soccer") == True
expect Config.known_key("hr_z1_max_standuppaddling") == True
# a per-sport zone key spelled with capitals is read by nothing, since
# `Metrics.hr_zone_key` lowercases the sport, so it is not a key and its
# refusal names the lowercase key analyze reads
expect Config.known_key("hr_z2_max_Ride") == False
expect Config.known_key("hr_z3_max_rowinG") == False
expect Config.zone_key_hint("hr_z2_max_Ride") == "Zone keys name the sport in lowercase: `hr_z2_max_ride`. "
expect Config.zone_key_hint("hr_z2_max_ride") == ""
expect Config.zone_key_hint("Timezone") == ""

# EVERY digit outside 1..4, not just the two bracketing the range: widening the
# bound by ONE (`d <= 53`) made `config set hr_z5_max 200` write a row nothing
# reads, suite green — and hr_z5_max is the likeliest wrong edit, since README
# calls z5 "everything above hr_z4_max". `hr_zone_key` is called only with 1..4.
# user_settable: the split that lets the listing say which rows are YOURS. Every
# clause pinned, because the mutant dropping the zone clause marked the four
# lines README tells a new user to type as "stride's own bookkeeping".
expect Config.user_settable("timezone") == True
expect Config.user_settable("units") == True
expect Config.user_settable("utc_offset_minutes") == True
expect Config.user_settable("hr_z1_max") == True
expect Config.user_settable("hr_z4_max") == True
expect Config.user_settable("hr_z2_max_ride") == True
# ...and stride's own bookkeeping is NOT yours, which is the whole point of the split
expect Config.user_settable("last_sync_epoch") == False
expect Config.user_settable("strava_access_token") == False
expect Config.user_settable("strava_client_id") == False
expect Config.user_settable("strava_reads_day") == False
# ...nor is a derived key, nor a typo — both have their own status
expect Config.user_settable("ftp_ride") == False
expect Config.user_settable("timezon") == False
expect Config.user_settable("hr_z5_max") == False
expect Config.user_settable("") == False

expect Config.known_key("hr_z5_max") == False
expect Config.known_key("hr_z6_max") == False
expect Config.known_key("hr_z7_max") == False
expect Config.known_key("hr_z8_max") == False
expect Config.known_key("hr_z5_max_ride") == False

# the refusal message and the predicate cannot drift: every literal `known_key` accepts is
# named in the summary the message prints. Without this the two are two lists, and they
# drift — a message naming four keys for a predicate accepting twelve, contradicting the
# listing shipped beside it.
expect Str.contains(Config.known_key_summary, "timezone")
expect Str.contains(Config.known_key_summary, "units")
expect Str.contains(Config.known_key_summary, "utc_offset_minutes")
expect Str.contains(Config.known_key_summary, "last_sync_epoch")
expect Str.contains(Config.known_key_summary, "strava_client_id")
expect Str.contains(Config.known_key_summary, "strava_expires_at")
expect Str.contains(Config.known_key_summary, "strava_reads_today")
expect Str.contains(Config.known_key_summary, "strava_reads_day")
expect Str.contains(Config.known_key_summary, "strava_access_token")
expect Str.contains(Config.known_key_summary, "strava_refresh_token")
expect Str.contains(Config.known_key_summary, "strava_client_secret")
expect Str.contains(Config.known_key_summary, "hr_z1_max")
expect Str.contains(Config.known_key_summary, "hr_z4_max")
expect Str.contains(Config.known_key_summary, "hr_z2_max_ride")

# ...and everything the loose first cut (`starts_with("hr_z") and contains("_max")`) let
# through while claiming to be the same shape as ReportHealth's `hr_z[1-4]_max_?*`. Each
# of these answered "(not set)" on a shipped binary; none is producible by any read site.
expect Config.known_key("hr_z9_max") == False
expect Config.known_key("hr_z0_max") == False
expect Config.known_key("hr_zz_max") == False
expect Config.known_key("hr_z1_maximum") == False
expect Config.known_key("hr_z1_maxx") == False
expect Config.known_key("hr_z1_max_") == False
expect Config.known_key("xhr_z1_max") == False
expect Config.known_key("hr_z") == False
expect Config.known_key("hr_z1") == False
expect Config.known_key("power_max") == False

# ...and the point of the whole thing: a typo of a real key is not recognised. Each of
# these is one edit away from a key that is.
expect Config.known_key("timezon") == False
expect Config.known_key("time_zone") == False
expect Config.known_key("utc_offset") == False
expect Config.known_key("") == False
expect Config.known_key("nope") == False
# not a prefix match: a real key with anything appended is a different key
expect Config.known_key("timezone_x") == False

expect Config.is_secret("strava_access_token") == True
expect Config.is_secret("strava_refresh_token") == True
expect Config.is_secret("strava_client_secret") == True
expect Config.is_secret("ftp") == False
expect Config.is_secret("timezone") == False
expect Config.is_secret("") == False

# fail-closed suffix rule: a future secret key is caught even if not in the list
expect Config.is_secret("strava_webhook_secret") == True

# derived keys: every ftp_<sport> is refused, including sports that do not exist yet —
# the engine derives per sport from data, so there is no list to keep current
expect Config.is_derived("ftp_ride") == True
expect Config.is_derived("ftp_rowing") == True
expect Config.is_derived("ftp_kitesurfing") == True
expect Config.is_derived("ftp") == True

# ...and nothing else is. HR zones, the time anchor and the credentials stay configurable
expect Config.is_derived("hr_z1_max") == False
expect Config.is_derived("timezone") == False
expect Config.is_derived("utc_offset_minutes") == False
expect Config.is_derived("strava_client_id") == False
expect Config.is_derived("") == False
expect Config.is_secret("some_api_token") == True
# ...but public / neutral keys are NOT swept in
expect Config.is_secret("strava_client_id") == False
expect Config.is_secret("strava_expires_at") == False
expect Config.is_secret("ftp_ride") == False

# the weather place: three keys a person sets, the coordinates parsed as numbers
expect Config.known_key("weather_lat") and Config.known_key("weather_lon") and Config.known_key("weather_place")
expect Config.user_settable("weather_lat") and Config.user_settable("weather_lon") and Config.user_settable("weather_place")
expect Config.numeric_key("weather_lat") == Decimal and Config.numeric_key("weather_lon") == Decimal and Config.numeric_key("weather_place") == Free
expect Str.contains(Config.known_key_summary, "weather_lat") and Str.contains(Config.known_key_summary, "weather_lon") and Str.contains(Config.known_key_summary, "weather_place")
expect Config.user_settable("weather_lat_x") == False and Config.known_key("weather") == False

# a coordinate outside its range is refused, its edges accepted
expect Config.coord_refusal("weather_lat", 90.0) == "" and Config.coord_refusal("weather_lat", -90.0) == ""
expect Config.coord_refusal("weather_lat", 90.01) == "weather_lat takes a value from -90 to 90" and Config.coord_refusal("weather_lat", -91.0) != ""
expect Config.coord_refusal("weather_lon", 180.0) == "" and Config.coord_refusal("weather_lon", 100.0) == "" and Config.coord_refusal("weather_lon", -180.5) == "weather_lon takes a value from -180 to 180"

# stored to two decimals, whatever was typed
expect Config.coord_stored(41.8781) == "41.88" and Config.coord_stored(-87.6298) == "-87.63"
expect Config.coord_stored(-0.004) == "0.00" and Config.coord_stored(-0.05) == "-0.05" and Config.coord_stored(7.0) == "7.00" and Config.coord_stored(-180.0) == "-180.00"

# the weather base: Open-Meteo's two hosts or loopback, the same exact-host test
expect Config.weather_base_allowed("https://api.open-meteo.com") and Config.weather_base_allowed("https://geocoding-api.open-meteo.com") and Config.weather_base_allowed("http://127.0.0.1:8781")
expect !(Config.weather_base_allowed("https://api.open-meteo.com.attacker.tld")) and !(Config.weather_base_allowed("http://127.0.0.1:8781@attacker.tld")) and !(Config.weather_base_allowed("https://www.strava.com")) and !(Config.weather_base_allowed("http://api.open-meteo.com"))

# api-base allow-list: EXACT hosts only — real Strava (https) or loopback (http, e2e mock)
expect Config.api_base_allowed("https://www.strava.com") == True
expect Config.api_base_allowed("http://127.0.0.1:8799") == True
expect Config.api_base_allowed("http://localhost:8799") == True
expect Config.api_base_allowed("http://localhost/mock") == True
# cleartext to a non-loopback host is the exfil vector — rejected
expect Config.api_base_allowed("http://attacker.tld") == False
expect Config.api_base_allowed("ftp://x") == False
expect Config.api_base_allowed("") == False
# the subdomain trick: a host that merely STARTS WITH an allowed host is rejected
expect Config.api_base_allowed("http://localhost.attacker.tld") == False
expect Config.api_base_allowed("http://127.0.0.1.attacker.tld") == False
expect Config.api_base_allowed("https://www.strava.com.attacker.tld") == False
# TLS to an arbitrary host no longer passes — secrets would still reach the endpoint
expect Config.api_base_allowed("https://evil.example") == False
# the userinfo bypass: `host:port@realhost` — a URL parser resolves the host to realhost
expect Config.api_base_allowed("http://localhost:8799@attacker.tld") == False
expect Config.api_base_allowed("http://127.0.0.1:8799@attacker.tld") == False
# a non-numeric or empty "port" is rejected (only a real numeric port is a port)
expect Config.api_base_allowed("http://localhost:@attacker.tld") == False
expect Config.api_base_allowed("http://localhost:8x") == False
# a numeric port, optionally with a path, is still allowed
expect Config.api_base_allowed("http://localhost:8799/mock/v3") == True
expect Config.api_base_allowed("https://www.strava.com:443") == True

# setup walks its steps in order and resumes at the first unmet one
expect {
	none = { db: Bool.False, client: Bool.False, token: Bool.False, timezone: Bool.False, listed: Bool.False, zones: Bool.False, synced: Bool.False }
	tz = { ..none, db: Bool.True, client: Bool.True, token: Bool.True, timezone: Bool.True }
	Config.setup_next(none) == "init"
		and Config.setup_next({ ..none, db: Bool.True }) == "strava_app"
		and Config.setup_next({ ..none, db: Bool.True, client: Bool.True }) == "authorize"
		and Config.setup_next({ ..none, db: Bool.True, client: Bool.True, token: Bool.True }) == "timezone"
		and Config.setup_next(tz) == "activities"
		and Config.setup_next({ ..tz, listed: Bool.True }) == "zones"
		and Config.setup_next({ ..tz, listed: Bool.True, zones: Bool.True }) == "sync"
		and Config.setup_next({ ..tz, listed: Bool.True, zones: Bool.True, synced: Bool.True }) == "done"
}
# the zones step comes after the activity list, whose heart rates it proposes from
expect Config.setup_next({ db: Bool.True, client: Bool.True, token: Bool.True, timezone: Bool.True, listed: Bool.False, zones: Bool.True, synced: Bool.False }) == "activities"
# a step already satisfied is skipped even when an earlier one is not
expect Config.setup_next({ db: Bool.True, client: Bool.False, token: Bool.False, timezone: Bool.True, listed: Bool.True, zones: Bool.True, synced: Bool.False }) == "strava_app"

# the max HR estimate: a strap spike in one session is the value dropped
expect Config.max_hr_estimate([150.0, 209.0, 187.0, 186.0]) == Estimate({ max: 187, set_aside: 209 })
# a maximum reached in two sessions stands, the spike notwithstanding
expect Config.max_hr_estimate([187.0, 209.0, 187.0]) == Estimate({ max: 187, set_aside: 209 })
# two sessions at the top: that value, nothing set aside
expect Config.max_hr_estimate([187.0, 150.0, 187.0]) == Estimate({ max: 187, set_aside: 0 })
expect Config.estimate_basis({ max: 187, set_aside: 0 }) == "the highest your sessions reached, in two of them"
expect Config.estimate_basis({ max: 186, set_aside: 209 }) == "the second-highest session maximum; 209 bpm, in one session only, is set aside as a likely strap spike"
# an implausible value is dropped before counting, and fractions round
expect Config.max_hr_estimate([250.0, 175.4, 168.6]) == Estimate({ max: 169, set_aside: 175 })
# one session, or none, is not corroborated: no estimate
expect Config.max_hr_estimate([187.0]) == NoEstimate
expect Config.max_hr_estimate([]) == NoEstimate
expect Config.max_hr_estimate([300.0, 20.0, 181.0]) == NoEstimate
# ...and the zones it gives go through the max-HR rule, 90 % of max as threshold
expect Config.zone_bounds(Max(175)) == [134, 141, 149, 156]

# the answer at the zone proposal
expect Config.zone_answer("") == Accept and Config.zone_answer(" Y ") == Accept and Config.zone_answer("yes") == Accept
expect Config.zone_answer("n") == Decline
expect Config.zone_answer("165") == Threshold(165)
expect Config.zone_answer("max 190") == Max(190) and Config.zone_answer("MAX190") == Max(190)
expect Config.zone_answer("500") == Unreadable and Config.zone_answer("max") == Unreadable and Config.zone_answer("soon") == Unreadable

# the code from a bare paste, or from the whole redirected URL
expect Config.oauth_code("  abc123 ") == Ok("abc123")
expect Config.oauth_code("http://localhost/?state=&code=abc123&scope=read,activity:read_all") == Ok("abc123")
expect Config.oauth_code("http://127.0.0.1:53111/?code=xyz&scope=read") == Ok("xyz")
expect Config.oauth_code("code=abc123") == Ok("abc123")
# a redirect to any host but this machine is not Strava's, whatever it carries
expect Config.oauth_code("https://evil.example/?code=abc") == Err(NoCode)
expect Config.oauth_code("http://localhost.evil.example/?code=abc") == Err(NoCode)
expect Config.oauth_param("http://127.0.0.1:5311/?state=s1&code=xyz", "state") == Ok("s1")
expect Config.oauth_param("http://127.0.0.1:5311/?code=xyz", "state") == Err(Missing)
# Strava's refusal redirect, an empty code and an empty paste carry no code
expect Config.oauth_code("http://localhost/?state=&error=access_denied") == Err(NoCode)
expect Config.oauth_code("http://localhost/?code=&scope=read") == Err(NoCode)
expect Config.oauth_code("   ") == Err(NoCode)

# the timezone from each OS's source
expect Config.tz_from_link("/var/db/timezone/zoneinfo/America/Chicago") == Ok("America/Chicago")
expect Config.tz_from_link("/usr/share/zoneinfo/Europe/Madrid") == Ok("Europe/Madrid")
expect Config.tz_from_link("../usr/share/zoneinfo/posix/Asia/Tokyo") == Ok("Asia/Tokyo")
expect Config.tz_from_link("/usr/share/zoneinfo/UTC") == Ok("UTC")
expect Config.tz_from_link("/etc/localtime") == Err(NoZone)
expect Config.tz_from_env("America/Chicago") == Ok("America/Chicago")
expect Config.tz_from_env(":Europe/Berlin") == Ok("Europe/Berlin")
expect Config.tz_from_env("UTC") == Ok("UTC")
expect Config.tz_from_env("/usr/share/zoneinfo/America/Denver") == Ok("America/Denver")
expect Config.tz_from_env("CST6CDT") == Err(NoZone)
expect Config.tz_from_env("EST5EDT,M3.2.0,M11.1.0") == Err(NoZone)
expect Config.tz_from_env("") == Err(NoZone)
# the zone database: a link is a zone as a file is, so where UTC is a link a
# name with no entry is refused and an alias kept as a link is known
expect Config.zone_in_database("Not/AZone", Link, Absent) == False
expect Config.zone_in_database("US/Central", Link, Link) == True
expect Config.zone_in_database("US/Central", File, Link) == True
expect Config.zone_in_database("America/Chicago", File, File) == True
expect Config.zone_in_database("Not/AZone", File, Absent) == False
expect Config.zone_in_database("Any/Name", Absent, Absent) == True
expect Config.zone_in_database("UTC", Absent, Absent) == True
expect Config.zone_in_database("Chicago", File, File) == False
expect Config.zone_in_database("../etc/passwd", File, File) == False
expect Config.tz_from_windows("Central Standard Time") == Ok("America/Chicago")
expect Config.tz_from_windows("W. Europe Standard Time") == Ok("Europe/Berlin")
expect Config.tz_from_windows("Martian Standard Time") == Err(NoZone)

# zone bounds from threshold HR, rounded to the nearest beat; a max HR goes
# through an estimated threshold of 90% of max (185 -> 167), so both inputs
# land in one zone system
expect Config.zone_bounds(Threshold(165)) == [140, 147, 155, 163]
expect Config.zone_bounds(Max(185)) == [142, 149, 157, 165] and Config.zone_bounds(Max(185)) == Config.zone_bounds(Threshold(167))
# every bound ascends, so each zone is non-empty
expect {
	b = Config.zone_bounds(Threshold(150))
	List.get(b, 0).ok_or(0) < List.get(b, 1).ok_or(0) and List.get(b, 1).ok_or(0) < List.get(b, 2).ok_or(0) and List.get(b, 2).ok_or(0) < List.get(b, 3).ok_or(0)
}
expect Config.plausible_hr(35) and Config.plausible_hr(220) and !(Config.plausible_hr(34)) and !(Config.plausible_hr(221))

# the human screen's step text names no payload field, at every step and
# with or without a proposal
expect {
	fields = ["authorize_url", "timezone_detected", "zone_bounds_proposed", "max_hr_proposed", "resume_at", "next_step"]
	texts = List.join(List.map(List.append(Config.setup_steps, "done"), |s| [Config.setup_human(s, "America/Chicago", 175, [134, 141, 149, 156]), Config.setup_human(s, "", 0, [])]))
	List.all(texts, |t| !(List.any(fields, |f| Str.contains(t, f))))
		and Str.contains(Config.setup_human("authorize", "", 0, []), "Run `stride setup` in a terminal")
		and Str.contains(Config.setup_human("zones", "", 175, [134, 141, 149, 156]), "134 / 141 / 149 / 156 bpm")
}

# a seam is admitted or refused by these lists, and a refused one is never the real host
expect Seam.judge("http://127.0.0.1:8781", Config.weather_base_allowed) == Allowed("http://127.0.0.1:8781")
expect Seam.judge("http://evil.example", Config.weather_base_allowed) == Refused and Seam.judge("https://api.open-meteo.com.evil.example", Config.weather_base_allowed) == Refused
expect Seam.judge("https://www.strava.com", Config.api_base_allowed) == Allowed("https://www.strava.com") and Seam.judge("https://evil.example", Config.api_base_allowed) == Refused
expect Config.api_base_allowed("http://[::1]:8799") and Config.weather_base_allowed("http://[::1]:8781")
expect Str.starts_with(Seam.refused_base, "http://127.0.0.1:") and Config.api_base_allowed(Seam.refused_base)

# the home rule: on Windows USERPROFILE wins over any HOME, the window's launcher
# opening `%USERPROFILE%\.stride`, and a HOME naming another folder is kept as
# `other` so a database left there can be found
expect Config.home_rule({ windows: True, home: Set("/c/Users/msys"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "C:\\Users\\msys" })
expect Config.home_rule({ windows: True, home: Set("H:\\"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "H:\\" })
expect Config.home_rule({ windows: True, home: Unset, userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
# ...a HOME naming the same folder in another spelling, or no Windows folder, is no other
expect Config.home_rule({ windows: True, home: Set("/c/users/ath/"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
expect Config.home_rule({ windows: True, home: Set("/home/ath"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "C:\\Users\\ath", variable: "USERPROFILE", sep: "\\", other: "" })
# ...with USERPROFILE unset or empty, an MSYS HOME is read as the Windows path it names
expect Config.home_rule({ windows: True, home: Set("/c/Users/ath"), userprofile: Unset }) == Ok({ dir: "C:\\Users\\ath", variable: "HOME", sep: "\\", other: "" })
expect Config.home_rule({ windows: True, home: Set("C:/Users/ath"), userprofile: Set("") }) == Ok({ dir: "C:\\Users\\ath", variable: "HOME", sep: "\\", other: "" })
# ...and every refusal names the variable and the value it rejected
expect Config.home_rule({ windows: True, home: Unset, userprofile: Unset }) == Err(NoHome("neither USERPROFILE nor HOME is set; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Config.home_rule({ windows: True, home: Set("/home/ath"), userprofile: Unset }) == Err(NoHome("USERPROFILE is unset and HOME is '/home/ath', which names no Windows folder; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Config.home_rule({ windows: True, home: Unreadable, userprofile: Unset }) == Err(NoHome("USERPROFILE is unset and HOME is set but its value is not readable text; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
# ...USERPROFILE is held to the same test as HOME, and an unreadable one never falls back
expect Config.home_rule({ windows: True, home: Set("C:\\Users\\ath"), userprofile: Set("Users\\ath") }) == Err(NoHome("USERPROFILE is 'Users\\ath', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Config.home_rule({ windows: True, home: Unset, userprofile: Set("\"C:\\Users\\ath\"") }) == Err(NoHome("USERPROFILE is '\"C:\\Users\\ath\"', which is not an absolute Windows path (a drive path such as C:\\Users\\you, or \\\\host\\share); set USERPROFILE to your profile folder, such as C:\\Users\\you"))
expect Config.home_rule({ windows: True, home: Set("C:\\Users\\ath"), userprofile: Unreadable }) == Err(NoHome("USERPROFILE is set but its value is not readable text; set USERPROFILE to your profile folder, such as C:\\Users\\you"))
# elsewhere HOME decides alone, kept exactly as given
expect Config.home_rule({ windows: False, home: Set("/Users/ath"), userprofile: Set("C:\\Users\\ath") }) == Ok({ dir: "/Users/ath", variable: "HOME", sep: "/", other: "" })
expect Config.home_rule({ windows: False, home: Set("/c/Users/ath"), userprofile: Unset }) == Ok({ dir: "/c/Users/ath", variable: "HOME", sep: "/", other: "" })
expect Config.home_rule({ windows: False, home: Unset, userprofile: Set("C:\\Users\\ath") }) == Err(NoHome("HOME is not set; set HOME to your home directory"))
expect Config.home_rule({ windows: False, home: Unreadable, userprofile: Unset }) == Err(NoHome("HOME is set but its value is not readable text; set HOME to your home directory"))
# the MSYS, Cygwin, drive, UNC and refused shapes of a Windows path
expect Config.windows_path("/c/Users/ath") == Ok("C:\\Users\\ath")
expect Config.windows_path("/d") == Ok("D:\\") and Config.windows_path("/d/") == Ok("D:\\")
expect Config.windows_path("/cygdrive/e/home/ath") == Ok("E:\\home\\ath")
expect Config.windows_path("C:\\Users\\ath") == Ok("C:\\Users\\ath") and Config.windows_path("H:\\") == Ok("H:\\")
expect Config.windows_path("\\\\host\\share\\ath") == Ok("\\\\host\\share\\ath")
expect Config.windows_path("/home/ath") == Err(NotNative) and Config.windows_path("/") == Err(NotNative)
expect Config.windows_path("ath") == Err(NotNative) and Config.windows_path("") == Err(NotNative)
expect Config.windows_path("C:") == Err(NotNative) and Config.windows_path("\\\\") == Err(NotNative)
expect Config.windows_path("\"C:\\Users\\ath\"") == Err(NotNative) and Config.windows_path("C:\\Users\\ath\"") == Err(NotNative)
# a database under HOME's folder, none under USERPROFILE's: both files named and
# one command that moves it, a quote in a path doubled for PowerShell
expect Config.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: False, other_exists: True }) == "no database at C:\\Users\\ath\\.stride\\db.sqlite, where USERPROFILE places it, but one exists at H:\\.stride\\db.sqlite, under the folder HOME names, where earlier versions of stride kept it. Close the Stride app, then move it in PowerShell: Get-ChildItem -LiteralPath 'H:\\.stride' -Filter 'db.sqlite*' | Move-Item -Destination (New-Item -ItemType Directory -Force -Path 'C:\\Users\\ath\\.stride').FullName"
expect Str.contains(Config.elsewhere_note({ dir: "C:\\Users\\O'Neil", other: "H:\\x", db_exists: False, other_exists: True }), "-Path 'C:\\Users\\O''Neil\\.stride'")
# ...and nothing to say when USERPROFILE's folder has one, HOME's has none, or there is no other
expect Config.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: True, other_exists: True }) == ""
expect Config.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\", db_exists: False, other_exists: False }) == ""
expect Config.elsewhere_note({ dir: "C:\\Users\\ath", other: "", db_exists: False, other_exists: True }) == ""
# ...a folder with `[` or `]` in its name is read literally, never as a wildcard
expect Str.contains(Config.elsewhere_note({ dir: "C:\\Users\\ath", other: "H:\\[old]", db_exists: False, other_exists: True }), "Get-ChildItem -LiteralPath 'H:\\[old]\\.stride' -Filter 'db.sqlite*' | Move-Item")
# one folder however its separators and case are written, and a space is no separator
expect Config.same_windows_dir("C:/Users//Ath\\", "c:\\users\\ath")
expect !(Config.same_windows_dir("C:\\a b", "C:\\a\\b")) and !(Config.same_windows_dir("C:\\ab", "C:\\a\\b"))
# the trace's layers are a key the window writes and the engine lists as its
# own bookkeeping, not a person's setting, and take only Bus's spelling
expect Config.known_key(Bus.layers_key) and !(Config.user_settable(Bus.layers_key)) and Str.contains(Config.known_key_summary, Bus.layers_key)
expect Config.is_layers_value("blocks,heart_rate") and Config.is_layers_value("none") and !(Config.is_layers_value("hr")) and Config.numeric_key(Bus.layers_key) == Free
# the coach panel's flag is a person's setting, on or off and nothing else
expect Config.known_key(Bus.coach_key) and Config.user_settable(Bus.coach_key) and Str.contains(Config.known_key_summary, Bus.coach_key)
expect Config.is_coach_value("on") and Config.is_coach_value("off") and !(Config.is_coach_value("yes")) and !(Config.is_coach_value("ON")) and Config.numeric_key(Bus.coach_key) == Free

# the athlete's age is a whole number they set, read by the zone check
expect Config.known_key("age") and Config.user_settable("age") and Config.numeric_key("age") == Int and Str.contains(Config.known_key_summary, "age (whole years")
# what the coach panel runs is a person's setting, one of three programs
expect Config.known_key(Bus.agent_key) and Config.user_settable(Bus.agent_key) and Str.contains(Config.known_key_summary, Bus.agent_key)
expect Config.is_agent_value("claude") and Config.is_agent_value("codex") and Config.is_agent_value("shell") and !(Config.is_agent_value("Claude")) and !(Config.is_agent_value("")) and Config.numeric_key(Bus.agent_key) == Free
