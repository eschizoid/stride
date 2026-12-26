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
	# The picture has its own rectangle, the stage's whole width from its
	# top down to the chips, and no word, number or chip stands inside it.
	# Under it, the mistakes to watch for, after the words "watch for", each
	# a chip holding its number and its words, wrapping to further rows, or
	# on a narrow stage one row of numbers and a line naming the one under
	# the pointer or shown; then the clock's chips, centred
	# (DemoChips.clock). A mistake's chip shows it; the muscles stand in the
	# lift's card (LiftDemoCard).
	#
	# The camera fits into the picture the box the movement sweeps on
	# either body, and the machine it stands in, height first
	# (DemoDraw.draw_in!), so the body keeps its size whatever the lift
	# holds.

	Bar : { name : Str, index : U64, row : Labels.Rect, bar : Labels.Rect, on : Bool }

	Line : { text : Str, x : F32, y : F32, color : Color.Rgba, region : Labels.Rect }

	Lay : { picture : Labels.Rect, fit : Labels.Rect, chips : List(DemoChips.Chip), lines : List(Line), mx : F32, my : F32 }

	# a muscle's row in the lift's card
	bar_pitch : F32
	bar_pitch = 12

	# the most muscles the card lists
	bars_most : U64
	bars_most = 6

	text_size : F32
	text_size = 11

	# the longest a muscle's bar is drawn, its share of the work beside the
	# muscle that works most
	bar_most : F32
	bar_most = 64

	# the gap between the picture and the chips under it
	picture_gap : F32
	picture_gap = 8

	watch_text : Str
	watch_text = "watch for"

	# A stage narrower than this, as beside the coach panel, keeps the
	# mistakes to one row of numbers with a line naming one of them
	wide_least : F32
	wide_least = 300

	# a line of a mistake's name under the numbers on a narrow stage
	name_pitch : F32
	name_pitch = 14

	lay : Scene.Measure, Labels.Rect, StateLifts.Demo, StateLifts.Shown, F32, F32 -> Lay
	lay = |measure, room, d, s, mx, my| {
		narrow = room.w < wide_least
		clock = foot_chips(measure, room, DemoChips.clock(d))
		watch = watch_chips(measure, room, s, d.ask, narrow)
		# on a narrow stage a line under the numbers names the mistake under
		# the pointer, or else the one shown; it keeps its room while empty,
		# so a hover moves nothing
		name_h = if (narrow and !(List.is_empty(watch.wants))) name_pitch else 0
		watch_top = room.y + room.h - clock.h - name_h - watch.h + DemoChips.gap
		placed = DemoChips.flow(measure, room.x, room.w, watch_top, Ordered, watch.wants)
		# the first chip holds the place of the words "watch for"
		label = match List.first(placed) {
			Ok(c) if !(List.is_empty(watch.wants)) => [{ text: watch_text, x: c.control.box.x, y: c.control.box.y + 5, color: Theme.ink_faint, region: room }]
			_ => []
		}
		numbers = List.drop_first(placed, 1)
		hovered = (List.find_first_index(numbers, |c| Marks.inside(mx, my, c.control.box))) ?? List.len(numbers)
		shown = shown_id(d.ask)
		named = List.join(List.map_with_index(List.take_first(s.mistakes, 3), |m, i| if (i == hovered or (hovered == List.len(numbers) and m.id == shown)) [LiftPage.cut(measure, "${U64.to_str(i + 1)} ${m.label}", text_size, Data, room.w)] else []))
		name_line = if (name_h == 0) [] else List.map(List.take_first(named, 1), |t| { text: t, x: room.x, y: watch_top + watch.h - DemoChips.gap + 1, color: Theme.ink, region: room })
		chips = List.concat(numbers, clock.chips)
		bottom = if (List.is_empty(watch.wants)) room.y + room.h - clock.h else watch_top - DemoChips.gap
		picture = { x: room.x, y: room.y, w: room.w, h: F32.max(0, bottom - picture_gap - room.y) }
		{ picture, fit: picture, chips, lines: List.concat(label, name_line), mx, my }
	}

	# The mistakes' chips before they are placed: first one in the place of
	# the words "watch for", then each mistake by its number and its words,
	# or by its number alone where its words would not fit the stage's
	# width or the stage is narrow; and the height their rows take.
	watch_chips : Scene.Measure, Labels.Rect, StateLifts.Shown, StateLifts.Ask, Bool -> { wants : List(DemoChips.Want), h : F32 }
	watch_chips = |measure, room, s, ask, narrow| {
		chips = List.map_with_index(
			DemoChips.mistakes(s, ask),
			|w, i| {
				words = "${U64.to_str(i + 1)} ${List.first(w.labels) ?? ""}"
				fits = !narrow and DemoChips.width_of(measure, { ..w, labels: [words] }) <= room.w
				{ ..w, labels: [if (fits) words else U64.to_str(i + 1)] }
			},
		)
		if List.is_empty(chips) {
			{ wants: [], h: 0 }
		} else {
			wants = List.prepend(chips, { labels: [watch_text], chosen: 1, acts: [NoAct] })
			{ wants, h: DemoChips.height(DemoChips.flow(measure, room.x, room.w, 0, Ordered, wants)) }
		}
	}

	# the clock's chips on the room's foot, centred, and the height they take
	foot_chips : Scene.Measure, Labels.Rect, List(DemoChips.Want) -> { chips : List(DemoChips.Chip), h : F32 }
	foot_chips = |measure, room, wants| {
		h = DemoChips.height(DemoChips.flow(measure, room.x, room.w, 0, Centre, wants))
		{ chips: DemoChips.flow(measure, room.x, room.w, room.y + room.h - h + DemoChips.gap, Centre, wants), h }
	}

	shown_id : StateLifts.Ask -> Str
	shown_id = |ask|
		match ask.mistake {
			Wrong(m) | Right(m) => m
			None => ""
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
	# reaches of bar_most, or of the column's room where that is less. A
	# muscle is lit while every muscle shows or while it is the one shown
	# alone, and none while a mistake is shown in place of the muscles.
	bars_of : Scene.Measure, List({ name : Str, share : F32, index : U64 }), Labels.Rect, StateLifts.Ask -> List(Bar)
	bars_of = |measure, ms, col, ask| {
		name_w = F32.min(col.w - 24, List.fold(ms, 0, |a, m| F32.max(a, measure(m.name, text_size, Data))) + 6)
		most = List.fold(ms, 0, |a, m| F32.max(a, m.share))
		reach = F32.max(0, F32.min(bar_most, col.w - name_w - 6))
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
	texts = |measure, l, _region| {
		lines = List.map(l.lines, |ln| Scene.fixed(measure, Scene.data(ln.text, text_size, ln.color), { x: ln.x, y: ln.y, align: Left }, ln.region))
		List.concat(lines, DemoChips.texts(l.chips, measure))
	}

	shapes : Lay -> List(Marks.Shape)
	shapes = |l| DemoChips.shapes(l.chips, l.mx, l.my)

	# the boxes no other text may cover: each chip
	marks : Lay -> List(Labels.Mark)
	marks = |l| DemoChips.marks(l.chips)

	# the act a click at (x, y) asks: a chip's
	act_at : Lay, F32, F32 -> UpdateDemo.Act
	act_at = |l, x, y| DemoChips.act_at(l.chips, x, y)
}

# On the default window's stage and on a narrow one beside the coach
# panel, the picture holds no word, number or chip, every chip stands in
# the room, and the picture keeps more than half the room's height. A
# barbell two metres and a fifth wide over a body a metre and nine tall
# fills the wide picture's height as a narrow movement does, since the
# body is fitted height first; a picture narrower than the bar's
# proportions fits the bar to its width, so the bar never leaves it
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.2
	s = { lift: "Back Squat", clip: "barbell-squat-female.bin", name: "Barbell Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "chest", label: "Chest falls forward", region: "chest" }, { id: "depth", label: "Squat is too shallow", region: "hips" }], muscles: [{ name: "Quads", share: 1.0 }] }
	meets = |a, b| a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	inside = |b, r| b.x >= r.x - 0.01 and b.x + b.w <= r.x + r.w + 0.01 and b.y >= r.y - 0.01 and b.y + b.h <= r.y + r.h + 0.01
	bar = { width: 2.2, height: 1.9 }
	holds = |room, least| {
		l = DemoStage.lay(measure, room, StateLifts.no_demo, s, 0, 0)
		per_point = DemoView.metres_per_point(bar, l.fit, 1)
		words = List.map(l.lines, |ln| { x: ln.x, y: ln.y, w: measure(ln.text, 11, Data), h: 11 })
		List.all(l.chips, |c| !(meets(c.control.box, l.picture)) and inside(c.control.box, room))
			and List.all(words, |w| !(meets(w, l.picture)))
			and l.picture.h > 0.5 * room.h
			and bar.height / per_point / l.fit.h >= least
			and bar.width / per_point <= l.picture.w
			and List.len(l.chips) == 6
	}
	holds({ x: 0, y: 0, w: 320, h: 330 }, 0.85) and holds({ x: 0, y: 0, w: 206, h: 300 }, 0)
}

# a mistake whose words would not fit a wide stage's width keeps its
# number
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.2
	s = { lift: "Bench Press", clip: "", name: "", mistakes: [{ id: "hips", label: "Hips come off the bench, and the back arches", region: "hips" }], muscles: [] }
	l = DemoStage.lay(measure, { x: 0, y: 0, w: 320, h: 300 }, StateLifts.no_demo, s, 0, 0)
	List.any(l.chips, |c| List.any(c.control.segs, |sg| sg.label == "1"))
}

# a narrow stage holds its mistakes as numbers, with a line under them
# naming the one shown
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.2
	s = { lift: "Goblet Squat", clip: "", name: "", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "heels", label: "Heels come off the floor", region: "feet" }], muscles: [] }
	ask = StateLifts.no_demo.ask
	l = DemoStage.lay(measure, { x: 0, y: 0, w: 206, h: 300 }, { ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("heels") } }, s, -1, -1)
	numbers = List.keep_if(l.chips, |c| List.any(c.control.segs, |sg| sg.label == "1" or sg.label == "2"))
	List.len(numbers) == 2 and List.any(l.lines, |ln| ln.text == "2 Heels come off the floor")
}
