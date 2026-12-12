import rr.Color
import rr.Draw
import rr.Text
import core.Bus
import core.Fmt
import core.Sports
import core.Units
import Career
import Chart
import Chrome
import Db
import DisplayScale
import Labels
import Marks
import Scene
import Segmented
import Theme
import Ui

Curve :: [].{
	# ── the power view (TAB) ────────────────────────────────────────────────
	# One question at a glance: the athlete's best power at 5, 10, 20 and 60
	# minutes (5, 10 and 20 on a pace curve), this window against the
	# same-length window before it, and whether a test is due. A card under
	# the chips carries the threshold and the test line; under it a legend,
	# then one row per duration the curve has. Each row is its duration, a
	# track that shows the shape alone, and three right-aligned columns of
	# numbers, each naming its unit once in its header: this window's best
	# in the ink, the window before's in grey, and the change in the colour
	# of its direction. The track is one Chart dumbbell per row on a scale
	# the rows share: the window before a grey ring, this window a dot of
	# the same size in the sport's colour, joined by the hair connector,
	# with the scale's rules unbroken behind every row and its values once
	# under the last, the unit on the rightmost. Each colour means one
	# thing: the sport's this window, grey the window before, teal a gain,
	# coral a loss. The shapes and the strings come from one layout (story),
	# so the drawing, the label placer and the gate read the same positions.
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the marks under the text: the chips, the test card and its accent,
	# then the chart: the scale's rules, each row's dumbbell (row_series)
	# and the legend's marks, the rows' own
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| {
		crow = row_of(model)
		chips = List.join(List.map(controls(crow), |c| Segmented.shapes(c, model.mouse_x, model.mouse_y)))
		if has_records(model) {
			s = story(model, measure)
			g = s.g
			role = now_role(model.curve_family)
			rules = TimeGrid({ xs: List.map(rules_of(model.curve_family, g), |r| r.x), y0: g.top - rule_reach, y1: c_bot(g) + rule_reach })
			rows = List.join(List.map(s.pairs, |p| row_series(g, p, role)))
			legend = List.map(List.keep_if(s.legend, |e| e.dot), |e| Dumbbell({ y: s.legend_y + 9.0, ends: if (e.now) Now(e.x + 8.0) else Before(e.x + 8.0), role }))
			List.join([
				chips,
				Marks.card(s.card),
				Marks.block({ x: s.card.x, y: s.card.y + 6.0, w: 4.0, h: s.card.h - 12.0 }, if (s.note.due) Theme.gold_c else Theme.ink_faint),
				Chart.shapes(List.join([[rules], rows, legend])),
			])
		} else {
			chips
		}
	}

	# ── the rows: one per duration the curve has ─────────────────────────────
	# the durations the tab tells its story at, of those the curve's ladder
	# carries: the pace ladder stops at 20 minutes
	story_secs : List(I64)
	story_secs = [300, 600, 1200, 3600]

	# a row: its duration, this window's and the window before's best at it
	# (0 for none), whether the record book holds any best at it, and its
	# place top to bottom
	Pair : { secs : I64, now : I64, prev : I64, ever : Bool, i : U64 }

	pairs_of : List(Db.PrRung), List(Db.CurvePt), List(Db.CurvePt) -> List(Pair)
	pairs_of = |prs, now, prev| List.map_with_index(List.keep_if(story_secs, |s| List.any(prs, |pr| pr.secs == s)), |s, i| { secs: s, now: window_w(now, s), prev: window_w(prev, s), ever: List.any(prs, |pr| pr.secs == s and pr.w > 0), i })

	pairs : Ui.Model -> List(Pair)
	pairs = |model| pairs_of(model.prs, model.curve, model.curve_prev)

	rung_name : Pair -> Str
	rung_name = |p| "${I64.to_str(p.secs // 60)} min"

	# the window's best at one duration, in whole units; 0 when it has none
	window_w : List(Db.CurvePt), I64 -> I64
	window_w = |pts, secs|
		match List.find_first(pts, |c| c.dur_s == secs) {
			Ok(c) => F32.round_to_i64_try(c.watts) ?? 0
			Err(_) => 0
		}

	# The shared scale: from xl to xr across the rows, lo to hi in the
	# curve's own units, watts or millimetres per second; the rows from top,
	# pitch apart. `pace_m` is the metres a pace curve reads its pace over,
	# 0 on a power curve, and `step` the round pace its rules stand apart
	# (Chart.pace_axis), 0 on a power curve. A curve with no best in either
	# window has a scale of no span.
	CGeom : { xl : F32, xr : F32, top : F32, pitch : F32, rows : U64, lo : F32, hi : F32, pace_m : F32, step : F32, most : U64 }

	# A pace curve's scale is a pace axis around its bests (Chart.pace_axis,
	# at most `most` rules), held as the speeds its ends are, so its ends and
	# every rule between are round paces and the bests sit inside.
	c_geom : Str, [Metric, Imperial], List(Pair), F32, F32, F32, F32, U64 -> CGeom
	c_geom = |curve, units, ps, xl, xr, top, bot, most| {
		vals = List.join(List.map(ps, |p| [p.now, p.prev]))
		n = List.len(ps)
		pace_m =
			match Bus.curve_key(curve) {
				Pace(sp) => F64.to_f32_wrap((pace_unit_for(units, sp)).m)
				Power(_) => 0.0
			}
		pitch = if (n <= 1) 0.0 else (bot - top) / U64.to_f32(n - 1)
		if pace_m > 0.0 {
			dist = pace_m * 1000.0
			speeds = List.map(List.keep_if(vals, |v| v > 0), I64.to_f32)
			fast = Chart.pace_of(dist, List.fold(speeds, 0.0, F32.max))
			slow = Chart.pace_of(dist, List.fold(speeds, 1000000000.0, F32.min))
			ax = if (List.is_empty(speeds)) Chart.no_pace_axis else Chart.pace_axis(fast, slow, most)
			if (ax.step > 0.0 and ax.scale.lo > 0.0) { xl, xr, top, pitch, rows: n, pace_m, lo: dist / ax.scale.hi, hi: dist / ax.scale.lo, step: ax.step, most }
			else { xl, xr, top, pitch, rows: n, pace_m, lo: 0.0, hi: 0.0, step: 0.0, most }
		} else {
			span = value_span(vals)
			{ xl, xr, top, pitch, rows: n, pace_m, lo: span.lo, hi: span.hi, step: 0.0, most }
		}
	}

	# the most rules a pace curve's scale names, and one more than the most
	# intervals a power scale's rules leave (power_step); on a window narrower
	# than the smallest, one for every pace_rule_w of the track, from
	# pace_ticks_least up to pace_ticks
	pace_ticks : U64
	pace_ticks = 7

	pace_ticks_least : U64
	pace_ticks_least = 2

	pace_rule_w : F32
	pace_rule_w = 90.0

	pace_most : F32, F32 -> U64
	pace_most = |win_w, track_w|
		if (win_w >= I32.to_f32(DisplayScale.min_width)) pace_ticks else U64.min(pace_ticks, U64.max(pace_ticks_least, F32.floor_to_u64_try(track_w / pace_rule_w) ?? pace_ticks_least))

	# where the scale starts, right of the duration names, and on a window
	# narrower than the smallest, where the names' widest ends first
	rows_left : F32
	rows_left = 170.0

	narrow_rows_left : F32
	narrow_rows_left = 130.0

	rows_left_at : F32 -> F32
	rows_left_at = |win_w| if (win_w < I32.to_f32(DisplayScale.min_width)) narrow_rows_left else rows_left

	# A value's place across the scale. A power curve places watts in
	# proportion. A pace curve places the pace a speed is, in proportion,
	# the slowest pace the scale holds at xl and the fastest at xr: equal
	# steps of pace are equal steps across, so round paces stand evenly
	# apart, and the faster effort is still the dot further right.
	c_xf : CGeom, F32 -> F32
	c_xf = |g, v|
		if g.pace_m > 0.0 {
			slow = Chart.pace_of(g.pace_m * 1000.0, g.lo)
			fast = Chart.pace_of(g.pace_m * 1000.0, g.hi)
			g.xl + (slow - Chart.pace_of(g.pace_m * 1000.0, v)) / (slow - fast) * (g.xr - g.xl)
		} else {
			g.xl + (v - g.lo) / (g.hi - g.lo) * (g.xr - g.xl)
		}

	c_x : CGeom, I64 -> F32
	c_x = |g, v| c_xf(g, I64.to_f32(v))

	c_y : CGeom, U64 -> F32
	c_y = |g, i| g.top + g.pitch * U64.to_f32(i)

	c_bot : CGeom -> F32
	c_bot = |g| g.top + g.pitch * U64.to_f32(if (g.rows == 0) 0 else g.rows - 1)

	# The value scale around the printed values: their spread's 15% plus 2%
	# of the highest beyond each end, so every dot sits inside the scale with
	# room for its value beside it; a single value is centred. With no value
	# the scale has no span, so it holds nothing to rule.
	value_span : List(I64) -> { lo : F32, hi : F32 }
	value_span = |vals| {
		vs = List.map(List.keep_if(vals, |v| v > 0), I64.to_f32)
		if List.is_empty(vs) {
			{ lo: 0.0, hi: 0.0 }
		} else {
			top = List.fold(vs, 1.0, F32.max)
			low = List.fold(vs, top, F32.min)
			pad = (top - low) * 0.15 + top * 0.02
			{ lo: low - pad, hi: top + pad }
		}
	}

	# a row's dots as placed: the window before's and this window's, each at
	# its own value on the shared scale, both track_r round; none for an
	# absent best
	Dot : { x : F32, y : F32, r : F32, now : Bool }

	# this window's role: the sport's colour, for a power family or a pace
	# sport
	now_role : Str -> Chart.Role
	now_role = |key| Sport(Str.drop_prefix(key, "pace:"))

	# the window before's grey: its ring, its value and its legend swatch
	prev_c : Color.Rgba
	prev_c = Chart.color(Compare)

	# a row as the chart draws it: one dumbbell holding whichever of its two
	# bests it has; none for a row with neither
	row_series : CGeom, Pair, Chart.Role -> List(Chart.Series)
	row_series = |g, p, role| {
		y = c_y(g, p.i)
		if (p.now > 0 and p.prev > 0) [Dumbbell({ y, ends: Both({ before: c_x(g, p.prev), now: c_x(g, p.now) }), role })]
		else if (p.now > 0) [Dumbbell({ y, ends: Now(c_x(g, p.now)), role })]
		else if (p.prev > 0) [Dumbbell({ y, ends: Before(c_x(g, p.prev)), role })]
		else []
	}

	row_dots : CGeom, Pair -> List(Dot)
	row_dots = |g, p| {
		y = c_y(g, p.i)
		List.concat(
			if (p.prev > 0) [{ x: c_x(g, p.prev), y, r: track_r, now: Bool.False }] else [],
			if (p.now > 0) [{ x: c_x(g, p.now), y, r: track_r, now: Bool.True }] else [],
		)
	}

	# one size for both windows' dots, on the track and in the legend
	track_r : F32
	track_r = Marks.dot_r(Track)

	# The scale's rules: one per scale value, each a single piece from
	# rule_reach above the first row to rule_reach below the last, since no
	# text sits on the track to break around.
	rules_of : Str, CGeom -> List({ x : F32, a : F32, b : F32 })
	rules_of = |curve, g| List.map(grid_vals(curve, g), |v| { x: c_xf(g, v), a: g.top - rule_reach, b: c_bot(g) + rule_reach })

	rule_reach : F32
	rule_reach = 30.0

	# the track's box: the scale's span widened by a dot's radius each side,
	# from the rules' top to their bottom; no text may enter it
	track_box : CGeom -> Labels.Rect
	track_box = |g| { x: g.xl - track_r, y: g.top - rule_reach, w: g.xr - g.xl + 2.0 * track_r, h: c_bot(g) - g.top + 2.0 * rule_reach }

	# ── what each row prints ────────────────────────────────────────────────
	# a value as it prints: watts, or the pace in the sport's own unit
	v_text : Str, [Metric, Imperial], I64 -> Str
	v_text = |curve, units, v|
		match Bus.curve_key(curve) {
			Power(_) => Db.num_unit(v, "W")
			Pace(sp) => {
				u = pace_unit_for(units, sp)
				"${Fmt.mmss(pace_secs(v, u.m))} ${u.label}"
			}
		}

	# two bests read as level: within a watt on a power curve, the same
	# printed pace on a pace curve
	is_level : Str, [Metric, Imperial], I64, I64 -> Bool
	is_level = |curve, units, now, prev|
		if (is_pace(curve)) (pace_delta(curve, units, now, prev) == "")
		else now - prev <= 1 and prev - now <= 1

	# the change from the window before: signed watts or seconds of pace,
	# the unit left to the column's header; "level", or "" when either
	# window has no best at that duration
	change_text : Str, [Metric, Imperial], I64, I64 -> Str
	change_text = |curve, units, now, prev|
		if (now <= 0 or prev <= 0) ""
		else if (is_level(curve, units, now, prev)) "level"
		else if (is_pace(curve)) pace_delta(curve, units, now, prev)
		else if (now > prev) "+${I64.to_str(now - prev)}"
		else "-${I64.to_str(prev - now)}"

	# teal for a gain, soft coral for a drop, the alarm red for a drop of
	# more than 5% of the window before's best, the muted ink for level
	change_col : Str, [Metric, Imperial], I64, I64 -> Color.Rgba
	change_col = |curve, units, now, prev|
		if (is_level(curve, units, now, prev)) Theme.ink_muted
		else if (now > prev) Theme.tsb_c
		else if ((prev - now) * 100 > prev * 5) Theme.alarm_c
		else Theme.loss_c

	# the change in pace in seconds per unit, negative when the window got
	# faster; "" when the printed paces match
	pace_delta : Str, [Metric, Imperial], I64, I64 -> Str
	pace_delta = |curve, units, now, prev|
		match Bus.curve_key(curve) {
			Power(_) => ""
			Pace(sp) => {
				m = (pace_unit_for(units, sp)).m
				d = pace_secs(now, m) - pace_secs(prev, m)
				if (d > 0) "+${I64.to_str(d)}s" else if (d < 0) "-${I64.to_str(-d)}s" else ""
			}
		}

	# a value as a column prints it: whole watts grouped by thousands, or
	# the pace with no unit, which the column's header names once
	num_text : Str, [Metric, Imperial], I64 -> Str
	num_text = |curve, units, v|
		match Bus.curve_key(curve) {
			Power(_) => Db.grouped(v)
			Pace(sp) => Fmt.mmss(pace_secs(v, (pace_unit_for(units, sp)).m))
		}

	# the unit the columns' headers name: W, or the pace's own unit
	col_unit : Str, [Metric, Imperial] -> Str
	col_unit = |curve, units|
		match Bus.curve_key(curve) {
			Power(_) => "W"
			Pace(sp) => (pace_unit_for(units, sp)).label
		}

	# What a row with no best in either window says. With a best on record
	# from before both windows, that it is older than both. With none ever,
	# what it lacked: a pace best rolls over moving seconds, walking counts
	# as moving and a pause of up to 30 seconds closes up, but a longer stop
	# ends the stretch, so a run with real stops holds no 10 or 20 minutes;
	# a power best needs that many recorded minutes in one session.
	empty_text : Str, I64, Pair -> Str
	empty_text = |curve, days, p| {
		mins = I64.to_str(p.secs // 60)
		if (p.ever) "none in the last ${I64.to_str(days * 2)} days"
		else if (is_pace(curve)) "no ${mins} minutes without stopping yet"
		else "no ${mins}-minute ${effort_noun(curve)} yet"
	}

	# a row with a best only in the window before
	gone_text : I64 -> Str
	gone_text = |days| "none in the last ${I64.to_str(days)} days"

	# a row with a best only in this window, while other rows have both
	new_text : Str
	new_text = "none before"

	empty_size : F32
	empty_size = 15.0

	# ── the columns ─────────────────────────────────────────────────────────
	# What a row prints right of its track, cell by cell: this window's best,
	# the window before's, and the change, with absent standing for a best
	# only the other window holds and the change cell saying why there is no
	# change; a row with no best in either window says what it lacked in one
	# sentence instead, right-aligned at the change column's edge. `number`
	# is whether the change cell is a number.
	Cells : { now : Str, prev : Str, change : Str, number : Bool, sentence : Str }

	row_cells : Str, [Metric, Imperial], I64, Bool, Pair -> Cells
	row_cells = |curve, units, days, any_prev, p|
		if p.now <= 0 and p.prev <= 0 {
			{ now: "", prev: "", change: "", number: Bool.False, sentence: empty_text(curve, days, p) }
		} else {
			both = p.now > 0 and p.prev > 0
			{
				now: if (p.now > 0) num_text(curve, units, p.now) else absent,
				prev: if (p.prev > 0) num_text(curve, units, p.prev) else absent,
				change: if (both) change_text(curve, units, p.now, p.prev) else if (p.now <= 0) gone_text(days) else if (any_prev) new_text else "",
				number: both,
				sentence: "",
			}
		}

	# what a cell shows for a best its window does not hold
	absent : Str
	absent = "-"

	# The three columns' right edges, right to left from cols_right inside
	# the window's edge, each col_gap left of the one after it plus that
	# column's widest text, its header included, so every row's numbers in
	# a column share one right edge. The track ends track_gap short of the
	# leftmost column's text or of the widest row sentence, whichever
	# reaches further left. A window narrower than the smallest spaces them
	# by the narrow_ spacings, so its track keeps some width.
	Cols : { now_x : F32, prev_x : F32, chg_x : F32, track_end : F32 }

	cols_of : Str, [Metric, Imperial], I64, Scene.Measure, F32, List(Pair) -> Cols
	cols_of = |curve, units, days, measure, win_w, ps| {
		any_prev = List.any(ps, |p| p.prev > 0)
		cells = List.map(ps, |p| row_cells(curve, units, days, any_prev, p))
		widest = |strs, size, face| List.fold(strs, 0.0, |a, t| F32.max(a, measure(t, size, face)))
		unit = col_unit(curve, units)
		head_w = |name| measure(col_head(name, unit), head_size, Prose)
		now_w = head_w("now").max(widest(List.map(cells, |c| c.now), num_size, Data))
		prev_w = head_w("before").max(widest(List.map(cells, |c| c.prev), num_size, Data))
		numbers = widest(List.map(List.keep_if(cells, |c| c.number), |c| c.change), num_size, Data)
		notes = widest(List.map(List.keep_if(cells, |c| !(c.number)), |c| c.change), note_cell_size, Prose)
		chg_w = head_w("change").max(numbers.max(notes))
		narrow = win_w < I32.to_f32(DisplayScale.min_width)
		gap = if (narrow) narrow_col_gap else col_gap
		chg_x = win_w - (if (narrow) narrow_cols_right else cols_right)
		prev_x = chg_x - chg_w - gap
		now_x = prev_x - prev_w - gap
		sentences = widest(List.map(cells, |c| c.sentence), empty_size, Prose)
		{ now_x, prev_x, chg_x, track_end: (now_x - now_w).min(chg_x - sentences) - (if (narrow) narrow_track_gap else track_gap) }
	}

	# a column's header: its name and the unit every number under it is in
	col_head : Str, Str -> Str
	col_head = |name, unit| "${name} ${unit}"

	num_size : F32
	num_size = 16.0

	note_cell_size : F32
	note_cell_size = 15.0

	head_size : F32
	head_size = 13.0

	# the headers' top, this far above the first row's centre
	head_lift : F32
	head_lift = 44.0

	cols_right : F32
	cols_right = 48.0

	col_gap : F32
	col_gap = 32.0

	track_gap : F32
	track_gap = 36.0

	narrow_cols_right : F32
	narrow_cols_right = 40.0

	narrow_col_gap : F32
	narrow_col_gap = 20.0

	narrow_track_gap : F32
	narrow_track_gap = 16.0

	# ── the legend ──────────────────────────────────────────────────────────
	# The window before, then this window, left to right. A window before
	# with no best at any duration is said once here, with no dot, and its
	# rows draw only this window's dot.
	LegendItem : { now : Bool, dot : Bool, label : Str }

	legend_items : Str, I64, List(Pair) -> List(LegendItem)
	legend_items = |curve, days, ps|
		List.join([
			if (List.any(ps, |p| p.prev > 0)) [{ now: Bool.False, dot: Bool.True, label: prev_name(days) }] else [{ now: Bool.False, dot: Bool.False, label: "${prev_name(days)}: ${no_sessions(curve)}" }],
			if (List.any(ps, |p| p.now > 0)) [{ now: Bool.True, dot: Bool.True, label: now_name(days) }] else [],
		])

	now_name : I64 -> Str
	now_name = |days| "last ${I64.to_str(days)} days"

	prev_name : I64 -> Str
	prev_name = |days| "the ${I64.to_str(days)} days before"

	# What a window before with nothing in it lacked, named for the sport
	# and for what a best on this curve is read from: a power best from a
	# power meter's stream, a pace best from a stream of distance over time.
	# That window can hold sessions of the sport recorded without either.
	no_sessions : Str -> Str
	no_sessions = |curve| {
		v = effort_verb(curve)
		what = if (v == "ride") "no rides" else if (v == "row") "no rowing" else if (v == "run") "no runs" else if (v == "swim") "no swims" else "no sessions"
		if (is_pace(curve)) "${what} with a recorded pace" else "${what} with a power meter"
	}

	# one effort of the curve's sport as a noun: a ride, a row, a run, a
	# swim, or a session for a sport no family holds
	effort_noun : Str -> Str
	effort_noun = |curve| {
		v = effort_verb(curve)
		if (v == "go") "session" else v
	}

	# the verb for one effort of the curve's sport
	effort_verb : Str -> Str
	effort_verb = |curve| {
		fam = match Bus.curve_key(curve) {
			Power(f) => Sports.population_family(f)
			Pace(sp) => Sports.canonical(sp)
		}
		if (fam == "Ride") "ride" else if (fam == "Rowing") "row" else if (fam == "Run" or fam == "Walk") "run" else if (fam == "Swim") "swim" else "go"
	}

	legend_size : F32
	legend_size = 14.0

	# each item's left edge from x0: a dotted item leaves its swatch's room
	# before its name
	legend_xs_of : List(LegendItem), Scene.Measure, F32 -> List({ now : Bool, dot : Bool, label : Str, x : F32 })
	legend_xs_of = |items, measure, x0| {
		ws = List.map(items, |it| (if (it.dot) legend_swatch_w else 0.0) + measure(it.label, legend_size, Prose))
		at = (List.fold(ws, { at: x0, xs: [] }, |acc, w| { at: acc.at + w + legend_gap, xs: List.append(acc.xs, acc.at) })).xs
		List.map2(items, at, |it, x| { now: it.now, dot: it.dot, label: it.label, x })
	}

	legend_swatch_w : F32
	legend_swatch_w = 22.0

	legend_gap : F32
	legend_gap = 28.0

	# ── the top line ────────────────────────────────────────────────────────
	# The threshold the engine scores the curve with and whether a test is
	# due, by the rule the tab has always used: a test is due when the
	# window's critical power (or speed) fit is not usable (fit_usable_for)
	# and no marked test is in force. The line names what made the fit
	# unusable: fewer than two of the window's 5, 10 and 20-minute bests to
	# fit, or bests that do not fall on one curve or leave too little or too
	# much in reserve, which is what bests from steady rather than flat-out
	# efforts give. An answer from the engine that is missing, or lacks the
	# threshold or the fit, is said as such and claims nothing else. A test
	# stays in force for the engine's 90 days and stands in for the fit. A
	# curve the engine answered with no threshold says the engine's reason
	# and what sets one (`why`); an engine that gave no reason leaves the
	# rule itself: two 20-minute bests within 60 days set the derived one,
	# and on foot a marked 5 km time trial sets it too. A pace curve of a
	# sport whose speed never scores (Sports.speed_scores: a walk, a hike)
	# has no threshold to get, and names what scores it instead.
	TestNote : { text : Str, due : Bool }

	top_line : Str, [Metric, Imperial], I64, Db.CurveInfo, List(I64) -> TestNote
	top_line = |curve, units, days, info, bests| {
		pace = is_pace(curve)
		verb = effort_verb(curve)
		thr_name = if (pace) "threshold pace" else "FTP"
		thr_v = F32.round_to_i64_try(if (pace) (info.thr * 1000.0) else info.thr) ?? 0
		shown = v_text(curve, units, thr_v)
		due = !(fit_usable_for(curve, info.fit)) and info.test.value <= 0.0
		unscored_speed =
			match Bus.curve_key(curve) {
				Pace(sp) => if (Sports.speed_scores(sp)) "" else Sports.plain_name(sp)
				Power(_) => ""
			}
		if !(info.thr_known) or !(info.fit.ok) {
			{ text: "Your ${thr_name} could not be read from stride - press R to try again, or update stride", due: Bool.False }
		} else if unscored_speed != "" {
			{ text: "No threshold pace for ${unscored_speed} - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort", due: Bool.False }
		} else if thr_v <= 0 and info.why != "" {
			{ text: "No ${thr_name} yet - ${info.why}", due: Bool.True }
		} else if thr_v <= 0 {
			test_way = if (pace and verb == "run") ", or run 5 km as fast as you can and mark it as a test" else " to set one"
			how_first = if (pace) "without stopping" else "hard"
			{ text: "No ${thr_name} yet - ${verb} 20 minutes ${how_first} twice within 60 days${test_way}", due: Bool.True }
		} else if due {
			why =
				if (info.fit.points < 2.0) "too few hard 5 to 20-minute efforts in the ${now_name(days)} to check your ${thr_name}"
				else "${bests_named(bests)} of the ${now_name(days)} ${if_one(bests, "was", "were")} not flat out"
			how = if (pace) "as hard as you can without stopping" else "as hard as you can"
			{ text: "Test due: ${why} - ${verb} 20 minutes ${how} to update your ${thr_name} (now ${shown})", due: Bool.True }
		} else if info.from_test {
			{ text: "${thr_name} ${shown} - set by your test on ${short_day(info.test.date)}", due: Bool.False }
		} else if info.test.value > 0.0 {
			above = if (pace) "faster" else "higher"
			{ text: "${thr_name} ${shown} - from your best 20 minutes of the last 60 days, ${above} than your test on ${short_day(info.test.date)}", due: Bool.False }
		} else {
			{ text: "${thr_name} ${shown} - no test due", due: Bool.False }
		}
	}

	# one word for a single item, another for several
	if_one : List(a), Str, Str -> Str
	if_one = |xs, one, many| if (List.len(xs) == 1) one else many

	# the fit's bests named by their durations: "your 5, 10 and 20-minute
	# bests", "your 5 and 20-minute bests", "your 20-minute best"
	bests_named : List(I64) -> Str
	bests_named = |secs| {
		mins = List.map(secs, |s| I64.to_str(s // 60))
		n = List.len(mins)
		joined =
			if (n <= 1) Str.join_with(mins, "")
			else "${Str.join_with(List.take_first(mins, n - 1), ", ")} and ${(List.last(mins)) ?? ""}"
		if (n == 1) "your ${joined}-minute best" else "your ${joined}-minute bests"
	}

	# the window's bests the fit reads: this window's 5, 10 and 20-minute
	# bests that exist
	fit_bests : List(Pair) -> List(I64)
	fit_bests = |ps| List.map(List.keep_if(ps, |p| p.now > 0 and p.secs >= 300 and p.secs <= 1200), |p| p.secs)

	# "2026-08-16" -> "08-16"
	short_day : Str -> Str
	short_day = |day| Str.from_utf8_lossy(List.drop_first(Str.to_utf8(day), 5))

	note_size : F32
	note_size = 16.0

	note_pitch : F32
	note_pitch = 22.0

	# the note's words in lines no wider than w, greedily, so a long note
	# wraps inside the card at a narrow window
	wrap : Scene.Measure, Str, F32 -> List(Str)
	wrap = |measure, text, w| {
		fits = |s| measure(s, note_size, Prose) <= w
		out = List.fold(
			Str.split_on(text, " "),
			{ lines: [], cur: "" },
			|acc, word|
				if (acc.cur == "") { lines: acc.lines, cur: word }
				else if (fits("${acc.cur} ${word}")) { lines: acc.lines, cur: "${acc.cur} ${word}" }
				else { lines: List.append(acc.lines, acc.cur), cur: word },
		)
		if (out.cur == "") out.lines else List.append(out.lines, out.cur)
	}

	# ── the layout the drawing, the scene and the gate share ───────────────
	# the card from card_top, sized to the note's lines; the legend under
	# it; the rows from rows_gap under the legend down to rows_floor above
	# the window's bottom, the columns at the right and the track filling
	# what they leave right of the durations
	Story : { note : TestNote, lines : List(Str), card : Labels.Rect, legend_y : F32, legend : List({ now : Bool, dot : Bool, label : Str, x : F32 }), pairs : List(Pair), cols : Cols, g : CGeom }

	story : Ui.Model, Scene.Measure -> Story
	story = |model, measure| {
		note = top_line(model.curve_family, model.units, model.curve_days, model.curve_info, fit_bests(pairs(model)))
		card_w = Theme.right_edge(model.win.w) - Theme.edge_l
		lines = wrap(measure, note.text, card_w - 2.0 * card_inset)
		card_h = 16.0 + U64.to_f32(List.len(lines)) * note_pitch
		legend_y = card_top + card_h + 22.0
		ps = pairs(model)
		cols = cols_of(model.curve_family, model.units, model.curve_days, measure, model.win.w, ps)
		{
			note,
			lines,
			card: { x: Theme.edge_l, y: card_top, w: card_w, h: card_h },
			legend_y,
			legend: legend_xs_of(legend_items(model.curve_family, model.curve_days, ps), measure, 36.0),
			pairs: ps,
			cols,
			g: c_geom(model.curve_family, model.units, ps, rows_left_at(model.win.w), cols.track_end, legend_y + rows_gap, model.win.h - rows_floor, pace_most(model.win.w, cols.track_end - rows_left_at(model.win.w))),
		}
	}

	card_top : F32
	card_top = Theme.body_top

	# the note's left and right margin inside the card, past the stripe
	card_inset : F32
	card_inset = 16.0

	rows_gap : F32
	rows_gap = 90.0

	rows_floor : F32
	rows_floor = 170.0

	# where the view's body starts, under the chips: the XP rail's hover
	# band on this view begins here
	plot_top : F32
	plot_top = card_top

	# the rows with values on record or in either window: every rung at
	# zero IS the no-records state, since the loader materializes every rung
	has_records : Ui.Model -> Bool
	has_records = |model| !(List.is_empty(model.prs)) and List.fold(model.prs, 0.I64, |a, pr| a + pr.w) != 0

	# ── every string the view writes, placed ───────────────────────────────
	# Fixed text only: every string keeps its one spot, which the layout
	# above keeps apart, and the gate proves it.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: [], segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		panel = Labels.panel(model.win)
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		head = [
			fix(Scene.prepared(model.curve_title, title_text(model.curve_family), 15.0, Prose, Theme.ink_muted), 36.0, 70.0, Left, panel),
			fix(Chrome.hint(model, measure, Scene.prepared(model.curve_hint, hint_text, 13.0, Prose, Theme.ink_faint), 36.0), 36.0, model.win.h - 30.0, Left, panel),
		]
		crow = row_of(model)
		chips = List.join([Segmented.texts(crow.sports, measure, []), Segmented.texts(crow.range, measure, List.map(model.subs, |s| s.chip)), Segmented.texts(crow.modes, measure, [])])
		none = wrap_item(measure, Scene.data(none_text(model), 14.0, Theme.ink_muted), panel.x + panel.w - 36.0)
		body = if (has_records(model)) story_texts(model, measure) else List.map_with_index(none, |it, k| fix(it, 36.0, 110.0 + U64.to_f32(k) * 20.0, Left, panel))
		# a chip click re-fetches the curve in the background; while that is
		# in flight a note at the legend row's right says so, so a click that
		# takes a beat reads as working
		loading = if (model.reloading) [fix(Scene.data(loading_note, 11.0, Theme.ink_muted), win_w - 40.0, (story(model, measure)).legend_y, Right, panel)] else []
		List.join([head, chips, body, loading])
	}

	# An Item in the lines a room holds: itself while it fits, else its
	# words packed greedily into fresh lines no wider than the room.
	wrap_item : Scene.Measure, Scene.Item, F32 -> List(Scene.Item)
	wrap_item = |measure, it, room|
		if Scene.width(measure, it) <= room {
			[it]
		} else {
			fits = |s| measure(s, it.size, it.face) <= room
			out = List.fold(
				Str.split_on(it.text, " "),
				{ lines: [], cur: "" },
				|acc, word|
					if (acc.cur == "") { lines: acc.lines, cur: word }
					else if (fits("${acc.cur} ${word}")) { lines: acc.lines, cur: "${acc.cur} ${word}" }
					else { lines: List.append(acc.lines, acc.cur), cur: word },
			)
			List.map(if (out.cur == "") out.lines else List.append(out.lines, out.cur), |l| { ..it, text: l, prep: Fresh })
		}

	story_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	story_texts = |model, measure| {
		s = story(model, measure)
		g = s.g
		c = s.cols
		curve = model.curve_family
		units = model.units
		panel = Labels.panel(model.win)
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, panel)
		note = List.map_with_index(s.lines, |l, k| Scene.fixed(measure, Scene.prose(l, note_size, if (s.note.due) Theme.gold_c else Theme.ink_muted), { x: s.card.x + card_inset, y: s.card.y + 9.0 + U64.to_f32(k) * note_pitch, align: Left }, s.card))
		legend = List.map(s.legend, |e| fix(Scene.prose(e.label, legend_size, Theme.ink_muted), if (e.dot) (e.x + legend_swatch_w) else e.x, s.legend_y, Left))
		grid = Chart.x_texts(measure, roomy(measure, scale_labels(curve, units, g)), track_box(g), panel)
		unit = col_unit(curve, units)
		head = |name, x| fix(Scene.prose(col_head(name, unit), head_size, Theme.ink_faint), x, g.top - head_lift, Right)
		heads = [head("now", c.now_x), head("before", c.prev_x), head("change", c.chg_x)]
		any_prev = List.any(s.pairs, |p| p.prev > 0)
		# a cell right-aligned at its column's edge, centred on its row; an
		# empty cell places nothing
		cell = |it, x, y| if (it.text == "") [] else [fix(it, x, y - it.size / 2.0, Right)]
		ink = |t, col| if (t == absent) Theme.ink_faint else col
		rows = List.join(
			List.map(
				s.pairs,
				|p| {
					y = c_y(g, p.i)
					r = row_cells(curve, units, model.curve_days, any_prev, p)
					chg = if (r.number) Scene.data(r.change, num_size, change_col(curve, units, p.now, p.prev)) else Scene.prose(r.change, note_cell_size, Theme.ink_faint)
					List.join([
						[fix(Scene.prose(rung_name(p), 18.0, Theme.ink_muted), 60.0, y - 10.0, Left)],
						cell(Scene.data(r.now, num_size, ink(r.now, Theme.ink)), c.now_x, y),
						cell(Scene.data(r.prev, num_size, ink(r.prev, prev_c)), c.prev_x, y),
						cell(chg, c.chg_x, y),
						cell(Scene.prose(r.sentence, empty_size, Theme.ink_faint), c.chg_x, y),
					])
				},
			),
		)
		List.join([note, legend, grid, heads, rows])
	}

	# the shapes no text may cover but its own: the pills and the XP rail,
	# the range and curve chips, and with records on file the card, the
	# track, which keeps every text off the scale, every dot and the
	# legend's dots
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		chips = List.join(List.map(controls(row_of(model)), Segmented.marks))
		chrome_chips = List.concat(Chrome.marks(model), chips)
		if has_records(model) {
			s = story(model, measure)
			dot = |key, x, y, r| { key, box: { x: x - r, y: y - r, w: 2.0 * r, h: 2.0 * r } }
			dots = List.join(List.map(s.pairs, |p| List.map(row_dots(s.g, p), |d| dot("the ${rung_name(p)} ${if (d.now) "this-window" else "window-before"} dot", d.x, d.y, d.r))))
			swatches = List.keep_oks(s.legend, |e| if (e.dot) (Ok(dot("the ${e.label} swatch", e.x + 8.0, s.legend_y + 9.0, track_r))) else Err(NoDot))
			List.join([chrome_chips, [{ key: "the test card", box: s.card }, { key: "the track", box: track_box(s.g) }], dots, swatches])
		} else {
			chrome_chips
		}
	}

	hint_text : Str
	hint_text = "1/2/3 or click a window   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	loading_note : Str
	loading_note = "loading..."

	# ── the chip row ────────────────────────────────────────────────────────
	# Three segmented controls (Segmented) on the window's one chip row,
	# ending on the content's right edge. Right to left, a group gap apart:
	# the range; the sports (sports_for), as many as fit beside the title,
	# the one on screen always among them; and power and pace, which switch
	# between the two curves of the sport on screen, shown only when that
	# sport has a curve of the other kind (a ride has no pace curve, so a
	# bike curve shows none). The range and the sports keep their places
	# whether the pair shows or not, and the pair's room beside the title is
	# held whenever any sport on record has both kinds, so the sports that
	# fit do not change with the sport on screen. Clicks and hovers in
	# main.roc test the same Row the view draws.
	mode_labels : List(Str)
	mode_labels = ["power", "pace"]

	Row : { sports : Segmented.Control, sport_keys : List(Str), range : Segmented.Control, modes : Segmented.Control, mode_keys : List(Str) }

	# the title shares the chip row, so the sports start where its text
	# ends: its left inset, its width at the title's size (title_char_w per
	# character, generous against the size-15 prose face's average advance)
	# and a group gap
	title_char_w : F32
	title_char_w = 9.0

	title_reserve_for : Str -> F32
	title_reserve_for = |title| Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title)) * title_char_w + Theme.group_gap

	# The sports the athlete has a curve of in the kind on screen, read from
	# the curves on record (Db.load_curve_keys), never from a fixed list, in
	# chip_order. Power mode lists the power families, then each pace sport
	# whose family has no power curve; pace mode the reverse. One sport is
	# no choice, and the title already names it, so fewer than two gives no
	# sport control.
	sports_for : Db.CurveKeys, Str -> List(Str)
	sports_for = |keys, cur| {
		ks = chip_order(
			if is_pace(cur) {
				List.concat(keys.pace, List.keep_if(keys.power, |k| counterpart(keys, k) == ""))
			} else {
				List.concat(keys.power, List.keep_if(keys.pace, |k| counterpart(keys, k) == ""))
			},
		)
		if (List.len(ks) < 2) [] else ks
	}

	# the row for the curve on screen, laid out against its own title
	row : F32, Db.CurveKeys, Str, I64 -> Row
	row = |win_w, keys, cur, days| row_beside(win_w, keys, cur, days, title_reserve_for(title_text(cur)))

	row_of : Ui.Model -> Row
	row_of = |model| row(model.win.w, model.curve_keys, model.curve_family, model.curve_days)

	row_beside : F32, Db.CurveKeys, Str, I64, F32 -> Row
	row_beside = |win_w, keys, cur, days, title_reserve| {
		pace_on = is_pace(cur)
		other = counterpart(keys, cur)
		mode_keys = if (other == "") [] else if (pace_on) [other, cur] else [cur, other]
		range = Segmented.ending(Theme.right_edge(win_w), Theme.range_labels, Segmented.index_of(Theme.range_labels, "${I64.to_str(days)}d"))
		# the sports that fit between the title, and the pair's room after
		# it, and the range, in order, the one on screen always among them,
		# ending a group gap short of the range
		right = range.box.x - Theme.group_gap
		any_pair = List.any(keys.power, |k| counterpart(keys, k) != "")
		pair_room = if (any_pair) Segmented.span(mode_labels) + Theme.group_gap else 0.0
		all = sports_for(keys, cur)
		fits = |ks| Segmented.span(List.map(ks, chip_label)) <= right - title_reserve - pair_room
		# the longest leading run of ks that fits with tail after it
		lead = |ks, tail| (List.fold(ks, { out: [], open: Bool.True }, |acc, k| if (acc.open and fits(List.concat(List.append(acc.out, k), tail))) { out: List.append(acc.out, k), open: Bool.True } else { out: acc.out, open: Bool.False })).out
		first_n = lead(all, [])
		shown =
			if (List.contains(first_n, cur) or !(List.contains(all, cur)) or !(fits([cur]))) first_n
			else List.append(lead(first_n, [cur]), cur)
		sports = Segmented.ending(right, List.map(shown, chip_label), Segmented.index_of(shown, cur))
		modes_end = if (List.is_empty(shown)) right else sports.box.x - Theme.group_gap
		modes = Segmented.ending(modes_end, if (other == "") [] else mode_labels, if (pace_on) 1 else 0)
		{ sports, sport_keys: shown, range, modes, mode_keys }
	}

	# the range a click at (x, y) picks, by index
	range_at : F32, Db.CurveKeys, Str, F32, F32 -> Try(U64, [Miss])
	range_at = |win_w, keys, cur, x, y| Segmented.hit((row(win_w, keys, cur, 0)).range, x, y)

	# the curve a click at (x, y) names, a sport's or a mode's; '' anywhere
	# else
	family_at : Row, F32, F32 -> Str
	family_at = |r, x, y|
		match Segmented.hit(r.sports, x, y) {
			Ok(i) => (List.get(r.sport_keys, i)) ?? ""
			Err(_) =>
				match Segmented.hit(r.modes, x, y) {
					Ok(i) => (List.get(r.mode_keys, i)) ?? ""
					Err(_) => ""
				}
		}

	# the row's three controls, left to right
	controls : Row -> List(Segmented.Control)
	controls = |r| [r.sports, r.range, r.modes]

	# the same sport's curve of the other kind: a power family's most-used
	# pace sport, or a pace sport's power family; '' when it has none
	counterpart : Db.CurveKeys, Str -> Str
	counterpart = |keys, cur|
		match Bus.curve_key(cur) {
			Power(fam) => (List.first(List.keep_if(keys.pace, |k| pace_family(k) == fam))).ok_or("")
			Pace(sp) => if (List.contains(keys.power, Sports.canonical(sp))) Sports.canonical(sp) else ""
		}

	# the family a pace key's sport belongs to; '' for a power key
	pace_family : Str -> Str
	pace_family = |k|
		match Bus.curve_key(k) {
			Pace(sp) => Sports.canonical(sp)
			Power(_) => ""
		}

	# the sports in one order on every page: bike, row, run, then any other
	# sport the athlete has in the order it arrived (most-used first)
	chip_order : List(Str) -> List(Str)
	chip_order = |ks| {
		rank = |k| {
			fam = match Bus.curve_key(k) {
				Power(f) => f
				Pace(sp) => Sports.canonical(sp)
			}
			if (fam == "Ride") 0.U64 else if (fam == "Rowing") 1 else if (fam == "Run") 2 else 3
		}
		ranked = List.map_with_index(ks, |k, i| { k, i, r: rank(k) })
		List.map(List.sort_with(ranked, |a, b| if (a.r < b.r) Before else if (a.r > b.r) After else if (a.i < b.i) Before else if (a.i > b.i) After else Same), |e| e.k)
	}

	# ── the signal a curve key draws. A family head draws power in watts; a
	# pace key draws speed, carried through the rows in millimetres per
	# second and read aloud as pace in the sport's own unit, so the dot
	# further right is the faster one either way.
	is_pace : Str -> Bool
	is_pace = |curve|
		match Bus.curve_key(curve) {
			Pace(_) => Bool.True
			Power(_) => Bool.False
		}

	# the metres a pace curve reads its pace over, and how that reads aloud,
	# as the engine's pace-curve reads it (core Units.pace_basis)
	pace_unit_for : [Metric, Imperial], Str -> { m : F64, label : Str }
	pace_unit_for = Units.pace_basis

	# a speed in millimetres per second as the pace it is, in seconds per
	# unit; 0 for no speed
	pace_secs : I64, F64 -> I64
	pace_secs = |mmps, unit_m| if (mmps <= 0) 0 else (F64.round_to_i64_try(unit_m * 1000.0 / I64.to_f64(mmps)) ?? 0)

	# what the key is called on screen: a chip's short label, a family's own
	# word, and a sport outside every family in plain words
	# (Career.sport_word)
	chip_label : Str -> Str
	chip_label = |curve|
		match Bus.curve_key(curve) {
			Power(fam) =>
				if (fam == "Ride") "bike"
				else match List.first(List.keep_if(Sports.families, |f| List.first(f.sports) == Ok(fam))) {
					Ok(f) => (List.first(f.words)).ok_or(Career.sport_word(fam))
					Err(_) => Career.sport_word(fam)
				}
			Pace(sp) =>
				if (sp == "TrailRun") "trail"
				else if (sp == "VirtualRun") "v-run"
				else if (sp == "OpenWaterSwim") "open"
				else if (sp == "VirtualRow") "v-row"
				else match List.first(List.keep_if(Sports.families, |f| List.first(f.sports) == Ok(sp))) {
					Ok(f) => (List.first(f.words)).ok_or(Career.sport_word(sp))
					Err(_) => Career.sport_word(sp)
				}
		}

	# the view's title line, the sport in plain words
	title_text : Str -> Str
	title_text = |curve|
		match Bus.curve_key(curve) {
			Pace(sp) => "your best ${Career.sport_word(sp)} pace"
			Power(fam) => "your best ${Career.sport_word(fam)} power"
		}

	# what the view says when the chosen curve has no data on record: the
	# choice is kept, and the note says which kind of effort is missing. A
	# power family whose sessions carry only Strava's estimated watts says
	# that instead, in the words `doctor` and `power-curve` use (core
	# Sports.estimated_power_only): it has rides, just no power meter.
	empty_note : Str, List(Str) -> Str
	empty_note = |curve, estimated|
		match Bus.curve_key(curve) {
			Pace(sp) => "no ${Career.sport_word(sp)} pace on record yet"
			Power(fam) => if (List.contains(estimated, fam)) "${Career.sport_word(fam)}: ${Sports.estimated_power_only}" else "no ${Career.sport_word(fam)} power on record yet"
		}

	# the line the view writes for an empty curve: the first run while no
	# activity exists, the analyze still owed while none is scored, else the
	# missing kind of effort and what records it
	none_text : Ui.Model -> Str
	none_text = |model|
		Chrome.empty_line(
			model,
			match Bus.curve_key(model.curve_family) {
				Pace(_) => "${empty_note(model.curve_family, model.est_power)} - a session recorded with its distance fills it"
				Power(_) => "${empty_note(model.curve_family, model.est_power)} - a session recorded with a power meter fills it"
			},
		)

	# the scale's values as its labels read them, each under the rule it
	# names: round watts, or round paces without their unit, the unit once
	# on the rightmost, the top of the scale
	scale_labels : Str, [Metric, Imperial], CGeom -> List({ x : F32, label : Str })
	scale_labels = |curve, units, g| Chart.across_unit(List.map(grid_vals(curve, g), |v| { x: c_xf(g, v), label: axis_text(curve, units, F32.round_to_i64_try(v) ?? 0) }), col_unit(curve, units))

	# The scale's labels a track has room for: every one while none meets
	# its neighbour; on a track too short for that, the rightmost, which
	# carries the unit, and leftward from it each label that ends where the
	# last one kept begins, or before. A label that is dropped keeps its rule.
	roomy : Scene.Measure, List({ x : F32, label : Str }) -> List({ x : F32, label : Str })
	roomy = |measure, xs| {
		half = |t| measure(t.label, Theme.tick_size, Data) / 2.0
		meets = List.any(List.map2(List.drop_last(xs, 1), List.drop_first(xs, 1), |a, b| { a, b }), |p| (p.a.x - p.b.x).abs() < half(p.a) + half(p.b))
		if !(meets) {
			xs
		} else {
			right_first = List.sort_with(xs, |a, b| if (a.x > b.x) Before else if (a.x < b.x) After else Same)
			List.fold(
				right_first,
				[],
				|kept, t|
					match List.last(kept) {
						Ok(k) => if (t.x + half(t) <= k.x - half(k)) List.append(kept, t) else kept
						Err(_) => [t]
					},
			)
		}
	}

	# a scale label: plain watts, or the pace without its unit
	axis_text : Str, [Metric, Imperial], I64 -> Str
	axis_text = |curve, units, v|
		match Bus.curve_key(curve) {
			Power(_) => I64.to_str(v)
			Pace(sp) => Fmt.mmss(pace_secs(v, (pace_unit_for(units, sp)).m))
		}

	# the power rule spacing: the smallest of the round steps that leaves at
	# most `most` intervals between lo and hi
	power_step : F32, F32, F32 -> F32
	power_step = |lo, hi, most| List.fold([1000.0, 500.0, 250.0, 200.0, 100.0, 50.0, 25.0, 20.0, 10.0, 5.0], 1000.0, |best, s| if ((hi - lo) / s <= most) s else best)

	# The scale's rules. A power scale rules every power_step watts strictly
	# between its ends. A pace scale rules every round pace of its step
	# (Chart.pace_axis) from end to end, each placed at the speed its pace
	# is, which c_xf puts one step's width from the next. A scale of no
	# span, a curve with no best in either window, rules nothing.
	grid_vals : Str, CGeom -> List(F32)
	grid_vals = |curve, g|
		if g.hi <= g.lo {
			[]
		} else {
			match Bus.curve_key(curve) {
				Power(_) => {
					step = power_step(g.lo, g.hi, U64.to_f32(g.most) - 1.0)
					first = F32.div_floor_by(g.lo, step) + 1.0
					n = F32.round_to_u64_try((g.hi - g.lo) / step + 1.0) ?? 0
					List.keep_if(List.map_with_index(List.repeat({}, n), |_u, k| (first + U64.to_f32(k)) * step), |v| v > g.lo and v < g.hi)
				}
				Pace(_) => {
					dist = g.pace_m * 1000.0
					s = { lo: Chart.pace_of(dist, g.hi), hi: Chart.pace_of(dist, g.lo) }
					if (g.step > 0.0) List.map(Chart.tick_values(s, g.step), |p| dist / p) else []
				}
			}
		}

	# ── whether the window's fit is usable, the test-due rule's half ───────
	# A CP fit is usable when r2 is at or above fit_r2_min and W' sits inside
	# a physiologically plausible band. A fit through steady class bests
	# rather than maximal ones returns a W' of a few kJ, far below any
	# rider's anaerobic capacity.
	fit_r2_min : F32
	fit_r2_min = 0.9

	w_prime_lo : F32
	w_prime_lo = 5000.0

	w_prime_hi : F32
	w_prime_hi = 40000.0

	fit_usable : Db.Fit -> Bool
	fit_usable = |fit| fit.ok and fit.r2 >= fit_r2_min and fit.w_prime >= w_prime_lo and fit.w_prime <= w_prime_hi

	# A critical-speed fit is usable on the same terms: r2 at the floor and
	# D' inside a plausible band. D' is the distance an athlete can cover
	# above critical speed, and its scale is the sport's: tens of metres in
	# the water, low hundreds on the erg, up to several hundred on foot, so
	# each family gets its own band.
	d_prime_band : Str -> { lo : F32, hi : F32 }
	d_prime_band = |sport| {
		fam = Sports.canonical(sport)
		if (fam == "Swim") ({ lo: 5.0, hi: 100.0 })
		else if (fam == "Rowing") ({ lo: 10.0, hi: 300.0 })
		else { lo: 10.0, hi: 600.0 }
	}

	fit_usable_for : Str, Db.Fit -> Bool
	fit_usable_for = |curve, fit|
		match Bus.curve_key(curve) {
			Pace(sp) => {
				band = d_prime_band(sp)
				fit.ok and fit.r2 >= fit_r2_min and fit.w_prime >= band.lo and fit.w_prime <= band.hi
			}
			Power(_) => fit_usable(fit)
		}

	# the focus row's curve_short: the view folds no rungs, so always -1
	# (NULL), the value that has always meant nothing to fold
	focus_short : I64
	focus_short = -1
}

