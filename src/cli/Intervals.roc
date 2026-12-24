import Metrics
import Pace
import core.Laps
Intervals :: [].{
	# ── interval detection (ADR 0008) ───────────────────────────────────
	# Work and recovery segments from power or pace edges or from laps, a
	# pool's length, and each segment's heart rate. Pure: no I/O.

	# ── interval detection (ADR 0008) — reporting only, power/pace edges ──
	#
	# One signal-agnostic pipeline: smooth (trailing mean) → two-window level-shift
	# edges (a shift counts when the H-second forward mean moves ≥ shift_frac of the
	# session IQR away from the H-second backward mean) → segments between edges →
	# merge neighbors closer than the shift threshold → label work/recovery by the
	# Otsu split of the segment LEVEL MEANS (never the session's global
	# distribution), merge adjacent work, then gate on contrast and work fraction.
	# HR never places edges (it lags effort by 30+ s);
	# it only enriches segments already found (segment_hr below).
	#
	# These constants are the ADR 0008 starting point; every change bumps
	# metrics_rev (Analyze), because a tuning change recomputes history.
	#
	# min_shift is the no-invented-intervals FLOOR on the edge threshold: an edge
	# requires at least this much level change, so steady rides and GPS wobble
	# produce no edges at all. Structure is judged AFTER segmentation (the
	# level-gap threshold, adjacent-work merge and contrast gate in
	# detect_segments), never from the session's global value distribution: a
	# 3x12 with short recoveries is about 80% work samples, so its IQR sits
	# inside the work band, while a progressive ride's ramp inflates its IQR,
	# and a gate on the global spread misjudges both.
	#
	# single_contrast is the contrast gate's limit for a session with ONE work
	# block: the easy median over the work median at most this. An easy run is
	# commonly paced at two thirds of threshold speed or more, a ratio the power
	# limit refuses, so on speed that limit would never find a single threshold
	# block inside an easy run. A progressive session's levels sit closer
	# together than either limit allows (0.83 in ADR 0008's reproduction), so
	# it stays refused under both.
	DetectParams : { smooth_w : U64, hold : U64, shift_frac : F64, min_shift : F64, single_contrast : F64 }

	detect_power_params : DetectParams
	detect_power_params = { smooth_w: 15, hold: 60, shift_frac: 0.20, min_shift: 30.0, single_contrast: 0.65 }

	detect_pace_params : DetectParams
	detect_pace_params = { smooth_w: 30, hold: 90, shift_frac: 0.20, min_shift: 0.3, single_contrast: 0.75 }

	SegmentKind : [Work, Recovery, Warmup, Cooldown]

	# start_s/end_s are REAL stream timestamps (first/last recorded sample of the
	# segment); dur_s is pause-capped elapsed time — per-sample dt clipped at
	# max_sample_gap_s, the same rule time_in_zones lives by — so a traffic stop
	# inside a rep is bridged but never SOLD as sustained effort.
	Segment : { kind : SegmentKind, start_s : I64, end_s : I64, dur_s : I64, avg_signal : F64 }

	# A swim whose laps mark a rest reports its laps as its segments, in
	# order, each over its span (Laps.spans, the seconds the samples give it):
	# each interval lap as work at its distance over its elapsed time, each
	# rest lap as a recovery at no speed. The laps are the device's own
	# account of where an interval starts and stops, so nothing is detected.
	lap_segments : List(Laps.Lap) -> List(Segment)
	lap_segments = |laps|
		List.map(
			Laps.spans(laps),
			|s| {
				l = s.lap
				kind : SegmentKind
				kind = if (Laps.is_rest(l)) Recovery else Work
				speed = if (Laps.is_rest(l) or l.elapsed_s <= 0) 0.0 else l.distance_m / I64.to_f64(l.elapsed_s)
				{ kind, start_s: s.start_s, end_s: s.end_s, dur_s: s.end_s - s.start_s, avg_signal: speed }
			},
		)

	# an interval starting a second before the rest before it ends: the
	# shared second is the rest's in the segments as in the samples, so the
	# segments meet without overlapping and the interval's segment lasts the
	# seconds its samples hold
	expect {
		laps = [
			{ start_s: 0, elapsed_s: 300, distance_m: 400.0, start_index: 0, end_index: 16 },
			{ start_s: 300, elapsed_s: 30, distance_m: 0.0, start_index: 16, end_index: 17 },
			{ start_s: 329, elapsed_s: 1200, distance_m: 1500.0, start_index: 17, end_index: 77 },
		]
		segs = lap_segments(laps)
		samples = List.len(List.keep_if(Laps.speed_1s(laps), |p| p.t > 330))
		List.map(segs, |s| (s.start_s, s.end_s, s.dur_s)) == [(0, 300, 300), (300, 330, 30), (330, 1529, 1199)] and samples == 1199
	}

	# A pool's length, from a stream recorded one sample per length: within
	# every interval lap, each stream sample from the lap's start index to its
	# end index that gains distance is the end of a length, and the lap's
	# distance over those lengths is the pool. It is known only when every
	# interval lap gives the same length to the centimetre and every length
	# took longer than a turn (swim_turn_s), which a stream sampled every one
	# to three seconds never does. `time` and `dist` are the stream's own
	# arrays, index for index, a null sample as Err(Null). A sample with a
	# null distance, or a null time where a length starts, ends no length; a
	# length whose end time is null cannot be timed, so its lap is not read
	# per length.
	pool_length : List(Laps.Lap), List(Try(F64, [Null])), List(Try(F64, [Null])) -> [Known(F64), Unknown]
	pool_length = |laps, time, dist| {
		intervals = List.keep_if(laps, |l| !(Laps.is_rest(l)))
		per_lap = List.map(
			intervals,
			|l| {
				ks = List.map_with_index(List.repeat({}, I64.to_u64_wrap(I64.max(0, l.end_index - l.start_index))), |_u, k| l.start_index + 1 + U64.to_i64_wrap(k))
				at = |xs, i| if (i < 0) Err(OutOfBounds) else List.get(xs, I64.to_u64_wrap(i))
				steps = List.keep_oks(
					ks,
					|k|
						match (at(dist, k - 1), at(dist, k), at(time, k - 1), at(time, k)) {
							(Ok(Ok(d0)), Ok(Ok(d1)), Ok(Ok(t0)), Ok(t1)) if d0 >= 0.0 and d1 > d0 and t0 >= 0.0 => Ok(t1.map_ok(|t| t - t0))
							_ => Err(NoGain)
						},
				)
				in_range = l.start_index >= 0 and l.end_index < U64.to_i64_wrap(List.len(dist))
				untimed_or_turn = |step|
					match step {
						Ok(dt) => dt <= I64.to_f64(Pace.swim_turn_s)
						Err(Null) => True
					}
				if !in_range or List.is_empty(steps) or List.any(steps, untimed_or_turn) {
					Err(NotPerLength)
				} else {
					Ok(l.distance_m / U64.to_f64(List.len(steps)))
				}
			},
		)
		match List.first(per_lap) {
			Ok(Ok(first)) if List.all(
				per_lap,
				|r| match r {
					Ok(m) => (m - first).abs() < 0.01
					Err(_) => False
				},
			) =>
				Known(I64.to_f64(F64.round_to_i64_try(first * 100.0) ?? 0) / 100.0)
			_ => Unknown
		}
	}

	# The pool length a swim reads: only a swim whose stored route holds no
	# positions has one. A pool swim records no GPS, so its route is stored
	# without positions, while an open-water swim's holds them; one whose route
	# is not stored yet has no pool length until it is.
	pool_reading : [NoPositions, Positions, NotStored], List(Laps.Lap), List(Try(F64, [Null])), List(Try(F64, [Null])) -> [Known(F64), Unknown]
	pool_reading = |route, laps, time, dist|
		match route {
			NoPositions => pool_length(laps, time, dist)
			_ => Unknown
		}

	# one open-water lap on a GPS stream sampled every 10 s, evenly enough
	# that the per-length reading alone would call it a 25 m pool
	expect {
		ow = [{ start_s: 0, elapsed_s: 40, distance_m: 100.0, start_index: 0, end_index: 4 }]
		time = List.map([0.0, 10.0, 20.0, 30.0, 40.0], |x| Ok(x))
		dist = List.map([0.0, 25.0, 50.0, 75.0, 100.0], |x| Ok(x))
		pool_length(ow, time, dist) == Known(25.0) and pool_reading(Positions, ow, time, dist) == Unknown and pool_reading(NotStored, ow, time, dist) == Unknown and pool_reading(NoPositions, ow, time, dist) == Known(25.0)
	}

	# a set in a 25 m pool streamed one sample per length: 100 m in four
	# lengths, a rest, then 50 m in two after a sample half a length on a
	# second after the rest, and the distance held at the end
	expect {
		laps = [
			{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 },
			{ start_s: 80, elapsed_s: 20, distance_m: 0.0, start_index: 4, end_index: 5 },
			{ start_s: 100, elapsed_s: 52, distance_m: 50.0, start_index: 5, end_index: 8 },
		]
		time = List.map([0.0, 20.0, 40.0, 60.0, 80.0, 101.0, 125.0, 140.0, 152.0], |x| Ok(x))
		dist = List.map([0.0, 25.0, 50.0, 75.0, 100.0, 112.5, 125.0, 150.0, 150.0], |x| Ok(x))
		pool_length(laps, time, dist) == Known(25.0)
			and lap_segments(laps) == [
				{ kind: Work, start_s: 0, end_s: 80, dur_s: 80, avg_signal: 1.25 },
				{ kind: Recovery, start_s: 80, end_s: 100, dur_s: 20, avg_signal: 0.0 },
				{ kind: Work, start_s: 100, end_s: 152, dur_s: 52, avg_signal: 50.0 / 52.0 },
			]
	}

	# a stream sampled every second gives a length per second, refused; so
	# are laps that disagree on the length
	expect {
		one_hz = [{ start_s: 0, elapsed_s: 4, distance_m: 4.0, start_index: 0, end_index: 4 }]
		pool_length(one_hz, List.map([0.0, 1.0, 2.0, 3.0, 4.0], |x| Ok(x)), List.map([0.0, 1.0, 2.0, 3.0, 4.0], |x| Ok(x))) == Unknown
			and pool_length(
				[{ start_s: 0, elapsed_s: 40, distance_m: 50.0, start_index: 0, end_index: 2 }, { start_s: 40, elapsed_s: 40, distance_m: 50.0, start_index: 2, end_index: 3 }],
				List.map([0.0, 20.0, 40.0, 80.0], |x| Ok(x)),
				List.map([0.0, 25.0, 50.0, 100.0], |x| Ok(x)),
			)
				== Unknown
	}

	# a length whose end time is null cannot be timed, so its lap gives no
	# pool, where the same lap timed throughout gives one
	expect {
		lap = [{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 }]
		dist = List.map([0.0, 25.0, 50.0, 75.0, 100.0], |x| Ok(x))
		untimed = [Ok(0.0), Ok(20.0), Err(Null), Ok(60.0), Ok(80.0)]
		timed = List.map([0.0, 20.0, 40.0, 60.0, 80.0], |x| Ok(x))
		pool_length(lap, untimed, dist) == Unknown and pool_length(lap, timed, dist) == Known(25.0)
	}

	# inclusive-prefix sums with a leading 0, so mean over [i, j) is O(1)
	prefix_sums : List(F64) -> List(F64)
	prefix_sums = |xs|
		List.fold(xs, [0.0.F64], |acc, x| List.append(acc, Metrics.last_or_zero(acc) + x))

	range_mean : List(F64), U64, U64 -> F64
	range_mean = |prefix, i, j|
		if j <= i {
			0.0
		} else {
			hi = List.get(prefix, j) ?? 0.0
			lo = List.get(prefix, i) ?? 0.0
			(hi - lo) / ((j - i)).to_f64()
		}

	# trailing rolling mean: out[i] = mean(xs[max(0, i+1-w) .. i])
	smooth_trailing : List(F64), U64 -> List(F64)
	smooth_trailing = |xs, w| {
		prefix = prefix_sums(xs)
		List.map_with_index(
			xs,
			|_, i| {
				lo = if (i + 1 >= w) i + 1 - w else 0
				range_mean(prefix, lo, i + 1)
			},
		)
	}

	# List.sort_with degrades to O(n^2) on already-sorted input (see the AGENTS
	# performance note) and a smoothed ramp test is EXACTLY that — check first
	ascending_f64 : List(F64) -> Bool
	ascending_f64 = |xs|
		(
			List.fold(
				xs,
				{ ok: True, prev: 0.0.F64, started: False },
				|acc, x|
					if !acc.ok {
						acc
					} else if !acc.started {
						{ ok: True, prev: x, started: True }
					} else {
						{ ok: x >= acc.prev, prev: x, started: True }
					},
			)
		).ok

	# upper median of an unsorted list (0.0 when empty) — used only for the
	# contrast gate, where nearest-rank precision is plenty
	median_f64 : List(F64) -> F64
	median_f64 = |xs| {
		sorted = List.sort_with(xs, |a, b| if (a < b) Before else if (a > b) After else Same)
		List.get(sorted, List.len(sorted) // 2) ?? 0.0
	}

	# value at the given fraction of a SORTED list (nearest-rank)
	sorted_quantile : List(F64), F64 -> F64
	sorted_quantile = |sorted, frac| {
		n = List.len(sorted)
		if n == 0 {
			0.0
		} else {
			idx_f = frac * ((n - 1)).to_f64()
			List.get(sorted, (idx_f + 0.5).to_u64_wrap()) ?? 0.0
		}
	}

	# edge indices: positions where the forward H-mean sits ≥ delta from the backward
	# H-mean. Contiguous qualifying runs collapse to the single strongest position, so
	# one physical transition yields one edge.
	shift_edges : List(F64), U64, F64 -> List(U64)
	shift_edges = |sm, h, delta| {
		n = List.len(sm)
		if n <= 2 * h {
			[]
		} else {
			prefix = prefix_sums(sm)
			walk = Iter.fold(
				(h..<(n - h)).iter(),
				{ edges: [], run_best: 0.0.F64, run_at: 0, in_run: False },
				|acc, i| {
					d = (range_mean(prefix, i, i + h) - range_mean(prefix, i - h, i)).abs()
					if d >= delta {
						if !(acc.in_run) or d > acc.run_best {
							{ ..acc, run_best: d, run_at: i, in_run: True }
						} else {
							acc
						}
					} else if acc.in_run {
						{ edges: List.append(acc.edges, acc.run_at), run_best: 0.0, run_at: 0, in_run: False }
					} else {
						acc
					}
				},
			)
			if (walk.in_run) List.append(walk.edges, walk.run_at) else walk.edges
		}
	}

	# merge boundary list into segments, folding neighbors whose raw means are
	# within delta of each other back together (one physical rep, one segment)
	segments_between : List(F64), List(U64), F64 -> List({ lo : U64, hi : U64, mean : F64 })
	segments_between = |xs, edges, delta| {
		prefix = prefix_sums(xs)
		n = List.len(xs)
		bounds = List.concat(List.concat([0], edges), [n])
		raw = List.map_with_index(
			edges,
			|_, k| {
				lo = List.get(bounds, k) ?? 0
				hi = List.get(bounds, k + 1) ?? n
				{ lo, hi, mean: range_mean(prefix, lo, hi) }
			},
		)
		last_piece = {
			lo = List.get(bounds, List.len(edges)) ?? 0
			{ lo, hi: n, mean: range_mean(prefix, lo, n) }
		}
		List.fold(
			List.append(raw, last_piece),
			[],
			|acc, seg|
				match List.last(acc) {
					Ok(prev) =>
						if (prev.mean - seg.mean).abs() < delta {
							merged = { lo: prev.lo, hi: seg.hi, mean: range_mean(prefix, prev.lo, seg.hi) }
							List.append(drop_last(acc), merged)
						} else {
							List.append(acc, seg)
						}
					Err(_) => List.append(acc, seg)
				},
		)
	}

	drop_last : List(a) -> List(a)
	drop_last = |xs| List.take_first(xs, if (List.is_empty(xs)) 0 else List.len(xs) - 1)

	# the detector. `pairs` is a 1 Hz series with REAL trailing timestamps (the
	# resampler's output) — pauses appear as t-jumps and are bridged: a traffic
	# stop inside a rep does not split it, and unrecorded time is never averaged in.
	detect_segments : List({ t : I64, v : F64 }), DetectParams -> List(Segment)
	detect_segments = |pairs, p| {
		n = List.len(pairs)
		if n < 4 * p.hold {
			[]
		} else {
			xs = List.map(pairs, |x| x.v)
			sm = smooth_trailing(xs, p.smooth_w)
			sorted = if (ascending_f64(sm)) sm else List.sort_with(sm, |a, b| if (a < b) Before else if (a > b) After else Same)
			q25 = sorted_quantile(sorted, 0.25)
			q75 = sorted_quantile(sorted, 0.75)
			iqr = q75 - q25
			{
				# floored, not gated: shift_frac*iqr adapts to noisy signals, and the
				# min_shift floor is what keeps steady rides edge-free — detection does
				# not depend on how much of the ride the work occupies
				adaptive = p.shift_frac * iqr
				delta = if (adaptive > p.min_shift) adaptive else p.min_shift
				# the trailing smoother lags the signal by (w-1)/2 samples, so raw edge
				# positions land that late — shift them back or every work rep starts
				# late and averages in recovery samples (250 W reps would read about 242)
				lag = (p.smooth_w - 1) // 2
				raw_edges = shift_edges(sm, p.hold, delta)
				edges = List.fold(
					raw_edges,
					[],
					|acc, e| {
						shifted = if (e > lag) e - lag else 1
						keep = match List.last(acc) {
							Ok(prev) => shifted > prev
							Err(_) => True
						}
						if (keep) List.append(acc, shifted) else acc
					},
				)
				segs = segments_between(xs, edges, delta)
				# a piece shorter than the hold window is not a segment of its own —
				# fold it into its predecessor (or successor when it leads) so the
				# timeline stays gapless instead of leaving unclassified holes
				prefix = prefix_sums(xs)
				absorbed = List.fold(
					segs,
					[],
					|acc, seg|
						match List.last(acc) {
							Ok(prev) =>
								if seg.hi - seg.lo < p.hold or prev.hi - prev.lo < p.hold {
									List.append(drop_last(acc), { lo: prev.lo, hi: seg.hi, mean: range_mean(prefix, prev.lo, seg.hi) })
								} else {
									List.append(acc, seg)
								}
							Err(_) => List.append(acc, seg)
						},
				)
				kept = List.keep_if(absorbed, |s| s.hi - s.lo >= p.hold)
				# one level is a steady ride, not structure — and the work/recovery
				# threshold comes from the LEVELS THEMSELVES (the two-cluster split
				# below), never from the global distribution: a quantile midpoint of
				# the samples sits ABOVE the reps on a work-dominated ride and would
				# label a 3x12 all-recovery
				if List.len(kept) < 2 {
					[]
				} else {
					sorted_means = List.sort_with(List.map(kept, |s| s.mean), |a, b| if (a < b) Before else if (a > b) After else Same)
					# two-cluster split maximizing between-class variance (Otsu in 1D),
					# gated on CLUSTER-MEAN separation. A largest-adjacent-gap split fails
					# on rowing intervals: ten work and ten recovery levels can make the
					# sorted means quasi-continuous (max gap 10 W) while the clusters sit
					# 46 W apart.
					m_prefix = prefix_sums(sorted_means)
					nm = List.len(sorted_means)
					split = Iter.fold(
						(1..<nm).iter(),
						{ score: 0.0.F64, gap: 0.0.F64, thr: 0.0.F64 },
						|acc, i| {
							lo_mean = range_mean(m_prefix, 0, i)
							hi_mean = range_mean(m_prefix, i, nm)
							w0 = (i).to_f64()
							w1 = ((nm - i)).to_f64()
							score = w0 * w1 * (hi_mean - lo_mean) * (hi_mean - lo_mean)
							if score > acc.score {
								lo_edge = List.get(sorted_means, i - 1) ?? 0.0
								hi_edge = List.get(sorted_means, i) ?? 0.0
								{ score, gap: hi_mean - lo_mean, thr: (lo_edge + hi_edge) / 2.0 }
							} else {
								acc
							}
						},
					)
					labeled0 = List.map(kept, |s| { work: s.mean >= split.thr, lo: s.lo, hi: s.hi, mean: s.mean })
					# adjacent work pieces are ONE effort: a sliced continuous block
					# must not read as reps (a 25-minute steady push would otherwise be
					# carved into back-to-back "reps")
					merged = List.fold(
						labeled0,
						[],
						|acc, s|
							match List.last(acc) {
								Ok(prev) =>
									if prev.work and s.work {
										List.append(drop_last(acc), { work: True, lo: prev.lo, hi: s.hi, mean: range_mean(prefix, prev.lo, s.hi) })
									} else {
										List.append(acc, s)
									}
								Err(_) => List.append(acc, s)
							},
					)
					work_means = List.map(List.keep_if(merged, |s| s.work), |s| s.mean)
					rest_means = List.map(List.keep_if(merged, |s| !(s.work)), |s| s.mean)
					work_med = median_f64(work_means)
					rest_med = median_f64(rest_means)
					# the contrast gate: intervals require the easy parts to be EASY.
					# A progressive ride splits into levels whose "recoveries" sit near
					# the work (a ratio near 0.83) while real structure separates hard
					# (3x12: 0.53, surge ride: 0.75, so the multi-rep limit is 0.80). A
					# SINGLE sustained effort (20-min test, a 40/20 block read as one)
					# is a weaker structural claim and needs the stronger separation
					# its signal's single_contrast names.
					contrast_ok =
						if List.is_empty(work_means) or List.is_empty(rest_means) or work_med <= 0.0 {
							False
						} else {
							limit = if (List.len(work_means) >= 2) 0.80 else p.single_contrast
							rest_med / work_med <= limit
						}
					# work filling nearly the whole timeline is a continuous ride with a
					# warmup, not intervals: a steady ride would otherwise report one
					# 44-minute "rep" covering 0.98 of the ride.
					# Real dense structure stays well under: 3x12 = 0.80, a 5x8min
					# with short recoveries = 0.89 — the ceiling is 0.93.
					work_samples = List.fold(List.keep_if(merged, |s| s.work), 0.U64, |acc, s| acc + (s.hi - s.lo))
					total_samples = List.fold(merged, 0.U64, |acc, s| acc + (s.hi - s.lo))
					work_frac_ok = total_samples > 0 and (work_samples).to_f64() / (total_samples).to_f64() <= 0.93
					if split.gap < p.min_shift or !contrast_ok or !work_frac_ok {
						# levels not meaningfully apart, or the "easy" is not easy —
						# continuous effort, honestly reported as no structure
						[]
					} else {
						labeled = List.map(
							merged,
							|s| {
								# in-range by construction (bounds within [0, n), hi > lo) — the
								# fallback can't fire; it exists so an editing mistake fails a
								# duration expect instead of crashing
								start_t = (List.get(pairs, s.lo)).map_ok(|x| x.t).ok_or(0)
								end_t = (List.get(pairs, s.hi - 1)).map_ok(|x| x.t).ok_or(0)
								capped = Iter.fold(
									((s.lo + 1)..<s.hi).iter(),
									1.I64,
									|acc, i| {
										prev_t = (List.get(pairs, i - 1)).map_ok(|x| x.t).ok_or(0)
										cur_t = (List.get(pairs, i)).map_ok(|x| x.t).ok_or(0)
										dt = cur_t - prev_t
										acc + (if (dt > Metrics.max_sample_gap_s) Metrics.max_sample_gap_s else dt)
									},
								)
								kind : SegmentKind
								kind = if (s.work) Work else Recovery
								{ kind, start_s: start_t, end_s: end_t, dur_s: capped, avg_signal: s.mean }
							},
						)
						with_warm = match List.first(labeled) {
							Ok(f) => if (f.kind == Recovery) (List.set(labeled, 0, { ..f, kind: Warmup })).ok_or(labeled) else labeled
							Err(_) => labeled
						}
						match List.last(with_warm) {
							Ok(l) => if (l.kind == Recovery) (List.set(with_warm, List.len(with_warm) - 1, { ..l, kind: Cooldown })).ok_or(with_warm) else with_warm
							Err(_) => with_warm
						}
					}
				}
			}
		}
	}

	# ── HR enrichment of detected segments (never places edges) ───────

	RepHr : { peak_hr : F64, avg_hr : F64, rec_drop_60s : [Known(F64), Unknown] }

	# HR for ONE work rep, from the 1 Hz HR series (pass the RESAMPLED stream —
	# raw smart-recording samples arrive 4-10 s apart and would leave the short
	# windows below empty on real activities). NoHr when the rep's span holds no
	# samples — honest absence, never zeros posing as measurements.
	#
	# The 60 s recovery drop is only a fitness marker if those 60 s are actually
	# recovery: when the NEXT work rep starts inside the measurement window the
	# drop is Unknown, not a number measured half-way into the following effort.
	segment_hr : Segment, [NextWorkAt(I64), NoNextWork], List({ t : I64, v : F64 }) -> [Hr(RepHr), NoHr]
	segment_hr = |seg, next_work, hr_pairs| {
		inside = List.keep_if(hr_pairs, |h| h.t >= seg.start_s and h.t <= seg.end_s)
		if List.is_empty(inside) {
			NoHr
		} else {
			peak = List.fold(inside, 0.0.F64, |m, h| if (h.v > m) h.v else m)
			avg = List.fold(inside, 0.0.F64, |sum, h| sum + h.v) / ((List.len(inside))).to_f64()
			end_t = seg.end_s + 1
			window_clear = match next_work {
				NextWorkAt(nw) => nw >= end_t + 65
				NoNextWork => True
			}
			drop = if !window_clear {
				Unknown
			} else {
				end_win = List.keep_if(hr_pairs, |h| h.t >= end_t - 5 and h.t < end_t)
				after_win = List.keep_if(hr_pairs, |h| h.t >= end_t + 55 and h.t < end_t + 65)
				if List.is_empty(end_win) or List.is_empty(after_win) {
					Unknown
				} else {
					end_m = List.fold(end_win, 0.0.F64, |sm2, h| sm2 + h.v) / ((List.len(end_win))).to_f64()
					aft_m = List.fold(after_win, 0.0.F64, |sm2, h| sm2 + h.v) / ((List.len(after_win))).to_f64()
					Known(end_m - aft_m)
				}
			}
			Hr({ peak_hr: peak, avg_hr: avg, rec_drop_60s: drop })
		}
	}
}

# ── tests ───────────────────────────────────────────────────────────

# ── interval detection fixtures (ADR 0008) ──────────────────────────

# clean steps: warmup 300s@120, 4×(180s@250 / 120s@100), cooldown 300s@110.
# Expect exactly 4 work segments at ~250W, first segment Warmup, last Cooldown.
expect {
	mk = |dur, w, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v: w }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 250.0, base), mk(120.I64, 100.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 110.0, 1500.I64),
	)
	segs = Intervals.detect_segments(fixture, Intervals.detect_power_params)
	works = List.keep_if(segs, |s| s.kind == Work)
	first_warm = (List.first(segs)).map_ok(|s| s.kind == Warmup).ok_or(False)
	last_cool = (List.last(segs)).map_ok(|s| s.kind == Cooldown).ok_or(False)
	first_work_start = (List.first(works)).map_ok(|w| w.start_s).ok_or(-1)
	List.len(works) == 4
		and first_warm
		and last_cool
		# tight on purpose: the lag-compensated edges must land within 2 s / 2 W of
		# truth, and a wider tolerance would hide a smoothing bias
		and List.all(works, |s| (s.avg_signal - 250.0).abs() < 2.0)
		and List.all(works, |s| s.dur_s >= 176 and s.dur_s <= 184)
		and first_work_start >= 298 and first_work_start <= 302
		# tiling: 4 works + 3 recoveries + warmup + cooldown, interiors all Recovery
		and List.len(segs) == 9
		and List.all(List.drop_first(List.take_first(segs, 8), 1), |s| s.kind == Work or s.kind == Recovery)
}

