# stride-core: how a lift's estimated one-rep max moves, the one rule the
# engine's `stride strength` and the window's lifts view both read, and a
# month's tonnage per session that lifted a weight.
#
# A lift's progress is the line through its estimated one-rep max (core.RepMax,
# one estimate a day) over the twelve weeks up to the athlete's today, by
# ordinary least squares. Comparing the first day with the latest reads two
# days and lets either one's bad day decide; a line reads every day in the
# window, and its standard error says how far those days scatter around it.
# Surfaces say where the line starts and ends over its span; the slope in kg
# a week and its range are the machine's.
#
# A line needs, within the `window_days` up to today:
#   - a latest estimate no more than `stale_days` old, or it describes a
#     lift as it was rather than as it is (a lift trained since only past
#     the rep ceiling has no newer estimate, so it is stale too);
#   - `least_days` days with an estimate whose first and last are at least
#     `least_span_days` apart;
#   - `least_half_days` of them in each half of that span, or one old day
#     against a cluster of recent ones decides the slope alone.
# These are labelled best approximations (ADR 0026), not published limits:
# eight to twelve weeks is the span strength studies report progress over,
# and a line through three points is decided by any one of them.
#
# How sure the line is: its slope's 95% range, the slope plus and minus
# Student's t at n - 2 degrees of freedom times its standard error. The
# direction reads that range against a flat band of 2% of the lift's mean
# estimate over the span, the step below which a change reads as rounding
# between sources rather than a plate or dumbbell step. Rising when the whole
# range is above zero and the fitted change clears the band, falling the
# mirror of it, flat when the whole range stays inside the band, and unclear
# otherwise: the days scatter too much to tell, or the range is above (or
# below) zero but reaches across the band's edge. A lift logged at the same
# weight and reps every time has a slope of 0 and a range of 0, so it is
# flat, not missing.
#
# An estimate from 11 or 12 reps is an approximation (RepMax.reliable_reps);
# the line keeps those days and counts them in `approx_days`, so a surface
# marks the line approximate whenever one is in it.
import Fmt
import Units

