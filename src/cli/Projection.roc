import Dates
import Fitness
import Metrics
import Scoring
import Targets
import core.Load
import core.Sports
Projection :: [].{
	# ── the plan's load, projected forward ──────────────────────────────
	# Pricing planned sessions, estimating the untargeted ones from history,
	# walking the projection day by day, and checking the forecast against
	# the record (ADR 0010, ADR 0022). Pure: no I/O.

	## deterministic TSS of a structured target's WORK (ADR 0014 targets as the input):
	## (watts/ftp)² × hours × 100 — the same arithmetic analyze runs on real
	## watts, over the work the target names. It understates the session (warmup and
	## recoveries carry load the target does not describe); the projection publishes
	## how many sessions contributed so that understatement is data, not surprise.
	tss_from_target : { reps : I64, dur_s : I64, watts : F64, ftp : F64 } -> F64
	tss_from_target = |{ reps, dur_s, watts, ftp }|
		if (ftp <= 0.0) 0.0
		else {
			hours = ((reps * dur_s)).to_f64() / 3600.0
			intensity = watts / ftp
			intensity * intensity * hours * 100.0
		}

	## What a planned target is expected to load, on the same ladder analyze scores
	## a finished session by, rung chosen by the target's own signal:
	##   power  TSS against the ride FTP (tss_from_target)
	##   pace   the pace rung's load against the 60-day threshold speed of the
	##          sport FAMILY the pace unit names, the one whose threshold is
	##          nearest the target pace (steady_pace_load: rTSS at the family's
	##          exponent, or for a /500m split the Concept2 watts of both). A
	##          planned session names no sport, so the threshold is pooled over
	##          the family; analyze prices the finished session against its own
	##          sport type, so a treadmill, trail or virtual session can score
	##          differently from its projection. An intensity beyond
	##          max_plausible_if (pace_intensity) is refused, as analyze refuses it.
	##   hr     hrTSS at the rate of the zone the band's midpoint falls in, under the
	##          athlete's global zones (the sport is not known until the day)
	##   zone   hrTSS at that zone's rate; the zone number needs no bounds
	##   rpe    session-RPE load, hours × RPE × 10
	## A target the inputs cannot price is Unprojected with the reason, never a
	## silent zero: the projection says how much of the plan it could not see.
	ProjectionInputs : { ftp : F64, zones : [NoZones, Zones(Metrics.ZoneBounds)], pace_thresholds : List({ family : Str, speed : F64 }) }

	projected_load : Targets.Target, ProjectionInputs -> [Load(F64), Unprojected(Str)]
	projected_load = |t, inp| {
		hours = ((t.reps * t.dur_s)).to_f64() / 3600.0
		if t.kind == "power" {
			if (inp.ftp > 0.0) Load(tss_from_target({ reps: t.reps, dur_s: t.dur_s, watts: t.watts, ftp: inp.ftp })) else Unprojected("no_ftp")
		} else if t.kind == "zone" {
			Load(hours * hr_zone_rate(t.zone))
		} else if t.kind == "hr" {
			match inp.zones {
				Zones(zb) => {
					mid = ((t.hr_lo + t.hr_hi)).to_f64() / 2.0
					Load(hours * hr_zone_rate((Metrics.zone_of(mid, zb)).to_i64()))
				}
				NoZones => Unprojected("no_hr_zones")
			}
		} else if t.kind == "rpe" {
			Load(Scoring.srpe_load({ rpe: (t.rpe).to_f64(), moving_time: t.reps * t.dur_s }))
		} else if t.kind == "pace" {
			fams = Sports.pace_unit_families(t.pace_unit)
			speed = if (t.pace_s > 0.0) Targets.pace_unit_m(t.pace_unit) / t.pace_s else 0.0
			thr = family_threshold(fams, inp.pace_thresholds, speed)
			match thr {
				Ok(p) if speed > 0.0 => {
					dur_s = if (t.dist_m > 0.0) (t.reps).to_f64() * t.dist_m / speed else ((t.reps * t.dur_s)).to_f64()
					Load(Scoring.steady_pace_load(p.family, speed, p.speed, dur_s))
				}
				_ => Unprojected("no_threshold_pace")
			}
		} else {
			Unprojected("no_target")
		}
	}

	# The threshold a pace target is priced against. A pace unit names its
	# families in Sports order (/km and /mi read run, then walk), and the first
	# family with a threshold that puts the target inside the plausible band
	# prices it: a speed at least min_family_if of the threshold speed, and an
	# intensity (pace_intensity, the ratio of Concept2 watts for a /500m split)
	# at most max_plausible_if. An easy run pace prices against run; a pace too
	# slow to be a run at that threshold (below min_family_if) falls to walk; a
	# pace beyond max_plausible_if of every threshold is not projected.
	family_threshold : List(Str), List({ family : Str, speed : F64 }), F64 -> Try({ family : Str, speed : F64 }, [NoFamily])
	family_threshold = |fams, cands, speed|
		match fams {
			[] => Err(NoFamily)
			[fam, .. as rest] =>
				match List.first(List.keep_if(cands, |c| c.family == fam and c.speed > 0.0)) {
					Ok(c) if speed / c.speed >= min_family_if and Scoring.pace_intensity(fam, speed, c.speed) <= Scoring.max_plausible_if => Ok(c)
					_ => family_threshold(rest, cands, speed)
				}
		}

	# the lowest intensity a target pace can carry and still belong to a family:
	# a run at under 45% of its threshold speed is a walk
	min_family_if : F64
	min_family_if = 0.45

	# the hrTSS-per-hour rate of HR zone n, 1-5; the top rate above zone 5
	hr_zone_rate : I64 -> F64
	hr_zone_rate = |n| {
		f = Scoring.hr_tss_per_hour
		if (n <= 1) f.z1 else if (n == 2) f.z2 else if (n == 3) f.z3 else if (n == 4) f.z4 else f.z5
	}

	## the hypothetical-plan literal (ADR 0010): comma-separated
	## `<YYYY-MM-DD>=<target>` pairs, the target in any kind parse_any_target
	## reads. Caller input, echoed back verbatim, NEVER stored — the recorded plan
	## stays the single source of adherence truth. Errors name the half that failed
	## so the caller's refusal carries the same codes the stored surfaces use
	## (bad_date / bad_target).
	parse_plan_literal : Str -> Try(List({ date : Str, days : I64, target : Targets.Target }), [PairDate(Str), PairTarget(Str)])
	parse_plan_literal = |lit|
		List.map_try(
			Str.split_on(lit, ","),
			|pair|
				match Str.split_first(pair, "=") {
					Err(_) => Err(PairDate(pair))
					Ok({ before: date, after: tgt }) =>
						if !(Dates.is_canonical_date(date)) {
							Err(PairDate(date))
						} else {
							match (Dates.date_str_to_days(date), Targets.parse_any_target(tgt)) {
								(Ok(days), Ok(t)) => Ok({ date, days, target: t })
								(Err(_), _) => Err(PairDate(date))
								(_, Err(_)) => Err(PairTarget(tgt))
							}
						}
				},
		)

	## the projection walk (ADR 0010): the state Load.days_from reaches on the
	## horizon, walking from a measured baseline over (day, tss) contributions,
	## and the baseline itself when the horizon does not lie past it.
	project_walk : { ctl : F64, atl : F64 }, I64, I64, List({ d : I64, tss : F64 }) -> { ctl : F64, atl : F64, tsb : F64 }
	project_walk = |base, base_days, horizon_days, loads| walk_end(base, Load.days_from(base, base_days, horizon_days, loads))

	walk_end : { ctl : F64, atl : F64 }, List(Load.Day) -> { ctl : F64, atl : F64, tsb : F64 }
	walk_end = |base, days|
		match List.last(days) {
			Ok(x) => { ctl: x.ctl, atl: x.atl, tsb: x.tsb }
			Err(_) => { ctl: base.ctl, atl: base.atl, tsb: base.ctl - base.atl }
		}

	## price each session in a window by its target: the (day, load) pairs,
	## and the sessions whose target could not price them, with the reason
	## (ADR 0009: unpriced is stated, never a silent zero)
	price_sessions : List(PlanSession), ProjectionInputs -> { loads : List({ d : I64, tss : F64 }), unprojected : List({ date : Str, target_literal : Str, reason_code : Str }) }
	price_sessions = |sessions, inp|
		List.fold(
			sessions,
			{ loads: [], unprojected: [] },
			|acc, s|
				match projected_load(s.target, inp) {
					Load(x) => { ..acc, loads: List.append(acc.loads, { d: s.d, tss: x }) }
					Unprojected(r) => { ..acc, unprojected: List.append(acc.unprojected, { date: s.date, target_literal: Targets.target_literal(s.target), reason_code: r }) }
				},
		)

	## a planned session as a projection reads it: its day and target, and
	## the words that say what kind of session it is, its type and detail
	PlanSession : { date : Str, d : I64, target : Targets.Target, kind : Str, detail : Str }

	## one scored session of the athlete's history as an estimate reads it:
	## the type of the planned session it completed ("" when none), its
	## sport family, its load and its moving time
	HistorySession : { kind : Str, family : Str, load : F64, moving_s : I64 }

	## how an estimate averages a group of sessions: the middle value or
	## the mean
	Average : [Median, Mean]

	## what a projection does with a day its plan does not price (ADR 0022):
	## the recorded plan is filled from the athlete's own history, the
	## sessions of the estimate's window averaged as `average` says and the
	## mean daily load of the habit's window; a hypothetical plan is taken
	## as written, so a day it does not name is a rest day of that plan
	Fill : [AsWritten, FromHistory({ sessions : List(HistorySession), habit : [NoHabit, Habit(F64)], average : Average })]

	## the settings a recorded plan is filled by (ADR 0022): the days of
	## sessions an estimate reads, how it averages them, and the days of
	## daily load whose mean an unplanned day carries, each window ending
	## on the baseline day
	EstimateSettings : { window_days : I64, average : Average, habit_days : I64 }

	estimate_settings : EstimateSettings
	estimate_settings = { window_days: 90, average: Median, habit_days: 28 }

	## the fewest sessions a group of history needs before its average stands
	## for a planned session, so one odd session does not set the estimate
	estimate_min_sessions : U64
	estimate_min_sessions = 3

	## The load a session no target prices is expected to carry, from the
	## athlete's own history: the average load per hour of the first group
	## holding estimate_min_sessions sessions, of the sessions that completed
	## a planned session of the same type (case folded), then the sessions
	## of the first sport a word of the type or detail names, then every
	## session; times the session's duration, `dur_s` when it is known
	## (above 0), else that group's average moving time. No group large
	## enough is NoHistory: nothing stands in for a missing history.
	estimate_load : List(HistorySession), Str, Str, I64, Average -> [Estimated(F64), NoHistory]
	estimate_load = |hist, kind, detail, dur_s, average| {
		usable = List.keep_if(hist, |h| h.moving_s > 0 and h.load >= 0.0)
		low = Str.with_ascii_lowercased(kind)
		by_kind = if (low == "") [] else List.keep_if(usable, |h| Str.with_ascii_lowercased(h.kind) == low)
		by_sport = sport_sessions(usable, session_words("${kind} ${detail}"))
		avg = |xs|
			match average {
				Median => Metrics.median_of(xs)
				Mean => mean_of(xs)
			}
		match List.first(List.keep_if([by_kind, by_sport, usable], |g| List.len(g) >= estimate_min_sessions)) {
			Ok(g) => {
				rate = avg(List.map(g, |h| h.load * 3600.0 / (h.moving_s).to_f64()))
				secs = if (dur_s > 0) (dur_s).to_f64() else avg(List.map(g, |h| (h.moving_s).to_f64()))
				Estimated(rate * secs / 3600.0)
			}
			Err(_) => NoHistory
		}
	}

	# the sessions of the first word that names a sport the history holds:
	# the word read as a family word or a sport's spelling (Sports.family_head),
	# compared with each session's family case folded
	sport_sessions : List(HistorySession), List(Str) -> List(HistorySession)
	sport_sessions = |hist, words|
		match words {
			[] => []
			[w, .. as rest] => {
				head = Str.with_ascii_lowercased(Sports.family_head(w))
				found = List.keep_if(hist, |h| Str.with_ascii_lowercased(h.family) == head)
				if (List.is_empty(found)) sport_sessions(hist, rest) else found
			}
		}

	# the words of a text: runs of ASCII letters, in order
	session_words : Str -> List(Str)
	session_words = |text| {
		spaced = List.map(Str.to_utf8(text), |b| if ((b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')) b else ' ')
		List.keep_if(Str.split_on(Str.from_utf8_lossy(spaced), " "), |w| w != "")
	}

	# the mean of a list, 0.0 for none
	mean_of : List(F64) -> F64
	mean_of = |xs| if (List.is_empty(xs)) 0.0 else List.fold(xs, 0.0, |t, x| t + x) / (List.len(xs)).to_f64()

	# one session's load and where it came from: its target when the inputs
	# price it, zero for a rest session, else the estimate from history
	# when the plan is filled from it, else nothing
	session_load : PlanSession, ProjectionInputs, Fill -> { d : I64, tss : F64, source : Str }
	session_load = |s, inp, fill|
		match projected_load(s.target, inp) {
			Load(x) => { d: s.d, tss: x, source: "target" }
			Unprojected(_) =>
				if Str.with_ascii_lowercased(s.kind) == "rest" {
					{ d: s.d, tss: 0.0, source: "rest" }
				} else {
					match fill {
						AsWritten => { d: s.d, tss: 0.0, source: "none" }
						FromHistory(h) =>
							match estimate_load(h.sessions, s.kind, s.detail, target_work_s(s.target), h.average) {
								Estimated(x) => { d: s.d, tss: x, source: "estimate" }
								NoHistory => { d: s.d, tss: 0.0, source: "none" }
							}
					}
				}
		}

	# the work time a target names, in seconds: its reps times its rep
	# time, or for a distance rep the time its pace takes to cover the
	# distance (ADR 0019); 0 for no target
	target_work_s : Targets.Target -> I64
	target_work_s = |t|
		if t.dist_m > 0.0 {
			unit_m = Targets.pace_unit_m(t.pace_unit)
			if (unit_m > 0.0 and t.pace_s > 0.0) ((t.reps).to_f64() * t.dist_m * t.pace_s / unit_m).round_to_i64_try().ok_or(0) else 0
		} else {
			t.reps * t.dur_s
		}

	# a day no session names: the recent daily mean when the plan is filled
	# from history, a rest day of a plan taken as written
	unplanned_day : Fill -> { tss : F64, source : Str }
	unplanned_day = |fill|
		match fill {
			AsWritten => { tss: 0.0, source: "rest" }
			FromHistory(h) =>
				match h.habit {
					Habit(x) => { tss: x, source: "habit" }
					NoHabit => { tss: 0.0, source: "none" }
				}
		}

	# a day holding several sessions names the least certain source among
	# those that carry a load, in the order estimate, then target, then rest;
	# none only when no session on it carries one
	source_rank : Str -> U64
	source_rank = |s| if (s == "none") 0 else if (s == "estimate") 1 else if (s == "target") 2 else 3

	## one day of a projection: its load, where that load came from (ADR
	## 0022), and the state the walk leaves. `load_known` is false when a
	## session on the day has nothing to estimate from: its load then counts
	## only the sessions that carried one, and a day where none did reads
	## source none and load 0.
	ProjectedDay : { date : Str, load : F64, load_known : Bool, load_source : Str, ctl : F64, atl : F64, tsb : F64 }

	## A plan projected onto a horizon (ADR 0010, ADR 0019, ADR 0022): every
	## day after the baseline day through the horizon carries a load and its
	## source, and one walk from the baseline gives both the state on the
	## horizon and the day-by-day series. A horizon at or before the baseline
	## has no series and states the baseline. `projected` counts the sessions
	## their target priced and `unprojected` names the rest with the reason.
	project_plan : { ctl : F64, atl : F64 }, I64, I64, List(PlanSession), ProjectionInputs, Fill -> { ctl : F64, atl : F64, tsb : F64, considered : U64, projected : U64, unprojected : List({ date : Str, target_literal : Str, reason_code : Str }), series : List(ProjectedDay), sources : Load.Mix }
	project_plan = |base, base_days, horizon, sessions, inp, fill| {
		in_window = List.keep_if(sessions, |s| s.d > base_days and s.d <= horizon)
		priced = price_sessions(in_window, inp)
		loaded = List.map(in_window, |s| session_load(s, inp, fill))
		span = if (horizon > base_days) (horizon - base_days).to_u64_wrap() else 0
		walked = Iter.fold(
			(0.U64..<span).iter(),
			{ ctl: base.ctl, atl: base.atl, out: List.with_capacity(span) },
			|acc, i| {
				d = base_days + 1 + i.to_i64_wrap()
				on = List.keep_if(loaded, |x| x.d == d)
				day =
					match on {
						[] => {
							u = unplanned_day(fill)
							{ tss: u.tss, source: u.source, missing: u.source == "none" }
						}
						_ => {
							carried = List.keep_if(on, |x| x.source != "none")
							source =
								match carried {
									[] => "none"
									[first, ..] => List.fold(carried, first.source, |w, x| if (source_rank(x.source) < source_rank(w)) x.source else w)
								}
							{ tss: List.fold(carried, 0.0, |t, x| t + x.tss), source, missing: List.any(on, |x| x.source == "none") }
						}
					}
				s = Load.step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss: day.tss })
				load_known : Bool
				load_known = !(day.missing)
				{ ctl: s.ctl, atl: s.atl, out: List.append(acc.out, { date: Dates.days_to_date_str(d), load: day.tss, load_known, load_source: day.source, ctl: s.ctl, atl: s.atl, tsb: s.tsb }) }
			},
		)
		at = match List.last(walked.out) {
			Ok(x) => { ctl: x.ctl, atl: x.atl, tsb: x.tsb }
			Err(_) => { ctl: base.ctl, atl: base.atl, tsb: base.ctl - base.atl }
		}
		{ ctl: at.ctl, atl: at.atl, tsb: at.tsb, considered: List.len(in_window), projected: List.len(priced.loads), unprojected: priced.unprojected, series: walked.out, sources: Load.mix_of(List.map(walked.out, |x| x.load_source)) }
	}

	# ── the forecast check (ADR 0022) ───────────────────────────────────
	# The projection's forecast measured against the record: at the end of
	# each past week the engine is given only what it knew that day, the
	# history through the day and the plan as it then stood, and the state
	# project_plan forecasts some days ahead is compared with the state
	# daily_load recorded on that day. Arithmetic only: errors, no verdict
	# (ADR 0012).

	## a scored session of the history with the day it started on
	HistoryRow : { day : I64, session : HistorySession }

	## one recorded day of daily load and the state the record gives it
	RecordedDay : { d : I64, tss : F64, ctl : F64, atl : F64, tsb : F64 }

	## a planned session with its row id and the day it was written,
	## Unknown when its creation time does not read as a date
	PlanRow : { id : I64, created : [On(I64), Unknown], session : PlanSession }

	## The fill a recorded plan gets at the end of a baseline day: the
	## sessions that started in the estimate's window and the mean daily
	## load of the recorded days in the habit's window, both ending on the
	## baseline day. No recorded day in the habit's window is NoHabit.
	fill_at : List(HistoryRow), List(RecordedDay), I64, EstimateSettings -> Fill
	fill_at = |hist, days, base, set| {
		sessions = List.map(List.keep_if(hist, |h| h.day > base - set.window_days and h.day <= base), |h| h.session)
		span = List.keep_if(days, |x| x.d > base - set.habit_days and x.d <= base)
		habit = if (List.is_empty(span)) NoHabit else Habit(mean_of(List.map(span, |x| x.tss)))
		FromHistory({ sessions, habit, average: set.average })
	}

	## The plan as it stood at the end of a baseline day: every session
	## written on or before that day for a later one, whatever became of it
	## since, done and skipped alike. A day written more than once keeps
	## its latest session, the one the rule of one open session per day
	## leaves open. A session whose creation day is Unknown is left out.
	plan_at : List(PlanRow), I64 -> List(PlanSession)
	plan_at = |rows, base| {
		known = List.keep_if(
			rows,
			|r|
				match r.created {
					On(c) => c <= base and r.session.d > base
					Unknown => Bool.False
				},
		)
		List.map(List.keep_if(known, |r| !(List.any(known, |o| o.session.d == r.session.d and o.id > r.id))), |r| r.session)
	}

	## what a forecast check reads: the recorded days, the scored sessions,
	## every planned session, the inputs targets are priced against, and
	## the settings the plan is filled by
	CheckSource : { days : List(RecordedDay), hist : List(HistoryRow), plan : List(PlanRow), inp : ProjectionInputs, settings : EstimateSettings }

	## one forecast, the state recorded on its baseline day, what was
	## recorded on the day it was made for, and where the loads of its
	## projected days came from
	Checked : { base : I64, start : { ctl : F64, atl : F64, tsb : F64 }, forecast : { ctl : F64, atl : F64, tsb : F64 }, recorded : { ctl : F64, atl : F64, tsb : F64 }, sources : Load.Mix }

	## The forecast each baseline day would have made for the day
	## `days_out` after it, beside what the record holds for that day. The
	## walk is project_plan from the recorded state of the baseline day,
	## over the plan and the fill as they stood then. A baseline or a
	## forecast day the record does not hold is left out.
	backtest : CheckSource, List(I64), I64 -> List(Checked)
	backtest = |src, bases, days_out|
		List.keep_oks(
			bases,
			|b|
				match (List.find_first(src.days, |x| x.d == b), List.find_first(src.days, |x| x.d == b + days_out)) {
					(Ok(at), Ok(then)) => {
						p = project_plan({ ctl: at.ctl, atl: at.atl }, b, b + days_out, plan_at(src.plan, b), src.inp, fill_at(src.hist, src.days, b, src.settings))
						Ok({ base: b, start: { ctl: at.ctl, atl: at.atl, tsb: at.tsb }, forecast: { ctl: p.ctl, atl: p.atl, tsb: p.tsb }, recorded: { ctl: then.ctl, atl: then.atl, tsb: then.tsb }, sources: p.sources })
					}
					_ => Err(NotRecorded)
				},
		)

	## errors, each a forecast minus its record: the mean of their sizes,
	## their mean, and the largest size; all 0.0 for none
	ErrorSummary : { mae : F64, bias : F64, max : F64 }

	errors_of : List(F64) -> ErrorSummary
	errors_of = |es| { mae: mean_of(List.map(es, |e| e.abs())), bias: mean_of(es), max: List.fold(es, 0.0, |m, e| if (e.abs() > m) e.abs() else m) }

	## the weeks a forecast check reads at each distance ahead
	check_weeks : U64
	check_weeks = 8

	## the days ahead a forecast is checked at
	check_days_out : List(I64)
	check_days_out = [7, 14, 28]

	## The baselines a forecast check reads, oldest first: the last `weeks`
	## Sundays, the last day of a Monday-to-Sunday week, whose day `days_out`
	## ahead falls before `last`, the last recorded day, which may still be
	## under way.
	check_bases : I64, I64, U64 -> List(I64)
	check_bases = |last, days_out, weeks| {
		latest = last - 1 - days_out
		sunday = Dates.week_monday(latest + 1) - 1
		Iter.fold((0.U64..<weeks).iter(), List.with_capacity(weeks), |acc, i| List.append(acc, sunday - 7 * (weeks - 1 - i).to_i64_wrap()))
	}

	## One distance ahead of a forecast check: how many weeks the record
	## could check, whether that is every week the check reads, the errors
	## of fitness, fatigue and form, and the mean error size of the state
	## the baseline day recorded, held unchanged, as the forecast that
	## changes nothing; every error 0.0 when the distance is not known. The
	## sources count the projected days of the weeks it could check by
	## where their loads came from, and the last baseline is the day the
	## newest of those weeks ends, "" for none.
	CheckRow : { days_out : I64, weeks_checked : U64, known : Bool, fitness_mae : F64, fitness_bias : F64, fitness_max : F64, fatigue_mae : F64, fatigue_bias : F64, fatigue_max : F64, form_mae : F64, form_bias : F64, form_max : F64, fitness_unchanged_mae : F64, fatigue_unchanged_mae : F64, form_unchanged_mae : F64, load_sources : Load.Mix, last_base : Str }

	## the check at every distance, and whether it ran: a check whose
	## stored rows could not be read says why in `problem`, "" when it ran
	ForecastCheck : { weeks : U64, ran : Bool, problem : Str, horizons : List(CheckRow) }

	## The forecast check at each of check_days_out over the last
	## check_weeks weeks before `last`, the last recorded day. A distance
	## the record cannot check for every one of those weeks is not known,
	## and states no errors.
	forecast_check : CheckSource, I64 -> ForecastCheck
	forecast_check = |src, last| {
		row = |days_out| {
			got = backtest(src, check_bases(last, days_out, check_weeks), days_out)
			n = List.len(got)
			known : Bool
			known = n == check_weeks
			e = |f| if (known) errors_of(List.map(got, f)) else { mae: 0.0, bias: 0.0, max: 0.0 }
			fit = e(|c| c.forecast.ctl - c.recorded.ctl)
			fat = e(|c| c.forecast.atl - c.recorded.atl)
			frm = e(|c| c.forecast.tsb - c.recorded.tsb)
			still = |f| (e(f)).mae
			{ days_out, weeks_checked: n, known, fitness_mae: fit.mae, fitness_bias: fit.bias, fitness_max: fit.max, fatigue_mae: fat.mae, fatigue_bias: fat.bias, fatigue_max: fat.max, form_mae: frm.mae, form_bias: frm.bias, form_max: frm.max, fitness_unchanged_mae: still(|c| c.start.ctl - c.recorded.ctl), fatigue_unchanged_mae: still(|c| c.start.atl - c.recorded.atl), form_unchanged_mae: still(|c| c.start.tsb - c.recorded.tsb), load_sources: mix_sum(List.map(got, |c| c.sources)), last_base: List.last(got).map_ok(|c| Dates.days_to_date_str(c.base)) ?? "" }
		}
		{ weeks: check_weeks, ran: Bool.True, problem: "", horizons: List.map(check_days_out, row) }
	}

	## a forecast check that could not run, and why
	check_failed : Str -> ForecastCheck
	check_failed = |problem| { weeks: check_weeks, ran: Bool.False, problem, horizons: List.map(check_days_out, |days_out| { days_out, weeks_checked: 0, known: Bool.False, fitness_mae: 0.0, fitness_bias: 0.0, fitness_max: 0.0, fatigue_mae: 0.0, fatigue_bias: 0.0, fatigue_max: 0.0, form_mae: 0.0, form_bias: 0.0, form_max: 0.0, fitness_unchanged_mae: 0.0, fatigue_unchanged_mae: 0.0, form_unchanged_mae: 0.0, load_sources: mix_sum([]), last_base: "" }) }

	## day counts by source, added
	mix_sum : List(Load.Mix) -> Load.Mix
	mix_sum = |ms| List.fold(ms, { target: 0, estimate: 0, habit: 0, rest: 0, none: 0 }, |a, m| { target: a.target + m.target, estimate: a.estimate + m.estimate, habit: a.habit + m.habit, rest: a.rest + m.rest, none: a.none + m.none })

	## the earliest day a forecast check reads history from: the estimate's
	## or the habit's window, whichever is longer, before the oldest
	## baseline it checks
	check_history_from : I64, EstimateSettings -> I64
	check_history_from = |last, set| {
		oldest = List.fold(check_days_out, last, |m, h| List.fold(check_bases(last, h, check_weeks), m, |m2, b| if (b < m2) b else m2))
		oldest - history_days(set) + 1
	}

	## the days of history a fill reads back from its baseline day: the
	## longer of the estimate's and the habit's windows
	history_days : EstimateSettings -> I64
	history_days = |set| if (set.window_days > set.habit_days) set.window_days else set.habit_days

	# one week's planned load per day, Monday first: each priced session adds its
	# load to its own day, and a session dated outside [mon, mon + 6] adds nothing
	week_day_loads : I64, List({ d : I64, load : F64 }) -> List(F64)
	week_day_loads = |mon, priced|
		List.map(
			[0, 1, 2, 3, 4, 5, 6],
			|i| List.fold(priced, 0.0.F64, |acc, p| if (p.d == mon + i) acc + p.load else acc),
		)
}

# ── tests ───────────────────────────────────────────────────────────
# loads land on their own day; two sessions on one day sum; a day outside the
# week adds nothing anywhere
expect {
	mon = Dates.days_from_civil(2026, 7, 27)
	got = Projection.week_day_loads(mon, [{ d: mon, load: 50.0 }, { d: mon + 2, load: 30.0 }, { d: mon + 2, load: 10.0 }, { d: mon + 7, load: 99.0 }, { d: mon - 1, load: 99.0 }])
	List.len(got) == 7
		and (List.get(got, 0).ok_or(-1.0) - 50.0).abs() < 0.001
		and (List.get(got, 2).ok_or(-1.0) - 40.0).abs() < 0.001
		and (List.sum(got) - 90.0).abs() < 0.001
}

# one hour of work AT ftp is 100 by construction, the anchor the TSS scale is built on
expect (Projection.tss_from_target({ reps: 1, dur_s: 3600, watts: 200.0, ftp: 200.0 }) - 100.0).abs() < 0.001
# 3×12min @ 230 against FTP 230: intensity 1.0, 0.6h → 60
expect (Projection.tss_from_target({ reps: 3, dur_s: 720, watts: 230.0, ftp: 230.0 }) - 60.0).abs() < 0.001
# intensity scales QUADRATICALLY: same duration at 110% is 1.21×
expect (Projection.tss_from_target({ reps: 1, dur_s: 3600, watts: 220.0, ftp: 200.0 }) - 121.0).abs() < 0.001
# no FTP = no arithmetic, 0.0 behind the caller's flag — never a guess
expect (Projection.tss_from_target({ reps: 3, dur_s: 720, watts: 230.0, ftp: 0.0 })).abs() < 0.001

# ten empty days IS the closed form: ctl_10 = ctl_0·(1-α)^10 — the same identity the
# e2e pins against sqlite arithmetic, held here against the pure walk
expect {
	r = Projection.project_walk({ ctl: 40.0, atl: 50.0 }, 0, 10, [])
	f = (1.0 - 0.0235283133)
	expected = 40.0 * f * f * f * f * f * f * f * f * f * f
	(r.ctl - expected).abs() < 0.0001
}
# a horizon at or before the baseline states the baseline
expect Projection.project_walk({ ctl: 40.0, atl: 50.0 }, 100, 100, []) == { ctl: 40.0, atl: 50.0, tsb: -10.0 }
# one loaded day moves the walk exactly one load_step from the decayed state
expect {
	r = Projection.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 1, [{ d: 1, tss: 100.0 }])
	s = Fitness.load_step({ ctl_prev: 40.0, atl_prev: 40.0, tss: 100.0 })
	(r.ctl - s.ctl).abs() < 0.0001 and (r.atl - s.atl).abs() < 0.0001
}
# loads OUTSIDE the walk contribute nothing
expect {
	r = Projection.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 5, [{ d: 9, tss: 500.0 }, { d: 0, tss: 500.0 }])
	d = Projection.project_walk({ ctl: 40.0, atl: 40.0 }, 0, 5, [])
	(r.ctl - d.ctl).abs() < 0.0001
}

