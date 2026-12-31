import core.Fmt
import core.Load
import Metrics
import Drain
import Render
import RenderSync
import Targets
import Projection

# The human screens of the plan: the target clauses `plan add`, `complete`
# and `rate` print, `plan`'s data-freshness line, `project`, `events` and
# the forecast check. RenderSync is imported for ADR 0012's boundary sweep
# below, which holds sync's notes and the plan's screens to one denylist.

RenderPlan :: [].{

	## the week-add echo's target clause (ADR 0014) — the canonical literal,
	## numbers only. Lives in RenderPlan, not Plan, so the 0012 sweep expect in this
	## file can run over it (Plan.roc is not in the pure-test list).
	target_note : [NoT, T(Targets.Target)] -> Str
	target_note = |pt|
		match pt {
			T(t) => " (target ${Targets.target_literal(t)})"
			NoT => ""
		}

	## complete's target-vs-execution clause — numbers on both sides, no verdict:
	## "did they hit it" is the coach's sentence (ADR 0012, ADR 0014 §4). Each kind
	## states its own signal; an execution with no comparable signal names why.
	target_match_note : { target_kind : Str, target_literal : Str, target_pace_unit : Str, target_rpe : I64, detected_known : Bool, detected_reps : I64, detected_mean_dur_s : I64, detected_mean_watts : F64, exec_known : Bool, exec_reason_code : Str, hr_under_s : I64, hr_in_s : I64, hr_over_s : I64, hr_mean : F64, zone_below_s : I64, zone_in_s : I64, zone_above_s : I64, pace_basis : Str, pace_actual_s : F64, pace_reps : I64, rpe_actual : F64 } -> Str
	target_match_note = |tm| if (tm.target_kind == "") "" else " (target ${tm.target_literal}; ${target_result_text(tm)})"

	## The execution half of that clause alone, "" for a session with no target. It
	## is the text `complete` and `rate` store on the planned session, so the
	## window's plan view states the same result the CLI printed.
	target_result_text : { target_kind : Str, target_literal : Str, target_pace_unit : Str, target_rpe : I64, detected_known : Bool, detected_reps : I64, detected_mean_dur_s : I64, detected_mean_watts : F64, exec_known : Bool, exec_reason_code : Str, hr_under_s : I64, hr_in_s : I64, hr_over_s : I64, hr_mean : F64, zone_below_s : I64, zone_in_s : I64, zone_above_s : I64, pace_basis : Str, pace_actual_s : F64, pace_reps : I64, rpe_actual : F64 } -> Str
	target_result_text = |tm| {
		d = Targets.rep_dur_str
		pace = |s| "${Targets.rep_dur_str(s.round_to_i64_try().ok_or(0))}${tm.target_pace_unit}"
		what =
			if tm.target_kind == "power" {
				if (tm.detected_known) "detected ${(tm.detected_reps).to_str()}×~${Render.mmss(tm.detected_mean_dur_s)} @ ${(tm.detected_mean_watts.to_i64_wrap()).to_str()}W" else "no detected power intervals to compare"
			} else if !(tm.exec_known) {
				reason =
					if (tm.exec_reason_code == "no_hr_stream") "no heart-rate stream"
					else if (tm.exec_reason_code == "no_hr_zones") "no heart-rate zone split"
					else if (tm.exec_reason_code == "pace_unit_mismatch") "this sport is not paced ${tm.target_pace_unit}"
					else if (tm.exec_reason_code == "no_distance") "no distance recorded"
					else if (tm.exec_reason_code == "no_rating") "no rating recorded (stride rate)"
					else tm.exec_reason_code
				"nothing to compare: ${reason}"
			} else if tm.target_kind == "hr" {
				"HR in band ${d(tm.hr_in_s)}, over ${d(tm.hr_over_s)}, under ${d(tm.hr_under_s)}, mean ${(tm.hr_mean.round_to_i64_try().ok_or(0)).to_str()} bpm"
			} else if tm.target_kind == "zone" {
				"in zone ${d(tm.zone_in_s)}, above ${d(tm.zone_above_s)}, below ${d(tm.zone_below_s)}"
			} else if tm.target_kind == "rpe" {
				"rated ${Render.fmt1(tm.rpe_actual)}"
			} else if tm.pace_basis == "detected" {
				"detected ${(tm.pace_reps).to_str()} reps at ${pace(tm.pace_actual_s)}"
			} else {
				"whole session at ${pace(tm.pace_actual_s)}"
			}
		if (tm.target_kind == "") "" else what
	}

	# `plan`'s data-freshness line. "" when there is nothing to say, on the same
	# reasoning as RenderSync.sync_screen's tail: for a human the absence of the line IS the
	# clean signal, and printing two zeros before every planning session trains the eye to
	# skip the row that matters on the day it is not zero.
	#
	# Deliberately NOT triggered by newest_activity lagging as_of. That is true most
	# mornings — the day's ride has not happened yet — so it would fire almost daily and
	# become the noise this guards against. The machine payload carries both dates and a
	# coach can compare them; a human already knows whether they rode today.
	#
	# Each clause names the command that clears it. A count with no next action is the
	# thing the reader has to go look up, which is where a freshness signal stops being
	# used at all.
	freshness_note : { activities_awaiting_metrics : U64, activities_awaiting_metrics_known : Bool, activities_awaiting_streams : I64 } -> Str
	freshness_note = |f| {
		# An unknowable count is NOT silence: the count is 0 in that case, and staying
		# quiet renders as "nothing to do" — the ambiguous zero `*_known` exists to avoid.
		# `analyze` is named because it is the command that fails with the underlying
		# reason. "count", not "queue": what could not be read is the zone config, and
		# "metrics queue unreadable" sends a reader hunting for database damage.
		metrics_note =
			if !(f.activities_awaiting_metrics_known) {
				["awaiting-metrics count unreadable (stride analyze says why)"]
			} else if f.activities_awaiting_metrics > 0 {
				["${U64.to_str(f.activities_awaiting_metrics)} awaiting metrics (stride analyze)"]
			} else {
				[]
			}
		streams_note =
			if f.activities_awaiting_streams > 0 {
				["${I64.to_str(f.activities_awaiting_streams)} awaiting streams (stride sync)"]
			} else {
				[]
			}
		parts = List.concat(metrics_note, streams_note)
		if (List.is_empty(parts)) "" else "DATA: ${Str.join_with(parts, " · ")}"
	}

	## taper projection: one horizon, its numbers, which plan produced them
	## and where each projected day's load came from — no verdict, same rule
	## as events_screen (ADR 0010/0012/0022)
	project_screen : { target_date : Str, days_away : I64, projected_from : Str, baseline_known : Bool, ftp_known : Bool, plan_source : Str, ctl : F64, atl : F64, tsb : F64, sessions_considered : U64, sessions_projected : U64, unprojected : List({ date : Str, target_literal : Str, reason_code : Str }), hypothetical : List({ date : Str, target_kind : Str, target_literal : Str, reps : I64, dur_s : I64, watts : F64 }), load_sources : Load.Mix, forecast_check : Projection.ForecastCheck } -> Str
	project_screen = |p| {
		# a PAST horizon states the current baseline, not a projection — same arm
		# events_screen carries, same wording convention
		head =
			if (p.days_away < 0)
				"${p.target_date} was ${I64.to_str(-p.days_away)}d ago — baseline shown, `stride load` holds the day's reading"
			else
				"projected to ${p.target_date} (in ${I64.to_str(p.days_away)}d) from ${p.projected_from}, over the ${p.plan_source} plan"
		# the projected state in the text `stride events` and the window's event
		# card print for the same date (core Load.projected_on); a past horizon
		# shows the baseline, so it names the baseline's own day
		nums = "  ${Load.projected_on(if (p.days_away < 0) p.projected_from else p.target_date, p.ctl, p.tsb)} (fatigue ${Render.fmt1(p.atl)}), ${Load.after_that_day}"
		hyp =
			if (List.is_empty(p.hypothetical)) ""
			else Str.join_with(List.map(p.hypothetical, |h| "\n  hypothetical: ${h.date} ${h.target_literal}"), "")
		unpriced =
			Str.join_with(List.map(List.keep_if(p.unprojected, |u| u.reason_code != "no_target"), |u| "\n  not from its target: ${u.date} ${unprojected_reason(u.target_literal, u.reason_code)}"), "")
		note =
			if (!(p.baseline_known)) "\nno computed history to project from — the numbers are decay over zero; with activities on record `stride analyze` builds it, and with none `stride setup` syncs your history"
			else ""
		"${head}\n${nums}${mix_line("\n  ", p.load_sources)}${hyp}${unpriced}${check_lines("\n  ", p.forecast_check)}${note}"
	}

	## the forecast check in the one line every surface prints (core
	## Load.check_text), for Load.check_line_days ahead, or why it could
	## not run
	check_line : Projection.ForecastCheck -> Str
	check_line = |fc|
		if !(fc.ran) {
			"the forecast could not be checked: ${fc.problem}"
		} else {
			match List.find_first(fc.horizons, |h| h.days_out == Load.check_line_days) {
				Ok(h) => Load.check_text({ known: h.known, weeks: fc.weeks, through: h.last_base, days_out: h.days_out, mae: h.fitness_mae, unchanged: h.fitness_unchanged_mae })
				Err(_) => Load.check_text({ known: Bool.False, weeks: fc.weeks, through: "", days_out: Load.check_line_days, mae: 0.0, unchanged: 0.0 })
			}
		}

	## the forecast check after `lead`: the shared line, then, when any
	## distance could be checked, one row per distance with the fitness and
	## form errors, each a forecast minus what was recorded, beside the
	## error of no change, and the sources of the days the line's distance
	## checked (ADR 0022)
	check_lines : Str, Projection.ForecastCheck -> Str
	check_lines = |lead, fc| {
		signed1 = |x| Fmt.tenths_signed((x * 10.0).round_to_i64_try().ok_or(0))
		errs = |what, mae, still, max, bias| "${what} off by ${Render.fmt1(mae)} on average (${Render.fmt1(still)} if it stayed put), ${Render.fmt1(max)} at most, mean ${signed1(bias)}"
		rows =
			if List.any(fc.horizons, |h| h.known) {
				Str.join_with(
					List.map(
						fc.horizons,
						|h|
							if (h.known) "${lead}  ${Load.ahead_text(h.days_out)}, forecast minus recorded: ${errs("fitness", h.fitness_mae, h.fitness_unchanged_mae, h.fitness_max, h.fitness_bias)}; ${errs("form", h.form_mae, h.form_unchanged_mae, h.form_max, h.form_bias)}"
							else "${lead}  ${Load.ahead_text(h.days_out)}: too little history yet",
					),
					"",
				)
			} else {
				""
			}
		mix =
			match List.find_first(fc.horizons, |h| h.days_out == Load.check_line_days and h.known) {
				Ok(h) => "${lead}  days checked ${Load.ahead_text(h.days_out)}: ${Load.mix_text(h.load_sources)}"
				Err(_) => ""
			}
		"${lead}${check_line(fc)}${rows}${mix}"
	}

	# the projected days counted by where their load came from, on a line of
	# its own after `lead`; nothing when no day was projected
	mix_line : Str, Load.Mix -> Str
	mix_line = |lead, m| {
		total = m.target + m.estimate + m.habit + m.rest + m.none
		if (total == 0) "" else "${lead}${if (total == 1) "1 projected day" else "${total.to_str()} projected days"}: ${Load.mix_text(m)}"
	}

	# why a planned session's target adds no load of its own
	unprojected_reason : Str, Str -> Str
	unprojected_reason = |lit, reason| {
		why =
			if (reason == "no_target") "no target"
			else if (reason == "no_ftp") "no FTP from the last 60 days"
			else if (reason == "no_hr_zones") "no heart-rate zones set"
			else if (reason == "no_threshold_pace") "no threshold pace for its sport from the last 60 days"
			else reason
		if (lit == "") why else "${lit}: ${why}"
	}

	# the targets in an event's window that could not price their session,
	# counted per reason in a fixed order: an event window can span months,
	# so a count reads where a list of every session would not. A session
	# with no target is counted in the mix line instead.
	unprojected_tally : List({ date : Str, target_literal : Str, reason_code : Str }) -> Str
	unprojected_tally = |ups| {
		parts = List.keep_oks(
			["no_ftp", "no_hr_zones", "no_threshold_pace"],
			|r| {
				n = List.count_if(ups, |u| u.reason_code == r)
				if (n == 0) Err(None) else Ok("${n.to_str()} with ${unprojected_reason("", r)}")
			},
		)
		if (List.is_empty(parts)) "" else "\n      not from their targets: ${Str.join_with(parts, ", ")}"
	}

	## event targets: the projection as numbers in plain indented rows, its inputs
	## in the lead line and the degraded-baseline note, and NO verdict line — "are you on
	## track" is the coach's sentence, and ADR 0010 notes the denylist would not even
	## catch it, so nothing here says it. Each projected state names the date it is
	## for (core Load.projected_on, the text the window's event card reads): the event
	## day, and the plan's last day when the written plan stops short of the event.
	## The mix line says where the projected days' loads came from (ADR 0022).
	events_screen : { projected_from : Str, baseline_known : Bool, ftp_known : Bool, events : List({ id : I64, event_date : Str, name : Str, days_away : I64, ctl : F64, atl : F64, tsb : F64, planned_in_window : U64, sessions_projected : U64, unprojected : List({ date : Str, target_literal : Str, reason_code : Str }), plan_end : { known : Bool, date : Str, ctl : F64, atl : F64, tsb : F64 }, load_sources : Load.Mix }) } -> Str
	events_screen = |p|
		if List.is_empty(p.events) {
			"no event targets on file — `stride event add <YYYY-MM-DD> \"<name>\"` records one"
		} else {
			rows = List.map(
				p.events,
				|e|
					# a PAST event's row states the current baseline, not the event-day
					# reading (daily_load holds that) — say so instead of printing "in -3d"
					if (e.days_away < 0)
						"  #${I64.to_str(e.id)}  ${e.event_date}  ${I64.to_str(-e.days_away)}d ago — baseline shown, `stride load` holds the event-day reading  ${e.name}"
					else {
						plan_end = if (e.plan_end.known) "\n      plan's last day ${Load.projected_on(e.plan_end.date, e.plan_end.ctl, e.plan_end.tsb)} (fatigue ${Render.fmt1(e.plan_end.atl)})" else ""
						"  #${I64.to_str(e.id)}  ${e.event_date}  in ${I64.to_str(e.days_away)}d  ${e.name}\n      event day ${Load.projected_on(e.event_date, e.ctl, e.tsb)} (fatigue ${Render.fmt1(e.atl)})${plan_end}${mix_line("\n      ", e.load_sources)}${unprojected_tally(e.unprojected)}"
					},
			)
			base_note =
				if (!(p.baseline_known)) "\nno computed history to project from — every number above is decay over zero; with activities on record `stride analyze` builds it, and with none `stride setup` syncs your history"
				else ""
			body = Str.join_with(
				List.concat(["projected fitness, fatigue and form from ${p.projected_from} over the open plan, each ${Load.after_that_day}"], rows),
				"\n",
			)
			"${body}${base_note}"
		}
}