# ── the rows ────────────────────────────────────────────────────────────────
# a row for each story duration the curve's ladder carries: four on a power
# ladder, three on the pace ladder, which stops at 20 minutes; a window
# with no best at a duration reads 0 there, a best rounds to whole units,
# and a row knows whether the record book holds any best at its duration
expect {
	pt = |d, w| { dur_s: d, watts: w }
	power = [5, 15, 30, 60, 300, 600, 1200, 3600]
	pace = [300, 600, 1200]
	prs = |secs| List.map(secs, |s| { secs: s, w: if (s == 3600) 0 else 300 })
	p = Curve.pairs_of(prs(power), [pt(300, 262.4), pt(1200, 254.6)], [pt(300, 274.0), pt(3600, 230.0)])
	List.map(p, |r| r.secs) == [300, 600, 1200, 3600]
		and List.map(p, |r| r.now) == [262, 0, 255, 0]
		and List.map(p, |r| r.prev) == [274, 0, 0, 230]
		and List.map(p, |r| r.ever) == [Bool.True, Bool.True, Bool.True, Bool.False]
		and List.map(p, |r| r.i) == [0, 1, 2, 3]
		and List.map(Curve.pairs_of(prs(pace), [], []), |r| r.secs) == [300, 600, 1200]
		and List.map(p, Curve.rung_name) == ["5 min", "10 min", "20 min", "60 min"]
}

