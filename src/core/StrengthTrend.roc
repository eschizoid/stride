# stride-core: how a lift's estimated one-rep max moves, the one rule the
# engine's `stride strength` and the window's lifts view both read, and a
# month's tonnage per logged session.
#
# A lift's progress is the slope of its estimated one-rep max (core.RepMax,
# one estimate a day) over the twelve weeks up to its latest estimate, by
# ordinary least squares, in kg a week. Comparing the first day with the
# latest reads two days and lets either one's bad day decide; a slope reads
# every day in the window, and its standard error says how far those days
# scatter around it.
#
# A slope needs `least_days` days with an estimate whose first and last are
# at least `least_span_days` apart, within the `window_days` up to the latest.
# These are labelled best approximations (ADR 0026), not published limits:
# eight to twelve weeks is the span strength studies report progress over,
# and a line through three points is decided by any one of them.
#
# How sure the slope is: its 95% range, the slope plus and minus Student's t
# at n - 2 degrees of freedom times its standard error. The direction reads
# that range against a flat band of 2% of the lift's mean estimate over the
# window's span, the step below which a change reads as rounding between
# sources rather than a plate or dumbbell step (the window's lifts view draws
# the same 2% line). Rising when the whole range is above zero and the
# fitted change clears the band, falling the mirror of it, flat when the
# whole range stays inside the band, and unclear otherwise: the days scatter
# too much to tell. A lift logged at the same weight and reps every time has
# a slope of 0 and a range of 0, so it is flat, not missing.
#
# An estimate from 11 or 12 reps is an approximation (RepMax.reliable_reps);
# the slope keeps those days and counts them in `approx_days`, so a surface
# marks the slope approximate whenever one is in it.
import Fmt
import Units

