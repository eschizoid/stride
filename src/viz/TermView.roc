import rr.Color
import rr.Draw
import rr.Window
import Agent
import Chrome
import Emoji
import Glyphs
import Health
import Labels
import Marks
import Pane
import Scene
import Scroll
import Term
import TermGrid
import TermKeys
import Theme
import Ui
import Wrap

TermView :: [].{
	# ── the coach panel, drawn ──────────────────────────────────────────────
	# The terminal's grid in the window's data face, in the window's
	# palette, inside a panel of the views' own chrome beside them: a header
	# naming the coach with its terminal's state in a chip, the grid, and a
	# hint line, with a line above it saying which agent runs and on whose
	# account the first time an agent starts in the panel. Each cell's
	# background where it has one, its character in its ink, box-drawing
	# and block characters as shapes, an emoji as its colour picture
	# (Emoji), and the cursor as a block, solid while the coach has the
	# keyboard and hollow while the views have it. It is drawn only while
	# the window offers the panel and the panel is open.
	#
	# The number a directive names to open the panel, a number no view the
	# window publishes takes.
	view : U8
	view = 13

	# the header's height inside the panel, where its rule runs, and the
	# room under the grid for the hint
	head_h : F32
	head_h = 48

	top : F32
	top = 56

	bottom : F32
	bottom = 36

	# the room the line that says which agent runs takes above the hint
	# while it shows (StateCoach.telling)
	told_h : F32
	told_h = 20

	# the room under the grid: the hint's, and the told line's while it
	# shows
	foot_h : Str -> F32
	foot_h = |telling| if (telling == "") bottom else bottom + told_h

	# a cell: the pitch from one character of the data face to the next at
	# the terminal's size, which a run of text advances by, spacing included,
	# and the terminal's line height
	cell : Scene.Measure -> { w : F32, h : F32 }
	cell = |measure| { w: (measure("00000000000", Theme.term_size, Data) - measure("0", Theme.term_size, Data)) / 10.0, h: Theme.term_line }

	# the box the grid fills: the panel less its padding, under the header
	# and above the hint and the told line while it shows
	area : Labels.Rect, Str -> Labels.Rect
	area = |p, telling| { x: p.x + Pane.coach_pad, y: p.y + top, w: F32.max(0.0, p.w - 2.0 * Pane.coach_pad), h: F32.max(0.0, p.h - top - foot_h(telling)) }

	# the most whole cells the area holds, at least one each way and at
	# most the helper's thousand
	size_for : Labels.Rect, Str, Scene.Measure -> Term.Size
	size_for = |p, telling, measure| {
		c = cell(measure)
		a = area(p, telling)
		fit = |room, side| U64.min(1000, U64.max(1, (F32.floor_to_u64_try(room / side)) ?? 1))
		{ cols: fit(a.w, c.w), rows: fit(a.h, c.h) }
	}

	# ── the words around the grid ──────────────────────────────────────────
	title_text : Str
	title_text = "coach"

	# The hint line, by the side with the keyboard. With the views: how to
	# give the coach the keyboard. With the coach: that keys type into the
	# coach's program and, once the terminal is live, the paste chord, then
	# the ways back to the views and the key that hides the panel. Before
	# them, where the wheel goes (scroll_note). A panel too narrow for the
	# line drops its first groups from their end, and never the ways back.
	hint_groups : Bool, Str, TermGrid.Grid -> { own : List(Str), keep : List(Str) }
	hint_groups = |focused, paste, g| {
		note = scroll_note(focused, g)
		if focused {
			typing = List.concat(["keys type into the coach"], if (paste == "") [] else ["${paste} paste"])
			{ own: if (TermGrid.back(g) > 0) List.concat(note, typing) else List.concat(typing, note), keep: ["Ctrl+Tab or a click for the views", "Ctrl+` hide"] }
		} else {
			{ own: note, keep: ["Ctrl+Tab or a click for the coach"] }
		}
	}

	# What the wheel does over the terminal, as the hint line says it: how
	# far back the panel is and how to return while it shows the history;
	# that the mouse goes to the program when the program has asked for
	# mouse reports, its clicks as well as its wheel (TermKeys.click), and
	# that the wheel does when a program on the alternate screen takes it
	# as arrows (TermKeys.wheel); how to scroll back once rows have
	# scrolled off; and nothing before then.
	scroll_note : Bool, TermGrid.Grid -> List(Str)
	scroll_note = |focused, g| {
		n = TermGrid.back(g)
		lines = if (n == 1) "1 line" else "${U64.to_str(n)} lines"
		if n > 0 {
			[if (focused) "${lines} up, Shift+PgDn or a key returns" else "${lines} up"]
		} else if g.modes.mouse {
			["the mouse goes to the program"]
		} else if g.alternate and g.modes.alt_scroll {
			["the wheel goes to the program"]
		} else if TermGrid.has_history(g) {
			[if (focused) "wheel or Shift+PgUp scrolls back" else "wheel scrolls back"]
		} else {
			[]
		}
	}

	# the paste chord's name once the terminal is live, and nothing before
	paste_of : Term.Link -> Str
	paste_of = |link| if (Term.session_of(link).is_ok()) TermKeys.paste_name(Term.command_keys(link)) else ""

	# ── the pill: what the coach is doing ──────────────────────────────────
	# The header's pill names what runs, and its dot wears the colour
	# doctor's verdict of the same weight wears on the health view
	# (Health.verdict_c): sound while the agent runs and draws its screen;
	# attention while the terminal or the agent starts, or has not been
	# started; a problem once it has stopped, exited or ended, or the agent
	# the setting names is not installed. A problem is also said in words
	# after a drawn middle dot (Chrome.joined), `codex   stopped`, since it
	# is the state the athlete has to act on.
	Pill : { verdict : Str, state : Str }

	pill : Agent.Began, Term.Link -> Pill
	pill = |began, link| {
		waiting = { verdict: "check", state: "" }
		match link {
			Idle => waiting
			Starting => waiting
			Live(l) =>
				match l.grid.child {
					_ if l.grid.cols == 0 => waiting
					Running => { verdict: "sound", state: "" }
					Exited(c) => { verdict: "problem", state: "exited with code ${I32.to_str(c)}" }
					Signaled(s) => { verdict: "problem", state: "ended on signal ${I32.to_str(s)}" }
				}
			Gone(_) => { verdict: "problem", state: if (began == NotInstalled) "not installed" else "stopped" }
		}
	}

	# the pill's dot colour
	pill_color : Pill -> Color.Rgba
	pill_color = |p| Health.verdict_c(p.verdict)

	# What the pill's words say, as the name and the problem after it: why
	# the last input was lost, alone, until input lands; otherwise what runs
	# (Agent.name) and the problem when there is one. Before a start has
	# answered there is no name, and a problem stands alone; a live
	# terminal with no name gives its size.
	pill_words : Str, Str, Agent.Began, Term.Link -> { head : Str, tail : Str }
	pill_words = |lost, who, began, link| {
		st = (pill(began, link)).state
		size = match link {
			Live(l) if l.grid.cols > 0 => "${U64.to_str(l.grid.cols)} x ${U64.to_str(l.grid.rows)}"
			_ => ""
		}
		if lost != "" {
			{ head: lost, tail: "" }
		} else if who != "" {
			{ head: who, tail: st }
		} else if st != "" {
			{ head: st, tail: "" }
		} else {
			{ head: size, tail: "" }
		}
	}

	# the reason a stopped terminal gives, wrapped to the area and drawn in
	# the panel's ink: a sentence to read, while the pill's dot carries the
	# problem's colour
	gone_lines : Term.Link, F32, Scene.Measure -> List(Str)
	gone_lines = |link, w, measure|
		match link {
			Gone(why) => Wrap.wrap(why, U64.max(10, (F32.floor_to_u64_try(w / (cell(measure)).w)) ?? 10))
			_ => []
		}

	# the header's mark, a prompt: a chevron and the cursor's bar under it
	mark_x : F32
	mark_x = 20

	name_x : F32
	name_x = 40

	name_size : F32
	name_size = 15

	# the chip: the update chip's style, a dot and the words, a gap after
	# the name
	chip_gap : F32
	chip_gap = 10

	chip_size : F32
	chip_size = Chrome.sync_size

	# the chip's box, where its words start, the words, cut with three dots
	# to the room the panel leaves right of the name, and the drawn middle
	# dot between the name and the state while the words are whole
	chip_of : Labels.Rect, Scene.Measure, { head : Str, tail : Str } -> { box : Labels.Rect, words_x : F32, words : Str, mid : Try(Labels.Pt, [NoMid]) }
	chip_of = |p, measure, said| {
		x = p.x + name_x + measure(title_text, name_size, Prose) + chip_gap
		h = chip_size + 2.0 * Theme.chip_py
		lead = Theme.chip_px + 2.0 * Theme.dot_end_r + Chrome.sync_dot_gap
		room = F32.max(0.0, p.x + p.w - Pane.coach_pad - x - lead - Theme.chip_px)
		words = Chrome.fit_words(measure, Chrome.joined(said.head, said.tail), room)
		y = p.y + 24.0 - h / 2.0
		{ box: { x, y, w: lead + measure(words, chip_size, Prose) + Theme.chip_px, h }, words_x: x + lead, words, mid: Chrome.mid_dot(measure, x + lead, y + h / 2.0, said.head, said.tail, words) }
	}

	# The told line (StateCoach.telling) above the hint, in the panel's ink:
	# its size, the hint's, or the chip's where the hint's would not fit the
	# room, and cut with three dots only where neither does.
	told_line : Scene.Measure, Str, F32 -> { text : Str, size : F32 }
	told_line = |measure, s, room|
		if (measure(s, 13.0, Prose) <= room) { text: s, size: 13.0 }
		else { text: Chrome.fit_words(measure, s, room), size: Chrome.sync_size }

	# the model's chip
	model_chip : Ui.Model, Labels.Rect, Scene.Measure -> { box : Labels.Rect, words_x : F32, words : Str, mid : Try(Labels.Pt, [NoMid]) }
	model_chip = |model, p, measure| chip_of(p, measure, pill_words(model.coach.typing.err, model.coach.who, model.coach.began, model.coach.link))

	labels : Ui.Model, Labels.Rect, Bool, Scene.Measure -> List(Labels.Label(Scene.Item))
	labels = |model, p, focused, measure| {
		head = { x: p.x, y: p.y, w: p.w, h: head_h }
		foot = { x: p.x, y: p.y + p.h - bottom, w: p.w, h: bottom }
		a = area(p, model.coach.telling)
		c = cell(measure)
		cw = model_chip(model, p, measure)
		chip = cw.box
		words_x = cw.words_x
		words = cw.words
		groups = hint_groups(focused, paste_of(model.coach.link), Term.grid_of(model.coach.link))
		hint = Chrome.fit_hint(measure, 13.0, Prose, foot.w - 2.0 * Pane.coach_pad, groups.own, groups.keep, [])
		gone = List.map_with_index(
			gone_lines(model.coach.link, a.w, measure),
			|l, i| Scene.fixed(measure, Scene.data(l, Theme.term_size, Theme.ink), { x: a.x, y: a.y + U64.to_f32(i) * c.h, align: Left }, a),
		)
		told_box = { x: p.x, y: p.y + p.h - bottom - told_h, w: p.w, h: told_h }
		told = told_line(measure, model.coach.telling, told_box.w - 2.0 * Pane.coach_pad)
		List.join([
			[Scene.fixed(measure, Scene.prose(title_text, name_size, if (focused) Theme.ink else Theme.ink_muted), { x: p.x + name_x, y: p.y + 24.0 - name_size / 2.0, align: Left }, head)],
			if (words == "") [] else [Scene.fixed(measure, Scene.prose(words, chip_size, Theme.ink_muted), { x: words_x, y: chip.y + Theme.chip_py, align: Left }, chip)],
			[Scene.fixed(measure, Scene.prose(hint, 13.0, Theme.ink_faint), { x: p.x + Pane.coach_pad, y: p.y + p.h - 26.0, align: Left }, foot)],
			if (model.coach.telling == "") [] else [Scene.fixed(measure, Scene.prose(told.text, told.size, Theme.ink), { x: p.x + Pane.coach_pad, y: told_box.y + (told_h - told.size) / 2.0, align: Left }, told_box)],
			gone,
		])
	}

	# the panel's words, as the gate reads them
	owned : Ui.Model, Labels.Rect, Bool, Scene.Measure -> List(Labels.Owned)
	owned = |model, p, focused, measure| Scene.owned(Labels.place(labels(model, p, focused, measure), { boxes: [], segs: [] }))

	# the header's shapes: the prompt mark, the chip, its dot in the pill's
	# colour and the middle dot before a problem, and the rule under the
	# header, in the name's ink
	head_shapes : Ui.Model, Labels.Rect, Bool, Scene.Measure -> List(Marks.Shape)
	head_shapes = |model, p, focused, measure| {
		ink = if (focused) Theme.ink else Theme.ink_muted
		cw = model_chip(model, p, measure)
		chip = cw.box
		cy = p.y + 24.0
		mx = p.x + mark_x
		mid = match cw.mid {
			Ok(at) => Marks.disc(at, chip_size * 0.1, Theme.ink_muted)
			Err(_) => []
		}
		List.join([
			Marks.stroke([{ x: mx, y: cy - 4.0 }, { x: mx + 5.0, y: cy }, { x: mx, y: cy + 4.0 }], 1.5, ink),
			Marks.stroke([{ x: mx + 7.0, y: cy + 5.0 }, { x: mx + 12.0, y: cy + 5.0 }], 1.5, ink),
			Marks.chip(chip, ink, Bool.False),
			Marks.dot({ x: chip.x + Theme.chip_px + Theme.dot_end_r, y: chip.y + chip.h / 2.0 }, End, pill_color(pill(model.coach.began, model.coach.link))),
			mid,
			Marks.block({ x: p.x + Pane.coach_pad, y: p.y + head_h, w: F32.max(0.0, p.w - 2.0 * Pane.coach_pad), h: 1.0 }, Color.with_alpha(Theme.ink_faint, Theme.a_grid)),
		])
	}

	# ── the grid ───────────────────────────────────────────────────────────
	# the box of the cell at a column and row, `span` cells wide
	cell_box : Labels.Rect, { w : F32, h : F32 }, U64, U64, U64 -> Labels.Rect
	cell_box = |a, c, x, y, span| { x: a.x + U64.to_f32(x) * c.w, y: a.y + U64.to_f32(y) * c.h, w: U64.to_f32(span) * c.w, h: c.h }

	# Every shape the grid draws, back to front: the backgrounds, joined
	# into one box per run of a colour along a row; the cursor's block; and
	# each cell's glyph pieces, underline and strike line, in its ink. A
	# wide character's pieces span its two cells, and the spacer cell after
	# it draws nothing of its own. A character the data face covers
	# (`covers`) is text and a cell drawn as a picture (`pictured`) is an
	# emoji, so neither has pieces here, though both keep their underline
	# and strike. A row with no background of its own draws no box, and a
	# cell holding a blank or a printable ASCII character, which has no
	# pieces, with no underline or strike draws nothing; both are told by a
	# test on the cell alone, so the empty part of a screen costs that test
	# and no more.
	shapes : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 }, (U32 -> Bool), (TermGrid.Cell -> Bool) -> List(Marks.Shape)
	shapes = |g, a, c, covers, pictured| {
		rows = List.map_with_index(List.repeat(0.U8, g.rows), |_, y| y)
		filled = |cl|
			match cl.bg {
				DefaultBg => Bool.False
				_ => Bool.True
			}
		grounds = List.join_map(
			rows,
			|y| {
				row = List.take_first(List.drop_first(g.cells, y * g.cols), g.cols)
				if List.any(row, filled) {
					spans = List.fold(
						List.map_with_index(row, |cl, x| { fill: TermGrid.ground(cl), x }),
						[],
						|acc, e|
							match e.fill {
								Panel => acc
								Fill(col) =>
									match List.last(acc) {
										Ok(l) if l.col == col and l.x + l.n == e.x => List.append(List.drop_last(acc, 1), { ..l, n: l.n + 1 })
										_ => List.append(acc, { col, x: e.x, n: 1 })
									}
							},
					)
					List.join_map(spans, |s| Marks.block(cell_box(a, c, s.x, y, s.n), s.col))
				} else {
					[]
				}
			},
		)
		cursor = if (g.cursor_shown and g.cursor_x < g.cols and g.cursor_y < g.rows) Marks.block(cell_box(a, c, g.cursor_x, g.cursor_y, 1), Theme.term_cursor) else []
		lined = TermGrid.underline.bitwise_or(TermGrid.strike)
		glyphs = List.join(
			List.map_with_index(
				g.cells,
				|cl, i| {
					cp = cl.cp
					if (cp == 0 or (cp >= 0x20 and cp < 0x7F)) and cl.flags.bitwise_and(lined) == 0 {
						[]
					} else {
						x = i % U64.max(1, g.cols)
						y = i // U64.max(1, g.cols)
						on_cursor = g.cursor_shown and g.cursor_x == x and g.cursor_y == y
						ink = if (on_cursor) Theme.term_ground else TermGrid.ink(cl)
						box = cell_box(a, c, x, y, if (TermGrid.flagged(cl, TermGrid.wide)) 2 else 1)
						drawn = if (TermGrid.flagged(cl, TermGrid.spacer) or covers(cp) or pictured(cl)) [] else List.join_map(TermGrid.pieces(TermGrid.glyph(cp), box), |p| piece(p, ink))
						under = if (TermGrid.flagged(cl, TermGrid.underline)) Marks.block({ x: box.x, y: box.y + box.h - Theme.term_light_w * 2.0, w: box.w, h: Theme.term_light_w }, ink) else []
						struck = if (TermGrid.flagged(cl, TermGrid.strike)) Marks.block({ x: box.x, y: box.y + box.h / 2.0, w: box.w, h: Theme.term_light_w }, ink) else []
						List.join([drawn, under, struck])
					}
				},
			),
		)
		List.join([grounds, cursor, glyphs])
	}

	piece : TermGrid.Piece, Color.Rgba -> List(Marks.Shape)
	piece = |p, ink| {
		tone = p.tone
		col = Color.with_alpha(ink, if (tone == Dim) Theme.a_dim else if (tone == Light) Theme.a_shade_light else if (tone == Mid) Theme.a_shade_mid else if (tone == Dark) Theme.a_shade_dark else Theme.a_focus)
		match p.shape {
			Fill(b) => Marks.block(b, col)
			Path(pp) => Marks.stroke(pp.pts, pp.w, col)
		}
	}

	# Each row's text, placed at its run's first column, a cell's line
	# centred on the font's size. A bold run is drawn twice, the second a
	# hair to the right, since the window's face has one weight. A cell
	# drawn as a picture is a space in its run (TermGrid.runs), so the text
	# after it keeps its column.
	text : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 }, (U32 -> Bool), (TermGrid.Cell -> Bool) -> List(Labels.Placed(Scene.Item))
	text = |g, a, c, covers, pictured| {
		rows = List.map_with_index(List.repeat(0.U8, g.rows), |_, y| y)
		List.join_map(
			rows,
			|y|
				List.join_map(
					TermGrid.runs(g, y, covers, pictured),
					|r| {
						b = cell_box(a, c, r.col, y, U64.max(1, Glyphs.count(r.text)))
						at = |dx| { box: { x: b.x + dx, y: b.y + (c.h - Theme.term_size) / 2.0, w: b.w, h: Theme.term_size }, region: a, item: Scene.data(r.text, Theme.term_size, r.ink) }
						if (r.bold) [at(0.0), at(Theme.term_bold_dx)] else [at(0.0)]
					},
				),
		)
	}

	# Whether a cell is drawn as a colour picture (Emoji.pictured): a
	# character the atlas holds, wide, followed by U+FE0F or one the data
	# face does not draw (`covers`), and shown, since a cell whose ink is
	# its background is hidden text. A spacer is never a picture: its wide
	# character's picture covers it.
	pictured_cell : (U32 -> Bool) -> (TermGrid.Cell -> Bool)
	pictured_cell = |covers| |cl|
		cl.fg != cl.bg
			and !(TermGrid.flagged(cl, TermGrid.spacer))
			and Emoji.pictured({ cp: cl.cp, wide: TermGrid.flagged(cl, TermGrid.wide), selected: TermGrid.flagged(cl, TermGrid.emoji), carried: covers(cl.cp) })

	# The colour picture of each cell drawn as one (`pictured`), back to
	# front with the text: the square of its cells (Emoji.square), two for
	# a wide character and one for a narrow one, at `k` device pixels to a
	# logical unit, cut from the atlas's copy for that size (Emoji.tile), at
	# the dim opacity when the cell is faint. The cursor's block and the
	# cell's background lie under it, the hollow cursor over it.
	pictures : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 }, F32, (TermGrid.Cell -> Bool) -> List(Marks.Cutout)
	pictures = |g, a, c, k, pictured|
		List.join(
			List.map_with_index(
				g.cells,
				|cl, i|
					if pictured(cl) {
						match Emoji.index(cl.cp) {
							Ok(n) => {
								into = Emoji.square(cell_box(a, c, i % U64.max(1, g.cols), i // U64.max(1, g.cols), if (TermGrid.flagged(cl, TermGrid.wide)) 2 else 1), k)
								[{ from: Emoji.tile(n, into.w * k), into, faint: TermGrid.flagged(cl, TermGrid.faint) }]
							}
							Err(_) => []
						}
					} else {
						[]
					},
			),
		)

	# the cursor's outline while the views have the keyboard: a hollow box
	# the cell's glyph shows through in its own ink
	hollow : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 } -> List(Marks.Shape)
	hollow = |g, a, c|
		if g.cursor_shown and g.cursor_x < g.cols and g.cursor_y < g.rows {
			b = cell_box(a, c, g.cursor_x, g.cursor_y, 1)
			t = Theme.term_light_w
			List.join([
				Marks.block({ ..b, h: t }, Theme.term_cursor),
				Marks.block({ ..b, y: b.y + b.h - t, h: t }, Theme.term_cursor),
				Marks.block({ ..b, w: t }, Theme.term_cursor),
				Marks.block({ ..b, x: b.x + b.w - t, w: t }, Theme.term_cursor),
			])
		} else {
			[]
		}

	# The scrollbar in the gutter right of the grid, beside its rows, once
	# rows have scrolled off the screen: a track and a thumb whose length
	# is the rows shown against the history's and whose place is theirs in
	# it, at the bottom on the live screen. The alternate screen keeps no
	# history, so it draws none.
	scrollbar : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 } -> List(Marks.Shape)
	scrollbar = |g, a, c|
		if TermGrid.has_history(g) {
			track = U64.to_f32(g.rows) * c.h
			t = Scroll.thumb(track, g.top, g.rows, g.total)
			Marks.scrollbar({ x: a.x + a.w + (Pane.coach_pad - Theme.scroll_w) / 2.0, y: a.y, w: Theme.scroll_w, h: track }, t.y, t.h)
		} else {
			[]
		}

	# the 1-based cell of the grid under a point, as a mouse report names
	# it; a point outside the grid names the nearest cell
	cell_at : Labels.Rect, { w : F32, h : F32 }, TermGrid.Grid, { x : F32, y : F32 } -> { col : U64, row : U64 }
	cell_at = |a, c, g, pt| {
		along = |d, side, n| U64.min(U64.max(1, n), 1 + (if (d <= 0.0 or side <= 0.0) 0 else (F32.floor_to_u64_try(d / side)) ?? 0))
		{ col: along(pt.x - a.x, c.w, g.cols), row: along(pt.y - a.y, c.h, g.rows) }
	}

	# whether a point is over one of the grid's cells, inside the area the
	# grid fills: not the header above it, the hint below it, the padding
	# beside it or the part of the area past its last whole cell
	on_grid : Labels.Rect, { w : F32, h : F32 }, TermGrid.Grid, { x : F32, y : F32 } -> Bool
	on_grid = |a, c, g, pt| {
		w = F32.min(a.w, U64.to_f32(g.cols) * c.w)
		h = F32.min(a.h, U64.to_f32(g.rows) * c.h)
		pt.x >= a.x and pt.x < a.x + w and pt.y >= a.y and pt.y < a.y + h
	}

	# the middle of the 1-based cell `col`, `row`; 0 and one past the last
	# name the margins beside the grid
	cell_middle : Labels.Rect, { w : F32, h : F32 }, { col : U64, row : U64 } -> { x : F32, y : F32 }
	cell_middle = |a, c, at| { x: a.x + (U64.to_f32(at.col) - 0.5) * c.w, y: a.y + (U64.to_f32(at.row) - 0.5) * c.h }

	# the panel's header, grid and words inside the panel at p; the cursor is
	# solid while the coach has the keyboard
	draw! : Ui.Model, Labels.Rect, Bool, Draw.Frame => {}
	draw! = |model, p, focused, frame| {
		measure = Scene.measure_of(model)
		a = area(p, model.coach.telling)
		c = cell(measure)
		Marks.draw!(frame, head_shapes(model, p, focused, measure))
		match model.coach.link {
			Live(l) => {
				g = if (focused) l.grid else { ..l.grid, cursor_shown: Bool.False }
				# the data face is read once here: a closure over the model
				# would hold the whole model, and the grid calls it for each
				# cell it cannot tell from its code point alone
				face = (Scene.faces(model)).data
				covers = |cp| cp >= 0x80 and Glyphs.covers(face, cp)
				# emoji are pictures once the atlas is read; until then, and
				# without it, each draws as it would without the atlas
				read = match model.coach.emoji {
					Read(_) => Bool.True
					_ => Bool.False
				}
				shows = pictured_cell(covers)
				pictured = |cl| read and shows(cl)
				Marks.draw!(frame, shapes(g, a, c, covers, pictured))
				match model.coach.emoji {
					Read(tex) => Marks.cutouts!(frame, tex, pictures(g, a, c, model.ui_scale * (Window.read_scale!()).x, pictured))
					_ => {}
				}
				Marks.draw!(frame, List.join([if (focused) [] else hollow(l.grid, a, c), scrollbar(l.grid, a, c)]))
				Scene.draw!(frame, model, text(g, a, c, covers, pictured))
			}
			_ => {}
		}
		Scene.draw!(frame, model, Labels.place(labels(model, p, focused, measure), { boxes: [], segs: [] }))
	}
}

