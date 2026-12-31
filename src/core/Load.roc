# stride-core: the fitness/fatigue recurrence, shared by both binaries.
#
# The engine steps it once per day to build daily_load; the window reads the
# weekly hold level off it. One definition, because a second copy of a time
# constant is how two surfaces disagree about what a week of training did.
import Fmt
import Sports

Load :: [].{
	# One day's step of the fitness/fatigue/form model:
	#   CTL (fitness) = 42-day EWMA of daily load; ATL (fatigue) = 7-day EWMA.
	#   TSB (form)    = TODAY's fitness minus TODAY's fatigue, so tsb == ctl - atl
	#                   and a verdict printed right after `analyze` already
	#                   carries the session just uploaded.
	#
	# The discrete factor for time constant tau is a = 1 - e^(-1/tau), not 1/tau:
	# 1/tau delivers effective constants of 41.7 and 6.5 days and runs transients
	# fast while the steady state is identical. The values are literals because
	# F64 has no `.exp()` on this compiler; the engine's Fitness expects pin each
	# against its computed exponential.
	#   ctl_alpha = 1 - e^(-1/42)
	#   atl_alpha = 1 - e^(-1/7)
	ctl_alpha : F64
	ctl_alpha = 0.0235283133
	atl_alpha : F64
	atl_alpha = 0.1331221

	# The days of a history's opening, whose load says whether training was
	# already under way when the history began and, when it was, the load
	# fitness and fatigue start from (the engine's Fitness.fitness_start).
	# The family view in the engine's schema reads the same span.
	opening_days : I64
	opening_days = 28

	step : { ctl_prev : F64, atl_prev : F64, tss : F64 } -> { ctl : F64, atl : F64, tsb : F64 }
	step = |{ ctl_prev, atl_prev, tss }| {
		ctl = ctl_prev + (tss - ctl_prev) * ctl_alpha
		atl = atl_prev + (tss - atl_prev) * atl_alpha
		# same-day form: today's fitness minus today's fatigue, so the number
		# reconciles (tsb = ctl - atl) and reflects state AFTER today's training
		{ ctl, atl, tsb: ctl - atl }
	}

	# The load over `days` days that leaves CTL where it started. A day whose
	# load equals CTL is the step's fixed point (ctl + (ctl - ctl) * a = ctl),
	# so the constant daily load that holds CTL is CTL itself, and the hold
	# over a span is CTL at its start times the days it counts. A week still
	# running counts only its elapsed days, so it is held to a partial level.
	#
	# The step weighs a late day above an early one and the hold weighs every
	# day alike, so the hold can miss either way. With a = ctl_alpha and
	# r = 1 - a, a week's change in CTL is a times its loads weighted r^6 for
	# the first day down to 1 for the last, less (1 - r^7) of its start. A
	# week whose whole load lands on its first day can top its hold and still
	# lose up to (1 - r^7) - 7a*r^6 of its starting CTL (1.07%); one whose
	# whole load lands on its last day can fall short and still gain up to
	# 7a - (1 - r^7) (1.12%). Every other placement misses by less, and so
	# does a shorter span. The last expect below pins both bounds.
	hold : F64, I64 -> F64
	hold = |ctl_start, days| if (days <= 0) 0.0 else ctl_start * days.to_f64()

	# walks a span of daily loads from a starting CTL with the step above
	walk : F64, List(F64) -> F64
	walk = |ctl_start, loads| List.fold(loads, ctl_start, |c, t| (step({ ctl_prev: c, atl_prev: 0.0, tss: t })).ctl)

	# The step run forward from a known day: one row per day after `from_day`
	# through `to_day`, in order, each carrying the summed load of the
	# entries dated on it and the state the step leaves. A day no entry
	# names steps with zero load, and an entry outside the span adds
	# nothing. A span that does not run forward is empty.
	Day : { d : I64, load : F64, ctl : F64, atl : F64, tsb : F64 }

	days_from : { ctl : F64, atl : F64 }, I64, I64, List({ d : I64, tss : F64 }) -> List(Day)
	days_from = |start, from_day, to_day, loads|
		if (to_day <= from_day)
			[]
		else {
			span = (to_day - from_day).to_u64_wrap()
			Iter.fold(
				(0.U64..<span).iter(),
				{ ctl: start.ctl, atl: start.atl, out: List.with_capacity(span) },
				|acc, i| {
					d = from_day + 1 + i.to_i64_wrap()
					load = List.fold(loads, 0.0, |t, o| if (o.d == d) t + o.tss else t)
					s = step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: load })
					{ ctl: s.ctl, atl: s.atl, out: List.append(acc.out, { d, load, ctl: s.ctl, atl: s.atl, tsb: s.tsb }) }
				},
			).out
		}

	# twelve Monday weeks of a real athlete's daily load, oldest first, the
	# newest three days into its week, and the CTL the series held on the
	# Sunday before the first
	real_ctl_start : F64
	real_ctl_start = 42.2724

	real_days : List(F64)
	real_days = [0.0, 46.8, 86.8, 37.7, 64.9, 97.6, 0.0, 72.2, 39.0, 85.0, 37.8, 70.8, 75.4, 0.0, 73.4, 38.6, 80.1, 56.6, 41.3, 123.5, 63.2, 47.6, 75.2, 30.0, 94.5, 43.4, 66.1, 48.9, 0.0, 62.0, 60.5, 59.1, 55.5, 70.1, 0.0, 164.2, 38.9, 35.1, 73.3, 20.9, 0.0, 0.0, 82.6, 37.6, 78.2, 58.0, 38.6, 61.3, 76.7, 0.0, 95.9, 33.9, 67.9, 32.3, 0.0, 37.1, 82.1, 61.8, 46.6, 0.0, 64.8, 46.5, 91.6, 0.0, 192.2, 54.2, 59.2, 49.4, 88.8, 87.5, 0.0, 39.0, 81.5, 66.5, 38.3, 52.9, 0.0, 65.2, 209.8, 0.0]

	# the series cut into Monday weeks, each with the CTL it started and
	# ended on, its total load and the days it covers
	real_weeks : List({ ctl_start : F64, ctl_end : F64, total : F64, days : I64 })
	real_weeks =
		List.fold(
			List.map_with_index(real_days, |t, i| { t, i }),
			{ weeks: [], ctl: real_ctl_start },
			|acc, d| {
				c = walk(acc.ctl, [d.t])
				if d.i % 7 == 0 {
					{ weeks: List.append(acc.weeks, { ctl_start: acc.ctl, ctl_end: c, total: d.t, days: 1 }), ctl: c }
				} else {
					last = (List.last(acc.weeks)) ?? { ctl_start: acc.ctl, ctl_end: c, total: 0.0, days: 0 }
					{ weeks: List.append(List.drop_last(acc.weeks, 1), { ..last, ctl_end: c, total: last.total + d.t, days: last.days + 1 }), ctl: c }
				}
			},
		).weeks

	# the forward walk: a row per day of the span and none outside it, each
	# one step from the row before it, loads summed by day, an entry outside
	# the span ignored
	expect {
		rows = days_from({ ctl: 40.0, atl: 50.0 }, 10, 13, [{ d: 12, tss: 30.0 }, { d: 12, tss: 20.0 }, { d: 10, tss: 500.0 }, { d: 14, tss: 500.0 }])
		s1 = step({ ctl_prev: 40.0, atl_prev: 50.0, tss: 0.0 })
		s2 = step({ ctl_prev: s1.ctl, atl_prev: s1.atl, tss: 50.0 })
		s3 = step({ ctl_prev: s2.ctl, atl_prev: s2.atl, tss: 0.0 })
		near = |r, d, l, s| r.d == d and (r.load - l).abs() < 0.000001 and (r.ctl - s.ctl).abs() < 0.000001 and (r.atl - s.atl).abs() < 0.000001 and (r.tsb - s.tsb).abs() < 0.000001
		match rows {
			[a, b, c] => near(a, 11, 0.0, s1) and near(b, 12, 50.0, s2) and near(c, 13, 0.0, s3)
			_ => Bool.False
		}
	}

	# a span that does not run forward has no rows
	expect List.is_empty(days_from({ ctl: 40.0, atl: 50.0 }, 10, 10, [{ d: 10, tss: 50.0 }])) and List.is_empty(days_from({ ctl: 40.0, atl: 50.0 }, 10, 9, []))

	# a day at CTL holds CTL, and a span at the hold's daily rate ends where
	# it started, whatever its length
	expect {
		held = |c, n| (walk(c, List.repeat(hold(c, n) / n.to_f64(), n.to_u64_wrap())) - c).abs() < 0.000001
		(step({ ctl_prev: 51.6, atl_prev: 0.0, tss: 51.6 }).ctl - 51.6).abs() < 0.000001
			and held(51.6, 7)
			and held(51.6, 3)
			and held(12.0, 1)
	}

	# the running week is held to its elapsed days: three days of a week at
	# CTL 50 hold 150, not the full week's 350
	expect (hold(50.0, 3) - 150.0).abs() < 0.000001 and (hold(50.0, 7) - 350.0).abs() < 0.000001 and hold(50.0, 0) == 0.0

	# the fixture is the athlete's series: the step walks it onto the CTL each
	# week ended on, and the newest week is three days old
	expect {
		ends = List.map(real_weeks, |w| w.ctl_end)
		stored = [43.14, 44.77, 48.40, 49.87, 48.95, 48.42, 50.48, 48.55, 49.73, 53.78, 51.61, 54.33]
		List.len(ends) == 12
			and List.all(List.map2(ends, stored, |a, b| (a - b).abs() < 0.01), |ok| ok)
			and (List.last(real_weeks) ?? { ctl_start: 0.0, ctl_end: 0.0, total: 0.0, days: 0 }).days == 3
	}

	# over every week of that series, the running one included, a week whose
	# load tops its hold gained CTL and one under it lost CTL
	expect List.all(real_weeks, |w| (w.ctl_end > w.ctl_start) == (w.total > hold(w.ctl_start, w.days)))

	# the hold's miss, both ways, at its exact bound: a week's whole load on
	# its first day, a hair over its hold, loses close to (1 - r^7) - 7a*r^6
	# of its starting CTL and no more; on its last day, a hair under, it gains
	# close to 7a - (1 - r^7) and no more; and a week's load on any one day,
	# exactly at its hold, lands between the two
	expect {
		a = ctl_alpha
		r = 1.0 - a
		r6 = r * r * r * r * r * r
		lose_bound = (1.0 - r6 * r) - 7.0 * a * r6
		gain_bound = 7.0 * a - (1.0 - r6 * r)
		c = 50.0
		e = 0.000001
		days7 = [0.U64, 1, 2, 3, 4, 5, 6]
		on_day = |i, total| List.map(days7, |d| if (d == i) total else 0.0)
		lost = (c - walk(c, on_day(0, hold(c, 7) * (1.0 + e)))) / c
		gained = (walk(c, on_day(6, hold(c, 7) * (1.0 - e))) - c) / c
		(lose_bound - 0.010745).abs() < 0.000005
			and (gain_bound - 0.011180).abs() < 0.000005
			and lost > 0.0 and lost <= lose_bound and lost > lose_bound - 0.00001
			and gained > 0.0 and gained <= gain_bound and gained > gain_bound - 0.00001
			and List.all(days7, |i| (walk(c, on_day(i, hold(c, 7))) - c) / c >= 0.0 - lose_bound - 0.000000001 and (walk(c, on_day(i, hold(c, 7))) - c) / c <= gain_bound + 0.000000001)
	}

	# ── reading form aloud ────────────────────────────────────────────────
	# A fitness, fatigue or form value as a person reads it: to the tenth,
	# the way a projected day and the window's tiles print it. Every surface
	# that prints one of the three goes through here.
	reading : F64 -> Str
	reading = |x| Fmt.tenths(Fmt.tenths_of(x))

	expect reading(54.0796) == "54.1" and reading(-3.8967) == "-3.9" and reading(-0.04) == "0.0" and reading(57.97) == "58.0"

	# ── fitness and fatigue by sport ──────────────────────────────────────
	# Fitness and fatigue split by sport family, each family the recurrence
	# walked over its own load alone. The recurrence is linear, so the
	# families sum to the totals. A surface lists the families with load in
	# the span it covers, and the families trained only before that span are
	# one remainder, named earlier_sports, so the parts it writes still sum
	# to the totals. Form has no split: a family's fitness less its fatigue
	# is only that family's share of the total form and says nothing of how
	# ready the athlete is for the sport (ADR 0030).
	earlier_sports : Str
	earlier_sports = "earlier sports"

	# The parts of a split, as a surface writes them: each family by its
	# plain name (Sports.plain_name), so one sport has one name on every
	# surface, in the order given, then the remainder while it is known and
	# either of its readings is above zero at the tenth.
	split_parts : List({ family : Str, ctl : F64, atl : F64 }), { known : Bool, ctl : F64, atl : F64 } -> List({ name : Str, ctl : F64, atl : F64 })
	split_parts = |families, earlier| {
		named = List.map(families, |f| { name: Sports.plain_name(f.family), ctl: f.ctl, atl: f.atl })
		left = earlier.known and (Fmt.tenths_of(earlier.ctl) != 0 or Fmt.tenths_of(earlier.atl) != 0)
		if (left) List.append(named, { name: earlier_sports, ctl: earlier.ctl, atl: earlier.atl }) else named
	}

	# A split is written only with two parts or more: a single part is the
	# total itself, so an athlete of one sport sees no split.
	split_shown : List({ name : Str, ctl : F64, atl : F64 }) -> Bool
	split_shown = |parts| List.len(parts) >= 2

	# The parts as one line, each beside its fitness, or its fatigue, read to
	# the tenth. Every number carries the part it belongs to.
	fitness_split : List({ name : Str, ctl : F64, atl : F64 }) -> Str
	fitness_split = |parts| Str.join_with(List.map(parts, |p| "${p.name} ${reading(p.ctl)}"), ", ")

	fatigue_split : List({ name : Str, ctl : F64, atl : F64 }) -> Str
	fatigue_split = |parts| Str.join_with(List.map(parts, |p| "${p.name} ${reading(p.atl)}"), ", ")

	# The parts as one line with both readings beside each, fitness then
	# fatigue, for a surface with room for one line: "cycling 34.0 / 40.1".
	pair_split : List({ name : Str, ctl : F64, atl : F64 }) -> Str
	pair_split = |parts| Str.join_with(List.map(parts, |p| "${p.name} ${reading(p.ctl)} / ${reading(p.atl)}"), ", ")

	expect {
		parts = split_parts([{ family: "Ride", ctl: 38.04, atl: 41.26 }, { family: "Run", ctl: 6.0, atl: 2.94 }, { family: "Rowing", ctl: 8.96, atl: 0.0 }], { known: Bool.False, ctl: 0.0, atl: 0.0 })
		fitness_split(parts) == "cycling 38.0, running 6.0, rowing 9.0"
			and fatigue_split(parts) == "cycling 41.3, running 2.9, rowing 0.0"
			and pair_split(parts) == "cycling 38.0 / 41.3, running 6.0 / 2.9, rowing 9.0 / 0.0"
			and split_shown(parts)
	}
	expect {
		# the remainder closes the line while either reading is above zero at
		# the tenth, and is left out when both read 0.0 or it is not known
		fams = [{ family: "WeightTraining", ctl: 13.29, atl: 9.04 }, { family: "Yoga", ctl: 0.04, atl: 0.0 }]
		fitness_split(split_parts(fams, { known: Bool.True, ctl: 0.06, atl: 0.01 })) == "strength 13.3, yoga 0.0, earlier sports 0.1"
			and fatigue_split(split_parts(fams, { known: Bool.True, ctl: 0.04, atl: 0.05 })) == "strength 9.0, yoga 0.0, earlier sports 0.1"
			and List.len(split_parts(fams, { known: Bool.True, ctl: 0.04, atl: 0.0 })) == 2
			and List.len(split_parts(fams, { known: Bool.False, ctl: 3.0, atl: 1.0 })) == 2
			and fitness_split([]) == ""
	}
	expect {
		# one family alone is no split; one family beside a remainder that
		# reads is one
		ride = [{ family: "Ride", ctl: 19.2, atl: 22.1 }]
		!(split_shown(split_parts(ride, { known: Bool.False, ctl: 0.0, atl: 0.0 })))
			and !(split_shown(split_parts(ride, { known: Bool.True, ctl: 0.01, atl: 0.0 })))
			and split_shown(split_parts(ride, { known: Bool.True, ctl: 4.2, atl: 0.3 }))
			and !(split_shown(split_parts([], { known: Bool.True, ctl: 4.2, atl: 0.3 })))
	}

	# A change in fitness, fatigue or form as a person reads it: the
	# difference of the two values as they print to the tenth, the value now
	# and the value the change started from (now less the change), so a
	# change never reads differently from the subtraction of the readings
	# it sits beside, and a change stated alone reads as it would beside
	# them. 54.08 after 55.14 prints 54.1 and 55.1, a change of -1.0, where
	# the raw -1.06 would round to -1.1.
	change_tenths : F64, F64 -> I64
	change_tenths = |now, change| Fmt.tenths_of(now) - Fmt.tenths_of(now - change)

	expect change_tenths(54.0796, -1.0604) == -10 and change_tenths(-1.2, 0.3) == 3 and change_tenths(43.1381585500629, 0.865744085332011) == 8 and change_tenths(5.0, 0.0) == 0

	# The bands a form (TSB) value falls in, at the cut points two
	# TrainingPeaks articles publish (Friel, "Applying the Numbers, Part 3:
	# Training Stress Balance"; Simmons, "A Coach's Guide to ATL, CTL &
	# TSB"; ADR 0030): below -30, -30 to -10, -10 to +10, +10 to +15, +15 to
	# +25 and above +25. A band holds every edge its published range names:
	# "below -30" and "above +25" leave out -30 and +25, so -30 is a
	# training block's fatigue and +25 still fresh as after a taper; -10
	# and +10 close the -10 to +10 range, so both are balanced; and +15
	# opens the +15 to +25 range, so it is fresh as after a taper. The band
	# reads the value at the tenth it prints at (reading), so a form printed
	# as -10.0 is always balanced, whether the surface holds the stored
	# value or its printed tenth.
	FormBand : [VeryHighFatigue, BlockFatigue, Balanced, Fresh, TaperFresh, FitnessFalling]

	form_band : F64 -> FormBand
	form_band = |tsb| {
		t = Fmt.tenths_of(tsb)
		if t < -300 {
			VeryHighFatigue
		} else if t < -100 {
			BlockFatigue
		} else if t <= 100 {
			Balanced
		} else if t < 150 {
			Fresh
		} else if t <= 250 {
			TaperFresh
		} else {
			FitnessFalling
		}
	}

	# a stored value is banded as the tenth it prints: -10.04 prints -10.0
	# and is balanced, -10.06 prints -10.1 and is a block's fatigue
	expect form_band(-10.04) == Balanced and form_band(-10.06) == BlockFatigue and form_band(-30.04) == BlockFatigue and form_band(-30.06) == VeryHighFatigue
	expect form_band(10.04) == Balanced and form_band(14.96) == TaperFresh and form_band(25.04) == TaperFresh and form_band(25.06) == FitnessFalling

	# ── a day's load as a person reads it ───────────────────────────────
	# A day's load is a whole number, rounded. A day under one point of
	# load has no number to print, and what it reads as turns on whether it
	# held a session. With none it reads rest, the line the plan's rest
	# days are judged by (a rest day stays rested below 1.0). With one it
	# reads unscored: its sessions added no whole point of load, most often
	# because nothing could score them (no heart rate, no power or pace
	# threshold, no rating), and a day with a session is never a rest day,
	# so the zero is discriminated rather than read as rest (ADR 0009). The
	# engine reads the stored value and the window the same value it loads,
	# so both print one number.
	day_load_whole : F64 -> I64
	day_load_whole = |tss| if (tss < 1.0) 0 else tss.round_to_i64_try().ok_or(0)

	day_load_text : F64, Bool -> Str
	day_load_text = |tss, held| {
		w = day_load_whole(tss)
		if (w > 0) w.to_str() else if (held) "unscored" else "rest"
	}

	expect day_load_text(48.2287, Bool.False) == "48" and day_load_text(209.84, Bool.True) == "210" and day_load_text(0.0, Bool.False) == "rest" and day_load_text(0.99, Bool.False) == "rest" and day_load_text(1.0, Bool.False) == "1"
	# a day that held a session reads unscored below a whole point, never rest
	expect day_load_text(0.0, Bool.True) == "unscored" and day_load_text(0.99, Bool.True) == "unscored" and day_load_text(1.0, Bool.True) == "1"
	expect day_load_whole(48.5) == 49 and day_load_whole(48.49) == 48 and day_load_whole(0.6) == 0

	# the band said in words: one set, read by the CLI's verdict lines and
	# the coach. Each names a state and none says what to do with it (ADR
	# 0012): the two fresh bands past +15 say why the form is that high.
	form_label : F64 -> Str
	form_label = |tsb|
		match form_band(tsb) {
			VeryHighFatigue => "very high fatigue, beyond a usual training block"
			BlockFatigue => "fatigue typical of a training block"
			Balanced => "balanced"
			Fresh => "fresh"
			TaperFresh => "fresh, as after a taper"
			FitnessFalling => "fresh for long enough that fitness is falling"
		}

	# the band in the fewest words that still name it, for the window's form
	# chip, which holds 23 characters of its data face beside the colour dot.
	# Each is its form_label where that fits and otherwise keeps the
	# label's leading words.
	form_short : F64 -> Str
	form_short = |tsb|
		match form_band(tsb) {
			VeryHighFatigue => "very high fatigue"
			BlockFatigue => "training-block fatigue"
			Balanced => "balanced"
			Fresh => "fresh"
			TaperFresh => "fresh, as after a taper"
			FitnessFalling => "fresh, fitness falling"
		}

	# every edge, on it and a tenth past it
	expect form_band(-30.0) == BlockFatigue and form_band(-30.1) == VeryHighFatigue
	expect form_band(-10.0) == Balanced and form_band(-10.1) == BlockFatigue
	expect form_band(10.0) == Balanced and form_band(10.1) == Fresh
	expect form_band(15.0) == TaperFresh and form_band(14.9) == Fresh
	expect form_band(25.0) == TaperFresh and form_band(25.1) == FitnessFalling
	expect form_label(-35.0) == "very high fatigue, beyond a usual training block" and form_label(-18.3) == "fatigue typical of a training block" and form_label(0.0) == "balanced"
	expect form_label(12.0) == "fresh" and form_label(20.0) == "fresh, as after a taper" and form_label(30.0) == "fresh for long enough that fitness is falling"
	expect form_short(-35.0) == "very high fatigue" and form_short(-18.3) == "training-block fatigue" and form_short(0.0) == "balanced" and form_short(12.0) == "fresh" and form_short(20.0) == "fresh, as after a taper" and form_short(30.0) == "fresh, fitness falling"
	# every short form fits the chip's 23 characters
	expect List.all([-35.0, -18.3, 0.0, 12.0, 20.0, 30.0], |v| Str.count_utf8_bytes(form_short(v)) <= 23)

	# ── when form applies (ADR 0030) ─────────────────────────────────────
	# A day's form carries that day's training: step folds the day's load
	# into fitness and fatigue before subtracting them. The form the
	# TrainingPeaks chart shows on a date is the one the day before left,
	# so it equals stride's form for the day before that date. The engine's
	# screens name when a form they print applies in these words.
	after_today : Str
	after_today = "after today's training"

	after_that_day : Str
	after_that_day = "after that day's training"

	# today's form as a verdict line leads with it
	form_now : F64 -> Str
	form_now = |tsb| "form ${reading(tsb)} ${after_today}"

	expect form_now(-1.24) == "form -1.2 after today's training" and form_now(10.0) == "form 10.0 after today's training"

	# ── how much of a load is estimated ─────────────────────────────────
	# A session scored at the athlete's own median load per hour for its
	# sport (load_model `imputed`) carries an estimate, not a reading. A
	# total that holds such sessions says how much of it they carry, and
	# from estimated_matters_pct of the total on it also names what scores
	# one from the session itself. Every surface that prints a total
	# decides by this one rule, the engine's and the window's alike.
	estimated_matters_pct : I64
	estimated_matters_pct = 20

	# whether `estimated` load is enough of `total` to name the fix
	estimated_matters : F64, F64 -> Bool
	estimated_matters = |estimated, total| total > 0.0 and estimated > 0.0 and estimated * 100.0 >= total * estimated_matters_pct.to_f64()

	# the whole percent of `total` that `estimated` is, rounded, 0 for no total
	estimated_pct : F64, F64 -> I64
	estimated_pct = |estimated, total| if (total <= 0.0) 0 else (estimated * 100.0 / total).round_to_i64_try().ok_or(0)

	expect estimated_matters(20.0, 100.0) and estimated_matters(100.0, 100.0) and !(estimated_matters(19.9, 100.0))
	expect !(estimated_matters(0.0, 100.0)) and !(estimated_matters(5.0, 0.0))
	expect estimated_pct(42.0, 100.0) == 42 and estimated_pct(1.0, 3.0) == 33 and estimated_pct(5.0, 0.0) == 0

	# A projected day's fitness and form, named by the date they are for, so
	# two surfaces showing the same date show the same text.
	projected_on : Str, F64, F64 -> Str
	projected_on = |date, ctl, tsb| "${date}: fitness ${reading(ctl)}, form ${reading(tsb)}"

	# ── how close the forecast has been (ADR 0022) ─────────────────────────
	# The forecast check measures, for each of the last weeks, how far the
	# fitness the projection forecast some days ahead lay from the fitness
	# then recorded, and how far the fitness of the forecast's first day lay
	# from it, the guess that nothing changes. One line states the mean size
	# of each error at one distance ahead over the weeks checked, naming the
	# day the newest of them ends, so a reader sees whether the forecast did
	# better than guessing no change and how recent the weeks are, or that
	# the record is too short to check it; `stride project`, `stride doctor`
	# and the board's key print the same line.
	check_text : { known : Bool, weeks : U64, through : Str, days_out : I64, mae : F64, unchanged : F64 } -> Str
	check_text = |c|
		if (c.known) "past forecasts ${ahead_text(c.days_out)} were off by ${tenths(c.mae)} fitness on average over the ${weeks_text(c.weeks)} to ${Str.drop_first_bytes(c.through, 5) ?? c.through}; guessing no change was off by ${tenths(c.unchanged)}"
		else "too little history yet to check forecasts ${ahead_text(c.days_out)}"

	# the distance ahead the one-line check states
	check_line_days : I64
	check_line_days = 14

	# a distance ahead in whole weeks when it is one, else in days
	ahead_text : I64 -> Str
	ahead_text = |d|
		if (d == 7) "1 week ahead"
		else if (d > 0 and d % 7 == 0) "${(d // 7).to_str()} weeks ahead"
		else if (d == 1) "1 day ahead"
		else "${d.to_str()} days ahead"

	weeks_text : U64 -> Str
	weeks_text = |n| if (n == 1) "1 week" else "${n.to_str()} weeks"

	# a size to one decimal
	tenths : F64 -> Str
	tenths = |x| Fmt.tenths((x * 10.0).round_to_i64_try().ok_or(0))

	expect check_text({ known: Bool.True, weeks: 8, through: "2026-11-08", days_out: 14, mae: 2.14, unchanged: 2.08 }) == "past forecasts 2 weeks ahead were off by 2.1 fitness on average over the 8 weeks to 11-08; guessing no change was off by 2.1"
	expect check_text({ known: Bool.True, weeks: 8, through: "2026-11-15", days_out: 7, mae: 0.96, unchanged: 1.5 }) == "past forecasts 1 week ahead were off by 1.0 fitness on average over the 8 weeks to 11-15; guessing no change was off by 1.5"
	expect check_text({ known: Bool.True, weeks: 1, through: "2026-11-15", days_out: 1, mae: 0.4, unchanged: 0.5 }) == "past forecasts 1 day ahead were off by 0.4 fitness on average over the 1 week to 11-15; guessing no change was off by 0.5"
	expect check_text({ known: Bool.False, weeks: 8, through: "", days_out: 28, mae: 0.0, unchanged: 0.0 }) == "too little history yet to check forecasts 4 weeks ahead"
	expect ahead_text(10) == "10 days ahead" and ahead_text(1) == "1 day ahead"

	# ── where a projected day's load comes from (ADR 0022) ────────────────
	# Every projected day names one source: a target its inputs price, a
	# rest session, an estimate from the athlete's own history, the recent
	# daily average on a day nothing is planned, or none when the history
	# that would estimate it is missing. The mix counts the days of each.
	Mix : { target : U64, estimate : U64, habit : U64, rest : U64, none : U64 }

	mix_of : List(Str) -> Mix
	mix_of = |sources| {
		n = |s| List.count_if(sources, |x| x == s)
		{ target: n("target"), estimate: n("estimate"), habit: n("habit"), rest: n("rest"), none: n("none") }
	}

	# the mix in words, sources in a fixed order and empty ones left out,
	# read by the CLI's projection screens and the board's key alike
	mix_text : Mix -> Str
	mix_text = |m| {
		part = |n, one, many| if (n == 0) Err(Empty) else Ok(if (n == 1) "1 ${one}" else "${n.to_str()} ${many}")
		Str.join_with(
			List.keep_oks(
				[
					part(m.target, "from a target", "from targets"),
					part(m.estimate, "estimated from your history", "estimated from your history"),
					part(m.habit, "from your recent training", "from your recent training"),
					part(m.rest, "rest", "rest"),
					part(m.none, "with nothing to estimate from", "with nothing to estimate from"),
				],
				|p| p,
			),
			", ",
		)
	}

	# the mix in the few words a tile holds: the days nothing could
	# estimate when there are any, else the days estimated from history
	# (sessions and unplanned days alike), else that every load came from
	# targets or rest
	mix_short : Mix -> Str
	mix_short = |m| {
		est = m.estimate + m.habit
		days = |n| if (n == 1) "1 day" else "${n.to_str()} days"
		if (m.none > 0) "${days(m.none)} with no estimate"
		else if (est > 0) "${days(est)} estimated"
		else if (m.target > 0) "all from targets"
		else if (m.rest > 0) "all rest"
		else ""
	}

	expect mix_of(["target", "estimate", "estimate", "habit", "rest", "none", "other"]) == { target: 1, estimate: 2, habit: 1, rest: 1, none: 1 }
	expect mix_text({ target: 12, estimate: 20, habit: 0, rest: 0, none: 0 }) == "12 from targets, 20 estimated from your history"
	expect mix_text({ target: 1, estimate: 1, habit: 3, rest: 1, none: 2 }) == "1 from a target, 1 estimated from your history, 3 from your recent training, 1 rest, 2 with nothing to estimate from"
	expect mix_text({ target: 0, estimate: 0, habit: 0, rest: 0, none: 0 }) == ""
	expect mix_short({ target: 12, estimate: 20, habit: 3, rest: 2, none: 0 }) == "23 days estimated"
	expect mix_short({ target: 12, estimate: 20, habit: 3, rest: 2, none: 1 }) == "1 day with no estimate"
	expect mix_short({ target: 4, estimate: 0, habit: 0, rest: 2, none: 0 }) == "all from targets"
	expect mix_short({ target: 0, estimate: 0, habit: 0, rest: 2, none: 0 }) == "all rest" and mix_short({ target: 0, estimate: 0, habit: 0, rest: 0, none: 0 }) == ""

	expect projected_on("2026-12-15", 54.94, 1.26) == "2026-12-15: fitness 54.9, form 1.3"
	expect projected_on("2027-06-26", 0.6, -0.04) == "2027-06-26: fitness 0.6, form 0.0"

	# The span a fitness change is measured over, named: the CLI's rolling
	# window counts back from today, the window's weekly bars run Monday to
	# Sunday, and the two are different numbers.
	last_days : I64 -> Str
	last_days = |n| "in the last ${n.to_str()} days"

	# a calendar week by its Monday's month and day, "so far" while it runs
	week_span : Str, Bool -> Str
	week_span = |monday, running| {
		md = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(monday), 5))
		if (running) "since Monday ${md}" else "in the week of ${md}"
	}

	expect last_days(7) == "in the last 7 days" and week_span("2026-11-23", Bool.True) == "since Monday 11-23" and week_span("2026-11-16", Bool.False) == "in the week of 11-16"

	# ── a fast build (ADR 0031) ──────────────────────────────────────────
	# Fitness gained a week, averaged over four weeks, reads as a fast
	# build when it is more than fast_build_limit: the top of the 5 to 7 a
	# week that Coggan's "The science of the Performance Manager"
	# (TrainingPeaks) says, held for four or more weeks, often leads to
	# overreaching. The average is the four weeks' change over four, fitness
	# at the end less fitness 28 days before; one spike week moves it by a
	# quarter of its size. It is read at the tenth it prints, so +7.0 is not
	# a fast build and +7.1 is. A beginner's build at a few points a week is
	# never one: no published limit covers a build relative to the athlete's
	# own fitness. The words describe the state, never what to do (ADR 0012).
	fast_build_limit : I64
	fast_build_limit = 7

	fast_build : F64 -> Bool
	fast_build = |avg| Fmt.tenths_of(avg) > fast_build_limit * 10

	fast_build_words : Str
	fast_build_words = "a fast build"

	# the four-week average as a surface prints it, the span named
	four_weeks_text : F64 -> Str
	four_weeks_text = |avg| "${Fmt.tenths_signed(Fmt.tenths_of(avg))} a week over 4 weeks${if (fast_build(avg)) ", ${fast_build_words}" else ""}"

	expect !(fast_build(7.04)) and fast_build(7.06) and fast_build(7.1) and !(fast_build(7.0))
	expect !(fast_build(-12.0)) and !(fast_build(3.1)) and fast_build(8.5)
	expect four_weeks_text(8.06) == "+8.1 a week over 4 weeks, a fast build" and four_weeks_text(3.36) == "+3.4 a week over 4 weeks" and four_weeks_text(-1.0) == "-1.0 a week over 4 weeks"
}
