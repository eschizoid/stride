import Chrome
import Db
import GateKit
import Labels
import Scene
import Scroll
import Shapes
import Theme
import Ui
import Wrap

GateLook :: [].{
	# The shared look's gate: the rules every page keeps, read off each
	# view's drawn scene and marks over every fixture athlete, at every
	# size the gate lays out (Full, Half, Narrow, beside the coach panel),
	# in both faces. A view joins it by its number in `held`; a view that
	# strays from a rule fails it, named by fixture.
	#
	# - No text stands past the content's edges, x 36 and width - 40: the
	#   title row, the cards' text, the footer.
	# - No text ends in three dots.
	# - No line starts with a unit its number left on the line before.
	# - Every "N more below" and "N more above" stands inside a card.
	# - The title row's controls end on the content's right edge, and the
	#   lead starts on its left edge.
	# - The cards that end their columns share a bottom edge where they
	#   stand side by side.

	# the views the gate holds to every rule
	held : List(U8)
	held = [0, 1, 2, 9, 14, 15]

	fixtures : {} -> List(Shapes.Fixture)
	fixtures = |{}| List.keep_if(Shapes.fixtures, |f| List.contains(held, f.model.view))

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
	parted = |placed|
		List.keep_oks(
			placed,
			|p| {
				first = (List.first(List.keep_if(Str.split_on(Str.trim(p.item.text), " "), |w| w != ""))) ?? ""
				unit = List.contains(Wrap.unit_words, first) or Str.starts_with(first, "/")
				ends_number = |t| {
					last = (List.last(List.keep_if(Str.split_on(Str.trim(t), " "), |w| w != ""))) ?? ""
					tail = (List.last(Str.to_utf8(last))) ?? 0
					tail >= '0' and tail <= '9'
				}
				above = List.any(placed, |q| (q.box.x - p.box.x).abs() < 0.5 and q.box.y < p.box.y and p.box.y - q.box.y <= 2.5 * p.item.size and ends_number(q.item.text))
				if (unit and above) Ok("'${p.item.text}' opens with a unit its number left behind") else Err(Kept)
			},
		)

	is_card : Labels.Mark -> Bool
	is_card = |m| Str.ends_with(m.key, " card")

	# a box a count of hidden rows may stand in: a card or a tile
	is_box : Labels.Mark -> Bool
	is_box = |m| is_card(m) or Str.ends_with(m.key, " tile")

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
		up = List.keep_if(marks, |m| !(is_box(m)) and bottom(m.box) <= band_foot + 0.5 and m.box.y >= Theme.chip_top - 0.5)
		first_control = List.fold(up, 1.0e9, |a, m| F32.min(a, m.box.x))
		# the row ends at its rightmost control, or at a text right of them,
		# as the trace's session name stands
		after = List.keep_if(placed, |p| bottom(p.box) <= band_foot + 0.5 and p.box.y >= Theme.chip_top - 8.0 and p.box.x >= first_control - 0.5)
		end = List.fold(after, List.fold(up, 0.0, |a, m| F32.max(a, right(m.box))), |a, p| F32.max(a, right(p.box)))
		controls_top = List.fold(up, 1.0e9, |a, m| F32.min(a, m.box.y))
		texts = List.keep_if(placed, |p| bottom(p.box) <= band_foot + 0.5 and p.box.y >= Theme.chip_top - 8.0 and (right(p.box) <= first_control + 0.5 or bottom(p.box) <= controls_top + 0.5))
		lead_x = List.fold(texts, 1.0e9, |a, p| F32.min(a, p.box.x))
		List.concat(
			if (List.is_empty(up) or (end - Theme.right_edge(ww)).abs() < 0.5) [] else ["the title row's controls end at ${Db.fmt_i(end)}, not on the content's edge at ${Db.fmt_i(Theme.right_edge(ww))}"],
			if (List.is_empty(texts) or (lead_x - Theme.edge_l).abs() < 0.5) [] else ["the title row's lead starts at ${Db.fmt_i(lead_x)}, not on the content's edge"],
		)
	}

	# The cards that end their columns, side by side, with bottoms that
	# differ: a card ends its column where no card stands under it.
	bottoms : List(Labels.Mark) -> List(Str)
	bottoms = |marks| {
		cards = List.keep_if(marks, is_card)
		side = |a, b| a.box.y < bottom(b.box) - 0.5 and b.box.y < bottom(a.box) - 0.5 and (right(a.box) <= b.box.x + 0.5 or right(b.box) <= a.box.x + 0.5)
		last = |a| !(List.any(cards, |c| c.key != a.key and c.box.x < right(a.box) - 0.5 and right(c.box) > a.box.x + 0.5 and c.box.y >= bottom(a.box) - 0.5))
		ends = List.keep_if(cards, last)
		List.join(
			List.map_with_index(
				ends,
				|a, i| List.keep_oks(
					List.drop_first(ends, i + 1),
					|b|
						if (side(a, b) and (bottom(a.box) - bottom(b.box)).abs() >= 0.5) Ok("${a.key} ends at ${Db.fmt_i(bottom(a.box))} and ${b.key} beside it at ${Db.fmt_i(bottom(b.box))}")
						else Err(Shared),
				),
			),
		)
	}

	judge : Scene.Measure -> (Shapes.Fixture -> List(Str))
	judge = |face| |f| {
		placed = Shapes.scene_of(f.model, face)
		marks = Shapes.marks_of(f.model, face)
		List.map(List.join([outside(f.model.win.w, placed), dotted(placed), parted(placed), counts_out(placed, marks), title_row(f.model.win.w, placed, marks), bottoms(marks)]), |e| "[view ${U8.to_str(f.model.view)}] ${e}")
	}

	failures : Scene.Measure -> List(Str)
	failures = |face| Shapes.failures(judge(face), fixtures({}))

	# the fixtures in the built-in face, laid out as the gate measures them
	builtin_failures : {} -> List(Str)
	builtin_failures = |{}| Shapes.failures(judge(GateKit.builtin_measure), List.map(fixtures({}), |f| { ..f, model: GateKit.builtin_model(f.model) }))

	# each kind of failure once, its first fixture's, for a run to print
	kinds : List(Str) -> List(Str)
	kinds = |fs|
		(
			List.fold(
				fs,
				{ seen: [], out: [] },
				|acc, f| {
					what = (List.last(Str.split_on(f, ": "))) ?? f
					tail = Str.join_with(List.drop_first(Str.split_on(what, "'"), 2), "'")
					view = (List.first(Str.split_on(what, "'"))) ?? ""
					kind = Str.concat(view, Str.from_utf8_lossy(List.keep_if(Str.to_utf8(tail), |b| b < '0' or b > '9')))
					if (List.contains(acc.seen, kind)) acc else { seen: List.append(acc.seen, kind), out: List.append(acc.out, f) }
				},
			)
		).out
}

