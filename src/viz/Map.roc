import rr.Camera
import rr.Color
import rr.Draw
import core.Fmt
import core.Say
import core.Sports
import core.Units
import map.Geo
import map.Mvt
import map.Tiles
import Chart
import Chrome
import Db
import Glyphs
import Labels
import MapList
import MapNames
import MapPicker
import MapPlaces
import Marks
import Motion
import NavIcons
import Pane
import PlaceMap
import Scene
import Segmented
import StateMap
import Theme
import Ui
import Wrap

Map :: [].{
	# The map view: every GPS session drawn over the street map, in Web
	# Mercator, north up. Drag pans, the wheel or a trackpad's two-finger
	# swipe zooms at the cursor by its size (UpdateMap.wheel_step), `+` and
	# `-` zoom a notch at the centre, and `0` returns to the opening view
	# (Geo.opening). The street map is OpenFreeMap's vector tiles of
	# OpenStreetMap's data in the OpenMapTiles schema, fetched as the view
	# needs them and cached (Tiles). The view shows no attribution of them.

	# The tab's three modes share its pill and switch by chips in the
	# header, as the day tab's do: routes (view 10) draws every route in the
	# accent, heat (11) the passes summed and tone-mapped so the roads used
	# most glow hottest, and play (12) every route coloured by its speed with
	# a marker riding each at its own pace. The view ids stay distinct, so a
	# directive or a capture names the mode.
	modes : List({ v : U8, label : Str })
	modes = [{ v: 10, label: "routes" }, { v: 11, label: "heat" }, { v: 12, label: "play" }]

	is_map : U8 -> Bool
	is_map = |v| v == 10 or v == 11 or v == 12

	# the pill a view lights: every mode lights the map pill
	group : U8 -> U8
	group = |v| if (is_map(v)) 10 else v

	# a click on the map's pill keeps the mode on screen; from any other view
	# it opens the routes
	from_pill : U8, U8 -> U8
	from_pill = |pill, current| if (pill == 10 and is_map(current)) current else pill

	# the mode switch ending on the content's right edge in every mode,
	# the mode on screen chosen (Segmented)
	control : U8, F32 -> Segmented.Control
	control = |view, win_w| Segmented.ending(Theme.right_edge(win_w), List.map(modes, |m| m.label), (List.find_first_index(modes, |m| m.v == view)) ?? List.len(modes))

	# the mode a click at (x, y) picks, or -1 when it misses every mode
	mode_at : F32, F32, F32 -> I64
	mode_at = |win_w, x, y|
		match Segmented.hit(control(10, win_w), x, y) {
			Ok(i) => (List.get(modes, i)).map_ok(|m| U8.to_i64(m.v)) ?? -1
			Err(_) => -1
		}

	# where the switch starts; the places' choice row, when the routes
	# gather in two places or more, ends group_gap left of it
	switch_x : F32 -> F32
	switch_x = |win_w| Theme.right_edge(win_w) - Segmented.span(List.map(modes, |m| m.label))

	# where the room for the mode's title ends: group_gap short of the
	# places' row, or of the switch
	title_end : Ui.Model -> F32
	title_end = |model|
		match place_row(model) {
			Ok(r) => (List.first(r.control.segs)).map_ok(|s| s.hit.x) ?? r.more.control.box.x
			Err(_) => switch_x(model.win.w)
		}

	draw_chips! : Ui.Model, Draw.Frame => {}
	draw_chips! = |model, frame| {
		Marks.draw!(frame, Segmented.shapes(control(model.view, model.win.w), model.mouse_x, model.mouse_y))
		match place_row(model) {
			Ok(r) => {
				Marks.draw!(frame, Segmented.shapes(r.control, model.mouse_x, model.mouse_y))
				Marks.draw!(frame, Segmented.shapes(r.more.control, model.mouse_x, model.mouse_y))
				match List.find_first(model.icons, |i| i.name == NavIcons.globe_file) {
					Ok(i) => Marks.icon!(frame, i.tex, globe_box(r.more, Scene.measure_of(model)), more_ink(r.more, Bool.True))
					Err(_) => {}
				}
			}
			Err(_) => {}
		}
	}

	chip_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	chip_texts = |model, measure| {
		modes_texts = Segmented.texts(control(model.view, model.win.w), measure, [])
		match place_row(model) {
			Ok(r) => {
				b = r.more
				more_t = [Scene.fixed(measure, Scene.data(b.label, Segmented.label_size, more_ink(b, Bool.False)), { x: more_label_x(b), y: Theme.chip_top + 4.0, align: Center }, b.control.box)]
				List.join([modes_texts, Segmented.texts(r.control, measure, []), more_t])
			}
			Err(_) => modes_texts
		}
	}

	chip_marks : Ui.Model -> List(Labels.Mark)
	chip_marks = |model|
		match place_row(model) {
			Ok(r) => List.join([Segmented.marks(control(10, model.win.w)), Segmented.marks(r.control), [{ key: "the ${r.more.label} button", box: r.more.control.box }]])
			Err(_) => Segmented.marks(control(10, model.win.w))
		}

	# ── the places ─────────────────────────────────────────────────────────
	# When the routes gather in two places or more (Db.Place), the chip row
	# names each in a choice row of its own (place_row), the open one
	# chosen; a click on a place or N, which steps to the next, opens the
	# map on it, framed as the first place is (Geo.opening), and 0 returns to
	# the first. One place draws no row, and the map opens as it always has.
	#
	# The places as one choice row (Segmented) on the chip row, from x0 to
	# x1, the open place chosen, and chip_px after them the button that
	# opens the list of every place (MapList). Every place reads its whole
	# label while the row holds them all beside the button; else every place
	# its name alone; else the first places by name, the open one kept among
	# them in the last slot shown. The button reads "world map", the map that
	# stands with the list, however many places the row leaves out, so an
	# athlete who has never opened it knows what it opens. Where not even one
	# place fits beside it, the button stands alone, naming the open place,
	# cut with three dots to the room. The button is a chip for its label
	# widened by Lucide's globe before it and its gap (globe_w), and it is
	# filled while the list is open.
	PlaceRow : { control : Segmented.Control, shown : List(U64), more : More, end : F32 }

	# the button's label beside the places
	world_label : Str
	world_label = "world map"

	# the row's button: its control, its label, and whether it stands alone,
	# naming the open place
	More : { control : Segmented.Control, label : Str, single : Bool }

	# Lucide's globe at 13 points and the 5 points after it
	globe_w : F32
	globe_w = 18.0

	globe_side : F32
	globe_side = 13.0

	# the button's label, centred in the room right of its globe
	more_label_x : More -> F32
	more_label_x = |b|
		match List.first(b.control.segs) {
			Ok(s) => s.box.x + (s.box.w + globe_w) / 2.0
			Err(_) => b.control.box.x
		}

	# the globe, its gap before the label's start, centred on the row
	globe_box : More, Scene.Measure -> Labels.Rect
	globe_box = |b, measure| {
		x = more_label_x(b) - measure(b.label, Segmented.label_size, Data) / 2.0 - globe_w
		{ x, y: Theme.chip_top + (Theme.chip_bottom - Theme.chip_top - globe_side) / 2.0, w: globe_side, h: globe_side }
	}

	# The button's label and its globe wear the muted ink; while the list is
	# open both wear the ink, and the lone button's label always does, since
	# it names the open place.
	more_ink : More, Bool -> Color.Rgba
	more_ink = |b, globe|
		match List.first(b.control.segs) {
			Ok(s) if s.on => Theme.ink
			_ => if (b.single and !globe) Theme.ink else Theme.ink_muted
		}

	row_of : List(Str), List(Str), U64, F32, F32, Bool -> PlaceRow
	row_of = |full, short, open, x0, x1, listing| {
		n = List.len(full)
		room = x1 - x0
		whole = |labels_in| {
			c = Segmented.from(x0, labels_in, open)
			b = Segmented.button(Segmented.end(c) + Theme.chip_px, world_label, globe_w, listing)
			{ control: c, shown: List.map_with_index(labels_in, |_, i| i), more: { control: b, label: world_label, single: Bool.False }, end: Segmented.end(b) }
		}
		beside = Theme.chip_px + Segmented.button_w(world_label, globe_w)
		if Segmented.span(full) + beside <= room {
			whole(full)
		} else if Segmented.span(short) + beside <= room {
			whole(short)
		} else {
			fit_first(short, open, x0, x1, if (n > 0) n - 1 else 0, listing)
		}
	}

	# the first k places that fit beside the button, k counting down
	fit_first : List(Str), U64, F32, F32, U64, Bool -> PlaceRow
	fit_first = |short, open, x0, x1, k, listing| {
		if k == 0 {
			name = cut_bytes((List.get(short, open)) ?? "", x1 - x0)
			b = Segmented.button(x0, name, globe_w, listing)
			{ control: Segmented.from(x0, [], 0), shown: [], more: { control: b, label: name, single: Bool.True }, end: Segmented.end(b) }
		} else {
			shown = if (open < k) List.map_with_index(List.repeat({}, k), |_, i| i) else List.append(List.map_with_index(List.repeat({}, k - 1), |_, i| i), open)
			ls = List.keep_oks(shown, |i| List.get(short, i))
			c = Segmented.from(x0, ls, (List.find_first_index(shown, |i| i == open)) ?? k)
			bx = Segmented.end(c) + Theme.chip_px
			if bx + Segmented.button_w(world_label, globe_w) <= x1 {
				b = Segmented.button(bx, world_label, globe_w, listing)
				{ control: c, shown, more: { control: b, label: world_label, single: Bool.False }, end: Segmented.end(b) }
			} else {
				fit_first(short, open, x0, x1, k - 1, listing)
			}
		}
	}

	# A name cut with three dots to what a lone button `room` wide holds,
	# reckoned as the chip row reckons a label (Theme.chip_char_w a byte).
	cut_bytes : Str, F32 -> Str
	cut_bytes = |s, room| if (Segmented.button_w(s, globe_w) <= room) s else dotted(s, room)

	dotted : Str, F32 -> Str
	dotted = |s, room| {
		shorter = Str.trim_end(Glyphs.shorter(s))
		if (shorter == "") "..." else if (Segmented.button_w("${shorter}...", globe_w) <= room) "${shorter}..." else dotted(shorter, room)
	}

	# the place a click at (x, y) on the row's tabs picks
	row_at : PlaceRow, F32, F32 -> Try(U64, [Miss])
	row_at = |r, x, y|
		match Segmented.hit(r.control, x, y) {
			Ok(i) => (List.get(r.shown, i)).map_err(|_| Miss)
			Err(_) => Err(Miss)
		}

	places_shown : Ui.Model -> Bool
	places_shown = |model| List.len(model.map.data.places) >= 2

	place_row : Ui.Model -> Try(PlaceRow, [OnePlace])
	place_row = |model|
		if places_shown(model) {
			ps = model.map.data.places
			open = if (model.map.place < List.len(ps)) model.map.place else 0
			x1 = switch_x(model.win.w) - Theme.group_gap
			r = row_of(MapPlaces.labels(ps, model.map.names), MapPlaces.names_of(ps, model.map.names), open, Theme.edge_l, x1, model.map.list.open)
			# laid out from the content's left edge, then set to end beside the switch
			dx = x1 - r.end
			Ok({ ..r, control: Segmented.across(r.control, dx), more: { ..r.more, control: Segmented.across(r.more.control, dx) }, end: x1 })
		} else {
			Err(OnePlace)
		}

	# the row's button, while the routes gather in two places or more
	more_of : Ui.Model -> Try(More, [OnePlace])
	more_of = |model| (place_row(model)).map_ok(|r| r.more)

	# whether a click at (x, y) lands on the row's button
	on_more : Ui.Model, F32, F32 -> Bool
	on_more = |model, x, y|
		match more_of(model) {
			Ok(b) => Marks.inside(x, y, b.control.box)
			Err(_) => Bool.False
		}

	# whether the list of places is open on a map view
	list_open : Ui.Model -> Bool
	list_open = |model| is_map(model.view) and model.map.list.open

	# the list as this frame draws it, hung from the button and held above
	# the map card's bottom less 12, or in the panel it shares with the map
	# of the places (MapPicker)
	list_view : Ui.Model, Scene.Measure -> Try(MapList.View, [Closed])
	list_view = |model, measure|
		if list_open(model) {
			r = rect_of(model)
			match picker_panel(model) {
				Ok(p) => MapList.view(model, measure, p.list, Bool.True)
				Err(_) => MapList.view(model, measure, { x: list_left(model), y: MapList.top_y, w: MapList.width_of(model.win.w), h: r.y + r.h - 12.0 - MapList.top_y }, Bool.False)
			}
		} else {
			Err(Closed)
		}

	# the list's left edge: the button's, moved left to fit (MapList.left_of)
	list_left : Ui.Model -> F32
	list_left = |model| {
		bx = match more_of(model) {
			Ok(b) => b.control.box.x
			Err(_) => Theme.edge_l
		}
		MapList.left_of(bx, model.win.w)
	}

	# where the map of the places stands with the list at this window
	# (MapPicker.arranged): beside it, above it, or nowhere
	arrangement : Ui.Model -> MapPicker.Arrangement
	arrangement = |model| MapPicker.arranged(rect_of(model), model.win.w)

	# the panel that would hold the list and the map of the places at this
	# window, open or not, and the panel while the list is open
	panel_at : Ui.Model -> Try(MapPicker.Panel, [NoPanel])
	panel_at = |model| (MapPicker.panel(rect_of(model), model.win.w, list_left(model), List.len(model.map.data.places))).map_err(|_| NoPanel)

	picker_panel : Ui.Model -> Try(MapPicker.Panel, [NoPanel])
	picker_panel = |model| if (list_open(model)) panel_at(model) else Err(NoPanel)

	# the camera the map of the places shows this frame: its own once its
	# views are fitted to a map of this size, else the fit of every place
	# the list keeps
	picker_cam : Ui.Model, MapPicker.Panel, List(MapList.Match) -> Geo.Cam
	picker_cam = |model, p, found| {
		pk = model.map.list.picker
		if (MapPicker.fits(pk, p.map)) MapPicker.cam_at(model, pk, p.map, model.tick) else MapPicker.fit(model, found, p.map)
	}

	# what the map of the places draws this frame
	picker_look : Ui.Model, Scene.Measure, MapPicker.Panel, MapList.View -> MapPicker.Look
	picker_look = |model, measure, p, v| MapPicker.look(model, measure, p, picker_cam(model, p, v.found), v.found)

	# the list's card while it is open, or the panel it shares with the map
	list_box : Ui.Model, Scene.Measure -> Try(Labels.Rect, [Closed])
	list_box = |model, measure|
		match picker_panel(model) {
			Ok(p) => if (list_open(model)) Ok(p.box) else Err(Closed)
			Err(_) => (list_view(model, measure)).map_ok(|v| v.lay.card)
		}

	# the place a click at (x, y) on the row picks, -1 for none
	place_at : Ui.Model, F32, F32 -> I64
	place_at = |model, x, y|
		match place_row(model) {
			Ok(r) =>
				match row_at(r, x, y) {
					Ok(i) => U64.to_i64_wrap(i)
					Err(_) => -1
				}
			Err(_) => -1
		}

	# the place the map is open on, past the first
	away : Ui.Model -> Try(Db.Place, [Home])
	away = |model|
		if model.map.place == 0 or !(places_shown(model)) {
			Err(Home)
		} else {
			(List.get(model.map.data.places, model.map.place)).map_err(|_| Home)
		}

	# the place the focus row names, and every place, each as the row writes
	# it in full; none while one place holds every route or no map mode shows
	focus_place : Ui.Model -> Str
	focus_place = |model|
		if is_map(model.view) and places_shown(model) {
			(List.get(MapPlaces.labels(model.map.data.places, model.map.names), if (away(model).is_ok()) model.map.place else 0)) ?? ""
		} else {
			""
		}

	focus_places : Ui.Model -> Str
	focus_places = |model| if (is_map(model.view) and places_shown(model)) Str.join_with(MapPlaces.labels(model.map.data.places, model.map.names), "\n") else ""

	title_text : U8 -> Str
	title_text = |v|
		if (v == 11) "heat - the roads used most glow hottest"
		else if (v == 12) "playback - every session at once, an hour in ${U64.to_str((F32.round_to_u64_try(3600.0 / Motion.speedup)) ?? 0)} seconds"
		else "routes - every GPS session on the street map"

	# the footer's keys; N, the next place, and /, the list of places, only
	# where there is more than one
	hint_text : U8 -> Str
	hint_text = |v| hint_for(v, Bool.False)

	hint_for : U8, Bool -> Str
	hint_for = |v, many| {
		places = if (many) "N next place   / find place   " else ""
		if (v == 12) "P pause   click session   drag pan   scroll or +/- zoom   0 home   ${places}TAB ${Chrome.tab_word(v)}   U update   S screenshot   Ctrl +/- resize   ESC quit"
		else "click session   drag pan   scroll or +/- zoom   0 home   ${places}TAB ${Chrome.tab_word(v)}   R reload   U update   S screenshot   Ctrl +/- resize   ESC quit"
	}

	# The footer while the list is open: its own keys alone, and with the
	# map the drag, the click into a group and the step out of it. Above the
	# list the footer has less room, and a footer too wide drops keys from
	# its end (Chrome.foot_groups), so there it opens with how a place is
	# picked, a click on its dot or its row, then Escape's step back, each
	# in its shortest words.
	list_hint : Str
	list_hint = "type to find   up/down choose   ENTER open   ESC close   wheel scroll"

	picker_hint : Str
	picker_hint = "type to find   drag to move   click a group to zoom in   ENTER open   ESC zoom out, then close"

	above_hint : Str
	above_hint = "click a place to open   ESC back, then close   click a group to zoom in   drag to move   up/down choose   ENTER open   type to find"

	hint_line : Ui.Model -> Str
	hint_line = |model|
		if list_open(model) {
			match picker_panel(model) {
				Ok(p) => if (p.side == Top) above_hint else picker_hint
				Err(_) => list_hint
			}
		} else {
			hint_for(model.view, places_shown(model))
		}

	# playback's clock as the route time every marker shows: hours and
	# minutes into each session
	# the map's corner note, its play clock and its empty line stand this far
	# inside its corner, as every card's text stands inside its card
	corner_in : F32
	corner_in = Theme.card_pad

	clock_text : F32 -> Str
	clock_text = |secs| {
		m = (F32.round_to_u64_try(F32.div_floor_by(secs, 60.0))) ?? 0
		mm = m % 60
		pad = if (mm < 10) Str.concat("0", U64.to_str(mm)) else U64.to_str(mm)
		"${U64.to_str(m // 60)}:${pad} into each session"
	}

	# the empty map's note, true to why it is empty (Db.RouteGap): nothing
	# synced, routes the next sync fetches, answers that would not read, or
	# sessions that carry no GPS at all. A sync is the U key either way; a
	# fetch the key does not make is the coach's beside a coach agent and a
	# command in a terminal without one (core Say).
	no_routes_text : Db.RouteGap, Bool -> Str
	no_routes_text = |gap, agent|
		match gap {
			NothingSynced => "nothing synced yet - press U to sync, which fetches your sessions and their GPS routes"
			Owed => "routes not fetched yet - press U to sync, which fetches each outdoor session's GPS route"
			Unread => Say.coach_or(agent, "no GPS route could be read - ask the coach to fetch them again", "no GPS route could be read - `stride sync --all` fetches them again (it re-reads your whole Strava history)")
			NoGps => "no GPS routes yet - indoor sessions carry none; an outdoor session recorded with GPS draws here"
		}

	fetching_text : Str
	fetching_text = "fetching the street map from OpenFreeMap..."

	no_base_text : Str
	no_base_text = "no street map here yet - it is fetched from OpenFreeMap once the network answers"

	loading_text : Str
	loading_text = "reading the routes and the street map..."

	# the map has not landed yet: its load is waiting to start or running
	loading : Ui.Model -> Bool
	loading = |model|
		match model.map.load {
			Loaded => Bool.False
			_ => Bool.True
		}

	# the map's rectangle: the panel between the title row and the hint row,
	# starting where every card does and ending on the content's right edge;
	# where the modes' titles take a row of their own under the switch
	# (title_low), the map starts under that row
	rect_of : Ui.Model -> Geo.Rect
	rect_of = |model| rect_at(model.win, title_low(model))

	# the map's rectangle at a window with no places row, as the width alone
	# decides it (title_below)
	rect : { w : F32, h : F32 } -> Geo.Rect
	rect = |win| rect_at(win, title_below(win.w))

	rect_at : { w : F32, h : F32 }, Bool -> Geo.Rect
	rect_at = |win, low| {
		top = 100.0 + (if (low) title_row else 0.0)
		{ x: Theme.edge_l, y: top, w: Theme.right_edge(win.w) - Theme.edge_l, h: win.h - top - 48.0 }
	}

	# A mode's title shares the switch's row from the content's left edge
	# (Theme.edge_l) while the longest of the three modes' titles ends
	# group_gap short of the places' row where one is drawn, else of the
	# switch (title_end), counted at a generous 8.6 per character of its
	# 15-point face so that no face draws it longer than counted. Where it
	# does not, every mode's title takes the row under the switch, at the
	# same size; a title is never dropped for want of room.
	title_low : Ui.Model -> Bool
	title_low = |model| title_below_at(title_end(model))

	title_below : F32 -> Bool
	title_below = |win_w| title_below_at(switch_x(win_w))

	title_below_at : F32 -> Bool
	title_below_at = |x_end| List.any([10, 11, 12], |v| Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title_text(v))) * 8.6 + Theme.group_gap > x_end)

	title_row : F32
	title_row = 26.0

	# The rectangle an opening fits the routes into: the map less the rows
	# its overlays take at its top (the play clock) and its bottom (the key),
	# so no route opens under them.
	fit_rect_of : Ui.Model -> Geo.Rect
	fit_rect_of = |model| inset_fit(rect_of(model))

	fit_rect : { w : F32, h : F32 } -> Geo.Rect
	fit_rect = |win| inset_fit(rect(win))

	inset_fit : Geo.Rect -> Geo.Rect
	inset_fit = |r| { ..r, y: r.y + overlay_row, h: F32.max(0.0, r.h - 2.0 * overlay_row) }

	overlay_row : F32
	overlay_row = 32.0

	# the camera the view shows: part way through a glide (glide_cam), else
	# the camera it rests at (rest_cam)
	cam : Ui.Model -> Geo.Cam
	cam = |model| glide_cam(rest_cam(model), model.map.glide, model.tick)

	# the camera the view rests at: the athlete's own once they have moved
	# it, else the opening Geo.opening picks, which follows the window as it
	# resizes: on every route and their cluster for the first place, and on
	# the open place's routes alone for any other
	rest_cam : Ui.Model -> Geo.Cam
	rest_cam = |model|
		if model.map.moved {
			model.map.cam
		} else {
			match away(model) {
				Ok(p) => Geo.opening(p.box, { box: p.box, anchor: p.anchor }, fit_rect_of(model))
				Err(_) => Geo.opening(model.map.data.fit, model.map.data.focus, fit_rect_of(model))
			}
		}

	# ── the glides ─────────────────────────────────────────────────────────
	# A change of place, 0, + and - move the camera over glide_ms, eased as
	# the map of the places eases its moves (PlaceMap.tween). Between two
	# views near enough that one holds the other's middle, at most
	# slide_zoom apart in scale, the picture slides and scales with the
	# camera as it does under a drag or a swipe, painted again whenever the
	# camera is a notch of the wheel from it and once the camera lands; two
	# notches apart at most, a slide paints at most once on its way. Between
	# any others a slide would cross ground no tile has reached, or paint
	# again and again as it went, so the picture fades into the map's ground
	# over the first half and the picture of the new view fades out of it
	# over the second, painted once at the half.
	glide_ms : F32
	glide_ms = 300.0

	slide_zoom : F32
	slide_zoom = 1.25 * 1.25

	# how far a glide has gone at a tick, 0 to 1; 1 for none
	glide_t : StateMap.Glide, U64 -> F32
	glide_t = |g, tick|
		match g {
			Still => 1.0
			Gliding(m) => if (m.ms <= 0.0) 1.0 else F32.min(1.0, U64.to_f32(tick - U64.min(tick, m.at)) * 1000.0 / 60.0 / m.ms)
		}

	# whether a glide is still moving at a tick
	gliding : StateMap.Glide, U64 -> Bool
	gliding = |g, tick| glide_t(g, tick) < 1.0

	# the camera on screen at a tick, the glide on its way to `rest`
	glide_cam : Geo.Cam, StateMap.Glide, U64 -> Geo.Cam
	glide_cam = |rest, g, tick| {
		t = glide_t(g, tick)
		match g {
			Gliding(m) if t < 1.0 =>
				match m.how {
					Slide => PlaceMap.tween(m.from, rest, t)
					Fade => if (t < 0.5) m.from else rest
				}
			_ => rest
		}
	}

	# whether the picture may be painted at a tick: at rest, or past the
	# half of a fade, where the new view's picture is painted; never part
	# way through a slide, which lays the picture it holds
	glide_rests : StateMap.Glide, U64 -> Bool
	glide_rests = |g, tick| {
		t = glide_t(g, tick)
		match g {
			Gliding(m) if t < 1.0 =>
				match m.how {
					Slide => Bool.False
					Fade => t >= 0.5
				}
			_ => Bool.True
		}
	}

	# the picture's opacity at a tick, falling to nothing at a fade's half
	# and back; whole at rest and through a slide
	glide_alpha : StateMap.Glide, U64 -> F32
	glide_alpha = |g, tick| {
		t = glide_t(g, tick)
		match g {
			Gliding(m) if t < 1.0 =>
				match m.how {
					Slide => 1.0
					Fade => (1.0 - 2.0 * t).abs()
				}
			_ => 1.0
		}
	}

	# How a glide from one camera to another moves in the map's rectangle
	# `r`: a slide while the wider view holds the other's middle and their
	# scales are at most slide_zoom apart, else a fade.
	glide_how : Geo.Cam, Geo.Cam, Geo.Rect -> [Slide, Fade]
	glide_how = |a, b, r| {
		wide = F32.max(a.mpp, b.mpp)
		near = (a.cx - b.cx).abs() <= r.w * wide / 2.0 and (a.cy - b.cy).abs() <= r.h * wide / 2.0
		if (near and wide <= F32.min(a.mpp, b.mpp) * slide_zoom) Slide else Fade
	}

	# how each kind draws, by Mvt.line_kinds' codes: its colour and opacity
	# (the street map's tokens in Theme), its width in logical pixels, and
	# the zooms, in metres per pixel, where it starts to show and where it
	# is fully drawn. Streets and cycleways fade in only once the view is
	# close enough that the grid stops being a grey wash; water, the
	# arterials, the motorways and the routes draw at every zoom. A route
	# draws at the chart line's width in its sport's colour (paint_routes!),
	# so only its zooms are read here.
	Style : { color : Color.Rgba, alpha : U8, width : F32, appear : F32, full : F32 }

	style : U8 -> Style
	style = |kind|
		if (kind == 0) { color: Theme.water_c, alpha: Theme.a_water, width: 1.4, appear: Geo.max_mpp, full: Geo.max_mpp }
		else if (kind == 1) { color: Theme.ink_faint, alpha: Theme.a_street, width: 1.0, appear: 24.0, full: 10.0 }
		else if (kind == 2) { color: Theme.atl_c, alpha: Theme.a_cycleway, width: 1.0, appear: 24.0, full: 10.0 }
		else if (kind == 3) { color: Theme.ink_faint, alpha: Theme.a_arterial, width: 1.6, appear: Geo.max_mpp, full: Geo.max_mpp }
		else if (kind == 4) { color: Theme.ink_muted, alpha: Theme.a_motorway, width: 2.4, appear: Geo.max_mpp, full: Geo.max_mpp }
		else { color: Theme.ink_muted, alpha: Theme.a_route, width: Theme.line_w, appear: Geo.max_mpp, full: Geo.max_mpp }

	# how much of a kind's opacity shows at a zoom: none past where it
	# appears, all of it closer than where it is full, and a straight ramp
	# between
	fade : Style, F32 -> F32
	fade = |s, mpp|
		if mpp >= s.appear and s.appear < Geo.max_mpp {
			0.0
		} else if mpp <= s.full or s.appear <= s.full {
			1.0
		} else {
			(s.appear - mpp) / (s.appear - s.full)
		}

	# past this zoom a line draws from its far list, whose forty-metre
	# spacing is under five pixels
	far_mpp : F32
	far_mpp = 8.0

	# the fills' colours, the street map's own (Theme's water and park
	# fills)
	fill_colour : U8 -> Color.Rgba
	fill_colour = |k| if (k == Mvt.water_fill) Theme.water_fill_c else Theme.park_fill_c

	# the tiles the camera shows, at the zoom its scale needs (Tiles.view)
	cells : Ui.Model, Geo.Cam -> List(Tiles.Cell)
	cells = |model, c| (Tiles.view(c, rect_of(model), model.map.data.origin)).cells

	# The tiles a camera shows, the nearest first: nearest the pointer while
	# it is over the map, else the map's middle, by the distance from each
	# cell's middle on screen, so the ground the athlete looks at is asked
	# for, and drawn, before the edges.
	cells_near : Ui.Model, Geo.Cam -> List(Tiles.Cell)
	cells_near = |model, c| {
		r = rect_of(model)
		at = if (on_map(model, model.mouse_x, model.mouse_y)) { x: model.mouse_x, y: model.mouse_y } else { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }
		apart = |cell| {
			p = Tiles.place(c, r, model.map.data.origin, cell.key.z, cell.col, U64.to_i64_wrap(cell.key.y))
			half = p.k * Mvt.extent_units / 2.0
			dx = p.x + half - at.x
			dy = p.y + half - at.y
			dx * dx + dy * dy
		}
		List.sort_with(cells(model, c), |a, b| if (apart(a) < apart(b)) Before else if (apart(a) > apart(b)) After else Same)
	}

	# whether the map has anything to show, and so any tile to fetch: a
	# route with GPS
	has_data : Ui.Model -> Bool
	has_data = |model| !(List.is_empty(model.map.data.routes))

	# whether any tile of the view, its own or an ancestor's, is drawn
	tiles_shown : Ui.Model, Geo.Cam -> Bool
	tiles_shown = |model, c| List.any(cells(model, c), |cell| Tiles.shown(model.map.tiles, cell).is_ok())

	# whether the view's tiles, and those of the map with the open list of
	# places, have all had their answer (Tiles.settled); a map with nothing
	# to show fetches none and is settled at once
	tiles_settled : Ui.Model -> Bool
	tiles_settled = |model| {
		beside = match picker_panel(model) {
			Ok(p) => Tiles.settled(model.map.tiles, MapPicker.cells(picker_cam(model, p, MapList.matches(model.map.list.query, MapList.entries_of(model))), p.map, model.map.data.origin), model.map.source)
			Err(_) => Bool.True
		}
		!(has_data(model)) or (Tiles.settled(model.map.tiles, cells(model, cam(model)), model.map.source) and beside)
	}

	# whether a tile of the view is still on its way: a task is reading it,
	# or it waits on a source not yet read
	fetching : Ui.Model -> Bool
	fetching = |model|
		has_data(model) and List.any(
			cells(model, cam(model)),
			|cell|
				match List.find_first(model.map.tiles, |s| s.key == cell.key) {
					Err(_) => Bool.True
					Ok(s) =>
						match s.state {
							Fetching => Bool.True
							Waiting =>
								match model.map.source {
									Unreachable(_) => Bool.False
									_ => Bool.True
								}
							_ => Bool.False
						}
				},
		)

	# what the map says of its street map when none of it is on screen:
	# that it is on its way, or, once nothing more is coming, that there is
	# none here yet; nothing while any tile draws, or in playback, whose
	# clock holds that corner
	base_note : Ui.Model -> Str
	base_note = |model|
		if model.view == 12 or tiles_shown(model, cam(model)) {
			""
		} else if fetching(model) {
			fetching_text
		} else {
			no_base_text
		}

	# One tile drawn at its place: its fills, then its lines in kind
	# order, a line faded out at this zoom skipped and a point closer than a
	# pixel to the last one kept adding nothing.
	draw_tile! : Draw.Frame, Mvt.Tile, Tiles.Place, F32 => {}
	draw_tile! = |frame, t, at, mpp| {
		to = |p| { x: at.x + p.x * at.k, y: at.y + p.y * at.k }
		Marks.draw!(frame, List.join(List.map(t.fills, |f| Marks.mesh(List.map(f.tris, to), fill_colour(f.kind)))))
		List.for_each!(
			t.lines,
			|l| {
				s = style(l.kind)
				k = fade(s, mpp)
				if k > 0.0 {
					Marks.street!(frame, Geo.thin(List.map(l.pts, to), 1.0), s.width, Marks.fade_in(s.color, s.alpha, k))
				}
			},
		)
	}

	# a cell's square in the picture's pixels, cut to the map's rectangle,
	# its edges pushed out to whole pixels so that neighbouring squares meet
	# with no gap between them
	cut : Tiles.Place, Geo.Rect, F32 -> Try(Marks.Clip, [Outside])
	cut = |p, r, sc| {
		side = p.k * Mvt.extent_units
		x0 = F32.max(p.x, r.x) * sc
		y0 = F32.max(p.y, r.y) * sc
		x1 = F32.min(p.x + side, r.x + r.w) * sc
		y1 = F32.min(p.y + side, r.y + r.h) * sc
		fx = F32.div_floor_by(x0, 1.0)
		fy = F32.div_floor_by(y0, 1.0)
		if (x1 <= x0 or y1 <= y0) Err(Outside) else Ok({ x: fx, y: fy, width: 0.0 - F32.div_floor_by(0.0 - x1, 1.0) - fx, height: 0.0 - F32.div_floor_by(0.0 - y1, 1.0) - fy })
	}

	# Every cell of the view draws its own tile or, until that lands, its
	# nearest drawn ancestor's scaled up (Tiles.shown). Squared, as in the
	# picture, each is cut to its cell's square, its scissor in the
	# target's pixels at `k` of them to a logical unit, so a coarse
	# stand-in never spills over a neighbour already sharp and the buffer
	# every tile carries past its edge never draws twice. Whole, the view
	# is drawing straight to the frame inside the map's own scissor, which
	# a second scissor would replace rather than narrow, so each tile shown
	# draws once, whole.
	paint_tiles! : Ui.Model, Geo.Cam, [Whole, Squared(F32)], Draw.Frame => {}
	paint_tiles! = |model, c, how, frame| {
		r = rect_of(model)
		o = model.map.data.origin
		shown = List.keep_oks(cells(model, c), |cell| Tiles.shown(model.map.tiles, cell).map_ok(|s| { cell, s }))
		match how {
			Squared(k) =>
				List.for_each!(
					shown,
					|e|
						match cut(Tiles.place(c, r, o, e.cell.key.z, e.cell.col, U64.to_i64_wrap(e.cell.key.y)), r, k) {
							Ok(px) => {
								_ = frame.with_scissor!(
									px,
									|f| {
										draw_tile!(f, e.s.tile, Tiles.place(c, r, o, e.s.z, e.s.col, e.s.row), c.mpp)
										Ok({})
									},
								)
								{}
							}
							Err(_) => {}
						},
				)
			Whole => {
				once = List.fold(shown, [], |acc, e| if (List.any(acc, |x| x.z == e.s.z and x.col == e.s.col and x.row == e.s.row)) acc else List.append(acc, e.s))
				List.for_each!(once, |s| draw_tile!(frame, s.tile, Tiles.place(c, r, o, s.z, s.col, s.row), c.mpp))
			}
		}
	}

	# What each mode paints, straight to the frame when the window holds
	# no picture. The street map goes first, the view's tiles, then the
	# street map's names over them (names), then the routes over both.
	# Routes mode draws the routes in the accent; play draws them in faint
	# ink, each frame colouring the part travelled (trail_series); heat draws none here, its
	# passes being summed into a texture of their own (paint_heat!) and
	# drawn over the picture, unless the window could not build that
	# texture, when it draws them as routes mode does.
	paint! : Ui.Model, Geo.Cam, Draw.Frame => {}
	paint! = |model, c, frame| {
		paint_tiles!(model, c, Whole, frame)
		draw_names!(frame, model, model.ui_scale, model.shift, names(model, c, Scene.measure_of(model)))
		paint_over!(model, c, frame)
	}

	# The picture itself, the same three layers. It is held in the
	# framebuffer's own pixels, which a HiDPI display packs more of into a
	# logical unit than the window's size counts, so its lines and names
	# are drawn as sharp as the text the view draws straight to the screen:
	# `k`, the target's pixels to a logical unit, is the camera's zoom. The
	# tiles and the routes are each drawn under that camera and each name
	# under a camera of its own that turns it about its centre at that
	# zoom, so no camera is opened inside another; the tiles are cut to
	# their cells and the routes to the map's rectangle (clip_px), so the
	# picture holds nothing outside the map. The picture starts
	# transparent and is laid over the map's ground, so a glyph's edge
	# covering a share a of a pixel, blended the usual way, would land in
	# it as its colour times a with alpha a squared and show at a cubed,
	# far dimmer than the same text drawn on the ground. Through the
	# picture's text shader the names are blended with premultiplied alpha
	# instead: each pixel is stored as its colour times a with alpha a over
	# the transparent ground, and blended the usual way over a fill, so a
	# name shows as the window's other text does.
	paint_picture! : Ui.Model, Draw.Frame => {}
	paint_picture! = |model, frame|
		match model.map.rt {
			Target(t) => {
				k = picture_zoom(t.w, model.full.w, model.ui_scale)
				zoom = Camera.default.with_zoom(k) ?? Camera.default
				c = model.map.painted
				_ = frame.with_camera!(zoom, |g| Ok(paint_tiles!(model, c, Squared(k), g)))
				placed = names(model, c, Scene.measure_of(model))
				match t.text {
					Text(shader) => {
						_ = frame.with_blend_mode!(
							AlphaPremultiply,
							|g| g.with_shader!(
								shader,
								|s| {
									draw_names!(s, model, k, 0.0, placed)
									Ok({})
								},
							),
						)
						{}
					}
					NoText => draw_names!(frame, model, k, 0.0, placed)
				}
				_ = frame.with_scissor!(clip_px(rect_of(model), k), |g| g.with_camera!(zoom, |h| Ok(paint_over!(model, c, h))))
				{}
			}
			_ => {}
		}

	# The map's rectangle in a target's pixels at k of them to a logical
	# unit: what the picture and heat's texture are cut to as they are
	# painted, so the map's clip rests on the targets' own scissor, which is
	# measured in the target's pixels, and not on the screen's alone.
	clip_px : Geo.Rect, F32 -> Marks.Clip
	clip_px = |r, k| { x: r.x * k, y: r.y * k, width: r.w * k, height: r.h * k }

	# The picture and heat's texture each hold the whole window, the coach
	# panel's share included, so both are painted and laid back at the
	# whole window's logical size, never the views' share of it: a texture
	# laid into the views' share alone is squeezed across and stretched
	# down, and the route leaves the middle of the map. The picture's
	# pixels to a logical unit are its width over the whole window's
	# logical width, or the UI scale while the window has none.
	picture_zoom : F32, F32, F32 -> F32
	picture_zoom = |target_w, full_w, ui_scale| if (full_w > 0.0) target_w / full_w else ui_scale

	# Where a texture painted at the whole window's size under the camera
	# `painted` is laid back under the camera `c`, the map's rectangle
	# being `r`: its corner where `c` puts the world point the window's
	# corner held, and its size scaled by how far `c` has zoomed since, so
	# every point it holds lands where `c` puts that point. A camera that
	# never painted lays it back unscaled.
	picture_box : { w : F32, h : F32 }, Geo.Rect, Geo.Cam, Geo.Cam -> Geo.Rect
	picture_box = |full, r, painted, c| {
		o = Geo.to_screen(c, r, Geo.to_world(painted, r, 0.0, 0.0))
		s = if (painted.mpp > 0.0 and c.mpp > 0.0) painted.mpp / c.mpp else 1.0
		{ x: o.x, y: o.y, w: full.w * s, h: full.h * s }
	}

	# the coach panel opened, closed or moved its split since the last
	# frame, which hands the views a different share of the window
	refits : Pane.State, Pane.State -> Bool
	refits = |was, now| was.open != now.open or (now.open and (was.split - now.split).abs() > 0.0001)

	# the fragment shader that premultiplies a name's colour by its
	# coverage, scaled by `gain`
	text_frag : Str
	text_frag = Str.join_with(
		[
			"#version 330",
			"in vec2 fragTexCoord;",
			"in vec4 fragColor;",
			"uniform sampler2D texture0;",
			"uniform float gain;",
			"out vec4 finalColor;",
			"void main() {",
			"    vec4 t = texture(texture0, fragTexCoord) * fragColor;",
			"    float a = t.a * gain;",
			"    finalColor = vec4(t.rgb * a, a);",
			"}",
		],
		"\n",
	)

	paint_over! : Ui.Model, Geo.Cam, Draw.Frame => {}
	paint_over! = |model, c, frame| {
		if model.view == 12 {
			paint_routes!(model, c, |_l| Rug, frame)
		} else if model.view != 11 or !(heat_ready(model)) {
			paint_routes!(model, c, route_role, frame)
		}
	}

	# a route means its sport, whose colour it wears
	route_role : Db.MapLine -> Chart.Role
	route_role = |l| Sport(l.session.sport)

	# ── the map's overlays ─────────────────────────────────────────────────
	# Text the view writes over the picture sits on a backing chip, and no
	# place name is drawn under one: in every mode the note in the map's
	# top-left corner, or in playback with no note the clock there, and in
	# heat and playback, while there is a route for it to key, a key in
	# its bottom-left corner: heat's from "fewer passes" through the volume ramp to
	# "more passes", playback's from "slower" through the speed ramp's steps to
	# "faster", so the speed colours read as the speeds they are and borrow
	# no chart meaning. A map with no route draws no key, and its note,
	# with no picture under it, stands bare in the map's card
	# (docs/viz.md, "Boxes").

	chip_pad : F32
	chip_pad = 6.0

	# the note in the map's top-left corner, in its colour: a failed read,
	# a cache that cannot be written, the routes loading, no routes, or the
	# street map's note; none when the corner holds no note
	note : Ui.Model -> Try(Scene.Item, [NoNote])
	note = |model|
		if model.map.data.err != "" {
			Ok(Scene.prose(clip(model.map.data.err), 13.0, Theme.alarm_c))
		} else if model.map.cache_err != "" {
			Ok(Scene.prose(clip(model.map.cache_err), 13.0, Theme.alarm_c))
		} else if loading(model) and List.is_empty(model.map.data.routes) {
			Ok(Scene.prose(loading_text, 13.0, Theme.ink_muted))
		} else if List.is_empty(model.map.data.routes) {
			Ok(Scene.prose(no_routes_text(model.map.data.gap, Chrome.answers(model)), 13.0, Theme.ink_muted))
		} else if base_note(model) != "" {
			Ok(Scene.prose(base_note(model), 13.0, Theme.ink_muted))
		} else {
			Err(NoNote)
		}

	# the text the corner's chip backs: the note, or in playback with no
	# note the clock at the longest it reads, since the clock ticks while
	# the picture holds still
	corner_text : Ui.Model -> Try(Scene.Item, [NoCorner])
	corner_text = |model|
		match note(model) {
			Ok(it) => Ok(it)
			Err(_) => if (model.view == 12) Ok(Scene.data(clock_text(longest(model)), 12.0, Theme.ink_muted)) else Err(NoCorner)
		}

	# The corner's text as the map holds it: whole while it fits between the
	# map's insets, else wrapped by phrase onto as many lines as it needs
	# (Wrap.to_room), as a narrow window beside the coach panel leaves a
	# long note; every word of it stays.
	corner_lines : Ui.Model, Scene.Measure, Scene.Item -> List(Scene.Item)
	corner_lines = |model, measure, it| {
		room = (rect_of(model)).w - 28.0 - chip_pad
		List.map(Wrap.to_room(measure, it.text, it.size, it.face, room), |t| { ..it, text: t })
	}

	# the room from one of the corner's lines to the next
	corner_pitch : Scene.Item -> F32
	corner_pitch = |it| it.size + 4.0

	# the corner's chip, sized to the lines it backs
	corner_chip : Ui.Model, Scene.Measure -> Try(Labels.Rect, [NoCorner])
	corner_chip = |model, measure| {
		r = rect_of(model)
		it = corner_text(model)?
		lines = corner_lines(model, measure, it)
		w = List.fold(lines, 0.0, |a, l| F32.max(a, Scene.width(measure, l)))
		n = U64.to_f32(U64.max(1, List.len(lines)))
		box = { x: r.x + corner_in - chip_pad, y: r.y + corner_in - chip_pad, w: w + 2.0 * chip_pad, h: (n - 1.0) * corner_pitch(it) + it.size + 2.0 + 2.0 * chip_pad }
		if (under_list(model, measure, box)) Err(NoCorner) else Ok(box)
	}

	# whether the open list of places covers part of a box, which then gives
	# way to the list, as the corner's note and a key do
	under_list : Ui.Model, Scene.Measure, Labels.Rect -> Bool
	under_list = |model, measure, b|
		match list_box(model, measure) {
			Ok(l) => Labels.intersects(l, b)
			Err(_) => Bool.False
		}

	# the heat key's swatches along its ramp
	heat_key_n : U64
	heat_key_n = 8

	# A mode's key: first its named swatches, each a colour and its word,
	# then the word at a ramp's low end, the ramp's colours low to high and
	# the word at its high end. Routes names each sport the map draws, by
	# its colour; heat samples the ramp the shader tone-maps through;
	# playback names the faint ink of the part not yet travelled, then the
	# speed ramp's steps, slowest first.
	Key : { items : List({ color : Color.Rgba, word : Str }), lo : Str, steps : List(Color.Rgba), hi : Str }

	key_of : Ui.Model -> Try(Key, [NoKey])
	key_of = |model|
		if List.is_empty(model.map.data.routes) {
			Err(NoKey)
		} else if model.view == 11 {
			Ok({ items: [], lo: "fewer passes", steps: List.map_with_index(List.repeat(0, heat_key_n), |_z, i| Motion.heat_rgba(U64.to_f32(i) / U64.to_f32(heat_key_n - 1))), hi: "more passes" })
		} else if model.view == 12 {
			Ok({ items: [{ color: Chart.color(Rug), word: ahead_text }], lo: "slower", steps: List.map_with_index(Theme.speed_ramp, |_c, i| Chart.color(Speed(i))), hi: "faster" })
		} else {
			Ok({ items: sport_items(model.map.data.routes), lo: "", steps: [], hi: "" })
		}

	# the part of a route playback has not reached yet, as its key names it
	ahead_text : Str
	ahead_text = "still ahead"

	# one key item a colour the routes wear, in the order the routes first
	# wear it, named by the first sport that wears it
	sport_items : List(Db.MapLine) -> List({ color : Color.Rgba, word : Str })
	sport_items = |routes|
		List.fold(
			routes,
			[],
			|acc, l| {
				c = Chart.color(route_role(l))
				if (List.any(acc, |i| i.color == c)) acc else List.append(acc, { color: c, word: Sports.plain_name(Sports.canonical(l.session.sport)) })
			},
		)

	# the key's chip in the map's bottom-left corner: its named swatches and
	# their words, then its ramp's low word, swatches and high word, on one
	# row; named swatches that would run past the map's right edge are left
	# out, the ramp kept whole
	key_chip : Ui.Model, Scene.Measure -> Try({ box : Labels.Rect, items : List({ swatch : Labels.Rect, word_x : F32, word : Str, color : Color.Rgba }), lo_x : F32, run : List(Labels.Rect), hi_x : F32, y : F32, key : Key }, [NoKey])
	key_chip = |model, measure| {
		key = key_of(model)?
		r = rect_of(model)
		y = r.y + r.h - 14.0 - 2.0 * chip_pad - 8.0
		x = r.x + 8.0
		ramp_w = if (key.lo == "") 0.0 else measure(key.lo, 11.0, Data) + Theme.group_gap + U64.to_f32(List.len(key.steps)) * 16.0 + measure(key.hi, 11.0, Data) + Theme.group_gap
		placed = List.fold(
			key.items,
			{ at: x + chip_pad, out: [] },
			|acc, it| {
				sw = Marks.swatch_box(acc.at, y + chip_pad, 11.0)
				word_x = Marks.label_x(sw)
				end = word_x + measure(it.word, 11.0, Data)
				if (end + ramp_w + chip_pad > r.x + r.w - 8.0 and !(List.is_empty(acc.out))) acc else { at: end + Theme.group_gap, out: List.append(acc.out, { swatch: sw, word_x, word: it.word, color: it.color }) }
			},
		)
		lo_x = placed.at
		run = if (key.lo == "") [] else Marks.swatch_run(Marks.key_after(lo_x + measure(key.lo, 11.0, Data)), y + chip_pad, 11.0, List.len(key.steps))
		hi_x = if (key.lo == "") lo_x else Marks.label_x(Marks.run_box(run))
		right = if (key.lo == "") (placed.at - Theme.group_gap) else hi_x + measure(key.hi, 11.0, Data)
		box = { x, y, w: right + chip_pad - x, h: 14.0 + 2.0 * chip_pad }
		if (under_list(model, measure, box) or (List.is_empty(placed.out) and key.lo == "")) Err(NoKey) else Ok({ box, items: placed.out, lo_x, run, hi_x, y: y + chip_pad, key })
	}

	# every overlay chip the view draws over the picture
	overlay_chips : Ui.Model, Scene.Measure -> List(Labels.Rect)
	overlay_chips = |model, measure|
		List.join([
			match corner_chip(model, measure) {
				Ok(b) => [b]
				Err(_) => []
			},
			match key_chip(model, measure) {
				Ok(k) => [k.box]
				Err(_) => []
			},
		])

	# the overlay chips' backings while a route puts a picture under them,
	# then the key's swatches
	overlay_shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	overlay_shapes = |model, measure| {
		backings = if (List.is_empty(model.map.data.routes)) [] else List.join(List.map(overlay_chips(model, measure), |b| Marks.round(b, Theme.chip_r, Color.with_alpha(Theme.panel, Theme.a_backing))))
		swatches =
			match key_chip(model, measure) {
				Ok(k) => List.concat(List.join(List.map(k.items, |i| Marks.swatch_bar(i.swatch, i.color))), List.join(List.map2(k.run, k.key.steps, Marks.swatch_bar)))
				Err(_) => []
			}
		List.concat(backings, swatches)
	}

	draw_overlays! : Ui.Model, Scene.Measure, Draw.Frame => {}
	draw_overlays! = |model, measure, frame| Marks.draw!(frame, overlay_shapes(model, measure))

	# ── the street map's names ─────────────────────────────────────────────
	# Every name of the tiles the view shows (each tile once, a coarse
	# stand-in included) that its zoom shows, on screen, placed by
	# MapNames clear of the routes and held off everything the view writes:
	# the chrome, the title, the chips, the hint and the note in the map's
	# corner, which in playback is the clock at the longest it reads, since
	# the clock ticks while the picture holds still; and off the route card
	# while one is up, which draws over the picture, so no name runs under
	# its edge. The picture is repainted when the room the card takes
	# changes (card_key), so the names make room for it and take it back.
	names : Ui.Model, Geo.Cam, Scene.Measure -> List(Labels.Placed(MapNames.Item))
	names = |model, c, measure| {
		runs = name_runs(model, c)
		if List.is_empty(runs) {
			[]
		} else {
			r = rect_of(model)
			g = MapNames.grid(r, route_lines(model, c), |p| Geo.to_screen(c, r, p))
			MapNames.place(runs, c.mpp, measure, r, g, { boxes: held(model, measure), segs: [] })
		}
	}

	# the boxes the names keep off: the chrome, every text the view writes,
	# the overlay chips, the route card while one is up and the list of
	# places while it is open
	held : Ui.Model, Scene.Measure -> List(Labels.Rect)
	held = |model, measure| {
		on_card = match card(model, measure) {
			Ok(cd) => [cd.box]
			Err(_) => []
		}
		on_list = match list_box(model, measure) {
			Ok(l) => [l]
			Err(_) => []
		}
		List.join([Chrome.boxes(model, measure), List.map(scene(model, measure), |p| p.box), overlay_chips(model, measure), on_card, on_list])
	}

	# Every name the view shows, on screen, from each tile shown once (a
	# coarse stand-in included): a name its zoom shows and that reaches the
	# map (MapNames.touches), in tile order. The names are gathered one at a
	# time, so the list a repaint builds is as long as the names kept rather
	# than every name the tiles carry.
	name_runs : Ui.Model, Geo.Cam -> List(MapNames.Run)
	name_runs = |model, c| {
		r = rect_of(model)
		o = model.map.data.origin
		shown = List.keep_oks(cells(model, c), |cell| Tiles.shown(model.map.tiles, cell))
		once = List.fold(shown, [], |acc, s| if (List.any(acc, |x| x.z == s.z and x.col == s.col and x.row == s.row)) acc else List.append(acc, s))
		var $out = []
		for s in once {
			at = Tiles.place(c, r, o, s.z, s.col, s.row)
			for n in s.tile.names {
				if MapNames.shows(n.kind, c.mpp) {
					run = { kind: n.kind, rank: n.rank, text: n.text, pts: List.map(n.pts, |p| { x: at.x + p.x * at.k, y: at.y + p.y * at.k }) }
					if MapNames.touches(run, r) {
						$out = List.append($out, run)
					}
				}
			}
		}
		$out
	}

	# every route the camera shows, in projected metres, from the list a
	# repaint at this zoom draws
	route_lines : Ui.Model, Geo.Cam -> List(List(Geo.Pt))
	route_lines = |model, c| {
		r = rect_of(model)
		List.keep_oks(model.map.data.routes, |l| if (Geo.visible(c, r, l.box)) Ok(if (c.mpp > far_mpp) l.far else l.pts) else Err(Hidden))
	}

	# Each name centred in its placed box and turned about its centre, at
	# `sc` target pixels to a logical unit and `dy` logical units below where
	# the view placed it, in the layers name_layers orders: every name's
	# plate, then every name's text. Drawn to the window, dy is the stacked
	# title row's shift; painted into the picture, it is 0.
	draw_names! : Draw.Frame, Ui.Model, F32, F32, List(Labels.Placed(MapNames.Item)) => {}
	draw_names! = |frame, model, sc, dy, placed| {
		List.for_each!(
			name_layers(placed),
			|layer| {
				p =
					match layer {
						Plate(q) => q
						Name(q) => q
					}
				at = { x: p.box.x + p.box.w / 2.0, y: p.box.y + p.box.h / 2.0 }
				turn = Camera.new({ target: at, offset: { x: at.x * sc, y: (at.y + dy) * sc }, rotation: p.item.angle, zoom: sc }) ?? Camera.default
				x = at.x - p.item.w / 2.0
				y = at.y - p.item.item.size / 2.0
				_ = frame.with_camera!(
					turn,
					|f| {
						match layer {
							Plate(_) => Marks.draw!(f, Marks.round(plate(p.item, x, y), Theme.plate_r, plate_c))
							Name(_) => {
								Scene.text!(f, (Scene.faces(model)).prose, p.item.item.text, p.item.item.size, p.item.item.color, { x, y })
							}
						}
						Ok({})
					},
				)
				{}
			},
		)
	}

	# The street map's names as drawn, bottom up: a plate of the map's
	# ground under each name, then the names. The tiles' lines are drawn
	# before any of it, and a street or river passing under a name stops
	# at its plate, so none runs through its letters or between them. Every
	# plate goes down before any text, so a plate never covers a
	# neighbouring name.
	name_layers : List(Labels.Placed(MapNames.Item)) -> List([Plate(Labels.Placed(MapNames.Item)), Name(Labels.Placed(MapNames.Item))])
	name_layers = |placed| List.concat(List.map(placed, |p| Plate(p)), List.map(placed, |p| Name(p)))

	# a name's plate: the text's box, the name's text set at x, y, grown
	# by the gap the placer keeps clear around it on every side, so the
	# plate fills the room reserved for the name and no more
	plate : MapNames.Item, F32, F32 -> Labels.Rect
	plate = |item, x, y| { x: x - MapNames.gap, y: y - MapNames.gap, w: item.w + 2.0 * MapNames.gap, h: item.item.size + 2.0 * MapNames.gap }

	# the plate's colour: the map's ground at the overlay chips' backing
	# strength
	plate_c : Color.Rgba
	plate_c = Color.with_alpha(Theme.card, Theme.a_backing)

	# every route the camera shows as a chart line, 2 px with round caps,
	# each in the colour its role gives it, the lines of one colour drawn
	# together
	paint_routes! : Ui.Model, Geo.Cam, (Db.MapLine -> Chart.Role), Draw.Frame => {}
	paint_routes! = |model, c, role_of, frame| Marks.draw!(frame, Marks.batched(Chart.shapes(route_series(model, c, role_of))))

	route_series : Ui.Model, Geo.Cam, (Db.MapLine -> Chart.Role) -> List(Chart.Series)
	route_series = |model, c, role_of| {
		r = rect_of(model)
		List.keep_oks(model.map.data.routes, |l| if (Geo.visible(c, r, l.box)) Ok(Line({ pts: Geo.strip(c, r, if (c.mpp > far_mpp) l.far else l.pts, 1.0), role: role_of(l), how: Straight })) else Err(Hidden))
	}

	# every route the camera shows, in strips of one speed band each from
	# the bands of the list this zoom draws (Motion.strips), each a chart
	# line in its band's step of the speed ramp
	paint_speed! : Ui.Model, Geo.Cam, Draw.Frame => {}
	paint_speed! = |model, c, frame| Marks.draw!(frame, Marks.batched(Chart.shapes(speed_series(model, c))))

	# Playback's routes: the picture holds every route in faint ink, and
	# each frame draws over it, in the speed ramp's colours, the part of each
	# route travelled by the playback time, from its start to its marker, so
	# a route not yet run never wears a speed.
	trail_series : Ui.Model, Geo.Cam -> List(Chart.Series)
	trail_series = |model, c| {
		r = rect_of(model)
		t = Motion.play_time(model.map.play.secs, longest(model))
		wide = c.mpp > far_mpp
		List.join(
			List.keep_oks(
				model.map.data.routes,
				|l|
					if Geo.visible(c, r, l.box) {
						gone = if (wide) travelled(l.far, l.fts, l.fbands, t) else travelled(l.pts, l.ts, l.bands, t)
						Ok(List.map(Motion.strips(gone.pts, gone.bands, |p| Geo.to_screen(c, r, p), 1.0), |s| Line({ pts: s.pts, role: Speed(U8.to_u64(s.band)), how: Straight })))
					} else {
						Err(Hidden)
					},
			),
		)
	}

	# a route's points and their bands up to route time t: every point it has
	# passed and the point it stands at, under the band it is in
	travelled : List(Geo.Pt), List(F32), List(U8), F32 -> { pts : List(Geo.Pt), bands : List(U8) }
	travelled = |pts, ts, bands, t| {
		k = List.count_if(ts, |x| x <= t)
		if (k == 0) { pts: [], bands: [] }
		else if (k >= List.len(pts)) { pts, bands }
		else { pts: List.append(List.take_first(pts, k), Motion.at_time(pts, ts, t)), bands: List.take_first(bands, k + 1) }
	}

	speed_series : Ui.Model, Geo.Cam -> List(Chart.Series)
	speed_series = |model, c| {
		r = rect_of(model)
		wide = c.mpp > far_mpp
		List.join(
			List.keep_oks(
				model.map.data.routes,
				|l|
					if Geo.visible(c, r, l.box) {
						ss = if (wide) Motion.strips(l.far, l.fbands, |p| Geo.to_screen(c, r, p), 1.0) else Motion.strips(l.pts, l.bands, |p| Geo.to_screen(c, r, p), 1.0)
						Ok(List.map(ss, |s| Line({ pts: s.pts, role: Speed(U8.to_u64(s.band)), how: Straight })))
					} else {
						Err(Hidden)
					},
			),
		)
	}

	# The heat texture's passes, to be drawn with added colours into a
	# cleared texture, cut to the map's rectangle in the texture's pixels
	# (clip_px), so the texture holds nothing outside the map: every route
	# a chart line in the counting ink, so each pass adds one count to every
	# pixel it covers.
	paint_heat! : Ui.Model, Geo.Cam, Draw.Frame => {}
	paint_heat! = |model, c, frame| {
		_ = frame.with_scissor!(
			clip_px(rect_of(model), model.ui_scale),
			|f| {
				paint_routes!(model, c, |_l| Count, f)
				Ok({})
			},
		)
		{}
	}

	heat_ready : Ui.Model -> Bool
	heat_ready = |model|
		match model.map.heat {
			Ready(_) => Bool.True
			_ => Bool.False
		}

	# the route seconds the longest route lasts, the length of a playback
	# cycle before its rest: kept beside the speed bands once they are
	# built, so a frame does not walk every route for it
	longest : Ui.Model -> F32
	longest = |model|
		match model.map.speed {
			Built(b) => b.longest
			Unbuilt => longest_of(model.map.data)
		}

	longest_of : Db.MapData -> F32
	longest_of = |m| List.fold(m.routes, 0.0, |acc, l| F32.max(acc, (List.last(l.ts)) ?? 0.0))

	# how far a polygon of n sides departs from its circle of radius r, in
	# pixels at UI scale k: r k (1 - cos x) for x = pi / n, bounded above by
	# r k x^2 / 2; a marker's disc is a polygon of Marks.disc_sides
	strays : F32, U64, F32 -> F32
	strays = |r, n, k| {
		x = 3.14159265 / U64.to_f32(n)
		r * k * x * x / 2.0
	}

	# every route's marker at the playback time
	markers : Ui.Model -> List(Motion.Mark)
	markers = |model| {
		t = Motion.play_time(model.map.play.secs, longest(model))
		List.map(model.map.data.routes, |l| Motion.mark(l.pts, l.ts, t))
	}

	# One marker per route at the playback time, drawn every frame over the
	# cached picture, which playback never repaints: a route still under way
	# in the ink with a halo, one already finished dimmed at its end, the
	# halos first and the markers of one colour drawn together. Paused, the
	# markers are the ones the window keeps (Motion.step_marks).
	draw_markers! : Ui.Model, Geo.Cam, Draw.Frame => {}
	draw_markers! = |model, c, frame| Marks.draw!(frame, Marks.batched(marker_shapes(model, c)))

	marker_shapes : Ui.Model, Geo.Cam -> List(Marks.Shape)
	marker_shapes = |model, c| {
		r = rect_of(model)
		ms = match model.map.marks {
			Held(kept) => kept
			Stale => markers(model)
		}
		on = List.keep_oks(
			ms,
			|m| {
				s = Geo.to_screen(c, r, m.at)
				if (s.x >= r.x and s.x <= r.x + r.w and s.y >= r.y and s.y <= r.y + r.h) Ok({ s, live: m.live }) else Err(Off)
			},
		)
		halos = List.join(List.map(List.keep_if(on, |m| m.live), |m| Marks.halo(m.s, Theme.head_halo_r, Color.with_alpha(Theme.tsb_c, Theme.a_head_halo))))
		heads = List.join(List.map(on, |m| if (m.live) Marks.disc(m.s, Theme.head_r, Theme.ink) else Marks.disc(m.s, Theme.head_done_r, Color.with_alpha(Theme.ink_faint, Theme.a_head_done))))
		List.concat(halos, heads)
	}

	# ── a click on a route, and the card it opens ──────────────────────────
	# A click is a press on the map and its release with the cursor never
	# farther than slop_px from where the press began, on either axis; a
	# press that strays farther is a drag, which pans and never clicks. A
	# click picks the routes the zoom draws within hit_px of it, in logical
	# pixels at every zoom, and of those the session that started last,
	# then the higher id. The pick opens a card for that session over the
	# map, anchored where the click landed, and its route draws highlighted
	# while the card is up. Every mode takes the same click: the hit test is
	# geometry, and heat and play draw the same routes. A click on the card,
	# or Enter, opens the trace view on the session; Esc or a click that
	# picks nothing closes the card.
	slop_px : F32
	slop_px = 4.0

	hit_px : F32
	hit_px = 5.0

	# one frame of the map's press: a press begins on the map, follows the
	# cursor while the button is held, and on its release is a click at the
	# last place it was held, unless it strayed. A press released before the
	# frame that reads it, as a quick click is while the window reads its
	# input a few times a second, is judged by where its press and release
	# happened (`x`, `y` and `release`, from their events): a click where it
	# was pressed unless the release strayed past slop_px, which makes it a
	# flick and no click.
	press_step : StateMap.Press, { down : Bool, pressed : Bool, on_map : Bool, x : F32, y : F32, release : Try({ x : F32, y : F32 }, [NoRelease, OffViews]) } -> { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }
	press_step = |p, i|
		match p {
			Held(h) => {
				far = h.far or (i.x - h.ox).abs() > slop_px or (i.y - h.oy).abs() > slop_px
				if i.down {
					{ press: Held({ x: i.x, y: i.y, ox: h.ox, oy: h.oy, far }), click: Err(NoClick) }
				} else if far {
					{ press: Idle, click: Err(NoClick) }
				} else {
					{ press: Idle, click: Ok({ x: h.x, y: h.y }) }
				}
			}
			Idle =>
				if i.pressed and i.on_map {
					if i.down {
						{ press: Held({ x: i.x, y: i.y, ox: i.x, oy: i.y, far: Bool.False }), click: Err(NoClick) }
					} else {
						strayed = match i.release {
							Ok(r) => (r.x - i.x).abs() > slop_px or (r.y - i.y).abs() > slop_px
							Err(NoRelease) => Bool.False
							Err(OffViews) => Bool.True
						}
						if (strayed) { press: Idle, click: Err(NoClick) } else { press: Idle, click: Ok({ x: i.x, y: i.y }) }
					}
				} else {
					{ press: Idle, click: Err(NoClick) }
				}
		}

	on_map : Ui.Model, F32, F32 -> Bool
	on_map = |model, x, y| {
		r = rect_of(model)
		x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
	}

	# the point of segment a-b nearest p
	nearest : Geo.Pt, Geo.Pt, Geo.Pt -> Geo.Pt
	nearest = |a, b, p| {
		dx = b.x - a.x
		dy = b.y - a.y
		len2 = dx * dx + dy * dy
		t = if (len2 <= 0.0) 0.0 else F32.min(1.0, F32.max(0.0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
		{ x: a.x + t * dx, y: a.y + t * dy }
	}

	# whether a segment of the line from index i on passes within tol of w
	# at a point inside the view's extent, so a stretch the map's edge cuts
	# away is never picked
	passes : List(Geo.Pt), U64, Geo.Pt, F32, Geo.Bounds -> Bool
	passes = |pts, i, w, tol, view|
		match (List.get(pts, i - 1), List.get(pts, i)) {
			(Ok(a), Ok(b)) => {
				q = nearest(a, b, w)
				if (q.x - w.x) * (q.x - w.x) + (q.y - w.y) * (q.y - w.y) <= tol * tol and q.x >= view.x0 and q.x <= view.x1 and q.y >= view.y0 and q.y <= view.y1 {
					Bool.True
				} else {
					passes(pts, i + 1, w, tol, view)
				}
			}
			_ => Bool.False
		}

	# the session whose route a click at (sx, sy) picks, among the lines the
	# camera's zoom draws; a click off the map picks none
	hit : List(Db.MapLine), Geo.Cam, Geo.Rect, F32, F32 -> Try(Db.RouteSession, [Miss])
	hit = |routes, c, r, sx, sy|
		if sx < r.x or sx > r.x + r.w or sy < r.y or sy > r.y + r.h {
			Err(Miss)
		} else {
			w = Geo.to_world(c, r, sx, sy)
			tol = hit_px * c.mpp
			lo = Geo.to_world(c, r, r.x, r.y + r.h)
			hi = Geo.to_world(c, r, r.x + r.w, r.y)
			view = { x0: lo.x, y0: lo.y, x1: hi.x, y1: hi.y }
			wide = c.mpp > far_mpp
			List.fold(
				routes,
				Err(Miss),
				|best, l| {
					b = l.box
					near = w.x >= b.x0 - tol and w.x <= b.x1 + tol and w.y >= b.y0 - tol and w.y <= b.y1 + tol
					later = match best {
						Ok(s) => l.session.start > s.start or (l.session.start == s.start and l.session.id > s.id)
						Err(_) => Bool.True
					}
					if (near and later and passes(if (wide) l.far else l.pts, 1, w, tol, view)) Ok(l.session) else best
				},
			)
		}

	# the route of the session the card is up for, on a map mode
	picked : Ui.Model -> Try(Db.MapLine, [NoCard])
	picked = |model|
		match model.map.card {
			Open(o) =>
				if is_map(model.view) {
					match List.find_first(model.map.data.routes, |l| l.session.id == o.id) {
						Ok(l) => Ok(l)
						Err(_) => Err(NoCard)
					}
				} else {
					Err(NoCard)
				}
			Closed => Err(NoCard)
		}

	# the selected route on screen, as the zoom draws it, cut to the map
	picked_parts : Ui.Model, Geo.Cam, Db.MapLine -> List(List(Geo.Pt))
	picked_parts = |model, c, l| MapNames.clip(Geo.strip(c, rect_of(model), if (c.mpp > far_mpp) l.far else l.pts, 1.0), rect_of(model))

	# The selected route drawn over every mode's picture: a dark casing under
	# a chart line in the focus ink, so it reads over the sport colours, the
	# heat and the speed ramp. It draws straight to the screen, so it is cut
	# to the map's rectangle by geometry (MapNames.clip) as well as by the
	# view's scissor.
	draw_picked! : Ui.Model, Geo.Cam, Draw.Frame => {}
	draw_picked! = |model, c, frame|
		match picked(model) {
			Ok(l) => {
				parts = picked_parts(model, c, l)
				casing = List.join(List.map(parts, |pts| Marks.stroke(pts, Theme.casing_w, Color.with_alpha(Theme.bg, Theme.a_casing))))
				Marks.draw!(frame, List.concat(casing, Chart.shapes(List.map(parts, |pts| Line({ pts, role: Focus, how: Straight })))))
			}
			Err(_) => {}
		}

	# the card's text: the name, the sport and day, the distance, moving
	# time and effort, and what the athlete can do next
	CardLine : { text : Str, size : F32, face : Scene.Face, tone : [Title, Body, Muted] }

	card_lines : Db.RouteSession, [Metric, Imperial], [Ready, Opening, NoTrace] -> List(CardLine)
	card_lines = |s, units, state| {
		title = if (s.name == "") s.sport else s.name
		next = match state {
			Ready => "Enter or click  open its trace      Esc  close"
			Opening => "opening its trace..."
			NoTrace => "no trace to open - its stream holds nothing to plot"
		}
		[
			{ text: title, size: 14.0, face: Prose, tone: Title },
			{ text: "${s.sport}   ${s.day}", size: 12.0, face: Data, tone: Body },
			{ text: Str.join_with(List.keep_if([dist_text(s.dist_m, units), time_text(s.moving_s), effort_text(s, units)], |t| t != ""), "   "), size: 12.0, face: Data, tone: Body },
			{ text: next, size: 12.0, face: Prose, tone: Muted },
		]
	}

	dist_text : F64, [Metric, Imperial] -> Str
	dist_text = |m, units|
		if m <= 0.0 {
			"-"
		} else {
			"${Fmt.tenths((Units.dist_value(units, m) * 10.0).round_to_i64_try().ok_or(0))} ${Units.dist_unit(units)}"
		}

	# moving time in the window's duration form (Db.duration_text), or a
	# dash when none was recorded
	time_text : I64 -> Str
	time_text = |secs| if (secs <= 0) "-" else Db.duration_text(secs)

	# a pace family reads its pace over the distance it is paced in, the
	# kilometre or mile on foot, 100 m in the water, 500 m on the erg; a
	# session a power meter measured reads its average power; a ride without
	# one says so, since a ride's effort is its power; any other sport has no
	# effort to state, and its slot is left out
	effort_text : Db.RouteSession, [Metric, Imperial] -> Str
	effort_text = |s, units| {
		fam = Sports.canonical(s.sport)
		if List.contains(Sports.pace_target_families, fam) {
			pace =
				if fam == "Swim" or fam == "Rowing" {
					if (s.dist_m <= 0.0 or s.moving_s <= 0) "-" else Fmt.pace(I64.to_f64(s.moving_s) * I64.to_f64(Sports.pace_unit(fam).dist_m) / s.dist_m)
				} else {
					Units.pace_per_dist(units, s.dist_m, s.moving_s)
				}
			"${pace} ${Sports.pace_label_for(units, fam)}"
		} else if s.watts > 0 {
			"${I64.to_str(s.watts)} W avg"
		} else if fam == "Ride" {
			"no power meter"
		} else {
			""
		}
	}

	card_pad : F32
	card_pad = 10.0

	card_gap : F32
	card_gap = 5.0

	# the card's box and its lines as fixed text inside it: beside the
	# clicked point, 14 pixels right of it, or left of it when the right
	# would leave the map, centred on it vertically, and held inside the map
	# on both axes and above the key's chip; a clicked point panned off the
	# map anchors the card at the map's edge, so the card stays up beside the
	# nearest part of the map
	card : Ui.Model, Scene.Measure -> Try({ box : Labels.Rect, lines : List(Labels.Label(Scene.Item)) }, [NoCard])
	card = |model, measure|
		match (picked(model), model.map.card) {
			(Ok(l), Open(o)) => {
				r = rect_of(model)
				ls = card_lines(l.session, model.units, o.state)
				w = 2.0 * card_pad + List.fold(ls, 0.0, |m, x| F32.max(m, measure(x.text, x.size, x.face)))
				h = 2.0 * card_pad + List.fold(ls, 0.0, |acc, x| acc + x.size) + U64.to_f32(List.len(ls) - 1) * card_gap
				a = Geo.to_screen(cam(model), r, o.at)
				right = a.x + 14.0
				left = F32.max(r.x, F32.min(if (right + w <= r.x + r.w) right else a.x - 14.0 - w, r.x + r.w - w))
				floor = match key_chip(model, measure) {
					Ok(k) => k.box.y - chip_pad
					Err(_) => r.y + r.h
				}
				top = F32.max(r.y, F32.min(a.y - h / 2.0, floor - h))
				box = { x: left, y: top, w, h }
				tone = |t|
					match t {
						Title => Theme.ink
						Body => Theme.ink_muted
						Muted => Theme.ink_faint
					}
				placed = List.fold(
					ls,
					{ y: top + card_pad, out: [] },
					|acc, x| {
						it = { text: x.text, size: x.size, color: tone(x.tone), face: x.face, prep: Fresh }
						{ y: acc.y + x.size + card_gap, out: List.append(acc.out, Scene.fixed(measure, it, { x: left + card_pad, y: acc.y, align: Left }, box)) }
					},
				)
				Ok({ box, lines: placed.out })
			}
			_ => Err(NoCard)
		}

	draw_card! : Ui.Model, Draw.Frame => {}
	draw_card! = |model, frame|
		match card(model, Scene.measure_of(model)) {
			Ok(c) => {
				Marks.draw!(frame, Marks.round(c.box, Theme.chip_r, Color.with_alpha(Theme.card, Theme.a_card_over)))
				Scene.draw!(frame, model, Labels.place(c.lines, { boxes: [], segs: [] }))
			}
			Err(_) => {}
		}

	# what the athlete did to the card this frame: a click on the card, or
	# Enter, opens the session (`open`, -1 when nothing opens), a click that
	# picks a route opens its card, a click that picks none and Esc close it.
	# A card waiting on its session, or with no trace to open, opens nothing,
	# and a card whose route is no longer loaded closes on a map mode's next
	# frame and opens nothing.
	act : Ui.Model, Try(Geo.Pt, [NoClick]), { enter : Bool, esc : Bool }, Scene.Measure -> { card : StateMap.Card, open : I64 }
	act = |model, click, keys, measure| {
		up = match picked(model) {
			Ok(_) => model.map.card
			Err(_) => Closed
		}
		ready = match up {
			Open(o) =>
				match o.state {
					Ready => o.id
					_ => -1
				}
			Closed => -1
		}
		if !(is_map(model.view)) {
			{ card: model.map.card, open: -1 }
		} else {
			match click {
				Ok(p) => {
					on_card = match card(model, measure) {
						Ok(cd) => p.x >= cd.box.x and p.x <= cd.box.x + cd.box.w and p.y >= cd.box.y and p.y <= cd.box.y + cd.box.h
						Err(_) => Bool.False
					}
					if on_card {
						{ card: up, open: ready }
					} else {
						r = rect_of(model)
						c = cam(model)
						match hit(model.map.data.routes, c, r, p.x, p.y) {
							Ok(s) => { card: Open({ id: s.id, at: Geo.to_world(c, r, p.x, p.y), state: Ready }), open: -1 }
							Err(_) => { card: Closed, open: -1 }
						}
					}
				}
				Err(_) =>
					if keys.esc {
						{ card: Closed, open: -1 }
					} else if keys.enter {
						{ card: up, open: ready }
					} else {
						{ card: up, open: -1 }
					}
			}
		}
	}

	# The room the route card and the list of places take from the
	# picture's names: each one's box to the whole pixel, empty for one not
	# up. A card that changes state in the same box, as one whose name is
	# its widest line does from opening to ready, leaves the names where
	# they are, and so does a list whose rows change under the same card.
	card_key : Ui.Model, Scene.Measure -> Str
	card_key = |model, measure| {
		px = |v| I64.to_str((F32.to_i64_try(F32.div_floor_by(v + 0.5, 1.0))) ?? 0)
		key = |b| "${px(b.x)} ${px(b.y)} ${px(b.w)} ${px(b.h)}"
		on_card = match card(model, measure) {
			Err(_) => ""
			Ok(cd) => key(cd.box)
		}
		on_list = match list_box(model, measure) {
			Err(_) => ""
			Ok(l) => key(l)
		}
		if (on_list == "") on_card else "${on_card}|${on_list}"
	}

	# whether Esc closes the card rather than the window
	card_up : Ui.Model -> Bool
	card_up = |model| is_map(model.view) and picked(model).is_ok()

	# the session the focus row names: the card's, while a map mode shows it
	map_focus : Ui.Model -> I64
	map_focus = |model|
		match picked(model) {
			Ok(l) => l.session.id
			Err(_) => -1
		}

	# the session a card waits on for its picker row, -1 when it waits on none
	waiting_on : StateMap.Card -> I64
	waiting_on = |c|
		match c {
			Open(o) =>
				match o.state {
					Opening => o.id
					_ => -1
				}
			Closed => -1
		}

	with_state : StateMap.Card, [Ready, Opening, NoTrace] -> StateMap.Card
	with_state = |c, state|
		match c {
			Open(o) => Open({ ..o, state })
			Closed => Closed
		}

	# a failed read's message, cut to what the map's narrowest width holds
	clip : Str -> Str
	clip = |s| if (Str.count_utf8_bytes(s) > 96) Str.concat(Glyphs.head(s, 93), "...") else s
	# ── every string the view writes, placed ───────────────────────────────
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: Chrome.boxes(model, measure), segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.join([Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)), MapNames.owned(names(model, cam(model), measure))])

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		panel = Labels.panel(model.win)
		r = rect_of(model)
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		corner =
			match (corner_chip(model, measure), note(model)) {
				(Err(_), _) => []
				(Ok(_), Ok(it)) => List.map_with_index(corner_lines(model, measure, it), |l, i| fix(l, r.x + corner_in, r.y + corner_in + U64.to_f32(i) * corner_pitch(it), Left, r))
				(Ok(_), Err(_)) => if (model.view == 12) [fix(Scene.data(clock_text(Motion.play_time(model.map.play.secs, longest(model))), 12.0, Theme.ink_muted), r.x + corner_in, r.y + corner_in, Left, r)] else []
			}
		# the title on the switch's row, or on its own row under the switch
		# where the modes' titles do not fit beside it (title_low), at its
		# size; the open list's card hangs under the chip row, over that own
		# row, so while the list is open its field heads the page there
		tx = Theme.edge_l
		title_fits = !(title_low(model))
		List.join([
			if (title_fits) [fix(Scene.prose(title_text(model.view), 15.0, Theme.ink_muted), tx, 70.0, Left, panel)] else if (list_open(model)) [] else [fix(Scene.prose(title_text(model.view), 15.0, Theme.ink_muted), Theme.edge_l, 70.0 + title_row, Left, panel)],
			Chrome.foot(model, measure, hint_line(model)),
			corner,
			match key_chip(model, measure) {
				Ok(k) => List.concat(List.map(k.items, |i| fix(Scene.data(i.word, 11.0, Theme.ink_muted), i.word_x, k.y, Left, r)), if (k.key.lo == "") [] else [fix(Scene.data(k.key.lo, 11.0, Theme.ink_muted), k.lo_x, k.y, Left, r), fix(Scene.data(k.key.hi, 11.0, Theme.ink_muted), k.hi_x, k.y, Left, r)])
				Err(_) => []
			},
			chip_texts(model, measure),
			match list_view(model, measure) {
				Ok(v) => {
					a = MapPicker.alpha(model)
					listed = MapPicker.fade_texts(MapList.texts(model, measure, v, list_region(model, v.lay.card)), a)
					mapped = match picker_panel(model) {
						Ok(p) => MapPicker.texts(measure, picker_look(model, measure, p, v), list_region(model, p.map), a)
						Err(_) => []
					}
					List.concat(listed, mapped)
				}
				Err(_) => []
			},
		])
	}

	# The shapes no text may cover but its own: the pills, the mode chips,
	# the map, and the list of places while it is open, whose own words lie
	# in the part of its card over the map (list_region). The open list
	# hangs under the chip row and covers the map on purpose, over the row
	# a low title would take, so while it is open the map's mark reaches up
	# to that row with it and the list owns that mark.
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		r = if (list_open(model)) rect_at(model.win, Bool.False) else rect_of(model)
		on_list = match list_box(model, measure) {
			Ok(l) => [{ key: "the list of places", box: l }]
			Err(_) => []
		}
		List.join([Chrome.marks(model), chip_marks(model), [{ key: "the map", box: r }], on_list])
	}

	# the region the list's words are held to: its card where it lies over
	# the map as it stands with no title row of its own, which holds every
	# line it writes: the card hangs under the chip row whether or not the
	# modes' title takes a row of its own
	list_region : Ui.Model, Labels.Rect -> Labels.Rect
	list_region = |model, l| {
		r = rect_at(model.win, Bool.False)
		x0 = F32.max(r.x, l.x)
		y0 = F32.max(r.y, l.y)
		{ x: x0, y: y0, w: F32.min(r.x + r.w, l.x + l.w) - x0, h: F32.min(r.y + r.h, l.y + l.h) - y0 }
	}

	# The cached picture when the window holds one, shifted and scaled by
	# however far the camera has moved and zoomed since it was painted
	# (picture_box) and laid at the opacity a glide's fade gives it
	# (glide_alpha), else its layers drawn straight to the frame (paint!),
	# each name under its own camera inside the view's. In heat mode the
	# summed passes follow, through the tone-mapping shader, laid back the
	# same way; then the route a card is up for, highlighted; in play the
	# markers follow, placed this frame. The scissor keeps all of it inside
	# the map's rectangle; it takes screen pixels, so the logical rectangle
	# is moved down by the stacked title row's shift and scaled by the UI
	# size. The list of places draws its card over the overlays and its
	# words with the view's text; the route card draws last, over the
	# view's text.
	# The panel of the list and the map of the places: its card and the
	# map's ground, then inside the map's own scissor the street map's water,
	# the dots, the rings and the labels' plates, then the rule between the
	# list and the map; the list's shapes and every text follow.
	draw_picker! : Ui.Model, Draw.Frame, Scene.Measure, MapPicker.Panel, MapList.View => {}
	draw_picker! = |model, frame, measure, p, v| {
		a = MapPicker.alpha(model)
		c = picker_cam(model, p, v.found)
		lk = MapPicker.look(model, measure, p, c, v.found)
		Marks.draw!(frame, MapPicker.under(p, a))
		sc = model.ui_scale
		px = { x: p.map.x * sc, y: (p.map.y + model.shift) * sc, width: p.map.w * sc, height: p.map.h * sc }
		_ = frame.with_scissor!(
			px,
			|f| {
				MapPicker.draw_water!(model, f, p, c, a)
				Marks.draw!(f, MapPicker.over(lk, a))
				Ok({})
			},
		)
		Marks.draw!(frame, MapPicker.rule(p, a))
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		r = rect_of(model)
		c = cam(model)
		measure = Scene.measure_of(model)
		draw_chips!(model, frame)
		Marks.draw!(frame, Marks.round(r, Theme.map_r, Theme.card))
		sc = model.ui_scale
		px = { x: r.x * sc, y: (r.y + model.shift) * sc, width: r.w * sc, height: r.h * sc }
		dest = picture_box(model.full, r, model.map.painted, c)
		shade = F32.to_u8_try(glide_alpha(model.map.glide, model.tick) * 255.0) ?? 255
		_ = frame.with_scissor!(
			px,
			|f| {
				match model.map.rt {
					Target(t) => Marks.picture!(f, t.rt, dest, shade)
					_ => paint!(model, c, f)
				}
				if model.view == 11 {
					match model.map.heat {
						Ready(h) => {
							_ = f.with_shader!(
								h.shader,
								|f2| {
									Marks.picture!(f2, h.rt, dest, shade)
									Ok({})
								},
							)
							{}
						}
						_ => {}
					}
				}
				draw_picked!(model, c, f)
				if model.view == 12 {
					Marks.draw!(f, Marks.batched(Chart.shapes(trail_series(model, c))))
					draw_markers!(model, c, f)
				}
				Ok({})
			},
		)
		draw_overlays!(model, measure, frame)
		match list_view(model, measure) {
			Ok(v) => {
				match picker_panel(model) {
					Ok(p) => draw_picker!(model, frame, measure, p, v)
					Err(_) => {}
				}
				Marks.draw!(frame, MapPicker.fade_shapes(MapList.shapes(model, measure, v), MapPicker.alpha(model)))
			}
			Err(_) => {}
		}
		Scene.draw!(frame, model, scene(model, measure))
		draw_card!(model, frame)
		Ok({})
	}
}

