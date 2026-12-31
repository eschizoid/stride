import "../../assets/demo/data/catalog.json" as catalog_json : Str
import core.Sports
import core.StrengthTrend
import rr.Devices
import Chart
import Chrome
import Db
import DemoCatalog
import DemoChips
import DemoStage
import GateKit
import LiftFacts
import LiftList
import LiftPage
import LiftStage
import Marks
import Pane
import Scroll
import StateLifts
import Strength
import Theme
import Ui
import UpdateDemo
import UpdateLifts

GateLifts :: [].{
	# The lifts tab's gate: its fixtures here, its expects below the block,
	# on the athletes, faces, sizes and judges of GateKit.

	# ── the lifts tab's fixtures ────────────────────────────────────────────
	# a lift as a fixture: its heaviest weights a day, its e1RM and trend,
	# and its last sets, a run at its newest weight
	lift : Str, List(Db.LiftPt), Db.E1rm, StrengthTrend.Trend -> Db.Lift
	lift = |exercise, points, e1rm, trend| {
		last = (List.last(points)) ?? { day: "2026-11-09", kg: 0.0 }
		{ exercise, points, e1rm, trend, days: List.len(points), last_day: last.day, last_sets: [{ exercise, sets: 3, reps: 8, kg: last.kg, hold_s: 0, per_side: Bool.False }], body: NoBody }
	}

	# a lift logged without a weight: reps a set, or a hold, over `n` days
	body_lift : Str, Bool, I64 -> Db.Lift
	body_lift = |exercise, held, n| {
		days = List.map(GateKit.seq(n), |d| { day: "2026-11-${GateKit.two(d)}", n: if (held) 30 + d * 5 else 8 + d })
		last = (List.last(days)) ?? { day: "2026-11-09", n: 0 }
		{ exercise, points: [], e1rm: HoldsOnly, trend: NoEstimate, days: List.len(days), last_day: last.day, last_sets: [{ exercise, sets: 3, reps: if (held) 0 else last.n, kg: 0.0, hold_s: if (held) last.n else 0, per_side: Bool.False }], body: if (held) Holds(days) else Reps(days) }
	}

	# lifts, more rows than the widest window holds, rising, flat or falling,
	# some named wider than the list's column; every fourth logged on one
	# day, the rest on several, and every ninth logged without a weight
	lifts : List(Db.Lift)
	lifts =
		List.map(
			GateKit.seq(50),
			|n| {
				names = ["Back Squat", "Romanian Deadlift", "Tall Kneeling Dumbbell Overhead Press", "Dumbbell Pass Through to Push Up", "Pull Up", "Reverse Grip Tricep Kickback", "Single Arm Half Kneeling Landmine Press With Rotation"]
				name = "${(List.get(names, I64.to_u64_wrap(n % 7))) ?? "Curl"} ${I64.to_str(n)}"
				step = I64.to_f64(n % 3) - 1.0
				# every e1RM state in turn: an estimate in range and one past it, a
				# lift over the rep ceiling, one only held, one not yet re-read
				e1rm =
					match n % 5 {
						0 => Est({ kg: 30.0 + I64.to_f64(n) * 1.75, reps: 8, approx: Bool.False })
						1 => Est({ kg: 112.5 + I64.to_f64(n % 9) * 10.0, reps: 12, approx: Bool.True })
						2 => OverCeiling
						3 => HoldsOnly
						_ => Unread
					}
				# every trend state in turn on a lift with an e1RM: rising, falling
				# from a heavy start with an estimate from 12 reps in it, unclear,
				# stale, one half too sparse and too short; and too few days, which
				# a lift logged on one day always is
				slope = |rate, start, dir, approx| Fit({ kg_per_week: rate, lo_kg_per_week: rate - 0.4, hi_kg_per_week: rate + 0.4, start_kg: start, end_kg: start + rate * 11.0, direction: dir, days: 11, approx_days: approx, from: "2026-08-20", to: "2026-11-09", span_days: 81 })
				trend =
					match e1rm {
						Est(_) if n % 4 == 0 => TooFewDays({ days: 1, span_days: 0 })
						Est(_) =>
							match n % 6 {
								0 => slope(1.25, 60.0, Rising, 0)
								1 => slope(-0.75, 226.0, Falling, 3)
								2 => slope(0.3, 80.0, Unclear, 0)
								3 => Stale({ last: "2026-08-02" })
								4 => Uneven({ days: 6, span_days: 70 })
								_ => TooShort({ days: 5, span_days: 34 })
							}
						_ => NoEstimate
					}
				if n % 9 == 0 {
					body_lift(name, n % 2 == 0, 1 + n % 4)
				} else {
					lift(name, List.map(GateKit.seq(if (n % 4 == 0) 1 else 5), |d| { day: "2026-10-${GateKit.two(d * 5)}", kg: 20.0 + I64.to_f64(n % 9) * 5.0 + step * I64.to_f64(d) * 2.5 }), e1rm, trend)
				}
			},
		)

	# the lifts the latest session logged, from its stored runs: one lift
	# per exercise, its runs its last sets, a weighted one with its weights
	# over five days and a hold or a bodyweight lift charting its own
	session_lifts : List(Db.SetRow) -> List(Db.Lift)
	session_lifts = |rows| {
		names = List.fold(rows, [], |acc, r| if (List.contains(acc, r.exercise)) acc else List.append(acc, r.exercise))
		List.map(
			names,
			|name| {
				mine = List.keep_if(rows, |r| r.exercise == name)
				top = List.fold(mine, 0.0, |a, r| F64.max(a, r.kg))
				base =
					if (top > 0.0) lift(name, List.map(GateKit.seq(5), |d| { day: "2026-${if (d == 5) "11-09" else "10-${GateKit.two(d * 6)}"}", kg: top - I64.to_f64(5 - d) * 1.0 }), Est({ kg: top * 1.27, reps: 8, approx: Bool.False }), TooShort({ days: 5, span_days: 34 }))
					else body_lift(name, List.any(mine, |r| r.hold_s > 0), 3)
				{ ..base, last_day: "2026-11-09", last_sets: mine }
			},
		)
	}

	# a strength view's lifts and the session it heads, kept true to each
	# other: the session's runs are lifts the view holds
	with_session : Db.StrengthView, List(Db.SetRow), List(Db.Lift) -> Db.StrengthView
	with_session = |sv, rows, others| {
		mine = session_lifts(rows)
		{ ..sv, lifts: List.concat(mine, List.keep_if(others, |o| !(List.any(mine, |m| m.exercise == o.exercise)))), last: { ..sv.last, log: { rows, pasted: Bool.False } } }
	}

	# the strength view for an athlete who lifts, in a mass unit: the
	# latest session's sets with newer unlogged sessions above them, the
	# weeks of sessions, the months of tonnage, the last in progress, and a
	# plan whose next lifting day names one of the session's lifts
	strength_of : [Metric, Imperial] -> Db.StrengthView
	strength_of = |mass| {
		base = {
			lifts: [],
			ids: [],
			last: { id: 9, day: "2026-11-09", name: "Afternoon Workout - full body with the Tuesday group at the gym downtown", log: { rows: [], pasted: Bool.False } },
			unlogged: [{ day: "2026-11-12", name: "Morning Workout" }, { day: "2026-11-11", name: "Yoga" }],
			weeks: List.map_with_index(GateKit.week_starts, |mon, i| { mon, total: 2 + U64.to_i64_wrap(i % 3), with_sets: 1 + U64.to_i64_wrap(i % 2) }),
			tonnage: List.map_with_index(List.take_last(GateKit.months, 12), |month, i| { month, kg: 9000.0 + U64.to_f64(i % 5) * 2500.0, covered: 3 + U64.to_i64_wrap(i % 4), total: 8, partial: i == 11 }),
			plan: [{ day: "2026-11-14", detail: "upper body" }, { day: "2026-11-16", detail: "Wide Grip Chest Press 4x8, Plank" }],
			today: "2026-11-13",
			mass,
		}
		with_session(base, GateKit.set_rows, lifts)
	}

	# a beginner's strength view: one session of three lifts, a goblet
	# squat, a bodyweight bridge and a hold, each logged on that one day,
	# and no plan
	beginner_of : [Metric, Imperial] -> Db.StrengthView
	beginner_of = |mass| {
		rows = [
			{ exercise: "Goblet Squat", sets: 3, reps: 10, kg: 8.0, hold_s: 0, per_side: Bool.False },
			{ exercise: "Glute Bridge", sets: 3, reps: 12, kg: 0.0, hold_s: 0, per_side: Bool.False },
			{ exercise: "Plank", sets: 2, reps: 0, kg: 0.0, hold_s: 30, per_side: Bool.False },
		]
		sv = strength_of(mass)
		one = [
			lift("Goblet Squat", [{ day: "2026-11-09", kg: 8.0 }], Est({ kg: 10.7, reps: 10, approx: Bool.False }), TooFewDays({ days: 1, span_days: 0 })),
			{ ..body_lift("Glute Bridge", Bool.False, 1), body: Reps([{ day: "2026-11-09", n: 12 }]) },
			{ ..body_lift("Plank", Bool.True, 1), body: Holds([{ day: "2026-11-09", n: 30 }]) },
		]
		{ ..sv, lifts: List.map(one, |l| { ..l, last_day: "2026-11-09", last_sets: List.keep_if(rows, |r| r.exercise == l.exercise) }), last: { ..sv.last, name: "Morning Workout", log: { rows, pasted: Bool.False } }, unlogged: [], weeks: List.map_with_index(GateKit.week_starts, |mon, i| { mon, total: if (i == 11) 1 else 0, with_sets: if (i == 11) 1 else 0 }), tonnage: [{ month: "2026-11", kg: 240.0, covered: 1, total: 1, partial: Bool.True }], plan: [] }
	}

	# The sizes the lifts tab is gated at: every gate size and the views'
	# share of 1920 by 1080 at 150% with the coach panel open, a Half view
	# too short for the charts' row beside the stage
	sizes : List({ w : F32, h : F32 })
	sizes = List.append(GateKit.sizes, { w: 618.0, h: 686.0 })

	# every state of the page: the athlete's own lifts and the coach's picks,
	# one page in two modes, judged by the same gates
	lifts_models : List({ name : Str, model : Ui.Model })
	lifts_models = List.concat(yours_models, picks_models)

	# The athlete's own lifts for an athlete: a lifter at the top of the
	# list, in pounds scrolled with a lift further down open, with the find
	# field open on a few letters and on letters no lift holds, with a lift
	# that has no weight open, a beginner, and every month state of tonnage.
	yours_models : List({ name : Str, model : Ui.Model })
	yours_models =
		List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..GateKit.athlete_model(a, sz), view: 9 }
							at = |sv, f| { ..base, lifts: f({ ..base.lifts, strength: sv }) }
							if List.any(GateKit.athlete_heads(a), |h| Sports.class(h) == StrengthLike) {
								[
									{ name: "${a.name} lifts at ${GateKit.size_name(sz)}", model: at(strength_of(Metric), |s| s) },
									{ name: "${a.name} lifts in pounds, scrolled at ${GateKit.size_name(sz)}", model: at(strength_of(Imperial), |s| { ..s, off: 10, open: "Back Squat 14" }) },
									{ name: "${a.name} lifts finding at ${GateKit.size_name(sz)}", model: at(strength_of(Metric), |s| { ..s, open: "Pull Up 4", find: { on: Bool.True, query: "pull", before: "" } }) },
									{ name: "${a.name} lifts finding nothing at ${GateKit.size_name(sz)}", model: at(strength_of(Metric), |s| { ..s, find: { on: Bool.True, query: "zzz", before: "" } }) },
									{ name: "${a.name} lifts with a bodyweight lift open at ${GateKit.size_name(sz)}", model: at(strength_of(Metric), |s| { ..s, open: "Pull Up 18" }) },
									{ name: "${a.name} lifts in their first month at ${GateKit.size_name(sz)}", model: at({ ..strength_of(Metric), tonnage: [{ month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] }, |s| s) },
									{ name: "${a.name} lifts with one finished month at ${GateKit.size_name(sz)}", model: at({ ..strength_of(Imperial), tonnage: [{ month: "2026-10", kg: 9000.0, covered: 4, total: 6, partial: Bool.False }, { month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] }, |s| s) },
									{ name: "${a.name} lifts as a beginner at ${GateKit.size_name(sz)}", model: at(beginner_of(Metric), |s| s) },
									{ name: "${a.name} lifts as a beginner with the bridge open at ${GateKit.size_name(sz)}", model: at(beginner_of(Metric), |s| { ..s, open: "Glute Bridge" }) },
									{ name: "${a.name} lifts with its movement at ${GateKit.size_name(sz)}", model: moving(at(strength_of(Metric), |s| s), None) },
									{ name: "${a.name} lifts with a mistake shown at ${GateKit.size_name(sz)}", model: moving(at(strength_of(Metric), |s| s), Wrong("heels")) },
									{ name: "${a.name} lifts shown by the closest at ${GateKit.size_name(sz)}", model: closest_moving(at(strength_of(Metric), |s| s)) },
								]
							} else {
								[{ name: "${a.name} lifts with no lifting at ${GateKit.size_name(sz)}", model: base }]
							}
						},
					),
				),
			),
		)

	# A model whose open lift's movement is opening, so the stage lays out
	# the body, its muscles, its mistakes and the clock's chips as it will
	# once the clip lands, with the mistake asked shown in its wrong form.
	moving : Ui.Model, [None, Wrong(Str)] -> Ui.Model
	moving = |m, mistake|
		match LiftPage.open_lift(m) {
			Ok(l) => {
				shown = { lift: l.exercise, exercise: "", clip: "dumbbell-goblet-squat-female.bin", name: "Dumbbell Goblet Squat", mistakes: [{ id: "knees", label: "Knees cave in", region: "knees" }, { id: "heels", label: "Heels come off the floor", region: "feet" }, { id: "back", label: "Back rounds", region: "back" }], muscles: [{ name: "Quads", share: 1.0 }, { name: "Glutes", share: 0.85 }, { name: "Adductors", share: 0.5 }, { name: "Core", share: 0.35 }] }
				ask = StateLifts.no_demo.ask
				{
					..m,
					lifts: {
						..m.lifts,
						demo: {
							..StateLifts.no_demo,
							catalog: Read([]),
							shown: Opening(shown),
							ask: {
								..ask,
								mistake: match mistake {
									None => None
									Wrong(x) => Wrong(x)
								},
							},
						},
					},
				}
			}
			Err(_) => m
		}

	# A model whose open lift is one the library holds no exact movement
	# for, the longest such name, opening its closest movement as the stage
	# opens one (DemoCatalog.closest_for): no mistakes, every muscle at one
	# share.
	closest_lift : Str
	closest_lift = "Forearm Side Plank Rotation"

	closest_moving : Ui.Model -> Ui.Model
	closest_moving = |m| {
		sv = m.lifts.strength
		match List.first(sv.lifts) {
			Ok(first) => {
				l = { ..first, exercise: closest_lift }
				shown = { lift: closest_lift, exercise: "", clip: "elbow-side-plank-female.bin", name: "Elbow Side Plank", mistakes: [], muscles: [{ name: "Obliques", share: 1.0 }, { name: "Core", share: 1.0 }, { name: "Glutes", share: 1.0 }] }
				{ ..m, lifts: { ..m.lifts, strength: { ..sv, lifts: List.prepend(sv.lifts, l) }, open: closest_lift, demo: { ..StateLifts.no_demo, catalog: Read([]), shown: Opening(shown) } } }
			}
			Err(_) => m
		}
	}

	# ── the coach's picks' fixtures ────────────────────────────────────────
	# An ask the coach answered with four picks in its order, two of them
	# lifts the athlete logs and two never logged, with a left-out line; one
	# it answered with no pick, the left-out line saying why; and the
	# reasons in the coach's words, naming the fact each stands on.
	legs_ask : Db.PickSet
	legs_ask = Set({
		asked: "something for my legs",
		day: "2026-11-13",
		left_out: "2 that need a leg-press machine, which your gym doesn't have",
		picks: [
			{ id: "barbell-squat", reason: "the same squat as your Goblet Squat, with the bar on your back; you said the gym has a rack" },
			{ id: "dumbbell-goblet-squat", reason: "you already log it every week; the other picks work your legs in other ways" },
			{ id: "bulgarian-split-squat", reason: "one leg at a time, with the dumbbells you have" },
			{ id: "glute-bridge", reason: "you log it already, and it needs nothing but the floor" },
		],
	})

	nothing_ask : Db.PickSet
	nothing_ask = Set({ asked: "something for my legs", day: "2026-11-13", left_out: "everything for your legs, until you tell the coach what makes your knee hurt", picks: [] })

	# The strength view the picks are read against: the lifter's, with a
	# goblet squat logged on eleven days and a bodyweight bridge, each read
	# as its library exercise (Db.named_ids).
	picks_strength : [Metric, Imperial] -> Db.StrengthView
	picks_strength = |mass| {
		sv = strength_of(mass)
		goblet = lift("Goblet Squat", List.map(GateKit.seq(11), |d| { day: "2026-${if (d <= 5) "09" else "10"}-${GateKit.two(d * 2)}", kg: 8.0 + I64.to_f64(d) }), Est({ kg: 24.0, reps: 10, approx: Bool.False }), Fit({ kg_per_week: 0.6, lo_kg_per_week: 0.3, hi_kg_per_week: 0.9, start_kg: 17.0, end_kg: 24.0, direction: Rising, days: 11, approx_days: 0, from: "2026-08-20", to: "2026-11-09", span_days: 81 }))
		bridge = body_lift("Glute Bridge", Bool.False, 4)
		all = List.concat([goblet, bridge], sv.lifts)
		{ ..sv, lifts: all, ids: Db.named_ids(all) }
	}

	# A model on the coach's picks: the athlete's page in suggested mode with
	# a set read, `f` moving its state on from there.
	suggested : Ui.Model, Db.StrengthView, Db.PickSet, (StateLifts.State -> StateLifts.State) -> Ui.Model
	suggested = |m, sv, set, f| { ..m, view: 9, lifts: f({ ..m.lifts, strength: sv, mode: Suggested, picks: Read(set) }) }

	# A model whose open exercise's movement is opening, from the library's
	# own catalogue, with a mistake asked in its wrong form.
	moving_exercise : Ui.Model, [None, Wrong(Str)] -> Ui.Model
	moving_exercise = |m, mistake| {
		id = LiftPage.open_exercise(m)
		match DemoCatalog.find((DemoCatalog.read(catalog_json)) ?? [], id) {
			Ok(e) => {
				shown = { lift: "", exercise: id, clip: DemoCatalog.clip_file(e, "female"), name: e.name, mistakes: e.mistakes, muscles: e.muscles }
				ask = StateLifts.no_demo.ask
				{
					..m,
					lifts: {
						..m.lifts,
						demo: {
							..StateLifts.no_demo,
							catalog: Read([]),
							shown: Opening(shown),
							ask: {
								..ask,
								mistake: match mistake {
									None => None
									Wrong(x) => Wrong(x)
								},
							},
						},
					},
				}
			}
			Err(_) => m
		}
	}

	# The coach's picks' states at every size the lifts tab is gated at: the
	# picks with the first open, never logged, and moving; a logged pick
	# open with a mistake in view; a never-logged pick whose movement the
	# window's library lacks; in pounds; the find field over the library,
	# finding and finding nothing; an exercise it opened that is no pick;
	# an ask that left everything out; and nothing asked yet, with a coach
	# and without one.
	picks_models : List({ name : Str, model : Ui.Model })
	picks_models =
		List.join(
			List.map(
				sizes,
				|sz| {
					base = GateKit.athlete_model(GateKit.first_athlete, sz)
					sv = picks_strength(Metric)
					at = |tag| "${GateKit.first_athlete.name} picks ${tag}at ${GateKit.size_name(sz)}"
					coach = |m| { ..m, coach: { ..m.coach, on: Bool.True } }
					[
						{ name: at(""), model: moving_exercise(suggested(base, sv, legs_ask, |s| s), None) },
						{ name: at("with a logged pick and a mistake "), model: moving_exercise(suggested(base, sv, legs_ask, |s| { ..s, exercise: "dumbbell-goblet-squat" }), Wrong("knees")) },
						{ name: at("with no movement in the library "), model: suggested(base, sv, legs_ask, |s| { ..s, exercise: "bulgarian-split-squat", demo: { ..StateLifts.no_demo, catalog: Read([]), shown: Unshown({ lift: "", exercise: "bulgarian-split-squat" }, UpdateDemo.not_in_library_text) } }) },
						{ name: at("in pounds "), model: moving_exercise(suggested(base, picks_strength(Imperial), legs_ask, |s| { ..s, exercise: "dumbbell-goblet-squat" }), None) },
						{ name: at("finding "), model: suggested(base, sv, legs_ask, |s| { ..s, exercise: "front-squat", find: { on: Bool.True, query: "squat", before: "barbell-squat" } }) },
						{ name: at("finding nothing "), model: suggested(base, sv, legs_ask, |s| { ..s, find: { on: Bool.True, query: "zzqq", before: "" } }) },
						{ name: at("from the library "), model: moving_exercise(suggested(base, sv, legs_ask, |s| { ..s, exercise: "front-squat" }), None) },
						{ name: at("with nothing to pick "), model: coach(suggested(base, sv, nothing_ask, |s| s)) },
						{ name: at("before any ask with a coach "), model: coach(suggested(base, sv, NoSet, |s| s)) },
						{ name: at("before any ask "), model: suggested(base, sv, NoSet, |s| s) },
						{ name: at("before any ask, never lifted "), model: suggested(base, Db.empty_strength_view, NoSet, |s| s) },
					]
				},
			),
		)

	# a strength view whose latest session is its lifts' own: the last sets
	# of every lift last logged on the newest day, on that day
	own_session : Db.StrengthView -> Db.StrengthView
	own_session = |sv| {
		newest = List.fold(sv.lifts, "", |a, l| if ((StrengthTrend.day_number(l.last_day) ?? 0) > (StrengthTrend.day_number(a) ?? 0)) l.last_day else a)
		rows = List.join(List.map(List.keep_if(sv.lifts, |l| l.last_day == newest), |l| l.last_sets))
		if (sv.last.id < 0) sv else { ..sv, last: { ..sv.last, day: newest, log: { rows, pasted: Bool.False } }, unlogged: [] }
	}

	# the open lift's facts in a model, by the card's own rule
	facts_of : Ui.Model -> List(LiftFacts.Fact)
	facts_of = |m|
		match LiftPage.page_lift(m) {
			Ok(l) => LiftFacts.facts(m.lifts.strength, LiftFacts.unread_of(m), l)
			Err(_) => []
		}
}

