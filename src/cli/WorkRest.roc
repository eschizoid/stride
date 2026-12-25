import core.Cadence
import core.Laps
import core.Series
import core.Sports
import core.WorkShare
import Curves
import Intervals
import Metrics
import Pace

# ── a session read as working and resting stretches (pure) ──────────
#
# A session in any sport mixes working and resting: a run/walk's running
# minutes and walk breaks, an erg's strokes and pauses, a swim's lengths
# and rests at the wall, a ride's pedalling and coasting. This reader splits
# one session's recording into those stretches, second by second, and
# reports how much of it was work, the working stretches' speed, watts and
# heart rate, and its longest continuous working stretch.
#
# Each sport is read from one signal, chosen in a fixed order and named on
# the reading (`basis`):
#
#   run, trail run   cadence when recorded, else speed from the distance
#   erg, row         stroke rate when recorded, else an erg's distance
#   swim             laps that mark a rest (Laps.marks_rest), else distance:
#                    a pool swim's per-length stream, or an open-water
#                    swim's GPS distance (Pace.recorded)
#   ride             measured watts when recorded, else cadence
#   walk, hike       speed from the distance, moving against stopped
#
# Every other sport, and a session without its sport's signal, has no
# reading and carries the reason (`reason`).
#
# Open water, walks and hikes. An open-water swim's distance is a wrist
# GPS's, holding while the fix is lost under water and jumping on at the
# next, and a walk's or a hike's moves a GPS step at a time, the slower the
# longer between steps. Both are read the way their stored pace numbers
# read them (Pace.pace_still, `Covered` and `Climbed`): a stretch without
# distance gained whose closing gain, at the pace around it, leaves more
# than the fill bound unaccounted for is a stop, and any other is motion.
# The pace around it is the recording's median speed, and on a walk's or a
# hike's climb the climb's own (Pace.climb_speed). A stop is rest. An
# open-water swim's second is work while it gains distance; a walk's while
# it moves at stop_speed or more, the speed under which a second on foot
# is standing, or beside a climb while its speed graded by the climb's
# cost reaches it (walk_seconds). Every stop that rule finds stands as a
# rest: it is longer than the fill bound, so the shortest resting stretch
# these readings keep is one second past it.
#
# Sparse recordings. Garmin's Smart recording "records key points where you
# change direction, pace, or heart rate" where Every Second "records points
# every second" (Forerunner 230 owner's manual, System Settings, Data
# Recording Settings), so the interval between two samples of a Smart
# recording is a stretch in which nothing changed, and a 1 Hz recording's
# interval past a few seconds is a dropout or a pause. The reader takes the
# gap a recording bridges from its own spacing: twice its median sample
# interval, at least Metrics.max_fill_gap (the 1 Hz streams' fill bound)
# and at most Metrics.max_sample_gap_s (the longest gap stride credits as
# training time anywhere). Twice the median is a labelled best
# approximation (ADR 0026): no device documentation states how far apart a
# Smart recording's samples may fall. A pool swim's stream steps by a
# length, so a swim read from its stream bridges Pace.swim_length_gap_s.
# A longer gap is a pause, neither working nor resting, and it ends a
# continuous stretch. Inside a bridged gap each second carries the value
# recorded at its start for an instantaneous signal (cadence, watts, heart
# rate) and the gap's own distance over its seconds for distance
# (Series.resample_1s_pairs_within): nothing the device did not record.
#
# Run against walk. Strava's API sends a run's cadence as strides a minute,
# one foot's steps, half the steps a minute its app shows (Strava's
# developer community answer on API cadence). Brisk walking reaches 130
# steps a minute at 6 METs (Tudor-Locke et al. 2019, CADENCE-Adults, Int J
# Behav Nutr Phys Act 16:8), so a second at 70 strides (140 steps) a minute
# or more is running. Without cadence, a run's speed decides: the preferred
# walk-to-run transition sits near 2 m/s (Hreljac 1993, Med Sci Sports
# Exerc 25(10):1158), and mean comfortable walking speed is 0.94 m/s in the
# slowest adult group, women aged 80 to 99 (Bohannon and Andrews 2011,
# Physiotherapy 97(3):182), so about half that, 0.5 m/s, divides walking
# from standing. Both boundaries are labelled best approximations: a slow
# jog can sit under 2 m/s and a race walk over 140 steps.
#
# Short stretches. GPS speed jumps for a second or two, a turn slows a run
# for a few, a coasting pedal stroke or a missed erg stroke reads as a
# pause. A stretch shorter than `min_stretch_s` joins a neighbour (see
# `settled`). A run read by its speed is read on its speed smoothed over
# a few seconds, with a watch's GPS steps bridged (`run_seconds`); each
# stretch is then judged on its own mean speed, and one within a GPS
# step's error of the boundary joins the neighbour whose speed it is
# nearer. A swim's turn is the exception the engine already draws
# (Pace.swim_turn_s): a rest of up to that long inside a swim read from
# its stream is a turn, and its lengths are kept whatever their length. A
# swim read from its laps takes them as the device marked them.
WorkRest :: [].{
	# One session's recording as the reader takes it: its sport, whether it
	# was an erg row, where its stored route stands (which tells an
	# open-water swim from a pool swim, Pace.recorded), its laps, the
	# stream's time samples, and each signal as (elapsed second, value)
	# pairs with null samples dropped. `watts` holds measured watts only,
	# `hr` in-band heart rate only; `alt` is the altitude stream, which
	# only a walk's or a hike's reading reads.
	Recording : { sport : Str, erg : Bool, route : [Positions, NoPositions, NotStored], laps : List(Laps.Lap), time : List(F64), dist : List({ t : I64, v : F64 }), alt : List({ t : I64, v : F64 }), cadence : List({ t : I64, v : F64 }), watts : List({ t : I64, v : F64 }), hr : List({ t : I64, v : F64 }) }

	Basis : [RunCadence, RunSpeed, StrokeRate, Flywheel, SwimLaps, SwimStream, SwimGps, PedalWatts, PedalCadence, Moving]

	# One stretch: whether it was work, whether it follows the stretch before
	# it without a pause, its seconds on the session's clock as (start, end],
	# its seconds counted, those of them working, those of them walked (a
	# run's resting seconds on the move), and the sums its means are read
	# from: distance over the seconds that carry it, heart rate and watts
	# likewise.
	Stretch : { working : Bool, joined : Bool, start_s : I64, end_s : I64, secs : I64, work_n : I64, walked_s : I64, dist : F64, dist_n : I64, hr_sum : F64, hr_n : I64, w_sum : F64, w_n : I64 }

	# The reading. `basis` is "" when there is none, and `reason` then says
	# why: "not_read" (a sport this reader does not read), "no_streams" (no
	# stream stored), "no_signal" (no stream of the signal its sport is read
	# by), "too_sparse" (the recording's median interval is longer than the
	# longest gap it may bridge, so most of it is unrecorded). The speed is
	# the working stretches' distance over their seconds, known when
	# distance covers at least half the working seconds, a treadmill's belt
	# and an indoor ride's virtual speed included, as the session's own
	# record of itself; the watts and heart rate are their means over the
	# working seconds, each known when it covers at least half of them.
	Reading : { basis : Str, reason : Str, bound_s : I64, spacing_s : I64, share_known : Bool, err_s : I64, longest_err_s : I64, working_s : I64, resting_s : I64, longest_s : I64, speed : F64, speed_known : Bool, watts : F64, watts_known : Bool, hr : F64, hr_known : Bool, run_walk : Bool, stretches : List(Stretch) }

	# strides a minute at and above which a run's second is running
	run_cadence_min : F64
	run_cadence_min = 70.0

	# m/s at and above which a run's second is running, read by speed
	run_speed_min : F64
	run_speed_min = 2.0

	# m/s under which a second on foot is standing, not walking
	stop_speed : F64
	stop_speed = 0.5

	# The speeds between which walking and jogging overlap: a beginner jogs
	# as slowly as 1.7 m/s and a brisk walk reaches 2.3 m/s, so a run read
	# by its speed alone, at one pace inside this band, cannot be placed.
	# A labelled best approximation (ADR 0026).
	line_band_lo : F64
	line_band_lo = 1.7

	line_band_hi : F64
	line_band_hi = 2.3

	# the width of the speed bins a run's speeds are tallied in
	bin_mps : F64
	bin_mps = 0.05

	# The speed a run read by speed alone splits at, from the run's own
	# seconds on the move. A run/walk's speeds fall in two modes, and when
	# they do the split is the athlete's own: the two classes that best
	# separate the speeds (Otsu's method over a tally of them), taken when
	# Ashman's D of the two exceeds 2, the separation at which a mixture of
	# two normal distributions is called bimodal (Ashman, Bird and Zepf 1994,
	# Astron J 108:2348), the slower is under run_speed_min and the faster
	# at line_band_lo or over. Otherwise the run is at one pace: over the
	# band it runs and under it walks, at run_speed_min, and inside it the
	# speed cannot say (Unsure). The use of the athlete's own split is a
	# labelled best approximation (ADR 0026).
	speed_line : List(F64) -> [Line(F64), Unsure]
	speed_line = |speeds| {
		moving = List.keep_if(speeds, |v| v >= stop_speed)
		zero = { n: 0.0.F64, s: 0.0.F64, q: 0.0.F64 }
		add = |a, v| { n: a.n + 1.0, s: a.s + v, q: a.q + v * v }
		bin = |v| (v / bin_mps).round_to_i64_try().ok_or(0)
		tally = List.fold(moving, Dict.empty(), |d, v| Dict.insert(d, bin(v), add(Dict.get(d, bin(v)).ok_or(zero), v)))
		total = List.fold(moving, zero, add)
		top = List.fold(moving, 0.I64, |m, v| I64.max(m, bin(v)))
		split = Iter.fold(
			(0.I64..<top).iter(),
			{ score: -1.0.F64, cut: 0.I64, lo: zero, run: zero },
			|acc, k| {
				c = Dict.get(tally, k).ok_or(zero)
				lo = { n: acc.run.n + c.n, s: acc.run.s + c.s, q: acc.run.q + c.q }
				hi = { n: total.n - lo.n, s: total.s - lo.s, q: total.q - lo.q }
				gap = if (lo.n > 0.0 and hi.n > 0.0) hi.s / hi.n - lo.s / lo.n else 0.0
				score = lo.n * hi.n * gap * gap
				if (score > acc.score) { score, cut: k, lo, run: lo } else { ..acc, run: lo }
			},
		)
		lo = split.lo
		hi = { n: total.n - lo.n, s: total.s - lo.s, q: total.q - lo.q }
		mean = |a| if (a.n > 0.0) a.s / a.n else 0.0
		variance = |a| if (a.n > 0.0) a.q / a.n - mean(a) * mean(a) else 0.0
		gap = mean(hi) - mean(lo)
		# Ashman's D > 2, squared: 2 gap^2 / (var_lo + var_hi) > 4
		bimodal = lo.n > 0.0 and hi.n > 0.0 and gap * gap > 2.0 * (variance(lo) + variance(hi))
		if bimodal and mean(lo) < run_speed_min and mean(hi) >= line_band_lo {
			Line((I64.to_f64(split.cut) + 0.5) * bin_mps)
		} else if total.n == 0.0 or mean(total) >= line_band_hi or mean(total) < line_band_lo {
			Line(run_speed_min)
		} else {
			Unsure
		}
	}

	# Seconds either side of a second that its smoothed speed reads, an
	# 11-second window: long enough that a GPS step's second or two above or
	# below the boundary does not split a stretch at every step, short
	# enough that a stretch's edge moves by a second or two, not by the
	# window.
	smooth_half_s : U64
	smooth_half_s = 5

	# How far a watch's GPS moves its distance at a time (Pace.gps_step_m).
	# Over a block of W seconds one step moves its mean speed by
	# gps_step_m / W, so a block reads as walking only when its mean speed
	# sits that far under the running boundary.
	gps_step_m : F64
	gps_step_m = Pace.gps_step_m

	# the shortest stretch that stands as its own
	min_stretch_s : I64
	min_stretch_s = 15

	basis_name : Basis -> Str
	basis_name = |b|
		match b {
			RunCadence => "cadence"
			RunSpeed => "speed"
			StrokeRate => "stroke_rate"
			Flywheel => "distance"
			SwimLaps => "laps"
			SwimStream => "stream"
			SwimGps => "gps"
			PedalWatts => "power"
			PedalCadence => "cadence"
			Moving => "moving"
		}

	# the signal a session is read by, or why it has none
	basis_of : Recording -> Try(Basis, [NotRead, NoSignal])
	basis_of = |r| {
		sport = Sports.canonical(r.sport)
		carries = |xs| List.any(xs, |p| p.v > 0.0)
		open_water = match Pace.recorded(r.sport, r.route) {
			Sampled(_) => Bool.True
			Lengths => Bool.False
		}
		if sport == "Run" {
			if (carries(r.cadence)) Ok(RunCadence) else if (carries(r.dist)) Ok(RunSpeed) else Err(NoSignal)
		} else if sport == "Rowing" {
			if (carries(r.cadence)) Ok(StrokeRate) else if (r.erg and carries(r.dist)) Ok(Flywheel) else Err(NoSignal)
		} else if sport == "Swim" {
			if (Laps.marks_rest(r.laps)) Ok(SwimLaps) else if (carries(r.dist)) Ok(if (open_water) SwimGps else SwimStream) else Err(NoSignal)
		} else if List.contains(Sports.cycling_types, r.sport) {
			if (carries(r.watts)) Ok(PedalWatts) else if (carries(r.cadence)) Ok(PedalCadence) else Err(NoSignal)
		} else if sport == "Walk" {
			if (carries(r.dist)) Ok(Moving) else Err(NoSignal)
		} else {
			Err(NotRead)
		}
	}

	# a recording's median sample interval and the gap it bridges
	# (core Series)
	median_spacing : List(F64) -> I64
	median_spacing = Series.median_spacing

	recording_bound : List(F64) -> I64
	recording_bound = Series.recording_bound

	bound_of : Basis, List(F64) -> I64
	bound_of = |b, time|
		match b {
			SwimStream => Pace.swim_length_gap_s
			_ => recording_bound(time)
		}

	# Each second (t - 1, t] of a held signal, between two points of its
	# 1 Hz resampling, carrying the value recorded at its start.
	held_seconds : List({ t : I64, v : F64 }), I64 -> List({ t : I64, v : F64 })
	held_seconds = |pairs, bound| {
		ones = Series.resample_1s_pairs_within(pairs, Hold, bound)
		List.keep_oks(List.map2(List.drop_last(ones, 1), List.drop_first(ones, 1), |a, b| { a, b }), |p| if (p.b.t - p.a.t == 1) Ok({ t: p.b.t, v: p.a.v }) else Err(Gap))
	}

	# Each second (t - 1, t] of a distance stream, carrying the metres it
	# gained: a bridged gap's distance spread over its seconds.
	speed_seconds : List({ t : I64, v : F64 }), I64 -> List({ t : I64, v : F64 })
	speed_seconds = |pairs, bound| {
		ones = Series.resample_1s_pairs_within(pairs, Interpolate, bound)
		List.keep_oks(List.map2(List.drop_last(ones, 1), List.drop_first(ones, 1), |a, b| { a, b }), |p| if (p.b.t - p.a.t == 1) Ok({ t: p.b.t, v: (p.b.v - p.a.v).max(0.0) }) else Err(Gap))
	}

	# A run's seconds by its distance, a GPS stream's repeated distances
	# bridged as the stored pace numbers bridge them (Pace.collapse_still
	# up to the 1 Hz fill bound): a watch moves its distance metres at a time,
	# so a sample before the next step repeats the last distance, and read
	# as recorded a walk would show seconds standing and seconds running.
	run_seconds : List({ t : I64, v : F64 }), I64 -> List({ t : I64, v : F64 })
	run_seconds = |dist, bound| {
		collapsed = Pace.collapse_still(List.map(dist, |p| I64.to_f64(p.t)), List.map(dist, |p| p.v), List.map(dist, |_| 0.0), Within(Metrics.max_fill_gap))
		speed_seconds(List.map2(collapsed.time, collapsed.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), v: d }), bound)
	}

	# An open-water swim's or a walk's seconds by its distance, each stretch
	# without distance gained read as its stored pace numbers read it
	# (Pace.collapse_still, `Covered` for a swim and `Climbed` for a walk,
	# over the altitude at each distance sample): one its closing gain
	# accounts for is motion, its gain spread over it, and any other a stop,
	# its seconds without distance.
	covered_seconds : List({ t : I64, v : F64 }), List(F64), I64, Pace.Still -> List({ t : I64, v : F64 })
	covered_seconds = |dist, alt, bound, rule| {
		collapsed = Pace.collapse_still(List.map(dist, |p| I64.to_f64(p.t)), List.map(dist, |p| p.v), alt, rule)
		speed_seconds(List.map2(collapsed.time, collapsed.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), v: d }), bound)
	}

	# A walk's altitude at each of its distance samples: the altitude
	# recorded at that second, else the last recorded before it, else the
	# first recorded; flat with none.
	walk_alt : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }) -> List(F64)
	walk_alt = |dist, alt| {
		by_t = to_dict(alt)
		first = List.first(alt).map_ok(|p| p.v).ok_or(0.0)
		(
			List.fold(
				dist,
				{ out: [], last: first },
				|acc, p| {
					v = Dict.get(by_t, p.t).ok_or(acc.last)
					{ out: List.append(acc.out, v), last: v }
				},
			)
		).out
	}

	# A walk's or a hike's seconds, each as working or not. A second on
	# foot is walking at stop_speed or more (Bohannon and Andrews, above),
	# a speed on the flat. Beside a climb a second is walking when its
	# flat-equivalent speed, its speed graded by the climb's cost
	# (Pace.walk_ratio at Pace.climb_grade, the climb's grade over its
	# flank rather than the second's own, which a step of a phone's
	# elevation swings far either way), reaches stop_speed, so a steep slow
	# climb is walked however slowly its distance moves. A second without
	# distance is standing wherever it lies.
	walk_seconds : Recording, I64 -> List({ t : I64, working : Bool, walked : Bool })
	walk_seconds = |r, bound| {
		alt = walk_alt(r.dist, r.alt)
		time = List.map(r.dist, |p| I64.to_f64(p.t))
		dist = List.map(r.dist, |p| p.v)
		collapsed = Pace.collapse_still(time, dist, alt, Climbed)
		ts = List.map(r.dist, |p| p.t)
		grades = Pace.climb_grade(time, dist, alt)
		pairs = List.map2(List.map2(List.drop_last(ts, 1), List.drop_first(ts, 1), |a, z| { a, z }), List.map2(List.drop_last(grades, 1), List.drop_first(grades, 1), |x, y| x.max(y)), |p, g| { a: p.a, z: p.z, g })
		climbing = List.fold(pairs, Dict.empty(), |d, p| if (p.g <= 0.0 or p.z - p.a <= 0 or p.z - p.a > bound) d else Iter.fold((p.a + 1..=p.z).iter(), d, |dd, s| Dict.insert(dd, s, Pace.walk_ratio(p.g))))
		cost = |t| Dict.get(climbing, t).ok_or(1.0)
		List.map(speed_seconds(List.map2(collapsed.time, collapsed.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), v: d }), bound), |s| { t: s.t, working: s.v >= stop_speed or s.v * cost(s.t) >= stop_speed, walked: False })
	}

	# A swim's seconds from its laps (Laps.spans): an interval lap's at its
	# distance over its elapsed seconds, a rest lap's at none.
	lap_seconds : List(Laps.Lap) -> List({ t : I64, v : F64, working : Bool })
	lap_seconds = |laps|
		List.fold(
			Laps.spans(laps),
			[],
			|out, s| {
				rest = Laps.is_rest(s.lap)
				v = if (rest or s.lap.elapsed_s <= 0) 0.0 else s.lap.distance_m / I64.to_f64(s.lap.elapsed_s)
				Iter.fold((s.start_s + 1..=s.end_s).iter(), out, |o, t| List.append(o, { t, v, working: !rest }))
			},
		)

	# Each second's speed as the mean over the seconds within smooth_half_s
	# of it, never across a pause. Inside a continuous run of seconds the
	# clock steps by one, so an index's distance from its run's ends is its
	# second's distance from theirs.
	smoothed : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	smoothed = |secs| {
		prefix = Intervals.prefix_sums(List.map(secs, |s| s.v))
		# the first second of each second's run, and each run's last second
		firsts = (
			List.fold(
				secs,
				{ out: [], first: 0.I64, prev: 0.I64, started: False },
				|acc, s| {
					first = if (!acc.started or s.t - acc.prev != 1) s.t else acc.first
					{ out: List.append(acc.out, first), first, prev: s.t, started: True }
				},
			)
		).out
		lasts = List.fold(List.map2(firsts, secs, |f, s| { f, t: s.t }), Dict.empty(), |d, p| Dict.insert(d, p.f, p.t))
		List.map_with_index(
			secs,
			|s, i| {
				first = List.get(firsts, i).ok_or(s.t)
				last = Dict.get(lasts, first).ok_or(s.t)
				st = i - (s.t - first).to_u64_wrap()
				en = i + (last - s.t).to_u64_wrap()
				lo = if (i >= st + smooth_half_s) i - smooth_half_s else st
				hi = if (i + smooth_half_s <= en) i + smooth_half_s else en
				{ t: s.t, v: Intervals.range_mean(prefix, lo, hi + 1) }
			},
		)
	}

	# One classified second: whether it was work, whether it was walked (on
	# the move while resting), and the values it carries.
	Second : { t : I64, working : Bool, walked : Bool }

	# the seconds of the basis signal, each classified. `line` is the speed
	# a run read by speed runs at and over (speed_line). A ride's second is
	# work while pedalling, and while coasting on the move as well: a
	# descent's freewheeling is riding, and only a stop is rest.
	classified : Basis, Recording, I64, F64 -> List(Second)
	classified = |b, r, bound, line| {
		moving = to_dict(speed_seconds(r.dist, bound))
		rolling = |t| Dict.get(moving, t).map_ok(|v| v >= stop_speed).ok_or(Bool.False)
		match b {
			RunCadence =>
				List.map(held_seconds(r.cadence, bound), |s| { t: s.t, working: s.v >= run_cadence_min, walked: s.v > 0.0 and s.v < run_cadence_min })
			RunSpeed => {
				# working by the smoothed speed, walked by the second's own, so
				# a stop smoothed with the running either side of it is never
				# read as walking
				raw = run_seconds(r.dist, bound)
				List.map2(raw, smoothed(raw), |a, s| { t: s.t, working: s.v >= line, walked: a.v >= stop_speed and a.v < line })
			}
			StrokeRate =>
				List.map(held_seconds(r.cadence, bound), |s| { t: s.t, working: s.v > 0.0, walked: False })
			PedalCadence =>
				List.map(held_seconds(r.cadence, bound), |s| { t: s.t, working: s.v > 0.0 or rolling(s.t), walked: False })
			PedalWatts =>
				List.map(held_seconds(r.watts, bound), |s| { t: s.t, working: s.v > 0.0 or rolling(s.t), walked: False })
			Flywheel | SwimStream =>
				List.map(speed_seconds(r.dist, bound), |s| { t: s.t, working: s.v > 0.0, walked: False })
			SwimGps =>
				List.map(covered_seconds(r.dist, List.map(r.dist, |_| 0.0), bound, Covered), |s| { t: s.t, working: s.v > 0.0, walked: False })
			Moving =>
				walk_seconds(r, bound)
			SwimLaps =>
				List.map(lap_seconds(r.laps), |s| { t: s.t, working: s.working, walked: False })
		}
	}

	# the shortest working and resting stretch that stands as its own
	min_stretches : Basis -> { work : I64, rest : I64 }
	min_stretches = |b|
		match b {
			SwimLaps => { work: 0, rest: 0 }
			SwimStream => { work: 0, rest: Pace.swim_turn_s + 1 }
			SwimGps | Moving => { work: min_stretch_s, rest: Metrics.max_fill_gap + 1 }
			_ => { work: min_stretch_s, rest: min_stretch_s }
		}

	to_dict : List({ t : I64, v : F64 }) -> Dict(I64, F64)
	to_dict = |secs| List.fold(secs, Dict.empty(), |d, s| Dict.insert(d, s.t, s.v))

	# Consecutive seconds of one kind (working, walked, or still) as
	# stretches, each carrying the sums its means are read from. A second
	# that does not follow the one before it starts a stretch that is not
	# joined.
	stretches_of : List(Second), Dict(I64, F64), Dict(I64, F64), Dict(I64, F64) -> List(Stretch)
	stretches_of = |secs, speed, hr, watts| {
		walked = List.fold(
			secs,
			{ out: [], cur: Err(NoStretch) },
			|acc, s| {
				sp = Dict.get(speed, s.t)
				h = Dict.get(hr, s.t)
				w = Dict.get(watts, s.t)
				one = {
					working: s.working,
					joined: False,
					start_s: s.t - 1,
					end_s: s.t,
					secs: 1,
					work_n: if (s.working) 1 else 0,
					walked_s: if (s.walked) 1 else 0,
					dist: sp.ok_or(0.0),
					dist_n: if (sp.is_ok()) 1 else 0,
					hr_sum: h.ok_or(0.0),
					hr_n: if (h.is_ok()) 1 else 0,
					w_sum: w.ok_or(0.0),
					w_n: if (w.is_ok()) 1 else 0,
				}
				match acc.cur {
					Err(_) => { out: acc.out, cur: Ok(one) }
					Ok(c) =>
						if c.end_s == s.t - 1 and c.working == s.working and (c.walked_s > 0) == s.walked {
							{ out: acc.out, cur: Ok(merge(c, one)) }
						} else {
							{ out: List.append(acc.out, c), cur: Ok({ ..one, joined: c.end_s == s.t - 1 }) }
						}
				}
			},
		)
		match walked.cur {
			Ok(c) => List.append(walked.out, c)
			Err(_) => walked.out
		}
	}

	# two stretches as one, keeping the first's kind and joining
	merge : Stretch, Stretch -> Stretch
	merge = |a, b| {
		working: a.working,
		joined: a.joined,
		start_s: a.start_s,
		end_s: b.end_s,
		secs: a.secs + b.secs,
		work_n: a.work_n + b.work_n,
		walked_s: a.walked_s + b.walked_s,
		dist: a.dist + b.dist,
		dist_n: a.dist_n + b.dist_n,
		hr_sum: a.hr_sum + b.hr_sum,
		hr_n: a.hr_n + b.hr_n,
		w_sum: a.w_sum + b.w_sum,
		w_n: a.w_n + b.w_n,
	}

	# Short stretches settled into their neighbours (see header): each run
	# of short moving stretches, or of short still ones, without a pause
	# between them is one block, so a stop is never averaged into the
	# running beside it. A short block takes the kind of the stretch before
	# it, or after a pause or at a recording's start the kind of the one
	# after it. When `by_mean`, every other block is work or rest by its own
	# mean speed, and one within a GPS step over its length (gps_step_m) of
	# the running boundary joins the neighbour whose speed it is nearer;
	# otherwise a long block keeps its kind and a block of short ones takes
	# the majority of its seconds. Neighbours of one kind are then one
	# stretch.
	settled : List(Stretch), { work : I64, rest : I64 }, Bool, F64 -> List(Stretch)
	settled = |pieces, mins, by_mean, line| {
		short = |s| s.secs < (if (s.working) mins.work else mins.rest)
		shortest = I64.max(mins.work, mins.rest)
		blocks = List.fold(
			pieces,
			[],
			|out, p|
				match List.last(out) {
					Ok(last) if p.joined and short(p) and last.mixed and still(p) == still(last.s) => List.append(List.drop_last(out, 1), { s: merge(last.s, p), mixed: True })
					_ => List.append(out, { s: p, mixed: short(p) })
				},
		)
		# a block's own kind: by speed, Err when its mean sits within one GPS
		# step over its length of the running boundary, so it cannot say
		clear = |s|
			if by_mean {
				m = mean_speed(s)
				u = gps_step_m / I64.to_f64(s.secs)
				if (m >= line + u) Ok(Bool.True) else if (m < line - u) Ok(Bool.False) else Err(Unclear)
			} else {
				Ok(s.work_n * 2 > s.secs)
			}
		labelled = List.fold_with_index(
			blocks,
			[],
			|out, b, i| {
				before = if (b.s.joined) List.last(out) else Err(ListWasEmpty)
				after = match List.get(blocks, i + 1) {
					Ok(next) if next.s.joined and !(next.mixed) => Ok(next.s)
					_ => Err(OutOfBounds)
				}
				# a short moving block joins a moving neighbour before a still
				# one, so the running after a stop is never read as the stop
				moving_first = |n| !(still(b.s)) and still(n)
				# an unclear block joins the neighbour whose speed it is nearer
				nearer = |p, n| (mean_speed(b.s) - mean_speed(p)).abs() <= (mean_speed(b.s) - mean_speed(n)).abs()
				working =
					if !(b.mixed) and !(by_mean) {
						b.s.working
					} else if !(b.mixed) or b.s.secs >= shortest {
						match (clear(b.s), before, after) {
							(Ok(k), _, _) => k
							(Err(_), Ok(p), Ok(n)) => if (nearer(p, n)) p.working else n.working
							(Err(_), Ok(p), Err(_)) => p.working
							(Err(_), Err(_), Ok(n)) => n.working
							(Err(_), Err(_), Err(_)) => mean_speed(b.s) >= line
						}
					} else {
						match (before, after) {
							(Ok(p), Ok(n)) => if (moving_first(p) and !(still(n))) n.working else p.working
							(Ok(p), Err(_)) => p.working
							(Err(_), Ok(n)) => n.working
							(Err(_), Err(_)) => if (by_mean) mean_speed(b.s) >= line else b.s.work_n * 2 > b.s.secs
						}
					}
				List.append(out, { ..b.s, working })
			},
		)
		List.fold(
			labelled,
			[],
			|out, s|
				match List.last(out) {
					Ok(last) if s.joined and last.working == s.working => List.append(List.drop_last(out, 1), merge(last, s))
					_ => List.append(out, s)
				},
		)
	}

	mean_speed : Stretch -> F64
	mean_speed = |s| if (s.dist_n > 0) s.dist / I64.to_f64(s.dist_n) else 0.0

	none : Str -> Reading
	none = |reason| { basis: "", reason, bound_s: 0, spacing_s: 0, share_known: Bool.False, err_s: 0, longest_err_s: 0, working_s: 0, resting_s: 0, longest_s: 0, speed: 0.0, speed_known: False, watts: 0.0, watts_known: False, hr: 0.0, hr_known: False, run_walk: False, stretches: [] }

	# the session read as working and resting stretches
	read : Recording -> Reading
	read = |r|
		match basis_of(r) {
			Err(NotRead) => none("not_read")
			Err(NoSignal) => if (List.is_empty(r.time) and List.is_empty(r.laps)) none("no_streams") else none("no_signal")
			Ok(b) => {
				bound = bound_of(b, r.time)
				spacing = if (b == SwimLaps) 0 else median_spacing(r.time)
				line = if (b == RunSpeed) speed_line(List.map(smoothed(run_seconds(r.dist, bound)), |s| s.v)) else Line(run_speed_min)
				is_unsure = match line {
					Unsure => Bool.True
					_ => Bool.False
				}
				cut = match line {
					Line(v) => v
					Unsure => run_speed_min
				}
				secs = classified(b, r, bound, cut)
				if List.is_empty(secs) or (b != SwimLaps and spacing > bound) {
					none("too_sparse")
				} else {
					speed_secs = if (b == SwimLaps) List.map(lap_seconds(r.laps), |s| { t: s.t, v: s.v }) else if (b == RunCadence or b == RunSpeed) run_seconds(r.dist, bound) else if (b == SwimGps) covered_seconds(r.dist, List.map(r.dist, |_| 0.0), bound, Covered) else if (b == Moving) covered_seconds(r.dist, walk_alt(r.dist, r.alt), bound, Climbed) else speed_seconds(r.dist, bound)
					pieces = stretches_of(secs, to_dict(speed_secs), to_dict(held_seconds(r.hr, bound)), to_dict(held_seconds(r.watts, bound)))
					parts = settled(pieces, min_stretches(b), b == RunSpeed, cut)
					base = { ..none(""), basis: basis_name(b), bound_s: bound, spacing_s: spacing }
					if is_unsure {
						# one pace speed cannot place: its share is not told, and its
						# speed, watts and heart rate are those of its seconds on the move
						means({ ..base, reason: "uncertain_speed" }, summary(List.map(pieces, |p| { ..p, working: !(still(p)) })))
					} else {
						edged = edges(b, parts, interval_seconds(r.time, bound))
						work = List.keep_if(edged, |e| e.s.working)
						unresolved = List.len(List.keep_if(work, |e| e.unresolved))
						if unresolved * 2 > List.len(work) {
							{ ..base, reason: "too_coarse" }
						} else {
							summed = summary(parts)
							longest = List.fold(work, { secs: 0, err: 0 }, |acc, e| if (e.s.secs > acc.secs) { secs: e.s.secs, err: e.err } else acc)
							means(
								{
									..base,
									share_known: Bool.True,
									working_s: summed.working_s,
									resting_s: summed.resting_s,
									longest_s: summed.longest_s,
									err_s: List.fold(work, 0, |acc, e| acc + e.err),
									longest_err_s: longest.err,
									run_walk: (b == RunCadence or b == RunSpeed) and run_walk_of(parts, b == RunSpeed, cut),
									stretches: parts,
								},
								summed,
							)
						}
					}
				}
			}
		}

	# A stretch with no second working and none walked: a stop.
	still : Stretch -> Bool
	still = |s| s.work_n == 0 and s.walked_s == 0

	# The length of the sample interval each second lies in, keyed by the
	# second (t - 1, t]: the interval whose last sample is at t or after it.
	# A gap the recording does not bridge holds no second.
	interval_seconds : List(F64), I64 -> Dict(I64, I64)
	interval_seconds = |time, bound| {
		ts = List.map(time, |t| t.round_to_i64_try().ok_or(0))
		List.fold(
			List.map2(List.drop_last(ts, 1), List.drop_first(ts, 1), |a, z| { a, z }),
			Dict.empty(),
			|d, p| {
				g = p.z - p.a
				if (g <= 0 or g > bound) d else Iter.fold((p.a + 1..=p.z).iter(), d, |dd, s| Dict.insert(dd, s, g))
			},
		)
	}

	# Each stretch with the error on its length and whether it is resolved.
	# An edge between two stretches lies somewhere in the sample interval
	# that ends at the first sample of the stretch after it, so it is known
	# to within that interval less a second: nothing at 1 Hz, and up to a
	# Smart recording's spacing where no sample marks the change. A stretch
	# is unresolved when its length is no more than its two edges' error,
	# so it may not have happened as read. A swim's stream samples each
	# length's end and its laps are the device's own account, so their
	# edges are exact.
	Edged : { s : Stretch, err : I64, unresolved : Bool }

	edges : Basis, List(Stretch), Dict(I64, I64) -> List(Edged)
	edges = |b, parts, gaps| {
		exact = b == SwimStream or b == SwimLaps
		edge = |t| if (exact) 0 else Dict.get(gaps, t).map_ok(|g| g - 1).ok_or(0)
		List.map_with_index(
			parts,
			|s, i| {
				after_joined = List.get(parts, i + 1).map_ok(|n| n.joined).ok_or(Bool.False)
				lo = if (s.joined and i > 0) edge(s.start_s) else 0
				hi = if (after_joined) edge(s.end_s) else 0
				err = lo + hi
				{ s, err, unresolved: err > 0 and s.secs <= err }
			},
		)
	}

	# a reading's speed, watts and heart rate from its working seconds' sums
	means : Reading, Sums -> Reading
	means = |r, s| {
		..r,
		speed: if (s.dist_n > 0) s.dist / I64.to_f64(s.dist_n) else 0.0,
		speed_known: s.working_s > 0 and s.dist_n * 2 >= s.working_s,
		watts: if (s.w_n > 0) s.w_sum / I64.to_f64(s.w_n) else 0.0,
		watts_known: s.working_s > 0 and s.w_n * 2 >= s.working_s,
		hr: if (s.hr_n > 0) s.hr_sum / I64.to_f64(s.hr_n) else 0.0,
		hr_known: s.working_s > 0 and s.hr_n * 2 >= s.working_s,
	}

	Sums : { working_s : I64, resting_s : I64, longest_s : I64, stretches : I64, dist : F64, dist_n : I64, hr_sum : F64, hr_n : I64, w_sum : F64, w_n : I64 }

	# the working stretches' totals and count, and the resting seconds
	summary : List(Stretch) -> Sums
	summary = |parts|
		List.fold(
			parts,
			{ working_s: 0, resting_s: 0, longest_s: 0, stretches: 0, dist: 0.0, dist_n: 0, hr_sum: 0.0, hr_n: 0, w_sum: 0.0, w_n: 0 },
			|acc, s|
				if s.working {
					{ ..acc, working_s: acc.working_s + s.secs, longest_s: I64.max(acc.longest_s, s.secs), stretches: acc.stretches + 1, dist: acc.dist + s.dist, dist_n: acc.dist_n + s.dist_n, hr_sum: acc.hr_sum + s.hr_sum, hr_n: acc.hr_n + s.hr_n, w_sum: acc.w_sum + s.w_sum, w_n: acc.w_n + s.w_n }
				} else {
					{ ..acc, resting_s: acc.resting_s + s.secs }
				},
		)

	# The shortest walk break: half Couch to 5K's shortest walk (60 s), and
	# twice the shortest stretch, so a stop a GPS run's bridging leaves at a
	# walker's speed (a stop of up to Metrics.max_fill_gap reads as one slow
	# step) never makes a run a run/walk. A labelled best approximation
	# (ADR 0026).
	walk_break_s : I64
	walk_break_s = 30

	# The share of a run's running span that a single walk break must hold
	# to make it a run/walk: a twentieth, so a minute's walk inside a run of
	# 20 minutes, the window the threshold rule reads its bests over, leaves
	# it a run. Structured run/walk sessions walk more, or more often. Every
	# run/walk session of the NHS Couch to 5K plan walks at least twice
	# between its running stretches but two, which walk once: 5 of 21
	# minutes (run 8, walk 5, run 8) and 3 of 23 (run 10, walk 3, run 10),
	# 24% and 13% of their span. Galloway's run-walk-run ratios, from run
	# 4 min and walk 30 s at 8 minutes a mile to run 10 s and walk 30 s at
	# 16, walk at least a tenth of every cycle and repeat it through the
	# session. A labelled best approximation (ADR 0026).
	walk_share_min : F64
	walk_share_min = 0.05

	# Whether a run is a run/walk, as against a run with a walk break or with
	# stops. A walk break is a resting stretch at least walk_break_s long and
	# mostly walked, and read by speed, at a mean speed clearly a walk's:
	# stop_speed or more, and under the running boundary by more than one
	# GPS step over its length. A run is a run/walk when walk breaks lie in
	# two or more of the gaps between its working stretches, or in one gap
	# holding at least walk_share_min of the seconds from its first working
	# stretch to the end of its last.
	run_walk_of : List(Stretch), Bool, F64 -> Bool
	run_walk_of = |parts, by_speed, line| {
		walk = |s| {
			m = mean_speed(s)
			walk_speed = !by_speed or (m >= stop_speed and m < line - gps_step_m / I64.to_f64(s.secs))
			!(s.working) and s.secs >= walk_break_s and s.walked_s * 2 > s.secs and walk_speed
		}
		gaps = List.fold(
			parts,
			{ seen_work: False, span_s: 0.I64, gap_s: 0.I64, gap_walked_s: 0.I64, breaks: 0.I64, walked_s: 0.I64 },
			|acc, s|
				if s.working {
					found = acc.seen_work and acc.gap_walked_s > 0
					{
						seen_work: True,
						span_s: acc.span_s + (if (acc.seen_work) acc.gap_s else 0) + s.secs,
						gap_s: 0,
						gap_walked_s: 0,
						breaks: if (found) acc.breaks + 1 else acc.breaks,
						walked_s: if (found) acc.walked_s + acc.gap_walked_s else acc.walked_s,
					}
				} else {
					{ ..acc, gap_s: acc.gap_s + s.secs, gap_walked_s: if (walk(s)) acc.gap_walked_s + s.secs else acc.gap_walked_s }
				},
		)
		gaps.breaks >= 2 or (gaps.breaks == 1 and gaps.span_s > 0 and I64.to_f64(gaps.walked_s) >= walk_share_min * I64.to_f64(gaps.span_s))
	}

	# A run/walk's stretches as its segments: each working stretch a work
	# segment at its speed, the walks between them recoveries, the first and
	# last resting stretch the warm-up and cool-down. Stretches of one kind
	# either side of a pause are one segment, its seconds those recorded.
	segments : Reading -> List(Intervals.Segment)
	segments = |reading| {
		pieces = List.fold(
			reading.stretches,
			[],
			|out, s|
				match List.last(out) {
					Ok(last) if last.working == s.working => List.append(List.drop_last(out, 1), merge(last, s))
					_ => List.append(out, s)
				},
		)
		n = List.len(pieces)
		List.map_with_index(
			pieces,
			|s, i| {
				kind : Intervals.SegmentKind
				kind = if (s.working) Work else if (i == 0) Warmup else if (i + 1 == n) Cooldown else Recovery
				{ kind, start_s: s.start_s, end_s: s.end_s, dur_s: s.secs, avg_signal: if (s.dist_n > 0) s.dist / I64.to_f64(s.dist_n) else 0.0 }
			},
		)
	}

	# A stored reading and the reading as `activity` shows it, stated once
	# for the engine and the window (core WorkShare).
	View : WorkShare.View

	Stored : WorkShare.Stored

	view : Stored -> View
	view = WorkShare.view

	# what a session's work is called (core WorkShare.verb)
	verb : Str -> Str
	verb = WorkShare.verb

	# the share of the read seconds that were work, in percent
	working_pct : Reading -> F64
	working_pct = |reading| {
		total = reading.working_s + reading.resting_s
		if (total > 0) 100.0 * I64.to_f64(reading.working_s) / I64.to_f64(total) else 0.0
	}
}

