import rr.Text
import core.Bus
import core.Load
import core.Series
import core.Words
import core.Weather
import core.Sports
import core.ZoneSource
import map.Geo
import map.Mvt
import map.Tiles
import Agent
import Board
import Career
import Chart
import Chrome
import Curve
import Db
import DisplayScale
import Heat
import Hud
import Labels
import Map
import Marks
import MapNames
import Pane
import Plan
import Ramp
import Scene
import Scroll
import Segmented
import Strength
import Sync
import Table
import Term
import TermGrid
import TermView
import Theme
import Trace
import Ui
import Weeks
import Zones
import "Agent.roc" as agent_src : Str
import "Board.roc" as board_src : Str
import "Career.roc" as career_src : Str
import "Chart.roc" as chart_src : Str
import "Chrome.roc" as chrome_src : Str
import "Curve.roc" as curve_src : Str
import "Days.roc" as days_src : Str
import "Db.roc" as db_src : Str
import "DisplayScale.roc" as display_scale_src : Str
import "Glyphs.roc" as glyphs_src : Str
import "../map/Earcut.roc" as earcut_src : Str
import "../map/Geo.roc" as geo_src : Str
import "Heat.roc" as heat_src : Str
import "Health.roc" as health_src : Str
import "Hud.roc" as hud_src : Str
import "Labels.roc" as labels_src : Str
import "Map.roc" as map_src : Str
import "Marks.roc" as marks_src : Str
import "MapNames.roc" as map_names_src : Str
import "Motion.roc" as motion_src : Str
import "../map/Mvt.roc" as mvt_src : Str
import "Pane.roc" as pane_src : Str
import "../map/Pbf.roc" as pbf_src : Str
import "Plan.roc" as plan_src : Str
import "Platform.roc" as platform_src : Str
import "Ramp.roc" as ramp_src : Str
import "Scene.roc" as scene_src : Str
import "Scroll.roc" as scroll_src : Str
import "Segmented.roc" as segmented_src : Str
import "Digest.roc" as digest_src : Str
import "Shapes.roc" as shapes_src : Str
import "Strength.roc" as strength_src : Str
import "Sync.roc" as sync_src : Str
import "Table.roc" as table_src : Str
import "Term.roc" as term_src : Str
import "TermGrid.roc" as term_grid_src : Str
import "TermKeys.roc" as term_keys_src : Str
import "TermView.roc" as term_view_src : Str
import "Theme.roc" as theme_src : Str
import "../map/Tiles.roc" as tiles_src : Str
import "Trace.roc" as trace_src : Str
import "Ui.roc" as ui_src : Str
import "Weeks.roc" as weeks_src : Str
import "Wrap.roc" as wrap_src : Str
import "Zones.roc" as zones_src : Str
import "main.roc" as main_src : Str

