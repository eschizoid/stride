import rr.Devices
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
		r = Map.rect_of(model)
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
