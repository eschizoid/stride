import Db

StateHealth :: [].{
	# The health tab's state, one field of the window's model (Ui.Model's
	# `health`): its type, the value a load opens it with, and what a
	# finished reload keeps of it. Health draws it.

	State : {
		# `stride doctor --json` as the tab reads it (Db.load_health!)
		read : Db.HealthRead,
		# the first block each of the tab's two lists draws (Scroll)
		off : { thr : U64, easy : U64 },
		# whether a load has landed since doctor last ran
		due : Bool,
		# the newest doctor run, whose answer alone lands
		gen : U64,
	}

	# the tab as a load opens it: doctor not asked, the lists at their top
	initial : State
	initial = { read: Unasked, off: { thr: 0, easy: 0 }, due: Bool.False, gen: 0 }

	# What a finished reload leaves of the tab: doctor's answer, the lists'
	# places and the newest run are kept, a model still booting takes the
	# load's answer, and doctor is due to run again over what the load read.
	on_reload : State, State, Bool -> State
	on_reload = |kept, fresh, booting| { ..kept, read: if (booting) fresh.read else kept.read, due: Bool.True }
}
