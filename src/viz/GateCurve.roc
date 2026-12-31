import Chrome
import "fixtures/doctor-told.json" as doctor_told : Str
import "fixtures/doctor-unjudged.json" as doctor_unjudged : Str
import core.Sports
import core.Bus
import core.Say
import Chrome
import BestsNote
import Chart
import Curve
import Db
import Theme
import GateKit
import Labels
import StateCurve
import Ui

GateCurve :: [].{
	# The power view's gate: its fixtures here, its expects below the block,
	# on the athletes, faces, sizes and judges of GateKit.

	# ── the power view's fixtures ───────────────────────────────────────────
	power_rungs : List({ rung : Str, secs : I64, share : F32 })
	power_rungs = [{ rung: "5s", secs: 5, share: 3.2 }, { rung: "15s", secs: 15, share: 2.2 }, { rung: "30s", secs: 30, share: 1.7 }, { rung: "1min", secs: 60, share: 1.35 }, { rung: "5min", secs: 300, share: 1.1 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "15min", secs: 900, share: 1.015 }, { rung: "20min", secs: 1200, share: 1.0 }, { rung: "60min", secs: 3600, share: 0.92 }]

	pace_rungs : List({ rung : Str, secs : I64, share : F32 })
	pace_rungs = [{ rung: "5min", secs: 300, share: 1.06 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "20min", secs: 1200, share: 1.0 }]

	# The engine's answer that a test is due for a curve's threshold, with
	# its reason and the step it names for the curve's sport (Health.test_due
	# in the engine), as `stride power-curve` and `pace-curve` give it
	due_of : Str, Str -> Db.Due
	due_of = |key, reason| {
		verb = Curve.effort_verb(key)
		noun = if (verb == "go") "session" else verb
		next =
			if (verb == "swim") "a 400 m and a 200 m swum flat out set a new one"
			else if (Curve.is_pace(key)) "a 20-minute ${noun} as hard as you can hold, without stopping, sets a new threshold pace"
			else "a 20-minute ${noun} as hard as you can hold sets a new FTP"
		{ due: Bool.True, code: "no_hard_effort", reason, next }
	}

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
		# each rung's place for the stories' shares: its index among the
		# rungs but the 15-minute one, which takes the place of the 20-minute
		# rung after it and moves with it, so a story reads the same with and
		# without that rung
		n = List.len(List.keep_if(ladder, |r| r.secs != 900))
		place = |r, i| if (r.secs > 900 and List.any(ladder, |x| x.secs == 900)) i - 1 else i
		rec = |r| r.share * b
		prs = List.map(ladder, |r| { secs: r.secs, w: GateKit.round_i(rec(r)) })
		now_share = |i| if (days == 30) (if (i + 2 >= n) 1.0 else 0.9) else if (days == 60) (if (i < 4) 0.86 - 0.01 * U64.to_f32(i) else 0.85) else if (i % 2 == 0) 0.93 else 0.97
		prev_share = |i| if (days == 30) 0.88 else if (days == 60) 0.95 else if (i % 3 == 0) 0.99 else 0.94
		# a best as the curve carries it: whole watts, or the fixture's whole
		# millimetres per second as the speed in m/s
		pt = |r, share| { dur_s: r.secs, watts: I64.to_f64(GateKit.round_i(rec(r) * share)) / (if (pace) 1000.0 else 1.0) }
		curve = List.map_with_index(ladder, |r, i| pt(r, now_share(place(r, i))))
		prev = List.map_with_index(ladder, |r, i| pt(r, prev_share(place(r, i))))
		r20 = rec({ rung: "20min", secs: 1200, share: 1.0 })
		fit =
			if days == 30 {
				band = Curve.d_prime_band(Str.drop_prefix(Bus.curve_base(key), "pace:"))
				{ cp: F32.to_f64(if (pace) r20 * 0.96 / 1000.0 else r20 * 0.96), w_prime: if (pace) (band.lo + band.hi) / 2.0 else 15000.0, r2: 0.95, points: 4.0, ok: Bool.True }
			} else {
				{ cp: F32.to_f64(if (pace) r20 * 0.9 / 1000.0 else r20 * 0.9), w_prime: if (pace) 2.0 else 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
			}
		test = if (days == 90) { value: if (pace) r20 * 0.95 / 1000.0 else r20 * 0.95, kind: "cp3-12", date: "2026-10-27" } else { value: 0.0, kind: "none", date: "none" }
		# the engine's answer for a weak fit with no test in force: due
		due = if (days == 60) due_of(key, "your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate") else Db.no_due
		{
			..base,
			view: 1,
			units: a.units,
			curve: {
				..base.curve,
				family: key,
				keys: GateKit.curve_keys_of(a),
				est_power: [],
				days: days,
				shown: { fam: key, days },
				prs,
				pts: curve,
				prev: prev,
				info: { fit, test, thr: F32.to_f64(if (pace) r20 * 0.95 / 1000.0 else r20 * 0.95), thr_known: Bool.True, from_test: days == 90, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0, told: Bool.False, told_words: [], tell: Bool.False, unjudged: Bool.False, due },
			},
		}
	}

	# the model with its power view state changed by `f`
	curved : Ui.Model, (StateCurve.State -> StateCurve.State) -> Ui.Model
	curved = |m, f| { ..m, curve: f(m.curve) }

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
						|key| List.map([30, 60, 90], |days| { name: "${a.name} power ${key} ${I64.to_str(days)}d at ${GateKit.size_name(sz)}", model: curved(curve_model(GateKit.athlete_model(a, sz), a, key, days), |t| { ..t, keys: { power: List.concat(["Ride", "Rowing"], long_sports), pace: ["pace:Rowing"], settings: [] } }) }),
					),
				),
			),
		)
	}

	# A curve the engine answered with no threshold, its reason and what sets
	# one in its own words, its fit absent for want of a hard effort, and
	# bests read between a sparse recording's samples: the note's fullest
	# state, a status, two bullets with a command and values in them, and a
	# data note.
	reasoned : Ui.Model -> Ui.Model
	reasoned = |m| {
		pace = Str.starts_with(m.curve.family, "pace:")
		why = if (pace) "best 20 minutes 6:40 ${Curve.col_unit("pace:Run", Metric)}, with 0:00 above zone 3 at most; a threshold pace needs 5:00 there in one of them" else "best 20 minutes 108 W, with 0:10 above zone 3 at most; an FTP needs 5:00 there in one of them"
		next = if (pace) "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> 5k`" else "one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride mark <id> ftp20`"
		span = if (pace) "Your recordings have few points, so these bests are measured over 5:13, 10:06 and 20:17 of moving time rather than exactly 5, 10 and 20 minutes." else ""
		{ ..m, curve: { ..m.curve, info: { ..m.curve.info, thr: 0.0, why, next, easy_only: Bool.True, span_note: span, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False, fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 3.0, ok: Bool.True } } } }
	}

	# A curve whose threshold a told effort sets (ADR 0032): no test in force,
	# the engine naming the threshold's source as told, and doctor's answer
	# for an athlete who told stride a run and an erg piece, whose rows name
	# where each told threshold comes from.
	told : Ui.Model -> Ui.Model
	told = |m| { ..m, health: { ..m.health, read: Db.parse_health(doctor_told) }, curve: { ..m.curve, info: { ..m.curve.info, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False, told: Bool.True } } }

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
				List.keep_if(List.concat(curve_models, long_models), |c| c.model.curve.days == 90),
				|c| {
					m = c.model
					keep5 = |pts| List.keep_if(pts, |p| p.dur_s <= 300)
					prev5 = match List.find_first(m.curve.prev, |q| q.dur_s == 300) {
						Ok(q) => q.watts
						Err(_) => 0.0
					}
					# a whole watt, or a millimetre per second, above the best before
					step = if (Str.starts_with(m.curve.family, "pace:")) 0.001 else 1.0
					level = List.map(m.curve.pts, |p| if (p.dur_s == 300 and prev5 > 0.0) { ..p, watts: prev5 + step } else p)
					[
						{ name: "${c.name} new athlete", model: { ..m, curve: { ..m.curve, prs: List.map(m.curve.prs, |pr| if (pr.secs <= 300) pr else { ..pr, w: 0 }), pts: keep5(m.curve.pts), prev: [], owed: List.keep_if([Curve.told_sport(m.curve.shown.fam)], |s| s != ""), info: { ..m.curve.info, thr: 0.0, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False } } } },
						{ name: "${c.name} mixed rows", model: { ..m, curve: { ..m.curve, pts: List.keep_if(level, |p| p.dur_s != 600), prev: List.keep_if(m.curve.prev, |p| p.dur_s != 1200) } } },
						{ name: "${c.name} too few for a fit", model: { ..m, curve: { ..m.curve, pts: List.keep_if(m.curve.pts, |p| p.dur_s < 1200), prev: List.keep_if(m.curve.prev, |p| p.dur_s < 1200), info: { ..m.curve.info, fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 1.0, ok: Bool.True }, test: { value: 0.0, kind: "none", date: "none" }, from_test: Bool.False, due: GateCurve.due_of(c.model.curve.family, "stride has fewer than two of your 5, 10 and 20-minute bests from the last 90 days, so it can't check your ${if (Curve.is_pace(c.model.curve.family)) "threshold pace" else "FTP"} yet") } } } },
						{ name: "${c.name} test under the derivation", model: { ..m, curve: { ..m.curve, info: { ..m.curve.info, test: { ..m.curve.info.test, value: F64.to_f32_wrap(m.curve.info.thr * 0.9) }, from_test: Bool.False } } } },
						{ name: "${c.name} threshold unread", model: { ..m, curve: { ..m.curve, info: { ..m.curve.info, thr_known: Bool.False } } } },
						{ name: "${c.name} engine reason", model: reasoned(m) },
						{ name: "${c.name} engine reason scrolled", model: curved(reasoned(m), |t| { ..t, bests_off: 4 }) },
						{ name: "${c.name} told threshold", model: told(m) },
					]
				},
			),
		)
}

