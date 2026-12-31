## A fully-parsed CLI invocation. Count arguments are validated to real numbers
## HERE (the pure layer), so the effectful `main!` never re-parses argv — it just
## dispatches on the tag. Keeping parsing pure makes every arg form unit-testable
## without a database or a process.
import Dates
import core.Bus
import core.ExerciseCatalog
import core.ConfigKeys
import core.Say

Command := [
	Init,
	Auth,

	## the guided first run (#644); bare it walks the steps, `key=value` supplies one
	Setup,
	SetupWith(Str, Str),

	## `--all` forces a full re-list: the watermark is ignored so every activity is
	## re-listed and old deletions propagate. Mostly a dev-mode start-from-scratch;
	## normal use never needs it, because a plain `sync` converges on its own (#232).
	Sync(Bool),

	## the forecast for the configured place (ADR 0023): fetched when the stored one
	## is older than three hours, or always with `--refresh`, then shown
	WeatherShow(Bool),

	## the place the forecast is for, looked up by name; the U64 picks one of the
	## matches, 1-based
	WeatherPlace(Str, U64),
	Analyze,
	Summary,
	Stats,
	Plan,
	Doctor,
	Zones,
	Strength,

	## a structured strength log Strava's MCP connector returned, read from a
	## file or from stdin when the argument is `-`
	StrengthImport(Str),

	## the library's exercises the words find (#1228), joined by spaces, and
	## the `without=` values that leave exercises out
	Exercises({ words : Str, without : List(Str) }),
	Version,

	## the window's self-published bus capabilities (#439): views, directive
	## fields, staleness - served from the database the window wrote them to
	VizCaps,
	# one poll-and-mark cycle of the window's directive lifecycle, without a
	# window: the same core.Bus statements the window runs every second, so
	# the lifecycle is testable where no window can open. ack false leaves the
	# winner pending, the state a window crashed between apply and report
	# leaves behind.
	VizTick({ ack : Bool }),

	## the coach's picks for an ask, as JSON in a file or on stdin (`-`),
	## stored for the window and the coach to read back
	VizPicks(Str),

	## the last set of picks stored
	VizPicksRead,

	## one directive for the window, written as one row of viz_directives with
	## every value checked here against core.Bus's vocabularies; -1 and "" are
	## a field not given. `wait` waits a bounded time for the window to close it.
	VizShow({ view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, family : Str, layers : Str, capture : Str, pane : Str, setting : Str, place : I64, map_id : I64, lift : Str, mistake : Str, form : Str, muscle : Str, exercise : Str, wait : Bool }),
	Compare(Str),

	## one Mon-Sun week in one payload (#640); "" is the week holding today
	Review(Str),
	Activities(U64, Str),
	Top(Str, U64, Str),
	Import(Str),
	Rate(Str, Str),

	## a session the athlete declares a threshold test, and the kind of test it was;
	## the flag applies a tt30 test's heart rate to the family's zones
	Mark(Str, Str, Bool),
	Unmark(Str),

	## a told effort (ADR 0032): the sport, the athlete's words or `none`, the
	## day it was made (empty for today) and whether a swim's times were swum
	## in open water
	Tell(Str, Str, Str, Bool),
	Untell(Str),
	Progress(Str, [Asc, Desc]),

	## time to exhaustion at a power the CALLER names (#187), against the CP
	## fit of the family a sport word names ("" is the ride family), and its
	## pace twin against the critical-speed fit of one exact sport. ADR 0010:
	## the caller states the input and stride does the arithmetic — choosing a
	## target for the athlete would be prescription.
	Tte(Str, Str),
	TtePace(Str, Str),

	## rep-level comparison: the anchor session's detected blocks against the
	## same-shaped blocks of earlier comparable sessions (#149)
	Reps(Str),
	Activity(Str),
	Load(U64),
	PowerCurve(U64, Str, Str),
	PaceCurve(U64, Str, Str),
	Season,
	WeekView,
	WeekViewAll,
	PlanAdd(Str, Str, Str, Str),
	PlanAddT(Str, Str, Str, Str, Str),
	Complete(Str, Str),
	CompleteRest(Str),

	## `complete latest`: the latest activity closing the open session on its day
	CompleteLatest,
	Skip(Str, Str),
	SkipWith(Str, Str, Str),
	Relabel(Str, Str, Str),
	RelabelWith(Str, Str, Str, Str),
	EventAdd(Str, Str),
	EventRemove(Str),
	Events,
	Project(Str),
	ProjectWith(Str, Str),
	ConfigGet(Str),
	ConfigSet(Str, Str),
	ConfigUnset(Str),
	ConfigList,
].{

	## Why parsing failed, mapped by the caller to output:
	##   ShowHelp     -> the full help text (bare invocation — not an error)
	##   UnknownCmd   -> a command name stride does not have (#163: an invocation
	##                   error, so it exits non-zero and, in JSON mode, emits an
	##                   envelope rather than help text a machine cannot parse)
	##   Usage(Str)   -> a targeted one-line hint (right command, wrong arity)
	##   BadCount(Str) -> a count argument that wasn't a number
	##   DidYouMean(Str) -> a near miss of one form, named whole (the words
	##                   after `stride`), reported as a usage error
	##   BadDirective(Str) -> a `viz show` field the window would refuse, named
	##                   with its vocabulary, before anything is written
	ParseErr : [ShowHelp, UnknownCmd(Str), Usage(Str), BadCount(Str), DidYouMean(Str), BadDirective(Str)]

	## Output-format flags (#162), pulled out of argv before command parsing:
	## `--json` / `--human` in ANY position, last one wins, and `--` ends flag
	## parsing POSIX-style so an argument whose literal value is `--json` (a skip
	## reason, a session detail) survives as `stride skip 5 -- --json`. Without
	## the terminator the strip would silently eat the value and hand the command
	## one argument too few. Lives HERE, with the rest of argv parsing, so it is
	## unit-tested by the same suite as `parse`.
	FormatMode : [ForceJson, ForceHuman, Auto]

	split_format_args : List(Str) -> { mode : FormatMode, rest : List(Str) }
	split_format_args = |args| {
		walked = List.fold(
			args,
			{ mode: Auto, rest: [], literal: False },
			|acc, a|
				if acc.literal {
					{ ..acc, rest: List.append(acc.rest, a) }
				} else if a == "--" {
					{ ..acc, literal: True }
				} else if a == "--json" {
					{ ..acc, mode: ForceJson }
				} else if a == "--human" {
					{ ..acc, mode: ForceHuman }
				} else {
					{ ..acc, rest: List.append(acc.rest, a) }
				},
		)
		{ mode: walked.mode, rest: walked.rest }
	}

	## The arguments the user typed, with no program name in front of them -> a
	## typed command. Every arity and count check lives here, in pure code.
	parse : List(Str) -> Try(Command, ParseErr)
	parse = |args|
		match args {
			["init"] => Ok(Init)
			["auth"] => Ok(Auth)
			["setup"] => Ok(Setup)
			["setup", pair] =>
				match Str.split_first(pair, "=") {
					Ok({ before: key, after: val }) if key != "" => Ok(SetupWith(key, val))
					_ => Err(Usage("setup [key=value] — one of client_id=, client_secret=, code=, timezone=, threshold_hr=, max_hr=; got '${pair}'"))
				}
			["setup", ..] => Err(Usage("setup [key=value] — one value per call"))
			["sync"] => Ok(Sync(False))
			["sync", "--all"] => Ok(Sync(True))
			["weather"] => Ok(WeatherShow(Bool.False))
			["weather", "--refresh"] => Ok(WeatherShow(Bool.True))
			# `--pick N` reads the same before the name as after it, and the words
			# left join into the name, so `weather place New York` needs no quotes
			["weather", "place", "--pick", .. as rest] => place_args(List.prepend(rest, "--pick"))
			["weather", "place", .. as rest] => place_args(rest)
			# a word that is not a flag, anywhere after `weather`, is a near miss,
			# named whole by weather_hint
			["weather", .. as rest] if List.any(rest, |w| !(Str.starts_with(w, "-"))) => Err(DidYouMean(weather_hint(rest)))
			["weather", ..] => Err(Usage("weather [--refresh]  |  weather place <name> [--pick N]"))

			## `backfill` and `basemap` are retired verbs: each answers with a pointer to
			## what does its work now rather than a bare unknown_command. `sync` does
			## backfill's, and the window's map tab fetches its own street map.
			["backfill", ..] => Err(Usage("sync — `backfill` is retired; `stride sync` drains all missing streams, and `stride sync --all` re-lists from scratch"))
			["basemap", ..] => Err(Usage("basemap — retired; the map tab fetches its own street map from OpenStreetMap as the view needs it"))
			["analyze"] => Ok(Analyze)
			["summary"] => Ok(Summary)
			["stats"] => Ok(Stats)
			["plan"] => Ok(Plan)
			["compare"] => Ok(Compare("7d"))
			["compare", period] => Ok(Compare(period))
			["review"] => Ok(Review(""))
			["review", "week"] => Ok(Review(""))
			["review", date] =>
				if Dates.is_canonical_date(date) {
					Ok(Review(date))
				} else {
					Err(Usage("review [week|YYYY-MM-DD] — '${date}' is not a date"))
				}
			["review", ..] => Err(Usage("review [week|YYYY-MM-DD]"))
			["activities"] => Ok(Activities(30, ""))
			["activities", n] => count(n, |c| Activities(c, ""))
			["activities", n, sport] => count(n, |c| Activities(c, sport))
			["top", metric] => Ok(Top(metric, 10, ""))
			["top", metric, n] => count(n, |c| Top(metric, c, ""))
			["top", metric, n, sport] => count(n, |c| Top(metric, c, sport))
			["import", src] => Ok(Import(src))
			["rate", target, rpe_str] => Ok(Rate(target, rpe_str))
			# the open-water flag reads before the sport as after the effort
			["tell", "--open-water", sport, effort, .. as flags] =>
				match tell_flags(flags) {
					Ok(f) => Ok(Tell(sport, effort, f.date, Bool.True))
					Err(_) => Err(Usage(tell_usage))
				}
			["tell", sport, effort, .. as flags] =>
				match tell_flags(flags) {
					Ok(f) => Ok(Tell(sport, effort, f.date, f.open_water))
					Err(_) => Err(Usage(tell_usage))
				}
			["tell", ..] => Err(Usage(tell_usage))
			["untell", sport] => Ok(Untell(sport))
			["untell", ..] => Err(Usage("untell <run|ride|row|swim> — forget the effort you told for a sport"))
			["unmark", id] => Ok(Unmark(id))
			["unmark", ..] => Err(Usage("unmark <activity_id> — a marked session is no longer a threshold test"))
			["mark", id, kind] => Ok(Mark(id, kind, Bool.False))
			# the flag reads the same before the id as after the kind
			["mark", "--apply-zones", id, kind] => Ok(Mark(id, kind, Bool.True))
			["mark", id, kind, "--apply-zones"] => Ok(Mark(id, kind, Bool.True))
			["mark", ..] => Err(Usage("mark <activity_id> <ftp20|ramp|cp3-12|tt30|css|5k|3k> [--apply-zones] — mark a session as a threshold test"))
			["doctor"] => Ok(Doctor)
			["tte", "pace", pace, sport] if !(Str.is_empty(Str.trim(sport))) => Ok(TtePace(pace, sport))
			["tte", "pace", ..] => Err(Usage("tte pace <pace> <sport> — time to exhaustion at a pace you name, e.g. `tte pace 4:10/km Run`"))
			["tte", watts] => Ok(Tte(watts, ""))
			["tte", watts, sport] => Ok(Tte(watts, sport))
			["tte", ..] => Err(Usage("tte <watts> [sport] — time to exhaustion at a power you name, or `tte pace <pace> <sport>`"))
			["reps"] => Ok(Reps(""))
			["reps", date] =>
				if Dates.is_canonical_date(date) {
					Ok(Reps(date))
				} else {
					# a word that is not a date is a usage error, not a data
					# answer about a date that does not exist
					Err(Usage("reps [YYYY-MM-DD] — '${date}' is not a date"))
				}
			["zones"] => Ok(Zones)
			["strength"] => Ok(Strength)
			["strength", "import", file] => Ok(StrengthImport(file))
			["strength", "import", ..] => Err(Usage("strength import <file|-> — the JSON Strava's connector returned for one or more workouts, `-` to read it from stdin"))
			["exercises"] => Err(Usage(exercises_usage))
			["exercises", .. as rest] if !(Str.is_empty(Str.trim(Str.join_with(rest, "")))) => Ok(Exercises(exercises_args(rest)))
			["exercises", ..] => Err(Usage(exercises_usage))
			["viz"] => Ok(VizCaps)
			["viz", "tick"] => Ok(VizTick({ ack: True }))
			["viz", "tick", "--no-ack"] => Ok(VizTick({ ack: False }))
			["viz", "picks"] => Ok(VizPicksRead)
			["viz", "picks", src] => Ok(VizPicks(src))
			["viz", "picks", ..] => Err(Usage("viz picks <file|-> — the picks as JSON, {\"ask\", \"left_out\", \"picks\": [{\"id\", \"reason\"}]}, in a file you wrote or on stdin"))
			# `--wait` reads the same before the fields as among them
			["viz", "show", "--wait", .. as rest] => show_args(List.prepend(rest, "--wait"))
			["viz", "show", .. as rest] => show_args(rest)
			# a bare asc/desc is a sort on the latest anchor, not a date named "desc"
			["progress"] => Ok(Progress("", Asc))
			["progress", "asc"] => Ok(Progress("", Asc))
			["progress", "desc"] => Ok(Progress("", Desc))
			# a sort word in the DATE position stays a sort word, so `progress desc asc` is a
			# usage error rather than an anchor on a workout dated "desc"
			["progress", "asc", ..] => Err(Usage("progress [date] [asc|desc]"))
			["progress", "desc", ..] => Err(Usage("progress [date] [asc|desc]"))
			# bound as `date`: the handler queries it as a date and answers
			# `no_workout_on_date`, and the command table publishes the same name
			["progress", date] => Ok(Progress(date, Asc))
			["progress", date, "asc"] => Ok(Progress(date, Asc))
			["progress", date, "desc"] => Ok(Progress(date, Desc))
			["progress", ..] => Err(Usage("progress [date] [asc|desc]"))
			["activity", id_str] => Ok(Activity(id_str))
			["load"] => Ok(Load(90))
			["load", n] => count(n, |c| Load(c))
			["season"] => Ok(Season)
			["power-curve"] => Ok(PowerCurve(90, "", ""))
			["power-curve", n] => count(n, |c| PowerCurve(c, "", ""))
			["power-curve", n, sport] => count(n, |c| PowerCurve(c, sport, ""))
			["power-curve", n, sport, setting] => count(n, |c| PowerCurve(c, sport, setting))
			["pace-curve"] => Ok(PaceCurve(90, "", ""))
			["pace-curve", n] => count(n, |c| PaceCurve(c, "", ""))
			["pace-curve", n, sport] => count(n, |c| PaceCurve(c, sport, ""))
			["pace-curve", n, sport, setting] => count(n, |c| PaceCurve(c, sport, setting))
			["week"] => Ok(WeekView)
			["week", "all"] => Ok(WeekViewAll)
			# optional fifth argument: a structured target `<reps>x<rep>@<signal>` on
			# power, heart rate, an HR zone, a session rating (RPE) or pace (ADR 0014,
			# ADR 0019), validated in Plan (bad_target) and stored beside the prose
			["plan", "add", date, session_type, detail, rationale, target] => Ok(PlanAddT(date, session_type, detail, rationale, target))
			["plan", "add", date, session_type, detail, rationale] => Ok(PlanAdd(date, session_type, detail, rationale))

			## the literal resolves BOTH ids - the latest activity and the open session
			## on its day. BOTH literal arms sit above the id arms: patterns match in
			## order, so `complete latest x` would otherwise read as a session id
			## named "latest" and refuse with the wrong code.
			["complete", "latest"] => Ok(CompleteLatest)
			["complete", "latest", ..] => Err(Usage("complete latest — closes the open session on the latest activity's day; it takes no id"))
			["complete", session_id, activity_id] => Ok(Complete(session_id, activity_id))
			["complete", session_id] => Ok(CompleteRest(session_id))
			["skip", session_id, reason, activity_id] => Ok(SkipWith(session_id, reason, activity_id))
			["skip", session_id, reason] => Ok(Skip(session_id, reason))
			# label-only edit of an existing session, ANY status: `plan add` revises open
			# sessions in place, and this is how a DONE session's label changes
			["relabel", session_id, session_type, detail, rationale] => Ok(RelabelWith(session_id, session_type, detail, rationale))
			["relabel", session_id, session_type, detail] => Ok(Relabel(session_id, session_type, detail))
			# event targets (#138, ADR 0010's projection side): a date to project toward
			["event", "add", date, name] => Ok(EventAdd(date, name))
			["event", "remove", event_id] => Ok(EventRemove(event_id))
			["events"] => Ok(Events)
			# taper projection (#189, ADR 0010): consequences of the recorded plan on a
			# date, or of a caller-passed hypothetical plan — echoed, never stored
			["project", date, plan] => Ok(ProjectWith(date, plan))
			["project", date] => Ok(Project(date))
			["config", "get", key] => Ok(ConfigGet(key))
			# bare `config` LISTS the keys that hold a value (secrets redacted): "which config
			# do I actually have set?" is a question `doctor`, which reports counts, cannot
			# answer. `just schema-check` fills `config get <key>` from this list, so its filler
			# cannot be stale, and it skips on an EMPTY LIST, a fact it checks, rather than on an
			# error code that could mean two things.
			["config"] => Ok(ConfigList)
			# Its own literal, and a distinct verb rather than `set` with a magic value: an
			# empty `config set <key> ""` would mean removal for one key class, refusal for
			# another and an empty write for a third. The arm is not order-dependent: `unset`
			# and `set` are disjoint by arity (4 argv entries vs 5) as well as by literal.
			["config", "unset", key] => Ok(ConfigUnset(key))
			["config", "set", key, val] => Ok(ConfigSet(key, val))
			["--version"] => Ok(Version)
			["week", ..] => Err(Usage("week [all] — bare `week` for this week's sessions, `week all` for the whole log"))
			# `plan all` reads as the whole session log, which is `week all`
			["plan", "all", ..] => Err(Usage("week all — `plan` is the planning bundle; the session log is `week`"))
			["plan", "add", ..] => Err(Usage("plan add <YYYY-MM-DD> <type> \"<detail>\" \"<rationale>\" [target] — plan a session, or revise the open one on that date"))
			["plan", ..] => Err(Usage("plan  |  plan add <YYYY-MM-DD> <type> \"<detail>\" \"<rationale>\" [target] — bare `plan` bundles summary + open sessions + recent activities"))
			["complete", ..] => Err(Usage("complete <session_id> [activity_id]"))
			["skip", ..] => Err(Usage("skip <session_id> \"<reason>\" [activity_id|none]"))
			["relabel", ..] => Err(Usage("relabel <session_id> <type> \"<detail>\" [\"<rationale>\"]"))
			["event", ..] => Err(Usage("event add <YYYY-MM-DD> \"<name>\"  |  event remove <event_id>"))
			["project", ..] => Err(Usage("project <YYYY-MM-DD> [\"<YYYY-MM-DD>=<RxMM:SS@WWWW>,...\"]"))
			["activity", ..] => Err(Usage("activity <activity_id>"))
			["config", ..] => Err(Usage("config get <key>  |  config set <key> <value>  |  config unset <key>"))
			# asking for help, bare or by any of the conventional spellings, is not a
			# failure; each spelling has its own arm, since no catch-all serves them
			[] => Err(ShowHelp)
			["--help"] => Err(ShowHelp)
			["-h"] => Err(ShowHelp)
			["help"] => Err(ShowHelp)
			# a leading token stride DOES have, that reached here, is a real
			# command invoked with the wrong arguments — saying "no such command
			# sync" would be false. Only a name stride does not have is unknown.
			[name, ..] =>
				if List.contains(command_names, name) {
					Err(Usage("${name} — wrong arguments for this command; run `stride` for every command's form"))
				} else {
					Err(UnknownCmd(name))
				}
		}

	## Every command name the parser answers to, so a wrong-arity invocation of a
	## REAL command reports a usage error instead of claiming the command does not
	## exist. Kept beside `parse` because it is the same fact; every name here has an
	## expect below that fails if it stops parsing to its own form.
	##
	## The VERBS from `specs`, deduped — `plan` and `plan add` are two callable forms but
	## one token to the unknown-vs-wrong-arguments branch above. Derived rather than kept
	## as a second list, so the two cannot disagree about which names exist.
	command_names : List(Str)
	command_names =
		List.fold(
			specs,
			[],
			|acc, s| {
				v = verb_of(s.name)
				if (List.contains(acc, v)) acc else List.append(acc, v)
			},
		)

	## One argument. Positional, with one exception: `sync`'s `--all` is a literal
	## flag accepted in an argument position. `name` is the placeholder as it appears
	## in usage text; a value without angle brackets must be passed verbatim.
	##
	## `example` is a value that SATISFIES this argument, and it exists so the value
	## comes from the same place the argument's existence does: every checker that
	## fills a placeholder reads it here, so a filler the command rejects and a stale
	## hardcoded one are structurally impossible.
	##
	## BOUNDARY, written into the type: this covers arguments with a STATIC valid
	## value. `<activity_id>` and `<export.zip|dir>` are empty — a consumer must read
	## empty as "not statically knowable", not as "". No export path satisfies its
	## argument without a real Strava export on disk.
	## `repeats`: the argument takes any number of words, as a search's words do,
	## so a word past the table's count is that argument again rather than a
	## usage error. Only a form's last argument repeats, and its name ends in
	## `...`, the form usage text spells it in.
	Arg : { name : Str, required : Bool, example : Str, repeats : Bool }

	## What a caller needs to INVOKE a command, not merely to name it (#219).
	##
	## `stride --json` answers with typed entries rather than bare strings. A bare
	## list lets an agent enumerate and nothing more: it cannot learn the argument
	## shape, whether a call writes to the database, whether it needs the network,
	## or which schema the answer follows.
	## ADR 0000 §10 declines an MCP server on the grounds that the CLI plus versioned
	## JSON already IS the agent interface. This is that claim taken seriously.
	##
	## ONE ENTRY PER CALLABLE FORM, not per verb: `plan` reads and `plan add` writes, so
	## a single `plan` entry could not answer `mutates` honestly for either.
	##
	## The table is HAND-WRITTEN and cross-checked, not generated. What is enforced, and
	## what is not, stated plainly because a reader who assumes the whole record is
	## machine-derived will trust the unchecked half:
	##   name (verb)  — compared against the parser's own arms, both directions, with a
	##                  count gate. Adding a command without an entry fails.
	##   name (form)  — both directions: every multi-word name must be one the parser
	##                  reaches, and every two-literal arm the parser has must be
	##                  accounted for, with the leftovers pinned as a value.
	##   schema       — must exist, every file in schemas/v4 must be claimed or pinned, AND
	##                  each form is run and its payload validated against the file it
	##                  names. A wrong-but-existing filename looks exactly like a right one.
	##   mutates      — run against a fixture copy; the database contents must not move.
	##   network      — the declared set is pinned as a value, and `Http.send!` is pinned to
	##                  its call sites: two in Strava.roc, one in OpenMeteo.roc, none
	##                  elsewhere, each handing it to src/net's `Client.at!`, where a
	##                  refused seam stops the request. src/net names no platform, so it
	##                  cannot send unless handed that function. Nothing walks the call
	##                  graph, so a command that newly reaches `Http.send!` keeps every
	##                  check green while declaring `network: false`.
	##   interactive  — the same three-check shape, against `Stdin`, with the same gap.
	##   args         — enforced in both arity directions AND in order: filling every
	##                  declared argument is never a usage error, one short of the required
	##                  count always is, and required arguments must form a prefix. Literal
	##                  arguments and enum members are matched against the parser's arms.
	##                  What is NOT enforced is the free placeholder TEXT — `<days>` versus
	##                  `<limit>` versus `<n>` — the only part a reader should treat as
	##                  declared rather than checked.
	Spec : {
		name : Str,
		args : List(Arg),

		## writes to the database. Checked against behaviour rather than trusted: the
		## offline e2e suite runs every `mutates: False` form against a copy of the
		## fixture and fails if the database CONTENTS move. Contents, not file bytes —
		## WAL means a committed write can leave db.sqlite untouched.
		mutates : Bool,

		## reaches the network: Strava, for `auth`, `setup` and `sync`.
		network : Bool,

		## blocks on a human. `auth` opens a browser and waits for a paste, so it is the
		## one form an unattended agent must not call.
		interactive : Bool,

		## the file under schemas/v4 its success payload validates against, "" when the
		## command has no machine payload of its own.
		schema : Str,

		## error codes THIS FORM can return, on top of `universal_error_codes` below.
		## The pair matters: an agent deciding whether a failure is worth retrying needs
		## to tell "this database is unreadable" (universal, retrying will not help) from
		## "no power data in the window" (specific to this form and this data).
		##
		## Two tiers rather than one list per form because most of the codes raised in
		## main.roc are boundary codes that ANY form can hit — a copy on every form of
		## `no_database` would be a drift surface with no information in it, which is the
		## trap #219 named when it left this bullet undone.
		##
		## NOT claimed to be exhaustive, and the schema says so in those words. What IS
		## mechanically true is stated by the two checks in the e2e suite: every code
		## declared here exists in the envelope contract, and every code in the envelope
		## contract is declared by some form or listed as unattributable. The second is the
		## one that matters — it makes adding a code without attributing it fail, which is
		## the direction a hand-maintained list normally rots in.
		error_codes : List(Str),
	}

	## Codes any form can return, so no form declares them. The database ones are raised
	## at main.roc's boundary and reachable from every command that opens the db; `usage` is
	## reachable from every form, including argument-less ones, by passing an extra word.
	##
	## `unknown_command` is deliberately NOT here and NOT on any form: it is what you get
	## when there is no form, so attributing it to one would be false. It is listed as
	## unattributable in the e2e completeness check, with that reason.
	universal_error_codes : List(Str)
	universal_error_codes = ["corrupt_database", "database_elsewhere", "database_error", "internal_error", "no_database", "no_home", "unreadable_database", "usage"]

	verb_of : Str -> Str
	verb_of = |name| (List.first(Str.split_on(name, " "))).ok_or(name)

	## `req`/`opt` DERIVE the example from the name wherever the name already contains it,
	## so the common case cannot drift: an alternation names its own valid values, a literal
	## is its own example, and a flag is itself. Only the shapes whose valid values are not
	## in the name — a date, a count, a config key — need `req_ex`/`opt_ex`, and those are
	## the ones a reader should have to look at.
	req : Str -> Arg
	req = |name| { name, required: True, example: example_of(name), repeats: Bool.False }

	opt : Str -> Arg
	opt = |name| { name, required: False, example: example_of(name), repeats: Bool.False }

	## ...and the explicit forms, for an argument whose valid values the name does not spell.
	req_ex : Str, Str -> Arg
	req_ex = |name, example| { name, required: True, example, repeats: Bool.False }

	opt_ex : Str, Str -> Arg
	opt_ex = |name, example| { name, required: False, example, repeats: Bool.False }

	## an argument that repeats (`repeats` on Arg), required or not
	req_rep_ex : Str, Str -> Arg
	req_rep_ex = |name, example| { name, required: True, example, repeats: Bool.True }

	opt_rep_ex : Str, Str -> Arg
	opt_rep_ex = |name, example| { name, required: False, example, repeats: Bool.True }

	## A value satisfying `name`, when the name says what it is.
	##
	## `<a|b|c>` -> `a`. That is the same reading `just schema-check`'s `case` block already
	## did ("an alternation names its own valid values; take the first"), lifted to where the
	## alternation is declared so the three consumers cannot each re-derive it differently.
	##
	## A bare literal — `all`, `--all` — is its own example. Anything else yields "", which
	## a consumer must read as "not statically knowable", NOT as an empty argument: that is
	## `<activity_id>`, whose value has to come from the data.
	example_of : Str -> Str
	example_of = |name|
		if !(Str.starts_with(name, "<")) {
			name
		} else if Str.contains(name, "|") {
			first = List.first(Str.split_on(Str.replace_each(Str.replace_each(name, "<", ""), ">", ""), "|"))
			match first {
				Ok(v) => if (Str.contains(v, "_")) "" else v
				Err(_) => ""
			}
		} else {
			""
		}

	## read-only, offline, non-interactive — the shape most commands have, so the table
	## below states only the exceptions and each exception is visible at a glance.
	reads : Str, List(Arg), Str -> Spec
	reads = |name, args, schema| { name, args, mutates: False, network: False, interactive: False, schema, error_codes: [] }

	writes : Str, List(Arg), Str -> Spec
	writes = |name, args, schema| { ..reads(name, args, schema), mutates: True }

	## reads/writes with form-specific error codes. A separate constructor rather than a
	## sixth positional argument, so the forms that have none stay one line.
	errs : Spec, List(Str) -> Spec
	errs = |spec, codes| { ..spec, error_codes: codes }

	specs : List(Spec)
	specs = [
		writes("init", [], "init.json"),
		errs({ ..writes("auth", [], "auth.json"), network: True, interactive: True }, ["missing_client_creds", "network_unreachable", "not_authenticated", "rate_limited", "refused_api_base", "stdin_closed", "strava_error"]),

		## bare, it prompts at the terminal, so it is interactive; with `key=value` it
		## reads nothing from stdin. Both can reach Strava: a `code=` exchanges it for
		## tokens, and the bare walk runs the first sync.
		errs({ ..writes("setup", [opt_ex("<key=value>", "timezone=UTC")], "setup.json"), network: True, interactive: True }, ["bad_effort", "bad_value", "effort_implausible", "effort_out_of_range", "missing_client_creds", "missing_config", "network_unreachable", "not_authenticated", "rate_limited", "refused_api_base", "stdin_closed", "strava_error", "sync_lock_lost", "sync_running", "unknown_key", "unreadable_config"]),
		errs({ ..writes("sync", [opt("--all")], "sync.json"), network: True }, ["missing_client_creds", "network_unreachable", "not_authenticated", "rate_limited", "refused_api_base", "strava_error", "sync_lock_lost", "sync_running", "unreadable_config"]),

		## both fetch from Open-Meteo, and both write: the forecast tables, or the
		## place's three config keys. A fetch that fails is an answer, not an error.
		{ ..writes("weather", [opt("--refresh")], "weather.json"), network: True },
		errs({ ..writes("weather place", [req_ex("<name>", "Chicago"), opt("--pick"), opt_ex("<n>", "1")], "weather_place.json"), network: True }, ["bad_count", "bad_pick", "no_place_match", "weather_unreachable"]),
		errs(writes("analyze", [], "analyze.json"), ["missing_config", "unreadable_activity_date", "unreadable_config"]),
		errs(writes("import", [req_ex("<export.zip|dir>", "")], "import.json"), ["empty_csv", "no_activities_csv", "unzip_failed"]),
		errs(writes("rate", [req("<activity_id|latest>"), req_ex("<1-10|none>", "7")], "rate.json"), ["activity_not_found", "bad_id", "bad_rpe", "no_activities", "unreadable_activity_date"]),
		errs(writes("mark", [req_ex("<activity_id>", ""), req("<ftp20|ramp|cp3-12|tt30|css|5k|3k>"), opt("--apply-zones")], "mark.json"), ["activity_not_found", "bad_id", "bad_test_kind", "test_distance_not_covered", "test_implausible", "test_needs_distance", "test_needs_hr", "test_needs_power", "test_speed_not_counted", "test_wrong_sport", "zones_need_lthr"]),
		errs(writes("unmark", [req_ex("<activity_id>", "")], "unmark.json"), ["bad_id", "test_not_found"]),
		errs(writes("tell", [req("<run|ride|row|swim>"), req_ex("<effort|none>", "5k/25:00"), opt_ex("<--date=YYYY-MM-DD>", "--date=2026-01-01"), opt("--open-water")], "tell.json"), ["bad_date", "bad_effort", "bad_sport", "effort_implausible", "effort_out_of_range"]),
		errs(writes("untell", [req("<run|ride|row|swim>")], "untell.json"), ["bad_sport", "told_effort_not_found"]),
		errs(writes("plan add", [req_ex("<YYYY-MM-DD>", "2099-01-01"), req_ex("<type>", "endurance"), req_ex("<detail>", "example"), req_ex("<rationale>", "example"), opt_ex("<target>", "3x12:00@230W")], "plan_add.json"), ["bad_date", "bad_target", "missing_config"]),
		errs(writes("complete", [req("<session_id>"), opt("<activity_id>")], "complete.json"), ["activity_already_linked", "activity_not_found", "activity_required", "bad_id", "session_not_found"]),

		## the resolving form: no arguments of its own, its own refusal when the
		## day holds no open session, and the date guards `latest` always carries
		errs(writes("complete latest", [], "complete.json"), ["activity_already_linked", "no_activities", "no_open_session", "unreadable_activity_date"]),
		errs(writes("skip", [req("<session_id>"), req("<reason>"), opt("<activity_id|none>")], "skip.json"), ["activity_already_linked", "activity_not_found", "bad_id", "session_done", "session_not_found"]),
		errs(writes("relabel", [req("<session_id>"), req_ex("<type>", "endurance"), req_ex("<detail>", "example"), opt_ex("<rationale>", "example")], "relabel.json"), ["bad_id", "session_not_found"]),
		errs(writes("event add", [req_ex("<YYYY-MM-DD>", "2099-01-01"), req_ex("<name>", "example")], "event_add.json"), ["bad_date"]),
		errs(writes("event remove", [req("<event_id>")], "event_remove.json"), ["bad_id", "event_not_found"]),
		reads("events", [], "events.json"),
		errs(reads("project", [req_ex("<YYYY-MM-DD>", "2099-01-01"), opt_ex("<date=target,...>", "2099-01-01=3x12:00@230W")], "project.json"), ["bad_date", "bad_target"]),
		errs(writes("config set", [req_ex("<key>", "timezone"), req_ex("<value>", "UTC")], "config.json"), ["bad_value", "derived_key", "unknown_key"]),
		# `config unset` declares NO error codes beyond the universal ones. It refuses
		# nothing: `unknown_key` cannot apply because deleting a key stride does not read is
		# the point, `derived_key` and `bad_value` are about WRITING a value the engine
		# cannot use, and removing a row produces no value at all (#276).
		errs(writes("config unset", [req_ex("<key>", "timezone")], "config_unset.json"), []),
		errs(reads("summary", [], "summary.json"), ["missing_config", "no_data", "unreadable_activity_date", "unreadable_config", "unreadable_daily_load_day"]),
		errs(reads("plan", [], "plan.json"), ["missing_config", "no_data", "unreadable_activity_date", "unreadable_config", "unreadable_daily_load_day"]),

		## `stats` refuses an unreadable activity date: `WHERE start_local >= :cutoff` is
		## NULL-false, so such a row would leave an ALL TIME total silently short.
		errs(reads("stats", [], "stats.json"), ["unreadable_activity_date"]),
		reads("doctor", [], "doctor.json"),

		## the payload is the WINDOW's claim about itself, relayed: absence of the
		## capability tables is the window never having run, an answer with a code
		errs(reads("viz", [], "viz.json"), ["no_viz_capabilities"]),

		## the window's directive lifecycle run once, headless, through the same
		## core.Bus statements the window polls with; it consumes and marks rows,
		## so it writes
		writes("viz tick", [opt("--no-ack")], "viz_tick.json"),

		## the coach's picks for an ask, judged before anything is stored, or
		## with no file the last set read back; the example is empty: a file path is not statically knowable, and `-`
		## reads stdin, which an unattended caller cannot supply
		errs(writes("viz picks", [opt_ex("<file|->", "picks.json")], "viz_picks.json"), ["bad_picks", "unreadable_file"]),

		## one directive row, every value checked before the write: a field
		## outside its vocabulary is bad_directive, a view the window did not
		## publish too, and a database no window has published to is
		## no_viz_capabilities. Each field is optional and may come in any
		## order; the examples name each field once.
		errs(writes("viz show", List.append(List.map(show_examples, |e| opt_ex("<${e.field}=value>", "${e.field}=${e.example}")), opt("--wait")), "viz_show.json"), ["bad_directive", "no_viz_capabilities"]),
		errs(reads("zones", [], "zones.json"), ["no_power_data", "no_threshold"]),

		## per-exercise progression + monthly tonnage with coverage (#522);
		## empty states are payload facts, not errors, so no codes beyond
		## the universal set
		reads("strength", [], "strength.json"),

		## the connector's JSON for strength workouts, stored per activity and
		## parsed into strength_sets at once; a workout it cannot place is a
		## `skipped` entry in the payload, not an error. The example is empty: a
		## file path is not statically knowable, and `-` reads stdin, which an
		## unattended caller filling arguments from this table cannot supply.
		errs(writes("strength import", [req_ex("<file|->", "")], "strength_import.json"), ["bad_json", "unreadable_file"]),

		## the library's exercises plain words find: a movement, a muscle or
		## body part, equipment or a name. No match is a payload fact, not an
		## error, so no codes beyond the universal set
		errs(reads("exercises", [req_rep_ex("<words>...", "pull with dumbbells"), opt_rep_ex("<without=words>...", "without=squats")], "exercises.json"), ["bad_without", "negation_in_words", "pain_in_words"]),
		errs(reads("compare", [opt("<7d|28d>")], "compare.json"), ["bad_period", "no_data", "unreadable_activity_date", "unreadable_daily_load_day"]),
		errs(reads("review", [opt_ex("<week|YYYY-MM-DD>", "week")], "review.json"), ["unreadable_activity_date", "unreadable_config"]),
		errs(reads("activities", [opt_ex("<limit>", "5"), opt_ex("<sport>", "Ride")], "activities.json"), ["bad_count"]),

		## `unreadable_activity_date` on the three forms #249 made REFUSE rather than report
		## an empty date. The split is by what the form does with the date: `activities` and
		## `top` list or rank and still report the row, so they gain no code; `activity`,
		## `reps` and `progress` compute from it — a 90-day window, a comparables filter, a
		## trend — and now name the row instead of answering over a value they invented.
		errs(reads("activity", [req("<activity_id>")], "activity.json"), ["activity_not_found", "unreadable_activity_date"]),

		## the metric set is CLOSED, so it is spelled out. A caller reading only this
		## payload cannot guess it, and it is the one required argument here whose
		## wrong value costs a round trip (`bad_metric`).
		errs(reads("top", [req("<hr|load|power|intensity|distance|time|output>"), opt_ex("<limit>", "5"), opt_ex("<sport>", "Ride")], "top.json"), ["bad_count", "bad_metric"]),

		## DAYS of lookback, not a row count — `power-curve` returns a fixed set of
		## points regardless, so `<n>` beside `activities`' `<n>` left two identical
		## shapes meaning different things.
		## `unreadable_daily_load_day` because `load` refuses a day it cannot read as
		## a week (#249). The e2e union check cannot catch an omission here: it
		## asserts the UNION of declared codes across forms, so summary, plan and
		## compare declaring this code would satisfy it even if `load` did not — a gate
		## that is green because of its neighbours, not because of the form under it.
		errs(reads("load", [opt_ex("<days>", "30")], "load.json"), ["bad_count", "unreadable_daily_load_day"]),
		errs(reads("power-curve", [opt_ex("<days>", "30"), opt_ex("<sport>", "Ride"), opt_ex("<setting>", "indoor")], "power_curve.json"), ["bad_count", "bad_setting"]),
		errs(reads("pace-curve", [opt_ex("<days>", "30"), opt_ex("<sport>", "Run"), opt_ex("<setting>", "treadmill")], "pace_curve.json"), ["bad_count", "bad_setting"]),

		## A DATE, not a workout name: the handler queries
		## `substr(start_local, 1, 10) = :date` and answers `no_workout_on_date`, and
		## this table is the one an agent reads.
		errs(reads("progress", [opt("<YYYY-MM-DD>"), opt("<asc|desc>")], "progress.json"), ["no_scorable_workouts", "no_workout_on_date", "unreadable_activity_date", "unscorable"]),

		## the power form takes a sport word and fits that word's whole family:
		## a family word as `power-curve` widens one, and a Strava spelling too,
		## which `power-curve` filters to that spelling alone. The pace form names
		## one exact sport, as `pace-curve` does, and a pace in a unit a pace
		## target is written in.
		errs(reads("tte", [req_ex("<watts>", "300"), opt_ex("<sport>", "Ride")], "tte.json"), ["bad_watts", "no_cp_fit"]),
		errs(reads("tte pace", [req_ex("<pace>", "4:10/km"), req_ex("<sport>", "Run")], "tte_pace.json"), ["bad_pace", "no_cs_fit"]),
		errs(reads("reps", [opt("<YYYY-MM-DD>")], "reps.json"), ["irregular_anchor", "no_detected_intervals", "no_intervals_on_date", "unreadable_activity_date"]),
		errs(reads("season", [], "season.json"), ["no_activities", "unreadable_activity_date", "unreadable_daily_load_day"]),

		## `week` refuses an unplanned activity whose date it cannot read (#249),
		## rather than sorting it to the epoch and listing it first.
		errs(reads("week", [opt("all")], "week.json"), ["unreadable_activity_date"]),
		reads("config", [], "config_list.json"),
		errs(reads("config get", [req_ex("<key>", "timezone")], "config.json"), ["derived_key", "not_set", "unknown_key"]),
		reads("--version", [], "version.json"),
		reads("--help", [], "commands.json"),
		reads("-h", [], "commands.json"),
		reads("help", [], "commands.json"),
	]

	## The command a stray word after `weather` meant, which itself parses:
	## `refresh` alone is the `--refresh` flag written without its dashes;
	## any other words are a place's name with `place` left out, kept with a
	## `--pick N` the place form reads, and any other flag dropped, since the
	## place form takes no other.
	weather_hint : List(Str) -> Str
	weather_hint = |words| {
		walk = hint_walk(words, { name: [], pick: [] })
		if (walk.name == ["refresh"] and List.is_empty(walk.pick)) "weather --refresh" else Str.join_with(List.concat(List.concat(["weather", "place"], walk.name), walk.pick), " ")
	}

	hint_walk : List(Str), { name : List(Str), pick : List(Str) } -> { name : List(Str), pick : List(Str) }
	hint_walk = |words, acc|
		match words {
			[] => acc
			["--pick", n, .. as rest] if List.is_empty(acc.pick) and !(Str.starts_with(n, "-")) => hint_walk(rest, { ..acc, pick: ["--pick", n] })
			[w, .. as rest] if Str.starts_with(w, "-") => hint_walk(rest, acc)
			[w, .. as rest] => hint_walk(rest, { ..acc, name: List.append(acc.name, w) })
		}

	## `weather place`'s words: one `--pick N` anywhere, the rest the place's
	## name, joined by spaces. No name, a `--pick` with no number after it, or
	## another flag is a usage error naming the shape.
	place_args : List(Str) -> Try(Command, ParseErr)
	place_args = |words| place_walk(words, [], "")

	place_usage : Str
	place_usage = "weather place <name> [--pick N] — the place's name, e.g. `stride weather place New York` or `stride weather place Springfield --pick 2`"

	place_walk : List(Str), List(Str), Str -> Try(Command, ParseErr)
	place_walk = |words, name, pick|
		match words {
			[] =>
				if List.is_empty(name) {
					Err(Usage(place_usage))
				} else if pick == "" {
					Ok(WeatherPlace(Str.join_with(name, " "), 1))
				} else {
					count(pick, |c| WeatherPlace(Str.join_with(name, " "), c))
				}
			["--pick", n, .. as rest] if pick == "" and !(Str.starts_with(n, "--")) => place_walk(rest, name, n)
			[w, .. as rest] if !(Str.starts_with(w, "--")) and w != "" => place_walk(rest, List.append(name, w), pick)
			_ => Err(Usage(place_usage))
		}

	## `viz show`'s fields in the order the command table publishes them, each
	## with a value its check accepts. They are the columns of viz_directives a
	## coach may set; `short` is left out, since the window refuses any value.
	show_examples : List({ field : Str, example : Str })
	show_examples = [
		{ field: "view", example: "0" },
		{ field: "range", example: "30" },
		{ field: "cursor_day", example: "2099-01-01" },
		{ field: "trace_day", example: "2099-01-01" },
		{ field: "ghost_day", example: "none" },
		{ field: "trace_id", example: "1" },
		{ field: "ghost_id", example: "2" },
		{ field: "family", example: "Ride" },
		{ field: "layers", example: "blocks" },
		{ field: "capture", example: "png" },
		{ field: "pane", example: "coach" },
		{ field: "setting", example: "units" },
		{ field: "place", example: "0" },
		{ field: "map_id", example: "1" },
		{ field: "lift", example: "Deadlift" },
		{ field: "mistake", example: "knees" },
		{ field: "form", example: "right" },
		{ field: "muscle", example: "Quads" },
		{ field: "exercise", example: "dumbbell-goblet-squat" },
	]

	## the fields a request gives, by the names the window publishes them by:
	## `stride viz show` refuses one the running window did not publish
	given_fields = |d|
		List.keep_oks(
			[("view", d.view >= 0), ("range", d.range != -1), ("cursor_day", d.cursor_day != ""), ("trace_day", d.trace_day != ""), ("ghost_day", d.ghost_day != ""), ("trace_id", d.trace_id >= 0), ("ghost_id", d.ghost_id >= 0), ("family", d.family != ""), ("layers", d.layers != ""), ("capture", d.capture != ""), ("pane", d.pane != ""), ("setting", d.setting != ""), ("place", d.place >= 0), ("map_id", d.map_id >= 0), ("lift", d.lift != ""), ("mistake", d.mistake != ""), ("form", d.form != ""), ("muscle", d.muscle != ""), ("exercise", d.exercise != "")],
			|(f, given)| if (given) Ok(f) else Err(NotGiven),
		)

	show_fields : List(Str)
	show_fields = List.map(show_examples, |e| e.field)

	show_usage : Str
	show_usage = "viz show <field=value>... [--wait] — each of ${Str.join_with(show_fields, ", ")} at most once, e.g. `stride viz show view=2 trace_id=1234`"

	## `viz show`'s words: field=value pairs in any order and `--wait`. More
	## words than there are fields and the flag is an arity error; any other
	## word the window would refuse is BadDirective, named with its vocabulary.
	show_args : List(Str) -> Try(Command, ParseErr)
	show_args = |words|
		if (List.len(words) > List.len(show_fields) + 1) Err(Usage(show_usage))
		else {
			empty = { view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, family: "", layers: "", capture: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "", wait: Bool.False }
			walked = List.fold_try(words, { d: empty, seen: [] }, |acc, w| show_word(acc, w))
			match walked {
				Err(why) => Err(BadDirective(why))
				Ok(acc) =>
					if (List.is_empty(acc.seen)) Err(BadDirective("a request names at least one field: ${Str.join_with(show_fields, "=, ")}="))
					else if (Bus.form_refusal(acc.d.form, acc.d.mistake) != "") Err(BadDirective(Bus.form_refusal(acc.d.form, acc.d.mistake)))
					else Ok(VizShow(acc.d))
			}
		}

	show_word = |acc, w|
		if w == "--wait" {
			if (acc.d.wait) Err("--wait given twice") else Ok({ ..acc, d: { ..acc.d, wait: Bool.True } })
		} else
			match Str.split_first(w, "=") {
				Err(_) => Err("'${w}' is not field=value; the fields are ${Str.join_with(show_fields, ", ")}")
				Ok({ before: k, after: v }) =>
					if (!(List.contains(show_fields, k))) Err("unknown field '${k}'; the fields are ${Str.join_with(show_fields, ", ")}")
					else if (List.contains(acc.seen, k)) Err("${k} given twice")
					else if (v == "") Err("${k}= names no value")
					else {
						d = show_field(acc.d, k, v)?
						Ok({ d, seen: List.append(acc.seen, k) })
					}
			}

	## one field's value, checked by the rule the window applies to it: core.Bus
	## for the vocabularies, a canonical date for a day, a positive whole number
	## for an id, for a setting the keys the settings view shows, and for a
	## lift any name, which `stride viz show` judges against the lifts on record
	show_field = |d, k, v| {
		int = |what| match Dates.arg_i64(v) {
			Ok(n) if n >= 0 => Ok(n)
			_ => Err("${k} ${v} is not ${what}")
		}
		day = if (Dates.is_canonical_date(v)) Ok(v) else Err("${k} ${v} is not a YYYY-MM-DD date")
		vocab = |why| if (why == "") Ok(v) else Err(why)
		if (k == "view") Ok({ ..d, view: int("a view id")? })
		else if k == "range" {
			r = int("30, 60 or 90")?
			_ = vocab(Bus.range_refusal(r))?
			Ok({ ..d, range: r })
		} else if (k == "cursor_day") Ok({ ..d, cursor_day: day? })
		else if (k == "trace_day") Ok({ ..d, trace_day: day? })
		else if (k == "ghost_day") Ok({ ..d, ghost_day: if (v == "none") v else day? })
		else if (k == "trace_id") Ok({ ..d, trace_id: int("an activity id")? })
		else if (k == "ghost_id") Ok({ ..d, ghost_id: int("an activity id")? })
		else if (k == "family") Ok({ ..d, family: vocab(Bus.family_refusal(v))? })
		else if (k == "layers") Ok({ ..d, layers: vocab(Bus.layers_refusal(v))? })
		else if (k == "capture") Ok({ ..d, capture: vocab(Bus.capture_refusal(v))? })
		else if (k == "pane") Ok({ ..d, pane: vocab(Bus.pane_refusal(v))? })
		else if (k == "place") Ok({ ..d, place: int("a place index")? })
		else if (k == "map_id") Ok({ ..d, map_id: int("an activity id")? })
		else if (k == "lift") (if (Str.trim(v) == "") Err("lift= names no lift") else Ok({ ..d, lift: Str.trim(v) }))
		else if (k == "mistake") (if (Str.trim(v) == "") Err("mistake= names no mistake") else Ok({ ..d, mistake: Str.trim(v) }))
		else if (k == "muscle") (if (Str.trim(v) == "") Err("muscle= names no muscle") else Ok({ ..d, muscle: Str.trim(v) }))
		else if (k == "exercise") (if (List.any(ExerciseCatalog.entries, |e| e.id == v)) Ok({ ..d, exercise: v }) else Err("exercise ${v} is no exercise of the library; `stride exercises` gives each one's id"))
		else if (k == "form") Ok({ ..d, form: v })
		else Ok({ ..d, setting: vocab(setting_refusal(v))? })
	}

	## A directive's setting as the settings view judges it: a key it shows
	## (ConfigKeys' settable keys, a per-sport zone key, or `strava`) selects
	## that row, and `key=value` writes through `stride config set`, which the
	## Strava connection refuses. No credential is a key the view shows.
	setting_refusal : Str -> Str
	setting_refusal = |s| {
		shown = |k| ConfigKeys.kind_of(k).is_ok()
		match Str.split_first(s, "=") {
			Ok({ before: k, after: _ }) =>
				if (k == "strava") "setting strava is read only: run stride auth in a terminal"
				else if (shown(k)) ""
				else "setting ${k} is not one the settings view writes"
			Err(_) => if (s == "strava" or shown(s)) "" else "setting ${s} is not one the settings view shows"
		}
	}

	count : Str, (U64 -> Command) -> Try(Command, ParseErr)
	count = |s, f|
		match Dates.arg_u64(s) {
			Ok(n) => Ok(f(n))
			Err(_) => Err(BadCount(s))
		}

	# the words of `exercises`, and the values after each `without=`
	exercises_args : List(Str) -> { words : Str, without : List(Str) }
	exercises_args = |args| {
		out = List.keep_if(args, |a| Str.starts_with(a, "without="))
		{ words: Str.trim(Str.join_with(List.keep_if(args, |a| !(Str.starts_with(a, "without="))), " ")), without: List.map(out, |a| Str.drop_prefix(a, "without=")) }
	}

	exercises_usage : Str
	exercises_usage = "exercises <words>... [without=<words>]... — the library's exercises your words find: a movement (pull, push, squat, hinge, lunge, carry, core), a muscle or body part (lats, back, legs), equipment (dumbbell, band, no equipment) or a name, e.g. `stride exercises pull with dumbbells`; without= leaves out a movement, muscle, equipment or name, e.g. without=squats"

	tell_usage : Str
	tell_usage = "tell <run|ride|row|swim> <effort|none> [--date=YYYY-MM-DD] [--open-water] — tell stride a recent best effort, e.g. run 5k/25:00, ride 20min/210W, row 5000m/21:40 or 20min/180W, swim 400m/8:10,200m/3:50 - use your own race or best, never the example"

	# a told effort's flags: the day it was made, and whether a swim's times
	# were swum in open water; any other word is refused
	tell_flags : List(Str) -> Try({ date : Str, open_water : Bool }, [BadFlag])
	tell_flags = |flags|
		match flags {
			[] => Ok({ date: "", open_water: Bool.False })
			[f, .. as rest] => {
				tail = tell_flags(rest)?
				if f == "--open-water" {
					Ok({ ..tail, open_water: Bool.True })
				} else if Str.starts_with(f, "--date=") {
					Ok({ ..tail, date: Str.drop_prefix(f, "--date=") })
				} else {
					Err(BadFlag)
				}
			}
		}
}

