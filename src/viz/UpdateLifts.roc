import core.Bus
import rr.Devices
import Db
import LiftFacts
import LiftList
import LiftPage
import LiftPicks
import MapList
import Marks
import Scene
import Scroll
import StateLifts
import Ui

UpdateLifts :: [].{
	# The lifts page, one frame at a time: a click on the switch picks the
	# athlete's own lifts or the coach's picks, a click on a row opens its lift
	# or its exercise,
	# up and down or N open the next lift in the list's order or the one
	# before it, the wheel over the list scrolls it, and a slash opens the
	# find field, whose letters keep the lifts that match and open the best
	# of them, ENTER keeping the field's choice and ESC closing it; on the
	# coach's picks the keys step through the picks and the field finds in
	# the whole library (LiftPicks). A directive's lift opens that lift on
	# the athlete's own, and its exercise that exercise on the coach's picks. LiftList lays the list out and
	# Strength draws the page.

	# whether the find field takes the keyboard this frame, as a settings
	# field does: the views see only the window's keys, and ESC closes the
	# field rather than quitting
	finding : Ui.Model -> Bool
	finding = |model| model.view == 9 and model.lifts.find.on

	# Whether a steer waits: while a field takes the athlete's typing (a
	# settings value, the map's list, the lifts find field) a switch of view
	# would turn the rest of what they type into the window's keys, R, U and
	# S as commands and ESC as quit, and while a recording the athlete
	# started runs (athlete_recording) it would cut what they record. A new
	# set of picks and every directive that moves the page land on the first
	# poll after.
	steer_held : { settings : Bool, map_list : Bool, lifts_find : Bool, recording : Bool } -> Bool
	steer_held = |t| t.settings or t.map_list or t.lifts_find or t.recording

	# a recording a steer waits out: one running that the athlete started
	# with V; one a directive started, as a recorded tour, holds nothing
	athlete_recording : Bool, Bool -> Bool
	athlete_recording = |active, by_key| active and by_key

	# what a held directive's row says while it waits, so a coach whose
	# request is still pending, or went stale, knows why and sends it again
	held_note : { settings : Bool, map_list : Bool, lifts_find : Bool, recording : Bool } -> Str
	held_note = |t| {
		field = if (t.settings) "a settings value" else if (t.map_list) "the map's list of places" else if (t.lifts_find) "the lifts find field" else ""
		if (field != "") "held while the athlete types in ${field}; it applies when they stop" else if (t.recording) "held while a recording runs; it applies when it stops" else ""
	}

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
	# the list under it by (UpdateLists.wheel_rows), `lift` a directive's
	# lift and `exercise` a directive's exercise the page takes, "" when none
	# came.
	step : { model : Ui.Model, d : Devices.Snapshot, keys : Devices.Snapshot, m0 : { x : F32, y : F32 }, view : U8, wheel_by : I64, lift : Str, exercise : Str, measure : Scene.Measure } -> StateLifts.State
	step = |{ model, d, keys, m0, view, wheel_by, lift, exercise, measure }| {
		st = model.lifts
		at_lift = match asked(model, lift) {
			Ok(n) => { ..st, mode: Yours, open: n, find: closed }
			Err(_) => if (exercise != "") LiftPicks.directed(st, exercise) else st
		}
		click = d.mouse.is_button_pressed(Left)
		switched = if (view == 9 and click) LiftPage.mode_at(measure, { ..model, lifts: at_lift }, m0.x, m0.y) else Err(Miss)
		if view != 9 {
			at_lift
		} else if switched.is_ok() {
			# a click on the switch picks its mode, the find field closed
			{ ..at_lift, mode: switched ?? at_lift.mode, find: closed }
		} else {
			m = { ..model, lifts: at_lift }
			open = LiftList.open_key(m)
			s1 = if (at_lift.find.on) typed(m, keys, open) else keyed(m, d, keys, open)
			m1 = { ..model, lifts: s1 }
			# a click on a row opens its lift or its exercise, and the wheel over
			# the list's card scrolls it, clamped to its ends; the list is laid
			# out, its foot included, only on a frame that clicks or turns the
			# wheel over it
			# the list's card as the page draws it
			card = (LiftFacts.page(m1)).list
			over = Marks.inside(m0.x, m0.y, card)
			acted = over and (click or wheel_by != 0)
			s3 =
				if acted {
					v = LiftList.view(m1, measure, card)
					s2 = match (click, LiftList.row_at(v, m0.x, m0.y)) {
						(Bool.True, Ok(n)) => with_open(s1, n)
						_ => s1
					}
					if (wheel_by != 0) { ..s2, off: Scroll.step(v.off, wheel_by, v.last) } else s2
				} else {
					s1
				}
			# a key or a directive that moved the open lift brings its row into
			# view; a scroll leaves the open row where the athlete put it
			moved = s3.open != st.open or s3.find != st.find or s3.exercise != st.exercise or s3.mode != st.mode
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

	closed : { on : Bool, query : Str, before : Str }
	closed = { on: Bool.False, query: "", before: "" }

	# what a key or a click opens: on the athlete's own lifts a lift by its
	# name, on the coach's picks an exercise by its id
	with_open : StateLifts.State, Str -> StateLifts.State
	with_open = |st, key| if (st.mode == Suggested) { ..st, exercise: key } else { ..st, open: key }

	open_of : StateLifts.State -> Str
	open_of = |st| if (st.mode == Suggested) st.exercise else st.open

	# the find field's matches for its letters, best first: the lifts ever
	# logged, or on the coach's picks every exercise of the library
	matching : StateLifts.State, Str -> List(Str)
	matching = |st, q| if (st.mode == Suggested) List.map(LiftPicks.found(q), |e| e.id) else List.map(LiftList.found(st.strength, q), |l| l.exercise)

	# the frame's keys while the find field is closed: a slash opens it,
	# down or N the next lift or pick, up the one before it
	keyed : Ui.Model, Devices.Snapshot, Devices.Snapshot, Str -> StateLifts.State
	keyed = |model, d, keys, open| {
		st = model.lifts
		ls = LiftList.steps(model)
		if slash_typed(keys) {
			{ ..with_open(st, open), find: { on: Bool.True, query: "", before: open } }
		} else if d.is_key_pressed(KeyDown) or d.is_key_pressed(KeyN) {
			with_open(st, stepped(ls, open, 1))
		} else if d.is_key_pressed(KeyUp) {
			with_open(st, stepped(ls, open, -1))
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
				{ st: with_open(model.lifts, open0), done: Bool.False },
				|acc, e| {
					s = acc.st
					now = open_of(s)
					steps = |q| matching(s, q)
					best = |q| (List.first(steps(q))) ?? now
					if acc.done {
						acc
					} else {
						match e {
							Text(t) => {
								q = Str.concat(s.find.query, MapList.ascii_of(t))
								{ ..acc, st: { ..with_open(s, best(q)), find: { ..s.find, on: Bool.True, query: q } } }
							}
							KeyPressed(KeyBackspace) => {
								q = backspaced(s.find.query)
								{ ..acc, st: { ..with_open(s, if (q == "") now else best(q)), find: { ..s.find, on: Bool.True, query: q } } }
							}
							KeyPressed(KeyDown) => { ..acc, st: with_open(s, stepped(steps(s.find.query), now, 1)) }
							KeyPressed(KeyUp) => { ..acc, st: with_open(s, stepped(steps(s.find.query), now, -1)) }
							KeyPressed(KeyEnter) => { st: { ..s, find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
							KeyPressed(KeyKpEnter) => { st: { ..s, find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
							KeyPressed(KeyEscape) => { st: { ..with_open(s, if (s.find.before == "" and s.mode == Yours) now else s.find.before), find: { on: Bool.False, query: "", before: "" } }, done: Bool.True }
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

# a key or a click opens a lift on the athlete's own lifts and an exercise
# on the coach's picks, and the find field there searches the library
expect {
	st = StateLifts.initial(Db.empty_strength_view)
	sug = { ..st, mode: Suggested }
	(UpdateLifts.with_open(st, "Squat")).open == "Squat" and (UpdateLifts.with_open(sug, "barbell-squat")).exercise == "barbell-squat" and (UpdateLifts.with_open(sug, "x")).open == ""
		and UpdateLifts.open_of(UpdateLifts.with_open(sug, "x")) == "x"
		and List.contains(List.take_first(UpdateLifts.matching(sug, "barbell squat"), 5), "barbell-squat")
		and List.is_empty(UpdateLifts.matching(st, "barbell squat"))
}

# a steer waits while any field takes the typing or a recording runs, and
# only then, and a held request says which
expect {
	none = { settings: Bool.False, map_list: Bool.False, lifts_find: Bool.False, recording: Bool.False }
	!(UpdateLifts.steer_held(none))
		and UpdateLifts.steer_held({ ..none, settings: Bool.True })
		and UpdateLifts.steer_held({ ..none, map_list: Bool.True })
		and UpdateLifts.steer_held({ ..none, lifts_find: Bool.True })
		and UpdateLifts.steer_held({ ..none, recording: Bool.True })
		and UpdateLifts.held_note(none) == "" and UpdateLifts.held_note({ ..none, settings: Bool.True }) == "held while the athlete types in a settings value; it applies when they stop"
		and UpdateLifts.held_note({ ..none, map_list: Bool.True }) == "held while the athlete types in the map's list of places; it applies when they stop"
		and UpdateLifts.held_note({ ..none, lifts_find: Bool.True }) == "held while the athlete types in the lifts find field; it applies when they stop"
		and UpdateLifts.held_note({ ..none, recording: Bool.True }) == "held while a recording runs; it applies when it stops"
}

# a recording the coach started lets the next view change through, one the
# athlete started with V holds it, and typing holds it whoever started the
# recording
expect {
	none = { settings: Bool.False, map_list: Bool.False, lifts_find: Bool.False, recording: Bool.False }
	coach_rec = { ..none, recording: UpdateLifts.athlete_recording(Bool.True, Bool.False) }
	athlete_rec = { ..none, recording: UpdateLifts.athlete_recording(Bool.True, Bool.True) }
	!(UpdateLifts.steer_held(coach_rec)) and UpdateLifts.steer_held(athlete_rec)
		and UpdateLifts.steer_held({ ..coach_rec, settings: Bool.True })
		and !(UpdateLifts.athlete_recording(Bool.False, Bool.True))
}
