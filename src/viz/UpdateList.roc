import rr.Devices
import GateKit
import GateMap
import GatePlaces
import Map
import MapList
import MapPicker
import MapPlaces
import Marks
import Notch
import PlaceMap
import Scene
import Scroll
import StateMap
import Ui
import UpdateMap
import UpdateSettings

UpdateList :: [].{
	# The map's list of places, one frame at a time: what opens it, what it
	# does with the keys and the pointer while open, the place it opens, and
	# the street-map naming its opening asks for. MapList lays it out and
	# Map draws it.
	# The keys the open list answers, and the text it takes, in the order the
	# window system delivered them. Scripted input (roc-ray's --host-keys and
	# --host-text) sets the key bits and the text and records no event, so a
	# frame with none is read from those: the text, then each key the list
	# answers.
	list_events : Devices.Snapshot -> List(Devices.Event)
	list_events = |d| {
		keyed = List.keep_if(
			d.events,
			|e|
				match e {
					KeyPressed(_) => Bool.True
					Text(_) => Bool.True
					_ => Bool.False
				},
		)
		if List.is_empty(keyed) {
			text = if (d.text_input == "") [] else [Text(d.text_input)]
			pressed = List.map(List.keep_if([KeyBackspace, KeyUp, KeyDown, KeyPageUp, KeyPageDown, KeyEnter, KeyKpEnter, KeyEscape], |k| d.is_key_pressed(k)), |k| KeyPressed(k))
			List.concat(text, pressed)
		} else {
			keyed
		}
	}

	# Whether the frame types a slash, which opens the list. The typed
	# character is read rather than the key: roc-ray names keys by where
	# they sit on a US keyboard, so the key that types a slash differs by
	# layout (Shift and 7 on a German or Spanish one), while the text is
	# the character the athlete's own layout produced.
	slash_typed : Devices.Snapshot -> Bool
	slash_typed = |d|
		List.any(
			list_events(d),
			|e|
				match e {
					Text(s) => Str.contains(s, "/")
					_ => Bool.False
				},
		)

	# the rows a page key moves the highlight by: one rows box less a row
	page_rows : Ui.Model -> U64
	page_rows = |model| {
		r = Map.rect(model.win)
		room = match Map.panel_at(model) {
			Ok(p) => MapList.rows_fit(p.list.h, List.len(model.map.data.places))
			Err(_) => MapList.rows_room(r.y + r.h - 12.0 - MapList.top_y)
		}
		if (room > 1) room - 1 else 1
	}

	# The highlight moved `by` matches from where it stands among the
	# matches, held to the first and the last; a highlight on no match
	# moves to the first.
	moved_hi : List(MapList.Match), U64, I64 -> U64
	moved_hi = |found, hi, by| {
		n = List.len(found)
		at = List.find_first_index(found, |m| m.place == hi)
		i = match at {
			Ok(j) => {
				k = U64.to_i64_wrap(j) + by
				if (k < 0) 0 else if (k >= U64.to_i64_wrap(n)) (if (n > 0) n - 1 else 0) else I64.to_u64_wrap(k)
			}
			Err(_) => 0
		}
		(List.get(found, i)).map_ok(|m| m.place) ?? hi
	}

	# the first match the rows show, moved so the highlighted one is among
	# the `room` rows shown
	kept_top : List(MapList.Match), U64, U64, U64 -> U64
	kept_top = |found, hi, top, room| {
		match List.find_first_index(found, |m| m.place == hi) {
			Ok(j) => if (j < top) j else if (j >= top + room) j + 1 - room else top
			Err(_) => top
		}
	}

	# where the frame's last left press and release happened, in the views'
	# points (UpdateCoach.clicks_of)
	Clicks : { pressed : Try({ x : F32, y : F32 }, [NoPress, OffViews]), released : Try({ x : F32, y : F32 }, [NoRelease, OffViews]) }

	# What the list does this frame: its state after, the place it opens
	# (-1 for none), and whether it opened this frame. `keys` is the input
	# the list reads its typing from, the raw input while the views have the
	# keyboard and nothing while the coach has it; `d` carries the pointer
	# and the wheel, `wheel_by` the rows the frame's wheel moves the list
	# under it by (UpdateLists.wheel_rows), and the model's tick is this
	# frame's.
	ListStep : { list : StateMap.PlaceList, open_place : I64, opened : Bool }

	list_step : { model : Ui.Model, d : Devices.Snapshot, keys : Devices.Snapshot, m0 : { x : F32, y : F32 }, moved_pointer : Bool, measure : Scene.Measure, wheel_by : I64, clicks : Clicks } -> ListStep
	list_step = |{ model, d, keys, m0, moved_pointer, measure, wheel_by, clicks }| {
		st = model.map.list
		closed = { list: StateMap.list_closed, open_place: -1, opened: Bool.False }
		click = d.mouse.is_button_pressed(Left)
		has_button = Map.more_of(model).is_ok()
		if !(Map.is_map(model.view)) or !has_button {
			closed
		} else if !(st.open) {
			if (click and Map.on_more(model, m0.x, m0.y)) or slash_typed(keys) {
				es = MapList.entries_of(model)
				found = MapList.matches("", es)
				hi = model.map.place
				opened = { ..StateMap.list_closed, open: Bool.True, hi, top: kept_top(found, hi, 0, page_rows(model) + 1) }
				{ list: { ..opened, picker: fitted({ ..model, map: { ..model.map, list: opened } }, opened.picker) }, open_place: -1, opened: Bool.True }
			} else {
				closed
			}
		} else {
			match st.picker.leaving {
				Leaving(l) => if (model.still or MapPicker.ms_since(model.tick, l.at) >= PlaceMap.leave_ms) { list: StateMap.list_closed, open_place: U64.to_i64_wrap(l.place), opened: Bool.False } else { list: st, open_place: -1, opened: Bool.False }
				Staying => open_step({ model, d, keys, m0, moved_pointer, measure, wheel_by, clicks })
			}
		}
	}

	# The picker's views fitted to the places once the panel holds a map,
	# and kept while the map keeps its size. A map of another size, as when
	# the window is resized or the coach panel opens or closes beside the
	# open list, is fitted afresh: its own view to every place, the view on
	# screen to the places a typed filter keeps, and no step into a group
	# kept.
	fitted : Ui.Model, StateMap.Picker -> StateMap.Picker
	fitted = |model, pk|
		match Map.picker_panel(model) {
			Ok(p) if !(MapPicker.fits(pk, p.map)) => {
				es = MapList.entries_of(model)
				all = MapPicker.fit(model, MapList.matches("", es), p.map)
				kept = MapList.matches(model.map.list.query, es)
				view = if (Str.trim(model.map.list.query) == "" or List.is_empty(kept)) all else MapPicker.fit(model, kept, p.map)
				{ ..pk, fitted: Bool.True, fit_to: { w: p.map.w, h: p.map.h }, views: { view, own: all, back: [] }, from: view, ms: 0.0 }
			}
			_ => pk
		}

	# The open list's frame: the typing, the keys, the pointer and the
	# wheel over the list, and over the map wherever the panel holds one.
	open_step : { model : Ui.Model, d : Devices.Snapshot, keys : Devices.Snapshot, m0 : { x : F32, y : F32 }, moved_pointer : Bool, measure : Scene.Measure, wheel_by : I64, clicks : Clicks } -> ListStep
	open_step = |{ model, d, keys, m0, moved_pointer, measure, wheel_by, clicks }| {
		st = { ..model.map.list, picker: fitted(model, model.map.list.picker) }
		tick = model.tick
		closed = { list: StateMap.list_closed, open_place: -1, opened: Bool.False }
		click = d.mouse.is_button_pressed(Left)
		es = MapList.entries_of(model)
		room = page_rows(model) + 1
		typed = List.fold(
			list_events(keys),
			{ st, done: Open, keyed: Bool.False },
			|acc, e| {
				s = acc.st
				if acc.done != Open {
					acc
				} else {
					match e {
						Text(t) => {
							q = Str.concat(s.query, MapList.ascii_of(t))
							f = MapList.matches(q, es)
							{ ..acc, st: { ..s, query: q, hi: (List.first(f)).map_ok(|m| m.place) ?? s.hi, top: 0, moved: Bool.True } }
						}
						KeyPressed(KeyBackspace) => {
							q = UpdateSettings.backspaced(s.query)
							f = MapList.matches(q, es)
							{ ..acc, st: { ..s, query: q, hi: if (q == "") model.map.place else (List.first(f)).map_ok(|m| m.place) ?? s.hi, top: 0, moved: q != "" } }
						}
						KeyPressed(KeyDown) => { ..acc, keyed: Bool.True, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, 1), moved: Bool.True } }
						KeyPressed(KeyUp) => { ..acc, keyed: Bool.True, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, -1), moved: Bool.True } }
						KeyPressed(KeyPageDown) => { ..acc, keyed: Bool.True, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, U64.to_i64_wrap(page_rows(model))), moved: Bool.True } }
						KeyPressed(KeyPageUp) => { ..acc, keyed: Bool.True, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, 0 - U64.to_i64_wrap(page_rows(model))), moved: Bool.True } }
						KeyPressed(KeyEnter) => { ..acc, done: Commit }
						KeyPressed(KeyKpEnter) => { ..acc, done: Commit }
						KeyPressed(KeyEscape) => { ..acc, done: Close }
						_ => acc
					}
				}
			},
		)
		s1 = typed.st
		found = MapList.matches(s1.query, es)
		# a key that moved the highlight brings it into the rows shown
		s2 = { ..s1, top: kept_top(found, s1.hi, s1.top, room) }
		m2 = { ..model, map: { ..model.map, list: s2 } }
		v = Map.list_view(m2, measure)
		pane = Map.picker_panel(m2)
		on_card = match (pane, v) {
			(Ok(p), _) => Marks.inside(m0.x, m0.y, p.box)
			(_, Ok(lv)) => Marks.inside(m0.x, m0.y, lv.lay.card)
			_ => Bool.False
		}
		on_map = match pane {
			Ok(p) => Marks.inside(m0.x, m0.y, p.map)
			Err(_) => Bool.False
		}
		under = match v {
			Ok(lv) => MapList.row_at(lv, m0.x, m0.y)
			Err(_) => Err(Miss)
		}
		# the wheel over the list scrolls its rows by the frame's wheel rows
		# (UpdateLists.wheel_rows); over the map it zooms the map
		wheel = if (on_card and !on_map) wheel_by else 0
		last = List.len(found) - U64.min(List.len(found), room)
		s3 = { ..s2, top: Scroll.step(s2.top, wheel, last) }
		# the pointer moving over a row highlights it, unless it is dragging
		# the map
		s4 = match under {
			Ok(p) if moved_pointer and st.picker.press == Idle => { ..s3, hi: p, moved: Bool.True }
			_ => s3
		}
		valid = List.any(found, |m| m.place == s4.hi)
		match (pane, v) {
			(Ok(p), Ok(lv)) => picker_step({ model: m2, d, clicks, m0, moved_pointer, measure, st0: st, s: s4, found, p, lv, typed: typed.done, keyed: typed.keyed, on_map, valid, room, tick })
			_ =>
				match typed.done {
					Commit => if (s4.moved and valid) { list: StateMap.list_closed, open_place: U64.to_i64_wrap(s4.hi), opened: Bool.False } else { list: s4, open_place: -1, opened: Bool.False }
					Close => closed
					Open =>
						if click {
							match under {
								Ok(p) => { list: StateMap.list_closed, open_place: U64.to_i64_wrap(p), opened: Bool.False }
								Err(_) => if (on_card) { list: s4, open_place: -1, opened: Bool.False } else closed
							}
						} else {
							{ list: s4, open_place: -1, opened: Bool.False }
						}
				}
		}
	}

	# The open list's frame with the map of the places. Typing moves the
	# map to the matches and clearing returns it to the athlete's own view;
	# an arrow or page key that carries the highlight off the map steps the
	# map back out to every place listed; the pointer moving onto a dot
	# highlights its place, and onto a group the group's first member in
	# the list's order; the wheel over the map zooms it at the pointer
	# (Notch.zoom); a left press that began on the map carries the map with
	# it while held (Map.press_step, PlaceMap.pan); a click, a press let go
	# where it began, on a lone dot opens its place with the open zoom, on a
	# group steps into it, and on the sea steps out of a group and otherwise
	# does nothing; Escape steps out of a group before it closes the list.
	picker_step : { model : Ui.Model, d : Devices.Snapshot, clicks : Clicks, m0 : { x : F32, y : F32 }, moved_pointer : Bool, measure : Scene.Measure, st0 : StateMap.PlaceList, s : StateMap.PlaceList, found : List(MapList.Match), p : MapPicker.Panel, lv : MapList.View, typed : [Open, Commit, Close], keyed : Bool, on_map : Bool, valid : Bool, room : U64, tick : U64 } -> ListStep
	picker_step = |a| {
		model = a.model
		r = a.p.map
		oy = MapPicker.oy(model)
		pk0 = a.st0.picker
		listed = MapPicker.spots(model, a.found)
		go = |pk, views, ms| if (views == pk.views) pk else MapPicker.moved_to(model, pk, r, a.tick, views, ms)
		# typing follows the matches; an arrow carries the map back out when
		# the highlight leaves it
		pk1 = if (a.s.query != a.st0.query) go(pk0, PlaceMap.filtered(pk0.views, a.s.query, listed, oy, r), PlaceMap.move_ms) else pk0
		pk2 =
			if a.keyed and a.s.hi != a.st0.hi {
				match List.get(model.map.data.places, a.s.hi) {
					Ok(pl) => go(pk1, PlaceMap.followed(pk1.views, MapPicker.placed(model, pl.anchor), listed, Str.trim(a.s.query) != "", oy, r), PlaceMap.move_ms)
					Err(_) => pk1
				}
			} else {
				pk1
			}
		now = MapPicker.cam_at(model, pk2, r, a.tick)
		lk = MapPicker.look({ ..model, map: { ..model.map, list: { ..a.s, picker: pk2 } } }, a.measure, a.p, now, a.found)
		at = MapPicker.hit_at(lk, a.m0.x, a.m0.y)
		# the pointer moving onto a dot or a group highlights its place
		s1 =
			if a.on_map and a.moved_pointer and pk0.press == Idle {
				match at {
					Lone(pl) => { ..a.s, hi: pl, moved: Bool.True, top: kept_top(a.found, pl, a.s.top, a.room) }
					Group(ms) => if (List.contains(ms, a.s.hi)) a.s else { ..a.s, hi: (List.first(ms)) ?? a.s.hi, moved: Bool.True, top: kept_top(a.found, (List.first(ms)) ?? a.s.hi, a.s.top, a.room) }
					Sea => a.s
				}
			} else {
				a.s
			}
		# the wheel over the map zooms it at the pointer, as the map card's does
		zoom = Notch.zoom(pk2.swipe, if (a.on_map) (a.d.mouse.wheel_delta()).y else 0.0, a.tick)
		pk_wheel =
			if zoom.notches == 0.0 {
				{ ..pk2, swipe: zoom.swipe }
			} else {
				c = PlaceMap.zoom_at(now, oy, r, Notch.factor(UpdateMap.notch_zoom, zoom.notches), a.m0.x, a.m0.y)
				views = { ..pk2.views, view: c, own: if (Str.trim(a.s.query) == "") c else pk2.views.own }
				{ ..pk2, views, from: c, ms: 0.0, swipe: zoom.swipe }
			}
		# a press that began on the map drags it, or clicks where it is let
		# go within a click's reach; it is judged where its event put it
		down_at = UpdateMap.press_at(a.m0, a.clicks)
		down_on_map = Marks.inside(down_at.at.x, down_at.at.y, r)
		hand = Map.press_step(pk0.press, { down: a.d.mouse.is_button_down(Left), pressed: a.d.mouse.is_button_pressed(Left), on_map: down_at.views and down_on_map, x: down_at.at.x, y: down_at.at.y, release: a.clicks.released })
		pk3 =
			match (pk0.press, hand.press) {
				(Held(was), Held(is)) if is.x != was.x or is.y != was.y => {
					c = PlaceMap.pan(MapPicker.cam_at(model, pk_wheel, r, a.tick), listed, r, is.x - was.x, is.y - was.y)
					{ ..pk_wheel, press: hand.press, views: { ..pk_wheel.views, view: c, own: if (Str.trim(a.s.query) == "") c else pk_wheel.views.own }, from: c, ms: 0.0 }
				}
				_ => { ..pk_wheel, press: hand.press }
			}
		keep = |pk| { list: { ..s1, picker: pk }, open_place: -1, opened: Bool.False }
		closed = { list: StateMap.list_closed, open_place: -1, opened: Bool.False }
		step_out = |pk|
			match PlaceMap.out(pk.views) {
				Ok(views) => keep(go(pk, views, PlaceMap.move_ms))
				Err(_) => closed
			}
		match a.typed {
			Commit => if (s1.moved and a.valid) { list: StateMap.list_closed, open_place: U64.to_i64_wrap(s1.hi), opened: Bool.False } else keep(pk3)
			Close => step_out(pk3)
			Open =>
				if hand.click.is_ok() {
					on = hand.click ?? { x: a.m0.x, y: a.m0.y }
					match MapPicker.hit_at(lk, on.x, on.y) {
						Lone(pl) => if (model.still) { list: StateMap.list_closed, open_place: U64.to_i64_wrap(pl), opened: Bool.False } else { list: { ..s1, hi: pl, picker: { ..pk3, leaving: Leaving({ place: pl, at: a.tick, from: now }) } }, open_place: -1, opened: Bool.False }
						Group(ms) => keep(go(pk3, PlaceMap.into(pk3.views, PlaceMap.fit(List.keep_if(listed, |x| List.contains(ms, x.place)), oy, r)), PlaceMap.group_ms))
						Sea =>
							match PlaceMap.out(pk3.views) {
								Ok(views) => keep(go(pk3, views, PlaceMap.move_ms))
								Err(_) => keep(pk3)
							}
					}
				} else if hand.press != Idle or !(a.d.mouse.is_button_pressed(Left)) or down_on_map {
					keep(pk3)
				} else {
					match MapList.row_at(a.lv, down_at.at.x, down_at.at.y) {
						Ok(pl) => { list: StateMap.list_closed, open_place: U64.to_i64_wrap(pl), opened: Bool.False }
						Err(_) => if (Marks.inside(down_at.at.x, down_at.at.y, a.p.box)) keep(pk3) else closed
					}
				}
		}
	}

	# whether the map with the list is moving this frame, which keeps the
	# window at its full frame rate
	moving : Ui.Model, U64 -> Bool
	moving = |model, tick| Map.list_open(model) and MapPicker.moving(model.map.list.picker, tick)

	# whether the pointer stands on a dot or a group of the map with the
	# list, which shows the pointing hand
	over_dot : Ui.Model, Scene.Measure, { x : F32, y : F32 } -> Bool
	over_dot = |model, measure, m|
		match (Map.picker_panel(model), Map.list_view(model, measure)) {
			(Ok(p), Ok(lv)) =>
				if Marks.inside(m.x, m.y, p.map) {
					match MapPicker.hit_at(Map.picker_look(model, measure, p, lv), m.x, m.y) {
						Sea => Bool.False
						_ => Bool.True
					}
				} else {
					Bool.False
				}
			_ => Bool.False
		}

	# The naming the list asks for as it opens: every place still named by
	# its sports and not asked for before has its naming tiles
	# (MapPlaces.naming_keys) joined to the keys on their way, those the
	# window already holds drawn or failed left out, since a tile that
	# landed has named what it can.
	naming_asked : Ui.Model -> StateMap.Naming
	naming_asked = |model| {
		n = model.map.naming
		fresh = List.keep_if(model.map.data.places, |p| MapPlaces.by_sport(p, model.map.names) and !(List.contains(n.asked, p.cell)))
		settled = |k|
			match List.find_first(model.map.tiles, |s| s.key == k) {
				Ok(s) =>
					match s.state {
						Drawn(_) => Bool.True
						Failed(_) => Bool.True
						_ => Bool.False
					}
				Err(_) => Bool.False
			}
		keys = List.fold(
			List.join(List.map(fresh, |p| MapPlaces.naming_keys(p, model.map.data.origin))),
			n.keys,
			|acc, k| if (List.contains(acc, k) or settled(k)) acc else List.append(acc, k),
		)
		{ asked: List.concat(n.asked, List.map(fresh, |p| p.cell)), keys }
	}

}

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
