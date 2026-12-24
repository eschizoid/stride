import Db
import Output
import Sql
import Config
import Dates
import Render
import RenderWeather
import core.Weather
import net.Body
import net.Client
import net.Seam
import net.Status as Reply
import pf.Http
import pf.Env
import pf.OsStr
import pf.Path
import http.Response

# ── weather for planning, from Open-Meteo (ADR 0023) ─────────────────────
#
# The CLI fetches; every surface reads. One GET to the forecast API stores a
# 16-day daily forecast for the configured place in `weather_days` and
# `weather_fetch` (mirror tier), and every reader goes through the
# `weather_forecast` view. `sync` and `stride weather` fetch when the stored
# forecast is older than three hours or was fetched for another place or
# timezone; `stride weather --refresh` fetches regardless. A fetch that fails
# keeps the stored forecast and its fetch time, records why, and fails no
# command. `stride weather place <name>` asks the geocoding API for the place
# once and stores its coordinates.
#
# The request builder, the answer decoders, the fetch rule and the payload
# block are pure and pinned by the expects at the bottom; the effects are a
# thin skin over them.
OpenMeteo :: [].{
	# ── the request ──────────────────────────────────────────────────────

	forecast_base : Str
	forecast_base = "https://api.open-meteo.com"

	geocoding_base : Str
	geocoding_base = "https://geocoding-api.open-meteo.com"

	# a stored forecast younger than this is current, and nothing is fetched
	refetch_secs : I64
	refetch_secs = 10800

	# the whole exchange, body included
	timeout_ms : U64
	timeout_ms = 10000

	# the nine daily variables, in the order the table stores them
	daily_vars : List(Str)
	daily_vars = [
		"temperature_2m_max",
		"temperature_2m_min",
		"apparent_temperature_max",
		"apparent_temperature_min",
		"precipitation_sum",
		"precipitation_probability_max",
		"wind_speed_10m_max",
		"wind_gusts_10m_max",
		"weather_code",
	]

	# Bytes outside RFC 3986's unreserved set are percent-encoded, so a place
	# name with a space, a comma or a letter outside ASCII reaches the API as
	# typed.
	url_encode : Str -> Str
	url_encode = |s| {
		hex = |n| (List.get(Str.to_utf8("0123456789ABCDEF"), n.to_u64())) ?? '0'
		bytes = List.join(
			List.map(
				Str.to_utf8(s),
				|b|
					if (b >= 'A' and b <= 'Z') or (b >= 'a' and b <= 'z') or (b >= '0' and b <= '9') or b == '-' or b == '_' or b == '.' or b == '~' {
						[b]
					} else {
						['%', hex(b // 16), hex(b % 16)]
					},
			),
		)
		Str.from_utf8_lossy(bytes)
	}

	# the days one request asks for, today first
	forecast_days : U64
	forecast_days = 16

	# One GET: the place's coordinates as the config stores them, the nine
	# daily variables over `forecast_days` days in SI units, and the timezone
	# the days are counted in (a zone name, or `auto` for the zone of the
	# coordinates).
	forecast_url : Str, Str, Str, Str -> Str
	forecast_url = |base, lat, lon, tz|
		"${base}/v1/forecast?latitude=${url_encode(lat)}&longitude=${url_encode(lon)}&daily=${Str.join_with(daily_vars, ",")}&forecast_days=${forecast_days.to_str()}&temperature_unit=celsius&wind_speed_unit=ms&precipitation_unit=mm&timeformat=iso8601&timezone=${url_encode(tz)}"

	# up to five places matching a name
	search_url : Str, Str -> Str
	search_url = |base, name| "${base}/v1/search?name=${url_encode(name)}&count=5&language=en&format=json"

	# The timezone the request names: the configured zone when the engine
	# resolves one, so a forecast day is the athlete's calendar day, and
	# otherwise `auto`, the zone of the coordinates. A fixed offset is not a
	# zone name the API takes.
	request_zone : Db.TimeMode -> { tz : Str, source : Str }
	request_zone = |mode|
		match mode {
			Zone(name, _) => { tz: name, source: "config" }
			_ => { tz: "auto", source: "location" }
		}

	# ── the answer ───────────────────────────────────────────────────────

	# A value the answer carries, or a `null` in its place.
	Cell : [Val(F64), Null]

	DayRow : {
		date : Str,
		temp_max_c : Cell,
		temp_min_c : Cell,
		feels_max_c : Cell,
		feels_min_c : Cell,
		precip_mm : Cell,
		rain_chance_pct : Cell,
		wind_max_ms : Cell,
		gust_max_ms : Cell,
		weather_code : Cell,
	}

	Forecast : { timezone : Str, utc_offset_seconds : I64, grid_lat : F64, grid_lon : F64, elevation_m : Cell, days : List(DayRow) }

	DailyResp : {
		time : List(Str),
		temperature_2m_max : Try(List(F64), [Missing]),
		temperature_2m_min : Try(List(F64), [Missing]),
		apparent_temperature_max : Try(List(F64), [Missing]),
		apparent_temperature_min : Try(List(F64), [Missing]),
		precipitation_sum : Try(List(F64), [Missing]),
		precipitation_probability_max : Try(List(F64), [Missing]),
		wind_speed_10m_max : Try(List(F64), [Missing]),
		wind_gusts_10m_max : Try(List(F64), [Missing]),
		weather_code : Try(List(F64), [Missing]),
	}

	ForecastResp : { timezone : Str, utc_offset_seconds : I64, latitude : F64, longitude : F64, elevation : Try(F64, [Missing]), daily : DailyResp }

	# The builtin decoder refuses a `null` inside a typed number array, and a
	# daily array carries one wherever a model has no value for a day. Each
	# array element that is `null` becomes this sentinel before decoding and
	# Null after it: no temperature, amount, speed, percentage or WMO code
	# reaches it.
	null_sentinel : F64
	null_sentinel = -99999.0

	cell : F64 -> Cell
	cell = |v| if (v < -9999.0) Null else Val(v)

	nulls_to_sentinel : Str -> Str
	nulls_to_sentinel = |text|
		List.fold(
			["[null", ",null", ", null", "[ null"],
			text,
			|acc, pat| Str.replace_each(acc, pat, Str.replace_each(pat, "null", "-99999")),
		)

	# The answer, decoded and checked: a non-empty `daily.time` of canonical
	# dates, and every variable present the same length as it. A variable the
	# answer leaves out is all Null. Err names what was wrong, in words.
	decode_forecast : Str -> Try(Forecast, Str)
	decode_forecast = |text| {
		decoded : Try(ForecastResp, _)
		decoded = Json.parse(nulls_to_sentinel(text))
		match decoded {
			Err(_) => Err("the answer was not a forecast stride can read")
			Ok(r) => {
				n = List.len(r.daily.time)
				arrays = [r.daily.temperature_2m_max, r.daily.temperature_2m_min, r.daily.apparent_temperature_max, r.daily.apparent_temperature_min, r.daily.precipitation_sum, r.daily.precipitation_probability_max, r.daily.wind_speed_10m_max, r.daily.wind_gusts_10m_max, r.daily.weather_code]
				uneven = List.any(
					arrays,
					|a|
						match a {
							Ok(vs) => List.len(vs) != n
							Err(_) => Bool.False
						},
				)
				if n == 0 {
					Err("the answer held no days")
				} else if uneven {
					Err("the answer's daily arrays differ in length")
				} else if !(List.all(r.daily.time, Dates.is_canonical_date)) {
					Err("the answer's dates were not YYYY-MM-DD")
				} else {
					at = |a, i|
						match a {
							Ok(vs) => cell((List.get(vs, i)) ?? null_sentinel)
							Err(_) => Null
						}
					days = List.map_with_index(
						r.daily.time,
						|date, i| {
							date,
							temp_max_c: at(r.daily.temperature_2m_max, i),
							temp_min_c: at(r.daily.temperature_2m_min, i),
							feels_max_c: at(r.daily.apparent_temperature_max, i),
							feels_min_c: at(r.daily.apparent_temperature_min, i),
							precip_mm: at(r.daily.precipitation_sum, i),
							rain_chance_pct: at(r.daily.precipitation_probability_max, i),
							wind_max_ms: at(r.daily.wind_speed_10m_max, i),
							gust_max_ms: at(r.daily.wind_gusts_10m_max, i),
							weather_code: at(r.daily.weather_code, i),
						},
					)
					elevation_m = match r.elevation {
						Ok(e) => cell(e)
						Err(_) => Null
					}
					Ok({ timezone: r.timezone, utc_offset_seconds: r.utc_offset_seconds, grid_lat: r.latitude, grid_lon: r.longitude, elevation_m, days })
				}
			}
		}
	}

	# the `reason` of an error answer, `{"error": true, "reason": "..."}`;
	# "" when the body is not one
	api_reason : Str -> Str
	api_reason = |text| {
		decoded : Try({ reason : Str }, _)
		decoded = Body.parse(text)
		match decoded {
			Ok(r) => r.reason
			Err(_) => ""
		}
	}

	GeoHit : { name : Str, latitude : F64, longitude : F64, country : Try(Str, [Missing]), admin1 : Try(Str, [Missing]), timezone : Try(Str, [Missing]) }

	Match : { name : Str, region : Str, country : Str, lat : F64, lon : F64, timezone : Str }

	# The places a search found, in the API's order; an empty list when it
	# found none (the answer then has no `results` key).
	decode_search : Str -> Try(List(Match), Str)
	decode_search = |text| {
		decoded : Try({ results : Try(List(GeoHit), [Missing]) }, _)
		decoded = Json.parse(text)
		match decoded {
			Err(_) => Err("the answer was not a place search stride can read")
			Ok(r) =>
				match r.results {
					Err(_) => Ok([])
					Ok(hits) =>
						Ok(
							List.map(
								hits,
								|h| {
									name: h.name,
									region: h.admin1 ?? "",
									country: h.country ?? "",
									lat: h.latitude,
									lon: h.longitude,
									timezone: h.timezone ?? "",
								},
							),
						)
				}
		}
	}

	# a match as one name: `Chicago, Illinois, United States`, a part that
	# repeats the one before it left out
	match_label : Match -> Str
	match_label = |m| {
		parts = List.fold(
			[m.name, m.region, m.country],
			[],
			|acc, p| if (p == "" or List.last(acc) == Ok(p)) acc else List.append(acc, p),
		)
		Str.join_with(parts, ", ")
	}

	# ── the rule ─────────────────────────────────────────────────────────

	# Whether a run fetches. No place, nothing to fetch. A forced refresh
	# fetches. Otherwise a run fetches when no forecast is stored, when fewer
	# days are stored than the last fetch stored (a deleted forecast costs one
	# fetch), when the stored one was fetched for another place or timezone than
	# the config names now, or when it is older than `refetch_secs`.
	due : { place : Bool, forced : Bool, fetched_known : Bool, fetched_at : I64, days_stored : I64, days_fetched : I64, matches : Bool, now : I64 } -> [NoPlace, Refresh, Stale, Fresh]
	due = |s|
		if !(s.place) {
			NoPlace
		} else if s.forced {
			Refresh
		} else if !(s.fetched_known) or s.days_stored == 0 or s.days_stored < s.days_fetched or !(s.matches) or s.now - s.fetched_at > refetch_secs {
			Stale
		} else {
			Fresh
		}

	due_reason : [NoPlace, Refresh, Stale, Fresh] -> Str
	due_reason = |d|
		match d {
			NoPlace => "no_place"
			Refresh => "refresh"
			Stale => "stale"
			Fresh => "fresh"
		}

	# ── what the database holds ──────────────────────────────────────────

	Place : { known : Bool, lat_text : Str, lon_text : Str, lat : F64, lon : F64, name : Str }

	# the configured place; a coordinate that is absent or not a number
	# leaves the place unknown (`config set` refuses one that is not)
	place_of : Str, Str, Str -> Place
	place_of = |lat_text, lon_text, name| {
		la = Dates.arg_f64(Str.trim(lat_text))
		lo = Dates.arg_f64(Str.trim(lon_text))
		match (la, lo) {
			(Ok(lat), Ok(lon)) => {
				known : Bool
				known = Bool.True
				{ known, lat_text: Str.trim(lat_text), lon_text: Str.trim(lon_text), lat, lon, name: if (Str.trim(name) == "") "${Str.trim(lat_text)}, ${Str.trim(lon_text)}" else Str.trim(name) }
			}
			_ => {
				known : Bool
				known = Bool.False
				{ known, lat_text: "", lon_text: "", lat: 0.0, lon: 0.0, name: "" }
			}
		}
	}

	# The fetch row: `days_stored` is how many days the tables hold now and
	# `days_fetched` how many the last fetch stored; `first_day` and `last_day`
	# are the day numbers of the first and last stored day, 0 when none is.
	Status : { fetched_known : Bool, fetched_at : I64, matches_config : Bool, last_error : Str, timezone : Str, tz_source : Str, place : Str, days_stored : I64, days_fetched : I64, first_day : I64, last_day : I64 }

	no_status : Status
	no_status = { fetched_known: Bool.False, fetched_at: 0, matches_config: Bool.False, last_error: "", timezone: "", tz_source: "", place: "", days_stored: 0, days_fetched: 0, first_day: 0, last_day: 0 }

	# A stored day as the view gives it: each group known only when every value
	# in it is stored, and an unknown group's magnitudes 0.
	Stored : { date : Str, day : Weather.Day }

	# ── the published block ──────────────────────────────────────────────

	BlockDay : {
		date : Str,
		forecast_known : Bool,
		absent_reason_code : Str,
		temp_known : Bool,
		temp_max_c : F64,
		temp_min_c : F64,
		feels_known : Bool,
		feels_max_c : F64,
		feels_min_c : F64,
		precip_known : Bool,
		precip_mm : F64,
		rain_chance_known : Bool,
		rain_chance_pct : F64,
		wind_known : Bool,
		wind_max_mps : F64,
		gust_max_mps : F64,
		code_known : Bool,
		weather_code : I64,
		conditions : Str,
	}

	Block : {
		place_known : Bool,
		place : Str,
		lat : F64,
		lon : F64,
		timezone : Str,
		timezone_source : Str,
		fetched_known : Bool,
		fetched_at : Str,
		stale : Bool,
		matches_config : Bool,
		last_error : Str,
		days : List(BlockDay),
	}

	empty_day : Weather.Day
	empty_day = {
		temp_known: Bool.False,
		temp_max_c: 0.0,
		temp_min_c: 0.0,
		feels_known: Bool.False,
		feels_max_c: 0.0,
		feels_min_c: 0.0,
		precip_known: Bool.False,
		precip_mm: 0.0,
		rain_chance_known: Bool.False,
		rain_chance_pct: 0.0,
		wind_known: Bool.False,
		wind_max_ms: 0.0,
		gust_max_ms: 0.0,
		code_known: Bool.False,
		weather_code: 0,
	}

	block_day : Str, Bool, Str, Weather.Day -> BlockDay
	block_day = |date, forecast_known, absent_reason_code, d| {
		date,
		forecast_known,
		absent_reason_code,
		temp_known: d.temp_known,
		temp_max_c: d.temp_max_c,
		temp_min_c: d.temp_min_c,
		feels_known: d.feels_known,
		feels_max_c: d.feels_max_c,
		feels_min_c: d.feels_min_c,
		precip_known: d.precip_known,
		precip_mm: d.precip_mm,
		rain_chance_known: d.rain_chance_known,
		rain_chance_pct: d.rain_chance_pct,
		wind_known: d.wind_known,
		wind_max_mps: d.wind_max_ms,
		gust_max_mps: d.gust_max_ms,
		code_known: d.code_known,
		weather_code: d.weather_code,
		conditions: if (d.code_known) Weather.conditions(d.weather_code) else "",
	}

	# Why a day (a day number) has no forecast, by core.Weather's rule, which
	# the window reads too.
	absence : Bool, Status, I64 -> Str
	absence = |place_known, st, day| Weather.absence({ place_known, fetched_known: st.fetched_known, days_stored: st.days_stored, first: st.first_day, last: st.last_day }, day)

	# The block `plan` and `weather` publish, each stored day's values or why
	# it has none. Its rows are every date from `today` through the later of
	# the last stored day and the last open session within `forecast_days` of
	# `today`, then the date of each open session after that span. Any other
	# date after the span has neither a stored forecast nor an open session,
	# so it has no row: the block grows with the sessions planned, not with
	# how far ahead the last one is. `sessions` holds the open sessions' day
	# numbers from `today` on, ascending and each once, as the query gives
	# them.
	block : Place, Status, List(Stored), I64, List(I64), I64 -> Block
	block = |pl, st, stored, today, sessions, now| {
		last_stored = List.fold(stored, today, |m, s| m.max((Dates.date_str_to_days(s.date)) ?? m))
		reach = today + forecast_days.to_i64_wrap() - 1
		last_near = List.fold(sessions, today, |m, d| if (d <= reach) m.max(d) else m)
		last = today.max(last_stored.max(last_near))
		span = List.map_with_index(List.repeat(0, (last - today + 1).to_u64_wrap()), |_, i| today + i.to_i64_wrap())
		day_ns = List.concat(span, List.keep_if(sessions, |d| d > last))
		days = List.map(
			day_ns,
			|n| {
				ds = Dates.days_to_date_str(n)
				match List.find_first(stored, |s| s.date == ds) {
					Ok(s) => block_day(ds, Bool.True, "", s.day)
					Err(_) => block_day(ds, Bool.False, absence(pl.known, st, n), empty_day)
				}
			},
		)
		stale : Bool
		stale = st.fetched_known and Weather.stale(st.fetched_at, now)
		{
			place_known: pl.known,
			place: pl.name,
			lat: pl.lat,
			lon: pl.lon,
			timezone: st.timezone,
			timezone_source: st.tz_source,
			fetched_known: st.fetched_known,
			fetched_at: if (st.fetched_known) Dates.epoch_to_iso(st.fetched_at) else "",
			stale,
			matches_config: st.matches_config,
			last_error: st.last_error,
			days,
		}
	}

	# ── effects ──────────────────────────────────────────────────────────

	cfg! : Str, Str => Try(Str, _)
	cfg! = |path, key|
		match Db.config_opt!(path, key)? {
			Found(v) => Ok(v)
			NotFound => Ok("")
		}

	place! : Str => Try(Place, _)
	place! = |path| Ok(place_of(cfg!(path, "weather_lat")?, cfg!(path, "weather_lon")?, cfg!(path, "weather_place")?))

	# the fetch row through the view, with how many days it holds
	status! : Str => Try(Status, _)
	status! = |path| {
		rows = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CASE WHEN fetched_at IS NULL THEN 0 ELSE 1 END AS fk, CAST(COALESCE(fetched_at, 0) AS INTEGER) AS fa,
				\\       CAST(COALESCE(MAX(matches_config), 0) AS INTEGER) AS mc, COALESCE(CAST(last_error AS TEXT), '') AS err,
				\\       COALESCE(CAST(timezone AS TEXT), '') AS tz, COALESCE(CAST(tz_source AS TEXT), '') AS tzs,
				\\       COALESCE(CAST(place AS TEXT), '') AS fplace, COUNT(date) AS n,
				\\       CAST(COALESCE(days_fetched, 0) AS INTEGER) AS nf, COALESCE(MIN(CAST(date AS TEXT)), '') AS first, COALESCE(MAX(CAST(date AS TEXT)), '') AS last
				\\FROM weather_forecast
				\\GROUP BY fetched_at, last_error, timezone, tz_source, place, days_fetched
			,
			bindings: [],
			rows: |cols| |stmt| {
				fk = Sql.i64("fk")(cols)(stmt)?
				fa = Sql.i64("fa")(cols)(stmt)?
				mc = Sql.i64("mc")(cols)(stmt)?
				err = Sql.str("err")(cols)(stmt)?
				tz = Sql.str("tz")(cols)(stmt)?
				tzs = Sql.str("tzs")(cols)(stmt)?
				fplace = Sql.str("fplace")(cols)(stmt)?
				n = Sql.i64("n")(cols)(stmt)?
				nf = Sql.i64("nf")(cols)(stmt)?
				first = Sql.str("first")(cols)(stmt)?
				last = Sql.str("last")(cols)(stmt)?
				fetched_known : Bool
				fetched_known = fk != 0
				matches_config : Bool
				matches_config = mc != 0
				Ok({ fetched_known, fetched_at: fa, matches_config, last_error: err, timezone: tz, tz_source: tzs, place: fplace, days_stored: n, days_fetched: nf, first_day: (Dates.date_str_to_days(first)) ?? 0, last_day: (Dates.date_str_to_days(last)) ?? 0 })
			},
		})?
		Ok(List.first(rows) ?? no_status)
	}

	# the stored days from `today` on
	stored_days! : Str, Str => Try(List(Stored), _)
	stored_days! = |path, today|
		Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT COALESCE(CAST(date AS TEXT), '') AS d,
				\\       CASE WHEN temp_max_c IS NULL OR temp_min_c IS NULL THEN 0 ELSE 1 END AS tk,
				\\       CAST(COALESCE(temp_max_c, 0) AS REAL) AS tmax, CAST(COALESCE(temp_min_c, 0) AS REAL) AS tmin,
				\\       CASE WHEN feels_max_c IS NULL OR feels_min_c IS NULL THEN 0 ELSE 1 END AS fk,
				\\       CAST(COALESCE(feels_max_c, 0) AS REAL) AS fmax, CAST(COALESCE(feels_min_c, 0) AS REAL) AS fmin,
				\\       CASE WHEN precip_mm IS NULL THEN 0 ELSE 1 END AS pk, CAST(COALESCE(precip_mm, 0) AS REAL) AS pmm,
				\\       CASE WHEN rain_chance_pct IS NULL THEN 0 ELSE 1 END AS rk, CAST(COALESCE(rain_chance_pct, 0) AS REAL) AS rpct,
				\\       CASE WHEN wind_max_ms IS NULL OR gust_max_ms IS NULL THEN 0 ELSE 1 END AS wk,
				\\       CAST(COALESCE(wind_max_ms, 0) AS REAL) AS wmax, CAST(COALESCE(gust_max_ms, 0) AS REAL) AS gmax,
				\\       CASE WHEN weather_code IS NULL THEN 0 ELSE 1 END AS ck, CAST(COALESCE(weather_code, 0) AS INTEGER) AS code
				\\FROM weather_forecast
				\\WHERE date IS NOT NULL AND date >= :today
				\\ORDER BY date
			,
			bindings: [{ name: ":today", value: String(today) }],
			rows: |cols| |stmt| {
				d = Sql.str("d")(cols)(stmt)?
				tk = Sql.i64("tk")(cols)(stmt)? != 0
				tmax = Sql.f64("tmax")(cols)(stmt)?
				tmin = Sql.f64("tmin")(cols)(stmt)?
				fk = Sql.i64("fk")(cols)(stmt)? != 0
				fmax = Sql.f64("fmax")(cols)(stmt)?
				fmin = Sql.f64("fmin")(cols)(stmt)?
				pk = Sql.i64("pk")(cols)(stmt)? != 0
				pmm = Sql.f64("pmm")(cols)(stmt)?
				rk = Sql.i64("rk")(cols)(stmt)? != 0
				rpct = Sql.f64("rpct")(cols)(stmt)?
				wk = Sql.i64("wk")(cols)(stmt)? != 0
				wmax = Sql.f64("wmax")(cols)(stmt)?
				gmax = Sql.f64("gmax")(cols)(stmt)?
				ck = Sql.i64("ck")(cols)(stmt)? != 0
				code = Sql.i64("code")(cols)(stmt)?
				day : Weather.Day
				day = {
					temp_known: tk,
					temp_max_c: if (tk) tmax else 0.0,
					temp_min_c: if (tk) tmin else 0.0,
					feels_known: fk,
					feels_max_c: if (fk) fmax else 0.0,
					feels_min_c: if (fk) fmin else 0.0,
					precip_known: pk,
					precip_mm: pmm,
					rain_chance_known: rk,
					rain_chance_pct: rpct,
					wind_known: wk,
					wind_max_ms: if (wk) wmax else 0.0,
					gust_max_ms: if (wk) gmax else 0.0,
					code_known: ck,
					weather_code: code,
				}
				Ok({ date: d, day })
			},
		})

	# the dates of the open sessions on or after `today`, ascending, each once
	open_session_dates! : Str, Str => Try(List(Str), _)
	open_session_dates! = |path, today|
		Sql.query_many!({
			path: Path.utf8(path),
			query: "SELECT DISTINCT CAST(target_date AS TEXT) AS d FROM planned_sessions WHERE COALESCE(status, 'open') = 'open' AND target_date >= :today ORDER BY d",
			bindings: [{ name: ":today", value: String(today) }],
			rows: |cols| |stmt| Sql.str("d")(cols)(stmt),
		})

	# the block as the database holds it now
	block! : Str, Db.TimeMode => Try(Block, _)
	block! = |path, mode| {
		today_n = Db.today_days!(mode)
		today = Dates.days_to_date_str(today_n)
		sessions = List.keep_oks(open_session_dates!(path, today)?, Dates.date_str_to_days)
		Ok(block(place!(path)?, status!(path)?, stored_days!(path, today)?, today_n, sessions, Db.now_secs!({})))
	}

	# One GET at the base both paths are asked at: the real host for the path
	# when STRIDE_WEATHER_BASE is unset, the base it names when that is Open-Meteo
	# or loopback. A base it names that is neither is refused by Client.at! and
	# nothing is sent, so a misconfigured test fails rather than reaching the
	# real API. Answered(status, body) when Open-Meteo answered at all;
	# Failed(words) when the request was sent and no answer came; Unsent(words)
	# when nothing was sent. Ctrl-C propagates, so a waiting sync stops as it
	# does on any other request.
	ask! : Str, (Str -> Str) => Try([Answered(U16, Str), Failed(Str), Unsent(Str)], _)
	ask! = |default, url_of| {
		judged = Seam.judge((Env.var_str!(OsStr.from_str("STRIDE_WEATHER_BASE"))) ?? "", Config.weather_base_allowed)
		ms = timeout!({})
		sent = Client.at!(|req| Http.send!(req, {}), judged, default, |b| Client.get(url_of(b)).with_timeout(TimeoutMilliseconds(ms)))
		match sent {
			Ok(resp) => Ok(Answered(Response.status(resp), Str.from_utf8_lossy(Response.body(resp))))
			Err(Refused) => Ok(Unsent(Seam.refusal("STRIDE_WEATHER_BASE", "Open-Meteo")))
			Err(Send(Interrupted)) => Err(Interrupted)
			Err(Send(HttpErr(Timeout))) => Ok(Failed("Open-Meteo did not answer within ${(ms // 1000).to_str()}.${((ms % 1000) // 100).to_str()} seconds"))
			Err(Send(HttpErr(e))) => Ok(Failed("could not reach Open-Meteo (${clip(Client.detail(e))})"))
			Err(Send(InvalidUrl(_))) => Ok(Unsent("the request address was not a valid URL"))
		}
	}

	# STRIDE_WEATHER_TIMEOUT_MS can only shorten the timeout, so a test can
	# reach the timeout arm in a fraction of a second; it never lengthens one
	timeout! : {} => U64
	timeout! = |{}|
		match Env.var_str!(OsStr.from_str("STRIDE_WEATHER_TIMEOUT_MS")) {
			Ok(v) => timeout_for(v)
			Err(_) => timeout_ms
		}

	# the timeout a STRIDE_WEATHER_TIMEOUT_MS value asks for (Client.shortened)
	timeout_for : Str -> U64
	timeout_for = |v| Client.shortened(v, timeout_ms)

	clip : Str -> Str
	clip = |s| {
		bytes = Str.to_utf8(s)
		if (List.len(bytes) <= 200) s else "${Str.from_utf8_lossy(List.take_first(bytes, 200))}..."
	}

	# an answer that is not a success, in words
	refused : U16, Str -> Str
	refused = |status, body| {
		reason = api_reason(body)
		if reason == "" {
			"Open-Meteo answered HTTP ${status.to_str()}"
		} else {
			"Open-Meteo refused the request (HTTP ${status.to_str()}): ${clip(reason)}"
		}
	}

	# What one run did: whether it asked, whether the answer was stored, why
	# it asked or did not (`fetch_reason_code`), the days stored and, on a failure,
	# why.
	Outcome : { attempted : Bool, ok : Bool, reason_code : Str, days : I64, error : Str }

	# Fetch when the rule says so, and store the answer. Never an Err for a
	# failed fetch: the failure is recorded in `weather_fetch` and returned.
	# Three phases: `prepare!` reads the rule's inputs and sends nothing,
	# `fetch!` asks Open-Meteo, and `keep!` stores a forecast that came or
	# `note_failure!` records why none did, so a caller can tell which write a
	# fault came from and whether the request had been sent.
	refresh! : Str, Db.TimeMode, Bool => Try(Outcome, _)
	refresh! = |path, mode, forced|
		match prepare!(path, mode, forced)? {
			Skip(o) => Ok(o)
			Ask(c) => {
				got = fetch!(c)?
				match got.parsed {
					Ok(f) => keep!(path, c, f)
					Err(why) => note_failure!(path, c, got.sent, why)
				}
			}
		}

	# what a fetch the rule calls for needs to ask and to store
	Ask : { path : Str, due : [NoPlace, Refresh, Stale, Fresh], pl : Place, now : I64, today : I64, zone : { tz : Str, source : Str }, config_tz : Str }

	prepare! : Str, Db.TimeMode, Bool => Try([Skip(Outcome), Ask(Ask)], _)
	prepare! = |path, mode, forced| {
		pl = place!(path)?
		st = status!(path)?
		now = Db.now_secs!({})
		d = due({ place: pl.known, forced, fetched_known: st.fetched_known, fetched_at: st.fetched_at, days_stored: st.days_stored, days_fetched: st.days_fetched, matches: st.matches_config, now })
		match d {
			NoPlace => Ok(Skip({ attempted: Bool.False, ok: Bool.False, reason_code: "no_place", days: 0, error: "" }))
			Fresh => Ok(Skip({ attempted: Bool.False, ok: Bool.False, reason_code: "fresh", days: 0, error: "" }))
			_ => {
				config_tz = cfg!(path, "timezone")?
				Ok(Ask({ path, due: d, pl, now, today: Db.today_days!(mode), zone: request_zone(mode), config_tz }))
			}
		}
	}

	# the forecast, or why there is none, in words, and whether the request
	# was sent: a refused seam or an address that is not a URL sends nothing
	fetch! : Ask => Try({ sent : Bool, parsed : Try(Forecast, Str) }, _)
	fetch! = |c| {
		answer = ask!(forecast_base, |b| forecast_url(b, c.pl.lat_text, c.pl.lon_text, c.zone.tz))?
		Ok(
			match answer {
				Unsent(why) => { sent: Bool.False, parsed: Err(why) }
				Failed(why) => { sent: Bool.True, parsed: Err(why) }
				Answered(status, body) => {
					sent: Bool.True,
					parsed: if Reply.success(status) {
						decode_forecast(body).map_err(|why| "Open-Meteo's answer could not be read: ${why}")
					} else {
						Err(refused(status, body))
					},
				}
			},
		)
	}

	# store a forecast that came
	keep! : Str, Ask, Forecast => Try(Outcome, _)
	keep! = |path, c, f| {
		today_n = c.today
		kept = List.keep_if(f.days, |row| ((Dates.date_str_to_days(row.date)) ?? 0) >= today_n)
		store!(path, { now: c.now, pl: c.pl, zone: c.zone, config_tz: c.config_tz, forecast: f, kept })?
		Ok({ attempted: Bool.True, ok: Bool.True, reason_code: due_reason(c.due), days: List.len(kept).to_i64_wrap(), error: "" })
	}

	# record why no forecast came; `attempted` is whether the request was sent
	note_failure! : Str, Ask, Bool, Str => Try(Outcome, _)
	note_failure! = |path, c, sent, why| {
		record_failure!(path, c.now, why)?
		Ok({ attempted: sent, ok: Bool.False, reason_code: "failed", days: 0, error: why })
	}

	bind_cell : Cell -> _
	bind_cell = |c|
		match c {
			Val(v) => Real(v)
			Null => Null
		}

	bind_code : Cell -> _
	bind_code = |c|
		match c {
			Val(v) => Integer(v.round_to_i64_try().ok_or(0))
			Null => Null
		}

	# A decoded answer replaces both tables at once, so a reader never meets
	# half of one forecast beside half of another. Past dates are not kept: a
	# forecast for a day that has passed is not what happened.
	store! : Str, { now : I64, pl : Place, zone : { tz : Str, source : Str }, config_tz : Str, forecast : Forecast, kept : List(DayRow) } => Try({}, _)
	store! = |path, s|
		Sql.transaction!(
			Path.utf8(path),
			|run!| {
				run!("DELETE FROM weather_days", [])?
				_ = List.map_try!(
					s.kept,
					|row|
						run!(
							"INSERT INTO weather_days (date, temp_max_c, temp_min_c, feels_max_c, feels_min_c, precip_mm, rain_chance_pct, wind_max_ms, gust_max_ms, weather_code) VALUES (:date, :tmax, :tmin, :fmax, :fmin, :pmm, :rpct, :wmax, :gmax, :code)",
							[
								{ name: ":date", value: String(row.date) },
								{ name: ":tmax", value: bind_cell(row.temp_max_c) },
								{ name: ":tmin", value: bind_cell(row.temp_min_c) },
								{ name: ":fmax", value: bind_cell(row.feels_max_c) },
								{ name: ":fmin", value: bind_cell(row.feels_min_c) },
								{ name: ":pmm", value: bind_cell(row.precip_mm) },
								{ name: ":rpct", value: bind_cell(row.rain_chance_pct) },
								{ name: ":wmax", value: bind_cell(row.wind_max_ms) },
								{ name: ":gmax", value: bind_cell(row.gust_max_ms) },
								{ name: ":code", value: bind_code(row.weather_code) },
							],
						),
				)?
				run!(
					"INSERT OR REPLACE INTO weather_fetch (id, fetched_at, req_lat, req_lon, req_timezone, config_tz, timezone, tz_source, utc_offset_seconds, grid_lat, grid_lon, elevation_m, place, attempted_at, last_error, days_fetched) VALUES (1, :at, :rlat, :rlon, :rtz, :ctz, :tz, :src, :off, :glat, :glon, :elev, :place, :at, '', :nf)",
					[
						{ name: ":at", value: Integer(s.now) },
						{ name: ":rlat", value: String(s.pl.lat_text) },
						{ name: ":rlon", value: String(s.pl.lon_text) },
						{ name: ":rtz", value: String(s.zone.tz) },
						{ name: ":ctz", value: String(s.config_tz) },
						{ name: ":tz", value: String(s.forecast.timezone) },
						{ name: ":src", value: String(s.zone.source) },
						{ name: ":off", value: Integer(s.forecast.utc_offset_seconds) },
						{ name: ":glat", value: Real(s.forecast.grid_lat) },
						{ name: ":glon", value: Real(s.forecast.grid_lon) },
						{ name: ":elev", value: bind_cell(s.forecast.elevation_m) },
						{ name: ":place", value: String(s.pl.name) },
						{ name: ":nf", value: Integer(List.len(s.kept).to_i64_wrap()) },
					],
				)
			},
		)

	# a failed attempt rewrites only when it was made and why it failed; the
	# stored forecast and its fetch time stay
	record_failure! : Str, I64, Str => Try({}, _)
	record_failure! = |path, now, why|
		Sql.execute!({
			path: Path.utf8(path),
			query: "INSERT INTO weather_fetch (id, attempted_at, last_error) VALUES (1, :at, :err) ON CONFLICT(id) DO UPDATE SET attempted_at = excluded.attempted_at, last_error = excluded.last_error",
			bindings: [{ name: ":at", value: Integer(now) }, { name: ":err", value: String(why) }],
		})

	# ── `stride weather` ─────────────────────────────────────────────────

	Payload : {
		fetched : Bool,
		fetch_reason_code : Str,
		place_known : Bool,
		place : Str,
		lat : F64,
		lon : F64,
		timezone : Str,
		timezone_source : Str,
		fetched_known : Bool,
		fetched_at : Str,
		stale : Bool,
		matches_config : Bool,
		last_error : Str,
		days : List(BlockDay),
	}

	# Fetch on the rule (or regardless, with `--refresh`), then answer with
	# what is stored. A failed fetch is an answer, not an error: `fetched`
	# false, `fetch_reason_code` failed, `last_error` why, exit 0.
	weather! : Bool => Try({}, _)
	weather! = |forced| {
		path = Db.open_db!({})?
		units = Db.units!(path)?
		mode = Db.resolve_time_mode!(path)
		o = refresh!(path, mode, forced)?
		b = block!(path, mode)?
		payload : Payload
		payload = {
			fetched: o.ok,
			fetch_reason_code: o.reason_code,
			place_known: b.place_known,
			place: b.place,
			lat: b.lat,
			lon: b.lon,
			timezone: b.timezone,
			timezone_source: b.timezone_source,
			fetched_known: b.fetched_known,
			fetched_at: b.fetched_at,
			stale: b.stale,
			matches_config: b.matches_config,
			last_error: b.last_error,
			days: b.days,
		}
		fetched_local = fetched_local!(path, mode)?
		Output.out!(payload, |p| RenderWeather.weather_screen(units, p, fetched_local))
	}

	# when the stored forecast was fetched, on the athlete's clock; "" when
	# none is stored
	fetched_local! : Str, Db.TimeMode => Try(Str, _)
	fetched_local! = |path, mode| {
		st = status!(path)?
		if st.fetched_known {
			Ok(Render.local_time(st.fetched_at, Db.time_mode_offset(mode), Db.now_secs!({})))
		} else {
			Ok("")
		}
	}

	# ── `stride weather place <name>` ────────────────────────────────────

	PlacePayload : { query : Str, matches : List(Match), picked : U64, place : Str, lat : F64, lon : F64, timezone : Str }

	# Ask the geocoding API for up to five matches and store the picked one
	# (1-based). The coordinates are stored to two decimals.
	set_place! : Str, Str, U64 => Try([Stored(PlacePayload), NoMatch, BadPick(U64), Unreachable(Str)], _)
	set_place! = |path, name, pick| {
		answer = ask!(geocoding_base, |b| search_url(b, name))?
		found =
			match answer {
				Failed(why) => Err(why)
				Unsent(why) => Err(why)
				Answered(status, body) =>
					if Reply.success(status) {
						decode_search(body).map_err(|why| "Open-Meteo's answer could not be read: ${why}")
					} else {
						Err(refused(status, body))
					}
			}
		match found {
			Err(why) => Ok(Unreachable(why))
			Ok([]) => Ok(NoMatch)
			Ok(matches) =>
				if pick == 0 or pick > List.len(matches) {
					Ok(BadPick(List.len(matches)))
				} else {
					m = (List.get(matches, pick - 1)) ?? { name: "", region: "", country: "", lat: 0.0, lon: 0.0, timezone: "" }
					lat_text = Config.coord_stored(m.lat)
					lon_text = Config.coord_stored(m.lon)
					label = match_label(m)
					Db.config_set!(path, "weather_lat", lat_text)?
					Db.config_set!(path, "weather_lon", lon_text)?
					Db.config_set!(path, "weather_place", label)?
					Ok(
						Stored({
							query: name,
							matches,
							picked: pick,
							place: label,
							lat: (Dates.arg_f64(lat_text)) ?? 0.0,
							lon: (Dates.arg_f64(lon_text)) ?? 0.0,
							timezone: m.timezone,
						}),
					)
				}
		}
	}

	place_cmd! : Str, U64 => Try({}, _)
	place_cmd! = |name, pick|
		if Str.trim(name) == "" {
			Output.err_out!("no_place_match", "weather place needs a place name, such as `stride weather place Chicago`")
		} else {
			path = Db.open_db!({})?
			match set_place!(path, Str.trim(name), pick)? {
				NoMatch => Output.err_out!("no_place_match", "no place matches '${Str.trim(name)}' — try the town's name alone, without a region or country")
				BadPick(n) => Output.err_out!("bad_pick", "--pick takes a number from 1 to ${n.to_str()}, the matches `stride weather place ${Str.trim(name)}` lists")
				Unreachable(why) => Output.err_out!("weather_unreachable", "the place search failed: ${why} — nothing was stored; try again, or set the place with `stride config set weather_lat <lat>` and `weather_lon <lon>`")
				Stored(p) => Output.out!(p, |q| RenderWeather.weather_place_screen(q))
			}
		}

	# ── doctor and sync ──────────────────────────────────────────────────

	DoctorWeather : { place_known : Bool, place : Str, fetched_known : Bool, fetched_at : Str, stale : Bool, matches_config : Bool, last_error : Str, timezone_source : Str, days_stored : I64 }

	doctor! : Str => Try(DoctorWeather, _)
	doctor! = |path| {
		pl = place!(path)?
		st = status!(path)?
		stale : Bool
		stale = st.fetched_known and Weather.stale(st.fetched_at, Db.now_secs!({}))
		Ok({ place_known: pl.known, place: pl.name, fetched_known: st.fetched_known, fetched_at: if (st.fetched_known) Dates.epoch_to_iso(st.fetched_at) else "", stale, matches_config: st.matches_config, last_error: st.last_error, timezone_source: st.tz_source, days_stored: st.days_stored })
	}

	# sync's step: fetch on the rule and narrate it as one step line. Nothing in
	# it decides sync's exit: a fault reading or writing the weather tables is
	# named in the step line and the payload (`reason_code` error, `error` why), and
	# only an interrupt propagates, so Ctrl-C still stops the run. `attempted`
	# is whether the request was sent: true for a fault storing a forecast that
	# came, false for one before the request, and for a fault recording a
	# failed fetch, whatever that fetch did.
	SyncWeather : { attempted : Bool, ok : Bool, reason_code : Str, days : I64, error : Str }

	sync_step! : Str => Try(SyncWeather, _)
	sync_step! = |path|
		match sync_fetch!(path) {
			Ok(w) => Ok(w)
			Err(Interrupted) => Err(Interrupted)
			Err(SqliteErr(Interrupt, msg)) => Err(SqliteErr(Interrupt, msg))
			Err(Unstored(SqliteErr(Interrupt, msg))) => Err(SqliteErr(Interrupt, msg))
			Err(Unrecorded(_, _, SqliteErr(Interrupt, msg))) => Err(SqliteErr(Interrupt, msg))
			Err(Unstored(e)) => step_fault!(Bool.True, "the forecast arrived but could not be stored: ${clip(fault_words(e))}")
			Err(Unrecorded(sent, why, e)) => step_fault!(sent, clip("the fetch failed (${why}) and the failure could not be recorded: ${fault_words(e)}"))
			Err(Unnarrated(sent, e)) => step_fault!(sent, "the weather step's line could not be written: ${clip(fault_words(e))}")
			Err(e) => step_fault!(Bool.False, "the weather step could not run: ${clip(fault_words(e))}")
		}

	step_fault! : Bool, Str => Try(SyncWeather, _)
	step_fault! = |attempted, why| {
		_ = Output.step_done!("weather", why)
		Ok({ attempted, ok: Bool.False, reason_code: "error", days: 0, error: why })
	}

	# a fault in words: SQLite's own message when it refused, else the tag
	fault_words = |e|
		match e {
			SqliteErr(code, msg) => "the database refused it (${Str.inspect(code)}): ${msg}"
			other => Str.inspect(other)
		}

	# refresh!'s phases, each fault after `prepare!` marked by the write it
	# came from and whether the request had been sent
	sync_fetch! : Str => Try(SyncWeather, _)
	sync_fetch! = |path|
		match prepare!(path, Db.resolve_time_mode!(path), Bool.False)? {
			Skip(s) => Ok(s)
			Ask(c) => {
				got = fetch!(c)?
				o =
					match got.parsed {
						Ok(f) => keep!(path, c, f).map_err(|e| Unstored(e))?
						Err(why) => note_failure!(path, c, got.sent, why).map_err(|e| Unrecorded(got.sent, why, e))?
					}
				line = if (o.ok) "${Render.count_noun(o.days, "day", "days")} for ${c.pl.name}" else "kept the stored forecast: ${o.error}"
				Output.step_done!("weather", line).map_err(|e| Unnarrated(o.attempted, e))?
				Ok(o)
			}
		}
}