# the lifts tab's gate: every athlete who lifts, at the top of the list, in
# pounds with the list scrolled, with the find field open, with a lift that
# has no weight open, as a beginner and in every tonnage state; and every
# athlete who does not; all at every size, in both faces
expect {
	fails = GateKit.failures(|m| GateKit.judge(Strength.owned(m, GateKit.measure), Strength.marks(m, GateKit.measure)), GateLifts.lifts_models)
	dbg fails
	fails == []
}
expect {
	# the page laid out in the face it is measured in, as the window lays it
	# out in its own
	in_face = |m0| {
		m = GateKit.builtin_model(m0)
		GateKit.judge(Strength.owned(m, GateKit.builtin_measure), Strength.marks(m, GateKit.builtin_measure))
	}
	fails = GateKit.failures(in_face, GateLifts.lifts_models)
	dbg fails
	fails == []
}

# Every card stands inside the content, under the lead and over the hint,
# and off every other card, at every size the gate checks, the coach
# panel's shares included; a Narrow window draws no chart, and a wider one
# draws both wherever the cards keep their least height.
expect List.all(
	GateLifts.lifts_models,
	|f| {
		m = f.model
		p = LiftFacts.page(m)
		bs = List.map(Strength.boxes(m), |b| b.box)
		inside = |b| b.x >= Theme.edge_l - 0.01 and b.x + b.w <= Theme.right_edge(m.win.w) + 0.01 and b.y >= LiftPage.cards_top(m.win, 0.0) - 0.01 and b.y + b.h <= m.win.h - Theme.card_floor + 0.01 and b.w > 0.0 and b.h > 0.0
		List.all(bs, inside) and (!(Theme.narrow(m.win.w)) or !(p.charts)) and (Strength.bare(m) or List.len(bs) == (if (Strength.lone(m)) 1 else if (!(LiftPage.suggested(m)) and List.is_empty(m.lifts.strength.lifts)) 2 else 3) + (if (p.charts) 2 else 0))
	},
)