Gate :: [].{
	# ── the label gate ──────────────────────────────────────────────────────
	# A headless layout pass of every view over fixture athletes at the
	# minimum, default and wide window sizes. Every scene's placed text, the
	# chrome's, the splash's, the XP sheet's and every hover card's included,
	# must hold no two overlapping boxes, no box outside its region and no
	# character the window draws no glyph for (Labels.check); on
	# every view no text may cover a shape but the one it is written inside
	# (Labels.covers), and no text may call a load TSS (wording); the boot
	# splash and the XP rail's sheet run the first check and the wording
	# rule. The athletes come from the sport families in core.Sports, one
	# per family plus a mixed one carrying a single session of a sport no
	# family holds, and every pace family is also drawn in imperial units.
	# Text is measured with headless fonts carrying the shipped faces'
	# advances, so the gate needs no font file.

	# the data face's metrics as the window loads them: JetBrains Mono's
	# advance is 600 of 1320 units of line height, and the 24 px atlas
	# truncates each advance to whole pixels, 10 at that size, for every glyph
	data_font : Text.Font
	data_font = { ..Text.font_stub, metrics: { base_size: 24.0, line_spacing: 0.0, fallback_index: 0, glyphs: [{ codepoint: 0, advance_x: 10.0, offset_x: 0.0, offset_y: 0.0, width: 10.0, height: 24.0 }] } }

	# the prose face's metrics as the window loads them: Quicksand Medium's
	# advances for the printable ASCII range, scaled to its 24 px atlas (1250
	# units of line height) and truncated the way the atlas truncates them; a
	# code point outside the range measures as the widest glyph
	prose_font : Text.Font
	prose_font = {
		..Text.font_stub,
		metrics: {
			base_size: 24.0,
			line_spacing: 0.0,
			fallback_index: 0,
			glyphs: List.prepend(
				List.map_with_index(quicksand_advances, |a, i| { codepoint: 32 + U64.to_u32_wrap(i), advance_x: a, offset_x: 0.0, offset_y: 0.0, width: a, height: 24.0 }),
				{ codepoint: 0, advance_x: 18.0, offset_x: 0.0, offset_y: 0.0, width: 18.0, height: 24.0 },
			),
		},
	}

	quicksand_advances : List(F32)
	quicksand_advances = [5, 3, 7, 12, 10, 14, 12, 3, 7, 7, 5, 10, 3, 7, 3, 9, 11, 6, 10, 9, 9, 10, 10, 9, 10, 10, 3, 3, 10, 9, 10, 9, 18, 12, 12, 12, 13, 10, 10, 13, 13, 4, 11, 13, 10, 15, 13, 14, 11, 15, 12, 10, 11, 13, 12, 18, 11, 10, 12, 7, 9, 7, 9, 12, 4, 11, 11, 9, 11, 10, 6, 11, 10, 3, 5, 10, 4, 17, 10, 11, 11, 11, 7, 8, 6, 10, 9, 14, 9, 10, 9, 8, 3, 8, 8]

	measure : Scene.Measure
	measure = Scene.measure_with(data_font, prose_font)

	# the platform's built-in face, which the window draws both faces in when
	# the brand fonts cannot be read: a 10 px atlas whose glyphs carry no
	# advance, so each measures its width, here for the printable ASCII
	# range as Draw.read_builtin_font! reports it; a code point outside the range
	# measures as the platform's fallback glyph, the space
	builtin_font : Text.Font
	builtin_font = {
		..Text.font_stub,
		metrics: {
			base_size: 10.0,
			line_spacing: 0.0,
			fallback_index: 0,
			glyphs: List.map_with_index(builtin_widths, |w, i| { codepoint: 32 + U64.to_u32_wrap(i), advance_x: 0.0, offset_x: 0.0, offset_y: 0.0, width: w, height: 10.0 }),
		},
	}

	builtin_widths : List(F32)
	builtin_widths = [3, 1, 4, 6, 5, 7, 6, 2, 3, 3, 5, 5, 2, 4, 1, 7, 5, 2, 5, 5, 5, 5, 5, 5, 5, 5, 1, 1, 3, 4, 3, 6, 7, 6, 6, 6, 6, 6, 6, 6, 6, 3, 5, 6, 5, 7, 6, 6, 6, 6, 6, 6, 7, 6, 7, 7, 6, 6, 6, 2, 7, 2, 3, 5, 2, 5, 5, 5, 5, 5, 4, 5, 5, 1, 2, 5, 2, 5, 5, 5, 5, 5, 5, 5, 4, 5, 5, 5, 5, 5, 5, 3, 1, 3, 4]

	builtin_measure : Scene.Measure
	builtin_measure = Scene.measure_with(builtin_font, builtin_font)

	# the window's logical sizes: the minimum, the default window at the
	# default scale and at 100%, a wide display, and the views' share of
	# the default and the smallest window with the coach panel open, each
	# once
	sizes : List({ w : F32, h : F32 })
	sizes = {
		at = |pct, w, h| {
			l = DisplayScale.layout(pct, { w, h })
			{ w: l.w, h: l.h }
		}
		all = List.concat(
			[
				at(100, I32.to_f32(DisplayScale.min_width), I32.to_f32(DisplayScale.min_height)),
				at(DisplayScale.default_percent, I32.to_f32(Theme.win_w), I32.to_f32(Theme.win_h)),
				at(100, I32.to_f32(Theme.win_w), I32.to_f32(Theme.win_h)),
				at(100, 2560.0, 1440.0),
			],
			panel_sizes,
		)
		# the default window at the default scale is the minimum layout, so a
		# size listed twice is laid out once
		List.fold(all, [], |acc, sz| if (List.any(acc, |a| (a.w - sz.w).abs() < 0.5 and (a.h - sz.h).abs() < 0.5)) acc else List.append(acc, sz))
	}

	# The windows the coach panel is gated in, each at the scale the closed
	# window draws it: the default window at the default scale, where the
	# views keep their minimum; the smallest window; the default window at
	# 100%, split at the default and with the divider dragged to the views'
	# minimum; and a wide display at the default scale. Each carries the
	# views' share of it, a stacked title row's shift taken off its height,
	# and the coach's panel.
	panel_windows : List({ full : { w : F32, h : F32 }, views : { w : F32, h : F32 }, coach : Labels.Rect })
	panel_windows =
		List.map(
			[
				{ px: { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }, pct: DisplayScale.default_percent, split: Pane.default_split },
				{ px: { w: I32.to_f32(DisplayScale.min_width), h: I32.to_f32(DisplayScale.min_height) }, pct: DisplayScale.default_percent, split: Pane.default_split },
				{ px: { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }, pct: 100, split: Pane.default_split },
				{ px: { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }, pct: 100, split: 0.0 },
				{ px: { w: 2560.0, h: 1440.0 }, pct: DisplayScale.default_percent, split: Pane.default_split },
			],
			|w| {
				l = Pane.layout(w.pct, w.split, w.px)
				vw = Pane.views_w(l)
				shift = if (Chrome.stacked(vw)) Chrome.stack_shift else 0.0
				{ full: l.full, views: { w: vw, h: l.full.h - shift }, coach: l.coach }
			},
		)

	panel_sizes : List({ w : F32, h : F32 })
	panel_sizes = List.map(panel_windows, |p| p.views)

	# a size the views take beside the open coach panel
	beside : { w : F32, h : F32 } -> Bool
	beside = |sz| List.any(panel_sizes, |p| (p.w - sz.w).abs() < 0.5 and (p.h - sz.h).abs() < 0.5)

	# ── the athletes ────────────────────────────────────────────────────────
	Athlete : { name : Str, units : [Metric, Imperial], sports : List({ sport : Str, sessions : I64 }) }

	# every family's head, in the families table's order
	heads : List(Str)
	heads = List.keep_oks(Sports.families, |f| List.first(f.sports))

	# a strength-like sport no family holds: the mixed athlete's one-off
	rare : Str
	rare = (List.first(List.keep_if(Sports.strength_like, |s| Sports.members(s) == [s]))) ?? "Crossfit"

	# the first fixture athlete, the one a single-board expect reads
	first_athlete : Athlete
	first_athlete = (List.first(athletes)) ?? { name: "none", units: Metric, sports: [] }

	athletes : List(Athlete)
	athletes = {
		solo = |h, units, tag| { name: "${h}${tag}", units, sports: [{ sport: h, sessions: 140 }] }
		List.join([
			List.map(heads, |h| solo(h, Metric, " only")),
			List.map(List.keep_if(heads, |h| List.contains(Sports.pace_target_families, h)), |h| solo(h, Imperial, " only, imperial")),
			[{ name: "mixed with one ${rare}", units: Metric, sports: List.append(List.map_with_index(heads, |h, i| { sport: h, sessions: 300 - 40 * U64.to_i64_wrap(i) }), { sport: rare, sessions: 1 }) }],
		])
	}

	athlete_heads : Athlete -> List(Str)
	athlete_heads = |a| List.keep_if(heads, |h| List.any(a.sports, |s| s.sport == h))

	# the curves an athlete has: a power curve for every endurance family, a
	# pace curve for every family a pace unit fits
	curve_keys_of : Athlete -> Db.CurveKeys
	curve_keys_of = |a| {
		hs = athlete_heads(a)
		{ power: List.keep_if(hs, |h| Sports.class(h) == Endurance), pace: List.map(List.keep_if(hs, |h| List.contains(Sports.pace_target_families, h)), |h| "pace:${h}") }
	}

	# ── the calendar the fixtures live on: the last days up to the as-of day,
	# and the months of the career ───────────────────────────────────────────
	today : Str
	today = "2026-11-12"

	# 2026-09-01 is a Tuesday; dow counts Monday as 1
	heat_days : List(Db.HeatDay)
	heat_days = {
		days = List.join([
			List.map(seq(30), |d| "2026-09-${two(d)}"),
			List.map(seq(31), |d| "2026-10-${two(d)}"),
			List.map(seq(12), |d| "2026-11-${two(d)}"),
		])
		List.map_with_index(days, |day, i| { day, tss: if (i % 7 == 3) 0 else 40 + U64.to_i64_wrap(i % 5) * 20, dow: U64.to_i64_wrap((i + 1) % 7) + 1 })
	}

	# 1 through n
	seq : I64 -> List(I64)
	seq = |n| List.map_with_index(List.repeat({}, I64.to_u64_wrap(n)), |_u, i| U64.to_i64_wrap(i) + 1)

	two : I64 -> Str
	two = |n| if (n < 10) "0${I64.to_str(n)}" else I64.to_str(n)

	months : List(Str)
	months = List.join(List.map([2024, 2025, 2026], |y| List.keep_oks(seq(12), |m| if (y == 2026 and m > 11) Err(Future) else Ok("${I64.to_str(y)}-${two(m)}"))))

	# ── the power view's fixtures ───────────────────────────────────────────
	power_rungs : List({ rung : Str, secs : I64, share : F32 })
	power_rungs = [{ rung: "5s", secs: 5, share: 3.2 }, { rung: "15s", secs: 15, share: 2.2 }, { rung: "30s", secs: 30, share: 1.7 }, { rung: "1min", secs: 60, share: 1.35 }, { rung: "5min", secs: 300, share: 1.1 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "20min", secs: 1200, share: 1.0 }, { rung: "60min", secs: 3600, share: 0.92 }]

	pace_rungs : List({ rung : Str, secs : I64, share : F32 })
	pace_rungs = [{ rung: "5min", secs: 300, share: 1.06 }, { rung: "10min", secs: 600, share: 1.03 }, { rung: "20min", secs: 1200, share: 1.0 }]

	# a 20-minute value for a curve key: 250 W on a power curve; on a pace
	# curve the speed of a plausible pace over the family's own distance
	base_of : Str -> F32
	base_of = |key|
		if Str.starts_with(key, "pace:") {
			fam = Sports.canonical(Str.drop_prefix(key, "pace:"))
			dist = Sports.pace_unit(fam).dist_m
			secs = if (dist >= 1000) 300 else if (dist >= 500) 115 else 95
			I64.to_f32(dist) * 1000.0 / I64.to_f32(secs)
		} else {
			250.0
		}

	round_i : F32 -> I64
	round_i = |v| F32.round_to_i64_try(v) ?? 0

	# One power view per curve key and range. The range picks the story: 30
	# days gained on the window before with a usable fit, so no test is due;
	# 60 days fell back from the window before with a fit through steady
	# efforts, so a test is due; 90 days moved both ways with a marked test
	# in force.
	curve_model : Ui.Model, Athlete, Str, I64 -> Ui.Model
	curve_model = |base, a, key, days| {
		pace = Str.starts_with(key, "pace:")
		ladder = if (pace) pace_rungs else power_rungs
		b = base_of(key)
		n = List.len(ladder)
		rec = |r| r.share * b
		prs = List.map(ladder, |r| { secs: r.secs, w: round_i(rec(r)) })
		now_share = |i| if (days == 30) (if (i + 2 >= n) 1.0 else 0.9) else if (days == 60) (if (i < 4) 0.86 - 0.01 * U64.to_f32(i) else 0.85) else if (i % 2 == 0) 0.93 else 0.97
		prev_share = |i| if (days == 30) 0.88 else if (days == 60) 0.95 else if (i % 3 == 0) 0.99 else 0.94
		pt = |r, share| { dur_s: r.secs, watts: I64.to_f32(round_i(rec(r) * share)) }
		curve = List.map_with_index(ladder, |r, i| pt(r, now_share(i)))
		prev = List.map_with_index(ladder, |r, i| pt(r, prev_share(i)))
		r20 = rec({ rung: "20min", secs: 1200, share: 1.0 })
		fit =
			if days == 30 {
				band = Curve.d_prime_band(Str.drop_prefix(key, "pace:"))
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
			curve_keys: curve_keys_of(a),
			est_power: [],
			curve_days: days,
			prs,
			curve,
			curve_prev: prev,
			curve_info: { fit, test, thr: if (pace) r20 * 0.95 / 1000.0 else r20 * 0.95, thr_known: Bool.True, from_test: days == 90, why: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "" },
		}
	}

	curve_models : List({ name : Str, model : Ui.Model })
	curve_models =
		List.join(
			List.map(
				athletes,
				|a| {
					keys = curve_keys_of(a)
					List.join(
						List.map(
							sizes,
							|sz| {
								base = athlete_model(a, sz)
								List.join(List.map(List.concat(keys.power, keys.pace), |key| List.map([30, 60, 90], |days| { name: "${a.name} power ${key} ${I64.to_str(days)}d at ${size_name(sz)}", model: curve_model(base, a, key, days) })))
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
				sizes,
				|sz| List.join(
					List.map(
						long_sports,
						|key| List.map([30, 60, 90], |days| { name: "${a.name} power ${key} ${I64.to_str(days)}d at ${size_name(sz)}", model: { ..curve_model(athlete_model(a, sz), a, key, days), curve_keys: { power: List.concat(["Ride", "Rowing"], long_sports), pace: ["pace:Rowing"] } } }),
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
	size_name : { w : F32, h : F32 } -> Str
	size_name = |sz| "${I64.to_str(round_i(sz.w))}x${I64.to_str(round_i(sz.h))}"

	# ── the career view's fixtures ──────────────────────────────────────────
	# a family's month-close threshold at its kind's resolution (watts and kg
	# in tenths, pace in mm/s): a climb out of a valley to a peak, a two-month
	# gap with no session, and a last month that is the peak again on every
	# other family. Its fitness, in tenths, rises and falls through every
	# month from the family's first, which comes later the later the family
	# is listed, and carries on through the gap.
	spine_rows : Str, Str, U64 -> List(Db.CareerMonth)
	spine_rows = |fam, kind, k| {
		base = if (kind == "power") 2500.0 else if (kind == "tonnage") 60000.0 else base_of("pace:${fam}")
		n = List.len(months)
		List.map_with_index(
			months,
			|m, i| {
				t = U64.to_f32(i) / U64.to_f32(n - 1)
				shape = if (t < 0.3) 1.0 - t else if (t < 0.85) 0.7 + (t - 0.3) * 0.7 else 1.08 - (t - 0.85) * (if (k % 2 == 0) -0.4 else 0.6)
				gap = i == 9 or i == 10
				fit = if (i < k) -1 else 200 + U64.to_i64_wrap((i * 53) % 400)
				{ month: m, load: 900 + U64.to_i64_wrap((i * 37) % 600), spine_v: if (gap) 0 else round_i(base * shape), fit, partial: i + 1 == n }
			},
		)
	}

	career_model : Ui.Model, Athlete -> Ui.Model
	career_model = |base, a| {
		hs = athlete_heads(a)
		keys = curve_keys_of(a)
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
			career_fam_months: List.join(List.map(hs, |h| List.map_with_index(months, |m, i| { fam: h, month: m, load: 300 + U64.to_i64_wrap((i * 13) % 200), sessions: if (i == 9 or i == 10) 0 else 6, secs: if (i == 9 or i == 10) 0 else 14400 + U64.to_i64_wrap((i * 1700) % 30000) }))),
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
	short_runner : Athlete
	short_runner = { name: "short runs beside rides", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "Rowing", sessions: 120 }, { sport: "Run", sessions: 20 }] }

	# an athlete whose sports sit in no family and carry long Strava names,
	# beside a ride trend: stand-up paddling with a power trend, the rest
	# pages without one, each named on its cards and in its heading
	long_names : Athlete
	long_names = { name: "long sport names beside rides", units: Metric, sports: [{ sport: "Ride", sessions: 300 }, { sport: "HighIntensityIntervalTraining", sessions: 60 }, { sport: "StandUpPaddling", sessions: 40 }, { sport: "BackcountrySki", sessions: 30 }, { sport: "EBikeRide", sessions: 20 }] }

	# the athlete after a first sync: one ride
	one_ride : Athlete
	one_ride = { name: "one ride", units: Metric, sports: [{ sport: "Ride", sessions: 1 }] }

	# the athlete whose career carries a trend of every kind in every family
	sparse_athlete : Athlete
	sparse_athlete = List.last(athletes) ?? one_ride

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

	# the career view's text on the composition strip's band: every
	# 10-point text from just above the strip to below its name row
	strip_band : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	strip_band = |m, face| {
		row = Career.comp_y(m.win.h)
		List.keep_if(Career.scene(m, face), |p| p.item.size == 10.0 and p.box.y >= row - 6.0 and p.box.y <= row + 30.0)
	}

	# the career strip lines up with the plots and names its sports under
	# itself: its first segment starts at plot_l and its last ends the
	# plots' width, at the sweep's progress, past it; every text on its band
	# sits in the one row under the strip, inside the plots' width
	strip_lined : Ui.Model, Scene.Measure -> Bool
	strip_lined = |m, face| {
		g = Career.geom(m)
		segs = Career.strip(m, g)
		start = (List.first(List.map(segs, |s| s.x0))) ?? g.plot_l
		end = List.fold(segs, g.plot_l, |a, s| F32.max(a, s.x0 + s.seg))
		row = Career.comp_y(m.win.h)
		spans = List.is_empty(segs) or (start - g.plot_l).abs() < 0.01 and (end - (g.plot_l + g.plot_w * g.p)).abs() < 0.01
		under = |p| (p.box.y - (row + 15.0)).abs() < 0.01 and p.box.x >= g.plot_l - 0.01 and p.box.x + p.box.w <= g.plot_l + g.plot_w + 0.01
		spans and List.all(strip_band(m, face), under)
	}

	career_models : List({ name : Str, model : Ui.Model })
	career_models = {
		pages = |name, m| List.map_with_index(m.career_spines, |s, i| { name: "${name} ${s.fam} ${s.kind}", model: { ..m, spine_idx: i } })
		List.join(
			List.map(
				sizes,
				|sz| List.join([
					List.join(
						List.map(
							athletes,
							|a| {
								m = career_model(athlete_model(a, sz), a)
								List.join([
									pages("${a.name} career at ${size_name(sz)}", m),
									# no threshold anywhere: every family is a page without a trend
									pages("${a.name} career with no threshold at ${size_name(sz)}", { ..m, career_spines: career_pages([], m.career_sports), career_tests: [] }),
									pages("${a.name} career with filled sessions at ${size_name(sz)}", { ..m, filled: filled_of(a) }),
								])
							},
						),
					),
					{
						m = career_model(athlete_model(short_runner, sz), short_runner)
						pages("${short_runner.name} career at ${size_name(sz)}", { ..m, career_spines: career_pages(List.keep_if(m.career_spines, |s| s.fam != "Run"), m.career_sports) })
					},
					{
						m = career_model(athlete_model(long_names, sz), long_names)
						# stand-up paddling carries power, so it draws a trend
						trends = List.append(List.keep_if(m.career_spines, |s| s.kind != Career.no_trend), { fam: "StandUpPaddling", kind: "power", rows: spine_rows("StandUpPaddling", "power", 1) })
						pages("${long_names.name} career at ${size_name(sz)}", { ..m, career_spines: career_pages(trends, m.career_sports) })
					},
					# a first ride: one month on record, beside the streak and the
					# level its hours earn
					{
						m = career_model(athlete_model(one_ride, sz), one_ride)
						pages("${one_ride.name} career at ${size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| { ..s, rows: List.take_last(s.rows, 1) }) })
					},
					# every trend of the athlete with every family, at one value in
					# every measured month, and measured in one month alone
					{
						a = sparse_athlete
						m = career_model(athlete_model(a, sz), a)
						List.concat(
							pages("${a.name} flat career at ${size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| sparse_spine(s, Flat)) }),
							pages("${a.name} one threshold month career at ${size_name(sz)}", { ..m, career_spines: List.map(m.career_spines, |s| sparse_spine(s, OneMonth)) }),
						)
					},
					# an empty database: no page at all
					[{ name: "empty career at ${size_name(sz)}", model: { ..empty_model(sz), view: 8 } }],
				]),
			),
		)
	}

	# ── the model every fixture starts from ─────────────────────────────────
	athlete_model : Athlete, { w : F32, h : F32 } -> Ui.Model
	athlete_model = |a, sz| {
		p = Text.Prepared.stub
		{
			..empty_model(sz),
			units: a.units,
			heat: heat_days,
			career_sports: List.map(a.sports, |s| { sport: s.sport, sessions: s.sessions, hours10: s.sessions * 12, dist_m: if (Sports.class(s.sport) == StrengthLike) 0.0 else I64.to_f64(s.sessions) * 30000.0 }),
			subs: [{ p, r: 30, chip: p }, { p, r: 60, chip: p }, { p, r: 90, chip: p }],
		}
	}

	# the approximated sessions a fixture athlete carries where a view's
	# filled note is judged: 104 of every sport it trains at its usual
	# effort and 104 from scaled heart rate, on a day every board range and
	# the load mode's weeks draw, so each view writes the note naming both,
	# the longest of its three forms (Chrome.filled_note), at its widest count
	filled_of : Athlete -> List(Db.Filled)
	filled_of = |a| List.join(List.map(a.sports, |s| List.concat(List.repeat({ sport: s.sport, day: "2026-11-10", scaled: False }, 104), List.repeat({ sport: s.sport, day: "2026-11-10", scaled: True }, 104))))

	# each family a fixture athlete trains, fittest first as the engine lists
	# them, with a fitness of three digits so every reading is as wide as one
	# gets: the first trained on the as-of day and each later one 20 days
	# before the one ahead of it, so a 30-day board names fewer families than
	# a 90-day one, and a family past the 90 days is named by none
	fam_fit_of : Athlete -> List(Db.FamFit)
	fam_fit_of = |a| {
		n = List.len(series_days)
		List.map_with_index(a.sports, |s, i| { fam: s.sport, fit: 148.24 - 6.5 * U64.to_f64(i), last: if (20 * i < n) (List.get(series_days, n - 1 - 20 * i)) ?? "" else "2026-05-01" })
	}

	empty_model : { w : F32, h : F32 } -> Ui.Model
	empty_model = |sz| {
		p = Text.Prepared.stub
		t = { p, s: "", size: 13.0 }
		{
			title: p,
			subs: [],
			leg_fit: p,
			leg_fat: p,
			leg_form: p,
			ev_label: t,
			ev_found: Bool.False,
			ev_idx: 0,
			ev_warn: t,
			ev_warn_found: Bool.False,
			stale: p,
			stale_found: Bool.False,
			view: 0,
			curve: [],
			curve_prev: [],
			curve_title: p,
			curve_hint: p,
			table_hint: p,
			table_title: p,
			table_head: [],
			kpis: [],
			ev_tile_name: [],
			ev_tile_proj: [],
			proj: [],
			proj_keys: [],
			proj_check: [],
			ev_tile_sub: t,
			zero_note: p,
			ridden_found: Bool.False,
			ridden_note: t,
			curve_empty: p,
			trace: [],
			segs: [],
			trace_dur: 1.0,
			trace_ids: [],
			trace_sel: 0,
			trace_gen: 0,
			trace_refetch: Bool.False,
			trace_loading: Bool.False,
			ghost_loading: Bool.False,
			trace_day: "",
			trace_unit: "W",
			units: Metric,
			trace_splits: [],
			trace_laps: Db.no_laps,
			trace_sets: { rows: [], pasted: Bool.False },
			trace_hr: [],
			layers: Bus.default_layers,
			trace_sport: "",
			ghost: [],
			ghost_dur: 1.0,
			ghost_sel: -1,
			ghost_gen: 0,
			ghost_day: "",
			trace_zoom: 1.0,
			lifts_off: 0,
			last_off: 0,
			week_off: 0.0,
			trace_pan: 0.0,
			trace_cache: [],
			curve_days: 90,
			curve_family: "Ride",
			curve_keys: { power: [], pace: [] },
			est_power: [],
			curve_info: { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.False }, test: { value: 0.0, kind: "none", date: "none" }, thr: 0.0, thr_known: Bool.False, from_test: Bool.False, why: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "" },
			data: [],
			days: [],
			day_notes: [],
			stride_dir: "",
			cwd: "",
			tick: 0,
			last_active: 0,
			view_anim: 0,
			bus_out: Bool.False,
			bus_clock: 0,
			last_focus: { view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "" },
			quitting: Bool.False,
			quit_tick: 0,
			focus_cleared: Bool.False,
			quit_mark_pending: -1,
			status: t,
			has_error: Bool.False,
			booting: Bool.False,
			reloading: Bool.False,
			sync: Idle,
			last_sync: 1_000_000 - 7200,
			now_secs: 1_000_000,
			still: Bool.False,
			focus_err: Clear,
			scale_at: 0,
			logo: NoLogo,
			flame: NoFlame,
			wx_icons: [],
			font: data_font,
			prose: prose_font,
			pages: { data: [], prose: [] },
			hint: p,
			empty: p,
			range: 90,
			mouse_x: -1.0,
			mouse_y: -1.0,
			win: sz,
			ui_percent: DisplayScale.default_percent,
			ui_scale: 1.0,
			detail_day: "",
			detail: [],
			plan: [],
			week_tss: Db.no_week_load,
			plan_week: { done: 0, total: 0 },
			plan_wx: Db.no_forecast,
			bus_note: NoDirective,
			plan_title: p,
			plan_hint: p,
			nav: List.map(Chrome.nav_views, |v| { p, v }),
			heat: [],
			strength: Db.empty_strength_view,
			heat_events: [],
			heat_title: p,
			heat_hint: p,
			zone_weeks: [],
			hr_zones: Unread,
			zone_basis: Db.no_basis,
			career_spines: [],
			career_tests: [],
			career_why: [],
			health: Unasked,
			health_off: { thr: 0, easy: 0 },
			health_due: Bool.False,
			health_gen: 0,
			career_sports: [],
			career_fam_months: [],
			filled: [],
			fam_fit: [],
			spine_idx: 0,
			zones_title: p,
			zones_hint: p,
			ramp_weeks: [],
			ramp_title: p,
			ramp_hint: p,
			week_cursor: "",
			prs: [],
			rec_status: Idle,
			pending_capture: NoCapture,
			rec_path: "",
			last_directive: { id: -1, refused: "", result: "" },
			glow: Unbuilt,
			glow_on: Bool.False,
			map: Db.no_map,
			map_load: Loaded,
			map_gen: 0,
			map_stale: Bool.False,
			map_cam: Map.unpainted,
			map_moved: Bool.False,
			map_drag: Idle,
			map_card: Closed,
			map_rt: NoTarget,
			map_paint: Bool.False,
			map_painted: Map.unpainted,
			map_painted_view: 0,
			map_heat: Unbuilt,
			map_play: { secs: 0.0, paused: Bool.False },
			map_speed: Unbuilt,
			map_marks: Stale,
			map_tiles: [],
			map_source: Unasked,
			map_planned: { cam: Map.unpainted, tick: 0 },
			map_plan_due: Bool.True,
			map_cache_err: "",
			coach_on: beside(sz),
			coach: Idle,
			coach_who: "",
			pane: { ..Pane.closed, open: beside(sz) },
			pane_save: { busy: Bool.False, again: Bool.False, err: "" },
			publish: { busy: Bool.False, err: "", landed: 0, fails: 0, due: 0 },
			typing: Ui.no_typing,
			full: sz,
			shift: 0.0,
			mouse_in: Bool.False,
			cursor: -1,
			pointer_seen: Bool.False,
			cursor_ahead: 0,
		}
	}

	# every fixture's failures under a view's judge, each named by its
	# fixture: empty is a clean gate. roc test reports only that an expect
	# failed, so `dbg` this list inside the expect to read what failed.
	failures : (Ui.Model -> List(Str)), List({ name : Str, model : Ui.Model }) -> List(Str)
	failures = |rule, fixtures| List.join(List.map(fixtures, |f| List.map(rule(f.model), |e| "${f.name}: ${e}")))

	# one scene's failures: two texts that overlap, a text outside its
	# region or holding a character no font atlas carries (Labels.check), a
	# text over a shape it must keep off, and a text whose words break the
	# wording rule
	judge : List(Labels.Owned), List(Labels.Mark) -> List(Str)
	judge = |texts, marks| List.join([Labels.check(texts), Labels.covers(texts, marks), wording(texts)])

	# The wording rule, in two parts. Every load the window shows is the
	# engine's mixed model: TSS for a session scored by power or HR,
	# session-RPE load for a rated lift, and a day's or a week's total blends
	# both, so no window string calls one TSS. And no window string uses an
	# internal term bare (core.Words.bare, the list and matcher the source
	# guard below and the engine's own guard run). A term fails when it
	# stands as whole words in a text, in any case; a word that merely holds
	# its letters passes.
	wording : List(Labels.Owned) -> List(Str)
	wording = |texts|
		List.join(
			List.map(
				texts,
				|t| List.concat(
					if (names_tss(t.key)) ["${t.key} names a load TSS; the window says load"] else [],
					List.map(Words.bare(t.key), |w| "${t.key} uses the internal term ${w}"),
				),
			),
		)

	names_tss : Str -> Bool
	names_tss = |s| Words.names(s, "tss")

	# the placement check and the wording rule, for a scene drawn over no
	# shapes of its own
	# the chrome's text and shapes clear of each other: the view's, and on a
	# stacked title row the strip and the view's chrome together, the view's
	# moved down by the shift into the window's own rows, as they are drawn
	chrome_clean : Ui.Model, Scene.Measure -> Bool
	chrome_clean = |m, face|
		judge(Scene.owned(Chrome.placed(m, face)), Chrome.marks(m)) == []
			and (!(Chrome.stacked(m.win.w)) or judge(title_row(m, face), title_marks(m)) == [])

	# a stacked title row's text as drawn: the strip's words, and the view's
	# chrome text moved down by the shift
	title_row : Ui.Model, Scene.Measure -> List(Labels.Owned)
	title_row = |m, face| {
		down = |r| { ..r, y: r.y + Chrome.stack_shift }
		List.concat(Scene.owned(Chrome.strip_placed(m, face)), List.map(Scene.owned(Chrome.placed(m, face)), |o| { ..o, box: down(o.box), region: down(o.region) }))
	}

	title_marks : Ui.Model -> List(Labels.Mark)
	title_marks = |m| List.concat(Chrome.strip_marks(m), List.map(Chrome.marks(m), |k| { ..k, box: { ..k.box, y: k.box.y + Chrome.stack_shift } }))

	check_words : List(Labels.Owned) -> List(Str)
	check_words = |texts| List.concat(Labels.check(texts), wording(texts))

	# whether placed texts write a line: one of them, or the consecutive
	# lines a narrow window wrapped it into, read back joined by spaces
	writes : List(Labels.Owned), Str -> Bool
	writes = |owned, t| {
		words = List.map(owned, |o| Str.drop_suffix(Str.drop_prefix(o.key, "'"), "'"))
		List.contains(words, t) or Str.contains(Str.join_with(words, " "), t)
	}

	# whether a placed text's key opens with a line: the line itself, or the
	# line a narrow window cut after a word, with three dots
	opens : Str, Str -> Bool
	opens = |key, t| Str.starts_with(key, "'${t}") or (Str.ends_with(key, "...'") and Str.starts_with("'${t}", Str.drop_suffix(key, "...'")))

	# The modules whose literals hold the window's words, as source text:
	# every module of src/viz but this gate, whose literals are fixtures.
	# Db's SQL, the columns its decoders read and the keys its json_
	# readers read are skipped by core.Words.literals itself.
	sources : List({ name : Str, src : Str })
	sources = [
		{ name: "Agent", src: agent_src },
		{ name: "Board", src: board_src },
		{ name: "Career", src: career_src },
		{ name: "Chart", src: chart_src },
		{ name: "Chrome", src: chrome_src },
		{ name: "Curve", src: curve_src },
		{ name: "Days", src: days_src },
		{ name: "Db", src: db_src },
		{ name: "DisplayScale", src: display_scale_src },
		{ name: "Earcut", src: earcut_src },
		{ name: "Geo", src: geo_src },
		{ name: "Glyphs", src: glyphs_src },
		{ name: "Heat", src: heat_src },
		{ name: "Health", src: health_src },
		{ name: "Hud", src: hud_src },
		{ name: "Labels", src: labels_src },
		{ name: "Map", src: map_src },
		{ name: "Marks", src: marks_src },
		{ name: "MapNames", src: map_names_src },
		{ name: "Motion", src: motion_src },
		{ name: "Mvt", src: mvt_src },
		{ name: "Pane", src: pane_src },
		{ name: "Pbf", src: pbf_src },
		{ name: "Plan", src: plan_src },
		{ name: "Platform", src: platform_src },
		{ name: "Ramp", src: ramp_src },
		{ name: "Scene", src: scene_src },
		{ name: "Scroll", src: scroll_src },
		{ name: "Segmented", src: segmented_src },
		{ name: "Digest", src: digest_src },
		{ name: "Shapes", src: shapes_src },
		{ name: "Strength", src: strength_src },
		{ name: "Sync", src: sync_src },
		{ name: "Table", src: table_src },
		{ name: "Term", src: term_src },
		{ name: "TermGrid", src: term_grid_src },
		{ name: "TermKeys", src: term_keys_src },
		{ name: "TermView", src: term_view_src },
		{ name: "Theme", src: theme_src },
		{ name: "Tiles", src: tiles_src },
		{ name: "Trace", src: trace_src },
		{ name: "Ui", src: ui_src },
		{ name: "Weeks", src: weeks_src },
		{ name: "Wrap", src: wrap_src },
		{ name: "Zones", src: zones_src },
		{ name: "main", src: main_src },
	]

	# the modules that draw through Marks: every source above that imports
	# it, Marks itself aside
	marked : List({ name : Str, src : Str })
	marked = List.keep_if(sources, |f| f.name != "Marks" and Str.contains(f.src, "\nimport Marks\n"))

	# a prepared copy the gate stands in for: the string and size it was
	# prepared from, which is all the scene measures
	txt : Str, F32 -> Ui.Txt
	txt = |s, size| { p: Text.Prepared.stub, s, size }

	# ── the form board's fixtures ───────────────────────────────────────────
	# the days up to the as-of day, as many as the window's series reads
	series_days : List(Str)
	series_days = List.join([
		List.map(seq(17), |d| "2026-08-${two(d + 14)}"),
		List.map(seq(30), |d| "2026-09-${two(d)}"),
		List.map(seq(31), |d| "2026-10-${two(d)}"),
		List.map(seq(12), |d| "2026-11-${two(d)}"),
	])

	# Two shapes of series, alternating by athlete. A steady one holds form
	# within a few points of zero, so the zero rule sits at the top of the
	# load rug, and its biggest day is the day before the last, a bar that
	# reaches the rule's right end. A building one walks a weekly rhythm
	# through the fitness and fatigue averages with a harder last week,
	# so fatigue runs well above fitness. `k` scales the load, so each
	# athlete's plot differs.
	board_series : U64 -> List(Db.Point)
	board_series = |k| {
		scale = 0.6 + 0.15 * U64.to_f32(k % 7)
		n = List.len(series_days)
		if k % 2 == 0 {
			lean = [-6.0, -2.0, 3.0, 8.0, 4.0, -1.0, -4.0]
			week = [0.0, 55.0, 80.0, 40.0, 90.0, 0.0, 120.0]
			List.map_with_index(
				series_days,
				|_d, i| {
					ctl = (50.0 + U64.to_f32(i % 10) * 0.4) * scale
					d = (List.get(lean, i % 7)) ?? 0.0
					{ ctl, atl: ctl + d, tsb: 0.0 - d, tss: if (i + 2 == n) 150.0 * scale else ((List.get(week, i % 7)) ?? 0.0) * scale }
				},
			)
		} else {
			week = [0.0, 60.0, 85.0, 45.0, 95.0, 0.0, 150.0]
			walk = List.fold(
				List.map_with_index(series_days, |_d, i| i),
				{ ctl: 40.0, atl: 40.0, out: [] },
				|acc, i| {
					t = ((List.get(week, i % 7)) ?? 0.0) * scale * (if (i + 7 >= n) 1.6 else 1.0)
					ctl = acc.ctl + (t - acc.ctl) / 42.0
					atl = acc.atl + (t - acc.atl) / 7.0
					{ ctl, atl, out: List.append(acc.out, { ctl, atl, tsb: acc.ctl - acc.atl, tss: t }) }
				},
			)
			walk.out
		}
	}

	# the projection a board continues into, walked by the engine's step
	# from the series' last point over a weekly pattern holding every load
	# source - a target, a day of recent training, an estimate, a day
	# nothing could estimate, a rest session and a heavy day - so the dashed
	# lines rise and fall, the hollow bars run to the rug's top, and the key
	# names all five sources at its longest. The short walk is a week, the
	# plan ending on its last day, under every range's cap. The long walk
	# is 120 days, on to an event past the plan, whose last session is its
	# eighteenth day: past the 30d and 60d caps, short of the 90d one.
	proj_days : List(Str)
	proj_days = List.map(seq(7), |d| "2026-11-${two(d + 12)}")

	long_proj_days : List(Str)
	long_proj_days = List.join([
		List.map(seq(18), |d| "2026-11-${two(d + 12)}"),
		List.map(seq(31), |d| "2026-12-${two(d)}"),
		List.map(seq(31), |d| "2027-01-${two(d)}"),
		List.map(seq(28), |d| "2027-02-${two(d)}"),
		List.map(seq(12), |d| "2027-03-${two(d)}"),
	])

	# the long walk's plan ends on its eighteenth day
	long_plan_end : Str
	long_plan_end = "2026-11-30"

	# the day the long projection's event falls on: inside the walk, past
	# the plan's last session
	long_event_at : U64
	long_event_at = 100

	# the forecast checks the boards carry: one measured over every week,
	# one with too little history to check
	board_check : Db.ProjCheck
	board_check = Check({ known: Bool.True, weeks: 8, through: "2026-11-08", days_out: Load.check_line_days, mae: 2.14, unchanged: 2.08 })

	short_check : Db.ProjCheck
	short_check = Check({ known: Bool.False, weeks: 8, through: "", days_out: Load.check_line_days, mae: 0.0, unchanged: 0.0 })

	board_proj : U64, List(Db.Point), List(Str) -> List(Db.ProjDay)
	board_proj = |k, data, days| {
		scale = 0.6 + 0.15 * U64.to_f32(k % 7)
		plan = [70.0, 55.0, 40.0, 95.0, 0.0, 0.0, 210.0]
		day_sources = ["target", "habit", "estimate", "target", "none", "rest", "target"]
		last = (List.last(data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }
		walk = List.fold(
			List.map_with_index(days, |d, i| { d, i }),
			{ ctl: last.ctl, atl: last.atl, out: [] },
			|acc, e| {
				t = ((List.get(plan, e.i % 7)) ?? 0.0) * scale
				s = Load.step({ ctl_prev: F32.to_f64(acc.ctl), atl_prev: F32.to_f64(acc.atl), tss: F32.to_f64(t) })
				ctl = F64.to_f32_wrap(s.ctl)
				atl = F64.to_f32_wrap(s.atl)
				{ ctl, atl, out: List.append(acc.out, { day: e.d, ctl, atl, tsb: ctl - atl, tss: t, known: e.i % 7 != 4, source: (List.get(day_sources, e.i % 7)) ?? "target" }) }
			},
		)
		walk.out
	}

	# One board per athlete, range and event state. `ev` picks the event
	# tile's story: 0 an event inside the long walk but past the plan's last
	# session, which no range draws, whose date the tile reads; 1 an event
	# today marked on the plot, a recent ridden event, an event record the
	# database could not read and no plan ahead; 2 an event on the short
	# plan's last day, marked there. The board holds the walk through the
	# plan's last session, as the window does (Board.plan_span).
	# The event name is fitted in `face`, as the window fits it in the face
	# it draws with. Each measured day carries the athlete's session note,
	# so a day card opened on it is as tall as its note makes it.
	board_model : Ui.Model, Athlete, U64, U64, U64 -> Ui.Model
	board_model = |base, a, k, range, ev| board_model_in(prose_font, base, a, k, range, ev)

	board_model_in : Text.Font, Ui.Model, Athlete, U64, U64, U64 -> Ui.Model
	board_model_in = |face, base, a, k, range, ev| {
		data = board_series(k)
		walk = if (ev == 1) [] else if (ev == 0) board_proj(k, data, long_proj_days) else board_proj(k, data, proj_days)
		plan_end = if (ev == 0) long_plan_end else if (ev == 2) "2026-11-19" else ""
		proj = Board.plan_span(walk, plan_end)
		event = "${(List.first(athlete_heads(a))) ?? "Ride"} championship, the long course with every hill"
		name = Board.ev_name(face, event)
		p = Text.Prepared.stub
		projection = { ok: Bool.True, ctl: 54.2, tsb: -9.8, considered: 20, projected: 14, days: proj, check: NoCheck }
		long_day = (List.get(long_proj_days, long_event_at - 1)) ?? ""
		to_event = { ok: Bool.True, ctl: 61.4, tsb: 3.6, considered: 60, projected: 40, days: List.take_first(walk, long_event_at), check: NoCheck }
		{
			..base,
			view: 0,
			range,
			data,
			days: series_days,
			day_notes: day_notes_of(a),
			kpis: List.map([0.U8, 1, 2], |sel| { v: p, cap: p, sel }),
			ev_tile_name: List.map(name.lines, |l| txt(l, name.size)),
			ev_tile_sub: txt(if (ev == 0) "in 100d, ${long_day}" else if (ev == 2) "in 7d, 2026-11-19" else "today, 2026-11-12", 11.0),
			ev_tile_proj: if (ev == 0) List.map(Board.tile_lines(long_day, "2027-03-12", projection, to_event), |l| txt(l, 10.0)) else if (ev == 2) List.map(Board.tile_lines("2026-11-19", "2026-11-19", projection, projection), |l| txt(l, 10.0)) else [],
			proj,
			proj_keys: List.map([30.U64, 60, 90], |r| { r, t: txt(Board.key_text(plan_end, Board.drawn(proj, r)), 11.0) }),
			proj_check: if (ev == 1) [] else List.map(Board.check_key_text(if (ev == 0) board_check else short_check), |l| txt(l, 11.0)),
			ridden_found: ev == 1,
			ridden_note: txt(Board.ev_line(face, event, " done, 3d ago", 10.0), 10.0),
			ev_label: txt(event, 13.0),
			ev_found: Bool.True,
			ev_idx: if (ev == 2) List.len(series_days) + List.len(proj) - 1 else if (ev == 0) List.len(series_days) + long_event_at - 1 else List.len(series_days) - 1,
			ev_warn: txt(Db.event_unreadable_text, 13.0),
			ev_warn_found: ev == 1,
			stale_found: Bool.True,
			fam_fit: fam_fit_of(a),
		}
	}

	board_models : List({ name : Str, model : Ui.Model })
	board_models = board_models_in(prose_font)

	# every board fixture, its event names fitted in `face`
	board_models_in : Text.Font -> List({ name : Str, model : Ui.Model })
	board_models_in = |face| {
		per_athlete = List.join(
			List.map_with_index(
				athletes,
				|a, k| List.join(
					List.map(
						sizes,
						|sz| {
							base = athlete_model(a, sz)
							List.concat(
								List.join(List.map([30.U64, 60, 90], |r| List.map([0.U64, 1, 2], |ev| { name: "${a.name} form ${U64.to_str(r)}d event=${U64.to_str(ev)} at ${size_name(sz)}", model: board_model_in(face, base, a, k, r, ev) }))),
								List.map([30.U64, 90], |r| { name: "${a.name} form ${U64.to_str(r)}d event=2 with filled sessions at ${size_name(sz)}", model: { ..board_model_in(face, base, a, k, r, 2), filled: filled_of(a) } }),
							)
						},
					),
				),
			),
		)
		# the three boards with no plot: an error loading the series, an
		# empty database, and a series one day long
		bare = List.join(
			List.map(
				sizes,
				|sz| {
					base = empty_model(sz)
					[
						{ name: "form with a load error at ${size_name(sz)}", model: { ..base, view: 0, has_error: Bool.True, status: txt(Db.load_error_text, 16.0) } },
						{ name: "form with no data at ${size_name(sz)}", model: { ..base, view: 0 } },
						{ name: "form with one day at ${size_name(sz)}", model: { ..base, view: 0, data: [{ ctl: 1.0, atl: 7.0, tsb: -6.0, tss: 50.0 }], days: ["2026-11-26"] } },
					]
				},
			),
		)
		List.concat(per_athlete, bare)
	}

	# the day card the cursor opens over every day a plotted board with a
	# key draws: each measured day counted back from the latest, and each
	# projected day counted on past it. Its lines clear one another and stay
	# inside the card, and the card stays inside the plot and clear of the
	# key along the plot's top and of the forecast check's line under it. A
	# measured day's header is the day and its note is on the card; a
	# projected day's header says projected and no line says what was done.
	card_failures : List({ name : Str, model : Ui.Model }), Scene.Measure -> List(Str)
	card_failures = |boards, face_measure|
		List.join(
			List.map(
				List.keep_if(boards, |f| Board.plotted(f.model) and !(List.is_empty(f.model.proj_keys))),
				|f| {
					g = Board.geom(f.model)
					plot = Board.plot_box(g)
					key_heads = List.concat(List.keep_oks(f.model.proj_keys, |k| if (k.r == f.model.range) Ok(k.t.s) else Err(Other)), List.map(f.model.proj_check, |t| t.s))
					key = List.keep_if(Board.owned(f.model, face_measure), |o| List.any(key_heads, |h| opens(o.key, h)))
					cursors = List.concat(
						List.map_with_index(List.repeat({}, g.meas), |_u, b| { back: U64.to_i64_wrap(b), ahead: 0, at: "day -${U64.to_str(b)}" }),
						List.map_with_index(List.repeat({}, List.len(Board.shown_proj(f.model))), |_u, k| { back: 0, ahead: k + 1, at: "day +${U64.to_str(k + 1)}" }),
					)
					if List.is_empty(key) {
						["${f.name}: the board placed no projection key"]
					} else {
						List.join(
							List.map(
								cursors,
								|c| {
									mk = { ..f.model, cursor: c.back, cursor_ahead: c.ahead }
									at = "${f.name} ${c.at}"
									match Board.hovered(mk, g) {
										Err(_) => ["${at}: no day under the cursor"]
										Ok(i) => {
											hp = (List.get(g.data, i)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }
											day = (List.get(g.days, i)) ?? ""
											card = Board.tip_card(mk, g, i, hp, face_measure)
											owned = Scene.owned(Labels.place(card.lines, { boxes: [], segs: [] }))
											texts = List.map(owned, |o| o.key)
											b = card.box
											inside = b.x >= plot.x and b.y >= plot.y and b.x + b.w <= plot.x + plot.w and b.y + b.h <= plot.y + plot.h
											note = Db.note_for(mk.day_notes, day)
											says =
												if c.ahead > 0 {
													List.join([
														if (List.contains(texts, "'${day} projected'")) [] else ["the card does not say projected"],
														if (List.any(texts, |t| t == "'rest day'" or t == "'${note}'")) ["the card says what was done on a day still to come"] else [],
													])
												} else {
													List.join([
														if (List.contains(texts, "'${day}'")) [] else ["the card does not name its day"],
														if (List.any(texts, |t| t != "''" and Str.starts_with("'${note}'", Str.drop_suffix(t, "'")))) [] else ["the card does not carry the day's note"],
													])
												}
											List.map(
												List.join([
													Labels.check(owned),
													if (inside) [] else ["the card leaves the plot"],
													if (List.any(key, |o| Labels.intersects(o.box, b))) ["the card covers the key or the forecast check"] else [],
													says,
												]),
												|e| "${at}: ${e}",
											)
										}
									}
								},
							),
						)
					}
				},
			),
		)

	# ── the session trace's fixtures ────────────────────────────────────────
	# the channel a session plots: power on a ride, pace where a pace unit
	# fits the family, heart rate otherwise
	chan_of : Str -> Str
	chan_of = |sport| {
		fam = Sports.canonical(sport)
		if (Sports.class(fam) == Endurance and !(List.contains(Sports.pace_target_families, fam))) Db.watts_chan else if (List.contains(Sports.pace_target_families, fam)) Db.pace_chan else Db.hr_chan
	}

	# a rise and fall over 100 samples, 0 at either end and 1 at the middle
	tri : U64 -> F32
	tri = |i| {
		t = U64.to_f32(i % 100) / 50.0
		if (t <= 1.0) t else 2.0 - t
	}

	# a session's samples in its channel's own unit: watts, metres per
	# second at the family's plausible pace, or heart rate
	samples_of : Str -> List(F32)
	samples_of = |sport| {
		chan = chan_of(sport)
		at = |i|
			if chan == Db.watts_chan {
				150.0 + 120.0 * tri(i)
			} else if chan == Db.pace_chan {
				base_of("pace:${Sports.canonical(sport)}") / 1000.0 * (0.85 + 0.3 * tri(i))
			} else {
				100.0 + 60.0 * tri(i)
			}
		List.map_with_index(List.repeat({}, 800), |_u, i| at(i))
	}

	# splits at the session's split length, more than the panel holds
	splits_of : [Metric, Imperial], Str -> List(Series.Split)
	splits_of = |units, sport| {
		len = Db.split_len_for(units, sport)
		speed = F32.to_f64(base_of("pace:${Sports.canonical(sport)}")) / 1000.0
		List.map(seq(20), |n| { n, distance_m: len, elapsed_s: F64.round_to_i64_try(len / speed) ?? 0 + n % 3, elev_gain_m: 0.0, elev_known: Bool.False, avg_hr: 0.0, hr_known: Bool.False })
	}

	# a pool swim's laps in a 25-yard pool, more than the panel holds: 100s
	# on 15 s rests
	pool_laps : Db.LapPanel
	pool_laps = {
		pool: "25 yd",
		rests: "laps",
		laps: List.map(seq(20), |n| { start_s: (n - 1) // 2 * 103 + (if (n % 2 == 0) 88 else 0), elapsed_s: if (n % 2 == 1) 88 else 15, distance_m: if (n % 2 == 1) 91.44 else 0.0, start_index: n, end_index: n + 1 }),
	}

	# stored sets, more than the panel holds, with the long exercise names a
	# pasted log carries and a hold among them
	set_rows : List(Db.SetRow)
	set_rows =
		List.map(
			seq(20),
			|n| {
				names = ["Wide Grip Chest Press", "Dumbbell Pass Through to Push Up", "Tall Kneeling Dumbbell Overhead Press", "Reverse Grip Tricep Kickback", "Plank"]
				name = (List.get(names, I64.to_u64_wrap(n % 5))) ?? "Curl"
				# the plank held per side and the pass through done per side, each
				# stored with both sides counted
				side = name == "Dumbbell Pass Through to Push Up"
				if (name == "Plank") { exercise: name, sets: 6, reps: 0, kg: 0.0, hold_s: 60, per_side: Bool.True } else { exercise: name, sets: 3, reps: (if (side) 2 else 1) * (8 + n % 9), kg: 11.3398 + I64.to_f64(n % 4) * 2.268, hold_s: 0, per_side: side }
			},
		)

	# the athlete's picker: one session per sport, the newest first
	picker_of : Athlete -> List({ id : I64, day : Str, name : Str, sport : Str, chan : Str })
	picker_of = |a| List.map_with_index(a.sports, |s, i| { id: 500 + U64.to_i64_wrap(i), day: "2026-11-${two(12 - U64.to_i64_wrap(i))}", name: "Evening ${s.sport} session on the lakefront", sport: s.sport, chan: chan_of(s.sport) })

	# One trace per athlete, session and camera. `moved` 0 is the session at
	# home with every sport offered and the default layers; 1 zooms and pans
	# it, filters the picker to its sport, lays the athlete's next session
	# over it as a ghost and turns heart rate on beside power or pace, so
	# the toggles, the key and the heart-rate axis share the rows above and
	# beside the plot with everything else.
	trace_model : Ui.Model, Athlete, U64, U64 -> Ui.Model
	trace_model = |base, a, sel, moved| {
		ids = picker_of(a)
		entry = (List.get(ids, sel)) ?? { id: 0, day: "", name: "", sport: "Ride", chan: Db.watts_chan }
		ghost = (List.get(ids, (sel + 1) % List.len(ids))) ?? entry
		unit = Db.trace_unit(entry.chan, a.units, entry.sport)
		{
			..base,
			view: 2,
			trace_ids: ids,
			trace_sel: sel,
			trace_day: entry.day,
			trace: samples_of(entry.sport),
			trace_hr: if (entry.chan == Db.hr_chan) [] else List.map_with_index(List.repeat({}, 800), |_u, i| 110.0 + 50.0 * tri(i)),
			layers: if (moved == 1) { blocks: Bool.True, hr: Bool.True } else Bus.default_layers,
			trace_dur: 3600.0,
			trace_unit: unit,
			segs: if (entry.chan == Db.hr_chan) [] else [{ kind: "work", start_s: 600, dur_s: 480 }, { kind: "recovery", start_s: 1080, dur_s: 240 }, { kind: "work", start_s: 1320, dur_s: 480 }, { kind: "work", start_s: 2040, dur_s: 480 }],
			trace_splits: if (entry.chan == Db.pace_chan) splits_of(a.units, entry.sport) else [],
			trace_laps: if (entry.chan == Db.pace_chan and Sports.canonical(entry.sport) == "Swim") (if (a.name == "swimmer") pool_laps else { ..Db.no_laps, rests: "stream" }) else Db.no_laps,
			trace_sets: { rows: if (Trace.strength_session(entry.sport)) set_rows else [], pasted: Bool.False },
			trace_sport: if (moved == 1) entry.sport else "",
			trace_zoom: if (moved == 1) 2.5 else 1.0,
			trace_pan: if (moved == 1) 0.2 else 0.0,
			ghost: if (moved == 1 and ghost.chan == entry.chan) List.map(samples_of(ghost.sport), |v| v * 0.9) else [],
			ghost_dur: 3000.0,
			ghost_day: if (moved == 1 and ghost.chan == entry.chan) ghost.day else "",
		}
	}

	trace_models : List({ name : Str, model : Ui.Model })
	trace_models = {
		sessions = List.join(
			List.map(
				athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = athlete_model(a, sz)
							List.join(List.map_with_index(a.sports, |s, sel| List.map([0.U64, 1], |moved| { name: "${a.name} trace ${s.sport} ${if (moved == 1) "zoomed with a ghost" else "at home"} at ${size_name(sz)}", model: trace_model(base, a, sel, moved) })))
						},
					),
				),
			),
		)
		# the blank plots: a fetch in flight, a stream with nothing to plot,
		# and an athlete with no session at all
		blank = List.join(
			List.map(
				sizes,
				|sz| {
					a = (List.first(athletes)) ?? { name: "", units: Metric, sports: [] }
					m = trace_model(athlete_model(a, sz), a, 0, 0)
					[
						{ name: "trace loading at ${size_name(sz)}", model: { ..m, trace: [], trace_loading: Bool.True } },
						{ name: "trace with no samples at ${size_name(sz)}", model: { ..m, trace: [] } },
						{ name: "trace with no sessions at ${size_name(sz)}", model: { ..m, trace: [], trace_ids: [] } },
					]
				},
			),
		)
		# every session of the athlete with every sport, each named longer
		# than the panel is wide, laid over another so named: the heading,
		# the name, the picker line and the comparison share the rows above
		# the plot
		long = List.join(
			List.map(
				sizes,
				|sz| {
					a = (List.last(athletes)) ?? { name: "", units: Metric, sports: [] }
					List.map_with_index(
						a.sports,
						|s, sel| {
							m = trace_model(athlete_model(a, sz), a, sel, 1)
							{ name: "trace ${s.sport} with long session names at ${size_name(sz)}", model: { ..m, trace_ids: List.map(m.trace_ids, |e| { ..e, name: long_session_name }) } }
						},
					)
				},
			),
		)
		List.join([sessions, blank, long])
	}

	long_session_name : Str
	long_session_name = "120 min Two for One Power Zone Endurance with Christian and Matt on the Lakefront, then the Long Way Home Along the River Path Past the Harbour and Back Up the Hill to the Car Park"

	# ── the day tab's fixtures ──────────────────────────────────────────────
	# the athlete's sport for a session slot, cycling through its families
	sport_at : Athlete, U64 -> Str
	sport_at = |a, i| {
		hs = athlete_heads(a)
		(List.get(hs, i % U64.max(1, List.len(hs)))) ?? "Ride"
	}

	# a session's target in its own signal and the result `complete` stored
	# for it: watts on a power family, a pace in the family's unit, an RPE on
	# strength work
	with_target : Db.PlanRow, [Metric, Imperial], Str -> Db.PlanRow
	with_target = |p, units, sport| {
		fam = Sports.canonical(sport)
		label = (Curve.pace_unit_for(units, fam)).label
		if List.contains(Sports.pace_target_families, fam) {
			{ ..p, tgt_lit: "5x4:00@4:10${label}", tgt_res: "whole session at 4:14${label}" }
		} else if Sports.class(fam) == Endurance {
			{ ..p, tgt_reps: 2, tgt_dur_s: 900, tgt_watts: 225.0, det_reps: 2, det_dur_s: 905, det_watts: 228.0 }
		} else {
			{ ..p, tgt_lit: "1x45:00@RPE6", tgt_res: "rated 7.0" }
		}
	}

	long_detail : Str
	long_detail = "Warm up 15 min easy, then 3 x 12 min at threshold with 4 min easy between, keeping the effort steady and the cadence high; cool down 10 min, and if the legs are heavy from the weekend cut the third rep and finish with 20 min easy instead"

	long_rationale : Str
	long_rationale = "Fatigue is high after the weekend block, so the threshold work stays short and the long day moves to Saturday, two easy days after it"

	# A planned week from Monday 11-09 to the Wednesday after the as-of
	# Thursday: past sessions done, skipped with and without a substitute
	# and several a day, more of them than the widest window's ladder holds,
	# a rest day rested, today's session open with a long prescription
	# beside one already done, and the days ahead open with prescriptions
	# long enough to wrap.
	plan_rows : Athlete -> List(Db.PlanRow)
	plan_rows = |a| {
		at = |day, wi, typ, i| { ..Plan.blank_row, day, wi, typ, detail: "${sport_at(a, i)}: ${typ} as written, 60 min", today: Bool.False, past: wi < 3, day_load_known: Bool.True, day_load: 60.0 }
		done = |p, i| with_target({ ..p, status: "done", act_name: "Morning ${sport_at(a, i)} on the river loop", act_secs: 3720, act_load: 64 }, a.units, sport_at(a, i))
		ahead = |p| { ..p, detail: long_detail, rationale: long_rationale }
		# a past day's extra sessions, each done
		more = |day, wi| List.map(seq(5), |n| done(at(day, wi, if (n % 2 == 0) "endurance" else "strength", I64.to_u64_wrap(n)), I64.to_u64_wrap(n)))
		List.join([
			[
				done(at("2026-11-09", 0, "endurance", 0), 0),
				done(at("2026-11-09", 0, "strength", 1), 1),
				{ ..at("2026-11-09", 0, "vo2", 2), status: "skipped", reason: "the pool was closed for a meet" },
			],
			more("2026-11-09", 0),
			[
				done(at("2026-11-10", 1, "threshold", 3), 3),
				{ ..at("2026-11-10", 1, "threshold", 4), status: "skipped", reason: "sick", sub_id: 7, sub_name: "Easy ${sport_at(a, 4)} with the club" },
			],
			more("2026-11-10", 1),
			[
				{ ..at("2026-11-11", 2, "rest", 0), day_load: 0.0 },
				{ ..done(at("2026-11-11", 2, "endurance", 5), 5), done_day: "2026-11-12" },
				{ ..at("2026-11-11", 2, "strength", 2), status: "skipped", reason: "travel day, the hotel gym was closed" },
			],
			more("2026-11-11", 2),
			[
				done(at("2026-11-12", 3, "strength", 6), 6),
				{ ..ahead(at("2026-11-12", 3, "threshold", 0)), today: Bool.True, past: Bool.False },
				ahead(at("2026-11-13", 4, "vo2", 1)),
				ahead(at("2026-11-14", 5, "endurance", 2)),
				{ ..at("2026-11-15", 6, "rest", 0), past: Bool.False, day_load_known: Bool.False },
				ahead(at("2026-11-16", 7, "strength", 3)),
				ahead(at("2026-11-17", 8, "threshold", 4)),
				ahead(at("2026-11-18", 9, "endurance", 5)),
			],
		])
	}

	plan_models : List({ name : Str, model : Ui.Model })
	plan_models =
		List.join(
			List.map(
				athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view: 4, plan: plan_rows(a), plan_wx: plan_forecast, week_tss: { ..Db.no_week_load, this: 412, last: 1385, sessions: 6 }, bus_note: Note("11-12 08:14 plan / 30d"), plan_week: { done: 4, total: 6 } }
							[
								{ name: "${a.name} week at ${size_name(sz)}", model: base },
								{ name: "${a.name} week scrolled with the quest complete at ${size_name(sz)}", model: { ..Plan.at_row(base, 4), plan_week: { done: 6, total: 6 } } },
								{ name: "${a.name} week no coach has steered at ${size_name(sz)}", model: { ..base, bus_note: NoDirective } },
								{ name: "${a.name} week with a session unscored at ${size_name(sz)}", model: { ..base, week_tss: { ..base.week_tss, unscored: 1 } } },
								{ name: "${a.name} week with no session scored at ${size_name(sz)}", model: { ..base, week_tss: { ..base.week_tss, this: 0, unscored: 6 } } },
								{ name: "${a.name} week with the bus unreadable at ${size_name(sz)}", model: { ..base, bus_note: Unreadable } },
								{ name: "${a.name} week scrolled to today at ${size_name(sz)}", model: Plan.at_row(base, List.count_if(base.plan, |p| p.past)) },
								{ name: "${a.name} week with no weather place set at ${size_name(sz)}", model: { ..base, plan_wx: { ..Db.no_forecast, today: "2026-11-12" } } },
								{ name: "${a.name} week whose forecast could not be fetched at ${size_name(sz)}", model: { ..base, plan_wx: { ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True, last_error: "HTTP 400: the place is outside every model" } } },
								{ name: "${a.name} week whose forecast is for another place at ${size_name(sz)}", model: { ..base, plan_wx: { ..plan_forecast, matches_config: Bool.False } } },
								{ name: "${a.name} week whose forecast could not be read at ${size_name(sz)}", model: Plan.at_row({ ..base, plan_wx: { ..plan_forecast, readable: Bool.False } }, List.count_if(base.plan, |p| p.past)) },
							]
						},
					),
				),
			),
		)

	# A stored forecast over the plan's week, fetched two days before the
	# as-of Thursday, so its credit carries the fetch time: today rain, then
	# a storm at the widest values each part takes (a high and a low below
	# zero, a certain rain, a gale), a partly cloudy day, a code no icon
	# draws, and snow with no wind; the days after it lie beyond the forecast.
	plan_forecast_day : Weather.Day
	plan_forecast_day = {
		temp_known: Bool.True,
		temp_max_c: 12.0,
		temp_min_c: 4.0,
		feels_known: Bool.True,
		feels_max_c: 9.0,
		feels_min_c: 1.0,
		precip_known: Bool.True,
		precip_mm: 6.0,
		rain_chance_known: Bool.True,
		rain_chance_pct: 60.0,
		wind_known: Bool.True,
		wind_max_ms: 7.0,
		gust_max_ms: 14.0,
		code_known: Bool.True,
		weather_code: 61,
	}

	plan_forecast : Db.Forecast
	plan_forecast = {
		known = plan_forecast_day
		{
			today: "2026-11-12",
			readable: Bool.True,
			place_known: Bool.True,
			fetched_known: Bool.True,
			matches_config: Bool.True,
			stale: Bool.True,
			fetched_local: "11-10 09:14",
			last_error: "",
			days_stored: 5,
			first: "2026-11-12",
			last: "2026-11-16",
			days: [
				{ date: "2026-11-12", day: known },
				{ date: "2026-11-13", day: { ..known, temp_max_c: -12.4, temp_min_c: -20.4, rain_chance_pct: 100.0, wind_max_ms: 33.4, weather_code: 95 } },
				{ date: "2026-11-14", day: { ..known, rain_chance_pct: 0.0, weather_code: 2 } },
				{ date: "2026-11-15", day: { ..known, rain_chance_known: Bool.False, weather_code: 42 } },
				{ date: "2026-11-16", day: { ..known, wind_known: Bool.False, weather_code: 73 } },
			],
		}
	}

	# a day's sessions, named as the activity list names them, two on some
	# days and long enough to wrap the session column
	day_notes_of : Athlete -> List({ day : Str, note : Str })
	day_notes_of = |a| List.map_with_index(series_days, |day, i| { day, note: if (i % 3 == 0) "45 min ${sport_at(a, i)} with the Saturday group + Evening ${sport_at(a, i + 1)} around the lake" else "Morning ${sport_at(a, i)}" })

	# the open day's activities: three blocks with long titles and their
	# load, physiology and zone lines
	detail_lines : Athlete -> List(Db.DayLine)
	detail_lines = |a| {
		du = Str.drop_prefix((Curve.pace_unit_for(a.units, "Run")).label, "/")
		List.map([0, 1, 2], |i| { title: "Evening ${sport_at(a, i)} along the lakefront path and back through the park [${sport_at(a, i)}]", stats: Db.stats_line({ secs: 3720, dist: "42.1 ${du}", load: 85, np: 230 }), extra: "IF 0.84   142 bpm avg   rpe 6.0", zones: [600, 1500, 900, 420, 60] })
	}

	table_models : List({ name : Str, model : Ui.Model })
	table_models =
		List.join(
			List.map_with_index(
				athletes,
				|a, k| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view: 3, data: board_series(k), days: series_days, day_notes: day_notes_of(a), table_head: List.map(Table.head_texts, |_t| Text.Prepared.stub) }
							[
								{ name: "${a.name} log at ${size_name(sz)}", model: base },
								{ name: "${a.name} log scrolled with a day open at ${size_name(sz)}", model: { ..base, cursor: 30, detail_day: "2026-10-13", detail: detail_lines(a) } },
								{ name: "${a.name} log with a day loading at ${size_name(sz)}", model: { ..base, detail_day: "2026-11-12", detail: [] } },
							]
						},
					),
				),
			),
		)

	# 2025-10-01, a Wednesday, through the as-of day: more weeks than the
	# widest window holds
	year_days : List(Db.HeatDay)
	year_days = {
		spans = [{ y: 2025, m: 10, n: 31 }, { y: 2025, m: 11, n: 30 }, { y: 2025, m: 12, n: 31 }, { y: 2026, m: 1, n: 31 }, { y: 2026, m: 2, n: 28 }, { y: 2026, m: 3, n: 31 }, { y: 2026, m: 4, n: 30 }, { y: 2026, m: 5, n: 31 }, { y: 2026, m: 6, n: 30 }, { y: 2026, m: 7, n: 31 }, { y: 2026, m: 8, n: 31 }, { y: 2026, m: 9, n: 30 }, { y: 2026, m: 10, n: 31 }, { y: 2026, m: 11, n: 12 }]
		days = List.join(List.map(spans, |mo| List.map(seq(mo.n), |d| "${I64.to_str(mo.y)}-${two(mo.m)}-${two(d)}")))
		List.map_with_index(days, |day, i| { day, tss: if (i % 7 == 4) 0 else 30 + U64.to_i64_wrap(i % 9) * 15, dow: U64.to_i64_wrap((i + 3) % 7) })
	}

	# a history that begins on a Thursday, its first session that day and
	# none after it, two weeks before the as-of day
	fresh_days : List(Db.HeatDay)
	fresh_days = {
		days = List.concat(List.map([26, 27, 28, 29, 30], |d| "2026-11-${two(d)}"), List.map(seq(9), |d| "2026-12-${two(d)}"))
		List.map_with_index(days, |day, i| { day, tss: if (i == 0) 55 else 0, dow: U64.to_i64_wrap((i + 4) % 7) })
	}

	# a year of Monday weeks from 2025-12-01, whose lower band opens on the
	# second Monday of June, June's first Monday closing the upper band
	split_june_days : List(Db.HeatDay)
	split_june_days = {
		spans = [{ y: 2025, m: 12, n: 31 }, { y: 2026, m: 1, n: 31 }, { y: 2026, m: 2, n: 28 }, { y: 2026, m: 3, n: 31 }, { y: 2026, m: 4, n: 30 }, { y: 2026, m: 5, n: 31 }, { y: 2026, m: 6, n: 30 }, { y: 2026, m: 7, n: 31 }, { y: 2026, m: 8, n: 31 }, { y: 2026, m: 9, n: 30 }, { y: 2026, m: 10, n: 31 }, { y: 2026, m: 11, n: 30 }, { y: 2026, m: 12, n: 6 }]
		days = List.join(List.map(spans, |mo| List.map(seq(mo.n), |d| "${I64.to_str(mo.y)}-${two(mo.m)}-${two(d)}")))
		List.map_with_index(days, |day, i| { day, tss: if (i % 3 == 0) 40 + U64.to_i64_wrap(i % 5) * 10 else 0, dow: U64.to_i64_wrap((i + 1) % 7) })
	}

	# ── the map view's fixtures ────────────────────────────────────────────
	# the session the fixture routes belong to: a ride its meter measured,
	# named as long as the trace picker's cap lets a name be
	route_session : Db.RouteSession
	route_session = { id: 1, start: 1794738080, name: Db.cap_name(Str.repeat("W", 60)), day: "2026-11-15", sport: "Ride", dist_m: 160934.4, moving_s: 35940, watts: 1234 }

	# a route, in metres from the origin
	map_fixture : Db.MapData
	map_fixture = {
		route = [{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }]
		{
			routes: [{ kind: Db.route_kind, pts: route, ts: [0.0, 300.0, 600.0], far: route, fts: [0.0, 300.0, 600.0], bands: [2, 3], fbands: [], box: Geo.box_of(route), session: route_session }],
			origin: Geo.merc(41.88, -87.63),
			fit: Geo.box_of(route),
			focus: Geo.focus([{ start: { x: 0.0, y: 0.0 }, box: Geo.box_of(route) }]),
			err: "",
			gap: Owed,
		}
	}

	# the same home route with one more standing in for Madrid, 9,389 km east
	# and 250 km south of a home near Chicago in projected metres
	madrid_fixture : Db.MapData
	madrid_fixture = {
		home = [{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }]
		away = [{ x: 9389000.0, y: -250000.0 }, { x: 9390000.0, y: -249500.0 }]
		lines = [{ kind: Db.route_kind, pts: home, ts: [0.0, 300.0, 600.0], far: home, fts: [0.0, 300.0, 600.0], bands: [2, 2], fbands: [2, 2], box: Geo.box_of(home), session: route_session }, { kind: Db.route_kind, pts: away, ts: [0.0, 400.0], far: away, fts: [0.0, 400.0], bands: [2], fbands: [2], box: Geo.box_of(away), session: { ..route_session, id: 2, start: route_session.start - 86400 } }]
		{
			routes: lines,
			origin: Geo.merc(41.88, -87.63),
			fit: List.fold(lines, Geo.no_box, |b, l| Geo.union(b, l.box)),
			focus: Geo.focus(List.keep_oks(lines, |l| (List.first(l.pts)).map_ok(|p| { start: p, box: l.box }))),
			err: "",
			gap: Owed,
		}
	}

	# A tile of names, in tile units: a place of every kind, among them a
	# long name, and a street of every kind, level, upright, slanting, and
	# one bent too often to name. Drawn on every cell of a view, each name
	# repeats a tile apart, so the placer meets crowds of every kind.
	names_tile : Mvt.Tile
	names_tile = {
		place = |kind, rank, text, x, y| { kind, rank, text, pts: [{ x, y }] }
		street = |kind, text, pts| { kind, rank: 0, text, pts }
		zig = List.map_with_index(List.repeat({}, 41), |_, i| { x: U64.to_f32(i) * 100.0, y: if (i % 2 == 0) 3800.0 else 3900.0 })
		{
			fills: [],
			lines: [],
			names: [
				place(0, 1, "Chicago", 2048.0, 2048.0),
				place(1, 3, "Oak Park", 1000.0, 1200.0),
				place(2, 0, "Riverside", 3000.0, 800.0),
				place(3, 0, "Pilsen", 800.0, 3000.0),
				place(4, 0, "Ukrainian Village", 3100.0, 3200.0),
				place(4, 0, "Village of Fox River Grove Heights", 2600.0, 2500.0),
				street(5, "Dan Ryan Expressway", [{ x: 3500.0, y: 0.0 }, { x: 3500.0, y: 4096.0 }]),
				street(6, "West Cermak Road", [{ x: 0.0, y: 1500.0 }, { x: 4096.0, y: 1500.0 }]),
				street(6, "South Ashland Avenue", [{ x: 1500.0, y: 0.0 }, { x: 1500.0, y: 4096.0 }]),
				street(7, "North Milwaukee Avenue", [{ x: 0.0, y: 4096.0 }, { x: 2048.0, y: 2048.0 }, { x: 4096.0, y: 0.0 }]),
				street(8, "West 18th Street", [{ x: 0.0, y: 2600.0 }, { x: 4096.0, y: 2600.0 }]),
				street(8, "Lake Shore Drive", zig),
			],
		}
	}

	# the model with the fixture route's card up, opened at a point on screen
	with_card : Ui.Model, F32, F32 -> Ui.Model
	with_card = |m, sx, sy| { ..m, map_card: Open({ id: route_session.id, at: Geo.to_world(Map.cam(m), Map.rect(m.win), sx, sy), state: Ready }) }

	# the map with its names drawn on every tile, at the camera given, or at
	# the opening when it is Map.unpainted
	with_names : Ui.Model, Geo.Cam -> Ui.Model
	with_names = |m, c| {
		moved = if (c.mpp > 0.0) { ..m, map_moved: Bool.True, map_cam: c } else m
		with_tiles(moved, Drawn(names_tile), Known("t"))
	}

	# the model with every tile its view shows in one state, and the source
	# in another
	with_tiles : Ui.Model, [Fetching, Waiting, Drawn(Mvt.Tile), Failed(U64)], Tiles.Source -> Ui.Model
	with_tiles = |m, st, src| { ..m, map_source: src, map_tiles: List.map(Map.cells(m, Map.cam(m)), |c| { key: c.key, state: st, refresh: Done, used: 0 }) }

	# the map with routes and no tiles yet, while the tiles are fetched;
	# with its tiles drawn; with a tile of names drawn on every cell, at
	# the opening, wide, at street level, in playback with its clock, with
	# a note in the map's corner, and with a route's card up at the map's
	# middle, its top left corner, its right edge and its bottom right
	# corner, where the card is held inside the map; with its tiles failed
	# and the source unreachable, offline; in playback with a cache it
	# cannot write, whose message is longer than the map is wide; with a
	# route an ocean from the rest, in heat, in playback with its clock and
	# with no route to play, with no route at all, while it loads, and with
	# a read that failed whose message is longer than the map is wide, for
	# every athlete at every size
	map_models : List({ name : Str, model : Ui.Model })
	map_models =
		List.join(
			List.map(
				athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view: 10, map: map_fixture }
							[
								{ name: "${a.name} map at ${size_name(sz)}", model: base },
								{ name: "${a.name} map with its tiles at ${size_name(sz)}", model: with_tiles(base, Drawn(Mvt.empty), Known("t")) },
								{ name: "${a.name} map with its names at ${size_name(sz)}", model: with_names(base, Map.unpainted) },
								{ name: "${a.name} map with its names wide at ${size_name(sz)}", model: with_names(base, { ..Map.cam(base), mpp: 150.0 }) },
								{ name: "${a.name} map with its names at street level at ${size_name(sz)}", model: with_names(base, { ..Map.cam(base), mpp: 1.0 }) },
								{ name: "${a.name} map playback with its names at ${size_name(sz)}", model: with_names({ ..base, view: 12, map_play: { secs: 125.0, paused: Bool.False } }, Map.unpainted) },
								{ name: "${a.name} map with its names and a cache it cannot write at ${size_name(sz)}", model: with_names({ ..base, map_cache_err: Str.repeat("could not keep a street-map tile: ", 6) }, Map.unpainted) },
								{ name: "${a.name} map with its names and a card at the middle at ${size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w / 2.0, Map.rect(base.win).y + Map.rect(base.win).h / 2.0), Map.unpainted) },
								{ name: "${a.name} map with its names and a card at the top left at ${size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + 1.0, Map.rect(base.win).y + 1.0), Map.unpainted) },
								{ name: "${a.name} map with its names and a card at the right edge at ${size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w - 1.0, Map.rect(base.win).y + Map.rect(base.win).h / 2.0), Map.unpainted) },
								{ name: "${a.name} map with its names and a card at the bottom right at ${size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w - 1.0, Map.rect(base.win).y + Map.rect(base.win).h - 1.0), Map.unpainted) },
								{ name: "${a.name} map offline at ${size_name(sz)}", model: with_tiles(base, Failed(0), Unreachable(0)) },
								{ name: "${a.name} map with a cache it cannot write at ${size_name(sz)}", model: { ..base, view: 12, map_cache_err: Str.repeat("could not keep a street-map tile: ", 6) } },
								{ name: "${a.name} map without routes at ${size_name(sz)}", model: { ..base, map: Db.no_map } },
								{ name: "${a.name} map with a route an ocean away at ${size_name(sz)}", model: { ..base, map: madrid_fixture } },
								{ name: "${a.name} map heat at ${size_name(sz)}", model: { ..base, view: 11 } },
								{ name: "${a.name} map playback at ${size_name(sz)}", model: { ..base, view: 12, map_play: { secs: 125.0, paused: Bool.False } } },
								{ name: "${a.name} map playback with no routes at ${size_name(sz)}", model: { ..base, view: 12, map: Db.no_map } },
								{ name: "${a.name} map heat with no routes at ${size_name(sz)}", model: { ..base, view: 11, map: Db.no_map } },
								{ name: "${a.name} map with nothing synced at ${size_name(sz)}", model: { ..base, map: { ..Db.no_map, gap: NothingSynced } } },
								{ name: "${a.name} map with routes that would not read at ${size_name(sz)}", model: { ..base, map: { ..Db.no_map, gap: Unread } } },
								{ name: "${a.name} map heat with sessions that carry no GPS at ${size_name(sz)}", model: { ..base, view: 11, map: { ..Db.no_map, gap: NoGps } } },
								{ name: "${a.name} map loading at ${size_name(sz)}", model: { ..base, map: Db.no_map, map_load: Loading } },
								{ name: "${a.name} map with a failed read at ${size_name(sz)}", model: { ..base, map: { ..Db.no_map, err: Str.repeat("could not read the routes: ", 8) } } },
							]
						},
					),
				),
			),
		)

	# the map's card at the default window for every athlete: up for a
	# route of each family's longest sport type and of a sport no family
	# holds, its name as long as the cap lets one be, with a measured power
	# and without, in every state, anchored at the map's middle, at each of
	# its corners and past each of its edges, where a pan leaves a clicked
	# point; and in heat and play at the middle
	card_models : List({ name : Str, model : Ui.Model })
	card_models = {
		sports = List.append(List.map(Sports.families, |fam| List.fold(fam.sports, "", |w, s| if (Str.count_utf8_bytes(s) > Str.count_utf8_bytes(w)) s else w)), rare)
		states = [{ n: "ready", st: Ready }, { n: "opening", st: Opening }, { n: "without a trace", st: NoTrace }]
		List.join(
			List.map(
				athletes,
				|a| {
					base = { ..athlete_model(a, default_size), view: 10, map: map_fixture }
					r = Map.rect(base.win)
					c = Map.cam(base)
					spots = [{ n: "middle", x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }, { n: "top left", x: r.x + 1.0, y: r.y + 1.0 }, { n: "top right", x: r.x + r.w - 1.0, y: r.y + 1.0 }, { n: "bottom left", x: r.x + 1.0, y: r.y + r.h - 1.0 }, { n: "bottom right", x: r.x + r.w - 1.0, y: r.y + r.h - 1.0 }, { n: "left of the map", x: r.x - 300.0, y: r.y + r.h / 2.0 }, { n: "right of the map", x: r.x + r.w + 300.0, y: r.y + r.h / 2.0 }, { n: "above the map", x: r.x + r.w / 2.0, y: r.y - 300.0 }, { n: "below the map", x: r.x + r.w / 2.0, y: r.y + r.h + 300.0 }]
					up = |sport, watts, st, sx, sy, v| {
						s = { ..route_session, sport, watts }
						{ ..base, view: v, map: { ..map_fixture, routes: List.map(map_fixture.routes, |l| { ..l, session: s }) }, map_card: Open({ id: s.id, at: Geo.to_world(c, r, sx, sy), state: st }) }
					}
					per_sport = List.join(
						List.map(
							sports,
							|sp| List.join(
								List.map(
									states,
									|s0| List.join(
										List.map(
											spots,
											|p0| [
												{ name: "${a.name} card for a ${sp} ${s0.n} at the ${p0.n}", model: up(sp, 0, s0.st, p0.x, p0.y, 10) },
												{ name: "${a.name} card for a ${sp} with power ${s0.n} at the ${p0.n}", model: up(sp, 1234, s0.st, p0.x, p0.y, 10) },
											],
										),
									),
								),
							),
						),
					)
					modes = List.map([11, 12], |v| { name: "${a.name} card in view ${U8.to_str(v)}", model: up("Ride", 1234, Ready, r.x + r.w / 2.0, r.y + r.h / 2.0, v) })
					List.concat(per_sport, modes)
				},
			),
		)
	}

	# a card's failures: a line outside the card or over another, the card
	# outside the map, or no card where one is up
	card_judge : Ui.Model, Scene.Measure -> List(Str)
	card_judge = |m, ms|
		match Map.card(m, ms) {
			Ok(cd) => List.concat(Labels.check(Scene.owned(Labels.place(cd.lines, { boxes: [], segs: [] }))), if (Labels.inside(cd.box, Map.rect(m.win))) [] else ["the card leaves the map"])
			Err(_) => ["no card is up"]
		}

	# the hover card's failures over the cells it is read from: the year's
	# first day, which has no session note, and its last week, whose days
	# carry short and long ones. A line outside the card, over another, or
	# naming a load TSS fails, and so does a hovered cell with no card.
	tip_judge : Ui.Model, Scene.Measure -> List(Str)
	tip_judge = |m, ms| {
		cells = (Heat.layout(m)).cells
		hovered = List.concat(List.take_first(cells, 1), List.take_last(cells, 7))
		List.join(
			List.map(
				hovered,
				|c| match Heat.tip({ ..m, mouse_x: c.x + 1.0, mouse_y: c.y + 1.0 }, ms) {
					Ok(t) => List.map(judge(Scene.owned(Labels.place(t.lines, { boxes: [], segs: [] })), []), |e| "${c.h.day}: ${e}")
					Err(_) => ["${c.h.day}: no card is up"]
				},
			),
		)
	}

	heat_models : List({ name : Str, model : Ui.Model })
	heat_models = {
		per_athlete = List.join(
			List.map(
				athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view: 5, heat: year_days, day_notes: day_notes_of(a) }
							[
								{ name: "${a.name} year at ${size_name(sz)}", model: base },
								{ name: "${a.name} year with event days at ${size_name(sz)}", model: { ..base, heat_events: ["2026-06-27", "2026-11-08"] } },
							]
						},
					),
				),
			),
		)
		empty = List.map(sizes, |sz| { name: "year with no history at ${size_name(sz)}", model: { ..empty_model(sz), view: 5 } })
		# a history begun mid-week, and a year whose bands split a month
		shapes = List.join(
			List.map(
				sizes,
				|sz| [
					{ name: "history begun on a Thursday at ${size_name(sz)}", model: { ..empty_model(sz), view: 5, heat: fresh_days } },
					{ name: "year split in June at ${size_name(sz)}", model: { ..empty_model(sz), view: 5, heat: split_june_days } },
				],
			),
		)
		List.join([per_athlete, empty, shapes])
	}

	# ── the weeks tab's fixtures ────────────────────────────────────────────
	# the Mondays the weeks tab charts, up to the as-of week, which is still
	# running
	week_starts : List(Str)
	week_starts = ["2026-08-24", "2026-08-31", "2026-09-07", "2026-09-14", "2026-09-21", "2026-09-28", "2026-10-05", "2026-10-12", "2026-10-19", "2026-10-26", "2026-11-02", "2026-11-09"]

	# a week's share of the athlete's usual volume: the first week the
	# biggest, a rest week in the middle and the running week partial
	week_share : U64 -> I64
	week_share = |i| (List.get([140, 90, 100, 110, 60, 0, 105, 115, 120, 95, 100, 40], i)) ?? 100

	# the zones each athlete's split was classified by, in turn: the global
	# set from a test alone; global zones from an age formula with four
	# sports' own zones set by hand, so only the running and swimming
	# boundary is estimated, which makes the longest note row and the
	# headline that names the estimated sports; none set; and none read
	hr_zones_of : U64 -> Db.HrZones
	hr_zones_of = |k| {
		turn = k % 4
		aged = ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180))
		if (turn == 0) Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: ZoneSource.none })
		else if (turn == 1) Set({ z2_max: 152.5, z3_max: 164.0, overrides: ["ride", "rowing", "trailrun", "virtualride"], estimate: ZoneSource.estimate(aged, List.join(List.map(["ride", "rowing", "trailrun", "virtualride"], |s| List.map([1, 2, 3, 4], |n| { n, sport: s, v: 110 + 10 * n }))), ["Ride", "Rowing", "Run", "Swim"], { lthr: [], age: 40 }) })
		else if (turn == 2) NotSet
		else Unread
	}

	# a lifting week (zone time and no polarized time) sits beside the
	# empty rest week, so one fixture draws a week with no segments
	zone_weeks_of : U64 -> List(Db.ZoneWeek)
	zone_weeks_of = |k|
		List.map_with_index(
			week_starts,
			|wk, i| {
				s = week_share(i) * (60 + 15 * U64.to_i64_wrap(k % 5))
				z = { z1: s * 25, z2: s * 40, z3: s * 18, z4: s * 12, z5: s * 5 }
				lifting = i == 4
				easy = if (lifting) 0 else z.z1 + z.z2 - (if (i % 3 == 1) s * 30 else 0)
				moderate = if (lifting) 0 else z.z3 + (if (i % 3 == 1) s * 30 else 0)
				{ wk, days: if (i == 11) 4 else 7, z1: z.z1, z2: z.z2, z3: z.z3, z4: z.z4, z5: z.z5, easy, moderate, hard: if (lifting) 0 else z.z4 + z.z5, sessions: if (lifting) 0 else 10 + U64.to_i64_wrap(i % 5), easy_sessions: if (lifting) 0 else 8 + U64.to_i64_wrap(i % 3) }
			},
		)

	# each week starts from the CTL its ramp left the week before, except
	# that the running week starts unrounded, 0.06 under, so its end and
	# start rounded apart read a tenth more than its ramp; and for every
	# other athlete the rest week reads a start far above its end, which
	# only the focus line's hold reads: a bar draws the ramp
	ramp_weeks_of : U64 -> List(Db.RampWeek)
	ramp_weeks_of = |k|
		List.map_with_index(
			week_starts,
			|wk, i| {
				tss = week_share(i) * (4 + U64.to_i64_wrap(k % 4))
				ctl10 = 480 + U64.to_i64_wrap(i) * 7
				ramp10 = (List.get([75, -12, 18, 31, 0, -19, 42, 64, 25, 8, 12, -5], i)) ?? 0
				ctl_start = if (i == 5 and k % 2 == 1) 150.0 else if (i == 11) I64.to_f64(ctl10 - ramp10) / 10.0 - 0.06 else I64.to_f64(ctl10 - ramp10) / 10.0
				{ wk, days: if (i == 11) 4 else 7, tss, ctl10, ramp10, ctl_start, sessions: if (tss > 0) 1 else 0 }
			},
		)

	# the load mode's edges: two weeks before the athlete's history, with no
	# load and no CTL yet, a first week of history that counts its whole
	# CTL as its change, and a running week two days in that has lost
	# fitness so far
	edge_ramp : List(Db.RampWeek) -> List(Db.RampWeek)
	edge_ramp = |weeks|
		List.map_with_index(
			weeks,
			|w, i|
				if i < 2 {
					{ ..w, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0 }
				} else if i == 2 {
					{ ..w, ctl10: 113, ramp10: 0, ctl_start: 0.0 }
				} else if i == 11 {
					{ ..w, days: 2, ramp10: -8, ctl_start: I64.to_f64(w.ctl10 + 8) / 10.0 }
				} else {
					w
				},
		)

	# the load weeks with every change turned to a gain, or to a loss, each
	# week's start read back from its end
	signed_ramp : List(Db.RampWeek), I64 -> List(Db.RampWeek)
	signed_ramp = |weeks, sign| List.map(
		weeks,
		|w| {
			r = sign * (if (w.ramp10 < 0) 0 - w.ramp10 else w.ramp10)
			{ ..w, ramp10: r, ctl_start: I64.to_f64(w.ctl10 - r) / 10.0 }
		},
	)

	# the running week two days in, in the zones mode
	edge_zones : List(Db.ZoneWeek) -> List(Db.ZoneWeek)
	edge_zones = |weeks| List.map_with_index(weeks, |w, i| if (i == 11) { ..w, days: 2 } else w)

	# Whether a weeks scene reads every week the same way under its bar:
	# one date centred on each column on the date row, one figure centred on
	# each column with a `figure` on the figure row and none on a column
	# without, nothing else on the figure row, and "so far" over each
	# running week's column alone, its foot within 8 px over `under`, the
	# top of what the column draws highest.
	week_rows : List(Labels.Placed(Scene.Item)), List({ cx : F32, date : Str, under : F32, running : Bool, figure : Bool }), F32 -> Bool
	week_rows = |placed, cols, win_h| {
		centred = |p, cx| (p.box.x + p.box.w / 2.0 - cx).abs() < 0.5
		on_row = |p, y| (p.box.y - y).abs() < 0.01
		so_far = List.keep_if(placed, |p| p.item.text == "so far")
		figures = List.keep_if(placed, |p| on_row(p, Weeks.figure_row(win_h)))
		!(List.is_empty(cols))
			and List.all(cols, |c| List.count_if(placed, |p| p.item.text == c.date and centred(p, c.cx) and on_row(p, Weeks.date_row(win_h))) == 1)
			and List.len(figures) == List.count_if(cols, |c| c.figure)
			and List.all(cols, |c| List.count_if(figures, |p| centred(p, c.cx)) == (if (c.figure) 1 else 0))
			and List.len(so_far) == List.count_if(cols, |c| c.running)
			and List.all(so_far, |p| List.any(cols, |c| c.running and centred(p, c.cx) and p.box.y + p.box.h <= c.under and p.box.y + p.box.h >= c.under - 8.0))
	}

	# ── the lifts tab's fixtures ────────────────────────────────────────────
	# lifts, more rows than the widest window holds, rising, flat or falling,
	# some named wider than the name column; every fourth logged on one day,
	# the rest on several
	lifts : List(Db.Lift)
	lifts =
		List.map(
			seq(50),
			|n| {
				names = ["Back Squat", "Romanian Deadlift", "Tall Kneeling Dumbbell Overhead Press", "Dumbbell Pass Through to Push Up", "Pull Up", "Reverse Grip Tricep Kickback", "Single Arm Half Kneeling Landmine Press With Rotation"]
				name = (List.get(names, I64.to_u64_wrap(n % 7))) ?? "Curl"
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
				{ exercise: "${name} ${I64.to_str(n)}", points: List.map(seq(if (n % 4 == 0) 1 else 5), |d| { day: "2026-10-${two(d * 5)}", kg: 20.0 + I64.to_f64(n % 9) * 5.0 + step * I64.to_f64(d) * 2.5 }), e1rm }
			},
		)

	# the strength view for an athlete who lifts, in a mass unit: the
	# latest session's sets with newer unlogged sessions above them, the
	# weeks of sessions and the months of tonnage, the last in progress
	strength_of : [Metric, Imperial] -> Db.StrengthView
	strength_of = |mass| {
		lifts,
		last: { id: 9, day: "2026-11-09", name: "Afternoon Workout - full body with the Tuesday group at the gym downtown", log: { rows: set_rows, pasted: Bool.False } },
		unlogged: [{ day: "2026-11-12", name: "Morning Workout" }, { day: "2026-11-11", name: "Yoga" }],
		weeks: List.map_with_index(week_starts, |mon, i| { mon, total: 2 + U64.to_i64_wrap(i % 3), with_sets: 1 + U64.to_i64_wrap(i % 2) }),
		tonnage: List.map_with_index(List.take_last(months, 12), |month, i| { month, kg: 9000.0 + U64.to_f64(i % 5) * 2500.0, covered: 3 + U64.to_i64_wrap(i % 4), total: 8, partial: i == 11 }),
		mass,
	}

	# a beginner's strength view: three lifts, one of them logged on one
	# day, and a latest session of four exercises
	few_lifts_of : [Metric, Imperial] -> Db.StrengthView
	few_lifts_of = |mass| {
		sv = strength_of(mass)
		few = List.concat(List.take_first(List.keep_if(sv.lifts, |l| !(Strength.first_day(l))), 2), List.take_first(List.keep_if(sv.lifts, Strength.first_day), 1))
		{ ..sv, lifts: few, last: { ..sv.last, log: { rows: List.take_first(sv.last.log.rows, 4), pasted: Bool.False } } }
	}

	lifts_models : List({ name : Str, model : Ui.Model })
	lifts_models =
		List.join(
			List.map(
				athletes,
				|a| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view: 9 }
							if List.any(athlete_heads(a), |h| Sports.class(h) == StrengthLike) {
								[
									{ name: "${a.name} lifts at ${size_name(sz)}", model: { ..base, strength: strength_of(Metric) } },
									{ name: "${a.name} lifts in pounds, scrolled at ${size_name(sz)}", model: { ..base, strength: strength_of(Imperial), lifts_off: 10, last_off: 4 } },
									{ name: "${a.name} lifts in their first month at ${size_name(sz)}", model: { ..base, strength: { ..strength_of(Metric), tonnage: [{ month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] } } },
									{ name: "${a.name} lifts with one finished month at ${size_name(sz)}", model: { ..base, strength: { ..strength_of(Imperial), tonnage: [{ month: "2026-10", kg: 9000.0, covered: 4, total: 6, partial: Bool.False }, { month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] } } },
									{ name: "${a.name} lifts with three lifts at ${size_name(sz)}", model: { ..base, strength: few_lifts_of(Metric) } },
								]
							} else {
								[{ name: "${a.name} lifts with no lifting at ${size_name(sz)}", model: base }]
							}
						},
					),
				),
			),
		)

	# ── the empty views ─────────────────────────────────────────────────────
	# Every view that can have nothing to draw, in the three states a new
	# athlete passes through: a database with no activity (the window draws a
	# database that does not exist yet the same way), one holding a single
	# ride that no plan claims and that analyze has not scored, as `stride
	# import` leaves it, and the same ride scored. The ride carries no stream,
	# power, pace or lift. The lifts tab carries the twelve empty weeks the
	# database answers with.
	empty_views : List(U8)
	empty_views = [0, 1, 2, 3, 4, 5, 6, 7, 9]

	one_ride_row : Db.PlanRow
	one_ride_row = { ..Plan.blank_row, day: "2026-11-24", wi: 1, typ: "Ride", detail: Db.unlinked_detail("Morning Ride", 16440, 235), status: "unlinked", past: Bool.True, act_name: "Morning Ride", act_secs: 16440, act_load: 235, day_load_known: Bool.False }

	# the states, by the words each fixture's name carries
	empty_states : List(Str)
	empty_states = ["no activity", "an unscored ride", "a scored ride"]

	empty_models : List({ name : Str, model : Ui.Model })
	empty_models = {
		weeks = List.map(seq(12), |_d| { mon: "2026-11-23", total: 0, with_sets: 0 })
		List.join(
			List.map(
				sizes,
				|sz| {
					p = Text.Prepared.stub
					base = { ..empty_model(sz), subs: [{ p, r: 30, chip: p }, { p, r: 60, chip: p }, { p, r: 90, chip: p }], strength: { ..Db.empty_strength_view, weeks } }
					unscored = { ..base, career_sports: [{ sport: "Ride", sessions: 1, hours10: 46, dist_m: 101700.0 }], plan: [one_ride_row], week_tss: { ..Db.no_week_load, analyzed: Bool.False, sessions: 1 } }
					scored = {
						..unscored,
						data: [{ ctl: 5.6, atl: 31.4, tsb: -25.8, tss: 235.0 }, { ctl: 5.5, atl: 27.5, tsb: -22.0, tss: 0.0 }, { ctl: 5.3, atl: 24.1, tsb: -18.8, tss: 0.0 }],
						days: ["2026-11-24", "2026-11-25", "2026-11-26"],
						heat: [{ day: "2026-11-24", tss: 235, dow: 2 }],
						week_tss: { ..Db.no_week_load, this: 235, sessions: 1 },
					}
					List.join(
						List.map(
							empty_views,
							|v| [
								{ name: "view ${U8.to_str(v)} with no activity at ${size_name(sz)}", model: { ..base, view: v } },
								{ name: "view ${U8.to_str(v)} with an unscored ride at ${size_name(sz)}", model: { ..unscored, view: v } },
								{ name: "view ${U8.to_str(v)} with a scored ride at ${size_name(sz)}", model: { ..scored, view: v } },
							],
						),
					)
				},
			),
		)
	}

	# The one line an empty view must write in a state, "" where the view
	# draws its data instead. Every view reads the first run while no activity
	# exists, the form board in its own words; every view drawn from scored
	# days reads the analyze still owed while the ride is unscored; a view
	# whose own kind of session is missing names it.
	empty_line_for : U8, Str -> Str
	empty_line_for = |v, state|
		if (state == "no activity") (if (v == 0) Board.empty_text else Chrome.first_run_text)
		else if (v == 2) Trace.no_stream_text
		else if (v == 9) Strength.no_lifts_text
		else if (v == 4) Plan.no_plan_text
		else if (state == "an unscored ride") Chrome.no_scored_text
		else if (v == 1) "no cycling power on record yet - a session recorded with a power meter fills it"
		else if (v == 6) "no easy, moderate or hard time in the last 12 weeks - an endurance session with heart rate, power or pace fills it"
		else if (v == 7) "no load in the last 12 weeks - a session stride analyze scores fills it, then press R"
		else ""

	# an empty view's text and shapes, by the view it draws
	view_owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	view_owned = |m, face|
		if (m.view == 0) Board.owned(m, face)
		else if (m.view == 1) Curve.owned(m, face)
		else if (m.view == 2) Trace.owned(m, face)
		else if (m.view == 3) Table.owned(m, face)
		else if (m.view == 4) Plan.owned(m, face)
		else if (m.view == 5) Heat.owned(m, face)
		else if (m.view == 6) Zones.owned(m, face)
		else if (m.view == 7) Ramp.owned(m, face)
		else Strength.owned(m, face)

	view_marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	view_marks = |m, face|
		if (m.view == 0) Board.marks(m)
		else if (m.view == 1) Curve.marks(m, face)
		else if (m.view == 2) Trace.marks(m, face)
		else if (m.view == 3) Table.marks(m)
		else if (m.view == 4) Plan.marks(m)
		else if (m.view == 5) Heat.marks(m)
		else if (m.view == 6) Zones.marks(m, face)
		else if (m.view == 7) Ramp.marks(m, face)
		else Strength.marks(m, face)

	empty_judge : Scene.Measure -> (Ui.Model -> List(Str))
	empty_judge = |face| |m| judge(view_owned(m, face), view_marks(m, face))

	# the default window at the default scale, in logical units
	default_size : { w : F32, h : F32 }
	default_size = {
		l = DisplayScale.layout(DisplayScale.default_percent, { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) })
		{ w: l.w, h: l.h }
	}

	# the lifts view for a lifter whose latest session logs the first `n`
	# of set_rows, with no unlogged session above it
	session_model : U64, { w : F32, h : F32 } -> Ui.Model
	session_model = |n, sz| {
		lifter = { name: "lifter", units: Imperial, sports: [{ sport: "WeightTraining", sessions: 140 }] }
		sv = strength_of(Imperial)
		last = { ..sv.last, log: { rows: List.take_first(set_rows, n), pasted: Bool.False } }
		{ ..athlete_model(lifter, sz), view: 9, strength: { ..sv, last, unlogged: [] } }
	}

	# ── the boot splash's fixtures: its words at every size, at each dot
	# count, with and without the note a slow load earns ─────────────────
	splash_models : List({ name : Str, model : Ui.Model, slow : Str })
	splash_models =
		List.join(
			List.map(
				sizes,
				|sz| List.join(
					List.map(
						[10.U64, 40, 70],
						|tick| List.map(["", "still loading after 25 s - R retries, ESC quits"], |slow| { name: "splash at tick ${U64.to_str(tick)}${if (slow == "") "" else " running slow"} at ${size_name(sz)}", model: { ..empty_model(sz), booting: Bool.True, tick }, slow }),
					),
				),
			),
		)

	weeks_models : U8 -> List({ name : Str, model : Ui.Model })
	weeks_models = |view|
		List.join(
			List.map_with_index(
				athletes,
				|a, k| List.join(
					List.map(
						sizes,
						|sz| {
							base = { ..athlete_model(a, sz), view, zone_weeks: zone_weeks_of(k), ramp_weeks: ramp_weeks_of(k), hr_zones: hr_zones_of(k) }
							mode = if (view == 6) "zones" else "load"
							[
								{ name: "${a.name} ${mode} at ${size_name(sz)}", model: base },
								{ name: "${a.name} ${mode} on a picked week at ${size_name(sz)}", model: { ..base, week_cursor: "2026-11-09" } },
								{ name: "${a.name} ${mode} with no history at ${size_name(sz)}", model: { ..base, zone_weeks: [], ramp_weeks: [] } },
								{ name: "${a.name} ${mode} split by power and pace alone at ${size_name(sz)}", model: { ..base, zone_basis: { hr: 0, power_pace: 12, avg_only: 0 } } },
								{ name: "${a.name} ${mode} with heart-rate averages alone at ${size_name(sz)}", model: { ..base, zone_weeks: [], ramp_weeks: [], data: [{ ctl: 1.0, atl: 1.0, tsb: 0.0, tss: 10.0 }], zone_basis: { hr: 0, power_pace: 0, avg_only: 5 } } },
								{ name: "${a.name} ${mode} unsplit with no zones set at ${size_name(sz)}", model: { ..base, zone_weeks: [], ramp_weeks: [], data: [{ ctl: 1.0, atl: 1.0, tsb: 0.0, tss: 10.0 }], hr_zones: NotSet, zone_basis: { hr: 0, power_pace: 0, avg_only: 5 } } },
								{ name: "${a.name} ${mode} at its edges at ${size_name(sz)}", model: { ..base, zone_weeks: edge_zones(base.zone_weeks), ramp_weeks: edge_ramp(base.ramp_weeks) } },
								{ name: "${a.name} ${mode} with gains alone at ${size_name(sz)}", model: { ..base, ramp_weeks: signed_ramp(base.ramp_weeks, 1) } },
								{ name: "${a.name} ${mode} with losses alone at ${size_name(sz)}", model: { ..base, ramp_weeks: signed_ramp(base.ramp_weeks, -1) } },
								{ name: "${a.name} ${mode} with filled sessions at ${size_name(sz)}", model: { ..base, filled: filled_of(a) } },
							]
						},
					),
				),
			),
		)
}