# ── fixtures ─────────────────────────────────────────────────────────
# A session on foot second by second from `legs`, each so many seconds at a
# speed and a cadence (strides a minute), every second carrying the
# distance covered before it and whether a leg starts on it.
wr_seconds : List({ secs : I64, mps : F64, cad : F64 }) -> List({ t : I64, d : F64, cad : F64, change : Bool })
wr_seconds = |legs|
	(
		List.fold(
			legs,
			{ out: [], t: 0.I64, d: 0.0.F64 },
			|acc, l|
				Iter.fold(
					(0.I64..<l.secs).iter(),
					acc,
					|a, k| { out: List.append(a.out, { t: a.t, d: a.d, cad: l.cad, change: k == 0 }), t: a.t + 1, d: a.d + l.mps },
				),
		)
	).out

# The session as a watch records it: a sample `every` seconds, and one a
# second after each change of leg, the way Smart recording keeps a key
# point where the pace changes. `every` 1 is Every Second recording.
wr_record : List({ secs : I64, mps : F64, cad : F64 }), I64 -> { time : List(F64), dist : List({ t : I64, v : F64 }), cadence : List({ t : I64, v : F64 }) }
wr_record = |legs, every| {
	kept = (
		List.fold(
			wr_seconds(legs),
			{ out: [], last: 0.I64, started: False, after_change: False },
			|acc, s| {
				keep = !acc.started or s.t - acc.last >= every or acc.after_change
				{ out: if (keep) List.append(acc.out, s) else acc.out, last: if (keep) s.t else acc.last, started: True, after_change: s.change }
			},
		)
	).out
	{ time: List.map(kept, |s| I64.to_f64(s.t)), dist: List.map(kept, |s| { t: s.t, v: s.d }), cadence: List.map(kept, |s| { t: s.t, v: s.cad }) }
}