# a told effort parses with its flags in either order, and a stray word is a
# usage error; untelling one takes the sport alone
expect
	match Command.parse(["tell", "run", "5k/25:00"]) {
		Ok(Tell("run", "5k/25:00", "", flag)) => !(flag)
		_ => False
	}
expect
	match Command.parse(["tell", "swim", "400m/8:10,200m/3:50", "--open-water", "--date=2026-12-01"]) {
		Ok(Tell("swim", "400m/8:10,200m/3:50", "2026-12-01", flag)) => flag
		_ => False
	}
expect
	match Command.parse(["tell", "run", "5k/25:00", "--bogus"]) {
		Err(Usage(_)) => True
		_ => False
	}
expect
	match Command.parse(["tell", "run"]) {
		Err(Usage(_)) => True
		_ => False
	}
expect
	match Command.parse(["untell", "ride"]) {
		Ok(Untell("ride")) => True
		_ => False
	}

# ── tests (ALL forms — migration preserves coverage, does not trim it) ──
expect
	match Command.parse(["init"]) {
		Ok(Init) => True
		_ => False
	}
expect
	match Command.parse(["--version"]) {
		Ok(Version) => True
		_ => False
	}
expect
	match Command.parse(["compare"]) {
		Ok(Compare("7d")) => True
		_ => False
	}
