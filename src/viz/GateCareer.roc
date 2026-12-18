import core.Sports
import Career
import Chrome
import Db
import GateKit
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
		cur = Career.spine_at(m.career_spines, m.spine_idx)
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
				{ month: m, load: 900 + U64.to_i64_wrap((i * 37) % 600), spine_v: if (gap) 0 else GateKit.round_i(base * shape), fit, partial: i + 1 == n }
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
			career_spines: career_pages(spines, base.career_sports),
			career_tests: List.map(keys.power, |h| { fam: h, month: "2026-03", kind: "cp3-12", signal: "power" }),
			career_fam_months: List.join(List.map(hs, |h| List.map_with_index(GateKit.months, |m, i| { fam: h, month: m, load: 300 + U64.to_i64_wrap((i * 13) % 200), sessions: if (i == 9 or i == 10) 0 else 6, secs: if (i == 9 or i == 10) 0 else 14400 + U64.to_i64_wrap((i * 1700) % 30000) }))),
		}
	}

	# the pages the window's loader makes of a set of trends: each trend as
	# given, then a page for every family with sessions and no trend
	# (Career.cycle_fams), on the fixture months with no threshold in any
	career_pages : List(Db.CareerSpine), List(Db.CareerSport) -> List(Db.CareerSpine)
	career_pages = |spines, sports|
		List.map(
			Career.cycle_fams(List.map(spines, |s| { fam: s.fam, kind: s.kind, months: 0 }), sports),
			|f| match List.find_first(spines, |s| s.fam == f.fam and s.kind == f.kind) {
				Ok(s) => s
				Err(_) => { fam: f.fam, kind: f.kind, rows: List.map(spine_rows(f.fam, "power", 0), |r| { ..r, spine_v: 0 }) }
			},
		)

	# the athlete the window met with runs and no running threshold: short
	# run/walk sessions beside a family with a power trend
	short_runner : GateKit.Athlete
	short_runner = { name: "short runs beside rides", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "Rowing", sessions: 120 }, { sport: "Run", sessions: 20 }] }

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
						w = Career.sport_word(s.sport)
						if (List.contains(words, w)) Err(Named) else Ok("the ${w} segment is not named")
					},
				)
				List.join([outside, pairs, unnamed])
			}
		}

	career_models : List({ name : Str, model : Ui.Model })
	career_models = {
		pages = |name, m| List.map_with_index(m.career_spines, |s, i| { name: "${name} ${s.fam} ${s.kind}", model: { ..m, spine_idx: i } })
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
									pages("${a.name} career with no threshold at ${GateKit.size_name(sz)}", { ..m, career_spines: career_pages([], m.career_sports), career_tests: [] }),
									pages("${a.name} career with filled sessions at ${GateKit.size_name(sz)}", { ..m, filled: GateKit.filled_of(a) }),
									pages("${a.name} career seeded at ${GateKit.size_name(sz)}", { ..m, seed: GateKit.young_seed }),
									pages("${a.name} career seeded with filled sessions at ${GateKit.size_name(sz)}", { ..m, filled: GateKit.filled_of(a), seed: GateKit.young_seed }),
								])
							},
						),
					),
					{
						m = career_model(GateKit.athlete_model(short_runner, sz), short_runner)
						pages("${short_runner.name} career at ${GateKit.size_name(sz)}", { ..m, career_spines: career_pages(List.keep_if(m.career_spines, |s| s.fam != "Run"), m.career_sports) })
					},
					# a history that opens at its best threshold, lower in every
					# month since, a test in that first month and fitness seeded:
					# the best's label and the test's beside the axis's ticks,
					# under the panel's title and the seeded start's note
					{
						m = career_model(GateKit.athlete_model(short_runner, sz), short_runner)
						spines = career_pages(List.map(List.keep_if(m.career_spines, |s| s.fam != "Run"), best_first), m.career_sports)
						tests = List.keep_oks(spines, |s| if (s.kind == Career.no_trend) Err(NoTrend) else Ok({ fam: s.fam, month: first_month, kind: "ftp20", signal: s.kind }))
						pages("${short_runner.name} career seeded, best in its first month at ${GateKit.size_name(sz)}", { ..m, career_spines: spines, career_tests: tests, seed: GateKit.young_seed })
					},
					{
						m = career_model(GateKit.athlete_model(long_names, sz), long_names)
						# stand-up paddling carries power, so it draws a trend
						trends = List.append(List.keep_if(m.career_spines, |s| s.kind != Career.no_trend), { fam: "StandUpPaddling", kind: "power", rows: spine_rows("StandUpPaddling", "power", 1) })
						pages("${long_names.name} career at ${GateKit.size_name(sz)}", { ..m, career_spines: career_pages(trends, m.career_sports) })
					},
					# a first ride: one month on record, beside the streak and the
					# level its hours earn
					{
						m = career_model(GateKit.athlete_model(one_ride, sz), one_ride)
						pages("${one_ride.name} career at ${GateKit.size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| { ..s, rows: List.take_last(s.rows, 1) }) })
					},
					# every trend of the athlete with every family, at one value in
					# every measured month, and measured in one month alone
					{
						a = sparse_athlete
						m = career_model(GateKit.athlete_model(a, sz), a)
						List.concat(
							pages("${a.name} flat career at ${GateKit.size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| sparse_spine(s, Flat)) }),
							pages("${a.name} one threshold month career at ${GateKit.size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| sparse_spine(s, OneMonth)) }),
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
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), GateCareer.career_models) == []

# the same gate in the built-in face, which runs wider than the brand faces:
# the window places the kind chips by the model's own font, so the models
# carry that face as their font
expect GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.builtin_measure), Career.marks(m, GateKit.builtin_measure)), List.map(GateCareer.career_models, |e| { ..e, model: { ..e.model, font: GateKit.builtin_font } })) == []

