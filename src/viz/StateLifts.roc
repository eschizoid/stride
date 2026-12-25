import Db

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
		find : { on : Bool, query : Str },
	}

	# the state a load opens with: its strength view, the list at its top,
	# the list's first lift open and the find field closed
	initial : Db.StrengthView -> State
	initial = |sv| { strength: sv, off: 0, open: "", find: { on: Bool.False, query: "" } }

	# A finished reload takes the fresh strength view and keeps where the
	# athlete was: the list's offset, the open lift and the find field.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..kept, strength: fresh.strength }
}

expect {
	sv = Db.empty_strength_view
	was = { ..StateLifts.initial(sv), off: 3, open: "Goblet Squat", find: { on: Bool.True, query: "gob" } }
	fresh = StateLifts.initial({ ..sv, plan: [{ day: "2026-12-27", detail: "" }] })
	kept = StateLifts.on_reload(was, fresh)
	kept.off == 3 and kept.open == "Goblet Squat" and kept.find.query == "gob" and kept.strength.plan == fresh.strength.plan
}
