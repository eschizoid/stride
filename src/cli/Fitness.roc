import Dates
import Metrics
import core.Load
Fitness :: [].{
	# ── load over days, weeks and seasons ───────────────────────────────
	# Fitness, fatigue and form as of a day, the ramp and the form trend, the
	# form bands, weekly rollups, season blocks (ADR 0011) and fitness per
	# sport family. Pure: no I/O.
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

	# ── daily load recurrence (CTL/ATL EWMA) ────────────────────────────
	# The recurrence and its two factors live in core.Load, which the window
	# also reads; these are the engine's spellings of them. The expects that
	# pin the factors against `Metrics.exp_neg` and the 42-day convergence
	# sit with them, in this module.
	ctl_alpha : F64
	ctl_alpha = Load.ctl_alpha
	atl_alpha : F64
	atl_alpha = Load.atl_alpha

	# a Mon-Sun week (epoch days) is still running from its Monday through its
	# Sunday, Sunday included
	week_in_progress : I64, I64, I64 -> Bool
	week_in_progress = |today, mon, sun| today >= mon and today <= sun

	load_step : { ctl_prev : F64, atl_prev : F64, tss : F64 } -> { ctl : F64, atl : F64, tsb : F64 }
	load_step = Load.step

	# ── where fitness and fatigue start (ADR 0029) ──────────────────────
	# The recurrence needs a value for the day before the history. Zero is
	# right for an athlete whose training begins with the history, and wrong
	# for one whose history begins while training is under way: fatigue
	# reaches that athlete's level within days and fitness within months, so
	# the opening weeks read as a large fatigue debt and a steep ramp the
	# athlete never had. Coggan's performance manager chart starts from a
	# fitness and fatigue the athlete enters, conventionally the recent
	# daily load, and stride takes that load from the history itself: the
	# mean daily load of the lighter fortnight of its opening four weeks, for
	# fitness and fatigue alike, so form starts at zero. The lighter
	# fortnight is the load the athlete held across the whole opening, so a
	# single large session cannot set the seed. The walk still starts on the
	# history's first day, so a seed placed before an unscored first session
	# decays through it as any rest day does.
	#
	# The opening is the four weeks from the first day that carries load: a
	# history whose first sessions went unscored carries nothing before that
	# day to read. It is seeded only when both fortnights carry load, since
	# an opening that stops after its first fortnight shows no load held.
	# A load that rises steadily from nothing across the four weeks puts a
	# third of the second fortnight's load in the first; a steady load puts
	# the same in both. The cut sits halfway between, at two thirds: a first
	# fortnight carrying less than two thirds of the second's is a start from
	# nothing, and fitness starts at zero. The load cannot tell an athlete
	# who trained before the history from one who began with it at a steady
	# load, so a steady opening is seeded either way, and the start is
	# labelled. A history whose opening is not yet four weeks long cannot be
	# read either way, and starts at zero until it is.
	opening_days : I64
	opening_days = Load.opening_days

	FitnessStart : [Seeded(F64), Rising, Pending]

	# `loads` is the history's load one entry per day, its first day first,
	# rest days as zero, through the last day the series is walked to.
	fitness_start : List(F64) -> FitnessStart
	fitness_start = |loads| {
		opening = List.drop_first(loads, (opening_offset(loads)).to_u64_wrap())
		if (List.len(opening)).to_i64_wrap() < opening_days {
			Pending
		} else {
			f = opening_fortnights(loads)
			if (f.early > 0.0 and f.late > 0.0 and f.early * 3.0 >= f.late * 2.0) Seeded(f.early.min(f.late) / (opening_days // 2).to_f64()) else Rising
		}
	}

	# the days before the first that carries load, where the opening begins
	opening_offset : List(F64) -> I64
	opening_offset = |loads|
		match List.find_first_index(loads, |t| t > 0.0) {
			Ok(i) => (i).to_i64_wrap()
			Err(_) => (List.len(loads)).to_i64_wrap()
		}

	# the load of the opening's first fortnight and of its second, as far
	# as `loads` reaches
	opening_fortnights : List(F64) -> { early : F64, late : F64 }
	opening_fortnights = |loads| {
		opening = List.drop_first(loads, (opening_offset(loads)).to_u64_wrap())
		half = (opening_days // 2).to_u64_wrap()
		{ early: List.sum(List.take_first(opening, half)), late: List.sum(List.take_first(List.drop_first(opening, half), half)) }
	}

	# the value fitness and fatigue both start from: the seed, or zero
	start_load : FitnessStart -> F64
	start_load = |s|
		match s {
			Seeded(v) => v
			Rising => 0.0
			Pending => 0.0
		}

	# snake_case, enum-stable: the payload's `fitness_start.start` and the
	# `load_start.start` column
	start_code : FitnessStart -> Str
	start_code = |s|
		match s {
			Seeded(_) => "seeded"
			Rising => "zero_rising"
			Pending => "zero_pending"
		}

	# ── form interpretation (the published TSB bands, ADR 0030) ─────────
	# NAMES the modeled state; never prescribes. The engine sees modeled load only, not
	# sleep, illness, soreness or life stress, so a band cannot know what the athlete
	# should do next. State here; prescriptions come from the coach (ADR 0000, ADR 0012).
	#
	# The band is an IDENTITY, separate from wording: `days_in_band` asks "same band?",
	# and comparing rendered strings would let a wording change silently merge two
	# bands into one streak. The bands and their words live in core.Load, which the
	# window's form chip reads too, so both surfaces say one thing about one value.
	FormBand : Load.FormBand

	form_band : F64 -> FormBand
	form_band = Load.form_band

	# snake_case, enum-stable: clients switch on these, so renaming or removing one is a
	# contract change, and a new band adds an id. An id keeps its place in the order of
	# the bands rather than the words of its name: `high_modeled_fatigue` is the band below
	# -30, `modeled_fatigue_building` -30 to -10, `very_fresh` +15 to +25, and
	# `fitness_falling` above +25. The schemas of `summary` and `analyze` state each range.
	form_state : F64 -> Str
	form_state = |tsb|
		match form_band(tsb) {
			VeryHighFatigue => "high_modeled_fatigue"
			BlockFatigue => "modeled_fatigue_building"
			Balanced => "balanced"
			Fresh => "fresh"
			TaperFresh => "very_fresh"
			FitnessFalling => "fitness_falling"
		}

	form_label : F64 -> Str
	form_label = Load.form_label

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

	# ── fitness per sport family ────────────────────────────────────────
	# The combined CTL/ATL recurrence, run once per family over that
	# family's own scored load. A family's walk starts on its first loaded
	# day, so it has no entry before it was ever trained rather than a zero
	# that reads as detraining, and a day without its load decays it as a
	# rest day decays the combined series. When the combined series starts
	# seeded (fitness_start), each family that carried load in the opening
	# starts on the history's first day from its own share of the seed: its
	# opening load over the opening's days. The recurrence is linear in load
	# and in its start, and the shares sum to the seed, so on any day the
	# families' CTLs sum to the combined CTL and their ATLs to the combined
	# ATL.
	#
	# Families with load inside [lo, hi] are reported one by one, in the
	# order their first load arrives in `loads`. The families last trained
	# before the window are walked the same way and reported as one
	# remainder (Earlier), so on any day the families listed and the
	# remainder sum to the combined series. Form is never split (core
	# Load.split_parts says why).
	FamilyDay : { family : Str, load : F64, ctl : F64, atl : F64 }

	# The families with no load inside a window, summed on one day: their
	# fitness and fatigue, `known` false and both zero while none of them has
	# started by that day (ADR 0009).
	Earlier : { known : Bool, ctl : F64, atl : F64 }

	# The history's first day, where its walk starts; the first day of its
	# opening (opening_offset); the seed, zero unless the series starts
	# seeded; and the opening's whole load, which the seed is shared over.
	Opening : { first_day : I64, opening_day : I64, seed : F64, opening_load : F64 }

	# a family's share of the seed: the seed times the family's part of the
	# opening's load, so the shares sum to the seed; zero when the series
	# starts from zero
	family_seed : Opening, List({ day : I64, family : Str, tss : F64 }) -> F64
	family_seed = |opening, fam_loads|
		if opening.seed > 0.0 and opening.opening_load > 0.0 {
			List.fold(fam_loads, 0.0, |t, l| if (l.day >= opening.opening_day and l.day < opening.opening_day + opening_days) t + l.tss else t) * opening.seed / opening.opening_load
		} else {
			0.0
		}

	family_fitness : Opening, List({ day : I64, family : Str, tss : F64 }), I64, I64 -> List({ day : I64, families : List(FamilyDay), earlier : Earlier })
	family_fitness = |opening, loads, lo, hi| {
		scored = List.keep_if(loads, |l| l.tss > 0.0)
		names = List.fold(scored, [], |acc, l| if (List.contains(acc, l.family)) acc else List.append(acc, l.family))
		active = List.keep_if(names, |n| List.any(scored, |l| l.family == n and l.day >= lo and l.day <= hi))
		walk = |n| family_walk(opening, List.keep_if(scored, |l| l.family == n), n, lo, hi)
		series = List.map(active, walk)
		rest = List.map(List.drop_if(names, |n| List.contains(active, n)), walk)
		span = if (hi >= lo) (hi - lo + 1).to_u64_wrap() else 0
		Iter.fold(
			(0.U64..<span).iter(),
			[],
			|acc, i| {
				d = lo + (i).to_i64_wrap()
				left = List.keep_oks(rest, |s| Dict.get(s, d))
				earlier : Earlier
				earlier = { known: !(List.is_empty(left)), ctl: List.fold(left, 0.0, |t, f| t + f.ctl), atl: List.fold(left, 0.0, |t, f| t + f.atl) }
				List.append(acc, { day: d, families: List.keep_oks(series, |s| Dict.get(s, d)), earlier })
			},
		)
	}

	family_walk : Opening, List({ day : I64, family : Str, tss : F64 }), Str, I64, I64 -> Dict(I64, FamilyDay)
	family_walk = |opening, fam_loads, family, lo, hi| {
		by_day = List.fold(fam_loads, Dict.empty(), |acc, l| Dict.insert(acc, l.day, Dict.get(acc, l.day).ok_or(0.0) + l.tss))
		seed = family_seed(opening, fam_loads)
		start = if (seed > 0.0) opening.first_day else List.fold(fam_loads, hi, |m, l| m.min(l.day))
		span = if (hi >= start) (hi - start + 1).to_u64_wrap() else 0
		Iter.fold(
			(0.U64..<span).iter(),
			{ ctl: seed, atl: seed, out: Dict.empty() },
			|acc, i| {
				d = start + (i).to_i64_wrap()
				tss = Dict.get(by_day, d).ok_or(0.0)
				step = load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss })
				out = if (d >= lo) Dict.insert(acc.out, d, { family, load: tss, ctl: step.ctl, atl: step.atl }) else acc.out
				{ ctl: step.ctl, atl: step.atl, out }
			},
		).out
	}

	# Each family's fitness and fatigue on day `hi`, for every family with
	# load in [lo, hi] (family_fitness), beside the last day in that span it
	# carried load: the fittest family first, and families of equal fitness
	# in the order family_fitness lists them. Beside them, the remainder on
	# `hi`: the families last trained before `lo`, so the families and the
	# remainder sum to the combined fitness and fatigue on that day.
	family_standing : Opening, List({ day : I64, family : Str, tss : F64 }), I64, I64 -> { families : List({ family : Str, ctl : F64, atl : F64, last_day : I64 }), earlier : Earlier }
	family_standing = |opening, loads, lo, hi| {
		none : Earlier
		none = { known: Bool.False, ctl: 0.0, atl: 0.0 }
		on_hi = match List.last(family_fitness(opening, loads, lo, hi)) {
			Ok(d) => d
			Err(_) => { day: hi, families: [], earlier: none }
		}
		last_of = |fam| List.fold(loads, lo, |m, l| if (l.family == fam and l.tss > 0.0 and l.day <= hi) m.max(l.day) else m)
		ranked = List.map_with_index(on_hi.families, |f, i| { family: f.family, ctl: f.ctl, atl: f.atl, last_day: last_of(f.family), i })
		sorted = List.sort_with(ranked, |a, b| if (a.ctl > b.ctl) Before else if (a.ctl < b.ctl) After else if (a.i < b.i) Before else if (a.i > b.i) After else Same)
		{ families: List.map(sorted, |r| { family: r.family, ctl: r.ctl, atl: r.atl, last_day: r.last_day }), earlier: on_hi.earlier }
	}
}

# ── tests ───────────────────────────────────────────────────────────

# CTL/ATL convergence over MANY days — every other load test walks a single step, which
# cannot catch a wrong time constant. 42 consecutive days at TSS 100 from zero:
#   CTL = 100 * (1 - e^-1) = 63.21   (one full time constant — the textbook 63.2%)
#   ATL = 100 * (1 - e^-6) = 99.75   (six of its own, essentially converged)
# With the correct alpha these ARE the closed-form values; a 1/tau factor gives 63.66
# and 99.85, close enough to look right, which is why the pin is to the closed form.
# TSB is deeply negative because fatigue has caught up and fitness has not.
expect {
	final = Iter.fold((0.U64..<42).iter(), { ctl: 0.0.F64, atl: 0.0.F64, tsb: 0.0.F64 }, |acc, _|
		Fitness.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: 100.0 }))
	(final.ctl - 63.21).abs() < 0.05
		and (final.atl - 99.75).abs() < 0.05
		and (final.tsb - (final.ctl - final.atl)).abs() < 0.001
		and final.tsb < -30.0
}

