import Curves
import Dates
import Intensity
import Metrics
import Pace
import Scoring
import core.Laps
import core.Series
import core.Sports
Thresholds :: [].{
	# ── thresholds ──────────────────────────────────────────────────────
	# Derived FTP, whether a window of sessions holds threshold evidence
	# (ADR 0024), threshold tests (ADR 0020), critical swim speed, and the
	# relations that turn a told effort into a threshold (ADR 0032). Pure:
	# no I/O.

	# The config key name for a sport's threshold PACE, as a SPEED in m/s (the pace
	# engine works in speeds): per-sport `threshold_pace_<sport>` (threshold_pace_run,
	# ...), built from the sport name, no hardcoded list. No such config key is read:
	# the threshold is derived from a stored best-sustained-pace column
	# (Analyze.period_threshold_sql stores threshold_pace_used) — see the known_key
	# note in Config.roc. Only its expects call this helper.
	threshold_pace_key : Str -> Str
	threshold_pace_key = |sport|
		"threshold_pace_${Str.with_ascii_lowercased(sport)}"

	# ── derived FTP ─────────────────────────────────────────────────────
	# Invariant: FTP is derived from power history, never configured.
	# The standard 95% of the 20-min best. One Roc constant — the SQL twins in Analyze's
	# period_ftp_sql / period_threshold_sql spell it again, as SQL must. Used by the
	# per-sport derive (Db.derive_sport_ftp!) and the summary display.
	ftp_from_best_20min : F64 -> F64
	ftp_from_best_20min = |best_20min| best_20min * 0.95

	# ── whether a window of sessions holds threshold evidence ───────────
	# A derived threshold is 0.95 x the highest 20-minute best in its window, and
	# the formula assumes that window holds a threshold-level effort. For an athlete
	# who does a sport only easily it does not: the highest best is their Z2 output,
	# and a threshold derived from it classes easy sessions as hard and scales every
	# intensity factor up. So each session's best 20-minute window is judged by the
	# heart rate the session recorded over it, under the sport's own zones, and a
	# threshold is derived only from a window of sessions that holds the evidence:
	#
	#   a session's effort  the seconds of its best window whose in-band HR sits
	#                       above the Z3 ceiling, in Z4 or Z5 by zone_of's
	#                       boundaries; unjudged when HR covers less than half
	#                       of the window. One window per session: the power
	#                       best's when the session has one, else the speed
	#                       best's, so both derivations read one judgement.
	#   hard                at least effort_hard_s of those seconds.
	#   evidence            at least one session in the window that carries a
	#                       best on the derivation's signal is hard, or none of
	#                       them is judged at all.
	#
	# With evidence the threshold is the MAX over every best in the window, hard,
	# not hard and unjudged alike: more power at a lower heart rate is evidence of
	# a higher threshold, never of a lower one, so the gate can remove a threshold
	# and cannot lower one. Without evidence the threshold is unknown. A power
	# window with no HR in it at all still derives, so an athlete who never
	# wears a strap still scores by power; a pace window with none needs its
	# bests' own contrast (pace_evidence_sql). Either threshold is unjudged
	# (unjudged_sql below), and a told effort outranks it. One judged session
	# in the window makes heart rate the judge of all of it.
	#
	# Seconds above the line rather than a mean, because heart rate trails work by
	# a minute or more: over an interval-shaped best, HR reaches Z4 late in every
	# rep and falls between them, so the mean of a genuinely hard window can sit in
	# Z3 or lower while its time above the line accumulates rep by rep. Steady easy
	# or moderate work does not take HR above the Z3 ceiling at all. Five minutes,
	# a quarter of the window, is more than one surge holds HR up for, so a single
	# sprint inside an easy session does not qualify it. The lag of heart rate
	# behind work only removes seconds from the count, and one hard session in a
	# window is enough.
	#
	# `hr_1s` is the session's valid-HR stream at one sample per second, each
	# sample held to the next across the gaps its recording bridges (held_bound):
	# the 1 Hz fill bound on a recording sampled every second or few, up to
	# max_sample_gap_s on a sparse one. A count of samples is a count of covered
	# seconds. A held second carries the heart rate recorded at the start of its
	# interval, so a crossing of the Z3 ceiling is counted at the sample after it
	# and may lie anywhere in the interval before that sample: the count is off by
	# up to one sample interval per crossing, in either direction. At 1 Hz that is
	# nothing. On a sparse recording a window can read hard or not hard by those
	# seconds; the line is ten times the longest interval a recording bridges, so
	# the error is a small share of it unless heart rate crosses the ceiling many
	# times.
	effort_hard_s : U64
	effort_hard_s = 300

	effort_seconds : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, Metrics.ZoneBounds -> [Seconds(U64), Unjudged]
	effort_seconds = |hr_1s, window, zb| seconds_from_zone(hr_1s, window, zb, 4)

	# The seconds of `window` whose heart rate sits in zone `from` or above,
	# unjudged when heart rate covers less than half of the window.
	seconds_from_zone : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, Metrics.ZoneBounds, U8 -> [Seconds(U64), Unjudged]
	seconds_from_zone = |hr_1s, window, zb, from| {
		span = window.last_t - window.first_t + 1
		inside = List.keep_if(hr_1s, |p| p.t >= window.first_t and p.t <= window.last_t)
		if span <= 0 or (List.len(inside)).to_i64_wrap() * 2 < span {
			Unjudged
		} else {
			Seconds(List.len(List.keep_if(inside, |p| Metrics.zone_of(p.v, zb) >= from)))
		}
	}

	judge_effort : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, Metrics.ZoneBounds -> [Hard, NotHard, Unjudged]
	judge_effort = |hr_1s, window, zb|
		match effort_seconds(hr_1s, window, zb) {
			Seconds(s) => if (s >= effort_hard_s) Hard else NotHard
			Unjudged => Unjudged
		}

	# ── whether a 5- or 10-minute best was all-out ──────────────────────
	# A critical power or critical speed fit describes maximal efforts, so
	# each of its 5- and 10-minute rungs stands only on a best that was one.
	# An effort of 3 to 20 minutes held to exhaustion lies in the severe
	# intensity domain, above critical power, where oxygen uptake and heart
	# rate do not settle but rise towards their maxima until the effort ends;
	# below critical power, where a threshold or tempo effort sits, they
	# settle (Poole, Ward, Gardner and Whipp, "Metabolic and respiratory
	# profile of the upper limit for prolonged exercise in man", Ergonomics
	# 1988; Jones, Vanhatalo, Burnley, Morton and Poole, "Critical power:
	# implications for determination of VO2max and exercise tolerance", Med
	# Sci Sports Exerc 2010; Poole, Burnley, Vanhatalo, Rossiter and Jones,
	# "Critical power: an important fatigue threshold in exercise
	# physiology", Med Sci Sports Exerc 2016). The line between them on a
	# heart rate is the threshold heart rate, which the zones place at the
	# Z4 ceiling (core ZoneSource, after Friel), so a best's evidence is the
	# seconds of its own window whose heart rate sits in Z5, above that
	# ceiling, unjudged when heart rate covers less than half the window.
	# Every session is judged against the zones configured today, as ADR
	# 0024's Consequences state for the 20-minute judgement: zones carry no
	# history, so a session from a year of other zones is read by today's.
	#
	# Heart rate trails the work: from an easy level it takes a minute or
	# more to pass the threshold heart rate at the start of a short effort,
	# so even an all-out 5 minutes cannot hold its whole window above the
	# line. A best is all-out when half its window's wall span or more sits
	# above the line, 150 s of a power best's 5 minutes and 300 s of its 10,
	# which leaves the other half for that rise. A power best spans exactly
	# its rung (Curves.best_window_1s skips a window across a pause); a speed
	# best is read on moving time and can span more wall seconds than its
	# rung, across short stops or between a sparse recording's samples, and
	# its line is half of that span, so stops in it never lower the share of
	# it heart rate must hold. The half, and the allowance for the lag it
	# makes, are a labelled best approximation (ADR 0026). A 5- or 10-minute
	# stretch of a threshold ride holds heart rate at or under the line and
	# is not all-out. A stretch of a longer all-out effort can hold it above
	# the line, and the rule cannot tell such a stretch from an effort of its
	# own; core Fit's capacity and consistency grounds stay the check on a
	# fit through one.
	#
	# The sources measure cycling and running. A swim's heart rate reads
	# lower than a land sport's at the same relative effort, and a wrist
	# sensor reads lower still in the water (ADR 0024's update for swims), so
	# the line would refuse every swim's short bests and leave its critical
	# speed absent for good. A swim's 5- and 10-minute speed bests are
	# therefore judged by their session's best 20 minutes, as before, and a
	# swimmer's threshold has its own route through critical swim speed.
	all_out_seconds : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, Metrics.ZoneBounds -> [Seconds(U64), Unjudged]
	all_out_seconds = |hr_1s, window, zb| seconds_from_zone(hr_1s, window, zb, 5)

	# whether `seconds` of Z5 heart rate make a best all-out over a window of
	# `span_s` wall seconds: half of them or more. Its SQL twin is
	# all_out_sql.
	all_out : U64, U64 -> Bool
	all_out = |seconds, span_s| seconds * 2 >= span_s

	# all_out over a stored seconds column and a span, each a SQL expression
	all_out_sql : Str, Str -> Str
	all_out_sql = |seconds, span| "(${seconds} * 2 >= ${span})"

	judge_all_out : List({ t : I64, v : F64 }), { first_t : I64, last_t : I64 }, Metrics.ZoneBounds -> [AllOut, NotAllOut, Unjudged]
	judge_all_out = |hr_1s, window, zb|
		match all_out_seconds(hr_1s, window, zb) {
			Seconds(s) => if (all_out(s, (window.last_t - window.first_t + 1).to_u64_wrap())) AllOut else NotAllOut
			Unjudged => Unjudged
		}

	# The SQL condition, inside an aggregate over a window of sessions, under which
	# that window holds threshold evidence: `best` names the derivation's best column
	# and `effort` the stored seconds of Z4+ HR (NULL when unjudged). Only sessions
	# that carry a best on the derivation's signal speak for it.
	threshold_evidence_sql : Str, Str -> Str
	threshold_evidence_sql = |best, effort|
		"(SUM(CASE WHEN COALESCE(${best}, 0) > 0 AND ${effort} >= ${effort_hard_s.to_str()} THEN 1 ELSE 0 END) > 0 OR ${unjudged_sql(best, effort)})"

	expect threshold_evidence_sql("b", "e") == "(SUM(CASE WHEN COALESCE(b, 0) > 0 AND e >= 300 THEN 1 ELSE 0 END) > 0 OR COUNT(CASE WHEN COALESCE(b, 0) > 0 THEN e END) = 0)"

	# A pace window none of whose bests heart rate judged holds evidence only
	# when its fastest 20 minutes stand clearly above the window's easy
	# running. Without heart rate, speed is the only witness, and an
	# easy-only window's fastest best is its easy pace: derived from it, the
	# threshold reads every easy run as moderate or hard. A threshold derived
	# from a window must therefore read the window's easy runs as easy by the
	# run family's pace bands (Intensity.run_easy_below, Friel's top of zone 2
	# at 0.88 of threshold speed): at least a quarter of its continuous runs'
	# 20-minute bests, their lower quartile, must lie below 0.88 x 0.95 of
	# its fastest best, so the fastest stands at least 1 / 0.836, about 1.2
	# times, above them. Endurance athletes run most of their sessions easy,
	# about four in five (Seiler 2010, doi.org/10.1123/ijspp.5.3.276), so a
	# quarter still finds the easy runs in a short window after a break,
	# where a hard and a moderate run can be half of it, while one slow jog
	# among easy runs does not make the easy pace a hard effort.
	#
	# A run/walk stands for no easy pace. Its best 20 minutes hold its walks,
	# and the working and resting reader (WorkRest) finds its walk breaks but
	# reads a slow runner's running, close to her walking, a little slow: by
	# either, a run/walk reads slower than the same runner's continuous jog,
	# which would then stand as the hard effort. So the sessions the reader
	# read as run/walks (`work_run_walk`) are left out of the comparison, the
	# fastest included, and a window with no continuous run holds no
	# evidence. The quarter and the line are a labelled best approximation
	# (ADR 0026), read from the athlete's own window rather than a population
	# figure. It cannot tell a tempo run from a threshold effort: a tempo run
	# that far above the easy runs stands as evidence, and the threshold then
	# derives from the tempo's pace, below the athlete's own.
	pace_contrast : F64
	pace_contrast = 0.95 * Intensity.run_easy_below

	# One session of a window as the contrast reads it: its 20-minute speed
	# best and whether the working and resting reader read it as a run/walk.
	ContrastSession : { best : F64, run_walk : Bool }

	# The fastest best and the lower quartile of the bests of a window's
	# continuous runs, 0 each with none: what pace_contrast_holds reads.
	contrast_window : List(ContrastSession) -> { fastest : F64, quartile : F64 }
	contrast_window = |sessions| {
		bests = List.map(List.keep_if(sessions, |s| !(s.run_walk) and s.best > 0.0), |s| s.best)
		in_order = (List.fold(bests, { ok: True, prev: 0.0.F64 }, |acc, v| { ok: acc.ok and v >= acc.prev, prev: v })).ok
		ascending = if (in_order) bests else List.sort_with(bests, |a, b| if (a < b) Before else if (a > b) After else Same)
		{ fastest: List.last(ascending) ?? 0.0, quartile: lower_quartile(ascending) }
	}

	# whether a window's fastest continuous 20-minute best stands above the
	# lower quartile of its continuous runs' bests by the contrast; never
	# with no continuous run. The SQL twin is pace_contrast_sql.
	pace_contrast_holds : F64, F64 -> Bool
	pace_contrast_holds = |fastest, quartile| fastest > 0.0 and quartile > 0.0 and quartile < pace_contrast * fastest

	# The evidence of a pace derivation: threshold_evidence_sql's, with its
	# arm for a window no heart rate judged holding only when the window's
	# continuous runs also hold the contrast (pace_contrast_sql over
	# `window`, a FROM and WHERE naming the same window with aliases of its
	# own).
	pace_evidence_sql : Str, Str, Str -> Str
	pace_evidence_sql = |best, effort, window|
		"(SUM(CASE WHEN COALESCE(${best}, 0) > 0 AND ${effort} >= ${effort_hard_s.to_str()} THEN 1 ELSE 0 END) > 0 OR (${unjudged_sql(best, effort)} AND ${pace_contrast_sql(window)}))"

	# ── an unjudged threshold ───────────────────────────────────────────
	# A derived threshold is unjudged when heart rate judged none of the
	# bests on its signal in the window it derives over and no marked test
	# sets it. Such a window holds evidence only by the arm of the rule above
	# that reads no heart rate, so nothing in it says its fastest best was
	# hard: an athlete who never wears a strap and only trains easy derives a
	# threshold from her easy output. Each population reaches it by its own
	# rule:
	#
	#   power   rides indoors and out, rows on an erg (measured watts or the
	#           Concept2 watts their pace restates), rows on the water and
	#           any other family with metered power: unjudged whenever no
	#           best in the window carries heart rate over half its window,
	#           whatever the spread of the bests.
	#   pace    road runs, treadmill runs, trail runs and every other sport
	#           whose speed scores: a window heart rate judged none of
	#           derives only when its continuous runs hold the contrast
	#           (pace_contrast_sql), and a threshold derived so is unjudged,
	#           since the contrast cannot tell a tempo run from a threshold
	#           effort.
	#   swims   never: critical swim speed counts only the efforts of swims
	#           heart rate judged hard (swim_hard, swim_effort_ends), so a
	#           swim window heart rate judged none of derives nothing.
	#
	# An unjudged threshold still scores an athlete who told stride nothing,
	# under the source `unjudged`. A told effort (ADR 0032) outranks it while
	# the told threshold is at least the unjudged one (Told.resolve), and
	# setup still asks for an effort in its sport
	# (Sports.unmeasured_told_sports_sql).
	#
	# The SQL condition, inside an aggregate over a window of sessions, under
	# which heart rate judged none of its bests: `best` names the best column
	# and `effort` the stored seconds of Z4+ HR, NULL where unjudged.
	unjudged_sql : Str, Str -> Str
	unjudged_sql = |best, effort| "COUNT(CASE WHEN COALESCE(${best}, 0) > 0 THEN ${effort} END) = 0"

	# unjudged_sql over a window's count of bests heart rate judged
	# (Health.Window's `judged`), for a population that is not swimming
	unjudged_window : I64 -> Bool
	unjudged_window = |judged| judged == 0

	# The factor a derivation's window sets its threshold by, signed: 0.95
	# where heart rate judged a best in it and -0.95 where it judged none, so
	# one aggregate carries both the threshold, its magnitude, and whether it
	# is unjudged, its sign.
	signed_factor_sql : Str, Str -> Str
	signed_factor_sql = |best, effort| "(CASE WHEN ${unjudged_sql(best, effort)} THEN -0.95 ELSE 0.95 END)"

	expect unjudged_window(0) and !(unjudged_window(2))
	expect signed_factor_sql("b", "e") == "(CASE WHEN COUNT(CASE WHEN COALESCE(b, 0) > 0 THEN e END) = 0 THEN -0.95 ELSE 0.95 END)"

	# The SQL twin of pace_contrast_holds over contrast_window: among the
	# window's continuous runs with a 20-minute speed best, at least one and
	# at least a quarter lie below pace_contrast x the fastest of them.
	# `window` is a FROM and WHERE whose activity_metrics rows are aliased
	# `pc`.
	pace_contrast_sql : Str -> Str
	pace_contrast_sql = |window|
		"(SELECT COUNT(*) > 0 AND 4 * SUM(CASE WHEN c.b < ${pace_contrast.to_str()} * c.mx THEN 1 ELSE 0 END) >= COUNT(*) FROM (SELECT pc.best_20min_speed AS b, MAX(pc.best_20min_speed) OVER () AS mx ${window} AND COALESCE(pc.best_20min_speed, 0) > 0 AND ${continuous_sql("pc")}) c)"

	# whether an activity_metrics row `m` is not a run/walk: the reader read
	# it otherwise, or did not read it
	continuous_sql : Str -> Str
	continuous_sql = |m| "COALESCE(${m}.work_run_walk, 0) = 0"

	# The lower quartile of a list of speeds, the one at a quarter of the
	# count rounded up, read from the list ascending, 0 with none.
	lower_quartile : List(F64) -> F64
	lower_quartile = |ascending| if (List.is_empty(ascending)) 0.0 else List.get(ascending, (List.len(ascending) - 1) // 4) ?? 0.0

	# zones for the expects below
	expect_zb : Metrics.ZoneBounds
	expect_zb = { z1_max: 120.0, z2_max: 145.0, z3_max: 158.0, z4_max: 168.0 }

	# a 20-minute window of 1 Hz HR whose value is f(second)
	hr_window : (I64 -> F64) -> List({ t : I64, v : F64 })
	hr_window = |f| List.map(int_range(0, 1200), |t| { t, v: f(t) })

	expect {
		# a window held in Z4 is hard; the same window held in Z2 is not
		w = { first_t: 0, last_t: 1199 }
		judge_effort(hr_window(|_| 165.0), w, expect_zb) == Hard
			and judge_effort(hr_window(|_| 135.0), w, expect_zb) == NotHard
	}

	expect {
		# the boundaries: exactly effort_hard_s seconds above the Z3 ceiling is hard,
		# one fewer is not; and HR exactly AT the ceiling is Z3, so it counts for nothing
		w = { first_t: 0, last_t: 1199 }
		at_line = hr_window(|t| if (t < 300) 158.0 else 140.0)
		enough = hr_window(|t| if (t < 300) 159.0 else 140.0)
		short = hr_window(|t| if (t < 299) 159.0 else 140.0)
		judge_effort(at_line, w, expect_zb) == NotHard
			and judge_effort(enough, w, expect_zb) == Hard
			and judge_effort(short, w, expect_zb) == NotHard
	}

	expect {
		# intervals: HR climbs through every 3-minute rep and reaches Z4 only in its
		# last 100 s, then drops in the recovery. The window's MEAN sits in Z3, and
		# its four reps still hold 400 s above the line
		w = { first_t: 0, last_t: 1199 }
		reps = hr_window(|t| if (t % 300 >= 80 and t % 300 < 180) 162.0 else 150.0)
		mean_hr = List.fold(reps, 0.0, |acc, p| acc + p.v) / 1200.0
		mean_hr <= 158.0 and effort_seconds(reps, w, expect_zb) == Seconds(400) and judge_effort(reps, w, expect_zb) == Hard
	}

	expect {
		# one two-minute surge inside an easy window is not a hard window
		w = { first_t: 0, last_t: 1199 }
		surge = hr_window(|t| if (t >= 600 and t < 720) 170.0 else 135.0)
		judge_effort(surge, w, expect_zb) == NotHard
	}

	expect {
		# the window is read where it sits in the session: hard HR before it does
		# not qualify an easy window, and the hard stretch itself does qualify
		hr = List.map(int_range(0, 3000), |t| { t, v: if (t < 1500) 170.0 else 130.0 })
		judge_effort(hr, { first_t: 1600, last_t: 2799 }, expect_zb) == NotHard
			and judge_effort(hr, { first_t: 0, last_t: 1199 }, expect_zb) == Hard
	}

	# a heart rate that trails a step in effort at `start` from `from` to
	# `to` bpm, closing on it with a 30-second time constant
	lagged : I64, F64, F64 -> (I64 -> F64)
	lagged = |start, from, to| |t| if (t < start) from else to - (to - from) * euler.pow((start - t).to_f64() / 30.0)

	euler : F64
	euler = 2.718281828459045

	expect {
		# a threshold ride: 20 minutes at threshold power, its heart rate
		# trailing up from easy to 165, under the Z4 ceiling of 168. Its best
		# 20 minutes are hard, and neither its 5- nor its 10-minute stretch is
		# all-out, wherever in the effort it sits
		hr = List.map(int_range(0, 2400), |t| { t, v: lagged(600, 128.0, 165.0)(t) })
		judge_effort(hr, { first_t: 600, last_t: 1799 }, expect_zb) == Hard
			and judge_all_out(hr, { first_t: 600, last_t: 899 }, expect_zb) == NotAllOut
			and judge_all_out(hr, { first_t: 1500, last_t: 1799 }, expect_zb) == NotAllOut
			and judge_all_out(hr, { first_t: 1200, last_t: 1799 }, expect_zb) == NotAllOut
	}

	expect {
		# an all-out 5 minutes from easy riding: heart rate trails up to 174
		# and spends its first minute under the Z4 ceiling, yet holds more than
		# half the window above it; an all-out 10 minutes the same
		hr = List.map(int_range(0, 2400), |t| { t, v: lagged(600, 128.0, 174.0)(t) })
		judge_all_out(hr, { first_t: 600, last_t: 899 }, expect_zb) == AllOut
			and judge_all_out(hr, { first_t: 600, last_t: 1199 }, expect_zb) == AllOut
			and all_out_seconds(hr, { first_t: 600, last_t: 899 }, expect_zb) != Seconds(300)
	}

	expect {
		# the boundaries: half the window above the Z4 ceiling is all-out, one
		# second fewer is not, heart rate exactly AT the ceiling counts for
		# nothing, and a window heart rate covers less than half of is unjudged
		w = { first_t: 0, last_t: 299 }
		five = |f| List.map(int_range(0, 300), |t| { t, v: f(t) })
		judge_all_out(five(|t| if (t < 150) 169.0 else 160.0), w, expect_zb) == AllOut
			and judge_all_out(five(|t| if (t < 149) 169.0 else 160.0), w, expect_zb) == NotAllOut
			and judge_all_out(five(|_| 168.0), w, expect_zb) == NotAllOut
			and judge_all_out(List.keep_if(five(|_| 175.0), |p| p.t < 149), w, expect_zb) == Unjudged
			and all_out(300, 600) and !(all_out(299, 600))
	}

	expect {
		# a speed best read on moving time across a 60-second stop spans 360
		# wall seconds: 160 s above the Z4 ceiling are more than half of its
		# 5-minute rung and less than half of its span, so it is not all-out,
		# while the same 160 s over a window of exactly 300 s are
		stopped = List.map(int_range(0, 360), |t| { t, v: if (t < 160) 172.0 else 160.0 })
		judge_all_out(stopped, { first_t: 0, last_t: 359 }, expect_zb) == NotAllOut
			and judge_all_out(stopped, { first_t: 0, last_t: 299 }, expect_zb) == AllOut
	}

	expect {
		# coverage: HR over less than half the window's seconds cannot judge it,
		# HR over half of them can, and no HR at all is unjudged too
		w = { first_t: 0, last_t: 1199 }
		thin = List.map(int_range(0, 599), |t| { t, v: 170.0 })
		half = List.map(int_range(0, 600), |t| { t, v: 170.0 })
		judge_effort(thin, w, expect_zb) == Unjudged
			and judge_effort(half, w, expect_zb) == Hard
			and judge_effort([], w, expect_zb) == Unjudged
	}

	expect {
		# the sport's own zones decide: the same 150 bpm is Z3 under the global set
		# and Z4 under a rowing set whose Z3 ceiling is 145
		rowing = { z1_max: 115.0, z2_max: 135.0, z3_max: 145.0, z4_max: 160.0 }
		hr = hr_window(|_| 150.0)
		w = { first_t: 0, last_t: 1199 }
		judge_effort(hr, w, expect_zb) == NotHard and judge_effort(hr, w, rowing) == Hard
	}

	expect {
		# the best window reports where it sits: the fast stretch, not the first
		# window, and of two equal windows the earlier
		pairs = List.map(int_range(0, 30), |t| { t, v: if (t >= 10 and t < 20) 5.0 else 2.0 })
		match Curves.best_window_1s(pairs, 5) {
			Ok(b) => b.first_t == 10 and b.last_t == 14 and (b.mean - 5.0).abs() < 0.001
			Err(_) => Bool.False
		}
	}

	expect {
		# on the moving axis a stall shorter than the break is stitched, so the
		# best window spans more WALL seconds than its length, and it reports them:
		# five fast seconds at 10, 11, 12, 16 and 17
		fast = |t| t >= 10 and t <= 17
		pairs = List.map(List.keep_if(int_range(0, 26), |t| t < 13 or t > 15), |t| { t, v: if (fast(t)) 5.0 else 2.0 })
		match Curves.best_window_moving_within(pairs, 5, 30) {
			Ok(b) => b.first_t == 10 and b.last_t == 17 and (b.mean - 5.0).abs() < 0.001
			Err(_) => Bool.False
		}
	}

	# [lo, hi) as whole seconds, for the expects above
	int_range : I64, I64 -> List(I64)
	int_range = |lo, hi| if (hi <= lo) [] else Iter.fold((0.U64..<(hi - lo).to_u64_wrap()).iter(), [], |acc, i| List.append(acc, lo + i.to_i64_wrap()))

	# ── threshold tests ─────────────────────────────────────────────────
	# A session the athlete marks as a test was ridden, run or swum all-out on
	# purpose, so the threshold it yields outranks the rolling derivation, which
	# only ever sees whatever efforts happened. Each kind names the signal its
	# threshold lives on: power is watts and pools per sport FAMILY (as the derived
	# FTP does), pace is a speed in m/s and pools per sport TYPE (as the derived
	# threshold pace does), and hr is a lactate-threshold heart rate in bpm, which
	# changes scoring only when the athlete applies it to their zones.
	test_kinds : List(Str)
	test_kinds = ["ftp20", "ramp", "cp3-12", "tt30", "css", "5k", "3k"]

	test_signal : Str -> Try(Str, [UnknownKind])
	test_signal = |kind|
		if (kind == "ftp20" or kind == "ramp" or kind == "cp3-12")
			Ok("power")
		else if (kind == "css" or kind == "5k" or kind == "3k")
			Ok("pace")
		else if (kind == "tt30")
			Ok("hr")
		else
			Err(UnknownKind)

	# A test sets its population's threshold for this many days from its own date.
	# Inside that span the higher of the test and the derivation is in force, so a
	# stronger derived estimate still wins; past it the derivation alone returns,
	# so an old test cannot hold a detrained athlete's threshold up indefinitely.
	test_in_force_days : I64
	test_in_force_days = 90

	# the higher of a test's threshold and the derived one, the value in force
	# while the test is: a test of 0 (none in force) leaves the derivation
	threshold_with_test : F64, F64 -> F64
	threshold_with_test = |derived, test| if (test > derived) test else derived

	# Whether a test in force sets the power threshold reported beside it rather
	# than the derivation: the test is there (above 0) and, in the whole watts
	# every surface shows, at least the derivation. The one rule `summary`,
	# `power-curve`, `zones` and `doctor` read, so a tie names the test on
	# every surface.
	test_sets_threshold : F64, F64 -> Bool
	test_sets_threshold = |test, derived| {
		whole = |w| (w.round_to_i64_try().ok_or(0)).to_f64()
		test > 0.0 and whole(test) >= whole(derived)
	}

	expect test_sets_threshold(200.4, 200.2) and test_sets_threshold(200.0, 199.6) and test_sets_threshold(230.0, 210.0)
	# a tie in whole watts, and one only rounding makes, name the test
	expect test_sets_threshold(209.0, 209.0) and test_sets_threshold(200.4, 200.45)
	expect !(test_sets_threshold(0.0, 0.0)) and !(test_sets_threshold(199.0, 200.0)) and !(test_sets_threshold(200.2, 200.6))

	# ramp test: 75% of the best one-minute power, the ratio ramp protocols publish
	ramp_threshold : F64 -> F64
	ramp_threshold = |best_1min| best_1min * 0.75

	# two-point critical power from all-out 3- and 12-minute efforts: the line
	# P(t) = W'/t + CP through both points, solved for its intercept. A 12-minute
	# best at or above the 3-minute one has no positive W' and no physical CP.
	cp_two_point : F64, F64 -> Try(F64, [Implausible])
	cp_two_point = |p3, p12|
		if p12 > 0.0 and p3 > p12 {
			cp = (p12 * 720.0 - p3 * 180.0) / 540.0
			if (cp > 0.0) Ok(cp) else Err(Implausible)
		} else
			Err(Implausible)

	# critical swim speed (m/s) from all-out 400 m and 200 m times, by the
	# rules every CSS is held to (css_pair): the 200 m that separates them
	# divided by the time that separates them
	css_speed : F64, F64 -> Try(F64, [Implausible])
	css_speed = |t400, t200| css_pair(t400, t200).map_err(|_| Implausible)

	# Critical swim speed is the slope of the distance-time line through
	# maximal swims, d = CS x t + D' (Wakayoshi et al. 1992,
	# doi.org/10.1007/BF00717953); through an all-out 400 m and 200 m alone
	# it is (400 - 200) / (t400 - t200), and swimming at it held blood
	# lactate steady (Wakayoshi et al. 1993, doi.org/10.1007/BF00863406).
	# Both swims are maximal: the line runs through all-out efforts, and
	# a slower 400 m lowers the result while a slower 200 m raises it. A
	# marked `css` test is that method. The derived swim threshold is its
	# approximation from training: the same formula through a 400 m effort
	# and a 200 m effort from a window's sessions, each effort judged hard on
	# its own (swim_effort_ends), which stand in for the all-out swims. A
	# hard effort is not an all-out one, and which of the two falls further
	# short of all-out sets whether the result reads above or below the
	# swimmer's CSS.
	#
	# The two must be separate efforts, as the test's two swims are: a 400 m
	# effort is a stretch between rests that covers 400 m, and a 200 m effort
	# a stretch that covers 200 m and ends before 400 m (effort_cover_s), so
	# no 200 m is a part of a 400 m or of any longer swim. The fastest 200 m
	# inside a steady 1,500 m is that swim's pace drifting, not a second
	# effort, and paired with the swim's own 400 m it would give the steady
	# pace back as critical speed. The window derives only when at least two
	# of its sessions hold a 400 m effort, the two-session rule of every
	# derivation, and when it holds a 200 m effort (css_window_pair names the
	# pair it reads), and only from a pair passing css_derived_pair.
	# `covers400` holds each session's fastest 400 m effort and `covers200`
	# each session's fastest 200 m effort, in seconds, 0 where a session has
	# none, the two lists in one order of sessions.
	css_window : List(F64), List(F64) -> Try(F64, [TooFew, NotHard, NotAllOut, Implausible])
	css_window = |covers400, covers200| {
		p = css_window_pair(covers400, covers200)?
		css_derived_pair(p.t400, p.t200)
	}

	# The 400 m and 200 m a window's CSS is read from. One swim's own pair
	# comes first: a CSS protocol swims both distances in one session, a
	# rest between them, so both are swum on one day's form, where the
	# window's fastest 400 m and fastest 200 m may lie up to 60 days apart.
	# Among the sessions whose own pair passes css_derived_pair it takes the
	# one giving the fastest CSS, which is never faster than that session's
	# 400 m (t400 - t200 is at least half of t400 by the pace gap), and ties
	# go to the earlier session. With no such session the pair is the
	# window's fastest 400 m and fastest 200 m, `same_session` False, which
	# css_derived_pair then passes or refuses. TooFew with fewer than two
	# sessions holding a 400 m effort or none holding a 200 m effort.
	CssPair : { t400 : F64, t200 : F64, same_session : Bool }

	css_window_pair : List(F64), List(F64) -> Try(CssPair, [TooFew])
	css_window_pair = |covers400, covers200| {
		least = |xs| List.fold(xs, -1.0, |m, x| if (x > 0.0 and (m < 0.0 or x < m)) x else m)
		t200 = least(covers200)
		if List.len(List.keep_if(covers400, |x| x > 0.0)) < 2 or t200 <= 0.0 {
			Err(TooFew)
		} else {
			own = List.map2(covers400, covers200, |a, b| { t400: a, t200: b, same_session: Bool.True })
			passing = List.keep_if(own, |p| p.t400 > 0.0 and p.t200 > 0.0 and css_derived_pair(p.t400, p.t200).is_ok())
			cross = { t400: least(covers400), t200, same_session: Bool.False }
			Ok(List.fold(passing, cross, |best, p| if (!(best.same_session) or p.t400 - p.t200 < best.t400 - best.t200) p else best))
		}
	}

	# The rules a 400 m and 200 m time pass before they give a CSS, a test's
	# or a derivation's. The 200 m is faster per metre than the 400 m by at
	# least css_pace_gap_s over the 400 m: maximal swims at two distances
	# differ in speed by D', the distance swum above critical speed, and two
	# times at one pace give that pace back as critical speed. And the CSS is
	# no faster than the men's 400 m freestyle world record's speed
	# (css_max_speed), which no swimmer's critical speed reaches.
	css_pair : F64, F64 -> Try(F64, [NotHard, Implausible])
	css_pair = |t400, t200|
		if t200 <= 0.0 or t400 - 2.0 * t200 < css_pace_gap_s {
			Err(NotHard)
		} else if 200.0 / (t400 - t200) > css_max_speed {
			Err(Implausible)
		} else {
			Ok(200.0 / (t400 - t200))
		}

	# A derivation's pair passes css_pair and one rule more: the 400 m's
	# speed is at least css_min_ratio of the 200 m's (css_all_out), so the
	# two could be two all-out swims. A marked test is the athlete's
	# statement that both were all-out, and is held to css_pair alone.
	css_derived_pair : F64, F64 -> Try(F64, [NotHard, NotAllOut, Implausible])
	css_derived_pair = |t400, t200|
		match css_pair(t400, t200) {
			Ok(v) => if (css_all_out(t400, t200)) Ok(v) else Err(NotAllOut)
			Err(NotHard) => Err(NotHard)
			Err(Implausible) => Err(Implausible)
		}

	# Whether a 400 m and a 200 m could be two all-out swims. On the line
	# through them the ratio of their speeds is fixed by D' alone: v400 /
	# v200 = 2 x t200 / t400 = 2 x (200 - D') / (400 - D'). Scott, Burden and
	# Dekerle 2023 (J Hum Kinet 90:239-251, doi.org/10.5114/jhk/170882)
	# timed three all-out 200 m and three all-out 400 m in each of ten
	# national-level front crawl swimmers: D' averaged 17.9 to 23.6 m over
	# the three pairs, a ratio of 0.93 to 0.95, its largest mean plus two
	# standard deviations 35.4 m, and one swimmer's D' moved by 8.5 m
	# (typical error) from one pair to the next. css_min_ratio is that mean
	# plus two standard deviations rounded, D' 36 m. A pair below it holds a
	# 400 m too slow beside its 200 m for two all-out swims, such as a
	# 400 m warm-up beside hard 200s. A pair between it and the all-out
	# average stays: one all-out pair's ratio varies that far.
	css_all_out : F64, F64 -> Bool
	css_all_out = |t400, t200| 2.0 * t200 >= css_min_ratio * t400

	css_min_ratio : F64
	css_min_ratio = 0.90

	# How far apart, in seconds, the fastest 400 m must be from two fastest
	# 200 m for the pair to be two paces. On the line, t400 - 2 x t200 is
	# D' / CS, the seconds critical speed takes to swim D'. A lap's elapsed
	# time is whole seconds, so two covers within a second of one pace are
	# that clock's rounding of one pace.
	css_pace_gap_s : F64
	css_pace_gap_s = 1.0

	# The men's long-course 400 m freestyle world record, 3:39.96 (Lukas
	# Märtens, 2025; World Aquatics records), as a speed: an all-out 400 m is
	# faster than its swimmer's critical speed, so no critical swim speed
	# reaches it, and one past it was read from a recording fault.
	css_max_speed : F64
	css_max_speed = 400.0 / 219.96

	# Why a session carries no load, as SQL over its activity `a` and its
	# metrics row `m` (LEFT JOINed): '' when the ladder or the fill scored it;
	# 'not_analyzed' with no metrics row; 'too_few_measured' for a dated
	# session with a sport type, a moving time and no power number, which
	# the fill (Scoring.fill_load) would score from the athlete's own median
	# had the Scoring.fill_window_days before it held
	# Scoring.fill_min_sessions measured sessions of its sport type, a swim
	# or a run with no threshold pace included; 'no_css' for any other swim
	# with a distance and no threshold pace, which a hard 400 m and a faster
	# 200 m (css_window) or a marked css test would give it; 'no_threshold_pace'
	# for any other run with a distance and no threshold pace, whose window
	# holds no hard effort (ADR 0024); 'no_signal' for any other session the
	# ladder found nothing to score in. `doctor` counts each reason and
	# `activity` reports it from this one expression.
	unscored_reason_sql : Str, Str -> Str
	unscored_reason_sql = |a, m|
		"(CASE WHEN ${m}.activity_id IS NULL THEN '${unscored_not_analyzed}' WHEN COALESCE(${m}.load_model, '') NOT IN ('', 'none') THEN '' WHEN COALESCE(${a}.sport_type, '') <> '' AND COALESCE(${a}.moving_time, 0) > 0 AND COALESCE(${m}.np_source, '') = '' AND ${Dates.rankable_sql("${a}.start_local")} THEN '${unscored_too_few_measured}' WHEN ${a}.sport_family = '${Sports.canonical("Swim")}' AND COALESCE(${a}.distance, 0) > 0 AND COALESCE(${m}.threshold_pace_used, 0) = 0 THEN '${unscored_no_css}' WHEN ${Sports.speed_scores_sql("${a}.sport_type")} AND NOT ${Sports.on_water_sql(a)} AND NOT ${Sports.erg_paced_sql("${a}.sport_type")} AND COALESCE(${a}.distance, 0) > 0 AND COALESCE(${m}.threshold_pace_used, 0) = 0 THEN '${unscored_no_threshold_pace}' ELSE '${unscored_no_signal}' END)"

	unscored_not_analyzed : Str
	unscored_not_analyzed = "not_analyzed"

	unscored_no_css : Str
	unscored_no_css = "no_css"

	unscored_no_threshold_pace : Str
	unscored_no_threshold_pace = "no_threshold_pace"

	unscored_too_few_measured : Str
	unscored_too_few_measured = "too_few_measured"

	unscored_no_signal : Str
	unscored_no_signal = "no_signal"

	# every reason a session can carry no load, in the order the SQL tries them
	unscored_reasons : List(Str)
	unscored_reasons = [unscored_not_analyzed, unscored_too_few_measured, unscored_no_css, unscored_no_threshold_pace, unscored_no_signal]

	# css_window as an aggregate over a window of sessions, for analyze's
	# SELECT and its recompute WHERE: NULL with fewer than two 400 m efforts
	# or no 200 m effort, as every derivation arm is NULL with too few bests;
	# else the fastest CSS one session's own pair gives by css_derived_pair's
	# rules (css_window_pair), else the CSS of the window's fastest 400 m and
	# fastest 200 m by them, and 0 when that pair fails them. `t400` and
	# `t200` name the stored efforts.
	css_window_sql : Str, Str -> Str
	css_window_sql = |t400, t200| {
		t4 = "MIN(NULLIF(${t400}, 0))"
		t2 = "MIN(NULLIF(${t200}, 0))"
		"(CASE WHEN COUNT(NULLIF(${t400}, 0)) < 2 OR ${t2} IS NULL THEN NULL ELSE COALESCE(MAX(CASE WHEN ${t400} > 0 AND ${t200} > 0 AND ${css_derived_pair_sql(t400, t200)} THEN 200.0 / (${t400} - ${t200}) END), CASE WHEN ${css_derived_pair_sql(t4, t2)} THEN 200.0 / (${t4} - ${t2}) ELSE 0 END) END)"
	}

	# css_derived_pair's rules as a SQL condition over two times, each
	# comparison written as the Roc one is
	css_derived_pair_sql : Str, Str -> Str
	css_derived_pair_sql = |t4, t2|
		"(${t4} - 2.0 * ${t2} >= ${css_pace_gap_s.to_str()} AND 200.0 / (${t4} - ${t2}) <= ${css_max_speed.to_str()} AND 2.0 * ${t2} >= ${css_min_ratio.to_str()} * ${t4})"

	# The fastest seconds `d` metres were covered in, over a session's 1 Hz
	# speed series (each pair the second it ends on and the metres per second
	# over it), counting the series' own seconds, so a hole up to `brk` adds
	# none, and never across a hole longer than `brk`: on a swim read from
	# its laps every rest is such a hole, so a cover is swum between two
	# rests. Only a stretch shorter than `longest` metres, within
	# cover_slack_m, counts, so a 200 m effort (`longest` 400) is never a
	# part of a longer swim, a 400 m lap whose per-second speeds sum a
	# fraction of a millimetre short of 400 m included. Only a cover ending on
	# a second `ends` flags True counts (swim_effort_ends); an empty `ends`
	# flags every second. NotCovered when no such stretch reaches `d`.
	effort_cover_s : List({ t : I64, v : F64 }), I64, F64, F64, List(Bool) -> Try(F64, [NotCovered])
	effort_cover_s = |series, brk, d, longest, ends| {
		close = |acc|
			if acc.dl >= longest - cover_slack_m {
				acc.best
			} else {
				match fastest_cover_ending(acc.ts, acc.ds, d, acc.ok) {
					Ok(s) => if (acc.best < 0.0 or s < acc.best) s else acc.best
					Err(_) => acc.best
				}
			}
		all = List.is_empty(ends)
		end = List.fold(
			series,
			{ best: -1.0, ts: [0.0], ds: [0.0], ok: [Bool.False], tl: 0.0, dl: 0.0, last: 0.I64, started: Bool.False, i: 0.U64 },
			|acc, p| {
				flag = all or (List.get(ends, acc.i) ?? Bool.False)
				if acc.started and p.t - acc.last > brk {
					{ best: close(acc), ts: [0.0, 1.0], ds: [0.0, p.v], ok: [Bool.False, flag], tl: 1.0, dl: p.v, last: p.t, started: Bool.True, i: acc.i + 1 }
				} else {
					{ ..acc, ts: List.append(acc.ts, acc.tl + 1.0), ds: List.append(acc.ds, acc.dl + p.v), ok: List.append(acc.ok, flag), tl: acc.tl + 1.0, dl: acc.dl + p.v, last: p.t, started: Bool.True, i: acc.i + 1 }
				}
			},
		)
		best = close(end)
		if (best > 0.0) Ok(best) else Err(NotCovered)
	}

	# Which seconds of a swim's speed series may end one of its efforts: those
	# whose heart rate is above the Z3 ceiling, the most recent valid sample
	# at or before the second and no more than a length's interval
	# (swim_length_gap_s) before it, since a pool stream records heart rate
	# once a length. Heart rate rises through a hard swim and falls through an
	# easy one, so an effort swum hard ends above the ceiling and an easy
	# 400 m warm-up ends below it however hard the set around it.
	swim_effort_ends : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), Metrics.ZoneBounds -> List(Bool)
	swim_effort_ends = |series, hr_pairs, zb| {
		hr = Metrics.sorted_by_t(hr_pairs)
		(
			List.fold(
				series,
				{ out: [], k: 0.U64 },
				|acc, p| {
					k = latest_at(hr, acc.k, p.t)
					flag =
						match List.get(hr, k) {
							Ok(h) => h.t <= p.t and p.t - h.t <= Pace.swim_length_gap_s and h.v > zb.z3_max
							Err(_) => Bool.False
						}
					{ out: List.append(acc.out, flag), k }
				},
			)
		).out
	}

	# the index of the last sample at or before `t`, searching on from `k`
	latest_at : List({ t : I64, v : F64 }), U64, I64 -> U64
	latest_at = |xs, k, t|
		match List.get(xs, k + 1) {
			Ok(x) if x.t <= t => latest_at(xs, k + 1, t)
			_ => k
		}

	# The fastest seconds a run of whole laps covering `d` metres took, for a
	# swim read from its laps. A lap's distance and elapsed time are what the
	# device recorded of it; how fast each of its lengths went is not, so a
	# lap's average speed belongs to the lap as a whole and is never spread
	# over its seconds, where a lap holding an easy warm-up and a hard set
	# would read as one pace. An effort is therefore a run of consecutive
	# interval laps with no rest between them whose distances add to `d`
	# within lap_slack_m, timed by their elapsed seconds; a run that misses
	# `d` measures no effort over it. Only a run inside a stretch between
	# rests shorter than `longest` metres counts, so a 200 m effort
	# (`longest` 400) is never part of a longer swim, and only a run whose
	# last lap `ends` flags True (one flag per interval lap, in order; empty
	# flags every lap). NotCovered when no run qualifies.
	lap_effort_s : List(Laps.Lap), F64, F64, List(Bool) -> Try(F64, [NotCovered])
	lap_effort_s = |laps, d, longest, ends| {
		flag = |k| List.is_empty(ends) or (List.get(ends, k) ?? Bool.False)
		# each interval lap with its index among the interval laps and the
		# stretch it belongs to (a rest starts a new one)
		tagged = (
			List.fold(
				laps,
				{ out: [], k: 0.U64, stretch: 0.U64 },
				|acc, l|
					if Laps.is_rest(l) {
						{ ..acc, stretch: acc.stretch + 1 }
					} else {
						{ out: List.append(acc.out, { l, k: acc.k, stretch: acc.stretch }), k: acc.k + 1, stretch: acc.stretch }
					},
			)
		).out
		stretch_m = |s| List.fold(tagged, 0.0, |m, x| if (x.stretch == s) m + x.l.distance_m else m)
		n = List.len(tagged)
		best = Iter.fold(
			(0.I64..<(U64.to_i64_wrap(n))).iter(),
			-1.0,
			|acc, i0| {
				i = I64.to_u64_wrap(i0)
				match List.get(tagged, i) {
					Err(_) => acc
					Ok(first) =>
						if stretch_m(first.stretch) >= longest - lap_slack_m {
							acc
						} else {
							(
								Iter.fold(
									(i0..<(U64.to_i64_wrap(n))).iter(),
									{ m: 0.0, s: 0.I64, best: acc, open: Bool.True },
									|run, j0| {
										match List.get(tagged, I64.to_u64_wrap(j0)) {
											Ok(x) if run.open and x.stretch == first.stretch => {
												m = run.m + x.l.distance_m
												s = run.s + x.l.elapsed_s
												hit = (m - d).abs() <= lap_slack_m and s > 0 and flag(x.k)
												t = I64.to_f64(s)
												{ m, s, best: if (hit and (run.best < 0.0 or t < run.best)) t else run.best, open: m < d + lap_slack_m }
											}
											_ => { ..run, open: Bool.False }
										}
									},
								)
							).best
						}
				}
			},
		)
		if (best > 0.0) Ok(best) else Err(NotCovered)
	}

	# how far a run of laps may miss an effort's distance: a lap's distance
	# reaches Strava to the centimetre
	lap_slack_m : F64
	lap_slack_m = 0.01

	# The seconds a swim's interval laps end on, in order, for
	# swim_effort_ends to judge each lap's heart rate at its end.
	lap_ends : List(Laps.Lap) -> List({ t : I64, v : F64 })
	lap_ends = |laps| List.map(List.keep_if(Laps.spans(laps), |s| !(Laps.is_rest(s.lap))), |s| { t: s.end_s, v: 0.0 })

	# a 400 m effort may be any stretch that covers it
	any_length : F64
	any_length = 1.0e12

	# A swim's speed series with its recording faults taken out, by physical
	# limits alone, as heart rate outside 35 to 220 bpm is. The fastest
	# swimming on record is the men's 50 m freestyle world record, 20.88 s
	# (Cameron McEvoy, 2026; World Aquatics records), 2.39 m/s over those
	# 20.88 s with its dive (swim_record_speed). A second faster than
	# swim_max_speed, 2.5 m/s, is dropped; so is a second faster than the
	# record's speed inside any swim_record_window seconds whose mean is
	# faster than the record's, which no swimmer has held: a GPS fix landing
	# after the watch was under water, spread over a few seconds. A sprint
	# length is kept, since nothing about it is faster than the record, and
	# so is every second of a set with rests at the wall, however much
	# slower the swim around it is.
	swim_clean_1s : List({ t : I64, v : F64 }) -> List({ t : I64, v : F64 })
	swim_clean_1s = |series| {
		n = List.len(series)
		w = swim_record_window
		prefix = List.fold(series, [0.0], |acc, p| List.append(acc, (List.last(acc) ?? 0.0) + p.v))
		too_fast = |j| ((List.get(prefix, j + w) ?? 0.0) - (List.get(prefix, j) ?? 0.0)) / U64.to_f64(w) > swim_record_speed
		in_fast_window = |i| {
			lo = if (i + 1 >= w) i + 1 - w else 0
			hi = if (n >= w and i <= n - w) i else if (n >= w) n - w else 0
			n >= w and lo <= hi and Iter.fold((U64.to_i64_wrap(lo)..<(U64.to_i64_wrap(hi) + 1)).iter(), Bool.False, |any, j| any or too_fast(I64.to_u64_wrap(j)))
		}
		(
			List.fold(
				series,
				{ out: [], i: 0.U64 },
				|acc, p| {
					fault = p.v > swim_max_speed or (p.v > swim_record_speed and in_fast_window(acc.i))
					{ out: if (fault) acc.out else List.append(acc.out, p), i: acc.i + 1 }
				},
			)
		).out
	}

	swim_max_speed : F64
	swim_max_speed = 2.5

	swim_record_speed : F64
	swim_record_speed = 50.0 / 20.88

	# the record's seconds, whole
	swim_record_window : U64
	swim_record_window = 21

	# Whether a swim's heart rate shows a hard effort, by the rule ADR 0024
	# judges every other sport's by: at least effort_hard_s seconds above the
	# Z3 ceiling (judge_effort), here over the whole swim from its first
	# second of speed to its last. A pool stream records heart rate once a
	# length, so it is held across a length's interval (swim_length_gap_s)
	# rather than the 1 Hz fill bound. A swim whose heart rate covers less
	# than half of it is unjudged, and an unjudged swim is not hard: its
	# efforts set no derived threshold, and only a marked css test does.
	swim_hard : List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), Metrics.ZoneBounds -> Bool
	swim_hard = |hr_pairs, series, zb| {
		hr = Series.resample_1s_pairs_within(hr_pairs, Hold, Pace.swim_length_gap_s)
		match (List.first(series), List.last(series)) {
			(Ok(a), Ok(b)) => judge_effort(hr, { first_t: a.t - 1, last_t: b.t }, zb) == Hard
			_ => Bool.False
		}
	}

	# ── a told effort (ADR 0032) ────────────────────────────────────────
	# One recent best effort an athlete tells stride becomes the threshold of
	# its sport through a published relation, or is refused with the reason
	# it lies outside the range that relation holds for. Each relation is the
	# one the same sport's marked test reads, so a told effort and a marked
	# one of the same distance and time give one threshold.

	# Running: Riegel's endurance equation, t = a x d^k, fitted to world
	# records (Riegel 1981, Am Sci 69:285-290), solved for the distance an
	# hour covers. From an effort of `metres` in `seconds`, the hour's speed
	# is the effort's speed x (3600 / seconds)^(1/k - 1). stride's threshold
	# pace is the hour's speed, the running counterpart of FTP, which its
	# derivation reads as 0.95 x the best 20 minutes (ADR 0024, ADR 0025).
	# k is 1.06, the figure Riegel gave recreational runners and the one race
	# calculators fix (Vickers and Vertosick 2016,
	# doi.org/10.1186/s13102-016-0052-y; Drake, Finke and Ferguson 2024,
	# doi.org/10.1007/s00421-023-05274-5). Riegel's figures run from 1.05 to
	# 1.08 by age, sex and level, and one runner's own exponent is not known,
	# so the hour's speed read from an effort far from an hour carries that
	# spread. A marked `5k` or `3k` test reads this function over the
	# session's fastest 5 km or 3 km.
	run_riegel_k : F64
	run_riegel_k = 1.06

	run_hour_speed : F64, F64 -> F64
	run_hour_speed = |metres, seconds| (metres / seconds) * (3600.0 / seconds).pow(1.0 / run_riegel_k - 1.0)

	# The range a told run is read over. Riegel's equation describes efforts
	# from about 3.5 minutes up, his endurance range. On recreational runners
	# it was calibrated for races up to the half marathon and read the
	# marathon at least 10 minutes too fast for half of them (Vickers and
	# Vertosick 2016). So a run counts from 1,500 m lasting at least 3.5
	# minutes, up to the half marathon's 21,097.5 m. The floor is the weakest
	# edge: the time a runner holds maximal aerobic speed is near 6 minutes
	# (Emig and Adam 2024, doi.org/10.3389/fphys.2024.1372092), and an effort
	# shorter than that is read across the widest spread of the exponent.
	run_min_m : F64
	run_min_m = 1500.0

	run_min_s : F64
	run_min_s = 210.0

	run_max_m : F64
	run_max_m = 21097.5

	# The men's world records from 1,000 m to the half marathon, ratified by
	# World Athletics (as listed at
	# en.wikipedia.org/wiki/List_of_world_records_in_athletics): 1,000 m in
	# 2:11.96, 1,500 m in 3:26.00, the mile in 3:42.66, 3,000 m in 7:17.55,
	# 5,000 m in 12:35.36 and 10,000 m in 26:11.00 on the track, the half
	# marathon in 56:51 on the road. Their speeds fall with distance, so no
	# run is faster than the record at the longest of these distances it
	# covers. A told run reads them from 1,500 m (run_min_m), a run's
	# race-distance bests from 1 km (Curves.race_best).
	run_records : List({ metres : F64, seconds : F64 })
	run_records = [
		{ metres: 1000.0, seconds: 131.96 },
		{ metres: 1500.0, seconds: 206.0 },
		{ metres: 1609.344, seconds: 222.66 },
		{ metres: 3000.0, seconds: 437.55 },
		{ metres: 5000.0, seconds: 755.36 },
		{ metres: 10000.0, seconds: 1571.0 },
		{ metres: 21097.5, seconds: 3411.0 },
	]

	# the speed of the record at the longest distance in run_records that
	# `metres` covers, the fastest a run of `metres` can be; 0 below them all
	run_record_speed : F64 -> F64
	run_record_speed = |metres|
		List.fold(run_records, 0.0, |v, r| if (r.metres <= metres) r.metres / r.seconds else v)

	# Whether a race-distance best of `secs` over `metres` is one a runner
	# can hold: no faster than the record at the longest distance in
	# run_records it covers, the half marathon's for a marathon, whose own
	# record is slower. Faster is a recording fault, and no best is stored.
	race_time_holds : F64, F64 -> Bool
	race_time_holds = |metres, secs| secs > 0.0 and metres / secs <= run_record_speed(metres)

	# Whether a race-distance best stood on a hard effort, by ADR 0024's line
	# scaled to the best's own seconds: a quarter of them with heart rate
	# above the zone 3 ceiling, as five minutes are of a 20-minute window,
	# so a 19:30 5 km and a half marathon are judged by their own heart
	# rate and not by their run's best 20 minutes.
	race_hard : U64, F64 -> Bool
	race_hard = |above_s, secs| secs > 0.0 and 4.0 * U64.to_f64(above_s) >= secs

	# The threshold speed a told run gives: TooLong past the half marathon,
	# TooShort under 1,500 m, PastRecord faster than the world record allows,
	# TooShort again under 3.5 minutes.
	run_threshold_from_effort : F64, F64 -> Try(F64, [TooShort, TooLong, PastRecord])
	run_threshold_from_effort = |metres, seconds|
		if metres > run_max_m {
			Err(TooLong)
		} else if metres < run_min_m or seconds <= 0.0 {
			Err(TooShort)
		} else if metres / seconds > run_record_speed(metres) {
			Err(PastRecord)
		} else if seconds < run_min_s {
			Err(TooShort)
		} else {
			Ok(run_hour_speed(metres, seconds))
		}

	# Cycling: FTP is the highest power a rider holds for about an hour, and
	# 0.95 x the mean power of an all-out 20 minutes estimates it (Allen and
	# Coggan, as Borszcz et al. 2018, doi.org/10.1055/s-0044-101546, state
	# and test it). A told 20-minute average sets ftp_from_best_20min of it,
	# the relation a marked `ftp20` test and the derivation read, and a told
	# hour's average is FTP itself. No factor for any other duration is
	# published, a ramp's last minute included, so every other duration is
	# refused.
	ftp_from_effort : U64, F64 -> Try(F64, [UnpublishedDuration, NoEffort])
	ftp_from_effort = |seconds, watts|
		if watts <= 0.0 {
			Err(NoEffort)
		} else if seconds == 1200 {
			Ok(ftp_from_best_20min(watts))
		} else if seconds == 3600 {
			Ok(watts)
		} else {
			Err(UnpublishedDuration)
		}

	# Rowing: an erg piece of 20 minutes or more, the effort a marked `ftp20`
	# test reads on an erg (ADR 0020's update for rowers), turned into watts
	# through Concept2's watts = 2.80 / pace^3 (Scoring.concept2_watts), times
	# the athlete's erg scale (Scoring.erg_scale: 1 when it is not known, as
	# every erg row's pace then reads Concept2 watts), and into an FTP by
	# ftp_from_best_20min. The 0.95 is cycling's factor; no rowing study
	# behind it was found. The piece's mean pace understates its best 20
	# minutes, and the cube of a mean speed understates the mean of the cubed
	# speeds, so both read low. TooShort under 20 minutes, PastRecord faster
	# on average than Scoring.erg_record_speed, which no stroke of the fastest
	# sprint on record reaches.
	erg_min_s : F64
	erg_min_s = 1200.0

	erg_ftp_from_effort : F64, F64, F64 -> Try(F64, [TooShort, PastRecord])
	erg_ftp_from_effort = |metres, seconds, scale|
		if metres <= 0.0 or seconds < erg_min_s {
			Err(TooShort)
		} else if metres / seconds > Scoring.erg_record_speed {
			Err(PastRecord)
		} else {
			Ok(ftp_from_best_20min(Scoring.concept2_watts(metres / seconds) * scale))
		}

	# The same piece given as the average watts its monitor showed, which
	# read on the monitor's own scale, as a measured erg row's do.
	erg_ftp_from_watts : F64, F64 -> Try(F64, [TooShort, NoEffort])
	erg_ftp_from_watts = |seconds, watts|
		if seconds < erg_min_s {
			Err(TooShort)
		} else if watts <= 0.0 {
			Err(NoEffort)
		} else {
			Ok(ftp_from_best_20min(watts))
		}

	# Swimming: critical swim speed through an all-out 400 and 200, by the
	# rules a marked `css` test's pair passes (css_pair): the 200 faster per
	# length than the 400 by at least css_pace_gap_s over the 400, and no CSS
	# past the 400 m world record's speed. The distance-time line holds in any
	# unit, so a yards pool's 400 yd and 200 yd give (365.76 - 182.88) /
	# (t400 - t200). Telling both times is the athlete's statement that both
	# were all-out, as marking a test is, so css_min_ratio does not apply.
	# OneTime when either time is missing (0): one time sets no CSS.
	PoolUnit : [Metres, Yards]

	css_from_times : PoolUnit, F64, F64 -> Try(F64, [OneTime, NotHard, PastRecord])
	css_from_times = |unit, t400, t200| {
		metres = match unit {
			Metres => 200.0
			Yards => 182.88
		}
		if t400 <= 0.0 or t200 <= 0.0 {
			Err(OneTime)
		} else if t400 - 2.0 * t200 < css_pace_gap_s {
			Err(NotHard)
		} else if metres / (t400 - t200) > css_max_speed {
			Err(PastRecord)
		} else {
			Ok(metres / (t400 - t200))
		}
	}

	# whether a relation gave a value within `tol` of `want`, for the expects
	near : Try(F64, e), F64, F64 -> Bool
	near = |r, want, tol|
		match r {
			Ok(v) => (v - want).abs() < tol
			Err(_) => Bool.False
		}

	# the distance a run or swim test is timed over, in metres
	test_distance_m : Str -> F64
	test_distance_m = |kind|
		if (kind == "3k") 3000.0 else if (kind == "5k") 5000.0 else 0.0

	# test_distance_m's SQL twin over a column holding a test kind
	test_distance_sql : Str -> Str
	test_distance_sql = |kind| {
		arms = List.map(List.keep_if(test_kinds, |k| test_distance_m(k) > 0.0), |k| "WHEN '${k}' THEN ${test_distance_m(k).to_str()}")
		"(CASE ${kind} ${Str.join_with(arms, " ")} ELSE 0 END)"
	}

	# Fastest time (s) to cover `d` metres anywhere in a session, from aligned
	# cumulative time and distance samples. A window between two samples rarely
	# spans exactly `d`, so each candidate is scaled to `d` at its own average
	# speed. NotCovered when no stretch of the session reaches `d`. A stretch
	# reaches `d` within cover_slack_m of it: a distance summed back from
	# per-second speeds, as a lap's is, lands a fraction of a millimetre
	# either side of the distance swum.
	fastest_cover_s : List(F64), List(F64), F64 -> Try(F64, [NotCovered])
	fastest_cover_s = |time, dist, d| fastest_cover_ending(time, dist, d, [])

	# fastest_cover_s over the windows that end on a sample `ends` flags True;
	# an empty `ends` flags every sample
	fastest_cover_ending : List(F64), List(F64), F64, List(Bool) -> Try(F64, [NotCovered])
	fastest_cover_ending = |time, dist, d, ends| {
		best = cover_go(time, dist, d, ends, 0, 0, -1.0)
		if (d > 0.0 and best > 0.0) Ok(best) else Err(NotCovered)
	}

	cover_slack_m : F64
	cover_slack_m = 0.001

	cover_go : List(F64), List(F64), F64, List(Bool), U64, U64, F64 -> F64
	cover_go = |ts, ds, d, ends, i, j, best| {
		if j >= List.len(ts) or j >= List.len(ds) {
			best
		} else {
			dj = Metrics.get_or_zero(ds, j)
			if i + 1 <= j and dj - Metrics.get_or_zero(ds, i + 1) >= d - cover_slack_m {
				cover_go(ts, ds, d, ends, i + 1, j, best)
			} else {
				span = dj - Metrics.get_or_zero(ds, i)
				secs = Metrics.get_or_zero(ts, j) - Metrics.get_or_zero(ts, i)
				cand = if (span >= d - cover_slack_m and span > 0.0 and secs > 0.0 and (List.get(ends, j) ?? List.is_empty(ends))) secs * d / span else -1.0
				next = if (cand > 0.0 and (best < 0.0 or cand < best)) cand else best
				cover_go(ts, ds, d, ends, i, j + 1, next)
			}
		}
	}

	# The sport family a test kind belongs to, "" when any sport may carry it:
	# the swim and run protocols time a distance at that sport's pace, while a
	# power or heart-rate test reads a stream every family can record.
	test_family : Str -> Str
	test_family = |kind|
		if (kind == "css") "Swim" else if (kind == "5k" or kind == "3k") "Run" else ""

	# A swim's 1 Hz speed series, the longest hole inside one of its
	# stretches and its laps, as analyze reads them (Laps.speed_1s and
	# Laps.rest_break_s for a swim read from its laps, else pace_speed_1s and
	# pace_break_s). A swim whose laps mark a rest times its efforts over
	# whole laps (lap_effort_s).
	SwimSeries : { series : List({ t : I64, v : F64 }), brk : I64, laps : List(Laps.Lap) }

	# no swim series, for a test kind that reads none
	no_swim : SwimSeries
	no_swim = { series: [], brk: 0, laps: [] }

	# The threshold a test kind yields from one session's streams: 1 Hz watts and
	# heart-rate pairs already filtered to valid samples, and aligned cumulative
	# time and distance. A css test times its 400 m and 200 m over the swim's
	# series, the covers the derived swim threshold reads, so a rest at the
	# wall is inside neither, and holds them to the rules every CSS passes
	# (css_pair). Marking the test states both swims were all-out, so no
	# second of it is judged by heart rate. Each failure names what the
	# session lacked.
	test_threshold : Str, SwimSeries, List({ t : I64, v : F64 }), List({ t : I64, v : F64 }), List(F64), List(F64) -> Try(F64, [UnknownKind, NeedsPower, NeedsHr, NeedsDistance, NotCovered, Implausible])
	test_threshold = |kind, swim, watts, hr, time, dist| {
		best = |pairs, secs, missing| Curves.best_rolling_mean_1s(pairs, secs).map_err(|_| missing)
		if kind == "ftp20" {
			best(watts, 1200, NeedsPower).map_ok(ftp_from_best_20min)
		} else if kind == "ramp" {
			best(watts, 60, NeedsPower).map_ok(ramp_threshold)
		} else if kind == "cp3-12" {
			p3 = best(watts, 180, NeedsPower)?
			p12 = best(watts, 720, NeedsPower)?
			cp_two_point(p3, p12).map_err(|_| Implausible)
		} else if kind == "tt30" {
			best(hr, 1200, NeedsHr)
		} else if kind == "css" {
			missing = if (List.is_empty(swim.series)) NeedsDistance else NotCovered
			cover = |d, longest| if (Laps.marks_rest(swim.laps)) lap_effort_s(swim.laps, d, longest, []) else effort_cover_s(swim.series, swim.brk, d, longest, [])
			t400 = cover(400.0, any_length).map_err(|_| missing)?
			t200 = cover(200.0, 400.0).map_err(|_| missing)?
			css_speed(t400, t200).map_err(|_| Implausible)
		} else if kind == "5k" or kind == "3k" {
			d = test_distance_m(kind)
			secs = fastest_cover_s(time, dist, d).map_err(|_| NeedsDistance)?
			Ok(run_hour_speed(d, secs))
		} else {
			Err(UnknownKind)
		}
	}
}

