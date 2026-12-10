import rr.Color
import rr.Draw
import core.Units
import Career
import Chart
import Chrome
import Db
import Labels
import Marks
import Scene
import Scroll
import Theme
import Trace
import Ui
import Wrap

Strength :: [].{
	# The strength view. Its headline is per lift, the heaviest weight each
	# exercise moved on each day it was trained, because that is where getting
	# stronger shows; tonnage counts volume, and it rises and falls with how
	# many sessions had their sets logged, so it is a small secondary chart
	# that always shows its coverage. Beside the lifts: the latest session's
	# sets and twelve weeks of strength sessions split by whether their sets
	# were logged.

	Dir : [Up, Flat, Down]

	# a lift moved when its latest heaviest weight differs from its first by
	# more than 2%: a plate or dumbbell step is larger than that, a rounding
	# difference between sources is smaller
	direction : List(Db.LiftPt) -> Dir
	direction = |pts|
		match (List.first(pts), List.last(pts)) {
			(Ok(a), Ok(b)) => if (b.kg > a.kg * 1.02) Up else if (b.kg < a.kg * 0.98) Down else Flat
			_ => Flat
		}

	# a month counts as measured when at least half its strength sessions have
	# sets; below that its tonnage says more about logging than lifting
	measured : Db.TonMonth -> Bool
	measured = |m| m.total > 0 and m.covered * 2 >= m.total

	month_name : Str -> Str
	month_name = |ym| {
		mm = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(ym), 5))
		names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
		i = match U64.from_str(mm) {
			Ok(n) if n >= 1 and n <= 12 => n - 1
			_ => 99
		}
		(List.get(names, i)).ok_or(ym)
	}

	# a weight and a month's volume in the view's unit, by the rules `stride
	# strength` prints the same numbers with (core Units)
	weight_label : [Metric, Imperial], F64 -> Str
	weight_label = Units.mass_label

	ton_label : [Metric, Imperial], F64 -> Str
	ton_label = Units.tonnage_label

	# one stored set run, the trace's set line in this view's unit
	set_text : [Metric, Imperial], Db.SetRow -> Str
	set_text = |mass, r| {
		shape = if (r.hold_s > 0) "${I64.to_str(r.sets)}x${I64.to_str(r.hold_s)}s hold" else "${I64.to_str(r.sets)}x${I64.to_str(r.reps)}"
		w = if (r.kg > 0.0) " @ ${weight_label(mass, r.kg)}" else ""
		name = (List.first(Wrap.fit(r.exercise, 28, 1))).ok_or("")
		"${name}  ${shape}${w}"
	}

	# the muted line under the shown session naming newer sessions that have
	# no sets stored
	unlogged_note : List(Db.Unlogged) -> Str
	unlogged_note = |us|
		match us {
			[] => ""
			[u] => "newer, no sets logged: ${u.day}"
			_ => "newer, no sets logged: ${Str.join_with(List.map(us, |u| u.day), ", ")}"
		}

	# the captions under the tonnage chart: the last complete month and the
	# month in progress, each with its coverage, one per fixed text row, so no
	# value label can land on another and each fits the narrow column. A
	# month with no sets logged has no tonnage, and says so rather than a 0
	tonnage_caption : [Metric, Imperial], List(Db.TonMonth) -> List(Str)
	tonnage_caption = |units, ms| {
		done = List.keep_if(ms, |m| !(m.partial))
		cur = List.keep_if(ms, |m| m.partial)
		part = |m, tail| {
			amount = if (m.covered > 0) ton_label(units, m.kg) else "no tonnage"
			"${month_name(m.month)} ${amount}${tail}, ${I64.to_str(m.covered)}/${I64.to_str(m.total)} logged"
		}
		a = match List.last(done) {
			Ok(m) => [part(m, "")]
			Err(_) => []
		}
		b = match List.last(cur) {
			Ok(m) => [part(m, " so far")]
			Err(_) => []
		}
		List.concat(a, b)
	}

	# a lift's first and latest weights; a lift logged on one day has its one
	# weight and says it is the first day, the reason it has no direction
	lift_values : [Metric, Imperial], List(Db.LiftPt) -> Str
	lift_values = |units, pts|
		match pts {
			[] => ""
			[p] => "${weight_label(units, p.kg)}, first day"
			_ =>
				match (List.first(pts), List.last(pts)) {
					(Ok(a), Ok(b)) => "${weight_label(units, a.kg)} to ${weight_label(units, b.kg)}"
					_ => ""
				}
		}

	# a lift logged on one day: one point, so no line and no direction
	first_day : Db.Lift -> Bool
	first_day = |l| List.len(l.points) == 1

	# an F64 ratio drawn in F32 screen space, to four decimals
	f32 : F64 -> F32
	f32 = |v| I64.to_f32(F64.round_to_i64_try(v * 10000.0) ?? 0) / 10000.0

	# the vertical span a lift's sparkline scales to: its own range, but never
	# less than 15% of its heaviest weight, so the rounding between sources
	# (11.3 kg logged, 11.34 kg pasted, both 25 lb) stays a flat line instead
	# of a cliff
	spark_span : F64, F64 -> F64
	spark_span = |lo, hi| F64.max(hi - lo, F64.max(hi * 0.15, 0.001))

	row_h : F32
	row_h = 26.0

	# the lifts list starts here and scrolls (Scroll) when its rows outgrow
	# its room, which runs down to the `more below` line over the hint row,
	# so the list fills the view's height
	lift_top : F32
	lift_top = 108.0

	# where the list's room ends above the window's bottom: the `more below`
	# line, which keeps above the gauge's "level" and clear of its column,
	# and the hint row
	lift_foot : F32
	lift_foot = 68.0

	lift_room : F32 -> F32
	lift_room = |win_h| (win_h - lift_foot - lift_top).max(row_h)

	# the last offset the lifts list may scroll to
	lifts_last : Ui.Model -> U64
	lifts_last = |model| Scroll.last_offset(row_heights(Scene.measure_of(model), model.strength.lifts), lift_room(model.win.h))

	# the left column holds the lifts; its width is a share of the window so
	# the right column keeps room for a set line at the minimum width
	left_w : F32 -> F32
	left_w = |win_w| win_w * 0.55

	strength_c : Color.Rgba
	strength_c = Theme.strength_c

	# The tonnage chart draws from the second finished month: the month in
	# progress is left off it, so with fewer than two finished months there
	# is no line, and the chart's place says so in words, as the career view
	# says a one-month history.
	finished : List(Db.TonMonth) -> U64
	finished = |ms| List.count_if(ms, |m| !(m.partial))

	ton_charted : List(Db.TonMonth) -> Bool
	ton_charted = |ms| finished(ms) >= 2

	ton_short_text : U64 -> Str
	ton_short_text = |n| if (n == 0) "no finished month yet - the chart draws from the second" else "one finished month so far - the chart draws from the second"

	# The weeks chart's heading and its key on the heading's row: a swatch
	# in each part's colour as the stacks draw it, then the part's name,
	# the next swatch 14px past the name's end.
	weeks_heading : Str
	weeks_heading = "sessions a week:"

	weeks_key : Scene.Measure, F32, F32 -> List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 })
	weeks_key = |measure, x, y|
		List.fold(
			[{ name: "with sets", role: Strength }, { name: "without", role: Compare }],
			{ at: x + measure(weeks_heading, 12.0, Data) + 12.0, row: [] },
			|acc, k| {
				text_x = acc.at + Theme.swatch + 4.0
				{ at: text_x + measure(k.name, 12.0, Data) + 14.0, row: List.append(acc.row, { name: k.name, role: k.role, swatch: Marks.swatch_box(acc.at, y + 1.0), text_x }) }
			},
		).row

	# a month the tonnage chart plots: a finished month with sets logged. A
	# month with none has no tonnage to show, so it is a gap and never a
	# zero, and the month in progress is a part of a month, which reads as a
	# fall beside whole ones; the caption row carries it "so far"
	plotted : Db.TonMonth -> Bool
	plotted = |m| !(m.partial) and m.covered > 0

	# The tonnage joins, as runs of one kind each, between two plotted months
	# side by side: Solid when both are measured, Thin otherwise. A month
	# that is not plotted breaks the line, and a run shares its end point
	# with the next when the two meet at a plotted month.
	Join : [Solid, Thin]

	join_runs : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ kind : Join, pts : List(Labels.Pt) })
	join_runs = |ms, at|
		(
			List.fold(
				List.map_with_index(List.drop_first(ms, 1), |m, i| { m, i }),
				{ runs: [], open: Bool.False },
				|acc, e| {
					prev = (List.get(ms, e.i)) ?? e.m
					if plotted(prev) and plotted(e.m) {
						kind = if (measured(prev) and measured(e.m)) Solid else Thin
						b = at(e.i + 1, e.m.kg)
						match List.last(acc.runs) {
							Ok(r) if acc.open and r.kind == kind => { runs: List.append(List.drop_last(acc.runs, 1), { kind, pts: List.append(r.pts, b) }), open: Bool.True }
							_ => { runs: List.append(acc.runs, { kind, pts: [at(e.i, prev.kg), b] }), open: Bool.True }
						}
					} else {
						{ runs: acc.runs, open: Bool.False }
					}
				},
			)
		).runs

	title_text : Str
	title_text = "lifts - the heaviest weight each lift moved, newest on the right"

	hint_text : Str
	hint_text = "wheel or up/down scroll   TAB weeks   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# ── the layout the drawing, the scene and the gate share ───────────────
	# Each lift row: its name in a column at the left, then its sparkline,
	# its direction mark and its first and latest weights, all centred on
	# the row's midline, the middle of its name. The name column is as wide
	# as the longest name, up to name_cap, so the sparkline gives up only
	# the room the names need; a name wider than the cap wraps onto more
	# lines and its row grows to hold them. No name is ever cut.
	name_left : F32
	name_left = 36.0

	name_size : F32
	name_size = 12.0

	name_pitch : F32
	name_pitch = 15.0

	# the sparkline's last point, and the narrowest the sparkline may be
	spark_right : F32
	spark_right = 326.0

	spark_least : F32
	spark_least = 48.0

	# the room between the names and the sparkline
	name_gap : F32
	name_gap = 12.0

	name_cap : F32
	name_cap = spark_right - spark_least - name_gap - name_left

	# the sparkline's height: its lightest point this far below the
	# midline's band top, its heaviest at the top
	spark_h : F32
	spark_h = 14.0

	name_w : Scene.Measure, List(Db.Lift) -> F32
	name_w = |measure, lifts| F32.min(name_cap, List.fold(lifts, 0.0, |a, l| F32.max(a, measure(l.exercise, name_size, Data))))

	# a name's lines in a column `w` wide: the whole name when it fits,
	# else wrapped at the widest byte count whose every line fits; words
	# are only split when one alone is wider than the column
	name_lines : Scene.Measure, Str, F32 -> List(Str)
	name_lines = |measure, name, w| fit_lines(measure, name, w, Str.count_utf8_bytes(name))

	fit_lines : Scene.Measure, Str, F32, U64 -> List(Str)
	fit_lines = |measure, name, w, n| {
		lines = Wrap.wrap(name, n)
		if (n <= 1 or List.all(lines, |l| measure(l, name_size, Data) <= w)) lines else fit_lines(measure, name, w, n - 1)
	}

	# a row's height for a name on `lines` lines
	row_height : U64 -> F32
	row_height = |lines| row_h + U64.to_f32(lines - (if (lines == 0) 0 else 1)) * name_pitch

	# a row's midline below its top, for a name on `lines` lines
	midline : U64 -> F32
	midline = |lines| (name_size + U64.to_f32(lines - (if (lines == 0) 0 else 1)) * name_pitch) / 2.0

	# The sparkline's heights for a lift's weights on a row whose midline
	# is at `mid`: the series' own range centred on the midline, so a flat
	# series runs along it and a full range spans spark_h around it.
	spark_ys : List(F64), F32 -> List(F32)
	spark_ys = |kgs, mid| {
		lo = List.fold(kgs, 1000000.0, |a, k| F64.min(a, k))
		hi = List.fold(kgs, 0.0, |a, k| F64.max(a, k))
		span = spark_span(lo, hi)
		top = f32((hi - lo) / span)
		List.map(kgs, |k| mid - (f32((k - lo) / span) - top / 2.0) * spark_h)
	}

	# A lift row's chart: its sparkline from spark_x to spark_right in
	# lifting's colour, straight from day to day since each point is a
	# day's heaviest weight, the small end dot of a sparkline on its last
	# point, and the direction mark at arrow_x centred on the row's
	# midline, the height its weights text is centred on: up improved, down
	# the alarm, level no verdict (Chart.trend_role). A lift logged on one
	# day is its one point alone, at spark_right on the midline where every
	# other lift's newest point sits, a data-sized dot so it reads as a
	# point and not the end of a missing line.
	lift_series : F32, Row -> List(Chart.Series)
	lift_series = |spark_x, r| {
		kgs = List.map(r.l.points, |p| p.kg)
		n = List.len(kgs)
		sw = spark_right - spark_x
		px = |i| spark_x + (if (n <= 1) 0.0 else U64.to_f32(i) * sw / U64.to_f32(n - 1))
		pts = List.map2(List.map_with_index(kgs, |_k, i| px(i)), spark_ys(kgs, r.mid), |x, y| { x, y })
		if (n == 0) [] else if (first_day(r.l)) [Dots({ pts: [lone_pt(r.mid)], size: Changed, role: Strength })] else [
			Line({ pts, role: Strength, how: Straight }),
			Dots({ pts: List.take_last(pts, 1), size: End, role: Strength }),
			Trend({ x: arrow_x, y: r.mid, dir: direction(r.l.points) }),
		]
	}

	lift_shapes : F32, Row -> List(Marks.Shape)
	lift_shapes = |spark_x, r| Chart.shapes(lift_series(spark_x, r))

	# every lift's row height, in order
	# every lift's name on its lines, wrapped once for the column they share
	Layout : { w : F32, lines : List(List(Str)) }

	layout : Scene.Measure, List(Db.Lift) -> Layout
	layout = |measure, lifts| {
		w = name_w(measure, lifts)
		{ w, lines: List.map(lifts, |l| name_lines(measure, l.exercise, w)) }
	}

	row_heights : Scene.Measure, List(Db.Lift) -> List(F32)
	row_heights = |measure, lifts| List.map((layout(measure, lifts)).lines, |ls| row_height(List.len(ls)))

	Row : { l : Db.Lift, y : F32, lines : List(Str), mid : F32 }

	Shown : { rows : List(Row), off : U64, n_shown : U64, spark_x : F32, at : { x : F32, top : F32, bottom : F32, hint_x : F32 } }

	# the lifts on screen from the scroll offset, each with its row's top,
	# its name's lines and its midline; the name column and the
	# sparkline's left end; and where the scrollbar and its hints sit. Every
	# name is wrapped once here, and a frame computes this once and hands
	# it to the drawing and the text.
	shown_lifts : Ui.Model, Scene.Measure -> Shown
	shown_lifts = |model, measure| {
		lifts = model.strength.lifts
		lay = layout(measure, lifts)
		hs = List.map(lay.lines, |ls| row_height(List.len(ls)))
		room = lift_room(model.win.h)
		off = model.lifts_off.min(Scroll.last_offset(hs, room))
		n_shown = Scroll.shown(hs, off, room)
		rows = List.fold(
			List.map2(List.take_first(List.drop_first(lifts, off), n_shown), List.take_first(List.drop_first(lay.lines, off), n_shown), |l, lines| { l, lines }),
			{ y: lift_top, out: [] },
			|acc, e| { y: acc.y + row_height(List.len(e.lines)), out: List.append(acc.out, { l: e.l, y: acc.y, lines: e.lines, mid: acc.y + midline(List.len(e.lines)) }) },
		)
		{
			rows: rows.out,
			off,
			n_shown,
			spark_x: name_left + lay.w + name_gap,
			at: { x: 36.0 + left_w(model.win.w) - 6.0, top: lift_top, bottom: lift_top + room, hint_x: Chrome.gauge_col_w + Chrome.gauge_gap },
		}
	}
	# a lift row's sparkline, last dot included, and its direction mark,
	# around the row's midline
	spark_box : F32, F32 -> Labels.Rect
	spark_box = |spark_x, mid| {
		reach = spark_h / 2.0 + Marks.dot_r(End)
		{ x: spark_x - Theme.line_w, y: mid - reach, w: spark_right + Marks.dot_r(End) - (spark_x - Theme.line_w), h: 2.0 * reach }
	}

	# a one-day lift's point, and the box its dot covers
	lone_pt : F32 -> Marks.Pt
	lone_pt = |mid| { x: spark_right, y: mid }

	lone_box : F32 -> Labels.Rect
	lone_box = |mid| {
		r = Marks.dot_r(Data)
		{ x: spark_right - r, y: mid - r, w: 2.0 * r, h: 2.0 * r }
	}

	# the direction mark's left edge; the mark is 10 wide and 7 tall
	arrow_x : F32
	arrow_x = 336.0

	arrow_box : F32 -> Labels.Rect
	arrow_box = |mid| { x: arrow_x - 1.0, y: mid - 5.5, w: 12.0, h: 11.0 }

	# the weights' left edge
	values_x : F32
	values_x = 354.0

	# the right column: the latest session, then the weeks, then tonnage
	right_x : F32 -> F32
	right_x = |win_w| 36.0 + left_w(win_w) + 24.0

	right_w : F32 -> F32
	right_w = |win_w| win_w - right_x(win_w) - 40.0

	# Below the latest session card sit the weeks chart and then tonnage, each
	# placed from the top of the weeks heading, which the card decides
	bars_top : F32 -> F32
	bars_top = |weeks_top| weeks_top + 22.0

	bars_h : F32
	bars_h = 56.0

	ton_top : F32 -> F32
	ton_top = |weeks_top| bars_top(weeks_top) + bars_h + 34.0

	# the tonnage chart's top and bottom, and whether the window leaves it
	# the least height it draws in
	ton_span : F32, F32 -> { top : F32, bottom : F32, drawn : Bool }
	ton_span = |win_h, weeks_top| {
		top = ton_top(weeks_top) + 22.0
		bottom = win_h - 84.0 - 22.0
		{ top, bottom, drawn: bottom - top >= ton_least }
	}

	ton_least : F32
	ton_least = 30.0

	# a session line's pitch, and the tighter one a long session falls back to
	last_pitch : F32
	last_pitch = 17.0

	tight_pitch : F32
	tight_pitch = 14.0

	# the clearance between the card's last line and the weeks heading, and
	# the height of the hint line a scrolled card writes under its lines
	card_gap : F32
	card_gap = 16.0

	hint_h : F32
	hint_h = 14.0

	# The latest session card: its lines start under the session name (and
	# under the unlogged note when it shows). Seven lines or fewer, with no
	# unlogged note, place the weeks heading at `least`; the note pushes it
	# down by its own height. A longer session grows the card down, taking
	# height from the tonnage chart until that chart is down to ton_least: at
	# the full pitch when every line fits that way, else at the tight pitch.
	# Lines past that scroll, and the card gives one hint_h of its room to
	# the hint line under them, so the hint keeps the card_gap clearance
	# above the weeks heading that a last line does.
	last_card : F32, U64, Bool -> { top : F32, pitch : F32, room : F32, scrolls : Bool, weeks_top : F32 }
	last_card = |win_h, n, note| {
		first_y = if (note) (lift_top + 52.0) else lift_top + 40.0
		least = lift_top + 40.0 + 7.0 * last_pitch + card_gap
		at0 = ton_span(win_h, 0.0)
		most = (at0.bottom - ton_least - at0.top).max(least)
		place = |pitch| (first_y + U64.to_f32(n) * pitch + card_gap).min(most).max(least)
		fits = |pitch| U64.to_f32(n) * pitch <= place(pitch) - card_gap - first_y
		pitch = if (fits(last_pitch)) last_pitch else tight_pitch
		weeks_top = place(pitch)
		fit = weeks_top - card_gap - first_y
		if (fits(pitch)) { top: first_y, pitch, room: fit, scrolls: Bool.False, weeks_top }
		else { top: first_y, pitch, room: fit - hint_h, scrolls: Bool.True, weeks_top }
	}

	# the latest session's lines: one per logged exercise, or the one line
	# that says why there are none; empty when there is no session
	last_lines : Ui.Model -> List(Str)
	last_lines = |model| {
		sv = model.strength
		if (sv.last.id < 0) []
		else if (List.is_empty(sv.last.log.rows)) [Trace.no_sets_note(sv.last.log.pasted)]
		else List.map(sv.last.log.rows, |r| (List.first(Wrap.fit(set_text(sv.mass, r), 46, 1))).ok_or(""))
	}

	# what a scrolled card has cut, on the one hint line under its lines
	card_hint : U64, U64, U64 -> Str
	card_hint = |off, n_shown, total| {
		h = Scroll.hidden(off, n_shown, total)
		above = if (h.above > 0) ["${U64.to_str(h.above)} more above"] else []
		below = if (h.below > 0) ["${U64.to_str(h.below)} more below"] else []
		Str.join_with(List.concat(above, below), ", ")
	}

	# the session lines on screen from the card's scroll offset, each with
	# its top, where the card's scrollbar sits, the hint under the lines,
	# and the weeks heading's top under the card
	shown_last : Ui.Model -> { rows : List({ s : Str, y : F32 }), off : U64, n_shown : U64, total : U64, at : { x : F32, top : F32, bottom : F32, hint_x : F32 }, hint : Str, weeks_top : F32 }
	shown_last = |model| {
		lines = last_lines(model)
		total = List.len(lines)
		card = last_card(model.win.h, total, unlogged_note(model.strength.unlogged) != "")
		heights = List.repeat(card.pitch, total)
		off = model.last_off.min(Scroll.last_offset(heights, card.room))
		n_shown = Scroll.shown(heights, off, card.room)
		rx = right_x(model.win.w)
		{
			rows: List.map_with_index(List.take_first(List.drop_first(lines, off), n_shown), |s, i| { s, y: card.top + U64.to_f32(i) * card.pitch }),
			off,
			n_shown,
			total,
			at: { x: rx + right_w(model.win.w) + 8.0, top: card.top, bottom: card.top + card.room, hint_x: rx },
			hint: card_hint(off, n_shown, total),
			weeks_top: card.weeks_top,
		}
	}

	# the last offset the session card may scroll to
	last_last : Ui.Model -> U64
	last_last = |model| {
		total = List.len(last_lines(model))
		card = last_card(model.win.h, total, unlogged_note(model.strength.unlogged) != "")
		Scroll.last_offset(List.repeat(card.pitch, total), card.room)
	}

	# whether a wheel at a point scrolls the session card rather than the
	# lifts list: only over the card, from its heading down to the weeks
	# heading, and only when the card has lines to scroll
	wheels_card : Ui.Model, F32, F32 -> Bool
	wheels_card = |model, x, y| x >= right_x(model.win.w) and y >= lift_top and y < shown_last(model).weeks_top and last_last(model) > 0

	# ── every string the view writes, placed ───────────────────────────────
	# All of it is fixed: the title, each lift's name and values, the scroll
	# hints, the latest session, the weeks chart's captions, the tonnage
	# captions and the footer.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| scene_with(model, measure, shown_lifts(model, measure))

	# the scene from a layout the frame already computed
	scene_with : Ui.Model, Scene.Measure, Shown -> List(Labels.Placed(Scene.Item))
	scene_with = |model, measure, s| Labels.place(texts(model, measure, s), { boxes: Chrome.boxes(model, measure), segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	# With no strength session on record the tab is one line saying what
	# fills it: no weeks chart of empty weeks, no tonnage heading over no
	# tonnage, no lifts column. The line is the first run while no activity
	# exists at all.
	bare : Ui.Model -> Bool
	bare = |model| model.strength.last.id < 0

	empty_text : Ui.Model -> Str
	empty_text = |model| if (Chrome.first_run(model)) Chrome.first_run_text else no_lifts_text

	no_lifts_text : Str
	no_lifts_text = "no strength session yet - a weight training session synced from Strava fills this tab, then press R"

	texts : Ui.Model, Scene.Measure, Shown -> List(Labels.Label(Scene.Item))
	texts = |model, measure, s| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		# the unit every view reads in (Db.units!): config units when set,
		# else what the stored weights were entered in
		units = model.strength.mass
		sv = model.strength
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		txt = |str, sz, x, y, c| Scene.fixed(measure, Scene.data(str, sz, c), { x, y, align: Left }, panel)
		# ── lifts, the headline
		lifts =
			if List.is_empty(sv.lifts) {
				[txt("no lift logged with its weight yet", 13.0, 36.0, lift_top, ink_muted)]
			} else {
				List.concat(
					List.join(List.map(s.rows, |r| List.append(List.map_with_index(r.lines, |line, i| txt(line, name_size, name_left, r.y + U64.to_f32(i) * name_pitch, Theme.ink)), txt(lift_values(units, r.l.points), name_size, values_x, r.mid - name_size / 2.0, ink_muted)))),
					Scroll.hints(measure, s.at, s.off, s.n_shown, List.len(sv.lifts), panel),
				)
			}
		rx = right_x(win_w)
		rw = right_w(win_w)
		sl = shown_last(model)
		weeks_top = sl.weeks_top
		last =
			if sv.last.id < 0 {
				[txt("no strength session yet", 13.0, rx, lift_top, ink_muted)]
			} else {
				head = if (List.is_empty(sv.last.log.rows)) "last session - ${sv.last.day}" else "last logged session - ${sv.last.day}"
				note = unlogged_note(sv.unlogged)
				List.join([
					[txt(head, 13.0, rx, lift_top, Theme.ink), txt((List.first(Wrap.fit(sv.last.name, 46, 1))).ok_or(""), 12.0, rx, lift_top + 18.0, ink_faint)],
					if (note == "") [] else [txt((List.first(Wrap.fit(note, 46, 1))).ok_or(""), 11.0, rx, lift_top + 34.0, ink_faint)],
					List.map(sl.rows, |r| txt(r.s, 12.0, rx, r.y, ink_muted)),
					if (sl.hint == "") [] else [Scene.fixed(measure, Scene.data(sl.hint, 10.0, ink_faint), { x: rx, y: sl.at.bottom + 2.0, align: Left }, panel)],
				])
			}
		weeks =
			if List.is_empty(sv.weeks) {
				[]
			} else {
				[
					txt("12 weeks ago", 11.0, rx, bars_top(weeks_top) + bars_h + 6.0, ink_faint),
					Scene.fixed(measure, Scene.data("this week so far", 11.0, ink_faint), { x: rx + rw, y: bars_top(weeks_top) + bars_h + 6.0, align: Right }, panel),
				]
			}
		ton_bottom = win_h - 84.0
		# under two finished months the tonnage chart has no line, and its
		# place says so in words
		ton = ton_span(win_h, weeks_top)
		ton_words = if (ton_charted(sv.tonnage) or !(ton.drawn)) [] else List.map_with_index(Wrap.fit(ton_short_text(finished(sv.tonnage)), Wrap.cols_for(rw, 7.4), 2), |l, i| txt(l, 12.0, rx, ton.top + U64.to_f32(i) * 16.0, ink_muted))
		if bare(model) {
			[txt(title_text, 15.0, 36.0, 70.0, ink_muted), txt(empty_text(model), 13.0, 36.0, lift_top, ink_muted), txt(hint_text, 13.0, 36.0, win_h - 30.0, ink_faint)]
		} else List.join([
			[txt(title_text, 15.0, 36.0, 70.0, ink_muted)],
			lifts,
			last,
			[txt(weeks_heading, 12.0, rx, weeks_top, ink_muted)],
			List.map(weeks_key(measure, rx, weeks_top), |k| txt(k.name, 12.0, k.text_x, weeks_top, ink_muted)),
			weeks,
			[txt("tonnage - volume, not strength", 12.0, rx, ton_top(weeks_top), ink_muted)],
			ton_words,
			List.map_with_index(tonnage_caption(units, sv.tonnage), |l, i| txt(l, 11.0, rx, ton_bottom - 10.0 + U64.to_f32(i) * 15.0, ink_faint)),
			[txt(hint_text, 13.0, 36.0, win_h - 30.0, ink_faint)],
		])
	}

	# the shapes no text may cover: the pills, each lift's sparkline and
	# direction mark, both scrollbars, the weeks chart and its key's
	# swatches, and the tonnage chart while it draws
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		s = shown_lifts(model, measure)
		h = Scroll.hidden(s.off, s.n_shown, List.len(model.strength.lifts))
		sl = shown_last(model)
		hl = Scroll.hidden(sl.off, sl.n_shown, sl.total)
		rx = right_x(model.win.w)
		rw = right_w(model.win.w)
		ton = ton_span(model.win.h, sl.weeks_top)
		if (bare(model)) Chrome.marks(model) else List.join([
			Chrome.marks(model),
			List.join(List.map(s.rows, |r| if (first_day(r.l)) [{ key: "the ${r.l.exercise} point", box: lone_box(r.mid) }] else [{ key: "the ${r.l.exercise} sparkline", box: spark_box(s.spark_x, r.mid) }, { key: "the ${r.l.exercise} direction", box: arrow_box(r.mid) }])),
			if (h.above == 0 and h.below == 0) [] else [{ key: "the scrollbar", box: { x: s.at.x, y: s.at.top, w: 3.0, h: s.at.bottom - s.at.top } }],
			if (hl.above == 0 and hl.below == 0) [] else [{ key: "the session card's scrollbar", box: { x: sl.at.x, y: sl.at.top, w: 3.0, h: sl.at.bottom - sl.at.top } }],
			if (List.is_empty(model.strength.weeks)) [] else [{ key: "the weeks chart", box: { x: rx, y: bars_top(sl.weeks_top), w: rw, h: bars_h + 1.0 } }],
			List.map(weeks_key(measure, rx, sl.weeks_top), |k| { key: "the ${k.name} swatch", box: k.swatch }),
			if (!(ton_charted(model.strength.tonnage)) or !(ton.drawn)) [] else [{ key: "the tonnage chart", box: { x: rx - Theme.dot_r, y: ton.top - Theme.dot_r, w: rw + 2.0 * Theme.dot_r, h: ton.bottom - ton.top + 2.0 * Theme.dot_r } }],
		])
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		sv = model.strength
		s = shown_lifts(model, measure)
		sl = shown_last(model)
		Marks.draw!(frame, shapes(model, measure, s))
		if !(List.is_empty(sv.lifts)) {
			Scroll.draw!(frame, s.at, s.off, s.n_shown, List.len(sv.lifts))
		}
		Scroll.draw!(frame, sl.at, sl.off, sl.n_shown, sl.total)
		Scene.draw!(frame, model, scene_with(model, measure, s))
		Ok({})
	}

	# the marks under the text: each shown lift's sparkline, its newest
	# point and its direction; the weeks key's swatches; then the weeks and
	# tonnage charts
	shapes : Ui.Model, Scene.Measure, Shown -> List(Marks.Shape)
	shapes = |model, measure, s| List.join([List.join(List.map(s.rows, |r| lift_shapes(s.spark_x, r))), key_shapes(model, measure), Chart.shapes(charts(model))])

	# the weeks key's swatches, in the colours the stacks draw their parts
	key_shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	key_shapes = |model, measure|
		if bare(model) {
			[]
		} else {
			List.join(List.map(weeks_key(measure, right_x(model.win.w), (shown_last(model)).weeks_top), |k| Marks.swatch_bar(k.swatch.x, k.swatch.y, Chart.stressed(Chart.color(k.role), Plain))))
		}

	# The right column's charts as the chart module draws them: the weeks as
	# stacks, sessions with sets in lifting's colour at the base and those
	# without in the neutral ink, the running week faded; and, from the
	# second finished month (ton_charted), the tonnage of each plotted
	# month, a month's dot where its value changed, measured months joined
	# by a smoothed line, a thin month a hollow point joined dashed, a month
	# that is not plotted a gap.
	charts : Ui.Model -> List(Chart.Series)
	charts = |model| {
		win_w = model.win.w
		sv = model.strength
		rx = right_x(win_w)
		rw = right_w(win_w)
		sl = shown_last(model)
		n_w = List.len(sv.weeks)
		weeks =
			if n_w > 0 and !(bare(model)) {
				gap = 4.0
				bw = (rw - gap * U64.to_f32(n_w - 1)) / U64.to_f32(n_w)
				top_n = List.fold(sv.weeks, 3, |a, w| I64.max(a, w.total))
				unit_h = bars_h / I64.to_f32(top_n)
				base = bars_top(sl.weeks_top) + bars_h
				stack = |w, i| {
					with_h = I64.to_f32(w.with_sets) * unit_h
					without_h = I64.to_f32(w.total - w.with_sets) * unit_h
					{ box: { x: rx + U64.to_f32(i) * (bw + gap), y: base - with_h - without_h, w: bw, h: with_h + without_h }, parts: [{ len: with_h, role: Strength }, { len: without_h, role: Compare }], stress: if (i + 1 == n_w) Running else Plain }
				}
				[Stacks({ stacks: List.map_with_index(sv.weeks, stack) }), Baseline({ x0: rx, x1: rx + rw, y: base })]
			} else {
				[]
			}
		ms = sv.tonnage
		n_m = List.len(ms)
		ton = ton_span(model.win.h, sl.weeks_top)
		tonnage =
			if ton_charted(ms) and ton.drawn and !(bare(model)) {
				hi = List.fold(List.keep_if(ms, plotted), 1.0, |a, m| F64.max(a, m.kg))
				at = |i, kg| { x: rx + (if (n_m <= 1) (rw / 2.0) else U64.to_f32(i) * rw / U64.to_f32(n_m - 1)), y: ton.bottom - f32(kg / hi) * (ton.bottom - ton.top) }
				ton_series(sv.mass, ms, at)
			} else {
				[]
			}
		List.concat(weeks, tonnage)
	}

	# the tonnage chart's series: each run of measured months a smoothed
	# line, each run with a thin month dashed in the neutral ink, a dot on
	# each measured month whose value changed, and a hollow point on each
	# thin month
	ton_series : [Metric, Imperial], List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Chart.Series)
	ton_series = |units, ms, at| {
		pts = ton_points(units, ms, at)
		List.join([
			List.map(
				join_runs(ms, at),
				|run|
					match run.kind {
						Solid => Line({ pts: run.pts, role: Strength, how: Smooth })
						Thin => Unmeasured({ pts: run.pts, role: Compare })
					},
			),
			[
				Dots({ pts: List.keep_oks(pts, |p| if (p.measured and p.changed) Ok(p.at) else Err(Same)), size: Changed, role: Strength }),
				Hollow({ pts: List.keep_oks(pts, |p| if (p.measured) Err(Measured) else Ok(p.at)), role: Compare }),
			],
		])
	}

	# The tonnage chart's points: one per plotted month, in its month's
	# slot; whether the month is measured (a dot) or thin (a hollow point);
	# and whether its value changed, reading differently in the view's unit
	# from the month before it, or stands with no plotted month before it.
	ton_points : [Metric, Imperial], List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ at : Labels.Pt, measured : Bool, changed : Bool })
	ton_points = |units, ms, at|
		List.keep_oks(
			List.map_with_index(
				ms,
				|m, i| {
					changed =
						if i == 0 {
							Bool.True
						} else {
							match List.get(ms, i - 1) {
								Ok(p) if plotted(p) => ton_label(units, p.kg) != ton_label(units, m.kg)
								_ => Bool.True
							}
						}
					if (plotted(m)) Ok({ at: at(i, m.kg), measured: measured(m), changed }) else Err(Unplotted)
				},
			),
			|r| r,
		)
}

