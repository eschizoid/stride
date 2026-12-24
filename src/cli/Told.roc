import Dates
import Scoring
import Thresholds
import core.Sports
Told :: [].{
	# ── told efforts (ADR 0032) ─────────────────────────────────────────
	# One recent best effort per sport, in the athlete's own words, and what
	# it scores: the threshold its sport's relation turns it into, for the
	# population that sport's threshold belongs to, over the span it fills.
	# A told effort fills only what a marked test and an evidenced derivation
	# leave empty, and the first of them in its population retires it for
	# good, faster or slower. Pure: no I/O. The words live in the judgment
	# tier (`told_efforts`, Schema.told_efforts); the threshold is computed
	# here whenever it is read.

	# The sports an athlete can tell an effort for, by the word the command
	# and setup take.
	sports : List(Str)
	sports = ["run", "ride", "row", "swim"]

	# the signal a sport's told threshold is on: power for a ride and an erg
	# row, pace for a run and a swim
	signal : Str -> Str
	signal = |sport| if (sport == "ride" or sport == "row") "power" else "pace"

	# The `source` word a threshold read from a told effort carries, beside
	# `test` and `derived`.
	self_reported : Str
	self_reported = Scoring.self_reported_source

	# The relation a told effort is read through, by its stored name:
	# Riegel's hour for a run, a 20-minute or an hour's average power for a
	# ride, an erg piece by its distance and time or by its monitor's average
	# watts, and critical swim speed through a 400 and a 200. A declined
	# sport is a row with the relation `declined` and no words, so a rerun of
	# setup does not ask again.
	run_relation : Str
	run_relation = "riegel_hour"

	ride_20_relation : Str
	ride_20_relation = "ftp20"

	ride_60_relation : Str
	ride_60_relation = "ftp60"

	erg_pace_relation : Str
	erg_pace_relation = "concept2_ftp20"

	erg_watts_relation : Str
	erg_watts_relation = "monitor_ftp20"

	swim_relation : Str
	swim_relation = "css_pair"

	declined : Str
	declined = "declined"

	# A stored row: the athlete's words. `metres` and `seconds` are a run's or
	# an erg piece's distance and time, or a swim's 400 (in metres: 365.76
	# for a 400 in yards); `metres2` and `seconds2` a swim's 200; `watts`
	# a ride's or an erg piece's average power over `seconds`. `setting` is a
	# swim's, `pool` or `open water`, and empty for every other sport.
	# `effort_date` is the day the effort was made, `told_on` the day it was
	# told; both YYYY-MM-DD.
	Words : { sport : Str, relation : Str, setting : Str, metres : F64, seconds : F64, watts : F64, metres2 : F64, seconds2 : F64, effort_date : Str, told_on : Str }

	Refusal : [TooShort, TooLong, PastRecord, UnpublishedDuration, NoEffort, OneTime, NotHard, Declined, UnknownRelation]

	# a swim's 400 in yards is 365.76 m; any 400 shorter than 390 m was
	# swum in a yards pool
	swim_unit : F64 -> Thresholds.PoolUnit
	swim_unit = |metres| if (metres < 390.0) Yards else Metres

	# The threshold a told effort sets, through its relation (Thresholds),
	# in watts on power and in m/s on pace. `scale` is the athlete's erg
	# scale at the effort's date (Scoring.erg_scale), 1 when it is not known;
	# only an erg piece told by its distance and time reads it.
	value : Words, F64 -> Try(F64, Refusal)
	value = |w, scale|
		if w.relation == run_relation {
			match Thresholds.run_threshold_from_effort(w.metres, w.seconds) {
				Ok(v) => Ok(v)
				Err(TooShort) => Err(TooShort)
				Err(TooLong) => Err(TooLong)
				Err(PastRecord) => Err(PastRecord)
			}
		} else if w.relation == ride_20_relation or w.relation == ride_60_relation {
			secs = (w.seconds.round_to_i64_try() ?? 0).to_u64_wrap()
			match Thresholds.ftp_from_effort(secs, w.watts) {
				Ok(v) => Ok(v)
				Err(UnpublishedDuration) => Err(UnpublishedDuration)
				Err(NoEffort) => Err(NoEffort)
			}
		} else if w.relation == erg_pace_relation {
			match Thresholds.erg_ftp_from_effort(w.metres, w.seconds, scale) {
				Ok(v) => Ok(v)
				Err(TooShort) => Err(TooShort)
				Err(PastRecord) => Err(PastRecord)
			}
		} else if w.relation == erg_watts_relation {
			match Thresholds.erg_ftp_from_watts(w.seconds, w.watts) {
				Ok(v) => Ok(v)
				Err(TooShort) => Err(TooShort)
				Err(NoEffort) => Err(NoEffort)
			}
		} else if w.relation == swim_relation {
			match Thresholds.css_from_times(swim_unit(w.metres), w.seconds, w.seconds2) {
				Ok(v) => Ok(v)
				Err(OneTime) => Err(OneTime)
				Err(NotHard) => Err(NotHard)
				Err(PastRecord) => Err(PastRecord)
			}
		} else if w.relation == declined {
			Err(Declined)
		} else {
			Err(UnknownRelation)
		}

	# The population a told effort's threshold belongs to, by the keys the
	# engine scores by: a run's is the road runs' (Sports.pace_population at
	# the outdoor setting), a ride's the ride family's power, indoors and out,
	# a row's the erg's power (Sports.power_population, never the rows on the
	# water), and a swim's the pool swims', or the open-water swims' when the
	# athlete says the times were swum there.
	population : Words -> Str
	population = |w|
		if (w.sport == "run") Sports.pace_population("Run", "outdoor")
		else if (w.sport == "ride") Sports.power_population("Ride")
		else if (w.sport == "row") Sports.power_population("Rowing")
		else if (w.sport == "swim") Sports.pace_population("Swim", if (w.setting == "open water") "open water" else "pool")
		else ""

	# the sport family a population is drawn from: the part before its
	# setting
	population_family : Str -> Str
	population_family = |pop| (List.first(Str.split_on(pop, "@"))).ok_or(pop)

	# How far a told effort reaches: from the derivation's own 60-day window
	# before its date (ADR 0005) to Thresholds.test_in_force_days after it.
	# Sessions older than `from` keep what scored them before.
	reach_back_days : I64
	reach_back_days = 60

	span : Str -> { from : Str, until : Str }
	span = |effort_date|
		match Dates.date_str_to_days(effort_date) {
			Ok(d) => { from: Dates.days_to_date_str(d - reach_back_days), until: Dates.days_to_date_str(d + Thresholds.test_in_force_days) }
			Err(_) => { from: "", until: "" }
		}

	# whether epoch day `day` lies inside a told effort's span
	in_span : Str, I64 -> Bool
	in_span = |effort_date, day|
		match Dates.date_str_to_days(effort_date) {
			Ok(d) => day >= d - reach_back_days and day <= d + Thresholds.test_in_force_days
			Err(_) => Bool.False
		}

	# the words of no told effort, what a read finds where none is kept
	no_words : Words
	no_words = { sport: "", relation: "", setting: "", metres: 0.0, seconds: 0.0, watts: 0.0, metres2: 0.0, seconds2: 0.0, effort_date: "", told_on: "" }

	# A told effort ready to score: its sport, the population and signal its
	# threshold belongs to, the threshold, and its effort date.
	InForce : { sport : Str, signal : Str, population : Str, value : F64, effort_date : Str }

	# The told efforts that set a threshold, each with its value: a declined
	# sport and one whose words its relation now refuses set none. `scale_at`
	# gives the athlete's erg scale at an effort date, 0 when it is not known.
	in_force : List(Words), (Str -> F64) -> List(InForce)
	in_force = |rows, scale_at|
		List.keep_oks(
			rows,
			|w| {
				at = scale_at(w.effort_date)
				v = value(w, if (at > 0.0) at else 1.0)?
				Ok({ sport: w.sport, signal: signal(w.sport), population: population(w), value: v, effort_date: w.effort_date })
			},
		)

	# the names a told effort's threshold and its effort date are bound to in
	# the scoring queries, one pair per sport
	value_name : Str -> Str
	value_name = |sport| ":told_v_${sport}"

	date_name : Str -> Str
	date_name = |sport| ":told_d_${sport}"

	# The column a scored row records its threshold's source in, per signal.
	source_column : Str -> Str
	source_column = |sig| if (sig == "power") "ftp_source_used" else "pace_source_used"

	# Whether a told effort has been retired by the time of `at_date` (a SQL
	# date expression): a session of its population dated on or after its
	# effort date and no later than `at_date` was scored against a marked
	# test or an evidenced derivation. The sources are those stored rows'
	# own, which no told effort sets, so a told effort cannot keep itself in
	# force. `pop_of` gives an activities alias's population on the signal.
	retired_sql : InForce, (Str -> Str), Str -> Str
	retired_sql = |t, pop_of, at_date|
		"EXISTS (SELECT 1 FROM activities ra JOIN activity_metrics rm ON rm.activity_id = ra.id WHERE ra.sport_family = '${population_family(t.population)}' AND ${pop_of("ra")} = '${t.population}' AND ra.start_local >= ${date_name(t.sport)} AND date(ra.start_local) <= ${at_date} AND COALESCE(rm.${source_column(t.signal)}, '') IN ('test', 'derived'))"

	# The told threshold in force for the session over alias `a` on `sig`,
	# 0 when none is: `pop` is the SQL naming the session's population on
	# that signal (its own, or across the setting split), and `pop_of` the
	# same for any activities alias, which the retirement reads. A told
	# effort is in force for its population from reach_back_days before its
	# effort date to Thresholds.test_in_force_days after it, until it is
	# retired (retired_sql). With no told effort on the signal it is the
	# literal 0, so a history without one scores exactly as before.
	fill_sql : List(InForce), Str, Str, (Str -> Str) -> Str
	fill_sql = |told, sig, pop, pop_of| {
		arms = List.map(
			List.keep_if(told, |t| t.signal == sig),
			|t| "WHEN a.sport_family = '${population_family(t.population)}' AND ${pop} = '${t.population}' AND date(a.start_local) >= date(${date_name(t.sport)}, '-${reach_back_days.to_str()} days') AND date(a.start_local) <= date(${date_name(t.sport)}, '+${Thresholds.test_in_force_days.to_str()} days') AND NOT ${retired_sql(t, pop_of, "date(a.start_local)")} THEN ${value_name(t.sport)}",
		)
		if (List.is_empty(arms)) "0" else "(CASE ${Str.join_with(arms, " ")} ELSE 0 END)"
	}

	# The threshold a session is scored against and its source, from what
	# the scoring query read for it: the newest marked test in force
	# (`test`), the higher of it and the evidenced derivation (`measured`,
	# ADR 0020 point 3), and the told threshold in force (`told`). A marked
	# test or a derivation always wins; a told threshold fills only where
	# both are 0.
	resolve : { test : F64, measured : F64, told : F64 } -> { value : F64, source : Str }
	resolve = |r|
		if r.measured > 0.0 {
			{ value: r.measured, source: if (r.test > 0.0 and r.test >= r.measured) "test" else "derived" }
		} else if r.told > 0.0 {
			{ value: r.told, source: self_reported }
		} else {
			{ value: 0.0, source: "" }
		}
}

