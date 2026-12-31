import "fixtures/doctor-unjudged.json" as doctor_unjudged : Str
import core.Races
import core.Say
import core.Sports
import core.Units
import Career
import CareerRaces
import CareerTiles
import CareerWork
import Chrome
import Db
import GateKit
import GateTrace
import Labels
import Marks
import Scene
import Theme
import Ui

GateCareer :: [].{
	# the threshold panel's note as the page writes it: whole, or on a
	# Narrow view (Theme.width) its start, the panel holding the lines it
	# has room for
	writes_note : Ui.Model -> Bool
	writes_note = |m| {
		cur = Career.spine_at(m.career.spines, m.career.spine_idx)
		note = Career.strip_note(m.units, cur, Career.why_of(m, cur.fam))
		owned = Career.owned(m, GateKit.measure)
		GateKit.writes(owned, note) or (Theme.narrow(m.win.w) and GateKit.writes(owned, Str.join_with(List.take_first(Str.split_on(note, " "), 3), " ")))
	}

	# The career view's gate: its fixtures here, its expects below the block,
	# on the athletes, faces, sizes and judges of GateKit.

	# ── the career view's fixtures ──────────────────────────────────────────
	# a family's month-close threshold at its kind's resolution (watts and kg
	# in tenths, pace in mm/s): a climb out of a valley to a peak, a two-month
	# gap with no session, and a last month that is the peak again on every
	# other family. Its fitness, in tenths, rises and falls through every
	# month from the family's first, which comes later the later the family
	# is listed, and carries on through the gap.
	spine_rows : Str, Str, U64 -> List(Db.CareerMonth)
	spine_rows = |fam, kind, k| {
		base = if (kind == "power") 2500.0 else if (kind == "tonnage") 60000.0 else GateKit.base_of("pace:${fam}")
		n = List.len(GateKit.months)
		List.map_with_index(
			GateKit.months,
			|m, i| {
				t = U64.to_f32(i) / U64.to_f32(n - 1)
				shape = if (t < 0.3) 1.0 - t else if (t < 0.85) 0.7 + (t - 0.3) * 0.7 else 1.08 - (t - 0.85) * (if (k % 2 == 0) -0.4 else 0.6)
				gap = i == 9 or i == 10
				fit = if (i < k) -1 else 200 + U64.to_i64_wrap((i * 53) % 400)
				{ month: m, load: 900 + U64.to_i64_wrap((i * 37) % 600), spine_v: if (gap) 0 else if (kind == "pace") Db.spine_value("pace", I64.to_f64(GateKit.round_i(base * shape)) / 1000.0) else GateKit.round_i(base * shape), fit, partial: i + 1 == n }
			},
		)
	}

	career_model : Ui.Model, GateKit.Athlete -> Ui.Model
	career_model = |base, a| {
		hs = GateKit.athlete_heads(a)
		keys = GateKit.curve_keys_of(a)
		spines = List.join(
			List.map_with_index(
				hs,
				|h, k| List.join([
					if (List.contains(keys.power, h)) [{ fam: h, kind: "power", rows: spine_rows(h, "power", k) }] else [],
					if (List.contains(keys.pace, "pace:${h}")) [{ fam: h, kind: "pace", rows: spine_rows(h, "pace", k) }] else [],
					if (Sports.class(h) == StrengthLike) [{ fam: h, kind: "tonnage", rows: spine_rows(h, "tonnage", k) }] else [],
				]),
			),
		)
		{
			..base,
			view: 8,
			career: {
				..base.career,
				spines: career_pages(spines, base.career_sports),
				tests: List.map(keys.power, |h| { fam: h, month: "2026-03", kind: "cp3-12", signal: "power" }),
				fam_months: List.join(List.map(hs, |h| List.map_with_index(GateKit.months, |m, i| { fam: h, month: m, load: 300 + U64.to_i64_wrap((i * 13) % 200), sessions: if (i == 9 or i == 10) 0 else 6, secs: if (i == 9 or i == 10) 0 else 14400 + U64.to_i64_wrap((i * 1700) % 30000) }))),
			},
		}
	}

	# the pages the window's loader makes of a set of trends: each trend as
	# given, then a page for every family with sessions and no trend
	# (Career.cycle_fams), on the fixture months with no threshold in any;
	# with sessions' work shares, a page for each sport and place with a
	# told share between them
	career_pages : List(Db.CareerSpine), List(Db.CareerSport) -> List(Db.CareerSpine)
	career_pages = |spines, sports| career_pages_with(spines, sports, [])

	career_pages_with : List(Db.CareerSpine), List(Db.CareerSport), List(Db.Work) -> List(Db.CareerSpine)
	career_pages_with = |spines, sports, works| career_pages_all(spines, sports, works, [])

	# the same with the running family's race bests, whose page stands
	# between the work pages and the families with no trend
	career_pages_all : List(Db.CareerSpine), List(Db.CareerSport), List(Db.Work), List(Db.RaceBest) -> List(Db.CareerSpine)
	career_pages_all = |spines, sports, works, races|
		List.map(
			Career.cycle_fams(List.map(spines, |s| { fam: s.fam, kind: s.kind, months: 0 }), sports, works, races),
			|f| match List.find_first(spines, |s| s.fam == f.fam and s.kind == f.kind) {
				Ok(s) => s
				Err(_) => { fam: f.fam, kind: f.kind, rows: List.map(spine_rows(f.fam, "power", 0), |r| { ..r, spine_v: 0 }) }
			},
		)

	# ── a sport and place's work share ──────────────────────────────────────
	# An athlete who began as a beginner, four sessions a week over the
	# fixture months: her run/walks, from 30% of each running and a longest
	# run of a minute in the first month to 75% and half an hour in the
	# last; her indoor rides, pedalling nearly throughout; her walks and
	# hikes; her pool swims with long rests at the wall and, in the last
	# month, three lake swims too sparse to read; and lifting, which the
	# reader does not read.
	work_athlete : GateKit.Athlete
	work_athlete = { name: "beginner who runs and walks", units: Metric, sports: [{ sport: "Run", sessions: 140 }, { sport: "Ride", sessions: 70 }, { sport: "Walk", sessions: 60 }, { sport: "Swim", sessions: 40 }, { sport: "WeightTraining", sessions: 30 }] }

	work_sessions : List(Db.Work)
	work_sessions = {
		n = U64.to_i64_wrap(List.len(GateKit.months))
		told = GateTrace.told_work
		on = |w, day| [{ ..w, day }]
		List.join(
			List.map_with_index(
				GateKit.months,
				|m, iu| {
					i = U64.to_i64_wrap(iu)
					List.join([
						on(told("Run", "", { work: 540 + 810 * i // (n - 1), read: 1800, longest: 60 + 1740 * i // (n - 1), err: 60, longest_err: 10, speed: 2.3, watts: 0.0 }), "${m}-03"),
						on(told("Run", "", { work: 560 + 810 * i // (n - 1), read: 1800, longest: 80 + 1740 * i // (n - 1), err: 60, longest_err: 10, speed: 2.3, watts: 0.0 }), "${m}-17"),
						on(told("VirtualRide", "indoor", { work: 1700, read: 1800, longest: 1500, err: 0, longest_err: 0, speed: 0.0, watts: 95.0 }), "${m}-10"),
						on(told("Walk", "", { work: 2600, read: 2900, longest: 1200, err: 0, longest_err: 0, speed: 1.3, watts: 0.0 }), "${m}-12"),
						on(told("Hike", "", { work: 5100, read: 5400, longest: 2400, err: 0, longest_err: 0, speed: 1.1, watts: 0.0 }), "${m}-26"),
						on(told("Swim", "", { work: 1500, read: 2400, longest: 240, err: 20, longest_err: 5, speed: 0.75, watts: 0.0 }), "${m}-21"),
						if (i == n - 1) List.join(List.map(["06", "13", "20"], |d| on(GateTrace.reason_work("Swim", "", "too_sparse", 150), "${m}-${d}"))) else [],
					])
				},
			),
		)
	}

	# her career with no threshold, every page at every size, and with the
	# trends the fixture athlete carries, which lead
	work_models : List({ name : Str, model : Ui.Model })
	work_models =
		List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					m = career_model(GateKit.athlete_model(work_athlete, sz), work_athlete)
					bare = { ..m, works: work_sessions, career: { ..m.career, spines: career_pages_with([], m.career_sports, work_sessions), tests: [] } }
					trends = { ..m, works: work_sessions, career: { ..m.career, spines: career_pages_with(List.keep_if(m.career.spines, |s| s.kind != Career.no_trend), m.career_sports, work_sessions) } }
					List.concat(
						List.map_with_index(bare.career.spines, |s, i| { name: "${work_athlete.name} career ${s.fam} ${s.kind} at ${GateKit.size_name(sz)}", model: { ..bare, career: { ..bare.career, spine_idx: i } } }),
						List.map_with_index(trends.career.spines, |s, i| { name: "${work_athlete.name} career with trends ${s.fam} ${s.kind} at ${GateKit.size_name(sz)}", model: { ..trends, career: { ..trends.career, spine_idx: i } } }),
					)
				},
			),
		)

	# ── the race times ──────────────────────────────────────────────────────
	# a distance's fastest run as the window reads it
	race_best : Str, F64, Str, F64 -> Db.RaceBest
	race_best = |distance, secs, day, run_m| { distance, status: "timed", secs, day, run_m }

	# The beginner's bests: a kilometre and a mile inside her run/walks and
	# 5 km in her longest run, and no run as long as 10 km.
	beginner_races : List(Db.RaceBest)
	beginner_races = [race_best("1k", 391.0, "2025-12-03", 5600.0), race_best("mile", 648.0, "2025-12-03", 5600.0), race_best("5k", 2195.0, "2026-02-17", 5300.0)]

	# A trained runner's bests: every distance, the marathon past three
	# hours.
	trained_races : List(Db.RaceBest)
	trained_races = [
		race_best("1k", 214.0, "2025-04-09", 12100.0),
		race_best("mile", 351.0, "2025-04-09", 12100.0),
		race_best("5k", 1172.0, "2025-06-01", 5020.0),
		race_best("10k", 2431.0, "2025-09-14", 10050.0),
		race_best("half", 5389.0, "2025-10-19", 21200.0),
		race_best("marathon", 11342.0, "2026-04-26", 42400.0),
	]

	trained_runner : GateKit.Athlete
	trained_runner = { name: "trained runner", units: Metric, sports: [{ sport: "Run", sessions: 420 }, { sport: "Ride", sessions: 60 }, { sport: "WeightTraining", sessions: 40 }] }

	imperial_runner : GateKit.Athlete
	imperial_runner = { ..trained_runner, name: "trained runner, imperial", units: Imperial }

	# Every page of three careers that carry race bests, at every size: the
	# beginner's, beside her work pages and with no threshold; the trained
	# runner's, beside her trends; and the same in imperial units.
	race_models : List({ name : Str, model : Ui.Model })
	race_models = {
		pages = |name, m| List.map_with_index(m.career.spines, |s, i| { name: "${name} ${s.fam} ${s.kind}", model: { ..m, career: { ..m.career, spine_idx: i } } })
		carrying = |m, spines, works, races| { ..m, works, career: { ..m.career, races, spines: career_pages_all(spines, m.career_sports, works, races), tests: [] } }
		List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					size = GateKit.size_name(sz)
					beginner = career_model(GateKit.athlete_model(work_athlete, sz), work_athlete)
					trained = career_model(GateKit.athlete_model(trained_runner, sz), trained_runner)
					imperial = career_model(GateKit.athlete_model(imperial_runner, sz), imperial_runner)
					trends = |m| List.keep_if(m.career.spines, |s| s.kind != Career.no_trend)
					List.join([
						pages("${work_athlete.name} career with race times at ${size}", carrying(beginner, [], work_sessions, beginner_races)),
						pages("${trained_runner.name} career with race times at ${size}", carrying(trained, trends(trained), [], trained_races)),
						pages("${imperial_runner.name} career with race times at ${size}", carrying(imperial, trends(imperial), [], trained_races)),
					])
				},
			),
		)
	}

	# the race times pages among a list of models
	race_pages : List({ name : Str, model : Ui.Model }) -> List({ name : Str, model : Ui.Model })
	race_pages = |es| List.keep_if(es, |e| CareerRaces.is_races((Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind))

	# the athlete the window met with runs and no running threshold: short
	# run/walk sessions beside a family with a power trend
	short_runner : GateKit.Athlete
	short_runner = { name: "short runs beside rides", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "Rowing", sessions: 120 }, { sport: "Run", sessions: 20 }] }

	# an athlete whose rides and rows open at their best threshold
	opens_at_best : GateKit.Athlete
	opens_at_best = { name: "rides and rows that open at their best", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "Rowing", sessions: 120 }] }

	# an athlete whose sports sit in no family and carry long Strava names,
	# beside a ride trend: stand-up paddling with a power trend, the rest
	# pages without one, each named on its cards and in its heading
	long_names : GateKit.Athlete
	long_names = { name: "long sport names beside rides", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "HighIntensityIntervalTraining", sessions: 60 }, { sport: "StandUpPaddling", sessions: 40 }, { sport: "BackcountrySki", sessions: 30 }, { sport: "EBikeRide", sessions: 20 }] }

	# the athlete after a first sync: one ride
	one_ride : GateKit.Athlete
	one_ride = { name: "one ride", units: Metric, sports: [{ sport: "Ride", sessions: 1 }] }

	# the athlete whose career carries a trend of every kind in every family
	sparse_athlete : GateKit.Athlete
	sparse_athlete = List.last(GateKit.athletes) ?? one_ride

	# the month a sparse spine keeps, and whose value a flat one holds
	sparse_month : U64
	sparse_month = 5

	# a trend whose every measured month holds one value (Flat), or whose
	# months are all unmeasured but one (OneMonth); a page without a trend
	# is left as it is
	sparse_spine : Db.CareerSpine, [Flat, OneMonth] -> Db.CareerSpine
	sparse_spine = |s, how| {
		v = (List.get(s.rows, sparse_month) ?? { month: "", load: 0, spine_v: 0, fit: -1, partial: Bool.False }).spine_v
		if (s.kind == Career.no_trend) s
		else {
			rows = List.map_with_index(
				s.rows,
				|r, i|
					match how {
						Flat => if (r.spine_v > 0) { ..r, spine_v: v } else r
						OneMonth => if (i == sparse_month) r else { ..r, spine_v: 0 }
					},
			)
			{ ..s, rows }
		}
	}

	# a trend whose first month is its best, every later month below it; a
	# page without a trend is left as it is
	best_first : Db.CareerSpine -> Db.CareerSpine
	best_first = |s|
		if (s.kind == Career.no_trend) s
		else {
			top = List.fold(s.rows, 0, |a, r| if (r.spine_v > a) r.spine_v else a)
			{ ..s, rows: List.map_with_index(s.rows, |r, i| if (i == 0) { ..r, spine_v: top + top // 20 } else r) }
		}

	# a trend whose last month equals its best, set in an earlier month
	# (Level), or beats every month before it (OnBest); a page without a
	# trend is left as it is
	ending : Db.CareerSpine, [Level, OnBest] -> Db.CareerSpine
	ending = |s, how|
		if (s.kind == Career.no_trend) s
		else {
			n = List.len(s.rows)
			top = List.fold(List.drop_last(s.rows, 1), 0, |a, r| if (r.spine_v > a) r.spine_v else a)
			v = if (how == Level) top else top + top // 20
			{ ..s, rows: List.map_with_index(s.rows, |r, i| if (i + 1 == n) { ..r, spine_v: v } else r) }
		}

	first_month : Str
	first_month = (List.first(GateKit.months)) ?? ""

	# the career view's text in the strip's card: its legend
	strip_band : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	strip_band = |m, face|
		match strip_card(m) {
			Ok(card) => List.keep_if(Career.scene(m, face), |p| Labels.same(p.region, card))
			Err(_) => []
		}

	# the career strip lines up with the plots and its legend sits under
	# it: its first segment starts at plot_l and its last ends the plots'
	# width, at the sweep's progress, past it; every text in its card
	# starts at or right of plot_l, below the strip's foot
	strip_lined : Ui.Model, Scene.Measure -> Bool
	strip_lined = |m, face| {
		g = Career.geom(m)
		segs = Career.strip(m, g)
		start = (List.first(List.map(segs, |s| s.x0))) ?? g.plot_l
		end = List.fold(segs, g.plot_l, |a, s| F32.max(a, s.x0 + s.seg))
		foot = Career.comp_y(m) + Career.strip_h
		spans = List.is_empty(segs) or (start - g.plot_l).abs() < 0.01 and (end - (g.plot_l + g.plot_w * g.p)).abs() < 0.01
		under = |p| p.box.y >= foot and p.box.x >= g.plot_l - 0.01
		spans and List.all(strip_band(m, face), under)
	}

	# ── the strip's legend ──────────────────────────────────────────────────
	# an athlete whose five sports run from hundreds of sessions down to two,
	# so the strip carries a sliver beside wide segments
	five_sports : GateKit.Athlete
	five_sports = { name: "five sports down to a sliver", units: Metric, sports: [{ sport: "Rowing", sessions: 223 }, { sport: "Ride", sessions: 165 }, { sport: "WeightTraining", sessions: 100 }, { sport: "Run", sessions: 24 }, { sport: "Elliptical", sessions: 2 }] }

	# the narrowest the views get beside the open coach panel, and the
	# default window at 100% with the panel closed
	legend_sizes : List({ w : F32, h : F32 })
	legend_sizes = {
		full = { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }
		narrowest = List.fold(GateKit.panel_sizes, full, |a, sz| if (sz.w < a.w) sz else a)
		[narrowest, full]
	}

	# the career view's first page at both legend sizes, for the athletes
	# with the most sports on the strip
	legend_models : List({ name : Str, model : Ui.Model })
	legend_models =
		List.join(
			List.map(
				legend_sizes,
				|sz| List.map(
					List.append([five_sports, long_names], (List.last(GateKit.athletes)) ?? five_sports),
					|a| { name: "${a.name} career at ${GateKit.size_name(sz)}", model: career_model(GateKit.athlete_model(a, sz), a) },
				),
			),
		)

	# the strip's card, where the page draws one
	strip_card : Ui.Model -> Try(Labels.Rect, [NoStrip])
	strip_card = |m|
		match List.find_first(Career.boxes(m), |b| b.key == "the sport strip card") {
			Ok(b) => Ok(b.box)
			Err(_) => Err(NoStrip)
		}

	# What is wrong with the strip's legend on a settled page: a text or a
	# swatch written in the strip's card that leaves the card, two of them
	# that overlap, and a segment of the strip whose sport the card does not
	# name. A text belongs to the card when the card is its region; a swatch
	# is a mark whose key names it a legend swatch.
	legend_failures : Ui.Model, Scene.Measure -> List(Str)
	legend_failures = |m, face|
		match strip_card(m) {
			Err(_) => []
			Ok(card) => {
				texts = List.keep_if(Career.scene(m, face), |p| Labels.same(p.region, card))
				swatches = List.keep_if(Career.marks(m, face), |k| Str.ends_with(k.key, "legend swatch"))
				parts = List.concat(List.map(texts, |p| { key: "'${p.item.text}'", box: p.box }), swatches)
				outside = List.keep_oks(parts, |p| if (Labels.inside(p.box, card)) Err(In) else Ok("${p.key} leaves the strip's card"))
				pairs = List.join(List.map_with_index(parts, |a, i| List.keep_oks(List.drop_first(parts, i + 1), |b| if (Labels.intersects(a.box, b.box)) Ok("${a.key} overlaps ${b.key}") else Err(Clear))))
				words = List.map(texts, |p| p.item.text)
				unnamed = List.keep_oks(
					Career.strip(m, Career.geom(m)),
					|s| {
						w = Career.segment_name(s.sport)
						if (List.contains(words, w)) Err(Named) else Ok("the ${w} segment is not named")
					},
				)
				List.join([outside, pairs, unnamed])
			}
		}

	# a told effort's two marks on every trend: it starts setting the
	# threshold in 2025-06 and a measured one replaces it in 2025-09, both
	# measured months on the fixture spines
	told_tests : List(Db.CareerSpine) -> List({ fam : Str, month : Str, kind : Str, signal : Str })
	told_tests = |spines|
		List.join(
			List.map(
				List.keep_if(spines, |s| s.kind != Career.no_trend),
				|s| [{ fam: s.fam, month: "2025-06", kind: Db.told_start, signal: s.kind }, { fam: s.fam, month: "2025-09", kind: Db.told_end, signal: s.kind }],
			),
		)

	career_models : List({ name : Str, model : Ui.Model })
	career_models = {
		pages = |name, m| List.map_with_index(m.career.spines, |s, i| { name: "${name} ${s.fam} ${s.kind}", model: { ..m, career: { ..m.career, spine_idx: i } } })
		List.join(
			List.map(
				GateKit.sizes,
				|sz| List.join([
					List.join(
						List.map(
							GateKit.athletes,
							|a| {
								m = career_model(GateKit.athlete_model(a, sz), a)
								List.join([
									pages("${a.name} career at ${GateKit.size_name(sz)}", m),
									# no threshold anywhere: every family is a page without a trend
									pages("${a.name} career with no threshold at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: career_pages([], m.career_sports), tests: [] } }),
									pages("${a.name} career with filled sessions at ${GateKit.size_name(sz)}", { ..m, filled: GateKit.filled_of(a) }),
									pages("${a.name} career seeded at ${GateKit.size_name(sz)}", { ..m, seed: GateKit.young_seed }),
									pages("${a.name} career seeded with filled sessions at ${GateKit.size_name(sz)}", { ..m, filled: GateKit.filled_of(a), seed: GateKit.young_seed }),
								])
							},
						),
					),
					{
						m = career_model(GateKit.athlete_model(short_runner, sz), short_runner)
						pages("${short_runner.name} career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: career_pages(List.keep_if(m.career.spines, |s| s.fam != "Run"), m.career_sports) } })
					},
					# a history that opens at its best threshold, lower in every
					# month since, with a test in that first month and fitness
					# seeded: the best's dot beside the axis's ticks, under the
					# panel's title, the line dropping one month after it
					{
						m = career_model(GateKit.athlete_model(opens_at_best, sz), opens_at_best)
						spines = List.map(m.career.spines, best_first)
						tests = List.keep_oks(spines, |s| if (s.kind == Career.no_trend) Err(NoTrend) else Ok({ fam: s.fam, month: first_month, kind: "ftp20", signal: s.kind }))
						pages("${opens_at_best.name} career seeded at ${GateKit.size_name(sz)}", { ..m, seed: GateKit.young_seed, career: { ..m.career, spines: spines, tests: tests } })
					},
					{
						m = career_model(GateKit.athlete_model(long_names, sz), long_names)
						# stand-up paddling carries power, so it draws a trend
						trends = List.append(List.keep_if(m.career.spines, |s| s.kind != Career.no_trend), { fam: "StandUpPaddling", kind: "power", rows: spine_rows("StandUpPaddling", "power", 1) })
						pages("${long_names.name} career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: career_pages(trends, m.career_sports) } })
					},
					# a first ride: one month on record, beside the streak and the
					# level its hours earn
					{
						m = career_model(GateKit.athlete_model(one_ride, sz), one_ride)
						pages("${one_ride.name} career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| { ..s, rows: List.take_last(s.rows, 1) }) } })
					},
					# every trend of the athlete with every family, at one value in
					# every measured month, and measured in one month alone
					{
						a = sparse_athlete
						m = career_model(GateKit.athlete_model(a, sz), a)
						List.concat(
							pages("${a.name} flat career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| sparse_spine(s, Flat)) } }),
							pages("${a.name} one threshold month career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| sparse_spine(s, OneMonth)) } }),
						)
					},
					# a told effort on every trend (ADR 0032): the month it starts
					# setting the threshold and the month a measured one replaces it
					{
						a = GateKit.first_athlete
						m = career_model(GateKit.athlete_model(a, sz), a)
						pages("${a.name} told career at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, tests: told_tests(m.career.spines) } })
					},
					# a threshold ending level with its best, set months before,
					# and one whose last month sets its best
					{
						a = GateKit.first_athlete
						m = career_model(GateKit.athlete_model(a, sz), a)
						List.concat(
							pages("${a.name} career ending level with its best at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| ending(s, Level)) } }),
							pages("${a.name} career ending on its best at ${GateKit.size_name(sz)}", { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| ending(s, OnBest)) } }),
						)
					},
					# an empty database: no page at all
					[{ name: "empty career at ${GateKit.size_name(sz)}", model: { ..GateKit.empty_model(sz), view: 8 } }],
				]),
			),
		)
	}
}

# the career view's gate: every page of every athlete at every size, the
# pages without a trend among them; no text over a chip, a card, a dot, a
# load bar, a legend swatch or the strip
expect {
	bad = GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), GateCareer.career_models)
	bad == []
}

# the same gate in the built-in face, which runs wider than the brand faces:
# the window places the kind chips by the model's own font, so the models
# carry that face as their font
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.builtin_measure), Career.marks(m, GateKit.builtin_measure)), List.map(GateCareer.career_models, |e| { ..e, model: { ..e.model, font: GateKit.builtin_font } })) == []

# The threshold chart's best keeps off every other label at every size the
# gate checks, in both faces: on every settled page that draws a best, its
# label ("best 247 W", or "last ride 247 W, its best" where the best is the
# line's last month) is written once, shares no area with any other text
# and meets no segment of the threshold's line. A history that opens at
# its best, the line dropping a month later, is among them, and its test
# in that month is named on the best's label, with no label of its own.
expect {
	clear = |m, face| {
		g = Career.geom(m)
		owned = Career.owned(m, face)
		bests = if (g.ready) List.keep_if(owned, |o| Str.starts_with(o.key, "'best ") or Str.contains(o.key, ", its best")) else []
		drawn = !(g.ready) or !(Career.p_done(g)) or List.is_empty(Career.best_dots(g)) or (if (Career.ends_fit(face, m.units, g)) List.len(bests) == 1 else List.is_empty(bests))
		drawn
			and List.all(bests, |b| List.len(List.keep_if(owned, |o| Labels.intersects(o.box, b.box))) == 1)
			and List.all(bests, |b| !(List.any(Career.step_segs(g), |sg| Labels.crosses(b.box, sg))))
	}
	first = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.opens_at_best.name) and (Career.geom(e.model)).ready)
	named = |e| {
		keys = List.map(Career.owned(e.model, GateKit.measure), |o| o.key)
		List.any(keys, |k| Str.starts_with(k, "'best ") and Str.ends_with(k, ", ftp20 test'")) and !(List.contains(keys, "'ftp20 test'"))
	}
	!(List.is_empty(first)) and List.all(first, named)
		and List.all(GateCareer.career_models, |e| clear(e.model, GateKit.measure) and clear({ ..e.model, font: GateKit.builtin_font }, GateKit.builtin_measure))
}

# A told effort is marked on its spine at the month it starts and the month
# a measured threshold replaces it, a dot each in the highlight named
# "told" and "replaces told", on its own or on the best's label; a career
# with no told effort names neither.
expect {
	told = List.keep_if(GateCareer.career_models, |e| Str.contains(e.name, " told career at "))
	others = List.drop_if(GateCareer.career_models, |e| Str.contains(e.name, " told career at "))
	keys = |e| List.map(Career.owned(e.model, GateKit.measure), |o| o.key)
	names = |e, w| List.any(keys(e), |k| k == "'${w}'" or Str.ends_with(k, ", ${w}'") or Str.contains(k, ", ${w},"))
	dots = |e| List.map(Career.marks(e.model, GateKit.measure), |mk| mk.key)
	!(List.is_empty(told))
		and List.any(told, |e| names(e, Db.told_start)) and List.any(told, |e| names(e, Db.told_end))
		and List.any(told, |e| List.contains(dots(e), "the told dot")) and List.any(told, |e| List.contains(dots(e), "the replaces told dot"))
		and List.all(others, |e| !(List.any(keys(e), |k| Str.contains(k, "told"))))
}

# no career page, flat and one-month pages among them, labels two quarter
# marks alike, and each mark's label is written on a page that draws a chart
expect List.all(
	GateCareer.career_models,
	|e| {
		m = e.model
		g = Career.geom(m)
		ls = List.map(Career.page_ticks(m, g), |t| t.label)
		owned = Career.owned(m, GateKit.measure)
		List.all(ls, |l| List.len(List.keep_if(ls, |x| x == l)) == 1)
			and (g.n < 2 or List.all(ls, |l| List.any(owned, |o| o.key == "'${l}'")))
	},
)

# at the default window beside the coach (500x566) and the smallest
# (432x566), no panel goes under its floor and every month with hours
# draws a bar: the hours panel keeps its floor at that height
# (hours_floor), a scored fitness panel fit_least, a threshold line
# th_least
expect {
	small = List.keep_if(GateCareer.career_models, |e| e.model.win.h == 566.0 and (e.model.win.w == 500.0 or e.model.win.w == 432.0))
	floors = |e| {
		g = Career.geom(e.model)
		months = List.len(List.keep_if(g.secs, |s| s > 0))
		{ hours: g.bars_bot - g.bars_top, fit: g.line_bot - g.line_top, th: g.th_bot - g.th_top, bars: List.len(Career.hour_bars(g)), months, scored: g.scored, ready: g.ready }
	}
	ok = |e| {
		f = floors(e)
		f.hours >= Career.hours_floor(e.model.win.h) - 0.01 and (!(f.scored) or f.fit >= Career.fit_least - 0.01) and (!(f.ready) or f.th >= Career.th_least - 0.01) and f.bars == f.months
	}
	!(List.is_empty(small)) and List.all(small, ok)
}

# the readings' tiles go to one line only where the steps before it leave
# a panel under its floor (steps), as some page at the default window or
# beside the coach panel does, and never on a window with room; on one
# line each tile holds its value and its caption side by side, the
# caption's box inside the value's rows and after its end, both in the
# tile
expect {
	tiled = |m| {
		placed = Career.scene(m, GateKit.measure)
		List.all(
			Career.tiles(m),
			|t| {
				inside = List.keep_if(placed, |p| Labels.same(p.region, t.box))
				match List.map(inside, |p| p.box) {
					[v, c] => Labels.inside(v, t.box) and Labels.inside(c, t.box) and c.x >= v.x + v.w and c.y >= v.y and c.y + c.h <= v.y + v.h + 0.01
					_ => Bool.False
				}
			},
		)
	}
	lined = List.keep_if(GateCareer.career_models, |e| Career.one_line(e.model))
	!(List.is_empty(lined))
		and List.all(lined, |e| tiled(e.model))
		and List.all(GateCareer.career_models, |e| !(Career.one_line(e.model)) or e.model.win.h <= 600.0)
}

# a scored fitness panel keeps fit_least at every size, however many sports
# the strip names: the hours bars give up their room first
expect List.all(
	GateCareer.career_models,
	|e| {
		g = Career.geom(e.model)
		!(g.scored) or g.line_bot - g.line_top >= Career.fit_least - 0.01
	},
)

# a threshold page whose every month holds one value draws its step line
# flat with one best, named once; one measured in a single month draws no
# line and says what it measured and when; a page with no threshold says
# none was, unless its sport has none to draw and the page draws no
# threshold panel (Career.no_panel); and every one of them draws the
# family's fitness over every month, power and pace alike
expect {
	cur = |e| Career.spine_at(e.model.career.spines, e.model.career.spine_idx)
	sparse = |tag| List.keep_if(GateCareer.career_models, |e| Str.contains(e.name, tag) and (cur(e)).kind != Career.no_trend and (cur(e)).kind != "tonnage")
	keys = |e| List.map(Career.owned(e.model, GateKit.measure), |o| o.key)
	value = |e| {
		c = cur(e)
		(List.get(c.rows, GateCareer.sparse_month) ?? { month: "", load: 0, spine_v: 0, fit: -1, partial: Bool.False }).spine_v
	}
	flat_ok = |e| {
		c = cur(e)
		g = Career.geom(e.model)
		best = "'best ${Career.thr_words(e.model.units, value(e), c.kind, c.fam)}'"
		g.ready and List.len(Career.threshold_dots(g)) == 1 and List.len(List.keep_if(keys(e), |k| k == best)) == 1
	}
	one_ok = |e| {
		g = Career.geom(e.model)
		!(g.ready) and List.is_empty(Career.threshold_dots(g)) and List.is_empty(Career.threshold_ticks(e.model, g))
			and GateCareer.writes_note(e.model)
			and Str.starts_with(Career.strip_note(e.model.units, cur(e), Career.why_of(e.model, cur(e).fam)), "measured once: ")
	}
	lined = |e| {
		g = Career.geom(e.model)
		Career.rules_shown(g) and !(List.is_empty(Career.spine_segs(g)))
	}
	flat = sparse(" flat career at ")
	one = sparse(" one threshold month career at ")
	bare = List.keep_if(GateCareer.career_models, |e| (cur(e)).kind == Career.no_trend and (cur(e)).fam != "")
	List.any(flat, |e| (cur(e)).kind == "power") and List.any(flat, |e| (cur(e)).kind == "pace")
		and List.any(one, |e| (cur(e)).kind == "power") and List.any(one, |e| (cur(e)).kind == "pace")
		and List.all(flat, |e| flat_ok(e) and lined(e)) and List.all(one, |e| one_ok(e) and lined(e))
		and !(List.is_empty(bare)) and List.all(bare, |e| lined(e) and List.is_empty(Career.threshold_dots(Career.geom(e.model))) and (Career.no_panel(cur(e)) or GateCareer.writes_note(e.model)))
}

# every hours bar is narrower than an eighth of the plot, however few
# months the career holds, so a first month never fills half the chart
expect List.all(GateCareer.career_models, |e| List.all(Career.hour_bars(Career.geom(e.model)), |b| b.box.w <= (Career.geom(e.model)).plot_w / 8.0 and b.box.w <= Career.bar_max_w))

# a year whose span holds its name is named, so a first December does not
# cost the full year after it its label: a career starting in December
# names the next year
expect {
	base = List.first(List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == "power")) ?? { name: "", model: GateKit.empty_model({ w: 980.0, h: 600.0 }) }
	late = { ..base.model, career: { ..base.model.career, spines: List.map(base.model.career.spines, |s| { ..s, rows: List.prepend(s.rows, { month: "2023-12", load: 400, spine_v: 0, fit: 10, partial: Bool.False }) }) } }
	years = Career.year_spans(Career.geom(late))
	List.any(years, |y| y.year == "2024" and y.named) and List.all(years, |y| y.named == (y.x1 - y.x0 >= Career.year_gap))
}