# a rest day decays both: no TSS means CTL and ATL both fall, and ATL falls faster (7 vs 42),
# so form RISES on rest — the whole point of the model
expect {
	trained = Iter.fold((0.U64..<42).iter(), { ctl: 0.0.F64, atl: 0.0.F64, tsb: 0.0.F64 }, |acc, _|
		Fitness.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: 100.0 }))
	rested = Fitness.load_step({ ctl_prev: trained.ctl, atl_prev: trained.atl, tss: 0.0 })
	rested.ctl < trained.ctl and rested.atl < trained.atl and rested.tsb > trained.tsb
}

# Sun Jul 26 and Mon Jul 27 2026 land in different Monday-aligned weeks
expect {
	sun = Dates.days_from_civil(2026, 7, 26)
	mon = Dates.days_from_civil(2026, 7, 27)
	weeks = Fitness.weekly_rollup([
		{ days: sun, tss: 50.0, ctl: 20.0, atl: 25.0, tsb: -5.0 },
		{ days: mon, tss: 70.0, ctl: 21.0, atl: 27.0, tsb: -6.0 },
	])
	List.len(weeks) == 2 and (List.last(weeks).ok_or({ week_start: 0, tss: 0, sessions: 0, ctl_end: 0, tsb_end: 0 })).week_start == mon
}