# the power view's gate: every curve and range of every athlete, sports
# under long Strava names, and the story fixtures' other strings, at every
# size, in the brand faces and in the built-in face, each model in the
# face it is measured in; no text over a chip, a card it does not belong
# to, a labelled dot or a key's sample
expect GateKit.failures(|m| GateKit.judge(Curve.owned(m, GateKit.measure), Curve.marks(m, GateKit.measure)), List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models])) == []
expect GateKit.failures(|m| GateKit.judge(Curve.owned(m, GateKit.builtin_measure), Curve.marks(m, GateKit.builtin_measure)), List.map(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| { ..f, model: GateKit.builtin_model(f.model) })) == []

# the gate above judges the strings it claims to: a run's two ways to a
# threshold, both test-due lines (bests not flat out, too few to fit), a
# threshold that could not be read, a test that set the threshold and one
# under the derivation, a usable fit with its critical power, the engine's
# reason and what sets a threshold with its command, a sparse recording's
# note, the empty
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
	shows("No threshold pace yet") and shows("Run 20 minutes without stopping twice within 60 days")
		and shows("Test due: FTP now ") and shows("Your 5, 10 and 20-minute bests of the last 90 days were not flat out by heart rate.") and shows("Stride has fewer than two of your 5, 10 and 20-minute bests from the last 90 days")
		and shows("Set by your test on 10-27.")
		and shows("no test due") and shows("Critical power ")
		and shows("a 5K test you mark - in a terminal: stride mark <id> 5k") and shows("a 20-minute test you mark - in a terminal: stride mark <id> ftp20") and shows("Your recordings have few points, so these bests are measured over 5:13")
		and shows("the 90 days before: no runs with a recorded pace")
		and List.any(models, |f| List.any(Curve.scene(f.model, GateKit.measure), |p| p.item.text == "same"))
		and (shows(" is where it was.") or shows(" are where they were.") or shows(" held at ")) and shows(" is down") and shows(" is up") and shows(" is faster")
		and shows("Nothing in the 90 days before to compare with")
		and (shows("so the curve is flat from") or shows("Every duration from") or shows("Nothing fell against") or shows("so the curve has none there"))
		and shows("Your FTP could not be read from stride")
		and shows("From your best 20 minutes of the last 60 days, higher than your test on 10-27.")
		and shows("stand up paddling")
		and shows("high intensity interval training")
}