# a told 5 km in 25:00 is a run's threshold through Riegel's hour, 3.172 m/s,
# the value a marked 5k of the same time stores
expect {
	w = { sport: "run", relation: Told.run_relation, setting: "", metres: 5000.0, seconds: 1500.0, watts: 0.0, metres2: 0.0, seconds2: 0.0, effort_date: "2026-12-01", told_on: "2026-12-20" }
	match Told.value(w, 1.0) {
		Ok(v) => (v - 3.17218).abs() < 0.00001
		Err(_) => Bool.False
	}
}

# a ride's 20 minutes at 230 W set 218.5 W, an hour at 210 W sets 210 W,
# and 5 minutes set none
expect {
	ride = |secs, watts, rel| Told.value({ sport: "ride", relation: rel, setting: "", metres: 0.0, seconds: secs, watts, metres2: 0.0, seconds2: 0.0, effort_date: "2026-12-01", told_on: "2026-12-01" }, 1.0)
	Thresholds.near(ride(1200.0, 230.0, Told.ride_20_relation), 218.5, 0.0001)
		and Thresholds.near(ride(3600.0, 210.0, Told.ride_60_relation), 210.0, 0.0001)
		and ride(300.0, 280.0, Told.ride_20_relation) == Err(UnpublishedDuration)
}

