import rr.Devices
import DemoCatalog
import DemoDraw
import Labels
import StateLifts

UpdateDemo :: [].{
	# The open lift's movement, one frame at a time. The catalogue is asked
	# for once; a lift the name table surely joins to an exercise opens its
	# clip on the body chosen, and any other says why it shows none. While it
	# shows: 1, 2 and 3 show a mistake (again, the muscles), W turns its form
	# between wrong and right, SPACE pauses, the comma slows the clip to half
	# and a quarter and back, B swaps the body, a drag over the stage turns
	# the body and the wheel over it zooms; a click on a chip asks the same
	# (Act), and on a muscle shows that muscle alone. main.roc runs the tasks the step
	# asks for and folds their answers in with `catalog_landed` and `opened`.

	# what the step asks main.roc for
	Want : { catalog : Bool, open : [NoOpen, OpenClip({ lift : Str, clip : Str, facts : DemoDraw.Facts })] }

	# The pointer over the window, in points: where it is, how far it moved
	# this frame, whether the left button is held, and the wheel's steps.
	Pointer : { x : F32, y : F32, dx : F32, dy : F32, down : Bool, wheel : F32 }

	Input : {
		demo : StateLifts.Demo,
		lift : Str,
		box : Labels.Rect,
		box_px : Labels.Rect,
		keys : Devices.Snapshot,
		pointer : Pointer,
		dt : F32,
		active : Bool,
		act : Act,
	}

	speeds : List(F32)
	speeds = [1, 0.5, 0.25]

	# the speed after `s` in the cycle the comma walks
	slower : F32 -> F32
	slower = |s| if (s > 0.75) 0.5 else if (s > 0.375) 0.25 else 1

	# a mistake shown, or the muscles again when it is the one shown
	toggled : StateLifts.Ask, Str -> StateLifts.Ask
	toggled = |ask, id|
		match ask.mistake {
			Wrong(m) | Right(m) if m == id => { ..ask, mistake: None }
			_ => { ..ask, mistake: Wrong(id) }
		}

	# the mistake's form turned: wrong to right and back
	turned : StateLifts.Ask -> StateLifts.Ask
	turned = |ask|
		match ask.mistake {
			Wrong(m) => { ..ask, mistake: Right(m) }
			Right(m) => { ..ask, mistake: Wrong(m) }
			None => ask
		}

	# the keys' change to what is asked, given the mistakes on show
	asked_by : StateLifts.Ask, List(DemoCatalog.Mistake), Devices.Snapshot -> StateLifts.Ask
	asked_by = |ask, mistakes, d| {
		pick = |i, a| match List.get(mistakes, i) {
			Ok(m) => toggled(a, m.id)
			Err(_) => a
		}
		a1 = if (d.is_key_pressed(Key1)) pick(0, ask) else if (d.is_key_pressed(Key2)) pick(1, ask) else if (d.is_key_pressed(Key3)) pick(2, ask) else ask
		a2 = if (d.is_key_pressed(KeyW)) turned(a1) else a1
		a3 = if (d.is_key_pressed(KeySpace)) { ..a2, playing: !a2.playing } else a2
		if (d.is_key_pressed(KeyComma)) { ..a3, speed: slower(a3.speed) } else a3
	}

	# What a click on one of the movement's chips asks (DemoChips): a mistake
	# shown or put away, its form, the clock, the body, or one muscle alone
	# (again, every muscle). NoAct is a frame with no such click.
	Act : [NoAct, ShowMistake(Str), Form(Bool), Slower, Pause, Body(Str), Muscle(U64)]

	# a click's change to what is asked
	acted : StateLifts.Ask, Act -> StateLifts.Ask
	acted = |ask, act|
		match act {
			ShowMistake(id) => toggled(ask, id)
			Form(right) =>
				match ask.mistake {
					Wrong(m) | Right(m) => { ..ask, mistake: if (right) Right(m) else Wrong(m) }
					None => ask
				}
			Slower => { ..ask, speed: slower(ask.speed) }
			Pause => { ..ask, playing: !ask.playing }
			Muscle(k) => { ..ask, mistake: None, muscle: if (ask.muscle == One(k)) All else One(k) }
			Body(_) | NoAct => ask
		}

	inside : Labels.Rect, F32, F32 -> Bool
	inside = |r, x, y| x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h

	view_ask : StateLifts.Ask, Labels.Rect -> { box : Labels.Rect, mistake : [None, Wrong(Str), Right(Str)], muscle : [All, One(U64), NoMuscle], playing : Bool, speed : F32 }
	view_ask = |a, box| { box, mistake: a.mistake, muscle: a.muscle, playing: a.playing, speed: a.speed }

	step : Input -> { demo : StateLifts.Demo, want : Want }
	step = |i| {
		nothing = { catalog: Bool.False, open: NoOpen }
		if !i.active {
			if (wants_catalog(i.demo)) { demo: { ..i.demo, catalog: Reading }, want: { ..nothing, catalog: Bool.True } } else { demo: i.demo, want: nothing }
		} else {
			demo0 = i.demo
			body = match i.act {
				Body(b) => b
				_ => if (i.keys.is_key_pressed(KeyB)) (if (demo0.body == "female") "male" else "female") else demo0.body
			}
			demo1 = if (body != demo0.body) { ..demo0, body, shown: Closed } else demo0
			match demo1.catalog {
				Unread => { demo: { ..demo1, catalog: Reading }, want: { ..nothing, catalog: Bool.True } }
				Reading | Unreadable(_) => { demo: demo1, want: nothing }
				Read(entries) => {
					same = |s| s.lift == i.lift
					match demo1.shown {
						Open(s, run) if same(s) => {
							ask = acted(asked_by(demo1.ask, s.mistakes, i.keys), i.act)
							over = inside(i.box, i.pointer.x, i.pointer.y)
							drag = if (over and i.pointer.down) { x: i.pointer.dx, y: i.pointer.dy } else { x: 0, y: 0 }
							run2 = DemoDraw.step(run, view_ask(ask, i.box_px), { dt: i.dt, drag_x: drag.x, drag_y: drag.y, wheel: if (over) i.pointer.wheel else 0 })
							{ demo: { ..demo1, ask, shown: Open(s, run2) }, want: nothing }
						}
						Opening(s) if same(s) => { demo: demo1, want: nothing }
						Unshown(lift, _) if lift == i.lift => { demo: demo1, want: nothing }
						_ =>
							if i.lift == "" {
								{ demo: { ..demo1, shown: Closed }, want: nothing }
							} else {
								match DemoCatalog.for_lift(entries, i.lift) {
									Ok(e) => {
										s = { lift: i.lift, name: e.name, mistakes: e.mistakes, muscles: e.muscles }
										{ demo: { ..demo1, shown: Opening(s), ask: StateLifts.no_demo.ask }, want: { ..nothing, open: OpenClip({ lift: i.lift, clip: DemoCatalog.clip_file(e, demo1.body), facts: DemoDraw.facts_of(e) }) } }
									}
									Err(_) => { demo: { ..demo1, shown: Unshown(i.lift, "no 3D movement matches this lift for certain") }, want: nothing }
								}
							}
					}
				}
			}
		}
	}

	# ── the coach's word ───────────────────────────────────────────────────
	# A directive's mistake, form and muscle, judged against the open
	# lift's movement as the catalogue has it: the mistake by its label or
	# id and the muscle by its name, case aside. What passes is the ask the
	# stage takes (Set), applied after the frame's step so a lift opened in
	# the same frame keeps it; what does not is named, with the lift's own
	# mistakes or muscles where it has some. The catalogue is read on the
	# first frame whatever the view, so a directive finds it read.
	Asked : { mistake : Str, form : Str, muscle : Str }

	Judged : { set : [Keep, Set({ mistake : [None, Wrong(Str), Right(Str)], muscle : [All, One(U64), NoMuscle] })], why : Str }

	folded : Str -> Str
	folded = |s| Str.with_ascii_lowercased(Str.trim(s))

	judge : [Unread, Reading, Read(List(DemoCatalog.Entry)), Unreadable(Str)], Str, Asked -> Judged
	judge = |catalog, lift, a| {
		asks = if (a.mistake != "") "mistake ${a.mistake}" else "muscle ${a.muscle}"
		refuse = |why| { set: Keep, why: "${asks}: ${why}" }
		if a.mistake == "" and a.muscle == "" {
			{ set: Keep, why: "" }
		} else if lift == "" {
			refuse("no lift is open")
		} else {
			match catalog {
				Unread | Reading => refuse("the movement library is still being read")
				Unreadable(w) => refuse("the movement library could not be read: ${w}")
				Read(entries) =>
					match DemoCatalog.for_lift(entries, lift) {
						Err(_) => refuse("this lift has no 3D movement")
						Ok(e) =>
							if a.mistake != "" {
								match List.find_first(e.mistakes, |m| folded(m.id) == folded(a.mistake) or folded(m.label) == folded(a.mistake)) {
									Ok(m) => {
										beside = if (a.muscle == "") "" else "muscle ${a.muscle}: a mistake is shown, and the body shows one at a time"
										{ set: Set({ mistake: if (a.form == "right") Right(m.id) else Wrong(m.id), muscle: All }), why: beside }
									}
									Err(_) => if (List.is_empty(e.mistakes)) refuse("${lift}'s movement has no mistakes to show") else refuse("not one of ${lift}'s: ${Str.join_with(List.map(e.mistakes, |m| "${m.label} (${m.id})"), ", ")}")
								}
							} else {
								match List.find_first_index(e.muscles, |m| folded(m.name) == folded(a.muscle)) {
									Ok(k) => { set: Set({ mistake: None, muscle: One(k) }), why: "" }
									Err(_) => if (List.is_empty(e.muscles)) refuse("${lift}'s movement names no muscles") else refuse("not one of ${lift}'s: ${Str.join_with(List.map(e.muscles, |m| m.name), ", ")}")
								}
							}
					}
			}
		}
	}

	# the movement's state with a judged ask taken
	with_asked : StateLifts.Demo, Judged -> StateLifts.Demo
	with_asked = |demo, j|
		match j.set {
			Set(s) => { ..demo, ask: { ..demo.ask, mistake: s.mistake, muscle: s.muscle } }
			Keep => demo
		}

	# What the stage shows, as the focus row says it: the exercise the body
	# does, the mistake in view by its label and its form, the muscle shown
	# alone, or why no movement shows.
	Seen : { exercise : Str, mistake : Str, form : Str, muscle : Str, why : Str }

	seen : StateLifts.Demo -> Seen
	seen = |demo| {
		none = { exercise: "", mistake: "", form: "", muscle: "", why: "" }
		of_shown = |s| {
			label = |id| (List.find_first(s.mistakes, |m| m.id == id)).map_ok(|m| m.label) ?? id
			m = match demo.ask.mistake {
				Wrong(id) => { mistake: label(id), form: "wrong" }
				Right(id) => { mistake: label(id), form: "right" }
				None => { mistake: "", form: "" }
			}
			muscle = match demo.ask.muscle {
				One(k) if m.mistake == "" => (List.get(s.muscles, k)).map_ok(|x| x.name) ?? ""
				_ => ""
			}
			{ ..none, exercise: s.name, mistake: m.mistake, form: m.form, muscle }
		}
		match demo.shown {
			Open(s, _) => of_shown(s)
			Opening(s) => of_shown(s)
			Unshown(_, why) => { ..none, why }
			Closed =>
				match demo.catalog {
					Unreadable(w) => { ..none, why: w }
					_ => none
				}
		}
	}

	# The catalogue asked for on a frame whatever the view: it is read once,
	# on the first frame, so a directive's mistake finds it.
	wants_catalog : StateLifts.Demo -> Bool
	wants_catalog = |demo|
		match demo.catalog {
			Unread => Bool.True
			_ => Bool.False
		}

	# The catalogue's answer.
	catalog_landed : StateLifts.Demo, Try(List(DemoCatalog.Entry), Str) -> StateLifts.Demo
	catalog_landed = |demo, r|
		match r {
			Ok(entries) => { ..demo, catalog: Read(entries) }
			Err(why) => { ..demo, catalog: Unreadable(why) }
		}

	# A clip's answer, for the lift it was opened for; an answer for a lift
	# no longer opening lands nowhere.
	opened : StateLifts.Demo, Str, Try(DemoDraw.Loaded, Str), DemoDraw.Look, Labels.Rect -> StateLifts.Demo
	opened = |demo, lift, r, look, box_px|
		match demo.shown {
			Opening(s) if s.lift == lift =>
				match r {
					Ok(loaded) => { ..demo, shown: Open(s, DemoDraw.start(loaded, look, view_ask(demo.ask, box_px), DemoDraw.paced)) }
					Err(why) => { ..demo, shown: Unshown(lift, why) }
				}
			_ => demo
		}
}

