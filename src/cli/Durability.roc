import Curves
import Metrics
Durability :: [].{
	# ── efficiency and durability within a session ──────────────────────
	# Aerobic decoupling (output against heart rate, half by half) and the
	# bests held after prior work. Pure: no I/O.

	# ── aerobic decoupling / Pw:HR drift ────────────────────────────────
	#
	# Split the session in half BY TIME, compute efficiency (signal per heartbeat) in
	# each half, report how much it fell. Positive = the second half cost more
	# heartbeats for the same output. By time, not sample COUNT: dropout makes density
	# uneven, so halving the list would compare unlike windows. The two signals are
	# averaged over the same window rather than joined sample-by-sample — a join drops
	# every second where one sensor blinked, biasing whichever half dropped more.
	#
	# KNOWN ASYMMETRY for the pace signal: grade_step emits nothing for stopped
	# time but HR from those seconds stays in the half mean, so a stop-heavy half mixes
	# standing HR against moving-only speeds. Power is immune because coasting emits a
	# real 0 W sample.
	#
	# Known/Unknown, never a bare 0.0: 0.0 is a legitimate PERFECT result, so a
	# 0-sentinel would render an ideal ride and a meterless session identically.
	decoupling_pct : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), I64 -> [Known(F64), Unknown]
	decoupling_pct = |signal, hr, session_s|
		match decoupling_halves(signal, hr, session_s) {
			Known(h) => Known(h.drift_pct)
			Unknown => Unknown
		}

	# The drift and, over the same two halves, how far the second half's mean
	# output moved from the first's (`output_change_pct`, negative when the
	# second half was easier). Friel's Pa:HR reads drift only on a session that
	# held its output: when the output itself changed, the ratio moves with it
	# whatever the heart did, so a reader of the drift needs this number beside it.
	decoupling_halves : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), I64 -> [Known({ drift_pct : F64, output_change_pct : F64 }), Unknown]
	decoupling_halves = |signal, hr, session_s| {
		clean_hr = List.keep_if(hr, |p| Metrics.valid_hr(p.v))
		# a signal sample of 0 is a real reading (coasting, standing still) and must stay:
		# dropping it would flatter the half that contained more of it
		if List.is_empty(signal) or List.is_empty(clean_hr) {
			Unknown
		} else {
			t_lo = List.fold(signal, (List.first(signal)).map_ok(|p| p.t).ok_or(0), |m, p| if (p.t < m) p.t else m)
			t_hi = List.fold(signal, t_lo, |m, p| if (p.t > m) p.t else m)
			mid = t_lo + (t_hi - t_lo) // 2
			# halves are [lo, mid) and [mid, hi] — mid belongs to exactly one of them, so a
			# sample can never be counted twice or dropped
			h1 = half_means(signal, clean_hr, t_lo, mid, First)
			h2 = half_means(signal, clean_hr, mid, t_hi, Second)
			# Coverage gate, relative to the SESSION: the signal must span at least
			# ~10 minutes AND at least half the session's moving time, or the
			# "session drift" is computed from a fragment — a foot pod that died at
			# minute 10 of a 60-minute run must not have its fragment sold as the
			# session. (t_lo/t_hi come from the signal, so a dead sensor shrinks
			# the span; session_s is the activity's moving time.)
			span_ok = (t_hi - t_lo) >= 570 and (t_hi - t_lo) >= session_s // 2
			match (h1, h2) {
				(Known(a), Known(b)) if a.signal > 0.0 and span_ok => {
					e1 = a.signal / a.hr
					e2 = b.signal / b.hr
					pct = (e1 - e2) / e1 * 100.0
					# Magnitude gate: physiological decoupling lives within tens of
					# percent. Beyond ±50 the number is a measurement artifact —
					# GPS creep while standing produces near-zero first-half
					# efficiency and a four-digit "drift" — and an artifact stored
					# as Known poisons every table it reaches. Unknown is honest.
					if ((pct).abs() <= 50.0) Known({ drift_pct: pct, output_change_pct: (b.signal - a.signal) / a.signal * 100.0 }) else Unknown
				}
				_ => Unknown
			}
		}
	}

	# Drift and output change as the durability marker reads them: the two
	# halves of the session after its first `warm_up_s` seconds, measured from
	# the signal's first sample. Friel reads Pa:HR on the steady portion of a
	# session, after its warm-up, as TrainingPeaks' Pa:HR guidance does. While
	# heart rate is still rising to meet the output it lowers the first half's
	# mean, so a warm-up alone reads as drift. Neither source fixes a length
	# for a warm-up the recording does not mark, so `warm_up_s` is a labelled
	# best approximation (ADR 0026): long enough to hold a warm-up of rising
	# output and the minutes heart rate takes to settle at a constant one,
	# while a session of 20 minutes keeps 10 to split. The coverage gate reads
	# the session's moving time less the same seconds.
	warm_up_s : I64
	warm_up_s = 600

	durability_halves : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), I64 -> [Known({ drift_pct : F64, output_change_pct : F64 }), Unknown]
	durability_halves = |signal, hr, session_s| {
		start = List.fold(signal, (List.first(signal)).map_ok(|p| p.t).ok_or(0), |m, p| if (p.t < m) p.t else m) + warm_up_s
		settled = |pairs| List.keep_if(pairs, |p| p.t >= start)
		decoupling_halves(settled(signal), settled(hr), (session_s - warm_up_s).max(0))
	}

	# mean signal and mean HR over one time window. Unknown when either side has no
	# samples in the window or the HR mean is not positive — dividing by it would be
	# meaningless rather than merely imprecise.
	half_means : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), I64, I64, [First, Second] -> [Known({ signal : F64, hr : F64 }), Unknown]
	half_means = |signal, hr, lo, hi, which| {
		in_window = |p|
			match which {
				First => p.t >= lo and p.t < hi
				Second => p.t >= lo and p.t <= hi
			}
		s = List.keep_if(signal, in_window)
		h = List.keep_if(hr, in_window)
		if List.is_empty(s) or List.is_empty(h) {
			Unknown
		} else {
			mean_s = List.fold(s, 0.0, |a, p| a + p.v) / (List.len(s)).to_f64()
			mean_h = List.fold(h, 0.0, |a, p| a + p.v) / (List.len(h)).to_f64()
			if (mean_h > 0.0) Known({ signal: mean_s, hr: mean_h }) else Unknown
		}
	}

	# ── durability: bests after prior work ──────────────────────────────
	# How much of a fresh best an athlete still holds once a session has
	# already cost them a fixed amount of work. Power sports count that work
	# in kilojoules: a Hold-resampled watts stream has one sample per second,
	# so a sample of v watts is v joules, and a pause leaves no samples and
	# adds no work. Pace sports count moving time: the graded speed series
	# has one pair per moving second, so the pairs before the threshold are
	# the seconds already spent moving. The best after the threshold is
	# taken over the remainder only, under the pause rules the whole-session
	# bests use (wall-contiguous windows for power, the bounded moving-axis
	# stitch for pace), so it can never exceed the session's own best at the
	# same duration.
	durability_kj : List(F64)
	durability_kj = [500.0, 1000.0, 2000.0]

	durability_moving_s : List(U64)
	durability_moving_s = [1800, 3600, 5400]

	durability_durations : List(U64)
	durability_durations = [300, 1200]

	# the samples left once cumulative work reaches threshold_kj
	after_work : List({ t : I64, v : F64 }), F64 -> Try(List({ t : I64, v : F64 }), [NotReached])
	after_work = |watts_1s_pairs, threshold_kj| {
		target_j = threshold_kj * 1000.0
		walked = List.fold_until(
			watts_1s_pairs,
			{ joules: 0.0.F64, n: 0.U64, reached: False },
			|acc, p| {
				joules = acc.joules + p.v
				n = acc.n + 1
				if (joules >= target_j) Break({ joules, n, reached: True }) else Continue({ joules, n, reached: False })
			},
		)
		if (walked.reached) Ok(List.drop_first(watts_1s_pairs, walked.n)) else Err(NotReached)
	}

	# the pairs left once threshold_s moving seconds have passed
	after_moving : List({ t : I64, v : F64 }), U64 -> Try(List({ t : I64, v : F64 }), [NotReached])
	after_moving = |speed_pairs, threshold_s|
		if (List.len(speed_pairs) >= threshold_s) Ok(List.drop_first(speed_pairs, threshold_s)) else Err(NotReached)

	post_work_best : List({ t : I64, v : F64 }), F64, U64 -> Try(F64, [NotReached, TooShort])
	post_work_best = |watts_1s_pairs, threshold_kj, window|
		match after_work(watts_1s_pairs, threshold_kj) {
			Ok(rest) => Curves.best_rolling_mean_1s(rest, window)
			Err(NotReached) => Err(NotReached)
		}

	post_moving_best : List({ t : I64, v : F64 }), U64, U64 -> Try(F64, [NotReached, TooShort])
	post_moving_best = |speed_pairs, threshold_s, window| post_moving_best_within(speed_pairs, threshold_s, window, Metrics.max_sample_gap_s)

	post_moving_best_within : List({ t : I64, v : F64 }), U64, U64, I64 -> Try(F64, [NotReached, TooShort])
	post_moving_best_within = |speed_pairs, threshold_s, window, break_s|
		match after_moving(speed_pairs, threshold_s) {
			Ok(rest) => Curves.best_rolling_mean_moving_within(rest, window, break_s)
			Err(NotReached) => Err(NotReached)
		}

	# One durability row: the window's fresh best at a duration beside the
	# best any session held at that duration after the threshold. `known` is
	# false when no session in the window reached the threshold with the
	# duration still to go; after and ratio are then 0, which is not a
	# measurement. A known ratio is at most 1, because the best after a
	# threshold is inside the session whose whole best the fresh figure
	# already counts.
	durability_row : F64, F64, I64 -> { after : F64, ratio : F64, known : Bool }
	durability_row = |fresh, after, sessions| {
		known = after > 0.0 and fresh > 0.0 and sessions > 0
		if known {
			{ after, ratio: after / fresh, known: True }
		} else {
			{ after: 0.0, ratio: 0.0, known: False }
		}
	}
}