# an erg piece of 6,000 m in 24:00 sets 192.4 W on Concept2's scale and that
# times the athlete's erg scale on hers; the monitor's watts are not scaled
expect {
	row = |rel, m, s, w| { sport: "row", relation: rel, setting: "", metres: m, seconds: s, watts: w, metres2: 0.0, seconds2: 0.0, effort_date: "2026-12-01", told_on: "2026-12-01" }
	Thresholds.near(Told.value(row(Told.erg_pace_relation, 6000.0, 1440.0, 0.0), 1.0), 192.4, 0.05)
		and Thresholds.near(Told.value(row(Told.erg_pace_relation, 6000.0, 1440.0, 0.0), 1.1), 192.4 * 1.1, 0.06)
		and Thresholds.near(Told.value(row(Told.erg_watts_relation, 0.0, 1500.0, 200.0), 1.1), 190.0, 0.0001)
		and Told.value(row(Told.erg_pace_relation, 2000.0, 490.0, 0.0), 1.0) == Err(TooShort)
}

# a swim's 400 in 7:00 and 200 in 3:20 set 0.909 m/s in a metres pool; the
# same times in yards read 182.88 m over the gap; a 400 not slower per
# length than the 200 sets none, and a declined row sets none
expect {
	swim = |m, t400, t200, rel| Told.value({ sport: "swim", relation: rel, setting: "pool", metres: m, seconds: t400, watts: 0.0, metres2: m / 2.0, seconds2: t200, effort_date: "2026-12-01", told_on: "2026-12-01" }, 1.0)
	Thresholds.near(swim(400.0, 420.0, 200.0, Told.swim_relation), 200.0 / 220.0, 0.000001)
		and Thresholds.near(swim(365.76, 420.0, 200.0, Told.swim_relation), 182.88 / 220.0, 0.000001)
		and swim(400.0, 400.0, 200.0, Told.swim_relation) == Err(NotHard)
		and swim(400.0, 420.0, 200.0, Told.declined) == Err(Declined)
}

