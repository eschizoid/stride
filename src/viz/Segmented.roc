import rr.Color
import rr.Text
import Labels
import Marks
import Scene
import Theme

Segmented :: [].{
	# ── the segmented control: every row where the athlete picks one option
	# of a group ─────────────────────────────────────────────────────────
	# One joined pill per group on the chip row: a thin outline around the
	# card ground, one segment per option, the chosen one filled in the
	# lit fill the nav's active pill wears, and a thin divider between two
	# unchosen neighbours that is gone beside the chosen one. A segment is
	# as wide as a chip for the same label (Theme.chip_w_for) and the
	# segments abut, seg_inset inside the outline. Each segment's hit box
	# runs the row's full height, the first and last out to the outline, so
	# a click anywhere on the control lands on exactly one option. The
	# shapes, the labels and the hit test all read one Control, so what is
	# drawn is what is clicked.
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
	from = |x0, labels, chosen| {
		n = List.len(labels)
		inset = Theme.seg_inset
		st = List.fold(
			List.map_with_index(labels, |l, i| { l, i }),
			{ at: x0 + inset, out: [] },
			|acc, e| {
				w = Theme.chip_w_for(e.l)
				left = if (e.i == 0) x0 else acc.at
				right = if (e.i + 1 == n) (acc.at + w + inset) else acc.at + w
				seg = { label: e.l, on: e.i == chosen, box: { x: acc.at, y: top + inset, w, h: height - 2.0 * inset }, hit: { x: left, y: top, w: right - left, h: height } }
				{ at: acc.at + w, out: List.append(acc.out, seg) }
			},
		)
		{ box: { x: x0, y: top, w: span(labels), h: height }, segs: st.out }
	}

	# the same control ending on x1
	ending : F32, List(Str), U64 -> Control
	ending = |x1, labels, chosen| from(x1 - span(labels), labels, chosen)

	# the index of an option in its list, or the list's length when it is
	# not there, which fills no segment
	index_of : List(Str), Str -> U64
	index_of = |xs, x| (List.find_first_index(xs, |y| y == x)) ?? List.len(xs)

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
			lw = Theme.seg_line_w
			inner = { x: c.box.x + lw, y: c.box.y + lw, w: c.box.w - 2.0 * lw, h: c.box.h - 2.0 * lw }
			r = Theme.chip_r - Theme.seg_inset
			ring = Marks.round(c.box, Theme.chip_r, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line))
			ground = Marks.round(inner, Theme.chip_r - lw, Theme.card)
			rules = List.join(List.map(dividers(c), |d| Marks.block(d, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line))))
			fills = List.join(
				List.map(
					c.segs,
					|s|
						if (s.on) Marks.round(s.box, r, Color.with_alpha(Theme.on_c, Theme.a_toggle_on))
						else if (Marks.inside(mx, my, s.hit)) Marks.round(s.box, r, Color.with_alpha(Theme.ink, Theme.a_toggle_hot))
						else [],
				),
			)
			List.join([ring, ground, rules, fills])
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