expect
	match Command.parse(["compare", "28d"]) {
		Ok(Compare("28d")) => True
		_ => False
	}
expect
	match Command.parse(["activities"]) {
		Ok(Activities(30, "")) => True
		_ => False
	}
expect
	match Command.parse(["activities", "10"]) {
		Ok(Activities(10, "")) => True
		_ => False
	}
expect
	match Command.parse(["activities", "10", "rowing"]) {
		Ok(Activities(10, "rowing")) => True
		_ => False
	}
expect
	match Command.parse(["activities", "banana"]) {
		Err(BadCount("banana")) => True
		_ => False
	}
expect
	match Command.parse(["top", "load"]) {
		Ok(Top("load", 10, "")) => True
		_ => False
	}
expect
	match Command.parse(["top", "load", "5"]) {
		Ok(Top("load", 5, "")) => True
		_ => False
	}
expect
	match Command.parse(["top", "load", "x"]) {
		Err(BadCount("x")) => True
		_ => False
	}
expect
	match Command.parse(["load"]) {
		Ok(Load(90)) => True
		_ => False
	}
expect
	match Command.parse(["load", "7"]) {
		Ok(Load(7)) => True
		_ => False
	}
expect
	match Command.parse(["power-curve"]) {
		Ok(PowerCurve(90, "", "")) => True
		_ => False
	}