# the gate's measure is the window's: the data face advances 10 of 24 px
# per code point, and the prose face reads its own advances
expect (Gate.measure("abcd", 24.0, Data) - (4.0 * 10.0 + 3.0 * Text.default_spacing)).abs() < 0.01
expect (Gate.measure("Stride", 24.0, Prose) - (10.0 + 6.0 + 7.0 + 3.0 + 11.0 + 10.0 + 5.0 * Text.default_spacing)).abs() < 0.01

# the fixtures cover every family, a pace family in imperial units, and a
# mixed athlete with a one-off sport outside every family
expect List.len(Gate.athletes) == List.len(Sports.families) + List.len(Sports.pace_target_families) + 1
expect !(List.contains(List.join(List.map(Sports.families, |f| f.sports)), Gate.rare))

# the power view's gate: every curve and range of every athlete, sports
# under long Strava names, and the story fixtures' other strings, at every
# size, in the brand faces and in the built-in face; no text over a chip,
# a card it does not belong to, a labelled dot or a key's sample
expect Gate.failures(|m| Gate.judge(Curve.owned(m, Gate.measure), Curve.marks(m, Gate.measure)), List.join([Gate.curve_models, Gate.long_models, Gate.story_models])) == []
expect Gate.failures(|m| Gate.judge(Curve.owned(m, Gate.builtin_measure), Curve.marks(m, Gate.builtin_measure)), List.join([Gate.curve_models, Gate.long_models, Gate.story_models])) == []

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
	models = List.join([Gate.curve_models, Gate.long_models, Gate.story_models])
	words = |f| Str.join_with(List.map(Curve.scene(f.model, Gate.measure), |p| p.item.text), " ")
	all = List.map(models, words)
	shows = |s| List.any(all, |t| Str.contains(t, s))
	shows("No threshold pace yet - run 20 minutes")
		and shows("Test due: your 5, 10 and 20-minute bests of the last 60 days were not flat out") and shows("Test due: too few hard 5 to 20-minute efforts in the last 90 days")
		and shows("set by your test on 10-27")
		and shows("- no test due. Critical power ")
		and shows("the 90 days before: no runs with a recorded pace")
		and List.any(models, |f| List.any(Curve.scene(f.model, Gate.measure), |p| p.item.text == "same"))
		and (shows(" is where it was.") or shows(" are where they were.") or shows(" held at ")) and shows(" is down") and shows(" is up") and shows(" is faster")
		and shows("Nothing in the 90 days before to compare with")
		and shows("would bring the") and shows("would put a best on the curve")
		and shows("Your FTP could not be read from stride")
		and shows("from your best 20 minutes of the last 60 days, higher than your test on 10-27")
		and shows("stand up paddling")
		and shows("high intensity interval training")
}