# a year is structure, never a highlight: each year meets the next at a
# hairline of the grid's ink up the fitness and hours panels, at the left
# edge of the later year's span, and no page lays the ink over a year as a
# band, however short its history; the fixtures hold histories of more
# than one year
expect {
	band = |s|
		match s {
			Tris(t) => t.color.r == 255 and t.color.g == 255 and t.color.b == 255 and t.color.a == Theme.a_area
		}
	ruled = |e| {
		g = Career.geom(e.model)
		shapes = Career.chart_shapes(e.model, g)
		xs = Career.year_rules(g)
		xs == List.map(List.drop_first(Career.year_spans(g), 1), |y| y.x0)
			and List.all(xs, |x| List.all(List.concat(Marks.grid_v(x, g.line_top, g.line_bot), Marks.grid_v(x, g.bars_top, g.bars_bot)), |r| List.contains(shapes, r)))
			and !(List.any(shapes, band))
	}
	List.all(GateCareer.career_models, ruled) and List.any(GateCareer.career_models, |e| !(List.is_empty(Career.year_rules(Career.geom(e.model)))))
}

# every page whose threshold panel draws a line labels the panel's axis
# with at least two distinct marks, every one written on the page, and no
# mark there reads the same as one on the fitness axis
expect List.all(
	GateCareer.career_models,
	|e| {
		g = Career.geom(e.model)
		th = List.map(Career.threshold_ticks(e.model, g), |t| t.label)
		fit = List.map(Career.page_ticks(e.model, g), |t| t.label)
		owned = Career.owned(e.model, GateKit.measure)
		(List.is_empty(Career.threshold_dots(g)) or List.len(th) >= 2)
			and List.all(th, |l| List.len(List.keep_if(th, |x| x == l)) == 1 and !(List.contains(fit, l)))
			and (g.n < 2 or List.all(th, |l| List.any(owned, |o| o.key == "'${l}'")))
	},
)