# same-week days aggregate: tss sums, sessions count trained days, end values stick
expect {
	tue = Dates.days_from_civil(2026, 7, 21)
	wed = Dates.days_from_civil(2026, 7, 22)
	weeks = Fitness.weekly_rollup([
		{ days: tue, tss: 73.0, ctl: 24.0, atl: 31.0, tsb: -2.0 },
		{ days: wed, tss: 0.0, ctl: 23.0, atl: 27.0, tsb: -8.0 },
	])
	w = List.first(weeks).ok_or({ week_start: 0, tss: 0, sessions: 9, ctl_end: 0, tsb_end: 0 })
	List.len(weeks) == 1 and w.sessions == 1 and (w.tss - 73.0).abs() < 0.001 and (w.tsb_end - (-8.0)).abs() < 0.001 and w.week_start == Dates.days_from_civil(2026, 7, 20)
}

# load_step: same-day form (tsb = today's ctl - today's atl); a rest day (tss 0)
# decays both, fatigue (7d) faster than fitness (42d)
expect {
	s = Fitness.load_step({ ctl_prev: 50.0, atl_prev: 60.0, tss: 0.0 })
	# decay by the true EWMA factor via the module constants — one source of truth
	(s.ctl - 50.0 * (1.0 - Fitness.ctl_alpha)).abs() < 0.001
		and (s.atl - 60.0 * (1.0 - Fitness.atl_alpha)).abs() < 0.001
		and (s.tsb - (s.ctl - s.atl)).abs() < 0.001 # tsb reconciles same-day
		and (60.0 - s.atl) > (50.0 - s.ctl) # fatigue shed more than fitness on a rest day
}

# load_step: a hard day (tss above both) raises fitness and fatigue, and form
# drops negative same-day because fatigue jumps faster than fitness
expect {
	s = Fitness.load_step({ ctl_prev: 20.0, atl_prev: 20.0, tss: 90.0 })
	s.ctl > 20.0 and s.atl > 20.0 and s.atl > s.ctl
		and (s.tsb - (s.ctl - s.atl)).abs() < 0.001 and s.tsb < 0.0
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
	match Fitness.form_delta_7d(series, 107) {
		Known(d) => (d - 7.0).abs() < 0.001
		Unknown => False
	}
}

# the anchor is the latest day AT OR BEFORE the target, so a gap in the series still
# answers — 105 has no row, 103 is the standing value
expect {
	series = [{ day: 98, tsb: -4.0 }, { day: 103, tsb: -10.0 }]
	match Fitness.form_delta_7d(series, 105) {
		Known(d) => (d - (-6.0)).abs() < 0.001
		Unknown => False
	}
}

# Short history is Unknown, NOT a fabricated swing. Nothing reaches back to day 93, and
# reporting -6 - 0 = -6 here would invent a week-long plunge out of an empty series.
expect {
	series = [{ day: 100, tsb: -6.0 }]
	match Fitness.form_delta_7d(series, 100) {
		Known(_) => False
		Unknown => True
	}
}

