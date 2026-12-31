# `stride exercises <words>...`: the library's exercises the athlete's words
# find, each with why it matched, what it works and needs, its usual
# mistakes, and when the athlete last logged it. It says what matches and
# never which to do (ADR 0012): the order is the catalogue's, and choosing
# among the matches is the coach's. Pure.
import core.ExerciseCatalog
import core.ExerciseWords
import Dates
import Metrics
import Render

RenderExercises :: [].{
	# one logged set row's exercise as the athlete wrote it, its session and
	# its day
	Logged : { exercise : Str, activity : I64, day : Str }

	Word : { words : Str, read_as : Str, means : List(Str) }

	Exercise : {
		id : Str,
		name : Str,
		movements : List(Str),
		muscles : List(ExerciseCatalog.Muscle),
		needs_known : Bool,
		needs : List(List(Str)),
		needs_optional : List(Str),
		needs_words : Str,
		one_side : Bool,
		mistakes : List(ExerciseCatalog.Mistake),
		matched_by : List(Str),
		reasons : List(Str),
		logged : Bool,
		last_logged : Str,
		sessions : I64,
		logged_as : List(Str),
		maybe_logged_as : List(Maybe),
	}

	# a logged name that may be the exercise, with its latest day and its
	# sessions
	Maybe : { name : Str, last_logged : Str, sessions : I64 }

	# A logged name the library holds no exercise for, with its latest day
	# and its sessions, and the closest movement of the library a coach
	# checked by hand for it (core ExerciseWords.closest), which is not the
	# same lift: closest_known false, and its id, name and words "", when the
	# hand list holds none for the name.
	Off : { name : Str, last_logged : Str, sessions : I64, closest_known : Bool, closest_id : Str, closest_name : Str, closest_differs : Str }

	off : Unsure -> Off
	off = |u| {
		base = { name: u.name, last_logged: u.last, sessions: (List.len(u.sessions)).to_i64_wrap() }
		match ExerciseWords.closest(u.name) {
			Ok(c) => {
				known : Bool
				known = Bool.True
				{ name: base.name, last_logged: base.last_logged, sessions: base.sessions, closest_known: known, closest_id: c.id, closest_name: c.name, closest_differs: c.differs }
			}
			Err(_) => {
				known : Bool
				known = Bool.False
				{ name: base.name, last_logged: base.last_logged, sessions: base.sessions, closest_known: known, closest_id: "", closest_name: "", closest_differs: "" }
			}
		}
	}

	Payload : { asked : Str, words : List(Word), without : List(Word), without_notes : List(Str), unread : List(Str), cut : Bool, not_in_library : List(Off), found : I64, none_reason_code : Str, library_size : I64, exercises : List(Exercise) }

	# The catalogue exercise a logged name is (core ExerciseWords).
	catalogue_id : Str -> Try(Str, [NotInCatalogue])
	catalogue_id = ExerciseWords.catalogue_id

	# the athlete's log of one catalogue exercise: the names it was logged
	# under, its latest day and its sessions
	Log : { id : Str, names : List(Str), last : Str, sessions : List(I64) }

	logs : List(Logged) -> List(Log)
	logs = |rows| {
		named = List.fold(
			rows,
			[],
			|acc, r|
				match List.find_first(acc, |n| n.exercise == r.exercise) {
					Ok(_) => acc
					Err(_) => List.append(acc, { exercise: r.exercise, id: (catalogue_id(r.exercise)) ?? "" })
				},
		)
		List.fold(
			rows,
			[],
			|acc, r| {
				id = (List.find_first(named, |n| n.exercise == r.exercise)).map_ok(|n| n.id).ok_or("")
				if id == "" {
					acc
				} else {
					match List.find_first_index(acc, |l| l.id == id) {
						Ok(i) =>
							List.update(
								acc,
								i,
								|l| {
									id: l.id,
									names: if (List.contains(l.names, r.exercise)) l.names else List.append(l.names, r.exercise),
									last: if (later(r.day, l.last)) r.day else l.last,
									sessions: if (List.contains(l.sessions, r.activity)) l.sessions else List.append(l.sessions, r.activity),
								},
							).ok_or(acc)
						Err(_) => List.append(acc, { id, names: [r.exercise], last: r.day, sessions: [r.activity] })
					}
				}
			},
		)
	}

	# The logged names the library holds no sure exercise for ("Dumbbell
	# Row" names no one of its rows), each with its latest day and sessions:
	# such a name may be any exercise whose name holds all its words.
	Unsure : { name : Str, words : List(Str), last : Str, sessions : List(I64) }

	unsure : List(Logged) -> List(Unsure)
	unsure = |rows|
		List.fold(
			List.keep_if(rows, |r| catalogue_id(r.exercise).is_err()),
			[],
			|acc, r|
				match List.find_first_index(acc, |u| u.name == r.exercise) {
					Ok(i) =>
						List.update(
							acc,
							i,
							|u| { ..u, last: if (later(r.day, u.last)) r.day else u.last, sessions: if (List.contains(u.sessions, r.activity)) u.sessions else List.append(u.sessions, r.activity) },
						).ok_or(acc)
					Err(_) => List.append(acc, { name: r.exercise, words: ExerciseWords.fold(r.exercise), last: r.day, sessions: [r.activity] })
				},
		)

	# whether a logged name may be the exercise: it has words, and the
	# exercise's name holds every one of them
	may_be : Unsure, List(Str) -> Bool
	may_be = |u, name_words| !(List.is_empty(u.words)) and List.all(u.words, |w| List.contains(name_words, w))

	# whether canonical day `a` is after `b`, a day that does not read as
	# one never after
	later : Str, Str -> Bool
	later = |a, b|
		match (Dates.date_str_to_days(a), Dates.date_str_to_days(b)) {
			(Ok(x), Ok(y)) => x > y
			(Ok(_), Err(_)) => Bool.True
			_ => Bool.False
		}

	# Why an ask is refused, as an error code and its sentence: a word of
	# pain, a word that says what not to do, or a `without` value read as no
	# movement, muscle, thing or name. Nothing is searched then.
	Refusal : { code : Str, message : Str }

	refusal : Str, List(Str) -> Try(List(ExerciseWords.Read), Refusal)
	refusal = |ask, without| {
		given = List.map(List.join(List.map(without, |w| Str.split_on(w, ","))), Str.trim)
		values = List.keep_if(given, |v| v != "")
		reads = List.map(values, |v| { v, r: ExerciseWords.without_reading(ExerciseWords.names_all, v) })
		match ExerciseWords.refused(ExerciseWords.read(ExerciseWords.names_all, ask)) {
			PainIn(w) => Err({ code: "pain_in_words", message: pain_message(w) })
			NegationIn(w) => Err({ code: "negation_in_words", message: negation_message(w) })
			Searchable if List.contains(given, "") => Err({ code: "bad_without", message: "without= names nothing: give a movement, muscle, equipment or exercise name, e.g. without=barbell; nothing was searched" })
			Searchable =>
				match List.find_first(reads, |x| x.r.is_err()) {
					Ok(x) => Err({ code: "bad_without", message: without_message(x.v) })
					Err(_) => Ok(List.keep_oks(reads, |x| x.r))
				}
		}
	}

	# the parts of the body an athlete may name that are no muscle of the
	# library; a without= naming one leaves out only what is named with it
	joints : List(Str)
	joints = ["knee", "elbow", "wrist", "ankle", "foot", "feet", "heel", "toe", "finger", "hand", "spine"]

	# What a without= value naming a joint does and does not leave out: a
	# joint the library reads as no muscle leaves out only exercises named
	# with it, and one it reads as muscles (a shoulder, a hip, the neck, the
	# lower back) only those
	# that work them, neither every exercise that loads the joint.
	joint_note : ExerciseWords.Read -> List(Str)
	joint_note = |r| {
		ws = ExerciseWords.fold(r.words)
		match r.reading {
			Name(_) if List.any(ws, |w| List.contains(joints, w)) => ["${r.words} is not a muscle in the library: without=${r.words} leaves out only exercises whose name holds \"${r.words}\", not every exercise that loads it"]
			Muscles(ms) if List.any(ws, |w| List.contains(["shoulder", "hip", "neck", "back"], w)) => ["without=${r.words} leaves out the exercises the library lists as working the ${Str.join_with(ms, ", ")}, not every exercise that loads the ${r.words}"]
			_ => []
		}
	}

	pain_message : Str -> Str
	pain_message = |_| "stride can't tell which exercises are right for something that hurts; tell the coach, or leave a part out with without=<word>, for example without=barbell"

	negation_message : Str -> Str
	negation_message = |_| "stride exercises searches by movement, body part, equipment or exercise name only - to leave something out, add without=<word>, for example without=barbell"

	without_message : Str -> Str
	without_message = |v| "without=${v}: stride reads no movement, muscle, equipment or exercise name in it; give one, e.g. without=squats or without=barbell; nothing was searched"

	# The payload of an ask the refusal let through, its `without` values
	# read.
	payload : Str, List(ExerciseWords.Read), List(Logged) -> Payload
	payload = |ask, out, rows| {
		found = ExerciseWords.search(ask, out)
		ls = logs(rows)
		us = unsure(rows)
		word = |r| { words: r.words, read_as: ExerciseWords.read_kind(r.reading), means: ExerciseWords.read_means(r.reading) }
		words = List.map(found.reads, word)
		unread = List.join(List.map(found.reads, |r| if (r.reading == Unread) [r.words] else []))
		read_any = !(List.is_empty(out)) or List.any(found.reads, |r| r.reading != Unread and r.reading != Filler)
		cut = List.len(List.keep_if(Str.split_on(Str.trim(ask), " "), |w| w != "")) > ExerciseWords.read_at_most
		exercises = List.map(
			found.matches,
			|m| {
				e = m.entry
				log = List.find_first(ls, |l| l.id == e.id)
				logged : Bool
				logged = log.is_ok()
				l = log ?? { id: e.id, names: [], last: "", sessions: [] }
				{
					id: e.id,
					name: e.name,
					movements: m.movements,
					muscles: e.muscles,
					needs_known: m.needs.known,
					needs: m.needs.all_of,
					needs_optional: m.needs.optional,
					needs_words: ExerciseWords.needs_words(m.needs),
					one_side: m.one_side,
					mistakes: e.mistakes,
					matched_by: m.matched_by,
					reasons: m.reasons,
					logged,
					last_logged: l.last,
					sessions: (List.len(l.sessions)).to_i64_wrap(),
					logged_as: List.keep_if(l.names, |n| n != e.name),
					maybe_logged_as: List.map(List.keep_if(us, |u| may_be(u, ExerciseWords.fold(e.name))), |u| { name: u.name, last_logged: u.last, sessions: (List.len(u.sessions)).to_i64_wrap() }),
				}
			},
		)
		{
			asked: Str.trim(ask),
			words,
			without: List.map(out, word),
			without_notes: List.join(List.map(out, joint_note)),
			unread,
			cut,
			not_in_library: List.map(List.keep_if(us, |u| !(List.any(ExerciseWords.library, |x| may_be(u, x.ws)))), off),
			found: (List.len(exercises)).to_i64_wrap(),
			none_reason_code: if (!(List.is_empty(exercises))) "" else if (read_any) "no_match" else "nothing_read",
			library_size: (List.len(ExerciseCatalog.entries)).to_i64_wrap(),
			exercises,
		}
	}

	# the most matches the screen lists; the JSON lists every one
	shown_at_most : U64
	shown_at_most = 40

	# The screen: a line naming what the words were read as and the words
	# not read, a table of the matches, and the count past the table's end.
	# No match says so with what was understood.
	screen : Payload -> Str
	screen = |p| {
		read = List.keep_if(p.words, |w| !(List.contains(["unread", "filler"], w.read_as)))
		read_line = if (List.is_empty(read)) "no word was read as a movement, a muscle, equipment or an exercise's name" else "read as: ${Str.join_with(List.map(read, |w| "${w.words} (${read_words(w)})"), "; ")}"
		unread_line = if (List.is_empty(p.unread)) "" else "\nnot read: ${Str.join_with(p.unread, ", ")}"
		out_line = Str.join_with(List.concat(List.map(p.without, |w| "\nleft out: ${w.words} (${out_words(w)})"), List.map(p.without_notes, |n| "\n${n}")), "")
		cut_line = if (p.cut) "\nonly the first ${ExerciseWords.read_at_most.to_str()} words are read" else ""
		off_line = Str.join_with(List.map(p.not_in_library, |m| "\nyou log \"${m.name}\" (last ${m.last_logged}, ${Render.count_noun(m.sessions, "session", "sessions")}), which the library holds no exercise for${closest_words(m)}"), "")
		head = "${read_line}${out_line}${unread_line}${cut_line}"
		if p.found == 0 {
			if (p.none_reason_code == "nothing_read") "${head}\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of ${p.library_size.to_str()}${off_line}" else "${head}\nno exercise in the library of ${p.library_size.to_str()} matches all of these together${off_line}"
		} else {
			rows = List.map(
				List.take_first(p.exercises, shown_at_most),
				|e| [e.name, Str.join_with(e.movements, ", "), e.needs_words, last_cell(e)],
			)
			more = (List.len(p.exercises)).to_i64_wrap() - (List.len(rows)).to_i64_wrap()
			tail = if (more > 0) "\n${more.to_str()} more in the JSON (--json)" else ""
			maybes = maybe_lines(List.take_first(p.exercises, shown_at_most))
			"${head}\n${Render.count_noun(p.found, "exercise matches", "exercises match")}, in the library's order\n${Render.render_table(["exercise", "movement", "needs", "last logged"], rows)}${maybes}${off_line}${tail}"
		}
	}

	# a name the library lacks, after its line: the closest movement and that
	# it is not the same, where the hand list holds one
	closest_words : Off -> Str
	closest_words = |m| if (m.closest_known) "; the closest in the library, not the same lift, is \"${m.closest_name}\": ${m.closest_differs}" else ""

	# a match's last logged day, "not logged", or the logged name it may be
	last_cell : Exercise -> Str
	last_cell = |e|
		if e.logged {
			"${e.last_logged} (${Render.count_noun(e.sessions, "session", "sessions")})"
		} else {
			match e.maybe_logged_as {
				[] => "not logged"
				ms => "maybe, as ${Str.join_with(List.map(ms, |m| "\"${m.name}\""), ", ")}"
			}
		}

	# one line under the table for each logged name the matches may be: the
	# name, its latest day and sessions, and the shown matches it may be
	maybe_lines : List(Exercise) -> Str
	maybe_lines = |es| {
		names = List.fold(es, [], |acc, e| List.fold(e.maybe_logged_as, acc, |a, m| if (List.any(a, |x| x.name == m.name)) a else List.append(a, m)))
		Str.join_with(
			List.map(
				names,
				|m| {
					of = List.map(List.keep_if(es, |e| !e.logged and List.any(e.maybe_logged_as, |x| x.name == m.name)), |e| e.name)
					"\nyou log \"${m.name}\" (last ${m.last_logged}, ${Render.count_noun(m.sessions, "session", "sessions")}), which may be any of: ${Str.join_with(of, ", ")}"
				},
			),
			"",
		)
	}

	# what a left-out value leaves out, in words
	out_words : Word -> Str
	out_words = |w| if (w.read_as == "name") "every exercise named with it" else "${read_words(w)}, and every exercise named with it"

	read_words : Word -> Str
	read_words = |w|
		if (w.read_as == "movement") "movement ${Str.join_with(w.means, "")}"
		else if (w.read_as == "muscle") Str.join_with(w.means, ", ")
		else if (w.read_as == "equipment") "done with ${Str.join_with(List.map(w.means, ExerciseWords.item_words), "")}"
		else if (w.read_as == "no_equipment") "needs no equipment"
		else if (w.read_as == "one_side") "one side at a time"
		else "in the name"
}

