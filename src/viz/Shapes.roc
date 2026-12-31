import core.Load
import core.StrengthTrend
import core.Say
import "fixtures/doctor-beginner.json" as doctor_beginner : Str
import "fixtures/doctor-indoor-runner.json" as doctor_indoor_runner : Str
import "fixtures/doctor-new.json" as doctor_new : Str
import "fixtures/doctor-awaiting.json" as doctor_awaiting : Str
import "fixtures/doctor-nopower.json" as doctor_nopower : Str
import "fixtures/doctor-phone-runner.json" as doctor_phone_runner : Str
import "fixtures/doctor-easy-swimmer.json" as doctor_easy_swimmer : Str
import "fixtures/doctor-strength-only.json" as doctor_strength_only : Str
import "fixtures/doctor-rower.json" as doctor_rower : Str
import "fixtures/doctor-flat.json" as doctor_flat : Str
import "fixtures/doctor-gaps.json" as doctor_gaps : Str
import "fixtures/doctor-walker.json" as doctor_walker : Str
import "fixtures/doctor-easy-hr.json" as doctor_easy_hr : Str
import "fixtures/doctor-rich.json" as doctor_rich : Str
import "fixtures/doctor-swimmer.json" as doctor_swimmer : Str
import "fixtures/doctor-midblock.json" as doctor_midblock : Str
import "fixtures/doctor-two-signal.json" as doctor_two_signal : Str
import "fixtures/doctor-ramp-low.json" as doctor_ramp_low : Str
import "fixtures/doctor-ramp-high.json" as doctor_ramp_high : Str
import "fixtures/doctor-odd-sports.json" as doctor_odd_sports : Str
import "fixtures/doctor-lifter.json" as doctor_lifter : Str
import "fixtures/doctor-empty.json" as doctor_empty : Str
import "fixtures/doctor-set.json" as doctor_set : Str
import "fixtures/doctor-durability-absent.json" as doctor_durability_absent : Str
import "fixtures/doctor-told.json" as doctor_told : Str
import Board
import Chrome
import Career
import CareerRaces
import CareerWork
import Curve
import Db
import GateBoard
import GateCareer
import GateCurve
import GateDays
import GateEmpty
import GateKit
import GateLifts
import GateLook
import GateTrace
import LiftFacts
import Plan
import GateWeeks
import Health
import Labels
import Ramp
import Scene
import StateCoach
import Settings
import Strength
import Theme
import Trace
import StateHealth
import StateSettings
import Ui
import Zones