# genuinely level is Known(0), and must stay distinguishable from Unknown above
expect {
	series = [{ day: 93, tsb: -8.0 }, { day: 100, tsb: -8.0 }]
	match Fitness.form_delta_7d(series, 100) {
		Known(d) => (d).abs() < 0.001
		Unknown => False
	}
}

# ── form band duration ───────────────────────────────────────────────
# 16 days inside -30..-10 without ever leaving. The values DRIFT (-27.5 up to -10.1)
# rather than repeating, because that is what real TSB does and because a constant
# fixture cannot tell band identity from value equality — an implementation comparing
# `v == now` instead of `form_band(v) == band_now` would pass a constant fixture and
# then return 1 every day in production, silently emitting nothing.
expect {
	series = [
		# day 99 sits in a DIFFERENT band, so the streak has a real left edge and the walk
		# stops because the band changed rather than because the series ran out. Without
		# it the answer is AtLeast(16) — correct, but it would not exercise Known at all.
		{ day: 99, tsb: -31.0 },
		{ day: 100, tsb: -27.5 },
		{ day: 101, tsb: -26.1 },
		{ day: 102, tsb: -24.4 },
		{ day: 103, tsb: -22.8 },
		{ day: 104, tsb: -21.2 },
		{ day: 105, tsb: -19.6 },
		{ day: 106, tsb: -18.1 },
		{ day: 107, tsb: -16.5 },
		{ day: 108, tsb: -15.0 },
		{ day: 109, tsb: -13.4 },
		{ day: 110, tsb: -12.9 },
		{ day: 111, tsb: -11.3 },
		{ day: 112, tsb: -10.8 },
		{ day: 113, tsb: -10.4 },
		{ day: 114, tsb: -10.2 },
		{ day: 115, tsb: -10.1 },
	]
	match Fitness.days_in_band(series, 115) {
		Known(n) => n == 16
		AtLeast(_) => False
		Unknown => False
	}
}

# -10.1 and -10.0 are a tenth apart and in DIFFERENT bands (-10.0 closes the balanced
# range). This is the sharpest test of band-vs-value: any implementation comparing
# magnitudes rather than labels calls these the same and returns 2.
expect {
	series = [{ day: 100, tsb: -10.1 }, { day: 101, tsb: -10.0 }]
	match Fitness.days_in_band(series, 101) {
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
	match Fitness.days_in_band(series, 114) {
		Known(n) => n == 2
		AtLeast(_) => False
		Unknown => False
	}
}

# a GAP ends the streak rather than being stepped over: nothing is known about day 113
expect {
	series = [{ day: 112, tsb: -11.0 }, { day: 114, tsb: -11.4 }]
	match Fitness.days_in_band(series, 114) {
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
	match Fitness.days_in_band(series, 102) {
		AtLeast(n) => n == 3
		Known(_) => False
		Unknown => False
	}
}

# no series reaching the anchor at all is Unknown, not a streak of 0 or 1
expect {
	match Fitness.days_in_band([], 114) {
		Known(_) => False
		AtLeast(_) => False
		Unknown => True
	}
}

# The anchor day itself must be present. A series ending BEFORE the anchor is Unknown —
# not Known(1) borrowed from an older day, which is what an at-or-before anchor would produce.
expect {
	match Fitness.days_in_band([{ day: 100, tsb: -11.0 }], 114) {
		Known(_) => False
		AtLeast(_) => False
		Unknown => True
	}
}

# the labels NAME the state and never prescribe
# Band BOUNDARIES, pinned exactly. Samples sitting far from the edges let every
# comparator here (<= vs <) survive any mutation, so these sit ON the edges and a
# tenth past them. It matters more than it would for prose: days_in_band derives
# identity from form_band, so a boundary that shifts by one comparator silently
# changes streak COUNTS.
expect Fitness.form_band(-30.0) == BlockFatigue # "below -30" leaves -30 out
expect Fitness.form_band(-30.1) == VeryHighFatigue
expect Fitness.form_band(-10.0) == Balanced # -10 closes the -10 to +10 range
expect Fitness.form_band(-10.1) == BlockFatigue
expect Fitness.form_band(10.0) == Balanced # +10 closes the -10 to +10 range
expect Fitness.form_band(10.1) == Fresh
expect Fitness.form_band(14.9) == Fresh
expect Fitness.form_band(15.0) == TaperFresh # +15 opens the +15 to +25 range
expect Fitness.form_band(25.0) == TaperFresh # "above +25" leaves +25 out
expect Fitness.form_band(25.1) == FitnessFalling

expect Fitness.form_label(-40.0) == "very high fatigue, beyond a usual training block"
expect Fitness.form_label(-20.0) == "fatigue typical of a training block"
expect Fitness.form_label(-9.0) == "balanced"
expect Fitness.form_label(12.0) == "fresh"
expect Fitness.form_label(20.0) == "fresh, as after a taper"
expect Fitness.form_label(30.0) == "fresh for long enough that fitness is falling"
# the summary verdict at form -18.3 names the band the window chip names for
# the same value (Hud.form_band, in the window's own expects)
expect Fitness.form_label(-18.3) == "fatigue typical of a training block"

# ── ramp rates: weekly CTL delta, honest 0 on short history ──
# a steady +5/wk build: 28 days back is 20 lower, so both numbers agree at 5
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 93, ctl: 45.0 }, { day: 86, ctl: 40.0 }, { day: 79, ctl: 35.0 }, { day: 72, ctl: 30.0 }]
	r = Fitness.ramp_rates(series, 100)
	(r.ramp_7d - 5.0).abs() < 0.001 and (r.ramp_28d_avg - 5.0).abs() < 0.001
}
# one spike week on a flat month: the WEEK is 20, the 4-week average only 5 — the pair
# is what separates a spike from a sustained build; neither number does it alone
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 93, ctl: 30.0 }, { day: 86, ctl: 30.0 }, { day: 79, ctl: 30.0 }, { day: 72, ctl: 30.0 }]
	r = Fitness.ramp_rates(series, 100)
	(r.ramp_7d - 20.0).abs() < 0.001 and (r.ramp_28d_avg - 5.0).abs() < 0.001
}
# short history: nothing 7 days back, so the honest answer is 0 — NOT today's whole CTL
expect {
	series = [{ day: 100, ctl: 42.0 }, { day: 99, ctl: 40.0 }]
	r = Fitness.ramp_rates(series, 100)
	(r.ramp_7d).abs() < 0.001 and (r.ramp_28d_avg).abs() < 0.001
}
# no history at all
expect {
	r = Fitness.ramp_rates([], 100)
	(r.ramp_7d).abs() < 0.001 and (r.ramp_28d_avg).abs() < 0.001
}
# a detraining block reads negative rather than clamping to 0
expect {
	series = [{ day: 100, ctl: 30.0 }, { day: 93, ctl: 40.0 }]
	r = Fitness.ramp_rates(series, 100)
	(r.ramp_7d + 10.0).abs() < 0.001
}
# a gap in the series resolves to the most recent day AT OR BEFORE the target, matching
# the SQL the caller uses, rather than skipping to a later row
expect {
	series = [{ day: 100, ctl: 50.0 }, { day: 90, ctl: 20.0 }]
	r = Fitness.ramp_rates(series, 100)
	(r.ramp_7d - 30.0).abs() < 0.001
}

