import rr.Color
import Labels
import Marks
import Scene
import Theme

Chart :: [].{
	# ── the one chart module ─────────────────────────────────────────────
	# A view describes a chart instead of drawing it: the series it shows,
	# each by its kind and the meaning its colour carries, and the values
	# its labels state. Chart owns what every chart shares: the value scale
	# and its ticks, the date steps, the unit formatter, how each kind of
	# series draws (stroke, smoothing, fill, dots), where a value label
	# stands and how labels at one point merge, and what a chart with too
	# little data says. Every colour is a Role, every size and opacity a
	# Theme token, and every shape goes through Marks.

	Pt : Marks.Pt

	# ── colour: one per meaning ──────────────────────────────────────────
	# What a series means, which picks its colour. A comparison (a before,
	# a without, another session) and the load rug are the neutral ink; a
	# value with no verdict, one that held or fell short of a gain, is the
	# muted ink. Reward is the gold of earned things; Highlight is the one
	# vivid accent, kept for a new best, a threshold change and a test
	# result. Volume is a step of the one volume ramp, how much was done,
	# the darkest the least; a step past the ramp is its last. Speed is a
	# step of playback's speed ramp, the one labelled exception (Theme's
	# speed_ramp). Count is a heat pass's ink, which only a sum of passes
	# shows; Focus is the ink of the one item picked out of many. Muscle is
	# the demo body's muscle colour, for the bars that list the muscles a
	# lift works beside its body.
	Role : [Fitness, Fatigue, Form, Reward, Highlight, Alarm, HeartRate, Sport(Str), Strength, Easy, Moderate, Hard, Compare, Rug, Neutral, Volume(U64), Speed(U64), Count, Focus, Muscle]

	color : Role -> Color.Rgba
	color = |role|
		match role {
			Fitness => Theme.ctl_c
			Fatigue => Theme.atl_c
			Form => Theme.tsb_c
			Reward => Theme.gold_c
			Highlight => Theme.highlight_c
			Alarm => Theme.alarm_c
			HeartRate => Theme.hr_c
			Sport(s) => Theme.sport_color(s)
			Strength => Theme.strength_c
			Easy => Theme.easy_c
			Moderate => Theme.moderate_c
			Hard => Theme.hard_c
			Compare => Theme.compare_c
			Rug => Theme.ink_faint
			Neutral => Theme.ink_muted
			Volume(i) => ramp_step(Theme.volume_ramp, i)
			Speed(i) => ramp_step(Theme.speed_ramp, i)
			Count => Theme.count_c
			Focus => Theme.ink
			Muscle => Theme.muscle_c
		}

	# a ramp's step, a step past its end the last
	ramp_step : List(Color.Rgba), U64 -> Color.Rgba
	ramp_step = |ramp, i| (List.get(ramp, U64.min(i, List.len(ramp) - 1))) ?? Theme.ink

	# ── scales ───────────────────────────────────────────────────────────
	Scale : { lo : F32, hi : F32 }

	# The range a series is drawn on: the data's own extent when it spans
	# at least `least`, and otherwise `least` (one unit when `least` is
	# none) centred on the data. A flat series then sits on the middle of
	# the plot rather than on its floor, a one-point series has a range at
	# all, and a nearly flat one is not stretched to the plot's height.
	padded : F32, F32, F32 -> Scale
	padded = |lo, hi, least| {
		d = hi - lo
		if d > 0.0 and d >= least {
			{ lo, hi }
		} else {
			mid = (lo + hi) / 2.0
			half = (if (least > 0.0) least else 1.0) / 2.0
			{ lo: mid - half, hi: mid + half }
		}
	}

	# a value's height in a plot box on a scale, the low end at the box's
	# bottom
	y_at : Scale, Labels.Rect, F32 -> F32
	y_at = |s, box, v| box.y + box.h * (1.0 - (v - s.lo) / (s.hi - s.lo))

	# The tick step for a scale: the smallest of 1, 2 and 5 times a power of
	# ten that puts at most `most` ticks on it.
	nice_step : Scale, U64 -> F32
	nice_step = |s, most| {
		span = F32.max(s.hi - s.lo, 0.000001)
		want = span / U64.to_f32(U64.max(most, 2) - 1)
		decades = [0.001, 0.01, 0.1, 1.0, 10.0, 100.0, 1000.0, 10000.0, 100000.0]
		steps = List.join(List.map(decades, |d| [d, 2.0 * d, 5.0 * d]))
		(List.first(List.keep_if(steps, |st| st >= want))) ?? 100000.0
	}

	# every multiple of `step` inside a scale, low to high
	tick_values : Scale, F32 -> List(F32)
	tick_values = |s, step| {
		lo = s.lo / step
		hi = s.hi / step
		near_lo = F32.round_to_i64_try(lo) ?? 0
		near_hi = F32.round_to_i64_try(hi) ?? 0
		first = if (I64.to_f32(near_lo) < lo - 0.0001) near_lo + 1 else near_lo
		last = if (I64.to_f32(near_hi) > hi + 0.0001) near_hi - 1 else near_hi
		if last < first or last - first > 200 {
			[]
		} else {
			count = I64.to_u64_try(last - first + 1) ?? 0
			List.map_with_index(List.repeat({}, count), |_u, k| I64.to_f32(first + (U64.to_i64_try(k) ?? 0)) * step)
		}
	}

	# ── units ────────────────────────────────────────────────────────────
	# One unit formatter for every chart: the unit always follows its number
	# after a space, "271 W", "23 h", "2:20 /500m", "100 %". Points and a
	# signed change carry no unit of their own; Named carries a word, and
	# Change a word after a signed change, "+4 fitness".
	Unit : [Points, Signed, Watts, Hours, Bpm, Percent, Pace500, Kilograms, Tonnes, Named(Str), Change(Str)]

	suffix : Unit -> Str
	suffix = |u|
		match u {
			Points => ""
			Signed => ""
			Watts => "W"
			Hours => "h"
			Bpm => "bpm"
			Percent => "%"
			Pace500 => "/500m"
			Kilograms => "kg"
			Tonnes => "t"
			Named(w) => w
			Change(w) => w
		}

	# a value's number in its unit's terms, without the unit: whole numbers,
	# a signed change with its sign, tonnes to a tenth, and a pace (seconds
	# per 500 m) as minutes and seconds
	number : F32, Unit -> Str
	number = |v, u| {
		whole = F32.round_to_i64_try(v) ?? 0
		signed = if (whole > 0) "+${I64.to_str(whole)}" else I64.to_str(whole)
		match u {
			Signed => signed
			Change(_) => signed
			Tonnes => {
				tenths = F32.round_to_i64_try(v * 10.0) ?? 0
				sign = if (tenths < 0) "-" else ""
				a = if (tenths < 0) 0 - tenths else tenths
				"${sign}${I64.to_str(a // 10)}.${I64.to_str(a % 10)}"
			}
			Pace500 => {
				secs = I64.max(whole, 0)
				ss = secs % 60
				"${I64.to_str(secs // 60)}:${if (ss < 10) "0" else ""}${I64.to_str(ss)}"
			}
			_ => I64.to_str(whole)
		}
	}

	# a number with its unit spaced after it; a unit with no word is the
	# number alone
	with_unit : Str, Unit -> Str
	with_unit = |n, u| if (suffix(u) == "") n else "${n} ${suffix(u)}"

	value_text : F32, Unit -> Str
	value_text = |v, u| with_unit(number(v, u), u)

	# ── ticks ────────────────────────────────────────────────────────────
	Tick : { v : F32, y : F32, label : Str }

	# The ticks an axis reads, bottom up, at every step inside the scale.
	ticks : Scale, Labels.Rect, F32, Unit -> List(Tick)
	ticks = |s, box, step, u| ticks_at(s, box, tick_values(s, step), u)

	# The ticks at chosen values, given low to high, for an axis that names
	# only some levels (a scale's ends, a reference): a tick whose number
	# equals the one below it carries none (at a label's resolution two
	# values can read as one), and only the top tick carries the unit, so
	# the axis states it once.
	ticks_at : Scale, Labels.Rect, List(F32), Unit -> List(Tick)
	ticks_at = |s, box, vs, u| {
		distinct = (
			List.fold(
				vs,
				{ prev: "", out: [] },
				|st, v| {
					n = number(v, u)
					if (n == st.prev) st else { prev: n, out: List.append(st.out, { v, y: y_at(s, box, v), label: n }) }
				},
			)
		).out
		last = List.len(distinct)
		List.map_with_index(distinct, |t, i| if (i + 1 == last) { ..t, label: with_unit(t.label, u) } else t)
	}

	# Ticks at values a view words itself, bottom up, as a pace read off a
	# speed is: each at its value's height, and only the top one carries
	# the unit word, spaced after its words.
	worded : Scale, Labels.Rect, List({ v : F32, label : Str }), Str -> List(Tick)
	worded = |s, box, vs, unit| {
		last = List.len(vs)
		List.map_with_index(vs, |t, i| { v: t.v, y: y_at(s, box, t.v), label: if (i + 1 == last) spaced(t.label, unit) else t.label })
	}

	# ── pace axes ────────────────────────────────────────────────────────
	# A pace axis is drawn in pace itself, seconds per the unit's distance,
	# so a round pace sits at a round height and equal steps of pace are
	# equal steps on screen. Its scale's lo is the fastest pace and hi the
	# slowest, and the fastest stands at the top of the box: higher is
	# faster, the direction a runner reads as better. A scale with no span
	# holds no pace, and puts every value at the box's middle.
	pace_y : Scale, Labels.Rect, F32 -> F32
	pace_y = |s, box, secs| if (s.hi > s.lo) (box.y + box.h * (secs - s.lo) / (s.hi - s.lo)) else box.y + box.h / 2.0

	# a speed in metres per second as seconds per `dist_m` metres; a speed
	# of nothing, a stopped watch, is a pace slower than any axis holds
	pace_of : F32, F32 -> F32
	pace_of = |dist_m, mps| dist_m / F32.max(mps, 0.001)

	# The round paces a pace axis may step by, in seconds: 5, 10, 15 and
	# 30 seconds, then 1, 2, 5 and 10 minutes.
	pace_steps : List(F32)
	pace_steps = [5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0]

	# the smallest round pace step that puts at most `most` ticks on a pace
	# scale whichever way its multiples fall, the longest when none does
	pace_step : Scale, U64 -> F32
	pace_step = |s, most| (List.first(List.keep_if(pace_steps, |st| (s.hi - s.lo) / st + 1.0 <= U64.to_f32(most)))) ?? 600.0

	# The most ticks a pace axis `h` high carries: one per pace_pitch of
	# its height, from three to nine. A short panel names three round
	# paces whatever its range, and a tall plot up to nine, each tick more
	# than a label's height from the next.
	pace_most : F32 -> U64
	pace_most = |h| U64.min(9, U64.max(3, F32.round_to_u64_try(F32.div_floor_by(F32.max(h, 0.0), pace_pitch)) ?? 3))

	pace_pitch : F32
	pace_pitch = 48.0

	# A pace axis that names round paces at its ends and between them: a
	# scale and the step its ticks stand at, one tick every step from the
	# scale's lo, the fastest, to its hi, the slowest. A scale with no span
	# holds no pace and has no ticks.
	PaceAxis : { scale : Scale, step : F32 }

	no_pace_axis : PaceAxis
	no_pace_axis = { scale: { lo: 0.0, hi: 0.0 }, step: 0.0 }

	# The pace axis around the values from `fast` to `slow` seconds. An axis
	# of three ticks or fewer is a short one (short_pace_axis). Otherwise,
	# for each round pace step (pace_steps), smallest first, the range
	# widened out to that step's multiples, and one step further at an end
	# the values come within pace_clear of a step of; the first step that
	# cuts the range into at most `most` - 1 intervals is the axis's. So
	# each tick is a round pace, the ticks stand one step apart, and the
	# fastest and slowest values sit inside the scale, clear of its end
	# ticks. A range cut into a single interval grows a step at its slow
	# end, so the axis names at least three paces. Values that are not a
	# pace (none above zero, or a slowest faster than the fastest) give no
	# axis.
	pace_axis : F32, F32, U64 -> PaceAxis
	pace_axis = |fast, slow, most|
		if fast <= 0.0 or slow < fast {
			no_pace_axis
		} else if most <= 3 {
			(short_pace_axis(fast, slow)) ?? wide_pace_axis(fast, slow, most)
		} else {
			wide_pace_axis(fast, slow, most)
		}

	wide_pace_axis : F32, F32, U64 -> PaceAxis
	wide_pace_axis = |fast, slow, most| {
		cut = |st| {
			lo0 = F32.div_floor_by(fast, st) * st
			hi0 = 0.0 - F32.div_floor_by(0.0 - slow, st) * st
			lo = if (fast - lo0 < st * pace_clear) lo0 - st else lo0
			hi = if (hi0 - slow < st * pace_clear) hi0 + st else hi0
			{ lo: F32.max(0.0, lo), hi }
		}
		cap = U64.to_f32(U64.max(most, 3) - 1) + 0.001
		step = (List.first(List.keep_if(pace_steps, |st| ((cut(st)).hi - (cut(st)).lo) / st <= cap))) ?? 600.0
		s = cut(step)
		{ scale: if ((s.hi - s.lo) / step < 1.999) { lo: s.lo, hi: s.hi + step } else s, step }
	}

	# the share of a step the fastest and slowest values keep clear of the
	# axis's end ticks
	pace_clear : F32
	pace_clear = 0.25

	# A short pace axis: three ticks, two steps of a round pace step
	# (pace_steps) apart, starting on the step's grid (pace_grid), so a
	# half-minute step may read 2:15, 2:45, 3:15. Three ticks padded by a
	# share of a step at each end would span far more than the values, so
	# the ticks fit the values instead: the fastest stands a twentieth of
	# the axis's span or more below its top tick, keeping the best off the
	# top line, and the slowest no more than a twentieth past its bottom
	# tick, inside the panel's own margin. The step is the smallest that
	# fits, and of its starts the one that centres the values. A range no
	# step fits has none.
	short_pace_axis : F32, F32 -> Try(PaceAxis, [NoFit])
	short_pace_axis = |fast, slow| {
		mid = (fast + slow) / 2.0
		fit = |st| {
			g = pace_grid(st)
			edge = st / 10.0
			top = F32.div_floor_by(fast - edge, g)
			bottom = F32.max(0.0, 0.0 - F32.div_floor_by(0.0 - (slow - edge - 2.0 * st), g))
			k = F32.min(top, F32.max(bottom, F32.div_floor_by(mid - st + g / 2.0, g)))
			if (bottom <= top) Ok({ scale: { lo: k * g, hi: k * g + 2.0 * st }, step: st }) else Err(NoFit)
		}
		(List.first(List.keep_oks(pace_steps, fit))).map_err(|_| NoFit)
	}

	# The paces a short axis's ticks may start on for a step: every half
	# step when that is a whole multiple of 5 seconds (a 30-second step on
	# the quarter minutes), else every step
	pace_grid : F32 -> F32
	pace_grid = |st| {
		half = st / 2.0
		if (F32.div_floor_by(half, 5.0) * 5.0 == half) half else st
	}

	# A pace axis's values, fastest first: one every step from its scale's
	# lo to its hi; none for an axis with no span
	pace_axis_values : PaceAxis -> List(F32)
	pace_axis_values = |ax|
		if ax.step > 0.0 and ax.scale.hi > ax.scale.lo {
			n = F32.round_to_u64_try((ax.scale.hi - ax.scale.lo) / ax.step) ?? 0
			List.map_with_index(List.repeat({}, n + 1), |_u, k| ax.scale.lo + U64.to_f32(k) * ax.step)
		} else {
			[]
		}

	# A pace axis's ticks, bottom up: every multiple of the step inside the
	# scale, so each reads a round pace and stands one step's height from
	# the next. Bottom up is slowest first; the top tick, the fastest,
	# carries the unit word after its minutes and seconds, "4:30 /km". A
	# step is whole seconds, so no two ticks read alike. A scale with no
	# span has none.
	pace_ticks : Scale, Labels.Rect, U64, Str -> List(Tick)
	pace_ticks = |s, box, most, unit| {
		vs = if (s.hi > s.lo) List.fold(tick_values(s, pace_step(s, most)), [], |acc, v| List.prepend(acc, v)) else []
		last = List.len(vs)
		List.map_with_index(vs, |v, i| { v, y: pace_y(s, box, v), label: if (i + 1 == last) spaced(number(v, Pace500), unit) else number(v, Pace500) })
	}

	# The pace range a series of speeds is drawn on, robust to the samples
	# a pace cannot honestly show. A sample under a third of the median
	# speed is a stop, a pause or a watch left running, and is not moving;
	# of the moving samples the range runs from the pace of the 98th
	# percentile of speed to that of the 2nd, so a lone spike or a GPS
	# jump past either end leaves the axis alone. The range spans at least
	# a tenth of its middle pace, and at least pace_least_s, centred on the
	# data, and is widened by pace_margin of its span at each end so the
	# line never runs along the frame. With no moving sample there is no
	# pace to show, and the scale has no span.
	pace_fit : List(F32), F32 -> Scale
	pace_fit = |speeds, dist_m| {
		positive = List.keep_if(speeds, |v| v > 0.0)
		floor = quantile(positive, 0.5) / 3.0
		moving = List.keep_if(positive, |v| v >= floor)
		if List.is_empty(moving) {
			{ lo: 0.0, hi: 0.0 }
		} else {
			fast = pace_of(dist_m, quantile(moving, 0.98))
			slow = pace_of(dist_m, quantile(moving, 0.02))
			p = padded(fast, slow, F32.max(pace_least_s, (fast + slow) / 20.0))
			margin = (p.hi - p.lo) * pace_margin
			{ lo: F32.max(0.0, p.lo - margin), hi: p.hi + margin }
		}
	}

	pace_least_s : F32
	pace_least_s = 20.0

	pace_margin : F32
	pace_margin = 0.06

	# The q-quantile of a list, 0 for none: the least value at or under
	# which at least q of the values fall. Found by halving the range
	# between the least and the greatest value rather than by sorting, so it
	# costs a fixed number of passes whatever order the values arrive in.
	quantile : List(F32), F32 -> F32
	quantile = |xs, q|
		if List.is_empty(xs) {
			0.0
		} else {
			n = List.len(xs)
			share = q * U64.to_f32(n)
			near_share = F32.round_to_u64_try(share) ?? n
			want = U64.max(1, if (U64.to_f32(near_share) < share) near_share + 1 else near_share)
			least = List.fold(xs, 1000000000.0, |a, v| F32.min(a, v))
			most = List.fold(xs, -1000000000.0, |a, v| F32.max(a, v))
			if List.len(List.keep_if(xs, |v| v <= least)) >= want {
				least
			} else {
				(
					List.fold(
						List.repeat({}, 24),
						{ lo: least, hi: most },
						|b, _u| {
							mid = (b.lo + b.hi) / 2.0
							if (List.count_if(xs, |v| v <= mid) >= want) { lo: b.lo, hi: mid } else { lo: mid, hi: b.hi }
						},
					)
				).hi
			}
		}

	# An axis running across names its unit once, on its rightmost label,
	# the top of its values; the others stay bare.
	across_unit : List({ x : F32, label : Str }), Str -> List({ x : F32, label : Str })
	across_unit = |xs, unit| {
		right = List.fold(xs, -1000000000.0, |a, t| F32.max(a, t.x))
		List.map(xs, |t| if (t.x == right) { x: t.x, label: spaced(t.label, unit) } else t)
	}

	# words with a unit word spaced after them; no unit, the words alone
	spaced : Str, Str -> Str
	spaced = |text, unit| if (unit == "") text else "${text} ${unit}"

	# the ticks' text: mono tick_size in faint ink, each right-aligned
	# tick_gap left of the plot and centred on its rule. A tick has that one
	# spot, and a tick whose spot meets a mark or a label placed before it is
	# dropped; its rule still draws.
	tick_texts : Scene.Measure, List(Tick), Labels.Rect, U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	tick_texts = |measure, ts, box, prio, region| List.map(ts, |t| Scene.free(measure, Scene.data(t.label, Theme.tick_size, Theme.ink_faint), [{ x: box.x - Theme.tick_gap, y: t.y - Theme.tick_size / 2.0, align: Right }], prio, region))

	# a side axis's ticks, the axis of a second signal at the plot's right:
	# mono tick_size in faint ink, each starting tick_gap right of the plot
	# and centred on its height, dropped like a left tick when its spot
	# meets a mark or a label placed before it
	side_texts : Scene.Measure, List(Tick), Labels.Rect, U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	side_texts = |measure, ts, box, prio, region| List.map(ts, |t| Scene.free(measure, Scene.data(t.label, Theme.tick_size, Theme.ink_faint), [{ x: box.x + box.w + Theme.tick_gap, y: t.y - Theme.tick_size / 2.0, align: Left }], prio, region))

	# An axis row's labels, each centred under its x: from the left, a label
	# stands only where it starts label_gap past the end of the last one
	# kept, so a plot too narrow for every tick names fewer of them rather
	# than overlapping two.
	x_texts : Scene.Measure, List({ x : F32, label : Str }), Labels.Rect, Labels.Rect -> List(Labels.Label(Scene.Item))
	x_texts = |measure, xs, box, region| List.map(roomy(measure, xs, Theme.tick_size), |t| Scene.fixed(measure, Scene.data(t.label, Theme.tick_size, Theme.ink_faint), { x: t.x, y: box.y + box.h + Theme.tick_gap, align: Center }, region))

	label_gap : F32
	label_gap = 6.0

	# the labels of a row that keep label_gap between them, from the left
	roomy : Scene.Measure, List({ x : F32, label : Str }), F32 -> List({ x : F32, label : Str })
	roomy = |measure, xs, size|
		(
			List.fold(
				xs,
				{ end: -1000000.0, out: [] },
				|acc, t| {
					half = measure(t.label, size, Data) / 2.0
					if (t.x - half >= acc.end + label_gap) { end: t.x + half, out: List.append(acc.out, t) } else acc
				},
			)
		).out

	# the labels of a row that keep label_gap between them, from the right,
	# for a row whose newest label matters most, as a weeks chart's
	roomy_right : Scene.Measure, List({ x : F32, label : Str }), F32 -> List({ x : F32, label : Str })
	roomy_right = |measure, xs, size|
		(
			List.fold_rev(
				xs,
				{ start: 1000000.0, out: [] },
				|t, acc| {
					half = measure(t.label, size, Data) / 2.0
					if (t.x + half <= acc.start - label_gap) { start: t.x - half, out: List.prepend(acc.out, t) } else acc
				},
			)
		).out

	# The days a date axis names, oldest first, for n days: every day on
	# seven or fewer; else four to seven labels the same number of whole
	# days apart, the last on the last day, picking the count that leaves
	# the fewest days unlabelled before the first, six first among equals,
	# so the labels span the whole axis. A span with no such divisor, a
	# prime number of days, leaves the first label that many days in.
	date_idxs : U64 -> List(U64)
	date_idxs = |n|
		if n <= 7 {
			List.map_with_index(List.repeat({}, n), |_u, i| i)
		} else {
			span = n - 1
			fit = |c| { c, gap: span // (c - 1), left: span - (span // (c - 1)) * (c - 1) }
			best = List.fold(List.map([5.U64, 4, 6, 3], |g| fit(g + 1)), fit(6), |a, f| if (f.left < a.left) f else a)
			List.map_with_index(List.repeat({}, best.c), |_u, k| best.left + k * best.gap)
		}

	# ── series ───────────────────────────────────────────────────────────
	# How a line runs between its points: Smooth for a series aggregated to
	# weeks or months (Marks.smooth), Straight for daily values and raw
	# samples, each point a measurement.
	How : [Straight, Smooth]

	# How big a dot is: an Event (a labelled peak, now, best or record), a
	# Changed value on a sparse series, the End of a sparkline.
	DotSize : [Event, Changed, End]

	Series : [
		Line({ pts : List(Pt), role : Role, how : How }),
		# a stretch that was not measured: a projection, a bridge, a period
		# still running, dashed proj_on on and proj_off off
		Unmeasured({ pts : List(Pt), role : Role }),
		# a value held past its last measurement, or across months with none:
		# the unmeasured dash, faded, so it reads as stale rather than drawn
		Carried({ pts : List(Pt), role : Role }),
		# the band under a primary line, at the one area opacity
		Area({ pts : List(Pt), base : F32, role : Role, how : How }),
		# a value that holds until it changes, as a threshold does
		Steps({ pts : List(Pt), role : Role }),
		Bars({ boxes : List(Labels.Rect), role : Role }),
		# bars for a period still running, faded
		RunningBars({ boxes : List(Labels.Rect), role : Role }),
		# bars for what is planned, outlined and unfilled
		Planned({ boxes : List(Labels.Rect), role : Role }),
		# bars projected past the last measured day, a dashed outline
		Projected({ boxes : List(Labels.Rect), role : Role }),
		Stacked({ box : Labels.Rect, parts : List({ len : F32, role : Role }), dir : [Up, Right] }),
		Dots({ pts : List(Pt), size : DotSize, role : Role }),
		# a value missing or partial: a hollow ring of the Changed size
		Hollow({ pts : List(Pt), role : Role }),
		# the horizontal grid at each tick's height
		Grid({ ys : List(F32), x0 : F32, x1 : F32 }),
		# the upright rules of an axis running across: time on the trace,
		# value on the power chart
		TimeGrid({ xs : List(F32), y0 : F32, y1 : F32 }),
		# a reference level (zero, 80 %), dashed dash_on on and dash_off off
		Reference({ y : F32, x0 : F32, x1 : F32, spans : List({ x0 : F32, x1 : F32 }) }),
		# an upright dashed marker at a day
		Marker({ x : F32, y0 : F32, y1 : F32 }),
		# the crosshair on the day in focus
		Cursor({ x : F32, y0 : F32, y1 : F32 }),
		# the spans a detector found behind a trace of a sport: a work
		# interval in the sport's colour at Theme.work_alpha, so every
		# sport's block stands out about as much as any other's; any other
		# block, a recovery, a warm-up or a cool-down, in the neutral ink at
		# a_block
		Blocks({ spans : List({ box : Labels.Rect, kind : [Work, Rest, Other] }), sport : Str }),
		# another session drawn under the one shown, on the same scale:
		# straight, in the neutral ink at the ghost opacity, never a colour
		# of its own
		Ghost({ pts : List(Pt) }),
		# a second signal on an axis of its own beside the primary line, as
		# heart rate stands beside power or pace: straight, beside_w wide so
		# the primary leads, in its role's colour
		Beside({ pts : List(Pt), role : Role }),
		# the short marks joining a side axis's labels to its line: one
		# side_tick_w long at each tick's height, outward from the plot's
		# edge at x, in the line's colour; the side axis adds no grid
		SideTicks({ x : F32, ys : List(F32), role : Role }),
		# a key's sample of a line, its top-left at (x, y): a primary line's
		# swatch, or one as thin as the beside line it names
		Key({ x : F32, y : F32, role : Role, beside : Bool }),
		# a level a curve is read against, as a threshold is: the dash of
		# a projection across its span, in its role's colour
		Level({ y : F32, x0 : F32, x1 : F32, role : Role }),
		# one bar per period or item, each of its own meaning and Stress,
		# growing Up or Down from a horizontal baseline, or Right from a
		# vertical one, on the bar gradient
		Columns({ cols : List({ box : Labels.Rect, role : Role, stress : Stress, dir : [Up, Down, Right] }) }),
		# one stack per period, its parts base first, each part on the bar
		# gradient and the whole stack at its period's Stress
		Stacks({ stacks : List({ box : Labels.Rect, parts : List({ len : F32, role : Role }), stress : Stress }) }),
		# the stub a period with nothing to show keeps at its baseline
		Stubs({ boxes : List(Labels.Rect) }),
		# the line bars stand on, its top at y
		Baseline({ x0 : F32, x1 : F32, y : F32 }),
		# the chip under a bar's value label, tinted in the bar's meaning and
		# brighter on the period in focus
		Chips({ chips : List({ box : Labels.Rect, role : Role, focus : Bool }) }),
		# a direction mark ten wide from x, centred on y, in its direction's
		# meaning (trend_role)
		Trend({ x : F32, y : F32, dir : [Up, Down, Flat] }),
		# efforts floating at their levels, as a pool swim's repeats at
		# their paces (Marks.repeat), each box from Marks.repeat_box, in
		# their role's colour
		Repeats({ boxes : List(Labels.Rect), role : Role }),
		# a bracket over each span, its top at y (Marks.bracket)
		Brackets({ spans : List({ x0 : F32, x1 : F32 }), y : F32 }),
		# a key's square at the box Marks.swatch_box gave, naming a filled
		# mark in its role's colour
		Swatch({ box : Labels.Rect, role : Role }),
	]

	dot_size : DotSize -> [Data, Mid, End]
	dot_size = |s|
		match s {
			Event => Mid
			Changed => Data
			End => End
		}

	# the points a line of each kind runs through
	path : List(Pt), How -> List(Pt)
	path = |pts, how|
		match how {
			Straight => pts
			Smooth => Marks.smooth(pts)
		}

	# a value held flat to the next point, then stepping there
	stepped : List(Pt) -> List(Pt)
	stepped = |pts|
		match List.first(pts) {
			Ok(p0) => List.fold(
				List.drop_first(pts, 1),
				[p0],
				|acc, p| match List.last(acc) {
					Ok(q) => List.concat(acc, [{ x: p.x, y: q.y }, p])
					Err(_) => [p]
				},
			)
			Err(_) => []
		}

	series_shapes : Series -> List(Marks.Shape)
	series_shapes = |s|
		match s {
			Line(l) => Marks.line(path(l.pts, l.how), color(l.role))
			Unmeasured(u) => Marks.dashed(u.pts, color(u.role))
			Carried(c) => Marks.dashed(c.pts, Color.with_alpha(color(c.role), Theme.a_dim))
			RunningBars(b) => Marks.batched(List.join(List.map(b.boxes, |x| Marks.bar(x, Color.with_alpha(color(b.role), Theme.a_running), Up))))
			Area(a) => Marks.area(path(a.pts, a.how), a.base, Color.with_alpha(color(a.role), Theme.a_area))
			Steps(st) => Marks.line(stepped(st.pts), color(st.role))
			Bars(b) => Marks.batched(List.join(List.map(b.boxes, |x| Marks.bar(x, bar_color(b.role), Up))))
			Planned(b) => Marks.batched(List.join(List.map(b.boxes, |x| Marks.bar_outline(x, Color.with_alpha(color(b.role), Theme.a_dim)))))
			Projected(b) => Marks.batched(List.join(List.map(b.boxes, |x| Marks.dashed_outline(x, Color.with_alpha(color(b.role), Theme.a_dim)))))
			Stacked(st) => Marks.stack(st.box, List.map(st.parts, |p| { len: p.len, color: color(p.role) }), st.dir)
			Dots(d) => List.join(List.map(d.pts, |p| Marks.dot(p, dot_size(d.size), color(d.role))))
			Hollow(h) => List.join(List.map(h.pts, |p| Marks.hollow(p, color(h.role))))
			Grid(g) => List.join(List.map(g.ys, |y| Marks.grid_h(g.x0, g.x1, y)))
			TimeGrid(g) => List.join(List.map(g.xs, |x| Marks.grid_v(x, g.y0, g.y1)))
			Reference(r) => Marks.ref(r.y, r.x0, r.x1, r.spans)
			Marker(m) => Marks.marker_v(m.x, m.y0, m.y1)
			Cursor(c) => Marks.cursor_v(c.x, c.y0, c.y1)
			Blocks(b) => {
				work = Theme.work_block(color(Sport(b.sport)))
				List.join(List.map(b.spans, |sp| Marks.shade(sp.box, block_color(sp.kind, work))))
			}
			Ghost(gh) => Marks.line(gh.pts, Color.with_alpha(color(Compare), Theme.a_ghost))
			Beside(b) => Marks.beside_line(b.pts, color(b.role))
			SideTicks(t) => List.join(List.map(t.ys, |y| Marks.block({ x: t.x, y: y - Theme.hair_w / 2.0, w: Theme.side_tick_w, h: Theme.hair_w }, color(t.role))))
			Key(k) => if (k.beside) Marks.swatch_beside(k.x, k.y, color(k.role)) else Marks.swatch_line(k.x, k.y, color(k.role))
			Level(l) => Marks.dashed([{ x: l.x0, y: l.y }, { x: l.x1, y: l.y }], color(l.role))
			Columns(c) => Marks.batched(List.join(List.map(c.cols, |b| Marks.bar(b.box, stressed(color(b.role), b.stress), b.dir))))
			Stacks(st) => List.join(List.map(st.stacks, |k| Marks.stack(k.box, List.map(k.parts, |p| { len: p.len, color: stressed(color(p.role), k.stress) }), Up)))
			Stubs(u) => List.join(List.map(u.boxes, Marks.stub))
			Baseline(b) => Marks.baseline(b.x0, b.x1, b.y)
			Chips(c) => List.join(List.map(c.chips, |k| Marks.chip(k.box, color(k.role), k.focus)))
			Trend(t) => Marks.trend(t.x, t.y, t.dir, color(trend_role(t.dir)))
			Repeats(r) => List.join(List.map(r.boxes, |b| Marks.repeat(b, color(r.role))))
			Brackets(b) => List.join(List.map(b.spans, |sp| Marks.bracket(sp.x0, sp.x1, b.y)))
			Swatch(k) => Marks.swatch_bar(k.box, color(k.role))
		}

	# a block's colour: a work interval's, given, or the neutral ink at
	# a_block for any other
	block_color : [Work, Rest, Other], Color.Rgba -> Color.Rgba
	block_color = |kind, work|
		match kind {
			Work => work
			Rest => Color.with_alpha(color(Compare), Theme.a_block)
			Other => Color.with_alpha(color(Compare), Theme.a_block)
		}

	# a line's points cut to the plot's span, so nothing drawn past a
	# panned or zoomed plot's edge shows
	clip : List(Pt), F32, F32 -> List(Pt)
	clip = Marks.clip_x

	# How a period's bar stands among the bars beside it: the one in focus
	# at full strength, a period still running faded, any other at the
	# mark's opacity.
	Stress : [Plain, Focus, Running]

	stressed : Color.Rgba, Stress -> Color.Rgba
	stressed = |c, s| Color.with_alpha(c, if (s == Focus) Theme.a_focus else if (s == Running) Theme.a_running else Theme.a_mark)

	# a direction's meaning: up is improved, down is the alarm, level has no
	# verdict
	trend_role : [Up, Down, Flat] -> Role
	trend_role = |d|
		match d {
			Up => Form
			Down => Alarm
			Flat => Neutral
		}

	# A value chip around a text at value_size, centred on cx, its edge at
	# `edge`: Above puts the chip's bottom there, Below its top.
	chip_box : Scene.Measure, Str, F32, F32, [Above, Below] -> Labels.Rect
	chip_box = |measure, text, cx, edge, side| Marks.chip_box(cx, measure(text, Theme.value_size, Data), Theme.value_size, edge, side)

	# a chip's value: the ink at value_size, centred in its chip
	chip_text : Scene.Measure, Str, Labels.Rect -> Labels.Label(Scene.Item)
	chip_text = |measure, text, box| Scene.fixed(measure, value_item(text), { x: box.x + box.w / 2.0, y: box.y + Theme.chip_py, align: Center }, box)

	# a bar's colour: the rug's quiet ink at its own opacity, any other role
	# in full
	bar_color : Role -> Color.Rgba
	bar_color = |role|
		match role {
			Rug => Color.with_alpha(color(Rug), Theme.a_rug)
			_ => color(role)
		}

	# The carries between runs of measured points and past the last of them:
	# from each run's last point level to the next run's first x and then to
	# its value, and from the last run's last point level to `end_x` when
	# the axis runs on past it. A value holds until a measurement moves it,
	# so the carry is the step the data would draw, marked as not measured.
	carries : List(List(Pt)), F32 -> List(List(Pt))
	carries = |runs, end_x| {
		ends = List.keep_oks(
			runs,
			|r| match (List.first(r), List.last(r)) {
				(Ok(a), Ok(b)) => Ok({ a, b })
				_ => Err(Empty)
			},
		)
		gaps = List.map2(List.drop_last(ends, 1), List.drop_first(ends, 1), |p, q| [p.b, { x: q.a.x, y: p.b.y }, q.a])
		tail =
			match List.last(ends) {
				Ok(e) if end_x > e.b.x + 0.5 => [[e.b, { x: end_x, y: e.b.y }]]
				_ => []
			}
		List.concat(gaps, tail)
	}

	# every series' shapes, in the order given: the first drawn lowest
	shapes : List(Series) -> List(Marks.Shape)
	shapes = |ss| List.join(List.map(ss, series_shapes))

	# ── value labels ─────────────────────────────────────────────────────
	# A value a chart states at a point: a peak, today's value (now), the value
	# the last session left (named by its noun), a best, or the value a line ends on. Its
	# text is the ink and its colour sits on the dot beside it: the highlight for a best, gold for a peak,
	# the series' colour for the rest.
	Kind : [Peak, Now, Last(Str), Best, End]

	Value : { kind : Kind, at : Pt, value : Str, role : Role }

	kind_word : Kind -> Str
	kind_word = |k|
		match k {
			Peak => "highest"
			Now => "now"
			Last(noun) => "last ${noun}"
			Best => "best"
			End => ""
		}

	# A value's words: "highest 38", "now 32", "last ride 235 W", "best 271 W"; an
	# end value is its number alone.
	words : Kind, Str -> Str
	words = |k, v| if (kind_word(k) == "") v else "${kind_word(k)} ${v}"

	# A labelled point as it is drawn: its dot, its colour, its words.
	Stated : { at : Pt, value : Str, text : Str, dot : Color.Rgba }

	# The dot's colour: the highlight for a best, the reward gold for a
	# peak, else the series' colour.
	dot_color : Kind, Role -> Color.Rgba
	dot_color = |k, role|
		match k {
			Best => color(Highlight)
			Peak => color(Reward)
			_ => color(role)
		}

	# Values at one point state ONE label and draw one dot: two values at
	# the same point with the same number read as the first's words and the
	# second's kind, "highest 13, now", a peak or a best joining as "its
	# highest" or "its best", "last ride 247 W, its best"; the dot is the
	# highlight when any of them is a best, else gold when any is a peak.
	# Values at different points, or at one point with different numbers,
	# keep their own labels.
	stated : List(Value) -> List(Stated)
	stated = |vs|
		List.fold(
			vs,
			[],
			|acc, v|
				match List.find_first_index(acc, |s| same_pt(s.at, v.at) and s.value == v.value) {
					Ok(i) =>
						List.map_with_index(
							acc,
							|s, k|
								if k == i {
									dot = if (s.dot == color(Highlight) or v.kind == Best) color(Highlight) else if (s.dot == color(Reward) or v.kind == Peak) color(Reward) else s.dot
									{ ..s, text: if (kind_word(v.kind) == "") s.text else if (v.kind == Peak) "${s.text}, its highest" else if (v.kind == Best) "${s.text}, its best" else "${s.text}, ${kind_word(v.kind)}", dot }
								} else {
									s
								},
						)
					Err(_) => List.append(acc, { at: v.at, value: v.value, text: words(v.kind, v.value), dot: dot_color(v.kind, v.role) })
				},
		)

	same_pt : Pt, Pt -> Bool
	same_pt = |a, b| (a.x - b.x).abs() < 0.5 and (a.y - b.y).abs() < 0.5

	# The one placement rule for a value label: above its dot, label_gap
	# clear of the dot's edge, centred, then ending or starting label_gap
	# past the dot's centre, so a dot by the plot's edge keeps its label
	# inside; then below, centred, ending or starting past the centre; then
	# above and below again, ending or starting label_gap clear of the dot's
	# edge, so a label keeps off a step's riser through the dot. Beside the
	# dot, where the line through it runs, is value_texts' last resort.
	value_spots : Pt -> List(Scene.Anchor)
	value_spots = |at| {
		r = Marks.dot_r(Mid) + Theme.label_gap
		g = Theme.label_gap
		h = Theme.value_size
		rows = [at.y - r - h, at.y + r]
		List.concat(
			List.join(List.map(rows, |y| [{ x: at.x, y, align: Center }, { x: at.x + g, y, align: Right }, { x: at.x - g, y, align: Left }])),
			List.join(List.map(rows, |y| [{ x: at.x - r, y, align: Right }, { x: at.x + r, y, align: Left }])),
		)
	}

	# The value labels at their dots, kept, at one priority. The spots no
	# line of the chart crosses come first, so a label sits on a line or a
	# step only when every clear spot meets another label or a mark: above
	# and below the dot; then beside it, for a dot so close to the plot's
	# edge or its neighbours that nothing above or below fits; then a row
	# further out above and below, at the dot or ending on the region's right
	# edge, for a dot whose neighbours' labels and dots take every row beside
	# it. The crossed spots follow in the same order. A spot whose label
	# would leave the region is never offered, and a label left with none
	# gives way.
	value_texts : Scene.Measure, List(Stated), List(Labels.Seg), U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	value_texts = |measure, ss, segs, prio, region| value_texts_with(measure, ss, |_s| [], segs, prio, region)

	# The value labels as value_texts places them, each with the spots
	# `more` gives it tried before value_spots' own, weighed by the same
	# rule: a chart whose line leaves a dot's height offers the room the line
	# leaves, first over the line.
	value_texts_with : Scene.Measure, List(Stated), (Stated -> List(Scene.Anchor)), List(Labels.Seg), U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	value_texts_with = |measure, ss, more, segs, prio, region|
		List.keep_oks(
			ss,
			|s| {
				it = value_item(s.text)
				w = Scene.width(measure, it)
				box_at = |a| { x: Labels.left_of(a.x, w, a.align), y: a.y, w, h: it.size }
				all = List.concat(more(s), value_spots(s.at))
				crossed = |a| List.any(segs, |sg| Labels.crosses(box_at(a), sg))
				r = Marks.dot_r(Mid) + Theme.label_gap
				beside = [{ x: s.at.x + r, y: s.at.y - it.size / 2.0, align: Left }, { x: s.at.x - r, y: s.at.y - it.size / 2.0, align: Right }]
				g = Theme.label_gap
				far = List.join(List.map([s.at.y - r - 2.0 * it.size - g, s.at.y + r + it.size + g], |y| [{ x: s.at.x + g, y, align: Right }, { x: s.at.x - g, y, align: Left }, { x: s.at.x, y, align: Center }, { x: s.at.x - r, y, align: Right }, { x: s.at.x + r, y, align: Left }, { x: region.x + region.w, y, align: Right }]))
				# only the spots inside the region: a label with none, as on a
				# plot too small for it, gives way
				clear = |a| !(crossed(a))
				out = List.concat(beside, far)
				spots = List.keep_if(List.join([List.keep_if(all, clear), List.keep_if(out, clear), List.keep_if(all, crossed), List.keep_if(out, crossed)]), |a| Labels.inside(box_at(a), region))
				if (List.is_empty(spots)) Err(NoRoom) else Ok(Scene.kept(measure, it, spots, prio, region))
			},
		)

	value_item : Str -> Scene.Item
	value_item = |text| Scene.data(text, Theme.value_size, Theme.ink)

	# a labelled point's dot: one, of the Event size
	value_dots : List(Stated) -> List(Marks.Shape)
	value_dots = |ss| List.join(List.map(ss, |s| Marks.dot(s.at, Mid, s.dot)))

	# the box a labelled point's dot covers, for labels to keep clear of
	dot_box : Stated -> Labels.Rect
	dot_box = |s| {
		r = Marks.dot_r(Mid)
		{ x: s.at.x - r, y: s.at.y - r, w: 2.0 * r, h: 2.0 * r }
	}

	# The end values of lines that end side by side stand in a column: each
	# label at its line's end height, spread so none overlaps the next
	# (end_tops), right-aligned on `edge` when it clears `past` there, else
	# starting at `past`, else ending on `outer`.
	Column : { edge : F32, past : F32, outer : F32 }

	end_texts : Scene.Measure, List(Stated), Column, U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	end_texts = |measure, ss, col, prio, region| {
		tops = end_tops(List.map(ss, |s| s.at.y - Theme.value_size / 2.0), Theme.value_size + 3.0)
		List.map2(
			ss,
			tops,
			|s, top| {
				it = value_item(s.text)
				past = [{ x: col.past, y: top, align: Left }, { x: col.outer, y: top, align: Right }]
				spots = if (col.edge - Scene.width(measure, it) >= col.past) List.concat([{ x: col.edge, y: top, align: Right }], past) else past
				Scene.kept(measure, it, spots, prio, region)
			},
		)
	}

	# The tops of labels `gap` tall, each wanting its own height: taken top
	# to bottom, one starting less than `gap` below the label above it
	# starts `gap` below instead, so none overlaps the next. The answer
	# keeps the order the labels came in.
	end_tops : List(F32), F32 -> List(F32)
	end_tops = |wants, gap| {
		by_y = List.sort_with(List.map_with_index(wants, |y, i| { i, y }), |a, b| if (a.y < b.y) Before else if (a.y > b.y) After else if (a.i < b.i) Before else After)
		placed = List.fold(
			by_y,
			[],
			|acc, w| {
				y = match List.last(acc) {
					Ok(p) => F32.max(w.y, p.y + gap)
					Err(_) => w.y
				}
				List.append(acc, { i: w.i, y })
			},
		)
		List.map_with_index(
			wants,
			|y, i| match List.find_first(placed, |p| p.i == i) {
				Ok(p) => p.y
				Err(_) => y
			},
		)
	}

	# ── too little to chart ──────────────────────────────────────────────
	# A chart draws once its series holds `least` points. With none it is
	# Empty and with fewer it is Sparse, and the view says which in words:
	# an empty chart never draws a measured-looking axis or value.
	State : [Plot, Empty, Sparse]

	state : U64, U64 -> State
	state = |n, least| if (n == 0) Empty else if (n < least) Sparse else Plot

	# A share as a chart states it: the percent spaced after its number, or,
	# when nothing was measured, the words saying so, so no share of nothing
	# reads as a measured 0 % or 100 %.
	share_text : F32, F32 -> Str
	share_text = |part, whole| if (whole <= 0.0) unmeasured_text else value_text(100.0 * part / whole, Percent)

	unmeasured_text : Str
	unmeasured_text = "not measured"

	# ── the chart guard ──────────────────────────────────────────────────
	# A view that draws through Chart draws every series, rule and fill
	# through it: outside comment lines it calls none of the Marks
	# primitives a chart is made of, so its strokes, smoothing, fills,
	# grid, baselines, stubs, value chips, direction marks and dashes are
	# the module's. Cards, toggles, key swatches and chrome dots stay
	# Marks'.
	series_marks : List(Str)
	series_marks = ["Marks.line(", "Marks.dashed(", "Marks.area(", "Marks.smooth(", "Marks.bar(", "Marks.bar_outline(", "Marks.stack(", "Marks.grid_h(", "Marks.grid_v(", "Marks.ref(", "Marks.marker_v(", "Marks.cursor_v(", "Marks.hollow(", "Marks.baseline(", "Marks.stub(", "Marks.chip(", "Marks.trend(", "Marks.beside_line(", "Marks.line_of("]

	findings : Str, Str -> List(Str)
	findings = |name, src| {
		code = Marks.code_of(src)
		List.keep_oks(series_marks, |m| if (Str.contains(code, m)) Ok("${name} draws a chart outside Chart: ${m}") else Err(Clean))
	}
}

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.001

# a flat series is padded to `least` centred on its value, a one-point
# series likewise, a series with no least gets one unit, and a series that
# spans enough keeps its own range
expect Chart.padded(77.0, 77.0, 10.0) == { lo: 72.0, hi: 82.0 }
expect Chart.padded(10.0, 14.0, 10.0) == { lo: 7.0, hi: 17.0 }
expect Chart.padded(5.0, 5.0, 0.0) == { lo: 4.5, hi: 5.5 }
expect Chart.padded(-20.0, 70.0, 10.0) == { lo: -20.0, hi: 70.0 }

# a value maps into its box, the low end at the bottom; a padded flat
# series sits on the middle of the box
expect {
	box = { x: 0.0, y: 100.0, w: 50.0, h: 200.0 }
	s = Chart.padded(42.0, 42.0, 8.0)
	near(Chart.y_at(s, box, 42.0), 200.0) and near(Chart.y_at(s, box, s.lo), 300.0) and near(Chart.y_at(s, box, s.hi), 100.0)
}

# a step is 1, 2 or 5 of a decade, the smallest that keeps the ticks to
# the most allowed; the ticks are its multiples inside the scale
expect Chart.nice_step({ lo: -20.0, hi: 70.0 }, 10) == 10.0
expect Chart.nice_step({ lo: 0.0, hi: 140.0 }, 10) == 20.0
expect Chart.nice_step({ lo: 0.0, hi: 3.0 }, 5) == 1.0
expect Chart.tick_values({ lo: -24.5, hi: 71.0 }, 10.0) == [-20.0, -10.0, 0.0, 10.0, 20.0, 30.0, 40.0, 50.0, 60.0, 70.0]
expect Chart.tick_values({ lo: 0.2, hi: 0.8 }, 1.0) == []

# The axis states each number once and the unit once, on its top tick: a
# step finer than the labels' resolution drops the repeats, and only the
# top label carries the unit, spaced
expect {
	box = { x: 64.0, y: 0.0, w: 100.0, h: 100.0 }
	watts = Chart.ticks({ lo: 260.0, hi: 290.0 }, box, 10.0, Watts)
	fine = Chart.ticks({ lo: 0.0, hi: 2.0 }, box, 0.25, Points)
	List.map(watts, |t| t.label) == ["260", "270", "280", "290 W"]
		and List.map(fine, |t| t.label) == ["0", "1", "2"]
		and List.map(Chart.ticks({ lo: 0.0, hi: 100.0 }, box, 50.0, Percent), |t| t.label) == ["0", "50", "100 %"]
		and List.map(Chart.ticks({ lo: -3.0, hi: 6.0 }, box, 3.0, Named("fitness")), |t| t.label) == ["-3", "0", "3", "6 fitness"]
}

# An axis that names chosen levels reads them by the same rule: the unit
# once, on the top tick, spaced; a signed change with a named unit keeps
# its sign. Each tick sits at its value's height on the scale.
expect {
	box = { x: 104.0, y: 168.0, w: 800.0, h: 336.0 }
	shares = Chart.ticks_at({ lo: 0.0, hi: 100.0 }, box, [0.0, 80.0, 100.0], Percent)
	change = Chart.ticks_at({ lo: -3.0, hi: 4.0 }, box, [-3.0, 4.0], Change("fitness"))
	List.map(shares, |t| t.label) == ["0", "80", "100 %"]
		and List.all(shares, |t| near(t.y, Chart.y_at({ lo: 0.0, hi: 100.0 }, box, t.v)))
		and List.map(change, |t| t.label) == ["-3", "+4 fitness"]
		and List.map(Chart.ticks_at({ lo: -4.0, hi: 0.0 }, box, [-4.0], Change("fitness")), |t| t.label) == ["-4 fitness"]
		and Chart.value_text(0.0, Change("fitness")) == "0 fitness"
}

# A period's bar, stack, stub, baseline, chip and direction mark draw
# through their own marks: a bar on the gradient in its meaning at its
# stress (the mark's opacity, full in focus, faded while running), a
# stack's every part at its stack's stress, a direction teal up, coral
# down and the muted ink level, and a chip tinted in its meaning.
expect {
	box = { x: 0.0, y: 0.0, w: 10.0, h: 40.0 }
	low = { x: 20.0, y: 40.0, w: 10.0, h: 20.0 }
	Chart.shapes([Columns({ cols: [{ box, role: Fitness, stress: Plain, dir: Up }, { box: low, role: Neutral, stress: Running, dir: Down }] })])
		== Marks.batched(List.concat(Marks.bar(box, Color.with_alpha(Theme.ctl_c, Theme.a_mark), Up), Marks.bar(low, Color.with_alpha(Theme.ink_muted, Theme.a_running), Down)))
		and Chart.shapes([Stacks({ stacks: [{ box, parts: [{ len: 30.0, role: Easy }, { len: 10.0, role: Hard }], stress: Focus }] })])
			== Marks.stack(box, [{ len: 30.0, color: Color.with_alpha(Theme.easy_c, Theme.a_focus) }, { len: 10.0, color: Color.with_alpha(Theme.hard_c, Theme.a_focus) }], Up)
		and Chart.shapes([Stubs({ boxes: [low] }), Baseline({ x0: 0.0, x1: 50.0, y: 60.0 })]) == List.concat(Marks.stub(low), Marks.baseline(0.0, 50.0, 60.0))
		and Chart.shapes([Chips({ chips: [{ box: low, role: Alarm, focus: Bool.True }] })]) == Marks.chip(low, Theme.alarm_c, Bool.True)
		and Chart.shapes([Trend({ x: 5.0, y: 9.0, dir: Up }), Trend({ x: 5.0, y: 9.0, dir: Down }), Trend({ x: 5.0, y: 9.0, dir: Flat })])
			== List.join([Marks.trend(5.0, 9.0, Up, Theme.tsb_c), Marks.trend(5.0, 9.0, Down, Theme.alarm_c), Marks.trend(5.0, 9.0, Flat, Theme.ink_muted)])
		and Chart.color(Neutral) == Theme.ink_muted
}

# a value chip holds its text at value_size, chip_px either side and
# chip_py over and under, its text the ink centred in it
expect {
	m = |t, size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.6
	up = Chart.chip_box(m, "+3.5", 100.0, 50.0, Above)
	down = Chart.chip_box(m, "-1.5", 100.0, 50.0, Below)
	t = Chart.chip_text(m, "+3.5", up)
	near(up.y + up.h, 50.0) and near(down.y, 50.0)
		and near(up.w, 4.0 * Theme.value_size * 0.6 + 2.0 * Theme.chip_px) and near(up.h, Theme.value_size + 2.0 * Theme.chip_py)
		and t.item.color == Theme.ink and t.item.size == Theme.value_size
		and t.spots == [{ x: up.x + Theme.chip_px, y: up.y + Theme.chip_py }]
}

# one unit formatter: the unit spaced after the number, a pace in
# minutes and seconds, a signed change with its sign
expect Chart.value_text(271.4, Watts) == "271 W"
expect Chart.value_text(23.0, Hours) == "23 h"
expect Chart.value_text(140.0, Pace500) == "2:20 /500m" and Chart.value_text(65.0, Pace500) == "1:05 /500m"
expect Chart.value_text(100.0, Percent) == "100 %"
expect Chart.value_text(4.0, Signed) == "+4" and Chart.value_text(-3.0, Signed) == "-3" and Chart.value_text(0.0, Signed) == "0"
expect Chart.value_text(18.24, Tonnes) == "18.2 t" and Chart.value_text(6.8, Kilograms) == "7 kg" and Chart.value_text(46.0, Points) == "46"

# the date labels stand the same number of days apart, end on the last
# day and start within two days of the first: a ten-day axis, two weeks,
# and every range's span; a short axis labels every day
expect Chart.date_idxs(10) == [0, 3, 6, 9]
expect Chart.date_idxs(14) == [1, 4, 7, 10, 13]
expect Chart.date_idxs(30) == [1, 8, 15, 22, 29]
expect Chart.date_idxs(60) == [2, 21, 40, 59]
expect Chart.date_idxs(90) == [1, 23, 45, 67, 89]
expect Chart.date_idxs(91) == [0, 18, 36, 54, 72, 90]
expect Chart.date_idxs(3) == [0, 1, 2] and Chart.date_idxs(1) == [0] and Chart.date_idxs(0) == []

# a peak and now on the same point state one label and draw one gold dot;
# a peak and now apart keep two, the peak's dot gold and now's the
# series' colour; one point with two different numbers keeps both
expect {
	p = { x: 100.0, y: 50.0 }
	q = { x: 300.0, y: 80.0 }
	one = Chart.stated([{ kind: Peak, at: p, value: "13", role: Fitness }, { kind: Now, at: p, value: "13", role: Fitness }])
	two = Chart.stated([{ kind: Peak, at: p, value: "38", role: Fitness }, { kind: Now, at: q, value: "32", role: Fitness }])
	split = Chart.stated([{ kind: End, at: p, value: "12.0", role: Fitness }, { kind: End, at: p, value: "-3.0", role: Form }])
	List.map(one, |s| s.text) == ["highest 13, now"] and List.map(one, |s| s.dot) == [Theme.gold_c]
		and List.len(Chart.value_dots(one)) == 1
		and List.map(two, |s| s.text) == ["highest 38", "now 32"] and List.map(two, |s| s.dot) == [Theme.gold_c, Theme.ctl_c]
		and List.map(split, |s| s.text) == ["12.0", "-3.0"]
		and Chart.words(Best, "271 W") == "best 271 W" and Chart.words(Last("ride"), "235 W") == "last ride 235 W"
}

# a best draws the highlight's dot, alone or merged with a peak and a now
# at the same point, and the highlight is no sport's colour
expect {
	p = { x: 100.0, y: 50.0 }
	alone = Chart.stated([{ kind: Best, at: p, value: "254 W", role: Sport("Ride") }])
	merged = Chart.stated([{ kind: Peak, at: p, value: "9", role: Fitness }, { kind: Best, at: p, value: "9", role: Sport("Ride") }, { kind: Now, at: p, value: "9", role: Fitness }])
	List.map(alone, |s| s.dot) == [Theme.highlight_c] and List.map(merged, |s| s.dot) == [Theme.highlight_c]
		and Chart.color(Highlight) == Theme.highlight_c
		and !(List.contains(Theme.sport_palette, Theme.highlight_c))
}

# a value label is the ink at value_size in the data face, its first spot
# centred above its dot clear of the dot's edge, then above ending and
# starting at it, then the same three below, then above and below clear
# of the dot's edge either side, then beside the dot, and a row further out
# above and below last; the spots a line crosses come after every clear
# one. With the line over the dot and a riser down through it, the first
# clear spots are below and off the riser.
expect {
	m = |text, size, _face| U64.to_f32(Str.count_utf8_bytes(text)) * size * 0.6
	region = { x: 0.0, y: 0.0, w: 500.0, h: 500.0 }
	s = { at: { x: 200.0, y: 100.0 }, value: "1", text: "best 1", dot: Theme.highlight_c }
	flat = [{ x0: 0.0, y0: 100.0, x1: 400.0, y1: 100.0 }]
	over = [{ x0: 0.0, y0: 82.0, x1: 400.0, y1: 82.0 }]
	riser = { x0: 200.0, y0: 100.0, x1: 200.0, y1: 140.0 }
	free = Chart.value_texts(m, [s], [], 1, region)
	under = Chart.value_texts(m, [s], over, 1, region)
	past = Chart.value_texts(m, [s], List.append(over, riser), 1, region)
	List.map(free, |l| List.len(l.spots)) == [24] and List.map(Chart.value_texts(m, [s], flat, 1, region), |l| List.len(l.spots)) == [24]
		and List.all(free, |l| List.all(List.drop_first(l.spots, 12), |p| (p.y - 100.0).abs() > Marks.dot_r(Mid) + Theme.label_gap + Theme.value_size))
		and List.all(under, |l| List.all(List.take_first(l.spots, 3), |p| p.y > 100.0))
		and List.all(past, |l| List.all(List.take_first(l.spots, 2), |p| p.y > 100.0 and !(Labels.crosses({ x: p.x, y: p.y, w: l.w, h: l.h }, riser))))
}
expect {
	at = { x: 200.0, y: 100.0 }
	r = Marks.dot_r(Mid) + Theme.label_gap
	it = Chart.value_item("now 32")
	over = 100.0 - r - Theme.value_size
	g = Theme.label_gap
	Chart.value_spots(at) == [{ x: 200.0, y: over, align: Center }, { x: 200.0 + g, y: over, align: Right }, { x: 200.0 - g, y: over, align: Left }, { x: 200.0, y: 100.0 + r, align: Center }, { x: 200.0 + g, y: 100.0 + r, align: Right }, { x: 200.0 - g, y: 100.0 + r, align: Left }, { x: 200.0 - r, y: over, align: Right }, { x: 200.0 + r, y: over, align: Left }, { x: 200.0 - r, y: 100.0 + r, align: Right }, { x: 200.0 + r, y: 100.0 + r, align: Left }]
		and it.color == Theme.ink and it.size == Theme.value_size and it.face == Data
}

# end labels: two that want nearly the same height are pushed apart by the
# gap, the upper one keeping its place; labels already apart stay put; the
# answer keeps the order the labels came in
expect Chart.end_tops([100.0, 98.0, 200.0], 15.0) == [113.0, 98.0, 200.0]
expect Chart.end_tops([50.0, 100.0, 150.0], 15.0) == [50.0, 100.0, 150.0]
expect Chart.end_tops([100.0, 100.0, 100.0], 15.0) == [100.0, 115.0, 130.0]

# a chart with no point is empty, with fewer than it needs sparse; a share
# of nothing is words, never 0 % or 100 %
expect Chart.state(0, 2) == Empty and Chart.state(1, 2) == Sparse and Chart.state(2, 2) == Plot
expect Chart.share_text(0.0, 0.0) == "not measured" and Chart.share_text(5.0, 0.0) == "not measured" and Chart.share_text(1.0, 4.0) == "25 %" and Chart.share_text(4.0, 4.0) == "100 %"

# Ticks a view words itself stand at their values' heights, and the top
# one alone carries the unit; an axis running across carries it on its
# rightmost label, wherever that label sits in the list
expect {
	box = { x: 64.0, y: 0.0, w: 100.0, h: 100.0 }
	ts = Chart.worded({ lo: 0.0, hi: 5.0 }, box, [{ v: 2.0, label: "8:20" }, { v: 4.0, label: "4:10" }], "/mi")
	List.map(ts, |t| t.label) == ["8:20", "4:10 /mi"]
		and List.all(List.map2(ts, [60.0, 20.0], |t, y| near(t.y, y)), |b| b)
		and List.map(Chart.worded({ lo: 0.0, hi: 5.0 }, box, [{ v: 2.0, label: "2" }], ""), |t| t.label) == ["2"]
		and List.map(Chart.across_unit([{ x: 300.0, label: "3:45" }, { x: 100.0, label: "4:15" }], "/mi"), |t| t.label) == ["3:45 /mi", "4:15"]
}

# A pace axis ticks at round paces, one step apart on screen: the step is
# the smallest round one that keeps the ticks to the most allowed, the
# fastest tick stands highest and alone carries the unit, and no two
# ticks read alike
expect {
	box = { x: 64.0, y: 100.0, w: 100.0, h: 300.0 }
	s = { lo: 268.0, hi: 422.0 }
	ts = Chart.pace_ticks(s, box, 7, "/mi")
	gaps = List.map2(List.drop_first(ts, 1), List.drop_last(ts, 1), |a, b| b.y - a.y)
	first_gap = (List.first(gaps)) ?? 0.0
	Chart.pace_step(s, 7) == 30.0
		and List.map(ts, |t| t.label) == ["7:00", "6:30", "6:00", "5:30", "5:00", "4:30 /mi"]
		and List.all(gaps, |gp| near(gp, first_gap)) and first_gap > 0.0
		and List.all(ts, |t| t.y >= box.y and t.y <= box.y + box.h)
		and List.map(Chart.pace_ticks({ lo: 100.0, hi: 128.0 }, box, 7, "/500m"), |t| t.label) == ["2:05", "2:00", "1:55", "1:50", "1:45", "1:40 /500m"]
		and Chart.pace_ticks({ lo: 0.0, hi: 0.0 }, box, 7, "/mi") == []
}

# A pace axis of four ticks or more around a range of paces: its ends and
# every tick between are multiples of one round pace step, at least three
# ticks and at most `most`, and the fastest and slowest values sit inside
# it a quarter step or more clear of its end ticks. A pace that lands on a
# round value still gets a tick beyond it, and a range of one value a step
# either side; no pace gives no axis.
expect {
	cases = [{ f: 134.0, s: 140.0 }, { f: 140.0, s: 195.0 }, { f: 246.0, s: 302.0 }, { f: 71.0, s: 87.0 }, { f: 300.0, s: 300.0 }, { f: 142.9, s: 142.9 }, { f: 180.0, s: 900.0 }, { f: 240.0, s: 245.0 }]
	ok = |c, most| {
		ax = Chart.pace_axis(c.f, c.s, most)
		vs = Chart.pace_axis_values(ax)
		n = List.len(vs)
		List.contains(Chart.pace_steps, ax.step)
			and n >= 3 and n <= most
			and List.all(vs, |v| (v / ax.step - I64.to_f32(F32.round_to_i64_try(v / ax.step) ?? 0)).abs() < 0.001)
			and c.f - ax.scale.lo >= ax.step * Chart.pace_clear and ax.scale.hi - c.s >= ax.step * Chart.pace_clear
			and near((List.first(vs)) ?? 0.0, ax.scale.lo) and near((List.last(vs)) ?? 0.0, ax.scale.hi)
	}
	List.all(cases, |c| ok(c, 7) and ok(c, 5) and ok(c, 4))
		and Chart.pace_axis(134.0, 140.0, 7) == { scale: { lo: 130.0, hi: 145.0 }, step: 5.0 }
		and Chart.pace_axis(140.0, 140.0, 7) == { scale: { lo: 135.0, hi: 145.0 }, step: 5.0 }
		and Chart.pace_axis(0.0, 0.0, 7) == Chart.no_pace_axis
		and Chart.pace_axis(300.0, 200.0, 7) == Chart.no_pace_axis
		and Chart.pace_axis_values(Chart.no_pace_axis) == []
}

# A short pace axis names three paces two steps of the smallest round step
# apart that fits, starting on the step's grid: the fastest value a
# twentieth of the span or more under the top tick, the slowest no more
# than a twentieth past the bottom one. A rower from 2:20 to 3:15 reads
# 2:15, 2:45 and 3:15, a runner from 4:06 to 5:02 4:00, 4:30 and 5:00.
expect {
	cases = [{ f: 134.0, s: 140.0 }, { f: 140.0, s: 195.0 }, { f: 246.0, s: 302.0 }, { f: 71.0, s: 87.0 }, { f: 300.0, s: 300.0 }, { f: 142.9, s: 142.9 }, { f: 180.0, s: 900.0 }, { f: 240.0, s: 245.0 }, { f: 240.0, s: 262.0 }]
	ok = |c| {
		ax = Chart.pace_axis(c.f, c.s, 3)
		vs = Chart.pace_axis_values(ax)
		span = ax.scale.hi - ax.scale.lo
		g = Chart.pace_grid(ax.step)
		List.contains(Chart.pace_steps, ax.step)
			and List.len(vs) == 3
			and List.all(vs, |v| (v / g - I64.to_f32(F32.round_to_i64_try(v / g) ?? 0)).abs() < 0.001)
			and c.f - ax.scale.lo >= span / 20.0 - 0.001 and c.s - ax.scale.hi <= span / 20.0 + 0.001
	}
	List.all(cases, ok)
		and Chart.pace_axis(140.0, 195.0, 3) == { scale: { lo: 135.0, hi: 195.0 }, step: 30.0 }
		and Chart.pace_axis_values(Chart.pace_axis(140.0, 195.0, 3)) == [135.0, 165.0, 195.0]
		and Chart.pace_axis(246.0, 302.0, 3) == { scale: { lo: 240.0, hi: 300.0 }, step: 30.0 }
		and Chart.pace_grid(30.0) == 15.0 and Chart.pace_grid(15.0) == 15.0 and Chart.pace_grid(60.0) == 30.0
}

# A pace axis holds a tick per pace_pitch of its height, three to nine:
# a short panel names three round paces, a tall plot up to nine
expect Chart.pace_most(434.0) == 9 and Chart.pace_most(300.0) == 6 and Chart.pace_most(100.0) == 3 and Chart.pace_most(2000.0) == 9 and Chart.pace_most(-10.0) == 3

# The pace range leaves out what a pace cannot honestly show: a stopped
# watch's zero speeds, a stroll under a third of the median speed and a
# lone GPS jump past the 98th percentile all fall outside it, while the
# work and the recovery both fall inside
expect {
	speeds = List.join([List.repeat(2.5, 60), List.repeat(3.7, 30), List.repeat(0.0, 10), [0.4, 9.0]])
	s = Chart.pace_fit(speeds, 1000.0)
	s.lo > 250.0 and s.lo < 1000.0 / 3.7 and s.hi > 400.0 and s.hi < 420.0
}

# A session that spends a fifth of its samples standing at lights or
# walking under a third of its median speed keeps the axis on the
# running: those samples fall past the percentile trim, and only the
# moving floor leaves them out
expect {
	speeds = List.join([List.repeat(2.5, 60), List.repeat(3.7, 30), List.repeat(0.5, 20)])
	s = Chart.pace_fit(speeds, 1000.0)
	s.hi > 400.0 and s.hi < 450.0 and s.lo < 1000.0 / 3.7
}

# a flat pace still gets a range centred on it, and no moving sample gets
# a scale with no span
expect {
	s = Chart.pace_fit(List.repeat(3.0, 50), 1000.0)
	mid = 1000.0 / 3.0
	near((s.lo + s.hi) / 2.0, mid) and s.hi - s.lo >= mid / 10.0
		and Chart.pace_fit(List.repeat(0.0, 20), 1000.0) == { lo: 0.0, hi: 0.0 }
		and Chart.pace_fit([], 1000.0) == { lo: 0.0, hi: 0.0 }
}

expect near(Chart.quantile([3.0, 1.0, 2.0, 4.0], 0.5), 2.0) and near(Chart.quantile([3.0, 1.0, 2.0, 4.0], 1.0), 4.0) and Chart.quantile([5.0, 1.0], 0.0) == 1.0 and Chart.quantile([], 0.5) == 0.0

# A level draws the projection's dash across its span in its role's
# colour. Blocks shade a work interval in the session's sport colour at
# its own work_alpha, a sport with no colour of its own in the grey, and
# a recovery and every other span in the neutral ink at a_block; a work
# interval never wears form's teal. A ghost is the neutral ink at the
# ghost opacity.
expect {
	box = { x: 0.0, y: 0.0, w: 10.0, h: 40.0 }
	pts = [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 20.0 }]
	plain = Marks.shade(box, Color.with_alpha(Theme.ink_faint, Theme.a_block))
	work = |sport| (Chart.shapes([Blocks({ spans: [{ box, kind: Work }], sport })])) == Marks.shade(box, Theme.work_block(Theme.sport_color(sport)))
	Chart.shapes([Level({ y: 40.0, x0: 10.0, x1: 200.0, role: Form })]) == Marks.dashed([{ x: 10.0, y: 40.0 }, { x: 200.0, y: 40.0 }], Theme.tsb_c)
		and Chart.shapes([Blocks({ spans: [{ box, kind: Work }, { box, kind: Rest }, { box, kind: Other }], sport: "Ride" })]) == List.join([Marks.shade(box, Theme.work_block(Theme.sport_color("Ride"))), plain, plain])
		and List.all(["Ride", "Run", "Rowing", "Swim", "Walk", "WeightTraining", "Yoga", "Crossfit"], work)
		and Chart.shapes([Blocks({ spans: [{ box, kind: Work }], sport: "Crossfit" })]) == Marks.shade(box, Theme.work_block(Theme.other_c))
		and List.all(["Ride", "Run", "Swim", "Crossfit"], |s| Chart.shapes([Blocks({ spans: [{ box, kind: Work }], sport: s })]) != Marks.shade(box, Theme.work_block(Theme.tsb_c)))
		and Chart.shapes([Ghost({ pts: pts })]) == Marks.line(pts, Color.with_alpha(Theme.ink_faint, Theme.a_ghost))
}

