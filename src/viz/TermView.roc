import rr.Color
import rr.Draw
import Labels
import Marks
import Scene
import Term
import TermGrid
import Theme
import Ui
import Wrap

TermView :: [].{
	# ── the coach terminal, drawn ──────────────────────────────────────────
	# The terminal's grid in the window's data face, in the window's
	# palette: each cell's background where it has one, its character in
	# its ink, box-drawing and block characters as shapes, and the cursor
	# as a block. It is reached only while the coach panel's flag is on,
	# as its own view, which fills the window's panel until the coach panel
	# lays it beside the views.
	view : U8
	view = 13

	# the program the view's terminal runs: the system shell, interactive
	program : List(Str)
	program = ["sh", "-i"]

	# the grid's top and the room under it for the hint
	top : F32
	top = 64

	bottom : F32
	bottom = 40

	# a cell: the pitch from one character of the data face to the next at
	# the terminal's size, which a run of text advances by, spacing included,
	# and the terminal's line height
	cell : Scene.Measure -> { w : F32, h : F32 }
	cell = |measure| { w: (measure("00000000000", Theme.term_size, Data) - measure("0", Theme.term_size, Data)) / 10.0, h: Theme.term_line }

	# the box the grid fills: the panel's content edges, under the header
	area : { w : F32, h : F32 } -> Labels.Rect
	area = |win| { x: Theme.edge_l, y: top, w: F32.max(0.0, win.w - Theme.edge_l - Theme.edge_r), h: F32.max(0.0, win.h - top - bottom) }

	# the most whole cells the area holds, at least one each way and at
	# most the helper's thousand
	size_for : { w : F32, h : F32 }, Scene.Measure -> Term.Size
	size_for = |win, measure| {
		c = cell(measure)
		a = area(win)
		fit = |room, side| U64.min(1000, U64.max(1, (F32.floor_to_u64_try(room / side)) ?? 1))
		{ cols: fit(a.w, c.w), rows: fit(a.h, c.h) }
	}

	# ── the words around the grid ──────────────────────────────────────────
	title_text : Str
	title_text = "coach terminal"

	hint_text : Str
	hint_text = "Ctrl+` views   R reload   ESC quit"

	# what the header's right side says the terminal is doing
	status_text : Term.Link -> Str
	status_text = |link|
		match link {
			Idle => "not started"
			Starting => "starting stride-term"
			Live(l) =>
				match l.grid.child {
					_ if l.grid.cols == 0 => "waiting for the screen"
					Running => "${U64.to_str(l.grid.cols)} x ${U64.to_str(l.grid.rows)}"
					Exited(c) => "the shell exited with code ${I32.to_str(c)}"
					Signaled(s) => "the shell ended on signal ${I32.to_str(s)}"
				}
			Gone(_) => "stopped"
		}

	# the reason a stopped terminal gives, wrapped to the area
	gone_lines : Term.Link, F32, Scene.Measure -> List(Str)
	gone_lines = |link, w, measure|
		match link {
			Gone(why) => Wrap.wrap(why, U64.max(10, (F32.floor_to_u64_try(w / (cell(measure)).w)) ?? 10))
			_ => []
		}

	labels : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	labels = |model, measure| {
		win = model.win
		head = { x: 0.0, y: 0.0, w: win.w, h: top }
		foot = { x: 0.0, y: win.h - bottom, w: win.w, h: bottom }
		a = area(win)
		c = cell(measure)
		gone = List.map_with_index(
			gone_lines(model.coach, a.w, measure),
			|l, i| Scene.fixed(measure, Scene.data(l, Theme.term_size, Theme.alarm_c), { x: a.x, y: a.y + U64.to_f32(i) * c.h, align: Left }, a),
		)
		List.concat(
			[
				Scene.fixed(measure, Scene.prose(title_text, 15.0, Theme.ink), { x: Theme.edge_l, y: 30.0, align: Left }, head),
				Scene.fixed(measure, Scene.data(status_text(model.coach), Theme.value_size, Theme.ink_muted), { x: Theme.right_edge(win.w), y: 32.0, align: Right }, head),
				Scene.fixed(measure, Scene.prose(hint_text, 13.0, Theme.ink_faint), { x: Theme.edge_l, y: win.h - 30.0, align: Left }, foot),
			],
			gone,
		)
	}

	# the header's, the hint's and a stopped terminal's words, as the gate
	# reads them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| Scene.owned(Labels.place(labels(model, measure), { boxes: [], segs: [] }))

	# ── the grid ───────────────────────────────────────────────────────────
	# the box of the cell at a column and row, `span` cells wide
	cell_box : Labels.Rect, { w : F32, h : F32 }, U64, U64, U64 -> Labels.Rect
	cell_box = |a, c, x, y, span| { x: a.x + U64.to_f32(x) * c.w, y: a.y + U64.to_f32(y) * c.h, w: U64.to_f32(span) * c.w, h: c.h }

	# Every shape the grid draws, back to front: the backgrounds, joined
	# into one box per run of a colour along a row; the cursor's block; and
	# each cell's glyph pieces, underline and strike line, in its ink. A
	# wide character's pieces span its two cells, and the spacer cell after
	# it draws nothing of its own.
	shapes : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 } -> List(Marks.Shape)
	shapes = |g, a, c| {
		rows = List.map_with_index(List.repeat(0.U8, g.rows), |_, y| y)
		grounds = List.join_map(
			rows,
			|y| {
				row = List.take_first(List.drop_first(g.cells, y * g.cols), g.cols)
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
			},
		)
		cursor = if (g.cursor_shown and g.cursor_x < g.cols and g.cursor_y < g.rows) Marks.block(cell_box(a, c, g.cursor_x, g.cursor_y, 1), Theme.term_cursor) else []
		glyphs = List.join(
			List.map_with_index(
				g.cells,
				|cl, i| {
					x = i % U64.max(1, g.cols)
					y = i // U64.max(1, g.cols)
					on_cursor = g.cursor_shown and g.cursor_x == x and g.cursor_y == y
					ink = if (on_cursor) Theme.term_ground else TermGrid.ink(cl)
					box = cell_box(a, c, x, y, if (TermGrid.flagged(cl, TermGrid.wide)) 2 else 1)
					drawn = if (TermGrid.flagged(cl, TermGrid.spacer)) [] else List.join_map(TermGrid.pieces(TermGrid.glyph(cl.cp), box), |p| piece(p, ink))
					under = if (TermGrid.flagged(cl, TermGrid.underline)) Marks.block({ x: box.x, y: box.y + box.h - Theme.term_light_w * 2.0, w: box.w, h: Theme.term_light_w }, ink) else []
					struck = if (TermGrid.flagged(cl, TermGrid.strike)) Marks.block({ x: box.x, y: box.y + box.h / 2.0, w: box.w, h: Theme.term_light_w }, ink) else []
					List.join([drawn, under, struck])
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
	# hair to the right, since the window's face has one weight.
	text : TermGrid.Grid, Labels.Rect, { w : F32, h : F32 } -> List(Labels.Placed(Scene.Item))
	text = |g, a, c| {
		rows = List.map_with_index(List.repeat(0.U8, g.rows), |_, y| y)
		List.join_map(
			rows,
			|y|
				List.join_map(
					TermGrid.runs(g, y),
					|r| {
						b = cell_box(a, c, r.col, y, U64.max(1, Str.count_utf8_bytes(r.text)))
						at = |dx| { box: { x: b.x + dx, y: b.y + (c.h - Theme.term_size) / 2.0, w: b.w, h: Theme.term_size }, region: a, item: Scene.data(r.text, Theme.term_size, r.ink) }
						if (r.bold) [at(0.0), at(Theme.term_bold_dx)] else [at(0.0)]
					},
				),
		)
	}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		a = area(model.win)
		c = cell(measure)
		match model.coach {
			Live(l) => {
				Marks.draw!(frame, shapes(l.grid, a, c))
				Scene.draw!(frame, model, text(l.grid, a, c))
			}
			_ => {}
		}
		Scene.draw!(frame, model, Labels.place(labels(model, measure), { boxes: [], segs: [] }))
		Ok({})
	}
}

# the grid fills the area with whole cells: at the window's smallest size
# a cell of 7.2 by 17 gives 125 columns and 29 rows, and a window too
# small for one cell still asks for one
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.6
	TermView.size_for({ w: 980.0, h: 600.0 }, m) == { cols: 125, rows: 29 } and TermView.size_for({ w: 10.0, h: 10.0 }, m) == { cols: 1, rows: 1 }
}

# a run of one background colour along a row is one box; the panel shows
# through a cell with no background of its own
expect {
	cl = |bg| { cp: ' ', fg: DefaultFg, bg, flags: 0 }
	g = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl(Palette(1)), cl(Palette(1)), cl(DefaultBg), cl(Palette(2))] }
	s = TermView.shapes(g, { x: 0.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 })
	List.map(s, Marks.bounds) == [{ x: 0.0, y: 0.0, w: 20.0, h: 20.0 }, { x: 30.0, y: 0.0, w: 10.0, h: 20.0 }]
}

