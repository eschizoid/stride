import rr.Devices
import core.ConfigKeys
import Scene
import Scroll
import Settings
import StateSettings
import Ui

UpdateSettings :: [].{

	# A write the frame asks for: the key, the value (empty removes the key)
	# and the value the window held before, which the outcome says it was.
	Ask : { key : Str, value : Str, was : Str }

	# what a directive's setting asks: nothing, a row selected, or a value
	# written to it ('key=value', and 'key=' removes the key)
	Asked : [Nothing, Select(Str), Write(Str, Str)]

	asked : Str -> Asked
	asked = |s|
		if (s == "") Nothing
		else match Str.split_first(s, "=") {
			Ok(p) => Write(p.before, p.after)
			Err(_) => Select(s)
		}

	# The refusal a directive's setting earns: one the view does not show, a
	# value for the Strava connection, which is read only, or '' when it is
	# taken. The value itself is the engine's to judge.
	refusal : Ui.Model, Str -> Str
	refusal = |model, s|
		match asked(s) {
			Nothing => ""
			Select(k) => if (List.contains(Settings.keys(model), k) or ConfigKeys.sport_zone(k)) "" else "setting ${k} is not one the settings view shows"
			Write(k, _) =>
				if (k == "strava") "setting strava is read only: run stride auth in a terminal"
				else if (List.contains(Settings.keys(model), k) or ConfigKeys.sport_zone(k)) ""
				else "setting ${k} is not one the settings view writes"
		}

	# the outcomes with a write on its way for a key, its last outcome replaced
	saving : List(StateSettings.SetOutcome), Str, Str -> List(StateSettings.SetOutcome)
	saving = |os, k, v| List.append(List.keep_if(os, |o| o.key != k), { key: k, tried: v, state: Saving })

	# a write's answer folded into the outcomes, landed at `tick`
	landed : List(StateSettings.SetOutcome), Str, Str, Str, [Stored(Str), Removed, Refused(Str)], U64 -> List(StateSettings.SetOutcome)
	landed = |os, k, tried, was, answer, tick| {
		state = match answer {
			Stored(v) => Saved({ was, now: v, at: tick })
			Removed => Saved({ was, now: "", at: tick })
			Refused(why) => Refused(why)
		}
		List.append(List.keep_if(os, |o| o.key != k), { key: k, tried, state })
	}

	# text typed into a field: printable characters only, so a control key
	# never reaches a value
	typed : Str, Str -> Str
	typed = |text, more| Str.concat(text, Str.from_utf8_lossy(List.keep_if(Str.to_utf8(more), |b| b >= 32 and b != 127)))

	# the text with its last character gone, a character past ASCII whole
	backspaced : Str -> Str
	backspaced = |s| Str.from_utf8_lossy(drop_char(Str.to_utf8(s)))

	# bytes with their last character dropped: continuation bytes and the
	# byte that starts them
	drop_char : List(U8) -> List(U8)
	drop_char = |bs|
		match List.last(bs) {
			Ok(b) => if (b >= 0x80 and b < 0xC0) drop_char(List.drop_last(bs, 1)) else List.drop_last(bs, 1)
			Err(_) => []
		}

	# the key after or before the selected one, the first or last with none
	moved : List(Str), Str, I64 -> Str
	moved = |ks, sel, by| {
		n = List.len(ks)
		at = List.find_first_index(ks, |k| k == sel)
		i = match at {
			Ok(j) => if (by > 0) (if (j + 1 < n) j + 1 else j) else (if (j > 0) j - 1 else 0)
			Err(_) => if (by > 0) 0 else (if (n > 0) n - 1 else 0)
		}
		(List.get(ks, i)) ?? sel
	}

	# the option beside the one a closed set's key reads as
	picked : Ui.Model, Str, I64 -> Str
	picked = |model, k, by| {
		opts = List.map(Settings.options_of(k), |o| o.value)
		v = Settings.held(model, k)
		read = if (v == "") Settings.unset_option(k) else v
		n = List.len(opts)
		i = match List.find_first_index(opts, |o| o == read) {
			Ok(j) => if (by > 0) (if (j + 1 < n) j + 1 else j) else (if (j > 0) j - 1 else 0)
			Err(_) => if (by > 0) 0 else (if (n > 0) n - 1 else 0)
		}
		(List.get(opts, i)) ?? read
	}

	# a switch turned: the value it writes
	flipped : Ui.Model, Str -> Str
	flipped = |model, k| if (Settings.switch_on(model, k)) "off" else "on"

	# The frame's text and key presses in the order the window system
	# delivered them. Scripted input (roc-ray's --host-keys and --host-text)
	# sets the key bits and the text and records no event, so a frame with
	# none is read from those: the text, then each key a field answers.
	events_of : Devices.Snapshot -> List(Devices.Event)
	events_of = |d| {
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
			pressed = List.map(List.keep_if([KeyBackspace, KeyEnter, KeyKpEnter, KeyEscape], |k| d.is_key_pressed(k)), |k| KeyPressed(k))
			List.concat(text, pressed)
		} else {
			keyed
		}
	}

	# whether a key is typed into rather than picked or turned
	typed_key : Str -> Bool
	typed_key = |k|
		match ConfigKeys.kind_of(k) {
			Ok(Words) => Bool.True
			Ok(Whole) => Bool.True
			Ok(Decimal) => Bool.True
			_ => Bool.False
		}

	ask_of : Ui.Model, Str, Str -> Try(Ask, [NoWrite])
	ask_of = |model, k, v| Ok({ key: k, value: v, was: Settings.held(model, k) })

	# One frame of the settings view. A directive's setting selects its row
	# and, with a value, writes it. While a field is typed into, the frame's
	# text joins it, BACKSPACE takes its last character, ENTER writes it (an
	# empty field removes the key) and ESC or a click elsewhere puts it
	# down; a click on another field types into that one instead. Otherwise
	# a click types into a field, picks an option, turns a switch or
	# selects a row; up and down walk the rows, ENTER types into a field or
	# turns a switch, and left and right pick the option beside. A wheel
	# notch scrolls the list under the pointer, and a selection the keys or
	# a directive moved is brought into view. Leaving the view puts a field
	# down.
	step : { model : Ui.Model, d : Devices.Snapshot, d0 : Devices.Snapshot, view : U8, m : { x : F32, y : F32 }, setting : Str } -> { ui : StateSettings.SetUi, ask : Try(Ask, [NoWrite]) }
	step = |{ model, d, d0, view, m, setting }| {
		ui0 = model.settings.ui
		measure = Scene.measure_of(model)
		dir = match asked(setting) {
			Nothing => { ui: ui0, ask: Err(NoWrite), moved: Bool.False }
			Select(k) => { ui: { ..ui0, sel: k, edit: Idle }, ask: Err(NoWrite), moved: Bool.True }
			Write(k, v) => { ui: { ..ui0, sel: k, edit: Idle }, ask: ask_of(model, k, v), moved: Bool.True }
		}
		ui1 = dir.ui
		if view != Settings.view {
			{ ui: { ..ui1, edit: Idle }, ask: dir.ask }
		} else {
			click = d.mouse.is_button_pressed(Left)
			act = if (click) Settings.act_at(model, measure, m.x, m.y) else Err(Miss)
			r =
				match ui1.edit {
					Typing(t) => {
						evs = events_of(d0)
						folded = List.fold(
							evs,
							{ text: t.text, done: Open },
							|acc, e|
								match acc.done {
									Open =>
										match e {
											Text(s) => { ..acc, text: typed(acc.text, s) }
											KeyPressed(KeyBackspace) => { ..acc, text: backspaced(acc.text) }
											KeyPressed(KeyEnter) => { ..acc, done: Commit }
											KeyPressed(KeyKpEnter) => { ..acc, done: Commit }
											KeyPressed(KeyEscape) => { ..acc, done: Cancel }
											_ => acc
										}

									_ => acc
								},
						)
						match (folded.done, act) {
							(Commit, _) => { ui: { ..ui1, edit: Idle }, ask: ask_of(model, t.key, Str.trim(folded.text)), moved: Bool.False }
							(Cancel, _) => { ui: { ..ui1, edit: Idle }, ask: Err(NoWrite), moved: Bool.False }
							(Open, Ok(Edit(k))) if k == t.key => { ui: { ..ui1, edit: Typing({ key: k, text: folded.text }) }, ask: Err(NoWrite), moved: Bool.False }
							(Open, Ok(Edit(k))) => { ui: { ..ui1, sel: k, edit: Typing({ key: k, text: Settings.held(model, k) }) }, ask: Err(NoWrite), moved: Bool.False }
							(Open, Ok(_)) => { ui: { ..ui1, edit: Idle }, ask: Err(NoWrite), moved: Bool.False }
							(Open, Err(_)) => if (click) { ui: { ..ui1, edit: Idle }, ask: Err(NoWrite), moved: Bool.False } else { ui: { ..ui1, edit: Typing({ key: t.key, text: folded.text }) }, ask: Err(NoWrite), moved: Bool.False }
						}
					}

					Idle => {
						sel = ui1.sel
						ks = Settings.keys(model)
						by_click =
							match act {
								Ok(Edit(k)) => Ok({ ui: { ..ui1, sel: k, edit: Typing({ key: k, text: Settings.held(model, k) }) }, ask: Err(NoWrite), moved: Bool.False })
								Ok(Pick(k, v)) => Ok({ ui: { ..ui1, sel: k }, ask: if (v == Settings.held(model, k)) Err(NoWrite) else ask_of(model, k, v), moved: Bool.False })
								Ok(Flip(k)) => Ok({ ui: { ..ui1, sel: k }, ask: ask_of(model, k, flipped(model, k)), moved: Bool.False })
								Ok(Select(k)) => Ok({ ui: { ..ui1, sel: k }, ask: Err(NoWrite), moved: Bool.False })
								Err(_) => Err(NoClick)
							}
						match by_click {
							Ok(c) => c
							Err(_) =>
								if d.is_key_pressed(KeyDown) {
									{ ui: { ..ui1, sel: moved(ks, sel, 1) }, ask: Err(NoWrite), moved: Bool.True }
								} else if d.is_key_pressed(KeyUp) {
									{ ui: { ..ui1, sel: moved(ks, sel, -1) }, ask: Err(NoWrite), moved: Bool.True }
								} else if (d.is_key_pressed(KeyEnter) or d.is_key_pressed(KeyKpEnter)) and sel != "" {
									if typed_key(sel) {
										{ ui: { ..ui1, edit: Typing({ key: sel, text: Settings.held(model, sel) }) }, ask: Err(NoWrite), moved: Bool.False }
									} else {
										match ConfigKeys.kind_of(sel) {
											Ok(OnOff(_)) => { ui: ui1, ask: ask_of(model, sel, flipped(model, sel)), moved: Bool.False }
											Ok(OnOffFound) => { ui: ui1, ask: ask_of(model, sel, flipped(model, sel)), moved: Bool.False }
											_ => { ui: ui1, ask: Err(NoWrite), moved: Bool.False }
										}
									}
								} else if d.is_key_pressed(KeyLeft) or d.is_key_pressed(KeyRight) {
									by = if (d.is_key_pressed(KeyRight)) 1 else -1
									match ConfigKeys.kind_of(sel) {
										Ok(Choice(_)) => {
											v = picked(model, sel, by)
											{ ui: ui1, ask: if (v == Settings.held(model, sel)) Err(NoWrite) else ask_of(model, sel, v), moved: Bool.False }
										}

										_ => { ui: ui1, ask: Err(NoWrite), moved: Bool.False }
									}
								} else {
									{ ui: ui1, ask: Err(NoWrite), moved: Bool.False }
								}
						}
					}
				}
			ask = match dir.ask {
				Ok(a) => Ok(a)
				Err(_) => r.ask
			}
			ui2 = match ask {
				Ok(a) => { ..r.ui, outcomes: saving(r.ui.outcomes, a.key, a.value) }
				Err(_) => r.ui
			}
			wheel = Scroll.notch((d.mouse.wheel_delta()).y)
			offs = Settings.scrolled({ ..model, settings: { ..model.settings, ui: ui2 } }, measure, m.x, m.y, wheel, dir.moved or r.moved)
			{ ui: { ..ui2, off: offs.off, off2: offs.off2 }, ask }
		}
	}

	# whether the settings view has a field typed into, while which the
	# views see only the window's own chords
	typing : Ui.Model -> Bool
	typing = |model|
		model.view == Settings.view
			and (
				match model.settings.ui.edit {
					Typing(_) => Bool.True
					Idle => Bool.False
				}
			)
}