# the grid fills the area with whole cells: in the smallest window's panel,
# 336 by 568, a cell of 7.2 by 17 gives 42 columns and 28 rows, 26 while
# the told line shows, and a panel too small for one cell still asks for
# one
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.6
	TermView.size_for({ x: 628.0, y: 16.0, w: 336.0, h: 568.0 }, "", m) == { cols: 42, rows: 28 } and TermView.size_for({ x: 0.0, y: 0.0, w: 10.0, h: 10.0 }, "", m) == { cols: 1, rows: 1 }
		and TermView.size_for({ x: 628.0, y: 16.0, w: 336.0, h: 568.0 }, "Claude Code runs here on your own account.", m) == { cols: 42, rows: 26 }
}

# the hollow cursor is four edges of the cursor's cell, and none where the
# grid shows no cursor
expect {
	g = { ..TermGrid.empty, cols: 4, rows: 2, cursor_shown: Bool.True, cursor_x: 2, cursor_y: 1, cells: List.repeat({ cp: ' ', fg: DefaultFg, bg: DefaultBg, flags: 0 }, 8) }
	h = TermView.hollow(g, { x: 0.0, y: 0.0, w: 40.0, h: 40.0 }, { w: 10.0, h: 20.0 })
	List.len(h) == 4 and List.all(h, |s| (Marks.bounds(s)).x >= 20.0 and (Marks.bounds(s)).y >= 20.0) and TermView.hollow({ ..g, cursor_shown: Bool.False }, { x: 0.0, y: 0.0, w: 40.0, h: 40.0 }, { w: 10.0, h: 20.0 }) == []
}

