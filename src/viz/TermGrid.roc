import rr.Color
import Glyphs
import Labels
import Theme

TermGrid :: [].{
	# ── the coach terminal's screen, as the window reads it (pure) ─────────
	# The helper sends the screen as a grid (term/src/protocol.zig defines
	# the layout): a 75-byte little-endian header, then one 13-byte cell
	# per column and row, row by row. A cell is a code point, a foreground
	# and a background colour and a byte of flags. A colour is four bytes:
	# a kind, then a palette index for one of the sixteen ANSI colours, or
	# red, green and blue for any other colour, which arrives resolved. The
	# helper has already swapped the two colours of an inverse cell.
	#
	# The header also names where the rows sent sit in the terminal's
	# history: how many rows the scrollback and the screen hold together,
	# and which of them is the grid's first. The live screen is the last
	# `rows` of them; a grid whose first row is earlier is the history the
	# panel scrolls back through.
	#
	# The header ends with what the athlete's keyboard layout types on each
	# key (TermKeys.layout_keys), a byte a key: the character when it is
	# printable ASCII, 0 when it is another or the system names none.
	#
	# A box-drawing character is drawn as line segments and a block element
	# as filled boxes, so a program's frames and bars meet across cells as
	# they would in a terminal. A wide character the emoji atlas holds
	# (Emoji) is a colour picture in its two cells. Printable ASCII, and
	# every other character the data face carries (Glyphs), is text in the
	# font; any other character is drawn as a box, so a glyph the font
	# lacks always shows.
	Colour : [DefaultFg, DefaultBg, Palette(U8), Rgb({ r : U8, g : U8, b : U8 })]

	Cell : { cp : U32, fg : Colour, bg : Colour, flags : U8 }

	Child : [Running, Exited(I32), Signaled(I32)]

	Grid : { cols : U64, rows : U64, cursor_x : U64, cursor_y : U64, cursor_shown : Bool, alternate : Bool, modes : Modes, child : Child, gen : U32, total : U64, top : U64, layout : List(U8), cells : List(Cell) }

	# The input modes the program has set, which change what the window
	# sends: bracketed paste (mode 2004) frames a paste, cursor keys
	# (DECCKM, mode 1) makes the arrows, Home and End send SS3 sequences,
	# mouse reporting asks for the wheel as mouse events, in SGR's form or
	# X10's, and alternate scroll asks for it as the up and down arrows on
	# the alternate screen.
	Modes : { bracketed : Bool, cursor_keys : Bool, mouse : Bool, sgr : Bool, alt_scroll : Bool }

	# the modes byte's bits (protocol.zig's Mode)
	bracketed_bit : U8
	bracketed_bit = 1

	cursor_keys_bit : U8
	cursor_keys_bit = 2

	mouse_bit : U8
	mouse_bit = 4

	sgr_bit : U8
	sgr_bit = 8

	alt_scroll_bit : U8
	alt_scroll_bit = 16

	modes_of : U8 -> Modes
	modes_of = |b| {
		on = |bit| b.bitwise_and(bit) != 0
		{ bracketed: on(bracketed_bit), cursor_keys: on(cursor_keys_bit), mouse: on(mouse_bit), sgr: on(sgr_bit), alt_scroll: on(alt_scroll_bit) }
	}

	# where the layout's bytes start in the header, and how many there are
	layout_at : U64
	layout_at = 28

	layout_len : U64
	layout_len = 47

	header_len : U64
	header_len = layout_at + layout_len

	cell_len : U64
	cell_len = 13

	# the flags' bits
	bold : U8
	bold = 1
	italic : U8
	italic = 2
	underline : U8
	underline = 4
	wide : U8
	wide = 8
	spacer : U8
	spacer = 16
	faint : U8
	faint = 32
	strike : U8
	strike = 64
	# the program followed the cell's character with U+FE0F, asking for its
	# emoji presentation (Emoji)
	emoji : U8
	emoji = 128

	flagged : Cell, U8 -> Bool
	flagged = |c, bit| c.flags.bitwise_and(bit) != 0

	# the screen before the helper has sent one
	empty : Grid
	empty = { cols: 0, rows: 0, cursor_x: 0, cursor_y: 0, cursor_shown: Bool.False, alternate: Bool.False, modes: modes_of(0), child: Running, gen: 0, total: 0, top: 0, layout: [], cells: [] }

	# the history row the live screen starts at
	live_top : Grid -> U64
	live_top = |g| if (g.total > g.rows) g.total - g.rows else 0

	# how many rows above the live screen the grid starts: 0 on the live
	# screen
	back : Grid -> U64
	back = |g| if (g.top < live_top(g)) live_top(g) - g.top else 0

	# whether rows have scrolled off the screen to scroll back to
	has_history : Grid -> Bool
	has_history = |g| g.total > g.rows

	byte : List(U8), U64 -> U8
	byte = |b, at| (List.get(b, at)) ?? 0

	u16_at : List(U8), U64 -> U64
	u16_at = |b, at| U8.to_u64(byte(b, at)) + 256 * U8.to_u64(byte(b, at + 1))

	u32_at : List(U8), U64 -> U32
	u32_at = |b, at| U8.to_u32(byte(b, at)) + 256 * U8.to_u32(byte(b, at + 1)) + 65536 * U8.to_u32(byte(b, at + 2)) + 16777216 * U8.to_u32(byte(b, at + 3))

	i32_at : List(U8), U64 -> I32
	i32_at = |b, at| U32.to_i32_wrap(u32_at(b, at))

	colour_at : List(U8), U64 -> Try(Colour, [Malformed])
	colour_at = |b, at|
		match byte(b, at) {
			0 => Ok(DefaultFg)
			1 => Ok(DefaultBg)
			2 => if (byte(b, at + 1) < 16) Ok(Palette(byte(b, at + 1))) else Err(Malformed)
			3 => Ok(Rgb({ r: byte(b, at + 1), g: byte(b, at + 2), b: byte(b, at + 3) }))
			_ => Err(Malformed)
		}

	# A grid's bytes read back. A grid shorter or longer than its header's
	# size says, or holding a colour or child state the protocol does not
	# name, is not drawn.
	decode : List(U8) -> Try(Grid, [Truncated, Malformed])
	decode = |b| {
		cols = u16_at(b, 0)
		rows = u16_at(b, 2)
		if List.len(b) < header_len or List.len(b) != header_len + cols * rows * cell_len {
			Err(Truncated)
		} else {
			code = i32_at(b, 16)
			child = match byte(b, 8) {
				0 => Ok(Running)
				1 => Ok(Exited(code))
				2 => Ok(Signaled(code))
				_ => Err(Malformed)
			}
			cells = List.map_try(
				List.chunks_of(List.drop_first(b, header_len), cell_len),
				|c| Ok({ cp: u32_at(c, 0), fg: colour_at(c, 4)?, bg: colour_at(c, 8)?, flags: byte(c, 12) }),
			)
			match (child, cells) {
				(Ok(ch), Ok(cs)) => Ok({ cols, rows, cursor_x: u16_at(b, 4), cursor_y: u16_at(b, 6), cursor_shown: byte(b, 10) == 1, alternate: byte(b, 9) == 1, modes: modes_of(byte(b, 11)), child: ch, gen: u32_at(b, 12), total: U32.to_u64(u32_at(b, 20)), top: U32.to_u64(u32_at(b, 24)), layout: List.sublist(b, { start: layout_at, len: layout_len }), cells: cs })
				_ => Err(Malformed)
			}
		}
	}

	# ── colour ─────────────────────────────────────────────────────────────
	ansi : U8 -> Color.Rgba
	ansi = |i| (List.get(Theme.term_ansi, U8.to_u64(i))) ?? Theme.term_text

	colour_of : Colour -> Color.Rgba
	colour_of = |c|
		match c {
			DefaultFg => Theme.term_text
			DefaultBg => Theme.term_ground
			Palette(i) => ansi(i)
			Rgb(v) => Color.rgb(v.r, v.g, v.b)
		}

	# the ink a cell's character is drawn in: text with no colour of its own
	# is the bright ink when bold and the faint ink when faint
	ink : Cell -> Color.Rgba
	ink = |c|
		match c.fg {
			DefaultFg => if (flagged(c, bold)) Theme.term_bold else if (flagged(c, faint)) Theme.term_faint else Theme.term_text
			other => colour_of(other)
		}

	# what a cell's background is drawn in: the panel shows through a cell
	# with no background of its own
	ground : Cell -> [Panel, Fill(Color.Rgba)]
	ground = |c|
		match c.bg {
			DefaultBg => Panel
			other => Fill(colour_of(other))
		}

	# ── what a character is drawn as ───────────────────────────────────────
	Weight : [No, Light, Heavy, Double]

	Arms : { l : Weight, r : Weight, u : Weight, d : Weight }

	Corner : [DownRight, DownLeft, UpLeft, UpRight]

	Glyph : [
		Blank,
		Ascii(U8),
		Lines(Arms),
		Dashes({ count : U64, heavy : Bool, vertical : Bool }),
		Arc(Corner),
		Diagonal({ rising : Bool, falling : Bool }),
		Blocks(List({ x0 : F32, y0 : F32, x1 : F32, y1 : F32 })),
		Shade(U8),
		Missing,
	]

	# The box-drawing block, U+2500 to U+257F, as each character's arms:
	# left, right, up and down, each none (.), light (l), heavy (h) or
	# double (d). The dashed lines, the arcs and the diagonals have no arms
	# and are read by glyph before this table.
	box_arms : List(Str)
	box_arms = [
		"ll..",
		"hh..",
		"..ll",
		"..hh",
		"....",
		"....",
		"....",
		"....",
		"....",
		"....",
		"....",
		"....",
		".l.l",
		".h.l",
		".l.h",
		".h.h",
		"l..l",
		"h..l",
		"l..h",
		"h..h",
		".ll.",
		".hl.",
		".lh.",
		".hh.",
		"l.l.",
		"h.l.",
		"l.h.",
		"h.h.",
		".lll",
		".hll",
		".lhl",
		".llh",
		".lhh",
		".hhl",
		".hlh",
		".hhh",
		"l.ll",
		"h.ll",
		"l.hl",
		"l.lh",
		"l.hh",
		"h.hl",
		"h.lh",
		"h.hh",
		"ll.l",
		"hl.l",
		"lh.l",
		"hh.l",
		"ll.h",
		"hl.h",
		"lh.h",
		"hh.h",
		"lll.",
		"hll.",
		"lhl.",
		"hhl.",
		"llh.",
		"hlh.",
		"lhh.",
		"hhh.",
		"llll",
		"hlll",
		"lhll",
		"hhll",
		"llhl",
		"lllh",
		"llhh",
		"hlhl",
		"lhhl",
		"hllh",
		"lhlh",
		"hhhl",
		"hhlh",
		"hlhh",
		"lhhh",
		"hhhh",
		"....",
		"....",
		"....",
		"....",
		"dd..",
		"..dd",
		".d.l",
		".l.d",
		".d.d",
		"d..l",
		"l..d",
		"d..d",
		".dl.",
		".ld.",
		".dd.",
		"d.l.",
		"l.d.",
		"d.d.",
		".dll",
		".ldd",
		".ddd",
		"d.ll",
		"l.dd",
		"d.dd",
		"dd.l",
		"ll.d",
		"dd.d",
		"ddl.",
		"lld.",
		"ddd.",
		"ddll",
		"lldd",
		"dddd",
		"....",
		"....",
		"....",
		"....",
		"....",
		"....",
		"....",
		"l...",
		"..l.",
		".l..",
		"...l",
		"h...",
		"..h.",
		".h..",
		"...h",
		"lh..",
		"..lh",
		"hl..",
		"..hl",
	]

	weight_of : U8 -> Weight
	weight_of = |c| if (c == 'l') Light else if (c == 'h') Heavy else if (c == 'd') Double else No

	arms_of : U32 -> Arms
	arms_of = |cp| {
		s = Str.to_utf8((List.get(box_arms, U32.to_u64(cp - 0x2500))) ?? "....")
		w = |i| weight_of((List.get(s, i)) ?? '.')
		{ l: w(0), r: w(1), u: w(2), d: w(3) }
	}

	# the dashed lines: triple (U+2504 to U+2507), quadruple (U+2508 to
	# U+250B) and double (U+254C to U+254F), each light then heavy,
	# horizontal then vertical
	dashes_of : U32 -> Try({ count : U64, heavy : Bool, vertical : Bool }, [NotDashed])
	dashes_of = |cp| {
		at = |base, count| Ok({ count, heavy: (cp - base) % 2 == 1, vertical: cp - base >= 2 })
		if (cp >= 0x2504 and cp <= 0x2507) at(0x2504, 3)
		else if (cp >= 0x2508 and cp <= 0x250B) at(0x2508, 4)
		else if (cp >= 0x254C and cp <= 0x254F) at(0x254C, 2)
		else Err(NotDashed)
	}

	eighth : F32 -> F32
	eighth = |n| n / 8.0

	box : F32, F32, F32, F32 -> { x0 : F32, y0 : F32, x1 : F32, y1 : F32 }
	box = |x0, y0, x1, y1| { x0, y0, x1, y1 }

	# the block elements, U+2580 to U+259F, as boxes in fractions of the cell
	blocks_of : U32 -> Glyph
	blocks_of = |cp| {
		n = cp - 0x2580
		ul = box(0.0, 0.0, 0.5, 0.5)
		ur = box(0.5, 0.0, 1.0, 0.5)
		ll = box(0.0, 0.5, 0.5, 1.0)
		lr = box(0.5, 0.5, 1.0, 1.0)
		if n == 0 {
			Blocks([box(0.0, 0.0, 1.0, 0.5)])
		} else if n <= 8 {
			Blocks([box(0.0, eighth(8.0 - U32.to_f32(n)), 1.0, 1.0)])
		} else if n <= 15 {
			Blocks([box(0.0, 0.0, eighth(16.0 - U32.to_f32(n)), 1.0)])
		} else if n == 16 {
			Blocks([box(0.5, 0.0, 1.0, 1.0)])
		} else if n <= 19 {
			Shade(U32.to_u8_wrap(n - 16))
		} else if n == 20 {
			Blocks([box(0.0, 0.0, 1.0, eighth(1.0))])
		} else if n == 21 {
			Blocks([box(eighth(7.0), 0.0, 1.0, 1.0)])
		} else {
			Blocks(
				(
					List.get(
						[[ll], [lr], [ul], [ul, ll, lr], [ul, lr], [ul, ur, ll], [ul, ur, lr], [ur], [ur, ll], [ur, ll, lr]],
						U32.to_u64(n - 22),
					)
				)
					?? [],
			)
		}
	}

	# What a code point is drawn as, after its stand-in (Glyphs.stand_in,
	# so ⎿ is drawn as └ and ✢ as +). A space, the empty cell and the
	# no-break space are blank; printable ASCII is text in the font. Any
	# other character is Missing from the shapes: the panel draws it as
	# text when the data face covers it (runs) and as the placeholder
	# otherwise.
	glyph : U32 -> Glyph
	glyph = |cp0| {
		cp = Glyphs.stand_in(cp0)
		if cp == 0 or cp == 0x20 or cp == 0xA0 {
			Blank
		} else if cp > 0x20 and cp < 0x7F {
			Ascii(U32.to_u8_wrap(cp))
		} else if cp >= 0x2500 and cp <= 0x257F {
			match dashes_of(cp) {
				Ok(d) => Dashes(d)
				Err(_) =>
					if (cp == 0x256D) Arc(DownRight)
					else if (cp == 0x256E) Arc(DownLeft)
					else if (cp == 0x256F) Arc(UpLeft)
					else if (cp == 0x2570) Arc(UpRight)
					else if (cp == 0x2571) Diagonal({ rising: Bool.True, falling: Bool.False })
					else if (cp == 0x2572) Diagonal({ rising: Bool.False, falling: Bool.True })
					else if (cp == 0x2573) Diagonal({ rising: Bool.True, falling: Bool.True })
					else Lines(arms_of(cp))
			}
		} else if cp >= 0x2580 and cp <= 0x259F {
			blocks_of(cp)
		} else {
			Missing
		}
	}

	# ── a glyph's pieces, in the window's units ─────────────────────────────
	# A piece is a filled box or a stroked path, and a tone: solid, the
	# placeholder's dim, or one of the three shades.
	Tone : [Solid, Dim, Light, Mid, Dark]

	Piece : { shape : [Fill(Labels.Rect), Path({ pts : List(Labels.Pt), w : F32 })], tone : Tone }

	solid : Labels.Rect -> Piece
	solid = |r| { shape: Fill(r), tone: Solid }

	thick : Weight -> F32
	thick = |w|
		match w {
			Heavy => Theme.term_heavy_w
			No => 0.0
			_ => Theme.term_light_w
		}

	present : Weight -> Bool
	present = |w| w != No

	# How far toward the centre, and past it, an arm's line runs: the
	# distance from the centre at which it starts, along the arm, negative
	# past the centre. A line meeting its opposite arm stops at the centre;
	# one meeting a double line across it reaches that line's far rail; one
	# meeting a single line across it covers half its width, so a corner
	# closes square.
	single_start : Weight, Weight, Weight -> F32
	single_start = |opposite, side_a, side_b| {
		g = Theme.term_double
		lw = Theme.term_light_w
		if (present(opposite)) 0.0
		else if (side_a == Double or side_b == Double) 0.0 - (g + lw / 2.0)
		else 0.0 - F32.max(thick(side_a), thick(side_b)) / 2.0
	}

	# One rail of a double arm. `side` is the arm across it on the rail's own
	# side, `other` the arm across it on the far side: a double side stops
	# the rail at that side's near rail, a single side at its middle, and
	# with nothing on its side the rail turns the corner toward a double or
	# single arm on the far side, or runs on to its opposite arm.
	rail_start : Weight, Weight -> F32
	rail_start = |side, other| {
		g = Theme.term_double
		lw = Theme.term_light_w
		if (side == Double) g - lw / 2.0
		else if (present(side)) 0.0 - thick(side) / 2.0
		else if (other == Double) 0.0 - (g + lw / 2.0)
		else if (present(other)) 0.0 - thick(other) / 2.0
		else 0.0
	}

	# a horizontal band from x0 to x1 centred on y, `t` thick
	hband : F32, F32, F32, F32 -> Labels.Rect
	hband = |x0, x1, y, t| { x: F32.min(x0, x1), y: y - t / 2.0, w: (x1 - x0).abs(), h: t }

	vband : F32, F32, F32, F32 -> Labels.Rect
	vband = |y0, y1, x, t| { x: x - t / 2.0, y: F32.min(y0, y1), w: t, h: (y1 - y0).abs() }

	# the bands of a cell's arms
	lines : Arms, Labels.Rect -> List(Labels.Rect)
	lines = |a, c| {
		cx = c.x + c.w / 2.0
		cy = c.y + c.h / 2.0
		g = Theme.term_double
		lw = Theme.term_light_w
		horiz = |wgt, opposite, edge, dir|
			if wgt == No {
				[]
			} else if wgt == Double {
				[
					hband(cx + dir * rail_start(a.u, a.d), edge, cy - g, lw),
					hband(cx + dir * rail_start(a.d, a.u), edge, cy + g, lw),
				]
			} else {
				[hband(cx + dir * single_start(opposite, a.u, a.d), edge, cy, thick(wgt))]
			}
		vert = |wgt, opposite, edge, dir|
			if wgt == No {
				[]
			} else if wgt == Double {
				[
					vband(cy + dir * rail_start(a.l, a.r), edge, cx - g, lw),
					vband(cy + dir * rail_start(a.r, a.l), edge, cx + g, lw),
				]
			} else {
				[vband(cy + dir * single_start(opposite, a.l, a.r), edge, cx, thick(wgt))]
			}
		List.join([horiz(a.l, a.r, c.x, -1.0), horiz(a.r, a.l, c.x + c.w, 1.0), vert(a.u, a.d, c.y, -1.0), vert(a.d, a.u, c.y + c.h, 1.0)])
	}

	# a quarter arc of radius r about (x, y), from angle a0 (radians, y
	# down) a quarter turn on, in eight steps
	quarter : F32, F32, F32, F32 -> List(Labels.Pt)
	quarter = |x, y, r, a0| List.map([0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0], |i| { x: x + r * F32.cos(a0 + 1.5707964 * i / 8.0), y: y + r * F32.sin(a0 + 1.5707964 * i / 8.0) })

	pieces : Glyph, Labels.Rect -> List(Piece)
	pieces = |gl, c| {
		cx = c.x + c.w / 2.0
		cy = c.y + c.h / 2.0
		lw = Theme.term_light_w
		path = |pts| { shape: Path({ pts, w: lw }), tone: Solid }
		pi = 3.1415927
		r = c.w / 2.0
		match gl {
			Lines(a) => List.map(lines(a, c), solid)
			Dashes(d) => {
				n = U64.to_f32(d.count)
				t = if (d.heavy) Theme.term_heavy_w else lw
				List.map(
					List.map_with_index(List.repeat(0.U8, d.count), |_, i| U64.to_f32(i)),
					|i|
						if d.vertical {
							seg = c.h / n
							solid(vband(c.y + i * seg + seg * 0.2, c.y + i * seg + seg * 0.8, cx, t))
						} else {
							seg = c.w / n
							solid(hband(c.x + i * seg + seg * 0.2, c.x + i * seg + seg * 0.8, cy, t))
						},
				)
			}
			Arc(DownRight) => [path(List.join([[{ x: cx, y: c.y + c.h }], quarter(cx + r, cy + r, r, pi), [{ x: c.x + c.w, y: cy }]]))]
			Arc(DownLeft) => [path(List.join([[{ x: c.x, y: cy }], quarter(cx - r, cy + r, r, 1.5 * pi), [{ x: cx, y: c.y + c.h }]]))]
			Arc(UpLeft) => [path(List.join([[{ x: cx, y: c.y }], quarter(cx - r, cy - r, r, 0.0), [{ x: c.x, y: cy }]]))]
			Arc(UpRight) => [path(List.join([[{ x: c.x + c.w, y: cy }], quarter(cx + r, cy - r, r, 0.5 * pi), [{ x: cx, y: c.y }]]))]
			Diagonal(dg) =>
				List.concat(
					if (dg.rising) [path([{ x: c.x, y: c.y + c.h }, { x: c.x + c.w, y: c.y }])] else [],
					if (dg.falling) [path([{ x: c.x, y: c.y }, { x: c.x + c.w, y: c.y + c.h }])] else [],
				)
			Blocks(bs) => List.map(bs, |b| solid({ x: c.x + b.x0 * c.w, y: c.y + b.y0 * c.h, w: (b.x1 - b.x0) * c.w, h: (b.y1 - b.y0) * c.h }))
			Shade(k) => [{ shape: Fill(c), tone: if (k == 1) Light else if (k == 2) Mid else Dark }]
			Missing => List.map(placeholder(c), |b| { shape: Fill(b), tone: Dim })
			_ => []
		}
	}

	# the box a glyph the font lacks is drawn as: an outline inset in its
	# cell, or in both cells of a wide character
	placeholder : Labels.Rect -> List(Labels.Rect)
	placeholder = |c| {
		i = Theme.term_inset
		lw = Theme.term_light_w
		b = { x: c.x + i, y: c.y + i, w: c.w - 2.0 * i, h: c.h - 2.0 * i }
		[
			{ x: b.x, y: b.y, w: b.w, h: lw },
			{ x: b.x, y: b.y + b.h - lw, w: b.w, h: lw },
			{ x: b.x, y: b.y + lw, w: lw, h: b.h - 2.0 * lw },
			{ x: b.x + b.w - lw, y: b.y + lw, w: lw, h: b.h - 2.0 * lw },
		]
	}

	# ── one row's text ─────────────────────────────────────────────────────
	# The text the window draws on a row, as runs of one ink and weight: the
	# printable ASCII and every character the data face carries (`covers`,
	# Glyphs.covers) in place, every other cell a space, so each character
	# stays in its column. A cell drawn as a picture (`pictured`, a colour
	# emoji) is a space too, whatever the face carries. A run of spaces
	# alone is no run. The character under a drawn cursor is drawn in the
	# panel colour, on the cursor.
	Run : { col : U64, text : Str, ink : Color.Rgba, bold : Bool }

	runs : Grid, U64, (U32 -> Bool), (Cell -> Bool) -> List(Run)
	runs = |g, y, covers, pictured| {
		row = List.take_first(List.drop_first(g.cells, y * g.cols), g.cols)
		on_cursor = |x| g.cursor_shown and g.cursor_y == y and g.cursor_x == x
		folded = List.fold(
			List.map_with_index(row, |c, x| { c, x }),
			{ out: [], cur: Err(NoRun) },
			|st, e| {
				c = e.c
				x = e.x
				ch = if pictured(c) {
					[' ']
				} else {
					match glyph(c.cp) {
						Ascii(b) => [b]
						Missing if covers(c.cp) => Glyphs.utf8(c.cp)
						_ => [' ']
					}
				}
				ink9 = if (on_cursor(x)) Theme.term_ground else ink(c)
				b9 = flagged(c, bold)
				match st.cur {
					Ok(r) if r.ink == ink9 and r.bold == b9 => { ..st, cur: Ok({ ..r, bytes: List.concat(r.bytes, ch) }) }
					Ok(r) => { out: List.append(st.out, r), cur: Ok({ col: x, bytes: ch, ink: ink9, bold: b9 }) }
					Err(_) => { ..st, cur: Ok({ col: x, bytes: ch, ink: ink9, bold: b9 }) }
				}
			},
		)
		all = match folded.cur {
			Ok(r) => List.append(folded.out, r)
			Err(_) => folded.out
		}
		List.keep_oks(
			all,
			|r| {
				text = Str.trim_end(Str.from_utf8_lossy(r.bytes))
				if (text == "") Err(Spaces) else Ok({ col: r.col, text, ink: r.ink, bold: r.bold })
			},
		)
	}
}