# the projected series, over a plan dated from a baseline day: a power
# session, a session with no target, a heart-rate band with no zones to
# price it, a session rating and another power session four days later
proj_base : I64
proj_base = (Dates.date_str_to_days("2026-11-25")).ok_or(0)

proj_inputs : Projection.ProjectionInputs
proj_inputs = { ftp: 230.0, zones: NoZones, pace_thresholds: [] }

proj_session : I64, Str -> Projection.PlanSession
proj_session = |k, lit| { date: Dates.days_to_date_str(proj_base + k), d: proj_base + k, target: (Targets.parse_any_target(lit)).ok_or(Targets.no_target), kind: "", detail: "" }

proj_plan : List(Projection.PlanSession)
proj_plan = [proj_session(1, "3x12:00@230W"), proj_session(2, ""), proj_session(3, "1x1:00:00@HR125-147"), proj_session(3, "1x45:00@RPE6"), proj_session(7, "4x8:00@250W")]

proj_close : { ctl : F64, atl : F64, tsb : F64 }, { ctl : F64, atl : F64, tsb : F64 } -> Bool
proj_close = |a, b| (a.ctl - b.ctl).abs() < 0.000001 and (a.atl - b.atl).abs() < 0.000001 and (a.tsb - b.tsb).abs() < 0.000001

