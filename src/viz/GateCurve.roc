import core.Bus
import Chart
import Curve
import Db
import Theme
import GateKit
import Ui

GateCurve :: [].{
	# The power view's gate: its fixtures here, its expects below the block,
	# on the athletes, faces, sizes and judges of GateKit.

	# ── the power view's fixtures ───────────────────────────────────────────
	power_rungs : List({ rung : Str, secs : I64, share : F32 })
	power_rungs = [{ rung: "5s", secs: 5, share: 3.2 }, { rung: "15s", secs: 15, share: 2.2 }, { rung: "30s", secs: 30, share: 1.7 }, { rung: "1min", secs: 60, share: 1.35 }, { rung: "5min", secs: 300, share: 1.1 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "20min", secs: 1200, share: 1.0 }, { rung: "60min", secs: 3600, share: 0.92 }]

	pace_rungs : List({ rung : Str, secs : I64, share : F32 })
	pace_rungs = [{ rung: "5min", secs: 300, share: 1.06 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "20min", secs: 1200, share: 1.0 }]

	# One power view per curve key and range. The range picks the story: 30
	# days gained on the window before with a usable fit, so no test is due;
	# 60 days fell back from the window before with a fit through steady
	# efforts, so a test is due; 90 days moved both ways with a marked test
	# in force.
	curve_model : Ui.Model, GateKit.Athlete, Str, I64 -> Ui.Model
	curve_model = |base, a, key, days| {
		pace = Str.starts_with(key, "pace:")
		ladder = if (pace) pace_rungs else power_rungs
		b = GateKit.base_of(key)
		n = List.len(ladder)
		rec = |r| r.share * b
		prs = List.map(ladder, |r| { secs: r.secs, w: GateKit.round_i(rec(r)) })
		now_share = |i| if (days == 30) (if (i + 2 >= n) 1.0 else 0.9) else if (days == 60) (if (i < 4) 0.86 - 0.01 * U64.to_f32(i) else 0.85) else if (i % 2 == 0) 0.93 else 0.97
		prev_share = |i| if (days == 30) 0.88 else if (days == 60) 0.95 else if (i % 3 == 0) 0.99 else 0.94
		pt = |r, share| { dur_s: r.secs, watts: I64.to_f32(GateKit.round_i(rec(r) * share)) }
		curve = List.map_with_index(ladder, |r, i| pt(r, now_share(i)))
		prev = List.map_with_index(ladder, |r, i| pt(r, prev_share(i)))
		r20 = rec({ rung: "20min", secs: 1200, share: 1.0 })
		fit =
			if days == 30 {
				band = Curve.d_prime_band(Str.drop_prefix(Bus.curve_base(key), "pace:"))
				{ cp: if (pace) r20 * 0.96 / 1000.0 else r20 * 0.96, w_prime: if (pace) (band.lo + band.hi) / 2.0 else 15000.0, r2: 0.95, points: 4.0, ok: Bool.True }
			} else {
				{ cp: if (pace) r20 * 0.9 / 1000.0 else r20 * 0.9, w_prime: if (pace) 2.0 else 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
			}
		test = if (days == 90) { value: if (pace) r20 * 0.95 / 1000.0 else r20 * 0.95, kind: "cp3-12", date: "2026-10-27" } else { value: 0.0, kind: "none", date: "none" }
		{
			..base,
			view: 1,
			units: a.units,
			curve_family: key,
			curve_keys: GateKit.curve_keys_of(a),
			est_power: [],
			curve_days: days,
			curve_shown: { fam: key, days },
			prs,
			curve,
			curve_prev: prev,
			curve_info: { fit, test, thr: if (pace) r20 * 0.95 / 1000.0 else r20 * 0.95, thr_known: Bool.True, from_test: days == 90, why: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0 },
		}
	}

	curve_models : List({ name : Str, model : Ui.Model })
	curve_models =
		List.join(
			List.map(
				GateKit.athletes,
				|a| {
					keys = GateKit.curve_keys_of(a)
					List.join(
						List.map(
							GateKit.sizes,
							|sz| {
								base = GateKit.athlete_model(a, sz)
								List.join(List.map(List.concat(keys.power, keys.pace), |key| List.map([30, 60, 90], |days| { name: "${a.name} power ${key} ${I64.to_str(days)}d at ${GateKit.size_name(sz)}", model: curve_model(base, a, key, days) })))
							},
						),
					)
				},
			),
		)

	# Power curves of sports outside every family under long Strava names,
	# beside a ride and a row, at every range and size: their chip widens to
	# hold the name in plain words and the title carries it too
	long_sports : List(Str)
	long_sports = ["StandUpPaddling", "HighIntensityIntervalTraining"]

	long_models : List({ name : Str, model : Ui.Model })
	long_models = {
		a = { name: "long names", units: Metric, sports: [{ sport: "Ride", sessions: 100 }, { sport: "Rowing", sessions: 80 }] }
		List.join(
			List.map(
				GateKit.sizes,
				|sz| List.join(
					List.map(
						long_sports,
						|key| List.map([30, 60, 90], |days| { name: "${a.name} power ${key} ${I64.to_str(days)}d at ${GateKit.size_name(sz)}", model: { ..curve_model(GateKit.athlete_model(a, sz), a, key, days), curve_keys: { power: List.concat(["Ride", "Rowing"], long_sports), pace: ["pace:Rowing"], settings: [] } } }),
					),
				),
			),
		)
	}

	# The rows' and the card's other strings, on every 90-day fixture. "new
	# athlete": no threshold yet, nothing in the window before, and no best
	# ever past 5 minutes, so the card says how to get a threshold (on foot,
	# both ways), the legend names the empty window before, and every longer
	# row says what it lacks. "mixed rows": the first row level within a
	# watt, the second with a best only in the window before and the third
	# only in this one. "too few for a fit": the engine found too few bests
	# to fit and no test is in force, so the card asks for one, and the rows
	# from 20 minutes have bests only from before both windows. "test under
	# the derivation": the test in force is lower than the 60-day derivation,
	# so the card credits the derivation. "threshold unread": the engine's
	# answer lacked the threshold, so the card says it could not be read.
	story_models : List({ name : Str, model : Ui.Model })
	story_models =
		List.join(
			List.map(
				List.keep_if(List.concat(curve_models, long_models), |c| c.model.curve_days == 90),
				|c| {
					m = c.model
					keep5 = |pts| List.keep_if(pts, |p| p.dur_s <= 300)
					prev5 = match List.find_first(m.curve_prev, |q| q.dur_s == 300) {
						Ok(q) => q.watts
						Err(_) => 0.0
					}
					level = List.map(m.curve, |p| if (p.dur_s == 300 and prev5 > 0.0) { ..p, watts: prev5 + 1.0 } else p)
					[
						{ name: "${c.name} new athlete", model: { ..m, prs: List.map(m.prs, |pr| if (pr.secs <= 300) pr else { ..pr, w: 0 }), curve: keep5(m.curve), curve_prev: [], curve_info: { ..m.curve_info, thr: 0.0, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False } } },
						{ name: "${c.name} mixed rows", model: { ..m, curve: List.keep_if(level, |p| p.dur_s != 600), curve_prev: List.keep_if(m.curve_prev, |p| p.dur_s != 1200) } },
						{ name: "${c.name} too few for a fit", model: { ..m, curve: List.keep_if(m.curve, |p| p.dur_s < 1200), curve_prev: List.keep_if(m.curve_prev, |p| p.dur_s < 1200), curve_info: { ..m.curve_info, fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 1.0, ok: Bool.True }, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False } } },
						{ name: "${c.name} test under the derivation", model: { ..m, curve_info: { ..m.curve_info, test: { ..m.curve_info.test, value: m.curve_info.thr * 0.9 }, from_test: Bool.False } } },
						{ name: "${c.name} threshold unread", model: { ..m, curve_info: { ..m.curve_info, thr_known: Bool.False } } },
					]
				},
			),
		)
}