# a logged name reaches its exercise through the table, or as the
# exercise's own name in any spelling; a name the library lacks reaches none
expect RenderExercises.catalogue_id("Goblet Squat") == Ok("dumbbell-goblet-squat")
expect RenderExercises.catalogue_id("arnold presses") == Ok("arnold-press")
expect RenderExercises.catalogue_id("Dumbbell Row") == Err(NotInCatalogue)

# one exercise logged under two names is one log: its latest day, its
# sessions counted once, and the names it was logged under
expect {
	rows = [
		{ exercise: "Goblet Squat", activity: 1, day: "2026-12-01" },
		{ exercise: "Goblet Squat", activity: 2, day: "2026-12-20" },
		{ exercise: "Dumbbell Goblet Squats", activity: 2, day: "2026-12-20" },
		{ exercise: "Bird Dog Row", activity: 3, day: "2026-12-29" },
	]
	RenderExercises.logs(rows) == [{ id: "dumbbell-goblet-squat", names: ["Goblet Squat", "Dumbbell Goblet Squats"], last: "2026-12-20", sessions: [1, 2] }]
}

expect {
	p = RenderExercises.payload("goblet squat", [], [{ exercise: "Goblet Squat", activity: 7, day: "2026-12-25" }])
	match List.find_first(p.exercises, |e| e.id == "dumbbell-goblet-squat") {
		Ok(e) => e.logged and e.last_logged == "2026-12-25" and e.sessions == 1 and e.logged_as == ["Goblet Squat"]
		Err(_) => Bool.False
	}
}

