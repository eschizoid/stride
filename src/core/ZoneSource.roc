# stride-core: where an athlete's heart-rate zones came from, read from the
# zones themselves, so the engine's summary and doctor and the window's weeks
# view name the same source.
#
# Zones built from one number place the easy/moderate boundary (the top of
# zone 2) by a fixed share of a threshold heart rate. A maximum heart rate
# stands for a threshold at 90 % of it, and Tanaka's formula estimates a
# maximum from age with a spread of about 10 bpm, so zones from a maximum or
# from one untested heart rate are estimates; zones from a marked 30-minute
# test rest on a measured threshold heart rate.
import Sports

ZoneSource :: [].{
	# Friel's zone ceilings as percents of the threshold heart rate, zone 1
	# to zone 4
	friel_pcts : List(I64)
	friel_pcts = [85, 89, 94, 99]

	# the four zone ceilings a threshold heart rate gives, each to the beat
	bounds_of_threshold : I64 -> List(I64)
	bounds_of_threshold = |t| List.map(friel_pcts, |p| (t * p + 50) // 100)

	# the threshold heart rate a maximum one stands for: 90 % of it, to the beat
	threshold_from_max : I64 -> I64
	threshold_from_max = |m| (m * 90 + 50) // 100

	# Tanaka, Monahan and Seals (2001): maximum heart rate is about
	# 208 - 0.7 x age, a population estimate with a spread of about 10 bpm.
	tanaka_max : I64 -> I64
	tanaka_max = |age| ((208.0 - 0.7 * age.to_f64()).round_to_i64_try()).ok_or(0)

	# Where the zone ceilings came from: a tt30 test's threshold heart rate
	# ("test"), Tanaka's maximum for the configured age ("age_formula"), any
	# one heart rate run through bounds_of_threshold, a maximum or a threshold
	# as `stride setup` stores them ("heart_rate"), or set by hand
	# ("setting"); "missing" without four ceilings.
	of : List(I64), { lthr : List(I64), age : I64 } -> Str
	of = |bounds, b| {
		z4 = (List.get(bounds, 3)).ok_or(0)
		guess = (z4 * 100 + 49) // 99
		if List.len(bounds) != 4 {
			"missing"
		} else if List.any(b.lthr, |t| bounds_of_threshold(t) == bounds) {
			"test"
		} else if b.age > 0 and bounds_of_threshold(threshold_from_max(tanaka_max(b.age))) == bounds {
			"age_formula"
		} else if List.any([guess - 2, guess - 1, guess, guess + 1, guess + 2], |t| bounds_of_threshold(t) == bounds) {
			"heart_rate"
		} else {
			"setting"
		}
	}

	# whether the zones were built from one number no test measured, so the
	# easy/moderate boundary they place is an estimate
	estimated : Str -> Bool
	estimated = |source| source == "age_formula" or source == "heart_rate"

	# what an estimated zone set was built from, in words a surface names its
	# estimated easy/moderate boundary by; "" for zones that are not an
	# estimate
	estimate_words : Str -> Str
	estimate_words = |source|
		match source {
			"age_formula" => "an age formula"
			"heart_rate" => "one heart rate given at setup"
			_ => ""
		}

	# ── per sport ─────────────────────────────────────────────────────────
	# Analyze splits each session by its own sport's zones: a per-sport key
	# (`hr_z<n>_max_<sport type, lowercased>`) where one is set, the global
	# ceiling where not. One override as the config holds it: the zone it
	# caps (1 to 4), the lowercased sport type it names, and its ceiling.
	Override : { n : I64, sport : Str, v : I64 }

	# a sport type's four ceilings, its own key where set, else the global
	bounds_for : List(I64), List(Override), Str -> List(I64)
	bounds_for = |global, overrides, sport| {
		key = Str.with_ascii_lowercased(sport)
		List.map_with_index(
			global,
			|g, i| {
				n = i.to_i64_wrap() + 1
				match List.first(List.keep_if(overrides, |o| o.n == n and o.sport == key)) {
					Ok(o) => o.v
					Err(_) => g
				}
			},
		)
	}

	# Where the zones that split each of `sports` came from, and of those the
	# sport types whose easy/moderate boundary is an estimate: `all` when
	# every one of them is, `words` what their zones came from (one source
	# named when they share one). No sports, nothing estimated.
	Estimate : { sports : List(Str), all : Bool, words : Str }

	none : Estimate
	none = { sports: [], all: Bool.False, words: "" }

	estimate : List(I64), List(Override), List(Str), { lthr : List(I64), age : I64 } -> Estimate
	estimate = |global, overrides, sports, inputs| {
		sourced = List.map(sports, |s| { sport: s, source: of(bounds_for(global, overrides, s), inputs) })
		est = List.keep_if(sourced, |s| estimated(s.source))
		kinds = List.fold(est, [], |acc, s| if (List.contains(acc, s.source)) acc else List.append(acc, s.source))
		words =
			match kinds {
				[one] => estimate_words(one)
				_ => "an age formula or one heart rate given at setup"
			}
		if (List.is_empty(est)) none else { sports: List.map(est, |s| s.sport), all: List.len(est) == List.len(sourced), words }
	}

	# the estimated sports by their plain names, each once, joined as a list
	# is read: "running", "running and swimming", "cycling, running and rowing"
	sports_named : Estimate -> Str
	sports_named = |e| {
		names = List.fold(e.sports, [], |acc, s| if (List.contains(acc, Sports.plain_name(s))) acc else List.append(acc, Sports.plain_name(s)))
		if (List.len(names) <= 1) Str.join_with(names, "") else "${Str.join_with(List.drop_last(names, 1), ", ")} and ${(List.last(names)) ?? ""}"
	}
}

expect ZoneSource.bounds_of_threshold(165) == [140, 147, 155, 163]
expect ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(185)) == [142, 149, 157, 165]
expect ZoneSource.tanaka_max(40) == 180 and ZoneSource.tanaka_max(25) == 191
expect ZoneSource.of(ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180)), { lthr: [], age: 40 }) == "age_formula"
expect ZoneSource.of(ZoneSource.bounds_of_threshold(160), { lthr: [160], age: 40 }) == "test"
expect ZoneSource.of(ZoneSource.bounds_of_threshold(161), { lthr: [], age: 0 }) == "heart_rate"
expect ZoneSource.of(ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180)), { lthr: [], age: 0 }) == "heart_rate"
expect ZoneSource.of([120, 145, 158, 168], { lthr: [], age: 0 }) == "setting"
expect ZoneSource.of([], { lthr: [], age: 0 }) == "missing"

