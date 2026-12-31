import core.StrengthTrend
import core.Units
import Chart
import Db
import DemoChips
import DemoStage
import Labels
import LiftFacts
import LiftPage
import Marks
import Scene
import StateLifts
import Theme
import Ui
import UpdateDemo

import Wrap

LiftStage :: [].{
	# The lifts page's stage, the card in the middle. While the open lift
	# has a movement (UpdateDemo, DemoDraw) the card is the movement's: the
	# body, the mistakes to watch for and the clock's chips (DemoStage), and
	# the lift's history and its muscles stand in the numbers card
	# (LiftFacts). A lift with no movement shows its history here, its
	# heaviest weight each day, or for a lift logged without a weight its most
	# reps in a set each day or its longest hold, under plain words saying
	# why no movement shows. A lift shown by its closest movement
	# (DemoCatalog.closest_for) has three lines at the card's top saying it
	# is not the same lift, and the body's room starts under them.
	#
	# `demo_of` reads what the movement's state shows for the open lift,
	# `demo_rect` gives the picture its room, and `chart_room` the history.

	Demo : [NoDemo, Opening, Movement(Str), Unshown(Str)]

	Stage : { box : Labels.Rect, room : Labels.Rect, lift : Str, demo : Demo, lay : Try(DemoStage.Lay, [NoBody]), head : List(LiftPage.HeadLine) }

	# the stage's card for this model (LiftPage.page)
	rect : Ui.Model -> Labels.Rect
	rect = |model| (LiftFacts.page(model)).stage

	# what the stage shows for what the page has open: its card, the room
	# inside it, the lift by its name as logged or the exercise by its id
	# ("" while neither is open), its movement and,
	# while the movement shows or opens, its laying out
	stage : Ui.Model, Scene.Measure -> Stage
	stage = |model, measure| stage_in(model, measure, rect(model))

	# the stage in its card `box`, the page laid out once by the caller
	stage_in : Ui.Model, Scene.Measure, Labels.Rect -> Stage
	stage_in = |model, measure, box| {
		sub = LiftPage.subject(model)
		lift = if (sub.exercise != "") sub.exercise else sub.lift
		room = Marks.room(box)
		demo = demo_of(model, sub)
		head = match model.lifts.demo.shown {
			Open(s, _) | Opening(s) if shows_body(demo) => LiftPage.closest_head(measure, s, room.w)
			_ => []
		}
		# the body's card starts under the closest lines, so no word stands
		# over the body and the band keeps its place at the card's foot
		cut = LiftPage.head_h(head)
		body_box = { ..box, y: box.y + cut, h: F32.max(0.0, box.h - cut) }
		lay = match model.lifts.demo.shown {
			Open(s, _) | Opening(s) if shows_body(demo) => Ok(DemoStage.lay(measure, body_box, model.lifts.demo, s, model.mouse_x, model.mouse_y))
			_ => Err(NoBody)
		}
		{ box, room, lift, demo, lay, head }
	}

	# what the movement's state shows for a lift; a library that cannot be
	# read says why for every lift
	demo_of : Ui.Model, StateLifts.Subject -> Demo
	demo_of = |model, sub| {
		d = model.lifts.demo
		match d.catalog {
			Unreadable(why) if sub.lift != "" or sub.exercise != "" => Unshown(why)
			_ => shown_of(d, sub)
		}
	}

	shown_of : StateLifts.Demo, StateLifts.Subject -> Demo
	shown_of = |d, sub| {
		match d.shown {
			Open(s, _) if StateLifts.is_for(s, sub) => Movement(s.name)
			Opening(s) if StateLifts.is_for(s, sub) => Opening
			Unshown(l, why) if l == sub => Unshown(why)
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

	# The act a click at (x, y) asks of the movement: a chip on the stage, or
	# one muscle alone on a muscle's row in the numbers card.
	click : Ui.Model, Scene.Measure, F32, F32 -> UpdateDemo.Act
	click = |model, measure, x, y| {
		chip = match (stage(model, measure)).lay {
			Ok(l) => DemoStage.act_at(l, x, y)
			Err(_) => NoAct
		}
		match chip {
			NoAct =>
				match LiftFacts.muscle_at(LiftFacts.card(model, measure, LiftFacts.page(model)), x, y) {
					Ok(i) => Muscle(i)
					Err(_) => NoAct
				}
			a => a
		}
	}

	# the icons the movement's chips hold, none while no movement shows
	icons : Stage -> List({ file : Str, box : Labels.Rect, on : Bool })
	icons = |st|
		match st.lay {
			Ok(l) => DemoChips.icons(l.chips)
			Err(_) => []
		}

	shows_body : Demo -> Bool
	shows_body = |d|
		match d {
			Movement(_) | Opening => Bool.True
			_ => Bool.False
		}

	# The words over the stage's history: without a movement, why; while a
	# movement shows, none, the card being the body's; and with no lift
	# none, the stage giving its place to the one card that says why
	# (LiftFacts.region_of).
	said : Str, Demo -> Str
	said = |lift, demo|
		if lift == "" {
			""
		} else {
			match demo {
				Movement(_) | Opening => ""
				Unshown(why) => why
				NoDemo => "no movement to show for this lift yet"
			}
		}

	# the words under the title for a chart of one day, and for a lift with
	# nothing to chart
	one_day_text : Str
	one_day_text = "one day so far - the line starts with the second"

	nothing_text : Str
	nothing_text = "nothing to chart: its sets hold no weight, reps or hold"

	# The words' size and pitch, the gap under them, the chart's text size,
	# the plot's least height, the room a tick label keeps to itself, and the
	# rows round the plot: its title's, the gap a value label takes over the
	# plot, and the months' row under it.
	said_size : F32
	said_size = LiftPage.head_size

	said_pitch : F32
	said_pitch = LiftPage.head_pitch

	said_gap : F32
	said_gap = 16

	chart_size : F32
	chart_size = 11

	title_pitch : F32
	title_pitch = 15

	value_room : F32
	value_room = 10

	months_room : F32
	months_room = 16

	plot_least : F32
	plot_least = 36

	tick_room : F32
	tick_room = 14

	# the plot's left edge past the room's, where the ticks' labels fit it
	tick_column : F32
	tick_column = 34

	# The history's room: the words at the room's top, the chart's title
	# said_gap under them, and the plot under its title down to the months'
	# row at the room's foot. A stage showing a body leaves the history to
	# the numbers card.
	chart_room : Scene.Measure, Stage -> { words : List(Str), title_y : F32, plot_area : Labels.Rect }
	chart_room = |measure, st| {
		r = st.room
		words = Wrap.to_room(measure, said(st.lift, st.demo), said_size, Prose, r.w)
		title_y = r.y + U64.to_f32(List.len(words)) * said_pitch + said_gap
		top = title_y + title_pitch + value_room
		{ words, title_y, plot_area: { x: r.x, y: top, w: r.w, h: F32.max(0.0, r.y + r.h - months_room - top) } }
	}

	# The plot: its box, the area's height and the room's width past the
	# ticks' labels; the scale from zero to a round step past the highest
	# value, a tick for every tick_room of its height, five at most; and
	# each point's place, its day across the span from the first day to the
	# last (one day at the middle).
	Plot : { box : Labels.Rect, scale : Chart.Scale, step : F32, ticks : List(Chart.Tick), pts : List(Labels.Pt), months : List({ x : F32, label : Str }) }

	plot_of : Scene.Measure, Str, LiftPage.Series, Labels.Rect, F32 -> Try(Plot, [NoRoom])
	plot_of = |measure, today, s, area, least| {
		hi = List.fold(s.pts, 0.0, |a, p| F64.max(a, p.v))
		top = F64.max(1.0, hi * 1.08)
		count = if (area.h >= 5.0 * tick_room) 5 else if (area.h >= 3.0 * tick_room) 3 else 2
		step = Chart.nice_step({ lo: 0.0, hi: LiftPage.f32(top) }, count)
		scale = { lo: 0.0, hi: LiftPage.ceil_of(LiftPage.f32(top) / step) * step }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, step, Points)
		lab = F32.max(tick_column, List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, chart_size, Data))) + 6.0)
		box = { x: area.x + lab, y: area.y, w: F32.max(0.0, area.w - lab), h: area.h }
		if box.h < least or box.w < 60.0 {
			Err(NoRoom)
		} else {
			days = List.map(s.pts, |p| StrengthTrend.day_number(p.day) ?? 0)
			d0 = (List.first(days)) ?? 0
			d1 = (List.last(days)) ?? d0
			span = I64.to_f32(d1 - d0)
			x_of = |d| if (span <= 0.0) box.x + box.w / 2.0 else box.x + I64.to_f32(d - d0) / span * box.w
			pts = List.map2(days, s.pts, |d, p| { x: x_of(d), y: Chart.y_at(scale, box, LiftPage.f32(p.v)) })
			Ok({ box, scale, step, ticks: Chart.ticks(scale, box, step, Points), pts, months: LiftPage.month_marks(today, s.pts, d0, d1, x_of) })
		}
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
	Drawn : { st : Stage, words : List(Str), title_y : F32, title : Str, note : Str, plot : Try(Plot, [NoRoom, Nothing]), series : Try(LiftPage.Series, [Nothing]) }

	drawn : Ui.Model, Scene.Measure, LiftPage.Page -> Drawn
	drawn = |model, measure, page| {
		st = stage_in(model, measure, page.stage)
		cr = chart_room(measure, st)
		s = match LiftPage.page_lift(model) {
			Ok(l) if !(shows_body(st.demo)) => LiftPage.series_of(model.lifts.strength.mass, l)
			_ => Err(Nothing)
		}
		one = match s {
			Ok(x) => List.len(x.pts) == 1
			Err(_) => Bool.False
		}
		# a one-day chart's note takes its lines under the title
		note_h = if (one) U64.to_f32(List.len(Wrap.to_room(measure, one_day_text, chart_size, Data, st.room.w))) * title_pitch else 0.0
		area = { ..cr.plot_area, y: cr.plot_area.y + note_h, h: cr.plot_area.h - note_h }
		plot = match s {
			Ok(x) => plot_of(measure, model.lifts.strength.today, x, area, plot_least).map_err(|_| NoRoom)
			Err(_) => Err(Nothing)
		}
		title = match (s, plot) {
			(Ok(x), Ok(_)) => x.title
			(Ok(_), Err(_)) => ""
			(Err(_), _) => if (st.lift == "" or shows_body(st.demo) or LiftPage.page_lift(model).is_err()) "" else nothing_text
		}
		note = match (s, plot) {
			(Ok(_), Ok(_)) if one => one_day_text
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
		head = List.map(d.st.head, |h| at(h.text, said_size, Prose, Theme.ink_muted, r.x, r.y + (said_pitch - said_size) / 2.0 + h.y))
		words = List.map_with_index(d.words, |t, i| at(t, said_size, Prose, Theme.ink_muted, r.x, r.y + (said_pitch - said_size) / 2.0 + U64.to_f32(i) * said_pitch))
		small = |text, y| List.map_with_index(Wrap.to_room(measure, text, chart_size, Data, r.w), |t, i| at(t, chart_size, Data, Theme.ink_faint, r.x, y + (title_pitch - chart_size) / 2.0 + U64.to_f32(i) * title_pitch))
		title = if (d.title == "") [] else small(d.title, d.title_y)
		note = if (d.note == "") [] else small(d.note, d.title_y + title_pitch)
		chart = match (d.plot, d.series) {
			(Ok(p), Ok(s)) => plot_texts(measure, p, s, region)
			_ => []
		}
		List.join([head, words, title, note, chart])
	}

	# the movement's words and chips, none while no movement shows
	lay_texts : Scene.Measure, Stage -> List(Labels.Label(Scene.Item))
	lay_texts = |measure, st|
		match st.lay {
			Ok(l) => DemoStage.texts(measure, l, st.box)
			Err(_) => []
		}

	# A plot's labels at chart_size: each tick right-aligned before the plot
	# and centred on its level, the months under it, and the newest value in
	# the bright ink over its point, ending there, or starting there where
	# it would pass the plot's left edge.
	plot_texts : Scene.Measure, Plot, LiftPage.Series, Labels.Rect -> List(Labels.Label(Scene.Item))
	plot_texts = |measure, p, s, region| {
		newest = (List.last(p.pts)) ?? { x: p.box.x, y: p.box.y }
		value = (List.last(s.pts)).map_ok(|x| (s.label)(x.v)) ?? ""
		vw = measure(value, chart_size, Data)
		align = if (newest.x - vw < p.box.x) Left else Right
		ticks = List.map(p.ticks, |t| Scene.fixed(measure, Scene.data(t.label, chart_size, Theme.ink_faint), { x: p.box.x - 6.0, y: t.y - chart_size / 2.0, align: Right }, region))
		months = List.map(Chart.roomy(measure, p.months, chart_size), |m| Scene.fixed(measure, Scene.data(m.label, chart_size, Theme.ink_faint), { x: held(measure, m, p.box), y: p.box.y + p.box.h + 4.0, align: Center }, region))
		newest_label = if (value == "") [] else [Scene.fixed(measure, Scene.data(value, chart_size, Theme.ink), { x: newest.x, y: newest.y - chart_size - Marks.dot_r(Data) - 2.0, align }, region)]
		List.join([ticks, months, newest_label])
	}

	# a month's label centred on its mark, held inside the plot's width so
	# its first and last stay clear of the ticks and inside the card
	held : Scene.Measure, { x : F32, label : Str }, Labels.Rect -> F32
	held = |measure, m, box| {
		half = measure(m.label, chart_size, Data) / 2.0
		F32.max(box.x + half, F32.min(box.x + box.w - half, m.x))
	}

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
	title = |units, x| (LiftPage.series_of(units, x)).map_ok(|s| s.title) ?? ""
	vals = |units, x| (LiftPage.series_of(units, x)).map_ok(|s| List.map(s.pts, |p| F64.round_to_i64_try(p.v) ?? 0)) ?? []
	title(Metric, l) == "heaviest weight each day, kg" and title(Imperial, l) == "heaviest weight each day, lb" and vals(Imperial, l) == [20, 25]
		and title(Metric, { ..l, points: [], body: Reps([{ day: "2026-12-24", n: 15 }]) }) == "most reps in a set each day"
		and title(Metric, { ..l, points: [], body: Holds([{ day: "2026-12-24", n: 60 }]) }) == "longest hold each day, s"
		and (LiftPage.series_of(Metric, { ..l, points: [] })).is_err()
		and LiftStage.said("Goblet Squat", NoDemo) == "no movement to show for this lift yet"
		and LiftStage.said("Goblet Squat", Movement("Dumbbell Goblet Squat")) == ""
		and LiftStage.said("", Opening) == ""
}

