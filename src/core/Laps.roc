# stride-core: a swim's laps as Strava sends them, read the same way by
# both binaries. A pool swim reaches Strava as the device's laps: Garmin
# calls an interval "one or more consecutive lengths. A new interval starts
# after a rest", and Strava adds up the timer time of each lap "more than
# zero yards" for a pool swim's moving time, so a rest arrives as a lap of
# no distance. The laps are read through the engine's lap_rows view, one
# row per lap in the order Strava lists them.
Laps :: [].{
	# one lap: the seconds from the activity's start to the lap's start, its
	# elapsed seconds, its distance in metres, and the indices of the stream
	# samples it starts and ends on
	Lap : { start_s : I64, elapsed_s : I64, distance_m : F64, start_index : I64, end_index : I64 }

	# a lap of no distance is a rest
	is_rest : Lap -> Bool
	is_rest = |l| l.distance_m <= 0.0

	# Laps that place every lap on the session's clock: each starts at or
	# after the session's start, lasts at least a second, has no negative
	# distance, and starts no earlier than a second before the one before it
	# ends. A lap's start is a whole-second local date and its elapsed time
	# whole seconds, each rounded on its own, so two laps that meet can
	# overlap by a second; an overlap past that is not rounding, and such
	# laps are refused.
	placed : List(Lap) -> Bool
	placed = |laps|
		(
			List.fold(
				laps,
				{ ok: !(List.is_empty(laps)), end: 0.I64 },
				|acc, l| { ok: acc.ok and l.start_s >= 0 and l.start_s >= acc.end - overlap_s and l.elapsed_s > 0 and l.distance_m >= 0.0, end: l.start_s + l.elapsed_s },
			)
		).ok

	# the overlap of two laps that whole-second rounding can make
	overlap_s : I64
	overlap_s = 1

	# Whether the laps mark a rest: placed laps holding at least one rest and
	# at least one interval. Such a swim is read from its laps, since a rest
	# at the wall is where a pool stream's samples stop saying where the
	# swimmer is.
	marks_rest : List(Lap) -> Bool
	marks_rest = |laps| placed(laps) and List.any(laps, is_rest) and List.any(laps, |l| !(is_rest(l)))

	# Each lap's own seconds on the session's clock, as (start, end]: a second
	# two laps share by rounding (placed allows one) belongs to the earlier
	# lap, so the later one starts where the earlier ends. The samples
	# (speed_1s) and the engine's segments both read these spans, so they
	# agree on every second.
	spans : List(Lap) -> List({ lap : Lap, start_s : I64, end_s : I64 })
	spans = |laps|
		(
			List.fold(
				laps,
				{ out: [], last: 0 },
				|acc, l| {
					end_s = l.start_s + l.elapsed_s
					start_s = I64.min(end_s, I64.max(l.start_s, acc.last))
					{ out: List.append(acc.out, { lap: l, start_s, end_s }), last: I64.max(acc.last, end_s) }
				},
			)
		).out

	# The swim's speed second by second from its laps: every second of an
	# interval lap's span at that lap's distance over its elapsed time, each
	# pair carrying the second it ends on, and no second inside a rest. A rest
	# is a hole in the series, so a reader that breaks on a hole of more than
	# one second ends every stretch at every rest.
	speed_1s : List(Lap) -> List({ t : I64, v : F64 })
	speed_1s = |laps|
		List.fold(
			spans(laps),
			[],
			|out, s|
				if is_rest(s.lap) or s.lap.elapsed_s <= 0 {
					out
				} else {
					v = s.lap.distance_m / I64.to_f64(s.lap.elapsed_s)
					List.concat(out, List.map_with_index(List.repeat({}, I64.to_u64_wrap(s.end_s - s.start_s)), |_u, k| { t: s.start_s + 1 + U64.to_i64_wrap(k), v }))
				},
		)

	# The seconds a stretch of speed_1s rests on, the stretch running from
	# the second `first_t` to the second `last_t` (each pair's own second):
	# the elapsed seconds of every interval lap holding one of its seconds.
	# A lap records only its distance and elapsed time, so a stretch reading
	# part of a lap reads the lap's average, which the whole lap covers, and
	# a stretch of whole laps rests on its own seconds alone.
	covered_s : List(Lap), I64, I64 -> I64
	covered_s = |laps, first_t, last_t|
		List.fold(
			spans(laps),
			0,
			|n, s| if (!(is_rest(s.lap)) and s.start_s < last_t and s.end_s >= first_t) n + (s.end_s - s.start_s) else n,
		)

	# the longest hole between two seconds of one stretch of speed_1s
	rest_break_s : I64
	rest_break_s = 1

	# A pool length as a swimmer names it: yards when it is a whole number
	# of yards and not a whole number of metres, metres otherwise, to a
	# tenth when not whole.
	pool_label : F64 -> Str
	pool_label = |m| {
		yd = m / 0.9144
		whole = |x| (x - I64.to_f64(F64.round_to_i64_try(x) ?? 0)).abs() < 0.01
		if whole(yd) and !(whole(m)) {
			"${I64.to_str(F64.round_to_i64_try(yd) ?? 0)} yd"
		} else if whole(m) {
			"${I64.to_str(F64.round_to_i64_try(m) ?? 0)} m"
		} else {
			tenths = F64.round_to_i64_try(m * 10.0) ?? 0
			"${I64.to_str(tenths // 10)}.${I64.to_str(tenths % 10)} m"
		}
	}

	expect pool_label(25.0) == "25 m" and pool_label(22.86) == "25 yd" and pool_label(50.0) == "50 m" and pool_label(33.33) == "33.3 m"

	# a set: 100 m in 80 s, a 20 s rest, 100 m in 100 s
	set_laps : List(Lap)
	set_laps = [
		{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 },
		{ start_s: 80, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 },
		{ start_s: 100, elapsed_s: 100, distance_m: 100.0, start_index: 5, end_index: 9 },
	]

	expect marks_rest(set_laps)
	expect !(marks_rest(List.keep_if(set_laps, |l| !(is_rest(l)))))
	# a rest starting a second before the interval before it ends is the
	# rounding of two whole-second clocks and still placed; two seconds is not
	expect {
		overlapping = |by| [{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 }, { start_s: 80 - by, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 }, { start_s: 100 - by, elapsed_s: 100, distance_m: 100.0, start_index: 5, end_index: 9 }]
		marks_rest(overlapping(1)) and !(marks_rest(overlapping(2))) and !(marks_rest([{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 }, { start_s: 70, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 }]))
	}

	# two intervals sharing a second by rounding give it once, to the first
	expect {
		s = speed_1s([{ start_s: 0, elapsed_s: 4, distance_m: 4.0, start_index: 0, end_index: 1 }, { start_s: 3, elapsed_s: 4, distance_m: 8.0, start_index: 1, end_index: 2 }])
		List.map(s, |p| p.t) == [1, 2, 3, 4, 5, 6, 7] and List.get(s, 3) == Ok({ t: 4, v: 1.0 }) and List.get(s, 4) == Ok({ t: 5, v: 2.0 })
	}

	# every interval second at its lap's speed, none inside the rest, so the
	# series jumps from second 80 to second 101
	expect {
		s = speed_1s(set_laps)
		List.len(s) == 180
			and List.get(s, 79) == Ok({ t: 80, v: 1.25 })
			and List.get(s, 80) == Ok({ t: 101, v: 1.0 })
			and List.all(s, |p| p.t <= 80 or p.t > 100)
	}

	# a stretch of a lap's own seconds rests on that lap alone; one inside a
	# lap rests on the whole lap; one across two laps with no rest between
	# rests on both, and never on the rest beside them
	expect {
		joined = [
			{ start_s: 0, elapsed_s: 60, distance_m: 75.0, start_index: 0, end_index: 3 },
			{ start_s: 60, elapsed_s: 90, distance_m: 100.0, start_index: 3, end_index: 7 },
			{ start_s: 150, elapsed_s: 30, distance_m: 0.0, start_index: 7, end_index: 8 },
			{ start_s: 180, elapsed_s: 60, distance_m: 75.0, start_index: 8, end_index: 11 },
		]
		covered_s(set_laps, 1, 80) == 80
			and covered_s(set_laps, 11, 70) == 80
			and covered_s(set_laps, 101, 150) == 100
			and covered_s(joined, 1, 60) == 60
			and covered_s(joined, 61, 150) == 90
			and covered_s(joined, 31, 90) == 150
			and covered_s(joined, 121, 150) == 90
			and covered_s(joined, 181, 240) == 60
	}

	# a long swim held as one lap, as a device records 400 m swum straight
	# into a 1,500 m: any 20 minutes inside it rest on its 29:35
	expect covered_s([{ start_s: 0, elapsed_s: 1775, distance_m: 1900.0, start_index: 0, end_index: 76 }], 300, 1499) == 1775
}