# an athlete's history: three endurance sessions at 50, 60 and 70 an hour
# for an hour each, three runs at 80 an hour for half an hour each, and one
# session of a type seen only once
proj_history : List(Projection.HistorySession)
proj_history = [
	{ kind: "endurance", family: "Ride", load: 50.0, moving_s: 3600 },
	{ kind: "Endurance", family: "Ride", load: 70.0, moving_s: 3600 },
	{ kind: "endurance", family: "Ride", load: 60.0, moving_s: 3600 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "", family: "Run", load: 40.0, moving_s: 1800 },
	{ kind: "vo2max", family: "Ride", load: 100.0, moving_s: 3600 },
]

proj_fill : Projection.Fill
proj_fill = FromHistory({ sessions: proj_history, habit: Habit(45.0), average: Median })

proj_day0 : Projection.ProjectedDay
proj_day0 = { date: "", load: -1.0, load_known: Bool.False, load_source: "", ctl: 0.0, atl: 0.0, tsb: 0.0 }

# every day of the series is what the projection to that day returns, the
# state, the load and its source alike, the series runs from the day after
# the baseline to the horizon, and a filled plan agrees with itself the same
# way a plan taken as written does
expect {
	base = { ctl: 42.0, atl: 51.0 }
	agrees = |fill| {
		full = Projection.project_plan(base, proj_base, proj_base + 10, proj_plan, proj_inputs, fill)
		List.len(full.series) == 10
			and List.all(
				full.series,
				|day| {
					d = (Dates.date_str_to_days(day.date)).ok_or(0)
					at = Projection.project_plan(base, proj_base, d, proj_plan, proj_inputs, fill)
					last = (List.last(at.series)) ?? proj_day0
					proj_close({ ctl: day.ctl, atl: day.atl, tsb: day.tsb }, { ctl: at.ctl, atl: at.atl, tsb: at.tsb }) and last.date == day.date and (last.load - day.load).abs() < 0.000001 and last.load_source == day.load_source
				},
			)
			and (List.first(full.series) ?? proj_day0).date == "2026-11-26"
			and (List.last(full.series) ?? proj_day0).date == "2026-12-05"
	}
	agrees(AsWritten) and agrees(proj_fill)
}