# the map sits inside the panel, under the title row and above the hint
# row, on the cards' left and right edges and their top
expect {
	r = Map.rect({ w: 980.0, h: 600.0 })
	r.x == 36.0 and r.y == 100.0 and r.w == 904.0 and r.h == 452.0
}

# streets and cycleways are gone at the wide zooms, ramp in between, and
# are fully drawn close in
expect List.all([1, 2], |k| Map.fade(Map.style(k), 30.0) == 0.0 and Map.fade(Map.style(k), 8.0) == 1.0 and Map.fade(Map.style(k), 17.0) > 0.4 and Map.fade(Map.style(k), 17.0) < 0.6)

# water, the arterials, the motorways and the routes draw at every zoom
expect List.all([0, 3, 4, Db.route_kind], |k| Map.fade(Map.style(k), Geo.max_mpp) == 1.0 and Map.fade(Map.style(k), Geo.min_mpp) == 1.0)

# the three modes are the map, light its pill, and a click on that pill keeps
# the mode on screen while from elsewhere it opens the routes
expect List.all([10, 11, 12], Map.is_map) and !(Map.is_map(9)) and !(Map.is_map(13)) and Map.group(12) == 10 and Map.group(8) == 8 and Map.from_pill(10, 11) == 11 and Map.from_pill(10, 4) == 10 and Map.from_pill(6, 12) == 6

