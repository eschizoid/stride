import rr.Color
import rr.Draw
import core.Fmt
import core.Load
import Chart
import Db
import Labels
import Marks
import Scene
import Segmented
import Theme
import Ui

Weeks :: [].{
	# The weeks tab. Time in zone (view 6) and weekly load (view 7) chart the
	# same twelve Monday weeks on the same x-axis, so they share one nav pill
	# and switch by chips in the header: zones (the default) and load. The
	# two view ids stay distinct, so a bus directive for either lands on this
	# tab in the matching mode and a capture is named for its mode. One week
	# is in focus across both modes: the hovered bar, else the one clicked,
	# and the header line reads it the same way in either mode.
	modes : List({ v : U8, label : Str })
	modes = [{ v: 6, label: "zones" }, { v: 7, label: "load" }]

	is_week : U8 -> Bool
	is_week = |v| v == 6 or v == 7

	# the pill a view lights: both modes light the zones pill
	group : U8 -> U8
	group = |v| if (is_week(v)) 6 else v

	# a click on the weeks pill keeps the mode on screen; from any other view
	# it opens the zones mode
	from_pill : U8, U8 -> U8
	from_pill = |pill, current| if (pill == 6 and is_week(current)) current else pill

	# the mode switch ending on the content's right edge, every view's
	# title row (Chrome.title_row), the mode on screen chosen (Segmented)
	control : U8, F32 -> Segmented.Control
	control = |view, win_w| Segmented.ending(Theme.right_edge(win_w), List.map(modes, |m| m.label), (List.find_first_index(modes, |m| m.v == view)) ?? List.len(modes))

	# the control's foot: a click below it lands on the bars
	chip_bottom : F32
	chip_bottom = Theme.chip_bottom

	# the view a click at (x, y) picks, or -1 when it misses every mode
	mode_at : F32, F32, F32 -> I64
	mode_at = |win_w, x, y|
		match Segmented.hit(control(6, win_w), x, y) {
			Ok(i) => (List.get(modes, i)).map_ok(|m| U8.to_i64(m.v)) ?? -1
			Err(_) => -1
		}

	# the switch's width, the one control on the title row
	switch_w : F32
	switch_w = Segmented.span(List.map(modes, |m| m.label))

	# ── the bar band both modes draw: twelve slots across the panel ──────
	# A gutter at the band's left holds the scale's labels, so a label never
	# shares a slot with a bar. Under the band two rows read every week the
	# same way: its date, then its figure.
	pad : F32
	pad = 36.0

	gutter : F32
	gutter = 68.0

	# the zones mode's slots: from right of the gutter inside its figure's
	# card padding to the card's inner right edge
	plot_left : F32
	plot_left = Theme.edge_l + Theme.card_pad + gutter

	plot_right : F32 -> F32
	plot_right = |win_w| Theme.right_edge(win_w) - Theme.card_pad

	bars_top : F32
	bars_top = 168.0

	bars_bot : F32 -> F32
	bars_bot = |win_h| win_h - 96.0

	# the two rows under the band: each week's date, then its figure
	date_row : F32 -> F32
	date_row = |win_h| bars_bot(win_h) + 10.0

	figure_row : F32 -> F32
	figure_row = |win_h| bars_bot(win_h) + 26.0

	# The span the slots share and the top of the band a pointer reads
	# them over. Each mode's figure sits in a card. The zones mode's slots
	# run from plot_left to plot_right. The load mode's run from load_left,
	# right of a gutter inside the card's padding wide enough for its zero
	# line's name, to the card's inner right edge, and its band starts at
	# load_top, under the card's key rows.
	Span : { left : F32, right : F32, top : F32 }

	span : U8, F32 -> Span
	span = |view, win_w| if (view == 7) { left: load_left, right: Theme.right_edge(win_w) - Theme.card_pad, top: load_top } else { left: plot_left, right: plot_right(win_w), top: bars_top - 44.0 }

	load_gutter : F32
	load_gutter = 88.0

	load_left : F32
	load_left = Theme.edge_l + Theme.card_pad + load_gutter

	# the load mode's readings: a row of tiles under the chip row, each a
	# value over its caption, card_pad inside every edge
	tiles_top : F32
	tiles_top = Theme.body_top

	tile_value : F32
	tile_value = 28.0

	tile_caption : F32
	tile_caption = 11.0

	tile_line_gap : F32
	tile_line_gap = 6.0

	tile_h : F32
	tile_h = 2.0 * Theme.card_pad + tile_value + tile_line_gap + tile_caption

	# the load mode's figure card under its tiles, and in it the key's row,
	# the note row under it, and the band's top under both
	load_card_top : F32
	load_card_top = tiles_top + tile_h + Theme.card_gap

	key_y : F32
	key_y = load_card_top + Theme.card_pad

	note_y : F32
	note_y = key_y + 16.0

	load_top : F32
	load_top = note_y + 26.0

	slot_w_in : Span, U64 -> F32
	slot_w_in = |sp, n| if (n == 0) (sp.right - sp.left) else (sp.right - sp.left) / U64.to_f32(n)

	slot_cx_in : Span, U64, U64 -> F32
	slot_cx_in = |sp, n, i| sp.left + (U64.to_f32(i) + 0.5) * slot_w_in(sp, n)

	bar_w_in : Span, U64 -> F32
	bar_w_in = |sp, n| F32.min(74.0, slot_w_in(sp, n) * 0.60)

	# the zones mode's slots
	slot_w : F32, U64 -> F32
	slot_w = |win_w, n| slot_w_in(span(6, win_w), n)

	slot_cx : F32, U64, U64 -> F32
	slot_cx = |win_w, n, i| slot_cx_in(span(6, win_w), n, i)

	# a bar's width in its slot
	bar_w : F32, U64 -> F32
	bar_w = |win_w, n| bar_w_in(span(6, win_w), n)

	# the slot under (x, y), counted over the band a bar and its value
	# occupy and the two rows under it, or -1 outside them
	slot_at_in : Span, F32, U64, F32, F32 -> I64
	slot_at_in = |sp, win_h, n, x, y|
		if n == 0 or y < sp.top or y > figure_row(win_h) + 10.0 or x < sp.left or x >= sp.right {
			-1
		} else {
			raw = F32.div_floor_by(x - sp.left, slot_w_in(sp, n))
			i = F32.round_to_i64_try(raw) ?? -1
			if (i >= 0 and i < (U64.to_i64_try(n) ?? 0)) i else -1
		}

	slot_at : F32, F32, U64, F32, F32 -> I64
	slot_at = |win_w, win_h, n, x, y| slot_at_in(span(6, win_w), win_h, n, x, y)

	# a week the series covers fewer than all seven days of is still running:
	# both modes draw it faded and mark it "so far"
	partial : I64 -> Bool
	partial = |days| days < 7

	# a week's bar among the twelve: the week in focus at full strength, the
	# running week faded, any other plain
	stress : Str, Str, I64 -> Chart.Stress
	stress = |wk, focus, days| if (wk == focus) Focus else if (partial(days)) Running else Plain

	# The load mode's weeks on screen: all twelve where each slot holds a
	# week's date with a label's gap, else the last few_weeks, each with
	# its date, value and load (few_caption says so). Six weeks still hold
	# the four-week window a fast build is read over and the last full week.
	ramp_shown : Ui.Model -> List(Db.RampWeek)
	ramp_shown = |model| if (ramp_all(model.win.w, List.len(model.weeks.ramp))) model.weeks.ramp else List.take_last(model.weeks.ramp, few_weeks)

	# whether every week's date fits its slot, at an advance per character
	# no data face exceeds
	ramp_all : F32, U64 -> Bool
	ramp_all = |win_w, n| n <= few_weeks or slot_w_in(span(7, win_w), n) >= 5.0 * 10.0 * 0.64 + 6.0

	few_weeks : U64
	few_weeks = 6

	few_caption : Str
	few_caption = "last 6 weeks - make the window wider for 12"

	# the week a mode's bars are keyed by, for each slot
	weeks_of : Ui.Model -> List(Str)
	weeks_of = |model| if (model.view == 7) (List.map(ramp_shown(model), |w| w.wk)) else List.map(model.weeks.zones, |w| w.wk)

	hovered_week : Ui.Model -> Str
	hovered_week = |model| {
		wks = weeks_of(model)
		i = slot_at_in(span(model.view, model.win.w), model.win.h, List.len(wks), model.mouse_x, model.mouse_y)
		if (i < 0) "" else (List.get(wks, I64.to_u64_try(i) ?? 0)).ok_or("")
	}

	# the week in focus: the hovered bar, else the one clicked, else none
	focus_week : Ui.Model -> Str
	focus_week = |model| {
		h = hovered_week(model)
		if (h != "") h else model.weeks.cursor
	}

	# a click on a bar picks its week; a click on the picked week drops it
	pick : Str, Str -> Str
	pick = |current, clicked| if (clicked == "" or clicked == current) "" else clicked

	# a week before the athlete's history: no load and no CTL yet, so
	# nothing about it was measured
	before_history : Db.RampWeek -> Bool
	before_history = |w| w.tss == 0 and w.ctl10 == 0 and w.ctl_start <= 0.0

	# a week's load as its column writes it: the whole load, or, under one
	# point, unscored when the week held a session and rest when it held
	# none, the rule core Load.day_load_text reads a day by; a week before
	# the athlete's history that held no session writes nothing
	load_text : Db.RampWeek -> Str
	load_text = |w|
		if (w.tss >= 1) Db.grouped(w.tss)
		else if (w.sessions > 0) Db.load_text(0.0, Bool.True)
		else if (before_history(w)) ""
		else Db.load_text(0.0, Bool.False)

	# The shared line for a week, its date written as on the axis, then the
	# hours of every session in it, the easy share of its polarized split and
	# the hours no heart rate could split; its load, read as the column reads
	# it (a week with none a rest week), with the part of it the engine
	# estimated at the athlete's median for the sport (Db.RampWeek's `est`)
	# when it holds any, and the load that would have held fitness beside it;
	# then the week's change in fitness and, once judged, its four weeks'
	# average (ADR 0031). Each part comes only when its mode has the week,
	# and the load and fitness only for a week inside the athlete's history:
	# "week of 12-14: 1.3 h, 50% easy, load 72 (a load of 141 holds
	# fitness); fitness -1.5, +0.0 a week over 4 weeks".
	week_line : Str, List(Db.ZoneWeek), List(Db.RampWeek) -> Str
	week_line = |wk, zws, rws| joined(week_parts(wk, zws, rws))

	# one part of the week's line and what stands before it
	Part : { sep : Str, text : Str }

	# the week's line as its parts, the date first, so a line with no room
	# for all of them keeps the first ones (fit_parts)
	week_parts : Str, List(Db.ZoneWeek), List(Db.RampWeek) -> List(Part)
	week_parts = |wk, zws, rws| {
		z = List.first(List.keep_if(zws, |w| w.wk == wk))
		r = List.first(List.keep_if(rws, |w| w.wk == wk and !(before_history(w))))
		zone = match z {
			Ok(zw) => [zone_part(zw)]
			Err(_) => []
		}
		load = match r {
			Ok(rw) => {
				amount = if (rw.tss >= 1 and rw.est > 0) "load ${Db.grouped(rw.tss)}, ${Db.grouped(rw.est)} of it estimated" else if (rw.tss >= 1) "load ${Db.grouped(rw.tss)}" else if (rw.sessions > 0) "load ${load_text(rw)}" else "a rest week"
				["${amount} (a load of ${Db.grouped(F64.round_to_i64_try(Load.hold(rw.ctl_start, rw.days)) ?? 0)} holds fitness)"]
			}
			Err(_) => []
		}
		fit = match r {
			Ok(rw) => [Str.join_with(List.concat(["fitness ${Fmt.tenths_signed(rw.ramp10)}"], four_part(rw)), ", ")]
			Err(_) => []
		}
		body = List.concat(zone, load)
		List.join([
			[{ sep: "", text: "week of ${week_label(wk)}" }],
			List.map_with_index(body, |t, i| { sep: if (i == 0) ": " else ", ", text: t }),
			List.map(fit, |t| { sep: if (List.is_empty(body)) ": " else "; ", text: t }),
		])
	}

	# parts written out, each after what stands before it
	joined : List(Part) -> Str
	joined = |parts| List.fold(parts, "", |acc, p| "${acc}${p.sep}${p.text}")

	# a judged week's four-week average, as core Load writes it, "a fast
	# build" past its band; a week whose four weeks begin before the history
	# writes none (ADR 0031)
	four_part : Db.RampWeek -> List(Str)
	four_part = |rw|
		match rw.four {
			Judged(avg) => [Load.four_weeks_text(avg)]
			Unjudged => []
		}

	# a week's part of the header line: every session's hours, then the easy
	# share of its split, "so far" while it runs, the hours of its sessions
	# split against an unjudged threshold, whose split is not known, the hours of
	# its sessions with no heart rate to split, and the hours of strength,
	# yoga and pilates the split leaves out; a week with time and no split
	# says why, not known, no heart rate or no endurance time
	zone_part : Db.ZoneWeek -> Str
	zone_part = |zw| {
		itot = zw.easy + zw.moderate + zw.hard
		easy_pct = I64.to_str((Fmt.shares(zw.easy, zw.moderate, zw.hard)).easy)
		unknown = if (zw.unjudged_s > 0) ", ${hours(zw.unjudged_s)} not known" else ""
		lifted = if (zw.lift_s > 0) ", ${hours(zw.lift_s)} strength and mobility" else ""
		extras = "${unknown}${if (zw.no_hr_s > 0) ", ${hours(zw.no_hr_s)} no heart rate" else ""}${lifted}"
		if (zw.secs <= 0 and itot <= 0) "no easy, moderate or hard time"
		else if (itot <= 0 and zw.unjudged_s > 0) "${hours(zw.secs)}, how hard not known${lifted}"
		else if (itot <= 0 and zw.no_hr_s > 0) "${hours(zw.secs)}, no heart rate"
		else if (itot <= 0) "${hours(zw.secs)}, no easy, moderate or hard time"
		else if (zw.days < 7) "${hours(week_secs(zw))}, ${easy_pct}% easy so far${extras}, ${I64.to_str(zw.days)} of 7 days"
		else "${hours(week_secs(zw))}, ${easy_pct}% easy${extras}"
	}

	# the seconds a week's hours count: every session's moving time, and
	# never fewer than the split it holds, whose zone seconds a recording
	# can carry past its moving time
	week_secs : Db.ZoneWeek -> I64
	week_secs = |zw| I64.max(zw.secs, zw.easy + zw.moderate + zw.hard)

	hours : I64 -> Str
	hours = |secs| "${tenths_of_hour(secs)} h"

	# seconds as hours to the nearest tenth, unitless: the rounding the CLI
	# prints hours with (core Fmt.hours_tenths)
	tenths_of_hour : I64 -> Str
	tenths_of_hour = Fmt.hours_tenths

	# the control's shapes; its labels are fixed text in each mode's scene
	draw_chips! : Ui.Model, Draw.Frame => {}
	draw_chips! = |model, frame| Marks.draw!(frame, Segmented.shapes(control(model.view, model.win.w), model.mouse_x, model.mouse_y))

	# each mode's label inside its segment, the one on screen lit
	chip_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	chip_texts = |model, measure| Segmented.texts(control(model.view, model.win.w), measure, [])

	chip_marks : F32 -> List(Labels.Mark)
	chip_marks = |win_w| Segmented.marks(control(6, win_w))

	# the header row under the chips: the week in focus, read from both
	# modes, or nothing with no week in focus; on a narrow window, the
	# line's parts that fit left of the card
	focus_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	focus_texts = |model, measure| {
		wk = focus_week(model)
		parts = week_parts(wk, model.weeks.zones, model.weeks.ramp)
		shown = if (narrow(model.win.w)) fit_parts(measure, parts, 12.0, (card_box(model.win.w)).x - card_gap - pad) else joined(parts)
		if (wk == "") [] else [Scene.fixed(measure, Scene.data(shown, 12.0, Theme.ink), { x: pad, y: 96.0, align: Left }, Labels.panel(model.win))]
	}

	# the longest run of a line's parts, from its first, written out, that
	# fits a width; the first part alone when none more fits
	fit_parts : Scene.Measure, List(Part), F32, F32 -> Str
	fit_parts = |measure, parts, size, room| {
		(
			List.fold(
				List.map_with_index(parts, |_p, i| i + 1),
				{ t: joined(List.take_first(parts, 1)), open: Bool.True },
				|acc, n| {
					t = joined(List.take_first(parts, n))
					if (acc.open and measure(t, size, Data) <= room) { t, open: Bool.True } else { ..acc, open: Bool.False }
				},
			)
		).t
	}

	# the room at the header's right, ending on the content's right edge,
	# that the zones mode's header line keeps clear of on a narrow window;
	# narrower on a tight window
	card_box : F32 -> Labels.Rect
	card_box = |win_w| {
		w = if (tight(win_w)) tight_card_w else 260.0
		{ x: Theme.right_edge(win_w) - w, y: 60.0, w, h: 64.0 }
	}

	# the room kept between the header line and that room
	card_gap : F32
	card_gap = 12.0

	# ── the narrow layouts ─────────────────────────────────────────────────
	# Beside the coach panel the tab is narrower than Full (Theme.width).
	# There the header line keeps the parts that fit left of the room at the
	# header's right, an empty tab's line wraps to the panel, a row under the
	# bars too wide for its slot drops, and the load mode's note takes the
	# row under its key; the mode's title and the load mode's second reading
	# drop (tight, the same breakpoint).
	narrow : F32 -> Bool
	narrow = |win_w| !(Theme.full(win_w))

	tight : F32 -> Bool
	tight = |win_w| !(Theme.full(win_w))

	tight_card_w : F32
	tight_card_w = 210.0

	# a line wrapped between words to a width in the data face: each line
	# takes the most words that fit, and a word wider than the width stands
	# on a line of its own
	wrap_to : Scene.Measure, Str, F32, F32 -> List(Str)
	wrap_to = |measure, s, size, room| {
		words = List.keep_if(Str.split_on(s, " "), |w| w != "")
		last = List.fold(
			words,
			{ done: [], cur: "" },
			|acc, w|
				if (acc.cur == "") { ..acc, cur: w }
				else if (measure("${acc.cur} ${w}", size, Data) <= room) { ..acc, cur: "${acc.cur} ${w}" }
				else { done: List.append(acc.done, acc.cur), cur: w },
		)
		if (last.cur == "") last.done else List.append(last.done, last.cur)
	}

	# an empty tab's line at y: whole on a window at least the smallest
	# window's width, else wrapped to the panel, a line under the last
	empty_texts : Ui.Model, Scene.Measure, Str, F32, F32 -> List(Labels.Label(Scene.Item))
	empty_texts = |model, measure, s, size, y| {
		panel = Labels.panel(model.win)
		lines = if (narrow(model.win.w)) wrap_to(measure, s, size, panel.x + panel.w - pad) else [s]
		List.map_with_index(lines, |l, i| Scene.fixed(measure, Scene.data(l, size, Theme.ink_muted), { x: pad, y: y + U64.to_f32(i) * (size + 4.0), align: Left }, panel))
	}

	# the date a week's slot names under its bar, month and day
	week_label : Str -> Str
	week_label = |wk| Str.from_utf8_lossy(List.drop_first(Str.to_utf8(wk), 5))
}

