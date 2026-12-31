import core.Bus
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
		# what the stage is for: a lift as logged, or an exercise by its id
		# (StateLifts.Subject)
		lift : Str,
		exercise : Str,
		box : Labels.Rect,
		box_px : Labels.Rect,
		keys : Devices.Snapshot,
		pointer : Pointer,
		dt : F32,
		active : Bool,
		act : Act,
		# a directive this frame asks the stage for a mistake or a muscle
		wants : Bool,
		# whether a field takes the keys, as the lifts page's find field does
		typing : Bool,
		# whether this frame came at the rate the movement asked for, so its
		# time can judge the machine (plays_on)
		paced : Bool,
		# whether the movement may advance this frame: its page shows, the
		# window is not minimised and does not run still
		live : Bool,
		# whether the athlete touched the page this frame: a key, a click, or
		# the pointer over the stage, which keeps the movement from resting
		touched : Bool,
		tick : U64,
		# whether this frame runs at the full rate, where a pose is worked out
		# over two frames, rather than at the movement's 30 a second, where it
		# is worked out in one
		split : Bool,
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

	# Whether the movement plays on this frame: it is open on the lifts
	# page, the window is not minimised, the athlete has not paused it, and
	# it has not rested for want of a sign of life on the page for a minute
	# (rest_ticks: a key, a click, the pointer over the stage, or a
	# directive the window applied, focused or not). Only then are its
	# frames judged for the lighter body (DemoDraw.pace_after).
	plays_on : StateLifts.Demo, { on_page : Bool, minimized : Bool } -> Bool
	plays_on = |d, w| {
		open = match d.shown {
			Open(_, _) => Bool.True
			_ => Bool.False
		}
		plays({ open, playing: d.ask.playing, rested: d.rested, on_page: w.on_page, minimized: w.minimized })
	}

	plays : { open : Bool, playing : Bool, rested : Bool, on_page : Bool, minimized : Bool } -> Bool
	plays = |p| p.on_page and !(p.minimized) and p.open and p.playing and !(p.rested)

	# Whether the movement's state has nothing left to land for the open
	# lift `lift`: the catalogue read or refused, no clip opening, none yet
	# to open for a lift the name table joins, and an open movement with a
	# whole pose in a picture of its own. A still window waits for this
	# before it captures the lifts page (Still.still_settled).
	settled : StateLifts.Demo, StateLifts.Subject -> Bool
	settled = |d, sub| {
		read = match d.catalog {
			Unread | Reading => Bool.False
			Read(entries) =>
				match d.shown {
					Opening(s) | Open(s, _) if StateLifts.is_for(s, sub) => Bool.True
					Unshown(l, _) if l == sub => Bool.True
					_ => (entry_for(entries, sub)).is_err()
				}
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

	# The step's answer: the movement's state, what it asks main.roc for,
	# and whether the body moves for a reason other than the clip's own
	# poses this frame (a turn, a zoom, an ease to a mistake's view), which
	# keeps the window at its full rate (frame_rate).
	Stepped : { demo : StateLifts.Demo, want : Want, moving : Bool }

	step : Input -> Stepped
	step = |i| {
		nothing = { catalog: Bool.False, open: NoOpen }
		if !i.active {
			if (i.wants and wants_catalog(i.demo)) { demo: { ..i.demo, catalog: Reading }, want: { ..nothing, catalog: Bool.True }, moving: Bool.False } else { demo: i.demo, want: nothing, moving: Bool.False }
		} else {
			demo00 = i.demo
			touched_at = if (i.touched) i.tick else demo00.touched_at
			resumed = demo00.rested and i.touched
			rested = !(i.touched) and demo00.ask.playing and (demo00.rested or i.tick - U64.min(i.tick, touched_at) >= rest_ticks)
			demo0 = { ..demo00, touched_at, rested }
			keys = if (i.typing) Devices.none else i.keys
			body = match i.act {
				Body(b) => b
				_ => if (keys.is_key_pressed(KeyB)) (if (demo0.body == "female") "male" else "female") else demo0.body
			}
			demo1 = if (body != demo0.body) { ..demo0, body, shown: Closed } else demo0
			match demo1.catalog {
				Unread => { demo: { ..demo1, catalog: Reading }, want: { ..nothing, catalog: Bool.True }, moving: Bool.False }
				Reading | Unreadable(_) => { demo: demo1, want: nothing, moving: Bool.False }
				Read(entries) => {
					sub = { lift: i.lift, exercise: i.exercise }
					same = |s| StateLifts.is_for(s, sub)
					match demo1.shown {
						Open(s, run) if same(s) => {
							asked = acted(asked_by(demo1.ask, s.mistakes, keys), i.act)
							# the touch that ends a rest plays the movement again, whatever
							# key or chip it was
							ask = if (resumed) { ..asked, playing: Bool.True } else asked
							over = inside(i.box, i.pointer.x, i.pointer.y)
							drag = if (over and i.pointer.down) { x: i.pointer.dx, y: i.pointer.dy } else { x: 0, y: 0 }
							wheel = if (over) i.pointer.wheel else 0
							advancing = ask.playing and i.live and !(demo1.rested)
							run2 = DemoDraw.step(run, view_ask({ ..ask, playing: advancing }, i.box_px), { dt: i.dt, drag_x: drag.x, drag_y: drag.y, wheel, paced: i.paced, split: i.split })
							moving = drag.x != 0 or drag.y != 0 or wheel != 0 or run2.view_t < 1
							{ demo: { ..demo1, ask, shown: Open(s, run2) }, want: nothing, moving }
						}
						Opening(s) if same(s) => { demo: demo1, want: nothing, moving: Bool.False }
						Unshown(l, _) if l == sub => { demo: demo1, want: nothing, moving: Bool.False }
						_ =>
							if sub.lift == "" and sub.exercise == "" {
								{ demo: { ..demo1, shown: Closed }, want: nothing, moving: Bool.False }
							} else {
								match entry_for(entries, sub) {
									Ok(e) => {
										clip = DemoCatalog.clip_file(e, demo1.body)
										s = { lift: i.lift, exercise: i.exercise, clip, name: e.name, mistakes: e.mistakes, muscles: e.muscles }
										{ demo: { ..demo1, shown: Opening(s), ask: StateLifts.no_demo.ask, touched_at: i.tick, rested: Bool.False }, want: { ..nothing, open: OpenClip({ lift: i.lift, clip, facts: DemoDraw.facts_of(e) }) }, moving: Bool.False }
									}
									Err(Unshowable(why)) => { demo: { ..demo1, shown: Unshown(sub, why) }, want: nothing, moving: Bool.False }
								}
							}
					}
				}
			}
		}
	}

	# The library's movement for what the stage is for: an exercise by its
	# id, a lift as logged by the rule a logged name is read with
	# (DemoCatalog.for_lift), else that lift's closest movement as the stage
	# shows one (DemoCatalog.closest_for); else why none shows, in the
	# stage's words.
	entry_for : List(DemoCatalog.Entry), StateLifts.Subject -> Try(DemoCatalog.Entry, [Unshowable(Str)])
	entry_for = |entries, sub|
		if sub.exercise != "" {
			match List.find_first(entries, |e| e.id == sub.exercise) {
				Ok(e) => Ok(e)
				Err(_) => Err(Unshowable(not_in_library_text))
			}
		} else {
			match DemoCatalog.for_lift(entries, sub.lift) {
				Ok(e) => Ok(e)
				Err(_) =>
					match DemoCatalog.closest_for(entries, sub.lift) {
						Ok(e) => Ok(e)
						Err(_) => Err(Unshowable(no_match_text))
					}
			}
		}

	no_match_text : Str
	no_match_text = "no 3D movement matches this lift for certain"

	# an exercise the coach or the find field names whose movement the
	# window's library does not hold, as an older library than the engine's
	# catalogue does not
	not_in_library_text : Str
	not_in_library_text = "this window's library has no 3D movement for this exercise"

	# ── the coach's word ───────────────────────────────────────────────────
	# A directive's mistake, form and muscle, judged against the open
	# lift's movement as the catalogue has it: the mistake by its label or
	# id and the muscle by its name, case aside. What passes is the ask the
	# stage takes (Set), applied after the frame's step so a lift opened in
	# the same frame keeps it; what does not is named, with the lift's own
	# mistakes or muscles where it has some. A directive that finds the
	# catalogue unread is held whole until it is read (holds).
	Asked : { mistake : Str, form : Str, muscle : Str }

	Judged : { set : [Keep, Set({ mistake : [None, Wrong(Str), Right(Str)], muscle : [All, One(U64), NoMuscle] })], why : Str }

	folded : Str -> Str
	folded = |s| Str.with_ascii_lowercased(Str.trim(s))

	# What the directive is judged in: the lift the stage is for, the
	# refusal its own lift= earned ("" when it named none or one the window
	# holds), the view it named (-1 for none), and how far the lift's
	# movement has come: shown, opening, failed with its reason, or not
	# asked for yet.
	Context : { lift : Str, exercise : Str, lift_why : Str, view : I64, shown : [Shown, Opening, Failed(Str), NotYet] }

	# how far the open lift's movement has come in a state of the stage
	shown_for : StateLifts.Demo, StateLifts.Subject -> [Shown, Opening, Failed(Str), NotYet]
	shown_for = |demo, sub|
		match demo.shown {
			Open(s, _) if StateLifts.is_for(s, sub) => Shown
			Opening(s) if StateLifts.is_for(s, sub) => Opening
			Unshown(l, why) if l == sub => Failed(why)
			_ => NotYet
		}

	# the lifts view's number, the view a mistake is shown on
	lifts_view : I64
	lifts_view = 9

	judge : [Unread, Reading, Read(List(DemoCatalog.Entry)), Unreadable(Str)], Context, Asked -> Judged
	judge = |catalog, c, a| {
		asks = if (a.mistake != "") "mistake ${a.mistake}" else "muscle ${a.muscle}"
		refuse = |why| { set: Keep, why: "${asks}: ${why}" }
		form_why = Bus.form_refusal(a.form, a.mistake)
		# a mistake or muscle accepted is shown when its movement is; while the
		# movement opens it says so, and focus.demo names it, or why it cannot
		taken = |set|
			match c.shown {
				Shown => { set, why: "" }
				Failed(why) => refuse("its movement could not be shown: ${why}")
				Opening | NotYet => { set, why: "${asks}: taken, shown once the movement opens; focus.demo names it, or why it cannot" }
			}
		if form_why != "" {
			{ set: Keep, why: form_why }
		} else if a.mistake == "" and a.muscle == "" {
			{ set: Keep, why: "" }
		} else if c.lift_why != "" {
			refuse("not shown, since the lift it names was refused")
		} else if c.view >= 0 and c.view != lifts_view {
			refuse("shown on the lifts tab only, and the request names view ${I64.to_str(c.view)}")
		} else if c.lift == "" and c.exercise == "" {
			refuse("no lift is open")
		} else {
			match catalog {
				Unread | Reading => refuse("the movement library is still being read")
				Unreadable(w) => refuse("the movement library could not be read: ${w}")
				Read(entries) =>
					match entry_for(entries, { lift: c.lift, exercise: c.exercise }) {
						Err(_) => refuse(if (c.exercise != "") "this exercise has no 3D movement in the window's library" else "this lift has no 3D movement")
						Ok(e) => {
							who = if (c.exercise != "") e.name else c.lift
							closest = DemoCatalog.closest_of(c.lift, c.exercise).is_ok()
							if a.mistake != "" and closest {
								refuse(closest_refusal(c.lift, e.name))
							} else if a.mistake != "" {
								match List.find_first(e.mistakes, |m| folded(m.id) == folded(a.mistake) or folded(m.label) == folded(a.mistake)) {
									Ok(m) => {
										t = taken(Set({ mistake: if (a.form == "right") Right(m.id) else Wrong(m.id), muscle: All }))
										beside = if (a.muscle == "") "" else "muscle ${a.muscle}: a mistake is shown, and the body shows one at a time"
										{ ..t, why: Str.join_with(List.keep_if([t.why, beside], |w| w != ""), "; ") }
									}
									Err(_) => if (List.is_empty(e.mistakes)) refuse("${who}'s movement has no mistakes to show") else refuse("not one of ${who}'s: ${Str.join_with(List.map(e.mistakes, |m| "${m.label} (${m.id})"), ", ")}")
								}
							} else {
								match List.find_first_index(e.muscles, |m| folded(m.name) == folded(a.muscle)) {
									Ok(k) => taken(Set({ mistake: None, muscle: One(k) }))
									Err(_) => if (List.is_empty(e.muscles)) refuse("${who}'s movement names no muscles") else refuse("not one of ${who}'s: ${Str.join_with(List.map(e.muscles, |m| m.name), ", ")}")
								}
							}
						}
					}
			}
		}
	}

	# why a lift shown by its closest movement shows no mistake: the
	# movement's mistakes are its own lift's, and may be the athlete's right
	# form
	closest_refusal : Str, Str -> Str
	closest_refusal = |lift, name| "${lift} has no exact 3D movement; the closest shown, ${name}, is not the same lift, so none of its mistakes is shown"

	# whether a directive's mistake or muscle would be taken at all, read
	# before the frame decides its view: only one that would moves the
	# athlete to the lifts tab
	would_take : [Unread, Reading, Read(List(DemoCatalog.Entry)), Unreadable(Str)], Context, Asked -> Bool
	would_take = |catalog, c, a|
		if (a.mistake == "" and a.muscle == "") Bool.False
		else {
			# a clip known to have failed is refused here, before any switch; one
			# opening or not yet asked for would be taken
			shown = match c.shown {
				Failed(w) => Failed(w)
				_ => Shown
			}
			match (judge(catalog, { ..c, shown }, a)).set {
				Set(_) => Bool.True
				Keep => Bool.False
			}
		}

	# Whether the frame holds a directive whole: one that asks the stage for
	# a mistake or a muscle while the catalogue is unread or being read. It
	# is not marked, not recorded and none of its fields applied, so the next
	# poll brings it back once the read has landed, or a newer directive
	# supersedes it; the frame starts the read.
	holds : [Unread, Reading, Read(List(DemoCatalog.Entry)), Unreadable(Str)], Asked -> Bool
	holds = |catalog, a|
		if (a.mistake == "" and a.muscle == "") Bool.False
		else match catalog {
			Unread | Reading => Bool.True
			_ => Bool.False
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
	# alone, and why no movement shows, or for a lift shown by its closest
	# movement, the stage's three lines saying it is not the same.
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
			# a lift's closest movement says in `why` that it is not the lift,
			# in the stage's three lines
			why = match DemoCatalog.closest_of(s.lift, s.exercise) {
				Ok(c) => Str.join_with(DemoCatalog.closest_lines(s.lift, c), "; ")
				Err(_) => ""
			}
			{ ..none, exercise: s.name, mistake: m.mistake, form: m.form, muscle, why }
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

	# The catalogue asked for: read once, when the lifts tab first shows or a
	# directive first asks the stage for a mistake or a muscle, so an athlete
	# who never lifts never parses it.
	wants_catalog : StateLifts.Demo -> Bool
	wants_catalog = |demo|
		match demo.catalog {
			Unread => Bool.True
			_ => Bool.False
		}

	# A sign of life on the lifts page, which keeps the movement from
	# resting and wakes it once rested: a directive the window applied, on
	# any tab, since a directive naming a mistake or a muscle moves the
	# athlete to the page, or the athlete's own key, click or pointer over
	# the stage while the page shows.
	touched : { directive : Bool, on_page : Bool, input : Bool } -> Bool
	touched = |t| t.directive or (t.on_page and t.input)

	# how long the movement plays with no touch on its page before it
	# rests, in ticks of a sixtieth of a second: a minute
	rest_ticks : U64
	rest_ticks = 3600

	# The window's rate for a frame: the full rate while the body turns,
	# zooms or eases (moving), the movement's own 30 a second while it only
	# plays, and otherwise the rate the rest of the window asks (`base`).
	frame_rate : { base : I32, plays : Bool, moving : Bool, full : I32 } -> I32
	frame_rate = |p| if (p.moving) p.full else if (p.plays) I32.max(p.base, demo_fps) else p.base

	# the rate a playing movement asks: one pose a frame at its 30 poses a
	# second
	demo_fps : I32
	demo_fps = 30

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
					Err(why) => { ..demo, shown: Unshown(StateLifts.subject_of(s), why) }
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

# the catalogue is asked for once, on the lifts view or when a directive
# asks the stage for a mistake on another view, and on no other frame; a
# lift with no
# sure match says why and asks for no clip; a lift with one opens its clip
# on the body chosen
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	base = { demo: StateLifts.no_demo, lift: "Goblet Squat", exercise: "", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 0, split: Bool.True, wants: Bool.False }
	first = UpdateDemo.step(base)
	idle = UpdateDemo.step({ ..base, active: Bool.False })
	entries = match DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[]}]") {
		Ok(es) => es
		Err(_) => []
	}
	read = { ..StateLifts.no_demo, catalog: Read(entries) }
	opening = UpdateDemo.step({ ..base, demo: read })
	unmatched = UpdateDemo.step({ ..base, demo: read, lift: "High Pull" })
	first.want.catalog and first.demo.catalog == Reading and !(idle.want.catalog) and (UpdateDemo.step({ ..base, active: Bool.False, wants: Bool.True })).want.catalog and !((UpdateDemo.step({ ..base, demo: first.demo, active: Bool.False, wants: Bool.True })).want.catalog)
		and opening.want.open == OpenClip({ lift: "Goblet Squat", clip: "dumbbell-goblet-squat-female.bin", facts: { shares: [], regions: [] } })
		and unmatched.want.open == NoOpen
		and (
			match unmatched.demo.shown {
				Unshown(l, _) => l.lift == "High Pull"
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
# lift's own mistakes. Taken means shown: while the movement opens the
# answer says so, and a movement that failed refuses with its reason. A
# refused lift, a view other than the lifts tab, and a form with no mistake
# or outside wrong and right refuse it all, and only a mistake that would
# be taken moves the athlete to the lifts tab.
expect {
	entries = match DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[{\"name\":\"Quads\",\"share\":1.0},{\"name\":\"Glutes\",\"share\":0.85}],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"},{\"id\":\"heels\",\"label\":\"Heels come off the floor\",\"region\":\"feet\"}]}]") {
		Ok(es) => es
		Err(_) => []
	}
	c = { lift: "Goblet Squat", exercise: "", lift_why: "", view: -1, shown: Shown }
	at = |ctx, m, f, u| UpdateDemo.judge(Read(entries), ctx, { mistake: m, form: f, muscle: u })
	(at(c, "knees cave in", "", "")) == { set: Set({ mistake: Wrong("knees"), muscle: All }), why: "" }
		and (at(c, "KNEES", "right", "")).set == Set({ mistake: Right("knees"), muscle: All })
		and (at(c, "", "", "glutes")).set == Set({ mistake: None, muscle: One(1) })
		and (at(c, "back rounds", "", "")).why == "mistake back rounds: not one of Goblet Squat's: Knees cave in (knees), Heels come off the floor (heels)"
		and (at({ ..c, lift: "High Pull" }, "knees", "", "")).why == "mistake knees: this lift has no 3D movement"
		and (at(c, "", "", "lats")).why == "muscle lats: not one of Goblet Squat's: Quads, Glutes"
		and (at(c, "knees", "", "quads")).why == "muscle quads: a mistake is shown, and the body shows one at a time"
		and (UpdateDemo.judge(Reading, c, { mistake: "knees", form: "", muscle: "" })).why == "mistake knees: the movement library is still being read"
		and (at(c, "", "", "")).set == Keep
		and (at({ ..c, lift_why: "lift Bench is not a lift on record" }, "knees", "", "")) == { set: Keep, why: "mistake knees: not shown, since the lift it names was refused" }
		and (at({ ..c, view: 2 }, "knees", "", "")) == { set: Keep, why: "mistake knees: shown on the lifts tab only, and the request names view 2" }
		and (at({ ..c, view: 9 }, "knees", "", "")).set == Set({ mistake: Wrong("knees"), muscle: All })
		and (at(c, "", "right", "")) == { set: Keep, why: "form right names no mistake: give mistake= too" }
		and (at(c, "knees", "Right", "")) == { set: Keep, why: "form Right not wrong or right" }
		and (at({ ..c, shown: Opening }, "knees", "", "")) == { set: Set({ mistake: Wrong("knees"), muscle: All }), why: "mistake knees: taken, shown once the movement opens; focus.demo names it, or why it cannot" }
		and (at({ ..c, shown: Failed("the clip is damaged") }, "knees", "", "")) == { set: Keep, why: "mistake knees: its movement could not be shown: the clip is damaged" }
		and UpdateDemo.would_take(Read(entries), { ..c, shown: NotYet }, { mistake: "knees", form: "", muscle: "" })
		and !(UpdateDemo.would_take(Read(entries), c, { mistake: "back rounds", form: "", muscle: "" }))
		and !(UpdateDemo.would_take(Unread, c, { mistake: "knees", form: "", muscle: "" }))
}

# the focus row's stage: the exercise the body does, the mistake in view by
# its label and its form, the muscle shown alone, or why none shows
expect {
	s = { lift: "Goblet Squat", exercise: "", clip: "dumbbell-goblet-squat-female.bin", name: "Dumbbell Goblet Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }], muscles: [{ name: "Quads", share: 1.0 }] }
	opening = { ..StateLifts.no_demo, shown: Opening(s) }
	UpdateDemo.seen({ ..opening, ask: { ..opening.ask, mistake: Right("knees") } }) == { exercise: "Dumbbell Goblet Squat", mistake: "Knees cave in", form: "right", muscle: "", why: "" }
		and UpdateDemo.seen({ ..opening, ask: { ..opening.ask, muscle: One(0) } }) == { exercise: "Dumbbell Goblet Squat", mistake: "", form: "", muscle: "Quads", why: "" }
		and UpdateDemo.seen({ ..StateLifts.no_demo, shown: Unshown({ lift: "High Pull", exercise: "" }, "no 3D movement matches this lift for certain") }) == { exercise: "", mistake: "", form: "", muscle: "", why: "no 3D movement matches this lift for certain" }
		and (UpdateDemo.with_asked(opening, UpdateDemo.judge(Read([]), { lift: "", exercise: "", lift_why: "", view: -1, shown: NotYet }, { mistake: "", form: "", muscle: "" }))).ask == opening.ask and (UpdateDemo.with_asked(opening, { set: Set({ mistake: Wrong("knees"), muscle: All }), why: "" })).ask.mistake == Wrong("knees")
}

# a directive asking for a mistake is held whole while the catalogue is
# unread or being read, and taken once it is read; a failed read refuses it
# with its reason; one asking for neither is never held, so a newer
# directive without a mistake supersedes a held one by the bus's rule; and
# a clip known to have failed refuses a mistake before any switch
expect {
	entries = match DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"}]}]") {
		Ok(es) => es
		Err(_) => []
	}
	knees = { mistake: "knees", form: "", muscle: "" }
	c = { lift: "Goblet Squat", exercise: "", lift_why: "", view: -1, shown: NotYet }
	UpdateDemo.holds(Unread, knees) and UpdateDemo.holds(Reading, knees)
		and !(UpdateDemo.holds(Read(entries), knees)) and (UpdateDemo.judge(Read(entries), c, knees)).set == Set({ mistake: Wrong("knees"), muscle: All })
		and !(UpdateDemo.holds(Unreadable("catalog.json is not the demo catalogue"), knees)) and (UpdateDemo.judge(Unreadable("catalog.json is not the demo catalogue"), c, knees)).why == "mistake knees: the movement library could not be read: catalog.json is not the demo catalogue"
		and !(UpdateDemo.holds(Reading, { mistake: "", form: "", muscle: "" }))
		and !(UpdateDemo.would_take(Read(entries), { ..c, shown: Failed("the clip is damaged") }, knees))
		and UpdateDemo.would_take(Read(entries), { ..c, shown: Opening }, knees)
}

# the body swapped while a clip opens asks for the other body's clip, and
# the first body's answer, arriving late, lands nowhere: the stage never
# names one body over the other's movement
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	entries = (DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[]}]")) ?? []
	base = { demo: { ..StateLifts.no_demo, catalog: Read(entries) }, lift: "Goblet Squat", exercise: "", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 0, split: Bool.True, wants: Bool.False }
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
				Unshown(l, _) => l.lift == "Goblet Squat"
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
	base = { demo: { ..StateLifts.no_demo, catalog: Reading }, lift: "Goblet Squat", exercise: "", box, box_px: box, keys: b, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 0, split: Bool.True, wants: Bool.False }
	(UpdateDemo.step(base)).demo.body == "male" and (UpdateDemo.step({ ..base, typing: Bool.True })).demo.body == "female"
}

# the movement plays while its page is open, the window is not
# minimised and it has neither been paused nor rested; minimised, paused,
# rested or on another tab, it stops
expect {
	d = { ..StateLifts.no_demo, shown: Opening({ lift: "Goblet Squat", exercise: "", clip: "", name: "", mistakes: [], muscles: [] }) }
	p = { open: Bool.True, playing: Bool.True, rested: Bool.False, on_page: Bool.True, minimized: Bool.False }
	!(UpdateDemo.plays_on(d, { on_page: Bool.True, minimized: Bool.False }))
		and UpdateDemo.plays(p) and !(UpdateDemo.plays({ ..p, rested: Bool.True })) and !(UpdateDemo.plays({ ..p, minimized: Bool.True }))
		and !(UpdateDemo.plays({ ..p, playing: Bool.False })) and !(UpdateDemo.plays({ ..p, on_page: Bool.False }))
}

# a directive the window applies is a sign of life on any tab: the frame
# it lands on wakes a rested movement, and the mistake it names is the
# one the awake stage shows
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	entries = (DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"}]}]")) ?? []
	rested = { ..StateLifts.no_demo, catalog: Read(entries), shown: Opening({ lift: "Goblet Squat", exercise: "", clip: "", name: "", mistakes: [], muscles: [] }), touched_at: 100, rested: Bool.True }
	directive = UpdateDemo.touched({ directive: Bool.True, on_page: Bool.False, input: Bool.False })
	base = { demo: rested, lift: "Goblet Squat", exercise: "", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: directive, tick: 100 + 2 * UpdateDemo.rest_ticks, split: Bool.True, wants: Bool.True }
	woken = UpdateDemo.step(base)
	judged = UpdateDemo.judge(Read(entries), { lift: "Goblet Squat", exercise: "", lift_why: "", view: 9, shown: Opening }, { mistake: "knees", form: "", muscle: "" })
	shown = UpdateDemo.with_asked(woken.demo, judged)
	directive and !(UpdateDemo.touched({ directive: Bool.False, on_page: Bool.False, input: Bool.True }))
		and UpdateDemo.touched({ directive: Bool.False, on_page: Bool.True, input: Bool.True })
		and !(shown.rested) and shown.touched_at == 100 + 2 * UpdateDemo.rest_ticks and shown.ask.mistake == Wrong("knees") and shown.ask.playing
}

