import rr.Color
import rr.Draw
import rr.Text
import core.Say
import Chart
import Chrome
import core.Load
import core.StrengthTrend
import Db
import DisplayScale
import Hud
import Labels
import LiftPage
import Marks
import Scene
import Segmented
import Theme
import Ui
import Wrap

Board :: [].{
	lo_of : List(Db.Point) -> F32
	lo_of = |pts| List.fold(pts, 0.0, |acc, p| F32.min(acc, p.tsb)) - 6.0
	hi_of : List(Db.Point) -> F32
	hi_of = |pts| List.fold(pts, 1.0, |acc, p| F32.max(acc, F32.max(p.ctl, p.atl))) + 8.0

	# The KPI tile row: four cards of one width spanning the content's two
	# edges (Theme.edge_l to Theme.right_edge), tile_gap apart, so the row
	# starts under the wordmark and ends where the chip row and the nav
	# pills end at every window size. A card's text sits tile_pad inside it
	# on every side; the event tile's text sits in the fourth card by the
	# same rule as the three numbers.
	#
	# A window narrower than the smallest (narrow, Theme.width's Half and
	# Narrow), as the views are beside the coach panel, lays the four cards
	# two to a row, the event card the fourth; a number's card under
	# kpi_full_w names its line alone. Where two rows leave the plot short
	# (compact), the four stand in one compact row instead (compact_span).
	tile_gap : F32
	tile_gap = Theme.card_gap

	tile_pad : F32
	tile_pad = Theme.card_pad

	tile_w : F32 -> F32
	tile_w = |win_w| (Theme.right_edge(win_w) - Theme.edge_l - 3.0 * tile_gap) / 4.0

	tile_x : F32, U64 -> F32
	tile_x = |win_w, i| Theme.edge_l + U64.to_f32(i) * (tile_w(win_w) + tile_gap)

	narrow : F32 -> Bool
	narrow = |win_w| !(Theme.full(win_w))

	ev_w : F32
	ev_w = ev_room + 2.0 * tile_pad

	# the narrowest a number's card may be, and the narrowest that holds its
	# full caption (kpi_caption); a narrower card names its line alone
	# (kpi_short)
	kpi_min_w : F32
	kpi_min_w = 90.0

	kpi_full_w : F32
	kpi_full_w = 156.0

	content_w : F32 -> F32
	content_w = |win_w| Theme.right_edge(win_w) - Theme.edge_l

	# card i's left edge, width and row: the four in one row on a Full view,
	# and below it two to a row, the event card the fourth
	tile_span : F32, U64 -> { x : F32, w : F32, row : U64 }
	tile_span = |win_w, i|
		if !(narrow(win_w)) {
			{ x: tile_x(win_w, i), w: tile_w(win_w), row: 0 }
		} else {
			hw = (content_w(win_w) - tile_gap) / 2.0
			{ x: Theme.edge_l + U64.to_f32(i % 2) * (hw + tile_gap), w: hw, row: i // 2 }
		}

	tile_text_x : Ui.Model, U64 -> F32
	tile_text_x = |model, i| (tile_box(model, i)).x + pad_of(model)

	# the room inside a card around its text: tile_pad, c_pad in the
	# compact row
	pad_of : Ui.Model -> F32
	pad_of = |model| if (compact(model)) c_pad else tile_pad

	# The compact row, one row of the four cards about 54 high: each number
	# at c_num over its line's name, its card as wide as the widest of the
	# three numbers and names with c_pad each side and room for its dot,
	# and the event card the rest of the row, the days to the event at
	# c_num over "to" and its name (ev_short), the name wrapping at a word
	# and never cut. The event's date and projection stay on the Full card.
	c_pad : F32
	c_pad = 10.0

	c_num : F32
	c_num = 18.0

	dot_room : F32
	dot_room = 2.0 * Marks.dot_r(Mid) + 6.0

	kpi_w_compact : Ui.Model -> F32
	kpi_w_compact = |model| {
		m = Scene.measure_of(model)
		widest = List.fold([0.U8, 1, 2], 0.0, |a, sel| F32.max(a, F32.max(m(kpi_value(model.data, sel), c_num, Data) + dot_room, m(kpi_short(sel), cap_size, Prose))))
		2.0 * c_pad + widest
	}

	compact_span : Ui.Model, U64 -> { x : F32, w : F32, row : U64 }
	compact_span = |model, i| {
		kw = kpi_w_compact(model)
		if (i < 3) { x: Theme.edge_l + U64.to_f32(i) * (kw + tile_gap), w: kw, row: 0 } else { x: Theme.edge_l + 3.0 * (kw + tile_gap), w: content_w(model.win.w) - 3.0 * (kw + tile_gap), row: 0 }
	}

	# the compact event card's name lines under its days: the name wrapped,
	# whole on up to ev_lines_most lines; a longer one reads "to your event"
	# (or "your event" on its day), the full name staying on the Full card
	# and the plot's event marker. With no event planned they are the step
	# that adds one, in the coach's words where an agent can answer.
	ev_lines_most : U64
	ev_lines_most = 3

	ev_compact_lines : Ui.Model -> List(Str)
	ev_compact_lines = |model| {
		wrap = |t| Wrap.to_room(Scene.measure_of(model), t, cap_size, Prose, (compact_span(model, 3)).w - 2.0 * c_pad)
		name = model.board.ev_short.name
		none = name == no_event_sub
		lines = wrap(if (none) Say.coach_or(Chrome.answers(model), no_event_coach, no_event_sub) else name)
		if (none or List.len(lines) <= ev_lines_most) lines else wrap(if (Str.starts_with(name, "to ")) "to your event" else "your event")
	}

	# The compact event card's two parts: with an event ahead its days and
	# "to" its name, on its day "today" and its name; with none, a recent
	# ridden event's days ago and its name; else that none is planned and
	# the step that adds one, which ev_compact_lines says for the coach or
	# for a terminal.
	ev_short_of : Str, Str, I64, Str, I64 -> { lead : Str, name : Str }
	ev_short_of = |day, name, ahead, rd_name, ago|
		if day != "" {
			if (ahead <= 0) { lead: "today", name } else { lead: days_word(ahead), name: "to ${name}" }
		} else if ago >= 0 and ago <= 7 {
			if (ago == 0) { lead: "today", name: rd_name } else { lead: "${days_word(ago)} ago", name: rd_name }
		} else {
			{ lead: "no event", name: no_event_sub }
		}

	days_word : I64 -> Str
	days_word = |n| if (n == 1) "1 day" else "${I64.to_str(n)} days"

	# the row's top: where content starts under the chip row, and under the
	# verdict's own row when a narrow window stacks it (head_drop)
	tile_top : F32
	tile_top = Theme.body_top

	tiles_top : Ui.Model -> F32
	tiles_top = |model| tile_top + head_drop(model)

	# the cards in two rows below Full, once the series holds a day
	two_rows : Ui.Model -> Bool
	two_rows = |model| !(List.is_empty(model.data)) and narrow(model.win.w) and !(compact(model))

	tile_box : Ui.Model, U64 -> Labels.Rect
	tile_box = |model, i| {
		# the event card alone, before the series holds a day, spans the row
		s =
			if (List.is_empty(model.data) and narrow(model.win.w) and i == 3) { x: Theme.edge_l, w: content_w(model.win.w), row: 0 }
			else if (compact(model)) compact_span(model, i)
			else tile_span(model.win.w, i)
		h = tile_h(model)
		row = if (two_rows(model)) s.row else 0
		{ x: s.x, y: tiles_top(model) + U64.to_f32(row) * (h + tile_gap), w: s.w, h }
	}

	# the height the cards take, one row or two
	tiles_h : Ui.Model -> F32
	tiles_h = |model| if (two_rows(model)) 2.0 * tile_h(model) + tile_gap else tile_h(model)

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

	# the event tile's line for a name and a suffix, whole: the tile wraps
	# it at a word to its card (ev_drawn), never cutting it
	ev_line : Text.Font, Str, Str, F32 -> Str
	ev_line = |_font, name, suffix, _size| "${name}${suffix}"

	# The event tile's lines as its card draws them: each of ev_stack's
	# lines whole where it fits the card's room, else wrapped at a word to
	# it (Wrap.to_room), so no line is cut and the card grows to hold them.
	EvLine : { item : Scene.Item, size : F32, c : Color.Rgba }

	ev_drawn : Ui.Model -> List(EvLine)
	ev_drawn = |model| {
		m = Scene.measure_of(model)
		room = (tile_span(model.win.w, 3)).w - 2.0 * tile_pad
		List.join(
			List.map(
				ev_stack(model),
				|l| {
					# the tile's step when no event is planned, in the coach's words
					# where an agent can answer and as a terminal step without one
					said = if (l.t.s == no_event_sub) Say.coach_or(Chrome.answers(model), no_event_coach, no_event_sub) else l.t.s
					if said == l.t.s and m(l.t.s, l.t.size, Prose) <= room {
						[{ item: Scene.txt(l.t, Prose, l.c), size: l.t.size, c: l.c }]
					} else {
						List.map(Wrap.to_room(m, said, l.t.size, Prose, room), |s| { item: Scene.prose(s, l.t.size, l.c), size: l.t.size, c: l.c })
					}
				},
			),
		)
	}

	# the room between two lines of a card's text, one gap between every
	# pair, so the event card's lines keep one rhythm
	tile_line_gap : F32
	tile_line_gap = 5.0

	# the KPI number's and its caption's sizes
	kpi_size : F32
	kpi_size = 27.0

	# the event tile's step while no event is planned: the command that
	# adds one, as the tile's line is prepared, and the coach's words for it
	no_event_sub : Str
	no_event_sub = "`stride event add <date> <name>`"

	no_event_coach : Str
	no_event_coach = "ask the coach to add a race"

	cap_size : F32
	cap_size = 11.0

	# the event tile's lines top to bottom: the name in one line or two,
	# the date line, then the projection's two lines, or the recent ridden
	# event when there is no projection to show
	ev_stack : Ui.Model -> List({ t : Ui.Txt, c : Color.Rgba })
	ev_stack = |model|
		List.join([
			List.map(model.board.ev_tile_name, |t| { t, c: Theme.ink_muted }),
			[{ t: model.board.ev_tile_sub, c: Theme.ink_faint }],
			List.map(model.board.ev_tile_proj, |t| { t, c: Theme.ink_faint }),
			if (model.board.ridden_found and List.is_empty(model.board.ev_tile_proj)) [{ t: model.board.ridden_note, c: Theme.ink_faint }] else [],
		])

	# each line's top, the lines stacked tile_line_gap apart from `top`
	stack_tops : F32, List(F32) -> List(F32)
	stack_tops = |top, sizes| (List.fold(sizes, { at: top, out: [] }, |acc, s| { at: acc.at + s + tile_line_gap, out: List.append(acc.out, acc.at) })).out

	# a stack's height: its lines and the gaps between them
	stack_h : List(F32) -> F32
	stack_h = |sizes| List.fold(sizes, 0.0, |a, s| a + s) + tile_line_gap * U64.to_f32(U64.max(List.len(sizes), 1) - 1)

	# the row's height, which all four cards share: the tallest card's text
	# with its padding above and below it, in the compact row or not
	tile_h : Ui.Model -> F32
	tile_h = |model| tile_h_of(model, compact(model))

	tile_h_of : Ui.Model, Bool -> F32
	tile_h_of = |model, small|
		if small and !(List.is_empty(model.data)) {
			ev = stack_h(List.prepend(List.map(ev_compact_lines(model), |_l| cap_size), c_num))
			2.0 * c_pad + F32.max(stack_h([c_num, cap_size]), ev)
		} else {
			kpi = if (List.is_empty(model.data)) 0.0 else stack_h([kpi_size, cap_size])
			ev = stack_h(List.map(ev_drawn(model), |l| l.size))
			2.0 * tile_pad + F32.max(kpi, ev)
		}

	# The chart's card: the plot with its legend, its key band, its value
	# ticks, its dates and the values its lines end on, one figure in one
	# card (docs/viz.md, "Boxes"). It spans the content's two edges from
	# card_gap under the tiles to card_floor above the window's foot. The
	# legend takes its first row, legend_gap above the key band, and the
	# plot takes the rest less the date row (date_row) at its foot; the
	# value ticks stand in the room pad_l leaves left of the plot and the
	# end values in the room pad_r leaves right of it, both inside the
	# card's padding. A board with no plot writes its one line in the card.
	chart_card : Ui.Model -> Labels.Rect
	chart_card = |model| {
		y = tiles_top(model) + tiles_h(model) + Theme.card_gap
		{ x: Theme.edge_l, y, w: content_w(model.win.w), h: F32.max(0.0, model.win.h - Theme.card_floor - y) }
	}

	# the card's inner right edge, where the end values and the key band end
	card_right : F32 -> F32
	card_right = |win_w| Theme.right_edge(win_w) - Theme.card_pad

	# the card's inner left edge, where the key band starts
	key_left : F32
	key_left = Theme.edge_l + Theme.card_pad

	legend_size : F32
	legend_size = Marks.key_size

	legend_gap : F32
	legend_gap = 12.0

	date_row : F32
	date_row = Theme.tick_gap + Theme.tick_size

	# The legend, one key row from the card's inner left edge: each line the
	# board draws in its colour, then each kind of load bar the range draws
	# as a square: filled for a day's load, in the bars' own faint ink so the
	# rug under the zero line never reads as negative form; outlined for a
	# day whose session has no load yet; dashed for a planned day. A row too
	# wide for the card shortens a step at a time (key_step): 1, the bar
	# kinds join one group after the word "load" (done, none yet, planned);
	# 2, Form's label shortens to its name, the zero rule's caption keeping
	# what above 0 means; 3, the group's first kind keeps its square alone
	# and the group's gaps narrow to group_gap. A row still too wide takes a
	# second row.
	LegKind : [Line(Color.Rgba), Filled, Outline, Dashed, Word]

	LegItem : { k : Marks.KeyItem, kind : LegKind }

	group_gap : F32
	group_gap = 10.0

	# the kinds of load bar the range draws, each unloaded day looked up
	# only where it falls inside the range
	Kinds : { done : Bool, none_yet : Bool, planned : Bool }

	bar_kinds : Ui.Model -> Kinds
	bar_kinds = |model| {
		take = U64.min(model.range, List.len(model.data))
		meas = List.take_last(model.data, take)
		days = List.take_last(model.days, take)
		first = (List.first(days)) ?? ""
		last = (List.last(days)) ?? ""
		inside = List.keep_if(model.unloaded, |d| first != "" and !(earlier(d, first)) and !(earlier(last, d)))
		unloaded_at = |d|
			match List.find_first_index(days, |x| x == d) {
				Ok(i) => ((List.get(meas, i)).map_ok(|p| p.tss <= 0.0)) ?? Bool.False
				Err(_) => Bool.False
			}
		{
			done: List.any(meas, |p| p.tss > 0.0),
			none_yet: List.any(inside, unloaded_at),
			planned: List.any(shown_proj(model), |d| (proj_point(d)).tss > 0.0),
		}
	}

	legend_items : Kinds, U64 -> List({ name : Str, kind : LegKind, gap : F32 })
	legend_items = |k, at_step| {
		gap = Marks.key_item_gap
		inner = if (at_step >= 3) group_gap else gap
		lines = [
			{ name: "Fitness", kind: Line(Theme.ctl_c), gap },
			{ name: "Fatigue", kind: Line(Theme.atl_c), gap },
			{ name: if (at_step >= 2) "Form" else "Form (above 0 = fresh)", kind: Line(Theme.tsb_c), gap },
		]
		kinds = List.join([
			if (k.done) [{ name: if (at_step == 0) "daily load" else if (at_step >= 3) "" else "done", kind: Filled, gap: inner }] else [],
			if (k.none_yet) [{ name: if (at_step == 0) "no load yet" else "none yet", kind: Outline, gap: inner }] else [],
			if (k.planned) [{ name: "planned", kind: Dashed, gap: inner }] else [],
		])
		List.concat(lines, if (at_step == 0 or List.is_empty(kinds)) kinds else List.prepend(kinds, { name: "load", kind: Word, gap: Marks.word_gap }))
	}

	# the key's items at a step from (x0, y0), an item that would pass the
	# card's inner right edge starting the next row
	legend_lay : Ui.Model, Kinds, U64, F32, F32 -> List(LegItem)
	legend_lay = |model, k, at_step, x0, y0| {
		m = Scene.measure_of(model)
		w = |t| if (t == "") 0.0 else m(t, Marks.key_size, Prose)
		right = card_right(model.win.w)
		(
			List.fold(
				legend_items(k, at_step),
				{ at: x0, y: y0, out: [] },
				|acc, it| {
					lead =
						match it.kind {
							Line(_) => Marks.line_room
							Word => 0.0
							_ => Marks.swatch_room
						}
					next = acc.at > x0 and acc.at + lead + w(it.name) > right
					at = if (next) x0 else acc.at
					ky = if (next) acc.y + Marks.key_pitch else acc.y
					mark =
						match it.kind {
							Line(_) => Marks.swatch_line_box(at, ky, Marks.key_size)
							Word => { x: at, y: ky, w: 0.0, h: 0.0 }
							_ => Marks.swatch_box(at, ky, Marks.key_size)
						}
					tx =
						match it.kind {
							Word => at
							_ => Marks.label_x(mark)
						}
					end = if (it.name == "") mark.x + mark.w else tx + w(it.name)
					{ at: end + it.gap, y: ky, out: List.append(acc.out, { k: { mark, text_x: tx, name: it.name, y: ky }, kind: it.kind }) }
				},
			)
		).out
	}

	# the first step whose key stands in one row, else the last: each name
	# measured once, and a step's row its items' marks, names and gaps
	# summed as legend_lay places them in one row
	key_step : Ui.Model, Kinds -> U64
	key_step = |model, k| {
		m = Scene.measure_of(model)
		names = ["Fitness", "Fatigue", "Form (above 0 = fresh)", "Form", "daily load", "no load yet", "none yet", "done", "planned", "load"]
		ws = List.map(names, |t| { t, w: m(t, Marks.key_size, Prose) })
		w = |t| if (t == "") 0.0 else ((List.first(List.keep_if(ws, |e| e.t == t))).map_ok(|e| e.w)) ?? m(t, Marks.key_size, Prose)
		row_w = |s| {
			items = legend_items(k, s)
			sum = List.fold(
				items,
				0.0,
				|a, it|
					a + it.gap + (
						match it.kind {
							Line(_) => Marks.line_room + w(it.name)
							Word => w(it.name)
							_ => Marks.swatch_room + w(it.name)
						}
					),
			)
			sum - ((List.last(items)).map_ok(|it| it.gap) ?? 0.0)
		}
		(List.find_first([0.U64, 1, 2, 3], |s| key_left + row_w(s) <= card_right(model.win.w))) ?? 3
	}

	# the legend names the lines the board draws, so a board that draws no
	# plot carries none
	legend_shown : Ui.Model -> Bool
	legend_shown = |model| plot_drawn(model)

	legend_keys : Ui.Model -> List(LegItem)
	legend_keys = |model| {
		inner = Marks.room(chart_card(model))
		k = bar_kinds(model)
		legend_lay(model, k, key_step(model, k), inner.x, inner.y)
	}

	# the legend's height, its rows at its step
	legend_h : Ui.Model -> F32
	legend_h = |model| {
		k = bar_kinds(model)
		s = key_step(model, k)
		if (s < 3) legend_size else List.fold(legend_lay(model, k, s, key_left, 0.0), legend_size, |a, e| F32.max(a, e.k.y + legend_size))
	}

	legend_marks : Ui.Model -> List(Marks.Shape)
	legend_marks = |model|
		if legend_shown(model) {
			rug = Color.with_alpha(Theme.ink_faint, Theme.a_rug)
			ring = Color.with_alpha(Chart.color(Rug), Theme.a_dim)
			List.join(
				List.map(
					legend_keys(model),
					|e| match e.kind {
						Line(c) => Marks.swatch_line(e.k.mark.x, e.k.mark.y, c)
						Filled => Marks.swatch_bar(e.k.mark, rug)
						Outline => Marks.swatch_outline(e.k.mark, ring)
						Dashed => Marks.swatch_dashed(e.k.mark, ring)
						Word => []
					},
				),
			)
		} else {
			[]
		}

	legend_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	legend_texts = |model, measure| {
		card = chart_card(model)
		if (legend_shown(model)) Chrome.key_texts(measure, List.keep_if(List.map(legend_keys(model), |e| e.k), |k| k.name != ""), (Marks.room(card)).y, card) else []
	}

	# the cards and the tiles the board draws, the one list it draws them
	# from and the gate judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| List.append(List.map(tiles_shown(model), |i| Marks.tile("tile ${U64.to_str(i + 1)}", tile_box(model, i))), Marks.figure("chart", chart_card(model)))

	# the event name in lines of ev_room: whole words packed greedily by the
	# font's measure, as many lines as the name needs, never cut; a word
	# wider than a line stands on a line of its own
	ev_lines : Text.Font, Str, F32 -> List(Str)
	ev_lines = |font, name, size| {
		fits = |line| font.measure({ text: line, size, spacing: Text.default_spacing }).width <= ev_room
		st = List.fold(
			List.keep_if(Str.split_on(name, " "), |w| w != ""),
			{ done: [], line: "" },
			|acc, w| {
				cand = if (acc.line == "") w else "${acc.line} ${w}"
				if (acc.line == "" or fits(cand)) { ..acc, line: cand } else { done: List.append(acc.done, acc.line), line: w }
			},
		)
		if (st.line == "") st.done else List.append(st.done, st.line)
	}

	# the event name in one line at 14, or in the lines it needs at 12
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
	# it lies (event_lines); with none, the projection to the plan's last day
	tile_lines : Str, Str, Db.Projection, Db.Projection -> List(Str)
	tile_lines = |event_day, horizon, plan_proj, event_proj|
		if (event_day != "") event_lines(event_proj) else proj_lines(horizon, "", plan_proj)

	# The event card's day line, "in 59 days, 28 Feb": how far the event is
	# and its day and month. A day and month read as their next coming, so
	# the year shows only from the same day and month a year on, where the
	# two alone could name two days (year_shown).
	ev_when : I64, Str -> Str
	ev_when = |ahead, day| {
		dm = LiftPage.short_day(day)
		said = if (year_shown(ahead, day)) "${dm} ${Str.from_utf8_lossy(List.take_first(Str.to_utf8(day), 4))}" else dm
		if (ahead == 0) "today, ${said}"
		else if (ahead == 1) "tomorrow, ${said}"
		else "in ${I64.to_str(ahead)} days, ${said}"
	}

	# whether an event `ahead` days away lies on or past the same day and
	# month a year after today: the days from its date a year earlier (the
	# 28th for a 29 February) to it, 365 or 366, are no more than `ahead`
	year_shown : I64, Str -> Bool
	year_shown = |ahead, day| {
		b = Str.to_utf8(day)
		year = I64.from_str(Str.from_utf8_lossy(List.take_first(b, 4))) ?? 0
		md = Str.from_utf8_lossy(List.drop_first(b, 5))
		back = "${I64.to_str(year - 1)}-${if (md == "02-29") "02-28" else md}"
		match (StrengthTrend.day_number(back), StrengthTrend.day_number(day)) {
			(Ok(from), Ok(to)) => ahead >= to - from
			_ => Bool.False
		}
	}

	# The event card's projection lines: the projected fitness and form on
	# the event's day ("that day", or "today" on the day itself), then how
	# many of the days to it carry no plan and are filled by the forecast,
	# with those that have nothing to estimate from named, never hidden
	# (ADR 0009). A projected day with no plan takes the recent daily load
	# ("habit") or, with no recent training, nothing ("none"); a planned
	# session the engine could not price is "none" too, and its day, one of
	# `unpriced`, is no day without a plan.
	event_lines : Db.Projection -> List(Str)
	event_lines = |p| {
		n = List.len(p.days)
		free = List.drop_if(p.days, |d| List.contains(p.unpriced, d.day))
		unplanned = List.count_if(free, |d| d.source == "habit" or d.source == "none")
		nothing = List.count_if(free, |d| d.source == "none")
		if (!p.ok) [] else List.concat([Load.projected_on(if (n == 0) "today" else "that day", p.ctl, p.tsb)], days_line(n, unplanned, nothing))
	}

	# the event card's days line for `n` days to the event, `unplanned` of
	# them with no plan and `nothing` of those with nothing to estimate from;
	# none when every day is planned
	days_line : U64, U64, U64 -> List(Str)
	days_line = |n, unplanned, nothing| {
		ns = U64.to_str(n)
		us = U64.to_str(unplanned)
		of = if (unplanned == 1) "1 of the ${ns} days has no plan" else "${us} of the ${ns} days have no plan"
		them = if (unplanned == 1) "it" else "them"
		if (n == 0 or unplanned == 0) []
		else if (nothing == unplanned) [if (n == 1) "tomorrow has no plan and nothing to estimate it from" else "${of} and nothing to estimate ${them} from"]
		else if (nothing > 0) ["${of}; ${U64.to_str(nothing)} of ${them} ${if (nothing == 1) "has" else "have"} nothing to estimate from"]
		else if (unplanned == n) [if (n == 1) "tomorrow has no plan; the forecast fills it" else "none of the ${ns} days has a plan; the forecast fills them all"]
		else ["${of}; the forecast fills ${them}"]
	}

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
	hint_text = "1/2/3 range   TAB ${Chrome.tab_word(0)}   hover or arrows a day   R reload   U update   S screenshot   V record   G glow   Ctrl +/- resize   ESC quit"

	# a board with no day to draw says what fills it: the first run while no
	# activity exists (Chrome.first_run_text), the analyze while activities
	# exist unscored (Chrome.no_scored_text). One day on record is a series
	# too short for a line, not an empty database
	empty_text : Str
	empty_text = Chrome.first_run_text(Bool.False)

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
			Ok(ld) => "data as of ${ld} - `stride analyze`"
			Err(_) => ""
		}

	# the stale line as the window says it: the coach's words beside a coach
	# agent, a terminal step without one (core Say)
	stale_said : Ui.Model -> Str
	stale_said = |model|
		match List.last(model.days) {
			Ok(ld) => Say.coach_or(Chrome.answers(model), "data as of ${ld} - ask the coach to refresh", stale_text(model.days))
			Err(_) => ""
		}

	# a series' value on a day: 0 fitness, 1 fatigue, 2 form
	value_of : Db.Point, U8 -> F32
	value_of = |p, sel| if (sel == 0) p.ctl else if (sel == 1) p.atl else p.tsb

	last_point : List(Db.Point) -> Db.Point
	last_point = |data| (List.last(data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }

	# a series' meaning, which picks its colour: 0 fitness, 1 fatigue, 2 form
	sel_role : U8 -> Chart.Role
	sel_role = |sel| if (sel == 0) Fitness else if (sel == 1) Fatigue else Form

	# a KPI tile's number and caption, and a line's end label: the number
	# alone, in ink, the line's colour on the dot beside it
	kpi_value : List(Db.Point), U8 -> Str
	kpi_value = |data, sel| Db.reading(value_of(last_point(data), sel))

	kpi_short : U8 -> Str
	kpi_short = |sel| if (sel == 0) "fitness" else if (sel == 1) "fatigue" else "form"

	# The form card names when its value applies: the tile reads the
	# series' last day, and a day's form carries that day's load (ADR 0030).
	kpi_caption : U8 -> Str
	kpi_caption = |sel| if (sel == 0) "fitness - 42-day load avg" else if (sel == 1) "fatigue - 7-day load avg" else "form - after the day's load"

	end_text : List(Db.Point), U8 -> Str
	end_text = |data, sel| kpi_value(data, sel)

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
		card = chart_card(model)
		top = card.y + Theme.card_pad + legend_h(model) + legend_gap + key_band(model)
		left = Theme.pad_l + Theme.card_pad
		{ data, days, n: List.len(data), meas: take, off: List.len(model.data) - take, lo: lo_of(data), hi: hi_of(data), left, top, pw: model.win.w - left - Theme.pad_r - Theme.card_pad, ph: F32.max(0.0, card.y + card.h - Theme.card_pad - date_row - top) }
	}

	# the projected days the plot draws after the measured ones: the range's
	# share of the plan's span the model holds (drawn). A projection
	# continues a plotted series, so a board too short to plot draws none
	shown_proj : Ui.Model -> List(Db.ProjDay)
	shown_proj = |model| if (U64.min(model.range, List.len(model.data)) >= 2) drawn(model.board.proj, model.range) else []

	# whether the plot marks the event: its day is among the days the range
	# draws. ev_idx indexes the full series, measured and projected, so the
	# range's cut from the front shifts it and the range's share of the
	# projection bounds it
	marks_event : Ui.Model, Geom -> Bool
	marks_event = |model, g| model.board.ev_found and model.board.ev_idx >= g.off and model.board.ev_idx < g.off + g.n

	# a projected day's index in the plot, when `i` is one
	proj_day : Ui.Model, Geom, U64 -> Try(Db.ProjDay, [Measured])
	proj_day = |model, g, i| if (i < g.meas) Err(Measured) else List.get(model.board.proj, i - g.meas).map_err(|_| Measured)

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

	# a plan lies ahead and its projection could not be read: the terminal's
	# text, with the coach's words for a window beside a coach agent
	no_forecast_text : Str
	no_forecast_text = "the forecast could not be worked out - `stride project` shows why"

	no_forecast_coach : Str
	no_forecast_coach = "the forecast could not be worked out - ask the coach why"

	# the projection's key as the window says it: the failed forecast's step
	# in the coach's words beside a coach agent and as a terminal step
	# without one (core Say); any other key unchanged
	key_said : Bool, Str -> Str
	key_said = |agent, s| if (s == no_forecast_text) Say.coach_or(agent, no_forecast_coach, no_forecast_text) else s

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

	# A plot that cannot keep plot_least once the notes and the tiles have
	# given way gives way itself, its key with it: one line takes the
	# chart's place (gone_text), and no day card opens.
	# the plot's least height on a window that keeps its charts but is not
	# Full, where the band and the tiles have given way
	plot_floor : Ui.Model -> F32
	plot_floor = |model| if (Chrome.keeps_charts(model.win) and narrow(model.win.w)) 100.0 else plot_least

	plot_gone : Ui.Model -> Bool
	plot_gone = |model| plotted(model) and !(Chrome.keeps_charts(model.win)) and plot_h_for(model, key_rows(model), compact(model)) < plot_least

	# whether the board draws its plot
	plot_drawn : Ui.Model -> Bool
	plot_drawn = |model| plotted(model) and !(plot_gone(model))

	gone_text : Str
	gone_text = "the chart is hidden - make the window taller"

	# The day axis: the plot's width cut into one slot per day, each day at
	# its slot's centre, so the first and last days stand half a slot in
	# from the plot's edges and a bar a slot wide fits whole at either end.
	slot : Geom -> F32
	slot = |g| if (g.n == 0) g.pw else g.pw / U64.to_f32(g.n)

	x_at : Geom, U64 -> F32
	x_at = |g, i| g.left + slot(g) * (U64.to_f32(i) + 0.5)

	# the value scale: the range's extent, which lo_of and hi_of already
	# hold to a span past any one value, so the padding never binds here
	scale : Geom -> Chart.Scale
	scale = |g| Chart.padded(g.lo, g.hi, 1.0)

	y_at : Geom, F32 -> F32
	y_at = |g, v| Chart.y_at(scale(g), plot_box(g), v)

	# The key band between the legend and the plot: each of its notes from
	# a line of its own, in this order: an event record the database could
	# not read, the projection's key, the forecast check when the board
	# draws a projection, the split by sport, and the filled sessions' note
	# with a seeded start's label (note_text). Each wraps at a word to the
	# band's width (the split between its sports), so none is cut, and the
	# plot starts under the band.
	key_row : F32
	key_row = 18.0

	KeyNote : [Warn, Key, Check, Fam, Unloaded, Filled, Seed]

	key_notes : List(KeyNote)
	key_notes = [Warn, Unloaded, Filled, Fam, Seed, Key, Check]

	# the band's width, key_left to card_right
	key_room : F32 -> F32
	key_room = |win_w| card_right(win_w) - key_left

	# a note's lines as the band writes them, none when it has nothing to say
	key_lines : Ui.Model, KeyNote -> List(Str)
	key_lines = |model, note| {
		m = Scene.measure_of(model)
		room = key_room(model.win.w)
		wrap = |t| Wrap.to_room(m, t.s, t.size, Prose, room)
		match note {
			Warn => if (model.board.ev_warn_found) wrap(model.board.ev_warn) else []
			Key =>
				match List.first(List.keep_if(model.board.proj_keys, |k| k.r == model.range)) {
					Ok(k) => wrap({ ..k.t, s: key_said(Chrome.answers(model), k.t.s) })
					Err(_) => []
				}
			Check =>
				match model.board.proj_check {
					[t] if check_rows(model) > 0 => wrap(t)
					_ => []
				}
			Fam => if (Load.split_shown(range_parts(model))) Wrap.items(m, fam_items(range_parts(model)), fam_size, Prose, room) else []
			Unloaded => List.join(List.map(unloaded_lines(model), |t| Wrap.to_room(m, t, 11.0, Prose, room)))
			Filled => if (filled_text(model) == "") [] else Wrap.to_room(m, filled_text(model), 11.0, Prose, room)
			Seed => if (seed_text(model) == "") [] else Wrap.to_room(m, seed_text(model), 11.0, Prose, room)
		}
	}

	# The plot keeps at least plot_least, plot_floor on a window that keeps
	# its charts but is not Full. On a window too short for every note and
	# the tiles two to a row, the band's notes give way first: past
	# band_most lines, and on a window that keeps its charts but is not
	# Full past the first note, whole notes drop from the end, never part
	# of one, and a last line counts them (more_notes). If the plot is
	# still short, the tiles of a view narrower than Full stand in one
	# compact row of four (compact_span).
	plot_least : F32
	plot_least = 140

	band_most : U64
	band_most = 2

	# the plot's height for a band of `lines` lines, the tiles one row or
	# as many as the width lays them
	plot_h_for : Ui.Model, U64, Bool -> F32
	plot_h_for = |model, lines, one_row| {
		rows = if (one_row or List.is_empty(model.data) or !(narrow(model.win.w))) 1.0 else 2.0
		card_y = tiles_top(model) + rows * tile_h_of(model, one_row and narrow(model.win.w)) + (rows - 1.0) * tile_gap + Theme.card_gap
		band = if (lines == 0) 0.0 else U64.to_f32(lines) * key_row + 6.0
		model.win.h - Theme.card_floor - Theme.card_pad - date_row - (card_y + Theme.card_pad + legend_h(model) + legend_gap + band)
	}

	# The band as drawn, laid out once: each note's lines as shown, how many
	# notes it leaves out, and its rows, the count's line among them. A
	# capped band keeps notes whole in key_notes' order while they fit in
	# band_most lines, and from the first that does not, drops every note
	# after it whole into the count; the first note stays whatever its
	# length, so it is the last to go.
	Band : { notes : List({ note : KeyNote, lines : List(Str) }), dropped : U64, rows : U64 }

	notes_band : Ui.Model -> Band
	notes_band = |model|
		match model.board.laid {
			Laid(l) => l.band
			Unlaid => notes_band_of(model)
		}

	notes_band_of : Ui.Model -> Band
	notes_band_of = |model| {
		full = List.keep_if(List.map(key_notes, |n| { note: n, lines: key_lines(model, n) }), |e| !(List.is_empty(e.lines)))
		total = List.fold(full, 0, |a, e| a + List.len(e.lines))
		# on a window that keeps its charts but is not Full, every note past
		# the first goes into the count before the plot falls under its goal
		first_only = Chrome.keeps_charts(model.win) and narrow(model.win.w)
		most = if (first_only) 0 else band_most
		cap = (if (first_only) List.len(full) > 1 else total > band_most) and plot_h_for(model, total, Bool.False) < plot_least
		kept =
			if cap {
				(
					List.fold(
						full,
						{ used: 0, open: Bool.True, out: [] },
						|acc, e| {
							n = List.len(e.lines)
							if acc.open and (List.is_empty(acc.out) or acc.used + n <= most) {
								{ used: acc.used + n, open: Bool.True, out: List.append(acc.out, e) }
							} else {
								{ ..acc, open: Bool.False }
							}
						},
					)
				).out
			} else {
				full
			}
		dropped_n = List.len(full) - List.len(kept)
		{ notes: kept, dropped: dropped_n, rows: List.fold(kept, 0, |a, e| a + List.len(e.lines)) + (if (dropped_n > 0) 1 else 0) }
	}

	# whether the tiles of a view narrower than Full stand in one row
	compact : Ui.Model -> Bool
	compact = |model|
		match model.board.laid {
			Laid(l) => l.compact
			Unlaid => compact_of(model)
		}

	compact_of : Ui.Model -> Bool
	compact_of = |model| narrow(model.win.w) and !(List.is_empty(model.data)) and plot_h_for(model, (notes_band(model)).rows, Bool.False) < plot_least

	# a note's lines in a band as drawn
	lines_in : Band, KeyNote -> List(Str)
	lines_in = |b, note| ((List.first(List.keep_if(b.notes, |e| e.note == note))).map_ok(|e| e.lines)) ?? []

	more_notes : U64 -> Str
	more_notes = |n| if (n == 1) "1 more note - make the window taller" else "${U64.to_str(n)} more notes - make the window taller"

	key_rows : Ui.Model -> U64
	key_rows = |model| (notes_band(model)).rows

	# the forecast check's rows: one when the board draws a projection and
	# the check has a line, else none
	check_rows : Ui.Model -> U64
	check_rows = |model|
		match model.board.proj_check {
			[_] if !(List.is_empty(shown_proj(model))) => 1
			_ => 0
		}

	# the top of a note's first line: under every line of the notes before it
	key_row_y : Ui.Model, Geom, KeyNote -> F32
	key_row_y = |model, g, note| key_row_y_in(notes_band(model), g, note)

	key_row_y_in : Band, Geom, KeyNote -> F32
	key_row_y_in = |b, g, note| {
		before = List.take_first(b.notes, (List.find_first_index(b.notes, |e| e.note == note)) ?? 0)
		lines = List.fold(before, 0, |a, e| a + List.len(e.lines))
		g.top - band_h(b.rows) + 3.0 + U64.to_f32(lines) * key_row
	}

	# The families the board names: each one with load on a measured day the
	# range draws, fittest first, every value the family's own on the
	# series' last day (Db.load_family_today!), the day the fitness and
	# fatigue tiles read. A board with no plot names none.
	range_fams : Ui.Model -> List(Db.FamFit)
	range_fams = |model| {
		plotted_days = List.take_last(model.days, U64.min(model.range, List.len(model.data)))
		match List.first(plotted_days) {
			Ok(from) if plotted(model) => List.keep_if(model.board.fam_fit, |f| is_date(f.last) and !(earlier(f.last, from)))
			_ => []
		}
	}

	# The board's split by sport (core Load.split_parts): the families the
	# range names, then every other family as the earlier sports, so the
	# parts sum to the fitness and fatigue the tiles read. A board with no
	# plot has no split. Form has none either.
	range_parts : Ui.Model -> List({ name : Str, ctl : F64, atl : F64 })
	range_parts = |model| {
		named = range_fams(model)
		left = List.drop_if(model.board.fam_fit, |f| List.any(named, |n| n.fam == f.fam))
		rest = { known: !(List.is_empty(left)), ctl: List.fold(left, 0.0, |t, f| t + f.fit), atl: List.fold(left, 0.0, |t, f| t + f.fat) }
		if (plotted(model)) Load.split_parts(List.map(named, |f| { family: f.fam, ctl: f.fit, atl: f.fat }), rest) else []
	}

	# the split's items: each part beside its fitness and its fatigue (core
	# Load.pair_split), the first after the split's head
	fam_items : List({ name : Str, ctl : F64, atl : F64 }) -> List(Str)
	fam_items = |parts| List.map_with_index(parts, |p, i| if (i == 0) "${fam_head}${Load.pair_split([p])}" else Load.pair_split([p]))

	fam_head : Str
	fam_head = "fitness / fatigue by sport: "

	fam_size : F32
	fam_size = 11.0

	# The note the board writes when the days it plots hold sessions whose
	# load the engine approximated (Db.Filled): their count over every sport
	# (Chrome.filled_note), between the first and the last measured day the
	# range draws. A board with no plot writes none.
	filled_text : Ui.Model -> Str
	filled_text = |model| {
		plotted_days = List.take_last(model.days, U64.min(model.range, List.len(model.data)))
		match (List.first(plotted_days), List.last(plotted_days)) {
			(Ok(from), Ok(to)) if plotted(model) => Chrome.filled_note(Chrome.filled_between(model.filled, from, to), "")
			_ => ""
		}
	}

	# The label of a seeded start (Chrome.seed_note) while the seed still
	# moves the numbers of the first day the range draws, the rule weeks
	# labels its first drawn week by. A board with no plot writes none.
	seed_text : Ui.Model -> Str
	seed_text = |model| if (plotted(model)) Chrome.seed_note(model.seed, U64.to_i64_wrap(model.range)) else ""

	# The note the board writes when the days it plots hold sessions with no
	# load yet (Db.DaySessions, the read day_notes comes from), one line for
	# each kind, by what gives them a load: those the engine scored with no
	# load, which a rating scores, first, then those not scored yet, which
	# analyze scores, each with how many of the plotted sessions it counts
	# and its step, in the coach's words when a coach agent can answer
	# (Chrome.answers). The days themselves carry an outline (unloaded_bars).
	# A board with no plot writes none.
	unloaded_lines : Ui.Model -> List(Str)
	unloaded_lines = |model| {
		plotted_days = List.take_last(model.days, U64.min(model.range, List.len(model.data)))
		match (List.first(plotted_days), List.last(plotted_days)) {
			(Ok(from), Ok(to)) if plotted(model) => {
				in_range = List.keep_if(model.day_counts, |d| !(earlier(d.day, from)) and !(earlier(to, d.day)))
				count = |f| List.fold(in_range, 0, |a, d| a + f(d))
				unloaded_note(count(|d| d.sessions), count(|d| d.unscored), count(|d| d.waiting), Chrome.answers(model))
			}
			_ => []
		}
	}

	# `unscored` and `waiting` of `sessions`, each said with the step that
	# gives them a load when there are any
	unloaded_note : I64, I64, I64, Bool -> List(Str)
	unloaded_note = |sessions, unscored, waiting, agent| {
		of = |n, one, many| {
			pl = n > 1
			if (n == sessions and pl) "your ${n.to_str()} sessions ${many}"
			else if (n == sessions) "your session ${one}"
			else "${n.to_str()} of your ${sessions.to_str()} sessions ${if (pl) many else one}"
		}
		them = |n| if (n > 1) "them" else "it"
		rated = if (unscored <= 0) [] else [Say.step(agent, "${of(unscored, "has no load yet", "have no load yet")} - ${Say.rate_step(unscored > 1)}")]
		scored = if (waiting <= 0) [] else [Say.coach_or(agent, "${of(waiting, "is not scored yet", "are not scored yet")} - ask the coach to score ${them(waiting)}", "${of(waiting, "is not scored yet", "are not scored yet")} - `stride analyze`")]
		List.concat(rated, scored)
	}

	expect unloaded_note(3, 2, 0, Bool.True) == ["2 of your 3 sessions have no load yet - rate how hard they felt on Strava, or tell the coach"]
		and unloaded_note(3, 1, 0, Bool.True) == ["1 of your 3 sessions has no load yet - rate how hard it felt on Strava, or tell the coach"]
		and unloaded_note(2, 2, 0, Bool.False) == ["your 2 sessions have no load yet - rate how hard they felt on Strava, or in a terminal: stride rate <id> <1-10>"]
		and unloaded_note(1, 1, 0, Bool.True) == ["your session has no load yet - rate how hard it felt on Strava, or tell the coach"]
		and unloaded_note(3, 0, 0, Bool.True) == []
		and unloaded_note(3, 0, 1, Bool.True) == ["1 of your 3 sessions is not scored yet - ask the coach to score it"]
		and unloaded_note(3, 0, 1, Bool.False) == ["1 of your 3 sessions is not scored yet - in a terminal: stride analyze"]
		and unloaded_note(5, 0, 5, Bool.True) == ["your 5 sessions are not scored yet - ask the coach to score them"]
		and unloaded_note(5, 0, 5, Bool.False) == ["your 5 sessions are not scored yet - in a terminal: stride analyze"]
		and unloaded_note(13, 2, 1, Bool.True) == ["2 of your 13 sessions have no load yet - rate how hard they felt on Strava, or tell the coach", "1 of your 13 sessions is not scored yet - ask the coach to score it"]

	# the key band's last row: the filled sessions' note and the seeded
	# start's label, each when it has something to say
	note_text : Ui.Model -> Str
	note_text = |model| Str.join_with(List.keep_if([filled_text(model), seed_text(model)], |t| !(Str.is_empty(t))), " · ")

	key_band : Ui.Model -> F32
	key_band = |model| band_h(key_rows(model))

	# a band's height for its rows
	band_h : U64 -> F32
	band_h = |n| if (n == 0) 0.0 else U64.to_f32(n) * key_row + 6.0

	# an event tile's line cut after its last word that fits, with three
	# dots, for a face wider than the one that cut it at load
	cut_words : Scene.Measure, List(Str), F32, F32 -> Str
	cut_words = |measure, words, size, room| {
		line = "${Str.join_with(words, " ")}..."
		if (List.len(words) <= 1 or measure(line, size, Prose) <= room) line else cut_words(measure, List.drop_last(words, 1), size, room)
	}

	# the key band's rectangle, across the chart card's room (key_left to
	# card_right)
	key_box : Ui.Model, Geom -> Labels.Rect
	key_box = |model, g| { x: key_left, y: g.top - key_band(model), w: card_right(model.win.w) - key_left, h: key_band(model) }

	plot_box : Geom -> Labels.Rect
	plot_box = |g| { x: g.left, y: g.top, w: g.pw, h: g.ph }

	# the value axis: a tick at every step inside the scale, the step the
	# smallest that keeps the axis to twelve ticks; fitness, fatigue and form
	# are points and carry no unit
	ticks : Geom -> List(Chart.Tick)
	ticks = |g| Chart.ticks(scale(g), plot_box(g), Chart.nice_step(scale(g), 12), Points)

	# the values the three lines end on, fitness first, at the last day the
	# board draws
	end_values : Geom -> List(Chart.Stated)
	end_values = |g| {
		last = last_point(g.data)
		x = x_at(g, if (g.n == 0) 0 else g.n - 1)
		Chart.stated(List.map([0.U8, 1, 2], |sel| { kind: End, at: { x, y: y_at(g, value_of(last, sel)) }, value: end_text(g.data, sel), role: sel_role(sel) }))
	}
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

	# A measured day a session fell on that the engine could not score has no
	# load to draw, and an empty slot would read as a rest day: it takes an
	# unfilled outline at its place, unloaded_h tall, in the rug's faint ink
	# (ADR 0009).
	unloaded_h : F32
	unloaded_h = 6

	unloaded_bars : Ui.Model, Geom -> List(Labels.Rect)
	unloaded_bars = |model, g| {
		bw = bar_w(g)
		base = g.top + g.ph
		List.keep_oks(
			List.map_with_index(List.take_first(g.data, g.meas), |p, i| { p, i }),
			|e| {
				day = (List.get(g.days, e.i)) ?? ""
				if (e.p.tss <= 0.0 and List.contains(model.unloaded, day)) Ok({ x: x_at(g, e.i) - bw / 2.0, y: base - unloaded_h, w: bw, h: unloaded_h }) else Err(Rest)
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

	# The board's title row (Chrome.title_row): its lead names the range and
	# the series' last day, and its controls are the range, 30, 60 and 90
	# days, then the form verdict's status chip, the last, once the series
	# holds a day to read it from. Everything under the row moves down by
	# its drop.
	title : Ui.Model -> Chrome.TitleRow
	title = |model| Chrome.title_row(Scene.measure_of(model), model.win.w, lead_text(model), if (List.is_empty(model.data)) [Segmented.span(Theme.range_labels)] else [Segmented.span(Theme.range_labels), Theme.status_w])

	# the lead: the range and the series' last day, none with no day
	lead_text : Ui.Model -> Str
	lead_text = |model| if (List.is_empty(model.days)) "" else sub_text(model.range, as_of(model.days))

	range_control : Ui.Model -> Segmented.Control
	range_control = |model| {
		row = title(model)
		x = (List.first(row.xs)) ?? Theme.edge_l
		y = (List.first(row.ys)) ?? row.y
		Segmented.down(Segmented.from(x, Theme.range_labels, Segmented.index_of(Theme.range_labels, "${U64.to_str(model.range)}d")), y - Theme.chip_top)
	}

	head_drop : Ui.Model -> F32
	head_drop = |model| (title(model)).drop

	range_of : Ui.Model -> Segmented.Control
	range_of = |model| range_control(model)

	# the form verdict, worn as a status chip: the same TSB the teal line
	# ends on, its band in the short words core.Load keeps for the chip
	# (Load.form_short), so the board answers "how am I?" before any axis
	# does. Wide enough for the longest of them, 23 characters, beside the
	# color dot.
	verdict_box : Ui.Model -> Labels.Rect
	verdict_box = |model| {
		row = title(model)
		{ x: (List.get(row.xs, 1)) ?? Theme.status_x(model.win.w), y: (List.get(row.ys, 1)) ?? row.y, w: Theme.status_w, h: Theme.chip_bottom - Theme.chip_top }
	}

	# the zero rule's caption spots: along the rule just above it, at its
	# left end, its right end, then stepping inward from the right; then
	# just past the rule's right end; then, when the rule runs inside the
	# load rug, the same row lifted in three steps to just above the
	# tallest bar, which no bar reaches. The placer takes the first spot
	# clear of every load bar and label and, among those, one no series
	# crosses.
	zero_spots : Geom -> List(Scene.Anchor)
	zero_spots = |g| {
		zy = y_at(g, 0.0)
		right = g.left + g.pw - 6.0
		along = |y| List.concat([{ x: g.left + 6.0, y, align: Left }, { x: right, y, align: Right }], List.map([1, 2, 3, 4, 5], |k| { x: right - g.pw * U64.to_f32(k) / 6.0, y, align: Right }))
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
	# the cursor nears the right edge, and held inside the plot when the
	# plot is too narrow for it on either side of the cursor. A projected
	# day says so in its header and names where its load came from
	# (planned_load_row); it carries no done line, since nothing on it has
	# been done yet.
	# the note lines the day card has room for under its rows: the plot's
	# height past the card's 116 points, 14 a line
	note_room : Geom -> U64
	note_room = |g| F32.floor_to_u64_try((g.ph - tip_full) / 14.0) ?? 0

	# The day's note on its card: whole, in up to four lines and no more than
	# a short plot holds under the rows, or left out where it does not fit
	# whole, as every note is.
	day_note_lines : Geom, Str -> List(Str)
	day_note_lines = |g, note| {
		lines = Wrap.wrap(note, Wrap.cols_for(F32.min(240.0, g.pw) - 20.0, 6.7))
		if (List.len(lines) <= U64.min(4, note_room(g))) lines else []
	}

	# the day card's height with its four rows and no note, and a row's pitch
	tip_full : F32
	tip_full = 116

	tip_row : F32
	tip_row = 19

	tip_card : Ui.Model, Geom, U64, Db.Point, Scene.Measure -> { box : Labels.Rect, lines : List(Labels.Label(Scene.Item)), dots : List({ at : Marks.Pt, role : Chart.Role }) }
	tip_card = |model, g, i, hp, measure| {
		hx = x_at(g, i)
		day = (List.get(g.days, i)) ?? ""
		# no wider than the plot, which a Narrow view's may be
		tip_w = F32.min(240.0, g.pw)
		planned = proj_day(model, g, i)
		note_lines =
			match planned {
				Ok(_) => []
				Err(_) => day_note_lines(g, Db.note_for(model.day_notes, day))
			}
		# on a plot too short for the whole card, the card keeps the three
		# readings and leaves the load row out
		rows_n = if (g.ph < tip_full) 3 else 4
		base = tip_full - 9.0 - U64.to_f32(4 - rows_n) * tip_row
		tip_h = base + U64.to_f32(List.len(note_lines)) * 14.0 + 9.0
		beside = if (hx + 14.0 + tip_w > g.left + g.pw) (hx - 14.0 - tip_w) else hx + 14.0
		tip_x = F32.max(g.left, F32.min(beside, g.left + g.pw - tip_w))
		# The card stands key_rows_h under the plot's top, for a measured day as
		# for a projected one, where the plot holds it there; on a narrow
		# window, or a plot too short for that, as high as the plot holds it,
		# from 8 px under the plot's top. The key band stands over the plot,
		# so a card anywhere in the plot is clear of it.
		tip_y = if (narrow(model.win.w) or g.top + key_rows_h + 8.0 + tip_h > g.top + g.ph) F32.max(g.top, F32.min(g.top + 8.0, g.top + g.ph - tip_h)) else g.top + key_rows_h + 8.0
		box = { x: tip_x, y: tip_y, w: tip_w, h: tip_h }
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, box)
		load_row = match planned {
			Ok(pd) => planned_load_row(pd)
			Err(_) => { lbl: "Load", v: Db.load_text(hp.tss, Db.held(model.day_notes, day)) }
		}
		head = match planned {
			Ok(_) => "${day} projected"
			Err(_) => day
		}
		rows = [
			{ lbl: "Fitness", v: Db.reading(hp.ctl), role: Fitness },
			{ lbl: "Fatigue", v: Db.reading(hp.atl), role: Fatigue },
			{ lbl: "Form", v: Db.reading(hp.tsb), role: Form },
			{ lbl: load_row.lbl, v: load_row.v, role: Rug },
		]
		row_lines = List.join(
			List.map_with_index(
				List.take_first(rows, rows_n),
				|r, ri| {
					ry = tip_y + 28.0 + U64.to_f32(ri) * 19.0
					[fix(Scene.data(r.lbl, 12.0, Theme.ink_muted), tip_x + tip_key_x, ry, Left), fix(Scene.data(r.v, 12.0, Theme.ink), tip_x + tip_w - 10.0, ry, Right)]
				},
			),
		)
		notes = List.map_with_index(note_lines, |ln, li| fix(Scene.data(ln, 11.0, Theme.ink_faint), tip_x + 10.0, tip_y + base + U64.to_f32(li) * 14.0, Left))
		dots = List.map_with_index(List.take_first(rows, 3), |r, ri| { at: { x: tip_x + 14.0, y: tip_y + 34.0 + U64.to_f32(ri) * 19.0 }, role: r.role })
		{ box, lines: List.join([[fix(Scene.data(head, 12.0, Theme.ink), tip_x + 10.0, tip_y + 8.0, Left)], row_lines, notes]), dots }
	}

	# where a card row's name starts: right of the dot that carries its
	# series' colour
	tip_key_x : F32
	tip_key_x = 24.0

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
	owned = |model0, measure| {
		model = laid(model0)
		List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))
	}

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

	# a value tick, placed last: one that would meet the chrome is dropped
	prio_tick : U64
	prio_tick = 8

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
				[fix(Scene.data(band.label, 12.0, Theme.ink), (verdict_box(model)).x + 26.0, (verdict_box(model)).y + 5.0, Left, verdict_box(model))]
			}
			Err(_) => []
		}
		# a KPI card's number on its top padding, its caption on its bottom
		# padding, so every card keeps tile_pad above its first line and below
		# its last
		small = compact(model)
		pad = pad_of(model)
		tiles = List.join(
			List.map_with_index(
				if (List.is_empty(model.data)) [] else model.board.kpis,
				|k, i| {
					tb = tile_box(model, i)
					num = if (small) Scene.data(kpi_value(model.data, k.sel), c_num, Theme.ink) else Scene.prepared(k.v, kpi_value(model.data, k.sel), kpi_size, Data, Theme.ink)
					[
						fix(num, tile_text_x(model, i), tb.y + pad, Left, tb),
						fix(if (tb.w >= kpi_full_w and !small) Scene.prepared(k.cap, kpi_caption(k.sel), cap_size, Prose, ink_faint) else Scene.prose(kpi_short(k.sel), cap_size, ink_faint), tile_text_x(model, i), tb.y + tb.h - pad - cap_size, Left, tb),
					]
				},
			),
		)
		# the event tile: its lines stacked tile_line_gap apart from the
		# card's top padding (ev_stack), or in the compact row its days over
		# its name (ev_short)
		ev_box = tile_box(model, 3)
		ev_x = tile_text_x(model, 3)
		stack =
			if small {
				List.prepend(List.map(ev_compact_lines(model), |l| { item: Scene.prose(l, cap_size, ink_faint), size: cap_size, c: ink_faint }), { item: Scene.data(model.board.ev_short.lead, c_num, Theme.ink), size: c_num, c: Theme.ink })
			} else {
				ev_drawn(model)
			}
		ev_tile = if (List.contains(tiles_shown(model), 3)) List.map2(stack, stack_tops(ev_box.y + pad, List.map(stack, |l| l.size)), |l, y| fix({ ..l.item, color: l.c }, ev_x, y, Left, ev_box)) else []
		chips = Segmented.texts(range_of(model), measure, List.map(model.subs, |s| s.chip))
		# the subtitle, the view's title line, names the range and the series'
		# last day, so a board with no day carries none; a narrow window,
		# whose range control and verdict take its row, carries none
		sub = Chrome.title_texts(measure, win_w, title(model), panel)
		# a key note's lines, each at the spots `spots` gives for its top
		kb0 = key_box(model, g)
		band_now = notes_band(model)
		note_at = |note, size, color, spots, prio| List.map_with_index(lines_in(band_now, note), |l, i| Scene.kept(measure, Scene.prose(l, size, color), spots(key_row_y_in(band_now, g, note) + U64.to_f32(i) * key_row), prio, kb0))
		right_first = |y| [{ x: card_right(model.win.w), y, align: Right }, { x: g.left + 6.0, y, align: Left }]
		# an event the database could not read says so on the key band's first
		# row, right first: the header rows belong to the pills and chips
		warn = note_at(Warn, model.board.ev_warn.size, Theme.alarm_c, right_first, prio_warn)
		# bottom-right status corner, mirroring the hint line
		stale = if (model.board.stale_found) [fix(Scene.prose(stale_said(model), 13.0, ink_faint), win_w - 40.0, win_h - 30.0, Right, panel)] else []
		# a line the board writes in place of its plot, inside the chart's
		# card, in as many lines as the card's width needs
		card = chart_card(model)
		inner = Marks.room(card)
		said = |it| List.map_with_index(said_lines(measure, it, inner.w), |l, k| fix(l, inner.x, inner.y + U64.to_f32(k) * (it.size + 6.0), Left, card))
		body =
			if model.has_error {
				said(Scene.txt(model.status, Prose, Theme.alarm_c))
			} else if Chrome.unscored(model) {
				said(Scene.prose(Chrome.no_scored_text(Chrome.answers(model)), 16.0, ink_muted))
			} else {
				match Chart.state(List.len(model.data), 2) {
					Empty => said(Scene.prose(Chrome.first_run_text(Chrome.answers(model)), 16.0, ink_muted))
					Sparse => said(Scene.prose(one_day_text, 16.0, ink_muted))
					# the footer shares its row with the stale note, its hints ending
					# foot_gap short of it
					Plot => List.concat(if (plot_gone(model)) said(Scene.prose(gone_text, 13.0, Theme.ink_faint)) else plot_texts(model, measure, g), Chrome.foot_to(model, measure, hint_text, if (model.board.stale_found) win_w - 40.0 - measure(stale_said(model), 13.0, Prose) - Chrome.foot_gap else Theme.right_edge(win_w)))
				}
			}
		List.join([verdict, tiles, ev_tile, chips, sub, legend_texts(model, measure), warn, stale, body])
	}

	# An Item in the lines a room holds: itself while it fits, else its
	# words packed greedily into fresh lines no wider than the room.
	said_lines : Scene.Measure, Scene.Item, F32 -> List(Scene.Item)
	said_lines = |measure, it, room|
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

	plot_texts : Ui.Model, Scene.Measure, Geom -> List(Labels.Label(Scene.Item))
	plot_texts = |model, measure, g| {
		card = chart_card(model)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		# the value ticks beside their gridlines (ticks), and the date labels
		# under the plot, the same number of days apart (Chart.date_idxs)
		box = plot_box(g)
		ylabels = Chart.tick_texts(measure, ticks(g), box, prio_tick, card)
		dates = Chart.x_texts(measure, List.keep_oks(Chart.date_idxs(g.n), |di| List.get(g.days, di).map_ok(|d| { x: x_at(g, di), label: Str.drop_first_bytes(d, 5) ?? d })), box, card)
		# The values the lines end on, in a column (Chart.end_texts): at the
		# projection's last day when the board draws one, else the latest
		# measured day, right-aligned on the card's inner right edge
		# (card_right); a value too wide to clear the plot there starts just
		# past the plot instead, and in a face too wide for that ends on the
		# card's edge.
		ends = Chart.end_texts(measure, end_values(g), { edge: card_right(model.win.w), past: g.left + g.pw + 8.0, outer: card.x + card.w }, prio_end, card)
		# a key note's lines, each at the spots `spots` gives for its top
		kb0 = key_box(model, g)
		band_now = notes_band(model)
		note_at = |note, size, color, spots, prio| List.map_with_index(lines_in(band_now, note), |l, i| Scene.kept(measure, Scene.prose(l, size, color), spots(key_row_y_in(band_now, g, note) + U64.to_f32(i) * key_row), prio, kb0))
		right_first = |y| [{ x: card_right(model.win.w), y, align: Right }, { x: g.left + 6.0, y, align: Left }]
		# the projection's key in the band over the plot, naming the days the
		# range being viewed draws: just past the last measured day, else the
		# plot's right end. A board drawing no projection says so at the
		# plot's right end
		key_size = (List.first(List.keep_if(model.board.proj_keys, |k| k.r == model.range))).map_ok(|k| k.t.size) ?? 11.0
		kx = x_at(g, g.meas - 1) + 8.0
		rx = card_right(model.win.w)
		past_first = |y| if (g.n > g.meas) [{ x: kx, y, align: Left }, { x: rx, y, align: Right }] else [{ x: rx, y, align: Right }]
		key = note_at(Key, key_size, ink_faint, past_first, prio_key)
		# the forecast check on the band's next row, at the same two ends
		check_size =
			match model.board.proj_check {
				[t] => t.size
				_ => 11.0
			}
		check = if (g.n > g.meas) note_at(Check, check_size, ink_faint, |y| [{ x: kx, y, align: Left }, { x: rx, y, align: Right }], prio_check) else []
		# each family's own fitness and fatigue: the overall values sum every
		# sport, so these lines say how much of each every sport holds; a
		# split of one part writes none, and the career tab names every
		# family's fitness
		sports = note_at(Fam, fam_size, ink_faint, |y| [{ x: rx, y, align: Right }], prio_check)
		# the filled sessions' note and the seeded start's label (note_text) on
		# the band's last rows, at the content's right edge, else from the
		# plot's left
		unloaded = note_at(Unloaded, 11.0, ink_faint, right_first, prio_check)
		filled = note_at(Filled, 11.0, ink_faint, right_first, prio_check)
		seed = note_at(Seed, 11.0, ink_faint, right_first, prio_check)
		# the count of the notes a short window leaves out, on the band's last line
		counted = if (band_now.dropped > 0) [Scene.kept(measure, Scene.prose(more_notes(band_now.dropped), 11.0, ink_faint), right_first(g.top - band_h(band_now.rows) + 3.0 + U64.to_f32(band_now.rows - 1) * key_row), prio_check, kb0)] else []
		# the event marker's name beside its dashed line, left first. ev_idx
		# indexes the full series, so it shifts by the days the range cut,
		# and an event past the days the range draws has no marker.
		event =
			if marks_event(model, g) {
				ex = x_at(g, model.board.ev_idx - g.off)
				[Scene.free(measure, Scene.txt(model.board.ev_label, Prose, ink_muted), [{ x: ex - 6.0, y: g.top + 4.0, align: Right }, { x: ex + 6.0, y: g.top + 4.0, align: Left }], prio_event, plot_box(g))]
			} else {
				[]
			}
		# the zero rule's caption, what form above it means, at the first of
		# its spots (zero_spots) clear of the bars, the lines and the labels
		zero = [Scene.kept(measure, Scene.prose(zero_text, 11.0, ink_faint), zero_spots(g), prio_zero, card)]
		List.join([ylabels, dates, ends, key, check, unloaded, filled, seed, sports, counted, event, zero])
	}

	# what the board's labels keep off: the chrome, the chips, the tiles and
	# the load bars, and the three series lines
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		shapes = List.join([Chrome.boxes(model, measure), List.map((range_of(model)).segs, |s| s.hit), [verdict_box(model)], List.map(tiles_shown(model), |i| tile_box(model, i))])
		if plot_drawn(model) {
			g = geom(model)
			{ boxes: List.join([shapes, List.map(bars(g), |b| b.box), List.map(end_values(g), Chart.dot_box)]), segs: series_segs(g) }
		} else {
			{ boxes: shapes, segs: [] }
		}
	}

	# the shapes no text may cover but its own: the pills, the chips, the
	# tiles, the chart's card and every load bar
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model0| {
		model = laid(model0)
		shapes = List.join([
			Chrome.marks(model),
			Segmented.marks(range_of(model)),
			if (List.is_empty(model.data)) [] else [{ key: "the form chip", box: verdict_box(model) }],
			boxes(model),
		])
		if (plot_drawn(model)) List.concat(shapes, List.map(bars(geom(model)), |b| { key: if (b.planned) "the planned load bar on ${b.day}" else "the load bar on ${b.day}", box: b.box })) else shapes
	}

	# The zero rule's caption stands on a pill in the card's colour, 2
	# points round its text, drawn over the series and under the text, so
	# a line that crosses the caption never breaks its words.
	backings : List(Labels.Placed(Scene.Item)) -> List(Labels.Rect)
	backings = |placed| List.map(List.keep_if(placed, |p| p.item.text == zero_text), |p| { x: p.box.x - 2.0, y: p.box.y - 2.0, w: p.box.w + 4.0, h: p.box.h + 4.0 })

	# The band and the tiles' row laid out once for a frame: the model with
	# them held (StateBoard's laid), which every helper reads in place of
	# laying them out again. A model the window keeps never holds them, so
	# each frame lays out its own.
	laid : Ui.Model -> Ui.Model
	laid = |model| {
		bare = { ..model, board: { ..model.board, laid: Unlaid } }
		band = notes_band_of(bare)
		with_band = { ..bare, board: { ..bare.board, laid: Laid({ band, compact: Bool.False }) } }
		{ ..bare, board: { ..bare.board, laid: Laid({ band, compact: compact_of(with_band) }) } }
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model0, frame| {
		model = laid(model0)
		measure = Scene.measure_of(model)
		placed = scene(model, measure)
		Marks.draw!(frame, List.concat(board_shapes(model), List.join(List.map(backings(placed), |b| Marks.round(b, Theme.chip_r, Theme.card)))))
		Scene.draw!(frame, model, placed)
		# hover OR arrow-cursor: the selected day gets a crosshair and dots,
		# and its values print in a card over everything
		if plot_drawn(model) {
			g = geom(model)
			match hovered(model, g) {
				Ok(i) =>
					match List.get(g.data, i) {
						Ok(hp) => {
							card = tip_card(model, g, i, hp, measure)
							Marks.draw!(frame, List.join([focus_shapes(g, i, hp), Marks.layer(card.box), Chart.shapes(List.map(card.dots, |d| Dots({ pts: [d.at], size: Changed, role: d.role })))]))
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
		Chart.shapes(List.prepend(List.map([0.U8, 1, 2], |sel| Dots({ pts: [{ x: hx, y: y_at(g, value_of(hp, sel)) }], size: Changed, role: sel_role(sel) })), Cursor({ x: hx, y0: g.top, y1: g.top + g.ph })))
	}

	# the dot a KPI tile's number wears its series' colour on: Event-sized,
	# centred on the number's line, the card's padding (pad_of) in from its
	# right edge
	kpi_dot : Ui.Model, U64 -> Marks.Pt
	kpi_dot = |model, i| {
		tb = tile_box(model, i)
		pad = pad_of(model)
		{ x: tb.x + tb.w - pad - Marks.dot_r(Mid), y: tb.y + pad + (if (compact(model)) c_num else kpi_size) / 2.0 }
	}

	# the board's marks under its text: the verdict chip in its band's
	# colour with its dot, the tiles and the chart's card, the range chips,
	# the legend's swatches, and with a plot its grid, the zero line, the
	# load rug (a measured day's bar filled, a planned one's hollow), the
	# area under fitness over the measured days, the event marker and the
	# three lines, each solid over the measured days and dashed over the
	# projection
	board_shapes : Ui.Model -> List(Marks.Shape)
	board_shapes = |model| {
		verdict = match List.last(model.data) {
			Ok(lp) => {
				vb = verdict_box(model)
				c = (Hud.form_band(lp.tsb)).c
				List.concat(Chrome.status_chip(vb, c), Marks.dot({ x: vb.x + 14.0, y: vb.y + 11.0 }, Data, c))
			}
			Err(_) => []
		}
		kpi_dots = if (List.is_empty(model.data)) [] else Chart.shapes(List.map_with_index(model.board.kpis, |k, i| Dots({ pts: [kpi_dot(model, i)], size: Event, role: sel_role(k.sel) })))
		chips = Segmented.shapes(range_of(model), model.mouse_x, model.mouse_y)
		List.join([verdict, Marks.boxes(boxes(model)), legend_marks(model), kpi_dots, chips, if (plot_drawn(model)) plot_shapes(model, geom(model)) else []])
	}

	# The plot as the chart module draws it: the grid at the ticks, the zero
	# rule, the load rug (a measured day's bar filled, a planned one's
	# outlined), the area under fitness over the measured days, the event
	# marker, the three lines straight day to day, each solid over the
	# measured days and dashed over the projection, and the dots the end
	# values wear once the lines have swept in.
	plot_shapes : Ui.Model, Geom -> List(Marks.Shape)
	plot_shapes = |model, g| {
		x_max = g.left + g.pw
		zy = y_at(g, 0.0)
		bs = bars(g)
		measured = List.take_first(g.data, g.meas)
		# the draw-in: for half a second after arriving on this view, each
		# series sweeps left to right, a segment drawn once the eased sweep
		# reaches its start
		age_in = model.tick - model.view_anim
		sweep = if (model.view_anim == 0 or age_in >= 30) (1.0) else {
			p = U64.to_f32(age_in) / 30.0
			1.0 - (1.0 - p) * (1.0 - p)
		}
		limit = sweep * U64.to_f32(g.n - 1)
		series = |sel| [
			Line({ pts: List.keep_oks(List.map_with_index(measured, |p, i| { p, i }), |e| if (e.i == 0 or U64.to_f32(e.i) - 1.0 < limit) Ok({ x: x_at(g, e.i), y: y_at(g, value_of(e.p, sel)) }) else Err(Unswept)), role: sel_role(sel), how: Straight }),
			Unmeasured({ pts: proj_line(g, sel, limit), role: sel_role(sel) }),
		]
		List.concat(
			Chart.shapes(
				List.join([
					[Grid({ ys: List.map(ticks(g), |t| t.y), x0: g.left, x1: x_max }), Reference({ y: zy, x0: g.left, x1: x_max, spans: [] })],
					[Bars({ boxes: List.keep_oks(bs, |b| if (b.planned) Err(Planned) else Ok(b.box)), role: Rug }), Projected({ boxes: List.keep_oks(bs, |b| if (b.planned) Ok(b.box) else Err(Measured)), role: Rug }), Planned({ boxes: unloaded_bars(model, g), role: Rug })],
					[Area({ pts: List.map_with_index(measured, |p, i| { x: x_at(g, i), y: y_at(g, p.ctl) }), base: zy, role: Fitness, how: Straight })],
					if (marks_event(model, g)) [Marker({ x: x_at(g, model.board.ev_idx - g.off), y0: g.top, y1: g.top + g.ph })] else [],
					series(2),
					series(1),
					series(0),
				]),
			),
			if (sweep >= 1.0) Chart.value_dots(end_values(g)) else [],
		)
	}
}

# the tile row spans the content's two edges at every width, its text
# tile_pad inside each card
expect List.all([980.0, 1470.0, 2560.0], |w| (Board.tile_x(w, 0) - Theme.edge_l).abs() < 0.01 and (Board.tile_x(w, 3) + Board.tile_w(w) - Theme.right_edge(w)).abs() < 0.01 and List.all([0.U64, 1, 2, 3], |i| (Board.tile_span(w, i)).x + Board.tile_pad - Board.tile_x(w, i) == Board.tile_pad))
# an event line cut to ev_room fits the narrowest card, and a stack's lines
# stand one gap apart, its height their sizes and the gaps between them
expect (Board.ev_room + 2.0 * Board.tile_pad - Board.tile_w(980.0)).abs() < 0.01
	and Board.stack_tops(100.0, [14.0, 11.0, 10.0]) == [100.0, 100.0 + 14.0 + Board.tile_line_gap, 100.0 + 25.0 + 2.0 * Board.tile_line_gap]
	and Board.stack_h([14.0, 11.0, 10.0]) == 35.0 + 2.0 * Board.tile_line_gap
	and Board.stack_h([]) == 0.0
expect Board.ev_title("Tour de Chi (62/100/150mi options)", 28) == "Tour de Chi (62/100/150mi..."
expect Board.ev_title("no event planned", 28) == "no event planned"

# the event tile's line keeps its name and its suffix whole; the tile
# wraps it to its card
expect Board.ev_line(Text.font_stub, "Tour de Chi (62/100/150mi options)", "", 10.0) == "Tour de Chi (62/100/150mi options)"
expect Board.ev_line(Text.font_stub, "Tour de Chi (62/100/150mi options)", " done, 3d ago", 10.0) == "Tour de Chi (62/100/150mi options) done, 3d ago"

# a name that fits stays one line; a longer one packs whole words into the
# lines it needs, each within ev_room, and none ends in three dots
expect Board.ev_lines(Text.font_stub, "no event planned", 10.0) == ["no event planned"]
expect {
	ls = Board.ev_lines(Text.font_stub, "Tour de Chi (62/100/150mi options)", 10.0)
	List.len(ls) >= 2 and Str.join_with(ls, " ") == "Tour de Chi (62/100/150mi options)" and List.all(ls, |l| Text.font_stub.measure({ text: l, size: 10.0, spacing: Text.default_spacing }).width <= Board.ev_room)
}
expect {
	name = "one two three four five six seven eight nine ten eleven twelve thirteen"
	ls = Board.ev_lines(Text.font_stub, name, 10.0)
	Str.join_with(ls, " ") == name and !(List.any(ls, |l| Str.ends_with(l, "...")))
}

# the projection names where it ends - the event only when the projection
# reaches it - and how much of it was estimated from the athlete's history
proj_day_of : Str, F32, Bool, Str -> Db.ProjDay
proj_day_of = |day, tss, known, source| { day, ctl: 1.0, atl: 1.0, tsb: 0.0, tss, known, source }

prose_plan : List(Db.ProjDay)
prose_plan = List.concat(List.repeat(proj_day_of("2026-12-01", 60.0, Bool.True, "estimate"), 30), [proj_day_of("2026-12-02", 0.0, Bool.True, "rest"), proj_day_of("2026-12-03", 45.0, Bool.True, "habit")])

expect Board.proj_lines("2026-11-08", "2027-06-26", { ok: Bool.True, ctl: 46.0, tsb: 14.3, considered: 4, projected: 1, days: prose_plan, unpriced: [], check: NoCheck }) == ["11-08: fitness 46.0, form 14.3", "plan's last day, 31 days estimated"]
expect Board.proj_lines("2027-06-26", "2027-06-26", { ok: Bool.True, ctl: 52.5, tsb: -3.2, considered: 2, projected: 2, days: [proj_day_of("2027-06-25", 80.0, Bool.True, "target"), proj_day_of("2027-06-26", 0.0, Bool.True, "rest")], unpriced: [], check: NoCheck }) == ["06-26: fitness 52.5, form -3.2", "event day, all from targets"]
expect Board.proj_lines("2027-06-26", "2027-06-26", { ok: Bool.True, ctl: 52.5, tsb: -3.2, considered: 2, projected: 0, days: [proj_day_of("2027-06-25", 0.0, Bool.False, "none"), proj_day_of("2027-06-26", 40.0, Bool.True, "habit")], unpriced: [], check: NoCheck }) == ["06-26: fitness 52.5, form -3.2", "event day, 1 day with no estimate"]
expect Board.proj_lines("2026-11-08", "2027-06-26", { ok: Bool.False, ctl: 0.0, tsb: 0.0, considered: 0, projected: 0, days: [], unpriced: [], check: NoCheck }) == []
expect Board.proj_lines("", "", { ok: Bool.True, ctl: 1.0, tsb: 1.0, considered: 1, projected: 1, days: [], unpriced: [], check: NoCheck }) == []
# the plan ending 2026-12-15 short of a June event reads the numbers `stride
# project 2026-12-15` returns, in the text `stride events` prints beside
# "plan's last day 2026-12-15" for them (pinned in the e2e suite)
expect Board.proj_lines("2026-12-15", "2027-06-26", { ok: Bool.True, ctl: 54.94, tsb: 1.26, considered: 20, projected: 16, days: List.concat(List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 16), List.repeat(proj_day_of("2026-12-02", 50.0, Bool.True, "estimate"), 4)), unpriced: [], check: NoCheck }) == ["12-15: fitness 54.9, form 1.3", "plan's last day, 4 days estimated"]

# the event tile reads the projection to the event's own date when an event
# is ahead, however far past the plot it lies, and the plan's last day when
# none is
expect {
	plan_p = { ok: Bool.True, ctl: 54.94, tsb: 1.26, considered: 20, projected: 16, days: List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 20), unpriced: [], check: NoCheck }
	event_p = { ok: Bool.True, ctl: 61.4, tsb: 3.6, considered: 20, projected: 16, days: List.concat(List.repeat(proj_day_of("2026-12-01", 70.0, Bool.True, "target"), 20), List.repeat(proj_day_of("2027-01-01", 45.0, Bool.True, "habit"), 192)), unpriced: [], check: NoCheck }
	Board.tile_lines("2027-06-26", "2026-12-15", plan_p, event_p) == ["that day: fitness 61.4, form 3.6", "192 of the 212 days have no plan; the forecast fills them"]
		and Board.tile_lines("", "2026-12-15", plan_p, event_p) == ["12-15: fitness 54.9, form 1.3", "plan's last day, all from targets"]
		and Board.tile_lines("2027-06-26", "2026-12-15", plan_p, { ..event_p, ok: Bool.False }) == []
}

# The event card's day line reads how far the event is and its day and
# month: "today" and "tomorrow" by name, and the year only from the same
# day and month a year on, 365 days or 366 across a 29 February, where the
# day and month alone could name two days.
expect Board.ev_when(59, "2027-02-28") == "in 59 days, 28 Feb"
	and Board.ev_when(1, "2027-02-28") == "tomorrow, 28 Feb"
	and Board.ev_when(0, "2026-12-31") == "today, 31 Dec"
	and Board.ev_when(400, "2028-02-04") == "in 400 days, 4 Feb 2028"
	and Board.ev_when(364, "2027-12-31") == "in 364 days, 31 Dec"
	and Board.ev_when(365, "2027-12-31") == "in 365 days, 31 Dec 2027"
	and Board.ev_when(365, "2028-03-01") == "in 365 days, 1 Mar"
	and Board.ev_when(366, "2028-03-01") == "in 366 days, 1 Mar 2028"
	and Board.ev_when(365, "2028-02-29") == "in 365 days, 29 Feb"
	and Board.ev_when(366, "2028-02-29") == "in 366 days, 29 Feb 2028"

# The event card's days line counts the days to the event with no plan,
# which the forecast fills; every day planned, or the event today, gives no
# line; days with nothing to estimate from are named, never hidden.
expect Board.days_line(59, 57, 0) == ["57 of the 59 days have no plan; the forecast fills them"]
	and Board.days_line(59, 1, 0) == ["1 of the 59 days has no plan; the forecast fills it"]
	and Board.days_line(1, 1, 0) == ["tomorrow has no plan; the forecast fills it"]
	and Board.days_line(59, 59, 0) == ["none of the 59 days has a plan; the forecast fills them all"]
	and Board.days_line(59, 0, 0) == [] and Board.days_line(0, 0, 0) == []
	and Board.days_line(59, 57, 12) == ["57 of the 59 days have no plan; 12 of them have nothing to estimate from"]
	and Board.days_line(59, 57, 57) == ["57 of the 59 days have no plan and nothing to estimate them from"]

# On the event's own day the card reads "today" over the projection, and
# no days line; a planned session the engine could not price, which the
# series marks with no load, is never counted as a day with no plan.
expect Board.event_lines({ ok: Bool.True, ctl: 23.64, tsb: 1.12, considered: 0, projected: 0, days: [], unpriced: [], check: NoCheck }) == ["today: fitness 23.6, form 1.1"]
	and Board.event_lines({ ok: Bool.True, ctl: 23.64, tsb: 1.12, considered: 2, projected: 2, days: [proj_day_of("2027-02-27", 80.0, Bool.True, "target"), proj_day_of("2027-02-28", 30.0, Bool.True, "habit")], unpriced: [], check: NoCheck }) == ["that day: fitness 23.6, form 1.1", "1 of the 2 days has no plan; the forecast fills it"]
	and Board.event_lines({ ok: Bool.True, ctl: 23.64, tsb: 1.12, considered: 2, projected: 1, days: [proj_day_of("2027-02-26", 80.0, Bool.True, "target"), proj_day_of("2027-02-27", 0.0, Bool.False, "none"), proj_day_of("2027-02-28", 30.0, Bool.True, "habit")], unpriced: ["2027-02-27"], check: NoCheck }) == ["that day: fitness 23.6, form 1.1", "1 of the 3 days has no plan; the forecast fills it"]

# the zero rule's caption keeps the left end of the rule unless a series
# crosses it there and the right end is clear; a series along the whole
# rule sends it past the rule's right end; a load bar under the left end
# sends it right, and with both ends under bars it steps inward from the
# right to the first clear spot
expect {
	g = { data: [], days: [], n: 30, meas: 30, off: 0, lo: -10.0, hi: 70.0, left: 64.0, top: 182.0, pw: 830.0, ph: 362.0 }
	caption = { w: 55.0, h: 11.0, spots: List.map(Board.zero_spots(g), |a| { x: Labels.left_of(a.x, 55.0, a.align), y: a.y }), prio: 0, keep: Bool.True, region: { x: 16.0, y: 16.0, w: 948.0, h: 568.0 }, item: {} }
	at = |obs| List.map(Labels.place([caption], obs), |p| p.box.x)
	zy = Board.y_at(g, 0.0)
	right_x = 64.0 + 830.0 - 6.0 - 55.0
	across_left = { x0: 64.0, y0: zy - 10.0, x1: 140.0, y1: zy - 10.0 }
	bar = |x| { x, y: zy - 30.0, w: 26.0, h: 400.0 }
	at({ boxes: [], segs: [] }) == [70.0]
		and at({ boxes: [], segs: [across_left] }) == [right_x]
		and at({ boxes: [], segs: [{ x0: 64.0, y0: zy - 10.0, x1: 894.0, y1: zy - 10.0 }] }) == [902.0]
		and at({ boxes: [bar(60.0)], segs: [] }) == [right_x]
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
expect Board.check_key_text(Check({ known: Bool.True, weeks: 8, through: "2026-11-08", days_out: 14, mae: 2.14, unchanged: 2.08 })) == ["past forecasts 2 weeks ahead were off by 2.1 fitness on average over the 8 weeks to 11-08; guessing no change was off by 2.1"]
expect Board.check_key_text(Check({ known: Bool.False, weeks: 8, through: "", days_out: 14, mae: 0.0, unchanged: 0.0 })) == ["too little history yet to check forecasts 2 weeks ahead"]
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
expect Board.key_text("2026-12-31", []) == "the forecast could not be worked out - `stride project` shows why"

# the failed forecast's key names its step in the coach's words beside a
# coach agent and as a terminal step without one; every other key is left
# as the engine's words
expect Board.key_said(Bool.True, Board.no_forecast_text) == "the forecast could not be worked out - ask the coach why"
	and Board.key_said(Bool.False, Board.no_forecast_text) == "the forecast could not be worked out - in a terminal: stride project shows why"
	and Board.key_said(Bool.True, Board.no_plan_text) == Board.no_plan_text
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
		and (Hud.form_band(today.tsb)).label == "balanced"
		and Db.load_text(yday.tss, Bool.True) == "210" and Db.load_text(today.tss, Bool.False) == "rest"
		and Db.reading(yday.tsb) == "-11.5"
}

# the compact event card: the days to an event over "to" and its name, on
# its day "today", a recent ridden one's days ago, or that none is planned
expect Board.ev_short_of("2027-03-01", "Spring ride", 59, "", -1) == { lead: "59 days", name: "to Spring ride" }
expect Board.ev_short_of("2026-12-31", "Spring ride", 1, "", -1) == { lead: "1 day", name: "to Spring ride" }
expect Board.ev_short_of("2026-11-12", "Spring ride", 0, "", -1) == { lead: "today", name: "Spring ride" }
expect Board.ev_short_of("", "", 0, "Gravel day", 3) == { lead: "3 days ago", name: "Gravel day" }
expect (Board.ev_short_of("", "", 0, "Gravel day", 9)).lead == "no event"

# the zero rule's caption, and only it, stands on a pill 2 points round
# its box
expect {
	at = |t, x| { box: { x, y: 100.0, w: 50.0, h: 11.0 }, region: { x: 0.0, y: 0.0, w: 999.0, h: 999.0 }, item: Scene.prose(t, 11.0, Theme.ink_faint) }
	Board.backings([at("fresh above", 70.0), at("0", 40.0)]) == [{ x: 68.0, y: 98.0, w: 54.0, h: 15.0 }]
}