# the career fixtures carry pages without a trend: the short runner's
# running page at every size, and a database with no threshold at all,
# where every page is one
expect {
	none = List.keep_if(GateCareer.career_models, |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == Career.no_trend)
	runs = List.keep_if(none, |e| Str.starts_with(e.name, GateCareer.short_runner.name) and Str.ends_with(e.name, " Run none"))
	List.len(runs) == List.len(GateKit.sizes) and List.any(none, |e| Str.contains(e.name, "with no threshold"))
}

# the short runner's running page, which has no threshold, says none was
# measured and what would measure one; the rides page beside it draws its
# threshold, and each page's heading names its sport
expect {
	at = |fam| List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.short_runner.name) and (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).fam == fam)
	runs = at("Run")
	rides = List.keep_if(at("Ride"), |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == "power")
	says = |e, t| GateKit.writes(Career.owned(e.model, GateKit.measure), t)
	!(List.is_empty(runs)) and !(List.is_empty(rides))
		and List.all(runs, |e| Career.subtitle(e.model) == "career - running" and says(e, if (Theme.narrow(e.model.win.w)) "not measured yet" else "not measured yet - a threshold pace needs two hard 20-minute runs without stopping"))
		and List.all(rides, |e| Career.subtitle(e.model) == "career - cycling" and (Career.geom(e.model)).ready and says(e, if (Theme.narrow(e.model.win.w)) "threshold watts" else "threshold watts - cycling"))
}