# a never-logged match says so with no day and no session
expect {
	p = RenderExercises.payload("pull with dumbbells", [], [])
	p.found > 0 and p.none_reason_code == "" and List.all(p.exercises, |e| !e.logged and e.last_logged == "" and e.sessions == 0 and List.is_empty(e.logged_as))
}

# no match says what was understood: words read that match nothing
# together, or no word read at all, each named
expect {
	a = RenderExercises.payload("carry with a band", [], [])
	b = RenderExercises.payload("something easy", [], [])
	a.found == 0 and a.none_reason_code == "no_match" and b.none_reason_code == "nothing_read" and b.unread == ["easy"]
		and RenderExercises.screen(b) == "no word was read as a movement, a muscle, equipment or an exercise's name\nnot read: easy\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of 680"
		and RenderExercises.screen(a) == "read as: carry (movement carry); band (done with a resistance band)\nno exercise in the library of 680 matches all of these together"
}

expect Str.starts_with(RenderExercises.screen(RenderExercises.payload("easy pulls at home", [], [])), "read as: pulls (movement pull)\nnot read: easy, home\n76 exercises match, in the library's order\n")

# every reason and every line the screen writes states what matches, never
# what to do (ADR 0012). The exercises' names are the catalogue's, so the
# screen is swept with each name written as "x"; the sweep's list holds "push", a
# movement here, so the asks swept find no push, and the push reason is
# pinned by equality in ExerciseWords.
expect {
	asks = ["pull", "lunge with dumbbells", "hinge", "lats", "split squat", "one side core", "something easy", "carry with a band"]
	texts = List.join(List.map(asks, |a| texts_of(RenderExercises.payload(a, [], []))))
	List.all(texts, |t| !(Metrics.has_coaching_language(t)))
}