# the hint line says how to reach the coach, or that keys type into the
# coach, the paste chord once the terminal is live, and how to leave it
expect {
	back = ["Ctrl+Tab or a click for the views", "Ctrl+` hide"]
	TermView.hint_groups(Bool.False, "Cmd+V", TermGrid.empty) == { own: [], keep: ["Ctrl+Tab or a click for the coach"] }
		and TermView.hint_groups(Bool.True, "Cmd+V", TermGrid.empty) == { own: ["keys type into the coach", "Cmd+V paste"], keep: back }
		and TermView.hint_groups(Bool.True, "", TermGrid.empty) == { own: ["keys type into the coach"], keep: back }
		and TermView.paste_of(Term.drawn(TermGrid.empty, Bool.True)) == "Cmd+V" and TermView.paste_of(Term.drawn(TermGrid.empty, Bool.False)) == "Ctrl+Shift+V" and TermView.paste_of(Starting) == ""
}

# a run of one background colour along a row is one box; the panel shows
# through a cell with no background of its own
expect {
	cl = |bg| { cp: ' ', fg: DefaultFg, bg, flags: 0 }
	g = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl(Palette(1)), cl(Palette(1)), cl(DefaultBg), cl(Palette(2))] }
	s = TermView.shapes(g, { x: 0.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 }, |_| Bool.False, |_| Bool.False)
	List.map(s, Marks.bounds) == [{ x: 0.0, y: 0.0, w: 20.0, h: 20.0 }, { x: 30.0, y: 0.0, w: 10.0, h: 20.0 }]
}

