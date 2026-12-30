# stride-core: the words both surfaces say about what stride can't tell
# and the step that settles it.
#
# The terminal names a step by its command. The window names it in words a
# person acts on: with a coach agent at hand, what to tell the coach; with
# none, the command, said plainly as something done in a terminal. A text
# that names what stride can't tell uses one phrase on both surfaces, and a
# pace's change says its direction in words, so a sign never stands for
# faster or slower.
Say :: [].{
	# ── the step, for a coach or for a terminal ────────────────────────────
	# The window's form of a step: the coach's words when a coach agent is
	# at hand and the step has them; otherwise the terminal's text with
	# every command read plainly (in_terminal).
	coach_or : Bool, Str, Str -> Str
	coach_or = |agent, coach, terminal| if (agent and !(Str.is_empty(coach))) coach else in_terminal(terminal)

	# A terminal's text as a window without a coach says it: each command,
	# set in backticks for a terminal, read as a step done in a terminal,
	# "in a terminal: stride tell run 5k/25:00", the colon before it taken
	# into that phrase; any other backticked text loses its backticks.
	in_terminal : Str -> Str
	in_terminal = |text| {
		parts = Str.split_on(text, "`")
		List.fold(
			List.map_with_index(parts, |p, i| { p, i }),
			"",
			|acc, e| {
				p = e.p
				if e.i % 2 == 0 {
					Str.concat(acc, p)
				} else if Str.starts_with(p, "stride ") {
					if (Str.ends_with(acc, ": ")) "${Str.drop_suffix(acc, ": ")} in a terminal: ${p}" else "${acc}in a terminal: ${p}"
				} else {
					Str.concat(acc, p)
				}
			},
		)
	}

	# ── what stride can't tell ─────────────────────────────────────────────
	# a threshold, or a split, that heart rate has not confirmed (the code
	# `unjudged` in the JSON)
	not_confirmed : Str
	not_confirmed = "not confirmed"

	# what heart rate has not confirmed, as a list's heading names it
	not_confirmed_by_hr : Str
	not_confirmed_by_hr = "not confirmed by heart rate"

	# a fact stride can't tell, and why: "stride can't tell how hard ...:
	# it knows no ..."
	cant_tell : Str, Str -> Str
	cant_tell = |what, because| "stride can't tell ${what}: ${because}"

	# ── a pace's change ───────────────────────────────────────────────────
	# A pace's change in whole seconds, this pace against the one before,
	# said with its direction: fewer seconds is faster.
	Change : { text : Str, dir : [Faster, Slower, Same] }

	pace_change : I64 -> Change
	pace_change = |d|
		if (d < 0) { text: "${(0 - d).to_str()} s faster", dir: Faster }
		else if (d > 0) { text: "${d.to_str()} s slower", dir: Slower }
		else { text: "same", dir: Same }

	# ── what no text says ─────────────────────────────────────────────────
	# Words a person can't act on, which the window's label gate refuses in
	# every text it draws; the codes the JSON carries keep them.
	unsaid : List(Str)
	unsaid = ["unjudged", "not told"]

	# the unsaid words a text holds, in any case, as whole words
	unsaid_in : Str -> List(Str)
	unsaid_in = |s| {
		ws = words(s)
		List.keep_if(unsaid, |u| runs(ws, words(u)))
	}

	# The stride commands, by verb, as the engine's parser answers to them;
	# an expect in cli Command holds this list to its command_names.
	commands : List(Str)
	commands = ["--help", "--version", "-h", "help", "activities", "activity", "analyze", "auth", "compare", "complete", "config", "doctor", "event", "events", "import", "init", "load", "mark", "pace-curve", "plan", "power-curve", "progress", "project", "rate", "relabel", "reps", "review", "season", "setup", "skip", "stats", "strength", "summary", "sync", "tell", "top", "tte", "unmark", "untell", "viz", "weather", "week", "zones"]

	# whether a text names a stride command: "stride" and a command's verb
	# as consecutive whole words, in any case
	names_command : Str -> Bool
	names_command = |s| {
		ws = words(s)
		List.any(commands, |c| runs(ws, List.prepend(words(c), "stride")))
	}

	words : Str -> List(Str)
	words = |s| {
		folded = List.map(Str.to_utf8(s), |b| if (b >= 'A' and b <= 'Z') b + 32 else if ((b >= 'a' and b <= 'z') or (b >= '0' and b <= '9')) b else ' ')
		List.keep_if(Str.split_on(Str.from_utf8_lossy(folded), " "), |w| w != "")
	}

	runs : List(Str), List(Str) -> Bool
	runs = |ws, t| {
		k = List.len(t)
		if (k == 0 or k > List.len(ws)) Bool.False
		else if (List.take_first(ws, k) == t) Bool.True
		else runs(List.drop_first(ws, 1), t)
	}
}

# a coach agent at hand reads the coach's words; with none, or with no words
# for a coach, the command is read as a step done in a terminal
expect Say.coach_or(Bool.True, "tell the coach which run was a 5K test", "or a marked test: `stride mark <id> 5k`") == "tell the coach which run was a 5K test"
	and Say.coach_or(Bool.False, "tell the coach which run was a 5K test", "or a marked test: `stride mark <id> 5k`") == "or a marked test in a terminal: stride mark <id> 5k"
	and Say.coach_or(Bool.True, "", "a rating (`stride rate <id> <1-10>`)") == "a rating (in a terminal: stride rate <id> <1-10>)"
	and Say.in_terminal("the `ftp` key") == "the ftp key"

# a pace that fell by seconds is faster, one that rose slower, and never a
# bare sign
expect Say.pace_change(-22) == { text: "22 s faster", dir: Faster } and Say.pace_change(5) == { text: "5 s slower", dir: Slower } and Say.pace_change(0) == { text: "same", dir: Same }

# the window's gate words: an unsaid word as whole words in any case, and a
# command only after "stride"
expect Say.unsaid_in("Unjudged threshold pace 7:10") == ["unjudged"] and Say.unsaid_in("share not told") == ["not told"] and Say.unsaid_in("not confirmed") == []
expect Say.names_command("run stride setup in a terminal") and Say.names_command("in a terminal: stride pace-curve 90 Run") and !(Say.names_command("stride can't tell how hard")) and !(Say.names_command("what stride knows"))
expect Say.cant_tell("how hard 4.5 h were", "it knows no hard rowing effort") == "stride can't tell how hard 4.5 h were: it knows no hard rowing effort"