# every dot sits at its own value on the shared scale, the window before's
# and this window's the same size; an absent best draws no dot
expect {
	g = { xl: 170.0, xr: 1000.0, top: 300.0, pitch: 50.0, rows: 4, lo: 200.0, hi: 300.0, pace_m: 0.0, step: 0.0, most: Curve.pace_ticks }
	both = Curve.row_dots(g, { secs: 300, now: 262, prev: 274, ever: Bool.False, i: 1 })
	near = |a, b| (a - b).abs() < 0.01
	match both {
		[prev, now] =>
			near(prev.x, 170.0 + 0.74 * 830.0) and near(prev.y, 350.0) and prev.r == Curve.track_r and !prev.now
				and near(now.x, 170.0 + 0.62 * 830.0) and near(now.y, 350.0) and now.r == Curve.track_r and now.now
				and Curve.track_r == Marks.dot_r(Track)
				and List.len(Curve.row_dots(g, { secs: 600, now: 0, prev: 274, ever: Bool.False, i: 2 })) == 1
				and Curve.row_dots(g, { secs: 600, now: 0, prev: 0, ever: Bool.False, i: 2 }) == []
		_ => Bool.False
	}
}

# the scale leaves room on both sides of the printed values, ignores an
# absent best, and centres a single value
expect {
	s = Curve.value_span([262, 0, 274, 233])
	one = Curve.value_span([250])
	s.lo < 233.0 and s.hi > 274.0 and (one.hi - 250.0 - (250.0 - one.lo)).abs() < 0.001 and one.lo < 250.0
}

