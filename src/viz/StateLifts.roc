import rr.Draw
import Db
import DemoCatalog
import DemoDraw

StateLifts :: [].{
	# The lifts view's state, one field of the window's model (Ui.Model's
	# `lifts`): its type, the value a load opens it with and what a finished
	# reload keeps of it. UpdateLifts steps it and Strength draws it.

	State : {
		# the stored strength sets as the view reads them
		strength : Db.StrengthView,
		# the first row drawn in the lifts list (Scroll)
		off : U64,
		# the lift open on the page, by its name as logged; a name no lift
		# has, "" among them, opens the list's first
		open : Str,
		# the find field over the list: whether it is open, and the letters
		# typed into it
		find : { on : Bool, query : Str, before : Str },
		# the open lift's movement on the stage (UpdateDemo)
		demo : Demo,
		# which list the page shows: the athlete's own lifts, or the coach's
		# picks for their last ask
		mode : [Yours, Suggested],
		# the coach's last picks as the bus last gave them, unread until the
		# window's first poll (UpdateLifts.landed)
		picks : [Unread, Read(Db.PickSet)],
		# the library exercise open in suggested mode, by its id: one of the
		# picks, or any exercise the find field opened; one that is neither,
		# "" among them, opens the first pick
		exercise : Str,
	}

	# What the stage is for: a lift as logged, by its name, or an exercise of
	# the library, by its id; the other "" (LiftPage.subject).
	Subject : { lift : Str, exercise : Str }

	# The movement's state: the library's catalogue, read once; the open
	# subject's movement, opening on a task, shown, or not shown and why;
	# what the athlete asks of it (a mistake and its form, the muscles, the
	# clock); the body it is shown on, `female` or `male`; and the picture
	# it is drawn into.
	Demo : {
		catalog : [Unread, Reading, Read(List(DemoCatalog.Entry)), Unreadable(Str)],
		shown : [Closed, Opening(Shown), Open(Shown, DemoDraw.Run), Unshown(Subject, Str)],
		ask : Ask,
		body : Str,
		# the picture the movement is drawn into, the size of its room: the
		# window clears no depth between frames, so the body is drawn in a
		# target of its own
		target : [NoTarget, Refused({ w : F32, h : F32 }), Target({ rt : Draw.RenderTexture, w : F32, h : F32 })],
		# the library's folder a package's launcher names, or "" for the
		# checkout's (main.roc's demo_dir_of)
		dir : Str,
		# the tick of the last touch on the page, and whether the movement
		# rests for want of one (UpdateDemo.rest_ticks)
		touched_at : U64,
		rested : Bool,
		# whether the window asked its full rate for this frame, where a pose
		# is worked out over two frames (UpdateDemo.frame_rate)
		full : Bool,
	}

	# the subject a movement is for (a lift as logged, or an exercise by its
	# id), the clip file it opens (the exercise on the body chosen), the
	# exercise's own name, its mistakes and its muscles
	Shown : { lift : Str, exercise : Str, clip : Str, name : Str, mistakes : List(DemoCatalog.Mistake), muscles : List(DemoCatalog.Muscle) }

	Ask : { mistake : [None, Wrong(Str), Right(Str)], muscle : [All, One(U64), NoMuscle], playing : Bool, speed : F32 }

	# whether a movement is the one for a subject
	is_for : Shown, Subject -> Bool
	is_for = |s, sub| s.lift == sub.lift and s.exercise == sub.exercise

	subject_of : Shown -> Subject
	subject_of = |s| { lift: s.lift, exercise: s.exercise }

	no_demo : Demo
	no_demo = { catalog: Unread, shown: Closed, ask: { mistake: None, muscle: All, playing: Bool.True, speed: 1 }, body: "female", target: NoTarget, dir: "", touched_at: 0, rested: Bool.False, full: Bool.True }

	# the state a load opens with: its strength view, the athlete's own
	# lifts with the list at its top, the list's first lift open and the
	# find field closed, the picks not yet read
	initial : Db.StrengthView -> State
	initial = |sv| { strength: sv, off: 0, open: "", find: { on: Bool.False, query: "", before: "" }, demo: no_demo, mode: Yours, picks: Unread, exercise: "" }

	# A finished reload takes the fresh strength view and keeps where the
	# athlete was: the list's offset, the open lift, the find field, the
	# movement, the mode, the picks and the open exercise; the load that ends
	# the boot also brings the body the athlete chose last time, which the
	# boot's own state cannot know.
	on_reload : State, State, Bool -> State
	on_reload = |kept, fresh, booting| {
		demo = if (booting) { ..kept.demo, body: fresh.demo.body } else kept.demo
		{ ..kept, strength: fresh.strength, demo }
	}
}

expect {
	sv = Db.empty_strength_view
	set = Set({ asked: "something for my legs", day: "2026-12-30", left_out: "", picks: [{ id: "barbell-squat", reason: "you said the gym has a rack" }] })
	was = { ..StateLifts.initial(sv), off: 3, open: "Goblet Squat", find: { on: Bool.True, query: "gob", before: "" }, mode: Suggested, picks: Read(set), exercise: "barbell-squat" }
	fresh = StateLifts.initial({ ..sv, plan: [{ day: "2026-12-27", detail: "" }] })
	kept = StateLifts.on_reload(was, fresh, Bool.False)
	kept.off == 3 and kept.open == "Goblet Squat" and kept.find.query == "gob" and kept.strength.plan == fresh.strength.plan
		and kept.mode == Suggested and kept.picks == Read(set) and kept.exercise == "barbell-squat"
		and (StateLifts.initial(sv)).mode == Yours and (StateLifts.initial(sv)).picks == Unread
}

# the load that ends the boot brings the body chosen last time, and a
# later reload keeps the body on screen
expect {
	sv = Db.empty_strength_view
	boot = StateLifts.initial(sv)
	loaded = { ..StateLifts.initial(sv), demo: { ..StateLifts.no_demo, body: "male" } }
	(StateLifts.on_reload(boot, loaded, Bool.True)).demo.body == "male"
		and (StateLifts.on_reload({ ..boot, demo: { ..boot.demo, body: "male" } }, { ..loaded, demo: StateLifts.no_demo }, Bool.False)).demo.body == "male"
}

# a movement is a subject's when both its lift and its exercise are the
# subject's, so a lift and an exercise never share one
expect {
	s = { lift: "", exercise: "barbell-squat", clip: "barbell-squat-female.bin", name: "Barbell Squat", mistakes: [], muscles: [] }
	StateLifts.is_for(s, { lift: "", exercise: "barbell-squat" }) and !(StateLifts.is_for(s, { lift: "Barbell Squat", exercise: "" })) and StateLifts.subject_of(s) == { lift: "", exercise: "barbell-squat" }
}