expect Strength.direction([{ day: "a", kg: 22.68 }, { day: "b", kg: 27.22 }]) == Up
expect Strength.direction([{ day: "a", kg: 11.34 }, { day: "b", kg: 11.34 }]) == Flat
expect Strength.direction([{ day: "a", kg: 12.70 }, { day: "b", kg: 9.98 }]) == Down
expect Strength.direction([]) == Flat
# half the sessions logged is the bar a month's tonnage needs
expect Strength.measured({ month: "2026-10", kg: 1.0, covered: 5, total: 10, partial: Bool.False })
expect !(Strength.measured({ month: "2026-08", kg: 1.0, covered: 3, total: 7, partial: Bool.False }))
expect Strength.month_name("2026-11") == "nov" and Strength.month_name("bad") == "bad"
# the caption names the last complete month and the month in progress, each
# with its coverage, on one fixed row
expect Strength.tonnage_caption(Metric, [{ month: "2026-10", kg: 18400.0, covered: 6, total: 10, partial: Bool.False }, { month: "2026-11", kg: 3300.0, covered: 1, total: 3, partial: Bool.True }]) == ["oct 18.4 t, 6/10 logged", "nov 3.3 t so far, 1/3 logged"]
expect Strength.tonnage_caption(Imperial, [{ month: "2026-10", kg: 8346.0, covered: 6, total: 10, partial: Bool.False }]) == ["oct 18.4k lb, 6/10 logged"]
# the tonnage chart draws from the second finished month; the month in
# progress never counts, and before the second the words say which case
expect {
	m = |month, partial| { month, kg: 1000.0, covered: 1, total: 1, partial }
	!(Strength.ton_charted([m("2026-11", Bool.True)]))
		and !(Strength.ton_charted([m("2026-10", Bool.False), m("2026-11", Bool.True)]))
		and Strength.ton_charted([m("2026-09", Bool.False), m("2026-10", Bool.False)])
		and Strength.ton_short_text(Strength.finished([m("2026-11", Bool.True)])) == "no finished month yet - the chart draws from the second"
		and Strength.ton_short_text(Strength.finished([m("2026-10", Bool.False), m("2026-11", Bool.True)])) == "one finished month so far - the chart draws from the second"
}
expect Strength.lift_values(Imperial, [{ day: "a", kg: 22.6796185 }, { day: "b", kg: 27.2155422 }]) == "50 lb to 60 lb"
# pounds round to whole pounds; kilograms keep one decimal
expect Strength.weight_label(Imperial, 11.3398) == "25 lb" and Strength.weight_label(Metric, 11.3398) == "11.3 kg"
expect Strength.ton_label(Imperial, 8346.0) == "18.4k lb" and Strength.ton_label(Metric, 18400.0) == "18.4 t"
expect Strength.set_text(Imperial, { exercise: "Curl", sets: 3, reps: 8, kg: 11.3398, hold_s: 0 }) == "Curl  3x8 @ 25 lb"
expect Strength.set_text(Imperial, { exercise: "Curl", sets: 3, reps: 0, kg: 9.0718474, hold_s: 60 }) == "Curl  3x60s hold @ 20 lb"
# the newer unlogged sessions are named on one muted line
expect Strength.unlogged_note([]) == "" and Strength.unlogged_note([{ day: "2026-11-07", name: "a" }]) == "newer, no sets logged: 2026-11-07"
expect Strength.unlogged_note([{ day: "2026-11-07", name: "a" }, { day: "2026-11-04", name: "b" }]) == "newer, no sets logged: 2026-11-07, 2026-11-04"
# at the minimum layout (the default window at the default scale) a short
# session leaves the charts where seven lines put them, and eight lines
# still fit at the full pitch, moving the charts down by one line
expect {
	six = Strength.last_card(600.0, 6, Bool.False)
	seven = Strength.last_card(600.0, 7, Bool.False)
	eight = Strength.last_card(600.0, 8, Bool.False)
	six.weeks_top == seven.weeks_top
		and !(eight.scrolls)
		and eight.pitch == Strength.last_pitch
		and eight.weeks_top == seven.weeks_top + Strength.last_pitch
}
# ten and eleven lines fit there at the tight pitch, the eleven even under
# the unlogged note, whose line pushes the card's lines down
expect {
	ten = Strength.last_card(600.0, 10, Bool.False)
	eleven = Strength.last_card(600.0, 11, Bool.True)
	!(ten.scrolls)
		and ten.pitch == Strength.tight_pitch
		and !(eleven.scrolls)
		and eleven.top > ten.top
}
# twelve lines scroll there, after the tonnage chart has given all but its
# least height; a taller window holds them at the full pitch
expect {
	twelve = Strength.last_card(600.0, 12, Bool.False)
	ton = Strength.ton_span(600.0, twelve.weeks_top)
	tall = Strength.last_card(900.0, 12, Bool.False)
	twelve.scrolls
		and (ton.bottom - ton.top - Strength.ton_least).abs() < 0.01
		and ton.drawn
		and !(tall.scrolls)
		and tall.pitch == Strength.last_pitch
}
# the hint names what the scroll has cut on each side
expect Strength.card_hint(0, 9, 12) == "3 more below" and Strength.card_hint(2, 9, 12) == "2 more above, 1 more below" and Strength.card_hint(3, 9, 12) == "3 more above" and Strength.card_hint(0, 8, 8) == ""
# a rounding difference between sources draws flat; a real step keeps its size
expect Strength.spark_span(11.3, 11.3398) > 1.6 and Strength.spark_span(9.0, 13.6) == 4.6