Shapes :: [].{
	# ── the shapes gate ─────────────────────────────────────────────────────
	# The views that draw a history (the form board, the career view, the
	# lifts tab, the weeks tab's two modes and the power tab), the session
	# trace, the health tab and the settings view, laid out headless over
	# one fake athlete per data shape, the same shapes
	# tools/fake-athletes.sh builds as databases for the window itself: a new
	# athlete, a cyclist with no power meter and one month of indoor power,
	# a phone-only runner, lifting alone, a rower, a flat history, a long
	# break, a long history of every sport, a swimmer in pools and open
	# water, and four athletes who never train hard and so
	# have no threshold to trend: a beginner, an easy swimmer, a walker and a
	# gym-goer with heart rate alone. The health tab reads doctor's answer for
	# each of those databases, kept beside this file under fixtures/. Beside
	# the label gate (GateKit.judge), every scene must hold four properties a
	# degenerate shape breaks while every text still sits clear of the rest:
	# no axis repeats a tick label, no value is written twice at one point,
	# no number prints as NaN or infinity, and a view with nothing to draw
	# says so in its own words with no measured-looking 0% or 100%.

	Fixture : { name : Str, model : Ui.Model, empty : Str }

	Spine : { fam : Str, kind : Str, vals : List(I64) }

	Shape : { name : Str, months : U64, rest : List(U64), sports : List({ sport : Str, sessions : I64 }), spines : List(Spine) }

	# the n months up to the fixtures' as-of month, 2026-11, oldest first
	months_back : U64 -> List(Str)
	months_back = |n|
		List.map_with_index(
			List.repeat({}, n),
			|_u, k| {
				back = U64.to_i64_wrap(n - 1 - k)
				idx = 2026 * 12 + 10 - back
				"${I64.to_str(idx // 12)}-${GateKit.two(idx % 12 + 1)}"
			},
		)

	# a spine's month values: `f` of each month's index, 0 where unmeasured
	vals : U64, (U64 -> I64) -> List(I64)
	vals = |n, f| List.map_with_index(List.repeat({}, n), |_u, i| f(i))

	shapes : List(Shape)
	shapes = [
		{ name: "new", months: 1, rest: [], sports: [{ sport: "Run", sessions: 1 }, { sport: "Ride", sessions: 1 }, { sport: "WeightTraining", sessions: 1 }], spines: [] },
		{ name: "new across a month's end", months: 2, rest: [], sports: [{ sport: "Run", sessions: 1 }, { sport: "Ride", sessions: 1 }, { sport: "WeightTraining", sessions: 1 }], spines: [] },
		{
			name: "no power meter",
			months: 28,
			rest: [],
			sports: [{ sport: "Ride", sessions: 93 }, { sport: "WeightTraining", sessions: 50 }, { sport: "Run", sessions: 25 }, { sport: "Rowing", sessions: 2 }],
			spines: [
				{ fam: "Ride", kind: "power", vals: vals(28, |i| if (i == 17) 2000 else 0) },
				{ fam: "Rowing", kind: "power", vals: vals(28, |i| if (i == 17) 1620 else 0) },
				{ fam: "Run", kind: "pace", vals: vals(28, |i| if (i == 17) 3100 else 0) },
			],
		},
		{ name: "phone-only runner", months: 19, rest: [], sports: [{ sport: "Run", sessions: 180 }], spines: [{ fam: "Run", kind: "pace", vals: vals(19, |i| 2900 + 15 * U64.to_i64_wrap(i)) }] },
		{ name: "strength only", months: 13, rest: [], sports: [{ sport: "WeightTraining", sessions: 120 }], spines: [] },
		{ name: "rower", months: 27, rest: [], sports: [{ sport: "Rowing", sessions: 200 }, { sport: "Ride", sessions: 17 }], spines: [{ fam: "Rowing", kind: "power", vals: vals(27, |i| if (i >= 23) 0 else 1620 + 15 * U64.to_i64_wrap(i)) }] },
		{ name: "flat", months: 13, rest: [], sports: [{ sport: "Ride", sessions: 52 }, { sport: "WeightTraining", sessions: 52 }], spines: [{ fam: "Ride", kind: "power", vals: vals(13, |_i| 2380) }] },
		{
			name: "long break",
			months: 22,
			rest: [12, 13, 14, 15, 16, 17],
			sports: [{ sport: "Ride", sessions: 60 }, { sport: "Run", sessions: 55 }],
			spines: [
				{ fam: "Ride", kind: "power", vals: vals(22, |i| if (i >= 12 and i < 18) 0 else 2010 + 25 * U64.to_i64_wrap(i % 12)) },
				{ fam: "Run", kind: "pace", vals: vals(22, |i| if (i >= 12 and i < 18) 0 else if (i < 12) 3100 else 2900) },
			],
		},
		{ name: "swimmer", months: 7, rest: [], sports: [{ sport: "Swim", sessions: 90 }], spines: [{ fam: "Swim", kind: "pace", vals: vals(7, |i| if (i == 2 or i == 3 or i == 5 or i == 6) 1105 else 1071) }] },
		{ name: "beginner", months: 6, rest: [], sports: [{ sport: "Run", sessions: 42 }, { sport: "Ride", sessions: 21 }, { sport: "WeightTraining", sessions: 11 }, { sport: "Rowing", sessions: 5 }], spines: [] },
		{ name: "easy swimmer", months: 6, rest: [], sports: [{ sport: "Swim", sessions: 47 }], spines: [] },
		{ name: "walker", months: 7, rest: [], sports: [{ sport: "Walk", sessions: 104 }, { sport: "Hike", sessions: 13 }], spines: [] },
		{ name: "heart-rate gym-goer", months: 7, rest: [], sports: [{ sport: "WeightTraining", sessions: 52 }, { sport: "Elliptical", sessions: 26 }, { sport: "Yoga", sessions: 13 }, { sport: "StairStepper", sessions: 13 }], spines: [] },
		{
			name: "long history",
			months: 49,
			rest: [],
			sports: [{ sport: "Ride", sessions: 420 }, { sport: "Run", sessions: 300 }, { sport: "WeightTraining", sessions: 200 }, { sport: "Rowing", sessions: 120 }, { sport: "Swim", sessions: 100 }, { sport: "Walk", sessions: 80 }, { sport: "Yoga", sessions: 60 }],
			spines: [
				{ fam: "Ride", kind: "power", vals: vals(49, |i| 2600 - 90 * U64.to_i64_wrap((i / 10) % 5)) },
				{ fam: "Run", kind: "pace", vals: vals(49, |i| 3300 - 60 * U64.to_i64_wrap((i / 8) % 4)) },
				{ fam: "Rowing", kind: "power", vals: vals(49, |i| if (i % 4 == 3) 0 else 2000 + 60 * U64.to_i64_wrap((i / 6) % 3)) },
			],
		},
	]

	athlete_of : Shape -> GateKit.Athlete
	athlete_of = |s| { name: s.name, units: Metric, sports: s.sports }

	# ── the career view ─────────────────────────────────────────────────────
	# a family's month-end fitness, in tenths: a slow wave each family rides
	# at its own phase, held at one value on the flat shape, and 0 in a month
	# the athlete did not train
	fit_at : Shape, U64, U64 -> I64
	fit_at = |s, k, i|
		if (List.contains(s.rest, i)) 0
		else if (s.name == "flat") 450
		else 250 + U64.to_i64_wrap((i * 53 + k * 31) % 250)

	# ── the work share ──────────────────────────────────────────────────────
	# Each shape's sessions as the engine read them for their work share,
	# on the shape's own months: the beginner's run/walks, from 30% running
	# and a longest run of a minute in her first month to 75% and half an
	# hour in her last, her indoor rides and her erg rows; the walker's
	# walks and hikes; the easy swimmer's pool swims with long rests at the
	# wall and, in her last month, three lake swims too sparse to read; the
	# swimmer's pool sets and open-water swims, one sport and place as
	# doctor reads them; the phone-only runner's steady runs, some at one
	# pace speed cannot place. Every other shape stores none.
	career_works : Shape -> List(Db.Work)
	career_works = |s| {
		ms = months_back(s.months)
		den = I64.max(U64.to_i64_wrap(List.len(ms)) - 1, 1)
		days = ["04", "11", "18", "25"]
		every = |f| List.join(List.map_with_index(ms, |m, i| List.join(List.map_with_index(days, |d, k| f("${m}-${d}", U64.to_i64_wrap(i), U64.to_i64_wrap(k))))))
		on = |w, day| [{ ..w, day }]
		told = GateTrace.told_work
		if s.name == "beginner" {
			every(
				|day, i, k|
					List.join([
						on(told("Run", "", { work: 540 + 810 * i // den + 30 * k, read: 1800, longest: 60 + 1740 * i // den + 20 * k, err: 60, longest_err: 10, speed: 2.3, watts: 0.0 }), day),
						if (k < 2) on(told("VirtualRide", "indoor", { work: 1700, read: 1800, longest: 1500, err: 0, longest_err: 0, speed: 0.0, watts: 95.0 }), day) else [],
						if (k == 0) on(told("Rowing", "", { work: 1500, read: 1800, longest: 600, err: 12, longest_err: 4, speed: 3.6, watts: 0.0 }), day) else [],
					]),
			)
		} else if s.name == "walker" {
			every(|day, _i, k| if (k == 3) on(told("Hike", "", { work: 5100, read: 5400, longest: 2400, err: 0, longest_err: 0, speed: 1.1, watts: 0.0 }), day) else on(told("Walk", "", { work: 2600, read: 2900, longest: 1200 + 60 * k, err: 0, longest_err: 0, speed: 1.3, watts: 0.0 }), day))
		} else if s.name == "easy swimmer" {
			last = I64.max(U64.to_i64_wrap(List.len(ms)) - 1, 0)
			every(|day, i, k| List.concat(on(told("Swim", "", { work: 1500, read: 2400, longest: 240, err: 20, longest_err: 5, speed: 0.75, watts: 0.0 }), day), if (i == last and k < 3) on(GateTrace.reason_work("Swim", "", "too_sparse", 150), day) else []))
		} else if s.name == "swimmer" {
			every(|day, _i, k| if (k == 3) on(told("Swim", "", { work: 1750, read: 1800, longest: 1200, err: 40, longest_err: 150, speed: 0.8, watts: 0.0 }), day) else on(told("Swim", "", { work: 2100, read: 2700, longest: 300, err: 15, longest_err: 2, speed: 0.95, watts: 0.0 }), day))
		} else if s.name == "phone-only runner" {
			every(|day, i, k| if (k == 2 and i % 3 == 0) on(GateTrace.reason_work("Run", "speed", "uncertain_speed", 2), day) else on(told("Run", "", { work: 2500, read: 2700, longest: 1800, err: 4, longest_err: 2, speed: 2.9, watts: 0.0 }), day))
		} else {
			[]
		}
	}

	# ── the race times ──────────────────────────────────────────────────────
	# Each shape's fastest run over each race distance, as the engine stored
	# them: the beginner's kilometre, mile and 5 km from her run/walks and no
	# 10 km; the no power meter shape's short runs, a kilometre and a mile;
	# the phone-only runner's every distance up to the half marathon; the
	# long break's runs to 10 km; and the long history's every distance.
	# Every other shape holds none.
	career_races : Shape -> List(Db.RaceBest)
	career_races = |s| {
		ms = months_back(s.months)
		day = |i, d| "${(List.get(ms, i)) ?? ""}-${d}"
		best = |distance, secs, i, run_m| { distance, status: "timed", secs, day: day(i, "14"), run_m }
		untimed = |distance, status, i, run_m| { distance, status, secs: 0.0, day: day(i, "14"), run_m }
		if (s.name == "beginner") [best("1k", 391.0, 3, 5600.0), best("mile", 648.0, 3, 5600.0), best("5k", 2195.0, 5, 5300.0)]
		else if (s.name == "no power meter") [best("1k", 302.0, 17, 4100.0), best("mile", 497.0, 17, 4100.0), untimed("5k", "short", 17, 4880.0)]
		else if (s.name == "phone-only runner") [best("1k", 236.0, 11, 8200.0), best("mile", 387.0, 11, 8200.0), best("5k", 1268.0, 14, 10100.0), best("10k", 2611.0, 14, 10100.0), best("half", 5802.0, 17, 21300.0), untimed("marathon", "not_timed", 17, 42400.0)]
		else if (s.name == "long break") [best("1k", 255.0, 20, 9000.0), best("mile", 418.0, 20, 9000.0), best("5k", 1365.0, 20, 9000.0), best("10k", 2840.0, 9, 10400.0)]
		else if (s.name == "long history") [best("1k", 214.0, 30, 12100.0), best("mile", 351.0, 30, 12100.0), best("5k", 1172.0, 36, 5020.0), best("10k", 2431.0, 40, 10050.0), best("half", 5389.0, 44, 21200.0), best("marathon", 11342.0, 47, 42400.0)]
		else []
	}

	# the reading stored for a shape's trace of one of its sports, as the
	# gate's cases read one (GateTrace.work_cases), none for a sport the
	# reader does not read or a shape with no reading
	trace_work : Shape, Str -> List(Db.Work)
	trace_work = |s, sport| {
		case =
			if (s.name == "beginner" and sport == "Run") "a run/walk"
			else if (s.name == "beginner" and sport == "Ride") "an indoor ride"
			else if (s.name == "beginner" and sport == "Rowing") "an erg row"
			else if (s.name == "walker" and sport == "Walk") "a walk"
			else if (s.name == "walker" and sport == "Hike") "a hike"
			else if (s.name == "easy swimmer") "a lake swim too sparse"
			else if (s.name == "swimmer") "an open-water swim"
			else if (s.name == "phone-only runner") "a jog at one pace"
			else if (s.name == "new" and sport == "Run") "a run with no signal"
			else ""
		List.keep_oks(GateTrace.work_cases, |c| if (c.name == case) Ok(c.work) else Err(Other))
	}

	career_model : Shape, { w : F32, h : F32 } -> Ui.Model
	career_model = |s, sz| {
		ms = months_back(s.months)
		n = List.len(ms)
		fam_k = |fam| List.find_first_index(s.sports, |sp| sp.sport == fam) ?? 0
		row = |fam, v, i| { month: (List.get(ms, i)) ?? "", load: if (List.contains(s.rest, i)) 0 else 600 + U64.to_i64_wrap((i * 37) % 400), spine_v: v, fit: fit_at(s, fam_k(fam), i), partial: i + 1 == n }
		# a pace spine's fixture values are whole millimetres per second, held
		# at the spine's own resolution (Db.spine_value)
		at_scale = |kind, v| if (kind == "pace" and v > 0) Db.spine_value("pace", I64.to_f64(v) / 1000.0) else v
		spines = List.map(s.spines, |sp| { fam: sp.fam, kind: sp.kind, rows: List.map_with_index(sp.vals, |v, i| row(sp.fam, at_scale(sp.kind, v), i)) })
		base = GateKit.athlete_model(athlete_of(s), sz)
		works = career_works(s)
		races = career_races(s)
		pages = GateCareer.career_pages_all(spines, base.career_sports, works, races)
		{
			..base,
			view: 8,
			works,
			career: {
				..base.career,
				races,
				# a page without a trend, a work page and the race times page stand
				# on the shape's own months
				spines: List.map(pages, |p| if (p.kind == Career.no_trend or CareerWork.is_work(p.kind) or CareerRaces.is_races(p.kind)) { ..p, rows: List.map_with_index(ms, |_m, i| row(p.fam, 0, i)) } else p),
				fam_months: List.join(List.map(s.sports, |sp| List.map_with_index(ms, |m, i| if (List.contains(s.rest, i)) { fam: sp.sport, month: m, load: 0, sessions: 0, secs: 0 } else { fam: sp.sport, month: m, load: 300, sessions: 4, secs: 4 * 3600 + U64.to_i64_wrap((i * 1300) % 7200) }))),
			},
		}
	}

	# every page of every shape: the short history's words where the shape
	# holds one month, none where the page draws
	career_fixtures : List(Fixture)
	career_fixtures =
		List.join(
			List.map(
				shapes,
				|s| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							m = career_model(s, sz)
							List.map_with_index(
								m.career.spines,
								|p, i| {
									empty = if (s.months < 2) Career.one_month_text else ""
									{ name: "${s.name} career ${p.fam} ${p.kind} at ${GateKit.size_name(sz)}", model: { ..m, career: { ..m.career, spine_idx: i } }, empty }
								},
							)
						},
					),
				),
			),
		)

	# ── the form board ──────────────────────────────────────────────────────
	# a series walked by the engine's own step from a day's load, `tss(i)`,
	# over the last `n` of the fixture days
	walk : U64, (U64 -> F32) -> { data : List(Db.Point), days : List(Str) }
	walk = |n, tss| {
		days = List.take_last(GateKit.series_days, n)
		w = List.fold(
			List.map_with_index(days, |_d, i| i),
			{ ctl: 0.0, atl: 0.0, out: [] },
			|acc, i| {
				t = tss(i)
				st = Load.step({ ctl_prev: F32.to_f64(acc.ctl), atl_prev: F32.to_f64(acc.atl), tss: F32.to_f64(t) })
				ctl = F64.to_f32_wrap(st.ctl)
				atl = F64.to_f32_wrap(st.atl)
				{ ctl, atl, out: List.append(acc.out, { ctl, atl, tsb: acc.ctl - acc.atl, tss: t }) }
			},
		)
		{ data: w.out, days }
	}

	# the series each shape's board draws: a fortnight of three sessions; a
	# flat line held at its steady state; a month of training then two
	# months of nothing; lifting's small rated loads; and a long varied one
	board_series : List({ name : Str, data : List(Db.Point), days : List(Str) })
	board_series = {
		named = |name, s| { name, data: s.data, days: s.days }
		flat_days = List.take_last(GateKit.series_days, 90)
		[
			named("new", walk(14, |i| if (i == 2) 40.0 else if (i == 7) 85.0 else if (i == 12) 30.0 else 0.0)),
			{ name: "flat", data: List.map(flat_days, |_d| { ctl: 50.0, atl: 50.0, tsb: 0.0, tss: 50.0 }), days: flat_days },
			named("long break", walk(90, |i| if (i < 30 and i % 2 == 0) 90.0 else 0.0)),
			named("strength only", walk(90, |i| if (i % 3 == 0) 35.0 else 0.0)),
			named("no power meter", walk(90, |i| if (i % 7 == 0) 60.0 else if (i % 7 == 3) 25.0 else 0.0)),
			{ name: "long history", data: GateKit.board_series(1), days: GateKit.series_days },
		]
	}

	board_fixtures : List(Fixture)
	board_fixtures = {
		a = GateKit.first_athlete
		series = List.join(
			List.map(
				board_series,
				|s| List.join(
					List.map(
						GateKit.sizes,
						|sz| List.map(
							[30.U64, 60, 90],
							|r| {
								m = GateBoard.board_model(GateKit.athlete_model(a, sz), a, 0, r, 1)
								{ name: "${s.name} form ${U64.to_str(r)}d at ${GateKit.size_name(sz)}", model: { ..m, data: s.data, days: s.days, board: { ..m.board, proj: [], ev_found: Bool.False, ridden_found: Bool.False, ev_warn_found: Bool.False } }, empty: "" }
							},
						),
					),
				),
			),
		)
		List.concat(series, failed_projection_fixtures)
	}

	# a plan lies ahead and its projection could not be read, so the key
	# says the forecast failed and names its step; on a Full view and on the
	# narrowest share beside the coach panel
	failed_projection_fixtures : List(Fixture)
	failed_projection_fixtures = {
		a = GateKit.first_athlete
		List.map(
			List.keep_if(GateKit.sizes, |sz| Theme.full(sz.w) or GateKit.size_name(sz) == failed_projection_beside),
			|sz| {
				m = GateBoard.board_model(GateKit.athlete_model(a, sz), a, 0, 30, 2)
				{ name: "form with a failed projection at ${GateKit.size_name(sz)}", model: { ..m, board: { ..m.board, proj: [], proj_check: [], ev_tile_proj: [], proj_keys: List.map([30.U64, 60, 90], |r| { r, t: GateBoard.txt(Board.key_text("2026-11-19", []), 11.0) }) } }, empty: "" }
			},
		)
	}

	failed_projection_beside : Str
	failed_projection_beside = "500x566"

	# ── the lifts tab ───────────────────────────────────────────────────────
	# a lift whose daily estimates stand in the same ratio to its heaviest
	# weights as its latest one, so its trend is the trend of its weights,
	# read as of its last day
	lift : Str, List({ day : Str, kg : F64 }), Db.E1rm -> Db.Lift
	lift = |exercise, points, e1rm| {
		trend = match (e1rm, List.last(points)) {
			(Est(x), Ok(last)) if last.kg > 0.0 => StrengthTrend.trend(List.map(points, |p| { day: p.day, kg: p.kg * x.kg / last.kg, approx: x.approx }), StrengthTrend.day_number(last.day) ?? 0)
			_ => NoEstimate
		}
		last = (List.last(points)) ?? { day: "2026-11-09", kg: 0.0 }
		{ exercise, points, e1rm, trend, days: List.len(points), last_day: last.day, last_sets: [{ exercise, sets: 3, reps: 10, kg: last.kg, hold_s: 0, per_side: Bool.False }], body: NoBody }
	}

	# A history of classes that rotate their lifts: 69 lifts over a few
	# months, each done once to six times a week or so apart, so none but one
	# has eight weeks of days; that one, a squat done every Monday, has a
	# trend. The shape of a real two-source history with 22 logged sessions.
	rotating_lifts : List(Db.Lift)
	rotating_lifts = List.prepend(
		List.map_with_index(
			List.repeat(0, 68),
			|_, i| lift("Class Lift ${U64.to_str(i + 1)}", List.map(GateKit.seq(U64.to_i64_wrap((i % 6) + 1)), |d| { day: "2026-10-${GateKit.two(d * 4)}", kg: 8.0 + I64.to_f64(d) }), est(8.0 + I64.to_f64(U64.to_i64_wrap((i % 6) + 1)), 10)),
		),
		lift("Goblet Squat", List.map_with_index(mondays, |d, i| { day: d, kg: 16.0 + U64.to_f64(i) }), est(24.0, 10)),
	)

	# nine Mondays a week apart, eight weeks from first to last
	mondays : List(Str)
	mondays = ["2026-08-31", "2026-09-07", "2026-09-14", "2026-09-21", "2026-09-28", "2026-10-05", "2026-10-12", "2026-10-19", "2026-10-26"]

	# Epley's estimate at a weight and reps, as the fake athletes' logs
	# carry them
	est : F64, I64 -> Db.E1rm
	est = |kg, reps| Est({ kg: kg * (1.0 + I64.to_f64(reps) / 30.0), reps, approx: reps > 10 })

	# lifts each logged on one day, lifts never progressed, a first session,
	# lifts that progress, lifts whose every set runs past the rep ceiling,
	# classes that rotate many lifts, and no lifting at all
	lifts_shapes : List({ name : Str, strength : Db.StrengthView, empty : Str })
	lifts_shapes = {
		sv = GateLifts.strength_of(Metric)
		zero_weeks = List.map(GateKit.week_starts, |mon| { mon, total: 0, with_sets: 0 })
		[
			{ name: "no power meter", strength: { ..sv, lifts: [lift("Goblet Squat", [{ day: "2026-09-03", kg: 24.0 }], est(24.0, 10)), lift("Dumbbell Row", [{ day: "2026-09-03", kg: 22.0 }], est(22.0, 10)), lift("Kettlebell Swing", [{ day: "2026-10-14", kg: 20.0 }], OverCeiling), lift("Landmine Press", [{ day: "2026-11-09", kg: 15.0 }], est(15.0, 8))] }, empty: "" },
			{ name: "flat", strength: { ..sv, lifts: List.map(["Back Squat", "Romanian Deadlift", "Bench Press"], |e| lift(e, List.map(mondays, |d| { day: d, kg: 60.0 }), est(60.0, 5))) }, empty: "" },
			{ name: "new", strength: { ..sv, lifts: [lift("Back Squat", [{ day: "2026-11-10", kg: 60.0 }], est(60.0, 5)), lift("Bench Press", [{ day: "2026-11-10", kg: 40.0 }], est(40.0, 8))], unlogged: [], weeks: List.map_with_index(zero_weeks, |w, i| if (i == 11) { ..w, total: 1, with_sets: 1 } else w), tonnage: [{ month: "2026-11", kg: 2700.0, covered: 1, total: 1, partial: Bool.True }] }, empty: "" },
			{ name: "strength only", strength: sv, empty: "" },
			{ name: "high reps", strength: { ..sv, lifts: List.map(["Kettlebell Swing", "Goblet Squat", "Farmer Hold"], |e| lift(e, List.map(GateKit.seq(4), |d| { day: "2026-10-${GateKit.two(d * 6)}", kg: 16.0 }), if (e == "Farmer Hold") HoldsOnly else OverCeiling)) }, empty: "" },
			{ name: "rotating classes", strength: { ..sv, lifts: rotating_lifts }, empty: "" },
			{ name: "walker", strength: { ..Db.empty_strength_view, weeks: zero_weeks }, empty: Strength.no_lifts_text },
		]
	}

	# every lifting shape on the athlete's own lifts, then every state of
	# the coach's picks (GateLifts.picks_models)
	lifts_fixtures : List(Fixture)
	lifts_fixtures =
		List.concat(
			List.join(
				List.map(
					lifts_shapes,
					|s| List.map(
						GateKit.sizes,
						|sz| { name: "${s.name} lifts at ${GateKit.size_name(sz)}", model: { ..GateKit.with_lifts(GateKit.athlete_model(GateKit.first_athlete, sz), |t| { ..t, strength: GateLifts.own_session(s.strength) }), view: 9 }, empty: s.empty },
					),
				),
			),
			List.map(GateLifts.picks_models, |f| { name: f.name, model: f.model, empty: "" }),
		)

	# ── the weeks tab ───────────────────────────────────────────────────────
	# twelve weeks of nothing (the break), the same week twelve times, lifting
	# alone (zone time and no polarized time), a first fortnight after ten
	# empty weeks whose running week holds one session that scored no load,
	# a full history, twelve weeks of sessions with no heart rate, weeks
	# with a strap every other week and half their hours strapless, twelve
	# weeks split against an FTP heart rate never judged, and weeks half of
	# whose endurance hours are so split, with strength beside them, each
	# over a scored series, so a mode with nothing to chart owes the session
	# or the strap that fills it rather than an analyze
	weeks_shapes : List({ name : Str, zones : List(Db.ZoneWeek), ramp : List(Db.RampWeek), empty6 : Str, empty7 : Str })
	weeks_shapes = {
		zw = GateWeeks.zone_weeks_of(0)
		rw = GateWeeks.ramp_weeks_of(0)
		nothing = |w| { ..w, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0 }
		first = List.first(zw) ?? { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
		[
			{
				name: "long break",
				zones: List.map(zw, nothing),
				ramp: List.map_with_index(rw, |w, i| { ..w, tss: 0, ctl10: 300 - U64.to_i64_wrap(i) * 20, ramp10: -20, ctl_start: I64.to_f64(320 - U64.to_i64_wrap(i) * 20) / 10.0, sessions: 0, four: Judged(-2.0) }),
				empty6: GateEmpty.empty_line_for(6, "a scored ride"),
				empty7: "",
			},
			{ name: "flat", zones: List.map(zw, |w| { ..first, wk: w.wk, days: w.days }), ramp: List.map(rw, |w| { ..w, tss: 350, ctl10: 500, ramp10: 0, ctl_start: 50.0, four: Judged(0.0) }), empty6: "", empty7: "" },
			{ name: "strength only", zones: List.map(zw, |w| { ..w, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0 }), ramp: rw, empty6: GateEmpty.empty_line_for(6, "a scored ride"), empty7: "" },
			{
				name: "new",
				zones: List.map_with_index(zw, |w, i| if (i < 10) nothing(w) else w),
				ramp: List.map_with_index(rw, |w, i| if (i < 10) { ..w, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0, est: 0, four: Unjudged } else if (i == 10) { ..w, ctl10: 40, ramp10: 40, ctl_start: 0.0, four: Unjudged } else { ..w, tss: 0, sessions: 1, four: Unjudged }),
				empty6: "",
				empty7: "",
			},
			{ name: "long history", zones: zw, ramp: rw, empty6: "", empty7: "" },
			{ name: "strapless", zones: List.map(zw, |w| { ..nothing(w), secs: 5400, no_hr_s: 5400 }), ramp: rw, empty6: Zones.no_hr_empty(12 * 5400), empty7: "" },
			{ name: "strapped every other week", zones: List.map_with_index(zw, |w, i| if (i % 2 == 0) { ..nothing(w), secs: 5400, no_hr_s: 5400 } else { ..w, secs: 2 * Zones.split_s(w), no_hr_s: Zones.split_s(w) }), ramp: rw, empty6: "", empty7: "" },
			{ name: "unjudged", zones: List.map(zw, |w| { ..nothing(w), secs: 5400, unjudged_s: 5400 }), ramp: rw, empty6: Zones.unjudged_empty(12 * 5400, [], Bool.False), empty7: "" },
			{ name: "unjudged every other week", zones: List.map_with_index(zw, |w, i| if (i % 2 == 0) { ..nothing(w), secs: 7200, unjudged_s: 5400, lift_s: 1800 } else { ..w, secs: 2 * Zones.split_s(w), unjudged_s: Zones.split_s(w) }), ramp: rw, empty6: "", empty7: "" },
		]
	}

	weeks_fixtures : U8 -> List(Fixture)
	weeks_fixtures = |view|
		List.join(
			List.map(
				weeks_shapes,
				|s| List.map(
					GateKit.sizes,
					|sz| {
						base = { ..GateKit.athlete_model(GateKit.first_athlete, sz), data: GateKit.board_series(0), days: GateKit.series_days }
						{ name: "${s.name} ${if (view == 6) "zones" else "load"} at ${GateKit.size_name(sz)}", model: { ..base, view, weeks: { ..base.weeks, zones: s.zones, ramp: s.ramp, hr_zones: GateWeeks.hr_zones_of(0) } }, empty: if (view == 6) s.empty6 else s.empty7 }
					},
				),
			),
		)

	# ── the power tab ───────────────────────────────────────────────────────
	# each shape's curve on the gate's ranges (GateCurve.curve_model): a new
	# athlete with bests to 5 minutes, none before and no threshold yet; a
	# cyclist whose watts are all estimated, a rower's rides with heart rate
	# and no power meter, an easy swimmer whose 47 recorded swims never hold
	# five minutes without a rest, and a gym-goer who trains no sport the
	# view reads, on no curve, none with a curve, each saying so; a phone
	# runner's, a rower's and a swimmer's pace; a rower's power; bests the
	# same in both windows; a break that left this window empty; a long
	# history's test-due curve; a beginner whose every ride behind both
	# windows' bests was easy, with her steady rides' power per heartbeat up
	# against the window before; a walker whose walks behind both windows'
	# bests were easy where heart rate could tell, many of them strapless;
	# and a beginner whose runs moved onto a treadmill: her treadmill curve,
	# and her road curve with no best in its window, which names the
	# treadmill runs' chip
	power_shapes : List({ name : Str, a : GateKit.Athlete, key : Str, days : I64, edit : Ui.Model -> Ui.Model })
	power_shapes = {
		keep = |m| m
		none = { value: 0.0, kind: "none", date: "none" }
		ride = |name| { name, units: Metric, sports: [{ sport: "Ride", sessions: 100 }] }
		runner = |name| { name, units: Metric, sports: [{ sport: "Run", sessions: 42 }] }
		run_keys = { power: [], pace: ["pace:Run"], settings: [{ key: "pace:Run", settings: ["outdoor", "treadmill"], latest: "treadmill" }] }
		ride_keys = { power: ["Ride", "Rowing"], pace: ["pace:Rowing"], settings: [{ key: "Ride", settings: ["outdoor", "indoor"], latest: "indoor" }, { key: "Rowing", settings: ["erg", "water"], latest: "water" }] }
		# the engine's answer for her treadmill curve: eight easy runs this
		# window, split by heart rate, and none in the window before
		treadmill_effort = "{\"data\":{\"bests_effort\":{\"before\":{\"hard\":0,\"sessions\":0,\"unsplit\":0},\"now\":{\"hard\":0,\"sessions\":8,\"unsplit\":0}},\"bests_reading\":\"compare\"}}"
		[
			{ name: "new", a: ride("new"), key: "Ride", days: 90, edit: |m| { ..m, curve: { ..m.curve, prs: List.map(m.curve.prs, |pr| if (pr.secs <= 300) pr else { ..pr, w: 0 }), pts: List.keep_if(m.curve.pts, |p| p.dur_s <= 300), prev: [], info: { ..m.curve.info, thr: 0.0, test: none, from_test: Bool.False, fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 1.0, ok: Bool.True } } } } },
			{ name: "no power meter", a: ride("no power meter"), key: "Ride", days: 90, edit: |m| { ..m, curve: { ..m.curve, est_power: ["Ride"], prs: List.map(m.curve.prs, |pr| { ..pr, w: 0 }), pts: [], prev: [] } } },
			{ name: "rower rides", a: ride("rower rides"), key: "Ride", days: 90, edit: |m| { ..m, curve: { ..m.curve, prs: List.map(m.curve.prs, |pr| { ..pr, w: 0 }), pts: [], prev: [] } } },
			{ name: "phone-only runner", a: { name: "phone-only runner", units: Metric, sports: [{ sport: "Run", sessions: 180 }] }, key: "pace:Run", days: 90, edit: keep },
			{ name: "rower", a: { name: "rower", units: Metric, sports: [{ sport: "Rowing", sessions: 200 }] }, key: "Rowing", days: 60, edit: keep },
			{ name: "rower pace", a: { name: "rower pace", units: Imperial, sports: [{ sport: "Rowing", sessions: 200 }] }, key: "pace:Rowing", days: 30, edit: keep },
			{ name: "swimmer", a: { name: "swimmer", units: Metric, sports: [{ sport: "Swim", sessions: 90 }] }, key: "pace:Swim", days: 90, edit: keep },
			{ name: "easy swimmer", a: { name: "easy swimmer", units: Metric, sports: [{ sport: "Swim", sessions: 47 }] }, key: "pace:Swim", days: 90, edit: |m| { ..m, curve: { ..m.curve, prs: List.map(m.curve.prs, |pr| { ..pr, w: 0 }), pts: [], prev: [], unbested: 47 } } },
			{ name: "gym only", a: { name: "gym only", units: Metric, sports: [{ sport: "WeightTraining", sessions: 65 }] }, key: Db.no_curve, days: 90, edit: |m| { ..m, curve: { ..m.curve, keys: { power: [], pace: [], settings: [] }, prs: List.map(m.curve.prs, |pr| { ..pr, w: 0 }), pts: [], prev: [] } } },
			{ name: "flat", a: ride("flat"), key: "Ride", days: 90, edit: |m| { ..m, curve: { ..m.curve, pts: List.map(m.curve.prs, |pr| { dur_s: pr.secs, watts: I64.to_f64(pr.w) }), prev: List.map(m.curve.prs, |pr| { dur_s: pr.secs, watts: I64.to_f64(pr.w) }) } } },
			{ name: "long break", a: ride("long break"), key: "Ride", days: 30, edit: |m| { ..m, curve: { ..m.curve, pts: [] } } },
			{ name: "long history", a: { name: "long history", units: Metric, sports: [{ sport: "Ride", sessions: 420 }, { sport: "Run", sessions: 300 }, { sport: "Rowing", sessions: 120 }] }, key: "Ride", days: 60, edit: keep },
			{ name: "beginner", a: ride("beginner"), key: "Ride", days: 90, edit: |m| { ..m, curve: { ..m.curve, info: { ..m.curve.info, thr: 0.0, test: none, from_test: Bool.False, eff: { known: Bool.True, delta_pct: 6.2, name: "indoor cycling", lens: "power", reason: "" }, bests: "easy" } } } },
			{ name: "walker", a: { name: "walker", units: Metric, sports: [{ sport: "Walk", sessions: 104 }, { sport: "Hike", sessions: 13 }] }, key: "pace:Walk", days: 90, edit: |m| { ..m, curve: { ..m.curve, info: { ..m.curve.info, thr: 0.0, test: none, from_test: Bool.False, bests: "easy_untold", easy_only: Bool.True } } } },
			{ name: "indoor runner treadmill", a: runner("indoor runner treadmill"), key: "pace:Run@treadmill", days: 30, edit: |m| { ..m, curve: { ..m.curve, keys: run_keys, prev: [], info: { ..m.curve.info, eff: { known: Bool.True, delta_pct: 4.1, name: "indoor running", lens: "speed", reason: "" }, bests: (Db.parse_fit(treadmill_effort, Bool.True)).bests } } } },
			{ name: "indoor runner road", a: runner("indoor runner road"), key: "pace:Run@outdoor", days: 30, edit: |m| { ..m, curve: { ..m.curve, keys: run_keys, pts: [], info: { ..m.curve.info, thr: 0.0, test: none, from_test: Bool.False, other_place: 8 } } } },
			{ name: "cyclist indoors", a: { name: "cyclist indoors", units: Metric, sports: [{ sport: "Ride", sessions: 150 }, { sport: "Rowing", sessions: 40 }] }, key: "Ride@indoor", days: 90, edit: |m| { ..m, curve: { ..m.curve, keys: ride_keys } } },
			{ name: "rower on the water", a: { name: "rower on the water", units: Metric, sports: [{ sport: "Ride", sessions: 150 }, { sport: "Rowing", sessions: 40 }] }, key: "Rowing@water", days: 60, edit: |m| { ..m, curve: { ..m.curve, keys: ride_keys } } },
		]
	}

	# the line a power fixture with no curve on record must write, "" where
	# it draws one
	power_fixtures : List(Fixture)
	power_fixtures =
		List.join(
			List.map(
				power_shapes,
				|s| List.map(
					GateKit.sizes,
					|sz| {
						m = (s.edit)(GateCurve.curve_model({ ..GateKit.athlete_model(s.a, sz), data: GateKit.board_series(0), days: GateKit.series_days }, s.a, s.key, s.days))
						{ name: "${s.name} power ${s.key} at ${GateKit.size_name(sz)}", model: m, empty: if (Curve.has_records(m)) "" else Curve.none_text(m) }
					},
				),
			),
		)

	# ── the session trace ───────────────────────────────────────────────────
	# every session of each shape zoomed, with a ghost and heart rate on
	# beside power or pace (GateTrace.trace_model), so the toggles, the key and
	# the heart-rate axis are judged over every shape. A heart-rate session,
	# lifting among them, offers no heart-rate layer and draws none, and a
	# lifting session's sets stand in a column beside its trace. Each
	# session carries the work share its shape stores for it (trace_work),
	# told or with the engine's reason it is not, and none for a sport the
	# reader does not read.
	trace_fixtures : List(Fixture)
	trace_fixtures =
		List.join(
			List.map(
				shapes,
				|s| {
					a = athlete_of(s)
					List.join(
						List.map(
							GateKit.sizes,
							|sz| List.map_with_index(
								a.sports,
								|sp, sel| {
									m = GateTrace.trace_model(GateKit.athlete_model(a, sz), a, sel, 1)
									id = (List.get(m.trace.ids, sel)).map_ok(|e| e.id) ?? 0
									{ name: "${s.name} trace ${sp.sport} at ${GateKit.size_name(sz)}", model: { ..m, works: List.map(trace_work(s, sp.sport), |w| { ..w, id }) }, empty: "" }
								},
							),
						),
					)
				},
			),
		)

	# ── the health tab ──────────────────────────────────────────────────────
	# `stride doctor --json` as each fake athlete's database answered it
	# (its verdict, areas and markers), read through the window's own
	# parser: every shape tools/fake-athletes.sh builds, a history with no
	# activity, an athlete with every area sound, every threshold set and
	# every marker measured, and one whose durability marker doctor could
	# not read, with its reason. Each is laid out at the top of its lists
	# and scrolled one block down in each, and the tab is laid out too
	# before doctor's answer lands and when it could not be read.
	health_answers : List({ name : Str, json : Str, empty : Str })
	health_answers = [
		{ name: "beginner", json: doctor_beginner, empty: "" },
		{ name: "indoor-runner", json: doctor_indoor_runner, empty: "" },
		{ name: "new", json: doctor_new, empty: "" },
		{ name: "awaiting streams", json: doctor_awaiting, empty: "" },
		{ name: "nopower", json: doctor_nopower, empty: "" },
		{ name: "phone-runner", json: doctor_phone_runner, empty: "" },
		{ name: "easy-swimmer", json: doctor_easy_swimmer, empty: "" },
		{ name: "strength-only", json: doctor_strength_only, empty: "" },
		{ name: "rower", json: doctor_rower, empty: "" },
		{ name: "flat", json: doctor_flat, empty: "" },
		{ name: "gaps", json: doctor_gaps, empty: "" },
		{ name: "walker", json: doctor_walker, empty: "" },
		{ name: "easy-hr", json: doctor_easy_hr, empty: "" },
		{ name: "rich", json: doctor_rich, empty: "" },
		{ name: "swimmer", json: doctor_swimmer, empty: "" },
		{ name: "midblock", json: doctor_midblock, empty: "" },
		{ name: "two-signal", json: doctor_two_signal, empty: "" },
		{ name: "ramp-low", json: doctor_ramp_low, empty: "" },
		{ name: "ramp-high", json: doctor_ramp_high, empty: "" },
		{ name: "odd-sports", json: doctor_odd_sports, empty: "" },
		{ name: "lifter", json: doctor_lifter, empty: "" },
		{ name: "empty history", json: doctor_empty, empty: "no activities yet" },
		{ name: "everything set", json: doctor_set, empty: "" },
		{ name: "durability absent", json: doctor_durability_absent, empty: "" },
		{ name: "told efforts", json: doctor_told, empty: "" },
	]

	health_fixtures : List(Fixture)
	health_fixtures = {
		at = |name, sz, health, off, empty| { name: "${name} health at ${GateKit.size_name(sz)}", model: { ..GateKit.athlete_model(GateKit.first_athlete, sz), view: 14, health: { ..StateHealth.initial, read: health, off } }, empty }
		top = { thr: 0, easy: 0 }
		List.join(
			List.map(
				GateKit.sizes,
				|sz| List.concat(
					List.join(List.map(health_answers, |s| [at(s.name, sz, Db.parse_health(s.json), top, s.empty), at("${s.name} scrolled", sz, Db.parse_health(s.json), { thr: 1, easy: 1 }, "")])),
					[at("waiting", sz, Unasked, top, Health.waiting_text), at("unread", sz, Unread("database is locked"), top, Health.unread_text("database is locked"))],
				),
			),
		)
	}

	# ── the settings view ───────────────────────────────────────────────────
	# Every setting stored, a per-sport zone among them, with Strava connected
	# and doctor's answer for the long history; nothing stored, with Strava
	# not connected and doctor's answer not in yet; a refused age, units
	# changed this minute, an agent on its way and a timezone being typed,
	# the age row selected; doctor unreadable; and every list scrolled to its
	# end. Each at every size, the narrow windows beside the coach panel
	# among them.
	settings_full : List({ key : Str, value : Str })
	settings_full = [
		{ key: "age", value: "41" },
		{ key: "coach_agent", value: "claude" },
		{ key: "coach_panel", value: "on" },
		{ key: "coach_resume", value: "off" },
		{ key: "hr_z1_max", value: "152" },
		{ key: "hr_z2_max", value: "159" },
		{ key: "hr_z2_max_ride", value: "150" },
		{ key: "hr_z3_max", value: "168" },
		{ key: "hr_z4_max", value: "177" },
		{ key: "last_sync_epoch", value: "1763100000" },
		{ key: "strava_limit_day", value: "1000" },
		{ key: "strava_reads_day", value: "2026-11-14" },
		{ key: "strava_reads_today", value: "12" },
		{ key: "strength_log_weight", value: "total" },
		{ key: "timezone", value: "America/Argentina/Buenos_Aires" },
		{ key: "trace_layers", value: "blocks,heart_rate" },
		{ key: "units", value: "imperial" },
		{ key: "weather_lat", value: "41.88" },
		{ key: "weather_lon", value: "-87.63" },
		{ key: "weather_place", value: "Chicago" },
	]

	settings_fixtures : List(Fixture)
	settings_fixtures = {
		full = { values: settings_full, connected: Bool.True, utc_day: "2026-11-14", read: Bool.True }
		at = |name, sz, settings, health, ui| {
			base = GateKit.athlete_model(GateKit.first_athlete, sz)
			{ name: "${name} settings at ${GateKit.size_name(sz)}", model: { ..base, view: Settings.view, now_secs: 1763103600, settings: { ..base.settings, stored: settings, ui: ui(base.tick) }, health: { ..base.health, read: health } }, empty: "" }
		}
		plain = |_tick| StateSettings.no_set_ui
		edited = |tick| { ..StateSettings.no_set_ui, sel: "age", edit: Typing({ key: "timezone", text: "America/New_Yo" }), outcomes: [{ key: "age", tried: "210", state: Refused("age takes whole years from 1 to 120 — got '210'") }, { key: "units", tried: "imperial", state: Saved({ was: "metric", now: "imperial", at: tick }) }, { key: "coach_agent", tried: "codex", state: Saving }] }
		down = |_tick| { ..StateSettings.no_set_ui, sel: "strava", off: 99, off2: 99 }
		List.join(
			List.map(
				GateKit.sizes,
				|sz| [
					at("everything stored", sz, full, Db.parse_health(doctor_rich), plain),
					at("nothing stored", sz, Db.no_settings, Unasked, plain),
					at("edited", sz, full, Db.parse_health(doctor_beginner), edited),
					at("doctor unread", sz, full, Unread("database is locked"), plain),
					at("scrolled to the end", sz, full, Db.parse_health(doctor_new), down),
				],
			),
		)
	}

	# whether any nav pill carries the health tab's gold dot
	dotted : Ui.Model -> Bool
	dotted = |m|
		match Chrome.health_dot(m) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}

	# ── the views and the checks ────────────────────────────────────────────
	scene_of : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene_of = |m, face|
		if (m.view == 14) Health.scene(m, face)
		else if (m.view == 4) Plan.scene(m, face)
		else if (m.view == Settings.view) Settings.scene(m, face)
		else if (m.view == 0) Board.scene(m, face)
		else if (m.view == 1) Curve.scene(m, face)
		else if (m.view == 2) Trace.scene(m, face)
		else if (m.view == 6) Zones.scene(m, face)
		else if (m.view == 7) Ramp.scene(m, face)
		else if (m.view == 8) Career.scene(m, face)
		else Strength.scene(m, face)

	owned_of : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned_of = |m, face|
		if (m.view == 14) Health.owned(m, face)
		else if (m.view == 4) Plan.owned(m, face)
		else if (m.view == Settings.view) Settings.owned(m, face)
		else if (m.view == 0) Board.owned(m, face)
		else if (m.view == 1) Curve.owned(m, face)
		else if (m.view == 2) Trace.owned(m, face)
		else if (m.view == 6) Zones.owned(m, face)
		else if (m.view == 7) Ramp.owned(m, face)
		else if (m.view == 8) Career.owned(m, face)
		else Strength.owned(m, face)

	marks_of : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks_of = |m, face|
		if (m.view == 14) Health.marks(m, face)
		else if (m.view == 4) Plan.marks(m)
		else if (m.view == Settings.view) Settings.marks(m, face)
		else if (m.view == 0) Board.marks(m)
		else if (m.view == 1) Curve.marks(m, face)
		else if (m.view == 2) Trace.marks(m, face)
		else if (m.view == 6) Zones.marks(m, face)
		else if (m.view == 7) Ramp.marks(m, face)
		else if (m.view == 8) Career.marks(m, face)
		else Strength.marks(m, face)

	fixtures : List(Fixture)
	fixtures = List.join([career_fixtures, board_fixtures, lifts_fixtures, weeks_fixtures(6), weeks_fixtures(7), power_fixtures, trace_fixtures, health_fixtures, settings_fixtures])

	# every shape, and the plan's: a week repeats its dates on purpose and is
	# laid out by GateDays, so only the rules on words read it here
	worded : List(Fixture)
	worded = List.concat(fixtures, plan_fixtures)

	# the plan's steps owed the engine: a forecast that could not be read
	# and a week not yet analyzed, with Strava not connected, so a coach
	# agent's words stand for the step
	plan_fixtures : List(Fixture)
	plan_fixtures = {
		read = List.keep_if(GateDays.plan_models, |e| Str.contains(e.name, "forecast could not be read"))
		unscored = |m| { ..m, plan: { ..m.plan, week_tss: { ..m.plan.week_tss, analyzed: Bool.False } } }
		List.join(List.map(read, |e| [{ name: e.name, model: e.model, empty: "" }, { name: "${e.name}, its week not analyzed", model: unscored(e.model), empty: "" }]))
	}

	has_digit : Str -> Bool
	has_digit = |s| List.any(Str.to_utf8(s), |b| b >= '0' and b <= '9')

	right : Labels.Placed(Scene.Item) -> F32
	right = |p| p.box.x + p.box.w

	centre : Labels.Placed(Scene.Item) -> F32
	centre = |p| p.box.x + p.box.w / 2.0

	# An axis is a column of four or more one-word numbers of one size
	# sharing a left or a right edge, one per row: its tick labels. Each
	# must differ from every other, or two gridlines claim one value. A
	# stack of three is line-end values, which may meet: the form board's
	# fitness and fatigue ends read alike wherever the two lines do.
	axis_repeats : List(Labels.Placed(Scene.Item)) -> List(Str)
	axis_repeats = |placed| {
		nums = List.keep_if(placed, |p| has_digit(p.item.text) and !(Str.contains(p.item.text, " ")))
		on = |edge| |p| {
			col = List.keep_if(nums, |o| (edge(o) - edge(p)).abs() < 0.5 and o.item.size == p.item.size)
			List.len(col) >= 4 and List.count_if(col, |o| o.item.text == p.item.text) > 1
		}
		left = |p| p.box.x
		repeats = List.keep_if(nums, |p| on(left)(p) or on(right)(p))
		List.fold(repeats, [], |acc, p| if (List.contains(acc, "an axis repeats '${p.item.text}'")) acc else List.append(acc, "an axis repeats '${p.item.text}'"))
	}

	# A value written twice over one point: two equal numbers a chart states
	# at its points, centred on one x within a dot's reach above and below
	# it. Chart states every value it labels at value_size in the data face
	# (Chart.value_item); a table's rows, such as a lifting session's sets
	# beside its trace, are other text, and two rows may rightly read alike.
	twice_at_a_point : List(Labels.Placed(Scene.Item)) -> List(Str)
	twice_at_a_point = |placed| {
		nums = List.keep_if(placed, |p| has_digit(p.item.text) and stated(p.item))
		List.join(
			List.map_with_index(
				nums,
				|p, i| List.keep_oks(
					List.drop_first(nums, i + 1),
					|o| if (o.item.text == p.item.text and (centre(o) - centre(p)).abs() < 1.0 and (o.box.y - p.box.y).abs() < 120.0) Ok("'${p.item.text}' is written twice over the point at x ${Db.fmt_i(centre(p))}") else Err(Elsewhere),
				),
			),
		)
	}

	# text in the face and size a chart states a value in
	stated : Scene.Item -> Bool
	stated = |it| it.size == Theme.value_size and it.face == Data

	# a word that is a float's NaN or infinity, a sign, a unit or a percent
	# after it included, and not a word that merely begins with the letters
	not_a_number : Str -> Bool
	not_a_number = |word| {
		w = Str.trim_start(Str.drop_prefix(Str.drop_prefix(word, "-"), "+"))
		low = Str.with_ascii_lowercased(w)
		rest =
			if (Str.starts_with(low, "infinity")) Ok(Str.drop_first_bytes(w, 8) ?? "")
			else if (Str.starts_with(low, "inf") or Str.starts_with(low, "nan")) Ok(Str.drop_first_bytes(w, 3) ?? "")
			else Err(Word)
		match rest {
			Ok(r) =>
				match List.first(Str.to_utf8(r)) {
					Ok(b) => !(b >= 'a' and b <= 'z')
					Err(_) => Bool.True
				}
			Err(_) => Bool.False
		}
	}

	words : Str -> List(Str)
	words = |s| List.keep_if(Str.split_on(s, " "), |w| w != "")

	non_numbers : List(Labels.Placed(Scene.Item)) -> List(Str)
	non_numbers = |placed| List.keep_oks(placed, |p| if (List.any(words(p.item.text), not_a_number)) Ok("'${p.item.text}' prints a number that is not one") else Err(Fine))

	# a percentage a view with nothing to measure has no business showing
	measured_looking : Str -> Bool
	measured_looking = |w| {
		t = Str.trim(Str.replace_each(Str.replace_each(Str.replace_each(w, "(", ""), ")", ""), ",", ""))
		t == "0%" or t == "100%"
	}

	# the line an empty view writes, read across the placed texts in their
	# order so a line a narrow window wraps reads whole
	empty_words : Str, List(Labels.Placed(Scene.Item)) -> List(Str)
	empty_words = |want, placed|
		if want == "" {
			[]
		} else {
			texts = List.map(placed, |p| p.item.text)
			List.concat(
				if (Str.contains(Str.join_with(texts, " "), want)) [] else ["the view has nothing to draw and does not say '${want}'"],
				List.keep_oks(texts, |t| if (List.any(words(t), measured_looking)) Ok("the view has nothing to draw and shows '${t}'") else Err(Fine)),
			)
		}

	# every shape property of one fixture's scene. The lifts tab is a list
	# whose cells repeat by right (two lifts at one weight, a set done
	# twice), and the form board writes each line's end value beside the
	# others at one x, so neither is held to the axis and point rules; the
	# career view's strip legend is a list too, whose counts and shares
	# repeat where two sports hold as many sessions, so its texts are not
	# held to the axis rule
	shape_judge : Scene.Measure -> (Fixture -> List(Str))
	shape_judge = |face| |f| shape_rules(face, f, scene_of(f.model, face))

	shape_rules : Scene.Measure, Fixture, List(Labels.Placed(Scene.Item)) -> List(Str)
	shape_rules = |face, f, placed| {
		# the lifts tab, the health tab and the settings view draw no plot, so
		# no point to judge
		charted = f.model.view != 9 and f.model.view != 14 and f.model.view != Settings.view
		legend = if (f.model.view == 8) GateCareer.strip_band(f.model, face) else []
		axes = List.keep_if(placed, |p| !(List.any(legend, |l| Labels.same(l.box, p.box) and l.item.text == p.item.text)))
		List.join([if (charted) axis_repeats(axes) else [], if (charted and f.model.view != 0) twice_at_a_point(placed) else [], non_numbers(placed), empty_words(f.empty, placed)])
	}

	# One pass over the fixtures in a face: each laid out once, its scene and
	# marks handed to every judge that reads them. The label gate (labels:
	# the brand face only) reads the view's own texts and the chrome's, the
	# shape rules its scene, and the shared look (GateLook) its scene and
	# marks for the views it holds, all its rules or its rules on text.
	Pass : { labels : List(Str), shape : List(Str), look : List(Str) }

	one_pass : Scene.Measure, Bool, (Fixture -> Bool), List(Fixture) -> Pass
	one_pass = |face, labelled, looked, fs|
		List.fold(
			fs,
			{ labels: [], shape: [], look: [] },
			|acc, f| {
				placed = scene_of(f.model, face)
				held = List.contains(GateLook.held, f.model.view) and looked(f)
				texts = List.contains(GateLook.text_held, f.model.view) and looked(f)
				marks = if (labelled or held or texts) marks_of(f.model, face) else []
				named = |es| List.map(es, |e| "${f.name}: ${e}")
				{
					labels: if (labelled) List.concat(acc.labels, named(GateKit.judge(List.concat(Scene.owned(Chrome.placed(f.model, face)), Scene.owned(placed)), marks))) else acc.labels,
					shape: List.concat(acc.shape, named(shape_rules(face, f, placed))),
					look: if (held) List.concat(acc.look, named(GateLook.judge_parts(f.model.win.w, f.model.view, placed, marks))) else if (texts) List.concat(acc.look, named(GateLook.judge_text(f.model.win.w, f.model.view, placed, marks))) else acc.look,
				}
			},
		)

	failures : (Fixture -> List(Str)), List(Fixture) -> List(Str)
	failures = |rule, fs| List.join(List.map(fs, |f| List.map(rule(f), |e| "${f.name}: ${e}")))
}

