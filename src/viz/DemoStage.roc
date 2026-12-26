import rr.Color
import DemoCatalog
import DemoChips
import DemoView
import Labels
import LiftPage
import Marks
import Scene
import Segmented
import StateLifts
import Theme
import UpdateDemo

DemoStage :: [].{
	# The lifts page's stage while the open lift's movement shows or opens.
	# On a stage at least wide_least across, the body stands in the middle,
	# the muscles that work at its left as bars, most first, each as long as
	# its share of the work beside the muscle that works most, in the body's
	# muscle colour, and the mistakes to watch for at its right, each a
	# numbered chip with its name wrapped beside it; the clock's chips stand
	# under them all (DemoChips.clock). On a narrower stage, as beside the
	# coach panel, the body takes the top, each mistake's number and name
	# stand whole under it, and the mistakes' numbered chips stand in a row
	# after "watch for" over the clock's. A click on a muscle colours it
	# alone, on a mistake's chip or its name shows it.
	#
	# The picture is drawn over the whole stage but the chips' rows, its
	# ground left clear, and the body is fitted into `fit`, centred between
	# the columns (wide_fit), so a limb or a bar that reaches past it is
	# still drawn.

	Bar : { name : Str, index : U64, row : Labels.Rect, bar : Labels.Rect, on : Bool }

	Line : { text : Str, x : F32, y : F32, color : Color.Rgba, region : Labels.Rect }

	Lay : { picture : Labels.Rect, fit : Labels.Rect, chips : List(DemoChips.Chip), bars : List(Bar), lines : List(Line), backs : List(Labels.Rect), mx : F32, my : F32 }

	# the least room across that sets the columns beside the body
	wide_least : F32
	wide_least = 300

	# a heading's line and the gap under it
	head_pitch : F32
	head_pitch = 16

	# a line of a mistake's name
	name_pitch : F32
	name_pitch = 13

	# a muscle's row
	bar_pitch : F32
	bar_pitch = 14

	# the most muscles the stage lists
	bars_most : U64
	bars_most = 6

	text_size : F32
	text_size = 11

	# the room a muscle's bar has beside the longest name at most
	bar_room : F32
	bar_room = 44

	watch_text : Str
	watch_text = "watch for"

	muscles_text : Str
	muscles_text = "muscles"

	lay : Scene.Measure, Labels.Rect, StateLifts.Demo, StateLifts.Shown, F32, F32 -> Lay
	lay = |measure, room, d, s, mx, my| {
		l = if (room.w >= wide_least) wide(measure, room, d, s, mx, my) else narrow(measure, room, d, s, mx, my)
		{ ..l, backs: backs_of(measure, l) }
	}

	# A backing in the card's colour under every word the stage writes over
	# its picture, the muscles' names, the mistakes' names and the headings,
	# so a bar or a plate that reaches a column never stands straight behind
	# a word; the chips carry the card's ground already.
	backs_of : Scene.Measure, Lay -> List(Labels.Rect)
	backs_of = |measure, l| {
		back = |t, x, y| { x: x - back_pad, y: y - back_pad, w: measure(t, text_size, Data) + 2 * back_pad, h: text_size + 2 * back_pad }
		List.concat(List.map(l.lines, |ln| back(ln.text, ln.x, ln.y)), List.map(l.bars, |b| back(b.name, b.row.x + 4, b.row.y + 1)))
	}

	back_pad : F32
	back_pad = 3

	# the clock's chips on the room's foot, centred, and the height they take
	foot_chips : Scene.Measure, Labels.Rect, List(DemoChips.Want) -> { chips : List(DemoChips.Chip), h : F32 }
	foot_chips = |measure, room, wants| {
		h = DemoChips.height(DemoChips.flow(measure, room.x, room.w, 0, Centre, wants))
		{ chips: DemoChips.flow(measure, room.x, room.w, room.y + room.h - h + DemoChips.gap, Centre, wants), h }
	}

	wide : Scene.Measure, Labels.Rect, StateLifts.Demo, StateLifts.Shown, F32, F32 -> Lay
	wide = |measure, room, d, s, mx, my| {
		clock = foot_chips(measure, room, DemoChips.clock(d))
		above = F32.max(0, room.h - clock.h)
		ms = ranked(s.muscles)
		names_w = List.fold(ms, 0, |a, m| F32.max(a, measure(m.name, text_size, Data)))
		side = if (List.is_empty(ms)) 0 else F32.min(room.w * 0.3, names_w + 6 + bar_room)
		watch_w = F32.max(110, F32.min(190, room.w * 0.36))
		bars = bars_of(measure, ms, { x: room.x, y: room.y + head_pitch, w: side, h: above - head_pitch }, d.ask)
		muscle_head = if (List.is_empty(bars)) [] else [{ text: muscles_text, x: room.x, y: room.y, color: Theme.ink_faint, region: room }]
		right = { x: room.x + room.w - watch_w, y: room.y + head_pitch, w: watch_w, h: above - head_pitch }
		watch = watch_rows(measure, right, s.mistakes, d.ask)
		watch_head = if (List.is_empty(watch.chips)) [] else [{ text: watch_text, x: right.x, y: room.y, color: Theme.ink_faint, region: room }]
		{
			picture: { x: room.x, y: room.y, w: room.w, h: above },
			fit: wide_fit(room, side, watch_w, above),
			chips: List.concat(watch.chips, clock.chips),
			bars,
			lines: List.join([muscle_head, watch_head, watch.lines]),
			backs: [],
			mx,
			my,
		}
	}

	# The box a wide stage fits the body into: centred between the columns,
	# as tall as the room over the chips, and as wide as reaches the nearer
	# edge of the room, so the body is fitted by its height and a bar's ends
	# run under the columns' words, which are drawn over the picture
	# (Strength.draw_layer!).
	wide_fit : Labels.Rect, F32, F32, F32 -> Labels.Rect
	wide_fit = |room, side, watch_w, above| {
		centre = room.x + side + F32.max(0, room.w - side - watch_w) / 2
		half = F32.max(0, F32.min(centre - room.x, room.x + room.w - centre))
		{ x: centre - half, y: room.y, w: 2 * half, h: above }
	}

	# On a narrow stage the mistakes' numbered chips stand in a row over the
	# clock's, after the words "watch for". Over that row each mistake's
	# number and name stand whole, wrapped to the width, while the body
	# keeps body_least of the room; where it would not, a line under the
	# numbers names the mistake under the pointer, or else the one shown,
	# and that line keeps its room while it is empty, so a hover moves
	# nothing.
	narrow : Scene.Measure, Labels.Rect, StateLifts.Demo, StateLifts.Shown, F32, F32 -> Lay
	narrow = |measure, room, d, s, mx, my| {
		numbered = List.map_with_index(DemoChips.mistakes(s, d.ask), |w, i| { ..w, labels: [U64.to_str(i + 1)] })
		mistakes = List.take_first(s.mistakes, 3)
		clock0 = foot_chips(measure, room, DemoChips.clock(d))
		shown = shown_id(d.ask)
		said = |m, i| List.map(LiftPage.wrap(measure, "${U64.to_str(i + 1)} ${m.label}", text_size, Data, room.w), |t| { text: t, color: if (m.id == shown) Theme.ink else Theme.ink_muted })
		each = List.join(List.map_with_index(mistakes, said))
		label_w = if (List.is_empty(numbered)) 0 else measure(watch_text, text_size, Data) + 6
		num_h = DemoChips.height(DemoChips.flow(measure, room.x + label_w, room.w - label_w, 0, Left, numbered))
		apart = room.h - clock0.h - num_h - U64.to_f32(List.len(each)) * name_pitch >= body_least * room.h
		one_h = if (apart or List.is_empty(numbered)) 0 else name_pitch
		nums_y = room.y + room.h - clock0.h - one_h - num_h + DemoChips.gap
		nums = DemoChips.flow(measure, room.x + label_w, room.w - label_w, nums_y, Left, numbered)
		hovered = (List.find_first_index(nums, |c| Marks.inside(mx, my, c.control.box))) ?? List.len(nums)
		one = List.join(List.map_with_index(mistakes, |m, i| if (i == hovered or (hovered == List.len(nums) and m.id == shown)) [LiftPage.cut(measure, "${U64.to_str(i + 1)} ${m.label}", text_size, Data, room.w)] else []))
		one_lines = if (one_h == 0) [] else List.map(List.take_first(one, 1), |t| { text: t, x: room.x, y: nums_y + num_h - DemoChips.gap + 1, color: Theme.ink, region: room })
		label = if (List.is_empty(numbered)) [] else [{ text: watch_text, x: room.x, y: nums_y + 5, color: Theme.ink_faint, region: room }]
		names = if (apart) each else []
		top = nums_y - DemoChips.gap - U64.to_f32(List.len(names)) * name_pitch
		lines = List.map_with_index(names, |n, i| { text: n.text, x: room.x, y: top + U64.to_f32(i) * name_pitch, color: n.color, region: room })
		picture = { x: room.x, y: room.y, w: room.w, h: F32.max(0, top - room.y - 4) }
		{ picture, fit: picture, chips: List.concat(nums, clock0.chips), bars: [], lines: List.join([lines, label, one_lines]), backs: [], mx, my }
	}

	# the share of a narrow stage's room the body keeps before the
	# mistakes' names give way to the one line under their numbers
	body_least : F32
	body_least = 0.55

	shown_id : StateLifts.Ask -> Str
	shown_id = |ask|
		match ask.mistake {
			Wrong(m) | Right(m) => m
			None => ""
		}

	# Each mistake a row down the column from its top: its number as a
	# chip, filled while it is the one shown, and its name wrapped beside
	# it, in the ink while shown; the whole row is the chip's hit, and a
	# row that would pass the column's foot is left out.
	watch_rows : Scene.Measure, Labels.Rect, List(DemoCatalog.Mistake), StateLifts.Ask -> { chips : List(DemoChips.Chip), lines : List(Line) }
	watch_rows = |measure, col, mistakes, ask| {
		shown = shown_id(ask)
		chip_w = Segmented.snug_span(measure, ["1"])
		text_x = col.x + chip_w + 6
		text_w = F32.max(20, col.x + col.w - text_x)
		foot = col.y + col.h
		r = List.fold(
			List.map_with_index(List.take_first(mistakes, 3), |m, i| { m, i }),
			{ y: col.y, chips: [], lines: [] },
			|acc, e| {
				words = LiftPage.wrap(measure, e.m.label, text_size, Data, text_w)
				h = F32.max(Segmented.height, U64.to_f32(List.len(words)) * name_pitch + 6) + DemoChips.gap
				if acc.y + h - DemoChips.gap > foot {
					acc
				} else {
					on = e.m.id == shown
					c = DemoChips.moved(Segmented.snug_button(measure, col.x, U64.to_str(e.i + 1), on), acc.y - Segmented.top)
					row = { x: col.x, y: acc.y, w: col.w, h: h - DemoChips.gap }
					control = { box: c.box, segs: List.map(c.segs, |sg| { ..sg, hit: row }) }
					ls = List.map_with_index(words, |t, k| { text: t, x: text_x, y: acc.y + 4 + U64.to_f32(k) * name_pitch, color: if (on) Theme.ink else Theme.ink_muted, region: row })
					{ y: acc.y + h, chips: List.append(acc.chips, { control, acts: [ShowMistake(e.m.id)] }), lines: List.concat(acc.lines, ls) }
				}
			},
		)
		{ chips: r.chips, lines: r.lines }
	}

	# the muscles most first, each with its place in the exercise's list,
	# bars_most at most
	ranked : List(DemoCatalog.Muscle) -> List({ name : Str, share : F32, index : U64 })
	ranked = |ms| {
		indexed = List.map_with_index(ms, |m, i| { name: m.name, share: m.share, index: i })
		List.take_first(List.sort_with(indexed, |a, b| if (a.share > b.share) Before else if (a.share < b.share) After else Same), bars_most)
	}

	# Each muscle's row down the column from its top, as many as end above
	# its foot: its name, cut to leave a bar room, then its bar from beside
	# the longest name as far as its share of the most-worked muscle's
	# reaches toward the column's right edge. A muscle is lit while every
	# muscle shows or while it is the one shown alone, and none while a
	# mistake is shown in place of the muscles.
	bars_of : Scene.Measure, List({ name : Str, share : F32, index : U64 }), Labels.Rect, StateLifts.Ask -> List(Bar)
	bars_of = |measure, ms, col, ask| {
		name_w = F32.min(col.w - 24, List.fold(ms, 0, |a, m| F32.max(a, measure(m.name, text_size, Data))) + 6)
		most = List.fold(ms, 0, |a, m| F32.max(a, m.share))
		reach = F32.max(0, col.w - name_w - 6)
		foot = col.y + col.h
		all = List.map_with_index(
			ms,
			|m, i| {
				y = col.y + U64.to_f32(i) * bar_pitch
				share = if (most > 0) m.share / most else 0
				on = shown_id(ask) == "" and match ask.muscle {
					All => Bool.True
					One(k) => k == m.index
					NoMuscle => Bool.False
				}
				{ name: LiftPage.cut(measure, m.name, text_size, Data, name_w - 4), index: m.index, row: { x: col.x - 4, y: y - 1, w: col.w + 4, h: bar_pitch }, bar: { x: col.x + name_w, y: y + 3, w: F32.max(2, reach * share), h: 6 }, on }
			},
		)
		List.keep_if(all, |b| b.row.y + b.row.h <= foot + 1)
	}

	# a muscle's bar in the body's muscle colour while lit, faint while not
	bar_c : Bool -> Color.Rgba
	bar_c = |on| if (on) Theme.muscle_c else Color.with_alpha(Theme.ink_faint, Theme.a_stub)

	texts : Scene.Measure, Lay, Labels.Rect -> List(Labels.Label(Scene.Item))
	texts = |measure, l, region| {
		at = |t, x, y, c| Scene.fixed(measure, Scene.data(t, text_size, c), { x, y, align: Left }, region)
		lines = List.map(l.lines, |ln| Scene.fixed(measure, Scene.data(ln.text, text_size, ln.color), { x: ln.x, y: ln.y, align: Left }, ln.region))
		names = List.map(l.bars, |b| at(b.name, b.row.x + 4, b.row.y + 1, if (b.on) Theme.ink_muted else Theme.ink_faint))
		List.join([lines, names, DemoChips.texts(l.chips, measure)])
	}

	shapes : Lay -> List(Marks.Shape)
	shapes = |l| {
		hot = List.join(List.map(l.bars, |b| if (Marks.inside(l.mx, l.my, b.row)) Segmented.lit(b.row, Hot) else []))
		bars = List.join(List.map(l.bars, |b| Marks.round(b.bar, Theme.bar_r, bar_c(b.on))))
		backs = List.join(List.map(l.backs, |b| Marks.round(b, Theme.toggle_r, Theme.card)))
		List.join([backs, hot, bars, DemoChips.shapes(l.chips, l.mx, l.my)])
	}

	# the boxes no other text may cover: each chip and each bar
	marks : Lay -> List(Labels.Mark)
	marks = |l| List.concat(DemoChips.marks(l.chips), List.map(l.bars, |b| { key: "the ${b.name} bar", box: b.bar }))

	# the act a click at (x, y) asks: a chip's, or one muscle alone on a
	# muscle's row
	act_at : Lay, F32, F32 -> UpdateDemo.Act
	act_at = |l, x, y|
		match DemoChips.act_at(l.chips, x, y) {
			NoAct =>
				match List.find_first(l.bars, |b| Marks.inside(x, y, b.row)) {
					Ok(b) => Muscle(b.index)
					Err(_) => NoAct
				}
			a => a
		}
}

