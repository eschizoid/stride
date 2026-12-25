# stride-core: the distances a runner races, and what a race at one of
# them says about another, as both binaries state them.
#
# The engine stores each run's fastest time over each distance (the
# engine's Curves.race_best), `pace-curve` lists the fastest in its window
# with a predicted range for the distances without a hard one, and the
# window's career page for running lists the fastest of the whole history.
# The distances, their names, which of them an athlete's units show and the
# relation a prediction reads live here, so the two surfaces cannot
# disagree on any of them.
import Fmt

Races :: [].{
	# The standard distances, shortest first: a kilometre and a mile, the
	# short race of each unit system, then the four road races every
	# country runs in kilometres. Strava's best efforts list these among
	# others (support.strava.com/en-us/articles/15401661). `key` names a
	# distance in the payload and `column` its activity_metrics column, and
	# `z4_column` the seconds of the best whose heart rate sat above the zone 3
	# ceiling.
	Distance : { key : Str, metres : F64, column : Str, z4_column : Str }

	distances : List(Distance)
	distances = [
		{ key: "1k", metres: 1000.0, column: "race_1k_s", z4_column: "race_1k_z4_s" },
		{ key: "mile", metres: 1609.344, column: "race_mile_s", z4_column: "race_mile_z4_s" },
		{ key: "5k", metres: 5000.0, column: "race_5k_s", z4_column: "race_5k_z4_s" },
		{ key: "10k", metres: 10000.0, column: "race_10k_s", z4_column: "race_10k_z4_s" },
		{ key: "half", metres: 21097.5, column: "race_half_s", z4_column: "race_half_z4_s" },
		{ key: "marathon", metres: 42195.0, column: "race_marathon_s", z4_column: "race_marathon_z4_s" },
	]

	# A run that recorded at least this share of a distance and less than all
	# of it is just short of it, said in its own words with the distance it
	# recorded, never as a time over the distance: a GPS reads a course a
	# little short or long, and a time scaled up to the distance would be
	# one no recording holds. Further short is a shorter run. A labelled
	# best approximation (ADR 0026), which moves only words.
	short_share : F64
	short_share = 0.97

	# What a distance is called aloud: the road races by the names they are
	# run under in every unit culture, 5K and 10K, so a screen in miles
	# names no kilometre but the one only a metric athlete is shown.
	name : Str -> Str
	name = |key|
		if (key == "1k") "1 km"
		else if (key == "mile") "1 mile"
		else if (key == "5k") "5K"
		else if (key == "10k") "10K"
		else if (key == "half") "half marathon"
		else if (key == "marathon") "marathon"
		else key

	# The distances an athlete's units show: the kilometre to a metric
	# athlete and the mile to an imperial one, beside the four road races.
	# The payload carries every distance whatever the units.
	shown : [Metric, Imperial] -> List(Distance)
	shown = |units| {
		other = match units {
			Metric => "mile"
			Imperial => "1k"
		}
		List.keep_if(distances, |d| d.key != other)
	}

	# What a distance without a time reads, by its status (the
	# activity_race_bests view's): a run analyze has not read for its race
	# distances yet, a run read without a distance stream, a run that
	# recorded the distance and holds no stretch of its recording covering
	# it unbroken, a run a little short of it with the
	# distance it recorded (`recorded`, in the athlete's unit to the
	# hundredth), and none.
	untimed_words : Str, Str -> Str
	untimed_words = |status, recorded|
		if status == "not_scored" {
			"not scored yet"
		} else if status == "no_stream" {
			"no distance stream"
		} else if status == "not_timed" {
			"run, not timed"
		} else if status == "short" {
			"${recorded} recorded, just short"
		} else {
			"not run yet"
		}

	# a race time as h:mm:ss from an hour, else m:ss
	time_str : F64 -> Str
	time_str = |secs| {
		s = secs.round_to_i64_try().ok_or(0)
		if s >= 3600 {
			rest = Fmt.mmss(s % 3600)
			"${(s // 3600).to_str()}:${if (s % 3600 < 600) "0" else ""}${rest}"
		} else {
			Fmt.mmss(s)
		}
	}

	# ── predicting one distance from another: Riegel (1981) ─────────────
	# Riegel's endurance equation, t2 = t1 x (d2 / d1)^k, fitted to world
	# records (Riegel 1981, Am Sci 69:285-290). Riegel's k runs from 1.05 for
	# male recreational runners aged 40 to 70 to 1.08 for elite runners
	# (Vickers and Vertosick 2016, doi.org/10.1186/s13102-016-0052-y, which
	# cites Riegel's figures), and one runner's own k is not known, so a
	# prediction is the range those two exponents give. On 2,303
	# recreational runners the relation was calibrated for races up to the
	# half marathon and read the marathon too fast: its median prediction
	# was 10:09 faster than the race was run, and half of the runners ran
	# 10 minutes or more slower than predicted (Vickers and Vertosick 2016),
	# so a marathon prediction carries that caveat.
	riegel_k_lo : F64
	riegel_k_lo = 1.05

	riegel_k_hi : F64
	riegel_k_hi = 1.08

	# The farthest apart two distances may lie for one to predict the
	# other, as a ratio of the longer to the shorter: the next road race up
	# from each (5 km to 10 km, 10 km to the half marathon, the half to the
	# marathon) and the mile from a kilometre, and no further. The range
	# widens with the ratio's logarithm, and a runner who has never run
	# near a distance has shown nothing about holding it. A labelled best
	# approximation (ADR 0026).
	reach : F64
	reach = 2.2

	# whether `from_m` is near enough to `to_m` to predict it
	within_reach : F64, F64 -> Bool
	within_reach = |from_m, to_m|
		from_m > 0.0 and to_m > 0.0 and from_m != to_m and from_m.max(to_m) / from_m.min(to_m) <= reach

	# The range a best of `secs` over `from_m` predicts over `to_m`, the
	# faster time first: the two exponents read t1 x (d2 / d1)^k each way.
	riegel_range : F64, F64, F64 -> { fast_s : F64, slow_s : F64 }
	riegel_range = |secs, from_m, to_m| {
		ratio = to_m / from_m
		a = secs * ratio.pow(riegel_k_lo)
		b = secs * ratio.pow(riegel_k_hi)
		{ fast_s: a.min(b), slow_s: a.max(b) }
	}

	# whether a prediction of `key` carries the marathon caveat
	reads_fast : Str -> Bool
	reads_fast = |key| key == "marathon"

	# The distance a target's prediction reads from, among the keys of the
	# hard bests `hard` holds: the nearest within reach by the ratio of the
	# two distances, the shorter on a tie, none when no hard best is within
	# reach. A target's own hard best is its measure and predicts nothing.
	source_for : Str, List(Str) -> Try(Distance, [NoSource])
	source_for = |target, hard| {
		to_m = metres_of(target)
		ratio = |d| d.metres.max(to_m) / d.metres.min(to_m)
		near = List.keep_if(distances, |d| d.key != target and List.contains(hard, d.key) and within_reach(d.metres, to_m))
		List.fold(
			near,
			Err(NoSource),
			|acc, d|
				match acc {
					Ok(b) => if (ratio(d) < ratio(b)) Ok(d) else acc
					Err(_) => Ok(d)
				},
		)
	}

	# a distance's metres by its key, 0 for no such distance
	metres_of : Str -> F64
	metres_of = |key| (List.first(List.keep_if(distances, |d| d.key == key))).map_ok(|d| d.metres).ok_or(0.0)
}

