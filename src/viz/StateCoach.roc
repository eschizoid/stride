import Agent
import Term
import TermKeys

StateCoach :: [].{
	# The coach panel's state, one field of the window's model (Ui.Model's
	# `coach`): its type, the value a load opens it with, and what a
	# finished reload keeps of it. UpdateCoach steps it each frame and
	# TermView draws it; the split beside the views is the frame's (Pane).

	State : {
		# the panel's flag, config coach_panel as the last load read it (core
		# Bus.coach_key): off, the window draws as it would without the panel
		# and never starts its terminal
		on : Bool,
		# the coach's terminal (Term.Link), started the first time its view
		# shows with the flag on
		link : Term.Link,
		# what the terminal runs, as its chip names it (Agent.name), "" until
		# a start has answered
		who : Str,
		# how the last start began (Agent.Began), Ran until a start has
		# answered
		began : Agent.Began,
		# the keyboard on its way to the terminal (Typing)
		typing : Typing,
	}

	# The coach's keyboard and mouse on their way to the terminal
	# (TermKeys): the key held for repeat, the bytes typed and not yet
	# taken, the size the panel asks of the terminal and since when
	# (Term.Want), where paste reads from (the launcher's paste file is a
	# test's seam), why the last input was lost ("" once input lands), what
	# the pointer leaves between frames (a press sent and held, a fraction
	# of a wheel notch), and the places a test's pointer script puts the
	# pointer (a test's seam as well, empty for every athlete).
	Typing : { held : TermKeys.Held, out : TermKeys.Out, want : Term.Want, paste_from : PasteFrom, err : Str, pointer : TermKeys.Pointer, script : List(PointerAt) }

	# where paste reads: the clipboard, the text of the file the launcher
	# named, or that file's name when it could not be read
	PasteFrom : [Clipboard, Fixed(Str), Unreadable(Str)]

	# One entry of a test's pointer script (UpdateCoach.pointer_script_of):
	# on the host's cycle `cycle`, the pointer moves to the middle of the
	# coach grid's cell `col`, `row`, with the left button held or not, and
	# turns the wheel by `wheel`.
	PointerAt : { cycle : U64, col : U64, row : U64, held : Bool, wheel : F32 }

	# nothing held, nothing on its way, no size asked for yet, paste from the
	# clipboard, nothing lost, no press held, no notch waiting and no script
	no_typing : Typing
	no_typing = { held: Nothing, out: TermKeys.idle_out, want: { size: { cols: 0, rows: 0 }, at: 0 }, paste_from: Clipboard, err: "", pointer: TermKeys.no_pointer, script: [] }

	# the panel as a load opens it, with the flag the load read: no
	# terminal, no start answered and nothing typed
	initial : Bool -> State
	initial = |on| { on, link: Idle, who: "", began: Ran, typing: no_typing }

	# What a finished reload leaves of the panel: the terminal, its start's
	# answers and the keyboard are kept, so a reload never restarts the
	# coach, and the flag is the one the load read.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..kept, on: fresh.on }
}