# negative control on the same fixture: an impossible spread gate detects nothing —
# proves the gate is live and the expect above cannot pass vacuously
expect {
	mk = |dur, w, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v: w }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 250.0, base), mk(120.I64, 100.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 110.0, 1500.I64),
	)
	gated = Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, min_shift: 1000.0 })
	long_hold = Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, hold: 200 })
	List.is_empty(gated) and List.is_empty(List.keep_if(long_hold, |s| s.kind == Work and s.dur_s < 200))
}

# noisy steps: same structure under deterministic ±10W noise — count must hold at 4
expect {
	noise = |i| (((i * 7919) % 21)).to_f64() - 10.0
	mk = |dur, w, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v: w + noise(t0 + i) }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 250.0, base), mk(120.I64, 100.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 110.0, 1500.I64),
	)
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	List.len(works) == 4 and List.all(works, |s| (s.avg_signal - 250.0).abs() < 15.0)
}

# smooth endurance ride: an hour at ~140W with slow drift has NO structure —
# the detector must return nothing, not dress noise up as reps
expect {
	fixture = Iter.fold((0.I64..<3600).iter(), [], |acc, i| List.append(acc, { t: i, v: 140.0 + ((i).to_f64()) / 360.0 }))
	List.is_empty(Intervals.detect_segments(fixture, Intervals.detect_power_params))
}

