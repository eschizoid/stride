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

import Wrap

DemoStage :: [].{
	# The lifts page's stage while the open lift's movement shows or opens.
	# The picture has its own rectangle, the stage card's width inside its
	# rounded corners (picture_in) from its top edge down to the band at the
	# card's foot, and no word, number or chip stands inside it. The body is
	# drawn into a picture of its own on a clear ground, and the camera fits
	# the box the movement sweeps with a twelfth to spare (DemoView), so the
	# body never meets the edge.
	#
	# The band, on a stage whose room is at least wide_least wide: a row
	# holding the words "watch for" at the left and the clock's chips at the
	# right (DemoChips.clock), then two rows of the mistakes' chips, each its
	# number and its words, flowing from the left edge, both rows kept
	# whatever the lift so the body never jumps. On a narrower stage, as
	# beside the coach panel: "watch for" with a chip of each mistake's
	# number, a line naming the mistake shown or under the pointer (the
	# first when neither), and the clock's chips from the left edge under
	# it, wrapping in the room, their rows kept for the wrong and right
	# switch. The muscles stand in the numbers card.

	Bar : { name : Str, index : U64, row : Labels.Rect, bar : Labels.Rect, on : Bool }

	Line : { text : Str, x : F32, y : F32, color : Color.Rgba, region : Labels.Rect }

	Lay : { picture : Labels.Rect, fit : Labels.Rect, chips : List(DemoChips.Chip), lines : List(Line), mx : F32, my : F32 }

	# the gaps the page keeps: inside a block, and between blocks
	gap_in : F32
	gap_in = 4

	gap_between : F32
	gap_between = 8

	# the most muscles the numbers card lists
	bars_most : U64
	bars_most = 10

	text_size : F32
	text_size = 11

	# a line of a mistake's name on a narrow stage
	name_pitch : F32
	name_pitch = 15

	watch_text : Str
	watch_text = "watch for"

	# the room's least width for the wide band: the widest row of words and
	# clock chips with a mistake shown fits it, and every exercise in the
	# catalogue keeps its mistakes to two rows in it (GateLifts)
	wide_least : F32
	wide_least = 320

	row_h : F32
	row_h = Segmented.height

	# the wide band's height: the row of words and clock chips and the two
	# rows of mistakes, gap_in apart
	wide_h : F32
	wide_h = 3.0 * row_h + 2.0 * gap_in

	wide : F32 -> Bool
	wide = |w| w >= wide_least

	# the mistakes' chips, by number and words, or by number alone
	worded : StateLifts.Shown, StateLifts.Ask -> List(DemoChips.Want)
	worded = |s, ask| List.map_with_index(DemoChips.mistakes(s, ask), |w, i| { ..w, labels: ["${U64.to_str(i + 1)} ${(List.first(w.labels)) ?? ""}"] })

	numbered : StateLifts.Shown, StateLifts.Ask -> List(DemoChips.Want)
	numbered = |s, ask| List.map_with_index(DemoChips.mistakes(s, ask), |w, i| { ..w, labels: [U64.to_str(i + 1)] })

	# a mistake's line on a narrow stage, by its number and words, wrapped to
	# the room
	named : Scene.Measure, StateLifts.Shown, U64, F32 -> List(Str)
	named = |measure, s, i, w|
		match List.get(s.mistakes, i) {
			Ok(m) => Wrap.to_room(measure, "${U64.to_str(i + 1)} ${m.label}", text_size, Data, w)
			Err(_) => []
		}

	# the lines the narrow band keeps for the naming line: the most any of
	# the first three mistakes takes, so a hover moves nothing
	name_lines : Scene.Measure, StateLifts.Shown, F32 -> U64
	name_lines = |measure, s, w| List.fold(List.map_with_index(List.take_first(s.mistakes, 3), |_m, i| i), 0, |a, i| U64.max(a, List.len(named(measure, s, i, w))))

	# The narrow band's height in a room w wide: the row of numbers, the
	# naming line, then the clock's rows, as many as the clock takes with a
	# mistake shown, its wrong and right switch among them, so showing one
	# moves no row and the body does not jump. A lift with no mistakes
	# keeps only the rows its clock takes.
	narrow_h : Scene.Measure, F32, StateLifts.Shown, StateLifts.Demo -> F32
	narrow_h = |measure, w, s, d| {
		clock = rows_h(clock_rows(measure, w, s, d))
		if (List.is_empty(s.mistakes)) clock else row_h + gap_in + U64.to_f32(name_lines(measure, s, w)) * name_pitch + gap_between + clock
	}

	# the height of k rows of chips
	rows_h : U64 -> F32
	rows_h = |k| U64.to_f32(k) * row_h + U64.to_f32(U64.max(1, k) - 1) * gap_in

	# the rows the clock's chips take in w, with a mistake shown when the
	# lift has one to show
	clock_rows : Scene.Measure, F32, StateLifts.Shown, StateLifts.Demo -> U64
	clock_rows = |measure, w, s, d| {
		ask = d.ask
		shown = match ask.mistake {
			None if !(List.is_empty(s.mistakes)) => { ..d, ask: { ..ask, mistake: Wrong("") } }
			_ => d
		}
		DemoChips.rows_in(measure, w, DemoChips.clock(shown))
	}

	# the band's height for a stage whose room is w wide
	band_h : Scene.Measure, F32, StateLifts.Shown -> F32
	band_h = |measure, w, s| if (wide(w)) wide_h else narrow_h(measure, w, s, StateLifts.no_demo)

	# The stage laid out in its card `box`: the picture from the card's top
	# edge, its width inside its rounded corners, down to the band, and the
	# band in the room's foot.
	lay : Scene.Measure, Labels.Rect, StateLifts.Demo, StateLifts.Shown, F32, F32 -> Lay
	lay = |measure, box, d, s, mx, my| {
		room = Marks.room(box)
		if wide(room.w) {
			top = room.y + room.h - wide_h
			clock = DemoChips.ending(measure, room.x + room.w, top, DemoChips.clock(d))
			watch = DemoChips.flow(measure, room.x, room.w, top + row_h + gap_in, worded(s, d.ask))
			label = if (List.is_empty(s.mistakes)) [] else [{ text: watch_text, x: room.x, y: top + (row_h - text_size) / 2.0, color: Theme.ink_faint, region: box }]
			picture = picture_in(box, top)
			{ picture, fit: picture, chips: List.concat(clock, watch), lines: label, mx, my }
		} else {
			top = room.y + room.h - narrow_h(measure, room.w, s, d)
			ww = measure(watch_text, text_size, Data) + gap_between
			nums = if (List.is_empty(s.mistakes)) [] else DemoChips.flow(measure, room.x + ww, room.w - ww, top, numbered(s, d.ask))
			label = if (List.is_empty(s.mistakes)) [] else [{ text: watch_text, x: room.x, y: top + (row_h - text_size) / 2.0, color: Theme.ink_faint, region: box }]
			hovered = List.find_first_index(nums, |c| Marks.inside(mx, my, c.control.box))
			shown = shown_id(d.ask)
			which = match hovered {
				Ok(i) => i
				Err(_) => (List.find_first_index(List.take_first(s.mistakes, 3), |m| m.id == shown)) ?? 0
			}
			name_top = top + row_h + gap_in
			names = if (List.is_empty(s.mistakes)) [] else List.map_with_index(named(measure, s, which, room.w), |t, i| { text: t, x: room.x, y: name_top + U64.to_f32(i) * name_pitch, color: Theme.ink_muted, region: box })
			# the clock stands on the room's foot, whatever rows it takes now
			clock = DemoChips.flow(measure, room.x, room.w, room.y + room.h - rows_h(DemoChips.rows_in(measure, room.w, DemoChips.clock(d))), DemoChips.clock(d))
			picture = picture_in(box, top)
			{ picture, fit: picture, chips: List.concat(nums, clock), lines: List.concat(label, names), mx, my }
		}
	}

	# The picture's rectangle in the card `box`, down to the band's top: the
	# card's width less its corner radius on each side, so however far the
	# body is zoomed it never reaches past the card's rounded corners.
	picture_in : Labels.Rect, F32 -> Labels.Rect
	picture_in = |box, top| { x: box.x + Theme.card_r, y: box.y, w: F32.max(0, box.w - 2 * Theme.card_r), h: F32.max(0, top - box.y) }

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

	# A muscle is lit while every muscle shows or while it is the one shown
	# alone, and none while a mistake is shown in place of the muscles.
	lit : StateLifts.Ask, U64 -> Bool
	lit = |ask, index|
		shown_id(ask) == "" and match ask.muscle {
			All => Bool.True
			One(k) => k == index
			NoMuscle => Bool.False
		}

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
# panel: the picture spans the card's width inside its corners from its
# top edge, holds no
# word, number or chip, every chip stands in the room, the picture keeps
# more than half the card's height, and a barbell two metres and a fifth
# wide over a body a metre and nine tall fits the picture, its width never
# leaving it
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 5.41
	s = { lift: "Back Squat", exercise: "", clip: "barbell-squat-female.bin", name: "Barbell Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "chest", label: "Chest falls forward", region: "chest" }, { id: "depth", label: "Squat is too shallow", region: "hips" }], muscles: [{ name: "Quads", share: 1.0 }] }
	ask = StateLifts.no_demo.ask
	meets = |a, b| a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	inside = |b, r| b.x >= r.x - 0.01 and b.x + b.w <= r.x + r.w + 0.01 and b.y >= r.y - 0.01 and b.y + b.h <= r.y + r.h + 0.01
	bar = { width: 2.2, height: 1.9 }
	holds = |box, d| {
		l = DemoStage.lay(measure, box, d, s, 0, 0)
		per_point = DemoView.metres_per_point(bar, l.fit, 1)
		words = List.map(l.lines, |ln| { x: ln.x, y: ln.y, w: measure(ln.text, 11, Data), h: 11 })
		l.picture.x == box.x + Theme.card_r and l.picture.w == box.w - 2 * Theme.card_r and l.picture.y == box.y
			and List.all(l.chips, |c| !(meets(c.control.box, l.picture)) and inside(c.control.box, Marks.room(box)))
			and List.all(words, |w| !(meets(w, l.picture)))
			and l.picture.h > 0.5 * box.h
			and bar.width / per_point <= l.picture.w
	}
	shown = { ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("knees") } }
	holds({ x: 292, y: 100, w: 352, h: 320 }, StateLifts.no_demo) and holds({ x: 292, y: 100, w: 352, h: 320 }, shown)
		and holds({ x: 176, y: 92, w: 216, h: 298 }, StateLifts.no_demo)
		and (DemoStage.lay(measure, { x: 292, y: 100, w: 352, h: 320 }, StateLifts.no_demo, s, 0, 0)).picture.h == 230
}