# ── tests ───────────────────────────────────────────────────────────

# ── aerobic decoupling ───────────────────────────────────────────────
# Flat 200W for 20 minutes; HR rises 100 -> 110 exactly at the half boundary (mid =
# t_lo + span//2 = 599, which belongs to the SECOND half). Efficiency goes 200/100 = 2.0 to 200/110 = 1.818,
# so the drift is (2.0 - 1.818) / 2.0 = 9.09% — the same output costing more heartbeats.
# 20 minutes, not 20 samples: the SIGNAL must span ~9.5 min and at least half the session.
expect {
	power = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 599) 100.0 else 110.0 }))
	match Durability.decoupling_pct(power, hr, 1200) {
		Known(d) => (d - 9.0909).abs() < 0.01
		Unknown => False
	}
}

# a perfectly steady session drifts 0 — and that 0 is a REAL answer, which is exactly why
# the Known/Unknown pair exists instead of a 0-sentinel
expect {
	power = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 100.0 }))
	match Durability.decoupling_pct(power, hr, 1200) {
		Known(d) => (d).abs() < 0.001
		Unknown => False
	}
}

# no power at all is Unknown, not 0 — a session without a meter must not render as a
# flawless one
expect {
	match Durability.decoupling_pct([], [{ t: 0, v: 100.0 }], 1200) {
		Known(_) => False
		Unknown => True
	}
}