# a minute with no sign of life on the page rests the movement, a touch
# wakes it and plays it again even through the pause key, and a movement
# the athlete paused stays paused
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	base = { demo: { ..StateLifts.no_demo, catalog: Reading, touched_at: 100 }, lift: "Goblet Squat", exercise: "", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 100, split: Bool.True, wants: Bool.False }
	awake = UpdateDemo.step({ ..base, tick: 100 + UpdateDemo.rest_ticks - 1 })
	rested = UpdateDemo.step({ ..base, tick: 100 + UpdateDemo.rest_ticks })
	woken = UpdateDemo.step({ ..base, demo: rested.demo, tick: 100 + UpdateDemo.rest_ticks + 50, touched: Bool.True })
	paused = UpdateDemo.step({ ..base, demo: { ..base.demo, ask: { ..base.demo.ask, playing: Bool.False } }, tick: 100 + 2 * UpdateDemo.rest_ticks })
	!(awake.demo.rested) and rested.demo.rested and !(woken.demo.rested) and woken.demo.touched_at == 100 + UpdateDemo.rest_ticks + 50
		and !(paused.demo.rested)
}

# the full rate while the body turns, zooms or eases, 30 a second while
# the movement only plays, and the window's own rate otherwise
expect UpdateDemo.frame_rate({ base: 12, plays: Bool.True, moving: Bool.True, full: 60 }) == 60
	and UpdateDemo.frame_rate({ base: 12, plays: Bool.True, moving: Bool.False, full: 60 }) == 30
	and UpdateDemo.frame_rate({ base: 60, plays: Bool.True, moving: Bool.False, full: 60 }) == 60
	and UpdateDemo.frame_rate({ base: 5, plays: Bool.False, moving: Bool.False, full: 60 }) == 5

