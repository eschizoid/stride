import rr.Color
import rr.Text
import Labels
import Marks
import Scene
import Theme

Segmented :: [].{
	# ── the segmented control: every row where the athlete picks one option
	# of a group, or turns each of a group on and off ─────────────────────
	# One joined pill per group on the chip row: a thin outline around the
	# card ground, one segment per option, each option that is on filled in
	# the lit fill the nav's active pill wears, and a thin divider between
	# two unfilled neighbours that is gone beside a filled one. A single
	# choice (from, ending) fills one option; a group of toggles (toggles)
	# fills any number. A segment is as wide as a chip for the same label
	# (Theme.chip_w_for) and the segments abut, seg_inset inside the
	# outline. Each segment's hit box runs the row's full height, the first
	# and last out to the outline, so a click anywhere on the control lands
	# on exactly one option. The shapes, the labels and the hit test all
	# read one Control, so what is drawn is what is clicked.
	Seg : { label : Str, box : Labels.Rect, hit : Labels.Rect, on : Bool }

	Control : { box : Labels.Rect, segs : List(Seg) }

	top : F32
	top = Theme.chip_top

	height : F32
	height = Theme.chip_bottom - Theme.chip_top

	# the control's width for these labels: every segment and the inset at
	# either end; no labels, no control
	span : List(Str) -> F32
	span = |labels| if (List.is_empty(labels)) 0.0 else 2.0 * Theme.seg_inset + List.fold(labels, 0.0, |a, l| a + Theme.chip_w_for(l))

	# A control from its left edge x0, the option at `chosen` filled; an
	# index past the last option fills none.
	from : F32, List(Str), U64 -> Control
	from = |x0, labels, chosen| from_with(x0, labels, chosen, Theme.chip_w_for)

	# A control whose segments are as wide as their labels need in the face
	# `measure` reads (snug_w), for a row that must fit a narrow card.
	snug : Scene.Measure, F32, List(Str), U64 -> Control
	snug = |measure, x0, labels, chosen| from_with(x0, labels, chosen, |l| snug_w(measure, l))

	# a lone option as wide as its label needs, filled while `on`
	snug_button : Scene.Measure, F32, Str, Bool -> Control
	snug_button = |measure, x0, label, on| from_with(x0, [label], if (on) 0 else 1, |l| snug_w(measure, l))

	# a label's width in its face with snug_pad either side, and never
	# under snug_least, so a digit still takes a click
	snug_w : Scene.Measure, Str -> F32
	snug_w = |measure, label| F32.max(snug_least, measure(label, label_size, Data) + 2.0 * snug_pad)

	snug_pad : F32
	snug_pad = 4

	snug_least : F32
	snug_least = 22

	# the width of a snug control for these labels
	snug_span : Scene.Measure, List(Str) -> F32
	snug_span = |measure, labels| if (List.is_empty(labels)) 0.0 else List.fold(labels, 2.0 * Theme.seg_inset, |a, l| a + snug_w(measure, l))

	# The small row a card too narrow for the chip row's sizes holds, as the
	# lifts page's stage does: labels at small_size with small_pad either
	# side inside the inset, 8 points from the outline, each chip never
	# narrower than snug_least.
	small_size : F32
	small_size = 11

	small_pad : F32
	small_pad = 6

	small_w : Scene.Measure, Str -> F32
	small_w = |measure, label| F32.max(snug_least - 2.0 * Theme.seg_inset, measure(label, small_size, Data) + 2.0 * small_pad)

	small : Scene.Measure, F32, List(Str), U64 -> Control
	small = |measure, x0, labels, chosen| from_with(x0, labels, chosen, |l| small_w(measure, l))

	small_span : Scene.Measure, List(Str) -> F32
	small_span = |measure, labels| if (List.is_empty(labels)) 0.0 else List.fold(labels, 2.0 * Theme.seg_inset, |a, l| a + small_w(measure, l))

	# A lone option that holds an icon in place of words, snug_least wide,
	# filled while `on`; its label names it for the gate and is not drawn.
	icon_chip : F32, Str, Bool -> Control
	icon_chip = |x0, label, on| from_with(x0, [label], if (on) 0 else 1, |_l| snug_least - 2.0 * Theme.seg_inset)

	# a small row's labels, as texts places a chip row's at small_size
	small_texts : Control, Scene.Measure -> List(Labels.Label(Scene.Item))
	small_texts = |c, measure|
		List.map(
			c.segs,
			|s| Scene.fixed(measure, Scene.data(s.label, small_size, if (s.on) Theme.ink else Theme.ink_muted), { x: s.box.x + s.box.w / 2.0, y: c.box.y + (c.box.h - small_size) / 2.0, align: Center }, s.hit),
		)

	from_with : F32, List(Str), U64, (Str -> F32) -> Control
	from_with = |x0, labels, chosen, width| {
		n = List.len(labels)
		inset = Theme.seg_inset
		st = List.fold(
			List.map_with_index(labels, |l, i| { l, i }),
			{ at: x0 + inset, out: [] },
			|acc, e| {
				w = width(e.l)
				left = if (e.i == 0) x0 else acc.at
				right = if (e.i + 1 == n) (acc.at + w + inset) else acc.at + w
				seg = { label: e.l, on: e.i == chosen, box: { x: acc.at, y: top + inset, w, h: height - 2.0 * inset }, hit: { x: left, y: top, w: right - left, h: height } }
				{ at: acc.at + w, out: List.append(acc.out, seg) }
			},
		)
		{ box: { x: x0, y: top, w: if (List.is_empty(labels)) 0.0 else st.at + inset - x0, h: height }, segs: st.out }
	}

	# A control whose options each turn on and off on their own, as the
	# trace's layers do: the option at each index `ons` holds true is
	# filled, any number of them at once, and an index past `ons` is off.
	# The geometry, the fill, the labels and the divider rule are the
	# single choice's, so a divider stands only between two unfilled
	# neighbours.
	toggles : F32, List(Str), List(Bool) -> Control
	toggles = |x0, labels, ons| {
		c = from(x0, labels, List.len(labels))
		{ ..c, segs: List.map_with_index(c.segs, |s, i| { ..s, on: (List.get(ons, i)) ?? Bool.False }) }
	}

	# the same control moved down by dy, as a title row that wraps moves its
	# controls to the line under the lead (Chrome.title_row)
	down : Control, F32 -> Control
	down = |c, dy| {
		shift = |r| { ..r, y: r.y + dy }
		{ box: shift(c.box), segs: List.map(c.segs, |s| { ..s, box: shift(s.box), hit: shift(s.hit) }) }
	}

	# the same control moved right by dx, as a row laid out from the left is
	# set to end where a control beside it starts
	across : Control, F32 -> Control
	across = |c, dx| {
		shift = |r| { ..r, x: r.x + dx }
		{ box: shift(c.box), segs: List.map(c.segs, |s| { ..s, box: shift(s.box), hit: shift(s.hit) }) }
	}

	# the same control ending on x1
	ending : F32, List(Str), U64 -> Control
	ending = |x1, labels, chosen| from(x1 - span(labels), labels, chosen)

	# the index of an option in its list, or the list's length when it is
	# not there, which fills no segment
	index_of : List(Str), Str -> U64
	index_of = |xs, x| (List.find_first_index(xs, |y| y == x)) ?? List.len(xs)

	# A button on the chip row, drawn as a control of one option: its label
	# beside a mark `tail` points wide (an icon and its gap), the segment
	# that much wider than a chip for the label alone, filled while `on`
	# and lifted under the pointer as any option is.
	button : F32, Str, F32, Bool -> Control
	button = |x0, label, tail, on| {
		w = Theme.chip_w_for(label) + tail
		inset = Theme.seg_inset
		box = { x: x0, y: top, w: w + 2.0 * inset, h: height }
		{ box, segs: [{ label, on, box: { x: x0 + inset, y: top + inset, w, h: height - 2.0 * inset }, hit: box }] }
	}

	# the width of that button
	button_w : Str, F32 -> F32
	button_w = |label, tail| Theme.chip_w_for(label) + tail + 2.0 * Theme.seg_inset

	# A row of a list drawn as an option is: filled as a chosen one (On),
	# lifted as a pointed-at one (Hot), or bare (Plain).
	lit : Labels.Rect, [Plain, Hot, On] -> List(Marks.Shape)
	lit = |b, state|
		match state {
			On => Marks.round(b, Theme.toggle_r, Color.with_alpha(Theme.on_c, Theme.a_toggle_on))
			Hot => Marks.round(b, Theme.toggle_r, Color.with_alpha(Theme.ink, Theme.a_toggle_hot))
			Plain => []
		}

	# the control's right edge
	end : Control -> F32
	end = |c| c.box.x + c.box.w

	# the option under (x, y), by index
	hit : Control, F32, F32 -> Try(U64, [Miss])
	hit = |c, x, y|
		match List.find_first_index(c.segs, |s| Marks.inside(x, y, s.hit)) {
			Ok(i) => Ok(i)
			Err(_) => Err(Miss)
		}

	# the thin rules between neighbouring segments, centred on the edge
	# they share and half the control's height, each only where neither
	# neighbour is chosen
	dividers : Control -> List(Labels.Rect)
	dividers = |c|
		List.keep_oks(
			List.map2(List.drop_last(c.segs, 1), List.drop_first(c.segs, 1), |a, b| { a, b }),
			|p| if (p.a.on or p.b.on) Err(Lit) else Ok({ x: p.b.box.x - Theme.seg_line_w / 2.0, y: c.box.y + c.box.h / 4.0, w: Theme.seg_line_w, h: c.box.h / 2.0 }),
		)

	# The control's marks, in the order they stack: the outline, the card
	# ground inside it, the dividers, then the chosen segment's fill and
	# the hovered unchosen one's lift. The pointer at (mx, my).
	shapes : Control, F32, F32 -> List(Marks.Shape)
	shapes = |c, mx, my|
		if List.is_empty(c.segs) {
			[]
		} else {
			edge = Marks.edged(c.box, Theme.seg_line_w, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line), Theme.card)
			rules = List.join(List.map(dividers(c), |d| Marks.block(d, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line))))
			fills = List.join(
				List.map(
					c.segs,
					|s|
						if (s.on) Marks.round(s.box, Theme.toggle_r, Color.with_alpha(Theme.on_c, Theme.a_toggle_on))
						else if (Marks.inside(mx, my, s.hit)) Marks.round(s.box, Theme.toggle_r, Color.with_alpha(Theme.ink, Theme.a_toggle_hot))
						else [],
				),
			)
			List.join([edge, rules, fills])
		}

	label_size : F32
	label_size = 12.0

	# each option's label in the data face, centred in its segment and held
	# to its hit box, the chosen one in the ink; `kept` carries the copies
	# the window prepared at load, by index, and an option past its end is
	# drawn fresh
	texts : Control, Scene.Measure, List(Text.Prepared) -> List(Labels.Label(Scene.Item))
	texts = |c, measure, kept|
		List.map_with_index(
			c.segs,
			|s, i| {
				color = if (s.on) Theme.ink else Theme.ink_muted
				item =
					match List.get(kept, i) {
						Ok(p) => Scene.prepared(p, s.label, label_size, Data, color)
						Err(_) => Scene.data(s.label, label_size, color)
					}
				Scene.fixed(measure, item, { x: s.box.x + s.box.w / 2.0, y: c.box.y + 4.0, align: Center }, s.hit)
			},
		)

	# the boxes no other text may cover, one per option: its hit box
	marks : Control -> List(Labels.Mark)
	marks = |c| List.map(c.segs, |s| { key: "the ${s.label} segment", box: s.hit })

	# ── the source guard ─────────────────────────────────────────────────
	# A choice row is drawn only here: no other module that draws through
	# Marks names a segment's width or the lit or hovered fill a chosen or
	# pointed-at option wears, so a view cannot lay out or light a row of
	# its own. Comment lines are skipped.
	reserved : List(Str)
	reserved = ["Theme.chip_w_for(", "Theme.seg_inset", "Theme.a_toggle_on", "Theme.a_toggle_hot"]

	findings : Str, Str -> List(Str)
	findings = |name, src| {
		code = Marks.code_of(src)
		if (name == "Segmented") [] else List.keep_oks(reserved, |t| if (Str.contains(code, t)) Ok("${name} draws a choice row outside Segmented: ${t}") else Err(Clean))
	}
}

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.01

