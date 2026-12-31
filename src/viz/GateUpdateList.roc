import GateKit
import GateMap
import GatePlaces
import Map
import MapList
import MapPicker
import PlaceMap
import rr.Devices
import StateMap
import Ui
import UpdateList

# The expects of UpdateList that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateUpdateList :: [].{}

# the twenty places at the default window, the list shut or open
twenty : StateMap.PlaceList -> Ui.Model
twenty = |list| GatePlaces.on_twenty(GateKit.empty_model(GateKit.default_size), 0, list)

step : Ui.Model, Devices.Snapshot, { x : F32, y : F32 } -> UpdateList.ListStep
step = |m, d, at| UpdateList.list_step({ model: m, d, keys: d, m0: at, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })

no_clicks : UpdateList.Clicks
no_clicks = { pressed: Err(NoPress), released: Err(NoRelease) }

# the left button pressed and let go between two frames
clicked : Devices.Snapshot
clicked = {
	none = Devices.none
	{ ..none, mouse: { ..none.mouse, buttons: List.map_with_index(none.mouse.buttons, |_, i| if (i == 0) 6 else 0) } }
}

button_mid : Ui.Model -> { x : F32, y : F32 }
button_mid = |m|
	match Map.more_of(m) {
		Ok(b) => { x: b.control.box.x + b.control.box.w / 2.0, y: b.control.box.y + b.control.box.h / 2.0 }
		Err(_) => { x: -1.0, y: -1.0 }
	}

nowhere : { x : F32, y : F32 }
nowhere = { x: 5.0, y: 5.0 }

# Shut, the list opens on a click on the row's button or a typed slash,
# its highlight on the open place and not yet moved, the slash read from
# the text the layout typed; a click elsewhere, a slash on another view
# and a slash with one place alone open nothing, while two places, each
# with its tab, are enough to open it.
expect {
	shut = twenty(StateMap.list_closed)
	click = clicked
	slash = Devices.none.with_events([KeyPressed(Key7), Text("/")])
	by_click = step(shut, click, button_mid(shut))
	by_slash = step({ ..shut, map: { ..shut.map, place: 4 } }, slash, nowhere)
	with_places = |data| { ..shut, map: { ..shut.map, data } }
	two = with_places(GateMap.trip_fixture)
	by_click.opened and by_click.list.open and by_click.list.hi == 0 and !(by_click.list.moved) and by_click.open_place == -1
		and by_slash.opened and by_slash.list.hi == 4
		and !((step(shut, click, nowhere)).list.open) and !((step({ ..shut, view: 2 }, slash, nowhere)).list.open) and !((step(with_places(GateMap.map_fixture), slash, nowhere)).list.open) and (step(two, slash, nowhere)).opened and (step(two, click, button_mid(two))).opened
		and !((step(shut, Devices.none.with_key_pressed(KeySlash), nowhere)).list.open)
}

# Open, typed letters filter and move the highlight to the best match,
# accents folded; Enter opens the highlighted place and closes the list,
# but only once the highlight has moved; Escape closes it and opens
# nothing; Backspace back to nothing returns the highlight home.
expect {
	open = twenty(GatePlaces.open_list)
	typed = step(open, Devices.none.with_events([Text("LÍS")]), nowhere)
	enter = Devices.none.with_events([KeyPressed(KeyEnter)])
	back = step(twenty(typed.list), Devices.none.with_events([KeyPressed(KeyBackspace), KeyPressed(KeyBackspace), KeyPressed(KeyBackspace)]), nowhere)
	typed.list.query == "LIS" and typed.list.hi == 1 and typed.list.moved and typed.open_place == -1
		and (step(twenty(typed.list), enter, nowhere)).open_place == 1 and !((step(twenty(typed.list), enter, nowhere)).list.open)
		and (step(open, enter, nowhere)).open_place == -1 and (step(open, enter, nowhere)).list.open
		and !((step(open, Devices.none.with_events([KeyPressed(KeyEscape)]), nowhere)).list.open) and (step(open, Devices.none.with_events([KeyPressed(KeyEscape)]), nowhere)).open_place == -1
		and back.list.query == "" and back.list.hi == 0
		and (step(open, Devices.none.with_events([Text("n"), Text("p")]), nowhere)).list.query == "np"
}