StrengthTrend :: [].{
	window_days : I64
	window_days = 84

	stale_days : I64
	stale_days = 28

	least_span_days : I64
	least_span_days = 56

	least_days : U64
	least_days = 4

	least_half_days : U64
	least_half_days = 2

	flat_share : F64
	flat_share = 0.02

	# one day's estimate of a lift: its YYYY-MM-DD day, the estimate in kg
	# and whether it came from 11 or 12 reps
	Day : { day : Str, kg : F64, approx : Bool }

	Direction : [Rising, Flat, Falling, Unclear]

	# the fitted line: its slope and the slope's 95% range in kg a week, its
	# value at its first and last day, how it reads, and the days under it
	Slope : { kg_per_week : F64, lo_kg_per_week : F64, hi_kg_per_week : F64, start_kg : F64, end_kg : F64, direction : Direction, days : U64, approx_days : U64, from : Str, to : Str, span_days : I64 }

	# No line: no day gives an estimate; the latest is older than stale_days,
	# with its day; or the window's days are too few, span too short, or
	# leave a half of the span with too few, with what there is, so a surface
	# can say what is missing
	Short : { days : U64, span_days : I64 }

	Trend : [Fit(Slope), NoEstimate, Stale({ last : Str }), TooFewDays(Short), TooShort(Short), Uneven(Short)]

	# The trend of a lift's daily estimates, in any order, one per day, as of
	# `today`, a count of days from 1970-01-01 (day_number). A day after
	# today is not read.
	trend : List(Day), I64 -> Trend
	trend = |all, today| {
		dated = List.keep_if(List.keep_oks(all, |d| day_number(d.day).map_ok(|n| { n, kg: d.kg, approx: d.approx, day: d.day })), |d| d.n <= today)
		latest = List.fold(
			dated,
			Err(NoneYet),
			|acc, d| match acc {
				Ok(m) if m.n >= d.n => acc
				_ => Ok(d)
			},
		)
		match latest {
			Err(_) => NoEstimate
			Ok(l) if today - l.n > stale_days => Stale({ last: l.day })
			Ok(l) => {
				shown = List.keep_if(dated, |d| d.n > today - window_days)
				first = List.fold(shown, l.n, |a, d| if (d.n < a) d.n else a)
				days = List.len(shown)
				span = l.n - first
				early = List.count_if(shown, |d| 2 * (d.n - first) <= span)
				short = { days, span_days: span }
				if days < least_days {
					TooFewDays(short)
				} else if span < least_span_days {
					TooShort(short)
				} else if early < least_half_days or days - early < least_half_days {
					Uneven(short)
				} else {
					Fit(fit(shown, first, span))
				}
			}
		}
	}

	# the least-squares line through the window's days, x in weeks from its
	# first day; `n` is at least least_days and the x values differ, so the
	# spread sxx is positive
	fit : List({ n : I64, kg : F64, approx : Bool, day : Str }), I64, I64 -> Slope
	fit = |pts, first, span| {
		count = List.len(pts)
		cf = U64.to_f64(count)
		xs = List.map(pts, |p| I64.to_f64(p.n - first) / 7.0)
		ys = List.map(pts, |p| p.kg)
		mx = List.fold(xs, 0.0, |a, x| a + x) / cf
		my = List.fold(ys, 0.0, |a, y| a + y) / cf
		sxx = List.fold(xs, 0.0, |a, x| a + (x - mx) * (x - mx))
		sxy = List.fold(List.map2(xs, ys, |x, y| (x - mx) * (y - my)), 0.0, |a, v| a + v)
		b = sxy / sxx
		ssr = List.fold(List.map2(xs, ys, |x, y| y - (my + b * (x - mx))), 0.0, |a, r| a + r * r)
		se = (ssr / (cf - 2.0) / sxx).pow(0.5)
		half = t975(count - 2) * se
		weeks = I64.to_f64(span) / 7.0
		band = flat_share * my
		lo = b - half
		hi = b + half
		direction =
			if lo > 0.0 and b * weeks > band {
				Rising
			} else if hi < 0.0 and b * weeks < 0.0 - band {
				Falling
			} else if lo * weeks >= 0.0 - band and hi * weeks <= band {
				Flat
			} else {
				Unclear
			}
		from = (List.find_first(pts, |p| p.n == first)).map_ok(|p| p.day) ?? ""
		to = (List.find_first(pts, |p| p.n == first + span)).map_ok(|p| p.day) ?? ""
		{ kg_per_week: b, lo_kg_per_week: lo, hi_kg_per_week: hi, start_kg: my - b * mx, end_kg: my + b * (weeks - mx), direction, days: count, approx_days: List.count_if(pts, |p| p.approx), from, to, span_days: span }
	}

	# Student's t at the 97.5th percentile for `df` degrees of freedom, the
	# two-sided 95% multiplier, from the standard table; past 30 it is within
	# 2% of 2.0
	t975 : U64 -> F64
	t975 = |df| {
		table = [12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086, 2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042]
		if (df < 1) 0.0 else (List.get(table, df - 1)) ?? 2.0
	}

	# a YYYY-MM-DD day as its count of days from 1970-01-01, by Howard
	# Hinnant's days_from_civil
	day_number : Str -> Try(I64, [BadDay])
	day_number = |s|
		match Str.split_on(s, "-") {
			[ys, ms, ds] =>
				match (I64.from_str(ys), I64.from_str(ms), I64.from_str(ds)) {
					(Ok(y0), Ok(m), Ok(d)) if m >= 1 and m <= 12 and d >= 1 and d <= 31 => {
						y = if (m <= 2) y0 - 1 else y0
						era = (if (y >= 0) y else y - 399) // 400
						yoe = y - era * 400
						mp = (m + 9) % 12
						doy = (153 * mp + 2) // 5 + d - 1
						doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
						Ok(era * 146097 + doe - 719468)
					}
					_ => Err(BadDay)
				}
			_ => Err(BadDay)
		}

	direction_code : Direction -> Str
	direction_code = |d|
		match d {
			Rising => "rising"
			Flat => "flat"
			Falling => "falling"
			Unclear => "unclear"
		}

	# a rate in kg a week in the view's unit, to a tenth, signed
	rate_label : [Metric, Imperial], F64 -> Str
	rate_label = |units, kg| {
		v = match units {
			Metric => kg
			Imperial => kg / Units.lb_kg
		}
		Fmt.tenths_signed(Fmt.tenths_of(v))
	}

	# The slope and its 95% range in the view's unit, `~` first when an
	# estimate from 11 or 12 reps is in it: "+0.9 kg/wk (+0.5 to +1.3)"
	slope_text : [Metric, Imperial], Slope -> Str
	slope_text = |units, s| {
		unit = match units {
			Metric => "kg/wk"
			Imperial => "lb/wk"
		}
		"${if (s.approx_days > 0) "~" else ""}${rate_label(units, s.kg_per_week)} ${unit} (${rate_label(units, s.lo_kg_per_week)} to ${rate_label(units, s.hi_kg_per_week)})"
	}

	# whole weeks in a span of days, as a count a reader sees: 0 to 6 days is
	# 0 weeks, 7 to 13 is 1
	weeks_of : I64 -> I64
	weeks_of = |span| span // 7

	# a mass in the view's unit, whole, or to a tenth
	mass_in : [Metric, Imperial], F64, Bool -> Str
	mass_in = |units, kg, tenths| {
		v = match units {
			Metric => kg
			Imperial => kg / Units.lb_kg
		}
		if (tenths) Fmt.tenths(Fmt.tenths_of(v)) else I64.to_str(v.round_to_i64_try() ?? 0)
	}

	# Where the line starts and ends in the view's unit, `~` first when an
	# estimate from 11 or 12 reps is in it: whole units, or tenths when a
	# rising or falling line's whole ends would read the same, so the words
	# never say "10 to 10" of a line that moves: "100 to 106 kg",
	# "10.1 to 10.5 kg"; a flat line's equal whole ends agree with it
	ends_text : [Metric, Imperial], Slope -> Str
	ends_text = |units, s| {
		unit = match units {
			Metric => "kg"
			Imperial => "lb"
		}
		tenths = s.direction != Flat and mass_in(units, s.start_kg, Bool.False) == mass_in(units, s.end_kg, Bool.False)
		"${if (s.approx_days > 0) "~" else ""}${mass_in(units, s.start_kg, tenths)} to ${mass_in(units, s.end_kg, tenths)} ${unit}"
	}

	# The line as `stride strength` prints it, in words a reader without
	# statistics reads: where it starts and ends over its weeks, and how it
	# reads, "100 to 106 kg in 11 wks, rising". An unclear line shows no
	# figure, which would read as a gain or a loss it does not support.
	line_text : [Metric, Imperial], Slope -> Str
	line_text = |units, s| {
		wks = "${I64.to_str(weeks_of(s.span_days))} wks"
		match s.direction {
			Unclear => "no clear change in ${wks}"
			d => "${ends_text(units, s)} in ${wks}, ${direction_code(d)}"
		}
	}

	# The line as a lift row in the window prints it, under the row's
	# heaviest weights, so it names what it measures: "e1RM 100 to 106 kg,
	# rising". The row has no room for the weeks, which the view's title
	# states once.
	row_text : [Metric, Imperial], Slope -> Str
	row_text = |units, s|
		match s.direction {
			Unclear => "e1RM no clear change"
			d => "e1RM ${ends_text(units, s)}, ${direction_code(d)}"
		}

	# what a line stands on, or what there is under the minimum: the days
	# with an estimate and the weeks they span
	basis_text : U64, I64 -> Str
	basis_text = |days, span| if (days == 1) "one day" else "${U64.to_str(days)} days over ${I64.to_str(weeks_of(span))} wks"

	# what gives a line, in the words of the one sentence a screen says it in
	need_text : Str
	need_text = "needs ${U64.to_str(least_days)} days with an e1RM over ${I64.to_str(least_span_days // 7)} wks, ${U64.to_str(least_half_days)} in each half, the latest within ${I64.to_str(stale_days // 7)} wks"

	# a month's tonnage per session that lifted a weight: the total moves
	# with how many sessions carry sets, the share per session does not, and
	# a session of bodyweight sets or holds adds no tonnage, so it is not
	# counted under it. None when no session lifted a weight.
	per_session : F64, I64 -> Try(F64, [NoSession])
	per_session = |kg, lifted| if (lifted > 0) Ok(kg / I64.to_f64(lifted)) else Err(NoSession)
}

