import core.StrengthTrend
import core.Units
import Chart
import Db
import Labels
import LiftPage
import Marks
import Scene
import Theme
import Ui

LiftStage :: [].{
	# The lifts page's stage, the card in the middle: the place the open
	# lift's movement stands, once a movement is drawn for it. No lift has
	# one yet, so the stage says so in plain words and gives its room to
	# the lift's own history, its heaviest weight a day drawn large, or for
	# a lift logged without a weight its most reps in one set a day or its
	# longest hold.
	#
	# The seam for a movement: `stage` hands its drawer the card's box, the
	# room inside it, the open lift and what the stage shows for it. A
	# movement joins `Demo` as a tag of its own, `demo_of` returns it for
	# the lifts it is drawn for, and the drawer paints it in the room; the
	# chart below then moves out of its way (`chart_room`). A lift with no
	# movement keeps NoDemo and the words that say so.

	Demo : [NoDemo]

	Stage : { box : Labels.Rect, room : Labels.Rect, lift : Str, demo : Demo }

	# the stage's card in a window of this size (LiftPage.layout)
	rect : { w : F32, h : F32 } -> Labels.Rect
	rect = |win| (LiftPage.layout(win)).stage

	# what the stage shows for the open lift: its card, the room inside it,
	# the lift by its name as logged ("" while no lift is), and its movement
	stage : Ui.Model -> Stage
	stage = |model| {
		box = rect(model.win)
		lift = (LiftPage.open_lift(model)).map_ok(|l| l.exercise) ?? ""
		{ box, room: Marks.room(box), lift, demo: demo_of(lift) }
	}

	# the movement drawn for a lift; none is drawn for any lift yet
	demo_of : Str -> Demo
	demo_of = |_lift| NoDemo

	# The words over the stage: that the lift has no movement to show; with
	# no lift, that there is nothing to show.
	said : Str -> Str
	said = |lift| if (lift == "") "no lift is logged yet, so there is nothing to show here" else "no movement to show for this lift yet"

	# ── the chart ──────────────────────────────────────────────────────────
	# What the stage charts for a lift: its heaviest weight a day in the
	# view's unit; for a lift with no weight its most reps in one set a day,
	# or its longest hold a day in seconds; nothing for a lift with none of
	# these. Each point is a day and its value.
	Series : { title : Str, unit : Str, pts : List({ day : Str, v : F64 }), label : F64 -> Str }

	series_of : [Metric, Imperial], Db.Lift -> Try(Series, [Nothing])
	series_of = |units, l| {
		word = match units {
			Metric => "kg"
			Imperial => "lb"
		}
		shown = |kg|
			match units {
				Metric => kg
				Imperial => kg / Units.lb_kg
			}
		back = |v|
			match units {
				Metric => v
				Imperial => v * Units.lb_kg
			}
		if !(List.is_empty(l.points)) {
			Ok({ title: "heaviest weight a day, ${word}", unit: word, pts: List.map(l.points, |p| { day: p.day, v: shown(p.kg) }), label: |v| LiftPage.mass(units, back(v)) })
		} else {
			match l.body {
				Reps(pts) => Ok({ title: "most reps in one set a day", unit: "reps", pts: List.map(pts, |p| { day: p.day, v: I64.to_f64(p.n) }), label: |v| I64.to_str(F64.round_to_i64_try(v) ?? 0) })
				Holds(pts) => Ok({ title: "longest hold a day, s", unit: "s", pts: List.map(pts, |p| { day: p.day, v: I64.to_f64(p.n) }), label: |v| "${I64.to_str(F64.round_to_i64_try(v) ?? 0)} s" })
				NoBody => Err(Nothing)
			}
		}
	}

	# the words under the title for a chart of one day, and for a lift with
	# nothing to chart
	one_day_text : Str
	one_day_text = "one day so far - the line starts with the second"

	nothing_text : Str
	nothing_text = "nothing to chart: its sets hold no weight, reps or hold"

	# The text's size and pitch, the plot's least height, and the rows the
	# axes take: the ticks' labels at the plot's left and the months under it.
	said_size : F32
	said_size = 13

	said_pitch : F32
	said_pitch = 17

	plot_least : F32
	plot_least = 36

	# The chart's room: the stage's room under its words and the title.
	chart_room : Scene.Measure, Stage -> { words : List(Str), title_y : F32, plot_area : Labels.Rect }
	chart_room = |measure, st| {
		words = LiftPage.wrap_most(measure, said(st.lift), said_size, Prose, st.room.w, 3)
		title_y = st.room.y + U64.to_f32(List.len(words)) * said_pitch + 8.0
		top = title_y + 18.0
		{ words, title_y, plot_area: { x: st.room.x, y: top, w: st.room.w, h: F32.max(0.0, st.room.y + st.room.h - top) } }
	}

	# The plot: its box, inside the area left of the ticks' labels, a value
	# label's height under the area's top and the months' row above its
	# foot; the scale from zero to a round step past the highest value; and
	# each point's place, its day across the span from the first day to the
	# last (one day at the middle).
	Plot : { box : Labels.Rect, scale : Chart.Scale, step : F32, ticks : List(Chart.Tick), pts : List(Labels.Pt), months : List({ x : F32, label : Str }) }

	plot_of : Scene.Measure, Str, Series, Labels.Rect -> Try(Plot, [NoRoom])
	plot_of = |measure, today, s, area| {
		hi = List.fold(s.pts, 0.0, |a, p| F64.max(a, p.v))
		top = F64.max(1.0, hi * 1.08)
		step = Chart.nice_step({ lo: 0.0, hi: LiftPage.f32(top) }, 5)
		scale = { lo: 0.0, hi: ceil_of(LiftPage.f32(top) / step) * step }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, step, Named(s.unit))
		lab = List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data))) + Theme.tick_gap
		box = { x: area.x + lab, y: area.y + Theme.value_size + Theme.label_gap, w: F32.max(0.0, area.w - lab - 24.0), h: area.h - Theme.value_size - Theme.label_gap - Theme.tick_gap - Theme.tick_size - 2.0 }
		if box.h < plot_least or box.w < 60.0 {
			Err(NoRoom)
		} else {
			days = List.map(s.pts, |p| StrengthTrend.day_number(p.day) ?? 0)
			d0 = (List.first(days)) ?? 0
			d1 = (List.last(days)) ?? d0
			span = I64.to_f32(d1 - d0)
			x_of = |d| if (span <= 0.0) box.x + box.w / 2.0 else box.x + I64.to_f32(d - d0) / span * box.w
			pts = List.map2(days, s.pts, |d, p| { x: x_of(d), y: Chart.y_at(scale, box, LiftPage.f32(p.v)) })
			Ok({ box, scale, step, ticks: Chart.ticks(scale, box, step, Named(s.unit)), pts, months: month_marks(today, s.pts, d0, d1, x_of) })
		}
	}

	# the least whole number at or above a value
	ceil_of : F32 -> F32
	ceil_of = |v| {
		r = I64.to_f32(F32.round_to_i64_try(v) ?? 0)
		if (r < v) r + 1.0 else r
	}

	# The marks the axis names: each first of a month inside the span by its
	# month's name, however long the span; past two years of span, each
	# first of a year alone, by its year, so a long history reads by years;
	# and with less than a month's span its first and last days, a year on
	# a day more than a year from today (LiftPage.dated).
	month_marks : Str, List({ day : Str, v : F64 }), I64, I64, (I64 -> F32) -> List({ x : F32, label : Str })
	month_marks = |today, pts, d0, d1, x_of| {
		first = (List.first(pts)) ?? { day: "", v: 0.0 }
		last = (List.last(pts)) ?? first
		ym = |d| {
			b = Str.to_utf8(d)
			y = I64.from_str(Str.from_utf8_lossy(List.take_first(b, 4))) ?? 0
			m = I64.from_str(Str.from_utf8_lossy(List.sublist(b, { start: 5, len: 2 }))) ?? 1
			y * 12 + m - 1
		}
		a = ym(first.day)
		n = I64.max(0, ym(last.day) - a)
		years = n > 24
		starts = List.keep_oks(
			List.map_with_index(List.repeat({}, I64.to_u64_wrap(n)), |_u, i| a + U64.to_i64_wrap(i) + 1),
			|k| {
				y = k // 12
				m = k % 12 + 1
				day = "${I64.to_str(y)}-${if (m < 10) "0" else ""}${I64.to_str(m)}-01"
				match StrengthTrend.day_number(day) {
					Ok(dn) if dn > d0 and dn <= d1 and (!years or m == 1) => Ok({ x: x_of(dn), label: if (years) I64.to_str(y) else LiftPage.month_word(I64.to_u64_wrap(m)) })
					_ => Err(Outside)
				}
			},
		)
		if (List.len(starts) >= 1) starts
		else if (d1 > d0) [{ x: x_of(d0), label: LiftPage.dated(today, first.day) }, { x: x_of(d1), label: LiftPage.dated(today, last.day) }]
		else [{ x: x_of(d0), label: LiftPage.dated(today, first.day) }]
	}

	# the plot's series: a grid rule at each tick above zero, the baseline,
	# the line from day to day in lifting's colour, a dot on every day while
	# the days are few enough to tell apart and on the newest always
	series : Plot -> List(Chart.Series)
	series = |p| {
		few = List.len(p.pts) <= 40
		List.join([
			[Grid({ ys: List.keep_oks(p.ticks, |t| if (t.v > 0.0) Ok(t.y) else Err(Zero)), x0: p.box.x, x1: p.box.x + p.box.w }), Baseline({ x0: p.box.x, x1: p.box.x + p.box.w, y: p.box.y + p.box.h })],
			if (List.len(p.pts) >= 2) [Line({ pts: p.pts, role: Strength, how: Straight })] else [],
			if (few) [Dots({ pts: p.pts, size: Changed, role: Strength })] else [Dots({ pts: List.take_last(p.pts, 1), size: Changed, role: Strength })],
		])
	}

	# ── what the stage writes and draws ────────────────────────────────────
	Drawn : { st : Stage, words : List(Str), title_y : F32, title : Str, note : Str, plot : Try(Plot, [NoRoom, Nothing]), series : Try(Series, [Nothing]) }

	drawn : Ui.Model, Scene.Measure -> Drawn
	drawn = |model, measure| {
		st = stage(model)
		cr = chart_room(measure, st)
		s = match LiftPage.open_lift(model) {
			Ok(l) => series_of(model.lifts.strength.mass, l)
			Err(_) => Err(Nothing)
		}
		plot = match s {
			Ok(x) => plot_of(measure, model.lifts.strength.today, x, cr.plot_area).map_err(|_| NoRoom)
			Err(_) => Err(Nothing)
		}
		title = match s {
			Ok(x) => x.title
			Err(_) => if (st.lift == "") "" else nothing_text
		}
		note = match s {
			Ok(x) if List.len(x.pts) == 1 => one_day_text
			_ => ""
		}
		{ st, words: cr.words, title_y: cr.title_y, title, note, plot, series: s }
	}

	texts : Scene.Measure, Drawn -> List(Labels.Label(Scene.Item))
	texts = |measure, d| {
		region = d.st.box
		r = d.st.room
		at = |s, size, face, c, x, y| Scene.fixed(measure, { text: s, size, color: c, face, prep: Fresh }, { x, y, align: Left }, region)
		words = List.map_with_index(d.words, |t, i| at(t, said_size, Prose, Theme.ink_muted, r.x, r.y + U64.to_f32(i) * said_pitch))
		title = if (d.title == "") [] else [at(LiftPage.cut(measure, d.title, 11.0, Data, r.w), 11.0, Data, Theme.ink_faint, r.x, d.title_y)]
		note = if (d.note == "") [] else [at(LiftPage.cut(measure, d.note, 11.0, Data, r.w), 11.0, Data, Theme.ink_faint, r.x, d.title_y + 14.0)]
		chart = match (d.plot, d.series) {
			(Ok(p), Ok(s)) => {
				newest = (List.last(p.pts)) ?? { x: p.box.x, y: p.box.y }
				value = (List.last(s.pts)).map_ok(|x| (s.label)(x.v)) ?? ""
				List.join([
					Chart.tick_texts(measure, p.ticks, p.box, 2, region),
					Chart.x_texts(measure, p.months, p.box, region),
					Chart.value_texts(measure, Chart.stated([{ kind: End, at: newest, value, role: Strength }]), segs(p), 1, { x: p.box.x, y: p.box.y - Theme.label_gap - Theme.value_size, w: p.box.w, h: p.box.h + Theme.label_gap + Theme.value_size }),
				])
			}
			_ => []
		}
		List.join([words, title, note, chart])
	}

	# the line's segments, point to point, for the value label to keep off
	segs : Plot -> List(Labels.Seg)
	segs = |p| List.map2(List.drop_last(p.pts, 1), List.drop_first(p.pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })

	shapes : Drawn -> List(Marks.Shape)
	shapes = |d|
		match d.plot {
			Ok(p) => Chart.shapes(series(p))
			Err(_) => []
		}

	# the shapes the gate holds text off: each point's dot
	marks : Drawn -> List(Labels.Mark)
	marks = |d|
		match d.plot {
			Ok(p) => List.map_with_index(p.pts, |pt, i| { key: "the stage's point ${U64.to_str(i)}", box: { x: pt.x - Marks.dot_r(Data), y: pt.y - Marks.dot_r(Data), w: 2.0 * Marks.dot_r(Data), h: 2.0 * Marks.dot_r(Data) } })
			Err(_) => []
		}
}