# On the power view, in both faces at every size: both windows' lines and
# the labelled points lie inside the plot, the durations run left to right
# and each stands under its rung, the threshold's level lies inside the
# plot, every value label carries its unit, the table's cells sit
# right-aligned on the columns every row shares, and the table's notes end
# inside their card; each part judged where the view draws it, the chart
# and the card each giving way on a window too short for both (the
# expect on Curve.hidden_line holds the line in their place).
expect {
	models = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| Curve.has_records(f.model))
	ok = |measure, fs|
		List.all(
			fs,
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
				foot = s.side.y + s.side.h
				notes = List.all(s.advice, |a| a.y + Curve.note_pitch <= foot + 0.01) and List.all(s.note, |n| n.y + n.row.h <= foot + 0.01) and List.all(s.rules, |y| y <= foot)
				chart = if (s.hidden == Drawn) lines and order and level and units and p.w > 0.0 and p.h > 0.0 else Bool.True
				card = if (s.hidden == Both) Bool.True else cols and notes
				chart and card
			},
		)
	ok(GateKit.measure, models) and ok(GateKit.builtin_measure, List.map(models, |f| { ..f, model: GateKit.builtin_model(f.model) }))
}

# On the power view, in both faces at every size, beside the coach panel
# included: no point's value stands on the threshold's dashed level.
expect {
	models = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| Curve.has_records(f.model))
	on_level = |measure, f| {
		s = Curve.story(f.model, measure)
		values = List.map(s.points, |q| q.text)
		placed = Curve.scene(f.model, measure)
		List.keep_oks(placed, |p| if (List.contains(values, p.item.text) and List.any(Curve.level_box(s), |b| Labels.intersects(p.box, b))) Ok("${f.name}: '${p.item.text}' stands on the threshold's level") else Err(Clear))
	}
	List.join(List.map(models, |f| on_level(GateKit.measure, f))) == [] and List.join(List.map(models, |f| on_level(GateKit.builtin_measure, { ..f, model: GateKit.builtin_model(f.model) }))) == []
}

