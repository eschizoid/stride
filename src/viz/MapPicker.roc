import rr.Color
import rr.Draw
import map.Geo
import map.Mvt
import map.Tiles
import Labels
import MapList
import MapPlaces
import Marks
import Notch
import PlaceMap
import Scene
import StateMap
import Theme
import Ui

MapPicker :: [].{
	# The map of the athlete's own places with the list of places: one card
	# holds the list and a map, one selection between the two, the map
	# beside the list on a Full view and above it on a narrower one with the
	# height for both (arranged). PlaceMap holds its geometry, UpdateList
	# steps it and Map draws it; this module lays the panel out and builds
	# what it draws. The map draws the street map's water alone, from the
	# same tiles, cache and budget as the map card, at one zoom coarser than
	# the map card would read for its scale, and the places as dots that
	# merge into groups where they would overlap.

	# ── the panel ──────────────────────────────────────────────────────────
	# Where the map stands, from the map card's rectangle and the window's
	# width: beside the list on a Full view, whatever its height; narrower,
	# above the list wherever the panel's height holds a map at least
	# map_least tall over a list of min_rows rows; else nowhere, and the
	# list stands alone.
	Arrangement : [Beside, Above, Alone]

	arranged : Geo.Rect, F32 -> Arrangement
	arranged = |card, ww|
		if Theme.width(ww) == Full {
			Beside
		} else if above_map_h(panel_h(card), min_rows) >= map_least {
			Above
		} else {
			Alone
		}

	# the least height of the map above the list; the fewest rows the list
	# keeps under it for min_rows places or more; and the fewest it keeps
	# for fewer places, the room the lines where no place matches take
	# (MapList.empty_lines, its second line wrapped once)
	map_least : F32
	map_least = 200.0

	min_rows : U64
	min_rows = 4

	empty_rows : U64
	empty_rows = 3

	# the panel's height: from under the chip row to the map card's bottom
	# less 12
	panel_h : Geo.Rect -> F32
	panel_h = |card| card.y + card.h - 12.0 - MapList.top_y

	# the list's height under the map for `rows` rows, and the map's height
	# above it in a panel `h` tall, less the rule and the map's inset
	list_h : U64 -> F32
	list_h = |rows| MapList.frame_h + U64.to_f32(rows) * MapList.row_h

	above_map_h : F32, U64 -> F32
	above_map_h = |h, rows| h - list_h(rows) - 1.0 - inset

	# The rows the list keeps under the map: as many as fit in the panel's
	# lower half and at most MapList.max_rows, but never fewer than
	# min_rows; no more than there are places, but never fewer than
	# empty_rows. The map's height so follows the window and the places and
	# never a typed filter.
	above_rows : F32, U64 -> U64
	above_rows = |h, places| {
		room = (h / 2.0 - 1.0 - MapList.frame_h) / MapList.row_h
		half = if (room < 0.0) 0 else (F32.floor_to_u64_try(room)) ?? 0
		U64.max(empty_rows, U64.min(places, U64.max(min_rows, U64.min(MapList.max_rows, half))))
	}

	# The panel: its card, the list's rectangle (its left, top, width and
	# the most height its rows may fill), the map's rectangle, the rule
	# between the two, and the side the map takes.
	Panel : { box : Labels.Rect, list : Labels.Rect, map : Geo.Rect, rule : Labels.Rect, side : [Left, Right, Top] }

	inset : F32
	inset = 2.0

	# The panel where the arrangement places the map, for a list whose card
	# would hang from `list_x`, over `places` places.
	panel : Geo.Rect, F32, F32, U64 -> Try(Panel, [Alone])
	panel = |card, ww, list_x, places|
		match arranged(card, ww) {
			Beside => Ok(panel_of(card, ww, list_x))
			Above => Ok(above_of(card, ww, places))
			Alone => Err(Alone)
		}

	# Beside the list: the list keeps its own left edge (MapList.left_of)
	# and width; the map takes the wider side of the map card: at the left
	# when the list's centre lies right of the middle of the span from the
	# map card's left plus 12 to the content's right edge, else at the
	# right. The card runs from under the chip row to the map card's bottom
	# less 12, and the map stands `inset` inside its outer edges, clear of
	# the card's rounded corners and its outline.
	panel_of : Geo.Rect, F32, F32 -> Panel
	panel_of = |card, ww, list_x| {
		l = card.x + 12.0
		r = Theme.right_edge(ww)
		lx = F32.max(l, list_x)
		w = MapList.card_w
		left = lx + w / 2.0 > (l + r) / 2.0
		x0 = if (left) l else lx
		x1 = if (left) lx + w else r
		top = MapList.top_y
		bottom = card.y + card.h - 12.0
		box = { x: x0, y: top, w: x1 - x0, h: bottom - top }
		map = if (left) { x: x0 + inset, y: top + inset, w: x1 - x0 - w - inset, h: bottom - top - 2.0 * inset } else { x: lx + w + 1.0, y: top + inset, w: x1 - lx - w - 1.0 - inset, h: bottom - top - 2.0 * inset }
		rule_x = if (left) lx else lx + w
		{ box, list: { x: lx, y: top, w, h: bottom - top }, map, rule: { x: rule_x, y: top + 1.0, w: 1.0, h: bottom - top - 2.0 }, side: if (left) Left else Right }
	}

	# Above the list: the card spans the map card from its left plus 12 to
	# the content's right edge, and from under the chip row to the map
	# card's bottom less 12; the list takes the card's width and its bottom
	# above_rows rows' height, the rule stands over the list, and the map
	# fills the rest, `inset` inside the card's outer edges.
	above_of : Geo.Rect, F32, U64 -> Panel
	above_of = |card, ww, places| {
		x0 = card.x + 12.0
		x1 = Theme.right_edge(ww)
		top = MapList.top_y
		h = panel_h(card)
		lh = list_h(above_rows(h, places))
		rule_y = top + h - lh - 1.0
		{
			box: { x: x0, y: top, w: x1 - x0, h },
			list: { x: x0, y: rule_y + 1.0, w: x1 - x0, h: lh },
			map: { x: x0 + inset, y: top + inset, w: x1 - x0 - 2.0 * inset, h: rule_y - top - inset },
			rule: { x: x0 + 1.0, y: rule_y, w: x1 - x0 - 2.0, h: 1.0 },
			side: Top,
		}
	}

	# whether the picker's views were fitted to a map of this rectangle's
	# size; a panel that changes shape fits them afresh
	fits : StateMap.Picker, Geo.Rect -> Bool
	fits = |pk, r| pk.fitted and (pk.fit_to.w - r.w).abs() < 0.5 and (pk.fit_to.h - r.h).abs() < 0.5

	# ── the places as the map reads them ───────────────────────────────────
	# Every place the list's matches keep, in the matches' order, and the
	# places they leave out.
	spots : Ui.Model, List(MapList.Match) -> List(PlaceMap.Spot)
	spots = |model, found| {
		s = seam_of(model)
		List.keep_oks(
			List.map_with_index(found, |m, i| { m, i }),
			|x| (List.get(model.map.data.places, x.m.place)).map_ok(|p| { place: x.m.place, at: PlaceMap.across(s, pt(p.anchor)), n: p.count, order: x.i }),
		)
	}

	left_out : Ui.Model, List(MapList.Match) -> List(PlaceMap.Pt)
	left_out = |model, found| {
		s = seam_of(model)
		List.keep_oks(
			List.map_with_index(model.map.data.places, |p, i| { p, i }),
			|x| if (List.any(found, |m| m.place == x.i)) Err(Kept) else Ok(PlaceMap.across(s, pt(x.p.anchor))),
		)
	}

	# a point of the map as PlaceMap reads it
	pt : Geo.Pt -> PlaceMap.Pt
	pt = |q| { x: q.x, y: q.y }

	# the seam the places are carried across (PlaceMap.seam), and a place's
	# point as the map draws it
	seam_of : Ui.Model -> Try(F32, [Unwrapped])
	seam_of = |model| PlaceMap.seam(List.map(model.map.data.places, |p| p.anchor.x))

	placed : Ui.Model, Geo.Pt -> PlaceMap.Pt
	placed = |model, q| PlaceMap.across(seam_of(model), pt(q))

	# the origin's projected height, which the ground's stretch reads
	oy : Ui.Model -> F64
	oy = |model| model.map.data.origin.y

	# the camera that fits every place the matches keep
	fit : Ui.Model, List(MapList.Match), Geo.Rect -> Geo.Cam
	fit = |model, found, r| PlaceMap.fit(spots(model, found), oy(model), r)

	# ── the camera this frame ──────────────────────────────────────────────
	# Frame's ticks run at sixty to the second.
	ms_since : U64, U64 -> F32
	ms_since = |tick, at| U64.to_f32(tick - U64.min(tick, at)) * 1000.0 / 60.0

	# how far the opening of a place has gone, 0 to 1, while one opens
	leave_t : StateMap.Picker, U64 -> Try(F32, [Staying])
	leave_t = |pk, tick|
		match pk.leaving {
			Leaving(l) => Ok(F32.min(1.0, ms_since(tick, l.at) / PlaceMap.leave_ms))
			Staying => Err(Staying)
		}

	# whether the map is moving: a move between views, or a place opening
	moving : StateMap.Picker, U64 -> Bool
	moving = |pk, tick| leave_t(pk, tick).is_ok() or (pk.ms > 0.0 and ms_since(tick, pk.at) < pk.ms)

	# The camera on screen: part way through a move or the opening of a
	# place, else the view at rest.
	cam_at : Ui.Model, StateMap.Picker, Geo.Rect, U64 -> Geo.Cam
	cam_at = |model, pk, r, tick|
		match pk.leaving {
			Leaving(l) =>
				match List.get(model.map.data.places, l.place) {
					Ok(p) => PlaceMap.leaving(l.from, r, placed(model, p.anchor), PlaceMap.leave_mpp(placed(model, p.anchor), oy(model), r), F32.min(1.0, ms_since(tick, l.at) / PlaceMap.leave_ms))
					Err(_) => pk.views.view
				}
			Staying => if (pk.ms > 0.0 and ms_since(tick, pk.at) < pk.ms) PlaceMap.tween(pk.from, pk.views.view, ms_since(tick, pk.at) / pk.ms) else pk.views.view
		}

	# the panel's opacity this frame: whole, fading as a place opens
	alpha : Ui.Model -> F32
	alpha = |model|
		match leave_t(model.map.list.picker, model.tick) {
			Ok(t) => PlaceMap.panel_alpha(t)
			Err(_) => 1.0
		}

	# A move from the camera on screen to a new view, `ms` long, or at once
	# while the window runs still.
	moved_to : Ui.Model, StateMap.Picker, Geo.Rect, U64, PlaceMap.Views, F32 -> StateMap.Picker
	moved_to = |model, pk, r, tick, views, ms| {
		now = cam_at(model, pk, r, tick)
		{ ..pk, views, from: now, at: tick, ms: if (model.still) 0.0 else ms }
	}

	# ── the street map under the dots ──────────────────────────────────────
	# The map reads the tiles one zoom coarser than the map card would at
	# its scale (Tiles.zoom_for): a map that draws only water reads as well
	# from them at a fraction of their weight. A view that would need more
	# than max_cells tiles takes a coarser zoom still.
	coarser : U64
	coarser = 1

	max_cells : U64
	max_cells = 16

	zoom_of : F32 -> U64
	zoom_of = |mpp| {
		z = Tiles.zoom_for(mpp)
		if (z > coarser) z - coarser else 0
	}

	cells : Geo.Cam, Geo.Rect, { x : F64, y : F64 } -> List(Tiles.Cell)
	cells = |c, r, origin| {
		var $z = zoom_of(c.mpp)
		var $out = Tiles.cover(c, r, origin, $z)
		while List.len($out) > max_cells and $z > 0 {
			$z = $z - 1
			$out = Tiles.cover(c, r, origin, $z)
		}
		$out
	}

	# the tiles the open map wants, each once, by the view at rest: none
	# while it moves, a place opens or the wheel has yet to rest, so no tile
	# is asked for at a zoom the map only passes through
	wanted : Ui.Model, Panel, U64 -> List(Tiles.Key)
	wanted = |model, p, tick| {
		pk = model.map.list.picker
		if !(fits(pk, p.map)) or moving(pk, tick) or !(Notch.settled(pk.swipe, tick)) {
			[]
		} else {
			List.fold(cells(pk.views.view, p.map, model.map.data.origin), [], |acc, c| if (List.contains(acc, c.key)) acc else List.append(acc, c.key))
		}
	}

	# Every tile the view shows, its own or, until that lands, its nearest
	# drawn ancestor's, each once, coarsest first so a sharper tile draws
	# over a stand-in; only the water's fills, the land being the card
	# under them.
	draw_water! : Ui.Model, Draw.Frame, Panel, Geo.Cam, F32 => {}
	draw_water! = |model, frame, p, c, a| {
		o = model.map.data.origin
		shown = List.keep_oks(cells(c, p.map, o), |cell| Tiles.shown(model.map.tiles, cell))
		once = List.fold(shown, [], |acc, s| if (List.any(acc, |x| x.z == s.z and x.col == s.col and x.row == s.row)) acc else List.append(acc, s))
		ordered = List.sort_with(once, |x, y| if (x.z < y.z) Before else if (x.z > y.z) After else Same)
		water = Marks.faded(Theme.water_fill_c, a)
		List.for_each!(
			ordered,
			|s| {
				at = Tiles.place(c, p.map, o, s.z, s.col, s.row)
				to = |q| { x: at.x + q.x * at.k, y: at.y + q.y * at.k }
				Marks.draw!(frame, List.join(List.map(List.keep_if(s.tile.fills, |f| f.kind == Mvt.water_fill), |f| Marks.mesh(List.map(f.tris, to), water))))
			},
		)
	}

	# ── what the map draws ─────────────────────────────────────────────────
	# This frame's groups, the labels that keep clear of them, the boxes of
	# the counts inside the groups, where the left-out places stand, and
	# the groups holding the highlighted and the open place.
	Look : { groups : List(PlaceMap.Group), labels : List(PlaceMap.Label), counts : List({ text : Str, box : Labels.Rect }), dim : List(PlaceMap.Pt), hi : Try(U64, [None]), open : Try(U64, [None]) }

	count_size : F32
	count_size = 11.0

	label_size : F32
	label_size = 12.0

	look : Ui.Model, Scene.Measure, Panel, Geo.Cam, List(MapList.Match) -> Look
	look = |model, measure, p, c, found| {
		r = p.map
		gs = PlaceMap.groups(c, r, spots(model, found))
		index = |place| List.find_first_index(gs, |g| List.contains(g.members, place)).map_err(|_| None)
		hi = match leaving_place(model) {
			Ok(pl) => index(pl)
			Err(_) => index(model.map.list.hi)
		}
		open = index(model.map.place)
		counts = List.keep_oks(
			gs,
			|g|
				if List.len(g.members) < 2 {
					Err(Lone)
				} else {
					t = U64.to_str(List.len(g.members))
					w = measure(t, count_size, Data)
					b = { x: g.x - w / 2.0, y: g.y - count_size / 2.0, w, h: count_size }
					if (Labels.inside(b, r)) Ok({ text: t, box: b }) else Err(Off)
				},
		)
		names = MapPlaces.full_names(model.map.data.places, model.map.names)
		text_of = |g| {
			lead = (List.get(names, g.lead)) ?? ""
			k = List.len(g.members)
			if (k > 1) "${lead} +${U64.to_str(k - 1)}" else lead
		}
		must = List.keep_oks([hi, open], |x| x)
		labels = PlaceMap.labels({ groups: gs, rect: r, must, text_of, measure: |t| measure(t, label_size, Data), counts: List.map(counts, |x| x.box) })
		dim = List.map(left_out(model, found), |q| PlaceMap.to_screen(c, r, q))
		{ groups: gs, labels, counts, dim, hi, open }
	}

	leaving_place : Ui.Model -> Try(U64, [Staying])
	leaving_place = |model|
		match model.map.list.picker.leaving {
			Leaving(l) => Ok(l.place)
			Staying => Err(Staying)
		}

	# shapes at a share of their opacity, as the panel fades while a place
	# opens
	fade_shapes : List(Marks.Shape), F32 -> List(Marks.Shape)
	fade_shapes = Marks.fade

	# the dots' fill and edge: the volume ramp's third step, which means how
	# much was done; a left-out place's small dot; the rings
	dot_c : Color.Rgba
	dot_c = (List.get(Theme.volume_ramp, 2)) ?? Theme.ctl_c

	dim_r : F32
	dim_r = 3.0

	edge_w : F32
	edge_w = 1.2

	open_w : F32
	open_w = 2.0

	hi_w : F32
	hi_w = 1.5

	ring_gap : F32
	ring_gap = 3.0

	centre_r : F32
	centre_r = 2.5

	# The card and the map's ground, under the street map's water.
	under : Panel, F32 -> List(Marks.Shape)
	under = |p, a| fade_shapes(List.concat(Marks.edged(p.box, 1.0, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line), Color.with_alpha(Theme.card, Theme.a_card_over)), Marks.block(p.map, Theme.card)), a)

	# Over the water, inside the map: the left-out places' small dots, the
	# groups largest first, the open group's ring, the highlighted group's
	# ring and, on a lone place, its centre; then the labels' plates.
	over : Look, F32 -> List(Marks.Shape)
	over = |lk, a| {
		dims = List.join(List.map(lk.dim, |q| Marks.disc({ x: q.x, y: q.y }, dim_r, Color.with_alpha(dot_c, Theme.a_place_out))))
		sized = List.sort_with(lk.groups, |x, y| if (x.r > y.r) Before else if (x.r < y.r) After else Same)
		dots = List.join(List.map(sized, |g| List.concat(Marks.disc({ x: g.x, y: g.y }, g.r, Color.with_alpha(dot_c, Theme.a_place)), Marks.circle_band({ x: g.x, y: g.y }, g.r - edge_w / 2.0, edge_w, dot_c))))
		at = |i| List.get(lk.groups, i)
		open_ring = match lk.open {
			Ok(i) => (at(i)).map_ok(|g| Marks.circle_band({ x: g.x, y: g.y }, g.r + ring_gap, open_w, Theme.ink)) ?? []
			Err(_) => []
		}
		hi_ring = match lk.hi {
			Ok(i) if lk.hi != lk.open => (at(i)).map_ok(|g| Marks.circle_band({ x: g.x, y: g.y }, g.r + ring_gap, hi_w, Theme.ink_muted)) ?? []
			_ => []
		}
		centre = match lk.hi {
			Ok(i) => (at(i)).map_ok(|g| if (List.len(g.members) == 1) Marks.disc({ x: g.x, y: g.y }, centre_r, Theme.ink) else []) ?? []
			Err(_) => []
		}
		plates = List.join(List.map(lk.labels, |l| Marks.round(l.box, Theme.plate_r, Color.with_alpha(Theme.card, Theme.a_backing))))
		fade_shapes(List.join([dims, dots, open_ring, hi_ring, centre, plates]), a)
	}

	# the rule between the list and the map
	rule : Panel, F32 -> List(Marks.Shape)
	rule = |p, a| fade_shapes(Marks.block(p.rule, Color.with_alpha(Theme.ink_faint, Theme.a_grid)), a)

	# The map's words, held to the map: each label on its plate, in the ink
	# for the highlighted and open places and the muted ink for the rest,
	# and each group's count of places at its centre.
	texts : Scene.Measure, Look, Labels.Rect, F32 -> List(Labels.Label(Scene.Item))
	texts = |measure, lk, region, a| {
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, region)
		named = List.map(lk.labels, |l| fix(Scene.data(l.text, label_size, Marks.faded(if (l.must) Theme.ink else Theme.ink_muted, a)), l.box.x + PlaceMap.plate_pad, l.box.y + (PlaceMap.plate_h - label_size) / 2.0, Left))
		counted = List.map(lk.counts, |c| fix(Scene.data(c.text, count_size, Marks.faded(Theme.ink, a)), c.box.x, c.box.y, Left))
		List.concat(named, counted)
	}

	# texts at a share of their opacity
	fade_texts : List(Labels.Label(Scene.Item)), F32 -> List(Labels.Label(Scene.Item))
	fade_texts = |ls, a| if (a >= 1.0) ls else List.map(ls, |l| { ..l, item: { ..l.item, color: Marks.faded(l.item.color, a) } })

	# The place a point on the map picks, and whether it stands alone or
	# in a group: the group's first member in the list's order.
	Hit : [Lone(U64), Group(List(U64)), Sea]

	hit_at : Look, F32, F32 -> Hit
	hit_at = |lk, x, y|
		match PlaceMap.hit(lk.groups, x, y) {
			Ok(g) => if (List.len(g.members) == 1) Lone((List.first(g.members)) ?? 0) else Group(g.members)
			Err(_) => Sea
		}
}

