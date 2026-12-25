import Db
import Report
import core.RepMax
import core.StrengthTrend
import Output
import Render
import core.Units
import Sql
import pf.Path

ReportStrength :: [].{
	# ── the strength report: per-exercise progression + tonnage with its
	# coverage ───────────────────────────────────────────────────────────
	#
	# Tonnage is volume, not strength: a month's total falls when pull work
	# gives way to isolation whatever happened to the athlete's capacity, so
	# the figure that answers "am I getting stronger" is each repeated
	# exercise's working weight over time. This command publishes both, and
	# never a verdict — whether a trend is good is the coach's sentence to
	# write (ADR 0012).
	#
	# The heaviest weight one rep moved stays flat while an athlete adds reps
	# at that weight, so each day of a rep exercise also carries an estimated
	# one-rep max (core.RepMax, Epley) from its best set, read on one side's
	# reps for a per-side set, with a known flag for the days no set can give
	# one and an approx flag for an estimate from more reps than the accuracy
	# studies advise. Each exercise's progress is the slope of those daily
	# estimates over its last twelve weeks (core.StrengthTrend, the rule the
	# window's lifts view reads too), with its 95% range and the days it
	# stands on, or why it has none.
	#
	# Every figure rides with the fact that qualifies it. Monthly tonnage
	# carries covered/total (strength_coverage — tracked sessions carry a
	# pasted breakdown, instructor-led classes never can, so a bare total
	# reads a coverage shift as a training trend) and the tonnage per
	# session with sets, which a coverage shift leaves alone, and a month
	# the spine view refuses still appears here with tonnage_known false:
	# the report lists what the chart withholds, because a table can qualify
	# a number where a curve cannot. The session counts make the gaps
	# themselves visible: a pasted session that parsed to nothing is a
	# different fact from a session never pasted, and both are different
	# from covered.
	Point : { date : Str, top_kg : F64, kg_reps : F64, top_reps : I64, top_per_side : Bool, total_reps : I64, top_hold_s : I64, total_hold_s : I64, e1rm_kg : F64, e1rm_reps : I64, e1rm_known : Bool, e1rm_approx : Bool }

	# an exercise's e1RM trend as the payload carries it: `known` false with
	# the reason as a code, and every number 0 and every day "" behind it,
	# except `days` and `span_days`, which say what there is when the days
	# are too few or too close together
	TrendOut : { known : Bool, absent_reason_code : Str, direction : Str, kg_per_week : F64, lo_kg_per_week : F64, hi_kg_per_week : F64, days : I64, approx_days : I64, from : Str, to : Str, span_days : I64 }

	Exercise : { exercise : Str, measure : Str, points : List(Point), trend : TrendOut }

	Month : { month : Str, tonnage_kg : F64, tonnage_known : Bool, tonnage_per_session_kg : F64, covered : I64, total : I64 }

	Payload : { exercises : List(Exercise), monthly : List(Month), sessions : { total : I64, with_sets : I64, pasted_unparsed : I64 } }

	# the trend of an exercise's points: the days that give an estimate, read
	# by core.StrengthTrend
	trend_of : List(Point) -> StrengthTrend.Trend
	trend_of = |points| StrengthTrend.trend(List.keep_oks(points, |p| if (p.e1rm_known) Ok({ day: p.date, kg: p.e1rm_kg, approx: p.e1rm_approx }) else Err(NoEstimate)))

	trend_out : StrengthTrend.Trend -> TrendOut
	trend_out = |t| {
		absent = |code, days, span| { known: Bool.False, absent_reason_code: code, direction: "", kg_per_week: 0.0, lo_kg_per_week: 0.0, hi_kg_per_week: 0.0, days, approx_days: 0, from: "", to: "", span_days: span }
		match t {
			Fit(s) => { known: Bool.True, absent_reason_code: "", direction: StrengthTrend.direction_code(s.direction), kg_per_week: s.kg_per_week, lo_kg_per_week: s.lo_kg_per_week, hi_kg_per_week: s.hi_kg_per_week, days: U64.to_i64_wrap(s.days), approx_days: U64.to_i64_wrap(s.approx_days), from: s.from, to: s.to, span_days: s.span_days }
			NoEstimate => absent("no_estimate", 0, 0)
			TooFewDays(x) => absent("too_few_days", U64.to_i64_wrap(x.days), x.span_days)
			TooShort(x) => absent("too_short", U64.to_i64_wrap(x.days), x.span_days)
		}
	}
	strength! : {} => Try({}, _)
	strength! = |{}| {
		path = Db.open_db!({})?
		units = Db.units!(path)?
		# per (exercise, day): the heaviest weight one rep moved, and the
		# day's summed kg·reps for that exercise. Two aggregates rather than
		# "the top set", because when the weight drops and the reps rise the
		# product is the only number that says whether work went up. The
		# most reps in one set and the day's total reps ride beside them: a
		# bodyweight exercise is stored at 0 kg, so both kg figures read 0
		# however its reps move, and reps are the only progression it has.
		# The most reps in one set is as the source wrote it, one side's on a
		# set done per side, with `top_per_side` saying so; the day's total
		# and kg·reps count every rep performed, both sides, like tonnage.
		# Holds group apart from rep sets of the same name, one entry each:
		# a hold's progression is how long it was held (the longest hold and
		# the day's summed hold time), and a rep set's is its weight and
		# reps, so mixing them would set a held weight against a lifted one.
		# A hold's top_kg is the weight of that day's LONGEST hold (the
		# heaviest, when several share that time), so the time and the
		# weight shown together come from one hold, never a long light hold
		# paired with a short heavy one, and its `top_per_side` says whether
		# that hold was held on each side in turn. A row stored before the
		# per-side flag was kept reads as a plain set until the next analyze.
		points = Sql.query_many!({
			path: Path.utf8(path),
			query: \\WITH r AS (
				\\  SELECT CAST(s.exercise AS TEXT) AS ex,
				\\         CASE WHEN COALESCE(s.hold_s, 0) > 0 THEN 1 ELSE 0 END AS held,
				\\         substr(CAST(a.start_local AS TEXT), 1, 10) AS day,
				\\         s.sets AS sets, s.reps AS reps, s.weight_kg AS weight_kg,
				\\         COALESCE(s.hold_s, 0) AS hold_s,
				\\         COALESCE(s.per_side, 0) AS side,
				\\         CASE WHEN COALESCE(s.per_side, 0) = 1 THEN s.reps / 2 ELSE s.reps END AS logged_reps
				\\  FROM strength_sets s JOIN activities a ON a.id = s.activity_id
				\\), g AS (
				\\  SELECT ex, held, day,
				\\         MAX(weight_kg) AS top_w,
				\\         SUM(sets * reps * weight_kg) AS kg_reps,
				\\         MAX(logged_reps) AS top_reps,
				\\         SUM(sets * reps) AS total_reps,
				\\         MAX(hold_s) AS top_hold_s,
				\\         SUM(sets * hold_s) AS total_hold_s
				\\  FROM r GROUP BY ex, held, day
				\\)
				\\SELECT CAST(g.ex AS TEXT) AS ex,
				\\       g.held AS held,
				\\       CAST(g.day AS TEXT) AS day,
				\\       CAST(CASE WHEN g.held = 1
				\\                 THEN (SELECT MAX(r.weight_kg) FROM r WHERE r.ex = g.ex AND r.held = 1 AND r.day = g.day AND r.hold_s = g.top_hold_s)
				\\                 ELSE g.top_w END AS REAL) AS top_kg,
				\\       CAST(g.kg_reps AS REAL) AS kg_reps,
				\\       g.top_reps AS top_reps,
				\\       CASE WHEN g.held = 1
				\\            THEN (SELECT MAX(r.side) FROM r WHERE r.ex = g.ex AND r.held = 1 AND r.day = g.day AND r.hold_s = g.top_hold_s)
				\\            ELSE (SELECT MAX(r.side) FROM r WHERE r.ex = g.ex AND r.held = 0 AND r.day = g.day AND r.logged_reps = g.top_reps) END AS top_side,
				\\       g.total_reps AS total_reps,
				\\       g.top_hold_s AS top_hold_s,
				\\       g.total_hold_s AS total_hold_s
				\\FROM g
				\\ORDER BY g.ex, g.held, g.day
			,
			bindings: [],
			rows: |cols| |stmt| {
				ex = Sql.str("ex")(cols)(stmt)?
				held = Sql.i64("held")(cols)(stmt)?
				day = Sql.str("day")(cols)(stmt)?
				top_kg = Sql.f64("top_kg")(cols)(stmt)?
				kg_reps = Sql.f64("kg_reps")(cols)(stmt)?
				top_reps = Sql.i64("top_reps")(cols)(stmt)?
				top_side = Sql.i64("top_side")(cols)(stmt)?
				total_reps = Sql.i64("total_reps")(cols)(stmt)?
				top_hold_s = Sql.i64("top_hold_s")(cols)(stmt)?
				total_hold_s = Sql.i64("total_hold_s")(cols)(stmt)?
				Ok({ ex, held: held != 0, day, top_kg, kg_reps, top_reps, top_per_side: top_side == 1, total_reps, top_hold_s, total_hold_s })
			},
		})?
		# every rep set (holds excluded: a hold has no rep count to estimate
		# from), keyed by exercise and day, for the day's estimated one-rep
		# max, with whether its reps count both sides (-1 for a row stored
		# before that was kept, which gives no estimate). The day is ten
		# characters and holds no tab, so the key splits back unambiguously.
		rep_sets = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(s.exercise AS TEXT) AS ex,
				\\       CAST(substr(CAST(a.start_local AS TEXT), 1, 10) AS TEXT) AS day,
				\\       COALESCE(s.reps, 0) AS reps,
				\\       CAST(COALESCE(s.weight_kg, 0) AS REAL) AS weight_kg,
				\\       COALESCE(s.per_side, -1) AS per_side
				\\FROM strength_sets s JOIN activities a ON a.id = s.activity_id
				\\WHERE COALESCE(s.hold_s, 0) = 0
			,
			bindings: [],
			rows: |cols| |stmt| {
				ex = Sql.str("ex")(cols)(stmt)?
				day = Sql.str("day")(cols)(stmt)?
				reps = Sql.i64("reps")(cols)(stmt)?
				weight_kg = Sql.f64("weight_kg")(cols)(stmt)?
				side = Sql.i64("per_side")(cols)(stmt)?
				per_side = if (side == 1) Yes else if (side == 0) No else Unknown
				Ok({ key: "${ex}\t${day}", reps, weight_kg, per_side })
			},
		})?
		sets_by_day = List.fold(
			rep_sets,
			Dict.empty(),
			|acc, s| Dict.insert(acc, s.key, List.append(Dict.get(acc, s.key).ok_or([]), { reps: s.reps, weight_kg: s.weight_kg, per_side: s.per_side })),
		)
		none = { e1rm_kg: 0.0, e1rm_reps: 0, e1rm_known: Bool.False, e1rm_approx: Bool.False }
		e1rm_of = |ex, held, day|
			if held {
				none
			} else {
				match RepMax.best(Dict.get(sets_by_day, "${ex}\t${day}").ok_or([])) {
					Ok(b) => { e1rm_kg: b.kg, e1rm_reps: b.reps, e1rm_known: Bool.True, e1rm_approx: b.approx }
					Err(_) => none
				}
			}
		# rows arrive sorted by (exercise, held, day); fold adjacent runs into
		# one entry per exercise and kind. Entries and their points are both
		# prepended and reversed once, never appended or concatenated in the
		# fold.
		grouped = List.fold(
			points,
			[],
			|acc, p| {
				e = e1rm_of(p.ex, p.held, p.day)
				pt = { date: p.day, top_kg: p.top_kg, kg_reps: p.kg_reps, top_reps: p.top_reps, top_per_side: p.top_per_side, total_reps: p.total_reps, top_hold_s: p.top_hold_s, total_hold_s: p.total_hold_s, e1rm_kg: e.e1rm_kg, e1rm_reps: e.e1rm_reps, e1rm_known: e.e1rm_known, e1rm_approx: e.e1rm_approx }
				match acc {
					[head, .. as rest] if head.exercise == p.ex and head.held == p.held =>
						List.prepend(rest, { exercise: head.exercise, held: head.held, points: List.prepend(head.points, pt) })
					_ =>
						List.prepend(acc, { exercise: p.ex, held: p.held, points: [pt] })
				}
			},
		)
		# a hold is measured in time; a rep exercise whose every point moved
		# 0 kg is measured in reps, its kg figures 0 by construction, so they
		# cannot show a change
		exercises = List.map(
			Render.reverse_list(grouped),
			|e| {
				measure =
					if e.held {
						"hold"
					} else if List.all(e.points, |pt| pt.top_kg <= 0.0) {
						"reps"
					} else {
						"kg"
					}
				pts = Render.reverse_list(e.points)
				{ exercise: e.exercise, measure, points: pts, trend: trend_out(trend_of(pts)) }
			},
		)
		# every strength month, from the COVERAGE view — not the spine view,
		# which refuses thin months. The LEFT JOIN's NULL is the refusal,
		# published as tonnage_known false (a both-possible field, ADR 0009).
		monthly = Sql.query_many!({
			path: Path.utf8(path),
			query: \\SELECT CAST(c.month AS TEXT) AS month,
				\\       CAST(COALESCE(t.value, 0) AS REAL) AS tonnage_kg,
				\\       CASE WHEN t.value IS NULL THEN 0 ELSE 1 END AS known,
				\\       c.covered AS covered,
				\\       c.total AS total
				\\FROM strength_coverage c
				\\LEFT JOIN monthly_threshold t ON t.month = c.month AND t.fam = c.fam AND t.kind = 'tonnage'
				\\ORDER BY c.month
			,
			bindings: [],
			rows: |cols| |stmt| {
				month = Sql.str("month")(cols)(stmt)?
				tonnage_kg = Sql.f64("tonnage_kg")(cols)(stmt)?
				known = Sql.i64("known")(cols)(stmt)?
				covered = Sql.i64("covered")(cols)(stmt)?
				total = Sql.i64("total")(cols)(stmt)?
				# Bool at the boundary, like every _known in the payload family —
				# a bare tag would serialize as the STRING "True"
				tonnage_known : Bool
				tonnage_known = known != 0
				per = if (tonnage_known) StrengthTrend.per_session(tonnage_kg, covered) ?? 0.0 else 0.0
				Ok({ month, tonnage_kg, tonnage_known, tonnage_per_session_kg: per, covered, total })
			},
		})?
		counts = Sql.query!({
			path: Path.utf8(path),
			query: \\SELECT COUNT(*) AS total,
				\\       COALESCE(SUM(CASE WHEN EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) THEN 1 ELSE 0 END), 0) AS with_sets,
				\\       COALESCE(SUM(CASE WHEN COALESCE(CAST(n.description AS TEXT), '') <> '' AND NOT EXISTS (SELECT 1 FROM strength_sets s WHERE s.activity_id = a.id) THEN 1 ELSE 0 END), 0) AS pasted_unparsed
				\\FROM activities a LEFT JOIN strength_notes n ON n.activity_id = a.id
				\\WHERE COALESCE(a.sport_family, a.sport_type) = 'WeightTraining'
			,
			bindings: [],
			row: |cols| |stmt| {
				total = Sql.i64("total")(cols)(stmt)?
				with_sets = Sql.i64("with_sets")(cols)(stmt)?
				pasted_unparsed = Sql.i64("pasted_unparsed")(cols)(stmt)?
				Ok({ total, with_sets, pasted_unparsed })
			},
		})?
		# ANNOTATED and closed: the renderer below infers an open record, and
		# a new key would otherwise ship undeclared in schemas/v4 (ADR §9c)
		payload : Payload
		payload = { exercises, monthly, sessions: counts }
		# with no session of any kind on record the first run is what is missing
		none_text = Report.empty_line!(path, "no strength sessions yet — they arrive with `stride sync` like every other activity")?
		Output.out!(payload, |p| screen(units, none_text, p))
	}

	# numbers in tables, meaning in legends — and no verdict line at all:
	# progression is exactly the number a coach must not have pre-judged,
	# so a trend reads as its slope, its 95% range and the days under it,
	# beside the direction core.StrengthTrend reads from them.
	# `none_text` is the whole screen while no strength session is on record.
	screen : [Metric, Imperial], Str, Payload -> Str
	screen = |units, none_text, p| {
		if p.sessions.total == 0 {
			none_text
		} else {
			# repeated exercises only: a trend needs more than one day. The
			# once-seen rest are counted, not hidden — the JSON has them.
			repeated = List.keep_if(p.exercises, |e| List.len(e.points) >= 2)
			once = List.len(p.exercises) - List.len(repeated)
			need = "a trend ${StrengthTrend.need_text}, each with an e1RM"
			prog_rows = List.map(
				repeated,
				|e| {
					none = { date: "", top_kg: 0.0, kg_reps: 0.0, top_reps: 0, top_per_side: Bool.False, total_reps: 0, top_hold_s: 0, total_hold_s: 0, e1rm_kg: 0.0, e1rm_reps: 0, e1rm_known: Bool.False, e1rm_approx: Bool.False }
					last = List.last(e.points).ok_or(none)
					[
						exercise_cell(e),
						(List.len(e.points)).to_str(),
						"${last.date}  ${top_set(units, e.measure, last)}",
						latest_e1rm_cell(units, e.points),
					]
				},
			)
			# "more" needs an antecedent: with no table above it, the once-seen
			# count is the WHOLE story and says so on one line
			prog =
				if List.is_empty(repeated) {
					if once > 0 {
						"no exercise seen on two days yet — ${need} (${(once).to_str()} seen on one day each, in the JSON)"
					} else {
						"no exercise seen on two days yet — ${need}"
					}
				} else {
					Render.render_table(["exercise", "days", "latest (top set)", "e1RM"], prog_rows)
				}
			# the legend each symbol needs, shown only when it is on screen —
			# a legend for an absent symbol explains nothing
			e1rm_legend =
				if (List.any(repeated, |e| e.trend.absent_reason_code == "no_estimate")) "\n(- = no set gives an e1RM: no weight, a hold, or every set past ${I64.to_str(RepMax.max_reps)} reps, so no trend either)" else ""
			# the trend of every repeated exercise with an e1RM, in a table of
			# its own: beside the top sets it would not fit the screen's width
			trended = List.keep_if(repeated, |e| e.trend.absent_reason_code != "no_estimate")
			trends =
				if List.is_empty(trended) {
					""
				} else {
					rows = List.map(trended, |e| List.prepend(trend_cells(units, e.trend), exercise_cell(e)))
					fitted = if (List.any(trended, |e| e.trend.known)) "\n(the slope of the e1RM over the lift's last 12 weeks and its 95% range; ~ = an e1RM from 11 or 12 reps is in it)" else ""
					yet = if (List.any(trended, |e| !(e.trend.known))) "\n(none yet = ${need})" else ""
					"\n\n${Render.render_table(["exercise", "e1RM trend", "a week", "95% range", "on"], rows)}${fitted}${yet}"
				}
			once_note = if (once > 0 and !(List.is_empty(repeated))) "\n(${(once).to_str()} more seen on one day — in the JSON)" else ""
			month_rows = List.map(
				p.monthly,
				|m| [
					m.month,
					if (m.tonnage_known) Units.tonnage_label(units, m.tonnage_kg) else "-",
					if (m.tonnage_known) Units.tonnage_label(units, m.tonnage_per_session_kg) else "-",
					"${(m.covered).to_str()}/${(m.total).to_str()}",
				],
			)
			months = Render.render_table(["month", "tonnage", "a session with sets", "sessions with sets"], month_rows)
			# the legend the '-' needs, shown only when a '-' is on screen —
			# a legend for an absent symbol explains nothing
			legend =
				if List.any(p.monthly, |m| !(m.tonnage_known)) {
					"\n(- = under a third of the month's sessions carry sets, so no tonnage is claimed)"
				} else {
					""
				}
			# "no readable set lines" rather than "a format stride does not
			# read": the class includes a caption-only description, which is
			# prose working as intended, not a format gap
			unparsed_note =
				if p.sessions.pasted_unparsed > 0 {
					"\n${(p.sessions.pasted_unparsed).to_str()} pasted ${if (p.sessions.pasted_unparsed == 1) "session" else "sessions"} carried no readable set lines"
				} else {
					""
				}
			# the capabilities, stated at the moment their absence is visible:
			# an athlete who never pastes or imports cannot otherwise learn
			# that either path exists
			gap = p.sessions.total - p.sessions.with_sets - p.sessions.pasted_unparsed
			# the noun agrees with the total, the verb with the gap: "1 of 5
			# strength sessions has", "1 of 1 strength session has"
			nudge =
				if gap > 0 {
					noun = if (p.sessions.total == 1) "session" else "sessions"
					verb = if (gap == 1) "has" else "have"
					"\n${(gap).to_str()} of ${(p.sessions.total).to_str()} strength ${noun} ${verb} no recorded sets — import them with `stride strength import` (the JSON Strava's connector returns), or paste the set breakdown into the activity description, to track tonnage"
				} else {
					""
				}
			"${prog}${e1rm_legend}${once_note}${trends}\n\n${months}${legend}${unparsed_note}${nudge}"
		}
	}

	# the newest e1RM an exercise's days give, `~` first when it came from 11
	# or 12 reps; "-" when no day gives one
	latest_e1rm_cell : [Metric, Imperial], List(Point) -> Str
	latest_e1rm_cell = |units, points|
		match List.last(List.keep_if(points, |pt| pt.e1rm_known)) {
			Ok(pt) => "${if (pt.e1rm_approx) "~" else ""}${Units.mass_label(units, pt.e1rm_kg)}"
			Err(_) => "-"
		}

	# an exercise as the tables name it, a hold marked so
	exercise_cell : Exercise -> Str
	exercise_cell = |e| if (e.measure == "hold") "${e.exercise} (hold)" else e.exercise

	# a trend's cells after its exercise: its direction, its rate a week, its
	# 95% range and the days and weeks it stands on; "none yet" with the
	# days there are while they are too few or too close together
	trend_cells : [Metric, Imperial], TrendOut -> List(Str)
	trend_cells = |units, t| {
		on = StrengthTrend.basis_text(I64.to_u64_wrap(t.days), t.span_days)
		if t.known {
			s = { rate: t.kg_per_week, lo: t.lo_kg_per_week, hi: t.hi_kg_per_week, approx: t.approx_days > 0 }
			[t.direction, StrengthTrend.rate_text(units, s), StrengthTrend.range_text(units, s), on]
		} else {
			["none yet", "", "", on]
		}
	}

	# a top set as its measure reads it: a mass for a weighted exercise, the
	# most reps in one set for one measured in reps, and the longest hold,
	# with that hold's weight when it carried one, for a hold; reps and a
	# hold done per side are marked so, as their source wrote them
	top_set : [Metric, Imperial], Str, Point -> Str
	top_set = |units, measure, pt| {
		side = if (pt.top_per_side) "/side" else ""
		if measure == "reps" {
			"${pt.top_reps.to_str()} ${if (pt.top_reps == 1) "rep" else "reps"}${side}"
		} else if measure == "hold" {
			if (pt.top_kg > 0.0) "${pt.top_hold_s.to_str()} s${side} @ ${Units.mass_label(units, pt.top_kg)}" else "${pt.top_hold_s.to_str()} s${side}"
		} else {
			Units.mass_label(units, pt.top_kg)
		}
	}
}