# Every held view keeps the shared look in the face the window draws.
expect {
	fails = GateLook.failures(GateKit.measure)
	fails == []
}

# and in the platform's built-in face
expect {
	fails = GateLook.builtin_failures({})
	fails == []
}

# Each rule fails what it names: a text past the edge, three dots, a unit
# left alone, a count outside its card, a title row short of the edge,
# and two cards side by side with different bottoms; and passes a card
# whose column goes on under it beside the other.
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
		and !(List.is_empty(GateLook.counts_out([at("3 more below", 500.0, 600.0)], [card("list", 36.0, 100.0, 200.0, 300.0)])))
		and List.is_empty(GateLook.counts_out([at("3 more below", 52.0, 380.0)], [card("list", 36.0, 100.0, 200.0, 300.0)]))
		and !(List.is_empty(GateLook.title_row(ww, [], [chip(800.0, 100.0), card("chart", 36.0, 100.0, 900.0, 300.0)])))
		and List.is_empty(GateLook.title_row(ww, [], [chip(Theme.right_edge(ww) - 100.0, 100.0), card("chart", 36.0, 100.0, 900.0, 300.0)]))
		and !(List.is_empty(GateLook.bottoms([card("a", 36.0, 100.0, 200.0, 300.0), card("b", 260.0, 100.0, 200.0, 280.0)])))
		and List.is_empty(GateLook.bottoms([card("a", 36.0, 100.0, 200.0, 300.0), card("b", 260.0, 100.0, 200.0, 140.0), card("c", 260.0, 256.0, 200.0, 144.0)]))
}