# days from 1970-01-01: the epoch itself, a leap day and the day after
expect StrengthTrend.day_number("1970-01-01") == Ok(0) and StrengthTrend.day_number("2024-03-01") == Ok(19783) and StrengthTrend.day_number("2024-02-29") == Ok(19782)
expect StrengthTrend.day_number("2024-13-01") == Err(BadDay) and StrengthTrend.day_number("soon") == Err(BadDay)

# a lift logged at the same estimate every week for nine weeks is flat with
# a range of 0, not missing
expect {
	same = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0, approx: Bool.False })
	match StrengthTrend.trend(same, base + 56) {
		Fit(s) => s.direction == Flat and s.kg_per_week.abs() < 0.000001 and (s.hi_kg_per_week - s.lo_kg_per_week).abs() < 0.000001 and s.days == 9 and s.span_days == 56 and s.from == "2026-08-01" and s.to == "2026-09-26"
		_ => Bool.False
	}
}

# a known answer, worked by hand from the least-squares formulas: days 0, 14,
# 42 and 56 (x = 0, 2, 6, 8 weeks) at 100, 101, 104 and 104 kg give
# sxx = 40, sxy = 22, so a slope of 0.55 kg a week, a fitted line from
# 102.25 - 0.55 x 4 = 100.05 to 104.45 kg, residuals summing to 0.65 in
# squares, a standard error of sqrt(0.65 / 2 / 40) = 0.090139, and Student's
# t at 2 degrees of freedom from the standard table, 4.303, a range of
# 0.55 +/- 0.38787
expect {
	d = |i, kg| { day: day_at(i), kg, approx: Bool.False }
	near = |a, b| (a - b).abs() < 0.0001
	match StrengthTrend.trend([d(0, 100.0), d(14, 101.0), d(42, 104.0), d(56, 104.0)], base + 60) {
		Fit(s) => near(s.kg_per_week, 0.55) and near(s.lo_kg_per_week, 0.55 - 0.38787) and near(s.hi_kg_per_week, 0.55 + 0.38787) and near(s.start_kg, 100.05) and near(s.end_kg, 104.45) and s.direction == Rising
		_ => Bool.False
	}
}