# a run's recording for the reader, with or without its cadence stream
wr_run : { time : List(F64), dist : List({ t : I64, v : F64 }), cadence : List({ t : I64, v : F64 }) }, Bool -> WorkRest.Recording
wr_run = |rec, with_cadence| { sport: "Run", erg: False, route: NotStored, laps: [], time: rec.time, dist: rec.dist, alt: [], cadence: if (with_cadence) rec.cadence else [], watts: [], hr: [] }

# Couch to 5K's first run: a 5-minute walk, eight times 60 s running at
# 2.3 m/s and 90 s walking at 1.45 m/s, and a 5-minute walk
wr_c25k_first : List({ secs : I64, mps : F64, cad : F64 })
wr_c25k_first = List.join([[{ secs: 300, mps: 1.45, cad: 56.0 }], List.join(List.repeat([{ secs: 60, mps: 2.3, cad: 80.0 }, { secs: 90, mps: 1.45, cad: 56.0 }], 8)), [{ secs: 300, mps: 1.45, cad: 56.0 }]])

wr_near : I64, I64, I64 -> Bool
wr_near = |a, b, tol| (a - b).abs() <= tol

# A recording's spacing is the median of its intervals; the gap it bridges
# is twice that, between the 1 Hz fill bound and the 30 s training-time cap.
expect WorkRest.median_spacing([0.0, 1.0, 2.0, 3.0]) == 1
expect WorkRest.median_spacing([0.0, 10.0, 25.0, 26.0, 40.0, 52.0]) == 12
expect WorkRest.recording_bound([0.0, 1.0, 2.0, 3.0]) == 10
expect WorkRest.recording_bound([0.0, 10.0, 25.0, 26.0, 40.0, 52.0]) == 24
expect WorkRest.recording_bound([0.0, 20.0, 40.0, 60.0]) == 30