# the change: a drop prints its watts with a minus, a gain with a plus in
# teal, a pair within a watt either way reads level in the muted ink, and a
# row missing either best prints none; on a pace curve the change is in
# seconds of pace, a faster window is a gain, and the same printed pace is
# level
expect Curve.change_text("Ride", Metric, 262, 274) == "-12" and Curve.change_col("Ride", Metric, 262, 274) == Theme.loss_c
expect Curve.change_text("Ride", Metric, 274, 262) == "+12" and Curve.change_col("Ride", Metric, 274, 262) == Theme.tsb_c
expect Curve.change_text("Ride", Metric, 256, 254) == "+2" and Curve.change_col("Ride", Metric, 256, 254) == Theme.tsb_c
expect Curve.change_text("Ride", Metric, 255, 254) == "level" and Curve.change_text("Ride", Metric, 254, 255) == "level" and Curve.change_text("Ride", Metric, 254, 254) == "level"
expect Curve.change_col("Ride", Metric, 255, 254) == Theme.ink_muted and Curve.change_col("Ride", Metric, 254, 255) == Theme.ink_muted and Curve.change_col("Ride", Metric, 254, 254) == Theme.ink_muted
expect Curve.change_text("Ride", Metric, 0, 254) == "" and Curve.change_text("Ride", Metric, 254, 0) == ""
expect Curve.change_text("pace:Run", Metric, 4000, 3846) == "-10s" and Curve.change_col("pace:Run", Metric, 4000, 3846) == Theme.tsb_c
expect Curve.change_text("pace:Run", Metric, 3846, 4000) == "+10s" and Curve.change_col("pace:Run", Metric, 3846, 4000) == Theme.loss_c
expect Curve.change_text("pace:Run", Metric, 4000, 4001) == "level" and Curve.change_col("pace:Run", Metric, 4000, 4001) == Theme.ink_muted