# ── the request ──────────────────────────────────────────────────────
expect OpenMeteo.url_encode("Chicago, Illinois") == "Chicago%2C%20Illinois"
expect OpenMeteo.url_encode("São Paulo") == "S%C3%A3o%20Paulo" and OpenMeteo.url_encode("-87.63") == "-87.63"
expect OpenMeteo.forecast_url("https://api.open-meteo.com", "41.88", "-87.63", "America/Chicago") == "https://api.open-meteo.com/v1/forecast?latitude=41.88&longitude=-87.63&daily=temperature_2m_max,temperature_2m_min,apparent_temperature_max,apparent_temperature_min,precipitation_sum,precipitation_probability_max,wind_speed_10m_max,wind_gusts_10m_max,weather_code&forecast_days=16&temperature_unit=celsius&wind_speed_unit=ms&precipitation_unit=mm&timeformat=iso8601&timezone=America%2FChicago"
expect OpenMeteo.search_url("http://127.0.0.1:8781", "Chicago") == "http://127.0.0.1:8781/v1/search?name=Chicago&count=5&language=en&format=json"
expect OpenMeteo.request_zone(Zone("Europe/Madrid", 60)) == { tz: "Europe/Madrid", source: "config" }
expect OpenMeteo.request_zone(FixedOffset(-300)) == { tz: "auto", source: "location" } and OpenMeteo.request_zone(Utc) == { tz: "auto", source: "location" } and OpenMeteo.request_zone(BadZone("Mars/Base", 0)).tz == "auto"

