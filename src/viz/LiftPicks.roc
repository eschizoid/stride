import core.ExerciseCatalog
import core.ExerciseWords
import core.Say
import Db
import LiftPage
import MapList
import StateLifts
import Ui

LiftPicks :: [].{
	# The lifts page's suggested mode, the coach's picks for the athlete's
	# last ask (`stride viz picks`, core Bus): the words its list and its
	# numbers card add to the page, the find field's search of the whole
	# library, the steps the keys take, and how a new set of picks or the
	# coach's word steers the page. The words are the coach's own and name no
	# weight, set or rep: under a pick, any number reads as a load prescribed
	# (ADR 0012). LiftList, LiftFacts and Strength draw from it, and
	# UpdateLifts steps the state it reads.

	# ── the list's words ───────────────────────────────────────────────────
	# The heading over the picks: the day the coach picked them and the ask
	# in the athlete's words; beside the coach panel, where the list is a
	# narrow column, the day alone.
	heading : Ui.Model, Bool -> Str
	heading = |model, short|
		match LiftPage.pick_set(model) {
			Set(s) => {
				day = "the coach's picks, ${LiftPage.dated(model.lifts.strength.today, s.day)}"
				if (short or Str.trim(s.asked) == "") day else "${day} - you asked: \"${s.asked}\""
			}
			NoSet => ""
		}

	# what the coach left out and why, in the coach's words, "" when nothing
	left_line : Ui.Model -> Str
	left_line = |model|
		match LiftPage.pick_set(model) {
			Set(s) if Str.trim(s.left_out) != "" => "left out: ${s.left_out}"
			_ => ""
		}

	# The line the mode holds before any ask. With a coach, the ask in the
	# athlete's own words; without one, what works without it: the find
	# field over the library, and the terminal's search. Suggesting is the
	# coach's act, so the window names no command for it. The terminal's
	# command is said as every window line says one (core Say).
	empty_text : Bool -> Str
	empty_text = |coach| Say.coach_or(coach, coach_text, no_coach_text)

	coach_text : Str
	coach_text = "no picks yet - ask the coach in your own words, for example \"something for pulls\""

	no_coach_text : Str
	no_coach_text = "no picks yet - press / to look through every exercise in the library by name, or `stride exercises pull`"

	# ── the numbers card's words ───────────────────────────────────────────
	# under the name: the coach's reason for a pick, or for an exercise the
	# find field opened, that the coach did not pick it
	reason_text : Str -> Str
	reason_text = |reason| "coach: ${reason}"

	library_text : Str
	library_text = "from the library, not a pick"

	# What an exercise needs, in one of three forms, never an empty line:
	# its equipment (core ExerciseWords), "no equipment" when it needs
	# nothing, and "not known from its name" when the library's name does not
	# say; an exercise the window's catalogue lacks is not known either.
	needs_text : Str -> Str
	needs_text = |id|
		match LiftPage.exercise_of(id) {
			Ok(e) => needs_of(ExerciseWords.needs(e))
			Err(_) => "needs: not known from its name"
		}

	needs_of : ExerciseWords.Needs -> Str
	needs_of = |nd|
		if !nd.known {
			"needs: not known from its name"
		} else if List.is_empty(nd.all_of) and List.is_empty(nd.optional) {
			"needs: no equipment"
		} else if List.is_empty(nd.all_of) {
			"needs: no equipment; ${Str.drop_prefix(ExerciseWords.needs_words(nd), "nothing; ")}"
		} else {
			"needs: ${ExerciseWords.needs_words(nd)}"
		}

	not_logged_text : Str
	not_logged_text = "not logged yet"

	# How an exercise never logged is logged, in the shape the pasted-sets
	# adapter reads, by the library's exact name, so the next sync reads it
	# as this exercise. No example weight: the shape alone.
	log_text : Str -> Str
	log_text = |id| {
		name = (LiftPage.exercise_of(id)).map_ok(|e| e.name) ?? id
		"to log it, write it in the session's description on Strava: \"${name}\" on one line, the sets under it as sets x reps • weight, then press U to sync"
	}

	# the parts of the logging line kept whole on one line
	log_units : Str -> List(Str)
	log_units = |id| ["press U", "sets x reps • weight,", "\"${(LiftPage.exercise_of(id)).map_ok(|e| e.name) ?? id}\""]

	# ── the library's search ───────────────────────────────────────────────
	# Every exercise of the library whose name holds the letters typed, best
	# match first (MapList.matches): a name that starts with them, then one
	# with a word that does, then one that holds them.
	found : Str -> List(ExerciseCatalog.Entry)
	found = |query| List.keep_oks(MapList.matches(query, List.map(ExerciseCatalog.entries, |e| { name: e.name, also: [], sports: [] })), |m| List.get(ExerciseCatalog.entries, m.place))

	library_size : U64
	library_size = List.len(ExerciseCatalog.entries)

	# The exercises a key steps through: the find field's matches while it is
	# open, else the picks in the coach's order.
	steps : Ui.Model -> List(Str)
	steps = |model|
		if model.lifts.find.on {
			List.map(found(model.lifts.find.query), |e| e.id)
		} else {
			List.map(LiftPage.picks(model), |p| p.id)
		}

	# ── steering ───────────────────────────────────────────────────────────
	# A set of picks as the bus poll read it. The first read is where the
	# window starts from, so a window opened after an ask shows the
	# athlete's own lifts; a set unlike the last one read is a new ask
	# answered, which opens the coach's picks on the first, the find field
	# closed, and asks the frame to show the lifts tab. A set gone, as from a
	# database put back, is taken and steers nothing. While `held`, as while
	# a field takes the athlete's typing (UpdateLifts.steer_held), a new set
	# is not taken, so the next poll after the hold brings it.
	landed : StateLifts.State, Db.PickSet, Bool -> { st : StateLifts.State, steer : Bool }
	landed = |st, set, held|
		match st.picks {
			Unread => { st: { ..st, picks: Read(set) }, steer: Bool.False }
			Read(old) if old == set => { st, steer: Bool.False }
			Read(_) if held => { st, steer: Bool.False }
			Read(_) if set == NoSet => { st: { ..st, picks: Read(set) }, steer: Bool.False }
			Read(_) => { st: { ..st, picks: Read(set), mode: Suggested, exercise: "", find: closed }, steer: Bool.True }
		}

	closed : { on : Bool, query : Str, before : Str }
	closed = { on: Bool.False, query: "", before: "" }

	# The coach's word for an exercise of the library, by its id: the coach's
	# picks on screen with it open, a pick or not, the find field closed.
	directed : StateLifts.State, Str -> StateLifts.State
	directed = |st, id| { ..st, mode: Suggested, exercise: id, find: closed }

	# The refusal a directive's exercise earns: "" for none or one of the
	# library; an id the window's catalogue lacks, by name, and an exercise
	# beside a lift, since the page shows one of them.
	refusal : Str, Str -> Str
	refusal = |exercise, lift|
		if exercise == "" {
			""
		} else if lift != "" {
			"exercise ${exercise}: a lift is named beside it, and the page shows one or the other"
		} else {
			match LiftPage.exercise_of(exercise) {
				Ok(_) => ""
				Err(_) => "exercise ${exercise} is no exercise of this window's library"
			}
		}

	# whether a directive's exercise is one the page takes
	takes : Str, Str -> Bool
	takes = |exercise, lift| exercise != "" and refusal(exercise, lift) == ""
}