# the estimate is named for the two sources built from one untested number,
# and for no other, by full-string equality
expect
	List.map(["age_formula", "heart_rate", "test", "setting", "missing"], ZoneSource.estimated) == [Bool.True, Bool.True, Bool.False, Bool.False, Bool.False]
		and List.map(["age_formula", "heart_rate", "test", "setting", "missing"], ZoneSource.estimate_words) == ["an age formula", "one heart rate given at setup", "", "", ""]

# a sport's own key replaces its global ceiling one zone at a time, and
# other sports read the global set
expect {
	g = [138, 144, 152, 160]
	o = [{ n: 2, sport: "rowing", v: 150 }, { n: 1, sport: "rowing", v: 120 }]
	ZoneSource.bounds_for(g, o, "Rowing") == [120, 150, 152, 160] and ZoneSource.bounds_for(g, o, "Run") == g
}

# zones from an age formula for every sport name the estimate for all of
# them; a sport whose zones were set by hand drops out of it, and a split
# with no sport names nothing
expect {
	g = ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180))
	hand = [{ n: 1, sport: "rowing", v: 120 }, { n: 2, sport: "rowing", v: 145 }, { n: 3, sport: "rowing", v: 158 }, { n: 4, sport: "rowing", v: 168 }]
	inputs = { lthr: [], age: 40 }
	all = ZoneSource.estimate(g, [], ["Run", "Ride"], inputs)
	part = ZoneSource.estimate(g, hand, ["Run", "Rowing", "Swim"], inputs)
	all == { sports: ["Run", "Ride"], all: Bool.True, words: "an age formula" }
		and part == { sports: ["Run", "Swim"], all: Bool.False, words: "an age formula" }
		and ZoneSource.sports_named(part) == "running and swimming"
		and ZoneSource.estimate(g, [], [], inputs) == ZoneSource.none
		and ZoneSource.estimate(g, hand, ["Rowing"], inputs) == ZoneSource.none
		and (ZoneSource.estimate(ZoneSource.bounds_of_threshold(161), [], ["Run"], { lthr: [], age: 0 })).words == "one heart rate given at setup"
}