# with `units` unset, weights logged in pounds read in pounds at the
# precision they were entered at: the same days `stride strength` prints
# "30 lb", "35 lb" and "12.5 lb" for (pinned in the e2e suite)
expect {
	kgs = [13.6077711, 15.8757329, 5.669904625, 5.669904625]
	units = (Units.resolve("", kgs)).units
	Strength.lift_values(units, [{ day: "a", kg: 13.6077711 }, { day: "b", kg: 15.8757329 }]) == "30 lb to 35 lb"
		and Strength.lift_values(units, [{ day: "a", kg: 5.669904625 }, { day: "b", kg: 5.669904625 }]) == "12.5 lb to 12.5 lb"
}
# a kilogram lifter on 5 and 10 kg reads kilograms, never "22 lb"
expect Strength.lift_values((Units.resolve("", [5.0, 10.0])).units, [{ day: "a", kg: 5.0 }, { day: "b", kg: 10.0 }]) == "5 kg to 10 kg"

# a row's height grows by one line pitch per extra line of its name, and
# its midline is the middle of the name's lines
expect Strength.row_height(1) == Strength.row_h and Strength.row_height(2) == Strength.row_h + Strength.name_pitch
expect Strength.midline(1) == Strength.name_size / 2.0 and Strength.midline(2) == (Strength.name_size + Strength.name_pitch) / 2.0