# Each kind draws through its own mark: a straight line through its
# points, a smooth one through Marks.smooth, an area at the one area
# opacity, steps holding each value to the next point, the rug in its
# quiet ink, every bar on the gradient, and an unmeasured stretch dashed
expect {
	pts = [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 20.0 }, { x: 20.0, y: 40.0 }]
	box = { x: 0.0, y: 0.0, w: 10.0, h: 40.0 }
	Chart.shapes([Line({ pts, role: Fitness, how: Straight })]) == Marks.line(pts, Theme.ctl_c)
		and Chart.shapes([Line({ pts, role: Fitness, how: Smooth })]) == Marks.line(Marks.smooth(pts), Theme.ctl_c)
		and Chart.shapes([Area({ pts, base: 60.0, role: Fitness, how: Smooth })]) == Marks.area(Marks.smooth(pts), 60.0, Color.with_alpha(Theme.ctl_c, Theme.a_area))
		and Chart.stepped(pts) == [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 50.0 }, { x: 10.0, y: 20.0 }, { x: 20.0, y: 20.0 }, { x: 20.0, y: 40.0 }]
		and Chart.shapes([Bars({ boxes: [box], role: Rug })]) == Marks.batched(Marks.bar(box, Color.with_alpha(Theme.ink_faint, Theme.a_rug), Up))
		and List.len(Chart.shapes([Stacked({ box, parts: [{ len: 20.0, role: Easy }, { len: 20.0, role: Hard }], dir: Up })])) == 2 * Theme.bar_bands
		and Chart.shapes([Unmeasured({ pts, role: Form })]) == Marks.dashed(pts, Theme.tsb_c)
		and Chart.shapes([Carried({ pts, role: Sport("Rowing") })]) == Marks.dashed(pts, Color.with_alpha(Theme.sport_color("Rowing"), Theme.a_dim))
		and Chart.shapes([RunningBars({ boxes: [box], role: Fitness })]) == Marks.batched(Marks.bar(box, Color.with_alpha(Theme.ctl_c, Theme.a_running), Up))
		and Theme.a_area == 32
}