# a drop of 5% of the window before's best or less is the soft coral, one
# past 5% the alarm red; the gain the same teal the lifts tab's up arrow is
expect Curve.change_col("Ride", Metric, 190, 200) == Theme.loss_c and Curve.change_col("Ride", Metric, 189, 200) == Theme.alarm_c
expect Curve.change_col("pace:Run", Metric, 3000, 4000) == Theme.alarm_c and Curve.change_col("Ride", Metric, 230, 200) == Theme.tsb_c
expect Theme.loss_c != Theme.alarm_c and Theme.loss_c != Theme.tsb_c

# a row's chart: one dumbbell from the window before's best to this
# window's, in the sport's colour; a row with one best holds that end
# alone, and a row with neither draws nothing
expect {
	g = { xl: 170.0, xr: 1000.0, top: 300.0, pitch: 50.0, rows: 4, lo: 200.0, hi: 300.0, pace_m: 0.0, step: 0.0, most: Curve.pace_ticks }
	p = { secs: 300, now: 262, prev: 274, ever: Bool.False, i: 1 }
	y = Curve.c_y(g, 1)
	role = Curve.now_role("Ride")
	Curve.row_series(g, p, role) == [Dumbbell({ y, ends: Both({ before: Curve.c_x(g, 274), now: Curve.c_x(g, 262) }), role: Sport("Ride") })]
		and Chart.color(Curve.now_role("pace:Run")) == Theme.sport_color("Run")
		and Curve.prev_c == Theme.ink_faint
		and Curve.row_series(g, { ..p, now: 0 }, role) == [Dumbbell({ y, ends: Before(Curve.c_x(g, 274)), role })]
		and Curve.row_series(g, { ..p, prev: 0 }, role) == [Dumbbell({ y, ends: Now(Curve.c_x(g, 262)), role })]
		and List.is_empty(Curve.row_series(g, { ..p, now: 0, prev: 0 }, role))
}