# a flat series runs along the row's midline, and a ranged one spans
# spark_h centred on it, heaviest on top
expect {
	flat = Strength.spark_ys([25.0, 25.0, 25.0], 100.0)
	ranged = Strength.spark_ys([20.0, 30.0, 25.0], 100.0)
	List.all(flat, |y| (y - 100.0).abs() < 0.001)
		and ranged == [100.0 + Strength.spark_h / 2.0, 100.0 - Strength.spark_h / 2.0, 100.0]
}

# a sparkline is a straight line in lifting's one colour ending on a dot
# small enough to sit on it, wider than the line and at most half again
# its width, at the line's last point; the direction mark sits at arrow_x
# on the row's midline, where its weights text is centred, wherever the
# line ends, up improved, down the alarm and level no verdict
expect {
	row = |kgs| { l: { exercise: "Curl", points: List.map(kgs, |kg| { day: "d", kg }) }, y: 90.0, lines: ["Curl"], mid: 100.0 }
	pts = [{ x: 200.0, y: 107.0 }, { x: Strength.spark_right, y: 93.0 }]
	trend = |dir| Trend({ x: Strength.arrow_x, y: 100.0, dir })
	glyph = |dir| List.map(Chart.shapes([trend(dir)]), Marks.bounds)
	centre = |bs| List.map(bs, |b| b.y + b.h / 2.0)
	span = List.join([glyph(Up), glyph(Down)])
	lo = List.fold(span, 1000.0, |a, b| F32.min(a, b.y))
	hi = List.fold(span, 0.0, |a, b| F32.max(a, b.y + b.h))
	Strength.lift_series(200.0, row([20.0, 30.0])) == [Line({ pts, role: Strength, how: Straight }), Dots({ pts: [{ x: Strength.spark_right, y: 93.0 }], size: End, role: Strength }), trend(Up)]
		and List.drop_first(Strength.lift_series(200.0, row([30.0, 20.0])), 2) == [trend(Down)]
		and List.drop_first(Strength.lift_series(200.0, row([25.0, 25.0])), 2) == [trend(Flat)]
		and Chart.color(Strength) == Theme.strength_c
		and ((lo + hi) / 2.0 - 100.0).abs() < 0.01
		and List.all(centre(glyph(Flat)), |c| (c - 100.0).abs() < 0.01)
		and Marks.dot_r(End) > Theme.line_w and Marks.dot_r(End) <= 1.5 * Theme.line_w
}