# the six distances in order, the mile shown only to an imperial athlete
expect List.map(Races.distances, |d| d.key) == ["1k", "mile", "5k", "10k", "half", "marathon"]
expect List.map(Races.shown(Metric), |d| d.key) == ["1k", "5k", "10k", "half", "marathon"]
expect List.map(Races.shown(Imperial), |d| d.key) == ["mile", "5k", "10k", "half", "marathon"]
expect Races.name("half") == "half marathon" and Races.name("mile") == "1 mile"

# a time past the hour reads with its hours, one under it in minutes
expect Races.time_str(1500.0) == "25:00" and Races.time_str(3725.4) == "1:02:05" and Races.time_str(12660.0) == "3:31:00" and Races.time_str(599.6) == "10:00"

# A 25:00 5 km predicts the 10 km at 2^1.05 to 2^1.08 of it, 51:46 to
# 52:51; the shorter distance from a longer one reads the same relation
# the other way, the faster time first
expect {
	r = Races.riegel_range(1500.0, 5000.0, 10000.0)
	back = Races.riegel_range(3000.0, 10000.0, 5000.0)
	(r.fast_s - 1500.0 * (2.0.F64).pow(1.05)).abs() < 0.001 and (r.slow_s - 1500.0 * (2.0.F64).pow(1.08)).abs() < 0.001
		and Races.time_str(r.fast_s) == "51:46" and Races.time_str(r.slow_s) == "52:51"
		and back.fast_s < back.slow_s and (back.fast_s - 3000.0 * (0.5.F64).pow(1.08)).abs() < 0.001
}

# reach: the next road race up predicts, two up does not
expect Races.within_reach(5000.0, 10000.0) and Races.within_reach(10000.0, 21097.5) and Races.within_reach(21097.5, 42195.0) and Races.within_reach(1000.0, 1609.344)
expect !(Races.within_reach(5000.0, 21097.5)) and !(Races.within_reach(1609.344, 5000.0)) and !(Races.within_reach(5000.0, 5000.0))

# The nearest hard best predicts: the half from the marathon, half as far
# again as the 10 km is short of it, the 10 km from the 5 km before the
# half, and a target with no hard best within reach has no source
expect {
	key = |r| r.map_ok(|d| d.key)
	key(Races.source_for("half", ["5k", "10k", "marathon"])) == Ok("marathon")
		and key(Races.source_for("10k", ["5k", "half"])) == Ok("5k")
		and key(Races.source_for("marathon", ["5k", "10k"])) == Err(NoSource)
		and key(Races.source_for("5k", ["5k"])) == Err(NoSource)
		and key(Races.source_for("mile", ["1k"])) == Ok("1k")
}
expect Races.reads_fast("marathon") and !(Races.reads_fast("half"))

# every distance without a time says why in words
expect Races.untimed_words("short", "4.98 km") == "4.98 km recorded, just short" and Races.untimed_words("not_scored", "") == "not scored yet" and Races.untimed_words("not_timed", "") == "run, not timed" and Races.untimed_words("no_stream", "") == "no distance stream" and Races.untimed_words("not_run", "") == "not run yet"