# On the career view no legend text shares the rail's column: in both
# faces at every size, every text in the strip's card starts a gap past
# the column the rail and its level number end in, and some page writes one.
expect {
	ok = |measure| List.all(GateCareer.career_models, |f| List.all(GateCareer.strip_band(f.model, measure), |p| p.box.x >= Chrome.gauge_col_w + Chrome.gauge_gap - 0.01))
	ok(GateKit.measure) and ok(GateKit.builtin_measure) and List.any(GateCareer.career_models, |f| !(List.is_empty(GateCareer.strip_band(f.model, GateKit.measure))))
}

# On the career view the composition strip spans the plots' width and its
# legend sits under it: in both faces, at every size and on every page,
# mid-sweep as well as settled, GateCareer.strip_lined holds, and some page
# writes its legend.
expect {
	sweep = |m| { ..m, view_anim: 1, tick: 21 }
	models = List.join(List.map(GateCareer.career_models, |f| [f.model, sweep(f.model)]))
	List.all(models, |m| GateCareer.strip_lined(m, GateKit.measure) and GateCareer.strip_lined(m, GateKit.builtin_measure))
		and List.any(GateCareer.career_models, |f| !(List.is_empty(GateCareer.strip_band(f.model, GateKit.measure))))
}

# The career view's strip legend names every segment of the strip, and its
# texts and swatches stay inside the strip's card without overlapping, in
# both faces, at the narrowest the views get beside the coach panel and at
# the default window with the panel closed, for every athlete with several
# sports, the five-sport one with its sliver among them; every one of those
# pages draws the strip.
expect {
	got = List.concat(GateKit.failures(|m| GateCareer.legend_failures(m, GateKit.measure), GateCareer.legend_models), GateKit.failures(|m| GateCareer.legend_failures(m, GateKit.builtin_measure), GateCareer.legend_models))
	List.len(GateCareer.legend_sizes) == 2 and List.all(GateCareer.legend_models, |f| GateCareer.strip_card(f.model).is_ok()) and got == []
}

