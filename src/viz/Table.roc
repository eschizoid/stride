import rr.Color
import rr.Draw
import Chrome
import Days
import Db
import Labels
import Marks
import Scene
import Theme
import Ui
import Wrap

Table :: [].{
	# The artifact's accessibility table, native: as many recent days as the
	# window height holds, as numbers, with the day's session names beside
	# them. Cells draw as immediate text, and the page is laid out afresh
	# each frame from a few dozen short strings: cheap, and it keeps a
	# static view out of the Model.

	# where the open detail panel begins, minus breathing room: the panel
	# draws from it, and table_edge reads it while the panel is open
	panel_edge : F32 -> F32
	panel_edge = |win_w| {
		pw2 = F32.min(480.0, win_w / 2.0 - 36.0)
		win_w - 36.0 - pw2 - 24.0
	}

	# The table is one figure in one card (docs/viz.md, "Boxes"): its
	# position caption on the card's first row, the column headers on the
	# next, then the rows, all card_pad inside the card, which runs from the
	# content's left edge to the table's edge (table_edge) and from under
	# the chip row, or under the title's own row (title_drop), to
	# card_floor above the window's foot.
	card_box : F32, F32, Str -> Labels.Rect
	card_box = |win_w, win_h, detail_day| { x: Theme.edge_l, y: Theme.body_top + title_drop(win_w), w: table_edge(win_w, detail_day) - Theme.edge_l, h: win_h - Theme.card_floor - Theme.body_top - title_drop(win_w) }

	# The title stands from the content's left edge on the mode switch's
	# row while it fits left of the switch at a generous advance per
	# character of its 15-point face, so no face measures it short of the
	# row; else it takes a row of its own under the switch, at the same
	# size, and the card moves down by that row.
	title_drop : F32 -> F32
	title_drop = |win_w| if (title_beside(win_w)) 0.0 else title_row

	title_beside : F32 -> Bool
	title_beside = |win_w| Theme.edge_l + U64.to_f32(Str.count_utf8_bytes(title_text)) * 8.6 + Theme.group_gap <= Days.switch_x(win_w)

	title_row : F32
	title_row = 26.0

	caption_y : F32 -> F32
	caption_y = |win_w| Theme.body_top + title_drop(win_w) + Theme.card_pad

	head_y : F32 -> F32
	head_y = |win_w| caption_y(win_w) + 22.0

	# the pixels between the header and the card's inner foot that rows may
	# fill: the page takes rows by their heights alone, so it fills this to
	# within a row
	rows_avail : F32, F32 -> F32
	rows_avail = |win_w, win_h| win_h - Theme.card_floor - Theme.card_pad - rows_top_at(win_w)

	# where the rows start under the chip row's title (page_of lays a page
	# out from here), and where they start in a window of a width
	rows_top : F32
	rows_top = Theme.body_top + Theme.card_pad + 22.0 + 26.0

	rows_top_at : F32 -> F32
	rows_top_at = |win_w| rows_top + title_drop(win_w)

	row_base : F32
	row_base = 24.0

	line_h : F32
	line_h = 16.0

	# a note wraps to at most this many lines; past it the shared rule cuts
	note_lines_max : U64
	note_lines_max = 2

	# a row is one line of cells; a session note that wraps to a second
	# line grows the row by line_h. Lines are capped at note_lines_max,
	# so a row is never taller than that many lines.
	row_h : U64 -> F32
	row_h = |lines| row_base + U64.to_f32(if (lines > 0) (lines - 1) else 0) * line_h

	# where the table stops on the right: the open detail panel's edge, or
	# the window's. The draw and both hit-tests read this one value; cells
	# keep 60px clear of it, and the session column draws only where twelve
	# of its glyphs fit before it (note_shown).
	table_edge : F32, Str -> F32
	table_edge = |win_w, detail_day| if (detail_day != "") (panel_edge(win_w)) else win_w - 40.0

	# the session column's monospace columns at a table edge: the span from
	# the column to card_pad short of the edge at ~8px per glyph, negative
	# when the column sits right of it. The column draws only when at least
	# 12 fit, and its budget is this same count, so its text never draws
	# into the card's padding.
	note_cols : F32 -> I64
	note_cols = |edge|
		match F32.round_to_i64_try(F32.div_floor_by(edge - session_x - Theme.card_pad, 8.0)) {
			Ok(c) => c
			Err(_) => 0
		}

	note_shown : F32 -> Bool
	note_shown = |edge| note_cols(edge) >= 12

	note_budget : F32 -> U64
	note_budget = |edge| match I64.to_u64_try(note_cols(edge)) {
		Ok(b) => if (b < 12) (12.U64) else b
		Err(_) => 12
	}

	# the session column's lines for a day, through the rule the form
	# board's card and the plan card share; none when the column is hidden,
	# so a row never grows for lines nothing paints
	note_lines : List({ day : Str, note : Str }), Str, F32 -> List(Str)
	note_lines = |notes, day, edge|
		if (note_shown(edge)) (Wrap.fit(Db.note_for(notes, day), note_budget(edge), note_lines_max)) else []

	# a row's height for a day: lines counted at the FULL-width budget whether
	# or not the column is shown, so opening the detail panel narrows or hides
	# the text but moves no row (a hidden column leaves blank room under the
	# cells rather than re-flowing the page). THE rule page_for lays rows out
	# by, so an expect can pin it without a Model
	row_h_for : List({ day : Str, note : Str }), Str, F32 -> F32
	row_h_for = |notes, day, full_edge| row_h(List.len(note_lines(notes, day, full_edge)))

	# the lines the column DRAWS for a day: wrapped at the budget of `edge`
	# but cut to the line count the row was sized for (its full-width count),
	# so a narrowed column ends in "..." inside its row instead of drawing a
	# second line over the row below
	note_lines_at : List({ day : Str, note : Str }), Str, F32, F32 -> List(Str)
	note_lines_at = |notes, day, edge, full_edge|
		if (note_shown(edge)) (Wrap.fit(Db.note_for(notes, day), note_budget(edge), List.len(note_lines(notes, day, full_edge)))) else []

	# the row height for a day in a window: the window's width alone sizes
	# it, never the panel state, so the page lays out the same with the panel
	# open or closed. page_for lays rows out by this, so an expect can pin the
	# wiring, not only the rule
	row_h_at : List({ day : Str, note : Str }), Str, F32 -> F32
	row_h_at = |notes, day, win_w| row_h_for(notes, day, table_edge(win_w, ""))

	# the lines the column draws for a day in a window: wrapped at the edge
	# the panel leaves, cut to the line count row_h_at sizes the row with
	# (the full-width edge); the draw reads this, so the cut and the height
	# cannot be wired to different edges
	note_lines_in : List({ day : Str, note : Str }), Str, F32, Str -> List(Str)
	note_lines_in = |notes, day, win_w, detail_day|
		note_lines_at(notes, day, table_edge(win_w, detail_day), table_edge(win_w, ""))

	# how many leading panel blocks fit in `room` px: the first always, then
	# each next one while the stack still fits. A block that does not fit
	# ends the stack; a shorter block after it never jumps the gap, so the
	# panel shows a prefix of the day's sessions and a count of the rest
	blocks_fit : List(F32), F32 -> U64
	blocks_fit = |heights, room| {
		st = List.fold(
			heights,
			{ n: 0.U64, y: 0.0, stopped: Bool.False },
			|s, h|
				if (s.stopped) s
				else if (s.n == 0 or s.y + h <= room) ({ n: s.n + 1, y: s.y + h, stopped: Bool.False })
				else { ..s, stopped: Bool.True },
		)
		st.n
	}

	# THE table-window math: one implementation, used by render, row clicks
	# and hover alike: one geometry. The click feeds it the pre-click state
	# of the frame, the hover the post-click state, the draw the committed model.
	#
	# cursor counts days back from the newest. A page is the newest rows that
	# fit above the hint, oldest at the top: it ends before index `kept` (the series
	# minus the scroll) and takes rows backward from there while their
	# heights fit `avail` and their count fits `fit`. Rows have different
	# heights, so the scroll floor is not a count: the last page must still
	# reach row 0, so `max_back` is the series minus the rows that fit from
	# row 0 forward. A row taller than the whole space still draws alone.
	# `h_of` is a row's height by series index; a short series clamps to no
	# scroll.
	Page : { back : U64, kept : U64, rows : List({ i : U64, top : F32, h : F32 }) }

	page_of : U64, I64, U64, F32, (U64 -> F32) -> Page
	page_of = |total, cursor, fit, avail, h_of| {
		# the scroll floor: rows that fit from the oldest forward
		head = if (total < fit) total else fit
		kept_min = List.fold(
			List.map_with_index(List.repeat({}, head), |_u, k| k),
			{ n: 0.U64, acc: 0.0 },
			|st, k| {
				h = h_of(k)
				if (st.n == k and (st.acc + h <= avail or k == 0)) ({ n: k + 1, acc: st.acc + h }) else st
			},
		).n
		max_back = if (total > kept_min) (total - kept_min) else 0.U64
		back = if (cursor < 0) (0.U64) else match I64.to_u64_try(cursor) {
			Ok(c) => if (c > max_back) max_back else c
			Err(_) => 0.U64
		}
		kept = total - back
		# this page: newest first while they fit, contiguous from `kept`
		cand = if (kept < fit) kept else fit
		taken = List.fold(
			List.map_with_index(List.repeat({}, cand), |_u, k| kept - 1 - k),
			{ rows: [], acc: 0.0, n: 0.U64 },
			|st, i| {
				h = h_of(i)
				if (st.n == kept - 1 - i and (st.acc + h <= avail or st.n == 0)) ({ rows: List.append(st.rows, { i, h }), acc: st.acc + h, n: st.n + 1 }) else st
			},
		)
		oldest_first = List.fold(taken.rows, [], |acc, r| List.prepend(acc, r))
		rows = List.fold(oldest_first, { out: [], y: rows_top }, |st, r| ({ out: List.append(st.out, { i: r.i, top: st.y, h: r.h }), y: st.y + r.h })).out
		{ back, kept, rows }
	}

	# The label of a seeded start (Chrome.seed_note) while the seed still
	# moves the oldest row on the page: one row a calendar day, the newest
	# the series' today. A table with no row writes none.
	seed_text : Ui.Model -> Str
	seed_text = |model|
		match List.first((page_for(model, model.cursor)).rows) {
			Ok(r) => Chrome.seed_note(model.seed, (List.len(model.data) - 1 - r.i).to_i64_wrap())
			Err(_) => ""
		}

	# the caption: the page's position, and after it the seeded start's
	# label when it has one
	caption_text : Str, Str -> Str
	caption_text = |pos, seed| if (seed == "") pos else "${pos} - ${seed}"

	# the page this model renders for a scroll - the SAME geometry the draw
	# uses, so a click lands on the row the eye sees when the caller passes
	# the cursor the frame drew with. The panel state is not an input: the
	# page is the same with the panel open or closed, and page_in's
	# signature has no field to carry it
	page_for : Ui.Model, I64 -> Page
	page_for = |model, cursor| page_in(model.days, model.day_notes, List.len(model.data), cursor, model.win.w, model.win.h)

	# the page for a series of `total` rows named by `days`, in a window of
	# the given size: heights by the window width alone, rows by its height
	page_in : List(Str), List({ day : Str, note : Str }), U64, I64, F32, F32 -> Page
	page_in = |days, notes, total, cursor, win_w, win_h| {
		h_of = |i| match List.get(days, i) {
			Ok(d) => row_h_at(notes, d, win_w)
			Err(_) => row_base
		}
		p = page_of(total, cursor, total, rows_avail(win_w, win_h), h_of)
		drop = title_drop(win_w)
		{ ..p, rows: List.map(p.rows, |r| { ..r, top: r.top + drop }) }
	}

	# the series index of the row under a y, if any
	row_at : Page, F32 -> [Row(U64), None]
	row_at = |page, y|
		List.fold(page.rows, None, |acc, r| if (y >= r.top and y < r.top + r.h) Row(r.i) else acc)

	session_x : F32
	session_x = 696.0

	# each column's left edge, the first card_pad inside the card; the
	# numeric columns right-align num_w past theirs
	col_x : List(F32)
	col_x = [Theme.edge_l + Theme.card_pad, 276.0, 396.0, 506.0, 606.0, session_x]

	# Where each column's text anchors, and on which edge: the day and the
	# session at their left edge, the numbers (fitness, fatigue, form and
	# load) at a right edge, so their digits and decimal points line up down
	# the column, every reading holding one decimal.
	col_anchor : U64 -> { x : F32, align : [Left, Right] }
	col_anchor = |j|
		if (j == 0 or j == 5) { x: (List.get(col_x, j)) ?? 36.0, align: Left }
		else { x: ((List.get(col_x, j)) ?? 0.0) + num_w, align: Right }

	# Where column j anchors at a table edge, or Hidden when the edge leaves
	# it no room. Every column shows on a table wide enough; a narrower one
	# keeps as many numeric columns as fit, dropping load first and then
	# fatigue so form stays beside fitness, and right-aligns the last it
	# keeps to the card's inside right edge, num_step apart.
	anchor_of : U64, F32 -> Try({ x : F32, align : [Left, Right] }, [Hidden])
	anchor_of = |j, edge| {
		fits = List.count_if([1, 2, 3, 4], |k| ((List.get(col_x, k)) ?? 0.0) < edge - 60.0)
		if fits >= 4 {
			if (j == 5 and session_x >= edge - 60.0) Err(Hidden) else Ok(col_anchor(j))
		} else if j == 0 {
			Ok(col_anchor(0))
		} else {
			kept = List.take_first([1, 3, 2, 4], fits)
			shown = List.keep_if([1, 2, 3, 4], |k| List.contains(kept, k))
			match List.find_first_index(shown, |k| k == j) {
				Ok(i) => Ok({ x: edge - Theme.card_pad - U64.to_f32(List.len(shown) - 1 - i) * num_step, align: Right })
				Err(_) => Err(Hidden)
			}
		}
	}

	# the pitch of a narrow table's numeric columns
	num_step : F32
	num_step = 110.0

	# a numeric column's width, from its left edge to the edge it aligns at
	num_w : F32
	num_w = 60.0

	title_text : Str
	title_text = "fitness, fatigue, form and load, day by day"

	hint_text : Str
	hint_text = "wheel or arrows scroll days   TAB ${Chrome.tab_word(3)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the table's line while the series holds no day: the first run while no
	# activity exists, else the analyze that scores the ones on record
	empty_text : Ui.Model -> Str
	empty_text = |model| Chrome.empty_line(model, Chrome.no_scored_text(Chrome.answers(model)))

	# the column headers, one per entry of col_x
	head_texts : List(Str)
	head_texts = ["day", "fitness", "fatigue", "form", "load", "session"]

	# a row's cells under the headers before the session: the day, its
	# fitness, fatigue and form, and its load, which reads unscored rather
	# than rest on a day whose notes hold a session (Db.load_text)
	row_cells : List({ day : Str, note : Str }), Str, Db.Point -> List(Str)
	row_cells = |notes, day, r| [day, Db.reading(r.ctl), Db.reading(r.atl), Db.reading(r.tsb), Db.load_text(r.tss, Db.held(notes, day))]

	# The day-detail panel: it opens over the right half when a row is
	# clicked, and the same row again closes it. Its left edge comes from
	# the SAME edge the table clamps to, px = edge + 24 by construction, so
	# render and hit-tests cannot drift. Each activity block is a title
	# wrapped to two lines through the shared rule (a long name grows its
	# block instead of running off the card), a load line, a physiology line
	# and a zone bar. Only the blocks that fit the panel draw; the tail
	# becomes a count.
	# a block: the session, its title's lines, its numbers' lines and its
	# physiology's lines, each wrapped to the panel (two lines at most),
	# and its top
	Block : { ln : Db.DayLine, lines : List(Str), stats : List(Str), extra : List(Str), top : F32 }

	Detail : { box : Labels.Rect, blocks : List(Block), hidden : U64, more_y : F32 }

	detail_geom : Ui.Model -> Detail
	detail_geom = |model| {
		drop = title_drop(model.win.w)
		px = panel_edge(model.win.w) + 24.0
		pw2 = model.win.w - 36.0 - px
		title_cols = Wrap.cols_for(pw2 - 36.0, 7.8)
		data_cols = Wrap.cols_for(pw2 - 36.0, 7.4)
		blocks = List.map(
			model.plan.detail,
			|ln| {
				lines = Wrap.fit(ln.title, title_cols, 2)
				stats = Wrap.fit(ln.stats, data_cols, 2)
				extra = Wrap.fit(ln.extra, data_cols, 2)
				{ ln, lines, stats, extra, h: 92.0 + (U64.to_f32(List.len(lines)) - 1.0) * 16.0 + more_lines(stats, extra) }
			},
		)
		ph2 = 78.0 + List.fold(blocks, 0.0, |acc, b| acc + b.h)
		room = model.win.h - 150.0 - 48.0 - 20.0 - drop
		taken = List.fold(List.take_first(blocks, blocks_fit(List.map(blocks, |b| b.h), room)), { out: [], y: 148.0 + drop }, |st, b| { out: List.append(st.out, { ln: b.ln, lines: b.lines, stats: b.stats, extra: b.extra, top: st.y }), y: st.y + b.h })
		{ box: { x: px, y: 100.0 + drop, w: pw2, h: F32.min(ph2, model.win.h - 150.0 - drop) }, blocks: taken.out, hidden: List.len(model.plan.detail) - List.len(taken.out), more_y: taken.y }
	}

	# the height a block's numbers and physiology take past one line each
	more_lines : List(Str), List(Str) -> F32
	more_lines = |stats, extra| (U64.to_f32(U64.max(1, List.len(stats))) - 1.0) * 16.0 + (U64.to_f32(U64.max(1, List.len(extra))) - 1.0) * 15.0

	# a block's body starts under its title's last line
	body_y : Block -> F32
	body_y = |b| b.top + (U64.to_f32(List.len(b.lines)) - 1.0) * 16.0

	# the session's TIME by zone (seconds in, proportions out), as a stacked
	# bar under the block
	zone_bar : Detail, Block -> Labels.Rect
	zone_bar = |d, b| { x: d.box.x + 18.0, y: body_y(b) + 56.0 + more_lines(b.stats, b.extra), w: d.box.w - 36.0, h: 8.0 }

	# ── every string the view writes, placed ───────────────────────────────
	# All of it is fixed: the title, the headers, the position note, every
	# cell and session line, the detail panel's text, the footer and the
	# mode chips.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: Chrome.boxes(model, measure), segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		# master-detail: with the panel open, the whole table lives left of
		# it - no element draws underneath the card
		edge = table_edge(win_w, model.plan.detail_day)
		# the arrow cursor scrolls the window back through the whole series:
		# cursor N shows the page ending N days before the latest. A page
		# over data always holds its newest row, so the indicator speaks only
		# over data. It is the table's caption, on the card's first row.
		card = card_box(win_w, win_h, model.plan.detail_day)
		inner = Marks.room(card)
		total = List.len(model.data)
		page = page_for(model, model.cursor)
		pos_text =
			if total > 0 {
				first = match List.first(page.rows) {
					Ok(r) => r.i + 1
					Err(_) => page.kept
				}
				"days ${U64.to_str(first)}-${U64.to_str(page.kept)} of ${U64.to_str(total)}"
			} else {
				""
			}
		pos = if (pos_text == "") [] else [fix(Scene.data(Str.join_with(Wrap.fit(caption_text(pos_text, seed_text(model)), Wrap.cols_for(inner.w, 7.8), 1), ""), 13.0, ink_muted), inner.x, caption_y(win_w), Left, card)]
		head = List.join([
			# the title on the chip row, or where the row cannot hold it, as on
			# a Narrow view, on its own row under the mode control at the same
			# size (title_drop), never dropped
			if (title_beside(win_w)) [fix(Scene.prepared(model.plan.table_title, title_text, 15.0, Prose, ink_muted), Theme.edge_l, 70.0, Left, panel)] else [fix(Scene.prepared(model.plan.table_title, title_text, 15.0, Prose, ink_muted), Theme.edge_l, 70.0 + title_row, Left, panel)],
			# the column headers head the rows, so with no row there are none and
			# one line in the card says what fills the table
			if (List.is_empty(model.data)) List.map_with_index(Wrap.to_width(empty_text(model), inner.w, |s| measure(s, 13.0, Data)), |ln, i| fix(Scene.data(ln, 13.0, ink_muted), inner.x, inner.y + U64.to_f32(i) * 17.0, Left, card)) else List.keep_oks(
				List.map_with_index(List.map3(model.plan.table_head, head_texts, col_x, |p, t, hx| { p, t, hx }), |h, j| { p: h.p, t: h.t, j }),
				|h| (anchor_of(h.j, edge)).map_ok(|a| fix(Scene.prepared(h.p, h.t, 13.0, Prose, ink_faint), a.x, head_y(win_w), a.align, card)),
			),
		])
		rows = List.join(
			List.map(
				page.rows,
				|row| {
					day = (List.get(model.days, row.i)) ?? ""
					r = (List.get(model.data, row.i)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }
					cells = row_cells(model.day_notes, day, r)
					List.concat(
						List.keep_oks(List.map_with_index(List.map2(cells, col_x, |c, cx| { c, cx }), |e, j| { c: e.c, cx: e.cx, j }), |e| (anchor_of(e.j, edge)).map_ok(|a| fix(Scene.data(e.c, 13.0, if (e.j == 3) Theme.tsb_c else Theme.ink), a.x, row.top, a.align, card))),
						# the session column: the day's names, wrapped through the
						# shared rule, cut to the lines the row was sized for
						List.map_with_index(note_lines_in(model.day_notes, day, win_w, model.plan.detail_day), |ln, li| fix(Scene.data(ln, 13.0, ink_muted), session_x, row.top + U64.to_f32(li) * line_h, Left, card)),
					)
				},
			),
		)
		detail =
			if model.plan.detail_day != "" {
				d = detail_geom(model)
				x = d.box.x + 18.0
				in_card = |it, y| fix(it, x, y, Left, d.box)
				List.join([
					[in_card(Scene.data(model.plan.detail_day, 15.0, Theme.ink), d.box.y + 16.0)],
					if (List.is_empty(model.plan.detail)) [in_card(Scene.data("loading...", 12.0, ink_muted), d.box.y + 48.0)] else [],
					List.join(
						List.map(
							d.blocks,
							|b| List.concat(
								List.map_with_index(b.lines, |tl, ti| in_card(Scene.data(tl, 13.0, Theme.ink_muted), b.top + U64.to_f32(ti) * 16.0)),
								List.concat(List.map_with_index(b.stats, |l, i| in_card(Scene.data(l, 12.0, Theme.ink), body_y(b) + 19.0 + U64.to_f32(i) * 16.0)), List.map_with_index(b.extra, |l, i| in_card(Scene.data(l, 11.0, ink_muted), body_y(b) + 37.0 + more_lines(b.stats, []) + U64.to_f32(i) * 15.0))),
							),
						),
					),
					if (d.hidden > 0) [in_card(Scene.data(if (Theme.narrow(model.win.w)) "+ ${U64.to_str(d.hidden)} more" else "+ ${U64.to_str(d.hidden)} more (enlarge the window)", 11.0, ink_faint), d.more_y)] else [],
				])
			} else {
				[]
			}
		foot = Chrome.foot(model, measure, hint_text)
		List.join([head, pos, rows, detail, foot, Days.chip_texts(model, measure)])
	}

	# the cards the view draws, the one list it draws them from and the
	# gate judges: the table's, and beside it the open day's detail
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| {
		table = Marks.figure("table", card_box(model.win.w, model.win.h, model.plan.detail_day))
		if (model.plan.detail_day != "") [table, Marks.figure("detail", (detail_geom(model)).box)] else [table]
	}

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the cards, and each of the open detail card's zone bars
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		bars =
			if model.plan.detail_day != "" {
				d = detail_geom(model)
				List.keep_oks(d.blocks, |b| if (List.fold(b.ln.zones, 0.I64, |a, z| a + z) > 0) Ok({ key: "the zone bar of '${b.ln.title}'", box: zone_bar(d, b) }) else Err(NoZones))
			} else {
				[]
			}
		List.join([Chrome.marks(model), Days.chip_marks(model.win.w), boxes(model), bars])
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		Marks.draw!(frame, shapes(model))
		Scene.draw!(frame, model, scene(model, Scene.measure_of(model)))
		Ok({})
	}

	# the marks under the text: the cards, the row under the pointer
	# lifted, a rule under every row, and in the detail card each block's
	# zone time as a stack, easy on the left
	shapes : Ui.Model -> List(Marks.Shape)
	shapes = |model| {
		edge = table_edge(model.win.w, model.plan.detail_day)
		left = Theme.edge_l + Theme.card_pad
		right = edge - Theme.card_pad
		rows = List.join(
			List.map(
				(page_for(model, model.cursor)).rows,
				|row| {
					ry = row.top
					hot = model.mouse_y >= ry and model.mouse_y < ry + row.h and model.mouse_x >= left and model.mouse_x < right
					List.concat(
						if (hot) Marks.shade({ x: left - 2.0, y: ry - 2.0, w: right - left + 4.0, h: row.h - 1.0 }, Color.with_alpha(Theme.ink, Theme.a_row_hot)) else [],
						Marks.grid_h(left, right, ry + row.h - 5.0),
					)
				},
			),
		)
		zone_stacks =
			if model.plan.detail_day != "" {
				d = detail_geom(model)
				zones = |b| {
					ztot = List.fold(b.ln.zones, 0, |a2, z| a2 + z)
					bar = zone_bar(d, b)
					if ztot > 0 {
						Marks.stack(bar, List.map_with_index(b.ln.zones, |z, zi| { len: bar.w * I64.to_f32(z) / I64.to_f32(ztot), color: (List.get(Theme.zone_ramp, zi)) ?? Theme.ink_faint }), Right)
					} else {
						[]
					}
				}
				List.join(List.map(d.blocks, zones))
			} else {
				[]
			}
		List.join([Marks.boxes(boxes(model)), rows, zone_stacks])
	}
}