# GPS-wobble steady run: 40 min at ~3.3 m/s with deterministic wobble — zero work
# segments under PACE parameters (wobble must not invent efforts)
expect {
	wobble = |i| ((((i * 31) % 7)).to_f64() - 3.0) * 0.1
	fixture = Iter.fold((0.I64..<2400).iter(), [], |acc, i| List.append(acc, { t: i, v: 3.3 + wobble(i) }))
	List.is_empty(Intervals.detect_segments(fixture, Intervals.detect_pace_params))
}

# traffic stop mid-rep: a 60 s recording pause inside the first work rep must be
# BRIDGED — still exactly 2 work segments, and the paused rep's span covers the gap
expect {
	mk = |dur, w, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v: w }))
	fixture = List.join([
		mk(300.I64, 120.0, 0.I64), # warmup
		mk(90.I64, 250.0, 300.I64), # rep 1 first half...
		mk(90.I64, 250.0, 450.I64), # ...pause 390..450, then second half
		mk(120.I64, 100.0, 540.I64), # recovery
		mk(180.I64, 250.0, 660.I64), # rep 2
		mk(300.I64, 110.0, 840.I64), # cooldown
	])
	segs = Intervals.detect_segments(fixture, Intervals.detect_power_params)
	works = List.keep_if(segs, |s| s.kind == Work)
	# bridged but pause-capped: 180 recorded seconds + a 60 s stop credited at most
	# max_sample_gap_s (30) = 210, never 240 — a stop is not sustained effort
	first_dur = (List.first(works)).map_ok(|s| s.dur_s).ok_or(0)
	List.len(works) == 2 and first_dur >= 206 and first_dur <= 212
}