# ── the answer ───────────────────────────────────────────────────────
# A shortened answer in the documented shape: two days, a `null` where a model
# had no value, the units block and generation time the decoder ignores.
sample_forecast : Str
sample_forecast = "{\"latitude\":41.875,\"longitude\":-87.625,\"generationtime_ms\":0.2,\"utc_offset_seconds\":-21600,\"timezone\":\"America/Chicago\",\"timezone_abbreviation\":\"GMT-6\",\"elevation\":181.0,\"daily_units\":{\"time\":\"iso8601\",\"temperature_2m_max\":\"°C\"},\"daily\":{\"time\":[\"2026-12-02\",\"2026-12-03\"],\"temperature_2m_max\":[12.1,null],\"temperature_2m_min\":[4.0,-1.5],\"apparent_temperature_max\":[9.2,-3.0],\"apparent_temperature_min\":[1.0,-6.4],\"precipitation_sum\":[6.0,0.0],\"precipitation_probability_max\":[60,0],\"wind_speed_10m_max\":[6.9,3.1],\"wind_gusts_10m_max\":[13.9,7.0],\"weather_code\":[61,0]}}"

expect {
	match OpenMeteo.decode_forecast(sample_forecast) {
		Ok(f) =>
			f.timezone == "America/Chicago"
				and f.utc_offset_seconds == -21600
				and List.len(f.days) == 2
				and (
					match f.days {
						[a, b] =>
							a.date == "2026-12-02"
								and a.temp_max_c == Val(12.1)
								and a.weather_code == Val(61.0)
								and b.temp_max_c == Null
								and b.temp_min_c == Val(-1.5)
								and b.precip_mm == Val(0.0)
						_ => Bool.False
					}
				)
		Err(_) => Bool.False
	}
}