# Every point's value stands by its dot on the default window, on a larger
# one and beside the coach panel at its opening split. A narrower view may
# leave one out where no spot by its dot is free (Labels.place).
expect {
	models = List.keep_if(GateCurve.curve_models, |f| Curve.has_records(f.model) and List.any(["500x566", "980x600", "1470x900"], |z| Str.ends_with(f.name, z)))
	missing = |f| {
		texts = List.map(Curve.scene(f.model, GateKit.measure), |p| p.item.text)
		List.keep_if((Curve.story(f.model, GateKit.measure)).points, |q| !(List.contains(texts, q.text)))
	}
	!(List.is_empty(models)) and List.all(models, |f| List.is_empty(missing(f)))
}

# A curve asked for but not loaded yet (a chip clicked, 1/2/3 pressed or a
# directive applied while its data is on its way) changes nothing the view
# draws but the loading note: the pills, the title, the units, the colour,
# the threshold and the data all stay those of the curve on screen
# (StateCurve's shown) until the asked curve's data replaces it whole.
expect {
	models = List.take_first(GateCurve.curve_models, 12)
	List.all(
		models,
		|f| {
			on_screen = { ..f.model, reloading: Bool.True }
			asked = if (f.model.curve.family == "pace:Rowing") "pace:Run" else "pace:Rowing"
			pending = { ..on_screen, curve: { ..on_screen.curve, family: asked, days: if (f.model.curve.days == 30) 90 else 30 } }
			Curve.owned(pending, GateKit.measure) == Curve.owned(on_screen, GateKit.measure)
				and Curve.marks(pending, GateKit.measure) == Curve.marks(on_screen, GateKit.measure)
				and Curve.shapes(pending, GateKit.measure) == Curve.shapes(on_screen, GateKit.measure)
		},
	)
}