# ── tests ───────────────────────────────────────────────────────────

# generic: no hardcoded allowlist and no per-sport FTP key — `Config.is_derived`
# refuses every `ftp_<sport>`, including sports that do not exist yet. A sport with
# no power history resolves to 0 in sport_ftp! and falls back to HR, which is how
# swimming, soccer and paddleboard score at all.
expect (Thresholds.ftp_from_best_20min(200.0) - 190.0).abs() < 0.001
expect (Thresholds.ftp_from_best_20min(256.0) - 243.2).abs() < 0.001

# threshold tests: every kind names its signal, and nothing else is a kind
expect Thresholds.test_signal("ftp20") == Ok("power") and Thresholds.test_signal("ramp") == Ok("power") and Thresholds.test_signal("cp3-12") == Ok("power")
expect Thresholds.test_signal("css") == Ok("pace") and Thresholds.test_signal("5k") == Ok("pace") and Thresholds.test_signal("3k") == Ok("pace")
expect Thresholds.test_signal("tt30") == Ok("hr")
expect Thresholds.test_signal("FTP20") == Err(UnknownKind) and Thresholds.test_signal("") == Err(UnknownKind)
expect List.all(Thresholds.test_kinds, |k| Thresholds.test_signal(k).is_ok())
# a test in force wins only when it is higher than the derivation
expect (Thresholds.threshold_with_test(240.0, 252.0) - 252.0).abs() < 0.001
expect (Thresholds.threshold_with_test(260.0, 252.0) - 260.0).abs() < 0.001
expect (Thresholds.threshold_with_test(240.0, 0.0) - 240.0).abs() < 0.001
expect (Thresholds.ramp_threshold(400.0) - 300.0).abs() < 0.001
# two-point CP: 360 W for 3 min and 280 W for 12 min put CP at 253.33 W
expect
	match Thresholds.cp_two_point(360.0, 280.0) {
		Ok(cp) => (cp - 253.333).abs() < 0.01
		Err(_) => False
	}