StrengthTrend :: [].{
	window_days : I64
	window_days = 84

	least_span_days : I64
	least_span_days = 56

	least_days : U64
	least_days = 4

	flat_share : F64
	flat_share = 0.02

	# one day's estimate of a lift: its YYYY-MM-DD day, the estimate in kg
	# and whether it came from 11 or 12 reps
	Day : { day : Str, kg : F64, approx : Bool }

	Direction : [Rising, Flat, Falling, Unclear]

	Slope : { kg_per_week : F64, lo_kg_per_week : F64, hi_kg_per_week : F64, direction : Direction, days : U64, approx_days : U64, from : Str, to : Str, span_days : I64 }

	# No slope: no day gives an estimate, or the window's days are too few or
	# span too short, with the days and span there are, so a surface can say
	# what is missing
	Trend : [Fit(Slope), NoEstimate, TooFewDays({ days : U64, span_days : I64 }), TooShort({ days : U64, span_days : I64 })]

	# The trend of a lift's daily estimates, in any order, one per day.
	trend : List(Day) -> Trend
	trend = |all| {
		dated = List.keep_oks(all, |d| day_number(d.day).map_ok(|n| { n, kg: d.kg, approx: d.approx, day: d.day }))
		latest = List.fold(
			dated,
			Err(NoneYet),
			|acc, d| match acc {
				Ok(m) if m >= d.n => acc
				_ => Ok(d.n)
			},
		)
		match latest {
			Err(_) => NoEstimate
			Ok(last) => {
				shown = List.keep_if(dated, |d| d.n > last - window_days)
				first = List.fold(shown, last, |a, d| if (d.n < a) d.n else a)
				days = List.len(shown)
				span = last - first
				if days < least_days {
					TooFewDays({ days, span_days: span })
				} else if span < least_span_days {
					TooShort({ days, span_days: span })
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
		{ kg_per_week: b, lo_kg_per_week: lo, hi_kg_per_week: hi, direction, days: count, approx_days: List.count_if(pts, |p| p.approx), from, to, span_days: span }
	}

	# Student's t at the 97.5th percentile for `df` degrees of freedom, the
	# two-sided 95% multiplier; past 30 it is within 2% of 2.0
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

	# The slope as both surfaces print it, from its rate and range in kg a
	# week: the rate in the view's unit, `~` first when an estimate from 11
	# or 12 reps is in it, then its 95% range: "+0.9 kg/wk (+0.5 to +1.3)"
	slope_text : [Metric, Imperial], { rate : F64, lo : F64, hi : F64, approx : Bool } -> Str
	slope_text = |units, s| "${rate_text(units, s)} (${range_text(units, s)})"

	# the rate alone, `~` first as in slope_text: "+0.9 kg/wk"
	rate_text : [Metric, Imperial], { rate : F64, lo : F64, hi : F64, approx : Bool } -> Str
	rate_text = |units, s| {
		unit = match units {
			Metric => "kg/wk"
			Imperial => "lb/wk"
		}
		"${if (s.approx) "~" else ""}${rate_label(units, s.rate)} ${unit}"
	}

	# the 95% range alone, in the rate's unit: "+0.5 to +1.3"
	range_text : [Metric, Imperial], { rate : F64, lo : F64, hi : F64, approx : Bool } -> Str
	range_text = |units, s| "${rate_label(units, s.lo)} to ${rate_label(units, s.hi)}"

	# a slope's rate and range as slope_text reads them
	slope_of : Slope -> { rate : F64, lo : F64, hi : F64, approx : Bool }
	slope_of = |s| { rate: s.kg_per_week, lo: s.lo_kg_per_week, hi: s.hi_kg_per_week, approx: s.approx_days > 0 }

	# whole weeks in a span of days, as a count a reader sees: 0 to 6 days is
	# 0 weeks, 7 to 13 is 1
	weeks_of : I64 -> I64
	weeks_of = |span| span // 7

	# what a slope stands on, or what there is under the minimum: the days
	# with an estimate and the weeks they span
	basis_text : U64, I64 -> Str
	basis_text = |days, span| if (days == 1) "one day" else "${U64.to_str(days)} days over ${I64.to_str(weeks_of(span))} wks"

	# what gives a slope: least_days days over least_span_days
	need_text : Str
	need_text = "needs ${U64.to_str(least_days)} days over ${I64.to_str(least_span_days // 7)} wks"

	# Why a lift has no slope and what gives one, in words both surfaces
	# print; empty for a lift that has one or that has no estimate at all,
	# whose reason is the estimate's own
	short_text : Trend -> Str
	short_text = |t|
		match t {
			TooFewDays(x) => "no trend: ${basis_text(x.days, x.span_days)}, ${need_text}"
			TooShort(x) => "no trend: ${basis_text(x.days, x.span_days)}, ${need_text}"
			_ => ""
		}

	# a month's tonnage per session whose sets were logged: the total moves
	# with how many sessions carry sets, the share per session does not.
	# None when no session carries sets.
	per_session : F64, I64 -> Try(F64, [NoSession])
	per_session = |kg, covered| if (covered > 0) Ok(kg / I64.to_f64(covered)) else Err(NoSession)
}

# days from 1970-01-01: the epoch itself, a leap day and the day after
expect StrengthTrend.day_number("1970-01-01") == Ok(0) and StrengthTrend.day_number("2024-03-01") == Ok(19783) and StrengthTrend.day_number("2024-02-29") == Ok(19782)
expect StrengthTrend.day_number("2024-13-01") == Err(BadDay) and StrengthTrend.day_number("soon") == Err(BadDay)

# a lift logged at the same estimate every week for nine weeks is flat with
# a range of 0, not missing
expect {
	same = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0, approx: Bool.False })
	match StrengthTrend.trend(same) {
		Fit(s) => s.direction == Flat and s.kg_per_week.abs() < 0.000001 and (s.hi_kg_per_week - s.lo_kg_per_week).abs() < 0.000001 and s.days == 9 and s.span_days == 56 and s.from == "2026-08-01" and s.to == "2026-09-26"
		_ => Bool.False
	}
}

# a steady rise of 1 kg a week on 80 kg over nine weeks rises, its range a
# point at 1 kg a week; the same rise with one day off the line by 4 kg
# keeps the slope near 1 with a range around it
expect {
	rise = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + I64.to_f64(i), approx: Bool.False })
	match StrengthTrend.trend(rise) {
		Fit(s) => s.direction == Rising and (s.kg_per_week - 1.0).abs() < 0.000001 and (s.lo_kg_per_week - 1.0).abs() < 0.000001
		_ => Bool.False
	}
}
expect {
	bumpy = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + I64.to_f64(i) + (if (i == 4) 4.0 else 0.0), approx: Bool.False })
	match StrengthTrend.trend(bumpy) {
		Fit(s) => s.direction == Rising and s.lo_kg_per_week < 1.0 and s.hi_kg_per_week > 1.0 and s.lo_kg_per_week > 0.0
		_ => Bool.False
	}
}