# per-rep HR: peak/avg, the 60 s recovery drop, honest absence without HR, and the
# window guard — a drop is Unknown both when the stream ends at the rep and when the
# next work rep starts inside the measurement window
expect {
	seg = |s2, e| { kind: Work, start_s: s2, end_s: e, dur_s: e - s2 + 1, avg_signal: 250.0 }
	hr_to = |n| Iter.fold(
		(0.I64..<n).iter(),
		[],
		|acc, t| {
			v = if (t >= 300 and t < 480) 150.0 else if (t >= 600 and t < 780) 160.0 else 110.0
			List.append(acc, { t, v })
		},
	)
	rep1 = seg(300.I64, 479.I64)
	full = hr_to(1080)
	r1 = Intervals.segment_hr(rep1, NextWorkAt(600.I64), full)
	r1_ok = match r1 {
		Hr(h) => (h.avg_hr - 150.0).abs() < 0.001 and (h.peak_hr - 150.0).abs() < 0.001 and h.rec_drop_60s == Known(40.0)
		NoHr => False
	}
	# next work at 520 < end+65: the "recovery" window would measure the next effort
	guarded = match Intervals.segment_hr(rep1, NextWorkAt(520.I64), full) {
		Hr(h) => h.rec_drop_60s == Unknown
		NoHr => False
	}
	# stream truncated right at the rep's end: no after-window, drop must be Unknown —
	# a 0.0 here would be a fabricated flat-recovery fitness marker
	truncated = match Intervals.segment_hr(rep1, NoNextWork, hr_to(485)) {
		Hr(h) => h.rec_drop_60s == Unknown
		NoHr => False
	}
	no_hr = Intervals.segment_hr(rep1, NoNextWork, []) == NoHr
	r1_ok and guarded and truncated and no_hr
}