expect Thresholds.cp_two_point(280.0, 280.0) == Err(Implausible)
expect Thresholds.cp_two_point(250.0, 280.0) == Err(Implausible)
expect Thresholds.cp_two_point(360.0, 0.0) == Err(Implausible)
# 400 m in 6:00 and 200 m in 2:50 is CSS 200 / 190 = 1.0526 m/s (1:35 per 100 m)
expect
	match Thresholds.css_speed(360.0, 170.0) {
		Ok(s) => (s - 1.05263).abs() < 0.0001
		Err(_) => False
	}
expect Thresholds.css_speed(170.0, 170.0) == Err(Implausible)
expect Thresholds.css_speed(360.0, 0.0) == Err(Implausible)

# A swimmer whose CSS is 1.10 m/s (100 m in 90.9 s), as Strava sends a pool
# swim's laps: an interval lap per swim and a rest lap per rest, each lap's
# elapsed time in whole seconds. `set` is (metres, seconds per 100 m off
# CSS, rest after) per interval.
css_laps : List({ m : F64, off : F64, rest : I64 }) -> List(Laps.Lap)
css_laps = |set|
	(
		List.fold(
			set,
			{ laps: [], at: 0.I64 },
			|acc, r| {
				secs = F64.round_to_i64_try(r.m * (100.0 / 1.10 + r.off) / 100.0) ?? 0
				swim = { start_s: acc.at, elapsed_s: secs, distance_m: r.m, start_index: 0, end_index: 0 }
				rest = { start_s: acc.at + secs, elapsed_s: r.rest, distance_m: 0.0, start_index: 0, end_index: 0 }
				{ laps: if (r.rest > 0) List.concat(acc.laps, [swim, rest]) else List.append(acc.laps, swim), at: acc.at + secs + r.rest }
			},
		)
	).laps

