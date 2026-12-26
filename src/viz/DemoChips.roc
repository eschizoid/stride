import Labels
import Marks
import Scene
import Segmented
import StateLifts
import UpdateDemo

DemoChips :: [].{
	# The movement's chips: each a choice row (Segmented) carrying the act a
	# click on each of its options asks (UpdateDemo.Act), laid left to right
	# in rows inside a width, so what is drawn is what is clicked. The stage
	# holds the clock's chips under the body (`clock`), the lift's card the
	# mistakes to watch for (`mistakes`).
	Chip : { control : Segmented.Control, acts : List(UpdateDemo.Act) }

	# a chip before it is placed: its options' labels, the one filled (an
	# index past the last fills none) and the act of each
	Want : { labels : List(Str), chosen : U64, acts : List(UpdateDemo.Act) }

	gap : F32
	gap = 4.0

	# a row of chips and the gap under it
	pitch : F32
	pitch = Segmented.height + gap

	# The clock's chips: the wrong and right switch while a mistake is
	# shown, then the pause, the speed and the body, a switch between the
	# woman and the man.
	clock : StateLifts.Demo -> List(Want)
	clock = |d| {
		ask = d.ask
		# a movement resting for want of a touch shows as paused
		playing = ask.playing and !(d.rested)
		form = match ask.mistake {
			Wrong(_) => [{ labels: ["wrong", "right"], chosen: 0, acts: [Form(Bool.False), Form(Bool.True)] }]
			Right(_) => [{ labels: ["wrong", "right"], chosen: 1, acts: [Form(Bool.False), Form(Bool.True)] }]
			None => []
		}
		speed = if (ask.speed > 0.75) "speed 1x" else if (ask.speed > 0.375) "speed 0.5x" else "speed 0.25x"
		List.concat(
			form,
			[
				{ labels: [if (playing) "pause" else "play"], chosen: if (playing) 1 else 0, acts: [Pause] },
				{ labels: [speed], chosen: if (ask.speed > 0.75) 1 else 0, acts: [Slower] },
				{ labels: ["woman", "man"], chosen: if (d.body == "female") 0 else 1, acts: [Body("female"), Body("male")] },
			],
		)
	}

	# a chip a mistake, by its own words, the one shown filled; three at
	# most, as the keys 1, 2 and 3 reach
	mistakes : StateLifts.Shown, StateLifts.Ask -> List(Want)
	mistakes = |s, ask| {
		shown = match ask.mistake {
			Wrong(m) | Right(m) => m
			None => ""
		}
		List.map(List.take_first(s.mistakes, 3), |m| { labels: [m.label], chosen: if (m.id == shown) 0 else 1, acts: [ShowMistake(m.id)] })
	}

	# a chip's width before it is placed: as wide as its words need
	width_of : Scene.Measure, Want -> F32
	width_of = |measure, w| Segmented.snug_span(measure, w.labels)

	# The chips in rows from (x, top) inside the width w. Centred rows keep
	# the chips' order, a new row where the next chip would pass the right
	# edge, each row centred in the width; Ordered rows do the same from the
	# left edge. Left rows put each chip in the first row with room for it,
	# so short chips share a row and the chips take as few rows as their
	# order allows.
	flow : Scene.Measure, F32, F32, F32, [Left, Centre, Ordered], List(Want) -> List(Chip)
	flow = |measure, x, w, top, align, wants| {
		placed = List.fold(
			wants,
			{ ends: [], out: [] },
			|acc, want| {
				wd = width_of(measure, want)
				fits = |e| e == x or e + wd <= x + w
				row = match align {
					Left => List.find_first_index(acc.ends, fits) ?? List.len(acc.ends)
					Centre | Ordered =>
						match List.last(acc.ends) {
							Ok(e) if fits(e) => List.len(acc.ends) - 1
							_ => List.len(acc.ends)
						}
				}
				at = (List.get(acc.ends, row)) ?? x
				ends = if (row < List.len(acc.ends)) (List.set(acc.ends, row, at + wd + gap)) ?? [] else List.append(acc.ends, at + wd + gap)
				{ ends, out: List.append(acc.out, { want, at, row, wd }) }
			},
		)
		List.map(
			placed.out,
			|p| {
				ends = (List.get(placed.ends, p.row)) ?? x
				shift = match align {
					Centre => F32.max(0.0, (x + w - (ends - gap)) / 2.0)
					Left | Ordered => 0.0
				}
				y = top + U64.to_f32(p.row) * pitch
				x0 = p.at + shift
				c = Segmented.snug(measure, x0, p.want.labels, p.want.chosen)
				{ control: moved(c, y - Segmented.top), acts: p.want.acts }
			},
		)
	}

	# a control moved down by dy from the chip row
	moved : Segmented.Control, F32 -> Segmented.Control
	moved = |c, dy| {
		down = |b| { ..b, y: b.y + dy }
		{ box: down(c.box), segs: List.map(c.segs, |s| { ..s, box: down(s.box), hit: down(s.hit) }) }
	}

	# the height the chips take, the gap under the last row included; none
	# take none
	height : List(Chip) -> F32
	height = |cs|
		match List.first(cs) {
			Ok(c0) => {
				top = List.fold(cs, c0.control.box.y, |m, c| F32.min(m, c.control.box.y))
				bottom = List.fold(cs, c0.control.box.y, |m, c| F32.max(m, c.control.box.y + c.control.box.h))
				bottom - top + gap
			}
			Err(_) => 0.0
		}

	# the act a click at (x, y) asks, NoAct off every chip
	act_at : List(Chip), F32, F32 -> UpdateDemo.Act
	act_at = |cs, x, y|
		List.fold_until(
			cs,
			NoAct,
			|_, c|
				match Segmented.hit(c.control, x, y) {
					Ok(i) => Break((List.get(c.acts, i)) ?? NoAct)
					Err(_) => Continue(NoAct)
				},
		)

	shapes : List(Chip), F32, F32 -> List(Marks.Shape)
	shapes = |cs, mx, my| List.join(List.map(cs, |c| Segmented.shapes(c.control, mx, my)))

	texts : List(Chip), Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |cs, measure| List.join(List.map(cs, |c| Segmented.texts(c.control, measure, [])))

	marks : List(Chip) -> List(Labels.Mark)
	marks = |cs| List.join(List.map(cs, |c| Segmented.marks(c.control)))
}