texts_of : RenderExercises.Payload -> List(Str)
texts_of = |p| List.prepend(List.join(List.map(p.exercises, |e| e.reasons)), RenderExercises.screen({ ..p, exercises: List.map(p.exercises, |e| { ..e, name: "x" }) }))

# a logged name the library holds no sure exercise for is named on every
# match whose name holds all its words, and under the table, never as
# logged and never dropped
expect {
	p = RenderExercises.payload("pull with dumbbells", [], [{ exercise: "Dumbbell Row", activity: 4, day: "2026-12-28" }, { exercise: "Dumbbell Row", activity: 5, day: "2026-12-21" }])
	bilateral = List.find_first(p.exercises, |e| e.id == "dumbbell-row-bilateral")
	seal = List.find_first(p.exercises, |e| e.id == "seal-row")
	match (bilateral, seal) {
		(Ok(b), Ok(k)) =>
			!b.logged and b.maybe_logged_as == [{ name: "Dumbbell Row", last_logged: "2026-12-28", sessions: 2 }] and List.is_empty(k.maybe_logged_as)
				and Str.contains(RenderExercises.screen(p), "\nyou log \"Dumbbell Row\" (last 2026-12-28, 2 sessions), which may be any of: Dumbbell Row Bilateral, ")
		_ => Bool.False
	}
}