# This window's line wears its sport's colour at every setting a curve key
# names, never the colour of a sport no family holds.
expect {
	keys = List.concat(["Ride@indoor", "Ride@outdoor", "Rowing@water", "Rowing@erg", "pace:Run@treadmill", "pace:Swim@open water", "RowingOnWater"], List.map(GateCurve.curve_models, |f| f.model.curve.shown.fam))
	List.all(keys, |k| Chart.color(Curve.now_role(k)) == Theme.sport_color(Str.drop_prefix(Bus.curve_base(k), "pace:")) and Chart.color(Curve.now_role(k)) != Theme.sport_color("NoSuchSport"))
		and Chart.color(Curve.now_role("Ride@indoor")) == Theme.sport_color("Ride") and Chart.color(Curve.now_role("Rowing@water")) == Theme.sport_color("Rowing")
}

# The power view by C2 and its note, in both faces at every size, every
# fixture read once at the card's top and once scrolled to its end:
#
# - nothing it writes is cut: no text ends in three dots;
# - the lead is the whole sentence at the lead's size, one step down the
#   type ladder on a Narrow view and nowhere else;
# - the chart and the bests card stand side by side with their tops and
#   bottoms level, or stacked at the content's width;
# - the card holds a row for every rung the chart plots, and every row can
#   be shown: where they fit all show from the top, else at least one
#   shows and its last offset shows the final row;
# - no text in the card wears gold, the status's dot wears its tone's
#   colour, the note keeps at most two bullets, and its rows stand under
#   the hairline.
expect {
	models = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| Curve.has_records(f.model))
	ok = |measure, fs|
		List.all(
			fs,
			|f| {
				m = f.model
				s = Curve.story(m, measure)
				placed = Curve.scene(m, measure)
				whole = List.all(placed, |p| !(Str.ends_with(p.item.text, "...")) and !(Str.ends_with(p.item.text, "…")))
				said = Curve.head_text(m.curve.shown.fam, m.units, m.curve.shown.days, Curve.model_bests(m), m.curve.info.bests, m.curve.info.eff)
				lead = Str.join_with(s.head, " ") == said and s.lead == Theme.lead_size(m.win.w) and List.all(placed, |p| !(List.contains(s.head, p.item.text)) or p.item.size == s.lead)
				arranged =
					if s.stacked {
						s.chart.x == s.side.x and s.chart.w == s.side.w and s.chart.y + s.chart.h < s.side.y
					} else {
						s.chart.y == s.side.y and s.chart.y + s.chart.h == s.side.y + s.side.h and s.chart.x + s.chart.w < s.side.x
					}
				reach =
					List.len(Curve.table_rows(Curve.model_bests(m))) == List.len(List.keep_if(s.xs, |x| x.secs != Curve.card_skips))
						and !(List.any(s.rows, |r| r.name == Curve.row_name(Curve.card_skips)))
						and (s.hidden == Both or s.scroll.shown >= 1)
						and (
							if s.scroll.shown == s.scroll.total and s.scroll.off == 0 {
								Bool.True
							} else {
								end = Curve.story({ ..m, curve: { ..m.curve, bests_off: 1000000 } }, measure)
								end.scroll.off > 0 and end.scroll.off + end.scroll.shown == end.scroll.total
							}
						)
				c = s.side
				in_card = |b| b.x >= c.x and b.y >= c.y and b.x + b.w <= c.x + c.w and b.y + b.h <= c.y + c.h
				plain = List.all(placed, |p| !(in_card(p.box)) or p.item.color != Theme.gold_c)
				dot = List.all(List.take_first(s.note, 1), |n| List.all(n.row.dots, |d| d.color == BestsNote.tone_c(s.said.tone) or d.r < 2.0))
				under = List.all(s.rules, |y| List.all(s.note, |n| n.y > y))
				whole and lead and arranged and (s.stacked == (s.side.x == s.chart.x)) and reach and plain and dot and under and List.len(s.said.bullets) <= 2
			},
		)
	ok(GateKit.measure, models) and ok(GateKit.builtin_measure, List.map(models, |f| { ..f, model: GateKit.builtin_model(f.model) }))
}

