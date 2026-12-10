import rr.Color
import rr.Draw
import rr.Text
import Chrome
import core.Load
import Db
import DisplayScale
import Hud
import Labels
import Marks
import Scene
import Theme
import Ui
import Wrap

Board :: [].{
	lo_of : List(Db.Point) -> F32
	lo_of = |pts| List.fold(pts, 0.0, |acc, p| F32.min(acc, p.tsb)) - 6.0
	hi_of : List(Db.Point) -> F32
	hi_of = |pts| List.fold(pts, 1.0, |acc, p| F32.max(acc, F32.max(p.ctl, p.atl))) + 8.0

	# the line-end labels' top edges: each wants its own height; taken top
	# to bottom, one starting less than `gap` below the label above it
	# starts `gap` below instead, so labels `gap` tall never overlap. The
	# result keeps the input's order
	end_tops : List(F32), F32 -> List(F32)
	end_tops = |wants, gap| {
		by_y = List.sort_with(List.map_with_index(wants, |y, i| { i, y }), |a, b| if (a.y < b.y) Before else if (a.y > b.y) After else if (a.i < b.i) Before else After)
		placed = List.fold(
			by_y,
			[],
			|acc, w| {
				y = match List.last(acc) {
					Ok(p) => F32.max(w.y, p.y + gap)
					Err(_) => w.y
				}
				List.append(acc, { i: w.i, y })
			},
		)
		List.map_with_index(
			wants,
			|y, i| match List.find_first(placed, |p| p.i == i) {
				Ok(p) => p.y
				Err(_) => y
			},
		)
	}

	# the KPI tile row: four cards of one width spanning the content's two
	# edges (Theme.edge_l to Theme.right_edge), tile_gap apart, so the row
	# starts under the wordmark and ends where the chip row and the nav
	# pills end at every window size. A card's text sits tile_pad inside it
	# on every side; the event tile's text sits in the fourth card by the
	# same rule as the three numbers.
	tile_gap : F32
	tile_gap = 12.0

	tile_pad : F32
	tile_pad = 12.0

	tile_w : F32 -> F32
	tile_w = |win_w| (Theme.right_edge(win_w) - Theme.edge_l - 3.0 * tile_gap) / 4.0

	tile_x : F32, U64 -> F32
	tile_x = |win_w, i| Theme.edge_l + U64.to_f32(i) * (tile_w(win_w) + tile_gap)

	tile_text_x : F32, U64 -> F32
	tile_text_x = |win_w, i| tile_x(win_w, i) + tile_pad

	# the row's top: where content starts under the chip row
	tile_top : F32
	tile_top = Theme.body_top

	tile_box : Ui.Model, U64 -> Labels.Rect
	tile_box = |model, i| { x: tile_x(model.win.w, i), y: tile_top, w: tile_w(model.win.w), h: tile_h(model) }

	# the cards the board draws: the three numbers only once the series holds
	# a day to read them from, since a 0.0 there would stand for "nothing
	# yet"; the event card always
	tiles_shown : Ui.Model -> List(U64)
	tiles_shown = |model| if (List.is_empty(model.data)) [3] else [0, 1, 2, 3]

	# the width a line of the event tile may take: the card at the narrowest
	# window, less its padding each side. The window cuts the event's lines
	# once at load, so a line that fits the narrowest card fits every card
	# the row draws
	ev_room : F32
	ev_room = tile_w(I32.to_f32(DisplayScale.min_width)) - 2.0 * tile_pad

	# the event name cut to one line of `cols` columns through the shared
	# rule, so a long name ends in "..."
	ev_title : Str, U64 -> Str
	ev_title = |name, cols| match List.first(Wrap.fit(name, cols, 1)) {
		Ok(l) => l
		Err(_) => ""
	}

	# the event tile's line for a name and a suffix, cut to ev_room by the
	# font's pure measure, which reads the same glyph metrics the host draws
	# from. The heading face is proportional, so no fixed advance holds for
	# every name: the cut shortens two columns at a time from the name's
	# length, capped at 64, until the line fits, and yields the narrowest
	# try when none does, so an overflow is visible rather than silent
	ev_line : Text.Font, Str, Str, F32 -> Str
	ev_line = |font, name, suffix, size| {
		n = U64.min(Str.count_utf8_bytes(name), 64)
		fits = |line| font.measure({ text: line, size, spacing: Text.default_spacing }).width <= ev_room
		steps = List.map_with_index(List.repeat({}, n / 2 + 1), |_, i| n - 2 * i)
		res = List.fold(
			steps,
			{ line: "", done: Bool.False },
			|st, cols|
				if (st.done) st
				else {
					line = "${ev_title(name, cols)}${suffix}"
					{ line, done: fits(line) }
				},
		)
		res.line
	}

	# the room between two lines of a card's text, one gap between every
	# pair, so the event card's lines keep one rhythm
	tile_line_gap : F32
	tile_line_gap = 5.0

	# the KPI number's and its caption's sizes
	kpi_size : F32
	kpi_size = 27.0

	cap_size : F32
	cap_size = 11.0

	# the event tile's lines top to bottom: the name in one line or two,
	# the date line, then the projection's two lines, or the recent ridden
	# event when there is no projection to show
	ev_stack : Ui.Model -> List({ t : Ui.Txt, c : Color.Rgba })
	ev_stack = |model|
		List.join([
			List.map(model.ev_tile_name, |t| { t, c: Theme.ink_muted }),
			[{ t: model.ev_tile_sub, c: Theme.ink_faint }],
			List.map(model.ev_tile_proj, |t| { t, c: Theme.ink_faint }),
			if (model.ridden_found and List.is_empty(model.ev_tile_proj)) [{ t: model.ridden_note, c: Theme.ink_faint }] else [],
		])

	# each line's top, the lines stacked tile_line_gap apart from `top`
	stack_tops : F32, List(F32) -> List(F32)
	stack_tops = |top, sizes| (List.fold(sizes, { at: top, out: [] }, |acc, s| { at: acc.at + s + tile_line_gap, out: List.append(acc.out, acc.at) })).out

	# a stack's height: its lines and the gaps between them
	stack_h : List(F32) -> F32
	stack_h = |sizes| List.fold(sizes, 0.0, |a, s| a + s) + tile_line_gap * U64.to_f32(U64.max(List.len(sizes), 1) - 1)

	# the row's height, which all four cards share: the tallest card's text
	# with tile_pad above and below it
	tile_h : Ui.Model -> F32
	tile_h = |model| {
		kpi = if (List.is_empty(model.data)) 0.0 else stack_h([kpi_size, cap_size])
		ev = stack_h(List.map(ev_stack(model), |l| l.t.size))
		2.0 * tile_pad + F32.max(kpi, ev)
	}

	# the room between the tile row and the key band over the plot
	band_gap : F32
	band_gap = 16.0

	# the event name in at most two lines of ev_room: words packed greedily
	# by the font's measure into the first line, the rest into the second.
	# ev_line cuts a word wider than a line, and a second line that does not
	# fit, so either ends in "..." and can break mid-word
	ev_lines : Text.Font, Str, F32 -> List(Str)
	ev_lines = |font, name, size| {
		fits = |line| font.measure({ text: line, size, spacing: Text.default_spacing }).width <= ev_room
		st = List.fold(
			Str.split_on(name, " "),
			{ line: "", rest: [], full: Bool.False },
			|acc, w|
				if (acc.full) { ..acc, rest: List.append(acc.rest, w) }
				else {
					cand = if (acc.line == "") w else "${acc.line} ${w}"
					if (fits(cand)) { ..acc, line: cand }
					else if (acc.line == "") { ..acc, line: w, full: Bool.True }
					else { ..acc, rest: [w], full: Bool.True }
				},
		)
		first = if (fits(st.line)) st.line else ev_line(font, st.line, "", size)
		if (List.is_empty(st.rest)) [first] else [first, ev_line(font, Str.join_with(st.rest, " "), "", size)]
	}

	# the event name in one line at 14, or two at 12 when it needs them
	ev_name : Text.Font, Str -> { lines : List(Str), size : F32 }
	ev_name = |font, name| {
		l14 = ev_lines(font, name, 14.0)
		if (List.len(l14) <= 1) { lines: l14, size: 14.0 } else { lines: ev_lines(font, name, 12.0), size: 12.0 }
	}

	# the board's projection, as two tile lines: a day and the projected
	# fitness and form on it, in the text `stride events` prints for the
	# same day and numbers (core Load.projected_on), then whether that day
	# is the event or the written plan's last day, with how much of the
	# projection was estimated from the athlete's history (core
	# Load.mix_short over the series' sources)
	proj_lines : Str, Str, Db.Projection -> List(Str)
	proj_lines = |horizon, event_day, p| {
		mmdd = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(horizon), 5))
		which = if (horizon == event_day) "event day" else "plan's last day"
		short = Load.mix_short(proj_mix(p.days))
		if (!p.ok or horizon == "") []
		else [Load.projected_on(mmdd, p.ctl, p.tsb), if (short == "") which else "${which}, ${short}"]
	}

	# the event tile's projection lines: with an event ahead, the engine's
	# projection to the event's own date, however far past the plot's reach
	# it lies; with none, the projection to the plan's last day
	tile_lines : Str, Str, Db.Projection, Db.Projection -> List(Str)
	tile_lines = |event_day, horizon, plan_proj, event_proj|
		if (event_day != "") proj_lines(event_day, event_day, event_proj) else proj_lines(horizon, "", plan_proj)

	# the projected days counted by where their load came from
	proj_mix : List(Db.ProjDay) -> Load.Mix
	proj_mix = |days| Load.mix_of(List.map(days, |d| d.source))

	clamp_idx : F32, U64 -> U64
	clamp_idx = |raw, hi_idx|
		if (raw <= 0.0) (0.U64)
		else match F32.round_to_u64_try(raw) {
			Ok(i) => if (i >= hi_idx) (hi_idx) else i
			Err(_) => hi_idx
		}

	# ── the board's strings: the window prepares each at load from these,
	# and the scene measures the same strings ───────────────────────────────
	hint_text : Str
	hint_text = "1/2/3 range   TAB power   hover or arrows a day   R reload   U update   S screenshot   V record   G glow   Ctrl +/- resize   ESC quit"

	# a board with no day to draw names the command that fills it, and R
	# loads what that command wrote: setup while no activity exists, analyze
	# while activities exist unscored (Chrome.no_scored_text). One day on
	# record is a series too short for a line, not an empty database
	empty_text : Str
	empty_text = "no data yet - run stride setup in a terminal to connect Strava, then press R"

	one_day_text : Str
	one_day_text = "one day on record so far - the chart draws from the second"

	zero_text : Str
	zero_text = "fresh above"

	# the subtitle beside the legend: the range and the series' last day
	sub_text : U64, Str -> Str
	sub_text = |r, day| "last ${U64.to_str(r)} days, as of ${day}"

	as_of : List(Str) -> Str
	as_of = |days| (List.last(days)) ?? "no data"

	stale_text : List(Str) -> Str
	stale_text = |days|
		match List.last(days) {
			Ok(ld) => "data as of ${ld} - run stride analyze to refresh"
			Err(_) => ""
		}

	# a series' value on a day: 0 fitness, 1 fatigue, 2 form
	value_of : Db.Point, U8 -> F32
	value_of = |p, sel| if (sel == 0) p.ctl else if (sel == 1) p.atl else p.tsb

	last_point : List(Db.Point) -> Db.Point
	last_point = |data| (List.last(data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }

	sel_color : U8 -> Color.Rgba
	sel_color = |sel| if (sel == 0) Theme.ctl_c else if (sel == 1) Theme.atl_c else Theme.tsb_c

	# a KPI tile's number and caption, and a line's end label: the number
	# alone, in the line's color, which the legend above names
	kpi_value : List(Db.Point), U8 -> Str
	kpi_value = |data, sel| Db.reading(value_of(last_point(data), sel))

	kpi_caption : U8 -> Str
	kpi_caption = |sel| if (sel == 0) "fitness - 42-day load avg" else if (sel == 1) "fatigue - 7-day load avg" else "form - fitness minus fatigue"

	end_text : List(Db.Point), U8 -> Str
	end_text = |data, sel| kpi_value(data, sel)

	y_text : I64 -> Str
	y_text = |v| I64.to_str(v)

	# ── the layout the drawing, the scene and the gate share ───────────────
	# the range shown: its measured days followed by the projected ones, how
	# many of them were measured, how many points the range cut from the
	# front of the series, the value span over both, and the plot on screen
	Geom : { data : List(Db.Point), days : List(Str), n : U64, meas : U64, off : U64, lo : F32, hi : F32, left : F32, top : F32, pw : F32, ph : F32 }

	# a projected day as a plotted point, its load the bar the rug draws
	# for it (bar_load)
	proj_point : Db.ProjDay -> Db.Point
	proj_point = |d| { ctl: d.ctl, atl: d.atl, tsb: d.tsb, tss: bar_load(d) }

	# a projected day's bar on the load rug: the load of the session planned
	# on it, from its target or an estimate. A day with no session, carrying
	# the recent daily average, has no planned session to draw, and a rest
	# day or a day with no estimate has no load
	bar_load : Db.ProjDay -> F32
	bar_load = |d| if (d.source == "target" or d.source == "estimate") d.tss else 0.0

	# the part of the engine's walk the board may draw: from its first day
	# through the last open session of the written plan, `plan_end`, rest
	# sessions included. A day inside that span with no session carries the
	# recent daily average, as the engine walks it; the walk past the plan
	# is recent training alone, flat lines that `stride project` answers in
	# numbers, and is never drawn. With no plan ahead the span is empty
	plan_span : List(Db.ProjDay), Str -> List(Db.ProjDay)
	plan_span = |days, plan_end| if (is_date(plan_end)) List.keep_if(days, |d| !(earlier(plan_end, d.day))) else []

	# the most projected days a range draws: 7 for every 30 days it shows,
	# so 7 on 30d, 14 on 60d and 21 on 90d, and the measured days keep at
	# least four fifths of the plot's width
	reach_cap : U64 -> U64
	reach_cap = |range| range * 7 / 30

	# the projected days a range draws out of the plan's span: the span up
	# to the range's cap, whichever ends first
	drawn : List(Db.ProjDay), U64 -> List(Db.ProjDay)
	drawn = |span, range| List.take_first(span, reach_cap(range))

	geom : Ui.Model -> Geom
	geom = |model| {
		take = U64.min(model.range, List.len(model.data))
		measured = List.take_last(model.data, take)
		proj = shown_proj(model)
		data = List.concat(measured, List.map(proj, proj_point))
		days = List.concat(List.take_last(model.days, take), List.map(proj, |d| d.day))
		top = tile_top + tile_h(model) + band_gap + key_band(model)
		{ data, days, n: List.len(data), meas: take, off: List.len(model.data) - take, lo: lo_of(data), hi: hi_of(data), left: Theme.pad_l, top, pw: model.win.w - Theme.pad_l - Theme.pad_r, ph: model.win.h - top - Theme.pad_b }
	}

	# the projected days the plot draws after the measured ones: the range's
	# share of the plan's span the model holds (drawn). A projection
	# continues a plotted series, so a board too short to plot draws none
	shown_proj : Ui.Model -> List(Db.ProjDay)
	shown_proj = |model| if (U64.min(model.range, List.len(model.data)) >= 2) drawn(model.proj, model.range) else []

	# whether the plot marks the event: its day is among the days the range
	# draws. ev_idx indexes the full series, measured and projected, so the
	# range's cut from the front shifts it and the range's share of the
	# projection bounds it
	marks_event : Ui.Model, Geom -> Bool
	marks_event = |model, g| model.ev_found and model.ev_idx >= g.off and model.ev_idx < g.off + g.n

	# a projected day's index in the plot, when `i` is one
	proj_day : Ui.Model, Geom, U64 -> Try(Db.ProjDay, [Measured])
	proj_day = |model, g, i| if (i < g.meas) Err(Measured) else List.get(model.proj, i - g.meas).map_err(|_| Measured)

	# the day cursor as the arrow keys walk it: `back` days before the
	# latest measured day (-1 off), or `ahead` projected days after it
	Cursor : { back : I64, ahead : U64 }

	# one arrow press. Older steps a day back, and from off lands on the
	# latest measured day; Newer steps a day forward, on past the latest
	# measured day into the `projected` days the board draws, and past the
	# last of those turns the cursor off
	step : Cursor, [Older, Newer], U64 -> Cursor
	step = |c, dir, projected|
		match dir {
			Older =>
				if (c.ahead > 0) { back: 0, ahead: c.ahead - 1 }
				else if (c.back < 0) { back: 0, ahead: 0 }
				else { back: c.back + 1, ahead: 0 }
			Newer =>
				if (c.back > 0) { back: c.back - 1, ahead: 0 }
				else if (c.back == 0 and c.ahead < projected) { back: 0, ahead: c.ahead + 1 }
				else { back: -1, ahead: 0 }
		}

	# the views that draw the plan's projection: the form board alone, so a
	# cursor on a projected day exists there and nowhere else
	draws_projection : U8 -> Bool
	draws_projection = |view| view == 0

	# the cursor a view holds: a view that draws no projection holds the
	# latest measured day in place of a projected one, so the table never
	# stands on, or reports, a day it does not show
	held : Cursor, U8 -> Cursor
	held = |c, view| if (c.back < 0) { back: -1, ahead: 0 } else if (draws_projection(view)) c else { back: c.back, ahead: 0 }

	# the cursor a day names on `view`: a measured day of the series, or a
	# projected day when the view draws the projection. Any other day is
	# refused with the reason in the athlete's words: not a date, before the
	# series, past the projection's last day, after the series with no plan
	# projected, or a projected day on a view that draws no projection
	cursor_at : Ui.Model, Str, U8 -> Try(Cursor, Str)
	cursor_at = |model, day, view| {
		total = List.len(model.days)
		measured = List.keep_oks(List.map_with_index(model.days, |d, i| { d, i }), |e| if (e.d == day) (U64.to_i64_try(total - 1 - e.i)) else Err(OutOfRange))
		proj = shown_proj(model)
		projected = List.keep_oks(List.map_with_index(proj, |p, i| { p, i }), |e| if (e.p.day == day) Ok(e.i + 1) else Err(Other))
		first = (List.first(model.days)) ?? ""
		last = (List.last(model.days)) ?? ""
		match (List.last(measured), List.first(projected)) {
			(Ok(back), _) => Ok({ back, ahead: 0 })
			(_, Ok(ahead)) => if (draws_projection(view)) Ok({ back: 0, ahead }) else Err("a projected day, and this view draws no projection")
			_ =>
				if !(is_date(day)) {
					Err("not a YYYY-MM-DD date")
				} else if total == 0 {
					Err("no series is loaded")
				} else if earlier(day, first) {
					Err("before the series, which starts ${first}")
				} else if earlier(last, day) {
					match List.last(proj) {
						Ok(p) => Err("past the projection's last day, ${p.day}")
						Err(_) => Err("after the last measured day, ${last}, and no plan is projected")
					}
				} else {
					Err("a day missing from the series")
				}
		}
	}

	# a date in the canonical YYYY-MM-DD form the series stores
	is_date : Str -> Bool
	is_date = |s| {
		b = Str.to_utf8(s)
		digit = |c| c >= '0' and c <= '9'
		List.len(b) == 10 and List.all(List.map_with_index(b, |c, i| if (i == 4 or i == 7) c == '-' else digit(c)), |ok| ok)
	}

	# whether canonical date `a` falls before `b`: for YYYY-MM-DD the byte
	# order is the date order
	earlier : Str, Str -> Bool
	earlier = |a, b| {
		walk = List.fold(
			List.map2(Str.to_utf8(a), Str.to_utf8(b), |x, y| { x, y }),
			Same,
			|acc, p|
				match acc {
					Same => if (p.x < p.y) Before else if (p.x > p.y) After else Same
					_ => acc
				},
		)
		walk == Before
	}

	# the projected day `ahead` days past the latest measured one, clamped
	# to the last the board draws; "" when it draws none
	ahead_day : Ui.Model, U64 -> Str
	ahead_day = |model, ahead| {
		proj = shown_proj(model)
		n = List.len(proj)
		if ahead == 0 or n == 0 {
			""
		} else {
			match List.get(proj, U64.min(ahead, n) - 1) {
				Ok(p) => p.day
				Err(_) => ""
			}
		}
	}

	# the key along the plot's top, for the days a range draws: what the
	# dashed part is and where their loads came from, in the words `stride
	# project` prints (core Load.mix_text). With no day drawn it says why:
	# no open session lies ahead (`plan_end` is ""), or a plan exists and
	# the engine's projection of it could not be read
	key_text : Str, List(Db.ProjDay) -> Str
	key_text = |plan_end, days|
		if (!(List.is_empty(days))) proj_key_text(days)
		else if (plan_end == "") no_plan_text
		else no_forecast_text

	proj_key_text : List(Db.ProjDay) -> Str
	proj_key_text = |days| {
		mix = Load.mix_text(proj_mix(days))
		if (mix == "") "dashed: projected" else "dashed: projected - ${mix}"
	}

	# the forecast check's line under the key (ADR 0022), in the words
	# `stride project` and `stride doctor` print (core Load.check_text);
	# none when the projection carries no check
	check_key_text : Db.ProjCheck -> List(Str)
	check_key_text = |c|
		match c {
			NoCheck => []
			Check(x) => [Load.check_text(x)]
		}

	# the chart draws a forecast over planned sessions only; the event
	# tile's projection, which reads recent training, stands without one
	no_plan_text : Str
	no_plan_text = "no sessions planned ahead, so the chart draws no forecast"

	no_forecast_text : Str
	no_forecast_text = "the forecast could not be worked out - run stride project to see why"

	# the projected stretch of one series as the draw-in has reached it:
	# from the latest measured day through each projected day whose segment
	# starts before `limit`, the index the sweep has drawn up to; none when
	# the board draws no projection
	proj_line : Geom, U8, F32 -> List(Marks.Pt)
	proj_line = |g, sel, limit|
		if g.n <= g.meas or g.meas == 0 {
			[]
		} else {
			List.keep_oks(
				List.map_with_index(g.data, |p, i| { p, i }),
				|e| if (e.i + 1 == g.meas or (e.i >= g.meas and U64.to_f32(e.i) - 1.0 < limit)) Ok({ x: x_at(g, e.i), y: y_at(g, value_of(e.p, sel)) }) else Err(Off),
			)
		}

	# the band at the plot's top the projection key and the forecast check
	# may take: their candidate rows start 4, 22 and 40 px below the top, and
	# each is 11 px tall, so the lowest ends 51 px down
	key_rows_h : F32
	key_rows_h = 52.0

	# the plot draws once the series holds two days and no error stands
	plotted : Ui.Model -> Bool
	plotted = |model| !(model.has_error) and List.len(model.data) >= 2

	# The day axis: the plot's width cut into one slot per day, each day at
	# its slot's centre, so the first and last days stand half a slot in
	# from the plot's edges and a bar a slot wide fits whole at either end.
	slot : Geom -> F32
	slot = |g| if (g.n == 0) g.pw else g.pw / U64.to_f32(g.n)

	x_at : Geom, U64 -> F32
	x_at = |g, i| g.left + slot(g) * (U64.to_f32(i) + 0.5)

	y_at : Geom, F32 -> F32
	y_at = |g, v| g.top + g.ph * (1.0 - (v - g.lo) / (g.hi - g.lo))

	# The key rows' band between the tiles and the plot: a row for an event
	# record the database could not read, one for the projection's key, one
	# for the forecast check when the board draws one, in that order. The
	# plot starts under it, so no line the plot draws crosses their text.
	key_row : F32
	key_row = 18.0

	key_rows : Ui.Model -> U64
	key_rows = |model| {
		key = if (List.any(model.proj_keys, |k| k.r == model.range)) 1 else 0
		check =
			match model.proj_check {
				[_] if !(List.is_empty(shown_proj(model))) => 1
				_ => 0
			}
		warn = if (model.ev_warn_found) 1 else 0
		warn + key + check
	}

	# the top of a key row: the warning's first, then the key's, then the
	# check's, each on the next row the band holds
	key_row_y : Ui.Model, Geom, [Warn, Key, Check] -> F32
	key_row_y = |model, g, row| {
		warn = if (model.ev_warn_found) 1.0 else 0.0
		key = if (List.any(model.proj_keys, |k| k.r == model.range)) 1.0 else 0.0
		before = match row {
			Warn => 0.0
			Key => warn
			Check => warn + key
		}
		g.top - key_band(model) + 3.0 + before * key_row
	}

	key_band : Ui.Model -> F32
	key_band = |model| {
		n = key_rows(model)
		if (n == 0) 0.0 else U64.to_f32(n) * key_row + 6.0
	}

	# the key band's rectangle, from the plot's left to the content's right edge
	key_box : Ui.Model, Geom -> Labels.Rect
	key_box = |model, g| { x: g.left, y: g.top - key_band(model), w: Theme.right_edge(model.win.w) - g.left, h: key_band(model) }

	plot_box : Geom -> Labels.Rect
	plot_box = |g| { x: g.left, y: g.top, w: g.pw, h: g.ph }
	# daily load as a rug in its OWN scale along the bottom band, never on
	# the fitness/form axis: load peaks well above 50 and would rocket off
	# the top if it shared the axis. One bar per day with load, centred on
	# its day and as wide as every other bar, measured and planned alike, a
	# little narrower than its slot so every bar, the first and last
	# included, lies whole inside the plot. A projected day's bar is
	# `planned`, on the same scale, and only a day a planned session carries
	# a load on has one (bar_load); a day of no load draws none.
	bar_w : Geom -> F32
	bar_w = |g| F32.max(1.5, slot(g) - 1.4)

	bars : Geom -> List({ day : Str, box : Labels.Rect, planned : Bool })
	bars = |g| {
		bw = bar_w(g)
		tss_max = F32.max(1.0, List.fold(g.data, 1.0, |acc, p| F32.max(acc, p.tss)))
		base = g.top + g.ph
		band = g.ph * rug_share
		List.keep_oks(
			List.map_with_index(g.data, |p, i| { p, i }),
			|e|
				if e.p.tss > 0.0 {
					bh = (e.p.tss / tss_max) * band
					x0 = x_at(g, e.i) - bw / 2.0
					Ok({ day: (List.get(g.days, e.i)) ?? "", box: { x: x0, y: base - bh, w: bw, h: bh }, planned: e.i >= g.meas })
				} else {
					Err(Rest)
				},
		)
	}

	# the three series as segments, for labels to keep clear of
	series_segs : Geom -> List(Labels.Seg)
	series_segs = |g|
		List.join(
			List.map(
				[0.U8, 1, 2],
				|sel| List.keep_oks(
					List.map_with_index(g.data, |p, i| { p, i }),
					|e| match List.get(g.data, e.i + 1) {
						Ok(nx) => Ok({ x0: x_at(g, e.i), y0: y_at(g, value_of(e.p, sel)), x1: x_at(g, e.i + 1), y1: y_at(g, value_of(nx, sel)) })
						Err(_) => Err(End)
					},
				),
			),
		)

	# which range is live: three chips, the active one filled
	range_chips : Ui.Model -> List({ box : Labels.Rect, on : Bool, r : U64, p : Text.Prepared })
	range_chips = |model| List.map_with_index(model.subs, |s, i| { box: Theme.range_box(model.win.w, i), on: s.r == model.range, r: s.r, p: s.chip })

	# the form verdict, worn as a status chip: the same TSB the teal line
	# ends on, said in the CLI summary's words (core.Load), so the board
	# answers "how am I?" before any axis does. Wide enough for the longest
	# of them, "modeled fatigue building", beside the color dot.
	verdict_box : F32 -> Labels.Rect
	verdict_box = |win_w| { x: Theme.status_x(win_w), y: Theme.chip_top, w: Theme.status_w, h: Theme.chip_bottom - Theme.chip_top }

	# the zero rule's caption spots: along the rule just above it, at its
	# right end, its left end, then stepping inward from the right; then
	# just past the rule's right end; then, when the rule runs inside the
	# load rug, the same row lifted in three steps to just above the
	# tallest bar, which no bar reaches. The placer takes the first spot
	# clear of every load bar and label and, among those, one no series
	# crosses.
	zero_spots : Geom -> List(Scene.Anchor)
	zero_spots = |g| {
		zy = y_at(g, 0.0)
		right = g.left + g.pw - 6.0
		along = |y| List.concat([{ x: right, y, align: Right }, { x: g.left + 6.0, y, align: Left }], List.map([1, 2, 3, 4, 5], |k| { x: right - g.pw * U64.to_f32(k) / 6.0, y, align: Right }))
		lift = F32.max(0.0, zy - 16.0 - (g.top + g.ph * (1.0 - rug_share) - 13.0))
		raised = if (lift > 0.0) List.join(List.map([1, 2, 3], |j| along(zy - 16.0 - lift * U64.to_f32(j) / 3.0))) else []
		List.join([along(zy - 16.0), [{ x: g.left + g.pw + 8.0, y: zy - 6.0, align: Left }], raised])
	}

	# the share of the plot's height the load rug's tallest bar takes
	rug_share : F32
	rug_share = 0.22

	# the series index the crosshair reads: the parked cursor (arrows or a
	# directive), counting days back from the latest measured day or
	# projected days on past it, held to the days the board draws; else the
	# pointer while it is inside the plot, projected days included. A pointer
	# that moves un-parks the cursor (update!), so a resting one never hides
	# the day a directive or an arrow parked on
	hovered : Ui.Model, Geom -> Try(U64, [NoHover])
	hovered = |model, g| {
		hi_idx = g.n - 1
		last_meas = if (g.meas == 0) 0 else g.meas - 1
		mouse_sel = model.mouse_in and model.mouse_x >= g.left and model.mouse_x <= g.left + g.pw
		cur_back = if (model.cursor < 0) (0.U64) else match I64.to_u64_try(model.cursor) {
			Ok(c) => if (c > last_meas) (last_meas) else c
			Err(_) => 0.U64
		}
		if model.cursor >= 0 {
			if (model.cursor_ahead > 0) Ok(U64.min(last_meas + model.cursor_ahead, hi_idx)) else Ok(last_meas - cur_back)
		} else if mouse_sel {
			Ok(clamp_idx((model.mouse_x - g.left) / slot(g) - 0.5, hi_idx))
		} else {
			Err(NoHover)
		}
	}

	# the crosshair's card: date header, a colored row per series, then
	# what was actually done that day, wrapped by the shared rule at a 6.7px
	# glyph budget, up to four lines and cut past them; flipped left when
	# the cursor nears the right edge. A projected day says so in its
	# header and names where its load came from (planned_load_row); it
	# carries no done line, since nothing on it has been done yet.
	tip_card : Ui.Model, Geom, U64, Db.Point, Scene.Measure -> { box : Labels.Rect, lines : List(Labels.Label(Scene.Item)) }
	tip_card = |model, g, i, hp, measure| {
		hx = x_at(g, i)
		day = (List.get(g.days, i)) ?? ""
		tip_w = 240.0
		planned = proj_day(model, g, i)
		note_lines =
			match planned {
				Ok(_) => []
				Err(_) => Wrap.fit(Db.note_for(model.day_notes, day), Wrap.cols_for(tip_w - 20.0, 6.7), 4)
			}
		tip_h = 107.0 + U64.to_f32(List.len(note_lines)) * 14.0 + 9.0
		tip_x = if (hx + 14.0 + tip_w > g.left + g.pw) (hx - 14.0 - tip_w) else hx + 14.0
		# under the band the key and the forecast check take (key_rows_h),
		# which every plotted board carries, for a measured day as for a
		# projected one: a card beside a measured day near the projection
		# spans the column the key starts in
		tip_y = g.top + key_rows_h + 8.0
		box = { x: tip_x, y: tip_y, w: tip_w, h: tip_h }
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, box)
		load_row = match planned {
			Ok(pd) => planned_load_row(pd)
			Err(_) => { lbl: "Load", v: Db.load_text(hp.tss) }
		}
		head = match planned {
			Ok(_) => "${day} projected"
			Err(_) => day
		}
		rows = [
			{ lbl: "Fitness", v: Db.reading(hp.ctl), c: Theme.ctl_c },
			{ lbl: "Fatigue", v: Db.reading(hp.atl), c: Theme.atl_c },
			{ lbl: "Form", v: Db.reading(hp.tsb), c: Theme.tsb_c },
			{ lbl: load_row.lbl, v: load_row.v, c: Theme.ink_muted },
		]
		row_lines = List.join(
			List.map_with_index(
				rows,
				|r, ri| {
					ry = tip_y + 28.0 + U64.to_f32(ri) * 19.0
					[fix(Scene.data(r.lbl, 12.0, r.c), tip_x + 10.0, ry, Left), fix(Scene.data(r.v, 12.0, Theme.ink), tip_x + tip_w - 10.0, ry, Right)]
				},
			),
		)
		notes = List.map_with_index(note_lines, |ln, li| fix(Scene.data(ln, 11.0, Theme.ink_faint), tip_x + 10.0, tip_y + 107.0 + U64.to_f32(li) * 14.0, Left))
		{ box, lines: List.join([[fix(Scene.data(head, 12.0, Theme.ink), tip_x + 10.0, tip_y + 8.0, Left)], row_lines, notes]) }
	}

	# a projected day's load row as the card reads it, named by where the
	# load came from: a target's planned load, an estimate from the
	# athlete's history, the recent daily average on a day with nothing
	# planned, a rest session, or no estimate when the history is missing
	planned_load_row : Db.ProjDay -> { lbl : Str, v : Str }
	planned_load_row = |pd|
		if (pd.source == "estimate") { lbl: "Estimated load", v: Db.fmt_f(pd.tss) }
		else if (pd.source == "habit") { lbl: "Recent daily avg", v: Db.fmt_f(pd.tss) }
		else if (pd.source == "rest") { lbl: "Planned load", v: "rest" }
		else if (pd.source == "none") { lbl: "Planned load", v: "no estimate" }
		else { lbl: "Planned load", v: Db.fmt_f(pd.tss) }

	# ── every string the view writes, placed ───────────────────────────────
	# Fixed text first: the chips, the tiles and the event tile, the
	# subtitle, the axes, the stale note. Then the kept labels in priority
	# order: the line-end values, the event warning, the zero rule's caption
	# and the projection's key, each trying its spots and never dropped.
	# Last the labels that may drop: the event marker's name, which the
	# event tile also carries, and the key hint, which yields its row to
	# the stale note when a face is too wide for both.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), obstacles(model, measure))

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	prio_end : U64
	prio_end = 1

	prio_warn : U64
	prio_warn = 2

	prio_zero : U64
	prio_zero = 3

	prio_key : U64
	prio_key = 4

	prio_event : U64
	prio_event = 5

	prio_hint : U64
	prio_hint = 6

	# the forecast check's line, placed after every other label: it
	# yields to the key it sits under and to the event marker
	prio_check : U64
	prio_check = 7

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		g = geom(model)
		verdict = match List.last(model.data) {
			Ok(lp) => {
				band = Hud.form_band(lp.tsb)
				[fix(Scene.data(band.label, 12.0, band.c), (verdict_box(win_w)).x + 26.0, 69.0, Left, verdict_box(win_w))]
			}
			Err(_) => []
		}
		# a KPI card's number on its top padding, its caption on its bottom
		# padding, so every card in the row keeps tile_pad above its first
		# line and below its last
		cap_y = tile_top + tile_h(model) - tile_pad - cap_size
		tiles = List.join(
			List.map_with_index(
				if (List.is_empty(model.data)) [] else model.kpis,
				|k, i| [
					fix(Scene.prepared(k.v, kpi_value(model.data, k.sel), kpi_size, Data, sel_color(k.sel)), tile_text_x(win_w, i), tile_top + tile_pad, Left, tile_box(model, i)),
					fix(Scene.prepared(k.cap, kpi_caption(k.sel), cap_size, Prose, ink_faint), tile_text_x(win_w, i), cap_y, Left, tile_box(model, i)),
				],
			),
		)
		# the event tile: its lines stacked tile_line_gap apart from the
		# card's top padding (ev_stack)
		ev_box = tile_box(model, 3)
		ev_x = tile_text_x(win_w, 3)
		stack = ev_stack(model)
		ev_tile = List.map2(stack, stack_tops(tile_top + tile_pad, List.map(stack, |l| l.t.size)), |l, y| fix(Scene.txt(l.t, Prose, l.c), ev_x, y, Left, ev_box))
		chips = List.map(range_chips(model), |c| fix(Scene.prepared(c.p, "${U64.to_str(c.r)}d", 12.0, Data, if (c.on) Theme.ink else ink_muted), c.box.x + c.box.w / 2.0, 68.0, Center, c.box))
		# the subtitle clears the legend's third label, "form", and names the
		# series' last day, so a board with no day carries none
		sub = List.keep_oks(model.subs, |s| if (s.r == model.range and !(List.is_empty(model.days))) Ok(fix(Scene.prepared(s.p, sub_text(s.r, as_of(model.days)), 15.0, Prose, ink_muted), 330.0, 70.0, Left, panel)) else Err(Other))
		# an event the database could not read says so on the key band's first
		# row, right first: the header rows belong to the pills and chips
		warn =
			if model.ev_warn_found {
				[Scene.kept(measure, Scene.txt(model.ev_warn, Prose, Theme.atl_c), [{ x: Theme.right_edge(model.win.w), y: key_row_y(model, g, Warn), align: Right }, { x: g.left + 6.0, y: key_row_y(model, g, Warn), align: Left }], prio_warn, key_box(model, g))]
			} else {
				[]
			}
		# bottom-right status corner, mirroring the hint line
		stale = if (model.stale_found) [fix(Scene.prepared(model.stale, stale_text(model.days), 13.0, Prose, ink_faint), win_w - 40.0, win_h - 30.0, Right, panel)] else []
		body =
			if model.has_error {
				[fix(Scene.txt(model.status, Prose, Theme.atl_c), 36.0, g.top + 20.0, Left, panel)]
			} else if Chrome.unscored(model) {
				[fix(Scene.prose(Chrome.no_scored_text, 16.0, ink_muted), 36.0, g.top + 20.0, Left, panel)]
			} else if List.is_empty(model.data) {
				[fix(Scene.prepared(model.empty, empty_text, 16.0, Prose, ink_muted), 36.0, g.top + 20.0, Left, panel)]
			} else if List.len(model.data) < 2 {
				[fix(Scene.prose(one_day_text, 16.0, ink_muted), 36.0, g.top + 20.0, Left, panel)]
			} else {
				# the key hint shares the footer row with the stale note, and gives
				# it the row in a face too wide for both
				List.append(plot_texts(model, measure, g), Scene.free(measure, Scene.prepared(model.hint, hint_text, 13.0, Prose, ink_faint), [{ x: Theme.edge_l, y: win_h - 30.0, align: Left }], prio_hint, panel))
			}
		List.join([verdict, tiles, ev_tile, chips, sub, warn, stale, body])
	}

	# The days the date labels name, oldest first, for a board of n days:
	# every day on a board of seven or fewer; else four to seven labels the
	# same number of whole days apart, the last on the board's last day,
	# picking the count that leaves the fewest days unlabelled before the
	# first, six first among equals, so the labels span the whole board. A
	# span with no such divisor, a prime number of days, leaves the first
	# label that many days in, at most two on every range's board.
	date_idxs : U64 -> List(U64)
	date_idxs = |n|
		if n <= 7 {
			List.map_with_index(List.repeat({}, n), |_u, i| i)
		} else {
			span = n - 1
			fit = |c| { c, gap: span // (c - 1), left: span - (span // (c - 1)) * (c - 1) }
			best = List.fold(List.map([5.U64, 4, 6, 3], |g| fit(g + 1)), fit(6), |a, f| if (f.left < a.left) f else a)
			List.map_with_index(List.repeat({}, best.c), |_u, k| best.left + k * best.gap)
		}

	plot_texts : Ui.Model, Scene.Measure, Geom -> List(Labels.Label(Scene.Item))
	plot_texts = |model, measure, g| {
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, panel)
		# only the gridlines the computed range contains: the prepared set
		# spans -30..100, which covers the common PMC window; a value outside
		# it plots fine but gets no gridline
		ylabels = List.keep_oks(model.ylabels, |yl| if (yl.v >= g.lo and yl.v <= g.hi) Ok(fix(Scene.prepared(yl.p, y_text(F32.round_to_i64_try(yl.v) ?? 0), 12.0, Data, ink_faint), Theme.edge_l, y_at(g, yl.v) - 8.0, Left)) else Err(Off))
		# the date labels under the plot, the same number of days apart (date_idxs)
		date_idx = date_idxs(g.n)
		dates = List.keep_oks(
			date_idx,
			|di| {
				match List.get(g.days, di) {
					Ok(d) => Ok(fix(Scene.data(Str.drop_first_bytes(d, 5) ?? d, 11.0, ink_faint), x_at(g, di), g.top + g.ph + 8.0, Center))
					Err(_) => Err(NoDay)
				}
			},
		)
		# The values the lines end on, spread so none overlaps the next: the
		# projection's last day when the board draws one, else the latest
		# measured day. They stand in a column right-aligned on the content's
		# right edge (Theme.right_edge), a value too wide to clear the plot
		# there starts just past the plot instead, and in a face too wide for
		# that it ends on the panel's edge. The labels are prepared per range,
		# since each range draws its own share of the projection.
		last = last_point(g.data)
		range_ends = List.keep_if(model.ends, |e| e.r == model.range)
		tops = end_tops(List.map(range_ends, |e| y_at(g, value_of(last, e.sel)) - 7.0), 15.0)
		ex2 = g.left + g.pw + 8.0
		edge = Theme.right_edge(model.win.w)
		ends = List.map2(
			range_ends,
			tops,
			|e, top| {
				it = Scene.prepared(e.p, end_text(g.data, e.sel), 13.0, Data, sel_color(e.sel))
				past = [{ x: ex2, y: top, align: Left }, { x: panel.x + panel.w, y: top, align: Right }]
				spots = if (edge - Scene.width(measure, it) >= ex2) List.concat([{ x: edge, y: top, align: Right }], past) else past
				Scene.kept(measure, it, spots, prio_end, panel)
			},
		)
		zero = Scene.kept(measure, Scene.prepared(model.zero_note, zero_text, 11.0, Prose, ink_faint), zero_spots(g), prio_zero, panel)
		# the projection's key in the band over the plot, naming the days the
		# range being viewed draws: just past the last measured day, else the
		# plot's right end. A board drawing no projection says so at the
		# plot's right end
		kb = key_box(model, g)
		key =
			match List.first(List.keep_if(model.proj_keys, |k| k.r == model.range)) {
				Ok(k) => {
					kx = x_at(g, g.meas - 1) + 8.0
					rx = Theme.right_edge(model.win.w)
					spots = if (g.n > g.meas) [{ x: kx, y: key_row_y(model, g, Key), align: Left }, { x: rx, y: key_row_y(model, g, Key), align: Right }] else [{ x: rx, y: key_row_y(model, g, Key), align: Right }]
					[Scene.kept(measure, Scene.txt(k.t, Prose, ink_faint), spots, prio_key, kb)]
				}
				_ => []
			}
		# the forecast check on the band's second row, at the same two ends
		check =
			match model.proj_check {
				[t] if g.n > g.meas => {
					kx = x_at(g, g.meas - 1) + 8.0
					rx = Theme.right_edge(model.win.w)
					[Scene.kept(measure, Scene.txt(t, Prose, ink_faint), [{ x: kx, y: key_row_y(model, g, Check), align: Left }, { x: rx, y: key_row_y(model, g, Check), align: Right }], prio_check, kb)]
				}
				_ => []
			}
		# the event marker's name beside its dashed line, left first. ev_idx
		# indexes the full series, so it shifts by the days the range cut,
		# and an event past the days the range draws has no marker.
		event =
			if marks_event(model, g) {
				ex = x_at(g, model.ev_idx - g.off)
				[Scene.free(measure, Scene.txt(model.ev_label, Prose, ink_muted), [{ x: ex - 6.0, y: g.top + 4.0, align: Right }, { x: ex + 6.0, y: g.top + 4.0, align: Left }], prio_event, plot_box(g))]
			} else {
				[]
			}
		List.join([ylabels, dates, ends, [zero], key, check, event])
	}

	# what the board's labels keep off: the chrome, the chips, the tiles and
	# the load bars, and the three series lines
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		shapes = List.join([Chrome.boxes(model, measure), List.map(range_chips(model), |c| c.box), [verdict_box(model.win.w)], List.map(tiles_shown(model), |i| tile_box(model, i))])
		if plotted(model) {
			g = geom(model)
			{ boxes: List.concat(shapes, List.map(bars(g), |b| b.box)), segs: series_segs(g) }
		} else {
			{ boxes: shapes, segs: [] }
		}
	}

	# the shapes no text may cover but its own: the pills, the chips, the
	# tiles and every load bar
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		shapes = List.join([
			Chrome.marks(model),
			List.map(range_chips(model), |c| { key: "the ${U64.to_str(c.r)}d chip", box: c.box }),
			if (List.is_empty(model.data)) [] else [{ key: "the form chip", box: verdict_box(model.win.w) }],
			List.map(tiles_shown(model), |i| { key: "tile ${U64.to_str(i + 1)}", box: tile_box(model, i) }),
		])
		if (plotted(model)) List.concat(shapes, List.map(bars(geom(model)), |b| { key: if (b.planned) "the planned load bar on ${b.day}" else "the load bar on ${b.day}", box: b.box })) else shapes
	}

	# the zero rule's caption sits on a backing chip, a card zero_pad wider
	# than its text on every side, when a series line runs through that card:
	# a line drawn just under or over the text's box still meets its glyphs,
	# since a stroke has width and the glyphs reach the box's edges. That
	# happens when the form line crosses the rule along its whole length and
	# every spot is crossed; a caption no line comes near stands bare
	zero_chip : Ui.Model, List(Labels.Placed(Scene.Item)) -> List(Marks.Shape)
	zero_chip = |model, placed|
		if plotted(model) {
			segs = series_segs(geom(model))
			match List.find_first(placed, |p| p.item.text == zero_text) {
				Ok(p) if List.any(segs, |s| Labels.crosses(chip_box(p.box), s)) => Marks.card(chip_box(p.box))
				_ => []
			}
		} else {
			[]
		}

	# the backing chip around a caption's box
	chip_box : Labels.Rect -> Labels.Rect
	chip_box = |b| { x: b.x - zero_pad, y: b.y - zero_pad, w: b.w + 2.0 * zero_pad, h: b.h + 2.0 * zero_pad }

	zero_pad : F32
	zero_pad = 3.0

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		placed = scene(model, measure)
		Marks.draw!(frame, List.concat(board_shapes(model), zero_chip(model, placed)))
		Scene.draw!(frame, model, placed)
		# hover OR arrow-cursor: the selected day gets a crosshair and dots,
		# and its values print in a card over everything
		if plotted(model) {
			g = geom(model)
			match hovered(model, g) {
				Ok(i) =>
					match List.get(g.data, i) {
						Ok(hp) => {
							card = tip_card(model, g, i, hp, measure)
							Marks.draw!(frame, List.concat(focus_shapes(g, i, hp), Marks.card(card.box)))
							Scene.draw!(frame, model, Labels.place(card.lines, { boxes: [], segs: [] }))
						}
						Err(_) => {}
					}
				Err(_) => {}
			}
		}
		Ok({})
	}

	# the crosshair on the day in focus and a dot on each line there
	focus_shapes : Geom, U64, Db.Point -> List(Marks.Shape)
	focus_shapes = |g, i, hp| {
		hx = x_at(g, i)
		List.join([
			Marks.cursor_v(hx, g.top, g.top + g.ph),
			Marks.dot({ x: hx, y: y_at(g, hp.ctl) }, Data, Theme.ctl_c),
			Marks.dot({ x: hx, y: y_at(g, hp.atl) }, Data, Theme.atl_c),
			Marks.dot({ x: hx, y: y_at(g, hp.tsb) }, Data, Theme.tsb_c),
		])
	}

	# the board's marks under its text: the verdict card and its band's
	# dot, the tile cards, the range chips, and with a plot its grid, the
	# zero line, the load rug (a measured day's bar filled, a planned one's
	# hollow), the area under fitness over the measured days, the event
	# marker and the three lines, each solid over the measured days and
	# dashed over the projection
	board_shapes : Ui.Model -> List(Marks.Shape)
	board_shapes = |model| {
		verdict = match List.last(model.data) {
			Ok(lp) => {
				vb = verdict_box(model.win.w)
				List.concat(Marks.card(vb), Marks.dot({ x: vb.x + 14.0, y: vb.y + 11.0 }, Data, (Hud.form_band(lp.tsb)).c))
			}
			Err(_) => []
		}
		tiles = List.join(List.map(tiles_shown(model), |i| Marks.card(tile_box(model, i))))
		chips = List.join(List.map(range_chips(model), |c| Marks.toggle(c.box, if (c.on) On(Theme.ctl_c) else if (Marks.inside(model.mouse_x, model.mouse_y, c.box)) Hot else Off)))
		List.join([verdict, tiles, chips, if (plotted(model)) plot_shapes(model, geom(model)) else []])
	}

	plot_shapes : Ui.Model, Geom -> List(Marks.Shape)
	plot_shapes = |model, g| {
		x_max = g.left + g.pw
		zy = y_at(g, 0.0)
		grid = List.join(List.map(List.keep_if(model.ylabels, |yl| yl.v >= g.lo and yl.v <= g.hi), |yl| Marks.grid_h(g.left, x_max, y_at(g, yl.v))))
		rug = Marks.batched(List.join(List.map(bars(g), |b| if (b.planned) Marks.bar_outline(b.box, Color.with_alpha(Theme.ink_muted, Theme.a_dim)) else Marks.bar(b.box, Color.with_alpha(Theme.ink_muted, Theme.a_rug), Up))))
		measured = List.take_first(g.data, g.meas)
		area = Marks.area(List.map_with_index(measured, |p, i| { x: x_at(g, i), y: y_at(g, p.ctl) }), zy, Color.with_alpha(Theme.ctl_c, Theme.a_area))
		event = if (marks_event(model, g)) Marks.marker_v(x_at(g, model.ev_idx - g.off), g.top, g.top + g.ph) else []
		# the draw-in: for half a second after arriving on this view, each
		# series sweeps left to right, a segment drawn once the eased sweep
		# reaches its start
		age_in = model.tick - model.view_anim
		sweep = if (model.view_anim == 0 or age_in >= 30) (1.0) else {
			p = U64.to_f32(age_in) / 30.0
			1.0 - (1.0 - p) * (1.0 - p)
		}
		limit = sweep * U64.to_f32(g.n - 1)
		series = |sel, col|
			List.concat(
				Marks.line(List.keep_oks(List.map_with_index(measured, |p, i| { p, i }), |e| if (e.i == 0 or U64.to_f32(e.i) - 1.0 < limit) Ok({ x: x_at(g, e.i), y: y_at(g, value_of(e.p, sel)) }) else Err(Unswept)), col),
				Marks.dashed(proj_line(g, sel, limit), col),
			)
		List.join([grid, Marks.ref(zy, g.left, x_max, []), rug, area, event, series(2, Theme.tsb_c), series(1, Theme.atl_c), series(0, Theme.ctl_c)])
	}
}

