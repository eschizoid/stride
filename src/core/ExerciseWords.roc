# stride-core: the words an athlete finds an exercise in the library by,
# and what each exercise is in those words: its movements, what it needs,
# and whether it works one side at a time.
#
# The catalogue names an exercise and its muscles but files it under no
# movement and no equipment, so both are read here: a movement from the clip
# set the catalogue files it under and the words of its name, what it needs
# from the words of its name, and from a hand table for a name that does not
# say. An exercise whose name says nothing of what it needs, and that the
# table does not hold, needs what is not known, and no equipment word finds
# it.
#
# A search says what matches the words and why, in the catalogue's order; it
# never says which exercise to do (ADR 0012). Pure.
import DemoNames
import ExerciseCatalog

ExerciseWords :: [].{
	# What an exercise needs: every group in `all_of` once, a group being
	# things any one of which does (a barbell or dumbbells), and nothing
	# else; `optional` a weight it can be done with or without. `known` false
	# when neither its name nor the hand table says.
	Needs : { known : Bool, all_of : List(List(Str)), optional : List(Str) }

	# How a word of an ask was read: a movement, muscles, a thing an
	# exercise needs, needing nothing, one side at a time, words of
	# exercises' names, a word that says what not to do, a word of pain,
	# words of grammar, or none of these.
	Reading : [Movement(Str), Muscles(List(Str)), Item(Str), NoEquipment, OneSide, Name(List(Str)), Negation, Pain, Filler, Unread]

	# one reading of the ask: the words as written, and how they were read
	Read : { words : Str, reading : Reading }

	Match : { entry : ExerciseCatalog.Entry, movements : List(Str), needs : Needs, one_side : Bool, matched_by : List(Str), reasons : List(Str) }

	Found : { reads : List(Read), matches : List(Match) }

	# ── folding ──────────────────────────────────────────────────────────
	# A text's words as every comparison here reads them: lower case, an
	# apostrophe and any letter past ASCII dropped, every other character
	# that is not a letter or a digit read as a space, and each word as
	# DemoNames spells it, singular and written out ("db" is "dumbbell").
	fold : Str -> List(Str)
	fold = |s| {
		kept = List.keep_if(Str.to_utf8(s), |b| b < 128 and b != '\'')
		spaced = List.map(kept, |b| if (b >= 'A' and b <= 'Z') b + 32 else if ((b >= 'a' and b <= 'z') or (b >= '0' and b <= '9')) b else ' ')
		List.map(List.keep_if(Str.split_on(Str.from_utf8_lossy(spaced), " "), |w| w != ""), |w| DemoNames.singular(DemoNames.spelled(w)))
	}

	# whether the folded words hold the phrase as consecutive words
	holds : List(Str), List(Str) -> Bool
	holds = |ws, phrase|
		match phrase {
			[] => Bool.False
			[p0, ..] => List.contains(ws, p0) and holds_from(ws, phrase)
		}

	holds_from : List(Str), List(Str) -> Bool
	holds_from = |ws, phrase| {
		k = List.len(phrase)
		if (k == 0 or k > List.len(ws)) Bool.False
		else if (List.take_first(ws, k) == phrase) Bool.True
		else holds_from(List.drop_first(ws, 1), phrase)
	}

	# whether a name's folded words hold an asked phrase: as words, or one
	# asked word as two of the name's run together ("pushup", "Push-Up")
	name_holds : List(Str), List(Str) -> Bool
	name_holds = |ws, phrase|
		if (holds(ws, phrase)) Bool.True
		else match phrase {
			[w] => List.any(List.map2(List.drop_last(ws, 1), List.drop_first(ws, 1), |a, b| "${a}${b}"), |ab| ab == w)
			_ => Bool.False
		}

	# ── movements ────────────────────────────────────────────────────────
	# The movement words, each with the movements an exercise is under. A
	# movement is read from the clip set the catalogue files the exercise
	# under and the words of its name, one rule per movement, so an exercise
	# that combines two (a thruster squats and presses) is under both.
	movement_ids : List(Str)
	movement_ids = ["pull", "push", "squat", "lunge", "hinge", "carry", "core", "power", "mobility", "cardio"]

	# A movement rule: an exercise filed under one of `sets` (any set when
	# none is named) whose name holds one of `any_of` (any name when none is
	# named) and none of `none_of` is under the movement.
	MoveRule : { movement : Str, sets : List(Str), any_of : List(Str), none_of : List(Str) }

	move_rules : List(MoveRule)
	move_rules = [
		{ movement: "pull", sets: ["k_rows", "l_pulls"], any_of: [], none_of: ["dead hang", "towel hang", "pullover"] },
		{ movement: "pull", sets: ["p_straps"], any_of: ["row", "face pull", "power pull"], none_of: [] },
		{ movement: "push", sets: ["f_bench"], any_of: ["press"], none_of: ["jm press", "tate press"] },
		{ movement: "push", sets: ["g_push"], any_of: [], none_of: ["support hold"] },
		{ movement: "push", sets: ["h_press"], any_of: ["press"], none_of: [] },
		{ movement: "push", sets: ["i_raise"], any_of: ["landmine press", "shoulder press"], none_of: [] },
		{ movement: "push", sets: ["n_power"], any_of: ["jerk", "clean and press"], none_of: [] },
		{ movement: "push", sets: ["a_squat"], any_of: ["thruster"], none_of: [] },
		{ movement: "push", sets: ["p_straps"], any_of: ["chest press", "clock press", "push up", "shoulder press"], none_of: [] },
		{ movement: "squat", sets: ["a_squat"], any_of: [], none_of: [] },
		{ movement: "squat", sets: ["c_legs"], any_of: ["leg press", "hack squat", "pendulum", "sissy"], none_of: [] },
		{ movement: "squat", sets: ["n_power"], any_of: ["jump squat"], none_of: [] },
		{ movement: "squat", sets: ["p_straps"], any_of: ["squat"], none_of: ["single leg"] },
		{ movement: "lunge", sets: ["b_lunge"], any_of: [], none_of: [] },
		{ movement: "lunge", sets: ["p_straps"], any_of: ["lunge", "single leg squat"], none_of: [] },
		{ movement: "lunge", sets: ["c_legs"], any_of: ["single leg press"], none_of: [] },
		{ movement: "hinge", sets: ["d_hinge"], any_of: [], none_of: ["jefferson", "carry", "leg curl"] },
		{ movement: "hinge", sets: ["e_glutes"], any_of: ["back extension", "hyperextension"], none_of: [] },
		{ movement: "hinge", sets: ["p_straps"], any_of: ["hip hinge", "single leg hinge", "hip press"], none_of: [] },
		{ movement: "carry", sets: [], any_of: ["carry"], none_of: [] },
		{ movement: "core", sets: ["m_core"], any_of: [], none_of: [] },
		{ movement: "core", sets: ["e_glutes"], any_of: ["side bend"], none_of: [] },
		{ movement: "core", sets: ["p_straps"], any_of: ["knee tuck", "pike", "rollout", "body saw", "plank", "mountain climber", "rotation"], none_of: [] },
		{ movement: "core", sets: ["n_power"], any_of: ["windmill", "turkish get up"], none_of: [] },
		{ movement: "core", sets: [], any_of: ["renegade"], none_of: [] },
		{ movement: "power", sets: ["n_power"], any_of: [], none_of: ["windmill", "turkish get up", "jumping jack", "jump rope"] },
		{ movement: "mobility", sets: ["q_mobility"], any_of: [], none_of: ["neck curl", "neck extension"] },
		{ movement: "mobility", sets: [], any_of: ["stretch", "pass through", "dislocate", "arm circle", "hip circle"], none_of: [] },
		{ movement: "cardio", sets: ["r_cardio"], any_of: [], none_of: [] },
		{ movement: "cardio", sets: ["n_power"], any_of: ["jumping jack", "jump rope"], none_of: [] },
	]

	# the rules with their phrases folded once
	move_rules_folded : List({ movement : Str, sets : List(Str), any_of : List(List(Str)), none_of : List(List(Str)) })
	move_rules_folded = List.map(move_rules, |r| { movement: r.movement, sets: r.sets, any_of: List.map(r.any_of, fold), none_of: List.map(r.none_of, fold) })

	movements : ExerciseCatalog.Entry -> List(Str)
	movements = |e| {
		ws = fold(e.name)
		hits = List.keep_if(
			move_rules_folded,
			|r|
				(List.is_empty(r.sets) or List.contains(r.sets, e.set))
					and (List.is_empty(r.any_of) or List.any(r.any_of, |p| holds(ws, p)))
					and !(List.any(r.none_of, |p| holds(ws, p))),
		)
		List.keep_if(movement_ids, |m| List.any(hits, |r| r.movement == m))
	}

	# whether an exercise works one side at a time, from its clip set (every
	# lunge is) and the words of its name
	one_side : ExerciseCatalog.Entry -> Bool
	one_side = |e| {
		ws = fold(e.name)
		e.set == "b_lunge" or List.any(one_side_folded, |p| holds(ws, p))
	}

	one_side_folded : List(List(Str))
	one_side_folded = List.map(["single", "one arm", "one leg", "alternating", "unilateral", "archer", "kickstand", "split squat", "side plank"], fold)

	# ── what an exercise needs ───────────────────────────────────────────
	# The things an exercise can need, each with the words that name it to
	# an athlete.
	items : List({ id : Str, words : Str })
	items = [
		{ id: "barbell", words: "a barbell" },
		{ id: "dumbbell", words: "dumbbells" },
		{ id: "kettlebell", words: "a kettlebell" },
		{ id: "band", words: "a resistance band" },
		{ id: "cable", words: "a cable machine" },
		{ id: "machine", words: "a machine" },
		{ id: "smith_machine", words: "a Smith machine" },
		{ id: "trap_bar", words: "a trap bar" },
		{ id: "ez_bar", words: "an EZ bar" },
		{ id: "landmine", words: "a landmine" },
		{ id: "bench", words: "a bench or box" },
		{ id: "pull_up_bar", words: "a pull-up bar" },
		{ id: "parallel_bars", words: "parallel bars" },
		{ id: "low_bar", words: "a bar at hip height" },
		{ id: "suspension_trainer", words: "a suspension trainer" },
		{ id: "plate", words: "a weight plate" },
		{ id: "stability_ball", words: "a stability ball" },
		{ id: "medicine_ball", words: "a medicine ball" },
		{ id: "rope", words: "a rope" },
		{ id: "sled", words: "a sled" },
		{ id: "slider", words: "sliders" },
		{ id: "foam_roller", words: "a foam roller" },
		{ id: "wrist_roller", words: "a wrist roller" },
		{ id: "anchor", words: "something to hold the feet down" },
		{ id: "bike", words: "a bike" },
		{ id: "pool", words: "a pool" },
		{ id: "towel", words: "a towel" },
		{ id: "backpack", words: "a backpack" },
		{ id: "stick", words: "a stick" },
	]

	# what a home holds anyway: an exercise that needs only these is found
	# by "no equipment" too, and its reason names what it needs
	household : List(Str)
	household = ["towel", "backpack", "stick"]

	item_words : Str -> Str
	item_words = |id| (List.find_first(items, |i| i.id == id)).map_ok(|i| i.words).ok_or(id)

	# A rule: a name holding the phrase needs the thing, unless it holds one
	# of the `unless` phrases or the catalogue files it under one of the
	# `not_in` sets.
	Rule : { phrase : Str, item : Str, unless : List(Str), not_in : List(Str) }

	rule : Str, Str, List(Str) -> Rule
	rule = |phrase, item, unless| { phrase, item, unless, not_in: [] }

	rules : List(Rule)
	rules = [
		rule("smith machine", "smith_machine", []),
		rule("trap bar", "trap_bar", []),
		rule("ez bar", "ez_bar", []),
		rule("barbell", "barbell", []),
		rule("landmine", "barbell", []),
		rule("landmine", "landmine", []),
		rule("t bar", "barbell", ["machine"]),
		rule("cambered", "barbell", []),
		rule("dumbbell", "dumbbell", []),
		rule("kettlebell", "kettlebell", []),
		rule("cable", "cable", []),
		rule("pulldown", "cable", ["band", "machine", "lever"]),
		rule("pull through", "cable", ["band"]),
		rule("pallof", "cable", ["band"]),
		rule("band", "band", []),
		rule("banded", "band", []),
		rule("suspension", "suspension_trainer", []),
		rule("plate", "plate", ["plate loaded"]),
		rule("stability ball", "stability_ball", []),
		rule("medicine ball", "medicine_ball", []),
		rule("wall ball", "medicine_ball", []),
		rule("machine", "machine", ["smith machine"]),
		rule("lever", "machine", []),
		rule("hammer strength", "machine", []),
		rule("selectorized", "machine", []),
		rule("pec deck", "machine", []),
		rule("leg press", "machine", []),
		rule("leg extension", "machine", []),
		rule("seated leg curl", "machine", []),
		rule("lying leg curl", "machine", []),
		rule("hack squat", "machine", ["barbell"]),
		rule("pendulum", "machine", []),
		rule("belt squat", "machine", []),
		rule("calf press", "machine", []),
		rule("back extension", "machine", ["dumbbell"]),
		rule("hyperextension", "machine", []),
		rule("roman chair", "machine", []),
		rule("captain", "machine", []),
		rule("treadmill", "machine", []),
		rule("elliptical", "machine", []),
		rule("arc trainer", "machine", []),
		rule("stair climber", "machine", []),
		rule("versaclimber", "machine", []),
		rule("ski erg", "machine", []),
		rule("spin bike", "machine", []),
		rule("assault bike", "machine", []),
		rule("rowing", "machine", []),
		rule("pull up", "pull_up_bar", ["machine assisted"]),
		rule("chin up", "pull_up_bar", []),
		rule("dead hang", "pull_up_bar", []),
		rule("towel hang", "pull_up_bar", []),
		rule("muscle up", "pull_up_bar", []),
		rule("toe to bar", "pull_up_bar", []),
		rule("hanging", "pull_up_bar", []),
		rule("dip", "parallel_bars", ["bench", "machine"]),
		rule("parallel bar", "parallel_bars", []),
		rule("dip bar", "parallel_bars", []),
		rule("inverted row", "low_bar", ["suspension"]),
		rule("bench", "bench", []),
		rule("incline", "bench", ["treadmill", "machine", "cable", "smith machine"]),
		rule("decline", "bench", ["machine", "smith machine"]),
		rule("preacher", "bench", ["machine"]),
		rule("seal row", "bench", []),
		rule("chest supported", "bench", []),
		rule("spider curl", "bench", []),
		rule("step up", "bench", []),
		rule("step down", "bench", []),
		rule("box", "bench", []),
		{ phrase: "seated", item: "bench", unless: ["machine", "cable", "smith machine", "leg curl"], not_in: ["q_mobility"] },
		rule("elevated", "bench", ["stability ball"]),
		rule("copenhagen", "bench", []),
		rule("bulgarian", "bench", []),
		rule("hip thrust", "bench", ["machine"]),
		rule("jump rope", "rope", []),
		rule("battle rope", "rope", []),
		rule("sled", "sled", []),
		rule("slider", "slider", []),
		rule("slide", "slider", ["towel"]),
		rule("foam roller", "foam_roller", []),
		rule("wrist roller", "wrist_roller", []),
		rule("nordic", "anchor", []),
		rule("cycling", "bike", ["spin bike"]),
		rule("ride", "bike", []),
		rule("swim", "pool", []),
		rule("backstroke", "pool", []),
		rule("breaststroke", "pool", []),
		rule("butterfly", "pool", []),
		rule("freestyle", "pool", []),
		rule("towel", "towel", []),
		rule("backpack", "backpack", []),
		rule("broomstick", "stick", []),
	]

	# Words of a name that, when no rule finds a thing it needs, say it
	# needs nothing: the body's own weight. Every mobility exercise needs
	# nothing unless a rule finds something.
	nothing_words : List(Str)
	nothing_words = [
		"bodyweight",
		"push up",
		"crunch",
		"sit up",
		"situp",
		"plank",
		"bird dog",
		"dead bug",
		"mountain climber",
		"burpee",
		"jumping jack",
		"v up",
		"hollow",
		"leg raise",
		"superman",
		"fire hydrant",
		"frog pump",
		"pistol",
		"cossack",
		"wall sit",
		"forward lunge",
		"walking lunge",
		"reverse lunge",
		"lateral lunge",
		"glute bridge",
		"squat thrust",
		"jump squat",
		"pogo",
		"tuck jump",
		"vertical jump",
		"broad jump",
		"hop",
		"bound",
		"skater",
		"landing",
		"snap down",
		"high knee",
		"run",
		"running",
		"hiking",
		"walk",
		"shadow boxing",
		"bear crawl",
		"stretch",
		"calf raise",
		"tibialis raise",
		"eccentric calf",
		"soleus",
		"clamshell",
		"hip abduction",
		"quadruped",
		"prone",
		"sprint",
		"isometric hold",
		"repeat",
		"hip hinge drill",
		"leg swing",
		"knee hug",
		"arm circle",
		"hip circle",
		"rotation",
	]

	rules_folded : List({ p : List(Str), item : Str, unless : List(List(Str)), not_in : List(Str) })
	rules_folded = List.map(rules, |r| { p: fold(r.phrase), item: r.item, unless: List.map(r.unless, fold), not_in: r.not_in })

	nothing_folded : List(List(Str))
	nothing_folded = List.map(nothing_words, fold)

	# The hand table: what an exercise needs when its name does not say, or
	# says only part. An id here takes this entry whatever the rules read.
	table : List({ id : Str, needs : Needs })
	table = [
		{ id: "sissy-squat", needs: nothing },
		{ id: "pendlay-row", needs: of(["barbell"]) },
		{ id: "yates-row", needs: of(["barbell"]) },
		{ id: "front-squat", needs: of(["barbell"]) },
		{ id: "pause-squat", needs: of(["barbell"]) },
		{ id: "zercher-squat", needs: of(["barbell"]) },
		{ id: "sumo-deadlift", needs: of(["barbell"]) },
		{ id: "deficit-deadlift", needs: of(["barbell"]) },
		{ id: "snatch-grip-deadlift", needs: of(["barbell"]) },
		{ id: "good-mornings", needs: of(["barbell"]) },
		{ id: "z-press", needs: of(["barbell"]) },
		{ id: "behind-the-neck-press", needs: of(["barbell"]) },
		{ id: "bradford-press", needs: of(["barbell"]) },
		{ id: "push-jerk", needs: of(["barbell"]) },
		{ id: "split-jerk", needs: of(["barbell"]) },
		{ id: "power-clean-no-overhead-press", needs: of(["barbell"]) },
		{ id: "hang-power-clean", needs: of(["barbell"]) },
		{ id: "hang-clean", needs: of(["barbell"]) },
		{ id: "hang-snatch", needs: of(["barbell"]) },
		{ id: "snatch-pull", needs: of(["barbell"]) },
		{ id: "snatch-grip-high-pull", needs: of(["barbell"]) },
		{ id: "meadows-row", needs: of(["barbell", "landmine"]) },
		{ id: "arnold-press", needs: of(["dumbbell"]) },
		{ id: "devil-press", needs: of(["dumbbell"]) },
		{ id: "man-maker", needs: of(["dumbbell"]) },
		{ id: "dead-bug-weighted", needs: of(["dumbbell"]) },
		{ id: "goblet-squat-prying-hold", needs: { known: Bool.True, all_of: [["dumbbell", "kettlebell"]], optional: [] } },
		{ id: "prying-goblet-squat", needs: { known: Bool.True, all_of: [["dumbbell", "kettlebell"]], optional: [] } },
		{ id: "body-saw", needs: of(["slider"]) },
		{ id: "floor-press", needs: { known: Bool.True, all_of: [["barbell", "dumbbell"]], optional: [] } },
		{ id: "single-legged-romanian-deadlifts", needs: { known: Bool.True, all_of: [], optional: ["dumbbell"] } },
		{ id: "hip-hinge-speed-romanian-deadlift", needs: { known: Bool.True, all_of: [], optional: ["dumbbell"] } },
		{ id: "romanian-deadlift-hamstring-sweeps", needs: { known: Bool.True, all_of: [], optional: ["dumbbell"] } },
		{ id: "seal-row", needs: { known: Bool.True, all_of: [["bench"], ["barbell", "dumbbell"]], optional: [] } },
		{ id: "straight-bar-bench-mid-row", needs: of(["barbell", "bench"]) },
		{ id: "dumbbell-back-extension", needs: { known: Bool.True, all_of: [["dumbbell"], ["bench", "machine"]], optional: [] } },
		{ id: "jm-press", needs: of(["barbell", "bench"]) },
		{ id: "tate-press", needs: of(["dumbbell", "bench"]) },
		{ id: "alternating-hammer-curl", needs: of(["dumbbell"]) },
		{ id: "cross-body-hammer-curl", needs: of(["dumbbell"]) },
		{ id: "zottman-curl", needs: of(["dumbbell"]) },
		{ id: "cuban-press", needs: of(["dumbbell"]) },
		{ id: "lateral-raise-to-front-raise", needs: of(["dumbbell"]) },
		{ id: "lying-single-arm-lateral-raise", needs: of(["dumbbell", "bench"]) },
		{ id: "front-raise-and-pullover", needs: of(["dumbbell", "bench"]) },
		{ id: "single-arm-tricep-extension", needs: of(["dumbbell"]) },
		{ id: "loaded-wrist-flexor-eccentric", needs: of(["dumbbell"]) },
		{ id: "loaded-wrist-extensor-eccentric", needs: of(["dumbbell"]) },
		{ id: "controlled-forearm-pronation-supination", needs: of(["dumbbell"]) },
		{ id: "overhead-hold-with-load", needs: { known: Bool.True, all_of: [["dumbbell", "kettlebell", "plate"]], optional: [] } },
		{ id: "bayesian-curl", needs: of(["cable"]) },
		{ id: "spider-curl", needs: { known: Bool.True, all_of: [["dumbbell", "ez_bar"], ["bench"]], optional: [] } },
		{ id: "weighted-pull-ups", needs: { known: Bool.True, all_of: [["pull_up_bar"], ["dumbbell", "kettlebell", "plate"]], optional: [] } },
		{ id: "weighted-parallel-bar-straight-leg-raise", needs: { known: Bool.True, all_of: [["parallel_bars"], ["dumbbell", "medicine_ball"]], optional: [] } },
		{ id: "reverse-grip-tricep-pushdown", needs: of(["cable"]) },
		{ id: "hamstring-curl", needs: not_known },
		{ id: "seated-calf-raise", needs: not_known },
	]

	nothing : Needs
	nothing = { known: Bool.True, all_of: [], optional: [] }

	not_known : Needs
	not_known = { known: Bool.False, all_of: [], optional: [] }

	# each thing needed, none of them an alternative to another
	of : List(Str) -> Needs
	of = |ids| { known: Bool.True, all_of: List.map(ids, |i| [i]), optional: [] }

	needs : ExerciseCatalog.Entry -> Needs
	needs = |e|
		match List.find_first(table, |t| t.id == e.id) {
			Ok(t) => t.needs
			Err(_) => {
				ws = fold(e.name)
				found = List.fold(
					rules_folded,
					[],
					|acc, r|
						if (holds(ws, r.p) and !(List.any(r.unless, |u| holds(ws, u))) and !(List.contains(r.not_in, e.set)) and !(List.contains(acc, r.item))) List.append(acc, r.item) else acc,
				)
				if !(List.is_empty(found)) {
					of(found)
				} else if e.set == "q_mobility" or List.any(nothing_folded, |p| holds(ws, p)) {
					nothing
				} else {
					not_known
				}
			}
		}

	# ── the words of an ask ──────────────────────────────────────────────
	# Muscle and body words: each names catalogue muscles.
	muscle_words : List({ words : Str, muscles : List(Str) })
	muscle_words = [
		{ words: "upper body", muscles: ["Chest", "Lats", "Upper Back", "Traps", "Front Delts", "Side Delts", "Rear Delts", "Biceps", "Triceps", "Forearms"] },
		{ words: "lower body", muscles: legs },
		{ words: "posterior chain", muscles: ["Glutes", "Hamstrings", "Lower Back"] },
		{ words: "upper back", muscles: ["Upper Back"] },
		{ words: "lower back", muscles: ["Lower Back"] },
		{ words: "front delt", muscles: ["Front Delts"] },
		{ words: "side delt", muscles: ["Side Delts"] },
		{ words: "lateral delt", muscles: ["Side Delts"] },
		{ words: "rear delt", muscles: ["Rear Delts"] },
		{ words: "hip flexor", muscles: ["Hip Flexors"] },
		{ words: "inner thigh", muscles: ["Adductors"] },
		{ words: "outer thigh", muscles: ["Abductors"] },
		{ words: "back", muscles: ["Lats", "Upper Back", "Lower Back", "Traps"] },
		{ words: "lat", muscles: ["Lats"] },
		{ words: "trap", muscles: ["Traps"] },
		{ words: "chest", muscles: ["Chest"] },
		{ words: "pec", muscles: ["Chest"] },
		{ words: "pectoral", muscles: ["Chest"] },
		{ words: "shoulder", muscles: ["Front Delts", "Side Delts", "Rear Delts"] },
		{ words: "delt", muscles: ["Front Delts", "Side Delts", "Rear Delts"] },
		{ words: "deltoid", muscles: ["Front Delts", "Side Delts", "Rear Delts"] },
		{ words: "arm", muscles: ["Biceps", "Triceps", "Forearms"] },
		{ words: "bicep", muscles: ["Biceps"] },
		{ words: "tricep", muscles: ["Triceps"] },
		{ words: "forearm", muscles: ["Forearms"] },
		{ words: "grip", muscles: ["Forearms"] },
		{ words: "leg", muscles: legs },
		{ words: "quad", muscles: ["Quads"] },
		{ words: "quadricep", muscles: ["Quads"] },
		{ words: "hamstring", muscles: ["Hamstrings"] },
		{ words: "glute", muscles: ["Glutes"] },
		{ words: "butt", muscles: ["Glutes"] },
		{ words: "bum", muscles: ["Glutes"] },
		{ words: "buttock", muscles: ["Glutes"] },
		{ words: "hip", muscles: ["Glutes", "Adductors", "Abductors", "Hip Flexors"] },
		{ words: "calf", muscles: ["Calves"] },
		{ words: "calve", muscles: ["Calves"] },
		{ words: "shin", muscles: ["Tibialis"] },
		{ words: "tibialis", muscles: ["Tibialis"] },
		{ words: "adductor", muscles: ["Adductors"] },
		{ words: "groin", muscles: ["Adductors"] },
		{ words: "abductor", muscles: ["Abductors"] },
		{ words: "oblique", muscles: ["Obliques"] },
		{ words: "neck", muscles: ["Neck"] },
	]

	legs : List(Str)
	legs = ["Quads", "Hamstrings", "Glutes", "Calves", "Adductors", "Abductors"]

	# the share of its lead muscle at which an exercise works a muscle, for a
	# muscle word to find it; under it the catalogue lists a muscle that
	# only helps
	works_at : F64
	works_at = 0.6

	movement_words : List({ words : Str, movement : Str })
	movement_words = [
		{ words: "hip hinge", movement: "hinge" },
		{ words: "loaded carry", movement: "carry" },
		{ words: "pull", movement: "pull" },
		{ words: "pulling", movement: "pull" },
		{ words: "push", movement: "push" },
		{ words: "pushing", movement: "push" },
		{ words: "squat", movement: "squat" },
		{ words: "squatting", movement: "squat" },
		{ words: "lunge", movement: "lunge" },
		{ words: "lunging", movement: "lunge" },
		{ words: "hinge", movement: "hinge" },
		{ words: "hinging", movement: "hinge" },
		{ words: "carry", movement: "carry" },
		{ words: "carrying", movement: "carry" },
		{ words: "core", movement: "core" },
		{ words: "ab", movement: "core" },
		{ words: "abdominal", movement: "core" },
		{ words: "trunk", movement: "core" },
		{ words: "power", movement: "power" },
		{ words: "explosive", movement: "power" },
		{ words: "olympic", movement: "power" },
		{ words: "plyometric", movement: "power" },
		{ words: "plyo", movement: "power" },
		{ words: "mobility", movement: "mobility" },
		{ words: "stretch", movement: "mobility" },
		{ words: "stretching", movement: "mobility" },
		{ words: "flexibility", movement: "mobility" },
		{ words: "cardio", movement: "cardio" },
		{ words: "conditioning", movement: "cardio" },
	]

	item_vocab : List({ words : Str, item : Str })
	item_vocab = [
		{ words: "pull up bar", item: "pull_up_bar" },
		{ words: "pullup bar", item: "pull_up_bar" },
		{ words: "chin up bar", item: "pull_up_bar" },
		{ words: "ez curl bar", item: "ez_bar" },
		{ words: "resistance band", item: "band" },
		{ words: "cable machine", item: "cable" },
		{ words: "smith machine", item: "smith_machine" },
		{ words: "suspension trainer", item: "suspension_trainer" },
		{ words: "stability ball", item: "stability_ball" },
		{ words: "swiss ball", item: "stability_ball" },
		{ words: "exercise ball", item: "stability_ball" },
		{ words: "medicine ball", item: "medicine_ball" },
		{ words: "med ball", item: "medicine_ball" },
		{ words: "weight plate", item: "plate" },
		{ words: "parallel bar", item: "parallel_bars" },
		{ words: "dip bar", item: "parallel_bars" },
		{ words: "dip station", item: "parallel_bars" },
		{ words: "foam roller", item: "foam_roller" },
		{ words: "wrist roller", item: "wrist_roller" },
		{ words: "trap bar", item: "trap_bar" },
		{ words: "hex bar", item: "trap_bar" },
		{ words: "ez bar", item: "ez_bar" },
		{ words: "jump rope", item: "rope" },
		{ words: "dumbbell", item: "dumbbell" },
		{ words: "barbell", item: "barbell" },
		{ words: "kettlebell", item: "kettlebell" },
		{ words: "band", item: "band" },
		{ words: "cable", item: "cable" },
		{ words: "machine", item: "machine" },
		{ words: "landmine", item: "landmine" },
		{ words: "bench", item: "bench" },
		{ words: "box", item: "bench" },
		{ words: "step", item: "bench" },
		{ words: "suspension", item: "suspension_trainer" },
		{ words: "trx", item: "suspension_trainer" },
		{ words: "plate", item: "plate" },
		{ words: "rope", item: "rope" },
		{ words: "sled", item: "sled" },
		{ words: "slider", item: "slider" },
		{ words: "bike", item: "bike" },
		{ words: "pool", item: "pool" },
		{ words: "towel", item: "towel" },
		{ words: "backpack", item: "backpack" },
	]

	no_equipment_words : List(Str)
	no_equipment_words = ["no equipment", "without equipment", "equipment free", "no gear", "no weight", "without weight", "bodyweight", "body weight"]

	one_side_words : List(Str)
	one_side_words = ["one side", "one sided", "unilateral"]

	# the words of grammar an ask is read past; a word that says something
	# of the athlete ("easy", "home", "beginner") is not one of them, so it is
	# named among the words not read
	filler : List(Str)
	filler = ["a", "also", "am", "an", "and", "any", "are", "at", "can", "day", "do", "exercise", "for", "give", "i", "in", "is", "it", "just", "me", "movement", "my", "of", "on", "or", "please", "really", "show", "so", "some", "something", "that", "the", "to", "too", "using", "very", "want", "what", "with", "work", "workout"]

	# Words that say what not to do, and words of pain. Free words cannot
	# say for certain what such a word leaves out or which exercises a hurt
	# allows, so an ask holding one is refused, never guessed at: what to
	# leave out goes in `without`, and a hurt is the coach's to weigh. A
	# vocabulary phrase ("no equipment") or a run of words a catalogue name
	# holds ("no overhead press") is read as itself first.
	negators : List(Str)
	negators = ["no", "not", "without", "except", "avoid", "nothing", "never", "dont", "skip", "skipping", "exclude", "minus", "but", "instead", "other", "cant", "cannot", "couldnt", "wont", "shouldnt", "unable"]

	pain_words : List(Str)
	pain_words = ["hurt", "hurting", "pain", "painful", "sore", "injured", "injury", "injure", "ache", "aching", "achy", "tweaked", "tweak", "strained", "strain", "sprained", "sprain", "tender", "killing", "bothering", "bother", "bad", "stiff", "inflamed", "swollen", "pulled", "torn", "tear", "kill", "surgery", "broken", "fracture", "fractured", "herniated", "arthritis", "pregnant", "pregnancy", "postpartum"]

	# the most words of an ask that are read; the rest are named as not read
	read_at_most : U64
	read_at_most = 40

	# the longest run of words a name phrase is read over; no catalogue name
	# is longer
	name_run_at_most : U64
	name_run_at_most = 9

	# The token stream an ask is read from: each folded word with the index
	# of the athlete's word it came from, so a reading names their words. A
	# word with no letter or digit folding keeps ("приседания", "&") is one
	# token with no folded text.
	Token : { f : Str, src : U64 }

	tokens : List(Str) -> List(Token)
	tokens = |raw| List.join(
		List.map_with_index(
			raw,
			|w, i| match fold(w) {
				[] => [{ f: "", src: i }]
				fs => List.map(fs, |f| { f, src: i })
			},
		),
	)

	# the athlete's words a run of tokens came from, joined by spaces
	source_words : List(Str), List(Token) -> Str
	source_words = |raw, run|
		match (List.first(run), List.last(run)) {
			(Ok(a), Ok(b)) => Str.join_with(List.sublist(raw, { start: a.src, len: b.src - a.src + 1 }), " ")
			_ => ""
		}

	vocab_phrases : List({ p : List(Str), reading : Reading })
	vocab_phrases = List.join([
		List.map(no_equipment_words, |w| { p: fold(w), reading: NoEquipment }),
		List.map(one_side_words, |w| { p: fold(w), reading: OneSide }),
		List.map(item_vocab, |v| { p: fold(v.words), reading: Item(v.item) }),
		List.map(muscle_words, |v| { p: fold(v.words), reading: Muscles(v.muscles) }),
		List.map(movement_words, |v| { p: fold(v.words), reading: Movement(v.movement) }),
	])

	# the longest vocabulary phrase the tokens start with: its length and
	# its reading, or 0 when none does
	vocab_at : List(Str) -> { len : U64, reading : Reading }
	vocab_at = |fs|
		List.fold(
			vocab_phrases,
			{ len: 0, reading: Unread },
			|best, ph| {
				n = List.len(ph.p)
				if (n > best.len and List.take_first(fs, n) == ph.p) { len: n, reading: ph.reading } else best
			},
		)

	# the longest run of tokens from the start that some name holds, at
	# least one and at most name_run_at_most; 0 when no name holds the first
	name_run : List(List(Str)), List(Str) -> U64
	name_run = |names, fs|
		Iter.fold(
			(1.U64..=List.len(fs).min(name_run_at_most)).iter(),
			0,
			|best, n| if (List.any(names, |nm| name_holds(nm, List.take_first(fs, n)))) n else best,
		)

	# How an ask's words are read, left to right, the first read_at_most of
	# them: at each word the longer of a vocabulary phrase and a run of words
	# a catalogue name holds, the vocabulary on a tie ("bench press" is a
	# name, "bench" a thing); else a word that says what not to do, or one of
	# pain; else a word of grammar; else a single word a name holds; else the
	# word is not read.
	read : List(List(Str)), Str -> List(Read)
	read = |names, ask| {
		# the athlete's words, the punctuation around each left out
		all = List.keep_if(List.map(Str.split_on(Str.trim(ask), " "), unpunctuated), |w| w != "")
		raw = List.take_first(all, read_at_most)
		walked = walk(names, raw, tokens(raw), [])
		cut = List.drop_first(all, read_at_most)
		if (List.is_empty(cut)) walked else List.append(walked, { words: Str.join_with(cut, " "), reading: Unread })
	}

	# how many of the first elements hold
	lead : List(a), (a -> Bool) -> U64
	lead = |xs, p|
		match xs {
			[x, .. as rest] if p(x) => 1 + lead(rest, p)
			_ => 0
		}

	unpunctuated : Str -> Str
	unpunctuated = |w| {
		marks = [',', '.', '!', '?', ';', ':', '"', '(', ')']
		bs = Str.to_utf8(w)
		kept = List.drop_last(bs, lead(List.fold(bs, [], |acc, b| List.prepend(acc, b)), |b| List.contains(marks, b)))
		Str.from_utf8_lossy(List.drop_first(kept, lead(kept, |b| List.contains(marks, b))))
	}

	# one reading at the start of the tokens: its length in tokens and its
	# reading
	unit : List(List(Str)), List(Token) -> { len : U64, reading : Reading }
	unit = |names, ts| {
		fs = List.map(ts, |x| x.f)
		first = (List.first(fs)) ?? ""
		here = vocab_at(fs)
		n = if (first == "") 0 else name_run(names, fs)
		if first == "" {
			{ len: 1, reading: Unread }
		} else if n >= 2 and n > here.len {
			{ len: n, reading: Name(List.take_first(fs, n)) }
		} else if here.len > 0 {
			here
		} else if List.contains(negators, first) {
			{ len: 1, reading: Negation }
		} else if List.any(pain_words, |p| DemoNames.key(p) == first) {
			{ len: 1, reading: Pain }
		} else if List.contains(filler, first) {
			{ len: 1, reading: Filler }
		} else if n > 0 {
			{ len: n, reading: Name(List.take_first(fs, n)) }
		} else {
			{ len: 1, reading: Unread }
		}
	}

	walk : List(List(Str)), List(Str), List(Token), List(Read) -> List(Read)
	walk = |names, raw, ts, acc|
		match ts {
			[] => acc
			[_, ..] => {
				step = unit(names, ts)
				shown = source_words(raw, List.take_first(ts, step.len))
				# a word folding splits ("pull-ups") may read twice the same way
				merged =
					match List.last(acc) {
						Ok(prev) if prev.words == shown and prev.reading == step.reading => acc
						_ => List.append(acc, { words: shown, reading: step.reading })
					}
				walk(names, raw, List.drop_first(ts, step.len), merged)
			}
		}

	# Why an ask is not searched: a word of pain or a word that says what
	# not to do, the first of each as written, pain first; or nothing.
	refused : List(Read) -> [Searchable, PainIn(Str), NegationIn(Str)]
	refused = |reads|
		match List.find_first(reads, |r| r.reading == Pain) {
			Ok(r) => PainIn(r.words)
			Err(_) =>
				match List.find_first(reads, |r| r.reading == Negation) {
					Ok(r) => NegationIn(r.words)
					Err(_) => Searchable
				}
		}

	# What one `without` value leaves out: the words read as one movement,
	# one muscle or body part, one thing, or a run a name holds, words of
	# grammar around them allowed; anything else is not read.
	without_reading : List(List(Str)), Str -> Try(Read, [NotRead])
	without_reading = |names, value| {
		meant = List.keep_if(read(names, value), |r| r.reading != Filler)
		match meant {
			[r] =>
				match r.reading {
					Movement(_) | Muscles(_) | Item(_) | Name(_) => Ok(r)
					_ => Err(NotRead)
				}
			_ => Err(NotRead)
		}
	}

	# Every exercise with its folded name and what is read of it, worked
	# out once for every search.
	Facts : { entry : ExerciseCatalog.Entry, ws : List(Str), movements : List(Str), needs : Needs, one_side : Bool }

	library : List(Facts)
	library = List.map(ExerciseCatalog.entries, |e| { entry: e, ws: fold(e.name), movements: movements(e), needs: needs(e), one_side: one_side(e) })

	names_all : List(List(Str))
	names_all = List.map(library, |x| x.ws)

	# ── the search ───────────────────────────────────────────────────────
	# The exercises an ask finds, in the catalogue's order. Words of one
	# kind widen (pull or push; dumbbells or a band), words of different
	# kinds narrow (a pull with dumbbells), and every name phrase must stand
	# in the name. Each `without` value leaves out what it reads as, and
	# every exercise whose name holds its words, in an -ing form too ("squats"
	# leaves out a pistol squat filed under lunge, "jumps" a jumping jack).
	# An ask with no word read and nothing left out finds nothing. When
	# movements are asked, the exercises that are only those movements come
	# before the ones that combine one with another, each group in catalogue
	# order. The reads come back with the matches, so a caller refuses an
	# ask `refused` names before showing any.
	search : Str, List(Read) -> Found
	search = |ask, out| {
		reads = read(names_all, ask)
		asked_moves = List.join(List.map(reads, |r| moves_of(r.reading)))
		asked_muscles = List.join(List.map(reads, |r| muscles_of(r.reading)))
		asked_items = List.join(List.map(reads, |r| items_of(r.reading)))
		asked_names = List.join(List.map(reads, |r| names_of(r)))
		out_moves = List.join(List.map(out, |r| moves_of(r.reading)))
		out_muscles = List.join(List.map(out, |r| muscles_of(r.reading)))
		out_items = List.join(List.map(out, |r| items_of(r.reading)))
		out_names = List.map(out, |r| { p: List.keep_if(fold(r.words), |w| !(List.contains(filler, w))), words: r.words })
		no_equipment = List.any(reads, |r| r.reading == NoEquipment)
		wants_one_side = List.any(reads, |r| r.reading == OneSide)
		anything = !(List.is_empty(asked_moves) and List.is_empty(asked_muscles) and List.is_empty(asked_items) and List.is_empty(asked_names)) or no_equipment or wants_one_side or !(List.is_empty(out))
		works = |e, ms| List.keep_if(e.muscles, |m| m.share >= works_at and List.contains(ms, m.name))
		found = if (!anything) [] else List.join(
			List.map(
				library,
				|x| {
					e = x.entry
					ws = x.ws
					mv = x.movements
					nd = x.needs
					side = x.one_side
					moved = List.keep_if(asked_moves, |m| List.contains(mv, m))
					worked = works(e, asked_muscles)
					used = List.keep_if(asked_items, |i| needs_item(nd, i))
					bare = no_equipment and needs_only(nd, household)
					named = List.all(asked_names, |n| name_holds(ws, n.p))
					kept_out =
						!(List.any(out_moves, |m| List.contains(mv, m)))
							and List.is_empty(works(e, out_muscles))
							and (List.is_empty(out_items) or (nd.known and !(List.any(nd.all_of, |g| List.all(g, |i| List.contains(out_items, i))))))
							and !(List.any(out_names, |n| name_holds_any_form(ws, n.p)))
					ok =
						(List.is_empty(asked_moves) or !(List.is_empty(moved)))
							and (List.is_empty(asked_muscles) or !(List.is_empty(worked)))
							and ((List.is_empty(asked_items) and !no_equipment) or !(List.is_empty(used)) or bare)
							and kept_out
							and named
							and (!wants_one_side or side)
					if !ok {
						[]
					} else {
						by = List.join(
							List.map(
								reads,
								|r|
									match r.reading {
										Movement(m) => if (List.contains(moved, m)) [r.words] else []
										Muscles(ms) => if (List.any(worked, |w| List.contains(ms, w.name))) [r.words] else []
										Item(i) => if (List.contains(used, i)) [r.words] else []
										NoEquipment => if (bare) [r.words] else []
										OneSide => [r.words]
										Name(_) => [r.words]
										_ => []
									},
							),
						)
						reasons = List.join([
							List.map(moved, |m| movement_reason(m)),
							if (List.is_empty(worked)) [] else [works_reason(List.map(worked, |w| w.name))],
							List.map(used, |i| needs_reason(i)),
							if (bare) [bare_reason(nd)] else [],
							if (wants_one_side) [one_side_reason] else [],
							List.map(asked_names, |n| name_reason(n.words)),
							List.map(out_moves, |m| not_movement_reason(m)),
							if (List.is_empty(out_muscles)) [] else [not_works_reason(out_muscles)],
							List.map(out_items, |i| without_reason(i)),
							List.map(out_names, |n| not_name_reason(n.words)),
						])
						[{ entry: e, movements: mv, needs: nd, one_side: side, matched_by: by, reasons, only_asked: List.is_empty(asked_moves) or List.all(mv, |m| List.contains(asked_moves, m)) }]
					}
				},
			),
		)
		ordered = List.concat(List.keep_if(found, |m| m.only_asked), List.keep_if(found, |m| !m.only_asked))
		{ reads, matches: List.map(ordered, |m| { entry: m.entry, movements: m.movements, needs: m.needs, one_side: m.one_side, matched_by: m.matched_by, reasons: m.reasons }) }
	}

	moves_of : Reading -> List(Str)
	moves_of = |r|
		match r {
			Movement(m) => [m]
			_ => []
		}

	muscles_of : Reading -> List(Str)
	muscles_of = |r|
		match r {
			Muscles(ms) => ms
			_ => []
		}

	items_of : Reading -> List(Str)
	items_of = |r|
		match r {
			Item(i) => [i]
			_ => []
		}

	names_of : Read -> List({ p : List(Str), words : Str })
	names_of = |r|
		match r.reading {
			Name(p) => [{ p, words: r.words }]
			_ => []
		}

	# whether a name holds the phrase, a one-word phrase in its -ing form too
	# ("no jumps" leaves out a jumping jack, "no rows" a rowing machine)
	name_holds_any_form : List(Str), List(Str) -> Bool
	name_holds_any_form = |ws, p|
		name_holds(ws, p)
			or (
				match p {
					[w] => List.any(ws, |x| x == "${w}ing" or x == "${Str.drop_suffix(w, "e")}ing")
					_ => Bool.False
				}
			)

	# whether an exercise can be done with the thing: it needs it, has it
	# as an alternative, or can take it as an optional weight
	needs_item : Needs, Str -> Bool
	needs_item = |nd, i| List.any(nd.all_of, |g| List.contains(g, i)) or List.contains(nd.optional, i)

	# whether an exercise needs nothing but things from `allowed`
	needs_only : Needs, List(Str) -> Bool
	needs_only = |nd, allowed| nd.known and List.all(nd.all_of, |g| List.any(g, |i| List.contains(allowed, i)))

	# ── the reasons, a closed set ────────────────────────────────────────
	movement_reason : Str -> Str
	movement_reason = |m| "a ${m} movement"

	works_reason : List(Str) -> Str
	works_reason = |ms| "works the ${Str.join_with(ms, ", ")}"

	needs_reason : Str -> Str
	needs_reason = |i| "done with ${item_words(i)}"

	bare_reason : Needs -> Str
	bare_reason = |nd|
		if (List.is_empty(nd.all_of)) "needs no equipment" else "needs only ${Str.join_with(List.map(nd.all_of, |g| Str.join_with(List.map(g, item_words), " or ")), " and ")}"

	without_reason : Str -> Str
	without_reason = |i| "needs no ${Str.drop_prefix(Str.drop_prefix(item_words(i), "a "), "an ")}"

	not_movement_reason : Str -> Str
	not_movement_reason = |m| "not a ${m} movement"

	not_works_reason : List(Str) -> Str
	not_works_reason = |ms| "does not work the ${Str.join_with(ms, ", ")}"

	not_name_reason : Str -> Str
	not_name_reason = |w| "its name does not hold \"${w}\""

	one_side_reason : Str
	one_side_reason = "works one side at a time"

	name_reason : Str -> Str
	name_reason = |w| "its name holds \"${w}\""

	# what an exercise needs in words: "nothing", "not known", or each thing
	# joined, alternatives by "or", with an optional weight after a semicolon
	needs_words : Needs -> Str
	needs_words = |nd|
		if !nd.known {
			"not known"
		} else {
			base = if (List.is_empty(nd.all_of)) "nothing" else Str.join_with(List.map(nd.all_of, |g| Str.join_with(List.map(g, item_words), " or ")), " and ")
			if (List.is_empty(nd.optional)) base else "${base}; ${Str.join_with(List.map(nd.optional, item_words), " or ")} optional"
		}

	# The catalogue exercise a logged name is, by the first of these that
	# finds one:
	# - stride's table of names (DemoNames.rows);
	# - the exercise whose own name it is, spelling folded;
	# - nothing, for a name no movement of the library is surely
	#   (DemoNames.unsure);
	# - the one exercise written with the same words in another order;
	# - the one exercise that is the name with its weight said (weighted).
	# The engine's search and the window's lifts page read a logged lift by
	# this rule.
	catalogue_id : Str -> Try(Str, [NotInCatalogue])
	catalogue_id = |lift| {
		ws = DemoNames.words(lift)
		k = Str.join_with(ws, "")
		own = List.find_first(folded, |e| e.key == k)
		match DemoNames.exercise_for(lift) {
			Ok(id) => Ok(id)
			Err(_) =>
				if (own.is_ok()) own.map_ok(|e| e.id).map_err(|_| NotInCatalogue)
				else if (DemoNames.is_unsure(lift)) Err(NotInCatalogue)
				else match lone(List.keep_if(folded, |e| same_words(e.ws, ws))) {
					Ok(id) => Ok(id)
					Err(_) => weighted(ws)
				}
		}
	}

	# The library's closest movement to a logged lift it holds no exercise
	# for: the exercise, its own name, and what the athlete's lift does that
	# it does not (DemoNames.closest_rows). A name catalogue_id finds has
	# none, since its own exercise is the movement; so has a name the hand
	# list does not hold, whatever its words.
	Closest : { id : Str, name : Str, differs : Str }

	closest : Str -> Try(Closest, [NoClosest])
	closest = |lift|
		if catalogue_id(lift).is_ok() {
			Err(NoClosest)
		} else {
			r = DemoNames.closest_for(lift)?
			match List.find_first(ExerciseCatalog.entries, |e| e.id == r.exercise) {
				Ok(e) => Ok({ id: e.id, name: e.name, differs: r.differs })
				Err(_) => Err(NoClosest)
			}
		}

	# The exercise a name that says no weight is, where one alone is that name
	# with a barbell, a dumbbell or a kettlebell added: "Gorilla Row" is
	# "Kettlebell Gorilla Row". It takes two words, since a lone one
	# ("Kickback") names more than one movement, and no second exercise with
	# any other equipment under those words. A push-up or a push press is not
	# looked for, since most push-ups hold nothing.
	weighted : List(Str) -> Try(Str, [NotInCatalogue])
	weighted = |ws| {
		bare = |xs| List.keep_if(xs, |w| !(List.contains(weights, w) or List.contains(machines, w)))
		fits = List.keep_if(folded, |e| same_words(bare(e.ws), ws))
		if (List.len(ws) < 2 or List.len(bare(ws)) != List.len(ws) or List.contains(ws, "push") or !(List.all(fits, |e| List.any(e.ws, |w| List.contains(weights, w))))) Err(NotInCatalogue) else lone(fits)
	}

	# the exercise found, where it is the only one
	lone : List({ id : Str, key : Str, ws : List(Str) }) -> Try(Str, [NotInCatalogue])
	lone = |found|
		match found {
			[e] => Ok(e.id)
			_ => Err(NotInCatalogue)
		}

	# every exercise with its name folded, worked out when stride is built
	folded : List({ id : Str, key : Str, ws : List(Str) })
	folded = List.map(ExerciseCatalog.entries, |e| { id: e.id, key: DemoNames.key(e.name), ws: DemoNames.words(e.name) })

	# what a lifter holds and may leave out of a name, and the equipment
	# that makes another movement of the same words
	weights : List(Str)
	weights = ["barbell", "dumbbell", "kettlebell"]

	machines : List(Str)
	machines = ["band", "backpack", "bodyweight", "cable", "ez", "bar", "landmine", "lever", "machine", "plate", "smith", "suspension", "towel"]

	# the same words, each as often, in any order
	same_words : List(Str), List(Str) -> Bool
	same_words = |a, b| List.len(a) == List.len(b) and List.all(a, |w| List.count_if(a, |x| x == w) == List.count_if(b, |x| x == w))

	# how a reading is named in the payload
	read_kind : Reading -> Str
	read_kind = |r|
		match r {
			Movement(_) => "movement"
			Muscles(_) => "muscle"
			Item(_) => "equipment"
			NoEquipment => "no_equipment"
			OneSide => "one_side"
			Name(_) => "name"
			Negation => "negation"
			Pain => "pain"
			Filler => "filler"
			Unread => "unread"
		}

	# what a reading stands for: the movement, the muscles, the thing, the
	# folded name words, or nothing
	read_means : Reading -> List(Str)
	read_means = |r|
		match r {
			Movement(m) => [m]
			Muscles(ms) => ms
			Item(i) => [i]
			Name(p) => [Str.join_with(p, " ")]
			NoEquipment => []
			OneSide => []
			Pain => []
			Negation => []
			Filler => []
			Unread => []
		}
}

