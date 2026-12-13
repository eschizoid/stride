# ── sport vocabulary (pure) ─────────────────────────────────────────
#
# One home for every "what kind of sport is this string" question. Seven separate
# policies (family filters, load-model class, pace routing for detection AND
# decoupling, whether speed may score a session, the pace-TSS exponent, whether the
# pace rung reads an erg, and where a session was recorded) each answer it their own
# way, so gathering them here does NOT make them uniform: only `families` is a table
# of rows, so adding a family or a synonym is editing one row. (Adding a `sports`
# spelling also needs a schema_version bump — see the note on `families` below. A
# `words` synonym does not: nothing stored reads it.) `class` reads a list literal,
# `speed_scored_types` the run, rowing and swim families' rows, `erg_paced` the
# rowing family's row, `setting` the virtual types and Strava's trainer flag, and
# `pace_routed` and `pace_tss_exponent` are name-substring predicates, so a
# pace-routed sport whose name lacks "run" or "swim" means editing the predicate
# rather than adding a row.
Sports :: [].{

	# Human words and the Strava sport_type spellings they mean. The ride family
	# holds NO e-bike types: analyze computes best_*_w for anything with a power
	# stream, so one motor-assisted ride would set the power-curve max at every
	# duration and drag the CP fit up permanently, and the family is also the
	# FTP DERIVATION POPULATION (activities.sport_family). Editing a row's
	# `sports` changes scoring, not just display: the generated column
	# activities.sport_family is computed from `sports` via sql_canonical_case,
	# and a database holds the expression it was created with, so the edit
	# needs a schema_version bump in Db.roc, whose migration adds the column
	# again with the new expression; historical ftp_used self-detects the
	# change on the next analyze. Editing `words` does not, since only `sports`
	# reaches the column.
	families : List({ words : List(Str), sports : List(Str) })
	families = [
		{ words: ["bike", "cycling", "ride", "rides"], sports: ["Ride", "VirtualRide", "GravelRide", "MountainBikeRide"] },
		{ words: ["run", "running", "runs"], sports: ["Run", "VirtualRun", "TrailRun"] },
		{ words: ["row", "rowing"], sports: ["Rowing", "VirtualRow"] },
		{ words: ["swim", "swimming"], sports: ["Swim", "OpenWaterSwim"] },
		{ words: ["walk", "walking", "hike", "hiking"], sports: ["Walk", "Hike"] },
		{ words: ["strength", "weights", "lifting"], sports: ["WeightTraining", "Workout"] },
	]

	# family("bike") -> the ride spellings; unknown words pass through as a
	# singleton so a literal sport_type keeps filtering exactly and a typo
	# produces the no-matches hint downstream rather than a wrong guess.
	family : Str -> List(Str)
	family = |word| {
		low = Str.with_ascii_lowercased(word)
		match List.first(List.keep_if(families, |f| List.contains(f.words, low))) {
			Ok(f) => f.sports
			Err(_) => [word]
		}
	}

	# Load-model class: strength-like sports rank the athlete's RPE above HR
	# (a strap lies about lifting); endurance ranks measured signals first.
	class : Str -> [Endurance, StrengthLike]
	class = |sport_type| if (List.contains(strength_like, sport_type)) StrengthLike else Endurance

	# the sport types `class` calls StrengthLike, as a list so SQL can be built
	# from it (the activity_intensity view's `polarized` column) rather than
	# copying it
	strength_like : List(Str)
	strength_like = ["WeightTraining", "Workout", "Crossfit", "HighIntensityIntervalTraining", "Yoga", "Pilates"]

	# the strength-like types that are never endurance work, whether or not
	# their sets were recorded: lifting, and the mobility practices
	never_polarized : List(Str)
	never_polarized = ["WeightTraining", "Yoga", "Pilates"]

	# Sports where speed IS the effort signal — runs and swims per ADR 0008.
	# LOAD-BEARING FOR TWO POLICIES: interval detection's pace routing AND
	# aerobic decoupling's pace arm. A meter-less RIDE must not fall through
	# to either: cycling speed varies with terrain, so run-tuned pace
	# parameters would invent work reps, and speed-over-HR would masquerade as
	# efficiency. Widening this widens both features at once.
	pace_routed : Str -> Bool
	pace_routed = |sport| {
		low = Str.with_ascii_lowercased(sport)
		Str.contains(low, "run") or Str.contains(low, "swim")
	}

	# Every Strava sport type ridden on a cycle: the ride family, and the
	# e-bike, velomobile and handcycle types that stay outside it so their
	# watts never join the family's FTP population.
	cycling_types : List(Str)
	cycling_types = List.concat(family("bike"), ["EBikeRide", "EMountainBikeRide", "Velomobile", "Handcycle"])

	# The sport types whose speed may stand for their effort: they score the
	# pace rung of the load ladder, split their intensity by speed when heart
	# rate cannot, and set the threshold speed both of those read. Running and
	# swimming have published pace scores (rTSS, sTSS), and an erg's split is
	# the stroke work the machine measures; Strava's Rowing type holds rows on
	# the water as well as on an erg, and its indoor flag is what tells them
	# apart. Every other type's speed depends on something besides the
	# athlete's effort: wind, grade, drafting and surface on a ride and a motor
	# on an e-bike, the ground on a walk or a hike, gravity and lifts on skis,
	# wind on a sail, the game in a ball sport, and a watch left running in a
	# strength session. Those score on power, then heart rate, then the
	# athlete's rating, then relative effort, and a type outside this list,
	# one Strava adds later included, does the same.
	speed_scored_types : List(Str)
	speed_scored_types = List.join([family("run"), family("row"), family("swim")])

	speed_scores : Str -> Bool
	speed_scores = |sport| List.contains(speed_scored_types, sport)

	# the SQL test for a sport type whose speed may set a threshold, the twin
	# of `speed_scores`; names are our own literals, so the splice is safe
	speed_scores_sql : Str -> Str
	speed_scores_sql = |col| "${col} IN (${Str.join_with(List.map(speed_scored_types, |s| "'${s}'"), ", ")})"

	expect speed_scored_types == ["Run", "VirtualRun", "TrailRun", "Rowing", "VirtualRow", "Swim", "OpenWaterSwim"]
	expect List.all(["Ride", "VirtualRide", "GravelRide", "MountainBikeRide", "EBikeRide", "EMountainBikeRide", "Velomobile", "Handcycle"], |s| List.contains(cycling_types, s))
	# every cycling and strength-like type is kept off speed, and so are the
	# foot, snow, water, ball and machine sports of Strava's list
	expect List.all(cycling_types, |s| !(speed_scores(s))) and List.all(strength_like, |s| !(speed_scores(s)))
	expect List.all(["Walk", "Hike", "AlpineSki", "BackcountrySki", "NordicSki", "Snowboard", "Snowshoe", "RollerSki", "IceSkate", "InlineSkate", "Skateboard", "Wheelchair", "Sail", "Windsurf", "Kitesurf", "Surfing", "Kayaking", "Canoeing", "StandUpPaddling", "Soccer", "Tennis", "Golf", "Pickleball", "Badminton", "Squash", "TableTennis", "Racquetball", "RockClimbing", "Elliptical", "StairStepper"], |s| !(speed_scores(s)))
	# a sport type no table names takes the safe ladder
	expect !(speed_scores("Hoverboarding")) and !(speed_scores("")) and !(speed_scores("run"))
	expect speed_scores_sql("a.sport_type") == "a.sport_type IN ('Run', 'VirtualRun', 'TrailRun', 'Rowing', 'VirtualRow', 'Swim', 'OpenWaterSwim')"

	# The sport types recorded on a machine by their name: Zwift's and the
	# other virtual worlds' rides, runs and rows.
	virtual_types : List(Str)
	virtual_types = ["VirtualRide", "VirtualRun", "VirtualRow"]

	# Where a session was recorded. Strava's activity list carries `trainer`,
	# "whether this activity was recorded on a training machine": a treadmill,
	# an erg, a trainer or an indoor bike. A virtual type is indoor by its
	# name whatever the flag says; the flag decides every other type; a
	# session listed without it is unknown, and each rule that reads the
	# setting says what it does with an unknown one.
	setting : Str, Try(Bool, [Missing]) -> [Indoor, Outdoor, Unknown]
	setting = |sport, trainer|
		if List.contains(virtual_types, sport) {
			Indoor
		} else {
			match trainer {
				Ok(True) => Indoor
				Ok(False) => Outdoor
				Err(_) => Unknown
			}
		}

	# the SQL twin of `setting` over a table alias holding `sport_type` and
	# `trainer`, as 'indoor', 'outdoor' or 'unknown'
	setting_sql : Str -> Str
	setting_sql = |a| "(CASE WHEN ${a}.sport_type IN (${Str.join_with(List.map(virtual_types, |s| "'${s}'"), ", ")}) OR ${a}.trainer IS 1 THEN 'indoor' WHEN ${a}.trainer IS 0 THEN 'outdoor' ELSE 'unknown' END)"

	# Whether a session's speed counts toward its sport type's speed numbers:
	# its speed bests, the threshold speed derived from them, the speed curve
	# and the critical speed fitted to it. A treadmill's belt, a trainer's
	# virtual road and a boat on wind and stream do not measure the speed the
	# type's other sessions measure. A Rowing session counts unless it was on
	# the water, since an erg's split is the machine's measure of stroke work.
	# A VirtualRun or a VirtualRow counts: every session of the type is on a
	# machine, so its population is machines alone. Every other type counts
	# unless it was indoors, so no indoor ride's virtual speed and no
	# treadmill run's belt speed reaches a speed number. A session whose flag
	# is unknown counts: the rule acts only on a flag Strava sent.
	speed_counts : Str, [Indoor, Outdoor, Unknown] -> Bool
	speed_counts = |sport, place|
		if (sport == "Rowing") place != Outdoor
		else if (sport == "VirtualRun" or sport == "VirtualRow") Bool.True
		else place != Indoor

	# A row on the water: Strava's Rowing type with a flag saying it was not
	# on a machine. Its speed follows wind, stream and boat as much as the
	# rower, so it has no threshold speed and no pace rung, and water is
	# flat, so its altitude is not graded. Its watts are read at the oarlock,
	# on another scale than an erg's flywheel, so its power forms a
	# population of its own. A Rowing session whose flag is unknown is
	# scored as an erg row.
	on_water : Str, [Indoor, Outdoor, Unknown] -> Bool
	on_water = |sport, place| sport == "Rowing" and place == Outdoor

	# the SQL twin of `on_water` over a table alias, 1 or 0, never NULL
	on_water_sql : Str -> Str
	on_water_sql = |a| "(${a}.sport_type = 'Rowing' AND ${a}.trainer IS 0)"

	expect setting("VirtualRide", Ok(Bool.False)) == Indoor and setting("VirtualRun", Err(Missing)) == Indoor and setting("VirtualRow", Err(Missing)) == Indoor
	expect setting("Run", Ok(Bool.True)) == Indoor and setting("Run", Ok(Bool.False)) == Outdoor and setting("Run", Err(Missing)) == Unknown
	# a treadmill run, an indoor ride and a virtual ride keep their speed out;
	# outdoor and unknown ones keep it in
	expect !(speed_counts("Run", Indoor)) and !(speed_counts("TrailRun", Indoor)) and speed_counts("Run", Outdoor) and speed_counts("Run", Unknown)
	expect !(speed_counts("Ride", Indoor)) and !(speed_counts("VirtualRide", setting("VirtualRide", Ok(Bool.False)))) and speed_counts("Ride", Outdoor) and speed_counts("Ride", Unknown)
	# an erg row and a virtual run or row count; a row on the water does not
	expect speed_counts("Rowing", Indoor) and speed_counts("Rowing", Unknown) and !(speed_counts("Rowing", Outdoor))
	expect speed_counts("VirtualRun", Indoor) and speed_counts("VirtualRow", Indoor)
	# only a Rowing session the flag puts outdoors is on the water
	expect on_water("Rowing", Outdoor) and !(on_water("Rowing", Indoor)) and !(on_water("Rowing", Unknown)) and !(on_water("VirtualRow", setting("VirtualRow", Ok(Bool.False)))) and !(on_water("Run", Outdoor))
	expect on_water_sql("a") == "(a.sport_type = 'Rowing' AND a.trainer IS 0)"
	expect setting_sql("b") == "(CASE WHEN b.sport_type IN ('VirtualRide', 'VirtualRun', 'VirtualRow') OR b.trainer IS 1 THEN 'indoor' WHEN b.trainer IS 0 THEN 'outdoor' ELSE 'unknown' END)"

	# the SQL twin of `speed_counts` over a table alias, 1 or 0, never NULL
	speed_counts_sql : Str -> Str
	speed_counts_sql = |a| "(CASE WHEN ${a}.sport_type = 'Rowing' THEN ${a}.trainer IS NOT 0 WHEN ${a}.sport_type IN ('VirtualRun', 'VirtualRow') THEN 1 ELSE NOT (${a}.sport_type IN (${Str.join_with(List.map(virtual_types, |s| "'${s}'"), ", ")}) OR ${a}.trainer IS 1) END)"

	# The power population of the rows on the water, named apart from the
	# rowing family's erg population: a population key, not a Strava sport
	# type, read aloud as "rowing on water".
	on_water_population : Str
	on_water_population = "RowingOnWater"

	# the power population a session belongs to, over a table alias holding
	# `sport_type`, `trainer` and `sport_family`: its family, or
	# `on_water_population` for a row on the water
	power_population_sql : Str -> Str
	power_population_sql = |a| "(CASE WHEN ${on_water_sql(a)} THEN '${on_water_population}' ELSE ${a}.sport_family END)"

	# The power population a word names: `on_water_population` in any case,
	# else the family head the word names (`family_head`).
	power_population : Str -> Str
	power_population = |word|
		if (Str.with_ascii_lowercased(word) == Str.with_ascii_lowercased(on_water_population)) on_water_population else family_head(word)

	# the sport family a power or speed population belongs to, the family it
	# is drawn, coloured and worded as: rows on the water are rowing, and
	# treadmill runs running
	population_family : Str -> Str
	population_family = |population| if (population == on_water_population) "Rowing" else if (population == indoor_run_population) "Run" else population

	expect population_family("RowingOnWater") == "Rowing" and population_family("IndoorRun") == "Run" and population_family("Ride") == "Ride"

	# A power or speed population in plain words: the rows on the water and
	# the treadmill runs by where they were recorded, every other population
	# by its family's name (`plain_name`).
	population_name : Str -> Str
	population_name = |population|
		if (population == on_water_population) "rowing on water"
		else if (population == indoor_run_population) "indoor running"
		else plain_name(population_family(population))

	expect population_name("IndoorRun") == "indoor running" and population_name("RowingOnWater") == "rowing on water" and population_name("Run") == "running"

	# a power population as the stored columns that select it: the family
	# column's value, and whether the rows are on the water (1) or not (0)
	population_columns : Str -> { family : Str, water : I64 }
	population_columns = |population|
		if (population == on_water_population) ({ family: "Rowing", water: 1 }) else { family: population, water: 0 }

	# A run on a treadmill: Strava's Run type with a flag saying it was
	# recorded on a machine. A belt's speed is the treadmill's or the
	# watch's estimate of it, with no air to push against, so it is never
	# the speed an outdoor run measures: its speed forms a population of its
	# own, with its own bests, curve and threshold speed, apart from the
	# outdoor runs' (`speed_counts` keeps it out of theirs). A VirtualRun is
	# a population of machines by its type already, and a TrailRun recorded
	# indoors stores no speed at all.
	indoor_run : Str, [Indoor, Outdoor, Unknown] -> Bool
	indoor_run = |sport, place| sport == "Run" and place == Indoor

	# the SQL twin of `indoor_run` over a table alias, 1 or 0, never NULL
	indoor_run_sql : Str -> Str
	indoor_run_sql = |a| "(${a}.sport_type = 'Run' AND ${a}.trainer IS 1)"

	# The speed population of the treadmill runs, named apart from the
	# outdoor runs': a population key, not a Strava sport type, read aloud as
	# "indoor running".
	indoor_run_population : Str
	indoor_run_population = "IndoorRun"

	# Whether a session stores speed bests: where its speed counts toward its
	# type's speed numbers, and a treadmill run, toward its own population's.
	speed_stored : Str, [Indoor, Outdoor, Unknown] -> Bool
	speed_stored = |sport, place| speed_counts(sport, place) or indoor_run(sport, place)

	# the SQL twin of `speed_stored` over a table alias, 1 or 0, never NULL
	speed_stored_sql : Str -> Str
	speed_stored_sql = |a| "(${speed_counts_sql(a)} OR ${indoor_run_sql(a)})"

	# The speed population a session belongs to, over a table alias holding
	# `sport_type` and `trainer`: its sport type, or `indoor_run_population`
	# for a treadmill run. Speed populations do not pool across a family.
	pace_population_sql : Str -> Str
	pace_population_sql = |a| "(CASE WHEN ${indoor_run_sql(a)} THEN '${indoor_run_population}' ELSE ${a}.sport_type END)"

	# The speed population a word names: `indoor_run_population` in any case,
	# else the word as typed, a sport type matched by its spelling.
	pace_population : Str -> Str
	pace_population = |word|
		if (Str.with_ascii_lowercased(word) == Str.with_ascii_lowercased(indoor_run_population)) indoor_run_population else word

	# a speed population at family level, as the stored columns that select
	# it: the family column's value, and whether the rows are treadmill runs
	# (1) or not (0)
	pace_columns : Str -> { family : Str, indoor : I64 }
	pace_columns = |word|
		if (pace_population(word) == indoor_run_population) ({ family: "Run", indoor: 1 }) else { family: family_head(word), indoor: 0 }

	# Where a speed population was recorded, as a payload names it: "indoor"
	# for the treadmill runs, "outdoor" for the runs they are kept apart from,
	# and "" for every population without that split.
	pace_place : Str -> Str
	pace_place = |population| {
		low = Str.with_ascii_lowercased(population)
		if (population == indoor_run_population) "indoor"
		else if (low == "run" or low == "running" or low == "runs") "outdoor"
		else ""
	}

	# The population across the split from `population`: the treadmill runs
	# for the runs, the runs for the treadmill runs, "" for every other.
	pace_counterpart : Str -> Str
	pace_counterpart = |population| {
		low = Str.with_ascii_lowercased(population)
		if (population == indoor_run_population) "Run"
		else if (low == "run" or low == "running" or low == "runs") indoor_run_population
		else ""
	}

	expect indoor_run("Run", Indoor) and !(indoor_run("Run", Outdoor)) and !(indoor_run("Run", Unknown)) and !(indoor_run("TrailRun", Indoor)) and !(indoor_run("VirtualRun", Indoor))
	expect indoor_run_sql("a") == "(a.sport_type = 'Run' AND a.trainer IS 1)"
	# a treadmill run stores its speed for its own population; a treadmill
	# trail run, an indoor ride and a row on the water store none
	expect speed_stored("Run", Indoor) and !(speed_counts("Run", Indoor)) and !(speed_stored("TrailRun", Indoor)) and !(speed_stored("Ride", Indoor)) and !(speed_stored("Rowing", Outdoor))
	expect speed_stored("Run", Outdoor) and speed_stored("Run", Unknown) and speed_stored("VirtualRun", Indoor) and speed_stored("Rowing", Indoor)
	expect pace_population_sql("a") == "(CASE WHEN (a.sport_type = 'Run' AND a.trainer IS 1) THEN 'IndoorRun' ELSE a.sport_type END)"
	expect pace_population("indoorrun") == "IndoorRun" and pace_population("Run") == "Run" and pace_population("trailrun") == "trailrun"
	expect pace_columns("IndoorRun") == { family: "Run", indoor: 1 } and pace_columns("running") == { family: "Run", indoor: 0 } and pace_columns("Swim") == { family: "Swim", indoor: 0 }
	expect pace_place("IndoorRun") == "indoor" and pace_place("Run") == "outdoor" and pace_place("run") == "outdoor" and pace_place("TrailRun") == "" and pace_place("VirtualRun") == "" and pace_place("Swim") == ""
	expect pace_counterpart("IndoorRun") == "Run" and pace_counterpart("run") == "IndoorRun" and pace_counterpart("TrailRun") == "" and pace_counterpart("Swim") == ""

	expect speed_counts_sql("a") == "(CASE WHEN a.sport_type = 'Rowing' THEN a.trainer IS NOT 0 WHEN a.sport_type IN ('VirtualRun', 'VirtualRow') THEN 1 ELSE NOT (a.sport_type IN ('VirtualRide', 'VirtualRun', 'VirtualRow') OR a.trainer IS 1) END)"
	expect power_population_sql("a") == "(CASE WHEN (a.sport_type = 'Rowing' AND a.trainer IS 0) THEN 'RowingOnWater' ELSE a.sport_family END)"
	expect power_population("rowingonwater") == "RowingOnWater" and power_population("rowing") == "Rowing" and power_population("VirtualRow") == "Rowing" and power_population("bike") == "Ride"
	expect population_columns("RowingOnWater") == { family: "Rowing", water: 1 } and population_columns("Rowing") == { family: "Rowing", water: 0 }

	# The family head a sport scores against: FTP derivation treats a family as
	# ONE fitness pool: a gravel 20-min effort IS bike fitness, and a GravelRide
	# scored against gravel-only history would have a near-empty derivation
	# window. Exact sport_type spelling in, canonical head out; non-members pass
	# through unchanged (a Yoga population is Yoga alone).
	canonical : Str -> Str
	canonical = |sport|
		match List.first(List.keep_if(families, |f| List.contains(f.sports, sport))) {
			Ok(f) => (List.first(f.sports)).ok_or(sport)
			Err(_) => sport
		}

	# The family head a word the ATHLETE typed scores against: a family word
	# (`bike`, `rowing`) or any member's Strava spelling, case folded, names
	# its family's head, which is the value activities.sport_family stores.
	# Anything else passes through as typed. Only the database knows how Strava
	# spells a sport outside every family, so matching such a word to a stored
	# family regardless of case is the caller's job.
	# What sets a swimmer's threshold pace, critical swim speed, as every
	# surface that reports its absence says it: the engine derives one from a
	# hard 400 m and a faster 200 m swum as separate efforts between rests,
	# with a 400 m in two swims, inside 60 days, and a marked css test sets one.
	css_how : Str
	css_how = "a hard 400 m and a faster 200 m between rests in two swims within 60 days, or a marked css test, sets one"

	family_head : Str -> Str
	family_head = |word| {
		low = Str.with_ascii_lowercased(word)
		named = List.keep_if(families, |f| List.contains(f.words, low) or List.any(f.sports, |s| Str.with_ascii_lowercased(s) == low))
		match List.first(named) {
			Ok(f) => (List.first(f.sports)).ok_or(word)
			Err(_) => word
		}
	}

	expect Sports.family_head("rowing") == "Rowing" and Sports.family_head("ROW") == "Rowing"
	expect Sports.family_head("virtualrow") == "Rowing" and Sports.family_head("GravelRide") == "Ride"
	expect Sports.family_head("Ride") == "Ride" and Sports.family_head("swim") == "Swim"
	expect Sports.family_head("Kayaking") == "Kayaking"

	# every sport_type in the family a sport_type belongs to, the sport itself
	# first-class when it belongs to none: the population a per-sport setting has
	# to cover so it reaches the family's indoor and trail variants too
	members : Str -> List(Str)
	members = |sport|
		match List.first(List.keep_if(families, |f| List.contains(f.sports, sport))) {
			Ok(f) => f.sports
			Err(_) => [sport]
		}

	expect Sports.members("VirtualRide") == ["Ride", "VirtualRide", "GravelRide", "MountainBikeRide"]
	expect Sports.members("OpenWaterSwim") == ["Swim", "OpenWaterSwim"]
	expect Sports.members("Kayaking") == ["Kayaking"]

	# SQL CASE expression collapsing a sport_type expression to canonical(),
	# used ONLY in DDL: the expression of the generated column
	# activities.sport_family (Schema.activities_family). Queries compare the
	# COLUMN (sargable via idx_activities_family_start); a query predicate
	# wrapped in this CASE is non-sargable and scans every row. Names are our
	# own literals (no quotes — the expect below pins that), so the splice is
	# safe.
	sql_canonical_case : Str -> Str
	sql_canonical_case = |col| {
		arms = List.join(
			List.map(
				families,
				|f| {
					canon = (List.first(f.sports)).ok_or("")
					List.map(List.drop_first(f.sports, 1), |sp| " WHEN '${sp}' THEN '${canon}'")
				},
			),
		)
		"CASE ${col}${Str.join_with(arms, "")} ELSE ${col} END"
	}

	# rTSS/sTSS intensity exponent: running 2, swimming 3 (drag rises faster
	# with speed in water).
	# the distance a family reads its pace over, and how that reads aloud.
	# Rowers speak seconds per 500m, swimmers per 100m, everyone else per
	# kilometre - a fact about the SPORT, so it lives with the rest of the
	# vocabulary rather than in whichever surface is drawing at the time.
	# The window labels a threshold with it; the CLI is free to.
	pace_unit : Str -> { dist_m : I64, label : Str }
	pace_unit = |fam|
		if (fam == "Rowing") ({ dist_m: 500, label: "/500m" })
		else if (fam == "Swim") ({ dist_m: 100, label: "/100m" })
		else { dist_m: 1000, label: "/km" }

	expect Sports.pace_unit("Rowing").dist_m == 500
	expect Sports.pace_unit("Swim").label == "/100m"
	expect Sports.pace_unit("Run").dist_m == 1000
	# an unknown family gets the kilometre rather than a refusal: a wrong UNIT
	# is visible on screen, where a missing label would just look broken
	expect Sports.pace_unit("Kayaking").label == "/km"

	# The athlete's unit preference reshapes only the kilometre family's
	# LABEL: rowing splits are per 500m and swim paces per 100m in every unit
	# culture, while the mile replaces the kilometre. Label only, no distance:
	# pace MATH for the km family goes through Units.pace_from_speed, which
	# owns the exact mile - a distance here would be a second copy of it.
	pace_label_for : [Metric, Imperial], Str -> Str
	pace_label_for = |units, fam|
		if fam == "Rowing" or fam == "Swim" {
			pace_unit(fam).label
		} else {
			match units {
				Metric => "/km"
				Imperial => "/mi"
			}
		}

	expect Sports.pace_label_for(Imperial, "Run") == "/mi"
	expect Sports.pace_label_for(Metric, "Run") == "/km"
	expect Sports.pace_label_for(Metric, "Run") == Sports.pace_unit("Run").label
	# imperial does not reach the fixed-distance families
	expect Sports.pace_label_for(Imperial, "Rowing") == "/500m"
	expect Sports.pace_label_for(Imperial, "Swim") == "/100m"

	# The family heads a pace target can be written for, by the unit the
	# literal names: a kilometre or mile pace fits the foot families, a
	# 100m pace the swim family, a 500m split the rowing family. A unit
	# outside the four fits nothing. Rides are absent on purpose: cycling
	# speed follows terrain, so a ride's effort is its power or its heart rate.
	pace_unit_families : Str -> List(Str)
	pace_unit_families = |unit|
		if (unit == "/km" or unit == "/mi") ["Run", "Walk"]
		else if (unit == "/100m") ["Swim"]
		else if (unit == "/500m") ["Rowing"]
		else []

	# Every family head some pace unit fits, each once, in the order the units
	# name them: the families a pace target can be projected for.
	pace_target_families : List(Str)
	pace_target_families =
		List.fold(
			List.join(List.map(["/km", "/mi", "/100m", "/500m"], pace_unit_families)),
			[],
			|acc, h| if (List.contains(acc, h)) acc else List.append(acc, h),
		)

	expect Sports.pace_unit_families("/km") == ["Run", "Walk"]
	expect Sports.pace_unit_families("/mi") == ["Run", "Walk"]
	expect Sports.pace_unit_families("/100m") == ["Swim"]
	expect Sports.pace_unit_families("/500m") == ["Rowing"]
	expect Sports.pace_unit_families("/furlong") == []
	expect Sports.pace_target_families == ["Run", "Walk", "Swim", "Rowing"]
	# every family a pace unit names is a real family head, and the swim and
	# rowing units agree with the unit each family reads its own pace over
	expect List.all(List.join(List.map(["/km", "/100m", "/500m"], pace_unit_families)), |h| canonical(h) == h and List.any(families, |f| List.first(f.sports) == Ok(h)))
	expect pace_unit("Swim").label == "/100m" and pace_unit("Rowing").label == "/500m"

	pace_tss_exponent : Str -> F64
	pace_tss_exponent = |sport|
		if (Str.contains(Str.with_ascii_lowercased(sport), "swim")) 3.0 else 2.0

	# The sport types whose pace rung reads an erg: the rowing family. An
	# erg's monitor measures the flywheel's power and displays the split that
	# power implies through Concept2's cube law, so an erg's pace is scored
	# as the watts it restates rather than by a pace exponent. A row on the
	# water has no threshold speed (on_water), so every row the pace rung
	# scores was on a machine or listed without the flag.
	erg_paced : Str -> Bool
	erg_paced = |sport| List.contains(family("row"), sport)

	# the SQL twin of `erg_paced`; names are our own literals, so the splice
	# is safe
	erg_paced_sql : Str -> Str
	erg_paced_sql = |col| "${col} IN (${Str.join_with(List.map(family("row"), |s| "'${s}'"), ", ")})"

	expect erg_paced("Rowing") and erg_paced("VirtualRow") and !(erg_paced("Run")) and !(erg_paced("Swim")) and !(erg_paced("Kayaking")) and !(erg_paced(""))
	# every erg-paced type has a pace rung to be scored on
	expect List.all(family("row"), |s| speed_scores(s))
	expect erg_paced_sql("a.sport_type") == "a.sport_type IN ('Rowing', 'VirtualRow')"

	# The spellings named on their own rather than by their family: a
	# generic Workout can be anything, so it is a workout while it keeps the
	# strength family's load rules; a hike is hiking, not walking; and an
	# e-bike ride, outside the ride family's load rules, is still a ride.
	own_names : List({ sport : Str, name : Str })
	own_names = [
		{ sport: "Workout", name: "workout" },
		{ sport: "Hike", name: "hiking" },
		{ sport: "EBikeRide", name: "e-bike ride" },
	]

	# A sport named in plain words: its own name when it has one, else its
	# family's, where every ride spelling reads cycling, so one session has
	# one name on every surface. A sport outside every family reads as its
	# own words.
	plain_name : Str -> Str
	plain_name = |sport|
		match List.first(List.keep_if(own_names, |o| o.sport == sport)) {
			Ok(o) => o.name
			Err(_) => {
				fam = canonical(sport)
				if (fam == "Run") "running"
				else if (fam == "Ride") "cycling"
				else if (fam == "Rowing") "rowing"
				else if (fam == "Swim") "swimming"
				else if (fam == "Walk") "walking"
				else if (fam == "WeightTraining") "strength"
				else words_of(fam)
			}
		}

	# whether a spelling has a plain name of its own or its family's, as
	# opposed to reading as its own words
	has_plain_name : Str -> Bool
	has_plain_name = |sport| canonical(sport) == sport or List.any(own_names, |o| o.sport == sport) or canonical(sport) == "WeightTraining"

	# a Strava sport spelling split into lower-case words:
	# HighIntensityIntervalTraining reads high intensity interval training
	words_of : Str -> Str
	words_of = |s| Str.from_utf8_lossy(List.join(List.map_with_index(Str.to_utf8(s), |b, i| if (b >= 65 and b <= 90) (if (i == 0) [b + 32] else [32, b + 32]) else [b])))

	# The sports whose split reads as speed: every ride, the e-bike ride
	# among them, since a rider's speed follows the terrain and nobody rides
	# minutes per kilometre.
	reads_speed : Str -> Bool
	reads_speed = |sport| canonical(sport) == "Ride" or sport == "EBikeRide"

	expect plain_name("WeightTraining") == "strength" and plain_name("Workout") == "workout" and class("Workout") == StrengthLike and canonical("Workout") == "WeightTraining"
	expect plain_name("Hike") == "hiking" and plain_name("Walk") == "walking" and canonical("Hike") == "Walk"
	expect plain_name("EBikeRide") == "e-bike ride" and reads_speed("EBikeRide") and canonical("EBikeRide") == "EBikeRide" and reads_speed("GravelRide") and !(reads_speed("Run"))
	expect plain_name("Ride") == "cycling" and plain_name("GravelRide") == "cycling" and plain_name("VirtualRow") == "rowing"
	expect plain_name("StandUpPaddling") == "stand up paddling" and plain_name("other") == "other" and words_of("TrailRun") == "trail run"
	expect has_plain_name("Hike") and has_plain_name("Workout") and has_plain_name("Ride") and !(has_plain_name("TrailRun"))

	# What a session whose only watts are Strava's estimate is said to have.
	# Estimated watts are a model of speed and gradient, not a measurement,
	# so they never count as power: no load, curve or count reads them as
	# such, and every surface says this instead of "no power".
	estimated_power_only : Str
	estimated_power_only = "estimated power only (no power meter)"

	# the SQL test for watts that were measured: Strava marks an estimate
	# with device_watts 0, and an unmarked row (a CSV import, an older sync)
	# is not evidence of estimation
	measured_watts_sql : Str -> Str
	measured_watts_sql = |col| "COALESCE(${col}, 1) <> 0"

	expect measured_watts_sql("a.device_watts") == "COALESCE(a.device_watts, 1) <> 0"
}

