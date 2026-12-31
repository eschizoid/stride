# stride-core: the words both surfaces say about what stride can't tell
# and the step that settles it.
#
# The terminal names a step by its command. The window names it in words a
# person acts on: with a coach agent at hand, what to tell the coach; with
# none, the command, said plainly as something done in a terminal. A text
# that names what stride can't tell uses one phrase on both surfaces, and a
# pace's change says its direction in words, so a sign never stands for
# faster or slower.
import Sports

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
	# into that phrase and said once in a text; any other backticked text
	# loses its backticks.
	in_terminal : Str -> Str
	in_terminal = |text| terminal_said(text, Bool.False)

	# in_terminal keeping each command's backticks, for a view that sets a
	# command in the data face (a note's bullets)
	in_terminal_marked : Str -> Str
	in_terminal_marked = |text| terminal_said(text, Bool.True)

	# A told effort's example says the numbers are the athlete's own: copied
	# unchanged it would set a false threshold. The engine writes it before
	# such a command, and a terminal step keeps it after "in a terminal".
	own_numbers : Str
	own_numbers = "with your own numbers: "

	expect in_terminal("from today - with your own numbers: `stride tell run 5k/25:00`") == "from today - in a terminal, with your own numbers: stride tell run 5k/25:00"
		and in_terminal("told to stride (with your own numbers: `stride tell run 5k/25:00`), settles it") == "told to stride (in a terminal, with your own numbers: stride tell run 5k/25:00), settles it"

	terminal_said : Str, Bool -> Str
	terminal_said = |text, marked| {
		parts = Str.split_on(text, "`")
		List.fold(
			List.map_with_index(parts, |p, i| { p, i }),
			"",
			|acc, e| {
				p = e.p
				cmd = if (marked) "`${p}`" else p
				if e.i % 2 == 0 {
					Str.concat(acc, p)
				} else if Str.starts_with(p, "stride ") {
					if (Str.ends_with(acc, own_numbers)) "${Str.drop_suffix(acc, own_numbers)}in a terminal, ${own_numbers}${cmd}"
					else if (Str.contains(acc, "in a terminal: ") or Str.contains(acc, "In a terminal: ")) "${acc}${cmd}"
					else if (Str.ends_with(acc, ": ")) "${Str.drop_suffix(acc, ": ")} in a terminal: ${cmd}"
					else if (Str.ends_with(acc, ". ")) "${acc}In a terminal: ${cmd}"
					else "${acc}in a terminal: ${cmd}"
				} else {
					Str.concat(acc, p)
				}
			},
		)
	}

	expect in_terminal("from today: `stride setup`, or `stride tell run <effort>`") == "from today in a terminal: stride setup, or stride tell run <effort>"
		and in_terminal_marked("a marked test: `stride mark <id> 5k`") == "a marked test in a terminal: `stride mark <id> 5k`"

	# ── an engine text's step, for a coach ─────────────────────────────────
	# An engine text as the window says it: a sync step as the window's own
	# key (windowed); then, with a coach agent at hand, every command clause
	# the engine writes in its words for a coach (for_coach), and with none,
	# each command read plainly as a terminal step (in_terminal).
	# step_marked keeps each command's backticks, for a view that sets a
	# command in the data face.
	step : Bool, Str -> Str
	step = |agent, text| in_terminal(if (agent) for_coach(windowed(text)) else for_terminal(windowed(text)))

	step_marked : Bool, Str -> Str
	step_marked = |agent, text| in_terminal_marked(if (agent) for_coach(windowed(text)) else for_terminal(windowed(text)))

	# Without a coach, a marked test reads as the test it is before its
	# command: "or a 5K test you mark - in a terminal: stride mark <id> 5k",
	# and an effort marked for its zones says what it is before the command
	# that marks it. A step that is a command and what it does reads as the
	# command alone (terminal_steps).
	for_terminal : Str -> Str
	for_terminal = |text| {
		zoned = Str.replace_each(
			Str.replace_each(text, "a 30-minute all-out effort marked with `stride mark <id> tt30 --apply-zones` sets zones from your own threshold", "a 30-minute all-out effort you mark as a test sets zones from your own threshold - `stride mark <id> tt30 --apply-zones`"),
			"marked with `stride mark <id> tt30 --apply-zones`",
			"marked as a test - `stride mark <id> tt30 --apply-zones`",
		)
		marked = List.fold(tests, zoned, |acc, t| Str.replace_each(acc, "or a marked test: ${mark(t.kind)}", "or ${t.words} you mark - ${mark(t.kind)}"))
		List.fold(terminal_steps, marked, |acc, c| Str.replace_each(acc, c.terminal, c.plain))
	}

	# The steps a terminal reads as their command and what it does: the
	# analyze that scores sessions never scored, as the command alone, the
	# setup that proposes zones, and of the two heart rates that set them
	# where no Strava account proposes them, the maximum alone, which fits a
	# card; `stride doctor` in a terminal names both.
	terminal_steps : List({ terminal : Str, plain : Str })
	terminal_steps = [
		{ terminal: " not scored yet - `stride analyze` scores them", plain: " not scored yet - `stride analyze`" },
		{ terminal: " not scored yet - `stride analyze` scores it", plain: " not scored yet - `stride analyze`" },
		{ terminal: "run `stride setup`, which proposes them from your activities' heart rates", plain: "`stride setup` proposes them from your activities' heart rates" },
		{ terminal: zones_remedy, plain: "`stride setup max_hr=<bpm>` sets them from your maximum heart rate" },
	]

	expect step(Bool.False, "your heart-rate zones are not set - ${zones_remedy}") == "your heart-rate zones are not set - in a terminal: stride setup max_hr=<bpm> sets them from your maximum heart rate"
		and step(Bool.True, zones_remedy) == "tell the coach your maximum heart rate, or your average over an all-out 30 to 60 minute effort, and stride sets your zones from it"

	expect step(Bool.False, "one 20-minute effort sets it, or a marked test: `stride mark <id> ftp20`") == "one 20-minute effort sets it, or a 20-minute test you mark - in a terminal: stride mark <id> ftp20"

	# A sync the engine names as `stride sync` is the window's U, with a
	# coach or without one; the full resync (`--all`) stays a command. So is
	# the analyze that scores again the sessions waiting to be scored again,
	# since U's sync settles analyze; the engine writes that step only while
	# a Strava account is connected, as sync refuses without one
	# (Health.again_step).
	windowed : Str -> Str
	windowed = |text| List.fold(syncs, text, |acc, c| Str.replace_each(acc, c.terminal, c.coach))

	syncs : List({ terminal : Str, coach : Str })
	syncs = [
		{ terminal: "`stride sync` fetches them, and `stride analyze` reads their bests", coach: "press U to sync, which fetches them and reads their bests" },
		{ terminal: "`stride sync` fetches them, and `stride analyze` reads their efforts", coach: "press U to sync, which fetches them and reads their efforts" },
		{ terminal: "`stride sync` fetches them from Strava", coach: "press U to sync, which fetches them from Strava" },
		{ terminal: "`stride sync` fetches them", coach: "press U to sync, which fetches them" },
		{ terminal: "then `stride sync`", coach: "then press U to sync" },
		{ terminal: "`stride analyze` scores them again", coach: "press U to update" },
		{ terminal: "`stride analyze` scores it again", coach: "press U to update" },
	]

	# an engine text with each command clause the engine writes (clauses)
	# in the coach's words, and any command no clause names said as what the
	# coach does for the athlete (coach_does), so no command is left; a
	# command that fixes a setting is the athlete's to ask the coach for
	for_coach : Str -> Str
	for_coach = |text| {
		said = List.fold(clauses, text, |acc, c| Str.replace_each(acc, c.terminal, c.coach))
		parts = Str.split_on(said, "`")
		done = Str.join_with(List.map_with_index(parts, |p, i| if (i % 2 == 1 and Str.starts_with(p, "stride ")) coach_does(p) else if (i % 2 == 1) "`${p}`" else p), "")
		Str.replace_each(done, "the coach fixes it", "ask the coach to fix it")
	}

	# a command no clause names, as what the coach does for the athlete, by
	# its verb
	coach_does : Str -> Str
	coach_does = |cmd| {
		verb = (List.get(Str.split_on(cmd, " "), 1)) ?? ""
		if (verb == "sync") (if (Str.contains(cmd, "--all")) "a full sync the coach runs" else "a sync (press U)")
		else if (verb == "analyze") "an analyze the coach runs"
		else if (verb == "mark") "a test you tell the coach about"
		else if (verb == "tell" or verb == "untell") "telling the coach"
		else if (verb == "rate") "a rating told to the coach"
		else if (verb == "setup") "the coach's setup"
		else "the coach"
	}

	expect step(Bool.True, "`stride activities` lists them first; `stride sync --all` replaces each one") == "the coach lists them first; a full sync the coach runs replaces each one"
		and step(Bool.False, "fix the line, then `stride sync`") == "fix the line, then press U to sync"
		and step(Bool.True, "`stride sync` fetches them, and `stride analyze` reads their bests") == "press U to sync, which fetches them and reads their bests"
		and step(Bool.True, "`stride analyze` scores them") == "ask the coach to score them again"

	# A session waiting to be scored again, with a Strava account connected,
	# is scored again by the window's U, beside a coach or not; without one,
	# the athlete asks the coach to score it again. One never scored is the
	# coach's to score, or a terminal's analyze without one; a setting's fix
	# is the coach's to ask for, or its command in a terminal. Each in the
	# singular and plural.
	expect step(Bool.True, "`stride analyze` scores them again") == "press U to update, or ask the coach"
		and step(Bool.False, "`stride analyze` scores it again") == "press U to update"
		and step(Bool.True, "`stride analyze` scores it") == "ask the coach to score it again"
		and step(Bool.False, "`stride analyze` scores them") == "in a terminal: stride analyze scores them"
		and step(Bool.True, "73 of 90 sessions scored; 17 not scored yet - `stride analyze` scores them") == "73 of 90 sessions scored; 17 not scored yet - ask the coach to score them"
		and step(Bool.False, "73 of 90 sessions scored; 17 not scored yet - `stride analyze` scores them") == "73 of 90 sessions scored; 17 not scored yet - in a terminal: stride analyze"
		and step(Bool.True, "89 of 90 sessions scored; 1 not scored yet - `stride analyze` scores it") == "89 of 90 sessions scored; 1 not scored yet - ask the coach to score it"
		and step(Bool.False, "89 of 90 sessions scored; 1 not scored yet - `stride analyze` scores it; 1 waits to be scored again") == "89 of 90 sessions scored; 1 not scored yet - in a terminal: stride analyze; 1 waits to be scored again"
		and step(Bool.True, "69 of 90 sessions scored; 21 not scored yet - `stride analyze` scores them; 3 wait to be scored again") == "69 of 90 sessions scored; 21 not scored yet - ask the coach to score them; 3 wait to be scored again"
		and step(Bool.True, "`stride config set hr_z1_max <value>` fixes it") == "ask the coach to fix it"
		and step(Bool.False, "`stride config set hr_z1_max <value>` fixes it") == "in a terminal: stride config set hr_z1_max <value> fixes it"

	# The command clauses the engine writes into a reason or a next step,
	# each with the coach's words for it, the longer before the shorter they
	# hold. The engine composes its texts from these forms (mark, told), so
	# the window finds each one whole.
	clauses : List({ terminal : Str, coach : Str })
	clauses = List.join([
		[
			{ terminal: Sports.css_mark, coach: Str.replace_each(Sports.css_how, "a CSS test,", "a CSS test you tell the coach about,") },
		],
		[
			{ terminal: "a rating on Strava's save screen (\"How did that activity feel?\") or ${rate} scores one from your rating", coach: "rate how hard it felt on Strava, or tell the coach" },
			{ terminal: rate_step(Bool.False), coach: "rate how hard it felt on Strava, or tell the coach" },
			{ terminal: rate_step(Bool.True), coach: "rate how hard they felt on Strava, or tell the coach" },
			{ terminal: "a rating (${rate}) or, with neither,", coach: "a rating on Strava or one told to the coach, or, with none of these," },
			{ terminal: "a rating (${rate})", coach: "a rating on Strava or one told to the coach" },
			{ terminal: "a run marked as a 5K or 3K test counts as all-out at every duration (${mark("5k")})", coach: "a run you tell the coach was a 5K or 3K test counts as all-out at every duration" },
			{ terminal: "marked with `stride mark <id> tt30 --apply-zones`", coach: "you tell the coach was a test" },
			{ terminal: "run `stride setup`, which proposes them from your activities' heart rates", coach: "ask the coach, who proposes them from your activities' heart rates" },
			{ terminal: zones_remedy, coach: "tell the coach your maximum heart rate, or your average over an all-out 30 to 60 minute effort, and stride sets your zones from it" },
			{ terminal: "; 1 not scored yet - `stride analyze` scores it", coach: "; 1 not scored yet - ask the coach to score it" },
			{ terminal: " not scored yet - `stride analyze` scores them", coach: " not scored yet - ask the coach to score them" },
			{ terminal: "press U to update", coach: "press U to update, or ask the coach" },
			{ terminal: "`stride analyze` scores them", coach: "ask the coach to score them again" },
			{ terminal: "`stride analyze` scores it", coach: "ask the coach to score it again" },
			{ terminal: "or `stride strength import` the log", coach: "or give the coach the log" },
		],
		List.join(
			List.map(
				tests,
				|t| [
					{ terminal: "a marked test, timed over its samples, sets one too: ${mark(t.kind)}", coach: "${t.words} you tell the coach about, timed over its samples, sets one too" },
					{ terminal: "a marked test sets one too: ${mark(t.kind)}", coach: "${t.words} you tell the coach about sets one too" },
					{ terminal: "or a marked test: ${mark(t.kind)}", coach: "or tell the coach which ${t.noun} was ${t.words}" },
					{ terminal: "once marked as a test (${mark(t.kind)})", coach: "once you tell the coach it was a test" },
					{ terminal: "marked as a test (${mark(t.kind)})", coach: "told to the coach as a test" },
					{ terminal: "${t.words} (${mark(t.kind)})", coach: "${t.words} you tell the coach about" },
				],
			),
		),
		List.map(tells, |c| { terminal: " told to stride (${own_numbers}`${c}`)", coach: " told to the coach" }),
		List.map(tells, |c| { terminal: " told to stride (`${c}`)", coach: " told to the coach" }),
		List.map(["run", "ride", "row", "swim", "<sport>"], |s| { terminal: Sports.tell_effort_how(s), coach: Sports.tell_effort_coach }),
	])

	# The step that scores a session with no load, one or `many`: the
	# athlete's rating of how hard it felt.
	rate_step : Bool -> Str
	rate_step = |many| "rate how hard ${if (many) "they" else "it"} felt on Strava, or ${rate}"

	expect step(Bool.True, "1 session has no load - ${rate_step(Bool.False)}") == "1 session has no load - rate how hard it felt on Strava, or tell the coach"
		and step(Bool.False, "2 sessions have no load - ${rate_step(Bool.True)}") == "2 sessions have no load - rate how hard they felt on Strava, or in a terminal: stride rate <id> <1-10>"

	# what sets heart-rate zones where no Strava account is connected to
	# propose them
	zones_remedy : Str
	zones_remedy = "give one heart rate and all four bounds follow: `stride setup max_hr=<bpm>` (your maximum heart rate) or `stride setup threshold_hr=<bpm>` (your average over an all-out 30 to 60 minute effort)"

	# `stride rate` as the engine writes it in a step
	rate : Str
	rate = "`stride rate <id> <1-10>`"

	# a marked test of `kind`, as the command the engine writes
	mark : Str -> Str
	mark = |kind| "`stride mark <id> ${kind}`"

	# the test kinds a threshold's step names, each with the session it is
	# and its name in words
	tests : List({ kind : Str, noun : Str, words : Str })
	tests = [
		{ kind: "5k", noun: "run", words: "a 5K test" },
		{ kind: "3k", noun: "run", words: "a 3K test" },
		{ kind: "ftp20", noun: "session", words: "a 20-minute test" },
		{ kind: "ramp", noun: "ride", words: "a ramp test" },
		{ kind: "cp3-12", noun: "session", words: "a 3- and 12-minute test" },
		{ kind: "css", noun: "swim", words: "a CSS test" },
		{ kind: "tt30", noun: "session", words: "a 30-minute test" },
	]

	# names joined as a sentence lists them: "walking", "walking and
	# hiking", "walking, hiking and strength"
	and_list : List(Str) -> Str
	and_list = |xs|
		match xs {
			[] => ""
			[one] => one
			_ => "${Str.join_with(List.drop_last(xs, 1), ", ")} and ${(List.last(xs)).ok_or("")}"
		}

	expect and_list([]) == "" and and_list(["walking"]) == "walking" and and_list(["walking", "hiking"]) == "walking and hiking" and and_list(["walking", "hiking", "strength"]) == "walking, hiking and strength"

	# The told effort that settles the sports named, as the command: the
	# sport's own form for one family, the general one for several or none.
	tell_for : List(Str) -> Str
	tell_for = |sports| {
		fams = List.fold(List.map(sports, |s| Sports.population_family(Sports.canonical(s))), [], |acc, f| if (List.contains(acc, f)) acc else List.append(acc, f))
		form = match fams {
			["Ride"] => "stride tell ride 20min/210W"
			["Rowing"] => "stride tell row 5000m/21:40"
			["Run"] => "stride tell run 5k/25:00"
			["Swim"] => "stride tell swim 400m/8:10,200m/3:50"
			_ => "stride tell <sport> <effort>"
		}
		if (Str.contains(form, "<")) "`${form}`" else "${own_numbers}`${form}`"
	}

	expect tell_for(["Rowing", "VirtualRow"]) == "with your own numbers: `stride tell row 5000m/21:40`" and tell_for(["Ride", "Run"]) == "`stride tell <sport> <effort>`"

	# the told efforts a step names, as the commands the engine writes
	tells : List(Str)
	tells = ["stride tell <sport> <effort>", "stride tell ride 20min/210W", "stride tell row 5000m/21:40", "stride tell run 5k/25:00", "stride tell swim 400m/8:10,200m/3:50 --open-water", "stride tell swim 400m/8:10,200m/3:50"]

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

	# a family's sessions in plain words, "runs" or "rowing sessions"
	sessions_of : Str -> Str
	sessions_of = |fam| if (fam == "Run") "runs" else if (fam == "Ride") "rides" else if (fam == "Rowing") "rowing sessions" else if (fam == "Swim") "swims" else "sessions"

	# A threshold heart rate has not confirmed, said for its family: with too
	# little heart rate on the sessions behind it to judge them
	# (Thresholds.seconds_from_zone), stride can't tell whether they were
	# hard, so it may be the athlete's easy output. One sentence for the
	# engine's doctor and the window's note.
	unconfirmed_why : Str -> Str
	unconfirmed_why = |fam| {
		noun = sessions_of(fam)
		easy = if (fam == "Rowing") "ones" else noun
		"with too little heart rate on those ${noun}, stride can't tell whether they were hard, so it may come from easy ${easy}"
	}

	expect unconfirmed_why("Rowing") == "with too little heart rate on those rowing sessions, stride can't tell whether they were hard, so it may come from easy ones"

	# what a surface says while no timezone and no offset is set, so stride
	# reads today in UTC
	utc_days : Str
	utc_days = "days are counted in UTC until you set your timezone"

	# ── where fitness starts ───────────────────────────────────────────────
	# A seeded start (ADR 0029), said where fitness, fatigue or form are
	# shown: the history's first day and the seed, the load held across
	# its first four weeks, as a reading. The short form names no number,
	# for a page that draws the line itself.
	history_start : Str, Str -> Str
	history_start = |first, seed| "your history starts on ${first}, so fitness and fatigue start at ${seed}, the average of its first four weeks"

	history_start_short : Str -> Str
	history_start_short = |first| "fitness starts on ${first} at the average of the history's first four weeks"

	expect history_start("2026-10-08", "56.7") == "your history starts on 2026-10-08, so fitness and fatigue start at 56.7, the average of its first four weeks"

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
	commands = ["--help", "--version", "-h", "help", "activities", "activity", "analyze", "auth", "compare", "complete", "config", "doctor", "event", "events", "exercises", "import", "init", "load", "mark", "pace-curve", "plan", "power-curve", "progress", "project", "rate", "relabel", "reps", "review", "season", "setup", "skip", "stats", "strength", "summary", "sync", "tell", "top", "tte", "unmark", "untell", "viz", "weather", "week", "zones"]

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

