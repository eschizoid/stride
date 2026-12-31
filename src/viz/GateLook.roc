import Db
import Labels
import Scene
import Theme
import Wrap

GateLook :: [].{
	# The shared look's gate: the rules every page keeps, read off each
	# view's drawn scene and marks over every fixture athlete, at every
	# size the gate lays out (Full, Half, Narrow, beside the coach panel),
	# in both faces. A view joins it by its number in `held`; a view that
	# strays from a rule fails it, named by fixture. The rules are pure
	# functions of a scene and its marks: the walk over the shapes
	# (Shapes.one_pass) lays each fixture out once and hands them to the label
	# gate, the shape rules and these.
	#
	# - No text stands past the content's edges, x 36 and width - 40: the
	#   title row, the cards' text, the footer.
	# - No text ends in three dots.
	# - No line starts with a unit its number left on the line before.
	# - Every "N more below" and "N more above" stands inside a card.
	# - The title row's controls end on the content's right edge, and the
	#   lead starts on its left edge. A control is known by its kind, the
	#   end of its mark's key (is_control), so a chart key's swatch or a
	#   bar above the cards is never taken for one. The day tab and the map
	#   are held to this rule alone (judge_title).
	# - Cards side by side share a bottom edge where both end their columns
	#   or both stand over one card that runs under the pair.

	# the views the gate holds to every rule
	held : List(U8)
	held = [0, 1, 2, 6, 7, 8, 9, 14, 15]

	# ── the rules ──────────────────────────────────────────────────────────
	right : Labels.Rect -> F32
	right = |r| r.x + r.w

	bottom : Labels.Rect -> F32
	bottom = |r| r.y + r.h

	# texts past the content's edges
	outside : F32, List(Labels.Placed(Scene.Item)) -> List(Str)
	outside = |ww, placed|
		List.keep_oks(
			placed,
			|p|
				if (p.box.x < Theme.edge_l - 0.5) Ok("'${p.item.text}' starts at ${Db.fmt_i(p.box.x)}, left of the content's edge")
				else if (right(p.box) > Theme.right_edge(ww) + 0.5) Ok("'${p.item.text}' ends at ${Db.fmt_i(right(p.box))}, past the content's edge at ${Db.fmt_i(Theme.right_edge(ww))}")
				else Err(Inside),
		)

	# texts cut with three dots
	dotted : List(Labels.Placed(Scene.Item)) -> List(Str)
	dotted = |placed| List.keep_oks(placed, |p| if (Str.ends_with(Str.trim(p.item.text), "...") or Str.ends_with(Str.trim(p.item.text), "…")) Ok("'${p.item.text}' ends in three dots") else Err(Whole))

	# a line that opens with a unit or a slash right under a line, at its
	# left edge, that ends in a number: the number and its unit parted
	parted : List(Labels.Placed(Scene.Item)) -> List(Str)
	parted = |placed| {
		# only a line that opens with a unit or a slash can be one; the line
		# above is sought for those alone
		opens_unit = |p| {
			first = (List.first(List.keep_if(Str.split_on(Str.trim(p.item.text), " "), |w| w != ""))) ?? ""
			List.contains(Wrap.unit_words, first) or Str.starts_with(first, "/")
		}
		ends_number = |t| {
			last = (List.last(List.keep_if(Str.split_on(Str.trim(t), " "), |w| w != ""))) ?? ""
			tail = (List.last(Str.to_utf8(last))) ?? 0
			tail >= '0' and tail <= '9'
		}
		List.keep_oks(
			List.keep_if(placed, opens_unit),
			|p| {
				# the line right above: the nearest one at its left edge
				over = List.fold(
					List.keep_if(placed, |q| (q.box.x - p.box.x).abs() < 0.5 and q.box.y < p.box.y and p.box.y - q.box.y <= 2.5 * p.item.size),
					Err(NoLine),
					|acc, q|
						match acc {
							Ok(b) if b.box.y >= q.box.y => acc
							_ => Ok(q)
						},
				)
				match over {
					Ok(q) if ends_number(q.item.text) => Ok("'${p.item.text}' opens with a unit its number left behind")
					_ => Err(Kept)
				}
			},
		)
	}

	is_card : Labels.Mark -> Bool
	is_card = |m| Str.ends_with(m.key, " card")

	# a box a count of hidden rows may stand in: a card or a tile
	is_box : Labels.Mark -> Bool
	is_box = |m| is_card(m) or Str.ends_with(m.key, " tile")

	# a mark the athlete works: a segment, a chip, a pill, a field, a switch
	# or a button
	is_control : Labels.Mark -> Bool
	is_control = |m| List.any([" segment", " chip", " pill", " field", " switch", " button"], |k| Str.ends_with(m.key, k))

	within : Labels.Rect, Labels.Rect -> Bool
	within = |inner, outer| inner.x >= outer.x - 0.5 and inner.y >= outer.y - 0.5 and right(inner) <= right(outer) + 0.5 and bottom(inner) <= bottom(outer) + 0.5

	# a count of hidden rows outside every card
	counts_out : List(Labels.Placed(Scene.Item)), List(Labels.Mark) -> List(Str)
	counts_out = |placed, marks| {
		cards = List.keep_if(marks, is_box)
		counts = List.keep_if(placed, |p| Str.contains(p.item.text, " more below") or Str.contains(p.item.text, " more above"))
		List.keep_oks(counts, |p| if (List.any(cards, |c| within(p.box, c.box))) Err(In) else Ok("'${p.item.text}' stands outside every card"))
	}

	# The title row: the marks above every card (its chips, its pill) end
	# on the content's right edge; and the lead, the text above the cards
	# left of every control, starts on the left edge.
	title_row : F32, List(Labels.Placed(Scene.Item)), List(Labels.Mark) -> List(Str)
	title_row = |ww, placed, marks| {
		cards = List.keep_if(marks, |m| is_card(m) or Str.ends_with(m.key, " tile"))
		top = List.fold(cards, 1.0e9, |a, c| F32.min(a, c.box.y))
		# the title row's band: from the chip row down, above every card and
		# never past a few rows of controls
		band_foot = F32.min(top, Theme.chip_top + 6.0 * (Theme.chip_bottom - Theme.chip_top + Theme.row_gap))
		up = List.keep_if(marks, |m| is_control(m) and bottom(m.box) <= band_foot + 0.5 and m.box.y >= Theme.chip_top - 0.5)
		first_control = List.fold(up, 1.0e9, |a, m| F32.min(a, m.box.x))
		# the texts the row holds: down to a lead line under its lowest control,
		# so a figure's own text under the row is never read as its lead
		row_foot = F32.min(band_foot, List.fold(up, Theme.chip_bottom, |a, m| F32.max(a, bottom(m.box))) + Theme.lead_pitch(ww) + Theme.row_gap)
		# the row ends at its rightmost control, or at a text right of them,
		# as the trace's session name stands
		after = List.keep_if(placed, |p| bottom(p.box) <= row_foot + 0.5 and p.box.y >= Theme.chip_top - 8.0 and p.box.x >= first_control - 0.5)
		end = List.fold(after, List.fold(up, 0.0, |a, m| F32.max(a, right(m.box))), |a, p| F32.max(a, right(p.box)))
		controls_top = List.fold(up, 1.0e9, |a, m| F32.min(a, m.box.y))
		texts = List.keep_if(placed, |p| bottom(p.box) <= row_foot + 0.5 and p.box.y >= Theme.chip_top - 8.0 and (right(p.box) <= first_control + 0.5 or bottom(p.box) <= controls_top + 0.5))
		lead_x = List.fold(texts, 1.0e9, |a, p| F32.min(a, p.box.x))
		List.concat(
			if (List.is_empty(up) or (end - Theme.right_edge(ww)).abs() < 0.5) [] else ["the title row's controls end at ${Db.fmt_i(end)}, not on the content's edge at ${Db.fmt_i(Theme.right_edge(ww))}"],
			if (List.is_empty(texts) or (lead_x - Theme.edge_l).abs() < 0.5) [] else ["the title row's lead starts at ${Db.fmt_i(lead_x)}, not on the content's edge"],
		)
	}

	# Two cards side by side with bottoms that differ, where the card under
	# each is the same: both end their columns, or both stand over one card
	# that runs under the pair. A card whose column goes on into a card of
	# its own may end apart from the one beside it.
	bottoms : List(Labels.Mark) -> List(Str)
	bottoms = |marks| {
		cards = List.keep_if(marks, is_card)
		side = |a, b| a.box.y < bottom(b.box) - 0.5 and b.box.y < bottom(a.box) - 0.5 and (right(a.box) <= b.box.x + 0.5 or right(b.box) <= a.box.x + 0.5)
		# the nearest card under a card, "" where none stands under it
		under = |a|
			(
				List.fold(
					cards,
					{ key: "", y: 1000000.0 },
					|acc, c| if (c.key != a.key and c.box.x < right(a.box) - 0.5 and right(c.box) > a.box.x + 0.5 and c.box.y >= bottom(a.box) - 0.5 and c.box.y < acc.y) { key: c.key, y: c.box.y } else acc,
				)
			).key
		ends = List.map(cards, |c| { c, under: under(c) })
		List.join(
			List.map_with_index(
				ends,
				|a, i| List.keep_oks(
					List.drop_first(ends, i + 1),
					|b|
						if (a.under == b.under and side(a.c, b.c) and (bottom(a.c.box) - bottom(b.c.box)).abs() >= 0.5) Ok("${a.c.key} ends at ${Db.fmt_i(bottom(a.c.box))} and ${b.c.key} beside it at ${Db.fmt_i(bottom(b.c.box))}")
						else Err(Shared),
				),
			),
		)
	}

	# The title row's rule alone, for the views whose switch moved to the
	# right edge and whose texts the gate holds elsewhere: the day tab, whose
	# plan carries the coach's own words (GateDays), and the map (GateMap).
	judge_title : F32, U8, List(Labels.Placed(Scene.Item)), List(Labels.Mark) -> List(Str)
	judge_title = |ww, view, placed, marks| {
		boxes = List.keep_if(marks, |m| is_box(m) or m.box.y <= Theme.chip_top + 6.0 * (Theme.chip_bottom - Theme.chip_top + Theme.row_gap))
		List.map(title_row(ww, placed, boxes), |e| "[view ${U8.to_str(view)}] ${e}")
	}

	# One fixture's failures, from its scene and its marks as the walk over
	# the shapes laid them out once (Shapes.one_pass), each named by its view.
	judge_parts : F32, U8, List(Labels.Placed(Scene.Item)), List(Labels.Mark) -> List(Str)
	judge_parts = |ww, view, placed, marks| {
		boxes = List.keep_if(marks, |m| is_box(m) or m.box.y <= Theme.chip_top + 6.0 * (Theme.chip_bottom - Theme.chip_top + Theme.row_gap))
		List.map(List.join([outside(ww, placed), dotted(placed), parted(placed), counts_out(placed, boxes), title_row(ww, placed, boxes), bottoms(boxes)]), |e| "[view ${U8.to_str(view)}] ${e}")
	}

}