# Cards in a column share their edges: on a Full window the sessions chart
# spans the list's and the stage's columns and the monthly chart stands
# under the numbers; below Full the stage and the numbers share the right
# column's edges, the sessions chart stands under the list and the monthly
# chart under the right column; and the cards are card_gap apart, at every
# size the gate checks.
expect List.all(
	GateLifts.lifts_models,
	|f| {
		p = LiftFacts.page(f.model)
		near = |a, b| (a - b).abs() < 0.01
		right = |r| r.x + r.w
		columns =
			if p.wide {
				near(p.stage.x, right(p.list) + Theme.card_gap) and near(p.facts.x, right(p.stage) + Theme.card_gap)
					and (!(p.charts) or (near(p.weeks.x, p.list.x) and near(right(p.weeks), right(p.stage)) and near(p.tons.x, p.facts.x) and near(right(p.tons), right(p.facts))))
			} else {
				near(p.stage.x, p.facts.x) and near(right(p.stage), right(p.facts)) and near(p.facts.y, p.stage.y + p.stage.h + Theme.card_gap)
					and (!(p.charts) or (near(p.weeks.x, p.list.x) and near(right(p.weeks), right(p.list)) and near(p.tons.x, p.stage.x) and near(right(p.tons), right(p.stage))))
			}
		rows = !(p.charts) or (near(p.weeks.y, p.list.y + p.list.h + Theme.card_gap) and near(p.weeks.y, p.tons.y) and near(p.weeks.h, p.tons.h))
		columns and rows and near(p.list.y, p.stage.y) and near(right(p.facts), Theme.right_edge(f.model.win.w))
	},
)