# On a wide stage the muscles stand at the left most first, the mistakes
# at the right, the clock under them and the body fitted between; on a
# narrow one the mistakes' numbers join the clock's row and the body keeps
# the whole width; every chip stands inside the room
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.6
	s = { lift: "Goblet Squat", clip: "dumbbell-goblet-squat-female.bin", name: "Dumbbell Goblet Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "heels", label: "Heels come off the floor", region: "feet" }], muscles: [{ name: "Glutes", share: 0.85 }, { name: "Quads", share: 1.0 }] }
	d = StateLifts.no_demo
	inside = |l, r| List.all(l.chips, |c| c.control.box.x >= r.x and c.control.box.x + c.control.box.w <= r.x + r.w + 0.01 and c.control.box.y >= r.y and c.control.box.y + c.control.box.h <= r.y + r.h + 0.01)
	wr = { x: 0, y: 0, w: 400, h: 400 }
	nr = { x: 0, y: 0, w: 220, h: 300 }
	w = DemoStage.lay(measure, wr, d, s, 0, 0)
	n = DemoStage.lay(measure, nr, d, s, 0, 0)
	List.map(w.bars, |b| b.name) == ["Quads", "Glutes"] and w.fit.x >= 0 and w.fit.x + w.fit.w <= 400 and inside(w, wr)
		and List.len(w.chips) == 5 and n.bars == [] and n.fit.w == 220 and inside(n, nr) and List.len(n.chips) == 5
		and DemoStage.act_at(w, 2, 17) == Muscle(1)
}

# A barbell two metres and a fifth wide over a body a metre and nine tall
# fills the stage's height as the goblet squat's narrow movement does, on
# the default window's stage: the body is fitted by its height and the
# bar's ends run under the columns
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.6
	s = { lift: "Back Squat", clip: "barbell-squat-female.bin", name: "Barbell Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }], muscles: [{ name: "Quads", share: 1.0 }, { name: "Glutes", share: 0.85 }] }
	room = { x: 0, y: 0, w: 320, h: 276 }
	l = DemoStage.lay(measure, room, StateLifts.no_demo, s, 0, 0)
	share = |framed| framed.height / DemoView.metres_per_point(framed, l.fit, 1) / l.fit.h
	share({ width: 2.2, height: 1.9 }) >= 0.85 and share({ width: 0.7, height: 1.9 }) >= 0.85
		and l.fit.x + l.fit.w / 2 > l.picture.x + 80 and l.fit.x + l.fit.w / 2 < l.picture.x + l.picture.w - 100
}