# What an exercise needs reads in three forms, never empty: its equipment,
# no equipment, and not known from its name; an optional weight follows
# no equipment as the engine words it
expect LiftPicks.needs_text("front-squat") == "needs: a barbell"
	and LiftPicks.needs_text("push-up") == "needs: no equipment"
	and LiftPicks.needs_text("hamstring-curl") == "needs: not known from its name"
	and LiftPicks.needs_text("single-legged-romanian-deadlifts") == "needs: no equipment; dumbbells optional"
	and LiftPicks.needs_text("no-such-exercise") == "needs: not known from its name"

# the logging line names the library's exact name and no weight, sets or
# reps of its own
expect {
	t = LiftPicks.log_text("barbell-squat")
	Str.contains(t, "\"Barbell Squat\" on one line") and Str.contains(t, "sets x reps • weight") and !(Str.contains(t, "kg")) and !(Str.contains(t, "lb"))
}

# the library's search finds by name over every exercise, best first, and a
# key steps through the picks in the coach's order while the field is shut
expect {
	got = List.map(List.take_first(LiftPicks.found("goblet"), 3), |e| e.name)
	LiftPicks.library_size == List.len(ExerciseCatalog.entries) and LiftPicks.library_size > 600
		and List.all(got, |n| Str.contains(Str.with_ascii_lowercased(n), "goblet")) and !(List.is_empty(got))
		and List.is_empty(LiftPicks.found("zzzqqq"))
}