# a variable the answer leaves out is all Null, not a failure
expect {
	text = "{\"latitude\":1.0,\"longitude\":2.0,\"utc_offset_seconds\":0,\"timezone\":\"GMT\",\"daily\":{\"time\":[\"2026-12-02\"],\"weather_code\":[3]}}"
	match OpenMeteo.decode_forecast(text) {
		Ok(f) => List.all(f.days, |d| d.temp_max_c == Null and d.weather_code == Val(3.0)) and f.elevation_m == Null
		Err(_) => Bool.False
	}
}

# the shapes that are not a forecast stride can store
expect OpenMeteo.decode_forecast("not json at all").is_err()
expect OpenMeteo.decode_forecast("{\"latitude\":1.0,\"longitude\":2.0,\"utc_offset_seconds\":0,\"timezone\":\"GMT\",\"daily\":{\"time\":[]}}") == Err("the answer held no days")
expect OpenMeteo.decode_forecast("{\"latitude\":1.0,\"longitude\":2.0,\"utc_offset_seconds\":0,\"timezone\":\"GMT\",\"daily\":{\"time\":[\"2026-12-02\",\"2026-12-03\"],\"weather_code\":[3]}}") == Err("the answer's daily arrays differ in length")
expect OpenMeteo.decode_forecast("{\"latitude\":1.0,\"longitude\":2.0,\"utc_offset_seconds\":0,\"timezone\":\"GMT\",\"daily\":{\"time\":[\"2026-12-2\"]}}") == Err("the answer's dates were not YYYY-MM-DD")

