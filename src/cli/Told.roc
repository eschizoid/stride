import Dates
import Intensity
import Scoring
import Render
import Thresholds
import core.Fmt
import core.Sports
Told :: [].{
	# ── told efforts (ADR 0032) ─────────────────────────────────────────
	# One recent best effort per sport, in the athlete's own words, and what
	# it scores: the threshold its sport's relation turns it into, for the
	# population that sport's threshold belongs to, over the span it fills.
	# A told effort fills what a marked test and a derivation heart rate
	# judged leave empty, and outranks an unjudged derivation
	# (Thresholds.unjudged_sql) that does not stand above it. It stands until
	# a session of its population proves more: one scored against a marked
	# test or a judged derivation, faster or slower, or against an unjudged
	# derivation above the told threshold. The first such session retires it
	# for good. Pure: no I/O. The words live in the judgment tier
	# (`told_efforts`, Schema.told_efforts); the threshold is computed here
	# whenever it is read.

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

	# The source a threshold code (Analyze.resolved_code_sql) names: negative
	# where a told effort sets it, odd where an unjudged derivation does, else
	# a test or a judged derivation, read as `derived`; "" for no threshold.
	source_of_code : I64 -> Str
	source_of_code = |code|
		if (code < 0) self_reported
		else if (code == 0) ""
		else if (code % 2 == 1) Scoring.unjudged_source
		else "derived"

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

	# The column a scored row records its threshold in, per signal.
	value_column : Str -> Str
	value_column = |sig| if (sig == "power") "ftp_used" else "threshold_pace_used"

	# How many of a signal's units a threshold is compared in: whole watts,
	# and thousandths of a m/s, the units a scored row stores them in and
	# the scoring query rounds them to.
	units_per : Str -> F64
	units_per = |sig| if (sig == "power") 1.0 else 1000.0

	# a threshold on `sig` in the units it is compared in
	in_whole : Str, F64 -> I64
	in_whole = |sig, v| (v * units_per(sig)).round_to_i64_try().ok_or(0)

	# Whether the stored metrics row over alias `m` proves more than told
	# effort `t`: it was scored against a marked test or a derivation heart
	# rate judged, faster or slower, or against an unjudged derivation that
	# stands above the told threshold in the units both are compared in.
	# The sources are the row's own, and a row a told effort scored stores
	# neither, so a told effort cannot keep itself in force, nor retire
	# itself through a row scored before it was told: an unjudged row
	# retires it by its value alone.
	retires_sql : InForce, Str -> Str
	retires_sql = |t, m| {
		src = "COALESCE(${m}.${source_column(t.signal)}, '')"
		per = (in_whole(t.signal, 1.0)).to_str()
		"(${src} IN ('test', 'derived') OR (${src} = '${Scoring.unjudged_source}' AND ROUND(${m}.${value_column(t.signal)} * ${per}) > ROUND(${value_name(t.sport)} * ${per})))"
	}

	# Whether a told effort has been retired by the time of `at_date` (a SQL
	# date expression): a session of its population dated on or after its
	# effort date and no later than `at_date` proves more than it
	# (retires_sql). `pop_of` gives an activities alias's population on the
	# signal.
	retired_sql : InForce, (Str -> Str), Str -> Str
	retired_sql = |t, pop_of, at_date|
		"EXISTS (SELECT 1 FROM activities ra JOIN activity_metrics rm ON rm.activity_id = ra.id WHERE ra.sport_family = '${population_family(t.population)}' AND ${pop_of("ra")} = '${t.population}' AND ra.start_local >= ${date_name(t.sport)} AND date(ra.start_local) <= ${at_date} AND ${retires_sql(t, "rm")})"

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
	# the scoring query read for it, each in the units it compares them in
	# (in_whole): the newest marked test in force (`test`), the evidenced
	# derivation, negative where it is unjudged (`derived`,
	# Thresholds.signed_factor_sql), the higher of the test and the
	# derivation's magnitude (`measured`, ADR 0020 point 3), and the told
	# threshold in force (`told`). A marked test or a judged derivation
	# always wins. An unjudged derivation wins beside a test in force, with
	# no told threshold, or above the told one; a told threshold at least as
	# high outranks it, and fills where nothing else is set.
	resolve : { test : F64, measured : F64, derived : F64, told : F64 } -> { value : F64, source : Str }
	resolve = |r| {
		unjudged = r.derived < 0.0 and -r.derived >= r.measured
		if r.measured > 0.0 and r.test > 0.0 and r.test >= r.measured {
			{ value: r.measured, source: "test" }
		} else if r.measured > 0.0 and !unjudged {
			{ value: r.measured, source: "derived" }
		} else if r.measured > 0.0 and (r.test > 0.0 or r.told < r.measured) {
			{ value: r.measured, source: Scoring.unjudged_source }
		} else if r.told > 0.0 {
			{ value: r.told, source: self_reported }
		} else {
			{ value: 0.0, source: "" }
		}
	}

	# The source a surface names for the threshold it shows: `test` where its
	# own test rule says a test sets it (Thresholds.test_sets_threshold),
	# else a told effort's where one sets it (`told`, the told threshold
	# that fills, 0 with none), else `unjudged` or `derived`.
	source_beside : Bool, F64, Bool -> Str
	source_beside = |test_sets, told, unjudged|
		if (test_sets) "test" else if (told > 0.0) self_reported else if (unjudged) Scoring.unjudged_source else "derived"

	expect source_beside(Bool.True, 190.0, Bool.True) == "test" and source_beside(Bool.False, 190.0, Bool.False) == "self_reported" and source_beside(Bool.False, 0.0, Bool.True) == "unjudged" and source_beside(Bool.False, 0.0, Bool.False) == "derived"

	# resolve over a threshold's parts as the surfaces read them today, on
	# `sig`: the marked test in force and the derivation, negative where it is
	# unjudged, each in the signal's units, and the told threshold in force.
	# They are compared in the units a scored row stores (in_whole), as analyze
	# compares them, and the value is the part that sets it as it was read,
	# so a threshold no told effort sets reads as it did before one could
	# outrank it.
	resolve_today : Str, { test : F64, derived : F64 }, F64 -> { value : F64, source : Str }
	resolve_today = |sig, parts, told| {
		in_units = |v| in_whole(sig, v).to_f64() / units_per(sig)
		measured = Thresholds.threshold_with_test(parts.derived.abs(), parts.test)
		derived = if (parts.derived < 0.0) -(in_units(-parts.derived)) else in_units(parts.derived)
		r = resolve({ test: parts.test, measured: in_units(measured), derived, told: in_units(told) })
		chosen = if (r.source == self_reported) told else if (Str.is_empty(r.source)) 0.0 else measured
		{ value: chosen, source: r.source }
	}

	# ── the checks doctor makes (ADR 0032 §5) ───────────────────────────
	# Each reads numbers analyze already stores, states a measurement beside
	# the told threshold and feeds no threshold.

	# The speed Riegel's equation gives for `at_s` seconds from a run of
	# `metres` in `seconds`: the distance t = a x d^k covers in that time,
	# over that time.
	riegel_speed_at : F64, F64, F64 -> F64
	riegel_speed_at = |metres, seconds, at_s| metres * (at_s / seconds).pow(1.0 / Thresholds.run_riegel_k) / at_s

	# a session a told threshold scored: its day, its best 20 minutes (watts
	# or m/s), its fastest hard 400 m in seconds (0 with none) and the
	# seconds of its best 20 minutes heart rate held above zone 3, -1 where
	# no heart rate judged it
	Session : { day : Str, best20 : F64, best400_s : F64, z4_s : I64 }

	# what doctor's checks read for one told effort: its words, its value,
	# the sessions it scored, and the first session of its population scored
	# against a test or a derivation on or after its effort date (`day` empty
	# when none is), with that session's threshold
	CheckInput : { words : Words, value : F64, sessions : List(Session), retired : { day : Str, value : F64 } }

	CheckItem : { label : Str, value : Str, evidence : Str, next : Str, reason_code : Str, attention : Bool }

	# how many days after its retirement doctor still names a told effort
	retired_shown_days : I64
	retired_shown_days = 28

	# the plain words of a session's best 20 minutes, in its sport's unit
	best_words : Str, F64 -> Str
	best_words = |sport, v| if (signal(sport) == "power") "${Render.fmt0(v)} W" else threshold_words(sport, v)

	# The three checks, for epoch day `today`: harder than the told effort
	# allows, easier than the heart rate says (or that no heart rate could
	# judge), and, for retired_shown_days after it, the retirement itself.
	checks : CheckInput, I64 -> List(CheckItem)
	checks = |c, today| {
		w = c.words
		label = "told ${sport_name(w.sport)} effort"
		told = describe(w)
		item = |shown, evidence, next, code, attention| { label, value: shown, evidence, next, reason_code: code, attention }
		if !(Str.is_empty(c.retired.day)) {
			days_since = today - (Dates.date_str_to_days(c.retired.day) ?? 0)
			if days_since >= 0 and days_since <= retired_shown_days {
				pct = if (c.value > 0.0) (c.retired.value / c.value - 1.0) * 100.0 else 0.0
				way = if (signal(w.sport) == "power") (if (pct >= 0.0) "higher" else "lower") else if (pct >= 0.0) "faster" else "slower"
				n = List.len(c.sessions)
				[item("replaced on ${c.retired.day}", "your told threshold (${threshold_words(w.sport, c.value)}, from ${told}) was replaced on ${c.retired.day} by a measured one of ${threshold_words(w.sport, c.retired.value)}, ${Render.fmt1(pct.abs())}% ${way}; the ${n.to_str()} ${if (n == 1) "session before it was" else "sessions before it were"} scored against the told one", "`stride untell ${w.sport}` rescores them as they were before it was told", "told_retired", Bool.False)]
			} else {
				[]
			}
		} else {
			hard_line = |s| if (w.sport == "swim") s.best400_s > 0.0 and w.metres / s.best400_s > w.metres / w.seconds else if (w.sport == "run") s.best20 > riegel_speed_at(w.metres, w.seconds, 1200.0) else s.best20 > c.value / Thresholds.ftp_from_best_20min(1.0)
			allows = if (w.sport == "run") riegel_speed_at(w.metres, w.seconds, 1200.0) else c.value / Thresholds.ftp_from_best_20min(1.0)
			harder = List.keep_if(c.sessions, hard_line)
			judged = List.keep_if(c.sessions, |s| s.z4_s >= 0)
			hard_by_hr = List.keep_if(judged, |s| s.z4_s >= Thresholds.effort_hard_s.to_i64_wrap())
			easy_line = if (w.sport == "run") Intensity.run_easy_below * c.value else Intensity.power_hard_from * c.value
			under = |s| if (w.sport == "swim") s.best400_s > 0.0 and 400.0 / s.best400_s < c.value else s.best20 > 0.0 and s.best20 < easy_line
			easier = List.keep_if(hard_by_hr, under)
			first = |xs| (List.first(xs)).ok_or({ day: "", best20: 0.0, best400_s: 0.0, z4_s: -1 })
			harder_item =
				match harder {
					[] => []
					_ =>
						if w.sport == "swim" {
							s = first(harder)
							[item("harder than it allows", "a hard 400 m on ${s.day} in ${clock(s.best400_s)} is faster than your told 400 in ${clock(w.seconds)}, in ${List.len(harder).to_str()} ${if (List.len(harder) == 1) "swim" else "swims"}", "`stride tell swim <effort>` with your new times, or a css test, sets a truer one", "told_exceeded", Bool.True)]
						} else {
							s = first(harder)
							[item("harder than it allows", "your best 20 minutes on ${s.day} (${best_words(w.sport, s.best20)}) is above the ${best_words(w.sport, allows)} your told ${told} allows for 20 minutes, in ${List.len(harder).to_str()} ${if (List.len(harder) == 1) "session" else "sessions"}", "`stride tell ${w.sport} <effort>` with the harder effort, or a test, sets a truer one", "told_exceeded", Bool.True)]
						}
				}
			easier_item =
				if List.is_empty(c.sessions) {
					[]
				} else if List.is_empty(judged) {
					[item("unchecked", "no session it scored has heart rate to judge whether it was hard, so whether the told threshold is set too high cannot be read", "a chest strap or a watch's heart rate lets doctor check it", "told_unjudged", Bool.False)]
				} else if List.is_empty(easier) {
					[]
				} else if w.sport == "swim" {
					[item("easier than your heart rate says", "${List.len(easier).to_str()} ${if (List.len(easier) == 1) "swim" else "swims"} your heart rate calls hard swam their 400 m slower than the told critical swim speed, which an all-out 400 never is; a told threshold set too fast scores them low", "a css test sets a measured one, or tell your times again", "told_above_effort", Bool.True)]
				} else {
					[item("easier than your heart rate says", "${List.len(easier).to_str()} ${if (List.len(easier) == 1) "session" else "sessions"} your heart rate calls hard sat below ${best_words(w.sport, easy_line)}, ${Render.fmt0(easy_line / c.value * 100.0)}% of the told threshold; a told threshold set too high scores them low", "a test sets a measured one, or tell a recent effort again", "told_above_effort", Bool.True)]
				}
			List.concat(harder_item, easier_item)
		}
	}

	# ── the athlete's words ──────────────────────────────────────────────
	# What each sport's question takes, in the form the command and setup
	# read: a run's distance and time, a ride's minutes and average watts,
	# an erg piece's distance and time or its minutes and the monitor's
	# watts, a swim's 400 and 200 with their times. `none` declines.
	sport_name : Str -> Str
	sport_name = |sport|
		if (sport == "run") "running"
		else if (sport == "ride") "cycling"
		else if (sport == "row") "rowing"
		else if (sport == "swim") "swimming"
		else sport

	example : Str -> Str
	example = |sport|
		if (sport == "run") "5k/25:00"
		else if (sport == "ride") "20min/210W or 60min/180W"
		else if (sport == "row") "5000m/21:40 or 20min/180W"
		else if (sport == "swim") "400m/8:10,200m/3:50 (or 400yd/8:10,200yd/3:50)"
		else ""

	# a time as m:ss or h:mm:ss, its seconds possibly decimal
	parse_time : Str -> Try(F64, [BadEffort])
	parse_time = |s|
		match List.map_try(Str.split_on(s, ":"), |p| Dates.arg_f64(p)) {
			Ok([m, sec]) if m >= 0.0 and sec >= 0.0 and sec < 60.0 => Ok(m * 60.0 + sec)
			Ok([h, m, sec]) if h >= 0.0 and m >= 0.0 and m < 60.0 and sec >= 0.0 and sec < 60.0 => Ok(h * 3600.0 + m * 60.0 + sec)
			_ => Err(BadEffort)
		}

	# a positive number written before `suffix`, times `scale`
	before_unit : Str, Str, F64 -> Try(F64, [BadEffort])
	before_unit = |s, suffix, scale|
		match Dates.arg_f64(Str.drop_suffix(s, suffix)) {
			Ok(v) if Str.ends_with(s, suffix) and v > 0.0 => Ok(v * scale)
			_ => Err(BadEffort)
		}

	# a distance with its unit, in metres, and whether it was in yards:
	# 5k, 5km, 5000m, 3.1mi, 400yd, mile, half, marathon
	parse_distance : Str -> Try({ metres : F64, yards : Bool }, [BadEffort])
	parse_distance = |s| {
		metric = |r| r.map_ok(|m| { metres: m, yards: Bool.False })
		if (s == "mile") Ok({ metres: 1609.344, yards: Bool.False })
		else if (s == "half" or s == "hm") Ok({ metres: 21097.5, yards: Bool.False })
		else if (s == "marathon") Ok({ metres: 42195.0, yards: Bool.False })
		else if (Str.ends_with(s, "km")) metric(before_unit(s, "km", 1000.0))
		else if (Str.ends_with(s, "k")) metric(before_unit(s, "k", 1000.0))
		else if (Str.ends_with(s, "mi")) metric(before_unit(s, "mi", 1609.344))
		else if (Str.ends_with(s, "yd")) before_unit(s, "yd", 0.9144).map_ok(|m| { metres: m, yards: Bool.True })
		else metric(before_unit(s, "m", 1.0))
	}

	# a duration in seconds: 20m, 20min, 1h, or a clock time
	parse_duration : Str -> Try(F64, [BadEffort])
	parse_duration = |s|
		if (Str.contains(s, ":")) parse_time(s)
		else if (Str.ends_with(s, "min")) before_unit(s, "min", 60.0)
		else if (Str.ends_with(s, "m")) before_unit(s, "m", 60.0)
		else before_unit(s, "h", 3600.0)

	# average watts, with or without its W
	parse_watts : Str -> Try(F64, [BadEffort])
	parse_watts = |s|
		if (Str.ends_with(s, "w")) before_unit(s, "w", 1.0) else before_unit(s, "", 1.0)

	near_m : F64, F64 -> Bool
	near_m = |a, b| (a - b).abs() < 0.5

	# The words a sport's answer reads as, ready to value: BadEffort when they
	# are not in its form, SwimDistances for a swim time over a distance other
	# than a 400 and a 200, BadSport for a sport no question asks. One swim
	# time alone reads, and the relation refuses it (OneTime). `setting` is a
	# swim's, `pool` unless the athlete says `open water`.
	parse : Str, Str, Str -> Try(Words, [BadEffort, SwimDistances, BadSport])
	parse = |sport, effort, setting| {
		low = Str.with_ascii_lowercased(Str.trim(effort))
		blank = { ..no_words, sport, setting: if (sport == "swim") (if (setting == "open water") "open water" else "pool") else "" }
		tokens = List.keep_if(Str.split_on(Str.replace_each(Str.replace_each(low, "/", " "), ",", " "), " "), |t| !(Str.is_empty(t)))
		if !(List.contains(sports, sport)) {
			Err(BadSport)
		} else if low == "none" {
			Ok({ ..blank, relation: declined })
		} else if sport == "run" {
			match tokens {
				[d, t] =>
					match (parse_distance(d), parse_time(t)) {
						(Ok(dist), Ok(secs)) if !(dist.yards) => Ok({ ..blank, relation: run_relation, metres: dist.metres, seconds: secs })
						_ => Err(BadEffort)
					}
				_ => Err(BadEffort)
			}
		} else if sport == "ride" {
			match tokens {
				[d, w] =>
					match (parse_duration(d), parse_watts(w)) {
						(Ok(secs), Ok(watts)) => Ok({ ..blank, relation: if (near_m(secs, 3600.0)) ride_60_relation else ride_20_relation, seconds: secs, watts })
						_ => Err(BadEffort)
					}
				_ => Err(BadEffort)
			}
		} else if sport == "row" {
			match tokens {
				[d, w] if Str.ends_with(w, "w") =>
					match (parse_duration(d), parse_watts(w)) {
						(Ok(secs), Ok(watts)) => Ok({ ..blank, relation: erg_watts_relation, seconds: secs, watts })
						_ => Err(BadEffort)
					}
				[d, t] =>
					match (parse_distance(d), parse_time(t)) {
						(Ok(dist), Ok(secs)) if !(dist.yards) => Ok({ ..blank, relation: erg_pace_relation, metres: dist.metres, seconds: secs })
						_ => Err(BadEffort)
					}
				_ => Err(BadEffort)
			}
		} else {
			swim_pairs(blank, tokens)
		}
	}

	# a swim's tokens: one or two distances with their times, a 400 and a 200
	# of one pool's unit
	swim_pairs : Words, List(Str) -> Try(Words, [BadEffort, SwimDistances, BadSport])
	swim_pairs = |blank, tokens| {
		pair = |d, t|
			match (parse_distance(d), parse_time(t)) {
				(Ok(dist), Ok(secs)) => Ok({ dist, secs })
				_ => Err(BadEffort)
			}
		long = |p| near_m(p.dist.metres, if (p.dist.yards) 365.76 else 400.0)
		short = |p| near_m(p.dist.metres, if (p.dist.yards) 182.88 else 200.0)
		swim = |p400, t200, m200| Ok({ ..blank, relation: swim_relation, metres: p400.dist.metres, seconds: p400.secs, metres2: m200, seconds2: t200 })
		match tokens {
			[d, t] =>
				match pair(d, t) {
					Ok(p) if long(p) => swim(p, 0.0, p.dist.metres / 2.0)
					Ok(p) if short(p) => Ok({ ..blank, relation: swim_relation, metres: p.dist.metres * 2.0, seconds: 0.0, metres2: p.dist.metres, seconds2: p.secs })
					Ok(_) => Err(SwimDistances)
					Err(_) => Err(BadEffort)
				}
			[d1, t1, d2, t2] =>
				match (pair(d1, t1), pair(d2, t2)) {
					(Ok(a), Ok(b)) if a.dist.yards == b.dist.yards and long(a) and short(b) => swim(a, b.secs, b.dist.metres)
					(Ok(a), Ok(b)) if a.dist.yards == b.dist.yards and long(b) and short(a) => swim(b, a.secs, a.dist.metres)
					(Ok(_), Ok(_)) => Err(SwimDistances)
					_ => Err(BadEffort)
				}
			_ => Err(BadEffort)
		}
	}

	# ── the words the athlete reads ──────────────────────────────────────

	# a number without the zeros after its point
	plain : F64 -> Str
	plain = |v| {
		s = Render.fmt2(v)
		if (Str.contains(s, ".")) Str.drop_suffix(Str.drop_suffix(Str.drop_suffix(s, "0"), "0"), ".") else s
	}

	clock : F64 -> Str
	clock = |secs| {
		whole = secs.round_to_i64_try().ok_or(0)
		if (whole >= 3600) "${(whole // 3600).to_str()}:${Dates.pad2((whole % 3600) // 60)}:${Dates.pad2(whole % 60)}" else Fmt.mmss(whole)
	}

	distance_words : F64, Bool -> Str
	distance_words = |metres, yards|
		if (yards) "${plain(metres / 0.9144)} yd"
		else if (near_m(metres, 21097.5)) "a half marathon"
		else if (metres >= 1000.0) "${plain(metres / 1000.0)} km"
		else "${plain(metres)} m"

	minutes_words : F64 -> Str
	minutes_words = |secs| if (near_m(secs, 3600.0)) "an hour" else "${plain(secs / 60.0)} minutes"

	# The effort as the athlete told it, in plain words.
	describe : Words -> Str
	describe = |w|
		if (w.relation == run_relation or w.relation == erg_pace_relation) "${distance_words(w.metres, Bool.False)} in ${clock(w.seconds)}"
		else if (w.relation == ride_20_relation or w.relation == ride_60_relation or w.relation == erg_watts_relation) "${minutes_words(w.seconds)} at ${plain(w.watts)} W"
		else if w.relation == swim_relation {
			yd = w.metres < 390.0
			four = if (w.seconds > 0.0) "a 400 in ${clock(w.seconds)}" else ""
			two = if (w.seconds2 > 0.0) "a 200 in ${clock(w.seconds2)}" else ""
			unit = if (yd) " (yards)" else ""
			"${Str.join_with(List.keep_if([four, two], |x| !(Str.is_empty(x))), " and ")}${unit}"
		} else if (w.relation == declined) "none given"
		else ""

	# A threshold in the words its sport reads it in: watts for a ride or an
	# erg row, a pace per km for a run and per 100 m for a swim, with the
	# speed beside it.
	threshold_words : Str, F64 -> Str
	threshold_words = |sport, v|
		if (signal(sport) == "power") "${Render.fmt0(v)} W"
		else if (v <= 0.0) "none"
		else if (sport == "swim") "${clock(100.0 / v)} a 100 m (${Render.fmt2(v)} m/s)"
		else "${clock(1000.0 / v)} a km (${Render.fmt2(v)} m/s)"

	# how a relation turns the words into a threshold, for the athlete
	relation_words : Str -> Str
	relation_words = |rel|
		if (rel == run_relation) "Riegel's equation carried to an hour"
		else if (rel == ride_20_relation) "95% of a 20-minute average power"
		else if (rel == ride_60_relation) "an hour's average power, which is FTP itself"
		else if (rel == erg_pace_relation) "the watts Concept2's formula gives the piece's pace, times 0.95, cycling's factor: no rowing study behind it was found"
		else if (rel == erg_watts_relation) "95% of the monitor's average watts, cycling's factor: no rowing study behind it was found"
		else if (rel == swim_relation) "the critical swim speed of the 400 and the 200"
		else ""

	# the sessions a sport's told threshold scores, and what replaces it
	scores_words : Words -> Str
	scores_words = |w|
		if (w.sport == "run") "road runs"
		else if (w.sport == "ride") "rides"
		else if (w.sport == "row") "erg rows"
		else if (w.setting == "open water") "open-water swims"
		else "pool swims"

	replaced_by : Str -> Str
	replaced_by = |sport|
		if (sport == "run") "a hard run or a 5k or 3k test"
		else if (sport == "ride") "a hard ride with power or an ftp20, ramp or cp3-12 test"
		else if (sport == "row") "a hard erg piece or an ftp20 test on the erg"
		else "a hard 400 and 200 or a css test"

	# The refusal of words a sport's relation does not read, as an error code
	# and the plain sentence that says why and what sets one instead.
	refusal : Words, Refusal -> { code : Str, message : Str }
	refusal = |w, r| {
		told = describe(w)
		range = |m| { code: "effort_out_of_range", message: m }
		implausible = |m| { code: "effort_implausible", message: m }
		match r {
			TooShort if w.sport == "run" => range("A run of ${told} is shorter than the efforts stride reads a threshold pace from: 1.5 km or more, lasting at least 3.5 minutes. A longer run without walking breaks sets one.")
			TooShort => range("A piece of ${told} lasts less than the 20 minutes the rowing threshold is read from, and no single factor turns a shorter piece into one. A piece of 20 minutes or more sets one.")
			TooLong => range("${told} is longer than a half marathon, and a pace held that long reads a threshold too fast, so it sets none. A race or hard run from 1.5 km to a half marathon sets one.")
			UnpublishedDuration => range("stride turns only a 20-minute or a 60-minute average power into an FTP: those are the durations the relation is published for. ${told} sets none.")
			NoEffort => range("${told} is no effort to read a threshold from.")
			OneTime => range("Critical swim speed is read from the gap between an all-out 400 and an all-out 200, so one time alone sets none. A 400 and a 200, each swum all-out, set it.")
			NotHard => implausible("${told}: the 200 is not faster per length than the 400, which two all-out swims always are, so they set no critical swim speed.")
			PastRecord => implausible("${told} is faster than the world record, so it is not a time ${if (w.sport == "swim") "a swim" else if (w.sport == "row") "an erg piece" else "a run"} could take.")
			Declined => range("No effort was given.")
			UnknownRelation => range("${told} is not an effort stride reads.")
		}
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

# a marked test or a judged derivation always wins over a told threshold,
# whether it is higher or lower; a told one fills where both are 0; a test
# names itself when it is the higher
expect Told.resolve({ test: 0.0, measured: 0.0, derived: 0.0, told: 200.0 }) == { value: 200.0, source: "self_reported" }
expect Told.resolve({ test: 0.0, measured: 180.0, derived: 180.0, told: 200.0 }) == { value: 180.0, source: "derived" }
expect Told.resolve({ test: 0.0, measured: 230.0, derived: 230.0, told: 200.0 }) == { value: 230.0, source: "derived" }
expect Told.resolve({ test: 240.0, measured: 240.0, derived: 220.0, told: 200.0 }) == { value: 240.0, source: "test" }
expect Told.resolve({ test: 150.0, measured: 170.0, derived: 170.0, told: 200.0 }) == { value: 170.0, source: "derived" }
expect Told.resolve({ test: 0.0, measured: 0.0, derived: 0.0, told: 0.0 }) == { value: 0.0, source: "" }

# A strapless rider who only rides easy: her easy rides at 120 W derive an
# unjudged FTP of 114 W. Told 20 minutes at 200 W, an FTP of 190 W, she is
# scored against what she told; having told nothing, against the unjudged
# 114 W, labelled; a best above what she told replaces it.
expect Told.resolve({ test: 0.0, measured: 114.0, derived: -114.0, told: 190.0 }) == { value: 190.0, source: "self_reported" }
expect Told.resolve({ test: 0.0, measured: 114.0, derived: -114.0, told: 0.0 }) == { value: 114.0, source: "unjudged" }
expect Told.resolve({ test: 0.0, measured: 196.0, derived: -196.0, told: 190.0 }) == { value: 196.0, source: "unjudged" }
# a strapless rower on an erg, her easy rows at 108 W an unjudged FTP of
# 103 W, told 6 km in 24:00, an FTP of 192 W; a tie keeps the told one
expect Told.resolve({ test: 0.0, measured: 103.0, derived: -103.0, told: 192.0 }) == { value: 192.0, source: "self_reported" }
expect Told.resolve({ test: 0.0, measured: 192.0, derived: -192.0, told: 192.0 }) == { value: 192.0, source: "self_reported" }
# a marked test in force outranks a told effort: the higher of it and the
# unjudged derivation scores, named by which of them sets it
expect Told.resolve({ test: 150.0, measured: 170.0, derived: -170.0, told: 200.0 }) == { value: 170.0, source: "unjudged" }
expect Told.resolve({ test: 180.0, measured: 180.0, derived: -170.0, told: 200.0 }) == { value: 180.0, source: "test" }

# today's surfaces read the same rule, each value as it was read: a
# strapless rider's unjudged 114.3 W gives way to her told 190 W; told
# nothing, she reads 114.3 W, labelled unjudged; a judged derivation keeps
# its own value whatever was told; a pace compares in thousandths of a m/s
expect Told.resolve_today("power", { test: 0.0, derived: -114.3 }, 190.0) == { value: 190.0, source: "self_reported" }
expect Told.resolve_today("power", { test: 0.0, derived: -114.3 }, 0.0) == { value: 114.3, source: "unjudged" }
expect Told.resolve_today("power", { test: 0.0, derived: 114.3 }, 190.0) == { value: 114.3, source: "derived" }
expect Told.resolve_today("pace", { test: 0.0, derived: -3.0524 }, 3.0502) == { value: 3.0524, source: "unjudged" }
expect Told.resolve_today("pace", { test: 0.0, derived: -3.0504 }, 3.0502) == { value: 3.0502, source: "self_reported" }
expect Told.resolve_today("power", { test: 0.0, derived: 0.0 }, 0.0) == { value: 0.0, source: "" }

# a row proves more than a told effort when a marked test or a judged
# derivation scored it, or an unjudged derivation above the told threshold
# in the units both are stored in
expect {
	ride = { sport: "ride", signal: "power", population: "Ride", value: 190.0, effort_date: "2026-12-01" }
	run = { sport: "run", signal: "pace", population: "Run@outdoor", value: 3.17, effort_date: "2026-12-01" }
	Told.retires_sql(ride, "rm") == "(COALESCE(rm.ftp_source_used, '') IN ('test', 'derived') OR (COALESCE(rm.ftp_source_used, '') = 'unjudged' AND ROUND(rm.ftp_used * 1) > ROUND(:told_v_ride * 1)))"
		and Str.ends_with(Told.retires_sql(run, "rm"), "AND ROUND(rm.threshold_pace_used * 1000) > ROUND(:told_v_run * 1000)))")
		and Told.in_whole("power", 189.6) == 190 and Told.in_whole("pace", 3.1715) == 3172
}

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
		and Str.contains(pace, "ra.sport_family = 'Run' AND ${pop_of("ra")} = 'Run@outdoor' AND ra.start_local >= :told_d_run AND date(ra.start_local) <= date(a.start_local) AND (COALESCE(rm.pace_source_used, '') IN ('test', 'derived')")
		and Str.ends_with(pace, "THEN :told_v_run ELSE 0 END)")
}

# each sport's answer reads in its question's form, and `none` declines
expect {
	p = |sport, effort| Told.parse(sport, effort, "")
	ok = |r, rel, m, s, w|
		match r {
			Ok(x) => x.relation == rel and (x.metres - m).abs() < 0.001 and (x.seconds - s).abs() < 0.001 and (x.watts - w).abs() < 0.001
			Err(_) => Bool.False
		}
	ok(p("run", "5k/25:00"), Told.run_relation, 5000.0, 1500.0, 0.0)
		and ok(p("run", "5000m 32:00"), Told.run_relation, 5000.0, 1920.0, 0.0)
		and ok(p("run", "half/1:45:30"), Told.run_relation, 21097.5, 6330.0, 0.0)
		and ok(p("run", "mile/7:05"), Told.run_relation, 1609.344, 425.0, 0.0)
		and ok(p("ride", "20m/210W"), Told.ride_20_relation, 0.0, 1200.0, 210.0)
		and ok(p("ride", "1h 180"), Told.ride_60_relation, 0.0, 3600.0, 180.0)
		and ok(p("ride", "5min/280w"), Told.ride_20_relation, 0.0, 300.0, 280.0)
		and ok(p("row", "5000m/21:40"), Told.erg_pace_relation, 5000.0, 1300.0, 0.0)
		and ok(p("row", "20m/180W"), Told.erg_watts_relation, 0.0, 1200.0, 180.0)
		and ok(p("run", "NONE"), Told.declined, 0.0, 0.0, 0.0)
}

# a swim reads a 400 and a 200 in either order and in either pool's unit;
# one time reads and its relation refuses it; any other distance, or a 400
# and a 200 of two units, is refused as a swim's distances
expect {
	p = |effort| Told.parse("swim", effort, "")
	swim = |r, m, t400, t200|
		match r {
			Ok(x) => x.relation == Told.swim_relation and x.setting == "pool" and (x.metres - m).abs() < 0.001 and (x.seconds - t400).abs() < 0.001 and (x.seconds2 - t200).abs() < 0.001
			Err(_) => Bool.False
		}
	swim(p("400m/8:10,200m/3:50"), 400.0, 490.0, 230.0)
		and swim(p("200m 3:50 400m 8:10"), 400.0, 490.0, 230.0)
		and swim(p("400yd/7:00,200yd/3:20"), 365.76, 420.0, 200.0)
		and swim(p("400m/8:10"), 400.0, 490.0, 0.0)
		and p("1500m/25:00") == Err(SwimDistances)
		and p("400m/8:10,200yd/3:50") == Err(SwimDistances)
		and (Told.parse("swim", "400m/8:10,200m/3:50", "open water")).map_ok(|x| x.setting) == Ok("open water")
}

# an unreadable answer is refused as unreadable, a sport no question asks as
# that, and a run's distance in yards as unreadable
expect Told.parse("run", "five k in 25", "") == Err(BadEffort)
expect Told.parse("run", "5k/25", "") == Err(BadEffort)
expect Told.parse("run", "5k/25:61", "") == Err(BadEffort)
expect Told.parse("run", "400yd/1:30", "") == Err(BadEffort)
expect Told.parse("ride", "20m", "") == Err(BadEffort)
expect Told.parse("walk", "5k/50:00", "") == Err(BadSport)

# the words an athlete reads back: the effort, the threshold, and each
# refusal's code with what sets one instead
expect {
	w = |sport, effort| (Told.parse(sport, effort, "")) ?? Told.no_words
	Told.describe(w("run", "5k/25:00")) == "5 km in 25:00"
		and Told.describe(w("ride", "20m/230W")) == "20 minutes at 230 W"
		and Told.describe(w("ride", "60m/210W")) == "an hour at 210 W"
		and Told.describe(w("row", "6000m/24:00")) == "6 km in 24:00"
		and Told.describe(w("swim", "400m/7:00,200m/3:20")) == "a 400 in 7:00 and a 200 in 3:20"
		and Told.describe(w("run", "half/1:45:30")) == "a half marathon in 1:45:30"
		and Told.threshold_words("run", 3.17218) == "5:15 a km (3.17 m/s)"
		and Told.threshold_words("swim", 200.0 / 220.0) == "1:50 a 100 m (0.91 m/s)"
		and Told.threshold_words("ride", 218.5) == "219 W"
}
expect {
	w = |sport, effort| (Told.parse(sport, effort, "")) ?? Told.no_words
	code = |sport, effort|
		match Told.value(w(sport, effort), 1.0) {
			Ok(_) => "set"
			Err(r) => (Told.refusal(w(sport, effort), r)).code
		}
	code("run", "800m/4:10") == "effort_out_of_range"
		and code("run", "marathon/3:30:00") == "effort_out_of_range"
		and code("run", "5k/11:00") == "effort_implausible"
		and code("ride", "5m/280W") == "effort_out_of_range"
		and code("row", "2000m/8:10") == "effort_out_of_range"
		and code("swim", "400m/8:10") == "effort_out_of_range"
		and code("swim", "400m/6:40,200m/3:20") == "effort_implausible"
		and code("run", "2k/13:00") == "set"
		and Str.contains((Told.refusal(w("row", "2000m/8:10"), TooShort)).message, "A piece of 2 km in 8:10 lasts less than the 20 minutes")
}

# doctor's checks on a told ride of 20 minutes at 230 W (an FTP of 218.5 W):
# a best 20 minutes above the 230 W it allows is harder than it allows; one
# the heart rate calls hard below 91% of it is easier than the heart rate
# says; with no heart rate on any session, it is unchecked and says so
expect {
	w = (Told.parse("ride", "20m/230W", "")) ?? Told.no_words
	s = |day, best, z4| { day, best20: best, best400_s: 0.0, z4_s: z4 }
	none = { day: "", value: 0.0 }
	codes = |sessions| List.map(Told.checks({ words: w, value: 218.5, sessions, retired: none }, 0), |i| i.reason_code)
	codes([s("2026-12-10", 240.0, 0)]) == ["told_exceeded"]
		and codes([s("2026-12-10", 190.0, 400)]) == ["told_above_effort"]
		and codes([s("2026-12-10", 200.0, 400)]) == []
		and codes([s("2026-12-10", 190.0, 100)]) == []
		and codes([s("2026-12-10", 190.0, -1)]) == ["told_unjudged"]
		and codes([]) == []
		and codes([s("2026-12-10", 240.0, -1)]) == ["told_exceeded", "told_unjudged"]
}

# a told 5 km in 25:00 allows 20 minutes at Riegel's speed for them, 3.38 m/s;
# a best 20 minutes faster is harder than it allows, and one the heart rate
# calls hard under 88% of the threshold speed is easier than it says
expect {
	w = (Told.parse("run", "5k/25:00", "")) ?? Told.no_words
	v = (Told.value(w, 1.0)) ?? 0.0
	s = |best, z4| { day: "2026-12-10", best20: best, best400_s: 0.0, z4_s: z4 }
	codes = |sessions| List.map(Told.checks({ words: w, value: v, sessions, retired: { day: "", value: 0.0 } }, 0), |i| i.reason_code)
	(Told.riegel_speed_at(5000.0, 1500.0, 1200.0) - 3.3757).abs() < 0.0005
		and codes([s(3.40, 0)]) == ["told_exceeded"]
		and codes([s(0.85 * v, 400)]) == ["told_above_effort"]
		and codes([s(0.95 * v, 400)]) == []
}

# a told 400 in 7:00 and 200 in 3:20: a hard 400 m faster than 7:00 is harder
# than it allows, and a hard swim whose 400 m is slower than the told critical
# swim speed is easier than the heart rate says
expect {
	w = (Told.parse("swim", "400m/7:00,200m/3:20", "")) ?? Told.no_words
	s = |t400, z4| { day: "2026-12-10", best20: 0.0, best400_s: t400, z4_s: z4 }
	codes = |sessions| List.map(Told.checks({ words: w, value: 200.0 / 220.0, sessions, retired: { day: "", value: 0.0 } }, 0), |i| i.reason_code)
	codes([s(400.0, 0)]) == ["told_exceeded"] and codes([s(460.0, 400)]) == ["told_above_effort"] and codes([s(430.0, 400)]) == []
}

# for 28 days after it is replaced, a told effort is named with the one that
# replaced it, the difference and how many sessions it scored; then no more,
# and the in-force checks stop with its retirement
expect {
	w = (Told.parse("ride", "20m/230W", "")) ?? Told.no_words
	day = Dates.date_str_to_days("2026-12-01") ?? 0
	s = { day: "2026-11-20", best20: 240.0, best400_s: 0.0, z4_s: 0 }
	at = |today| Told.checks({ words: w, value: 218.5, sessions: [s, s], retired: { day: "2026-12-01", value: 207.6 } }, today)
	match at(day + 10) {
		[i] => i.reason_code == "told_retired" and Str.contains(i.evidence, "replaced on 2026-12-01 by a measured one of 208 W, 5.0% lower; the 2 sessions before it")
		_ => Bool.False
	}
		and at(day + 29) == []
}

# a threshold code names its source by its sign and parity: 190 W told is
# -380, an unjudged 2.860 m/s is 5721, a judged one 5720, none 0
expect Told.source_of_code(-380) == "self_reported" and Told.source_of_code(5721) == "unjudged" and Told.source_of_code(5720) == "derived" and Told.source_of_code(0) == ""