# the career view's gate: every page of every athlete at every size, the
# pages without a trend among them; no text over a chip, a card, a dot, a
# load bar, a legend swatch or the strip
expect Gate.failures(|m| Gate.judge(Career.owned(m, Gate.measure), Career.marks(m, Gate.measure)), Gate.career_models) == []

# the same gate in the built-in face, which the window falls back to when
# the brand fonts cannot be read: the window then places the kind chips by
# that face too, so the models carry it as their font
expect Gate.failures(|m| Gate.judge(Career.owned(m, Gate.builtin_measure), Career.marks(m, Gate.builtin_measure)), List.map(Gate.career_models, |e| { ..e, model: { ..e.model, font: Gate.builtin_font } })) == []

# no career page, flat and one-month pages among them, labels two quarter
# marks alike, and each mark's label is written on a page that draws a chart
expect List.all(
	Gate.career_models,
	|e| {
		m = e.model
		g = Career.geom(m)
		ls = List.map(Career.page_ticks(m, g), |t| t.label)
		owned = Career.owned(m, Gate.measure)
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
	sparse = |tag| List.keep_if(Gate.career_models, |e| Str.contains(e.name, tag) and (cur(e)).kind != Career.no_trend and (cur(e)).kind != "tonnage")
	keys = |e| List.map(Career.owned(e.model, Gate.measure), |o| o.key)
	value = |e| {
		c = cur(e)
		(List.get(c.rows, Gate.sparse_month) ?? { month: "", load: 0, spine_v: 0, fit: -1, partial: Bool.False }).spine_v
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
			and Gate.writes(Career.owned(e.model, Gate.measure), Career.strip_note(e.model.units, cur(e), Career.why_of(e.model, cur(e).fam)))
			and Str.starts_with(Career.strip_note(e.model.units, cur(e), Career.why_of(e.model, cur(e).fam)), "measured once: ")
	}
	lined = |e| {
		g = Career.geom(e.model)
		Career.rules_shown(g) and !(List.is_empty(Career.spine_segs(g)))
	}
	flat = sparse(" flat career at ")
	one = sparse(" one threshold month career at ")
	bare = List.keep_if(Gate.career_models, |e| (cur(e)).kind == Career.no_trend and (cur(e)).fam != "")
	List.any(flat, |e| (cur(e)).kind == "power") and List.any(flat, |e| (cur(e)).kind == "pace")
		and List.any(one, |e| (cur(e)).kind == "power") and List.any(one, |e| (cur(e)).kind == "pace")
		and List.all(flat, |e| flat_ok(e) and lined(e)) and List.all(one, |e| one_ok(e) and lined(e))
		and !(List.is_empty(bare)) and List.all(bare, |e| lined(e) and List.is_empty(Career.threshold_dots(Career.geom(e.model))) and Gate.writes(Career.owned(e.model, Gate.measure), Career.strip_note(e.model.units, cur(e), Career.why_of(e.model, cur(e).fam))))
}

# every hours bar is narrower than an eighth of the plot, however few
# months the career holds, so a first month never fills half the chart
expect List.all(Gate.career_models, |e| List.all(Career.hour_bars(Career.geom(e.model)), |b| b.box.w <= (Career.geom(e.model)).plot_w / 8.0 and b.box.w <= Career.bar_max_w))

# a year whose span holds its name is named, so a first December does not
# cost the full year after it its label: a career starting in December
# names the next year
expect {
	base = List.first(List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")) ?? { name: "", model: Gate.empty_model({ w: 980.0, h: 600.0 }) }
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
	List.all(Gate.career_models, ruled) and List.any(Gate.career_models, |e| !(List.is_empty(Career.year_rules(Career.geom(e.model)))))
}

# every page whose threshold panel draws a line labels the panel's axis
# with at least two distinct marks, every one written on the page, and no
# mark there reads the same as one on the fitness axis
expect List.all(
	Gate.career_models,
	|e| {
		g = Career.geom(e.model)
		th = List.map(Career.threshold_ticks(e.model, g), |t| t.label)
		fit = List.map(Career.page_ticks(e.model, g), |t| t.label)
		owned = Career.owned(e.model, Gate.measure)
		(List.is_empty(Career.threshold_dots(g)) or List.len(th) >= 2)
			and List.all(th, |l| List.len(List.keep_if(th, |x| x == l)) == 1 and !(List.contains(fit, l)))
			and (g.n < 2 or List.all(th, |l| List.any(owned, |o| o.key == "'${l}'")))
	},
)

# the career fixtures carry pages without a trend: the short runner's
# running page at every size, and a database with no threshold at all,
# where every page is one
expect {
	none = List.keep_if(Gate.career_models, |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == Career.no_trend)
	runs = List.keep_if(none, |e| Str.starts_with(e.name, Gate.short_runner.name) and Str.ends_with(e.name, " Run none"))
	List.len(runs) == List.len(Gate.sizes) and List.any(none, |e| Str.contains(e.name, "with no threshold"))
}

# the short runner's running page, which has no threshold, says none was
# measured and what would measure one; the rides page beside it draws its
# threshold, and each page's heading names its sport
expect {
	at = |fam| List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, Gate.short_runner.name) and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == fam)
	runs = at("Run")
	rides = List.keep_if(at("Ride"), |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")
	says = |e, t| Gate.writes(Career.owned(e.model, Gate.measure), t)
	!(List.is_empty(runs)) and !(List.is_empty(rides))
		and List.all(runs, |e| Career.subtitle(e.model) == "career - running   F  next sport" and says(e, "not measured yet - a threshold pace needs two hard 20-minute runs without stopping"))
		and List.all(rides, |e| Career.subtitle(e.model) == "career - cycling   F  next sport" and (Career.geom(e.model)).ready and says(e, "threshold watts - cycling"))
}
# a first run in both faces: the empty board and the empty career name
# `stride setup` and the key that loads what it wrote; a board one day long
# and a career one ride long say the history is short, not that it is empty
expect {
	says = Gate.writes
	boards = |name| List.keep_if(Gate.board_models, |f| Str.starts_with(f.name, name))
	careers = |name| List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, name))
	faces = [{ measure: Gate.measure, font: Gate.data_font }, { measure: Gate.builtin_measure, font: Gate.builtin_font }]
	List.all(
		faces,
		|f| {
			board = |m| Board.owned({ ..m, font: f.font }, f.measure)
			career = |m| Career.owned({ ..m, font: f.font }, f.measure)
			List.all(boards("form with no data"), |e| says(board(e.model), Board.empty_text))
				and List.all(boards("form with one day"), |e| says(board(e.model), Board.one_day_text) and !(says(board(e.model), Board.empty_text)))
				and List.all(careers("empty career"), |e| says(career(e.model), Career.empty_text))
				and List.all(careers("one ride career"), |e| says(career(e.model), Career.one_month_text) and !(says(career(e.model), Career.empty_text)))
		},
	)
		and List.len(boards("form with one day")) == List.len(Gate.sizes)
		and List.len(careers("one ride career")) == List.len(Gate.sizes)
		and List.all([Board.empty_text, Career.empty_text], |t| Str.contains(t, "stride setup") and Str.contains(t, "press R"))
}

# the form board's gate: every athlete's board at every range, with an
# event ahead and a projection, with the event-day story, and with an event
# the projection reaches, at every size, and the two boards with no plot,
# in the brand faces and in the built-in face; no text over a chip, a
# tile, a load bar or a planned load bar
expect Gate.failures(|m| Gate.judge(Board.owned(m, Gate.measure), Board.marks(m)), Gate.board_models) == []
expect Gate.failures(|m| Gate.judge(Board.owned(m, Gate.builtin_measure), Board.marks(m)), Gate.board_models_in(Gate.builtin_font)) == []

# the forecast check's line is placed on every board with a projection,
# in the brand faces and in the built-in face alike: the measured check
# on the long projection's boards, the line saying there is too little
# history on the short one's, and no line where nothing is projected
expect {
	shows = |models, measure|
		List.all(
			models,
			|f| {
				texts = List.map(Board.owned(f.model, measure), |o| o.key)
				drawn = |s| List.any(texts, |t| Str.starts_with(t, "'${s}"))
				measured = drawn("8 weeks to 11-08, 2 weeks out: fitness forecast off by 2.1 on average, 2.1 if fitness stayed put")
				short = drawn("too little history yet to check the forecast at 2 weeks out")
				if (Str.contains(f.name, "event=0")) measured and !short
				else if (Str.contains(f.name, "event=2")) short and !measured
				else !measured and !short
			},
		)
	shows(Gate.board_models, Gate.measure) and shows(Gate.board_models_in(Gate.builtin_font), Gate.builtin_measure)
}

# the projection fixtures draw what the gate claims: a board whose event
# ends the short plan carries its week and draws all of it, and a board
# with the long walk holds the plan's eighteen days and draws as many as
# its range's cap allows, ending on the cap's day or the plan's last and
# never past it; each draws hollow bars among its load bars and the
# projection's key on the plot, the key naming only the days its range
# draws. A board with no plan ahead draws no projection, no hollow bar,
# and a key that says so
expect List.all(
	List.keep_if(Gate.board_models, |f| Str.contains(f.name, "event=")),
	|f| {
		keys = List.map(Board.marks(f.model), |m| m.key)
		texts = List.map(Board.owned(f.model, Gate.measure), |o| o.key)
		r = f.model.range
		drawn = Board.shown_proj(f.model)
		cap = U64.min(Board.reach_cap(r), 18)
		if Str.contains(f.name, "event=1") {
			List.is_empty(drawn)
				and List.any(texts, |t| Gate.opens(t, Board.no_plan_text))
				and !(List.any(keys, |k| Str.starts_with(k, "the planned load bar")))
		} else {
			reach =
				if Str.contains(f.name, "event=2") {
					List.len(f.model.proj) == 7 and List.len(drawn) == 7
				} else {
					List.len(f.model.proj) == 18 and List.len(drawn) == cap and (List.last(List.map(drawn, |d| d.day)) ?? "") == (List.get(Gate.long_proj_days, cap - 1) ?? "?") and Board.geom(f.model).n == r + cap
				}
			reach
				and List.any(keys, |k| Str.starts_with(k, "the planned load bar on 2026-11-1"))
				and List.any(texts, |t| Gate.opens(t, Board.proj_key_text(drawn)))
		}
	},
)

# The pointer picks the day whose slot it is over: just inside either edge
# of a slot and at its centre, for the first day, the last measured day,
# the first projected day and the last day, at every range.
expect List.all(
	List.keep_if(Gate.board_models, |f| Str.contains(f.name, "event=2") and Str.contains(f.name, "at ${Gate.size_name(Gate.default_size)}")),
	|f| {
		g = Board.geom(f.model)
		s = Board.slot(g)
		at = |x| Board.hovered({ ..f.model, cursor: -1, cursor_ahead: 0, mouse_in: Bool.True, mouse_x: x }, g)
		picks = |i| {
			x0 = g.left + s * U64.to_f32(i)
			at(x0 + 0.1) == Ok(i) and at(Board.x_at(g, i)) == Ok(i) and at(x0 + s - 0.1) == Ok(i)
		}
		g.n > g.meas and List.all([0, g.meas - 1, g.meas, g.n - 1], picks)
	},
)

# Every bar on the board is one width, a measured day's and a planned
# day's alike, across the boundary between them, and lies whole inside the
# plot, the first and the last included, at every range, event state and
# size; and the boards hold both kinds of bar, the last day's among them.
expect {
	plotted = List.keep_if(Gate.board_models, |f| Board.plotted(f.model))
	List.all(
		plotted,
		|f| {
			g = Board.geom(f.model)
			w = Board.bar_w(g)
			List.all(Board.bars(g), |b| (b.box.w - w).abs() < 0.001 and b.box.x >= g.left - 0.001 and b.box.x + b.box.w <= g.left + g.pw + 0.001)
		},
	)
		and List.any(plotted, |f| List.any(Board.bars(Board.geom(f.model)), |b| b.planned))
		and List.any(plotted, |f| List.any(Board.bars(Board.geom(f.model)), |b| !(b.planned)))
		and List.any(
			plotted,
			|f| {
				g = Board.geom(f.model)
				List.any(Board.bars(g), |b| (b.box.x + b.box.w - (g.left + g.pw - (Board.slot(g) - Board.bar_w(g)) / 2.0)).abs() < 0.01)
			},
		)
}
# the drawn forecast takes no more of the plot's width than its range's
# cap in day slots, so on every board drawing one over a series that fills
# its range the latest measured day's slot ends at least four fifths of
# the way across
expect List.all(
	List.keep_if(Gate.board_models, |f| Str.contains(f.name, "event=0") or Str.contains(f.name, "event=2")),
	|f| {
		g = Board.geom(f.model)
		cap = Board.reach_cap(f.model.range)
		step = Board.slot(g)
		g.n > g.meas
			and g.n - g.meas <= cap
			and g.left + g.pw - Board.x_at(g, g.meas - 1) <= step * (U64.to_f32(cap) + 0.5) + 0.01
			and Board.x_at(g, g.meas - 1) + step / 2.0 - g.left >= 0.8 * g.pw
	},
)

# a series shorter than its range keeps less of the width: twenty measured
# days on 30d still draw the 7-day cap, so the latest measured day stands
# 19 slots and a half of 27 across, each day at its slot's centre
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 30, 0)
	g = Board.geom({ ..m, data: List.take_last(m.data, 20), days: List.take_last(m.days, 20) })
	share = (Board.x_at(g, g.meas - 1) - g.left) / g.pw
	g.meas == 20 and g.n == 27 and (share - 19.5 / 27.0).abs() < 0.001
}

# a board whose plan exists but whose projection could not be read draws
# no forecast, and its key says the forecast could not be worked out, never
# that no plan lies ahead; at every size, in the brand faces and in the
# built-in face, no text lands on a mark and the day card clears the key
expect {
	a = Gate.first_athlete
	failed = |face|
		List.map(
			Gate.sizes,
			|sz| {
				m = Gate.board_model_in(face, Gate.athlete_model(a, sz), a, 0, 30, 2)
				{ name: "form with a failed projection at ${Gate.size_name(sz)}", model: { ..m, proj: [], proj_check: [], ev_tile_proj: [], proj_keys: List.map([30.U64, 60, 90], |r| { r, t: Gate.txt(Board.key_text("2026-11-19", []), 11.0) }) } }
			},
		)
	says = |boards, measure|
		List.all(
			boards,
			|f| {
				texts = List.map(Board.owned(f.model, measure), |o| o.key)
				List.is_empty(Board.shown_proj(f.model))
					and List.any(texts, |t| Gate.opens(t, Board.no_forecast_text))
					and !(List.any(texts, |t| Gate.opens(t, Board.no_plan_text)))
			},
		)
	brand = failed(Gate.prose_font)
	builtin = failed(Gate.builtin_font)
	says(brand, Gate.measure)
		and says(builtin, Gate.builtin_measure)
		and Gate.failures(|m| Gate.judge(Board.owned(m, Gate.measure), Board.marks(m)), brand) == []
		and Gate.failures(|m| Gate.judge(Board.owned(m, Gate.builtin_measure), Board.marks(m)), builtin) == []
		and Gate.card_failures(brand, Gate.measure) == []
		and Gate.card_failures(builtin, Gate.builtin_measure) == []
}

# a warning takes the key band's first row, the key its second and the
# forecast check its third, all above the plot; at every size, in the brand
# faces and in the built-in face, no text lands on a mark, and the day card
# over every drawn day stays clear of them
expect {
	a = Gate.first_athlete
	warn = "event record unreadable - the events table holds a row the window could not read, so no event is marked"
	low = |face|
		List.map(
			Gate.sizes,
			|sz| {
				m = Gate.board_model_in(face, Gate.athlete_model(a, sz), a, 0, 30, 2)
				{ name: "form with its check on the lowest row at ${Gate.size_name(sz)}", model: { ..m, ev_warn_found: Bool.True, ev_warn: Gate.txt(warn, 13.0), fam_fit: [] } }
			},
		)
	lowest = |boards, measure|
		List.all(
			boards,
			|f| {
				g = Board.geom(f.model)
				owned = Board.owned(f.model, measure)
				checks = List.keep_if(owned, |o| List.any(f.model.proj_check, |t| Gate.opens(o.key, t.s)))
				warns = List.keep_if(owned, |o| Gate.opens(o.key, warn))
				Board.key_rows(f.model) == 3
					and !(List.is_empty(checks))
					and !(List.is_empty(warns))
					and List.all(checks, |o| o.box.y + o.box.h <= g.top + 0.5 and List.all(warns, |w| o.box.y >= w.box.y + Board.key_row * 2.0 - 0.5))
			},
		)
	brand = low(Gate.prose_font)
	builtin = low(Gate.builtin_font)
	lowest(brand, Gate.measure)
		and lowest(builtin, Gate.builtin_measure)
		and Gate.failures(|m| Gate.judge(Board.owned(m, Gate.measure), Board.marks(m)), brand) == []
		and Gate.failures(|m| Gate.judge(Board.owned(m, Gate.builtin_measure), Board.marks(m)), builtin) == []
		and Gate.card_failures(brand, Gate.measure) == []
		and Gate.card_failures(builtin, Gate.builtin_measure) == []
}

# an event inside the projection's walk but past the plan's last session
# gets no marker on the plot, and one the drawn days reach does
expect List.all(
	List.keep_if(Gate.board_models, |f| Str.contains(f.name, "event=0") or Str.contains(f.name, "event=2")),
	|f| Board.marks_event(f.model, Board.geom(f.model)) == Str.contains(f.name, "event=2"),
)

# a board with a projection plots the range's measured days and then the
# projected ones, its lines ending on the plan's last day at the plot's
# right edge and the line-end values reading that day; a hollow bar marks
# each projected day a planned session carries a load on, from its target
# or an estimate, and none marks a day of recent training, though it
# carries a load, a rest day or a day with no estimate
expect {
	m = Gate.board_model(Gate.athlete_model(Gate.first_athlete, Gate.default_size), Gate.first_athlete, 0, 30, 2)
	g = Board.geom(m)
	bs = Board.bars(g)
	planned = List.keep_if(bs, |b| b.planned)
	last = (List.last(m.proj)) ?? { day: "", ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0, known: Bool.False, source: "" }
	g.meas == 30
		and g.n == 37
		and List.last(g.days) == Ok("2026-11-19")
		and (Board.x_at(g, g.n - 1) + Board.slot(g) / 2.0 - (g.left + g.pw)).abs() < 0.01
		and Board.end_text(g.data, 0) == Db.fmt_f(last.ctl)
		and List.map(planned, |b| b.day) == List.keep_oks(m.proj, |d| if ((d.source == "target" or d.source == "estimate") and d.tss > 0.0) Ok(d.day) else Err(NoBar))
		and List.len(planned) == 4
		and List.any(m.proj, |d| d.source == "habit" and d.tss > 0.0)
		and List.all(bs, |b| b.box.x + b.box.w <= g.left + g.pw + 0.01)
		and List.all(List.keep_if(bs, |b| !(b.planned)), |b| !(List.contains(Gate.proj_days, b.day)))
}

# the board's arrow cursor counts back from the latest measured day, and
# the pointer reads every day the board draws, the projected end included,
# whose card says it is projected and reads the plan's load
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	at_right = { ..m, mouse_in: Bool.True, mouse_x: g.left + g.pw, mouse_y: g.top + 10.0 }
	card = Board.tip_card(at_right, g, g.n - 1, (List.last(g.data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }, Gate.measure)
	texts = List.map(Scene.owned(Labels.place(card.lines, { boxes: [], segs: [] })), |o| o.key)
	Board.hovered({ ..m, cursor: 0 }, g) == Ok(29)
		and Board.hovered({ ..m, cursor: 3 }, g) == Ok(26)
		and Board.hovered(at_right, g) == Ok(36)
		and List.contains(texts, "'2026-11-19 projected'")
		and List.contains(texts, "'Planned load'")
}

# a measured day's card reads a zero load as unscored when the day held a
# session, and as rest when it held none
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	day = (List.get(g.days, 5)) ?? ""
	hp = { ctl: 1.3, atl: 7.3, tsb: -6.0, tss: 0.0 }
	texts_of = |notes| List.map(Scene.owned(Labels.place((Board.tip_card({ ..m, day_notes: notes }, g, 5, hp, Gate.measure)).lines, { boxes: [], segs: [] })), |o| o.key)
	held = texts_of([{ day, note: "Run session 1" }])
	rested = texts_of([])
	day != "" and List.contains(held, "'unscored'") and !(List.contains(held, "'rest'"))
		and List.contains(rested, "'rest'") and !(List.contains(rested, "'unscored'"))
}

# the arrow cursor walks on past the latest measured day into each
# projected day the board draws, and past the last of them turns off; a
# directive's day finds a measured day by days back and a projected one by
# days ahead on the board, and is refused with its reason otherwise: a
# projected day on the table, a day past the projection, before the
# series, after it with no plan projected, or no date at all. Focus reads
# a projected cursor's day, held to the last drawn; the table holds the
# latest measured day in place of a projected one; a parked cursor holds
# the crosshair while the pointer rests inside the plot
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	walk = List.fold(List.repeat({}, 7), [{ back: 0, ahead: 0 }], |acc, _u| List.append(acc, Board.step((List.last(acc)) ?? { back: -1, ahead: 0 }, Newer, 7)))
	at = |c| Board.hovered({ ..m, cursor: c.back, cursor_ahead: c.ahead }, g)
	short = { ..m, data: List.take_first(m.data, 1), days: List.take_first(m.days, 1) }
	unplanned = { ..m, proj: [] }
	long = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 90, 0)
	List.len(Board.shown_proj(m)) == 7
		and List.map(walk, at) == List.map_with_index(List.repeat({}, 8), |_u, i| Ok(29 + i))
		and Board.step({ back: 0, ahead: 7 }, Newer, 7) == { back: -1, ahead: 0 }
		and Board.step({ back: 0, ahead: 1 }, Older, 7) == { back: 0, ahead: 0 }
		and at({ back: 0, ahead: 25 }) == Ok(36)
		and Board.hovered({ ..m, cursor: 0, cursor_ahead: 5, mouse_in: Bool.True, mouse_x: g.left, mouse_y: g.top + 10.0 }, g) == Ok(34)
		and Board.hovered({ ..m, mouse_in: Bool.True, mouse_x: g.left, mouse_y: g.top + 10.0 }, g) == Ok(0)
		and Board.cursor_at(m, "2026-11-12", 0) == Ok({ back: 0, ahead: 0 })
		and Board.cursor_at(m, "2026-11-09", 0) == Ok({ back: 3, ahead: 0 })
		and Board.cursor_at(m, "2026-11-09", 3) == Ok({ back: 3, ahead: 0 })
		and Board.cursor_at(m, "2026-11-13", 0) == Ok({ back: 0, ahead: 1 })
		and Board.cursor_at(m, "2026-11-19", 0) == Ok({ back: 0, ahead: 7 })
		and Board.cursor_at(m, "2026-11-13", 3) == Err("a projected day, and this view draws no projection")
		and Board.cursor_at(m, "2026-11-20", 0) == Err("past the projection's last day, 2026-11-19")
		and Board.cursor_at(long, "2026-12-05", 0) == Err("past the projection's last day, 2026-11-30")
		and Board.cursor_at(m, "2026-08-01", 0) == Err("before the series, which starts 2026-08-15")
		and Board.cursor_at(unplanned, "2026-11-13", 0) == Err("after the last measured day, 2026-11-12, and no plan is projected")
		and Board.cursor_at(short, "2026-11-13", 0) == Err("after the last measured day, 2026-08-15, and no plan is projected")
		and Board.cursor_at(m, "2026-13-45x", 0) == Err("not a YYYY-MM-DD date")
		and Board.held({ back: 0, ahead: 5 }, 3) == { back: 0, ahead: 0 }
		and Board.held({ back: 0, ahead: 5 }, 0) == { back: 0, ahead: 5 }
		and Board.held({ back: 4, ahead: 0 }, 3) == { back: 4, ahead: 0 }
		and Board.held({ back: -1, ahead: 0 }, 3) == { back: -1, ahead: 0 }
		and Board.ahead_day(m, 1) == "2026-11-13"
		and Board.ahead_day(m, 99) == "2026-11-19"
		and Board.ahead_day(m, 0) == ""
		and Board.ahead_day(short, 1) == ""
}