# one colour per meaning: heart rate is its own red, apart from alarm's
# coral, and a comparison, the rug and a sport with no colour of its own
# wear the neutral ink
expect Chart.color(HeartRate) == Theme.hr_c and Theme.hr_c != Theme.alarm_c and Chart.color(Hard) == Theme.alarm_c
expect Chart.color(Compare) == Theme.ink_faint and Chart.color(Rug) == Theme.ink_faint and Chart.color(Sport("Crossfit")) == Theme.ink_faint
expect Chart.color(Strength) == Chart.color(Sport("WeightTraining"))

# A value carries across a gap between measured runs as the step the data
# would draw, level to the next run's first point and then to its value,
# and past the last run to the axis's end; no carry is drawn past an axis
# that ends on the last measurement, and one run alone carries only to
# the end
expect {
	runs = [[{ x: 0.0, y: 50.0 }, { x: 10.0, y: 40.0 }], [{ x: 40.0, y: 30.0 }, { x: 50.0, y: 35.0 }]]
	Chart.carries(runs, 80.0) == [[{ x: 10.0, y: 40.0 }, { x: 40.0, y: 40.0 }, { x: 40.0, y: 30.0 }], [{ x: 50.0, y: 35.0 }, { x: 80.0, y: 35.0 }]]
		and Chart.carries(runs, 50.0) == [[{ x: 10.0, y: 40.0 }, { x: 40.0, y: 40.0 }, { x: 40.0, y: 30.0 }]]
		and Chart.carries([[{ x: 5.0, y: 9.0 }]], 30.0) == [[{ x: 5.0, y: 9.0 }, { x: 30.0, y: 9.0 }]]
		and Chart.carries([], 30.0) == []
}