# a directive's setting selects a row, writes a value, or removes the key
expect UpdateSettings.asked("units") == Select("units") and UpdateSettings.asked("units=imperial") == Write("units", "imperial") and UpdateSettings.asked("units=") == Write("units", "") and UpdateSettings.asked("") == Nothing
expect UpdateSettings.asked("weather_place=a=b") == Write("weather_place", "a=b")

# typing keeps printable text, and BACKSPACE takes a whole character
expect UpdateSettings.typed("21", "0\n") == "210" and UpdateSettings.backspaced("Café") == "Caf" and UpdateSettings.backspaced("") == ""

# up and down walk the keys and stop at either end
expect UpdateSettings.moved(["a", "b", "c"], "", 1) == "a" and UpdateSettings.moved(["a", "b", "c"], "a", 1) == "b" and UpdateSettings.moved(["a", "b", "c"], "c", 1) == "c" and UpdateSettings.moved(["a", "b", "c"], "a", -1) == "a" and UpdateSettings.moved(["a", "b", "c"], "", -1) == "c"

# a write's answer replaces the key's last outcome: stored with what it
# was, removed as stored empty, or refused with the engine's words
expect {
	os = UpdateSettings.saving([{ key: "age", tried: "210", state: Refused("no") }], "units", "imperial")
	done = UpdateSettings.landed(os, "units", "imperial", "metric", Stored("imperial"), 9)
	List.len(done) == 2 and List.contains(done, { key: "units", tried: "imperial", state: Saved({ was: "metric", now: "imperial", at: 9 }) })
		and UpdateSettings.landed([], "units", "", "metric", Removed, 3) == [{ key: "units", tried: "", state: Saved({ was: "metric", now: "", at: 3 }) }]
		and UpdateSettings.landed([], "age", "210", "41", Refused("age takes whole years"), 3) == [{ key: "age", tried: "210", state: Refused("age takes whole years") }]
}
