import Metrics
Progress :: [].{
	# ── a session against the athlete's own history ─────────────────────
	# Repeated-workout progress and the lens it is read through, trends and
	# percent changes, and the personal-baseline bands two sessions compare
	# within. Pure: no I/O.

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
			{ early: Metrics.mean(List.take_first(xs, k)), late: Metrics.mean(List.take_last(xs, k)) }
		}
	}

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
	ProgressRow : { name : Str, date : Str, sport : Str, distance_m : F64, moving_time : I64, np_w : F64, avg_hr : F64, avg_hr_scored : F64, rpe : F64, output_kj : F64, load : F64, np_source : Str, decoupling_pct : F64, decoupling_known : Bool, id : I64 }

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

	# ── progress lens: which "am I improving?" metric fits this workout ──
	# Power sports compare Efficiency Factor; distance sports without power compare
	# aerobic efficiency (speed per heartbeat); rated sessions (strength/HIIT/yoga)
	# compare RPE — and for a FIXED workout, a dropping RPE means you adapted, so
	# that lens is lower-is-better. Chosen by what data the group actually carries.
	Lens : [Ef, SpeedHr, Rpe]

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
				if r.np_w > 0.0 and Metrics.valid_hr(r.avg_hr_scored) and np_like(r.np_source) {
					Ok(r.np_w / r.avg_hr_scored)
				} else {
					Err(Unscorable)
				}
			SpeedHr =>
				if r.distance_m > 0.0 and Metrics.valid_hr(r.avg_hr_scored) and r.moving_time > 0 {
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

	expect Progress.max_real_gap([], 0, 103) == 103
	# one dropped ride inside the span, so neither real leg is a break
	expect Progress.max_real_gap([62], 0, 103) == 62
	# ...and a real break survives a dropped ride sitting inside it
	expect Progress.max_real_gap([10], 0, 200) == 190
	# the largest step wins wherever it falls, not the first or last
	expect Progress.max_real_gap([5, 100], 0, 110) == 95
}

# ── tests ───────────────────────────────────────────────────────────

