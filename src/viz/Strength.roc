import rr.Color
import rr.Draw
import core.RepMax
import core.StrengthTrend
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
	# stronger shows, and beside it the lift's latest estimated one-rep max,
	# which joins weight and reps, with the trend of its daily estimates over
	# twelve weeks (core.StrengthTrend), or why it has either missing. The
	# direction mark is that trend's. Tonnage counts volume, and it rises and
	# falls with how many sessions had their sets logged, so it is a small
	# secondary chart that always shows its coverage. Beside the lifts: the
	# latest session's sets and twelve weeks of strength sessions split by
	# whether their sets were logged.

	Dir : [Up, Flat, Down]

	# a lift's direction mark: its e1RM trend's direction, by the 2% band
	# core.StrengthTrend reads it against; a lift whose days scatter too much
	# to tell, or that has no trend, draws no mark
	direction : StrengthTrend.Trend -> Try(Dir, [NoMark])
	direction = |t|
		match t {
			Fit(s) =>
				match s.direction {
					Rising => Ok(Up)
					Falling => Ok(Down)
					Flat => Ok(Flat)
					Unclear => Err(NoMark)
				}
			_ => Err(NoMark)
		}

	# a month counts as measured when at least half its strength sessions have
	# sets; below that its tonnage says more about logging than lifting
	measured : Db.TonMonth -> Bool
	measured = |m| m.total > 0 and m.covered * 2 >= m.total

	month_name : Str -> Str
	month_name = |ym| {
		mm = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(ym), 5))
		names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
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

	# one stored set run, the trace's set line in this view's unit: the set
	# as its source wrote it (RepMax.logged_shape), then its weight
	set_text : [Metric, Imperial], Db.SetRow -> Str
	set_text = |mass, r| {
		shape = RepMax.logged_shape(r.sets, r.reps, r.hold_s, r.per_side)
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

	# the lines under the words that stand in for the tonnage chart before
	# its second finished month: the last complete month and the month in
	# progress, each with its coverage and its tonnage per logged session,
	# one per fixed text row. A month with no sets logged has no tonnage,
	# and says so rather than a 0
	tonnage_caption : [Metric, Imperial], List(Db.TonMonth) -> List(Str)
	tonnage_caption = |units, ms| {
		done = List.keep_if(ms, |m| !(m.partial))
		cur = List.keep_if(ms, |m| m.partial)
		part = |m, tail| {
			amount = if (m.covered > 0) ton_label(units, m.kg) else "no tonnage"
			each = match StrengthTrend.per_session(m.kg, m.covered) {
				Ok(kg) => ", ${ton_label(units, kg)} each"
				Err(_) => ""
			}
			"${month_name(m.month)} ${amount}${tail}, ${I64.to_str(m.covered)}/${I64.to_str(m.total)} logged${each}"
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

	# a lift's latest estimated one-rep max in the view's unit, a `~` before
	# one made from more reps than the reliable range, or why it has none
	e1rm_text : [Metric, Imperial], Db.E1rm -> Str
	e1rm_text = |units, e|
		match e {
			Est(x) => "e1RM ${if (x.approx) "~" else ""}${weight_label(units, x.kg)}"
			OverCeiling => "no e1RM - every set over ${I64.to_str(RepMax.max_reps)} reps"
			HoldsOnly => "no e1RM - holds only"
			Unread => "no e1RM until the next analyze"
		}

	# A lift row's first line: its latest e1RM and, when it has a trend, the
	# trend's rate a week; a lift with no e1RM has the heaviest weights its
	# sparkline runs between
	e1rm_line : [Metric, Imperial], Db.Lift -> Str
	e1rm_line = |units, l|
		match (l.e1rm, l.trend) {
			(Est(_), Fit(s)) => "${e1rm_text(units, l.e1rm)}, ${StrengthTrend.rate_text(units, StrengthTrend.slope_of(s))}"
			(Est(_), _) => e1rm_text(units, l.e1rm)
			_ => lift_values(units, l.points)
		}

	# A lift row's second line: its trend's 95% range and the days and weeks
	# it stands on; or why it has no trend and what gives one; or why it has
	# no e1RM, and so no trend
	trend_note : [Metric, Imperial], Db.Lift -> Str
	trend_note = |units, l|
		match (l.e1rm, l.trend) {
			(Est(_), Fit(s)) => "${StrengthTrend.range_text(units, StrengthTrend.slope_of(s))} a week, ${StrengthTrend.basis_text(s.days, s.span_days)}"
			(Est(_), short) => StrengthTrend.short_text(short)
			_ => e1rm_text(units, l.e1rm)
		}

	# A row's second line sits under its first, in a smaller size, inside the
	# row's height: a one-line row is row_h tall and its first line fills the
	# first name_size of it, so the second starts a pixel under it and ends
	# above the next row's first line.
	e1rm_size : F32
	e1rm_size = 10.0

	e1rm_drop : F32
	e1rm_drop = name_size + 1.0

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
	lift_top = Theme.body_top + Theme.card_pad

	# where the list's room ends above the window's bottom: the `more below`
	# line, which keeps above the gauge's "level" and clear of its column,
	# and the hint row
	lift_foot : F32
	lift_foot = Theme.card_floor + Theme.card_pad + 14.0

	lift_room : F32 -> F32
	lift_room = |win_h| (win_h - lift_foot - lift_top).max(row_h)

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
	weeks_key = |measure, x, y| weeks_key_at(measure, x + measure(weeks_heading, 12.0, Data) + 12.0, y)

	# the key's swatches and names from its first swatch's left edge
	weeks_key_at : Scene.Measure, F32, F32 -> List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 })
	weeks_key_at = |measure, x0, y|
		List.fold(
			[{ name: "with sets", role: Strength }, { name: "without", role: Compare }],
			{ at: x0, row: [] },
			|acc, k| {
				box = Marks.swatch_box(acc.at, y, 12.0)
				text_x = Marks.label_x(box)
				{ at: text_x + measure(k.name, 12.0, Data) + 14.0, row: List.append(acc.row, { name: k.name, role: k.role, swatch: box, text_x }) }
			},
		).row

	# a month the tonnage chart plots: one with sets logged. A month with
	# none has no tonnage to show, so it is a gap and never a zero
	plotted : Db.TonMonth -> Bool
	plotted = |m| m.covered > 0

	# a month whose tonnage stands as a whole month's: finished, with at
	# least half its sessions logged. It wears a filled dot; a month under
	# half logged, and the month in progress, are part of a month's volume
	# and wear the hollow ring the key names
	whole : Db.TonMonth -> Bool
	whole = |m| !(m.partial) and measured(m)

	# a month's place on the tonnage chart's axis: its name, and the month in
	# progress "so far", as the weeks chart names its running week
	month_label : Db.TonMonth -> Str
	month_label = |m| if (m.partial) "${month_name(m.month)} so far" else month_name(m.month)

	# under the name, how many of the month's strength sessions have their
	# sets logged; a month with no strength session says so
	coverage_label : Db.TonMonth -> Str
	coverage_label = |m| if (m.total <= 0) "no session" else "${I64.to_str(m.covered)}/${I64.to_str(m.total)} logged"

	# the tonnage key's two marks, in the words the legend writes after each
	ton_key_names : List({ name : Str, whole : Bool })
	ton_key_names = [{ name: "half or more logged", whole: Bool.True }, { name: "under half, or so far", whole: Bool.False }]

	# a YYYY-MM month as a count of months, and back
	month_index : Str -> I64
	month_index = |ym| {
		b = Str.to_utf8(ym)
		y = I64.from_str(Str.from_utf8_lossy(List.take_first(b, 4))) ?? 0
		m = I64.from_str(Str.from_utf8_lossy(List.drop_first(b, 5))) ?? 1
		y * 12 + m - 1
	}

	month_at : I64 -> Str
	month_at = |i| {
		m = i % 12 + 1
		"${I64.to_str(i // 12)}-${if (m < 10) "0" else ""}${I64.to_str(m)}"
	}

	# The months the tonnage chart's axis runs over: the last `k` calendar
	# months up to the newest month on record, none before the oldest. A
	# month with no strength session has no row, so it stands as a month of
	# no session rather than closing the gap between its neighbours.
	ton_slots : List(Db.TonMonth), U64 -> List(Db.TonMonth)
	ton_slots = |ms, k|
		match (List.first(ms), List.last(ms)) {
			(Ok(a), Ok(b)) => {
				end = month_index(b.month)
				span = I64.to_u64_try(end - month_index(a.month) + 1) ?? 1
				n = U64.min(k, U64.max(span, 1))
				List.map_with_index(
					List.repeat({}, n),
					|_u, j| {
						name = month_at(end - U64.to_i64_wrap(n - 1 - j))
						(List.find_first(ms, |m| m.month == name)) ?? { month: name, kg: 0.0, covered: 0, total: 0, partial: Bool.False }
					},
				)
			}
			_ => []
		}

	# the widest text a month's slot holds: its name and its coverage at the
	# axis's size, and its tonnage at the value labels' size
	slot_w : Scene.Measure, [Metric, Imperial], Db.TonMonth -> F32
	slot_w = |measure, units, m| {
		value = if (plotted(m)) measure(ton_label(units, m.kg), Theme.value_size, Data) else 0.0
		F32.max(value, F32.max(measure(month_label(m), Theme.tick_size, Data), measure(coverage_label(m), Theme.tick_size, Data)))
	}

	# the room between two months' texts side by side
	slot_gap : F32
	slot_gap = 12.0

	# The months the tonnage chart shows in `w`: the most, up to `k`, whose
	# slots each hold their widest text with slot_gap to spare, so every
	# month keeps its name, its coverage and its value, newest on the right.
	ton_months : Scene.Measure, [Metric, Imperial], List(Db.TonMonth), F32, U64 -> List(Db.TonMonth)
	ton_months = |measure, units, ms, w, k| {
		slots = ton_slots(ms, k)
		n = List.len(slots)
		widest = List.fold(slots, 0.0, |a, m| F32.max(a, slot_w(measure, units, m)))
		if (n == 0 or k <= 1 or w / U64.to_f32(n) >= widest + slot_gap) slots else ton_months(measure, units, ms, w, k - 1)
	}

	# the most months the tonnage chart shows, the year the database reads
	ton_most : U64
	ton_most = 12

	# The tonnage joins, as runs of one kind each, between two plotted months
	# side by side: Solid when both are whole, Thin otherwise. A month that
	# is not plotted breaks the line, and a run shares its end point with
	# the next when the two meet at a plotted month.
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
						kind = if (whole(prev) and whole(e.m)) Solid else Thin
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
	title_text = "lifts - heaviest weight a day, newest on the right; latest e1RM, Epley (~ from 11 or 12 reps)"

	hint_text : Str
	hint_text = "wheel or up/down scroll   TAB career   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# ── the layout the drawing, the scene and the gate share ───────────────
	# Each lift row: its name in a column at the left, then its sparkline,
	# its direction mark and its first and latest weights, all centred on
	# the row's midline, the middle of its name. The name column is as wide
	# as the longest name, up to name_cap, so the sparkline gives up only
	# the room the names need; a name wider than the cap wraps onto more
	# lines and its row grows to hold them. No name is ever cut.
	name_left : F32
	name_left = Theme.edge_l + Theme.card_pad

	name_size : F32
	name_size = 12.0

	name_pitch : F32
	name_pitch = 15.0

	# the sparkline's last point, and the narrowest the sparkline may be
	spark_right : F32
	spark_right = 342.0

	spark_least : F32
	spark_least = 48.0

	# the room between the names and the sparkline
	name_gap : F32
	name_gap = 12.0

	name_cap : F32
	name_cap = spark_right - spark_least - name_gap - name_left

	# ── the Narrow layout ──────────────────────────────────────────────────
	# A Narrow view (Theme.width) has no room for a second column: the
	# lifts' card spans the content and takes narrow_list_share of the
	# column's height, its rows scrolling, and the latest session's card
	# stands under it to the foot, its lines scrolling. The weeks and
	# tonnage charts give way; a wider view draws them.
	narrow_list_share : F32
	narrow_list_share = 0.5

	charted_col : Ui.Model -> Bool
	charted_col = |model| !(Theme.narrow(model.win.w))

	# the lifts list's room: the column's height, or its narrow_list_share
	# on a Narrow view
	list_room : Ui.Model -> F32
	list_room = |model| if (Theme.narrow(model.win.w)) (lift_room(model.win.h) * narrow_list_share).max(row_h) else lift_room(model.win.h)

	# ── the tight layout ───────────────────────────────────────────────────
	# A view narrower than Full (Theme.width), as beside the coach panel,
	# is tight: the name column's cap narrows and every row's sparkline,
	# mark and weights move left with it, so the weights end
	# tight_values_room past their left edge, short of a right column that
	# keeps room for its words. The right column's lines are cut to its
	# width with three dots, the weeks chart's key takes a row under its
	# heading, and the title and an empty tab's line wrap to the panel.
	tight : F32 -> Bool
	tight = |win_w| !(Theme.full(win_w))

	tight_name_cap : F32
	tight_name_cap = 84.0

	tight_values_room : F32
	tight_values_room = 172.0

	# how far a tight window moves the sparkline's end, the mark and the
	# weights left
	left_shift : F32 -> F32
	left_shift = |win_w| if (tight(win_w)) spark_right - (name_left + tight_name_cap + name_gap + spark_least) else 0.0

	spark_right_at : F32 -> F32
	spark_right_at = |win_w| spark_right - left_shift(win_w)

	name_cap_at : F32 -> F32
	name_cap_at = |win_w| spark_right_at(win_w) - spark_least - name_gap - name_left

	# the key row's drop under the weeks heading on a tight window
	key_drop : F32
	key_drop = 16.0

	# where the weeks chart and tonnage are placed from: the heading's top,
	# or under the key's own row on a tight window
	chart_top : F32, F32 -> F32
	chart_top = |win_w, weeks_top| if (tight(win_w)) weeks_top + key_drop else weeks_top

	# the weeks chart's key as drawn: after the heading on its row, or on a
	# tight window on the row under it from the column's left
	key_rows : Scene.Measure, F32, F32 -> List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 })
	key_rows = |measure, win_w, weeks_top|
		if (tight(win_w)) weeks_key_at(measure, right_x(win_w), weeks_top + key_drop) else weeks_key(measure, right_x(win_w), weeks_top)

	# a line cut to a width with three dots, the three dots alone at worst
	cut : Scene.Measure, Str, F32, F32 -> Str
	cut = |measure, s, size, room|
		if (measure(s, size, Data) <= room) s else cut_more(measure, s, size, room)

	cut_more : Scene.Measure, Str, F32, F32 -> Str
	cut_more = |measure, s, size, room| {
		shorter = Str.trim_end(Str.from_utf8_lossy(List.drop_last(Str.to_utf8(s), 1)))
		if (shorter == "") "..."
		else if (measure("${shorter}...", size, Data) <= room) "${shorter}..."
		else cut_more(measure, shorter, size, room)
	}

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

	# the sparkline's height: its lightest point this far below the
	# midline's band top, its heaviest at the top
	spark_h : F32
	spark_h = 14.0

	name_w : Scene.Measure, List(Db.Lift), F32 -> F32
	name_w = |measure, lifts, win_w| F32.min(name_cap_at(win_w), List.fold(lifts, 0.0, |a, l| F32.max(a, measure(l.exercise, name_size, Data))))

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
	lift_series : F32, F32, Row -> List(Chart.Series)
	lift_series = |win_w, spark_x, r| {
		kgs = List.map(r.l.points, |p| p.kg)
		n = List.len(kgs)
		sw = spark_right_at(win_w) - spark_x
		px = |i| spark_x + (if (n <= 1) 0.0 else U64.to_f32(i) * sw / U64.to_f32(n - 1))
		pts = List.map2(List.map_with_index(kgs, |_k, i| px(i)), spark_ys(kgs, r.mid), |x, y| { x, y })
		mark = match direction(r.l.trend) {
			Ok(dir) => [Trend({ x: arrow_x - left_shift(win_w), y: r.mid, dir })]
			Err(_) => []
		}
		if (n == 0) [] else if (first_day(r.l)) [Dots({ pts: [lone_pt(win_w, r.mid)], size: Changed, role: Strength })] else List.concat([Line({ pts, role: Strength, how: Straight }), Dots({ pts: List.take_last(pts, 1), size: End, role: Strength })], mark)
	}

	lift_shapes : F32, F32, Row -> List(Marks.Shape)
	lift_shapes = |win_w, spark_x, r| Chart.shapes(lift_series(win_w, spark_x, r))

	# every lift's name on its lines, wrapped once for the column they share
	Layout : { w : F32, lines : List(List(Str)) }

	layout : Scene.Measure, List(Db.Lift), F32 -> Layout
	layout = |measure, lifts, win_w| {
		w = name_w(measure, lifts, win_w)
		{ w, lines: List.map(lifts, |l| name_lines(measure, l.exercise, w)) }
	}

	Row : { l : Db.Lift, y : F32, lines : List(Str), mid : F32 }

	Shown : { rows : List(Row), off : U64, last : U64, n_shown : U64, spark_x : F32, at : { x : F32, top : F32, bottom : F32, hint_x : F32 } }

	# the lifts on screen from the scroll offset, each with its row's top,
	# its name's lines and its midline; the last offset the list may scroll
	# to; the name column and the sparkline's left end; and where the
	# scrollbar and its hints sit. Every name is measured and wrapped here,
	# so its cost grows with the lifts on record: a frame computes it once
	# and hands it to the cards, the drawing and the text (cards_of).
	shown_lifts : Ui.Model, Scene.Measure -> Shown
	shown_lifts = |model, measure| {
		lifts = model.lifts.strength.lifts
		lay = layout(measure, lifts, model.win.w)
		hs = List.map(lay.lines, |ls| row_height(List.len(ls)))
		room = list_room(model)
		last = Scroll.last_offset(hs, room)
		off = model.lifts.off.min(last)
		n_shown = Scroll.shown(hs, off, room)
		rows = List.fold(
			List.map2(List.take_first(List.drop_first(lifts, off), n_shown), List.take_first(List.drop_first(lay.lines, off), n_shown), |l, lines| { l, lines }),
			{ y: lift_top, out: [] },
			|acc, e| { y: acc.y + row_height(List.len(e.lines)), out: List.append(acc.out, { l: e.l, y: acc.y, lines: e.lines, mid: acc.y + midline(List.len(e.lines)) }) },
		)
		{
			rows: rows.out,
			off,
			last,
			n_shown,
			spark_x: name_left + lay.w + name_gap,
			at: { x: list_right(model.win.w) - scroll_inset, top: lift_top, bottom: lift_top + room, hint_x: values_x - left_shift(model.win.w) },
		}
	}
	# a lift row's sparkline, last dot included, and its direction mark,
	# around the row's midline
	spark_box : F32, F32, F32 -> Labels.Rect
	spark_box = |win_w, spark_x, mid| {
		reach = spark_h / 2.0 + Marks.dot_r(End)
		{ x: spark_x - Theme.line_w, y: mid - reach, w: spark_right_at(win_w) + Marks.dot_r(End) - (spark_x - Theme.line_w), h: 2.0 * reach }
	}

	# a one-day lift's point, and the box its dot covers
	lone_pt : F32, F32 -> Marks.Pt
	lone_pt = |win_w, mid| { x: spark_right_at(win_w), y: mid }

	lone_box : F32, F32 -> Labels.Rect
	lone_box = |win_w, mid| {
		r = Marks.dot_r(Data)
		{ x: spark_right_at(win_w) - r, y: mid - r, w: 2.0 * r, h: 2.0 * r }
	}

	# the direction mark's left edge; the mark is 10 wide and 7 tall
	arrow_x : F32
	arrow_x = 352.0

	arrow_box : F32, F32 -> Labels.Rect
	arrow_box = |win_w, mid| { x: arrow_x - left_shift(win_w) - 1.0, y: mid - 5.5, w: 12.0, h: 11.0 }

	# the weights' left edge
	values_x : F32
	values_x = 370.0

	# The lifts list's card ends at list_right: list_reach past the left
	# column's share, or on a tight window tight_list_reach past the
	# weights' room, so its scrollbar, scroll_inset inside its right edge,
	# stands clear of the longest e1RM line. The right column: the latest
	# session, then the weeks, then tonnage, each a card of its own, card_gap
	# right of the list's card; right_x is where their text starts, card_pad
	# inside them.
	list_reach : F32
	list_reach = 20.0

	tight_list_reach : F32
	tight_list_reach = 10.0

	scroll_inset : F32
	scroll_inset = 6.0

	list_right : F32 -> F32
	list_right = |win_w| if (Theme.narrow(win_w)) Theme.right_edge(win_w) else if (tight(win_w)) values_x - left_shift(win_w) + tight_values_room + tight_list_reach else Theme.edge_l + left_w(win_w) + list_reach

	right_x : F32 -> F32
	right_x = |win_w| list_right(win_w) + Theme.card_gap + Theme.card_pad

	right_w : F32 -> F32
	right_w = |win_w| win_w - right_x(win_w) - Theme.edge_r - Theme.card_pad

	# Below the latest session's card sit the weeks chart's card and then
	# tonnage's, each placed from the top of the weeks heading, which the
	# session card decides; the weeks card ends weeks_foot under its bars,
	# past the row of its axis's two ends, and its padding
	bars_top : F32 -> F32
	bars_top = |weeks_top| weeks_top + 22.0

	bars_h : F32
	bars_h = 44.0

	# the row under the bars naming the axis's ends; a tight window, whose
	# column has the room for neither end beside the other, leaves it out
	weeks_foot : F32
	weeks_foot = 17.0

	foot_at : Bool -> F32
	foot_at = |narrow| if (narrow) 0.0 else weeks_foot

	ton_top : Bool, F32 -> F32
	ton_top = |narrow, weeks_top| bars_top(weeks_top) + bars_h + foot_at(narrow) + 2.0 * Theme.card_pad + Theme.card_gap

	# the tonnage plot's top and bottom, and whether the window leaves it
	# the least height it draws in; under the bottom stand the axis's two
	# rows and the key, inside the tonnage card's padding
	ton_span : Bool, F32, F32 -> { top : F32, bottom : F32, drawn : Bool }
	ton_span = |narrow, win_h, weeks_top| {
		top = ton_top(narrow, weeks_top) + 22.0
		bottom = win_h - 118.0
		{ top, bottom, drawn: bottom - top >= ton_least }
	}

	ton_least : F32
	ton_least = 40.0

	# ── the cards (docs/viz.md, "Boxes") ───────────────────────────────────
	# The lifts list's card at the left, from under the chip row down to its
	# rows (list_box). The latest session's card heads the right column, the
	# weeks and tonnage cards under it card_gap apart, the tonnage card down
	# to card_floor above the window's foot; a list short enough to leave
	# the session's every line room under it takes the session's card into
	# the left column instead (session_place). An empty tab writes its one
	# line in one card across the content.
	cards_foot : F32 -> F32
	cards_foot = |win_h| win_h - Theme.card_floor

	# The list's card ends card_pad under what it writes: its last shown
	# row, or the `more below` line when rows are hidden under it, which
	# keeps the card at the column's foot; an empty list's one line is a
	# row's height.
	list_box : Ui.Model, Scene.Measure -> Labels.Rect
	list_box = |model, measure| list_box_of(model, shown_lifts(model, measure))

	list_box_of : Ui.Model, Shown -> Labels.Rect
	list_box_of = |model, s| {
		hidden = Scroll.hidden(s.off, s.n_shown, List.len(model.lifts.strength.lifts))
		written = if (hidden.below > 0) s.at.bottom + hint_h else List.fold(s.rows, lift_top + row_h, |a, r| F32.max(a, r.y + row_height(List.len(r.lines))))
		bottom = F32.min(cards_foot(model.win.h), written + Theme.card_pad)
		{ x: Theme.edge_l, y: Theme.body_top, w: list_right(model.win.w) - Theme.edge_l, h: bottom - Theme.body_top }
	}

	# Where the latest session's card stands: its column (left or not), the
	# card's top, and where its text starts and how wide it may run. It
	# stands under the list's card, card_gap below it and down to the
	# column's foot, when every lift shows unscrolled and that room holds
	# the card's head and every line at the full pitch; else it heads the
	# right column.
	Place : { left : Bool, top : F32, x : F32, w : F32 }

	session_place : Ui.Model -> Place
	session_place = |model| (cards(model)).p

	session_place_of : Ui.Model, Shown, Labels.Rect -> Place
	session_place_of = |model, s, lb| {
		ww = model.win.w
		hidden = Scroll.hidden(s.off, s.n_shown, List.len(model.lifts.strength.lifts))
		top = lb.y + lb.h + Theme.card_gap
		n = List.len(last_lines(model))
		need = 2.0 * Theme.card_pad + head_drop(unlogged_note(model.lifts.strength.unlogged) != "") + U64.to_f32(n) * last_pitch
		if Theme.narrow(ww) or (hidden.above == 0 and hidden.below == 0 and n > 0 and top + need <= cards_foot(model.win.h)) {
			{ left: Bool.True, top, x: Theme.edge_l + Theme.card_pad, w: list_right(ww) - Theme.edge_l - 2.0 * Theme.card_pad }
		} else {
			{ left: Bool.False, top: Theme.body_top, x: right_x(ww), w: right_w(ww) }
		}
	}

	right_box : F32, F32, F32 -> Labels.Rect
	right_box = |win_w, top, bottom| { x: right_x(win_w) - Theme.card_pad, y: top, w: right_w(win_w) + 2.0 * Theme.card_pad, h: F32.max(0.0, bottom - top) }

	session_box : Ui.Model -> Labels.Rect
	session_box = |model| (cards(model)).sb

	session_box_of : Ui.Model, Place, LastShown -> Labels.Rect
	session_box_of = |model, p, sl|
		if p.left {
			{ x: Theme.edge_l, y: p.top, w: list_right(model.win.w) - Theme.edge_l, h: F32.max(0.0, cards_foot(model.win.h) - p.top) }
		} else {
			right_box(model.win.w, Theme.body_top, sl.weeks_top - Theme.card_pad - Theme.card_gap)
		}

	# The tab's cards and the session card's lines, from the lifts the
	# model's own fonts put on screen: the list's card, where the session
	# card stands, its lines and its box. Each reads the one Shown it is
	# handed, so a frame that computed the lifts once places every card
	# from them.
	Cards : { lb : Labels.Rect, p : Place, sl : LastShown, sb : Labels.Rect }

	cards : Ui.Model -> Cards
	cards = |model| cards_of(model, shown_lifts(model, Scene.measure_of(model)))

	cards_of : Ui.Model, Shown -> Cards
	cards_of = |model, s| {
		lb = list_box_of(model, s)
		p = session_place_of(model, s, lb)
		sl = shown_last_of(model, p)
		{ lb, p, sl, sb: session_box_of(model, p, sl) }
	}

	weeks_box : F32, F32 -> Labels.Rect
	weeks_box = |win_w, weeks_top| right_box(win_w, weeks_top - Theme.card_pad, bars_top(chart_top(win_w, weeks_top)) + bars_h + foot_at(tight(win_w)) + Theme.card_pad)

	ton_box : F32, F32, F32 -> Labels.Rect
	ton_box = |win_w, win_h, weeks_top| right_box(win_w, ton_top(tight(win_w), chart_top(win_w, weeks_top)) - Theme.card_pad, cards_foot(win_h))

	lone_card : F32, F32 -> Labels.Rect
	lone_card = |win_w, win_h| { x: Theme.edge_l, y: Theme.body_top, w: Theme.right_edge(win_w) - Theme.edge_l, h: cards_foot(win_h) - Theme.body_top }

	# the cards the tab draws, the one list it draws them from and the gate
	# judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| boxes_of(model, cards(model))

	boxes_of : Ui.Model, Cards -> List(Labels.Mark)
	boxes_of = |model, c| {
		w = model.win.w
		h = model.win.h
		if bare(model) {
			[Marks.figure("lifts", lone_card(w, h))]
		} else {
			wt = c.sl.weeks_top
			List.concat([Marks.figure("lifts", c.lb), Marks.figure("last session", c.sb)], if (charted_col(model)) [Marks.figure("sessions a week", weeks_box(w, wt)), Marks.figure("tonnage", ton_box(w, h, wt))] else [])
		}
	}
	# ── the weeks chart's count axis ───────────────────────────────────────
	# Sessions a week on a scale from zero to at least three, its top on a
	# round count, with a tick at every step of 1, 2 or 5 sessions that
	# leaves at most five on the bars' height. The labels stand left of the
	# bars, so the bars start past the widest of them.
	count_scale : List(Db.StrengthWeek) -> { hi : F32, step : F32 }
	count_scale = |weeks| {
		top = List.fold(weeks, 3, |a, w| I64.max(a, w.total))
		step = Chart.nice_step({ lo: 0.0, hi: I64.to_f32(top) }, 5)
		round = I64.max(1, F32.round_to_i64_try(step) ?? 1)
		{ hi: I64.to_f32(((top + round - 1) // round) * round), step: I64.to_f32(round) }
	}

	WeeksAxis : { box : Labels.Rect, ticks : List(Chart.Tick), hi : F32 }

	weeks_axis : Scene.Measure, Ui.Model, F32 -> WeeksAxis
	weeks_axis = |measure, model, weeks_top| {
		rx = right_x(model.win.w)
		sc = count_scale(model.lifts.strength.weeks)
		scale = { lo: 0.0, hi: sc.hi }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, sc.step, Points)
		x = rx + List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data))) + Theme.tick_gap
		box = { x, y: bars_top(weeks_top), w: rx + right_w(model.win.w) - x, h: bars_h }
		{ box, ticks: Chart.ticks(scale, box, sc.step, Points), hi: sc.hi }
	}

	# ── the tonnage chart's geometry ───────────────────────────────────────
	# The plot runs the column's width; each month shown stands at the
	# middle of its equal slot, tonnage from zero at the plot's bottom to the
	# heaviest plotted month, which stands a value label's height below the
	# top so its label stays inside the plot.
	TonGeom : { box : Labels.Rect, slots : List(Db.TonMonth), hi : F64 }

	ton_geom : Scene.Measure, Ui.Model, F32 -> TonGeom
	ton_geom = |measure, model, weeks_top| {
		rw = right_w(model.win.w)
		ton = ton_span(tight(model.win.w), model.win.h, weeks_top)
		slots = ton_months(measure, model.lifts.strength.mass, model.lifts.strength.tonnage, rw, ton_most)
		{ box: { x: right_x(model.win.w), y: ton.top, w: rw, h: ton.bottom - ton.top }, slots, hi: List.fold(List.keep_if(slots, plotted), 1.0, |a, m| F64.max(a, m.kg)) }
	}

	slot_x : TonGeom, U64 -> F32
	slot_x = |g, i| g.box.x + (U64.to_f32(i) + 0.5) * g.box.w / U64.to_f32(U64.max(1, List.len(g.slots)))

	ton_head : F32
	ton_head = Theme.value_size + Theme.label_gap + Marks.dot_r(Mid)

	ton_at : TonGeom -> (U64, F64 -> Labels.Pt)
	ton_at = |g| |i, kg| {
		reach = g.box.h - F32.min(ton_head, g.box.h / 2.0)
		{ x: slot_x(g, i), y: g.box.y + g.box.h - f32(kg / g.hi) * reach }
	}

	# the axis's two rows under the plot: each month's name, then its
	# coverage a row below
	ton_row : F32
	ton_row = Theme.tick_size + 3.0

	# The tonnage key, under the coverage row: a swatch of each mark the
	# chart draws, then its words, the next swatch 14px past the words' end;
	# an item that would pass the column's right edge starts a row below.
	key_size : F32
	key_size = 11.0

	TonKey : { name : Str, whole : Bool, at : Labels.Pt, text_x : F32, y : F32 }

	ton_key : Scene.Measure, Labels.Rect -> List(TonKey)
	ton_key = |measure, box| {
		left = box.x
		right = box.x + box.w
		top = box.y + box.h + Theme.tick_gap + 2.0 * ton_row + 6.0
		r = Theme.dot_r
		(
			List.fold(
				ton_key_names,
				{ x: left, y: top, row: [] },
				|acc, k| {
					tw = measure(k.name, key_size, Data)
					lead = |at| Marks.label_x({ x: at, y: 0.0, w: 2.0 * r, h: 2.0 * r })
					wrap = acc.x > left and lead(acc.x) + tw > right
					x = if (wrap) left else acc.x
					y = if (wrap) (acc.y + key_size + 4.0) else acc.y
					text_x = lead(x)
					{ x: text_x + tw + 14.0, y, row: List.append(acc.row, { name: k.name, whole: k.whole, at: { x: x + r, y: y + key_size / 2.0 }, text_x, y }) }
				},
			)
		).row
	}

	# the box a point's mark covers, a dot or a ring
	pt_box : Labels.Pt -> Labels.Rect
	pt_box = |p| {
		r = Marks.dot_r(Data)
		{ x: p.x - r, y: p.y - r, w: 2.0 * r, h: 2.0 * r }
	}

	# whether the tonnage chart draws: from the second finished month, in a
	# window that leaves it its least height
	ton_drawn : Ui.Model, F32 -> Bool
	ton_drawn = |model, weeks_top| charted_col(model) and ton_charted(model.lifts.strength.tonnage) and (ton_span(tight(model.win.w), model.win.h, weeks_top)).drawn and !(bare(model))

	# a session line's pitch, and the tighter one a long session falls back to
	last_pitch : F32
	last_pitch = 17.0

	tight_pitch : F32
	tight_pitch = 14.0

	# the clearance between the session card's last line and the weeks
	# heading: the session card's padding, the gap to the weeks card and
	# that card's padding; and the height of the hint line a scrolled card
	# writes under its lines
	card_gap : F32
	card_gap = 2.0 * Theme.card_pad + Theme.card_gap

	hint_h : F32
	hint_h = 14.0

	# The latest session card: its lines start under the session name (and
	# under the unlogged note when it shows). Three lines or fewer, with no
	# unlogged note, place the weeks heading at `least`; the note pushes it
	# down by its own height. A longer session grows the card down, taking
	# height from the tonnage chart until that chart is down to ton_least: at
	# the full pitch when every line fits that way, else at the tight pitch.
	# Lines past that scroll, and the card gives one hint_h of its room to
	# the hint line under them, so the hint keeps the card_gap clearance
	# above the weeks heading that a last line does. On a tight window the
	# weeks key's own row takes key_drop from the tonnage chart's height,
	# and the card's least is one line shorter, so the chart keeps its
	# least height on the smallest window.
	last_card : F32, U64, Bool -> { top : F32, pitch : F32, room : F32, scrolls : Bool, weeks_top : F32 }
	last_card = |win_h, n, note| last_card_at(win_h, n, note, Bool.False)

	# the drop from the session card's first text to its first line: under
	# the heading and the session's name, and under the unlogged note when
	# it shows
	head_drop : Bool -> F32
	head_drop = |note| if (note) 52.0 else 40.0

	last_card_at : F32, U64, Bool, Bool -> { top : F32, pitch : F32, room : F32, scrolls : Bool, weeks_top : F32 }
	last_card_at = |win_h, n, note, narrow| {
		first_y = lift_top + head_drop(note)
		least = first_y + (if (narrow) 2.0 else 3.0) * last_pitch + card_gap
		at0 = ton_span(narrow, win_h, if (narrow) key_drop else 0.0)
		most = (at0.bottom - ton_least - at0.top).max(least)
		place = |pitch| (first_y + U64.to_f32(n) * pitch + card_gap).min(most).max(least)
		fits = |pitch| U64.to_f32(n) * pitch <= place(pitch) - card_gap - first_y
		pitch = if (fits(last_pitch)) last_pitch else tight_pitch
		weeks_top = place(pitch)
		fit = weeks_top - card_gap - first_y
		if (fits(pitch)) { top: first_y, pitch, room: fit, scrolls: Bool.False, weeks_top }
		else { top: first_y, pitch, room: fit - hint_h, scrolls: Bool.True, weeks_top }
	}

	# The session card where it stands: under the list, every line at the
	# full pitch and the weeks heading at the right column's top; else at
	# the right column's head (last_card_at).
	session_card : Ui.Model -> { top : F32, pitch : F32, room : F32, scrolls : Bool, weeks_top : F32 }
	session_card = |model| session_card_of(model, session_place(model))

	session_card_of : Ui.Model, Place -> { top : F32, pitch : F32, room : F32, scrolls : Bool, weeks_top : F32 }
	session_card_of = |model, p| {
		n = List.len(last_lines(model))
		note = unlogged_note(model.lifts.strength.unlogged) != ""
		if p.left {
			if Theme.narrow(model.win.w) {
				top = p.top + Theme.card_pad + head_drop(note)
				room = (cards_foot(model.win.h) - Theme.card_pad - hint_h - top).max(last_pitch)
				{ top, pitch: last_pitch, room, scrolls: U64.to_f32(n) * last_pitch > room, weeks_top: lift_top }
			} else {
				{ top: p.top + Theme.card_pad + head_drop(note), pitch: last_pitch, room: U64.to_f32(n) * last_pitch, scrolls: Bool.False, weeks_top: lift_top }
			}
		} else {
			last_card_at(model.win.h, n, note, tight(model.win.w))
		}
	}

	# the latest session's lines: one per logged exercise, or the one line
	# that says why there are none; empty when there is no session
	last_lines : Ui.Model -> List(Str)
	last_lines = |model| {
		sv = model.lifts.strength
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
	# its top, the last offset the card may scroll to, where the card's
	# scrollbar sits, the hint under the lines, and the weeks heading's top
	# under the card
	LastShown : { rows : List({ s : Str, y : F32 }), off : U64, last : U64, n_shown : U64, total : U64, at : { x : F32, top : F32, bottom : F32, hint_x : F32 }, hint : Str, weeks_top : F32 }

	shown_last : Ui.Model -> LastShown
	shown_last = |model| (cards(model)).sl

	shown_last_of : Ui.Model, Place -> LastShown
	shown_last_of = |model, p| {
		lines = last_lines(model)
		total = List.len(lines)
		card = session_card_of(model, p)
		heights = List.repeat(card.pitch, total)
		last = Scroll.last_offset(heights, card.room)
		off = model.lifts.last_off.min(last)
		n_shown = Scroll.shown(heights, off, card.room)
		{
			rows: List.map_with_index(List.take_first(List.drop_first(lines, off), n_shown), |s, i| { s, y: card.top + U64.to_f32(i) * card.pitch }),
			off,
			last,
			n_shown,
			total,
			at: { x: p.x + p.w + 8.0, top: card.top, bottom: card.top + card.room, hint_x: p.x },
			hint: card_hint(off, n_shown, total),
			weeks_top: card.weeks_top,
		}
	}

	# the last offset the session card may scroll to
	last_last : Ui.Model -> U64
	last_last = |model| (shown_last(model)).last

	# the last offsets the lifts list and the session card may scroll to,
	# from one placing of the lifts
	ends : Ui.Model -> { lifts : U64, card : U64 }
	ends = |model| {
		s = shown_lifts(model, Scene.measure_of(model))
		{ lifts: s.last, card: (cards_of(model, s)).sl.last }
	}

	# whether a wheel at a point scrolls the session card rather than the
	# lifts list: only over the card, from its heading down to the weeks
	# heading, and only when the card has lines to scroll, which a card
	# under the list never has
	wheels_card : Ui.Model, F32, F32 -> Bool
	wheels_card = |model, x, y| x >= right_x(model.win.w) and y >= lift_top and scrolls_at(shown_last(model), y)

	scrolls_at : LastShown, F32 -> Bool
	scrolls_at = |sl, y| y < sl.weeks_top and sl.last > 0

	# ── every string the view writes, placed ───────────────────────────────
	# All of it is fixed: the title, each lift's name and values, the scroll
	# hints, the latest session, the weeks chart's captions, the tonnage
	# captions and the footer.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| scene_with(model, measure, shown_lifts(model, measure), cards(model))

	# the scene from a layout the frame already computed
	scene_with : Ui.Model, Scene.Measure, Shown, Cards -> List(Labels.Placed(Scene.Item))
	scene_with = |model, measure, s, c| Labels.place(texts(model, measure, s, c), obstacles(model, measure, c))

	# what a label that picks its spot keeps clear of: the chrome, the
	# tonnage chart's points and its key's swatches, and its line
	obstacles : Ui.Model, Scene.Measure, Cards -> Labels.Obstacles
	obstacles = |model, measure, c| {
		weeks_top = chart_top(model.win.w, c.sl.weeks_top)
		if ton_drawn(model, weeks_top) {
			g = ton_geom(measure, model, weeks_top)
			{ boxes: List.concat(Chrome.boxes(model, measure), List.map(ton_marks(measure, g), |m| m.box)), segs: ton_segs(g.slots, ton_at(g)) }
		} else {
			{ boxes: Chrome.boxes(model, measure), segs: [] }
		}
	}

	# the tonnage chart's shapes the gate holds text off: each plotted
	# month's dot or ring, and each key swatch
	ton_marks : Scene.Measure, TonGeom -> List(Labels.Mark)
	ton_marks = |measure, g| {
		at = ton_at(g)
		List.concat(
			List.keep_oks(List.map_with_index(g.slots, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ key: "the ${month_label(e.m)} tonnage point", box: pt_box(at(e.i, e.m.kg)) }) else Err(Unplotted)),
			List.map(ton_key(measure, g.box), |k| { key: "the ${k.name} swatch", box: pt_box(k.at) }),
		)
	}

	# the value labels' and the axis ticks' turns: after every fixed text
	prio_value : U64
	prio_value = 1

	prio_tick : U64
	prio_tick = 2

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	# With no strength session on record the tab is one line saying what
	# fills it: no weeks chart of empty weeks, no tonnage heading over no
	# tonnage, no lifts column. The line is the first run while no activity
	# exists at all.
	bare : Ui.Model -> Bool
	bare = |model| model.lifts.strength.last.id < 0

	empty_text : Ui.Model -> Str
	empty_text = |model| if (Chrome.first_run(model)) Chrome.first_run_text else no_lifts_text

	no_lifts_text : Str
	no_lifts_text = "no strength session yet - a weight training session synced from Strava fills this tab, then press R"

	texts : Ui.Model, Scene.Measure, Shown, Cards -> List(Labels.Label(Scene.Item))
	texts = |model, measure, s, placed| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		# the unit every view reads in (Db.units!): config units when set,
		# else what the stored weights were entered in
		units = model.lifts.strength.mass
		sv = model.lifts.strength
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		at_in = |region| |str, sz, x, y, c| Scene.fixed(measure, Scene.data(str, sz, c), { x, y, align: Left }, region)
		vx = values_x - left_shift(win_w)
		narrow = tight(win_w)
		# a right column line, cut to the column on a tight window
		col = |str, sz| if (narrow) cut(measure, str, sz, right_w(win_w)) else str
		# the title, wrapped to the panel, and an empty tab's line, wrapped to
		# its card, on a tight window
		lines_in = |region, room| |str, sz, x, y, c| List.map_with_index(if (narrow) wrap_to(measure, str, sz, room) else [str], |l, i| at_in(region)(l, sz, x, y + U64.to_f32(i) * (sz + 3.0), c))
		lines = lines_in(panel, panel.x + panel.w - 36.0)
		foot = Scene.fixed(measure, Chrome.hint(model, measure, Scene.data(hint_text, 13.0, ink_faint), 36.0), { x: 36.0, y: win_h - 30.0, align: Left }, panel)
		# ── lifts, the headline, each with its latest e1RM under its weights
		lb = list_box_of(model, s)
		in_list = at_in(lb)
		lifts =
			if List.is_empty(sv.lifts) {
				[in_list("no lift logged with its weight yet", 13.0, name_left, lift_top, ink_muted)]
			} else {
				List.concat(
					List.join(List.map(s.rows, |r| List.concat(List.map_with_index(r.lines, |line, i| in_list(line, name_size, name_left, r.y + U64.to_f32(i) * name_pitch, Theme.ink)), [in_list(cut(measure, e1rm_line(units, r.l), name_size, s.at.x - 4.0 - vx), name_size, vx, r.mid - name_size / 2.0, ink_muted), in_list(cut(measure, trend_note(units, r.l), e1rm_size, s.at.x - 4.0 - vx), e1rm_size, vx, r.mid - name_size / 2.0 + e1rm_drop, ink_faint)]))),
					Scroll.hints(measure, s.at, s.off, s.n_shown, List.len(sv.lifts), lb),
				)
			}
		rx = right_x(win_w)
		rw = right_w(win_w)
		sl = placed.sl
		weeks_top = sl.weeks_top
		ct = chart_top(win_w, weeks_top)
		sb = placed.sb
		sp = placed.p
		sx = sp.x
		sy = sp.top + Theme.card_pad
		# a session line, cut to the room its card gives it
		scol = |str, sz| cut(measure, str, sz, sp.w)
		wb = weeks_box(win_w, weeks_top)
		tb = ton_box(win_w, win_h, weeks_top)
		in_session = at_in(sb)
		in_weeks = at_in(wb)
		in_ton = at_in(tb)
		last =
			if sv.last.id < 0 {
				[in_session("no strength session yet", 13.0, sx, sy, ink_muted)]
			} else {
				head = if (List.is_empty(sv.last.log.rows)) "last session - ${sv.last.day}" else "last logged session - ${sv.last.day}"
				note = unlogged_note(sv.unlogged)
				List.join([
					[in_session(scol(head, 13.0), 13.0, sx, sy, Theme.ink), in_session(scol((List.first(Wrap.fit(sv.last.name, 46, 1))).ok_or(""), 12.0), 12.0, sx, sy + 18.0, ink_faint)],
					if (note == "") [] else [in_session(scol((List.first(Wrap.fit(note, 46, 1))).ok_or(""), 11.0), 11.0, sx, sy + 34.0, ink_faint)],
					List.map(sl.rows, |r| in_session(scol(r.s, 12.0), 12.0, sx, r.y, ink_muted)),
					if (sl.hint == "") [] else [Scene.fixed(measure, Scene.data(sl.hint, 10.0, ink_faint), { x: sx, y: sl.at.bottom + 2.0, align: Left }, sb)],
				])
			}
		weeks =
			if List.is_empty(sv.weeks) {
				[]
			} else {
				wa = weeks_axis(measure, model, ct)
				# the axis's two ends under the bars, the oldest left and the
				# running week right; a column too narrow for both side by side
				# names the running week alone, and a tight window, whose
				# column holds neither, leaves the row out (foot_at)
				ends_y = bars_top(ct) + bars_h + 6.0
				both = measure("12 weeks ago", 11.0, Data) + 8.0 + measure("this week so far", 11.0, Data) <= rx + rw - wa.box.x
				List.join([
					if (both and !narrow) [in_weeks("12 weeks ago", 11.0, wa.box.x, ends_y, ink_faint)] else [],
					if (narrow) [] else [Scene.fixed(measure, Scene.data("this week so far", 11.0, ink_faint), { x: rx + rw, y: ends_y, align: Right }, wb)],
					Chart.tick_texts(measure, wa.ticks, wa.box, prio_tick, wb),
				])
			}
		# under two finished months the tonnage chart has no line, and its
		# place says so in words, with the months it has under them
		ton = ton_span(narrow, win_h, ct)
		ton_words =
			if ton_charted(sv.tonnage) or !(ton.drawn) {
				[]
			} else {
				words = Wrap.fit(ton_short_text(finished(sv.tonnage)), Wrap.cols_for(rw, 7.4), 2)
				below = ton.top + U64.to_f32(List.len(words)) * 16.0 + 4.0
				List.concat(
					List.map_with_index(words, |l, i| in_ton(l, 12.0, rx, ton.top + U64.to_f32(i) * 16.0, ink_muted)),
					List.map_with_index(tonnage_caption(units, sv.tonnage), |l, i| in_ton(col(l, 11.0), 11.0, rx, below + U64.to_f32(i) * 15.0, ink_faint)),
				)
			}
		# the tonnage chart's text: each month's name and coverage under its
		# slot, each plotted month's value at its point, and the key
		ton_chart =
			if ton_drawn(model, ct) {
				g = ton_geom(measure, model, ct)
				at = ton_at(g)
				# the slots whose month and coverage both have room (Chart.roomy,
				# judged by the wider of the two), so the two rows name the same
				# months on a chart too narrow for every one
				all_xs = |label| List.map_with_index(g.slots, |m, i| { x: slot_x(g, i), label: label(m) })
				wider = |m| if (measure(coverage_label(m), Theme.tick_size, Data) >= measure(month_label(m), Theme.tick_size, Data)) coverage_label(m) else month_label(m)
				kept = List.map(Chart.roomy(measure, all_xs(wider), Theme.tick_size), |t| t.x)
				xs = |label| List.keep_if(all_xs(label), |t| List.contains(kept, t.x))
				List.join([
					Chart.x_texts(measure, xs(month_label), g.box, tb),
					Chart.x_texts(measure, xs(coverage_label), { ..g.box, h: g.box.h + ton_row }, tb),
					Chart.value_texts(measure, Chart.stated(ton_values(units, g.slots, at)), ton_segs(g.slots, at), prio_value, { x: g.box.x, y: g.box.y - Theme.label_gap, w: g.box.w, h: g.box.h + Theme.label_gap }),
					List.map(ton_key(measure, g.box), |k| in_ton(k.name, key_size, k.text_x, k.y, ink_muted)),
				])
			} else {
				[]
			}
		if bare(model) {
			List.join([lines(title_text, 15.0, 36.0, (if (narrow) 60.0 else 70.0), ink_muted), lines_in(lone_card(win_w, win_h), (lone_card(win_w, win_h)).w - 2.0 * Theme.card_pad)(empty_text(model), 13.0, name_left, lift_top, ink_muted), [foot]])
		} else List.join([
			lines(title_text, 15.0, 36.0, (if (narrow) 60.0 else 70.0), ink_muted),
			lifts,
			last,
			if (charted_col(model)) [in_weeks(col(weeks_heading, 12.0), 12.0, rx, weeks_top, ink_muted)] else [],
			if (charted_col(model)) List.map(key_rows(measure, win_w, weeks_top), |k| in_weeks(k.name, 12.0, k.text_x, k.swatch.y - 1.0, ink_muted)) else [],
			if (charted_col(model)) weeks else [],
			if (charted_col(model)) [in_ton(col("tonnage - volume, not strength", 12.0), 12.0, rx, ton_top(narrow, ct), ink_muted)] else [],
			if (charted_col(model)) ton_words else [],
			ton_chart,
			[foot],
		])
	}

	# the shapes no text may cover but its own: the pills, the cards, each
	# lift's sparkline and direction mark, both scrollbars, the weeks chart
	# and its key's swatches, and, while the tonnage chart draws, its points
	# and its key's swatches
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		s = shown_lifts(model, measure)
		h = Scroll.hidden(s.off, s.n_shown, List.len(model.lifts.strength.lifts))
		c = cards(model)
		sl = c.sl
		hl = Scroll.hidden(sl.off, sl.n_shown, sl.total)
		ct = chart_top(model.win.w, sl.weeks_top)
		if (bare(model)) List.concat(Chrome.marks(model), boxes_of(model, c)) else List.join([
			Chrome.marks(model),
			boxes_of(model, c),
			List.join(List.map(s.rows, |r| if (first_day(r.l)) [{ key: "the ${r.l.exercise} point", box: lone_box(model.win.w, r.mid) }] else List.concat([{ key: "the ${r.l.exercise} sparkline", box: spark_box(model.win.w, s.spark_x, r.mid) }], if (direction(r.l.trend).is_ok()) [{ key: "the ${r.l.exercise} direction", box: arrow_box(model.win.w, r.mid) }] else []))),
			if (h.above == 0 and h.below == 0) [] else [{ key: "the scrollbar", box: { x: s.at.x, y: s.at.top, w: 3.0, h: s.at.bottom - s.at.top } }],
			if (hl.above == 0 and hl.below == 0) [] else [{ key: "the session card's scrollbar", box: { x: sl.at.x, y: sl.at.top, w: 3.0, h: sl.at.bottom - sl.at.top } }],
			if (List.is_empty(model.lifts.strength.weeks) or !(charted_col(model))) [] else [{ key: "the weeks chart", box: { ..(weeks_axis(measure, model, ct)).box, h: bars_h + 1.0 } }],
			if (charted_col(model)) List.map(key_rows(measure, model.win.w, sl.weeks_top), |k| { key: "the ${k.name} swatch", box: k.swatch }) else [],
			if (ton_drawn(model, ct)) ton_marks(measure, ton_geom(measure, model, ct)) else [],
		])
	}

	# A frame places the lifts once, in the fonts the window draws with, and
	# every card, shape and text reads that one placing (frame_of).
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		sv = model.lifts.strength
		f = frame_of(model)
		Marks.draw!(frame, shapes_with(model, measure, f.s, f.c))
		if !(List.is_empty(sv.lifts)) {
			Scroll.draw!(frame, f.s.at, f.s.off, f.s.n_shown, List.len(sv.lifts))
		}
		Scroll.draw!(frame, f.c.sl.at, f.c.sl.off, f.c.sl.n_shown, f.c.sl.total)
		Scene.draw!(frame, model, scene_with(model, measure, f.s, f.c))
		Ok({})
	}

	# the lifts on screen and the cards placed from them, in the window's
	# own fonts: what one frame draws from
	frame_of : Ui.Model -> { s : Shown, c : Cards }
	frame_of = |model| {
		s = shown_lifts(model, Scene.measure_of(model))
		{ s, c: cards_of(model, s) }
	}

	# the marks under the text: the cards; each shown lift's sparkline, its
	# newest point and its direction; the weeks key's swatches; then the
	# weeks and tonnage charts
	shapes : Ui.Model, Scene.Measure, Shown -> List(Marks.Shape)
	shapes = |model, measure, s| shapes_with(model, measure, s, cards(model))

	shapes_with : Ui.Model, Scene.Measure, Shown, Cards -> List(Marks.Shape)
	shapes_with = |model, measure, s, c| List.join([Marks.boxes(boxes_of(model, c)), List.join(List.map(s.rows, |r| lift_shapes(model.win.w, s.spark_x, r))), key_shapes(model, measure, c), Chart.shapes(charts_of(model, measure, c))])

	# the weeks key's swatches, in the colours the stacks draw their parts
	key_shapes : Ui.Model, Scene.Measure, Cards -> List(Marks.Shape)
	key_shapes = |model, measure, c|
		if bare(model) or !(charted_col(model)) {
			[]
		} else {
			List.join(List.map(key_rows(measure, model.win.w, c.sl.weeks_top), |k| Marks.swatch_bar(k.swatch, Chart.stressed(Chart.color(k.role), Plain))))
		}

	# The right column's charts as the chart module draws them: the weeks as
	# stacks on their count axis, a rule at each count above zero, sessions
	# with sets in lifting's colour at the base and those without in the
	# neutral ink, the running week faded; and, from the second finished
	# month (ton_charted), the tonnage of each month shown (ton_series) and
	# its key's two marks.
	charts : Ui.Model, Scene.Measure -> List(Chart.Series)
	charts = |model, measure| charts_of(model, measure, cards(model))

	charts_of : Ui.Model, Scene.Measure, Cards -> List(Chart.Series)
	charts_of = |model, measure, c| {
		sv = model.lifts.strength
		sl = c.sl
		n_w = List.len(sv.weeks)
		weeks =
			if n_w > 0 and !(bare(model)) and charted_col(model) {
				wa = weeks_axis(measure, model, chart_top(model.win.w, sl.weeks_top))
				gap = 4.0
				bw = (wa.box.w - gap * U64.to_f32(n_w - 1)) / U64.to_f32(n_w)
				unit_h = bars_h / wa.hi
				base = wa.box.y + bars_h
				stack = |w, i| {
					with_h = I64.to_f32(w.with_sets) * unit_h
					without_h = I64.to_f32(w.total - w.with_sets) * unit_h
					{ box: { x: wa.box.x + U64.to_f32(i) * (bw + gap), y: base - with_h - without_h, w: bw, h: with_h + without_h }, parts: [{ len: with_h, role: Strength }, { len: without_h, role: Compare }], stress: if (i + 1 == n_w) Running else Plain }
				}
				[
					Grid({ ys: List.keep_oks(wa.ticks, |t| if (t.v > 0.0) Ok(t.y) else Err(Zero)), x0: wa.box.x, x1: wa.box.x + wa.box.w }),
					Stacks({ stacks: List.map_with_index(sv.weeks, stack) }),
					Baseline({ x0: wa.box.x, x1: wa.box.x + wa.box.w, y: base }),
				]
			} else {
				[]
			}
		tonnage =
			if ton_drawn(model, chart_top(model.win.w, sl.weeks_top)) {
				g = ton_geom(measure, model, chart_top(model.win.w, sl.weeks_top))
				key = ton_key(measure, g.box)
				List.concat(
					ton_series(g.slots, ton_at(g)),
					[
						Dots({ pts: List.keep_oks(key, |k| if (k.whole) Ok(k.at) else Err(Part)), size: Changed, role: Strength }),
						Hollow({ pts: List.keep_oks(key, |k| if (k.whole) Err(Whole) else Ok(k.at)), role: Compare }),
					],
				)
			} else {
				[]
			}
		List.concat(weeks, tonnage)
	}

	# The tonnage chart's series: each run of whole months a smoothed line in
	# lifting's colour, each run touching a part month dashed in the neutral
	# ink, a dot on every whole month and a hollow ring on every part month,
	# under half logged or in progress. A month that is not plotted is a gap.
	ton_series : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Chart.Series)
	ton_series = |ms, at| {
		pts = ton_points(ms, at)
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
				Dots({ pts: List.keep_oks(pts, |p| if (p.whole) Ok(p.at) else Err(Part)), size: Changed, role: Strength }),
				Hollow({ pts: List.keep_oks(pts, |p| if (p.whole) Err(Whole) else Ok(p.at)), role: Compare }),
			],
		])
	}

	# The tonnage chart's points: one per plotted month, in its month's slot,
	# and whether the month is whole (a dot) or a part (a ring).
	ton_points : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ at : Labels.Pt, whole : Bool })
	ton_points = |ms, at| List.keep_oks(List.map_with_index(ms, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ at: at(e.i, e.m.kg), whole: whole(e.m) }) else Err(Unplotted))

	# each plotted month's tonnage, stated at its point in the view's unit
	ton_values : [Metric, Imperial], List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Chart.Value)
	ton_values = |units, ms, at| List.keep_oks(List.map_with_index(ms, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ kind: End, at: at(e.i, e.m.kg), value: ton_label(units, e.m.kg), role: Strength }) else Err(Unplotted))

	# the tonnage line's segments, point to point, for the value labels to
	# keep off
	ton_segs : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Labels.Seg)
	ton_segs = |ms, at| List.join(List.map(join_runs(ms, at), |run| List.map2(List.drop_last(run.pts, 1), List.drop_first(run.pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })))
}