# the switch ends on the content's right edge; a click on a segment picks
# its mode, and one left of the control or off its row picks none
expect {
	ww = 980.0
	c = Map.control(10, ww)
	segs = c.segs
	x = |i| ((List.get(segs, i)) ?? { label: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, hit: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, on: Bool.False }).box.x
	Segmented.end(c) == Theme.right_edge(ww) and c.box.x == Map.switch_x(ww) and Map.mode_at(ww, x(1) + 10.0, 70.0) == 11 and Map.mode_at(ww, x(2) + 1.0, 80.0) == 12 and Map.mode_at(ww, c.box.x - 2.0, 70.0) == -1 and Map.mode_at(ww, x(0) + 10.0, 90.0) == -1
}

# the clock reads hours and minutes into each session
expect Map.clock_text(0.0) == "0:00 into each session" and Map.clock_text(3725.0) == "1:02 into each session" and Map.clock_text(599.0) == "0:09 into each session"

# each mode titles itself, and only playback offers P
expect Map.title_text(11) != Map.title_text(10) and Map.title_text(12) != Map.title_text(10) and Str.starts_with(Map.hint_text(12), "P pause") and !(Str.contains(Map.hint_text(10), "P pause"))

# playback's title states the speed-up the clock runs at
expect Str.contains(Map.title_text(12), "an hour in ${U64.to_str((F32.round_to_u64_try(3600.0 / Motion.speedup)) ?? 0)} seconds") and Str.contains(Map.title_text(12), "an hour in 30 seconds")