# The arrows walk the matches and the page keys a rows box less a row at
# a time, held at the ends; the wheel's rows over the card scroll its rows
# and off the card leave them; a click on a row opens its place, a click
# inside the card off the rows keeps the list, and a click outside it
# closes the list.
expect {
	open = twenty(GatePlaces.open_list)
	down = step(open, Devices.none.with_events([KeyPressed(KeyDown), KeyPressed(KeyDown)]), nowhere)
	up = step(open, Devices.none.with_events([KeyPressed(KeyUp)]), nowhere)
	page = step(open, Devices.none.with_events([KeyPressed(KeyPageDown)]), nowhere)
	v = Map.list_view(open, GateKit.measure)
	card = match v {
		Ok(lv) => lv.lay.card
		Err(_) => { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
	}
	third = match v {
		Ok(lv) => (List.get(lv.rows, 2)).map_ok(|r| { x: r.box.x + 20.0, y: r.box.y + 10.0 }) ?? nowhere
		Err(_) => nowhere
	}
	field = { x: card.x + 20.0, y: card.y + 15.0 }
	click = clicked
	wheel = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: { x: card.x + 20.0, y: card.y + 120.0 }, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1, clicks: no_clicks })
	off_card = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: { x: card.x + card.w + 30.0, y: card.y + 120.0 }, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1, clicks: no_clicks })
	down.list.hi == 2 and down.list.moved and up.list.hi == 0 and page.list.hi == UpdateList.page_rows(open)
		and (step(open, click, third)).open_place == 2 and !((step(open, click, third)).list.open)
		and (step(open, click, field)).list.open and !((step(open, click, { x: card.x + card.w + 30.0, y: card.y + 30.0 })).list.open)
		and wheel.list.top == 1 and wheel.list.open and off_card.list.top == 0
		and !((step({ ..open, view: 2 }, Devices.none, nowhere)).list.open)
}

# Opening the list asks the street map to name the places it names by
# their sports, each once: their zoom-8 tiles are on their way, and a
# second opening asks for none again.
expect {
	open = twenty(GatePlaces.open_list)
	first = UpdateList.naming_asked(open)
	again = UpdateList.naming_asked({ ..open, map: { ..open.map, naming: first } })
	List.len(first.asked) == 3 and !(List.is_empty(first.keys)) and List.all(first.keys, |k| k.z == 8) and again == first
}

# The pointer moving onto a row moves the highlight to it; a pointer resting
# on a row leaves the highlight where the arrows put it.
expect {
	open = twenty({ ..GatePlaces.open_list, hi: 5, moved: Bool.True })
	third = match Map.list_view(open, GateKit.measure) {
		Ok(lv) => (List.get(lv.rows, 2)).map_ok(|r| { x: r.box.x + 20.0, y: r.box.y + 10.0 }) ?? nowhere
		Err(_) => nowhere
	}
	moving = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: third, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })
	resting = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: third, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })
	moving.list.hi == 2 and resting.list.hi == 5
}

# the list of the twenty places opened by its button at a size: at the
# default window, a Full view, the map of the places stands beside it, and
# beside the open coach panel at the default split it stands above it
opened_at : { w : F32, h : F32 } -> Ui.Model
opened_at = |sz| {
	shut = GatePlaces.on_twenty(GateKit.empty_model(sz), 0, StateMap.list_closed)
	s = step(shut, clicked, button_mid(shut))
	{ ..shut, map: { ..shut.map, list: s.list } }
}

opened_twenty : {} -> Ui.Model
opened_twenty = |_| opened_at(GateKit.default_size)

# the views' size beside the open coach panel at the default split, on the
# default window at the default text size
coach_size : { w : F32, h : F32 }
coach_size = (List.first(GateKit.panel_sizes)) ?? GateKit.default_size