# Beside the coach panel the pair stays side by side: in the canvas's C2
# view, 650 by 494 points, and in the views' share at the default split,
# every curve on record, once per unit system, keeps the chart at the
# left and the bests card at the right in both faces, and the note's status line shows
# without a scroll in the faces the window ships with.
expect {
	sizes = List.concat([{ w: 650.0, h: 494.0 }], List.take_first(GateKit.panel_sizes, 1))
	# each curve key in each unit system once, from the first athlete who
	# has it: the layout depends on the curve and its units, not on who
	picks = List.fold(
		GateKit.athletes,
		[],
		|acc, a| {
			keys = GateKit.curve_keys_of(a)
			List.concat(acc, List.map(List.keep_if(List.concat(keys.power, keys.pace), |k| !(List.any(acc, |p| p.key == k and p.a.units == a.units))), |k| { a, key: k }))
		},
	)
	models = List.join(List.map(sizes, |sz| List.map(picks, |p| GateCurve.curve_model(GateKit.athlete_model(p.a, sz), p.a, p.key, 90))))
	status = |s| List.any(s.note, |n| List.any(n.row.dots, |d| d.r > 2.0))
	ok = |measure, shows, ms|
		List.all(
			ms,
			|m| {
				s = Curve.story(m, measure)
				!(s.stacked) and (!(shows) or status(s))
			},
		)
	!(List.is_empty(models)) and ok(GateKit.measure, Bool.True, models) and ok(GateKit.builtin_measure, Bool.False, List.map(models, GateKit.builtin_model))
}

# A threshold a told effort sets (ADR 0032) is named "told" in the key and
# the note's status, and drawn as the faded dash of a value not measured
# (Chart's Carried) rather than the dashed level; on a run's pace and an
# erg's power the note's bullets are doctor's words for the effort, split
# where doctor joins them. A curve without one draws the dashed level and
# names nothing told.
expect {
	told = List.keep_if(GateCurve.story_models, |f| Str.ends_with(f.name, " told threshold") and Curve.has_records(f.model))
	others = List.keep_if(List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models]), |f| !(Str.ends_with(f.name, " told threshold")) and Curve.has_records(f.model))
	drawn = |f| {
		s = Curve.story(f.model, GateKit.measure)
		ser = Curve.series(s, Form)
		{
			s,
			carried: List.any(
				ser,
				|x| match x {
					Carried(_) => Bool.True
					_ => Bool.False
				},
			),
			level: List.any(
				ser,
				|x| match x {
					Level(_) => Bool.True
					_ => Bool.False
				},
			),
		}
	}
	keyed = |s| List.any(s.legend, |e| Str.starts_with(e.label, "told "))
	run = ["From what you told stride: 5 km in 25:00 on 2026-11-20, through Riegel's equation carried to an hour.", "The first hard session or test replaces it."]
	words = |f| (drawn(f)).s.said.bullets
	!(List.is_empty(told))
		and List.all(
			told,
			|f| {
				d = drawn(f)
				thr = d.s.thr != Err(NoThreshold)
				!thr or (d.carried and !(d.level) and keyed(d.s) and Str.starts_with(d.s.said.status, "Told "))
			},
		)
		and List.any(told, |f| f.model.curve.shown.fam == "pace:Run" and words(f) == run)
		and List.any(told, |f| f.model.curve.shown.fam == "Rowing" and List.len(words(f)) == 2 and Str.starts_with((List.first(words(f))) ?? "", "From what you told stride: 6 km in 24:00"))
		and List.all(
			others,
			|f| {
				d = drawn(f)
				!(d.carried) and !(keyed(d.s)) and !(Str.starts_with(d.s.said.status, "Told "))
			},
		)
}