# a session of sets: 400 easy at CSS + 12, 4 x 200 at CSS - 3 on 20 s rest,
# 2 x 400 at CSS - 1 on 30 s rest, 200 easy
css_sets : List(Laps.Lap)
css_sets = css_laps([{ m: 400.0, off: 12.0, rest: 30 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 30 }, { m: 400.0, off: -1.0, rest: 30 }, { m: 400.0, off: -1.0, rest: 30 }, { m: 200.0, off: 12.0, rest: 0 }])

css_covers : List(Laps.Lap) -> { t400 : F64, t200 : F64 }
css_covers = |laps| css_series_covers(Laps.speed_1s(laps), Laps.rest_break_s)

# a series' fastest 400 m effort and fastest 200 m effort, as analyze
# stores them
css_series_covers : List({ t : I64, v : F64 }), I64 -> { t400 : F64, t200 : F64 }
css_series_covers = |s, brk| css_judged_covers(s, brk, [])

# the same, with the seconds that may end an effort flagged
css_judged_covers : List({ t : I64, v : F64 }), I64, List(Bool) -> { t400 : F64, t200 : F64 }
css_judged_covers = |s, brk, ends| { t400: Thresholds.effort_cover_s(s, brk, 400.0, Thresholds.any_length, ends) ?? 0.0, t200: Thresholds.effort_cover_s(s, brk, 200.0, 400.0, ends) ?? 0.0 }