# the long-named sports are in the career gate at every size: stand-up
# paddling as a power trend, the other three as pages without one
expect {
	long = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.long_names.name))
	cur = |e| Career.spine_at(e.model.career.spines, e.model.career.spine_idx)
	List.len(List.keep_if(long, |e| (cur(e)).kind == Career.no_trend)) == 3 * List.len(GateKit.sizes)
		and List.len(List.keep_if(long, |e| (cur(e)).fam == "StandUpPaddling" and (cur(e)).kind == "power")) == List.len(GateKit.sizes)
}

# a trend page of a sport outside every family names it in plain words in
# its heading, and no text on any of the athlete's pages, in either face,
# carries a raw Strava spelling
expect {
	long = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.long_names.name))
	sup = List.keep_if(long, |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).fam == "StandUpPaddling")
	raw = ["standuppaddling", "StandUpPaddling", "highintensityintervaltraining", "HighIntensityIntervalTraining", "backcountryski", "BackcountrySki", "ebikeride", "EBikeRide"]
	!(List.is_empty(sup))
		and List.all(sup, |e| Career.subtitle(e.model) == "career - stand up paddling")
		and List.all(
			[GateKit.measure, GateKit.builtin_measure],
			|measure| List.all(long, |e| List.all(Career.owned(e.model, measure), |o| !(List.any(raw, |r| Str.contains(o.key, r))))),
		)
}

# the margin right of the plot holds no text from the cards down to the
# hours panel's base: every label on the three panels stays inside the
# plot, in either face
expect List.all(
	GateCareer.career_models,
	|e| {
		g = Career.geom(e.model)
		List.all(
			[GateKit.measure, GateKit.builtin_measure],
			|measure| List.all(
				Career.owned(e.model, measure),
				|o| o.box.x + o.box.w <= g.plot_r + 4.0 or o.box.y < Career.tiles_bottom(e.model) or o.box.y > g.bars_bot,
			),
		)
	},
)

# a sport trained for under an hour and under a kilometre says so on its
# cards in minutes and tenths, never as 0 h or 0 km; the hours axis's zero
# baseline, under the cards, is not a card
expect {
	short = |e| { ..e.model, career_sports: [{ sport: "Ride", sessions: 1, hours10: 7, dist_m: 400.0 }] }
	rides = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).fam == "Ride")
	keys = |m| List.map(List.keep_if(Career.owned(m, GateKit.measure), |o| o.box.y < Career.tiles_bottom(m)), |o| o.key)
	!(List.is_empty(rides))
		and List.all(rides, |e| List.contains(keys(short(e)), "'42 min'") and List.contains(keys(short(e)), "'0.4 km'") and !(List.contains(keys(short(e)), "'0 h'")) and !(List.contains(keys(short(e)), "'0 km'")))
}

# a sport whose fitness peaks in its latest month labels that point once,
# as now and peak, and writes neither label alone, in either face
expect {
	ride = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == "power")
	rising = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |s| { ..s, rows: List.map_with_index(s.rows, |r, i| { ..r, fit: 100 + U64.to_i64_wrap(i) * 10 }) }) } }
	labelled = |e, measure| {
		m = rising(e.model)
		keys = List.map(Career.owned(m, measure), |o| o.key)
		top = List.fold(List.map((Career.spine_at(m.career.spines, m.career.spine_idx)).rows, |r| r.fit), 0.I64, |a, f| if (f > a) f else a)
		w = Career.fit_word(top)
		List.len(List.keep_if(keys, |k| k == "'now ${w}, its highest'")) == 1 and !(List.contains(keys, "'now ${w}'")) and !(List.contains(keys, "'highest ${w}'"))
	}
	!(List.is_empty(ride)) and List.all(ride, |e| labelled(e, GateKit.measure) and labelled(e, GateKit.builtin_measure))
}

# a sport with no threshold by nature says so in its threshold panel,
# never "not measured", which promises a measurement; a sport whose
# threshold is yet to be measured says not measured, or not set and why
expect {
	cur = |e| Career.spine_at(e.model.career.spines, e.model.career.spine_idx)
	keys = |e| List.map(Career.owned(e.model, GateKit.measure), |o| o.key)
	none = List.keep_if(GateCareer.career_models, |e| (cur(e)).kind == Career.no_trend and ((cur(e)).fam == "WeightTraining" or (cur(e)).fam == "Yoga") and (Career.geom(e.model)).n >= 2)
	runs = List.keep_if(GateCareer.career_models, |e| (cur(e)).kind == Career.no_trend and (cur(e)).fam == "Run" and (Career.geom(e.model)).n >= 2)
	!(List.is_empty(none)) and !(List.is_empty(runs))
		and List.all(none, |e| List.any(keys(e), |k| Str.ends_with(k, "has no threshold'")) and !(List.any(keys(e), |k| Str.starts_with(k, "'not measured"))))
		and List.all(runs, |e| List.any(keys(e), |k| Str.starts_with(k, "'not measured") or Str.starts_with(k, "'not set")))
}

# A threshold that stops being measured carries on as the faded dash of a
# value not measured, from its last measured month to the axis's end; the
# panel's title row says since when and what effort would measure it
# again, in the sport's words, on every view wider than Narrow, and from
# the default window size up a label on the line names the value and that
# month; a month with no threshold between measured ones carries the value
# across the gap as the step the data would draw. A threshold measured
# through the axis's last month is not stale.
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| ((Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power") or (Str.starts_with(e.name, "Rowing only career at ") and (cur(e.model)).kind == "pace")) and Career.p_done(Career.geom(e.model)))
	stale = |m| {
		n = List.len((cur(m)).rows)
		{ ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i + 3 >= n) { ..r, spine_v: 0 } else r) }) } }
	}
	gapped = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else r) }) } }
	keys = |m| List.map(Career.owned(m, GateKit.measure), |o| o.key)
	stale_ok = |m| {
		g = Career.geom(m)
		c = cur(m)
		match Career.stale_of(g) {
			Ok(st) => {
				last_x = Career.xf(g, g.n - 1)
				tail = List.last(Career.carry_runs(g)) ?? []
				(m.win.w < 1470.0 or List.contains(keys(m), "'${Career.stale_text(m.units, c.kind, c.fam, st)}'"))
					and (Theme.narrow(m.win.w) or List.any(keys(m), |k| GateKit.opens(k, Career.stale_note(c.fam, c.kind, st.month))))
					and List.last(tail) == Ok({ x: last_x, y: st.y }) and List.first(tail) == Ok({ x: st.x, y: st.y })
			}
			Err(_) => Bool.False
		}
	}
	gap_ok = |m| {
		g = Career.geom(m)
		List.any(Career.carry_runs(g), |c| List.len(c) == 3 and (List.get(c, 1) ?? { x: 0.0, y: 0.0 }).x == Career.xf(g, 3))
	}
	!(List.is_empty(pages))
		and List.all(pages, |e| stale_ok(stale(e.model)) and gap_ok(gapped(e.model)))
		and List.all(pages, |e| Career.stale_of(Career.geom(e.model)) == Err(Current))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.map(pages, |e| { ..e, model: stale(e.model) })) == []
}

