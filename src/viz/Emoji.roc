import EmojiSet

Emoji :: [].{
	# ── colour emoji in the coach panel (pure) ─────────────────────────────
	# The coach panel draws a wide character the atlas holds a picture of
	# (img/emoji.png, its table in EmojiSet) as that picture, in the two
	# cells the terminal gave it; every other character draws as it did,
	# as text in the data face, as lines and boxes, or as the hollow box.
	# The atlas holds each picture at two sizes, and a picture is drawn from
	# the smallest that is no smaller than the square it fills on the
	# screen, so no copy is shrunk by more than half, and the square's edges
	# sit on device pixels, so a picture is never smeared across one.
	#
	# The grid carries one code point per cell, the first of what the
	# program printed there. A sequence of several (a skin tone after a
	# hand, a family joined by U+200D, a flag's two regional indicators, a
	# character and U+FE0F) draws as the picture of that first code point
	# in the cells the terminal gave it, or as whatever else that code
	# point draws as when the atlas has no picture of it.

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

	# whether the atlas holds a picture of the code point
	holds : U32 -> Bool
	holds = |cp| index(cp).is_ok()

	# The tile of picture `i` in the atlas's pixels, for a picture drawn
	# `px` device pixels square: the small copy up to its own size, the big
	# copy past it. Each tile has a transparent pixel on every side, which
	# the rectangle leaves out.
	tile : U64, F32 -> { x : F32, y : F32, w : F32, h : F32 }
	tile = |i, px| {
		small = px <= U64.to_f32(EmojiSet.small)
		side = if (small) EmojiSet.small else EmojiSet.big
		cols = if (small) EmojiSet.small_cols else EmojiSet.big_cols
		top = if (small) EmojiSet.small_top else 0
		pitch = side + 2
		{ x: U64.to_f32((i % cols) * pitch + 1), y: U64.to_f32(top + (i // cols) * pitch + 1), w: U64.to_f32(side), h: U64.to_f32(side) }
	}

	# The square a picture fills in the box of its cells, `k` device pixels
	# to a logical unit: the largest square of whole device pixels inside
	# the box, centred in it, so the picture is as wide as the box or as
	# tall, whichever is less, never stretched and never past the box.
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

# The status line Claude Code can draw has a picture of each of its emoji;
# a digit, a letter, a box-drawing character and a code point of the
# private-use area have none, so they keep drawing as text or shapes.
expect List.all([0x1F4C1, 0x1F9E0, 0x26A1, 0x1F522, 0x1F4CA, 0x1F4B0], Emoji.holds)
expect List.all(['1', '#', 'a', 0x2500, 0xE50A, 0xFE0F, 0x200D, 0x20E3], |cp| !(Emoji.holds(cp)))

# the atlas's two levels hold every picture, each level as wide as the
# atlas, the small one below the big one, and every tile inside the atlas
expect {
	n = List.len(EmojiSet.code_points)
	rows = |cols| (n + cols - 1) // cols
	big_h = rows(EmojiSet.big_cols) * (EmojiSet.big + 2)
	EmojiSet.big_cols * (EmojiSet.big + 2) == EmojiSet.width
		and EmojiSet.small_cols * (EmojiSet.small + 2) == EmojiSet.width
		and EmojiSet.small_top == big_h
		and big_h + rows(EmojiSet.small_cols) * (EmojiSet.small + 2) == EmojiSet.height
		and List.all(
			[Emoji.tile(n - 1, 48.0), Emoji.tile(n - 1, 24.0), Emoji.tile(0, 48.0), Emoji.tile(0, 24.0)],
			|t| t.x >= 1.0 and t.y >= 1.0 and t.x + t.w + 1.0 <= U64.to_f32(EmojiSet.width) and t.y + t.h + 1.0 <= U64.to_f32(EmojiSet.height),
		)
}

# a picture up to 24 device pixels square is drawn from the small copy and
# a larger one from the big copy, so a copy is never shrunk by half or more
expect {
	small = Emoji.tile(0, 24.0)
	big = Emoji.tile(0, 24.5)
	small.w == 24.0 and small.y >= U64.to_f32(EmojiSet.small_top) and big.w == 48.0 and big.y == 1.0
		and Emoji.tile(EmojiSet.big_cols, 48.0) == { x: 1.0, y: 51.0, w: 48.0, h: 48.0 }
		and Emoji.tile(1, 14.0) == { x: 27.0, y: U64.to_f32(EmojiSet.small_top + 1), w: 24.0, h: 24.0 }
}

# Two cells of the panel, 7.2 by 17 each, hold a square as wide as both
# at every scale, on 1x and 2x screens: its edges on device pixels, inside
# the box, centred in its height, and never stretched.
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
	boxes = [{ x: 40.0, y: 56.0, w: 14.4, h: 17.0 }, { x: 47.2, y: 73.0, w: 14.4, h: 17.0 }, { x: 0.0, y: 0.0, w: 14.4, h: 17.0 }]
	List.all(boxes, |b| List.all([1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 3.5, 4.0], |k| fits(b, k)))
}

# the device pixel edges either side of a number
expect Emoji.down(2.5) == 2.0 and Emoji.down(2.0) == 2.0 and Emoji.down(-0.5) == -1.0 and Emoji.up(2.5) == 3.0 and Emoji.up(3.0) == 3.0 and Emoji.up(0.2) == 1.0