# a command that opens a sentence after another opens with a capital, and
# one that opens a line, such as a tile's, reads in lower case
expect Say.in_terminal("The name. `stride weather place <name>` looks a town up.") == "The name. In a terminal: stride weather place <name> looks a town up."
	and Say.in_terminal("`stride event add <date> <name>`") == "in a terminal: stride event add <date> <name>"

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

# The engine's steps read in the coach's words beside a coach, with no
# command left, and as commands done in a terminal without one: a test, a
# told effort, a rating and the zones' test.
expect {
	next = "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> 5k`"
	settle = "a heart-rate strap on one hard session, or a 5K test, recent race or best time told to stride (`stride tell run 5k/25:00`), settles it"
	css = "a hard 400 m and a faster 200 m between rests in two swims within 60 days, or a CSS test (`stride mark <id> css`), sets one"
	rated = "a rating on Strava's save screen (\"How did that activity feel?\") or `stride rate <id> <1-10>` scores one from your rating"
	Say.step(Bool.True, next) == "one 20-minute effort with 5:00 above zone 3 sets it, or tell the coach which run was a 5K test"
		and Say.step(Bool.True, settle) == "a heart-rate strap on one hard session, or a 5K test, recent race or best time told to the coach, settles it"
		and Say.step(Bool.True, css) == "a hard 400 m and a faster 200 m between rests in two swims within 60 days, or a CSS test you tell the coach about, sets one"
		and Say.step(Bool.True, rated) == "rate how hard it felt on Strava, or tell the coach"
		and Say.step(Bool.True, "until one is set, a session scores from its heart rate, a rating (`stride rate <id> <1-10>`) or, with neither, your median for the sport") == "until one is set, a session scores from its heart rate, a rating on Strava or one told to the coach, or, with none of these, your median for the sport"
		and Say.step(Bool.True, "(a 30-minute all-out effort marked with `stride mark <id> tt30 --apply-zones`)") == "(a 30-minute all-out effort you tell the coach was a test)"
		and Say.step(Bool.False, next) == "one 20-minute effort with 5:00 above zone 3 sets it, or a 5K test you mark - in a terminal: stride mark <id> 5k"
		and List.all([next, settle, css, rated], |t| !(Say.names_command(Say.step(Bool.True, t))))
}