# every month string the fixtures count back to is a real month, the
# as-of month last
expect Shapes.months_back(3) == ["2026-09", "2026-10", "2026-11"] and List.first(Shapes.months_back(23)) == Ok("2025-01")

# the checks catch what they name: a column of one repeated tick, one value
# twice over a point, NaN and infinity in any spelling, and a percentage on
# an empty view; plain words that begin with the same letters pass, and so
# do two table rows that read alike, which no chart states at a point
expect {
	at = |t, x, y, size| { box: { x, y, w: 30.0, h: 12.0 }, region: { x: 0.0, y: 0.0, w: 999.0, h: 999.0 }, item: Scene.data(t, size, Theme.ink) }
	axis = [at("77W", 10.0, 10.0, 10.0), at("77W", 10.0, 40.0, 10.0), at("77W", 10.0, 70.0, 10.0), at("77W", 10.0, 100.0, 10.0)]
	fine = [at("70W", 10.0, 10.0, 10.0), at("80W", 10.0, 40.0, 10.0), at("90W", 10.0, 70.0, 10.0), at("100W", 10.0, 100.0, 10.0), at("50.0", 300.0, 10.0, 12.0), at("50.0", 300.0, 25.0, 12.0), at("0.0", 300.0, 40.0, 12.0)]
	!(List.is_empty(Shapes.axis_repeats(axis)))
		and List.is_empty(Shapes.axis_repeats(fine))
		and !(List.is_empty(Shapes.twice_at_a_point([at("77W", 50.0, 10.0, Theme.value_size), at("77W", 50.0, 60.0, Theme.value_size)])))
		and List.is_empty(Shapes.twice_at_a_point([at("77W", 50.0, 10.0, Theme.value_size), at("77W", 300.0, 60.0, Theme.value_size)]))
		and List.is_empty(Shapes.twice_at_a_point([at("Jerk  1x8", 50.0, 10.0, 11.0), at("Jerk  1x8", 50.0, 26.0, 11.0)]))
		and List.all(["NaN", "nan", "-inf", "infW", "NaN%", "Infinity"], Shapes.not_a_number)
		and !(List.any(["info", "Nancy", "inflate", "nano"], Shapes.not_a_number))
		and Shapes.measured_looking("0%") and Shapes.measured_looking("(100%)") and !(Shapes.measured_looking("10%"))
}