# a plan taken as written: a session no target prices adds nothing and is
# flagged, a day it names nothing on is a rest day of that plan, the day
# that holds a priced session rating beside an unpriced heart-rate band
# carries the rating's load under its source with the gap flagged, and
# the coverage counts are the target's own
expect {
	base = { ctl: 42.0, atl: 51.0 }
	p = Projection.project_plan(base, proj_base, proj_base + 8, proj_plan, proj_inputs, AsWritten)
	mixed = (List.get(p.series, 2)) ?? proj_day0
	List.map(p.series, |x| x.load_source) == ["target", "none", "target", "rest", "rest", "rest", "target", "rest"]
		and List.map(p.series, |x| x.load_known) == [Bool.True, Bool.False, Bool.False, Bool.True, Bool.True, Bool.True, Bool.True, Bool.True]
		and (mixed.load - 45.0).abs() < 0.000001
		and ((List.get(p.series, 1)) ?? proj_day0).load.abs() < 0.000001
		and List.map(p.unprojected, |u| u.reason_code) == ["no_target", "no_hr_zones"]
		and p.considered == 5
		and p.projected == 3
		and p.sources == { target: 3, estimate: 0, habit: 0, rest: 4, none: 1 }
}

# the same plan filled from history: the untargeted session is estimated
# from every session (it names no type or sport), the heart-rate band no
# zones price is estimated at its own hour, the day it shares with a
# session rating takes the less certain source and both loads, and the
# unplanned days carry the recent daily mean
expect {
	base = { ctl: 42.0, atl: 51.0 }
	p = Projection.project_plan(base, proj_base, proj_base + 8, proj_plan, proj_inputs, proj_fill)
	loads = List.map(p.series, |x| x.load)
	all_rate = 80.0
	expected = [{ i: 1, l: all_rate }, { i: 2, l: all_rate + 45.0 }, { i: 3, l: 45.0 }, { i: 4, l: 45.0 }, { i: 5, l: 45.0 }, { i: 7, l: 45.0 }]
	at = |i| (List.get(loads, i)) ?? 0.0
	List.map(p.series, |x| x.load_source) == ["target", "estimate", "estimate", "habit", "habit", "habit", "target", "habit"]
		and List.all(List.map(p.series, |x| x.load_known), |k| k)
		and List.all(expected, |e| (at(e.i) - e.l).abs() < 0.000001)
		and at(0) > 0.0 and at(6) > 0.0
		and p.projected == 3
		and List.map(p.unprojected, |u| u.reason_code) == ["no_target", "no_hr_zones"]
		and p.sources == { target: 2, estimate: 2, habit: 4, rest: 0, none: 0 }
}

