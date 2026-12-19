import Db

StateSettings :: [].{
	# The settings view's state (view 15), one field of the window's model
	# (Ui.Model's `settings`): its type, the value a load opens it with, and
	# what a finished reload keeps of it. UpdateSettings steps it each frame
	# and Settings draws it.

	State : {
		# the stored config the view shows, read at every load
		# (Db.load_settings!)
		stored : Db.SettingsRead,
		# what the athlete is doing on the view (SetUi)
		ui : SetUi,
	}

	# The view's own state: the selected setting by its key ("" for none;
	# "strava" is the connection's row), a field being typed into, the
	# outcome of the last write of each key that has one, and the first
	# block each of its lists draws (Scroll).
	SetUi : { sel : Str, edit : [Idle, Typing({ key : Str, text : Str })], outcomes : List(SetOutcome), off : U64, off2 : U64 }

	# A write of one key from the window: the value tried, and what became
	# of it: on its way, stored (the value it had before, the value stored,
	# and the tick it landed at), or refused with the engine's message.
	SetOutcome : { key : Str, tried : Str, state : [Saving, Saved({ was : Str, now : Str, at : U64 }), Refused(Str)] }

	no_set_ui : SetUi
	no_set_ui = { sel: "", edit: Idle, outcomes: [], off: 0, off2: 0 }

	# the view as a load opens it, over the config the load read
	initial : Db.SettingsRead -> State
	initial = |stored| { stored, ui: no_set_ui }

	# What a finished reload leaves of the view: the config the load read,
	# and what the athlete is doing on it, kept.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..kept, stored: fresh.stored }
}