# The threshold chart's best keeps off every other label at every size the
# gate checks, in both faces: on every settled page that draws a best, its
# label is written once and shares no area with any other text, a history
# that opens at its best among them
expect {
	clear = |m, face| {
		g = Career.geom(m)
		owned = Career.owned(m, face)
		bests = if (g.ready) List.keep_if(owned, |o| Str.starts_with(o.key, "'best ")) else []
		drawn = !(g.ready) or !(Career.p_done(g)) or List.is_empty(Career.best_dots(g)) or List.len(bests) == 1
		drawn and List.all(bests, |b| List.len(List.keep_if(owned, |o| Labels.intersects(o.box, b.box))) == 1)
	}
	first = List.keep_if(GateCareer.career_models, |e| Str.contains(e.name, ", best in its first month at "))
	!(List.is_empty(first))
		and List.all(GateCareer.career_models, |e| clear(e.model, GateKit.measure) and clear({ ..e.model, font: GateKit.builtin_font }, GateKit.builtin_measure))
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

# a threshold page whose every month holds one value draws its step line
# flat with one best, named once; one measured in a single month draws no
# line and says what it measured and when; a page with no threshold says
# none was; and every one of them draws the family's fitness over every
# month, power and pace alike
expect {
	cur = |e| Career.spine_at(e.model.career_spines, e.model.spine_idx)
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
		and !(List.is_empty(bare)) and List.all(bare, |e| lined(e) and List.is_empty(Career.threshold_dots(Career.geom(e.model))) and GateCareer.writes_note(e.model))
}

# every hours bar is narrower than an eighth of the plot, however few
# months the career holds, so a first month never fills half the chart
expect List.all(GateCareer.career_models, |e| List.all(Career.hour_bars(Career.geom(e.model)), |b| b.box.w <= (Career.geom(e.model)).plot_w / 8.0 and b.box.w <= Career.bar_max_w))

# a year whose span holds its name is named, so a first December does not
# cost the full year after it its label: a career starting in December
# names the next year
expect {
	base = List.first(List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")) ?? { name: "", model: GateKit.empty_model({ w: 980.0, h: 600.0 }) }
	late = { ..base.model, career_spines: List.map(base.model.career_spines, |s| { ..s, rows: List.prepend(s.rows, { month: "2023-12", load: 400, spine_v: 0, fit: 10, partial: Bool.False }) }) }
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
	none = List.keep_if(GateCareer.career_models, |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == Career.no_trend)
	runs = List.keep_if(none, |e| Str.starts_with(e.name, GateCareer.short_runner.name) and Str.ends_with(e.name, " Run none"))
	List.len(runs) == List.len(GateKit.sizes) and List.any(none, |e| Str.contains(e.name, "with no threshold"))
}

# the short runner's running page, which has no threshold, says none was
# measured and what would measure one; the rides page beside it draws its
# threshold, and each page's heading names its sport
expect {
	at = |fam| List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.short_runner.name) and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == fam)
	runs = at("Run")
	rides = List.keep_if(at("Ride"), |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")
	says = |e, t| GateKit.writes(Career.owned(e.model, GateKit.measure), t)
	!(List.is_empty(runs)) and !(List.is_empty(rides))
		and List.all(runs, |e| Career.subtitle(e.model) == (if (Theme.narrow(e.model.win.w)) "career - running" else "career - running   F  next sport") and says(e, if (Theme.narrow(e.model.win.w)) "not measured yet" else "not measured yet - a threshold pace needs two hard 20-minute runs without stopping"))
		and List.all(rides, |e| Career.subtitle(e.model) == (if (Theme.narrow(e.model.win.w)) "career - cycling" else "career - cycling   F  next sport") and (Career.geom(e.model)).ready and says(e, if (Theme.narrow(e.model.win.w)) "threshold watts" else "threshold watts - cycling"))
}

# On the career view no legend text shares the rail's column: in both
# faces at every size, every text in the strip's card starts a gap past
# the column the rail and its "level" end in, and some page writes one.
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
	cur = |e| Career.spine_at(e.model.career_spines, e.model.spine_idx)
	List.len(List.keep_if(long, |e| (cur(e)).kind == Career.no_trend)) == 3 * List.len(GateKit.sizes)
		and List.len(List.keep_if(long, |e| (cur(e)).fam == "StandUpPaddling" and (cur(e)).kind == "power")) == List.len(GateKit.sizes)
}

