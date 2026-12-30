# Which demo shows a lift: stride's own table from a lift's name, as Strava's
# exercise list, a strength class or a gym log writes it, to the exercise in
# the demo catalogue that is surely the same lift.
#
# A row needs the same implement and the same movement. A name that names no
# implement matches the form whose movement is the one the athlete copies
# whatever they hold: a bench press, back squat or deadlift on a barbell, a
# shoulder press, curl or lateral raise with dumbbells, the way strength
# classes teach them. The page names the demo by the exercise's own name, so
# "Shoulder Press" shows as the catalogue's "Standing Dumbbell Overhead
# Press". A name whose movement depends on an implement it does not name
# ("Dumbbell Row": one arm on a bench, or both arms bent over) has no row, and
# neither does a name whose implement the catalogue's form does not hold. A
# lift with no row shows no demo; a wrong demo would teach the wrong movement.
#
# Spelling is not a different lift: `key` folds case, hyphens, apostrophes,
# spaces, plurals and the gym log's DB, BB and KB before a name is looked up,
# so the table holds one spelling of each name. Pure.
DemoNames :: [].{
	Row : { lift : Str, exercise : Str }

	rows : List(Row)
	rows = [
		{ lift: "Bench Press", exercise: "barbell-bench-press" },
		{ lift: "Barbell Bench Press", exercise: "barbell-bench-press" },
		{ lift: "Dumbbell Bench Press", exercise: "dumbbell-bench-press" },
		{ lift: "Neutral Grip Dumbbell Bench Press", exercise: "neutral-grip-dumbbell-bench-press" },
		{ lift: "Neutral Grip Bench Press", exercise: "neutral-grip-dumbbell-bench-press" },
		{ lift: "Chest Fly", exercise: "dumbbell-chest-fly" },
		{ lift: "Dumbbell Chest Fly", exercise: "dumbbell-chest-fly" },
		{ lift: "Dumbbell Fly", exercise: "dumbbell-chest-fly" },
		{ lift: "Push Up", exercise: "push-up" },
		{ lift: "Knee Push Up", exercise: "bodyweight-knee-push-ups" },
		{ lift: "Kneeling Push Up", exercise: "bodyweight-knee-push-ups" },
		{ lift: "Pull Up", exercise: "pull-ups" },
		{ lift: "Chin Up", exercise: "chin-ups" },
		{ lift: "Back Squat", exercise: "barbell-squat" },
		{ lift: "Barbell Squat", exercise: "barbell-squat" },
		{ lift: "Barbell Back Squat", exercise: "barbell-squat" },
		{ lift: "Goblet Squat", exercise: "dumbbell-goblet-squat" },
		{ lift: "Dumbbell Goblet Squat", exercise: "dumbbell-goblet-squat" },
		{ lift: "Sumo Squat", exercise: "dumbbell-sumo-squat" },
		{ lift: "Dumbbell Sumo Squat", exercise: "dumbbell-sumo-squat" },
		{ lift: "Bodyweight Squat", exercise: "bodyweight-squat" },
		{ lift: "Air Squat", exercise: "bodyweight-squat" },
		{ lift: "Bulgarian Split Squat", exercise: "bulgarian-split-squat" },
		{ lift: "Reverse Lunge", exercise: "dumbbell-reverse-lunge" },
		{ lift: "Dumbbell Reverse Lunge", exercise: "dumbbell-reverse-lunge" },
		{ lift: "Forward Lunge", exercise: "forward-lunge" },
		{ lift: "Deadlift", exercise: "barbell-deadlift" },
		{ lift: "Barbell Deadlift", exercise: "barbell-deadlift" },
		{ lift: "Conventional Deadlift", exercise: "barbell-deadlift" },
		{ lift: "Romanian Deadlift", exercise: "barbell-romanian-deadlift" },
		{ lift: "RDL", exercise: "barbell-romanian-deadlift" },
		{ lift: "Barbell Romanian Deadlift", exercise: "barbell-romanian-deadlift" },
		{ lift: "Glute Bridge", exercise: "glute-bridge" },
		{ lift: "Kettlebell Swing", exercise: "kettlebell-swing" },
		{ lift: "Barbell Overhead Press", exercise: "barbell-overhead-press" },
		{ lift: "Shoulder Press", exercise: "standing-dumbbell-overhead-press" },
		{ lift: "Dumbbell Shoulder Press", exercise: "standing-dumbbell-overhead-press" },
		{ lift: "Dumbbell Overhead Press", exercise: "standing-dumbbell-overhead-press" },
		{ lift: "Standing Dumbbell Shoulder Press", exercise: "standing-dumbbell-overhead-press" },
		{ lift: "Lateral Raise", exercise: "dumbbell-lateral-raise" },
		{ lift: "Dumbbell Lateral Raise", exercise: "dumbbell-lateral-raise" },
		{ lift: "Side Lateral Raise", exercise: "dumbbell-lateral-raise" },
		{ lift: "Front Raise", exercise: "dumbbell-front-raise" },
		{ lift: "Dumbbell Front Raise", exercise: "dumbbell-front-raise" },
		{ lift: "Rear Delt Fly", exercise: "dumbbell-rear-delt-fly" },
		{ lift: "Dumbbell Rear Delt Fly", exercise: "dumbbell-rear-delt-fly" },
		{ lift: "Reverse Fly", exercise: "dumbbell-rear-delt-fly" },
		{ lift: "Bent Over Reverse Fly", exercise: "dumbbell-rear-delt-fly" },
		{ lift: "Bicep Curl", exercise: "dumbbell-curl" },
		{ lift: "Dumbbell Curl", exercise: "dumbbell-curl" },
		{ lift: "Dumbbell Bicep Curl", exercise: "dumbbell-curl" },
		{ lift: "Hammer Curl", exercise: "dumbbell-hammer-curl" },
		{ lift: "Dumbbell Hammer Curl", exercise: "dumbbell-hammer-curl" },
		{ lift: "Skull Crusher", exercise: "dumbbell-skullcrusher" },
		{ lift: "Dumbbell Skull Crusher", exercise: "dumbbell-skullcrusher" },
		{ lift: "Tricep Kickback", exercise: "dumbbell-tricep-kickback" },
		{ lift: "Dumbbell Tricep Kickback", exercise: "dumbbell-tricep-kickback" },
		{ lift: "Bent Over Row", exercise: "dumbbell-row-bilateral" },
		{ lift: "Dumbbell Bent Over Row", exercise: "dumbbell-row-bilateral" },
		{ lift: "Single Arm Dumbbell Row", exercise: "dumbbell-row-unilateral" },
		{ lift: "One Arm Dumbbell Row", exercise: "dumbbell-row-unilateral" },
		{ lift: "Shrug", exercise: "dumbbell-shrug" },
		{ lift: "Dumbbell Shrug", exercise: "dumbbell-shrug" },
		{ lift: "Farmer Carry", exercise: "dumbbell-farmer-carry" },
		{ lift: "Farmer Walk", exercise: "dumbbell-farmer-carry" },
		{ lift: "Dumbbell Farmer Carry", exercise: "dumbbell-farmer-carry" },
		{ lift: "Plank", exercise: "front-plank-on-elbows" },
		{ lift: "Forearm Plank", exercise: "front-plank-on-elbows" },
		{ lift: "Elbow Plank", exercise: "front-plank-on-elbows" },
		{ lift: "Side Plank", exercise: "elbow-side-plank" },
		{ lift: "Crunch", exercise: "crunches" },
		{ lift: "Sit Up", exercise: "sit-up" },
		{ lift: "Bicycle Crunch", exercise: "bicycle-crunches" },
		{ lift: "Russian Twist", exercise: "bodyweight-russian-twist" },
		{ lift: "Mountain Climber", exercise: "mountain-climber" },
		{ lift: "Burpee", exercise: "burpee" },
		{ lift: "Landmine Press", exercise: "landmine-press" },
		{ lift: "Weighted Pull Up", exercise: "weighted-pull-ups" },
		{ lift: "Hip Thrust", exercise: "barbell-hip-thrust" },
		{ lift: "Barbell Hip Thrust", exercise: "barbell-hip-thrust" },
		{ lift: "Barbell Glute Bridge", exercise: "barbell-glute-bridge" },
		{ lift: "Lat Pulldown", exercise: "lat-pulldown" },
		{ lift: "Leg Press", exercise: "machine-leg-press" },
		{ lift: "Seated Cable Row", exercise: "machine-seated-cable-row" },
		{ lift: "Tricep Pushdown", exercise: "cable-bar-pushdown" },
		{ lift: "Rope Pushdown", exercise: "cable-rope-pushdown" },
		{ lift: "Face Pull", exercise: "cable-rope-face-pulls" },
		{ lift: "Leg Extension", exercise: "machine-leg-extension" },
		{ lift: "Lying Leg Curl", exercise: "lying-leg-curl" },
		{ lift: "Seated Leg Curl", exercise: "seated-leg-curl" },
	]

	# The exercises the table names, each once.
	exercises : List(Str)
	exercises = List.fold(rows, [], |acc, r| if (List.contains(acc, r.exercise)) acc else List.append(acc, r.exercise))

	# A name folded to what spelling cannot change: lower case, hyphens,
	# underscores and dots read as spaces, apostrophes dropped, DB, BB and
	# KB written out, each word singular, then the words run together, so
	# "Push-ups", "Pushup" and "push up" are one key.
	key : Str -> Str
	key = |name| {
		spaced = Str.replace_each(Str.replace_each(Str.replace_each(Str.replace_each(Str.with_ascii_lowercased(name), "-", " "), "_", " "), ".", " "), "'", "")
		words = List.keep_if(Str.split_on(spaced, " "), |w| w != "")
		Str.join_with(List.map(words, |w| singular(spelled(w))), "")
	}

	spelled : Str -> Str
	spelled = |w|
		if w == "db" or w == "dumbell" {
			"dumbbell"
		} else if w == "bb" {
			"barbell"
		} else if w == "kb" {
			"kettlebell"
		} else if w == "flye" or w == "flyes" {
			"fly"
		} else {
			w
		}

	# one word made singular: "presses" and "crunches" lose "es", "flies"
	# becomes "fly", "lunges" and "biceps" lose "s"; "press" and "abs"'s
	# double letters keep theirs
	singular : Str -> Str
	singular = |w| {
		n = List.len(Str.to_utf8(w))
		ends = |s| Str.ends_with(w, s)
		if n > 4 and (ends("sses") or ends("shes") or ends("ches") or ends("xes")) {
			Str.drop_suffix(w, "es")
		} else if n > 4 and ends("ies") {
			Str.concat(Str.drop_suffix(w, "ies"), "y")
		} else if n > 2 and ends("s") and !(ends("ss")) and !(ends("us")) {
			Str.drop_suffix(w, "s")
		} else {
			w
		}
	}

	# The exercise for a lift, by its name as written.
	exercise_for : Str -> Try(Str, [NoSureMatch])
	exercise_for = |lift| {
		k = key(lift)
		match List.find_first(rows, |r| key(r.lift) == k) {
			Ok(r) => Ok(r.exercise)
			Err(_) => Err(NoSureMatch)
		}
	}
}