# the tile row spans the content's two edges at every width, its text
# tile_pad inside each card
expect List.all([980.0, 1470.0, 2560.0], |w| (Board.tile_x(w, 0) - Theme.edge_l).abs() < 0.01 and (Board.tile_x(w, 3) + Board.tile_w(w) - Theme.right_edge(w)).abs() < 0.01 and List.all([0.U64, 1, 2, 3], |i| Board.tile_text_x(w, i) - Board.tile_x(w, i) == Board.tile_pad))
# an event line cut to ev_room fits the narrowest card, and a stack's lines
# stand one gap apart, its height their sizes and the gaps between them
expect (Board.ev_room + 2.0 * Board.tile_pad - Board.tile_w(980.0)).abs() < 0.01
	and Board.stack_tops(100.0, [14.0, 11.0, 10.0]) == [100.0, 100.0 + 14.0 + Board.tile_line_gap, 100.0 + 25.0 + 2.0 * Board.tile_line_gap]
	and Board.stack_h([14.0, 11.0, 10.0]) == 35.0 + 2.0 * Board.tile_line_gap
	and Board.stack_h([]) == 0.0
expect Board.ev_title("Tour de Chi (62/100/150mi options)", 28) == "Tour de Chi (62/100/150mi..."
expect Board.ev_title("no event planned", 28) == "no event planned"

