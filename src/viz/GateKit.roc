import rr.Text
import core.Bus
import core.Words
import core.Sports
import Chrome
import Db
import DisplayScale
import Labels
import Map
import Pane
import Scene
import Theme
import Ui

GateKit :: [].{
	# The ground every view's gate stands on: the headless faces the gate
	# measures with, the window sizes, the fixture athletes and their
	# history, the model every fixture starts from, and the judges that read
	# a scene.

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

	# the platform's built-in face, a second face the gate lays every view
	# out in, which runs wider than the brand faces the window draws in: a
	# 10 px atlas whose glyphs carry no advance, so each measures its width,
	# here for the printable ASCII range as Draw.read_builtin_font! reports
	# it; a code point outside the range measures as the platform's fallback
	# glyph, the space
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
	# window draws it: the default window at the default scale split at the
	# default, half each, and with the divider dragged to the views'
	# minimum, the narrowest share the panel allows; the smallest window;
	# the default window at 100% split at the default and at the views'
	# minimum; and a wide display at the default scale. Each carries the
	# views' share of it, a stacked title row's shift taken off its height,
	# and the coach's panel.
	panel_windows : List({ full : { w : F32, h : F32 }, views : { w : F32, h : F32 }, coach : Labels.Rect })
	panel_windows =
		List.map(
			[
				{ px: { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }, pct: DisplayScale.default_percent, split: Pane.default_split },
				{ px: { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }, pct: DisplayScale.default_percent, split: 0.0 },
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
		{ power: List.keep_if(hs, |h| Sports.class(h) == Endurance), pace: List.map(List.keep_if(hs, |h| List.contains(Sports.pace_target_families, h)), |h| "pace:${h}"), settings: [] }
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

	# a 20-minute value for a curve key: 250 W on a power curve; on a pace
	# curve the speed of a plausible pace over the family's own distance
	base_of : Str -> F32
	base_of = |key|
		if Str.starts_with(key, "pace:") {
			fam = Sports.canonical(Str.drop_prefix(Bus.curve_base(key), "pace:"))
			dist = Sports.pace_unit(fam).dist_m
			secs = if (dist >= 1000) 300 else if (dist >= 500) 115 else 95
			I64.to_f32(dist) * 1000.0 / I64.to_f32(secs)
		} else {
			250.0
		}

	round_i : F32 -> I64
	round_i = |v| F32.round_to_i64_try(v) ?? 0

	size_name : { w : F32, h : F32 } -> Str
	size_name = |sz| "${I64.to_str(round_i(sz.w))}x${I64.to_str(round_i(sz.h))}"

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
			trace_wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" },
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
			bests_off: 0,
			week_off: 0.0,
			trace_pan: 0.0,
			trace_cache: [],
			curve_days: 90,
			curve_family: "Ride",
			curve_shown: { fam: "Ride", days: 90 },
			curve_keys: { power: [], pace: [], settings: [] },
			est_power: [],
			curve_unbested: 0,
			curve_info: { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.False }, test: { value: 0.0, kind: "none", date: "none" }, thr: 0.0, thr_known: Bool.False, from_test: Bool.False, why: "", next: "", eff: Db.no_eff, bests: "compare", easy_only: Bool.False, span_note: "", other_place: 0 },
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
			last_focus: { view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, detail_day: "", sport: "", family: "", curve_family: "", curve_short: -1, map_id: -1, weather: "", sync_state: "", sync_new: 0, layers: "", pane: "", week: "", setting: "", text_size: -1 },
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
			icons: [],
			settings: Db.no_settings,
			set_ui: Ui.no_set_ui,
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
			seed: { seed: 0.0, first: "", age: 0 },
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
			rec_ext: "",
			key_note: { text: "", bad: Bool.False, at: 0 },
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
			coach_began: Ran,
			ctrl_tab: Bool.False,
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

	# the days up to the as-of day, as many as the window's series reads
	series_days : List(Str)
	series_days = List.join([
		List.map(seq(17), |d| "2026-08-${two(d + 14)}"),
		List.map(seq(30), |d| "2026-09-${two(d)}"),
		List.map(seq(31), |d| "2026-10-${two(d)}"),
		List.map(seq(12), |d| "2026-11-${two(d)}"),
	])

	# a seeded start on the first of series_days, 89 days before the as-of
	# day, so the seed still moves every day the series holds
	young_seed : Db.Seed
	young_seed = { seed: 50.0, first: "2026-08-15", age: 89 }

	# the label Chrome.seed_note writes for young_seed
	young_seed_label : Str
	young_seed_label = "fitness and fatigue start at 50.0 on 2026-08-15, seeded from the history's first four weeks"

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

	# the athlete's sport for a session slot, cycling through its families
	sport_at : Athlete, U64 -> Str
	sport_at = |a, i| {
		hs = athlete_heads(a)
		(List.get(hs, i % U64.max(1, List.len(hs)))) ?? "Ride"
	}

	# a day's sessions, named as the activity list names them, two on some
	# days and long enough to wrap the session column
	day_notes_of : Athlete -> List({ day : Str, note : Str })
	day_notes_of = |a| List.map_with_index(series_days, |day, i| { day, note: if (i % 3 == 0) "45 min ${sport_at(a, i)} with the Saturday group + Evening ${sport_at(a, i + 1)} around the lake" else "Morning ${sport_at(a, i)}" })

	# the Mondays the weeks tab charts, up to the as-of week, which is still
	# running
	week_starts : List(Str)
	week_starts = ["2026-08-24", "2026-08-31", "2026-09-07", "2026-09-14", "2026-09-21", "2026-09-28", "2026-10-05", "2026-10-12", "2026-10-19", "2026-10-26", "2026-11-02", "2026-11-09"]

	# the default window at the default scale, in logical units
	default_size : { w : F32, h : F32 }
	default_size = {
		l = DisplayScale.layout(DisplayScale.default_percent, { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) })
		{ w: l.w, h: l.h }
	}
}