# a character the font lacks draws its placeholder, a wide one across both
# its cells, and its spacer draws nothing, whatever it holds
expect {
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	g = { ..TermGrid.empty, cols: 3, rows: 1, cells: [cl(0x4E2D, TermGrid.wide), cl(0x4E2D, TermGrid.spacer), cl('a', 0)] }
	s = TermView.shapes(g, { x: 0.0, y: 0.0, w: 30.0, h: 20.0 }, { w: 10.0, h: 20.0 }, |_| Bool.False, |_| Bool.False)
	List.len(s) == 4 and List.all(s, |sh| (Marks.bounds(sh)).x + (Marks.bounds(sh)).w <= 20.0 - Theme.term_inset + 0.001) and List.any(s, |sh| (Marks.bounds(sh)).w > 10.0)
}

# a bold run is drawn twice, the second a hair to the right; every run
# sits at its first column
expect {
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	g = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl('a', 0), cl(' ', 0), cl('b', TermGrid.bold), cl('c', TermGrid.bold)] }
	t = TermView.text(g, { x: 5.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 }, |_| Bool.False, |_| Bool.False)
	List.map(t, |p| p.box.x) == [5.0, 25.0, 25.0 + Theme.term_bold_dx] and List.map(t, |p| p.item.text) == ["a", "bc", "bc"]
}