expect OpenMeteo.api_reason("{\"error\":true,\"reason\":\"Latitude must be in range of -90 to 90°. Given: 91.0.\"}") == "Latitude must be in range of -90 to 90°. Given: 91.0."
expect OpenMeteo.api_reason("<html>bad gateway</html>") == ""
expect OpenMeteo.refused(400, "{\"error\":true,\"reason\":\"Invalid timezone\"}") == "Open-Meteo refused the request (HTTP 400): Invalid timezone"
expect OpenMeteo.refused(503, "upstream down") == "Open-Meteo answered HTTP 503"

# a search: the places in the API's order, region and country optional, and
# keys the decoder does not read (ids, population, postcodes, a null) ignored
expect {
	text = "{\"results\":[{\"id\":4887398,\"name\":\"Chicago\",\"latitude\":41.85003,\"longitude\":-87.65005,\"elevation\":179.0,\"feature_code\":\"PPLA2\",\"country_code\":\"US\",\"admin2\":null,\"timezone\":\"America/Chicago\",\"population\":2720546,\"postcodes\":[\"60601\"],\"country\":\"United States\",\"admin1\":\"Illinois\"},{\"id\":1,\"name\":\"Chicago Heights\",\"latitude\":41.5,\"longitude\":-87.6}],\"generationtime_ms\":1.0}"
	match OpenMeteo.decode_search(text) {
		Ok([a, b]) => OpenMeteo.match_label(a) == "Chicago, Illinois, United States" and a.timezone == "America/Chicago" and OpenMeteo.match_label(b) == "Chicago Heights" and b.region == ""
		_ => Bool.False
	}
}
expect OpenMeteo.decode_search("{\"generationtime_ms\":0.5}") == Ok([])
expect OpenMeteo.decode_search("garbage").is_err()
expect OpenMeteo.match_label({ name: "Berlin", region: "Berlin", country: "Germany", lat: 0.0, lon: 0.0, timezone: "" }) == "Berlin, Germany"