# no two rows are one name once spelling is folded
expect {
	keys = List.map(DemoNames.rows, |r| DemoNames.key(r.lift))
	List.all(keys, |k| List.count_if(keys, |m| m == k) == 1)
}

# what is only spelling finds the same row
expect List.all(["Push-up", "Push Up", "Pushup", "push-ups", "PUSHUPS"], |n| DemoNames.exercise_for(n) == Ok("push-up"))
expect List.all(["Bicep Curl", "Biceps Curls", "DB bicep curl", "Dumbbell Biceps Curl"], |n| DemoNames.exercise_for(n) == Ok("dumbbell-curl"))
expect DemoNames.exercise_for("Farmer's Walk") == Ok("dumbbell-farmer-carry")
expect DemoNames.exercise_for("Skullcrushers") == Ok("dumbbell-skullcrusher")
expect DemoNames.exercise_for("Crunches") == Ok("crunches") and DemoNames.exercise_for("Sit-ups") == Ok("sit-up")
expect DemoNames.exercise_for("Bench Presses") == Ok("barbell-bench-press")
expect DemoNames.key("Press") == "press" and DemoNames.key("Flies") == "fly"

# a name whose movement turns on an implement it does not name, one whose
# implement the demo does not hold, and one the catalogue lacks show no demo
expect DemoNames.exercise_for("Dumbbell Row") == Err(NoSureMatch)
expect DemoNames.exercise_for("Dumbbell Romanian Deadlift") == Err(NoSureMatch)
expect DemoNames.exercise_for("Lawn Mower Row") == Err(NoSureMatch)
expect DemoNames.exercise_for("Squat") == Err(NoSureMatch)

expect List.len(DemoNames.exercises) == 53