# either side of the 2% band, on exact lines with no scatter around a mean
# of 100 kg over eight weeks: a change of 1.5 kg is flat, one of 3 kg rises
expect {
	line = |change| List.map(nine, |i| { day: day_at(i * 7), kg: 100.0 - change / 2.0 + change * I64.to_f64(i) / 8.0, approx: Bool.False })
	dir = |t|
		match t {
			Fit(s) => Ok(s.direction)
			_ => Err(NoFit)
		}
	dir(StrengthTrend.trend(line(1.5), base + 56)) == Ok(Flat) and dir(StrengthTrend.trend(line(3.0), base + 56)) == Ok(Rising) and dir(StrengthTrend.trend(line(-3.0), base + 56)) == Ok(Falling)
}

# a steady rise of 1 kg a week on 80 kg over nine weeks rises, its range a
# point at 1 kg a week; the same rise with one day off the line by 4 kg
# keeps the slope near 1 with a range around it
expect {
	rise = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + I64.to_f64(i), approx: Bool.False })
	match StrengthTrend.trend(rise, base + 56) {
		Fit(s) => s.direction == Rising and (s.kg_per_week - 1.0).abs() < 0.000001 and (s.lo_kg_per_week - 1.0).abs() < 0.000001
		_ => Bool.False
	}
}
expect {
	bumpy = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + I64.to_f64(i) + (if (i == 4) 4.0 else 0.0), approx: Bool.False })
	match StrengthTrend.trend(bumpy, base + 56) {
		Fit(s) => s.direction == Rising and s.lo_kg_per_week < 1.0 and s.hi_kg_per_week > 1.0 and s.lo_kg_per_week > 0.0
		_ => Bool.False
	}
}