# The page holds as it is drawn (LiftFacts.page), over the panel's widths
# and a sweep of heights, with the movement showing and not: the stage
# keeps its least, a body's picture keeping 120 wherever the charts' row is
# drawn; a Narrow numbers card is 150 tall and a Half one at least that;
# the list keeps its least width; and the list's rows, their count and
# their scrollbar stand in the card the page draws, so a click on the last
# row shown opens it.
expect {
	widths = List.map(GateKit.panel_sizes, |s| s.w)
	heights = List.map_with_index(List.repeat({}, 22), |_u, i| 560.0 + U64.to_f32(i) * 16.0)
	models = List.join(
		List.map(
			widths,
			|w| List.join(
				List.map(
					heights,
					|h| {
						base = { ..GateKit.athlete_model(GateKit.first_athlete, { w, h }), view: 9 }
						m = { ..base, lifts: { ..base.lifts, strength: GateLifts.strength_of(Metric) } }
						[m, GateLifts.moving(m, None)]
					},
				),
			),
		),
	)
	List.all(
		models,
		|m| {
			p = LiftFacts.page(m)
			v = LiftList.view(m, GateKit.measure, p.list)
			st = LiftStage.stage_in(m, GateKit.measure, p.stage)
			picture_ok = match st.lay {
				Ok(l) => !(p.charts) or Theme.full(m.win.w) or l.picture.h >= LiftPage.picture_least - 0.01
				Err(_) => Bool.True
			}
			numbers_ok = Theme.full(m.win.w) or p.facts.h >= LiftPage.numbers_least - 0.01
			narrow_ok = !(Theme.narrow(m.win.w)) or (p.facts.h - LiftPage.numbers_least).abs() < 0.01
			v.card == p.list and v.bar.bottom <= p.list.y + p.list.h - Theme.card_pad + 0.01 and picture_ok and numbers_ok and narrow_ok and p.list.w >= 124.0
		},
	)
}

# At 735 by 640 with the movement showing, a click on the last row the
# list draws opens that lift: the update reads the card the page draws.
expect {
	base = { ..GateKit.athlete_model(GateKit.first_athlete, { w: 735.0, h: 640.0 }), view: 9 }
	m = GateLifts.moving({ ..base, lifts: { ..base.lifts, strength: GateLifts.strength_of(Metric) } }, None)
	v = LiftList.view(m, GateKit.measure, (LiftFacts.page(m)).list)
	rows = List.keep_if(
		v.shown,
		|s| match s.item.kind {
			Row(_) => Bool.True
			_ => Bool.False
		},
	)
	match List.last(rows) {
		Ok(s) => {
			name = match s.item.kind {
				Row(l) => l.exercise
				_ => ""
			}
			at = { ..m, mouse_x: s.box.x + 10.0, mouse_y: s.box.y + s.box.h - 4.0 }
			stepped = UpdateLifts.step({ model: at, d: Devices.none.with_mouse_button_pressed(Left), keys: Devices.none, m0: { x: at.mouse_x, y: at.mouse_y }, view: 9, wheel_by: 0, lift: "", exercise: "", measure: GateKit.measure })
			stepped.open == name and s.box.y + s.box.h > (LiftPage.layout({ w: 735.0, h: 640.0 })).list.y + (LiftPage.layout({ w: 735.0, h: 640.0 })).list.h
		}
		Err(_) => Bool.False
	}
}

# No fact leaves the card unsaid: in every lifting model, in both faces,
# the facts whose labels the card does not write are exactly those of the
# blocks it left out, and its last lines count what it left out in the
# words more_lines gives, or by the count alone where the first block
# leaves no room for them, and stand only when it left something out.
expect {
	ok = |face|
		List.all(
			List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model))),
			|f| {
				c = LiftFacts.card(f.model, face, LiftFacts.page(f.model))
				texts = List.map(c.lines, |l| l.text)
				fs = GateLifts.facts_of(f.model)
				unsaid = List.count_if(fs, |x| !(List.contains(texts, x.label)))
				counted = if (c.left == 0) !(List.any(texts, |t| Str.contains(t, " more below"))) else List.all(LiftFacts.more_lines(face, c.left, (Marks.room(c.region)).w), |l| List.contains(texts, l)) or List.contains(texts, "${U64.to_str(c.left)} more below")
				unsaid == c.left_facts and counted
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# ...and on a window as tall as the default at 100% or taller, with the
# panel closed, the card holds all of it
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and !(GateKit.beside(f.model.win)) and f.model.win.h >= 800.0),
	|f| {
		texts = List.map((LiftFacts.card(f.model, GateKit.measure, LiftFacts.page(f.model))).lines, |l| l.text)
		!(List.any(texts, |t| Str.contains(t, " more below")))
	},
)