# the estimate's groups, in order: the planned type (case folded) when it
# holds three sessions, else the first sport a word of the type or detail
# names, else every session; the duration is the session's own when known,
# else the group's median; no group of three is no estimate at all
proj_est : [Estimated(F64), NoHistory], F64 -> Bool
proj_est = |r, v|
	match r {
		Estimated(x) => (x - v).abs() < 0.000001
		NoHistory => Bool.False
	}

proj_no_est : [Estimated(F64), NoHistory] -> Bool
proj_no_est = |r|
	match r {
		Estimated(_) => Bool.False
		NoHistory => Bool.True
	}

expect proj_est(Projection.estimate_load(proj_history, "Endurance", "", 0, Median), 60.0)
expect proj_est(Projection.estimate_load(proj_history, "endurance", "", 5400, Median), 90.0)
expect proj_est(Projection.estimate_load(proj_history, "tempo", "easy run, 30 min", 0, Median), 40.0)
expect proj_est(Projection.estimate_load(proj_history, "tempo", "easy RUN", 3600, Median), 80.0)
expect proj_est(Projection.estimate_load(proj_history, "vo2max", "intervals", 0, Median), 80.0)
expect proj_est(Projection.estimate_load(proj_history, "", "", 0, Median), 80.0)
expect proj_no_est(Projection.estimate_load([], "endurance", "ride", 3600, Median))
expect proj_no_est(Projection.estimate_load(List.take_first(proj_history, 2), "endurance", "ride", 3600, Median))
expect Projection.session_words("Run: easy 40' (Z2)") == ["Run", "easy", "Z"]

