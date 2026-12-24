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
	# The map of the athlete's own places beside the list of places, on a
	# Full view: one card holds the list in its stage-one place and a map
	# on the wider side of the map card, one selection between the two.
	# PlaceMap holds its geometry, UpdateList steps it and Map draws it;
	# this module lays the panel out and builds what it draws. The map
	# draws the street map's water alone, from the same tiles, cache and
	# budget as the map card, at one zoom coarser than the map card would
	# read for its scale, and the places as dots that merge into groups
	# where they would overlap.

	# ── the panel ──────────────────────────────────────────────────────────
	# The map shows on a Full view only; narrower, the list is the list
	# alone.
	shows : Ui.Model -> Bool
	shows = |model| Theme.width(model.win.w) == Full

	# The panel: its card, the list's column, the map's rectangle and the
	# rule between the two. The list keeps its own left edge (MapList.left_of)
	# and width; the map takes the wider side of the map card: at the left
	# when the list's centre lies right of the middle of the span from the
	# map card's left plus 12 to the content's right edge, else at the
	# right. The card runs from under the chip row to the map card's bottom
	# less 12, and the map stands `inset` inside its outer edges, clear of
	# the card's rounded corners and its outline.
	Panel : { box : Labels.Rect, list_x : F32, map : Geo.Rect, rule_x : F32, map_left : Bool }

	inset : F32
	inset = 2.0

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
		{ box, list_x: lx, map, rule_x: if (left) lx else lx + w, map_left: left }
	}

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
		if !(pk.fitted) or moving(pk, tick) or !(Notch.settled(pk.swipe, tick)) {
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
		water = faded(Theme.water_fill_c, a)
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

	# a colour at a share of its opacity
	faded : Color.Rgba, F32 -> Color.Rgba
	faded = |col, a| if (a >= 1.0) col else Color.with_alpha(col, Marks.opacity(U8.to_f32(col.a) * a))

	# shapes at a share of their opacity, as the panel fades while a place
	# opens
	fade_shapes : List(Marks.Shape), F32 -> List(Marks.Shape)
	fade_shapes = |shapes, a|
		if a >= 1.0 {
			shapes
		} else {
			List.map(
				shapes,
				|s|
					match s {
						Tris(t) => Tris({ ..t, color: faded(t.color, a) })
					},
			)
		}

	# the dots' fill and edge: the volume ramp's third step, which means how
	# much was done; a left-out place's small dot; the rings
	dot_c : Color.Rgba
	dot_c = (List.get(Theme.volume_ramp, 2)) ?? Theme.ctl_c

	a_dot : U8
	a_dot = 107

	a_dim : U8
	a_dim = 46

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

	a_plate : U8
	a_plate = 224

	# The card and the map's ground, under the street map's water.
	under : Panel, F32 -> List(Marks.Shape)
	under = |p, a| fade_shapes(List.concat(Marks.edged(p.box, 1.0, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line), Color.with_alpha(Theme.card, Theme.a_card_over)), Marks.block(p.map, Theme.card)), a)

	# Over the water, inside the map: the left-out places' small dots, the
	# groups largest first, the open group's ring, the highlighted group's
	# ring and, on a lone place, its centre; then the labels' plates.
	over : Look, F32 -> List(Marks.Shape)
	over = |lk, a| {
		dims = List.join(List.map(lk.dim, |q| Marks.disc({ x: q.x, y: q.y }, dim_r, Color.with_alpha(dot_c, a_dim))))
		sized = List.sort_with(lk.groups, |x, y| if (x.r > y.r) Before else if (x.r < y.r) After else Same)
		dots = List.join(List.map(sized, |g| List.concat(Marks.disc({ x: g.x, y: g.y }, g.r, Color.with_alpha(dot_c, a_dot)), Marks.circle_band({ x: g.x, y: g.y }, g.r - edge_w / 2.0, edge_w, dot_c))))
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
		plates = List.join(List.map(lk.labels, |l| Marks.round(l.box, Theme.plate_r, Color.with_alpha(Theme.card, a_plate))))
		fade_shapes(List.join([dims, dots, open_ring, hi_ring, centre, plates]), a)
	}

	# the rule between the list and the map
	rule : Panel, F32 -> List(Marks.Shape)
	rule = |p, a| fade_shapes(Marks.block({ x: p.rule_x, y: p.box.y + 1.0, w: 1.0, h: p.box.h - 2.0 }, Color.with_alpha(Theme.ink_faint, Theme.a_grid)), a)

	# The map's words, held to the map: each label on its plate, in the ink
	# for the highlighted and open places and the muted ink for the rest,
	# and each group's count of places at its centre.
	texts : Scene.Measure, Look, Labels.Rect, F32 -> List(Labels.Label(Scene.Item))
	texts = |measure, lk, region, a| {
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, region)
		named = List.map(lk.labels, |l| fix(Scene.data(l.text, label_size, faded(if (l.must) Theme.ink else Theme.ink_muted, a)), l.box.x + PlaceMap.plate_pad, l.box.y + (PlaceMap.plate_h - label_size) / 2.0, Left))
		counted = List.map(lk.counts, |c| fix(Scene.data(c.text, count_size, faded(Theme.ink, a)), c.box.x, c.box.y, Left))
		List.concat(named, counted)
	}

	# texts at a share of their opacity
	fade_texts : List(Labels.Label(Scene.Item)), F32 -> List(Labels.Label(Scene.Item))
	fade_texts = |ls, a| if (a >= 1.0) ls else List.map(ls, |l| { ..l, item: { ..l.item, color: faded(l.item.color, a) } })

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
	p.map_left and p.box.x == 48.0 and p.box.x + p.box.w == 949.0 + 344.0 and (p.map.w - (901.0 - MapPicker.inset)).abs() < 0.01 and p.rule_x == 949.0
		and p.box.y == MapList.top_y and p.box.y + p.box.h == card.y + card.h - 12.0 and p.map.y == p.box.y + MapPicker.inset
		and !(q.map_left) and q.box.x == 200.0 and q.box.x + q.box.w == Theme.right_edge(1333.0) and q.map.x > 200.0 + 344.0 and q.map.x + q.map.w == Theme.right_edge(1333.0) - MapPicker.inset
}

# The map reads one zoom coarser than the map card would at its scale,
# and never below zoom 0.
expect MapPicker.zoom_of(1.0) == Tiles.zoom_for(1.0) - 1 and MapPicker.zoom_of(40000.0) == (if (Tiles.zoom_for(40000.0) > 0) Tiles.zoom_for(40000.0) - 1 else 0) and MapPicker.zoom_of(200000.0) == 0

# A move takes its time and then rests; a still window lands at once.
expect {
	pk = { ..StateMap.picker_closed, fitted: Bool.True, ms: 260.0, at: 60 }
	MapPicker.moving(pk, 70) and !(MapPicker.moving(pk, 60 + 16)) and !(MapPicker.moving({ ..pk, ms: 0.0 }, 61)) and MapPicker.ms_since(90, 60) == 500.0
}