# a logged name no exercise's name holds is named once; an ask past the
# words read says so
expect {
	p = RenderExercises.payload("something easy", [], [{ exercise: "Supinated Row", activity: 3, day: "2026-12-29" }, { exercise: "Dumbbell Row", activity: 4, day: "2026-12-28" }])
	long = RenderExercises.payload(Str.join_with(List.repeat("pull", 45), " "), [], [])
	p.not_in_library == [{ name: "Supinated Row", last_logged: "2026-12-29", sessions: 1, closest_known: Bool.True, closest_id: "underhand-barbell-row", closest_name: "Underhand Barbell Row", closest_differs: "shown with a barbell" }]
		and RenderExercises.screen(p) == "no word was read as a movement, a muscle, equipment or an exercise's name\nnot read: easy\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of 680\nyou log \"Supinated Row\" (last 2026-12-29, 1 session), which the library holds no exercise for; the closest in the library, not the same lift, is \"Underhand Barbell Row\": shown with a barbell"
		and long.cut and !p.cut and Str.contains(RenderExercises.screen(long), "\nonly the first 40 words are read\n")
}

# An ask holding a word of pain or a word that says what not to do is
# refused unsearched, pain first, whatever else it says; a phrase that
# only looks negative (a vocabulary phrase, a name holding "no") is not.
expect {
	code = |a| match RenderExercises.refusal(a, []) {
		Err(r) => r.code
		Ok(_) => ""
	}
	pained = ["my knee hurts", "my lower back hurts", "upper back pain", "my lower back is sore, something for legs", "my back is killing me", "my shoulder has been bothering me for weeks", "my lower back has been really hurting", "my knee and lower back hurt", "sore knee and lower back, legs", "sore from pull-ups", "bad shoulder, pulls", "knee pain, legs", "my wrist is sore so no push ups", "chest, my elbow hurts a bit", "no pain, chest day", "pain in my lower back", "hip flexor hurts", "tweaked my back", "injured hamstring"]
	negated = ["legs but no squats", "no legs", "not too hard", "nothing with a barbell", "no idea, something for pulls", "not without dumbbells", "no no squats", "No, no squats please", "no, I want legs", "without weights but not bodyweight squats", "legs, no barbell or dumbbells", "no squats or lunges, legs", "pull but not with a barbell", "chest but nothing overhead", "without pull ups", "no jumping", "core, avoid the lower back", "everything except deadlifts"]
	plain = ["no equipment", "bodyweight", "without equipment", "equipment free", "some exercise for pulls", "pull with dumbbells", "push day", "core at home", "abs", "PULL-UPS", "bench press", "Bulgarian split squat", "knee raise", "Hanging Knee Raises", "upper body", "lower back", "one side core", "legs", "Power Clean - no overhead press", "Snap Down Landing", "Dead Bug", "Dead Hang", "Good Mornings", "anything for legs", "stiff leg deadlift"]
	List.all(pained, |a| code(a) == "pain_in_words") and List.all(negated, |a| code(a) == "negation_in_words") and List.all(plain, |a| code(a) == "")
}

