import rr.Color
import rr.Draw
import Labels
import Marks
import Scene
import Theme

Scroll :: [].{
	# A list taller than its room scrolls a whole row at a time. Its state is
	# one offset, the index of the first row drawn, kept between 0 and the
	# last offset at which the list's final row still shows, so a scroll can
	# never run past either end. Rows may differ in height: `last_offset`
	# reads them from the end, and `shown` counts how many fit from an offset.

	# the offset after `delta` rows (negative scrolls up), clamped to [0, last]
	step : U64, I64, U64 -> U64
	step = |off, delta, last| {
		moved = (U64.to_i64_try(off) ?? 0) + delta
		if (moved <= 0) 0 else (I64.to_u64_try(moved) ?? 0).min(last)
	}

	# the largest offset that still ends on the final row: the first row from
	# which every remaining row fits in `room`; 0 when the whole list fits
	last_offset : List(F32), F32 -> U64
	last_offset = |heights, room| {
		n = List.len(heights)
		walk = List.fold_rev(heights, { used: 0.0, first: n, open: Bool.True }, |h, acc|
			if (acc.open and acc.used + h <= room) { used: acc.used + h, first: acc.first - 1, open: Bool.True } else { ..acc, open: Bool.False })
		if (walk.first >= n) (if (n == 0) 0 else n - 1) else walk.first
	}

	# The blocks a list shows when some blocks head a card: every whole one
	# that fits from the offset, and never a heading as the last shown, its
	# card then left to the count; with only that heading in room, none.
	shown_headed : List(F32), U64, F32, List(Bool) -> U64
	shown_headed = |heights, off, room, heads| {
		n = shown(heights, off, room)
		if (n == 0) 0 else if ((List.get(heads, off + n - 1)) ?? Bool.False) n - 1 else n
	}

	# which blocks head a card: the first of a run of one group, in a group
	# `headed` names, with a block of the same group under it
	heads_of : List(U64), (U64 -> Bool) -> List(Bool)
	heads_of = |groups, headed| {
		at = |i| List.get(groups, i)
		List.map_with_index(
			groups,
			|g, i| {
				first = if (i == 0) Bool.True else at(i - 1) != Ok(g)
				headed(g) and first and at(i + 1) == Ok(g)
			},
		)
	}

	# the offset that keeps row `i` in view: the one asked while it shows
	# the row, else the nearest that does, so a list follows its selection
	follow : List(F32), U64, F32, U64 -> U64
	follow = |heights, off, room, i|
		if i < off {
			i
		} else {
			(
				List.fold(
					List.repeat({}, i - off + 1),
					{ o: off, done: Bool.False },
					|acc, _k|
						if (acc.done or i < acc.o + shown(heights, acc.o, room)) { ..acc, done: Bool.True } else { o: acc.o + 1, done: Bool.False },
				)
			).o
		}

	# how many rows starting at `off` fit in `room`, at least one when any remain
	shown : List(F32), U64, F32 -> U64
	shown = |heights, off, room| {
		rest = List.drop_first(heights, off)
		fit = List.fold(rest, { used: 0.0, n: 0, open: Bool.True }, |acc, h|
			if (acc.open and acc.used + h <= room) { used: acc.used + h, n: acc.n + 1, open: Bool.True } else { ..acc, open: Bool.False })
		if (fit.n == 0 and !(List.is_empty(rest))) 1 else fit.n
	}

	# the edge hints: rows hidden above the first shown and below the last
	hidden : U64, U64, U64 -> { above : U64, below : U64 }
	hidden = |off, n_shown, total| { above: off.min(total), below: total - (off + n_shown).min(total) }

	# the thumb of a scrollbar `track` tall: its top and height, in the
	# proportion of the rows shown, never shorter than 12
	thumb : F32, U64, U64, U64 -> { y : F32, h : F32 }
	thumb = |track, off, n_shown, total|
		if (total == 0) { y: 0.0, h: track } else {
			h = (track * U64.to_f32(n_shown) / U64.to_f32(total)).max(12.0).min(track)
			y = (track - h) * (if (total <= n_shown) 0.0 else U64.to_f32(off) / U64.to_f32(total - n_shown))
			{ y, h }
		}

	# the scrollbar on the list's right edge: a track and its thumb, both
	# Marks' scrollbar; nothing at all when the list fits
	draw! : Draw.Frame, { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, U64, U64 => {}
	draw! = |frame, at, off, n_shown, total| Marks.draw!(frame, shapes(at, off, n_shown, total))

	shapes : { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, U64, U64 -> List(Marks.Shape)
	shapes = |at, off, n_shown, total| {
		h = hidden(off, n_shown, total)
		if h.above == 0 and h.below == 0 {
			[]
		} else {
			track = at.bottom - at.top
			t = thumb(track, off, n_shown, total)
			Marks.scrollbar({ x: at.x, y: at.top, w: Theme.scroll_w, h: track }, t.y, t.h)
		}
	}

	# ── the scrolling card ───────────────────────────────────────────────
	# A list that scrolls stands inside its card, and the card runs its
	# column's full height. The scrollbar is Theme.scroll_w wide, bar_in in
	# from the card's right edge, from the list's first row to its last. The
	# counts of rows hidden, "N more below" and "N more above", are
	# more_size, faint, at the card's inside left, each on a line of its own
	# the list reserves (more_room): "N more below" more_gap under the last
	# whole row, "N more above" more_gap above the first row shown, only
	# while the list is scrolled.
	bar_in : F32
	bar_in = 6

	more_size : F32
	more_size = 11

	more_gap : F32
	more_gap = 8

	# the room a count's line takes from the list
	more_room : F32
	more_room = more_size + more_gap

	# the scrollbar's and the counts' places for a list from `top` to
	# `bottom` in `card`
	card_at : Labels.Rect, F32, F32 -> { x : F32, top : F32, bottom : F32, hint_x : F32 }
	card_at = |card, top, bottom| { x: card.x + card.w - bar_in - Theme.scroll_w, top, bottom, hint_x: card.x + Theme.card_pad }

	# a count's words
	more_text : U64, Str -> Str
	more_text = |n, word| "${U64.to_str(n)} more ${word}"

	# the two counts, each where it is not zero
	more_lines : Scene.Measure, { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	more_lines = |measure, at, above, below, region| more_lines_said(measure, at, above, if (below > 0) more_text(below, "below") else "", region)

	# The count above, and the line below in the words given: the count, or
	# the words a list writes in its place, "today's row continues, 3 more
	# below - scroll down"; a line with no words is not written.
	more_lines_said : Scene.Measure, { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, Str, Labels.Rect -> List(Labels.Label(Scene.Item))
	more_lines_said = |measure, at, above, below, region| {
		line = |said, y| if (said != "") [Scene.fixed(measure, Scene.data(said, more_size, Theme.ink_faint), { x: at.hint_x, y, align: Left }, region)] else []
		List.concat(line(if (above > 0) more_text(above, "above") else "", at.top - more_gap - more_size), line(below, at.bottom + more_gap))
	}

	# the `N more above` / `N more below` counts at the list's top and bottom
	# edges, as fixed text in the region given (more_line)
	hints : Scene.Measure, { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, U64, U64, Labels.Rect -> List(Labels.Label(Scene.Item))
	hints = |measure, at, off, n_shown, total, region| {
		h = hidden(off, n_shown, total)
		more_lines(measure, at, h.above, h.below, region)
	}

	# the two counts where a list runs through several cards: the count above
	# written in the card it stands in at the list's top, the count below in
	# the one at its foot
	hints_in : Scene.Measure, { x : F32, top : F32, bottom : F32, hint_x : F32 }, U64, U64, U64, Labels.Rect, Labels.Rect -> List(Labels.Label(Scene.Item))
	hints_in = |measure, at, off, n_shown, total, top_card, foot_card| {
		h = hidden(off, n_shown, total)
		List.concat(more_lines(measure, at, h.above, 0, top_card), more_lines(measure, at, 0, h.below, foot_card))
	}

	# ── the pixel offset, for a list whose rows differ in height ───────────
	# The lifts list's rows are near one height, so a row a notch reads as a
	# steady glide; a list of tall wrapped rows stepped a row a notch jumps.
	# Such a list keeps its offset in pixels instead and takes the lifts
	# list's feel: each of a frame's wheel rows (Notch.rows, as every list
	# reads them) moves it `Theme.scroll_step` pixels, a lift row's height,
	# and an up or down key to the next or the previous row's top. The
	# offset stays in [0, px_last]: how far the content outruns its room.
	# The list draws every row its room shows, the rows its edges cut
	# clipped there (clipped!).

	# a row-walking list's step this frame (the data table's days): the
	# frame's wheel rows first, then the up and down arrows; negative walks
	# up, toward the list's top
	table_rows : I64, Bool, Bool -> I64
	table_rows = |notches, up, down| if (notches != 0) notches else if (up) (-1) else if (down) 1 else 0

	# the content's total height
	px_total : List(F32) -> F32
	px_total = |heights| List.fold(heights, 0.0, |acc, h| acc + h)

	# the furthest offset: how far the content outruns its room, 0 when it fits
	px_last : List(F32), F32 -> F32
	px_last = |heights, room| (px_total(heights) - room).max(0.0)

	px_clamp : F32, F32 -> F32
	px_clamp = |x, hi| x.max(0.0).min(hi.max(0.0))

	# every row's top within the content
	tops : List(F32) -> List(F32)
	tops = |heights| (List.fold(heights, { y: 0.0, out: [] }, |acc, h| { y: acc.y + h, out: List.append(acc.out, acc.y) })).out

	# The offset after one frame's input: `notches` wheel notches (positive
	# down) of `Theme.scroll_step` pixels each, or `rows` key steps landing on
	# the first row top past the offset or the last one before it, clamped. A
	# top further off than the room shows is walked to a room at a time, less
	# one wheel step, so no line of a row taller than the room is skipped.
	px_step : F32, { notches : I64, rows : I64 }, List(F32), F32 -> F32
	px_step = |pos, i, heights, room| {
		hi = px_last(heights, room)
		ts = tops(heights)
		page = (room - Theme.scroll_step).max(Theme.scroll_step)
		toward = |t| if (t - pos > room) pos + page else if (pos - t > room) pos - page else t
		next =
			if i.rows > 0 {
				toward((List.find_first(ts, |t| t > pos + 0.5)) ?? hi)
			} else if i.rows < 0 {
				toward(List.fold(ts, 0.0, |acc, t| if (t < pos - 0.5) t else acc))
			} else {
				pos + I64.to_f32(i.notches) * Theme.scroll_step
			}
		px_clamp(next, hi)
	}

	# the offset of a row's top, clamped, as a fixture asks for it
	px_at_row : List(F32), U64, F32 -> F32
	px_at_row = |heights, i, room| px_clamp((List.get(tops(heights), i)) ?? 0.0, px_last(heights, room))

	# The rows an offset shows in `room`: the first that reaches into the
	# room, how many reach into it, and `shift`, the first's top relative to
	# the room's top (0 or negative: a row cut at the top edge starts above
	# it). Rows cut at either edge count as shown; the drawing clips them.
	Window : { first : U64, n : U64, shift : F32 }

	window : List(F32), F32, F32 -> Window
	window = |heights, pos, room| {
		walk = List.fold(
			heights,
			{ y: 0.0, i: 0, first: 0, n: 0, shift: 0.0, seen: Bool.False },
			|acc, h| {
				inside = acc.y + h > pos + 0.01 and acc.y < pos + room - 0.01
				next = { ..acc, y: acc.y + h, i: acc.i + 1 }
				if inside and !(acc.seen) {
					{ ..next, first: acc.i, n: 1, shift: acc.y - pos, seen: Bool.True }
				} else if inside {
					{ ..next, n: acc.n + 1 }
				} else {
					next
				}
			},
		)
		{ first: walk.first, n: walk.n, shift: walk.shift }
	}

	# whether a row `top` below the room's top and `h` tall shows whole:
	# neither edge cuts it
	is_whole : F32, F32, F32 -> Bool
	is_whole = |top, h, room| top >= -0.5 and top + h <= room + 0.5

	# the row under a point `y` pixels below the room's top, at the offset
	# drawn now
	row_at : List(F32), F32, F32, F32 -> Try(U64, [Outside])
	row_at = |heights, pos, room, y|
		if y < 0.0 or y >= room {
			Err(Outside)
		} else {
			at = pos + y
			(List.find_first_index(List.map2(tops(heights), heights, |t, h| { t, h }), |r| at >= r.t and at < r.t + r.h)).map_err(|_| Outside)
		}

	# the edge hints at an offset: rows wholly hidden above and below
	px_hidden : List(F32), F32, F32 -> { above : U64, below : U64 }
	px_hidden = |heights, pos, room| {
		w = window(heights, pos, room)
		n = List.len(heights)
		{ above: w.first, below: n - (w.first + w.n).min(n) }
	}

	# the thumb of a scrollbar `room` tall at an offset: its top and height
	# in the proportion of the room to the content, never shorter than 12
	px_thumb : List(F32), F32, F32 -> { y : F32, h : F32 }
	px_thumb = |heights, pos, room| {
		t = px_total(heights)
		hi = px_last(heights, room)
		if t <= 0.0 or hi <= 0.0 {
			{ y: 0.0, h: room }
		} else {
			h = (room * room / t).max(12.0).min(room)
			{ y: (room - h) * px_clamp(pos, hi) / hi, h }
		}
	}

	px_shapes : { x : F32, top : F32, bottom : F32, hint_x : F32 }, List(F32), F32 -> List(Marks.Shape)
	px_shapes = |at, heights, pos| {
		room = at.bottom - at.top
		if px_last(heights, room) <= 0.0 {
			[]
		} else {
			t = px_thumb(heights, pos, room)
			Marks.scrollbar({ x: at.x, y: at.top, w: Theme.scroll_w, h: room }, t.y, t.h)
		}
	}

	px_hints : Scene.Measure, { x : F32, top : F32, bottom : F32, hint_x : F32 }, List(F32), F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	px_hints = |measure, at, heights, pos, region| {
		h = px_hidden(heights, pos, at.bottom - at.top)
		more_lines(measure, at, h.above, h.below, region)
	}

	# Draws `body` clipped to `r`, a rectangle in the views' logical units,
	# on the screen where the views are drawn (clip_px), so a row the list's
	# edge cuts never draws over the header or the footer.
	clipped! : Draw.Frame, Labels.Rect, F32, F32, (Draw.Frame => {}) => {}
	clipped! = |frame, r, scale, shift, body| {
		match frame.with_scissor!(clip_px(r, scale, shift), |f| Ok(body(f))) {
			Ok(_) => {}
			Err(_) => {}
		}
	}

	# A rectangle in the views' logical units in the screen's pixels: the
	# views' camera scales them by the UI scale and moves them down by a
	# stacked title row's shift (Ui.Model.shift), and a scissor is measured
	# on the screen, so the clip moves down with them.
	clip_px : Labels.Rect, F32, F32 -> Marks.Clip
	clip_px = |r, scale, shift| { x: r.x * scale, y: (r.y + shift) * scale, width: r.w * scale, height: r.h * scale }
}

# a step never leaves [0, last]
expect Scroll.step(0, -3, 10) == 0 and Scroll.step(9, 3, 10) == 10 and Scroll.step(4, 1, 10) == 5 and Scroll.step(4, -1, 10) == 3
# equal rows: 20 rows of 26 in room for 7 end on offset 13; a list that fits never scrolls
expect Scroll.last_offset(List.repeat(26.0, 20), 182.0) == 13 and Scroll.last_offset(List.repeat(26.0, 5), 182.0) == 0
# uneven rows count from the end: the last two (30 + 40) fit in 75, the third does not
expect Scroll.last_offset([50.0, 20.0, 30.0, 40.0], 75.0) == 2
# rows shown from an offset, and at least one when a row is taller than the room
expect Scroll.shown(List.repeat(26.0, 20), 0, 182.0) == 7 and Scroll.shown(List.repeat(26.0, 20), 15, 182.0) == 5 and Scroll.shown([300.0], 0, 182.0) == 1
# the hints count what is cut at each edge, and vanish when all rows show
expect Scroll.hidden(3, 7, 20) == { above: 3, below: 10 } and Scroll.hidden(0, 5, 5) == { above: 0, below: 0 }
# the thumb sits at the top at offset 0 and at the bottom at the last offset
expect {
	top = Scroll.thumb(140.0, 0, 7, 20)
	bot = Scroll.thumb(140.0, 13, 7, 20)
	top.y == 0.0 and top.h == 49.0 and bot.y == 91.0
}

eq : F32, F32 -> Bool
eq = |a, b| (a - b).abs() < 0.01

rows20 : List(F32)
rows20 = List.repeat(26.0, 20)

# the data table walks every row a frame's wheel brings, the wheel ahead of
# the arrows, and several notches in one frame walk as many rows
expect Scroll.table_rows(3, Bool.True, Bool.False) == 3 and Scroll.table_rows(-4, Bool.False, Bool.True) == -4

# a notch moves a pixel list one lift row's height, and never past either
# end: 20 rows of 26 in a room of 182 run 338 past it
expect {
	d = Scroll.px_step(0.0, { notches: 1, rows: 0 }, rows20, 182.0)
	u = Scroll.px_step(0.0, { notches: -1, rows: 0 }, rows20, 182.0)
	far = Scroll.px_step(330.0, { notches: 1, rows: 0 }, rows20, 182.0)
	eq(d, Theme.scroll_step) and eq(u, 0.0) and eq(far, 338.0) and eq(Scroll.px_last(List.repeat(26.0, 5), 182.0), 0.0)
}

# a notch over tall wrapped rows moves the same few pixels, not a whole row
expect eq(Scroll.px_step(0.0, { notches: 1, rows: 0 }, [120.0, 90.0, 140.0, 60.0], 200.0), Theme.scroll_step)

# the arrow keys alone show every line of a row taller than the room, down
# to its foot and back up, no step leaving a gap between what two show
expect {
	hs = [40.0, 400.0, 40.0]
	room = 120.0
	walk = |from, rows| List.fold(List.repeat({}, 12), [from], |acc, _| List.append(acc, Scroll.px_step((List.last(acc)) ?? 0.0, { notches: 0, rows }, hs, room)))
	near = |xs| List.all(List.map2(List.drop_last(xs, 1), List.drop_first(xs, 1), |a, b| (a - b).abs() < room), |ok| ok)
	down = walk(0.0, 1)
	up = walk(Scroll.px_last(hs, room), -1)
	near(down) and near(up) and eq((List.last(down)) ?? 0.0, Scroll.px_last(hs, room)) and eq((List.last(up)) ?? 9.0, 0.0)
}

# a key step lands on the next or the previous row's top, never past the end
expect {
	hs = [50.0, 20.0, 30.0, 40.0]
	d1 = Scroll.px_step(0.0, { notches: 0, rows: 1 }, hs, 75.0)
	d2 = Scroll.px_step(d1, { notches: 0, rows: 1 }, hs, 75.0)
	d3 = Scroll.px_step(d2, { notches: 0, rows: 1 }, hs, 75.0)
	u1 = Scroll.px_step(d3, { notches: 0, rows: -1 }, hs, 75.0)
	eq(d1, 50.0) and eq(d2, 65.0) and eq(d3, 65.0) and eq(u1, 50.0)
}

# the window: at offset 13 of rows of 26, row 0 is cut at the top by 13 and
# rows 0 to 7 reach into a room of 182, row 7 cut at the bottom
expect {
	w = Scroll.window(rows20, 13.0, 182.0)
	w.first == 0 and w.n == 8 and eq(w.shift, -13.0) and !(Scroll.is_whole(w.shift, 26.0, 182.0)) and Scroll.is_whole(w.shift + 26.0, 26.0, 182.0)
}

# the hints count rows wholly hidden, and vanish when every row shows
expect Scroll.px_hidden(rows20, 78.0, 182.0) == { above: 3, below: 10 } and Scroll.px_hidden(List.repeat(26.0, 5), 0.0, 182.0) == { above: 0, below: 0 }

# a click lands on the row drawn under the pointer at the offset drawn
expect Scroll.row_at(rows20, 39.0, 182.0, 10.0) == Ok(1) and Scroll.row_at(rows20, 0.0, 182.0, 200.0) == Err(Outside)

# the thumb sits at the top at offset 0 and at the bottom at the last offset
expect {
	top = Scroll.px_thumb(rows20, 0.0, 182.0)
	bot = Scroll.px_thumb(rows20, 338.0, 182.0)
	eq(top.y, 0.0) and eq(top.h, 182.0 * 182.0 / 520.0) and eq(bot.y, 182.0 - top.h)
}

# the data table walks a row a notch, or a row an arrow, the wheel first
expect Scroll.table_rows(-1, Bool.False, Bool.True) == -1 and Scroll.table_rows(0, Bool.True, Bool.False) == -1 and Scroll.table_rows(0, Bool.False, Bool.True) == 1 and Scroll.table_rows(0, Bool.False, Bool.False) == 0

# counts of no hidden row write nothing
expect List.is_empty(Scroll.more_lines(|t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)), Scroll.card_at({ x: 0.0, y: 0.0, w: 200.0, h: 300.0 }, 20.0, 280.0), 0, 0, { x: 0.0, y: 0.0, w: 200.0, h: 300.0 }))

# a heading is never the last block shown, and a heading alone shows none
expect {
	heads = Scroll.heads_of([0, 0, 0, 1, 1, 2], |g| g != 2)
	heads == [Bool.True, Bool.False, Bool.False, Bool.True, Bool.False, Bool.False]
		and Scroll.shown_headed([30, 40, 40, 30, 40, 40], 0, 120, heads) == 3
		and Scroll.shown_headed([30, 40, 40, 30, 40, 40], 0, 140, heads) == 3
		and Scroll.shown_headed([30, 40, 40, 30, 40, 40], 3, 35, heads) == 0
		and Scroll.shown_headed([30, 40, 40, 30, 40, 40], 3, 80, heads) == 2
}

# a list follows its selection: a row above the offset brings it up, a
# row below what shows brings it down until it shows, one in view keeps it
expect Scroll.follow([30, 30, 30, 30, 30], 3, 70, 1) == 1
	and Scroll.follow([30, 30, 30, 30, 30], 0, 70, 1) == 0
	and Scroll.follow([30, 30, 30, 30, 30], 0, 70, 4) == 3