# water and parks fill opaque, each nearer its hue than the ground is
expect {
	w = Map.fill_colour(Mvt.water_fill)
	p = Map.fill_colour(Mvt.park_fill)
	w.a == 255 and p.a == 255 and w.b > Theme.card.b and p.g > Theme.card.g and w != p
}

# a cell's square cut to the map, its edges pushed out to whole pixels, and
# one wholly outside the map cut to nothing
expect {
	r = { x: 36.0, y: 96.0, w: 908.0, h: 456.0 }
	inside = Map.cut({ x: 100.25, y: 120.5, k: 0.1 }, r, 1.5)
	off = Map.cut({ x: 2000.0, y: 120.5, k: 0.1 }, r, 1.5)
	match inside {
		Ok(px) => px.x == 150.0 and px.y == 180.0 and px.x + px.width >= (100.25 + 409.6) * 1.5 and px.x + px.width < (100.25 + 409.6) * 1.5 + 1.0 and off == Err(Outside)
		Err(_) => Bool.False
	}
}

# the parks' green and the water's blue are the street map's own: no
# sport and no zone wears the green, and neither the volume ramp nor
# fitness wears the blue
expect !(List.contains(Theme.sport_palette, Theme.park_c)) and !(List.contains(Theme.zone_ramp, Theme.park_c))
expect !(List.contains(Theme.volume_ramp, Theme.water_c)) and Theme.water_c != Theme.ctl_c