expect Weeks.partial(6) and !Weeks.partial(7)
expect Weeks.group(6) == 6 and Weeks.group(7) == 6 and Weeks.group(4) == 4
expect Weeks.from_pill(6, 7) == 7 and Weeks.from_pill(6, 1) == 6 and Weeks.from_pill(8, 7) == 8
# the switch ends on the content's right edge at every width, and a
# click picks the segment under it: zones at its left end, load at its
# right; above, below and left of it picks none. The mode on screen is
# the one chosen.
expect List.all(
	[432.0, 500.0, 980.0, 1470.0],
	|ww| {
		c = Weeks.control(6, ww)
		Segmented.end(c) == Theme.right_edge(ww) and c.box.w == Weeks.switch_w
			and Weeks.mode_at(ww, c.box.x + 1.0, 70.0) == 6 and Weeks.mode_at(ww, Segmented.end(c) - 1.0, 70.0) == 7
			and Weeks.mode_at(ww, c.box.x + 1.0, 100.0) == -1 and Weeks.mode_at(ww, c.box.x - 1.0, 70.0) == -1
	},
)
expect List.map((Weeks.control(7, 980.0)).segs, |s| s.on) == [Bool.False, Bool.True]
# twelve slots inside the zones card over a 980-wide panel, 67 wide from
# 120 to 924: the first and last slot, the gutter, the header, the rows
# under the band, below them, and no weeks
expect Weeks.slot_at(980.0, 600.0, 12, 121.0, 300.0) == 0 and Weeks.slot_at(980.0, 600.0, 12, 186.0, 300.0) == 0 and Weeks.slot_at(980.0, 600.0, 12, 188.0, 300.0) == 1
expect Weeks.slot_at(980.0, 600.0, 12, 923.0, 300.0) == 11 and Weeks.slot_at(980.0, 600.0, 12, 925.0, 300.0) == -1
expect Weeks.slot_at(980.0, 600.0, 12, 118.0, 300.0) == -1 and Weeks.slot_at(980.0, 600.0, 12, 400.0, 100.0) == -1 and Weeks.slot_at(980.0, 600.0, 0, 400.0, 300.0) == -1
expect Weeks.slot_at(980.0, 600.0, 12, 400.0, 534.0) == 4 and Weeks.slot_at(980.0, 600.0, 12, 400.0, 541.0) == -1
# picking a week, picking another, and clicking the picked one again
expect Weeks.pick("", "2026-11-02") == "2026-11-02" and Weeks.pick("2026-11-02", "2026-10-26") == "2026-10-26" and Weeks.pick("2026-11-02", "2026-11-02") == "" and Weeks.pick("2026-11-02", "") == ""
# one line reads the week from both modes, its date as the axis writes it,
# its load beside the load that holds fitness, then its change in fitness
# and its four weeks' average once judged; a week only one mode has gets
# only that mode's parts
expect {
	zw = [{ wk: "2026-11-02", days: 7, z1: 3600, z2: 18000, z3: 3600, z4: 0, z5: 0, easy: 21600, moderate: 3600, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }]
	rw = [{ wk: "2026-11-02", days: 7, tss: 393, ctl10: 496, ramp10: 10, ctl_start: 48.6, sessions: 1, est: 0, four: Unjudged }]
	Weeks.week_line("2026-11-02", zw, rw) == "week of 11-02: 7.0 h, 85% easy, load 393 (a load of 340 holds fitness); fitness +1.0"
		and Weeks.week_line("2026-11-02", [], rw) == "week of 11-02: load 393 (a load of 340 holds fitness); fitness +1.0"
		and Weeks.week_line("2026-11-02", [], List.map(rw, |w| { ..w, est: 1200, tss: 1393 })) == "week of 11-02: load 1,393, 1,200 of it estimated (a load of 340 holds fitness); fitness +1.0"
		and Weeks.week_line("2026-11-02", zw, List.map(rw, |w| { ..w, four: Judged(0.0) })) == "week of 11-02: 7.0 h, 85% easy, load 393 (a load of 340 holds fitness); fitness +1.0, +0.0 a week over 4 weeks"
}
# a week still running is held to its elapsed days, in the line as on the bar
expect {
	zw = [{ wk: "2026-11-09", days: 3, z1: 0, z2: 7200, z3: 0, z4: 0, z5: 0, easy: 7200, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }]
	rw = [{ wk: "2026-11-09", days: 3, tss: 120, ctl10: 495, ramp10: -5, ctl_start: 50.0, sessions: 1, est: 0, four: Unjudged }]
	Weeks.week_line("2026-11-09", zw, rw) == "week of 11-09: 2.0 h, 100% easy so far, 3 of 7 days, load 120 (a load of 150 holds fitness); fitness -0.5"
}
# a week before the athlete's history reads no load, no holding load and no
# fitness change, none of which was measured
expect {
	pre = { wk: "2026-11-02", days: 7, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0, est: 0, four: Unjudged }
	Weeks.week_line("2026-11-02", [], [pre]) == "week of 11-02" and Weeks.before_history(pre) and !(Weeks.before_history({ ..pre, ctl10: 1 }))
}
# a week's load is never a measured-looking 0: a running week whose one
# session scored no load, a new athlete's lift, reads unscored under its
# date and "load unscored" in its header line; a week in history with no
# session reads rest; a week before history writes nothing unless it held
# a session; a scored week writes its load, grouped
expect {
	lift = { wk: "2026-12-07", days: 3, tss: 0, ctl10: 11, ramp10: -1, ctl_start: 1.2, sessions: 1, est: 0, four: Unjudged }
	Weeks.load_text(lift) == "unscored"
		and Str.contains(Weeks.week_line("2026-12-07", [], [lift]), "load unscored")
		and !(Str.contains(Weeks.week_line("2026-12-07", [], [lift]), "0 load"))
		and Weeks.load_text({ ..lift, sessions: 0 }) == "rest"
		and Weeks.load_text({ ..lift, ctl10: 0, ctl_start: 0.0, sessions: 0, est: 0 }) == ""
		and Weeks.load_text({ ..lift, ctl10: 0, ctl_start: 0.0 }) == "unscored"
		and Weeks.load_text({ ..lift, tss: 1316 }) == "1,316"
}
# a week of lifting alone has no polarized time to share
expect {
	zw = [{ wk: "2026-11-16", days: 7, z1: 1800, z2: 1800, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }]
	Weeks.week_line("2026-11-16", zw, []) == "week of 11-16: no easy, moderate or hard time"
}
# the week in focus stands at full strength whether or not it is running;
# else the running week is faded and a finished one plain
expect Weeks.stress("2026-11-30", "2026-11-30", 3) == Focus and Weeks.stress("2026-11-30", "", 3) == Running and Weeks.stress("2026-11-23", "2026-11-30", 7) == Plain

# a narrow window's header line keeps the parts that fit and its empty
# line wraps between words; the smallest window is neither narrow nor
# tight, the views beside the coach in the default window are narrow, and
# beside it in the smallest window they are tight
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	parts = [{ sep: "", text: "wk of 2026-11-09" }, { sep: ": ", text: "7.0 h" }, { sep: ", ", text: "393 load" }]
	Weeks.fit_parts(m, parts, 10.0, 100.0) == "wk of 2026-11-09"
		and Weeks.fit_parts(m, parts, 10.0, 130.0) == "wk of 2026-11-09: 7.0 h"
		and Weeks.fit_parts(m, parts, 10.0, 1000.0) == "wk of 2026-11-09: 7.0 h, 393 load"
		and Weeks.wrap_to(m, "aa bb cc", 10.0, 25.0) == ["aa bb", "cc"]
		and !(Weeks.narrow(980.0)) and !(Weeks.tight(980.0)) and Weeks.narrow(923.0) and Weeks.tight(923.0) and Weeks.tight(632.0)
		and (Weeks.card_box(980.0)).w == 260.0 and (Weeks.card_box(632.0)).w == Weeks.tight_card_w
}
