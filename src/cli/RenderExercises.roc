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
	}

	Payload : { asked : Str, words : List(Word), unread : List(Str), found : I64, none_reason_code : Str, library_size : I64, exercises : List(Exercise) }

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
		words = List.map(found.reads, |r| { words: r.words, read_as: ExerciseWords.read_kind(r.reading), means: ExerciseWords.read_means(r.reading) })
		unread = List.join(List.map(found.reads, |r| if (r.reading == Unread) [r.words] else []))
		read_any = List.any(found.reads, |r| r.reading != Unread and r.reading != Filler)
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
				}
			},
		)
		{
			asked: Str.trim(ask),
			words,
			unread,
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
		read = List.keep_if(p.words, |w| w.read_as != "unread" and w.read_as != "filler")
		read_line = if (List.is_empty(read)) "no word was read as a movement, a muscle, equipment or an exercise's name" else "read as: ${Str.join_with(List.map(read, |w| "${w.words} (${read_words(w)})"), "; ")}"
		unread_line = if (List.is_empty(p.unread)) "" else "\nnot read: ${Str.join_with(p.unread, ", ")}"
		head = "${read_line}${unread_line}"
		if p.found == 0 {
			if (p.none_reason_code == "nothing_read") "${head}\nno exercise found: the words name no movement, muscle, equipment or exercise in the library of ${p.library_size.to_str()}" else "${head}\nno exercise in the library of ${p.library_size.to_str()} matches all of these together"
		} else {
			rows = List.map(
				List.take_first(p.exercises, shown_at_most),
				|e| [e.name, Str.join_with(e.movements, ", "), e.needs_words, if (e.logged) "${e.last_logged} (${Render.count_noun(e.sessions, "session", "sessions")})" else "not logged"],
			)
			more = (List.len(p.exercises)).to_i64_wrap() - (List.len(rows)).to_i64_wrap()
			tail = if (more > 0) "\n${more.to_str()} more in the JSON (--json)" else ""
			"${head}\n${Render.count_noun(p.found, "exercise matches", "exercises match")}, in the library's order\n${Render.render_table(["exercise", "movement", "needs", "last logged"], rows)}${tail}"
		}
	}

	read_words : Word -> Str
	read_words = |w|
		if (w.read_as == "movement") "movement ${Str.join_with(w.means, "")}"
		else if (w.read_as == "muscle") Str.join_with(w.means, ", ")
		else if (w.read_as == "equipment") "done with ${Str.join_with(List.map(w.means, ExerciseWords.item_words), "")}"
		else if (w.read_as == "without_equipment") "needs no ${Str.join_with(List.map(w.means, ExerciseWords.item_words), "")}"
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
