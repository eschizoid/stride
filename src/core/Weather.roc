# stride-core: the forecast as both surfaces word it.
#
# The engine fetches a daily forecast from Open-Meteo and stores it; the CLI
# and the window both read it from the database (ADR 0023). What is a rule
# about a value in hand lives here, so the two surfaces word one day alike:
# the WMO weather code's plain words, the age past which a stored forecast
# is stale, the credit the data's licence asks for, and the one-line reading.
# Every value arrives SI (degrees Celsius, millimetres, metres per second,
# percent) and is converted through core.Units at the last moment. The text
# is ASCII apart from the degree sign, which both shipped fonts carry.
import Fmt
import Units

Weather :: [].{
	# One day's values with their flags, as the engine publishes them: each
	# group is known only when every value in it was supplied, and an unknown
	# group's magnitudes are 0, never a reading.
	Day : {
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
		wind_max_ms : F64,
		gust_max_ms : F64,
		code_known : Bool,
		weather_code : I64,
	}

	# A stored forecast older than this is stale: it says so beside its numbers
	# on every surface.
	stale_secs : I64
	stale_secs = 86400

	stale : I64, I64 -> Bool
	stale = |fetched_at, now| now - fetched_at > stale_secs

	expect stale(0, 86400) == Bool.False and stale(0, 86401) == Bool.True

	# The data is licensed CC BY 4.0, which asks for this credit beside any
	# place its numbers are shown.
	attribution : Str
	attribution = "Weather data by Open-Meteo.com"

	attribution_url : Str
	attribution_url = "https://open-meteo.com/"

	# The geocoding answer credits GeoNames for its place data.
	place_attribution : Str
	place_attribution = "Location data based on GeoNames"

	# The WMO weather interpretation code in plain words, as Open-Meteo's
	# table names each code. A code outside the table is named by number.
	conditions : I64 -> Str
	conditions = |code|
		match code {
			0 => "clear sky"
			1 => "mainly clear"
			2 => "partly cloudy"
			3 => "overcast"
			45 => "fog"
			48 => "depositing rime fog"
			51 => "light drizzle"
			53 => "moderate drizzle"
			55 => "dense drizzle"
			56 => "light freezing drizzle"
			57 => "dense freezing drizzle"
			61 => "slight rain"
			63 => "moderate rain"
			65 => "heavy rain"
			66 => "light freezing rain"
			67 => "heavy freezing rain"
			71 => "slight snow"
			73 => "moderate snow"
			75 => "heavy snow"
			77 => "snow grains"
			80 => "slight rain showers"
			81 => "moderate rain showers"
			82 => "violent rain showers"
			85 => "slight snow showers"
			86 => "heavy snow showers"
			95 => "thunderstorm"
			96 => "thunderstorm with slight hail"
			99 => "thunderstorm with heavy hail"
			n => "weather code ${n.to_str()}"
		}

	expect conditions(61) == "slight rain" and conditions(95) == "thunderstorm" and conditions(0) == "clear sky"
	expect conditions(42) == "weather code 42"

	# every code in the table names itself in ASCII words, so the window can
	# draw any of them with the fonts it ships
	expect {
		codes = [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99]
		List.all(codes, |c| !(Str.starts_with(conditions(c), "weather code")) and List.all(Str.to_utf8(conditions(c)), |b| (b >= 'a' and b <= 'z') or b == ' '))
	}

	# the snow codes name the fall's strength alone, so a table row reads
	# `moderate snow` beside `moderate rain`
	expect conditions(71) == "slight snow" and conditions(73) == "moderate snow" and conditions(75) == "heavy snow" and conditions(77) == "snow grains"

	# Why a day has no forecast, the one rule both surfaces read: no place is
	# set; a place is set and no fetch has succeeded; a fetch succeeded and
	# none of its days is stored, or this day is a gap among them; the day
	# falls before the stored forecast's first day (its days counted in a
	# zone ahead of the athlete's today); or after its last. Days are any
	# keys that order as the calendar does (day numbers, or YYYYMMDD), and
	# `first` and `last` are the stored forecast's first and last.
	absence : { place_known : Bool, fetched_known : Bool, days_stored : I64, first : I64, last : I64 }, I64 -> Str
	absence = |s, day|
		if !(s.place_known) {
			"no_place"
		} else if !(s.fetched_known) {
			"not_fetched"
		} else if s.days_stored == 0 {
			"not_stored"
		} else if day < s.first {
			"before_forecast"
		} else if day > s.last {
			"beyond_horizon"
		} else {
			"not_stored"
		}

	expect {
		held = { place_known: Bool.True, fetched_known: Bool.True, days_stored: 3, first: 20261203, last: 20261205 }
		absence({ ..held, place_known: Bool.False }, 20261204) == "no_place"
			and absence({ ..held, fetched_known: Bool.False }, 20261204) == "not_fetched"
			and absence({ ..held, days_stored: 0 }, 20261204) == "not_stored"
			and absence(held, 20261202) == "before_forecast"
			and absence(held, 20261206) == "beyond_horizon"
			and absence(held, 20261204) == "not_stored"
	}

	# a whole number of the unit
	whole : F64 -> Str
	whole = |x| x.round_to_i64_try().ok_or(0).to_str()

	degrees : [Metric, Imperial], F64 -> Str
	degrees = |units, c| "${whole(Units.temp_value(units, c))}°"

	# millimetres whole, a fraction of one to a tenth; inches to a hundredth
	precip : [Metric, Imperial], F64 -> Str
	precip = |units, mm| {
		v = Units.precip_value(units, mm)
		n = match units {
			Metric => if (v > 0.0 and v < 1.0) Fmt.tenths(Fmt.tenths_of(v)) else whole(v)
			Imperial => Fmt.hundredths((v * 100.0).round_to_i64_try().ok_or(0))
		}
		"${n} ${Units.precip_unit(units)}"
	}

	wind : [Metric, Imperial], F64 -> Str
	wind = |units, ms| whole(Units.wind_value(units, ms))

	# the first letter upper-cased, for a reading that opens a line
	capitalised : Str -> Str
	capitalised = |s|
		match Str.to_utf8(s) {
			[b, .. as rest] if b >= 'a' and b <= 'z' => Str.from_utf8_lossy(List.prepend(rest, b - 32))
			_ => s
		}

	# The day in one line, each known group in turn:
	# `Slight rain, high 12°, low 4°, feels like 9°, rain 60% (6 mm), wind 25 km/h gusting 50`.
	# A group the forecast did not supply is left out, and a day with none
	# says so.
	reading : [Metric, Imperial], Day -> Str
	reading = |units, d| {
		parts = List.join([
			if (d.code_known) [capitalised(conditions(d.weather_code))] else [],
			if (d.temp_known) ["high ${degrees(units, d.temp_max_c)}", "low ${degrees(units, d.temp_min_c)}"] else [],
			if (d.feels_known) ["feels like ${degrees(units, d.feels_max_c)}"] else [],
			if d.rain_chance_known and d.precip_known {
				["rain ${whole(d.rain_chance_pct)}% (${precip(units, d.precip_mm)})"]
			} else if d.rain_chance_known {
				["rain ${whole(d.rain_chance_pct)}%"]
			} else if d.precip_known {
				["precipitation ${precip(units, d.precip_mm)}"]
			} else {
				[]
			},
			if (d.wind_known) ["wind ${wind(units, d.wind_max_ms)} ${Units.wind_unit(units)} gusting ${wind(units, d.gust_max_ms)}"] else [],
		])
		if (List.is_empty(parts)) "No forecast values for this day" else Str.join_with(parts, ", ")
	}

	# The day in a few words for a table row or a ladder line:
	# `12°/4° rain 60% wind 25 km/h`.
	short : [Metric, Imperial], Day -> Str
	short = |units, d| {
		parts = List.join([
			if (d.temp_known) ["${degrees(units, d.temp_max_c)}/${degrees(units, d.temp_min_c)}"] else [],
			if (d.rain_chance_known) ["rain ${whole(d.rain_chance_pct)}%"] else [],
			if (d.wind_known) ["wind ${wind(units, d.wind_max_ms)} ${Units.wind_unit(units)}"] else [],
		])
		Str.join_with(parts, " ")
	}

	sample_day : Day
	sample_day = {
		temp_known: Bool.True,
		temp_max_c: 12.0,
		temp_min_c: 4.2,
		feels_known: Bool.True,
		feels_max_c: 9.0,
		feels_min_c: 1.0,
		precip_known: Bool.True,
		precip_mm: 6.0,
		rain_chance_known: Bool.True,
		rain_chance_pct: 60.0,
		wind_known: Bool.True,
		wind_max_ms: 25.0 / 3.6,
		gust_max_ms: 50.0 / 3.6,
		code_known: Bool.True,
		weather_code: 61,
	}

	expect reading(Metric, sample_day) == "Slight rain, high 12°, low 4°, feels like 9°, rain 60% (6 mm), wind 25 km/h gusting 50"
	expect reading(Imperial, sample_day) == "Slight rain, high 54°, low 40°, feels like 48°, rain 60% (0.24 in), wind 16 mph gusting 31"
	expect short(Metric, sample_day) == "12°/4° rain 60% wind 25 km/h"

	# a group with no values is left out rather than read as zero
	expect reading(Metric, { ..sample_day, temp_known: Bool.False, rain_chance_known: Bool.False }) == "Slight rain, feels like 9°, precipitation 6 mm, wind 25 km/h gusting 50"
	expect reading(Metric, { ..sample_day, temp_known: Bool.False, feels_known: Bool.False, precip_known: Bool.False, rain_chance_known: Bool.False, wind_known: Bool.False, code_known: Bool.False }) == "No forecast values for this day"
	expect reading(Metric, { ..sample_day, precip_mm: 0.4, temp_max_c: -0.4 }) == "Slight rain, high 0°, low 4°, feels like 9°, rain 60% (0.4 mm), wind 25 km/h gusting 50"
}