# ADR 0012's boundary rule: a new prose surface joins the denylist sweep. These are
# tool instructions (when the next read window opens), not training advice, but
# the rule is about surfaces rather than intent — and a sweep that skips a surface
# because someone judged it exempt is how the gap recurs.
expect {
	no_end = { known: Bool.False, date: "", ctl: 0.0, atl: 0.0, tsb: 0.0 }
	mix = { target: 2, estimate: 20, habit: 4, rest: 1, none: 1 }
	no_mix = { target: 0, estimate: 0, habit: 0, rest: 0, none: 0 }
	# the complete clause's input with nothing known: each target row below overrides
	# only what its kind carries
	tm_base = { target_kind: "", target_literal: "", target_pace_unit: "", target_rpe: 0, detected_known: Bool.False, detected_reps: 0, detected_mean_dur_s: 0, detected_mean_watts: 0.0, exec_known: Bool.False, exec_reason_code: "", hr_under_s: 0, hr_in_s: 0, hr_over_s: 0, hr_mean: 0.0, zone_below_s: 0, zone_in_s: 0, zone_above_s: 0, pace_basis: "", pace_actual_s: 0.0, pace_reps: 0, rpe_actual: 0.0 }
	notes = [
		RenderSync.drain_note(Complete, { streams: 0, owed: 0, resume: "", again: False }),
		RenderSync.drain_note(Complete, { streams: 5, owed: 5, resume: "", again: False }),
		RenderSync.drain_note(BudgetReached, { streams: 40, owed: 40, resume: "10:45", again: False }),
		RenderSync.drain_note(RateLimited, { streams: 40, owed: 40, resume: "10:45", again: True }),
		# the daily cap, BOTH pending shapes. Its empty-queue arm is the one that says
		# something where the other three say nothing, so it is prose the others are not.
		RenderSync.drain_note(DailyCapReached, { streams: 0, owed: 0, resume: "18:00", again: False }),
		RenderSync.drain_note(DailyCapReached, { streams: 40, owed: 40, resume: "18:00", again: False }),
		# the list-refusal sentences and the analysis clauses are prose surfaces of
		# their own — they do not come through drain_note
		RenderSync.sync_screen({ ..RenderSync.sync_fixture, stopped: Drain.sync_stopped_label(ListRateLimited), resumable: True }, ListRateLimited, RenderSync.sync_note_fixture),
		RenderSync.sync_screen({ ..RenderSync.sync_fixture, new_activities: 100, pending_streams: 100, stopped: Drain.sync_stopped_label(ListRateLimited), resumable: True }, ListRateLimited, RenderSync.sync_note_fixture),
		RenderSync.sync_screen({ ..RenderSync.sync_fixture, stopped: Drain.sync_stopped_label(ListDailyCapReached), resumable: True }, ListDailyCapReached, RenderSync.sync_note_fixture),
		RenderSync.sync_screen(RenderSync.sync_fixture, FromDrain(Complete), { ..RenderSync.sync_note_fixture, analysis: NoZones }),
		RenderSync.sync_screen(RenderSync.sync_fixture, FromDrain(Complete), { ..RenderSync.sync_note_fixture, analysis: Unsettled }),
		RenderSync.wait_frame({ daily: False, tick: 0, at: "10:45", left: 252 }),
		# freshness_note is a prose surface too, and ADR 0012's own consequences say the
		# sweep is where a new one joins. Every arm, including the empty one: an arm that
		# is only exercised on a broken config is exactly the one nobody would think to
		# add later.
		RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: True, activities_awaiting_streams: 0 }),
		RenderPlan.freshness_note({ activities_awaiting_metrics: 12, activities_awaiting_metrics_known: True, activities_awaiting_streams: 0 }),
		RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: True, activities_awaiting_streams: 40 }),
		RenderPlan.freshness_note({ activities_awaiting_metrics: 12, activities_awaiting_metrics_known: True, activities_awaiting_streams: 40 }),
		RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: False, activities_awaiting_streams: 4 }),
		# the target clauses join on arrival — targeted/untargeted on the echo,
		# and all three match arms: both known, target-only, and the silent untargeted
		RenderPlan.target_note(T(Targets.power_target({ reps: 3, dur_s: 720, watts: 230.0 }))),
		RenderPlan.target_note(T({ ..Targets.no_target, kind: "hr", reps: 1, dur_s: 3600, hr_lo: 125, hr_hi: 147 })),
		RenderPlan.target_note(NoT),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "power", target_literal: "3x12:00@230W", detected_known: True, detected_reps: 3, detected_mean_dur_s: 720, detected_mean_watts: 233.0, exec_known: True }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "power", target_literal: "3x12:00@230W", exec_reason_code: "no_power_intervals" }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "hr", target_literal: "1x1:00:00@HR125-147", exec_known: True, hr_in_s: 3130, hr_over_s: 185, hr_under_s: 285, hr_mean: 138.2 }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "hr", target_literal: "1x1:00:00@HR125-147", exec_reason_code: "no_hr_stream" }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "zone", target_literal: "1x1:30:00@Z2", exec_known: True, zone_in_s: 4200, zone_above_s: 300, zone_below_s: 900 }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "zone", target_literal: "1x1:30:00@Z2", exec_reason_code: "no_hr_zones" }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "pace", target_literal: "5x4:00@4:10/km", target_pace_unit: "/km", exec_known: True, pace_basis: "detected", pace_actual_s: 245.0, pace_reps: 5 }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "pace", target_literal: "10x100m@1:40/100m", target_pace_unit: "/100m", exec_known: True, pace_basis: "whole", pace_actual_s: 104.0 }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "pace", target_literal: "6x500m@1:55/500m", target_pace_unit: "/500m", exec_reason_code: "pace_unit_mismatch" }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "pace", target_literal: "5x4:00@4:10/km", target_pace_unit: "/km", exec_reason_code: "no_distance" }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "rpe", target_literal: "1x45:00@RPE6", target_rpe: 6, exec_known: True, rpe_actual: 7.0 }),
		RenderPlan.target_match_note({ ..tm_base, target_kind: "rpe", target_literal: "1x45:00@RPE6", target_rpe: 6, exec_reason_code: "no_rating" }),
		RenderPlan.target_match_note(tm_base),
		# events_screen joins on arrival: the empty state, a populated row, and
		# both degraded-baseline notes — ADR 0010 warns "you are on track" would slip
		# the denylist, which is why the screen carries no verdict line AT ALL, and the
		# sweep is backstop rather than proof
		RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: True, ftp_known: True, events: [] }),
		RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: True, ftp_known: True, events: [{ id: 1, event_date: "2026-10-15", name: "Fall Century", days_away: 46, ctl: 38.2, atl: 22.1, tsb: 16.1, planned_in_window: 4, sessions_projected: 2, unprojected: [{ date: "2026-09-02", target_literal: "", reason_code: "no_target" }, { date: "2026-09-03", target_literal: "1x1:00:00@4:10/km", reason_code: "no_threshold_pace" }], plan_end: no_end, load_sources: mix }] }),
		RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: False, ftp_known: False, events: [{ id: 1, event_date: "2026-10-15", name: "Fall Century", days_away: 46, ctl: 0.0, atl: 0.0, tsb: 0.0, planned_in_window: 0, sessions_projected: 0, unprojected: [], plan_end: no_end, load_sources: mix }] }),
		RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: True, ftp_known: False, events: [{ id: 1, event_date: "2026-10-15", name: "Fall Century", days_away: 46, ctl: 12.0, atl: 3.0, tsb: 9.0, planned_in_window: 2, sessions_projected: 0, unprojected: [{ date: "2026-09-02", target_literal: "3x12:00@230W", reason_code: "no_ftp" }, { date: "2026-09-04", target_literal: "3x12:00@230W", reason_code: "no_ftp" }], plan_end: no_end, load_sources: mix }] }),
		RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: True, ftp_known: True, events: [{ id: 2, event_date: "2026-08-01", name: "Past Race", days_away: -29, ctl: 40.0, atl: 50.0, tsb: -10.0, planned_in_window: 0, sessions_projected: 0, unprojected: [], plan_end: no_end, load_sources: mix }] }),
		# project_screen joins on arrival: recorded, hypothetical, and both notes
		RenderPlan.project_screen({ target_date: "2026-10-15", days_away: 46, projected_from: "2026-08-30", baseline_known: True, ftp_known: True, plan_source: "recorded", ctl: 30.0, atl: 20.0, tsb: 10.0, sessions_considered: 3, sessions_projected: 2, unprojected: [], hypothetical: [], load_sources: no_mix, forecast_check: check_some }),
		RenderPlan.project_screen({ target_date: "2026-10-15", days_away: 46, projected_from: "2026-08-30", baseline_known: True, ftp_known: True, plan_source: "hypothetical", ctl: 30.0, atl: 20.0, tsb: 10.0, sessions_considered: 1, sessions_projected: 1, unprojected: [{ date: "2026-09-20", target_literal: "1x1:00:00@HR125-147", reason_code: "no_hr_zones" }, { date: "2026-09-21", target_literal: "", reason_code: "no_target" }], hypothetical: [{ date: "2026-09-15", target_kind: "power", target_literal: "3x12:00@230W", reps: 3, dur_s: 720, watts: 230.0 }], load_sources: mix, forecast_check: check_broken }),
		RenderPlan.project_screen({ target_date: "2026-10-15", days_away: 46, projected_from: "2026-08-30", baseline_known: False, ftp_known: False, plan_source: "recorded", ctl: 0.0, atl: 0.0, tsb: 0.0, sessions_considered: 0, sessions_projected: 0, unprojected: [], hypothetical: [], load_sources: no_mix, forecast_check: check_none }),
		RenderPlan.project_screen({ target_date: "2026-10-15", days_away: 46, projected_from: "2026-08-30", baseline_known: True, ftp_known: False, plan_source: "recorded", ctl: 12.0, atl: 3.0, tsb: 9.0, sessions_considered: 2, sessions_projected: 0, unprojected: [], hypothetical: [], load_sources: no_mix, forecast_check: check_none }),
		RenderPlan.project_screen({ target_date: "2020-01-01", days_away: -2433, projected_from: "2026-08-30", baseline_known: True, ftp_known: True, plan_source: "recorded", ctl: 40.9, atl: 50.0, tsb: -9.1, sessions_considered: 0, sessions_projected: 0, unprojected: [], hypothetical: [], load_sources: no_mix, forecast_check: check_none }),
	]
	List.all(notes, |p| !(Metrics.has_coaching_language(p)))
}