expect (Table.row_h(1) - 24.0).abs() < 0.001
expect (Table.row_h(2) - 40.0).abs() < 0.001
expect (Table.row_h(0) - 24.0).abs() < 0.001

# uniform rows: a full page of `fit` rows ending at the newest, oldest on top
expect {
	p = Table.page_of(100, 0, 10, 240.0, |_i| 24.0)
	first = List.first(p.rows)
	last = List.last(p.rows)
	p.back == 0 and p.kept == 100 and List.len(p.rows) == 10
		and (
			match first {
				Ok(r) => r.i == 90 and (r.top - Table.rows_top).abs() < 0.001
				Err(_) => Bool.False
			}
		)
		and (
			match last {
				Ok(r) => r.i == 99 and (r.top - (Table.rows_top + 216.0)).abs() < 0.001
				Err(_) => Bool.False
			}
		)
}

# rows of two heights: the page takes rows backward from the newest while
# their heights fit, so a tall row at the top edge is left for the next scroll
expect {
	p = Table.page_of(20, 0, 10, 100.0, |i| if (i % 2 == 0) 40.0 else 24.0)
	first = List.first(p.rows)
	last = List.last(p.rows)
	List.len(p.rows) == 3
		and (
			match first {
				Ok(r) => r.i == 17 and (r.top - Table.rows_top).abs() < 0.001
				Err(_) => Bool.False
			}
		)
		and (
			match last {
				Ok(r) => r.i == 19 and (r.top - (Table.rows_top + 64.0)).abs() < 0.001
				Err(_) => Bool.False
			}
		)
}