# Two sessions of sets derive a CSS within a few percent of the swimmer's:
# their fastest 400 m is one 400 at CSS - 1 (360 s) and their fastest 200 m
# one 200 at CSS - 3 (176 s), 200 / 184 = 1.087 m/s. No swim in them lasts
# 20 minutes between rests, so a 20-minute best, which the threshold of a
# run or an erg is derived from, finds nothing.
expect {
	c = css_covers(css_sets)
	twenty = Curves.best_window_moving_within(Laps.speed_1s(css_sets), 1200, Laps.rest_break_s)
	match Thresholds.css_window([c.t400, c.t400], [c.t200, c.t200]) {
		Ok(v) => (c.t400 - 360.0).abs() < 0.001 and (c.t200 - 176.0).abs() < 0.001 and (v - 1.10).abs() / 1.10 < 0.03 and twenty.is_err()
		Err(_) => Bool.False
	}
}
# a rest ends a cover: 2 x 200 at CSS on 20 s rest holds no 400 m, and the
# 400 it would make spliced across the rest is not timed
expect {
	c = css_covers(css_laps([{ m: 200.0, off: 0.0, rest: 20 }, { m: 200.0, off: 0.0, rest: 0 }]))
	c.t400 == 0.0 and (c.t200 - 182.0).abs() < 0.001
}
# one session of sets is too few to derive from
expect {
	c = css_covers(css_sets)
	Thresholds.css_window([c.t400], [c.t200, c.t200]) == Err(TooFew)
}
# A steady 1,500 m at about 1:45 per 100 m, its 50 m lengths drifting as a
# distance swim's do, faster at the start and the finish than in the middle
# (Lipinska, Allen and Hopkins 2016, doi.org/10.1123/ijspp.2015-0117): its
# fastest 200 m lies inside the swim, faster than its fastest 400 m, and
# paired with it gives the easy pace back as critical speed. A 200 m effort
# is a stretch that ends before 400 m, so two such swims hold no 200 m
# effort and derive nothing.
drifting_1500 : List({ t : I64, v : F64 })
drifting_1500 =
	(
		List.fold(
			Iter.fold((0.I64..<30).iter(), [], |a, k| List.append(a, k)),
			{ out: [], t: 0.I64 },
			|acc, k| {
				x = (I64.to_f64(k) - 14.5) / 14.5
				v = 100.0 / 105.0 * (1.0 + 0.04 * x * x)
				secs = F64.round_to_i64_try(50.0 / v) ?? 0
				{ out: List.concat(acc.out, Iter.fold((1.I64..<(secs + 1)).iter(), [], |a, s| List.append(a, { t: acc.t + s, v: 50.0 / I64.to_f64(secs) }))), t: acc.t + secs }
			},
		)
	).out