# a route as the hit test reads it: one list for every zoom, its session
# named by id and start
expect {
	line = |id, start, pts| { kind: Db.route_kind, pts, ts: [], far: pts, fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: { ..Db.no_session, id, start } }
	r = Map.rect({ w: 980.0, h: 600.0 })
	flat = line(7, 100, [{ x: -1000.0, y: 0.0 }, { x: 1000.0, y: 0.0 }])
	diag = line(8, 100, [{ x: -1000.0, y: -1000.0 }, { x: 1000.0, y: 1000.0 }])
	# a click within hit_px of the drawn line picks it and one past it
	# does not, at a close, a middle and a wide zoom alike, and across a
	# diagonal line, whose extent holds every point near it
	List.all(
		[0.5, 4.0, 50.0],
		|mpp| {
			c = { cx: 0.0, cy: 0.0, mpp }
			s = Geo.to_screen(c, r, { x: 0.0, y: 0.0 })
			# a step of k pixels on both axes lies k times the square root of
			# two from the diagonal
			k_in = (Map.hit_px - 0.5) / 1.41421356
			k_out = (Map.hit_px + 0.5) / 1.41421356
			(Map.hit([flat], c, r, s.x, s.y + Map.hit_px - 1.0)).map_ok(|x| x.id) == Ok(7) and Map.hit([flat], c, r, s.x, s.y + Map.hit_px + 1.0) == Err(Miss)
				and (Map.hit([diag], c, r, s.x + k_in, s.y + k_in)).map_ok(|x| x.id) == Ok(8) and Map.hit([diag], c, r, s.x + k_out, s.y + k_out) == Err(Miss)
		},
	)
}