# the keys walk a mistake on and off, its form between wrong and right, the
# clock's pause and its speeds
expect {
	ask = StateLifts.no_demo.ask
	knees = UpdateDemo.toggled(ask, "knees")
	knees.mistake == Wrong("knees") and (UpdateDemo.turned(knees)).mistake == Right("knees") and (UpdateDemo.toggled(UpdateDemo.turned(knees), "knees")).mistake == None
		and (UpdateDemo.toggled(knees, "heels")).mistake == Wrong("heels") and UpdateDemo.turned(ask) == ask
		and UpdateDemo.slower(1) == 0.5 and UpdateDemo.slower(0.5) == 0.25 and UpdateDemo.slower(0.25) == 1
}

# the catalogue is asked for once, on whatever view the first frame shows,
# so a directive's mistake finds it read; a lift with no
# sure match says why and asks for no clip; a lift with one opens its clip
# on the body chosen
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	base = { demo: StateLifts.no_demo, lift: "Goblet Squat", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct }
	first = UpdateDemo.step(base)
	idle = UpdateDemo.step({ ..base, active: Bool.False })
	entries = match DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[]}]") {
		Ok(es) => es
		Err(_) => []
	}
	read = { ..StateLifts.no_demo, catalog: Read(entries) }
	opening = UpdateDemo.step({ ..base, demo: read })
	unmatched = UpdateDemo.step({ ..base, demo: read, lift: "Lawn Mower Row" })
	first.want.catalog and first.demo.catalog == Reading and idle.want.catalog and !((UpdateDemo.step({ ..base, demo: idle.demo, active: Bool.False })).want.catalog)
		and opening.want.open == OpenClip({ lift: "Goblet Squat", clip: "dumbbell-goblet-squat-female.bin", facts: { shares: [], regions: [] } })
		and unmatched.want.open == NoOpen
		and (
			match unmatched.demo.shown {
				Unshown(l, _) => l == "Lawn Mower Row"
				_ => Bool.False
			}
		)
}