# the note names the sport's own effort, a pace one unbroken and a swim's
# the 400 m and 200 m its critical swim speed is read from
expect Career.stale_note("Rowing", "power", "2025-10") == "no hard 20-minute row since Oct 2025 - row 20 minutes hard to update it"
expect Career.stale_note("Rowing", "pace", "2025-10") == "no hard unbroken 20-minute row since Oct 2025 - row 20 minutes hard without stopping to update it"
expect Career.stale_note("Swim", "pace", "2025-10") == "no threshold pace since Oct 2025 - ${Sports.css_how}"
expect Career.stale_note("Ride", "power", "2026-03") == "no hard 20-minute ride since Mar 2026 - ride 20 minutes hard to update it" and Str.starts_with(Career.stale_note("Run", "pace", "2026-03"), "no hard unbroken 20-minute run since Mar 2026 - run 20")

# A sport with sessions and no scored load (every month's fitness reads 0)
# draws no fitness line, states no peak or now anywhere on the page, and
# says in the panel what would score it, in a page the gate passes
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	zero = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.map(sp.rows, |r| { ..r, fit: 0 }) }) } }
	ok = |m| {
		g = Career.geom(m)
		keys = List.map(Career.owned(m, GateKit.measure), |o| o.key)
		!(g.scored) and List.is_empty(Career.spine_segs(g)) and List.is_empty(Career.page_ticks(m, g))
			and List.any(keys, |k| k == "'${Career.unscored_text((cur(m)).fam)}'" or Str.starts_with(k, "'no scored load yet"))
			and !(List.any(keys, |k| Str.starts_with(k, "'now ") or Str.starts_with(k, "'peak ") or Str.starts_with(k, "'highest ") or k == "'peak fitness'" or k == "'now'"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(zero(e.model)))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.map(pages, |e| { ..e, model: zero(e.model) })) == []
}

# A history shorter than the eight-month axis stands at its right end: its
# last month takes the last slot, so "now" stands where the plot ends
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power")
	short = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.take_last(sp.rows, 3) }) } }
	at_end = |m| {
		g = Career.geom(m)
		g.n == 3 and (Career.xf(g, g.n - 1) - (g.plot_l + 7.5 / 8.0 * g.plot_w)).abs() < 0.5
	}
	!(List.is_empty(pages)) and List.all(pages, |e| at_end(short(e.model)))
}

# A threshold that resumes after months with none marks the month it
# resumes in with a dot, a new best or not
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	gapped = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else if (i == 3) { ..r, spine_v: 1 } else r) }) } }
	ok = |m| {
		g = Career.geom(m)
		p = { x: Career.xf(g, 3), y: Career.yf(g, 1) }
		List.contains(Career.resume_dots(g), p)
			and List.any(Career.marks(m, GateKit.measure), |k| Str.starts_with(k.key, "the resumed threshold dot"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(gapped(e.model)))
}

# On every settled career page the best's label, its own or the one it
# shares with the line's end, stands clear of the threshold's line and its
# carries: no segment of them crosses its text
expect List.all(
	GateCareer.career_models,
	|e| {
		g = Career.geom(e.model)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(e.model, GateKit.measure), |p| Str.starts_with(p.item.text, "best ") or Str.contains(p.item.text, ", its best"))
		!(Career.p_done(g)) or List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	},
)

# A best at the first month, the line running on at its height, labels
# above or below its dot and never along the line: on every size, the
# label's box meets no segment of the threshold's steps, and the page
# passes the gate
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	firstbest = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i < 3) { ..r, spine_v: 2470 } else if (i < 6) { ..r, spine_v: 2050 } else { ..r, spine_v: 2470 }) }) } }
	ok = |m| {
		g = Career.geom(m)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(m, GateKit.measure), |p| Str.starts_with(p.item.text, "best "))
		List.len(best) == 1 and List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(firstbest(e.model)))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.map(pages, |e| { ..e, model: firstbest(e.model) })) == []
}

# ── a sport and place's work share ──────────────────────────────────────
# the gate over every page of the beginner's career, its work pages among
# them, at every size, in the brand faces and in the built-in face
expect {
	bad = GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), GateCareer.work_models)
	bad == []
}
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.builtin_measure), Career.marks(m, GateKit.builtin_measure)), List.map(GateCareer.work_models, |e| { ..e, model: { ..e.model, font: GateKit.builtin_font } })) == []

# The pages: the trends first, then a page for each sport and place with
# a told share, the most told first, a hike apart from the walks and the
# indoor rides by their place, then the families with no trend; the swims
# whose lake swims went unread keep their page, and lifting has none.
expect {
	kinds = |name, trended| List.map(List.keep_if(GateCareer.work_models, |e| Str.starts_with(e.name, name) and Str.contains(e.name, "with trends") == trended and Str.ends_with(e.name, "at ${GateKit.size_name(GateKit.default_size)}")), |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind)
	bare = kinds("beginner who runs and walks career ", Bool.False)
	works = List.keep_if(bare, CareerWork.is_work)
	trends = kinds("beginner who runs and walks career with trends ", Bool.True)
	works == ["work/Run/", "work/VirtualRide/indoor", "work/Walk/", "work/Hike/", "work/Swim/"]
		and List.take_first(bare, 5) == works
		and !(List.any(bare, |k| Str.contains(k, "WeightTraining")))
		and (List.first(trends)) != Ok("work/Run/") and List.contains(trends, "work/Run/")
		and ((List.find_first_index(trends, |k| k == "work/Run/")) ?? 0) < ((List.find_first_index(trends, |k| k == Career.no_trend)) ?? 1000)
}

# On the run/walk page at every size: one dot on each panel for every told
# run, inside its panel, the share rising from the first month to the last
# and the longest run with it; the panels' titles name the share and the
# longest stretch; the share's marks read 0, 50 and 100 % and the longest
# stretch's are times; and no fitness line, peak or threshold note is
# drawn there. The family's segments read "work share" and "fitness".
expect {
	runs = List.keep_if(GateCareer.work_models, |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == "work/Run/" and !(Str.contains(e.name, "with trends")))
	told = List.len(List.keep_if(GateCareer.work_sessions, |w| w.sport == "Run"))
	ok = |e| {
		m = e.model
		g = Career.geom(m)
		ds = Career.work_dots(m, g)
		texts = List.map(Career.scene(m, GateKit.measure), |p| p.item.text)
		first = (List.first(ds)) ?? { share: { x: 0.0, y: 0.0 }, longest: { x: 0.0, y: 0.0 } }
		last = (List.last(ds)) ?? first
		List.len(ds) == told
			and List.all(ds, |d| d.share.y >= g.line_top and d.share.y <= g.line_bot and d.longest.y >= g.th_top and d.longest.y <= g.th_bot and d.share.x >= g.plot_l and d.share.x <= g.plot_r)
			and last.share.y < first.share.y and last.longest.y < first.longest.y
			and List.any(texts, |t| t == "share of each session running" or t == "share running")
			and List.contains(texts, "longest continuous running")
			and List.contains(texts, "0 %") and List.contains(texts, "100 %") and List.contains(texts, "20:00")
			and !(List.any(texts, |t| Str.starts_with(t, "now ") or Str.starts_with(t, "last ") or Str.starts_with(t, "not set") or Str.starts_with(t, "threshold")))
			and List.map((Career.kind_chips(m)).control.segs, |s| s.label) == ["work share", "fitness"]
	}
	List.len(runs) == List.len(GateKit.sizes) and List.all(runs, ok)
}

# The swims' page counts the lake swims with no share and says why in the
# engine's words, wherever its title rows leave room, and draws no dot
# for them; no work page writes a measured-looking 0% or 100%.
expect {
	swims = List.keep_if(GateCareer.work_models, |e| (Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind == "work/Swim/")
	note = CareerWork.no_share_note(List.keep_if(GateCareer.work_sessions, |w| w.sport == "Swim"))
	pools = List.len(List.keep_if(GateCareer.work_sessions, |w| w.sport == "Swim" and CareerWork.told(w)))
	said = |e| List.any(Career.scene(e.model, GateKit.measure), |p| Str.starts_with(p.item.text, "3 of "))
	works = List.keep_if(GateCareer.work_models, |e| CareerWork.is_work((Career.spine_at(e.model.career.spines, e.model.career.spine_idx)).kind))
	Str.starts_with(note, "3 of ") and Str.ends_with(note, "sessions have no share - swimming or resting: can't tell - the recording's points are too far apart to read")
		and List.all(swims, |e| List.len(Career.work_dots(e.model, Career.geom(e.model))) == pools)
		and List.any(swims, said) and List.all(List.keep_if(swims, |e| Theme.full(e.model.win.w)), said)
		and List.all(works, |e| !(List.any(Career.scene(e.model, GateKit.measure), |p| List.any(Str.split_on(p.item.text, " "), |w| w == "0%" or w == "100%"))))
}

# On every page of the beginner's career, in both faces, the lead drawn
# is a whole form, the subtitle or the page's word alone, ending by the
# sheet's end, short of the kind switch; the walks' pages, whose switch
# has four parts, read "walking" alone on the narrowest window.
expect {
	whole = |e, face| {
		lead = Career.lead_of(e.model, face)
		cur = Career.spine_at(e.model.career.spines, e.model.career.spine_idx)
		(lead == Career.subtitle(e.model) or lead == Career.page_word(cur))
			and Career.head_end(e.model, face) <= Career.sheet_end(e.model)
			and List.any(Career.scene(e.model, face), |p| p.item.text == lead)
	}
	four = List.keep_if(GateCareer.work_models, |e| List.len((Career.kind_chips(e.model)).control.segs) == 4 and e.model.win.w < 450.0)
	List.all(GateCareer.work_models, |e| whole(e, GateKit.measure) and whole(e, GateKit.builtin_measure))
		and !(List.is_empty(four))
		and List.all(four, |e| Career.lead_of(e.model, GateKit.measure) == "walking" and Career.lead_of(e.model, GateKit.builtin_measure) == "walking")
}

# ── the race times ──────────────────────────────────────────────────────
# the gate over every page of the careers with race times, at every size,
# in the brand faces and in the built-in face, and one box per figure
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), GateCareer.race_models) == []
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.builtin_measure), Career.marks(m, GateKit.builtin_measure)), List.map(GateCareer.race_models, |e| { ..e, model: { ..e.model, font: GateKit.builtin_font } })) == []
expect GateKit.failures(|m| Labels.nested(Career.boxes(m)), GateCareer.race_models) == []

