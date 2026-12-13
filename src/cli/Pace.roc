import Metrics
import core.Series
import core.Sports
Pace :: [].{
	# ── a recording read as speed ───────────────────────────────────────
	# Grade-adjusted running (Minetti), the gap and break bounds a pace stream
	# is read with, still stretches collapsed, and the 1 Hz speed series the
	# bests, the intervals and the load read. Pure: no I/O.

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
	grade_adjusted_speed_pairs = |time, dist, alt| grade_adjusted_speed_pairs_within(time, dist, alt, Metrics.max_fill_gap)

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

	# 1 Hz grade-adjusted speed stream from an aligned time/dist/alt triple
	# (Streams.dist_alt_time): resample dist & alt onto a 1 Hz base, THEN grade-adjust —
	# NGP's 30-sample window is 30 s only at 1 Hz. It reads every sample as recorded;
	# the stored pace numbers read pace_speed_1s, which collapses a GPS stream's
	# repeated distances before this runs.
	graded_speed_1s : List(F64), List(F64), List(F64) -> List({ t : I64, v : F64 })
	graded_speed_1s = |time, dist, alt| graded_speed_1s_within(time, dist, alt, Metrics.max_fill_gap)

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
	pace_fill_gap = |sport| if (Sports.canonical(sport) == "Swim") swim_length_gap_s else Metrics.max_fill_gap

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
	pace_break_s = |sport| if (Sports.canonical(sport) == "Swim") swim_turn_s + 1 else Metrics.max_sample_gap_s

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
	pace_still_s = |sport| if (Sports.canonical(sport) == "Swim") swim_turn_s else Metrics.max_fill_gap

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

	# ── GPS road-run fixtures, read by the expects of Curves, Intervals and WorkRest ──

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

	# A run as a phone's GPS records it: each moving second's speed from `legs`
	# (centimetres a second, for so many seconds), a sample every 1 to 3
	# seconds drawn from `seed`, the distance in whole steps of 7 m, and each
	# of `stops` standing still for its seconds before the moving second it
	# names, recorded (the distance repeating while the samples go on) or
	# paused (no sample inside it).
	gps_run : I64, List({ secs : I64, cms : I64 }), List({ at : I64, secs : I64, paused : Bool }) -> { time : List(F64), dist : List(F64) }
	gps_run = |seed, legs, stops| Pace.gps_record(seed, Pace.gps_seconds(legs), stops)
}

# ── tests ───────────────────────────────────────────────────────────

# grade-adjusted running (Minetti 2002): flat = 1.0x, +10% grade ~1.66x, -10% ~0.60x
expect (Pace.minetti_ratio(0.0) - 1.0).abs() < 0.001
expect (Pace.minetti_ratio(0.1) - 1.658).abs() < 0.01
expect (Pace.minetti_ratio(-0.1) - 0.598).abs() < 0.01
# gradient clamps to +/-45% (a cliff-like reading can't run away)
expect (Pace.minetti_ratio(2.0) - Pace.minetti_ratio(0.45)).abs() < 0.001
# flat course: grade-adjusted distance equals raw distance
expect (Pace.grade_adjusted_distance([0.0, 100.0, 200.0, 300.0], [10.0, 10.0, 10.0, 10.0]) - 300.0).abs() < 0.01
# steady 10% climb inflates distance by ~1.66 per segment (100m*1.658*2)
expect (Pace.grade_adjusted_distance([0.0, 100.0, 200.0], [0.0, 10.0, 20.0]) - 331.6).abs() < 0.5
# descent discounts it (100m*0.598*2)
expect (Pace.grade_adjusted_distance([0.0, 100.0, 200.0], [0.0, -10.0, -20.0]) - 119.5).abs() < 0.5
# a pause (no delta-distance) contributes nothing; too few samples -> 0
expect (Pace.grade_adjusted_distance([0.0, 100.0, 100.0, 200.0], [0.0, 0.0, 0.0, 0.0]) - 200.0).abs() < 0.01
expect (Pace.grade_adjusted_distance([42.0], [1.0]) - 0.0).abs() < 0.001
# a backwards GPS blip in cumulative distance doesn't inflate the total (jitter ignored)
expect (Pace.grade_adjusted_distance([0.0, 100.0, 50.0, 200.0], [0.0, 0.0, 0.0, 0.0]) - 200.0).abs() < 0.01

# ── pace engine: rTSS/sTSS in speed units (reuses NP + tss_from_power) ──
# 5:00/km -> 3.333 m/s; non-positive pace -> 0
expect (Pace.pace_to_speed(300.0) - 3.3333).abs() < 0.001
expect Pace.pace_to_speed(0.0) == 0.0

# flat run at 3 m/s (1 Hz): grade-adjusted speed == raw speed (minetti(0)=1)
expect {
	s = Pace.grade_adjusted_speeds([0.0, 1.0, 2.0], [0.0, 3.0, 6.0], [10.0, 10.0, 10.0])
	List.len(s) == 2 and (List.first(s).ok_or(0.0) - 3.0).abs() < 0.001
}