# the power view's gate: every curve and range of every athlete, sports
# under long Strava names, and the story fixtures' other strings, at every
# size, in the brand faces and in the built-in face; no text over a chip,
# a card it does not belong to, a labelled dot or a key's sample
expect GateKit.failures(|m| GateKit.judge(Curve.owned(m, GateKit.measure), Curve.marks(m, GateKit.measure)), List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models])) == []
expect GateKit.failures(|m| GateKit.judge(Curve.owned(m, GateKit.builtin_measure), Curve.marks(m, GateKit.builtin_measure)), List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models])) == []

# the gate above judges the strings it claims to: a run's two ways to a
# threshold, both test-due lines (bests not flat out, too few to fit), a
# threshold that could not be read, a test that set the threshold and one
# under the derivation, a usable fit with its critical power, the empty
# window before, a change that reads the same, a headline that names what
# held, what fell and what rose and one with nothing to compare, the
# advice on what would lift the curve, and both long sport names in plain
# words are all on screen somewhere, a wrapped sentence read across its
# lines
expect {
	models = List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models])
	words = |f| Str.join_with(List.map(Curve.scene(f.model, GateKit.measure), |p| p.item.text), " ")
	all = List.map(models, words)
	shows = |s| List.any(all, |t| Str.contains(t, s))
	shows("No threshold pace yet - run 20 minutes")
		and shows("Test due: your 5, 10 and 20-minute bests of the last 60 days were not flat out") and shows("Test due: too few hard 5 to 20-minute efforts in the last 90 days")
		and shows("set by your test on 10-27")
		and shows("- no test due. Critical power ")
		and shows("the 90 days before: no runs with a recorded pace")
		and List.any(models, |f| List.any(Curve.scene(f.model, GateKit.measure), |p| p.item.text == "same"))
		and (shows(" is where it was.") or shows(" are where they were.") or shows(" held at ")) and shows(" is down") and shows(" is up") and shows(" is faster")
		and shows("Nothing in the 90 days before to compare with")
		and shows("would bring the") and shows("would put a best on the curve")
		and shows("Your FTP could not be read from stride")
		and shows("from your best 20 minutes of the last 60 days, higher than your test on 10-27")
		and shows("stand up paddling")
		and shows("high intensity interval training")
}