# the scroll floor is measured in rows that fit from the oldest, not counted:
# scrolling all the way back lands a page whose top row is row 0
expect {
	p = Table.page_of(20, 999, 10, 100.0, |i| if (i % 2 == 0) 40.0 else 24.0)
	first = List.first(p.rows)
	p.back == 18 and p.kept == 2 and List.len(p.rows) == 2
		and (
			match first {
				Ok(r) => r.i == 0
				Err(_) => Bool.False
			}
		)
}

# a row taller than the whole space still draws, alone
expect {
	p = Table.page_of(5, 0, 5, 100.0, |_i| 500.0)
	List.len(p.rows) == 1 and p.kept == 5
		and (
			match List.first(p.rows) {
				Ok(r) => r.i == 4
				Err(_) => Bool.False
			}
		)
}

# hit-tests read the rows' own spans
expect {
	p = { back: 0.U64, kept: 2.U64, rows: [{ i: 0.U64, top: 134.0, h: 24.0 }, { i: 1.U64, top: 158.0, h: 40.0 }] }
	Table.row_at(p, 140.0) == Row(0) and Table.row_at(p, 190.0) == Row(1)
		and Table.row_at(p, 198.0) == None and Table.row_at(p, 100.0) == None
}

# a hidden session column keeps the row's height: with the detail panel
# open on a 1100px-wide window the column is clear of nothing and draws no
# lines, but a two-activity day stays the two lines it is at full width, so
# no row moves when the panel opens or closes. The page itself is laid out
# by page_in, whose inputs carry no panel state, so the row is 40px tall on
# the page as well as by the rule
expect {
	notes = [{ day: "2026-01-01", note: "45 min Full Body Strength with Rad Lopez + Evening Ride around the lake" }]
	hidden = Table.table_edge(1100.0, "2026-01-01")
	shown = Table.table_edge(1100.0, "")
	page = Table.page_in(["2026-01-01"], notes, 1, 0, 1100.0, 700.0)
	!(Table.note_shown(hidden)) and Table.note_shown(shown)
		and (Table.row_h_at(notes, "2026-01-01", 1100.0) - 40.0).abs() < 0.001
		and Table.note_lines_in(notes, "2026-01-01", 1100.0, "2026-01-01") == []
		and (
			match List.first(page.rows) {
				Ok(r) => (r.h - 40.0).abs() < 0.001
				Err(_) => Bool.False
			}
		)
}