# the direction mark is the e1RM trend's: rising up, falling down, flat
# level; a trend too unclear to read, and no trend, draw none
expect Strength.direction(Fit(trend_of(Rising))) == Ok(Up) and Strength.direction(Fit(trend_of(Falling))) == Ok(Down)
expect Strength.direction(Fit(trend_of(Flat))) == Ok(Flat)
expect Strength.direction(Fit(trend_of(Unclear))) == Err(NoMark)
expect Strength.direction(TooShort({ days: 5, span_days: 30 })) == Err(NoMark) and Strength.direction(NoEstimate) == Err(NoMark)
# half the sessions logged is the bar a month's tonnage needs
expect Strength.measured({ month: "2026-10", kg: 1.0, covered: 5, total: 10, partial: Bool.False })
expect !(Strength.measured({ month: "2026-08", kg: 1.0, covered: 3, total: 7, partial: Bool.False }))
expect Strength.month_name("2026-11") == "Nov" and Strength.month_name("bad") == "bad"
# the lines under the words that stand in for the tonnage chart name the
# last complete month and the month in progress, each with its coverage
expect Strength.tonnage_caption(Metric, [{ month: "2026-10", kg: 18400.0, covered: 6, total: 10, partial: Bool.False }, { month: "2026-11", kg: 3300.0, covered: 1, total: 3, partial: Bool.True }]) == ["Oct 18.4 t, 6/10 logged, 3.1 t each", "Nov 3.3 t so far, 1/3 logged, 3.3 t each"]
expect Strength.tonnage_caption(Imperial, [{ month: "2026-10", kg: 8346.0, covered: 6, total: 10, partial: Bool.False }]) == ["Oct 18.4k lb, 6/10 logged, 3.1k lb each"]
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
expect Strength.set_text(Imperial, { exercise: "Curl", sets: 3, reps: 8, kg: 11.3398, hold_s: 0, per_side: Bool.False }) == "Curl  3x8 @ 25 lb"
expect Strength.set_text(Imperial, { exercise: "Curl", sets: 3, reps: 0, kg: 9.0718474, hold_s: 60, per_side: Bool.False }) == "Curl  3x60s hold @ 20 lb"
# the newer unlogged sessions are named on one muted line
expect Strength.unlogged_note([]) == "" and Strength.unlogged_note([{ day: "2026-11-07", name: "a" }]) == "newer, no sets logged: 2026-11-07"
expect Strength.unlogged_note([{ day: "2026-11-07", name: "a" }, { day: "2026-11-04", name: "b" }]) == "newer, no sets logged: 2026-11-07, 2026-11-04"
# at the minimum layout (the default window at the default scale) a short
# session leaves the charts where three lines put them, five lines still
# fit at the full pitch, and six at the tight pitch
expect {
	two = Strength.last_card(600.0, 2, Bool.False)
	three = Strength.last_card(600.0, 3, Bool.False)
	five = Strength.last_card(600.0, 5, Bool.False)
	six = Strength.last_card(600.0, 6, Bool.False)
	two.weeks_top == three.weeks_top
		and !(five.scrolls)
		and five.pitch == Strength.last_pitch
		and !(six.scrolls)
		and six.pitch == Strength.tight_pitch
}
# the unlogged note's line pushes the card's lines down
expect {
	four = Strength.last_card(600.0, 4, Bool.False)
	noted = Strength.last_card(600.0, 4, Bool.True)
	noted.top > four.top
}
# twelve lines scroll there, after the tonnage chart has given all but its
# least height; a taller window holds them at the full pitch
expect {
	twelve = Strength.last_card(600.0, 12, Bool.False)
	ton = Strength.ton_span(Bool.False, 600.0, twelve.weeks_top)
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
	row = |kgs, dir| { l: { exercise: "Curl", points: List.map(kgs, |kg| { day: "d", kg }), e1rm: HoldsOnly, trend: Fit(trend_of(dir)) }, y: 90.0, lines: ["Curl"], mid: 100.0 }
	pts = [{ x: 200.0, y: 107.0 }, { x: Strength.spark_right, y: 93.0 }]
	trend = |dir| Trend({ x: Strength.arrow_x, y: 100.0, dir })
	glyph = |dir| List.map(Chart.shapes([trend(dir)]), Marks.bounds)
	centre = |bs| List.map(bs, |b| b.y + b.h / 2.0)
	span = List.join([glyph(Up), glyph(Down)])
	lo = List.fold(span, 1000.0, |a, b| F32.min(a, b.y))
	hi = List.fold(span, 0.0, |a, b| F32.max(a, b.y + b.h))
	Strength.lift_series(980.0, 200.0, row([20.0, 30.0], Rising)) == [Line({ pts, role: Strength, how: Straight }), Dots({ pts: [{ x: Strength.spark_right, y: 93.0 }], size: End, role: Strength }), trend(Up)]
		and List.drop_first(Strength.lift_series(980.0, 200.0, row([30.0, 20.0], Falling)), 2) == [trend(Down)]
		and List.drop_first(Strength.lift_series(980.0, 200.0, row([25.0, 25.0], Flat)), 2) == [trend(Flat)]
		and List.drop_first(Strength.lift_series(980.0, 200.0, row([20.0, 30.0], Unclear)), 2) == []
		and Chart.color(Strength) == Theme.strength_c
		and ((lo + hi) / 2.0 - 100.0).abs() < 0.01
		and List.all(centre(glyph(Flat)), |c| (c - 100.0).abs() < 0.01)
		and Marks.dot_r(End) > Theme.line_w and Marks.dot_r(End) <= 1.5 * Theme.line_w
}