# a control from x0: the segments abut inside the inset, each a chip's
# width for its label, the first and last hit boxes reaching the outline,
# and the control as wide as its segments and both insets
expect {
	c = Segmented.from(100.0, ["30d", "60d", "90d"], 1)
	w = Theme.chip_w_for("30d")
	match c.segs {
		[a, b, d] =>
			near(a.box.x, 100.0 + Theme.seg_inset)
				and near(b.box.x, a.box.x + w)
				and near(d.box.x, b.box.x + w)
				and near(a.hit.x, 100.0)
				and near(a.hit.x + a.hit.w, b.hit.x)
				and near(d.hit.x + d.hit.w, Segmented.end(c))
				and near(c.box.w, 3.0 * w + 2.0 * Theme.seg_inset)
				and near(a.hit.h, Theme.chip_bottom - Theme.chip_top)
				and near(a.box.h, Theme.chip_bottom - Theme.chip_top - 2.0 * Theme.seg_inset)
				and List.map(c.segs, |s| s.on) == [Bool.False, Bool.True, Bool.False]
		_ => Bool.False
	}
}
# a long label widens its segment as it widens a chip
expect {
	c = Segmented.from(0.0, ["bike", "stand up paddling"], 0)
	List.map(c.segs, |s| s.box.w) == [Theme.chip_w, Theme.chip_w_for("stand up paddling")] and Theme.chip_w_for("stand up paddling") > Theme.chip_w
}
# ending puts the right edge on x1; no labels is no control
expect near(Segmented.end(Segmented.ending(500.0, ["power", "pace"], 0)), 500.0) and List.is_empty((Segmented.ending(500.0, [], 0)).segs) and Segmented.span([]) == 0.0
# an index past the last option fills none
expect List.all((Segmented.from(0.0, ["a", "b"], 2)).segs, |s| !(s.on)) and Segmented.index_of(["a", "b"], "b") == 1 and Segmented.index_of(["a", "b"], "z") == 2
# a divider stands between two unchosen neighbours and nowhere beside the
# chosen one: four options with the second chosen keep only the rule
# between the third and fourth, centred on their shared edge
expect {
	c = Segmented.from(0.0, ["a", "b", "c", "d"], 1)
	match (Segmented.dividers(c), c.segs) {
		([r], [_, _, _, d]) => near(r.x + r.w / 2.0, d.box.x) and near(r.h, (Theme.chip_bottom - Theme.chip_top) / 2.0)
		_ => Bool.False
	}
}
expect List.len(Segmented.dividers(Segmented.from(0.0, ["a", "b", "c"], 3))) == 2 and List.is_empty(Segmented.dividers(Segmented.from(0.0, ["a"], 0)))
# a click lands on the option under it, the shared edge on the left one,
# the inset on the end ones, and nothing above, below or beside
expect {
	c = Segmented.from(100.0, ["30d", "60d", "90d"], 0)
	w = Theme.chip_w_for("30d")
	y = Theme.chip_top + 5.0
	Segmented.hit(c, 100.5, y) == Ok(0)
		and Segmented.hit(c, 100.0 + Theme.seg_inset + w + 1.0, y) == Ok(1)
		and Segmented.hit(c, Segmented.end(c) - 0.5, y) == Ok(2)
		and Segmented.hit(c, 99.0, y) == Err(Miss)
		and Segmented.hit(c, Segmented.end(c) + 1.0, y) == Err(Miss)
		and Segmented.hit(c, 120.0, Theme.chip_top - 1.0) == Err(Miss)
		and Segmented.hit(c, 120.0, Theme.chip_bottom + 1.0) == Err(Miss)
}
# The marks: the chosen segment filled and the hovered unchosen one
# lifted, each inside its segment, over the outline and ground the whole
# control covers; the pointer off the control lifts nothing, and a
# control with no options draws nothing.
expect {
	c = Segmented.from(0.0, ["a", "b", "c"], 0)
	idle = Segmented.shapes(c, -10.0, -10.0)
	hot = Segmented.shapes(c, 120.0, Theme.chip_top + 5.0)
	List.len(idle) == 4 and List.len(hot) == 5 and List.all(hot, Marks.wound) and List.is_empty(Segmented.shapes(Segmented.from(0.0, [], 0), 0.0, 0.0))
}
# each label sits in its own segment, the chosen one in the ink, and its
# region is the hit box the gate keeps every other text off
expect {
	c = Segmented.from(0.0, ["week", "log"], 1)
	m = |t, size, _f| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.6
	ts = Segmented.texts(c, m, [])
	List.map(ts, |t| t.item.color) == [Theme.ink_muted, Theme.ink] and List.map(ts, |t| t.region) == List.map(c.segs, |s| s.hit) and List.map(Segmented.marks(c), |k| k.key) == ["the week segment", "the log segment"]
}
# the guard finds a view naming a segment's width or a lit fill, and
# passes one named in a comment or in Segmented itself
expect Segmented.findings("V", "w = Theme.chip_w_for(l)") == ["V draws a choice row outside Segmented: Theme.chip_w_for("]
expect Segmented.findings("V", "# Theme.a_toggle_on in a comment\nx = 1") == [] and Segmented.findings("Segmented", "c = Theme.a_toggle_on") == []
# A control of toggles fills every option that is on, so both, either or
# neither may be filled; its segments stand where a single choice's would.
# A divider stands only between two unfilled neighbours: none beside a
# filled one, and one between two that are both off.
expect {
	both = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.True, Bool.True])
	first = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.True, Bool.False])
	second = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.False, Bool.True])
	neither = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.False, Bool.False])
	short = Segmented.toggles(0.0, ["a", "b", "c"], [Bool.True])
	List.map(both.segs, |s| s.on) == [Bool.True, Bool.True]
		and List.map(first.segs, |s| s.on) == [Bool.True, Bool.False]
		and List.map(second.segs, |s| s.on) == [Bool.False, Bool.True]
		and List.map(neither.segs, |s| s.on) == [Bool.False, Bool.False]
		and List.map(both.segs, |s| s.box) == List.map((Segmented.from(0.0, ["blocks", "heart rate"], 0)).segs, |s| s.box)
		and List.is_empty(Segmented.dividers(both)) and List.is_empty(Segmented.dividers(first)) and List.is_empty(Segmented.dividers(second))
		and List.len(Segmented.dividers(neither)) == 1
		and List.map(short.segs, |s| s.on) == [Bool.True, Bool.False, Bool.False] and List.len(Segmented.dividers(short)) == 1
}
# both filled draw the outline, the ground and two fills with no divider;
# neither draws the outline, the ground and the one divider; each label is
# the ink when its option is on
expect {
	both = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.True, Bool.True])
	neither = Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.False, Bool.False])
	m = |t, size, _f| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.6
	List.len(Segmented.shapes(both, -10.0, -10.0)) == 4 and List.len(Segmented.shapes(neither, -10.0, -10.0)) == 3
		and List.map(Segmented.texts(Segmented.toggles(0.0, ["blocks", "heart rate"], [Bool.False, Bool.True]), m, []), |t| t.item.color) == [Theme.ink_muted, Theme.ink]
}
# a button is one option as wide as a chip for its label and its tail, its
# hit box the whole control, filled while on; a lit row is filled when on,
# lifted when hot and bare when plain
expect {
	b = Segmented.button(100.0, "9 more", 16.0, Bool.True)
	r = { x: 0.0, y: 0.0, w: 40.0, h: 26.0 }
	near(Segmented.end(b), 100.0 + Segmented.button_w("9 more", 16.0)) and near(Segmented.button_w("9 more", 16.0), Theme.chip_w_for("9 more") + 16.0 + 2.0 * Theme.seg_inset)
		and List.map(b.segs, |s| s.on) == [Bool.True] and List.map(b.segs, |s| s.hit) == [b.box]
		and List.len(Segmented.lit(r, On)) == 1 and List.len(Segmented.lit(r, Hot)) == 1 and List.is_empty(Segmented.lit(r, Plain))
		and Segmented.lit(r, On) != Segmented.lit(r, Hot)
}