expect {
	c = css_series_covers(drifting_1500, Laps.rest_break_s)
	inside = Thresholds.effort_cover_s(drifting_1500, Laps.rest_break_s, 200.0, Thresholds.any_length, []) ?? 0.0
	# the 200 inside the swim is faster per metre than the swim's 400, so a
	# rule reading the two separately would take the easy pace for CSS
	c.t400 - 2.0 * inside >= Thresholds.css_pace_gap_s
		and c.t200 == 0.0
		and Thresholds.css_window([c.t400, c.t400], [c.t200, c.t200]) == Err(TooFew)
}
# without hard intervals there is no CSS: a set whose 200s are no faster
# than its 400s puts both at one pace
expect {
	even = css_covers(css_laps([{ m: 400.0, off: 0.0, rest: 30 }, { m: 200.0, off: 0.0, rest: 0 }]))
	Thresholds.css_window([even.t400, even.t400], [even.t200, even.t200]) == Err(NotHard)
}
# With no session's own pair passing, the window's fastest 400 and fastest
# 200 may come from different sessions: the second session's 400 m in
# 380 s is too slow beside its own 200 m in 170 s for two all-out swims
# (2 x 170 / 380 = 0.89), and the first session's 400 m in 364 s, beside
# that 200 m, gives 200 / 194
expect
	match Thresholds.css_window([364.0, 380.0], [0.0, 170.0]) {
		Ok(v) => (v - 200.0 / 194.0).abs() < 0.0001
		Err(_) => Bool.False
	}
# One swim's own pair comes before the window's fastest two: a swim of a
# 400 m in 360 s and a 200 m in 176 s gives 200 / 184 = 1.087 m/s, where
# the other swim's faster 400 m (350 s) beside the first swim's 200 m would
# give 200 / 174 = 1.149; that other swim's own pair is one pace, its
# 200 m in 186 s no faster per metre than its 400 m
expect {
	pair = Thresholds.css_window_pair([360.0, 350.0], [176.0, 186.0])
	match Thresholds.css_window([360.0, 350.0], [176.0, 186.0]) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001 and pair == Ok({ t400: 360.0, t200: 176.0, same_session: Bool.True })
		Err(_) => Bool.False
	}
}
# among sessions whose own pairs pass, the one giving the fastest CSS
expect
	Thresholds.css_window_pair([360.0, 356.0, 370.0], [176.0, 176.0, 180.0]) == Ok({ t400: 356.0, t200: 176.0, same_session: Bool.True })
# no critical swim speed is faster than the 400 m freestyle world record
# (1.82 m/s): a 400 m in 200 s beside a 200 m in 95 s, as a GPS jump
# makes, reads 1.90 m/s and is refused; 240 s beside 118 s reads 1.64
expect
	Thresholds.css_window([200.0, 200.0], [95.0, 95.0]) == Err(Implausible)
		and Thresholds.css_window([240.0, 240.0], [118.0, 118.0]).is_ok()

# Efforts of a swimmer whose CSS is 1.10 m/s (90.9 s per 100 m), swum
# `off` seconds per 100 m off that pace: the times a 400 m and a 200 m take.
css_off : F64, F64 -> F64
css_off = |metres, off| metres / 100.0 * (100.0 / 1.10 + off)

# A 400 m too slow beside its 200 m for two all-out swims is refused: a
# 400 m at CSS + 8 beside 200 m repeats at CSS - 3 holds a speed ratio of
# 0.889, and the 400 m warm-up at CSS + 12 beside them 0.854, each under
# css_min_ratio, where they would derive 0.91 and 0.85 m/s for a 1.10 m/s
# swimmer
expect {
	t200 = css_off(200.0, -3.0)
	Thresholds.css_window([css_off(400.0, 8.0), css_off(400.0, 8.0)], [t200, t200]) == Err(NotAllOut)
		and Thresholds.css_window([css_off(400.0, 12.0), css_off(400.0, 12.0)], [t200, t200]) == Err(NotAllOut)
}
# A 400 m pull at CSS + 6 beside the same 200s, a ratio of 0.907, stays:
# all-out pairs reach that far (css_all_out), so the window derives
# 200 / (387.6 - 175.8) = 0.944 m/s from it
expect {
	t200 = css_off(200.0, -3.0)
	match Thresholds.css_window([css_off(400.0, 6.0), css_off(400.0, 6.0)], [t200, t200]) {
		Ok(v) => (v - 0.944).abs() < 0.001
		Err(_) => Bool.False
	}
}
# A real all-out pair with typical swim-to-swim variation derives: a
# front crawl swimmer of CSS 1.10 m/s and D' 20 m, the average of Scott,
# Burden and Dekerle 2023, swims an all-out 400 m in 380 / 1.10 = 345.5 s
# and an all-out 200 m in 180 / 1.10 = 163.6 s. One typical error apart
# in the directions that lower the ratio, the 400 m 1.25% slower and the
# 200 m 1.85% faster (the front crawl typical errors of that study), the
# pair's ratio is 0.918 and it gives 1.057 m/s
expect {
	t400 = 380.0 / 1.10 * 1.0125
	t200 = 180.0 / 1.10 * (1.0 - 0.0185)
	match Thresholds.css_window([t400, t400], [t200, t200]) {
		Ok(v) => (v - 1.057).abs() < 0.001 and (2.0 * t200 / t400 - 0.918).abs() < 0.001
		Err(_) => Bool.False
	}
}
# a marked test is held to css_pair alone: its swimmer states both swims
# were all-out, so a pair under css_min_ratio still sets its CSS
expect
	Thresholds.css_speed(css_off(400.0, 8.0), css_off(200.0, -3.0)).is_ok()
# the css test reads the same efforts: marked on one session of sets, it
# reads the CSS the derivation reads from two of them
expect
	match Thresholds.test_threshold("css", { series: Laps.speed_1s(css_sets), brk: Laps.rest_break_s, laps: css_sets }, [], [], [], []) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001
		Err(_) => Bool.False
	}
# A test of a 400 m in 360 s and a separate 200 m in 186 s: the 200 m is
# its own swim, never one inside the 400 m lap, whose per-second speeds sum
# a fraction of a millimetre short of 400 m, and the 200 m is slower per
# metre than the 400 m, which no pair of all-out swims is, so the test is
# refused rather than stored.
test_400_slow_200 : List(Laps.Lap)
test_400_slow_200 = [
	{ start_s: 0, elapsed_s: 360, distance_m: 400.0, start_index: 0, end_index: 0 },
	{ start_s: 360, elapsed_s: 120, distance_m: 0.0, start_index: 0, end_index: 0 },
	{ start_s: 480, elapsed_s: 186, distance_m: 200.0, start_index: 0, end_index: 0 },
]

expect {
	s = Laps.speed_1s(test_400_slow_200)
	t200 = Thresholds.effort_cover_s(s, Laps.rest_break_s, 200.0, 400.0, []) ?? 0.0
	(t200 - 186.0).abs() < 0.001
}
expect Thresholds.test_threshold("css", { series: Laps.speed_1s(test_400_slow_200), brk: Laps.rest_break_s, laps: test_400_slow_200 }, [], [], [], []) == Err(Implausible)
# a test is held to the world-record bound the derivation is: a 400 m in
# 200 s beside a 200 m in 95 s reads 1.90 m/s and is refused
test_past_record : List(Laps.Lap)
test_past_record = [
	{ start_s: 0, elapsed_s: 200, distance_m: 400.0, start_index: 0, end_index: 0 },
	{ start_s: 200, elapsed_s: 300, distance_m: 0.0, start_index: 0, end_index: 0 },
	{ start_s: 500, elapsed_s: 95, distance_m: 200.0, start_index: 0, end_index: 0 },
]

expect Thresholds.test_threshold("css", { series: Laps.speed_1s(test_past_record), brk: Laps.rest_break_s, laps: test_past_record }, [], [], [], []) == Err(Implausible)

# heart rate once per lap, at its end: above the Z3 ceiling (158 in
# expect_zb) after a lap swum faster than CSS, easy after one slower
css_lap_hr : List(Laps.Lap) -> List({ t : I64, v : F64 })
css_lap_hr = |laps|
	List.map(
		List.keep_if(laps, |l| l.distance_m > 0.0),
		|l| { t: l.start_s + l.elapsed_s, v: if (l.distance_m / I64.to_f64(l.elapsed_s) > 1.10) 165.0 else 125.0 },
	)

# A 400 m warm-up at CSS + 12 (412 s) before 4 x 200 at CSS - 3 (176 s):
# the warm-up ends with easy heart rate and stands for no 400 m effort,
# however hard the 200s are, so two such sessions hold no 400 m and derive
# nothing. Paired with the 200s, the warm-up would put CSS at 0.847 m/s,
# slower than the warm-up itself.
expect {
	laps = css_laps([{ m: 400.0, off: 12.0, rest: 30 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 20 }, { m: 200.0, off: -3.0, rest: 30 }, { m: 200.0, off: 12.0, rest: 0 }])
	s = Laps.speed_1s(laps)
	c = css_judged_covers(s, Laps.rest_break_s, Thresholds.swim_effort_ends(s, css_lap_hr(laps), Thresholds.expect_zb))
	c.t400 == 0.0 and (c.t200 - 176.0).abs() < 0.001 and Thresholds.css_window([c.t400, c.t400], [c.t200, c.t200]) == Err(TooFew)
}

# A swim read from its laps times its efforts over whole laps. A 500 m lap
# holding an easy 400 m and a hard 100 m (450 s) times no 400 m: spread
# over its seconds its average would read a 400 m in 360 s that was never
# swum. Two 200 m laps with no rest between them are a 400 m, a lone 200 m
# lap between rests is a 200 m, and one inside a stretch of 400 m or more
# is not. A run counts only where its last lap is flagged.
lap_at : I64, I64, F64 -> Laps.Lap
lap_at = |at, secs, m| { start_s: at, elapsed_s: secs, distance_m: m, start_index: 0, end_index: 0 }

expect {
	mixed = [lap_at(0, 450, 500.0), lap_at(450, 30, 0.0), lap_at(480, 176, 200.0)]
	Thresholds.lap_effort_s(mixed, 400.0, Thresholds.any_length, []) == Err(NotCovered)
		and Thresholds.lap_effort_s(mixed, 200.0, 400.0, []) == Ok(176.0)
		and ((Thresholds.effort_cover_s(Laps.speed_1s(mixed), Laps.rest_break_s, 400.0, Thresholds.any_length, []) ?? 0.0) - 360.0).abs() < 0.01
}
expect {
	split = [lap_at(0, 180, 200.0), lap_at(180, 182, 200.0), lap_at(362, 30, 0.0), lap_at(392, 176, 200.0)]
	Thresholds.lap_effort_s(split, 400.0, Thresholds.any_length, []) == Ok(362.0)
		and Thresholds.lap_effort_s(split, 200.0, 400.0, []) == Ok(176.0)
		and Thresholds.lap_effort_s(split, 200.0, 400.0, [Bool.True, Bool.True, Bool.False]) == Err(NotCovered)
}