# +10% grade inflates the equivalent speed by minetti(0.1) ~= 1.658
expect {
	s = Pace.grade_adjusted_speeds([0.0, 1.0], [0.0, 10.0], [0.0, 1.0])
	(List.first(s).ok_or(0.0) - (10.0 * 1.658)).abs() < 0.05
}

# stopped/jitter samples (no time or distance advance) are skipped
expect List.len(Pace.grade_adjusted_speeds([0.0, 1.0, 1.0, 2.0], [0.0, 3.0, 3.0, 6.0], [0.0, 0.0, 0.0, 0.0])) == 2

# a STOP (distance flat while time advances) must NOT deflate the next speed:
# stationary for 0-2 s then 5 m in the 3rd second => one 5.0 m/s sample, not 1.67
expect {
	s = Pace.grade_adjusted_speeds([0.0, 1.0, 2.0, 3.0], [0.0, 0.0, 0.0, 5.0], [0.0, 0.0, 0.0, 0.0])
	List.len(s) == 1 and (List.first(s).ok_or(0.0) - 5.0).abs() < 0.001
}
expect List.len(Pace.grade_adjusted_speeds([], [], [])) == 0

# graded_speed_1s across a dropout LONGER than max_fill_gap: 60 s at 4 m/s, a 61 s GPS
# dropout while still running, then more. The gap is deliberately not filled, but each
# pair keeps its REAL elapsed second, so dt is 61 and the speed stays ~4. Using the list
# INDEX as time would divide 244 m by dt = 1 and emit a 244 m/s sample.
expect {
	ramp = |n, step, base| List.map_with_index(List.repeat(0.0, n), |_, i| base + (i).to_f64() * step)
	time = List.concat(ramp(60, 1.0, 0.0), ramp(60, 1.0, 120.0))
	dist = List.concat(ramp(60, 4.0, 0.0), ramp(60, 4.0, 480.0))
	gas = Pace.graded_speed_1s(time, dist, List.repeat(0.0, 120))
	# 59 intervals either side of the dropout, and NOTHING for the dropout itself: the
	# 61 s hole is unrecorded time, so the stream reports no data rather than inventing
	# an average that NP would then weight as a single second.
	List.all(gas, |p| p.v > 3.5 and p.v < 4.5) and List.len(gas) == 118
}

# only the swim family takes the length and turn bounds; every other sport keeps
# the 1 Hz fill bound, the 30 s break, and a still stretch up to the fill bound
expect Pace.pace_fill_gap("Swim") == 120 and Pace.pace_fill_gap("OpenWaterSwim") == 120 and Pace.pace_fill_gap("Run") == Metrics.max_fill_gap and Pace.pace_fill_gap("Rowing") == Metrics.max_fill_gap and Pace.pace_break_s("Swim") == 6 and Pace.pace_break_s("OpenWaterSwim") == 6 and Pace.pace_break_s("Run") == Metrics.max_sample_gap_s and Pace.pace_still_s("Swim") == 5 and Pace.pace_still_s("OpenWaterSwim") == 5 and Pace.pace_still_s("Run") == Metrics.max_fill_gap and Pace.pace_still_s("Rowing") == Metrics.max_fill_gap

# A stretch without distance gained keeps only its first sample when the
# next gain comes within the bound, and every sample when it does not: two
# seconds of a repeated 7 m step are one move, twenty are a stop.
expect {
	c = Pace.collapse_still([0.0, 2.0, 3.0, 5.0, 6.0, 26.0, 28.0], [0.0, 7.0, 7.0, 14.0, 14.0, 14.0, 21.0], List.repeat(0.0, 7), 10)
	c.time == [0.0, 2.0, 5.0, 6.0, 26.0, 28.0] and c.dist == [0.0, 7.0, 14.0, 14.0, 14.0, 21.0]
}

# The road run's recording carries a GPS stream's noise: samples 1 to 3
# seconds apart except across a paused stop, every distance a whole number
# of 7 m steps, and between a fifth and two fifths of the samples repeating
# the distance before them on an easy run.
expect {
	run = Pace.gps_record(1, Pace.gps_rough(Pace.gps_seconds([{ secs: 3600, cms: 245 }])), Pace.gps_stops)
	gaps = List.map2(List.drop_last(run.time, 1), List.drop_first(run.time, 1), |a, b| b - a)
	paused = List.len(List.keep_if(Pace.gps_stops, |s| s.paused))
	spaced = List.len(List.keep_if(gaps, |g| g < 1.0 or g > 3.0)) == paused
	stepped = List.all(
		run.dist,
		|d| {
			m = d.round_to_i64_try().ok_or(-1)
			m.to_f64() == d and m % 7 == 0
		},
	)
	still = Pace.gps_record(1, Pace.gps_seconds([{ secs: 3600, cms: 245 }]), []).dist
	repeats = List.len(List.keep_if(List.map2(List.drop_last(still, 1), List.drop_first(still, 1), |a, b| b == a), |r| r)).to_f64() / (List.len(still) - 1).to_f64()
	spaced and stepped and repeats > 0.2 and repeats < 0.4
}