# the line is cut by the font's own measure: on the stub font (one unit per
# glyph per unit of size, one unit between) a size-10 line holds eighteen
# glyphs in ev_room, so a long name ends in "...", a short name passes whole,
# a suffix survives the cut, and one long word is cut inside the room
expect Board.ev_line(Text.font_stub, "Tour de Chi (62/100/150mi options)", "", 10.0) == "Tour de Chi..."
expect Board.ev_line(Text.font_stub, "no event planned", "", 10.0) == "no event planned"
expect Board.ev_line(Text.font_stub, "Tour de Chi (62/100/150mi options)", " done, 3d ago", 10.0) == "T... done, 3d ago"
expect {
	word = Board.ev_line(Text.font_stub, "Supercalifragilisticexpialidocious", "", 10.0)
	Str.ends_with(word, "...") and Text.font_stub.measure({ text: word, size: 10.0, spacing: Text.default_spacing }).width <= Board.ev_room
}

# end labels: two that want nearly the same height are pushed apart by the
# gap, the upper one keeping its place; labels already apart stay put; the
# answer keeps the order the labels came in
expect Board.end_tops([100.0, 98.0, 200.0], 15.0) == [113.0, 98.0, 200.0]
expect Board.end_tops([50.0, 100.0, 150.0], 15.0) == [50.0, 100.0, 150.0]
expect Board.end_tops([100.0, 100.0, 100.0], 15.0) == [100.0, 115.0, 130.0]