# The first set the bus gives is where the window starts, on the
# athlete's own lifts; the same set again changes nothing; a new set opens
# the picks on the first, the find field closed, and steers the frame to
# the tab, but not while held, when the field the athlete types in stays
# open and the set waits; a vanished set steers nothing; the coach's word
# opens its exercise in the picks
expect {
	sv = Db.empty_strength_view
	a = Set({ asked: "some exercise for pulls", day: "2026-12-30", left_out: "", picks: [{ id: "seal-row", reason: "you have a bench" }, { id: "inverted-row", reason: "you said pull-ups are out of reach yet" }] })
	b = Set({ asked: "something for my legs", day: "2026-12-30", left_out: "", picks: [{ id: "barbell-squat", reason: "you said the gym has a rack" }] })
	st0 = StateLifts.initial(sv)
	first = LiftPicks.landed(st0, a, Bool.False)
	again = LiftPicks.landed(first.st, a, Bool.False)
	fresh = LiftPicks.landed({ ..first.st, exercise: "inverted-row", find: { on: Bool.True, query: "row", before: "" } }, b, Bool.False)
	told = LiftPicks.directed(first.st, "inverted-row")
	gone = LiftPicks.landed(first.st, NoSet, Bool.False)
	held = LiftPicks.landed({ ..first.st, find: { on: Bool.True, query: "row", before: "" } }, b, Bool.True)
	!(first.steer) and first.st.mode == Yours and first.st.picks == Read(a)
		and !(again.steer) and again.st.picks == first.st.picks and again.st.mode == first.st.mode
		and fresh.steer and fresh.st.mode == Suggested and fresh.st.exercise == "" and !(fresh.st.find.on) and fresh.st.picks == Read(b)
		and told.mode == Suggested and told.exercise == "inverted-row"
		and !(gone.steer) and gone.st.picks == Read(NoSet) and gone.st.mode == Yours
		and !(held.steer) and held.st.picks == Read(a) and held.st.find.on
}

# a directive's exercise is refused by name when the window's catalogue
# lacks it, and beside a lift; one of the library passes
expect LiftPicks.refusal("barbell-squat", "") == "" and LiftPicks.refusal("", "Goblet Squat") == ""
	and LiftPicks.refusal("jefferson-curl-x", "") == "exercise jefferson-curl-x is no exercise of this window's library"
	and LiftPicks.refusal("barbell-squat", "Goblet Squat") == "exercise barbell-squat: a lift is named beside it, and the page shows one or the other"
	and LiftPicks.takes("barbell-squat", "") and !(LiftPicks.takes("", ""))

# before any ask the mode's line is the coach's with a coach, and without
# one the find field's and the terminal's, the command said as every
# window line says one
expect LiftPicks.empty_text(Bool.True) == "no picks yet - ask the coach in your own words, for example \"something for pulls\""
	and LiftPicks.empty_text(Bool.False) == "no picks yet - press / to look through every exercise in the library by name, or in a terminal: stride exercises pull"