# the name column is the longest name's width, up to its cap, and a name
# wider than the column wraps whole words onto more lines
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	short = [{ exercise: "Curl", points: [], e1rm: HoldsOnly, trend: NoEstimate }, { exercise: "Back Squat", points: [], e1rm: HoldsOnly, trend: NoEstimate }]
	long = List.append(short, { exercise: "Single Arm Half Kneeling Landmine Press With Rotation", points: [], e1rm: HoldsOnly, trend: NoEstimate })
	Strength.name_w(m, short, 980.0) == 60.0
		and Strength.name_w(m, long, 980.0) == Strength.name_cap
		and Strength.name_lines(m, "Back Squat", 60.0) == ["Back Squat"]
		and Strength.name_lines(m, "Single Arm Half Kneeling Landmine Press With Rotation", Strength.name_cap) == ["Single Arm Half Kneeling Landmine", "Press With Rotation"]
}

# the tonnage chart plots every month with sets logged: a month with none
# is a gap, never a point at zero, and breaks the line. A whole month, one
# finished with at least half its sessions logged, wears a dot, and whole
# months join smoothed; a month under half logged and the month in progress
# wear a ring, joined dashed. Every plotted month states its tonnage.
expect {
	m = |mo, kg, cv, pt| { month: mo, kg, covered: cv, total: 4, partial: pt }
	ms = [m("2026-08", 9000.0, 4, Bool.False), m("2026-09", 0.0, 0, Bool.False), m("2026-10", 8000.0, 1, Bool.False), m("2026-11", 9500.0, 2, Bool.False), m("2026-12", 1200.0, 1, Bool.True)]
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	Strength.ton_points(ms, at) == [{ at: at(0, 9000.0), whole: Bool.True }, { at: at(2, 8000.0), whole: Bool.False }, { at: at(3, 9500.0), whole: Bool.True }, { at: at(4, 1200.0), whole: Bool.False }]
		and Strength.join_runs(ms, at) == [{ kind: Thin, pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)] }]
		and Strength.ton_series(ms, at) == [Unmeasured({ pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)], role: Compare }), Dots({ pts: [at(0, 9000.0), at(3, 9500.0)], size: Changed, role: Strength }), Hollow({ pts: [at(2, 8000.0), at(4, 1200.0)], role: Compare })]
		and List.map(Strength.ton_values(Metric, ms, at), |v| v.value) == ["9.0 t", "8.0 t", "9.5 t", "1.2 t"]
		and List.map(Strength.ton_values(Metric, ms, at), |v| v.at) == [at(0, 9000.0), at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)]
		and Strength.tonnage_caption(Metric, ms) == ["Nov 9.5 t, 2/4 logged, 4.8 t each", "Dec 1.2 t so far, 1/4 logged, 1.2 t each"]
		and Strength.tonnage_caption(Metric, List.take_first(ms, 2)) == ["Sep no tonnage, 0/4 logged"]
}