# ── folding ──────────────────────────────────────────────────────────────
expect ExerciseWords.fold("Pull-Ups") == ["pull", "up"] and ExerciseWords.fold("World’s Greatest Stretch") == ["world", "greatest", "stretch"]
expect ExerciseWords.fold("DB Rows") == ["dumbbell", "row"] and ExerciseWords.fold("Captain's Chair") == ["captain", "chair"]
expect ExerciseWords.name_holds(["push", "up"], ["pushup"]) and !(ExerciseWords.name_holds(["push", "up"], ["pull"]))
expect !(ExerciseWords.holds(["suspension", "shoulder", "scarecrow"], ["row"]))

# ── movements ────────────────────────────────────────────────────────────
expect {
	of = |id| (List.find_first(ExerciseCatalog.entries, |e| e.id == id)).map_ok(ExerciseWords.movements).ok_or(["missing"])
	of("barbell-bent-over-row") == ["pull"]
		and of("barbell-thruster") == ["push", "squat"]
		and of("kettlebell-swing") == ["hinge"]
		and of("cable-pull-through") == ["hinge"]
		and of("snatch-pull") == ["power"]
		and of("dumbbell-curl") == []
		and of("kettlebell-turkish-get-up") == ["core"]
		and of("machine-45-degree-single-leg-press") == ["squat", "lunge"]
		and of("neck-curl") == []
}

