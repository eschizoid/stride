# stride-core: the 1 Hz stream discipline, shared by both binaries.
#
# Strava streams are (elapsed_second, value) samples with gaps. Everything
# downstream - the engine's power/pace math, the window's trace channels -
# wants an honest 1 Hz series: gaps up to a fill bound bridged, longer gaps
# treated as pauses and never filled. The bound is max_fill_gap unless the
# caller names its own for a stream recorded at a coarser rate. One
# implementation, because two copies of a resampler is how one surface
# stitches across a pause the other refuses.
Series :: [].{
	max_fill_gap : I64
	max_fill_gap = 10

	# The longest gap between two samples that still counts as elapsed training time.
	# Anything longer is a pause or a dropout: crediting it to whichever band or zone the
	# NEXT sample lands in would invent intensity that was never ridden. The cost is that a
	# stream genuinely sampled slower than this loses the excess, accepted because the
	# alternative manufactures time. Every time-weighted sum reads this one bound: the
	# engine's zones and bands, and the W' balance both binaries draw (core WPrime).
	max_sample_gap_s : I64
	max_sample_gap_s = 30

	# The longest step between two samples a recording bridges, from the
	# recording's own rate. Garmin's Smart recording "records key points where
	# you change direction, pace, or heart rate" where Every Second "records
	# points every second" (Forerunner 230 owner's manual, System Settings,
	# Data Recording Settings), and a phone saving power writes every ten or
	# twenty seconds, so such a recording's samples fall several seconds apart
	# on a steady stretch, and the interval between two of them is a stretch
	# in which nothing changed. The bound is twice the median interval, at
	# least max_fill_gap and at most max_sample_gap_s; a longer step is a
	# pause. Twice the median is a labelled best approximation (ADR 0026): no
	# device documentation states how far apart a Smart recording's samples
	# may fall. The engine's held signals, its pace series, its bests and its
	# work share read this bound, and so does the line the window draws.
	recording_bound : List(F64) -> I64
	recording_bound = |time| spacing_bound(median_spacing(time))

	spacing_bound : I64 -> I64
	spacing_bound = |spacing| I64.min(max_sample_gap_s, I64.max(max_fill_gap, 2 * spacing))

	# The median interval between a recording's samples, in whole seconds,
	# counted from a tally of the intervals so a long 1 Hz stream is never
	# sorted. 0 with fewer than two samples.
	median_spacing : List(F64) -> I64
	median_spacing = |time| {
		gaps = List.keep_if(List.map2(List.drop_last(time, 1), List.drop_first(time, 1), |a, b| (b - a).round_to_i64_try().ok_or(0)), |g| g > 0)
		n = List.len(gaps)
		if n == 0 {
			0
		} else {
			tally = List.fold(gaps, Dict.empty(), |d, g| Dict.insert(d, g, Dict.get(d, g).ok_or(0.U64) + 1))
			# walk the seconds upward until half the intervals are counted
			top = List.fold(gaps, 0.I64, |m, g| I64.max(m, g))
			(
				Iter.fold(
					(1.I64..=top).iter(),
					{ seen: 0.U64, at: 0.I64 },
					|acc, s|
						if acc.at > 0 {
							acc
						} else {
							seen = acc.seen + Dict.get(tally, s).ok_or(0)
							if (seen * 2 > n) { seen, at: s } else { seen, at: 0 }
						},
				)
			).at
		}
	}

	# A negative watt is impossible; a 1-second sample above 2500 W exceeds the
	# highest human peak power ever recorded (elite track sprinters top out ~2500 W),
	# so it's a misreporting trainer / sensor glitch, not effort. Dropping the sample
	# stops one spike from inflating NP and the 20-min best that estimates FTP — and,
	# because an FTP change rescales all history, from corrupting the whole series.
	# This catches GLITCHES (impossible samples), not plausible-but-suspect *sustained*
	# values (e.g. a miscalibrated trainer reading a steady 489 W) — that's a coaching
	# judgment the doctor/coach flags, not something a filter should silently discard.
	valid_watts : F64 -> Bool
	valid_watts = |w|
		w >= 0.0 and w <= 2500.0

	# Resample to 1 Hz, returning (elapsed_second, value) pairs. ONE implementation for both
	# kinds of stream; the mode picks how a fillable gap is bridged:
	#
	#   Hold        - repeat the previous value. Correct for an INSTANTANEOUS signal
	#                 (watts, HR): you measured 200 W, you know nothing newer.
	#   Interpolate - walk linearly to the next value. Required for a CUMULATIVE signal
	#                 (distance): holding it flat and then differencing turns a 5-second
	#                 recording interval into four 0 m/s samples and one 20 m/s spike.
	#
	# Gaps longer than max_fill_gap are pauses and are never filled. Every pair carries its
	# REAL elapsed second, so a consumer can tell a genuine 1 Hz run from one that jumped -
	# which is what keeps a rolling window from stitching across a pause.
	resample_1s_pairs : List({ t : I64, v : F64 }), [Hold, Interpolate] -> List({ t : I64, v : F64 })
	resample_1s_pairs = |samples, mode| resample_1s_pairs_within(samples, mode, max_fill_gap)

	# the same resampler with the fill bound named by the caller: a stream whose
	# device records at a coarser rate than seconds (a pool swim, one sample per
	# length) has intervals that are recorded motion, not pauses, at that rate
	resample_1s_pairs_within : List({ t : I64, v : F64 }), [Hold, Interpolate], I64 -> List({ t : I64, v : F64 })
	resample_1s_pairs_within = |samples, mode, bound|
		# The fold below assumes ascending timestamps: an out-of-order sample dropped
		# WITHOUT advancing the anchor lets one spuriously large timestamp swallow
		# every sample after it until the stream catches up. Ordering is enforced
		# by sorted_by_t, which sorts only when a stream actually needs it.
		List.fold(
			sorted_by_t(samples),
			{ out: [], prev_t: 0.I64, prev_v: 0.0.F64, started: False },
			|acc, s| resample_step(acc, s, mode, bound),
		).out

	# Ascending order is the ONLY thing the resample fold needs, and Strava streams
	# already arrive that way - so check before sorting. Not a micro-optimization: on
	# already-ascending input List.sort_with hits its O(n^2) worst case, the only shape
	# real streams have. One pass carrying the previous timestamp - indexing
	# back per element is the same quadratic shape. Equal timestamps count as
	# ascending: the fold treats them as duplicates.
	ascending_by_t : List({ t : I64, v : F64 }) -> Bool
	ascending_by_t = |samples|
		List.fold(
			samples,
			{ ok: True, prev: 0.I64, started: False },
			|acc, s|
				if !acc.ok {
					acc
				} else if !acc.started {
					{ ok: True, prev: s.t, started: True }
				} else {
					{ ok: s.t >= acc.prev, prev: s.t, started: True }
				},
		).ok

	# ascending already? hand the list back untouched. Otherwise sort - the protection
	# against a stray timestamp is preserved for the streams that genuinely need it.
	sorted_by_t : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	sorted_by_t = |samples|
		if (ascending_by_t(samples)) samples else List.sort_with(samples, |a, b| a.t.order_relative_to(b.t))

	# What to do with the next sample. Pure classification, kept flat and separate so the
	# step below reads as a four-case table instead of a staircase of nested else-ifs.
	resample_case : Bool, I64, I64 -> [First, OutOfOrder, Fill, Pause]
	resample_case = |started, gap, bound|
		if (!started) First else if (gap <= 0) OutOfOrder else if (gap <= bound) Fill else Pause

	resample_step = |acc, s, mode, bound| {
		emit = |out| { out: List.append(out, { t: s.t, v: s.v }), prev_t: s.t, prev_v: s.v, started: True }
		gap = s.t - acc.prev_t
		match resample_case(acc.started, gap, bound) {
			# a duplicate or backwards timestamp: ignore it, keep the anchor
			OutOfOrder => acc
			First => emit(acc.out)
			# pause - resume without filling; the real timestamp is preserved either way
			Pause => emit(acc.out)
			Fill => emit(fill_gap(acc.out, acc.prev_t, acc.prev_v, s.v, gap, mode))
		}
	}

	# the (gap - 1) intermediate seconds between two samples
	fill_gap = |out, prev_t, prev_v, next_v, gap, mode| {
		step = match mode {
			Hold => 0.0.F64
			Interpolate => (next_v - prev_v) / (gap).to_f64()
		}
		Iter.fold(
			(1.U64..<(gap).to_u64_wrap()).iter(),
			out,
			|o, k| List.append(o, { t: prev_t + (k).to_i64_wrap(), v: prev_v + step * (k).to_f64() }),
		)
	}

	# values only, forward-held - the long-standing shape the NP path consumes
	resample_1s : List({ t : I64, v : F64 }) -> List(F64)
	resample_1s = |samples| List.map(resample_1s_pairs(samples, Hold), |p| p.v)

	# Resample a CONTINUOUS stream (distance, altitude) to 1 Hz by LINEAR INTERPOLATION,
	# returning (elapsed_second, value) pairs.
	#
	# `resample_1s` forward-HOLDS, which is correct for an instantaneous signal (watts, HR)
	# and WRONG for a cumulative one. Holding distance flat and then differencing it turns a
	# 5-second recording interval into four 0 m/s samples and one 20 m/s spike - five times
	# the true speed - which normalized_power then raises to the 4th power.
	#
	# Pauses (gap > max_fill_gap) are still not filled, but every pair carries its REAL
	# elapsed second, so a consumer that divides by dt sees the true interval instead of
	# collapsing a 60-second dropout into a single 1-second step.
	resample_1s_linear : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	resample_1s_linear = |samples| resample_1s_pairs(samples, Interpolate)

	# Per-second SPEED from a cumulative distance stream: adjacent resampled
	# pairs differenced over their real dt. A pair spanning more than
	# max_fill_gap is a pause and emits nothing - the same refusal to invent
	# motion the resampler itself makes - and a negative difference (GPS
	# jitter walking the odometer backwards) clamps to zero rather than
	# asserting the athlete ran in reverse.
	speed_1s : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	speed_1s = |dist_pairs| speed_1s_within(dist_pairs, max_fill_gap)

	# the same speed with the longest step it bridges named by the caller
	speed_1s_within : List({ t : I64, v : F64 }), I64 -> List({ t : I64, v : F64 })
	speed_1s_within = |dist_pairs, bound| {
		d1 = resample_1s_pairs_within(dist_pairs, Interpolate, bound)
		List.keep_oks(
			List.map2(d1, List.drop_first(d1, 1), |a, b| { a, b }),
			|x| {
				dt = x.b.t - x.a.t
				if dt >= 1 and dt <= bound {
					raw = (x.b.v - x.a.v) / (dt).to_f64()
					Ok({ t: x.b.t, v: if (raw < 0.0) (0.0) else raw })
				} else {
					Err(Pause)
				}
			},
		)
	}

	# ── splits ──────────────────────────────────────────────────────────
	# Distance splits from the cumulative-distance stream: one row per
	# split_m metres, plus a partial tail when meaningful. Everything SI -
	# the caller picks the split length (1000 for a metric athlete, the
	# international mile for an imperial one) and the renderer converts at
	# the last moment, per the units contract.
	#
	# elapsed_s is WALL seconds between boundary crossings: a stop inside a
	# split belongs to that split's story, the way a runner reads a slow
	# mile. Boundaries land on the 1 Hz resampled sample that crosses the
	# line - between adjacent samples that overshoots split_m by at most
	# one second of travel. Across an unfillable recording pause (the
	# resampler leaves gaps longer than max_fill_gap unfilled) one sample
	# can land several split lengths past the line; the row then spans
	# them all, because the stream holds no evidence of where inside the
	# dropout each line was crossed, and n advances by the whole split
	# lengths the row covered so later rows keep their distance position.
	# A tail under 2% of split_m is boundary noise and is dropped - its
	# wall seconds then belong to no row, so summing elapsed_s can come up
	# short of the activity's own elapsed time.
	#
	# elev_gain_m sums only positive altitude deltas between samples at
	# most max_fill_gap apart - after interpolation that means adjacent
	# seconds the resampler vouched for, since any longer adjacency is a
	# gap it refused to fill. A rise across an unfilled gap is a sensor
	# dropout or an ascent made while paused, and crediting it would
	# assert a climb the stream disclaims; the engine's zone machinery can
	# afford its looser sample-gap bound because it caps the SECONDS it
	# credits, while gain books the full magnitude, so the gate is the
	# resampler's own.
	# elev_known is false when no altitude stream exists at all, and the
	# zeros then are absence, not flat ground. avg_hr is the plain mean of
	# the valid samples inside the span - readings, not seconds, unlike
	# the dt-weighted zone machinery - and hr_known follows the count, the
	# same ambiguous-zero discipline every other absent measurement gets.
	Split : { n : I64, distance_m : F64, elapsed_s : I64, elev_gain_m : F64, elev_known : Bool, avg_hr : F64, hr_known : Bool }

	# how many whole split lengths fit in d, by exact subtraction - a
	# crossing guarantees d >= s, and the count per crossing stays small
	whole_splits : F64, F64, I64 -> I64
	whole_splits = |d, s, k| if (d >= s) whole_splits(d - s, s, k + 1) else k

	splits : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), F64 -> List(Split)
	splits = |dist_pairs, alt_pairs, hr_pairs, split_m| {
		d1 = resample_1s_linear(sorted_by_t(dist_pairs))
		if List.is_empty(d1) or split_m <= 0.0 {
			[]
		} else {
			alt_1s = resample_1s_linear(sorted_by_t(alt_pairs))
			has_alt = !(List.is_empty(alt_1s))
			row_for = |n, start_t, start_d, end_t, end_d| {
				gain = List.fold(List.map2(alt_1s, List.drop_first(alt_1s, 1), |a, b| { a, b }), 0.0.F64, |acc, x|
					if (x.b.t > start_t and x.b.t <= end_t and x.b.t - x.a.t <= max_fill_gap and x.b.v > x.a.v) (acc + (x.b.v - x.a.v)) else acc)
				in_span = List.keep_if(hr_pairs, |p| p.t > start_t and p.t <= end_t)
				n_hr = List.len(in_span)
				mean_hr = if (n_hr == 0) 0.0 else List.fold(in_span, 0.0.F64, |acc, p| acc + p.v) / (n_hr).to_f64()
				{ n, distance_m: end_d - start_d, elapsed_s: end_t - start_t, elev_gain_m: gain, elev_known: has_alt, avg_hr: mean_hr, hr_known: n_hr > 0 }
			}
			first_t = (List.first(d1)).map_ok(|p| p.t).ok_or(0.I64)
			first_d = (List.first(d1)).map_ok(|p| p.v).ok_or(0.0.F64)
			walked = List.fold(
				d1,
				{ rows: [], n: 1.I64, start_t: first_t, start_d: first_d },
				|acc, p|
					if p.v - acc.start_d >= split_m {
						{ rows: List.append(acc.rows, row_for(acc.n, acc.start_t, acc.start_d, p.t, p.v)), n: acc.n + whole_splits(p.v - acc.start_d, split_m, 0), start_t: p.t, start_d: p.v }
					} else {
						acc
					},
			)
			last_t = (List.last(d1)).map_ok(|p| p.t).ok_or(0.I64)
			last_d = (List.last(d1)).map_ok(|p| p.v).ok_or(0.0.F64)
			# a tail under 2% of a split is boundary noise, not a partial split
			if last_d - walked.start_d > split_m * 0.02 {
				List.append(walked.rows, row_for(walked.n, walked.start_t, walked.start_d, last_t, last_d))
			} else {
				walked.rows
			}
		}
	}

	# a recording of a sample a second, or every three seconds, bridges up to
	# max_fill_gap; one every eight seconds up to sixteen; one every fifteen
	# or more up to max_sample_gap_s; and one sample alone, or none, reads as
	# a sample a second does
	expect {
		every = |s| List.map_with_index(List.repeat({}, 40), |_, i| (U64.to_i64_wrap(i) * s).to_f64())
		recording_bound(every(1)) == 10 and recording_bound(every(3)) == 10 and recording_bound(every(8)) == 16 and recording_bound(every(15)) == 30 and recording_bound(every(20)) == 30
			and recording_bound(List.take_first(every(1), 1)) == 10 and recording_bound([]) == 10
	}
	# pauses do not stretch a recording's own step: a sample a second with a
	# stop after every one still bridges up to max_fill_gap
	expect recording_bound(List.join(List.map_with_index(List.repeat({}, 20), |_, i| [(U64.to_i64_wrap(i) * 90).to_f64(), (U64.to_i64_wrap(i) * 90 + 1).to_f64()]))) == 10
	expect resample_1s([{ t: 0.I64, v: 100.0 }, { t: 3.I64, v: 130.0 }]) == [100.0, 100.0, 100.0, 130.0]
	expect resample_1s_linear([{ t: 0.I64, v: 0.0 }, { t: 4.I64, v: 8.0 }]) == [{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 2.0 }, { t: 2.I64, v: 4.0 }, { t: 3.I64, v: 6.0 }, { t: 4.I64, v: 8.0 }]
	# a pause is not filled: the gap stays a gap in the pairs
	expect List.len(resample_1s_linear([{ t: 0.I64, v: 0.0 }, { t: 30.I64, v: 60.0 }])) == 2
	# a caller naming a wider bound has that interval filled, second by second
	expect List.len(resample_1s_pairs_within([{ t: 0.I64, v: 0.0 }, { t: 30.I64, v: 60.0 }], Interpolate, 120)) == 31

	expect speed_1s([{ t: 0.I64, v: 0.0 }, { t: 4.I64, v: 8.0 }]) == [{ t: 1.I64, v: 2.0 }, { t: 2.I64, v: 2.0 }, { t: 3.I64, v: 2.0 }, { t: 4.I64, v: 2.0 }]
	# across a pause no speed is emitted - motion during a 30 s hole is unknowable
	expect speed_1s([{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 3.0 }, { t: 31.I64, v: 100.0 }]) == [{ t: 1.I64, v: 3.0 }]
	# a backwards odometer clamps to zero, not negative speed
	expect speed_1s([{ t: 0.I64, v: 10.0 }, { t: 1.I64, v: 8.0 }]) == [{ t: 1.I64, v: 0.0 }]
	expect sorted_by_t([{ t: 5.I64, v: 1.0 }, { t: 2.I64, v: 2.0 }]) == [{ t: 2.I64, v: 2.0 }, { t: 5.I64, v: 1.0 }]
	expect ascending_by_t([{ t: 1.I64, v: 0.0 }, { t: 1.I64, v: 0.0 }, { t: 2.I64, v: 0.0 }])
}