# a row with no best in either window says what it lacked: on a pace curve
# that many minutes without a stop, on a power curve a session that long
expect Curve.empty_text("pace:Run", 90, { secs: 1200, now: 0, prev: 0, ever: Bool.False, i: 2 }) == "no 20 minutes without stopping yet"
expect Curve.empty_text("pace:Rowing", 90, { secs: 600, now: 0, prev: 0, ever: Bool.False, i: 1 }) == "no 10 minutes without stopping yet"
expect Curve.empty_text("Ride", 90, { secs: 3600, now: 0, prev: 0, ever: Bool.False, i: 3 }) == "no 60-minute ride yet" and Curve.empty_text("Rowing", 90, { secs: 3600, now: 0, prev: 0, ever: Bool.False, i: 3 }) == "no 60-minute row yet"
# a row with a best on record from before both windows says it is older
# than both, never that there has been none
expect Curve.empty_text("Ride", 90, { secs: 3600, now: 0, prev: 0, ever: Bool.True, i: 3 }) == "none in the last 180 days" and Curve.empty_text("pace:Run", 30, { secs: 1200, now: 0, prev: 0, ever: Bool.True, i: 2 }) == "none in the last 60 days"
expect Curve.gone_text(90) == "none in the last 90 days" and Curve.new_text == "none before"

# a row prints its two bests and its change in the columns, absent for a
# best only the other window holds, and says why a change is missing:
# none before when only this window holds a best and another row has one
# before, nothing when no row has; a row with neither best leaves the
# columns empty and says what it lacked in one sentence
expect {
	both = Curve.row_cells("Ride", Metric, 90, Bool.True, { secs: 300, now: 262, prev: 1274, ever: Bool.True, i: 0 })
	new = Curve.row_cells("Ride", Metric, 90, Bool.True, { secs: 3600, now: 233, prev: 0, ever: Bool.True, i: 3 })
	alone = Curve.row_cells("Ride", Metric, 90, Bool.False, { secs: 3600, now: 233, prev: 0, ever: Bool.True, i: 3 })
	gone = Curve.row_cells("Ride", Metric, 90, Bool.True, { secs: 600, now: 0, prev: 271, ever: Bool.True, i: 1 })
	none = Curve.row_cells("Ride", Metric, 90, Bool.True, { secs: 3600, now: 0, prev: 0, ever: Bool.False, i: 3 })
	both == { now: "262", prev: "1,274", change: "-1012", number: Bool.True, sentence: "" }
		and new == { now: "233", prev: "-", change: "none before", number: Bool.False, sentence: "" }
		and alone.change == "" and alone.prev == "-"
		and gone == { now: "-", prev: "271", change: "none in the last 90 days", number: Bool.False, sentence: "" }
		and none == { now: "", prev: "", change: "", number: Bool.False, sentence: "no 60-minute ride yet" }
		and (Curve.row_cells("pace:Run", Metric, 90, Bool.True, { secs: 300, now: 4000, prev: 3846, ever: Bool.True, i: 0 })).now == "4:10"
}

# the headers name the unit once: W on a power curve, the pace's own unit
# on a pace curve
expect Curve.col_head("now", Curve.col_unit("Ride", Metric)) == "now W" and Curve.col_head("change", Curve.col_unit("pace:Run", Imperial)) == "change /mi"

# The columns' right edges run right to left from the window's edge, each
# a gap past the widest text in the column after it, and the track ends a
# gap short of the leftmost column's widest text; a measure of ten units
# a character makes every width plain.
expect {
	measure = |t, _size, _face| 10.0 * U64.to_f32(Str.count_utf8_bytes(t))
	ps = [{ secs: 300, now: 262, prev: 274, ever: Bool.True, i: 0 }, { secs: 3600, now: 1233, prev: 0, ever: Bool.True, i: 1 }]
	c = Curve.cols_of("Ride", Metric, 90, measure, 1000.0, ps)
	chg = 1000.0 - Curve.cols_right
	prev = chg - 110.0 - Curve.col_gap
	now = prev - 80.0 - Curve.col_gap
	(c.chg_x - chg).abs() < 0.01 and (c.prev_x - prev).abs() < 0.01 and (c.now_x - now).abs() < 0.01
		and (c.track_end - (now - 50.0 - Curve.track_gap)).abs() < 0.01
}

# every scale rule is one piece from above the first row to below the last
expect {
	g = { xl: 170.0, xr: 1000.0, top: 300.0, pitch: 50.0, rows: 4, lo: 200.0, hi: 300.0, pace_m: 0.0, step: 0.0, most: Curve.pace_ticks }
	rules = Curve.rules_of("Ride", g)
	List.len(rules) == List.len(Curve.grid_vals("Ride", g)) and List.len(rules) > 1
		and List.all(rules, |r| (r.a - (300.0 - Curve.rule_reach)).abs() < 0.01 and (r.b - (450.0 + Curve.rule_reach)).abs() < 0.01 and r.x >= 170.0 and r.x <= 1000.0)
}

# ── the legend ──────────────────────────────────────────────────────────────
# the window before, then this window; an empty window before is said once,
# with no dot, named for the sport
expect {
	with_prev = [{ secs: 300, now: 262, prev: 274, ever: Bool.False, i: 0 }]
	no_prev = [{ secs: 300, now: 262, prev: 0, ever: Bool.False, i: 0 }, { secs: 600, now: 0, prev: 0, ever: Bool.False, i: 1 }]
	Curve.legend_items("Ride", 90, with_prev) == [{ now: Bool.False, dot: Bool.True, label: "the 90 days before" }, { now: Bool.True, dot: Bool.True, label: "last 90 days" }]
		and Curve.legend_items("Ride", 90, no_prev) == [{ now: Bool.False, dot: Bool.False, label: "the 90 days before: no rides with a power meter" }, { now: Bool.True, dot: Bool.True, label: "last 90 days" }]
		and Curve.legend_items("pace:Run", 30, no_prev) == [{ now: Bool.False, dot: Bool.False, label: "the 30 days before: no runs with a recorded pace" }, { now: Bool.True, dot: Bool.True, label: "last 30 days" }]
		and Curve.no_sessions("Rowing") == "no rowing with a power meter" and Curve.no_sessions("pace:VirtualRow") == "no rowing with a recorded pace" and Curve.no_sessions("pace:Swim") == "no swims with a recorded pace" and Curve.no_sessions("Run") == "no runs with a power meter"
}

# ── the top line ────────────────────────────────────────────────────────────
# each due line names the condition that fired and nothing else: steady
# bests that fit no curve, named by the durations the window has, or too
# few bests to fit; none carries a day count of its own. An answer that
# lacks the fit says it could not be read, and asks for no test
expect {
	weak = { cp: 252.9, w_prime: 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: weak, test: none, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "" }
	all3 = [300, 600, 1200]
	due = Curve.top_line("Ride", Metric, 90, info, all3)
	due == { text: "Test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out - ride 20 minutes as hard as you can to update your FTP (now 241 W)", due: Bool.True }
		and !(Str.contains(due.text, " ago"))
		and Curve.top_line("Ride", Metric, 90, { ..info, fit: { ..weak, r2: 0.95, w_prime: 60000.0 } }, all3) == due
		and (Curve.top_line("Ride", Metric, 90, info, [300, 1200])).text == "Test due: your 5 and 20-minute bests of the last 90 days were not flat out - ride 20 minutes as hard as you can to update your FTP (now 241 W)"
		and Curve.top_line("Ride", Metric, 90, { ..info, fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 1.0, ok: Bool.True } }, [1200]) == { text: "Test due: too few hard 5 to 20-minute efforts in the last 90 days to check your FTP - ride 20 minutes as hard as you can to update your FTP (now 241 W)", due: Bool.True }
		and Curve.top_line("Ride", Metric, 90, { ..info, fit: { ..weak, ok: Bool.False } }, all3) == { text: "Your FTP could not be read from stride - press R to try again, or update stride", due: Bool.False }
		and (Curve.top_line("Rowing", Metric, 30, { ..info, thr: 121.0 }, all3)).text == "Test due: your 5, 10 and 20-minute bests of the last 30 days were not flat out - row 20 minutes as hard as you can to update your FTP (now 121 W)"
}
expect Curve.bests_named([300, 600, 1200]) == "your 5, 10 and 20-minute bests" and Curve.bests_named([600, 1200]) == "your 10 and 20-minute bests" and Curve.bests_named([1200]) == "your 20-minute best"
expect Curve.fit_bests([{ secs: 300, now: 262, prev: 0, ever: Bool.True, i: 0 }, { secs: 600, now: 0, prev: 271, ever: Bool.True, i: 1 }, { secs: 1200, now: 254, prev: 0, ever: Bool.True, i: 2 }, { secs: 3600, now: 233, prev: 0, ever: Bool.True, i: 3 }]) == [300, 1200]

# the top line over what the loader really reads: a failed call (no text)
# and an answer from a stride that predates the threshold fields both say
# the threshold could not be read and claim nothing else, never "No FTP
# yet"; an answer with a threshold of 0 is the engine saying there is none;
# an answer with one is printed, credited to the test only when its source
# says the test set it
expect {
	head = "{\"schema_version\":3,\"data\":{\"window_days\":90,\"sport\":\"Ride\",\"points\":[],\"cp\":252.9,\"w_prime\":2980.0,\"fit_r2\":0.84,\"fit_points\":3,\"test_known\":false,\"test_value\":0,\"test_kind\":\"\",\"test_date\":\"\""
	old = Db.parse_fit("${head}}}", Bool.False)
	failed = Db.parse_fit("", Bool.False)
	none = Db.parse_fit("${head},\"ftp_w\":0,\"ftp_source\":\"derived\"}}", Bool.False)
	derived = Db.parse_fit("${head},\"ftp_w\":241,\"ftp_source\":\"derived\"}}", Bool.False)
	unread = "Your FTP could not be read from stride - press R to try again, or update stride"
	line = |info| (Curve.top_line("Ride", Metric, 90, info, [300, 600, 1200])).text
	!old.thr_known and !failed.thr_known and none.thr_known and derived.thr_known
		and line(failed) == unread
		and line(old) == unread
		and line(none) == "No FTP yet - ride 20 minutes hard twice within 60 days to set one"
		and line(derived) == "Test due: your 5, 10 and 20-minute bests of the last 90 days were not flat out - ride 20 minutes as hard as you can to update your FTP (now 241 W)"
}
expect {
	tested = Db.parse_fit("{\"data\":{\"cp\":250.0,\"w_prime\":15000.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":true,\"test_value\":246.5,\"test_kind\":\"cp3-12\",\"test_date\":\"2026-10-27\",\"ftp_w\":247,\"ftp_source\":\"test\"}}", Bool.False)
	under = Db.parse_fit("{\"data\":{\"cp\":250.0,\"w_prime\":15000.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":true,\"test_value\":217.0,\"test_kind\":\"ftp20\",\"test_date\":\"2026-11-14\",\"ftp_w\":241,\"ftp_source\":\"derived\"}}", Bool.False)
	run = Db.parse_fit("{\"data\":{\"cs\":3.4,\"d_prime\":200.0,\"fit_r2\":0.95,\"fit_points\":3,\"test_known\":false,\"test_value\":0,\"test_kind\":\"\",\"test_date\":\"\",\"threshold_speed\":3.5,\"threshold_source\":\"derived\"}}", Bool.True)
	(Curve.top_line("Ride", Metric, 90, tested, [300, 600, 1200])).text == "FTP 247 W - set by your test on 10-27"
		and (Curve.top_line("Ride", Metric, 90, under, [300, 600, 1200])).text == "FTP 241 W - from your best 20 minutes of the last 60 days, higher than your test on 11-14"
		and run.thr_known and (run.thr - 3.5).abs() < 0.001 and (Curve.top_line("pace:Run", Metric, 90, run, [300, 600, 1200])).text == "threshold pace ${Curve.v_text("pace:Run", Metric, 3500)} - no test due"
}