# ── the rule ─────────────────────────────────────────────────────────
expect {
	base = { place: Bool.True, forced: Bool.False, fetched_known: Bool.True, fetched_at: 1000000, days_stored: 16, days_fetched: 16, matches: Bool.True, now: 1000000 + OpenMeteo.refetch_secs }
	OpenMeteo.due(base) == Fresh
		and OpenMeteo.due({ ..base, now: base.now + 1 }) == Stale
		and OpenMeteo.due({ ..base, fetched_known: Bool.False }) == Stale
		and OpenMeteo.due({ ..base, matches: Bool.False }) == Stale
		and OpenMeteo.due({ ..base, forced: Bool.True }) == Refresh
		and OpenMeteo.due({ ..base, place: Bool.False, forced: Bool.True }) == NoPlace
}

# a fresh fetch whose days are gone, all or some, is owed a fetch, and so is a
# fetch that stored none
expect {
	base = { place: Bool.True, forced: Bool.False, fetched_known: Bool.True, fetched_at: 1000000, days_stored: 16, days_fetched: 16, matches: Bool.True, now: 1000060 }
	OpenMeteo.due(base) == Fresh
		and OpenMeteo.due({ ..base, days_stored: 0 }) == Stale
		and OpenMeteo.due({ ..base, days_stored: 15 }) == Stale
		and OpenMeteo.due({ ..base, days_stored: 0, days_fetched: 0 }) == Stale
		and OpenMeteo.due({ ..base, days_stored: 17 }) == Fresh
}
expect OpenMeteo.refetch_secs == 3 * 3600