# where routes overlap at a click the session that started last wins, even
# when an older one passes nearer, and of two that started together the
# higher id
expect {
	line = |id, start, pts| { kind: Db.route_kind, pts, ts: [], far: pts, fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: { ..Db.no_session, id, start } }
	r = Map.rect({ w: 980.0, h: 600.0 })
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	s = Geo.to_screen(c, r, { x: 0.0, y: 0.0 })
	old = line(1, 100, [{ x: -500.0, y: 0.0 }, { x: 500.0, y: 0.0 }])
	new = line(2, 200, [{ x: -500.0, y: 3.0 }, { x: 500.0, y: 3.0 }])
	twin = line(3, 200, [{ x: -500.0, y: -2.0 }, { x: 500.0, y: -2.0 }])
	(Map.hit([new, old], c, r, s.x, s.y)).map_ok(|x| x.id) == Ok(2)
		and (Map.hit([old, new], c, r, s.x, s.y)).map_ok(|x| x.id) == Ok(2)
		and (Map.hit([old, new, twin], c, r, s.x, s.y)).map_ok(|x| x.id) == Ok(3)
		and (Map.hit([twin, new, old], c, r, s.x, s.y)).map_ok(|x| x.id) == Ok(3)
}

# a click off the map picks nothing though a route runs under it, a route
# within hit_px of a click but only past the map's edge is never picked,
# and a route far from the click is passed over on its extent alone
expect {
	line = |id, start, pts| { kind: Db.route_kind, pts, ts: [], far: pts, fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: { ..Db.no_session, id, start } }
	r = Map.rect({ w: 980.0, h: 600.0 })
	c = { cx: 0.0, cy: 0.0, mpp: 1.0 }
	edge = Geo.to_world(c, r, r.x - 2.0, r.y + 100.0)
	beyond = line(4, 100, [{ x: edge.x, y: -1000.0 }, { x: edge.x, y: 1000.0 }])
	across = line(5, 100, [{ x: -2000.0, y: 0.0 }, { x: 2000.0, y: 0.0 }])
	far = line(6, 100, [{ x: 50000.0, y: 50000.0 }, { x: 50100.0, y: 50000.0 }])
	s = Geo.to_screen(c, r, { x: 0.0, y: 0.0 })
	Map.hit([beyond], c, r, r.x + 1.0, r.y + 100.0) == Err(Miss)
		and Map.hit([across], c, r, r.x - 10.0, s.y) == Err(Miss)
		and (Map.hit([across], c, r, r.x + 10.0, s.y)).map_ok(|x| x.id) == Ok(5)
		and Map.hit([far], c, r, s.x, s.y) == Err(Miss)
}