# days that scatter 10 kg either side of a small rise are unclear, neither
# flat nor rising
expect {
	scatter = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + 0.5 * I64.to_f64(i) + (if (i % 2 == 0) 10.0 else -10.0), approx: Bool.False })
	match StrengthTrend.trend(scatter, base + 56) {
		Fit(s) => s.direction == Unclear
		_ => Bool.False
	}
}

# only the twelve weeks up to today count: a day 84 days before today is
# out, one 83 days before it is in, and a day after today is not read
expect {
	d = |i, kg| { day: day_at(i), kg, approx: Bool.False }
	match StrengthTrend.trend([d(0, 50.0), d(1, 60.0), d(5, 60.0), d(60, 62.0), d(84, 63.0), d(90, 99.0)], base + 84) {
		Fit(s) => s.days == 4 and s.from == "2026-08-02" and s.span_days == 83
		_ => Bool.False
	}
}

# a latest estimate more than four weeks before today gives no line and
# names its day; at four weeks exactly it is not stale, though the twelve
# weeks to today then hold under eight weeks of days
expect {
	rise = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + I64.to_f64(i), approx: Bool.False })
	StrengthTrend.trend(rise, base + 56 + 29) == Stale({ last: "2026-09-26" })
		and StrengthTrend.trend(rise, base + 56 + 28) == TooShort({ days: 8, span_days: 49 })
}

# one old day against a cluster of recent ones gives no line: 80 kg on day
# 0, then 100, 101 and 100 on days 76, 79 and 83, would read rising on the
# old day alone
expect {
	d = |i, kg| { day: day_at(i), kg, approx: Bool.False }
	StrengthTrend.trend([d(0, 80.0), d(76, 100.0), d(79, 101.0), d(83, 100.0)], base + 83) == Uneven({ days: 4, span_days: 83 })
}

# under the minimum: three days, or four days over seven weeks, have no
# line and say what they have; no estimate at all is its own state
expect {
	d = |i| { day: day_at(i), kg: 60.0, approx: Bool.False }
	StrengthTrend.trend([d(0), d(28), d(56)], base + 56) == TooFewDays({ days: 3, span_days: 56 })
		and StrengthTrend.trend([d(0), d(14), d(28), d(49)], base + 49) == TooShort({ days: 4, span_days: 49 })
		and StrengthTrend.trend([d(5)], base + 5) == TooFewDays({ days: 1, span_days: 0 })
		and StrengthTrend.trend([], base) == NoEstimate
}

# an estimate from 11 or 12 reps stays in the line and marks it
# approximate
expect {
	d = |i, approx| { day: day_at(i * 7), kg: 70.0 + I64.to_f64(i), approx }
	match StrengthTrend.trend([d(0, Bool.False), d(3, Bool.True), d(6, Bool.False), d(9, Bool.False)], base + 63) {
		Fit(s) => s.approx_days == 1 and StrengthTrend.line_text(Metric, s) == "~70 to 79 kg in 9 wks, rising"
		_ => Bool.False
	}
}