# ── season blocks (ADR 0011) ────────────────────────────────────────
# A block is bounded by ABSENCE. These pin the boundary rule itself, because
# every wrong definition considered still produces plausible-looking output.
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 3.I64, complete: True }
	# three trained weeks, two weeks off, two more: exactly one gap at the
	# default threshold, so two blocks
	bs = Fitness.season_blocks([w(0, 100.0), w(1, 120.0), w(2, 140.0), w(5, 90.0), w(6, 95.0)], 2)
	two = List.len(bs) == 2
	sizes = List.map(bs, |b| b.weeks) == [3, 2]
	loads = match List.first(bs) {
		Ok(b) => (b.total_load - 360.0).abs() < 0.001
		Err(_) => False
	}
	# ONE week off is training through, not a boundary -- a rest week is part
	# of a block, which is the whole reason the threshold is two
	one_off = List.len(Fitness.season_blocks([w(0, 100.0), w(2, 120.0)], 2)) == 1
	# a week PRESENT with zero load is absence: daily_load carries rest days
	# so CTL can decay, and counting them as training would erase every gap
	zero_is_absence = List.len(Fitness.season_blocks([w(0, 100.0), w(1, 0.0), w(2, 0.0), w(3, 120.0)], 2)) == 2
	two and sizes and loads and one_off and zero_is_absence
}

# a block's trend is a measured slope, and is withheld where it cannot mean anything
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	rising = Fitness.season_blocks([w(0, 100.0), w(1, 200.0), w(2, 300.0), w(3, 400.0)], 2)
	up = match List.first(rising) {
		# +100 TSS/week, perfectly linear
		Ok(b) => b.trend_known and (b.slope - 100.0).abs() < 0.001 and (b.r2 - 1.0).abs() < 0.001
		Err(_) => False
	}
	falling = Fitness.season_blocks([w(0, 400.0), w(1, 300.0), w(2, 200.0)], 2)
	down = match List.first(falling) {
		Ok(b) => (b.slope + 100.0).abs() < 0.001
		Err(_) => False
	}
	# a flat block has a real zero slope, NOT an unknown one -- "no trend" is
	# an answer, and r2 is 0 because there is no variance to explain
	flat = Fitness.season_blocks([w(0, 200.0), w(1, 200.0), w(2, 200.0)], 2)
	level = match List.first(flat) {
		Ok(b) => b.trend_known and (b.slope).abs() < 0.001 and (b.r2).abs() < 0.001
		Err(_) => False
	}
	# two weeks: r2 would be 1 by construction and the slope is just the
	# difference, so neither is published (the same rule the CP fit uses)
	pair = Fitness.season_blocks([w(0, 100.0), w(1, 300.0)], 2)
	withheld = match List.first(pair) {
		Ok(b) => !(b.trend_known) and (b.slope).abs() < 0.001
		Err(_) => False
	}
	# a noisy block still reports its slope, with a low r2 saying so
	noisy = Fitness.season_blocks([w(0, 100.0), w(1, 400.0), w(2, 150.0), w(3, 380.0)], 2)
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
	gapped = Fitness.season_blocks([w(0, 100.0), w(1, 200.0), w(3, 400.0), w(4, 500.0)], 2)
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
	closed_b = Fitness.season_blocks(full, 2)
	open_b = Fitness.season_blocks(List.append(full, w(4, 30.0, False)), 2)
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
	would_collapse = match List.first(Fitness.season_blocks(List.append(full, w(4, 30.0, True)), 2)) {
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
	clean = Fitness.season_blocks([w(0, 100.0), w(1, 200.0), w(2, 300.0), w(3, 400.0)], 2)
	exact = match List.first(clean) {
		Ok(b) => (b.fitted_start - 100.0).abs() < 0.001 and (b.fitted_end - 400.0).abs() < 0.001
		Err(_) => False
	}
	# a NOISY block with a low r2 still has endpoints far apart: a low r2 is
	# scattered weeks, not the absence of a trend
	noisy = Fitness.season_blocks([w(0, 300.0), w(1, 120.0), w(2, 260.0), w(3, 80.0), w(4, 200.0), w(5, 40.0)], 2)
	declined = match List.first(noisy) {
		Ok(b) => b.r2 < 0.6 and b.fitted_start - b.fitted_end > 100.0
		Err(_) => False
	}
	# and a block with no trend has endpoints that agree
	flat = Fitness.season_blocks([w(0, 200.0), w(1, 200.0), w(2, 200.0)], 2)
	level = match List.first(flat) {
		Ok(b) => (b.fitted_start - b.fitted_end).abs() < 0.001
		Err(_) => False
	}
	exact and declined and level
}

