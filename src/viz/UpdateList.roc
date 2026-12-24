import rr.Devices
import GateKit
import GatePlaces
import Map
import MapList
import MapPlaces
import Marks
import Scene
import Scroll
import StateMap
import Ui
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
		room = MapList.rows_room(r.y + r.h - 12.0 - MapList.top_y)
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

	# What the list does this frame: its state after, the place it opens
	# (-1 for none), and whether it opened this frame. `keys` is the input
	# the list reads its typing from, the raw input while the views have the
	# keyboard and nothing while the coach has it; `d` carries the pointer,
	# and `wheel_by` the rows the frame's wheel moves the list under it by
	# (UpdateLists.wheel_rows).
	ListStep : { list : StateMap.PlaceList, open_place : I64, opened : Bool }

	list_step : { model : Ui.Model, d : Devices.Snapshot, keys : Devices.Snapshot, m0 : { x : F32, y : F32 }, moved_pointer : Bool, measure : Scene.Measure, wheel_by : I64 } -> ListStep
	list_step = |{ model, d, keys, m0, moved_pointer, measure, wheel_by }| {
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
				{ list: { open: Bool.True, query: "", hi, top: kept_top(found, hi, 0, page_rows(model) + 1), moved: Bool.False }, open_place: -1, opened: Bool.True }
			} else {
				closed
			}
		} else {
			es = MapList.entries_of(model)
			room = page_rows(model) + 1
			typed = List.fold(
				list_events(keys),
				{ st, done: Open },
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
							KeyPressed(KeyDown) => { ..acc, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, 1), moved: Bool.True } }
							KeyPressed(KeyUp) => { ..acc, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, -1), moved: Bool.True } }
							KeyPressed(KeyPageDown) => { ..acc, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, U64.to_i64_wrap(page_rows(model))), moved: Bool.True } }
							KeyPressed(KeyPageUp) => { ..acc, st: { ..s, hi: moved_hi(MapList.matches(s.query, es), s.hi, 0 - U64.to_i64_wrap(page_rows(model))), moved: Bool.True } }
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
			v = Map.list_view({ ..model, map: { ..model.map, list: s2 } }, measure)
			on_card = match v {
				Ok(lv) => Marks.inside(m0.x, m0.y, lv.lay.card)
				Err(_) => Bool.False
			}
			under = match v {
				Ok(lv) => MapList.row_at(lv, m0.x, m0.y)
				Err(_) => Err(Miss)
			}
			# the wheel over the card scrolls its rows by the frame's wheel rows
			# (UpdateLists.wheel_rows)
			wheel = if (on_card) wheel_by else 0
			last = List.len(found) - U64.min(List.len(found), room)
			s3 = { ..s2, top: Scroll.step(s2.top, wheel, last) }
			# the pointer moving over a row highlights it
			s4 = match under {
				Ok(p) if moved_pointer => { ..s3, hi: p, moved: Bool.True }
				_ => s3
			}
			valid = List.any(found, |m| m.place == s4.hi)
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
step = |m, d, at| UpdateList.list_step({ model: m, d, keys: d, m0: at, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 0 })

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
# and a slash where every place has a tab open nothing.
expect {
	shut = twenty(StateMap.list_closed)
	click = Devices.none.with_mouse_button_pressed(Left)
	slash = Devices.none.with_events([KeyPressed(Key7), Text("/")])
	by_click = step(shut, click, button_mid(shut))
	by_slash = step({ ..shut, map: { ..shut.map, place: 4 } }, slash, nowhere)
	wide = GatePlaces.on_twenty(GateKit.empty_model({ w: 2560.0, h: 1440.0 }), 0, StateMap.list_closed)
	by_click.opened and by_click.list.open and by_click.list.hi == 0 and !(by_click.list.moved) and by_click.open_place == -1
		and by_slash.opened and by_slash.list.hi == 4
		and !((step(shut, click, nowhere)).list.open) and !((step({ ..shut, view: 2 }, slash, nowhere)).list.open) and !((step(wide, slash, nowhere)).list.open)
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
	click = Devices.none.with_mouse_button_pressed(Left)
	wheel = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: { x: card.x + 20.0, y: card.y + 120.0 }, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1 })
	off_card = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: { x: card.x + card.w + 30.0, y: card.y + 120.0 }, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 1 })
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
	moving = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: third, moved_pointer: Bool.True, measure: GateKit.measure, wheel_by: 0 })
	resting = UpdateList.list_step({ model: open, d: Devices.none, keys: Devices.none, m0: third, moved_pointer: Bool.False, measure: GateKit.measure, wheel_by: 0 })
	moving.list.hi == 2 and resting.list.hi == 5
}