# a signal that only spans a FRAGMENT of the session (foot pod died at minute 10 of 60)
# must not have that fragment sold as the session's drift — a short span is Unknown
expect {
	power = Iter.fold((0.I64..<400).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<400).iter(), [], |acc, t| List.append(acc, { t, v: 120.0 }))
	match Durability.decoupling_pct(power, hr, 1200) {
		Known(_) => False
		Unknown => True
	}
}

# GPS creep: standing 10 min (jitter speeds ~0.05 m/s) then running 10 min computes a
# four-digit "drift" — an artifact, not physiology. Beyond ±50% is Unknown, never Known
expect {
	speed = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 0.05 else 3.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 80.0 else 150.0 }))
	match Durability.decoupling_pct(speed, hr, 1200) {
		Known(_) => False
		Unknown => True
	}
}

# HR that is all junk (a dropped strap reading 20 bpm) leaves nothing to divide by
expect {
	power = [{ t: 0, v: 200.0 }, { t: 10, v: 200.0 }]
	match Durability.decoupling_pct(power, [{ t: 0, v: 20.0 }, { t: 10, v: 20.0 }], 1200) {
		Known(_) => False
		Unknown => True
	}
}

# ── durability ──────────────────────────────────────────────────────

# a 1 Hz stretch of constant value, starting at second t0
flat_pairs = |t0, n, v| List.map_with_index(List.repeat(v, n), |x, i| { t: t0 + (i).to_i64_wrap(), v: x })