# this frame's look of the map with the list, and the centre of a group
# by its members' count, the largest first among those
look_of : Ui.Model -> MapPicker.Look
look_of = |m|
	match (Map.picker_panel(m), Map.list_view(m, GateKit.measure)) {
		(Ok(p), Ok(lv)) => Map.picker_look(m, GateKit.measure, p, lv)
		_ => { groups: [], labels: [], counts: [], dim: [], hi: Err(None), open: Err(None) }
	}

centre_of : Ui.Model, [Lone, Grouped] -> { x : F32, y : F32 }
centre_of = |m, kind| {
	gs = List.keep_if((look_of(m)).groups, |g| if (kind == Lone) List.len(g.members) == 1 else List.len(g.members) > 1)
	(List.first(gs)).map_ok(|g| { x: g.x, y: g.y }) ?? { x: -1.0, y: -1.0 }
}

with_list : Ui.Model, StateMap.PlaceList -> Ui.Model
with_list = |m, l| { ..m, map: { ..m.map, list: l } }

# the map's rectangle of the open panel, and the fit of every place in it
map_of : Ui.Model -> { x : F32, y : F32, w : F32, h : F32 }
map_of = |m| (Map.picker_panel(m)).map_ok(|p| p.map) ?? { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }

fit_all : Ui.Model -> { cx : F32, cy : F32, mpp : F32 }
fit_all = |m| MapPicker.fit(m, MapList.matches("", MapList.entries_of(m)), map_of(m))

# On a Full view the list opens beside the map of every place, fitted to
# them all and still, and the map card behind keeps its camera; beside the
# open coach panel, and on a Half view with the height, it opens under the
# map, fitted the same way; on a window too short for both, the list opens
# alone, its map never fitted.
expect {
	m = opened_twenty({})
	pk = m.map.list.picker
	a = opened_at(coach_size)
	half = opened_at({ w: 800.0, h: 600.0 })
	short = GatePlaces.on_twenty(GateKit.empty_model({ w: 800.0, h: 480.0 }), 0, StateMap.list_closed)
	alone = step(short, Devices.none.with_events([Text("/")]), nowhere)
	side = |x| (Map.picker_panel(x)).map_ok(|p| p.side)
	pk.fitted and pk.views.view == fit_all(m) and pk.views.back == [] and pk.ms == 0.0 and m.map.cam == (twenty(StateMap.list_closed)).map.cam and !(m.map.moved)
		and List.len((look_of(m)).groups) > 1 and side(m) == Ok(Left)
		and a.map.list.picker.fitted and a.map.list.picker.views.view == fit_all(a) and a.map.list.picker.fit_to == { w: (map_of(a)).w, h: (map_of(a)).h } and side(a) == Ok(Top) and List.len((look_of(a)).groups) > 1
		and half.map.list.picker.fitted and side(half) == Ok(Top)
		and alone.list.open and !(alone.list.picker.fitted) and Map.picker_panel(with_list(short, alone.list)) == Err(NoPanel) and Map.arrangement(short) == Alone
}

# Typing moves the map to the places that match, and clearing the field
# returns it to the athlete's own view.
expect {
	m = opened_twenty({})
	typed = step(m, Devices.none.with_events([Text("lis")]), nowhere)
	cleared = step(with_list(m, typed.list), Devices.none.with_events([KeyPressed(KeyBackspace), KeyPressed(KeyBackspace), KeyPressed(KeyBackspace)]), nowhere)
	lisbon = MapPicker.fit(m, MapList.matches("lis", MapList.entries_of(m)), (Map.picker_panel(m)).map_ok(|p| p.map) ?? { x: 0.0, y: 0.0, w: 1.0, h: 1.0 })
	typed.list.picker.views.view == lisbon and typed.list.picker.ms == PlaceMap.move_ms and typed.list.picker.views.own == m.map.list.picker.views.own
		and cleared.list.picker.views.view == m.map.list.picker.views.own
}