# a target's work time: reps times rep time, or for a distance rep the time
# its pace takes over the distance, so an unpriced 4x1km at 4:30/km is
# estimated over its own 1080 s of work, not the group's median session
expect Projection.target_work_s((Targets.parse_any_target("4x1km@4:30/km")).ok_or(Targets.no_target)) == 1080
expect Projection.target_work_s((Targets.parse_any_target("3x12:00@230W")).ok_or(Targets.no_target)) == 2160
expect Projection.target_work_s(Targets.no_target) == 0
expect {
	base = { ctl: 42.0, atl: 51.0 }
	reps = { ..proj_session(1, "4x1km@4:30/km"), kind: "endurance" }
	p = Projection.project_plan(base, proj_base, proj_base + 1, [reps], proj_inputs, proj_fill)
	day = (List.first(p.series)) ?? proj_day0
	day.load_source == "estimate" and (day.load - 60.0 * 1080.0 / 3600.0).abs() < 0.000001
}

# a rest session adds zero whether the plan is filled or not, and a plan
# with no history to fill from adds nothing on the days it would estimate
# or fill, and flags each of them
expect {
	base = { ctl: 42.0, atl: 51.0 }
	rest = { ..proj_session(1, ""), kind: "Rest" }
	easy = { ..proj_session(2, ""), kind: "endurance", detail: "ride" }
	p = Projection.project_plan(base, proj_base, proj_base + 3, [rest, easy], proj_inputs, proj_fill)
	bare = Projection.project_plan(base, proj_base, proj_base + 3, [rest, easy], proj_inputs, FromHistory({ sessions: [], habit: NoHabit, average: Median }))
	List.map(p.series, |x| x.load_source) == ["rest", "estimate", "habit"]
		and List.all(List.map2(List.map(p.series, |x| x.load), [0.0, 60.0, 45.0], |a, b| (a - b).abs() < 0.000001), |ok| ok)
		and List.map(bare.series, |x| x.load_source) == ["rest", "none", "none"]
		and List.map(bare.series, |x| x.load_known) == [Bool.True, Bool.False, Bool.False]
		and proj_close({ ctl: bare.ctl, atl: bare.atl, tsb: bare.tsb }, Projection.project_walk(base, proj_base, proj_base + 3, []))
		and bare.sources == { target: 0, estimate: 0, habit: 0, rest: 1, none: 2 }
}

# an empty plan filled from history holds the recent daily mean every day,
# so fitness closes on it by the step's closed form; taken as written it
# is pure decay; a horizon at or before the baseline has no series and
# states the baseline
expect {
	base = { ctl: 42.0, atl: 51.0 }
	h = Projection.project_plan(base, proj_base, proj_base + 10, [], proj_inputs, proj_fill)
	r = 1.0 - Fitness.ctl_alpha
	r10 = r * r * r * r * r * r * r * r * r * r
	decay = Projection.project_plan(base, proj_base, proj_base + 10, [], proj_inputs, AsWritten)
	past = Projection.project_plan(base, proj_base, proj_base, proj_plan, proj_inputs, proj_fill)
	(h.ctl - (45.0 + (42.0 - 45.0) * r10)).abs() < 0.000001
		and h.sources == { target: 0, estimate: 0, habit: 10, rest: 0, none: 0 }
		and proj_close({ ctl: decay.ctl, atl: decay.atl, tsb: decay.tsb }, Projection.project_walk(base, proj_base, proj_base + 10, []))
		and List.is_empty(past.series)
		and proj_close({ ctl: past.ctl, atl: past.atl, tsb: past.tsb }, { ctl: 42.0, atl: 51.0, tsb: -9.0 })
}

expect {
	d = (Dates.date_str_to_days("2099-01-05")).ok_or(0)
	Projection.parse_plan_literal("2099-01-05=3x12:00@230W") == Ok([{ date: "2099-01-05", days: d, target: Targets.power_target({ reps: 3, dur_s: 720, watts: 230.0 }) }]) and d > 0
}
expect {
	r = Projection.parse_plan_literal("2099-01-05=3x12:00@230W,2099-01-07=4x8:00@250W")
	match r {
		Ok(l) => List.len(l) == 2
		Err(_) => False
	}
}
expect Projection.parse_plan_literal("not-a-date=3x12:00@230W") == Err(PairDate("not-a-date"))
expect Projection.parse_plan_literal("2099-01-05=junk") == Err(PairTarget("junk"))
expect Projection.parse_plan_literal("nodelimiter") == Err(PairDate("nodelimiter"))

