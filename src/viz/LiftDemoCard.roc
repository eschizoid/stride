import Chart
import Labels
import LiftFacts
import LiftPage
import LiftStage
import Marks
import Scene
import Theme
import Ui

LiftDemoCard :: [].{
	# The lift's card while its movement shows or opens on the stage: the
	# lift's name, the exercise drawn, the lift's numbers (LiftFacts), and
	# under them the lift's history as the stage charts it for a lift with
	# no movement (LiftStage.series_of), in the room the numbers leave; a
	# card that leaves it less than chart_least draws no history.

	Card : {
		on : Bool,
		region : Labels.Rect,
		lines : List(LiftFacts.Line),
		plot : Try(LiftStage.Plot, [NoRoom, Nothing]),
		series : Try(LiftStage.Series, [Nothing]),
	}

	# the history's height, its title and its plot, at most and at least
	chart_h : F32
	chart_h = 150

	chart_least : F32
	chart_least = 70

	# the plot's own least height, lower than the stage's: a strip of the
	# lift's days under its numbers
	plot_least : F32
	plot_least = 20

	# a title's line and the gap under it
	head_pitch : F32
	head_pitch = 14

	# the gap between two blocks of the card
	block_gap : F32
	block_gap = 10

	card : Ui.Model, Scene.Measure -> Card
	card = |model, measure| {
		region = (LiftPage.page(model)).facts
		off = { on: Bool.False, region, lines: [], plot: Err(Nothing), series: Err(Nothing) }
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
				fs = LiftFacts.facts(model.lifts.strength, l)
				foot = room.y + room.h
				fl = LiftFacts.listed(measure, fs, room, head_end, foot)
				series = LiftStage.series_of(model.lifts.strength.mass, l)
				chart_y = fl.y + 4
				h = F32.min(chart_h, foot - chart_y)
				plot = match series {
					Ok(x) if h >= chart_least => LiftStage.plot_of(measure, model.lifts.strength.today, x, { x: room.x, y: chart_y + head_pitch, w: room.w, h: h - head_pitch }, plot_least).map_err(|_| NoRoom)
					Ok(_) => Err(NoRoom)
					Err(_) => Err(Nothing)
				}
				chart_title = match (plot, series) {
					(Ok(_), Ok(x)) => [heading(x.title, room, chart_y)]
					_ => []
				}
				{ on: Bool.True, region, lines: List.join([title, [demo_line], fl.out, chart_title]), plot, series }
			}
			_ => off
		}
	}

	# a line in the data face at the chart titles' size
	heading : Str, Labels.Rect, F32 -> LiftFacts.Line
	heading = |text, room, y| { text, x: room.x, y, align: Left, size: 11, face: Data, color: Theme.ink_faint }

	texts : Scene.Measure, Card -> List(Labels.Label(Scene.Item))
	texts = |measure, c| {
		lines = List.map(c.lines, |ln| Scene.fixed(measure, { text: ln.text, size: ln.size, color: ln.color, face: ln.face, prep: Fresh }, { x: ln.x, y: ln.y, align: if (ln.align == Right) Right else Left }, c.region))
		chart = match (c.plot, c.series) {
			(Ok(p), Ok(s)) => LiftStage.plot_texts(measure, p, s, c.region)
			_ => []
		}
		List.concat(lines, chart)
	}

	shapes : Card -> List(Marks.Shape)
	shapes = |c|
		match c.plot {
			Ok(p) => Chart.shapes(LiftStage.series(p))
			Err(_) => []
		}

	# the shapes the gate holds text off: the history's dots
	marks : Card -> List(Labels.Mark)
	marks = |c| LiftStage.dot_marks(c.plot, "the lift card")

	# the history's line, point to point, for a value label to keep off
	segs : Card -> List(Labels.Seg)
	segs = |c|
		match c.plot {
			Ok(p) => LiftStage.segs(p)
			Err(_) => []
		}
}