# the arrow keys' steps: older from off lands on the latest measured day,
# newer from a measured day walks toward it and from it on into the
# projected days, and a board with none turns off there
expect {
	today = { back: 0, ahead: 0 }
	Board.step({ back: -1, ahead: 0 }, Older, 3) == today
		and Board.step(today, Older, 3) == { back: 1, ahead: 0 }
		and Board.step({ back: 2, ahead: 0 }, Newer, 3) == { back: 1, ahead: 0 }
		and Board.step(today, Newer, 3) == { back: 0, ahead: 1 }
		and Board.step({ back: 0, ahead: 2 }, Newer, 3) == { back: 0, ahead: 3 }
		and Board.step({ back: 0, ahead: 3 }, Newer, 3) == { back: -1, ahead: 0 }
		and Board.step({ back: 0, ahead: 2 }, Older, 3) == { back: 0, ahead: 1 }
		and Board.step(today, Newer, 0) == { back: -1, ahead: 0 }
		and Board.step({ back: -1, ahead: 0 }, Newer, 3) == { back: -1, ahead: 0 }
}

# the day card the cursor opens over every measured and projected day of
# every board that draws a projection, judged as Gate.card_failures states,
# in the brand faces and in the built-in face
expect Gate.card_failures(Gate.board_models, Gate.measure) == []
expect Gate.card_failures(Gate.board_models_in(Gate.builtin_font), Gate.builtin_measure) == []

# the event the projection reaches is marked on the projection's last day
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 60, 2)
	g = Board.geom(m)
	m.ev_found and (Board.x_at(g, m.ev_idx - g.off) + Board.slot(g) / 2.0 - (g.left + g.pw)).abs() < 0.01
}

# a series too short to plot draws no projection after it
expect {
	a = Gate.first_athlete
	m = Gate.board_model(Gate.athlete_model(a, Gate.default_size), a, 0, 30, 2)
	g = Board.geom({ ..m, data: List.take_first(m.data, 1), days: List.take_first(m.days, 1) })
	g.n == 1 and g.meas == 1
}

# the session trace's gate: every session of every athlete at home and
# zoomed with a ghost, and the three blank plots, at every size, in the
# brand faces and in the built-in face the window falls back to
expect Gate.failures(|m| Gate.judge(Trace.owned(m, Gate.measure), Trace.marks(m, Gate.measure)), Gate.trace_models) == []
expect Gate.failures(|m| Gate.judge(Trace.owned(m, Gate.builtin_measure), Trace.marks(m, Gate.builtin_measure)), Gate.trace_models) == []

# the day tab's gates: the week with its card, ladder, scroll hints and
# quest, the log with a day open and loading, and the year with and without
# event days, for every athlete at every size
expect Gate.failures(|m| Gate.judge(Plan.owned(m, Gate.measure), Plan.marks(m)), Gate.plan_models) == []
expect Gate.failures(|m| Gate.judge(Table.owned(m, Gate.measure), Table.marks(m)), Gate.table_models) == []
expect Gate.failures(|m| Gate.judge(Heat.owned(m, Gate.measure), Heat.marks(m)), Gate.heat_models) == []

# the same three in the built-in face the window falls back to without the
# brand fonts, and the heat tab's hover card in both faces
expect Gate.failures(|m| Gate.judge(Plan.owned(m, Gate.builtin_measure), Plan.marks(m)), Gate.plan_models) == []
expect Gate.failures(|m| Gate.judge(Table.owned(m, Gate.builtin_measure), Table.marks(m)), Gate.table_models) == []
expect Gate.failures(|m| Gate.judge(Heat.owned(m, Gate.builtin_measure), Heat.marks(m)), Gate.heat_models) == []
expect Gate.failures(|m| Gate.tip_judge(m, Gate.measure), Gate.heat_models) == []
expect Gate.failures(|m| Gate.tip_judge(m, Gate.builtin_measure), Gate.heat_models) == []

# the weather column's cells: a day gone by is blank; a covered day reads
# its parts in the athlete's units, a part the forecast did not supply left
# empty and a code no icon draws left without one
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-11") == Blank
expect Plan.cell(Db.no_forecast, Metric, "2026-11-12") == Blank
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-12") == Shown({ sky: Ok(Rain), temp: "12° / 4° C", rain: "60% rain", wind: "25 km/h" })
expect Plan.cell(Gate.plan_forecast, Imperial, "2026-11-13") == Shown({ sky: Ok(Storm), temp: "10° / -5° F", rain: "100% rain", wind: "75 mph" })
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-13") == Shown({ sky: Ok(Storm), temp: "-12° / -20° C", rain: "100% rain", wind: "120 km/h" })
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-15") == Shown({ sky: Err(NoIcon), temp: "12° / 4° C", rain: "", wind: "25 km/h" })
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-16") == Shown({ sky: Ok(Snow), temp: "12° / 4° C", rain: "60% rain", wind: "" })

# every day the forecast does not cover says why in words
expect Plan.cell(Gate.plan_forecast, Metric, "2026-11-17") == Absent("beyond the forecast")
expect Plan.cell({ ..Gate.plan_forecast, place_known: Bool.False }, Metric, "2026-11-13") == Absent("no weather place set")
expect Plan.cell({ ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True }, Metric, "2026-11-12") == Absent("no forecast fetched yet")
expect Plan.cell({ ..Db.no_forecast, today: "2026-11-12", place_known: Bool.True, last_error: "timeout after 10 s" }, Metric, "2026-11-12") == Absent("could not fetch the forecast")
expect Plan.cell({ ..Gate.plan_forecast, matches_config: Bool.False }, Metric, "2026-11-13") == Absent("forecast is for another place")
expect Plan.cell({ ..Gate.plan_forecast, days: List.drop_first(Gate.plan_forecast.days, 1), first: "2026-11-13" }, Metric, "2026-11-12") == Absent("before the forecast starts")
expect Plan.cell({ ..Gate.plan_forecast, days: List.drop_at(Gate.plan_forecast.days, 2) }, Metric, "2026-11-14") == Absent("no forecast stored for this day")
expect Plan.cell({ ..Gate.plan_forecast, days: [], days_stored: 0 }, Metric, "2026-11-13") == Absent("no forecast stored for this day")
expect Plan.cell({ ..Gate.plan_forecast, days: [{ date: "2026-11-13", day: { ..Gate.plan_forecast_day, temp_known: Bool.False, rain_chance_known: Bool.False, wind_known: Bool.False, code_known: Bool.False } }] }, Metric, "2026-11-13") == Absent("no forecast values for this day")

# a forecast the window could not read says so on every day from today on,
# even before it knows today, and a day gone by stays blank
expect Plan.cell({ ..Gate.plan_forecast, readable: Bool.False }, Metric, "2026-11-13") == Absent("could not read the forecast - run stride sync")
expect Plan.cell({ ..Db.no_forecast, readable: Bool.False }, Metric, "2026-11-13") == Absent("could not read the forecast - run stride sync")
expect Plan.cell({ ..Gate.plan_forecast, readable: Bool.False }, Metric, "2026-11-11") == Blank

# A reason that holds for every day (no place set, a forecast fetched for
# another place, a forecast that could not be read) is said once, in
# today's card: with the ladder at today, no row carries a block and the
# words are placed once, in both faces at every size. A reason a day has
# of its own still shows on that day's row.
expect {
	at_today = |m| Plan.at_row(m, List.count_if(m.plan, |p| p.past))
	pick = |tag| List.keep_if(Gate.plan_models, |e| Str.contains(e.name, tag))
	once = |e, words|
		List.all(
			[Gate.measure, Gate.builtin_measure],
			|face| {
				m = at_today(e.model)
				List.is_empty(Plan.wx_rows(m, (Plan.shown_rows(m)).rows))
					and List.count_if(Plan.scene(m, face), |p| Ok(p.item.text) == (List.first(Plan.block_lines(Absent(words)))).map_ok(|l| l.text)) == 1
			},
		)
	place = pick("no weather place set")
	other = pick("for another place")
	unread = pick("could not be read")
	own = pick("could not be fetched")
	List.len(place) > 0
		and List.all(place, |e| once(e, "no weather place set"))
		and List.all(other, |e| once(e, "forecast is for another place"))
		and List.all(unread, |e| List.is_empty(Plan.wx_rows(e.model, (Plan.shown_rows(e.model)).rows)) and Plan.weather_focus(e.model) == "could not read the forecast - run stride sync")
		and List.all(own, |e| List.len(Plan.wx_rows(at_today(e.model), (Plan.shown_rows(at_today(e.model))).rows)) > 0)
}

# the focus row names what today's card shows: the sky in a word and the
# parts as drawn, or the words of a day without a forecast
expect {
	m = { ..Gate.athlete_model(Gate.first_athlete, { w: 1280.0, h: 800.0 }), view: 4, plan: Gate.plan_rows(Gate.first_athlete), plan_wx: Gate.plan_forecast }
	Plan.weather_focus(m) == "rain, 12° / 4° C, 60% rain, 25 km/h"
		and Plan.weather_focus({ ..m, plan_wx: { ..Gate.plan_forecast, readable: Bool.False } }) == "could not read the forecast - run stride sync"
		and Plan.weather_focus({ ..m, plan_wx: { ..Gate.plan_forecast, place_known: Bool.False } }) == "no weather place set"
		and Plan.weather_focus({ ..m, plan_wx: Db.no_forecast }) == ""
}

# Today's card carries today's weather block on its head line, its icon
# inside the card and its fetch time under it while the forecast is over a
# day old; on the ladder each day from today on carries its block on its
# first row alone, past days none; in both faces at every size. The degree
# signs and middle dots are spaces in the placed text, drawn as marks.
expect List.all(
	List.keep_if(Gate.plan_models, |e| Str.contains(e.name, "scrolled to today")),
	|e| {
		card = Plan.card_box(e.model.win.w, (Plan.today_card(e.model)).h)
		shown = Plan.whole_rows(e.model)
		skies = Plan.sky_marks(e.model, shown)
		ahead = List.fold(shown, [], |acc, r| if (r.p.past or List.contains(acc, r.p.day)) acc else List.append(acc, r.p.day))
		reads = |measure| {
			placed = Plan.scene(e.model, measure)
			in_card = List.map(List.keep_if(placed, |p| Labels.inside(p.box, card) and p.box.x >= Plan.wx_x(e.model)), |p| p.item.text)
			in_card == ["12  / 4  C", "60% rain   25 km/h", "forecast from 11-10 09:14"] or in_card == ["54  / 39  F", "60% rain   16 mph", "forecast from 11-10 09:14"]
		}
		List.any(skies, |m| m.key == "today's weather icon" and m.sky == Rain and Labels.inside(m.box, card))
			and List.len(ahead) > 0
			and List.map(Plan.wx_rows(e.model, shown), |w| w.day) == ahead
			and List.all(ahead, |d| List.any(skies, |m| m.key == "the ${d} weather icon") or d == "2026-11-15" or d == "2026-11-17" or d == "2026-11-18")
			and reads(Gate.measure)
			and reads(Gate.builtin_measure)
	},
)

# The prescription never reaches the weather block: in both faces at every
# size, every line of a row from today on ends short of the block's left
# edge, and a day gone by, which has no block, runs no further than the
# status column.
expect List.all(
	Gate.plan_models,
	|e| {
		m = e.model
		ends = |measure, r| List.fold(Plan.row_lines(r.p, r.cols), 0.0, |acc, ln| acc.max(Plan.text_at(m.win.w) + measure(ln, 12.0, Data)))
		fits = |measure| List.all(Plan.whole_rows(m), |r| ends(measure, r) <= (if (r.p.past) Plan.status_x(m) else Plan.wx_x(m)) - 8.0)
		fits(Gate.measure) and fits(Gate.builtin_measure)
	},
)

# A sign's mark sits in the middle of the space it stands in: the space
# starts after its prefix and the text's glyph spacing, which a measure of
# the prefix with the space after it reads, in both faces, and at the
# line's left edge for a sign that opens the line.
expect {
	l = { text: "12° / 4°", dx: 0.0, dy: 0.0, size: 12.0, color: Theme.ink }
	mid = |measure, g| measure(Str.concat(g.prefix, " "), 12.0, Data) - measure(" ", 12.0, Data) / 2.0
	ok = |measure| List.all(Plan.glyphs_of(l.text), |g| (Plan.glyph_x(measure, l, g) - mid(measure, g)).abs() < 0.01)
	ok(Gate.measure) and ok(Gate.builtin_measure) and (Plan.glyph_x(Gate.measure, l, { prefix: "", kind: Dot }) - Gate.measure(" ", 12.0, Data) / 2.0).abs() < 0.01
}

# Every weather block on the plan tab shares one x: with the ladder resting
# on today, today's card and today's row show the same day's block, and in
# both faces at every size the card's icon, its high and low and its muted
# line sit at the same x as the row's. Each block's first line tops its
# own first text line: the card's the head's, the row's the day's.
expect List.all(
	List.keep_if(Gate.plan_models, |e| Str.contains(e.name, "scrolled to today")),
	|e| {
		m = e.model
		icons = Plan.sky_marks(m, Plan.whole_rows(m))
		card_icon = List.keep_if(icons, |i| i.key == "today's weather icon")
		row_icon = List.keep_if(icons, |i| i.key == "the ${m.plan_wx.today} weather icon")
		same_icon = List.all(card_icon, |c| List.all(row_icon, |r| (c.box.x - r.box.x).abs() < 0.01)) and !(List.is_empty(card_icon)) and !(List.is_empty(row_icon))
		aligned = |measure| {
			placed = Plan.scene(m, measure)
			lines = List.map(Plan.card_lines(m), |l| Plan.stand_in(l.text))
			List.all(
				lines,
				|t| {
					xs = List.map(List.keep_if(placed, |p| p.item.text == t), |p| p.box.x)
					List.len(xs) >= 1 and List.all(xs, |x| List.all(xs, |y| (x - y).abs() < 0.01))
				},
			)
		}
		today_row = List.take_first(List.keep_if(Plan.whole_rows(m), |r| r.p.day == m.plan_wx.today), 1)
		tops = |measure| {
			placed = Plan.scene(m, measure)
			temp = Plan.stand_in((List.first(Plan.card_lines(m))).map_ok(|l| l.text) ?? "")
			ys = List.map(List.keep_if(placed, |p| p.item.text == temp), |p| p.box.y)
			head = List.keep_if(placed, |p| p.item.text == (Plan.today_card(m)).head)
			days = List.keep_if(placed, |p| List.any(today_row, |r| r.p.day == p.item.text and (p.box.y - r.top).abs() < 0.01))
			List.len(head) == 1
				and List.len(days) == 1
				and List.all(head, |h| List.any(ys, |y| (y - h.box.y).abs() < 0.01))
				and List.all(days, |d| List.any(ys, |y| (y - d.box.y).abs() < 0.01))
		}
		same_icon and aligned(Gate.measure) and aligned(Gate.builtin_measure) and tops(Gate.measure) and tops(Gate.builtin_measure)
	},
)

# The board's key rows sit in their own band over the plot, and the
# families' fitness on the legend's row above it: in both faces on every
# board that plots, the projection's key, the forecast check and the
# families' fitness end above the plot's top, and no fitness, fatigue or
# form point the plot draws falls inside any of their text; boards with
# the key, the check and the families' line are among them.
expect {
	ok = |models, measure|
		List.all(
			List.keep_if(models, |f| Board.plotted(f.model)),
			|f| {
				g = Board.geom(f.model)
				keys = List.join([List.map(List.keep_if(f.model.proj_keys, |k| k.r == f.model.range), |k| k.t.s), List.map(f.model.proj_check, |t| t.s), [Board.fam_line(f.model, measure)]])
				placed = List.keep_if(Board.scene(f.model, measure), |p| List.contains(keys, p.item.text))
				pts = List.join(List.map_with_index(g.data, |pt, i| List.map([0.U8, 1, 2], |s| { x: Board.x_at(g, i), y: Board.y_at(g, Board.value_of(pt, s)) })))
				List.all(placed, |p| p.box.y + p.box.h <= g.top + 0.5 and !(List.any(pts, |q| q.x >= p.box.x and q.x <= p.box.x + p.box.w and q.y >= p.box.y and q.y <= p.box.y + p.box.h)))
			},
		)
	ok(Gate.board_models, Gate.measure) and ok(Gate.board_models_in(Gate.builtin_font), Gate.builtin_measure)
		and List.any(Gate.board_models, |f| Board.key_rows(f.model) >= 2 and !(List.is_empty(f.model.proj_check)) and !(List.is_empty(Board.range_fams(f.model))))
}

# On the power view, in both faces at every size: both windows' lines and
# the labelled points lie inside the plot, the durations run left to right
# and each stands under its rung, the threshold's level lies inside the
# plot, every value label carries its unit, the table's cells sit
# right-aligned on the columns every row shares, and the table's notes end
# inside their card.
expect {
	models = List.keep_if(List.join([Gate.curve_models, Gate.long_models, Gate.story_models]), |f| Curve.has_records(f.model))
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
	ok(Gate.measure) and ok(Gate.builtin_measure)
}

# On the career view no strip label shares the rail's column: in both
# faces at every size, every label on the strip's row starts a gap past
# the column the rail and its "level" end in.
expect {
	ok = |measure|
		List.all(
			Gate.career_models,
			|f| {
				row = Career.comp_y(f.model.win.h)
				labels = List.keep_if(Career.scene(f.model, measure), |p| p.item.size == 10.0 and (p.box.y - (row + 15.0)).abs() < 2.0)
				List.all(labels, |p| p.box.x >= Chrome.gauge_col_w + Chrome.gauge_gap - 0.01)
			},
		)
	ok(Gate.measure) and ok(Gate.builtin_measure) and List.any(Gate.career_models, |f| List.any(Career.scene(f.model, Gate.measure), |p| p.item.size == 10.0 and (p.box.y - (Career.comp_y(f.model.win.h) + 15.0)).abs() < 2.0))
}

# On the career view the composition strip spans the plots' width and
# every sport's name sits in one row under it: in both faces, at every
# size and on every page, mid-sweep as well as settled, Gate.strip_lined
# holds, and some page names its strip.
expect {
	sweep = |m| { ..m, view_anim: 1, tick: 21 }
	models = List.join(List.map(Gate.career_models, |f| [f.model, sweep(f.model)]))
	List.all(models, |m| Gate.strip_lined(m, Gate.measure) and Gate.strip_lined(m, Gate.builtin_measure))
		and List.any(Gate.career_models, |f| !(List.is_empty(Gate.strip_band(f.model, Gate.measure))))
}

# The heat grid shows the whole period and uses the view: at every size it
# draws a column for every week the period touches, up to a year, the
# period's first day among its cells unless a year's columns shed it, in
# two stacked bands inside the calendar card's padding, its square cells
# as large as the tighter of the width and the height allows, up to their
# cap; each band's month ticks name months in words, the upper band's
# first with its year; and with any day on record the card's last row
# carries the load key, "less" to "more", whose swatches no text covers.
expect List.all(
	List.keep_if(Gate.heat_models, |e| !(List.is_empty(e.model.heat))),
	|e| {
		lay = Heat.layout(e.model)
		bottom = Heat.grid_bottom(lay.sz, lay.cells)
		right = List.fold(lay.cells, 0.0, |a, c| a.max(c.x + lay.sz.cell))
		begun_mid_week = List.any(List.take_first(e.model.heat, 1), |h| h.dow != 1)
		touched = List.count_if(e.model.heat, |h| h.dow == 1) + (if (begun_mid_week) 1 else 0)
		first_drawn = touched > Heat.max_weeks or List.map(List.take_first(lay.cells, 1), |c| c.h.day) == List.map(List.take_first(e.model.heat, 1), |h| h.day)
		all_weeks = lay.cols == U64.min(touched, Heat.max_weeks) and first_drawn and right <= e.model.win.w - Heat.right_margin + 0.01
		fills = all_weeks and (lay.sz.cell >= Heat.max_cell - 0.01 or bottom >= e.model.win.h - Heat.under_grid - lay.sz.step or right >= e.model.win.w - Heat.right_margin - lay.sz.step)
		owned = Heat.owned(e.model, Gate.measure)
		keys = List.map(owned, |o| o.key)
		placed = Heat.scene(e.model, Gate.measure)
		tick_row = |b| List.keep_if(placed, |p| (p.box.y - (Heat.band_top(lay.sz, b) - 16.0)).abs() < 1.0)
		ticks = List.concat(tick_row(0), tick_row(1))
		named = List.all(ticks, |p| List.any(Heat.month_names, |n| Str.starts_with(p.item.text, n)))
		first_year = match List.first(tick_row(0)) {
			Ok(t) => Str.count_utf8_bytes(t.item.text) == 8
			Err(_) => Bool.True
		}
		fills and named and first_year and List.contains(keys, "'less'") and List.contains(keys, "'more'") and List.any(Heat.marks(e.model), |m| m.key == "the load key")
	},
)

# The heat grid names each month once, in both faces at every size: no two
# ticks in a row, across both bands, name the same month, so a month the
# bands split is named over its first Monday alone, and a history begun in
# the days before a month's first Monday names that month there and not
# over its first column too.
expect List.all(
	List.keep_if(Gate.heat_models, |e| !(List.is_empty(e.model.heat))),
	|e| {
		lay = Heat.layout(e.model)
		once = |measure| {
			ticks = List.join(List.map(Heat.bands_of(lay.cells), |b| Heat.month_ticks(List.keep_if(lay.cells, |c| c.band == b), measure, b == 0)))
			names = List.map(ticks, |t| Str.from_utf8_lossy(List.take_first(Str.to_utf8(t.label), 3)))
			!(List.is_empty(names)) and List.all(List.map2(List.drop_last(names, 1), List.drop_first(names, 1), |a, b| a != b), |d| d)
		}
		once(Gate.measure) and once(Gate.builtin_measure)
	},
)

# A year draws in two bands, its block centred in the panel's content
# width, and a hover reads the day of the cell under the pointer in either:
# over every cell of the lower band the card names that cell's day, the
# grids moved right of the left edge to centre included.
expect {
	years = List.keep_if(Gate.heat_models, |e| List.any((Heat.layout(e.model)).cells, |c| c.band == 1))
	centred = |e| {
		lay = Heat.layout(e.model)
		band_w = U64.to_f32(Heat.band_cols(lay.cols)) * lay.sz.step - lay.sz.gap
		left = lay.x0 - Heat.grid_x
		right = e.model.win.w - Heat.right_margin - (lay.x0 + band_w)
		(left - right).abs() < 0.5 or (lay.x0 - Heat.grid_x).abs() < 0.01
	}
	!(List.is_empty(years))
		and List.all(years, centred)
		and List.any(years, |e| (Heat.layout(e.model)).x0 > Heat.grid_x + 1.0)
		and List.all(
			years,
			|e| List.all(
				List.keep_if((Heat.layout(e.model)).cells, |c| c.band == 1),
				|c| match Heat.tip({ ..e.model, mouse_x: c.x + 1.0, mouse_y: c.y + 1.0 }, Gate.measure) {
					Ok(t) => List.any(Labels.place(t.lines, { boxes: [], segs: [] }), |p| Str.starts_with(p.item.text, c.h.day))
					Err(_) => Bool.False
				},
			),
		)
}

# The data table's numbers line up: in both faces at every size, every
# fitness, fatigue, form and load cell and its header end at their
# column's right edge, so the digits and decimal points stack. Its page
# fills the height down to its card's inner foot: no older row would fit
# under the rows it shows.
expect {
	ok = |measure|
		List.all(
			Gate.table_models,
			|e| {
				m = e.model
				placed = Table.scene(m, measure)
				aligned = List.all(
					[1, 2, 3, 4],
					|j| {
						left = ((List.get(Table.col_x, j)) ?? 0.0) - 1.0
						right = left + 1.0 + Table.num_w
						cells = List.keep_if(placed, |p| p.box.y >= Table.rows_top - 30.0 and p.box.x >= left and p.box.x + p.box.w <= right + 0.5 and p.box.x + p.box.w >= right - 30.0)
						shown = left + 1.0 < Table.table_edge(m.win.w, m.detail_day) - 60.0
						!(shown) or (!(List.is_empty(cells)) and List.all(cells, |p| (p.box.x + p.box.w - right).abs() < 0.6))
					},
				)
				page = Table.page_for(m, m.cursor)
				used = List.fold(page.rows, 0.0, |a, r| a + r.h)
				older = match List.first(page.rows) {
					Ok(r) if r.i > 0 => Table.row_h_at(m.day_notes, (List.get(m.days, r.i - 1)) ?? "", m.win.w)
					_ => 0.0
				}
				fills = older == 0.0 or used + older > Table.rows_avail(m.win.h)
				aligned and fills and (Table.rows_avail(m.win.h) - ((Marks.room(Table.card_box(m.win.w, m.win.h, m.detail_day))).y + (Marks.room(Table.card_box(m.win.w, m.win.h, m.detail_day))).h - Table.rows_top)).abs() < 0.01
			},
		)
	ok(Gate.measure) and ok(Gate.builtin_measure)
}

# The lifts list fills the view's height: in both faces at every size its
# room runs down to the `more below` line over the hint row, and when the
# lifts outrun it the rows it shows leave no room for the next one.
expect {
	ok = |measure|
		List.all(
			Gate.lifts_models,
			|f| {
				m = f.model
				room = Strength.lift_room(m.win.h)
				s = Strength.shown_lifts(m, measure)
				hs = List.map((Strength.layout(measure, m.strength.lifts, m.win.w)).lines, |ls| Strength.row_height(List.len(ls)))
				used = List.fold(List.take_first(List.drop_first(hs, s.off), s.n_shown), 0.0, |a, h| a + h)
				next = (List.get(hs, s.off + s.n_shown)) ?? 0.0
				(Strength.lift_top + room - (m.win.h - Strength.lift_foot)).abs() < 0.01 and (next == 0.0 or used + next > room)
			},
		)
	ok(Gate.measure) and ok(Gate.builtin_measure)
}

# The lifts list's card holds its rows: a list that shows every row ends
# card_pad under its last one, and one that hides rows under it runs to
# the `more below` line and card_pad past it.
expect List.all(
	Gate.lifts_models,
	|f| {
		m = f.model
		s = Strength.shown_lifts(m, Gate.measure)
		lb = Strength.list_box(m, Gate.measure)
		hidden = Scroll.hidden(s.off, s.n_shown, List.len(m.strength.lifts))
		last = List.fold(s.rows, Strength.lift_top + Strength.row_h, |a, r| F32.max(a, r.y + Strength.row_height(List.len(r.lines))))
		want = if (hidden.below > 0) s.at.bottom + Strength.hint_h + Theme.card_pad else last + Theme.card_pad
		Strength.bare(m) or (lb.y + lb.h - want).abs() < 0.01
	},
)

# The trace's unit sits on its value axis's top tick: in both faces,
# wherever a trace has value ticks, the top tick names the unit spaced
# after its value and is placed left of the plot, no other tick names it,
# and no label names the unit on its own. The fixtures hold a pace trace.
expect {
	ok = |measure|
		List.all(
			List.keep_if(Gate.trace_models, |f| !(List.is_empty(f.model.trace))),
			|f| {
				g = Trace.geom(f.model, measure)
				placed = Trace.scene(f.model, measure)
				ticks = Trace.y_ticks(f.model, g)
				word = Trace.unit_word(f.model.trace_unit)
				top = (List.last(ticks) ?? { v: 0.0, y: 0.0, label: "" }).label
				left = g.left
				List.is_empty(ticks)
					or (Str.ends_with(top, " ${word}")
						and List.len(List.keep_if(placed, |p| p.item.text == top and p.box.x + p.box.w <= left)) == 1
						and List.all(List.drop_last(ticks, 1), |t| !(Str.contains(t.label, word)))
						and !(List.any(placed, |p| p.item.text == f.model.trace_unit or p.item.text == word)))
			},
		)
	ok(Gate.measure) and ok(Gate.builtin_measure)
		and List.any(Gate.trace_models, |f| Trace.pace_axis(f.model.trace_unit) and !(List.is_empty(f.model.trace)))
}

# The zones chart's 80/20 line never crosses a bar's body: at every size,
# no tick or dash of it shares any area with a bar it is drawn over, while
# a tick meets each bar with polarized time on both sides.
expect List.all(
	List.keep_if(Gate.weeks_models(6), |e| !(List.is_empty(e.model.zone_weeks))),
	|e| {
		bs = List.keep_if(Zones.bars(e.model, Gate.measure), |b| Zones.split_s(b.w) > 0)
		p = Marks.ref_parts(Zones.line_y(Zones.layout(e.model, Gate.measure)), Weeks.plot_left, Weeks.plot_right(e.model.win.w), List.map(bs, |b| { x0: b.box.x, x1: b.box.x + b.box.w }))
		clear = List.all(List.concat(p.ticks, p.dashes), |r| List.all(bs, |b| !(Labels.intersects(r, b.box))))
		clear and List.len(p.ticks) == 2 * List.len(bs)
	},
)

# The map's overlays sit on chips no place name enters: in both faces, the
# corner's chip and the key's chip lie inside the map and share no area
# with any place name the view draws, the clock and the key's words lie
# on their chips, and heat and playback draw their keys over routes,
# "less" to "more" and "slower" to "faster", beside the corner's chip when
# the corner holds one, and none over a map with no route.
expect {
	ok = |measure|
		List.all(
			Gate.map_models,
			|e| {
				m = e.model
				r = Map.rect(m.win)
				chips = Map.overlay_chips(m, measure)
				names = MapNames.owned(Map.names(m, Map.cam(m), measure))
				placed = Map.scene(m, measure)
				key_words = List.keep_if(placed, |p| List.contains(["less", "more", "slower", "faster"], p.item.text))
				words = List.concat(key_words, List.keep_if(placed, |p| Str.ends_with(p.item.text, "into each session")))
				inside = List.all(chips, |c| Labels.inside(c, r) and List.contains(Map.held(m, measure), c))
				clear = List.all(chips, |c| List.all(names, |n| !(Labels.intersects(c, n.box))))
				held = List.all(words, |w| List.any(chips, |c| Labels.inside(w.box, c)))
				corner = match Map.corner_chip(m, measure) {
					Ok(_) => 1
					Err(_) => 0
				}
				pair = if (List.is_empty(m.map.routes)) [] else if (m.view == 11) ["less", "more"] else if (m.view == 12) ["slower", "faster"] else []
				keyed = List.map(key_words, |w| w.item.text) == pair and List.len(chips) == U64.min(List.len(pair), 1) + corner
				inside and clear and held and keyed
			},
		)
	ok(Gate.measure) and ok(Gate.builtin_measure) and List.any(Gate.map_models, |e| e.model.view == 11) and List.any(Gate.map_models, |e| e.model.view == 12)
}

# The corner's chip is sized to the text it backs: in the map, in heat
# and in playback, in both faces, a note longer than the playback clock
# lies inside the chip drawn in the map's top-left corner, and the chip
# is no wider than the note and its padding.
expect {
	long = "could not read the routes: the database is held by another program"
	ok = |measure|
		List.all(
			List.keep_if(Gate.map_models, |e| e.model.view == 10 and !(List.is_empty(e.model.map.routes))),
			|e| List.all(
				[10, 11, 12],
				|v| {
					m = { ..e.model, view: v, map: { ..e.model.map, err: long } }
					clock_w = match Map.corner_text({ ..e.model, view: 12, map_cache_err: "" }) {
						Ok(it) => Scene.width(measure, it)
						Err(_) => 0.0
					}
					notes = List.keep_if(Map.scene(m, measure), |p| p.item.text == long)
					match Map.corner_chip(m, measure) {
						Ok(c) =>
							List.len(notes) == 1
								and List.contains(Map.overlay_chips(m, measure), c)
								and List.all(notes, |n| n.box.w > clock_w + 1.0 and Labels.inside(n.box, c) and c.w <= n.box.w + 2.0 * Map.chip_pad + 0.01)
						Err(_) => Bool.False
					}
				},
			),
		)
	ok(Gate.measure) and ok(Gate.builtin_measure)
}

# a line's degree signs and middle dots: each is a space in the placed
# text, found with the text before it, so its mark sits in that space
expect Plan.stand_in("12° / 4°") == "12  / 4 " and Plan.stand_in("60% rain · 25 km/h") == "60% rain   25 km/h"
# The high and low name their scale once: a degree mark after each number
# and the scale's letter one space after the last mark, C under metric and
# F under imperial, on the rows' blocks and today's card alike.
expect {
	pieces = |units, date|
		match Plan.cell(Gate.plan_forecast, units, date) {
			Shown(s) => { placed: Plan.stand_in(s.temp), glyphs: Plan.glyphs_of(s.temp) }
			_ => { placed: "", glyphs: [] }
		}
	metric = pieces(Metric, "2026-11-12")
	imperial = pieces(Imperial, "2026-11-13")
	last_then = |p, letter| match List.last(p.glyphs) {
		Ok(g) => Str.concat(g.prefix, "  ${letter}") == p.placed
		Err(_) => Bool.False
	}
	m = { ..Gate.athlete_model(Gate.first_athlete, { w: 1280.0, h: 800.0 }), view: 4, plan: Gate.plan_rows(Gate.first_athlete), plan_wx: Gate.plan_forecast }
	card = List.map(Plan.card_lines(m), |l| l.text)
	metric.placed == "12  / 4  C"
		and metric.glyphs == [{ prefix: "12", kind: Degree }, { prefix: "12  / 4", kind: Degree }]
		and last_then(metric, "C")
		and imperial.placed == "10  / -5  F"
		and imperial.glyphs == [{ prefix: "10", kind: Degree }, { prefix: "10  / -5", kind: Degree }]
		and last_then(imperial, "F")
		and List.contains(card, "12° / 4° C")
}
expect Plan.glyphs_of("12° / 4°") == [{ prefix: "12", kind: Degree }, { prefix: "12  / 4", kind: Degree }] and Plan.glyphs_of("60% rain · 25 km/h") == [{ prefix: "60% rain ", kind: Dot }] and Plan.glyphs_of("no forecast") == []

# The ladder fills the window's height: its room runs from under today's
# card to the `more below` line over the load strip at every size, and
# when the rows outrun it the rows it shows reach its bottom edge, the
# last cut there rather than leaving the room empty.
expect List.all(
	Gate.plan_models,
	|e| {
		l = Plan.ladder(e.model)
		s = Plan.shown_rows(e.model)
		reach = List.fold(s.rows, 0.0, |acc, r| acc.max(r.top + r.h))
		(l.top + l.room - (e.model.win.h - Plan.list_foot)).abs() < 0.01
			and (Scroll.px_last(l.heights, l.room) <= 0.0 or reach >= l.top + l.room - 0.01)
			and List.all(s.rows, |r| r.top < l.top + l.room and r.top + r.h > l.top)
	},
)