# a character the font lacks draws its placeholder, a wide one across both
# its cells, and its spacer draws nothing, whatever it holds
expect {
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	g = { ..TermGrid.empty, cols: 3, rows: 1, cells: [cl(0x4E2D, TermGrid.wide), cl(0x4E2D, TermGrid.spacer), cl('a', 0)] }
	s = TermView.shapes(g, { x: 0.0, y: 0.0, w: 30.0, h: 20.0 }, { w: 10.0, h: 20.0 })
	List.len(s) == 4 and List.all(s, |sh| (Marks.bounds(sh)).x + (Marks.bounds(sh)).w <= 20.0 - Theme.term_inset + 0.001) and List.any(s, |sh| (Marks.bounds(sh)).w > 10.0)
}

# a bold run is drawn twice, the second a hair to the right; every run
# sits at its first column
expect {
	cl = |cp, flags| { cp, fg: DefaultFg, bg: DefaultBg, flags }
	g = { ..TermGrid.empty, cols: 4, rows: 1, cells: [cl('a', 0), cl(' ', 0), cl('b', TermGrid.bold), cl('c', TermGrid.bold)] }
	t = TermView.text(g, { x: 5.0, y: 0.0, w: 40.0, h: 20.0 }, { w: 10.0, h: 20.0 })
	List.map(t, |p| p.box.x) == [5.0, 25.0, 25.0 + Theme.term_bold_dx] and List.map(t, |p| p.item.text) == ["a", "bc", "bc"]
}

# the status names the terminal's state, and a stopped terminal its reason
expect TermView.status_text(Starting) == "starting stride-term" and TermView.status_text(Gone("x")) == "stopped" and TermView.status_text(Idle) == "not started"
