import rr.Color
import rr.Draw
import Labels
import Marks
import Scene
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

	# TAB walks the nav left to right: form, power, trace, the day tab,
	# lifts, the weeks tab, career, the map, and back to form. Any day mode
	# steps on to lifts, and either weeks mode (zones 6, load 7) steps on to
	# career.
	next_view : U8 -> U8
	next_view = |v|
		if (v == 0) 1
		else if (v == 1) 2
		else if (v == 2) 4
		else if (is_day(v)) 9
		else if (v == 9) 6
		else if (v == 6 or v == 7) 8
		else if (v == 8) 10
		else 0

	# a click on the day tab's pill keeps the mode on screen; from any other
	# view it opens the week mode
	from_pill : U8, U8 -> U8
	from_pill = |pill, current| if (pill == 4 and is_day(current)) current else pill

	# the mode chips from the content's left edge, on the window's one chip
	# geometry (Theme's chip tokens)
	chip_run : List({ x : F32, w : F32 })
	chip_run = Theme.chip_run(Theme.edge_l, List.map(modes, |m| m.label))

	chip_x : U64 -> F32
	chip_x = |i| (chip_box(i)).x

	chip_top : F32
	chip_top = Theme.chip_top

	chip_bottom : F32
	chip_bottom = Theme.chip_bottom

	# the view a click at (x, y) picks, or -1 when it misses every chip
	mode_at : F32, F32 -> I64
	mode_at = |x, y|
		if y < chip_top or y > chip_bottom {
			-1
		} else {
			List.fold(
				List.map_with_index(modes, |m, i| { m, i }),
				-1,
				|acc, e| if (x >= (chip_box(e.i)).x and x <= (chip_box(e.i)).x + (chip_box(e.i)).w) (U8.to_i64(e.m.v)) else acc,
			)
		}

	# each mode's title starts right of the chips, on the same row
	title_x : F32
	title_x = Theme.run_end(Theme.edge_l, List.map(modes, |m| m.label)) + Theme.group_gap

	chip_box : U64 -> Labels.Rect
	chip_box = |i| {
		c = (List.get(chip_run, i)) ?? { x: 0.0, w: 0.0 }
		{ x: c.x, y: chip_top, w: c.w, h: chip_bottom - chip_top }
	}

	# the chips' shapes; their labels are fixed text in each mode's scene
	draw_chips! : Ui.Model, Draw.Frame => {}
	draw_chips! = |model, frame|
		Marks.draw!(
			frame,
			List.join(
				List.map_with_index(
					modes,
					|m, i| {
						b = chip_box(i)
						Marks.toggle(b, if (m.v == model.view) On(Theme.ctl_c) else if (Marks.inside(model.mouse_x, model.mouse_y, b)) Hot else Off)
					},
				),
			),
		)

	# each chip's label inside its chip, the one on screen lit
	chip_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	chip_texts = |model, measure| List.map_with_index(modes, |m, i| Scene.fixed(measure, Scene.data(m.label, 12.0, if (m.v == model.view) Theme.ink else Theme.ink_muted), { x: (chip_box(i)).x + (chip_box(i)).w / 2.0, y: 68.0, align: Center }, chip_box(i)))

	chip_marks : List(Labels.Mark)
	chip_marks = List.map_with_index(modes, |m, i| { key: "the ${m.label} chip", box: chip_box(i) })
}

expect Days.group(3) == 4 and Days.group(4) == 4 and Days.group(5) == 4 and Days.group(9) == 9
# TAB visits every pill once, in nav order, and comes back to form
expect {
	walk = List.fold([0, 1, 2, 3, 4, 5, 6, 7], [0.U8], |acc, _| List.append(acc, Days.next_view((List.last(acc)).ok_or(0))))
	walk == [0, 1, 2, 4, 9, 6, 8, 10, 0]
}
expect Days.next_view(3) == 9 and Days.next_view(5) == 9 and Days.next_view(7) == 8
expect Days.from_pill(4, 5) == 5 and Days.from_pill(4, 1) == 4 and Days.from_pill(6, 5) == 6
expect Days.mode_at(40.0, 70.0) == 4 and Days.mode_at(100.0, 70.0) == 3 and Days.mode_at(150.0, 70.0) == 5
expect Days.mode_at(40.0, 100.0) == -1 and Days.mode_at(84.0, 70.0) == -1
# the titles clear the third chip
expect Days.title_x > Days.chip_x(2) + (Days.chip_box(2)).w