# a top set prints as its source wrote it: reps or a hold done per side
# are marked /side, a plain one is not
expect {
	pt = |reps, side, hold| { date: "2026-10-01", top_kg: 9.0718474, kg_reps: 0.0, top_reps: reps, top_per_side: side, total_reps: 0, top_hold_s: hold, total_hold_s: 0, e1rm_kg: 0.0, e1rm_reps: 0, e1rm_known: Bool.False, e1rm_approx: Bool.False }
	ReportStrength.top_set(Imperial, "reps", pt(8, Bool.True, 0)) == "8 reps/side"
		and ReportStrength.top_set(Imperial, "reps", pt(1, Bool.False, 0)) == "1 rep"
		and ReportStrength.top_set(Imperial, "hold", pt(0, Bool.True, 30)) == "30 s/side @ 20 lb"
		and ReportStrength.top_set(Imperial, "hold", pt(0, Bool.False, 60)) == "60 s @ 20 lb"
}

# an exercise's trend reads only its days with an e1RM: four weekly days a
# week apart are too short however many bodyweight days lie between, and the
# payload says how many days there are and how far apart
expect {
	pt = |date, kg, known| { date, top_kg: kg, kg_reps: 0.0, top_reps: 5, top_per_side: Bool.False, total_reps: 0, top_hold_s: 0, total_hold_s: 0, e1rm_kg: kg, e1rm_reps: 5, e1rm_known: known, e1rm_approx: Bool.False }
	t = ReportStrength.trend_out(ReportStrength.trend_of([pt("2026-09-01", 50.0, Bool.True), pt("2026-09-08", 51.0, Bool.True), pt("2026-09-15", 52.0, Bool.True), pt("2026-09-22", 53.0, Bool.True), pt("2026-11-30", 0.0, Bool.False)]))
	!(t.known) and t.absent_reason_code == "too_short" and t.days == 4 and t.span_days == 21 and t.direction == "" and t.from == ""
}
expect {
	t = ReportStrength.trend_out(ReportStrength.trend_of([]))
	!(t.known) and t.absent_reason_code == "no_estimate" and t.days == 0
}

