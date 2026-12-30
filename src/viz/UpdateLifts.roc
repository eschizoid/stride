import core.Bus
import rr.Devices
import LiftFacts
import LiftList
import LiftPage
import MapList
import Marks
import Scene
import Scroll
import StateLifts
import Ui

UpdateLifts :: [].{
	# The lifts page, one frame at a time: a click on a row opens its lift,
	# up and down or N open the next lift in the list's order or the one
	# before it, the wheel over the list scrolls it, and a slash opens the
	# find field, whose letters keep the lifts that match and open the best
	# of them, ENTER keeping the field's choice and ESC closing it. A
	# directive's lift opens that lift. LiftList lays the list out and
	# Strength draws the page.

	# whether the find field takes the keyboard this frame, as a settings
	# field does: the views see only the window's keys, and ESC closes the
	# field rather than quitting
	finding : Ui.Model -> Bool
	finding = |model| model.view == 9 and model.lifts.find.on

	# The lift a directive names, as logged (core.Bus.lift_named), when it
	# names one the window holds.
	asked : Ui.Model, Str -> Try(Str, [None])
	asked = |model, lift|
		if (lift == "") Err(None)
		else match Bus.lift_named(names(model), lift) {
			Ok(n) => Ok(n)
			Err(_) => Err(None)
		}

	# the refusal a directive's lift earns against the lifts the window holds
	refusal : Ui.Model, Str -> Str
	refusal = |model, lift| Bus.lift_refusal(names(model), lift)

	names : Ui.Model -> List(Str)
	names = |model| List.map(model.lifts.strength.lifts, |l| l.exercise)

	# The lift `by` steps from the open one through the list's order or the
	# field's matches, held to the first and the last; with no open lift
	# among them, the first.
	stepped : List(Str), Str, I64 -> Str
	stepped = |ls, open, by| {
		n = List.len(ls)
		i = match List.find_first_index(ls, |x| x == open) {
			Ok(j) => {
				k = U64.to_i64_wrap(j) + by
				if (k < 0) 0 else if (k >= U64.to_i64_wrap(n)) (if (n > 0) n - 1 else 0) else I64.to_u64_wrap(k)
			}
			Err(_) => 0
		}
		(List.get(ls, i)) ?? open
	}

	# The frame's step. `keys` carries the typing: the raw input while the
	# views have the keyboard, nothing while the coach has it; `d` carries
	# the pointer and the wheel, `wheel_by` the rows the frame's wheel moves
	# the list under it by (UpdateLists.wheel_rows), and `lift` a
	# directive's lift, "" when none came.
	step : { model : Ui.Model, d : Devices.Snapshot, keys : Devices.Snapshot, m0 : { x : F32, y : F32 }, view : U8, wheel_by : I64, lift : Str, measure : Scene.Measure } -> StateLifts.State
	step = |{ model, d, keys, m0, view, wheel_by, lift, measure }| {
		st = model.lifts
		at_lift = match asked(model, lift) {
			Ok(n) => { ..st, open: n, find: { on: Bool.False, query: "", before: "" } }
			Err(_) => st
		}
		if view != 9 {
			at_lift
		} else {
			m = { ..model, lifts: at_lift }
			open = (LiftPage.open_lift(m)).map_ok(|l| l.exercise) ?? ""
			s1 = if (at_lift.find.on) typed(m, keys, open) else keyed(m, d, keys, open)
			m1 = { ..model, lifts: s1 }
			# a click on a row opens its lift, and the wheel over the list's card
			# scrolls it, clamped to its ends; the list is laid out, its foot
			# included, only on a frame that clicks or turns the wheel over it
			click = d.mouse.is_button_pressed(Left)
			# the list's card as the page draws it
			card = (LiftFacts.page(m1)).list
			over = Marks.inside(m0.x, m0.y, card)
			acted = over and (click or wheel_by != 0)
			s3 =
				if acted {
					v = LiftList.view(m1, measure, card)
					s2 = match (click, LiftList.row_at(v, m0.x, m0.y)) {
						(Bool.True, Ok(n)) => { ..s1, open: n }
						_ => s1
					}
					if (wheel_by != 0) { ..s2, off: Scroll.step(v.off, wheel_by, v.last) } else s2
				} else {
					s1
				}
			# a key or a directive that moved the open lift brings its row into
			# view; a scroll leaves the open row where the athlete put it
			moved = s3.open != st.open or s3.find != st.find
			if (moved) { ..s3, off: LiftList.kept_off({ ..model, lifts: s3 }, measure, (LiftFacts.page({ ..model, lifts: s3 })).list) } else s3
		}
	}

	# The keys the find field answers and the text it takes, in the order
	# the window system delivered them; scripted input (roc-ray's
	# --host-keys and --host-text) records no event, so a frame with none is
	# read from the text and the key bits, as the map's list reads them.
	events : Devices.Snapshot -> List(Devices.Event)
	events = |d| {
		got = List.keep_if(
			d.events,
			|e|
				match e {
					KeyPressed(_) => Bool.True
					Text(_) => Bool.True
					_ => Bool.False
				},
		)
		if List.is_empty(got) {
			text = if (d.text_input == "") [] else [Text(d.text_input)]
			pressed = List.map(List.keep_if([KeyBackspace, KeyUp, KeyDown, KeyEnter, KeyKpEnter, KeyEscape], |k| d.is_key_pressed(k)), |k| KeyPressed(k))
			List.concat(text, pressed)
		} else {
			got
		}
	}

	# whether the frame types a slash, by the character typed, which the
	# athlete's own layout produced
	slash_typed : Devices.Snapshot -> Bool
	slash_typed = |d|
		List.any(
			events(d),
			|e|
				match e {
					Text(s) => Str.contains(s, "/")
					_ => Bool.False
				},
		)

	# the field's letters with the last taken back; the field keeps ASCII
	# alone (MapList.ascii_of), a byte a letter
	backspaced : Str -> Str
	backspaced = |q| Str.from_utf8_lossy(List.drop_last(Str.to_utf8(q), 1))

	# the frame's keys while the find field is closed: a slash opens it,
	# down or N the next lift, up the one before it
	keyed : Ui.Model, Devices.Snapshot, Devices.Snapshot, Str -> StateLifts.State
	keyed = |model, d, keys, open| {
		st = model.lifts
		ls = LiftList.steps(model)
		if slash_typed(keys) {
			{ ..st, open, find: { on: Bool.True, query: "", before: open } }
		} else if d.is_key_pressed(KeyDown) or d.is_key_pressed(KeyN) {
			{ ..st, open: stepped(ls, open, 1) }
		} else if d.is_key_pressed(KeyUp) {
			{ ..st, open: stepped(ls, open, -1) }
		} else {
			st
		}
	}

	# The frame's keys while the find field is open, in the order the window
	# system delivered them: a letter joins the field and opens the best
	# match, backspace takes the last letter back, up and down step among
	# the matches, ENTER closes the field on the lift it opened, and ESC
	# closes it on the lift open before the slash opened it.
	typed : Ui.Model, Devices.Snapshot, Str -> StateLifts.State
	typed = |model, keys, open0|
		(
			List.fold(
				events(keys),
				{ st: { ..model.lifts, open: open0 }, done: Bool.False },
				|acc, e| {
					s = acc.st
					best = |q| (List.first(LiftList.found(s.strength, q))).map_ok(|l| l.exercise) ?? s.open
					steps = |q| List.map(LiftList.found(s.strength, q), |l| l.exercise)
					if acc.done {
						acc
					} else {
						match e {
							Text(t) => {
								q = Str.concat(s.find.query, MapList.ascii_of(t))
								{ ..acc, st: { ..s, open: best(q), find: { ..s.find, on: Bool.True, query: q } } }
							}
							KeyPressed(KeyBackspace) => {
								q = backspaced(s.find.query)
								{ ..acc, st: { ..s, open: if (q == "") s.open else best(q), find: { ..s.find, on: Bool.True, query: q } } }
							}
							KeyPressed(KeyDown) => { ..acc, st: { ..s, open: stepped(steps(s.find.query), s.open, 1) } }
							KeyPressed(KeyUp) => { ..acc, st: { ..s, open: stepped(steps(s.find.query), s.open, -1) } }
							KeyPressed(KeyEnter) => { st: { ..s, find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
							KeyPressed(KeyKpEnter) => { st: { ..s, find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
							KeyPressed(KeyEscape) => { st: { ..s, open: if (s.find.before == "") s.open else s.find.before, find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
							_ => acc
						}
					}
				},
			)
		).st
}

# a key steps through the list's order held to its ends, and an open lift
# not among the steps starts from the first
expect UpdateLifts.stepped(["a", "b", "c"], "b", 1) == "c" and UpdateLifts.stepped(["a", "b", "c"], "c", 1) == "c" and UpdateLifts.stepped(["a", "b", "c"], "a", -1) == "a" and UpdateLifts.stepped(["a", "b", "c"], "z", 1) == "a" and UpdateLifts.stepped([], "z", 1) == "z"