# a trend page of a sport outside every family names it in plain words in
# its heading, and no text on any of the athlete's pages, in either face,
# carries a raw Strava spelling
expect {
	long = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, GateCareer.long_names.name))
	sup = List.keep_if(long, |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == "StandUpPaddling")
	raw = ["standuppaddling", "StandUpPaddling", "highintensityintervaltraining", "HighIntensityIntervalTraining", "backcountryski", "BackcountrySki", "ebikeride", "EBikeRide"]
	!(List.is_empty(sup))
		and List.all(sup, |e| Career.subtitle(e.model) == (if (Theme.narrow(e.model.win.w)) "career - stand up paddling" else "career - stand up paddling   F  next sport"))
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
				|o| o.box.x + o.box.w <= g.plot_r + 4.0 or o.box.y < Career.tiles_bottom(e.model.win.w) or o.box.y > g.bars_bot,
			),
		)
	},
)

# a sport trained for under an hour and under a kilometre says so on its
# cards in minutes and tenths, never as 0 h or 0 km; the hours axis's zero
# baseline, under the cards, is not a card
expect {
	short = |e| { ..e.model, career_sports: [{ sport: "Ride", sessions: 1, hours10: 7, dist_m: 400.0 }] }
	rides = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == "Ride")
	keys = |m| List.map(List.keep_if(Career.owned(m, GateKit.measure), |o| o.box.y < Career.tiles_bottom(m.win.w)), |o| o.key)
	!(List.is_empty(rides))
		and List.all(rides, |e| List.contains(keys(short(e)), "'42 min'") and List.contains(keys(short(e)), "'0.4 km'") and !(List.contains(keys(short(e)), "'0 h'")) and !(List.contains(keys(short(e)), "'0 km'")))
}