# a grid of one 2-column row: the header's fields and each cell's
# colours and flags read back as the helper wrote them
expect {
	keys = List.concat(Str.to_utf8("abcdefghijklmnopqrstuvwxzy"), List.repeat(0, 21))
	cell = |cp, fg, bg, flags| List.concat(List.concat(List.concat([U32.to_u8_wrap(cp), U32.to_u8_wrap(cp // 256), 0, 0], fg), bg), [flags])
	bytes = List.join([
		[2, 0, 1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 7, 0, 0, 0, 3, 0, 0, 0, 40, 0, 0, 0, 12, 0, 0, 0],
		keys,
		cell('A', [2, 1, 0, 0], [1, 0, 0, 0], 5),
		cell(0x2500, [3, 10, 20, 30], [0, 0, 0, 0], 0),
	])
	TermGrid.decode(bytes)
		== Ok({ cols: 2, rows: 1, cursor_x: 1, cursor_y: 0, cursor_shown: Bool.True, alternate: Bool.True, modes: { bracketed: Bool.True, cursor_keys: Bool.False, mouse: Bool.False, sgr: Bool.False, alt_scroll: Bool.False }, child: Exited(3), gen: 7, total: 40, top: 12, layout: keys, cells: [{ cp: 'A', fg: Palette(1), bg: DefaultBg, flags: 5 }, { cp: 0x2500, fg: Rgb({ r: 10, g: 20, b: 30 }), bg: DefaultFg, flags: 0 }] })
}

# a grid whose length is not what its header says, or that names a colour
# kind or child state the protocol lacks, is refused
expect {
	put = |l, i, v| List.map_with_index(l, |b, k| if (k == i) v else b)
	head = List.concat([1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], List.repeat(0, TermGrid.layout_len))
	cell = ['x', 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]
	TermGrid.decode(List.concat(head, cell)).is_ok()
		and TermGrid.decode(head) == Err(Truncated)
		and TermGrid.decode(List.concat(List.concat(head, cell), [0])) == Err(Truncated)
		and TermGrid.decode(List.concat(head, put(cell, 4, 9))) == Err(Malformed)
		and TermGrid.decode(List.concat(head, put(put(cell, 4, 2), 5, 16))) == Err(Malformed)
		and TermGrid.decode(List.concat(put(head, 8, 5), cell)) == Err(Malformed)
		and TermGrid.decode([]) == Err(Truncated)
}

# the sixteen ANSI colours are drawn in Theme's table, the defaults in its
# inks on the panel, and any other colour as sent
expect {
	c = |fg, flags| { cp: 'a', fg, bg: DefaultBg, flags }
	List.all(List.map_with_index(Theme.term_ansi, |t, i| { t, i }), |e| TermGrid.ink(c(Palette(U64.to_u8_wrap(e.i)), 0)) == e.t)
		and TermGrid.ink(c(DefaultFg, 0)) == Theme.term_text
		and TermGrid.ink(c(DefaultFg, TermGrid.bold)) == Theme.term_bold
		and TermGrid.ink(c(DefaultFg, TermGrid.faint)) == Theme.term_faint
		and TermGrid.ink(c(DefaultBg, 0)) == Theme.term_ground
		and TermGrid.ink(c(Rgb({ r: 1, g: 2, b: 3 }), 0)) == Color.rgb(1, 2, 3)
		and TermGrid.ink(c(Palette(4), TermGrid.bold)) == ((List.get(Theme.volume_ramp, 1)) ?? Theme.ink)
		and TermGrid.ground(c(DefaultFg, 0)) == Panel
		and TermGrid.ground({ ..c(DefaultFg, 0), bg: Palette(2) }) == Fill(Theme.sport_color("Rowing"))
		and TermGrid.ground({ ..c(DefaultFg, 0), bg: DefaultFg }) == Fill(Theme.term_text)
}

# printable ASCII is text and blanks are nothing; a box-drawing character
# is lines, a block element boxes; anything else the font lacks is the
# placeholder, never a silent gap
expect TermGrid.glyph('A') == Ascii('A') and TermGrid.glyph('~') == Ascii('~') and TermGrid.glyph(' ') == Blank and TermGrid.glyph(0) == Blank and TermGrid.glyph(0xA0) == Blank
expect List.all([0x4E2D, 0x2026, 0x2713, 0x276F, 0x1F600, 0x7F, 0x1B, 0x2603, 0xE9], |cp| TermGrid.glyph(cp) == Missing)
expect TermGrid.glyph(0x2500) == Lines({ l: Light, r: Light, u: No, d: No }) and TermGrid.glyph(0x2554) == Lines({ l: No, r: Double, u: No, d: Double })
expect TermGrid.glyph(0x253C) == Lines({ l: Light, r: Light, u: Light, d: Light }) and TermGrid.glyph(0x254B) == Lines({ l: Heavy, r: Heavy, u: Heavy, d: Heavy })
expect TermGrid.glyph(0x2545) == Lines({ l: Heavy, r: Light, u: Light, d: Heavy }) and TermGrid.glyph(0x2562) == Lines({ l: Light, r: No, u: Double, d: Double })
expect TermGrid.glyph(0x257F) == Lines({ l: No, r: No, u: Heavy, d: Light }) and TermGrid.glyph(0x2574) == Lines({ l: Light, r: No, u: No, d: No })
expect TermGrid.glyph(0x2504) == Dashes({ count: 3, heavy: Bool.False, vertical: Bool.False }) and TermGrid.glyph(0x250B) == Dashes({ count: 4, heavy: Bool.True, vertical: Bool.True })
expect TermGrid.glyph(0x256D) == Arc(DownRight) and TermGrid.glyph(0x2570) == Arc(UpRight) and TermGrid.glyph(0x2573) == Diagonal({ rising: Bool.True, falling: Bool.True })
expect TermGrid.glyph(0x2588) == Blocks([{ x0: 0.0, y0: 0.0, x1: 1.0, y1: 1.0 }]) and TermGrid.glyph(0x2584) == Blocks([{ x0: 0.0, y0: 0.5, x1: 1.0, y1: 1.0 }])
expect TermGrid.glyph(0x258F) == Blocks([{ x0: 0.0, y0: 0.0, x1: 0.125, y1: 1.0 }]) and TermGrid.glyph(0x2592) == Shade(2) and TermGrid.glyph(0x259F) == Blocks([{ x0: 0.5, y0: 0.0, x1: 1.0, y1: 0.5 }, { x0: 0.0, y0: 0.5, x1: 0.5, y1: 1.0 }, { x0: 0.5, y0: 0.5, x1: 1.0, y1: 1.0 }])

# every arm-drawn character in the block has an arm, so none draws as a
# blank cell
expect List.all(
	List.map_with_index(List.repeat(0.U8, 128), |_, i| U64.to_u32_wrap(0x2500 + i)),
	|cp| match TermGrid.glyph(cp) {
		Lines(a) => a != { l: No, r: No, u: No, d: No }
		_ => Bool.True
	},
)

# a light horizontal line runs the cell's width through its middle; a
# light corner's arms meet square; a double corner's rails turn the
# corner, the outer reaching past the centre and the inner stopping short
expect {
	c = { x: 0.0, y: 0.0, w: 8.0, h: 16.0 }
	lw = Theme.term_light_w
	g = Theme.term_double
	TermGrid.lines({ l: Light, r: Light, u: No, d: No }, c) == [{ x: 0.0, y: 8.0 - lw / 2.0, w: 4.0, h: lw }, { x: 4.0, y: 8.0 - lw / 2.0, w: 4.0, h: lw }]
		and TermGrid.lines({ l: No, r: Light, u: No, d: Light }, c) == [{ x: 4.0 - lw / 2.0, y: 8.0 - lw / 2.0, w: 4.0 + lw / 2.0, h: lw }, { x: 4.0 - lw / 2.0, y: 8.0 - lw / 2.0, w: lw, h: 8.0 + lw / 2.0 }]
		and TermGrid.lines({ l: No, r: Double, u: No, d: Double }, c) == [
			{ x: 4.0 - g - lw / 2.0, y: 8.0 - g - lw / 2.0, w: 4.0 + g + lw / 2.0, h: lw },
			{ x: 4.0 + g - lw / 2.0, y: 8.0 + g - lw / 2.0, w: 4.0 - g + lw / 2.0, h: lw },
			{ x: 4.0 - g - lw / 2.0, y: 8.0 - g - lw / 2.0, w: lw, h: 8.0 + g + lw / 2.0 },
			{ x: 4.0 + g - lw / 2.0, y: 8.0 + g - lw / 2.0, w: lw, h: 8.0 - g + lw / 2.0 },
		]
}

# the placeholder is an outline inset in its cell, dim, and a wide
# character's spans both cells
expect {
	c = { x: 10.0, y: 20.0, w: 8.0, h: 16.0 }
	ps = TermGrid.pieces(Missing, c)
	i = Theme.term_inset
	List.len(ps) == 4 and List.all(ps, |p| p.tone == Dim)
		and List.all(
			ps,
			|p| match p.shape {
				Fill(b) => b.x >= 10.0 + i and b.y >= 20.0 + i and b.x + b.w <= 18.0 - i + 0.001 and b.y + b.h <= 36.0 - i + 0.001
				_ => Bool.False
			},
		)
		and List.any(
			TermGrid.pieces(Missing, { ..c, w: 16.0 }),
			|p| match p.shape {
				Fill(b) => (b.x + b.w - (26.0 - i)).abs() < 0.001
				_ => Bool.False
			},
		)
}

# a row's text keeps every character in its column: a character the font
# lacks leaves a space, runs break where the ink or the weight changes,
# trailing spaces go, and the character under the cursor is drawn in the
# panel colour
expect {
	plain = |cp| { cp, fg: DefaultFg, bg: DefaultBg, flags: 0 }
	red = |cp| { cp, fg: Palette(1), bg: DefaultBg, flags: 0 }
	g = { ..TermGrid.empty, cols: 8, rows: 1, cells: [plain('a'), plain(0x4E2D), plain('b'), red('c'), red('d'), { ..plain('e'), flags: TermGrid.bold }, plain(' '), plain(0)] }
	TermGrid.runs(g, 0, |_| Bool.False, |_| Bool.False) == [{ col: 0, text: "a b", ink: Theme.term_text, bold: Bool.False }, { col: 3, text: "cd", ink: Theme.alarm_c, bold: Bool.False }, { col: 5, text: "e", ink: Theme.term_bold, bold: Bool.True }]
		and TermGrid.runs({ ..g, cursor_shown: Bool.True, cursor_x: 4 }, 0, |_| Bool.False, |_| Bool.False) == [{ col: 0, text: "a b", ink: Theme.term_text, bold: Bool.False }, { col: 3, text: "c", ink: Theme.alarm_c, bold: Bool.False }, { col: 4, text: "d", ink: Theme.term_ground, bold: Bool.False }, { col: 5, text: "e", ink: Theme.term_bold, bold: Bool.True }]
}

# with no character past ASCII covered, every run's text is printable
# ASCII, whatever the row holds
expect {
	cells = List.map([0x41, 0x2500, 0x4E2D, 0x1B, 0x7F, 0xE9, 0x7E, 0x2588], |cp| { cp, fg: DefaultFg, bg: DefaultBg, flags: 0 })
	rs = TermGrid.runs({ ..TermGrid.empty, cols: 8, rows: 1, cells }, 0, |_| Bool.False, |_| Bool.False)
	List.all(rs, |r| List.all(Str.to_utf8(r.text), |b| b >= 0x20 and b < 0x7F)) and List.map(rs, |r| r.text) == ["A     ~"]
}

# the modes byte: bracketed paste, cursor keys, mouse reporting, its SGR
# form and alternate scroll, from the lowest bit up, carried in the
# header's twelfth byte
expect {
	none = { bracketed: Bool.False, cursor_keys: Bool.False, mouse: Bool.False, sgr: Bool.False, alt_scroll: Bool.False }
	TermGrid.modes_of(0) == none and TermGrid.modes_of(1) == { ..none, bracketed: Bool.True } and TermGrid.modes_of(2) == { ..none, cursor_keys: Bool.True }
		and TermGrid.modes_of(4) == { ..none, mouse: Bool.True } and TermGrid.modes_of(8) == { ..none, sgr: Bool.True } and TermGrid.modes_of(16) == { ..none, alt_scroll: Bool.True }
		and TermGrid.modes_of(31) == { bracketed: Bool.True, cursor_keys: Bool.True, mouse: Bool.True, sgr: Bool.True, alt_scroll: Bool.True }
}
expect {
	head = List.concat([1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], List.repeat(0, TermGrid.layout_len))
	match TermGrid.decode(List.concat(head, ['x', 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0])) {
		Ok(g) => g.modes == { ..TermGrid.modes_of(0), cursor_keys: Bool.True }
		Err(_) => Bool.False
	}
}

# the live screen is the history's last rows; a grid that starts above it
# is that many rows back, and a screen whose rows have never scrolled off
# has no history
expect {
	g = { ..TermGrid.empty, rows: 8, total: 50, top: 42 }
	TermGrid.live_top(g) == 42 and TermGrid.back(g) == 0 and TermGrid.back({ ..g, top: 30 }) == 12 and TermGrid.has_history(g)
		and !(TermGrid.has_history({ ..g, total: 8, top: 0 })) and TermGrid.live_top({ ..g, total: 3 }) == 0 and TermGrid.back({ ..g, total: 3, top: 0 }) == 0
}

# a character the data face covers is drawn as itself in its column, and
# one it does not cover leaves a space
expect {
	cells = List.map([0xE9, 0x2713, 0x4E2D, 'a', 0x2014], |cp| { cp, fg: DefaultFg, bg: DefaultBg, flags: 0 })
	covers = |cp| cp == 0xE9 or cp == 0x2713 or cp == 0x2014
	List.map(TermGrid.runs({ ..TermGrid.empty, cols: 5, rows: 1, cells }, 0, covers, |_| Bool.False), |r| r.text) == ["é✓ a—"]
}

# a character the face lacks is drawn as its stand-in: ⎿ as the corner └,
# ✢ as +
expect TermGrid.glyph(0x23BF) == Lines({ l: No, r: Light, u: Light, d: No }) and TermGrid.glyph(0x2722) == Ascii('+') and TermGrid.glyph(0x2514) == TermGrid.glyph(0x23BF)