# the name column is the longest name's width, up to its cap, and a name
# wider than the column wraps whole words onto more lines
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	short = [{ exercise: "Curl", points: [] }, { exercise: "Back Squat", points: [] }]
	long = List.append(short, { exercise: "Single Arm Half Kneeling Landmine Press With Rotation", points: [] })
	Strength.name_w(m, short) == 60.0
		and Strength.name_w(m, long) == Strength.name_cap
		and Strength.name_lines(m, "Back Squat", 60.0) == ["Back Squat"]
		and Strength.name_lines(m, "Single Arm Half Kneeling Landmine Press With Rotation", Strength.name_cap) == ["Single Arm Half Kneeling Landmine", "Press With Rotation"]
}

# the tonnage chart plots a finished month with sets logged: a month with
# none is a gap, never a point at zero, and breaks the line; the month in
# progress is left to the caption row, which reads it so far. Measured
# months join smoothed and a thin month dashed; a measured month wears a
# dot where its value changed from the plotted month before it, or with
# none before it, and a thin month is a hollow point.
expect {
	m = |mo, kg, cv, pt| { month: mo, kg, covered: cv, total: 4, partial: pt }
	ms = [m("2026-08", 9000.0, 4, Bool.False), m("2026-09", 0.0, 0, Bool.False), m("2026-10", 8000.0, 1, Bool.False), m("2026-11", 9500.0, 2, Bool.False), m("2026-12", 1200.0, 1, Bool.True)]
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	Strength.ton_points(Metric, ms, at) == [{ at: at(0, 9000.0), measured: Bool.True, changed: Bool.True }, { at: at(2, 8000.0), measured: Bool.False, changed: Bool.True }, { at: at(3, 9500.0), measured: Bool.True, changed: Bool.True }]
		and Strength.join_runs(ms, at) == [{ kind: Thin, pts: [at(2, 8000.0), at(3, 9500.0)] }]
		and Strength.tonnage_caption(Metric, ms) == ["nov 9.5 t, 2/4 logged", "dec 1.2 t so far, 1/4 logged"]
		and Strength.tonnage_caption(Metric, List.take_first(ms, 2)) == ["sep no tonnage, 0/4 logged"]
		and Strength.ton_series(Metric, ms, at) == [Unmeasured({ pts: [at(2, 8000.0), at(3, 9500.0)], role: Compare }), Dots({ pts: [at(0, 9000.0), at(3, 9500.0)], size: Changed, role: Strength }), Hollow({ pts: [at(2, 8000.0)], role: Compare })]
}

