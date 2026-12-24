import core.Fmt
import core.Units
import core.Weather
import Render
import Dates

# The human screens of the forecast (ADR 0023): `weather`, `weather place`,
# the forecast lines `plan` prints, and `doctor`'s weather line.

RenderWeather :: [].{

	# ── weather (ADR 0023) ──────────────────────────────────────────────

	# a published forecast day as core.Weather reads it
	weather_day = |d| {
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
		wind_max_ms: d.wind_max_mps,
		gust_max_ms: d.gust_max_mps,
		code_known: d.code_known,
		weather_code: d.weather_code,
	}

	# why a day has no forecast, in the words both surfaces use
	weather_absent : Str -> Str
	weather_absent = |reason|
		if reason == "no_place" {
			"no weather place set"
		} else if reason == "not_fetched" {
			"no forecast fetched yet"
		} else if reason == "not_stored" {
			"no forecast stored for this day"
		} else if reason == "before_forecast" {
			"before the forecast's first day"
		} else {
			"no forecast this far ahead"
		}

	coord : F64 -> Str
	coord = |x| Fmt.hundredths((x * 100.0).round_to_i64_try().ok_or(0))

	no_place_line : Str
	no_place_line = "no weather place set — `stride weather place <name>` sets one"

	# What the stored forecast is and whether it can be trusted as current:
	# when it was fetched, whether that is more than a day ago, whether it is
	# for the place and timezone the config names now, and why this run's
	# fetch failed when it did.
	weather_status = |b, fetch_reason_code, fetched_local|
		if !(b.place_known) {
			no_place_line
		} else {
			stored =
				if b.fetched_known {
					"forecast fetched ${fetched_local}${if (b.timezone != "") ", days in ${b.timezone}" else ""}${if (b.stale) " — more than a day old" else ""}${if (b.matches_config) "" else " — for another place or timezone than the config names now"}"
				} else {
					"no forecast stored yet — `stride weather` fetches one"
				}
			# a failed fetch is named wherever the forecast is shown: this run's,
			# or the last one, which the stored row keeps until a fetch succeeds
			if fetch_reason_code == "failed" {
				"no new forecast: ${b.last_error}\n${stored}"
			} else if b.last_error != "" {
				"${stored}; the last fetch failed: ${b.last_error}"
			} else {
				stored
			}
		}

	# `stride weather`: the place, the forecast's state, and one row per day
	# in the athlete's units
	weather_screen = |units, p, fetched_local| {
		coords = "${coord(p.lat)}, ${coord(p.lon)}"
		head = if (!(p.place_known)) "WEATHER" else if (p.place == coords) "WEATHER  ${coords}" else "WEATHER  ${p.place} (${coords})"
		status = weather_status(p, p.fetch_reason_code, fetched_local)
		any_known = List.any(p.days, |d| d.forecast_known)
		if !any_known {
			why = match List.first(p.days) {
				Ok(d) if p.place_known and p.fetched_known => "\n${weather_absent(d.absent_reason_code)}"
				_ => ""
			}
			"${head}\n${status}${why}"
		} else {
			tu = Units.temp_unit(units)
			wu = Units.wind_unit(units)
			dash = |known, s| if (known) s else "-"
			deg = |c| Weather.whole(Units.temp_value(units, c))
			rows = List.map(
				List.keep_if(p.days, |d| d.forecast_known),
				|d|
					[
						d.date,
						if (d.code_known) d.conditions else "-",
						dash(d.temp_known, deg(d.temp_max_c)),
						dash(d.temp_known, deg(d.temp_min_c)),
						dash(d.feels_known, deg(d.feels_max_c)),
						dash(d.rain_chance_known, "${Weather.whole(d.rain_chance_pct)}%"),
						dash(d.precip_known, Weather.precip(units, d.precip_mm)),
						dash(d.wind_known, Weather.wind(units, d.wind_max_mps)),
						dash(d.wind_known, Weather.wind(units, d.gust_max_mps)),
					],
			)
			table = Render.render_table(["date", "conditions", "high ${tu}", "low ${tu}", "feels ${tu}", "rain", "precip", "wind ${wu}", "gust ${wu}"], rows)
			gaps = List.map(weather_gaps(p.days), |g| if (g.from == g.to) "${g.from}: ${weather_absent(g.reason)}" else "${g.from} to ${g.to}: ${weather_absent(g.reason)}")
			if (List.is_empty(gaps)) "${head}\n${status}\n\n${table}" else "${head}\n${status}\n\n${table}\n${Str.join_with(gaps, "\n")}"
		}
	}

	# the days with no forecast, as runs of consecutive days sharing a reason
	weather_gaps = |days|
		Render.reverse_list(
			List.fold(
				List.keep_if(days, |d| !(d.forecast_known)),
				[],
				|acc, d|
					match acc {
						[last, .. as rest] if last.reason == d.absent_reason_code and Dates.date_str_to_days(d.date) == Dates.date_str_to_days(last.to).map_ok(|n| n + 1) => List.prepend(rest, { ..last, to: d.date })
						_ => List.prepend(acc, { from: d.date, to: d.date, reason: d.absent_reason_code })
					},
			),
		)

	# `plan`'s weather lines: the reading for today and for each day an open
	# session is planned on, while the forecast reaches it
	weather_plan_lines = |units, b, sessions, fetched_local|
		if !(b.place_known) {
			["WEATHER: ${no_place_line}"]
		} else {
			today_date =
				match List.first(b.days) {
					Ok(first) => first.date
					Err(_) => ""
				}
			wanted = |d| d.date == today_date or List.any(sessions, |s| s.target_date == d.date)
			lines = List.join(
				List.map(
					List.keep_if(b.days, |d| d.forecast_known and wanted(d)),
					|d| {
						on = List.keep_if(sessions, |s| s.target_date == d.date)
						label = if (List.is_empty(on)) "" else " ${Str.join_with(List.map(on, |s| s.session_type), ", ")}:"
						["  ${d.date}${label} ${Weather.reading(units, weather_day(d))}"]
					},
				),
			)
			status = weather_status(b, "", fetched_local)
			if List.is_empty(lines) {
				["WEATHER  ${b.place}", "  ${status}"]
			} else {
				List.join([["WEATHER  ${b.place}", "  ${status}"], lines])
			}
		}

	# `doctor`'s weather line: the place, how many days are stored and when
	# they were fetched, or what is missing and the command that sets it
	weather_doctor_line = |w, fetched_local| {
		failed = if (w.last_error == "") "" else "; the last fetch failed: ${w.last_error}"
		if !(w.place_known) {
			no_place_line
		} else if !(w.fetched_known) {
			"${w.place}, no forecast stored yet — `stride weather` fetches one${failed}"
		} else {
			zone = if (w.timezone_source == "config") "the configured timezone" else "the place's own timezone"
			age = if (w.stale) " (more than a day old)" else ""
			other = if (w.matches_config) "" else ", for another place or timezone than the config names now — `stride weather` fetches one for it"
			"${w.place}, ${Render.count_noun(w.days_stored, "day", "days")} stored, fetched ${fetched_local}${age}, days in ${zone}${other}${failed}"
		}
	}

	# `stride weather place`: every match, and which one was stored
	weather_place_screen = |p| {
		rows = List.map_with_index(
			p.matches,
			|m, i| {
				label = Str.join_with(List.keep_if([m.name, m.region, m.country], |s| s != ""), ", ")
				"  ${(i + 1).to_str()}. ${label}  ${coord(m.lat)}, ${coord(m.lon)}${if (i + 1 == p.picked) "  (stored)" else ""}"
			},
		)
		Str.join_with(
			List.join([
				["places matching '${p.query}':"],
				rows,
				["", "stored: ${p.place} at ${coord(p.lat)}, ${coord(p.lon)} — the next `stride sync` or `stride weather` fetches its forecast"],
			]),
			"\n",
		)
	}
}

# days without a forecast print as runs of one reason, below the table
expect {
	d = |date, known, reason| { date, forecast_known: known, absent_reason_code: reason }
	gaps = RenderWeather.weather_gaps([d("2026-12-02", Bool.False, "before_forecast"), d("2026-12-03", Bool.False, "before_forecast"), d("2026-12-04", Bool.True, ""), d("2026-12-05", Bool.False, "not_stored"), d("2026-12-20", Bool.False, "beyond_horizon"), d("2026-12-21", Bool.False, "beyond_horizon")])
	gaps == [{ from: "2026-12-02", to: "2026-12-03", reason: "before_forecast" }, { from: "2026-12-05", to: "2026-12-05", reason: "not_stored" }, { from: "2026-12-20", to: "2026-12-21", reason: "beyond_horizon" }]
}