# the fixtures hold the shapes the gate exists for: a page with one
# threshold month, a flat page, a page with a six-month break, pages with
# no trend at all, lifts logged on one day each, and weeks with nothing
expect {
	page = |name, fam| List.any(Shapes.career_fixtures, |f| Str.starts_with(f.name, "${name} career ${fam}"))
	page("no power meter", "Ride power") and page("flat", "Ride power") and page("long break", "Run pace") and page("easy swimmer", "Swim none") and page("heart-rate gym-goer", "Elliptical none")
		and List.any(Shapes.lifts_fixtures, |f| Str.starts_with(f.name, "no power meter lifts"))
		and List.any(Shapes.weeks_fixtures(6), |f| Str.starts_with(f.name, "long break zones"))
}

# the long history's swims (the rich fake athlete's: steady, no laps, no
# heart rate) derive no threshold pace, and its swimming page says they go
# unscored and what sets one, at every size
expect {
	fs = List.keep_if(Shapes.career_fixtures, |f| Str.starts_with(f.name, "long history career Swim"))
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f|
				match List.get(f.model.career.spines, f.model.career.spine_idx) {
					Ok(cur) => Str.contains(Career.strip_note(Metric, cur, ""), "unrated swims without heart rate go unscored") and Str.contains(Career.strip_note(Metric, cur, ""), "CSS test")
					Err(_) => Bool.False
				},
		)
}