# a measured month that reads the same as the one before it in the view's
# unit sits on the smoothed line without a dot; one that reads differently
# wears one
expect {
	m = |mo, kg| { month: mo, kg, covered: 4, total: 4, partial: Bool.False }
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	ms = [m("2026-09", 9000.0), m("2026-10", 9020.0), m("2026-11", 9600.0)]
	Strength.ton_series(Metric, ms, at) == [Line({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], role: Strength, how: Smooth }), Dots({ pts: [at(0, 9000.0), at(2, 9600.0)], size: Changed, role: Strength }), Hollow({ pts: [], role: Compare })]
}

# a lift logged on one day draws its one point alone: a data dot at
# spark_right on the row's midline, no line and no direction mark, and its
# values name its weight and that it is the first day
expect {
	one = { l: { exercise: "Jerk", points: [{ day: "2026-12-08", kg: 13.6077711 }] }, y: 90.0, lines: ["Jerk"], mid: 100.0 }
	Strength.lift_series(200.0, one) == [Dots({ pts: [{ x: Strength.spark_right, y: 100.0 }], size: Changed, role: Strength })]
		and Strength.lift_values(Imperial, one.l.points) == "30 lb, first day"
		and Strength.lift_values(Metric, one.l.points) == "13.6 kg, first day"
		and Strength.first_day(one.l)
}