# A career with a race best has one race times page, the running family's,
# at every size, and a career without one has none. The beginner's page
# lists every distance her units show, the times of the three she has run
# and the word for the rest, and reads "races" between "work share"
# and "fitness"; the trained runner's lists every time and no word; the
# imperial runner's shows the mile with its pace per mile, not the
# kilometre. On a Full view every column stands, the run's distance last.
expect {
	races = GateCareer.race_pages(GateCareer.race_models)
	cur = |e| Career.spine_at(e.model.career.spines, e.model.career.spine_idx)
	texts = |e| List.map(Career.scene(e.model, GateKit.measure), |p| p.item.text)
	says_all = |e, ws| List.all(ws, |w| List.contains(texts(e), w))
	words = |e| List.count_if(texts(e), |t| t == CareerRaces.not_run)
	chips = |e| List.map((Career.kind_chips(e.model)).control.segs, |s| s.label)
	full = |e| !(Theme.full(e.model.win.w)) or says_all(e, ["pace", "date", "in a run of"])
	of = |name| List.keep_if(races, |e| Str.starts_with(e.name, "${name} career with race times"))
	beginner = of(GateCareer.work_athlete.name)
	trained = of(GateCareer.trained_runner.name)
	imperial = of(GateCareer.imperial_runner.name)
	sizes = List.len(GateKit.sizes)
	List.len(beginner) == sizes and List.len(trained) == sizes and List.len(imperial) == sizes
		and List.all(races, |e| (cur(e)).fam == "Run")
		and List.is_empty(GateCareer.race_pages(GateCareer.career_models)) and List.is_empty(GateCareer.race_pages(GateCareer.work_models))
		and List.all(beginner, |e| says_all(e, [Races.name("1k"), "5K", "10K", "half marathon", "marathon", "6:31", "36:35"]) and words(e) == 3 and !(List.contains(texts(e), "1 mile")) and chips(e) == ["work share", "races", "fitness"] and full(e) and (!(Theme.full(e.model.win.w)) or says_all(e, ["7:19 ${race_per_km}", "3 Dec 2025", "5.6 ${race_km}"])))
		and List.all(trained, |e| says_all(e, [Races.name("1k"), "3:34", "19:32", "40:31", "1:29:49", "3:09:02"]) and words(e) == 0 and !(List.contains(texts(e), "1 mile")) and List.contains(chips(e), "races") and full(e))
		and List.all(imperial, |e| says_all(e, ["1 mile", "5:51", "3:09:02"]) and words(e) == 0 and !(List.contains(texts(e), Races.name("1k"))) and full(e) and (!(Theme.full(e.model.win.w)) or says_all(e, ["5:51 /mi", "7.5 mi"])))
}

# The race times page draws no panel: no fitness, threshold or hours text
# and no hours bar, its table where the panels stand, inside the chart's
# card under the cards; the cards, the strip and its legend stay as on
# every page, in both faces.
expect {
	races = GateCareer.race_pages(GateCareer.race_models)
	clean = |e| {
		m = e.model
		placed = Career.scene(m, GateKit.measure)
		card = (List.first(List.keep_oks(Career.boxes(m), |b| if (b.key == "the career chart card") Ok(b.box) else Err(Other)))) ?? { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
		table = List.keep_if(placed, |p| Labels.same(p.region, card))
		!(List.any(table, |p| Str.starts_with(p.item.text, "fitness") or Str.starts_with(p.item.text, "hours per month") or Str.starts_with(p.item.text, "threshold") or Str.starts_with(p.item.text, "not measured")))
			and !(List.any(Career.marks(m, GateKit.measure), |k| Str.starts_with(k.key, "the hours bar")))
			and !(List.is_empty(table)) and List.all(table, |p| Labels.inside(p.box, Marks.room(card)))
			and GateCareer.strip_lined(m, GateKit.measure) and GateCareer.strip_lined(m, GateKit.builtin_measure)
			and GateCareer.legend_failures(m, GateKit.measure) == [] and GateCareer.legend_failures(m, GateKit.builtin_measure) == []
			and List.len(List.keep_if(Career.boxes(m), |b| Str.contains(b.key, " tile"))) == CareerTiles.shown_cards(m.win.w)
	}
	!(List.is_empty(races)) and List.all(races, clean)
}

# A history of one month shows the race table, which needs no month axis,
# in the chart's card, where every other page says one month is too few,
# and its labels hold at every size
expect {
	one_month = |e| { ..e, model: { ..e.model, career: { ..e.model.career, spines: List.map(e.model.career.spines, |s| { ..s, rows: List.take_first(s.rows, 1) }) } } }
	pages = List.map(GateCareer.race_pages(GateCareer.race_models), one_month)
	texts = |e| List.map(Career.scene(e.model, GateKit.measure), |p| p.item.text)
	!(List.is_empty(pages))
		and List.all(pages, |e| List.any(texts(e), |t| Str.starts_with(t, "fastest time over each distance")) and !(List.contains(texts(e), Career.one_month_text)))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), pages) == []
}

# a metric athlete's distance and running pace units, as the race page names them
race_km : Str
race_km = Units.dist_unit(Metric)

race_per_km : Str
race_per_km = Sports.pace_label_for(Metric, "Run")

# A history of one month draws the four readings' tiles in the same row and
# size as a long one's, a first ride's and a first race's alike, so the
# band over the one-month line is never empty
expect {
	ride = GateCareer.career_model(GateKit.athlete_model(GateCareer.one_ride, { w: 980.0, h: 600.0 }), GateCareer.one_ride)
	first = { ..ride, career: { ..ride.career, spines: List.map(ride.career.spines, |s| { ..s, rows: List.take_last(s.rows, 1) }) } }
	one_month = |e| { ..e, model: { ..e.model, career: { ..e.model.career, spines: List.map(e.model.career.spines, |s| { ..s, rows: List.take_first(s.rows, 1) }) } } }
	race = List.map(GateCareer.race_pages(GateCareer.race_models), |e| (one_month(e)).model)
	tiled = |m| {
		texts = List.map(Career.scene(m, GateKit.measure), |p| p.item.text)
		List.len(List.keep_if(Career.boxes(m), |b| Str.contains(b.key, " tile"))) == CareerTiles.shown_cards(m.win.w)
			and List.any(texts, |t| Str.starts_with(t, "moving time"))
			and (CareerTiles.shown_cards(m.win.w) < 4 or List.any(texts, |t| Str.starts_with(t, "sessions")))
	}
	(Career.geom(first)).n == 1 and tiled(first) and !(List.is_empty(race)) and List.all(race, tiled)
}

# The threshold panel's step names no command beside a coach agent: the
# coach's words stand for it; with no agent the command is a step done in a
# terminal, said plainly
expect {
	m0 = GateKit.empty_model({ w: 980.0, h: 600.0 })
	why = [{ fam: "Swim", why: "no swimming session in 60 days holds a 400 m effort between rests that ended above zone 3", next: Sports.css_mark }]
	coached = { ..m0, coach: { ..m0.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } }, career: { ..m0.career, why } }
	alone = { ..m0, coach: { ..m0.coach, on: Bool.False }, career: { ..m0.career, why } }
	!(Say.names_command((Career.why_parts(coached, "Swim")).next))
		and Str.contains((Career.why_parts(alone, "Swim")).next, "in a terminal: stride mark <id> css")
}

# a threshold heart rate has not confirmed says so in its panel's title, for
# the page of its sport and signal alone
expect {
	m0 = GateKit.empty_model({ w: 980.0, h: 600.0 })
	m = { ..m0, health: { ..m0.health, read: Db.parse_health(doctor_unjudged) } }
	run = { fam: "Run", kind: "pace", rows: [] }
	Career.unconfirmed(m, run)
		and !(Career.unconfirmed(m, { ..run, kind: "power" }))
		and !(Career.unconfirmed(m0, run))
		and Career.confirmed_title(Career.strip_title(Metric, run), Bool.True) == "${Str.drop_suffix(Career.strip_title(Metric, run), " - running")}, not confirmed - running"
		and Career.confirmed_title("threshold watts - cycling", Bool.False) == "threshold watts - cycling"
}