# a test is credited only when it set the threshold the engine scores
# with: in force and at least the derivation, the line names the test;
# in force but under the 60-day derivation, it names the derivation and
# says the test is lower, both orders; a usable fit with no test says no
# test is due and never asks for flat-out efforts
expect {
	weak = { cp: 252.9, w_prime: 2980.0, r2: 0.84, points: 3.0, ok: Bool.True }
	good = { cp: 250.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.True }
	none = { value: 0.0, kind: "none", date: "none" }
	all3 = [300, 600, 1200]
	low = Curve.top_line("Ride", Metric, 90, { fit: weak, test: { value: 217.0, kind: "ftp20", date: "2026-11-14" }, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "" }, all3)
	high = Curve.top_line("Ride", Metric, 90, { fit: weak, test: { value: 246.5, kind: "cp3-12", date: "2026-10-27" }, thr: 246.5, thr_known: Bool.True, from_test: Bool.True, why: "" }, all3)
	usable = Curve.top_line("Ride", Metric, 90, { fit: good, test: none, thr: 241.0, thr_known: Bool.True, from_test: Bool.False, why: "" }, all3)
	low == { text: "FTP 241 W - from your best 20 minutes of the last 60 days, higher than your test on 11-14", due: Bool.False }
		and !(Str.contains(low.text, "set by your test"))
		and high == { text: "FTP 247 W - set by your test on 10-27", due: Bool.False }
		and usable == { text: "FTP 241 W - no test due", due: Bool.False }
		and !(Str.contains(usable.text, "flat out"))
		and (Curve.top_line("pace:Run", Metric, 90, { fit: weak, test: { value: 3.2, kind: "5k", date: "2026-11-02" }, thr: 3.5, thr_known: Bool.True, from_test: Bool.False, why: "" }, all3)).text == "threshold pace ${Curve.v_text("pace:Run", Metric, 3500)} - from your best 20 minutes of the last 60 days, faster than your test on 11-02"
}

# a curve with no threshold says how to get one, in the sport's own verb,
# and on foot names the 5 km time trial too
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "" }
	Curve.top_line("Ride", Metric, 90, info, []) == { text: "No FTP yet - ride 20 minutes hard twice within 60 days to set one", due: Bool.True }
		and (Curve.top_line("Rowing", Metric, 90, info, [])).text == "No FTP yet - row 20 minutes hard twice within 60 days to set one"
		and (Curve.top_line("RowingOnWater", Metric, 90, info, [])).text == "No FTP yet - row 20 minutes hard twice within 60 days to set one"
		and (Curve.top_line("pace:Run", Imperial, 90, info, [])).text == "No threshold pace yet - run 20 minutes without stopping twice within 60 days, or run 5 km as fast as you can and mark it as a test"
		and (Curve.top_line("pace:TrailRun", Metric, 90, info, [])).text == "No threshold pace yet - run 20 minutes without stopping twice within 60 days, or run 5 km as fast as you can and mark it as a test"
		and (Curve.top_line("pace:Rowing", Metric, 90, info, [])).text == "No threshold pace yet - row 20 minutes without stopping twice within 60 days to set one"
}

# a walk's or a hike's pace curve has no threshold to get, whatever the
# engine answered, and asks for no test
expect {
	none = { value: 0.0, kind: "none", date: "none" }
	info = { fit: { cp: 0.0, w_prime: 0.0, r2: 0.0, points: 0.0, ok: Bool.True }, test: none, thr: 0.0, thr_known: Bool.True, from_test: Bool.False, why: "" }
	Curve.top_line("pace:Walk", Metric, 90, info, []) == { text: "No threshold pace for walking - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort", due: Bool.False }
		and (Curve.top_line("pace:Hike", Imperial, 90, { ..info, thr: 1.4 }, [])).text == "No threshold pace for hiking - its speed follows the ground more than the effort, so it scores on heart rate, a rating or relative effort"
}

# a pace curve's due line asks for the effort without stopping and reads
# the threshold as a pace in the sport's unit
expect {
	info = { fit: { cp: 3.4, w_prime: 2000.0, r2: 0.95, points: 3.0, ok: Bool.True }, test: { value: 0.0, kind: "none", date: "none" }, thr: 3.5, thr_known: Bool.True, from_test: Bool.False, why: "" }
	(Curve.top_line("pace:Run", Metric, 60, info, [300, 600, 1200])).text == "Test due: your 5, 10 and 20-minute bests of the last 60 days were not flat out - run 20 minutes as hard as you can without stopping to update your threshold pace (now ${Curve.v_text("pace:Run", Metric, 3500)})" and Curve.pace_secs(3500, 1000.0) == 286
}

# a long note wraps greedily at word breaks, a word wider than the line
# keeps a line of its own, and a note that fits stays one line
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size / 16.0
	Curve.wrap(m, "aa bb cc dd", 5.0) == ["aa bb", "cc dd"]
		and Curve.wrap(m, "aa bbbbbbb cc", 5.0) == ["aa", "bbbbbbb", "cc"]
		and Curve.wrap(m, "aa bb", 20.0) == ["aa bb"]
}

# the focus row's curve_short: the view folds nothing
expect Curve.focus_short == -1

# ── the chips ──────────────────────────────────────────────────────────────
# the sports keep one order on every page: bike, row, run, then the rest
# in arrival order
expect Curve.chip_order(["pace:Run", "Rowing", "Ride", "pace:Swim", "Walk"]) == ["Ride", "Rowing", "pace:Run", "pace:Swim", "Walk"]