# POSITIVE pace fixture — the pace path must be able to detect something, or a
# params swap / units regression silently kills detection for every run and swim
# while all the negative pace tests stay green. 4×(180 s @ 4.5 m/s / 120 s @ 2.0).
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 4.5, base), mk(120.I64, 2.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 2.5, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 2.3, 1500.I64),
	)
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_pace_params), |s| s.kind == Work)
	List.len(works) == 4 and List.all(works, |s| (s.avg_signal - 4.5).abs() < 0.1)
}

# One threshold block inside an easy run is detected on speed: 10 minutes
# easy at 68% of a 3.6 m/s threshold, the block at threshold, the rest
# easy, over 105 minutes. The block is found whole at 20 and at 5 minutes,
# and again with a deterministic +-0.3 m/s of GPS wobble on every sample,
# while a run that steps up through three 20-minute levels finds none.
expect {
	wobble = |i| ((((i * 31) % 7)).to_f64() - 3.0) * 0.1
	run = |block, wob| Iter.fold((0.I64..<6300).iter(), [], |acc, i| List.append(acc, { t: i, v: (if (i >= 600 and i < 600 + block) 3.6 else 2.448) + wob(i) }))
	found = |block, wob| {
		works = List.keep_if(Intervals.detect_segments(run(block, wob), Intervals.detect_pace_params), |s| s.kind == Work)
		match works {
			[w] => (w.dur_s - block).abs() <= 30 and (w.avg_signal - 3.6).abs() < 0.1
			_ => False
		}
	}
	steps = Iter.fold((0.I64..<3600).iter(), [], |acc, i| List.append(acc, { t: i, v: if (i < 1200) 2.8 else if (i < 2400) 3.1 else 3.4 }))
	found(1200, |_| 0.0) and found(300, |_| 0.0) and found(1200, wobble) and found(300, wobble)
		and List.is_empty(List.keep_if(Intervals.detect_segments(steps, Intervals.detect_pace_params), |s| s.kind == Work))
}