# ── plan's data-freshness line ────────────────────────────────
# Full-string equality throughout, for the reason the sync_screen expects in
# RenderSync.roc record: an expect that only asserts a substring, or only asserts the
# "" case, passes with every number deleted from the format string.
#
# Silence when there is nothing to report. Asserted FIRST and separately from the rest,
# because this is the arm that runs on almost every real invocation — if it were the only
# case covered, the whole line could be dead and the suite would still be green.
expect RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: True, activities_awaiting_streams: 0 }) == ""

expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 12, activities_awaiting_metrics_known: True, activities_awaiting_streams: 0 })
		== "DATA: 12 awaiting metrics (stride analyze)"

expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: True, activities_awaiting_streams: 40 })
		== "DATA: 40 awaiting streams (stride sync)"

# Both arms at once: pins the separator AND the order, neither of which any single-arm
# case above can see.
expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 12, activities_awaiting_metrics_known: True, activities_awaiting_streams: 40 })
		== "DATA: 12 awaiting metrics (stride analyze) · 40 awaiting streams (stride sync)"

# The counts are forwarded, not hardcoded — distinct values, distinct from the case above.
expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 1, activities_awaiting_metrics_known: True, activities_awaiting_streams: 7 })
		== "DATA: 1 awaiting metrics (stride analyze) · 7 awaiting streams (stride sync)"