# under the threshold panel, the fitness panel keeps fit_least and the hours
# panel hours_least whenever the room holds both floors, a short window's
# and a long legend's included; where it holds less, the hours bars give up
# their room first
expect List.all(
	[{ h: 600.0, foot: 200.0 }, { h: 480.0, foot: 160.0 }, { h: 900.0, foot: 120.0 }],
	|c| List.all(
		[Bool.True, Bool.False],
		|ready| {
			rows = Career.panels_of(980.0, c.h, c.foot, ready, 3, Bool.False)
			p1 = rows.p1b - rows.p1t
			p3 = rows.p3b - rows.p3t
			both = p1 + p3 >= Career.fit_least + Career.hours_least
			if (both) (p1 >= Career.fit_least - 0.01 and p3 >= Career.hours_least - 0.01) else p1 >= F32.min(Career.fit_least, p1 + p3) - 0.01
		},
	),
)

# the four tiles take equal widths across the content, card_gap apart, the
# last ending on the content's right edge
expect List.all(
	[980.0, 1280.0, 1470.0],
	|w| {
		b = |i| CareerTiles.card_box_at(w, Bool.False, i)
		List.all([0, 1, 2], |i| ((b(i + 1)).x - ((b(i)).x + (b(i)).w) - Theme.card_gap).abs() < 0.01 and ((b(i + 1)).w - (b(i)).w).abs() < 0.01)
			and ((b(3)).x + (b(3)).w - Theme.right_edge(w)).abs() < 0.01
			and ((b(0)).x - Theme.edge_l).abs() < 0.01
	},
)

# a threshold line ends in a dot with its value, called the last one, since
# it is what the last session was scored with and not today's threshold;
# where the best is that month the one label names it the best too
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and (Career.geom(e.model)).ready)
	ends = |m| {
		g = Career.geom(m)
		match Career.th_now(GateKit.measure, m.units, g) {
			Ok(t) => List.any(Career.milestones(GateKit.measure, m.units, g), |s| (s.at.x - t.x).abs() < 0.5 and (s.at.y - t.y).abs() < 0.5 and Str.contains(s.text, "last") and !(Str.contains(s.text, "now")))
			Err(_) => Bool.True
		}
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ends(e.model))
}

# The threshold line's end always states its value: where it ends level
# with a best set months before, the best's dot reads "best 247 W" and the
# end's "last ride 247 W", two labels; where the last month is the best,
# one label at the end, "last ride 247 W, its best". Each label is placed
# in both faces, shares no area with any other text and meets no segment
# of the threshold's line, on every page wide enough to state both,
# beside the coach panel too. A plot too narrow for the two labels
# states neither.
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	ends = |m| List.all(
		[GateKit.measure, GateKit.builtin_measure],
		|face| match Career.th_now(face, m.units, Career.geom(m)) {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		},
	)
	stated = |prefix| List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "${GateKit.first_athlete.name} career ending ${prefix}") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)) and ends(e.model))
	clear = |m, face, texts| {
		g = Career.geom(m)
		placed = Career.scene(m, face)
		owned = Career.owned(m, face)
		List.all(
			texts,
			|t| match List.find_first(placed, |p| Str.starts_with(p.item.text, t)) {
				Ok(p) => List.len(List.keep_if(owned, |o| Labels.intersects(o.box, p.box))) == 1 and !(List.any(Career.step_segs(g), |sg| Labels.crosses(p.box, sg)))
				Err(_) => Bool.False
			},
		)
	}
	ok = |e, want| {
		m = e.model
		g = Career.geom(m)
		texts = List.map(Career.milestones(GateKit.measure, m.units, g), |s| s.text)
		w = want(texts)
		!(List.is_empty(w)) and clear(m, GateKit.measure, w) and clear({ ..m, font: GateKit.builtin_font }, GateKit.builtin_measure, w)
	}
	level = |texts| {
		bests = List.keep_if(texts, |t| Str.starts_with(t, "best "))
		lasts = List.keep_if(texts, |t| Str.starts_with(t, "last "))
		same = List.map(bests, |b| Str.join_with(List.drop_first(Str.split_on(b, " "), 1), " ")) == List.map(lasts, |l| Str.join_with(List.drop_first(Str.split_on(l, " "), 2), " "))
		if (List.len(bests) == 1 and List.len(lasts) == 1 and same) List.concat(bests, lasts) else []
	}
	on_best = |texts| {
		one = List.keep_if(texts, |t| Str.starts_with(t, "last ") and Str.ends_with(t, ", its best"))
		if (List.len(one) == 1 and !(List.any(texts, |t| Str.starts_with(t, "best ")))) one else []
	}
	lv = stated("level")
	ob = stated("on its best")
	# a face too wide for any label: neither end is labelled
	wide = |_t, _size, _face| 10000.0
	neither = |m| {
		g = Career.geom(m)
		narrow = match Career.th_now(wide, m.units, g) {
			Err(Narrow) => Bool.True
			_ => Bool.False
		}
		narrow and !(List.any(Career.milestones(wide, m.units, g), |s| Str.contains(s.text, "best") or Str.starts_with(s.text, "last ")))
	}
	!(List.is_empty(lv)) and !(List.is_empty(ob)) and List.any(lv, |e| GateKit.beside(e.model.win))
		and List.all(lv, |e| ok(e, level)) and List.all(ob, |e| ok(e, on_best))
		and List.all(List.concat(lv, ob), |e| neither(e.model))
}

# a sport with no threshold at all draws no threshold panel: no title for
# one and no panel's room, its fitness and hours sharing the card, and on
# that panel's title row the line that says why (Career.none_forms)
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	bare = List.keep_if(GateCareer.career_models, |e| (Career.geom(e.model)).n >= 2 and Career.no_panel(cur(e.model)))
	!(List.is_empty(bare))
		and List.all(
			bare,
			|e| {
				g = Career.geom(e.model)
				texts = List.map(Career.scene(e.model, GateKit.measure), |p| p.item.text)
				g.th_bot - g.th_top < 0.01 and !(List.any(texts, |t| Str.starts_with(t, "threshold"))) and List.any(texts, |t| List.contains(Career.none_forms(g.cur), t))
			},
		)
}

# a career of one sport draws no sport strip, which would only say that
# sport is all of it, and the chart's card runs to the foot in its place
expect {
	ride = GateCareer.career_model(GateKit.athlete_model(GateCareer.one_ride, { w: 980.0, h: 600.0 }), GateCareer.one_ride)
	cb = Career.chart_box(ride)
	List.len(ride.career_sports) == 1
		and !(Career.strip_shown(ride))
		and !(List.any(Career.boxes(ride), |b| Str.contains(b.key, "sport strip")))
		and (cb.y + cb.h - (600.0 - Theme.card_floor)).abs() < 0.01
}

# a history under eight months names its months under their slots, never a
# lone year, the newest always, as many before it as the slots hold
expect {
	cur = |m| Career.spine_at(m.career.spines, m.career.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power")
	short = |m| { ..m, career: { ..m.career, spines: List.map(m.career.spines, |sp| { ..sp, rows: List.take_last(sp.rows, 3) }) } }
	named = |m| {
		g = Career.geom(m)
		texts = List.map(Career.month_texts(g, GateKit.measure, Career.chart_box(m)), |l| l.item.text)
		three = |mo| Str.from_utf8_lossy(List.take_first(Str.to_utf8(Career.month_name(mo.month)), 3))
		newest = (List.last(g.months)).map_ok(three) ?? "?"
		!(List.is_empty(texts)) and List.all(texts, |t| List.any(g.months, |mo| Str.starts_with(t, three(mo)))) and (List.last(texts)).map_ok(|t| Str.starts_with(t, newest)) == Ok(Bool.True)
	}
	!(List.is_empty(pages)) and List.all(pages, |e| named(short(e.model)))
}

# a first month of two sports or more draws its sport mix under the line
# that says the charts start with a second month, as every page does
expect {
	a = GateCareer.five_sports
	m0 = GateCareer.career_model(GateKit.athlete_model(a, { w: 980.0, h: 600.0 }), a)
	m = { ..m0, career: { ..m0.career, spines: List.map(m0.career.spines, |s| { ..s, rows: List.take_last(s.rows, 1) }) } }
	texts = List.map(Career.scene(m, GateKit.measure), |p| p.item.text)
	(Career.geom(m)).n == 1
		and Career.strip_shown(m)
		and List.any(Career.boxes(m), |b| Str.contains(b.key, "sport strip"))
		and (List.contains(texts, Career.one_month_text) or List.any(texts, |t| Str.starts_with(t, "fastest time")))
}

# a seeded start's label stands whole or not at all, at every size, the
# sizes beside the coach panel included: never cut short; and its form
# with no subject stands only after the fitness title, on its row
expect {
	seeded = List.keep_if(GateCareer.career_models, |f| Str.contains(f.name, "career seeded"))
	labels = |f| List.keep_if(Career.owned(f.model, GateKit.measure), |o| Str.contains(o.key, "first four weeks"))
	after_title = |f, o| List.any(Career.owned(f.model, GateKit.measure), |t| Str.starts_with(t.key, "'fitness") and (t.box.y - o.box.y).abs() < 6.0 and t.box.x + t.box.w <= o.box.x)
	!(List.is_empty(seeded))
		and List.all(seeded, |f| List.all(labels(f), |o| List.any(Career.seed_forms(Career.seed_text(f.model, Career.spine_at(f.model.career.spines, f.model.career.spine_idx))), |t| o.key == "'${t}'")))
		and List.all(seeded, |f| List.all(labels(f), |o| o.key != "'${Career.seed_bare}'" or after_title(f, o)))
		and List.any(seeded, |f| !(List.is_empty(labels(f))))
		and List.any(seeded, |f| f.model.win.w < 600.0 and List.any(labels(f), |o| Str.contains(o.key, "your first four weeks")))
}