# the work the engine's pace detection finds in a GPS run
gps_work = |run| {
	flat = List.repeat(0.0, List.len(run.time))
	pairs = Pace.pace_detect_1s(run.time, run.dist, flat, Sampled("Run"))
	List.keep_if(Intervals.detect_segments(pairs, Intervals.detect_pace_params), |s| s.kind == Work)
}

# a session of `legs`, one after another, recorded by a phone or a watch
# that saves power, a point every one to twenty seconds, the recording
# paused for `paused` seconds once its clock passes `at`
uneven_run : List({ secs : F64, v : F64 }), F64, F64 -> { time : List(F64), dist : List(F64) }
uneven_run = |legs, at, paused| {
	total = List.fold(legs, 0.0, |acc, l| acc + l.secs)
	steps = List.join(List.repeat([17.0, 12.0, 8.0, 4.0, 12.0, 20.0, 15.0, 11.0, 18.0, 1.0, 9.0, 18.0, 13.0, 8.0, 4.0, 12.0, 8.0, 16.0, 1.0, 20.0], 20))
	moving = List.keep_if(List.fold(steps, [0.0], |acc, dt| List.append(acc, Metrics.last_or_zero(acc) + dt)), |t| t <= total)
	covered = |t| (List.fold(legs, { d: 0.0, from: 0.0 }, |acc, l| { d: acc.d + l.v * (t - acc.from).max(0.0).min(l.secs), from: acc.from + l.secs })).d
	{ time: List.map(moving, |t| if (t > at) t + paused else t), dist: List.map(moving, covered) }
}

# A beginner's run on such a recording, 30 minutes at 2.5 m/s between two
# five-minute walks, holds one work block where it was run and at the pace
# it was run, within a step or two of either end. Ten minutes paused inside
# it are bridged as they are on a watch that records every second: the
# block ends that much later and lasts no more than the longest gap
# credited as training time.
expect {
	legs = [{ secs: 300.0, v: 1.3 }, { secs: 1800.0, v: 2.5 }, { secs: 300.0, v: 1.3 }]
	near = |a, b, by| (a - b).abs() <= by
	whole = match gps_work(uneven_run(legs, 0.0, 0.0)) {
		[w] => near(w.start_s, 300, 40) and near(w.end_s, 2100, 40) and near(w.dur_s, 1800, 60) and (w.avg_signal - 2.5).abs() < 0.05
		_ => False
	}
	paused = match gps_work(uneven_run(legs, 1200.0, 600.0)) {
		[w] => near(w.start_s, 300, 40) and near(w.end_s, 2700, 40) and near(w.dur_s, 1800, 60) and (w.avg_signal - 2.5).abs() < 0.05
		_ => False
	}
	whole and paused
}

# A steady run recorded by GPS, easy or brisk, stops and all, holds no
# work on any sample spacing.
expect {
	steady = |seed, cms| gps_work(Pace.gps_run(seed, [{ secs: 3600, cms }], Pace.gps_stops))
	List.is_empty(steady(1, 245)) and List.is_empty(steady(7, 245)) and List.is_empty(steady(42, 320))
}

# One threshold block inside an easy run recorded by GPS, a stop standing
# inside it, is found where it is: one work segment starting where the
# block does on the clock, lasting the block and the stop, at the block's
# speed, for a 20-minute and a 5-minute block on two sample spacings.
expect {
	block = |seed, secs| gps_work(Pace.gps_run(seed, [{ secs: 600, cms: 245 }, { secs, cms: 360 }, { secs: 3000 - secs, cms: 245 }], Pace.gps_stops))
	found = |works, secs|
		match works {
			[w] => (w.start_s - 625).abs() <= 30 and w.dur_s >= secs - 30 and w.dur_s <= secs + 60 and (w.avg_signal - 3.6).abs() < 0.15
			_ => False
		}
	found(block(1, 1200), 1200) and found(block(7, 1200), 1200) and found(block(1, 300), 300) and found(block(7, 300), 300)
}