# The list holds the last session's lifts first, under a heading naming
# the session, then the heading over every other lift; the open lift's row
# is the one lit; and with the find field open it holds only the lifts
# whose names hold its letters, or says that none does.
expect {
	at = |tag| (List.find_first(GateLifts.lifts_models, |f| Str.ends_with(f.name, " lifts ${tag}at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	top = at("")
	finding = at("finding ")
	none = at("finding nothing ")
	heads = |f| List.keep_oks(
		(LiftList.view(f.model, GateKit.measure, (LiftFacts.page(f.model)).list)).shown,
		|s| match s.item.kind {
			Head(t, _) => Ok(t)
			_ => Err(Row)
		},
	)
	rows = |f| List.keep_oks(
		(LiftList.view(f.model, GateKit.measure, (LiftFacts.page(f.model)).list)).shown,
		|s| match s.item.kind {
			Row(l) => Ok(l.exercise)
			_ => Err(Head)
		},
	)
	List.first(heads(top)) == Ok("last session, Mon 9 Nov")
		and List.first(rows(top)) == Ok("Dumbbell Pass Through to Push Up")
		and List.any(heads(top), |h| Str.starts_with(h, "newer, no sets logged"))
		and !(List.is_empty(rows(finding))) and List.all(rows(finding), |n| Str.starts_with(n, "Pull Up"))
		and List.is_empty(rows(none)) and List.first(heads(none)) == Ok("no lift matches \"zzz\"")
		and LiftPage.open_lift(finding.model).map_ok(|l| l.exercise) == Ok("Pull Up 4")
}

# A click on a row opens its lift; down, N and up step through the list;
# a slash opens the find field, letters keep the matches and open the
# best, backspace widens, ENTER closes the field on the lift it opened,
# and ESC closes it; a directive's lift opens that lift, case aside, and
# an unknown one is refused by name.
expect {
	f = (List.find_first(GateLifts.lifts_models, |e| Str.ends_with(e.name, " lifts at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	m = f.model
	step = |model, d, lift| UpdateLifts.step({ model, d, keys: d, m0: { x: model.mouse_x, y: model.mouse_y }, view: 9, wheel_by: 0, lift, exercise: "", measure: GateKit.measure })
	holding = |model, s| { ..model, lifts: s }
	# a window tall enough to show several rows, so the row clicked is not
	# the one open
	mt = ((List.find_first(GateLifts.lifts_models, |e| Str.ends_with(e.name, " lifts at 1470x900"))) ?? f).model
	v = LiftList.view(mt, GateKit.measure, (LiftFacts.page(mt)).list)
	third = (
		List.last(
			List.keep_if(
				v.shown,
				|s| match s.item.kind {
					Row(_) => Bool.True
					_ => Bool.False
				},
			),
		)
	) ?? { item: { kind: Head("", Muted), lines: [], sets: [], above: 0.0, h: 0.0 }, y: 0.0, box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
	clicked = step({ ..mt, mouse_x: third.box.x + 10.0, mouse_y: third.box.y + 10.0 }, Devices.none.with_mouse_button_pressed(Left), "")
	down = step(m, Devices.none.with_key_pressed(KeyDown), "")
	up = step(holding(m, down), Devices.none.with_key_pressed(KeyUp), "")
	slash = step(m, Devices.none.with_text_input("/"), "")
	typed = step(holding(m, slash), Devices.none.with_text_input("pull"), "")
	kept = step(holding(m, typed), Devices.none.with_key_pressed(KeyEnter), "")
	asked = step(m, Devices.none, "back squat 14")
	open = |s| LiftPage.open_lift(holding(m, s)).map_ok(|l| l.exercise) ?? ""
	clicked_name = LiftPage.open_lift({ ..mt, lifts: clicked }).map_ok(|l| l.exercise) ?? ""
	clicked_name == (
		match third.item.kind {
			Row(l) => l.exercise
			_ => "no row"
		}
	) and clicked_name != "Dumbbell Pass Through to Push Up"
		and open(down) == "Tall Kneeling Dumbbell Overhead Press" and open(up) == "Dumbbell Pass Through to Push Up"
		and slash.find.on and typed.find.query == "pull" and Str.starts_with(open(typed), "Pull Up")
		and !(kept.find.on) and open(kept) == open(typed)
		and open(asked) == "Back Squat 14"
		and UpdateLifts.refusal(m, "Bench Press") == "lift Bench Press is not a lift on record"
		and UpdateLifts.refusal(m, "BACK SQUAT 14") == ""
}

# A beginner's page is useful: the one-day lift states its weight and its
# one-rep max and says the trend needs more days; the bridge, logged with
# no weight, states its most reps and why it has no one-rep max; the stage
# says no movement shows yet and charts the open lift.
expect {
	at = |tag| (List.find_first(GateLifts.lifts_models, |f| Str.ends_with(f.name, " lifts as a beginner ${tag}at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	squat = at("")
	bridge = at("with the bridge open ")
	values = |f| List.map(GateLifts.facts_of(f.model), |x| x.value)
	labels = |f| List.map(GateLifts.facts_of(f.model), |x| x.label)
	stage = |f| LiftStage.drawn(f.model, GateKit.measure, LiftFacts.page(f.model))
	List.contains(values(squat), "8 kg, one day so far") and List.contains(values(squat), "10.7 kg") and List.contains(values(squat), "no trend yet: 1 day in 12 weeks, needs 4 over 8 weeks")
		and List.contains(labels(bridge), "most reps in a set") and List.contains(values(bridge), "none: no weight logged") and List.contains(values(bridge), "12, one day so far")
		and (stage(squat)).title == "heaviest weight each day, kg" and (stage(squat)).note == LiftStage.one_day_text
		and (stage(bridge)).title == "most reps in a set each day"
		and Str.join_with((stage(squat)).words, " ") == LiftStage.said("Goblet Squat", NoDemo)
}

# The stage draws the open lift's chart wherever the gate's sizes leave its
# plot its least height, and its points sit inside the stage's card; a
# stage that shows the lift's movement leaves the chart to the numbers.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and !(f.model.lifts.find.on)),
	|f| {
		d = LiftStage.drawn(f.model, GateKit.measure, LiftFacts.page(f.model))
		card = d.st.box
		match d.plot {
			Ok(p) => List.all(p.pts, |pt| Marks.inside(pt.x, pt.y, card))
			Err(_) => d.title == LiftStage.nothing_text or LiftStage.shows_body(d.st.demo) or d.title == ""
		}
	},
)

# The sessions chart's key: beside its heading or under it, a swatch for
# each part of a week's stack the bars draw, in the part's role as the
# stacks draw it and drawn among the tab's shapes, before the part's name,
# in both faces at every size that draws the charts.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and (LiftFacts.page(f.model)).charts),
	|f| List.all(
		[GateKit.measure, GateKit.builtin_measure],
		|face| {
			key = (Strength.weeks_head(face, f.model.lifts.strength.weeks, Marks.room((LiftFacts.page(f.model)).weeks))).key
			marks = List.map(Strength.marks(f.model, face), |mk| mk.key)
			texts = List.map(Strength.scene(f.model, face), |p| p.item.text)
			drawn = Strength.shapes(f.model, face)
			parts = Strength.weeks_parts(f.model.lifts.strength.weeks)
			List.map(key, |k| k.name) == List.map(parts, |p| p.name)
				and List.map(key, |k| k.role) == List.map(parts, |p| p.role)
				and List.all(key, |k| List.contains(marks, "the ${k.name} swatch") and List.contains(texts, k.name))
				and List.all(key, |k| List.all(Marks.swatch_bar(k.swatch, Chart.stressed(Chart.color(k.role), Plain)), |sh| List.contains(drawn, sh)))
		},
	),
)

# The monthly chart draws from the second finished month: before it, the
# chart's place says so in words and no chart is drawn; from it, the
# chart draws and no words stand in for it.
expect {
	pick = |tag| List.keep_if(GateLifts.lifts_models, |f| Str.contains(f.name, tag) and (LiftFacts.page(f.model)).charts)
	words = |f| List.any(Strength.scene(f.model, GateKit.measure), |p| Str.starts_with(p.item.text, "no month finished") or Str.starts_with(p.item.text, "one month finished"))
	charted = |f| List.any(Strength.marks(f.model, GateKit.measure), |m| Str.ends_with(m.key, " monthly point"))
	short = List.concat(pick("in their first month"), pick("with one finished month"))
	full = pick(" lifts at ")
	List.len(short) > 0
		and List.len(full) > 0
		and List.all(short, |f| words(f) and !(charted(f)) and List.len(Strength.charts(f.model, GateKit.measure)) == 3)
		and List.all(full, |f| !(words(f)) and charted(f))
}

# The monthly chart says what it measures, at every size that draws it:
# under each month shown its name, the month in progress "so far", centred
# on the month's point or held inside the card at its edge, and while a
# month is under half logged a row below how many of its sessions have
# their sets logged and the key's ring; each plotted month's total over
# its point, inside its slot. The sessions chart's axis, for weeks of at
# most four sessions, ticks every session, else every second, else at 0
# and 5, each step the first that stands tick_least apart, and names each.
expect {
	m = |mo, kg, cv, tt, pt| { month: mo, kg, covered: cv, total: tt, partial: pt }
	tonnage = [m("2026-08", 14100.0, 3, 7, Bool.False), m("2026-09", 18000.0, 5, 9, Bool.False), m("2026-10", 20300.0, 6, 10, Bool.False), m("2026-11", 18200.0, 5, 9, Bool.False), m("2026-12", 2800.0, 1, 3, Bool.True)]
	List.all(
		List.keep_if(GateKit.sizes, |sz| (LiftPage.layout(sz)).charts),
		|sz| {
			model = { ..GateKit.with_lifts(GateKit.athlete_model(GateKit.first_athlete, sz), |t| { ..t, strength: { ..GateLifts.strength_of(Metric), tonnage } }), view: 9 }
			placed = Strength.scene(model, GateKit.measure)
			texts = List.map(placed, |p| p.item.text)
			at = |t| List.keep_if(placed, |p| p.item.text == t)
			centre = |p| p.box.x + p.box.w / 2.0
			page = LiftFacts.page(model)
			room = Marks.room(page.tons)
			g = Strength.ton_geom(GateKit.measure, model, room)
			slot = g.box.w / U64.to_f32(List.len(g.slots))
			bottom = g.box.y + g.box.h
			placed_at = |p, x| (centre(p) - x).abs() < 0.5 or (p.box.x - room.x).abs() < 0.5 or (p.box.x + p.box.w - room.x - room.w).abs() < 0.5
			month_ok = |s, i| {
				x = Strength.slot_x(g, i)
				names = at(Strength.month_label(s))
				cover = at(Strength.coverage_label(s))
				value = at(Strength.value_label(Metric, s))
				List.any(names, |p| placed_at(p, x) and p.box.y >= bottom)
					and (!(g.cover) or List.any(cover, |p| placed_at(p, x) and List.any(names, |n| p.box.y >= n.box.y + n.box.h)))
					and List.any(value, |p| (centre(p) - x).abs() < slot / 2.0 and p.box.y + p.box.h <= bottom)
			}
			wa = Strength.weeks_axis(GateKit.measure, model, Marks.room(page.weeks))
			List.len(g.slots) >= 2 and g.cover
				and List.all(List.map_with_index(g.slots, |s, i| { s, i }), |e| month_ok(e.s, e.i))
				and List.contains(texts, "Dec") and List.contains(texts, Strength.value_label(Metric, { month: "2026-12", kg: 2800.0, covered: 1, total: 3, partial: Bool.True }))
				and List.contains(texts, "under half, or so far")
				and List.map(wa.ticks, |t| t.label) == (if (wa.box.h / 4.0 >= Strength.tick_least) ["0", "1", "2", "3", "4"] else if (wa.box.h / 2.0 >= Strength.tick_least) ["0", "2", "4"] else ["0", "5"])
				and List.all(wa.ticks, |t| List.contains(texts, t.label))
		},
	)
}

# the monthly key's swatches are the chart's own marks: a dot as a whole
# month wears and a ring as a part month wears, each before its words
expect {
	model = { ..GateKit.with_lifts(GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), |t| { ..t, strength: GateLifts.strength_of(Metric) }), view: 9 }
	g = Strength.ton_geom(GateKit.measure, model, Marks.room((LiftFacts.page(model)).tons))
	key = g.key
	series = Strength.charts(model, GateKit.measure)
	pts = |w| List.keep_oks(key, |k| if (k.whole == w) Ok(k.at) else Err(Other))
	(List.len(key) >= 1 or !(g.cover))
		and List.contains(series, Dots({ pts: pts(Bool.True), size: Changed, role: Strength }))
		and List.contains(series, Hollow({ pts: pts(Bool.False), role: Compare }))
		and List.all(key, |k| k.at.x < k.text_x)
}

# No lift name is ever cut in the list: in both faces at every size, every
# shown row's lines rejoin into its name word for word and every line fits
# the room a name has beside its sparkline.
expect {
	whole = |face|
		List.all(
			GateLifts.lifts_models,
			|f| {
				v = LiftList.view(f.model, face, (LiftFacts.page(f.model)).list)
				List.all(
					v.shown,
					|s|
						match s.item.kind {
							Row(l) => Str.join_with(s.item.lines, " ") == Str.join_with(List.keep_if(Str.split_on(LiftPage.shown(l.exercise), " "), |x| x != ""), " ") and List.all(s.item.lines, |ln| face(ln, LiftList.name_size, Prose) <= LiftList.name_room(v.room) + 0.01)
							_ => Bool.True
						},
				)
			},
		)
	whole(GateKit.measure) and whole(GateKit.builtin_measure)
}

# The list keeps the open lift's row in view: an open lift far down the
# list scrolls it there, and its row is the one lit.
expect {
	f = (List.find_first(GateLifts.lifts_models, |e| Str.ends_with(e.name, " lifts at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	far = f.model
	name = (List.last(LiftPage.ordered(far.lifts.strength))).map_ok(|l| l.exercise) ?? ""
	asked = UpdateLifts.step({ model: far, d: Devices.none, keys: Devices.none, m0: { x: 0.0, y: 0.0 }, view: 9, wheel_by: 0, lift: name, exercise: "", measure: GateKit.measure })
	v = LiftList.view({ ..far, lifts: asked }, GateKit.measure, (LiftFacts.page({ ..far, lifts: asked })).list)
	asked.off > 0 and List.any(v.shown, |s| LiftList.is_lift(s.item, name)) and Scroll.hidden(v.off, v.n_shown, v.total).above > 0
}

# A lift is held, matched and published by its name as stored, and drawn
# by its name as the window draws it (DbKit.named): "Squat 🔥" is reached
# by that name, its open lift names it so, and its row draws "Squat"
expect {
	f = (List.find_first(GateLifts.lifts_models, |e| Str.ends_with(e.name, " lifts at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	sv = f.model.lifts.strength
	hot = GateLifts.lift("Squat 🔥", [{ day: "2026-11-09", kg: 60.0 }], HoldsOnly, NoEstimate)
	m = { ..f.model, lifts: { ..f.model.lifts, strength: { ..sv, lifts: List.append(sv.lifts, hot) }, open: "Squat 🔥" } }
	UpdateLifts.refusal(m, "Squat 🔥") == "" and LiftPage.open_lift(m).map_ok(|x| x.exercise) == Ok("Squat 🔥") and LiftPage.shown("Squat 🔥") == "Squat"
		and UpdateLifts.asked(m, "Squat 🔥") == Ok("Squat 🔥")
}

# Wherever the open lift's movement shows, at every size the gate checks,
# the coach panel's shares included: every chip of the movement stands
# inside the stage's card, the body keeps a room of its own spanning the
# card's width inside its corners from its top edge, no text of the page
# enters it, and the
# numbers card writes the lift's last time.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| Str.contains(f.name, " movement at ") or Str.contains(f.name, " mistake shown at ")),
	|f| {
		m = f.model
		st = LiftStage.stage(m, GateKit.measure)
		box = st.box
		inside = |b| b.x >= box.x - 0.01 and b.x + b.w <= box.x + box.w + 0.01 and b.y >= box.y - 0.01 and b.y + b.h <= box.y + box.h + 0.01
		meets = |a, b| a.x < b.x + b.w - 0.01 and b.x < a.x + a.w - 0.01 and a.y < b.y + b.h - 0.01 and b.y < a.y + a.h - 0.01
		said = (LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))).lines
		match st.lay {
			Ok(l) =>
				List.all(l.chips, |c| inside(c.control.box)) and l.fit.h >= 60 and l.fit.w >= 60
					and l.picture.x == box.x + Theme.card_r and l.picture.w == box.w - 2 * Theme.card_r and l.picture.y == box.y
					and List.all(Strength.scene(m, GateKit.measure), |p| !(meets(p.box, l.picture)))
					and List.any(said, |ln| Str.starts_with(ln.text, "last time") or Str.contains(ln.text, " more below"))
			Err(_) => Bool.False
		}
	},
)

# On the default window the body's rectangle is the stage card's width
# less its corner radius each side, 328, from its top edge down to the
# band: 230 tall.
expect {
	f = (List.find_first(GateLifts.lifts_models, |x| Str.ends_with(x.name, " lifts with its movement at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	r = LiftStage.demo_rect(LiftStage.stage(f.model, GateKit.measure))
	r.picture == { x: 304.0, y: 100.0, w: 328.0, h: 230.0 }
}

# Every exercise in the demo catalogue keeps its mistakes' chips, each its
# number and its words, to the band's two rows in a room 320 wide, in the
# data face the window draws them in.
expect {
	entries = (DemoCatalog.read(catalog_json)) ?? []
	ask = StateLifts.no_demo.ask
	fits = |face, e| {
		s = { lift: e.name, exercise: "", clip: "", name: e.name, mistakes: e.mistakes, muscles: e.muscles }
		DemoChips.rows_in(face, DemoStage.wide_least, DemoStage.worded(s, ask)) <= 2
	}
	List.len(entries) > 600 and List.all(entries, |e| fits(GateKit.measure, e))
}

# a library the window cannot read says so in the stage's words for the
# open lift, in place of the words for a lift the name table does not join
expect {
	f = (List.find_first(GateLifts.lifts_models, |x| Str.ends_with(x.name, " lifts as a beginner at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	why = "the lift demo library is not where the window reads it"
	m = { ..f.model, lifts: { ..f.model.lifts, demo: { ..StateLifts.no_demo, catalog: Unreadable(why) } } }
	Str.join_with((LiftStage.drawn(m, GateKit.measure, LiftFacts.page(m))).words, " ") == why
}

# the footer ends inside the content's right edge on every lifts model, in
# both faces
expect List.all(
	GateLifts.lifts_models,
	|f| List.all(
		[GateKit.measure, GateKit.builtin_measure],
		|face| {
			gs = Chrome.foot_groups(f.model.coach.on, f.model.pane, face, Chrome.foot_room(f.model.win), if (LiftPage.shows_body(f.model)) Strength.demo_hint_text else Strength.hint_text)
			Theme.edge_l + Chrome.foot_span(face, gs) <= Theme.right_edge(f.model.win.w) + 0.01
		},
	),
)

# The footer's hints fit between the content's edges, 14 points apart: the
# window's drop from the end first, then the view's own, the coach panel's
# never; a line that fits keeps the view's order
expect {
	m = |s, _size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * 6.4
	all = Chrome.foot_groups(Bool.True, Pane.closed, m, Chrome.foot_room({ w: 980.0, h: 600.0 }), Strength.demo_hint_text)
	slim = Chrome.foot_groups(Bool.True, Pane.closed, m, Chrome.foot_room({ w: 600.0, h: 600.0 }), Strength.demo_hint_text)
	span = |gs| List.fold(gs, 0.0, |a, g| a + m(g, 13.0, Data)) + 14.0 * U64.to_f32(List.len(gs) - 1)
	all == ["drag turn", "SPACE pause", ", slower", "1 2 3 watch for", "W wrong/right", "B body", "up/down a lift", "Ctrl+` coach", "R reload", "S screenshot", "ESC quit"]
		and span(all) <= 904.0 and span(slim) <= 524.0 and List.contains(slim, "Ctrl+` coach") and List.first(slim) == Ok("drag turn")
}

# On the default window, with the movement showing, the numbers card holds
# all of it, the muscles last, for a beginner's goblet squat, a lifter's
# back squat and the beginner's goblet squat in pounds: no line says how
# much was left out below.
expect {
	trend = |a, b| Fit({ kg_per_week: 0.5, lo_kg_per_week: 0.3, hi_kg_per_week: 0.7, start_kg: a, end_kg: b, direction: Rising, days: 11, approx_days: 0, from: "2026-08-20", to: "2026-11-09", span_days: 81 })
	lift = |name, lo, hi| GateLifts.lift(name, List.map(GateKit.seq(11), |d| { day: "2026-${if (d <= 5) "09" else "10"}-${GateKit.two(d * 2)}", kg: lo + (hi - lo) * I64.to_f64(d - 1) / 10.0 }), Est({ kg: hi * 1.33, reps: 10, approx: Bool.False }), trend(lo * 1.33, hi * 1.33))
	model = |mass, l| {
		base = { ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 9 }
		sv = { ..GateLifts.strength_of(mass), lifts: [l], plan: [] }
		GateLifts.moving({ ..base, lifts: { ..base.lifts, strength: sv, open: l.exercise } }, None)
	}
	cases = [model(Metric, lift("Goblet Squat", 8.0, 18.0)), model(Metric, lift("Back Squat", 60.0, 163.0)), model(Imperial, lift("Goblet Squat", 8.0, 18.0))]
	List.all(cases, |m| LiftPage.shows_body(m) and !(List.any((LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))).lines, |ln| Str.contains(ln.text, " more below"))))
}

# Sessions with no sets logged say so once: one card spans the stage's and
# the numbers' columns and holds the numbers card's words, and the stage
# says nothing beside it.
expect {
	base = { ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 9 }
	sv = { ..GateLifts.strength_of(Metric), lifts: [], last: { id: 9, day: "2026-11-09", name: "Morning Workout", log: { rows: [], pasted: Bool.False } } }
	m = { ..base, lifts: { ..base.lifts, strength: sv } }
	p = LiftFacts.page(m)
	texts = List.map(Strength.scene(m, GateKit.measure), |x| x.item.text)
	boxes = List.map(Strength.boxes(m), |b| b.key)
	List.contains(boxes, "the numbers card") and !(List.contains(boxes, "the stage card")) and (LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))).region == LiftFacts.merged(p)
		and List.any(Strength.boxes(m), |b| b.box.x == p.stage.x and b.box.x + b.box.w == p.facts.x + p.facts.w)
		and List.any(texts, |t| Str.starts_with(t, "Each lift's numbers"))
		and List.all(texts, |t| !(Str.contains(t, "nothing to show")))
}

# A heading never ends the list's visible part: wherever rows lie below the
# fold, the last row shown is a lift or a pick, at every size the gate
# checks.
expect {
	bad = List.keep_if(
		List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and !(f.model.lifts.find.on)),
		|f| {
			v = LiftList.view(f.model, GateKit.measure, (LiftFacts.page(f.model)).list)
			last_is_row = match List.last(v.shown) {
				Ok(s) =>
					match s.item.kind {
						Row(_) => Bool.True
						Pick(_) => Bool.True
						_ => Bool.False
					}
				Err(_) => Bool.True
			}
			!(v.off + v.n_shown >= v.total or last_is_row)
		},
	)
	dbg List.map(bad, |f| f.name)
	List.is_empty(bad)
}

# A lift whose exercise lists six muscles, as Barbell Squat does, holds
# them all on the default window: two columns of three rows, and no line
# asking for a taller window.
expect {
	trend = Fit({ kg_per_week: 2.0, lo_kg_per_week: 1.5, hi_kg_per_week: 2.5, start_kg: 80.0, end_kg: 217.0, direction: Rising, days: 11, approx_days: 0, from: "2026-08-20", to: "2026-11-09", span_days: 81 })
	l = GateLifts.lift("Back Squat", List.map(GateKit.seq(11), |d| { day: "2026-${if (d <= 5) "09" else "10"}-${GateKit.two(d * 2)}", kg: 60.0 + 10.3 * I64.to_f64(d - 1) }), Est({ kg: 217.0, reps: 5, approx: Bool.False }), trend)
	base = { ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 9 }
	m0 = GateLifts.moving({ ..base, lifts: { ..base.lifts, strength: { ..GateLifts.strength_of(Metric), lifts: [l], plan: [] }, open: l.exercise } }, None)
	six = [{ name: "Quads", share: 1.0 }, { name: "Glutes", share: 0.8 }, { name: "Adductors", share: 0.5 }, { name: "Hamstrings", share: 0.4 }, { name: "Lower Back", share: 0.35 }, { name: "Core", share: 0.3 }]
	m = match m0.lifts.demo.shown {
		Opening(s) => { ..m0, lifts: { ..m0.lifts, demo: { ..m0.lifts.demo, shown: Opening({ ..s, name: "Barbell Squat", muscles: six }) } } }
		_ => m0
	}
	c = LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))
	List.len(c.bars) == 6 and List.len(List.keep_if(c.bars, |b| b.bar.x > (LiftFacts.page(m)).facts.x + 140.0)) == 3
		and !(List.any(c.lines, |ln| Str.contains(ln.text, " more below")))
}

# The count of the rows below follows the last row shown, 8 under it, not
# the card's foot, and stays inside the card, at every size the gate checks.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and !(f.model.lifts.find.on)),
	|f| {
		v = LiftList.view(f.model, GateKit.measure, (LiftFacts.page(f.model)).list)
		below = Scroll.hidden(v.off, v.n_shown, v.total).below
		texts = Strength.scene(f.model, GateKit.measure)
		count = List.find_first(texts, |p| p.item.text == "${U64.to_str(below)} more below")
		match (List.last(v.shown), count) {
			(Ok(s), Ok(p)) => (p.box.y - (s.y + s.item.h + LiftList.head_gap)).abs() <= LiftList.head_pitch - LiftList.head_size and p.box.y + p.box.h <= v.card.y + v.card.h - Theme.card_pad + 0.01
			_ => below == 0
		}
	},
)

# One page, two modes: the coach's picks lay their cards out where the
# athlete's own lifts lay theirs, through the one layout. With an exercise
# open, the cards the tab draws are the page's list, stage and numbers; on
# a Full window, where the numbers card's height does not set the page,
# the same model on the athlete's own lifts has the same page.
expect {
	open = List.keep_if(GateLifts.picks_models, |f| !(Strength.lone(f.model)))
	same_cards = |f| {
		p = LiftFacts.page(f.model)
		List.map(List.take_first(Strength.boxes(f.model), 3), |b| b.box) == [p.list, p.stage, p.facts]
	}
	same_page = |f| {
		yours = { ..f.model, lifts: { ..f.model.lifts, mode: Yours } }
		!(Theme.full(f.model.win.w)) or LiftFacts.page(f.model) == LiftFacts.page(yours)
	}
	List.len(open) > 0 and List.all(open, same_cards) and List.all(open, same_page)
}

# The coach's picks list in the coach's order under the heading that
# names the day and the ask, with the left-out line; each row its name
# and its fact line, the athlete's own name for a lift they log; beside the
# coach panel at its narrowest the heading is the day alone and the
# left-out line is not shown, and every row still shows unscrolled.
expect {
	of = |f| (LiftList.view(f.model, GateKit.measure, (LiftFacts.page(f.model)).list)).shown
	heads = |f| List.keep_oks(
		of(f),
		|s| match s.item.kind {
			Head(t, _) => Ok(t)
			_ => Err(Row)
		},
	)
	rows = |f| List.keep_oks(
		of(f),
		|s| match s.item.kind {
			Pick(p) => Ok("${p.name} | ${p.fact}")
			_ => Err(Head)
		},
	)
	tops = List.keep_if(GateLifts.picks_models, |f| Str.ends_with(f.name, " picks at ${GateKit.size_name(f.model.win)}"))
	List.len(tops) > 0
		and List.all(
			tops,
			|f| {
				want = ["Barbell Squat | not logged yet", "Goblet Squat | last logged 22 Oct", "Bulgarian Split Squat | not logged yet", "Glute Bridge | last logged 4 Nov"]
				hs = if (Theme.narrow(f.model.win.w)) ["the coach's picks, 13 Nov", "left out: 2 that need a leg-press machine, which your gym doesn't have"] else ["the coach's picks, 13 Nov - you asked: \"something for my legs\"", "left out: 2 that need a leg-press machine, which your gym doesn't have"]
				heads(f) == hs and rows(f) == want
			},
		)
}

# The numbers card of a pick never logged says the coach's reason, what it
# needs, that it is not logged yet and how to log it, by the library's
# name; a logged pick shows its lift's numbers under the reason; an
# exercise the find field opened says it is no pick. No line under a pick
# suggests a weight, a set or a rep, and none calls a pick safe or best.
expect {
	at = |tag| (List.find_first(GateLifts.picks_models, |f| Str.ends_with(f.name, " picks ${tag}at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	lines = |f| List.map((LiftFacts.card(f.model, GateKit.measure, LiftFacts.page(f.model))).lines, |l| l.text)
	joined = |f| Str.join_with(lines(f), " ")
	never = joined(at(""))
	logged = lines(at("with a logged pick and a mistake "))
	library = joined(at("from the library "))
	clean = |t| !(Str.contains(t, " kg")) and !(Str.contains(t, " lb")) and !(Str.contains(t, "safe")) and !(Str.contains(t, "best"))
	Str.contains(never, "coach: the same squat as your Goblet Squat") and Str.contains(never, "needs: a barbell") and Str.contains(never, "not logged yet") and Str.contains(never, "\"Barbell Squat\" on one line") and clean(never)
		and List.contains(logged, "Goblet Squat") and List.any(logged, |t| Str.starts_with(t, "coach: you already log it")) and List.any(logged, |t| Str.starts_with(t, "last time,"))
		and Str.contains(library, "from the library, not a pick") and !(Str.contains(library, "coach:"))
}

# Before any ask the one card says what fills it, in the coach's way with a
# coach and the library's and the terminal's without one, under a lead that
# names no coach where none is set up; an ask that left everything out
# holds its heading and its left-out line, and nothing more.
expect {
	at = |tag| (List.find_first(GateLifts.picks_models, |f| Str.ends_with(f.name, " picks ${tag}at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	said = |f| Str.join_with(List.map(Strength.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	with_coach = at("before any ask with a coach ")
	without = at("before any ask ")
	nothing = at("with nothing to pick ")
	Strength.lone(with_coach.model) and Strength.lone(without.model) and Strength.lone(nothing.model)
		and Str.contains(said(with_coach), "ask the coach in your own words") and !(Str.contains(said(with_coach), "stride exercises"))
		and Str.contains(said(with_coach), "lifts - exercises the coach picks for you") and Str.contains(said(without), "lifts - every exercise in the library, by name") and !(Str.contains(said(without), "the coach picks"))
		and Str.contains(said(without), "press / to look through every exercise") and Str.contains(said(without), "stride exercises pull") and !(Str.contains(said(without), "stride suggest"))
		and Str.contains(said(nothing), "left out: everything for your legs") and !(Str.contains(said(nothing), "not logged yet"))
}

# A pick never logged whose movement the window's library lacks says so on
# the stage and charts nothing: it has no sets, so no words about its sets
# stand there either.
expect {
	f = (List.find_first(GateLifts.picks_models, |x| Str.ends_with(x.name, " picks with no movement in the library at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	texts = List.map(Strength.scene(f.model, GateKit.measure), |p| p.item.text)
	said = Str.join_with(texts, " ")
	Str.contains(said, "this window's library has no 3D movement") and !(List.contains(texts, LiftStage.nothing_text))
}

# At every size 500 wide or more, on both modes, the switch is drawn and a
# click on each of its options lands on that option, so an athlete on
# their own lifts can always go back to the coach's picks
expect {
	bad = List.keep_if(
		List.keep_if(GateLifts.lifts_models, |f| f.model.win.w >= 500.0),
		|f| {
			m = f.model
			c = LiftPage.mode_control(GateKit.measure, m)
			texts = List.map(Strength.scene(m, GateKit.measure), |x| x.item.text)
			at = |s| LiftPage.mode_at(GateKit.measure, m, s.box.x + s.box.w / 2.0, s.box.y + s.box.h / 2.0)
			hits = List.map_with_index(
				c.segs,
				|s, i|
					match at(s) {
						Ok(Yours) => i == 0
						Ok(Suggested) => i == 1
						Err(_) => Bool.False
					},
			)
			drawn = LiftPage.switch_shown(GateKit.measure, m) and List.len(c.segs) == 2 and List.contains(texts, "yours") and List.contains(texts, "suggested")
			!(drawn and List.all(hits, |h| h) and c.box.x + c.box.w <= Theme.right_edge(m.win.w) + 0.01)
		},
	)
	dbg List.map(bad, |f| f.name)
	List.is_empty(bad)
}

# A lift shown by its closest movement, at every size the gate checks, the
# coach panel's shares included: the stage writes its three lines whole,
# each line inside the room and every one above the body's room; no text
# of the page enters the body's room; the stage names no mistake to watch
# for; and the numbers card's title is the lift's own name, with no line
# naming the movement or its muscles as the lift's.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| Str.contains(f.name, " shown by the closest at ")),
	|f| {
		m = f.model
		st = LiftStage.stage(m, GateKit.measure)
		meets = |a, b| a.x < b.x + b.w - 0.01 and b.x < a.x + a.w - 0.01 and a.y < b.y + b.h - 0.01 and b.y < a.y + a.h - 0.01
		lines = match DemoCatalog.closest_of(GateLifts.closest_lift, "") {
			Ok(c) => DemoCatalog.closest_lines(GateLifts.closest_lift, c)
			Err(_) => []
		}
		said = (LiftFacts.card(m, GateKit.measure, LiftFacts.page(m))).lines
		head_bottom = st.room.y + ((List.last(st.head)).map_ok(|h| h.y + LiftStage.said_pitch) ?? 0.0)
		match st.lay {
			Ok(l) =>
				List.len(lines) == 3 and Str.join_with(List.map(st.head, |h| h.text), " ") == Str.join_with(lines, " ")
					and List.all(st.head, |h| GateKit.measure(h.text, LiftStage.said_size, Prose) <= st.room.w + 0.01)
					and head_bottom <= l.picture.y + 0.01 and l.fit.h >= 40
					and List.all(Strength.scene(m, GateKit.measure), |p| !(meets(p.box, l.picture)))
					and List.all(l.lines, |ln| ln.text != DemoStage.watch_text)
					and (List.first(said)).map_ok(|ln| Str.starts_with(GateLifts.closest_lift, ln.text)) == Ok(Bool.True)
					and List.all(said, |ln| !(Str.starts_with(ln.text, "shown:"))) and List.all(said, |ln| ln.text != LiftFacts.muscles_text)
			Err(_) => Bool.False
		}
	},
)