# families widen, unknown words pass through, case folds
expect {
	Sports.family("bike") == ["Ride", "VirtualRide", "GravelRide", "MountainBikeRide"]
		and Sports.family("BIKE") == ["Ride", "VirtualRide", "GravelRide", "MountainBikeRide"]
		and Sports.family("run") == ["Run", "VirtualRun", "TrailRun"]
		and Sports.family("Rowing") == ["Rowing", "VirtualRow"]
		and Sports.family("Yoga") == ["Yoga"]
}

# the table itself is well-formed: no word claims two families, no family empty —
# iterating the DATA is what a table buys over an if-chain
expect {
	all_words = List.join(List.map(Sports.families, |f| f.words))
	distinct = List.fold(all_words, [], |acc, w| if (List.contains(acc, w)) acc else List.append(acc, w))
	List.len(all_words) == List.len(distinct)
		and List.all(Sports.families, |f| !(List.is_empty(f.sports)) and !(List.is_empty(f.words)))
}

# class routing matches the load-model invariant
expect {
	Sports.class("WeightTraining") == StrengthLike
		and Sports.class("Workout") == StrengthLike
		and Sports.class("Ride") == Endurance
		and Sports.class("Rowing") == Endurance
}

# pace routing: runs and swims only — never rides, walks, rows
expect {
	Sports.pace_routed("Run") and Sports.pace_routed("VirtualRun")
		and Sports.pace_routed("TrailRun") and Sports.pace_routed("OpenWaterSwim")
		and !(Sports.pace_routed("Ride")) and !(Sports.pace_routed("Walk"))
		and !(Sports.pace_routed("Hike")) and !(Sports.pace_routed("Rowing"))
}