# The status line Claude Code can draw, 📁 🧠 ⚡ 🔢 📊 💰 each followed by
# a letter, as the helper sends it: each emoji a wide cell and its spacer.
# With the atlas read, each emoji is one picture, the square of its own two
# cells, and draws no box; ⚡, which the data face carries, is a picture
# and not text. Every letter is text in the column it has without the
# atlas, where five of the emoji are hollow boxes and ⚡ is text.
expect {
	emoji = [0x1F4C1, 0x1F9E0, 0x26A1, 0x1F522, 0x1F4CA, 0x1F4B0]
	letters = ['a', 'b', 'c', 'd', 'e', 'f']
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	cells = List.join(List.map_with_index(emoji, |cp, i| [cl(cp, TermGrid.wide), cl(0, TermGrid.spacer), cl(U8.to_u32((List.get(letters, i)) ?? 'z'), 0)]))
	g = { ..TermGrid.empty, cols: 18, rows: 1, cells }
	a = { x: 0.0, y: 0.0, w: 180.0, h: 20.0 }
	c = { w: 10.0, h: 20.0 }
	covers = |cp| cp == 0x26A1
	emo_on = TermView.pictured_cell(covers)
	emo_off = |_| Bool.False
	pics = TermView.pictures(g, a, c, 2.0, emo_on)
	List.map(pics, |p| p.into) == List.map_with_index(emoji, |_, i| { x: 30.0 * U64.to_f32(i), y: 0.0, w: 20.0, h: 20.0 })
		and List.all(pics, |p| p.from.w == 48.0 and !(p.faint))
		and TermView.shapes(g, a, c, covers, emo_on) == []
		and List.len(TermView.shapes(g, a, c, covers, emo_off)) == 5 * 4
		and List.map(TermView.text(g, a, c, covers, emo_on), |p| { x: p.box.x, t: p.item.text }) == [{ x: 0.0, t: "  a  b  c  d  e  f" }]
		and List.map(TermView.text(g, a, c, covers, emo_off), |p| { x: p.box.x, t: p.item.text }) == [{ x: 0.0, t: "  a  b⚡ c  d  e  f" }]
}