# A second signal beside the primary draws thinner than a line, in its
# role's colour, so the primary leads; its side axis marks each tick with
# a short rule outward from the plot in the same colour and no grid; a
# key's sample of each line is as thick as the line it names
expect {
	pts = [{ x: 0.0, y: 50.0 }, { x: 100.0, y: 50.0 }]
	beside = Chart.shapes([Beside({ pts, role: HeartRate })])
	line = Chart.shapes([Line({ pts, role: Sport("Ride"), how: Straight })])
	h = |ss| List.fold(List.map(ss, Marks.bounds), 0.0, |a, b| F32.max(a, b.h))
	beside == Marks.beside_line(pts, Theme.hr_c)
		and h(beside) < h(line)
		and Chart.shapes([SideTicks({ x: 500.0, ys: [100.0, 200.0], role: HeartRate })]) == List.concat(Marks.block({ x: 500.0, y: 100.0 - Theme.hair_w / 2.0, w: Theme.side_tick_w, h: Theme.hair_w }, Theme.hr_c), Marks.block({ x: 500.0, y: 200.0 - Theme.hair_w / 2.0, w: Theme.side_tick_w, h: Theme.hair_w }, Theme.hr_c))
		and Chart.shapes([Key({ x: 10.0, y: 20.0, role: Sport("Ride"), beside: Bool.False })]) == Marks.swatch_line(10.0, 20.0, Theme.sport_color("Ride"))
		and h(Chart.shapes([Key({ x: 10.0, y: 20.0, role: HeartRate, beside: Bool.True })])) < h(Chart.shapes([Key({ x: 10.0, y: 20.0, role: HeartRate, beside: Bool.False })]))
}