# the axis names each first of a month inside a lift's span, and a span
# shorter than a month by its first and last days, a day over a year back
# with its year; past two years of span the axis names each year
expect {
	x = |d| I64.to_f32(d)
	day = |s| StrengthTrend.day_number(s) ?? 0
	pts = |a, b| [{ day: a, v: 1.0 }, { day: b, v: 2.0 }]
	List.map(LiftPage.month_marks("2026-12-25", pts("2026-08-08", "2026-12-24"), day("2026-08-08"), day("2026-12-24"), x), |m| m.label) == ["Sep", "Oct", "Nov", "Dec"]
		and List.map(LiftPage.month_marks("2026-12-25", pts("2026-12-10", "2026-12-24"), day("2026-12-10"), day("2026-12-24"), x), |m| m.label) == ["10 Dec", "24 Dec"]
		and List.map(LiftPage.month_marks("2026-12-25", pts("2026-12-30", "2027-01-08"), day("2026-12-30"), day("2027-01-08"), x), |m| m.label) == ["Jan"]
		and List.map(LiftPage.month_marks("2026-12-25", pts("2021-03-02", "2026-12-24"), day("2021-03-02"), day("2026-12-24"), x), |m| m.label) == ["2022", "2023", "2024", "2025", "2026"]
		and List.map(LiftPage.month_marks("2026-12-25", pts("2024-11-02", "2024-11-20"), day("2024-11-02"), day("2024-11-20"), x), |m| m.label) == ["2 Nov 2024", "20 Nov 2024"]
}