# At the window's 1333 points across with the list hung from x 949, the
# map takes the map card's wider left side, 901 points less its insets and
# the rule; with the list at the left the map takes the right; the panel
# runs from under the chip row to the map card's bottom less 12.
expect {
	card = { x: 36.0, y: 96.0, w: 1261.0, h: 520.0 }
	p = MapPicker.panel_of(card, 1333.0, 949.0)
	q = MapPicker.panel_of(card, 1333.0, 200.0)
	p.side == Left and p.box.x == 48.0 and p.box.x + p.box.w == 949.0 + 344.0 and (p.map.w - (901.0 - MapPicker.inset)).abs() < 0.01 and p.rule.x == 949.0 and p.list == { x: 949.0, y: MapList.top_y, w: 344.0, h: p.box.h }
		and p.box.y == MapList.top_y and p.box.y + p.box.h == card.y + card.h - 12.0 and p.map.y == p.box.y + MapPicker.inset
		and q.side == Right and q.rule.x == 200.0 + 344.0 and q.box.x == 200.0 and q.box.x + q.box.w == Theme.right_edge(1333.0) and q.map.x > 200.0 + 344.0 and q.map.x + q.map.w == Theme.right_edge(1333.0) - MapPicker.inset
}

# The map stands beside the list on a Full view at any height; narrower,
# above it exactly where the panel holds a map map_least tall over
# min_rows rows, the rule and the inset, and a point less leaves the list
# alone.
expect {
	card_of = |h| { x: 36.0, y: 96.0, w: 428.0, h: h + 12.0 + MapList.top_y - 96.0 }
	least = MapPicker.list_h(MapPicker.min_rows) + 1.0 + MapPicker.inset + MapPicker.map_least
	MapPicker.arranged(card_of(least), 500.0) == Above and MapPicker.arranged(card_of(least - 1.0), 500.0) == Alone
		and MapPicker.arranged(card_of(least), 700.0) == Above and MapPicker.arranged(card_of(least - 1.0), 700.0) == Alone
		and MapPicker.arranged(card_of(least - 1.0), Theme.full_w) == Beside and MapPicker.arranged(card_of(100.0), 1333.0) == Beside
		and MapPicker.panel(card_of(least - 1.0), 500.0, 36.0, 20) == Err(Alone)
}