# Beside a coach agent no text the window draws names a stride command,
# over every shape: each step reads in the coach's words (core Say).
expect Shapes.failures(|f| List.keep_oks(Shapes.owned_of({ ..f.model, coach: { ..f.model.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } } }, GateKit.measure), |o| if (Say.names_command(o.key)) Ok("${o.key} names a stride command beside a coach") else Err(Clean)), Shapes.worded) == []

# A failed projection is among the shapes on a Full view and beside the
# coach panel, and its key draws the coach's words beside a coach agent and
# the terminal step without one: always on a Full view, and beside the
# panel unless it gives way with the notes past the first.
expect {
	failed = Shapes.failed_projection_fixtures
	coached = |m| { ..m, coach: { ..m.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } } }
	draws = |m, t| List.any(Shapes.owned_of(m, GateKit.measure), |o| GateKit.opens(o.key, t)) or (!(Theme.full(m.win.w)) and GateBoard.dropped_note(m, Key))
	List.any(failed, |f| Theme.full(f.model.win.w))
		and List.any(failed, |f| GateKit.size_name({ w: f.model.win.w, h: f.model.win.h }) == Shapes.failed_projection_beside)
		and List.all(failed, |f| draws(coached(f.model), "the forecast could not be worked out - ask the coach why") and draws(f.model, "the forecast could not be worked out - in a terminal: stride project shows why"))
}