# degenerate inputs produce no blocks rather than a fabricated one
expect {
	w = |wk, tss| { week_start: wk * 7, tss, sessions: 1.I64, complete: True }
	Fitness.season_blocks([], 2) == []
		and Fitness.season_blocks([w(0, 0.0), w(1, 0.0)], 2) == []
		# a single trained week IS a block -- one week of training happened
		and List.len(Fitness.season_blocks([w(0, 100.0)], 2)) == 1
		# and a continuous run is ONE block however long, never subdivided to look
		# more useful (ADR 0011: splitting fabricates the boundary)
		and List.len(Fitness.season_blocks(Iter.fold((0.I64..<47).iter(), [], |acc, i| List.append(acc, w(i, 200.0))), 2)) == 1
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
	(Fitness.ctl_alpha - ctl_true).abs() < 0.0000000003
		and (Fitness.atl_alpha - atl_true).abs() < 0.0000000003
}

# ── the engine/coach boundary, pinned ───────────────────────────────
# Stride describes state; it never prescribes. These expects iterate every
# band's label, short form and state id and fail if coaching vocabulary
# appears in any of them.
expect {
	tsbs = [-35.0, -20.0, -2.0, 12.0, 20.0, 30.0]
	labels = List.join([List.map(tsbs, Fitness.form_label), List.map(tsbs, Load.form_short), List.map(tsbs, Fitness.form_state)])
	List.all(labels, |l| !(Metrics.has_coaching_language(l)))
}

# form_state is a stable enum: exactly these six ids, snake_case, one per band, in the
# order of the bands
expect {
	ids = List.map([-35.0, -20.0, -2.0, 12.0, 20.0, 30.0], Fitness.form_state)
	ids == ["high_modeled_fatigue", "modeled_fatigue_building", "balanced", "fresh", "very_fresh", "fitness_falling"]
}

# Sunday is the last day of a running week, not a past one
expect Fitness.week_in_progress(20410, 20404, 20410)
expect Fitness.week_in_progress(20404, 20404, 20410) and !(Fitness.week_in_progress(20411, 20404, 20410)) and !(Fitness.week_in_progress(20403, 20404, 20410))

# ── fitness per sport family ────────────────────────────────────────

# Rides from day 0, runs from day 7, one swim on day 1 only, and a strength
# family with no scored load. Over the window days 5..12 the swim (no load in
# the window) is the remainder and the strength family (none at all) is
# nowhere; the run is absent before its first load and present after it;
# and on every day the families' CTL and ATL and the remainder's sum to the
# combined recurrence over the same loads.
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
	days = Fitness.family_fitness(unseeded, loads, 5, 12)
	combined = combined_walk(loads, 0, 13)
	sums_match = List.all(days, |d| sums_to(d, List.get(combined, (d.day).to_u64_wrap()).ok_or({ ctl: -1.0, atl: -1.0, tsb: 0.0 })))
	swim = Fitness.family_walk(unseeded, [{ day: 1, family: "Swim", tss: 40.0 }], "Swim", 5, 12)
	swim_is_rest = List.all(days, |d| d.earlier.known and Dict.get(swim, d.day) == Ok({ family: "Swim", load: 0.0, ctl: d.earlier.ctl, atl: d.earlier.atl }))
	names = |d| List.map(d.families, |f| f.family)
	first = List.first(days).ok_or(no_day)
	day10 = List.get(days, 5).ok_or(no_day)
	List.len(days) == 8
		and first.day == 5
		and names(first) == ["Ride"]
		and names(day10) == ["Ride", "Run"]
		and List.all(day10.families, |f| if (f.family == "Run") (f.load - 30.0).abs() < 0.001 else (f.load - 80.0).abs() < 0.001)
		and sums_match
		and swim_is_rest
}

# a window holding no load at all reports no family on any day, not zeros,
# and the family trained before it is the remainder
expect {
	days = Fitness.family_fitness(unseeded, [{ day: 0, family: "Ride", tss: 100.0 }], 30, 31)
	List.len(days) == 2 and List.all(days, |d| List.is_empty(d.families) and d.earlier.known and d.earlier.ctl > 0.0 and d.earlier.atl > 0.0)
}

# At every window length, from one day to the whole history, the families
# listed and the remainder sum to the combined series on every day of the
# window, and the remainder is known exactly when a family that had started
# by that day is left out of the list, holding zero when it is not.
expect {
	loads = [
		{ day: 0, family: "Ride", tss: 100.0 },
		{ day: 1, family: "Swim", tss: 40.0 },
		{ day: 3, family: "Ride", tss: 60.0 },
		{ day: 7, family: "Run", tss: 50.0 },
		{ day: 9, family: "Rowing", tss: 25.0 },
		{ day: 10, family: "Ride", tss: 80.0 },
		{ day: 10, family: "Run", tss: 30.0 },
	]
	combined = combined_walk(loads, 0, 16)
	List.all(
		List.map_with_index(List.repeat(0, 16), |_, i| (i).to_i64_wrap()),
		|lo| {
			days = Fitness.family_fitness(unseeded, loads, lo, 15)
			List.all(
				days,
				|d| {
					listed = List.map(d.families, |f| f.family)
					left_out = List.any(loads, |l| l.day <= d.day and !(List.contains(listed, l.family)))
					sums_to(d, List.get(combined, (d.day).to_u64_wrap()).ok_or({ ctl: -1.0, atl: -1.0, tsb: 0.0 }))
						and d.earlier.known == left_out
						and (left_out or (d.earlier.ctl == 0.0 and d.earlier.atl == 0.0))
				},
			)
		},
	)
}