# a click on a chip asks what its key does, and a click on a muscle shows
# that muscle alone, a second click every muscle again
expect {
	ask = StateLifts.no_demo.ask
	knees = UpdateDemo.acted(ask, ShowMistake("knees"))
	one = UpdateDemo.acted(knees, Muscle(1))
	knees.mistake == Wrong("knees") and (UpdateDemo.acted(knees, Form(Bool.True))).mistake == Right("knees")
		and (UpdateDemo.acted(ask, Form(Bool.True))).mistake == None
		and (UpdateDemo.acted(ask, Slower)).speed == 0.5 and (UpdateDemo.acted(ask, Pause)).playing != ask.playing
		and one.muscle == One(1) and one.mistake == None and (UpdateDemo.acted(one, Muscle(1))).muscle == All
		and UpdateDemo.acted(ask, NoAct) == ask
}

# the coach's mistake is judged against the open lift's movement: by its
# label or id, case aside, wrong unless right is asked; a muscle by its
# name; a lift with no movement, a mistake or muscle it does not have, and
# a library not yet read are each refused by name, the refusal naming the
# lift's own mistakes
expect {
	entries = match DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[{\"name\":\"Quads\",\"share\":1.0},{\"name\":\"Glutes\",\"share\":0.85}],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"},{\"id\":\"heels\",\"label\":\"Heels come off the floor\",\"region\":\"feet\"}]}]") {
		Ok(es) => es
		Err(_) => []
	}
	at = |lift, m, f, u| UpdateDemo.judge(Read(entries), lift, { mistake: m, form: f, muscle: u })
	(at("Goblet Squat", "knees cave in", "", "")).set == Set({ mistake: Wrong("knees"), muscle: All })
		and (at("Goblet Squat", "KNEES", "right", "")).set == Set({ mistake: Right("knees"), muscle: All })
		and (at("Goblet Squat", "", "", "glutes")).set == Set({ mistake: None, muscle: One(1) })
		and (at("Goblet Squat", "back rounds", "", "")).why == "mistake back rounds: not one of Goblet Squat's: Knees cave in (knees), Heels come off the floor (heels)"
		and (at("Lawn Mower Row", "knees", "", "")).why == "mistake knees: this lift has no 3D movement"
		and (at("Goblet Squat", "", "", "lats")).why == "muscle lats: not one of Goblet Squat's: Quads, Glutes"
		and (at("Goblet Squat", "knees", "", "quads")).why == "muscle quads: a mistake is shown, and the body shows one at a time"
		and (UpdateDemo.judge(Reading, "Goblet Squat", { mistake: "knees", form: "", muscle: "" })).why == "mistake knees: the movement library is still being read"
		and (at("Goblet Squat", "", "", "")).set == Keep
}

# the focus row's stage: the exercise the body does, the mistake in view by
# its label and its form, the muscle shown alone, or why none shows
expect {
	s = { lift: "Goblet Squat", name: "Dumbbell Goblet Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }], muscles: [{ name: "Quads", share: 1.0 }] }
	opening = { ..StateLifts.no_demo, shown: Opening(s) }
	UpdateDemo.seen({ ..opening, ask: { ..opening.ask, mistake: Right("knees") } }) == { exercise: "Dumbbell Goblet Squat", mistake: "Knees cave in", form: "right", muscle: "", why: "" }
		and UpdateDemo.seen({ ..opening, ask: { ..opening.ask, muscle: One(0) } }) == { exercise: "Dumbbell Goblet Squat", mistake: "", form: "", muscle: "Quads", why: "" }
		and UpdateDemo.seen({ ..StateLifts.no_demo, shown: Unshown("Lawn Mower Row", "no 3D movement matches this lift for certain") }) == { exercise: "", mistake: "", form: "", muscle: "", why: "no 3D movement matches this lift for certain" }
		and (UpdateDemo.with_asked(opening, UpdateDemo.judge(Read([]), "", { mistake: "", form: "", muscle: "" }))).ask == opening.ask and (UpdateDemo.with_asked(opening, { set: Set({ mistake: Wrong("knees"), muscle: All }), why: "" })).ask.mistake == Wrong("knees")
}
