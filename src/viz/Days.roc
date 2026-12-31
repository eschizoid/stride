import rr.Color
import rr.Draw
import Labels
import Marks
import Scene
import Segmented
import Theme
import Ui

Days :: [].{
	# The day-by-day tab. The data table (view 3), the plan (view 4) and the
	# heatmap (view 5) all answer "what happened on which day", so they share
	# one nav pill and switch by chips in the header: week (the plan, the
	# default), log (the table) and year (the heatmap). The three view ids
	# stay distinct, so a bus directive for any of them lands on this tab in
	# the matching mode and a capture is named for its mode.
	modes : List({ v : U8, label : Str })
	modes = [{ v: 4, label: "week" }, { v: 3, label: "log" }, { v: 5, label: "year" }]

	is_day : U8 -> Bool
	is_day = |v| v == 3 or v == 4 or v == 5

	# the pill a view lights: every mode of the day tab lights the plan pill
	group : U8 -> U8
	group = |v| if (is_day(v)) 4 else v

	# TAB walks the nav left to right, from today outward: form, the day
	# tab, the weeks tab, trace, the map, power, lifts, career, health,
	# settings, and back to form. Any day mode steps on to the weeks tab, either weeks mode
	# (zones 6, load 7) to trace, and any map mode (10 to 12) to power.
	next_view : U8 -> U8
	next_view = |v|
		if (v == 0) 4
		else if (is_day(v)) 6
		else if (v == 6 or v == 7) 2
		else if (v == 2) 10
		else if (v >= 10 and v <= 12) 1
		else if (v == 1) 9
		else if (v == 9) 8
		else if (v == 8) 14
		else if (v == 14) 15
		else 0

	# a click on the day tab's pill keeps the mode on screen; from any other
	# view it opens the week mode
	from_pill : U8, U8 -> U8
	from_pill = |pill, current| if (pill == 4 and is_day(current)) current else pill

	# The mode switch ends on the content's right edge in every mode, so a
	# click never moves it under the pointer; a mode's status stands left of
	# it (the plan's pips), the mode on screen chosen (Segmented).
	control : U8, F32 -> Segmented.Control
	control = |view, win_w| {
		labels = List.map(modes, |m| m.label)
		Segmented.ending(Theme.right_edge(win_w), labels, (List.find_first_index(modes, |m| m.v == view)) ?? List.len(modes))
	}

	# the view a click at (x, y) picks, or -1 when it misses every mode
	mode_at : F32, F32, F32 -> I64
	mode_at = |win_w, x, y|
		match Segmented.hit(control(4, win_w), x, y) {
			Ok(i) => (List.get(modes, i)).map_ok(|m| U8.to_i64(m.v)) ?? -1
			Err(_) => -1
		}

	# the switch's width
	switch_w : F32
	switch_w = Segmented.span(List.map(modes, |m| m.label))

	# where the switch starts, the end of the room left of it
	switch_x : F32 -> F32
	switch_x = |win_w| Theme.right_edge(win_w) - switch_w

	# the control's shapes; its labels are fixed text in each mode's scene
	draw_chips! : Ui.Model, Draw.Frame => {}
	draw_chips! = |model, frame| Marks.draw!(frame, Segmented.shapes(control(model.view, model.win.w), model.mouse_x, model.mouse_y))

	# each mode's label inside its segment, the one on screen lit
	chip_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	chip_texts = |model, measure| Segmented.texts(control(model.view, model.win.w), measure, [])

	chip_marks : F32 -> List(Labels.Mark)
	chip_marks = |win_w| Segmented.marks(control(4, win_w))
}

expect Days.group(3) == 4 and Days.group(4) == 4 and Days.group(5) == 4 and Days.group(9) == 9
# TAB visits every pill once, in nav order, and comes back to form
expect {
	walk = List.fold([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [0.U8], |acc, _| List.append(acc, Days.next_view((List.last(acc)).ok_or(0))))
	walk == [0, 4, 6, 2, 10, 1, 9, 8, 14, 15, 0]
}
expect Days.next_view(14) == 15 and Days.next_view(15) == 0 and Days.next_view(3) == 6 and Days.next_view(5) == 6 and Days.next_view(7) == 2 and Days.next_view(11) == 1 and Days.next_view(12) == 1
expect Days.from_pill(4, 5) == 5 and Days.from_pill(4, 1) == 4 and Days.from_pill(6, 5) == 6
# The switch ends on the content's right edge in every mode at every
# width, and a click picks the segment under it; above, below and left of
# it picks none.
expect List.all(
	[432.0, 500.0, 980.0, 1470.0],
	|ww| {
		c = Days.control(4, ww)
		mid = |i| (List.get(c.segs, i)).map_ok(|s| s.hit.x + s.hit.w / 2.0) ?? 0.0
		Segmented.end(c) == Theme.right_edge(ww) and c.box.x == Days.switch_x(ww) and List.all([3, 4, 5], |v| (Days.control(v, ww)).box == c.box)
			and Days.mode_at(ww, mid(0), 70.0) == 4 and Days.mode_at(ww, mid(1), 70.0) == 3 and Days.mode_at(ww, mid(2), 70.0) == 5
			and Days.mode_at(ww, mid(0), 100.0) == -1 and Days.mode_at(ww, c.box.x - 1.0, 70.0) == -1
	},
)
expect List.map((Days.control(3, 980.0)).segs, |s| s.on) == [Bool.False, Bool.True, Bool.False]