# a name that fits stays one line; a longer one packs whole words into two
# lines, each within ev_room, and only overflow past the second ends in "..."
expect Board.ev_lines(Text.font_stub, "no event planned", 10.0) == ["no event planned"]
expect {
	ls = Board.ev_lines(Text.font_stub, "Tour de Chi (62/100/150mi options)", 10.0)
	List.len(ls) == 2 and List.all(ls, |l| Text.font_stub.measure({ text: l, size: 10.0, spacing: Text.default_spacing }).width <= Board.ev_room)
}
expect Str.ends_with(Str.join_with(Board.ev_lines(Text.font_stub, "one two three four five six seven eight nine ten eleven twelve thirteen", 10.0), " "), "...")

# the projection names where it ends - the event only when the projection
# reaches it - and how much of it was estimated from the athlete's history
proj_day_of : Str, F32, Bool, Str -> Db.ProjDay
proj_day_of = |day, tss, known, source| { day, ctl: 1.0, atl: 1.0, tsb: 0.0, tss, known, source }

prose_plan : List(Db.ProjDay)
prose_plan = List.concat(List.repeat(proj_day_of("2026-12-01", 60.0, Bool.True, "estimate"), 30), [proj_day_of("2026-12-02", 0.0, Bool.True, "rest"), proj_day_of("2026-12-03", 45.0, Bool.True, "habit")])