# whole months side by side join in one smoothed run with a dot on each
expect {
	m = |mo, kg| { month: mo, kg, covered: 4, total: 4, partial: Bool.False }
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	ms = [m("2026-09", 9000.0), m("2026-10", 9020.0), m("2026-11", 9600.0)]
	Strength.ton_series(ms, at) == [Line({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], role: Strength, how: Smooth }), Dots({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], size: Changed, role: Strength }), Hollow({ pts: [], role: Compare })]
}

# Under each month the axis names it, the month in progress "so far", and
# how many of its strength sessions have their sets logged; a month with no
# strength session says so rather than 0/0
expect {
	m = |mo, cv, tt, pt| { month: mo, kg: 1000.0, covered: cv, total: tt, partial: pt }
	ms = [m("2026-09", 5, 9, Bool.False), m("2026-10", 0, 0, Bool.False), m("2026-11", 0, 4, Bool.False), m("2026-12", 1, 3, Bool.True)]
	List.map(ms, Strength.month_label) == ["Sep", "Oct", "Nov", "Dec so far"]
		and List.map(ms, Strength.coverage_label) == ["5/9 logged", "no session", "0/4 logged", "1/3 logged"]
}

# The axis runs over calendar months: a month with no strength session
# stands in its place as one with no session, across a year's end too; it
# starts no earlier than the oldest month on record, and holds the newest
# `k` months
expect {
	m = |mo, pt| { month: mo, kg: 1000.0, covered: 1, total: 2, partial: pt }
	months = |ms, k| List.map(Strength.ton_slots(ms, k), |s| s.month)
	gap = (List.get(Strength.ton_slots([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 12), 1)) ?? m("", Bool.False)
	months([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 12) == ["2026-09", "2026-10", "2026-11", "2026-12"]
		and gap.total == 0 and gap.covered == 0
		and months([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 2) == ["2026-11", "2026-12"]
		and months([m("2025-11", Bool.False), m("2026-02", Bool.False)], 12) == ["2025-11", "2025-12", "2026-01", "2026-02"]
		and months([], 12) == []
}

# The chart shows the most months whose slots each hold their widest text,
# the newest on the right: six months' coverage ten characters wide in a
# 300px column leaves room for four, a wide column for all six
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	ms = List.map(["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"], |mo| { month: mo, kg: 18000.0, covered: 4, total: 9, partial: Bool.False })
	List.map(Strength.ton_months(w, Metric, ms, 300.0, 12), |s| s.month) == ["2026-09", "2026-10", "2026-11", "2026-12"]
		and List.len(Strength.ton_months(w, Metric, ms, 1000.0, 12)) == 6
}

# the key names the dot "half or more logged" and the ring "under half, or
# so far", on one row when the column holds both and else the ring's item a
# row below at the column's left
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	box = { x: 100.0, y: 0.0, w: 400.0, h: 50.0 }
	wide = Strength.ton_key(w, box)
	narrow = Strength.ton_key(w, { ..box, w: 200.0 })
	top = box.y + box.h + Theme.tick_gap + 2.0 * Strength.ton_row + 6.0
	List.map(wide, |k| (k.name, k.whole)) == [("half or more logged", Bool.True), ("under half, or so far", Bool.False)]
		and List.map(wide, |k| k.y) == [top, top]
		and List.map(narrow, |k| k.text_x) == List.repeat(Marks.key_after(100.0 + Theme.dot_r * 2.0), 2)
		and List.map(narrow, |k| k.y) == [top, top + Strength.key_size + 4.0]
}

# the weeks chart's count axis: from zero to a round count at least three,
# its ticks a round step apart, at most five
expect {
	wk = |n| { mon: "2026-11-02", total: n, with_sets: 0 }
	Strength.count_scale([wk(1), wk(2)]) == { hi: 3.0, step: 1.0 }
		and Strength.count_scale([wk(4)]) == { hi: 4.0, step: 1.0 }
		and Strength.count_scale([wk(5)]) == { hi: 6.0, step: 2.0 }
		and Strength.count_scale([wk(8)]) == { hi: 8.0, step: 2.0 }
}

# a lift logged on one day draws its one point alone: a data dot at
# spark_right on the row's midline, no line and no direction mark, and its
# values name its weight and that it is the first day
expect {
	one = { l: { exercise: "Jerk", points: [{ day: "2026-12-08", kg: 13.6077711 }], e1rm: HoldsOnly, trend: NoEstimate }, y: 90.0, lines: ["Jerk"], mid: 100.0 }
	Strength.lift_series(980.0, 200.0, one) == [Dots({ pts: [{ x: Strength.spark_right, y: 100.0 }], size: Changed, role: Strength })]
		and Strength.lift_values(Imperial, one.l.points) == "30 lb, first day"
		and Strength.lift_values(Metric, one.l.points) == "13.6 kg, first day"
		and Strength.first_day(one.l)
}

# a lift's e1RM reads in the view's unit, a `~` marking one from past the
# reliable range, and each lift without one says why
expect {
	at = |kg, reps, approx| Strength.e1rm_text(Imperial, Est({ kg, reps, approx }))
	at(34.0194278, 8, Bool.False) == "e1RM 75 lb"
		and at(34.0194278, 12, Bool.True) == "e1RM ~75 lb"
		and Strength.e1rm_text(Metric, Est({ kg: 38.0, reps: 8, approx: Bool.False })) == "e1RM 38 kg"
		and Strength.e1rm_text(Metric, OverCeiling) == "no e1RM - every set over 12 reps"
		and Strength.e1rm_text(Metric, HoldsOnly) == "no e1RM - holds only"
		and Strength.e1rm_text(Metric, Unread) == "no e1RM until the next analyze"
}

# the e1RM line starts under the weights and ends inside a one-line row,
# above the next row's weights
expect Strength.e1rm_drop >= Strength.name_size and Strength.e1rm_drop + Strength.e1rm_size <= Strength.row_h

# a set done per side prints as its source wrote it, one side's reps marked
# /side, though it is stored with both sides counted
expect Strength.set_text(Imperial, { exercise: "Dumbbell Pass Through to Push Up", sets: 3, reps: 16, kg: 9.0718474, hold_s: 0, per_side: Bool.True }) == "Dumbbell Pass Through to...  3x8/side @ 20 lb"

# a tight window moves the sparkline's end, the mark and the weights left,
# so the weights' room ends short of the scrollbar and the right column;
# a window as wide as the smallest one keeps every column where it was
expect {
	vx = Strength.values_x - Strength.left_shift(632.0)
	Strength.left_shift(980.0) == 0.0 and Strength.spark_right_at(980.0) == Strength.spark_right and Strength.name_cap_at(980.0) == Strength.name_cap
		and Strength.right_x(980.0) == Theme.edge_l + Strength.left_w(980.0) + Strength.list_reach + Theme.card_gap + Theme.card_pad
		and vx + Strength.tight_values_room < Strength.right_x(632.0) and Strength.right_w(632.0) > 120.0
		and Strength.chart_top(980.0, 300.0) == 300.0 and Strength.chart_top(632.0, 300.0) == 300.0 + Strength.key_drop
}

# a lift row's two lines: its latest e1RM with the trend's rate a week, then
# the trend's range and the days under it; under the minimum, why there is
# no trend and what gives one; with no e1RM, its heaviest weights, then why
expect {
	lift = |e1rm, trend| { exercise: "Squat", points: [{ day: "2026-10-01", kg: 60.0 }, { day: "2026-11-01", kg: 70.0 }], e1rm, trend }
	est = Est({ kg: 80.0, reps: 5, approx: Bool.False })
	fit = lift(est, Fit({ ..trend_of(Rising), kg_per_week: 0.9, lo_kg_per_week: 0.5, hi_kg_per_week: 1.3 }))
	short = lift(est, TooFewDays({ days: 3, span_days: 20 }))
	none = lift(OverCeiling, NoEstimate)
	Strength.e1rm_line(Metric, fit) == "e1RM 80 kg, +0.9 kg/wk"
		and Strength.trend_note(Metric, fit) == "+0.5 to +1.3 a week, 11 days over 11 wks"
		and Strength.e1rm_line(Metric, short) == "e1RM 80 kg"
		and Strength.trend_note(Metric, short) == "no trend: 3 days over 2 wks, needs 4 days over 8 wks"
		and Strength.e1rm_line(Metric, none) == "60 kg to 70 kg"
		and Strength.trend_note(Metric, none) == "no e1RM - every set over 12 reps"
}

# a slope reading `dir`, eleven days over eleven weeks
trend_of : StrengthTrend.Direction -> StrengthTrend.Slope
trend_of = |dir| { kg_per_week: 1.0, lo_kg_per_week: 0.5, hi_kg_per_week: 1.5, direction: dir, days: 11, approx_days: 0, from: "2026-08-20", to: "2026-11-09", span_days: 81 }