# Couch to 5K's first run, recorded in Smart mode a sample every 12 s, reads
# by its cadence as eight minutes running out of thirty: each running
# stretch a minute, at the running speed, and walking between them.
expect {
	r = WorkRest.read(wr_run(wr_record(wr_c25k_first, 12), Bool.True))
	r.basis == "cadence" and r.run_walk and wr_near(r.working_s, 480, 16) and wr_near(r.working_s + r.resting_s, 1800, 12) and wr_near(r.longest_s, 60, 3) and r.speed_known and (r.speed - 2.3).abs() < 0.1
}

# The same run with no cadence stream reads by its speed to the same split.
expect {
	r = WorkRest.read(wr_run(wr_record(wr_c25k_first, 12), Bool.False))
	r.basis == "speed" and r.run_walk and wr_near(r.working_s, 480, 16) and wr_near(r.longest_s, 60, 3) and (r.speed - 2.3).abs() < 0.1
}

# Recorded every second, it reads the same by either signal.
expect {
	c = WorkRest.read(wr_run(wr_record(wr_c25k_first, 1), Bool.True))
	s = WorkRest.read(wr_run(wr_record(wr_c25k_first, 1), Bool.False))
	c.run_walk and wr_near(c.working_s, 480, 8) and wr_near(c.longest_s, 60, 2) and s.run_walk and wr_near(s.working_s, 480, 24) and wr_near(s.longest_s, 60, 3)
}