expect Board.proj_lines("2026-11-08", "2027-06-26", { ok: Bool.True, ctl: 46.0, tsb: 14.3, considered: 4, projected: 1, days: prose_plan, check: NoCheck }) == ["11-08: fitness 46.0, form 14.3", "plan's last day, 31 days estimated"]
expect Board.proj_lines("2027-06-26", "2027-06-26", { ok: Bool.True, ctl: 52.5, tsb: -3.2, considered: 2, projected: 2, days: [proj_day_of("2027-06-25", 80.0, Bool.True, "target"), proj_day_of("2027-06-26", 0.0, Bool.True, "rest")], check: NoCheck }) == ["06-26: fitness 52.5, form -3.2", "event day, all from targets"]
expect Board.proj_lines("2027-06-26", "2027-06-26", { ok: Bool.True, ctl: 52.5, tsb: -3.2, considered: 2, projected: 0, days: [proj_day_of("2027-06-25", 0.0, Bool.False, "none"), proj_day_of("2027-06-26", 40.0, Bool.True, "habit")], check: NoCheck }) == ["06-26: fitness 52.5, form -3.2", "event day, 1 day with no estimate"]
expect Board.proj_lines("2026-11-08", "2027-06-26", { ok: Bool.False, ctl: 0.0, tsb: 0.0, considered: 0, projected: 0, days: [], check: NoCheck }) == []
expect Board.proj_lines("", "", { ok: Bool.True, ctl: 1.0, tsb: 1.0, considered: 1, projected: 1, days: [], check: NoCheck }) == []
# the plan ending 2026-12-15 short of a June event reads the numbers `stride
# project 2026-12-15` returns, in the text `stride events` prints beside
# "plan's last day 2026-12-15" for them (pinned in the e2e suite)
expect Board.proj_lines("2026-12-15", "2027-06-26", { ok: Bool.True, ctl: 54.94, tsb: 1.26, considered: 20, projected: 16, days: List.concat(List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 16), List.repeat(proj_day_of("2026-12-02", 50.0, Bool.True, "estimate"), 4)), check: NoCheck }) == ["12-15: fitness 54.9, form 1.3", "plan's last day, 4 days estimated"]