# a sport whose fitness peaks in its latest month labels that point once,
# as now and peak, and writes neither label alone, in either face
expect {
	ride = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")
	rising = |m| { ..m, career_spines: List.map(m.career_spines, |s| { ..s, rows: List.map_with_index(s.rows, |r, i| { ..r, fit: 100 + U64.to_i64_wrap(i) * 10 }) }) }
	labelled = |e, measure| {
		m = rising(e.model)
		keys = List.map(Career.owned(m, measure), |o| o.key)
		top = List.fold(List.map((Career.spine_at(m.career_spines, m.spine_idx)).rows, |r| r.fit), 0.I64, |a, f| if (f > a) f else a)
		w = Career.fit_word(top)
		List.len(List.keep_if(keys, |k| k == "'now ${w}, peak'")) == 1 and !(List.contains(keys, "'now ${w}'")) and !(List.contains(keys, "'peak ${w}'"))
	}
	!(List.is_empty(ride)) and List.all(ride, |e| labelled(e, GateKit.measure) and labelled(e, GateKit.builtin_measure))
}

# a sport with no threshold by nature says so in its threshold panel,
# never "not measured", which promises a measurement; a sport whose
# threshold is yet to be measured says not measured, or not set and why
expect {
	cur = |e| Career.spine_at(e.model.career_spines, e.model.spine_idx)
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
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| ((Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power") or (Str.starts_with(e.name, "Rowing only career at ") and (cur(e.model)).kind == "pace")) and Career.p_done(Career.geom(e.model)))
	stale = |m| {
		n = List.len((cur(m)).rows)
		{ ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i + 3 >= n) { ..r, spine_v: 0 } else r) }) }
	}
	gapped = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else r) }) }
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
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	zero = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map(sp.rows, |r| { ..r, fit: 0 }) }) }
	ok = |m| {
		g = Career.geom(m)
		keys = List.map(Career.owned(m, GateKit.measure), |o| o.key)
		!(g.scored) and List.is_empty(Career.spine_segs(g)) and List.is_empty(Career.page_ticks(m, g))
			and List.any(keys, |k| k == "'${Career.unscored_text((cur(m)).fam)}'" or Str.starts_with(k, "'no scored load yet"))
			and !(List.any(keys, |k| Str.starts_with(k, "'now ") or Str.starts_with(k, "'peak ") or k == "'peak fitness'" or k == "'now'"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(zero(e.model)))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.map(pages, |e| { ..e, model: zero(e.model) })) == []
}

# A history shorter than the eight-month axis stands in its middle: its
# first and last months are as far from the plot's centre on either side
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power")
	short = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.take_last(sp.rows, 3) }) }
	centred = |m| {
		g = Career.geom(m)
		mid = g.plot_l + g.plot_w / 2.0
		g.n == 3 and ((Career.xf(g, 0) + Career.xf(g, g.n - 1)) / 2.0 - mid).abs() < 0.5
	}
	!(List.is_empty(pages)) and List.all(pages, |e| centred(short(e.model)))
}

# A threshold that resumes after months with none marks the month it
# resumes in with a dot, a new best or not
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	gapped = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else if (i == 3) { ..r, spine_v: 1 } else r) }) }
	ok = |m| {
		g = Career.geom(m)
		p = { x: Career.xf(g, 3), y: Career.yf(g, 1) }
		List.contains(Career.resume_dots(g), p)
			and List.any(Career.marks(m, GateKit.measure), |k| Str.starts_with(k.key, "the resumed threshold dot"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(gapped(e.model)))
}

# On every settled career page the best's label stands clear of the
# threshold's line and its carries: no segment of them crosses its text
expect List.all(
	GateCareer.career_models,
	|e| {
		g = Career.geom(e.model)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(e.model, GateKit.measure), |p| Str.starts_with(p.item.text, "best "))
		!(Career.p_done(g)) or List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	},
)

# A best at the first month, the line running on at its height, labels
# above or below its dot and never along the line: on every size, the
# label's box meets no segment of the threshold's steps, and the page
# passes the gate
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(GateCareer.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	firstbest = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i < 3) { ..r, spine_v: 2470 } else if (i < 6) { ..r, spine_v: 2050 } else { ..r, spine_v: 2470 }) }) }
	ok = |m| {
		g = Career.geom(m)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(m, GateKit.measure), |p| Str.starts_with(p.item.text, "best "))
		List.len(best) == 1 and List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(firstbest(e.model)))
		and GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.map(pages, |e| { ..e, model: firstbest(e.model) })) == []
}