# A click on a group steps into it; Escape, or a click on the sea, steps
# back out one view at a time, before Escape closes the list; a click on
# the sea with no group to step out of leaves the map as it is.
expect {
	m = opened_twenty({})
	click = clicked
	esc = Devices.none.with_events([KeyPressed(KeyEscape)])
	into = step(m, click, centre_of(m, Grouped))
	mi = with_list(m, into.list)
	back = step(mi, esc, nowhere)
	sea = (Map.picker_panel(m)).map_ok(|p| { x: p.map.x + 3.0, y: p.map.y + 3.0 }) ?? nowhere
	by_sea = step(mi, click, sea)
	into.list.open and List.len(into.list.picker.views.back) == 1 and into.list.picker.views.view != m.map.list.picker.views.view and into.list.picker.ms == PlaceMap.group_ms
		and back.list.open and back.list.picker.views.back == [] and back.list.picker.views.view == m.map.list.picker.views.view
		and by_sea.list.open and by_sea.list.picker.views.back == []
		and !((step(m, esc, nowhere)).list.open) and (step(m, click, sea)).list.open and (step(m, click, sea)).open_place == -1 and (step(m, click, sea)).list.picker.views == m.map.list.picker.views
}

# A press on the map of the places carries it with the pointer, wherever it
# began, the sea and a dot alike: the point under the press stays under the
# pointer, nothing opens or closes when the button is let go, and the drag
# never carries the box around the places off the map.
expect {
	m = opened_twenty({})
	r = map_of(m)
	held = Devices.none.with_mouse_button_down(Left)
	pressed = Devices.none.with_mouse_button_pressed(Left)
	dragged = |from, dx, dy| {
		a = step(m, pressed, from)
		b = step(with_list(m, a.list), held, { x: from.x + dx, y: from.y + dy })
		{ a, b, up: step(with_list(m, b.list), Devices.none, { x: from.x + dx, y: from.y + dy }) }
	}
	kept = |from| {
		g = dragged(from, 40.0, -25.0)
		was = PlaceMap.to_world(m.map.list.picker.views.view, r, from.x, from.y)
		is = PlaceMap.to_world(g.up.list.picker.views.view, r, from.x + 40.0, from.y - 25.0)
		mpp = m.map.list.picker.views.view.mpp
		g.a.list.open and g.b.list.open and g.up.list.open and g.a.open_place == -1 and g.b.open_place == -1 and g.up.open_place == -1
			and g.up.list.picker.leaving == Staying and g.up.list.picker.press == Idle and g.up.list.picker.views.back == []
			and (was.x - is.x).abs() < mpp and (was.y - is.y).abs() < mpp and g.up.list.picker.views.view != m.map.list.picker.views.view
	}
	far = (dragged({ x: r.x + 3.0, y: r.y + 3.0 }, 90000.0, 90000.0)).up.list.picker.views.view
	seen = |c| List.any(MapPicker.spots(m, MapList.matches("", MapList.entries_of(m))), |s| s.at.x >= c.cx - r.w * c.mpp / 2.0 and s.at.y <= c.cy + r.h * c.mpp / 2.0)
	kept({ x: r.x + 3.0, y: r.y + 3.0 }) and kept(centre_of(m, Lone)) and kept(centre_of(m, Grouped)) and seen(far)
}

# A drag of the map that runs over the list's rows leaves the highlight
# where it was, and a press on the map that is let go over a row or off the
# panel within one frame opens nothing and closes nothing.
expect {
	m = opened_at(coach_size)
	r = map_of(m)
	from = { x: r.x + 3.0, y: r.y + 3.0 }
	row = match Map.list_view(m, GateKit.measure) {
		Ok(lv) => (List.last(lv.rows)).map_ok(|x| { place: x.m.place, at: { x: x.box.x + 20.0, y: x.box.y + 10.0 } }) ?? { place: 99, at: nowhere }
		Err(_) => { place: 99, at: nowhere }
	}
	a = step(m, Devices.none.with_mouse_button_pressed(Left), from)
	over = UpdateList.list_step({ model: with_list(m, a.list), d: Devices.none.with_mouse_button_down(Left), keys: Devices.none, m0: row.at, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })
	flicked = |to| UpdateList.list_step({ model: m, d: clicked, keys: Devices.none, m0: to, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0, clicks: { pressed: Ok(from), released: Ok(to) } })
	on_row = flicked(row.at)
	off = flicked(nowhere)
	row.place != 99 and row.place != m.map.list.hi and over.list.hi == m.map.list.hi and over.list.moved == m.map.list.moved
		and on_row.list.open and on_row.open_place == -1 and off.list.open and off.open_place == -1
}

