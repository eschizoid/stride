import core.StrengthTrend
import core.Units
import Chart
import Db
import DemoStage
import Labels
import LiftPage
import Marks
import Scene
import StateLifts
import Theme
import Ui
import UpdateDemo

LiftStage :: [].{
	# The lifts page's stage, the card in the middle. While the open lift
	# has a movement (UpdateDemo, DemoDraw) the card is the movement's: the
	# body, its muscles, the mistakes to watch for and the clock's chips
	# (DemoStage), and the lift's history stands in the lift's card
	# (LiftDemoCard). A lift with no movement shows its history here, its
	# heaviest weight a day, or for a lift logged without a weight its most
	# reps in one set a day or its longest hold, under plain words saying
	# why no movement shows.
	#
	# `demo_of` reads what the movement's state shows for the open lift,
	# `demo_rect` gives the picture its room, and `chart_room` the history.

	Demo : [NoDemo, Opening, Movement(Str), Unshown(Str)]

	Stage : { box : Labels.Rect, room : Labels.Rect, lift : Str, demo : Demo, lay : Try(DemoStage.Lay, [NoBody]) }

	# the stage's card for this model (LiftPage.page)
	rect : Ui.Model -> Labels.Rect
	rect = |model| (LiftPage.page(model)).stage

	# what the stage shows for the open lift: its card, the room inside it,
	# the lift by its name as logged ("" while no lift is), its movement and,
	# while the movement shows or opens, its laying out
	stage : Ui.Model, Scene.Measure -> Stage
	stage = |model, measure| {
		box = rect(model)
		lift = (LiftPage.open_lift(model)).map_ok(|l| l.exercise) ?? ""
		room = Marks.room(box)
		demo = demo_of(model, lift)
		lay = match model.lifts.demo.shown {
			Open(s, _) | Opening(s) if shows_body(demo) => Ok(DemoStage.lay(measure, room, model.lifts.demo, s, model.mouse_x, model.mouse_y))
			_ => Err(NoBody)
		}
		{ box, room, lift, demo, lay }
	}

	# what the movement's state shows for a lift; a library that cannot be
	# read says why for every lift
	demo_of : Ui.Model, Str -> Demo
	demo_of = |model, lift| {
		d = model.lifts.demo
		match d.catalog {
			Unreadable(why) if lift != "" => Unshown(why)
			_ => shown_of(d, lift)
		}
	}

	shown_of : StateLifts.Demo, Str -> Demo
	shown_of = |d, lift| {
		match d.shown {
			Open(s, _) if s.lift == lift => Movement(s.name)
			Opening(s) if s.lift == lift => Opening
			Unshown(l, why) if l == lift => Unshown(why)
			_ => NoDemo
		}
	}

	# the picture's room and the box the body is fitted into, none while no
	# movement shows
	demo_rect : Stage -> { picture : Labels.Rect, fit : Labels.Rect }
	demo_rect = |st|
		match st.lay {
			Ok(l) => { picture: l.picture, fit: l.fit }
			Err(_) => { picture: { x: st.room.x, y: st.room.y, w: 0, h: 0 }, fit: { x: st.room.x, y: st.room.y, w: 0, h: 0 } }
		}

	# the act a click at (x, y) asks of the movement's chips and muscles
	click : Ui.Model, Scene.Measure, F32, F32 -> UpdateDemo.Act
	click = |model, measure, x, y|
		match (stage(model, measure)).lay {
			Ok(l) => DemoStage.act_at(l, x, y)
			Err(_) => NoAct
		}

	shows_body : Demo -> Bool
	shows_body = |d|
		match d {
			Movement(_) | Opening => Bool.True
			_ => Bool.False
		}

	# The words over the stage's history: with no lift, that there is
	# nothing to show; without a movement, why; while a movement shows,
	# none, the card being the body's.
	said : Str, Demo -> Str
	said = |lift, demo|
		if lift == "" {
			"no lift is logged yet, so there is nothing to show here"
		} else {
			match demo {
				Movement(_) | Opening => ""
				Unshown(why) => why
				NoDemo => "no movement to show for this lift yet"
			}
		}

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

	# The history's room: the words at the room's top, the chart's title
	# under them and the plot under its title down to the room's foot. A
	# stage showing a body leaves the history to the lift's card.
	chart_room : Scene.Measure, Stage -> { words : List(Str), title_y : F32, plot_area : Labels.Rect }
	chart_room = |measure, st| {
		r = st.room
		words = LiftPage.wrap_most(measure, said(st.lift, st.demo), said_size, Prose, r.w, 3)
		title_y = r.y + U64.to_f32(List.len(words)) * said_pitch + 8.0
		top = title_y + 18.0
		{ words, title_y, plot_area: { x: r.x, y: top, w: r.w, h: F32.max(0.0, r.y + r.h - top) } }
	}

	# The plot: its box, inside the area left of the ticks' labels, a value
	# label's height under the area's top and the months' row above its
	# foot; the scale from zero to a round step past the highest value; and
	# each point's place, its day across the span from the first day to the
	# last (one day at the middle).
	Plot : { box : Labels.Rect, scale : Chart.Scale, step : F32, ticks : List(Chart.Tick), pts : List(Labels.Pt), months : List({ x : F32, label : Str }) }

	plot_of : Scene.Measure, Str, Series, Labels.Rect, F32 -> Try(Plot, [NoRoom])
	plot_of = |measure, today, s, area, least| {
		hi = List.fold(s.pts, 0.0, |a, p| F64.max(a, p.v))
		top = F64.max(1.0, hi * 1.08)
		# at most a tick for every tick_room of the plot's height, five at most
		plot_h = area.h - Theme.value_size - Theme.label_gap - Theme.tick_gap - Theme.tick_size - 2.0
		count = if (plot_h >= 5.0 * tick_room) 5 else if (plot_h >= 3.0 * tick_room) 3 else 2
		step = Chart.nice_step({ lo: 0.0, hi: LiftPage.f32(top) }, count)
		scale = { lo: 0.0, hi: ceil_of(LiftPage.f32(top) / step) * step }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, step, Named(s.unit))
		lab = List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data))) + Theme.tick_gap
		box = { x: area.x + lab, y: area.y + Theme.value_size + Theme.label_gap, w: F32.max(0.0, area.w - lab - 24.0), h: area.h - Theme.value_size - Theme.label_gap - Theme.tick_gap - Theme.tick_size - 2.0 }
		if box.h < least or box.w < 60.0 {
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

	# the height a tick label needs to itself
	tick_room : F32
	tick_room = 14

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
		st = stage(model, measure)
		cr = chart_room(measure, st)
		s = match LiftPage.open_lift(model) {
			Ok(l) if !(shows_body(st.demo)) => series_of(model.lifts.strength.mass, l)
			_ => Err(Nothing)
		}
		plot = match s {
			Ok(x) => plot_of(measure, model.lifts.strength.today, x, cr.plot_area, plot_least).map_err(|_| NoRoom)
			Err(_) => Err(Nothing)
		}
		title = match (s, plot) {
			(Ok(x), Ok(_)) => x.title
			(Ok(_), Err(_)) => ""
			(Err(_), _) => if (st.lift == "" or shows_body(st.demo)) "" else nothing_text
		}
		note = match (s, plot) {
			(Ok(x), Ok(_)) if List.len(x.pts) == 1 => one_day_text
			_ => ""
		}
		{ st, words: cr.words, title_y: cr.title_y, title, note, plot, series: s }
	}

	# every word the stage writes: its own, then the movement's, which the
	# window draws over the picture (lay_texts)
	texts : Scene.Measure, Drawn -> List(Labels.Label(Scene.Item))
	texts = |measure, d| List.concat(base_texts(measure, d), lay_texts(measure, d.st))

	# the words under the picture: the history's and the stage's own
	base_texts : Scene.Measure, Drawn -> List(Labels.Label(Scene.Item))
	base_texts = |measure, d| {
		region = d.st.box
		r = d.st.room
		at = |s, size, face, c, x, y| Scene.fixed(measure, { text: s, size, color: c, face, prep: Fresh }, { x, y, align: Left }, region)
		words = List.map_with_index(d.words, |t, i| at(t, said_size, Prose, Theme.ink_muted, r.x, r.y + U64.to_f32(i) * said_pitch))
		title = if (d.title == "") [] else [at(LiftPage.cut(measure, d.title, 11.0, Data, r.w), 11.0, Data, Theme.ink_faint, r.x, d.title_y)]
		note = if (d.note == "") [] else [at(LiftPage.cut(measure, d.note, 11.0, Data, r.w), 11.0, Data, Theme.ink_faint, r.x, d.title_y + 14.0)]
		chart = match (d.plot, d.series) {
			(Ok(p), Ok(s)) => plot_texts(measure, p, s, region)
			_ => []
		}
		List.join([words, title, note, chart])
	}

	# the movement's words and chips, none while no movement shows
	lay_texts : Scene.Measure, Stage -> List(Labels.Label(Scene.Item))
	lay_texts = |measure, st|
		match st.lay {
			Ok(l) => DemoStage.texts(measure, l, st.box)
			Err(_) => []
		}

	# a plot's tick, month and newest value labels, held to the region
	plot_texts : Scene.Measure, Plot, Series, Labels.Rect -> List(Labels.Label(Scene.Item))
	plot_texts = |measure, p, s, region| {
		newest = (List.last(p.pts)) ?? { x: p.box.x, y: p.box.y }
		value = (List.last(s.pts)).map_ok(|x| (s.label)(x.v)) ?? ""
		List.join([
			Chart.tick_texts(measure, p.ticks, p.box, 2, region),
			Chart.x_texts(measure, p.months, p.box, region),
			Chart.value_texts(measure, Chart.stated([{ kind: End, at: newest, value, role: Strength }]), segs(p), 1, { x: p.box.x, y: p.box.y - Theme.label_gap - Theme.value_size, w: p.box.w, h: p.box.h + Theme.label_gap + Theme.value_size }),
		])
	}

	# a strip's labels: the axis's ticks and months, and no newest value
	strip_texts : Scene.Measure, Plot, Labels.Rect -> List(Labels.Label(Scene.Item))
	strip_texts = |measure, p, region| List.concat(Chart.tick_texts(measure, p.ticks, p.box, 2, region), Chart.x_texts(measure, p.months, p.box, region))

	# the line's segments, point to point, for the value label to keep off
	segs : Plot -> List(Labels.Seg)
	segs = |p| List.map2(List.drop_last(p.pts, 1), List.drop_first(p.pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })

	# every mark the stage draws: the history's, then the movement's chips
	# and bars, which the window draws over the picture (layer_shapes)
	shapes : Drawn -> List(Marks.Shape)
	shapes = |d| List.concat(chart_shapes(d), layer_shapes(d))

	chart_shapes : Drawn -> List(Marks.Shape)
	chart_shapes = |d|
		match d.plot {
			Ok(p) => Chart.shapes(series(p))
			Err(_) => []
		}

	layer_shapes : Drawn -> List(Marks.Shape)
	layer_shapes = |d| (d.st.lay).map_ok(DemoStage.shapes) ?? []

	# the shapes the gate holds text off: each point's dot, each chip
	marks : Drawn -> List(Labels.Mark)
	marks = |d| List.concat(dot_marks(d.plot, "the stage"), (d.st.lay).map_ok(DemoStage.marks) ?? [])

	# each point's dot, keyed by its card
	dot_marks : Try(Plot, _), Str -> List(Labels.Mark)
	dot_marks = |plot, card|
		match plot {
			Ok(p) => List.map_with_index(p.pts, |pt, i| { key: "${card}'s point ${U64.to_str(i)}", box: { x: pt.x - Marks.dot_r(Data), y: pt.y - Marks.dot_r(Data), w: 2.0 * Marks.dot_r(Data), h: 2.0 * Marks.dot_r(Data) } })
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
		and LiftStage.said("Goblet Squat", NoDemo) == "no movement to show for this lift yet"
		and LiftStage.said("Goblet Squat", Movement("Dumbbell Goblet Squat")) == ""
		and LiftStage.said("", Opening) == "no lift is logged yet, so there is nothing to show here"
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
