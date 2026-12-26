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
		# whether a field takes the keys, as the lifts page's find field does
		typing : Bool,
		# whether this frame came at the rate the movement asked for, so its
		# time can judge the machine (plays_on)
		paced : Bool,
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

	# The window's focus: Here while it has it, Away from the tick it lost it.
	away_after : [Here, Away(U64)], Bool, U64 -> [Here, Away(U64)]
	away_after = |a, focused, tick|
		if focused {
			Here
		} else {
			match a {
				Away(t) => Away(t)
				Here => Away(tick)
			}
		}

	# how long a window without the focus keeps the movement playing, in
	# ticks of a sixtieth of a second: half a minute
	away_ticks : U64
	away_ticks = 1800

	# Whether the movement plays on this frame: it is open on the lifts
	# page, not paused, the window is not minimised, and it has the focus
	# or lost it less than away_ticks ago. While it plays the window keeps
	# its full rate, and only then are its frames judged for the lighter
	# body (DemoDraw.paced_by); a frame slowed on purpose says nothing of
	# the machine.
	plays_on : StateLifts.Demo, { on_page : Bool, minimized : Bool, tick : U64 } -> Bool
	plays_on = |d, w| {
		open = match d.shown {
			Open(_, _) => Bool.True
			_ => Bool.False
		}
		plays({ open, playing: d.ask.playing, away: d.away, on_page: w.on_page, minimized: w.minimized, tick: w.tick })
	}

	plays : { open : Bool, playing : Bool, away : [Here, Away(U64)], on_page : Bool, minimized : Bool, tick : U64 } -> Bool
	plays = |p| {
		here = match p.away {
			Here => Bool.True
			Away(t) => p.tick - U64.min(p.tick, t) < away_ticks
		}
		p.on_page and !(p.minimized) and p.open and p.playing and here
	}

	# Whether the movement's state has nothing left to land: the catalogue
	# read or refused, no clip opening, and an open movement with a whole
	# pose in a picture of its own. A still window waits for this before it
	# captures the lifts page (Still.still_settled).
	settled : StateLifts.Demo -> Bool
	settled = |d| {
		read = match d.catalog {
			Unread | Reading => Bool.False
			_ => Bool.True
		}
		landed = match d.shown {
			Opening(_) => Bool.False
			Open(_, run) =>
				DemoDraw.settled(run)
					and (
						match d.target {
							Target(_) | Refused(_) => Bool.True
							NoTarget => Bool.False
						}
					)
			_ => Bool.True
		}
		read and landed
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
			keys = if (i.typing) Devices.none else i.keys
			body = match i.act {
				Body(b) => b
				_ => if (keys.is_key_pressed(KeyB)) (if (demo0.body == "female") "male" else "female") else demo0.body
			}
			demo1 = if (body != demo0.body) { ..demo0, body, shown: Closed } else demo0
			match demo1.catalog {
				Unread => { demo: { ..demo1, catalog: Reading }, want: { ..nothing, catalog: Bool.True } }
				Reading | Unreadable(_) => { demo: demo1, want: nothing }
				Read(entries) => {
					same = |s| s.lift == i.lift
					match demo1.shown {
						Open(s, run) if same(s) => {
							ask = acted(asked_by(demo1.ask, s.mistakes, keys), i.act)
							over = inside(i.box, i.pointer.x, i.pointer.y)
							drag = if (over and i.pointer.down) { x: i.pointer.dx, y: i.pointer.dy } else { x: 0, y: 0 }
							run2 = DemoDraw.step(run, view_ask({ ..ask, playing: ask.playing and i.paced }, i.box_px), { dt: i.dt, drag_x: drag.x, drag_y: drag.y, wheel: if (over) i.pointer.wheel else 0, paced: i.paced })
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
										clip = DemoCatalog.clip_file(e, demo1.body)
										s = { lift: i.lift, clip, name: e.name, mistakes: e.mistakes, muscles: e.muscles }
										{ demo: { ..demo1, shown: Opening(s), ask: StateLifts.no_demo.ask }, want: { ..nothing, open: OpenClip({ lift: i.lift, clip, facts: DemoDraw.facts_of(e) }) } }
									}
									Err(_) => { demo: { ..demo1, shown: Unshown(i.lift, "no 3D movement matches this lift for certain") }, want: nothing }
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

	# A clip's answer, for the lift and the clip it was opened for; an
	# answer for a lift or a clip no longer opening, as the other body's
	# after B, lands nowhere.
	opened : StateLifts.Demo, Str, Str, Try(DemoDraw.Loaded, Str), DemoDraw.Look, Labels.Rect -> StateLifts.Demo
	opened = |demo, lift, clip, r, look, box_px|
		match demo.shown {
			Opening(s) if s.lift == lift and s.clip == clip =>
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
	base = { demo: StateLifts.no_demo, lift: "Goblet Squat", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True }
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

# the body swapped while a clip opens asks for the other body's clip, and
# the first body's answer, arriving late, lands nowhere: the stage never
# names one body over the other's movement
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	entries = (DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[]}]")) ?? []
	base = { demo: { ..StateLifts.no_demo, catalog: Read(entries) }, lift: "Goblet Squat", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True }
	woman = UpdateDemo.step(base)
	swapped = UpdateDemo.step({ ..base, demo: woman.demo, act: Body("male") })
	man = UpdateDemo.step({ ..base, demo: swapped.demo })
	late = UpdateDemo.opened(man.demo, "Goblet Squat", "dumbbell-goblet-squat-female.bin", Err("late"), DemoDraw.look, box)
	landed = UpdateDemo.opened(man.demo, "Goblet Squat", "dumbbell-goblet-squat-male.bin", Err("unreadable"), DemoDraw.look, box)
	opening = |d| match d.shown {
		Opening(s) => s.clip
		_ => ""
	}
	opening(man.demo) == "dumbbell-goblet-squat-male.bin" and opening(late) == "dumbbell-goblet-squat-male.bin"
		and (
			match landed.shown {
				Unshown(l, _) => l == "Goblet Squat"
				_ => Bool.False
			}
		)
}

# B swaps the body, except while a field takes the keys, as the find
# field typing a lift's name does
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	b = Devices.none.with_key_pressed(KeyB)
	base = { demo: { ..StateLifts.no_demo, catalog: Reading }, lift: "Goblet Squat", box, box_px: box, keys: b, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True }
	(UpdateDemo.step(base)).demo.body == "male" and (UpdateDemo.step({ ..base, typing: Bool.True })).demo.body == "female"
}

# the movement plays while its page is open and the window shown, with
# the focus or for half a minute after losing it; minimised, paused or
# away longer, it stops
expect {
	d = { ..StateLifts.no_demo, shown: Opening({ lift: "Goblet Squat", clip: "", name: "", mistakes: [], muscles: [] }) }
	w = { on_page: Bool.True, minimized: Bool.False, tick: 5000 }
	away = UpdateDemo.away_after(Here, Bool.False, 1000)
	p = { open: Bool.True, playing: Bool.True, away: Here, on_page: Bool.True, minimized: Bool.False, tick: 5000 }
	!(UpdateDemo.plays_on(d, w))
		and away == Away(1000) and UpdateDemo.away_after(away, Bool.False, 2000) == Away(1000) and UpdateDemo.away_after(away, Bool.True, 2000) == Here
		and UpdateDemo.plays(p) and UpdateDemo.plays({ ..p, away: Away(5000 - UpdateDemo.away_ticks + 1) })
		and !(UpdateDemo.plays({ ..p, away: Away(5000 - UpdateDemo.away_ticks) })) and !(UpdateDemo.plays({ ..p, minimized: Bool.True }))
		and !(UpdateDemo.plays({ ..p, playing: Bool.False })) and !(UpdateDemo.plays({ ..p, on_page: Bool.False }))
}

# a still window waits while the catalogue is read and while a clip opens,
# and not for a lift with no movement
expect {
	shown = { lift: "Goblet Squat", clip: "", name: "", mistakes: [], muscles: [] }
	!(UpdateDemo.settled(StateLifts.no_demo)) and !(UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Reading }))
		and !(UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read([]), shown: Opening(shown) }))
		and UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read([]), shown: Unshown("Lawn Mower Row", "no 3D movement matches this lift for certain") })
		and UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Unreadable("no catalogue") })
}