# The standing on a span's last day is that day's family fitness and
# fatigue, fittest first, each family beside the last day it carried load:
# over days 5..12 a ride base of 240 sits above a run of 80 begun on day 7,
# the swim last trained on day 1 is the remainder, the strength family with
# no scored load is nowhere, and the values are the ones family_fitness
# walks for day 12.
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
	s = Fitness.family_standing(unseeded, loads, 5, 12)
	day12 = List.last(Fitness.family_fitness(unseeded, loads, 5, 12)).ok_or(no_day)
	walked = |fam| List.fold(day12.families, { ctl: -1.0, atl: -1.0 }, |v, f| if (f.family == fam) { ctl: f.ctl, atl: f.atl } else v)
	List.map(s.families, |r| r.family) == ["Ride", "Run"]
		and List.map(s.families, |r| r.last_day) == [9, 10]
		and List.all(s.families, |r| (r.ctl - (walked(r.family)).ctl).abs() < 0.000001 and (r.atl - (walked(r.family)).atl).abs() < 0.000001)
		and List.all(s.families, |r| r.ctl > 0.0 and r.atl > 0.0)
		and s.earlier == day12.earlier
		and s.earlier.known
}

# the order is fitness, not the order the families arrive in, and families
# of equal fitness keep their arrival order; a span with no load lists no
# family and leaves every family in the remainder
expect {
	s = Fitness.family_standing(unseeded, [{ day: 0, family: "Ride", tss: 20.0 }, { day: 0, family: "Run", tss: 90.0 }, { day: 1, family: "Rowing", tss: 20.0 }, { day: 1, family: "Swim", tss: 20.0 }], 0, 3)
	gone = Fitness.family_standing(unseeded, [{ day: 0, family: "Ride", tss: 100.0 }], 30, 31)
	List.map(s.families, |r| r.family) == ["Run", "Rowing", "Swim", "Ride"]
		and !(s.earlier.known)
		and List.map((Fitness.family_standing(unseeded, [{ day: 0, family: "Swim", tss: 20.0 }, { day: 0, family: "Rowing", tss: 20.0 }], 0, 3)).families, |r| r.family) == ["Swim", "Rowing"]
		and List.is_empty(gone.families)
		and gone.earlier.known
}

# the family expects above walk a series that starts from zero
unseeded : Fitness.Opening
unseeded = { first_day: 0, opening_day: 0, seed: 0.0, opening_load: 0.0 }

# a day with no family and nothing left out, for a lookup that misses
no_day : { day : I64, families : List(Fitness.FamilyDay), earlier : Fitness.Earlier }
no_day = { day: 0, families: [], earlier: { known: Bool.False, ctl: 0.0, atl: 0.0 } }

# the combined recurrence over every family's load, from zero on day `from`,
# one entry a day for `n` days
combined_walk : List({ day : I64, family : Str, tss : F64 }), I64, U64 -> List({ ctl : F64, atl : F64, tsb : F64 })
combined_walk = |loads, from, n|
	Iter.fold(
		(0.U64..<n).iter(),
		[],
		|acc, i| {
			d = from + (i).to_i64_wrap()
			tss = List.fold(loads, 0.0, |t, l| if (l.day == d) t + l.tss else t)
			prev = List.last(acc).ok_or({ ctl: 0.0, atl: 0.0, tsb: 0.0 })
			List.append(acc, Fitness.load_step({ ctl_prev: prev.ctl, atl_prev: prev.atl, tss }))
		},
	)

# whether a day's families and remainder sum to the combined day, fitness
# and fatigue, within 1e-6
sums_to : { day : I64, families : List(Fitness.FamilyDay), earlier : Fitness.Earlier }, { ctl : F64, atl : F64, tsb : F64 } -> Bool
sums_to = |d, c|
	(List.fold(d.families, d.earlier.ctl, |t, f| t + f.ctl) - c.ctl).abs() < 0.000001
		and (List.fold(d.families, d.earlier.atl, |t, f| t + f.atl) - c.atl).abs() < 0.000001

# ── where fitness and fatigue start ─────────────────────────────────

# A history that opens at a steady 50 a day starts seeded at 50, so its
# first weeks read as balanced and level rather than as a fatigue debt and
# a ramp: walked from the seed, form stays at zero and fitness does not
# move; walked from zero, the same weeks read as a training block's
# fatigue and a ramp of several points a week.
expect {
	steady = List.repeat(50.0, 42)
	start = Fitness.fitness_start(steady)
	walk = |s0| List.fold(
		steady,
		[],
		|acc, t| {
			prev = List.last(acc).ok_or({ ctl: s0, atl: s0, tsb: 0.0 })
			List.append(acc, Fitness.load_step({ ctl_prev: prev.ctl, atl_prev: prev.atl, tss: t }))
		},
	)
	seeded = walk(Fitness.start_load(start))
	zero = walk(0.0)
	day = |xs, i| List.get(xs, i).ok_or({ ctl: 0.0, atl: 0.0, tsb: 0.0 })
	start == Seeded(50.0)
		and Fitness.start_code(start) == "seeded"
		and List.all(seeded, |d| Fitness.form_state(d.tsb) == "balanced" and (d.ctl - 50.0).abs() < 0.000001)
		and Fitness.form_state((day(zero, 10)).tsb) == "modeled_fatigue_building"
		and (day(zero, 13)).ctl - (day(zero, 6)).ctl > 5.0
}

# A load rising from nothing across the opening starts at zero: the first
# fortnight carries a third of the second's, under the two-thirds cut.
expect {
	ramp = List.map_with_index(List.repeat(0.0, 42), |_, i| (i).to_f64() * 2.0)
	Fitness.fitness_start(ramp) == Rising and Fitness.start_code(Rising) == "zero_rising" and Fitness.start_load(Rising) == 0.0
}

# the cut is two thirds: a first fortnight at exactly two thirds of the
# second's is seeded, from the lighter first fortnight, and a hair under it
# is not; a history with no load yet has no opening to read
expect {
	opening = |early| List.concat(List.repeat(early, 14), List.repeat(30.0, 14))
	Fitness.fitness_start(opening(20.0)) == Seeded(20.0)
		and Fitness.fitness_start(opening(19.99)) == Rising
		and Fitness.fitness_start(List.repeat(0.0, 40)) == Pending
}