# each sport's population is the one analyze scores its threshold by
expect {
	pop = |sport, setting| Told.population({ sport, relation: "", setting, metres: 0.0, seconds: 0.0, watts: 0.0, metres2: 0.0, seconds2: 0.0, effort_date: "", told_on: "" })
	pop("run", "") == "Run@outdoor" and pop("ride", "") == "Ride" and pop("row", "") == "Rowing"
		and pop("swim", "pool") == "Swim@pool" and pop("swim", "open water") == "Swim@open water" and pop("swim", "") == "Swim@pool"
		and Told.population_family("Swim@open water") == "Swim" and Told.population_family("Ride") == "Ride"
}

# a told effort reaches 60 days back and 90 days on from its effort date
expect Told.span("2026-12-20") == { from: "2026-10-21", until: "2027-03-20" }
expect Told.span("someday") == { from: "", until: "" }
expect {
	d = Dates.date_str_to_days("2026-12-20") ?? 0
	Told.in_span("2026-12-20", d - 60) and !(Told.in_span("2026-12-20", d - 61)) and Told.in_span("2026-12-20", d + 90) and !(Told.in_span("2026-12-20", d + 91)) and !(Told.in_span("", d))
}

# a marked test or a derivation always wins over a told threshold, whether
# it is higher or lower; a told one fills only where both are 0; a test
# names itself when it is the higher
expect Told.resolve({ test: 0.0, measured: 0.0, told: 200.0 }) == { value: 200.0, source: "self_reported" }
expect Told.resolve({ test: 0.0, measured: 180.0, told: 200.0 }) == { value: 180.0, source: "derived" }
expect Told.resolve({ test: 0.0, measured: 230.0, told: 200.0 }) == { value: 230.0, source: "derived" }
expect Told.resolve({ test: 240.0, measured: 240.0, told: 200.0 }) == { value: 240.0, source: "test" }
expect Told.resolve({ test: 150.0, measured: 170.0, told: 200.0 }) == { value: 170.0, source: "derived" }
expect Told.resolve({ test: 0.0, measured: 0.0, told: 0.0 }) == { value: 0.0, source: "" }

# a declined sport and words the relation refuses put nothing in force; the
# rest carry their population, signal and value, an erg piece on the scale
# at its effort date or on Concept2's when that is not known
expect {
	w = |sport, rel, m, s, watts| { sport, relation: rel, setting: "", metres: m, seconds: s, watts, metres2: 0.0, seconds2: 0.0, effort_date: "2026-12-01", told_on: "2026-12-01" }
	told = Told.in_force([w("run", Told.declined, 0.0, 0.0, 0.0), w("run", Told.run_relation, 800.0, 250.0, 0.0), w("ride", Told.ride_20_relation, 0.0, 1200.0, 200.0), w("row", Told.erg_pace_relation, 6000.0, 1440.0, 0.0)], |_| 0.0)
	match told {
		[ride, row] => ride.population == "Ride" and ride.signal == "power" and (ride.value - 190.0).abs() < 0.0001 and row.population == "Rowing" and (row.value - 192.4).abs() < 0.05
		_ => Bool.False
	}
}

# With no told effort on a signal the fill is the literal 0, so a history
# with none scores exactly as before; with one, an arm per told sport on
# that signal, bound by name, guarded by its family, its span and its
# retirement, which reads the stored sources of its own population alone
expect {
	run = { sport: "run", signal: "pace", population: "Run@outdoor", value: 3.17, effort_date: "2026-12-01" }
	pop_of = |x| Sports.pace_population_sql(x)
	pace = Told.fill_sql([run], "pace", pop_of("a"), pop_of)
	Told.fill_sql([run], "power", "p", pop_of) == "0"
		and Told.fill_sql([], "pace", "p", pop_of) == "0"
		and Str.starts_with(pace, "(CASE WHEN a.sport_family = 'Run' AND ")
		and Str.contains(pace, "date(a.start_local) >= date(:told_d_run, '-60 days') AND date(a.start_local) <= date(:told_d_run, '+90 days')")
		and Str.contains(pace, "ra.sport_family = 'Run' AND ${pop_of("ra")} = 'Run@outdoor' AND ra.start_local >= :told_d_run AND date(ra.start_local) <= date(a.start_local) AND COALESCE(rm.pace_source_used, '') IN ('test', 'derived')")
		and Str.ends_with(pace, "THEN :told_v_run ELSE 0 END)")
}
