# `stride exercises <words>`: the library's exercises the athlete's words
# find, each with why it matched, what it works and needs, its usual
# mistakes, and when the athlete last logged it. It says what matches and
# never which to do (ADR 0012): the order is the catalogue's, and choosing
# among the matches is the coach's. Pure.
import core.DemoNames
import core.ExerciseCatalog
import core.ExerciseWords
import Dates
import Metrics
import Render

RenderExercises :: [].{
	# one logged set row's exercise as the athlete wrote it, its session and
	# its day
	Logged : { exercise : Str, activity : I64, day : Str }

	Word : { words : Str, read_as : Str, means : List(Str), left_out : Bool }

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

	Payload : { asked : Str, words : List(Word), unread : List(Str), hurts : List(Str), cut : Bool, not_in_library : List(Maybe), found : I64, none_reason_code : Str, library_size : I64, exercises : List(Exercise) }

	# The catalogue exercise a logged name is: through stride's table of
	# names (DemoNames), else the exercise whose own name it is, spelling
	# folded; neither is a name the library does not hold.
	catalogue_id : Str -> Try(Str, [NotInCatalogue])
	catalogue_id = |lift|
		match DemoNames.exercise_for(lift) {
			Ok(id) => Ok(id)
			Err(_) => {
				k = DemoNames.key(lift)
				match List.find_first(ExerciseCatalog.entries, |e| DemoNames.key(e.name) == k) {
					Ok(e) => Ok(e.id)
					Err(_) => Err(NotInCatalogue)
				}
			}
		}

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

	payload : Str, List(Logged) -> Payload
	payload = |ask, rows| {
		found = ExerciseWords.search(ask)
		ls = logs(rows)
		us = unsure(rows)
		words = List.map(found.reads, |r| { words: r.words, read_as: ExerciseWords.read_kind(r.reading), means: ExerciseWords.read_means(r.reading), left_out: r.left_out })
		unread = List.join(List.map(found.reads, |r| if (r.reading == Unread) [r.words] else []))
		hurts = List.join(List.map(found.reads, hurt_words))
		read_any = List.any(found.reads, |r| r.reading != Unread and r.reading != Filler and r.reading != Pain and List.is_empty(hurt_words(r)))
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
			unread,
			hurts,
			cut,
			not_in_library: List.map(List.keep_if(us, |u| !(List.any(ExerciseWords.library, |x| may_be(u, x.ws)))), |u| { name: u.name, last_logged: u.last, sessions: (List.len(u.sessions)).to_i64_wrap() }),
			found: (List.len(exercises)).to_i64_wrap(),
			none_reason_code: if (!(List.is_empty(exercises))) "" else if (read_any) "no_match" else "nothing_read",
			library_size: (List.len(ExerciseCatalog.entries)).to_i64_wrap(),
			exercises,
		}
	}

	hurt_words : ExerciseWords.Read -> List(Str)
	hurt_words = |r|
		match r.reading {
			Hurts(_) => [r.words]
			_ => []
		}

	# the most matches the screen lists; the JSON lists every one
	shown_at_most : U64
	shown_at_most = 40

	# The screen: a line naming what the words were read as and the words
	# not read, a table of the matches, and the count past the table's end.
	# No match says so with what was understood.
	screen : Payload -> Str
	screen = |p| {
		read = List.keep_if(p.words, |w| !(List.contains(["unread", "filler", "pain", "hurts"], w.read_as)))
		read_line = if (List.is_empty(read)) "no word was read as a movement, a muscle, equipment or an exercise's name" else "read as: ${Str.join_with(List.map(read, |w| "${w.words} (${read_words(w)})"), "; ")}"
		unread_line = if (List.is_empty(p.unread)) "" else "\nnot read: ${Str.join_with(p.unread, ", ")}"
		hurt_line = Str.join_with(List.map(p.hurts, |h| "\n${h} (you said it hurts): not used to search"), "")
		cut_line = if (p.cut) "\nonly the first ${ExerciseWords.read_at_most.to_str()} words are read" else ""
		off_line = Str.join_with(List.map(p.not_in_library, |m| "\nyou log \"${m.name}\" (last ${m.last_logged}, ${Render.count_noun(m.sessions, "session", "sessions")}), which the library holds no exercise for"), "")
		head = "${read_line}${unread_line}${hurt_line}${cut_line}"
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

	read_words : Word -> Str
	read_words = |w|
		if (!w.left_out) read_kind_words(w)
		else if (w.read_as == "name") "left out: every exercise named with it"
		else "left out: ${read_kind_words(w)}, and every exercise named with it"

	read_kind_words : Word -> Str
	read_kind_words = |w|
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
		{ exercise: "Lawn Mower Row", activity: 3, day: "2026-12-29" },
	]
	RenderExercises.logs(rows) == [{ id: "dumbbell-goblet-squat", names: ["Goblet Squat", "Dumbbell Goblet Squats"], last: "2026-12-20", sessions: [1, 2] }]
}