# a still window waits while the catalogue is read, while a clip opens and
# on the frame the catalogue lands before the clip starts opening, and not
# for a lift with no movement
expect {
	shown = { lift: "Goblet Squat", exercise: "", clip: "", name: "", mistakes: [], muscles: [] }
	entries = (DemoCatalog.read("[{\"id\":\"dumbbell-goblet-squat\",\"name\":\"Dumbbell Goblet Squat\",\"muscles\":[],\"mistakes\":[]}]")) ?? []
	!(UpdateDemo.settled(StateLifts.no_demo, { lift: "Goblet Squat", exercise: "" })) and !(UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Reading }, { lift: "Goblet Squat", exercise: "" }))
		and !(UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read(entries), shown: Opening(shown) }, { lift: "Goblet Squat", exercise: "" }))
		and !(UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read(entries), shown: Closed }, { lift: "Goblet Squat", exercise: "" }))
		and UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read(entries), shown: Closed }, { lift: "High Pull", exercise: "" })
		and UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Read(entries), shown: Unshown({ lift: "High Pull", exercise: "" }, "no 3D movement matches this lift for certain") }, { lift: "High Pull", exercise: "" })
		and UpdateDemo.settled({ ..StateLifts.no_demo, catalog: Unreadable("no catalogue") }, { lift: "Goblet Squat", exercise: "" })
}