# the hit test reads the list the zoom draws: a bend the near list keeps
# and the far list cuts is picked close in and not from the wide zooms
expect {
	r = Map.rect({ w: 980.0, h: 600.0 })
	near = [{ x: -400.0, y: 0.0 }, { x: 0.0, y: 300.0 }, { x: 400.0, y: 0.0 }]
	cut = [{ x: -400.0, y: 0.0 }, { x: 400.0, y: 0.0 }]
	l = { kind: Db.route_kind, pts: near, ts: [], far: cut, fts: [], bands: [], fbands: [], box: Geo.box_of(near), session: { ..Db.no_session, id: 8, start: 1 } }
	close = { cx: 0.0, cy: 300.0, mpp: Map.far_mpp }
	wide = { cx: 0.0, cy: 300.0, mpp: Map.far_mpp * 2.0 }
	at = |c| Geo.to_screen(c, r, { x: 0.0, y: 300.0 })
	(Map.hit([l], close, r, (at(close)).x, (at(close)).y)).map_ok(|x| x.id) == Ok(8) and Map.hit([l], wide, r, (at(wide)).x, (at(wide)).y) == Err(Miss)
}

# a route carried across the antimeridian is picked where it is drawn, on
# the far side of 180 degrees from where it set out
expect {
	r = Map.rect({ w: 980.0, h: 600.0 })
	o = Geo.merc(0.0, 179.9)
	coords = Geo.unwrap([{ lat: 0.0, lng: 179.9 }, { lat: 0.0, lng: -179.9 }, { lat: 0.0, lng: -179.8 }])
	match Db.map_line(o, Db.route_kind, coords, []) {
		Ok(l0) => {
			l = { ..l0, session: { ..Db.no_session, id: 9, start: 1 } }
			p = Geo.rel(o, 0.0, 180.15)
			c = { cx: p.x, cy: p.y, mpp: 2.0 }
			s = Geo.to_screen(c, r, p)
			p.x > 0.0 and (Map.hit([l], c, r, s.x, s.y)).map_ok(|x| x.id) == Ok(9)
		}
		Err(_) => Bool.False
	}
}

# a press and its release within slop_px is a click where it was last held,
# one that strays past it is a drag however it ends, and a press that
# begins off the map is neither; a press released before the frame that
# reads it is a click where it was pressed, on the map alone, unless its
# release strayed past slop_px, a flick, or left the views
expect {
	at = |down, pressed, x, y| { down, pressed, on_map: Bool.True, x, y, release: Err(NoRelease) }
	run = |steps| List.fold(
		steps,
		{ press: Idle, clicks: [] },
		|acc, i| {
			s = Map.press_step(acc.press, i)
			{
				press: s.press,
				clicks: match s.click {
					Ok(p) => List.append(acc.clicks, p)
					Err(_) => acc.clicks
				},
			}
		},
	).clicks
	run([at(Bool.True, Bool.True, 100.0, 100.0), at(Bool.False, Bool.False, 100.0, 100.0)]) == [{ x: 100.0, y: 100.0 }]
		and run([at(Bool.True, Bool.True, 100.0, 100.0), at(Bool.True, Bool.False, 103.0, 98.0), at(Bool.False, Bool.False, 103.0, 98.0)]) == [{ x: 103.0, y: 98.0 }]
		and run([at(Bool.True, Bool.True, 100.0, 100.0), at(Bool.True, Bool.False, 100.0 + Map.slop_px + 1.0, 100.0), at(Bool.True, Bool.False, 100.0, 100.0), at(Bool.False, Bool.False, 100.0, 100.0)]) == []
		and run([{ ..at(Bool.True, Bool.True, 100.0, 100.0), on_map: Bool.False }, at(Bool.False, Bool.False, 100.0, 100.0)]) == []
		and run([at(Bool.True, Bool.True, 100.0, 100.0), at(Bool.True, Bool.False, 100.0, 100.0)]) == []
		and run([at(Bool.False, Bool.True, 120.0, 90.0)]) == [{ x: 120.0, y: 90.0 }]
		and run([{ ..at(Bool.False, Bool.True, 120.0, 90.0), release: Ok({ x: 122.0, y: 87.0 }) }]) == [{ x: 120.0, y: 90.0 }]
		and run([{ ..at(Bool.False, Bool.True, 120.0, 90.0), release: Ok({ x: 120.0 + Map.slop_px + 1.0, y: 90.0 }) }]) == []
		and run([{ ..at(Bool.False, Bool.True, 120.0, 90.0), release: Err(OffViews) }]) == []
		and run([{ ..at(Bool.False, Bool.True, 120.0, 90.0), on_map: Bool.False }]) == []
}

# the card in metric: a ride its meter measured reads its power, and one
# without a meter says so; in imperial, the miles; and a sport neither
# paced nor ridden reads its power when a meter measured it and leaves the
# slot out when none did
expect {
	s = { id: 1, start: 0, name: "Lakefront loop", day: "2026-11-15", sport: "Ride", dist_m: 100000.0, moving_s: 35940, watts: 250 }
	texts = |x, u, st| List.map(Map.card_lines(x, u, st), |l| l.text)
	texts(s, Metric, Ready) == ["Lakefront loop", "Ride   2026-11-15", "100.0 km   9 h 59   250 W avg", "Enter or click  open its trace      Esc  close"]
		and texts({ ..s, watts: 0, dist_m: 160934.4 }, Imperial, Ready) == ["Lakefront loop", "Ride   2026-11-15", "100.0 mi   9 h 59   no power meter", "Enter or click  open its trace      Esc  close"]
		and texts({ ..s, watts: 0 }, Metric, Ready) == ["Lakefront loop", "Ride   2026-11-15", "100.0 km   9 h 59   no power meter", "Enter or click  open its trace      Esc  close"]
		and texts({ ..s, sport: "Kayaking", watts: 0 }, Metric, Ready) == ["Lakefront loop", "Kayaking   2026-11-15", "100.0 km   9 h 59", "Enter or click  open its trace      Esc  close"]
		and texts({ ..s, sport: "Kayaking" }, Metric, Ready) == ["Lakefront loop", "Kayaking   2026-11-15", "100.0 km   9 h 59   250 W avg", "Enter or click  open its trace      Esc  close"]
}