# On the power view, in both faces at every size: both windows' lines and
# the labelled points lie inside the plot, the durations run left to right
# and each stands under its rung, the threshold's level lies inside the
# plot, every value label carries its unit, the table's cells sit
# right-aligned on the columns every row shares, and the table's notes end
# inside their card.
expect {
	models = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| Curve.has_records(f.model))
	ok = |measure|
		List.all(
			models,
			|f| {
				s = Curve.story(f.model, measure)
				p = s.plot
				placed = Curve.scene(f.model, measure)
				inside = |q| q.x >= p.x - 0.01 and q.x <= p.x + p.w + 0.01 and q.y >= p.y - 0.01 and q.y <= p.y + p.h + 0.01
				lines = List.all(List.concat(s.now, s.before), inside) and List.all(s.points, |q| inside(q.at))
				order = List.all(List.map2(List.drop_first(s.xs, 1), List.drop_last(s.xs, 1), |b, a| b.x > a.x), |b| b)
				level =
					match s.thr {
						Ok(t) => t.y >= p.y - 0.01 and t.y <= p.y + p.h + 0.01
						Err(_) => Bool.True
					}
				units = List.all(s.points, |q| Str.contains(q.text, " "))
				at = |t, x, y| List.any(placed, |q| q.item.text == t and (q.box.x + q.box.w - x).abs() < 0.6 and (q.box.y - y).abs() < 0.6)
				cols = List.all(s.rows, |r| at(r.now, s.cols.now_x, r.y) and at(r.prev, s.cols.prev_x, r.y) and at(r.change.text, s.cols.chg_x, r.y))
				notes = s.advice_y + U64.to_f32(List.len(s.advice)) * Curve.note_pitch <= s.side.y + s.side.h
				lines and order and level and units and cols and notes and p.w > 0.0 and p.h > 0.0
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# A curve asked for but not loaded yet (a chip clicked, 1/2/3 pressed or a
# directive applied while its data is on its way) changes nothing the view
# draws but the loading note: the pills, the title, the units, the colour,
# the threshold and the data all stay those of the curve on screen
# (Ui.Model.curve_shown) until the asked curve's data replaces it whole.
expect {
	models = List.take_first(GateCurve.curve_models, 12)
	List.all(
		models,
		|f| {
			on_screen = { ..f.model, reloading: Bool.True }
			asked = if (f.model.curve_family == "pace:Rowing") "pace:Run" else "pace:Rowing"
			pending = { ..on_screen, curve_family: asked, curve_days: if (f.model.curve_days == 30) 90 else 30 }
			Curve.owned(pending, GateKit.measure) == Curve.owned(on_screen, GateKit.measure)
				and Curve.marks(pending, GateKit.measure) == Curve.marks(on_screen, GateKit.measure)
				and Curve.shapes(pending, GateKit.measure) == Curve.shapes(on_screen, GateKit.measure)
		},
	)
}

# The table holds the durations the chart and its sentence use, in both
# faces at every size: where it sits beside the chart, a row for every rung
# the chart plots; under the chart, where fewer rows fit, a row for each
# duration the headline on screen names, or as many of them as fit.
expect {
	models = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| Curve.has_records(f.model))
	ok = |measure|
		List.all(
			models,
			|f| {
				s = Curve.story(f.model, measure)
				said = Str.join_with(s.head, " ")
				rowed = |secs| List.any(s.rows, |r| r.name == Curve.row_name(secs))
				named = List.keep_if(s.xs, |x| Curve.names_secs(said, x.secs))
				plotted = Theme.narrow(f.model.win.w) or List.all(s.xs, |x| rowed(x.secs))
				plotted and (List.all(named, |x| rowed(x.secs)) or List.all(s.rows, |r| List.any(named, |x| Curve.row_name(x.secs) == r.name)))
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# This window's line wears its sport's colour at every setting a curve key
# names, never the colour of a sport no family holds.
expect {
	keys = List.concat(["Ride@indoor", "Ride@outdoor", "Rowing@water", "Rowing@erg", "pace:Run@treadmill", "pace:Swim@open water", "RowingOnWater"], List.map(GateCurve.curve_models, |f| f.model.curve_shown.fam))
	List.all(keys, |k| Chart.color(Curve.now_role(k)) == Theme.sport_color(Str.drop_prefix(Bus.curve_base(k), "pace:")) and Chart.color(Curve.now_role(k)) != Theme.sport_color("NoSuchSport"))
		and Chart.color(Curve.now_role("Ride@indoor")) == Theme.sport_color("Ride") and Chart.color(Curve.now_role("Rowing@water")) == Theme.sport_color("Rowing")
}
