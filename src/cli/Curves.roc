import Metrics
import Pace
import Scoring
import core.Fit
import core.Laps
import core.Series
import core.Sports
Curves :: [].{
	# ── curves and bests ────────────────────────────────────────────────
	# Best rolling windows on a 1 Hz series and between a sparse recording's
	# samples, the mean-max curve, the CP and CS fits and the hard efforts
	# they stand on (ADR 0004, ADR 0024), time to exhaustion and W' balance.
	# Pure: no I/O.

	# ── best rolling mean (e.g. the 20-min best power used to derive FTP) ──

	best_rolling_mean : List(F64), U64 -> Try(F64, [TooShort])
	best_rolling_mean = |xs_1s, window| {
		n = List.len(xs_1s)
		if n < window or window == 0 {
			Err(TooShort)
		} else {
			prefix = List.fold(xs_1s, [0.0.F64], |acc, w| List.append(acc, Metrics.last_or_zero(acc) + w))
			best = Iter.fold(
				(0.U64..<(n - window + 1)).iter(),
				0.0.F64,
				|acc, i| {
					window_avg = (Metrics.get_or_zero(prefix, i + window) - Metrics.get_or_zero(prefix, i)) / window.to_f64()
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
			Ok(b) => Ok({ mean: b.mean, first_t: Metrics.time_at(pairs, b.i), last_t: Metrics.time_at(pairs, b.i + window - 1) })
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
			prefix = List.fold(vals, [0.0.F64], |acc, w| List.append(acc, Metrics.last_or_zero(acc) + w))
			best = Iter.fold(
				(0.U64..<(n - window + 1)).iter(),
				Err(NoWindow),
				|acc, i|
					if Metrics.contiguous(axis, i, window) {
						window_mean = (Metrics.get_or_zero(prefix, i + window) - Metrics.get_or_zero(prefix, i)) / window.to_f64()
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
	best_rolling_mean_moving = |pairs, window| best_rolling_mean_moving_within(pairs, window, Metrics.max_sample_gap_s)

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
			Ok(b) => Ok({ mean: b.mean, first_t: Metrics.time_at(pairs, b.i), last_t: Metrics.time_at(pairs, b.i + window - 1) })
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
	# A recording bridges a step between two samples up to its own bound,
	# twice its median interval within the 1 Hz fill bound and the longest
	# gap stride credits as training time (core Series.recording_bound). One
	# whose bound is past the 1 Hz fill bound is sparse; one whose median
	# interval is past max_sample_gap_s is too sparse to read, since every
	# interval is longer than any gap it may bridge.

	# whether a recording bridges more than the 1 Hz fill bound
	sparse_recording : List(F64) -> Bool
	sparse_recording = |time| Series.recording_bound(time) > Metrics.max_fill_gap

	# whether a recording's median interval is longer than any gap it may bridge
	too_sparse : List(F64) -> Bool
	too_sparse = |time| Series.median_spacing(time) > Metrics.max_sample_gap_s

	# Whether interval detection can place a session's blocks. A pool swim's
	# stream steps by a length and is read by its own bound; any other
	# recording that is too sparse holds only the few steps short enough to
	# bridge, which side by side would read as a session they are not.
	places_blocks : Pace.Recorded, List(F64) -> Bool
	places_blocks = |rec, time|
		match rec {
			Lengths => Bool.True
			Sampled(_) => !(too_sparse(time))
		}

	# A session's stored pace bests as `activity` shows them: each best's
	# speed in m/s and the moving seconds it covers, both 0 beside no best
	# (a speed is never 0, ADR 0009's impossible zero); the recording's
	# median sample interval, 0 without one; whether its bests are read
	# between samples (`between_samples`: a sparse recording, read between
	# its samples by analyze); and `reason_code`, "too_sparse" when the recording
	# is too sparse for any best, else "". Neither applies to a pool swim
	# (`lengths`: a swim whose route holds no positions or is not stored
	# yet), whose stream steps by a length; an open-water swim's is a
	# sampled GPS stream, judged as a run's is.
	PaceBests : { s300 : F64, s600 : F64, s1200 : F64, span300_s : I64, span600_s : I64, span1200_s : I64, spacing_s : I64, between_samples : Bool, reason_code : Str }

	pace_bests_view : Bool, { s300 : F64, s600 : F64, s1200 : F64, span300_s : I64, span600_s : I64, span1200_s : I64, spacing_s : I64 } -> PaceBests
	pace_bests_view = |lengths, b| {
		between_samples : Bool
		between_samples = !lengths and Series.spacing_bound(b.spacing_s) > Metrics.max_fill_gap
		{
			s300: b.s300,
			s600: b.s600,
			s1200: b.s1200,
			span300_s: b.span300_s,
			span600_s: b.span600_s,
			span1200_s: b.span1200_s,
			spacing_s: b.spacing_s,
			between_samples,
			reason_code: if (!lengths and b.spacing_s > Metrics.max_sample_gap_s) "too_sparse" else "",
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
	# on its gait's curve (Pace.cost_ratio: a walk's or a hike's the
	# walking curve, every other the running one) on the altitude read over
	# a distance
	# (Pace.grade_altitude), the grade the 1 Hz series reads at every second
	# inside it. `first_t` is the first second the best covers and `last_t`
	# the sample it ends on, so the heart rate over the same seconds can be
	# read (effort_seconds).
	SampleBest : { mean : F64, first_t : I64, last_t : I64, span_s : I64 }

	SampleRules : { bound : I64, break_s : I64, still : Pace.Still, gait : Pace.Gait }

	# one moving interval: the samples it lies between, its seconds and its
	# grade-adjusted metres
	Piece : { t0 : I64, t1 : I64, dt : I64, gd : F64 }

	sample_best : { time : List(F64), dist : List(F64), alt : List(F64) }, U64, SampleRules -> Try(SampleBest, [TooShort])
	sample_best = |triple, window, rules| {
		still = Pace.collapse_still(triple.time, triple.dist, triple.alt, rules.still)
		List.fold(
			sample_runs(still, rules.bound, rules.break_s, rules.gait),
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
	sample_runs : { time : List(F64), dist : List(F64), alt : List(F64) }, I64, I64, Pace.Gait -> List(List(Piece))
	sample_runs = |s, bound, break_s, g| {
		samples = List.map2(List.map2(s.time, s.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), d }), Pace.grade_altitude(s.dist, s.alt), |x, a| { t: x.t, d: x.d, a })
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
							gd = dd * Pace.cost_ratio(g, (x.a - p.a) / dd)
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

	# ── race-distance bests ─────────────────────────────────────────────
	# A race is timed by its clock over the ground covered, so a race-
	# distance best is a time, not a speed graded by the hills: the fewest
	# seconds a recording takes to cover the distance, every second the
	# clock ran counted, as Strava's best efforts count elapsed time "similar
	# to a race where the timer would keep running even if you stop"
	# (support.strava.com/en-us/articles/15401661). A recording's time and
	# distance are exact at its samples, so a best starts on a sample and
	# ends where its distance is reached, read on the straight line between
	# the two samples either side of that point, within one interval.
	#
	# A stretch without distance gained up to the still bound is a GPS step
	# not yet taken (Pace.collapse_still). Every other second is clock time:
	# a stop the recording kept, an auto-pause, a pause at the start line, a
	# fix lost in a tunnel, whether the samples went on or stopped. The
	# ground a run gains is read from the sample that last gained to the
	# next that gains, so a lost fix whose samples went on at a standing
	# distance is one step, as a pause with no sample is. A step past the
	# recording's bound stays in a stretch when the ground it gains is
	# explained (step_explained): by standing, or, up to race_gap_pace_s,
	# by the pace around it. Ground no standing and no pace explains is a
	# jump, and no best spans it: a step that gains more, or any step faster
	# than race_jump_speed. A best inside a longer run counts as the fastest
	# stretch of that run; every best is one, whatever the run's length.
	#
	# `first_t` is the sample a best starts on and `last_t` the first sample
	# at or past where its distance is reached, so the heart rate over the
	# same seconds can be read (Thresholds.effort_seconds).
	RaceBest : { secs : F64, first_t : I64, last_t : I64 }

	# The men's 100 m world record's mean speed, 100 m in 9.58 s (Usain
	# Bolt, 2009, ratified by World Athletics): no runner covers ground
	# faster over an interval of a distance run, so a recording that does
	# jumped.
	race_jump_speed : F64
	race_jump_speed = 100.0 / 9.58

	# The seconds either side of a step whose pace explains its ground, how
	# much faster than the faster of those two paces the step may have been
	# run, and the longest step the pace around it explains. A runner who
	# surges through a tunnel gains a little more than the pace around it,
	# and a ride on a bus or in a car gains far more; a lost fix lasts
	# seconds or a minute or two, while a pause of many minutes is a stop,
	# in which a ride at a running pace cannot be told from running. So a
	# step longer than race_gap_pace_s is explained by standing alone. All
	# three are labelled best approximations (ADR 0026); no device
	# documentation states how a lost fix or a pause reports its ground.
	race_flank_s : F64
	race_flank_s = 60.0

	race_gap_surge : F64
	race_gap_surge = 1.25

	race_gap_pace_s : F64
	race_gap_pace_s = 180.0

	race_best : { time : List(F64), dist : List(F64), alt : List(F64) }, F64, SampleRules -> Try(RaceBest, [NotCovered])
	race_best = |triple, metres, rules| {
		still = Pace.collapse_still(triple.time, triple.dist, triple.alt, rules.still)
		List.fold(
			race_stretches(still.time, still.dist, rules.bound),
			Err(NotCovered),
			|acc, s|
				match (cover_from(s, metres, 0, 1, Err(NotCovered)), acc) {
					(Ok(b), Ok(a)) => if (b.secs < a.secs) Ok(b) else acc
					(Ok(b), Err(_)) => Ok(b)
					(Err(_), _) => acc
				},
		)
	}

	# Whether the ground a step gains is explained, from sample `i` of `xs`
	# to sample `k`: no more than a GPS step (Pace.gps_step_m), which
	# standing gains, or, for a step of at most race_gap_pace_s, no more than
	# race_gap_surge times the faster of the speeds held over the
	# race_flank_s before sample `i` and after sample `k`, plus a GPS step.
	# A step with no samples either side is explained by standing alone.
	step_explained : List({ t : F64, d : F64 }), U64, U64 -> Bool
	step_explained = |xs, i, k| {
		n = List.len(xs)
		at = |j| List.get(xs, j) ?? { t: 0.0, d: 0.0 }
		p = at(i)
		x = at(k)
		speed = |a, z| if (z.t > a.t and z.d > a.d) (z.d - a.d) / (z.t - a.t) else 0.0
		before = speed(at(Pace.first_where(xs, |y| y.t < p.t - race_flank_s, 0, i)), p)
		after = speed(x, at(Pace.first_where(xs, |y| y.t <= x.t + race_flank_s, k, n) - 1))
		gained = x.d - p.d
		secs = x.t - p.t
		gained <= Pace.gps_step_m or (secs <= race_gap_pace_s and gained <= race_gap_surge * before.max(after) * secs + Pace.gps_step_m)
	}

	# A recording's samples in the stretches no jump breaks, each sample's
	# distance the most the stretch has reached, so a GPS's step back is no
	# ground lost. A sample whose gain fits the time since the sample
	# before it, no longer than the recording's bound
	# (Series.recording_bound, `bound`) and no faster than race_jump_speed,
	# was run in that time, whatever stood before it: a stop of any length
	# that the samples went through is clock time. Any other sample that
	# gains is judged against the sample that last gained (`anchor`), so a
	# fix lost while the samples went on is one step with the sample that
	# ends it, and a step longer than `bound` is read by step_explained.
	race_stretches : List(F64), List(F64), I64 -> List(List({ t : F64, d : F64 }))
	race_stretches = |time, dist, bound| {
		xs = List.map2(time, dist, |t, d| { t, d })
		close = |runs, cur| if (List.len(cur) < 2) runs else List.append(runs, cur)
		walked = List.fold(
			List.map_with_index(xs, |x, k| { x, k }),
			{ runs: [], cur: [], prev: Err(NoPrev), anchor: { x: { t: 0.0, d: 0.0 }, k: 0 } },
			|acc, e|
				match acc.prev {
					Err(_) => { runs: acc.runs, cur: [e.x], prev: Ok(e.x), anchor: e }
					Ok(p) => {
						x = e.x
						a = acc.anchor
						if x.t <= p.t {
							acc
						} else if x.d <= a.x.d {
							y = { t: x.t, d: a.x.d }
							{ ..acc, cur: List.append(acc.cur, y), prev: Ok(y) }
						} else {
							secs = x.t - a.x.t
							since = x.t - p.t
							moved = since <= bound.to_f64() and x.d - a.x.d <= race_jump_speed * since
							jumped = !moved and (x.d - a.x.d > race_jump_speed * secs or (secs > bound.to_f64() and !(step_explained(xs, a.k, e.k))))
							if jumped {
								{ runs: close(acc.runs, acc.cur), cur: [x], prev: Ok(x), anchor: e }
							} else {
								{ runs: acc.runs, cur: List.append(acc.cur, x), prev: Ok(x), anchor: e }
							}
						}
					}
				},
		)
		close(walked.runs, walked.cur)
	}

	# The fastest cover of `metres` in one stretch, from sample i to where
	# the distance after it first reaches `metres`, j the first sample at or
	# past that point; on a tie the earliest wins. Distance never falls
	# along a stretch, so the sample j reached for one start is no later
	# than the one the next start needs.
	cover_from : List({ t : F64, d : F64 }), F64, U64, U64, Try(RaceBest, [NotCovered]) -> Try(RaceBest, [NotCovered])
	cover_from = |s, metres, i, j, best|
		match (List.get(s, i), List.get(s, j)) {
			(Ok(a), Ok(b)) =>
				if j <= i or b.d - a.d < metres {
					cover_from(s, metres, i, j + 1, best)
				} else {
					p = List.get(s, j - 1) ?? a
					at = if (b.d > p.d) p.t + (b.t - p.t) * (a.d + metres - p.d) / (b.d - p.d) else b.t
					secs = at - a.t
					cand = { secs, first_t: a.t.round_to_i64_try().ok_or(0), last_t: b.t.round_to_i64_try().ok_or(0) }
					next =
						match best {
							Ok(x) if x.secs <= secs => best
							_ => Ok(cand)
						}
					cover_from(s, metres, i + 1, j, next)
				}
			_ => best
		}

	# A session's pace best held for `window` seconds, and the span it
	# covers: between samples on a sparse recording (sample_best), else on
	# the 1 Hz speed series, where the span is the window. A pool swim's
	# series is per length or per lap, read by its own bounds, and never
	# sparse here. A swim read from its laps (`laps`, else empty) carries
	# the elapsed seconds of the laps its best reads (Laps.covered_s): a
	# lap records only its average, so a best inside a longer lap is that
	# lap's average and covers the whole lap.
	PaceSource : { speed : List({ t : I64, v : F64 }), triple : { time : List(F64), dist : List(F64), alt : List(F64) }, sparse : Bool, rules : SampleRules, laps : List(Laps.Lap) }

	session_pace_best : PaceSource, U64 -> Try(SampleBest, [TooShort])
	session_pace_best = |src, window|
		if src.sparse {
			sample_best(src.triple, window, src.rules)
		} else {
			best_window_moving_within(src.speed, window, src.rules.break_s).map_ok(|b| { mean: b.mean, first_t: b.first_t, last_t: b.last_t, span_s: if (List.is_empty(src.laps)) window.to_i64_wrap() else Laps.covered_s(src.laps, b.first_t, b.last_t) })
		}

	# whether a session's pace bests are read between samples: a sparse
	# sampled recording (Pace.recorded), never a pool swim's lengths
	reads_between_samples : Pace.Recorded, List(F64) -> Bool
	reads_between_samples = |rec, time|
		match rec {
			Lengths => Bool.False
			Sampled(_) => sparse_recording(time)
		}

	# The gap a session's held signals, watts and heart rate, bridge from one
	# sample to the next: its recording's bound, the 1 Hz fill bound on a
	# recording sampled every second or few and more on a sparse one. A
	# pool swim's stream steps by a length and its heart rate is read by the
	# swim's own rules (swim_hard), so a pool swim keeps the 1 Hz fill bound.
	held_bound : Pace.Recorded, List(F64) -> I64
	held_bound = |rec, time|
		match rec {
			Lengths => Metrics.max_fill_gap
			Sampled(_) => Series.recording_bound(time)
		}

	# the standard power-duration ladder (seconds): 5s sprint .. 60min endurance
	power_curve_durations : List(U64)
	power_curve_durations = [5, 15, 30, 60, 300, 600, 900, 1200, 3600]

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

	# ── a fit stands on all-out efforts ─────────────────────────────────
	# The critical power and critical speed models describe MAXIMAL efforts:
	# P(t) = W'/t + CP is the most an athlete can hold for t. Submaximal bests
	# fit the same line, often with a high r², and then describe the efforts
	# rather than the athlete: an easy rider's 5-, 10- and 20-minute bests sit
	# within a few watts of each other, and the line through them puts CP at
	# her easy power with a W' near zero. A best's power or speed cannot say
	# whether it was maximal; the heart rate over that best's own window can.
	#
	# A rung of the fit (one of its durations) qualifies when a session's best
	# at that rung stands for an all-out effort on its own evidence: the
	# 20-minute rung by the judgement a derived threshold stands on (ADR
	# 0024: its best 20 minutes held effort_hard_s or more of heart rate
	# above the Z3 ceiling), the 5- and 10-minute rungs by heart rate above
	# the Z4 ceiling over half the wall span of the best's own window
	# (Thresholds.all_out, whose section states its sources), except a
	# swim's, which keep the 20-minute judgement for the reason that section
	# gives. A threshold ride's own 5- and 10-minute stretches therefore do
	# not qualify with its 20 minutes. A session marked as a test (ADR 0020)
	# is the athlete's statement that it was all-out, and qualifies every
	# rung it carries. A best without a heart rate is never judged all-out,
	# so without one only a marked test qualifies: a flat line through
	# unjudged bests is no model of anyone.
	#
	# A qualifying rung's value is the MAX over every best at it: a best held
	# above an all-out one's power is evidence of a higher limit, never of a
	# lower one. Only qualifying rungs are fitted, and how well a line fits
	# them never qualifies one.
	#
	# The SQL condition, inside an aggregate over a window's sessions, under
	# which one rung qualifies: `carries` says the row carries a best at the
	# rung, `hard` that the best stands for an all-out effort or its session
	# is marked.
	fit_evidence_sql : Str, Str -> Str
	fit_evidence_sql = |carries, hard|
		"(SUM(CASE WHEN ${carries} AND ${hard} THEN 1 ELSE 0 END) > 0)"

	# The hyperbolic fit over a ladder's rungs at the durations core
	# Fit.fit_secs names, any other rung left out, from the qualifying ones
	# alone, kept only when `usable` accepts its ceiling and capacity (the
	# intercept and the slope: CP and W', or CS and D', by the rule in core
	# Fit) and no best at any of its rungs sits above its curve (core
	# Fit.contradiction). A best that does not qualify cannot place the
	# curve, since it may be submaximal, but one held above the curve still
	# outlasts the model's own prediction at its power, so it refutes the fit
	# as a qualifying one does. `available` counts the rungs with a best,
	# `qualified` those that qualify, and `over_dur_s` and `over` name the
	# best a `contradicted` fit sits under and by how much (0 otherwise).
	# `status` says which:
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
		avail = List.keep_if(rungs, |r| r.dur_s > 0.0 and r.y > 0.0 and List.any(Fit.fit_secs, |s| s.to_f64() == r.dur_s))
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
						match Fit.contradiction(f.intercept, f.slope, List.map(avail, |r| { dur_s: r.dur_s, y: r.y })) {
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
		# a 10-minute best that does not qualify cannot place the curve, but
		# one held 5% above the curve its qualifying 5- and 20-minute bests
		# give outlasts that curve's prediction, and refutes it
		cp = |t| 250.0 + 20000.0 / t
		above = gated_fit([{ dur_s: 300.0, y: cp(300.0), qualified: Bool.True }, { dur_s: 600.0, y: cp(600.0) * 1.05, qualified: Bool.False }, { dur_s: 1200.0, y: cp(1200.0), qualified: Bool.True }], |_, w| Fit.usable_power(w))
		above.status == "contradicted" and above.over_dur_s == 600.0 and above.qualified == 2 and above.intercept == 0.0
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
		# qualifying bests on a near-flat line, as the stretches of one longer
		# all-out effort give when its heart rate qualifies them: the fit's W'
		# of 3 kJ is refused, so no model spends it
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
		at_turn = best_window_moving_within(s, 15, Pace.pace_break_s(Lengths)).is_ok()
		!at_laps and at_turn
	}
}

# ── tests ───────────────────────────────────────────────────────────

# critical_power refuses a physically meaningless fit instead of returning a negative CP
expect {
	# power RISING with duration -> negative W', which no athlete has
	match Curves.critical_power([{ dur_s: 300.0, watts: 200.0 }, { dur_s: 1200.0, watts: 300.0 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# best rolling mean of a constant series is that constant
expect
	match Curves.best_rolling_mean(List.repeat(250.0, 100), 20) {
		Ok(best) => (best - 250.0).abs() < 0.001
		Err(_) => False
	}

# best rolling mean finds the hot stretch
expect {
	xs = List.concat(List.repeat(100.0, 50), List.concat(List.repeat(300.0, 20), List.repeat(100.0, 50)))
	match Curves.best_rolling_mean(xs, 20) {
		Ok(best) => (best - 300.0).abs() < 0.001
		Err(_) => False
	}
}

# Critical Power: two points on P(t) = W'/t + CP (CP 250, W' 20000) recover CP and W'.
# P(300) = 20000/300 + 250 = 316.667; P(1200) = 20000/1200 + 250 = 266.667
expect {
	match Curves.critical_power([{ dur_s: 300.0, watts: 316.6667 }, { dur_s: 1200.0, watts: 266.6667 }]) {
		Ok(r) => (r.cp - 250.0).abs() < 0.1 and (r.w_prime - 20000.0).abs() < 1.0
		Err(_) => 1 == 0
	}
}
# fewer than two usable points -> TooFew (can't fit a line)
expect {
	match Curves.critical_power([{ dur_s: 300.0, watts: 300.0 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# Critical Speed: two points on S(t) = D'/t + CS (CS 4.0 m/s == 4:10/km, D' 200 m)
# recover CS and D'. S(300) = 200/300 + 4.0 = 4.6667; S(1200) = 200/1200 + 4.0 = 4.1667
expect {
	match Curves.critical_speed([{ dur_s: 300.0, speed: 4.6667 }, { dur_s: 1200.0, speed: 4.1667 }]) {
		Ok(r) => (r.cs - 4.0).abs() < 0.01 and (r.d_prime - 200.0).abs() < 1.0
		Err(_) => 1 == 0
	}
}
# critical_speed refuses a physically meaningless fit, exactly as its power twin does:
# speed RISING with duration means a negative D', which no athlete has.
expect {
	match Curves.critical_speed([{ dur_s: 300.0, speed: 4.0 }, { dur_s: 1200.0, speed: 4.5 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}
# fewer than two usable points -> TooFew (can't fit a line)
expect {
	match Curves.critical_speed([{ dur_s: 1200.0, speed: 4.1667 }]) {
		Err(TooFew) => 1 == 1
		Ok(_) => 1 == 0
	}
}

# mean-max curve: best 1s = 300; best 3s window = (200+300+200)/3 = 233.3; 10s > 5 samples -> 0
expect {
	secs = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	match Curves.mean_max_curve(secs([100.0, 200.0, 300.0, 200.0, 100.0]), [1, 3, 10]) {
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
	three_ok = match Curves.best_rolling_mean_1s(pairs, 3) {
		Ok(v) => (v - 300.0).abs() < 0.001
		Err(_) => 1 == 0
	}
	six_rejected = match Curves.best_rolling_mean_1s(pairs, 6) {
		Ok(_) => 1 == 0
		Err(TooShort) => 1 == 1
	}
	three_ok and six_rejected
}

# a genuinely contiguous run is unaffected — 6 consecutive seconds averages normally
expect {
	pairs = List.map_with_index(List.repeat(250.0, 6), |v, i| { t: (i).to_i64_wrap(), v })
	match Curves.best_rolling_mean_1s(pairs, 6) {
		Ok(v) => (v - 250.0).abs() < 0.001
		Err(_) => 1 == 0
	}
}

# graded_speed_1s: a flat course at a constant 4 m/s -> NGP speed ~ 4 (no grade adjustment),
# and the best sustained 30 s speed is ~ 4. Exercises resample -> grade-adjust -> rolling.
expect {
	time = List.map_with_index(List.repeat(0.0, 121), |_, i| (i).to_f64())
	dist = List.map_with_index(List.repeat(0.0, 121), |_, i| (i).to_f64() * 4.0)
	alt = List.repeat(0.0, 121)
	gas = Pace.graded_speed_1s(time, dist, alt)
	ngp_ok = match Scoring.normalized_power(List.map(gas, |p| p.v)) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	best_ok = match Curves.best_rolling_mean_1s(gas, 30) {
		Ok(v) => (v - 4.0).abs() < 0.5
		Err(_) => 1 == 0
	}
	ngp_ok and best_ok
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

# a swim's pace series (Pace.pace_speed_1s) and its best held for `secs`,
# rolled with the swim's break, or with every other sport's when `swim` is
# false
swim_best : { time : List(F64), dist : List(F64) }, U64, Bool -> Try(F64, [TooShort])
swim_best = |s, secs, swim| {
	flat = List.repeat(0.0, List.len(s.time))
	pairs = Pace.pace_speed_1s(s.time, s.dist, flat, Lengths)
	Curves.best_rolling_mean_moving_within(pairs, secs, if (swim) Pace.pace_break_s(Lengths) else Pace.pace_break_s(Sampled("Run")))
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
	swim = Pace.graded_speed_1s_within(s.time, s.dist, flat, Pace.pace_fill_gap(Lengths, s.time), Running)
	steady = List.len(swim) == 2520 and List.all(swim, |p| (p.v - 25.0 / 28.0).abs() < 0.001)
	steady and near_or_false(swim_best(s, 1200, Bool.True), 25.0 / 28.0) and List.is_empty(Pace.graded_speed_1s(s.time, s.dist, flat))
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

# A GPS run's 5-, 10- and 20-minute bests and its NGP, from the series the
# stored numbers read, and the 20-minute best from the stream as recorded.
gps_bests = |run| {
	flat = List.repeat(0.0, List.len(run.time))
	pairs = Pace.pace_speed_1s(run.time, run.dist, flat, Sampled("Run"))
	recorded = Pace.graded_speed_1s_within(run.time, run.dist, flat, Pace.pace_fill_gap(Sampled("Run"), run.time), Running)
	brk = Pace.pace_break_s(Sampled("Run"))
	{
		b5: Curves.best_rolling_mean_moving_within(pairs, 300, brk),
		b10: Curves.best_rolling_mean_moving_within(pairs, 600, brk),
		b20: Curves.best_rolling_mean_moving_within(pairs, 1200, brk),
		ngp: Scoring.normalized_power(List.map(pairs, |p| p.v)),
		recorded20: Curves.best_rolling_mean_moving_within(recorded, 1200, brk),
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
		b = gps_bests(Pace.gps_run(seed, [{ secs: 3600, cms }], Pace.gps_stops))
		want = cms.to_f64() / 100.0
		near_frac(b.b5, want, 0.03) and near_frac(b.b10, want, 0.03) and near_frac(b.b20, want, 0.03) and near_frac(b.ngp, want, 0.03)
	}
	fast_as_recorded = |seed| {
		b = gps_bests(Pace.gps_run(seed, [{ secs: 3600, cms: 245 }], two_stops))
		near_frac(b.b20, 2.45, 0.03)
			and (
				match b.recorded20 {
					Ok(v) => v > 2.45 * 1.2
					Err(_) => Bool.False
				}
			)
	}
	none_as_recorded = |seed| absent(gps_bests(Pace.gps_run(seed, [{ secs: 3600, cms: 245 }], Pace.gps_stops)).recorded20)
	steady(1, 245) and steady(7, 245) and steady(42, 320) and steady(3, 360) and fast_as_recorded(1) and fast_as_recorded(7) and none_as_recorded(1)
}

# A 20-minute threshold block inside an easy run recorded by GPS gives a
# 20-minute and a 5-minute best within 3% of the block's speed, so the
# threshold derived from it is the athlete's.
expect {
	block = |seed| gps_bests(Pace.gps_run(seed, [{ secs: 600, cms: 245 }, { secs: 1200, cms: 360 }, { secs: 1800, cms: 245 }], two_stops))
	held = |b| near_frac(b.b20, 3.6, 0.03) and near_frac(b.b5, 3.6, 0.03)
	held(block(1)) and held(block(7))
}

# A run's 20-minute best, NGP and seconds over the series the stored numbers
# read, with the altitude `alt` gives its recording
graded_read = |r, alt| {
	pairs = Pace.pace_speed_1s(r.time, r.dist, alt(r.time), Sampled("Run"))
	{ b20: Curves.best_rolling_mean_moving_within(pairs, 1200, Pace.pace_break_s(Sampled("Run"))) ?? 0.0, ngp: Scoring.normalized_power(List.map(pairs, |p| p.v)) ?? 0.0, secs: List.len(pairs).to_f64() }
}

# Threshold and load of a runner whose hard run, a 20-minute block inside
# easy running, sets the threshold (0.95 of its 20-minute best) that it and
# an easy hour are scored against
graded_runner = |cms, alt| {
	hard = graded_read(Pace.gps_run(cms, [{ secs: 600, cms: 280 }, { secs: 1200, cms }, { secs: 600, cms: 280 }], Pace.gps_stops), alt)
	easy = graded_read(Pace.gps_run(cms + 1, [{ secs: 3600, cms: 250 }], Pace.gps_stops), alt)
	threshold = 0.95 * hard.b20
	load = |x| Scoring.pace_tss({ ngp_speed: x.ngp, threshold_speed: threshold, dur_s: x.secs, exponent: 2.0 })
	{ threshold, load: load(hard) + load(easy) }
}

# A runner on a flat course whose phone records its altitude (gps_altitude)
# reads a threshold within 2% and a load within 1.5% of the same runner's
# with a barometer's altitude, with a block at 2.5, 3, 3.5 or 4 m/s; with
# the barometer's, threshold and load read within 0.3% of a course with no
# altitude at all.
expect {
	agree = |cms| {
		noisy = graded_runner(cms, |t| Pace.gps_altitude(cms, t))
		baro = graded_runner(cms, Pace.baro_altitude)
		flat = graded_runner(cms, |t| List.repeat(0.0, List.len(t)))
		close = |x, want, frac| ((x - want) / want).abs() < frac
		close(noisy.threshold, baro.threshold, 0.02) and close(noisy.load, baro.load, 0.015) and close(baro.threshold, flat.threshold, 0.003) and close(baro.load, flat.load, 0.003)
	}
	List.all([250, 300, 350, 400], agree)
}

# A run over a hill keeps its grade-adjusted pace: at 3 m/s on a flat
# course, a climb of 60 m at 15%, 100 m at 10%, 200 m at 8% or 400 m at 6%
# reads the run's mean graded speed within half of 1% of the speed times
# the hill's cost on the clean profile
expect {
	r = Pace.gps_run(7, [{ secs: 1500, cms: 300 }], [])
	total = List.last(r.dist) ?? 1.0
	kept = |len, g| {
		prof = |t| List.map(List.map(t, |x| x * 3.0), |d| if (d < 1000.0) 0.0 else if (d < 1000.0 + len) (d - 1000.0) * g else len * g)
		pairs = Pace.pace_speed_1s(r.time, r.dist, prof(r.time), Sampled("Run"))
		got = List.sum(List.map(pairs, |p| p.v)) / List.len(pairs).to_f64()
		want = 3.0 * (total - len + len * Pace.minetti_ratio(g)) / total
		((got - want) / want).abs() < 0.005
	}
	kept(60.0, 0.15) and kept(100.0, 0.10) and kept(200.0, 0.08) and kept(400.0, 0.06)
}

# TTE: the model's own arithmetic, and its two honest refusals
expect {
	fit = { cp: 250.0, w_prime: 20000.0 }
	# 300W is 50 over CP: 20000/50 = 400s, inside the 2-20min window
	at300 = match Curves.time_to_exhaustion(fit, 300.0) {
		Seconds(t) => (t - 400.0).abs() < 0.001
		_ => False
	}
	# at CP the model says forever; below it, worse than forever
	at_cp = Curves.time_to_exhaustion(fit, 250.0) == BelowCp
	below = Curves.time_to_exhaustion(fit, 200.0) == BelowCp
	# 600W is 350 over: 57s — real, but far outside where the model holds
	sprint = match Curves.time_to_exhaustion(fit, 600.0) {
		OutsideModel(t) => (t - 57.142857).abs() < 0.001
		_ => False
	}
	# 265W is 15 over: 1333s, past twenty minutes
	long = match Curves.time_to_exhaustion(fit, 265.0) {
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
	inside = match Curves.time_to_exhaustion_speed(fit, 1000.0 / 225.0) {
		Seconds(t) => (t - 540.0).abs() < 0.001
		_ => False
	}
	long = match Curves.time_to_exhaustion_speed(fit, 1000.0 / 240.0) {
		OutsideModel(t) => (t - 1440.0).abs() < 0.001
		_ => False
	}
	# 8.0 m/s is 4.0 over: 60 s, real arithmetic below the band
	sprint = match Curves.time_to_exhaustion_speed(fit, 8.0) {
		OutsideModel(t) => (t - 60.0).abs() < 0.001
		_ => False
	}
	inside and long and sprint and Curves.time_to_exhaustion_speed(fit, 4.0) == BelowCs and Curves.time_to_exhaustion_speed(fit, 3.0) == BelowCs
}

# the 120 s and 1200 s edges are inside the band on both models
expect {
	short_edge = match Curves.time_to_exhaustion_speed({ cs: 4.0, d_prime: 240.0 }, 6.0) {
		Seconds(t) => (t - 120.0).abs() < 0.001
		_ => False
	}
	long_edge = match Curves.time_to_exhaustion({ cp: 250.0, w_prime: 12000.0 }, 260.0) {
		Seconds(t) => (t - 1200.0).abs() < 0.001
		_ => False
	}
	short_edge and long_edge
}

# the longest point at or above a target, from the points given and no others
expect {
	pts = [{ dur_s: 300.0, value: 4.8 }, { dur_s: 600.0, value: 4.4 }, { dur_s: 1200.0, value: 4.2 }]
	a = Curves.longest_at_or_above(pts, 4.4)
	b = Curves.longest_at_or_above(pts, 4.5)
	c = Curves.longest_at_or_above(pts, 5.0)
	(a.dur_s - 600.0).abs() < 0.001 and (a.value - 4.4).abs() < 0.001
		and (b.dur_s - 300.0).abs() < 0.001
		and (c.dur_s).abs() < 0.001 and (c.value).abs() < 0.001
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

run_rules : { time : List(F64), dist : List(F64), alt : List(F64) } -> Curves.SampleRules
run_rules = |r| { bound: Series.recording_bound(r.time), break_s: Pace.pace_break_s(Sampled("Run")), still: Pace.pace_still(Sampled("Run")), gait: Running }

# A steady 30-minute run sampled every 15 s, as a Garmin in Smart recording
# mode samples one: the 1 Hz series bridges every interval of it at the
# speed it was run, and between samples its 20 minutes are read at that
# speed, over exactly 20 minutes
expect {
	r = spaced_run(15, [{ secs: 1800, v: 2.5 }])
	one_hz = Curves.best_window_moving_within(Pace.pace_speed_1s(r.time, r.dist, r.alt, Sampled("Run")), 1200, Pace.pace_break_s(Sampled("Run")))
	src = { speed: Pace.pace_speed_1s(r.time, r.dist, r.alt, Sampled("Run")), triple: r, sparse: Curves.reads_between_samples(Sampled("Run"), r.time), rules: run_rules(r), laps: [] }
	one_hz_near = match one_hz {
		Ok(b) => (b.mean - 2.5).abs() < 0.000001
		Err(_) => Bool.False
	}
	one_hz_near
		and Curves.sparse_recording(r.time)
		and (
			match Curves.session_pace_best(src, 1200) {
				Ok(b) => (b.mean - 2.5).abs() < 0.000001 and b.span_s == 1200
				Err(_) => Bool.False
			}
		)
		and Curves.session_pace_best(src, 600).is_ok()
		and Curves.session_pace_best(src, 300).is_ok()
}

# A swim read from its laps: a 400 m warm-up swum straight into a 1,500 m
# is one lap of 1,900 m in 29:35, then a rest, then a 400 m lap of exactly
# five minutes. The 10- and 20-minute bests are the long lap's average and
# cover its 29:35; the 5-minute best is the 400 m lap, which covers its own
# five minutes and no more.
expect {
	laps = [
		{ start_s: 0, elapsed_s: 1775, distance_m: 1900.0, start_index: 0, end_index: 76 },
		{ start_s: 1775, elapsed_s: 60, distance_m: 0.0, start_index: 76, end_index: 77 },
		{ start_s: 1835, elapsed_s: 300, distance_m: 400.0, start_index: 77, end_index: 93 },
	]
	src = { speed: Laps.speed_1s(laps), triple: { time: [], dist: [], alt: [] }, sparse: Bool.False, rules: { bound: Laps.rest_break_s, break_s: Laps.rest_break_s, still: Pace.pace_still(Lengths), gait: Running }, laps }
	held = |w| Curves.session_pace_best(src, w).map_ok(|b| (b.mean, b.span_s))
	match (held(1200), held(600), held(300)) {
		(Ok((m20, s20)), Ok((m10, s10)), Ok((m5, s5))) =>
			(m20 - 1900.0 / 1775.0).abs() < 0.000001 and s20 == 1775 and (m10 - 1900.0 / 1775.0).abs() < 0.000001 and s10 == 1775 and (m5 - 400.0 / 300.0).abs() < 0.000001 and s5 == 300
		_ => Bool.False
	}
}

# Samples 14 s apart cannot close a window on 20 minutes: the best runs to
# the first sample past it, and its span says so, 86 intervals of 14 s
expect {
	r = spaced_run(14, [{ secs: 1800, v: 2.5 }])
	match Curves.sample_best(r, 1200, run_rules(r)) {
		Ok(b) => b.span_s == 1204 and (b.mean - 2.5).abs() < 0.000001 and b.last_t - b.first_t + 1 == 1204
		Err(_) => Bool.False
	}
}

# The fastest stretch is the one found: ten minutes at 3.0 m/s between two
# at 2.5, its seconds those the fast leg was run in
expect {
	r = spaced_run(15, [{ secs: 600, v: 2.5 }, { secs: 600, v: 3.0 }, { secs: 600, v: 2.5 }])
	match Curves.sample_best(r, 600, run_rules(r)) {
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
	run_rules(r).bound == 30 and Curves.sample_best(r, 1200, run_rules(r)).is_err() and Curves.sample_best(r, 600, run_rules(r)).is_ok()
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
		match Curves.sample_best(short, 1200, run_rules(short)) {
			Ok(b) => (b.mean - 2.5).abs() < 0.000001 and b.span_s == 1200 and b.last_t - b.first_t + 1 == 1230
			Err(_) => Bool.False
		}
	)
		and Curves.sample_best(long, 1200, run_rules(long)).is_err()
}

# On a recording sampled every second the best between samples is the
# 1 Hz series' best, so a 1 Hz recording reads as it always has
expect {
	legs = Iter.fold((0.I64..<30).iter(), [], |acc, k| List.append(acc, { secs: 60, v: if (k % 3 == 0) 3.2 else if (k % 3 == 1) 2.6 else 2.9 }))
	r = spaced_run(1, legs)
	one_hz = Curves.best_rolling_mean_moving_within(Pace.pace_speed_1s(r.time, r.dist, r.alt, Sampled("Run")), 1200, Pace.pace_break_s(Sampled("Run")))
	between = Curves.sample_best(r, 1200, run_rules(r))
	!(Curves.sparse_recording(r.time))
		and (
			match (one_hz, between) {
				(Ok(a), Ok(b)) => (a - b.mean).abs() < 0.000001 and b.span_s == 1200
				_ => Bool.False
			}
		)
}

# Samples a minute apart are too sparse for any best: every interval is
# past the longest gap a recording bridges, and too sparse to place a block
# in, where a pool swim's stream steps by its lengths
expect {
	r = spaced_run(60, [{ secs: 3600, v: 2.5 }])
	Curves.too_sparse(r.time) and Curves.sample_best(r, 300, run_rules(r)).is_err()
		and !(Curves.places_blocks(Sampled("Run"), r.time)) and Curves.places_blocks(Lengths, r.time)
}

# A swim keeps the 1 Hz fill bound for its held signals whatever its
# stream's spacing; any other sport holds across its recording's bound
expect {
	per_length = List.map(Iter.fold((0.I64..<40).iter(), [], |acc, k| List.append(acc, k * 30)), |t| t.to_f64())
	Curves.held_bound(Lengths, per_length) == Metrics.max_fill_gap and Curves.held_bound(Sampled("Run"), per_length) == 30
}

# A walk's or an open-water swim's 5- and 20-minute bests and NGP as a
# recording read as `rec` gives them, and the seconds its series holds
gps_read = |r, alt, rec| {
	pairs = Pace.pace_speed_1s(r.time, r.dist, alt, rec)
	brk = Pace.pace_break_s(rec)
	{
		b5: Curves.best_rolling_mean_moving_within(pairs, 300, brk),
		b20: Curves.best_rolling_mean_moving_within(pairs, 1200, brk),
		ngp: Scoring.normalized_power(List.map(pairs, |p| p.v)),
		secs: List.len(pairs),
	}
}

flat_of = |r| List.repeat(0.0, List.len(r.time))

# Walks recorded by a phone's GPS, 7 m steps and stops at lights, hold
# their 5- and 20-minute bests and their NGP within 3% of the speed they
# were walked at, from 0.5 m/s, where a step takes 14 s, to 1.4 m/s, and
# a 20% climb at 0.7 m/s holds them at its grade-adjusted speed. Read as
# a run's stream, where a stretch past the fill bound is a stop, a walk at
# 0.65 m/s reads its 5-minute best more than 30% fast.
expect {
	walk = |seed, cms| {
		r = Pace.gps_run(seed, [{ secs: 2700, cms }], Pace.gps_stops)
		b = gps_read(r, flat_of(r), Sampled("Walk"))
		want = cms.to_f64() / 100.0
		near_frac(b.b5, want, 0.03) and near_frac(b.b20, want, 0.03) and near_frac(b.ngp, want, 0.03)
	}
	climb = |seed| {
		r = Pace.gps_run(seed, [{ secs: 2700, cms: 70 }], Pace.gps_stops)
		b = gps_read(r, List.map(r.dist, |d| d * 0.2), Sampled("Hike"))
		want = 0.7 * Pace.walk_ratio(0.2)
		near_frac(b.b5, want, 0.03) and near_frac(b.b20, want, 0.03) and near_frac(b.ngp, want, 0.03)
	}
	slow = Pace.gps_run(2, [{ secs: 2700, cms: 65 }], Pace.gps_stops)
	as_run =
		match gps_read(slow, flat_of(slow), Sampled("Run")).b5 {
			Ok(v) => v > 0.65 * 1.3
			Err(_) => Bool.False
		}
	walk(1, 50) and walk(2, 65) and walk(3, 80) and walk(4, 140) and walk(5, 50) and walk(6, 65) and climb(3) and climb(8) and as_run
}

# A stop at a light stays a stop and the walk around it stays motion: a
# 30-minute walk at 0.5 and at 0.65 m/s standing 15 s or 20 s with the GPS
# recording, and a 30-minute open-water swim treading water for 25 s,
# hold no second of the stop in their series and lose no more than 20 of
# their moving seconds.
expect {
	stood = |seed, cms, secs| {
		r = Pace.gps_run(seed, [{ secs: 1800, cms }], [{ at: 900, secs, paused: Bool.False }])
		n = gps_read(r, flat_of(r), Sampled("Walk")).secs
		n <= 1802 and n >= 1780
	}
	trod = |seed| {
		r = Pace.gps_swim(seed, [{ secs: 900, cms: 110 }, { secs: 25, cms: 0 }, { secs: 900, cms: 110 }])
		n = gps_read(r, flat_of(r), Sampled("Swim")).secs
		n <= 1802 and n >= 1780
	}
	stood(1, 50, 15) and stood(2, 50, 20) and stood(3, 65, 15) and stood(4, 65, 20) and trod(1) and trod(2)
}

# A hike of twenty minutes at 1.3 m/s, ten minutes climbing at 0.35 m/s on
# a 30% grade and twenty more at 1.3 m/s, on a phone's GPS (7 m steps, so
# a step every 20 s on the climb), its elevation at each sample where the
# hike stands on the clock: `stand` is a stop of so many seconds at the
# moving second `at`, `drift` the metres the elevation rises through it,
# and `jitter` the metres each sample's elevation strays either way.
climb_hike : I64, { at : I64, secs : I64 }, F64, I64 -> { time : List(F64), dist : List(F64), alt : List(F64) }
climb_hike = |seed, stand, drift, jitter| {
	r = Pace.gps_run(seed, [{ secs: 1200, cms: 130 }, { secs: 600, cms: 35 }, { secs: 1200, cms: 130 }], if (stand.secs > 0) [{ at: stand.at, secs: stand.secs, paused: Bool.False }] else [])
	at = stand.at.to_f64()
	secs = stand.secs.to_f64()
	stray = |t| ((t.round_to_i64_try().ok_or(0) * 7919 + 13) % (2 * jitter + 1) - jitter).to_f64()
	alt = List.map(
		r.time,
		|t| {
			moved = if (t < at) t else if (t < at + secs) at else t - secs
			stood = if (secs > 0.0) drift * (t - at).max(0.0).min(secs) / secs else 0.0
			0.105 * (moved - 1200.0).max(0.0).min(600.0) + stood + stray(t)
		},
	)
	{ time: r.time, dist: r.dist, alt }
}

# A steep, slow climb inside a hike is walked, not stood (Pace.climb_speed):
# the climb_hike's every second stays in its series, so the hike holds its
# whole fifty minutes, and its 5-minute best is the climb, 0.35 m/s on 30%
# read on the walking curve as 1.56 m/s on the flat, above the flat legs'
# 1.3 m/s. Read at the hike's median speed alone, most of the climb is
# stops and its 5-minute best reads far faster than the hike was walked.
expect {
	hike = |seed| {
		r = climb_hike(seed, { at: 0, secs: 0 }, 0.0, 0)
		b = gps_read(r, r.alt, Sampled("Hike"))
		b.secs >= 2990 and b.secs <= 3001 and near_frac(b.b5, 0.35 * Pace.walk_ratio(0.3), 0.03)
	}
	List.all([1, 2, 3, 4, 5, 6], hike)
}

# A stand stays a stop whatever its elevation does: the climb_hike standing
# three minutes on the flat while its elevation drifts up 15 m, each sample
# straying 2 m either way, and standing a minute halfway up the climb,
# holds no more of either stand in its series than the seconds its closing
# step takes, and loses none of its moving seconds to it beyond them.
expect {
	stood = |seed, stand, drift, jitter| {
		r = climb_hike(seed, stand, drift, jitter)
		n = gps_read(r, r.alt, Sampled("Hike")).secs
		n >= 2980 and n <= 3010
	}
	List.all([1, 2, 3], |seed| stood(seed, { at: 600, secs: 180 }, 15.0, 2) and stood(seed, { at: 1500, secs: 60 }, 0.0, 0))
}

# An open-water swim recorded by a wrist's GPS, its fix lost for 2 to 15 s
# in every 30, holds its 5- and 20-minute bests and its NGP within 3% of
# the speed it was swum at. Read by a pool swim's rules it has no 20-minute
# best, every lost fix past the turn bound breaking it, and an NGP more
# than 30% fast; read by a run's, an NGP more than 15% fast.
expect {
	swum = |seed, cms| {
		r = Pace.gps_swim(seed, [{ secs: 2700, cms }])
		want = cms.to_f64() / 100.0
		b = gps_read(r, flat_of(r), Sampled("Swim"))
		pool = gps_read(r, flat_of(r), Lengths)
		run = gps_read(r, flat_of(r), Sampled("Run"))
		fast = |x, frac|
			match x {
				Ok(v) => v > want * frac
				Err(_) => Bool.False
			}
		near_frac(b.b5, want, 0.03) and near_frac(b.b20, want, 0.03) and near_frac(b.ngp, want, 0.03) and absent(pool.b20) and fast(pool.ngp, 1.3) and fast(run.ngp, 1.15)
	}
	swum(1, 100) and swum(2, 120) and swum(3, 140) and swum(4, 160)
}

# a fit reads only the durations core Fit.fit_secs names: a 15-minute best
# under the curve, a stretch of a 20-minute effort, moves neither CP nor W'
# and is not counted
expect {
	cp = |t| 20000.0 / t + 250.0
	three = [{ dur_s: 300.0, y: cp(300.0), qualified: Bool.True }, { dur_s: 600.0, y: cp(600.0), qualified: Bool.True }, { dur_s: 1200.0, y: cp(1200.0), qualified: Bool.True }]
	four = List.concat(three, [{ dur_s: 900.0, y: cp(1200.0), qualified: Bool.True }])
	a = Curves.gated_fit(three, |_, w| Fit.usable_power(w))
	b = Curves.gated_fit(four, |_, w| Fit.usable_power(w))
	b.status == "fitted" and b.available == 3 and b.qualified == 3 and (b.intercept - a.intercept).abs() < 0.001 and (b.slope - a.slope).abs() < 0.001
}

# ── race-distance bests ─────────────────────────────────────────────

# the fastest time over `metres` a run's recording holds, 0 with none
race_secs : { time : List(F64), dist : List(F64), alt : List(F64) }, F64 -> F64
race_secs = |r, metres|
	match Curves.race_best(r, metres, run_rules(r)) {
		Ok(b) => b.secs
		Err(_) => 0.0
	}

# a run of `legs` recorded by a phone or a watch that saves power, a point
# every ten to twenty seconds, on flat ground
power_saving_run : List({ secs : I64, v : F64 }) -> { time : List(F64), dist : List(F64), alt : List(F64) }
power_saving_run = |legs| {
	total = List.fold(legs, 0.I64, |a, l| a + l.secs)
	steps = List.join(List.repeat([17, 12, 13, 20, 15, 11, 18, 10, 19, 14, 16], 60))
	ts = List.append(List.keep_if(List.fold(steps, [0.I64], |acc, dt| List.append(acc, (List.last(acc) ?? 0) + dt)), |t| t < total), total)
	dist_at = |t| (List.fold(legs, { from: 0.I64, d: 0.0.F64 }, |acc, l| { from: acc.from + l.secs, d: acc.d + l.v * (I64.max(0, I64.min(t, acc.from + l.secs) - acc.from)).to_f64() })).d
	{ time: List.map(ts, |t| t.to_f64()), dist: List.map(ts, dist_at), alt: List.map(ts, |_| 0.0) }
}

# A steady run at 3 m/s covers 1 km in 333.3 s and 5 km in 1666.7 s, the
# end of each read between the samples either side of it, whether sampled
# every second or every 14 s; a run shorter than a distance holds no best
# over it
expect {
	near = |a, b| (a - b).abs() < 0.01
	one = spaced_run(1, [{ secs: 1800, v: 3.0 }])
	sparse = spaced_run(14, [{ secs: 1800, v: 3.0 }])
	near(race_secs(one, 1000.0), 1000.0 / 3.0) and near(race_secs(one, 5000.0), 5000.0 / 3.0)
		and near(race_secs(sparse, 1000.0), 1000.0 / 3.0) and near(race_secs(sparse, 5000.0), 5000.0 / 3.0)
		and race_secs(one, 10000.0) == 0.0
}

# A 5 km raced at 3.5 m/s inside a 40-minute run at 2.5, recorded every ten
# to twenty seconds: its best starts on a sample, so it reads within half
# of 1% of the 1428.6 s it was run in, where it was run
expect {
	r = power_saving_run([{ secs: 600, v: 2.5 }, { secs: 1429, v: 3.5 }, { secs: 600, v: 2.5 }])
	match Curves.race_best(r, 5000.0, run_rules(r)) {
		Ok(b) => (b.secs - 5000.0 / 3.5).abs() < 0.005 * 5000.0 / 3.5 and b.first_t >= 590 and b.last_t <= 2049
		Err(_) => Bool.False
	}
}

# two recordings joined by a gap of `gap_s` seconds and `gap_m` metres
# past the first's last sample, the second's first second inside it
race_join = |a, b, gap_s, gap_m| { time: List.concat(a.time, List.map(List.drop_first(b.time, 1), |t| t + (List.last(a.time) ?? 0.0) + gap_s)), dist: List.concat(a.dist, List.map(List.drop_first(b.dist, 1), |d| d + (List.last(a.dist) ?? 0.0) + gap_m)), alt: List.repeat(0.0, List.len(a.time) + List.len(b.time) - 1) }

# A pause is clock time: two 15-minute halves at 3 m/s with the recording
# paused 45 s between them, the athlete standing, hold a 5 km best 45 s
# slower than the running; a 10 km raced at 3.5 m/s whose watch paused
# itself for 15 s at halfway holds its 10 km, 15 s slower; and a 5 km
# whose watch paused 30 s on the start line holds the running's time
expect {
	half = spaced_run(1, [{ secs: 900, v: 3.0 }])
	paused = race_join(half, half, 45.0, 0.0)
	leg = spaced_run(1, [{ secs: 1430, v: 3.5 }])
	auto = race_join(leg, leg, 15.0, 0.0)
	start = race_join({ time: [0.0], dist: [0.0], alt: [0.0] }, spaced_run(1, [{ secs: 1700, v: 3.0 }]), 30.0, 0.0)
	near = |a, b| (a - b).abs() < 0.01
	near(race_secs(paused, 5000.0), 5000.0 / 3.0 + 45.0) and near(race_secs(auto, 10000.0), 10000.0 / 3.5 + 15.0) and near(race_secs(start, 5000.0), 5000.0 / 3.0)
}

# A fix lost in a tunnel is running: a minute without a sample at 3 m/s,
# the distance coming back 180 m on, keeps the 5 km that spans it at the
# running's time, and so does a fix lost while the samples went on, the
# distance standing for 12 s and then 39 m on in one second. Ground no
# pace explains is a jump: 900 m in two minutes without a sample at 3 m/s,
# under the record's speed, ends the stretch; and past three minutes only
# standing explains a step, so ten minutes that carried the athlete 1.8 km,
# 3 m/s like the running, end it, as ten minutes on a bus that carried her
# 3 km do
expect {
	half = spaced_run(1, [{ secs: 900, v: 3.0 }])
	tunnel = race_join(half, half, 59.0, 177.0)
	held = Iter.fold((901.I64..=912).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	lost = { time: List.concat(List.concat(half.time, held), List.map(List.drop_first(half.time, 1), |t| t + 912.0)), dist: List.concat(List.concat(half.dist, List.map(held, |_| 2700.0)), List.map(List.drop_first(half.dist, 1), |d| d + 2736.0)), alt: List.repeat(0.0, List.len(half.time) * 2 + 11) }
	jumped = race_join(half, half, 119.0, 897.0)
	drive = race_join(half, half, 599.0, 1797.0)
	short = spaced_run(1, [{ secs: 600, v: 2.5 }])
	bus = race_join(short, short, 600.0, 3000.0)
	near = |a, b| (a - b).abs() < 0.01
	near(race_secs(tunnel, 5000.0), 5000.0 / 3.0) and near(race_secs(lost, 5000.0), 5000.0 / 3.0)
		and race_secs(jumped, 5000.0) == 0.0 and near(race_secs(jumped, 1000.0), 1000.0 / 3.0)
		and race_secs(drive, 5000.0) == 0.0 and race_secs(bus, 5000.0) == 0.0
}

# A stop the recording kept is time on the clock: a minute standing at a
# light ten minutes into a 30-minute run at 3 m/s lies inside every 5 km
# it holds, and its best is a minute slower than the running
expect {
	a = spaced_run(1, [{ secs: 600, v: 3.0 }])
	b = spaced_run(1, [{ secs: 1200, v: 3.0 }])
	stood = Iter.fold((601.I64..=660).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	time = List.concat(List.concat(a.time, stood), List.map(List.drop_first(b.time, 1), |t| t + 660.0))
	dist = List.concat(List.concat(a.dist, List.map(stood, |_| 1800.0)), List.map(List.drop_first(b.dist, 1), |d| d + 1800.0))
	r = { time, dist, alt: List.map(time, |_| 0.0) }
	(race_secs(r, 5000.0) - (5000.0 / 3.0 + 60.0)).abs() < 0.01
}

# A long stop the recording kept is time on the clock too, however far
# apart its samples: four minutes standing halfway through a run at 3 m/s,
# recorded every 3 s and every 14 s, leave its 5 km four minutes slower
# than the running, though the first step after the stop gains more than a
# GPS step
expect {
	stopped = |every| {
		half = spaced_run(every, [{ secs: 840, v: 3.0 }])
		stood = Iter.fold((1.I64..=(240 // every)).iter(), [], |acc, i| List.append(acc, 840.0 + (i * every).to_f64()))
		back = List.last(stood) ?? 0.0
		time = List.concat(List.concat(half.time, stood), List.map(List.drop_first(half.time, 1), |t| t + back))
		dist = List.concat(List.concat(half.dist, List.map(stood, |_| 2520.0)), List.map(List.drop_first(half.dist, 1), |d| d + 2520.0))
		{ secs: race_secs({ time, dist, alt: List.map(time, |_| 0.0) }, 5000.0), want: 5000.0 / 3.0 + back - 840.0 }
	}
	List.all([3, 14], |every| ((stopped(every)).secs - (stopped(every)).want).abs() < 0.01)
}

# A GPS jump is no running: 200 m in one second ten minutes into a run at
# 3 m/s, which would carry it past 5 km, makes no 5 km best, and leaves
# the 1 km best the running's
expect {
	a = spaced_run(1, [{ secs: 600, v: 3.0 }])
	b = spaced_run(1, [{ secs: 1020, v: 3.0 }])
	r = { time: List.concat(a.time, List.map(List.drop_first(b.time, 1), |t| t + 600.0)), dist: List.concat(a.dist, List.map(List.drop_first(b.dist, 1), |d| d + 2000.0)), alt: List.repeat(0.0, List.len(a.time) + List.len(b.time) - 1) }
	race_secs(r, 5000.0) == 0.0 and (race_secs(r, 1000.0) - 1000.0 / 3.0).abs() < 0.01
}

# A road run on a phone's GPS, 7 m steps every one to three seconds with
# stops at lights, reads its 1 km best within 1% of the 333.3 s its
# running takes, on three sample draws
expect {
	near_run = |seed| {
		r = Pace.gps_run(seed, [{ secs: 3000, cms: 300 }], Pace.gps_stops)
		b = race_secs({ time: r.time, dist: r.dist, alt: List.map(r.time, |_| 0.0) }, 1000.0)
		b > 0.0 and (b - 1000.0 / 3.0).abs() < 0.01 * 1000.0 / 3.0
	}
	near_run(1) and near_run(7) and near_run(42)
}

# A GPS step not yet taken is ground being covered: a watch sampling every
# second that steps its distance 15 m every 5 s at 3 m/s holds each
# distance for four samples, and its 1 km best reads the 333.3 s run, not
# the 330.7 s from the last sample of one step to the next
expect {
	time = Iter.fold((0.I64..=1200).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	r = { time, dist: List.map(time, |t| (t / 5.0).floor_to_i64_try().ok_or(0).to_f64() * 15.0), alt: List.map(time, |_| 0.0) }
	(race_secs(r, 1000.0) - 1000.0 / 3.0).abs() < 0.0005 * 1000.0 / 3.0
}