# Its run/walk is eight work segments of a minute each, the first walk the
# warm-up and the last the cool-down.
expect {
	segs = WorkRest.segments(WorkRest.read(wr_run(wr_record(wr_c25k_first, 12), Bool.True)))
	works = List.keep_if(segs, |s| s.kind == Work)
	List.len(works) == 8 and List.all(works, |s| wr_near(s.dur_s, 60, 3) and (s.avg_signal - 2.3).abs() < 0.15)
		and List.first(segs).map_ok(|s| s.kind == Warmup).ok_or(Bool.False) and List.last(segs).map_ok(|s| s.kind == Cooldown).ok_or(Bool.False)
}

# Thirty minutes' continuous running between two 5-minute walks is one
# working stretch: three quarters of the session, no run/walk.
expect {
	legs = [{ secs: 300, mps: 1.45, cad: 56.0 }, { secs: 1800, mps: 2.4, cad: 82.0 }, { secs: 300, mps: 1.45, cad: 56.0 }]
	r = WorkRest.read(wr_run(wr_record(legs, 12), Bool.True))
	!(r.run_walk) and wr_near(r.longest_s, 1800, 3) and (WorkRest.working_pct(r) - 75.0).abs() < 0.5
}

# A steady run with a 30-second stop standing at a light is two working
# stretches with a stop between them, never a run/walk, read by either
# signal; read by speed, two stops of 10 s are no walk break either, and
# rest for under 20 s each.
expect {
	legs = [{ secs: 900, mps: 2.8, cad: 84.0 }, { secs: 30, mps: 0.0, cad: 0.0 }, { secs: 900, mps: 2.8, cad: 84.0 }]
	c = WorkRest.read(wr_run(wr_record(legs, 1), Bool.True))
	s = WorkRest.read(wr_run(wr_record(legs, 1), Bool.False))
	short = WorkRest.read(wr_run(wr_record([{ secs: 900, mps: 2.5, cad: 84.0 }, { secs: 10, mps: 0.0, cad: 0.0 }, { secs: 900, mps: 2.5, cad: 84.0 }, { secs: 10, mps: 0.0, cad: 0.0 }, { secs: 900, mps: 2.5, cad: 84.0 }], 1), Bool.False))
	!(c.run_walk) and wr_near(c.resting_s, 30, 2) and wr_near(c.longest_s, 900, 2) and !(s.run_walk) and wr_near(s.resting_s, 30, 8) and !(short.run_walk) and short.resting_s < 40
}

