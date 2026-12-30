import Labels
import Marks
import NavIcons
import Scene
import Segmented
import StateLifts
import UpdateDemo

DemoChips :: [].{
	# The movement's chips: each a choice row (Segmented's small row)
	# carrying the act a click on each of its options asks (UpdateDemo.Act),
	# laid left to right in rows inside a width, so what is drawn is what is
	# clicked. The stage holds the clock's chips (`clock`) and the mistakes
	# to watch for (`mistakes`). A chip may hold an icon in place of its
	# words (Segmented.icon_chip): the pause chip holds Lucide's pause while
	# the movement plays and its play while it does not.
	Chip : { control : Segmented.Control, acts : List(UpdateDemo.Act), icon : Str }

	# a chip before it is placed: its options' labels, the one filled (an
	# index past the last fills none), the act of each, and its icon's file
	# ("" for words)
	Want : { labels : List(Str), chosen : U64, acts : List(UpdateDemo.Act), icon : Str }

	gap : F32
	gap = 4.0

	# a row of chips and the gap under it
	pitch : F32
	pitch = Segmented.height + gap

	pause_file : Str
	pause_file = NavIcons.pause_file

	play_file : Str
	play_file = NavIcons.play_file

	# The clock's chips: the wrong and right switch while a mistake is
	# shown, then the pause, the speed and the body, a switch between the
	# woman and the man.
	clock : StateLifts.Demo -> List(Want)
	clock = |d| {
		ask = d.ask
		# a movement resting for want of a touch shows as paused
		playing = ask.playing and !(d.rested)
		form = match ask.mistake {
			Wrong(_) => [{ labels: ["wrong", "right"], chosen: 0, acts: [Form(Bool.False), Form(Bool.True)], icon: "" }]
			Right(_) => [{ labels: ["wrong", "right"], chosen: 1, acts: [Form(Bool.False), Form(Bool.True)], icon: "" }]
			None => []
		}
		speed = if (ask.speed > 0.75) "speed 1x" else if (ask.speed > 0.375) "speed 0.5x" else "speed 0.25x"
		List.concat(
			form,
			[
				{ labels: [if (playing) "pause" else "play"], chosen: if (playing) 1 else 0, acts: [Pause], icon: if (playing) pause_file else play_file },
				{ labels: [speed], chosen: if (ask.speed > 0.75) 1 else 0, acts: [Slower], icon: "" },
				{ labels: ["woman", "man"], chosen: if (d.body == "female") 0 else 1, acts: [Body("female"), Body("male")], icon: "" },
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
		List.map(List.take_first(s.mistakes, 3), |m| { labels: [m.label], chosen: if (m.id == shown) 0 else 1, acts: [ShowMistake(m.id)], icon: "" })
	}

	# a chip's width before it is placed: as wide as its words need, or the
	# icon chip's width
	width_of : Scene.Measure, Want -> F32
	width_of = |measure, w| if (w.icon != "") (Segmented.icon_chip(0, "", Bool.False)).box.w else Segmented.small_span(measure, w.labels)

	# the widths of chips in one row, the gaps between them included
	row_w : Scene.Measure, List(Want) -> F32
	row_w = |measure, ws| List.fold(ws, 0.0, |a, w| a + width_of(measure, w)) + gap * U64.to_f32(U64.max(1, List.len(ws)) - 1)

	# A chip placed with its left edge at x on the row whose top is y.
	place : Scene.Measure, Want, F32, F32 -> Chip
	place = |measure, want, x, y| {
		c = if (want.icon != "") Segmented.icon_chip(x, (List.first(want.labels)) ?? "", want.chosen == 0) else Segmented.small(measure, x, want.labels, want.chosen)
		{ control: moved(c, y - Segmented.top), acts: want.acts, icon: want.icon }
	}

	# The chips in rows from (x, top) inside the width w, in their order, a
	# new row where the next chip would pass the right edge, every row
	# starting at the left edge.
	flow : Scene.Measure, F32, F32, F32, List(Want) -> List(Chip)
	flow = |measure, x, w, top, wants|
		(
			List.fold(
				wants,
				{ at: x, row: 0, out: [] },
				|acc, want| {
					wd = width_of(measure, want)
					wrap = acc.at > x and acc.at + wd > x + w
					at = if (wrap) x else acc.at
					row = if (wrap) acc.row + 1 else acc.row
					{ at: at + wd + gap, row, out: List.append(acc.out, place(measure, want, at, top + U64.to_f32(row) * pitch)) }
				},
			)
		).out

	# the chips in one row ending at the right edge x1
	ending : Scene.Measure, F32, F32, List(Want) -> List(Chip)
	ending = |measure, x1, top, wants| flow(measure, x1 - row_w(measure, wants), 1000000.0, top, wants)

	# the rows `flow` lays chips in inside the width w
	rows_in : Scene.Measure, F32, List(Want) -> U64
	rows_in = |measure, w, wants|
		match List.last(flow(measure, 0.0, w, 0.0, wants)) {
			Ok(c) => (F32.round_to_u64_try(c.control.box.y / pitch) ?? 0) + 1
			Err(_) => 0
		}

	# a control moved down by dy from the chip row
	moved : Segmented.Control, F32 -> Segmented.Control
	moved = |c, dy| {
		down = |b| { ..b, y: b.y + dy }
		{ box: down(c.box), segs: List.map(c.segs, |s| { ..s, box: down(s.box), hit: down(s.hit) }) }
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

	# each icon chip's icon: its file, the box it is drawn in, centred in
	# the chip, and whether the chip is filled
	icons : List(Chip) -> List({ file : Str, box : Labels.Rect, on : Bool })
	icons = |cs|
		List.keep_oks(
			cs,
			|c|
				if c.icon == "" {
					Err(Words)
				} else {
					b = c.control.box
					Ok({ file: c.icon, box: { x: b.x + (b.w - icon_side) / 2.0, y: b.y + (b.h - icon_side) / 2.0, w: icon_side, h: icon_side }, on: List.any(c.control.segs, |s| s.on) })
				},
		)

	icon_side : F32
	icon_side = 14.0

	shapes : List(Chip), F32, F32 -> List(Marks.Shape)
	shapes = |cs, mx, my| List.join(List.map(cs, |c| Segmented.shapes(c.control, mx, my)))

	# every chip's words; an icon chip draws its icon in their place
	texts : List(Chip), Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |cs, measure| List.join(List.map(List.keep_if(cs, |c| c.icon == ""), |c| Segmented.small_texts(c.control, measure)))

	marks : List(Chip) -> List(Labels.Mark)
	marks = |cs| List.join(List.map(cs, |c| Segmented.marks(c.control)))
}

# chips wrap to a new row where the next would pass the width, each row
# from the left edge, a row ending at a right edge ends there, and a click
# lands on the act of the option under it and on none off every chip
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 5.4
	ask = StateLifts.no_demo.ask
	wants = DemoChips.clock({ ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("knees") } })
	wide = DemoChips.flow(measure, 0, 1000, 100, wants)
	narrow = DemoChips.flow(measure, 0, 150, 100, wants)
	right = DemoChips.ending(measure, 320, 100, wants)
	first = |cs| (List.first(cs)).map_ok(|c| c.control.box) ?? { x: -1, y: -1, w: 0, h: 0 }
	last = |cs| (List.last(cs)).map_ok(|c| c.control.box) ?? { x: -1, y: -1, w: 0, h: 0 }
	List.len(wants) == 4 and List.all(wide, |c| c.control.box.y == 100)
		and List.any(narrow, |c| c.control.box.y > 100) and List.all(narrow, |c| c.control.box.x == 0 or c.control.box.x > 0)
		and ((last(right)).x + (last(right)).w - 320.0).abs() < 0.01
		and DemoChips.act_at(wide, (first(wide)).x + 2, 110) == Form(Bool.False)
		and DemoChips.act_at(wide, -50, -50) == NoAct
		and List.map(DemoChips.icons(wide), |i| i.file) == [DemoChips.pause_file]
}