# the event tile reads the projection to the event's own date when an event
# is ahead, however far past the plot it lies, and the plan's last day when
# none is
expect {
	plan_p = { ok: Bool.True, ctl: 54.94, tsb: 1.26, considered: 20, projected: 16, days: List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 20), check: NoCheck }
	event_p = { ok: Bool.True, ctl: 61.4, tsb: 3.6, considered: 20, projected: 16, days: List.concat(List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 20), List.repeat(proj_day_of("2027-01-01", 45.0, Bool.True, "habit"), 192)), check: NoCheck }
	Board.tile_lines("2027-06-26", "2026-12-15", plan_p, event_p) == ["06-26: fitness 61.4, form 3.6", "event day, 192 days estimated"]
		and Board.tile_lines("", "2026-12-15", plan_p, event_p) == ["12-15: fitness 54.9, form 1.3", "plan's last day, all from targets"]
		and Board.tile_lines("2027-06-26", "2026-12-15", plan_p, { ..event_p, ok: Bool.False }) == []
}

# the zero rule's caption keeps the right end of the rule unless a series
# crosses it there and the left end is clear; a series along the whole rule
# sends it past the rule's right end; a load bar under the right end sends
# it left, and with both ends under bars it steps inward to the first clear
# spot
expect {
	g = { data: [], days: [], n: 30, meas: 30, off: 0, lo: -10.0, hi: 70.0, left: 64.0, top: 182.0, pw: 830.0, ph: 362.0 }
	caption = { w: 55.0, h: 11.0, spots: List.map(Board.zero_spots(g), |a| { x: Labels.left_of(a.x, 55.0, a.align), y: a.y }), prio: 0, keep: Bool.True, region: { x: 16.0, y: 16.0, w: 948.0, h: 568.0 }, item: {} }
	at = |obs| List.map(Labels.place([caption], obs), |p| p.box.x)
	zy = Board.y_at(g, 0.0)
	right_x = 64.0 + 830.0 - 6.0 - 55.0
	across_right = { x0: right_x, y0: zy - 10.0, x1: 894.0, y1: zy - 10.0 }
	bar = |x| { x, y: zy - 30.0, w: 26.0, h: 400.0 }
	at({ boxes: [], segs: [] }) == [right_x]
		and at({ boxes: [], segs: [across_right] }) == [70.0]
		and at({ boxes: [], segs: [{ x0: 64.0, y0: zy - 10.0, x1: 894.0, y1: zy - 10.0 }] }) == [902.0]
		and at({ boxes: [bar(870.0)], segs: [] }) == [70.0]
		and at({ boxes: [bar(870.0), bar(80.0)], segs: [] }) == [64.0 + 830.0 - 6.0 - 830.0 / 6.0 - 55.0]
}