# no exercise under pull is a curl, a shrug, a pullover, a hang, or a pull
# of another movement (a pull-through, a snatch pull, a swimming drill)
expect {
	pulls = List.keep_if(ExerciseCatalog.entries, |e| List.contains(ExerciseWords.movements(e), "pull"))
	words = ["curl", "shrug", "pullover", "hang", "through", "snatch", "swim", "sled", "upright"]
	List.len(pulls) == 76 and List.all(pulls, |e| !(List.any(words, |w| List.contains(ExerciseWords.fold(e.name), w))))
}

# every movement word's list is the size reviewed; a change to the rules or
# the catalogue that moves one fails here
expect {
	count = |m| List.count_if(ExerciseCatalog.entries, |e| List.contains(ExerciseWords.movements(e), m))
	List.map(ExerciseWords.movement_ids, count) == [76, 94, 42, 49, 55, 5, 60, 33, 43, 41]
}

# ── what an exercise needs ───────────────────────────────────────────────
expect {
	of = |id| (List.find_first(ExerciseCatalog.entries, |e| e.id == id)).map_ok(|e| ExerciseWords.needs_words(ExerciseWords.needs(e))).ok_or("missing")
	of("push-up") == "nothing"
		and of("front-squat") == "a barbell"
		and of("floor-press") == "a barbell or dumbbells"
		and of("seal-row") == "a bench or box and a barbell or dumbbells"
		and of("incline-treadmill-walk") == "a machine"
		and of("stability-ball-feet-elevated-push-up") == "a stability ball"
		and of("single-legged-romanian-deadlifts") == "nothing; dumbbells optional"
		and of("hamstring-curl") == "not known"
		and of("seated-leg-curl") == "a machine"
		and of("band-assisted-pull-up") == "a resistance band and a pull-up bar"
		and of("weighted-pull-ups") == "a pull-up bar and dumbbells or a kettlebell or a weight plate"
		and of("spider-curl") == "dumbbells or an EZ bar and a bench or box"
}