expect
	match Command.parse(["power-curve", "60"]) {
		Ok(PowerCurve(60, "", "")) => True
		_ => False
	}
expect
	match Command.parse(["power-curve", "60", "Ride"]) {
		Ok(PowerCurve(60, "Ride", "")) => True
		_ => False
	}
expect
	match Command.parse(["power-curve", "nope"]) {
		Err(BadCount("nope")) => True
		_ => False
	}
expect
	match Command.parse(["pz"]) {
		Err(UnknownCmd("pz")) => True
		_ => False
	}
expect
	match Command.parse(["zones"]) {
		Ok(Zones) => True
		_ => False
	}
expect
	match Command.parse(["progress"]) {
		Ok(Progress("", Asc)) => True
		_ => False
	}
expect
	match Command.parse(["progress", "2026-01-01"]) {
		Ok(Progress("2026-01-01", Asc)) => True
		_ => False
	}
# a bare sort word is a sort, not a date anchor
expect
	match Command.parse(["progress", "desc"]) {
		Ok(Progress("", Desc)) => True
		_ => False
	}
expect
	match Command.parse(["progress", "2026-01-01", "desc"]) {
		Ok(Progress("2026-01-01", Desc)) => True
		_ => False
	}
# a third arg that isn't asc/desc gets the targeted usage hint
# reps takes a DATE or nothing. A sort word here must be REFUSED at parse time —
# reaching the database returns "no detected interval structure on asc", a data
# fact about a date that does not exist.
expect
	match Command.parse(["reps", "asc"]) {
		Err(Usage(u)) => Str.contains(u, "not a date")
		_ => False
	}
