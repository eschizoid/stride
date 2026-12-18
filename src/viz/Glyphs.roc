import rr.Text
import Theme
import "../../assets/fonts/JetBrainsMono-Regular.ttf" as mono_ttf : List(U8)
import "../../assets/fonts/Quicksand-Medium.ttf" as prose_ttf : List(U8)

Glyphs :: [].{
	# ── the characters past ASCII the window draws (pure) ──────────────────
	# roc-ray bakes a font's atlas with the 95 printable ASCII characters
	# and, when its loading call names them in `glyphs`, up to
	# `Draw.max_font_glyphs` more. The window loads each face with ASCII
	# alone and draws every other character it carries through pages:
	# copies of a face whose character map sends the 94 visible ASCII
	# characters, `!` to `~`, to 94 other glyphs of the same face. A page is
	# the face's own bytes with a character map table appended and the
	# table directory pointed at it, so its glyphs, advances and outlines
	# are the face's. A string is drawn as runs: ASCII in the face itself,
	# and each other character the window loads as its slot's ASCII
	# character in the page that holds it, the runs placed one after
	# another by the measure that lays the string out.
	#
	# `wanted` is what the window loads: Latin-1 and Latin Extended-A
	# (accented names, µ, °, ±, ×), General Punctuation (dashes, quotes, the
	# ellipsis, bullets), the euro and a few letterlike signs, arrows, the
	# mathematical signs a coach writes, and the technical, geometric and
	# dingbat symbols Claude Code and Codex draw, each one JetBrains Mono
	# carries, which an expect holds against the shipped file. Box drawing
	# and block elements are not among them: the coach panel draws those as
	# shapes, so they meet their neighbours (TermGrid.glyph). Quicksand, the
	# prose face, carries fewer of them, and one it lacks is drawn from the
	# data face's page, so every character in `wanted` draws in either face.
	# A character outside `wanted` that the coaches print is drawn as the
	# closest character the window draws (stand_ins); any other draws as
	# the face draws one it lacks.

	# the visible ASCII characters a page's slots are, `!` to `~`; the space
	# is never drawn, only advanced over
	first_slot : U32
	first_slot = 0x21

	slots : U64
	slots = 94

	# the code points the window loads pages for
	wanted : List(U32)
	wanted = List.join([
		span(0xA1, 0xAC),
		span(0xAE, 0x17F),
		[0x2010, 0x2013, 0x2014, 0x2016, 0x2018, 0x2019, 0x201A, 0x201C, 0x201D, 0x201E, 0x2020, 0x2021, 0x2022, 0x2024, 0x2026, 0x2030, 0x2032, 0x2033, 0x2039, 0x203A, 0x203C],
		[0x20AC, 0x2116, 0x2122],
		span(0x2190, 0x2199),
		[0x21A9, 0x21AA, 0x21E5, 0x21E7],
		[0x2212, 0x2219, 0x221A, 0x221E, 0x2234, 0x2235, 0x2237, 0x2248, 0x2260, 0x2261, 0x2264, 0x2265, 0x22EE],
		[0x2303, 0x2318, 0x2325, 0x232B, 0x23CE, 0x23FB, 0x23FC, 0x23FD, 0x23FE],
		[0x25A0, 0x25A1, 0x25AA, 0x25AB, 0x25B2, 0x25B3, 0x25B6, 0x25B7, 0x25B8, 0x25BA, 0x25BC, 0x25BD, 0x25BE, 0x25C0, 0x25C1, 0x25C4, 0x25C6, 0x25C7, 0x25C8, 0x25C9, 0x25CB, 0x25CC, 0x25CE, 0x25CF, 0x25D4, 0x25E6, 0x25EF],
		[0x26A0, 0x26A1, 0x2713, 0x2715, 0x2717, 0x2736, 0x276E, 0x276F, 0x2794, 0x279C],
	])

	span : U32, U32 -> List(U32)
	span = |from, to| List.map_with_index(List.repeat(0.U8, U32.to_u64(to - from) + 1), |_, i| from + U64.to_u32_wrap(i))

	# ── what the coaches print that the face lacks ─────────────────────────
	# Each symbol Claude Code, Codex and Antigravity print that JetBrains
	# Mono does not carry, and the character drawn in its place: the closest
	# one the window draws, by shape first and meaning second. Only the
	# drawing changes: the terminal, its scrollback and copied text keep the
	# program's own character. A pick whose reason is not its likeness:
	#
	# - ✻ ✳ ✽ ✢, Claude Code's spinner frames, become * * * +, so the
	#   spinner still turns through distinct marks beside its native ✶.
	# - The braille dot spinners (⠋ ⠙ ⠹ ... and Codex's one-dot ⠁ ⠂ ⠄ ...)
	#   have no glyph in the face: a one-dot frame is ·, and the multi-dot
	#   frames alternate • and ● in the order the programs show them, so
	#   no two frames in a row are the same and the spinner still moves.
	# - ↻ becomes ↪ and ⌕ ○: the face has no circle arrow and no
	#   magnifier, and a curved arrow and a ring keep their outlines.
	# - ⑂, a branch, becomes ⌥, the one branching line the face carries.
	# - ⏱, ◷ and ◐ become ◔, the face's one partly filled circle.
	# - ☑ and ☒ become ■ and ☐ becomes □, so a ticked box still differs from an
	#   empty one.
	# - ☁ and ❤, which only label a state, become ○ and ●.
	stand_ins : List({ from : U32, to : U32 })
	stand_ins = [
		{ from: 0x2011, to: 0x2010 },
		{ from: 0x203B, to: '*' },
		{ from: 0x2139, to: 'i' },
		{ from: 0x21AF, to: 0x2193 },
		{ from: 0x21B3, to: 0x2192 },
		{ from: 0x21B5, to: 0x23CE },
		{ from: 0x21BB, to: 0x21AA },
		{ from: 0x2315, to: 0x25CB },
		{ from: 0x23BF, to: 0x2514 },
		{ from: 0x23F1, to: 0x25D4 },
		{ from: 0x23F5, to: 0x25B8 },
		{ from: 0x23F8, to: 0x2016 },
		{ from: 0x23FA, to: 0x25CF },
		{ from: 0x2442, to: 0x2325 },
		{ from: 0x24D8, to: 'i' },
		{ from: 0x25D0, to: 0x25D4 },
		{ from: 0x25F7, to: 0x25D4 },
		{ from: 0x25FB, to: 0x25A1 },
		{ from: 0x25FC, to: 0x25A0 },
		{ from: 0x2601, to: 0x25CB },
		{ from: 0x2610, to: 0x25A1 },
		{ from: 0x2611, to: 0x25A0 },
		{ from: 0x2612, to: 0x25A0 },
		{ from: 0x2714, to: 0x2713 },
		{ from: 0x2718, to: 0x2717 },
		{ from: 0x2722, to: '+' },
		{ from: 0x2726, to: 0x25C6 },
		{ from: 0x2727, to: 0x25C7 },
		{ from: 0x2728, to: 0x2736 },
		{ from: 0x2733, to: '*' },
		{ from: 0x273B, to: '*' },
		{ from: 0x273D, to: '*' },
		{ from: 0x2764, to: 0x25CF },
		{ from: 0x29C9, to: 0x25A1 },
		{ from: 0x2801, to: 0xB7 },
		{ from: 0x2802, to: 0xB7 },
		{ from: 0x2804, to: 0xB7 },
		{ from: 0x2808, to: 0xB7 },
		{ from: 0x2810, to: 0xB7 },
		{ from: 0x2820, to: 0xB7 },
		{ from: 0x2840, to: 0xB7 },
		{ from: 0x2880, to: 0xB7 },
		{ from: 0x280B, to: 0x2022 },
		{ from: 0x2819, to: 0x25CF },
		{ from: 0x2839, to: 0x2022 },
		{ from: 0x2838, to: 0x25CF },
		{ from: 0x283C, to: 0x2022 },
		{ from: 0x2834, to: 0x25CF },
		{ from: 0x2826, to: 0x2022 },
		{ from: 0x2827, to: 0x25CF },
		{ from: 0x2807, to: 0x2022 },
		{ from: 0x280F, to: 0x25CF },
		{ from: 0x283F, to: 0x25CF },
	]

	# the character drawn for a code point: its stand-in, or itself
	stand_in : U32 -> U32
	stand_in = |cp|
		if cp < 0x2000 {
			cp
		} else {
			match List.find_first(stand_ins, |s| s.from == cp) {
				Ok(s) => s.to
				Err(_) => cp
			}
		}

	# The non-ASCII characters the coaches print in their interfaces:
	# Claude Code 2.1.332's symbol and spinner constants and the `figures`
	# table it bundles, read from the installed program; Codex 0.177.4's
	# terminal interface (codex-rs/tui/src at tag rust-v0.177.4, outside
	# its tests and its TeX renderer, emoji and CJK aside); and the glyphs
	# Antigravity's CLI documentation shows it printing (▇ ⚠ ─ and the
	# arrows).
	coach_symbols : List(U32)
	coach_symbols = List.join([
		[0xB7, 0xBB, 0xD7, 0x2011, 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x2039, 0x203A, 0x203B],
		[0x2139, 0x2190, 0x2191, 0x2192, 0x2193, 0x21AA, 0x21AF, 0x21B3, 0x21B5, 0x21BB, 0x21E5, 0x21E7],
		[0x2212, 0x2219, 0x2234, 0x2235, 0x2237, 0x2260, 0x22EE, 0x2303, 0x2315, 0x2318, 0x2325, 0x23BF, 0x23CE, 0x23F1, 0x23F5, 0x23F8, 0x23FA, 0x2442, 0x24D8],
		[0x2500, 0x2502, 0x2503, 0x2506, 0x250A, 0x250C, 0x2510, 0x2514, 0x2518, 0x251C, 0x2524, 0x252C, 0x2534, 0x253C, 0x256D, 0x256E, 0x256F, 0x2570, 0x2571],
		[0x2581, 0x2582, 0x2583, 0x2584, 0x2585, 0x2586, 0x2587, 0x2588, 0x258C, 0x258E, 0x2591],
		[0x25A0, 0x25A1, 0x25AA, 0x25B2, 0x25B6, 0x25B8, 0x25BE, 0x25C0, 0x25C6, 0x25C7, 0x25C8, 0x25C9, 0x25CB, 0x25CC, 0x25CE, 0x25CF, 0x25D0, 0x25E6, 0x25EF, 0x25F7, 0x25FB, 0x25FC],
		[0x2601, 0x2610, 0x2611, 0x2612, 0x26A0, 0x2713, 0x2714, 0x2715, 0x2717, 0x2718, 0x2722, 0x2726, 0x2727, 0x2728, 0x2733, 0x2736, 0x273B, 0x273D, 0x2764, 0x276F],
		[0x2801, 0x2802, 0x2804, 0x2807, 0x2808, 0x280B, 0x280F, 0x2810, 0x2819, 0x2820, 0x2826, 0x2827, 0x2834, 0x2838, 0x2839, 0x283C, 0x283F, 0x2840, 0x2880, 0x29C9],
	])

	# whether the coach panel draws a code point as a character, not the
	# placeholder: printable ASCII, a paged character, or box drawing and
	# block elements, which it draws as shapes (TermGrid.glyph), after its
	# stand-in
	in_panel : U32 -> Bool
	in_panel = |cp| {
		t = stand_in(cp)
		drawable(t) or (t >= 0x2500 and t <= 0x259F)
	}

	# whether the window draws a code point: printable ASCII, or one it
	# loads a page for, itself or through its stand-in
	drawable : U32 -> Bool
	drawable = |cp| {
		t = stand_in(cp)
		(t >= 0x20 and t < 0x7F) or List.contains(wanted, t)
	}

	# ── reading a TrueType file ─────────────────────────────────────────────
	# Big-endian, as TrueType is. A read past the end reads 0.
	u8_at : List(U8), U64 -> U64
	u8_at = |b, at| U8.to_u64((List.get(b, at)) ?? 0)

	u16_at : List(U8), U64 -> U64
	u16_at = |b, at| 256 * u8_at(b, at) + u8_at(b, at + 1)

	u32_at : List(U8), U64 -> U64
	u32_at = |b, at| 65536 * u16_at(b, at) + u16_at(b, at + 2)

	# the table directory's record for a tag: where the record sits, and the
	# table's offset and length
	Table : { record : U64, offset : U64, len : U64 }

	table : List(U8), Str -> Try(Table, [NoTable])
	table = |b, tag| {
		want = Str.to_utf8(tag)
		n = u16_at(b, 4)
		found = List.find_first(
			List.map_with_index(List.repeat(0.U8, n), |_, i| 12 + 16 * i),
			|r| List.sublist(b, { start: r, len: 4 }) == want,
		)
		match found {
			Ok(r) => Ok({ record: r, offset: u32_at(b, r + 8), len: u32_at(b, r + 12) })
			Err(_) => Err(NoTable)
		}
	}

	# The character map a font is read through: a format 12 subtable for
	# Unicode where the file has one, and otherwise a format 4 subtable, each
	# from a Unicode or a Microsoft Unicode encoding, as stb_truetype, which
	# raylib loads fonts with, reads them. Its ranges are read once: format
	# 12's groups, each a run of code points mapped to a run of glyphs, and
	# format 4's segments, each mapped by a delta or through the glyph array
	# at `array` in the file.
	Map : [
		Groups(List({ first : U64, last : U64, gid : U64 })),
		Segments(List({ first : U64, last : U64, delta : U64, array : U64 })),
	]

	subtable : List(U8) -> Try(Map, [NoMap])
	subtable = |b|
		match table(b, "cmap") {
			Err(_) => Err(NoMap)
			Ok(t) => {
				n = u16_at(b, t.offset + 2)
				subs = List.keep_oks(
					List.map_with_index(List.repeat(0.U8, n), |_, i| t.offset + 4 + 8 * i),
					|r| {
						plat = u16_at(b, r)
						encoding = u16_at(b, r + 2)
						at = t.offset + u32_at(b, r + 4)
						if (plat == 0 or (plat == 3 and (encoding == 1 or encoding == 10))) Ok({ at, format: u16_at(b, at) }) else Err(Other)
					},
				)
				match List.find_first(subs, |s| s.format == 12) {
					Ok(s) => Ok(groups(b, s.at))
					Err(_) =>
						match List.find_first(subs, |s| s.format == 4) {
							Ok(s) => Ok(segments(b, s.at))
							Err(_) => Err(NoMap)
						}
				}
			}
		}

	groups : List(U8), U64 -> Map
	groups = |b, at|
		Groups(
			List.map_with_index(
				List.repeat(0.U8, u32_at(b, at + 12)),
				|_, i| {
					g = at + 16 + 12 * i
					{ first: u32_at(b, g), last: u32_at(b, g + 4), gid: u32_at(b, g + 8) }
				},
			),
		)

	segments : List(U8), U64 -> Map
	segments = |b, at| {
		n = u16_at(b, at + 6) // 2
		ends = at + 14
		starts = ends + 2 * n + 2
		deltas = starts + 2 * n
		ranges = deltas + 2 * n
		Segments(
			List.map_with_index(
				List.repeat(0.U8, n),
				|_, i| {
					range = u16_at(b, ranges + 2 * i)
					{ first: u16_at(b, starts + 2 * i), last: u16_at(b, ends + 2 * i), delta: u16_at(b, deltas + 2 * i), array: if (range == 0) 0 else ranges + 2 * i + range }
				},
			),
		)
	}

	# The glyph a code point maps to, 0 when the font has none.
	glyph_id : List(U8), Map, U32 -> U64
	glyph_id = |b, map, cp0| {
		cp = U32.to_u64(cp0)
		match map {
			Groups(gs) =>
				match List.find_first(gs, |g| cp >= g.first and cp <= g.last) {
					Ok(g) => g.gid + cp - g.first
					Err(_) => 0
				}
			Segments(ss) =>
				match List.find_first(ss, |s| s.last >= cp) {
					Ok(s) if s.first <= cp =>
						if s.array == 0 {
							(cp + s.delta) % 65536
						} else {
							g = u16_at(b, s.array + 2 * (cp - s.first))
							if (g == 0) 0 else (g + s.delta) % 65536
						}
					_ => 0
				}
		}
	}

	# the code points of `cps` a font carries, each with its glyph, in order
	carried : List(U8), List(U32) -> List({ cp : U32, gid : U64 })
	carried = |b, cps|
		match subtable(b) {
			Ok(map) =>
				List.keep_oks(
					cps,
					|cp| {
						gid = glyph_id(b, map, cp)
						if (gid == 0) Err(Lacks) else Ok({ cp, gid })
					},
				)
			Err(_) => []
		}

	# ── writing a page ─────────────────────────────────────────────────────
	be16 : U64 -> List(U8)
	be16 = |v| [U64.to_u8_wrap(v // 256 % 256), U64.to_u8_wrap(v % 256)]

	be32 : U64 -> List(U8)
	be32 = |v| List.concat(be16(v // 65536 % 65536), be16(v % 65536))

	# A character map with one format 4 subtable, Microsoft Unicode BMP,
	# that sends the slots from `!` on to `gids` in order and nothing else
	# to any glyph: one segment for the slots and the closing segment at
	# 0xFFFF, the slots' glyphs read from the glyph array.
	page_map : List(U64) -> List(U8)
	page_map = |gids| {
		n = List.len(gids)
		first = U32.to_u64(first_slot)
		sub = List.join([
			be16(4),
			be16(32 + 2 * n),
			be16(0),
			be16(4),
			be16(4),
			be16(1),
			be16(0),
			be16(first + n - 1),
			be16(0xFFFF),
			be16(0),
			be16(first),
			be16(0xFFFF),
			be16(0),
			be16(1),
			be16(4),
			be16(0),
			List.join_map(gids, be16),
		])
		List.join([be16(0), be16(1), be16(3), be16(1), be32(12), sub])
	}

	# A font's bytes with `map` as its character map: the table appended on
	# a four-byte boundary and the cmap record pointed at it. The record's
	# checksum is left as it was; stb_truetype does not read it.
	with_map : List(U8), List(U8) -> Try(List(U8), [NoMap])
	with_map = |b, map|
		match table(b, "cmap") {
			Err(_) => Err(NoMap)
			Ok(t) => {
				pad = (4 - List.len(b) % 4) % 4
				at = List.len(b) + pad
				head = List.join([List.take_first(b, t.record + 8), be32(at), be32(List.len(map)), List.drop_first(b, t.record + 16)])
				Ok(List.join([head, List.repeat(0, pad), map]))
			}
		}

	# The pages of a font for the code points it carries of `cps`: each
	# page's bytes, and the code points in its slots, in order.
	Page : { bytes : List(U8), cps : List(U32) }

	pages : List(U8), List(U32) -> List(Page)
	pages = |b, cps| {
		have = carried(b, cps)
		List.keep_oks(
			List.chunks_of(have, slots),
			|chunk|
				match with_map(b, page_map(List.map(chunk, |c| c.gid))) {
					Ok(bytes) => Ok({ bytes, cps: List.map(chunk, |c| c.cp) })
					Err(_) => Err(NoMap)
				},
		)
	}

	# ── drawing with pages ─────────────────────────────────────────────────
	# A loaded page: its font and the code points in its slots, in order.
	Loaded : { font : Text.Font, cps : List(U32) }

	# A face as the window draws it: its font, and the pages its other
	# characters are drawn from, the face's own first and then those of the
	# face it borrows from.
	Face : { base : Text.Font, pages : List(Loaded) }

	# a face with no pages, drawing ASCII alone
	plain : Text.Font -> Face
	plain = |f| { base: f, pages: [] }

	# The two faces compiled into the window, the only faces it draws in:
	# Quicksand carries prose and JetBrains Mono carries data. Each is named
	# by its file in assets/fonts, the name the window stops with when it
	# cannot build that face.
	shipped : { mono : List(U8), prose : List(U8) }
	shipped = { mono: mono_ttf, prose: prose_ttf }

	Shipped : [Prose, Data]

	face_file : Shipped -> { name : Str, bytes : List(U8) }
	face_file = |face|
		match face {
			Prose => { name: "Quicksand-Medium.ttf", bytes: shipped.prose }
			Data => { name: "JetBrainsMono-Regular.ttf", bytes: shipped.mono }
		}

	# Whether a decoded font is the face asked for, judged against the
	# platform's own face (Draw.read_builtin_font!). raylib answers bytes it
	# cannot read with that face, and the platform reports it as a decoded
	# font, so a decoded font with the built-in face's atlas size and glyph
	# count is that face. A host that draws nothing (--host-headless)
	# answers every font, the built-in one included, with one synthetic
	# atlas holding fewer glyphs than the 95 printable ASCII characters;
	# nothing is drawn there, so nothing is refused.
	is_face : Text.Font, Text.Font -> Bool
	is_face = |font, builtin| {
		glyphs = List.len(builtin.metrics.glyphs)
		same = font.metrics.base_size == builtin.metrics.base_size and List.len(font.metrics.glyphs) == glyphs
		!(same and glyphs >= 95)
	}

	# The line a window that cannot build a face stops with, naming it.
	unreadable : Str -> Str
	unreadable = |name| "stride-viz: the ${name} face compiled into the window does not decode, so the window stops rather than draw in another face"

	# The page and slot that draw a code point in a face: the first page
	# holding it.
	slot_of : Face, U32 -> Try({ page : U64, slot : U8 }, [NotLoaded])
	slot_of = |face, cp| {
		found = List.fold(
			face.pages,
			{ page: 0, at: Err(NotLoaded) },
			|acc, p|
				match acc.at {
					Ok(_) => acc
					Err(_) =>
						match List.find_first_index(p.cps, |c| c == cp) {
							Ok(i) => { ..acc, at: Ok({ page: acc.page, slot: U64.to_u8_wrap(U32.to_u64(first_slot) + i) }) }
							Err(_) => { ..acc, page: acc.page + 1 }
						}
				},
		)
		found.at
	}

	# whether a face draws a code point, itself or through its stand-in:
	# printable ASCII, or one of its pages
	covers : Face, U32 -> Bool
	covers = |face, cp| {
		t = stand_in(cp)
		(t >= 0x20 and t < 0x7F) or slot_of(face, t).is_ok()
	}

	# A string's code points, read from its UTF-8, each with its bytes. A
	# Roc string is valid UTF-8, so every sequence is whole.
	points : Str -> List({ cp : U32, bytes : List(U8) })
	points = |s| {
		b = Str.to_utf8(s)
		at = |i| U8.to_u32((List.get(b, i)) ?? 0)
		step = |i| {
			lead = at(i)
			if (lead < 0x80) { cp: lead, len: 1 }
			else if (lead < 0xE0) { cp: (lead - 0xC0) * 64 + (at(i + 1) - 0x80), len: 2 }
			else if (lead < 0xF0) { cp: (lead - 0xE0) * 4096 + (at(i + 1) - 0x80) * 64 + (at(i + 2) - 0x80), len: 3 }
			else { cp: (lead - 0xF0) * 262144 + (at(i + 1) - 0x80) * 4096 + (at(i + 2) - 0x80) * 64 + (at(i + 3) - 0x80), len: 4 }
		}
		walked = List.fold(
			b,
			{ i: 0, out: [] },
			|acc, _|
				if acc.i >= List.len(b) {
					acc
				} else {
					p = step(acc.i)
					{ i: acc.i + p.len, out: List.append(acc.out, { cp: p.cp, bytes: List.sublist(b, { start: acc.i, len: p.len }) }) }
				},
		)
		walked.out
	}

	# a code point's UTF-8
	utf8 : U32 -> List(U8)
	utf8 = |cp| {
		b = |v| U32.to_u8_wrap(v)
		if (cp < 0x80) [b(cp)]
		else if (cp < 0x800) [b(0xC0 + cp // 64), b(0x80 + cp % 64)]
		else if (cp < 0x10000) [b(0xE0 + cp // 4096), b(0x80 + cp // 64 % 64), b(0x80 + cp % 64)]
		else [b(0xF0 + cp // 262144), b(0x80 + cp // 4096 % 64), b(0x80 + cp // 64 % 64), b(0x80 + cp % 64)]
	}

	# how many code points a string holds
	count : Str -> U64
	count = |s| List.count_if(Str.to_utf8(s), |c| c < 0x80 or c >= 0xC0)

	# A stretch of a string drawn in one font: the face's own (`Base`) or a
	# page, and the text that font draws for it.
	Run : { font : [Base, Page(U64)], text : Str }

	# A string as the runs a face draws it in: ASCII, and any character the
	# face has no page for, in the face's own font, and each paged character
	# as its slot in its page, neighbours in one font joined. A character
	# with a stand-in (stand_ins) is drawn as its stand-in.
	runs : Face, Str -> List(Run)
	runs = |face, s|
		if List.all(Str.to_utf8(s), |c| c < 0x80) or List.is_empty(face.pages) {
			[{ font: Base, text: s }]
		} else {
			folded = List.fold(
				points(s),
				[],
				|acc, p| {
					piece =
						if p.cp < 0x80 {
							{ font: Base, bytes: p.bytes }
						} else {
							t = stand_in(p.cp)
							if t < 0x80 {
								{ font: Base, bytes: [U32.to_u8_wrap(t)] }
							} else {
								match slot_of(face, t) {
									Ok(at) => { font: Page(at.page), bytes: [at.slot] }
									Err(_) => { font: Base, bytes: p.bytes }
								}
							}
						}
					match List.last(acc) {
						Ok(last) if last.font == piece.font => List.append(List.drop_last(acc, 1), { ..last, bytes: List.concat(last.bytes, piece.bytes) })
						_ => List.append(acc, piece)
					}
				},
			)
			List.map(folded, |r| { font: r.font, text: Str.from_utf8_lossy(r.bytes) })
		}

	# the font a run is drawn in
	font_of : Face, [Base, Page(U64)] -> Text.Font
	font_of = |face, which|
		match which {
			Base => face.base
			Page(i) => ((List.get(face.pages, i)) ?? { font: face.base, cps: [] }).font
		}

	# A string's width at a size in a face: its runs' widths, with the glyph
	# spacing between the last character of one run and the first of the
	# next, as one run would have it.
	width : Face, Str, F32, F32 -> F32
	width = |face, s, size, spacing| {
		rs = runs(face, s)
		widths = List.map(rs, |r| (font_of(face, r.font)).measure({ text: r.text, size, spacing }).width)
		List.fold(widths, 0.0, |a, w| a + w) + U64.to_f32(List.len(rs) - 1) * spacing
	}

	# Each run of a string at its offset from the string's left edge, for
	# drawing one after another.
	placed : Face, Str, F32, F32 -> List({ font : Text.Font, text : Str, dx : F32 })
	placed = |face, s, size, spacing| {
		walked = List.fold(
			runs(face, s),
			{ x: 0.0, out: [] },
			|acc, r| {
				font = font_of(face, r.font)
				w = font.measure({ text: r.text, size, spacing }).width
				{ x: acc.x + w + spacing, out: List.append(acc.out, { font, text: r.text, dx: acc.x }) }
			},
		)
		walked.out
	}
}

# each face the window draws is the TrueType file of its name, with the
# character map the window reads its pages through, and a face that does not
# decode is named in the line the window stops with
expect {
	ok = |face| {
		f = Glyphs.face_file(face)
		List.take_first(f.bytes, 4) == [0, 1, 0, 0] and Glyphs.table(f.bytes, "cmap").is_ok() and Glyphs.subtable(f.bytes).is_ok()
	}
	ok(Prose) and ok(Data)
		and Glyphs.face_file(Prose).name == "Quicksand-Medium.ttf" and Glyphs.face_file(Data).name == "JetBrainsMono-Regular.ttf"
		and Str.contains(Glyphs.unreadable(Glyphs.face_file(Prose).name), "Quicksand-Medium.ttf")
}

# raylib's default face, which it hands back for bytes it cannot read, is
# never taken for a face the window asked for, and an atlas of the face is;
# under a host that draws nothing, where every font is the same synthetic
# atlas, nothing is refused
expect {
	atlas = |size, n| { ..Text.font_stub, metrics: { base_size: size, line_spacing: 0.0, fallback_index: 0, glyphs: List.repeat({ codepoint: 65, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 5.0, height: 10.0 }, n) } }
	builtin = atlas(10.0, 224)
	!(Glyphs.is_face(atlas(10.0, 224), builtin)) and Glyphs.is_face(atlas(24.0, 95), builtin) and Glyphs.is_face(atlas(48.0, 95), builtin) and Glyphs.is_face(atlas(24.0, 94), builtin)
		and Glyphs.is_face(atlas(2.0, 4), atlas(2.0, 4))
}

# every code point the window loads is one the shipped JetBrains Mono
# carries, so each draws in either face; Quicksand carries the accented
# letters itself
expect List.len(Glyphs.carried(Glyphs.shipped.mono, Glyphs.wanted)) == List.len(Glyphs.wanted)
expect {
	prose = List.map(Glyphs.carried(Glyphs.shipped.prose, Glyphs.wanted), |c| c.cp)
	List.all(['é', 'ñ', 'ü', 'É', 0x2013, 0x2014, 0x2026, 0x2022, 0xB1], |cp| List.contains(prose, cp)) and !(List.contains(prose, 0x2192)) and !(List.contains(prose, 0x2713))
}

# A page sends its slots, from `!` on, to the glyphs the face sends its
# code points to, and nothing past its last slot; the pages hold every
# code point carried, 94 to a page
expect {
	mono = Glyphs.shipped.mono
	ps = Glyphs.pages(mono, Glyphs.wanted)
	before = Glyphs.subtable(mono) ?? Groups([])
	List.len(ps) == (List.len(Glyphs.wanted) + Glyphs.slots - 1) // Glyphs.slots
		and List.join_map(ps, |p| p.cps) == Glyphs.wanted
		and List.all(
			ps,
			|p|
				match Glyphs.subtable(p.bytes) {
					Ok(Segments(ss)) =>
						List.all(List.map_with_index(p.cps, |cp, i| { cp, i }), |e| Glyphs.glyph_id(p.bytes, Segments(ss), Glyphs.first_slot + U64.to_u32_wrap(e.i)) == Glyphs.glyph_id(mono, before, e.cp))
							and Glyphs.glyph_id(p.bytes, Segments(ss), Glyphs.first_slot + U64.to_u32_wrap(List.len(p.cps))) == 0
							and Glyphs.glyph_id(p.bytes, Segments(ss), ' ') == 0
					_ => Bool.False
				},
		)
}

# a page keeps every table but the character map where it was
expect {
	mono = Glyphs.shipped.mono
	page = (List.first(Glyphs.pages(mono, Glyphs.wanted))) ?? { bytes: [], cps: [] }
	List.all(["glyf", "loca", "hmtx", "head", "hhea"], |tag| Glyphs.table(page.bytes, tag) == Glyphs.table(mono, tag))
		and List.take_first(page.bytes, 12) == List.take_first(mono, 12)
		and (Glyphs.table(page.bytes, "cmap") ?? { record: 0, offset: 0, len: 0 }).offset >= List.len(mono)
}

# code points read back from UTF-8 of every length, and counted
expect List.map(Glyphs.points("aé–😀"), |p| p.cp) == ['a', 0xE9, 0x2013, 0x1F600] and Glyphs.count("aé–😀") == 4 and Glyphs.count("") == 0 and List.join_map([0x61, 0xE9, 0x2013, 0x1F600], Glyphs.utf8) == Str.to_utf8("aé–😀")

# A string's runs: ASCII and characters with no page in the face's own
# font, each paged character as its slot in its page, neighbours in one
# font joined; a face with no pages draws the string whole
expect {
	page = |cps| { font: Text.font_stub, cps }
	face = { base: Text.font_stub, pages: [page(['é', 0x2192]), page([0x2713])] }
	Glyphs.runs(face, "Café → ok") == [{ font: Base, text: "Caf" }, { font: Page(0), text: "!" }, { font: Base, text: " " }, { font: Page(0), text: "\"" }, { font: Base, text: " ok" }]
		and Glyphs.runs(face, "✓✓中") == [{ font: Page(1), text: "!!" }, { font: Base, text: "中" }]
		and Glyphs.runs(face, "plain") == [{ font: Base, text: "plain" }]
		and Glyphs.runs(Glyphs.plain(Text.font_stub), "Café") == [{ font: Base, text: "Café" }]
		and Glyphs.covers(face, 0x2713) and Glyphs.covers(face, 'a') and !(Glyphs.covers(face, 0x4E2D))
}

# A string's width is its runs' widths and the glyph spacing between
# them, as one run measures; each run is placed where the ones before it
# end
expect {
	one = { ..Text.font_stub, metrics: { base_size: 10.0, line_spacing: 0.0, fallback_index: 0, glyphs: [{ codepoint: 0, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 6.0, height: 10.0 }] } }
	face = { base: one, pages: [{ font: one, cps: ['é'] }] }
	plain_w = one.measure({ text: "Cafe!", size: 10.0, spacing: 1.0 }).width
	(Glyphs.width(face, "Café!", 10.0, 1.0) - plain_w).abs() < 0.001
		and List.map(Glyphs.placed(face, "Café!", 10.0, 1.0), |p| { text: p.text, dx: p.dx }) == [{ text: "Caf", dx: 0.0 }, { text: "!", dx: 21.0 }, { text: "!", dx: 28.0 }]
}

# Every symbol the coaches print draws in the coach panel as a character,
# itself or through its stand-in, and never as the placeholder
expect List.keep_if(Glyphs.coach_symbols, |cp| !(Glyphs.in_panel(cp))) == []

# a stand-in replaces only a character the shipped JetBrains Mono lacks,
# with one the window draws: ASCII, a paged character, or box drawing;
# and every symbol the coaches print that the face carries is paged
expect {
	mono = Glyphs.shipped.mono
	shape = |t| t >= 0x2500 and t <= 0x259F
	Glyphs.carried(mono, List.map(Glyphs.stand_ins, |s| s.from)) == []
		and List.all(Glyphs.stand_ins, |s| (s.to >= 0x20 and s.to < 0x7F) or List.contains(Glyphs.wanted, s.to) or shape(s.to))
		and List.all(Glyphs.carried(mono, Glyphs.coach_symbols), |c| List.contains(Glyphs.wanted, c.cp) or shape(c.cp))
}

# a character with a stand-in is drawn as it: in a page, or as ASCII in
# the face's own font, and a face reports it covered
expect {
	face = { base: Text.font_stub, pages: [{ font: Text.font_stub, cps: [0x25CF, 0x2713] }] }
	Glyphs.runs(face, "⏺ ✔ ✢ ok") == [{ font: Page(0), text: "!" }, { font: Base, text: " " }, { font: Page(0), text: "\"" }, { font: Base, text: " + ok" }]
		and Glyphs.covers(face, 0x23FA) and Glyphs.covers(face, 0x2722) and Glyphs.stand_in(0x23BF) == 0x2514 and Glyphs.stand_in(0xE9) == 0xE9
}

# the design tokens' two faces are the files the window compiles in, prose
# in Quicksand and data in JetBrains Mono
expect {
	faces = List.keep_if(Theme.tokens, |t| t.kind == "fontFamily")
	List.map(faces, |t| { path: t.path, family: t.value, file: t.file }) == [
		{ path: "font.prose", family: "Quicksand", file: Glyphs.face_file(Prose).name },
		{ path: "font.data", family: "JetBrains Mono", file: Glyphs.face_file(Data).name },
	]
}