# the exercises whose needs are not known are the reviewed few
expect List.map(List.keep_if(ExerciseCatalog.entries, |e| !(ExerciseWords.needs(e)).known), |e| e.id) == ["hamstring-curl", "seated-calf-raise", "anti-gravity-press"]

expect {
	side = |id| (List.find_first(ExerciseCatalog.entries, |e| e.id == id)).map_ok(ExerciseWords.one_side).ok_or(Bool.False)
	side("dumbbell-single-arm-row") and side("forward-lunge") and side("bulgarian-split-squat") and !(side("barbell-squat")) and !(side("push-up"))
}

# ── reading an ask ───────────────────────────────────────────────────────
expect {
	kinds = |ask| List.map(ExerciseWords.read(ExerciseWords.names_all, ask), |r| "${r.words}=${ExerciseWords.read_kind(r.reading)}")
	kinds("some exercise for pulls") == ["some=filler", "exercise=filler", "for=filler", "pulls=movement"]
		and kinds("pull with dumbbells") == ["pull=movement", "with=filler", "dumbbells=equipment"]
		and kinds("no equipment") == ["no equipment=no_equipment"]
		and kinds("Bulgarian split squat") == ["Bulgarian split squat=name"]
		and kinds("easy pulls at home") == ["easy=unread", "pulls=movement", "at=filler", "home=unread"]
		and kinds("lower back") == ["lower back=muscle"]
		and kinds("pushups") == ["pushups=name"]
		and kinds("bench press") == ["bench press=name"]
		and kinds("knee raise") == ["knee raise=name"]
		and kinds("приседания 💪 &") == ["приседания=unread", "💪=unread", "&=unread"]
}