expect
	match Command.parse(["reps", "notadate"]) {
		Err(Usage(u)) => Str.contains(u, "not a date")
		_ => False
	}
# a well-formed date and the bare form still parse (Command is opaque, so the
# assertion has to match rather than compare)
expect
	match Command.parse(["reps", "2026-08-16"]) {
		Ok(Reps(d)) => d == "2026-08-16"
		_ => False
	}
expect
	match Command.parse(["reps"]) {
		Ok(Reps(d)) => d == ""
		_ => False
	}
# a date-SHAPED string that is not a real day is still refused
expect
	match Command.parse(["reps", "2026-13-45"]) {
		Err(Usage(u)) => Str.contains(u, "not a date")
		_ => False
	}

expect
	match Command.parse(["progress", "2026-01-01", "sideways"]) {
		Err(Usage(u)) => Str.contains(u, "asc|desc")
		_ => False
	}
# a sort word in the DATE position is never a date: `progress desc asc` must refuse
# rather than anchor on a workout named "desc"
expect
	match Command.parse(["progress", "desc", "asc"]) {
		Err(Usage(u)) => Str.contains(u, "asc|desc")
		_ => False
	}
expect
	match Command.parse(["progress", "asc", "desc"]) {
		Err(Usage(u)) => Str.contains(u, "asc|desc")
		_ => False
	}