# A click on a lone dot opens its place with the open zoom: the list stays
# while the map moves, the place opens once the move has run, and a still
# window opens it at once.
expect {
	m = opened_twenty({})
	click = clicked
	dot = centre_of(m, Lone)
	start = step(m, click, dot)
	place = match start.list.picker.leaving {
		Leaving(l) => U64.to_i64_wrap(l.place)
		Staying => -1
	}
	later = |ticks| step({ ..with_list(m, start.list), tick: ticks }, Devices.none, nowhere)
	still = step({ ..m, still: Bool.True }, click, dot)
	start.list.open and start.open_place == -1 and place >= 0 and (later(10)).open_place == -1 and (later(10)).list.open and (later(21)).open_place == place and !((later(21)).list.open)
		and still.open_place == place and MapPicker.moving(start.list.picker, 5)
}

# The pointer moving onto a lone dot highlights its place's row; the wheel
# over the map zooms it at the pointer and leaves the rows where they are.
expect {
	m = opened_twenty({})
	dot = centre_of(m, Lone)
	hover = UpdateList.list_step({ model: m, d: Devices.none, keys: Devices.none, m0: dot, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })
	lone = (List.first(List.keep_if((look_of(m)).groups, |g| List.len(g.members) == 1))).map_ok(|g| (List.first(g.members)) ?? 99) ?? 99
	wheel = UpdateList.list_step({ model: m, d: Devices.none.with_mouse_wheel({ x: 0.0, y: 1.0 }), keys: Devices.none, m0: dot, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1, clicks: no_clicks })
	hover.list.hi == lone and hover.list.moved and wheel.list.top == 0 and wheel.list.picker.views.view.mpp < m.map.list.picker.views.view.mpp
}

# An arrow that carries the highlight to a place the map does not show
# steps the map back out to every place and clears its history.
expect {
	m = opened_twenty({})
	into = step(m, clicked, centre_of(m, Grouped))
	mi = with_list(m, into.list)
	downs = List.repeat(KeyPressed(KeyDown), 19)
	walked = step(mi, Devices.none.with_events(downs), nowhere)
	walked.list.hi == 19 and walked.list.picker.views.back == [] and walked.list.picker.views.view == m.map.list.picker.views.view and walked.list.picker.ms == PlaceMap.move_ms
}