# An opening seeds only when both fortnights carry load, and from the
# lighter: one 300-load session and nothing after starts at zero, where an
# opening mean would seed 10.7; 300 and then 20 a day seeds the 20 held
# across the opening, where its mean would seed 30. A one-week opening
# followed by nothing, and an empty first fortnight, start at zero too.
expect {
	one_session = List.concat([300.0], List.repeat(0.0, 27))
	then_steady = List.concat([300.0], List.repeat(20.0, 27))
	one_week = List.concat(List.repeat(40.0, 7), List.repeat(0.0, 21))
	empty_first = List.concat([1.0], List.concat(List.repeat(0.0, 13), List.repeat(50.0, 14)))
	Fitness.fitness_start(one_session) == Rising
		and Fitness.fitness_start(then_steady) == Seeded(20.0)
		and Fitness.fitness_start(one_week) == Rising
		and Fitness.fitness_start(empty_first) == Rising
}

# a history shorter than the opening is not judged yet, and starts at zero
expect Fitness.fitness_start(List.repeat(50.0, 27)) == Pending and Fitness.start_code(Pending) == "zero_pending" and Fitness.start_load(Pending) == 0.0

# Seeded, each family that trained in the opening starts on the first day
# from its own share, a family first trained after the opening starts from
# zero on its first day, and on every day the families still sum to the
# combined series walked from the whole seed.
expect {
	loads = List.concat(
		List.map_with_index(
			List.repeat(0, 28),
			|_, i| {
				d = (i).to_i64_wrap()
				{ day: 100 + d, family: if (d % 2 == 0) "Ride" else "Run", tss: if (d % 2 == 0) 60.0 else 40.0 }
			},
		),
		[{ day: 140, family: "Swim", tss: 30.0 }],
	)
	opening = { first_day: 100, opening_day: 100, seed: 50.0, opening_load: 1400.0 }
	total = List.fold(loads, 0.0, |t, l| if (l.day < 128) t + l.tss else t)
	seed = total / 28.0
	combined = Iter.fold(
		(0.U64..<50).iter(),
		[],
		|acc, i| {
			d = 100 + (i).to_i64_wrap()
			tss = List.fold(loads, 0.0, |t, l| if (l.day == d) t + l.tss else t)
			prev = List.last(acc).ok_or({ ctl: seed, atl: seed, tsb: 0.0 })
			List.append(acc, Fitness.load_step({ ctl_prev: prev.ctl, atl_prev: prev.atl, tss }))
		},
	)
	days = Fitness.family_fitness(opening, loads, 100, 149)
	sums = List.all(
		days,
		|d| {
			c = List.get(combined, (d.day - 100).to_u64_wrap()).ok_or({ ctl: -1.0, atl: -1.0, tsb: 0.0 })
			(List.fold(d.families, 0.0, |t, f| t + f.ctl) - c.ctl).abs() < 0.0001 and (List.fold(d.families, 0.0, |t, f| t + f.atl) - c.atl).abs() < 0.0001
		},
	)
	first = List.first(days).ok_or(no_day)
	run_day0 = List.fold(first.families, -1.0, |v, f| if (f.family == "Run") f.ctl else v)
	swim_before = List.any(List.keep_if(days, |d| d.day < 140), |d| List.any(d.families, |f| f.family == "Swim"))
	sums
		and (Fitness.family_seed(opening, List.keep_if(loads, |l| l.family == "Ride")) - 30.0).abs() < 0.000001
		and (run_day0 - 20.0 * (1.0 - Fitness.ctl_alpha)).abs() < 0.000001
		and !(swim_before)
		and Fitness.family_seed(unseeded, loads) == 0.0
}

# An unscored first session carries no load, so the opening begins at the
# first day that does: three empty days before a steady 50 a day still
# open established, and a history whose loaded days fall short of the
# opening is not judged yet, however long its empty start.
expect {
	late_start = List.concat(List.repeat(0.0, 3), List.repeat(50.0, 30))
	Fitness.opening_offset(late_start) == 3
		and Fitness.fitness_start(late_start) == Seeded(50.0)
		and Fitness.opening_fortnights(late_start) == { early: 700.0, late: 700.0 }
		and Fitness.fitness_start(List.concat(List.repeat(0.0, 10), List.repeat(50.0, 20))) == Pending
		and Fitness.opening_offset(List.repeat(0.0, 5)) == 5
}

# Seeded with an opening that begins after the first day, each family still
# starts on the first day from its share of the opening's load, and the
# families sum to the combined series walked from the seed on that day.
expect {
	loads = [{ day: 10, family: "Ride", tss: 0.0 }, { day: 12, family: "Ride", tss: 56.0 }, { day: 13, family: "Run", tss: 28.0 }, { day: 41, family: "Run", tss: 500.0 }]
	opening = { first_day: 10, opening_day: 12, seed: 3.0, opening_load: 84.0 }
	seed = (56.0 + 28.0) / 28.0
	combined = Iter.fold(
		(0.U64..<35).iter(),
		[],
		|acc, i| {
			d = 10 + (i).to_i64_wrap()
			tss = List.fold(loads, 0.0, |t, l| if (l.day == d) t + l.tss else t)
			prev = List.last(acc).ok_or({ ctl: seed, atl: seed, tsb: 0.0 })
			List.append(acc, Fitness.load_step({ ctl_prev: prev.ctl, atl_prev: prev.atl, tss }))
		},
	)
	days = Fitness.family_fitness(opening, loads, 10, 44)
	List.len(days) == 35
		and List.all(
			days,
			|d| {
				c = List.get(combined, (d.day - 10).to_u64_wrap()).ok_or({ ctl: -1.0, atl: -1.0, tsb: 0.0 })
				(List.fold(d.families, 0.0, |t, f| t + f.ctl) - c.ctl).abs() < 0.0001
			},
		)
}