# The sport control lists the curves on record, never a fixed list: an
# athlete with swims gets a swim segment, one with no rows gets no row
# segment, and a ski erg's family takes its own. One sport in the kind on
# screen is no choice, so no control; no curves at all, no control.
expect {
	swims = { power: ["Ride"], pace: ["pace:Swim", "pace:Run"] }
	Curve.sports_for(swims, "Ride") == ["Ride", "pace:Run", "pace:Swim"]
		and Curve.sports_for({ power: ["Ride"], pace: ["pace:Run"] }, "pace:Run") == ["Ride", "pace:Run"]
		and Curve.sports_for({ power: ["NordicSki", "Ride"], pace: [] }, "Ride") == ["Ride", "NordicSki"]
		and Curve.sports_for({ power: [], pace: ["pace:Run"] }, "pace:Run") == []
		and Curve.sports_for({ power: ["Rowing"], pace: ["pace:Rowing"] }, "Rowing") == []
		and Curve.sports_for({ power: [], pace: [] }, "Ride") == []
}
# a click on a sport's segment names that sport's curve, in the order the
# athlete's own list draws them; a rower's power and pace still switch
# with no sport control beside them
expect {
	r = Curve.row(1470.0, { power: ["Ride"], pace: ["pace:Swim", "pace:Run"] }, "Ride", 90)
	rower = Curve.row(1470.0, { power: ["Rowing"], pace: ["pace:Rowing"] }, "Rowing", 90)
	y = Theme.chip_top + 5.0
	List.map(r.sports.segs, |s| s.label) == ["bike", "run", "swim"]
		and List.map(r.sports.segs, |s| Curve.family_at(r, s.box.x + 5.0, y)) == ["Ride", "pace:Run", "pace:Swim"]
		and List.is_empty(rower.sports.segs)
		and Curve.family_at(rower, Segmented.end(rower.modes) - 5.0, y) == "pace:Rowing"
		and (Segmented.end(rower.modes) + Theme.group_gap - rower.range.box.x).abs() < 0.01
}
expect List.map((Curve.row_beside(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing", "pace:Run"] }, "pace:Run", 90, 340.0)).sports.segs, |s| s.label) == ["bike", "row", "run"]
expect {
	r = Curve.row_beside(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing", "pace:Run"] }, "Rowing", 90, 340.0)
	List.map(r.sports.segs, |s| s.label) == ["bike", "row", "run"] and List.map(r.modes.segs, |s| s.label) == ["power", "pace"]
}

# The row: the range on the right edge, the sports right-aligned a group
# gap short of it in the fixed order, as many as fit beside the title,
# the one on screen always among them and chosen, and the power and pace
# pair a group gap left of the sports. The pair appears only when the
# sport on screen has a curve of the other kind, so a ride, which has no
# pace curve, shows none, and the sports stand where they stood: a click
# from the bike to the rower moves no sport segment. The range chosen is
# the curve's window.
expect {
	keys = { power: ["Ride", "Rowing", "Run"], pace: ["pace:Rowing", "pace:Run", "pace:Swim", "pace:TrailRun", "pace:Walk"] }
	labels = |c| List.map(c.segs, |s| s.label)
	bike = Curve.row_beside(1400.0, keys, "Ride", 90, 340.0)
	row = Curve.row_beside(1400.0, keys, "Rowing", 60, 340.0)
	narrow = Curve.row_beside(980.0, keys, "pace:TrailRun", 30, 470.0)
	y = Theme.chip_top + 5.0
	labels(bike.sports) == ["bike", "row", "run", "swim", "walk"]
		and List.map(List.keep_if(bike.sports.segs, |s| s.on), |s| s.label) == ["bike"]
		and List.is_empty(bike.modes.segs)
		and labels(row.modes) == ["power", "pace"]
		and bike.sports.box == row.sports.box
		and Curve.family_at(row, Segmented.end(row.modes) - 10.0, y) == "pace:Rowing"
		and Curve.family_at(row, row.modes.box.x + 10.0, y) == "Rowing"
		and Curve.family_at(bike, row.modes.box.x + 10.0, y) == ""
		and labels(narrow.sports) == ["bike", "row", "trail"]
		and List.map(List.keep_if(List.concat(narrow.sports.segs, narrow.modes.segs), |s| s.on), |s| s.label) == ["trail", "pace"]
		and narrow.mode_keys == ["Run", "pace:TrailRun"]
		and narrow.modes.box.x >= 470.0
		and Curve.family_at(bike, bike.range.box.x - 2.0, y) == ""
		and (Segmented.end(bike.range) - Theme.right_edge(1400.0)).abs() < 0.01
		and (Segmented.end(row.range) - Theme.right_edge(1400.0)).abs() < 0.01
		and (Segmented.end(row.modes) + Theme.group_gap - row.sports.box.x).abs() < 0.01
		and (Segmented.end(bike.sports) + Theme.group_gap - bike.range.box.x).abs() < 0.01
		and List.map(row.range.segs, |s| s.on) == [Bool.False, Bool.True, Bool.False]
		and Curve.range_at(1400.0, keys, "Rowing", row.range.box.x + 5.0, y) == Ok(0)
}

# an athlete whose ride has no pace curve and whose row has both: the
# sport segment stands at one place on the ride and on the row, with the
# pair showing only on the row
expect {
	keys = { power: ["Ride", "Rowing"], pace: ["pace:Rowing", "pace:Run"] }
	ride = Curve.row(1470.0, keys, "Ride", 90)
	row = Curve.row(1470.0, keys, "Rowing", 90)
	ride.sports.box == row.sports.box and ride.range.box == row.range.box and List.is_empty(ride.modes.segs) and List.len(row.modes.segs) == 2
}
# a pace sport's counterpart is its family's power curve, and a power
# family's is its most-used pace sport; a ride and a pool swim have none
expect {
	keys = { power: ["Ride", "Run"], pace: ["pace:TrailRun", "pace:Run", "pace:Swim"] }
	Curve.counterpart(keys, "Run") == "pace:TrailRun" and Curve.counterpart(keys, "pace:Run") == "Run" and Curve.counterpart(keys, "Ride") == "" and Curve.counterpart(keys, "pace:Swim") == ""
}
# one kind of curve on record: no power and pace pair
expect {
	r = Curve.row_beside(1400.0, { power: [], pace: ["pace:Swim", "pace:OpenWaterSwim"] }, "pace:Swim", 90, 340.0)
	List.map(r.sports.segs, |s| s.label) == ["swim", "open"] and List.is_empty(r.modes.segs)
}
# the longest title a pace curve takes, at the minimum width with three
# curves on record: the sport control starts past the title's text
expect {
	keys = { power: [], pace: ["pace:OpenWaterSwim", "pace:Swim", "pace:Run"] }
	title = Curve.title_text("pace:OpenWaterSwim")
	r = Curve.row(980.0, keys, "pace:OpenWaterSwim", 90)
	title == "your best open water swim pace"
		and !(List.is_empty(r.sports.segs))
		and r.sports.box.x >= Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title)) * Curve.title_char_w
}
expect List.all(Curve.controls(Curve.row(1400.0, { power: ["Rowing", "Ride"], pace: ["pace:Rowing"] }, "Rowing", 90)), |c| c.box.h == 22.0)

# ── words and units ────────────────────────────────────────────────────────
# a sport reads in plain words: a family by its activity, a sport outside
# every family split into its words, on the title, the empty note and an
# empty row
expect Curve.title_text("Ride") == "your best cycling power" and Curve.title_text("Rowing") == "your best rowing power" and Curve.title_text("pace:TrailRun") == "your best trail run pace" and Curve.title_text("StandUpPaddling") == "your best stand up paddling power"
expect Curve.empty_note("Rowing", []) == "no rowing power on record yet" and Curve.empty_note("Ride", []) == "no cycling power on record yet" and Curve.empty_note("pace:Swim", []) == "no swimming pace on record yet" and Curve.empty_note("StandUpPaddling", []) == "no stand up paddling power on record yet"
# a ride family whose only watts are estimated reads the words `stride
# doctor` and `stride power-curve` print for the same sessions (pinned in
# the e2e suite), never "no power"
expect Curve.empty_note("Ride", ["Ride"]) == "cycling: estimated power only (no power meter)" and Curve.empty_note("Rowing", ["Ride"]) == "no rowing power on record yet"
expect Curve.chip_label("StandUpPaddling") == "stand up paddling" and Curve.chip_label("pace:Hike") == "hiking" and Curve.chip_label("pace:Rowing") == "row" and Curve.chip_label("pace:Run") == "run"
expect Curve.empty_text("StandUpPaddling", 90, { secs: 3600, now: 0, prev: 0, ever: Bool.False, i: 3 }) == "no 60-minute session yet"
# a segment widens to hold a long label, the next abutting it, and the
# control still ends a group gap short of the range; a click anywhere on
# it names its curve
expect {
	r = Curve.row_beside(1400.0, { power: ["Ride", "StandUpPaddling"], pace: [] }, "StandUpPaddling", 90, 340.0)
	match r.sports.segs {
		[bike, sup] => (bike.box.w - Theme.chip_w).abs() < 0.01 and sup.box.w > 120.0 and (sup.box.x - (bike.box.x + bike.box.w)).abs() < 0.01 and (Segmented.end(r.sports) + Theme.group_gap - r.range.box.x).abs() < 0.01 and Curve.family_at(r, Segmented.end(r.sports) - 1.0, Theme.chip_top + 5.0) == "StandUpPaddling"
		_ => Bool.False
	}
}
expect Curve.chip_label("Ride") == "bike" and Curve.chip_label("Run") == "run" and Curve.chip_label("WeightTraining") == "strength" and Curve.chip_label("Kayaking") == "kayaking" and Curve.chip_label("pace:OpenWaterSwim") == "open"
# speed reads as pace in the sport's own unit, the foot sports in the
# athlete's units; power reads in watts
expect Curve.v_text("pace:Run", Metric, 4000) == "4:10 /km" and Curve.v_text("pace:Run", Imperial, 4000) == "6:42 /mi" and Curve.v_text("pace:Swim", Imperial, 1000) == "1:40 /100m" and Curve.v_text("pace:VirtualRow", Metric, 4000) == "2:05 /500m"
expect Curve.v_text("Ride", Metric, 1234) == "1,234 W" and Curve.v_text("Ride", Metric, 262) == "262 W" and Curve.axis_text("Ride", Metric, 300) == "300" and Curve.axis_text("pace:Run", Metric, 4000) == "4:10"
expect Curve.power_step(200.0, 350.0, 6.0) == 25.0 and Curve.power_step(0.0, 540.0, 6.0) == 100.0 and Curve.power_step(240.0, 260.0, 6.0) == 5.0 and Curve.power_step(0.0, 540.0, 2.0) == 500.0
expect {
	g = |lo, hi, pace_m, step| { xl: 170.0, xr: 1000.0, top: 300.0, pitch: 50.0, rows: 4, lo, hi, pace_m, step, most: Curve.pace_ticks }
	paces = |curve, geo| List.map(Curve.grid_vals(curve, geo), |v| Curve.axis_text(curve, Metric, F32.round_to_i64_try(v) ?? 0))
	List.len(Curve.grid_vals("Ride", g(0.0, 540.0, 0.0, 0.0))) == 5
		and paces("pace:Run", g(3465.0, 4689.0, 1000.0, 15.0)) == ["3:45", "4:00", "4:15", "4:30", "4:45"]
		and paces("pace:Swim", g(1200.0, 1500.0, 100.0, 5.0)) == ["1:10", "1:15", "1:20"]
}

# A pace curve's scale is a pace axis around its bests: its ends are round
# paces and every rule between stands one step on, at least three of them,
# and the fastest and slowest bests sit inside it, clear of the end rules.
# A rower's bests a few seconds apart get rules every 5 seconds around
# them, not one or two.
expect {
	pr = |secs, now, prev, i| { secs, now, prev, ever: Bool.True, i }
	geo = |curve, ps| Curve.c_geom(curve, Metric, ps, Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)
	labels = |curve, ps| List.map(Curve.scale_labels(curve, Metric, geo(curve, ps)), |t| t.label)
	rows = [pr(300, 3704, 3731, 0), pr(600, 3597, 3676, 1), pr(1200, 3571, 3623, 2)]
	row = geo("pace:Rowing", rows)
	run = geo("pace:Run", [pr(300, 4000, 3800, 0)])
	inside = |g, ps| List.all(List.keep_if(List.join(List.map(ps, |p| [p.now, p.prev])), |v| v > 0), |v| I64.to_f32(v) > g.lo and I64.to_f32(v) < g.hi)
	labels("pace:Rowing", rows) == ["2:10 /500m", "2:15", "2:20", "2:25"]
		and row.step == 5.0 and inside(row, rows)
		and labels("pace:Run", [pr(300, 4000, 3800, 0)]) == ["4:05 ${Curve.col_unit("pace:Run", Metric)}", "4:10", "4:15", "4:20", "4:25"]
		and inside(run, [pr(300, 4000, 3800, 0)])
}

# a pace curve with no best in either window has a scale of no span and
# rules nothing, however long its rows say it has been
expect {
	empty = [{ secs: 300, now: 0, prev: 0, ever: Bool.True, i: 0 }, { secs: 600, now: 0, prev: 0, ever: Bool.True, i: 1 }]
	g = Curve.c_geom("pace:Run", Metric, empty, Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)
	p = Curve.c_geom("Ride", Metric, empty, Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)
	Curve.grid_vals("pace:Run", g) == [] and Curve.scale_labels("pace:Run", Metric, g) == [] and Curve.rules_of("pace:Run", g) == []
		and Curve.grid_vals("Ride", p) == [] and Curve.scale_labels("Ride", Metric, p) == []
}

# the scale's labels name the unit once, on the rightmost label, the top
# of the scale: the most watts on a power curve, the fastest pace on a
# pace curve
expect {
	g = |lo, hi, pace_m, step| { xl: 170.0, xr: 1000.0, top: 300.0, pitch: 50.0, rows: 4, lo, hi, pace_m, step, most: Curve.pace_ticks }
	List.map(Curve.scale_labels("Ride", Metric, g(230.0, 290.0, 0.0, 0.0)), |t| t.label) == ["240", "250", "260", "270", "280 W"]
		and List.map(Curve.scale_labels("pace:Run", Metric, g(3465.0, 4689.0, 1000.0, 15.0)), |t| t.label) == ["3:45 ${Curve.col_unit("pace:Run", Metric)}", "4:00", "4:15", "4:30", "4:45"]
}

# A pace curve's scale places pace, not speed: its round paces stand one
# step's width apart, the faster further right, and a pace curve's
# geometry counts its pace over the sport's own distance
expect {
	g = Curve.c_geom("pace:Run", Metric, [], Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)
	wide = { ..g, lo: 2000.0, hi: 5000.0, step: 60.0 }
	xs = List.map(Curve.scale_labels("pace:Run", Metric, wide), |t| t.x)
	gaps = List.map2(List.drop_first(xs, 1), List.drop_last(xs, 1), |a, b| b - a)
	first_gap = (List.first(gaps)) ?? 0.0
	g.pace_m == 1000.0 and (Curve.c_geom("pace:Rowing", Imperial, [], Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)).pace_m == 500.0
		and (Curve.c_geom("Ride", Metric, [], Curve.rows_left, 1000.0, 300.0, 450.0, Curve.pace_ticks)).pace_m == 0.0
		and List.len(gaps) >= 3 and first_gap > 0.0
		and List.all(gaps, |gp| (gp - first_gap).abs() < 0.05)
		and List.map(Curve.scale_labels("pace:Run", Metric, wide), |t| t.label) == ["4:00 ${Curve.col_unit("pace:Run", Metric)}", "5:00", "6:00", "7:00", "8:00"]
}

# ── whether the fit is usable ──────────────────────────────────────────────
# a fit is usable at the r2 floor with a W' inside the band, and not a hair
# below either edge; an unanswered fit never is
expect Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.9, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.89, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 253.0, w_prime: 2980.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 250.0, w_prime: 40001.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect Curve.fit_usable({ cp: 250.0, w_prime: 5000.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect !Curve.fit_usable({ cp: 250.0, w_prime: 15000.0, r2: 0.95, points: 3.0, ok: Bool.False })
# a CS fit is usable at the r2 floor with D' inside its band
expect Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 200.0, r2: 0.95, points: 3.0, ok: Bool.True }) and !Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 2000.0, r2: 0.95, points: 3.0, ok: Bool.True }) and !Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 200.0, r2: 0.85, points: 3.0, ok: Bool.True })
# the D' band is the sport's own: a 150 m D' is a plausible run fit and an
# implausible swim one, and an open-water swim takes the pool's band
expect Curve.fit_usable_for("pace:Run", { cp: 4.0, w_prime: 150.0, r2: 0.95, points: 3.0, ok: Bool.True }) and !Curve.fit_usable_for("pace:Swim", { cp: 1.2, w_prime: 150.0, r2: 0.95, points: 3.0, ok: Bool.True }) and Curve.fit_usable_for("pace:OpenWaterSwim", { cp: 1.2, w_prime: 30.0, r2: 0.95, points: 3.0, ok: Bool.True })
expect Curve.d_prime_band("Rowing") == { lo: 10.0, hi: 300.0 } and Curve.d_prime_band("VirtualRow") == { lo: 10.0, hi: 300.0 } and Curve.d_prime_band("TrailRun") == { lo: 10.0, hi: 600.0 }
# a row's best reads per 500 m in either unit system, at the pace `stride
# pace-curve Rowing` prints for the same speed (core Units.pace_basis), its
# unit spaced after it as every unit in the window is
expect Curve.v_text("pace:Rowing", Imperial, 3712) == "2:15 /500m" and Curve.v_text("pace:Rowing", Metric, 3712) == "2:15 /500m"

# a curve the engine answered with no threshold and a reason says that
# reason and what sets one, read from the engine's own fields
expect {
	out = "{\"data\":{\"cp\":96.0,\"w_prime\":200.0,\"fit_r2\":0.99,\"fit_points\":3,\"test_value\":0,\"ftp_w\":0,\"ftp_source\":\"derived\",\"ftp_reason\":\"best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them\",\"ftp_next\":\"one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride test <id> ftp20`\"}}"
	info = Db.parse_fit(out, Bool.False)
	(Curve.top_line("Ride", Metric, 90, info, [300, 600, 1200])).text == "No FTP yet - best 20 minutes 96 W, with 0:00 above zone 3 at most; an FTP needs 5:00 there in one of them; one 20-minute effort with 5:00 above zone 3 sets it, or a marked test: `stride test <id> ftp20`"
		and (Db.parse_fit("{\"data\":{\"ftp_w\":0}}", Bool.False)).why == ""
}
