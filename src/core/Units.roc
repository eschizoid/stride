# stride-core: the athlete's unit preference, applied at the LAST moment.
#
# Storage and every computation stay SI (metres, m/s); these convert for human
# surfaces only. JSON payloads keep `distance_m` whatever the setting says -
# the envelope is the coaching agent's contract, and a display preference must
# not change what a tool reads (#349). Both binaries render these quantities,
# so the rule lives here: a second copy of a conversion constant is how two
# surfaces drift apart while each looks right alone.
import Fmt
import Sports

Units :: [].{
	# A `units` value as typed or stored, read with case and surrounding
	# spaces ignored: Known for metric or imperial, Unread for anything else.
	parse : Str -> [Known([Metric, Imperial]), Unread]
	parse = |v| {
		t = Str.with_ascii_lowercased(Str.trim(v))
		if t == "imperial" {
			Known(Imperial)
		} else if t == "metric" {
			Known(Metric)
		} else {
			Unread
		}
	}

	expect parse("imperial") == Known(Imperial) and parse(" Imperial ") == Known(Imperial) and parse("METRIC") == Known(Metric)
	expect parse("imperal") == Unread and parse("us") == Unread and parse("") == Unread

	# A value read as a display preference, Metric when it is not understood:
	# a display preference must never be the reason a surface fails.
	units_of : Str -> [Metric, Imperial]
	units_of = |v|
		match parse(v) {
			Known(u) => u
			Unread => Metric
		}

	expect units_of("imperial") == Imperial and units_of("Imperial") == Imperial
	expect units_of("metric") == Metric
	expect units_of("") == Metric
	expect units_of("nonsense") == Metric

	# the system as the config row and every payload spell it
	name : [Metric, Imperial] -> Str
	name = |u|
		match u {
			Metric => "metric"
			Imperial => "imperial"
		}

	expect units_of(name(Imperial)) == Imperial and units_of(name(Metric)) == Metric

	# The distance one split covers: the kilometre, or the international
	# mile (1609.344 m, exact by definition) - the length a splits table
	# segments at, in the athlete's own culture.
	split_len : [Metric, Imperial] -> F64
	split_len = |units|
		match units {
			Metric => 1000.0
			Imperial => 1609.344
		}

	expect split_len(Metric) == 1000.0
	expect split_len(Imperial) == 1609.344

	# 1609.344 is the international mile in metres, exact by definition.
	dist_value : [Metric, Imperial], F64 -> F64
	dist_value = |units, m|
		match units {
			Metric => m / 1000.0
			Imperial => m / 1609.344
		}

	expect dist_value(Metric, 1609.344) == 1.609344
	expect dist_value(Imperial, 1609.344) == 1.0

	dist_unit : [Metric, Imperial] -> Str
	dist_unit = |units|
		match units {
			Metric => "km"
			Imperial => "mi"
		}

	pace_unit : [Metric, Imperial] -> Str
	pace_unit = |units|
		match units {
			Metric => "min/km"
			Imperial => "min/mi"
		}

	expect dist_unit(Imperial) == "mi" and pace_unit(Imperial) == "min/mi"
	expect dist_unit(Metric) == "km" and pace_unit(Metric) == "min/km"

	# 0.3048 is the international foot in metres, exact by definition.
	elev_value : [Metric, Imperial], F64 -> F64
	elev_value = |units, m|
		match units {
			Metric => m
			Imperial => m / 0.3048
		}

	elev_unit : [Metric, Imperial] -> Str
	elev_unit = |units|
		match units {
			Metric => "m"
			Imperial => "ft"
		}

	expect (elev_value(Imperial, 30.48) - 100.0).abs() < 0.001
	expect (elev_value(Metric, 30.48) - 30.48).abs() < 0.001
	expect elev_unit(Imperial) == "ft" and elev_unit(Metric) == "m"

	# m:ss per km or per mile from a distance and a duration. "-" when either
	# is missing: a pace computed from nothing would assert a speed nobody ran.
	pace_per_dist : [Metric, Imperial], F64, I64 -> Str
	pace_per_dist = |units, distance_m, moving_time|
		if distance_m <= 0.0 or moving_time <= 0 {
			"-"
		} else {
			total = (moving_time.to_f64() / dist_value(units, distance_m)).round_to_i64_try().ok_or(0)
			Fmt.mmss(total)
		}

	expect pace_per_dist(Metric, 1000.0, 300) == "5:00"
	expect pace_per_dist(Imperial, 1609.344, 480) == "8:00"
	expect pace_per_dist(Metric, 0.0, 300) == "-"
	expect pace_per_dist(Metric, 1000.0, 0) == "-"

	# A speed in m/s (SI, like every other distance in the engine), rendered as
	# time-per-distance, which is what a runner reads. #351: `m/s` was a raw
	# engine value leaking into a human screen - the defect was the QUANTITY,
	# not the unit, so converting it to mph would have preserved the wrong
	# presentation in a new unit.
	pace_from_speed : [Metric, Imperial], F64 -> Str
	pace_from_speed = |units, mps|
		if mps <= 0.0 {
			"-"
		} else {
			per = match units {
				Metric => 1000.0
				Imperial => 1609.344
			}
			Fmt.mmss((per / mps).round_to_i64_try().ok_or(0))
		}

	expect pace_from_speed(Metric, 2.5) == "6:40"
	expect pace_from_speed(Imperial, 2.2352) == "12:00"
	expect pace_from_speed(Metric, 0.0) == "-"

	# The distance a sport's pace is read over, and how it reads aloud:
	# rowing per 500 m and swimming per 100 m in every unit culture, the
	# foot sports per kilometre or per mile as the athlete's units say.
	pace_basis : [Metric, Imperial], Str -> { m : F64, label : Str }
	pace_basis = |units, sport| {
		fam = Sports.canonical(sport)
		label = Sports.pace_label_for(units, fam)
		if (fam == "Rowing" or fam == "Swim") ({ m: Sports.pace_unit(fam).dist_m.to_f64(), label }) else { m: split_len(units), label }
	}

	# a speed in m/s as m:ss over a sport's pace basis, "-" for no speed
	sport_pace : [Metric, Imperial], Str, F64 -> Str
	sport_pace = |units, sport, mps|
		if mps <= 0.0 {
			"-"
		} else {
			Fmt.mmss(((pace_basis(units, sport)).m / mps).round_to_i64_try().ok_or(0))
		}

	expect sport_pace(Metric, "Rowing", 3.7117) == "2:15" and (pace_basis(Imperial, "Rowing")).label == "/500m"
	expect sport_pace(Metric, "Swim", 1.0) == "1:40" and (pace_basis(Metric, "Swim")).m == 100.0
	# the foot sports read as pace_from_speed does
	expect sport_pace(Metric, "Run", 2.5) == pace_from_speed(Metric, 2.5) and sport_pace(Imperial, "TrailRun", 2.2352) == pace_from_speed(Imperial, 2.2352)

	# 0.45359237 is the international avoirdupois pound in kilograms, exact
	# by definition. Storage stays kg (strength_sets.weight_kg); this is the
	# display conversion, like every neighbour above.
	lb_kg : F64
	lb_kg = 0.45359237

	# Whether a value sits on the half-unit grid plates and dumbbells come
	# in (12.5, 20, 22.5). Weights logged in pounds are stored as their exact
	# kilogram conversion, so the grid holds to well within a hundredth.
	on_half : F64 -> Bool
	on_half = |v| {
		d = v * 2.0
		(d - (d.round_to_i64_try().ok_or(0)).to_f64()).abs() < 0.02
	}

	expect on_half(12.5) and on_half(30.0) and !(on_half(11.02)) and !(on_half(13.6))

	# The unit system every human surface of both binaries reads in, and what
	# decided it. A `units` config that reads as metric or imperial decides it.
	# Absent, or stored as something that reads as neither (kept in `unread` so
	# a diagnosis can name it), the stored lifting weights decide: a weight on
	# the half-pound grid and off the half-kilogram one was entered in pounds
	# (25 lb is 11.34 kg), and the reverse in kilograms; a weight on both grids,
	# or on neither, says nothing. The weights decide only on real evidence:
	# at least `min_evidence` weights on one grid and at least twice as many
	# there as on the other, so one stray set never turns every screen. Short
	# of that it is metric, the setting's own default, with the reason: no
	# weight stored at all, or weights that do not settle it.
	Source : [Config, InferredFromWeights, Default([NoWeights, Undecided])]

	min_evidence : U64
	min_evidence = 3

	resolve : Str, List(F64) -> { units : [Metric, Imperial], source : Source, unread : Str }
	resolve = |config, kgs|
		match parse(config) {
			Known(u) => { units: u, source: Config, unread: "" }
			Unread => {
				w = from_weights(kgs)
				{ units: w.units, source: w.source, unread: if (Str.trim(config) == "") "" else config }
			}
		}

	from_weights : List(F64) -> { units : [Metric, Imperial], source : Source }
	from_weights = |kgs| {
		in_lb = |k| on_half(k / lb_kg) and !(on_half(k))
		in_kg = |k| on_half(k) and !(on_half(k / lb_kg))
		weights = List.keep_if(kgs, |k| k > 0.0)
		lb_n = List.len(List.keep_if(weights, in_lb))
		kg_n = List.len(List.keep_if(weights, in_kg))
		if List.is_empty(weights) {
			{ units: Metric, source: Default(NoWeights) }
		} else if lb_n >= min_evidence and lb_n >= 2 * kg_n {
			{ units: Imperial, source: InferredFromWeights }
		} else if kg_n >= min_evidence and kg_n >= 2 * lb_n {
			{ units: Metric, source: InferredFromWeights }
		} else {
			{ units: Metric, source: Default(Undecided) }
		}
	}

	# the source as the doctor payload names it
	source_name : Source -> Str
	source_name = |s|
		match s {
			Config => "config"
			InferredFromWeights => "inferred_from_weights"
			Default(_) => "default"
		}

	# why the default holds, "" when something decided
	default_reason : Source -> Str
	default_reason = |s|
		match s {
			Default(NoWeights) => "no_weights"
			Default(Undecided) => "undecided"
			_ => ""
		}

	# 25 lb, 45 lb and 12.5 lb, and 5, 10 and 20 kg, as stored
	lb3 : List(F64)
	lb3 = [11.33980925, 20.41165665, 5.669904625]

	kg3 : List(F64)
	kg3 = [5.0, 10.0, 20.0]

	# a configured value wins over any weight, read with case and spaces ignored
	expect resolve("metric", lb3) == { units: Metric, source: Config, unread: "" }
	expect resolve(" Imperial ", kg3) == { units: Imperial, source: Config, unread: "" }
	# a stored value that reads as neither is named and read as unset
	expect resolve("imperal", lb3) == { units: Imperial, source: InferredFromWeights, unread: "imperal" }
	expect resolve("us", []) == { units: Metric, source: Default(NoWeights), unread: "us" }
	# three weights on one grid decide; two, or one, do not
	expect resolve("", lb3) == { units: Imperial, source: InferredFromWeights, unread: "" }
	expect resolve("", kg3) == { units: Metric, source: InferredFromWeights, unread: "" }
	expect resolve("", List.take_first(lb3, 2)) == { units: Metric, source: Default(Undecided), unread: "" }
	expect resolve("", [11.33980925]) == { units: Metric, source: Default(Undecided), unread: "" }
	# a mixed log decides only at twice as many on one grid
	expect resolve("", List.concat(lb3, [5.0, 10.0])) == { units: Metric, source: Default(Undecided), unread: "" }
	expect resolve("", List.concat(lb3, [13.6077711, 5.0])) == { units: Imperial, source: InferredFromWeights, unread: "" }
	# no weight at all, against weights on neither grid
	expect resolve("", []) == { units: Metric, source: Default(NoWeights), unread: "" } and resolve("", [0.0]) == { units: Metric, source: Default(NoWeights), unread: "" }
	expect resolve("", [13.3, 7.7, 9.9]) == { units: Metric, source: Default(Undecided), unread: "" }
	expect source_name(Config) == "config" and source_name(InferredFromWeights) == "inferred_from_weights" and source_name(Default(Undecided)) == "default"
	expect default_reason(Default(NoWeights)) == "no_weights" and default_reason(Default(Undecided)) == "undecided" and default_reason(Config) == ""

	# A lifting weight for display, with the precision it was entered at:
	# whole when whole and a half when half, so a 12.5 lb dumbbell reads
	# 12.5 lb and a 20 kg plate 20 kg; a weight off the unit's half grid
	# (one entered in the other unit) reads to one decimal.
	mass_label : [Metric, Imperial], F64 -> Str
	mass_label = |units, kg| {
		v = match units {
			Metric => kg
			Imperial => kg / lb_kg
		}
		unit = match units {
			Metric => "kg"
			Imperial => "lb"
		}
		halves = (v * 2.0).round_to_i64_try().ok_or(0)
		shown = if (!(on_half(v))) Fmt.tenths((v * 10.0).round_to_i64_try().ok_or(0)) else if (halves % 2 == 0) (halves // 2).to_str() else "${(halves // 2).to_str()}.5"
		"${shown} ${unit}"
	}

	expect mass_label(Imperial, 5.669904625) == "12.5 lb" and mass_label(Imperial, 13.6077711) == "30 lb"
	expect mass_label(Metric, 2.5) == "2.5 kg" and mass_label(Metric, 22.5) == "22.5 kg" and mass_label(Metric, 20.0) == "20 kg"
	expect mass_label(Metric, 27.2155422) == "27.2 kg" and mass_label(Imperial, 27.2155422) == "60 lb"
	expect mass_label(Metric, 13.6077711) == "13.6 kg" and mass_label(Imperial, 10.0) == "22.0 lb"

	# A month's lifted volume: kilograms under a tonne and tonnes to one
	# decimal above it, or pounds under a thousand and thousands of pounds
	# to one decimal above.
	tonnage_label : [Metric, Imperial], F64 -> Str
	tonnage_label = |units, kg| {
		v = match units {
			Metric => kg
			Imperial => kg / lb_kg
		}
		big = match units {
			Metric => " t"
			Imperial => "k lb"
		}
		small = match units {
			Metric => " kg"
			Imperial => " lb"
		}
		whole = v.round_to_i64_try().ok_or(0)
		if (whole < 1000) "${whole.to_str()}${small}" else "${Fmt.tenths((v / 100.0).round_to_i64_try().ok_or(0))}${big}"
	}

	expect tonnage_label(Metric, 18400.0) == "18.4 t" and tonnage_label(Imperial, 8346.0) == "18.4k lb"
	expect tonnage_label(Metric, 950.4) == "950 kg" and tonnage_label(Imperial, 300.0) == "661 lb"

	# Speed in km/h or mph from a distance and a duration, to one decimal;
	# "-" when either is missing.
	speed_per_hour : [Metric, Imperial], F64, I64 -> Str
	speed_per_hour = |units, distance_m, secs|
		if distance_m <= 0.0 or secs <= 0 {
			"-"
		} else {
			Fmt.tenths((dist_value(units, distance_m) * 36000.0 / secs.to_f64()).round_to_i64_try().ok_or(0))
		}

	speed_unit : [Metric, Imperial] -> Str
	speed_unit = |units|
		match units {
			Metric => "km/h"
			Imperial => "mph"
		}

	expect speed_per_hour(Metric, 1000.0, 162) == "22.2" and speed_per_hour(Imperial, 1609.344, 180) == "20.0"
	expect speed_per_hour(Metric, 0.0, 100) == "-" and speed_unit(Imperial) == "mph"

	# A split's rate as the sport reads it: a ride's speed, since cycling
	# speed follows the terrain and a rider never speaks of minutes per
	# kilometre, and every other sport's pace per kilometre or mile. The
	# column head names which one it is.
	split_rate : [Metric, Imperial], Str, F64, I64 -> Str
	split_rate = |units, sport, distance_m, secs|
		if (Sports.reads_speed(sport)) speed_per_hour(units, distance_m, secs) else pace_per_dist(units, distance_m, secs)

	split_rate_head : [Metric, Imperial], Str -> Str
	split_rate_head = |units, sport|
		if (Sports.reads_speed(sport)) "speed (${speed_unit(units)})" else "pace (${pace_unit(units)})"

	expect split_rate(Metric, "GravelRide", 1000.0, 162) == "22.2" and split_rate_head(Metric, "Ride") == "speed (km/h)"
	expect split_rate(Metric, "Run", 1000.0, 300) == "5:00" and split_rate_head(Imperial, "Run") == "pace (min/mi)"
	expect split_rate(Metric, "EBikeRide", 1000.0, 162) == "22.2" and split_rate_head(Metric, "EBikeRide") == "speed (km/h)"

	# Weather, stored and published in degrees Celsius, millimetres and metres
	# per second, converted here for a human surface: imperial reads degrees
	# Fahrenheit, inches and mph, metric degrees Celsius, millimetres and
	# km/h. 25.4 mm to the inch and 0.44704 m/s to the mph are exact by
	# definition, as 3.6 km/h to the m/s is.
	temp_value : [Metric, Imperial], F64 -> F64
	temp_value = |units, c|
		match units {
			Metric => c
			Imperial => c * 9.0 / 5.0 + 32.0
		}

	temp_unit : [Metric, Imperial] -> Str
	temp_unit = |units|
		match units {
			Metric => "°C"
			Imperial => "°F"
		}

	precip_value : [Metric, Imperial], F64 -> F64
	precip_value = |units, mm|
		match units {
			Metric => mm
			Imperial => mm / 25.4
		}

	precip_unit : [Metric, Imperial] -> Str
	precip_unit = |units|
		match units {
			Metric => "mm"
			Imperial => "in"
		}

	wind_value : [Metric, Imperial], F64 -> F64
	wind_value = |units, ms|
		match units {
			Metric => ms * 3.6
			Imperial => ms / 0.44704
		}

	# a wind speed reads in the unit a ride's speed does
	wind_unit : [Metric, Imperial] -> Str
	wind_unit = |units| speed_unit(units)

	expect temp_value(Metric, 12.5) == 12.5 and (temp_value(Imperial, 100.0) - 212.0).abs() < 0.0001 and (temp_value(Imperial, -40.0) + 40.0).abs() < 0.0001
	expect (precip_value(Imperial, 25.4) - 1.0).abs() < 0.0001 and precip_value(Metric, 6.0) == 6.0
	expect (wind_value(Metric, 10.0) - 36.0).abs() < 0.0001 and (wind_value(Imperial, 0.44704) - 1.0).abs() < 0.0001
	expect temp_unit(Imperial) == "°F" and precip_unit(Imperial) == "in" and wind_unit(Imperial) == "mph" and wind_unit(Metric) == "km/h"

	# Power zones, Coggan's 7-zone model, as watt ranges from an FTP. lo_w 0
	# opens Z1 at 0 W and hi_w 0 leaves Z7 open above. `stride zones` reads
	# this table through Intensity.power_zones.
	power_zones : F64 -> List({ z : Str, name : Str, lo_w : F64, hi_w : F64 })
	power_zones = |ftp|
		[
			{ z: "Z1", name: "recovery", lo_w: 0.0, hi_w: ftp * 0.55 },
			{ z: "Z2", name: "endurance", lo_w: ftp * 0.56, hi_w: ftp * 0.75 },
			{ z: "Z3", name: "tempo", lo_w: ftp * 0.76, hi_w: ftp * 0.90 },
			{ z: "Z4", name: "threshold", lo_w: ftp * 0.91, hi_w: ftp * 1.05 },
			{ z: "Z5", name: "VO2max", lo_w: ftp * 1.06, hi_w: ftp * 1.20 },
			{ z: "Z6", name: "anaerobic", lo_w: ftp * 1.21, hi_w: ftp * 1.50 },
			{ z: "Z7", name: "neuromuscular", lo_w: ftp * 1.51, hi_w: 0.0 },
		]

	expect List.len(power_zones(200.0)) == 7
}