# the gate's measure is the window's: the data face advances 10 of 24 px
# per code point, and the prose face reads its own advances
expect (GateKit.measure("abcd", 24.0, Data) - (4.0 * 10.0 + 3.0 * Text.default_spacing)).abs() < 0.01
expect (GateKit.measure("Stride", 24.0, Prose) - (10.0 + 6.0 + 7.0 + 3.0 + 11.0 + 10.0 + 5.0 * Text.default_spacing)).abs() < 0.01

# the fixtures cover every family, a pace family in imperial units, and a
# mixed athlete with a one-off sport outside every family
expect List.len(GateKit.athletes) == List.len(Sports.families) + List.len(Sports.pace_target_families) + 1
expect !(List.contains(List.join(List.map(Sports.families, |f| f.sports)), GateKit.rare))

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
expect GateKit.names_tss("74 tss this week") and GateKit.names_tss("'85 TSS'") and GateKit.names_tss("load (Tss)") and GateKit.names_tss("tss")
expect !(GateKit.names_tss("74 load this week")) and !(GateKit.names_tss("rtss 40")) and !(GateKit.names_tss("stress")) and !(GateKit.names_tss("tssb"))
expect GateKit.wording([{ key: "'62 min  85 tss'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == ["'62 min  85 tss' names a load TSS; the window says load"]
# ...and an internal term fails it beside its plain word, while the gloss
# that shows an acronym's meaning passes
expect GateKit.wording([{ key: "'CTL 46.0'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == ["'CTL 46.0' uses the internal term ctl"]
expect GateKit.wording([{ key: "'fitness (CTL) 46.0'", box: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, region: { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }]) == []

# the built-in face measures as Draw.read_builtin_font! does: the play title at
# 15 px is 412.5 px wide in both
expect (GateKit.builtin_measure("playback - every session at once, an hour in 30 seconds", 15.0, Prose) - 412.5).abs() < 0.01 and GateKit.size_name(GateKit.default_size) == "980x600"