# the key names the dashed part and where its days' loads came from, in
# the words `stride project` prints; a projected day's card names its
# load by its source, and never prints a load for a day nothing could
# estimate
expect Board.proj_key_text(prose_plan) == "dashed: projected - 30 estimated from your history, 1 from your recent training, 1 rest"
expect Board.proj_key_text([proj_day_of("2026-12-01", 80.0, Bool.True, "target"), proj_day_of("2026-12-02", 0.0, Bool.False, "none")]) == "dashed: projected - 1 from a target, 1 with nothing to estimate from"
expect Board.proj_key_text([]) == "dashed: projected"
# the forecast check's line is the line the CLI prints, and no check is no line
expect Board.check_key_text(Check({ known: Bool.True, weeks: 8, through: "2026-11-08", days_out: 14, mae: 2.14, unchanged: 2.08 })) == ["8 weeks to 11-08, 2 weeks out: fitness forecast off by 2.1 on average, 2.1 if fitness stayed put"]
expect Board.check_key_text(Check({ known: Bool.False, weeks: 8, through: "", days_out: 14, mae: 0.0, unchanged: 0.0 })) == ["too little history yet to check the forecast at 2 weeks out"]
expect List.is_empty(Board.check_key_text(NoCheck))
expect Board.planned_load_row(proj_day_of("2026-12-01", 45.0, Bool.True, "target")) == { lbl: "Planned load", v: "45.0" }
expect Board.planned_load_row(proj_day_of("2026-12-01", 62.5, Bool.True, "estimate")) == { lbl: "Estimated load", v: "62.5" }
expect Board.planned_load_row(proj_day_of("2026-12-01", 41.2, Bool.True, "habit")) == { lbl: "Recent daily avg", v: "41.2" }
expect Board.planned_load_row(proj_day_of("2026-12-01", 0.0, Bool.True, "rest")) == { lbl: "Planned load", v: "rest" }
expect Board.planned_load_row(proj_day_of("2026-12-01", 0.0, Bool.False, "none")) == { lbl: "Planned load", v: "no estimate" }