# Turns and GPS jumps shorter than the shortest stretch do not break a
# stretch, read by speed: a run's four seconds at two fifths of the speed
# every four minutes leave one working stretch, and a walk's two-second
# jump of 6 m/s leaves it all resting.
expect {
	run = [{ secs: 236, mps: 2.6, cad: 82.0 }]
	turn = [{ secs: 4, mps: 1.04, cad: 82.0 }]
	jump = [{ secs: 2, mps: 8.6, cad: 82.0 }]
	r = WorkRest.read(wr_run(wr_record(List.join([run, turn, run, jump, run, turn, run]), 1), Bool.False))
	walk = [{ secs: 300, mps: 1.45, cad: 56.0 }]
	w = WorkRest.read(wr_run(wr_record(List.join([walk, [{ secs: 2, mps: 7.45, cad: 56.0 }], walk]), 1), Bool.False))
	r.resting_s == 0 and r.longest_s == r.working_s and w.working_s == 0 and w.resting_s > 590
}

# A 1 Hz recording's 20-second hole is a pause that ends a stretch; the
# same 20 seconds between two samples of a Smart recording are bridged.
expect {
	dense = wr_record([{ secs: 600, mps: 2.6, cad: 82.0 }], 1)
	holed = {
		time: List.keep_if(dense.time, |t| t < 300.0 or t >= 320.0),
		dist: List.keep_if(dense.dist, |p| p.t < 300 or p.t >= 320),
		cadence: List.keep_if(dense.cadence, |p| p.t < 300 or p.t >= 320),
	}
	paused = WorkRest.read(wr_run(holed, Bool.True))
	smart = WorkRest.read(wr_run(wr_record([{ secs: 600, mps: 2.6, cad: 82.0 }], 20), Bool.True))
	wr_near(paused.longest_s, 299, 2) and wr_near(paused.working_s, 579, 2) and wr_near(smart.longest_s, 580, 2)
}

# Samples a minute apart are past every bound: too sparse to read.
expect WorkRest.read(wr_run(wr_record([{ secs: 1800, mps: 2.6, cad: 82.0 }], 60), Bool.True)).reason == "too_sparse"

# A session the reader has no signal or no sport for says which: a walk or
# an erg row with heart rate alone has no signal, a lift no sport it reads.
expect {
	empty = wr_run({ time: [], dist: [], cadence: [] }, Bool.False)
	hr_only = { ..empty, time: [0.0, 1.0, 2.0], hr: [{ t: 0, v: 120.0 }, { t: 1, v: 121.0 }, { t: 2, v: 122.0 }] }
	WorkRest.read(empty).reason == "no_streams" and WorkRest.read(hr_only).reason == "no_signal" and WorkRest.read({ ..hr_only, sport: "WeightTraining" }).reason == "not_read"
		and WorkRest.read({ ..hr_only, sport: "Walk" }).reason == "no_signal" and WorkRest.read({ ..hr_only, sport: "Hike" }).reason == "no_signal"
		and WorkRest.read({ ..hr_only, sport: "Rowing", erg: Bool.True }).reason == "no_signal"
}

# A ride read by its watts: coasting five seconds a minute stays pedalling,
# a minute stopped at no watts is rest; its working watts and heart rate
# are their means over the pedalling seconds.
expect {
	secs = List.map(List.repeat({}, 1800), |_| {})
	watts = List.map_with_index(secs, |_, i| { t: i.to_i64_wrap(), v: if (i >= 900 and i < 960) 0.0 else if (i % 60 < 5) 0.0 else 150.0 })
	hr = List.map_with_index(secs, |_, i| { t: i.to_i64_wrap(), v: if (i >= 900 and i < 960) 100.0 else 130.0 })
	time = List.map(watts, |p| I64.to_f64(p.t))
	r = WorkRest.read({ sport: "VirtualRide", erg: False, route: NotStored, laps: [], time, dist: [], alt: [], cadence: [], watts, hr })
	r.basis == "power" and wr_near(r.resting_s, 60, 5) and wr_near(r.longest_s, 900, 6) and (r.hr - 130.0).abs() < 0.5 and r.watts_known and r.watts < 150.0 and r.watts > 130.0 and !(r.speed_known)
}

# An erg row read by its stroke rate: three 5-minute pieces with a minute
# paused between them, the paused minutes rest.
expect {
	rate = List.map_with_index(List.repeat({}, 1020), |_, i| { t: i.to_i64_wrap(), v: if ((i >= 300 and i < 360) or (i >= 660 and i < 720)) 0.0 else 24.0 })
	r = WorkRest.read({ sport: "Rowing", erg: Bool.True, route: NotStored, laps: [], time: List.map(rate, |p| I64.to_f64(p.t)), dist: [], alt: [], cadence: rate, watts: [], hr: [] })
	r.basis == "stroke_rate" and wr_near(r.working_s, 899, 2) and wr_near(r.resting_s, 120, 2) and wr_near(r.longest_s, 300, 1)
}

# A pool swim whose laps mark its rests reads from them: four 100 m
# intervals of 100 s with 20 s at the wall between them.
expect {
	lap = |start, secs, m| { start_s: start, elapsed_s: secs, distance_m: m, start_index: 0, end_index: 0 }
	laps = [lap(0, 100, 100.0), lap(100, 20, 0.0), lap(120, 100, 100.0), lap(220, 20, 0.0), lap(240, 100, 100.0), lap(340, 20, 0.0), lap(360, 100, 100.0)]
	r = WorkRest.read({ sport: "Swim", erg: Bool.False, route: NotStored, laps, time: [], dist: [], alt: [], cadence: [], watts: [], hr: [] })
	r.basis == "laps" and r.working_s == 400 and r.resting_s == 60 and r.longest_s == 100 and (r.speed - 1.0).abs() < 0.001
}

# A pool swim streamed one sample a length, without laps: 20 s at the wall
# without distance gained is a rest, and the lengths either side of it two
# working stretches.
expect {
	at = [0, 30, 60, 90, 120, 140, 170, 200, 230, 260]
	m = [0.0, 25.0, 50.0, 75.0, 100.0, 100.0, 125.0, 150.0, 175.0, 200.0]
	dist = List.map2(at, m, |t, v| { t, v })
	r = WorkRest.read({ sport: "Swim", erg: Bool.False, route: NoPositions, laps: [], time: List.map(at, |t| I64.to_f64(t)), dist, alt: [], cadence: [], watts: [], hr: [] })
	r.basis == "stream" and r.working_s == 240 and r.resting_s == 20 and r.longest_s == 120
}

# A stored reading shows its share, give or take its error, and its output
# per beat: watts a beat when its watts are known, else metres a beat from
# its speed; a reading whose share is not told shows no seconds and no
# share, and keeps its speed a beat.
expect {
	stored = { basis: "cadence", reason: "", share_known: Bool.True, working_s: 480, resting_s: 1320, longest_s: 60, err_s: 8, longest_err_s: 2, spacing_s: 1, speed: 2.3, speed_known: Bool.True, watts: 0.0, watts_known: Bool.False, hr: 138.0, hr_known: Bool.True }
	v = WorkRest.view(stored)
	untold = WorkRest.view({ ..stored, basis: "speed", reason: "uncertain_speed", share_known: Bool.False })
	v.read and v.share_known and (v.working_pct - 26.67).abs() < 0.01 and (v.err_pct - 0.44).abs() < 0.01 and v.per_beat_lens == "speed" and (v.per_beat - 1.0).abs() < 0.001
		and untold.read and !(untold.share_known) and untold.working_s == 0 and untold.working_pct == 0.0 and untold.per_beat_known
		and !(WorkRest.view({ ..stored, basis: "", reason: "too_sparse" }).read)
		and WorkRest.view({ ..stored, watts: 120.0, watts_known: Bool.True }).per_beat_lens == "power"
		and !(WorkRest.view({ ..stored, hr_known: Bool.False }).per_beat_known)
}

# A walk of 20 s between two runs is too short for a walk break, twice
# over; two walks of 40 s are two walk breaks and make the run a run/walk.
expect {
	run = { secs: 600, mps: 2.6, cad: 82.0 }
	walk = |secs| { secs, mps: 1.45, cad: 56.0 }
	brief = WorkRest.read(wr_run(wr_record([run, walk(20), run, walk(20), run], 1), Bool.True))
	broken = WorkRest.read(wr_run(wr_record([run, walk(40), run, walk(40), run], 1), Bool.True))
	!(brief.run_walk) and wr_near(brief.resting_s, 40, 3) and broken.run_walk
}