# DIAG-START
diag_fails : List(Str)
diag_fails = GateKit.failures(|m| GateKit.judge(Career.owned(m, GateKit.measure), Career.marks(m, GateKit.measure)), List.keep_if(GateCareer.career_models, |e| Str.contains(e.name, ", best in its first month at ")))

expect !(List.any(diag_fails, |f| Str.contains(f, "'ftp20 test' overlaps")))

expect !(List.any(diag_fails, |f| Str.contains(f, "overlaps 'ftp20 test'")))

expect !(List.any(diag_fails, |f| Str.contains(f, "'best ")))

expect !(List.any(diag_fails, |f| Str.contains(f, "overlaps 'best")))

expect !(List.any(diag_fails, |f| Str.contains(f, "threshold watts")))

expect !(List.any(diag_fails, |f| Str.contains(f, "covers")))

expect !(List.any(diag_fails, |f| Str.contains(f, "leaves its region")))

expect !(List.any(diag_fails, |f| Str.contains(f, "fitness starts")))

expect !(List.any(diag_fails, |f| Str.contains(f, "Ride power")))

expect !(List.any(diag_fails, |f| Str.contains(f, "Rowing power")))

expect !(List.any(diag_fails, |f| Str.contains(f, "Rowing pace")))

expect !(List.any(diag_fails, |f| Str.contains(f, "' overlaps '")))

expect !(List.any(diag_fails, |f| Str.contains(f, "test dot")))

expect !(List.any(diag_fails, |f| Str.contains(f, "best threshold dot")))

expect !(List.any(diag_fails, |f| Str.contains(f, "W' overlaps")))

expect !(List.any(diag_fails, |f| Str.contains(f, "overlaps '2")))

expect !(List.any(diag_fails, |f| Str.contains(f, "overlaps '1")))

expect !(List.any(diag_fails, |f| Str.contains(f, "'ftp20 test' covers")))

expect !(List.any(diag_fails, |f| Str.contains(f, "'best")))

expect !(List.any(diag_fails, |f| Str.contains(f, "career -")))

expect !(List.any(diag_fails, |f| Str.contains(f, "seeded from")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 0)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 1)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 2)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 3)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 4)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 5)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 6)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 7)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 8)) ?? { w: 0.0, h: 0.0 })} ")))

expect !(List.any(diag_fails, |f| Str.contains(f, " at ${GateKit.size_name((List.get(GateKit.sizes, 9)) ?? { w: 0.0, h: 0.0 })} ")))

expect List.len(GateKit.sizes) < 9

expect List.len(GateKit.sizes) < 7
# DIAG-END

diag_first : List({ name : Str, model : Ui.Model })
diag_first = List.keep_if(GateCareer.career_models, |e| Str.contains(e.name, ", best in its first month at ") and Str.contains(e.name, "Ride power"))

diag_best : Ui.Model -> List({ box : Labels.Rect, dot : { x : F32, y : F32 } })
diag_best = |m| {
	g = Career.geom(m)
	d = (List.last(Career.best_dots(g))) ?? { x: 0.0, y: 0.0, i: 0, v: 0 }
	List.map(List.keep_if(Career.scene(m, GateKit.measure), |p| Str.starts_with(p.item.text, "best ")), |p| { box: p.box, dot: { x: d.x, y: d.y } })
}

expect List.all(diag_first, |e| List.all(diag_best(e.model), |b| b.box.y + b.box.h <= b.dot.y))

expect List.all(diag_first, |e| List.all(diag_best(e.model), |b| b.box.y >= b.dot.y))

expect List.all(diag_first, |e| List.all(diag_best(e.model), |b| b.box.x >= b.dot.x))

expect List.all(diag_first, |e| List.all(diag_best(e.model), |b| b.box.x + b.box.w <= b.dot.x))

expect List.all(diag_first, |e| List.len(diag_best(e.model)) == 1)

expect List.all(diag_first, |e| (Career.geom(e.model)).th_top < (List.last(Career.best_dots(Career.geom(e.model))) ?? { x: 0.0, y: 0.0, i: 0, v: 0 }).y - 20.0)
# DIAG-END2
