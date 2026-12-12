import core.Fit
import core.Laps
import core.Load
import core.Series
import core.Sports
import core.Units
Metrics :: [].{
	# ── pure training-science math. no I/O, fully unit-tested. ──────────

	ZoneBounds : { z1_max : F64, z2_max : F64, z3_max : F64, z4_max : F64 }
	ZoneSeconds : { z1 : I64, z2 : I64, z3 : I64, z4 : I64, z5 : I64 }

	# ── resampling ──────────────────────────────────────────────────────
	# The 1 Hz stream discipline lives in core.Series — one implementation
	# for both binaries (the window's pace channel resamples the same
	# streams; a second copy of a resampler is how one surface stitches
	# across a pause the other refuses). These bindings keep the Metrics.*
	# spelling every engine call site and expect uses; the measured
	# sort-vs-check numbers and the mode rationale live with the bodies.

	max_fill_gap : I64
	max_fill_gap = Series.max_fill_gap

	resample_1s_pairs : List({ t : I64, v : F64 }), [Hold, Interpolate] -> List({ t : I64, v : F64 })
	resample_1s_pairs = Series.resample_1s_pairs

	ascending_by_t : List({ t : I64, v : F64 }) -> Bool
	ascending_by_t = Series.ascending_by_t

	sorted_by_t : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	sorted_by_t = Series.sorted_by_t

	resample_1s : List({ t : I64, v : F64 }) -> List(F64)
	resample_1s = Series.resample_1s

	resample_1s_linear : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	resample_1s_linear = Series.resample_1s_linear

	# ── normalized power ────────────────────────────────────────────────
	# 30s rolling average of 1 Hz power, each mean ^4, averaged, ^0.25.

	np_window : U64
	np_window = 30

	normalized_power : List(F64) -> Try(F64, [TooShort])
	normalized_power = |watts_1s| {
		n = List.len(watts_1s)
		if n < np_window {
			Err(TooShort)
		} else {
			prefix = List.fold(watts_1s, [0.0.F64], |acc, w| List.append(acc, last_or_zero(acc) + w))
			window_count = n - np_window + 1
			sum4 = Iter.fold(
				(0.U64..<window_count).iter(),
				0.0.F64,
				|acc, i| {
					hi = get_or_zero(prefix, i + np_window)
					lo = get_or_zero(prefix, i)
					window_avg = (hi - lo) / np_window.to_f64()
					acc + (window_avg * window_avg * window_avg * window_avg)
				},
			)
			Ok((sum4 / window_count.to_f64()).pow(0.25))
		}
	}

	last_or_zero : List(F64) -> F64
	last_or_zero = |xs|
		List.last(xs).ok_or(0.0)

	get_or_zero : List(F64), U64 -> F64
	get_or_zero = |xs, i|
		List.get(xs, i).ok_or(0.0)

	# ── best rolling mean (e.g. the 20-min best power used to derive FTP) ──

	best_rolling_mean : List(F64), U64 -> Try(F64, [TooShort])
	best_rolling_mean = |xs_1s, window| {
		n = List.len(xs_1s)
		if n < window or window == 0 {
			Err(TooShort)
		} else {
			prefix = List.fold(xs_1s, [0.0.F64], |acc, w| List.append(acc, last_or_zero(acc) + w))
			best = Iter.fold(
				(0.U64..<(n - window + 1)).iter(),
				0.0.F64,
				|acc, i| {
					window_avg = (get_or_zero(prefix, i + window) - get_or_zero(prefix, i)) / window.to_f64()
					acc.max(window_avg)
				},
			)
			Ok(best)
		}
	}

	# Best rolling mean over a CONTIGUOUS window of real seconds.
	#
	# `best_rolling_mean` counts SAMPLES, and resampling deletes paused time — so on a
	# ride with a 4-minute stop, ten hard minutes either side land 1200 samples apart and
	# register as a "20-minute best" that was never sustained for 20 continuous minutes.
	# That number becomes MAX(best_20min_w) over 60 days, x0.95, the derived FTP that
	# scores EVERY activity. An inflated 20-minute best rescales the whole load history.
	#
	# Here a window only counts when its real elapsed time matches its sample count, i.e.
	# t[i + w - 1] - t[i] == w - 1. Windows spanning a pause are skipped, not averaged.
	best_rolling_mean_1s : List({ t : I64, v : F64 }), U64 -> Try(F64, [TooShort])
	best_rolling_mean_1s = |pairs, window|
		match best_window_1s(pairs, window) {
			Ok(b) => Ok(b.mean)
			Err(e) => Err(e)
		}

	# The best window itself: its mean, and the wall times of its first and last
	# sample, so what else the session recorded over those seconds can be read
	# (the heart rate a threshold candidate is judged by). On a tie the earliest
	# window wins.
	BestWindow : { mean : F64, first_t : I64, last_t : I64 }

	best_window_1s : List({ t : I64, v : F64 }), U64 -> Try(BestWindow, [TooShort])
	best_window_1s = |pairs, window|
		match best_index(pairs, window) {
			Ok(b) => Ok({ mean: b.mean, first_t: time_at(pairs, b.i), last_t: time_at(pairs, b.i + window - 1) })
			Err(e) => Err(e)
		}

	# The best contiguous window's mean and the index of its first sample. An
	# index rather than a time, so a window found on a re-indexed axis can be
	# placed on the series it was built from.
	best_index : List({ t : I64, v : F64 }), U64 -> Try({ mean : F64, i : U64 }, [TooShort])
	best_index = |axis, window| {
		n = List.len(axis)
		if n < window or window == 0 {
			Err(TooShort)
		} else {
			vals = List.map(axis, |p| p.v)
			prefix = List.fold(vals, [0.0.F64], |acc, w| List.append(acc, last_or_zero(acc) + w))
			best = Iter.fold(
				(0.U64..<(n - window + 1)).iter(),
				Err(NoWindow),
				|acc, i|
					if contiguous(axis, i, window) {
						window_mean = (get_or_zero(prefix, i + window) - get_or_zero(prefix, i)) / window.to_f64()
						match acc {
							Err(_) => Ok({ mean: window_mean, i })
							Ok(b) => if (window_mean > b.mean) Ok({ mean: window_mean, i }) else acc
						}
					} else {
						acc
					},
			)
			match best {
				Ok(b) => Ok(b)
				# every window spanned a pause — no honest sustained effort of this length
				Err(_) => Err(TooShort)
			}
		}
	}

	# The pace variant: rolls over MOVING seconds. The graded speed series is
	# defined on moving time — grade_step re-anchors across a stopped or
	# jittering sample precisely so stopped time cannot deflate speed — so its
	# timestamps carry a one-second hole at every stall, and judged by wall
	# contiguity a real outdoor run shatters into stretches far shorter than
	# any best window: every pace best, and the threshold pace derived from
	# the 20-minute one, comes out absent on data that plainly contains the
	# effort.
	#
	# The stitch is BOUNDED per break, because this value feeds threshold
	# derivation (best 20-min × 0.95 sets the period threshold that scores
	# every pace activity in its window): a break of up to `break_s` wall
	# seconds between two moving seconds collapses to one moving second,
	# while a longer break keeps its wall length, so no best window can
	# quietly span a real rest. A break of dt wall seconds holds dt - 1
	# seconds without distance gained. The default bound is max_sample_gap_s,
	# the same bound that limits countable training time; a sport passes its
	# own through pace_break_s. An unbounded stitch would let a run's fastest
	# fragments, harvested around genuine recoveries, set an inflated
	# threshold for two months of scoring.
	#
	# POWER bests stay on wall time: Hold-resampling emits a sample for every
	# recorded and every filled second and leaves a hole only where a gap
	# exceeds its fill bound, so on the watts path a broken window is a real
	# pause and wall contiguity is the right arbiter of it.
	best_rolling_mean_moving : List({ t : I64, v : F64 }), U64 -> Try(F64, [TooShort])
	best_rolling_mean_moving = |pairs, window| best_rolling_mean_moving_within(pairs, window, max_sample_gap_s)

	best_rolling_mean_moving_within : List({ t : I64, v : F64 }), U64, I64 -> Try(F64, [TooShort])
	best_rolling_mean_moving_within = |pairs, window, break_s|
		match best_window_moving_within(pairs, window, break_s) {
			Ok(b) => Ok(b.mean)
			Err(e) => Err(e)
		}

	# the best moving-time window, reporting the WALL times of its first and last
	# sample: a stitched stall makes that wall span longer than the window
	best_window_moving_within : List({ t : I64, v : F64 }), U64, I64 -> Try(BestWindow, [TooShort])
	best_window_moving_within = |pairs, window, break_s| {
		reindexed =
			List.fold(
				pairs,
				{ out: [], prev_wall: 0.I64, prev_new: 0.I64, started: False },
				|acc, p| {
					dt = p.t - acc.prev_wall
					step = if (!(acc.started)) 0.I64 else if (dt > break_s) dt else 1.I64
					tn = acc.prev_new + step
					{ out: List.append(acc.out, { t: tn, v: p.v }), prev_wall: p.t, prev_new: tn, started: True }
				},
			).out
		match best_index(reindexed, window) {
			Ok(b) => Ok({ mean: b.mean, first_t: time_at(pairs, b.i), last_t: time_at(pairs, b.i + window - 1) })
			Err(e) => Err(e)
		}
	}

	expect {
		# a moving-time series with a small hole after every second sample:
		# wall contiguity finds no 3-second window anywhere, the moving axis
		# finds them all and picks the FASTEST — the values are ordered so the
		# fastest window is not the last one, which is what separates "take
		# the max" from "take whatever came last"
		holey = [{ t: 10.I64, v: 2.0 }, { t: 11.I64, v: 2.0 }, { t: 13.I64, v: 6.0 }, { t: 14.I64, v: 6.0 }, { t: 16.I64, v: 4.0 }, { t: 17.I64, v: 4.0 }]
		wall = best_rolling_mean_1s(holey, 3)
		moving = best_rolling_mean_moving(holey, 3)
		(
			match wall {
				Ok(_) => Bool.False
				Err(_) => Bool.True
			}
		)
			and (
				match moving {
					Ok(m) => (m - 16.0 / 3.0).abs() < 0.001
					Err(_) => Bool.False
				}
			)
	}

	expect {
		# a break LONGER than max_sample_gap_s keeps its wall length on the
		# moving axis too: windows inside either segment succeed, a window
		# that would have to span the rest does not — a pace best must never
		# stitch across a real recovery
		rested = [{ t: 0.I64, v: 5.0 }, { t: 1.I64, v: 5.0 }, { t: 2.I64, v: 5.0 }, { t: 40.I64, v: 5.0 }, { t: 41.I64, v: 5.0 }, { t: 42.I64, v: 5.0 }]
		within = best_rolling_mean_moving(rested, 3)
		spanning = best_rolling_mean_moving(rested, 4)
		(
			match within {
				Ok(m) => (m - 5.0).abs() < 0.001
				Err(_) => Bool.False
			}
		)
			and (
				match spanning {
					Ok(_) => Bool.False
					Err(_) => Bool.True
				}
			)
	}

	# ── a sparse recording ──────────────────────────────────────────────
	# Garmin's Smart recording "records key points where you change
	# direction, pace, or heart rate" where Every Second "records points
	# every second" (Forerunner 230 owner's manual, System Settings, Data
	# Recording Settings), so a Smart recording's samples fall several
	# seconds apart on a steady stretch, and the interval between two of
	# them is a stretch in which nothing changed. A recording's spacing is
	# the median interval between its samples, and the longest gap it
	# bridges is twice that, at least max_fill_gap (the 1 Hz fill bound) and
	# at most max_sample_gap_s (the longest gap stride credits as training
	# time anywhere). Twice the median is a labelled best approximation
	# (ADR 0026): no device documentation states how far apart a Smart
	# recording's samples may fall. A recording whose bound is past the 1 Hz
	# fill bound is sparse; one whose median interval is past
	# max_sample_gap_s is too sparse to read, since every interval is
	# longer than any gap it may bridge.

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

	# the longest gap between two samples a recording bridges, from its
	# samples or from its median spacing
	recording_bound : List(F64) -> I64
	recording_bound = |time| spacing_bound(median_spacing(time))

	spacing_bound : I64 -> I64
	spacing_bound = |spacing| I64.min(max_sample_gap_s, I64.max(max_fill_gap, 2 * spacing))

	# whether a recording bridges more than the 1 Hz fill bound
	sparse_recording : List(F64) -> Bool
	sparse_recording = |time| spacing_bound(median_spacing(time)) > max_fill_gap

	# whether a recording's median interval is longer than any gap it may bridge
	too_sparse : List(F64) -> Bool
	too_sparse = |time| median_spacing(time) > max_sample_gap_s

	# A session's stored pace bests as `activity` shows them: each best's
	# speed in m/s and the moving seconds it covers, both 0 beside no best
	# (a speed is never 0, ADR 0009's impossible zero); the recording's
	# median sample interval, 0 without one; whether its bests are read
	# between samples (`between_samples`: a sparse recording of any sport
	# but a swim, reads_between_samples); and `reason`, "too_sparse" when a
	# recording of any sport but a swim is too sparse for any best, else "".
	PaceBests : { s300 : F64, s600 : F64, s1200 : F64, span300_s : I64, span600_s : I64, span1200_s : I64, spacing_s : I64, between_samples : Bool, reason : Str }

	pace_bests_view : Str, { s300 : F64, s600 : F64, s1200 : F64, span300_s : I64, span600_s : I64, span1200_s : I64, spacing_s : I64 } -> PaceBests
	pace_bests_view = |sport, b| {
		swim = Sports.canonical(sport) == "Swim"
		between_samples : Bool
		between_samples = !swim and spacing_bound(b.spacing_s) > max_fill_gap
		{
			s300: b.s300,
			s600: b.s600,
			s1200: b.s1200,
			span300_s: b.span300_s,
			span600_s: b.span600_s,
			span1200_s: b.span1200_s,
			spacing_s: b.spacing_s,
			between_samples,
			reason: if (!swim and b.spacing_s > max_sample_gap_s) "too_sparse" else "",
		}
	}

	# ── pace bests between samples ──────────────────────────────────────
	# A recording's time and distance are exact at its samples and unknown
	# between them, so the speed over a stretch that starts and ends on a
	# sample is measured, while the speed inside one interval is not. A pace
	# best on a sparse recording is read between samples: the fastest
	# stretch from one sample to the first sample at least `window` moving
	# seconds later, its speed the grade-adjusted distance between the two
	# over those seconds. Its span is the moving seconds it covers, `window`
	# or more and less than `window` plus one interval, and is stated beside
	# it rather than scaled away: the best is the speed held over that span.
	# On a 1 Hz recording the span is the window and the best is the 1 Hz
	# series' (session_pace_best).
	#
	# The intervals are read as the 1 Hz series reads them (pace_speed_1s):
	# a stretch without distance gained up to the still bound is a GPS step
	# not yet taken (collapse_still); an interval longer than the
	# recording's bound is a pause and ends a stretch; an interval without
	# distance gained is a stop, no moving second, and stops in a row longer
	# than `break_s` together end a stretch, as a break longer than
	# `break_s` does on the 1 Hz moving axis (best_window_moving_within).
	# Each moving interval's distance is graded by the interval's own grade
	# (minetti_ratio), the grade the 1 Hz series reads at every second
	# inside it. `first_t` is the first second the best covers and `last_t`
	# the sample it ends on, so the heart rate over the same seconds can be
	# read (effort_seconds).
	SampleBest : { mean : F64, first_t : I64, last_t : I64, span_s : I64 }

	SampleRules : { bound : I64, break_s : I64, still_s : I64 }

	# one moving interval: the samples it lies between, its seconds and its
	# grade-adjusted metres
	Piece : { t0 : I64, t1 : I64, dt : I64, gd : F64 }

	sample_best : { time : List(F64), dist : List(F64), alt : List(F64) }, U64, SampleRules -> Try(SampleBest, [TooShort])
	sample_best = |triple, window, rules| {
		still = collapse_still(triple.time, triple.dist, triple.alt, rules.still_s)
		List.fold(
			sample_runs(still, rules.bound, rules.break_s),
			Err(TooShort),
			|acc, run|
				match (run_best(run, window.to_i64_wrap()), acc) {
					(Ok(b), Ok(a)) => if (b.mean > a.mean) Ok(b) else acc
					(Ok(b), Err(_)) => Ok(b)
					(Err(_), _) => acc
				},
		)
	}

	# a recording's moving intervals, in stretches that no pause and no long
	# stop breaks
	sample_runs : { time : List(F64), dist : List(F64), alt : List(F64) }, I64, I64 -> List(List(Piece))
	sample_runs = |s, bound, break_s| {
		samples = List.map2(List.map2(s.time, s.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), d }), s.alt, |x, a| { t: x.t, d: x.d, a })
		close = |runs, cur| if (List.is_empty(cur)) runs else List.append(runs, cur)
		walked = List.fold(
			samples,
			{ runs: [], cur: [], prev: Err(NoPrev), stopped: 0.I64 },
			|acc, x|
				match acc.prev {
					Err(_) => { ..acc, prev: Ok(x) }
					Ok(p) => {
						dt = x.t - p.t
						dd = x.d - p.d
						if dt <= 0 {
							acc
						} else if dt > bound {
							{ runs: close(acc.runs, acc.cur), cur: [], prev: Ok(x), stopped: 0 }
						} else if dd <= 0.0 {
							stopped = acc.stopped + dt
							if (stopped > break_s) { runs: close(acc.runs, acc.cur), cur: [], prev: Ok(x), stopped } else { ..acc, prev: Ok(x), stopped }
						} else {
							gd = dd * minetti_ratio((x.a - p.a) / dd)
							{ ..acc, cur: List.append(acc.cur, { t0: p.t, t1: x.t, dt, gd }), prev: Ok(x), stopped: 0 }
						}
					}
				},
		)
		close(walked.runs, walked.cur)
	}

	# the fastest stretch of one run of moving intervals covering `window`
	# seconds, from each interval to the first one that completes the window;
	# on a tie the earliest wins
	run_best : List(Piece), I64 -> Try(SampleBest, [TooShort])
	run_best = |run, window| {
		secs_to = List.fold(run, [0.I64], |acc, p| List.append(acc, (List.last(acc) ?? 0) + p.dt))
		metres_to = List.fold(run, [0.0.F64], |acc, p| List.append(acc, (List.last(acc) ?? 0.0) + p.gd))
		n = List.len(run)
		(
			Iter.fold(
				(0.U64..<n).iter(),
				{ j: 0.U64, best: Err(TooShort) },
				|acc, i| {
					j = reach(secs_to, i, U64.max(acc.j, i), window)
					if j >= n {
						{ ..acc, j }
					} else {
						secs = (List.get(secs_to, j + 1) ?? 0) - (List.get(secs_to, i) ?? 0)
						speed = ((List.get(metres_to, j + 1) ?? 0.0) - (List.get(metres_to, i) ?? 0.0)) / secs.to_f64()
						first_t = (List.get(run, i) ?? { t0: 0, t1: 0, dt: 0, gd: 0.0 }).t0 + 1
						last_t = (List.get(run, j) ?? { t0: 0, t1: 0, dt: 0, gd: 0.0 }).t1
						cand = { mean: speed, first_t, last_t, span_s: secs }
						match acc.best {
							Ok(b) => if (speed > b.mean) { j, best: Ok(cand) } else { ..acc, j }
							Err(_) => { j, best: Ok(cand) }
						}
					}
				},
			)
		).best
	}

	# the first interval at or after `j` whose stretch from interval `i`
	# covers `window` seconds, read from the running sum of seconds; the
	# count of intervals when none does
	reach : List(I64), U64, U64, I64 -> U64
	reach = |secs_to, i, j, window|
		if j + 1 >= List.len(secs_to) {
			j
		} else if (List.get(secs_to, j + 1) ?? 0) - (List.get(secs_to, i) ?? 0) >= window {
			j
		} else {
			reach(secs_to, i, j + 1, window)
		}

	# A session's pace best held for `window` seconds, and the span it
	# covers: between samples on a sparse recording (sample_best), else on
	# the 1 Hz speed series, where the span is the window. A swim's series
	# is per length or per lap, read by its own bounds, and never sparse
	# here.
	PaceSource : { speed : List({ t : I64, v : F64 }), triple : { time : List(F64), dist : List(F64), alt : List(F64) }, sparse : Bool, rules : SampleRules }

	session_pace_best : PaceSource, U64 -> Try(SampleBest, [TooShort])
	session_pace_best = |src, window|
		if src.sparse {
			sample_best(src.triple, window, src.rules)
		} else {
			best_window_moving_within(src.speed, window, src.rules.break_s).map_ok(|b| { mean: b.mean, first_t: b.first_t, last_t: b.last_t, span_s: window.to_i64_wrap() })
		}

	# whether a session's pace bests are read between samples: a sparse
	# recording of any sport but a swim
	reads_between_samples : Str, List(F64) -> Bool
	reads_between_samples = |sport, time| Sports.canonical(sport) != "Swim" and sparse_recording(time)

	# The gap a session's held signals, watts and heart rate, bridge from one
	# sample to the next: its recording's bound, the 1 Hz fill bound on a
	# recording sampled every second or few and more on a sparse one. A
	# swim's stream steps by a length and its heart rate is read by the
	# swim's own rules (swim_hard), so a swim keeps the 1 Hz fill bound.
	held_bound : Str, List(F64) -> I64
	held_bound = |sport, time| if (Sports.canonical(sport) == "Swim") max_fill_gap else recording_bound(time)

	# ── splits ──────────────────────────────────────────────────────────
	# The splits computation lives in core.Series — one implementation for
	# both binaries (the window draws the same rows beside a pace trace).
	# These bindings keep the Metrics.* spelling every engine call site and
	# expect uses; the boundary, tail-floor, dropout and gain rules live
	# with the body.
	Split : Series.Split

	splits : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), F64 -> List(Split)
	splits = Series.splits

	expect {
		# 100 m every second: 300 m splits close at t=3,6,9 with no tail -
		# the last boundary lands exactly on the final sample
		dist = Iter.fold((0.U64..<10).iter(), [], |acc, i| List.append(acc, { t: (i).to_i64_wrap(), v: (i).to_f64() * 100.0 }))
		hr = Iter.fold((0.U64..<10).iter(), [], |acc, i| List.append(acc, { t: (i).to_i64_wrap(), v: 150.0 }))
		rows = splits(dist, [], hr, 300.0)
		List.len(rows) == 3
			and (
				match List.first(rows) {
					Ok(r) => r.elapsed_s == 3 and (r.distance_m - 300.0).abs() < 0.001 and r.hr_known and (r.avg_hr - 150.0).abs() < 0.001 and !r.elev_known
					Err(_) => Bool.False
				}
			)
	}

	expect {
		# a stop inside a split belongs to that split: 100 m at t=1, then the
		# stream resumes at t=21 having reached 300 m - the split's 20 wall
		# seconds are its story, not edited out. A meaningful tail emits as a
		# partial row.
		dist = [{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 100.0 }, { t: 21.I64, v: 300.0 }, { t: 22.I64, v: 400.0 }]
		rows = splits(dist, [], [], 300.0)
		List.len(rows) == 2
			and (
				match List.first(rows) {
					Ok(r) => r.elapsed_s == 21 and !r.hr_known
					Err(_) => Bool.False
				}
			)
			and (
				match List.last(rows) {
					Ok(r) => (r.distance_m - 100.0).abs() < 0.5 and r.n == 2
					Err(_) => Bool.False
				}
			)
	}

	expect {
		# climbing 2 m per second for the first 300 m only: the first split
		# carries the gain, the second is flat, and both know the altitude
		# stream exists
		dist = Iter.fold((0.U64..<7).iter(), [], |acc, i| List.append(acc, { t: (i).to_i64_wrap(), v: (i).to_f64() * 100.0 }))
		alt = Iter.fold((0.U64..<7).iter(), [], |acc, i| List.append(acc, { t: (i).to_i64_wrap(), v: if (i <= 3) ((i).to_f64() * 2.0) else 6.0 }))
		rows = splits(dist, alt, [], 300.0)
		List.len(rows) == 2
			and (
				match List.first(rows) {
					Ok(r) => (r.elev_gain_m - 6.0).abs() < 0.001 and r.elev_known
					Err(_) => Bool.False
				}
			)
			and (
				match List.last(rows) {
					Ok(r) => (r.elev_gain_m).abs() < 0.001 and r.elev_known
					Err(_) => Bool.False
				}
			)
	}

	expect splits([], [], [], 1000.0) == []

	expect {
		# a >max_fill_gap dropout jumping 2100 m emits ONE row spanning all
		# seven crossed 300 m lines - no evidence says where inside the
		# dropout each was crossed - and n advances by the splits covered,
		# so the next row is numbered by its true distance position
		dist = [{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 100.0 }, { t: 21.I64, v: 2100.0 }, { t: 22.I64, v: 2200.0 }, { t: 23.I64, v: 2300.0 }, { t: 24.I64, v: 2400.0 }]
		rows = splits(dist, [], [], 300.0)
		List.len(rows) == 2
			and (
				match List.first(rows) {
					Ok(r) => r.n == 1 and (r.distance_m - 2100.0).abs() < 0.001
					Err(_) => Bool.False
				}
			)
			and (
				match List.last(rows) {
					Ok(r) => r.n == 8 and (r.distance_m - 300.0).abs() < 0.001
					Err(_) => Bool.False
				}
			)
	}

	expect {
		# altitude rising across a gap the resampler refused to fill
		# (>max_fill_gap) is a dropout or a paused ascent, not climbing:
		# only the adjacent +10 m step is credited, never the +190 m step
		# across the 20 s hole - a hole short enough that a looser bound
		# like max_sample_gap_s would wrongly book the whole rise
		dist = [{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 100.0 }, { t: 21.I64, v: 2100.0 }]
		alt = [{ t: 0.I64, v: 100.0 }, { t: 1.I64, v: 110.0 }, { t: 21.I64, v: 300.0 }]
		rows = splits(dist, alt, [], 300.0)
		List.len(rows) == 1
			and (
				match List.first(rows) {
					Ok(r) => (r.elev_gain_m - 10.0).abs() < 0.001 and r.elev_known
					Err(_) => Bool.False
				}
			)
	}

	expect {
		# the 2% tail floor, pinned from both sides on a 300 m split
		# (floor 6 m): a 5 m tail is boundary noise and drops, a 7 m tail
		# is a partial split and emits
		base = [{ t: 0.I64, v: 0.0 }, { t: 1.I64, v: 100.0 }, { t: 2.I64, v: 200.0 }, { t: 3.I64, v: 300.0 }]
		noise = splits(List.append(base, { t: 4.I64, v: 305.0 }), [], [], 300.0)
		tail = splits(List.append(base, { t: 4.I64, v: 307.0 }), [], [], 300.0)
		List.len(noise) == 1
			and List.len(tail) == 2
			and (
				match List.last(tail) {
					Ok(r) => (r.distance_m - 7.0).abs() < 0.001
					Err(_) => Bool.False
				}
			)
	}

	# the time of the sample at index i, 0 past the end
	time_at : List({ t : I64, v : F64 }), U64 -> I64
	time_at = |pairs, i| List.get(pairs, i).map_ok(|p| p.t).ok_or(0.I64)

	# does the window starting at i cover `window` consecutive real seconds?
	contiguous = |pairs, i, window| {
		lo = List.get(pairs, i).map_ok(|p| p.t).ok_or(0.I64)
		hi = List.get(pairs, i + window - 1).map_ok(|p| p.t).ok_or(0.I64)
		hi - lo == (window - 1).to_i64_wrap()
	}

	# The longest gap between two samples that still counts as elapsed training time.
	# Anything longer is a pause or a dropout: crediting it to whichever band or zone the
	# NEXT sample lands in would invent intensity that was never ridden. The cost is that a
	# stream genuinely sampled slower than this loses the excess — accepted deliberately,
	# because the alternative manufactures time. Shared by time_in_zones and time_in_bands
	# so the two can never drift apart.
	max_sample_gap_s : I64
	max_sample_gap_s = 30.I64

	# ── time in zones (HR-based, universal across sports) ───────────────
	# dt between consecutive samples, capped at max_sample_gap_s. Attributed to
	# the zone of the current sample.

	zone_of : F64, ZoneBounds -> U8
	zone_of = |hr, zb|
		if hr <= zb.z1_max {
			1
		} else if hr <= zb.z2_max {
			2
		} else if hr <= zb.z3_max {
			3
		} else if hr <= zb.z4_max {
			4
		} else {
			5
		}

	time_in_zones : List({ t : I64, v : F64 }), ZoneBounds -> ZoneSeconds
	time_in_zones = |samples, zb| {
		state = List.fold(
			samples,
			{ z: { z1: 0.I64, z2: 0.I64, z3: 0.I64, z4: 0.I64, z5: 0.I64 }, prev_t: 0.I64, started: False },
			|acc, s|
				if !(acc.started) {
					{ z: acc.z, prev_t: s.t, started: True }
				} else {
					dt = (s.t - acc.prev_t).min(max_sample_gap_s)
					if dt <= 0 {
						{ z: acc.z, prev_t: s.t, started: acc.started }
					} else {
						z = acc.z
						updated =
							match zone_of(s.v, zb) {
								1 => { ..z, z1: z.z1 + dt }
								2 => { ..z, z2: z.z2 + dt }
								3 => { ..z, z3: z.z3 + dt }
								4 => { ..z, z4: z.z4 + dt }
								_ => { ..z, z5: z.z5 + dt }
							}
						{ z: updated, prev_t: s.t, started: acc.started }
					}
				},
		)
		state.z
	}

	# Intensity split from POWER, for a sport with a known threshold (FTP). Mirrors the
	# HR easy/moderate/hard split, but off power zones: easy < 76% FTP (Z1-2), moderate
	# 76-90% (Z3), hard >= 91% FTP (Z4+). For a power-equipped ride this is the truer
	# "how hard was it" — an athlete's threshold HR can sit right on a zone boundary, so
	# a genuine threshold effort reads as moderate by HR while the power says threshold.
	# Same max_sample_gap_s cap as the HR walk.
	PowerIntensity : { easy_s : I64, moderate_s : I64, hard_s : I64 }

	# Which intensity band a power sample belongs to.
	#
	# Coasting is NOT easy riding. Freewheeling down a descent reads as zero watts, and
	# folding that into "easy" inflates the easy share — a descent-heavy ride would look
	# far more polarized than it is, which is exactly the number a coach reads to
	# decide the next week. Zero power is time not pedalling, so it is excluded from the
	# split: the three buckets sum to PEDALLING time, not moving time.
	power_band : F64, F64, F64 -> [Coasting, Easy, Moderate, Hard]
	power_band = |watts, mod_lo, hard_lo|
		if (watts <= 0.0) Coasting else if (watts < mod_lo) Easy else if (watts < hard_lo) Moderate else Hard

	# Sum REAL elapsed seconds into three intensity bands, given a per-sample classifier.
	#
	# ONE implementation for power and pace. Separate ones disagree about what a
	# "second" means: the power path sums actual `dt` between samples, while the pace
	# path counts one second per surviving sample — and `grade_adjusted_speeds` drops
	# every stopped or gap interval, so its totals run below moving time by an
	# unknown amount. Weekly
	# polarization sums pi_* across sports, so a ride and a run would be added on
	# different units.
	#
	# dt is capped at max_sample_gap_s, for the reason given where that constant is
	# defined.
	time_in_bands : List({ t : I64, v : F64 }), (F64 -> [Skip, Easy, Moderate, Hard]) -> PowerIntensity
	time_in_bands = |samples, classify| {
		state = List.fold(
			samples,
			{ i: { easy_s: 0.I64, moderate_s: 0.I64, hard_s: 0.I64 }, prev_t: 0.I64, started: False },
			# the first sample only anchors prev_t — there is no interval before it, and
			# computing dt against the 0 sentinel would be arithmetic on a non-time
			|acc, s| if !(acc.started) {
				{ i: acc.i, prev_t: s.t, started: True }
			} else band_step(acc, s, classify),
		)
		state.i
	}

	# one interval: credit its capped duration to whichever band the sample lands in
	band_step = |acc, s, classify| {
		dt = (s.t - acc.prev_t).min(max_sample_gap_s)
		i = acc.i
		updated =
			if dt <= 0 {
				i # duplicate or backwards timestamp — no interval to credit
			} else {
				match classify(s.v) {
					Skip => i
					Easy => { ..i, easy_s: i.easy_s + dt }
					Moderate => { ..i, moderate_s: i.moderate_s + dt }
					Hard => { ..i, hard_s: i.hard_s + dt }
				}
			}
		{ i: updated, prev_t: s.t, started: acc.started }
	}

	time_in_power_intensity : List({ t : I64, v : F64 }), F64 -> PowerIntensity
	time_in_power_intensity = |samples, ftp|
		if ftp <= 0.0 {
			{ easy_s: 0, moderate_s: 0, hard_s: 0 }
		} else {
			mod_lo = ftp * 0.76
			hard_lo = ftp * 0.91
			time_in_bands(
				samples,
				|w|
					match power_band(w, mod_lo, hard_lo) {
						Coasting => Skip
						Easy => Easy
						Moderate => Moderate
						Hard => Hard
					},
			)
		}

	# Pace twin of time_in_power_intensity, on the grade-adjusted speed stream. Takes
	# the (second, speed) PAIRS — not bare speeds — so it sums the same real elapsed
	# time the power path does, never one second per sample. Bands mirror the power
	# split: easy < 0.76 x threshold, moderate below 0.91, hard at or above. No Skip band —
	# grade_adjusted_speeds emits samples only where the athlete moved, so there is no
	# coasting equivalent; gaps still contribute at most max_sample_gap_s.
	time_in_pace_intensity : List({ t : I64, v : F64 }), F64 -> PowerIntensity
	time_in_pace_intensity = |speed_pairs, threshold|
		if threshold <= 0.0 {
			{ easy_s: 0, moderate_s: 0, hard_s: 0 }
		} else {
			time_in_bands(
				speed_pairs,
				|v|
					match pace_band(v, threshold) {
						Easy => Easy
						Moderate => Moderate
						Hard => Hard
					},
			)
		}

	# the band one speed falls in against a threshold speed
	pace_band : F64, F64 -> [Easy, Moderate, Hard]
	pace_band = |v, threshold| if (v < threshold * 0.76) Easy else if (v < threshold * 0.91) Moderate else Hard

	# The pace split of a swim read from its laps: each interval lap's elapsed
	# seconds in the band of its own speed, and nothing for a rest, so only
	# swimming time is split.
	lap_pace_intensity : List(Laps.Lap), F64 -> PowerIntensity
	lap_pace_intensity = |laps, threshold|
		List.fold(
			laps,
			{ easy_s: 0, moderate_s: 0, hard_s: 0 },
			|i, l|
				if threshold <= 0.0 or Laps.is_rest(l) or l.elapsed_s <= 0 {
					i
				} else {
					match pace_band(l.distance_m / I64.to_f64(l.elapsed_s), threshold) {
						Easy => { ..i, easy_s: i.easy_s + l.elapsed_s }
						Moderate => { ..i, moderate_s: i.moderate_s + l.elapsed_s }
						Hard => { ..i, hard_s: i.hard_s + l.elapsed_s }
					}
				},
		)

	# a 100 m interval at threshold, a rest and an easy 100 m split as 80 s
	# hard and 140 s easy, the rest in neither
	expect {
		laps = [
			{ start_s: 0, elapsed_s: 80, distance_m: 100.0, start_index: 0, end_index: 4 },
			{ start_s: 80, elapsed_s: 30, distance_m: 0.0, start_index: 4, end_index: 5 },
			{ start_s: 110, elapsed_s: 140, distance_m: 100.0, start_index: 5, end_index: 9 },
		]
		lap_pace_intensity(laps, 1.25) == { easy_s: 140, moderate_s: 0, hard_s: 80 } and lap_pace_intensity(laps, 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }
	}

	# The config key holding a sport's HR zone ceiling, per zone n (1..4). Per-sport
	# `hr_z<n>_max_<sport>` (hr_z2_max_soccer, …), resolved with the global
	# `hr_z<n>_max` as fallback: HR zones CAN differ by sport (a rowing Z2 ceiling
	# need not equal a running one), but most athletes share one set, so the global
	# covers the common case and a sport-specific key overrides only where it exists.
	# Built from the sport name, so no hardcoded list of sports can fall out of date.
	hr_zone_key : U64, Str -> Str
	hr_zone_key = |n, sport|
		"hr_z${U64.to_str(n)}_max_${Str.with_ascii_lowercased(sport)}"

	hr_zone_key_global : U64 -> Str
	hr_zone_key_global = |n|
		"hr_z${U64.to_str(n)}_max"

	# the per-sport zone keys a sport has not set, among the config keys present;
	# each missing one falls back to the global ceiling
	missing_zone_keys : List(Str), Str -> List(Str)
	missing_zone_keys = |keys_set, sport|
		List.keep_if(List.map([1, 2, 3, 4], |n| hr_zone_key(n, sport)), |k| !(List.contains(keys_set, k)))

	# The days doctor looks back over for sessions judged on the global zones.
	global_zone_window_days : I64
	global_zone_window_days = 90

	GlobalZoneFamily : { family : Str, sports : List(Str), sessions : I64, refused : I64, keys : List(Str) }

	# The endurance families whose heart rate is judged on one shared set of
	# global zones, from the config keys present and the window's sessions with
	# a usable heart rate (`refused`: the evidence rule took the session's
	# threshold away). A sport type reads its own zones only through all four
	# of its `hr_z<n>_max_<sport>` keys, so a session is on the global set when
	# any of them is missing, and `keys` names those missing keys for each
	# sport type the family's counted sessions used. A sport's heart rate sits
	# at its own height for the same effort (a rower's and a swimmer's peak
	# below a runner's), so one set of ceilings fits at most one of the
	# families reading it: with two or more on it, each is named; a set only
	# one family reads is that family's own, and nothing is named.
	# Strength-like sports rank the athlete's rating above heart rate
	# (Sports.class) and are left out. Most refused first, then most sessions.
	global_zone_families : List(Str), List({ sport : Str, refused : Bool }) -> List(GlobalZoneFamily)
	global_zone_families = |keys_set, sessions| {
		on_global = List.keep_if(
			sessions,
			|s| !(Str.is_empty(s.sport)) and Sports.class(s.sport) == Endurance and !(List.is_empty(missing_zone_keys(keys_set, s.sport))),
		)
		fams = distinct_strs(List.map(on_global, |s| Sports.canonical(s.sport)))
		if List.len(fams) < 2 {
			[]
		} else {
			rows = List.map(
				fams,
				|fam| {
					mine = List.keep_if(on_global, |s| Sports.canonical(s.sport) == fam)
					sports = distinct_strs(List.map(mine, |s| s.sport))
					{
						family: fam,
						sports,
						sessions: List.len(mine).to_i64_wrap(),
						refused: List.len(List.keep_if(mine, |s| s.refused)).to_i64_wrap(),
						keys: List.join(List.map(sports, |sp| missing_zone_keys(keys_set, sp))),
					}
				},
			)
			List.sort_with(
				rows,
				|a, b|
					if (a.refused > b.refused) Before
					else if (a.refused < b.refused) After
					else if (a.sessions > b.sessions) Before
					else if (a.sessions < b.sessions) After
					else Same,
			)
		}
	}

	# the strings of a list, each once, in the order they first appear
	distinct_strs : List(Str) -> List(Str)
	distinct_strs = |xs| List.fold(xs, [], |acc, x| if (List.contains(acc, x)) acc else List.append(acc, x))

	# The config key name for a sport's threshold PACE, as a SPEED in m/s (the pace
	# engine works in speeds): per-sport `threshold_pace_<sport>` (threshold_pace_run,
	# ...), built from the sport name, no hardcoded list. No such config key is read:
	# the threshold is derived from a stored best-sustained-pace column
	# (Analyze.period_threshold_sql stores threshold_pace_used) — see the known_key
	# note in Config.roc. Only its expects call this helper.
	threshold_pace_key : Str -> Str
	threshold_pace_key = |sport|
		"threshold_pace_${Str.with_ascii_lowercased(sport)}"

	# The config key selecting a sport's intensity MODEL (power | pace | css | hr | rpe),
	# `model_<sport>`. Orthogonal to Sports.class (which sets fallback priority) — this picks
	# which ladder rung a sport routes to. Absent -> the safe default (power if watts, else HR).
	model_key : Str -> Str
	model_key = |sport|
		"model_${Str.with_ascii_lowercased(sport)}"

	# ── training stress ─────────────────────────────────────────────────

	tss_from_power : { np : F64, ftp : F64, dur_s : F64 } -> F64
	tss_from_power = |{ np, ftp, dur_s }|
		if ftp <= 0 {
			0
		} else {
			intensity = np / ftp
			(dur_s * np * intensity) / (ftp * 3600.0) * 100.0
		}

	# hrTSS heuristic: TSS per hour spent in each HR zone.
	# Standard coaching approximations (documented, deliberately simple).
	hr_tss_per_hour : { z1 : F64, z2 : F64, z3 : F64, z4 : F64, z5 : F64 }
	hr_tss_per_hour = { z1: 30.0, z2: 55.0, z3: 70.0, z4: 80.0, z5: 100.0 }

	hr_tss : ZoneSeconds -> F64
	hr_tss = |zs| {
		f = hr_tss_per_hour
		(zs.z1.to_f64() * f.z1 + zs.z2.to_f64() * f.z2 + zs.z3.to_f64() * f.z3 + zs.z4.to_f64() * f.z4 + zs.z5.to_f64() * f.z5) / 3600.0
	}
	# ── ramp rate: weekly CTL delta, as a number ─────────────────────────
	#
	# CTL on the most recent day at or before `target`. Missing is NOT zero: a series that
	# does not reach back that far has no answer, and treating absence as a CTL of 0 would
	# report the whole of today's fitness as this week's gain — a spectacular fake ramp on
	# exactly the short histories that can least afford one.
	ctl_as_of : List({ day : I64, ctl : F64 }), I64 -> [Found(F64), Missing]
	ctl_as_of = |series, target| {
		# ONE pass, carrying the best candidate rather than re-scanning the list per
		# element — a per-element scan would make this quadratic. The caller may pass any
		# order, so the walk cannot assume sortedness. DISTINCT tags for the accumulator: it
		# carries a whole {day, ctl} row while the return carries a bare ctl, and reusing
		# Found for both reads like a type error even though the compiler accepts it.
		best = List.fold(
			series,
			NoCandidate,
			|acc, e|
				if e.day > target {
					acc
				} else {
					match acc {
						NoCandidate => Candidate(e)
						Candidate(b) => if (e.day > b.day) Candidate(e) else acc
					}
				},
		)
		match best {
			NoCandidate => Missing
			Candidate(b) => Found(b.ctl)
		}
	}

	# ramp_7d is the standard weekly delta. ramp_28d_avg is the mean of the last four
	# weekly deltas, which telescopes to (now - 28d ago) / 4 — the intermediate weeks
	# cancel. The PAIR is what carries information: four steady weeks put the two numbers
	# together, while one spike week pushes ramp_7d far above the average. Neither number
	# alone distinguishes those shapes, and neither carries a verdict — bands are the
	# coach's business.
	ramp_rates : List({ day : I64, ctl : F64 }), I64 -> { ramp_7d : F64, ramp_28d_avg : F64 }
	ramp_rates = |series, today|
		match ctl_as_of(series, today) {
			Missing => { ramp_7d: 0.0, ramp_28d_avg: 0.0 }
			Found(now) => {
				r7 =
					match ctl_as_of(series, today - 7) {
						Found(then) => now - then
						Missing => 0.0
					}
				r28 =
					match ctl_as_of(series, today - 28) {
						Found(then) => (now - then) / 4.0
						Missing => 0.0
					}
				{ ramp_7d: r7, ramp_28d_avg: r28 }
			}
		}

	# ── form trend: the weekly TSB delta ─────────────────────────────────
	#
	# A band label has no memory. TSB can spend a month inside one band while moving
	# several points, and the verdict line reads identically throughout — and a conclusion
	# that never changes is indistinguishable from no conclusion. The band is right; it
	# just cannot say whether you are digging deeper or climbing out. This is that.
	#
	# Same lookback as ramp_rates, over tsb instead of ctl.
	tsb_as_of : List({ day : I64, tsb : F64 }), I64 -> [Found(F64), Missing]
	tsb_as_of = |series, target|
		# delegate rather than re-implement: ctl_as_of already carries the one-pass
		# "latest day at or before target" logic, including the quadratic trap it was
		# written to avoid. Two copies of that walk would drift.
		ctl_as_of(List.map(series, |e| { day: e.day, ctl: e.tsb }), target)

	# Known vs Unknown, NOT a bare 0.0. Both "form is exactly where it was" and "there is
	# no history to compare against" would collapse to zero, and the renderer must not
	# tell the reader form is level when it simply does not know. The JSON layer flattens
	# Unknown to 0.0, which is the house meaning of a numeric 0.
	form_delta_7d : List({ day : I64, tsb : F64 }), I64 -> [Known(F64), Unknown]
	form_delta_7d = |series, today|
		match (tsb_as_of(series, today), tsb_as_of(series, today - 7)) {
			(Found(now), Found(before)) => Known(now - before)
			_ => Unknown
		}

	# How many of the most recent ENDURANCE sessions in a row recorded no usable HR.
	# `rows` must be newest-first; the walk stops at the first session that did record it.
	#
	# Strength-like sports are FILTERED OUT rather than treated as breaks in the streak.
	# They routinely run without a strap, so counting them would inflate the number, and
	# letting them stop the walk would hide the thing worth seeing: two strapless rides in
	# a row stay a streak of two with a lifting session between them. This reports a
	# count and nothing else — what it means is the coach's call.
	hr_missing_streak : List({ sport : Str, has_hr : Bool }) -> U64
	hr_missing_streak = |rows|
		List.fold(
			List.keep_if(rows, |r| Sports.class(r.sport) == Endurance),
			{ n: 0, stopped: False },
			|acc, r|
				if acc.stopped {
					acc
				} else if r.has_hr {
					{ n: acc.n, stopped: True }
				} else {
					{ n: acc.n + 1, stopped: False }
				},
		).n

	# ── session-RPE load (Foster) ───────────────────────────────────────
	# hours × RPE × 10, so one hour at RPE 10 = 100 — TSS-commensurate BY
	# CONSTRUCTION. Raw Foster units (minutes × RPE) would be ~6x too large and
	# corrupt CTL/ATL.
	srpe_load : { rpe : F64, moving_time : I64 } -> F64
	srpe_load = |{ rpe, moving_time }|
		(moving_time.to_f64() / 3600.0) * rpe * 10.0

	# ── the TSS ladder ──────────────────────────────────────────────────
	# Best-available-data fallback chain, one decision in one testable place:
	#   stream NP -> Strava weighted watts -> avg watts -> pace (rTSS, or an erg's
	#   Concept2 watts) -> zone-based hrTSS -> avg-HR classified into one zone ->
	#   session-RPE -> relative_effort -> 0 (no data). For strength-class sports the
	#   athlete's session-RPE outranks HR — it moves above BOTH HR rungs, which are
	#   one slot here (hr_zones falls back to hr_avg internally), with
	#   relative_effort last in either class. HR-based load systematically
	#   underestimates lifting: the aerobic model doesn't see bar weight.
	#   `Sports.class` decides which order applies, `Sports.speed_scores` whether
	#   the pace rung is on it at all (only running, rowing and swimming have one),
	#   and `Sports.erg_paced` whether that rung reads an erg's watts.
	# Returns the tss and the power figure used (Err NoPower if HR/RE path).
	# The highest session-wide intensity factor a real athlete can produce. FTP and
	# threshold pace are 20-minute-best-derived, hour-scale limits, so a WHOLE session
	# normalized to 1.5x threshold is not a performance — it is the tell of a broken
	# denominator: a threshold derived from a window whose only best was a stroll
	# logged as a run. Genuine all-out short sessions top out near 1.3, and a broken
	# denominator produces 4 to 7. Beyond the bound, the
	# power/pace rung refuses and the ladder falls to HR/RPE/RE — a humbler rung
	# over an invented number, the same rule ADR 0009 applies to absent data.
	max_plausible_if : F64
	max_plausible_if = 1.5

	tss_ladder :
		{
			np_stream : Try(F64, [TooShort]),
			weighted_watts : Try(F64, [Missing]),
			avg_watts : Try(F64, [Missing]),
			avg_hr : Try(F64, [Missing]),
			relative_effort : Try(F64, [Missing]),
			rpe : Try(F64, [Missing]),
			sport_type : Str,
			zones : ZoneSeconds,
			zb : ZoneBounds,
			ftp : F64,
			# pace rung (m/s SPEEDS, not s/km): the normalized graded pace speed (Missing
			# when there is no distance stream, or when the series is shorter than the
			# np_window — analyze falls back to a flat time+dist triple when altitude is
			# absent; only a sport Sports.speed_scores names scores by it) and the
			# sport's threshold speed (0 when none). See pace_tss / normalized_graded_pace.
			ngp : Try(F64, [Missing]),
			threshold_speed : F64,
			# an erg's pace rung (Sports.erg_paced): the normalized power of the
			# Concept2 watts its 1 Hz speed series restates (erg_watts_pairs),
			# Missing for any other sport or a series shorter than np_window
			erg_np : Try(F64, [Missing]),
			dur_s : F64,
			moving_time : I64,
			# False = Strava marked these watts ESTIMATED (no power meter). An estimate is
			# a guess dressed as a measurement — it must not outrank the honest fallback
			# rungs (pace/HR/RPE/RE), so all three power candidates are skipped.
			device_watts : Bool,
		}
		# np_source names the power rung `np` came from ("" when there is none),
		# whichever rung scored the load: a session without a usable threshold
		# still carries a measured normalized power.
		# power_if is the intensity the POWER rung actually scored with — absent
		# whenever any other rung won, so a ratio the plausibility bound refused
		# can never be published as a stored measurement beside an honest tss.
		# hr_load is the heart-rate rung's load whichever rung scored the
		# session, absent without usable heart rate: a rated lift still carries
		# the load its heart rate reads, which the calibration compares.
		-> { tss : F64, np : Try(F64, [NoPower]), np_source : Str, model : Str, power_if : Try(F64, [NoPowerIf]), hr_load : Try(F64, [NoHr]) }
	tss_ladder = |input| {
		power_rung =
			if (!input.device_watts)
				Err(NoPower)
			else
				match input.np_stream {
					Ok(np) => Ok({ w: np, m: "power_stream" })
					Err(_) =>
						match input.weighted_watts {
							Ok(w) => Ok({ w, m: "weighted_watts" })
							Err(_) =>
								match input.avg_watts {
									Ok(w) => Ok({ w, m: "avg_watts" })
									Err(_) => Err(NoPower)
								}
						}
				}

		zone_total = input.zones.z1 + input.zones.z2 + input.zones.z3 + input.zones.z4 + input.zones.z5
		# measured HR load, when there is any usable HR at all
		hr_scored =
			if zone_total > 0 {
				Ok({ t: hr_tss(input.zones), m: hr_rung_model(zone_total) })
			} else {
				# `valid_hr`, because load is the consumer that propagates furthest — into CTL,
				# ATL and every form verdict downstream. An out-of-band average would otherwise
				# score here as if it were a heart rate (250 bpm scoring far above a real 139).
				#
				# Reachable in normal operation, not only via import: a freshly listed activity
				# whose stream has not drained yet (rate limit / daily cap — doctor's undrained
				# line) has no zone seconds, so analyze takes this rung; it self-heals on the next
				# drain. `top hr` still bounds the STORED column.
				#
				# Refused means `NoHr`, not zero and not unknown: the ladder falls to its next rung
				# exactly as for a session that never carried HR, so the outcome is visible in
				# `load_model` rather than a silent number.
				match input.avg_hr {
					Ok(hr) if valid_hr(hr) => Ok({ t: hr_tss(all_seconds_in_zone(input.moving_time, zone_of(hr, input.zb))), m: hr_rung_model(zone_total) })
					_ => Err(NoHr)
				}
			}
		rpe_scored =
			match input.rpe {
				Ok(r) => Ok({ t: srpe_load({ rpe: r, moving_time: input.moving_time }), m: "session_rpe" })
				Err(_) => Err(NoRpe)
			}
		re_scored =
			match input.relative_effort {
				Ok(re) => Ok({ t: re, m: "relative_effort" })
				Err(_) => Err(NoRe)
			}

		# endurance: measured beats reported (power > HR > RPE > RE).
		# strength-like: the athlete's rating beats HR (power still wins if present —
		# a strength session with real watts is measured too).
		ordered =
			match Sports.class(input.sport_type) {
				Endurance => [hr_scored, rpe_scored, re_scored]
				StrengthLike => [rpe_scored, hr_scored, re_scored]
			}
		# the HR/RPE/RE fallback ladder, used when there is no power OR no usable FTP
		fallback =
			List.fold_until(
				ordered,
				{ t: 0.0, m: "none" },
				|acc, candidate|
					match candidate {
						Ok(pair) => Break(pair)
						Err(_) => Continue(acc)
					},
			)
		# pace rung, slotting in as power -> PACE -> HR -> RPE -> RE. Scores when the
		# sport's speed may stand for its effort (Sports.speed_scores), a normalized
		# graded pace SPEED was computed (graded when altitude exists, flat otherwise),
		# a threshold speed exists, AND the implied intensity is one a human can
		# produce (max_plausible_if); otherwise falls through to HR/RPE/RE.
		# The gate keeps every sport but running, rowing and swimming off speed. A
		# strength-like session with a distance would score as a run: a generic
		# Workout whose watch kept recording covers kilometres at a walk, its
		# per-sport threshold pace derives from that same session, and the ratio
		# scores hours of walking at threshold intensity. A ride's speed follows
		# wind, grade, drafting and surface, a walk's or a hike's the ground, a ski
		# day's gravity and lifts, so each goes from power straight to HR.
		# rTSS/sTSS is IF^exp * hours * 100 with IF = ngp_speed / threshold_speed; the
		# exponent is per-sport (running 2, swimming 3 — see Sports.pace_tss_exponent).
		# An erg's pace (Sports.erg_paced) is its flywheel's power restated, so it
		# scores by the power formula instead: the normalized power of its Concept2
		# watts against the erg's one threshold, its FTP, under its own load model
		# (erg_load_model), with the power rung's plausibility bound.
		pace_or_fallback =
			if Sports.erg_paced(input.sport_type) {
				match input.erg_np {
					Ok(w) =>
						if (input.ftp > 0.0 and w / input.ftp <= max_plausible_if)
							{ t: tss_from_power({ np: w, ftp: input.ftp, dur_s: input.dur_s }), m: erg_load_model }
						else
							fallback
					Err(_) => fallback
				}
			} else {
				match input.ngp {
					Ok(ngp_speed) if Sports.speed_scores(input.sport_type) =>
						if (input.threshold_speed > 0.0 and ngp_speed / input.threshold_speed <= max_plausible_if)
							{ t: pace_tss({ ngp_speed, threshold_speed: input.threshold_speed, dur_s: input.dur_s, exponent: Sports.pace_tss_exponent(input.sport_type) }), m: "rtss" }
						else
							fallback
					_ => fallback
				}
			}
		scored =
			match power_rung {
				# power scores ONLY with a usable FTP and a plausible intensity. Without an
				# FTP (no stream to derive it — CSV imports, pre-backfill syncs), power would
				# compute TSS 0 and, by winning the ladder, BLOCK the rest — silently scoring
				# a real ride 0. An IMPLAUSIBLE intensity (np/ftp beyond max_plausible_if) is
				# the mirror failure: the FTP itself is broken, and power would win the
				# ladder with an invented number. Both fall through to pace / HR / RPE / RE.
				Ok(p) =>
					if (input.ftp > 0.0 and p.w / input.ftp <= max_plausible_if)
						{ t: tss_from_power({ np: p.w, ftp: input.ftp, dur_s: input.dur_s }), m: p.m, pif: Ok(p.w / input.ftp) }
					else
						{ t: pace_or_fallback.t, m: pace_or_fallback.m, pif: Err(NoPowerIf) }
				Err(_) => { t: pace_or_fallback.t, m: pace_or_fallback.m, pif: Err(NoPowerIf) }
			}
		{
			tss: scored.t,
			np: Try.map_ok(power_rung, |p| p.w),
			np_source: match power_rung {
				Ok(p) => p.m
				Err(_) => ""
			},
			model: scored.m,
			power_if: scored.pif,
			hr_load: match hr_scored {
				Ok(h) => Ok(h.t)
				Err(_) => Err(NoHr)
			},
		}
	}

	# The heart-rate rung's name for a session with `zone_seconds` of heart
	# rate attributed to zones: time in zones when there is any, else its
	# average heart rate placed in one zone.
	hr_rung_model : I64 -> Str
	hr_rung_model = |zone_seconds| if (zone_seconds > 0) "hr_zones" else "hr_avg"

	all_seconds_in_zone : I64, U8 -> ZoneSeconds
	all_seconds_in_zone = |secs, zone| {
		zero = { z1: 0.I64, z2: 0.I64, z3: 0.I64, z4: 0.I64, z5: 0.I64 }
		match zone {
			1 => { ..zero, z1: secs }
			2 => { ..zero, z2: secs }
			3 => { ..zero, z3: secs }
			4 => { ..zero, z4: secs }
			_ => { ..zero, z5: secs }
		}
	}

	# ── daily load recurrence (CTL/ATL EWMA) ────────────────────────────
	# The recurrence and its two factors live in core.Load, which the window
	# also reads; these are the engine's spellings of them. The expects that
	# pin the factors against `exp_neg` and the 42-day convergence stay here,
	# beside the exponential they compute.
	ctl_alpha : F64
	ctl_alpha = Load.ctl_alpha
	atl_alpha : F64
	atl_alpha = Load.atl_alpha

	## deterministic TSS of a structured target's WORK (ADR 0014 targets as the input):
	## (watts/ftp)² × hours × 100 — the same arithmetic analyze runs on real
	## watts, over the work the target names. It understates the session (warmup and
	## recoveries carry load the target does not describe); the projection publishes
	## how many sessions contributed so that understatement is data, not surprise.
	tss_from_target : { reps : I64, dur_s : I64, watts : F64, ftp : F64 } -> F64
	tss_from_target = |{ reps, dur_s, watts, ftp }|
		if (ftp <= 0.0) 0.0
		else {
			hours = ((reps * dur_s)).to_f64() / 3600.0
			intensity = watts / ftp
			intensity * intensity * hours * 100.0
		}

	## What a planned target is expected to load, on the same ladder analyze scores
	## a finished session by, rung chosen by the target's own signal:
	##   power  TSS against the ride FTP (tss_from_target)
	##   pace   the pace rung's load against the 60-day threshold speed of the
	##          sport FAMILY the pace unit names, the one whose threshold is
	##          nearest the target pace (steady_pace_load: rTSS at the family's
	##          exponent, or for a /500m split the Concept2 watts of both). A
	##          planned session names no sport, so the threshold is pooled over
	##          the family; analyze prices the finished session against its own
	##          sport type, so a treadmill, trail or virtual session can score
	##          differently from its projection. An intensity beyond
	##          max_plausible_if (pace_intensity) is refused, as analyze refuses it.
	##   hr     hrTSS at the rate of the zone the band's midpoint falls in, under the
	##          athlete's global zones (the sport is not known until the day)
	##   zone   hrTSS at that zone's rate; the zone number needs no bounds
	##   rpe    session-RPE load, hours × RPE × 10
	## A target the inputs cannot price is Unprojected with the reason, never a
	## silent zero: the projection says how much of the plan it could not see.
	ProjectionInputs : { ftp : F64, zones : [NoZones, Zones(ZoneBounds)], pace_thresholds : List({ family : Str, speed : F64 }) }

	projected_load : Target, ProjectionInputs -> [Load(F64), Unprojected(Str)]
	projected_load = |t, inp| {
		hours = ((t.reps * t.dur_s)).to_f64() / 3600.0
		if t.kind == "power" {
			if (inp.ftp > 0.0) Load(tss_from_target({ reps: t.reps, dur_s: t.dur_s, watts: t.watts, ftp: inp.ftp })) else Unprojected("no_ftp")
		} else if t.kind == "zone" {
			Load(hours * hr_zone_rate(t.zone))
		} else if t.kind == "hr" {
			match inp.zones {
				Zones(zb) => {
					mid = ((t.hr_lo + t.hr_hi)).to_f64() / 2.0
					Load(hours * hr_zone_rate((zone_of(mid, zb)).to_i64()))
				}
				NoZones => Unprojected("no_hr_zones")
			}
		} else if t.kind == "rpe" {
			Load(srpe_load({ rpe: (t.rpe).to_f64(), moving_time: t.reps * t.dur_s }))
		} else if t.kind == "pace" {
			fams = Sports.pace_unit_families(t.pace_unit)
			speed = if (t.pace_s > 0.0) pace_unit_m(t.pace_unit) / t.pace_s else 0.0
			thr = family_threshold(fams, inp.pace_thresholds, speed)
			match thr {
				Ok(p) if speed > 0.0 => {
					dur_s = if (t.dist_m > 0.0) (t.reps).to_f64() * t.dist_m / speed else ((t.reps * t.dur_s)).to_f64()
					Load(steady_pace_load(p.family, speed, p.speed, dur_s))
				}
				_ => Unprojected("no_threshold_pace")
			}
		} else {
			Unprojected("no_target")
		}
	}

	# The threshold a pace target is priced against. A pace unit names its
	# families in Sports order (/km and /mi read run, then walk), and the first
	# family with a threshold that puts the target inside the plausible band
	# prices it: a speed at least min_family_if of the threshold speed, and an
	# intensity (pace_intensity, the ratio of Concept2 watts for a /500m split)
	# at most max_plausible_if. An easy run pace prices against run; a pace too
	# slow to be a run at that threshold (below min_family_if) falls to walk; a
	# pace beyond max_plausible_if of every threshold is not projected.
	family_threshold : List(Str), List({ family : Str, speed : F64 }), F64 -> Try({ family : Str, speed : F64 }, [NoFamily])
	family_threshold = |fams, cands, speed|
		match fams {
			[] => Err(NoFamily)
			[fam, .. as rest] =>
				match List.first(List.keep_if(cands, |c| c.family == fam and c.speed > 0.0)) {
					Ok(c) if speed / c.speed >= min_family_if and pace_intensity(fam, speed, c.speed) <= max_plausible_if => Ok(c)
					_ => family_threshold(rest, cands, speed)
				}
		}

	# a Mon-Sun week (epoch days) is still running from its Monday through its
	# Sunday, Sunday included
	week_in_progress : I64, I64, I64 -> Bool
	week_in_progress = |today, mon, sun| today >= mon and today <= sun

	# the lowest intensity a target pace can carry and still belong to a family:
	# a run at under 45% of its threshold speed is a walk
	min_family_if : F64
	min_family_if = 0.45

	# the hrTSS-per-hour rate of HR zone n, 1-5; the top rate above zone 5
	hr_zone_rate : I64 -> F64
	hr_zone_rate = |n| {
		f = hr_tss_per_hour
		if (n <= 1) f.z1 else if (n == 2) f.z2 else if (n == 3) f.z3 else if (n == 4) f.z4 else f.z5
	}

	## the hypothetical-plan literal (ADR 0010): comma-separated
	## `<YYYY-MM-DD>=<target>` pairs, the target in any kind parse_any_target
	## reads. Caller input, echoed back verbatim, NEVER stored — the recorded plan
	## stays the single source of adherence truth. Errors name the half that failed
	## so the caller's refusal carries the same codes the stored surfaces use
	## (bad_date / bad_target).
	parse_plan_literal : Str -> Try(List({ date : Str, days : I64, target : Target }), [PairDate(Str), PairTarget(Str)])
	parse_plan_literal = |lit|
		List.map_try(
			Str.split_on(lit, ","),
			|pair|
				match Str.split_first(pair, "=") {
					Err(_) => Err(PairDate(pair))
					Ok({ before: date, after: tgt }) =>
						if !(is_canonical_date(date)) {
							Err(PairDate(date))
						} else {
							match (date_str_to_days(date), parse_any_target(tgt)) {
								(Ok(days), Ok(t)) => Ok({ date, days, target: t })
								(Err(_), _) => Err(PairDate(date))
								(_, Err(_)) => Err(PairTarget(tgt))
							}
						}
				},
		)

	## the projection walk (ADR 0010): the state Load.days_from reaches on the
	## horizon, walking from a measured baseline over (day, tss) contributions,
	## and the baseline itself when the horizon does not lie past it.
	project_walk : { ctl : F64, atl : F64 }, I64, I64, List({ d : I64, tss : F64 }) -> { ctl : F64, atl : F64, tsb : F64 }
	project_walk = |base, base_days, horizon_days, loads| walk_end(base, Load.days_from(base, base_days, horizon_days, loads))

	walk_end : { ctl : F64, atl : F64 }, List(Load.Day) -> { ctl : F64, atl : F64, tsb : F64 }
	walk_end = |base, days|
		match List.last(days) {
			Ok(x) => { ctl: x.ctl, atl: x.atl, tsb: x.tsb }
			Err(_) => { ctl: base.ctl, atl: base.atl, tsb: base.ctl - base.atl }
		}

	## price each session in a window by its target: the (day, load) pairs,
	## and the sessions whose target could not price them, with the reason
	## (ADR 0009: unpriced is stated, never a silent zero)
	price_sessions : List(PlanSession), ProjectionInputs -> { loads : List({ d : I64, tss : F64 }), unprojected : List({ date : Str, target_literal : Str, reason : Str }) }
	price_sessions = |sessions, inp|
		List.fold(
			sessions,
			{ loads: [], unprojected: [] },
			|acc, s|
				match projected_load(s.target, inp) {
					Load(x) => { ..acc, loads: List.append(acc.loads, { d: s.d, tss: x }) }
					Unprojected(r) => { ..acc, unprojected: List.append(acc.unprojected, { date: s.date, target_literal: target_literal(s.target), reason: r }) }
				},
		)

	## a planned session as a projection reads it: its day and target, and
	## the words that say what kind of session it is, its type and detail
	PlanSession : { date : Str, d : I64, target : Target, kind : Str, detail : Str }

	## one scored session of the athlete's history as an estimate reads it:
	## the type of the planned session it completed ("" when none), its
	## sport family, its load and its moving time
	HistorySession : { kind : Str, family : Str, load : F64, moving_s : I64 }

	## how an estimate averages a group of sessions: the middle value or
	## the mean
	Average : [Median, Mean]

	## what a projection does with a day its plan does not price (ADR 0022):
	## the recorded plan is filled from the athlete's own history, the
	## sessions of the estimate's window averaged as `average` says and the
	## mean daily load of the habit's window; a hypothetical plan is taken
	## as written, so a day it does not name is a rest day of that plan
	Fill : [AsWritten, FromHistory({ sessions : List(HistorySession), habit : [NoHabit, Habit(F64)], average : Average })]

	## the settings a recorded plan is filled by (ADR 0022): the days of
	## sessions an estimate reads, how it averages them, and the days of
	## daily load whose mean an unplanned day carries, each window ending
	## on the baseline day
	EstimateSettings : { window_days : I64, average : Average, habit_days : I64 }

	estimate_settings : EstimateSettings
	estimate_settings = { window_days: 90, average: Median, habit_days: 28 }

	## the fewest sessions a group of history needs before its average stands
	## for a planned session, so one odd session does not set the estimate
	estimate_min_sessions : U64
	estimate_min_sessions = 3

	## The load a session no target prices is expected to carry, from the
	## athlete's own history: the average load per hour of the first group
	## holding estimate_min_sessions sessions, of the sessions that completed
	## a planned session of the same type (case folded), then the sessions
	## of the first sport a word of the type or detail names, then every
	## session; times the session's duration, `dur_s` when it is known
	## (above 0), else that group's average moving time. No group large
	## enough is NoHistory: nothing stands in for a missing history.
	estimate_load : List(HistorySession), Str, Str, I64, Average -> [Estimated(F64), NoHistory]
	estimate_load = |hist, kind, detail, dur_s, average| {
		usable = List.keep_if(hist, |h| h.moving_s > 0 and h.load >= 0.0)
		low = Str.with_ascii_lowercased(kind)
		by_kind = if (low == "") [] else List.keep_if(usable, |h| Str.with_ascii_lowercased(h.kind) == low)
		by_sport = sport_sessions(usable, session_words("${kind} ${detail}"))
		avg = |xs|
			match average {
				Median => median_of(xs)
				Mean => mean_of(xs)
			}
		match List.first(List.keep_if([by_kind, by_sport, usable], |g| List.len(g) >= estimate_min_sessions)) {
			Ok(g) => {
				rate = avg(List.map(g, |h| h.load * 3600.0 / (h.moving_s).to_f64()))
				secs = if (dur_s > 0) (dur_s).to_f64() else avg(List.map(g, |h| (h.moving_s).to_f64()))
				Estimated(rate * secs / 3600.0)
			}
			Err(_) => NoHistory
		}
	}

	# the sessions of the first word that names a sport the history holds:
	# the word read as a family word or a sport's spelling (Sports.family_head),
	# compared with each session's family case folded
	sport_sessions : List(HistorySession), List(Str) -> List(HistorySession)
	sport_sessions = |hist, words|
		match words {
			[] => []
			[w, .. as rest] => {
				head = Str.with_ascii_lowercased(Sports.family_head(w))
				found = List.keep_if(hist, |h| Str.with_ascii_lowercased(h.family) == head)
				if (List.is_empty(found)) sport_sessions(hist, rest) else found
			}
		}

	# the words of a text: runs of ASCII letters, in order
	session_words : Str -> List(Str)
	session_words = |text| {
		spaced = List.map(Str.to_utf8(text), |b| if ((b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')) b else ' ')
		List.keep_if(Str.split_on(Str.from_utf8_lossy(spaced), " "), |w| w != "")
	}

	# the middle value of a list, the mean of the two middle ones for an even
	# count, 0.0 for none
	median_of : List(F64) -> F64
	median_of = |xs| {
		sorted = List.sort_with(xs, |a, b| if (a < b) Before else if (a > b) After else Same)
		n = List.len(sorted)
		if (n == 0) 0.0
		else if (n % 2 == 1) (List.get(sorted, n // 2)) ?? 0.0
		else {
			lo = (List.get(sorted, n // 2 - 1)) ?? 0.0
			hi = (List.get(sorted, n // 2)) ?? 0.0
			(lo + hi) / 2.0
		}
	}

	# the mean of a list, 0.0 for none
	mean_of : List(F64) -> F64
	mean_of = |xs| if (List.is_empty(xs)) 0.0 else List.fold(xs, 0.0, |t, x| t + x) / (List.len(xs)).to_f64()

	# one session's load and where it came from: its target when the inputs
	# price it, zero for a rest session, else the estimate from history
	# when the plan is filled from it, else nothing
	session_load : PlanSession, ProjectionInputs, Fill -> { d : I64, tss : F64, source : Str }
	session_load = |s, inp, fill|
		match projected_load(s.target, inp) {
			Load(x) => { d: s.d, tss: x, source: "target" }
			Unprojected(_) =>
				if Str.with_ascii_lowercased(s.kind) == "rest" {
					{ d: s.d, tss: 0.0, source: "rest" }
				} else {
					match fill {
						AsWritten => { d: s.d, tss: 0.0, source: "none" }
						FromHistory(h) =>
							match estimate_load(h.sessions, s.kind, s.detail, target_work_s(s.target), h.average) {
								Estimated(x) => { d: s.d, tss: x, source: "estimate" }
								NoHistory => { d: s.d, tss: 0.0, source: "none" }
							}
					}
				}
		}

	# the work time a target names, in seconds: its reps times its rep
	# time, or for a distance rep the time its pace takes to cover the
	# distance (ADR 0019); 0 for no target
	target_work_s : Target -> I64
	target_work_s = |t|
		if t.dist_m > 0.0 {
			unit_m = pace_unit_m(t.pace_unit)
			if (unit_m > 0.0 and t.pace_s > 0.0) ((t.reps).to_f64() * t.dist_m * t.pace_s / unit_m).round_to_i64_try().ok_or(0) else 0
		} else {
			t.reps * t.dur_s
		}

	# a day no session names: the recent daily mean when the plan is filled
	# from history, a rest day of a plan taken as written
	unplanned_day : Fill -> { tss : F64, source : Str }
	unplanned_day = |fill|
		match fill {
			AsWritten => { tss: 0.0, source: "rest" }
			FromHistory(h) =>
				match h.habit {
					Habit(x) => { tss: x, source: "habit" }
					NoHabit => { tss: 0.0, source: "none" }
				}
		}

	# a day holding several sessions names the least certain source among
	# those that carry a load, in the order estimate, then target, then rest;
	# none only when no session on it carries one
	source_rank : Str -> U64
	source_rank = |s| if (s == "none") 0 else if (s == "estimate") 1 else if (s == "target") 2 else 3

	## one day of a projection: its load, where that load came from (ADR
	## 0022), and the state the walk leaves. `load_known` is false when a
	## session on the day has nothing to estimate from: its load then counts
	## only the sessions that carried one, and a day where none did reads
	## source none and load 0.
	ProjectedDay : { date : Str, load : F64, load_known : Bool, load_source : Str, ctl : F64, atl : F64, tsb : F64 }

	## A plan projected onto a horizon (ADR 0010, ADR 0019, ADR 0022): every
	## day after the baseline day through the horizon carries a load and its
	## source, and one walk from the baseline gives both the state on the
	## horizon and the day-by-day series. A horizon at or before the baseline
	## has no series and states the baseline. `projected` counts the sessions
	## their target priced and `unprojected` names the rest with the reason.
	project_plan : { ctl : F64, atl : F64 }, I64, I64, List(PlanSession), ProjectionInputs, Fill -> { ctl : F64, atl : F64, tsb : F64, considered : U64, projected : U64, unprojected : List({ date : Str, target_literal : Str, reason : Str }), series : List(ProjectedDay), sources : Load.Mix }
	project_plan = |base, base_days, horizon, sessions, inp, fill| {
		in_window = List.keep_if(sessions, |s| s.d > base_days and s.d <= horizon)
		priced = price_sessions(in_window, inp)
		loaded = List.map(in_window, |s| session_load(s, inp, fill))
		span = if (horizon > base_days) (horizon - base_days).to_u64_wrap() else 0
		walked = Iter.fold(
			(0.U64..<span).iter(),
			{ ctl: base.ctl, atl: base.atl, out: List.with_capacity(span) },
			|acc, i| {
				d = base_days + 1 + i.to_i64_wrap()
				on = List.keep_if(loaded, |x| x.d == d)
				day =
					match on {
						[] => {
							u = unplanned_day(fill)
							{ tss: u.tss, source: u.source, missing: u.source == "none" }
						}
						_ => {
							carried = List.keep_if(on, |x| x.source != "none")
							source =
								match carried {
									[] => "none"
									[first, ..] => List.fold(carried, first.source, |w, x| if (source_rank(x.source) < source_rank(w)) x.source else w)
								}
							{ tss: List.fold(carried, 0.0, |t, x| t + x.tss), source, missing: List.any(on, |x| x.source == "none") }
						}
					}
				s = Load.step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: day.tss })
				load_known : Bool
				load_known = !(day.missing)
				{ ctl: s.ctl, atl: s.atl, out: List.append(acc.out, { date: days_to_date_str(d), load: day.tss, load_known, load_source: day.source, ctl: s.ctl, atl: s.atl, tsb: s.tsb }) }
			},
		)
		at = match List.last(walked.out) {
			Ok(x) => { ctl: x.ctl, atl: x.atl, tsb: x.tsb }
			Err(_) => { ctl: base.ctl, atl: base.atl, tsb: base.ctl - base.atl }
		}
		{ ctl: at.ctl, atl: at.atl, tsb: at.tsb, considered: List.len(in_window), projected: List.len(priced.loads), unprojected: priced.unprojected, series: walked.out, sources: Load.mix_of(List.map(walked.out, |x| x.load_source)) }
	}

	# ── the forecast check (ADR 0022) ───────────────────────────────────
	# The projection's forecast measured against the record: at the end of
	# each past week the engine is given only what it knew that day, the
	# history through the day and the plan as it then stood, and the state
	# project_plan forecasts some days ahead is compared with the state
	# daily_load recorded on that day. Arithmetic only: errors, no verdict
	# (ADR 0012).

	## a scored session of the history with the day it started on
	HistoryRow : { day : I64, session : HistorySession }

	## one recorded day of daily load and the state the record gives it
	RecordedDay : { d : I64, tss : F64, ctl : F64, atl : F64, tsb : F64 }

	## a planned session with its row id and the day it was written,
	## Unknown when its creation time does not read as a date
	PlanRow : { id : I64, created : [On(I64), Unknown], session : PlanSession }

	## The fill a recorded plan gets at the end of a baseline day: the
	## sessions that started in the estimate's window and the mean daily
	## load of the recorded days in the habit's window, both ending on the
	## baseline day. No recorded day in the habit's window is NoHabit.
	fill_at : List(HistoryRow), List(RecordedDay), I64, EstimateSettings -> Fill
	fill_at = |hist, days, base, set| {
		sessions = List.map(List.keep_if(hist, |h| h.day > base - set.window_days and h.day <= base), |h| h.session)
		span = List.keep_if(days, |x| x.d > base - set.habit_days and x.d <= base)
		habit = if (List.is_empty(span)) NoHabit else Habit(mean_of(List.map(span, |x| x.tss)))
		FromHistory({ sessions, habit, average: set.average })
	}

	## The plan as it stood at the end of a baseline day: every session
	## written on or before that day for a later one, whatever became of it
	## since, done and skipped alike. A day written more than once keeps
	## its latest session, the one the rule of one open session per day
	## leaves open. A session whose creation day is Unknown is left out.
	plan_at : List(PlanRow), I64 -> List(PlanSession)
	plan_at = |rows, base| {
		known = List.keep_if(
			rows,
			|r|
				match r.created {
					On(c) => c <= base and r.session.d > base
					Unknown => Bool.False
				},
		)
		List.map(List.keep_if(known, |r| !(List.any(known, |o| o.session.d == r.session.d and o.id > r.id))), |r| r.session)
	}

	## what a forecast check reads: the recorded days, the scored sessions,
	## every planned session, the inputs targets are priced against, and
	## the settings the plan is filled by
	CheckSource : { days : List(RecordedDay), hist : List(HistoryRow), plan : List(PlanRow), inp : ProjectionInputs, settings : EstimateSettings }

	## one forecast, the state recorded on its baseline day, what was
	## recorded on the day it was made for, and where the loads of its
	## projected days came from
	Checked : { base : I64, start : { ctl : F64, atl : F64, tsb : F64 }, forecast : { ctl : F64, atl : F64, tsb : F64 }, recorded : { ctl : F64, atl : F64, tsb : F64 }, sources : Load.Mix }

	## The forecast each baseline day would have made for the day
	## `days_out` after it, beside what the record holds for that day. The
	## walk is project_plan from the recorded state of the baseline day,
	## over the plan and the fill as they stood then. A baseline or a
	## forecast day the record does not hold is left out.
	backtest : CheckSource, List(I64), I64 -> List(Checked)
	backtest = |src, bases, days_out|
		List.keep_oks(
			bases,
			|b|
				match (List.find_first(src.days, |x| x.d == b), List.find_first(src.days, |x| x.d == b + days_out)) {
					(Ok(at), Ok(then)) => {
						p = project_plan({ ctl: at.ctl, atl: at.atl }, b, b + days_out, plan_at(src.plan, b), src.inp, fill_at(src.hist, src.days, b, src.settings))
						Ok({ base: b, start: { ctl: at.ctl, atl: at.atl, tsb: at.tsb }, forecast: { ctl: p.ctl, atl: p.atl, tsb: p.tsb }, recorded: { ctl: then.ctl, atl: then.atl, tsb: then.tsb }, sources: p.sources })
					}
					_ => Err(NotRecorded)
				},
		)

	## errors, each a forecast minus its record: the mean of their sizes,
	## their mean, and the largest size; all 0.0 for none
	ErrorSummary : { mae : F64, bias : F64, max : F64 }

	errors_of : List(F64) -> ErrorSummary
	errors_of = |es| { mae: mean_of(List.map(es, |e| e.abs())), bias: mean_of(es), max: List.fold(es, 0.0, |m, e| if (e.abs() > m) e.abs() else m) }

	## the weeks a forecast check reads at each distance ahead
	check_weeks : U64
	check_weeks = 8

	## the days ahead a forecast is checked at
	check_days_out : List(I64)
	check_days_out = [7, 14, 28]

	## The baselines a forecast check reads, oldest first: the last `weeks`
	## Sundays, the last day of a Monday-to-Sunday week, whose day `days_out`
	## ahead falls before `last`, the last recorded day, which may still be
	## under way.
	check_bases : I64, I64, U64 -> List(I64)
	check_bases = |last, days_out, weeks| {
		latest = last - 1 - days_out
		sunday = week_monday(latest + 1) - 1
		Iter.fold((0.U64..<weeks).iter(), List.with_capacity(weeks), |acc, i| List.append(acc, sunday - 7 * (weeks - 1 - i).to_i64_wrap()))
	}

	## One distance ahead of a forecast check: how many weeks the record
	## could check, whether that is every week the check reads, the errors
	## of fitness, fatigue and form, and the mean error size of the state
	## the baseline day recorded, held unchanged, as the forecast that
	## changes nothing; every error 0.0 when the distance is not known. The
	## sources count the projected days of the weeks it could check by
	## where their loads came from, and the last baseline is the day the
	## newest of those weeks ends, "" for none.
	CheckRow : { days_out : I64, weeks_checked : U64, known : Bool, fitness_mae : F64, fitness_bias : F64, fitness_max : F64, fatigue_mae : F64, fatigue_bias : F64, fatigue_max : F64, form_mae : F64, form_bias : F64, form_max : F64, fitness_unchanged_mae : F64, fatigue_unchanged_mae : F64, form_unchanged_mae : F64, load_sources : Load.Mix, last_base : Str }

	## the check at every distance, and whether it ran: a check whose
	## stored rows could not be read says why in `problem`, "" when it ran
	ForecastCheck : { weeks : U64, ran : Bool, problem : Str, horizons : List(CheckRow) }

	## The forecast check at each of check_days_out over the last
	## check_weeks weeks before `last`, the last recorded day. A distance
	## the record cannot check for every one of those weeks is not known,
	## and states no errors.
	forecast_check : CheckSource, I64 -> ForecastCheck
	forecast_check = |src, last| {
		row = |days_out| {
			got = backtest(src, check_bases(last, days_out, check_weeks), days_out)
			n = List.len(got)
			known : Bool
			known = n == check_weeks
			e = |f| if (known) errors_of(List.map(got, f)) else { mae: 0.0, bias: 0.0, max: 0.0 }
			fit = e(|c| c.forecast.ctl - c.recorded.ctl)
			fat = e(|c| c.forecast.atl - c.recorded.atl)
			frm = e(|c| c.forecast.tsb - c.recorded.tsb)
			still = |f| (e(f)).mae
			{ days_out, weeks_checked: n, known, fitness_mae: fit.mae, fitness_bias: fit.bias, fitness_max: fit.max, fatigue_mae: fat.mae, fatigue_bias: fat.bias, fatigue_max: fat.max, form_mae: frm.mae, form_bias: frm.bias, form_max: frm.max, fitness_unchanged_mae: still(|c| c.start.ctl - c.recorded.ctl), fatigue_unchanged_mae: still(|c| c.start.atl - c.recorded.atl), form_unchanged_mae: still(|c| c.start.tsb - c.recorded.tsb), load_sources: mix_sum(List.map(got, |c| c.sources)), last_base: List.last(got).map_ok(|c| days_to_date_str(c.base)) ?? "" }
		}
		{ weeks: check_weeks, ran: Bool.True, problem: "", horizons: List.map(check_days_out, row) }
	}

	## a forecast check that could not run, and why
	check_failed : Str -> ForecastCheck
	check_failed = |problem| { weeks: check_weeks, ran: Bool.False, problem, horizons: List.map(check_days_out, |days_out| { days_out, weeks_checked: 0, known: Bool.False, fitness_mae: 0.0, fitness_bias: 0.0, fitness_max: 0.0, fatigue_mae: 0.0, fatigue_bias: 0.0, fatigue_max: 0.0, form_mae: 0.0, form_bias: 0.0, form_max: 0.0, fitness_unchanged_mae: 0.0, fatigue_unchanged_mae: 0.0, form_unchanged_mae: 0.0, load_sources: mix_sum([]), last_base: "" }) }

	## day counts by source, added
	mix_sum : List(Load.Mix) -> Load.Mix
	mix_sum = |ms| List.fold(ms, { target: 0, estimate: 0, habit: 0, rest: 0, none: 0 }, |a, m| { target: a.target + m.target, estimate: a.estimate + m.estimate, habit: a.habit + m.habit, rest: a.rest + m.rest, none: a.none + m.none })

	## the earliest day a forecast check reads history from: the estimate's
	## or the habit's window, whichever is longer, before the oldest
	## baseline it checks
	check_history_from : I64, EstimateSettings -> I64
	check_history_from = |last, set| {
		oldest = List.fold(check_days_out, last, |m, h| List.fold(check_bases(last, h, check_weeks), m, |m2, b| if (b < m2) b else m2))
		oldest - history_days(set) + 1
	}

	## the days of history a fill reads back from its baseline day: the
	## longer of the estimate's and the habit's windows
	history_days : EstimateSettings -> I64
	history_days = |set| if (set.window_days > set.habit_days) set.window_days else set.habit_days

	load_step : { ctl_prev : F64, atl_prev : F64, tss : F64 } -> { ctl : F64, atl : F64, tsb : F64 }
	load_step = Load.step

	# ── derived FTP ─────────────────────────────────────────────────────
	# Invariant: FTP is derived from power history, never configured.
	# The standard 95% of the 20-min best. One Roc constant — the SQL twins in Analyze's
	# period_ftp_sql / period_threshold_sql spell it again, as SQL must. Used by the
	# per-sport derive (Db.derive_sport_ftp!) and the summary display.
	ftp_from_best_20min : F64 -> F64
	ftp_from_best_20min = |best_20min| best_20min * 0.95

	# ── whether a window of sessions holds threshold evidence ───────────
	# A derived threshold is 0.95 x the highest 20-minute best in its window, and
	# the formula assumes that window holds a threshold-level effort. For an athlete
	# who does a sport only easily it does not: the highest best is their Z2 output,
	# and a threshold derived from it classes easy sessions as hard and scales every
	# intensity factor up. So each session's best 20-minute window is judged by the
	# heart rate the session recorded over it, under the sport's own zones, and a
	# threshold is derived only from a window of sessions that holds the evidence:
	#
	#   a session's effort  the seconds of its best window whose in-band HR sits
	#                       above the Z3 ceiling, in Z4 or Z5 by zone_of's
	#                       boundaries; unjudged when HR covers less than half
	#                       of the window. One window per session: the power
	#                       best's when the session has one, else the speed
	#                       best's, so both derivations read one judgement.
	#   hard                at least effort_hard_s of those seconds.
	#   evidence            at least one session in the window that carries a
	#                       best on the derivation's signal is hard, or none of
	#                       them is judged at all.
	#
	# With evidence the threshold is the MAX over every best in the window, hard,
	# not hard and unjudged alike: more power at a lower heart rate is evidence of
	# a higher threshold, never of a lower one, so the gate can remove a threshold
	# and cannot lower one. Without evidence the threshold is unknown. A window with
	# no HR in it at all keeps the derivation unjudged, so an athlete who never
	# wears a strap still scores by power; one judged session in the window makes
	# heart rate the judge of all of it.
	#
	# Seconds above the line rather than a mean, because heart rate trails work by
	# a minute or more: over an interval-shaped best, HR reaches Z4 late in every
	# rep and falls between them, so the mean of a genuinely hard window can sit in
	# Z3 or lower while its time above the line accumulates rep by rep. Steady easy
	# or moderate work does not take HR above the Z3 ceiling at all. Five minutes,
	# a quarter of the window, is more than one surge holds HR up for, so a single
	# sprint inside an easy session does not qualify it. The lag of heart rate
	# behind work only removes seconds from the count, and one hard session in a
	# window is enough.
	#
	# `hr_1s` is the session's valid-HR stream at one sample per second, each
	# sample held to the next across the gaps its recording bridges (held_bound):
	# the 1 Hz fill bound on a recording sampled every second or few, up to
	# max_sample_gap_s on a sparse one. A count of samples is a count of covered
	# seconds. A held second carries the heart rate recorded at the start of its
	# interval, so a crossing of the Z3 ceiling is counted at the sample after it
	# and may lie anywhere in the interval before that sample: the count is off by
	# up to one sample interval per crossing, in either direction. At 1 Hz that is
	# nothing. On a sparse recording a window can read hard or not hard by those
	# seconds; the line is ten times the longest interval a recording bridges, so
	# the error is a small share of it unless heart rate crosses the ceiling many
	# times.
	effort_hard_s : U64
	effort_hard_s = 300

	effort_seconds : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, ZoneBounds -> [Seconds(U64), Unjudged]
	effort_seconds = |hr_1s, window, zb| {
		span = window.last_t - window.first_t + 1
		inside = List.keep_if(hr_1s, |p| p.t >= window.first_t and p.t <= window.last_t)
		if span <= 0 or (List.len(inside)).to_i64_wrap() * 2 < span {
			Unjudged
		} else {
			Seconds(List.len(List.keep_if(inside, |p| zone_of(p.v, zb) >= 4)))
		}
	}

	judge_effort : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, ZoneBounds -> [Hard, NotHard, Unjudged]
	judge_effort = |hr_1s, window, zb|
		match effort_seconds(hr_1s, window, zb) {
			Seconds(s) => if (s >= effort_hard_s) Hard else NotHard
			Unjudged => Unjudged
		}

	# The SQL condition, inside an aggregate over a window of sessions, under which
	# that window holds threshold evidence: `best` names the derivation's best column
	# and `effort` the stored seconds of Z4+ HR (NULL when unjudged). Only sessions
	# that carry a best on the derivation's signal speak for it.
	threshold_evidence_sql : Str, Str -> Str
	threshold_evidence_sql = |best, effort|
		"(SUM(CASE WHEN COALESCE(${best}, 0) > 0 AND ${effort} >= ${effort_hard_s.to_str()} THEN 1 ELSE 0 END) > 0 OR COUNT(CASE WHEN COALESCE(${best}, 0) > 0 THEN ${effort} END) = 0)"

	# zones for the expects below
	expect_zb : ZoneBounds
	expect_zb = { z1_max: 120.0, z2_max: 145.0, z3_max: 158.0, z4_max: 168.0 }

	# a 20-minute window of 1 Hz HR whose value is f(second)
	hr_window : (I64 -> F64) -> List({ t : I64, v : F64 })
	hr_window = |f| List.map(int_range(0, 1200), |t| { t, v: f(t) })

	expect {
		# a window held in Z4 is hard; the same window held in Z2 is not
		w = { first_t: 0, last_t: 1199 }
		judge_effort(hr_window(|_| 165.0), w, expect_zb) == Hard
			and judge_effort(hr_window(|_| 135.0), w, expect_zb) == NotHard
	}

	expect {
		# the boundaries: exactly effort_hard_s seconds above the Z3 ceiling is hard,
		# one fewer is not; and HR exactly AT the ceiling is Z3, so it counts for nothing
		w = { first_t: 0, last_t: 1199 }
		at_line = hr_window(|t| if (t < 300) 158.0 else 140.0)
		enough = hr_window(|t| if (t < 300) 159.0 else 140.0)
		short = hr_window(|t| if (t < 299) 159.0 else 140.0)
		judge_effort(at_line, w, expect_zb) == NotHard
			and judge_effort(enough, w, expect_zb) == Hard
			and judge_effort(short, w, expect_zb) == NotHard
	}

	expect {
		# intervals: HR climbs through every 3-minute rep and reaches Z4 only in its
		# last 100 s, then drops in the recovery. The window's MEAN sits in Z3, and
		# its four reps still hold 400 s above the line
		w = { first_t: 0, last_t: 1199 }
		reps = hr_window(|t| if (t % 300 >= 80 and t % 300 < 180) 162.0 else 150.0)
		mean_hr = List.fold(reps, 0.0, |acc, p| acc + p.v) / 1200.0
		mean_hr <= 158.0 and effort_seconds(reps, w, expect_zb) == Seconds(400) and judge_effort(reps, w, expect_zb) == Hard
	}

	expect {
		# one two-minute surge inside an easy window is not a hard window
		w = { first_t: 0, last_t: 1199 }
		surge = hr_window(|t| if (t >= 600 and t < 720) 170.0 else 135.0)
		judge_effort(surge, w, expect_zb) == NotHard
	}

	expect {
		# the window is read where it sits in the session: hard HR before it does
		# not qualify an easy window, and the hard stretch itself does qualify
		hr = List.map(int_range(0, 3000), |t| { t, v: if (t < 1500) 170.0 else 130.0 })
		judge_effort(hr, { first_t: 1600, last_t: 2799 }, expect_zb) == NotHard
			and judge_effort(hr, { first_t: 0, last_t: 1199 }, expect_zb) == Hard
	}

	expect {
		# coverage: HR over less than half the window's seconds cannot judge it,
		# HR over half of them can, and no HR at all is unjudged too
		w = { first_t: 0, last_t: 1199 }
		thin = List.map(int_range(0, 599), |t| { t, v: 170.0 })
		half = List.map(int_range(0, 600), |t| { t, v: 170.0 })
		judge_effort(thin, w, expect_zb) == Unjudged
			and judge_effort(half, w, expect_zb) == Hard
			and judge_effort([], w, expect_zb) == Unjudged
	}

	expect {
		# the sport's own zones decide: the same 150 bpm is Z3 under the global set
		# and Z4 under a rowing set whose Z3 ceiling is 145
		rowing = { z1_max: 115.0, z2_max: 135.0, z3_max: 145.0, z4_max: 160.0 }
		hr = hr_window(|_| 150.0)
		w = { first_t: 0, last_t: 1199 }
		judge_effort(hr, w, expect_zb) == NotHard and judge_effort(hr, w, rowing) == Hard
	}

	expect {
		# the best window reports where it sits: the fast stretch, not the first
		# window, and of two equal windows the earlier
		pairs = List.map(int_range(0, 30), |t| { t, v: if (t >= 10 and t < 20) 5.0 else 2.0 })
		match best_window_1s(pairs, 5) {
			Ok(b) => b.first_t == 10 and b.last_t == 14 and (b.mean - 5.0).abs() < 0.001
			Err(_) => Bool.False
		}
	}

	expect {
		# on the moving axis a stall shorter than the break is stitched, so the
		# best window spans more WALL seconds than its length, and it reports them:
		# five fast seconds at 10, 11, 12, 16 and 17
		fast = |t| t >= 10 and t <= 17
		pairs = List.map(List.keep_if(int_range(0, 26), |t| t < 13 or t > 15), |t| { t, v: if (fast(t)) 5.0 else 2.0 })
		match best_window_moving_within(pairs, 5, 30) {
			Ok(b) => b.first_t == 10 and b.last_t == 17 and (b.mean - 5.0).abs() < 0.001
			Err(_) => Bool.False
		}
	}

	# [lo, hi) as whole seconds, for the expects above
	int_range : I64, I64 -> List(I64)
	int_range = |lo, hi| if (hi <= lo) [] else Iter.fold((0.U64..<(hi - lo).to_u64_wrap()).iter(), [], |acc, i| List.append(acc, lo + i.to_i64_wrap()))

	# ── threshold tests ─────────────────────────────────────────────────
	# A session the athlete marks as a test was ridden, run or swum all-out on
	# purpose, so the threshold it yields outranks the rolling derivation, which
	# only ever sees whatever efforts happened. Each kind names the signal its
	# threshold lives on: power is watts and pools per sport FAMILY (as the derived
	# FTP does), pace is a speed in m/s and pools per sport TYPE (as the derived
	# threshold pace does), and hr is a lactate-threshold heart rate in bpm, which
	# changes scoring only when the athlete applies it to their zones.
	test_kinds : List(Str)
	test_kinds = ["ftp20", "ramp", "cp3-12", "tt30", "css", "5k", "3k"]

	test_signal : Str -> Try(Str, [UnknownKind])
	test_signal = |kind|
		if (kind == "ftp20" or kind == "ramp" or kind == "cp3-12")
			Ok("power")
		else if (kind == "css" or kind == "5k" or kind == "3k")
			Ok("pace")
		else if (kind == "tt30")
			Ok("hr")
		else
			Err(UnknownKind)

	# A test sets its population's threshold for this many days from its own date.
	# Inside that span the higher of the test and the derivation is in force, so a
	# stronger derived estimate still wins; past it the derivation alone returns,
	# so an old test cannot hold a detrained athlete's threshold up indefinitely.
	test_in_force_days : I64
	test_in_force_days = 90

	# the higher of a test's threshold and the derived one, the value in force
	# while the test is: a test of 0 (none in force) leaves the derivation
	threshold_with_test : F64, F64 -> F64
	threshold_with_test = |derived, test| if (test > derived) test else derived

	# Whether a test in force sets the power threshold reported beside it rather
	# than the derivation: the test is there (above 0) and, in the whole watts
	# every surface shows, at least the derivation. The one rule `summary`,
	# `power-curve`, `zones` and `doctor` read, so a tie names the test on
	# every surface.
	test_sets_threshold : F64, F64 -> Bool
	test_sets_threshold = |test, derived| {
		whole = |w| (w.round_to_i64_try().ok_or(0)).to_f64()
		test > 0.0 and whole(test) >= whole(derived)
	}

	expect test_sets_threshold(200.4, 200.2) and test_sets_threshold(200.0, 199.6) and test_sets_threshold(230.0, 210.0)
	# a tie in whole watts, and one only rounding makes, name the test
	expect test_sets_threshold(209.0, 209.0) and test_sets_threshold(200.4, 200.45)
	expect !(test_sets_threshold(0.0, 0.0)) and !(test_sets_threshold(199.0, 200.0)) and !(test_sets_threshold(200.2, 200.6))

	# ramp test: 75% of the best one-minute power, the ratio ramp protocols publish
	ramp_threshold : F64 -> F64
	ramp_threshold = |best_1min| best_1min * 0.75

	# two-point critical power from all-out 3- and 12-minute efforts: the line
	# P(t) = W'/t + CP through both points, solved for its intercept. A 12-minute
	# best at or above the 3-minute one has no positive W' and no physical CP.
	cp_two_point : F64, F64 -> Try(F64, [Implausible])
	cp_two_point = |p3, p12|
		if p12 > 0.0 and p3 > p12 {
			cp = (p12 * 720.0 - p3 * 180.0) / 540.0
			if (cp > 0.0) Ok(cp) else Err(Implausible)
		} else
			Err(Implausible)

	# critical swim speed (m/s) from all-out 400 m and 200 m times, by the
	# rules every CSS is held to (css_pair): the 200 m that separates them
	# divided by the time that separates them
	css_speed : F64, F64 -> Try(F64, [Implausible])
	css_speed = |t400, t200| css_pair(t400, t200).map_err(|_| Implausible)

	# Critical swim speed is the slope of the distance-time line through
	# maximal swims, d = CS x t + D' (Wakayoshi et al. 1992,
	# doi.org/10.1007/BF00717953); through an all-out 400 m and 200 m alone
	# it is (400 - 200) / (t400 - t200), and swimming at it held blood
	# lactate steady (Wakayoshi et al. 1993, doi.org/10.1007/BF00863406).
	# Both swims are maximal: the line runs through all-out efforts, and
	# a slower 400 m lowers the result while a slower 200 m raises it. A
	# marked `css` test is that method. The derived swim threshold is its
	# approximation from training: the same formula through the fastest
	# 400 m effort and the fastest 200 m effort in a window's sessions, each
	# effort judged hard on its own (swim_effort_ends), which stand in for the
	# all-out swims. A hard effort is not an all-out one, and which of the
	# two falls further short of all-out sets whether the result reads above
	# or below the swimmer's CSS.
	#
	# The two must be separate efforts, as the test's two swims are: a 400 m
	# effort is a stretch between rests that covers 400 m, and a 200 m effort
	# a stretch that covers 200 m and ends before 400 m (effort_cover_s), so
	# no 200 m is a part of a 400 m or of any longer swim. The fastest 200 m
	# inside a steady 1,500 m is that swim's pace drifting, not a second
	# effort, and paired with the swim's own 400 m it would give the steady
	# pace back as critical speed. The window derives only when at least two
	# of its sessions hold a 400 m effort, the two-session rule of every
	# derivation, when it holds a 200 m effort, and when the pair passes
	# css_pair. `covers400` holds each session's fastest 400 m effort and
	# `covers200` each session's fastest 200 m effort, in seconds, 0 where a
	# session has none.
	css_window : List(F64), List(F64) -> Try(F64, [TooFew, NotHard, Implausible])
	css_window = |covers400, covers200| {
		least = |xs| List.fold(xs, -1.0, |m, x| if (x > 0.0 and (m < 0.0 or x < m)) x else m)
		t200 = least(covers200)
		if List.len(List.keep_if(covers400, |x| x > 0.0)) < 2 or t200 <= 0.0 {
			Err(TooFew)
		} else {
			css_pair(least(covers400), t200)
		}
	}

	# The rules a 400 m and 200 m time pass before they give a CSS, a test's
	# or a derivation's. The 200 m is faster per metre than the 400 m by at
	# least css_pace_gap_s over the 400 m: maximal swims at two distances
	# differ in speed by D', the distance swum above critical speed, and two
	# times at one pace give that pace back as critical speed. No published
	# ratio between maximal 200 m and 400 m speeds is applied: the line's D'
	# varies by swimmer. And the CSS is no faster than the men's 400 m
	# freestyle world record's speed (css_max_speed), which no swimmer's
	# critical speed reaches.
	css_pair : F64, F64 -> Try(F64, [NotHard, Implausible])
	css_pair = |t400, t200|
		if t200 <= 0.0 or t400 - 2.0 * t200 < css_pace_gap_s {
			Err(NotHard)
		} else if 200.0 / (t400 - t200) > css_max_speed {
			Err(Implausible)
		} else {
			Ok(200.0 / (t400 - t200))
		}

	# How far apart, in seconds, the fastest 400 m must be from two fastest
	# 200 m for the pair to be two paces. On the line, t400 - 2 x t200 is
	# D' / CS, the seconds critical speed takes to swim D'. A lap's elapsed
	# time is whole seconds, so two covers within a second of one pace are
	# that clock's rounding of one pace.
	css_pace_gap_s : F64
	css_pace_gap_s = 1.0

	# The men's long-course 400 m freestyle world record, 3:39.96 (Lukas
	# Märtens, 2025; World Aquatics records), as a speed: an all-out 400 m is
	# faster than its swimmer's critical speed, so no critical swim speed
	# reaches it, and one past it was read from a recording fault.
	css_max_speed : F64
	css_max_speed = 400.0 / 219.96

	# Why a session carries no load, as SQL over its activity `a` and its
	# metrics row `m` (LEFT JOINed): '' when the ladder scored it;
	# 'not_analyzed' with no metrics row; 'no_css' for a swim with a distance
	# and no threshold pace, which a hard 400 m and a faster 200 m (css_window)
	# or a marked css test would give it, and with nothing else the ladder
	# reads; 'no_signal' for any other session the ladder found nothing to
	# score in. `doctor` counts the swims and `activity` reports the reason
	# from this one expression.
	unscored_reason_sql : Str, Str -> Str
	unscored_reason_sql = |a, m|
		"(CASE WHEN ${m}.activity_id IS NULL THEN '${unscored_not_analyzed}' WHEN COALESCE(${m}.load_model, '') NOT IN ('', 'none') THEN '' WHEN ${a}.sport_family = '${Sports.canonical("Swim")}' AND COALESCE(${a}.distance, 0) > 0 AND COALESCE(${m}.threshold_pace_used, 0) = 0 THEN '${unscored_no_css}' ELSE '${unscored_no_signal}' END)"

	unscored_not_analyzed : Str
	unscored_not_analyzed = "not_analyzed"

	unscored_no_css : Str
	unscored_no_css = "no_css"

	unscored_no_signal : Str
	unscored_no_signal = "no_signal"

	# css_window as an aggregate over a window of sessions, for analyze's
	# SELECT and its recompute WHERE: NULL with fewer than two 400 m efforts
	# or no 200 m effort, as every derivation arm is NULL with too few bests,
	# 0 when the pair is not two paces or is faster than css_max_speed, else
	# the CSS. `t400` and `t200` name the stored efforts.
	css_window_sql : Str, Str -> Str
	css_window_sql = |t400, t200| {
		t4 = "MIN(NULLIF(${t400}, 0))"
		t2 = "MIN(NULLIF(${t200}, 0))"
		"(CASE WHEN COUNT(NULLIF(${t400}, 0)) < 2 OR ${t2} IS NULL THEN NULL WHEN ${t4} - 2.0 * ${t2} >= ${css_pace_gap_s.to_str()} AND 200.0 / (${t4} - ${t2}) <= ${css_max_speed.to_str()} THEN 200.0 / (${t4} - ${t2}) ELSE 0 END)"
	}

	# The fastest seconds `d` metres were covered in, over a session's 1 Hz
	# speed series (each pair the second it ends on and the metres per second
	# over it), counting the series' own seconds, so a hole up to `brk` adds
	# none, and never across a hole longer than `brk`: on a swim read from
	# its laps every rest is such a hole, so a cover is swum between two
	# rests. Only a stretch shorter than `longest` metres, within
	# cover_slack_m, counts, so a 200 m effort (`longest` 400) is never a
	# part of a longer swim, a 400 m lap whose per-second speeds sum a
	# fraction of a millimetre short of 400 m included. Only a cover ending on
	# a second `ends` flags True counts (swim_effort_ends); an empty `ends`
	# flags every second. NotCovered when no such stretch reaches `d`.
	effort_cover_s : List({ t : I64, v : F64 }), I64, F64, F64, List(Bool) -> Try(F64, [NotCovered])
	effort_cover_s = |series, brk, d, longest, ends| {
		close = |acc|
			if acc.dl >= longest - cover_slack_m {
				acc.best
			} else {
				match fastest_cover_ending(acc.ts, acc.ds, d, acc.ok) {
					Ok(s) => if (acc.best < 0.0 or s < acc.best) s else acc.best
					Err(_) => acc.best
				}
			}
		all = List.is_empty(ends)
		end = List.fold(
			series,
			{ best: -1.0, ts: [0.0], ds: [0.0], ok: [Bool.False], tl: 0.0, dl: 0.0, last: 0.I64, started: Bool.False, i: 0.U64 },
			|acc, p| {
				flag = all or (List.get(ends, acc.i) ?? Bool.False)
				if acc.started and p.t - acc.last > brk {
					{ best: close(acc), ts: [0.0, 1.0], ds: [0.0, p.v], ok: [Bool.False, flag], tl: 1.0, dl: p.v, last: p.t, started: Bool.True, i: acc.i + 1 }
				} else {
					{ ..acc, ts: List.append(acc.ts, acc.tl + 1.0), ds: List.append(acc.ds, acc.dl + p.v), ok: List.append(acc.ok, flag), tl: acc.tl + 1.0, dl: acc.dl + p.v, last: p.t, started: Bool.True, i: acc.i + 1 }
				}
			},
		)
		best = close(end)
		if (best > 0.0) Ok(best) else Err(NotCovered)
	}

	# Which seconds of a swim's speed series may end one of its efforts: those
	# whose heart rate is above the Z3 ceiling, the most recent valid sample
	# at or before the second and no more than a length's interval
	# (swim_length_gap_s) before it, since a pool stream records heart rate
	# once a length. Heart rate rises through a hard swim and falls through an
	# easy one, so an effort swum hard ends above the ceiling and an easy
	# 400 m warm-up ends below it however hard the set around it.
	swim_effort_ends : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), ZoneBounds -> List(Bool)
	swim_effort_ends = |series, hr_pairs, zb| {
		hr = sorted_by_t(hr_pairs)
		(
			List.fold(
				series,
				{ out: [], k: 0.U64 },
				|acc, p| {
					k = latest_at(hr, acc.k, p.t)
					flag =
						match List.get(hr, k) {
							Ok(h) => h.t <= p.t and p.t - h.t <= swim_length_gap_s and h.v > zb.z3_max
							Err(_) => Bool.False
						}
					{ out: List.append(acc.out, flag), k }
				},
			)
		).out
	}

	# the index of the last sample at or before `t`, searching on from `k`
	latest_at : List({ t : I64, v : F64 }), U64, I64 -> U64
	latest_at = |xs, k, t|
		match List.get(xs, k + 1) {
			Ok(x) if x.t <= t => latest_at(xs, k + 1, t)
			_ => k
		}

	# The fastest seconds a run of whole laps covering `d` metres took, for a
	# swim read from its laps. A lap's distance and elapsed time are what the
	# device recorded of it; how fast each of its lengths went is not, so a
	# lap's average speed belongs to the lap as a whole and is never spread
	# over its seconds, where a lap holding an easy warm-up and a hard set
	# would read as one pace. An effort is therefore a run of consecutive
	# interval laps with no rest between them whose distances add to `d`
	# within lap_slack_m, timed by their elapsed seconds; a run that misses
	# `d` measures no effort over it. Only a run inside a stretch between
	# rests shorter than `longest` metres counts, so a 200 m effort
	# (`longest` 400) is never part of a longer swim, and only a run whose
	# last lap `ends` flags True (one flag per interval lap, in order; empty
	# flags every lap). NotCovered when no run qualifies.
	lap_effort_s : List(Laps.Lap), F64, F64, List(Bool) -> Try(F64, [NotCovered])
	lap_effort_s = |laps, d, longest, ends| {
		flag = |k| List.is_empty(ends) or (List.get(ends, k) ?? Bool.False)
		# each interval lap with its index among the interval laps and the
		# stretch it belongs to (a rest starts a new one)
		tagged = (
			List.fold(
				laps,
				{ out: [], k: 0.U64, stretch: 0.U64 },
				|acc, l|
					if Laps.is_rest(l) {
						{ ..acc, stretch: acc.stretch + 1 }
					} else {
						{ out: List.append(acc.out, { l, k: acc.k, stretch: acc.stretch }), k: acc.k + 1, stretch: acc.stretch }
					},
			)
		).out
		stretch_m = |s| List.fold(tagged, 0.0, |m, x| if (x.stretch == s) m + x.l.distance_m else m)
		n = List.len(tagged)
		best = Iter.fold(
			(0.I64..<(U64.to_i64_wrap(n))).iter(),
			-1.0,
			|acc, i0| {
				i = I64.to_u64_wrap(i0)
				match List.get(tagged, i) {
					Err(_) => acc
					Ok(first) =>
						if stretch_m(first.stretch) >= longest - lap_slack_m {
							acc
						} else {
							(
								Iter.fold(
									(i0..<(U64.to_i64_wrap(n))).iter(),
									{ m: 0.0, s: 0.I64, best: acc, open: Bool.True },
									|run, j0| {
										match List.get(tagged, I64.to_u64_wrap(j0)) {
											Ok(x) if run.open and x.stretch == first.stretch => {
												m = run.m + x.l.distance_m
												s = run.s + x.l.elapsed_s
												hit = (m - d).abs() <= lap_slack_m and s > 0 and flag(x.k)
												t = I64.to_f64(s)
												{ m, s, best: if (hit and (run.best < 0.0 or t < run.best)) t else run.best, open: m < d + lap_slack_m }
											}
											_ => { ..run, open: Bool.False }
										}
									},
								)
							).best
						}
				}
			},
		)
		if (best > 0.0) Ok(best) else Err(NotCovered)
	}

	# how far a run of laps may miss an effort's distance: a lap's distance
	# reaches Strava to the centimetre
	lap_slack_m : F64
	lap_slack_m = 0.01

	# The seconds a swim's interval laps end on, in order, for
	# swim_effort_ends to judge each lap's heart rate at its end.
	lap_ends : List(Laps.Lap) -> List({ t : I64, v : F64 })
	lap_ends = |laps| List.map(List.keep_if(Laps.spans(laps), |s| !(Laps.is_rest(s.lap))), |s| { t: s.end_s, v: 0.0 })

	# a 400 m effort may be any stretch that covers it
	any_length : F64
	any_length = 1.0e12

	# A swim's speed series with its recording faults taken out, by physical
	# limits alone, as heart rate outside 35 to 220 bpm is. The fastest
	# swimming on record is the men's 50 m freestyle world record, 20.88 s
	# (Cameron McEvoy, 2026; World Aquatics records), 2.39 m/s over those
	# 20.88 s with its dive (swim_record_speed). A second faster than
	# swim_max_speed, 2.5 m/s, is dropped; so is a second faster than the
	# record's speed inside any swim_record_window seconds whose mean is
	# faster than the record's, which no swimmer has held: a GPS fix landing
	# after the watch was under water, spread over a few seconds. A sprint
	# length is kept, since nothing about it is faster than the record, and
	# so is every second of a set with rests at the wall, however much
	# slower the swim around it is.
	swim_clean_1s : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	swim_clean_1s = |series| {
		n = List.len(series)
		w = swim_record_window
		prefix = List.fold(series, [0.0], |acc, p| List.append(acc, (List.last(acc) ?? 0.0) + p.v))
		too_fast = |j| ((List.get(prefix, j + w) ?? 0.0) - (List.get(prefix, j) ?? 0.0)) / U64.to_f64(w) > swim_record_speed
		in_fast_window = |i| {
			lo = if (i + 1 >= w) i + 1 - w else 0
			hi = if (n >= w and i <= n - w) i else if (n >= w) n - w else 0
			n >= w and lo <= hi and Iter.fold((U64.to_i64_wrap(lo)..<(U64.to_i64_wrap(hi) + 1)).iter(), Bool.False, |any, j| any or too_fast(I64.to_u64_wrap(j)))
		}
		(
			List.fold(
				series,
				{ out: [], i: 0.U64 },
				|acc, p| {
					fault = p.v > swim_max_speed or (p.v > swim_record_speed and in_fast_window(acc.i))
					{ out: if (fault) acc.out else List.append(acc.out, p), i: acc.i + 1 }
				},
			)
		).out
	}

	swim_max_speed : F64
	swim_max_speed = 2.5

	swim_record_speed : F64
	swim_record_speed = 50.0 / 20.88

	# the record's seconds, whole
	swim_record_window : U64
	swim_record_window = 21

	# Whether a swim's heart rate shows a hard effort, by the rule ADR 0024
	# judges every other sport's by: at least effort_hard_s seconds above the
	# Z3 ceiling (judge_effort), here over the whole swim from its first
	# second of speed to its last. A pool stream records heart rate once a
	# length, so it is held across a length's interval (swim_length_gap_s)
	# rather than the 1 Hz fill bound. A swim whose heart rate covers less
	# than half of it is unjudged, and an unjudged swim is not hard: its
	# efforts set no derived threshold, and only a marked css test does.
	swim_hard : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), ZoneBounds -> Bool
	swim_hard = |hr_pairs, series, zb| {
		hr = Series.resample_1s_pairs_within(hr_pairs, Hold, swim_length_gap_s)
		match (List.first(series), List.last(series)) {
			(Ok(a), Ok(b)) => judge_effort(hr, { first_t: a.t - 1, last_t: b.t }, zb) == Hard
			_ => Bool.False
		}
	}

	# threshold running speed from a time-trial speed: Daniels' tables put
	# threshold pace near 94% of 5 km race speed and 90% of 3 km race speed
	run_test_threshold : Str, F64 -> F64
	run_test_threshold = |kind, speed| if (kind == "3k") speed * 0.90 else speed * 0.94

	# the distance a run or swim test is timed over, in metres
	test_distance_m : Str -> F64
	test_distance_m = |kind|
		if (kind == "3k") 3000.0 else if (kind == "5k") 5000.0 else 0.0

	# Fastest time (s) to cover `d` metres anywhere in a session, from aligned
	# cumulative time and distance samples. A window between two samples rarely
	# spans exactly `d`, so each candidate is scaled to `d` at its own average
	# speed. NotCovered when no stretch of the session reaches `d`. A stretch
	# reaches `d` within cover_slack_m of it: a distance summed back from
	# per-second speeds, as a lap's is, lands a fraction of a millimetre
	# either side of the distance swum.
	fastest_cover_s : List(F64), List(F64), F64 -> Try(F64, [NotCovered])
	fastest_cover_s = |time, dist, d| fastest_cover_ending(time, dist, d, [])

	# fastest_cover_s over the windows that end on a sample `ends` flags True;
	# an empty `ends` flags every sample
	fastest_cover_ending : List(F64), List(F64), F64, List(Bool) -> Try(F64, [NotCovered])
	fastest_cover_ending = |time, dist, d, ends| {
		best = cover_go(time, dist, d, ends, 0, 0, -1.0)
		if (d > 0.0 and best > 0.0) Ok(best) else Err(NotCovered)
	}

	cover_slack_m : F64
	cover_slack_m = 0.001

	cover_go : List(F64), List(F64), F64, List(Bool), U64, U64, F64 -> F64
	cover_go = |ts, ds, d, ends, i, j, best| {
		if j >= List.len(ts) or j >= List.len(ds) {
			best
		} else {
			dj = get_or_zero(ds, j)
			if i + 1 <= j and dj - get_or_zero(ds, i + 1) >= d - cover_slack_m {
				cover_go(ts, ds, d, ends, i + 1, j, best)
			} else {
				span = dj - get_or_zero(ds, i)
				secs = get_or_zero(ts, j) - get_or_zero(ts, i)
				cand = if (span >= d - cover_slack_m and span > 0.0 and secs > 0.0 and (List.get(ends, j) ?? List.is_empty(ends))) secs * d / span else -1.0
				next = if (cand > 0.0 and (best < 0.0 or cand < best)) cand else best
				cover_go(ts, ds, d, ends, i, j + 1, next)
			}
		}
	}

	# The sport family a test kind belongs to, "" when any sport may carry it:
	# the swim and run protocols time a distance at that sport's pace, while a
	# power or heart-rate test reads a stream every family can record.
	test_family : Str -> Str
	test_family = |kind|
		if (kind == "css") "Swim" else if (kind == "5k" or kind == "3k") "Run" else ""

	# A swim's 1 Hz speed series, the longest hole inside one of its
	# stretches and its laps, as analyze reads them (Laps.speed_1s and
	# Laps.rest_break_s for a swim read from its laps, else pace_speed_1s and
	# pace_break_s). A swim whose laps mark a rest times its efforts over
	# whole laps (lap_effort_s).
	SwimSeries : { series : List({ t : I64, v : F64 }), brk : I64, laps : List(Laps.Lap) }

	# no swim series, for a test kind that reads none
	no_swim : SwimSeries
	no_swim = { series: [], brk: 0, laps: [] }

	# The threshold a test kind yields from one session's streams: 1 Hz watts and
	# heart-rate pairs already filtered to valid samples, and aligned cumulative
	# time and distance. A css test times its 400 m and 200 m over the swim's
	# series, the covers the derived swim threshold reads, so a rest at the
	# wall is inside neither, and holds them to the rules every CSS passes
	# (css_pair). Marking the test states both swims were all-out, so no
	# second of it is judged by heart rate. Each failure names what the
	# session lacked.
	test_threshold : Str, SwimSeries, List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), List(F64), List(F64) -> Try(F64, [UnknownKind, NeedsPower, NeedsHr, NeedsDistance, NotCovered, Implausible])
	test_threshold = |kind, swim, watts, hr, time, dist| {
		best = |pairs, secs, missing| best_rolling_mean_1s(pairs, secs).map_err(|_| missing)
		if kind == "ftp20" {
			best(watts, 1200, NeedsPower).map_ok(ftp_from_best_20min)
		} else if kind == "ramp" {
			best(watts, 60, NeedsPower).map_ok(ramp_threshold)
		} else if kind == "cp3-12" {
			p3 = best(watts, 180, NeedsPower)?
			p12 = best(watts, 720, NeedsPower)?
			cp_two_point(p3, p12).map_err(|_| Implausible)
		} else if kind == "tt30" {
			best(hr, 1200, NeedsHr)
		} else if kind == "css" {
			missing = if (List.is_empty(swim.series)) NeedsDistance else NotCovered
			cover = |d, longest| if (Laps.marks_rest(swim.laps)) lap_effort_s(swim.laps, d, longest, []) else effort_cover_s(swim.series, swim.brk, d, longest, [])
			t400 = cover(400.0, any_length).map_err(|_| missing)?
			t200 = cover(200.0, 400.0).map_err(|_| missing)?
			css_speed(t400, t200).map_err(|_| Implausible)
		} else if kind == "5k" or kind == "3k" {
			d = test_distance_m(kind)
			secs = fastest_cover_s(time, dist, d).map_err(|_| NeedsDistance)?
			Ok(run_test_threshold(kind, d / secs))
		} else {
			Err(UnknownKind)
		}
	}

	# HR zone ceilings from a lactate-threshold heart rate, by Friel's percentages
	# of LTHR (85 / 89 / 94 / 99), whole bpm. Zone 5 is everything above z4_max,
	# so the threshold itself sits at the bottom of zone 5. One rule for every
	# sport: the LTHR it scales is the sport's own, from that sport's test.
	lthr_zone_bounds : F64 -> { z1_max : F64, z2_max : F64, z3_max : F64, z4_max : F64 }
	lthr_zone_bounds = |lthr| {
		r = |pct| (lthr * pct).round_to_i64_try().ok_or(0).to_f64()
		{ z1_max: r(0.85), z2_max: r(0.89), z3_max: r(0.94), z4_max: r(0.99) }
	}

	# the standard power-duration ladder (seconds): 5s sprint .. 60min endurance
	power_curve_durations : List(U64)
	power_curve_durations = [5, 15, 30, 60, 300, 600, 1200, 3600]

	# best rolling-mean power at each ladder duration, from a 1 Hz watts stream. A duration
	# longer than the ride yields 0 (best_rolling_mean_1s -> TooShort). Feeds the stored
	# best_<dur>_w columns and, aggregated across activities, the power-duration curve.
	mean_max_curve : List({ t : I64, v : F64 }), List(U64) -> List({ dur_s : U64, watts : F64 })
	mean_max_curve = |watts_1s, durations|
		List.map(
			durations,
			|d| {
				w =
					match best_rolling_mean_1s(watts_1s, d) {
						Ok(v) => v
						Err(_) => 0.0
					}
				{ dur_s: d, watts: w }
			},
		)

	# Both performance models are the SAME line. Power says P(t) = W'/t + CP;
	# speed says S(t) = D'/t + CS. Fit either by least-squares regression of the
	# measured value (y) against 1/duration (x): the slope is the finite capacity
	# spent above the ceiling, the intercept is the sustainable ceiling itself.
	# Only the units differ — joules over watts for power, metres over metres per
	# second for speed — so this is kept as ONE regression rather than two. A
	# twin would let a correction to the refusal rules below land in one copy and
	# silently miss the other, and those refusals are the whole point of it.
	# Needs >= 2 points at distinct durations.
	hyperbolic_fit : List({ dur_s : F64, y : F64 }) -> Try({ intercept : F64, slope : F64, r2 : F64 }, [TooFew])
	hyperbolic_fit = |points| {
		pts = List.keep_if(points, |p| p.dur_s > 0.0 and p.y > 0.0)
		n = List.len(pts)
		if (n < 2)
			Err(TooFew)
		else {
			nf = n.to_f64()
			mx = List.fold(pts, 0.0, |a, p| a + 1.0 / p.dur_s) / nf
			my = List.fold(pts, 0.0, |a, p| a + p.y) / nf
			sxx = List.fold(
				pts,
				0.0,
				|a, p| {
					dx = 1.0 / p.dur_s - mx
					a + dx * dx
				},
			)
			sxy = List.fold(
				pts,
				0.0,
				|a, p| {
					dx = 1.0 / p.dur_s - mx
					dy = p.y - my
					a + dx * dy
				},
			)
			syy = List.fold(
				pts,
				0.0,
				|a, p| {
					dy = p.y - my
					a + dy * dy
				},
			)
			# sxx == 0 means every point is at the same duration — can't fit a line
			if (sxx < 0.0000001)
				Err(TooFew)
			else {
				slope = sxy / sxx
				intercept = my - slope * mx
				# A fit can land on a negative ceiling or capacity (noisy or
				# near-collinear points). Neither is physically meaningful, so refuse
				# rather than hand back a nonsense number the caller has to remember
				# to check.
				# How well the line actually fits, so a caller has ONE number
				# that does not depend on what it is later asked to predict.
				# Without it the only quality signal is the point COUNT, which
				# is 3 for a good fit and 3 for a degenerate one. Note r2 is 1
				# by construction at two points -- there the count is the
				# signal and this carries no information.
				r2 = if (syy < 0.0000001) 0.0 else (sxy * sxy) / (sxx * syy)
				if (intercept <= 0.0 or slope <= 0.0) Err(TooFew) else Ok({ intercept, slope, r2 })
			}
		}
	}

	# Critical Power model: P(t) = W'/t + CP. Pass the mid-range bests (~2-20 min)
	# where the 2-parameter model holds. CP is the sustainable aerobic ceiling in
	# watts, W' the finite anaerobic work capacity in joules.
	critical_power : List({ dur_s : F64, watts : F64 }) -> Try({ cp : F64, w_prime : F64, r2 : F64 }, [TooFew])
	critical_power = |points|
		match hyperbolic_fit(List.map(points, |p| { dur_s: p.dur_s, y: p.watts })) {
			Ok(f) => Ok({ cp: f.intercept, w_prime: f.slope, r2: f.r2 })
			Err(e) => Err(e)
		}

	# Critical Speed model: S(t) = D'/t + CS — the pace-sport twin of critical
	# power. CS is the sustainable speed in METRES PER SECOND, D' the finite
	# distance capacity above it in METRES (the running analog of W', and the reason
	# the slope is a distance here and an energy there).
	#
	# Feed this a GRADE-ADJUSTED speed curve. Raw speed makes a hilly interval look
	# slower than an identical effort on the flat, which drags CS down for exactly
	# the athletes whose terrain varies most; GAS is what makes the ladder's points
	# comparable to each other. That choice is stated here rather than left to be
	# inferred from whichever field the caller happened to pass.
	critical_speed : List({ dur_s : F64, speed : F64 }) -> Try({ cs : F64, d_prime : F64, r2 : F64 }, [TooFew])
	critical_speed = |points|
		match hyperbolic_fit(List.map(points, |p| { dur_s: p.dur_s, y: p.speed })) {
			Ok(f) => Ok({ cs: f.intercept, d_prime: f.slope, r2: f.r2 })
			Err(e) => Err(e)
		}

	# ── a fit stands on a hard effort ──────────────────────────────────
	# The critical power and critical speed models describe MAXIMAL efforts:
	# P(t) = W'/t + CP is the most an athlete can hold for t. Submaximal bests
	# fit the same line, often with a high r², and then describe the efforts
	# rather than the athlete: an easy rider's 5-, 10- and 20-minute bests sit
	# within a few watts of each other, and the line through them puts CP at
	# her easy power with a W' near zero. A best's power or speed cannot say
	# whether it was maximal; the heart rate its session recorded can, by the
	# judgement a derived threshold stands on (ADR 0024): a session is hard
	# when its best 20 minutes held effort_hard_s or more of heart rate above
	# the Z3 ceiling. A session marked as a test (ADR 0020) is the athlete's
	# statement that it was all-out, and counts as hard. A session without a
	# heart rate is never judged hard, so without one only a marked test
	# qualifies: a flat line through unjudged bests is no model of anyone.
	#
	# A rung of the fit (one of its durations) qualifies when a session that
	# carries a best at that rung is hard or marked. A qualifying rung's value
	# is the MAX over every best at it: a best held above a hard one's power is
	# evidence of a higher limit, never of a lower one. Only qualifying rungs
	# are fitted, and how well a line fits them never qualifies one.
	#
	# The judgement is the session's, over its best 20 minutes, so a hard
	# session's shorter bests qualify with it even where they are a stretch of
	# its longer effort rather than efforts of their own. Such bests sit on a
	# near-flat line, and the fit they give is refused by its capacity (Fit).
	#
	# The SQL condition, inside an aggregate over a window's sessions, under
	# which one rung qualifies: `carries` says the row carries a best at the
	# rung, `hard` that its session is hard or marked.
	fit_evidence_sql : Str, Str -> Str
	fit_evidence_sql = |carries, hard|
		"(SUM(CASE WHEN ${carries} AND ${hard} THEN 1 ELSE 0 END) > 0)"

	# The hyperbolic fit over a ladder's rungs, from the qualifying ones alone,
	# kept only when `usable` accepts its ceiling and capacity (the intercept
	# and the slope: CP and W', or CS and D', by the rule in core Fit) and no
	# qualifying best sits above its curve (core Fit.contradiction).
	# `available` counts the rungs with a best, `qualified`
	# those that qualify, and `over_dur_s` and `over` name the best a
	# `contradicted` fit sits under and by how much (0 otherwise). `status`
	# says which:
	#   fitted          two or more rungs qualify and the hyperbola through
	#                   them has a positive ceiling, a usable capacity and
	#                   every best on or under it
	#   too_few_bests   fewer than two rungs carry a best
	#   no_hard_effort  two or more carry one and fewer than two qualify
	#   inconsistent    two or more qualify and no physical hyperbola fits
	#                   them (a longer best at or above a shorter one)
	#   implausible     the hyperbola through them leaves a capacity no
	#                   athlete holds, so they are not all maximal efforts
	#   contradicted    its capacity is plausible and a best sits above its
	#                   curve, which the best outlasts
	# Every status but `fitted` leaves the ceiling, capacity and r² at 0.
	gated_fit : List({ dur_s : F64, y : F64, qualified : Bool }), (F64, F64 -> Bool) -> { intercept : F64, slope : F64, r2 : F64, available : I64, qualified : I64, status : Str, over_dur_s : F64, over : F64 }
	gated_fit = |rungs, usable| {
		avail = List.keep_if(rungs, |r| r.dur_s > 0.0 and r.y > 0.0)
		q = List.keep_if(avail, |r| r.qualified)
		na = (List.len(avail)).to_i64_wrap()
		nq = (List.len(q)).to_i64_wrap()
		absent = |status| { intercept: 0.0, slope: 0.0, r2: 0.0, available: na, qualified: nq, status, over_dur_s: 0.0, over: 0.0 }
		if na < 2 {
			absent("too_few_bests")
		} else if nq < 2 {
			absent("no_hard_effort")
		} else {
			pts = List.map(q, |r| { dur_s: r.dur_s, y: r.y })
			match hyperbolic_fit(pts) {
				Ok(f) =>
					if !(usable(f.intercept, f.slope)) {
						absent("implausible")
					} else {
						match Fit.contradiction(f.intercept, f.slope, pts) {
							Ok(c) => { ..absent("contradicted"), over_dur_s: c.dur_s, over: c.over }
							Err(_) => { intercept: f.intercept, slope: f.slope, r2: f.r2, available: na, qualified: nq, status: "fitted", over_dur_s: 0.0, over: 0.0 }
						}
					}
				Err(_) => absent("inconsistent")
			}
		}
	}

	expect {
		# an easy rider's bests fit a line almost exactly, and none qualifies:
		# no fit, however well the line would fit them
		easy = gated_fit([{ dur_s: 300.0, y: 96.0, qualified: Bool.False }, { dur_s: 600.0, y: 95.0, qualified: Bool.False }, { dur_s: 1200.0, y: 94.5, qualified: Bool.False }], |_, w| Fit.usable_power(w))
		easy.status == "no_hard_effort" and easy.intercept == 0.0 and easy.slope == 0.0 and easy.r2 == 0.0 and easy.available == 3 and easy.qualified == 0
	}

	expect {
		# a shaped curve recovers CP 250 W and W' 20 kJ from its qualifying
		# rungs alone, leaving out the one that does not qualify
		shaped = gated_fit([{ dur_s: 300.0, y: 316.6667, qualified: Bool.True }, { dur_s: 600.0, y: 150.0, qualified: Bool.False }, { dur_s: 1200.0, y: 266.6667, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		shaped.status == "fitted" and (shaped.intercept - 250.0).abs() < 0.1 and (shaped.slope - 20000.0).abs() < 1.0 and shaped.available == 3 and shaped.qualified == 2
	}

	expect {
		# one qualifying rung is too few to fit; one best on record is too few
		# to ask; qualifying bests that rise with duration do not fit
		one_q = gated_fit([{ dur_s: 300.0, y: 300.0, qualified: Bool.True }, { dur_s: 1200.0, y: 250.0, qualified: Bool.False }], |_, w| Fit.usable_power(w))
		one_best = gated_fit([{ dur_s: 300.0, y: 300.0, qualified: Bool.True }, { dur_s: 1200.0, y: 0.0, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		rising = gated_fit([{ dur_s: 300.0, y: 200.0, qualified: Bool.True }, { dur_s: 1200.0, y: 300.0, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		one_q.status == "no_hard_effort" and one_best.status == "too_few_bests" and one_best.available == 1 and rising.status == "inconsistent" and rising.intercept == 0.0
	}

	expect {
		# a threshold ride's own 5- and 10-minute bests, every rung qualified by
		# its one hard session, sit on a near-flat line: the fit's W' of 3 kJ
		# is refused, so no model spends it
		flat = gated_fit([{ dur_s: 300.0, y: 262.0, qualified: Bool.True }, { dur_s: 600.0, y: 260.0, qualified: Bool.True }, { dur_s: 1200.0, y: 254.0, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		flat.status == "implausible" and flat.intercept == 0.0 and flat.slope == 0.0 and flat.qualified == 3
	}

	expect {
		# an all-out 5 minutes beside two submaximal longer bests, 340, 256 and
		# 255 W, fit CP 213 W with a plausible W' of 36 kJ and r² 0.9, and the
		# 20-minute best sits 5% above that curve: refused, naming that best
		mixed = gated_fit([{ dur_s: 300.0, y: 340.0, qualified: Bool.True }, { dur_s: 600.0, y: 256.0, qualified: Bool.True }, { dur_s: 1200.0, y: 255.0, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		mixed.status == "contradicted" and mixed.intercept == 0.0 and mixed.over_dur_s == 1200.0 and mixed.over > 0.04 and mixed.over < 0.06
	}

	expect {
		# all-out bests on a CP 250 W, W' 20 kJ curve, each off it by 2% (low,
		# high, low), leave the 10-minute one 2.6% above the line through them:
		# inside the tolerance, so the fit stands
		cp = |t| 250.0 + 20000.0 / t
		noisy = gated_fit([{ dur_s: 300.0, y: cp(300.0) * 0.98, qualified: Bool.True }, { dur_s: 600.0, y: cp(600.0) * 1.02, qualified: Bool.True }, { dur_s: 1200.0, y: cp(1200.0) * 0.98, qualified: Bool.True }], |_, w| Fit.usable_power(w))
		noisy.status == "fitted" and (noisy.intercept - 250.7).abs() < 0.1
	}

	# e^(-x) for x >= 0. There is no `.exp()` on this compiler — the method
	# does not exist on F64 at all, so the CTL/ATL constants above are literals
	# — but `.pow()` does exist and is correct to full double precision, which
	# is what W' balance needs (tau varies with how far below CP each sample
	# sits, so no lookup table covers the range).
	# Negative input would be e^(+x); callers pass magnitudes, and the guard
	# keeps a sign slip from silently returning a plausible number.
	exp_neg : F64 -> F64
	exp_neg = |x|
		if (x < 0.0) 1.0 else e_const.pow(0.0 - x)

	e_const : F64
	e_const = 2.718281828459045

	# ── spending the CP and CS models ───────────────────────────────────
	#
	# Time to exhaustion ABOVE the ceiling of a two-parameter hyperbolic model:
	# the finite capacity (W' in joules, D' in metres) drains at the excess
	# over the ceiling (CP in watts, CS in m/s), so it lasts capacity / excess
	# seconds. P(t) = W'/t + CP and S(t) = D'/t + CS are the same hyperbola
	# with different units, so one function answers both and two honest
	# refusals hold for both:
	#   - at or below the ceiling the model divides by zero or goes negative,
	#     which reads as "forever". The model believes that; bodies do not.
	#   - the 2-parameter model is only meaningful over roughly 2-20 minutes.
	#     Outside that it overshoots badly (anaerobic capacity dominates below,
	#     unmodelled fatigue above), so a result outside the window is returned
	#     as OutsideModel WITH the number, letting a caller show it labelled
	#     rather than silently trusting it.
	hyperbolic_hold : F64, F64, F64 -> [Seconds(F64), OutsideModel(F64), Below]
	hyperbolic_hold = |ceiling, capacity, target| {
		over = target - ceiling
		if over <= 0.0 {
			Below
		} else {
			t = capacity / over
			if (t < 120.0 or t > 1200.0) OutsideModel(t) else Seconds(t)
		}
	}

	time_to_exhaustion : { cp : F64, w_prime : F64 }, F64 -> [Seconds(F64), OutsideModel(F64), BelowCp]
	time_to_exhaustion = |fit, watts|
		match hyperbolic_hold(fit.cp, fit.w_prime, watts) {
			Seconds(t) => Seconds(t)
			OutsideModel(t) => OutsideModel(t)
			Below => BelowCp
		}

	# the critical-speed twin: a target speed in m/s against CS and D'
	time_to_exhaustion_speed : { cs : F64, d_prime : F64 }, F64 -> [Seconds(F64), OutsideModel(F64), BelowCs]
	time_to_exhaustion_speed = |fit, speed|
		match hyperbolic_hold(fit.cs, fit.d_prime, speed) {
			Seconds(t) => Seconds(t)
			OutsideModel(t) => OutsideModel(t)
			Below => BelowCs
		}

	# The longest of a fit's own points held at or above a target, or a zero
	# point when none was. These are the bests the fit was built from, so a
	# prediction shorter than the point returned is refuted by its own inputs.
	longest_at_or_above : List({ dur_s : F64, value : F64 }), F64 -> { dur_s : F64, value : F64 }
	longest_at_or_above = |points, target|
		List.fold(
			List.keep_if(points, |p| p.value >= target),
			{ dur_s: 0.0, value: 0.0 },
			|acc, p| if (p.dur_s > acc.dur_s) p else acc,
		)

	# A pace the athlete names, `m:ss/<unit>` in one of the units a pace target
	# is written in (`4:10/km`, `6:45/mi`, `1:40/100m`, `1:55/500m`, the unit in
	# any case), as the speed in m/s the critical-speed model reads. The same
	# bounds as a pace target: under 10 s or over an hour per unit is a typo,
	# not a pace.
	parse_pace : Str -> Try({ pace_s : F64, unit : Str, speed : F64 }, [BadPace])
	parse_pace = |lit|
		match Str.split_first(Str.trim(lit), "/") {
			Err(_) => Err(BadPace)
			Ok({ before: pace_str, after: unit_s }) => {
				unit = "/${Str.with_ascii_lowercased(unit_s)}"
				m = pace_unit_m(unit)
				match mmss_seconds(pace_str) {
					Ok(s) =>
						if m <= 0.0 or s < 10 or s > 3600 {
							Err(BadPace)
						} else {
							Ok({ pace_s: (s).to_f64(), unit, speed: m / (s).to_f64() })
						}
					Err(_) => Err(BadPace)
				}
			}
		}

	# W' balance through a ride: what is left of the anaerobic capacity at each
	# moment. Above CP it drains at (P - CP); below CP it reconstitutes toward
	# full, exponentially, with a time constant that depends on HOW far below CP
	# the athlete is — recovery at 100 W under CP is much faster than at 10 W
	# under it. This is the Skiba 2012 INTEGRAL form, evaluated as an
	# exponential recurrence. It is NOT the Froncioni/Skiba differential form,
	# which carries no tau and reconstitutes nothing at exactly CP — the two
	# can land far apart on a real session, so the name is load-bearing.
	# Tau follows Skiba's fit, 546*e^(-0.01*DCP) + 316, computed from the
	# INSTANTANEOUS sub-CP deficit per sample rather than Skiba's ride-mean,
	# a variant that moves W' by a few percent on real data.
	#
	# Returns the balance AFTER each sample, so the minimum over the list is the
	# deepest the athlete went. Pauses are bridged at max_sample_gap_s like
	# everywhere else — an unrecorded hour is not an hour of recovery.
	w_prime_balance : List({ t : I64, v : F64 }), { cp : F64, w_prime : F64 } -> List(F64)
	w_prime_balance = |pairs, fit|
		(
			List.fold(
				pairs,
				{ bal: fit.w_prime, prev_t: Err({}), out: [] },
				|acc, p| {
					dt =
						match acc.prev_t {
							Ok(pt) => {
								raw = p.t - pt
								if (raw > max_sample_gap_s) max_sample_gap_s else if (raw < 0) 0 else raw
							}
							Err(_) => 0
						}
					dtf = (dt).to_f64()
					over = p.v - fit.cp
					next =
						if over > 0.0 {
							# NOT floored at zero. A balance that goes negative is the
							# model telling you it does not fit this rider — clamping
							# converts "the CP fit is wrong" into the entirely plausible
							# "you emptied the tank and got some back", and because
							# clamping resets the deficit, everything AFTER the first
							# clamp is wrong too, not just the minimum. GoldenCheetah and the Skiba/Froncioni literature
							# both let it go negative for exactly this reason.
							acc.bal - over * dtf
						} else {
							# DCP is how far below CP this sample sits; deeper recovery
							# refills faster, which is what the exponent encodes
							dcp = fit.cp - p.v
							tau = 546.0 * exp_neg(0.01 * dcp) + 316.0
							deficit = fit.w_prime - acc.bal
							acc.bal + deficit * (1.0 - exp_neg(dtf / tau))
						}
					# The clock never runs backwards. A stamp EARLIER than the last
					# one charges dt = 0 above, but advancing prev_t to it would then
					# re-charge the span up to the next stamp — t = 0,10,5,20 would bill
					# 25s of drain across a 20s window. Callers resample sorted, so
					# this guard is the function's own.
					latest = match acc.prev_t {
						Ok(pt) => if (p.t > pt) p.t else pt
						Err(_) => p.t
					}
					{ bal: next, prev_t: Ok(latest), out: List.append(acc.out, next) }
				},
			)
		).out

	# ── power zones: the shared table in core.Units, so the CLI and the
	# window draw the same edges
	power_zones : F64 -> List({ z : Str, name : Str, lo_w : F64, hi_w : F64 })
	power_zones = |ftp| Units.power_zones(ftp)

	# ── trend of a chronological series (for "am I improving?" verdicts) ─
	# average of the first third vs the last third (k = max(1, n/3) points each end),
	# so one outlier day doesn't decide the verdict. Empty -> zeros.
	trend_ends : List(F64) -> { early : F64, late : F64 }
	trend_ends = |xs| {
		n = List.len(xs)
		if n == 0 {
			{ early: 0.0, late: 0.0 }
		} else {
			k = (n // 3).max(1)
			{ early: mean(List.take_first(xs, k)), late: mean(List.take_last(xs, k)) }
		}
	}

	# mean of a float list; 0.0 on empty
	mean : List(F64) -> F64
	mean = |ys| if (List.is_empty(ys)) 0.0 else List.sum(ys) / List.len(ys).to_f64()

	# Percent change from -> to. A non-positive `from` means there is NOTHING to measure
	# against, which is a different fact from "measured, and it did not change" — 0.0
	# for both would make a first-ever week read as "load steady (0%)". The Try makes the
	# caller say which one it means.
	pct_change : F64, F64 -> Try(F64, [NoBaseline])
	pct_change = |from, to| if (from > 0.0) Ok((to - from) / from * 100.0) else Err(NoBaseline)

	# scale a value in [lo, hi] to 1..blocks bar segments (lo -> 1, hi -> blocks);
	# degenerate range -> full bar
	scale_to_blocks : F64, F64, F64, U64 -> U64
	scale_to_blocks = |value, lo, hi, blocks|
		if (hi - lo).abs() < 0.001 {
			blocks
		} else {
			1 + ((value - lo) / (hi - lo) * (blocks - 1).to_f64()).round_to_u64_try().ok_or(0)
		}

	# ── repeated-workout progress (the `progress` command's business rules) ─
	# `id` is carried for ONE reason: so `progress` can name the row when it refuses an
	# unreadable date. It lives on the row rather than in a second guard query
	# because the guard's domain has to BE the consumer's domain, not merely match it.
	ProgressRow : { name : Str, date : Str, sport : Str, distance_m : F64, moving_time : I64, np_w : F64, avg_hr : F64, avg_hr_scored : F64, rpe : F64, output_kj : F64, tss : F64, np_source : Str, decoupling_pct : F64, decoupling_known : Bool, id : I64 }

	# split rows (already sorted by name) into per-workout runs
	group_progress : List(ProgressRow) -> List({ name : Str, rows : List(ProgressRow) })
	group_progress = |rows|
		List.fold(
			rows,
			[],
			|acc, r|
				match List.last(acc) {
					Ok(g) if g.name == r.name =>
						List.set(acc, List.len(acc) - 1, { name: g.name, rows: List.append(g.rows, r) }).ok_or(acc)

					_ => List.append(acc, { name: r.name, rows: [r] })
				},
		)

	# which comparison a group's anchor (the instance on the asked date) supports:
	# exact-named workouts compare every instance; auto-named sessions ("Morning Ride")
	# are different routes under one name, so only sessions within ±10% of the anchor's
	# distance compare — and with no distance recorded, only the anchor itself shows.
	# Groups whose anchor isn't on the asked date drop entirely.
	# `total` is the group's size BEFORE truncation: every row this function drops is
	# invisible downstream, so the hidden count must be carried, not recomputed.
	# `scope_why` travels WITH the truncation; empty means "this kind cannot withhold
	# rows", and the caller only reads it when it measured a drop.
	anchor_filter : { name : Str, rows : List(ProgressRow) }, Str -> Try({ name : Str, kind : [Exact, SimilarDistance(F64), LoneNoDistance], rows : List(ProgressRow), total : U64, scope_why : Str }, [NoAnchor])
	anchor_filter = |g, date|
		match List.find_first(g.rows, |r| r.date == date) {
			Err(_) => Err(NoAnchor)
			Ok(anchor) => {
				total = List.len(g.rows)
				if !(is_auto_name(g.name)) {
					Ok({ name: g.name, kind: Exact, rows: g.rows, total, scope_why: "" })
				} else if anchor.distance_m <= 0.0 {
					Ok({ name: g.name, kind: LoneNoDistance, rows: [anchor], total, scope_why: "this session recorded no distance, so none could be matched to it" })
				} else {
					kept = List.keep_if(g.rows, |r| (r.distance_m - anchor.distance_m).abs() <= anchor.distance_m * 0.10)
					Ok({ name: g.name, kind: SimilarDistance(anchor.distance_m), rows: kept, total, scope_why: "a different distance for this workout" })
				}
			}
		}

	# confidence tiers (high = measured power OR distance-measured pace, medium = HR/RPE,
	# low = relative_effort, the athlete's own median (imputed) or an unrated lift's heart
	# rate scaled by the athlete's ratings (calibrated_hr), none = unscored) are derived
	# from load_model at READ time in the doctor query (see the CASE there). Not stored —
	# it's a pure function of a column that already exists, so a column would be redundant
	# denormalization.

	# Parse a POSIX `date +%z` offset ("+HHMM" / "-HHMM", ASCII digits) into signed
	# minutes east of UTC: "-0500" -> -300, "+0530" -> 330. Used to turn a system
	# timezone into the current civil-day offset (DST-correct for today).
	parse_utc_offset : Str -> Try(I64, [BadOffset])
	parse_utc_offset = |raw|
		match Str.trim(raw).to_utf8() {
			[sign, h1, h2, m1, m2] => {
				digit = |b| if (b >= 48 and b <= 57) Ok(b.to_i64() - 48) else Err(BadOffset)
				hh = (digit(h1)? * 10) + digit(h2)?
				mm = (digit(m1)? * 10) + digit(m2)?
				mag = (hh * 60) + mm
				if sign == 45 {
					Ok(-mag)
				} else if sign == 43 {
					Ok(mag)
				} else {
					Err(BadOffset)
				}
			}
			_ => Err(BadOffset)
		}

	# ── progress lens: which "am I improving?" metric fits this workout ──
	# Power sports compare Efficiency Factor; distance sports without power compare
	# aerobic efficiency (speed per heartbeat); rated sessions (strength/HIIT/yoga)
	# compare RPE — and for a FIXED workout, a dropping RPE means you adapted, so
	# that lens is lower-is-better. Chosen by what data the group actually carries.
	Lens : [Ef, SpeedHr, Rpe]

	# The load_model names analyze writes, grouped three ways from one set of
	# lists. By confidence: high is measured power, or pace against a threshold
	# derived from measured speed (rtss), or an erg's pace scored as the
	# Concept2 watts its monitor restates from the flywheel's measured power
	# (erg_load_model); medium is heart rate or a session rating; low is
	# relative effort, Strava's opaque estimate, the fill from the athlete's
	# own median for the sport (imputed_load_model), an unrated lift's heart
	# rate scaled by the athlete's own ratings (calibrated_load_model), and an
	# erg row's watts scored against an FTP read on another scale
	# (erg_unverified_load_model). By unit: the power, pace and heart-rate
	# rungs score in TSS, and a rating, relative effort, the fill, the
	# calibration or an unverified erg row scores load that is only
	# TSS-commensurate. By source: every name but the fill's reads something
	# the session itself recorded (recorded_load_models); the calibration
	# reads the session's heart rate.
	high_load_models : List(Str)
	high_load_models = ["power_stream", "weighted_watts", "avg_watts", "rtss", erg_load_model]

	# the pace rung's name for an erg scored as Concept2 watts (Sports.erg_paced)
	erg_load_model : Str
	erg_load_model = "erg_pace"

	# the label of an erg row scored on its own watts against an FTP read on
	# another scale, before the athlete's erg scale is known (erg_kind)
	erg_unverified_load_model : Str
	erg_unverified_load_model = "erg_unverified"

	hr_load_models : List(Str)
	hr_load_models = ["hr_zones", "hr_avg"]

	medium_load_models : List(Str)
	medium_load_models = List.concat(hr_load_models, ["session_rpe"])

	imputed_load_model : Str
	imputed_load_model = "imputed"

	low_load_models : List(Str)
	low_load_models = ["relative_effort", imputed_load_model, calibrated_load_model, erg_unverified_load_model]

	recorded_load_models : List(Str)
	recorded_load_models = List.concat(List.concat(high_load_models, medium_load_models), ["relative_effort", calibrated_load_model, erg_unverified_load_model])

	tss_load_models : List(Str)
	tss_load_models = List.concat(high_load_models, hr_load_models)

	# ── the fill: a session with no signal, at the athlete's own median ──
	# One scored session as the fill reads it: `at` is its start in seconds
	# (`dated` false when the start does not read as a time), so "before" and
	# the window are exact to the second; `moving_s` is its moving time, and
	# `load`, `model` and `np_source` are what analyze stored for it ("" when
	# no power rung read a power number).
	FillRow : { id : I64, sport : Str, at : I64, dated : Bool, moving_s : I64, load : F64, model : Str, np_source : Str }

	# the days before a session whose measured sessions its median reads
	fill_window_days : I64
	fill_window_days = 90

	# the fewest measured sessions in the window that a median is read from
	fill_min_sessions : U64
	fill_min_sessions = 5

	# A session the fill decides: the ladder found no power, heart rate,
	# rating or relative effort on it (`none` with no power number), or the
	# fill scored it before. Anything the session recorded wins the ladder,
	# so a session that gains one leaves this set when analyze rescores it.
	fill_open : FillRow -> Bool
	fill_open = |r| (r.model == "none" or r.model == imputed_load_model) and Str.is_empty(r.np_source)

	## The load of an open session (fill_open) in a sport with no pace rung
	## (Sports.speed_scores): the median load per hour of the athlete's
	## sessions of the same sport type scored by a rung that read something
	## they recorded (recorded_load_models), that started in the
	## fill_window_days before it, times its moving time. Fewer than
	## fill_min_sessions such sessions, a sport scored on speed, an empty
	## sport type, an undated session or no moving time is Unfilled. A filled
	## session is never a measured one, so one fill never feeds another.
	fill_load : List(FillRow), FillRow -> [Filled(F64), Unfilled]
	fill_load = |rows, s| {
		if Str.is_empty(s.sport) or Sports.speed_scores(s.sport) or s.moving_s <= 0 or !(s.dated) {
			Unfilled
		} else {
			from = s.at - fill_window_days * 86400
			rates = List.keep_oks(
				rows,
				|m|
					if m.sport == s.sport and m.dated and m.at < s.at and m.at >= from and m.moving_s > 0 and List.contains(recorded_load_models, m.model) {
						Ok(m.load * 3600.0 / (m.moving_s).to_f64())
					} else {
						Err({})
					},
			)
			if List.len(rates) < fill_min_sessions {
				Unfilled
			} else {
				Filled(median_of(rates) * (s.moving_s).to_f64() / 3600.0)
			}
		}
	}

	## The writes that bring every open session to what the fill says of it
	## now: the filled load under imputed_load_model, or an unscored 0 under
	## `none`. A session already holding that load and model is left out, and
	## a session that is not open is never written.
	fill_writes : List(FillRow) -> List({ id : I64, load : F64, model : Str })
	fill_writes = |rows|
		List.keep_oks(
			rows,
			|r|
				if fill_open(r) {
					want =
						match fill_load(rows, r) {
							Filled(t) => { id: r.id, load: t, model: imputed_load_model }
							Unfilled => { id: r.id, load: 0.0, model: "none" }
						}
					if (want.model == r.model and (want.load - r.load).abs() < 0.000001) Err({}) else Ok(want)
				} else {
					Err({})
				},
		)

	# ── the calibration: an unrated lift's heart rate, on its rating's scale ──
	# One session as the calibration reads it: `sport` is its sport type, `at`
	# its start in seconds (`dated` false when the start does not read as a
	# time), `moving_s` its moving time, `load` and `model` what analyze
	# stored for it, `hr_load` its heart-rate rung's load (0 without usable
	# heart rate) and `zone_s` the heart-rate seconds it attributed to zones,
	# which names that rung (hr_rung_model).
	CalRow : { id : I64, sport : Str, at : I64, dated : Bool, moving_s : I64, load : F64, model : Str, hr_load : F64, zone_s : I64 }

	calibrated_load_model : Str
	calibrated_load_model = "calibrated_hr"

	# the most rated sessions with heart rate, nearest in date, that a ratio
	# is read from
	calibration_nearest : U64
	calibration_nearest = 20

	# the fewest rated sessions with heart rate that a ratio is read from
	calibration_min_sessions : U64
	calibration_min_sessions = 5

	# A session the calibration decides: a strength-class one (Sports.class)
	# with heart rate that the heart-rate rung scored, or that the calibration
	# did. Such a session reaches the heart-rate rung only without a rating,
	# since the class puts session-RPE above it, so a rating takes the session
	# out of this set when analyze rescores it.
	calibration_open : CalRow -> Bool
	calibration_open = |r| Sports.class(r.sport) == StrengthLike and (List.contains(hr_load_models, r.model) or r.model == calibrated_load_model) and r.hr_load > 0.0

	## The ratio an open session's heart-rate load is scaled by: the median of
	## (session-RPE load / heart-rate load) over the calibration_nearest
	## sessions of its sport family (Sports.canonical) that the athlete rated,
	## that carry heart rate and that have a moving time, nearest to it in
	## start time, earlier or later. Of two at the same distance the earlier
	## comes first, and of two that started in the same second the lower id,
	## so the choice is the same in any order. A rated session with no moving
	## time scores no load, so it is no evidence of the ratio. Fewer than
	## calibration_min_sessions such sessions, an empty sport type or an
	## undated session is Uncalibrated. A calibrated session is never a rated
	## one, so one calibration never feeds another.
	calibration_ratio : List(CalRow), CalRow -> [Ratio(F64), Uncalibrated]
	calibration_ratio = |rows, s| {
		if Str.is_empty(s.sport) or !(s.dated) {
			Uncalibrated
		} else {
			family = Sports.canonical(s.sport)
			nearer = |a, b| a.d < b.d or (a.d == b.d and (a.at < b.at or (a.at == b.at and a.id < b.id)))
			# the nearest so far, nearest first, never longer than
			# calibration_nearest: each candidate goes in after every one
			# nearer than it
			nearest = List.fold(
				rows,
				[],
				|best, m|
					if Sports.canonical(m.sport) == family and m.dated and m.moving_s > 0 and m.model == "session_rpe" and m.hr_load > 0.0 {
						c = { d: (m.at - s.at).abs(), at: m.at, id: m.id, k: m.load / m.hr_load }
						full = List.len(best) >= calibration_nearest
						beaten =
							match List.last(best) {
								Ok(l) => full and !(nearer(c, l))
								Err(_) => False
							}
						if beaten {
							best
						} else {
							List.take_first(List.join([List.keep_if(best, |b| nearer(b, c)), [c], List.drop_if(best, |b| nearer(b, c))]), calibration_nearest)
						}
					} else {
						best
					},
			)
			if (List.len(nearest) < calibration_min_sessions) Uncalibrated else Ratio(median_of(List.map(nearest, |n| n.k)))
		}
	}

	## The writes that bring every open session (calibration_open) to what the
	## calibration says of it now: its heart-rate load times the ratio under
	## calibrated_load_model, or its heart-rate load under its heart-rate rung
	## when there is no ratio. A session already holding that load and model
	## is left out, and a session that is not open is never written.
	calibration_writes : List(CalRow) -> List({ id : I64, load : F64, model : Str })
	calibration_writes = |rows|
		List.keep_oks(
			rows,
			|r|
				if calibration_open(r) {
					want =
						match calibration_ratio(rows, r) {
							Ratio(k) => { id: r.id, load: r.hr_load * k, model: calibrated_load_model }
							Uncalibrated => { id: r.id, load: r.hr_load, model: hr_rung_model(r.zone_s) }
						}
					if (want.model == r.model and (want.load - r.load).abs() < 0.000001) Err({}) else Ok(want)
				} else {
					Err({})
				},
		)

	# a list of names as the body of a SQL `IN (...)`, each single-quoted
	sql_names : List(Str) -> Str
	sql_names = |names| Str.join_with(List.map(names, |n| "'${n}'"), ",")

	# Which power rungs put a NORMALIZED power number in the np_w column, by the
	# rung's name as tss_ladder reports it in `np_source`. Our own power_stream NP and
	# Strava's weighted_avg_watts are the same quantity computed the same way, so they
	# are comparable. Plain avg_watts is NOT — it is a different metric wearing the
	# same column, and trending it against NP invents an improvement. The source of
	# the power number, not the rung that scored the load: a session whose family has
	# no threshold scores its load by heart rate and still carries a measured NP.
	np_like : Str -> Bool
	np_like = |np_source| np_source == "power_stream" or np_source == "weighted_watts"

	lens_score : Lens, ProgressRow -> Try(F64, [Unscorable])
	lens_score = |lens, r|
		match lens {
			# `valid_hr`, not `avg_hr > 0.0`: a rowing session storing 18.0 or 31.3 bpm
			# would score "improving (221%)" or "88% below your best" against sessions sitting
			# near 0.85. Both HR lenses, not just EF — speed/HR divides by
			# the same number.
			#
			# EF is NP-per-heartbeat, so it is only comparable when np_w really IS normalized
			# power (`np_like`): a row scored from plain avg_watts would put avg-watts-per-beat
			# on the same trend line and invent an improvement.
			#
			# `avg_hr_scored`, not `avg_hr`: the stream's in-band mean when a usable
			# stream exists, since a stored average can be plausible and still wrong (computed
			# through dropout). SCORING only — `avg_hr` stays what the tables and JSON print.
			Ef =>
				if r.np_w > 0.0 and valid_hr(r.avg_hr_scored) and np_like(r.np_source) {
					Ok(r.np_w / r.avg_hr_scored)
				} else {
					Err(Unscorable)
				}
			SpeedHr =>
				if r.distance_m > 0.0 and valid_hr(r.avg_hr_scored) and r.moving_time > 0 {
					Ok((r.distance_m / r.moving_time.to_f64() * 60.0) / r.avg_hr_scored)
				} else {
					Err(Unscorable)
				}

			Rpe => if (r.rpe > 0.0) Ok(r.rpe) else Err(Unscorable)
		}

	# RPE is the only lens where a lower number is the better result
	lens_higher_better : Lens -> Bool
	lens_higher_better = |lens|
		match lens {
			Rpe => False
			_ => True
		}

	# a lens fits the group when at least one row can be scored through it
	lens_scorable : Lens, List(ProgressRow) -> Bool
	lens_scorable = |lens, rows| List.any(rows, |r| lens_score(lens, r).is_ok())

	# pick the richest lens the group can actually compute (power > speed/HR > RPE)
	progress_lens : List(ProgressRow) -> [Ef, SpeedHr, Rpe, Unscorable]
	progress_lens = |rows|
		if lens_scorable(Ef, rows) {
			Ef
		} else if lens_scorable(SpeedHr, rows) {
			SpeedHr
		} else if lens_scorable(Rpe, rows) {
			Rpe
		} else {
			Unscorable
		}

	# ── Strava bulk-export date parsing ─────────────────────────────────
	# activities.csv dates look like "Feb 17, 2022, 12:18:26 PM" (English-language
	# exports only — that's a documented Strava export caveat, not ours).
	export_date_to_iso : Str -> Try(Str, [BadExportDate])
	export_date_to_iso = |raw|
		match Str.split_on(Str.trim(raw), ", ") {
			[month_day, year, clock] =>
				match (Str.split_on(month_day, " "), Str.split_on(clock, " ")) {
					([mon, day], [hms, ampm]) => {
						month = month_num(mon)?
						day_n = Try.map_err(Metrics.arg_u64(day), |_| BadExportDate)?
						hour24 = hour_24(hms, ampm)?
						rest =
							match Str.split_on(hms, ":") {
								[_, mi, se] => {
									mi_n = Try.map_err(Metrics.arg_u64(mi), |_| BadExportDate)?
									se_n = Try.map_err(Metrics.arg_u64(se), |_| BadExportDate)?
									if mi_n > 59 or se_n > 59 {
										Err(BadExportDate)
									} else {
										Ok("${pad2(mi_n.to_i64_wrap())}:${pad2(se_n.to_i64_wrap())}")
									}
								}
								_ => Err(BadExportDate)
							}
						# EVERY component is range-checked, not just parsed. These are
						# interpolated into start_local verbatim, so a plain-digit but
						# out-of-range part would store a non-canonical date ("Jul 100"
						# as 2025-07-100, "25:00:00 PM" as T37) that every later date
						# read refuses.
						# pad2 cannot save a 3-digit day -- it only pads, never truncates.
						year_n = Try.map_err(Metrics.arg_u64(year), |_| BadExportDate)?
						date_part = "${(year_n).to_str()}-${pad2(month.to_i64_wrap())}-${pad2(day_n.to_i64_wrap())}"
						# is_canonical_date rather than a hand-rolled day range: it
						# round-trips through days_to_date_str, so it rejects Feb 30 and
						# every other calendar-invalid day without this function owning a
						# second, divergent definition of what a real date is. The year
						# bound is separate because canonicality accepts year 1000.
						if year_n < 1900 or year_n > 2999 or hour24 > 23 or !(Metrics.is_canonical_date(date_part)) {
							Err(BadExportDate)
						} else {
							Ok("${date_part}T${pad2(hour24.to_i64_wrap())}:${rest?}Z")
						}
					}

					_ => Err(BadExportDate)
				}

			_ => Err(BadExportDate)
		}

	month_num : Str -> Try(U64, [BadExportDate])
	month_num = |m|
		match m {
			"Jan" => Ok(1)
			"Feb" => Ok(2)
			"Mar" => Ok(3)
			"Apr" => Ok(4)
			"May" => Ok(5)
			"Jun" => Ok(6)
			"Jul" => Ok(7)
			"Aug" => Ok(8)
			"Sep" => Ok(9)
			"Oct" => Ok(10)
			"Nov" => Ok(11)
			"Dec" => Ok(12)
			_ => Err(BadExportDate)
		}

	hour_24 : Str, Str -> Try(U64, [BadExportDate])
	hour_24 = |hms, ampm| {
		h =
			match Str.split_on(hms, ":") {
				[hh, _, _] => Try.map_err(Metrics.arg_u64(hh), |_| BadExportDate)
				_ => Err(BadExportDate)
			}
		hour = h?
		# bound BEFORE the +12: an unbounded `hour + 12` overflows U64 on a large
		# plain-digit hour and CRASHES the process, so a single poison row would deny the
		# whole export -- worse than the bad row it was meant to reject.
		if hour > 12 {
			Err(BadExportDate)
		} else {
			match ampm {
				"AM" => Ok(if (hour == 12) 0 else hour)
				"PM" => Ok(if (hour == 12) 12 else hour + 12)
				_ => Err(BadExportDate)
			}
		}
	}

	# ── Strava auto-names ───────────────────────────────────────────────
	# "Morning Ride", "Lunch Gravel Ride", ... are Strava's time-of-day defaults: the
	# same name covers DIFFERENT routes, so name-matching them compares unlike efforts.
	is_auto_name : Str -> Bool
	is_auto_name = |name|
		match Str.split_first(name, " ") {
			Ok({ before, .. }) => List.contains(["Morning", "Lunch", "Afternoon", "Evening", "Night"], before)
			Err(_) => False
		}

	# What a lens REQUIRES, as a sentence, for `Render`'s unscored note. Its own
	# function because the three arms and the singular/plural pair are the rule the
	# e2e checks mutate one at a time. It names what the LENS needs, never which field
	# the row lacks: `lens_score` rejects an EF row for three separate reasons, so
	# reporting every rejection as "no HR" would be false for rows that do carry a
	# heart rate.
	lens_needs : [Ef, SpeedHr, Rpe], Bool -> Str
	lens_needs = |lens, plural| {
		verb = if (plural) "need" else "needs"
		match lens {
			Ef => "${verb} power and HR"
			SpeedHr => "${verb} distance and HR"
			Rpe => "${verb} a rating"
		}
	}

	# ── HR sample validity ──────────────────────────────────────────────
	# Below 35 or above 220 bpm is not physiology, it's a dropped strap / noise.
	valid_hr : F64 -> Bool
	valid_hr = |hr|
		hr >= 35.0 and hr <= 220.0

	# The same bound as SQL, for consumers that decide in the query. Placed HERE, next
	# to the 35/220 literals — a generator in a different file from its numbers is two
	# expressions of one rule wearing a helper's name. Same shape as `date_known_sql_for`
	# and `rankable_sql`, which `Report` binds rather than defines.
	#
	# The CAST is the whole reason this is a function: SQLite sorts a BLOB above every
	# number, so a bare `avg_hr BETWEEN 35 AND 220` is FALSE for a BLOB holding the
	# bytes "100" while every other consumer casts and scores that session at 100 bpm
	# (and `> 0` is TRUE for it, so neither bare form counts that value class right).
	# On a healthy db every avg_hr is REAL or NULL, so the difference only appears when
	# a hand-edit or bad import plants one.
	#
	# Takes the column EXPRESSION, not a name, so callers can pass a subquery alias.
	# (`top hr` still inlines its own copy of the bound in `top_metric` — a second
	# spelling of this rule, the shape the paragraph above warns about.)
	valid_hr_sql : Str -> Str
	valid_hr_sql = |col|
		"CAST(${col} AS REAL) BETWEEN 35 AND 220"

	# ...and the predicate for "the engine can USE a heart rate here" — strictly wider
	# than "is this scalar plausible". Two ways qualify: the SCALAR the EF and speed/HR
	# lenses divide by (`valid_hr_sql` over the scored value), or ZONE SECONDS, which
	# the ladder's `hr_zones` rung turns into load.
	#
	# The zone arm is what keeps `doctor` from contradicting itself: a session scored
	# `hr_zones` — its load computed FROM heart rate — must count as usable HR. The
	# scalar arm can never rescue that population: a stored average is impossible
	# BECAUSE the strap misbehaved, and a misbehaving strap is exactly what fails the
	# stream-span gate on the scored mean, so the fallback is anti-correlated with the
	# rows it was reached for.
	usable_hr_sql : Str, Str -> Str
	usable_hr_sql = |scored_col, zone_total_expr|
		"(${valid_hr_sql(scored_col)} OR ${zone_total_expr} > 0)"

	expect Metrics.valid_hr(140.0)
	expect !(Metrics.valid_hr(18.0)) and !(Metrics.valid_hr(31.3))
	expect !(Metrics.valid_hr(0.0)) and !(Metrics.valid_hr(221.0))
	# the boundary is INCLUSIVE at both ends, which is what separates this from `> 0`
	expect Metrics.valid_hr(35.0) and Metrics.valid_hr(220.0)
	expect !(Metrics.valid_hr(34.9)) and !(Metrics.valid_hr(220.1))
	# the SQL twin carries the same bounds, inclusively, and wraps whatever it is given
	expect Metrics.valid_hr_sql("a.avg_hr") == "CAST(a.avg_hr AS REAL) BETWEEN 35 AND 220"
	expect Metrics.valid_hr_sql("v") == "CAST(v AS REAL) BETWEEN 35 AND 220"
	# the union carries BOTH arms; a version that dropped the zone half would still read as a
	# sensible predicate, which is why it is pinned textually rather than by shape
	expect Metrics.usable_hr_sql("s", "z") == "(CAST(s AS REAL) BETWEEN 35 AND 220 OR z > 0)"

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
		clean_hr = List.keep_if(hr, |p| valid_hr(p.v))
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

	# ── power sample validity ───────────────────────────────────────────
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

	# ── form interpretation (standard TSB bands) ────────────────────────
	# NAMES the modeled state; never prescribes. The engine sees modeled load only, not
	# sleep, illness, soreness or life stress, so a band cannot know what the athlete
	# should do next. State here; prescriptions come from the coach (ADR 0000).
	#
	# The band is an IDENTITY, separate from wording: `days_in_band` asks "same band?",
	# and comparing rendered strings would let a wording change silently merge two
	# bands into one streak. The bands and their words live in core.Load, which the
	# window's form chip reads too, so both surfaces say one thing about one value.
	FormBand : Load.FormBand

	form_band : F64 -> FormBand
	form_band = Load.form_band

	# ONE vocabulary shared by every boundary guard — a tripwire for coaching language
	# reappearing in any label producer, without triplicating the list.
	has_coaching_language : Str -> Bool
	has_coaching_language = |s| {
		low = Str.with_ascii_lowercased(s)
		# a denylist can only be defense-in-depth — the HARD guard for every finite
		# producer is closed-set equality on its full output; this predicate backstops
		# the branches equality can't reach
		words = ["should", "consider", "favor", "avoid", "good day", "good time", "ready for", "take it eas", "recommend", "go hard", "back off", "rest day", "easy day", "ease off", "dial back", "hold back", "need to", "must ", "prioritize", "taper", "take a rest", "train hard", "train easy", "easier", "harder", "push", "time to", "focus on", "aim for", "try to"]
		List.any(words, |w| Str.contains(low, w))
	}

	# median gap in days between consecutive stimulus dates — Unknown
	# below two dates, because one session has no spacing to measure. Input is
	# day numbers in ANY order; dedup + sort happen here so callers stay dumb.
	median_gap_days : List(I64) -> [Known(I64), Unknown]
	median_gap_days = |days| {
		distinct = List.fold(days, [], |acc, d| if (List.contains(acc, d)) acc else List.append(acc, d))
		sorted = List.sort_with(distinct, |a, b| if (a < b) Before else if (a > b) After else Same)
		if List.len(sorted) < 2 {
			Unknown
		} else {
			gaps = (
				List.fold(
					sorted,
					{ prev: Err({}), out: [] },
					|acc, d| {
						out = match acc.prev {
							Ok(p) => List.append(acc.out, d - p)
							Err(_) => acc.out
						}
						{ prev: Ok(d), out }
					},
				)
			).out
			gs = List.sort_with(gaps, |a, b| if (a < b) Before else if (a > b) After else Same)
			Known(List.get(gs, List.len(gs) // 2) ?? 0)
		}
	}

	# three-way percentage split that ALWAYS sums to exactly 100 (largest-
	# remainder rounding) — the coverage invariant. All-zero inputs return
	# zeros; callers carry a _known flag for that case per ADR 0009.
	coverage_pcts : F64, F64, F64 -> { high_pct : I64, medium_pct : I64, low_pct : I64 }
	coverage_pcts = |hi, med, lo| {
		total = hi + med + lo
		if total <= 0.0 {
			{ high_pct: 0, medium_pct: 0, low_pct: 0 }
		} else {
			exact = [hi / total * 100.0, med / total * 100.0, lo / total * 100.0]
			# F64 has no floor method in this compiler, and round(x - 0.5) mis-floors
			# exact integers under half-to-even — correct the rounded value instead,
			# which is exact floor under ANY rounding mode
			floors = List.map(
				exact,
				|x| {
					r = (x).round_to_i64_try().ok_or(0)
					if ((r).to_f64() > x) r - 1 else r
				},
			)
			floor_sum = List.fold(floors, 0.I64, |acc, f| acc + f)
			remainder = 100 - floor_sum
			rema = List.map2(exact, floors, |x, f| x - (f).to_f64())
			# hand the leftover points to the largest fractional parts, ties by
			# position (high before medium before low) — deterministic
			order = List.sort_with(
				[0.U64, 1, 2],
				|a, b| {
					ra = List.get(rema, a) ?? 0.0
					rb = List.get(rema, b) ?? 0.0
					if (ra > rb) Before else if (ra < rb) After else if (a < b) Before else if (a > b) After else Same
				},
			)
			bump = List.take_first(order, (remainder).to_u64_wrap())
			out = List.map_with_index(floors, |f, i| f + (if (List.contains(bump, i)) 1 else 0))
			{
				high_pct: List.get(out, 0) ?? 0,
				medium_pct: List.get(out, 1) ?? 0,
				low_pct: List.get(out, 2) ?? 0,
			}
		}
	}

	# ── personal-baseline primitives ────────────────────────────────────
	# THE comparability rule, in one place: two activities compare iff same
	# sport family AND same duration band AND the metric exists on both sides.
	# Bands are FIXED edges, not ±% of the current ride — fixed edges make
	# comparability symmetric and deterministic (a is comparable to b exactly
	# when b is comparable to a), which ±% is not. Rep-level comparison follows
	# the same fixed-edge rule (rep_duration_band) rather than a second definition.
	duration_band : I64 -> { lo : I64, hi : I64 }
	duration_band = |moving_time|
		if (moving_time < 1200) { lo: 0, hi: 1200 }
		else if (moving_time < 2700) { lo: 1200, hi: 2700 }
		else if (moving_time < 4500) { lo: 2700, hi: 4500 }
		else if (moving_time < 7200) { lo: 4500, hi: 7200 }
		# the catch-all is OPEN ABOVE (the SQL band filter is `< hi`, so a finite
		# ceiling would orphan ultra-length activities from ever being comparable)
		else { lo: 7200, hi: 8640000 }
	# The one judgment in the reps comparison: how far rep durations may spread
	# and still be "the same repeated shape". It lives here because THREE things
	# depend on them agreeing — the anchor gate, the census count on the screen,
	# and the refusal message — so they read this one value, and moving it moves
	# all three at once.
	anchor_uniformity_max : F64
	anchor_uniformity_max = 1.6

	# the same bound as an exact integer ratio, for I64 durations and SQL
	anchor_uniformity_num : I64
	anchor_uniformity_num = 16

	anchor_uniformity_den : I64
	anchor_uniformity_den = 10

	# a session is the repeated shape when its longest rep is within the gate
	# of its shortest. A zero shortest is not uniform, it is unmeasured.
	is_uniform_reps : I64, I64 -> Bool
	is_uniform_reps = |min_dur, max_dur|
		min_dur > 0 and max_dur * anchor_uniformity_den <= min_dur * anchor_uniformity_num

	# The rep-scale twin of duration_band. Session band EDGES sit at
	# 20/45/75/120 minutes, which at rep scale is useless: a 3x2min VO2 set and a 3x17min
	# tempo block both land in "under 20 minutes" and would be compared as the
	# same workout. These edges follow how intervals are actually prescribed —
	# sprints, short VO2, classic 3-6min VO2, 6-10min, threshold 10-15, sweet
	# spot 15-30, and long. Fixed edges for the same reason duration_band uses
	# them: comparability must be symmetric, which a +/-% window is not.
	rep_duration_band : I64 -> { lo : I64, hi : I64 }
	rep_duration_band = |dur_s|
		if (dur_s < 60) { lo: 0, hi: 60 }
		else if (dur_s < 180) { lo: 60, hi: 180 }
		else if (dur_s < 360) { lo: 180, hi: 360 }
		else if (dur_s < 600) { lo: 360, hi: 600 }
		else if (dur_s < 900) { lo: 600, hi: 900 }
		else if (dur_s < 1800) { lo: 900, hi: 1800 }
		else { lo: 1800, hi: 86400 }

	# percentile of `current` within `samples`: the share of samples <= current,
	# 0-100. DIRECTION-FREE — for EF/NP higher is better, for decoupling lower
	# is better; stride reports the rank, the coach applies the direction.
	# Requires a non-empty sample list (callers gate on sample_count).
	percentile_of : List(F64), F64 -> I64
	percentile_of = |samples, current| {
		n = List.len(samples)
		if n == 0 {
			0
		} else {
			at_or_below = List.len(List.keep_if(samples, |s| s <= current))
			(((at_or_below).to_f64() / (n).to_f64()) * 100.0).round_to_i64_try().ok_or(0)
		}
	}

	# snake_case, enum-stable: clients switch on these, so renaming one is a contract
	# change; the human label may evolve, these must not.
	form_state : F64 -> Str
	form_state = |tsb|
		match form_band(tsb) {
			HighFatigue => "high_modeled_fatigue"
			FatigueBuilding => "modeled_fatigue_building"
			Balanced => "balanced"
			Fresh => "fresh"
			VeryFresh => "very_fresh"
		}

	# ── analyze's fixed point ────────────────────────────────────────────
	# How many scores one analyze run may compute before it is called a loop
	# rather than a rescore: eight per activity, plus one batch so an empty or
	# tiny history still runs a full pass. See Analyze.converge_metrics! for why
	# a converging history stays far below it.
	rescore_cap : U64 -> U64
	rescore_cap = |activities| activities * 8 + 64

	# after one pass: nothing scored is the fixed point; reaching the cap with
	# work still appearing is a run that will not settle
	converge_step : { pass : U64, total : U64, cap : U64 } -> [Settled, Again, Runaway]
	converge_step = |s|
		if s.pass == 0 {
			Settled
		} else if s.total >= s.cap {
			Runaway
		} else {
			Again
		}

	form_label : F64 -> Str
	form_label = |tsb| "${Load.form_label(tsb)}${Load.form_caveat(tsb)}"

	# How many consecutive days, counting back from `today`, the series has stayed in the
	# same form band. THE thing a band label structurally cannot express: 16 days at -11 and
	# one day at -11 render identically, yet mean different things.
	#
	# THREE outcomes, not the Known/Unknown pair form_delta_7d returns — and a NARROWER
	# Unknown than that one's: it says only that the series has no row for `today` ITSELF
	# (the anchor is an exact lookup, not at-or-before), so there is no band to be in.
	# Known(n >= 1) is the ordinary answer — including Known(1) when the day before is
	# missing or in a different band. 1 is a truthful "today, and nothing established
	# before it"; the renderer suppresses it because a one-day streak carries no
	# information, not because it is wrong.
	# `AtLeast` exists because the walk can stop for a reason that
	# is not an answer: running out of series. Callers hand this a WINDOW (summary passes 31
	# days sized for the ramp, `load` passes whatever window it was asked for), so a
	# streak longer than the window is truncated — and a truncated 31 is indistinguishable
	# from a real 31 unless the type says so. Reporting the cap as an exact count is the
	# same class of lie as a 0 that means "no data": the number looks like a measurement.
	days_in_band : List({ day : I64, tsb : F64 }), I64 -> [Known(I64), AtLeast(I64), Unknown]
	days_in_band = |series, today|
		# EXACT lookup for the anchor, not at-or-before. With at-or-before, a `today` the
		# series has no row for would borrow an older day's value and then count today as
		# day 1 of a streak the series cannot vouch for — precisely what tsb_as_of_exact
		# exists to prevent, below. Unknown therefore means exactly what the contract
		# says: nothing is known about the anchor day itself.
		match tsb_as_of_exact(series, today) {
			Missing => Unknown
			Found(now) => {
				band_now = form_band(now)
				# walk back a day at a time while the band holds. A gap ends the streak
				# rather than being silently skipped — an unknown day is not evidence the
				# band held. Re-tagged rather than returned directly so streak_back keeps
				# its precise two-outcome type — it can never produce Unknown.
				match streak_back(series, today, band_now, 1) {
					Known(n) => Known(n)
					AtLeast(n) => AtLeast(n)
				}
			}
		}

	streak_back : List({ day : I64, tsb : F64 }), I64, FormBand, I64 -> [Known(I64), AtLeast(I64)]
	streak_back = |series, today, band_now, acc|
		# Hitting the series length is NOT a terminating answer — it means the window ran
		# out while the band was still holding, so the true streak is at least this long.
		# (It is a genuine bound, not a hang guard: `today - acc` decreases every step over
		# a finite series, so the walk terminates regardless.)
		if acc >= (List.len(series)).to_i64_wrap() {
			AtLeast(acc)
		} else {
			match tsb_as_of_exact(series, today - acc) {
				Missing => Known(acc)
				Found(v) => if (form_band(v) == band_now) streak_back(series, today, band_now, acc + 1) else Known(acc)
			}
		}

	# tsb on EXACTLY this day, not the latest at-or-before it. The streak walk must not
	# reuse an older day's value to fill a gap — that would report a run of days the series
	# has no rows for.
	tsb_as_of_exact : List({ day : I64, tsb : F64 }), I64 -> [Found(F64), Missing]
	tsb_as_of_exact = |series, target|
		match List.keep_if(series, |e| e.day == target) {
			[e, ..] => Found(e.tsb)
			[] => Missing
		}

	# ── weekly rollup (Monday-aligned, the user's week convention) ──────
	# epoch day 0 = Thursday, so (days + 3) // 7 increments every Monday.

	weekly_rollup : List({ days : I64, tss : F64, ctl : F64, atl : F64, tsb : F64 }) -> List({ week_start : I64, tss : F64, sessions : I64, ctl_end : F64, tsb_end : F64 })
	weekly_rollup = |day_rows|
		List.fold(
			day_rows,
			[],
			|acc, d| {
				ws = ((d.days + 3) // 7) * 7 - 3
				sess : I64
				# any scored day counts, so a short or lightly scored session is counted. (A day that scores EXACTLY 0 — a
				# strength session whose HR strap produced junk — still cannot be counted here:
				# daily_load carries load, not a session count. That needs a stored count, not
				# a smaller threshold, so it is left honest rather than guessed at.)
				sess = if (d.tss > 0.0) 1 else 0
				match List.last(acc) {
					Ok(w) =>
						if w.week_start == ws {
							List.set(
								acc,
								List.len(acc) - 1,
								{
									week_start: ws,
									tss: w.tss + d.tss,
									sessions: w.sessions + sess,
									ctl_end: d.ctl,
									tsb_end: d.tsb,
								},
							).ok_or(acc)
						} else {
							List.append(acc, { week_start: ws, tss: d.tss, sessions: sess, ctl_end: d.ctl, tsb_end: d.tsb })
						}

					Err(_) => List.append(acc, { week_start: ws, tss: d.tss, sessions: sess, ctl_end: d.ctl, tsb_end: d.tsb })
				}
			},
		)

	# ── season blocks (ADR 0011) ────────────────────────────────────────
	# A block is a maximal run of training weeks, closed by `gap_weeks` or more
	# CONSECUTIVE calendar weeks carrying no load — a single blank week does not close
	# one. That threshold is the one judgment; everything downstream is arithmetic.
	# The textbook alternative, build weeks followed by a recovery week, rarely fits
	# real history and how well it fits depends on how adjacency is read, so a
	# detector built on it segments noise; any changepoint rule instead lets its own
	# sensitivity parameter choose the answer. Blocks are DESCRIBED (span, load,
	# measured trend) and never named: "base"/"build"/"peak" are claims about intent,
	# and load does not observe intent.
	SeasonBlock : { first_week : I64, last_week : I64, weeks : I64, total_load : F64, sessions : I64, slope : F64, r2 : F64, trend_known : Bool, fitted_start : F64, fitted_end : F64 }

	season_blocks : List({ week_start : I64, tss : F64, sessions : I64, complete : Bool }), I64 -> List(SeasonBlock)
	season_blocks = |weeks, gap_weeks| {
		# A week present with zero load is absence, not a light week — the
		# daily_load table carries rest days so CTL can decay through them.
		trained = List.keep_if(weeks, |w| w.tss > 0.0)
		# gap_weeks EMPTY weeks between two trained weeks means their starts
		# are (gap_weeks + 1) weeks apart or more.
		gap_days = (gap_weeks + 1) * 7
		folded = List.fold(
			trained,
			{ cur: [], done: [] },
			|acc, w|
				match List.last(acc.cur) {
					Err(_) => { cur: [w], done: acc.done }
					Ok(prev) =>
						if w.week_start - prev.week_start >= gap_days {
							{ cur: [w], done: List.append(acc.done, acc.cur) }
						} else {
							{ cur: List.append(acc.cur, w), done: acc.done }
						}
				},
		)
		groups = if (List.is_empty(folded.cur)) folded.done else List.append(folded.done, folded.cur)
		List.map(groups, block_of)
	}

	block_of : List({ week_start : I64, tss : F64, sessions : I64, complete : Bool }) -> SeasonBlock
	block_of = |g| {
		n = List.len(g)
		first = match List.first(g) {
			Ok(w) => w.week_start
			Err(_) => 0
		}
		last = match List.last(g) {
			Ok(w) => w.week_start
			Err(_) => 0
		}
		total = List.fold(g, 0.0, |a, w| a + w.tss)
		sess = List.fold(g, 0, |a, w| a + w.sessions)
		# A week still in progress is a PARTIAL sum, not a low week. Left in the
		# regression it plants a large negative outlier at the right edge, so one
		# early-week session makes training MORE look like weaker "building", and
		# the slope swings back when the week completes. It still counts toward
		# load, weeks and sessions, because the training happened.
		fit_weeks = List.keep_if(g, |w| w.complete)
		fn = List.len(fit_weeks)
		fnf = fn.to_f64()
		# x is the week's ordinal inside the block, y its load
		xs = List.map(fit_weeks, |w| ((w.week_start - first) // 7).to_f64())
		ys = List.map(fit_weeks, |w| w.tss)
		mx = if (fnf > 0.0) List.fold(xs, 0.0, |a, x| a + x) / fnf else 0.0
		my = if (fnf > 0.0) List.fold(ys, 0.0, |a, y| a + y) / fnf else 0.0
		pairs = List.map2(xs, ys, |x, y| { x, y })
		sxx = List.fold(pairs, 0.0, |a, p| a + (p.x - mx) * (p.x - mx))
		sxy = List.fold(pairs, 0.0, |a, p| a + (p.x - mx) * (p.y - my))
		syy = List.fold(pairs, 0.0, |a, p| a + (p.y - my) * (p.y - my))
		# Under three weeks r2 is 1 by construction and the "trend" is just the
		# difference between two numbers — the same rule the CP fit uses, and
		# for the same reason: a quality signal that cannot be bad is not one.
		trend_known = fn >= 3 and sxx > 0.0000001
		slope = if (trend_known) sxy / sxx else 0.0
		r2 = if (trend_known and syy > 0.0000001) (sxy * sxy) / (sxx * syy) else 0.0
		# The fitted line's own endpoints. A slope with a low r2 is routinely
		# misread as "no trend" — but r2 measures SCATTER, not whether the
		# slope differs from zero, and a long block with a low r2 can still fall
		# steeply. Endpoints like "315 → 214" cannot be mis-told that way.
		# Seeded from the first element, not 0.0: seeding at zero computes
		# min(0, xs), which is right only while complete weeks are a PREFIX.
		# They are, and the reason is `complete = week_start + 6 < today` is
		# monotone in week_start over an ascending week list -- so this is a
		# no-op today and stops being one the moment week order breaks.
		x0 = match List.first(xs) {
			Ok(v) => v
			Err(_) => 0.0
		}
		x_lo = List.fold(xs, x0, |a, x| if (x < a) x else a)
		x_hi = List.fold(xs, x0, |a, x| if (x > a) x else a)
		fitted_start = if (trend_known) my + slope * (x_lo - mx) else 0.0
		fitted_end = if (trend_known) my + slope * (x_hi - mx) else 0.0
		{ first_week: first, last_week: last, weeks: (n).to_i64_wrap(), total_load: total, sessions: sess, slope, r2, trend_known, fitted_start, fitted_end }
	}

	## the prescription-target literal (ADR 0014): `<reps>x<mm:ss>@<watts>W`,
	## e.g. `3x12:00@230W`. STRICT on purpose — a target that half-parses is a target
	## the athlete and the arithmetic disagree about. Power only (ADR 0014 §2).
	parse_target : Str -> Try({ reps : I64, dur_s : I64, watts : F64 }, [BadTarget])
	parse_target = |lit|
		match Str.split_first(lit, "x") {
			Err(_) => Err(BadTarget)
			Ok({ before: reps_s, after: rest }) =>
				match Str.split_first(rest, "@") {
					Err(_) => Err(BadTarget)
					Ok({ before: dur_s_str, after: watts_part }) =>
						match Str.split_first(dur_s_str, ":") {
							Err(_) => Err(BadTarget)
							Ok({ before: mm_s, after: ss_s }) =>
								if !(Str.ends_with(watts_part, "W")) {
									Err(BadTarget)
								} else {
									watts_s = Str.replace_last(watts_part, "W", "")
									match (I64.from_str(reps_s), I64.from_str(mm_s), I64.from_str(ss_s), I64.from_str(watts_s)) {
										(Ok(reps), Ok(mm), Ok(ss), Ok(w)) =>
											if reps >= 1 and reps <= 99 and mm >= 0 and mm <= 99 and ss >= 0 and ss < 60 and (mm * 60 + ss) >= 30 and w >= 1 and w <= 2500 {
												Ok({ reps, dur_s: mm * 60 + ss, watts: (w).to_f64() })
											} else {
												Err(BadTarget)
											}
										_ => Err(BadTarget)
									}
								}
						}
				}
		}

	## A structured target on any signal. `kind` names the signal the
	## session is judged on: "power", "hr" (a bpm band), "zone" (an HR zone),
	## "pace" or "rpe" (a session rating, 1-10). Magnitudes that do not belong to
	## the kind ride at 0 or "" (ADR 0009 impossible-zero), and a rep is a duration
	## OR a distance: `dur_s` 0 means a distance rep, `dist_m` 0 a timed one.
	Target : { kind : Str, reps : I64, dur_s : I64, dist_m : F64, watts : F64, hr_lo : I64, hr_hi : I64, zone : I64, pace_s : F64, pace_unit : Str, rpe : I64 }

	no_target : Target
	no_target = { kind: "", reps: 0, dur_s: 0, dist_m: 0.0, watts: 0.0, hr_lo: 0, hr_hi: 0, zone: 0, pace_s: 0.0, pace_unit: "", rpe: 0 }

	power_target : { reps : I64, dur_s : I64, watts : F64 } -> Target
	power_target = |t| { ..no_target, kind: "power", reps: t.reps, dur_s: t.dur_s, watts: t.watts }

	## The target literal on every signal, `<reps>x<rep>@<signal>`:
	##   power  `3x12:00@230W` — exactly parse_target's grammar, unchanged
	##   hr     `1x60:00@HR125-147` — a bpm band, 35-220, low below high
	##   zone   `1x90:00@Z2` — HR zone 1-5 under the athlete's configured zones
	##   pace   `5x4:00@4:10/km`, `/mi`, `10x100m@1:40/100m`, `6x500m@1:55/500m`
	##   rpe    `1x45:00@RPE6` — a session rating 1-10, for any sport, the one
	##          signal a session with no stream still carries
	## A non-power rep is `mm:ss` or `h:mm:ss` (0:30 up to 23:59:59); only a pace
	## rep may instead be a distance, `<n>m` or `<n>km`. Strict for the same reason
	## parse_target is: a target that half-parses is one the athlete and the
	## arithmetic disagree about.
	parse_any_target : Str -> Try(Target, [BadTarget])
	parse_any_target = |lit|
		if Str.ends_with(lit, "W") {
			(parse_target(lit)).map_ok(power_target)
		} else {
			match Str.split_first(lit, "x") {
				Err(_) => Err(BadTarget)
				Ok({ before: reps_s, after: rest }) =>
					match (I64.from_str(reps_s), Str.split_first(rest, "@")) {
						(Ok(reps), Ok({ before: rep_s, after: sig })) =>
							if reps >= 1 and reps <= 99 {
								signal_target(reps, rep_s, sig)
							} else {
								Err(BadTarget)
							}
						_ => Err(BadTarget)
					}
			}
		}

	signal_target : I64, Str, Str -> Try(Target, [BadTarget])
	signal_target = |reps, rep_s, sig|
		if Str.starts_with(sig, "RPE") {
			match (rep_duration(rep_s), I64.from_str(Str.replace_first(sig, "RPE", ""))) {
				(Ok(dur_s), Ok(r)) => if (r >= 1 and r <= 10) Ok({ ..no_target, kind: "rpe", reps, dur_s, rpe: r }) else Err(BadTarget)
				_ => Err(BadTarget)
			}
		} else if Str.starts_with(sig, "HR") {
			match (rep_duration(rep_s), Str.split_first(Str.replace_first(sig, "HR", ""), "-")) {
				(Ok(dur_s), Ok({ before: lo_s, after: hi_s })) =>
					match (I64.from_str(lo_s), I64.from_str(hi_s)) {
						(Ok(lo), Ok(hi)) =>
							if lo >= 35 and hi <= 220 and lo < hi {
								Ok({ ..no_target, kind: "hr", reps, dur_s, hr_lo: lo, hr_hi: hi })
							} else {
								Err(BadTarget)
							}
						_ => Err(BadTarget)
					}
				_ => Err(BadTarget)
			}
		} else if Str.starts_with(sig, "Z") {
			match (rep_duration(rep_s), I64.from_str(Str.replace_first(sig, "Z", ""))) {
				(Ok(dur_s), Ok(z)) =>
					if z >= 1 and z <= 5 {
						Ok({ ..no_target, kind: "zone", reps, dur_s, zone: z })
					} else {
						Err(BadTarget)
					}
				_ => Err(BadTarget)
			}
		} else {
			match Str.split_first(sig, "/") {
				Err(_) => Err(BadTarget)
				Ok({ before: pace_str, after: unit_s }) => {
					unit = "/${unit_s}"
					known_unit = List.contains(["/km", "/mi", "/100m", "/500m"], unit)
					match (mmss_seconds(pace_str), rep_length(rep_s)) {
						(Ok(pace_s), Ok(rep)) =>
							if !known_unit or pace_s < 10 or pace_s > 3600 {
								Err(BadTarget)
							} else {
								match rep {
									Time(dur_s) => Ok({ ..no_target, kind: "pace", reps, dur_s, pace_s: (pace_s).to_f64(), pace_unit: unit })
									Dist(dist_m) => Ok({ ..no_target, kind: "pace", reps, dist_m, pace_s: (pace_s).to_f64(), pace_unit: unit })
								}
							}
						_ => Err(BadTarget)
					}
				}
			}
		}

	# `mm:ss` with ss under 60, as whole seconds
	mmss_seconds : Str -> Try(I64, [BadTarget])
	mmss_seconds = |s|
		match Str.split_first(s, ":") {
			Ok({ before: mm_s, after: ss_s }) =>
				match (I64.from_str(mm_s), I64.from_str(ss_s)) {
					(Ok(mm), Ok(ss)) => if (mm >= 0 and mm <= 99 and ss >= 0 and ss < 60 and Str.count_utf8_bytes(ss_s) == 2) Ok(mm * 60 + ss) else Err(BadTarget)
					_ => Err(BadTarget)
				}
			Err(_) => Err(BadTarget)
		}

	# a non-power rep's duration: `mm:ss` or `h:mm:ss`, at least 0:30, under a day
	rep_duration : Str -> Try(I64, [BadTarget])
	rep_duration = |s| {
		secs =
			match Str.split_first(s, ":") {
				Err(_) => Err(BadTarget)
				Ok({ before: h_s, after: rest }) =>
					if Str.contains(rest, ":") {
						match (I64.from_str(h_s), mmss_seconds(rest)) {
							(Ok(h), Ok(ms)) => if (h >= 0 and h <= 23 and ms < 3600) Ok(h * 3600 + ms) else Err(BadTarget)
							_ => Err(BadTarget)
						}
					} else {
						mmss_seconds(s)
					}
			}
		match secs {
			Ok(n) => if (n >= 30) Ok(n) else Err(BadTarget)
			Err(e) => Err(e)
		}
	}

	# a pace rep: a duration, or a distance `<n>m` (25 m to 100 km) or `<n>km`
	rep_length : Str -> Try([Time(I64), Dist(F64)], [BadTarget])
	rep_length = |s|
		if Str.ends_with(s, "km") {
			match I64.from_str(Str.replace_last(s, "km", "")) {
				Ok(n) => if (n >= 1 and n <= 100) Ok(Dist((n * 1000).to_f64())) else Err(BadTarget)
				Err(_) => Err(BadTarget)
			}
		} else if Str.ends_with(s, "m") {
			match I64.from_str(Str.replace_last(s, "m", "")) {
				Ok(n) => if (n >= 25 and n <= 100000) Ok(Dist((n).to_f64())) else Err(BadTarget)
				Err(_) => Err(BadTarget)
			}
		} else {
			(rep_duration(s)).map_ok(|n| Time(n))
		}

	# a duration in the literal's own spelling: `m:ss`, or `h:mm:ss` from an hour
	rep_dur_str : I64 -> Str
	rep_dur_str = |secs| {
		if secs >= 3600 {
			"${I64.to_str(secs // 3600)}:${pad2((secs % 3600) // 60)}:${pad2(secs % 60)}"
		} else {
			"${I64.to_str(secs // 60)}:${pad2(secs % 60)}"
		}
	}

	## The canonical spelling of a parsed target: what is stored and echoed, so
	## two spellings of one target (`1000m`, `1km`) store as one. parse_any_target
	## reads it back to the same Target.
	target_literal : Target -> Str
	target_literal = |t| {
		rep =
			if t.dist_m > 0.0 {
				m = t.dist_m.round_to_i64_try().ok_or(0)
				if (m % 1000 == 0) "${I64.to_str(m // 1000)}km" else "${I64.to_str(m)}m"
			} else if t.kind == "power" {
				# power keeps parse_target's `mm:ss`, which has no hour form
				"${I64.to_str(t.dur_s // 60)}:${if (t.dur_s % 60 < 10) "0" else ""}${I64.to_str(t.dur_s % 60)}"
			} else {
				rep_dur_str(t.dur_s)
			}
		sig =
			if t.kind == "power" {
				"${I64.to_str(t.watts.round_to_i64_try().ok_or(0))}W"
			} else if t.kind == "hr" {
				"HR${I64.to_str(t.hr_lo)}-${I64.to_str(t.hr_hi)}"
			} else if t.kind == "zone" {
				"Z${I64.to_str(t.zone)}"
			} else if t.kind == "rpe" {
				"RPE${I64.to_str(t.rpe)}"
			} else {
				"${rep_dur_str(t.pace_s.round_to_i64_try().ok_or(0))}${t.pace_unit}"
			}
		if (t.kind == "") "" else "${I64.to_str(t.reps)}x${rep}@${sig}"
	}

	## A stored target row back to a Target: the canonical literal when the row has
	## one, else its power columns, which are all a row with no target_literal holds,
	## as a database from before schema v42 does.
	stored_target : Str, I64, I64, F64 -> Target
	stored_target = |literal, reps, dur_s, watts|
		match parse_any_target(literal) {
			Ok(t) => t
			Err(_) => if (reps > 0 and watts > 0.0) power_target({ reps, dur_s, watts }) else no_target
		}

	## Seconds of HR under, inside and over a bpm band [lo, hi], with the same
	## capped-gap time walk the zone split uses (time_in_bands); samples outside
	## the plausible HR range are skipped, not credited.
	hr_band_seconds : List({ t : I64, v : F64 }), I64, I64 -> { under_s : I64, in_s : I64, over_s : I64 }
	hr_band_seconds = |samples, lo, hi| {
		lo_f = (lo).to_f64()
		hi_f = (hi).to_f64()
		b = time_in_bands(samples, |v| if (!(valid_hr(v))) Skip else if (v < lo_f) Easy else if (v <= hi_f) Moderate else Hard)
		{ under_s: b.easy_s, in_s: b.moderate_s, over_s: b.hard_s }
	}

	## Cumulative distance at second `t`, linearly interpolated between the two
	## samples around it; the first or last sample's distance outside them, 0 for an
	## empty stream.
	distance_at : List({ t : I64, v : F64 }), I64 -> F64
	distance_at = |pairs, t| {
		lo = List.fold(pairs, Err(NoSample), |acc, p| if (p.t <= t) Ok(p) else acc)
		hi = List.fold(
			pairs,
			Err(NoSample),
			|acc, p|
				match acc {
					Ok(_) => acc
					Err(_) => if (p.t >= t) Ok(p) else acc
				},
		)
		match (lo, hi) {
			(Ok(a), Ok(b)) => if (b.t == a.t) a.v else a.v + (b.v - a.v) * (t - a.t).to_f64() / (b.t - a.t).to_f64()
			(Ok(a), Err(_)) => a.v
			(Err(_), Ok(b)) => b.v
			_ => 0.0
		}
	}

	## Actual speed over a set of time windows: the distance the stream covered inside
	## them over their summed length, in m/s; 0 when either is nothing. The detector's
	## pace signal is grade-adjusted, so the actual pace of its reps is read here, from
	## the distance stream, never from the segments' own average.
	windows_speed : List({ t : I64, v : F64 }), List({ start_s : I64, dur_s : I64 }) -> F64
	windows_speed = |dist_pairs, windows| {
		d = List.fold(windows, 0.0, |a, w| a + distance_at(dist_pairs, w.start_s + w.dur_s) - distance_at(dist_pairs, w.start_s))
		secs = List.fold(windows, 0.I64, |a, w| a + w.dur_s)
		if (secs > 0 and d > 0.0) d / (secs).to_f64() else 0.0
	}

	## The metres a pace unit reads over; 0 for a unit no target can carry.
	pace_unit_m : Str -> F64
	pace_unit_m = |unit|
		if (unit == "/km") 1000.0
		else if (unit == "/mi") 1609.344
		else if (unit == "/100m") 100.0
		else if (unit == "/500m") 500.0
		else 0.0

	## Seconds per pace unit at a speed in m/s; 0 when either side is unknown.
	pace_s_per_unit : F64, Str -> F64
	pace_s_per_unit = |speed, unit| {
		m = pace_unit_m(unit)
		if (speed > 0.0 and m > 0.0) m / speed else 0.0
	}

	# "YYYY-MM" for a day number — the same key shape SQL's substr(day,1,7)
	# produces, so a Roc-side grouping and a SQL-side one agree.
	month_key : I64 -> Str
	month_key = |days| {
		c = civil_from_days(days)
		pad = if (c.m < 10) "0" else ""
		"${I64.to_str(c.y)}-${pad}${I64.to_str(c.m)}"
	}

	# ── civil-date arithmetic (Howard Hinnant's algorithms) ─────────────

	days_from_civil : I64, I64, I64 -> I64
	days_from_civil = |y_in, m, d| {
		y = if (m <= 2) (y_in - 1) else y_in
		era = (if (y >= 0) y else y - 399) // 400
		yoe = y - era * 400
		mp = (m + 9) % 12
		doy = (153 * mp + 2) // 5 + d - 1
		doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
		era * 146097 + doe - 719468
	}

	civil_from_days : I64 -> { y : I64, m : I64, d : I64 }
	civil_from_days = |z_in| {
		z = z_in + 719468
		era = (if (z >= 0) z else z - 146096) // 146097
		doe = z - era * 146097
		yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
		y = yoe + era * 400
		doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
		mp = (5 * doy + 2) // 153
		d = doy - (153 * mp + 2) // 5 + 1
		m = if (mp < 10) (mp + 3) else mp - 9
		{ y: (if (m <= 2) (y + 1) else y), m, d }
	}

	# The widest spacing between CONSECUTIVE REAL sessions strictly between two rendered
	# ones. `progress` filters out rides its lens cannot score, so folding the gap
	# marker over what SURVIVED would merge a dropped ride's two neighbouring intervals
	# into one and announce a break the athlete never took: a 62-day and a 41-day gap
	# around one unscorable ride would read as a single 103-day break.
	#
	# `all_days` is every session in the group before filtering, ascending. Walking p -> the
	# real sessions in between -> d and taking the LARGEST step means a marker still appears
	# when the real break is real, even if a dropped ride sits inside it.
	max_real_gap : List(I64), I64, I64 -> I64
	max_real_gap = |all_days, p, d| {
		between = List.keep_if(all_days, |x| x > p and x < d)
		walked = List.append(between, d)
		st = List.fold(
			walked,
			{ prev: p, worst: 0.I64 },
			|acc, x| {
				step = x - acc.prev
				{ prev: x, worst: if (step > acc.worst) step else acc.worst }
			},
		)
		st.worst
	}

	expect Metrics.max_real_gap([], 0, 103) == 103
	# one dropped ride inside the span, so neither real leg is a break
	expect Metrics.max_real_gap([62], 0, 103) == 62
	# ...and a real break survives a dropped ride sitting inside it
	expect Metrics.max_real_gap([10], 0, 200) == 190
	# the largest step wins wherever it falls, not the first or last
	expect Metrics.max_real_gap([5, 100], 0, 110) == 95

	# "2026-07-25T15:30:21Z" (or "2026-07-25") -> epoch day number
	date_str_to_days : Str -> Try(I64, [BadDate])
	date_str_to_days = |s| {
		date_part = List.first(Str.split_on(s, "T")).ok_or(s)
		match Str.split_on(date_part, "-") {
			[ys, ms, ds] =>
				match (Metrics.arg_i64(ys), Metrics.arg_i64(ms), Metrics.arg_i64(ds)) {
					(Ok(y), Ok(m), Ok(d)) => Ok(days_from_civil(y, m, d))
					_ => Err(BadDate)
				}

			_ => Err(BadDate)
		}
	}

	days_to_date_str : I64 -> Str
	days_to_date_str = |days| {
		c = civil_from_days(days)
		"${I64.to_str(c.y)}-${pad2(c.m)}-${pad2(c.d)}"
	}

	pad2 : I64 -> Str
	pad2 = |n|
		if (n < 10) "0${I64.to_str(n)}" else I64.to_str(n)

	# Integer parsing for USER ARGUMENTS, deliberately narrower than the stdlib's.
	#
	# The stdlib's `from_str` accepts exponent notation, so `skip 1e1` would address
	# planned session 10 and perform a judgment-tier write that cannot be re-derived
	# (ADR 0000 s3). Not even self-consistent — `1e1` parses, `3.3e1` does
	# not — which is the tell it is a stdlib side effect, not a designed input format.
	# An id or count typed by a human is digits, optionally signed; rejecting the rest
	# BEFORE the stdlib pins the accepted SHAPE here rather than to the compiler pin.
	# Overflow stays the stdlib's call ("99999999999999999999" passes the shape, fails
	# from_str). A leading `+` is deliberately dropped.
	#
	# Calling from_str directly instead allows an unrecoverable write on a fat-fingered
	# argument (docs/roc-new-compiler-notes.md).

	is_plain_int : Str -> Bool
	is_plain_int = |s| {
		bytes = Str.to_utf8(s)
		digits = if (Str.starts_with(s, "-")) List.drop_first(bytes, 1) else bytes
		!(List.is_empty(digits)) and List.all(digits, |b| b >= 48 and b <= 57)
	}

	arg_i64 : Str -> Try(I64, [NotAnInt])
	arg_i64 = |s| if (Metrics.is_plain_int(s)) I64.from_str(s).map_err(|_| NotAnInt) else Err(NotAnInt)

	# The decimal sibling, for arguments like RPE that are genuinely fractional.
	# Same rule: digits, at most one dot, no exponent, so `rate latest 1e1` cannot write a
	# 10/10 rating. Every argument of a command needs the narrow reader, not only its id.
	is_plain_decimal : Str -> Bool
	is_plain_decimal = |s| {
		body = if (Str.starts_with(s, "-")) List.drop_first(Str.to_utf8(s), 1) else Str.to_utf8(s)
		dots = List.len(List.keep_if(body, |b| b == 46))
		digits = List.keep_if(body, |b| b >= 48 and b <= 57)
		!(List.is_empty(digits)) and dots <= 1 and List.len(digits) + dots == List.len(body)
	}

	arg_f64 : Str -> Try(F64, [NotANumber])
	arg_f64 = |s| if (Metrics.is_plain_decimal(s)) F64.from_str(s).map_err(|_| NotANumber) else Err(NotANumber)

	arg_u64 : Str -> Try(U64, [NotAnInt])
	arg_u64 = |s| if (Metrics.is_plain_int(s)) U64.from_str(s).map_err(|_| NotAnInt) else Err(NotAnInt)

	# Parseable AND canonical — the one predicate every stored-date guard needs, in the
	# module where both halves live, so no site can implement a different rule. What
	# legitimately varies per site is the error TAG (an
	# activity date is repaired by re-fetching a row, a daily_load day by rebuilding
	# the table), so the rule is factored here and the tag stays local.
	#
	# Both halves matter and the parse alone is the weaker one: `date_str_to_days`
	# accepts "2026-3-05", and a non-canonical day is the DANGEROUS case because date
	# columns are compared and sorted as STRINGS in SQL — days_from_civil also silently
	# NORMALIZES out-of-range fields (2026-02-30 becomes March 2). The year bound holds
	# the string at ten characters, since a 3-digit year sorts after every 2xxx one.
	# The SQL twins live here (not `Report`) because `Analyze` and `Strava` also rank
	# on this column and cannot import `Report`. The SQL round-trips through SQLite's
	# own date(), which is version-dependent: 3.43.2 returns '2026-02-30' verbatim
	# while the linked 3.49.1 rejects it — the e2e fixture for '1000-02-30' is what
	# holds SQL to the Roc rule across a platform upgrade.
	date_known_sql_for : Str -> Str
	date_known_sql_for = |col| "(CASE WHEN ${col} IS NULL OR date(substr(${col}, 1, 10)) IS NOT substr(${col}, 1, 10) OR substr(${col}, 1, 4) < '1000' THEN 0 ELSE 1 END)"

	# "is this timestamp RANKABLE", and the ordering that uses it — emitted together, as
	# one clause, because that is the only form that stays correct:
	# THE GUARD'S DOMAIN MUST EQUAL ITS CONSUMER'S. Comparing `MAX(start_local)` as a
	# string lets a malformed timestamp outrank every real one, putting `rate latest`
	# on the wrong activity, so every ranking site emits this clause.
	# TWO terms, always both — the clause form exists so no caller pairs the predicate
	# with a key by hand. The flag sorts DESC unconditionally so unrankable rows go last
	# in EITHER direction: NULL is SQLite's smallest value, so a bare `key ASC` would
	# put them FIRST. No current ASC caller can observe the flag (both discard or
	# don't depend on SQL order); it is pinned by the expects below as insurance for
	# the first ASC caller whose order does matter.
	#
	# The date half is `date_known_sql_for`. The TIME half is `datetime(...) IS NOT
	# NULL`, which rejects `37:00:00` and `09:99:00` while accepting a bare date
	# (rankable, sorts as midnight). It cannot subsume the date half on either sqlite
	# version in play: `2026-02-30T09:00:00` is non-NULL to `datetime()` on 3.43.2
	# (verbatim) and 3.49.1 (NORMALISED to March 2) — `date_known_sql_for` catches an
	# impossible day because it is a round-trip EQUALITY test, not a NULL test. One
	# edge: `T24:00:00` is non-NULL on 3.49.1 and therefore rankable; it happens to
	# sort correctly, and `export_date_to_iso` refuses hour > 23 so only legacy rows
	# could hold it.
	rank_ts_sql : Str, [Asc, Desc] -> Str
	rank_ts_sql = |col, dir| {
		d =
			match dir {
				Asc => "ASC"
				Desc => "DESC"
			}
		"(CASE WHEN ${rankable_sql(col)} THEN 1 ELSE 0 END) DESC, (CASE WHEN ${rankable_sql(col)} THEN substr(${col}, 1, 19) ELSE NULL END) ${d}"
	}

	# "is this timestamp rankable", alone, so the two orderings below cannot spell it
	# differently. Both halves are needed and neither subsumes the other — see rank_ts_sql.
	rankable_sql : Str -> Str
	rankable_sql = |col| "${date_known_sql_for(col)} = 1 AND datetime(substr(${col}, 1, 19)) IS NOT NULL"

	# The MIRROR of rank_ts_sql, for a listing whose job is surfacing rows that need
	# repair: unrankable rows go FIRST. The two intents pull opposite ways — ranking
	# wants an unrankable row last so it is never mistaken for the newest; the
	# `activities` repair hoist wants it first so it cannot fall past the limit and hide.
	#
	# It hoists on RANKABILITY, not `date_known` — the flag subsumes that term. Within
	# the hoisted group the key is the raw `substr(...)`, not the NULL-yielding form: a
	# NULL key would collapse the whole group onto `a.id`.
	hoist_unrankable_sql : Str -> Str
	hoist_unrankable_sql = |col| "(CASE WHEN ${rankable_sql(col)} THEN 1 ELSE 0 END) ASC, substr(${col}, 1, 19) DESC"

	# Returns the DAY, not a Bool, so a caller never parses twice; the Bool form beneath it
	# is defined in terms of it.
	usable_date_days : Str -> Try(I64, _)
	usable_date_days = |s|
		match date_str_to_days(s) {
			# ONE parse. The obvious spelling — `if is_canonical_date(s) date_str_to_days(s)` —
			# parses twice and leaves the second call's Err arm unreachable.
			#
			# The round trip is what "canonical" MEANS: only one spelling of a day survives
			# days -> string. The YEAR BOUND is the other half and is not optional:
			# `date_str_to_days` accepts any integer year and `days_to_date_str` emits it
			# unpadded, so "999-01-01" round-trips cleanly and sorts ABOVE every real date
			# under `ORDER BY day DESC` ('9' > '2') — the precise hazard every caller exists
			# to prevent.
			Ok(d) => {
				c = civil_from_days(d)
				if (days_to_date_str(d) == s and c.y >= 1000 and c.y <= 9999) Ok(d) else Err(BadDate)
			}
			Err(_) => Err(BadDate)
		}

	is_usable_date : Str -> Bool
	is_usable_date = |s|
		match usable_date_days(s) {
			Ok(_) => True
			Err(_) => False
		}

	is_canonical_date : Str -> Bool
	# DEFINED OVER usable_date_days, not beside it: two independent bodies of one rule
	# drift, and a copy that lost the year bound would have `week add 999-01-01`
	# answer `bad_date` while every stored-date guard accepts it, in the same binary.
	is_canonical_date = |s| is_usable_date(s)

	# exactly two digits, and within range — a one-digit hour sorts WRONG against a
	# two-digit one under byte comparison, the property callers protect when ranking
	# timestamps as strings.
	#
	# Not called by anything: `rankable_sql` answers the same question inside a query,
	# where the sites that need it need it. The two time halves disagree: SQLite
	# `datetime()` accepts T24:00:00, this rejects hour > 23, so a Roc-side caller
	# must reconcile that before relying on either.
	two_digit_in : Str, I64 -> Bool
	two_digit_in = |s, hi|
		if Str.count_utf8_bytes(s) != 2 {
			False
		} else {
			match arg_i64(s) {
				Ok(n) => n >= 0 and n <= hi
				Err(_) => False
			}
		}

	# epoch day number -> "Mon".."Sun". Epoch day 0 (1970-01-01) was a Thursday, so
	# (days + 3) mod 7 makes Monday = 0 (matches the Mon-aligned week convention).
	day_of_week : I64 -> Str
	day_of_week = |days|
		match (days + 3) % 7 {
			0 => "Mon"
			1 => "Tue"
			2 => "Wed"
			3 => "Thu"
			4 => "Fri"
			5 => "Sat"
			_ => "Sun"
		}

	# the Monday of the Mon-Sun training week holding an epoch day; the same
	# (days + 3) mod 7 offset day_of_week reads
	week_monday : I64 -> I64
	week_monday = |days| days - (days + 3) % 7

	# one week's planned load per day, Monday first: each priced session adds its
	# load to its own day, and a session dated outside [mon, mon + 6] adds nothing
	week_day_loads : I64, List({ d : I64, load : F64 }) -> List(F64)
	week_day_loads = |mon, priced|
		List.map(
			[0, 1, 2, 3, 4, 5, 6],
			|i| List.fold(priced, 0.0.F64, |acc, p| if (p.d == mon + i) acc + p.load else acc),
		)

	# epoch seconds (UTC) -> "YYYY-MM-DDTHH:MM:SSZ" — so stored timestamps read like
	# the ISO dates elsewhere instead of a raw epoch integer
	epoch_to_iso : I64 -> Str
	epoch_to_iso = |epoch| {
		days = epoch // 86400
		tod = epoch % 86400
		c = civil_from_days(days)
		h = tod // 3600
		m = (tod % 3600) // 60
		s = tod % 60
		"${I64.to_str(c.y)}-${pad2(c.m)}-${pad2(c.d)}T${pad2(h)}:${pad2(m)}:${pad2(s)}Z"
	}

	# ── test helpers (used by the top-level expects) ─────────────────────

	# (Roc floats have no total equality — compare element-wise with tolerance)
	lists_approx_eq : List(F64), List(F64) -> Bool
	lists_approx_eq = |xs, ys|
		if List.len(xs) != List.len(ys) {
			False
		} else {
			List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
		}

	test_zb : ZoneBounds
	test_zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }

	test_zeroz : ZoneSeconds
	test_zeroz = { z1: 0, z2: 0, z3: 0, z4: 0, z5: 0 }

	ladder_base = {
		np_stream: Err(TooShort),
		weighted_watts: Err(Missing),
		avg_watts: Err(Missing),
		avg_hr: Err(Missing),
		relative_effort: Err(Missing),
		rpe: Err(Missing),
		sport_type: "Ride",
		zones: test_zeroz,
		zb: test_zb,
		ftp: 200.0,
		ngp: Err(Missing),
		threshold_speed: 0.0,
		erg_np: Err(Missing),
		dur_s: 3600.0,
		moving_time: 3600,
		device_watts: True,
	}

	# ── grade-adjusted running: Minetti et al. (2002) ────────────────
	# "Energy cost of walking and running at extreme uphill and downhill slopes."
	# Metabolic cost of running as a 5th-order polynomial of gradient i (rise/run):
	#   C(i) = 155.4*i^5 - 30.4*i^4 - 43.3*i^3 + 46.3*i^2 + 19.5*i + 3.6  (J/kg/m)
	# minetti_ratio returns the flat-equivalent factor C(i)/C(0): how many flat metres
	# a metre on this grade costs. Gradient is clamped to Minetti's measured +/-45%
	# range; the factor is floored at 0.4 so a steep descent can't collapse distance.
	minetti_ratio : F64 -> F64
	minetti_ratio = |grade| {
		i = grade.max(-0.45).min(0.45)
		c = (155.4 * i * i * i * i * i) - (30.4 * i * i * i * i) - (43.3 * i * i * i) + (46.3 * i * i) + (19.5 * i) + 3.6
		(c / 3.6).max(0.4)
	}

	# flat-equivalent distance: each segment's delta-distance weighted by its grade
	# factor. dist = cumulative metres, alt = metres, index-aligned (Strava distance +
	# altitude streams). Segments with non-positive delta-distance (GPS jitter / pauses)
	# contribute nothing; fewer than two samples -> 0. Pace reuses Render.pace_per_dist.
	grade_adjusted_distance : List(F64), List(F64) -> F64
	grade_adjusted_distance = |dist, alt| {
		samples = List.map2(dist, alt, |d, a| { d, a })
		res = List.fold(
			samples,
			{ prev: Err(NoPrev), gad: 0.0 },
			|acc, s|
				match acc.prev {
					Err(_) => { prev: Ok(s), gad: acc.gad }
					Ok(p) => {
						dd = s.d - p.d
						if dd > 0.0 {
							grade = (s.a - p.a) / dd
							{ prev: Ok(s), gad: acc.gad + (dd * minetti_ratio(grade)) }
						} else {
							# backwards/jitter/pause: keep the last VALID point as prev so
							# this bad sample can't skew the next segment's distance or grade
							acc
						}
					}
				},
		)
		res.gad
	}

	# ── pace-based load: rTSS/sTSS reuse the power machinery, in SPEED units ─────
	# Working in m/s (not s/km) keeps IF = ngp_speed / threshold_speed the RIGHT way
	# round (faster = harder), and NGP is normalized_power over a grade-adjusted SPEED
	# stream — not a scalar. rTSS/sTSS are then tss_from_power with speed for watts.

	# s/km -> m/s (0 for a non-positive pace)
	pace_to_speed : F64 -> F64
	pace_to_speed = |pace_s_per_km|
		if (pace_s_per_km > 0.0) 1000.0 / pace_s_per_km else 0.0

	# What one (prev -> sample) interval represents — flat classification so the step
	# below reads as a four-case table. Streams MUST be equal-length and index-aligned
	# (the nested map2 silently truncates to the shortest). A non-advancing sample
	# (stop / jitter) re-anchors prev so its time drops out of the next speed. Swim:
	# pass a matching-length flat altitude list and it degrades to raw speed.
	#
	# `Gap` (dt above the fill bound the resampler was given) is deliberately NOT a
	# speed sample: the resampler already refuses to fill a gap that long, and
	# emitting the interval average would invent data for unrecorded time AND land
	# it as ONE sample carrying a minute of movement, which the 30-SAMPLE NP window
	# then weights as a single second. The two must be handed the same bound.
	pace_step_case : F64, F64, I64 -> [Moving, Stopped, NoTime, Gap]
	pace_step_case = |dt, dd, bound|
		if (dt <= 0.0) NoTime else if (dt > (bound).to_f64()) Gap else if (dd > 0.0) Moving else Stopped

	# grade-adjusted speed per interval, each carrying the REAL second it ends on, so a
	# rolling window over the result can tell contiguous seconds from stitched ones.
	grade_adjusted_speed_pairs : List(F64), List(F64), List(F64) -> List({ t : I64, v : F64 })
	grade_adjusted_speed_pairs = |time, dist, alt| grade_adjusted_speed_pairs_within(time, dist, alt, max_fill_gap)

	grade_adjusted_speed_pairs_within : List(F64), List(F64), List(F64), I64 -> List({ t : I64, v : F64 })
	grade_adjusted_speed_pairs_within = |time, dist, alt, bound| {
		td = List.map2(time, dist, |t, d| { t, d })
		samples = List.map2(td, alt, |x, a| { t: x.t, d: x.d, a })
		List.fold(
			samples,
			{ prev: Err(NoPrev), out: [] },
			|acc, s|
				match acc.prev {
					Err(_) => { prev: Ok(s), out: acc.out }
					Ok(p) => grade_step(acc.out, p, s, bound)
				},
		).out
	}

	grade_step = |out, p, s, bound| {
		dt = s.t - p.t
		dd = s.d - p.d
		match pace_step_case(dt, dd, bound) {
			# Not moving forward (a stop, or backwards GPS jitter) while time elapsed:
			# re-anchor to THIS sample so the non-productive interval is dropped from the
			# next segment's speed denominator — speed divides by Δt, so stopped time must
			# not deflate it. (A sub-threshold "creep" still emits a slow sample.)
			Stopped => { prev: Ok(s), out }
			# no time elapsed (duplicate/backwards timestamp): keep the existing anchor
			NoTime => { prev: Ok(p), out }
			# unrecorded stretch longer than max_fill_gap: re-anchor and emit nothing
			Gap => { prev: Ok(s), out }
			Moving => {
				grade = (s.a - p.a) / dd
				speed = (dd / dt) * minetti_ratio(grade)
				{ prev: Ok(s), out: List.append(out, { t: (s.t).round_to_i64_try().ok_or(0), v: speed }) }
			}
		}
	}

	grade_adjusted_speeds : List(F64), List(F64), List(F64) -> List(F64)
	grade_adjusted_speeds = |time, dist, alt|
		List.map(grade_adjusted_speed_pairs(time, dist, alt), |p| p.v)

	# Normalized Graded Pace as a SPEED (m/s): the grade-adjusted speed stream through
	# the same 30-SAMPLE-rolling / 4th-power machinery as NP. That window is 30 s only if
	# samples are ~1 Hz — the power path guarantees it via resample_1s; a caller here
	# must resample time/dist/alt to 1 Hz first (graded_speed_1s does), or a
	# variable-rate stream over-smooths NGP toward the mean. (Swim NSS: flat altitude.)
	normalized_graded_pace : List(F64), List(F64), List(F64) -> Try(F64, [TooShort])
	normalized_graded_pace = |time, dist, alt|
		normalized_power(grade_adjusted_speeds(time, dist, alt))

	# 1 Hz grade-adjusted speed stream from an aligned time/dist/alt triple
	# (Streams.dist_alt_time): resample dist & alt onto a 1 Hz base, THEN grade-adjust —
	# NGP's 30-sample window is 30 s only at 1 Hz. It reads every sample as recorded;
	# the stored pace numbers read pace_speed_1s, which collapses a GPS stream's
	# repeated distances before this runs.
	graded_speed_1s : List(F64), List(F64), List(F64) -> List({ t : I64, v : F64 })
	graded_speed_1s = |time, dist, alt| graded_speed_1s_within(time, dist, alt, max_fill_gap)

	# the same stream with the interval bound named by the caller (pace_fill_gap):
	# an interval up to `bound` seconds is recorded motion, a longer one a pause
	graded_speed_1s_within : List(F64), List(F64), List(F64), I64 -> List({ t : I64, v : F64 })
	graded_speed_1s_within = |time, dist, alt, bound| {
		to_samples = |vals| List.map2(time, vals, |t, v| { t: (t).round_to_i64_try().ok_or(0), v })
		# LINEAR, not held: distance is cumulative, so holding it flat and differencing
		# would emit one spike per recording interval instead of a steady speed.
		dist_1s = Series.resample_1s_pairs_within(to_samples(dist), Interpolate, bound)
		alt_1s = Series.resample_1s_pairs_within(to_samples(alt), Interpolate, bound)
		# REAL elapsed seconds, not list indices: across an unfilled pause the index is off
		# by the whole pause, which would divide the distance covered by dt = 1.
		time_1s = List.map(dist_1s, |p| (p.t).to_f64())
		grade_adjusted_speed_pairs_within(time_1s, List.map(dist_1s, |p| p.v), List.map(alt_1s, |p| p.v), bound)
	}

	# The longest sample interval a sport's pace stream counts as recorded motion.
	# Strava streams a pool swim one sample per length, so its time stream steps
	# by a length's duration: half a minute for 25 m, and 120 s covers a 50 m
	# length at 4:00/100m. Every interval of such a stream is longer than the
	# 1 Hz bound, and under it a pool swim would carry no speed at all. Every
	# other sport records about once a second, where an interval past the 1 Hz
	# bound is a dropout or a pause.
	swim_length_gap_s : I64
	swim_length_gap_s = 120

	pace_fill_gap : Str -> I64
	pace_fill_gap = |sport| if (Sports.canonical(sport) == "Swim") swim_length_gap_s else max_fill_gap

	# The longest span without distance gained that a swim's continuous stretch
	# survives: a rule on the stream, since the engine fetches no `moving`
	# stream and distance is the only signal it has of a stop. A rest at the
	# wall is an interval with no distance gained, its seconds filled flat. A
	# turn is not: a per-length stream has no sample inside a turn, and a
	# 1 Hz stream shows one as a second or two without gain. So a swim's
	# stretch survives up to 5 s without distance gained and ends at 6 s,
	# which keeps a set of fast lengths with rests between them from reading
	# as one sustained swim at the lengths' speed.
	swim_turn_s : I64
	swim_turn_s = 5

	# the break_s a sport's pace bests roll with (best_rolling_mean_moving_within):
	# a break of dt wall seconds holds dt - 1 seconds without distance gained
	pace_break_s : Str -> I64
	pace_break_s = |sport| if (Sports.canonical(sport) == "Swim") swim_turn_s + 1 else max_sample_gap_s

	# rTSS / sTSS: the power formula with speed for watts — IF = ngp_speed /
	# threshold_speed, IF^exp x hours x 100; 1 h at threshold = 100 for any exponent.
	# The exponent is per-sport (Sports.pace_tss_exponent): running resistance is near
	# linear in speed so it keeps 2 (TrainingPeaks rTSS); swimming fights drag, which
	# rises with v^3, so it uses 3 (TP sSS). Squaring a swim would under-score hard
	# sets by ~20% (at IF 1.2: 144 vs 173 per hour).
	pace_tss : { ngp_speed : F64, threshold_speed : F64, dur_s : F64, exponent : F64 } -> F64
	pace_tss = |{ ngp_speed, threshold_speed, dur_s, exponent }|
		if threshold_speed <= 0.0 {
			0.0
		} else {
			intensity = ngp_speed / threshold_speed
			(dur_s / 3600.0) * intensity.pow(exponent) * 100.0
		}

	# ── an erg's pace, read as the watts it restates ────────────────────
	# Concept2's watts calculator (concept2.com/training/watts-calculator)
	# states watts = 2.80 / pace^3 and pace = (2.80 / watts)^(1/3), pace in
	# seconds per metre, for its RowErg, SkiErg and BikeErg: the monitor
	# measures the flywheel's power and displays the split that power
	# implies. At a speed v in metres per second that is 2.80 * v^3, so an
	# erg's power and its pace are one quantity, and an erg has one
	# threshold, its FTP in watts, on the scale its measured watts read. An
	# erg of another make restates its power with another constant, so a row
	# with no watts reads its pace as Concept2 watts times the athlete's own
	# erg scale (erg_scale), and the erg's threshold pace is the pace whose
	# Concept2 watts are the FTP over that scale.
	concept2_watts : F64 -> F64
	concept2_watts = |speed| if (speed > 0.0) 2.80 * speed * speed * speed else 0.0

	# the SQL twin of concept2_watts over a speed expression; the constant is
	# our own, so the splice is safe
	concept2_watts_sql : Str -> Str
	concept2_watts_sql = |v| "(2.8 * (${v}) * (${v}) * (${v}))"

	# the speed whose Concept2 watts are `watts`, 0 for none
	concept2_speed : F64 -> F64
	concept2_speed = |watts| if (watts > 0.0) (watts / 2.80).pow(1.0 / 3.0) else 0.0

	# The fastest second an erg's speed series may hold, in metres per
	# second; a faster one is a recording fault and is dropped before its
	# speed becomes watts, as heart rate outside 35-220 bpm is (valid_hr).
	# 10 m/s is a 0:50 split and 2,800 W, faster than any stroke in the
	# fastest sprint on record (erg_record_speed), and the cube makes one
	# second past it outweigh an hour of rowing in a normalized power.
	erg_max_speed : F64
	erg_max_speed = 10.0

	# The fastest three seconds an erg's speed series may hold on average.
	# The highest erg power on record is the 1,818 W peak of Loic
	# Schalbetter's 12.1 s 100 m on a Concept2 with slides
	# (boxrox.com/?p=235528), 8.66 m/s by Concept2's formula; 9.0 m/s, 2,041 W,
	# clears it, and no three consecutive seconds of a row average more than
	# any stroke's peak. Three that do are a recording fault spreading one
	# jump of distance over a few seconds, each of them under erg_max_speed,
	# and all three are dropped. A sprint, a power ten or an interval with
	# stops between its pieces stays under it however fast it is against the
	# rowing around it.
	erg_record_speed : F64
	erg_record_speed = 9.0

	# An erg row's 1 Hz speed series as the Concept2 watts it restates, each
	# second faster than erg_max_speed dropped, and then every second of
	# three consecutive ones whose mean is faster than erg_record_speed.
	erg_watts_pairs : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	erg_watts_pairs = |speed_pairs| {
		capped = List.keep_if(speed_pairs, |p| p.v <= erg_max_speed)
		at = |j|
			match List.get(capped, j) {
				Ok(p) => Ok(p)
				Err(_) => Err(Missing)
			}
		# whether the three seconds from index j on are consecutive and a fault
		fault_from = |j|
			match (at(j), at(j + 1), at(j + 2)) {
				(Ok(a), Ok(b), Ok(c)) => c.t - a.t == 2 and (a.v + b.v + c.v) / 3.0 > erg_record_speed
				_ => Bool.False
			}
		faults = List.map_with_index(capped, |_, j| fault_from(j))
		flagged = |j| (List.get(faults, j)) ?? Bool.False
		kept = List.keep_if(
			List.map_with_index(capped, |p, i| { p, i }),
			|x| !(flagged(x.i) or (x.i >= 1 and flagged(x.i - 1)) or (x.i >= 2 and flagged(x.i - 2))),
		)
		List.map(kept, |x| { t: x.p.t, v: concept2_watts(x.p.v) })
	}

	# ── the athlete's own erg scale ─────────────────────────────────────
	# One erg row that records both watts and distance, as the scale reads
	# it: `at` its start in seconds and `ratio` its measured normalized power
	# over the normalized power of the Concept2 watts its pace restates.
	ErgRatioRow : { id : I64, at : I64, ratio : F64 }

	# the rows nearest a session that its erg scale reads, and the fewest it
	# reads one from
	erg_scale_rows : U64
	erg_scale_rows = 20

	erg_scale_min : U64
	erg_scale_min = 5

	# The athlete's erg scale at a time: the median ratio of the erg_scale_rows
	# rows with both watts and distance nearest it in start time, earlier or
	# later, the earlier and then the lower id first at an equal distance,
	# when at least erg_scale_min exist. With fewer, the scale is not known,
	# and every erg row with a distance stream scores on the Concept2 watts
	# its pace restates, measured or not, so one scale holds. `rows` come in
	# ascending start time, then id (Db.erg_ratio_rows!): the nearest are
	# found from where the time falls, among the erg_scale_rows on either
	# side of it, so no row's lookup sorts the history.
	erg_scale : List(ErgRatioRow), I64 -> Try(F64, [TooFew])
	erg_scale = |rows, at| {
		k = first_at_or_after(rows, at, 0, List.len(rows))
		from = if (k > erg_scale_rows) k - erg_scale_rows else 0
		around = List.sublist(rows, { start: from, len: k - from + erg_scale_rows })
		ordered = List.sort_with(
			around,
			|a, b| {
				da = (a.at - at).abs()
				db = (b.at - at).abs()
				if (da < db) Before
				else if (da > db) After
				else if (a.at < b.at) Before
				else if (a.at > b.at) After
				else if (a.id < b.id) Before
				else if (a.id > b.id) After
				else Same
			},
		)
		near = List.take_first(ordered, erg_scale_rows)
		if (List.len(near) < erg_scale_min) Err(TooFew) else Ok(median_of(List.map(near, |r| r.ratio)))
	}

	# the index of the first of `rows` (ascending start time) starting at or
	# after `at` within [lo, hi), hi when none does
	first_at_or_after : List(ErgRatioRow), I64, U64, U64 -> U64
	first_at_or_after = |rows, at, lo, hi|
		if lo >= hi {
			lo
		} else {
			mid = lo + (hi - lo) // 2
			match List.get(rows, mid) {
				Ok(r) if r.at < at => first_at_or_after(rows, at, mid + 1, hi)
				_ => first_at_or_after(rows, at, lo, mid)
			}
		}

	# How an erg row (Sports.erg_paced, not on the water) reads its watts.
	# Once the athlete's scale is known (erg_scale), a row with measured watts
	# scores on them and a row with a speed series and no watts reads its pace
	# as Concept2 watts times the scale. While it is not known, the FTP is
	# derived from one kind of row so that it reads one scale: the rows with
	# a speed series when any exist (every erg row with distance then reads
	# its pace as Concept2 watts, measured watts or not), else the rows with
	# watts alone. A row of the other kind, watts and no speed series while
	# rows with one exist, still scores on its watts against that FTP, sets
	# no power best, and is labelled unverified (erg_unverified_load_model).
	ErgKind : [Measured, Formula, Scaled, Unverified]

	erg_kind : { has_watts : Bool, has_speed : Bool, scale_known : Bool, speed_rows : Bool } -> ErgKind
	erg_kind = |r|
		if r.scale_known {
			if (r.has_watts or !r.has_speed) Measured else Scaled
		} else if r.has_speed {
			Formula
		} else if r.speed_rows {
			Unverified
		} else {
			Measured
		}

	# the scale an erg row is scored with and stores: erg_scale at its start,
	# 0 for none (a row whose start does not read as a time, or too few rows
	# to read one from)
	erg_scale_at : List(ErgRatioRow), I64 -> F64
	erg_scale_at = |rows, at| if (at == 0) 0.0 else (erg_scale(rows, at) ?? 0.0)

	# The intensity factor a steady speed carries against a sport's threshold
	# speed: the ratio of their Concept2 watts for an erg-paced sport, the
	# speed ratio for every other. 0 without a threshold.
	pace_intensity : Str, F64, F64 -> F64
	pace_intensity = |sport, speed, threshold|
		if threshold <= 0.0 {
			0.0
		} else {
			r = speed / threshold
			if (Sports.erg_paced(sport)) r * r * r else r
		}

	# The load of a steady speed held for dur_s against a sport's threshold
	# speed, as the pace rung scores it: an erg-paced sport's by the power
	# formula on the Concept2 watts of both (the threshold's being the FTP),
	# every other sport's by its pace exponent.
	steady_pace_load : Str, F64, F64, F64 -> F64
	steady_pace_load = |sport, speed, threshold, dur_s|
		if (Sports.erg_paced(sport))
			tss_from_power({ np: concept2_watts(speed), ftp: concept2_watts(threshold), dur_s })
		else
			pace_tss({ ngp_speed: speed, threshold_speed: threshold, dur_s, exponent: Sports.pace_tss_exponent(sport) })

	# The signal a session's intensity split reads: the one its load was
	# scored from. A session scored from an erg's pace (erg_load_model)
	# splits on its Concept2 watts, a measured power stream on its watts, a
	# pool swim with laps on its laps, an erg row without watts on its
	# Concept2 watts, and any other session on its speed. Each power-like
	# signal is split against the FTP in force.
	split_source : { model : Str, measured_watts : Bool, erg : Bool, laps : Bool } -> [ErgWatts, Watts, Laps, Speed]
	split_source = |s|
		if (s.model == erg_load_model) ErgWatts
		else if (s.measured_watts) Watts
		else if (s.laps) Laps
		else if (s.erg) ErgWatts
		else Speed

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

	# The graded 1 Hz speed every stored pace number reads: bests, the
	# threshold derived from them, NGP and the load it scores, the pace
	# split, decoupling. A watch's GPS moves its distance a few metres at a
	# time, samples one to three seconds apart, so every sample that comes
	# before the next step repeats the last distance. Such a sample carries
	# nothing a missing sample would not, so it is bridged the way the
	# resampler bridges a missing one: a stretch without distance gained up
	# to the sport's still bound (pace_still_s) is motion, its next step
	# spread over the whole stretch, and a longer one is a stop. The graded
	# speed without the collapse drops every second without gain as a stop
	# and credits each step to its last second alone, so it reads faster than
	# the distance covered over the same seconds, the more so the slower the
	# pace. Over the collapsed series a window's mean speed is the distance
	# it covered over its seconds. Splits, distances and every value shown
	# from the stream still read it as recorded.
	pace_speed_1s : List(F64), List(F64), List(F64), Str -> List({ t : I64, v : F64 })
	pace_speed_1s = |time, dist, alt, sport| {
		still = collapse_still(time, dist, alt, pace_still_s(sport))
		graded_speed_1s_within(still.time, still.dist, still.alt, pace_fill_gap(sport))
	}

	# The longest stretch without distance gained that a sport's pace series
	# counts as motion. A 1 Hz stream's repeated distance is a GPS step not
	# yet taken, up to the fill bound past which the resampler stops
	# bridging. A swim's is a turn at most (swim_turn_s): a rest at the wall
	# is a stretch without distance gained too, and bridging it would sell a
	# set of fast lengths as one sustained swim at the set's average speed.
	pace_still_s : Str -> I64
	pace_still_s = |sport| if (Sports.canonical(sport) == "Swim") swim_turn_s else max_fill_gap

	# The pace detector's input: the same collapse with one bound for both
	# the stretch and the fill, so a swim's rests read as slow lengths and
	# the detector sees its recoveries. Edges and segment levels read it.
	pace_detect_1s : List(F64), List(F64), List(F64), I64 -> List({ t : I64, v : F64 })
	pace_detect_1s = |time, dist, alt, bound| {
		still = collapse_still(time, dist, alt, bound)
		graded_speed_1s_within(still.time, still.dist, still.alt, bound)
	}

	# the samples left when each stretch without distance gained, no longer
	# than `bound` seconds from the sample that last gained to the one that
	# next gains, keeps only its first sample; a longer stretch, and one the
	# stream ends in, keeps every sample
	collapse_still : List(F64), List(F64), List(F64), I64 -> { time : List(F64), dist : List(F64), alt : List(F64) }
	collapse_still = |time, dist, alt, bound| {
		samples = List.map2(List.map2(time, dist, |t, d| { t, d }), alt, |x, a| { t: x.t, d: x.d, a })
		walked = List.fold(
			samples,
			{ out: [], anchor: Err(NoAnchor), held: [] },
			|acc, s|
				match acc.anchor {
					Err(_) => { out: [s], anchor: Ok(s), held: [] }
					Ok(p) =>
						if s.d <= p.d {
							{ out: acc.out, anchor: acc.anchor, held: List.append(acc.held, s) }
						} else {
							kept = if (s.t - p.t <= (bound).to_f64()) acc.out else List.concat(acc.out, acc.held)
							{ out: List.append(kept, s), anchor: Ok(s), held: [] }
						}
				},
		)
		all = List.concat(walked.out, walked.held)
		{ time: List.map(all, |s| s.t), dist: List.map(all, |s| s.d), alt: List.map(all, |s| s.a) }
	}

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
	# arrays, index for index, a null as the -99999 sentinel.
	pool_length : List(Laps.Lap), List(F64), List(F64) -> [Known(F64), Unknown]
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
							(Ok(d0), Ok(d1), Ok(t0), Ok(t1)) if d0 >= 0.0 and d1 > d0 and t0 >= 0.0 => Ok(t1 - t0)
							_ => Err(NoGain)
						},
				)
				in_range = l.start_index >= 0 and l.end_index < U64.to_i64_wrap(List.len(dist))
				if !in_range or List.is_empty(steps) or List.any(steps, |dt| dt <= I64.to_f64(swim_turn_s)) {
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
	pool_reading : [NoPositions, Positions, NotStored], List(Laps.Lap), List(F64), List(F64) -> [Known(F64), Unknown]
	pool_reading = |route, laps, time, dist|
		match route {
			NoPositions => pool_length(laps, time, dist)
			_ => Unknown
		}

	# one open-water lap on a GPS stream sampled every 10 s, evenly enough
	# that the per-length reading alone would call it a 25 m pool
	expect {
		ow = [{ start_s: 0, elapsed_s: 40, distance_m: 100.0, start_index: 0, end_index: 4 }]
		time = [0.0, 10.0, 20.0, 30.0, 40.0]
		dist = [0.0, 25.0, 50.0, 75.0, 100.0]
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
		time = [0.0, 20.0, 40.0, 60.0, 80.0, 101.0, 125.0, 140.0, 152.0]
		dist = [0.0, 25.0, 50.0, 75.0, 100.0, 112.5, 125.0, 150.0, 150.0]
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
		pool_length(one_hz, [0.0, 1.0, 2.0, 3.0, 4.0], [0.0, 1.0, 2.0, 3.0, 4.0]) == Unknown
			and pool_length(
				[{ start_s: 0, elapsed_s: 40, distance_m: 50.0, start_index: 0, end_index: 2 }, { start_s: 40, elapsed_s: 40, distance_m: 50.0, start_index: 2, end_index: 3 }],
				[0.0, 20.0, 40.0, 80.0],
				[0.0, 25.0, 50.0, 100.0],
			)
				== Unknown
	}

	# a rest of three seconds still ends a stretch of the lap series at the
	# laps' break, where a swim's turn bound would stitch the two intervals
	expect {
		laps = [
			{ start_s: 0, elapsed_s: 10, distance_m: 12.0, start_index: 0, end_index: 1 },
			{ start_s: 10, elapsed_s: 3, distance_m: 0.0, start_index: 1, end_index: 2 },
			{ start_s: 13, elapsed_s: 10, distance_m: 12.0, start_index: 2, end_index: 3 },
		]
		s = Laps.speed_1s(laps)
		at_laps = best_window_moving_within(s, 15, Laps.rest_break_s).is_ok()
		at_turn = best_window_moving_within(s, 15, pace_break_s("Swim")).is_ok()
		!at_laps and at_turn
	}

	# inclusive-prefix sums with a leading 0, so mean over [i, j) is O(1)
	prefix_sums : List(F64) -> List(F64)
	prefix_sums = |xs|
		List.fold(xs, [0.0.F64], |acc, x| List.append(acc, last_or_zero(acc) + x))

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
										acc + (if (dt > max_sample_gap_s) max_sample_gap_s else dt)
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
			Ok(rest) => best_rolling_mean_1s(rest, window)
			Err(NotReached) => Err(NotReached)
		}

	post_moving_best : List({ t : I64, v : F64 }), U64, U64 -> Try(F64, [NotReached, TooShort])
	post_moving_best = |speed_pairs, threshold_s, window| post_moving_best_within(speed_pairs, threshold_s, window, max_sample_gap_s)

	post_moving_best_within : List({ t : I64, v : F64 }), U64, U64, I64 -> Try(F64, [NotReached, TooShort])
	post_moving_best_within = |speed_pairs, threshold_s, window, break_s|
		match after_moving(speed_pairs, threshold_s) {
			Ok(rest) => best_rolling_mean_moving_within(rest, window, break_s)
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

	# ── fitness per sport family ────────────────────────────────────────
	# The combined CTL/ATL recurrence, run once per family over that
	# family's own scored load. A family's walk starts on its first loaded
	# day, so it has no entry before it was ever trained rather than a zero
	# that reads as detraining, and a day without its load decays it as a
	# rest day decays the combined series. The recurrence is linear in load
	# and every walk starts from zero, so on any day the families' CTLs sum
	# to the combined CTL and their ATLs to the combined ATL.
	#
	# Only families with load inside [lo, hi] are reported; a family last
	# trained before the window is absent from it. Families appear in the
	# order their first load arrives in `loads`.
	FamilyDay : { family : Str, tss : F64, ctl : F64, atl : F64 }

	family_fitness : List({ day : I64, family : Str, tss : F64 }), I64, I64 -> List({ day : I64, families : List(FamilyDay) })
	family_fitness = |loads, lo, hi| {
		scored = List.keep_if(loads, |l| l.tss > 0.0)
		names = List.fold(scored, [], |acc, l| if (List.contains(acc, l.family)) acc else List.append(acc, l.family))
		active = List.keep_if(names, |n| List.any(scored, |l| l.family == n and l.day >= lo and l.day <= hi))
		series = List.map(active, |n| family_walk(List.keep_if(scored, |l| l.family == n), n, lo, hi))
		span = if (hi >= lo) (hi - lo + 1).to_u64_wrap() else 0
		Iter.fold(
			(0.U64..<span).iter(),
			[],
			|acc, i| {
				d = lo + (i).to_i64_wrap()
				List.append(acc, { day: d, families: List.keep_oks(series, |s| Dict.get(s, d)) })
			},
		)
	}

	family_walk : List({ day : I64, family : Str, tss : F64 }), Str, I64, I64 -> Dict(I64, FamilyDay)
	family_walk = |fam_loads, family, lo, hi| {
		by_day = List.fold(fam_loads, Dict.empty(), |acc, l| Dict.insert(acc, l.day, Dict.get(acc, l.day).ok_or(0.0) + l.tss))
		start = List.fold(fam_loads, hi, |m, l| m.min(l.day))
		span = if (hi >= start) (hi - start + 1).to_u64_wrap() else 0
		Iter.fold(
			(0.U64..<span).iter(),
			{ ctl: 0.0.F64, atl: 0.0.F64, out: Dict.empty() },
			|acc, i| {
				d = start + (i).to_i64_wrap()
				tss = Dict.get(by_day, d).ok_or(0.0)
				step = load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss })
				out = if (d >= lo) Dict.insert(acc.out, d, { family, tss, ctl: step.ctl, atl: step.atl }) else acc.out
				{ ctl: step.ctl, atl: step.atl, out }
			},
		).out
	}

	# Each family's fitness on day `hi`, for every family with load in
	# [lo, hi] (family_fitness), beside the last day in that span it carried
	# load: the fittest family first, and families of equal fitness in the
	# order family_fitness lists them. Fatigue stays whole-body, so no
	# family's fatigue is reported here.
	family_standing : List({ day : I64, family : Str, tss : F64 }), I64, I64 -> List({ family : Str, ctl : F64, last_day : I64 })
	family_standing = |loads, lo, hi| {
		on_hi = match List.last(family_fitness(loads, lo, hi)) {
			Ok(d) => d.families
			Err(_) => []
		}
		last_of = |fam| List.fold(loads, lo, |m, l| if (l.family == fam and l.tss > 0.0 and l.day <= hi) m.max(l.day) else m)
		ranked = List.map_with_index(on_hi, |f, i| { family: f.family, ctl: f.ctl, last_day: last_of(f.family), i })
		sorted = List.sort_with(ranked, |a, b| if (a.ctl > b.ctl) Before else if (a.ctl < b.ctl) After else if (a.i < b.i) Before else if (a.i > b.i) After else Same)
		List.map(sorted, |r| { family: r.family, ctl: r.ctl, last_day: r.last_day })
	}

	# ── GPS road-run fixtures, read by the top-level expects and by WorkRest's ──

	# each moving second's speed in centimetres a second, leg after leg
	gps_seconds : List({ secs : I64, cms : I64 }) -> List(I64)
	gps_seconds = |legs| List.join(List.map(legs, |l| List.repeat(l.cms, I64.to_u64_wrap(l.secs))))

	# the recording gps_run describes, of one speed for each moving second
	gps_record : I64, List(I64), List({ at : I64, secs : I64, paused : Bool }) -> { time : List(F64), dist : List(F64) }
	gps_record = |seed, moving, stops| {
		clock = List.fold(
			moving,
			{ out: [], m: 0.I64 },
			|acc, cms| {
				halt = List.join(List.map(List.keep_if(stops, |s| s.at == acc.m), |s| List.repeat({ cms: 0.I64, rec: !(s.paused) }, I64.to_u64_wrap(s.secs))))
				{ out: List.append(List.concat(acc.out, halt), { cms, rec: True }), m: acc.m + 1 }
			},
		).out
		walked = List.fold(
			clock,
			{ time: [], dist: [], e: 0.I64, cum: 0.I64, next: 0.I64, x: seed },
			|acc, s| {
				take = acc.e == acc.next
				x = if (take) (acc.x * 1103515245 + 12345) % 2147483648 else acc.x
				kept = take and s.rec
				{
					time: if (kept) List.append(acc.time, acc.e.to_f64()) else acc.time,
					dist: if (kept) List.append(acc.dist, ((acc.cum // 700) * 7).to_f64()) else acc.dist,
					e: acc.e + 1,
					cum: acc.cum + s.cms,
					next: if (take) acc.e + 1 + (x // 65536) % 3 else acc.next,
					x,
				}
			},
		)
		{ time: walked.time, dist: walked.dist }
	}

	# stops at lights and turns, 5 to 40 seconds, some recorded standing still
	# and some paused
	gps_stops : List({ at : I64, secs : I64, paused : Bool })
	gps_stops = [
		{ at: 400, secs: 25, paused: False },
		{ at: 1000, secs: 15, paused: False },
		{ at: 1400, secs: 30, paused: True },
		{ at: 2100, secs: 5, paused: True },
		{ at: 2400, secs: 40, paused: False },
		{ at: 2800, secs: 8, paused: False },
	]

	# The moving seconds of `moving` as a road run puts them: every 240th
	# second starts a turn of 4 seconds at two fifths of the speed, and every
	# 700th second, offset by 350, starts a GPS jump of 2 seconds that adds
	# 6 m a second to the distance.
	gps_rough : List(I64) -> List(I64)
	gps_rough = |moving|
		List.map_with_index(
			moving,
			|cms, i| {
				k = i % 700
				if (i % 240 < 4) cms * 2 // 5 else if (k == 350 or k == 351) cms + 600 else cms
			},
		)
}

# ── tests ───────────────────────────────────────────────────────────

# lens selection: power ride -> Ef, run with pace+HR -> SpeedHr, rated strength -> Rpe
expect {
	row = |sport, np, dist, mt, rpe| { name: "X", date: "2025-01-01", sport, distance_m: dist, moving_time: mt, np_w: np, avg_hr: 150.0, avg_hr_scored: 150.0, rpe, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Metrics.progress_lens([row("Ride", 200.0, 0.0, 3600, 0.0)]) == Ef
		and Metrics.progress_lens([row("Run", 0.0, 10000.0, 3000, 0.0)]) == SpeedHr
		and Metrics.progress_lens([row("WeightTraining", 0.0, 0.0, 2700, 7.0)]) == Rpe
		and Metrics.progress_lens([row("Workout", 0.0, 0.0, 2700, 0.0)]) == Unscorable
}

# EF is only comparable between rows whose np_w really is NORMALIZED power. Our stream NP and
# Strava weighted watts qualify; plain avg_watts does not — it is a different metric wearing
# the same column, and trending it against NP invents an improvement. Same watts, same HR:
# provenance alone decides.
expect {
	row = |lm| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: 200.0, avg_hr: 150.0, avg_hr_scored: 150.0, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: lm, decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Metrics.lens_score(Ef, row("power_stream")).is_ok()
		and Metrics.lens_score(Ef, row("avg_watts")).is_err()
		and Metrics.lens_score(Ef, row("weighted_watts")).is_ok()
}

# ...and the same two lenses refuse an IMPOSSIBLE heart rate. `valid_hr`'s own
# expects pin the predicate, not its use; these are the only guard on the lenses
# themselves using it instead of `avg_hr > 0.0`.
expect {
	hr_row = |hr| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 12000.0, moving_time: 3600, np_w: 200.0, avg_hr: hr, avg_hr_scored: hr, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Metrics.lens_score(Ef, hr_row(150.0)).is_ok()
		and Metrics.lens_score(Ef, hr_row(18.0)).is_err()
		and Metrics.lens_score(SpeedHr, hr_row(150.0)).is_ok()
		and Metrics.lens_score(SpeedHr, hr_row(18.0)).is_err()
}

# ...and that the lenses read `avg_hr_scored` rather than `avg_hr`. Every other
# fixture sets the two equal — the one shape that cannot tell them apart. These rows
# disagree in BOTH directions, so neither substitution passes: stored impossible with
# a fine stream must SCORE from the stream (200/147.7); stored fine with an
# impossible stream must REFUSE, not fall back to the summary.
expect {
	split = |stored, stream| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 12000.0, moving_time: 3600, np_w: 200.0, avg_hr: stored, avg_hr_scored: stream, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	scored = match Metrics.lens_score(Ef, split(86.4, 147.7)) {
		Ok(v) => v
		Err(_) => 0.0
	}
	(scored - 200.0 / 147.7).abs() < 0.000001
		and Metrics.lens_score(Ef, split(150.0, 18.0)).is_err()
		and Metrics.lens_score(SpeedHr, split(86.4, 147.7)).is_ok()
		and Metrics.lens_score(SpeedHr, split(150.0, 18.0)).is_err()
}

# swim TSS cubes the speed ratio (drag), running squares it. At IF 1.2 for one hour that is
# 173 vs 144 — the square under-scores hard swim sets by ~20%.
expect {
	swim = Metrics.pace_tss({ ngp_speed: 1.2, threshold_speed: 1.0, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Swim") })
	run = Metrics.pace_tss({ ngp_speed: 1.2, threshold_speed: 1.0, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Run") })
	(swim - 172.8).abs() < 0.01 and (run - 144.0).abs() < 0.01
}

# at threshold both are 100 regardless of exponent — the curves only diverge off threshold
expect {
	swim = Metrics.pace_tss({ ngp_speed: 1.0, threshold_speed: 1.0, dur_s: 3600.0, exponent: 3.0 })
	(swim - 100.0).abs() < 0.001
}

# THE gap-cap guarantee: a gap longer than
# max_sample_gap_s must contribute AT MOST max_sample_gap_s, never its full length. Two
# samples 100 s apart, both hard, credit 30 s of hard work — not 100. Without this cap a
# paused ride would bank the whole stop as whatever intensity resumed after it.
expect {
	far_apart = [{ t: 0.I64, v: 300.0.F64 }, { t: 100.I64, v: 300.0.F64 }]
	r = Metrics.time_in_power_intensity(far_apart, 250.0)
	r.hard_s == 30 and r.easy_s == 0 and r.moderate_s == 0
}

# the same cap on the pace path — one implementation, so one guarantee
expect {
	far_apart = [{ t: 0.I64, v: 5.0.F64 }, { t: 100.I64, v: 5.0.F64 }]
	r = Metrics.time_in_pace_intensity(far_apart, 4.0)
	r.hard_s == 30
}

# a gap exactly AT the cap is fully credited — the boundary is inclusive
expect {
	at_cap = [{ t: 0.I64, v: 300.0.F64 }, { t: 30.I64, v: 300.0.F64 }]
	Metrics.time_in_power_intensity(at_cap, 250.0).hard_s == 30
}

# coasting is excluded from the intensity split, not counted as easy. 60 s pedalling at
# 100 W (easy vs FTP 250) then 60 s freewheeling at 0 W: easy is 60 s, not 120 s, and the
# buckets sum to pedalling time. Counting the descent as "easy" would make a
# descent-heavy ride read as far more polarized than it really is.
expect {
	ride = List.map_with_index(
		List.repeat(0.0, 121),
		|_, i| {
			t: (i).to_i64_wrap(),
			v: (if (i < 60) 100.0 else 0.0),
		},
	)
	pi = Metrics.time_in_power_intensity(ride, 250.0)
	pi.easy_s == 59 and pi.moderate_s == 0 and pi.hard_s == 0
}

# a hard effort still lands in hard, and real pedalling either side is not lost
expect {
	ride = List.map_with_index(List.repeat(0.0, 61), |_, i| { t: (i).to_i64_wrap(), v: 240.0.F64 })
	pi = Metrics.time_in_power_intensity(ride, 250.0)
	pi.hard_s == 60 and pi.easy_s == 0
}

# resample_1s_pairs orders its input first — sorting the streams that need it, skipping the
# sort for the ones already ascending. Dropping an out-of-order sample WITHOUT advancing
# the anchor lets a single large stray timestamp swallow every sample after it.
# Same samples, shuffled: the result must be identical to the ordered case, which is exactly
# the guarantee the skip must not break.
expect {
	ordered = [{ t: 0.I64, v: 0.0.F64 }, { t: 1.I64, v: 4.0.F64 }, { t: 2.I64, v: 8.0.F64 }]
	shuffled = [{ t: 2.I64, v: 8.0.F64 }, { t: 0.I64, v: 0.0.F64 }, { t: 1.I64, v: 4.0.F64 }]
	Metrics.resample_1s_pairs(ordered, Interpolate) == Metrics.resample_1s_pairs(shuffled, Interpolate)
}

# the ascending check that decides whether sorting is needed at all
expect {
	up = [{ t: 0.I64, v: 1.0.F64 }, { t: 1.I64, v: 2.0.F64 }, { t: 5.I64, v: 3.0.F64 }]
	down = [{ t: 5.I64, v: 1.0.F64 }, { t: 1.I64, v: 2.0.F64 }]
	dup = [{ t: 3.I64, v: 1.0.F64 }, { t: 3.I64, v: 2.0.F64 }]
	# equal timestamps are still ascending — the resample fold treats them as duplicates,
	# and sorting them would only shuffle equal keys
	Metrics.ascending_by_t(up) and !Metrics.ascending_by_t(down) and Metrics.ascending_by_t(dup) and Metrics.ascending_by_t([])
}

# sorted_by_t returns an ordered list either way — the skip must never change the result
expect {
	up = [{ t: 0.I64, v: 1.0.F64 }, { t: 1.I64, v: 2.0.F64 }, { t: 2.I64, v: 3.0.F64 }]
	down = [{ t: 2.I64, v: 3.0.F64 }, { t: 0.I64, v: 1.0.F64 }, { t: 1.I64, v: 2.0.F64 }]
	Metrics.sorted_by_t(up) == up and Metrics.sorted_by_t(down) == up
}

# a stray far-future sample does not eat the rest of the stream
expect {
	stray = [{ t: 0.I64, v: 0.0.F64 }, { t: 999.I64, v: 99.0.F64 }, { t: 1.I64, v: 4.0.F64 }, { t: 2.I64, v: 8.0.F64 }]
	pts = Metrics.resample_1s_pairs(stray, Interpolate)
	# 0,1,2 all survive (the 999 sample is a pause, kept but not filled)
	List.len(pts) == 4
}

# CTL/ATL convergence over MANY days — every other load test walks a single step, which
# cannot catch a wrong time constant. 42 consecutive days at TSS 100 from zero:
#   CTL = 100 * (1 - e^-1) = 63.21   (one full time constant — the textbook 63.2%)
#   ATL = 100 * (1 - e^-6) = 99.75   (six of its own, essentially converged)
# With the correct alpha these ARE the closed-form values; a 1/tau factor gives 63.66
# and 99.85, close enough to look right, which is why the pin is to the closed form.
# TSB is deeply negative because fatigue has caught up and fitness has not.
expect {
	final = Iter.fold((0.U64..<42).iter(), { ctl: 0.0.F64, atl: 0.0.F64, tsb: 0.0.F64 }, |acc, _|
		Metrics.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: 100.0 }))
	(final.ctl - 63.21).abs() < 0.05
		and (final.atl - 99.75).abs() < 0.05
		and (final.tsb - (final.ctl - final.atl)).abs() < 0.001
		and final.tsb < -30.0
}

# a rest day decays both: no TSS means CTL and ATL both fall, and ATL falls faster (7 vs 42),
# so form RISES on rest — the whole point of the model
expect {
	trained = Iter.fold((0.U64..<42).iter(), { ctl: 0.0.F64, atl: 0.0.F64, tsb: 0.0.F64 }, |acc, _|
		Metrics.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: 100.0 }))
	rested = Metrics.load_step({ ctl_prev: trained.ctl, atl_prev: trained.atl, tss: 0.0 })
	rested.ctl < trained.ctl and rested.atl < trained.atl and rested.tsb > trained.tsb
}

# hrTSS per-hour weights follow Friel: 30 / 55 / 70 / 80 / 100. One hour in each zone,
# one zone at a time, so every weight is pinned and not only Z2's.
expect {
	hour = |z| Metrics.hr_tss(z)
	zero = { z1: 0, z2: 0, z3: 0, z4: 0, z5: 0 }
	(hour({ ..zero, z1: 3600 }) - 30.0).abs() < 0.001
		and (hour({ ..zero, z2: 3600 }) - 55.0).abs() < 0.001
		and (hour({ ..zero, z3: 3600 }) - 70.0).abs() < 0.001
		and (hour({ ..zero, z4: 3600 }) - 80.0).abs() < 0.001
		and (hour({ ..zero, z5: 3600 }) - 100.0).abs() < 0.001
}

# critical_power refuses a physically meaningless fit instead of returning a negative CP
expect {
	# power RISING with duration -> negative W', which no athlete has
	match Metrics.critical_power([{ dur_s: 300.0, watts: 200.0 }, { dur_s: 1200.0, watts: 300.0 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# EF = NP/HR; RPE is lower-is-better
expect {
	r = { name: "X", date: "d", sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: 300.0, avg_hr: 150.0, avg_hr_scored: 150.0, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	(Metrics.lens_score(Ef, r).ok_or(0.0) - 2.0).abs() < 0.001 and Metrics.lens_higher_better(Ef) and !(Metrics.lens_higher_better(Rpe))
}

# NP of constant power == that power
expect
	match Metrics.normalized_power(List.repeat(200.0, 3600)) {
		Ok(np) => (np - 200.0).abs() < 0.001
		Err(_) => False
	}

# rank_ts_sql emits TWO terms, and the FLAG is the half no fixture reaches from a
# DESC site: NULL is SQLite's smallest value, so `key DESC` already sinks unrankable
# rows and dropping the flag is invisible there; `key ASC` inverts. The flag is
# always DESC regardless of direction — that is what makes one helper correct both
# ways — so the shape is pinned directly.
# two_digit_in has no callers; these pin the Roc half of the divergence its comment
# describes: SQLite `datetime()` accepts T24:00:00 and this does not.
expect Metrics.two_digit_in("24", 23) == False
expect Metrics.two_digit_in("23", 23) == True

expect Str.contains(Metrics.rank_ts_sql("a.start_local", Asc), "END) DESC,")
expect Str.contains(Metrics.rank_ts_sql("a.start_local", Desc), "END) DESC,")
expect Str.ends_with(Metrics.rank_ts_sql("a.start_local", Asc), " ASC")
expect Str.ends_with(Metrics.rank_ts_sql("a.start_local", Desc), " DESC")
# ...and both halves of rankability are present. Each is separately deletable, and a
# fixture aimed at one does not catch the other's removal.
expect Str.contains(Metrics.rank_ts_sql("a.start_local", Desc), "datetime(substr(a.start_local, 1, 19)) IS NOT NULL")
expect Str.contains(Metrics.rank_ts_sql("a.start_local", Desc), "date(substr(a.start_local, 1, 10))")
# ...and the KEY's own domain: the sort key must span the same 19 characters the
# guard checks. A key cut to `substr(col, 1, 10)` collapses every intra-day comparison
# to a tie, which falls through to `a.id` where a query appends it and to nothing in the
# queries that ORDER BY the key alone (Plan's open-session scan, Strava's newest-first
# sync query). This expect is the only guard on that width.
expect Str.contains(Metrics.rank_ts_sql("a.start_local", Desc), "THEN substr(a.start_local, 1, 19) ELSE NULL END")
# the caller's column reaches every term — a helper that hardcoded one would be wrong at
# any caller that ranks on a bare `start_local` rather than `a.start_local`
expect !(Str.contains(Metrics.rank_ts_sql("start_local", Desc), "a.start_local"))

# ...and the same three for the HOISTING twin. Sharing `rankable_sql` holds the
# PREDICATE across both helpers; the direction and the key are per-helper, so pinning
# one leaves the other open. These are the only guard on this helper's key: shrinking
# it to 1..10 while its guard stays at 1..19 is caught nowhere else.
expect Str.contains(Metrics.hoist_unrankable_sql("a.start_local"), "substr(a.start_local, 1, 19) DESC")
expect Str.contains(Metrics.hoist_unrankable_sql("a.start_local"), "END) ASC,")
expect !(Str.contains(Metrics.hoist_unrankable_sql("start_local"), "a.start_local"))

# NP requires at least 30 samples
expect Metrics.normalized_power(List.repeat(200.0, 10)).is_err()

# riding exactly at FTP for one hour == 100 TSS
expect {
	tss = Metrics.tss_from_power({ np: 190.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 100.0).abs() < 0.001
}

# half an hour at FTP == 50 TSS
expect {
	tss = Metrics.tss_from_power({ np: 190.0, ftp: 190.0, dur_s: 1800.0 })
	(tss - 50.0).abs() < 0.001
}

# TSS is quadratic in IF — pin it AWAY from IF == 1, where the `intensity` factor is a
# no-op and a formula missing it entirely would still pass the two tests above.
# 1 h at IF 0.8 -> 0.8^2 * 100 = 64.
expect {
	tss = Metrics.tss_from_power({ np: 152.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 64.0).abs() < 0.001
}

# 1 h at IF 1.1 -> 1.1^2 * 100 = 121. Above threshold, so it also pins that nothing clamps.
expect {
	tss = Metrics.tss_from_power({ np: 209.0, ftp: 190.0, dur_s: 3600.0 })
	(tss - 121.0).abs() < 0.001
}

# NP must 4th-power the 30-sample ROLLING MEANS, not the raw samples. Constant power
# can't tell those apart (both return the input), so use a step: 30 s @ 100 W then
# 30 s @ 300 W. The 31 rolling means ramp 100 -> 300 linearly, giving NP ~= 222;
# 4th-powering the raw samples instead — the classic NP bug — gives ~253. Only the
# correct implementation lands in this band.
expect {
	step = List.concat(List.repeat(100.0, 30), List.repeat(300.0, 30))
	match Metrics.normalized_power(step) {
		Ok(np) => np > 210.0 and np < 235.0
		Err(_) => False
	}
}

# ...and NP must exceed the plain average (200 W here) for any varying input — the
# whole point of the metric.
expect {
	step = List.concat(List.repeat(100.0, 30), List.repeat(300.0, 30))
	match Metrics.normalized_power(step) {
		Ok(np) => np > 200.0
		Err(_) => False
	}
}

# an hour fully in Z2 == 55 hrTSS
expect {
	tss = Metrics.hr_tss({ z1: 0, z2: 3600, z3: 0, z4: 0, z5: 0 })
	(tss - 55.0).abs() < 0.001
}

# zone classification against an athlete-shaped set of bounds
expect {
	zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }
	Metrics.zone_of(100.0, zb) == 1 and Metrics.zone_of(140.0, zb) == 2 and Metrics.zone_of(160.0, zb) == 3 and Metrics.zone_of(175.0, zb) == 4 and Metrics.zone_of(190.0, zb) == 5
}

# time_in_zones: 1 Hz samples, 10s in z1 then 10s in z5
expect {
	zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }
	low = Iter.fold((1.U64..=10.U64).iter(), [], |acc, i| List.append(acc, { t: i.to_i64_wrap(), v: 100.0 }))
	high = Iter.fold((11.U64..=20.U64).iter(), [], |acc, i| List.append(acc, { t: i.to_i64_wrap(), v: 190.0 }))
	zs = Metrics.time_in_zones(List.concat(low, high), zb)
	zs.z1 == 9 and zs.z5 == 10 and zs.z2 == 0
}

# resample fills small gaps with previous value
expect {
	out = Metrics.resample_1s([{ t: 0, v: 100.0 }, { t: 3, v: 130.0 }])
	Metrics.lists_approx_eq(out, [100.0, 100.0, 100.0, 130.0])
}

# resample does not fill across long pauses
expect {
	out = Metrics.resample_1s([{ t: 0, v: 100.0 }, { t: 100, v: 130.0 }])
	Metrics.lists_approx_eq(out, [100.0, 130.0])
}

# best rolling mean of a constant series is that constant
expect
	match Metrics.best_rolling_mean(List.repeat(250.0, 100), 20) {
		Ok(best) => (best - 250.0).abs() < 0.001
		Err(_) => False
	}

# best rolling mean finds the hot stretch
expect {
	xs = List.concat(List.repeat(100.0, 50), List.concat(List.repeat(300.0, 20), List.repeat(100.0, 50)))
	match Metrics.best_rolling_mean(xs, 20) {
		Ok(best) => (best - 300.0).abs() < 0.001
		Err(_) => False
	}
}

# ── tss_ladder tests ────────────────────────────────────────────────

# stream NP wins even when weighted watts disagree
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, np_stream: Ok(200.0), weighted_watts: Ok(300.0) })
	(r.tss - 100.0).abs() < 0.001
}

# weighted watts is the second rung
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, weighted_watts: Ok(200.0) })
	(r.tss - 100.0).abs() < 0.001
}

# avg watts is the third rung
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_watts: Ok(200.0) })
	(r.tss - 100.0).abs() < 0.001
}

# power present but NO usable FTP (streamless import / pre-backfill sync): power must NOT
# win with TSS 0 — it falls through to HR (here avg_hr 150 -> 55 hrTSS, model hr_avg)
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, weighted_watts: Ok(190.0), avg_hr: Ok(150.0), ftp: 0.0 })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_avg"
}

# ...and an IMPOSSIBLE average does not reach that rung, which scores LOAD from a
# summary average when no zone seconds exist. Refused means the ladder falls to its
# NEXT rung, visible in `load_model`.
expect {
	hi = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_hr: Ok(250.0), rpe: Ok(7.0) })
	lo = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_hr: Ok(18.0), rpe: Ok(7.0) })
	# Names the rung that DOES answer, and its number. `!= "hr_avg"` is absence-only: a
	# refused HR scoring 0 with model "none", which WINS and blocks the rpe rung, would
	# satisfy it. The point is which rung answers, so say which.
	hi.model == "session_rpe" and lo.model == "session_rpe"
		and (hi.tss - 70.0).abs() < 0.001
		and (lo.tss - 70.0).abs() < 0.001
}

# the bound is INCLUSIVE at both ends here, the same as everywhere else it is applied —
# 35 and 220 still score through the HR rung
expect {
	lo_edge = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_hr: Ok(35.0) })
	hi_edge = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_hr: Ok(220.0) })
	lo_edge.model == "hr_avg" and hi_edge.model == "hr_avg"
}

# power present, no FTP, no HR: honest zero (not a fabricated power-0), model "none"
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, weighted_watts: Ok(190.0), ftp: 0.0 })
	r.tss.abs() < 0.001 and r.model == "none"
}

# estimated watts: device_watts=False skips ALL power rungs — a 120-min meterless
# ride with estimated avg 85 W must not score IF 0.35 / TSS 24 when honest rungs exist.
# Here avg_hr 150 scores instead (55 hrTSS), exactly as if no watts were reported.
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, device_watts: False, np_stream: Ok(85.0), weighted_watts: Ok(85.0), avg_watts: Ok(85.0), avg_hr: Ok(150.0) })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_avg"
}

# estimated watts with NO fallback data at all: honest zero, never a fabricated power score
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, device_watts: False, avg_watts: Ok(85.0) })
	r.tss.abs() < 0.001 and r.model == "none"
}

# pace rung: an NGP speed + a threshold speed, no power -> rTSS (IF^exp * hours * 100)
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0 })
	(r.tss - 100.0).abs() < 0.001 and r.model == "rtss"
}

# power still beats pace (the ladder is power -> pace -> HR -> ...)
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", weighted_watts: Ok(200.0), ngp: Ok(3.5), threshold_speed: 3.0 })
	r.model == "weighted_watts"
}

# pace beats HR when there is no usable power
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	r.model == "rtss"
}

# an NGP with no threshold speed does NOT fire pace — falls through to HR
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 0.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_zones"
}

# no power: an hour of Z2 HR time -> 55 hrTSS, np reports NoPower
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.np.is_err()
}

# a threshold anchored by a stroll makes a real run's implied IF 7 — the
# pace rung refuses and the hour of Z2 HR scores instead, 55 not ~4900
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(4.0), threshold_speed: 0.57, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	(r.tss - 55.0).abs() < 0.001 and r.model == "hr_zones"
}

# the plausibility bound from both sides: exactly max_plausible_if still scores
# the pace rung, a hair beyond refuses it
expect {
	at = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(1.5), threshold_speed: 1.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	over = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(1.51), threshold_speed: 1.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	at.model == "rtss" and over.model == "hr_zones"
}

# the power mirror: np/ftp beyond the bound refuses the power rung the same way
# (a broken FTP from a sparse window), while a hard-but-human 1.45 still scores
expect {
	over = Metrics.tss_ladder({ ..Metrics.ladder_base, weighted_watts: Ok(400.0), zones: { ..Metrics.test_zeroz, z2: 3600 } })
	hard = Metrics.tss_ladder({ ..Metrics.ladder_base, weighted_watts: Ok(290.0), zones: { ..Metrics.test_zeroz, z2: 3600 } })
	over.model == "hr_zones" and hard.model == "weighted_watts"
		# the refused ratio must not surface as an intensity either - power_if
		# follows the rung, so only the scored 1.45 exists as a measurement
		and over.power_if.is_err()
		and (
			match hard.power_if {
				Ok(v) => (v - 1.45).abs() < 0.001
				Err(_) => Bool.False
			}
		)
}

# an implausible power intensity falls THROUGH the pace rung, not past it: with a
# sane pace beside the broken FTP, pace scores rather than HR
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", weighted_watts: Ok(400.0), ngp: Ok(3.0), threshold_speed: 3.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	r.model == "rtss"
}

# no power, no zone seconds: avg HR classifies the whole session (150 -> Z2)
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, avg_hr: Ok(150.0) })
	(r.tss - 55.0).abs() < 0.001
}

# last data rung: relative_effort passes through
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, relative_effort: Ok(42.0) })
	(r.tss - 42.0).abs() < 0.001
}

# nothing at all -> honest zero, model "none"
expect {
	r = Metrics.tss_ladder(Metrics.ladder_base)
	r.tss.abs() < 0.001 and r.np.is_err() and r.model == "none"
}

# provenance: each rung reports which model scored it
expect {
	a = Metrics.tss_ladder({ ..Metrics.ladder_base, np_stream: Ok(200.0) })
	b = Metrics.tss_ladder({ ..Metrics.ladder_base, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	c = Metrics.tss_ladder({ ..Metrics.ladder_base, relative_effort: Ok(42.0) })
	a.model == "power_stream" and b.model == "hr_zones" and c.model == "relative_effort"
}

# a power session whose family has no threshold scores its load by heart rate, and
# still names the power rung its normalized power came from: the EF lens reads the
# power number's source, not the rung that scored the load
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, np_stream: Ok(200.0), ftp: 0.0, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	bare = Metrics.tss_ladder(Metrics.ladder_base)
	r.model == "hr_zones" and r.np_source == "power_stream" and r.power_if.is_err() and bare.np_source == ""
}

# sRPE: 45min at RPE 7 -> 52.5 (hours x RPE x 10, TSS-commensurate)
expect (Metrics.srpe_load({ rpe: 7.0, moving_time: 2700 }) - 52.5).abs() < 0.001

# ENDURANCE ride with HR AND rpe: measured HR wins over reported RPE
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, zones: { ..Metrics.test_zeroz, z2: 3600 }, rpe: Ok(9.0) })
	r.model == "hr_zones" and (r.tss - 55.0).abs() < 0.001
}

# STRENGTH session with junk-free HR AND rpe: the athlete's rating wins
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Workout", zones: { ..Metrics.test_zeroz, z2: 3600 }, rpe: Ok(7.0), moving_time: 2700 })
	r.model == "session_rpe" and (r.tss - 52.5).abs() < 0.001
}

# strength WITHOUT a rating still falls back to HR (never zero when data exists)
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Workout", zones: { ..Metrics.test_zeroz, z2: 3600 } })
	r.model == "hr_zones"
}

expect Sports.class("Ride") == Endurance and Sports.class("WeightTraining") == StrengthLike and Sports.class("Workout") == StrengthLike

# Sun Jul 26 and Mon Jul 27 2026 land in different Monday-aligned weeks
expect {
	sun = Metrics.days_from_civil(2026, 7, 26)
	mon = Metrics.days_from_civil(2026, 7, 27)
	weeks = Metrics.weekly_rollup([
		{ days: sun, tss: 50.0, ctl: 20.0, atl: 25.0, tsb: -5.0 },
		{ days: mon, tss: 70.0, ctl: 21.0, atl: 27.0, tsb: -6.0 },
	])
	List.len(weeks) == 2 and (List.last(weeks).ok_or({ week_start: 0, tss: 0, sessions: 0, ctl_end: 0, tsb_end: 0 })).week_start == mon
}

# same-week days aggregate: tss sums, sessions count trained days, end values stick
expect {
	tue = Metrics.days_from_civil(2026, 7, 21)
	wed = Metrics.days_from_civil(2026, 7, 22)
	weeks = Metrics.weekly_rollup([
		{ days: tue, tss: 73.0, ctl: 24.0, atl: 31.0, tsb: -2.0 },
		{ days: wed, tss: 0.0, ctl: 23.0, atl: 27.0, tsb: -8.0 },
	])
	w = List.first(weeks).ok_or({ week_start: 0, tss: 0, sessions: 9, ctl_end: 0, tsb_end: 0 })
	List.len(weeks) == 1 and w.sessions == 1 and (w.tss - 73.0).abs() < 0.001 and (w.tsb_end - (-8.0)).abs() < 0.001 and w.week_start == Metrics.days_from_civil(2026, 7, 20)
}

# load_step: same-day form (tsb = today's ctl - today's atl); a rest day (tss 0)
# decays both, fatigue (7d) faster than fitness (42d)
expect {
	s = Metrics.load_step({ ctl_prev: 50.0, atl_prev: 60.0, tss: 0.0 })
	# decay by the true EWMA factor via the module constants — one source of truth
	(s.ctl - 50.0 * (1.0 - Metrics.ctl_alpha)).abs() < 0.001
		and (s.atl - 60.0 * (1.0 - Metrics.atl_alpha)).abs() < 0.001
		and (s.tsb - (s.ctl - s.atl)).abs() < 0.001 # tsb reconciles same-day
		and (60.0 - s.atl) > (50.0 - s.ctl) # fatigue shed more than fitness on a rest day
}

# load_step: a hard day (tss above both) raises fitness and fatigue, and form
# drops negative same-day because fatigue jumps faster than fitness
expect {
	s = Metrics.load_step({ ctl_prev: 20.0, atl_prev: 20.0, tss: 90.0 })
	s.ctl > 20.0 and s.atl > 20.0 and s.atl > s.ctl
		and (s.tsb - (s.ctl - s.atl)).abs() < 0.001 and s.tsb < 0.0
}

# ── aerobic decoupling ───────────────────────────────────────────────
# Flat 200W for 20 minutes; HR rises 100 -> 110 exactly at the half boundary (mid =
# t_lo + span//2 = 599, which belongs to the SECOND half). Efficiency goes 200/100 = 2.0 to 200/110 = 1.818,
# so the drift is (2.0 - 1.818) / 2.0 = 9.09% — the same output costing more heartbeats.
# 20 minutes, not 20 samples: the SIGNAL must span ~9.5 min and at least half the session.
expect {
	power = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 599) 100.0 else 110.0 }))
	match Metrics.decoupling_pct(power, hr, 1200) {
		Known(d) => (d - 9.0909).abs() < 0.01
		Unknown => False
	}
}

# a perfectly steady session drifts 0 — and that 0 is a REAL answer, which is exactly why
# the Known/Unknown pair exists instead of a 0-sentinel
expect {
	power = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: 100.0 }))
	match Metrics.decoupling_pct(power, hr, 1200) {
		Known(d) => (d).abs() < 0.001
		Unknown => False
	}
}

# no power at all is Unknown, not 0 — a session without a meter must not render as a
# flawless one
expect {
	match Metrics.decoupling_pct([], [{ t: 0, v: 100.0 }], 1200) {
		Known(_) => False
		Unknown => True
	}
}

# a signal that only spans a FRAGMENT of the session (foot pod died at minute 10 of 60)
# must not have that fragment sold as the session's drift — a short span is Unknown
expect {
	power = Iter.fold((0.I64..<400).iter(), [], |acc, t| List.append(acc, { t, v: 200.0 }))
	hr = Iter.fold((0.I64..<400).iter(), [], |acc, t| List.append(acc, { t, v: 120.0 }))
	match Metrics.decoupling_pct(power, hr, 1200) {
		Known(_) => False
		Unknown => True
	}
}

# GPS creep: standing 10 min (jitter speeds ~0.05 m/s) then running 10 min computes a
# four-digit "drift" — an artifact, not physiology. Beyond ±50% is Unknown, never Known
expect {
	speed = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 0.05 else 3.0 }))
	hr = Iter.fold((0.I64..<1200).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 80.0 else 150.0 }))
	match Metrics.decoupling_pct(speed, hr, 1200) {
		Known(_) => False
		Unknown => True
	}
}

# HR that is all junk (a dropped strap reading 20 bpm) leaves nothing to divide by
expect {
	power = [{ t: 0, v: 200.0 }, { t: 10, v: 200.0 }]
	match Metrics.decoupling_pct(power, [{ t: 0, v: 20.0 }, { t: 10, v: 20.0 }], 1200) {
		Known(_) => False
		Unknown => True
	}
}

expect Metrics.valid_hr(150.0) and !(Metrics.valid_hr(20.0)) and !(Metrics.valid_hr(230.0)) and Metrics.valid_hr(35.0) and Metrics.valid_hr(220.0)
expect Metrics.valid_watts(200.0) and Metrics.valid_watts(0.0) and Metrics.valid_watts(2500.0) and !(Metrics.valid_watts(-5.0)) and !(Metrics.valid_watts(9999.0))

# power intensity split (ftp 243): 100W=41% easy, 200W=82% moderate, 243W=100% hard
expect {
	r = Metrics.time_in_power_intensity([{ t: 0, v: 100.0 }, { t: 1, v: 100.0 }, { t: 2, v: 100.0 }], 243.0)
	r.easy_s == 2 and r.moderate_s == 0 and r.hard_s == 0
}
expect {
	r = Metrics.time_in_power_intensity([{ t: 0, v: 200.0 }, { t: 1, v: 200.0 }, { t: 2, v: 200.0 }], 243.0)
	r.moderate_s == 2 and r.easy_s == 0 and r.hard_s == 0
}
expect {
	r = Metrics.time_in_power_intensity([{ t: 0, v: 243.0 }, { t: 1, v: 243.0 }, { t: 2, v: 243.0 }], 243.0)
	r.hard_s == 2 and r.easy_s == 0 and r.moderate_s == 0
}
expect Metrics.time_in_power_intensity([{ t: 0, v: 243.0 }], 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }

# pace intensity split (threshold 4.0 m/s): easy <3.04, moderate 3.04–3.64, hard >=3.64.
# Takes (second, speed) PAIRS and sums real elapsed dt, exactly like the power path — 4
# samples one second apart are 3 intervals, not 4 "samples".
expect {
	at_1hz = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	easy = Metrics.time_in_pace_intensity(at_1hz([2.0, 2.0, 2.0, 2.0]), 4.0) == { easy_s: 3, moderate_s: 0, hard_s: 0 }
	mod = Metrics.time_in_pace_intensity(at_1hz([3.3, 3.3, 3.3, 3.3]), 4.0) == { easy_s: 0, moderate_s: 3, hard_s: 0 }
	hard = Metrics.time_in_pace_intensity(at_1hz([4.0, 4.0, 4.0, 4.0]), 4.0) == { easy_s: 0, moderate_s: 0, hard_s: 3 }
	no_threshold = Metrics.time_in_pace_intensity(at_1hz([4.0, 4.0]), 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }
	easy and mod and hard and no_threshold
}

# a 5-second recording interval is 5 seconds of work, not 1 "sample" — this is the whole
# point of taking pairs: the pace path agrees with the power path on what a second is
expect {
	coarse = [{ t: 0.I64, v: 4.0.F64 }, { t: 5.I64, v: 4.0.F64 }, { t: 10.I64, v: 4.0.F64 }]
	Metrics.time_in_pace_intensity(coarse, 4.0) == { easy_s: 0, moderate_s: 0, hard_s: 10 }
}

# generic: no hardcoded allowlist and no per-sport FTP key — `Config.is_derived`
# refuses every `ftp_<sport>`, including sports that do not exist yet. A sport with
# no power history resolves to 0 in sport_ftp! and falls back to HR, which is how
# swimming, soccer and paddleboard score at all.
expect (Metrics.ftp_from_best_20min(200.0) - 190.0).abs() < 0.001
expect (Metrics.ftp_from_best_20min(256.0) - 243.2).abs() < 0.001

# threshold tests: every kind names its signal, and nothing else is a kind
expect Metrics.test_signal("ftp20") == Ok("power") and Metrics.test_signal("ramp") == Ok("power") and Metrics.test_signal("cp3-12") == Ok("power")
expect Metrics.test_signal("css") == Ok("pace") and Metrics.test_signal("5k") == Ok("pace") and Metrics.test_signal("3k") == Ok("pace")
expect Metrics.test_signal("tt30") == Ok("hr")
expect Metrics.test_signal("FTP20") == Err(UnknownKind) and Metrics.test_signal("") == Err(UnknownKind)
expect List.all(Metrics.test_kinds, |k| Metrics.test_signal(k).is_ok())
# a test in force wins only when it is higher than the derivation
expect (Metrics.threshold_with_test(240.0, 252.0) - 252.0).abs() < 0.001
expect (Metrics.threshold_with_test(260.0, 252.0) - 260.0).abs() < 0.001
expect (Metrics.threshold_with_test(240.0, 0.0) - 240.0).abs() < 0.001
expect (Metrics.ramp_threshold(400.0) - 300.0).abs() < 0.001
# two-point CP: 360 W for 3 min and 280 W for 12 min put CP at 253.33 W
expect
	match Metrics.cp_two_point(360.0, 280.0) {
		Ok(cp) => (cp - 253.333).abs() < 0.01
		Err(_) => False
	}
expect Metrics.cp_two_point(280.0, 280.0) == Err(Implausible)
expect Metrics.cp_two_point(250.0, 280.0) == Err(Implausible)
expect Metrics.cp_two_point(360.0, 0.0) == Err(Implausible)
# 400 m in 6:00 and 200 m in 2:50 is CSS 200 / 190 = 1.0526 m/s (1:35 per 100 m)
expect
	match Metrics.css_speed(360.0, 170.0) {
		Ok(s) => (s - 1.05263).abs() < 0.0001
		Err(_) => False
	}
expect Metrics.css_speed(170.0, 170.0) == Err(Implausible)
expect Metrics.css_speed(360.0, 0.0) == Err(Implausible)

# A swimmer whose CSS is 1.10 m/s (100 m in 90.9 s), as Strava sends a pool
# swim's laps: an interval lap per swim and a rest lap per rest, each lap's
# elapsed time in whole seconds. `set` is (metres, seconds per 100 m off
# CSS, rest after) per interval.
css_laps : List({ m : F64, off : F64, rest : I64 }) -> List(Laps.Lap)
css_laps = |set|
	(
		List.fold(
			set,
			{ laps: [], at: 0.I64 },
			|acc, r| {
				secs = F64.round_to_i64_try(r.m * (100.0 / 1.10 + r.off) / 100.0) ?? 0
				swim = { start_s: acc.at, elapsed_s: secs, distance_m: r.m, start_index: 0, end_index: 0 }
				rest = { start_s: acc.at + secs, elapsed_s: r.rest, distance_m: 0.0, start_index: 0, end_index: 0 }
				{ laps: if (r.rest > 0) List.concat(acc.laps, [swim, rest]) else List.append(acc.laps, swim), at: acc.at + secs + r.rest }
			},
		)
	).laps

# a session of sets: 400 easy at CSS + 12, 4 x 200 at CSS - 3 on 20 s rest,
# 2 x 400 at CSS - 1 on 30 s rest, 200 easy
css_sets : List(Laps.Lap)
css_sets = css_laps([{ m: 400.0, off: 12.0, rest: 30 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 30 }, { m: 400.0, off: -1.0, rest: 30 }, { m: 400.0, off: -1.0, rest: 30 }, { m: 200.0, off: 12.0, rest: 0 }])

css_covers : List(Laps.Lap) -> { t400 : F64, t200 : F64 }
css_covers = |laps| css_series_covers(Laps.speed_1s(laps), Laps.rest_break_s)

# a series' fastest 400 m effort and fastest 200 m effort, as analyze
# stores them
css_series_covers : List({ t : I64, v : F64 }), I64 -> { t400 : F64, t200 : F64 }
css_series_covers = |s, brk| css_judged_covers(s, brk, [])

# the same, with the seconds that may end an effort flagged
css_judged_covers : List({ t : I64, v : F64 }), I64, List(Bool) -> { t400 : F64, t200 : F64 }
css_judged_covers = |s, brk, ends| { t400: Metrics.effort_cover_s(s, brk, 400.0, Metrics.any_length, ends) ?? 0.0, t200: Metrics.effort_cover_s(s, brk, 200.0, 400.0, ends) ?? 0.0 }

# Two sessions of sets derive a CSS within a few percent of the swimmer's:
# their fastest 400 m is one 400 at CSS - 1 (360 s) and their fastest 200 m
# one 200 at CSS - 3 (176 s), 200 / 184 = 1.087 m/s. No swim in them lasts
# 20 minutes between rests, so a 20-minute best, which the threshold of a
# run or an erg is derived from, finds nothing.
expect {
	c = css_covers(css_sets)
	twenty = Metrics.best_window_moving_within(Laps.speed_1s(css_sets), 1200, Laps.rest_break_s)
	match Metrics.css_window([c.t400, c.t400], [c.t200, c.t200]) {
		Ok(v) => (c.t400 - 360.0).abs() < 0.001 and (c.t200 - 176.0).abs() < 0.001 and (v - 1.10).abs() / 1.10 < 0.03 and twenty.is_err()
		Err(_) => Bool.False
	}
}
# a rest ends a cover: 2 x 200 at CSS on 20 s rest holds no 400 m, and the
# 400 it would make spliced across the rest is not timed
expect {
	c = css_covers(css_laps([{ m: 200.0, off: 0.0, rest: 20 }, { m: 200.0, off: 0.0, rest: 0 }]))
	c.t400 == 0.0 and (c.t200 - 182.0).abs() < 0.001
}
# one session of sets is too few to derive from
expect {
	c = css_covers(css_sets)
	Metrics.css_window([c.t400], [c.t200, c.t200]) == Err(TooFew)
}
# A steady 1,500 m at about 1:45 per 100 m, its 50 m lengths drifting as a
# distance swim's do, faster at the start and the finish than in the middle
# (Lipinska, Allen and Hopkins 2016, doi.org/10.1123/ijspp.2015-0117): its
# fastest 200 m lies inside the swim, faster than its fastest 400 m, and
# paired with it gives the easy pace back as critical speed. A 200 m effort
# is a stretch that ends before 400 m, so two such swims hold no 200 m
# effort and derive nothing.
drifting_1500 : List({ t : I64, v : F64 })
drifting_1500 =
	(
		List.fold(
			Iter.fold((0.I64..<30).iter(), [], |a, k| List.append(a, k)),
			{ out: [], t: 0.I64 },
			|acc, k| {
				x = (I64.to_f64(k) - 14.5) / 14.5
				v = 100.0 / 105.0 * (1.0 + 0.04 * x * x)
				secs = F64.round_to_i64_try(50.0 / v) ?? 0
				{ out: List.concat(acc.out, Iter.fold((1.I64..<(secs + 1)).iter(), [], |a, s| List.append(a, { t: acc.t + s, v: 50.0 / I64.to_f64(secs) }))), t: acc.t + secs }
			},
		)
	).out

expect {
	c = css_series_covers(drifting_1500, Laps.rest_break_s)
	inside = Metrics.effort_cover_s(drifting_1500, Laps.rest_break_s, 200.0, Metrics.any_length, []) ?? 0.0
	# the 200 inside the swim is faster per metre than the swim's 400, so a
	# rule reading the two separately would take the easy pace for CSS
	c.t400 - 2.0 * inside >= Metrics.css_pace_gap_s
		and c.t200 == 0.0
		and Metrics.css_window([c.t400, c.t400], [c.t200, c.t200]) == Err(TooFew)
}
# without hard intervals there is no CSS: a set whose 200s are no faster
# than its 400s puts both at one pace
expect {
	even = css_covers(css_laps([{ m: 400.0, off: 0.0, rest: 30 }, { m: 200.0, off: 0.0, rest: 0 }]))
	Metrics.css_window([even.t400, even.t400], [even.t200, even.t200]) == Err(NotHard)
}
# a 200 one second per 100 m faster than the 400 is two paces; the window's
# fastest 400 and fastest 200 may come from different sessions
expect
	match Metrics.css_window([364.0, 380.0], [200.0, 180.0]) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001
		Err(_) => Bool.False
	}
# no critical swim speed is faster than the 400 m freestyle world record
# (1.82 m/s): a 400 m in 200 s beside a 200 m in 95 s, as a GPS jump
# makes, reads 1.90 m/s and is refused; 250 s beside 100 s reads 1.33
expect
	Metrics.css_window([200.0, 220.0], [95.0, 100.0]) == Err(Implausible)
		and Metrics.css_window([250.0, 260.0], [100.0, 120.0]).is_ok()
# the css test reads the same efforts: marked on one session of sets, it
# reads the CSS the derivation reads from two of them
expect
	match Metrics.test_threshold("css", { series: Laps.speed_1s(css_sets), brk: Laps.rest_break_s, laps: css_sets }, [], [], [], []) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001
		Err(_) => Bool.False
	}
# A test of a 400 m in 360 s and a separate 200 m in 186 s: the 200 m is
# its own swim, never one inside the 400 m lap, whose per-second speeds sum
# a fraction of a millimetre short of 400 m, and the 200 m is slower per
# metre than the 400 m, which no pair of all-out swims is, so the test is
# refused rather than stored.
test_400_slow_200 : List(Laps.Lap)
test_400_slow_200 = [
	{ start_s: 0, elapsed_s: 360, distance_m: 400.0, start_index: 0, end_index: 0 },
	{ start_s: 360, elapsed_s: 120, distance_m: 0.0, start_index: 0, end_index: 0 },
	{ start_s: 480, elapsed_s: 186, distance_m: 200.0, start_index: 0, end_index: 0 },
]

expect {
	s = Laps.speed_1s(test_400_slow_200)
	t200 = Metrics.effort_cover_s(s, Laps.rest_break_s, 200.0, 400.0, []) ?? 0.0
	(t200 - 186.0).abs() < 0.001
}
expect Metrics.test_threshold("css", { series: Laps.speed_1s(test_400_slow_200), brk: Laps.rest_break_s, laps: test_400_slow_200 }, [], [], [], []) == Err(Implausible)
# a test is held to the world-record bound the derivation is: a 400 m in
# 200 s beside a 200 m in 95 s reads 1.90 m/s and is refused
test_past_record : List(Laps.Lap)
test_past_record = [
	{ start_s: 0, elapsed_s: 200, distance_m: 400.0, start_index: 0, end_index: 0 },
	{ start_s: 200, elapsed_s: 300, distance_m: 0.0, start_index: 0, end_index: 0 },
	{ start_s: 500, elapsed_s: 95, distance_m: 200.0, start_index: 0, end_index: 0 },
]

expect Metrics.test_threshold("css", { series: Laps.speed_1s(test_past_record), brk: Laps.rest_break_s, laps: test_past_record }, [], [], [], []) == Err(Implausible)

# heart rate once per lap, at its end: above the Z3 ceiling (158 in
# expect_zb) after a lap swum faster than CSS, easy after one slower
css_lap_hr : List(Laps.Lap) -> List({ t : I64, v : F64 })
css_lap_hr = |laps|
	List.map(
		List.keep_if(laps, |l| l.distance_m > 0.0),
		|l| { t: l.start_s + l.elapsed_s, v: if (l.distance_m / I64.to_f64(l.elapsed_s) > 1.10) 165.0 else 125.0 },
	)

# A 400 m warm-up at CSS + 12 (412 s) before 4 x 200 at CSS - 3 (176 s):
# the warm-up ends with easy heart rate and stands for no 400 m effort,
# however hard the 200s are, so two such sessions hold no 400 m and derive
# nothing. Paired with the 200s, the warm-up would put CSS at 0.847 m/s,
# slower than the warm-up itself.
expect {
	laps = css_laps([{ m: 400.0, off: 12.0, rest: 30 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 30 }, { m: 200.0, off: 12.0, rest: 0 }])
	s = Laps.speed_1s(laps)
	c = css_judged_covers(s, Laps.rest_break_s, Metrics.swim_effort_ends(s, css_lap_hr(laps), Metrics.expect_zb))
	c.t400 == 0.0 and (c.t200 - 176.0).abs() < 0.001 and Metrics.css_window([c.t400, c.t400], [c.t200, c.t200]) == Err(TooFew)
}

# A swim read from its laps times its efforts over whole laps. A 500 m lap
# holding an easy 400 m and a hard 100 m (450 s) times no 400 m: spread
# over its seconds its average would read a 400 m in 360 s that was never
# swum. Two 200 m laps with no rest between them are a 400 m, a lone 200 m
# lap between rests is a 200 m, and one inside a stretch of 400 m or more
# is not. A run counts only where its last lap is flagged.
lap_at : I64, I64, F64 -> Laps.Lap
lap_at = |at, secs, m| { start_s: at, elapsed_s: secs, distance_m: m, start_index: 0, end_index: 0 }

expect {
	mixed = [lap_at(0, 450, 500.0), lap_at(450, 30, 0.0), lap_at(480, 176, 200.0)]
	Metrics.lap_effort_s(mixed, 400.0, Metrics.any_length, []) == Err(NotCovered)
		and Metrics.lap_effort_s(mixed, 200.0, 400.0, []) == Ok(176.0)
		and ((Metrics.effort_cover_s(Laps.speed_1s(mixed), Laps.rest_break_s, 400.0, Metrics.any_length, []) ?? 0.0) - 360.0).abs() < 0.01
}
expect {
	split = [lap_at(0, 180, 200.0), lap_at(180, 182, 200.0), lap_at(362, 30, 0.0), lap_at(392, 176, 200.0)]
	Metrics.lap_effort_s(split, 400.0, Metrics.any_length, []) == Ok(362.0)
		and Metrics.lap_effort_s(split, 200.0, 400.0, []) == Ok(176.0)
		and Metrics.lap_effort_s(split, 200.0, 400.0, [Bool.True, Bool.True, Bool.False]) == Err(NotCovered)
}

# the session of sets, its 400s and 200s each ending hard, derives what it
# derives without the judgement: 200 / 184
expect {
	s = Laps.speed_1s(css_sets)
	c = css_judged_covers(s, Laps.rest_break_s, Metrics.swim_effort_ends(s, css_lap_hr(css_sets), Metrics.expect_zb))
	match Metrics.css_window([c.t400, c.t400], [c.t200, c.t200]) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001
		Err(_) => Bool.False
	}
}
# a second ends an effort only on heart rate recorded at or before it and
# within a length's interval: none recorded, or the last one older than
# that, ends none
expect {
	s = [{ t: 10, v: 1.0 }, { t: 200, v: 1.0 }, { t: 400, v: 1.0 }]
	Metrics.swim_effort_ends(s, [{ t: 150, v: 170.0 }, { t: 200, v: 170.0 }], Metrics.expect_zb) == [Bool.False, Bool.True, Bool.False]
		and Metrics.swim_effort_ends(s, [], Metrics.expect_zb) == [Bool.False, Bool.False, Bool.False]
}
# A swim's recording faults are dropped by physical limits alone: a second
# at 2.6 m/s, past the per-second cap, and 21 seconds at 2.45 m/s, under
# the cap but a mean no swimmer has held over the 50 m record's time (a GPS
# jump spread over a few fixes). A 25 m sprint at 2 m/s out of swimming at
# 1 m/s is kept whole.
expect {
	at = |t| if (t == 40) 2.6 else if (t >= 100 and t < 113) 2.0 else if (t >= 200 and t < 221) 2.45 else 1.0
	s = Iter.fold((1.I64..<301).iter(), [], |a, t| List.append(a, { t, v: at(t) }))
	kept = Metrics.swim_clean_1s(s)
	List.len(kept) == 278 and List.all(kept, |p| p.t != 40 and (p.t < 200 or p.t >= 221)) and List.len(List.keep_if(kept, |p| p.t >= 100 and p.t < 113)) == 13
}
# A set with rests at the wall keeps every second, and so its load,
# whichever way the rests reach the series: 100 m repeats at 1.3 m/s
# between 20 s rests that leave holes, and 25 m sprints at 2 m/s between
# 45 s rests a stream records as drifting at 0.1 m/s, where most seconds
# around a sprint are rest and the sprint is many times their speed.
expect {
	holes = Iter.fold(
		(0.I64..<600).iter(),
		[],
		|a, t| {
			rep = t % 97
			if (t >= 120 and t < 520 and rep >= 77) a else List.append(a, { t, v: if (t >= 120 and t < 520) 1.3 else 0.9 })
		},
	)
	drift = Iter.fold((0.I64..<600).iter(), [], |a, t| List.append(a, { t, v: if (t % 58 < 13) 2.0 else 0.1 }))
	Metrics.swim_clean_1s(holes) == holes and Metrics.swim_clean_1s(drift) == drift
}
# A swim's heart rate judges its efforts by the rule every sport's derived
# threshold uses (ADR 0024): a steady 1,500 m at 130 bpm, under the Z3
# ceiling, is no hard effort; a set at 162 bpm, above it for most of 700 s,
# is; a swim with no heart rate is not, and its efforts set no threshold.
# Heart rate recorded once a length (every 25 s) is held across the length.
expect {
	swim = Iter.fold((1.I64..<1401).iter(), [], |a, t| List.append(a, { t, v: 1.07 }))
	per_length = |bpm| Iter.fold((0.I64..<57).iter(), [], |a, k| List.append(a, { t: k * 25, v: bpm }))
	!(Metrics.swim_hard(per_length(130.0), swim, Metrics.expect_zb))
		and Metrics.swim_hard(per_length(162.0), List.take_first(swim, 700), Metrics.expect_zb)
		and !(Metrics.swim_hard([], swim, Metrics.expect_zb))
}
expect (Metrics.run_test_threshold("5k", 4.0) - 3.76).abs() < 0.0001
expect (Metrics.run_test_threshold("3k", 4.0) - 3.6).abs() < 0.0001
expect (Metrics.test_distance_m("5k") - 5000.0).abs() < 0.001 and (Metrics.test_distance_m("3k") - 3000.0).abs() < 0.001
# fastest cover: 10 m/s for 50 s then 5 m/s for 50 s; the fastest 200 m is 20 s,
# and the fastest 600 m takes the 500 fast metres plus 100 slow ones, 70 s
expect {
	ts = Iter.fold((0.I64..<101).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	ds = Iter.fold((0.I64..<101).iter(), [], |acc, t| List.append(acc, if (t <= 50) t.to_f64() * 10.0 else 500.0 + (t - 50).to_f64() * 5.0))
	fast = Metrics.fastest_cover_s(ts, ds, 200.0)
	long = Metrics.fastest_cover_s(ts, ds, 600.0)
	match (fast, long) {
		(Ok(f), Ok(l)) => (f - 20.0).abs() < 0.001 and (l - 70.0).abs() < 0.001
		_ => False
	}
}
# a session shorter than the distance never covers it
expect Metrics.fastest_cover_s([0.0, 10.0, 20.0], [0.0, 100.0, 200.0], 400.0) == Err(NotCovered)
expect Metrics.fastest_cover_s([], [], 200.0) == Err(NotCovered)
# a stretch that overshoots the distance is scaled down to it at its own speed
expect
	match Metrics.fastest_cover_s([0.0, 30.0], [0.0, 300.0], 200.0) {
		Ok(s) => (s - 20.0).abs() < 0.001
		Err(_) => False
	}
# each kind's threshold from synthetic streams: steady 250 W for 25 minutes
# makes ftp20 237.5 W and ramp 187.5 W, and has no 3-to-12-minute drop to fit
expect {
	w = Iter.fold((0.I64..<1500).iter(), [], |acc, t| List.append(acc, { t, v: 250.0 }))
	ftp = Metrics.test_threshold("ftp20", Metrics.no_swim, w, [], [], [])
	ramp = Metrics.test_threshold("ramp", Metrics.no_swim, w, [], [], [])
	cp = Metrics.test_threshold("cp3-12", Metrics.no_swim, w, [], [], [])
	match (ftp, ramp) {
		(Ok(f), Ok(r)) => (f - 237.5).abs() < 0.001 and (r - 187.5).abs() < 0.001 and cp == Err(Implausible)
		_ => False
	}
}
# 360 W for the first 3 minutes, 280 W after: the 12-minute best is the first
# 12 minutes at 300 W, and the line through (3 min, 360 W) and (12 min, 300 W)
# has its intercept at 280 W
expect {
	w = Iter.fold((0.I64..<900).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 180) 360.0 else 280.0 }))
	match Metrics.test_threshold("cp3-12", Metrics.no_swim, w, [], [], []) {
		Ok(cp) => (cp - 280.0).abs() < 0.001
		Err(_) => False
	}
}
# tt30 is the best 20-minute heart rate; a session too short for one names it
expect {
	hr = Iter.fold((0.I64..<1800).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 150.0 else 170.0 }))
	match Metrics.test_threshold("tt30", Metrics.no_swim, [], hr, [], []) {
		Ok(lthr) => (lthr - 170.0).abs() < 0.001
		Err(_) => False
	}
}
expect Metrics.test_threshold("tt30", Metrics.no_swim, [], [{ t: 0, v: 150.0 }], [], []) == Err(NeedsHr)
expect Metrics.test_threshold("ftp20", Metrics.no_swim, [], [], [], []) == Err(NeedsPower)
# a steady 4 m/s run: the 5k threshold is 94% of it
expect {
	ts = Iter.fold((0.I64..<1400).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	ds = List.map(ts, |t| t * 4.0)
	match Metrics.test_threshold("5k", Metrics.no_swim, [], [], ts, ds) {
		Ok(s) => (s - 3.76).abs() < 0.001
		Err(_) => False
	}
}
expect Metrics.test_threshold("5k", Metrics.no_swim, [], [], [0.0, 10.0], [0.0, 40.0]) == Err(NeedsDistance)
# a steady 500 m swim holds a 400 m but no separate 200 m, so it is no css
# test, and the test says the stream holds no such distance rather than
# that it has none
expect {
	steady = Iter.fold((1.I64..<501).iter(), [], |acc, t| List.append(acc, { t, v: 1.0 }))
	Metrics.test_threshold("css", { series: steady, brk: 1, laps: [] }, [], [], [], []) == Err(NotCovered)
}
expect Metrics.test_threshold("css", { series: Iter.fold((1.I64..<151).iter(), [], |acc, t| List.append(acc, { t, v: 1.0 })), brk: 1, laps: [] }, [], [], [], []) == Err(NotCovered)
expect Metrics.test_threshold("css", Metrics.no_swim, [], [], [], []) == Err(NeedsDistance)
expect Metrics.test_threshold("nope", Metrics.no_swim, [], [], [], []) == Err(UnknownKind)
expect Metrics.test_family("css") == "Swim" and Metrics.test_family("5k") == "Run" and Metrics.test_family("3k") == "Run"
expect Metrics.test_family("ftp20") == "" and Metrics.test_family("tt30") == ""
# LTHR 172 -> zone ceilings 146 / 153 / 162 / 170
expect {
	z = Metrics.lthr_zone_bounds(172.0)
	(z.z1_max - 146.0).abs() < 0.001 and (z.z2_max - 153.0).abs() < 0.001 and (z.z3_max - 162.0).abs() < 0.001 and (z.z4_max - 170.0).abs() < 0.001
}

# Critical Power: two points on P(t) = W'/t + CP (CP 250, W' 20000) recover CP and W'.
# P(300) = 20000/300 + 250 = 316.667; P(1200) = 20000/1200 + 250 = 266.667
expect {
	match Metrics.critical_power([{ dur_s: 300.0, watts: 316.6667 }, { dur_s: 1200.0, watts: 266.6667 }]) {
		Ok(r) => (r.cp - 250.0).abs() < 0.1 and (r.w_prime - 20000.0).abs() < 1.0
		Err(_) => 1 == 0
	}
}
# fewer than two usable points -> TooFew (can't fit a line)
expect {
	match Metrics.critical_power([{ dur_s: 300.0, watts: 300.0 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# Critical Speed: two points on S(t) = D'/t + CS (CS 4.0 m/s == 4:10/km, D' 200 m)
# recover CS and D'. S(300) = 200/300 + 4.0 = 4.6667; S(1200) = 200/1200 + 4.0 = 4.1667
expect {
	match Metrics.critical_speed([{ dur_s: 300.0, speed: 4.6667 }, { dur_s: 1200.0, speed: 4.1667 }]) {
		Ok(r) => (r.cs - 4.0).abs() < 0.01 and (r.d_prime - 200.0).abs() < 1.0
		Err(_) => 1 == 0
	}
}
# critical_speed refuses a physically meaningless fit, exactly as its power twin does:
# speed RISING with duration means a negative D', which no athlete has.
expect {
	match Metrics.critical_speed([{ dur_s: 300.0, speed: 4.0 }, { dur_s: 1200.0, speed: 4.5 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}
# fewer than two usable points -> TooFew (can't fit a line)
expect {
	match Metrics.critical_speed([{ dur_s: 1200.0, speed: 4.1667 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# mean-max curve: best 1s = 300; best 3s window = (200+300+200)/3 = 233.3; 10s > 5 samples -> 0
expect {
	secs = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	match Metrics.mean_max_curve(secs([100.0, 200.0, 300.0, 200.0, 100.0]), [1, 3, 10]) {
		[a, b, c] => (a.watts - 300.0).abs() < 0.001 and (b.watts - 233.333).abs() < 0.01 and c.watts.abs() < 0.001
		_ => 1 == 0
	}
}

# A window must cover CONTIGUOUS seconds. Two 3-second efforts either side of a pause sit
# 6 samples apart but 100 seconds apart in reality, so there is no honest 6-second best,
# and counting samples would stitch them into one. This is the guard on the
# derived FTP: a stitched 20-min best would rescale every activity in the database.
expect {
	pairs = [
		{ t: 0.I64, v: 300.0.F64 },
		{ t: 1.I64, v: 300.0.F64 },
		{ t: 2.I64, v: 300.0.F64 },
		{ t: 100.I64, v: 300.0.F64 },
		{ t: 101.I64, v: 300.0.F64 },
		{ t: 102.I64, v: 300.0.F64 },
	]
	three_ok = match Metrics.best_rolling_mean_1s(pairs, 3) {
		Ok(v) => (v - 300.0).abs() < 0.001
		Err(_) => 1 == 0
	}
	six_rejected = match Metrics.best_rolling_mean_1s(pairs, 6) {
		Ok(_) => 1 == 0
		Err(TooShort) => 1 == 1
	}
	three_ok and six_rejected
}

# a genuinely contiguous run is unaffected — 6 consecutive seconds averages normally
expect {
	pairs = List.map_with_index(List.repeat(250.0, 6), |v, i| { t: (i).to_i64_wrap(), v })
	match Metrics.best_rolling_mean_1s(pairs, 6) {
		Ok(v) => (v - 250.0).abs() < 0.001
		Err(_) => 1 == 0
	}
}

# per-sport HR zone keys mirror the FTP idiom; the global key is the fallback
expect Metrics.hr_zone_key(2, "Soccer") == "hr_z2_max_soccer"
expect Metrics.hr_zone_key(4, "Ride") == "hr_z4_max_ride"
expect Metrics.hr_zone_key(1, "StandUpPaddling") == "hr_z1_max_standuppaddling"
expect Metrics.hr_zone_key_global(3) == "hr_z3_max"

# ── the families doctor names as judged on the global zones ──
gz_row : Str, Bool -> { sport : Str, refused : Bool }
gz_row = |sport, refused| { sport, refused }

rowing_keys : List(Str)
rowing_keys = ["hr_z1_max_rowing", "hr_z2_max_rowing", "hr_z3_max_rowing", "hr_z4_max_rowing"]

# rides and rows on one set: both named, the family with refusals first, each
# with its counts and the exact keys that would give it zones of its own
expect {
	got = Metrics.global_zone_families(
		["hr_z1_max", "hr_z2_max", "hr_z3_max", "hr_z4_max"],
		[gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True), gz_row("VirtualRide", Bool.False), gz_row("Rowing", Bool.True), gz_row("Ride", Bool.False), gz_row("Rowing", Bool.False)],
	)
	got
		== [
			{ family: "Rowing", sports: ["Rowing"], sessions: 3, refused: 2, keys: rowing_keys },
			{ family: "Ride", sports: ["Ride", "VirtualRide"], sessions: 3, refused: 0, keys: ["hr_z1_max_ride", "hr_z2_max_ride", "hr_z3_max_ride", "hr_z4_max_ride", "hr_z1_max_virtualride", "hr_z2_max_virtualride", "hr_z3_max_virtualride", "hr_z4_max_virtualride"] },
		]
}

# rowing given all four of its own keys leaves the rides alone on the global
# set, which makes it theirs, so nothing is named; a run beside them shares it
# again, and both are named
expect {
	alone = Metrics.global_zone_families(rowing_keys, [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True)])
	shared = Metrics.global_zone_families(rowing_keys, [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True), gz_row("Run", Bool.True)])
	alone == [] and List.map(shared, |f| f.family) == ["Run", "Ride"]
}

# one key short is still the global set for that zone, and only the missing
# key is named
expect {
	got = Metrics.global_zone_families(["hr_z1_max_rowing", "hr_z2_max_rowing", "hr_z4_max_rowing"], [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True)])
	List.map(got, |f| (f.family, f.keys)) == [("Rowing", ["hr_z3_max_rowing"]), ("Ride", ["hr_z1_max_ride", "hr_z2_max_ride", "hr_z3_max_ride", "hr_z4_max_ride"])]
}

# within a family, a sport type with its own zones drops out while its sibling
# without them stays, keys and count alike
expect {
	virtual = ["hr_z1_max_virtualrow", "hr_z2_max_virtualrow", "hr_z3_max_virtualrow", "hr_z4_max_virtualrow"]
	got = Metrics.global_zone_families(virtual, [gz_row("VirtualRow", Bool.True), gz_row("Rowing", Bool.True), gz_row("Run", Bool.False)])
	List.map(got, |f| (f.family, f.sports, f.sessions, f.refused, f.keys)) == [("Rowing", ["Rowing"], 1, 1, rowing_keys), ("Run", ["Run"], 1, 0, ["hr_z1_max_run", "hr_z2_max_run", "hr_z3_max_run", "hr_z4_max_run"])]
}

# one endurance family on the global set reads it alone: lifting beside it is
# strength-like and does not count, nor does an empty sport type, and no
# sessions at all names nothing
expect Metrics.global_zone_families([], [gz_row("Ride", Bool.True), gz_row("GravelRide", Bool.False), gz_row("WeightTraining", Bool.False), gz_row("", Bool.False)]) == []
expect Metrics.global_zone_families([], []) == []

# per-sport pace-engine config keys (same data-driven shape as the FTP/zone keys)
expect Metrics.threshold_pace_key("Run") == "threshold_pace_run"
expect Metrics.threshold_pace_key("Swim") == "threshold_pace_swim"
expect Metrics.model_key("Run") == "model_run"
expect Metrics.model_key("TrailRun") == "model_trailrun"

expect Metrics.export_date_to_iso("Feb 17, 2022, 12:18:26 PM") == Ok("2022-02-17T12:18:26Z")
expect Metrics.export_date_to_iso("Jul 4, 2026, 6:05:09 AM") == Ok("2026-07-04T06:05:09Z")
expect Metrics.export_date_to_iso("Dec 31, 2025, 12:00:00 AM") == Ok("2025-12-31T00:00:00Z")
expect Metrics.export_date_to_iso("17 Feb 2022") == Err(BadExportDate)

expect Metrics.parse_utc_offset("-0500") == Ok(-300)
expect Metrics.parse_utc_offset("+0530") == Ok(330)
expect Metrics.parse_utc_offset("+0000") == Ok(0)
expect Metrics.parse_utc_offset("INVALID") == Err(BadOffset)
expect Metrics.parse_utc_offset("-05:0") == Err(BadOffset)

expect Metrics.is_auto_name("Morning Ride") and Metrics.is_auto_name("Lunch Gravel Ride") and !(Metrics.is_auto_name("45 min Power Zone Ride with Matt Wilpers"))

# group_progress: adjacent same-name rows fold into one group per workout
expect {
	pr = |name, date, dist| { name, date, sport: "Ride", distance_m: dist, moving_time: 3600, np_w: 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	gs = Metrics.group_progress([pr("A", "2025-01-01", 0.0), pr("A", "2025-02-01", 0.0), pr("B", "2025-03-01", 0.0)])
	List.len(gs) == 2 and List.first(gs).map_ok(|g| List.len(g.rows) == 2).ok_or(False)
}

# anchor_filter: exact names pass through; auto-names gate to ±10% of anchor distance;
# distance-less auto-name anchors show alone; off-date anchors drop the group.
#
# `total` and `scope_why` are BOUND rather than swallowed. The `..` stays — Roc needs it,
# since the record also carries `name` — but the two fields under test are named, which
# makes this the guard on `total`: it is what makes the hidden count see this truncation
# at all, and a `LoneNoDistance` `total` of 1 would bring back the "first session of
# this workout" falsehood. `total` differs from `List.len(rows)` on both truncating
# kinds, which is the whole point of carrying it.
expect {
	pr = |name, date, dist| { name, date, sport: "Ride", distance_m: dist, moving_time: 3600, np_w: 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, tss: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	exact = Metrics.anchor_filter({ name: "Class X", rows: [pr("Class X", "2025-01-01", 0.0)] }, "2025-01-01")
	gated = Metrics.anchor_filter({ name: "Morning Ride", rows: [pr("Morning Ride", "2025-01-01", 20000.0), pr("Morning Ride", "2025-02-01", 21000.0), pr("Morning Ride", "2025-03-01", 40000.0)] }, "2025-01-01")
	lone = Metrics.anchor_filter({ name: "Morning Ride", rows: [pr("Morning Ride", "2025-01-01", 0.0), pr("Morning Ride", "2025-02-01", 21000.0)] }, "2025-01-01")
	off = Metrics.anchor_filter({ name: "Class X", rows: [pr("Class X", "2025-01-01", 0.0)] }, "2025-09-09")
	ok_exact = match exact {
		Ok({ kind: Exact, rows, total, scope_why, .. }) => List.len(rows) == 1 and total == 1 and scope_why == ""
		_ => False
	}
	ok_gated = match gated {
		Ok({ kind: SimilarDistance(d), rows, total, scope_why, .. }) => List.len(rows) == 2 and total == 3 and (d - 20000.0).abs() < 0.001 and Str.contains(scope_why, "different distance")
		_ => False
	}
	ok_lone = match lone {
		Ok({ kind: LoneNoDistance, rows, total, scope_why, .. }) => List.len(rows) == 1 and total == 2 and Str.contains(scope_why, "recorded no distance")
		_ => False
	}
	ok_off = match off {
		Err(NoAnchor) => True
		_ => False
	}
	ok_exact and ok_gated and ok_lone and ok_off
}

expect (Metrics.mean([1.0, 2.0, 3.0]) - 2.0).abs() < 0.001 and (Metrics.mean([])).abs() < 0.001

# pct_change: a real baseline measures; a zero baseline is NoBaseline, not 0% — the
# same answer for both would report "first week ever" as "load steady (0%)"
expect {
	measured = match Metrics.pct_change(2.0, 3.0) {
		Ok(p) => (p - 50.0).abs() < 0.001
		Err(_) => 1 == 0
	}
	no_baseline = match Metrics.pct_change(0.0, 3.0) {
		Err(NoBaseline) => 1 == 1
		Ok(_) => 1 == 0
	}
	# a negative baseline is equally meaningless, not a huge negative percentage
	negative = match Metrics.pct_change(-5.0, 3.0) {
		Err(NoBaseline) => 1 == 1
		Ok(_) => 1 == 0
	}
	measured and no_baseline and negative
}

# bar scaling: lo -> 1 block, hi -> all blocks, degenerate range -> all blocks
expect Metrics.scale_to_blocks(1.2, 1.2, 1.8, 12) == 1 and Metrics.scale_to_blocks(1.8, 1.2, 1.8, 12) == 12 and Metrics.scale_to_blocks(1.5, 1.5, 1.5, 12) == 12

# trend_ends: first third avg vs last third avg (rising series -> late > early)
expect {
	e = Metrics.trend_ends([1.0, 1.0, 1.0, 2.0, 2.0, 2.0])
	(e.early - 1.0).abs() < 0.001 and (e.late - 2.0).abs() < 0.001
}

# single point: early == late == that point (no trend)
expect {
	e = Metrics.trend_ends([1.5])
	(e.early - 1.5).abs() < 0.001 and (e.late - 1.5).abs() < 0.001
}

# power zones: 7 zones; Z4 (threshold) is 91-105% FTP
expect {
	zs = Metrics.power_zones(200.0)
	z4 = List.get(zs, 3).ok_or({ z: "", name: "", lo_w: 0.0, hi_w: 0.0 })
	List.len(zs) == 7 and (z4.lo_w - 182.0).abs() < 0.001 and (z4.hi_w - 210.0).abs() < 0.001
}

# Z1 opens at 0, Z7 is open above (hi_w = 0 sentinel)
expect {
	zs = Metrics.power_zones(243.0)
	z1 = List.first(zs).ok_or({ z: "", name: "", lo_w: 9.0, hi_w: 0.0 })
	z7 = List.last(zs).ok_or({ z: "", name: "", lo_w: 0.0, hi_w: 9.0 })
	(z1.lo_w).abs() < 0.001 and (z7.hi_w).abs() < 0.001
}

# ── form trend ───────────────────────────────────────────────────────
# A real athlete shape: a month inside one band, so the label never moves while form
# swings 7 points. The delta is the thing that carries the information.
expect {
	series = [
		{ day: 100, tsb: -13.0 },
		{ day: 103, tsb: -11.0 },
		{ day: 107, tsb: -6.0 },
	]
	match Metrics.form_delta_7d(series, 107) {
		Known(d) => (d - 7.0).abs() < 0.001
		Unknown => False
	}
}

# the anchor is the latest day AT OR BEFORE the target, so a gap in the series still
# answers — 105 has no row, 103 is the standing value
expect {
	series = [{ day: 98, tsb: -4.0 }, { day: 103, tsb: -10.0 }]
	match Metrics.form_delta_7d(series, 105) {
		Known(d) => (d - (-6.0)).abs() < 0.001
		Unknown => False
	}
}

# Short history is Unknown, NOT a fabricated swing. Nothing reaches back to day 93, and
# reporting -6 - 0 = -6 here would invent a week-long plunge out of an empty series.
expect {
	series = [{ day: 100, tsb: -6.0 }]
	match Metrics.form_delta_7d(series, 100) {
		Known(_) => False
		Unknown => True
	}
}

# genuinely level is Known(0), and must stay distinguishable from Unknown above
expect {
	series = [{ day: 93, tsb: -8.0 }, { day: 100, tsb: -8.0 }]
	match Metrics.form_delta_7d(series, 100) {
		Known(d) => (d).abs() < 0.001
		Unknown => False
	}
}

# ── form band duration ───────────────────────────────────────────────
# 16 days inside -15..-5 without ever leaving. The values DRIFT (-12.5 up to -5.1)
# rather than repeating, because that is what real TSB does and because a constant
# fixture cannot tell band identity from value equality — an implementation comparing
# `v == now` instead of `form_band(v) == band_now` would pass a constant fixture and
# then return 1 every day in production, silently emitting nothing.
expect {
	series = [
		# day 99 sits in a DIFFERENT band, so the streak has a real left edge and the walk
		# stops because the band changed rather than because the series ran out. Without
		# it the answer is AtLeast(16) — correct, but it would not exercise Known at all.
		{ day: 99, tsb: -20.0 },
		{ day: 100, tsb: -12.5 },
		{ day: 101, tsb: -12.1 },
		{ day: 102, tsb: -11.4 },
		{ day: 103, tsb: -10.8 },
		{ day: 104, tsb: -10.2 },
		{ day: 105, tsb: -9.6 },
		{ day: 106, tsb: -9.1 },
		{ day: 107, tsb: -8.5 },
		{ day: 108, tsb: -8.0 },
		{ day: 109, tsb: -7.4 },
		{ day: 110, tsb: -6.9 },
		{ day: 111, tsb: -6.3 },
		{ day: 112, tsb: -5.8 },
		{ day: 113, tsb: -5.4 },
		{ day: 114, tsb: -5.2 },
		{ day: 115, tsb: -5.1 },
	]
	match Metrics.days_in_band(series, 115) {
		Known(n) => n == 16
		AtLeast(_) => False
		Unknown => False
	}
}

# -5.1 and -4.9 are numerically adjacent and in DIFFERENT bands (the boundary is -5.0).
# This is the sharpest test of band-vs-value: any implementation comparing magnitudes
# rather than labels calls these the same and returns 2.
expect {
	series = [{ day: 100, tsb: -5.1 }, { day: 101, tsb: -4.9 }]
	match Metrics.days_in_band(series, 101) {
		Known(n) => n == 1
		AtLeast(_) => False
		Unknown => False
	}
}

# a day that LEFT the band ends the streak there — 2, not the whole series
expect {
	series = [
		{ day: 111, tsb: -11.0 },
		{ day: 112, tsb: -1.0 },
		{ day: 113, tsb: -11.0 },
		{ day: 114, tsb: -11.4 },
	]
	match Metrics.days_in_band(series, 114) {
		Known(n) => n == 2
		AtLeast(_) => False
		Unknown => False
	}
}

# a GAP ends the streak rather than being stepped over: nothing is known about day 113
expect {
	series = [{ day: 112, tsb: -11.0 }, { day: 114, tsb: -11.4 }]
	match Metrics.days_in_band(series, 114) {
		Known(n) => n == 1
		AtLeast(_) => False
		Unknown => False
	}
}

# A streak that fills the whole window reports AtLeast, never Known — the caller passes a
# WINDOW, so "the walk ran out of series" is not the same answer as "the band changed".
# Reporting the cap as an exact count would claim 31 for a 45-day streak.
expect {
	series = [{ day: 100, tsb: -11.0 }, { day: 101, tsb: -11.2 }, { day: 102, tsb: -11.4 }]
	match Metrics.days_in_band(series, 102) {
		AtLeast(n) => n == 3
		Known(_) => False
		Unknown => False
	}
}

# no series reaching the anchor at all is Unknown, not a streak of 0 or 1
expect {
	match Metrics.days_in_band([], 114) {
		Known(_) => False
		AtLeast(_) => False
		Unknown => True
	}
}

# The anchor day itself must be present. A series ending BEFORE the anchor is Unknown —
# not Known(1) borrowed from an older day, which is what an at-or-before anchor would produce.
expect {
	match Metrics.days_in_band([{ day: 100, tsb: -11.0 }], 114) {
		Known(_) => False
		AtLeast(_) => False
		Unknown => True
	}
}

# the labels NAME the state and never prescribe
# Band BOUNDARIES, pinned exactly. Samples sitting far from the edges let every
# comparator here (<= vs <) survive any mutation, so these sit ON the edges. It
# matters more than it would for prose: days_in_band derives identity from form_band,
# so a boundary that shifts by one comparator silently changes streak COUNTS.
expect Metrics.form_band(-15.0) == HighFatigue # <= -15 is high fatigue
expect Metrics.form_band(-14.9) == FatigueBuilding
expect Metrics.form_band(-5.0) == FatigueBuilding # <= -5 is still building
expect Metrics.form_band(-4.9) == Balanced
expect Metrics.form_band(4.9) == Balanced
expect Metrics.form_band(5.0) == Fresh # < 5 is balanced, so 5.0 is fresh
expect Metrics.form_band(14.9) == Fresh
expect Metrics.form_band(15.0) == VeryFresh

expect Metrics.form_label(-20.0) == "high modeled fatigue"
expect Metrics.form_label(-9.0) == "modeled fatigue building"
expect Metrics.form_label(-1.0) == "balanced"
expect Metrics.form_label(8.0) == "fresh"
expect Metrics.form_label(20.0) == "very fresh — load has been light lately"
# the summary verdict at form -18.3 reads the words the window chip reads for
# the same value (Hud.form_band, in the window's own expects)
expect Metrics.form_label(-18.3) == "high modeled fatigue"

# epoch day 0 is 1970-01-01, and roundtrips
expect Metrics.days_from_civil(1970, 1, 1) == 0
expect Metrics.days_to_date_str(0) == "1970-01-01"
expect Metrics.date_str_to_days("2026-07-25T15:30:21Z") == Ok(Metrics.days_from_civil(2026, 7, 25))
expect {
	days = Metrics.date_str_to_days("2026-07-25").ok_or(0)
	Metrics.days_to_date_str(days) == "2026-07-25"
}

# leap-year boundary roundtrip
expect Metrics.days_to_date_str(Metrics.days_from_civil(2024, 2, 29)) == "2024-02-29"

# ── ramp rates: weekly CTL delta, honest 0 on short history ──
# a steady +5/wk build: 28 days back is 20 lower, so both numbers agree at 5
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 93, ctl: 45.0 }, { day: 86, ctl: 40.0 }, { day: 79, ctl: 35.0 }, { day: 72, ctl: 30.0 }]
	r = Metrics.ramp_rates(series, 100)
	(r.ramp_7d - 5.0).abs() < 0.001 and (r.ramp_28d_avg - 5.0).abs() < 0.001
}
# one spike week on a flat month: the WEEK is 20, the 4-week average only 5 — the pair
# is what separates a spike from a sustained build; neither number does it alone
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 93, ctl: 30.0 }, { day: 86, ctl: 30.0 }, { day: 79, ctl: 30.0 }, { day: 72, ctl: 30.0 }]
	r = Metrics.ramp_rates(series, 100)
	(r.ramp_7d - 20.0).abs() < 0.001 and (r.ramp_28d_avg - 5.0).abs() < 0.001
}
# short history: nothing 7 days back, so the honest answer is 0 — NOT today's whole CTL
expect {
	series = [{ day: 100, ctl: 42.0 }, { day: 99, ctl: 40.0 }]
	r = Metrics.ramp_rates(series, 100)
	(r.ramp_7d).abs() < 0.001 and (r.ramp_28d_avg).abs() < 0.001
}
# no history at all
expect {
	r = Metrics.ramp_rates([], 100)
	(r.ramp_7d).abs() < 0.001 and (r.ramp_28d_avg).abs() < 0.001
}
# a detraining block reads negative rather than clamping to 0
expect {
	series = [{ day: 100, ctl: 30.0 }, { day: 93, ctl: 40.0 }]
	r = Metrics.ramp_rates(series, 100)
	(r.ramp_7d + 10.0).abs() < 0.001
}
# a gap in the series resolves to the most recent day AT OR BEFORE the target, matching
# the SQL the caller uses, rather than skipping to a later row
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 90, ctl: 20.0 }]
	r = Metrics.ramp_rates(series, 100)
	(r.ramp_7d - 30.0).abs() < 0.001
}

# ── hr_missing_streak: newest-first walk, endurance only ──
expect Metrics.hr_missing_streak([]) == 0
# two strapless rides in a row
expect Metrics.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: True }]) == 2
# the most recent session recorded HR, so there is no streak at all
expect Metrics.hr_missing_streak([{ sport: "Ride", has_hr: True }, { sport: "Ride", has_hr: False }]) == 0
# a strength session between two strapless rides neither counts nor resets: lifting
# without a strap is normal, and letting it stop the walk would hide the real gap
expect Metrics.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "WeightTraining", has_hr: False }, { sport: "Ride", has_hr: False }, { sport: "Ride", has_hr: True }]) == 2
# ...and a strength session WITH hr still does not stop it, for the same reason
expect Metrics.hr_missing_streak([{ sport: "Ride", has_hr: False }, { sport: "Yoga", has_hr: True }, { sport: "Ride", has_hr: False }]) == 2
# nothing but strength sessions: no endurance history to judge, so no streak
expect Metrics.hr_missing_streak([{ sport: "WeightTraining", has_hr: False }, { sport: "Yoga", has_hr: False }]) == 0

# a storable date must be canonical, not merely parseable
expect Metrics.is_canonical_date("2026-08-09")
expect Metrics.is_canonical_date("2024-02-29") # real leap day
expect !(Metrics.is_canonical_date("tomorrow"))
expect !(Metrics.is_canonical_date(""))
expect !(Metrics.is_canonical_date("2026-08"))
# each of these PARSES and would be silently normalized to a different day
expect !(Metrics.is_canonical_date("2026-13-45"))
expect !(Metrics.is_canonical_date("2026-02-30"))
expect !(Metrics.is_canonical_date("2026-02-29")) # 2026 is not a leap year
# parses to the right day but sorts wrong as text, which is how it is compared
expect !(Metrics.is_canonical_date("2026-8-5"))
expect !(Metrics.is_canonical_date("999-01-01"))
# a timestamp is not a plan date — date_str_to_days accepts the T suffix, this must not
expect !(Metrics.is_canonical_date("2026-08-09T10:00:00Z"))

# day-of-week: 2026-07-27 is a Monday (the anchor), through the week
expect Metrics.day_of_week(Metrics.days_from_civil(2026, 7, 27)) == "Mon"
expect Metrics.day_of_week(Metrics.days_from_civil(2026, 7, 28)) == "Tue"
expect Metrics.day_of_week(Metrics.days_from_civil(2026, 8, 2)) == "Sun"
expect Metrics.day_of_week(0) == "Thu" # epoch day 0 = 1970-01-01 = Thursday
# every day of a week maps to that week's Monday, and the Monday to itself
expect {
	mon = Metrics.days_from_civil(2026, 7, 27)
	List.all([0, 1, 2, 3, 4, 5, 6], |i| Metrics.week_monday(mon + i) == mon)
		and Metrics.week_monday(mon + 7) == mon + 7
		and Metrics.week_monday(mon - 1) == mon - 7
}
# loads land on their own day; two sessions on one day sum; a day outside the
# week adds nothing anywhere
expect {
	mon = Metrics.days_from_civil(2026, 7, 27)
	got = Metrics.week_day_loads(mon, [{ d: mon, load: 50.0 }, { d: mon + 2, load: 30.0 }, { d: mon + 2, load: 10.0 }, { d: mon + 7, load: 99.0 }, { d: mon - 1, load: 99.0 }])
	List.len(got) == 7
		and (List.get(got, 0).ok_or(-1.0) - 50.0).abs() < 0.001
		and (List.get(got, 2).ok_or(-1.0) - 40.0).abs() < 0.001
		and (List.sum(got) - 90.0).abs() < 0.001
}

# epoch -> ISO datetime (UTC)
expect Metrics.epoch_to_iso(0) == "1970-01-01T00:00:00Z"
# The negative case, pinned rather than asserted in a comment elsewhere: Plan.roc rejects a
# negative last_sync_epoch specifically because this formatter mangles one, and a claim
# about an exact output string with no expect behind it is the kind that rots. `%` truncates
# toward zero, so tod is -1 and pad2 renders "0-1" rather than borrowing a second.
expect Metrics.epoch_to_iso(-1) == "1970-01-01T00:00:0-1Z"
expect Metrics.epoch_to_iso(1000000000) == "2001-09-09T01:46:40Z"

# grade-adjusted running (Minetti 2002): flat = 1.0x, +10% grade ~1.66x, -10% ~0.60x
expect (Metrics.minetti_ratio(0.0) - 1.0).abs() < 0.001
expect (Metrics.minetti_ratio(0.1) - 1.658).abs() < 0.01
expect (Metrics.minetti_ratio(-0.1) - 0.598).abs() < 0.01
# gradient clamps to +/-45% (a cliff-like reading can't run away)
expect (Metrics.minetti_ratio(2.0) - Metrics.minetti_ratio(0.45)).abs() < 0.001
# flat course: grade-adjusted distance equals raw distance
expect (Metrics.grade_adjusted_distance([0.0, 100.0, 200.0, 300.0], [10.0, 10.0, 10.0, 10.0]) - 300.0).abs() < 0.01
# steady 10% climb inflates distance by ~1.66 per segment (100m*1.658*2)
expect (Metrics.grade_adjusted_distance([0.0, 100.0, 200.0], [0.0, 10.0, 20.0]) - 331.6).abs() < 0.5
# descent discounts it (100m*0.598*2)
expect (Metrics.grade_adjusted_distance([0.0, 100.0, 200.0], [0.0, -10.0, -20.0]) - 119.5).abs() < 0.5
# a pause (no delta-distance) contributes nothing; too few samples -> 0
expect (Metrics.grade_adjusted_distance([0.0, 100.0, 100.0, 200.0], [0.0, 0.0, 0.0, 0.0]) - 200.0).abs() < 0.01
expect (Metrics.grade_adjusted_distance([42.0], [1.0]) - 0.0).abs() < 0.001
# a backwards GPS blip in cumulative distance doesn't inflate the total (jitter ignored)
expect (Metrics.grade_adjusted_distance([0.0, 100.0, 50.0, 200.0], [0.0, 0.0, 0.0, 0.0]) - 200.0).abs() < 0.01

# ── pace engine: rTSS/sTSS in speed units (reuses NP + tss_from_power) ──
# 5:00/km -> 3.333 m/s; non-positive pace -> 0
expect (Metrics.pace_to_speed(300.0) - 3.3333).abs() < 0.001
expect Metrics.pace_to_speed(0.0) == 0.0

# flat run at 3 m/s (1 Hz): grade-adjusted speed == raw speed (minetti(0)=1)
expect {
	s = Metrics.grade_adjusted_speeds([0.0, 1.0, 2.0], [0.0, 3.0, 6.0], [10.0, 10.0, 10.0])
	List.len(s) == 2 and (List.first(s).ok_or(0.0) - 3.0).abs() < 0.001
}

# +10% grade inflates the equivalent speed by minetti(0.1) ~= 1.658
expect {
	s = Metrics.grade_adjusted_speeds([0.0, 1.0], [0.0, 10.0], [0.0, 1.0])
	(List.first(s).ok_or(0.0) - (10.0 * 1.658)).abs() < 0.05
}

# stopped/jitter samples (no time or distance advance) are skipped
expect List.len(Metrics.grade_adjusted_speeds([0.0, 1.0, 1.0, 2.0], [0.0, 3.0, 3.0, 6.0], [0.0, 0.0, 0.0, 0.0])) == 2

# NGP of a constant-speed flat run equals that speed (>=30 steps fills the NP window)
expect
	match Metrics.normalized_graded_pace(
		List.fold(List.repeat(1.0, 40), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.fold(List.repeat(4.0, 40), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.repeat(0.0, 41),
	) {
		Ok(ngp) => (ngp - 4.0).abs() < 0.001
		Err(_) => False
	}

# rTSS commensurability: NGP == threshold => IF 1 => 1 h => 100 TSS
expect (Metrics.pace_tss({ ngp_speed: 3.5, threshold_speed: 3.5, dur_s: 3600.0, exponent: 2.0 }) - 100.0).abs() < 0.001
# faster than threshold scores MORE, not less — the IF direction is the whole point
expect Metrics.pace_tss({ ngp_speed: 4.0, threshold_speed: 3.5, dur_s: 3600.0, exponent: 2.0 }) > 100.0
# swim sTSS uses the same function (normalized swim speed vs CSS, no grade term)
expect Metrics.pace_tss({ ngp_speed: 1.4, threshold_speed: 1.25, dur_s: 3600.0, exponent: 3.0 }) > 100.0

# a STOP (distance flat while time advances) must NOT deflate the next speed:
# stationary for 0-2 s then 5 m in the 3rd second => one 5.0 m/s sample, not 1.67
expect {
	s = Metrics.grade_adjusted_speeds([0.0, 1.0, 2.0, 3.0], [0.0, 0.0, 0.0, 5.0], [0.0, 0.0, 0.0, 0.0])
	List.len(s) == 1 and (List.first(s).ok_or(0.0) - 5.0).abs() < 0.001
}

# normalization actually normalizes: a varying run (30 s @ 6 m/s + 30 s @ 2 m/s, mean 4)
# gives NGP ABOVE the mean, since the 4th-power weighting favors the fast segment
expect
	match Metrics.normalized_graded_pace(
		List.fold(List.repeat(1.0, 60), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.fold(List.concat(List.repeat(6.0, 30), List.repeat(2.0, 30)), [0.0], |acc, v| List.append(acc, List.last(acc).ok_or(0.0) + v)),
		List.repeat(0.0, 61),
	) {
		Ok(ngp) => ngp > 4.0
		Err(_) => False
	}

# short / empty streams surface TooShort / [] cleanly, no crash
expect Metrics.normalized_graded_pace([0.0, 1.0], [0.0, 3.0], [0.0, 0.0]).is_err()
expect List.len(Metrics.grade_adjusted_speeds([], [], [])) == 0

# graded_speed_1s: a flat course at a constant 4 m/s -> NGP speed ~ 4 (no grade adjustment),
# and the best sustained 30 s speed is ~ 4. Exercises resample -> grade-adjust -> rolling.
expect {
	time = List.map_with_index(List.repeat(0.0, 121), |_, i| (i).to_f64())
	dist = List.map_with_index(List.repeat(0.0, 121), |_, i| (i).to_f64() * 4.0)
	alt = List.repeat(0.0, 121)
	gas = Metrics.graded_speed_1s(time, dist, alt)
	ngp_ok = match Metrics.normalized_power(List.map(gas, |p| p.v)) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	best_ok = match Metrics.best_rolling_mean_1s(gas, 30) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	ngp_ok and best_ok
}

# graded_speed_1s on a COARSE recording (5 s interval, still 4 m/s). Distance is
# cumulative, so forward-HOLDING it and then differencing would give four 0 m/s samples
# and one 20 m/s spike per interval — 5x the truth, raised to the 4th power by NGP.
# Linear interpolation keeps every sample at ~4; a gapless 1 Hz fixture cannot see this.
expect {
	ramp = |n, step| List.map_with_index(List.repeat(0.0, n), |_, i| (i).to_f64() * step)
	gas = Metrics.graded_speed_1s(ramp(25, 5.0), ramp(25, 20.0), List.repeat(0.0, 25))
	all_sane = List.all(gas, |p| p.v > 3.5 and p.v < 4.5)
	ngp_ok = match Metrics.normalized_power(List.map(gas, |p| p.v)) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	all_sane and ngp_ok
}

# graded_speed_1s across a dropout LONGER than max_fill_gap: 60 s at 4 m/s, a 61 s GPS
# dropout while still running, then more. The gap is deliberately not filled, but each
# pair keeps its REAL elapsed second, so dt is 61 and the speed stays ~4. Using the list
# INDEX as time would divide 244 m by dt = 1 and emit a 244 m/s sample.
expect {
	ramp = |n, step, base| List.map_with_index(List.repeat(0.0, n), |_, i| base + (i).to_f64() * step)
	time = List.concat(ramp(60, 1.0, 0.0), ramp(60, 1.0, 120.0))
	dist = List.concat(ramp(60, 4.0, 0.0), ramp(60, 4.0, 480.0))
	gas = Metrics.graded_speed_1s(time, dist, List.repeat(0.0, 120))
	# 59 intervals either side of the dropout, and NOTHING for the dropout itself: the
	# 61 s hole is unrecorded time, so the stream reports no data rather than inventing
	# an average that NP would then weight as a single second.
	List.all(gas, |p| p.v > 3.5 and p.v < 4.5) and List.len(gas) == 118
}

# a pool swim as Strava streams it: one sample per `len_m` length, `secs` apart,
# with `rest_s` seconds at the wall after every `rest_every`-th length recorded
# as a sample at the same distance
pool_lengths : U64, F64, F64, U64, U64 -> { time : List(F64), dist : List(F64) }
pool_lengths = |n, secs, len_m, rest_every, rest_s| {
	walked = Iter.fold(
		(1.U64..<(n + 1)).iter(),
		{ t: 0.0, d: 0.0, time: [0.0], dist: [0.0] },
		|acc, i| {
			t = acc.t + secs
			d = acc.d + len_m
			if rest_every > 0 and i % rest_every == 0 and i < n {
				rt = t + (rest_s).to_f64()
				{ t: rt, d, time: List.concat(acc.time, [t, rt]), dist: List.concat(acc.dist, [d, d]) }
			} else {
				{ t, d, time: List.append(acc.time, t), dist: List.append(acc.dist, d) }
			}
		},
	)
	{ time: walked.time, dist: walked.dist }
}

# a swim's pace series (Metrics.pace_speed_1s) and its best held for `secs`,
# rolled with the swim's break, or with every other sport's when `swim` is
# false
swim_best : { time : List(F64), dist : List(F64) }, U64, Bool -> Try(F64, [TooShort])
swim_best = |s, secs, swim| {
	flat = List.repeat(0.0, List.len(s.time))
	pairs = Metrics.pace_speed_1s(s.time, s.dist, flat, "Swim")
	Metrics.best_rolling_mean_moving_within(pairs, secs, if (swim) Metrics.pace_break_s("Swim") else Metrics.pace_break_s("Run"))
}

near_or_false = |r, want|
	match r {
		Ok(v) => (v - want).abs() < 0.001
		Err(_) => Bool.False
	}

absent = |r|
	match r {
		Ok(_) => Bool.False
		Err(_) => Bool.True
	}

# 42 minutes of 25 m lengths 28 s apart: under the swim fill bound every second
# of it is motion at 25/28 m/s and the 20-minute best exists; under the 1 Hz
# bound every interval is a gap, so the same stream carries no speed at all,
# which is what a run's dropout must still get
expect {
	s = pool_lengths(90, 28.0, 25.0, 0, 0)
	flat = List.repeat(0.0, List.len(s.time))
	swim = Metrics.graded_speed_1s_within(s.time, s.dist, flat, Metrics.pace_fill_gap("Swim"))
	steady = List.len(swim) == 2520 and List.all(swim, |p| (p.v - 25.0 / 28.0).abs() < 0.001)
	steady and near_or_false(swim_best(s, 1200, Bool.True), 25.0 / 28.0) and List.is_empty(Metrics.graded_speed_1s(s.time, s.dist, flat))
}

# a sprint set is not a sustained swim: 80 lengths of 25 m in 20 s with 29 s at
# the wall after each has no 20-minute best under the swim rule, where the
# run's 30 s bound would stitch the lengths into 1.25 m/s held for 20 minutes
expect {
	set = pool_lengths(80, 20.0, 25.0, 1, 29)
	absent(swim_best(set, 1200, Bool.True)) and absent(swim_best(set, 300, Bool.True)) and near_or_false(swim_best(set, 1200, Bool.False), 1.25)
}

# the rule's edge: 5 s without distance gained after every length is a turn and
# the 20 minutes stand, 6 s is a rest and they do not; a 45 s rest after every
# 16 lengths still leaves the 5-minute best between rests
expect {
	turns = pool_lengths(90, 28.0, 25.0, 1, 5)
	rests = pool_lengths(90, 28.0, 25.0, 1, 6)
	sets = pool_lengths(90, 28.0, 25.0, 16, 45)
	near_or_false(swim_best(turns, 1200, Bool.True), 25.0 / 28.0) and absent(swim_best(rests, 1200, Bool.True)) and absent(swim_best(sets, 1200, Bool.True)) and near_or_false(swim_best(sets, 300, Bool.True), 25.0 / 28.0)
}

# slow lengths are still swimming: 25 m in 40 s and 50 m in 65 s, each stream
# sampled once per length, hold their 20 minutes at the lengths' own speed
expect {
	near_or_false(swim_best(pool_lengths(40, 40.0, 25.0, 0, 0), 1200, Bool.True), 25.0 / 40.0) and near_or_false(swim_best(pool_lengths(25, 65.0, 50.0, 0, 0), 1200, Bool.True), 50.0 / 65.0)
}

# only the swim family takes the length and turn bounds; every other sport keeps
# the 1 Hz fill bound, the 30 s break, and a still stretch up to the fill bound
expect Metrics.pace_fill_gap("Swim") == 120 and Metrics.pace_fill_gap("OpenWaterSwim") == 120 and Metrics.pace_fill_gap("Run") == Metrics.max_fill_gap and Metrics.pace_fill_gap("Rowing") == Metrics.max_fill_gap and Metrics.pace_break_s("Swim") == 6 and Metrics.pace_break_s("OpenWaterSwim") == 6 and Metrics.pace_break_s("Run") == Metrics.max_sample_gap_s and Metrics.pace_still_s("Swim") == 5 and Metrics.pace_still_s("OpenWaterSwim") == 5 and Metrics.pace_still_s("Run") == Metrics.max_fill_gap and Metrics.pace_still_s("Rowing") == Metrics.max_fill_gap

# resample_1s_linear interpolates a cumulative stream instead of holding it: two samples
# 5 s apart, 20 m covered, must produce 4 m per second — not four zeros and a 20 m jump.
expect {
	pts = Metrics.resample_1s_linear([{ t: 0.I64, v: 0.0.F64 }, { t: 5.I64, v: 20.0.F64 }])
	List.len(pts) == 6 and List.all(pts, |p| ((p.v) - (p.t).to_f64() * 4.0).abs() < 0.001)
}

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
	segs = Metrics.detect_segments(fixture, Metrics.detect_power_params)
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
	gated = Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, min_shift: 1000.0 })
	long_hold = Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, hold: 200 })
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
	List.len(works) == 4 and List.all(works, |s| (s.avg_signal - 250.0).abs() < 15.0)
}

# smooth endurance ride: an hour at ~140W with slow drift has NO structure —
# the detector must return nothing, not dress noise up as reps
expect {
	fixture = Iter.fold((0.I64..<3600).iter(), [], |acc, i| List.append(acc, { t: i, v: 140.0 + ((i).to_f64()) / 360.0 }))
	List.is_empty(Metrics.detect_segments(fixture, Metrics.detect_power_params))
}

# GPS-wobble steady run: 40 min at ~3.3 m/s with deterministic wobble — zero work
# segments under PACE parameters (wobble must not invent efforts)
expect {
	wobble = |i| ((((i * 31) % 7)).to_f64() - 3.0) * 0.1
	fixture = Iter.fold((0.I64..<2400).iter(), [], |acc, i| List.append(acc, { t: i, v: 3.3 + wobble(i) }))
	List.is_empty(Metrics.detect_segments(fixture, Metrics.detect_pace_params))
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
	segs = Metrics.detect_segments(fixture, Metrics.detect_power_params)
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
	r1 = Metrics.segment_hr(rep1, NextWorkAt(600.I64), full)
	r1_ok = match r1 {
		Hr(h) => (h.avg_hr - 150.0).abs() < 0.001 and (h.peak_hr - 150.0).abs() < 0.001 and h.rec_drop_60s == Known(40.0)
		NoHr => False
	}
	# next work at 520 < end+65: the "recovery" window would measure the next effort
	guarded = match Metrics.segment_hr(rep1, NextWorkAt(520.I64), full) {
		Hr(h) => h.rec_drop_60s == Unknown
		NoHr => False
	}
	# stream truncated right at the rep's end: no after-window, drop must be Unknown —
	# a 0.0 here would be a fabricated flat-recovery fitness marker
	truncated = match Metrics.segment_hr(rep1, NoNextWork, hr_to(485)) {
		Hr(h) => h.rec_drop_60s == Unknown
		NoHr => False
	}
	no_hr = Metrics.segment_hr(rep1, NoNextWork, []) == NoHr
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_pace_params), |s| s.kind == Work)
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
		works = List.keep_if(Metrics.detect_segments(run(block, wob), Metrics.detect_pace_params), |s| s.kind == Work)
		match works {
			[w] => (w.dur_s - block).abs() <= 30 and (w.avg_signal - 3.6).abs() < 0.1
			_ => False
		}
	}
	steps = Iter.fold((0.I64..<3600).iter(), [], |acc, i| List.append(acc, { t: i, v: if (i < 1200) 2.8 else if (i < 2400) 3.1 else 3.4 }))
	found(1200, |_| 0.0) and found(300, |_| 0.0) and found(1200, wobble) and found(300, wobble)
		and List.is_empty(List.keep_if(Metrics.detect_segments(steps, Metrics.detect_pace_params), |s| s.kind == Work))
}

# A run as a phone's GPS records it: each moving second's speed from `legs`
# (centimetres a second, for so many seconds), a sample every 1 to 3
# seconds drawn from `seed`, the distance in whole steps of 7 m, and each
# of `stops` standing still for its seconds before the moving second it
# names, recorded (the distance repeating while the samples go on) or
# paused (no sample inside it).
gps_run : I64, List({ secs : I64, cms : I64 }), List({ at : I64, secs : I64, paused : Bool }) -> { time : List(F64), dist : List(F64) }
gps_run = |seed, legs, stops| Metrics.gps_record(seed, Metrics.gps_seconds(legs), stops)

# the work the engine's pace detection finds in a GPS run
gps_work = |run| {
	flat = List.repeat(0.0, List.len(run.time))
	pairs = Metrics.pace_detect_1s(run.time, run.dist, flat, Metrics.pace_fill_gap("Run"))
	List.keep_if(Metrics.detect_segments(pairs, Metrics.detect_pace_params), |s| s.kind == Work)
}

# A stretch without distance gained keeps only its first sample when the
# next gain comes within the bound, and every sample when it does not: two
# seconds of a repeated 7 m step are one move, twenty are a stop.
expect {
	c = Metrics.collapse_still([0.0, 2.0, 3.0, 5.0, 6.0, 26.0, 28.0], [0.0, 7.0, 7.0, 14.0, 14.0, 14.0, 21.0], List.repeat(0.0, 7), 10)
	c.time == [0.0, 2.0, 5.0, 6.0, 26.0, 28.0] and c.dist == [0.0, 7.0, 14.0, 14.0, 14.0, 21.0]
}

# A steady run recorded by GPS, easy or brisk, stops and all, holds no
# work on any sample spacing.
expect {
	steady = |seed, cms| gps_work(gps_run(seed, [{ secs: 3600, cms }], Metrics.gps_stops))
	List.is_empty(steady(1, 245)) and List.is_empty(steady(7, 245)) and List.is_empty(steady(42, 320))
}

# One threshold block inside an easy run recorded by GPS, a stop standing
# inside it, is found where it is: one work segment starting where the
# block does on the clock, lasting the block and the stop, at the block's
# speed, for a 20-minute and a 5-minute block on two sample spacings.
expect {
	block = |seed, secs| gps_work(gps_run(seed, [{ secs: 600, cms: 245 }, { secs, cms: 360 }, { secs: 3000 - secs, cms: 245 }], Metrics.gps_stops))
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
	reps = |seed| gps_work(gps_run(seed, legs, Metrics.gps_stops))
	five = |works| List.len(works) == 5 and List.all(works, |w| w.dur_s >= 150 and w.dur_s <= 240 and (w.avg_signal - 3.6).abs() < 0.2)
	five(reps(3)) and five(reps(11))
}

# whether `works` are the efforts `want` names, one for one and in order:
# each starting within 30 s of its clock second, lasting within 30 s of its
# seconds, at within 0.15 m/s of its speed
gps_found : List(Metrics.Segment), List({ at : I64, secs : I64, mps : F64 }) -> Bool
gps_found = |works, want|
	List.len(works) == List.len(want)
		and List.all(List.map2(works, want, |w, x| (w.start_s - x.at).abs() <= 30 and (w.dur_s - x.secs).abs() <= 30 and (w.avg_signal - x.mps).abs() < 0.15), |ok| ok)

# The road run's recording carries a GPS stream's noise: samples 1 to 3
# seconds apart except across a paused stop, every distance a whole number
# of 7 m steps, and between a fifth and two fifths of the samples repeating
# the distance before them on an easy run.
expect {
	run = Metrics.gps_record(1, Metrics.gps_rough(Metrics.gps_seconds([{ secs: 3600, cms: 245 }])), Metrics.gps_stops)
	gaps = List.map2(List.drop_last(run.time, 1), List.drop_first(run.time, 1), |a, b| b - a)
	paused = List.len(List.keep_if(Metrics.gps_stops, |s| s.paused))
	spaced = List.len(List.keep_if(gaps, |g| g < 1.0 or g > 3.0)) == paused
	stepped = List.all(
		run.dist,
		|d| {
			m = d.round_to_i64_try().ok_or(-1)
			m.to_f64() == d and m % 7 == 0
		},
	)
	still = Metrics.gps_record(1, Metrics.gps_seconds([{ secs: 3600, cms: 245 }]), []).dist
	repeats = List.len(List.keep_if(List.map2(List.drop_last(still, 1), List.drop_first(still, 1), |a, b| b == a), |r| r)).to_f64() / (List.len(still) - 1).to_f64()
	spaced and stepped and repeats > 0.2 and repeats < 0.4
}

# A steady road run, its turns, GPS jumps and stops included, holds no work,
# easy or brisk, on any sample spacing.
expect {
	steady = |seed, cms| gps_work(Metrics.gps_record(seed, Metrics.gps_rough(Metrics.gps_seconds([{ secs: 3600, cms }])), Metrics.gps_stops))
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
	reps = |seed| gps_work(Metrics.gps_record(seed, Metrics.gps_rough(Metrics.gps_seconds(legs)), Metrics.gps_stops))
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
	surges = |seed| gps_work(Metrics.gps_record(seed, Metrics.gps_rough(Metrics.gps_seconds(legs)), Metrics.gps_stops))
	gps_found(surges(5), want) and gps_found(surges(9), want)
}

# A beginner's run/walk from its first minute, a minute running at 2.5 m/s
# and a minute walking at 1.4 m/s for half an hour, on the road run's
# recording, holds no work: each minute is shorter than the pace hold.
expect {
	legs = List.join(List.repeat([{ secs: 60, cms: 250 }, { secs: 60, cms: 140 }], 15))
	run_walk = |seed| gps_work(Metrics.gps_record(seed, Metrics.gps_rough(Metrics.gps_seconds(legs)), Metrics.gps_stops))
	List.is_empty(run_walk(5)) and List.is_empty(run_walk(9))
}

# A GPS run's 5-, 10- and 20-minute bests and its NGP, from the series the
# stored numbers read, and the 20-minute best from the stream as recorded.
gps_bests = |run| {
	flat = List.repeat(0.0, List.len(run.time))
	pairs = Metrics.pace_speed_1s(run.time, run.dist, flat, "Run")
	recorded = Metrics.graded_speed_1s_within(run.time, run.dist, flat, Metrics.pace_fill_gap("Run"))
	brk = Metrics.pace_break_s("Run")
	{
		b5: Metrics.best_rolling_mean_moving_within(pairs, 300, brk),
		b10: Metrics.best_rolling_mean_moving_within(pairs, 600, brk),
		b20: Metrics.best_rolling_mean_moving_within(pairs, 1200, brk),
		ngp: Metrics.normalized_power(List.map(pairs, |p| p.v)),
		recorded20: Metrics.best_rolling_mean_moving_within(recorded, 1200, brk),
	}
}

# within `frac` of `want`, and false when there is no value
near_frac = |r, want, frac|
	match r {
		Ok(v) => ((v - want) / want).abs() < frac
		Err(_) => Bool.False
	}

# two stops, one recorded standing still and one paused
two_stops : List({ at : I64, secs : I64, paused : Bool })
two_stops = [{ at: 300, secs: 25, paused: Bool.False }, { at: 2400, secs: 30, paused: Bool.True }]

# A steady run recorded by GPS, stops and all, holds its 5-, 10- and
# 20-minute bests and its NGP within 3% of the speed it was run at, easy and
# brisk, on several sample spacings. Read as recorded, an easy run with two
# stops has a 20-minute best over 20% faster than it was run, and with every
# stop it has none: its seconds without gain drop out, and no stretch
# between the longer stops holds 20 moving minutes.
expect {
	steady = |seed, cms| {
		b = gps_bests(gps_run(seed, [{ secs: 3600, cms }], Metrics.gps_stops))
		want = cms.to_f64() / 100.0
		near_frac(b.b5, want, 0.03) and near_frac(b.b10, want, 0.03) and near_frac(b.b20, want, 0.03) and near_frac(b.ngp, want, 0.03)
	}
	fast_as_recorded = |seed| {
		b = gps_bests(gps_run(seed, [{ secs: 3600, cms: 245 }], two_stops))
		near_frac(b.b20, 2.45, 0.03)
			and (
				match b.recorded20 {
					Ok(v) => v > 2.45 * 1.2
					Err(_) => Bool.False
				}
			)
	}
	none_as_recorded = |seed| absent(gps_bests(gps_run(seed, [{ secs: 3600, cms: 245 }], Metrics.gps_stops)).recorded20)
	steady(1, 245) and steady(7, 245) and steady(42, 320) and steady(3, 360) and fast_as_recorded(1) and fast_as_recorded(7) and none_as_recorded(1)
}

# A 20-minute threshold block inside an easy run recorded by GPS gives a
# 20-minute and a 5-minute best within 3% of the block's speed, so the
# threshold derived from it is the athlete's.
expect {
	block = |seed| gps_bests(gps_run(seed, [{ secs: 600, cms: 245 }, { secs: 1200, cms: 360 }, { secs: 1800, cms: 245 }], two_stops))
	held = |b| near_frac(b.b20, 3.6, 0.03) and near_frac(b.b5, 3.6, 0.03)
	held(block(1)) and held(block(7))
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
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
	List.is_empty(Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, shift_frac: 5.0 }))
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
	near_flat = Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, min_shift: 30.0 })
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
	above = Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, min_shift: 30.0 })
	below = Metrics.detect_segments(fixture, { ..Metrics.detect_power_params, min_shift: 200.0 })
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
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
	List.is_empty(Metrics.detect_segments(fixture, Metrics.detect_power_params))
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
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
	works = List.keep_if(Metrics.detect_segments(fixture, Metrics.detect_power_params), |s| s.kind == Work)
	List.len(works) >= 3 and List.all(works, |s| s.avg_signal >= 230.0 and s.avg_signal <= 255.0)
}

# ── stimulus spacing: dedup, sort, upper median; honest Unknown below
# two distinct dates
expect {
	Metrics.median_gap_days([100, 103, 107, 110]) == Known(3)
		and Metrics.median_gap_days([110, 100, 103, 107]) == Known(3)
		and Metrics.median_gap_days([100, 100, 104]) == Known(4)
		and Metrics.median_gap_days([100]) == Unknown
		and Metrics.median_gap_days([]) == Unknown
		and Metrics.median_gap_days([100, 101]) == Known(1)
}

# ── coverage split: sums to exactly 100 under every rounding shape —
# thirds, halves, tiny slivers, single-tier, and the all-zero honest case
expect {
	sum_of = |c| c.high_pct + c.medium_pct + c.low_pct
	thirds = Metrics.coverage_pcts(1.0, 1.0, 1.0)
	halves = Metrics.coverage_pcts(50.0, 50.0, 0.0)
	sliver = Metrics.coverage_pcts(99.9, 0.05, 0.05)
	lone = Metrics.coverage_pcts(0.0, 0.0, 42.0)
	zero = Metrics.coverage_pcts(0.0, 0.0, 0.0)
	sum_of(thirds) == 100 and sum_of(halves) == 100 and sum_of(sliver) == 100
		and thirds.high_pct == 34 and thirds.medium_pct == 33 and thirds.low_pct == 33
		and halves.high_pct == 50 and halves.medium_pct == 50
		and lone.low_pct == 100 and sum_of(lone) == 100
		and sum_of(zero) == 0
}

# ── baseline primitives: fixed band edges are symmetric and total;
# percentile is direction-free rank, exact at the edges
expect {
	Metrics.duration_band(2699) == { lo: 1200, hi: 2700 }
		and Metrics.duration_band(2700) == { lo: 2700, hi: 4500 }
		and Metrics.duration_band(0) == { lo: 0, hi: 1200 }
		and Metrics.duration_band(90000) == { lo: 7200, hi: 8640000 }
		and Metrics.duration_band(90000) == Metrics.duration_band(2000000)
		and Metrics.duration_band(2650) == Metrics.duration_band(1250)
}

expect {
	Metrics.percentile_of([1.0, 2.0, 3.0, 4.0], 4.0) == 100
		and Metrics.percentile_of([1.0, 2.0, 3.0, 4.0], 1.0) == 25
		and Metrics.percentile_of([1.0, 2.0, 3.0, 4.0], 0.5) == 0
		and Metrics.percentile_of([1.0, 2.0, 3.0, 4.0], 2.5) == 50
		and Metrics.percentile_of([5.0], 5.0) == 100
		and Metrics.percentile_of([], 1.0) == 0
}

# ── season blocks (ADR 0011) ────────────────────────────────────────
# A block is bounded by ABSENCE. These pin the boundary rule itself, because
# every wrong definition considered still produces plausible-looking output.
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 3.I64, complete: True }
	# three trained weeks, two weeks off, two more: exactly one gap at the
	# default threshold, so two blocks
	bs = Metrics.season_blocks([w(0, 100.0), w(1, 120.0), w(2, 140.0), w(5, 90.0), w(6, 95.0)], 2)
	two = List.len(bs) == 2
	sizes = List.map(bs, |b| b.weeks) == [3, 2]
	loads = match List.first(bs) {
		Ok(b) => (b.total_load - 360.0).abs() < 0.001
		Err(_) => False
	}
	# ONE week off is training through, not a boundary -- a rest week is part
	# of a block, which is the whole reason the threshold is two
	one_off = List.len(Metrics.season_blocks([w(0, 100.0), w(2, 120.0)], 2)) == 1
	# a week PRESENT with zero load is absence: daily_load carries rest days
	# so CTL can decay, and counting them as training would erase every gap
	zero_is_absence = List.len(Metrics.season_blocks([w(0, 100.0), w(1, 0.0), w(2, 0.0), w(3, 120.0)], 2)) == 2
	two and sizes and loads and one_off and zero_is_absence
}

# a block's trend is a measured slope, and is withheld where it cannot mean anything
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	rising = Metrics.season_blocks([w(0, 100.0), w(1, 200.0), w(2, 300.0), w(3, 400.0)], 2)
	up = match List.first(rising) {
		# +100 TSS/week, perfectly linear
		Ok(b) => b.trend_known and (b.slope - 100.0).abs() < 0.001 and (b.r2 - 1.0).abs() < 0.001
		Err(_) => False
	}
	falling = Metrics.season_blocks([w(0, 400.0), w(1, 300.0), w(2, 200.0)], 2)
	down = match List.first(falling) {
		Ok(b) => (b.slope + 100.0).abs() < 0.001
		Err(_) => False
	}
	# a flat block has a real zero slope, NOT an unknown one -- "no trend" is
	# an answer, and r2 is 0 because there is no variance to explain
	flat = Metrics.season_blocks([w(0, 200.0), w(1, 200.0), w(2, 200.0)], 2)
	level = match List.first(flat) {
		Ok(b) => b.trend_known and (b.slope).abs() < 0.001 and (b.r2).abs() < 0.001
		Err(_) => False
	}
	# two weeks: r2 would be 1 by construction and the slope is just the
	# difference, so neither is published (the same rule the CP fit uses)
	pair = Metrics.season_blocks([w(0, 100.0), w(1, 300.0)], 2)
	withheld = match List.first(pair) {
		Ok(b) => !(b.trend_known) and (b.slope).abs() < 0.001
		Err(_) => False
	}
	# a noisy block still reports its slope, with a low r2 saying so
	noisy = Metrics.season_blocks([w(0, 100.0), w(1, 400.0), w(2, 150.0), w(3, 380.0)], 2)
	graded = match List.first(noisy) {
		Ok(b) => b.trend_known and b.r2 < 0.5
		Err(_) => False
	}
	up and down and level and withheld and graded
}

# The regression's x is the CALENDAR-week ordinal, not the position in the list.
# They are identical for contiguous weeks -- which is every other expect here --
# so this is the only expect that exercises the distinction ADR 0011 is built on
# (a rest week is trained through, not a boundary): swapping the two axes changes
# real slopes.
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	# weeks 0,1,3,4 -- week 2 is an interior rest week. Loads chosen so the two
	# x-axes disagree: by calendar ordinal the slope is +100/wk exactly.
	gapped = Metrics.season_blocks([w(0, 100.0), w(1, 200.0), w(3, 400.0), w(4, 500.0)], 2)
	match List.first(gapped) {
		Ok(b) =>
		# one block (a single week off trains through), four trained weeks
		# across a five-week span, and the slope reads the calendar
			b.weeks == 4 and b.trend_known
				and (b.slope - 100.0).abs() < 0.001
				and (b.r2 - 1.0).abs() < 0.001
				# by list index the same points would fit 133.33/wk at r2 0.9926
				and (b.slope - 133.333).abs() > 1.0
		Err(_) => False
	}
}

# A week still in progress is a PARTIAL sum, not a low week. Left in the
# regression it is a large negative outlier at the right edge, so one
# early-week session makes training MORE look like weaker "building" and the
# slope swings back when the week completes. It still counts toward load,
# weeks and sessions.
expect {
	w = |wk, tss, c| { week_start: wk * 7, tss, sessions: 1.I64, complete: c }
	full = [w(0, 100.0, True), w(1, 200.0, True), w(2, 300.0, True), w(3, 400.0, True)]
	closed_b = Metrics.season_blocks(full, 2)
	open_b = Metrics.season_blocks(List.append(full, w(4, 30.0, False)), 2)
	same_trend = match (List.first(closed_b), List.first(open_b)) {
		(Ok(c), Ok(o)) => (c.slope - o.slope).abs() < 0.001 and (c.r2 - o.r2).abs() < 0.001
		_ => False
	}
	# ...and the partial week is still counted everywhere else
	counted = match List.first(open_b) {
		Ok(o) => o.weeks == 5 and (o.total_load - 1030.0).abs() < 0.001
		Err(_) => False
	}
	# with the partial week IN the fit the slope would collapse; this pins the
	# exclusion
	would_collapse = match List.first(Metrics.season_blocks(List.append(full, w(4, 30.0, True)), 2)) {
		Ok(x) => x.slope < 60.0
		Err(_) => False
	}
	same_trend and counted and would_collapse
}

# The fitted line's ENDPOINTS, because a slope plus a low r2 is routinely read
# as "no trend" -- r2 is scatter, not evidence the slope is zero.
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	# perfectly linear 100..400 over four weeks: the line runs exactly 100 to 400
	clean = Metrics.season_blocks([w(0, 100.0), w(1, 200.0), w(2, 300.0), w(3, 400.0)], 2)
	exact = match List.first(clean) {
		Ok(b) => (b.fitted_start - 100.0).abs() < 0.001 and (b.fitted_end - 400.0).abs() < 0.001
		Err(_) => False
	}
	# a NOISY block with a low r2 still has endpoints far apart: a low r2 is
	# scattered weeks, not the absence of a trend
	noisy = Metrics.season_blocks([w(0, 300.0), w(1, 120.0), w(2, 260.0), w(3, 80.0), w(4, 200.0), w(5, 40.0)], 2)
	declined = match List.first(noisy) {
		Ok(b) => b.r2 < 0.6 and b.fitted_start - b.fitted_end > 100.0
		Err(_) => False
	}
	# and a block with no trend has endpoints that agree
	flat = Metrics.season_blocks([w(0, 200.0), w(1, 200.0), w(2, 200.0)], 2)
	level = match List.first(flat) {
		Ok(b) => (b.fitted_start - b.fitted_end).abs() < 0.001
		Err(_) => False
	}
	exact and declined and level
}

# degenerate inputs produce no blocks rather than a fabricated one
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	Metrics.season_blocks([], 2) == []
		and Metrics.season_blocks([w(0, 0.0), w(1, 0.0)], 2) == []
		# a single trained week IS a block -- one week of training happened
		and List.len(Metrics.season_blocks([w(0, 100.0)], 2)) == 1
		# and a continuous run is ONE block however long, never subdivided to look
		# more useful (ADR 0011: splitting fabricates the boundary)
		and List.len(Metrics.season_blocks(Iter.fold((0.I64..<47).iter(), [], |acc, i| List.append(acc, w(i, 200.0))), 2)) == 1
}

# exp_neg against known values — there is no `.exp()` method on F64 at all on
# this compiler, so this is the only exponential in the codebase that is
# computed rather than tabulated
expect {
	near = |a, b| (a - b).abs() < 0.000001
	near(Metrics.exp_neg(0.0), 1.0)
		and near(Metrics.exp_neg(1.0), 0.3678794412)
		and near(Metrics.exp_neg(0.5), 0.6065306597)
		and near(Metrics.exp_neg(3.0), 0.0497870684)
		and near(Metrics.exp_neg(0.001), 0.9990004998)
		# a sign slip must not read as a plausible decay
		and near(Metrics.exp_neg(-1.0), 1.0)
}

# TTE: the model's own arithmetic, and its two honest refusals
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	# 300W is 50 over CP: 20000/50 = 400s, inside the 2-20min window
	at300 = match Metrics.time_to_exhaustion(fit, 300.0) {
		Seconds(t) => (t - 400.0).abs() < 0.001
		_ => False
	}
	# at CP the model says forever; below it, worse than forever
	at_cp = Metrics.time_to_exhaustion(fit, 250.0) == BelowCp
	below = Metrics.time_to_exhaustion(fit, 200.0) == BelowCp
	# 600W is 350 over: 57s — real, but far outside where the model holds
	sprint = match Metrics.time_to_exhaustion(fit, 600.0) {
		OutsideModel(t) => (t - 57.142857).abs() < 0.001
		_ => False
	}
	# 265W is 15 over: 1333s, past twenty minutes
	long = match Metrics.time_to_exhaustion(fit, 265.0) {
		OutsideModel(_) => True
		_ => False
	}
	at300 and at_cp and below and sprint and long
}

# TTE on critical speed: CS 4.0 m/s and D' 240 m. 3:45/km is 4.4444 m/s,
# 0.4444 over CS, so D' lasts 240/0.4444 = 540 s, inside the band; 4:00/km is
# 4.1667 m/s, 0.1667 over, so 1440 s, past twenty minutes; at and below CS
# the model has no limit.
expect {
	fit = { cs: 4.0, d_prime: 240.0 }
	inside = match Metrics.time_to_exhaustion_speed(fit, 1000.0 / 225.0) {
		Seconds(t) => (t - 540.0).abs() < 0.001
		_ => False
	}
	long = match Metrics.time_to_exhaustion_speed(fit, 1000.0 / 240.0) {
		OutsideModel(t) => (t - 1440.0).abs() < 0.001
		_ => False
	}
	# 8.0 m/s is 4.0 over: 60 s, real arithmetic below the band
	sprint = match Metrics.time_to_exhaustion_speed(fit, 8.0) {
		OutsideModel(t) => (t - 60.0).abs() < 0.001
		_ => False
	}
	inside and long and sprint and Metrics.time_to_exhaustion_speed(fit, 4.0) == BelowCs and Metrics.time_to_exhaustion_speed(fit, 3.0) == BelowCs
}

# the 120 s and 1200 s edges are inside the band on both models
expect {
	short_edge = match Metrics.time_to_exhaustion_speed({ cs: 4.0, d_prime: 240.0 }, 6.0) {
		Seconds(t) => (t - 120.0).abs() < 0.001
		_ => False
	}
	long_edge = match Metrics.time_to_exhaustion({ cp: 250.0, w_prime: 12000.0 }, 260.0) {
		Seconds(t) => (t - 1200.0).abs() < 0.001
		_ => False
	}
	short_edge and long_edge
}

# the longest point at or above a target, from the points given and no others
expect {
	pts = [{ dur_s: 300.0, value: 4.8 }, { dur_s: 600.0, value: 4.4 }, { dur_s: 1200.0, value: 4.2 }]
	a = Metrics.longest_at_or_above(pts, 4.4)
	b = Metrics.longest_at_or_above(pts, 4.5)
	c = Metrics.longest_at_or_above(pts, 5.0)
	(a.dur_s - 600.0).abs() < 0.001 and (a.value - 4.4).abs() < 0.001
		and (b.dur_s - 300.0).abs() < 0.001
		and (c.dur_s).abs() < 0.001 and (c.value).abs() < 0.001
}

# a pace literal reads as metres per second in its own unit, and refuses the rest
expect {
	km = Metrics.parse_pace("4:10/km")
	swim = Metrics.parse_pace("1:40/100m")
	row = Metrics.parse_pace("2:05/500m")
	mi = Metrics.parse_pace("6:45/mi")
	ok_km = match km {
		Ok(p) => p.unit == "/km" and (p.pace_s - 250.0).abs() < 0.001 and (p.speed - 4.0).abs() < 0.001
		Err(_) => False
	}
	ok_swim = match swim {
		Ok(p) => p.unit == "/100m" and (p.speed - 1.0).abs() < 0.001
		Err(_) => False
	}
	ok_row = match row {
		Ok(p) => (p.speed - 4.0).abs() < 0.001
		Err(_) => False
	}
	ok_mi = match mi {
		Ok(p) => (p.speed - 1609.344 / 405.0).abs() < 0.001
		Err(_) => False
	}
	refused = |s|
		match Metrics.parse_pace(s) {
			Err(BadPace) => True
			Ok(_) => False
		}
	# the unit is read in any case and published in the one spelling the schema names
	ok_upper = match Metrics.parse_pace("4:10/KM") {
		Ok(p) => p.unit == "/km" and (p.speed - 4.0).abs() < 0.001
		Err(_) => False
	}
	ok_km and ok_swim and ok_row and ok_mi and ok_upper
		and List.all(["4:10", "4:10/furlong", "4:1/km", "0:05/km", "300", "1", "60:01/km"], refused)
}

# W' balance: drains above CP, reconstitutes below it, is ALLOWED to go
# negative, and a recording gap is bridged rather than credited as recovery
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	hard = Iter.fold((0.I64..<100).iter(), [], |acc, i| List.append(acc, { t: i, v: 350.0 }))
	bal = Metrics.w_prime_balance(hard, fit)
	# 100 samples at 100W over CP = 10 kJ spent, half the tank
	spent = match List.last(bal) {
		Ok(b) => (b - 10000.0).abs() < 200.0
		Err(_) => False
	}
	# then easy riding puts some back
	rest = List.concat(hard, Iter.fold((0.I64..<300).iter(), [], |acc, i| List.append(acc, { t: 100 + i, v: 150.0 })))
	recovered = match List.last(Metrics.w_prime_balance(rest, fit)) {
		Ok(b) => b > 10000.0 and b <= 20000.0
		Err(_) => False
	}
	# An effort past the tank's capacity goes NEGATIVE, and must: clamping at
	# zero would reset the accumulated deficit, so every sample after the first
	# clamp is scored against a tank that silently refilled. The negative is
	# also the only signal that the FIT does not describe this rider, which is
	# information the caller needs (Report flags it as `model_exceeded`).
	epic = Iter.fold((0.I64..<1000).iter(), [], |acc, i| List.append(acc, { t: i, v: 400.0 }))
	epic_bal = Metrics.w_prime_balance(epic, fit)
	# 1000s at 150W over CP = 150 kJ against a 20 kJ tank: 130 kJ past empty.
	# A floor here reports 0 and hides a 7.5x model failure as "emptied".
	overdrawn = match List.last(epic_bal) {
		Ok(b) => (b + 130000.0).abs() < 500.0
		Err(_) => False
	}
	# monotone down throughout, since the power never drops back below CP
	never_refills = match (List.first(epic_bal), List.last(epic_bal)) {
		(Ok(f), Ok(l)) => l < f
		_ => False
	}
	spent and recovered and overdrawn and never_refills
}

# the clock never runs backwards: a stamp EARLIER than the last charges no
# time AND does not let the next stamp re-bill the span it already covered
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	p = |t, v| { t, v }
	# 0,10,5,20 spans 20s at 100W over CP = 2000 J spent, not 2500
	jumbled = Metrics.w_prime_balance([p(0, 350.0), p(10, 350.0), p(5, 350.0), p(20, 350.0)], fit)
	correct = match List.last(jumbled) {
		Ok(b) => (b - 18000.0).abs() < 0.001
		Err(_) => False
	}
	# and sorted input is completely unaffected -- the guard is defensive, and
	# a guard that changed the normal path would be a regression
	sorted = Metrics.w_prime_balance([p(0, 350.0), p(5, 350.0), p(10, 350.0), p(20, 350.0)], fit)
	unchanged = match List.last(sorted) {
		Ok(b) => (b - 18000.0).abs() < 0.001
		Err(_) => False
	}
	correct and unchanged
}

# rep bands separate workouts that session bands would merge: a 3x2min
# VO2 set and a 3x12min threshold block are not the same session shape
expect {
	Metrics.rep_duration_band(120) != Metrics.rep_duration_band(720)
		and Metrics.rep_duration_band(720) == { lo: 600, hi: 900 }
		and Metrics.rep_duration_band(180) == { lo: 180, hi: 360 }
		and Metrics.rep_duration_band(59) == { lo: 0, hi: 60 }
		and Metrics.rep_duration_band(3600) == { lo: 1800, hi: 86400 }
		# symmetric: two durations in one band agree about each other
		and Metrics.rep_duration_band(610) == Metrics.rep_duration_band(890)
		# and the session-scale rule really would have merged them
		and Metrics.duration_band(120) == Metrics.duration_band(720)
}

# the float gate and the integer gate are the SAME gate. Mutating either alone
# fails here, which is what the census's exactness claim rests on.
expect {
	num = Metrics.anchor_uniformity_num
	den = Metrics.anchor_uniformity_den
	ratio = (num).to_f64() / (den).to_f64()
	same = (ratio - Metrics.anchor_uniformity_max).abs() < 0.0001
	# exercised at the boundary in both directions
	inside = Metrics.is_uniform_reps(100, 160)
	outside = !(Metrics.is_uniform_reps(100, 161))
	# A zero shortest rep is UNMEASURED, not perfectly uniform. The (0, 600)
	# case is already False from the arithmetic alone, so it does NOT exercise
	# the guard -- (0, 0) is the one that does, and it is the guard's only pin.
	zero_not_uniform = !(Metrics.is_uniform_reps(0, 600)) and !(Metrics.is_uniform_reps(0, 0))
	same and inside and outside and zero_not_uniform
}

# The literals behind `ctl_alpha` and `atl_alpha` (in core.Load) are
# 1 - e^(-1/tau) truncated at ~1e-10. The tolerance is atl_alpha's own
# truncation error (2.498e-10) plus 20%. The 42-day convergence expect (search
# `63.21`) already catches a reversion to the 1/tau form; this catches a
# fat-fingered digit, which that expect does not see until about the third
# decimal of atl_alpha.
expect {
	ctl_true = 1.0 - Metrics.exp_neg(1.0 / 42.0)
	atl_true = 1.0 - Metrics.exp_neg(1.0 / 7.0)
	(Metrics.ctl_alpha - ctl_true).abs() < 0.0000000003
		and (Metrics.atl_alpha - atl_true).abs() < 0.0000000003
}

# ── the engine/coach boundary, pinned ───────────────────────────────
# Stride describes state; it never prescribes. These expects iterate every
# band's label and state id and fail if coaching vocabulary appears in any
# of them.
expect {
	tsbs = [-25.0, -12.0, -2.0, 8.0, 20.0]
	labels = List.concat(List.map(tsbs, Metrics.form_label), List.map(tsbs, Metrics.form_state))
	List.all(labels, |l| !(Metrics.has_coaching_language(l)))
}

# the predicate itself catches ordinary prescriptive phrasing and passes
# descriptive state
expect {
	Metrics.has_coaching_language("balanced — ease off today and take a rest day")
		and Metrics.has_coaching_language("you should consider recovery")
		and Metrics.has_coaching_language("fitness building — avoid hard work")
		and !(Metrics.has_coaching_language("high modeled fatigue"))
		and !(Metrics.has_coaching_language("load ramping (23%)"))
		and !(Metrics.has_coaching_language("fitness building"))
}

# form_state is a stable enum: exactly these five ids, snake_case, one per band
expect {
	ids = List.map([-25.0, -12.0, -2.0, 8.0, 20.0], Metrics.form_state)
	ids == ["high_modeled_fatigue", "modeled_fatigue_building", "balanced", "fresh", "very_fresh"]
}

# ── arg_i64 / arg_u64 / arg_f64: user-argument number parsing ───────────
# Plain integers parse; every non-digit form is refused BEFORE the stdlib sees it,
# which is what makes the accepted SHAPE independent of the compiler pin. Not the whole
# set: overflow stays the stdlib's call, and arg_i64/arg_f64 differ there on purpose
# ("99999999999999999999" is Err for the integer, Ok(1e20) for the float).
expect Metrics.is_plain_int("10") and Metrics.is_plain_int("-3") and Metrics.is_plain_int("0")
expect !(Metrics.is_plain_int("1e1")) and !(Metrics.is_plain_int("3.3e1")) and !(Metrics.is_plain_int("1E1"))
expect !(Metrics.is_plain_int("")) and !(Metrics.is_plain_int("-")) and !(Metrics.is_plain_int("ten")) and !(Metrics.is_plain_int(" 1"))
expect !(Metrics.is_plain_int("0x10")) and !(Metrics.is_plain_int("1_0")) and !(Metrics.is_plain_int("+1"))
# both ENDS of the digit range: '/' is 47 and ':' is 58, so a range widened by one
# either way to 47..58 would admit "1/0" and "1:0"; this is the only pin on either end
expect !(Metrics.is_plain_int("1/0")) and !(Metrics.is_plain_int("1:0"))
# ...and the SAME bounds on is_plain_decimal, which the line above does not cover:
# each of the two functions needs its own pin on both ends
expect !(Metrics.is_plain_decimal("1/0")) and !(Metrics.is_plain_decimal("1:0"))
expect Metrics.is_plain_decimal("7.5") and Metrics.is_plain_decimal("7") and Metrics.is_plain_decimal("-0.5")
expect !(Metrics.is_plain_decimal("1e1")) and !(Metrics.is_plain_decimal("0.5e1")) and !(Metrics.is_plain_decimal("7.5.5"))
expect !(Metrics.is_plain_decimal(".")) and !(Metrics.is_plain_decimal("")) and !(Metrics.is_plain_decimal("7,5"))
expect Metrics.arg_f64("7.5") == Ok(7.5)
expect Metrics.arg_f64("1e1") == Err(NotANumber)
expect Metrics.arg_i64("10") == Ok(10)
expect Metrics.arg_i64("-10") == Ok(-10)
expect Metrics.arg_i64("1e1") == Err(NotAnInt)
expect Metrics.arg_u64("10") == Ok(10)
expect Metrics.arg_u64("1e1") == Err(NotAnInt)
# the stdlib accepts `1e1` but not `3.3e1`; both are refused here
expect Metrics.arg_i64("1e1") == Err(NotAnInt) and Metrics.arg_i64("3.3e1") == Err(NotAnInt)

expect Metrics.parse_target("3x12:00@230W") == Ok({ reps: 3, dur_s: 720, watts: 230.0 })
expect Metrics.parse_target("1x0:30@1W") == Ok({ reps: 1, dur_s: 30, watts: 1.0 })
expect Metrics.parse_target("10x3:45@305W") == Ok({ reps: 10, dur_s: 225, watts: 305.0 })
expect Metrics.parse_target("3x12:00@230") == Err(BadTarget)
expect Metrics.parse_target("3x12@230W") == Err(BadTarget)
expect Metrics.parse_target("0x12:00@230W") == Err(BadTarget)
expect Metrics.parse_target("3x12:60@230W") == Err(BadTarget)
expect Metrics.parse_target("3x0:10@230W") == Err(BadTarget)
expect Metrics.parse_target("3x12:00@0W") == Err(BadTarget)
expect Metrics.parse_target("3x12:00@2501W") == Err(BadTarget)
expect Metrics.parse_target("3x100:00@230W") == Err(BadTarget)
expect Metrics.parse_target("-3x12:00@230W") == Err(BadTarget)
expect Metrics.parse_target("threshold") == Err(BadTarget)
expect Metrics.parse_target("") == Err(BadTarget)
# parse_any_target: power is parse_target's grammar exactly, refusals included
expect Metrics.parse_any_target("3x12:00@230W") == Ok(Metrics.power_target({ reps: 3, dur_s: 720, watts: 230.0 }))
expect Metrics.parse_any_target("3x100:00@230W") == Err(BadTarget)
expect Metrics.parse_any_target("3x12:00@2501W") == Err(BadTarget)
# hr band: 35-220 bpm, low strictly below high, a timed rep only
expect Metrics.parse_any_target("1x60:00@HR125-147") == Ok({ ..Metrics.no_target, kind: "hr", reps: 1, dur_s: 3600, hr_lo: 125, hr_hi: 147 })
expect Metrics.parse_any_target("1x2:30:00@HR120-140") == Ok({ ..Metrics.no_target, kind: "hr", reps: 1, dur_s: 9000, hr_lo: 120, hr_hi: 140 })
expect Metrics.parse_any_target("1x60:00@HR147-125") == Err(BadTarget)
expect Metrics.parse_any_target("1x60:00@HR140-140") == Err(BadTarget)
expect Metrics.parse_any_target("1x60:00@HR30-140") == Err(BadTarget)
expect Metrics.parse_any_target("1x60:00@HR120-221") == Err(BadTarget)
expect Metrics.parse_any_target("1x60:00@HR125") == Err(BadTarget)
expect Metrics.parse_any_target("1x5km@HR125-147") == Err(BadTarget)
# zone: 1-5
expect Metrics.parse_any_target("1x90:00@Z2") == Ok({ ..Metrics.no_target, kind: "zone", reps: 1, dur_s: 5400, zone: 2 })
expect Metrics.parse_any_target("4x8:00@Z5") == Ok({ ..Metrics.no_target, kind: "zone", reps: 4, dur_s: 480, zone: 5 })
expect Metrics.parse_any_target("1x90:00@Z0") == Err(BadTarget)
expect Metrics.parse_any_target("1x90:00@Z6") == Err(BadTarget)
expect Metrics.parse_any_target("1x90:00@Zone2") == Err(BadTarget)
# pace: timed or distance reps, four units, 0:10-60:00 per unit
expect Metrics.parse_any_target("5x4:00@4:10/km") == Ok({ ..Metrics.no_target, kind: "pace", reps: 5, dur_s: 240, pace_s: 250.0, pace_unit: "/km" })
expect Metrics.parse_any_target("3x1mi@6:45/mi") == Err(BadTarget)
expect Metrics.parse_any_target("3x10:00@6:45/mi") == Ok({ ..Metrics.no_target, kind: "pace", reps: 3, dur_s: 600, pace_s: 405.0, pace_unit: "/mi" })
expect Metrics.parse_any_target("10x100m@1:40/100m") == Ok({ ..Metrics.no_target, kind: "pace", reps: 10, dist_m: 100.0, pace_s: 100.0, pace_unit: "/100m" })
expect Metrics.parse_any_target("6x500m@1:55/500m") == Ok({ ..Metrics.no_target, kind: "pace", reps: 6, dist_m: 500.0, pace_s: 115.0, pace_unit: "/500m" })
expect Metrics.parse_any_target("4x1km@3:50/km") == Ok({ ..Metrics.no_target, kind: "pace", reps: 4, dist_m: 1000.0, pace_s: 230.0, pace_unit: "/km" })
expect Metrics.parse_any_target("5x4:00@4:10/furlong") == Err(BadTarget)
expect Metrics.parse_any_target("5x4:00@4:1/km") == Err(BadTarget)
expect Metrics.parse_any_target("5x4:00@0:05/km") == Err(BadTarget)
expect Metrics.parse_any_target("10x10m@1:40/100m") == Err(BadTarget)
expect Metrics.parse_any_target("5x4:00@4:10") == Err(BadTarget)
# reps, rep duration and shape refusals shared by every non-power kind
expect Metrics.parse_any_target("0x60:00@Z2") == Err(BadTarget)
expect Metrics.parse_any_target("100x60:00@Z2") == Err(BadTarget)
expect Metrics.parse_any_target("1x0:20@Z2") == Err(BadTarget)
expect Metrics.parse_any_target("1x24:00:00@Z2") == Err(BadTarget)
expect Metrics.parse_any_target("1x1:60:00@Z2") == Err(BadTarget)
expect Metrics.parse_any_target("easy") == Err(BadTarget)
expect Metrics.parse_any_target("") == Err(BadTarget)
# the canonical literal round-trips, and folds two spellings of one rep into one
expect List.all(["3x12:00@230W", "1x60:00@230W", "1x1:00:00@HR125-147", "1x2:30:00@Z2", "5x4:00@4:10/km", "10x100m@1:40/100m", "6x500m@1:55/500m", "4x1km@3:50/km"], |l| (Metrics.parse_any_target(l)).map_ok(Metrics.target_literal) == Ok(l))
expect (Metrics.parse_any_target("4x1000m@3:50/km")).map_ok(Metrics.target_literal) == Ok("4x1km@3:50/km")
expect (Metrics.parse_any_target("1x60:00@HR125-147")).map_ok(Metrics.target_literal) == Ok("1x1:00:00@HR125-147")
expect Metrics.target_literal(Metrics.no_target) == ""
# a stored row: the literal wins, and a row with no literal rebuilds its power target from the columns
expect Metrics.stored_target("1x90:00@Z2", 1, 5400, 0.0).kind == "zone"
expect Metrics.stored_target("", 3, 720, 230.0) == Metrics.power_target({ reps: 3, dur_s: 720, watts: 230.0 })
expect Metrics.stored_target("", 0, 0, 0.0) == Metrics.no_target
# hr_band_seconds: capped-gap time under, inside and over the band; junk HR skipped
expect Metrics.hr_band_seconds([{ t: 0, v: 120.0 }, { t: 10, v: 120.0 }, { t: 20, v: 130.0 }, { t: 30, v: 150.0 }, { t: 40, v: 250.0 }, { t: 100, v: 140.0 }], 125, 147) == { under_s: 10, in_s: 40, over_s: 10 }
expect Metrics.hr_band_seconds([], 125, 147) == { under_s: 0, in_s: 0, over_s: 0 }
# floor and cap are inside the band
expect Metrics.hr_band_seconds([{ t: 0, v: 147.0 }, { t: 10, v: 147.0 }, { t: 20, v: 125.0 }, { t: 30, v: 124.0 }, { t: 40, v: 148.0 }], 125, 147) == { under_s: 10, in_s: 20, over_s: 10 }
# pace per unit from m/s: 4.0 m/s is 4:10/km, 1:40/100m is 1.0 m/s
expect (Metrics.pace_s_per_unit(4.0, "/km") - 250.0).abs() < 0.001
expect (Metrics.pace_s_per_unit(1.0, "/100m") - 100.0).abs() < 0.001
expect (Metrics.pace_s_per_unit(4.0, "/mi") - 402.336).abs() < 0.001
expect Metrics.pace_s_per_unit(0.0, "/km") == 0.0 and Metrics.pace_s_per_unit(4.0, "/furlong") == 0.0
# distance_at interpolates between samples and clamps outside them
expect (Metrics.distance_at([{ t: 0, v: 0.0 }, { t: 10, v: 40.0 }, { t: 20, v: 100.0 }], 5) - 20.0).abs() < 0.001
expect (Metrics.distance_at([{ t: 0, v: 0.0 }, { t: 10, v: 40.0 }], 10) - 40.0).abs() < 0.001
expect (Metrics.distance_at([{ t: 5, v: 7.0 }, { t: 10, v: 40.0 }], 0) - 7.0).abs() < 0.001
expect (Metrics.distance_at([{ t: 5, v: 7.0 }, { t: 10, v: 40.0 }], 99) - 40.0).abs() < 0.001
expect Metrics.distance_at([], 5) == 0.0
# windows_speed: distance inside the windows over their summed seconds — two
# 1000 m reps in 280 s each is 3.571 m/s, whatever happened between them
expect (Metrics.windows_speed([{ t: 0, v: 0.0 }, { t: 280, v: 1000.0 }, { t: 600, v: 1500.0 }, { t: 880, v: 2500.0 }], [{ start_s: 0, dur_s: 280 }, { start_s: 600, dur_s: 280 }]) - 2000.0 / 560.0).abs() < 0.001
expect Metrics.windows_speed([], [{ start_s: 0, dur_s: 280 }]) == 0.0
expect Metrics.windows_speed([{ t: 0, v: 0.0 }, { t: 280, v: 1000.0 }], []) == 0.0

# one hour of work AT ftp is 100 by construction, the anchor the TSS scale is built on
expect (Metrics.tss_from_target({ reps: 1, dur_s: 3600, watts: 200.0, ftp: 200.0 }) - 100.0).abs() < 0.001
# 3×12min @ 230 against FTP 230: intensity 1.0, 0.6h → 60
expect (Metrics.tss_from_target({ reps: 3, dur_s: 720, watts: 230.0, ftp: 230.0 }) - 60.0).abs() < 0.001
# intensity scales QUADRATICALLY: same duration at 110% is 1.21×
expect (Metrics.tss_from_target({ reps: 1, dur_s: 3600, watts: 220.0, ftp: 200.0 }) - 121.0).abs() < 0.001
# no FTP = no arithmetic, 0.0 behind the caller's flag — never a guess
expect (Metrics.tss_from_target({ reps: 3, dur_s: 720, watts: 230.0, ftp: 0.0 })).abs() < 0.001

# ten empty days IS the closed form: ctl_10 = ctl_0·(1-α)^10 — the same identity the
# e2e pins against sqlite arithmetic, held here against the pure walk
expect {
	r = Metrics.project_walk({ ctl: 40.0, atl: 50.0 }, 0, 10, [])
	f = (1.0 - 0.0235283133)
	expected = 40.0 * f * f * f * f * f * f * f * f * f * f
	(r.ctl - expected).abs() < 0.0001
}
# a horizon at or before the baseline states the baseline
expect Metrics.project_walk({ ctl: 40.0, atl: 50.0 }, 100, 100, []) == { ctl: 40.0, atl: 50.0, tsb: -10.0 }
# one loaded day moves the walk exactly one load_step from the decayed state
expect {
	r = Metrics.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 1, [{ d: 1, tss: 100.0 }])
	s = Metrics.load_step({ ctl_prev: 40.0, atl_prev: 40.0, tss: 100.0 })
	(r.ctl - s.ctl).abs() < 0.0001 and (r.atl - s.atl).abs() < 0.0001
}
# loads OUTSIDE the walk contribute nothing
expect {
	r = Metrics.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 5, [{ d: 9, tss: 500.0 }, { d: 0, tss: 500.0 }])
	d = Metrics.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 5, [])
	(r.ctl - d.ctl).abs() < 0.0001
}

# the projected series, over a plan dated from a baseline day: a power
# session, a session with no target, a heart-rate band with no zones to
# price it, a session rating and another power session four days later
proj_base : I64
proj_base = (Metrics.date_str_to_days("2026-11-25")).ok_or(0)

proj_inputs : Metrics.ProjectionInputs
proj_inputs = { ftp: 230.0, zones: NoZones, pace_thresholds: [] }

proj_session : I64, Str -> Metrics.PlanSession
proj_session = |k, lit| { date: Metrics.days_to_date_str(proj_base + k), d: proj_base + k, target: (Metrics.parse_any_target(lit)).ok_or(Metrics.no_target), kind: "", detail: "" }

proj_plan : List(Metrics.PlanSession)
proj_plan = [proj_session(1, "3x12:00@230W"), proj_session(2, ""), proj_session(3, "1x1:00:00@HR125-147"), proj_session(3, "1x45:00@RPE6"), proj_session(7, "4x8:00@250W")]

proj_close : { ctl : F64, atl : F64, tsb : F64 }, { ctl : F64, atl : F64, tsb : F64 } -> Bool
proj_close = |a, b| (a.ctl - b.ctl).abs() < 0.000001 and (a.atl - b.atl).abs() < 0.000001 and (a.tsb - b.tsb).abs() < 0.000001

# an athlete's history: three endurance sessions at 50, 60 and 70 an hour
# for an hour each, three runs at 80 an hour for half an hour each, and one
# session of a type seen only once
proj_history : List(Metrics.HistorySession)
proj_history = [
	{ kind: "endurance", family: "Ride", load: 50.0, moving_s: 3600 },
	{ kind: "Endurance", family: "Ride", load: 70.0, moving_s: 3600 },
	{ kind: "endurance", family: "Ride", load: 60.0, moving_s: 3600 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "vo2max", family: "Ride", load: 100.0, moving_s: 3600 },
]

proj_fill : Metrics.Fill
proj_fill = FromHistory({ sessions: proj_history, habit: Habit(45.0), average: Median })

proj_day0 : Metrics.ProjectedDay
proj_day0 = { date: "", load: -1.0, load_known: Bool.False, load_source: "", ctl: 0.0, atl: 0.0, tsb: 0.0 }

# every day of the series is what the projection to that day returns, the
# state, the load and its source alike, the series runs from the day after
# the baseline to the horizon, and a filled plan agrees with itself the same
# way a plan taken as written does
expect {
	base = { ctl: 42.0, atl: 51.0 }
	agrees = |fill| {
		full = Metrics.project_plan(base, proj_base, proj_base + 10, proj_plan, proj_inputs, fill)
		List.len(full.series) == 10
			and List.all(
				full.series,
				|day| {
					d = (Metrics.date_str_to_days(day.date)).ok_or(0)
					at = Metrics.project_plan(base, proj_base, d, proj_plan, proj_inputs, fill)
					last = (List.last(at.series)) ?? proj_day0
					proj_close({ ctl: day.ctl, atl: day.atl, tsb: day.tsb }, { ctl: at.ctl, atl: at.atl, tsb: at.tsb }) and last.date == day.date and (last.load - day.load).abs() < 0.000001 and last.load_source == day.load_source
				},
			)
			and (List.first(full.series) ?? proj_day0).date == "2026-11-26"
			and (List.last(full.series) ?? proj_day0).date == "2026-12-05"
	}
	agrees(AsWritten) and agrees(proj_fill)
}

# a plan taken as written: a session no target prices adds nothing and is
# flagged, a day it names nothing on is a rest day of that plan, the day
# that holds a priced session rating beside an unpriced heart-rate band
# carries the rating's load under its source with the gap flagged, and
# the coverage counts are the target's own
expect {
	base = { ctl: 42.0, atl: 51.0 }
	p = Metrics.project_plan(base, proj_base, proj_base + 8, proj_plan, proj_inputs, AsWritten)
	mixed = (List.get(p.series, 2)) ?? proj_day0
	List.map(p.series, |x| x.load_source) == ["target", "none", "target", "rest", "rest", "rest", "target", "rest"]
		and List.map(p.series, |x| x.load_known) == [Bool.True, Bool.False, Bool.False, Bool.True, Bool.True, Bool.True, Bool.True, Bool.True]
		and (mixed.load - 45.0).abs() < 0.000001
		and ((List.get(p.series, 1)) ?? proj_day0).load.abs() < 0.000001
		and List.map(p.unprojected, |u| u.reason) == ["no_target", "no_hr_zones"]
		and p.considered == 5
		and p.projected == 3
		and p.sources == { target: 3, estimate: 0, habit: 0, rest: 4, none: 1 }
}

# the same plan filled from history: the untargeted session is estimated
# from every session (it names no type or sport), the heart-rate band no
# zones price is estimated at its own hour, the day it shares with a
# session rating takes the less certain source and both loads, and the
# unplanned days carry the recent daily mean
expect {
	base = { ctl: 42.0, atl: 51.0 }
	p = Metrics.project_plan(base, proj_base, proj_base + 8, proj_plan, proj_inputs, proj_fill)
	loads = List.map(p.series, |x| x.load)
	all_rate = 80.0
	expected = [{ i: 1, l: all_rate }, { i: 2, l: all_rate + 45.0 }, { i: 3, l: 45.0 }, { i: 4, l: 45.0 }, { i: 5, l: 45.0 }, { i: 7, l: 45.0 }]
	at = |i| (List.get(loads, i)) ?? 0.0
	List.map(p.series, |x| x.load_source) == ["target", "estimate", "estimate", "habit", "habit", "habit", "target", "habit"]
		and List.all(List.map(p.series, |x| x.load_known), |k| k)
		and List.all(expected, |e| (at(e.i) - e.l).abs() < 0.000001)
		and at(0) > 0.0 and at(6) > 0.0
		and p.projected == 3
		and List.map(p.unprojected, |u| u.reason) == ["no_target", "no_hr_zones"]
		and p.sources == { target: 2, estimate: 2, habit: 4, rest: 0, none: 0 }
}

# the estimate's groups, in order: the planned type (case folded) when it
# holds three sessions, else the first sport a word of the type or detail
# names, else every session; the duration is the session's own when known,
# else the group's median; no group of three is no estimate at all
proj_est : [Estimated(F64), NoHistory], F64 -> Bool
proj_est = |r, v|
	match r {
		Estimated(x) => (x - v).abs() < 0.000001
		NoHistory => Bool.False
	}

proj_no_est : [Estimated(F64), NoHistory] -> Bool
proj_no_est = |r|
	match r {
		Estimated(_) => Bool.False
		NoHistory => Bool.True
	}

expect proj_est(Metrics.estimate_load(proj_history, "Endurance", "", 0, Median), 60.0)
expect proj_est(Metrics.estimate_load(proj_history, "endurance", "", 5400, Median), 90.0)
expect proj_est(Metrics.estimate_load(proj_history, "tempo", "easy run, 30 min", 0, Median), 40.0)
expect proj_est(Metrics.estimate_load(proj_history, "tempo", "easy RUN", 3600, Median), 80.0)
expect proj_est(Metrics.estimate_load(proj_history, "vo2max", "intervals", 0, Median), 80.0)
expect proj_est(Metrics.estimate_load(proj_history, "", "", 0, Median), 80.0)
expect proj_no_est(Metrics.estimate_load([], "endurance", "ride", 3600, Median))
expect proj_no_est(Metrics.estimate_load(List.take_first(proj_history, 2), "endurance", "ride", 3600, Median))
expect (Metrics.median_of([3.0, 1.0, 2.0]) - 2.0).abs() < 0.000001 and (Metrics.median_of([4.0, 1.0, 3.0, 2.0]) - 2.5).abs() < 0.000001 and Metrics.median_of([]).abs() < 0.000001
expect Metrics.session_words("Run: easy 40' (Z2)") == ["Run", "easy", "Z"]

# a target's work time: reps times rep time, or for a distance rep the time
# its pace takes over the distance, so an unpriced 4x1km at 4:30/km is
# estimated over its own 1080 s of work, not the group's median session
expect Metrics.target_work_s((Metrics.parse_any_target("4x1km@4:30/km")).ok_or(Metrics.no_target)) == 1080
expect Metrics.target_work_s((Metrics.parse_any_target("3x12:00@230W")).ok_or(Metrics.no_target)) == 2160
expect Metrics.target_work_s(Metrics.no_target) == 0
expect {
	base = { ctl: 42.0, atl: 51.0 }
	reps = { ..proj_session(1, "4x1km@4:30/km"), kind: "endurance" }
	p = Metrics.project_plan(base, proj_base, proj_base + 1, [reps], proj_inputs, proj_fill)
	day = (List.first(p.series)) ?? proj_day0
	day.load_source == "estimate" and (day.load - 60.0 * 1080.0 / 3600.0).abs() < 0.000001
}

# a rest session adds zero whether the plan is filled or not, and a plan
# with no history to fill from adds nothing on the days it would estimate
# or fill, and flags each of them
expect {
	base = { ctl: 42.0, atl: 51.0 }
	rest = { ..proj_session(1, ""), kind: "Rest" }
	easy = { ..proj_session(2, ""), kind: "endurance", detail: "ride" }
	p = Metrics.project_plan(base, proj_base, proj_base + 3, [rest, easy], proj_inputs, proj_fill)
	bare = Metrics.project_plan(base, proj_base, proj_base + 3, [rest, easy], proj_inputs, FromHistory({ sessions: [], habit: NoHabit, average: Median }))
	List.map(p.series, |x| x.load_source) == ["rest", "estimate", "habit"]
		and List.all(List.map2(List.map(p.series, |x| x.load), [0.0, 60.0, 45.0], |a, b| (a - b).abs() < 0.000001), |ok| ok)
		and List.map(bare.series, |x| x.load_source) == ["rest", "none", "none"]
		and List.map(bare.series, |x| x.load_known) == [Bool.True, Bool.False, Bool.False]
		and proj_close({ ctl: bare.ctl, atl: bare.atl, tsb: bare.tsb }, Metrics.project_walk(base, proj_base, proj_base + 3, []))
		and bare.sources == { target: 0, estimate: 0, habit: 0, rest: 1, none: 2 }
}

# an empty plan filled from history holds the recent daily mean every day,
# so fitness closes on it by the step's closed form; taken as written it
# is pure decay; a horizon at or before the baseline has no series and
# states the baseline
expect {
	base = { ctl: 42.0, atl: 51.0 }
	h = Metrics.project_plan(base, proj_base, proj_base + 10, [], proj_inputs, proj_fill)
	r = 1.0 - Metrics.ctl_alpha
	r10 = r * r * r * r * r * r * r * r * r * r
	decay = Metrics.project_plan(base, proj_base, proj_base + 10, [], proj_inputs, AsWritten)
	past = Metrics.project_plan(base, proj_base, proj_base, proj_plan, proj_inputs, proj_fill)
	(h.ctl - (45.0 + (42.0 - 45.0) * r10)).abs() < 0.000001
		and h.sources == { target: 0, estimate: 0, habit: 10, rest: 0, none: 0 }
		and proj_close({ ctl: decay.ctl, atl: decay.atl, tsb: decay.tsb }, Metrics.project_walk(base, proj_base, proj_base + 10, []))
		and List.is_empty(past.series)
		and proj_close({ ctl: past.ctl, atl: past.atl, tsb: past.tsb }, { ctl: 42.0, atl: 51.0, tsb: -9.0 })
}

expect {
	d = (Metrics.date_str_to_days("2099-01-05")).ok_or(0)
	Metrics.parse_plan_literal("2099-01-05=3x12:00@230W") == Ok([{ date: "2099-01-05", days: d, target: Metrics.power_target({ reps: 3, dur_s: 720, watts: 230.0 }) }]) and d > 0
}
expect {
	r = Metrics.parse_plan_literal("2099-01-05=3x12:00@230W,2099-01-07=4x8:00@250W")
	match r {
		Ok(l) => List.len(l) == 2
		Err(_) => False
	}
}
expect Metrics.parse_plan_literal("not-a-date=3x12:00@230W") == Err(PairDate("not-a-date"))
expect Metrics.parse_plan_literal("2099-01-05=junk") == Err(PairTarget("junk"))
expect Metrics.parse_plan_literal("nodelimiter") == Err(PairDate("nodelimiter"))
# an RPE target: a session rating 1-10 over a timed rep, any sport
expect Metrics.parse_any_target("1x45:00@RPE6") == Ok({ ..Metrics.no_target, kind: "rpe", reps: 1, dur_s: 2700, rpe: 6 })
expect Metrics.parse_any_target("1x1:15:00@RPE10") == Ok({ ..Metrics.no_target, kind: "rpe", reps: 1, dur_s: 4500, rpe: 10 })
expect Metrics.parse_any_target("1x45:00@RPE0") == Err(BadTarget)
expect Metrics.parse_any_target("1x45:00@RPE11") == Err(BadTarget)
expect Metrics.parse_any_target("1x45:00@RPE6.5") == Err(BadTarget)
expect Metrics.parse_any_target("1x400m@RPE6") == Err(BadTarget)
expect Metrics.target_literal({ ..Metrics.no_target, kind: "rpe", reps: 1, dur_s: 2700, rpe: 6 }) == "1x45:00@RPE6"
expect Metrics.parse_any_target(Metrics.target_literal({ ..Metrics.no_target, kind: "rpe", reps: 2, dur_s: 3900, rpe: 7 })) == Ok({ ..Metrics.no_target, kind: "rpe", reps: 2, dur_s: 3900, rpe: 7 })

# projected load: each kind priced on its own rung, and an unpriceable one names why
expect {
	inp = { ftp: 230.0, zones: Zones({ z1_max: 120.0, z2_max: 145.0, z3_max: 160.0, z4_max: 175.0 }), pace_thresholds: [{ family: "Run", speed: 4.0 }, { family: "Swim", speed: 1.0 }] }
	load_of = |lit, i|
		match Metrics.parse_any_target(lit) {
			Ok(t) =>
				match Metrics.projected_load(t, i) {
					Load(x) => x
					Unprojected(_) => -1.0
				}
			Err(_) => -2.0
		}
	reason_of = |t, i|
		match Metrics.projected_load(t, i) {
			Load(_) => ""
			Unprojected(r) => r
		}
	near = |a, b| (a - b).abs() < 0.001
	tgt = |lit| (Metrics.parse_any_target(lit)).ok_or(Metrics.no_target)
	near(load_of("3x12:00@230W", inp), 60.0)
		and near(load_of("1x1:00:00@Z2", inp), 55.0)
		# the band's midpoint (136) sits in zone 2 under these bounds; 180 in zone 5
		and near(load_of("1x1:00:00@HR125-147", inp), 55.0)
		and near(load_of("1x30:00@HR170-190", inp), 50.0)
		and near(load_of("1x45:00@RPE6", inp), 45.0)
		# 4:10/km is 4.0 m/s, the run threshold: intensity 1 for an hour
		and near(load_of("1x1:00:00@4:10/km", inp), 100.0)
		# a distance rep's time comes from the target pace: 10 x 100 m at 1.0 m/s is 1000 s
		and near(load_of("10x100m@1:40/100m", inp), 1000.0 / 36.0)
		# swim takes its own exponent: 1:15/100m against 1.0 m/s is intensity 4/3, cubed
		and near(load_of("1x1:00:00@1:15/100m", inp), (4.0.F64 / 3.0).pow(3.0) * 100.0)
		# a /km target reads any family the unit names: a walker's threshold prices it
		and near(load_of("1x1:00:00@10:00/km", { ..inp, pace_thresholds: [{ family: "Walk", speed: 1000.0 / 600.0 }] }), 100.0)
		# a pace too slow to be a run at that threshold falls to walk: a hike pace
		# (12:00/km, 1.39 m/s) is 0.37 of run's 3.8 m/s, so walk (1.45 m/s) prices it
		and near(load_of("1x2:00:00@12:00/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.8 }, { family: "Walk", speed: 1.45 }] }), (1000.0.F64 / 720.0 / 1.45).pow(2.0) * 200.0)
		# and a run pace to run, whichever family is listed first
		and near(load_of("1x1:00:00@4:10/km", { ..inp, pace_thresholds: [{ family: "Walk", speed: 1.45 }, { family: "Run", speed: 4.0 }] }), 100.0)
		# an easy run pace prices against run even when walk's threshold is nearer:
		# 7:00/km is 2.38 m/s, 0.64 of run's 3.70, so about 41 for the hour
		and near(load_of("1x1:00:00@7:00/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.70 }, { family: "Walk", speed: 1.60 }] }), (1000.0.F64 / 420.0 / 3.70).pow(2.0) * 100.0)
		and near(load_of("1x1:00:00@6:30/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.70 }, { family: "Walk", speed: 1.60 }] }), (1000.0.F64 / 390.0 / 3.70).pow(2.0) * 100.0)
		# an intensity beyond max_plausible_if is refused, as analyze refuses it: a
		# run pace against a walker's only threshold is not a projection
		and reason_of(tgt("1x1:00:00@4:30/km"), { ..inp, pace_thresholds: [{ family: "Run", speed: 0.0 }, { family: "Walk", speed: 1.52 }] }) == "no_threshold_pace"
		# just inside the bound still prices (4.0 / 2.68 = 1.49); just past it does not
		and near(load_of("1x1:00:00@4:10/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 2.68 }] }), (4.0.F64 / 2.68).pow(2.0) * 100.0)
		and reason_of(tgt("1x1:00:00@4:10/km"), { ..inp, pace_thresholds: [{ family: "Run", speed: 2.66 }] }) == "no_threshold_pace"
		# the zone a target names, not the bounds, sets its rate
		and near(load_of("1x1:00:00@Z4", { ..inp, zones: NoZones }), 80.0)
		and reason_of(tgt("1x1:00:00@1:55/500m"), inp) == "no_threshold_pace"
		and reason_of(tgt("1x1:00:00@HR125-147"), { ..inp, zones: NoZones }) == "no_hr_zones"
		and reason_of(tgt("3x12:00@230W"), { ..inp, ftp: 0.0 }) == "no_ftp"
		and reason_of(Metrics.no_target, inp) == "no_target"
}
# every target kind is a hypothetical session, as it is a recorded one
expect {
	r = Metrics.parse_plan_literal("2099-01-05=1x1:00:00@HR125-147,2099-01-06=5x4:00@4:10/km,2099-01-07=1x45:00@RPE6")
	match r {
		Ok(l) => List.map(l, |p| p.target.kind) == ["hr", "pace", "rpe"]
		Err(_) => False
	}
}

# the pace rung is for endurance-class sports only: a strength-like session with
# a distance (a Workout whose watch kept recording a walk) has an NGP speed and a
# per-sport threshold derived from itself, and without the gate that pair scores
# hours at threshold intensity. It falls through to the HR/RPE/RE ladder; below
# is the reported row at its real moving time and heart rate.
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Workout", ngp: Ok(1.36), threshold_speed: 1.33, dur_s: 16998.0, moving_time: 16998, avg_hr: Ok(101.6) })
	r.model == "hr_avg" and (r.tss - 141.65).abs() < 0.05
}
expect {
	r = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Run", ngp: Ok(3.0), threshold_speed: 3.0 })
	r.model == "rtss"
}

# A ride never scores on speed. Every cycling type, holding an NGP speed and a
# threshold speed that would score a run at threshold, takes the rung below
# power: an hour of Z2 heart rate scores 55 hrTSS, an average heart rate alone
# its zone's rate, estimated watts change nothing, and the same inputs on a run
# still score rTSS.
expect {
	by_zones = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Metrics.test_zeroz, z2: 3600 } })
	by_avg = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, avg_hr: Ok(150.0) })
	estimated = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, device_watts: False, avg_watts: Ok(120.0), zones: { ..Metrics.test_zeroz, z2: 3600 } })
	List.all(
		Sports.cycling_types,
		|s|
			by_zones(s).model == "hr_zones" and (by_zones(s).tss - 55.0).abs() < 0.001
				and by_avg(s).model == "hr_avg" and (by_avg(s).tss - 55.0).abs() < 0.001
				and estimated(s).model == "hr_zones",
	)
		and Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: "Run", zones: { ..Metrics.test_zeroz, z2: 3600 } }).model == "rtss"
}

# a ride with neither power nor heart rate falls to the athlete's rating, then
# to Strava's relative effort, and with neither to an unscored 0, never to speed
expect {
	rated = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, rpe: Ok(6.0), relative_effort: Ok(40.0) })
	re_only = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, relative_effort: Ok(40.0) })
	bare = |s| Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s })
	List.all(
		Sports.cycling_types,
		|s|
			rated(s).model == "session_rpe" and (rated(s).tss - 60.0).abs() < 0.001
				and re_only(s).model == "relative_effort" and (re_only(s).tss - 40.0).abs() < 0.001
				and bare(s).model == "none" and bare(s).tss.abs() < 0.001,
	)
}

# a ride's measured power still scores first; a power ride with no FTP yet (an
# athlete's first rides) or an implausible one falls past speed to heart rate
expect {
	List.all(
		Sports.cycling_types,
		|s|
			Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Metrics.test_zeroz, z2: 3600 }, weighted_watts: Ok(200.0) }).model == "weighted_watts"
				and Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Metrics.test_zeroz, z2: 3600 }, weighted_watts: Ok(200.0), ftp: 0.0 }).model == "hr_zones"
				and Metrics.tss_ladder({ ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s, zones: { ..Metrics.test_zeroz, z2: 3600 }, weighted_watts: Ok(400.0) }).model == "hr_zones",
	)
}

# A walk, a hike, a ski day and a sport type no table names never score on
# speed. Each holds an NGP speed and a threshold speed that would score a run
# at threshold and has no heart rate: with nothing else it is unscored at 0,
# with a rating it scores session-RPE, with relative effort that, and with
# heart rate its zones.
expect {
	off_speed = ["Walk", "Hike", "AlpineSki", "NordicSki", "BackcountrySki", "Hoverboarding"]
	at = |s| { ..Metrics.ladder_base, ngp: Ok(3.0), threshold_speed: 3.0, sport_type: s }
	List.all(
		off_speed,
		|s| {
			bare = Metrics.tss_ladder(at(s))
			rated = Metrics.tss_ladder({ ..at(s), rpe: Ok(6.0), relative_effort: Ok(40.0) })
			re_only = Metrics.tss_ladder({ ..at(s), relative_effort: Ok(40.0) })
			by_zones = Metrics.tss_ladder({ ..at(s), zones: { ..Metrics.test_zeroz, z2: 3600 } })
			bare.model == "none" and bare.tss.abs() < 0.001
				and rated.model == "session_rpe" and (rated.tss - 60.0).abs() < 0.001
				and re_only.model == "relative_effort" and (re_only.tss - 40.0).abs() < 0.001
				and by_zones.model == "hr_zones" and (by_zones.tss - 55.0).abs() < 0.001
		},
	)
}

# a run, an erg row and a swim on the same inputs still score on pace, at
# threshold an hour's 100, and ahead of their heart rate: a run and a swim
# by rTSS, an erg row by the Concept2 watts of its speed
expect {
	List.all(
		["Run", "TrailRun", "VirtualRun", "VirtualRow", "Rowing", "Swim", "OpenWaterSwim"],
		|s| {
			r = Metrics.tss_ladder({ ..Metrics.ladder_base, ftp: Metrics.concept2_watts(3.0), ngp: Ok(3.0), erg_np: Ok(Metrics.concept2_watts(3.0)), threshold_speed: 3.0, sport_type: s, zones: { ..Metrics.test_zeroz, z2: 3600 } })
			r.model == (if (Sports.erg_paced(s)) "erg_pace" else "rtss") and (r.tss - 100.0).abs() < 0.001
		},
	)
}

# Sunday is the last day of a running week, not a past one
expect Metrics.week_in_progress(20410, 20404, 20410)
expect Metrics.week_in_progress(20404, 20404, 20410) and !(Metrics.week_in_progress(20411, 20404, 20410)) and !(Metrics.week_in_progress(20403, 20404, 20410))

# ── durability ──────────────────────────────────────────────────────

# a 1 Hz stretch of constant value, starting at second t0
flat_pairs = |t0, n, v| List.map_with_index(List.repeat(v, n), |x, i| { t: t0 + (i).to_i64_wrap(), v: x })

# a ride: 3000 s at 200 W (600 kJ) then 1200 s at 250 W. Past 500 kJ the best
# 5 minutes is the 250 W finish; 1000 kJ is never reached (600 kJ + 1200 s at
# 250 W is 900 kJ)
expect {
	ride = List.concat(flat_pairs(0, 3000, 200.0), flat_pairs(3000, 1200, 250.0))
	after500 = Metrics.post_work_best(ride, 500.0, 300)
	after1000 = Metrics.post_work_best(ride, 1000.0, 300)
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
		match Metrics.post_work_best(row, 500.0, 300) {
			Ok(w) => (w - 180.0).abs() < 0.001
			Err(_) => False
		}
	)
		and Metrics.post_work_best(row, 500.0, 1200) == Err(TooShort)
}

# a pause adds no work: two 1500 s stretches at 200 W with an hour between
# them hold exactly 600 kJ, so 600 kJ is reached on the last sample and
# nothing is left after it
expect {
	paused = List.concat(flat_pairs(0, 1500, 200.0), flat_pairs(5100, 1500, 200.0))
	(
		match Metrics.after_work(paused, 600.0) {
			Ok(rest) => List.is_empty(rest)
			Err(_) => False
		}
	)
		and Metrics.after_work(paused, 600.1) == Err(NotReached)
}

# a fade: the session's whole 5-minute best is the fresh opening, and the
# best after 500 kJ is lower, so the post-threshold best never exceeds it
expect {
	fade = List.concat(flat_pairs(0, 600, 300.0), flat_pairs(600, 3000, 220.0))
	whole = Metrics.best_rolling_mean_1s(fade, 300)
	after = Metrics.post_work_best(fade, 500.0, 300)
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
		match Metrics.post_moving_best(run, 1800, 300) {
			Ok(s) => (s - 3.5).abs() < 0.001
			Err(_) => False
		}
	)
		and Metrics.post_moving_best(run, 3600, 300) == Err(NotReached)
}

# a swim with a one-second stall hole after every 100 m length: moving time,
# not wall time, is what counts, so the holes neither delay the threshold nor
# break the 5-minute window after it
expect {
	lengths = Iter.fold((0.U64..<24).iter(), [], |acc, k| List.concat(acc, flat_pairs((k).to_i64_wrap() * 101, 100, if (k >= 18) 1.4 else 1.2)))
	(
		match Metrics.post_moving_best(lengths, 1800, 300) {
			Ok(s) => (s - 1.4).abs() < 0.001
			Err(_) => False
		}
	)
		and Metrics.post_moving_best(lengths, 1800, 1200) == Err(TooShort)
}

# a durability row is a ratio only when some session reached the threshold
expect {
	known = Metrics.durability_row(250.0, 225.0, 3)
	unknown = Metrics.durability_row(250.0, 0.0, 0)
	known.known and (known.ratio - 0.9).abs() < 0.001 and (known.after - 225.0).abs() < 0.001
		and !unknown.known and unknown.ratio.abs() < 0.001 and unknown.after.abs() < 0.001
}

# ── fitness per sport family ────────────────────────────────────────

# Rides from day 0, runs from day 7, one swim on day 1 only, and a strength
# family with no scored load. Over the window days 5..12 the swim (no load in
# the window) and the strength family (none at all) are absent; the run is
# absent before its first load and present after it; and on every day the
# families' CTL and ATL sum to the combined recurrence over the same loads.
expect {
	loads = [
		{ day: 0, family: "Ride", tss: 100.0 },
		{ day: 1, family: "Swim", tss: 40.0 },
		{ day: 3, family: "Ride", tss: 60.0 },
		{ day: 6, family: "WeightTraining", tss: 0.0 },
		{ day: 7, family: "Run", tss: 50.0 },
		{ day: 10, family: "Ride", tss: 80.0 },
		{ day: 10, family: "Run", tss: 30.0 },
	]
	days = Metrics.family_fitness(loads, 5, 12)
	combined = Iter.fold(
		(0.U64..<13).iter(),
		[],
		|acc, i| {
			d = (i).to_i64_wrap()
			tss = List.fold(loads, 0.0, |t, l| if (l.day == d) t + l.tss else t)
			prev = List.last(acc).ok_or({ ctl: 0.0, atl: 0.0, tsb: 0.0 })
			List.append(acc, Metrics.load_step({ ctl_prev: prev.ctl, atl_prev: prev.atl, tss }))
		},
	)
	sums_match = List.all(
		days,
		|d|
			if d.day < 7 {
				Bool.True
			} else {
				c = List.get(combined, (d.day).to_u64_wrap()).ok_or({ ctl: -1.0, atl: -1.0, tsb: 0.0 })
				fam_ctl = List.fold(d.families, 0.0, |t, f| t + f.ctl)
				fam_atl = List.fold(d.families, 0.0, |t, f| t + f.atl)
				# the swim decays outside the window but still sits in the combined series
				swim = List.get(Metrics.family_fitness(loads, 0, 12), (d.day).to_u64_wrap()).ok_or({ day: 0, families: [] })
				swim_ctl = List.fold(List.keep_if(swim.families, |f| f.family == "Swim"), 0.0, |t, f| t + f.ctl)
				swim_atl = List.fold(List.keep_if(swim.families, |f| f.family == "Swim"), 0.0, |t, f| t + f.atl)
				(fam_ctl + swim_ctl - c.ctl).abs() < 0.0001 and (fam_atl + swim_atl - c.atl).abs() < 0.0001
			},
	)
	names = |d| List.map(d.families, |f| f.family)
	first = List.first(days).ok_or({ day: 0, families: [] })
	day10 = List.get(days, 5).ok_or({ day: 0, families: [] })
	List.len(days) == 8
		and first.day == 5
		and names(first) == ["Ride"]
		and names(day10) == ["Ride", "Run"]
		and List.all(day10.families, |f| if (f.family == "Run") (f.tss - 30.0).abs() < 0.001 else (f.tss - 80.0).abs() < 0.001)
		and sums_match
}

# a window holding no load at all reports no family on any day, not zeros
expect {
	days = Metrics.family_fitness([{ day: 0, family: "Ride", tss: 100.0 }], 30, 31)
	List.len(days) == 2 and List.all(days, |d| List.is_empty(d.families))
}

# The standing on a span's last day is that day's family fitness, fittest
# first, each family beside the last day it carried load: over days 5..12 a
# ride base of 240 sits above a run of 80 begun on day 7, the swim last
# trained on day 1 and the strength family with no scored load are absent,
# and the two fitnesses are the ones family_fitness walks for day 12.
expect {
	loads = [
		{ day: 0, family: "Ride", tss: 100.0 },
		{ day: 1, family: "Swim", tss: 40.0 },
		{ day: 3, family: "Ride", tss: 60.0 },
		{ day: 6, family: "WeightTraining", tss: 0.0 },
		{ day: 7, family: "Run", tss: 50.0 },
		{ day: 9, family: "Ride", tss: 80.0 },
		{ day: 10, family: "Run", tss: 30.0 },
	]
	s = Metrics.family_standing(loads, 5, 12)
	day12 = (List.last(Metrics.family_fitness(loads, 5, 12)).ok_or({ day: 0, families: [] })).families
	walked = |fam| List.fold(day12, -1.0, |v, f| if (f.family == fam) f.ctl else v)
	List.map(s, |r| r.family) == ["Ride", "Run"]
		and List.map(s, |r| r.last_day) == [9, 10]
		and List.all(s, |r| (r.ctl - walked(r.family)).abs() < 0.000001)
		and List.all(s, |r| r.ctl > 0.0)
}

# the order is fitness, not the order the families arrive in, and families
# of equal fitness keep their arrival order
expect {
	s = Metrics.family_standing([{ day: 0, family: "Ride", tss: 20.0 }, { day: 0, family: "Run", tss: 90.0 }, { day: 1, family: "Rowing", tss: 20.0 }, { day: 1, family: "Swim", tss: 20.0 }], 0, 3)
	List.map(s, |r| r.family) == ["Run", "Rowing", "Swim", "Ride"]
		and List.map(Metrics.family_standing([{ day: 0, family: "Swim", tss: 20.0 }, { day: 0, family: "Rowing", tss: 20.0 }], 0, 3), |r| r.family) == ["Swim", "Rowing"]
		and List.is_empty(Metrics.family_standing([{ day: 0, family: "Ride", tss: 100.0 }], 30, 31))
}

# analyze's fixed point: a pass that scores nothing settles, whatever came before
expect Metrics.converge_step({ pass: 0, total: 5000, cap: 100 }) == Settled
expect Metrics.converge_step({ pass: 64, total: 64, cap: 100 }) == Again
# work still appearing at the cap is the loop the guard exists for
expect Metrics.converge_step({ pass: 64, total: 128, cap: 100 }) == Runaway
expect Metrics.converge_step({ pass: 1, total: 100, cap: 100 }) == Runaway
expect Metrics.rescore_cap(0) == 64 and Metrics.rescore_cap(1000) == 8064

# the SQL IN-lists the coverage and doctor queries splice, as text
expect Metrics.sql_names(Metrics.high_load_models) == "'power_stream','weighted_watts','avg_watts','rtss','erg_pace'"
expect Metrics.sql_names(Metrics.medium_load_models) == "'hr_zones','hr_avg','session_rpe'"
expect Metrics.sql_names(Metrics.low_load_models) == "'relative_effort','imputed','calibrated_hr','erg_unverified'"

# the fill's load is low confidence and only TSS-commensurate, and it is not a
# rung that read the session: every other rung is, so a median reads them all
expect {
	imp = Metrics.imputed_load_model
	!(List.contains(Metrics.recorded_load_models, imp))
		and !(List.contains(Metrics.high_load_models, imp))
		and !(List.contains(Metrics.medium_load_models, imp))
		and !(List.contains(Metrics.tss_load_models, imp))
		and List.all(List.concat(Metrics.high_load_models, Metrics.medium_load_models), |m| List.contains(Metrics.recorded_load_models, m))
		and List.contains(Metrics.recorded_load_models, "relative_effort")
}

# ── the fill ─────────────────────────────────────────────────────────────
# a scored session `ago` seconds before the open walk walk_open, an hour long,
# carrying `load` under `model`
walk_open : Metrics.FillRow
walk_open = { id: 1, sport: "Walk", at: 1000 * 86400, dated: True, moving_s: 2400, load: 0.0, model: "none", np_source: "" }

scored_before : I64, Str, I64, F64, Str -> Metrics.FillRow
scored_before = |id, sport, ago, load, model| { id, sport, at: walk_open.at - ago, dated: True, moving_s: 3600, load, model, np_source: "" }

# five measured walks an hour each, a day apart, at 10, 20, 30, 40 and 100
# an hour, so their median is not their mean
walk_loads : List((I64, F64))
walk_loads = [(1, 10.0), (2, 20.0), (3, 30.0), (4, 40.0), (5, 100.0)]

five_walks : List(Metrics.FillRow)
five_walks = List.map(walk_loads, |(d, l)| scored_before(100 + d, "Walk", d * 86400, l, "hr_zones"))

filled_as : [Filled(F64), Unfilled], F64 -> Bool
filled_as = |got, want|
	match got {
		Filled(t) => (t - want).abs() < 0.0001
		Unfilled => False
	}

# the median per hour of the measured walks times the walk's own 40 minutes:
# the middle one of an odd count, and the mean of the middle two of an even
# count, whatever order the sessions arrive in
expect {
	six = List.append(five_walks, scored_before(106, "Walk", 6 * 86400, 60.0, "session_rpe"))
	filled_as(Metrics.fill_load(five_walks, walk_open), 20.0)
		and filled_as(Metrics.fill_load(List.fold(five_walks, [], |acc, r| List.prepend(acc, r)), walk_open), 20.0)
		and filled_as(Metrics.fill_load(six, walk_open), 35.0 * 2400.0 / 3600.0)
}

# five measured sessions of the sport are the floor: four leave it unscored
expect Metrics.fill_load(List.drop_last(five_walks, 1), walk_open) == Unfilled

# the window is the 90 days before the session, to the second: a session
# exactly 90 days earlier counts, one a second older does not, and neither
# does one that starts with it or after it
expect {
	four = List.drop_last(five_walks, 1)
	edge = |ago| Metrics.fill_load(List.append(four, scored_before(109, "Walk", ago, 50.0, "hr_avg")), walk_open)
	filled_as(edge(90 * 86400), 20.0)
		and edge(90 * 86400 + 1) == Unfilled
		and edge(0) == Unfilled
		and edge(-3600) == Unfilled
}

# an imputed or unscored session never feeds a median, and neither does a
# session with no moving time or an undated one
expect {
	four = List.drop_last(five_walks, 1)
	plus = |r| Metrics.fill_load(List.append(four, r), walk_open)
	plus(scored_before(110, "Walk", 86400, 50.0, "imputed")) == Unfilled
		and plus(scored_before(111, "Walk", 86400, 0.0, "none")) == Unfilled
		and plus({ ..scored_before(112, "Walk", 86400, 50.0, "hr_zones"), moving_s: 0 }) == Unfilled
		and plus({ ..scored_before(113, "Walk", 86400, 50.0, "hr_zones"), dated: False }) == Unfilled
		and filled_as(plus(scored_before(114, "Walk", 86400, 50.0, "relative_effort")), 20.0)
}

# a sport type no table names fills from its own sessions and never from
# another sport's; an empty sport type, an undated session and a sport that
# scores on speed never fill
expect {
	as_sport = |s| List.map(five_walks, |r| { ..r, sport: s })
	Metrics.fill_load(five_walks, { ..walk_open, sport: "Hoverboarding" }) == Unfilled
		and filled_as(Metrics.fill_load(as_sport("Hoverboarding"), { ..walk_open, sport: "Hoverboarding" }), 20.0)
		and Metrics.fill_load(as_sport(""), { ..walk_open, sport: "" }) == Unfilled
		and Metrics.fill_load(five_walks, { ..walk_open, dated: False }) == Unfilled
		and Metrics.fill_load(as_sport("Run"), { ..walk_open, sport: "Run" }) == Unfilled
		and Metrics.fill_load(five_walks, { ..walk_open, moving_s: 0 }) == Unfilled
}

# the writes: an unscored walk takes the fill; a walk the fill scored keeps
# it unwritten while its median holds and returns to an unscored 0 when the
# median loses its floor; a session that recorded anything, power with no
# FTP to score it included, is never written, so a measured session always
# replaces the fill
expect {
	open = Metrics.fill_writes(List.append(five_walks, walk_open))
	held = Metrics.fill_writes(List.append(five_walks, { ..walk_open, load: 20.0, model: "imputed" }))
	lost = Metrics.fill_writes(List.append(List.drop_last(five_walks, 1), { ..walk_open, load: 20.0, model: "imputed" }))
	rated = Metrics.fill_writes(List.append(five_walks, { ..walk_open, load: 30.0, model: "session_rpe" }))
	powered = Metrics.fill_writes(List.append(five_walks, { ..walk_open, np_source: "avg_watts" }))
	match open {
		[w] => w.id == 1 and w.model == "imputed" and (w.load - 20.0).abs() < 0.0001
		_ => False
	}
		and held == []
		and lost == [{ id: 1, load: 0.0, model: "none" }]
		and rated == []
		and powered == []
		and List.all(Metrics.recorded_load_models, |m| !(Metrics.fill_open({ ..walk_open, model: m })))
}

# the calibration's load is low confidence and only TSS-commensurate, and a
# session it scores still read something it recorded (its heart rate), so a
# median fill reads it
expect {
	cal = Metrics.calibrated_load_model
	List.contains(Metrics.low_load_models, cal)
		and List.contains(Metrics.recorded_load_models, cal)
		and !(List.contains(Metrics.high_load_models, cal))
		and !(List.contains(Metrics.medium_load_models, cal))
		and !(List.contains(Metrics.tss_load_models, cal))
}

# the ladder carries a session's heart-rate load whichever rung scored it: a
# rated lift's rating wins the load, and its heart rate still reads; without
# usable heart rate there is none
expect {
	lift = { ..Metrics.ladder_base, sport_type: "WeightTraining", ftp: 0.0, rpe: Ok(5.0) }
	rated = Metrics.tss_ladder({ ..lift, zones: { z1: 3600, z2: 0, z3: 0, z4: 0, z5: 0 } })
	avg = Metrics.tss_ladder({ ..lift, rpe: Err(Missing), avg_hr: Ok(150.0) })
	none = Metrics.tss_ladder(lift)
	rated.model == "session_rpe"
		and (rated.hr_load == Ok(30.0))
		and avg.model == "hr_avg"
		and (avg.hr_load == Ok(avg.tss))
		and none.hr_load == Err(NoHr)
}

# ── the calibration ──────────────────────────────────────────────────────
# an unrated lift scored by heart rate at 30, and a rated lift `ago` seconds
# before it, an hour long, whose rating scored `srpe` and whose heart rate
# reads `hr`
lift_open : Metrics.CalRow
lift_open = { id: 1, sport: "WeightTraining", at: 1000 * 86400, dated: True, moving_s: 3600, load: 30.0, model: "hr_zones", hr_load: 30.0, zone_s: 3600 }

rated_before : I64, Str, I64, F64, F64 -> Metrics.CalRow
rated_before = |id, sport, ago, srpe, hr| { id, sport, at: lift_open.at - ago, dated: True, moving_s: 3600, load: srpe, model: "session_rpe", hr_load: hr, zone_s: 3600 }

# five rated lifts a day apart, each with heart rate reading 30, whose
# ratings score 1.2, 1.4, 1.5, 1.6 and 3.0 times that, so the median is not
# the mean
five_rated : List(Metrics.CalRow)
five_rated = List.map([(1, 36.0), (2, 42.0), (3, 45.0), (4, 48.0), (5, 90.0)], |(d, l)| rated_before(100 + d, "WeightTraining", d * 86400, l, 30.0))

ratio_is : [Ratio(F64), Uncalibrated], F64 -> Bool
ratio_is = |got, want|
	match got {
		Ratio(k) => (k - want).abs() < 0.0001
		Uncalibrated => False
	}

# the ratio is the median of rating load over heart-rate load: the middle one
# of an odd count, the mean of the middle two of an even count, whatever
# order the sessions arrive in, and the lift scores its heart-rate load times it
expect {
	six = List.append(five_rated, rated_before(106, "WeightTraining", 6 * 86400, 51.0, 30.0))
	ratio_is(Metrics.calibration_ratio(five_rated, lift_open), 1.5)
		and ratio_is(Metrics.calibration_ratio(List.fold(five_rated, [], |acc, r| List.prepend(acc, r)), lift_open), 1.5)
		and ratio_is(Metrics.calibration_ratio(six, lift_open), 1.55)
		and (
			match Metrics.calibration_writes(List.append(five_rated, lift_open)) {
				[w] => w.id == 1 and w.model == "calibrated_hr" and (w.load - 45.0).abs() < 0.0001
				_ => False
			}
		)
}

# five rated sessions with heart rate are the floor: four leave the lift on
# its heart-rate load
expect Metrics.calibration_ratio(List.drop_last(five_rated, 1), lift_open) == Uncalibrated

# the whole numbers 1 to n
days_1_to : U64 -> List(I64)
days_1_to = |n| List.map_with_index(List.repeat(0, n), |_, i| (i + 1).to_i64_wrap())

# no window bounds the rated lifts a ratio reads: one a year after the
# unrated lift counts as one a year before does
expect {
	four = List.drop_last(five_rated, 1)
	plus = |ago| Metrics.calibration_ratio(List.append(four, rated_before(109, "WeightTraining", ago, 45.0, 30.0)), lift_open)
	ratio_is(plus(-365 * 86400), 1.5)
		and ratio_is(plus(365 * 86400), 1.5)
		and ratio_is(plus(0), 1.5)
}

# the ratio reads the 20 rated lifts nearest in date and no more: ten a
# few days off at a ratio of 1 and twelve months off at 3 give twenty that
# are ten 1s and ten 3s, median 2, in any order; a twenty-first would make
# it 3
expect {
	near = List.map(days_1_to(10), |d| rated_before(200 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	far = List.map(days_1_to(12), |d| rated_before(300 + d, "WeightTraining", -(100 + d) * 86400, 90.0, 30.0))
	rows = List.concat(far, near)
	ratio_is(Metrics.calibration_ratio(rows, lift_open), 2.0)
		and ratio_is(Metrics.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 2.0)
}

# of two rated lifts that started in the same second, the lower id is
# nearer: ten before at a ratio of 1 and nine after at 3, then two 20 days
# before for the twentieth place, id 701 at 3 and id 702 at 1; 701 takes
# it, so the median is 2, in either order
expect {
	before = List.map(days_1_to(10), |d| rated_before(400 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	after = List.map(days_1_to(9), |d| rated_before(500 + d, "WeightTraining", -d * 86400, 90.0, 30.0))
	same = [rated_before(702, "WeightTraining", 20 * 86400, 30.0, 30.0), rated_before(701, "WeightTraining", 20 * 86400, 90.0, 30.0)]
	rows = List.join([after, same, before])
	ratio_is(Metrics.calibration_ratio(rows, lift_open), 2.0)
		and ratio_is(Metrics.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 2.0)
}

# a rated lift with no moving time scored no load, so it is no evidence: it
# neither makes the fifth session nor enters the median
expect {
	four = List.drop_last(five_rated, 1)
	Metrics.calibration_ratio(List.append(four, { ..rated_before(116, "WeightTraining", 86400, 0.0, 30.0), moving_s: 0 }), lift_open) == Uncalibrated
		and ratio_is(Metrics.calibration_ratio(List.append(five_rated, { ..rated_before(117, "WeightTraining", 86400, 0.0, 30.0), moving_s: 0 }), lift_open), 1.5)
}

# of two rated lifts the same distance away, the earlier is nearer: ten
# before at a ratio of 1 and nine after at 3, then one 20 days before at 1
# and one 20 days after at 3 for the twentieth place; the earlier takes it,
# so the median is 1 rather than 2, in either order
expect {
	before = List.map(days_1_to(10), |d| rated_before(400 + d, "WeightTraining", d * 86400, 30.0, 30.0))
	after = List.map(days_1_to(9), |d| rated_before(500 + d, "WeightTraining", -d * 86400, 90.0, 30.0))
	tie = [rated_before(601, "WeightTraining", -20 * 86400, 90.0, 30.0), rated_before(602, "WeightTraining", 20 * 86400, 30.0, 30.0)]
	rows = List.join([after, tie, before])
	ratio_is(Metrics.calibration_ratio(rows, lift_open), 1.0)
		and ratio_is(Metrics.calibration_ratio(List.fold(rows, [], |acc, r| List.prepend(acc, r)), lift_open), 1.0)
}

# only a rated session with heart rate of the lift's own family feeds the
# ratio: a Workout is lifting, a rated yoga class is not, and neither is a
# rated lift without heart rate, an unrated or calibrated one, or an undated
# one; an undated lift or an empty sport type is never calibrated
expect {
	four = List.drop_last(five_rated, 1)
	plus = |r| Metrics.calibration_ratio(List.append(four, r), lift_open)
	ratio_is(plus(rated_before(110, "Workout", 86400, 45.0, 30.0)), 1.5)
		and plus(rated_before(111, "Yoga", 86400, 45.0, 30.0)) == Uncalibrated
		and plus(rated_before(112, "WeightTraining", 86400, 45.0, 0.0)) == Uncalibrated
		and plus({ ..rated_before(113, "WeightTraining", 86400, 30.0, 30.0), model: "hr_zones" }) == Uncalibrated
		and plus({ ..rated_before(114, "WeightTraining", 86400, 45.0, 30.0), model: "calibrated_hr" }) == Uncalibrated
		and plus({ ..rated_before(115, "WeightTraining", 86400, 45.0, 30.0), dated: False }) == Uncalibrated
		and Metrics.calibration_ratio(five_rated, { ..lift_open, dated: False }) == Uncalibrated
		and Metrics.calibration_ratio(five_rated, { ..lift_open, sport: "" }) == Uncalibrated
}

# the writes: a lift its heart rate scored takes the calibration; one the
# calibration scored keeps it unwritten while its ratio holds and returns to
# its heart-rate load under its heart-rate rung when the ratio loses its
# floor; a rating on the session, or no heart rate, or a sport outside the
# strength class leaves it unwritten, so a rating always replaces the
# calibration
expect {
	four = List.drop_last(five_rated, 1)
	held = Metrics.calibration_writes(List.append(five_rated, { ..lift_open, load: 45.0, model: "calibrated_hr" }))
	lost = Metrics.calibration_writes(List.append(four, { ..lift_open, load: 45.0, model: "calibrated_hr" }))
	lost_avg = Metrics.calibration_writes(List.append(four, { ..lift_open, load: 45.0, model: "calibrated_hr", zone_s: 0 }))
	under = Metrics.calibration_writes(List.append(four, lift_open))
	rated = Metrics.calibration_writes(List.append(five_rated, { ..lift_open, load: 50.0, model: "session_rpe" }))
	strapless = Metrics.calibration_writes(List.append(five_rated, { ..lift_open, load: 0.0, model: "none", hr_load: 0.0 }))
	ride = Metrics.calibration_writes(List.append(List.map(five_rated, |r| { ..r, sport: "Ride" }), { ..lift_open, sport: "Ride" }))
	held == []
		and lost == [{ id: 1, load: 30.0, model: "hr_zones" }]
		and lost_avg == [{ id: 1, load: 30.0, model: "hr_avg" }]
		and under == []
		and rated == []
		and strapless == []
		and ride == []
		and List.all(List.concat(Metrics.high_load_models, ["session_rpe", "relative_effort", "imputed", "none"]), |m| !(Metrics.calibration_open({ ..lift_open, model: m })))
}

# ── the forecast check ───────────────────────────────────────────────────
# a record walked by the load step from a steady 60 the day before
# `first`, one recorded day per load
bt_record : I64, List(F64) -> List(Metrics.RecordedDay)
bt_record = |first, loads|
	(
		List.fold_with_index(
			loads,
			{ ctl: 60.0, atl: 60.0, out: [] },
			|acc, tss, i| {
				s = Metrics.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss })
				{ ctl: s.ctl, atl: s.atl, out: List.append(acc.out, { d: first + i.to_i64_wrap(), tss, ctl: s.ctl, atl: s.atl, tsb: s.tsb }) }
			},
		)
	).out

bt_loads : U64, F64 -> List(F64)
bt_loads = |n, x| List.repeat(x, n)

bt_source : List(Metrics.RecordedDay), List(Metrics.PlanRow) -> Metrics.CheckSource
bt_source = |days, plan| { days, hist: [], plan, inp: proj_inputs, settings: Metrics.estimate_settings }

bt_row : I64, [On(I64), Unknown], I64, Str, Str -> Metrics.PlanRow
bt_row = |id, created, k, kind, lit| { id, created, session: { ..proj_session(k, lit), kind } }

# an athlete who trained at a steady 60 a day and then stopped: at the
# last day of training the forecast holds fitness at the recent mean of
# 60, and the record decays from 60 by the step's closed form, so the
# error 14 days out is 60 less 60 times the decay over those days
expect {
	first = proj_base - 59
	days = bt_record(first, List.concat(bt_loads(60, 60.0), bt_loads(28, 0.0)))
	got = Metrics.backtest(bt_source(days, []), [proj_base], 14)
	pow = |r, n| List.fold(List.repeat(r, n), 1.0, |p, x| p * x)
	rc = pow(1.0 - Metrics.ctl_alpha, 14)
	ra = pow(1.0 - Metrics.atl_alpha, 14)
	match got {
		[c] =>
			c.base == proj_base
				and (c.forecast.ctl - 60.0).abs() < 0.000001
				and (c.forecast.atl - 60.0).abs() < 0.000001
				and ((c.forecast.ctl - c.recorded.ctl) - (60.0 - 60.0 * rc)).abs() < 0.000001
				and ((c.forecast.atl - c.recorded.atl) - (60.0 - 60.0 * ra)).abs() < 0.000001
				and ((c.forecast.tsb - c.recorded.tsb) - (60.0 * ra - 60.0 * rc)).abs() < 0.000001
		_ => Bool.False
	}
}

# the plan as it stood: a rest session written before the baseline day
# for the day after it takes that day's load to zero, so with a steady
# record the forecast 7 days out lies below it by 60 times the step's
# weight, decayed over the six days of recent mean that follow; a
# session written after the baseline day changes nothing
expect {
	days = bt_record(proj_base - 59, bt_loads(90, 60.0))
	rest = [bt_row(1, On(proj_base - 3), 1, "rest", "")]
	late = [bt_row(1, On(proj_base + 1), 1, "rest", "")]
	r6 = List.fold(List.repeat(1.0 - Metrics.ctl_alpha, 6), 1.0, |p, x| p * x)
	err = |plan|
		match Metrics.backtest(bt_source(days, plan), [proj_base], 7) {
			[c] => c.forecast.ctl - c.recorded.ctl
			_ => 99.0
		}
	(err(rest) - (-60.0 * Metrics.ctl_alpha * r6)).abs() < 0.000001 and err(late).abs() < 0.000001 and err([]).abs() < 0.000001
}

# a baseline or a forecast day the record does not hold is not checked
expect {
	days = bt_record(proj_base - 59, bt_loads(70, 60.0))
	List.map(Metrics.backtest(bt_source(days, []), [proj_base - 100, proj_base, proj_base + 5], 7), |c| c.base) == [proj_base]
}

# the plan as it stood at the end of a day: sessions written by then for
# a later day, done or skipped alike, the latest of a day written twice,
# and nothing written after, dated on or before the day, or of no known
# creation day
expect {
	rows = [
		bt_row(1, On(proj_base - 3), 1, "endurance", "3x12:00@230W"),
		bt_row(2, On(proj_base + 1), 2, "endurance", ""),
		bt_row(3, On(proj_base - 10), 3, "tempo", ""),
		bt_row(4, On(proj_base - 1), 3, "threshold", ""),
		bt_row(5, Unknown, 4, "endurance", ""),
		bt_row(6, On(proj_base - 5), 0, "endurance", ""),
		bt_row(7, On(proj_base), 5, "vo2max", ""),
	]
	List.map(Metrics.plan_at(rows, proj_base), |s| { d: s.d - proj_base, kind: s.kind }) == [{ d: 1, kind: "endurance" }, { d: 3, kind: "threshold" }, { d: 5, kind: "vo2max" }]
}

# the fill at a baseline day reads the sessions of the estimate's window
# and the mean load of the recorded days in the habit's window, both
# ending on that day
expect {
	s = |load| { kind: "", family: "Ride", load, moving_s: 3600 }
	hist = [{ day: proj_base - 90, session: s(1.0) }, { day: proj_base - 89, session: s(2.0) }, { day: proj_base, session: s(3.0) }, { day: proj_base + 1, session: s(4.0) }]
	days = List.map([{ k: -28, t: 100.0 }, { k: -27, t: 10.0 }, { k: 0, t: 20.0 }, { k: 1, t: 500.0 }], |x| { d: proj_base + x.k, tss: x.t, ctl: 0.0, atl: 0.0, tsb: 0.0 })
	match Metrics.fill_at(hist, days, proj_base, { window_days: 90, average: Mean, habit_days: 28 }) {
		FromHistory(f) =>
			List.map(f.sessions, |x| x.load) == [2.0, 3.0]
				and f.average == Mean
				and (
					match f.habit {
						Habit(x) => (x - 15.0).abs() < 0.000001
						NoHabit => Bool.False
					}
				)
		AsWritten => Bool.False
	}
}

# a mean average takes the mean where a median takes the middle value
expect proj_est(Metrics.estimate_load(proj_history, "", "", 3600, Mean), (50.0 + 70.0 + 60.0 + 80.0 + 80.0 + 80.0 + 100.0) / 7.0)

expect Metrics.errors_of([1.0, -3.0, 2.0]) == { mae: 2.0, bias: 0.0, max: 3.0 } and Metrics.errors_of([]) == { mae: 0.0, bias: 0.0, max: 0.0 }

# the baselines are the last Sundays whose day ahead falls before the
# last recorded day, oldest first
expect {
	d = |s| (Metrics.date_str_to_days(s)).ok_or(0)
	Metrics.check_bases(d("2026-11-26"), 14, 3) == [d("2026-10-25"), d("2026-11-01"), d("2026-11-08")]
		and Metrics.check_bases(d("2026-11-23"), 14, 2) == [d("2026-11-01"), d("2026-11-08")]
		and List.all(Metrics.check_bases(d("2026-11-26"), 7, 8), |b| Metrics.day_of_week(b) == "Sun")
}

# a steady record long enough for every week checks every distance with
# no error; one too short for the farthest distance's weeks states it
# not known, with the weeks it could check and no errors
expect {
	long = bt_record(proj_base - 119, bt_loads(120, 60.0))
	short = bt_record(proj_base - 69, bt_loads(70, 60.0))
	ok = Metrics.forecast_check(bt_source(long, []), proj_base)
	part = Metrics.forecast_check(bt_source(short, []), proj_base)
	far = List.find_first(part.horizons, |h| h.days_out == 28)
	ok.weeks == 8
		and List.map(ok.horizons, |h| h.days_out) == [7, 14, 28]
		and List.all(ok.horizons, |h| h.known and h.weeks_checked == 8 and h.fitness_max < 0.000001 and h.form_max < 0.000001)
		and (
			match far {
				Ok(h) => !(h.known) and h.weeks_checked > 0 and h.weeks_checked < 8 and h.fitness_mae == 0.0 and h.fitness_max == 0.0
				Err(_) => Bool.False
			}
		)
}

# the history a check reads starts the longer window before its oldest
# baseline
expect {
	last = proj_base
	oldest = List.fold(Metrics.check_bases(last, 28, 8), last, |m, b| if (b < m) b else m)
	Metrics.check_history_from(last, Metrics.estimate_settings) == oldest - 89
}

# against a steady record the forecast that changes nothing has no error,
# while a rest session written early for the day after the newest
# fortnight's baseline pulls the two fortnights that cover it below the
# record; the check counts that rest day once per fortnight that projected
# it and names the newest baseline
expect {
	long = bt_record(proj_base - 119, bt_loads(120, 60.0))
	bases = Metrics.check_bases(proj_base, 14, 8)
	newest = (List.last(bases)) ?? 0
	rest = [bt_row(1, On(proj_base - 100), newest + 1 - proj_base, "rest", "")]
	fc = Metrics.forecast_check(bt_source(long, rest), proj_base)
	match List.find_first(fc.horizons, |h| h.days_out == 14) {
		Ok(h) =>
			fc.ran
				and h.known
				and h.fitness_unchanged_mae.abs() < 0.000001
				and h.form_unchanged_mae.abs() < 0.000001
				and h.fitness_mae > 0.1
				and h.fitness_bias < 0.0
				and h.load_sources.rest == 2
				and h.load_sources.habit == 8 * 14 - 2
				and h.last_base == Metrics.days_to_date_str(newest)
		Err(_) => Bool.False
	}
}

# a check that could not run says why, knows no distance and names no week
expect {
	f = Metrics.check_failed("why")
	!(f.ran) and f.problem == "why" and List.all(f.horizons, |h| !(h.known) and h.weeks_checked == 0 and h.last_base == "")
}

# Concept2's watts calculator, two of its pairs: a 1:40.0 split per 500 m
# (0.2 s/m) is 350.0 W, and a 2:00.0 split (0.24 s/m) is 202.5 W; its
# inverse reads them back
expect {
	(Metrics.concept2_watts(500.0 / 100.0) - 350.0).abs() < 0.001
		and (Metrics.concept2_watts(500.0 / 120.0) - 202.546).abs() < 0.001
		and (Metrics.concept2_speed(350.0) - 5.0).abs() < 0.00001
		and (500.0 / Metrics.concept2_speed(202.546) - 120.0).abs() < 0.001
		and Metrics.concept2_watts(0.0) == 0.0
		and Metrics.concept2_watts(-1.0) == 0.0
		and Metrics.concept2_speed(0.0) == 0.0
}

# an erg's threshold pace is the pace the formula gives its FTP: 134 W is
# 2:17.7 per 500 m
expect (500.0 / Metrics.concept2_speed(134.0) - 137.72).abs() < 0.01

# The same steady erg row scores the same load from its pace as from its
# power, against the one FTP. An hour at 3.5 m/s is 120.05 W; against an
# FTP of 0.95 of a 4.0 m/s best's 179.2 W it scores 49.73. The squared
# speed ratio against 0.95 of the best speed would score it 84.8, 1.7
# times its power load.
expect {
	w = Metrics.concept2_watts(3.5)
	ftp = 0.95 * Metrics.concept2_watts(4.0)
	powered = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Rowing", np_stream: Ok(w), ftp })
	paced = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Rowing", ftp, ngp: Ok(3.5), erg_np: Ok(w), threshold_speed: Metrics.concept2_speed(ftp) })
	powered.model == "power_stream"
		and paced.model == "erg_pace"
		and (paced.tss / powered.tss - 1.0).abs() < 0.000001
		and (paced.tss - 49.73).abs() < 0.01
		and paced.np == Err(NoPower)
		and paced.power_if == Err(NoPowerIf)
}
# a virtual row is erg-paced too; a run with the same inputs keeps rTSS
expect {
	base = { ..Metrics.ladder_base, ftp: Metrics.concept2_watts(3.5), ngp: Ok(3.5), erg_np: Ok(Metrics.concept2_watts(3.5)), threshold_speed: 3.5 }
	v = Metrics.tss_ladder({ ..base, sport_type: "VirtualRow" })
	r = Metrics.tss_ladder({ ..base, sport_type: "Run" })
	v.model == "erg_pace" and (v.tss - 100.0).abs() < 0.001 and r.model == "rtss" and (r.tss - 100.0).abs() < 0.001
}
# an erg row's watts past max_plausible_if of its FTP fall through, as the
# power rung's do, and an erg row without an FTP or without a speed series
# is not scored on its pace
expect {
	ftp = Metrics.concept2_watts(4.0)
	base = { ..Metrics.ladder_base, sport_type: "Rowing", ftp, threshold_speed: 4.0, avg_hr: Ok(140.0) }
	over = Metrics.tss_ladder({ ..base, ngp: Ok(4.6), erg_np: Ok(1.52 * ftp) })
	under = Metrics.tss_ladder({ ..base, ngp: Ok(4.5), erg_np: Ok(1.42 * ftp) })
	over.model == "hr_avg" and under.model == "erg_pace"
		and Metrics.tss_ladder({ ..base, ftp: 0.0, ngp: Ok(4.0), erg_np: Ok(ftp) }).model == "hr_avg"
		and Metrics.tss_ladder({ ..base, ngp: Ok(4.0) }).model == "hr_avg"
}

# One second of a recording fault does not move an erg row off its pace.
# An hour at 3.5 m/s holding a single 26 m/s second: cubed, that second is
# 49,000 W and its normalized power would read four times the session's,
# past the plausibility bound. The series drops it (erg_max_speed), so the
# session scores within a whisker of the hour without it.
expect {
	clean = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: 3.5.F64 }))
	spiked = List.map(clean, |p| if (p.t == 1800) { t: p.t, v: 26.0 } else p)
	np_of = |pairs| Metrics.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0
	ftp = Metrics.concept2_watts(4.0) * 0.95
	raw_np = np_of(List.map(spiked, |p| { t: p.t, v: Metrics.concept2_watts(p.v) }))
	kept = Metrics.erg_watts_pairs(spiked)
	scored = Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(np_of(kept)), avg_hr: Ok(140.0) })
	raw_np / ftp > Metrics.max_plausible_if
		and List.len(kept) == 3599
		and scored.model == "erg_pace"
		and (scored.tss - 49.73).abs() < 0.05
}

# The split reads the signal the load was scored from: a row scored from
# its pace splits on its Concept2 watts though it carries a power stream,
# a power-scored session on its watts, a pool swim on its laps, a row
# without watts on its Concept2 watts whatever scored it, and any other
# session on its speed.
expect {
	src = |model, measured_watts, erg, laps| Metrics.split_source({ model, measured_watts, erg, laps })
	src("erg_pace", Bool.True, Bool.True, Bool.False) == ErgWatts
		and src("power_stream", Bool.True, Bool.True, Bool.False) == Watts
		and src("hr_zones", Bool.False, Bool.True, Bool.False) == ErgWatts
		and src("rtss", Bool.False, Bool.False, Bool.True) == Laps
		and src("rtss", Bool.False, Bool.False, Bool.False) == Speed
		and src("hr_zones", Bool.True, Bool.False, Bool.False) == Watts
}

# A /500m target prices as Concept2 watts against the rowing threshold: an
# hour at 2:10 against a 2:00 threshold split is (120/130)^6 x 100. A 1:40
# split against it is 1.2 x the threshold speed but 1.73 x its watts, so it
# is refused as analyze refuses it.
expect {
	inp = { ftp: 0.0, zones: NoZones, pace_thresholds: [{ family: "Rowing", speed: 500.0 / 120.0 }] }
	priced = |lit|
		match Metrics.parse_any_target(lit) {
			Ok(t) => Metrics.projected_load(t, inp)
			Err(_) => Unprojected("unparsed")
		}
	near = |r, x|
		match r {
			Load(l) => (l - x).abs() < 0.01
			Unprojected(_) => Bool.False
		}
	near(priced("1x1:00:00@2:00/500m"), 100.0)
		and near(priced("1x1:00:00@2:10/500m"), (120.0.F64 / 130.0).pow(6.0) * 100.0)
		and priced("1x1:00:00@1:40/500m") == Unprojected("no_threshold_pace")
}
expect Metrics.concept2_watts_sql("m.v") == "(2.8 * (m.v) * (m.v) * (m.v))"

# A recording fault spread over three seconds: 28 m gained across them is
# 9.3 m/s each, under erg_max_speed and faster on average than the highest
# erg power on record allows (erg_record_speed), so all three are dropped
# and the hour scores as it does without them; kept, they would read the
# hour harder. Three seconds at that record's own 8.66 m/s are kept.
expect {
	clean = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: 3.5.F64 }))
	spread = List.map(clean, |p| if (p.t >= 1800 and p.t < 1803) { t: p.t, v: 28.0 / 3.0 } else p)
	record = List.map(clean, |p| if (p.t >= 1800 and p.t < 1803) { t: p.t, v: 8.66 } else p)
	np_of = |pairs| Metrics.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0
	ftp = Metrics.concept2_watts(4.0) * 0.95
	kept = Metrics.erg_watts_pairs(spread)
	raw = List.map(spread, |p| { t: p.t, v: Metrics.concept2_watts(p.v) })
	tss_of = |np| Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(np) }).tss
	List.len(kept) == 3597
		and (tss_of(np_of(kept)) - 49.73).abs() < 0.05
		and tss_of(np_of(raw)) / tss_of(np_of(kept)) > 1.1
		and List.len(Metrics.erg_watts_pairs(record)) == 3600
}
# Real work stays, however fast it is against the rowing around it: a
# minute at 1.9 times the speed around it, a power ten (10 s at 5.5 m/s, a
# 1:31 split, out of a 3:20 paddle at 2.5 m/s), and an interval session of
# 10 s at 4.5 m/s with 20 s stopped between, each keeping every second and
# the load it reads unfiltered.
expect {
	ftp = Metrics.concept2_watts(4.0) * 0.95
	session = |f| Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: f(t) }))
	tss_of = |pairs| Metrics.tss_ladder({ ..Metrics.ladder_base, sport_type: "Rowing", ftp, erg_np: Ok(Metrics.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0) }).tss
	raw = |pairs| List.map(pairs, |p| { t: p.t, v: Metrics.concept2_watts(p.v) })
	keeps = |pairs| {
		kept = Metrics.erg_watts_pairs(pairs)
		List.len(kept) == List.len(pairs) and (tss_of(kept) - tss_of(raw(pairs))).abs() < 0.000001
	}
	sprint = session(|t| if (t >= 300 and t < 360) 6.6 else 3.5.F64)
	power_ten = session(|t| if (t >= 1800 and t < 1810) 5.5 else 2.5.F64)
	on_off = session(|t| if (t % 30 < 10) 4.5 else 0.0.F64)
	keeps(sprint) and keeps(power_ten) and keeps(on_off) and tss_of(Metrics.erg_watts_pairs(on_off)) > 0.0
}

# The athlete's erg scale: the median of the 20 nearest rows' ratios, the
# earlier and then the lower id first at an equal distance, once 5 exist;
# the ids here run against the days, so only the time decides a tie.
# Thirty rows a day apart; the five farthest read 9.9 and are not among the
# 20 nearest to day 0, so the median of those 20 is the steady 1.095.
expect {
	day = 86400
	rows = Iter.fold((0.I64..<30.I64).iter(), [], |acc, i| List.append(acc, { id: 100 - i, at: i * day, ratio: if (i >= 25) 9.9 else if (i == 22) 1.20 else if (i % 2 == 0) 1.09 else 1.10 }))
	at0 = Metrics.erg_scale(rows, 0)
	# at day 12 the 20 nearest run from day 2 to day 21: at an equal distance
	# the earlier one (day 2) is taken over the later (day 22, which reads 1.20)
	mid = Metrics.erg_scale(rows, 12 * day)
	few = Metrics.erg_scale(List.take_first(rows, 4), 0)
	near = |r, x| ((r ?? 0.0) - x).abs() < 0.000001
	near(at0, 1.095) and near(mid, 1.095) and few == Err(TooFew)
		and near(Metrics.erg_scale(List.take_first(rows, 5), 0), 1.09)
}
# Seconds past the physical cap are dropped though they last longer than
# the median window can see past: forty seconds at 12 m/s are their own
# median, and erg_max_speed alone takes them out.
expect {
	pairs = Iter.fold((0.I64..<3600.I64).iter(), [], |acc, t| List.append(acc, { t, v: if (t >= 1800 and t < 1840) 12.0 else 3.5.F64 }))
	List.len(Metrics.erg_watts_pairs(pairs)) == 3560
}
# A long history's scale is read from where each session falls, not by
# sorting the history for it: twenty thousand rows a day apart, read at its
# start, its middle and its end, the middle reading the 20 nearest both ways
expect {
	day = 86400
	rows = Iter.fold((0.I64..<20000.I64).iter(), [], |acc, i| List.append(acc, { id: i, at: i * day, ratio: if (i % 2 == 0) 1.09 else 1.10 }))
	near = |r, x| ((r ?? 0.0) - x).abs() < 0.000001
	near(Metrics.erg_scale(rows, 0), 1.095) and near(Metrics.erg_scale(rows, 10000 * day), 1.095) and near(Metrics.erg_scale(rows, 30000 * day), 1.095)
		# the 20 nearest to the middle are days 9990 to 10009: ten even, ten odd
		and near(Metrics.erg_scale(List.map(rows, |r| if (r.at >= 9990 * day and r.at <= 10009 * day) { ..r, ratio: 2.0 } else r), 10000 * day), 2.0)
}

# How an erg row reads its watts: measured once the scale is known, scaled
# pace when it has no watts; before the scale is known, Concept2 watts from
# any row with a speed series, a row with watts alone unverified while rows
# with a speed series exist, and measured when none does
expect {
	k = |has_watts, has_speed, scale_known, speed_rows| Metrics.erg_kind({ has_watts, has_speed, scale_known, speed_rows })
	k(Bool.True, Bool.True, Bool.True, Bool.True) == Measured
		and k(Bool.False, Bool.True, Bool.True, Bool.True) == Scaled
		and k(Bool.True, Bool.False, Bool.True, Bool.True) == Measured
		and k(Bool.True, Bool.True, Bool.False, Bool.True) == Formula
		and k(Bool.False, Bool.True, Bool.False, Bool.True) == Formula
		and k(Bool.True, Bool.False, Bool.False, Bool.True) == Unverified
		and k(Bool.True, Bool.False, Bool.False, Bool.False) == Measured
}

# ── pace bests between samples ──────────────────────────────────────────
# A run built from legs of steady speed, sampled every `gap` seconds and at
# its end, on flat ground: each sample's distance is the legs' distance to
# that second, as a device records it.
spaced_run : I64, List({ secs : I64, v : F64 }) -> { time : List(F64), dist : List(F64), alt : List(F64) }
spaced_run = |gap, legs| {
	total = List.fold(legs, 0.I64, |a, l| a + l.secs)
	dist_at = |t|
		(
			List.fold(
				legs,
				{ from: 0.I64, d: 0.0.F64 },
				|acc, l| {
					inside = I64.max(0, I64.min(t, acc.from + l.secs) - acc.from)
					{ from: acc.from + l.secs, d: acc.d + l.v * inside.to_f64() }
				},
			)
		).d
	ts = List.append(List.keep_if(Iter.fold((0.I64..<total).iter(), [], |acc, t| if (t % gap == 0) List.append(acc, t) else acc), |t| t < total), total)
	{ time: List.map(ts, |t| t.to_f64()), dist: List.map(ts, dist_at), alt: List.map(ts, |_| 0.0) }
}

run_rules : { time : List(F64), dist : List(F64), alt : List(F64) } -> Metrics.SampleRules
run_rules = |r| { bound: Metrics.recording_bound(r.time), break_s: Metrics.pace_break_s("Run"), still_s: Metrics.pace_still_s("Run") }

# A steady 30-minute run sampled every 15 s, as a Garmin in Smart recording
# mode samples one: the 1 Hz series bridges no interval of it and holds no
# 20-minute best, while between samples its 20 minutes are read at the
# speed it was run, over exactly 20 minutes
expect {
	r = spaced_run(15, [{ secs: 1800, v: 2.5 }])
	one_hz = Metrics.best_window_moving_within(Metrics.pace_speed_1s(r.time, r.dist, r.alt, "Run"), 1200, Metrics.pace_break_s("Run"))
	src = { speed: Metrics.pace_speed_1s(r.time, r.dist, r.alt, "Run"), triple: r, sparse: Metrics.reads_between_samples("Run", r.time), rules: run_rules(r) }
	one_hz.is_err()
		and Metrics.sparse_recording(r.time)
		and (
			match Metrics.session_pace_best(src, 1200) {
				Ok(b) => (b.mean - 2.5).abs() < 0.000001 and b.span_s == 1200
				Err(_) => Bool.False
			}
		)
		and Metrics.session_pace_best(src, 600).is_ok()
		and Metrics.session_pace_best(src, 300).is_ok()
}

# Samples 14 s apart cannot close a window on 20 minutes: the best runs to
# the first sample past it, and its span says so, 86 intervals of 14 s
expect {
	r = spaced_run(14, [{ secs: 1800, v: 2.5 }])
	match Metrics.sample_best(r, 1200, run_rules(r)) {
		Ok(b) => b.span_s == 1204 and (b.mean - 2.5).abs() < 0.000001 and b.last_t - b.first_t + 1 == 1204
		Err(_) => Bool.False
	}
}

# The fastest stretch is the one found: ten minutes at 3.0 m/s between two
# at 2.5, its seconds those the fast leg was run in
expect {
	r = spaced_run(15, [{ secs: 600, v: 2.5 }, { secs: 600, v: 3.0 }, { secs: 600, v: 2.5 }])
	match Metrics.sample_best(r, 600, run_rules(r)) {
		Ok(b) => (b.mean - 3.0).abs() < 0.000001 and b.first_t == 601 and b.last_t == 1200 and b.span_s == 600
		Err(_) => Bool.False
	}
}

# A gap past the recording's bound is a pause, and no best spans it: two
# 15-minute halves 45 s apart hold ten minutes each and not twenty
expect {
	a = spaced_run(15, [{ secs: 900, v: 2.5 }])
	b = spaced_run(15, [{ secs: 900, v: 2.5 }])
	r = { time: List.concat(a.time, List.map(List.drop_first(b.time, 1), |t| t + 930.0)), dist: List.concat(a.dist, List.map(List.drop_first(b.dist, 1), |d| d + 2250.0)), alt: List.repeat(0.0, List.len(a.time) + List.len(b.time) - 1) }
	run_rules(r).bound == 30 and Metrics.sample_best(r, 1200, run_rules(r)).is_err() and Metrics.sample_best(r, 600, run_rules(r)).is_ok()
}

# A stop is no moving second: 30 s standing at a light inside a run is
# left out of its 20 minutes, which then span 20:30 of the clock, while 45 s
# standing ends the stretch, as a break past 30 s does at 1 Hz
expect {
	stand = |secs| {
		a = spaced_run(15, [{ secs: 900, v: 2.5 }])
		b = spaced_run(15, [{ secs: 900, v: 2.5 }])
		held = Iter.fold((1.I64..=(secs // 15)).iter(), [], |acc, k| List.append(acc, 900.0 + (k * 15).to_f64()))
		after = List.map(List.drop_first(b.time, 1), |t| t + 900.0 + secs.to_f64())
		time = List.concat(List.concat(a.time, held), after)
		dist = List.concat(List.concat(a.dist, List.map(held, |_| 2250.0)), List.map(List.drop_first(b.dist, 1), |d| d + 2250.0))
		{ time, dist, alt: List.map(time, |_| 0.0) }
	}
	short = stand(30)
	long = stand(45)
	(
		match Metrics.sample_best(short, 1200, run_rules(short)) {
			Ok(b) => (b.mean - 2.5).abs() < 0.000001 and b.span_s == 1200 and b.last_t - b.first_t + 1 == 1230
			Err(_) => Bool.False
		}
	)
		and Metrics.sample_best(long, 1200, run_rules(long)).is_err()
}

# On a recording sampled every second the best between samples is the
# 1 Hz series' best, so a 1 Hz recording reads as it always has
expect {
	legs = Iter.fold((0.I64..<30).iter(), [], |acc, k| List.append(acc, { secs: 60, v: if (k % 3 == 0) 3.2 else if (k % 3 == 1) 2.6 else 2.9 }))
	r = spaced_run(1, legs)
	one_hz = Metrics.best_rolling_mean_moving_within(Metrics.pace_speed_1s(r.time, r.dist, r.alt, "Run"), 1200, Metrics.pace_break_s("Run"))
	between = Metrics.sample_best(r, 1200, run_rules(r))
	!(Metrics.sparse_recording(r.time))
		and (
			match (one_hz, between) {
				(Ok(a), Ok(b)) => (a - b.mean).abs() < 0.000001 and b.span_s == 1200
				_ => Bool.False
			}
		)
}

# Samples a minute apart are too sparse for any best: every interval is
# past the longest gap a recording bridges
expect {
	r = spaced_run(60, [{ secs: 3600, v: 2.5 }])
	Metrics.too_sparse(r.time) and Metrics.sample_best(r, 300, run_rules(r)).is_err()
}

# A sparse recording's watts and heart rate are held to its next sample
# within its own bound: its 20-minute power best is read, and the heart
# rate over its best is judged, both of which the 1 Hz fill bound leaves
# with a hole after every sample
expect {
	time = Iter.fold((0.I64..=120).iter(), [], |acc, k| List.append(acc, k * 15))
	watts = List.map(time, |t| { t, v: 150.0 })
	hr = List.map(time, |t| { t, v: 165.0 })
	bound = Metrics.recording_bound(List.map(time, |t| t.to_f64()))
	held = |pairs, b| Series.resample_1s_pairs_within(pairs, Hold, b)
	window = { first_t: 301, last_t: 1500 }
	Metrics.best_rolling_mean_1s(held(watts, bound), 1200).is_ok()
		and Metrics.best_rolling_mean_1s(held(watts, Metrics.max_fill_gap), 1200).is_err()
		and Metrics.judge_effort(held(hr, bound), window, Metrics.expect_zb) == Hard
		and Metrics.judge_effort(held(hr, Metrics.max_fill_gap), window, Metrics.expect_zb) == Unjudged
}

# A swim keeps the 1 Hz fill bound for its held signals whatever its
# stream's spacing; any other sport holds across its recording's bound
expect {
	per_length = List.map(Iter.fold((0.I64..<40).iter(), [], |acc, k| List.append(acc, k * 30)), |t| t.to_f64())
	Metrics.held_bound("Swim", per_length) == Metrics.max_fill_gap and Metrics.held_bound("Run", per_length) == 30
}

# The hard line is ten times the longest interval a recording bridges, so a
# sparse recording's held heart rate misplaces a crossing of the Z3 ceiling
# by at most a tenth of it
expect Metrics.effort_hard_s.to_i64_wrap() == 10 * Metrics.max_sample_gap_s