# the refusals' sentences, pinned whole
expect RenderExercises.pain_message("hurts") == "stride can't tell which exercises are right for something that hurts; tell the coach, or leave a part out with without=<word>, for example without=barbell"
expect RenderExercises.negation_message("no") == "stride exercises searches by movement, body part, equipment or exercise name only - to leave something out, add without=<word>, for example without=barbell"
expect RenderExercises.without_message("easy") == "without=easy: stride reads no movement, muscle, equipment or exercise name in it; give one, e.g. without=squats or without=barbell; nothing was searched"

# without= leaves out what it reads as, a movement, a muscle, a thing or a
# name, and every exercise named with it; a value read as none of these,
# or as more than one, is refused
expect {
	found = |ask, out|
		match RenderExercises.refusal(ask, out) {
			Ok(rs) => (RenderExercises.payload(ask, rs, [])).exercises
			Err(_) => []
		}
	holds = |e, w| List.any(ExerciseWords.fold(e.name), |x| x == w or x == "${w}ing" or x == "${Str.drop_suffix(w, "e")}ing")
	legs = found("legs", ["squats"])
	pulls = found("pull", ["barbell"])
	backs = found("back", ["lats"])
	all = found("", ["jumps"])
	!(List.is_empty(legs)) and List.all(legs, |e| !(List.contains(e.movements, "squat")) and !(holds(e, "squat")))
		and !(List.any(legs, |e| e.id == "pistol-squat" or e.id == "bulgarian-split-squat"))
		and !(List.is_empty(pulls)) and List.all(pulls, |e| e.needs_known and !(List.contains(e.needs, ["barbell"])) and !(holds(e, "barbell")))
		and !(List.is_empty(backs)) and List.all(backs, |e| !(List.any(e.muscles, |m| m.name == "Lats" and m.share >= 0.6)))
		and !(List.is_empty(all)) and List.all(all, |e| !(holds(e, "jump")))
		and List.len(found("legs", ["squats, lunges"])) < List.len(legs)
		and (RenderExercises.refusal("legs", ["easy"])).map_err(|r| r.code) == Err("bad_without")
		and (RenderExercises.refusal("legs", ["no squats"])).map_err(|r| r.code) == Err("bad_without")
		and Str.contains(RenderExercises.screen(RenderExercises.payload("legs", (RenderExercises.refusal("legs", ["squats"])) ?? [], [])), "\nleft out: squats (movement squat, and every exercise named with it)\n")
}