# An unknowable count SPEAKS, where a zero stays silent. The count is 0 in both, so this is
# the pair that proves the line keys on `known` and not on the number beside it.
expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: False, activities_awaiting_streams: 0 })
		== "DATA: awaiting-metrics count unreadable (stride analyze says why)"

# ...and it still composes with the streams arm rather than replacing the whole line.
expect
	RenderPlan.freshness_note({ activities_awaiting_metrics: 0, activities_awaiting_metrics_known: False, activities_awaiting_streams: 4 })
		== "DATA: awaiting-metrics count unreadable (stride analyze says why) · 4 awaiting streams (stride sync)"

# the events empty state is a CLOSED output — full-string equality per ADR 0012's hard
# guard, so no verdict can ever ride into it unpinned
expect RenderPlan.events_screen({ projected_from: "2026-08-30", baseline_known: True, ftp_known: True, events: [] }) == "no event targets on file — `stride event add <YYYY-MM-DD> \"<name>\"` records one"
# an event whose window holds unpriced sessions names why, counted per reason in a
# fixed order; a window with none adds no line
expect RenderPlan.unprojected_tally([{ date: "2026-09-04", target_literal: "3x12:00@230W", reason_code: "no_ftp" }, { date: "2026-09-02", target_literal: "", reason_code: "no_target" }, { date: "2026-09-05", target_literal: "3x12:00@230W", reason_code: "no_ftp" }]) == "\n      not from their targets: 2 with no FTP from the last 60 days"
expect RenderPlan.unprojected_tally([]) == ""
expect RenderPlan.unprojected_tally([{ date: "2026-09-02", target_literal: "", reason_code: "no_target" }]) == ""