# A coach's line of one-cell emoji, ❤️ x ☀ y ✔ z ❤ w, as the helper sends
# it: each emoji one cell, ❤️ flagged for its U+FE0F. ❤️ and the bare ☀,
# which the data face does not draw, are pictures as wide as their one
# cell and centred on the line, from the tiny copy; the bare ✔ and ❤, which
# the face draws through their stand-ins, stay text; and every letter
# keeps the column it has without the atlas, where ☀ is a hollow box and
# ❤️ is text. A hidden cell, its ink its background, shows no picture; a
# faint emoji's picture is faint; and a sequence the helper sent as two
# wide cells, a hand and the skin tone after it, is two pictures, each in
# its own two cells.
expect {
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	a = { x: 0.0, y: 0.0, w: 100.0, h: 20.0 }
	c = { w: 10.0, h: 20.0 }
	covers = |cp| cp == 0x2714 or cp == 0x2764
	line = { ..TermGrid.empty, cols: 8, rows: 1, cells: [cl(0x2764, TermGrid.emoji), cl('x', 0), cl(0x2600, 0), cl('y', 0), cl(0x2714, 0), cl('z', 0), cl(0x2764, 0), cl('w', 0)] }
	on = TermView.pictured_cell(covers)
	off = |_| Bool.False
	hidden = { ..TermGrid.empty, cols: 2, rows: 1, cells: [{ ..cl(0x1F4C1, TermGrid.wide), fg: Palette(1), bg: Palette(1) }, cl(0, TermGrid.spacer)] }
	faint = { ..TermGrid.empty, cols: 2, rows: 1, cells: [cl(0x1F4C1, TermGrid.wide.bitwise_or(TermGrid.faint)), cl(0, TermGrid.spacer)] }
	toned = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl(0x1F44D, TermGrid.wide), cl(0, TermGrid.spacer), cl(0x1F3FD, TermGrid.wide), cl(0, TermGrid.spacer)] }
	pics = |g| TermView.pictures(g, a, c, 1.0, on)
	text = |pred| List.map(TermView.text(line, a, c, covers, pred), |p| { x: p.box.x, t: p.item.text })
	List.map(pics(line), |p| p.into) == [{ x: 0.0, y: 5.0, w: 10.0, h: 10.0 }, { x: 20.0, y: 5.0, w: 10.0, h: 10.0 }]
		and List.all(pics(line), |p| p.from.w == 12.0)
		and TermView.shapes(line, a, c, covers, on) == []
		and List.len(TermView.shapes(line, a, c, covers, off)) == 4
		and text(on) == [{ x: 0.0, t: " x y✔z❤w" }]
		and text(off) == [{ x: 0.0, t: "❤x y✔z❤w" }]
		and pics(hidden) == []
		and List.map(pics(faint), |p| p.faint) == [Bool.True]
		and List.map(pics(toned), |p| p.into.x) == [0.0, 20.0]
}