expect
	match Command.parse(["week"]) {
		Ok(WeekView) => True
		_ => False
	}
expect
	match Command.parse(["week", "all"]) {
		Ok(WeekViewAll) => True
		_ => False
	}
expect
	match Command.parse(["plan", "add", "2026-01-01", "vo2max", "d", "r"]) {
		Ok(PlanAdd("2026-01-01", "vo2max", "d", "r")) => True
		_ => False
	}
expect
	match Command.parse(["complete", "3", "101"]) {
		Ok(Complete("3", "101")) => True
		_ => False
	}
expect
	match Command.parse(["complete", "3"]) {
		Ok(CompleteRest("3")) => True
		_ => False
	}
expect
	match Command.parse(["skip", "3", "sick"]) {
		Ok(Skip("3", "sick")) => True
		_ => False
	}
expect
	match Command.parse(["skip", "3", "rode outdoors instead", "19755802565"]) {
		Ok(SkipWith("3", "rode outdoors instead", "19755802565")) => True
		_ => False
	}
expect
	match Command.parse(["config", "get", "ftp"]) {
		Ok(ConfigGet("ftp")) => True
		_ => False
	}
expect
	match Command.parse(["config", "unset", "hr_z2_max_ride"]) {
		Ok(ConfigUnset("hr_z2_max_ride")) => True
		_ => False
	}

expect
	match Command.parse(["config", "set", "ftp", "250"]) {
		Ok(ConfigSet("ftp", "250")) => True
		_ => False
	}
expect
	match Command.parse(["week", "next"]) {
		Err(Usage("week [all] — bare `week` for this week's sessions, `week all` for the whole log")) => True
		_ => False
	}
# `plan all` is the session log, so it points at `week all`, not at `plan add`
expect
	match Command.parse(["plan", "all"]) {
		Err(Usage(u)) => Str.contains(u, "week all")
		_ => False
	}
# `plan add` short of its four words answers with its own usage
expect
	match Command.parse(["plan", "add", "2026-01-01", "vo2max", "d"]) {
		Err(Usage(u)) => Str.starts_with(u, "plan add <YYYY-MM-DD>")
		_ => False
	}
# bare `plan` reads the plan
expect
	match Command.parse(["plan"]) {
		Ok(Plan) => True
		_ => False
	}
# bare `config` LISTS what is set, like bare `plan` and bare `week` above: the shortest
# spelling of a command answers the reader's question rather than refusing it.
expect
	match Command.parse(["config"]) {
		Ok(ConfigList) => True
		_ => False
	}
# ...while a WRONG config form is still a Usage error, so the arm above did not eat them.
# The usage string names all THREE verbs now — it enumerated two while this change added a
# third, and `config unset` is precisely the verb a reader reaches for after the new
# `bad_value` message points them at it. Both existing expects pinned the exact string, so
# the omission would have been a silent lie only in the message, not in the guard (#276).
expect
	match Command.parse(["config", "unset"]) {
		Err(Usage("config get <key>  |  config set <key> <value>  |  config unset <key>")) => True
		_ => False
	}
expect
	match Command.parse(["config", "get"]) {
		Err(Usage("config get <key>  |  config set <key> <value>  |  config unset <key>")) => True
		_ => False
	}
expect
	match Command.parse(["config", "set", "timezone"]) {
		Err(Usage("config get <key>  |  config set <key> <value>  |  config unset <key>")) => True
		_ => False
	}
expect
	match Command.parse(["wat"]) {
		Err(UnknownCmd("wat")) => True
		_ => False
	}
expect
	match Command.parse([]) {
		Err(ShowHelp) => True
		_ => False
	}

# asking for help is never an error, however it is spelled (#163)
expect {
	help_forms = [[], ["--help"], ["-h"], ["help"]]
	List.all(
		help_forms,
		|f|
			match Command.parse(f) {
				Err(ShowHelp) => True
				_ => False
			},
	)
}

# a REAL command with wrong arguments is a usage error naming itself, never
# "no such command" — the message must not assert something false
expect {
	match Command.parse(["sync", "extra"]) {
		Err(Usage(u)) => Str.contains(u, "sync")
		_ => False
	}
}
expect {
	match Command.parse(["top"]) {
		Err(Usage(_)) => True
		_ => False
	}
}
# ...and a name stride genuinely lacks is still unknown
expect {
	match Command.parse(["wat"]) {
		Err(UnknownCmd("wat")) => True
		_ => False
	}
}
# One expect per name in `command_names`, each in its minimal valid form,
# asserting each maps to its OWN variant — membership avoiding UnknownCmd is
# true by construction and could not fail, and pinning only a handful of the
# names let a deleted `season` arm ship green. Aliases share a variant with
# their long form on purpose: deleting either arm still fails here.
# example_of: mutation-proved one clause at a time, because the consuming sweeps
# cannot tell a good example from a merely-parseable one (`rate activity_id 5`
# parses and answers activity_not_found).
expect Command.example_of("all") == "all"
expect Command.example_of("--all") == "--all"
# an alternation names its own valid values; take the FIRST. Taking the last is a different
# but still-valid metric for `top`, which is exactly why no invocation-based check catches it.
expect Command.example_of("<hr|load|power|intensity|distance|time|output>") == "hr"
expect Command.example_of("<7d|28d>") == "7d"
expect Command.example_of("<asc|desc>") == "asc"
# ...unless the first alternative is a METAVARIABLE, in which case the alternation does not
# name a usable value and the answer is "not statically knowable". `rate activity_id 5` is
# the failure this clause prevents: it parses, so nothing downstream refuses it.
expect Command.example_of("<activity_id|latest>") == ""
expect Command.example_of("<activity_id|none>") == ""
# ...and a bare placeholder never names its value
expect Command.example_of("<key>") == ""
expect Command.example_of("<YYYY-MM-DD>") == ""
expect Command.example_of("<activity_id>") == ""