# a run reads its pace per kilometre or per mile, a swim per 100 m and an
# erg session per 500 m in either unit, a session under an hour in minutes,
# and an unnamed session by its sport
expect {
	run = { id: 2, start: 0, name: "", day: "2026-11-14", sport: "TrailRun", dist_m: 10000.0, moving_s: 3000, watts: 300 }
	swim = { ..run, sport: "Swim", dist_m: 1500.0, moving_s: 1800 }
	row = { ..run, sport: "VirtualRow", dist_m: 5000.0, moving_s: 1200 }
	data = |x, u| (List.get(Map.card_lines(x, u, Ready), 2)).map_ok(|l| l.text)
	data(run, Metric) == Ok("10.0 km   50 min   5:00 ${Sports.pace_unit("Run").label}")
		and data({ ..run, dist_m: 16093.44, moving_s: 4800 }, Imperial) == Ok("10.0 mi   1 h 20   8:00 /mi")
		and data(swim, Imperial) == Ok("0.9 mi   30 min   2:00 /100m") and data(swim, Metric) == Ok("1.5 km   30 min   2:00 /100m")
		and data(row, Imperial) == Ok("3.1 mi   20 min   2:00 /500m")
		and (List.first(Map.card_lines(run, Metric, Ready))).map_ok(|l| l.text) == Ok("TrailRun")
		and Map.time_text(3900) == "1 h 05" and Map.time_text(0) == "-" and Map.dist_text(0.0, Metric) == "-"
		and List.map([16470, 16499, 16500, 59], Map.time_text) == ["4 h 35", "4 h 35", "4 h 35", "1 min"]
}

# the card says when its trace is on its way and when there is none
expect {
	s = { id: 1, start: 0, name: "a", day: "2026-11-15", sport: "Ride", dist_m: 1000.0, moving_s: 600, watts: 0 }
	(List.last(Map.card_lines(s, Metric, Opening))).map_ok(|l| l.text) == Ok("opening its trace...")
		and (List.last(Map.card_lines(s, Imperial, NoTrace))).map_ok(|l| l.text) == Ok("no trace to open - its stream holds nothing to plot")
}

# the route query reads watts as analyze does: an unmarked row's as
# measured, and none from a row Strava marked estimated
expect Str.contains(Db.route_page_sql, "CASE WHEN COALESCE(a.device_watts, 1) <> 0 THEN ROUND(COALESCE(a.avg_watts, 0)) ELSE 0 END")

# the picture of a doubled HiDPI display at the default UI size holds
# three of its pixels to a logical unit, one of an ordinary display one
# and a half, and a window with no width falls back to the UI scale
expect (Map.picture_zoom(2940.0, 980.0, 1.5) - 3.0).abs() < 0.001 and (Map.picture_zoom(1470.0, 980.0, 1.5) - 1.5).abs() < 0.001 and (Map.picture_zoom(2940.0, 0.0, 1.5) - 1.5).abs() < 0.001

# the map's rectangle in a target's pixels scales with the target
expect {
	px = Map.clip_px({ x: 36.0, y: 96.0, w: 908.0, h: 456.0 }, 3.0)
	(px.x - 108.0).abs() < 0.001 and (px.y - 288.0).abs() < 0.001 and (px.width - 2724.0).abs() < 0.001 and (px.height - 1368.0).abs() < 0.001
}

# every name's plate is laid before any name's text, and each plate
# covers its text's box with the placer's gap clear on every side
expect {
	named = |text, x| {
		item = { item: Scene.prose(text, 12.0, Theme.ink_muted), w: 40.0, angle: 0.0 }
		{ box: { x, y: 10.0, w: 40.0 + 2.0 * MapNames.gap, h: 12.0 + 2.0 * MapNames.gap }, region: { x, y: 10.0, w: 44.0, h: 16.0 }, item }
	}
	a = named("Oak Park", 0.0)
	b = named("Berwyn", 100.0)
	kinds = List.map(
		Map.name_layers([a, b]),
		|l|
			match l {
				Plate(p) => "plate ${p.item.item.text}"
				Name(p) => p.item.item.text
			},
	)
	pl = Map.plate(a.item, 2.0, 12.0)
	kinds == ["plate Oak Park", "plate Berwyn", "Oak Park", "Berwyn"]
		and pl.x <= 2.0 - MapNames.gap and pl.y <= 12.0 - MapNames.gap and pl.x + pl.w >= 42.0 + MapNames.gap and pl.y + pl.h >= 24.0 + MapNames.gap
		and Map.plate_c.a >= Theme.a_backing
}

# Beside the open coach panel, at the default split and with the views at
# their narrowest, a point the picture paints is laid back where the camera
# put it, on both axes, on a display packing two pixels to a point: the
# picture is painted and laid back at the whole window's size, whatever
# share of it the views hold
expect {
	full = { w: 1470.0, h: 900.0 }
	t = { w: full.w * 2.0, h: full.h * 2.0 }
	r = Map.rect({ w: 600.0, h: 900.0 })
	c = { cx: 1000.0, cy: 2000.0, mpp: 3.0 }
	back = |p| {
		k = Map.picture_zoom(t.w, full.w, 1.0)
		b = Map.picture_box(full, r, c, c)
		{ x: b.x + p.x * k * b.w / t.w, y: b.y + p.y * k * b.h / t.h }
	}
	List.all(
		[{ x: 480.0, y: 520.0 }, { x: 36.0, y: 96.0 }, { x: 700.0, y: 860.0 }],
		|p| {
			q = back(p)
			(q.x - p.x).abs() < 0.01 and (q.y - p.y).abs() < 0.01
		},
	)
}

# A picture painted before the wheel zoomed part of a notch at the pointer
# and a drag carried the map is laid back so every point it holds lands
# where the camera now puts that point, the window's corners and the
# map's own included, at a street's zoom over Chicago's projected metres
expect {
	full = { w: 980.0, h: 600.0 }
	r = Map.rect(full)
	painted = { cx: -9753000.0, cy: 5142000.0, mpp: 4.0 }
	c = Geo.pan(Geo.zoom_at(painted, r, F32.pow(1.25, 0.37), 700.0, 200.0), 30.0, -12.0)
	b = Map.picture_box(full, r, painted, c)
	List.all(
		[{ x: 0.0, y: 0.0 }, { x: r.x, y: r.y }, { x: 700.0, y: 200.0 }, { x: r.x + r.w, y: r.y + r.h }, { x: 980.0, y: 600.0 }],
		|p| {
			want = Geo.to_screen(c, r, Geo.to_world(painted, r, p.x, p.y))
			laid = { x: b.x + p.x * b.w / full.w, y: b.y + p.y * b.h / full.h }
			(laid.x - want.x).abs() < 0.5 and (laid.y - want.y).abs() < 0.5
		},
	)
}

# the map fits its routes again when the panel opens, closes or moves its
# split, and not while the panel stays as it was
expect {
	o = { ..Pane.closed, open: Bool.True }
	Map.refits(Pane.closed, o) and Map.refits(o, Pane.closed) and Map.refits(o, { ..o, split: 0.4 })
		and !(Map.refits(o, o)) and !(Map.refits(Pane.closed, { ..Pane.closed, split: 0.4 }))
}

# The row holds every whole label beside the world map button while it can,
# then every name beside it, then the first names with the open place kept
# last, then a lone button naming the open place, cut to the room; the button is filled while the list is
# open; a click picks the place under a tab, and the key steps on from the
# last place back to the first.
expect {
	full = ["Homeville 312, Dec 21", "Tripton-on-Sea 4, Dec 14", "Oldtown 9, Jun 2024"]
	short = ["Homeville", "Tripton-on-Sea", "Oldtown"]
	wide = Map.row_of(full, short, 1, 200.0, 2000.0, Bool.False)
	named = Map.row_of(full, short, 1, 200.0, 200.0 + Segmented.span(short) + Theme.chip_px + Segmented.button_w(Map.world_label, Map.globe_w) + 1.0, Bool.False)
	room = Segmented.span(["Homeville", "Oldtown"]) + Theme.chip_px + Segmented.button_w(Map.world_label, Map.globe_w)
	first = Map.row_of(full, short, 2, 200.0, 200.0 + room, Bool.False)
	listing = Map.row_of(full, short, 2, 200.0, 200.0 + room, Bool.True)
	none = Map.row_of(full, short, 0, 200.0, 200.0 + Segmented.button_w("Home...", Map.globe_w) + 1.0, Bool.False)
	labels_of = |r| List.map(r.control.segs, |s| s.label)
	on_of = |r| List.map(r.control.segs, |s| s.on)
	more_of = |r| { label: r.more.label, single: r.more.single, on: List.map(r.more.control.segs, |s| s.on) }
	all = { label: "world map", single: Bool.False, on: [Bool.False] }
	seg_x = |r, i| ((List.get(r.control.segs, i)) ?? { label: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, hit: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, on: Bool.False }).box.x + 2.0
	labels_of(wide) == full and more_of(wide) == all and wide.end > Segmented.end(wide.control) and on_of(wide) == [Bool.False, Bool.True, Bool.False]
		and labels_of(named) == short and more_of(named) == all
		and labels_of(first) == ["Homeville", "Oldtown"] and first.shown == [0, 2] and more_of(first) == { label: "world map", single: Bool.False, on: [Bool.False] } and on_of(first) == [Bool.False, Bool.True] and first.end <= 200.0 + room + 0.01
		and more_of(listing) == { label: "world map", single: Bool.False, on: [Bool.True] }
		and List.is_empty(none.control.segs) and more_of(none) == { label: "Home...", single: Bool.True, on: [Bool.False] } and none.end <= 200.0 + Segmented.button_w("Home...", Map.globe_w) + 1.0
		and Map.row_at(first, seg_x(first, 1), Theme.chip_top + 5.0) == Ok(2) and Map.row_at(first, seg_x(first, 0), Theme.chip_top + 5.0) == Ok(0) and Map.row_at(first, 100.0, Theme.chip_top + 5.0) == Err(Miss)
		and MapPlaces.next(0, 3) == 1 and MapPlaces.next(2, 3) == 0 and MapPlaces.next(5, 3) == 0 and MapPlaces.next(0, 0) == 0
}

# + and - glide by sliding the picture, as does a move to a view whose
# middle the wider view holds at most slide_zoom apart in scale; a move to
# a view off the wider one, or further apart in scale, fades
expect {
	r = Map.rect({ w: 980.0, h: 600.0 })
	a = { cx: 0.0, cy: 0.0, mpp: 40.0 }
	Map.glide_how(a, { ..a, mpp: 32.0 }, r) == Slide
		and Map.glide_how(a, { cx: 400.0 * 40.0, cy: 200.0 * 40.0, mpp: 40.0 }, r) == Slide
		and Map.glide_how(a, { cx: 500.0 * 40.0, cy: 0.0, mpp: 40.0 }, r) == Fade
		and Map.glide_how(a, { ..a, mpp: 40.0 * Map.slide_zoom }, r) == Slide
		and Map.glide_how(a, { ..a, mpp: 40.0 * Map.slide_zoom * 1.01 }, r) == Fade
		and Map.glide_how({ ..a, mpp: 40.0 * Map.slide_zoom * 1.01 }, a, r) == Fade
}

# A slide starts on the camera it left, passes half way along at half its
# time with the scale at the geometric mean, and lands on the camera it
# rests at, the picture whole throughout and painted only once it lands. A
# fade holds the camera it left while the picture falls into the ground
# over the first half, then shows where it rests while the new picture
# rises out of it, painted from the half on. Without a glide the camera is
# the one it rests at.
expect {
	from = { cx: 0.0, cy: 0.0, mpp: 10.0 }
	rest = { cx: 100.0, cy: -50.0, mpp: 1000.0 }
	half = 9
	slide = Gliding({ from, at: 100, ms: Map.glide_ms, how: Slide })
	fade = Gliding({ from, at: 100, ms: Map.glide_ms, how: Fade })
	mid = Map.glide_cam(rest, slide, 100 + half)
	near = |x, y| (x - y).abs() <= F32.max(0.01, y.abs() * 0.0001)
	Map.glide_cam(rest, slide, 100) == from and near(mid.cx, 50.0) and near(mid.mpp, 100.0) and Map.glide_cam(rest, slide, 100 + 18) == rest
		and Map.glide_alpha(slide, 100 + half) == 1.0 and !(Map.glide_rests(slide, 100 + half)) and Map.glide_rests(slide, 100 + 18)
		and Map.glide_cam(rest, fade, 100 + half - 1) == from and Map.glide_cam(rest, fade, 100 + half) == rest
		and Map.glide_alpha(fade, 100) == 1.0 and Map.glide_alpha(fade, 100 + half) < 0.01 and near(Map.glide_alpha(fade, 100 + 13), 0.4444) and Map.glide_alpha(fade, 100 + 18) == 1.0
		and !(Map.glide_rests(fade, 100 + half - 1)) and Map.glide_rests(fade, 100 + half)
		and Map.gliding(fade, 117) and !(Map.gliding(fade, 118)) and !(Map.gliding(Still, 5)) and Map.glide_cam(rest, Still, 5) == rest
}

# playback colours only what a route has travelled: nothing before its
# start, every point it has passed and the point it stands at while under
# way, the whole route once it has ended
expect {
	pts = [{ x: 0.0, y: 0.0 }, { x: 100.0, y: 0.0 }, { x: 200.0, y: 0.0 }]
	ts = [0.0, 300.0, 600.0]
	bands = [1, 2, 3]
	mid = Map.travelled(pts, ts, bands, 450.0)
	(Map.travelled(pts, ts, bands, -1.0)).pts == []
		and mid.pts == [{ x: 0.0, y: 0.0 }, { x: 100.0, y: 0.0 }, { x: 150.0, y: 0.0 }] and mid.bands == [1, 2, 3]
		and Map.travelled(pts, ts, bands, 600.0) == { pts, bands }
}