# lens selection: power ride -> Ef, run with pace+HR -> SpeedHr, rated strength -> Rpe
expect {
	row = |sport, np, dist, mt, rpe| { name: "X", date: "2025-01-01", sport, distance_m: dist, moving_time: mt, np_w: np, avg_hr: 150.0, avg_hr_scored: 150.0, rpe, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Progress.progress_lens([row("Ride", 200.0, 0.0, 3600, 0.0)]) == Ef
		and Progress.progress_lens([row("Run", 0.0, 10000.0, 3000, 0.0)]) == SpeedHr
		and Progress.progress_lens([row("WeightTraining", 0.0, 0.0, 2700, 7.0)]) == Rpe
		and Progress.progress_lens([row("Workout", 0.0, 0.0, 2700, 0.0)]) == Unscorable
}

# EF is only comparable between rows whose np_w really is NORMALIZED power. Our stream NP and
# Strava weighted watts qualify; plain avg_watts does not — it is a different metric wearing
# the same column, and trending it against NP invents an improvement. Same watts, same HR:
# provenance alone decides.
expect {
	row = |lm| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: 200.0, avg_hr: 150.0, avg_hr_scored: 150.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: lm, decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Progress.lens_score(Ef, row("power_stream")).is_ok()
		and Progress.lens_score(Ef, row("avg_watts")).is_err()
		and Progress.lens_score(Ef, row("weighted_watts")).is_ok()
}

# ...and the same two lenses refuse an IMPOSSIBLE heart rate. `valid_hr`'s own
# expects pin the predicate, not its use; these are the only guard on the lenses
# themselves using it instead of `avg_hr > 0.0`.
expect {
	hr_row = |hr| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 12000.0, moving_time: 3600, np_w: 200.0, avg_hr: hr, avg_hr_scored: hr, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	Progress.lens_score(Ef, hr_row(150.0)).is_ok()
		and Progress.lens_score(Ef, hr_row(18.0)).is_err()
		and Progress.lens_score(SpeedHr, hr_row(150.0)).is_ok()
		and Progress.lens_score(SpeedHr, hr_row(18.0)).is_err()
}

# ...and that the lenses read `avg_hr_scored` rather than `avg_hr`. Every other
# fixture sets the two equal — the one shape that cannot tell them apart. These rows
# disagree in BOTH directions, so neither substitution passes: stored impossible with
# a fine stream must SCORE from the stream (200/147.7); stored fine with an
# impossible stream must REFUSE, not fall back to the summary.
expect {
	split = |stored, stream| { name: "X", date: "2025-01-01", sport: "Ride", distance_m: 12000.0, moving_time: 3600, np_w: 200.0, avg_hr: stored, avg_hr_scored: stream, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	scored = match Progress.lens_score(Ef, split(86.4, 147.7)) {
		Ok(v) => v
		Err(_) => 0.0
	}
	(scored - 200.0 / 147.7).abs() < 0.000001
		and Progress.lens_score(Ef, split(150.0, 18.0)).is_err()
		and Progress.lens_score(SpeedHr, split(86.4, 147.7)).is_ok()
		and Progress.lens_score(SpeedHr, split(150.0, 18.0)).is_err()
}

# EF = NP/HR; RPE is lower-is-better
expect {
	r = { name: "X", date: "d", sport: "Ride", distance_m: 0.0, moving_time: 3600, np_w: 300.0, avg_hr: 150.0, avg_hr_scored: 150.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	(Progress.lens_score(Ef, r).ok_or(0.0) - 2.0).abs() < 0.001 and Progress.lens_higher_better(Ef) and !(Progress.lens_higher_better(Rpe))
}

expect Progress.is_auto_name("Morning Ride") and Progress.is_auto_name("Lunch Gravel Ride") and !(Progress.is_auto_name("45 min Power Zone Ride with Matt Wilpers"))

# group_progress: adjacent same-name rows fold into one group per workout
expect {
	pr = |name, date, dist| { name, date, sport: "Ride", distance_m: dist, moving_time: 3600, np_w: 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	gs = Progress.group_progress([pr("A", "2025-01-01", 0.0), pr("A", "2025-02-01", 0.0), pr("B", "2025-03-01", 0.0)])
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
	pr = |name, date, dist| { name, date, sport: "Ride", distance_m: dist, moving_time: 3600, np_w: 100.0, avg_hr: 100.0, avg_hr_scored: 100.0, rpe: 0.0, output_kj: 0.0, load: 0.0, np_source: "power_stream", decoupling_pct: 0.0, decoupling_known: False, id: 0 }
	exact = Progress.anchor_filter({ name: "Class X", rows: [pr("Class X", "2025-01-01", 0.0)] }, "2025-01-01")
	gated = Progress.anchor_filter({ name: "Morning Ride", rows: [pr("Morning Ride", "2025-01-01", 20000.0), pr("Morning Ride", "2025-02-01", 21000.0), pr("Morning Ride", "2025-03-01", 40000.0)] }, "2025-01-01")
	lone = Progress.anchor_filter({ name: "Morning Ride", rows: [pr("Morning Ride", "2025-01-01", 0.0), pr("Morning Ride", "2025-02-01", 21000.0)] }, "2025-01-01")
	off = Progress.anchor_filter({ name: "Class X", rows: [pr("Class X", "2025-01-01", 0.0)] }, "2025-09-09")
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

# pct_change: a real baseline measures; a zero baseline is NoBaseline, not 0% — the
# same answer for both would report "first week ever" as "load steady (0%)"
expect {
	measured = match Progress.pct_change(2.0, 3.0) {
		Ok(p) => (p - 50.0).abs() < 0.001
		Err(_) => 1 == 0
	}
	no_baseline = match Progress.pct_change(0.0, 3.0) {
		Err(NoBaseline) => 1 == 1
		Ok(_) => 1 == 0
	}
	# a negative baseline is equally meaningless, not a huge negative percentage
	negative = match Progress.pct_change(-5.0, 3.0) {
		Err(NoBaseline) => 1 == 1
		Ok(_) => 1 == 0
	}
	measured and no_baseline and negative
}

# bar scaling: lo -> 1 block, hi -> all blocks, degenerate range -> all blocks
expect Progress.scale_to_blocks(1.2, 1.2, 1.8, 12) == 1 and Progress.scale_to_blocks(1.8, 1.2, 1.8, 12) == 12 and Progress.scale_to_blocks(1.5, 1.5, 1.5, 12) == 12

# trend_ends: first third avg vs last third avg (rising series -> late > early)
expect {
	e = Progress.trend_ends([1.0, 1.0, 1.0, 2.0, 2.0, 2.0])
	(e.early - 1.0).abs() < 0.001 and (e.late - 2.0).abs() < 0.001
}

# single point: early == late == that point (no trend)
expect {
	e = Progress.trend_ends([1.5])
	(e.early - 1.5).abs() < 0.001 and (e.late - 1.5).abs() < 0.001
}

# ── stimulus spacing: dedup, sort, upper median; honest Unknown below
# two distinct dates
expect {
	Progress.median_gap_days([100, 103, 107, 110]) == Known(3)
		and Progress.median_gap_days([110, 100, 103, 107]) == Known(3)
		and Progress.median_gap_days([100, 100, 104]) == Known(4)
		and Progress.median_gap_days([100]) == Unknown
		and Progress.median_gap_days([]) == Unknown
		and Progress.median_gap_days([100, 101]) == Known(1)
}

# ── baseline primitives: fixed band edges are symmetric and total;
# percentile is direction-free rank, exact at the edges
expect {
	Progress.duration_band(2699) == { lo: 1200, hi: 2700 }
		and Progress.duration_band(2700) == { lo: 2700, hi: 4500 }
		and Progress.duration_band(0) == { lo: 0, hi: 1200 }
		and Progress.duration_band(90000) == { lo: 7200, hi: 8640000 }
		and Progress.duration_band(90000) == Progress.duration_band(2000000)
		and Progress.duration_band(2650) == Progress.duration_band(1250)
}

expect {
	Progress.percentile_of([1.0, 2.0, 3.0, 4.0], 4.0) == 100
		and Progress.percentile_of([1.0, 2.0, 3.0, 4.0], 1.0) == 25
		and Progress.percentile_of([1.0, 2.0, 3.0, 4.0], 0.5) == 0
		and Progress.percentile_of([1.0, 2.0, 3.0, 4.0], 2.5) == 50
		and Progress.percentile_of([5.0], 5.0) == 100
		and Progress.percentile_of([], 1.0) == 0
}

# rep bands separate workouts that session bands would merge: a 3x2min
# VO2 set and a 3x12min threshold block are not the same session shape
expect {
	Progress.rep_duration_band(120) != Progress.rep_duration_band(720)
		and Progress.rep_duration_band(720) == { lo: 600, hi: 900 }
		and Progress.rep_duration_band(180) == { lo: 180, hi: 360 }
		and Progress.rep_duration_band(59) == { lo: 0, hi: 60 }
		and Progress.rep_duration_band(3600) == { lo: 1800, hi: 86400 }
		# symmetric: two durations in one band agree about each other
		and Progress.rep_duration_band(610) == Progress.rep_duration_band(890)
		# and the session-scale rule really would have merged them
		and Progress.duration_band(120) == Progress.duration_band(720)
}

# the float gate and the integer gate are the SAME gate. Mutating either alone
# fails here, which is what the census's exactness claim rests on.
expect {
	num = Progress.anchor_uniformity_num
	den = Progress.anchor_uniformity_den
	ratio = (num).to_f64() / (den).to_f64()
	same = (ratio - Progress.anchor_uniformity_max).abs() < 0.0001
	# exercised at the boundary in both directions
	inside = Progress.is_uniform_reps(100, 160)
	outside = !(Progress.is_uniform_reps(100, 161))
	# A zero shortest rep is UNMEASURED, not perfectly uniform. The (0, 600)
	# case is already False from the arithmetic alone, so it does NOT exercise
	# the guard -- (0, 0) is the one that does, and it is the guard's only pin.
	zero_not_uniform = !(Progress.is_uniform_reps(0, 600)) and !(Progress.is_uniform_reps(0, 0))
	same and inside and outside and zero_not_uniform
}