# a word that says what not to do and a word of pain are read as such,
# unless a vocabulary phrase or a name holds them, and `refused` names the
# first, pain first
expect {
	kinds = |ask| List.map(ExerciseWords.read(ExerciseWords.names_all, ask), |r| "${r.words}=${ExerciseWords.read_kind(r.reading)}")
	refused = |ask| ExerciseWords.refused(ExerciseWords.read(ExerciseWords.names_all, ask))
	kinds("legs but no squats") == ["legs=muscle", "but=negation", "no=negation", "squats=movement"]
		and kinds("my knee hurts") == ["my=filler", "knee=name", "hurts=pain"]
		and kinds("Power Clean - no overhead press") == ["Power Clean=name", "-=unread", "no overhead press=name"]
		and kinds("without equipment") == ["without equipment=no_equipment"]
		and refused("no pain, chest day") == PainIn("pain")
		and refused("legs but no squats") == NegationIn("but")
		and List.all(["legs but squats", "legs instead of squats", "skip squats, legs", "skipping lunges", "legs other than squats"], |a| refused(a) != Searchable)
		and refused("pull with dumbbells") == Searchable
}

# every word that says what not to do and every word of pain is refused
# alone and inside an ask
expect List.all(ExerciseWords.negators, |w| ExerciseWords.refused(ExerciseWords.read(ExerciseWords.names_all, "legs ${w} squats")) == NegationIn(w))
expect List.all(ExerciseWords.pain_words, |w| ExerciseWords.refused(ExerciseWords.read(ExerciseWords.names_all, "legs, my knee is ${w}")) == PainIn(w))