# the words: the line's ends in each unit, an unclear line with no figure,
# the slope with its range, what it stands on, and what gives a line
expect {
	s = { kg_per_week: 0.9, lo_kg_per_week: 0.5, hi_kg_per_week: 1.3, start_kg: 100.2, end_kg: 106.4, direction: Rising, days: 9, approx_days: 0, from: "2026-08-01", to: "2026-10-24", span_days: 84 }
	StrengthTrend.line_text(Metric, s) == "100 to 106 kg in 12 wks, rising"
		and StrengthTrend.line_text(Imperial, s) == "221 to 235 lb in 12 wks, rising"
		and StrengthTrend.line_text(Metric, { ..s, direction: Unclear }) == "no clear change in 12 wks"
		and StrengthTrend.slope_text(Metric, s) == "+0.9 kg/wk (+0.5 to +1.3)"
		and StrengthTrend.basis_text(s.days, s.span_days) == "9 days over 12 wks"
		and StrengthTrend.need_text == "needs 4 days with an e1RM over 8 wks, 2 in each half, the latest within 4 wks"
}

# tonnage per session that lifted a weight divides by those sessions, and a
# month with none has no figure
expect StrengthTrend.per_session(9000.0, 4) == Ok(2250.0) and StrengthTrend.per_session(0.0, 0) == Err(NoSession)

# 2026-08-01 as a day number, the day the expects count from
base : I64
base = 20666

# the day `i` days after 2026-08-01
day_at : I64 -> Str
day_at = |i| {
	z = base + i + 719468
	era = z // 146097
	doe = z - era * 146097
	yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
	doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
	mp = (5 * doy + 2) // 153
	d = doy - (153 * mp + 2) // 5 + 1
	m = if (mp < 10) mp + 3 else mp - 9
	y = yoe + era * 400 + (if (m <= 2) 1 else 0)
	pad = |n| if (n < 10) "0${I64.to_str(n)}" else I64.to_str(n)
	"${I64.to_str(y)}-${pad(m)}-${pad(d)}"
}

# the whole numbers 0 to 8
nine : List(I64)
nine = [0, 1, 2, 3, 4, 5, 6, 7, 8]

# ends that round to the same whole unit print to a tenth, in kilograms and
# in pounds, so a rising line never reads "8 to 8 kg": an 8 kg dumbbell
# rising to 8.4 kg, and a 10 lb dumbbell rising to 10.4 lb
expect {
	s = |start, end| { kg_per_week: 0.05, lo_kg_per_week: 0.04, hi_kg_per_week: 0.06, start_kg: start, end_kg: end, direction: Rising, days: 9, approx_days: 0, from: "2026-08-01", to: "2026-09-26", span_days: 56 }
	StrengthTrend.line_text(Metric, s(8.0, 8.4)) == "8.0 to 8.4 kg in 8 wks, rising"
		and StrengthTrend.line_text(Imperial, s(4.5359237, 4.7173606)) == "10.0 to 10.4 lb in 8 wks, rising"
		and StrengthTrend.line_text(Metric, s(10.1, 10.46)) == "10.1 to 10.5 kg in 8 wks, rising"
		and StrengthTrend.line_text(Metric, s(8.0, 9.0)) == "8 to 9 kg in 8 wks, rising"
		and StrengthTrend.line_text(Metric, { ..s(60.1, 60.3), direction: Flat }) == "60 to 60 kg in 8 wks, flat"
		and StrengthTrend.row_text(Metric, s(100.2, 106.4)) == "e1RM 100 to 106 kg, rising"
		and StrengthTrend.row_text(Metric, { ..s(100.0, 101.0), direction: Unclear }) == "e1RM no clear change"
}

# the late half needs its days too: days 0, 3 and 7 at 100 kg and one at
# 80 kg on day 83 leave one day in the later half, so no line
expect {
	d = |i, kg| { day: day_at(i), kg, approx: Bool.False }
	StrengthTrend.trend([d(0, 100.0), d(3, 100.0), d(7, 100.0), d(83, 80.0)], base + 83) == Uneven({ days: 4, span_days: 83 })
}