# every row is clipped to the list: the clip holds the room and the row
# highlight's lead above it, and ends where the room does, over the hints
# and the load strip
expect List.all(
	Gate.plan_models,
	|e| {
		s = Plan.shown_rows(e.model)
		(s.clip.y - (s.at.top - 4.0)).abs() < 0.01 and (s.clip.y + s.clip.h - s.at.bottom).abs() < 0.01 and s.clip.y + s.clip.h <= e.model.win.h - Plan.list_foot + 0.01
	},
)

# a ladder a few pixels into its rows draws the row the offset cuts at the
# top, and the gate judges only the rows shown whole
expect {
	e = (List.first(List.keep_if(Gate.plan_models, |x| Str.contains(x.name, "week at")))) ?? { name: "", model: Gate.empty_model({ w: 1280.0, h: 800.0 }) }
	m = { ..e.model, week_off: 9.0 }
	s = Plan.shown_rows(m)
	match List.first(s.rows) {
		Ok(r) => !(r.whole) and r.top < s.at.top and List.len(Plan.whole_rows(m)) < List.len(s.rows)
		Err(_) => Bool.False
	}
}

# the coach corner draws nothing until a directive exists, the directive
# once one does, and says so when the bus cannot be read
expect {
	m = { ..Gate.empty_model({ w: 1280.0, h: 800.0 }), view: 4 }
	coach = |note| List.keep_if(List.map(Plan.owned({ ..m, bus_note: note }, Gate.measure), |t| t.key), |k| Str.starts_with(k, "'coach:"))
	coach(NoDirective) == [] and coach(Note("11-12 08:14  ->  plan / 30d")) == ["'coach: 11-12 08:14  ->  plan / 30d'"] and coach(Unreadable) == ["'coach: last request unreadable'"]
}

# a notch moves the plan's pixel ladder by one lift row's height, the
# step the lifts list moves a row at a time, so both lists read the wheel
# alike
expect Theme.scroll_step == Strength.row_h

# the glyph rule: a character the window loads no page for, as a CJK
# ideograph or an emoji, in a placed text fails; printable ASCII and the
# characters it loads, the degree sign, the middle dot and accented
# letters among them, pass
expect {
	at = |key| { key, box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }
	Labels.glyphs([at("'中文'")]) != [] and Labels.glyphs([at("'ride 🚴'")]) != []
		and Labels.glyphs([at("'12° / 4°'"), at("'60% rain · 25 km/h'"), at("'Café ride – 1–10 → ✓'"), at("'12  / 4 '")]) == []
}