# a ride: 3000 s at 200 W (600 kJ) then 1200 s at 250 W. Past 500 kJ the best
# 5 minutes is the 250 W finish; 1000 kJ is never reached (600 kJ + 1200 s at
# 250 W is 900 kJ)
expect {
	ride = List.concat(flat_pairs(0, 3000, 200.0), flat_pairs(3000, 1200, 250.0))
	after500 = Durability.post_work_best(ride, 500.0, 300)
	after1000 = Durability.post_work_best(ride, 1000.0, 300)
	(
		match after500 {
			Ok(w) => (w - 250.0).abs() < 0.001
			Err(_) => False
		}
	)
		and after1000 == Err(NotReached)
}

# a row at rowing power: 3600 s at 150 W (540 kJ), then 300 s at 180 W. Past
# 500 kJ the 5-minute best is the 180 W piece, and 20 minutes no longer fit
# in what is left
expect {
	row = List.concat(flat_pairs(0, 3600, 150.0), flat_pairs(3600, 300, 180.0))
	(
		match Durability.post_work_best(row, 500.0, 300) {
			Ok(w) => (w - 180.0).abs() < 0.001
			Err(_) => False
		}
	)
		and Durability.post_work_best(row, 500.0, 1200) == Err(TooShort)
}

# a pause adds no work: two 1500 s stretches at 200 W with an hour between
# them hold exactly 600 kJ, so 600 kJ is reached on the last sample and
# nothing is left after it
expect {
	paused = List.concat(flat_pairs(0, 1500, 200.0), flat_pairs(5100, 1500, 200.0))
	(
		match Durability.after_work(paused, 600.0) {
			Ok(rest) => List.is_empty(rest)
			Err(_) => False
		}
	)
		and Durability.after_work(paused, 600.1) == Err(NotReached)
}

# a fade: the session's whole 5-minute best is the fresh opening, and the
# best after 500 kJ is lower, so the post-threshold best never exceeds it
expect {
	fade = List.concat(flat_pairs(0, 600, 300.0), flat_pairs(600, 3000, 220.0))
	whole = Curves.best_rolling_mean_1s(fade, 300)
	after = Durability.post_work_best(fade, 500.0, 300)
	match (whole, after) {
		(Ok(w), Ok(a)) => (w - 300.0).abs() < 0.001 and (a - 220.0).abs() < 0.001 and a <= w
		_ => False
	}
}

# a run: 1800 moving seconds at 3.0 m/s, then 600 at 3.5. Past 30 minutes the
# best 5 minutes is the faster finish; 60 minutes is never reached
expect {
	run = List.concat(flat_pairs(0, 1800, 3.0), flat_pairs(1800, 600, 3.5))
	(
		match Durability.post_moving_best(run, 1800, 300) {
			Ok(s) => (s - 3.5).abs() < 0.001
			Err(_) => False
		}
	)
		and Durability.post_moving_best(run, 3600, 300) == Err(NotReached)
}

# a swim with a one-second stall hole after every 100 m length: moving time,
# not wall time, is what counts, so the holes neither delay the threshold nor
# break the 5-minute window after it
expect {
	lengths = Iter.fold((0.U64..<24).iter(), [], |acc, k| List.concat(acc, flat_pairs((k).to_i64_wrap() * 101, 100, if (k >= 18) 1.4 else 1.2)))
	(
		match Durability.post_moving_best(lengths, 1800, 300) {
			Ok(s) => (s - 1.4).abs() < 0.001
			Err(_) => False
		}
	)
		and Durability.post_moving_best(lengths, 1800, 1200) == Err(TooShort)
}

# a durability row is a ratio only when some session reached the threshold
expect {
	known = Durability.durability_row(250.0, 225.0, 3)
	unknown = Durability.durability_row(250.0, 0.0, 0)
	known.known and (known.ratio - 0.9).abs() < 0.001 and (known.after - 225.0).abs() < 0.001
		and !unknown.known and unknown.ratio.abs() < 0.001 and unknown.after.abs() < 0.001
}