expect {
	p = RenderExercises.payload("goblet squat", [{ exercise: "Goblet Squat", activity: 7, day: "2026-12-25" }])
	match List.find_first(p.exercises, |e| e.id == "dumbbell-goblet-squat") {
		Ok(e) => e.logged and e.last_logged == "2026-12-25" and e.sessions == 1 and e.logged_as == ["Goblet Squat"]
		Err(_) => Bool.False
	}
}

# a never-logged match says so with no day and no session
expect {
	p = RenderExercises.payload("pull with dumbbells", [])
	p.found > 0 and p.none_reason_code == "" and List.all(p.exercises, |e| !e.logged and e.last_logged == "" and e.sessions == 0 and List.is_empty(e.logged_as))
}

# no match says what was understood: words read that match nothing
# together, or no word read at all, each named
expect {
	a = RenderExercises.payload("carry with a band", [])
	b = RenderExercises.payload("something easy", [])
	a.found == 0 and a.none_reason_code == "no_match" and b.none_reason_code == "nothing_read" and b.unread == ["easy"]
		and RenderExercises.screen(b) == "no word was read as a movement, a muscle, equipment or an exercise's name\nnot read: easy\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of 680"
		and RenderExercises.screen(a) == "read as: carry (movement carry); band (done with a resistance band)\nno exercise in the library of 680 matches all of these together"
}

expect Str.starts_with(RenderExercises.screen(RenderExercises.payload("easy pulls at home", [])), "read as: pulls (movement pull)\nnot read: easy, home\n76 exercises match, in the library's order\n")

# every reason and every line the screen writes states what matches, never
# what to do (ADR 0012). The exercises' names are the catalogue's, so the
# screen is swept with each name written as "x"; the sweep's list holds "push", a
# movement here, so the asks swept find no push, and the push reason is
# pinned by equality in ExerciseWords.
expect {
	asks = ["pull", "lunge with dumbbells", "hinge, no bench", "lats", "split squat", "one side core", "something easy", "carry with a band"]
	texts = List.join(List.map(asks, |a| texts_of(RenderExercises.payload(a, []))))
	List.all(texts, |t| !(Metrics.has_coaching_language(t)))
}

texts_of : RenderExercises.Payload -> List(Str)
texts_of = |p| List.prepend(List.join(List.map(p.exercises, |e| e.reasons)), RenderExercises.screen({ ..p, exercises: List.map(p.exercises, |e| { ..e, name: "x" }) }))

# a logged name the library holds no sure exercise for is named on every
# match whose name holds all its words, and under the table, never as
# logged and never dropped
expect {
	p = RenderExercises.payload("pull with dumbbells", [{ exercise: "Dumbbell Row", activity: 4, day: "2026-12-28" }, { exercise: "Dumbbell Row", activity: 5, day: "2026-12-21" }])
	bilateral = List.find_first(p.exercises, |e| e.id == "dumbbell-row-bilateral")
	seal = List.find_first(p.exercises, |e| e.id == "seal-row")
	match (bilateral, seal) {
		(Ok(b), Ok(k)) =>
			!b.logged and b.maybe_logged_as == [{ name: "Dumbbell Row", last_logged: "2026-12-28", sessions: 2 }] and List.is_empty(k.maybe_logged_as)
				and Str.contains(RenderExercises.screen(p), "\nyou log \"Dumbbell Row\" (last 2026-12-28, 2 sessions), which may be any of: Dumbbell Row Bilateral, ")
		_ => Bool.False
	}
}

# a part the athlete says hurts is named, never searched for; a logged name
# no exercise's name holds is named once; an ask past the words read says so
expect {
	knee = RenderExercises.payload("my knee hurts", [{ exercise: "Lawn Mower Row", activity: 3, day: "2026-12-29" }, { exercise: "Dumbbell Row", activity: 4, day: "2026-12-28" }])
	long = RenderExercises.payload(Str.join_with(List.repeat("pull", 45), " "), [])
	knee.hurts == ["knee"] and knee.found == 0 and knee.none_reason_code == "nothing_read"
		and knee.not_in_library == [{ name: "Lawn Mower Row", last_logged: "2026-12-29", sessions: 1 }]
		and RenderExercises.screen(knee) == "no word was read as a movement, a muscle, equipment or an exercise's name\nknee (you said it hurts): not used to search\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of 680\nyou log \"Lawn Mower Row\" (last 2026-12-29, 1 session), which the library holds no exercise for"
		and long.cut and !knee.cut and Str.contains(RenderExercises.screen(long), "\nonly the first 40 words are read\n")
}

# what a word leaves out is said in the reading line
expect Str.starts_with(RenderExercises.screen(RenderExercises.payload("legs but no squats", [])), "read as: legs (Quads, Hamstrings, Glutes, Calves, Adductors, Abductors); no squats (left out: movement squat, and every exercise named with it)\n")