# the column shows only where twelve glyphs fit, and its budget is that same
# count, so no width lets it draw past the edge. Rows keep their full-width
# height, so opening the panel on a wide window narrows the text and moves
# no row; the drawn lines are cut to that height
expect {
	notes = [{ day: "2026-01-01", note: "45 min Full Body Strength with Rad Lopez + Evening Ride around the lake" }]
	narrow = Table.session_x + Theme.card_pad + 11.0 * 8.0
	twelve = Table.session_x + Theme.card_pad + 12.0 * 8.0
	!(Table.note_shown(narrow)) and Table.note_shown(twelve) and Table.note_budget(twelve) == 12
		and (Table.row_h_for(notes, "2026-01-01", Table.table_edge(1100.0, "")) - 40.0).abs() < 0.001
		and (Table.row_h_for(notes, "2026-01-01", 1600.0) - 24.0).abs() < 0.001
		and List.len(Table.note_lines_at(notes, "2026-01-01", twelve, 1600.0)) == 1
		and List.len(Table.note_lines_at(notes, "2026-01-01", twelve, Table.table_edge(1100.0, ""))) == 2
}

# the wiring page_for lays rows out by: in a 1600px window the long note is
# one line, in a 1100px window two, and the panel state is not an input, so
# no row moves when it opens; the drawn lines follow the column (one at
# 1600px with the panel open, none at 1100px where the panel hides it)
expect {
	notes = [{ day: "2026-01-01", note: "45 min Full Body Strength with Rad Lopez + Evening Ride around the lake" }]
	(Table.row_h_at(notes, "2026-01-01", 1600.0) - 24.0).abs() < 0.001
		and (Table.row_h_at(notes, "2026-01-01", 1100.0) - 40.0).abs() < 0.001
		and List.len(Table.note_lines_in(notes, "2026-01-01", 1600.0, "2026-01-01")) == 1
		and List.len(Table.note_lines_in(notes, "2026-01-01", 1100.0, "2026-01-01")) == 0
}

# the panel shows a prefix of the day's blocks: once one does not fit, a
# shorter one after it does not jump the gap; the first block always draws
expect Table.blocks_fit([92.0, 92.0, 92.0, 108.0, 92.0], 382.0) == 3
expect Table.blocks_fit([500.0], 382.0) == 1

# a day with a session its metrics could not score reads unscored in the
# load column, never rest; a day with no session still reads rest, and a
# scored day its whole load
expect {
	notes = [{ day: "2026-11-28", note: "Run session 1" }, { day: "2026-12-03", note: "Ride session 2" }]
	zero = Db.point_of(0.0, 0.0, 0.0, 0.0)
	Table.row_cells(notes, "2026-11-28", zero) == ["2026-11-28", "0.0", "0.0", "0.0", "unscored"]
		and Table.row_cells(notes, "2026-11-29", zero) == ["2026-11-29", "0.0", "0.0", "0.0", "rest"]
		and Table.row_cells(notes, "2026-12-03", Db.point_of(1.3, 7.3, -6.0, 55.0)) == ["2026-12-03", "1.3", "7.3", "-6.0", "55"]
}
