import Chart
import DemoStage
import Labels
import LiftFacts
import LiftPage
import LiftStage
import Marks
import Scene
import Segmented
import Theme
import Ui
import UpdateDemo

LiftDemoCard :: [].{
	# The lift's card while its movement shows or opens on the stage: the
	# lift's name, the exercise drawn, the lift's numbers (LiftFacts), the
	# muscles that work as bars, most first, each as long as its share
	# beside the muscle that works most, in the body's muscle colour (a
	# click shows one alone), and the lift's history as the stage charts it
	# for a lift with no movement (LiftStage.series_of) in the room left. A
	# card too short for all of it leaves out from the end: the history,
	# then the muscles, then the numbers by their own rule.

	Card : {
		on : Bool,
		region : Labels.Rect,
		lines : List(LiftFacts.Line),
		plot : Try(LiftStage.Plot, [NoRoom, Nothing]),
		series : Try(LiftStage.Series, [Nothing]),
		bars : List(DemoStage.Bar),
		mx : F32,
		my : F32,
	}

	# the history's height, its title and its plot, at most and at least
	chart_h : F32
	chart_h = 150

	chart_least : F32
	chart_least = 49

	# the plot's own least height, lower than the stage's: a strip of the
	# lift's days under its numbers
	plot_least : F32
	plot_least = 12

	# The history here is a strip under its title: the room a plot keeps for
	# its newest value's label goes to the plot, the lift's numbers naming
	# that value already (LiftStage.strip_texts).
	value_room : F32
	value_room = Theme.value_size + Theme.label_gap

	# the half of a tick's label that stands over the plot's top
	tick_half : F32
	tick_half = Theme.tick_size / 2

	# a title's line and the gap under it
	head_pitch : F32
	head_pitch = 12

	# the gap between two blocks of the card
	block_gap : F32
	block_gap = 8

	# the gap over the muscles, under the last line of numbers
	muscle_gap : F32
	muscle_gap = 4

	card : Ui.Model, Scene.Measure -> Card
	card = |model, measure| {
		region = (LiftPage.page(model)).facts
		off = { on: Bool.False, region, lines: [], plot: Err(Nothing), series: Err(Nothing), bars: [], mx: model.mouse_x, my: model.mouse_y }
		shown = match model.lifts.demo.shown {
			Open(s, _) | Opening(s) => Ok(s)
			_ => Err(NotShown)
		}
		match (LiftPage.open_lift(model), shown) {
			(Ok(l), Ok(s)) if LiftPage.shows_body(model) and s.lift == l.exercise => {
				room = Marks.room(region)
				title = LiftFacts.title_lines(model, measure, l, room)
				demo_y = room.y + U64.to_f32(List.len(title)) * (Theme.lead_size(model.win.w) + 4)
				demo_line = heading(LiftPage.cut(measure, "demo: ${s.name}", 11, Data, room.w), room, demo_y)
				head_end = demo_y + 14 + block_gap
				fs = LiftFacts.facts(model.lifts.strength, model.settings.stored.connected, l)
				foot = room.y + room.h
				ms = DemoStage.ranked(s.muscles)
				muscles_h = if (List.is_empty(ms)) 0 else head_pitch + U64.to_f32(List.len(ms)) * DemoStage.bar_pitch + block_gap
				facts_h = (LiftFacts.listed(measure, fs, room, 0, 1000000)).y
				# what does not fit goes from the end: the chart, then the
				# muscles, then the facts by their own rule
				with_muscles = head_end + facts_h + muscles_h <= foot
				fl = LiftFacts.listed(measure, fs, room, head_end, foot)
				muscle_y = fl.y + muscle_gap
				bars = if (with_muscles) DemoStage.bars_of(measure, ms, { x: room.x, y: muscle_y + head_pitch, w: room.w, h: muscles_h - head_pitch }, model.lifts.demo.ask) else []
				muscle_head = if (List.is_empty(bars)) [] else [heading(muscles_text, room, muscle_y)]
				series = LiftStage.series_of(model.lifts.strength.mass, l)
				chart_y = (if (List.is_empty(bars)) fl.y else muscle_y + muscles_h - block_gap) + 4
				h = F32.min(chart_h, foot - chart_y)
				# the history comes after the muscles: none when they were left out
				plot = match series {
					Ok(x) if h >= chart_least and (with_muscles or List.is_empty(ms)) => LiftStage.plot_of(measure, model.lifts.strength.today, x, { x: room.x, y: chart_y + head_pitch + tick_half - value_room, w: room.w, h: h - head_pitch - tick_half + value_room }, plot_least).map_err(|_| NoRoom)
					Ok(_) => Err(NoRoom)
					Err(_) => Err(Nothing)
				}
				chart_title = match (plot, series) {
					(Ok(_), Ok(x)) => [heading(x.title, room, chart_y)]
					_ => []
				}
				{ ..off, on: Bool.True, lines: List.join([title, [demo_line], fl.out, muscle_head, chart_title]), plot, series, bars }
			}
			_ => off
		}
	}

	muscles_text : Str
	muscles_text = "muscles, most first"

	# a line in the data face at the chart titles' size
	heading : Str, Labels.Rect, F32 -> LiftFacts.Line
	heading = |text, room, y| { text, x: room.x, y, align: Left, size: 11, face: Data, color: Theme.ink_faint }

	texts : Scene.Measure, Card -> List(Labels.Label(Scene.Item))
	texts = |measure, c| {
		lines = List.map(c.lines, |ln| Scene.fixed(measure, { text: ln.text, size: ln.size, color: ln.color, face: ln.face, prep: Fresh }, { x: ln.x, y: ln.y, align: if (ln.align == Right) Right else Left }, c.region))
		chart = match (c.plot, c.series) {
			(Ok(p), Ok(_)) => LiftStage.strip_texts(measure, p, c.region)
			_ => []
		}
		names = List.map(c.bars, |b| Scene.fixed(measure, Scene.data(b.name, DemoStage.text_size, if (b.on) Theme.ink_muted else Theme.ink_faint), { x: b.row.x + 4, y: b.row.y + 1, align: Left }, c.region))
		List.join([lines, chart, names])
	}

	shapes : Card -> List(Marks.Shape)
	shapes = |c| {
		chart = match c.plot {
			Ok(p) => Chart.shapes(LiftStage.series(p))
			Err(_) => []
		}
		hot = List.join(List.map(c.bars, |b| if (Marks.inside(c.mx, c.my, b.row)) Segmented.lit(b.row, Hot) else []))
		bars = List.join(List.map(c.bars, |b| Marks.round(b.bar, Theme.bar_r, DemoStage.bar_c(b.on))))
		List.join([chart, hot, bars])
	}

	# the shapes the gate holds text off: the history's dots and each bar
	marks : Card -> List(Labels.Mark)
	marks = |c| List.concat(LiftStage.dot_marks(c.plot, "the lift card"), List.map(c.bars, |b| { key: "the ${b.name} bar", box: b.bar }))

	# the history's line, point to point, for a value label to keep off
	segs : Card -> List(Labels.Seg)
	segs = |c|
		match c.plot {
			Ok(p) => LiftStage.segs(p)
			Err(_) => []
		}

	# the act a click at (x, y) asks of the movement: a chip on the stage,
	# or one muscle alone on a muscle's row in this card
	click : Ui.Model, Scene.Measure, F32, F32 -> UpdateDemo.Act
	click = |model, measure, x, y|
		match LiftStage.click(model, measure, x, y) {
			NoAct =>
				match List.find_first((card(model, measure)).bars, |b| Marks.inside(x, y, b.row)) {
					Ok(b) => Muscle(b.index)
					Err(_) => NoAct
				}
			a => a
		}
}