# the stage charts a lift's heaviest weight a day in the view's unit, a
# lift with no weight its most reps or its longest hold, and nothing for a
# lift with none; until a movement is drawn for a lift it shows none
expect {
	l = { exercise: "Goblet Squat", points: [{ day: "2026-12-10", kg: 9.0718474 }, { day: "2026-12-24", kg: 11.3398093 }], e1rm: HoldsOnly, trend: NoEstimate, days: 2, last_day: "2026-12-24", last_sets: [], body: NoBody }
	title = |units, x| (LiftStage.series_of(units, x)).map_ok(|s| s.title) ?? ""
	vals = |units, x| (LiftStage.series_of(units, x)).map_ok(|s| List.map(s.pts, |p| F64.round_to_i64_try(p.v) ?? 0)) ?? []
	title(Metric, l) == "heaviest weight a day, kg" and title(Imperial, l) == "heaviest weight a day, lb" and vals(Imperial, l) == [20, 25]
		and title(Metric, { ..l, points: [], body: Reps([{ day: "2026-12-24", n: 15 }]) }) == "most reps in one set a day"
		and title(Metric, { ..l, points: [], body: Holds([{ day: "2026-12-24", n: 60 }]) }) == "longest hold a day, s"
		and (LiftStage.series_of(Metric, { ..l, points: [] })).is_err()
		and LiftStage.demo_of("Goblet Squat") == NoDemo
		and LiftStage.said("Goblet Squat") == "no movement to show for this lift yet"
}