# a without= naming a joint says what it leaves out and what it does not
expect {
	notes = |out| match RenderExercises.refusal("legs", [out]) {
		Ok(rs) => (RenderExercises.payload("legs", rs, [])).without_notes
		Err(_) => ["refused"]
	}
	notes("knee") == ["knee is not a muscle in the library: without=knee leaves out only exercises whose name holds \"knee\", not every exercise that loads it"]
		and notes("shoulders") == ["without=shoulders leaves out the exercises the library lists as working the Front Delts, Side Delts, Rear Delts, not every exercise that loads the shoulders"]
		and notes("lower back") == ["without=lower back leaves out the exercises the library lists as working the Lower Back, not every exercise that loads the lower back"]
		and notes("squats") == []
		and Str.contains(RenderExercises.screen(RenderExercises.payload("legs", (RenderExercises.refusal("legs", ["knee"])) ?? [], [])), "\nleft out: knee (every exercise named with it)\nknee is not a muscle in the library: without=knee leaves out only exercises whose name holds \"knee\", not every exercise that loads it\n")
}

# an empty without= is refused, never dropped
expect List.all([[""], [" "], ["squats,"], ["squats", ""]], |out| (RenderExercises.refusal("legs", out)).map_err(|r| r.code) == Err("bad_without"))

# a name the library lacks with no closest movement on the hand list says
# so by its flag, its closest fields empty, and its line names none
expect {
	p = RenderExercises.payload("something easy", [], [{ exercise: "Bird Dog Row", activity: 3, day: "2026-12-29" }])
	p.not_in_library == [{ name: "Bird Dog Row", last_logged: "2026-12-29", sessions: 1, closest_known: Bool.False, closest_id: "", closest_name: "", closest_differs: "" }]
		and Str.ends_with(RenderExercises.screen(p), "\nyou log \"Bird Dog Row\" (last 2026-12-29, 1 session), which the library holds no exercise for")
}