# A continuous run with one walk break is a run: forty minutes at 3.2 m/s
# with a minute's walk at 1.45 m/s after the first twenty, read by its
# cadence and by its speed, every second and in Smart mode, and on a
# phone's GPS (Pace.gps_record with the road's turns, jumps and stops) on
# twelve sample draws. A single walk break holding more of the running
# span still makes a run/walk: Couch to 5K's run 10, walk 3, run 10, and
# the beginner fake athlete's run 10, walk 1.5, run 10, each between a
# 5-minute walking warm-up and cool-down; and so does its first run, a
# minute's running between walks of 90 s.
expect {
	tempo = [{ secs: 1200, mps: 3.2, cad: 86.0 }, { secs: 60, mps: 1.45, cad: 56.0 }, { secs: 1200, mps: 3.2, cad: 86.0 }]
	once = |walk_s| [{ secs: 300, mps: 1.45, cad: 56.0 }, { secs: 600, mps: 2.4, cad: 80.0 }, { secs: walk_s, mps: 1.45, cad: 56.0 }, { secs: 600, mps: 2.4, cad: 80.0 }, { secs: 300, mps: 1.45, cad: 56.0 }]
	read = |legs, every, cad| WorkRest.read(wr_run(wr_record(legs, every), cad))
	all_ways = |legs, want| List.all([read(legs, 1, Bool.True), read(legs, 1, Bool.False), read(legs, 12, Bool.True), read(legs, 12, Bool.False)], |r| r.share_known and r.run_walk == want)
	moving = Pace.gps_seconds([{ secs: 1200, cms: 320 }, { secs: 60, cms: 145 }, { secs: 1200, cms: 320 }])
	phone = |seed| WorkRest.read(wr_gps("Run", NotStored, Pace.gps_record(seed, Pace.gps_rough(moving), Pace.gps_stops)))
	all_ways(tempo, Bool.False)
		and Iter.fold((1.I64..=12).iter(), Bool.True, |ok, seed| ok and !(phone(seed).run_walk))
		and all_ways(once(180), Bool.True)
		and all_ways(once(90), Bool.True)
		and all_ways(wr_c25k_first, Bool.True)
}

# A beginner's run/walk between a 5-minute walking warm-up and cool-down,
# ten times a minute running at 2.5 m/s and a minute walking at 1.4 m/s, on
# the road run's GPS recording (Pace.gps_record with its turns, jumps
# and stops), is a run/walk whose ten work segments are its ten running
# minutes, on twelve sample spacings and on a clean 1 Hz stream: each
# starts inside its minute on the clock or within 30 s before it (or, for the
# minute a paused stop splits, of where it resumes), lasts 20 s to two
# minutes, and runs at 2 m/s or more, the running boundary. The pace
# detector reads the same session as no work, one block at 1.96 m/s, the
# average of the running and the walking, or two, by the spacing.
expect {
	legs = List.join([[{ secs: 300, cms: 140 }], List.join(List.repeat([{ secs: 60, cms: 250 }, { secs: 60, cms: 140 }], 10)), [{ secs: 300, cms: 140 }]])
	moving = Pace.gps_seconds(legs)
	# a moving second's place on the clock: every stop before it adds its seconds
	clock = |m, stops| m + List.fold(stops, 0, |acc, s| if (s.at <= m) acc + s.secs else acc)
	found = |rec, stops| {
		r = WorkRest.read({ sport: "Run", erg: Bool.False, route: NotStored, laps: [], time: rec.time, dist: List.map2(rec.time, rec.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), v: d }), alt: [], cadence: [], watts: [], hr: [] })
		works = List.keep_if(WorkRest.segments(r), |s| s.kind == Work)
		# each minute's start, and where it resumes after a stop inside it
		want = Iter.fold((0.I64..<10).iter(), [], |acc, k| List.append(acc, { at: clock(300 + 120 * k, stops), resumes: List.keep_oks(stops, |s| if (s.at > 300 + 120 * k and s.at < 360 + 120 * k) Ok(clock(s.at, stops)) else Err(Outside)) }))
		near = |w, x| (w.start_s >= x.at - 30 and w.start_s < x.at + 60) or List.any(x.resumes, |at| (w.start_s - at).abs() <= 30)
		r.run_walk and List.len(works) == 10 and List.all(List.map2(works, want, |w, x| near(w, x) and w.dur_s >= 20 and w.dur_s <= 120 and w.avg_signal >= 2.0), |ok| ok)
	}
	clean = {
		time: List.map_with_index(List.append(moving, 0), |_, i| I64.to_f64(i.to_i64_wrap())),
		dist: List.fold(moving, [0.0.F64], |acc, cms| List.append(acc, (List.last(acc) ?? 0.0) + I64.to_f64(cms) / 100.0)),
	}
	rough = |seed| Pace.gps_record(seed, Pace.gps_rough(moving), Pace.gps_stops)
	Iter.fold((1.I64..=12).iter(), Bool.True, |ok, seed| ok and found(rough(seed), Pace.gps_stops)) and found(clean, [])
}

# A recording that samples every `every` seconds and nowhere else, so a
# change between samples falls anywhere inside an interval.
wr_plain : List({ secs : I64, mps : F64, cad : F64 }), I64 -> { time : List(F64), dist : List({ t : I64, v : F64 }), cadence : List({ t : I64, v : F64 }) }
wr_plain = |legs, every| {
	kept = List.keep_if(wr_seconds(legs), |s| s.t % every == 0)
	{ time: List.map(kept, |s| I64.to_f64(s.t)), dist: List.map(kept, |s| { t: s.t, v: s.d }), cadence: List.map(kept, |s| { t: s.t, v: s.cad }) }
}

# Speed alone cannot place one pace between walking and jogging: twenty
# minutes jogged at 1.9 m/s, or walked at 2.15 m/s, read by speed leave
# the share untold, never 0% or 100%, and keep their speed.
expect {
	jog = WorkRest.read(wr_run(wr_record([{ secs: 1200, mps: 1.9, cad: 78.0 }], 1), Bool.False))
	brisk = WorkRest.read(wr_run(wr_record([{ secs: 1200, mps: 2.15, cad: 62.0 }], 1), Bool.False))
	jog.basis == "speed" and jog.reason == "uncertain_speed" and !(jog.share_known) and jog.speed_known and (jog.speed - 1.9).abs() < 0.01
		and brisk.reason == "uncertain_speed" and !(brisk.share_known) and !(brisk.run_walk)
}

# A beginner who jogs at 1.9 m/s and walks at 1.4 m/s, six times two
# minutes of each, read by speed alone, is split at her own two paces:
# twelve minutes jogging in two-minute stretches.
expect {
	legs = List.join(List.repeat([{ secs: 120, mps: 1.9, cad: 78.0 }, { secs: 120, mps: 1.4, cad: 56.0 }], 6))
	r = WorkRest.read(wr_run(wr_record(legs, 1), Bool.False))
	r.share_known and r.run_walk and wr_near(r.working_s, 720, 24) and wr_near(r.longest_s, 120, 6)
}

# Samples 20 s apart, none at the changes: eight 50 s runs between 90 s
# walks read a share, and a longest run, whose errors cover the true 400 s
# and 50 s; eight 25 s bursts, each no longer than the error on its two
# edges, leave the share untold.
expect {
	walk = { secs: 300, mps: 1.45, cad: 56.0 }
	reps = |run_s| List.join([[walk], List.join(List.repeat([{ secs: run_s, mps: 2.5, cad: 80.0 }, { secs: 90, mps: 1.45, cad: 56.0 }], 8)), [walk]])
	fifty = WorkRest.read(wr_run(wr_plain(reps(50), 20), Bool.True))
	bursts = WorkRest.read(wr_run(wr_plain(reps(25), 20), Bool.True))
	fifty.spacing_s == 20 and fifty.share_known and (fifty.working_s - 400).abs() <= fifty.err_s and (fifty.longest_s - 50).abs() <= fifty.longest_err_s and fifty.longest_err_s > 0
		and !(bursts.share_known) and bursts.reason == "too_coarse" and bursts.working_s == 0
}

# One stop does not blank a session: twenty minutes' running on samples
# 20 s apart with a 25 s stop at a light, with and without a sample at the
# stop's edges, reads its share, the stop's 25 s inside the error, and
# never a run/walk.
expect {
	legs = [{ secs: 610, mps: 2.8, cad: 84.0 }, { secs: 25, mps: 0.0, cad: 0.0 }, { secs: 600, mps: 2.8, cad: 84.0 }]
	plain = WorkRest.read(wr_run(wr_plain(legs, 20), Bool.True))
	smart = WorkRest.read(wr_run(wr_record(legs, 20), Bool.True))
	ok = |r| r.share_known and (r.resting_s - 25).abs() <= r.err_s and !(r.run_walk)
	ok(plain) and ok(smart)
}

# A road ride's freewheeling on a descent is riding: a minute at no watts
# rolling at 12 m/s is work, and only a minute stopped is rest.
expect {
	secs = List.repeat({}, 1800)
	stopped = |i| i >= 1200 and i < 1260
	coasting = |i| i >= 600 and i < 660
	watts = List.map_with_index(secs, |_, i| { t: i.to_i64_wrap(), v: if (stopped(i) or coasting(i)) 0.0 else 180.0 })
	dist = List.map_with_index(List.append(secs, {}), |_, i| { t: i.to_i64_wrap(), v: Iter.fold((0.U64..<i).iter(), 0.0.F64, |d, k| d + (if (stopped(k)) 0.0 else if (coasting(k)) 12.0 else 8.0)) })
	r = WorkRest.read({ sport: "Ride", erg: Bool.False, route: NotStored, laps: [], time: List.map(dist, |p| I64.to_f64(p.t)), dist, alt: [], cadence: [], watts, hr: [] })
	r.basis == "power" and wr_near(r.resting_s, 60, 3) and wr_near(r.longest_s, 1200, 3)
}

# A session on a GPS stream for the reader, from Pace's recordings: its
# sport, where its route stands and the recording.
wr_gps : Str, [Positions, NoPositions, NotStored], { time : List(F64), dist : List(F64) } -> WorkRest.Recording
wr_gps = |sport, route, rec| { sport, erg: Bool.False, route, laps: [], time: rec.time, dist: List.map2(rec.time, rec.dist, |t, d| { t: t.round_to_i64_try().ok_or(0), v: d }), alt: [], cadence: [], watts: [], hr: [] }

