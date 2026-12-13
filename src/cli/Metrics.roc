import core.Series
Metrics :: [].{
	# ── the engine's shared training-science primitives ─────────────────
	# What more than one of the metrics modules reads, kept once so no two
	# copies drift: the zone types and the zone a heart rate falls in, the
	# 1 Hz stream discipline (core.Series's spellings) and the gap bound every
	# time-weighted sum uses, which heart-rate and power samples are real, and
	# the small numeric helpers. Pure: no I/O.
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

	last_or_zero : List(F64) -> F64
	last_or_zero = |xs|
		List.last(xs).ok_or(0.0)

	get_or_zero : List(F64), U64 -> F64
	get_or_zero = |xs, i|
		List.get(xs, i).ok_or(0.0)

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

	# the heart-rate zone, 1 to 5, a sample falls in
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

	# e^(-x) for x >= 0. There is no `.exp()` on this compiler — the method
	# does not exist on F64 at all, so the CTL/ATL factors in core.Load are
	# literals — but `.pow()` does exist and is correct to full double
	# precision, which is what W' balance needs (tau varies with how far below
	# CP each sample sits, so no lookup table covers the range).
	# Negative input would be e^(+x); callers pass magnitudes, and the guard
	# keeps a sign slip from silently returning a plausible number.
	exp_neg : F64 -> F64
	exp_neg = |x|
		if (x < 0.0) 1.0 else e_const.pow(0.0 - x)

	e_const : F64
	e_const = 2.718281828459045

	# mean of a float list; 0.0 on empty
	mean : List(F64) -> F64
	mean = |ys| if (List.is_empty(ys)) 0.0 else List.sum(ys) / List.len(ys).to_f64()

	# a list of names as the body of a SQL `IN (...)`, each single-quoted
	sql_names : List(Str) -> Str
	sql_names = |names| Str.join_with(List.map(names, |n| "'${n}'"), ",")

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

	# ── test helpers (used by the top-level expects) ─────────────────────

	# (Roc floats have no total equality — compare element-wise with tolerance)
	lists_approx_eq : List(F64), List(F64) -> Bool
	lists_approx_eq = |xs, ys|
		if List.len(xs) != List.len(ys) {
			False
		} else {
			List.all(List.map2(xs, ys, |a, b| (a - b).abs() < 0.001), |ok| ok)
		}
}

# ── tests ───────────────────────────────────────────────────────────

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

# zone classification against an athlete-shaped set of bounds
expect {
	zb = { z1_max: 123.0, z2_max: 153.0, z3_max: 168.0, z4_max: 183.0 }
	Metrics.zone_of(100.0, zb) == 1 and Metrics.zone_of(140.0, zb) == 2 and Metrics.zone_of(160.0, zb) == 3 and Metrics.zone_of(175.0, zb) == 4 and Metrics.zone_of(190.0, zb) == 5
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

expect Metrics.valid_hr(150.0) and !(Metrics.valid_hr(20.0)) and !(Metrics.valid_hr(230.0)) and Metrics.valid_hr(35.0) and Metrics.valid_hr(220.0)
expect Metrics.valid_watts(200.0) and Metrics.valid_watts(0.0) and Metrics.valid_watts(2500.0) and !(Metrics.valid_watts(-5.0)) and !(Metrics.valid_watts(9999.0))

expect (Metrics.mean([1.0, 2.0, 3.0]) - 2.0).abs() < 0.001 and (Metrics.mean([])).abs() < 0.001

# resample_1s_linear interpolates a cumulative stream instead of holding it: two samples
# 5 s apart, 20 m covered, must produce 4 m per second — not four zeros and a 20 m jump.
expect {
	pts = Metrics.resample_1s_linear([{ t: 0.I64, v: 0.0.F64 }, { t: 5.I64, v: 20.0.F64 }])
	List.len(pts) == 6 and List.all(pts, |p| ((p.v) - (p.t).to_f64() * 4.0).abs() < 0.001)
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
expect (Metrics.median_of([3.0, 1.0, 2.0]) - 2.0).abs() < 0.000001 and (Metrics.median_of([4.0, 1.0, 3.0, 2.0]) - 2.5).abs() < 0.000001 and Metrics.median_of([]).abs() < 0.000001