# An exercise of the library opens by its id, never logged: its movement
# is the subject's alone, so a lift of the same name opens it again; an id
# the window's library lacks says so and asks for no clip; and a mistake
# asked of it is judged against its own movement, named by its own name.
expect {
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	entries = match DemoCatalog.read("[{\"id\":\"barbell-squat\",\"name\":\"Barbell Squat\",\"muscles\":[],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"}]}]") {
		Ok(es) => es
		Err(_) => []
	}
	read = { ..StateLifts.no_demo, catalog: Read(entries) }
	base = { demo: read, lift: "", exercise: "barbell-squat", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 0, split: Bool.True, wants: Bool.False }
	pick = UpdateDemo.step(base)
	missing = UpdateDemo.step({ ..base, exercise: "jefferson-curl" })
	as_lift = UpdateDemo.step({ ..base, demo: pick.demo, lift: "Barbell Squat", exercise: "" })
	c = { lift: "", exercise: "barbell-squat", lift_why: "", view: 9, shown: Opening }
	(
		match pick.want.open {
			OpenClip(o) => o.lift == "" and o.clip == "barbell-squat-female.bin"
			NoOpen => Bool.False
		}
	)
		and missing.want.open == NoOpen
		and (
			match missing.demo.shown {
				Unshown(l, why) => l == { lift: "", exercise: "jefferson-curl" } and why == "this window's library has no 3D movement for this exercise"
				_ => Bool.False
			}
		)
		and as_lift.want.open != NoOpen
		and UpdateDemo.settled(missing.demo, { lift: "", exercise: "jefferson-curl" })
		and (UpdateDemo.judge(Read(entries), c, { mistake: "knees", form: "", muscle: "" })).set == Set({ mistake: Wrong("knees"), muscle: All })
		and (UpdateDemo.judge(Read(entries), c, { mistake: "heels", form: "", muscle: "" })).why == "mistake heels: not one of Barbell Squat's: Knees cave in (knees)"
		and (UpdateDemo.judge(Read(entries), { ..c, exercise: "jefferson-curl" }, { mistake: "knees", form: "", muscle: "" })).why == "mistake knees: this exercise has no 3D movement in the window's library"
}