# Each rule fails what it names: a text past the edge, three dots, a unit
# left alone, a count outside its card, a title row whose segment ends
# short of the edge (a swatch short of it is no control and passes),
# and two cards side by side with different bottoms, both ending their
# columns or both over one card; and passes a card beside one whose
# column goes on into a card of its own.
expect {
	at = |t, x, y| { box: { x, y, w: 60.0, h: 12.0 }, region: { x: 0.0, y: 0.0, w: 999.0, h: 999.0 }, item: Scene.data(t, 11.0, Theme.ink) }
	card = |k, x, y, w, h| { key: "the ${k} card", box: { x, y, w, h } }
	ww = 980.0
	chip = |x, w| { key: "the 30d segment", box: { x, y: Theme.chip_top, w, h: 22.0 } }
	!(List.is_empty(GateLook.outside(ww, [at("past", Theme.right_edge(ww) - 30.0, 500.0)])))
		and List.is_empty(GateLook.outside(ww, [at("in", Theme.right_edge(ww) - 60.0, 500.0)]))
		and !(List.is_empty(GateLook.dotted([at("cut...", 100.0, 100.0)])))
		and !(List.is_empty(GateLook.parted([at("heaviest 25", 100.0, 100.0), at("kg on 3 Nov", 100.0, 120.0)])))
		and !(List.is_empty(GateLook.parted([at("565.7", 100.0, 100.0), at("/ h over the season", 100.0, 120.0)])))
		and List.is_empty(GateLook.parted([at("3 sessions", 100.0, 100.0), at("sets logged", 100.0, 120.0)]))
		and List.is_empty(GateLook.parted([at("in Sep", 100.0, 100.0), at("kg on 3 Nov", 100.0, 120.0)]))
		and List.is_empty(GateLook.parted([at("kg", 100.0, 100.0), at("since 14 Aug", 100.0, 120.0)]))
		and List.is_empty(GateLook.parted([at("fewer than 5", 100.0, 100.0), at("to fill its", 100.0, 112.0), at("load from", 100.0, 124.0)]))
		and !(List.is_empty(GateLook.counts_out([at("3 more below", 500.0, 600.0)], [card("list", 36.0, 100.0, 200.0, 300.0)])))
		and List.is_empty(GateLook.counts_out([at("3 more below", 52.0, 380.0)], [card("list", 36.0, 100.0, 200.0, 300.0)]))
		and !(List.is_empty(GateLook.title_row(ww, [], [chip(800.0, 100.0), card("chart", 36.0, 100.0, 900.0, 300.0)])))
		and List.is_empty(GateLook.title_row(ww, [], [chip(Theme.right_edge(ww) - 100.0, 100.0), card("chart", 36.0, 100.0, 900.0, 300.0)]))
		and List.is_empty(GateLook.title_row(ww, [], [chip(Theme.right_edge(ww) - 100.0, 100.0), { key: "the easy swatch", box: { x: 600.0, y: Theme.chip_top, w: 10.0, h: 10.0 } }, card("chart", 36.0, 100.0, 900.0, 300.0)]))
		and List.is_empty(GateLook.title_row(ww, [], [{ key: "the easy swatch", box: { x: 600.0, y: Theme.chip_top, w: 10.0, h: 10.0 } }, card("chart", 36.0, 100.0, 900.0, 300.0)]))
		and !(List.is_empty(GateLook.bottoms([card("a", 36.0, 100.0, 200.0, 300.0), card("b", 260.0, 100.0, 200.0, 280.0)])))
		and List.is_empty(GateLook.bottoms([card("a", 36.0, 100.0, 200.0, 300.0), card("b", 260.0, 100.0, 200.0, 140.0), card("c", 260.0, 256.0, 200.0, 144.0)]))
		and !(List.is_empty(GateLook.bottoms([card("list", 36.0, 100.0, 200.0, 310.0), card("stage", 260.0, 100.0, 200.0, 320.0), card("charts", 36.0, 436.0, 424.0, 144.0)])))
}