# a without value is one movement, muscle, thing or name, grammar around it
# allowed; anything else is not read
expect {
	kind = |v| (ExerciseWords.without_reading(ExerciseWords.names_all, v)).map_ok(|r| ExerciseWords.read_kind(r.reading))
	kind("squats") == Ok("movement") and kind("the lower back") == Ok("muscle") and kind("a barbell") == Ok("equipment") and kind("jumping") == Ok("name")
		and kind("easy") == Err(NotRead) and kind("no squats") == Err(NotRead) and kind("squats lunges") == Err(NotRead) and kind("") == Err(NotRead)
}

# an ask past read_at_most words is read to there and the rest named as
# not read, in one piece
expect {
	long = Str.join_with(List.repeat("pull", 45), " ")
	rs = ExerciseWords.read(ExerciseWords.names_all, long)
	List.len(rs) == 2 and (List.last(rs)).map_ok(|r| r.reading == Unread and r.words == Str.join_with(List.repeat("pull", 5), " ")).ok_or(Bool.False)
}

# ── the search ───────────────────────────────────────────────────────────
expect {
	f = ExerciseWords.search("some exercise for pulls with dumbbells", [])
	List.len(f.matches) > 0
		and List.all(f.matches, |m| List.contains(m.movements, "pull") and ExerciseWords.needs_item(m.needs, "dumbbell"))
		and List.all(f.matches, |m| m.matched_by == ["pulls", "dumbbells"] and m.reasons == ["a pull movement", "done with dumbbells"])
}