# the wording rule: "tss" as a word fails in any case and beside any
# punctuation; a word holding those letters, and the word load, pass
expect Gate.names_tss("74 tss this week") and Gate.names_tss("'85 TSS'") and Gate.names_tss("load (Tss)") and Gate.names_tss("tss")
expect !(Gate.names_tss("74 load this week")) and !(Gate.names_tss("rtss 40")) and !(Gate.names_tss("stress")) and !(Gate.names_tss("tssb"))
expect Gate.wording([{ key: "'62 min  85 tss'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == ["'62 min  85 tss' names a load TSS; the window says load"]
# ...and an internal term fails it beside its plain word, while the gloss
# that shows an acronym's meaning passes
expect Gate.wording([{ key: "'CTL 46.0'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == ["'CTL 46.0' uses the internal term ctl"]
expect Gate.wording([{ key: "'fitness (CTL) 46.0'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == []

# the source guard: no string literal in a module that writes the window's
# words uses an internal term bare, so a string no fixture reaches is held
# to the rule too; every module of src/viz but this gate is read
expect List.join(List.map(Gate.sources, |f| Words.findings(f.name, f.src))) == []
expect List.len(Gate.sources) == 46

# The marks guard: every module that draws through Marks reaches colour,
# opacity and shape only through Theme and Marks (Marks.findings), so every
# chart in them wears the one style Marks and Theme define. The modules
# are found by their imports, and the charted views are pinned among them,
# so a view that stops importing Marks fails here rather than leaving the
# guard.
expect {
	window = List.map(Gate.sources, |f| f.name)
	marked = List.map(Gate.marked, |f| f.name)
	List.join(List.map(Gate.marked, |f| Marks.findings(f.name, f.src, window, marked))) == []
}
expect {
	marked = List.map(Gate.marked, |f| f.name)
	List.all(["Board", "Career", "Chrome", "Curve", "Days", "Heat", "Map", "Plan", "Ramp", "Scroll", "Strength", "Table", "Trace", "Weeks", "Zones"], |n| List.contains(marked, n)) and !(List.contains(marked, "main"))
}

# The choice-row guard: every module that draws through Marks draws its
# choice rows through Segmented, which is pinned among them, so none names
# a segment's width or the fill a chosen or hovered option wears; the
# views with a choice row are pinned among the importers of Segmented.
expect {
	marked = List.map(Gate.marked, |f| f.name)
	segmented = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Segmented\n")), |f| f.name)
	List.contains(marked, "Segmented")
		and List.join(List.map(Gate.marked, |f| Segmented.findings(f.name, f.src))) == []
		and List.all(["Board", "Career", "Curve", "Days", "Map", "Weeks"], |n| List.contains(segmented, n))
}

# the map's gate, over every map fixture
expect Gate.failures(|m| Gate.judge(Map.owned(m, Gate.measure), Map.marks(m, Gate.measure)), Gate.map_models) == []

# The map's data lines draw through Chart, each a chart line: a route in
# its sport's colour, a heat pass in the counting ink, and a playback
# strip in its band's step of the speed ramp, the one labelled exception,
# a band past the ramp on its last step.
expect {
	m = ((List.first(Gate.map_models)) ?? { name: "", model: Gate.empty_model({ w: 980.0, h: 600.0 }) }).model
	c = Map.cam(m)
	role = |s|
		match s {
			Line(l) => Ok(l.role)
			_ => Err(NotLine)
		}
	routes = Map.route_series(m, c, Map.route_role)
	passes = Map.route_series(m, c, |_l| Count)
	speed = Map.speed_series(m, c)
	!(List.is_empty(routes)) and List.all(routes, |s| role(s) == Ok(Sport("Ride")))
		and List.len(passes) == List.len(routes) and List.all(passes, |s| role(s) == Ok(Count)) and Chart.color(Count) == Theme.count_c
		and !(List.is_empty(speed)) and List.all(speed, |s| role(s) == Ok(Speed(2)) or role(s) == Ok(Speed(3)))
		and List.map([0, 1, 2, 3, 4, 9], |i| Chart.color(Speed(i))) == List.append(Theme.speed_ramp, Theme.ember_c)
		and Chart.color(Sport("Ride")) == Theme.sport_color("Ride")
}

# a playback marker's polygon departs from its circle by under half a
# pixel at the largest UI scale the window takes, for the halo and for
# both heads
expect {
	k = (DisplayScale.layout(DisplayScale.adjust(DisplayScale.default_percent + 1000, Larger), { w: 99999.0, h: 99999.0 })).scale
	(Map.strays(1.0, 2, 4.0) - 4.9348).abs() < 0.001 and k >= 2.0 and List.all([Theme.head_halo_r, Theme.head_r, Theme.head_done_r], |r| Map.strays(r, Marks.disc_sides(r), k) < 0.5)
}

# the map's keys key routes, so a map with none draws neither heat's nor
# playback's; the empty map's note names why it is empty, a sentence of
# its own for each gap, and the one an indoor athlete's synced sessions
# leave never says a sync will fetch a route
expect {
	base = { ..Gate.athlete_model(Gate.first_athlete, Gate.default_size), view: 11, map: Gate.map_fixture }
	keys = |m| List.map(Map.owned(m, Gate.measure), |o| o.key)
	empty_with = |gap| keys({ ..base, view: 10, map: { ..Db.no_map, gap } })
	gaps = [NothingSynced, Owed, Unread, NoGps]
	texts = List.map(gaps, Map.no_routes_text)
	key_words = ["'less'", "'more'", "'slower'", "'faster'"]
	keyless = |m| List.all(key_words, |w| !(List.contains(keys(m), w)))
	List.contains(keys(base), "'less'") and List.contains(keys(base), "'more'")
		and keyless({ ..base, map: Db.no_map }) and keyless({ ..base, view: 12, map: Db.no_map })
		and List.all(gaps, |g| List.contains(empty_with(g), "'${Map.no_routes_text(g)}'"))
		and List.all(texts, |t| List.len(List.keep_if(texts, |u| u == t)) == 1)
		and !(Str.contains(Map.no_routes_text(NoGps), "fetches"))
}

# the weeks tab's gates: zones and load for every athlete at every size,
# with no week picked, on a picked week, with no history, and at the load
# mode's edges, in the brand faces and in the built-in face
expect Gate.failures(|m| Gate.judge(Zones.owned(m, Gate.measure), Zones.marks(m, Gate.measure)), Gate.weeks_models(6)) == []
expect Gate.failures(|m| Gate.judge(Zones.owned(m, Gate.builtin_measure), Zones.marks(m, Gate.builtin_measure)), Gate.weeks_models(6)) == []
expect Gate.failures(|m| Gate.judge(Ramp.owned(m, Gate.measure), Ramp.marks(m, Gate.measure)), Gate.weeks_models(7)) == []
expect Gate.failures(|m| Gate.judge(Ramp.owned(m, Gate.builtin_measure), Ramp.marks(m, Gate.builtin_measure)), Gate.weeks_models(7)) == []

# The box rule (docs/viz.md, "Boxes"): over every fixture of the views
# that list their boxes, no card or tile a view draws sits inside another
# or overlaps one. The check is proved on a real board: a card laid inside
# its chart's card is named.
expect Gate.failures(|m| Labels.nested(Board.boxes(m)), Gate.board_models) == []
expect Gate.failures(|m| Labels.nested(Zones.boxes(m, Gate.measure)), Gate.weeks_models(6)) == []
expect Gate.failures(|m| Labels.nested(Ramp.boxes(m, Gate.measure)), Gate.weeks_models(7)) == []
expect Gate.failures(|m| Labels.nested(Trace.boxes(m, Gate.measure)), Gate.trace_models) == []
expect Gate.failures(|m| Labels.nested(Table.boxes(m)), Gate.table_models) == []
expect Gate.failures(|m| Labels.nested(Plan.boxes(m)), Gate.plan_models) == []
expect Gate.failures(|m| Labels.nested(Heat.boxes(m)), Gate.heat_models) == []
expect Gate.failures(|m| Labels.nested(Career.boxes(m)), Gate.career_models) == []
expect Gate.failures(|m| Labels.nested(Strength.boxes(m)), Gate.lifts_models) == []
# the power view, the reference the rule is drawn from, pads its cards by
# the one padding every other card and tile takes
expect Curve.inset == Theme.card_pad
expect {
	m = Gate.board_model(Gate.athlete_model(Gate.first_athlete, Gate.default_size), Gate.first_athlete, 0, 30, 1)
	chart = Board.chart_card(m)
	stray = Marks.figure("stray", Marks.room(chart))
	Labels.nested(Board.boxes(m)) == [] and Labels.nested(List.append(Board.boxes(m), stray)) == ["the stray card sits inside the chart card"]
}

# wherever the zones chart draws, every week with polarized time is a share
# bar the plot's full height; the plot stands no taller than Zones.plot_max
# nor than a third of the load mode's band past Zones.plot_least, and at
# least 80 high at every size; the lifting week keeps its stub, and one
# 80/20 line crosses them
expect List.all(
	List.keep_if(Gate.weeks_models(6), |e| !(List.is_empty(e.model.zone_weeks))),
	|e| {
		lay = Zones.layout(e.model, Gate.measure)
		h = lay.bot - lay.top
		bs = Zones.bars(e.model, Gate.measure)
		ks = List.map(Zones.marks(e.model, Gate.measure), |m| m.key)
		h <= Zones.plot_max + 0.01 and h <= F32.max(Zones.plot_least, (Weeks.bars_bot(e.model.win.h) - Weeks.bars_top) / 3.0) + 0.01 and h >= 80.0
			and List.all(bs, |b| if (Zones.split_s(b.w) > 0) ((b.box.h - h).abs() < 0.01) else (b.box.h - 3.0).abs() < 0.01)
			and List.any(bs, |b| b.w.wk == "2026-09-21" and Zones.split_s(b.w) == 0)
			and List.count_if(ks, |k| k == "the 80/20 line") == 1
	},
)

# the zones chart says which zones classified its split on the row under
# the key, every time it draws with zones read: HR zones for every sport,
# its key naming each class's zones; with zones set and no session in the
# twelve weeks split by heart rate, that there was no heart rate and the
# split is power and pace, its key naming the classes alone; or with none
# set that the split is power and pace; and no row reads zone hours, which
# count sessions the bar leaves out
expect List.all(
	List.keep_if(Gate.weeks_models(6), |e| List.any(e.model.zone_weeks, |w| Zones.split_s(w) > 0)),
	|e| {
		texts = List.map(Zones.scene(e.model, Gate.measure), |p| p.item.text)
		shows = |prefix| List.any(texts, |t| Str.starts_with(t, prefix))
		!(shows("hr zones"))
			and (
				match e.model.hr_zones {
					Set(_) if Zones.no_hr_split(e.model.zone_basis) => shows("no heart rate in these 12 weeks - ") and List.contains(texts, "easy") and !(List.any(texts, |t| Str.contains(t, "zones 1-2"))) and !(shows("HR zones for every sport"))
					Set(_) => shows("HR zones for every sport") and List.contains(texts, "easy, zones 1-2")
					NotSet => shows("no heart-rate zones set - ") and List.contains(texts, "easy")
					Unread => !(shows("HR zones for every sport")) and !(shows("no heart-rate zones set")) and List.contains(texts, "easy")
				}
			)
	},
)

# the headline names an estimated easy/moderate boundary exactly when heart
# rate classified the split under zones built from one untested number, the
# words wrapped whole into its lines, and a fixture draws it
expect {
	headed = List.keep_if(Gate.weeks_models(6), |e| Zones.charted(e.model) and !(Str.is_empty(Zones.headline(e.model.zone_weeks))))
	est = |e| Zones.estimate_text(Zones.shown_zones(e.model))
	names = |e| Str.contains(Str.join_with((Zones.layout(e.model, Gate.measure)).head, " "), "The easy/moderate boundary is estimated for running and swimming: their zones come from an age formula, not a test.")
	List.any(headed, |e| est(e) != "") and List.all(headed, |e| names(e) == (est(e) != ""))
}

# a split is called heart-rate free only with some split and none of it by
# heart rate, and a fixture with zones set draws one
expect Zones.no_hr_split({ ..Db.no_basis, power_pace: 3 }) and !(Zones.no_hr_split({ ..Db.no_basis, hr: 1, power_pace: 3 })) and !(Zones.no_hr_split(Db.no_basis))
expect List.any(
	Gate.weeks_models(6),
	|e| Zones.no_hr_split(e.model.zone_basis)
		and List.any(e.model.zone_weeks, |w| Zones.split_s(w) > 0)
		and (
			match e.model.hr_zones {
				Set(_) => Bool.True
				_ => Bool.False
			}
		),
)

# The load mode reads every week the same way under its bar, its date and
# then its figure, except that a week before the athlete's history that
# held no session has its date alone, nothing having been measured; and
# puts "so far" over the running week alone: over its chip on a gain, and
# over the bar's top at the line on a loss. The zones mode reads every
# week on three rows, each named once in the gutter: its date, its hours
# and its easy share, each centred under its bar; the running week's hours
# carry "so far", or, where its slot has no room for them, the words stand
# over its bar, and no other week says so.
expect List.all(
	List.keep_if(Gate.weeks_models(6), |e| List.any(e.model.zone_weeks, |w| Zones.split_s(w) > 0)),
	|e| {
		lay = Zones.layout(e.model, Gate.measure)
		placed = Zones.scene(e.model, Gate.measure)
		bs = Zones.bars(e.model, Gate.measure)
		centred = |p, cx| (p.box.x + p.box.w / 2.0 - cx).abs() < 0.5
		on = |p, y| (p.box.y - y).abs() < 0.01
		one = |y, t, cx| List.count_if(placed, |p| on(p, y) and centred(p, cx) and p.item.text == t) == 1
		named = List.all(List.map2(Zones.row_names, [lay.week_y, lay.hours_y, lay.easy_y], |n, y| { n, y }), |r| List.count_if(placed, |p| p.item.text == r.n and on(p, r.y)) == 1)
		so_far = List.keep_if(placed, |p| Str.contains(p.item.text, "so far") and p.item.size == Zones.row_size and p.box.y <= lay.hours_y + 0.01)
		running = List.keep_if(bs, |b| Weeks.partial(b.w.days))
		named
			and List.all(bs, |b| one(lay.week_y, Weeks.week_label(b.w.wk), b.cx) and List.count_if(placed, |p| on(p, lay.hours_y) and centred(p, b.cx) and Str.starts_with(p.item.text, Weeks.tenths_of_hour(Zones.split_s(b.w)))) == 1 and one(lay.easy_y, Zones.easy_text(b.w), b.cx))
			and List.len(so_far) == List.len(running)
			and List.all(so_far, |p| List.any(running, |b| centred(p, b.cx)))
	},
)
expect List.all(
	List.keep_if(Gate.weeks_models(7), |e| !(List.is_empty(e.model.ramp_weeks))),
	|e| Gate.week_rows(List.keep_if(Ramp.scene(e.model, Gate.measure), |p| p.item.text != Ramp.week_row and p.item.text != Ramp.load_row), List.map(Ramp.bars(e.model), |b| { cx: b.cx, date: Weeks.week_label(b.w.wk), under: if (Ramp.down(b)) b.box.y else (Ramp.chip_box(b, Gate.measure)).y, running: b.drawn and b.running, figure: Weeks.load_text(b.w) != "" }), e.model.win.h),
)

# wherever the load chart draws, one zero line crosses it and no week's
# value touches it, and in both faces the line reads its 0 centred where
# it crosses, its one name, "holds fitness", just over the 0 or, where the
# scale's top crowds it, just under, both whole in the gutter inside the
# card's padding and clear of every bar
expect List.all(
	List.keep_if(Gate.weeks_models(7), |e| !(List.is_empty(e.model.ramp_weeks))),
	|e| {
		line = Ramp.line_box(e.model.win, Ramp.scale_of(e.model.ramp_weeks))
		ly = line.y + 1.0
		ks = List.map(Ramp.marks(e.model, Gate.measure), |m| m.key)
		in_gutter = |p| p.box.x >= (Ramp.card_room(e.model.win)).x and p.box.x + p.box.w <= Weeks.load_left - 2.0 and List.all(Ramp.drawn_bars(e.model), |b| !(Labels.intersects(p.box, b.box)))
		named = |measure| {
			placed = Ramp.scene(e.model, measure)
			names = List.keep_if(placed, |p| p.item.text == Ramp.line_label)
			zeros = List.keep_if(placed, |p| p.item.text == "0" and p.box.x + p.box.w <= Weeks.load_left)
			List.len(names) == 1
				and List.len(zeros) == 1
				and List.all(zeros, |v| in_gutter(v) and (v.box.y + v.box.h / 2.0 - ly).abs() < 1.0)
				and List.all(names, |n| in_gutter(n) and List.all(zeros, |v| (n.box.y + n.box.h <= v.box.y and n.box.y + n.box.h >= v.box.y - 6.0) or (n.box.y >= v.box.y + v.box.h and n.box.y <= v.box.y + v.box.h + 6.0)))
		}
		List.count_if(ks, |k| k == "the holds-fitness line") == 1
			and List.all(Ramp.drawn_bars(e.model), |b| !(Labels.intersects(Ramp.chip_box(b, Gate.measure), line)))
			and named(Gate.measure)
			and named(Gate.builtin_measure)
	},
)

# wherever the load chart draws on a window wide enough for the second
# reading (Weeks.tight), that tile's change and the newest week's value
# read one number: the value's text in the ink at the value size, bare at
# its bar's end, and the bar tinted in the colour the tile writes the
# change in
expect List.all(
	List.keep_if(Gate.weeks_models(7), |e| !(List.is_empty(e.model.ramp_weeks)) and Ramp.charted(e.model) and !(Weeks.tight(e.model.win.w))),
	|e| {
		placed = Ramp.scene(e.model, Gate.measure)
		last = Ramp.newest(e.model)
		second = match List.get(Ramp.tiles(e.model, Gate.measure), 1) {
			Ok(t) => [t.box]
			Err(_) => []
		}
		card = List.keep_if(placed, |p| p.item.size == Weeks.tile_value and List.any(second, |b| Labels.inside(p.box, b)))
		newest_bar = List.keep_if(List.take_last(Ramp.drawn_bars(e.model), 1), |b| b.w.wk == last.wk)
		values = List.keep_if(placed, |p| p.item.size == Theme.value_size and List.any(newest_bar, |b| (p.box.x + p.box.w / 2.0 - b.cx).abs() < 0.5))
		tints = List.map(newest_bar, |b| Ramp.verdict(Ramp.delta10(b.w)))
		List.len(card) == 1
			and List.len(values) == List.len(newest_bar)
			and List.all(card, |c| List.all(values, |k| k.item.text == c.item.text and k.item.color == Theme.ink) and c.item.text == Ramp.change_text(last) and (List.is_empty(newest_bar) or tints == [c.item.color]))
	},
)

# at the edges the weeks before history draw no bar, no chip and no load,
# their dates alone under their slots, the first week of history stands as
# its whole CTL, and the running week, down so far, is an outline under
# the line; with gains alone the line sits at the plot's foot and with
# losses alone at its head, the scale's far end labelled in the gutter
expect {
	pick = |tag| List.keep_if(Gate.weeks_models(7), |e| Str.contains(e.name, tag))
	# the plot's gutter reads the line's name, its 0 and the scale's ticks
	# alone, the far end among them
	ends_read = |e, far| {
		texts = List.map(List.keep_if(Ramp.scene(e.model, Gate.measure), |p| p.box.x + p.box.w <= Weeks.load_left and p.box.y >= Ramp.plot_top - 12.0), |p| p.item.text)
		ticks = List.map(Ramp.ticks(e.model.win, Ramp.scale_of(e.model.ramp_weeks)), |t| t.label)
		List.contains(texts, far(Ramp.scale_of(e.model.ramp_weeks))) and List.contains(texts, "0") and List.contains(texts, Ramp.line_label)
			and List.all(texts, |t| t == "0" or t == Ramp.line_label or t == Ramp.week_row or t == Ramp.load_row or List.contains(ticks, t))
	}
	List.len(pick("at its edges")) > 0
		and List.all(
			pick("at its edges"),
			|e| {
				ks = List.map(Ramp.marks(e.model, Gate.measure), |m| m.key)
				placed = Ramp.scene(e.model, Gate.measure)
				bs = Ramp.bars(e.model)
				ly = Ramp.line_y(e.model.win.h, Ramp.scale_of(e.model.ramp_weeks))
				pre = List.take_first(bs, 2)
				List.all(pre, |b| !(b.drawn) and !(List.contains(ks, "the ${b.w.wk} bar")) and !(List.contains(ks, "the ${b.w.wk} change")))
					and List.all(pre, |b| List.count_if(placed, |p| (p.box.x + p.box.w / 2.0 - b.cx).abs() < 0.5) == 1)
					and List.any(bs, |b| b.w.wk == "2026-09-07" and b.drawn and (ly - b.box.y - Ramp.unit(e.model.win.h, Ramp.scale_of(e.model.ramp_weeks)) * 11.3).abs() < 0.01)
					and List.all(List.take_last(bs, 1), |b| b.drawn and b.running and Ramp.down(b) and ((b.box.y - ly).abs() < 0.01 or (b.box.y + 1.5 - ly).abs() < 0.01))
			},
		)
		and List.len(pick("gains alone")) > 0
		and List.all(pick("gains alone"), |e| (Ramp.line_y(e.model.win.h, Ramp.scale_of(e.model.ramp_weeks)) - (Weeks.bars_bot(e.model.win.h) - Ramp.chip_room)).abs() < 0.01 and ends_read(e, |s| "+${I64.to_str(s.hi)} fitness"))
		and List.len(pick("losses alone")) > 0
		and List.all(pick("losses alone"), |e| (Ramp.line_y(e.model.win.h, Ramp.scale_of(e.model.ramp_weeks)) - (Ramp.plot_top + Ramp.chip_room)).abs() < 0.01 and ends_read(e, |s| I64.to_str(s.lo)))
}

# the lifts tab's gate: every athlete who lifts, in kilograms, and in pounds
# with the lifts list and the session card both asked to scroll, each
# clamped to what its size lets it scroll; and every athlete who does not;
# all at every size
expect Gate.failures(|m| Gate.judge(Strength.owned(m, Gate.measure), Strength.marks(m, Gate.measure)), Gate.lifts_models) == []
expect Gate.failures(|m| Gate.judge(Strength.owned(m, Gate.builtin_measure), Strength.marks(m, Gate.builtin_measure)), Gate.lifts_models) == []
# the gate above judges one-day lifts: in every lifting model, scrolled
# and not, some shown row is a lift logged on one day
expect List.all(List.keep_if(Gate.lifts_models, |f| !(List.is_empty(f.model.strength.lifts))), |f| List.any((Strength.shown_lifts(f.model, Gate.measure)).rows, |r| Strength.first_day(r.l)))

# Placing the lifts measures every lift's name, so a frame's cost grows with
# the lifts on record each time it places them. A lifts frame places them
# once: draw! takes one frame_of, frame_of one shown_lifts, and nothing on
# the frame's path calls a function that places them afresh. The window's
# update reads the list's ends only on a frame that scrolls the lifts view.
expect {
	src = Str.join_with(List.map(List.keep_if(Gate.sources, |f| f.name == "Strength"), |f| f.src), "")
	main = Str.join_with(List.map(List.keep_if(Gate.sources, |f| f.name == "main"), |f| f.src), "")
	body = |name| (List.first(Str.split_on((List.get(Str.split_on(src, "\n\t${name} = "), 1)) ?? "", "\n\n"))) ?? ""
	calls = |text, name| List.len(Str.split_on(text, "${name}(")) - 1
	path = ["draw!", "shapes_with", "scene_with", "texts", "obstacles", "key_shapes", "charts_of", "boxes_of", "cards_of", "list_box_of", "session_place_of", "session_card_of", "shown_last_of", "session_box_of"]
	afresh = ["shown_lifts", "cards", "shown_last", "session_place", "session_box", "session_card", "list_box", "boxes", "last_last", "charts", "scene", "shapes", "ends"]
	calls_afresh = |text| List.any(afresh, |n| List.any([" ", "(", "[", "\t"], |p| Str.contains(text, "${p}${n}(")))
	List.all(path, |n| body(n) != "" and !(calls_afresh(body(n))))
		and calls(body("draw!"), "frame_of") == 1
		and calls(body("frame_of"), "shown_lifts") == 1
		and calls(main, "Strength.ends") == 1
		and Str.contains(main, "if (model.view == 9 and scroll_by != 0) Strength.ends(model)")
		and !(List.any(afresh, |n| n != "ends" and Str.contains(main, "Strength.${n}(")))
}

# The weeks chart's key: beside its heading, a swatch for each part of a
# week's stack, in the part's role as the stacks draw it and drawn among
# the tab's shapes, before the part's name, in both faces at every size
# the gate judges.
expect List.all(
	List.keep_if(Gate.lifts_models, |f| !(Strength.bare(f.model))),
	|f| List.all(
		[Gate.measure, Gate.builtin_measure],
		|face| {
			key = Strength.key_rows(face, f.model.win.w, (Strength.shown_last(f.model)).weeks_top)
			marks = List.map(Strength.marks(f.model, face), |m| m.key)
			texts = List.map(Strength.scene(f.model, face), |p| p.item.text)
			drawn = Strength.shapes(f.model, face, Strength.shown_lifts(f.model, face))
			List.map(key, |k| k.name) == ["with sets", "without"]
				and List.map(key, |k| k.role) == [Strength, Compare]
				and List.all(key, |k| List.contains(marks, "the ${k.name} swatch") and List.contains(texts, k.name))
				and List.all(key, |k| List.all(Marks.swatch_bar(k.swatch.x, k.swatch.y, Chart.stressed(Chart.color(k.role), Plain)), |sh| List.contains(drawn, sh)))
		},
	),
)

# The tonnage chart draws from the second finished month: before it, the
# chart's place says so in words and no chart is drawn; from it, the
# chart draws and no words stand in for it.
expect {
	pick = |tag| List.keep_if(Gate.lifts_models, |f| Str.contains(f.name, tag))
	words = |f| List.any(Strength.scene(f.model, Gate.measure), |p| Str.starts_with(p.item.text, "no finished month") or Str.starts_with(p.item.text, "one finished month"))
	charted = |f| List.any(Strength.marks(f.model, Gate.measure), |m| Str.ends_with(m.key, " tonnage point"))
	short = List.concat(pick("in their first month"), pick("with one finished month"))
	full = pick(" lifts at ")
	List.len(short) > 0
		and List.len(full) > 0
		and List.all(short, |f| words(f) and !(charted(f)) and List.len(Strength.charts(f.model, Gate.measure)) == 3)
		and List.all(full, |f| !(words(f)) and charted(f))
}

# The tonnage chart says what it measures, at every size: under each month
# shown its name, the month in progress "so far", centred on the month's
# point, and a row below how many of its sessions have their sets logged;
# each plotted month's tonnage at its point, inside its month's slot; the
# key's words for the dot and the ring; and no line of months detached
# under the chart. It shows four months, two on a tight window, whose
# column holds no more side by side. The weeks chart's count axis names
# each of its ticks.
expect {
	m = |mo, kg, cv, tt, pt| { month: mo, kg, covered: cv, total: tt, partial: pt }
	tonnage = [m("2026-08", 14100.0, 3, 7, Bool.False), m("2026-09", 18000.0, 5, 9, Bool.False), m("2026-10", 20300.0, 6, 10, Bool.False), m("2026-11", 18200.0, 5, 9, Bool.False), m("2026-12", 2800.0, 1, 3, Bool.True)]
	List.all(
		Gate.sizes,
		|sz| {
			model = { ..Gate.athlete_model(Gate.first_athlete, sz), view: 9, strength: { ..Gate.strength_of(Metric), tonnage } }
			placed = Strength.scene(model, Gate.measure)
			texts = List.map(placed, |p| p.item.text)
			at = |t| List.keep_if(placed, |p| p.item.text == t)
			centre = |p| p.box.x + p.box.w / 2.0
			weeks_top = Strength.chart_top(model.win.w, (Strength.shown_last(model)).weeks_top)
			g = Strength.ton_geom(Gate.measure, model, weeks_top)
			slot = g.box.w / U64.to_f32(List.len(g.slots))
			bottom = g.box.y + g.box.h
			month_ok = |s, i| {
				x = Strength.slot_x(g, i)
				names = at(Strength.month_label(s))
				cover = at(Strength.coverage_label(s))
				value = at(Strength.ton_label(Metric, s.kg))
				List.any(names, |p| (centre(p) - x).abs() < 0.5 and p.box.y >= bottom)
					and List.any(cover, |p| (centre(p) - x).abs() < 0.5 and List.any(names, |n| p.box.y >= n.box.y + n.box.h))
					and List.any(value, |p| (centre(p) - x).abs() < slot / 2.0 and p.box.y + p.box.h <= bottom)
			}
			wa = Strength.weeks_axis(Gate.measure, model, weeks_top)
			List.len(g.slots) >= (if (Strength.tight(sz.w)) 2 else 4)
				and List.all(List.map_with_index(g.slots, |s, i| { s, i }), |e| month_ok(e.s, e.i))
				and List.contains(texts, "Dec so far")
				and List.contains(texts, "5/9 logged")
				and List.contains(texts, "half or more logged")
				and List.contains(texts, "under half, or so far")
				and !(List.any(texts, |t| Str.contains(t, "18.2 t,")))
				and List.map(wa.ticks, |t| t.label) == ["0", "1", "2", "3", "4"]
				and List.all(wa.ticks, |t| List.contains(texts, t.label))
		},
	)
}

# the tonnage key's swatches are the chart's own marks: a dot as a whole
# month wears and a ring as a part month wears, each before its words
expect {
	model = { ..Gate.athlete_model(Gate.first_athlete, Gate.default_size), view: 9, strength: Gate.strength_of(Metric) }
	g = Strength.ton_geom(Gate.measure, model, (Strength.shown_last(model)).weeks_top)
	key = Strength.ton_key(Gate.measure, g.box)
	series = Strength.charts(model, Gate.measure)
	pts = |w| List.keep_oks(key, |k| if (k.whole == w) Ok(k.at) else Err(Other))
	List.len(key) == 2
		and List.contains(series, Dots({ pts: pts(Bool.True), size: Changed, role: Strength }))
		and List.contains(series, Hollow({ pts: pts(Bool.False), role: Compare }))
		and List.all(key, |k| k.at.x < k.text_x)
}

# No lift name is ever cut. In both faces at every size, every shown row's
# lines rejoin into its name word for word, every line fits the name
# column, and the column is the longest name's width up to its cap. Rows
# stack by their own heights, a name on two lines growing its row by one
# line pitch, and some fixture wraps a name in each face.
expect {
	whole = |face|
		List.all(
			Gate.lifts_models,
			|f| {
				s = Strength.shown_lifts(f.model, face)
				lifts = f.model.strength.lifts
				w = Strength.name_w(face, lifts, f.model.win.w)
				longest = List.fold(lifts, 0.0, |a, l| F32.max(a, face(l.exercise, Strength.name_size, Data)))
				stacked = List.map2(List.drop_last(s.rows, 1), List.drop_first(s.rows, 1), |a, b| (b.y - a.y - Strength.row_height(List.len(a.lines))).abs() < 0.01)
				(w - F32.min(longest, Strength.name_cap_at(f.model.win.w))).abs() < 0.01
					and List.all(stacked, |ok| ok)
					and List.all(
						s.rows,
						|r| Str.join_with(r.lines, " ") == Str.join_with(List.keep_if(Str.split_on(r.l.exercise, " "), |x| x != ""), " ")
							and List.all(r.lines, |l| face(l, Strength.name_size, Data) <= w + 0.01),
					)
			},
		)
	wraps = |face| List.any(Gate.lifts_models, |f| List.any((Strength.shown_lifts(f.model, face)).rows, |r| List.len(r.lines) > 1))
	whole(Gate.measure) and whole(Gate.builtin_measure) and wraps(Gate.measure) and wraps(Gate.builtin_measure)
}

# the frame's one-pass layout wraps each shown name exactly as wrapping it
# alone in the shared column does, in both faces
expect List.all([Gate.measure, Gate.builtin_measure], |face| List.all(Gate.lifts_models, |f| List.all((Strength.shown_lifts(f.model, face)).rows, |r| r.lines == Strength.name_lines(face, r.l.exercise, Strength.name_w(face, f.model.strength.lifts, f.model.win.w)))))

# the default window at the default scale lays out at the minimum size,
# and its session card shows every exercise of a five- or six-exercise
# session unscrolled; seven scroll there, the hint under them counting the
# rest, and a full-scale window shows all twelve of a twelve-exercise one
expect {
	full = { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }
	five = Strength.shown_last(Gate.session_model(5, Gate.default_size))
	six = Strength.shown_last(Gate.session_model(6, Gate.default_size))
	seven = Strength.shown_last(Gate.session_model(7, Gate.default_size))
	roomy = Strength.shown_last(Gate.session_model(12, full))
	List.len(five.rows) == 5
		and List.len(six.rows) == 6
		and List.len(seven.rows) < 7
		and seven.hint == "${U64.to_str(7 - List.len(seven.rows))} more below"
		and List.len(roomy.rows) == 12
}

# at the default window a scrolled session card starts at its offset, at
# the card's top, and its hint counts what it cut on both sides; the rows
# it shows and the hint line under them stay card_gap above the weeks
# heading
expect {
	long = Gate.session_model(20, Gate.default_size)
	lines = Strength.last_lines(long)
	at4 = Strength.shown_last({ ..long, last_off: 4 })
	card = Strength.last_card(long.win.h, at4.total, Bool.False)
	first = (List.first(at4.rows)).ok_or({ s: "", y: 0.0 })
	at4.off == 4
		and first.s == (List.get(lines, 4)).ok_or("absent")
		and first.y == at4.at.top
		and at4.n_shown + 4 < at4.total
		and at4.hint == "4 more above, ${U64.to_str(at4.total - 4 - at4.n_shown)} more below"
		and card.top + U64.to_f32(at4.n_shown) * card.pitch + Strength.hint_h + Strength.card_gap <= at4.weeks_top
}

# an offset past the card's end clamps to its last offset, which cuts
# nothing below
expect {
	long = Gate.session_model(20, Gate.default_size)
	last = Strength.last_last(long)
	at99 = Strength.shown_last({ ..long, last_off: 99 })
	last > 0
		and at99.off == last
		and at99.hint == "${U64.to_str(last)} more above"
}

# A short lifts list gives the session's card the left column's free
# height: with three lifts at the default window the session's card stands
# card_gap under the list's card, in its column, down to the column's
# foot, every line shown and none to scroll, and the weeks card heads the
# right column. A list too long to show whole keeps the session's card at
# the right column's head.
expect {
	three = List.keep_if(Gate.lifts_models, |f| Str.ends_with(f.name, " lifts with three lifts at ${Gate.size_name(Gate.default_size)}"))
	long = List.keep_if(Gate.lifts_models, |f| Str.ends_with(f.name, " lifts at ${Gate.size_name(Gate.default_size)}") and !(Str.contains(f.name, "three")))
	!(List.is_empty(three)) and !(List.is_empty(long))
		and List.all(
			three,
			|f| {
				lb = Strength.list_box(f.model, Gate.measure)
				sb = Strength.session_box(f.model)
				sl = Strength.shown_last(f.model)
				(Strength.session_place(f.model)).left
					and sb.x == lb.x and sb.w == lb.w
					and (sb.y - (lb.y + lb.h + Theme.card_gap)).abs() < 0.01
					and (sb.y + sb.h - Strength.cards_foot(f.model.win.h)).abs() < 0.01
					and sl.n_shown == sl.total and Strength.last_last(f.model) == 0
					and sl.weeks_top == Strength.lift_top
			},
		)
		and List.all(long, |f| !((Strength.session_place(f.model)).left) and (Strength.session_box(f.model)).y == Theme.body_top)
}

# a wheel over a session card that scrolls moves the card; over a card
# with nothing to scroll, over the weeks and tonnage charts below the card,
# and over the lifts list it moves the lifts list
expect {
	long = Gate.session_model(20, Gate.default_size)
	short = Gate.session_model(4, Gate.default_size)
	sl = Strength.shown_last(long)
	rx = Strength.right_x(long.win.w)
	ton = Strength.ton_span(Strength.tight(long.win.w), long.win.h, sl.weeks_top)
	card_y = sl.at.top + 5.0
	Strength.wheels_card(long, rx + 10.0, card_y)
		and !(Strength.wheels_card(short, rx + 10.0, card_y))
		and !(Strength.wheels_card(long, rx + 10.0, Strength.bars_top(sl.weeks_top) + 10.0))
		and !(Strength.wheels_card(long, rx + 10.0, ton.top + 5.0))
		and !(Strength.wheels_card(long, 50.0, card_y))
}

# the boot splash's gate: its words at every size and dot count, slow or not
expect List.join(List.map(Gate.splash_models, |f| List.map(Gate.check_words(Scene.owned(Chrome.splash(f.model, Gate.measure, f.slow))), |e| "${f.name}: ${e}"))) == []

# the XP rail's sheet holds its lines inside its card for every athlete at
# every size
expect List.join(List.map(Gate.board_models, |f| List.map(Gate.check_words(Scene.owned(Labels.place((Hud.sheet(f.model, Gate.measure)).lines, { boxes: [], segs: [] }))), |e| "${f.name}: ${e}"))) == []

# a route an ocean from the rest leaves the map opening on the rest: every
# point of the home route lies inside the map at every size
expect List.all(
	Gate.sizes,
	|sz| {
		m = { ..Gate.empty_model(sz), view: 10, map: Gate.madrid_fixture }
		r = Map.rect(m.win)
		c = Map.cam(m)
		List.all(
			[{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }],
			|p| {
				s = Geo.to_screen(c, r, p)
				s.x >= r.x and s.x <= r.x + r.w and s.y >= r.y and s.y <= r.y + r.h
			},
		)
	},
)

# the street map's note: on its way while the view's tiles are fetched, gone
# once they draw, there-is-none once they failed with the source
# unreachable, and gone in playback
expect List.all(
	Gate.sizes,
	|sz| {
		base = { ..Gate.empty_model(sz), view: 10, map: Gate.map_fixture }
		Map.base_note(base) == Map.fetching_text
			and Map.base_note(Gate.with_tiles(base, Fetching, Known("t"))) == Map.fetching_text
			and Map.base_note(Gate.with_tiles(base, Waiting, Asking)) == Map.fetching_text
			and Map.base_note(Gate.with_tiles(base, Drawn(Mvt.empty), Known("t"))) == ""
			and Map.base_note(Gate.with_tiles(base, Failed(0), Unreachable(0))) == Map.no_base_text
			and Map.base_note(Gate.with_tiles(base, Waiting, Unreachable(0))) == Map.no_base_text
			and Map.base_note({ ..base, view: 12 }) == ""
	},
)

# a view's capture waits for its tiles: not while one is fetched, and once
# each is drawn or nothing more is coming
expect List.all(
	Gate.sizes,
	|sz| {
		base = { ..Gate.empty_model(sz), view: 10, map: Gate.map_fixture }
		!(Map.tiles_settled(base)) and !(Map.tiles_settled(Gate.with_tiles(base, Fetching, Known("t"))))
			and Map.tiles_settled(Gate.with_tiles(base, Drawn(Mvt.empty), Known("t"))) and Map.tiles_settled(Gate.with_tiles(base, Failed(0), Unreachable(0)))
			and Map.tiles_settled({ ..base, map: Db.no_map })
	},
)

# the built-in face measures as Draw.read_builtin_font! does: the play title at
# 15 px is 412.5 px wide in both
expect (Gate.builtin_measure("playback - every session at once, an hour in 30 seconds", 15.0, Prose) - 412.5).abs() < 0.01 and Gate.size_name(Gate.default_size) == "980x600"

# every map mode at the size the window opens, judged in the built-in face
# the window falls back to without its brand fonts, which runs wider: the
# title and every note still keep apart
expect Gate.failures(|m| Gate.judge(Map.owned(m, Gate.builtin_measure), Map.marks(m, Gate.builtin_measure)), List.keep_if(Gate.map_models, |e| Str.ends_with(e.name, " at ${Gate.size_name(Gate.default_size)}"))) == []

# the map's card holds its lines inside it and apart, and stays inside the
# map, at the default window in the brand faces and in the built-in face
# the window falls back to without them
expect Gate.failures(|m| Gate.card_judge(m, Gate.measure), Gate.card_models) == []
expect Gate.failures(|m| Gate.card_judge(m, Gate.builtin_measure), Gate.card_models) == []

# the name models hold names in both faces, and the gate above judges them,
# each placed name being among the boxes the view owns: the opening and
# playback name places and streets, a street turned among them; the wide
# view names its cities and towns alone; street level names streets, turned
# ones among them, and no city; and the bent road is named nowhere. The
# models with a card up, which takes room from the names, are judged by the
# check below.
expect List.all(
	[Gate.measure, Gate.builtin_measure],
	|measure| List.all(
		List.keep_if(Gate.map_models, |e| Str.contains(e.name, "with its names") and !(Str.contains(e.name, "and a card")) and Str.ends_with(e.name, " at ${Gate.size_name(Gate.default_size)}")),
		|e| {
			ns = List.map(Map.names(e.model, Map.cam(e.model), measure), |p| { text: p.item.item.text, turned: p.item.angle != 0.0 })
			keys = List.map(Map.owned(e.model, measure), |o| o.key)
			named = |t| List.any(ns, |n| n.text == t)
			turned = List.any(ns, |n| n.turned)
			shape =
				if Str.contains(e.name, "wide") {
					!(List.is_empty(ns)) and List.all(ns, |n| n.text == "Chicago" or n.text == "Oak Park")
				} else if Str.contains(e.name, "street level") {
					turned and !(named("Chicago")) and List.any(ns, |n| Str.ends_with(n.text, "Street") or Str.ends_with(n.text, "Road") or Str.ends_with(n.text, "Avenue"))
				} else {
					turned and (named("Chicago") or named("Pilsen") or named("Ukrainian Village")) and List.any(ns, |n| Str.ends_with(n.text, "Road") or Str.ends_with(n.text, "Avenue") or Str.ends_with(n.text, "Street"))
				}
			shape and !(named("Lake Shore Drive")) and List.all(ns, |n| List.contains(keys, "'${n.text}'"))
		},
	),
)

# the room a card takes from the names, which repaints the picture when it
# changes: none with no card, the same for a card whose name is its widest
# line from opening to ready, and another for a card that grows when its
# last line outgrows the name, or that opens somewhere else
expect {
	base = { ..Gate.empty_model(Gate.default_size), view: 10, map: Gate.map_fixture }
	r = Map.rect(base.win)
	mid = { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }
	up = |st, x| { ..Gate.with_card(base, x, mid.y), map_card: Map.with_state((Gate.with_card(base, x, mid.y)).map_card, st) }
	short = |m| { ..m, map: { ..m.map, routes: List.map(m.map.routes, |l| { ..l, session: { ..l.session, name: "Loop" } }) } }
	key = |m| Map.card_key(m, Gate.measure)
	key(base) == ""
		and key(up(Opening, mid.x)) == key(up(Ready, mid.x)) and key(up(Ready, mid.x)) != ""
		and key(short(up(Opening, mid.x))) != key(short(up(Ready, mid.x)))
		and key(Gate.with_card(base, mid.x, mid.y - 60.0)) != key(up(Ready, mid.x))
}

# the highlighted route, drawn straight to the screen, is cut to the map:
# close in, where the route runs far past the map's edges, every point it
# draws lies inside the map, and some of the route was cut away
expect {
	base = { ..Gate.empty_model(Gate.default_size), view: 10, map: Gate.map_fixture, map_moved: Bool.True, map_cam: { cx: 0.0, cy: 0.0, mpp: 1.0 } }
	r = Map.rect(base.win)
	m = Gate.with_card(base, r.x + r.w / 2.0, r.y + r.h / 2.0)
	c = Map.cam(m)
	match List.first(Gate.map_fixture.routes) {
		Ok(l) => {
			parts = Map.picked_parts(m, c, l)
			whole = Geo.strip(c, r, l.pts, 1.0)
			inside = |p| p.x >= r.x - 0.01 and p.x <= r.x + r.w + 0.01 and p.y >= r.y - 0.01 and p.y <= r.y + r.h + 0.01
			!(List.is_empty(parts)) and List.all(List.join(parts), inside) and List.any(whole, |p| !(inside(p)))
		}
		Err(_) => Bool.False
	}
}

# a card up over a map of names, at the middle and held inside the map at
# its edges, is judged with them, in both faces at every size: the view's
# text, the names and the card's lines hold no two boxes overlapping and
# none outside its region, and no name covers the card
expect List.all(
	[Gate.measure, Gate.builtin_measure],
	|measure| List.all(
		List.keep_if(Gate.map_models, |e| Str.contains(e.name, "with its names and a card")),
		|e| {
			ns = Map.names(e.model, Map.cam(e.model), measure)
			match Map.card(e.model, measure) {
				Ok(cd) => {
					lines = Scene.owned(Labels.place(cd.lines, { boxes: [], segs: [] }))
					!(List.is_empty(ns)) and Labels.check(List.concat(Map.owned(e.model, measure), lines)) == [] and Labels.covers(MapNames.owned(ns), [{ key: "the card", box: cd.box }]) == []
				}
				Err(_) => Bool.False
			}
		},
	),
)

# no name of a name model is drawn over its route: the fixture's route on
# screen, taken from the fixture itself, meets no placed name's turned box
expect List.all(
	List.keep_if(Gate.map_models, |e| Str.contains(e.name, "with its names")),
	|e| {
		c = Map.cam(e.model)
		r = Map.rect(e.model.win)
		route = List.map(Gate.map_fixture.routes, |l| Geo.strip(c, r, l.pts, 1.0))
		g = MapNames.grid(r, route, |p| p)
		List.all(
			Map.names(e.model, c, Gate.measure),
			|p| !(MapNames.blocked(g, { x: p.box.x + p.box.w / 2.0, y: p.box.y + p.box.h / 2.0 }, p.item.w, p.item.item.size, p.item.angle)),
		)
	},
)

# a cache the window cannot write is named on the map in place of the
# playback clock, and a map whose cache works names nothing
expect List.all(
	Gate.sizes,
	|sz| {
		base = { ..Gate.empty_model(sz), view: 12, map: Gate.map_fixture }
		said = |m| List.map(Map.owned(m, Gate.measure), |o| o.key)
		failing = said({ ..base, map_cache_err: "could not keep a street-map tile: disk I/O error" })
		List.contains(failing, "'could not keep a street-map tile: disk I/O error'") and !(List.any(failing, |k| Str.contains(k, "into each session")))
			and !(List.any(said(base), |k| Str.contains(k, "could not")))
	},
)

# on the map a click on a route opens its card, a click on the card or
# Enter opens its session, Esc and a click that picks nothing close it, a
# card waiting on its session or with no trace opens nothing, and a card
# whose route is no longer loaded closes and opens nothing; off the map
# the card is left as it is, neither up nor named in the focus row
expect {
	base = { ..Gate.empty_model(Gate.default_size), view: 10, map: Gate.map_fixture }
	r = Map.rect(base.win)
	c = Map.cam(base)
	on = Geo.to_screen(c, r, { x: 1200.0, y: 400.0 })
	off = { x: r.x + 5.0, y: r.y + r.h - 5.0 }
	keys = { enter: Bool.False, esc: Bool.False }
	id_of = |cd|
		match cd {
			Open(o) => o.id
			Closed => -1
		}
	opened = Map.act(base, Ok(on), keys, Gate.measure)
	up = { ..base, map_card: opened.card }
	inside = match Map.card(up, Gate.measure) {
		Ok(cd) => { x: cd.box.x + cd.box.w / 2.0, y: cd.box.y + cd.box.h / 2.0 }
		Err(_) => off
	}
	held = |st| { ..up, map_card: Map.with_state(up.map_card, st) }
	gone = { ..up, map_card: Open({ id: 99, at: { x: 0.0, y: 0.0 }, state: Ready }) }
	id_of(opened.card) == 1 and opened.open == -1
		and (Map.act(up, Ok(inside), keys, Gate.measure)).open == 1
		and (Map.act(up, Err(NoClick), { ..keys, enter: Bool.True }, Gate.measure)).open == 1
		and id_of((Map.act(up, Err(NoClick), { ..keys, esc: Bool.True }, Gate.measure)).card) == -1
		and id_of((Map.act(up, Ok(off), keys, Gate.measure)).card) == -1
		and (Map.act(held(Opening), Err(NoClick), { ..keys, enter: Bool.True }, Gate.measure)).open == -1
		and (Map.act(held(NoTrace), Ok(inside), keys, Gate.measure)).open == -1
		and (Map.act(gone, Err(NoClick), { ..keys, enter: Bool.True }, Gate.measure)).open == -1 and id_of((Map.act(gone, Err(NoClick), keys, Gate.measure)).card) == -1
		and id_of((Map.act({ ..up, view: 2 }, Ok(on), keys, Gate.measure)).card) == 1
		and Map.card_up(up) and Map.card_up({ ..up, view: 12 }) and !(Map.card_up({ ..up, view: 2 })) and !(Map.card_up(base))
		and Map.map_focus(up) == 1 and Map.map_focus({ ..up, view: 2 }) == -1 and Map.map_focus(base) == -1
		and Map.waiting_on(held(Opening).map_card) == 1 and Map.waiting_on(up.map_card) == -1
}

# the long-named sports are in the career gate at every size: stand-up
# paddling as a power trend, the other three as pages without one
expect {
	long = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, Gate.long_names.name))
	cur = |e| Career.spine_at(e.model.career_spines, e.model.spine_idx)
	List.len(List.keep_if(long, |e| (cur(e)).kind == Career.no_trend)) == 3 * List.len(Gate.sizes)
		and List.len(List.keep_if(long, |e| (cur(e)).fam == "StandUpPaddling" and (cur(e)).kind == "power")) == List.len(Gate.sizes)
}

# a trend page of a sport outside every family names it in plain words in
# its heading, and no text on any of the athlete's pages, in either face,
# carries a raw Strava spelling
expect {
	long = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, Gate.long_names.name))
	sup = List.keep_if(long, |e| (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == "StandUpPaddling")
	raw = ["standuppaddling", "StandUpPaddling", "highintensityintervaltraining", "HighIntensityIntervalTraining", "backcountryski", "BackcountrySki", "ebikeride", "EBikeRide"]
	!(List.is_empty(sup))
		and List.all(sup, |e| Career.subtitle(e.model) == "career - stand up paddling   F  next sport")
		and List.all(
			[Gate.measure, Gate.builtin_measure],
			|measure| List.all(long, |e| List.all(Career.owned(e.model, measure), |o| !(List.any(raw, |r| Str.contains(o.key, r))))),
		)
}

# the empty views' gate: every view that can have nothing to draw, in each
# state of Gate.empty_states, at every size, in the brand faces and in the
# built-in face
expect Gate.failures(Gate.empty_judge(Gate.measure), Gate.empty_models) == []
expect Gate.failures(Gate.empty_judge(Gate.builtin_measure), Gate.empty_models) == []

# Each empty view writes the one line its state calls for (Gate.empty_line_for),
# whole or wrapped into lines that read it in order, and none of the others:
# the first run, the form board's first run and the analyze still owed are
# each written only where they are true, and a view that draws its data
# writes none of them. No empty view writes a zero tile, an as-of with no
# day, a legend or column headers over nothing, a tonnage or weeks heading
# with no lift, or a channel heading with no session.
expect {
	keys = |e| List.map(Gate.view_owned(e.model, Gate.measure), |o| o.key)
	says = |e, t| Gate.writes(Gate.view_owned(e.model, Gate.measure), t)
	state_of = |e| (List.first(List.keep_if(Gate.empty_states, |s| Str.contains(e.name, " with ${s} at ")))) ?? ""
	generic = [Chrome.first_run_text, Board.empty_text, Chrome.no_scored_text]
	right = |e| {
		want = Gate.empty_line_for(e.model.view, state_of(e))
		(want == "" or says(e, want)) and List.all(generic, |g| g == want or !(says(e, g)))
	}
	banned = |k| k == "'0.0'" or Str.contains(k, "as of") or k == "'Fitness'" or k == "'fitness'" or Str.contains(k, "tonnage") or Str.starts_with(k, "'sessions a week") or k == "'power trace'"
	List.len(Gate.empty_models) == 27 * List.len(Gate.sizes)
		and List.all(Gate.empty_models, |e| state_of(e) != "")
		and List.all(Gate.empty_models, right)
		and List.all(List.keep_if(Gate.empty_models, |e| state_of(e) != "a scored ride"), |e| !(List.any(keys(e), banned)))
		and List.all(List.keep_if(Gate.empty_models, |e| e.model.view == 9), |e| List.len(Strength.marks(e.model, Gate.measure)) == List.len(Chrome.marks(e.model)) + List.len(Strength.boxes(e.model)))
		and List.all(List.keep_if(Gate.empty_models, |e| e.model.view == 0 and state_of(e) != "a scored ride"), |e| !(List.any(Board.marks(e.model), |mk| Str.starts_with(mk.key, "the tile 1 "))))
}

# the week tab lists the week's unclaimed ride on its day, as `week` lists
# it, beside a today card that is not that ride; the load strip states the
# calendar week's load once the ride is scored, says the week is unscored
# before, and is absent with no activity on record
expect {
	at = |state| List.keep_if(Gate.empty_models, |f| f.model.view == 4 and Str.contains(f.name, " with ${state} at "))
	keys = |e| List.map(Plan.owned(e.model, Gate.measure), |o| o.key)
	ride = |e| List.contains(keys(e), "'unlinked'") and List.contains(keys(e), "'Morning Ride - 4 h 34, 235 load'") and List.contains(keys(e), "'today'")
	List.all(at("a scored ride"), |e| ride(e) and List.contains(keys(e), "'235 load this week (last 0)'"))
		and List.all(at("an unscored ride"), |e| ride(e) and List.contains(keys(e), "'${Plan.unscored_week_text}'") and !(List.any(keys(e), |k| Str.contains(k, "load this week"))))
		and List.all(at("no activity"), |e| !(List.any(keys(e), |k| Str.contains(k, "this week"))))
		and !(List.is_empty(at("no activity")))
}

# The update chip on the title row, at every gate size in both faces, in
# every state it words: its words are inside the chip and whole where the
# views fill the window alone (beside the coach panel the slot is
# narrower and a long state is cut with three dots), the chip inside its
# slot, the slot clear of the wordmark and, on a title row the
# pills share, a gap short of the first of them, and the chrome's text and
# shapes clear of each other, the stacked strip's apart from the view's.
# A message too long for the slot is cut with three dots and still fits.
expect {
	now = 1_000_000
	states = [
		{ s: Idle, last: now - 7200 },
		{ s: Idle, last: -1 },
		{ s: Running({ since: 0 }), last: now - 7200 },
		{ s: Synced({ at: 0, new: 2 }), last: now },
		{ s: Synced({ at: 0, new: 0 }), last: now },
		{ s: Synced({ at: 0, new: 1234 }), last: now - 23 * 3600 },
		{ s: Stopped({ at: 0, why: Limit }), last: now },
		{ s: Stopped({ at: 0, why: DailyLimit }), last: now },
		{ s: Stopped({ at: 0, why: NoAuth }), last: now },
		{ s: Stopped({ at: 0, why: Held("") }), last: now },
		{ s: Stopped({ at: 0, why: Held("14:15") }), last: now },
		{ s: Stopped({ at: 0, why: Other("no network, try later") }), last: now },
		{ s: Stopped({ at: 0, why: Other("update timed out") }), last: now },
	]
	long = { s: Stopped({ at: 0, why: Other("the database refused this operation while another program was writing to it") }), last: now }
	model = |sz, st| { ..Gate.empty_model(sz), sync: st.s, last_sync: st.last, now_secs: now }
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	ok = |m, face, c| {
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		words = (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${c.text}'"))) ?? { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
		inside(c.box, c.slot) and inside(words.box, c.box) and words.key != ""
			and (Chrome.stacked(m.win.w) or c.slot.x + c.slot.w <= pill.x - Chrome.sync_gap + 0.01)
			and c.slot.x >= 34.0 + face(Chrome.wordmark, 30.0, Prose) + 8.0
			and Gate.chrome_clean(m, face)
	}
	placed = |m, face| ok(m, face, Chrome.sync_chip(m, face))
	whole = |m, face| {
		c = Sync.chip(m.sync, m.last_sync, m.now_secs, m.tick)
		(Chrome.sync_chip(m, face)).text == (if (c.extra == "") c.text else "${c.text}   ${c.extra}")
	}
	faces = [Gate.measure, Gate.builtin_measure]
	List.all(Gate.sizes, |sz| List.all(faces, |face| List.all(states, |st| placed(model(sz, st), face) and (Gate.beside(sz) or whole(model(sz, st), face)))))
		and List.all(Gate.sizes, |sz| List.all(faces, |face| placed(model(sz, long), face)))
		and List.any(faces, |face| Str.ends_with((Chrome.sync_chip(model({ w: 980.0, h: 600.0 }, long), face)).text, "..."))
}

# A failed focus write's chip, at every gate size in both faces: the
# lock's words and a constraint's are placed as the sync's are, the lock's
# are whole in the brand face at every size the views fill alone and in
# the fallback face from the default window up, a run in flight keeps the chip, and a cleared
# failure gives the sync's words back.
expect {
	now = 1_000_000
	locked = "database is locked"
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	model = |sz, why| { ..Gate.empty_model(sz), sync: Idle, last_sync: now - 7200, now_secs: now, focus_err: Failed({ why, at: now, recorded: Bool.True }) }
	placed = |m, face| {
		c = Chrome.sync_chip(m, face)
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		words = (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${c.text}'"))) ?? { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
		inside(c.box, c.slot) and inside(words.box, c.box) and words.key != ""
			and (Chrome.stacked(m.win.w) or c.slot.x + c.slot.w <= pill.x - Chrome.sync_gap + 0.01)
			and Gate.chrome_clean(m, face)
	}
	whole = |sz, face| (Chrome.sync_chip(model(sz, locked), face)).text == "focus not saved - database is locked"
	faces = [Gate.measure, Gate.builtin_measure]
	List.all(Gate.sizes, |sz| List.all(faces, |face| List.all([locked, "NOT NULL constraint failed: viz_focus.view"], |why| placed(model(sz, why), face))))
		and List.all(List.keep_if(Gate.sizes, |sz| !(Gate.beside(sz))), |sz| whole(sz, Gate.measure))
		and List.all(List.keep_if(Gate.sizes, |sz| sz.w > 980.0), |sz| whole(sz, Gate.builtin_measure))
		and (Chrome.sync_chip({ ..model({ w: 980.0, h: 600.0 }, locked), sync: Running({ since: 0 }) }, Gate.measure)).text == "syncing..."
		and (Chrome.sync_chip({ ..model({ w: 980.0, h: 600.0 }, locked), focus_err: Clear }, Gate.measure)).text == "synced 2 h ago"
		and (Chrome.sync_chip(model({ w: 980.0, h: 600.0 }, locked), Gate.measure)).tone == Alarm
}

# the middle dot stands in the middle space between the age and the count,
# and only there: words with no count, or cut short, draw none
expect {
	now = 1_000_000
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), sync: Synced({ at: 0, new: 2 }), last_sync: now, now_secs: now }
	c = Chrome.sync_chip(m, Gate.measure)
	at = Chrome.sync_text_x + Gate.measure("synced just now ", Chrome.sync_size, Prose) + Text.default_spacing + Gate.measure(" ", Chrome.sync_size, Prose) / 2.0
	bare = Chrome.sync_chip({ ..m, sync: Synced({ at: 0, new: 0 }) }, Gate.measure)
	c.text == "synced just now   2 new"
		and (
			match c.mid {
				Ok(p) => (p.x - at).abs() < 0.01
				Err(_) => Bool.False
			}
		)
		and (
			match bare.mid {
				Ok(_) => Bool.False
				Err(_) => Bool.True
			}
		)
}

# The coach chip, at every gate size in both faces, with the coach panel's
# flag on and the panel closed and open: its word whole inside it, the chip
# ending a gap short of the first nav pill on one title row and at the
# content's right edge on a stacked one, the update chip's slot ending a
# gap short of it, a press on it read as one and a press beside it not,
# and the chrome clean; with the flag off neither the chip nor its word is
# there.
expect {
	inside = |a, b| a.x >= b.x - 0.01 and a.y >= b.y - 0.01 and a.x + a.w <= b.x + b.w + 0.01 and a.y + a.h <= b.y + b.h + 0.01
	nothing = { key: "", box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
	model = |sz, open| { ..Gate.empty_model(sz), coach_on: Bool.True, pane: { ..Pane.closed, open } }
	word_of = |m, face| (List.first(List.keep_if(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'${Chrome.coach_label}'"))) ?? nothing
	ok = |m, face| {
		c = Chrome.coach_chip(m.win)
		pill = Chrome.nav_pill(m.win.w, List.len(m.nav), 0)
		slot = (Chrome.sync_chip(m, face)).slot
		word = word_of(m, face)
		ends = if (Chrome.stacked(m.win.w)) (c.x + c.w - Theme.right_edge(m.win.w)).abs() < 0.01 else (c.x + c.w + Chrome.sync_gap - pill.x).abs() < 0.01
		word.key != "" and inside(word.box, c) and ends
			and slot.x + slot.w <= c.x - Chrome.sync_gap + 0.01
			and Chrome.on_coach_chip(m.win, { x: c.x + c.w / 2.0, y: c.y + c.h / 2.0 })
			and !(Chrome.on_coach_chip(m.win, { x: c.x - 1.0, y: c.y + c.h / 2.0 }))
			and Gate.chrome_clean(m, face)
	}
	off = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), coach_on: Bool.False }
	faces = [Gate.measure, Gate.builtin_measure]
	List.all(Gate.sizes, |sz| List.all(faces, |face| List.all([Bool.False, Bool.True], |open| ok(model(sz, open), face))))
		and !(List.any(Chrome.marks(off), |k| k.key == "the coach chip"))
		and (word_of(off, Gate.measure)).key == ""
}

# every footer lists U for the update and Ctrl +/- for the scale, which
# left the title row for the update chip
expect {
	feet = [Board.hint_text, Curve.hint_text, Table.hint_text, Plan.hint_text, Strength.hint_text, Career.hint_text, Ramp.hint_text, Zones.hint_text, Heat.hint_text, Trace.keys_text, Trace.bare_hint_text, Map.hint_text(10), Map.hint_text(11), Map.hint_text(12)]
	List.all(feet, |t| (Str.contains(t, "U  update") or Str.contains(t, "U update")) and Str.contains(t, "Ctrl +/-"))
}

# and the footer is on screen with them: on every view a scored ride
# fills, at every gate size the views fill alone, in both faces, some
# placed text names U; beside the open coach panel the window's keys may
# drop for room, and some placed text names the panel's keys instead
expect {
	scored = List.keep_if(Gate.empty_models, |e| Str.contains(e.name, " with a scored ride at "))
	names = |e, face, key| List.any(Gate.view_owned(e.model, face), |o| Str.contains(o.key, key))
	alone = List.keep_if(scored, |e| !(Gate.beside(e.model.win)))
	beside = List.keep_if(scored, |e| Gate.beside(e.model.win))
	!(List.is_empty(alone)) and !(List.is_empty(beside))
		and List.all(alone, |e| names(e, Gate.measure, "U update") and names(e, Gate.builtin_measure, "U update"))
		and List.all(beside, |e| names(e, Gate.measure, "Ctrl+Tab coach") and names(e, Gate.builtin_measure, "Ctrl+` hide coach"))
}

# the scale beside the chip after a Ctrl +/- press, at every gate size in
# both faces and beside every state's words: inside the slot, clear of the
# chip's words and of the pills, for Chrome.scale_ticks and then gone
expect {
	now = 1_000_000
	states = [Idle, Running({ since: 0 }), Synced({ at: 0, new: 1234 }), Stopped({ at: 0, why: DailyLimit }), Stopped({ at: 0, why: NoAuth }), Stopped({ at: 0, why: Other("the database refused this operation while another program was writing to it") })]
	model = |sz, s, tick| { ..Gate.empty_model(sz), sync: s, last_sync: now - 23 * 3600, now_secs: now, tick, scale_at: 400, ui_percent: 200, ui_scale: 2.0 }
	shows = |m, face| List.any(Scene.owned(Chrome.head_placed(m, face)), |o| o.key == "'200%'")
	clean = |m, face| Gate.chrome_clean(m, face)
	faces = [Gate.measure, Gate.builtin_measure]
	List.all(Gate.sizes, |sz| List.all(faces, |face| List.all(states, |s| shows(model(sz, s, 400 + Chrome.scale_ticks - 1), face) and clean(model(sz, s, 400 + Chrome.scale_ticks - 1), face) and !(shows(model(sz, s, 400 + Chrome.scale_ticks), face)))))
		and !(shows({ ..Gate.empty_model({ w: 980.0, h: 600.0 }), ui_scale: 2.0 }, Gate.measure))
}

# the margin right of the plot holds no text from the cards down to the
# hours panel's base: every label on the three panels stays inside the
# plot, in either face
expect List.all(
	Gate.career_models,
	|e| {
		g = Career.geom(e.model)
		List.all(
			[Gate.measure, Gate.builtin_measure],
			|measure| List.all(
				Career.owned(e.model, measure),
				|o| o.box.x + o.box.w <= g.plot_r + 4.0 or o.box.y < Career.card_top + Career.card_h or o.box.y > g.bars_bot,
			),
		)
	},
)

# a sport trained for under an hour and under a kilometre says so on its
# cards in minutes and tenths, never as 0 h or 0 km; the hours axis's zero
# baseline, under the cards, is not a card
expect {
	short = |e| { ..e.model, career_sports: [{ sport: "Ride", sessions: 1, hours10: 7, dist_m: 400.0 }] }
	rides = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).fam == "Ride")
	keys = |m| List.map(List.keep_if(Career.owned(m, Gate.measure), |o| o.box.y < Career.card_top + Career.card_h), |o| o.key)
	!(List.is_empty(rides))
		and List.all(rides, |e| List.contains(keys(short(e)), "'42 min'") and List.contains(keys(short(e)), "'0.4 km'") and !(List.contains(keys(short(e)), "'0 h'")) and !(List.contains(keys(short(e)), "'0 km'")))
}

# a sport whose fitness peaks in its latest month labels that point once,
# as now and peak, and writes neither label alone, in either face
expect {
	ride = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (Career.spine_at(e.model.career_spines, e.model.spine_idx)).kind == "power")
	rising = |m| { ..m, career_spines: List.map(m.career_spines, |s| { ..s, rows: List.map_with_index(s.rows, |r, i| { ..r, fit: 100 + U64.to_i64_wrap(i) * 10 }) }) }
	labelled = |e, measure| {
		m = rising(e.model)
		keys = List.map(Career.owned(m, measure), |o| o.key)
		top = List.fold(List.map((Career.spine_at(m.career_spines, m.spine_idx)).rows, |r| r.fit), 0.I64, |a, f| if (f > a) f else a)
		w = Career.fit_word(top)
		List.len(List.keep_if(keys, |k| k == "'now ${w}, peak'")) == 1 and !(List.contains(keys, "'now ${w}'")) and !(List.contains(keys, "'peak ${w}'"))
	}
	!(List.is_empty(ride)) and List.all(ride, |e| labelled(e, Gate.measure) and labelled(e, Gate.builtin_measure))
}

# twelve weeks whose sessions carry an average heart rate and no
# heart-rate stream, with zones set, say once activities are scored that no
# split can be made of them, and claim no session with heart rate would
# fill the chart; with no zones set, sessions the view left unsplit, stream
# or not, read the no-zones line and never the average-only one
expect {
	shown = List.keep_if(Gate.weeks_models(6), |e| e.model.zone_basis.avg_only > 0 and !(Chrome.first_run(e.model)) and !(Chrome.unscored(e.model)))
	set = List.keep_if(
		shown,
		|e|
			match e.model.hr_zones {
				Set(_) => Bool.True
				_ => Bool.False
			},
	)
	unset = List.keep_if(
		shown,
		|e|
			match e.model.hr_zones {
				NotSet => Bool.True
				_ => Bool.False
			},
	)
	# the view's words in reading order, so a line a narrow window wraps
	# reads whole
	words = |e| Str.join_with(List.map(Zones.scene(e.model, Gate.measure), |p| p.item.text), " ")
	!(List.is_empty(set))
		and !(List.is_empty(unset))
		and List.all(set, |e| Str.contains(words(e), Zones.avg_only_text) and !(Str.contains(words(e), "with heart rate, power or pace fills it")))
		and List.all(unset, |e| !(Str.contains(words(e), Zones.avg_only_text)) and Str.contains(words(e), "no heart-rate zones set"))
}

# on every board fixture, the date labels under the plot stand the same
# number of days apart, the last on the board's last day and the first
# within two days of its first
expect List.all(
	Gate.board_models,
	|f| {
		g = Board.geom(f.model)
		idx = Chart.date_idxs(g.n)
		gaps = List.map2(List.drop_first(idx, 1), idx, |b, a| b - a)
		!(Board.plotted(f.model))
			or (List.last(idx) == Ok(g.n - 1) and List.all(gaps, |d| Ok(d) == List.first(gaps)) and List.len(idx) >= U64.min(g.n, 4) and (List.first(idx) ?? 0) <= 2)
	},
)

# ── the chart module (Chart) ──────────────────────────────────────────
# The views that draw through Chart are found by their imports, and the
# form board and the career view are pinned among them; none of them calls a Marks series
# primitive itself, so every line, fill, bar, grid and dash they draw is
# the module's. The guard finds a primitive in code and passes one named
# in a comment.
expect {
	charted = List.keep_if(Gate.sources, |f| f.name != "Chart" and Str.contains(f.src, "\nimport Chart\n"))
	List.contains(List.map(charted, |f| f.name), "Board") and List.contains(List.map(charted, |f| f.name), "Career")
		and List.join(List.map(charted, |f| Chart.findings(f.name, f.src))) == []
		and Chart.findings("V", "s = Marks.line(pts, Theme.ctl_c)") == ["V draws a chart outside Chart: Marks.line("]
		and Chart.findings("V", "s = Marks.stack(b, parts, Up)\nt = Marks.grid_h(0.0, 1.0, 2.0)") != []
		and Chart.findings("V", "# Marks.area( in a comment\nx = Marks.card(b)") == []
}

# The power view and the session trace draw through Chart too, so the
# guard above holds them; it finds a dash or a hollow ring drawn
# outside the module.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.contains(charted, "Curve") and List.contains(charted, "Trace")
		and Chart.findings("V", "s = Marks.dashed(pts, Theme.tsb_c)") == ["V draws a chart outside Chart: Marks.dashed("]
		and Chart.findings("V", "s = Marks.hollow(p, Theme.ink_faint)") == ["V draws a chart outside Chart: Marks.hollow("]
}

# The weeks and lifts views draw through Chart too: zones' stacks and
# 80/20 line, load's bars and zero line, and the lifts' sparklines,
# session stacks and tonnage, so none of them sets its own texture.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| f.name != "Chart" and Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.all(["Zones", "Ramp", "Strength"], |n| List.contains(charted, n))
		and Chart.findings("V", "s = Marks.chip(b, c, Bool.False)\nt = Marks.baseline(0.0, 1.0, 2.0)") == ["V draws a chart outside Chart: Marks.baseline(", "V draws a chart outside Chart: Marks.chip("]
		and Chart.findings("V", "s = Marks.stub(b)\nt = Marks.trend(0.0, 1.0, Up, c)") == ["V draws a chart outside Chart: Marks.stub(", "V draws a chart outside Chart: Marks.trend("]
}

# The plan, the year's heat calendar and the map draw through Chart too,
# so the guard above holds each of them; the heat calendar's steps are
# the volume ramp's, read through Chart.
expect {
	charted = List.map(List.keep_if(Gate.sources, |f| Str.contains(f.src, "\nimport Chart\n")), |f| f.name)
	List.all(["Heat", "Map", "Plan"], |n| List.contains(charted, n))
		and Heat.levels == Theme.volume_ramp
		and List.map([0, 1, 2, 3, 7], |i| Chart.color(Volume(i))) == List.append(Theme.volume_ramp, (List.last(Theme.volume_ramp)) ?? Theme.ink)
}

# On every year with history, an event day on screen draws one gold ring
# under its cell, and the legend's swatch joins the grid's shapes; a year
# with no event day draws neither.
expect List.all(
	List.keep_if(Gate.heat_models, |e| !(List.is_empty(e.model.heat)) and !(List.is_empty(e.model.heat_events))),
	|e| {
		lay = Heat.layout(e.model)
		on = List.count_if(lay.cells, |c| List.contains(e.model.heat_events, c.h.day))
		plain = { ..e.model, heat_events: [] }
		on > 0 and List.len(Heat.shapes(e.model)) == List.len(Heat.shapes(plain)) + on + 1
	},
)

# On every board that plots, in both faces: the value axis states each
# number once, bottom up, every tick inside the plot; the board's values
# are points, so no tick carries a unit; and every tick the scene keeps
# sits tick_gap left of the plot, right-aligned, in the ticks' size and
# faint ink.
expect {
	ok = |models, measure|
		List.all(
			List.keep_if(models, |f| Board.plotted(f.model)),
			|f| {
				g = Board.geom(f.model)
				ts = Board.ticks(g)
				labels = List.map(ts, |t| t.label)
				placed = List.keep_if(Board.scene(f.model, measure), |p| List.contains(labels, p.item.text) and p.item.size == Theme.tick_size)
				List.len(ts) >= 3
					and List.all(labels, |l| List.count_if(labels, |m| m == l) == 1)
					and List.all(List.map2(List.drop_last(ts, 1), List.drop_first(ts, 1), |a, b| b.v > a.v and b.y < a.y), |x| x)
					and List.all(ts, |t| t.y >= g.top - 0.5 and t.y <= g.top + g.ph + 0.5)
					and List.all(labels, |l| !(Str.contains(l, " ")))
					and List.all(placed, |p| (p.box.x + p.box.w - (g.left - Theme.tick_gap)).abs() < 0.5 and p.item.color == Theme.ink_faint)
			},
		)
	ok(Gate.board_models, Gate.measure) and ok(Gate.board_models_in(Gate.builtin_font), Gate.builtin_measure)
}

# On every board that plots: the end values are ink at value_size, each
# wearing its line's colour on the dot at the line's end, and no text the
# board places is in the fatigue violet.
expect {
	plotted = List.keep_if(Gate.board_models, |f| Board.plotted(f.model))
	List.all(
		plotted,
		|f| {
			g = Board.geom(f.model)
			ends = Board.end_values(g)
			texts = List.map(ends, |e| e.text)
			placed = List.keep_if(Board.scene(f.model, Gate.measure), |p| List.contains(texts, p.item.text) and p.item.size == Theme.value_size)
			List.len(ends) >= 1
				and List.all(placed, |p| p.item.color == Theme.ink)
				and List.all(ends, |e| e.dot == Theme.ctl_c or e.dot == Theme.atl_c or e.dot == Theme.tsb_c)
				and List.all(Board.scene(f.model, Gate.measure), |p| p.item.color != Theme.atl_c)
		},
	)
		and List.any(plotted, |f| List.len(Board.end_values(Board.geom(f.model))) == 3)
}

# a sport with no threshold by nature says so in its threshold panel,
# never "not measured", which promises a measurement; a sport whose
# threshold is yet to be measured says not measured, or not set and why
expect {
	cur = |e| Career.spine_at(e.model.career_spines, e.model.spine_idx)
	keys = |e| List.map(Career.owned(e.model, Gate.measure), |o| o.key)
	none = List.keep_if(Gate.career_models, |e| (cur(e)).kind == Career.no_trend and ((cur(e)).fam == "WeightTraining" or (cur(e)).fam == "Yoga") and (Career.geom(e.model)).n >= 2)
	runs = List.keep_if(Gate.career_models, |e| (cur(e)).kind == Career.no_trend and (cur(e)).fam == "Run" and (Career.geom(e.model)).n >= 2)
	!(List.is_empty(none)) and !(List.is_empty(runs))
		and List.all(none, |e| List.any(keys(e), |k| Str.ends_with(k, "has no threshold'")) and !(List.any(keys(e), |k| Str.starts_with(k, "'not measured"))))
		and List.all(runs, |e| List.any(keys(e), |k| Str.starts_with(k, "'not measured") or Str.starts_with(k, "'not set")))
}

# A threshold that stops being measured carries on as the faded dash of a
# value not measured, from its last measured month to the axis's end; the
# panel's title row says since when and what effort would measure it
# again, in the sport's words, and from the default window size up a
# label on the line names the value and that month; a month with
# no threshold between measured ones carries the value across the gap as
# the step the data would draw. A threshold measured through the axis's
# last month is not stale.
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(Gate.career_models, |e| ((Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power") or (Str.starts_with(e.name, "Rowing only career at ") and (cur(e.model)).kind == "pace")) and Career.p_done(Career.geom(e.model)))
	stale = |m| {
		n = List.len((cur(m)).rows)
		{ ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i + 3 >= n) { ..r, spine_v: 0 } else r) }) }
	}
	gapped = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else r) }) }
	keys = |m| List.map(Career.owned(m, Gate.measure), |o| o.key)
	stale_ok = |m| {
		g = Career.geom(m)
		c = cur(m)
		match Career.stale_of(g) {
			Ok(st) => {
				last_x = Career.xf(g, g.n - 1)
				tail = List.last(Career.carry_runs(g)) ?? []
				(m.win.w < 1470.0 or List.contains(keys(m), "'${Career.stale_text(m.units, c.kind, c.fam, st)}'"))
					and List.any(keys(m), |k| Gate.opens(k, Career.stale_note(c.fam, c.kind, st.month)))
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
		and Gate.failures(|m| Gate.judge(Career.owned(m, Gate.measure), Career.marks(m, Gate.measure)), List.map(pages, |e| { ..e, model: stale(e.model) })) == []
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
	pages = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	zero = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map(sp.rows, |r| { ..r, fit: 0 }) }) }
	ok = |m| {
		g = Career.geom(m)
		keys = List.map(Career.owned(m, Gate.measure), |o| o.key)
		!(g.scored) and List.is_empty(Career.spine_segs(g)) and List.is_empty(Career.page_ticks(m, g))
			and List.contains(keys, "'${Career.unscored_text((cur(m)).fam)}'")
			and !(List.any(keys, |k| Str.starts_with(k, "'now ") or Str.starts_with(k, "'peak ") or k == "'peak fitness'" or k == "'now'"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(zero(e.model)))
		and Gate.failures(|m| Gate.judge(Career.owned(m, Gate.measure), Career.marks(m, Gate.measure)), List.map(pages, |e| { ..e, model: zero(e.model) })) == []
}

# A history shorter than the eight-month axis stands in its middle: its
# first and last months are as far from the plot's centre on either side
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power")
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
	pages = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	gapped = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i == 2) { ..r, spine_v: 0 } else if (i == 3) { ..r, spine_v: 1 } else r) }) }
	ok = |m| {
		g = Career.geom(m)
		p = { x: Career.xf(g, 3), y: Career.yf(g, 1) }
		List.contains(Career.resume_dots(g), p)
			and List.any(Career.marks(m, Gate.measure), |k| Str.starts_with(k.key, "the resumed threshold dot"))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(gapped(e.model)))
}