# the session of sets, its 400s and 200s each ending hard, derives what it
# derives without the judgement: 200 / 184
expect {
	s = Laps.speed_1s(css_sets)
	c = css_judged_covers(s, Laps.rest_break_s, Thresholds.swim_effort_ends(s, css_lap_hr(css_sets), Thresholds.expect_zb))
	match Thresholds.css_window([c.t400, c.t400], [c.t200, c.t200]) {
		Ok(v) => (v - 200.0 / 184.0).abs() < 0.0001
		Err(_) => Bool.False
	}
}
# a second ends an effort only on heart rate recorded at or before it and
# within a length's interval: none recorded, or the last one older than
# that, ends none
expect {
	s = [{ t: 10, v: 1.0 }, { t: 200, v: 1.0 }, { t: 400, v: 1.0 }]
	Thresholds.swim_effort_ends(s, [{ t: 150, v: 170.0 }, { t: 200, v: 170.0 }], Thresholds.expect_zb) == [Bool.False, Bool.True, Bool.False]
		and Thresholds.swim_effort_ends(s, [], Thresholds.expect_zb) == [Bool.False, Bool.False, Bool.False]
}
# A swim's recording faults are dropped by physical limits alone: a second
# at 2.6 m/s, past the per-second cap, and 21 seconds at 2.45 m/s, under
# the cap but a mean no swimmer has held over the 50 m record's time (a GPS
# jump spread over a few fixes). A 25 m sprint at 2 m/s out of swimming at
# 1 m/s is kept whole.
expect {
	at = |t| if (t == 40) 2.6 else if (t >= 100 and t < 113) 2.0 else if (t >= 200 and t < 221) 2.45 else 1.0
	s = Iter.fold((1.I64..<301).iter(), [], |a, t| List.append(a, { t, v: at(t) }))
	kept = Thresholds.swim_clean_1s(s)
	List.len(kept) == 278 and List.all(kept, |p| p.t != 40 and (p.t < 200 or p.t >= 221)) and List.len(List.keep_if(kept, |p| p.t >= 100 and p.t < 113)) == 13
}
# A set with rests at the wall keeps every second, and so its load,
# whichever way the rests reach the series: 100 m repeats at 1.3 m/s
# between 20 s rests that leave holes, and 25 m sprints at 2 m/s between
# 45 s rests a stream records as drifting at 0.1 m/s, where most seconds
# around a sprint are rest and the sprint is many times their speed.
expect {
	holes = Iter.fold(
		(0.I64..<600).iter(),
		[],
		|a, t| {
			rep = t % 97
			if (t >= 120 and t < 520 and rep >= 77) a else List.append(a, { t, v: if (t >= 120 and t < 520) 1.3 else 0.9 })
		},
	)
	drift = Iter.fold((0.I64..<600).iter(), [], |a, t| List.append(a, { t, v: if (t % 58 < 13) 2.0 else 0.1 }))
	Thresholds.swim_clean_1s(holes) == holes and Thresholds.swim_clean_1s(drift) == drift
}
# A swim's heart rate judges its efforts by the rule every sport's derived
# threshold uses (ADR 0024): a steady 1,500 m at 130 bpm, under the Z3
# ceiling, is no hard effort; a set at 162 bpm, above it for most of 700 s,
# is; a swim with no heart rate is not, and its efforts set no threshold.
# Heart rate recorded once a length (every 25 s) is held across the length.
expect {
	swim = Iter.fold((1.I64..<1401).iter(), [], |a, t| List.append(a, { t, v: 1.07 }))
	per_length = |bpm| Iter.fold((0.I64..<57).iter(), [], |a, k| List.append(a, { t: k * 25, v: bpm }))
	!(Thresholds.swim_hard(per_length(130.0), swim, Thresholds.expect_zb))
		and Thresholds.swim_hard(per_length(162.0), List.take_first(swim, 700), Thresholds.expect_zb)
		and !(Thresholds.swim_hard([], swim, Thresholds.expect_zb))
}
expect (Thresholds.test_distance_m("5k") - 5000.0).abs() < 0.001 and (Thresholds.test_distance_m("3k") - 3000.0).abs() < 0.001
# fastest cover: 10 m/s for 50 s then 5 m/s for 50 s; the fastest 200 m is 20 s,
# and the fastest 600 m takes the 500 fast metres plus 100 slow ones, 70 s
expect {
	ts = Iter.fold((0.I64..<101).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	ds = Iter.fold((0.I64..<101).iter(), [], |acc, t| List.append(acc, if (t <= 50) t.to_f64() * 10.0 else 500.0 + (t - 50).to_f64() * 5.0))
	fast = Thresholds.fastest_cover_s(ts, ds, 200.0)
	long = Thresholds.fastest_cover_s(ts, ds, 600.0)
	match (fast, long) {
		(Ok(f), Ok(l)) => (f - 20.0).abs() < 0.001 and (l - 70.0).abs() < 0.001
		_ => False
	}
}
# a session shorter than the distance never covers it
expect Thresholds.fastest_cover_s([0.0, 10.0, 20.0], [0.0, 100.0, 200.0], 400.0) == Err(NotCovered)
expect Thresholds.fastest_cover_s([], [], 200.0) == Err(NotCovered)
# a stretch that overshoots the distance is scaled down to it at its own speed
expect
	match Thresholds.fastest_cover_s([0.0, 30.0], [0.0, 300.0], 200.0) {
		Ok(s) => (s - 20.0).abs() < 0.001
		Err(_) => False
	}
# each kind's threshold from synthetic streams: steady 250 W for 25 minutes
# makes ftp20 237.5 W and ramp 187.5 W, and has no 3-to-12-minute drop to fit
expect {
	w = Iter.fold((0.I64..<1500).iter(), [], |acc, t| List.append(acc, { t, v: 250.0 }))
	ftp = Thresholds.test_threshold("ftp20", Thresholds.no_swim, w, [], [], [])
	ramp = Thresholds.test_threshold("ramp", Thresholds.no_swim, w, [], [], [])
	cp = Thresholds.test_threshold("cp3-12", Thresholds.no_swim, w, [], [], [])
	match (ftp, ramp) {
		(Ok(f), Ok(r)) => (f - 237.5).abs() < 0.001 and (r - 187.5).abs() < 0.001 and cp == Err(Implausible)
		_ => False
	}
}
# 360 W for the first 3 minutes, 280 W after: the 12-minute best is the first
# 12 minutes at 300 W, and the line through (3 min, 360 W) and (12 min, 300 W)
# has its intercept at 280 W
expect {
	w = Iter.fold((0.I64..<900).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 180) 360.0 else 280.0 }))
	match Thresholds.test_threshold("cp3-12", Thresholds.no_swim, w, [], [], []) {
		Ok(cp) => (cp - 280.0).abs() < 0.001
		Err(_) => False
	}
}
# tt30 is the best 20-minute heart rate; a session too short for one names it
expect {
	hr = Iter.fold((0.I64..<1800).iter(), [], |acc, t| List.append(acc, { t, v: if (t < 600) 150.0 else 170.0 }))
	match Thresholds.test_threshold("tt30", Thresholds.no_swim, [], hr, [], []) {
		Ok(lthr) => (lthr - 170.0).abs() < 0.001
		Err(_) => False
	}
}
expect Thresholds.test_threshold("tt30", Thresholds.no_swim, [], [{ t: 0, v: 150.0 }], [], []) == Err(NeedsHr)
expect Thresholds.test_threshold("ftp20", Thresholds.no_swim, [], [], [], []) == Err(NeedsPower)
# a steady 4 m/s run covers its fastest 5 km in 1,250 s: the marked 5k test
# sets the hour's speed Riegel's equation gives, 3.768 m/s, the threshold a
# told 5 km in 20:50 gives
expect {
	ts = Iter.fold((0.I64..<1400).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	ds = List.map(ts, |t| t * 4.0)
	match (Thresholds.test_threshold("5k", Thresholds.no_swim, [], [], ts, ds), Thresholds.run_threshold_from_effort(5000.0, 1250.0)) {
		(Ok(s), Ok(told)) => (s - 3.7675).abs() < 0.0001 and (s - told).abs() < 0.000001
		_ => False
	}
}
# the same run's fastest 3 km, 750 s, sets the 3k test's threshold, the one
# a told 3 km in 12:30 gives
expect {
	ts = Iter.fold((0.I64..<1400).iter(), [], |acc, t| List.append(acc, t.to_f64()))
	ds = List.map(ts, |t| t * 4.0)
	match (Thresholds.test_threshold("3k", Thresholds.no_swim, [], [], ts, ds), Thresholds.run_threshold_from_effort(3000.0, 750.0)) {
		(Ok(s), Ok(told)) => (s - told).abs() < 0.000001 and (s - 4.0 * (3600.0.F64 / 750.0).pow(1.0 / 1.06 - 1.0)).abs() < 0.000001
		_ => False
	}
}
expect Thresholds.test_threshold("5k", Thresholds.no_swim, [], [], [0.0, 10.0], [0.0, 40.0]) == Err(NeedsDistance)
# a steady 500 m swim holds a 400 m but no separate 200 m, so it is no css
# test, and the test says the stream holds no such distance rather than
# that it has none
expect {
	steady = Iter.fold((1.I64..<501).iter(), [], |acc, t| List.append(acc, { t, v: 1.0 }))
	Thresholds.test_threshold("css", { series: steady, brk: 1, laps: [] }, [], [], [], []) == Err(NotCovered)
}
expect Thresholds.test_threshold("css", { series: Iter.fold((1.I64..<151).iter(), [], |acc, t| List.append(acc, { t, v: 1.0 })), brk: 1, laps: [] }, [], [], [], []) == Err(NotCovered)
expect Thresholds.test_threshold("css", Thresholds.no_swim, [], [], [], []) == Err(NeedsDistance)
expect Thresholds.test_threshold("nope", Thresholds.no_swim, [], [], [], []) == Err(UnknownKind)
expect Thresholds.test_family("css") == "Swim" and Thresholds.test_family("5k") == "Run" and Thresholds.test_family("3k") == "Run"
expect Thresholds.test_family("ftp20") == "" and Thresholds.test_family("tt30") == ""

# per-sport pace-engine config keys (same data-driven shape as the FTP/zone keys)
expect Thresholds.threshold_pace_key("Run") == "threshold_pace_run"
expect Thresholds.threshold_pace_key("Swim") == "threshold_pace_swim"

# A sparse recording's watts and heart rate are held to its next sample
# within its own bound: its 20-minute power best is read, and the heart
# rate over its best is judged, both of which the 1 Hz fill bound leaves
# with a hole after every sample
expect {
	time = Iter.fold((0.I64..=120).iter(), [], |acc, k| List.append(acc, k * 15))
	watts = List.map(time, |t| { t, v: 150.0 })
	hr = List.map(time, |t| { t, v: 165.0 })
	bound = Series.recording_bound(List.map(time, |t| t.to_f64()))
	held = |pairs, b| Series.resample_1s_pairs_within(pairs, Hold, b)
	window = { first_t: 301, last_t: 1500 }
	Curves.best_rolling_mean_1s(held(watts, bound), 1200).is_ok()
		and Curves.best_rolling_mean_1s(held(watts, Metrics.max_fill_gap), 1200).is_err()
		and Thresholds.judge_effort(held(hr, bound), window, Thresholds.expect_zb) == Hard
		and Thresholds.judge_effort(held(hr, Metrics.max_fill_gap), window, Thresholds.expect_zb) == Unjudged
}

# The hard line is ten times the longest interval a recording bridges, so a
# sparse recording's held heart rate misplaces a crossing of the Z3 ceiling
# by at most a tenth of it
expect Thresholds.effort_hard_s.to_i64_wrap() == 10 * Metrics.max_sample_gap_s

# A pace window no heart rate judged holds evidence only when its fastest
# 20 minutes stand above at least a quarter of its bests by the run family's
# easy margin: under 0.88 x 0.95 of the fastest those runs read easy against
# the threshold the fastest derives, at or over it the fastest is one more
# easy run. The lower quartile is the best at a quarter of the count rounded
# up: the slowest of up to four, the second of five to eight.
expect Thresholds.pace_contrast > 0.8359 and Thresholds.pace_contrast < 0.8361
expect Thresholds.pace_contrast_holds(3.6, 2.45) and Thresholds.pace_contrast_holds(1.0, 0.835)
expect !(Thresholds.pace_contrast_holds(1.0, 0.837)) and !(Thresholds.pace_contrast_holds(2.6, 2.45)) and !(Thresholds.pace_contrast_holds(0.0, 0.0))
expect Thresholds.lower_quartile([2.4, 2.5, 3.6]) == 2.4 and Thresholds.lower_quartile([2.4, 2.5, 3.5, 3.6]) == 2.4 and Thresholds.lower_quartile([2.3, 2.4, 2.9, 3.1, 3.4]) == 2.4 and Thresholds.lower_quartile([2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 2.9, 3.4]) == 2.4 and Thresholds.lower_quartile([2.45, 3.6]) == 2.45 and Thresholds.lower_quartile([]) == 0.0

# Strapless windows of Couch to 5K run/walks beside continuous runs, as the
# working and resting reader reads them on a phone's GPS. A slow runner,
# running 2.0 m/s and walking 1.5 in turn, her run/walks' bests 1.70 and
# their running read 1.67 to 1.73, beside jogs at 2.1: a run/walk read at
# either would stand for an easy pace under 0.836 x 2.1 = 1.76, and an easy
# jog would set the threshold. The same on rough GPS, running at 2.1 read
# 1.95, beside jogs at 2.4. Left out of the comparison, neither window
# holds evidence; a tempo run at 2.8 among the jogs still does, so the
# rule finds a hard effort a strapless run/walker runs.
expect {
	run_walks = |best| List.repeat({ best, run_walk: Bool.True }, 4)
	jogs = |best| List.repeat({ best, run_walk: Bool.False }, 3)
	holds = |w| {
		c = Thresholds.contrast_window(w)
		Thresholds.pace_contrast_holds(c.fastest, c.quartile)
	}
	slow = List.concat(run_walks(1.70), jogs(2.1))
	rough = List.concat(run_walks(1.95), jogs(2.4))
	tempo = List.concat(List.concat(run_walks(1.70), jogs(2.1)), [{ best: 2.8, run_walk: Bool.False }])
	!(holds(slow)) and !(holds(rough)) and holds(tempo) and !(holds(run_walks(1.7)))
}

# The window's fastest and lower quartile are read over its continuous
# runs alone, in any order, 0 each with none.
expect {
	c = Thresholds.contrast_window([{ best: 2.8, run_walk: Bool.False }, { best: 3.4, run_walk: Bool.True }, { best: 2.1, run_walk: Bool.False }, { best: 2.2, run_walk: Bool.False }])
	none = Thresholds.contrast_window([{ best: 1.7, run_walk: Bool.True }])
	c.fastest == 2.8 and c.quartile == 2.1 and none.fastest == 0.0 and none.quartile == 0.0 and !(Thresholds.pace_contrast_holds(2.8, 0.0))
}

# ── a told effort (ADR 0032) ────────────────────────────────────────

# Riegel's hour carried from three efforts, as fractions of their own
# speed: 0.917 from 2 km in 13:00, 0.952 from 5 km in 25:00 and 0.971 from
# 10 km in 36:00
expect {
	share = |d, t| Thresholds.run_hour_speed(d, t) / (d / t)
	(share(2000.0, 780.0) - 0.91707).abs() < 0.00001
		and (share(5000.0, 1500.0) - 0.95165).abs() < 0.00001
		and (share(10000.0, 2160.0) - 0.97150).abs() < 0.00001
}

# a beginner's 2 km in 13:00 sets 2.351 m/s, 7:05 a km; an intermediate's
# 5 km in 25:00 3.172 m/s, 5:15 a km; a trained runner's 10 km in 36:00
# 4.498 m/s, 3:42 a km; and a 5 km in 20:00 3.915 m/s, 4:15 a km
expect Thresholds.near(Thresholds.run_threshold_from_effort(2000.0, 780.0), 2.35147, 0.00001)
expect Thresholds.near(Thresholds.run_threshold_from_effort(5000.0, 1500.0), 3.17218, 0.00001)
expect Thresholds.near(Thresholds.run_threshold_from_effort(10000.0, 2160.0), 4.49768, 0.00001)
expect Thresholds.near(Thresholds.run_threshold_from_effort(5000.0, 1200.0), 3.91545, 0.00001)
expect {
	pace = |r|
		match r {
			Ok(v) => (1000.0 / v).round_to_i64_try().ok_or(0)
			Err(_) => 0
		}
	pace(Thresholds.run_threshold_from_effort(2000.0, 780.0)) == 425
		and pace(Thresholds.run_threshold_from_effort(5000.0, 1500.0)) == 315
		and pace(Thresholds.run_threshold_from_effort(10000.0, 2160.0)) == 222
		and pace(Thresholds.run_threshold_from_effort(5000.0, 1200.0)) == 255
}

# A time remembered 5% short raises the threshold 5.0% at every level, and
# 10% short 10.5%: an hour at the true threshold then scores 91 and 82
# rather than 100, and an easy hour at 0.75 of it 51 and 46 rather than 56.
expect {
	run = |d, t|
		match (Thresholds.run_threshold_from_effort(d, t), Thresholds.run_threshold_from_effort(d, t * 0.95), Thresholds.run_threshold_from_effort(d, t * 0.90)) {
			(Ok(v), Ok(v5), Ok(v10)) => {
				score = |speed, told| Scoring.pace_tss({ ngp_speed: speed, threshold_speed: told, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Run") })
				(v5 / v - 1.04958).abs() < 0.00001
					and (v10 / v - 1.10450).abs() < 0.00001
					and (score(v, v5) - 90.776).abs() < 0.001
					and (score(0.75 * v, v5) - 51.061).abs() < 0.001
					and (score(v, v10) - 81.972).abs() < 0.001
					and (score(0.75 * v, v10) - 46.109).abs() < 0.001
			}
			_ => Bool.False
		}
	run(2000.0, 780.0) and run(5000.0, 1500.0) and run(10000.0, 2160.0)
}

# Riegel's figures of 1.05 and 1.08 instead of 1.06 move the hour read from
# a 25-minute effort by +0.8% and -1.5%, and from a 13-minute one by +1.4%
# and -2.6%: the spread grows with the effort's distance from an hour
expect {
	at = |k, t| (3600.0.F64 / t).pow(1.0 / k - 1.0)
	spread = |k, t| at(k, t) / at(Thresholds.run_riegel_k, t) - 1.0
	(spread(1.05, 1500.0) - 0.00790).abs() < 0.00001
		and (spread(1.08, 1500.0) + 0.01518).abs() < 0.00001
		and (spread(1.05, 780.0) - 0.01384).abs() < 0.00001
		and (spread(1.08, 780.0) + 0.02637).abs() < 0.00001
}

# where the fixed factor of a marked 5k stood: 0.94 is Riegel's hour from a
# 20-minute 5 km within 0.05%, while from 30 minutes Riegel's is 0.9615,
# 2.3% above it
expect {
	share = |t| Thresholds.run_hour_speed(5000.0, t) / (5000.0 / t)
	(share(1200.0) / 0.94 - 1.0).abs() < 0.0005 and (share(1800.0) / 0.94 - 1.02290).abs() < 0.00001
}

# the edges of a told run: 1,500 m and the half marathon's 21,097.5 m are
# in, a centimetre either side out; a marathon is too long and 800 m in 4:10
# too short; 3.5 minutes is in, a tenth of a second less is short
expect Thresholds.run_threshold_from_effort(1500.0, 300.0).is_ok() and Thresholds.run_threshold_from_effort(1499.99, 300.0) == Err(TooShort)
expect Thresholds.run_threshold_from_effort(21097.5, 6000.0).is_ok() and Thresholds.run_threshold_from_effort(21097.51, 6000.0) == Err(TooLong)
expect Thresholds.run_threshold_from_effort(42195.0, 12600.0) == Err(TooLong) and Thresholds.run_threshold_from_effort(800.0, 250.0) == Err(TooShort)
expect Thresholds.run_threshold_from_effort(1500.0, 210.0).is_ok() and Thresholds.run_threshold_from_effort(1500.0, 209.9) == Err(TooShort)
expect Thresholds.run_threshold_from_effort(5000.0, 0.0) == Err(TooShort)

# the records: 5 km in 11:00 is past the 5,000 m record (12:35.36), the
# record itself is not, a hundredth faster is; a 4,999 m faster than the
# 3,000 m record's speed is past it too; a 1,500 m at the record's own
# 3:26.00 is no run past it, and lasts under 3.5 minutes
expect Thresholds.run_threshold_from_effort(5000.0, 660.0) == Err(PastRecord)
expect Thresholds.run_threshold_from_effort(5000.0, 755.36).is_ok() and Thresholds.run_threshold_from_effort(5000.0, 755.35) == Err(PastRecord)
expect Thresholds.run_threshold_from_effort(4999.0, 720.0) == Err(PastRecord)
expect Thresholds.run_threshold_from_effort(1500.0, 206.0) == Err(TooShort) and Thresholds.run_threshold_from_effort(1500.0, 205.9) == Err(PastRecord)
# the records' speeds fall with distance, so each bounds every longer run
expect {
	speeds = List.map(Thresholds.run_records, |r| r.metres / r.seconds)
	(List.fold(speeds, { ok: Bool.True, prev: 100.0 }, |acc, v| { ok: acc.ok and v < acc.prev, prev: v })).ok
		and Thresholds.run_record_speed(999.0) == 0.0 and (Thresholds.run_record_speed(1499.0) - 1000.0 / 131.96).abs() < 0.000001
		and (Thresholds.run_record_speed(7000.0) - 5000.0 / 755.36).abs() < 0.000001
}

# a beginner's 20 minutes at 130 W sets 123.5 W, an intermediate's at 230 W
# 218.5 W, a trained rider's at 320 W 304 W, by the relation a marked ftp20
# reads; an hour's 210 W is an FTP of 210 W
expect Thresholds.near(Thresholds.ftp_from_effort(1200, 130.0), 123.5, 0.0001)
expect Thresholds.near(Thresholds.ftp_from_effort(1200, 230.0), 218.5, 0.0001)
expect Thresholds.near(Thresholds.ftp_from_effort(1200, 320.0), 304.0, 0.0001)
expect Thresholds.near(Thresholds.ftp_from_effort(3600, 210.0), 210.0, 0.0001)
expect {
	w = Iter.fold((0.I64..<1500).iter(), [], |acc, t| List.append(acc, { t, v: 250.0 }))
	match (Thresholds.test_threshold("ftp20", Thresholds.no_swim, w, [], [], []), Thresholds.ftp_from_effort(1200, 250.0)) {
		(Ok(marked), Ok(told)) => marked == told
		_ => Bool.False
	}
}

# Power remembered 5% high raises the FTP 5%, 10% high 10%: an hour at the
# true FTP scores 91 and 83, an easy hour at 0.65 of it 38 and 35 rather
# than 42. The intermediate's FTPs are then 229.4 W and 240.4 W.
expect {
	ride = |w|
		match (Thresholds.ftp_from_effort(1200, w), Thresholds.ftp_from_effort(1200, w * 1.05), Thresholds.ftp_from_effort(1200, w * 1.10)) {
			(Ok(f), Ok(f5), Ok(f10)) => {
				score = |np, ftp| Scoring.tss_from_power({ np, ftp, dur_s: 3600.0 })
				(score(f, f5) - 90.703).abs() < 0.001
					and (score(0.65 * f, f5) - 38.322).abs() < 0.001
					and (score(f, f10) - 82.645).abs() < 0.001
					and (score(0.65 * f, f10) - 34.917).abs() < 0.001
			}
			_ => Bool.False
		}
	ride(130.0) and ride(230.0) and ride(320.0)
		and Thresholds.near(Thresholds.ftp_from_effort(1200, 230.0 * 1.05), 229.425, 0.0001)
		and Thresholds.near(Thresholds.ftp_from_effort(1200, 230.0 * 1.10), 240.35, 0.0001)
}

# the edges: a second either side of 20 minutes and of the hour, and a
# 5-minute 280 W, set none; no watts set none
expect Thresholds.ftp_from_effort(1199, 230.0) == Err(UnpublishedDuration) and Thresholds.ftp_from_effort(1201, 230.0) == Err(UnpublishedDuration)
expect Thresholds.ftp_from_effort(3599, 210.0) == Err(UnpublishedDuration) and Thresholds.ftp_from_effort(3601, 210.0) == Err(UnpublishedDuration)
expect Thresholds.ftp_from_effort(300, 280.0) == Err(UnpublishedDuration)
expect Thresholds.ftp_from_effort(1200, 0.0) == Err(NoEffort) and Thresholds.ftp_from_effort(3600, -5.0) == Err(NoEffort)

# Concept2's own example, a 2:05 split, is 179.2 W; held for 20:50 over
# 5,000 m it sets an FTP of 170.24 W, and 186.41 W on an erg whose scale
# reads 1.095
expect Thresholds.near(Thresholds.erg_ftp_from_effort(5000.0, 1250.0, 1.0), 170.24, 0.0001)
expect Thresholds.near(Thresholds.erg_ftp_from_effort(5000.0, 1250.0, 1.095), 170.24 * 1.095, 0.0001)

# a beginner's 4,000 m in 20:00, a 2:30.0 split, sets 98.5 W; an
# intermediate's 6,000 m in 24:00, 2:00.0, 192.4 W; a trained rower's
# 6,000 m in 20:30, 1:42.5, 308.8 W
expect Thresholds.near(Thresholds.erg_ftp_from_effort(4000.0, 1200.0, 1.0), 98.5185, 0.0001)
expect Thresholds.near(Thresholds.erg_ftp_from_effort(6000.0, 1440.0, 1.0), 192.4190, 0.0001)
expect Thresholds.near(Thresholds.erg_ftp_from_effort(6000.0, 1230.0, 1.0), 308.7593, 0.0001)

# The cube: the intermediate's 24:00 remembered 5% short raises the FTP
# 16.6%, 10% short 37.2%, so an hour at the true FTP scores 74 and 53. The
# beginner's 20:00 and the trained rower's 20:30 remembered short fall under
# 20 minutes and are refused. Monitor watts remembered 5% or 10% high score
# the hour 91 and 83, as on a bike.
expect {
	match (Thresholds.erg_ftp_from_effort(6000.0, 1440.0, 1.0), Thresholds.erg_ftp_from_effort(6000.0, 1368.0, 1.0), Thresholds.erg_ftp_from_effort(6000.0, 1296.0, 1.0)) {
		(Ok(f), Ok(f5), Ok(f10)) => {
			score = |np, ftp| Scoring.tss_from_power({ np, ftp, dur_s: 3600.0 })
			(f5 / f - 1.16635).abs() < 0.00001
				and (f10 / f - 1.37174).abs() < 0.00001
				and (score(f, f5) - 73.509).abs() < 0.001
				and (score(f, f10) - 53.144).abs() < 0.001
		}
		_ => Bool.False
	}
}
expect Thresholds.erg_ftp_from_effort(4000.0, 1140.0, 1.0) == Err(TooShort) and Thresholds.erg_ftp_from_effort(6000.0, 1168.5, 1.0) == Err(TooShort)
expect {
	match (Thresholds.erg_ftp_from_watts(1300.0, 200.0), Thresholds.erg_ftp_from_watts(1300.0, 210.0), Thresholds.erg_ftp_from_watts(1300.0, 220.0)) {
		(Ok(f), Ok(f5), Ok(f10)) =>
			(f - 190.0).abs() < 0.0001
				and (Scoring.tss_from_power({ np: f, ftp: f5, dur_s: 3600.0 }) - 90.703).abs() < 0.001
				and (Scoring.tss_from_power({ np: f, ftp: f10, dur_s: 3600.0 }) - 82.645).abs() < 0.001
		_ => Bool.False
	}
}

# the edges: 20 minutes is in and a tenth of a second less is short, as is
# a 2,000 m in 8:10; an average at erg_record_speed is in and past it out;
# no distance and no watts set none
expect Thresholds.erg_ftp_from_effort(4000.0, 1200.0, 1.0).is_ok() and Thresholds.erg_ftp_from_effort(4000.0, 1199.9, 1.0) == Err(TooShort)
expect Thresholds.erg_ftp_from_effort(2000.0, 490.0, 1.0) == Err(TooShort)
expect Thresholds.erg_ftp_from_effort(10800.0, 1200.0, 1.0).is_ok() and Thresholds.erg_ftp_from_effort(10801.0, 1200.0, 1.0) == Err(PastRecord)
expect Thresholds.erg_ftp_from_effort(0.0, 1300.0, 1.0) == Err(TooShort)
expect Thresholds.erg_ftp_from_watts(1199.0, 180.0) == Err(TooShort) and Thresholds.erg_ftp_from_watts(1200.0, 0.0) == Err(NoEffort) and Thresholds.erg_ftp_from_watts(1200.0, 180.0).is_ok()

# a beginner's 400 m in 10:00 and 200 m in 4:40 set 0.625 m/s, 2:40 a
# 100 m; an intermediate's 7:00 and 3:20 0.909 m/s, 1:50; a trained
# swimmer's 5:00 and 2:24 1.282 m/s, 1:18; each the CSS a marked css test
# of the same two times stores
expect {
	same = |t4, t2|
		match (Thresholds.css_from_times(Metres, t4, t2), Thresholds.css_pair(t4, t2)) {
			(Ok(told), Ok(marked)) => told == marked
			_ => Bool.False
		}
	Thresholds.near(Thresholds.css_from_times(Metres, 600.0, 280.0), 0.625, 0.000001)
		and Thresholds.near(Thresholds.css_from_times(Metres, 420.0, 200.0), 200.0 / 220.0, 0.000001)
		and Thresholds.near(Thresholds.css_from_times(Metres, 300.0, 144.0), 200.0 / 156.0, 0.000001)
		and same(600.0, 280.0) and same(420.0, 200.0) and same(300.0, 144.0)
}

# Both times remembered 5% or 10% short raise CSS by 1/0.95 and 1/0.90,
# and an hour at the true CSS scores 86 and 73. One time remembered 5%
# short moves CSS twice as far, either way: the 200 alone scores the hour
# 114. The 400 alone scores it 74 for the beginner; for the intermediate
# and the trained swimmer a 400 m 5% short is faster per length than
# their 200 m, and the pair is refused.
expect {
	swim = |t4, t2, only200|
		match (Thresholds.css_from_times(Metres, t4, t2), Thresholds.css_from_times(Metres, t4 * 0.95, t2 * 0.95), Thresholds.css_from_times(Metres, t4 * 0.90, t2 * 0.90), Thresholds.css_from_times(Metres, t4, t2 * 0.95)) {
			(Ok(c), Ok(c5), Ok(c10), Ok(c200)) => {
				score = |told| Scoring.pace_tss({ ngp_speed: c, threshold_speed: told, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Swim") })
				(score(c5) - 85.737).abs() < 0.001
					and (score(c10) - 72.9).abs() < 0.001
					and (score(c200) - only200).abs() < 0.001
			}
			_ => Bool.False
		}
	beginner400 =
		match Thresholds.css_from_times(Metres, 570.0, 280.0) {
			Ok(c400) => (Scoring.pace_tss({ ngp_speed: 0.625, threshold_speed: c400, dur_s: 3600.0, exponent: Sports.pace_tss_exponent("Swim") }) - 74.429).abs() < 0.001
			Err(_) => Bool.False
		}
	swim(600.0, 280.0, 113.708) and swim(420.0, 200.0, 114.266) and swim(300.0, 144.0, 114.495)
		and beginner400
		and Thresholds.css_from_times(Metres, 399.0, 200.0) == Err(NotHard)
		and Thresholds.css_from_times(Metres, 285.0, 144.0) == Err(NotHard)
}

# a yards pool's 400 yd in 6:24 and 200 yd in 3:00 set 182.88 / 204 m/s
expect Thresholds.near(Thresholds.css_from_times(Yards, 384.0, 180.0), 182.88 / 204.0, 0.000001)

# the edges: one time alone sets none; a 200 faster per length than the
# 400 by exactly the gap is in, by less is not; a CSS just under the 400 m
# record's speed is in, one past it out
expect Thresholds.css_from_times(Metres, 480.0, 0.0) == Err(OneTime) and Thresholds.css_from_times(Metres, 0.0, 230.0) == Err(OneTime)
expect Thresholds.css_from_times(Metres, 401.0, 200.0).is_ok() and Thresholds.css_from_times(Metres, 400.9, 200.0) == Err(NotHard)
expect Thresholds.css_from_times(Metres, 210.0, 100.0).is_ok() and Thresholds.css_from_times(Metres, 209.9, 100.0) == Err(PastRecord)

# a race-distance best is held to the record over its distance: 5 km in
# 12:35.36 holds and a hundredth faster does not, a 1 km is held to the
# 1,000 m record, and a marathon to the half marathon's speed
expect Thresholds.race_time_holds(5000.0, 755.36) and !(Thresholds.race_time_holds(5000.0, 755.35))
expect Thresholds.race_time_holds(1000.0, 131.96) and !(Thresholds.race_time_holds(1000.0, 131.0)) and !(Thresholds.race_time_holds(1000.0, 0.0))
expect Thresholds.race_time_holds(42195.0, 42195.0 * 3411.0 / 21097.5) and !(Thresholds.race_time_holds(42195.0, 6800.0))

# A 19:30 5 km with heart rate above zone 3 for its last 15 minutes is
# hard, by its own 1170 s; an easy 30 km whose half marathon held heart
# rate above zone 3 for its last ten minutes is not
expect Thresholds.race_hard(900, 1170.0) and !(Thresholds.race_hard(600, 6000.0)) and Thresholds.race_hard(293, 1170.0) and !(Thresholds.race_hard(292, 1170.0))

# a run test's distance in SQL, every other kind 0
expect Thresholds.test_distance_sql("t.kind") == "(CASE t.kind WHEN '5k' THEN 5000 WHEN '3k' THEN 3000 ELSE 0 END)"