# The pill's dot wears doctor's sound colour while the agent runs and
# draws its screen, the attention colour while the terminal or the agent
# starts or has not been started, and the problem colour once it has
# stopped, exited, ended, or the agent is not installed; only a problem
# is said in words after the name
expect {
	live = |child| Term.drawn({ ..TermGrid.empty, cols: 80, rows: 24, child }, Bool.False)
	blank = Term.drawn(TermGrid.empty, Bool.False)
	colour = |began, link| TermView.pill_color(TermView.pill(began, link))
	words = |began, link| TermView.pill_words("", "codex", began, link)
	colour(Ran, live(Running)) == Theme.tsb_c and words(Ran, live(Running)) == { head: "codex", tail: "" }
		and colour(Ran, Starting) == Theme.gold_c and words(Ran, Starting) == { head: "codex", tail: "" }
		and colour(Ran, Idle) == Theme.gold_c and words(Ran, Idle) == { head: "codex", tail: "" }
		and colour(Ran, blank) == Theme.gold_c and words(Ran, blank) == { head: "codex", tail: "" }
		and colour(Ran, Gone("x")) == Theme.alarm_c and words(Ran, Gone("x")) == { head: "codex", tail: "stopped" }
		and colour(NotRun, Gone("x")) == Theme.alarm_c and words(NotRun, Gone("x")) == { head: "codex", tail: "stopped" }
		and colour(NotInstalled, Gone("x")) == Theme.alarm_c and words(NotInstalled, Gone("x")) == { head: "codex", tail: "not installed" }
		and colour(Ran, live(Exited(1))) == Theme.alarm_c and words(Ran, live(Exited(1))) == { head: "codex", tail: "exited with code 1" }
		and colour(Ran, live(Signaled(9))) == Theme.alarm_c and words(Ran, live(Signaled(9))) == { head: "codex", tail: "ended on signal 9" }
		and TermView.pill_color(TermView.pill(Ran, live(Running))) == Health.verdict_c("sound")
}

# before a start has answered there is no name: a problem stands alone, a
# live terminal gives its size, and a start says nothing; why input was
# lost stands alone until input lands
expect {
	live = |child| Term.drawn({ ..TermGrid.empty, cols: 80, rows: 24, child }, Bool.False)
	TermView.pill_words("", "", Ran, Gone("x")) == { head: "stopped", tail: "" } and TermView.pill_words("", "", Ran, live(Running)) == { head: "80 x 24", tail: "" }
		and TermView.pill_words("", "", Ran, Starting) == { head: "", tail: "" }
		and TermView.pill_words("typing was lost: x", "codex", Ran, Gone("y")) == { head: "typing was lost: x", tail: "" }
}

# the pill's words join the name and the problem with a drawn middle dot
# between them while they are whole, and draw none when cut or alone
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.6
	wide = TermView.chip_of({ x: 0.0, y: 0.0, w: 400.0, h: 600.0 }, m, { head: "codex", tail: "stopped" })
	narrow = TermView.chip_of({ x: 0.0, y: 0.0, w: 120.0, h: 600.0 }, m, { head: "codex", tail: "stopped" })
	alone = TermView.chip_of({ x: 0.0, y: 0.0, w: 400.0, h: 600.0 }, m, { head: "codex", tail: "" })
	wide.words == "codex   stopped" and wide.mid.is_ok() and narrow.mid.is_err() and alone.words == "codex" and alone.mid.is_err()
}