# canonical: family members collapse to the head, non-members pass through
expect {
	Sports.canonical("GravelRide") == "Ride"
		and Sports.canonical("VirtualRide") == "Ride"
		and Sports.canonical("Ride") == "Ride"
		and Sports.canonical("TrailRun") == "Run"
		and Sports.canonical("Yoga") == "Yoga"
}

# the DDL splice stays safe: no family string may ever carry a quote
expect {
	all_strs = List.join(List.map(Sports.families, |f| List.concat(f.words, f.sports)))
	List.all(all_strs, |s| !(Str.contains(s, "'")))
}

# the exponent: water is cubic, land is quadratic
expect {
	(Sports.pace_tss_exponent("Swim") - 3.0).abs() < 0.001
		and (Sports.pace_tss_exponent("OpenWaterSwim") - 3.0).abs() < 0.001
		and (Sports.pace_tss_exponent("Run") - 2.0).abs() < 0.001
		and (Sports.pace_tss_exponent("Ride") - 2.0).abs() < 0.001
}

# the canonical CASE maps every non-canonical family member to its head and
# passes unknown sports through
expect {
	c = Sports.sql_canonical_case("x")
	Str.contains(c, "WHEN 'GravelRide' THEN 'Ride'")
		and Str.contains(c, "WHEN 'VirtualRun' THEN 'Run'")
		and Str.contains(c, "WHEN 'VirtualRow' THEN 'Rowing'")
		and Str.starts_with(c, "CASE x")
		and Str.ends_with(c, "ELSE x END")
		and !(Str.contains(c, "WHEN 'Ride' THEN"))
}

# every never-polarized type is strength-like, so the view's two lists nest
expect List.all(Sports.never_polarized, |t| Sports.class(t) == StrengthLike)