# Above the list, beside the open coach panel, the map and the rows take
# the pointer as they do side by side: a click on a group steps into it and
# Escape steps back out before it closes the list; a click on the sea steps
# out; the pointer moving onto a lone dot highlights its row; the wheel
# over the map zooms it and leaves the rows, and over the rows scrolls
# them and leaves the map; a click on a row opens its place, and a click
# on a lone dot starts opening its place.
expect {
	m = opened_at(coach_size)
	click = clicked
	esc = Devices.none.with_events([KeyPressed(KeyEscape)])
	into = step(m, click, centre_of(m, Grouped))
	back = step(with_list(m, into.list), esc, nowhere)
	sea = { x: (map_of(m)).x + 3.0, y: (map_of(m)).y + 3.0 }
	by_sea = step(with_list(m, into.list), click, sea)
	dot = centre_of(m, Lone)
	lone = (List.first(List.keep_if((look_of(m)).groups, |g| List.len(g.members) == 1))).map_ok(|g| (List.first(g.members)) ?? 99) ?? 99
	hover = UpdateList.list_step({ model: m, d: Devices.none, keys: Devices.none, m0: dot, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0, clicks: no_clicks })
	zoomed = UpdateList.list_step({ model: m, d: Devices.none.with_mouse_wheel({ x: 0.0, y: 1.0 }), keys: Devices.none, m0: dot, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1, clicks: no_clicks })
	rows = match Map.list_view(m, GateKit.measure) {
		Ok(lv) => List.map(lv.rows, |r| { place: r.m.place, at: { x: r.box.x + 20.0, y: r.box.y + 10.0 } })
		Err(_) => []
	}
	third = (List.get(rows, 2)) ?? { place: 99, at: nowhere }
	scrolled = UpdateList.list_step({ model: m, d: Devices.none.with_mouse_wheel({ x: 0.0, y: 1.0 }), keys: Devices.none, m0: third.at, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1, clicks: no_clicks })
	started = step(m, click, dot)
	List.len(rows) >= 4 and (map_of(m)).y + (map_of(m)).h < third.at.y
		and into.list.open and List.len(into.list.picker.views.back) == 1 and back.list.open and back.list.picker.views.back == [] and back.list.picker.views.view == m.map.list.picker.views.view
		and by_sea.list.open and by_sea.list.picker.views.back == [] and !((step(m, esc, nowhere)).list.open)
		and hover.list.hi == lone and hover.list.moved
		and zoomed.list.top == 0 and zoomed.list.picker.views.view.mpp < m.map.list.picker.views.view.mpp
		and scrolled.list.top == 1 and scrolled.list.picker.views.view == m.map.list.picker.views.view
		and (step(m, click, third.at)).open_place == U64.to_i64_wrap(third.place) and !((step(m, click, third.at)).list.open)
		and started.list.open and started.open_place == -1 and MapPicker.moving(started.list.picker, 5)
}

# The page keys move the highlight by the rows the list shows under the
# map, less one.
expect {
	m = opened_at(coach_size)
	shown = match Map.list_view(m, GateKit.measure) {
		Ok(lv) => List.len(lv.rows)
		Err(_) => 0
	}
	shown >= 4 and UpdateList.page_rows(m) == shown - 1 and (step(m, Devices.none.with_events([KeyPressed(KeyPageDown)]), nowhere)).list.hi == shown - 1
}

# A panel that changes shape under the open list fits its map afresh: a
# Full window stepped into a group and then laid beside the open coach
# panel fits every place to the map above the list, its step into the
# group dropped, and widened again fits them to the map beside it as it
# first opened; with a filter typed, the view fits the places the filter
# keeps while the athlete's own view fits every place.
expect {
	m = opened_twenty({})
	into = step(m, clicked, centre_of(m, Grouped))
	narrowed = with_list({ ..m, win: coach_size }, into.list)
	refit = step(narrowed, Devices.none, nowhere)
	widened = step(with_list(m, refit.list), Devices.none, nowhere)
	typed = step(m, Devices.none.with_events([Text("lis")]), nowhere)
	typed_narrow = step(with_list({ ..m, win: coach_size }, typed.list), Devices.none, nowhere)
	tn = with_list({ ..m, win: coach_size }, typed_narrow.list)
	lisbon = MapPicker.fit(tn, MapList.matches("lis", MapList.entries_of(tn)), map_of(tn))
	List.len(into.list.picker.views.back) == 1
		and refit.list.open and refit.list.picker.views.back == [] and refit.list.picker.views.view == fit_all(narrowed) and refit.list.picker.views.own == fit_all(narrowed) and refit.list.picker.fit_to == { w: (map_of(narrowed)).w, h: (map_of(narrowed)).h }
		and widened.list.picker.views.view == m.map.list.picker.views.view and widened.list.picker.fit_to == m.map.list.picker.fit_to
		and typed_narrow.list.picker.views.view == lisbon and typed_narrow.list.picker.views.own == fit_all(tn) and typed_narrow.list.query == "lis"
}