# an event the written plan stops short of names both dates its numbers are
# for, each through Load.projected_on, the text the window's event card reads
# for the same date and numbers (Board.proj_lines, in the window's expects),
# then where the projected days' loads came from
expect {
	s = RenderPlan.events_screen({ projected_from: "2026-11-25", baseline_known: True, ftp_known: True, events: [{ id: 2, event_date: "2027-06-26", name: "Tour de Chi", days_away: 212, ctl: 0.6, atl: 0.0, tsb: 0.6, planned_in_window: 20, sessions_projected: 16, unprojected: [], plan_end: { known: Bool.True, date: "2026-12-15", ctl: 54.94, atl: 53.6, tsb: 1.26 }, load_sources: { target: 16, estimate: 4, habit: 192, rest: 0, none: 0 } }] })
	Str.contains(s, "event day 2027-06-26: fitness 0.6, form 0.6 (fatigue 0.0)\n      plan's last day 2026-12-15: fitness 54.9, form 1.3 (fatigue 53.6)\n      212 projected days: 16 from targets, 4 estimated from your history, 192 from your recent training")
		and !(Str.contains(s, "ctl 0.6"))
}

# forecast checks for the screens: one with nothing checked, one whose two
# nearer distances are checked and whose farthest is not, and one that
# could not run
check_row : I64, Bool, F64 -> Projection.CheckRow
check_row = |days_out, known, x| { days_out, weeks_checked: if (known) 8 else 3, known, fitness_mae: x, fitness_bias: x - 1.0, fitness_max: 2.0 * x, fatigue_mae: x, fatigue_bias: 0.0, fatigue_max: x, form_mae: x + 0.5, form_bias: -0.4, form_max: 3.0 * x, fitness_unchanged_mae: x + 0.3, fatigue_unchanged_mae: x, form_unchanged_mae: x + 1.0, load_sources: { target: 1, estimate: 2, habit: 109, rest: 0, none: 0 }, last_base: if (known) "2026-11-08" else "" }