# One pass over every shape in the window's face: the label gate (no two
# texts overlap, none leaves its region or covers a shape but its own, the
# wording rule holds), the shape properties, and for the views GateLook
# holds the shared look.
expect {
	w = Shapes.one_pass(GateKit.measure, Bool.True, |_| Bool.True, Shapes.fixtures)
	fails = List.join([w.labels, w.shape, w.look])
	if List.is_empty(fails) {
		Bool.True
	} else {
		dbg List.take_first(fails, 40)
		Bool.False
	}
}

# One pass in the built-in face: the shape properties over every shape,
# and the shared look over the narrow sizes of the views it holds, where
# the built-in face's wider glyphs first run out of room.
expect {
	w = Shapes.one_pass(GateKit.builtin_measure, Bool.False, |f| Theme.narrow(f.model.win.w), List.map(Shapes.fixtures, |f| { ..f, model: GateKit.builtin_model(f.model) }))
	fails = List.concat(w.shape, w.look)
	if List.is_empty(fails) {
		Bool.True
	} else {
		dbg List.take_first(fails, 40)
		Bool.False
	}
}

# the new athlete's running week, whose one session scored no load, reads
# unscored under its date in the load mode at every size, never a 0
expect {
	fs = List.keep_if(Shapes.weeks_fixtures(7), |f| Str.starts_with(f.name, "new load"))
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f| {
				placed = Ramp.scene(f.model, GateKit.measure)
				under = |cx| List.map(List.keep_if(placed, |p| (p.box.x + p.box.w / 2.0 - cx).abs() < 0.5), |p| p.item.text)
				List.all(List.take_last(Ramp.bars(f.model), 1), |b| List.contains(under(b.cx), "unscored") and !(List.contains(under(b.cx), "0")))
			},
		)
}

# the lifts tab writes the open lift's e1RM or why it has none: opened in
# turn, a lift whose every set ran past the ceiling says so, a lift only
# held says so, and neither shows a number
expect {
	fs = List.keep_if(Shapes.lifts_fixtures, |f| Str.starts_with(f.name, "high reps lifts"))
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f| List.all(
				f.model.lifts.strength.lifts,
				|l| {
					m = { ..f.model, lifts: { ..f.model.lifts, open: l.exercise } }
					texts = List.map((LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))).lines, |x| x.text)
					want = if (l.exercise == "Farmer Hold") "none: holds only" else "none: every set over 12 reps"
					List.any(texts, |t| Str.starts_with(want, t) and Str.count_utf8_bytes(t) >= 4) or List.any(texts, |t| Str.contains(t, " more below"))
				},
			),
		)
}