# A new athlete's curve with no threshold, in a sport setup would still ask
# a told effort for (no measured threshold ever, none told or declined),
# keeps its first bullet and says how to tell stride one recent effort in
# setup's own words, by the word its sport takes; a curve no told effort can
# set (a walk, the rows on the water) says nothing of it, and neither does a
# curve without a threshold in a sport setup no longer asks about.
expect {
	fresh = List.keep_if(GateCurve.story_models, |f| Str.ends_with(f.name, " new athlete") and Curve.has_records(f.model))
	said = |f| (Curve.story(f.model, GateKit.measure)).said.bullets
	tells = |f| List.any(said(f), |b| Str.starts_with(b, "Tell stride one recent race or best time"))
	sport = |f| Curve.told_sport(f.model.curve.shown.fam)
	asked = |f| { ..f, model: { ..f.model, curve: { ..f.model.curve, owed: [] } } }
	reasons = List.keep_if(GateCurve.story_models, |f| Str.ends_with(f.name, " engine reason") and Curve.has_records(f.model))
	!(List.is_empty(fresh))
		and List.any(fresh, |f| sport(f) != "")
		and List.all(fresh, |f| if (sport(f) == "") !(tells(f)) else List.len(said(f)) == 2 and List.last(said(f)) == Ok(BestsNote.sentence(Say.step_marked(Chrome.answers(f.model), Curve.tell_words(sport(f))))))
		and List.all(fresh, |f| !(tells(asked(f))))
		and !(List.is_empty(reasons)) and List.all(reasons, |f| !(tells(f)))
}

# the sports a told effort sets a threshold for, by the curve's key
expect Curve.told_sport("Ride") == "ride" and Curve.told_sport("Ride@indoor") == "ride" and Curve.told_sport("Rowing") == "row" and Curve.told_sport("pace:Rowing") == "row" and Curve.told_sport("Rowing@water") == "" and Curve.told_sport("RowingOnWater") == ""
expect Curve.told_sport("pace:Run") == "run" and Curve.told_sport("pace:Run@outdoor") == "run" and Curve.told_sport("pace:Run@treadmill") == "" and Curve.told_sport("pace:TrailRun") == "" and Curve.told_sport("pace:Swim") == "swim" and Curve.told_sport("pace:OpenWaterSwim") == "" and Curve.told_sport("pace:Walk") == ""

# doctor's words for a told threshold reach only the curve of its sport,
# and none arrive before doctor answers
expect {
	d = Db.parse_health(doctor_told)
	Curve.told_words_of("pace:Run", d) == ["from what you told stride: 5 km in 25:00 on 2026-11-20, through Riegel's equation carried to an hour", "the first hard session or test replaces it"]
		and Curve.told_words_of("Ride", d) == []
		and Curve.told_words_of("pace:Walk", d) == []
		and Curve.told_words_of("pace:Run", Unasked) == []
}

# doctor's words for an unjudged threshold, the item that carries the code
# `unjudged`, reach the curve of its sport as its evidence and what settles
# it, the exact `stride tell` step among them, and no other curve
expect {
	d = Db.parse_health(doctor_unjudged)
	words = Curve.unjudged_words_of("pace:Run", d)
	List.len(words) == 2
		and List.first(words).map_ok(|w| Str.starts_with(w, "from your best 20 minutes in 60 days") and Str.ends_with(w, "on runs with too little heart rate to judge them")) == Ok(Bool.True)
		and List.any(words, |w| Str.contains(w, "stride tell run"))
		and Curve.unjudged_words_of("Ride", d) == []
		and Curve.unjudged_words_of("pace:Run", Unasked) == []
}