# Above the list, the map runs from the card's top inset down to the
# rule, the rule stands on the list's top, and the list ends at the card's
# bottom. In a panel 412 tall the list keeps four rows of twenty places
# and three for two; in one 678 tall, as many as fill its lower half of
# twenty, five of five, and still three for two; the map takes what the
# list leaves, and is never shorter than map_least wherever the
# arrangement puts it above.
expect {
	card_of = |h| { x: 36.0, y: 96.0, w: 428.0, h: h + 12.0 + MapList.top_y - 96.0 }
	ok = |p, h| p.side == Top and p.box.h == h and p.map.y == p.box.y + MapPicker.inset and p.map.y + p.map.h == p.rule.y and p.rule.y + 1.0 == p.list.y
		and p.list.y + p.list.h == p.box.y + p.box.h and p.list.w == p.box.w and p.map.w == p.box.w - 2.0 * MapPicker.inset and p.map.h >= MapPicker.map_least
	rows = |p| MapList.rows_fit(p.list.h, 20)
	a2 = MapPicker.above_of(card_of(412.0), 500.0, 2)
	a20 = MapPicker.above_of(card_of(412.0), 500.0, 20)
	b2 = MapPicker.above_of(card_of(678.0), 745.0, 2)
	b5 = MapPicker.above_of(card_of(678.0), 745.0, 5)
	b20 = MapPicker.above_of(card_of(678.0), 745.0, 20)
	ok(a2, 412.0) and ok(a20, 412.0) and ok(b2, 678.0) and ok(b5, 678.0) and ok(b20, 678.0)
		and rows(a2) == 3 and rows(a20) == 4 and rows(b2) == 3 and rows(b5) == 5 and rows(b20) == 9 and a2.map.h > a20.map.h and b2.map.h > b5.map.h and b5.map.h > b20.map.h
		and a20.box.x == 48.0 and a20.box.x + a20.box.w == Theme.right_edge(500.0)
		and List.all(List.map_with_index(List.repeat({}, 60), |_, k| U64.to_f32(k) * 10.0 + 300.0), |h| MapPicker.arranged(card_of(h), 700.0) == Alone or List.all([2, 7, 20], |n| (MapPicker.above_of(card_of(h), 700.0, n)).map.h >= MapPicker.map_least))
}

# The map reads one zoom coarser than the map card would at its scale,
# and never below zoom 0.
expect MapPicker.zoom_of(1.0) == Tiles.zoom_for(1.0) - 1 and MapPicker.zoom_of(40000.0) == (if (Tiles.zoom_for(40000.0) > 0) Tiles.zoom_for(40000.0) - 1 else 0) and MapPicker.zoom_of(200000.0) == 0

# A move takes its time and then rests; a still window lands at once.
expect {
	pk = { ..StateMap.picker_closed, fitted: Bool.True, ms: 260.0, at: 60 }
	MapPicker.moving(pk, 70) and !(MapPicker.moving(pk, 60 + 16)) and !(MapPicker.moving({ ..pk, ms: 0.0 }, 61)) and MapPicker.ms_since(90, 60) == 500.0
}
