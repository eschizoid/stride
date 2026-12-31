import rr.Color
import rr.Draw
import core.Load
import Chart
import Chrome
import Days
import Db
import Labels
import Marks
import Scene
import Theme
import Ui
import Wrap

Heat :: [].{
	# The contributions-style load calendar: one cell per day, columns are
	# Monday-started weeks, intensity is the day's load against the shown
	# window's max. The view shows the whole period, up to a year of weeks,
	# in two stacked bands, the first half of the weeks on top and the rest
	# under them, newest at the lower band's right end; each band names its
	# weekdays and its months. The calendar is one figure in one card
	# (docs/viz.md, "Boxes") with its key on the card's last row and the
	# hovered day's line over the key. The square cells are as large as both
	# the width leaves for a band's columns inside the card's padding and
	# the height under the grid's top leaves for two bands of seven rows, the
	# gap between them, the day's line and the key, up to max_cell and no
	# smaller than min_cell.

	min_cell : F32
	min_cell = 6.0

	max_cell : F32
	max_cell = 44.0

	# the room kept under the grid: the hovered day's line and its gap, the
	# key's row, the card's padding and the card's floor
	under_grid : F32
	under_grid = 18.0 + 26.0 + 10.0 + 11.0 + Theme.card_pad + Theme.card_floor

	# a cell's side, the gap between cells, and the pitch from one cell to the
	# next, at a window size for a period of `weeks` columns
	Sizing : { cell : F32, gap : F32, step : F32 }

	# the share of a step a cell takes: the gap is about a fifth of the cell
	cell_share : F32
	cell_share = 1.0 / 1.19

	# the gap between the bands: the lower band's month labels and room
	# around them
	band_gap : F32
	band_gap = 34.0

	# the grid's right end keeps card_pad inside the card's right edge
	right_margin : F32
	right_margin = Theme.edge_r + Theme.card_pad

	# The bands the weeks take: one row of week columns while every week
	# fits the card at a cell of one_band_cell or more, else two, the upper
	# taking the first half of the weeks.
	bands : { w : F32, h : F32 }, U64 -> U64
	bands = |win, weeks| if (cell_of(win, weeks, 1) >= one_band_cell) 1 else 2

	# the least cell one band keeps before the weeks fold into two
	one_band_cell : F32
	one_band_cell = 16.0

	# the columns the first band takes
	band_cols : { w : F32, h : F32 }, U64 -> U64
	band_cols = |win, cols| if (bands(win, cols) == 1) cols else (cols + 1) // 2

	# a cell's side for `weeks` columns in `n` bands, before the caps
	cell_of : { w : F32, h : F32 }, U64, U64 -> F32
	cell_of = |win, weeks, n| {
		room = win.h - grid_y - under_grid - (if (n > 1) band_gap else 0.0)
		by_height = room / (7.0 * U64.to_f32(n)) * cell_share
		by_width = (win.w - grid_x - right_margin) / U64.to_f32(((weeks + n - 1) // n).max(1)) * cell_share
		by_height.min(by_width)
	}

	sizing : { w : F32, h : F32 }, U64 -> Sizing
	sizing = |win, weeks| {
		n = bands(win, weeks)
		room = win.h - grid_y - under_grid - (if (n > 1) band_gap else 0.0)
		by_height = room / (7.0 * U64.to_f32(n)) * cell_share
		by_width = (win.w - grid_x - right_margin) / U64.to_f32(band_cols(win, weeks).max(1)) * cell_share
		cell = by_height.min(by_width).min(max_cell).max(min_cell)
		gap = cell * 0.19
		{ cell, gap, step: cell + gap }
	}

	# the row axis, Monday first: row r of the grid is day_labels[r]
	day_labels : List(Str)
	day_labels = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

	# %w gives 0=Sun..6=Sat; rows run Monday-first
	row_of : I64 -> I64
	row_of = |dow| if (dow == 0) (6) else dow - 1

	title_text : Str
	title_text = "load each day - one cell per day"

	# the month ticks with room: from the left, a tick stands only where it
	# starts 6 points past the end of the last one kept, so a grid too narrow
	# for every month names fewer of them
	roomy_ticks : Scene.Measure, List({ x : F32, label : Str }) -> List({ x : F32, label : Str })
	roomy_ticks = |measure, ts|
		(
			List.fold(
				ts,
				{ end: -1000000.0, out: [] },
				|acc, t| if (t.x >= acc.end + 6.0) { end: t.x + measure(t.label, 10.0, Data), out: List.append(acc.out, t) } else acc,
			)
		).out

	hint_text : Str
	hint_text = "hover a day   TAB ${Chrome.tab_word(5)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the grid's leftmost cell edge, its weekday names in the gutter left of
	# it, and its top
	grid_x : F32
	grid_x = 96.0

	# The cells' left edge: the grid block, weekday names and cells, centred
	# in the panel's content width, from the panel's left inset to the right
	# margin, so a grid the height binds leaves equal room on both sides;
	# never left of grid_x.
	origin_x : { w : F32, h : F32 }, Sizing, U64 -> F32
	origin_x = |win, sz, cols| {
		band_w = U64.to_f32(band_cols(win, cols)) * sz.step - sz.gap
		((grid_x + win.w - right_margin - band_w) / 2.0).max(grid_x)
	}

	grid_y : F32
	grid_y = Theme.body_top + Theme.card_pad + 16.0

	# the most weeks the view shows: a year's
	max_weeks : U64
	max_weeks = 53

	# a band's top: the upper band's at the grid's top, the lower band's
	# seven rows and the band gap under it
	band_top : Sizing, U64 -> F32
	band_top = |sz, band| grid_y + U64.to_f32(band) * (7.0 * sz.step + band_gap)

	# where the grid ends: the last band's bottom row
	grid_bottom : Sizing, List({ h : Db.HeatDay, x : F32, y : F32, r : I64, band : U64 }) -> F32
	grid_bottom = |sz, cells| band_top(sz, if (List.any(cells, |c| c.band == 1)) 1 else 0) + 7.0 * sz.step - sz.gap

	# The cells on screen: the period's weeks, up to max_weeks, each with its
	# corner, row and band. A column is a Monday week, and the first starts
	# on the period's first day, so a history that begins mid-week keeps its
	# first week, the days before its first left empty; when the period
	# spans more than max_weeks columns the oldest are shed. The week
	# advances when the row wraps past Sunday, and the lower band takes the
	# weeks after the upper band's half. `cols` is how many week columns the
	# grid draws, which sizes the cells so every one fits; `peak` is the
	# shown window's largest load.
	layout : Ui.Model -> { cells : List({ h : Db.HeatDay, x : F32, y : F32, r : I64, band : U64 }), peak : I64, sz : Sizing, cols : U64, x0 : F32 }
	layout = |model| {
		walk = List.fold(
			model.heat,
			{ col: 0.U64, prev_row: -1, out: [] },
			|acc, h| {
				r = row_of(h.dow)
				col = if (r <= acc.prev_row) (acc.col + 1) else acc.col
				{ col, prev_row: r, out: List.append(acc.out, { h, col, r }) }
			},
		)
		all_cols = if (List.is_empty(walk.out)) 0 else walk.col + 1
		shed = if (all_cols > max_weeks) (all_cols - max_weeks) else 0
		shown = List.keep_if(walk.out, |c| c.col >= shed)
		cols = all_cols - shed
		sz = sizing(model.win, cols)
		half = band_cols(model.win, cols)
		x0 = origin_x(model.win, sz, cols)
		cells = List.map(
			shown,
			|c| {
				col = c.col - shed
				band = if (col < half) 0 else 1
				{ h: c.h, x: x0 + U64.to_f32(col - band * half) * sz.step, y: band_top(sz, band) + I64.to_f32(c.r) * sz.step, r: c.r, band }
			},
		)
		{ cells, peak: List.fold(shown, 1, |a, c| if (c.h.tss > a) c.h.tss else a), sz, cols, x0 }
	}

	# a band's extent with the gold rings around event days
	grid_box : List({ h : Db.HeatDay, x : F32, y : F32, r : I64, band : U64 }), Sizing, U64 -> Labels.Rect
	grid_box = |cells, sz, band| {
		mine = List.keep_if(cells, |c| c.band == band)
		left = List.fold(mine, 100000.0, |a, c| F32.min(a, c.x))
		right = List.fold(mine, left, |a, c| F32.max(a, c.x + sz.cell))
		{ x: left - 2.0, y: band_top(sz, band) - 2.0, w: right - left + 4.0, h: 7.0 * sz.step - sz.gap + 4.0 }
	}

	# the bands the cells fill
	bands_of : List({ h : Db.HeatDay, x : F32, y : F32, r : I64, band : U64 }) -> List(U64)
	bands_of = |cells| if (List.any(cells, |c| c.band == 1)) [0, 1] else if (List.is_empty(cells)) [] else [0]

	# the calendar's card: the content's two edges, from under the chip row
	# to card_floor above the window's foot
	card_box : { w : F32, h : F32 } -> Labels.Rect
	card_box = |win| { x: Theme.edge_l, y: Theme.body_top, w: Theme.right_edge(win.w) - Theme.edge_l, h: win.h - Theme.card_floor - Theme.body_top }

	# the cards the view draws, the one list it draws them from and the
	# gate judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| [Marks.figure("calendar", card_box(model.win))]

	# the key's row: 16 under the grid's last row, from the grid's left
	# edge, so the key reads with the grid it names; the card's last inner
	# row with no grid
	key_y : Ui.Model -> F32
	key_y = |model| {
		lay = layout(model)
		if (List.is_empty(lay.cells)) model.win.h - Theme.card_floor - Theme.card_pad - 11.0 else grid_bottom(lay.sz, lay.cells) + 16.0
	}

	key_left : Ui.Model -> F32
	key_left = |model| {
		lay = layout(model)
		if (List.is_empty(lay.cells)) Theme.edge_l + Theme.card_pad else lay.x0
	}

	# the key row's words
	key_size : F32
	key_size = 11.0

	# the gold-ring legend's swatch, on the key's row left of the keys
	swatch : Ui.Model -> Labels.Rect
	swatch = |model| Marks.swatch_box(key_left(model), key_y(model), key_size)

	# The load key on the card's last row, after the event day's legend when
	# there is one: "less", a swatch for a rest day and one per step of the
	# volume ramp the grid draws in, then "more", the squares and words
	# spaced as every key is (Marks' keys).
	levels : List(Color.Rgba)
	levels = List.map_with_index(Theme.volume_ramp, |_c, i| Chart.color(Volume(i)))

	key_x : Ui.Model -> F32
	key_x = |model| if (List.is_empty(model.plan.heat_events)) key_left(model) else key_left(model) + 92.0

	key_run : Ui.Model, Scene.Measure -> List(Labels.Rect)
	key_run = |model, measure| Marks.swatch_run(Marks.key_after(key_x(model) + measure(less_of(model, measure), key_size, Data)), key_y(model), key_size, List.len(levels) + 1)

	# the load key's first words, naming what the ramp counts
	less_text : Str
	less_text = "load a day: less"

	# the key's first words on a card with room for them, else "less"
	less_of : Ui.Model, Scene.Measure -> Str
	less_of = |model, measure| {
		run = Marks.run_box(Marks.swatch_run(Marks.key_after(key_x(model) + measure(less_text, key_size, Data)), key_y(model), key_size, List.len(levels) + 1))
		long = Marks.label_x(run) + measure("more", key_size, Data)
		if (long <= Theme.right_edge(model.win.w) - Theme.card_pad) less_text else "less"
	}

	# A day that held a session with no load is never drawn as a rest day
	# (ADR 0009): its cell keeps the socket inside a one-point outline in
	# faint ink, which the key names while such a day is on screen.
	unscored : Ui.Model, Db.HeatDay -> Bool
	unscored = |model, h| h.tss <= 0 and Db.held(model.day_notes, h.day)

	unscored_text : Str
	unscored_text = "session, no load yet"

	# the outlined day's swatch, while one is on screen: after "more" when
	# the swatch and its words fit before the card's inner right edge, else
	# at the key's left on a row of its own under the key's row
	unscored_swatch : Ui.Model, Scene.Measure -> Try(Labels.Rect, [NoneShown])
	unscored_swatch = |model, measure|
		if List.any((layout(model)).cells, |c| unscored(model, c.h)) {
			inline = Marks.swatch_box(Marks.key_after(Marks.label_x(key_box(model, measure)) + measure("more", key_size, Data)) + 4.0, key_y(model), key_size)
			if (Marks.label_x(inline) + measure(unscored_text, key_size, Data) <= Theme.right_edge(model.win.w) - Theme.card_pad) Ok(inline) else Ok(Marks.swatch_box(key_left(model), unscored_row_y(model), key_size))
		} else {
			Err(NoneShown)
		}

	# the row under the key's row that the outlined day's swatch moves to
	unscored_row_y : Ui.Model -> F32
	unscored_row_y = |model| key_y(model) + key_size + 7.0

	# the words' row of a swatch the key draws
	row_of_swatch : Ui.Model, Labels.Rect -> F32
	row_of_swatch = |model, sw| if (sw.y < unscored_row_y(model)) key_y(model) else unscored_row_y(model)

	# the key's lowest row: the outlined day's own row once it moves there
	key_bottom : Ui.Model, Scene.Measure -> F32
	key_bottom = |model, measure|
		match unscored_swatch(model, measure) {
			Ok(sw) => row_of_swatch(model, sw) + key_size
			Err(_) => key_y(model) + key_size
		}

	# a cell's square: a day's step of the ramp, or the outlined socket
	cell_shapes : Labels.Rect, Bool, Color.Rgba -> List(Marks.Shape)
	cell_shapes = |b, outlined, color| if (outlined) Marks.edged(b, 1.0, Theme.ink_faint, socket) else Marks.round(b, Theme.cell_r, color)

	# the key's swatches together, the mark no text may cover
	key_box : Ui.Model, Scene.Measure -> Labels.Rect
	key_box = |model, measure| Marks.run_box(key_run(model, measure))

	# a day with no load: a socket in the panel's ground, sunk into the card
	socket : Color.Rgba
	socket = Theme.panel

	# the colour of a day's cell: a socket for a day with no load, else the
	# volume ramp's step for its share of the shown window's peak, a quarter
	# of the peak a step, the peak itself on the last
	shade : I64, I64 -> Color.Rgba
	shade = |tss, peak|
		if tss <= 0 {
			socket
		} else {
			top = List.len(levels) - 1
			Chart.color(Volume(I64.to_u64_try((tss * 4 // peak).min(3)) ?? top))
		}

	# A month's name as a tick says it: its three letters, with the year
	# beside it on a January and on the first tick the grid shows.
	month_names : List(Str)
	month_names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

	month_tick : Str, Bool -> Str
	month_tick = |day, first| {
		m = I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(Str.to_utf8(day), 5), 2))) ?? 1
		name = (List.get(month_names, I64.to_u64_try(m - 1) ?? 0)) ?? ""
		if (m == 1 or first) "${name} ${Str.from_utf8_lossy(List.take_first(Str.to_utf8(day), 4))}" else name
	}

	# a month's first Monday: day of month 01..07, so every month's column
	# band gets exactly one tick
	first_monday : Str -> Bool
	first_monday = |day| {
		db = Str.to_utf8(day)
		d1 = (List.get(db, 8)) ?? 57
		d2 = (List.get(db, 9)) ?? 57
		d1 == 48 and d2 >= 49 and d2 <= 55
	}

	# A band's month ticks over its top row: one over each month's first
	# Monday, so a month is named once however the bands split it, and, on
	# every band, one over its first column when that column's month is not
	# the next tick's and its name fits before that tick, so each band's first
	# month is named too. On the opening
	# band the first tick carries the year; a January always does.
	month_ticks : List({ h : Db.HeatDay, x : F32, y : F32, r : I64, band : U64 }), Scene.Measure, Bool -> List({ x : F32, label : Str })
	month_ticks = |cells, measure, opening| {
		firsts = List.keep_if(cells, |c| c.r == 0 and first_monday(c.h.day))
		lead =
			match List.first(cells) {
				Ok(c) if !(c.r == 0 and first_monday(c.h.day)) => {
					label = month_tick(c.h.day, opening)
					next = match List.first(firsts) {
						Ok(n) => { room: n.x - c.x, same: month_tick(n.h.day, Bool.False) == month_tick(c.h.day, Bool.False) }
						Err(_) => { room: 100000.0, same: Bool.False }
					}
					if (!(next.same) and measure(label, 10.0, Data) + 8.0 <= next.room) [{ x: c.x, label }] else []
				}
				_ => []
			}
		List.concat(lead, List.map_with_index(firsts, |c, i| { x: c.x, label: month_tick(c.h.day, opening and i == 0 and List.is_empty(lead)) }))
	}

	# a day told on one line: its date, its load, and its session note when
	# it held a session. The day's load blends TSS with session-RPE load, so
	# it is named load; a day with none reads as the engine's load table
	# says it, rest with no session and unscored with one.
	tip_text : Db.HeatDay, List({ day : Str, note : Str }) -> Str
	tip_text = |h, notes| {
		held = Db.held(notes, h.day)
		head = "${h.day}   ${if (h.tss == 0) Load.day_load_text(0.0, held) else Db.num_unit(h.tss, "load")}"
		if (held) "${head}   ${Db.note_for(notes, h.day)}" else head
	}

	# the hovered cell's day, told on one line in the calendar's card under
	# the grid, in the box the line is written in
	tip : Ui.Model, Scene.Measure -> Try({ box : Labels.Rect, lines : List(Labels.Label(Scene.Item)) }, [NoHover])
	tip = |model, measure| {
		lay = layout(model)
		side = lay.sz.cell
		match List.find_first(lay.cells, |c| model.mouse_x >= c.x and model.mouse_x < c.x + side and model.mouse_y >= c.y and model.mouse_y < c.y + side) {
			Ok(c) => {
				line = tip_text(c.h, model.day_notes)
				short = if (Str.count_utf8_bytes(line) > 70) (Str.concat(Str.from_utf8_lossy(List.take_first(Str.to_utf8(line), 68)), "..")) else line
				box = { x: grid_x, y: key_bottom(model, measure) + 10.0, w: model.win.w - grid_x - right_margin, h: 26.0 }
				# a box too narrow for the line, as on a Narrow view, cuts it with dots
				room = box.x + box.w - 108.0 - 6.0
				fitted = if (measure(short, 12.0, Data) <= room) short else Str.join_with(Wrap.fit(line, Wrap.cols_for(room, 7.4), 1), "")
				Ok({ box, lines: [Scene.fixed(measure, Scene.data(fitted, 12.0, Theme.ink), { x: 108.0, y: box.y + 6.0, align: Left }, box)] })
			}
			Err(_) => Err(NoHover)
		}
	}

	# ── every string the view writes, placed ───────────────────────────────
	# All of it is fixed: the title, the weekday names, the month ticks,
	# the legend, the footer and the mode chips.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: Chrome.boxes(model, measure), segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	# the grid's line while no day is scored: the first run while no activity
	# exists, else the analyze that scores the ones on record
	empty_text : Ui.Model -> Str
	empty_text = |model| Chrome.empty_line(model, Chrome.no_scored_text(Chrome.answers(model)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		card = card_box(model.win)
		inner = Marks.room(card)
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, card)
		# the title stands from the content's left edge, and gives way where
		# the room left of the mode switch cannot hold it, as on a Narrow view
		head = if (Theme.edge_l + measure(title_text, 15.0, Prose) + Theme.group_gap <= Days.switch_x(model.win.w)) [Scene.fixed(measure, Scene.prepared(model.plan.heat_title, title_text, 15.0, Prose, ink_muted), { x: Theme.edge_l, y: 70.0, align: Left }, panel)] else []
		lay = layout(model)
		sz = lay.sz
		grid =
			if List.is_empty(model.heat) {
				List.map_with_index(Wrap.to_width(empty_text(model), inner.w, |s| measure(s, 14.0, Data)), |ln, i| fix(Scene.data(ln, 14.0, ink_muted), inner.x, inner.y + U64.to_f32(i) * 18.0, Left))
			} else {
				# every weekday row named, each label centred on its row, and a
				# month tick above each month's first Monday
				List.concat(
					List.join(List.map(bands_of(lay.cells), |b| List.map_with_index(day_labels, |t, r| fix(Scene.data(t, 10.0, ink_faint), lay.x0 - 10.0, band_top(sz, b) + U64.to_f32(r) * sz.step + sz.cell / 2.0 - 5.0, Right)))),
					List.join(List.map(bands_of(lay.cells), |b| List.map(roomy_ticks(measure, month_ticks(List.keep_if(lay.cells, |c| c.band == b), measure, b == 0)), |t| fix(Scene.data(t.label, 10.0, ink_faint), t.x, band_top(sz, b) - 16.0, Left)))),
				)
			}
		# the gold-ring legend, shown only when a marked day is on screen: a
		# swatch and its word, so the ring in the grid is never a mystery.
		# Placed on the key's row, left of the keys, in the ring's own colour.
		kx = key_x(model)
		key =
			if List.is_empty(model.heat) {
				[]
			} else {
				List.concat(
					[fix(Scene.data(less_of(model, measure), key_size, ink_faint), kx, key_y(model), Left), fix(Scene.data("more", key_size, ink_faint), Marks.label_x(key_box(model, measure)), key_y(model), Left)],
					match unscored_swatch(model, measure) {
						Ok(sw) => [fix(Scene.data(unscored_text, key_size, ink_faint), Marks.label_x(sw), row_of_swatch(model, sw), Left)]
						Err(_) => []
					},
				)
			}
		foot = List.join([
			if (List.is_empty(model.plan.heat_events)) [] else [fix(Scene.data("event day", key_size, ink_faint), Marks.label_x(swatch(model)), key_y(model), Left)],
			key,
			Chrome.foot(model, measure, hint_text),
		])
		List.join([head, grid, foot, Days.chip_texts(model, measure)])
	}

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the calendar's card, the grid and the legend's swatch
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		lay = layout(model)
		cells = lay.cells
		List.join([
			Chrome.marks(model),
			Days.chip_marks(model.win.w),
			boxes(model),
			if (List.is_empty(cells)) [] else List.append(List.map(bands_of(cells), |b| { key: if (b == 0) "the heat grid's upper band" else "the heat grid's lower band", box: grid_box(cells, lay.sz, b) }), { key: "the load key", box: key_box(model, measure) }),
			if (List.is_empty(model.plan.heat_events)) [] else [{ key: "the event-day swatch", box: swatch(model) }],
			match unscored_swatch(model, measure) {
				Ok(sw) => [{ key: "the no-load swatch", box: sw }]
				Err(_) => []
			},
		])
	}

	# The view's shapes, all through Marks: the calendar's card, then each
	# day a rounded square in its step of the volume ramp, a rest day a
	# socket; an event day ringed in gold under its cell, the app's colour
	# for earned and marked things, which the legend names so the meaning is
	# not left to guess; then the key's swatches, and the event day's swatch
	# when one is on screen.
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| {
		lay = layout(model)
		side = lay.sz.cell
		ring = Color.with_alpha(Theme.gold_c, Theme.a_ring)
		rings = List.join(List.map(List.keep_if(lay.cells, |c| List.contains(model.plan.heat_events, c.h.day)), |c| Marks.round({ x: c.x - 2.0, y: c.y - 2.0, w: side + 4.0, h: side + 4.0 }, Theme.ring_r, ring)))
		cells = List.join(List.map(lay.cells, |c| cell_shapes({ x: c.x, y: c.y, w: side, h: side }, unscored(model, c.h), shade(c.h.tss, lay.peak))))
		outlined = match unscored_swatch(model, measure) {
			Ok(sw) => Marks.edged(sw, 1.0, Theme.ink_faint, socket)
			Err(_) => []
		}
		keys = if (List.is_empty(lay.cells)) [] else List.join(List.map2(key_run(model, measure), List.prepend(levels, socket), Marks.swatch_bar))
		legend = if (List.is_empty(model.plan.heat_events)) [] else Marks.swatch_bar(swatch(model), ring)
		List.join([Marks.boxes(boxes(model)), rings, Marks.batched(List.join([cells, keys, legend, outlined]))])
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		# hover: the day's story on its own line in the calendar's card,
		# under the grid
		match tip(model, measure) {
			Ok(t) => Scene.draw!(frame, model, Labels.place(t.lines, { boxes: [], segs: [] }))
			Err(_) => {}
		}
		Ok({})
	}
}

# seven row labels, Monday first, the order row_of lays the grid in
expect Heat.day_labels == ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
# a month's first Monday falls on day 01 to 07 and on no other
expect Heat.first_monday("2026-11-02") and Heat.first_monday("2026-09-07") and !(Heat.first_monday("2026-11-09")) and !(Heat.first_monday("2026-10-31"))
# a hovered day reads its date and its load as load, and its session note
# only when it has one
expect Heat.tip_text({ day: "2026-11-10", tss: 74, dow: 2 }, []) == "2026-11-10   74 load"
expect Heat.tip_text({ day: "2026-11-10", tss: 1250, dow: 2 }, [{ day: "2026-11-10", note: "Morning Ride" }]) == "2026-11-10   1,250 load   Morning Ride"
# a day's load in the heat card is the whole number `stride load` prints
# for the same stored value; a day under one point reads rest with no
# session and unscored with one
expect Heat.tip_text({ day: "2026-11-24", tss: Load.day_load_whole(209.84), dow: 2 }, [{ day: "2026-11-24", note: "Morning Ride" }]) == "2026-11-24   210 load   Morning Ride"
	and Heat.tip_text({ day: "2026-11-27", tss: Load.day_load_whole(0.4), dow: 5 }, [{ day: "2026-11-24", note: "Morning Ride" }]) == "2026-11-27   rest"
	and Heat.tip_text({ day: "2026-11-28", tss: Load.day_load_whole(0.0), dow: 6 }, [{ day: "2026-11-28", note: "Run session 1" }]) == "2026-11-28   unscored   Run session 1"

# a month tick names its month in words, with the year on a January and on
# the grid's first tick
expect Heat.month_tick("2026-01-05", Bool.False) == "Jan 2026" and Heat.month_tick("2026-03-02", Bool.False) == "Mar" and Heat.month_tick("2026-03-02", Bool.True) == "Mar 2026" and Heat.month_tick("2025-12-01", Bool.False) == "Dec"

# a rest day is a socket, and a day's intensity climbs the key's levels to
# the volume ramp's lightest step at the window's peak
expect Heat.shade(0, 100) == Heat.socket and Heat.shade(100, 100) == ((List.last(Theme.volume_ramp)) ?? Theme.ink) and Heat.shade(1, 100) == ((List.first(Theme.volume_ramp)) ?? Theme.ink) and Heat.shade(50, 100) == ((List.get(Theme.volume_ramp, 2)) ?? Theme.ink)

# the cells grow with the window's height, square, up to their cap, and
# half a year of weeks, a band's, always fits the width inside the right
# margin, the minimum window's included
expect {
	year = Heat.sizing({ w: 980.0, h: 600.0 }, 53)
	big = Heat.sizing({ w: 2560.0, h: 1440.0 }, 10)
	U64.to_f32(Heat.band_cols({ w: 980.0, h: 600.0 }, 53)) * year.step <= 980.0 - Heat.grid_x - Heat.right_margin + 0.01 and big.cell == Heat.max_cell and (year.step - year.cell - year.gap).abs() < 0.01
}

# a few months of weeks keep one row of week columns, the cells no smaller
# than the fold allows, and a year folds into two
expect Heat.bands({ w: 980.0, h: 600.0 }, 12) == 1 and Heat.bands({ w: 980.0, h: 600.0 }, 39) == 1 and Heat.bands({ w: 980.0, h: 600.0 }, 53) == 2 and Heat.band_cols({ w: 980.0, h: 600.0 }, 12) == 12 and Heat.band_cols({ w: 980.0, h: 600.0 }, 53) == 27