# the trend table writes a short trend as `none yet` with the days it has,
# a slope as its direction, rate and range, and leaves out an exercise with
# no e1RM, whose `-` the top-set table explains
expect {
	pt = |date, kg| { date, top_kg: kg, kg_reps: 0.0, top_reps: 5, top_per_side: Bool.False, total_reps: 0, top_hold_s: 0, total_hold_s: 0, e1rm_kg: kg, e1rm_reps: 5, e1rm_known: kg > 0.0, e1rm_approx: Bool.False }
	short = [pt("2026-12-01", 40.0), pt("2026-12-15", 42.0)]
	steady = List.map([1, 8, 15, 22, 29], |d| pt("2026-10-${if (d < 10) "0" else ""}${I64.to_str(d)}", 60.0))
	bodyweight = [pt("2026-12-01", 0.0), pt("2026-12-08", 0.0)]
	ex = |name, measure, pts| { exercise: name, measure, points: pts, trend: ReportStrength.trend_out(ReportStrength.trend_of(pts)) }
	p = { exercises: [ex("Curl", "kg", short), ex("Squat", "kg", List.concat(List.map([1, 8, 15], |d| pt("2026-08-${if (d < 10) "0" else ""}${I64.to_str(d)}", 60.0)), steady)), ex("Push Up", "reps", bodyweight)], monthly: [], sessions: { total: 10, with_sets: 10, pasted_unparsed: 0 } }
	s = ReportStrength.screen(Metric, "", p)
	Str.contains(s, "│ Curl     │ none yet   │            │              │ 2 days over 2 wks  │")
		and Str.contains(s, "│ Squat    │ flat       │ +0.0 kg/wk │ +0.0 to +0.0 │ 7 days over 11 wks │")
		and Str.contains(s, "(none yet = a trend needs 4 days over 8 wks, each with an e1RM)")
		and Str.contains(s, "(- = no set gives an e1RM")
		and List.len(Str.split_on(s, "Push Up")) == 2
}

# a month's tonnage per session with sets prints beside its total
expect {
	p = { exercises: [], monthly: [{ month: "2026-11", tonnage_kg: 9000.0, tonnage_known: Bool.True, tonnage_per_session_kg: 2250.0, covered: 4, total: 5 }], sessions: { total: 5, with_sets: 4, pasted_unparsed: 0 } }
	Str.contains(ReportStrength.screen(Metric, "", p), "│ 2026-11 │ 9.0 t   │ 2.3 t               │ 4/5                │")
}