check_none : Projection.ForecastCheck
check_none = { weeks: 8, ran: Bool.True, problem: "", horizons: [check_row(7, Bool.False, 0.0), check_row(14, Bool.False, 0.0), check_row(28, Bool.False, 0.0)] }

check_some : Projection.ForecastCheck
check_some = { weeks: 8, ran: Bool.True, problem: "", horizons: [check_row(7, Bool.True, 0.6), check_row(14, Bool.True, 0.71), check_row(28, Bool.False, 0.0)] }

check_broken : Projection.ForecastCheck
check_broken = Projection.check_failed("a stored planned session or recorded day could not be read (UnexpectedType(String))")

# the forecast check reads as its shared line, one row per distance with
# the error of no change beside each, and the sources of the days the
# line's distance checked; with nothing checked it is the one line saying
# so, and a check that could not run says why and nothing more
expect RenderPlan.check_lines("\n  ", check_none) == "\n  too little history yet to check forecasts 2 weeks ahead"
expect
	RenderPlan.check_lines("\n  ", check_some)
		== "\n  past forecasts 2 weeks ahead were off by 0.7 fitness on average over the 8 weeks to 11-08; guessing no change was off by 1.0\n    1 week ahead, forecast minus recorded: fitness off by 0.6 on average (0.9 if it stayed put), 1.2 at most, mean -0.4; form off by 1.1 on average (1.6 if it stayed put), 1.8 at most, mean -0.4\n    2 weeks ahead, forecast minus recorded: fitness off by 0.7 on average (1.0 if it stayed put), 1.4 at most, mean -0.3; form off by 1.2 on average (1.7 if it stayed put), 2.1 at most, mean -0.4\n    4 weeks ahead: too little history yet\n    days checked 2 weeks ahead: 1 from a target, 2 estimated from your history, 109 from your recent training"