# projected load: each kind priced on its own rung, and an unpriceable one names why
expect {
	inp = { ftp: 230.0, zones: Zones({ z1_max: 120.0, z2_max: 145.0, z3_max: 160.0, z4_max: 175.0 }), pace_thresholds: [{ family: "Run", speed: 4.0 }, { family: "Swim", speed: 1.0 }] }
	load_of = |lit, i|
		match Targets.parse_any_target(lit) {
			Ok(t) =>
				match Projection.projected_load(t, i) {
					Load(x) => x
					Unprojected(_) => -1.0
				}
			Err(_) => -2.0
		}
	reason_of = |t, i|
		match Projection.projected_load(t, i) {
			Load(_) => ""
			Unprojected(r) => r
		}
	near = |a, b| (a - b).abs() < 0.001
	tgt = |lit| (Targets.parse_any_target(lit)).ok_or(Targets.no_target)
	near(load_of("3x12:00@230W", inp), 60.0)
		and near(load_of("1x1:00:00@Z2", inp), 55.0)
		# the band's midpoint (136) sits in zone 2 under these bounds; 180 in zone 5
		and near(load_of("1x1:00:00@HR125-147", inp), 55.0)
		and near(load_of("1x30:00@HR170-190", inp), 50.0)
		and near(load_of("1x45:00@RPE6", inp), 45.0)
		# 4:10/km is 4.0 m/s, the run threshold: intensity 1 for an hour
		and near(load_of("1x1:00:00@4:10/km", inp), 100.0)
		# a distance rep's time comes from the target pace: 10 x 100 m at 1.0 m/s is 1000 s
		and near(load_of("10x100m@1:40/100m", inp), 1000.0 / 36.0)
		# swim takes its own exponent: 1:15/100m against 1.0 m/s is intensity 4/3, cubed
		and near(load_of("1x1:00:00@1:15/100m", inp), (4.0.F64 / 3.0).pow(3.0) * 100.0)
		# a /km target reads any family the unit names: a walker's threshold prices it
		and near(load_of("1x1:00:00@10:00/km", { ..inp, pace_thresholds: [{ family: "Walk", speed: 1000.0 / 600.0 }] }), 100.0)
		# a pace too slow to be a run at that threshold falls to walk: a hike pace
		# (12:00/km, 1.39 m/s) is 0.37 of run's 3.8 m/s, so walk (1.45 m/s) prices it
		and near(load_of("1x2:00:00@12:00/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.8 }, { family: "Walk", speed: 1.45 }] }), (1000.0.F64 / 720.0 / 1.45).pow(2.0) * 200.0)
		# and a run pace to run, whichever family is listed first
		and near(load_of("1x1:00:00@4:10/km", { ..inp, pace_thresholds: [{ family: "Walk", speed: 1.45 }, { family: "Run", speed: 4.0 }] }), 100.0)
		# an easy run pace prices against run even when walk's threshold is nearer:
		# 7:00/km is 2.38 m/s, 0.64 of run's 3.70, so about 41 for the hour
		and near(load_of("1x1:00:00@7:00/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.70 }, { family: "Walk", speed: 1.60 }] }), (1000.0.F64 / 420.0 / 3.70).pow(2.0) * 100.0)
		and near(load_of("1x1:00:00@6:30/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 3.70 }, { family: "Walk", speed: 1.60 }] }), (1000.0.F64 / 390.0 / 3.70).pow(2.0) * 100.0)
		# an intensity beyond max_plausible_if is refused, as analyze refuses it: a
		# run pace against a walker's only threshold is not a projection
		and reason_of(tgt("1x1:00:00@4:30/km"), { ..inp, pace_thresholds: [{ family: "Run", speed: 0.0 }, { family: "Walk", speed: 1.52 }] }) == "no_threshold_pace"
		# just inside the bound still prices (4.0 / 2.68 = 1.49); just past it does not
		and near(load_of("1x1:00:00@4:10/km", { ..inp, pace_thresholds: [{ family: "Run", speed: 2.68 }] }), (4.0.F64 / 2.68).pow(2.0) * 100.0)
		and reason_of(tgt("1x1:00:00@4:10/km"), { ..inp, pace_thresholds: [{ family: "Run", speed: 2.66 }] }) == "no_threshold_pace"
		# the zone a target names, not the bounds, sets its rate
		and near(load_of("1x1:00:00@Z4", { ..inp, zones: NoZones }), 80.0)
		and reason_of(tgt("1x1:00:00@1:55/500m"), inp) == "no_threshold_pace"
		and reason_of(tgt("1x1:00:00@HR125-147"), { ..inp, zones: NoZones }) == "no_hr_zones"
		and reason_of(tgt("3x12:00@230W"), { ..inp, ftp: 0.0 }) == "no_ftp"
		and reason_of(Targets.no_target, inp) == "no_target"
}
# every target kind is a hypothetical session, as it is a recorded one
expect {
	r = Projection.parse_plan_literal("2099-01-05=1x1:00:00@HR125-147,2099-01-06=5x4:00@4:10/km,2099-01-07=1x45:00@RPE6")
	match r {
		Ok(l) => List.map(l, |p| p.target.kind) == ["hr", "pace", "rpe"]
		Err(_) => False
	}
}

# ── the forecast check ───────────────────────────────────────────────────
# a record walked by the load step from a steady 60 the day before
# `first`, one recorded day per load
bt_record : I64, List(F64) -> List(Projection.RecordedDay)
bt_record = |first, loads|
	(
		List.fold_with_index(
			loads,
			{ ctl: 60.0, atl: 60.0, out: [] },
			|acc, tss, i| {
				s = Fitness.load_step({ ctl_prev: acc.ctl, atl_prev: acc.atl, tss })
				{ ctl: s.ctl, atl: s.atl, out: List.append(acc.out, { d: first + i.to_i64_wrap(), tss, ctl: s.ctl, atl: s.atl, tsb: s.tsb }) }
			},
		)
	).out

bt_loads : U64, F64 -> List(F64)
bt_loads = |n, x| List.repeat(x, n)

bt_source : List(Projection.RecordedDay), List(Projection.PlanRow) -> Projection.CheckSource
bt_source = |days, plan| { days, hist: [], plan, inp: proj_inputs, settings: Projection.estimate_settings }

bt_row : I64, [On(I64), Unknown], I64, Str, Str -> Projection.PlanRow
bt_row = |id, created, k, kind, lit| { id, created, session: { ..proj_session(k, lit), kind } }

# an athlete who trained at a steady 60 a day and then stopped: at the
# last day of training the forecast holds fitness at the recent mean of
# 60, and the record decays from 60 by the step's closed form, so the
# error 14 days out is 60 less 60 times the decay over those days
expect {
	first = proj_base - 59
	days = bt_record(first, List.concat(bt_loads(60, 60.0), bt_loads(28, 0.0)))
	got = Projection.backtest(bt_source(days, []), [proj_base], 14)
	pow = |r, n| List.fold(List.repeat(r, n), 1.0, |p, x| p * x)
	rc = pow(1.0 - Fitness.ctl_alpha, 14)
	ra = pow(1.0 - Fitness.atl_alpha, 14)
	match got {
		[c] =>
			c.base == proj_base
				and (c.forecast.ctl - 60.0).abs() < 0.000001
				and (c.forecast.atl - 60.0).abs() < 0.000001
				and ((c.forecast.ctl - c.recorded.ctl) - (60.0 - 60.0 * rc)).abs() < 0.000001
				and ((c.forecast.atl - c.recorded.atl) - (60.0 - 60.0 * ra)).abs() < 0.000001
				and ((c.forecast.tsb - c.recorded.tsb) - (60.0 * ra - 60.0 * rc)).abs() < 0.000001
		_ => Bool.False
	}
}

# the plan as it stood: a rest session written before the baseline day
# for the day after it takes that day's load to zero, so with a steady
# record the forecast 7 days out lies below it by 60 times the step's
# weight, decayed over the six days of recent mean that follow; a
# session written after the baseline day changes nothing
expect {
	days = bt_record(proj_base - 59, bt_loads(90, 60.0))
	rest = [bt_row(1, On(proj_base - 3), 1, "rest", "")]
	late = [bt_row(1, On(proj_base + 1), 1, "rest", "")]
	r6 = List.fold(List.repeat(1.0 - Fitness.ctl_alpha, 6), 1.0, |p, x| p * x)
	err = |plan|
		match Projection.backtest(bt_source(days, plan), [proj_base], 7) {
			[c] => c.forecast.ctl - c.recorded.ctl
			_ => 99.0
		}
	(err(rest) - (-60.0 * Fitness.ctl_alpha * r6)).abs() < 0.000001 and err(late).abs() < 0.000001 and err([]).abs() < 0.000001
}

# a baseline or a forecast day the record does not hold is not checked
expect {
	days = bt_record(proj_base - 59, bt_loads(70, 60.0))
	List.map(Projection.backtest(bt_source(days, []), [proj_base - 100, proj_base, proj_base + 5], 7), |c| c.base) == [proj_base]
}

# the plan as it stood at the end of a day: sessions written by then for
# a later day, done or skipped alike, the latest of a day written twice,
# and nothing written after, dated on or before the day, or of no known
# creation day
expect {
	rows = [
		bt_row(1, On(proj_base - 3), 1, "endurance", "3x12:00@230W"),
		bt_row(2, On(proj_base + 1), 2, "endurance", ""),
		bt_row(3, On(proj_base - 10), 3, "tempo", ""),
		bt_row(4, On(proj_base - 1), 3, "threshold", ""),
		bt_row(5, Unknown, 4, "endurance", ""),
		bt_row(6, On(proj_base - 5), 0, "endurance", ""),
		bt_row(7, On(proj_base), 5, "vo2max", ""),
	]
	List.map(Projection.plan_at(rows, proj_base), |s| { d: s.d - proj_base, kind: s.kind }) == [{ d: 1, kind: "endurance" }, { d: 3, kind: "threshold" }, { d: 5, kind: "vo2max" }]
}

# the fill at a baseline day reads the sessions of the estimate's window
# and the mean load of the recorded days in the habit's window, both
# ending on that day
expect {
	s = |load| { kind: "", family: "Ride", load, moving_s: 3600 }
	hist = [{ day: proj_base - 90, session: s(1.0) }, { day: proj_base - 89, session: s(2.0) }, { day: proj_base, session: s(3.0) }, { day: proj_base + 1, session: s(4.0) }]
	days = List.map([{ k: -28, t: 100.0 }, { k: -27, t: 10.0 }, { k: 0, t: 20.0 }, { k: 1, t: 500.0 }], |x| { d: proj_base + x.k, tss: x.t, ctl: 0.0, atl: 0.0, tsb: 0.0 })
	match Projection.fill_at(hist, days, proj_base, { window_days: 90, average: Mean, habit_days: 28 }) {
		FromHistory(f) =>
			List.map(f.sessions, |x| x.load) == [2.0, 3.0]
				and f.average == Mean
				and (
					match f.habit {
						Habit(x) => (x - 15.0).abs() < 0.000001
						NoHabit => Bool.False
					}
				)
		AsWritten => Bool.False
	}
}

# a mean average takes the mean where a median takes the middle value
expect proj_est(Projection.estimate_load(proj_history, "", "", 3600, Mean), (50.0 + 70.0 + 60.0 + 80.0 + 80.0 + 80.0 + 100.0) / 7.0)

expect Projection.errors_of([1.0, -3.0, 2.0]) == { mae: 2.0, bias: 0.0, max: 3.0 } and Projection.errors_of([]) == { mae: 0.0, bias: 0.0, max: 0.0 }

# the baselines are the last Sundays whose day ahead falls before the
# last recorded day, oldest first
expect {
	d = |s| (Dates.date_str_to_days(s)).ok_or(0)
	Projection.check_bases(d("2026-11-26"), 14, 3) == [d("2026-10-25"), d("2026-11-01"), d("2026-11-08")]
		and Projection.check_bases(d("2026-11-23"), 14, 2) == [d("2026-11-01"), d("2026-11-08")]
		and List.all(Projection.check_bases(d("2026-11-26"), 7, 8), |b| Dates.day_of_week(b) == "Sun")
}

# a steady record long enough for every week checks every distance with
# no error; one too short for the farthest distance's weeks states it
# not known, with the weeks it could check and no errors
expect {
	long = bt_record(proj_base - 119, bt_loads(120, 60.0))
	short = bt_record(proj_base - 69, bt_loads(70, 60.0))
	ok = Projection.forecast_check(bt_source(long, []), proj_base)
	part = Projection.forecast_check(bt_source(short, []), proj_base)
	far = List.find_first(part.horizons, |h| h.days_out == 28)
	ok.weeks == 8
		and List.map(ok.horizons, |h| h.days_out) == [7, 14, 28]
		and List.all(ok.horizons, |h| h.known and h.weeks_checked == 8 and h.fitness_max < 0.000001 and h.form_max < 0.000001)
		and (
			match far {
				Ok(h) => !(h.known) and h.weeks_checked > 0 and h.weeks_checked < 8 and h.fitness_mae == 0.0 and h.fitness_max == 0.0
				Err(_) => Bool.False
			}
		)
}

# the history a check reads starts the longer window before its oldest
# baseline
expect {
	last = proj_base
	oldest = List.fold(Projection.check_bases(last, 28, 8), last, |m, b| if (b < m) b else m)
	Projection.check_history_from(last, Projection.estimate_settings) == oldest - 89
}

# against a steady record the forecast that changes nothing has no error,
# while a rest session written early for the day after the newest
# fortnight's baseline pulls the two fortnights that cover it below the
# record; the check counts that rest day once per fortnight that projected
# it and names the newest baseline
expect {
	long = bt_record(proj_base - 119, bt_loads(120, 60.0))
	bases = Projection.check_bases(proj_base, 14, 8)
	newest = (List.last(bases)) ?? 0
	rest = [bt_row(1, On(proj_base - 100), newest + 1 - proj_base, "rest", "")]
	fc = Projection.forecast_check(bt_source(long, rest), proj_base)
	match List.find_first(fc.horizons, |h| h.days_out == 14) {
		Ok(h) =>
			fc.ran
				and h.known
				and h.fitness_unchanged_mae.abs() < 0.000001
				and h.form_unchanged_mae.abs() < 0.000001
				and h.fitness_mae > 0.1
				and h.fitness_bias < 0.0
				and h.load_sources.rest == 2
				and h.load_sources.habit == 8 * 14 - 2
				and h.last_base == Dates.days_to_date_str(newest)
		Err(_) => Bool.False
	}
}

# a check that could not run says why, knows no distance and names no week
expect {
	f = Projection.check_failed("why")
	!(f.ran) and f.problem == "why" and List.all(f.horizons, |h| !(h.known) and h.weeks_checked == 0 and h.last_base == "")
}

# A /500m target prices as Concept2 watts against the rowing threshold: an
# hour at 2:10 against a 2:00 threshold split is (120/130)^6 x 100. A 1:40
# split against it is 1.2 x the threshold speed but 1.73 x its watts, so it
# is refused as analyze refuses it.
expect {
	inp = { ftp: 0.0, zones: NoZones, pace_thresholds: [{ family: "Rowing", speed: 500.0 / 120.0 }] }
	priced = |lit|
		match Targets.parse_any_target(lit) {
			Ok(t) => Projection.projected_load(t, inp)
			Err(_) => Unprojected("unparsed")
		}
	near = |r, x|
		match r {
			Load(l) => (l - x).abs() < 0.01
			Unprojected(_) => Bool.False
		}
	near(priced("1x1:00:00@2:00/500m"), 100.0)
		and near(priced("1x1:00:00@2:10/500m"), (120.0.F64 / 130.0).pow(6.0) * 100.0)
		and priced("1x1:00:00@1:40/500m") == Unprojected("no_threshold_pace")
}
