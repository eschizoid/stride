import EmojiSet

Emoji :: [].{
	# ── colour emoji in the coach panel (pure) ─────────────────────────────
	# The coach panel draws a character the atlas holds a picture of
	# (img/emoji.png, its table in EmojiSet) as that picture, in the cells
	# the terminal gave it, when the character is wide, when the program
	# followed it with U+FE0F, which asks for its emoji presentation, or
	# when the data face draws it neither itself nor through a stand-in
	# (Glyphs.stand_in). Every other character draws as it did: text in the
	# data face, lines and boxes, or the hollow box. So ❤️ and ⏱️ are
	# pictures while a bare ❤ and ⏱, which Claude Code prints as marks,
	# keep their stand-ins, and ✔, © and the digits stay text.
	#
	# A wide character fills its two cells and a narrow one its one cell,
	# so nothing after it moves. The atlas holds each picture at three
	# sizes, and a picture is drawn from the smallest that is no smaller
	# than the square it fills on the screen, so no copy is shrunk to half
	# its size or less, and the square's edges sit on device pixels, so a
	# picture is never smeared across one.
	#
	# The grid carries one code point per cell, the first of what the
	# program printed there, and a flag for a U+FE0F among the rest. A
	# sequence of several (a skin tone after a hand, a family joined by
	# U+200D, a flag's two regional indicators) draws as the picture of
	# each cell's first code point in the cells the terminal gave it, or as
	# whatever else that code point draws as when the atlas has no picture
	# of it.

	# the picture's index among EmojiSet.code_points, or Absent when the
	# atlas holds no picture of the code point
	index : U32 -> Try(U64, [Absent])
	index = |cp| search(cp, 0, List.len(EmojiSet.code_points))

	search : U32, U64, U64 -> Try(U64, [Absent])
	search = |cp, lo, hi|
		if lo >= hi {
			Err(Absent)
		} else {
			mid = lo + (hi - lo) // 2
			at = (List.get(EmojiSet.code_points, mid)) ?? 0
			if (at == cp) Ok(mid) else if (at < cp) search(cp, mid + 1, hi) else search(cp, lo, mid)
		}

	# whether the atlas holds a picture of the code point; a code point below
	# the table's first, every ASCII one among them, is told without a search
	holds : U32 -> Bool
	holds = |cp| cp >= (List.first(EmojiSet.code_points) ?? 0x110000) and index(cp).is_ok()

	# Whether a code point is an emoji or a part of one: one the atlas holds a
	# picture of, any in the pictograph blocks, whose newest have none yet,
	# and the parts that join or colour others (the zero-width joiner,
	# U+FE0F, the keycap, and the tags that spell a region's flag). The
	# blocks hold the skin tones and the letters flags are spelled with.
	emblem : U32 -> Bool
	emblem = |cp| (cp >= 0x1F000 and cp <= 0x1FAFF) or cp == 0x200D or cp == 0xFE0F or cp == 0x20E3 or (cp >= 0xE0020 and cp <= 0xE007F) or holds(cp)

	# Whether a cell's character is drawn as its picture: the atlas holds
	# one, and the character is wide, was followed by U+FE0F (`selected`),
	# or is one the data face does not draw (`carried` false).
	pictured : { cp : U32, wide : Bool, selected : Bool, carried : Bool } -> Bool
	pictured = |c| (c.wide or c.selected or !(c.carried)) and holds(c.cp)

	# The tile of picture `i` in the atlas's pixels, for a picture drawn
	# `px` device pixels square: the smallest copy no smaller than that, or
	# the big copy past its size. Each tile has a transparent pixel on every
	# side, which the rectangle leaves out.
	tile : U64, F32 -> { x : F32, y : F32, w : F32, h : F32 }
	tile = |i, px| {
		level = if px <= U64.to_f32(EmojiSet.tiny) {
			{ side: EmojiSet.tiny, cols: EmojiSet.tiny_cols, top: EmojiSet.tiny_top }
		} else if px <= U64.to_f32(EmojiSet.small) {
			{ side: EmojiSet.small, cols: EmojiSet.small_cols, top: EmojiSet.small_top }
		} else {
			{ side: EmojiSet.big, cols: EmojiSet.big_cols, top: 0 }
		}
		pitch = level.side + 2
		{ x: U64.to_f32((i % level.cols) * pitch + 1), y: U64.to_f32(level.top + (i // level.cols) * pitch + 1), w: U64.to_f32(level.side), h: U64.to_f32(level.side) }
	}

	# The square a picture fills in the box of its cells, `k` device pixels
	# to a logical unit: the largest square of whole device pixels inside
	# the box, centred in it, so the picture is as wide as the box or as
	# tall, whichever is less, never stretched and never past the box. A
	# box of one cell is taller than it is wide, so its picture is as wide
	# as the cell and centred on the line, where the text's middle is.
	square : { x : F32, y : F32, w : F32, h : F32 }, F32 -> { x : F32, y : F32, w : F32, h : F32 }
	square = |b, k| {
		x0 = up(b.x * k)
		y0 = up(b.y * k)
		x1 = down((b.x + b.w) * k)
		y1 = down((b.y + b.h) * k)
		side = F32.max(0.0, F32.min(x1 - x0, y1 - y0))
		sx = x0 + down((x1 - x0 - side) / 2.0)
		sy = y0 + down((y1 - y0 - side) / 2.0)
		{ x: sx / k, y: sy / k, w: side / k, h: side / k }
	}

	# the whole numbers at or below and at or above a number, as F32: the
	# device pixel edges either side of it
	down : F32 -> F32
	down = |v| {
		t = I64.to_f32(F32.round_to_i64_try(v) ?? 0)
		if (t > v) t - 1.0 else t
	}

	up : F32 -> F32
	up = |v| {
		t = down(v)
		if (t < v) t + 1.0 else t
	}
}

# the table is in code point order with no code point twice, so a search
# finds each where it sits; a code point between two, or past either end,
# is absent
expect {
	cps = EmojiSet.code_points
	ordered = List.all(List.map_with_index(List.drop_first(cps, 1), |c, i| { c, before: (List.get(cps, i)) ?? 0 }), |e| e.before < e.c)
	ordered
		and List.all(List.map_with_index(cps, |c, i| { c, i }), |e| Emoji.index(e.c) == Ok(e.i))
		and Emoji.index(0) == Err(Absent)
		and Emoji.index(0x10FFFF) == Err(Absent)
}

# The status line Claude Code can draw has a picture of each of its emoji,
# and so do the one-cell emoji a coach writes; a digit, a letter, a
# box-drawing character and a code point of the private-use area have
# none, so they keep drawing as text or shapes.
expect List.all([0x1F4C1, 0x1F9E0, 0x26A1, 0x1F522, 0x1F4CA, 0x1F4B0], Emoji.holds)
expect List.all([0x2764, 0x2600, 0x26F0, 0x23F1, 0x1F3CB], Emoji.holds)
expect List.all(['1', '#', 'a', 0x2500, 0xE50A, 0xFE0F, 0x200D, 0x20E3], |cp| !(Emoji.holds(cp)))

# A wide emoji is a picture whatever the face carries; a narrow character
# is a picture when U+FE0F followed it or the face does not draw it, and
# text when the face draws it bare; a character the atlas lacks is never
# a picture.
expect {
	p = |cp, wide, selected, carried| Emoji.pictured({ cp, wide, selected, carried })
	p(0x26A1, Bool.True, Bool.False, Bool.True)
		and p(0x2764, Bool.False, Bool.True, Bool.True)
		and !(p(0x2764, Bool.False, Bool.False, Bool.True))
		and p(0x2600, Bool.False, Bool.False, Bool.False)
		and !(p(0x2714, Bool.False, Bool.False, Bool.True))
		and !(p(0x4E2D, Bool.True, Bool.True, Bool.False))
}

# the atlas's three levels hold every picture, each no wider than the
# atlas, each below the one before, and every tile inside the atlas
expect {
	n = List.len(EmojiSet.code_points)
	rows = |cols| (n + cols - 1) // cols
	big_h = rows(EmojiSet.big_cols) * (EmojiSet.big + 2)
	small_h = rows(EmojiSet.small_cols) * (EmojiSet.small + 2)
	EmojiSet.big_cols * (EmojiSet.big + 2) == EmojiSet.width
		and EmojiSet.small_cols * (EmojiSet.small + 2) <= EmojiSet.width
		and EmojiSet.tiny_cols * (EmojiSet.tiny + 2) <= EmojiSet.width
		and EmojiSet.small_top == big_h
		and EmojiSet.tiny_top == big_h + small_h
		and EmojiSet.tiny_top + rows(EmojiSet.tiny_cols) * (EmojiSet.tiny + 2) == EmojiSet.height
		and List.all(
			List.join_map([0, n - 1], |i| [Emoji.tile(i, 48.0), Emoji.tile(i, 24.0), Emoji.tile(i, 12.0)]),
			|t| t.x >= 1.0 and t.y >= 1.0 and t.x + t.w + 1.0 <= U64.to_f32(EmojiSet.width) and t.y + t.h + 1.0 <= U64.to_f32(EmojiSet.height),
		)
}

# a picture up to 12 device pixels square is drawn from the tiny copy, up
# to 24 from the small one and past that from the big one, so a copy is
# never shrunk to half its size or less
expect {
	tiny = Emoji.tile(0, 12.0)
	small = Emoji.tile(0, 12.5)
	big = Emoji.tile(0, 24.5)
	tiny.w == 12.0 and tiny.y == U64.to_f32(EmojiSet.tiny_top + 1)
		and small.w == 24.0 and small.y == U64.to_f32(EmojiSet.small_top + 1) and Emoji.tile(0, 24.0).w == 24.0
		and big.w == 48.0 and big.y == 1.0
		and Emoji.tile(EmojiSet.big_cols, 48.0) == { x: 1.0, y: 51.0, w: 48.0, h: 48.0 }
		and Emoji.tile(1, 14.0) == { x: 27.0, y: U64.to_f32(EmojiSet.small_top + 1), w: 24.0, h: 24.0 }
		and Emoji.tile(1, 7.0) == { x: 15.0, y: U64.to_f32(EmojiSet.tiny_top + 1), w: 12.0, h: 12.0 }
}

# Two cells of the panel, 7.2 by 17 each, hold a square as wide as both,
# and one cell a square as wide as it, at every scale, on 1x and 2x
# screens: its edges on device pixels, inside the box, centred in its
# height, and never stretched.
expect {
	fits = |b, k| {
		s = Emoji.square(b, k)
		whole = |v| (v * k - Emoji.down(v * k + 0.0001)).abs() < 0.001
		s.w == s.h and s.w > 0.0 and s.x >= b.x - 0.0001 and s.y >= b.y - 0.0001
			and s.x + s.w <= b.x + b.w + 0.0001 and s.y + s.h <= b.y + b.h + 0.0001
			and whole(s.x) and whole(s.y) and whole(s.w)
			and b.w - s.w < 2.0 / k
			and (s.y - b.y - (b.y + b.h - s.y - s.h)).abs() < 2.0 / k + 0.0001
	}
	boxes = [{ x: 40.0, y: 56.0, w: 14.4, h: 17.0 }, { x: 47.2, y: 73.0, w: 14.4, h: 17.0 }, { x: 0.0, y: 0.0, w: 14.4, h: 17.0 }, { x: 47.2, y: 73.0, w: 7.2, h: 17.0 }, { x: 0.0, y: 0.0, w: 7.2, h: 17.0 }]
	List.all(boxes, |b| List.all([1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 3.5, 4.0], |k| fits(b, k)))
}

# the device pixel edges either side of a number
expect Emoji.down(2.5) == 2.0 and Emoji.down(2.0) == 2.0 and Emoji.down(-0.5) == -1.0 and Emoji.up(2.5) == 3.0 and Emoji.up(3.0) == 3.0 and Emoji.up(0.2) == 1.0