# Five repeats of three minutes with two minutes easy between them,
# recorded by GPS with a stop inside a repeat and one inside a recovery,
# count as five work segments of about three minutes each.
expect {
	legs = List.join([[{ secs: 600, cms: 245 }], List.join(List.repeat([{ secs: 180, cms: 360 }, { secs: 120, cms: 245 }], 5)), [{ secs: 900, cms: 245 }]])
	reps = |seed| gps_work(Pace.gps_run(seed, legs, Pace.gps_stops))
	five = |works| List.len(works) == 5 and List.all(works, |w| w.dur_s >= 150 and w.dur_s <= 240 and (w.avg_signal - 3.6).abs() < 0.2)
	five(reps(3)) and five(reps(11))
}

# whether `works` are the efforts `want` names, one for one and in order:
# each starting within 30 s of its clock second, lasting within 30 s of its
# seconds, at within 0.15 m/s of its speed
gps_found : List(Intervals.Segment), List({ at : I64, secs : I64, mps : F64 }) -> Bool
gps_found = |works, want|
	List.len(works) == List.len(want)
		and List.all(List.map2(works, want, |w, x| (w.start_s - x.at).abs() <= 30 and (w.dur_s - x.secs).abs() <= 30 and (w.avg_signal - x.mps).abs() < 0.15), |ok| ok)

# A steady road run, its turns, GPS jumps and stops included, holds no work,
# easy or brisk, on any sample spacing.
expect {
	steady = |seed, cms| gps_work(Pace.gps_record(seed, Pace.gps_rough(Pace.gps_seconds([{ secs: 3600, cms }])), Pace.gps_stops))
	List.is_empty(steady(1, 245)) and List.is_empty(steady(7, 245)) and List.is_empty(steady(42, 320))
}

# Six 800 m repeats at 4.4 m/s with two minutes' jog between them, on the
# road run's recording, are six work segments where the repeats are: the
# second lasting its stop as well, the later ones starting later by the
# stops before them.
expect {
	legs = List.join([[{ secs: 600, cms: 260 }], List.join(List.repeat([{ secs: 182, cms: 440 }, { secs: 120, cms: 220 }], 6)), [{ secs: 600, cms: 250 }]])
	want = [
		{ at: 625, secs: 182, mps: 4.4 },
		{ at: 927, secs: 197, mps: 4.4 },
		{ at: 1244, secs: 182, mps: 4.4 },
		{ at: 1576, secs: 182, mps: 4.4 },
		{ at: 1878, secs: 182, mps: 4.4 },
		{ at: 2185, secs: 182, mps: 4.4 },
	]
	reps = |seed| gps_work(Pace.gps_record(seed, Pace.gps_rough(Pace.gps_seconds(legs)), Pace.gps_stops))
	gps_found(reps(5), want) and gps_found(reps(9), want)
}

# A fartlek of five surges of two to five minutes at 3.7 to 4.2 m/s, with
# 90 s to 150 s easy between them, on the road run's recording, is five work
# segments, each where its surge is, as long and as fast.
expect {
	legs = [
		{ secs: 600, cms: 250 },
		{ secs: 120, cms: 400 },
		{ secs: 120, cms: 240 },
		{ secs: 240, cms: 380 },
		{ secs: 90, cms: 230 },
		{ secs: 180, cms: 420 },
		{ secs: 150, cms: 240 },
		{ secs: 300, cms: 370 },
		{ secs: 120, cms: 240 },
		{ secs: 120, cms: 410 },
		{ secs: 600, cms: 245 },
	]
	want = [
		{ at: 625, secs: 120, mps: 4.0 },
		{ at: 865, secs: 240, mps: 3.8 },
		{ at: 1210, secs: 180, mps: 4.2 },
		{ at: 1570, secs: 300, mps: 3.7 },
		{ at: 1990, secs: 120, mps: 4.1 },
	]
	surges = |seed| gps_work(Pace.gps_record(seed, Pace.gps_rough(Pace.gps_seconds(legs)), Pace.gps_stops))
	gps_found(surges(5), want) and gps_found(surges(9), want)
}

# A beginner's run/walk from its first minute, a minute running at 2.5 m/s
# and a minute walking at 1.4 m/s for half an hour, on the road run's
# recording, holds no work: each minute is shorter than the pace hold.
expect {
	legs = List.join(List.repeat([{ secs: 60, cms: 250 }, { secs: 60, cms: 140 }], 15))
	run_walk = |seed| gps_work(Pace.gps_record(seed, Pace.gps_rough(Pace.gps_seconds(legs)), Pace.gps_stops))
	List.is_empty(run_walk(5)) and List.is_empty(run_walk(9))
}

# reps AT the hold boundary: 60 s on / 60 s off is a real VO2 format sitting
# exactly on the parameter — 6 reps must all survive
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 120
		List.concat(mk(60.I64, 300.0, base), mk(60.I64, 100.0, base + 60))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64), rep(4.I64), rep(5.I64)])),
		mk(300.I64, 110.0, 1020.I64),
	)
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	List.len(works) == 6
}

# sub-hold efforts (40/20s HIIT) cannot become individual reps BY DESIGN — the
# whole rep block reads as ONE sustained work segment at its blended level, which
# is the honest semantic (a 40/20 block IS ~continuous sweet-spot effort).
# Tuning hold downward must consciously break this expect, not slip through.
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 60
		List.concat(mk(40.I64, 320.0, base), mk(20.I64, 90.0, base + 40))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64), rep(4.I64), rep(5.I64), rep(6.I64), rep(7.I64)])),
		mk(300.I64, 110.0, 780.I64),
	)
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	one_block = (List.first(works)).map_ok(|s| s.dur_s >= 400).ok_or(False)
	List.len(works) == 1 and one_block
}

# third knob's negative control: an absurd shift_frac finds no edges at all
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 250.0, base), mk(120.I64, 100.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 110.0, 1500.I64),
	)
	List.is_empty(Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, shift_frac: 5.0 }))
}

# the contrast gate's tripwire: near-flat alternation is NOT structure —
# this and the floor expect below are what make future gate tuning a conscious act
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 205.0, base), mk(120.I64, 165.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 170.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 168.0, 1500.I64),
	)
	# 205 W "reps" over 165 W "recovery" is near-flat riding, not intervals: the
	# easy parts sit at 0.82 of the work — above the multi-rep contrast limit —
	# so the detector reports no structure even though the 40 W steps clear the
	# min_shift floor. This pins the near-flat false-positive class.
	near_flat = Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, min_shift: 30.0 })
	List.is_empty(near_flat)
}

