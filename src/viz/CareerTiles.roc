import Db
import Labels
import Theme

CareerTiles :: [].{
	# ── the career page's four readings' tiles ───────────────────────────
	# Their words and their geometry, as functions of the width and whether
	# the tiles stand on one line; the page decides that (Career.steps).
	# A moving time held in tenths of an hour (career_totals' seconds over
	# 360, rounded), as a card says it while `shown` counts up to `total`:
	# hours to the tenth from an hour, whole hours rounded from ten, minutes
	# under an hour, six to the tenth, so a sport trained for less than an
	# hour never reads as no time at all and 1.7 hours never as 1. A total
	# that rounds to zero tenths is under three minutes.
	time_text : I64, I64 -> Str
	time_text = |shown, total|
		if (total == 0) "under 3 min"
		else if (shown >= 100) Db.num_unit((shown + 5) // 10, "h")
		else if (shown >= 10) "${I64.to_str(shown // 10)}.${I64.to_str(shown % 10)} h"
		else "${I64.to_str(shown * 6)} min"

	# A distance already in the athlete's unit, as a card says it: whole
	# from one unit, tenths under it, and under a tenth said so rather than
	# rounded to nothing.
	dist_text : F64, Str -> Str
	dist_text = |v, unit| {
		tenths = (v * 10.0).round_to_i64_try().ok_or(0)
		if (tenths >= 10) Db.num_unit(v.round_to_i64_try().ok_or(0), unit)
		else if (tenths > 0) "0.${I64.to_str(tenths)} ${unit}"
		else "under 0.1 ${unit}"
	}

	# a card's caption: the quantity and the sport it counts when the two fit
	# the card's width, the quantity alone when the sport's name is too long
	# for it (the heading above the cards names the sport either way)
	card_caption : Str, Str, F32, (Str -> F32) -> Str
	card_caption = |quantity, word, room, width| {
		full = "${quantity} - ${word}"
		if (word == "") quantity else if (width(full) <= room) full else quantity
	}

	# A sport that records no distance shows its average session in the
	# distance's place, never a bare dash: its moving time, held in tenths of
	# an hour, over its sessions, in whole minutes under two hours, else in
	# hours rounded to the nearest tenth.
	average_text : I64, I64 -> Str
	average_text = |h10, sessions|
		if sessions <= 0 {
			"-"
		} else {
			mins = (h10 * 6 + sessions // 2) // sessions
			tenths = (mins + 3) // 6
			if (mins < 120) "${I64.to_str(mins)} min" else "${I64.to_str(tenths // 10)}.${I64.to_str(tenths % 10)} h"
		}

	# the KPI tiles' row: four tiles of equal width across the content's two
	# edges, card_gap apart, as every view's tiles stand; each value and
	# caption card_pad inside its tile
	card_gap : F32
	card_gap = Theme.card_gap

	card_w_at : F32 -> F32
	card_w_at = |win_w| (win_w - Theme.edge_l - Theme.edge_r - 3.0 * card_gap) / 4.0

	card_top : F32
	card_top = Theme.body_top

	# a tile's height: its value over its caption, or the two on one line
	# (`line`, the last step a short window takes)
	card_h_of : Bool -> F32
	card_h_of = |line| if (line) 2.0 * Theme.card_pad + value_size else 2.0 * Theme.card_pad + value_size + 6.0 + caption_size

	# a reading's value and its caption
	value_size : F32
	value_size = 22.0

	caption_size : F32
	caption_size = 11.0

	# on one line: the room between the value and its caption, and how far
	# the caption's top stands above the value's foot less its own size, so
	# the two baselines meet (a baseline falls about four fifths down a line)
	tile_space : F32
	tile_space = 8.0

	tile_drop : F32
	tile_drop = 0.2 * (value_size - caption_size)

	# the sizes a value takes on one line, largest first, where the value
	# and its caption must share a narrow tile
	line_sizes : List(F32)
	line_sizes = [value_size, 18.0, 15.0]

	# A Narrow view (Theme.width) keeps the first two readings, moving time
	# and distance, in a row of two (Theme.tile_cell); a wider one all four
	shown_cards : F32 -> U64
	shown_cards = |win_w| if (Theme.narrow(win_w)) 2 else 4

	card_box_at : F32, Bool, I64 -> Labels.Rect
	card_box_at = |win_w, line, i|
		if Theme.narrow(win_w) {
			c = Theme.tile_cell(win_w, 2, I64.to_u64_wrap(i), card_gap)
			{ x: c.x, y: card_top, w: c.w, h: card_h_of(line) }
		} else {
			w = card_w_at(win_w)
			{ x: Theme.edge_l + I64.to_f32(i) * (w + card_gap), y: card_top, w, h: card_h_of(line) }
		}

	tiles_bottom_of : Bool -> F32
	tiles_bottom_of = |line| card_top + card_h_of(line)

	# ── the character sheet's chips ──────────────────────────────────────
	# Their geometry, ending on x1 (Career.sheet_end): level and tier with
	# the XP bar, and the streak beside them; the page shows each only with
	# hours on record and a streak running (Career.sheet).
	level_box : F32 -> Labels.Rect
	level_box = |x1| { x: x1 - level_w, y: 62.0, w: level_w, h: 26.0 }

	# the level chip holds "level 2 - 52 h trained" and its XP bar at its right
	level_w : F32
	level_w = 250.0

	streak_box : F32 -> Labels.Rect
	streak_box = |x1| { x: x1 - level_w - 10.0 - streak_w, y: 62.0, w: streak_w, h: 26.0 }

	# the streak chip holds its flame and "22 weeks in a row"
	streak_w : F32
	streak_w = 150.0

	# the streak said in words
	streak_text : I64 -> Str
	streak_text = |weeks| if (weeks == 1) "1 week in a row" else "${I64.to_str(weeks)} weeks in a row"

	# where the streak text starts, right of the flame; the draw site and the
	# expect that keeps the flame clear of the text both read it
	streak_text_x : F32 -> F32
	streak_text_x = |x1| streak_box(x1).x + 26.0

	# the flame's square at the chip's left, ending before streak_text_x
	flame_box : F32 -> Labels.Rect
	flame_box = |x1| {
		sb = streak_box(x1)
		{ x: sb.x + 5.0, y: sb.y + 4.0, w: 18.0, h: 18.0 }
	}
}

# a card's moving time reads in minutes under an hour, in tenths of an hour
# under ten, and in whole hours rounded from ten, never rounded down; its
# distance in tenths under one unit, never as a zero
expect CareerTiles.time_text(7, 7) == "42 min" and CareerTiles.time_text(10, 10) == "1.0 h" and CareerTiles.time_text(17, 17) == "1.7 h" and CareerTiles.time_text(99, 99) == "9.9 h" and CareerTiles.time_text(155, 155) == "16 h" and CareerTiles.time_text(154, 154) == "15 h" and CareerTiles.time_text(47300, 47300) == "4,730 h" and CareerTiles.time_text(0, 0) == "under 3 min"
expect CareerTiles.dist_text(8.04, "km") == "8 km" and CareerTiles.dist_text(0.42, "km") == "0.4 km" and CareerTiles.dist_text(0.97, "mi") == "1 mi" and CareerTiles.dist_text(0.03, "km") == "under 0.1 km"

# a card's caption names the sport when both fit the card and the quantity
# alone when the name is too long
expect {
	w = |t| U64.to_f32(Str.count_utf8_bytes(t)) * 5.0
	CareerTiles.card_caption("sessions", "running", 180.0, w) == "sessions - running"
		and CareerTiles.card_caption("months trained", "high intensity interval training", 180.0, w) == "months trained"
		and CareerTiles.card_caption("sessions", "", 180.0, w) == "sessions"
}

# an average session reads in whole minutes under two hours, else in hours
# to the tenth, and a dash with no session
expect CareerTiles.average_text(80, 10) == "48 min" and CareerTiles.average_text(179, 6) == "3.0 h" and CareerTiles.average_text(0, 0) == "-" and CareerTiles.average_text(300, 10) == "3.0 h"

# the flame sits wholly inside the streak chip and ends before the streak
# text starts
expect {
	sb = CareerTiles.streak_box(1400.0)
	fb = CareerTiles.flame_box(1400.0)
	fb.x >= sb.x
		and fb.y >= sb.y
		and fb.y + fb.h <= sb.y + sb.h
		and fb.x + fb.w <= CareerTiles.streak_text_x(1400.0)
}