# chips wrap to a new row where the next would pass the width, a row
# centred in it when asked, and a click lands on the act of the option
# under it and on none off every chip
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.2
	ask = StateLifts.no_demo.ask
	wants = DemoChips.clock({ ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("knees") } })
	wide = DemoChips.flow(measure, 0, 1000, 100, Left, wants)
	narrow = DemoChips.flow(measure, 0, 200, 100, Left, wants)
	centred = DemoChips.flow(measure, 0, 1000, 100, Centre, wants)
	first = |cs| (List.first(cs)).map_ok(|c| c.control.box) ?? { x: -1, y: -1, w: 0, h: 0 }
	List.len(wants) == 4 and List.all(wide, |c| c.control.box.y == 100)
		and List.any(narrow, |c| c.control.box.y > 100) and (first(centred)).x > 0
		and DemoChips.act_at(wide, (first(wide)).x + 2, 110) == Form(Bool.False)
		and DemoChips.act_at(wide, -50, -50) == NoAct
		and DemoChips.height([]) == 0
}

# left rows put a short chip in the first row with room for it, so a long
# chip between two short ones leaves them sharing the first row
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.2
	chip = |label| { labels: [label], chosen: 1, acts: [Pause] }
	short = DemoChips.width_of(measure, chip("Knees cave in"))
	long = DemoChips.width_of(measure, chip("Heels come off the floor"))
	room = short + long - 1
	cs = DemoChips.flow(measure, 0, room, 0, Left, [chip("Knees cave in"), chip("Heels come off the floor"), chip("Back rounds")])
	List.map(cs, |c| c.control.box.y) == [0, DemoChips.pitch, 0]
}