# min_shift is a FLOOR on the edge threshold: steps below it produce no edges at
# all. Real 250/100 structure detects with the floor under the step size and
# vanishes when the floor is raised above it.
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	rep = |k| {
		base : I64
		base = 300 + k * 300
		List.concat(mk(180.I64, 250.0, base), mk(120.I64, 100.0, base + 180))
	}
	fixture = List.concat(
		List.concat(mk(300.I64, 120.0, 0.I64), List.join([rep(0.I64), rep(1.I64), rep(2.I64), rep(3.I64)])),
		mk(300.I64, 110.0, 1500.I64),
	)
	above = Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, min_shift: 30.0 })
	below = Intervals.detect_segments(fixture, { ..Intervals.detect_power_params, min_shift: 200.0 })
	List.len(List.keep_if(above, |s| s.kind == Work)) == 4 and List.is_empty(below)
}

# ── interval detection on real and synthetic failure shapes ─────────
# One REAL ride and two synthetics. The real stream holds a false negative no simple
# synthetic shape reproduces, so it stays as the anchor. The other two failure modes reduce to
# clean synthetic shapes (plus the near-flat and floor expects above).

# A real recorded ride (activity 19773062126): a textbook 3x12 min @ ~250-268 W
# with 3 min recoveries, the prescribed threshold session, ~80% work samples, which
# distribution gates alone detect no segments in. Mean watts per 15 s bucket, from the stored
# stream; regenerate only from the activity, never by hand.
expect {
	profile : List(I64)
	profile = [
		111,
		197,
		185,
		206,
		206,
		204,
		204,
		192,
		197,
		194,
		198,
		201,
		248,
		254,
		255,
		258,
		261,
		255,
		259,
		266,
		263,
		266,
		264,
		268,
		262,
		269,
		267,
		271,
		264,
		263,
		267,
		264,
		269,
		269,
		270,
		275,
		269,
		268,
		272,
		273,
		273,
		273,
		272,
		277,
		281,
		277,
		274,
		274,
		265,
		270,
		274,
		270,
		268,
		269,
		268,
		282,
		273,
		273,
		279,
		280,
		111,
		148,
		158,
		171,
		171,
		164,
		157,
		153,
		148,
		157,
		154,
		148,
		263,
		266,
		270,
		275,
		268,
		263,
		267,
		264,
		267,
		274,
		274,
		272,
		266,
		266,
		264,
		267,
		272,
		268,
		261,
		266,
		269,
		267,
		266,
		265,
		269,
		269,
		263,
		260,
		257,
		266,
		264,
		263,
		262,
		255,
		266,
		265,
		271,
		271,
		267,
		267,
		262,
		265,
		268,
		262,
		259,
		256,
		256,
		241,
		116,
		124,
		122,
		118,
		139,
		138,
		125,
		131,
		134,
		137,
		133,
		131,
		249,
		258,
		257,
		251,
		249,
		249,
		254,
		247,
		244,
		249,
		253,
		251,
		248,
		254,
		251,
		250,
		250,
		247,
		254,
		253,
		255,
		246,
		249,
		251,
		249,
		253,
		256,
		257,
		266,
		271,
		267,
		259,
		251,
		279,
		261,
		248,
		248,
		252,
		245,
		257,
		246,
		247,
		252,
		245,
		245,
		251,
		242,
		244,
		95,
	]
	fixture = Iter.fold(
		(0..<(List.len(profile) * 15)).iter(),
		[],
		|acc, i| {
			w = List.get(profile, i // 15) ?? 0
			List.append(acc, { t: (i).to_i64_wrap(), v: (w).to_f64() })
		},
	)
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	List.len(works) == 3 and List.all(works, |s| s.dur_s >= 650 and s.dur_s <= 800 and s.avg_signal >= 240.0 and s.avg_signal <= 280.0)
}

# the false-positive shape: a progressive ride — levels stepping up
# back-to-back with no recoveries between — is ONE continuous effort, not reps.
# (The gentle steps stay under the edge delta, so this rejects via the
# single-effort contrast limit against its warm "easy" parts; the merge has its
# own fixture below.)
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	fixture = List.join([
		mk(420.I64, 185.0, 0.I64),
		mk(400.I64, 215.0, 420.I64),
		mk(400.I64, 235.0, 820.I64),
		mk(500.I64, 250.0, 1220.I64),
		mk(500.I64, 262.0, 1720.I64),
		mk(300.I64, 240.0, 2220.I64),
		mk(180.I64, 170.0, 2520.I64),
	])
	List.is_empty(Intervals.detect_segments(fixture, Intervals.detect_power_params))
}

# the adjacent-work merge, pinned directly: three back-to-back blocks at 200/
# 245/290 W step hard enough to segment separately, and MUST come out as ONE
# work effort at the blended mean — a sliced continuous push is not reps.
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	fixture = List.join([
		mk(420.I64, 130.0, 0.I64),
		mk(400.I64, 200.0, 420.I64),
		mk(400.I64, 245.0, 820.I64),
		mk(400.I64, 290.0, 1220.I64),
		mk(600.I64, 125.0, 1620.I64),
	])
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	List.len(works) == 1 and List.all(works, |s| s.dur_s >= 1150 and s.dur_s <= 1250 and (s.avg_signal - 245.0).abs() < 8.0)
}

# true surge structure with IRREGULAR rep lengths (a music ride, not a workout
# card) survives: what separates it from the ramp above is real recoveries
# between the pushes, not uniform durations.
expect {
	mk = |dur, v, t0| Iter.fold((0.I64..<dur).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	fixture = List.join([
		mk(300.I64, 150.0, 0.I64),
		mk(120.I64, 245.0, 300.I64),
		mk(200.I64, 175.0, 420.I64),
		mk(400.I64, 240.0, 620.I64),
		mk(90.I64, 160.0, 1020.I64),
		mk(70.I64, 250.0, 1110.I64),
		mk(240.I64, 170.0, 1180.I64),
		mk(300.I64, 235.0, 1420.I64),
		mk(280.I64, 155.0, 1720.I64),
	])
	works = List.keep_if(Intervals.detect_segments(fixture, Intervals.detect_power_params), |s| s.kind == Work)
	List.len(works) >= 3 and List.all(works, |s| s.avg_signal >= 230.0 and s.avg_signal <= 255.0)
}
