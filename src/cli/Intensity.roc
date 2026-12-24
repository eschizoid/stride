import Metrics
import Intervals
import Pace
import Scoring
import core.Laps
import core.Sports
import core.Units
Intensity :: [].{
	# ── time in zones and the easy, moderate and hard split ─────────────
	# Time in heart-rate zones, the intensity split on power, pace or laps
	# (ADR 0002, ADR 0025), the zone config keys and the zones shared by
	# several sports, and the zone tables. Pure: no I/O.

	# ── time in zones (HR-based, universal across sports) ───────────────
	# dt between consecutive samples, capped at max_sample_gap_s. Attributed to
	# the zone of the current sample.

	time_in_zones : List({ t : I64, v : F64 }), Metrics.ZoneBounds -> Metrics.ZoneSeconds
	time_in_zones = |samples, zb| {
		state = List.fold(
			samples,
			{ z: { z1: 0.I64, z2: 0.I64, z3: 0.I64, z4: 0.I64, z5: 0.I64 }, prev_t: 0.I64, started: False },
			|acc, s|
				if !(acc.started) {
					{ z: acc.z, prev_t: s.t, started: True }
				} else {
					dt = (s.t - acc.prev_t).min(Metrics.max_sample_gap_s)
					if dt <= 0 {
						{ z: acc.z, prev_t: s.t, started: acc.started }
					} else {
						z = acc.z
						updated =
							match Metrics.zone_of(s.v, zb) {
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
		dt = (s.t - acc.prev_t).min(Metrics.max_sample_gap_s)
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

	# The share of FTP from which the power split reads work as hard; below it
	# and down to 0.76 it reads moderate.
	power_hard_from : F64
	power_hard_from = 0.91

	time_in_power_intensity : List({ t : I64, v : F64 }), F64 -> PowerIntensity
	time_in_power_intensity = |samples, ftp|
		if ftp <= 0.0 {
			{ easy_s: 0, moderate_s: 0, hard_s: 0 }
		} else {
			mod_lo = ftp * 0.76
			hard_lo = ftp * power_hard_from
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

	# Pace twin of time_in_power_intensity, on the speed stream of a swim (a run
	# has bands of its own, time_in_run_pace_intensity). Takes the (second, speed)
	# PAIRS, not bare speeds, so it sums the same real elapsed time the power path
	# does, never one second per sample. Bands mirror the power split: easy < 0.76 x
	# threshold, moderate below 0.91, hard at or above. No Skip band: the speed
	# series emits samples only where the athlete moved, so there is no coasting
	# equivalent; gaps still contribute at most max_sample_gap_s.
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

	# ── a run's split: running pace bands on its held pace ──────────────
	# Friel's run pace zones, in the speed terms TrainingPeaks publishes them
	# ("Joe Friel's quick guide to setting zones"): zone 2 runs at 78 to 88% of
	# threshold speed, zone 3 at 88 to 94%, zone 4 from 95%. The split names
	# the same zones the heart-rate split does (easy zones 1 and 2, moderate
	# zone 3, hard zone 4 and up), so a run is easy below 0.88 of its
	# threshold speed and hard from 0.95. Daniels' intensities agree on a
	# threshold read as the one-hour pace: by the Daniels and Gilbert oxygen
	# cost of speed, the top of easy running (74% of VO2max) is 0.87 of T
	# pace's speed (88%), and T pace's slowest end (83%) is 0.95 of it.
	run_easy_below : F64
	run_easy_below = 0.88

	run_hard_from : F64
	run_hard_from = 0.95

	run_pace_band : F64, F64 -> [Easy, Moderate, Hard]
	run_pace_band = |v, threshold|
		if (v < threshold * run_easy_below) Easy else if (v < threshold * run_hard_from) Moderate else Hard

	# The samples of a run's 1 Hz pace held together before it is banded: the
	# 30-sample rolling mean normalized graded pace reads the same series
	# through for the run's load (Scoring.np_window, after Coggan's normalized
	# power). A GPS stream steps its distance a few metres at a time, so one
	# second's speed is a step over the second or three it arrived in, far
	# above or below the pace run; over 30 s one step is a small part of the
	# distance covered.
	run_hold_n : U64
	run_hold_n = Scoring.np_window

	# Each sample's speed as the mean of the `w` samples ending at it, on its
	# own second; a series' first samples, with fewer than `w` before them,
	# take the mean of its first `w`, so every second is read over a full
	# window when the series has one.
	held_speeds : List({ t : I64, v : F64 }), U64 -> List({ t : I64, v : F64 })
	held_speeds = |pairs, w| {
		n = List.len(pairs)
		prefix = List.fold(pairs, [0.0], |acc, p| List.append(acc, Metrics.last_or_zero(acc) + p.v))
		List.map_with_index(
			pairs,
			|p, i| {
				lo = if (i + 1 >= w) i + 1 - w else 0
				hi = (i + 1).max(w.min(n))
				{ t: p.t, v: (Metrics.get_or_zero(prefix, hi) - Metrics.get_or_zero(prefix, lo)) / (hi - lo).to_f64() }
			},
		)
	}

	# The series cut where each of `cuts` (a second, ascending) begins: the
	# samples before the first cut, then those from each cut to the next.
	cut_at : List({ t : I64, v : F64 }), List(I64) -> List(List({ t : I64, v : F64 }))
	cut_at = |pairs, cuts| {
		walked = List.fold(
			pairs,
			{ done: [], cur: [], rest: cuts },
			|acc, p|
				match acc.rest {
					[c, .. as later] if p.t >= c =>
						{ done: if (List.is_empty(acc.cur)) acc.done else List.append(acc.done, acc.cur), cur: [p], rest: List.drop_first(later, List.len(List.keep_if(later, |x| x <= p.t))) }
					_ => { done: acc.done, cur: List.append(acc.cur, p), rest: acc.rest }
				},
		)
		if (List.is_empty(walked.cur)) walked.done else List.append(walked.done, walked.cur)
	}

	# the seconds a run's detected segments begin at, past its first
	segment_cuts : List(Intervals.Segment) -> List(I64)
	segment_cuts = |segs| List.map(List.drop_first(segs, 1), |s| s.start_s)

	# A run's pace split: its graded 1 Hz speed held over run_hold_n samples,
	# each second in its running pace band against the threshold speed. The
	# hold never reaches across `cuts`, the seconds the run's detected
	# segments begin at (ADR 0008): a mean across a change of pace reads
	# neither pace, and where the hard line sits nearer one pace than the
	# other it moves the block's edge, so a block of exactly five minutes
	# would read short. Within a segment the hold is whole. A hard second
	# counts only inside a stretch of hard seconds as long as the hold
	# (held_hard), or inside a short rep (short_reps) when `judge` is
	# `PaceAlone`, the run's heart rate unable to carry its split (ADR 0025,
	# point 2). A run whose heart rate carries the split (`HeartRate`) keeps
	# the hold alone: its heart rate judges its short efforts.
	time_in_run_pace_intensity : List({ t : I64, v : F64 }), F64, List(I64), [PaceAlone, HeartRate] -> PowerIntensity
	time_in_run_pace_intensity = |speed_pairs, threshold, cuts, judge|
		if threshold <= 0.0 {
			{ easy_s: 0, moderate_s: 0, hard_s: 0 }
		} else {
			held = List.join(List.map(cut_at(speed_pairs, cuts), |piece| held_speeds(piece, run_hold_n)))
			bands = held_hard(List.map(held, |p| run_pace_band(p.v, threshold)), run_hold_n)
			reps =
				match judge {
					PaceAlone => short_reps(speed_pairs, threshold)
					HeartRate => Dict.empty()
				}
			coded = List.map2(held, bands, |p, b| { t: p.t, v: if (Dict.contains(reps, p.t)) band_code(Hard) else band_code(b) })
			time_in_bands(coded, |c| if (c >= 2.0) Hard else if (c >= 1.0) Moderate else Easy)
		}

	# The shortest rep the split reads on its own: the working and resting
	# reader's shortest stretch (WorkRest.min_stretch_s), under which a GPS
	# jump or a turn joins its neighbour.
	rep_min_s : U64
	rep_min_s = 15

	# Seconds either side of a second that a rep is found on, as the working
	# and resting reader smooths a run's speed (WorkRest.smooth_half_s): an
	# 11-second window, so a rep's edges move by a second or two.
	rep_smooth_half : U64
	rep_smooth_half = 5

	# A run's short reps, the seconds of each as keys. A hard effort shorter
	# than the hold, a hill repeat or a stride, holds no stretch of hard
	# held seconds as long as the hold, so held_hard reads it moderate. Read
	# on the graded 1 Hz speed itself, a rep is a stretch of rep_min_s or
	# more, and shorter than the hold, whose speed smoothed over
	# rep_smooth_half seconds either side stands at or above the hard line,
	# a dip shorter than the smoothing window inside it (a turn) read as
	# part of it, and that clears two tests no GPS noise passes. Its own
	# mean speed stands above the hard line by more than one GPS step over
	# its length (Pace.gps_step_m), the most a step can move it; and the
	# hold's length of samples before it and after it each runs below the
	# easy line (run_easy_below) by more than one step over the hold. ADR
	# 0008's detector requires the same of a structure, recoveries that are
	# easy, and on a recording whose distance is right to within a step a
	# run held under the hard line passes neither: a steady run in zone 3
	# has no easy running beside its fast moments, and its fastest stretch
	# cannot clear the line by a step. A GPS jump inside an easy run lasts
	# a few seconds, under rep_min_s.
	short_reps : List({ t : I64, v : F64 }), F64 -> Dict(I64, Bool)
	short_reps = |xs, threshold| {
		line = threshold * run_hard_from
		easy = threshold * run_easy_below
		hold = run_hold_n
		n = List.len(xs)
		prefix = Intervals.prefix_sums(List.map(xs, |x| x.v))
		mean = |lo, hi| Intervals.range_mean(prefix, lo, hi)
		step = |w| Pace.gps_step_m / w.to_f64()
		smooth = List.map_with_index(xs, |_, i| mean(if (i >= rep_smooth_half) i - rep_smooth_half else 0, (i + rep_smooth_half + 1).min(n)))
		List.fold(
			joined_runs(above_runs(List.map(smooth, |v| v >= line)), 2 * rep_smooth_half + 1),
			Dict.empty(),
			|acc, r| {
				len = r.hi - r.lo
				rep = len >= rep_min_s and len < hold and mean(r.lo, r.hi) >= line + step(len)
				flanked = r.lo >= hold and r.hi + hold <= n and mean(r.lo - hold, r.lo) <= easy - step(hold) and mean(r.hi, r.hi + hold) <= easy - step(hold)
				if rep and flanked {
					List.fold(List.sublist(xs, { start: r.lo, len }), acc, |d, x| Dict.insert(d, x.t, Bool.True))
				} else {
					acc
				}
			},
		)
	}

	# Index ranges with every gap shorter than `gap` between two of them
	# closed, the two read as one.
	joined_runs : List({ lo : U64, hi : U64 }), U64 -> List({ lo : U64, hi : U64 })
	joined_runs = |runs, gap|
		List.fold(
			runs,
			[],
			|acc, r|
				match List.last(acc) {
					Ok(p) if r.lo - p.hi < gap => List.append(List.drop_last(acc, 1), { lo: p.lo, hi: r.hi })
					_ => List.append(acc, r)
				},
		)

	# The index ranges [lo, hi) of each run of True in a list of flags.
	above_runs : List(Bool) -> List({ lo : U64, hi : U64 })
	above_runs = |flags| {
		walked = List.fold(
			List.map_with_index(flags, |f, i| { f, i }),
			{ out: [], open: Err(Closed) },
			|acc, x|
				match acc.open {
					Err(_) => if (x.f) { out: acc.out, open: Ok(x.i) } else acc
					Ok(lo) => if (x.f) acc else { out: List.append(acc.out, { lo, hi: x.i }), open: Err(Closed) }
				},
		)
		match walked.open {
			Ok(lo) => List.append(walked.out, { lo, hi: List.len(flags) })
			Err(_) => walked.out
		}
	}

	band_code : [Easy, Moderate, Hard] -> F64
	band_code = |b|
		match b {
			Easy => 0.0
			Moderate => 1.0
			Hard => 2.0
		}

	# The bands with every stretch of hard seconds shorter than `n` in a row
	# read as moderate. A held pace is the mean of `n` samples, so a stretch
	# of it above the hard line shorter than `n` is shorter than one window:
	# a single GPS step entering and leaving the window makes such a stretch,
	# where a run held at hard pace for a window holds the stretch for the
	# window's whole length. A run held a few percent under the line crosses
	# it this way again and again without running a hard second.
	held_hard : List([Easy, Moderate, Hard]), U64 -> List([Easy, Moderate, Hard])
	held_hard = |bands, n| {
		is_hard = |b|
			match b {
				Hard => Bool.True
				_ => Bool.False
			}
		same = |a, b| if (is_hard(a) or is_hard(b)) is_hard(a) == is_hard(b) else band_code(a) == band_code(b)
		walked = List.fold(
			bands,
			{ runs: [], cur: Err(NoRun) },
			|acc, b|
				match acc.cur {
					Ok(r) if same(r.band, b) => { runs: acc.runs, cur: Ok({ band: r.band, len: r.len + 1 }) }
					Ok(r) => { runs: List.append(acc.runs, r), cur: Ok({ band: b, len: 1 }) }
					Err(_) => { runs: acc.runs, cur: Ok({ band: b, len: 1 }) }
				},
		)
		runs =
			match walked.cur {
				Ok(r) => List.append(walked.runs, r)
				Err(_) => walked.runs
			}
		List.join(List.map(runs, |r| List.repeat(if (is_hard(r.band) and r.len < n) Moderate else r.band, r.len)))
	}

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

	# HR zone ceilings from a lactate-threshold heart rate, by Friel's percentages
	# of LTHR (85 / 89 / 94 / 99), whole bpm. Zone 5 is everything above z4_max,
	# so the threshold itself sits at the bottom of zone 5. One rule for every
	# sport: the LTHR it scales is the sport's own, from that sport's test.
	lthr_zone_bounds : F64 -> { z1_max : F64, z2_max : F64, z3_max : F64, z4_max : F64 }
	lthr_zone_bounds = |lthr| {
		r = |pct| (lthr * pct).round_to_i64_try().ok_or(0).to_f64()
		{ z1_max: r(0.85), z2_max: r(0.89), z3_max: r(0.94), z4_max: r(0.99) }
	}

	# ── power zones: the shared table in core.Units, so the CLI and the
	# window draw the same edges
	power_zones : F64 -> List({ z : Str, name : Str, lo_w : F64, hi_w : F64 })
	power_zones = |ftp| Units.power_zones(ftp)
}

# ── tests ───────────────────────────────────────────────────────────

# THE gap-cap guarantee: a gap longer than
# max_sample_gap_s must contribute AT MOST max_sample_gap_s, never its full length. Two
# samples 100 s apart, both hard, credit 30 s of hard work — not 100. Without this cap a
# paused ride would bank the whole stop as whatever intensity resumed after it.
expect {
	far_apart = [{ t: 0.I64, v: 300.0.F64 }, { t: 100.I64, v: 300.0.F64 }]
	r = Intensity.time_in_power_intensity(far_apart, 250.0)
	r.hard_s == 30 and r.easy_s == 0 and r.moderate_s == 0
}

# the same cap on the pace path — one implementation, so one guarantee
expect {
	far_apart = [{ t: 0.I64, v: 5.0.F64 }, { t: 100.I64, v: 5.0.F64 }]
	r = Intensity.time_in_pace_intensity(far_apart, 4.0)
	r.hard_s == 30
}

# a gap exactly AT the cap is fully credited — the boundary is inclusive
expect {
	at_cap = [{ t: 0.I64, v: 300.0.F64 }, { t: 30.I64, v: 300.0.F64 }]
	Intensity.time_in_power_intensity(at_cap, 250.0).hard_s == 30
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
	pi = Intensity.time_in_power_intensity(ride, 250.0)
	pi.easy_s == 59 and pi.moderate_s == 0 and pi.hard_s == 0
}

# a hard effort still lands in hard, and real pedalling either side is not lost
expect {
	ride = List.map_with_index(List.repeat(0.0, 61), |_, i| { t: (i).to_i64_wrap(), v: 240.0.F64 })
	pi = Intensity.time_in_power_intensity(ride, 250.0)
	pi.hard_s == 60 and pi.easy_s == 0
}

# time_in_zones: 1 Hz samples, 10s in z1 then 10s in z5
expect {
	zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }
	low = Iter.fold((1.U64..=10.U64).iter(), [], |acc, i| List.append(acc, { t: i.to_i64_wrap(), v: 100.0 }))
	high = Iter.fold((11.U64..=20.U64).iter(), [], |acc, i| List.append(acc, { t: i.to_i64_wrap(), v: 190.0 }))
	zs = Intensity.time_in_zones(List.concat(low, high), zb)
	zs.z1 == 9 and zs.z5 == 10 and zs.z2 == 0
}

# power intensity split (ftp 243): 100W=41% easy, 200W=82% moderate, 243W=100% hard
expect {
	r = Intensity.time_in_power_intensity([{ t: 0, v: 100.0 }, { t: 1, v: 100.0 }, { t: 2, v: 100.0 }], 243.0)
	r.easy_s == 2 and r.moderate_s == 0 and r.hard_s == 0
}
expect {
	r = Intensity.time_in_power_intensity([{ t: 0, v: 200.0 }, { t: 1, v: 200.0 }, { t: 2, v: 200.0 }], 243.0)
	r.moderate_s == 2 and r.easy_s == 0 and r.hard_s == 0
}
expect {
	r = Intensity.time_in_power_intensity([{ t: 0, v: 243.0 }, { t: 1, v: 243.0 }, { t: 2, v: 243.0 }], 243.0)
	r.hard_s == 2 and r.easy_s == 0 and r.moderate_s == 0
}
expect Intensity.time_in_power_intensity([{ t: 0, v: 243.0 }], 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }

# pace intensity split (threshold 4.0 m/s): easy <3.04, moderate 3.04–3.64, hard >=3.64.
# Takes (second, speed) PAIRS and sums real elapsed dt, exactly like the power path — 4
# samples one second apart are 3 intervals, not 4 "samples".
expect {
	at_1hz = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	easy = Intensity.time_in_pace_intensity(at_1hz([2.0, 2.0, 2.0, 2.0]), 4.0) == { easy_s: 3, moderate_s: 0, hard_s: 0 }
	mod = Intensity.time_in_pace_intensity(at_1hz([3.3, 3.3, 3.3, 3.3]), 4.0) == { easy_s: 0, moderate_s: 3, hard_s: 0 }
	hard = Intensity.time_in_pace_intensity(at_1hz([4.0, 4.0, 4.0, 4.0]), 4.0) == { easy_s: 0, moderate_s: 0, hard_s: 3 }
	no_threshold = Intensity.time_in_pace_intensity(at_1hz([4.0, 4.0]), 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }
	easy and mod and hard and no_threshold
}

# a 5-second recording interval is 5 seconds of work, not 1 "sample" — this is the whole
# point of taking pairs: the pace path agrees with the power path on what a second is
expect {
	coarse = [{ t: 0.I64, v: 4.0.F64 }, { t: 5.I64, v: 4.0.F64 }, { t: 10.I64, v: 4.0.F64 }]
	Intensity.time_in_pace_intensity(coarse, 4.0) == { easy_s: 0, moderate_s: 0, hard_s: 10 }
}

# ── a run's split on running pace bands ──
# Each run below is a phone's GPS recording of it (Pace.gps_run: a sample
# every 1 to 3 s, distance in 7 m steps, stops at lights), split as analyze
# splits a run without heart rate: the graded speed on a flat course, cut
# where the pace detector's segments begin, its short reps read by pace.
gps_split : { time : List(F64), dist : List(F64) }, F64 -> Intensity.PowerIntensity
gps_split = |r, threshold| {
	flat = List.repeat(0.0, List.len(r.time))
	segs = Intervals.detect_segments(Pace.pace_detect_1s(r.time, r.dist, flat, Sampled("Run")), Intervals.detect_pace_params)
	Intensity.time_in_run_pace_intensity(Pace.pace_speed_1s(r.time, r.dist, flat, Sampled("Run")), threshold, Intensity.segment_cuts(segs), PaceAlone)
}

gps_run_split : List({ secs : I64, cms : I64 }), F64 -> Intensity.PowerIntensity
gps_run_split = |legs, threshold| gps_split(Pace.gps_run(877, legs, Pace.gps_stops), threshold)

# the same recording with a road's turns and GPS jumps (Pace.gps_rough)
gps_rough_split : List({ secs : I64, cms : I64 }), F64 -> Intensity.PowerIntensity
gps_rough_split = |legs, threshold| gps_split(Pace.gps_record(877, Pace.gps_rough(Pace.gps_seconds(legs)), Pace.gps_stops), threshold)

# the bands' edges: easy below 0.88 of threshold speed, hard from 0.95
expect List.map([3.5, 3.52, 3.79, 3.8], |v| Intensity.run_pace_band(v, 4.0)) == [Easy, Moderate, Moderate, Hard]

# an hour at Daniels' easy pace, 0.80 of threshold speed, is easy throughout
expect {
	r = gps_run_split([{ secs: 3600, cms: 320 }], 4.0)
	r.easy_s >= 3600 and r.moderate_s == 0 and r.hard_s == 0
}

# twenty minutes at threshold between ten-minute easy legs reads hard for
# the block and easy for the legs
expect {
	r = gps_run_split([{ secs: 600, cms: 320 }, { secs: 1200, cms: 400 }, { secs: 600, cms: 320 }], 4.0)
	r.hard_s >= 1190 and r.hard_s <= 1230 and r.easy_s >= 1190 and r.moderate_s <= 30
}

# A five-minute block run at the speed the fake athletes run their hard
# blocks, 1.05 of the threshold their bests derive (0.95 of it), between
# easy legs at 0.72 of it, as phone-runner and gaps record it: the block's
# own seconds are hard, so it holds the 300 s a hard session needs.
expect {
	r = gps_run_split([{ secs: 600, cms: 272 }, { secs: 300, cms: 400 }, { secs: 900, cms: 272 }], 3.8)
	r.hard_s >= 300 and r.hard_s <= 310 and r.moderate_s <= 10
}

# an easy hour at 0.72 of threshold speed, the GPS stepping its distance,
# turning and jumping, holds no hard second and no moderate one
expect {
	r = gps_rough_split([{ secs: 3600, cms: 288 }], 4.0)
	r.easy_s >= 3600 and r.moderate_s == 0 and r.hard_s == 0
}

# no threshold, no split
expect gps_run_split([{ secs: 600, cms: 320 }], 0.0) == { easy_s: 0, moderate_s: 0, hard_s: 0 }

# a series cut at two seconds keeps every sample once, in order, in three
# pieces; a cut past the series or before it adds no piece
expect {
	at_1hz = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	s = at_1hz([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
	ts = |pieces| List.map(pieces, |p| List.map(p, |x| x.t))
	ts(Intensity.cut_at(s, [2, 4])) == [[0, 1], [2, 3], [4, 5]] and ts(Intensity.cut_at(s, [0, 9])) == [[0, 1, 2, 3, 4, 5]] and ts(Intensity.cut_at(s, [])) == [[0, 1, 2, 3, 4, 5]]
}

# each second held over the samples ending at it; the first seconds over the
# series' first window, and a series shorter than the window over all of it
expect {
	at_1hz = |vals| List.map_with_index(vals, |v, i| { t: (i).to_i64_wrap(), v })
	held = |vals, w| List.map(Intensity.held_speeds(at_1hz(vals), w), |p| p.v)
	held([1.0, 2.0, 3.0, 4.0], 2) == [1.5, 1.5, 2.5, 3.5] and held([1.0, 3.0], 30) == [2.0, 2.0] and held([], 30) == []
}

# LTHR 172 -> zone ceilings 146 / 153 / 162 / 170
expect {
	z = Intensity.lthr_zone_bounds(172.0)
	(z.z1_max - 146.0).abs() < 0.001 and (z.z2_max - 153.0).abs() < 0.001 and (z.z3_max - 162.0).abs() < 0.001 and (z.z4_max - 170.0).abs() < 0.001
}

# per-sport HR zone keys mirror the FTP idiom; the global key is the fallback
expect Intensity.hr_zone_key(2, "Soccer") == "hr_z2_max_soccer"
expect Intensity.hr_zone_key(4, "Ride") == "hr_z4_max_ride"
expect Intensity.hr_zone_key(1, "StandUpPaddling") == "hr_z1_max_standuppaddling"
expect Intensity.hr_zone_key_global(3) == "hr_z3_max"

# ── the families doctor names as judged on the global zones ──
gz_row : Str, Bool -> { sport : Str, refused : Bool }
gz_row = |sport, refused| { sport, refused }

rowing_keys : List(Str)
rowing_keys = ["hr_z1_max_rowing", "hr_z2_max_rowing", "hr_z3_max_rowing", "hr_z4_max_rowing"]

# rides and rows on one set: both named, the family with refusals first, each
# with its counts and the exact keys that would give it zones of its own
expect {
	got = Intensity.global_zone_families(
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
	alone = Intensity.global_zone_families(rowing_keys, [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True)])
	shared = Intensity.global_zone_families(rowing_keys, [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True), gz_row("Run", Bool.True)])
	alone == [] and List.map(shared, |f| f.family) == ["Run", "Ride"]
}

# one key short is still the global set for that zone, and only the missing
# key is named
expect {
	got = Intensity.global_zone_families(["hr_z1_max_rowing", "hr_z2_max_rowing", "hr_z4_max_rowing"], [gz_row("Ride", Bool.False), gz_row("Rowing", Bool.True)])
	List.map(got, |f| (f.family, f.keys)) == [("Rowing", ["hr_z3_max_rowing"]), ("Ride", ["hr_z1_max_ride", "hr_z2_max_ride", "hr_z3_max_ride", "hr_z4_max_ride"])]
}

# within a family, a sport type with its own zones drops out while its sibling
# without them stays, keys and count alike
expect {
	virtual = ["hr_z1_max_virtualrow", "hr_z2_max_virtualrow", "hr_z3_max_virtualrow", "hr_z4_max_virtualrow"]
	got = Intensity.global_zone_families(virtual, [gz_row("VirtualRow", Bool.True), gz_row("Rowing", Bool.True), gz_row("Run", Bool.False)])
	List.map(got, |f| (f.family, f.sports, f.sessions, f.refused, f.keys)) == [("Rowing", ["Rowing"], 1, 1, rowing_keys), ("Run", ["Run"], 1, 0, ["hr_z1_max_run", "hr_z2_max_run", "hr_z3_max_run", "hr_z4_max_run"])]
}

# one endurance family on the global set reads it alone: lifting beside it is
# strength-like and does not count, nor does an empty sport type, and no
# sessions at all names nothing
expect Intensity.global_zone_families([], [gz_row("Ride", Bool.True), gz_row("GravelRide", Bool.False), gz_row("WeightTraining", Bool.False), gz_row("", Bool.False)]) == []
expect Intensity.global_zone_families([], []) == []

# power zones: 7 zones; Z4 (threshold) is 91-105% FTP
expect {
	zs = Intensity.power_zones(200.0)
	z4 = List.get(zs, 3).ok_or({ z: "", name: "", lo_w: 0.0, hi_w: 0.0 })
	List.len(zs) == 7 and (z4.lo_w - 182.0).abs() < 0.001 and (z4.hi_w - 210.0).abs() < 0.001
}

# Z1 opens at 0, Z7 is open above (hi_w = 0 sentinel)
expect {
	zs = Intensity.power_zones(243.0)
	z1 = List.first(zs).ok_or({ z: "", name: "", lo_w: 9.0, hi_w: 0.0 })
	z7 = List.last(zs).ok_or({ z: "", name: "", lo_w: 0.0, hi_w: 9.0 })
	(z1.lo_w).abs() < 0.001 and (z7.hi_w).abs() < 0.001
}

# The same block over twelve recordings, each sampled on its own draw: a
# recording places the block's edges only to within its samples, so one
# reads a few seconds over and another a few under, and none is cut short
# by the hold: their mean is the block's 300 s within 2.
expect {
	seeds = [877, 1, 2, 3, 42, 99, 1234, 5555, 7, 8, 9, 10]
	reads = List.map(seeds, |s| (gps_split(Pace.gps_run(s, [{ secs: 600, cms: 272 }, { secs: 300, cms: 400 }, { secs: 900, cms: 272 }], Pace.gps_stops), 3.8)).hard_s)
	mean = List.fold(reads, 0.I64, |a, x| a + x).to_f64() / List.len(reads).to_f64()
	(mean - 300.0).abs() <= 2.0 and List.all(reads, |x| x >= 290 and x <= 310)
}

# A steady hour at 0.92 of threshold speed, zone 3, three points under the
# hard line, over twelve recordings in phone-runner's and gaps' habits,
# split as a run without heart rate is: a 7 m step moves the held pace by
# more than that margin, but never for a whole window at a time, so no
# recording holds a hard stretch, and no fast moment is a short rep, none
# having easy running beside it or clearing the line by a step, so none is
# a hard session. With the road's GPS jumps (Pace.gps_rough) each jump
# holds a stretch, and still none reaches 300 s; nor does a 20-minute
# tempo at the same pace between easy legs.
expect {
	seeds = [877, 1, 2, 3, 42, 99, 1234, 5555, 7, 8, 9, 10]
	steady = |s| (gps_split(Pace.gps_run(s, [{ secs: 3600, cms: 350 }], Pace.gps_stops), 3.8)).hard_s
	rough = |s| (gps_split(Pace.gps_record(s, Pace.gps_rough(Pace.gps_seconds([{ secs: 3600, cms: 350 }])), Pace.gps_stops), 3.8)).hard_s
	tempo = |s| (gps_split(Pace.gps_run(s, [{ secs: 600, cms: 272 }, { secs: 1200, cms: 350 }, { secs: 600, cms: 272 }], Pace.gps_stops), 3.8)).hard_s
	List.all(seeds, |s| steady(s) < 300 and rough(s) < 300 and tempo(s) < 300)
}

# five one-minute repeats at 1.2 of threshold speed, shorter than the
# detector's hold and so not segments of their own, still read hard: each
# holds its pace above the line for longer than the window
expect {
	rep = [{ secs: 60, cms: 460 }, { secs: 120, cms: 272 }]
	legs = List.join([[{ secs: 600, cms: 272 }], rep, rep, rep, rep, [{ secs: 60, cms: 460 }, { secs: 600, cms: 272 }]])
	(gps_run_split(legs, 3.8)).hard_s >= 300
}

# a hard stretch one short of the window reads moderate, one of the window's
# length stays hard, and easy and moderate seconds keep their bands
expect {
	got = Intensity.held_hard(List.join([List.repeat(Hard, 2), [Easy], List.repeat(Hard, 3), [Moderate]]), 3)
	List.map(got, Intensity.band_code) == [1.0, 1.0, 0.0, 2.0, 2.0, 2.0, 1.0]
}

# Twelve 25 s hill repeats and six 20 s strides at 1.2 of threshold
# speed, shorter than the hold, between easy running at 0.72 of it, read
# their reps' seconds hard when the run's heart rate cannot carry its
# split, on the GPS recordings phone-runner and gaps carry, twelve sample
# draws with and without the road's turns and jumps: the hills read 300 s
# give or take a draw's edges and the hold's own stretches, the strides
# 120 s less a stride that a turn cuts under rep_min_s. A run whose heart
# rate carries the split keeps the hold alone, and reads them moderate.
expect {
	hills = List.join(List.map(List.repeat({}, 12), |_| [{ secs: 25, cms: 456 }, { secs: 60, cms: 272 }]))
	strides = List.join(List.map(List.repeat({}, 6), |_| [{ secs: 20, cms: 456 }, { secs: 90, cms: 272 }]))
	around = |reps| List.join([[{ secs: 600, cms: 272 }], reps, [{ secs: 600, cms: 272 }]])
	seeds = [877, 1, 2, 3, 42, 99, 1234, 5555, 7, 8, 9, 10]
	clean = |s, legs| (gps_split(Pace.gps_run(s, legs, Pace.gps_stops), 3.8)).hard_s
	rough = |s, legs| (gps_split(Pace.gps_record(s, Pace.gps_rough(Pace.gps_seconds(legs)), Pace.gps_stops), 3.8)).hard_s
	within = |got, lo, hi| got >= lo and got <= hi
	strapped = {
		r = Pace.gps_run(877, around(hills), Pace.gps_stops)
		flat = List.repeat(0.0, List.len(r.time))
		segs = Intervals.detect_segments(Pace.pace_detect_1s(r.time, r.dist, flat, Sampled("Run")), Intervals.detect_pace_params)
		Intensity.time_in_run_pace_intensity(Pace.pace_speed_1s(r.time, r.dist, flat, Sampled("Run")), 3.8, Intensity.segment_cuts(segs), HeartRate)
	}
	List.all(seeds, |s| within(clean(s, around(hills)), 270, 350) and within(rough(s, around(hills)), 270, 350) and within(clean(s, around(strides)), 110, 130) and within(rough(s, around(strides)), 95, 130))
		and strapped.hard_s == 0 and strapped.moderate_s > 0
}