# ── the block ────────────────────────────────────────────────────────
expect OpenMeteo.place_of("41.88", "-87.63", "").name == "41.88, -87.63" and OpenMeteo.place_of("41.88", "-87.63", "").known
expect !(OpenMeteo.place_of("", "-87.63", "Chicago").known) and !(OpenMeteo.place_of("north", "-87.63", "Chicago").known)

expect {
	today = (Dates.date_str_to_days("2026-12-02")) ?? 0
	pl = OpenMeteo.place_of("41.88", "-87.63", "Chicago")
	st = { ..OpenMeteo.no_status, fetched_known: Bool.True, fetched_at: 1000, matches_config: Bool.True, timezone: "America/Chicago", tz_source: "config", days_stored: 1, days_fetched: 1, first_day: today + 1, last_day: today + 1 }
	stored = [{ date: "2026-12-03", day: { ..OpenMeteo.empty_day, code_known: Bool.True, weather_code: 95, temp_known: Bool.True, temp_max_c: 34.0, temp_min_c: 22.0 } }]
	b = OpenMeteo.block(pl, st, stored, today, [today + 3], 1000 + 86400)
	reasons = List.map(b.days, |d| "${d.date}:${if (d.forecast_known) "known" else d.absent_reason_code}")
	reasons == ["2026-12-02:before_forecast", "2026-12-03:known", "2026-12-04:beyond_horizon", "2026-12-05:beyond_horizon"]
		and !(b.stale)
		and (
			match List.get(b.days, 1) {
				Ok(d) => d.conditions == "thunderstorm" and d.temp_known and d.temp_max_c == 34.0
				Err(_) => Bool.False
			}
		)
		and b.fetched_at == Dates.epoch_to_iso(1000)
}