# the axis names each first of a month inside a lift's span, and a span
# shorter than a month by its first and last days, a day over a year back
# with its year; past two years of span the axis names each year
expect {
	x = |d| I64.to_f32(d)
	day = |s| StrengthTrend.day_number(s) ?? 0
	pts = |a, b| [{ day: a, v: 1.0 }, { day: b, v: 2.0 }]
	List.map(LiftStage.month_marks("2026-12-25", pts("2026-08-08", "2026-12-24"), day("2026-08-08"), day("2026-12-24"), x), |m| m.label) == ["Sep", "Oct", "Nov", "Dec"]
		and List.map(LiftStage.month_marks("2026-12-25", pts("2026-12-10", "2026-12-24"), day("2026-12-10"), day("2026-12-24"), x), |m| m.label) == ["10 Dec", "24 Dec"]
		and List.map(LiftStage.month_marks("2026-12-25", pts("2026-12-30", "2027-01-08"), day("2026-12-30"), day("2027-01-08"), x), |m| m.label) == ["Jan"]
		and List.map(LiftStage.month_marks("2026-12-25", pts("2021-03-02", "2026-12-24"), day("2021-03-02"), day("2026-12-24"), x), |m| m.label) == ["2022", "2023", "2024", "2025", "2026"]
		and List.map(LiftStage.month_marks("2026-12-25", pts("2024-11-02", "2024-11-20"), day("2024-11-02"), day("2024-11-20"), x), |m| m.label) == ["2 Nov 2024", "20 Nov 2024"]
}