# Where the wheel goes, in the hint line: back through the history once
# rows have scrolled off, how far back and how to return while the panel
# is there, the mouse to a program that asked for mouse reports and the
# wheel to one on the alternate screen that takes it as arrows; first
# among the groups while the panel is back, so a narrow panel keeps it
expect {
	g = { ..TermGrid.empty, cols: 80, rows: 24, total: 100, top: 76 }
	TermView.scroll_note(Bool.True, TermGrid.empty) == [] and TermView.scroll_note(Bool.True, g) == ["wheel or Shift+PgUp scrolls back"]
		and TermView.scroll_note(Bool.False, g) == ["wheel scrolls back"] and TermView.scroll_note(Bool.True, { ..g, top: 75 }) == ["1 line up, Shift+PgDn or a key returns"]
		and TermView.scroll_note(Bool.False, { ..g, top: 40 }) == ["36 lines up"]
		and TermView.scroll_note(Bool.True, { ..g, alternate: Bool.True, total: 24, top: 0, modes: { ..TermGrid.modes_of(0), alt_scroll: Bool.True } }) == ["the wheel goes to the program"]
		and TermView.scroll_note(Bool.True, { ..g, alternate: Bool.True, total: 24, top: 0 }) == []
		and TermView.scroll_note(Bool.True, { ..g, modes: { ..TermGrid.modes_of(0), mouse: Bool.True } }) == ["the mouse goes to the program"]
		and (TermView.hint_groups(Bool.True, "Cmd+V", { ..g, top: 40 })).own == ["36 lines up, Shift+PgDn or a key returns", "keys type into the coach", "Cmd+V paste"]
		and (TermView.hint_groups(Bool.True, "Cmd+V", g)).own == ["keys type into the coach", "Cmd+V paste", "wheel or Shift+PgUp scrolls back"]
}

# the scrollbar sits in the gutter right of the grid, as tall as its rows,
# its thumb at the bottom on the live screen and at the top at the
# history's oldest row; a screen with no history draws none
expect {
	a = { x: 16.0, y: 56.0, w: 400.0, h: 400.0 }
	c = { w: 10.0, h: 20.0 }
	g = { ..TermGrid.empty, cols: 40, rows: 10, total: 100, top: 90 }
	live = List.map(TermView.scrollbar(g, a, c), Marks.bounds)
	oldest = List.map(TermView.scrollbar({ ..g, top: 0 }, a, c), Marks.bounds)
	match (live, oldest) {
		([track, thumb], [_, top_thumb]) =>
			track.x >= a.x + a.w and track.x + track.w <= a.x + a.w + Pane.coach_pad and track.y == a.y and track.h == 200.0
				and (thumb.y + thumb.h - (track.y + track.h)).abs() < 0.001 and top_thumb.y == track.y
		_ => Bool.False
	}
		and TermView.scrollbar({ ..g, total: 10, top: 0 }, a, c) == []
}

# a point names the 1-based cell under it, and a point off the grid the
# nearest cell
expect {
	a = { x: 16.0, y: 56.0, w: 400.0, h: 400.0 }
	c = { w: 10.0, h: 20.0 }
	g = { ..TermGrid.empty, cols: 40, rows: 10 }
	TermView.cell_at(a, c, g, { x: 16.0, y: 56.0 }) == { col: 1, row: 1 } and TermView.cell_at(a, c, g, { x: 61.0, y: 99.0 }) == { col: 5, row: 3 }
		and TermView.cell_at(a, c, g, { x: 0.0, y: 0.0 }) == { col: 1, row: 1 } and TermView.cell_at(a, c, g, { x: 9000.0, y: 9000.0 }) == { col: 40, row: 10 }
}

# A point is over the grid inside its cells, from the first cell's corner
# to the last cell's far edge and no further: the padding, the header, the
# hint and the area past the last whole cell are off it. A cell's middle
# names that cell, at the corners as well.
expect {
	a = { x: 16.0, y: 56.0, w: 405.0, h: 207.0 }
	c = { w: 10.0, h: 20.0 }
	g = { ..TermGrid.empty, cols: 40, rows: 10 }
	on = |x, y| TermView.on_grid(a, c, g, { x, y })
	mid = |col, row| TermView.cell_middle(a, c, { col, row })
	on(16.0, 56.0) and on(415.9, 255.9) and !(on(416.0, 100.0)) and !(on(100.0, 256.0)) and !(on(15.9, 100.0)) and !(on(100.0, 55.9))
		and !(TermView.on_grid(a, c, TermGrid.empty, { x: 16.0, y: 56.0 }))
		and TermView.cell_at(a, c, g, mid(1, 1)) == { col: 1, row: 1 } and TermView.cell_at(a, c, g, mid(40, 10)) == { col: 40, row: 10 }
		and !(on((mid(0, 1)).x, (mid(0, 1)).y)) and !(on((mid(41, 10)).x, (mid(41, 10)).y)) and !(on((mid(5, 0)).x, (mid(5, 0)).y))
}

# a character the data face covers is text in its column, drawn with no
# placeholder, and the run it is in spans its cells
expect {
	cl = |cp| { cp, fg: DefaultFg, bg: DefaultBg, flags: 0 }
	g = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl('1'), cl(0x2013), cl('9'), cl(0x2192)] }
	covers = |cp| cp == 0x2013 or cp == 0x2192
	t = TermView.text(g, { x: 0.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 }, covers, |_| Bool.False)
	TermView.shapes(g, { x: 0.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 }, covers, |_| Bool.False) == []
		and List.map(t, |p| p.item.text) == ["1–9→"] and List.map(t, |p| p.box.w) == [40.0]
		and List.len(TermView.shapes(g, { x: 0.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 }, |_| Bool.False, |_| Bool.False)) == 8
}
