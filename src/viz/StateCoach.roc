import core.Bus
import rr.Texture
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
		# Bus.coach_setting)
		setting : Bus.CoachSetting,
		# whether the window's search of its PATH for a coaching agent has
		# answered (Agent.found!), and whether it found one; a search runs as
		# a task at launch and on R, never on a frame
		looked : Bool,
		found : Bool,
		# which agents the search found, by name (Agent.found!), none until
		# it has answered
		agents : Agent.Found,
		# whether the panel is offered, core Bus.coach_offered of the setting
		# and what the search found (offered): off, the window draws as it
		# would without the panel and never starts its terminal
		on : Bool,
		# the value of `on` the window's capabilities last published,
		# Unpublished until a publish lands and again after every load
		published : [Unpublished, Published(Bool)],
		# the line that says which agent the panel runs and on whose account,
		# shown the first time an agent starts in it and until the panel
		# closes (Agent.told_text); "" otherwise
		telling : Str,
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
		# the emoji atlas (img/emoji.png, Emoji), read the first time the
		# terminal starts, so a window whose panel never opens never reads it
		emoji : Atlas,
	}

	# The coach's keyboard and mouse on their way to the terminal
	# (TermKeys): the key held for repeat, the bytes typed and not yet
	# taken, the size the panel asks of the terminal and since when
	# (Term.Want), where paste reads from (the launcher's paste file is a
	# test's seam), why the last input was lost ("" once input lands), what
	# the pointer leaves between frames (a press sent and held, a fraction
	# of a wheel notch), the places a test's pointer script puts the pointer
	# (a test's seam as well, empty for every athlete), and the letters the
	# athlete's typing has placed on the keyboard (TermKeys.Layout).
	Typing : { held : TermKeys.Held, out : TermKeys.Out, want : Term.Want, paste_from : PasteFrom, err : Str, pointer : TermKeys.Pointer, script : List(PointerAt), learned : TermKeys.Learned }

	# where paste reads: the clipboard, the text of the file the launcher
	# named, or that file's name when it could not be read
	PasteFrom : [Clipboard, Fixed(Str), Unreadable(Str)]

	# One entry of a test's pointer script (UpdateCoach.pointer_script_of):
	# on the host's cycle `cycle`, the pointer moves to the middle of the
	# coach grid's cell `col`, `row`, with the left button held or not, and
	# turns the wheel by `wheel`.
	PointerAt : { cycle : U64, col : U64, row : U64, held : Bool, wheel : F32 }

	# The emoji atlas: not asked for, on its way, the picture the panel
	# draws emoji from, or none to be had (the file missing or not an
	# image), after which every emoji keeps the hollow box.
	Atlas : [Unasked, Reading, Read(Texture.Texture), Unreadable]

	# whether the atlas is yet to be asked for
	atlas_unasked : Atlas -> Bool
	atlas_unasked = |a|
		match a {
			Unasked => Bool.True
			_ => Bool.False
		}

	# nothing held, nothing on its way, no size asked for yet, paste from the
	# clipboard, nothing lost, no press held, no notch waiting, no script and
	# no letter learned
	no_typing : Typing
	no_typing = { held: Nothing, out: TermKeys.idle_out, want: { size: { cols: 0, rows: 0 }, at: 0 }, paste_from: Clipboard, err: "", pointer: TermKeys.no_pointer, script: [], learned: TermKeys.no_learning }

	# the panel as a load opens it, with the flag the load read: no search
	# answered, nothing published, no terminal, no start answered, nothing
	# typed and no emoji atlas asked for
	initial : Bus.CoachSetting -> State
	initial = |setting| { setting, looked: Bool.False, found: Bool.False, agents: { claude: Bool.False, codex: Bool.False, agy: Bool.False }, on: Bus.coach_offered(setting, Bool.False), published: Unpublished, telling: "", link: Idle, who: "", began: Ran, typing: no_typing, emoji: Unasked }

	# the panel once the search for an agent has answered, with what it
	# found by name; `searched` is the same with Claude Code alone found or
	# nothing
	searched_for : State, Agent.Found -> State
	searched_for = |s, agents| { ..s, looked: Bool.True, found: Agent.any(agents), agents, on: Bus.coach_offered(s.setting, Agent.any(agents)) }

	searched : State, Bool -> State
	searched = |s, found| searched_for(s, { claude: found, codex: Bool.False, agy: Bool.False })

	# Whether a coach agent can answer what a sentence asks of it: the panel
	# offered and the agent the setting `chosen` (config coach_agent) picks
	# found on the PATH, never the shell (Agent.answers)
	answers : State, Str -> Bool
	answers = |s, chosen| s.on and Agent.answers(chosen, s.agents)

	# whether the window knows if it offers the panel: the setting decides
	# alone, or the search has answered
	known : State -> Bool
	known = |s| s.setting != Unset or s.looked

	# whether the capabilities owe a publish: the window knows what it
	# offers and has not published that
	publish_due : State -> Bool
	publish_due = |s| known(s) and s.published != Published(s.on)

	# What a finished reload leaves of the panel: the terminal, its start's
	# answers, the keyboard, what the search found and the emoji atlas are
	# kept, so a reload never restarts the coach or reads the atlas again,
	# and the flag is the one the load read, which the capabilities publish
	# again.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..kept, setting: fresh.setting, on: Bus.coach_offered(fresh.setting, kept.found), published: Unpublished }
}

# With nothing set, the panel is offered once the search finds an agent and
# not before, and is absent when it finds none; on offers it before any
# search and off never; a reload keeps what the search found and takes the
# flag the load read. Being offered starts nothing: the terminal is idle.
expect {
	unset = StateCoach.initial(Unset)
	!(unset.on) and !(StateCoach.known(unset)) and !(StateCoach.publish_due(unset))
		and (StateCoach.searched(unset, Bool.True)).on and (StateCoach.searched(unset, Bool.True)).link == Idle
		and !((StateCoach.searched(unset, Bool.False)).on) and StateCoach.known(StateCoach.searched(unset, Bool.False))
		and (StateCoach.initial(On)).on and StateCoach.known(StateCoach.initial(On)) and !((StateCoach.searched(StateCoach.initial(Off), Bool.True)).on)
		and (StateCoach.on_reload(StateCoach.searched(unset, Bool.True), StateCoach.initial(Off))).on == Bool.False
		and (StateCoach.on_reload(StateCoach.searched(StateCoach.initial(Off), Bool.True), StateCoach.initial(Unset))).on
		and StateCoach.publish_due(StateCoach.searched(unset, Bool.True)) and !(StateCoach.publish_due({ ..StateCoach.searched(unset, Bool.True), published: Published(Bool.True) }))
}