# A lift the library lacks, on the hand list, opens its closest movement:
# the clip with no mistake regions and every muscle at one share. A
# directive's mistake on it is refused by name, a muscle is taken, and the
# focus row says in `why` that it is not the same lift.
expect {
	entries = match DemoCatalog.read("[{\"id\":\"underhand-barbell-row\",\"name\":\"Underhand Barbell Row\",\"muscles\":[{\"name\":\"Lats\",\"share\":1.0},{\"name\":\"Biceps\",\"share\":0.6}],\"mistakes\":[{\"id\":\"back\",\"label\":\"Back rounds\",\"region\":\"back\"}]}]") {
		Ok(es) => es
		Err(_) => []
	}
	pointer = { x: 0, y: 0, dx: 0, dy: 0, down: Bool.False, wheel: 0 }
	box = { x: 0, y: 0, w: 100, h: 100 }
	read = { ..StateLifts.no_demo, catalog: Read(entries) }
	opening = UpdateDemo.step({ demo: read, lift: "Supinated Row", exercise: "", box, box_px: box, keys: Devices.none, pointer, dt: 0.016, active: Bool.True, act: NoAct, typing: Bool.False, paced: Bool.True, live: Bool.True, touched: Bool.False, tick: 0, split: Bool.True, wants: Bool.False })
	c = { lift: "Supinated Row", exercise: "", lift_why: "", view: -1, shown: Shown }
	at = |m, u| UpdateDemo.judge(Read(entries), c, { mistake: m, form: "", muscle: u })
	opening.want.open == OpenClip({ lift: "Supinated Row", clip: "underhand-barbell-row-female.bin", facts: { shares: [1.0, 1.0], regions: [] } })
		and (
			match opening.demo.shown {
				Opening(s) => List.is_empty(s.mistakes) and s.name == "Underhand Barbell Row" and (UpdateDemo.seen(opening.demo)).why == "no exact 3D movement for Supinated Row; closest in the library: Underhand Barbell Row; not the same: shown with a barbell"
				_ => Bool.False
			}
		)
		and (at("back rounds", "")).why == "mistake back rounds: Supinated Row has no exact 3D movement; the closest shown, Underhand Barbell Row, is not the same lift, so none of its mistakes is shown"
		and (at("", "biceps")).set == Set({ mistake: None, muscle: One(1) })
}