# A walk on a phone's GPS (Pace.gps_run: samples 1 to 3 s apart, the
# distance in 7 m steps, stops at lights) reads as moving against stopped,
# at 1.4 and 0.8 m/s. Its 45 minutes moving are work, its recorded stops of
# 15, 25 and 40 s rest, each give or take the seconds its closing step
# leaves unaccounted for, and its paused stop of 30 s is neither, so its
# longest continuous walk is the 1,000 moving seconds between that pause
# and the 40 s stop, the 5 s pause the recording bridges inside them. A
# hike at 0.7 m/s takes 10 s a step, so its 5 s pause and the step it holds
# up average under stop_speed and are a rest as well, splitting those
# 1,000 seconds at the pause.
expect {
	read = |sport, seed, cms| WorkRest.read(wr_gps(sport, Positions, Pace.gps_run(seed, [{ secs: 2700, cms }], Pace.gps_stops)))
	ok = |r, cms, rest_lo, rest_hi, longest| r.basis == "moving" and r.share_known and r.resting_s >= rest_lo and r.resting_s <= rest_hi and wr_near(r.working_s, 2700, 25) and wr_near(r.longest_s, longest, 15) and !(r.run_walk) and r.speed_known and (r.speed - cms.to_f64() / 100.0).abs() < 0.05
	walk = |seed, cms| ok(read("Walk", seed, cms), cms, 75, 100, 1000)
	hike = |seed| ok(read("Hike", seed, 70), 70, 85, 115, 700)
	walk(1, 140) and walk(2, 140) and walk(3, 80) and walk(4, 80) and hike(5) and hike(6)
}

# An open-water swim on a wrist's GPS (Pace.gps_swim: its fix lost for 2 to
# 15 s in every 30, the distance holding and then jumping on by what was
# swum) is swimming throughout when swum without a stop: no lost fix is a
# rest. A minute treading water halfway is a rest of that minute. Read by
# a pool swim's rule, where 6 s without distance gained is a rest at the
# wall, the same steady swim would rest at its lost fixes.
expect {
	swim = |route, legs| WorkRest.read(wr_gps("Swim", route, Pace.gps_swim(3, legs)))
	steady = swim(Positions, [{ secs: 1800, cms: 100 }])
	stopped = swim(Positions, [{ secs: 900, cms: 100 }, { secs: 60, cms: 0 }, { secs: 900, cms: 100 }])
	pool = swim(NoPositions, [{ secs: 1800, cms: 100 }])
	steady.basis == "gps" and steady.share_known and steady.resting_s == 0 and wr_near(steady.working_s, 1800, 3) and steady.longest_s == steady.working_s and (steady.speed - 1.0).abs() < 0.03
		and wr_near(stopped.resting_s, 60, 12) and wr_near(stopped.longest_s, 900, 15)
		and pool.basis == "stream" and pool.resting_s > 120
}

# A hike for the reader with its elevation: twenty minutes at 1.3 m/s,
# ten climbing at 0.35 m/s on a 30% grade and twenty at 1.3 m/s on a
# phone's GPS (Pace.gps_run), standing `secs` seconds at the moving second
# `at` while its elevation rises `drift` metres, each sample's elevation
# straying `jitter` metres either way.
wr_hike : I64, I64, F64, I64 -> WorkRest.Recording
wr_hike = |at, secs, drift, jitter| {
	rec = Pace.gps_run(3, [{ secs: 1200, cms: 130 }, { secs: 600, cms: 35 }, { secs: 1200, cms: 130 }], if (secs > 0) [{ at, secs, paused: Bool.False }] else [])
	a = at.to_f64()
	s = secs.to_f64()
	stray = |t| ((t.round_to_i64_try().ok_or(0) * 7919 + 13) % (2 * jitter + 1) - jitter).to_f64()
	alt = List.map(
		rec.time,
		|t| {
			moved = if (t < a) t else if (t < a + s) a else t - s
			stood = if (s > 0.0) drift * (t - a).max(0.0).min(s) / s else 0.0
			{ t: t.round_to_i64_try().ok_or(0), v: 0.105 * (moved - 1200.0).max(0.0).min(600.0) + stood + stray(t) }
		},
	)
	{ ..wr_gps("Hike", Positions, rec), alt }
}

# A steep, slow climb inside a hike is hiked: the climb's 0.35 m/s, under
# stop_speed on the flat, reaches it graded by the climb's cost, so the
# hike's fifty minutes are work. A stand stays a rest whatever its
# elevation does: three minutes on the flat while the elevation drifts up
# 15 m, each sample straying 2 m either way, and a minute halfway up the
# climb, each rest for its length.
expect {
	climb = WorkRest.read(wr_hike(0, 0, 0.0, 0))
	drifted = WorkRest.read(wr_hike(600, 180, 15.0, 2))
	halfway = WorkRest.read(wr_hike(1500, 60, 0.0, 0))
	climb.share_known and wr_near(climb.working_s, 3000, 15) and climb.resting_s <= 15
		and wr_near(drifted.working_s, 3000, 20) and wr_near(drifted.resting_s, 180, 15)
		and wr_near(halfway.working_s, 3000, 25) and wr_near(halfway.resting_s, 60, 25)
}

# A climb hiked in bursts is hiked throughout: ten minutes up a 30% grade
# on a watch that records every second, 20 s at 0.4 m/s then 20 s at
# 0.12 m/s, between flats at 1.3 m/s. Each slow second, graded by the
# walking curve (Pace.walk_ratio), reads 0.54 m/s on the flat, over
# stop_speed, where the running curve would read 0.42 and a rest.
expect {
	speed_at = |t| if (t < 600 or t >= 1200) 1.3 else if ((t - 600) % 40 < 20) 0.4 else 0.12
	climbing = |t| t >= 600 and t < 1200
	walked = List.fold(
		Iter.fold((1.I64..=1800).iter(), [], |acc, t| List.append(acc, t)),
		{ time: [0.0], dist: [0.0], alt: [{ t: 0, v: 0.0 }] },
		|acc, t| {
			d = (List.last(acc.dist) ?? 0.0) + speed_at(t - 1)
			a = (List.last(acc.alt) ?? { t: 0, v: 0.0 }).v + (if (climbing(t - 1)) 0.3 * speed_at(t - 1) else 0.0)
			{ time: List.append(acc.time, t.to_f64()), dist: List.append(acc.dist, d), alt: List.append(acc.alt, { t, v: a }) }
		},
	)
	r = WorkRest.read({ ..wr_gps("Hike", Positions, { time: walked.time, dist: walked.dist }), alt: walked.alt })
	r.share_known and wr_near(r.working_s, 1800, 15) and r.resting_s <= 15
}

# A walk's and a hike's work is called walking and hiking.
expect WorkRest.verb("Walk") == "walking" and WorkRest.verb("Hike") == "hiking" and WorkRest.verb("Swim") == "swimming" and WorkRest.verb("TrailRun") == "running"

# A detected block with a pause inside it, and a run/walk's running
# stretch with one, give their cadence over every second either side of
# the pause: each block's stretch runs to the next block's start
# (core Cadence.spans), where its stored duration counts the pause as at
# most 30 s and would end the block before its second half.
expect {
	mk = |n, v, t0| Iter.fold((0.I64..<n).iter(), [], |acc, i| List.append(acc, { t: t0 + i, v }))
	watts = List.join([mk(600, 120.0, 0), mk(300, 250.0, 600), mk(300, 250.0, 1200), mk(600, 120.0, 1500)])
	cad = List.join([mk(600, 85.0, 0), mk(300, 92.0, 600), mk(300, 100.0, 1200), mk(600, 85.0, 1500)])
	segs = Intervals.detect_segments(Metrics.resample_1s_pairs(watts, Hold), Intervals.detect_power_params)
	r = Cadence.read("Ride", Stored(cad))
	spans = Cadence.spans(List.map(segs, |s| s.start_s))
	works = List.keep_if(List.map2(segs, spans, |s, sp| { s, sp }), |x| x.s.kind == Work)
	match works {
		[w] => w.s.dur_s < w.s.end_s - w.s.start_s and ((Cadence.block(r, w.sp)).per_min - 96.0).abs() < 1.0 and (Cadence.block(r, Within(w.s.start_s, w.s.start_s + w.s.dur_s))).per_min < 93.0
		_ => Bool.False
	}
}

expect {
	pre = wr_seconds([{ secs: 300, mps: 1.45, cad: 56.0 }, { secs: 120, mps: 2.3, cad: 80.0 }])
	post = List.map(wr_seconds([{ secs: 120, mps: 2.3, cad: 90.0 }, { secs: 90, mps: 1.45, cad: 56.0 }, { secs: 120, mps: 2.3, cad: 80.0 }, { secs: 300, mps: 1.45, cad: 56.0 }]), |s| { ..s, t: s.t + 540, d: s.d + 711.0 })
	all = List.concat(pre, post)
	rec = { sport: "Run", erg: Bool.False, route: NotStored, laps: [], time: List.map(all, |s| I64.to_f64(s.t)), dist: List.map(all, |s| { t: s.t, v: s.d }), alt: [], cadence: List.map(all, |s| { t: s.t, v: s.cad }), watts: [], hr: [] }
	segs = WorkRest.segments(WorkRest.read(rec))
	r = Cadence.read("Run", Stored(rec.cadence))
	spans = Cadence.spans(List.map(segs, |s| s.start_s))
	match List.first(List.keep_if(List.map2(segs, spans, |s, sp| { s, sp }), |x| x.s.kind == Work)) {
		Ok(w) => ((Cadence.block(r, w.sp)).per_min - 170.0).abs() < 2.0 and (Cadence.block(r, Within(w.s.start_s, w.s.start_s + w.s.dur_s))).per_min < 162.0
		Err(_) => Bool.False
	}
}