# On every settled career page the best's label stands clear of the
# threshold's line and its carries: no segment of them crosses its text
expect List.all(
	Gate.career_models,
	|e| {
		g = Career.geom(e.model)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(e.model, Gate.measure), |p| Str.starts_with(p.item.text, "best "))
		!(Career.p_done(g)) or List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	},
)

# A best at the first month, the line running on at its height, labels
# above or below its dot and never along the line: on every size, the
# label's box meets no segment of the threshold's steps, and the page
# passes the gate
expect {
	cur = |m| Career.spine_at(m.career_spines, m.spine_idx)
	pages = List.keep_if(Gate.career_models, |e| Str.starts_with(e.name, "Ride only career at ") and (cur(e.model)).kind == "power" and Career.p_done(Career.geom(e.model)))
	firstbest = |m| { ..m, career_spines: List.map(m.career_spines, |sp| { ..sp, rows: List.map_with_index(sp.rows, |r, i| if (i < 3) { ..r, spine_v: 2470 } else if (i < 6) { ..r, spine_v: 2050 } else { ..r, spine_v: 2470 }) }) }
	ok = |m| {
		g = Career.geom(m)
		segs = Career.step_segs(g)
		best = List.keep_if(Career.scene(m, Gate.measure), |p| Str.starts_with(p.item.text, "best "))
		List.len(best) == 1 and List.all(best, |p| !(List.any(segs, |sg| Labels.crosses(p.box, sg))))
	}
	!(List.is_empty(pages)) and List.all(pages, |e| ok(firstbest(e.model)))
		and Gate.failures(|m| Gate.judge(Career.owned(m, Gate.measure), Career.marks(m, Gate.measure)), List.map(pages, |e| { ..e, model: firstbest(e.model) })) == []
}

# ── the trace's layers ──────────────────────────────────────────────────
# two rides with power, heart rate and blocks, the older one the newer's
# ghost; a run with pace and heart rate; and a lifting session, whose
# trace is heart rate
layer_athlete : Gate.Athlete
layer_athlete = { name: "layers", units: Metric, sports: [{ sport: "Ride", sessions: 10 }, { sport: "Ride", sessions: 10 }, { sport: "Run", sessions: 10 }, { sport: "WeightTraining", sessions: 10 }] }

layer_model : U64, U64 -> Ui.Model
layer_model = |sel, moved| Gate.trace_model(Gate.athlete_model(layer_athlete, Gate.default_size), layer_athlete, sel, moved)

# Each toggle shows only while the session holds its layer's data: blocks
# where the detector found any, heart rate where the stream carries it
# beside power or pace. A heart-rate trace (a lifting session) offers no
# heart-rate toggle and, its sets speaking for it, no blocks either.
expect {
	ride = layer_model(0, 0)
	labels = |m| List.map((Trace.control(m, Gate.measure)).segs, |s| s.label)
	Trace.offered(ride) == [Blocks, HeartRate] and labels(ride) == ["blocks", "heart rate"]
		and Trace.offered(layer_model(2, 0)) == [Blocks, HeartRate]
		and Trace.offered(layer_model(3, 0)) == [] and labels(layer_model(3, 0)) == []
		and Trace.offered({ ..ride, trace_hr: [] }) == [Blocks] and labels({ ..ride, trace_hr: [] }) == ["blocks"]
		and Trace.offered({ ..ride, trace_hr: List.repeat(0.0, 800) }) == [Blocks]
		and Trace.offered({ ..ride, segs: [] }) == [HeartRate] and labels({ ..ride, segs: [] }) == ["heart rate"]
		and Trace.offered({ ..ride, trace_unit: "bpm" }) == [Blocks]
		and Trace.offered({ ..ride, trace: [] }) == []
}

# Before the athlete chooses, the blocks are on and heart rate off: the
# ride shades its blocks, draws no heart rate, no key and no right axis,
# and its control fills the blocks segment alone
expect {
	ride = { ..layer_model(0, 0), layers: (Gate.empty_model(Gate.default_size)).layers }
	texts = List.map(Trace.scene(ride, Gate.measure), |p| p.item.text)
	kinds = List.map(Trace.series(ride, Gate.measure), series_kind)
	ride.layers == Bus.default_layers and Bus.default_layers == { blocks: Bool.True, hr: Bool.False }
		and Trace.blocks_drawn(ride) and !(Trace.hr_drawn(ride))
		and List.map((Trace.control(ride, Gate.measure)).segs, |s| s.on) == [Bool.True, Bool.False]
		and List.contains(kinds, "blocks") and !(List.contains(kinds, "beside"))
		and !(List.any(texts, |t| Str.contains(t, "bpm")))
		and List.is_empty(Trace.keys(ride, Gate.measure))
}

# B and H turn a layer over only while its toggle shows; with blocks off
# the heading still counts them and nothing is shaded
expect {
	ride = layer_model(0, 0)
	lift = layer_model(3, 0)
	off = { ..ride, layers: { blocks: Bool.False, hr: Bool.True } }
	Trace.pressed(ride, { b: Bool.True, h: Bool.False }) == { blocks: Bool.False, hr: Bool.False }
		and Trace.pressed(ride, { b: Bool.False, h: Bool.True }) == { blocks: Bool.True, hr: Bool.True }
		and Trace.pressed(lift, { b: Bool.True, h: Bool.True }) == lift.layers
		and Trace.pressed({ ..ride, trace_hr: [] }, { b: Bool.False, h: Bool.True }) == ride.layers
		and Trace.heading(off) == Trace.heading(ride) and Str.ends_with(Trace.heading(off), "detected blocks")
		and !(List.contains(List.map(Trace.series(off, Gate.measure), series_kind), "blocks"))
}

# Comparing with heart rate on, the plot carries three lines and no more:
# this session's primary, the older session's primary as the ghost, and
# this session's heart rate beside them; the ghost carries no heart rate.
# The key names both of this session's lines with their units and sides.
expect {
	cmp = layer_model(0, 1)
	ss = Trace.series(cmp, Gate.measure)
	kinds = List.map(ss, series_kind)
	lines = List.keep_if(["line", "ghost", "beside"], |k| List.contains(kinds, k))
	beside = List.keep_oks(ss, beside_of)
	alone = List.keep_oks(Trace.series({ ..cmp, ghost: [], ghost_day: "" }, Gate.measure), beside_of)
	cmp.ghost_day != "" and Trace.hr_drawn(cmp)
		and lines == ["line", "ghost", "beside"]
		and !(List.is_empty(beside)) and beside == alone
		and List.map(Trace.keys(cmp, Gate.measure), |k| k.text) == ["power (W, left)", "heart rate (bpm, right)"]
		and List.any(Trace.scene(cmp, Gate.measure), |p| Str.starts_with(p.item.text, "compare (grey, power only): "))
}

# The heart-rate axis is at the plot's right while heart rate is drawn:
# round ticks from the trace's own steps, the unit on the top one, each
# label starting right of the plot, and none while heart rate is off
expect {
	cmp = { ..layer_model(0, 1), trace_hr: List.map_with_index(List.repeat({}, 800), |_u, i| 100.0 + U64.to_f32(i % 61)) }
	g = Trace.geom(cmp, Gate.measure)
	ts = Trace.hr_ticks(cmp, g)
	placed = Trace.scene(cmp, Gate.measure)
	right = List.keep_if(placed, |p| p.box.x >= g.left + g.pw)
	List.map(ts, |t| t.label) == ["50", "100", "150 bpm"]
		and List.all(["50", "100", "150 bpm"], |l| List.any(right, |p| p.item.text == l))
		and !(List.any(Trace.scene({ ..cmp, layers: { blocks: Bool.True, hr: Bool.False } }, Gate.measure), |p| p.item.text == "150 bpm"))
}

# the footer's keys, B and H among them, end inside the panel at the
# smallest window in the brand face and the face the window falls back to
expect {
	edge = (Gate.athlete_model(layer_athlete, Gate.default_size)).win.w - 16.0
	List.all([Gate.measure, Gate.builtin_measure], |m| 36.0 + m(Trace.hint_text, 13.0, Prose) <= edge)
		and Str.contains(Trace.hint_text, "B  blocks") and Str.contains(Trace.hint_text, "H  heart rate")
}

# The footer names a layer's key only while that layer's segment shows, so
# it offers no key the control does not: a ride with both layers names B
# and H, the same ride with no heart rate in its stream names B alone, one
# with no block found H alone, and a lifting session, whose trace is heart
# rate and which offers neither layer, names neither
expect {
	foot = |m| List.keep_if(List.map(Trace.scene(m, Gate.measure), |p| p.item.text), |t| Str.starts_with(t, "[ / ]"))
	names = |m, k| List.any(foot(m), |t| Str.contains(t, k))
	ride = layer_model(0, 0)
	lift = layer_model(3, 0)
	names(ride, "B  blocks") and names(ride, "H  heart rate")
		and names({ ..ride, trace_hr: [] }, "B  blocks") and !(names({ ..ride, trace_hr: [] }, "H  heart rate"))
		and !(names({ ..ride, segs: [] }, "B  blocks")) and names({ ..ride, segs: [] }, "H  heart rate")
		and foot(lift) == [Trace.hint_for([])] and !(names(lift, "B  blocks")) and !(names(lift, "H  heart rate"))
}

beside_of : Chart.Series -> Try(List(Labels.Pt), [Other])
beside_of = |s|
	match s {
		Beside(b) => Ok(b.pts)
		_ => Err(Other)
	}

series_kind : Chart.Series -> Str
series_kind = |s|
	match s {
		Blocks(_) => "blocks"
		Line(_) => "line"
		Ghost(_) => "ghost"
		Beside(_) => "beside"
		_ => "other"
	}

# ── the coach panel ─────────────────────────────────────────────────────
# The coach's panel writes its header, its chip, its hint and a stopped
# terminal's reason; in the default and the smallest window, with the
# keyboard on either side and in every state, a live terminal with the
# Command keyboard and one with the other among them since their paste
# chords differ, and with the chip naming input lost or not, they pass the
# placement check and the wording rule, both measures.
expect {
	live = |child| Term.drawn({ ..TermGrid.empty, cols: 125, rows: 29, child }, Bool.False)
	states = [
		Idle,
		Starting,
		live(Running),
		Term.drawn({ ..TermGrid.empty, cols: 125, rows: 29 }, Bool.True),
		live(Exited(127)),
		live(Signaled(9)),
		Term.started(Err("stride-term: 127.0.0.1:47821 is already in use by another program, so the coach panel cannot start. Quit the program holding that port and open the panel again.")),
		Term.landed(live(Running), Lost("stride-term stopped answering on 127.0.0.1:47821")),
		Term.started(Err(Term.release_text(409, ["Stride-Term-Protocol: 1"], "pkill -f stride-term") ?? "")),
		Term.started(Err(Agent.missing_text(Claude))),
		Term.started(Err(Agent.missing_text(Codex))),
		Term.started(Err(Agent.unread_text("database is locked"))),
		Term.started(Err(Agent.unknown_text("gemini"))),
		Term.started(Err(Term.replace_text)),
	]
	# what the chip says when input was lost, and when it was not
	lost = ["", "a paste was cut short: stride-term did not take the input", "typing was lost: stride-term did not take the input", "nothing pasted: the clipboard holds no text"]
	List.len(Gate.panel_windows) == 5
		and List.all(
			Gate.panel_windows,
			|pw|
				List.all(
					[Bool.True, Bool.False],
					|focused|
						List.all(
							states,
							|st|
								List.all(
									lost,
									|why| {
										m0 = Gate.empty_model(pw.views)
										m = { ..m0, coach: st, coach_who: "claude code", pane: { ..Pane.closed, open: Bool.True, focus: (if (focused) Coach else Views) }, typing: { ..m0.typing, err: why } }
										Gate.check_words(TermView.owned(m, pw.coach, focused, Gate.measure)) == [] and Gate.check_words(TermView.owned(m, pw.coach, focused, Gate.builtin_measure)) == []
									},
								),
						),
				),
		)
}

# The filled note, on every view that writes it. Three walks and a hike
# filled at the usual effort on the board's last days, a lift scored from
# scaled heart rate among them, and a walk filled in September: the board
# counts every sport between the first and last day its range draws, the
# career page counts its own family over the whole arc, the load mode
# counts from its first drawn week, a lift from scaled heart rate beside
# sessions at the usual effort is one count naming both, and each writes
# nothing when it holds none.
gate_filled : List(Db.Filled)
gate_filled = [{ sport: "Walk", day: "2026-09-01", scaled: False }, { sport: "Walk", day: "2026-11-10", scaled: False }, { sport: "Walk", day: "2026-11-10", scaled: False }, { sport: "WeightTraining", day: "2026-11-11", scaled: True }, { sport: "Walk", day: "2026-11-11", scaled: False }, { sport: "Hike", day: "2026-11-12", scaled: False }]

# a lift scored from scaled heart rate, alone
gate_scaled : List(Db.Filled)
gate_scaled = [{ sport: "WeightTraining", day: "2026-11-11", scaled: True }]

expect {
	a = Gate.first_athlete
	List.all(
		Gate.sizes,
		|sz| {
			at = |r, filled| { ..Gate.board_model_in(Gate.prose_font, Gate.athlete_model(a, sz), a, 0, r, 0), filled }
			says = |m, note| List.any(Board.owned(m, Gate.measure), |o| Str.contains(o.key, note))
			Board.filled_text(at(30, gate_filled)) == "includes 5 sessions scored from your usual effort or ratings"
				and Board.filled_text(at(90, gate_filled)) == "includes 6 sessions scored from your usual effort or ratings"
				and says(at(30, gate_filled), "includes 5 sessions scored from your usual effort or ratings")
				and Board.filled_text(at(30, gate_scaled)) == "includes 1 session scored from heart rate and your ratings"
				and says(at(30, gate_scaled), "includes 1 session scored from heart rate and your ratings")
				and Board.filled_text(at(30, [{ sport: "Walk", day: "2026-09-01", scaled: False }])) == ""
				and Board.filled_text(at(30, [])) == ""
				and !(says(at(30, []), "usual effort")) and !(says(at(30, []), "your ratings"))
				and List.all(List.keep_if(Board.owned(at(30, gate_filled), Gate.measure), |o| Str.contains(o.key, "usual effort")), |o| o.box.y + o.box.h <= (Board.geom(at(30, gate_filled))).top + 0.5)
		},
	)
}

expect {
	m = { ..Gate.athlete_model(Gate.first_athlete, { w: 1280.0, h: 800.0 }), filled: gate_filled }
	page = |fam| { fam, kind: Career.no_trend, rows: [] }
	Career.filled_text(m, page("Walk")) == "includes 5 walking sessions scored from your usual effort"
		and Career.filled_text(m, page("WeightTraining")) == "includes 1 ${Career.sport_word("WeightTraining")} session scored from heart rate and your ratings"
		and Career.filled_text(m, page("Run")) == ""
		and Career.filled_text(m, page("")) == "includes 6 sessions scored from your usual effort or ratings"
		and Career.filled_text({ ..m, filled: [] }, page("Walk")) == ""
		and List.all(List.keep_if(Gate.career_models, |f| Str.contains(f.name, "with filled sessions")), |f| List.any(Career.owned(f.model, Gate.measure), |o| Gate.opens(o.key, Career.filled_text(f.model, Career.spine_at(f.model.career_spines, f.model.spine_idx)))))
		and !(List.any(List.keep_if(Gate.career_models, |f| !(Str.contains(f.name, "with filled sessions"))), |f| List.any(Career.owned(f.model, Gate.measure), |o| Str.contains(o.key, "usual effort") or Str.contains(o.key, "your ratings"))))
}

expect {
	base = { ..Gate.athlete_model(Gate.first_athlete, { w: 1280.0, h: 800.0 }), view: 7, ramp_weeks: Gate.ramp_weeks_of(0) }
	first_wk =
		match List.first(Ramp.drawn_bars(base)) {
			Ok(b) => b.w.wk
			Err(_) => ""
		}
	Ramp.filled_text({ ..base, filled: gate_filled }) == "includes 6 sessions scored from your usual effort or ratings"
		and Ramp.filled_text({ ..base, filled: [{ sport: "Walk", day: first_wk, scaled: False }, { sport: "Walk", day: "2026-08-01", scaled: False }] }) == "includes 1 session scored from your usual effort"
		and Ramp.filled_text({ ..base, filled: gate_scaled }) == "includes 1 session scored from heart rate and your ratings"
		and Ramp.filled_text({ ..base, filled: [] }) == ""
		and Ramp.filled_text({ ..base, filled: gate_filled, ramp_weeks: [] }) == ""
		and List.any(Ramp.owned({ ..base, filled: gate_filled }, Gate.measure), |o| Str.contains(o.key, "includes 6 sessions scored from your usual effort or ratings"))
		and !(List.any(Ramp.owned(base, Gate.measure), |o| Str.contains(o.key, "usual effort") or Str.contains(o.key, "your ratings")))
}

# The families' fitness on the form board. Three families last trained on
# the as-of day, 20 and 40 days before it: a 30-day board names the two its
# range holds, fittest first, each beside its sport's plain name, and a
# 60-day board all three; the line sits on the legend's row over the plot,
# inside the chart card's room; a board with no family, or no plot, names
# none; and on every board fixture at every size the line fits the room
# past the legend or is cut after a whole family, never between a sport
# and its number.
expect {
	a = { name: "three sports", units: Metric, sports: [{ sport: "Ride", sessions: 90 }, { sport: "Run", sessions: 40 }, { sport: "Rowing", sessions: 20 }] }
	List.all(
		Gate.sizes,
		|sz| {
			at = |r| Gate.board_model_in(Gate.prose_font, Gate.athlete_model(a, sz), a, 0, r, 0)
			line = |m| Board.fam_line(m, Gate.measure)
			owned = |m| List.keep_if(Board.owned(m, Gate.measure), |o| Str.contains(o.key, "fitness by sport"))
			List.map(Board.range_fams(at(30)), |f| f.fam) == ["Ride", "Run"]
				and List.map(Board.range_fams(at(60)), |f| f.fam) == ["Ride", "Run", "Rowing"]
				and (line(at(60)) == "fitness by sport: cycling 148.2, running 141.7, rowing 135.2" or (Board.narrow(sz.w) and Str.ends_with(line(at(60)), ", ...")))
				and List.len(owned(at(30))) == 1
				and List.all(owned(at(30)), |o| o.box.y + o.box.h <= (Board.geom(at(30))).top + 0.5)
				and List.all([30, 60], |r| List.all(owned(at(r)), |o| Labels.inside(o.box, Marks.room(Board.chart_card(at(r))))))
				and List.is_empty(Board.range_fams({ ..at(30), fam_fit: [] }))
				and List.is_empty(owned({ ..at(30), fam_fit: [] }))
				and List.is_empty(Board.range_fams({ ..at(30), data: [], days: [] }))
		},
	)
		and List.all(
			Gate.board_models,
			|f| {
				l = Board.fam_line(f.model, Gate.measure)
				fams = Board.range_fams(f.model)
				room = Board.fam_room(f.model, Gate.measure)
				List.is_empty(fams) or (Gate.measure(l, Board.fam_size, Prose) <= room and !(Str.ends_with(l, ", ..."))) or (Str.ends_with(l, ", ...") and List.len(Str.split_on(l, ", ")) <= List.len(fams))
			},
		)
}