# Where the stacked chart and the bests card do not both fit, the chart
# gives way: one line takes its place and the card keeps a row and its
# count; where the card cannot either, the line counts the bests and the
# card is not drawn. Neither card is drawn in part, in both faces, and the
# built-in face at the smallest share beside the panel meets it.
expect {
	ok = |measure, fs|
		List.all(
			List.keep_if(fs, |f| Curve.has_records(f.model)),
			|f| {
				s = Curve.story(f.model, measure)
				texts = List.map(Curve.scene(f.model, measure), |p| p.item.text)
				keys = List.map(Curve.marks(f.model, measure), |k| k.key)
				line = Curve.hidden_line(s.hidden, List.len(Curve.table_rows(Curve.model_bests(f.model))))
				match s.hidden {
					Drawn => List.contains(keys, "the chart card") and List.contains(keys, "the table card")
					Curve => List.contains(texts, line) and !(List.contains(keys, "the chart card")) and List.contains(keys, "the table card") and s.scroll.shown >= 1
					Both => List.contains(texts, line) and !(List.contains(keys, "the chart card")) and !(List.contains(keys, "the table card"))
				}
			},
		)
	all = List.join([GateCurve.curve_models, GateCurve.long_models, GateCurve.story_models])
	built = List.map(all, |f| { ..f, model: GateKit.builtin_model(f.model) })
	ok(GateKit.measure, all) and ok(GateKit.builtin_measure, built)
		and List.any(built, |f| Curve.has_records(f.model) and (Curve.story(f.model, GateKit.builtin_measure)).hidden != Drawn)
}

# At the default split and on every larger window, the bests card shows
# at least three rows, or all it has, without a scroll.
expect {
	keep = List.keep_if(List.join([GateCurve.curve_models, GateCurve.story_models]), |f| Curve.has_records(f.model) and Chrome.keeps_charts(f.model.win))
	!(List.is_empty(keep)) and List.all(
		keep,
		|f| {
			s = Curve.story(f.model, GateKit.measure)
			s.scroll.shown >= U64.min(3, s.scroll.total)
		},
	)
}

# At the default split and on every larger window, the chart keeps a plot
# of at least 100 points under its key.
expect {
	keep = List.keep_if(List.join([GateCurve.curve_models, GateCurve.story_models]), |f| Curve.has_records(f.model) and Chrome.keeps_charts(f.model.win))
	!(List.is_empty(keep)) and GateKit.all_named(keep, |f| (Curve.story(f.model, GateKit.measure)).plot.h >= 100.0 - 0.5)
}

# Every row of a scrolling bests card can be read: from each offset the
# card takes, at the views' shares beside the coach panel, it shows at
# least one whole row, a note's tall one too, unless the card has given way
expect {
	beside = List.map(
		List.keep_if(List.concat(GateCurve.curve_models, GateCurve.story_models), |f| f.model.win.w <= 500.0 and f.model.curve.shown.days == 90 and Curve.has_records(f.model)),
		|f| f,
	)
	blank = List.keep_if(
		beside,
		|f| {
			s = Curve.story(f.model, GateKit.measure)
			s.hidden != Both
				and List.any(
					List.map_with_index(List.repeat({}, s.scroll.total), |_, i| i),
					|i| (Curve.story({ ..f.model, curve: { ..f.model.curve, bests_off: i } }, GateKit.measure)).scroll.shown == 0,
				)
		},
	)
	if List.is_empty(blank) {
		!(List.is_empty(beside))
	} else {
		dbg List.map(List.take_first(blank, 20), |f| f.name)
		Bool.False
	}
}
