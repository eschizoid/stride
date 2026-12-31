import Db

StateCareer :: [].{
	# The career view's state, one field of the window's model (Ui.Model's
	# `career`): its type and what a finished reload keeps of it.
	# UpdateLists steps the family it shows and Career draws it.

	State : {
		# each family's monthly arc
		spines : List(Db.CareerSpine),
		# months a marked test sets a family's spine from (Db.load_test_months!)
		tests : List({ fam : Str, month : Str, kind : Str, signal : Str }),
		# the engine's reason each page's sport has no threshold and what sets
		# one, "" for a page with a threshold (Db.load_career_why!)
		why : List({ fam : Str, why : Str, next : Str }),
		# per-family monthly load and session count, so the view can show what
		# the SELECTED family did in each month rather than only the pooled
		# ground bar. Every family is loaded once, so cycling the spine with F
		# needs no round trip.
		fam_months : List(Db.FamMonth),
		# each race distance's fastest run over the whole history
		# (Db.load_race_bests!), which the running family's race times page
		# lists
		races : List(Db.RaceBest),
		# which family's arc the view is drawing; F cycles it
		spine_idx : U64,
		# what a short window gives up (Career.steps), worked out once for a
		# frame (Career.laid); a model the window keeps holds none
		laid : [Unlaid, Laid({ most : U64, sp : { gap : F32, title : F32, line : Bool } })],
	}

	# What a finished reload leaves of the view: what the load read, on the
	# family the athlete was looking at.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..fresh, spine_idx: kept.spine_idx }
}