# a narrow stage holds its mistakes as numbers, with a line under them
# naming the one shown, and the first when none is
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 5.41
	s = { lift: "Goblet Squat", exercise: "", clip: "", name: "", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "heels", label: "Heels come off the floor", region: "feet" }], muscles: [] }
	ask = StateLifts.no_demo.ask
	box = { x: 0, y: 0, w: 216, h: 300 }
	l = DemoStage.lay(measure, box, { ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("heels") } }, s, -1, -1)
	none = DemoStage.lay(measure, box, StateLifts.no_demo, s, -1, -1)
	numbers = List.keep_if(l.chips, |c| List.any(c.control.segs, |sg| sg.label == "1" or sg.label == "2"))
	List.len(numbers) == 2 and List.any(l.lines, |ln| ln.text == "2 Heels come off the floor") and List.any(none.lines, |ln| ln.text == "1 Knees cave in")
}

# on a narrow stage, showing a mistake adds the wrong and right switch to
# the clock's chips and moves neither the band nor the picture
expect {
	measure = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 5.41
	s = { lift: "Goblet Squat", exercise: "", clip: "", name: "", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "heels", label: "Heels come off the floor", region: "feet" }], muscles: [] }
	ask = StateLifts.no_demo.ask
	box = { x: 176, y: 92, w: 216, h: 298 }
	none = DemoStage.lay(measure, box, StateLifts.no_demo, s, -1, -1)
	shown = DemoStage.lay(measure, box, { ..StateLifts.no_demo, ask: { ..ask, mistake: Wrong("knees") } }, s, -1, -1)
	none.picture == shown.picture and List.all(shown.chips, |c| c.control.box.y + c.control.box.h <= box.y + box.h - 16.0 + 0.01)
}