# a walk from 2026-12-02 as the engine returns it, one day per source
walk_of : List(Str) -> List(Db.ProjDay)
walk_of = |sources| List.map_with_index(sources, |s, i| proj_day_of(if (i < 30) "2026-12-${if (i < 8) "0" else ""}${U64.to_str(i + 2)}" else "2027-01-${if (i < 39) "0" else ""}${U64.to_str(i - 29)}", if (s == "rest" or s == "none") 0.0 else 50.0, s != "none", s))

# a month of the engine's walk: a planned session every other day from
# 12-03, the days between carrying the recent daily average, and past the
# plan's last session on 12-31 the recent daily average alone
month : List(Db.ProjDay)
month = walk_of(List.concat(List.map_with_index(List.repeat("", 30), |_s, i| if (i % 2 == 1) "target" else "habit"), List.repeat("habit", 20)))

# each range draws at most a week for every 30 days it shows
expect List.map([30.U64, 60, 90], Board.reach_cap) == [7, 14, 21]

# the plan ends before the cap: a range draws through the plan's last
# session and stops there, however far the engine walked
expect {
	span = Board.plan_span(month, "2026-12-11")
	days = |r| List.map(Board.drawn(span, r), |d| d.day)
	List.len(span) == 10
		and List.len(month) == 50
		and List.last(days(30)) == Ok("2026-12-08")
		and List.len(days(30)) == 7
		and List.last(days(60)) == Ok("2026-12-11")
		and days(90) == days(60)
}

# the plan ends after the cap: each range stops at its cap
expect {
	span = Board.plan_span(month, "2026-12-31")
	ends = List.map([30.U64, 60, 90], |r| List.last(List.map(Board.drawn(span, r), |d| d.day)))
	List.len(span) == 30 and ends == [Ok("2026-12-08"), Ok("2026-12-15"), Ok("2026-12-22")]
}

# no plan ahead, or a plan that ended before the walk began, draws no
# projection, and the key says so
expect List.is_empty(Board.plan_span(month, "")) and List.is_empty(Board.plan_span(month, "2026-12-01")) and List.is_empty(Board.drawn([], 90))
expect Board.key_text("", Board.drawn(Board.plan_span(month, ""), 90)) == "no sessions planned ahead, so the chart draws no forecast"

# a plan whose projection could not be read draws no forecast either, and
# the key says the forecast failed rather than that no plan exists; a plan
# drawn names its days
expect Board.key_text("2026-12-31", []) == "the forecast could not be worked out - run stride project to see why"
expect Board.key_text("2026-12-31", Board.drawn(Board.plan_span(month, "2026-12-31"), 30)) == "dashed: projected - 3 from targets, 4 from your recent training"

# a plan that starts later is drawn from the walk's first day, the days
# before its first session carrying the recent daily average
expect {
	later = walk_of(["habit", "habit", "habit", "habit", "habit", "target", "estimate", "habit", "habit"])
	span = Board.plan_span(later, "2026-12-08")
	List.map(span, |d| d.source) == ["habit", "habit", "habit", "habit", "habit", "target", "estimate"]
		and Board.proj_key_text(Board.drawn(span, 30)) == "dashed: projected - 1 from a target, 1 estimated from your history, 5 from your recent training"
}

# a plan of rest sessions alone is drawn to its last rest day, and draws no
# load bar
expect {
	rested = walk_of(["habit", "rest", "habit", "rest", "habit", "habit"])
	span = Board.plan_span(rested, "2026-12-05")
	List.len(span) == 4 and List.all(span, |d| Board.bar_load(d).abs() < 0.001)
}

# a projected day's bar is the load of the session planned on it; a day
# of recent training has no session and draws none, though it carries a
# load, and a rest day or a day with no estimate has none to draw
expect (Board.bar_load(proj_day_of("2026-12-01", 45.0, Bool.True, "target")) - 45.0).abs() < 0.001
expect (Board.bar_load(proj_day_of("2026-12-01", 62.5, Bool.True, "estimate")) - 62.5).abs() < 0.001
expect Board.bar_load(proj_day_of("2026-12-01", 41.2, Bool.True, "habit")).abs() < 0.001
expect Board.bar_load(proj_day_of("2026-12-01", 0.0, Bool.True, "rest")).abs() < 0.001 and Board.bar_load(proj_day_of("2026-12-01", 0.0, Bool.False, "none")).abs() < 0.001
expect Board.proj_point(proj_day_of("2026-12-01", 41.2, Bool.True, "habit")).tss.abs() < 0.001
# the stored day the engine's e2e fixture writes, read as the board reads
# it: the tiles, the line ends and a day's card print fitness, fatigue and
# form to the tenth and the day's load whole, as `stride load` and `stride
# summary` print the same row, and the form chip names the band of the
# -5.0 it prints, as the CLI's verdict does
expect {
	yday = Db.point_of(55.38, 66.88, -11.4968, 209.84)
	today = Db.point_of(54.0796, 57.9763, -4.96, 0.0)
	data = [yday, today]
	Board.kpi_value(data, 0) == "54.1" and Board.kpi_value(data, 1) == "58.0" and Board.kpi_value(data, 2) == "-5.0"
		and Board.end_text(data, 2) == "-5.0"
		and (Hud.form_band(today.tsb)).label == "modeled fatigue building"
		and Db.load_text(yday.tss) == "210" and Db.load_text(today.tss) == "rest"
		and Db.reading(yday.tsb) == "-11.5"
}

# the date labels stand the same number of days apart, end on the last
# day and start within two days of the first: a ten-day board, two weeks,
# and every range's span; a short board labels every day
expect Board.date_idxs(10) == [0, 3, 6, 9]
expect Board.date_idxs(14) == [1, 4, 7, 10, 13]
expect Board.date_idxs(30) == [1, 8, 15, 22, 29]
expect Board.date_idxs(60) == [2, 21, 40, 59]
expect Board.date_idxs(90) == [1, 23, 45, 67, 89]
expect Board.date_idxs(91) == [0, 18, 36, 54, 72, 90]
expect Board.date_idxs(3) == [0, 1, 2] and Board.date_idxs(1) == [0] and Board.date_idxs(0) == []