# one second past a day old the stored forecast is stale
expect {
	pl = OpenMeteo.place_of("41.88", "-87.63", "Chicago")
	st = { ..OpenMeteo.no_status, fetched_known: Bool.True, fetched_at: 1000 }
	OpenMeteo.block(pl, st, [], 100, [], 1000 + 86401).stale and !(OpenMeteo.block(pl, st, [], 100, [], 1000 + 86400).stale)
}

# with no place, and with a place and nothing stored, every day says which;
# the days run through the last open session, and today alone without one
expect {
	none = OpenMeteo.place_of("", "", "")
	set = OpenMeteo.place_of("41.88", "-87.63", "")
	a = OpenMeteo.block(none, OpenMeteo.no_status, [], 100, [102], 0)
	b = OpenMeteo.block(set, OpenMeteo.no_status, [], 100, [], 0)
	List.map(a.days, |d| d.absent_reason_code) == ["no_place", "no_place", "no_place"]
		and List.map(b.days, |d| d.absent_reason_code) == ["not_fetched"]
		and !(a.place_known) and a.fetched_at == "" and !(a.stale) and !(a.fetched_known)
}

# a fetch whose days are all gone says so on every day, and a gap inside the
# stored span reads the same, apart from the days before and after it
expect {
	pl = OpenMeteo.place_of("41.88", "-87.63", "")
	gone = { ..OpenMeteo.no_status, fetched_known: Bool.True, fetched_at: 1000, days_fetched: 16 }
	gap = { ..gone, days_stored: 2, first_day: 101, last_day: 103 }
	stored = [{ date: Dates.days_to_date_str(101), day: OpenMeteo.empty_day }, { date: Dates.days_to_date_str(103), day: OpenMeteo.empty_day }]
	List.map(OpenMeteo.block(pl, gone, [], 100, [101], 0).days, |d| d.absent_reason_code) == ["not_stored", "not_stored"]
		and List.map(OpenMeteo.block(pl, gap, stored, 100, [104], 0).days, |d| d.absent_reason_code) == ["before_forecast", "", "not_stored", "", "beyond_horizon"]
}

# past the span a request's days reach, the only rows are the open sessions'
# dates, each saying it is beyond the forecast: a session years out adds one
# row, not a row for every day up to it
expect {
	pl = OpenMeteo.place_of("41.88", "-87.63", "")
	st = { ..OpenMeteo.no_status, fetched_known: Bool.True, fetched_at: 1000, days_stored: 16, days_fetched: 16, first_day: 100, last_day: 115 }
	stored = List.map_with_index(List.repeat(0, 16), |_, i| { date: Dates.days_to_date_str(100 + i.to_i64_wrap()), day: OpenMeteo.empty_day })
	b = OpenMeteo.block(pl, st, stored, 100, [101, 115, 120, 5000, 40000], 0)
	far = List.drop_first(b.days, 16)
	List.len(b.days) == 19
		and List.all(List.take_first(b.days, 16), |d| d.forecast_known)
		and List.map(far, |d| d.date) == [Dates.days_to_date_str(120), Dates.days_to_date_str(5000), Dates.days_to_date_str(40000)]
		and List.all(far, |d| !(d.forecast_known) and d.absent_reason_code == "beyond_horizon")
}

# with nothing stored, the span runs to the last session inside the request's
# days, today's included, and a session a day past them gets its own row
expect {
	pl = OpenMeteo.place_of("41.88", "-87.63", "")
	b = OpenMeteo.block(pl, OpenMeteo.no_status, [], 100, [115, 116, 9000], 0)
	List.map(b.days, |d| d.date) == List.concat(List.map_with_index(List.repeat(0, 16), |_, i| Dates.days_to_date_str(100 + i.to_i64_wrap())), [Dates.days_to_date_str(116), Dates.days_to_date_str(9000)])
		and List.all(b.days, |d| d.absent_reason_code == "not_fetched")
}

# a session on the first day past the request's days does not stretch the
# span: with nothing stored the span is today alone, and that session gets its
# own row
expect {
	pl = OpenMeteo.place_of("41.88", "-87.63", "")
	b = OpenMeteo.block(pl, OpenMeteo.no_status, [], 100, [116], 0)
	List.map(b.days, |d| d.date) == [Dates.days_to_date_str(100), Dates.days_to_date_str(116)]
}

# the timeout seam only shortens: a longer, zero or unreadable value is the default
expect OpenMeteo.timeout_for("300") == 300 and OpenMeteo.timeout_for(" 9999 ") == 9999
expect OpenMeteo.timeout_for("60000") == OpenMeteo.timeout_ms and OpenMeteo.timeout_for("10000") == OpenMeteo.timeout_ms and OpenMeteo.timeout_for("0") == OpenMeteo.timeout_ms and OpenMeteo.timeout_for("soon") == OpenMeteo.timeout_ms
expect OpenMeteo.timeout_ms == 10000

# The decode shape rests on this: the builtin decoder refuses a `null` inside a
# typed number array, which is why each element is read through the sentinel.
# A compiler that starts accepting it turns this red, and the sentinel can go.
expect {
	raw : Try({ a : List(F64) }, _)
	raw = Json.parse("{\"a\":[1.5,null,2]}")
	raw.is_err()
}