expect match Command.parse(["init"]) {
	Ok(Init) => True
	_ => False
}
expect match Command.parse(["auth"]) {
	Ok(Auth) => True
	_ => False
}
expect match Command.parse(["sync"]) {
	Ok(Sync(False)) => True
	_ => False
}
expect match Command.parse(["sync", "--all"]) {
	Ok(Sync(True)) => True
	_ => False
}
expect match Command.parse(["basemap"]) {
	Err(Usage(u)) => Str.contains(u, "retired") and Str.contains(u, "the map tab fetches its own street map")
	_ => False
}
expect match Command.parse(["analyze"]) {
	Ok(Analyze) => True
	_ => False
}
expect match Command.parse(["summary"]) {
	Ok(Summary) => True
	_ => False
}
expect match Command.parse(["stats"]) {
	Ok(Stats) => True
	_ => False
}
expect match Command.parse(["doctor"]) {
	Ok(Doctor) => True
	_ => False
}
expect match Command.parse(["import", "x.zip"]) {
	Ok(Import("x.zip")) => True
	_ => False
}
expect match Command.parse(["rate", "1", "5"]) {
	Ok(Rate("1", "5")) => True
	_ => False
}
expect match Command.parse(["mark", "12", "ftp20"]) {
	Ok(Mark("12", "ftp20", flag)) => !(flag)
	_ => False
}
expect match Command.parse(["mark", "12", "tt30", "--apply-zones"]) {
	Ok(Mark("12", "tt30", flag)) => flag
	_ => False
}
# the flag reads the same before the id
expect match Command.parse(["mark", "--apply-zones", "12", "tt30"]) {
	Ok(Mark("12", "tt30", flag)) => flag
	_ => False
}
expect match Command.parse(["unmark", "12"]) {
	Ok(Unmark("12")) => True
	_ => False
}
expect match Command.parse(["mark", "12"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["mark", "12", "ftp20", "--bogus"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["activity", "7"]) {
	Ok(Activity("7")) => True
	_ => False
}
expect match Command.parse(["zones"]) {
	Ok(Zones) => True
	_ => False
}
expect match Command.parse(["viz"]) {
	Ok(VizCaps) => True
	_ => False
}
expect match Command.parse(["viz", "tick"]) {
	Ok(VizTick({ ack: True })) => True
	_ => False
}
expect match Command.parse(["viz", "tick", "--no-ack"]) {
	Ok(VizTick({ ack: False })) => True
	_ => False
}
expect match Command.parse(["viz", "tick", "--ack"]) {
	Err(_) => True
	_ => False
}
expect match Command.parse(["viz", "extra"]) {
	Err(_) => True
	_ => False
}
# viz show: each field read into its own slot, in any order, the rest unset
expect match Command.parse(["viz", "show", "trace_id=20355183143", "view=2"]) {
	Ok(VizShow(d)) => d.view == 2 and d.trace_id == 20355183143 and d.range == -1 and d.ghost_id == -1 and d.cursor_day == "" and d.setting == "" and d.place == -1 and d.map_id == -1 and !d.wait
	_ => False
}
expect match Command.parse(["viz", "show", "range=60", "cursor_day=2026-12-01", "trace_day=2026-11-30", "ghost_day=none", "ghost_id=7", "--wait"]) {
	Ok(VizShow(d)) => d.range == 60 and d.cursor_day == "2026-12-01" and d.trace_day == "2026-11-30" and d.ghost_day == "none" and d.ghost_id == 7 and d.wait
	_ => False
}
expect match Command.parse(["viz", "show", "family=pace:Run@treadmill", "layers=blocks,heart_rate", "capture=webm_start", "pane=coach", "setting=units=imperial"]) {
	Ok(VizShow(d)) => d.family == "pace:Run@treadmill" and d.layers == "blocks,heart_rate" and d.capture == "webm_start" and d.pane == "coach" and d.setting == "units=imperial"
	_ => False
}
# an id past 2^53 is kept exactly, and the examples the table publishes parse
expect match Command.parse(["viz", "show", "trace_id=9007199254740993"]) {
	Ok(VizShow(d)) => d.trace_id == 9007199254740993
	_ => False
}
expect Command.parse(List.concat(["viz", "show"], List.map(List.keep_if(Command.show_examples, |e| e.field != "exercise"), |e| "${e.field}=${e.example}"))).is_ok()
	and Command.parse(["viz", "show", "exercise=dumbbell-goblet-squat"]).is_ok()
# a setting the view shows selects or writes, an empty value removes, and
# strava selects but never writes
expect List.all(["setting=units", "setting=units=", "setting=hr_z2_max_ride=150", "setting=strava", "setting=coach_agent=codex"], |w| Command.parse(["viz", "show", w]).is_ok())
# every refusal is BadDirective, named with what the window would say
expect {
	refused = |words, want|
		match Command.parse(List.concat(["viz", "show"], words)) {
			Err(BadDirective(why)) => why == want
			_ => False
		}
	refused(["view=two"], "view two is not a view id") and refused(["view=-3"], "view -3 is not a view id")
		and refused(["range=45"], "range 45 not 30/60/90") and refused(["range=x"], "range x is not 30, 60 or 90")
		and refused(["cursor_day=2026-02-30"], "cursor_day 2026-02-30 is not a YYYY-MM-DD date") and refused(["trace_day=today"], "trace_day today is not a YYYY-MM-DD date") and refused(["ghost_day=None"], "ghost_day None is not a YYYY-MM-DD date")
		and refused(["trace_id=1.5"], "trace_id 1.5 is not an activity id") and refused(["ghost_id=-1"], "ghost_id -1 is not an activity id")
		and refused(["family=Bike"], "family Bike not a sport family or pace:<sport>") and refused(["layers=heart_rate,w_prime_balance"], "layers heart_rate,w_prime_balance not a comma list of blocks/heart_rate/w_prime_balance with at most one of heart_rate and w_prime_balance, or none")
		and refused(["capture=gif"], "capture gif not png/webm_start/webm_stop") and refused(["pane=Coach"], "pane Coach not coach or views")
		and refused(["setting=strava_client_secret=x"], "setting strava_client_secret is not one the settings view writes") and refused(["setting=strava=on"], "setting strava is read only: run stride auth in a terminal") and refused(["setting=nope"], "setting nope is not one the settings view shows")
		and refused(["short=1"], "unknown field 'short'; the fields are view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, family, layers, capture, pane, setting, place, map_id, lift, mistake, form, muscle, exercise")
		and refused(["view=1", "view=2"], "view given twice") and refused(["view=1", "--wait", "--wait"], "--wait given twice") and refused(["view="], "view= names no value")
		and refused(["x"], "'x' is not field=value; the fields are view, range, cursor_day, trace_day, ghost_day, trace_id, ghost_id, family, layers, capture, pane, setting, place, map_id, lift, mistake, form, muscle, exercise")
		and refused([], "a request names at least one field: view=, range=, cursor_day=, trace_day=, ghost_day=, trace_id=, ghost_id=, family=, layers=, capture=, pane=, setting=, place=, map_id=, lift=, mistake=, form=, muscle=, exercise=") and refused(["--wait"], "a request names at least one field: view=, range=, cursor_day=, trace_day=, ghost_day=, trace_id=, ghost_id=, family=, layers=, capture=, pane=, setting=, place=, map_id=, lift=, mistake=, form=, muscle=, exercise=")
}
# the map's place and session, each a whole number from 0, the window judging
# whether the map holds it
expect match Command.parse(["viz", "show", "place=1", "map_id=20355183143"]) {
	Ok(VizShow(d)) => d.place == 1 and d.map_id == 20355183143 and d.view == -1
	_ => False
}
expect match Command.parse(["viz", "show", "place=next"]) {
	Err(BadDirective(why)) => why == "place next is not a place index"
	_ => False
}
expect match Command.parse(["viz", "show", "map_id=-2"]) {
	Err(BadDirective(why)) => why == "map_id -2 is not an activity id"
	_ => False
}
# more words than the fields and the flag is an arity error
expect match Command.parse(List.concat(["viz", "show"], List.repeat("x", List.len(Command.show_fields) + 2))) {
	Err(Usage(u)) => Str.starts_with(u, "viz show <field=value>")
	_ => False
}
expect match Command.parse(["pc"]) {
	Err(UnknownCmd("pc")) => True
	_ => False
}
expect match Command.parse(["compare"]) {
	Ok(Compare("7d")) => True
	_ => False
}
expect match Command.parse(["activities"]) {
	Ok(Activities(30, "")) => True
	_ => False
}
expect match Command.parse(["top", "np"]) {
	Ok(Top("np", 10, "")) => True
	_ => False
}
expect match Command.parse(["load"]) {
	Ok(Load(90)) => True
	_ => False
}
expect match Command.parse(["power-curve"]) {
	Ok(PowerCurve(90, "", "")) => True
	_ => False
}
expect match Command.parse(["cs"]) {
	Err(UnknownCmd("cs")) => True
	_ => False
}
expect match Command.parse(["progress"]) {
	Ok(Progress("", Asc)) => True
	_ => False
}
expect match Command.parse(["week"]) {
	Ok(WeekView) => True
	_ => False
}
expect match Command.parse(["plan"]) {
	Ok(Plan) => True
	_ => False
}
expect match Command.parse(["complete", "3", "9"]) {
	Ok(Complete("3", "9")) => True
	_ => False
}
expect match Command.parse(["skip", "3", "sick"]) {
	Ok(Skip("3", "sick")) => True
	_ => False
}
expect match Command.parse(["relabel", "45", "threshold", "3x12 @ 230W"]) {
	Ok(Relabel("45", "threshold", "3x12 @ 230W")) => True
	_ => False
}
expect match Command.parse(["relabel", "45", "threshold", "3x12 @ 230W", "day-swapped with Sunday"]) {
	Ok(RelabelWith("45", "threshold", "3x12 @ 230W", "day-swapped with Sunday")) => True
	_ => False
}
expect match Command.parse(["relabel", "45"]) {
	Err(Usage(_)) => True
	_ => False
}
# strength import: one file argument, `-` passed through for the handler to
# read stdin, and either arity miss a usage error rather than the bare
# `strength` report
expect match Command.parse(["strength", "import", "log.json"]) {
	Ok(StrengthImport("log.json")) => True
	_ => False
}
expect match Command.parse(["strength", "import", "-"]) {
	Ok(StrengthImport("-")) => True
	_ => False
}
expect match Command.parse(["strength", "import"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["strength", "import", "a.json", "b.json"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["plan", "add", "2026-01-01", "threshold", "3x12", "build", "3x12:00@230W"]) {
	Ok(PlanAddT("2026-01-01", "threshold", "3x12", "build", "3x12:00@230W")) => True
	_ => False
}
expect match Command.parse(["event", "add", "2026-10-15", "Fall Century"]) {
	Ok(EventAdd("2026-10-15", "Fall Century")) => True
	_ => False
}
expect match Command.parse(["event", "remove", "3"]) {
	Ok(EventRemove("3")) => True
	_ => False
}
expect match Command.parse(["events"]) {
	Ok(Events) => True
	_ => False
}
expect match Command.parse(["project", "2026-10-15"]) {
	Ok(Project("2026-10-15")) => True
	_ => False
}
expect match Command.parse(["project", "2026-10-15", "2026-09-15=3x12:00@230W"]) {
	Ok(ProjectWith("2026-10-15", "2026-09-15=3x12:00@230W")) => True
	_ => False
}
expect match Command.parse(["project"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["event", "add", "2026-10-15"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["config", "get", "ftp"]) {
	Ok(ConfigGet("ftp")) => True
	_ => False
}
expect match Command.parse(["tte", "250"]) {
	Ok(Tte("250", "")) => True
	_ => False
}
expect match Command.parse(["tte", "250", "rowing"]) {
	Ok(Tte("250", "rowing")) => True
	_ => False
}
expect match Command.parse(["tte", "250", "rowing", "x"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["tte", "pace", "4:10/km", "Run"]) {
	Ok(TtePace("4:10/km", "Run")) => True
	_ => False
}
# the pace form's arms sit above the power form's: below them, `tte pace
# 4:10/km` reads as a power named `pace` with a sport named `4:10/km`, and a
# bare `tte pace` as a power named `pace`
expect match Command.parse(["tte", "pace", "4:10/km"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["tte", "pace"]) {
	Err(Usage(_)) => True
	_ => False
}
# an empty sport would fit one curve through every sport's speeds
expect match Command.parse(["tte", "pace", "4:10/km", ""]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["reps"]) {
	Ok(Reps("")) => True
	_ => False
}
expect match Command.parse(["season"]) {
	Ok(Season) => True
	_ => False
}
expect match Command.parse(["--version"]) {
	Ok(Version) => True
	_ => False
}
expect match Command.parse(["--help"]) {
	Err(ShowHelp) => True
	_ => False
}
expect match Command.parse(["-h"]) {
	Err(ShowHelp) => True
	_ => False
}
expect match Command.parse(["help"]) {
	Err(ShowHelp) => True
	_ => False
}

# a help spelling with junk after it is still a help spelling, not an unknown
# command — the falsehood item 2 removed, surviving in a corner
expect {
	match Command.parse(["--help", "extra"]) {
		Err(Usage(u)) => Str.contains(u, "--help")
		_ => False
	}
}

# format flags (#162): stripped from any position, last wins, args preserved
expect {
	r = Command.split_format_args(["summary", "--json"])
	r.mode == ForceJson and r.rest == ["summary"]
}
expect {
	r = Command.split_format_args(["--json", "activities", "5"])
	r.mode == ForceJson and r.rest == ["activities", "5"]
}
expect {
	r = Command.split_format_args(["--human", "--json", "summary"])
	r.mode == ForceJson and r.rest == ["summary"]
}
expect {
	r = Command.split_format_args(["--json", "--human", "summary"])
	r.mode == ForceHuman and r.rest == ["summary"]
}
expect {
	r = Command.split_format_args(["summary"])
	r.mode == Auto and r.rest == ["summary"]
}
# `--` ends flag parsing: a literal "--json" argument survives intact, and the
# terminator itself never reaches the command parser
expect {
	r = Command.split_format_args(["skip", "5", "--", "--json"])
	r.mode == Auto and r.rest == ["skip", "5", "--json"]
}
expect {
	r = Command.split_format_args(["--json", "skip", "5", "--", "--human"])
	r.mode == ForceJson and r.rest == ["skip", "5", "--human"]
}
expect match Command.parse(["pace-curve"]) {
	Ok(PaceCurve(90, "", "")) => True
	_ => False
}
expect match Command.parse(["cs", "90", "Run"]) {
	Err(UnknownCmd("cs")) => True
	_ => False
}
expect match Command.parse(["pace-curve", "60", "Run"]) {
	Ok(PaceCurve(60, "Run", "")) => True
	_ => False
}
# a curve names its setting after the sport
expect match Command.parse(["pace-curve", "60", "Run", "treadmill"]) {
	Ok(PaceCurve(60, "Run", "treadmill")) => True
	_ => False
}
expect match Command.parse(["power-curve", "90", "Ride", "indoor"]) {
	Ok(PowerCurve(90, "Ride", "indoor")) => True
	_ => False
}

# the weather forms: bare, forced, and the place by name with an optional pick
# before or after it
expect match Command.parse(["weather"]) {
	Ok(WeatherShow(False)) => True
	_ => False
}
expect match Command.parse(["weather", "--refresh"]) {
	Ok(WeatherShow(True)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago"]) {
	Ok(WeatherPlace("Chicago", 1)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago Heights", "--pick", "2"]) {
	Ok(WeatherPlace("Chicago Heights", 2)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "--pick", "3", "Chicago"]) {
	Ok(WeatherPlace("Chicago", 3)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago", "--pick", "two"]) {
	Err(BadCount("two")) => True
	_ => False
}
expect match Command.parse(["weather", "place"]) {
	Err(Usage(u)) => Str.contains(u, "weather place <name>")
	_ => False
}
# a stray word after `weather` is a place's name, and the answer names the
# command that sets it
expect match Command.parse(["weather", "Chicago"]) {
	Err(DidYouMean("weather place Chicago")) => True
	_ => False
}
expect match Command.parse(["weather", "New", "York", "--pick", "2"]) {
	Err(DidYouMean("weather place New York --pick 2")) => True
	_ => False
}
# `refresh` without its dashes is the flag; a flag beside a name is dropped,
# since the place form takes only `--pick`
expect match Command.parse(["weather", "refresh"]) {
	Err(DidYouMean("weather --refresh")) => True
	_ => False
}
expect match Command.parse(["weather", "Chicago", "--refresh"]) {
	Err(DidYouMean("weather place Chicago")) => True
	_ => False
}
# every suggestion is itself a command that parses
expect {
	cases = [["weather", "Chicago"], ["weather", "refresh"], ["weather", "Chicago", "--refresh"], ["weather", "--refresh", "Chicago"], ["weather", "New", "York", "--pick", "2"], ["weather", "Springfield", "--pick", "2", "--refresh"], ["weather", "refresh", "--pick", "3"]]
	List.all(
		cases,
		|c| match Command.parse(c) {
			Err(DidYouMean(s)) => Command.parse(Str.split_on(s, " ")).is_ok()
			_ => False
		},
	)
}
expect match Command.parse(["weather", "--all"]) {
	Err(Usage(_)) => True
	_ => False
}
# the words after `place` join into the name, unquoted; a `--pick` with no name,
# or no number, or a second one, is the usage error naming the shape
expect match Command.parse(["weather", "place", "New", "York"]) {
	Ok(WeatherPlace("New York", 1)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "New", "York", "--pick", "2"]) {
	Ok(WeatherPlace("New York", 2)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "--pick"]) {
	Err(Usage(u)) => Str.contains(u, "weather place <name> [--pick N]")
	_ => False
}
expect match Command.parse(["weather", "place", "--pick", "2"]) {
	Err(Usage(u)) => Str.contains(u, "weather place <name> [--pick N]")
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago", "--pick"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago", "--pick", "1", "--pick", "2"]) {
	Err(Usage(_)) => True
	_ => False
}
expect match Command.parse(["weather", "place", "Chicago", "--all"]) {
	Err(Usage(_)) => True
	_ => False
}
expect
	match Command.parse(["tell", "--open-water", "swim", "400m/8:10,200m/3:50"]) {
		Ok(Tell("swim", _, "", flag)) => flag
		_ => False
	}
# the lifts tab's lift: any name, trimmed, judged against the lifts on
# record by `stride viz show` before it writes; a name of spaces names none
expect match Command.parse(["viz", "show", "lift= Goblet Squat "]) {
	Ok(VizShow(d)) => d.lift == "Goblet Squat" and d.view == -1 and d.place == -1
	_ => False
}
expect match Command.parse(["viz", "show", "lift=  "]) {
	Err(BadDirective(why)) => why == "lift= names no lift"
	_ => False
}
# the movement's mistake by its label or id, its form wrong or right, and a
# muscle, each judged by the window against the open lift's movement; a
# form with no mistake, or outside wrong and right, is refused here
expect match Command.parse(["viz", "show", "lift=Goblet Squat", "mistake= Knees cave in ", "form=right"]) {
	Ok(VizShow(d)) => d.lift == "Goblet Squat" and d.mistake == "Knees cave in" and d.form == "right" and d.muscle == ""
	_ => False
}
expect match Command.parse(["viz", "show", "form=right"]) {
	Err(BadDirective(why)) => why == "form right names no mistake: give mistake= too"
	_ => False
}
expect match Command.parse(["viz", "show", "mistake=knees", "form=Right"]) {
	Err(BadDirective(why)) => why == "form Right not wrong or right"
	_ => False
}
expect match Command.parse(["viz", "show", "muscle=quads"]) {
	Ok(VizShow(d)) => d.muscle == "quads" and d.mistake == ""
	_ => False
}
# a request's fields are named as the window publishes them, only those it
# gives: a ghost dismissed by 'none' is given, an id of -1 is not; every
# field the table names is one a request can give
expect match Command.parse(["viz", "show", "view=9", "ghost_day=none", "place=0", "lift=Goblet Squat", "mistake=knees", "form=wrong"]) {
	Ok(VizShow(d)) => Command.given_fields(d) == ["view", "ghost_day", "place", "lift", "mistake", "form"]
	_ => False
}
expect match Command.parse(List.concat(["viz", "show"], List.map(List.keep_if(Command.show_examples, |e| e.field != "exercise"), |e| "${e.field}=${e.example}"))) {
	Ok(VizShow(d)) => Command.given_fields(d) == List.keep_if(Command.show_fields, |f| f != "exercise")
	_ => False
}

# exercises: the words after the command, joined and trimmed; none, or only
# spaces, is a usage error naming the shape
expect match Command.parse(["exercises", "legs", "without=squats,lunges", "with", "dumbbells", "without=bench"]) {
	Ok(Exercises(a)) => a.words == "legs with dumbbells" and a.without == ["squats,lunges", "bench"]
	_ => Bool.False
}
expect match Command.parse(["exercises", "  some exercise for pulls "]) {
	Ok(Exercises(a)) => a.words == "some exercise for pulls" and a.without == []
	_ => Bool.False
}
expect match Command.parse(["exercises"]) {
	Err(Usage(u)) => Str.starts_with(u, "exercises <words>... [without=<words>]...")
	_ => Bool.False
}
expect match Command.parse(["exercises", " ", ""]) {
	Err(Usage(_)) => Bool.True
	_ => Bool.False
}

# exercise= opens an exercise of the library by its id, never a name; an id
# the library lacks, or a lift= beside it, is refused before anything is
# written
expect match Command.parse(["viz", "show", "exercise=dumbbell-goblet-squat", "mistake=knees"]) {
	Ok(VizShow(d)) => d.exercise == "dumbbell-goblet-squat" and d.mistake == "knees" and d.lift == ""
	_ => Bool.False
}
expect match Command.parse(["viz", "show", "exercise=goblet squat"]) {
	Err(BadDirective(why)) => why == "exercise goblet squat is no exercise of the library; `stride exercises` gives each one's id"
	_ => Bool.False
}
# an exercise beside a lift is written as asked: the window, which shows
# one or the other, refuses it by name (LiftPicks.refusal), as it refuses
# every value only it can judge
expect match Command.parse(["viz", "show", "exercise=push-up", "lift=Push Up"]) {
	Ok(VizShow(d)) => d.exercise == "push-up" and d.lift == "Push Up"
	_ => Bool.False
}

# the command verbs the window's gate refuses to show beside a coach (core
# Say.commands) are every verb the parser answers to, and no other
expect List.len(Say.commands) == List.len(Command.command_names) and List.all(Say.commands, |c| List.contains(Command.command_names, c)) and List.all(Command.command_names, |c| List.contains(Say.commands, c))

# Only a form's last arguments repeat, each named with the usage text's
# `...`, and the search's words and its leaving-out both repeat
expect {
	bad = List.keep_if(
		Command.specs,
		|s| {
			reps = List.map(s.args, |a| a.repeats)
			tail_ok =
				match List.find_first_index(reps, |r| r) {
					Ok(k) => List.all(List.drop_first(reps, k), |r| r)
					Err(_) => Bool.True
				}
			!(tail_ok and List.all(s.args, |a| a.repeats == Str.ends_with(a.name, "...")))
		},
	)
	ex = (List.find_first(Command.specs, |s| s.name == "exercises")).map_ok(|s| List.map(s.args, |a| a.repeats)) ?? []
	List.is_empty(bad) and ex == [Bool.True, Bool.True]
}