# on every shape's career pages the composition strip spans the plots'
# width and its legend sits under it, every entry clear of the others and
# inside the strip's card, in both faces; the no power meter shape's
# rowing, a narrow segment, is named in the legend, by itself or among the
# sports its `other` item lists
expect {
	rowing = |f| List.any(GateCareer.strip_band(f.model, GateKit.measure), |p| p.item.text == "rowing" or (Str.starts_with(p.item.text, "other (") and Str.contains(p.item.text, "rowing")))
	List.all(Shapes.career_fixtures, |f| GateCareer.strip_lined(f.model, GateKit.measure) and GateCareer.strip_lined(f.model, GateKit.builtin_measure))
		and List.all(Shapes.career_fixtures, |f| GateCareer.legend_failures(f.model, GateKit.measure) == [] and GateCareer.legend_failures(f.model, GateKit.builtin_measure) == [])
		and List.all(List.keep_if(Shapes.career_fixtures, |f| Str.starts_with(f.name, "no power meter career")), rowing)
}

# On the power tab, the new athlete's curve draws no threshold level and
# says what sets one, its start at least on a Narrow view, whose table card
# may cut the rest; a cyclist whose watts are all estimated says so; every
# shape with a curve on record writes a headline over it, and in a window
# of its own, not beside the coach, a line on what would lift it.
expect {
	fs = List.keep_if(Shapes.power_fixtures, |f| f.model.view == 1)
	words = |f| Str.join_with(List.map(Curve.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	new = List.keep_if(fs, |f| Str.starts_with(f.name, "new power"))
	est = List.keep_if(fs, |f| Str.starts_with(f.name, "no power meter power"))
	drawn = List.keep_if(fs, |f| Curve.has_records(f.model))
	!(List.is_empty(new)) and !(List.is_empty(est)) and List.len(drawn) > List.len(new)
		and List.all(new, |f| (Curve.story(f.model, GateKit.measure)).thr == Err(NoThreshold) and (Curve.story(f.model, GateKit.measure)).said.status == "No FTP yet" and List.contains((Curve.story(f.model, GateKit.measure)).said.bullets, "Ride 20 minutes hard twice within 60 days to set one."))
		and List.all(est, |f| Str.contains(words(f), "estimated power only (no power meter)"))
		and List.all(drawn, |f| !(List.is_empty((Curve.story(f.model, GateKit.measure)).head)))
		and List.all(List.keep_if(drawn, |f| !(GateKit.beside(f.model.win))), |f| !(List.is_empty((Curve.story(f.model, GateKit.measure)).advice)) or !(List.is_empty((Curve.story({ ..f.model, curve: { ..f.model.curve, bests_off: Curve.bests_last(f.model, GateKit.measure) } }, GateKit.measure)).advice)))
}

# A beginner whose runs moved onto a treadmill, every one of them easy by
# her heart rate and none in the window before: her treadmill card reads
# her bests as easy efforts at every size it has room for the advice, and
# never asks for harder efforts.
expect {
	fs = List.keep_if(Shapes.power_fixtures, |f| Str.starts_with(f.name, "indoor runner treadmill power") and f.model.view == 1)
	advice = |f| Str.join_with(List.map((Curve.story(f.model, GateKit.measure)).advice, |a| a.text), " ")
	told = List.keep_if(fs, |f| !(Str.is_empty(advice(f))))
	!(List.is_empty(told))
		and List.all(told, |f| Str.contains("These bests come from easy runs: the curve shows the pace your easy runs hold at each duration, not a limit.", advice(f)))
}

# A beginner's easy rides read as easy efforts, with what her steady rides
# changed, never as a gain in her bests, at every size, a Narrow view's
# headline cut to its first three lines; no other shape's headline but
# the walker's, whose walks read as easy where heart rate could tell,
# reads its bests as easy efforts.
expect {
	fs = List.keep_if(Shapes.power_fixtures, |f| f.model.view == 1)
	head = |f| Str.join_with((Curve.story(f.model, GateKit.measure)).head, " ")
	easy = List.keep_if(fs, |f| Str.starts_with(f.name, "beginner power"))
	easy_head = "No ride behind these bests, in the last 90 days or the 90 before, was hard, so they are easy efforts, not your limits. On steady indoor cycling, your power per heartbeat is up 6% against the 90 days before."
	!(List.is_empty(easy))
		# a Narrow view (Theme.width) writes its first three lines, the last cut
		and List.all(easy, |f| head(f) == easy_head or (Theme.narrow(f.model.win.w) and Str.ends_with(head(f), "...") and Str.starts_with(easy_head, Str.drop_suffix(head(f), "..."))))
		and List.all(List.keep_if(fs, |f| !(Str.starts_with(f.name, "beginner power")) and !(Str.starts_with(f.name, "walker power"))), |f| !(Str.contains(head(f), "easy efforts")))
}

# every doctor answer the health fixtures hold reads through the window's
# own parser, so no fixture stands in for a payload the window would refuse
expect List.all(
	Shapes.health_answers,
	|s|
		match Db.parse_health(s.json) {
			Read(_) => Bool.True
			_ => Bool.False
		},
)

# On the health tab, on the widest window, the beginner's thresholds each
# say why none is set and what sets one, in doctor's words, beside the
# sport; the easy training list names its four markers, her work share
# among them; and her gold dot is on the health pill.
expect {
	widest = List.keep_if(Shapes.health_fixtures, |f| f.name == "beginner health at 2560x1440")
	words = |f| Str.join_with(List.map(Health.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	List.len(widest) == 1
		and List.all(
			widest,
			|f|
				match Db.spoken(Chrome.answers(f.model), f.model.health.read) {
					Read(d) => {
						absent = List.keep_if((Health.area_of(d, "THRESHOLDS")).items, |i| !(Str.is_empty(i.reason_code)))
						!(List.is_empty(absent))
							and List.all(absent, |i| Str.contains(words(f), i.label) and Str.contains(words(f), i.value) and Str.contains(words(f), i.evidence) and Str.contains(words(f), "next: ${i.next}"))
							and List.all(["WORK SHARE - running", "EFFICIENCY", "DURABILITY", "ZONE CHECK"], |l| Str.contains(words(f), l))
							and Shapes.dotted(f.model)
					}

					_ => Bool.False
				},
		)
}

# The health tab's answer for an athlete who told stride a run and an erg
# piece (ADR 0032), at the widest window: doctor names the two thresholds
# a told effort sets, and their items' evidence opens with doctor's told
# sentence.
expect {
	told = List.keep_if(Shapes.health_fixtures, |f| f.name == "told efforts health at 2560x1440")
	List.len(told) == 1
		and List.all(
			told,
			|f|
				match f.model.health.read {
					Read(d) => List.len(d.told) == 2 and List.len(List.keep_if((Health.area_of(d, "THRESHOLDS")).items, |i| Str.starts_with(i.evidence, "from what you told stride: "))) == 2
					_ => Bool.False
				},
		)
}

# On that answer, each threshold's sport and value read on the card
# scrolled to its block, since the card holds fewer than all of them.
expect {
	told = List.keep_if(Shapes.health_fixtures, |f| f.name == "told efforts health at 2560x1440")
	at = |f, k| Str.join_with(List.map(Health.scene({ ..f.model, health: { ..f.model.health, off: { ..f.model.health.off, thr: k } } }, GateKit.measure), |p| p.item.text), " ")
	items = |f|
		match f.model.health.read {
			Read(d) => (Health.area_of(d, "THRESHOLDS")).items
			_ => []
		}
	!(List.is_empty(told)) and List.all(told, |f| List.all(List.map_with_index(items(f), |i, k| { i, k }), |e| Str.contains(at(f, e.k), e.i.label) and Str.contains(at(f, e.k), e.i.value)))
}

# On that answer, a told threshold's evidence reads in doctor's words,
# whole or wrapped into lines that read it in order, on the card scrolled
# to its block.
expect {
	told = List.keep_if(Shapes.health_fixtures, |f| f.name == "told efforts health at 2560x1440")
	owned = |f, k| Health.owned({ ..f.model, health: { ..f.model.health, off: { ..f.model.health.off, thr: k } } }, GateKit.measure)
	items = |f|
		match f.model.health.read {
			Read(d) => (Health.area_of(d, "THRESHOLDS")).items
			_ => []
		}
	!(List.is_empty(told)) and List.all(told, |f| List.all(List.map_with_index(items(f), |i, k| { i, k }), |e| !(Str.starts_with(e.i.evidence, "from what you told stride: ")) or GateKit.writes(owned(f, e.k), e.i.evidence)))
}

# No other answer's thresholds say they were told.
expect List.all(List.keep_if(Shapes.health_fixtures, |f| !(Str.starts_with(f.name, "told efforts "))), |f| !(Str.contains(Str.join_with(List.map(Health.scene(f.model, GateKit.measure), |p| p.item.text), " "), "told stride")))

# The gold dot shows exactly while some area is not sound: an athlete
# with every area sound has none on any pill.
expect {
	set = List.keep_if(Shapes.health_fixtures, |f| Str.starts_with(f.name, "everything set health"))
	flagged = List.keep_if(Shapes.health_fixtures, |f| Db.health_flagged(f.model.health.read))
	!(List.is_empty(set)) and !(List.is_empty(flagged))
		and List.all(set, |f| !(Shapes.dotted(f.model)) and !(Db.health_flagged(f.model.health.read)))
		and List.all(flagged, |f| Shapes.dotted(f.model))
}

# a view narrower than Full (Theme.width), as every share beside the coach
# panel is, has one list: the checks as rows of one card, then the
# thresholds' card and the easy training's card, each under its heading;
# a Full view, every window of the views' own, stands the areas' tiles
# side by side over two cards
expect {
	rich = List.keep_if(Shapes.health_fixtures, |f| Str.starts_with(f.name, "rich health at"))
	narrow = List.keep_if(rich, |f| !(Health.wide(f.model.win.w)))
	wide = List.keep_if(rich, |f| Health.wide(f.model.win.w))
	parts = |f|
		match f.model.health.read {
			Read(d) => { cards: List.len(Health.cards(f.model, GateKit.measure, d)), lists: List.map(Health.lists(f.model, GateKit.measure, d), |l| List.len(l.blocks)) }
			_ => { cards: 0, lists: [] }
		}
	tops = |f| List.map(List.take_first(Health.boxes(f.model, GateKit.measure), 2), |b| b.key)
	!(List.is_empty(narrow)) and !(List.is_empty(wide)) and List.all(narrow, |f| GateKit.beside(f.model.win)) and List.all(wide, |f| !(GateKit.beside(f.model.win)))
		and List.all(narrow, |f| parts(f) == { cards: 0, lists: [5 + 2 + 4 + 4] })
		and List.all(List.keep_if(narrow, |f| f.model.health.off.thr == 0), |f| List.take_first(tops(f), 1) == ["the checks card"])
		and List.all(wide, |f| parts(f) == { cards: 5, lists: [4, 4] })
}

# The box rule (docs/viz.md, "Boxes") on the health tab: over every
# answer, at every size, at the top of its lists and scrolled, no tile or
# card sits inside another or overlaps one.
expect GateKit.failures(|m| Labels.nested(Health.boxes(m, GateKit.measure)), List.map(Shapes.health_fixtures, |f| { name: f.name, model: f.model })) == []

# A durability marker doctor could not measure says so and gives doctor's
# reason, never a drift of 0%.
expect {
	fs = List.keep_if(Shapes.health_fixtures, |f| f.name == "durability absent health at 2560x1440")
	words = |f| Str.join_with(List.map(Health.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	List.len(fs) == 1
		and List.all(
			fs,
			|f|
				match f.model.health.read {
					Read(d) => !(d.markers.durability.known) and !(Str.is_empty(d.markers.durability.reason)) and Str.contains(words(f), d.markers.durability.reason) and Str.contains(words(f), "not measured yet") and !(Str.contains(words(f), "heart-rate drift on"))
					_ => Bool.False
				},
		)
}

# The work share doctor reports reaches the health tab: the easy swimmer's
# leads her easy training list with its share and doctor's own sentence
# on how it grew; the walker's, whose walks doctor reads as trained
# without rests, closes it with doctor's reason and the sessions that
# would measure it, never a share of 0%.
expect {
	at = |name| List.keep_if(Shapes.health_fixtures, |f| f.name == "${name} health at 2560x1440")
	words = |f| Str.join_with(List.map(Health.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	first_mark = |f|
		match f.model.health.read {
			Read(d) => (List.first(Health.markers(d))) ?? { label: "", value: "", color: Theme.ink, sub: "", next: "" }
			_ => { label: "", value: "", color: Theme.ink, sub: "", next: "" }
		}
	last_mark = |f|
		match f.model.health.read {
			Read(d) => (List.last(Health.markers(d))) ?? { label: "", value: "", color: Theme.ink, sub: "", next: "" }
			_ => { label: "", value: "", color: Theme.ink, sub: "", next: "" }
		}
	swim = at("easy-swimmer")
	walk = at("walker")
	List.len(swim) == 1 and List.len(walk) == 1
		and List.all(swim, |f| (first_mark(f)).label == "WORK SHARE - swimming" and (first_mark(f)).value == "swimming 71% of each session" and (first_mark(f)).sub == "from 67% in September; longest continuous 4:38, from 4:42" and Str.contains(words(f), "WORK SHARE - swimming"))
		and List.all(walk, |f| (last_mark(f)).label == "WORK SHARE" and (last_mark(f)).value == "not measured yet" and (last_mark(f)).sub == "walking sessions are 90% work or more, trained without rests" and (last_mark(f)).next == "walking sessions with rests between their efforts measure it" and !(Str.contains(words(f), "0% of each session")))
}

# The power tab opens on what the athlete trains and says why it is empty:
# the easy swimmer's pace view names her swims' rests, never no pace data,
# and the gym-goer's names that no sport she trains records power or pace,
# never cycling; the walker's easy walks read as easy efforts, with no
# all-out effort asked of her.
expect {
	of = |name| List.keep_if(Shapes.power_fixtures, |f| Str.starts_with(f.name, "${name} power"))
	swim = of("easy swimmer")
	gym = of("gym only")
	walk = of("walker")
	head = |m| Curve.head_text(m.curve.family, m.units, m.curve.days, Curve.model_bests(m), m.curve.info.bests, m.curve.info.eff)
	!(List.is_empty(swim)) and !(List.is_empty(gym)) and !(List.is_empty(walk))
		and List.all(swim, |f| f.empty == Curve.unbested_note("Swim", 47, 300))
		and List.all(gym, |f| f.empty == Curve.no_curve_text and Curve.title_text(f.model.curve.family) == "your best power and pace")
		and List.all(walk, |f| Str.starts_with(head(f.model), "No walk behind these bests") and !(Str.contains(Str.join_with((Curve.note_of(f.model.curve.family, f.model.units, f.model.curve.days, f.model.curve.info, Curve.model_bests(f.model))).bullets, " "), "all-out")))
}

# The walker's and the beginner's power views, whose bests are easy efforts,
# tell neither to go harder at any size where the advice fits.
expect {
	fs = List.keep_if(Shapes.power_fixtures, |f| Str.starts_with(f.name, "walker power") or Str.starts_with(f.name, "beginner power"))
	advice = |f| Str.join_with(List.map((Curve.story(f.model, GateKit.measure)).advice, |a| a.text), " ")
	!(List.is_empty(fs))
		and List.all(fs, |f| !(Str.contains(advice(f), "harder")) and !(Str.contains(advice(f), "all-out")) and !(Str.contains(advice(f), "Hard ")))
		and List.any(fs, |f| Str.starts_with(advice(f), "These bests come from easy"))
}

# The settings view's cards follow the box rule at every size, and its
# states say what they are: on a Full view the refused age shows the
# engine's message and the value still stored, the headline names the
# change and the refusal at every size, Strava reads connected with the
# credentials stored and not connected without, and the focus row names
# the selected row and its refusal.
expect GateKit.failures(|m| Labels.nested(Settings.boxes(m, GateKit.measure)), List.map(Shapes.settings_fixtures, |f| { name: f.name, model: f.model })) == []
expect {
	words = |f| Str.join_with(List.map(Settings.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	edited = List.keep_if(Shapes.settings_fixtures, |f| Str.starts_with(f.name, "edited settings"))
	bare = List.keep_if(Shapes.settings_fixtures, |f| Str.starts_with(f.name, "nothing stored settings"))
	!(List.is_empty(edited))
		and List.all(List.keep_if(edited, |f| Theme.full(f.model.win.w)), |f| Str.contains(words(f), "age takes whole years") and Str.contains(words(f), "nothing saved; stride still has 41"))
		and List.all(edited, |f| Str.contains(Settings.headline(f.model), "One entry was refused: age, below."))
		and List.all(edited, |f| Str.contains(Settings.headline(f.model), "Your units changed to imperial.") and Settings.focus_text(f.model) == "age=41 refused 210: age takes whole years from 1 to 120 — got '210'")
		and List.all(bare, |f| Settings.stored(f.model, "strava") == "not connected")
		and List.all(edited, |f| Settings.stored(f.model, "strava") == "connected")
}

# a click lands on the control under it, not on the row the control stands
# in: the age field types into age, and a units segment picks its value
expect {
	fs = List.keep_if(Shapes.settings_fixtures, |f| Str.starts_with(f.name, "everything stored settings"))
	at = |f, box| Settings.act_at(f.model, GateKit.measure, box.x + box.w / 2.0, box.y + box.h / 2.0)
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f| {
				ps = Settings.pieces_of(Settings.laid(f.model, GateKit.measure))
				fields = List.keep_oks(
					ps,
					|p| match p {
						Field(fl) if fl.key == "age" => Ok(fl.box)
						_ => Err(Other)
					},
				)
				segs = List.keep_oks(
					ps,
					|p| match p {
						Choice(c) if c.key == "units" => Ok(c.ctl.segs)
						_ => Err(Other)
					},
				)
				List.all(fields, |b| at(f, b) == Ok(Edit("age")))
					and List.all(List.join(segs), |s| at(f, s.hit) == Ok(Pick("units", if (s.label == "metric") "metric" else "imperial")))
			},
		)
		and List.any(
			fs,
			|f| List.any(
				Settings.pieces_of(Settings.laid(f.model, GateKit.measure)),
				|p| match p {
					Field(fl) => fl.key == "age"
					_ => Bool.False
				},
			),
		)
}

# The beginner's power view beside the coach panel at the default split
# keeps her chart and her bests side by side, and her note's status line
# shows without a scroll.
expect {
	split = List.take_first(GateKit.panel_sizes, 1)
	fs = List.keep_if(Shapes.power_fixtures, |f| Str.starts_with(f.name, "beginner power") and List.any(split, |sz| (sz.w - f.model.win.w).abs() < 0.5 and (sz.h - f.model.win.h).abs() < 0.5) and Curve.has_records(f.model))
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f| {
				s = Curve.story(f.model, GateKit.measure)
				!(s.stacked) and List.any(s.note, |n| List.any(n.row.dots, |d| d.r > 2.0))
			},
		)
}

# classes that rotate many lifts, only one of them with a trend, read as
# lifts, not as absences: opened, each lift logged on two days or more
# states its first and latest weights, the one with a trend where its line
# starts and ends, and the others how far they are from one
expect {
	fs = List.keep_if(Shapes.lifts_fixtures, |f| Str.starts_with(f.name, "rotating classes lifts"))
	!(List.is_empty(fs))
		and List.all(
			fs,
			|f| {
				opened = |name| { ..f.model, lifts: { ..f.model.lifts, open: name } }
				values = |name| List.map(GateLifts.facts_of(opened(name)), |x| x.value)
				squat = values("Goblet Squat")
				class = values("Class Lift 6")
				List.contains(squat, "21 to 32 kg, rising") and List.contains(squat, "16 to 24 kg")
					and List.contains(class, "9 to 14 kg") and List.any(class, |v| Str.ends_with(v, "needs 4 over 8 weeks"))
			},
		)
}

# Nothing on the lifts page ends in three dots: for every lifter in the
# shapes, at every gate size (Full, Half and Narrow, the coach panel's
# shares among them), with the list's first lift open and with its
# movement showing, in both faces.
expect {
	models = List.join(List.map(List.keep_if(Shapes.lifts_fixtures, |f| f.empty == ""), |f| [f.model, GateLifts.moving(f.model, None), GateLifts.moving(f.model, Wrong("heels"))]))
	List.all(models, |m| List.all([GateKit.measure, GateKit.builtin_measure], |face| List.all(Strength.scene(m, face), |p| !(Str.ends_with(p.item.text, "...")) and !(Str.ends_with(p.item.text, "…")))))
}

# A sentence names the coach only where an agent can answer: the panel on
# with no agent found, with the shell chosen, or with an agent chosen that
# is not on the PATH reads as having none
expect {
	m = GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size)
	claude = { claude: Bool.True, codex: Bool.False, agy: Bool.False }
	on = { ..m, coach: StateCoach.searched_for({ ..m.coach, on: Bool.True, setting: On }, claude) }
	st = on.settings.stored
	chosen = |name| { ..on, settings: { ..on.settings, stored: { ..st, values: List.append(st.values, { key: "coach_agent", value: name }) } } }
	none = { ..on, coach: StateCoach.searched_for(on.coach, { claude: Bool.False, codex: Bool.False, agy: Bool.False }) }
	Chrome.answers(on) and Chrome.answers(chosen("claude")) and !(Chrome.answers(none)) and !(Chrome.answers(chosen("shell"))) and !(Chrome.answers(chosen("codex")))
		and !(Chrome.answers({ ..on, coach: { ..on.coach, on: Bool.False } }))
		and Chrome.first_run_text(Chrome.answers(chosen("shell"))) == Chrome.first_run_text(Bool.False)
}

# At the default window with the coach panel open at the default split,
# and on every larger window, no chart hides: form, power and the trace
# draw their charts for every fixture athlete (Chrome.keeps_charts).
expect {
	big = List.keep_if(Shapes.fixtures, |f| Chrome.keeps_charts(f.model.win))
	hides = |f|
		if (f.model.view == 0) Board.plot_gone(f.model)
		else if (f.model.view == 1) Curve.has_records(f.model) and (Curve.story(f.model, GateKit.measure)).hidden != Drawn
		else if (f.model.view == 2) Trace.plot_gone(f.model, GateKit.measure)
		else Bool.False
	!(List.is_empty(big)) and List.any(big, |f| f.model.win.w == 500.0) and !(List.any(big, hides))
}