# words of one kind widen, of different kinds narrow, and an ask with
# nothing read finds nothing
expect {
	n = |ask| List.len((ExerciseWords.search(ask, [])).matches)
	n("pull") == 76 and n("pull push") == 76 + 94 and n("pull with dumbbells") < n("pull") and n("some easy thing") == 0
}

# the exercises that are only the movement asked come first
expect match List.first((ExerciseWords.search("push", [])).matches) {
	Ok(m) => m.movements == ["push"]
	Err(_) => Bool.False
}

# "no equipment" finds what needs nothing or only what a home holds, and
# says which
expect {
	f = ExerciseWords.search("pull no equipment", [])
	List.map(f.matches, |m| m.entry.id) == ["backpack-row", "towel-doorframe-row"] and List.map(f.matches, |m| m.reasons) == [["a pull movement", "needs only a backpack"], ["a pull movement", "needs only a towel"]]
}

# a whole name wins over a thing it holds: a bench press is no military
# press that happens to need a bench
expect List.all((ExerciseWords.search("bench press", [])).matches, |m| ExerciseWords.name_holds(ExerciseWords.fold(m.entry.name), ["bench", "press"]))

# a without value leaves out every exercise whose name holds it, in any
# form, whatever else it reads as: "squats" leaves out a pistol squat filed
# under lunge, "jumps" a jumping jack; and its reasons say so
expect {
	clean = |ask, v, w| {
		out = (ExerciseWords.without_reading(ExerciseWords.names_all, v)).map_ok(|r| [r]) ?? []
		f = ExerciseWords.search(ask, out)
		!(List.is_empty(out)) and !(List.is_empty(f.matches)) and List.all(f.matches, |m| !(List.any(ExerciseWords.fold(m.entry.name), |x| x == w or x == "${w}ing" or x == "${Str.drop_suffix(w, "e")}ing")))
	}
	clean("legs", "squats", "squat")
		and clean("legs", "lunges", "lunge")
		and clean("back", "rows", "row")
		and clean("core", "jumps", "jump")
		and clean("chest", "presses", "press")
		and clean("hinge", "deadlifts", "deadlift")
		and List.all((ExerciseWords.search("legs", (ExerciseWords.without_reading(ExerciseWords.names_all, "squats")).map_ok(|r| [r]) ?? [])).matches, |m| List.contains(m.reasons, "not a squat movement") and List.contains(m.reasons, "its name does not hold \"squats\""))
}