# a side axis's labels start tick_gap right of the plot, each centred on
# its tick, in the ticks' face
expect {
	m = |t, size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.6
	box = { x: 64.0, y: 100.0, w: 400.0, h: 300.0 }
	ts = Chart.side_texts(m, [{ v: 50.0, y: 300.0, label: "50" }, { v: 100.0, y: 200.0, label: "100 bpm" }], box, 0, { x: 0.0, y: 0.0, w: 600.0, h: 600.0 })
	List.map(ts, |t| t.spots) == [[{ x: 64.0 + 400.0 + Theme.tick_gap, y: 300.0 - Theme.tick_size / 2.0 }], [{ x: 64.0 + 400.0 + Theme.tick_gap, y: 200.0 - Theme.tick_size / 2.0 }]]
		and List.all(ts, |t| t.item.size == Theme.tick_size and t.item.color == Theme.ink_faint)
}

# an axis row keeps every label that has room, and on a plot too narrow
# for all of them the ones that keep label_gap from the last kept
expect {
	m = |s, _size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * 6.0
	xs = [{ x: 20.0, label: "0:00" }, { x: 40.0, label: "10:00" }, { x: 60.0, label: "20:00" }, { x: 80.0, label: "30:00" }]
	List.map(Chart.roomy(m, xs, 10.0), |t| t.label) == ["0:00", "20:00"]
		and List.len(Chart.roomy(m, List.map(xs, |t| { ..t, x: t.x * 3.0 }), 10.0)) == 4
}

# A swim's repeats draw as Marks' repeats in their role's colour, a set's
# bracket as Marks' bracket over each span, and a key's square as Marks'
# square
expect {
	a = Marks.repeat_box(0.0, 30.0, 50.0)
	b = Marks.repeat_box(30.0, 60.0, 40.0)
	k = Marks.swatch_box(0.0, 0.0, 12.0)
	Chart.shapes([Repeats({ boxes: [a, b], role: Sport("Swim") })]) == List.concat(Marks.repeat(a, Theme.sport_color("Swim")), Marks.repeat(b, Theme.sport_color("Swim")))
		and Chart.shapes([Brackets({ spans: [{ x0: 0.0, x1: 60.0 }, { x0: 80.0, x1: 90.0 }], y: 5.0 })]) == List.concat(Marks.bracket(0.0, 60.0, 5.0), Marks.bracket(80.0, 90.0, 5.0))
		and Chart.shapes([Swatch({ box: k, role: Sport("Swim") })]) == Marks.swatch_bar(k, Theme.sport_color("Swim"))
}