expect RenderPlan.check_lines("\n  ", check_broken) == "\n  the forecast could not be checked: a stored planned session or recorded day could not be read (UnexpectedType(String))"
expect RenderPlan.check_line(check_some) == "past forecasts 2 weeks ahead were off by 0.7 fitness on average over the 8 weeks to 11-08; guessing no change was off by 1.0" and RenderPlan.check_line({ ..check_none, horizons: [] }) == "too little history yet to check forecasts 2 weeks ahead"

# a plan written without targets: the projection's days say they were
# estimated from the athlete's history, and the untargeted sessions are not
# listed one by one; a target its inputs cannot price is named with why
expect
	RenderPlan.project_screen({ target_date: "2026-12-27", days_away: 31, projected_from: "2026-11-26", baseline_known: True, ftp_known: True, plan_source: "recorded", ctl: 37.1, atl: 39.0, tsb: -1.9, sessions_considered: 32, sessions_projected: 0, unprojected: [{ date: "2026-11-27", target_literal: "", reason_code: "no_target" }, { date: "2026-11-28", target_literal: "1x1:00:00@HR125-147", reason_code: "no_hr_zones" }], hypothetical: [], load_sources: { target: 0, estimate: 30, habit: 0, rest: 1, none: 0 }, forecast_check: check_none })
		== "projected to 2026-12-27 (in 31d) from 2026-11-26, over the recorded plan\n  2026-12-27: fitness 37.1, form -1.9 (fatigue 39.0), after that day's training\n  31 projected days: 30 estimated from your history, 1 rest\n  not from its target: 2026-11-28 1x1:00:00@HR125-147: no heart-rate zones set\n  too little history yet to check forecasts 2 weeks ahead"
