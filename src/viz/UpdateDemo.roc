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
			{ demo: i.demo, want: nothing }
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
									Err(_) => { demo: { ..demo1, shown: Unshown(i.lift, "no movement is surely this lift, so none is shown") }, want: nothing }
								}
							}
					}
				}
			}
		}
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

# the catalogue is asked for once, on the lifts view only; a lift with no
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
	first.want.catalog and first.demo.catalog == Reading and !(idle.want.catalog)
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