# a fall is falling; days that scatter 10 kg either side of a small rise
# are unclear, neither flat nor rising
expect {
	fall = List.map(nine, |i| { day: day_at(i * 7), kg: 100.0 - 2.0 * I64.to_f64(i), approx: Bool.False })
	scatter = List.map(nine, |i| { day: day_at(i * 7), kg: 80.0 + 0.5 * I64.to_f64(i) + (if (i % 2 == 0) 10.0 else -10.0), approx: Bool.False })
	match (StrengthTrend.trend(fall), StrengthTrend.trend(scatter)) {
		(Fit(f), Fit(s)) => f.direction == Falling and s.direction == Unclear
		_ => Bool.False
	}
}

# only the twelve weeks up to the latest estimate count: a day 84 days
# before it is out, one 83 days before it is in
expect {
	d = |i, kg| { day: day_at(i), kg, approx: Bool.False }
	match StrengthTrend.trend([d(0, 50.0), d(1, 60.0), d(30, 61.0), d(60, 62.0), d(84, 63.0)]) {
		Fit(s) => s.days == 4 and s.from == "2026-08-02" and s.span_days == 83
		_ => Bool.False
	}
}

# under the minimum: three days, or four days over seven weeks, have no
# slope and say what they have; no estimate at all is its own state
expect {
	d = |i| { day: day_at(i), kg: 60.0, approx: Bool.False }
	StrengthTrend.trend([d(0), d(28), d(56)]) == TooFewDays({ days: 3, span_days: 56 })
		and StrengthTrend.trend([d(0), d(14), d(28), d(49)]) == TooShort({ days: 4, span_days: 49 })
		and StrengthTrend.trend([d(5)]) == TooFewDays({ days: 1, span_days: 0 })
		and StrengthTrend.trend([]) == NoEstimate
}

# an estimate from 11 or 12 reps stays in the slope and marks it
# approximate
expect {
	d = |i, approx| { day: day_at(i * 7), kg: 70.0 + I64.to_f64(i), approx }
	match StrengthTrend.trend([d(0, Bool.False), d(3, Bool.True), d(6, Bool.False), d(9, Bool.False)]) {
		Fit(s) => s.approx_days == 1 and Str.starts_with(StrengthTrend.slope_text(Metric, StrengthTrend.slope_of(s)), "~+1.0 kg/wk")
		_ => Bool.False
	}
}

# the words: a slope in each unit with its range, what it stands on, and
# why there is none with what gives one
expect {
	s = { kg_per_week: 0.9, lo_kg_per_week: 0.5, hi_kg_per_week: 1.3, direction: Rising, days: 9, approx_days: 0, from: "2026-08-01", to: "2026-10-24", span_days: 84 }
	StrengthTrend.slope_text(Metric, StrengthTrend.slope_of(s)) == "+0.9 kg/wk (+0.5 to +1.3)"
		and StrengthTrend.slope_text(Imperial, StrengthTrend.slope_of(s)) == "+2.0 lb/wk (+1.1 to +2.9)"
		and StrengthTrend.basis_text(s.days, s.span_days) == "9 days over 12 wks"
		and StrengthTrend.short_text(TooFewDays({ days: 3, span_days: 20 })) == "no trend: 3 days over 2 wks, needs 4 days over 8 wks"
		and StrengthTrend.short_text(TooFewDays({ days: 1, span_days: 0 })) == "no trend: one day, needs 4 days over 8 wks"
		and StrengthTrend.short_text(NoEstimate) == ""
}

# tonnage per logged session divides by the sessions with sets, and a month
# with none has no figure
expect StrengthTrend.per_session(9000.0, 4) == Ok(2250.0) and StrengthTrend.per_session(0.0, 0) == Err(NoSession)

# the day `i` days after 2026-08-01
day_at : I64 -> Str
day_at = |i| {
	z = 20666 + i + 719468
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