# the reasons are a closed set, each pinned whole
expect ExerciseWords.movement_reason("pull") == "a pull movement"
expect ExerciseWords.works_reason(["Lats", "Upper Back"]) == "works the Lats, Upper Back"
expect ExerciseWords.needs_reason("dumbbell") == "done with dumbbells"
expect ExerciseWords.bare_reason(ExerciseWords.nothing) == "needs no equipment" and ExerciseWords.bare_reason(ExerciseWords.of(["towel"])) == "needs only a towel"
expect ExerciseWords.without_reason("bench") == "needs no bench or box"
expect ExerciseWords.one_side_reason == "works one side at a time"
expect ExerciseWords.name_reason("split squat") == "its name holds \"split squat\""
expect ExerciseWords.not_movement_reason("squat") == "not a squat movement"
expect ExerciseWords.not_works_reason(["Quads"]) == "does not work the Quads"
expect ExerciseWords.not_name_reason("pull ups") == "its name does not hold \"pull ups\""

# a logged name is its catalogue exercise through the name table, else by
# the exercise's own name in any spelling, else none
expect ExerciseWords.catalogue_id("Goblet Squat") == Ok("dumbbell-goblet-squat") and ExerciseWords.catalogue_id("arnold presses") == Ok("arnold-press") and ExerciseWords.catalogue_id("Dumbbell Row") == Err(NotInCatalogue)

# the same words in another order are one lift, and a weight left out of a
# name is found where one movement alone fits it
expect ExerciseWords.catalogue_id("Dumbbell Single Arm Overhead Press") == Ok("single-arm-dumbbell-overhead-press")
expect ExerciseWords.catalogue_id("Gorilla Row") == ExerciseWords.catalogue_id("Kettlebell Gorilla Row") and ExerciseWords.catalogue_id("Renegade Rows").is_ok()

# a lone word, a movement held in two ways and one a machine also makes find
# nothing
expect List.all(["Kickback", "Row", "Curl", "Floor Row", "Preacher Curl", "Bird Dog Row", "Close Grip Push Up", "Plyometric Push Up"], |n| ExerciseWords.catalogue_id(n) == Err(NotInCatalogue))

# a name no clip is surely the lift of finds nothing
expect ExerciseWords.catalogue_id("High Pull") == Err(NotInCatalogue) and ExerciseWords.catalogue_id("Overhead Squat") == Err(NotInCatalogue)

# every closest row names an exercise of the catalogue, and no name of the
# list is one the catalogue rule finds, so each gets its closest movement
expect List.all(DemoNames.closest_rows({}), |r| List.any(ExerciseCatalog.entries, |e| e.id == r.exercise) and ExerciseWords.catalogue_id(r.lift).is_err() and (ExerciseWords.closest(r.lift)).map_ok(|c| c.id) == Ok(r.exercise))

# a lift the rule finds has none, and so has a name the list does not
# hold, one that shares words with a row among them; a name the rule
# cannot read has the closest the list gives it, named by the catalogue's
# own name
expect ExerciseWords.closest("Goblet Squat") == Err(NoClosest) and (ExerciseWords.closest("High Pull")).map_ok(|c| c.id) == Ok("snatch-grip-high-pull") and List.all(["Elevated Plank Row", "Lateral Curl", "Wide Grip Press", "Dumbbell Iso Narrow Grip Row", "Supinated Dumbbell Curl"], |n| ExerciseWords.closest(n) == Err(NoClosest))
expect ExerciseWords.closest("Supinated Row") == Ok({ id: "underhand-barbell-row", name: "Underhand Barbell Row", differs: "shown with a barbell" })

# a name that says too little to be one movement finds none, by any rule,
# and no closest movement either
expect List.all(["Snatch", "Row", "Overhead Press", "Tricep Dip", "Bicycle", "Clean", "French Door", "Leg Lift", "Open Lateral Raise", "Scissors", "Single Arm Press", "Standing Chest Fly", "Table Top Lateral Leg Lift", "Wide Grip Overhead Press", "Wide Row"], |n| ExerciseWords.catalogue_id(n) == Err(NotInCatalogue) and ExerciseWords.closest(n) == Err(NoClosest))
