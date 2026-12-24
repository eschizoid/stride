import rr.Draw
import rr.Text
import Theme
import "../../assets/fonts/JetBrainsMono-Regular.ttf" as mono_ttf : List(U8)
import "../../assets/fonts/Quicksand-Medium.ttf" as prose_ttf : List(U8)

Glyphs :: [].{
	# ── the characters past ASCII the window draws (pure) ──────────────────
	# roc-ray bakes a font's atlas with the 95 printable ASCII characters
	# and each character its loading call names in `glyphs`, up to
	# `Draw.max_font_glyphs` more, leaving out one the file lacks. The
	# window loads each face it draws fresh text in with `wanted` baked in
	# (baked), and learns which of them the face carries from the loaded
	# atlas's own glyph list (carries), so a string is drawn as it is.
	#
	# `wanted` is what the window bakes: Latin-1 and Latin Extended-A
	# (accented names, µ, °, ±, ×), General Punctuation (dashes, quotes, the
	# ellipsis, bullets), the euro and a few letterlike signs, arrows, the
	# mathematical signs a coach writes, and the technical, geometric and
	# dingbat symbols Claude Code and Codex draw, each one JetBrains Mono
	# carries, which an expect holds against the shipped file. Box drawing
	# and block elements are not among them: the coach panel draws those as
	# shapes, so they meet their neighbours (TermGrid.glyph). Quicksand, the
	# prose face, carries fewer of them, and one it lacks is drawn in the
	# data face, so every character in `wanted` draws in either face. A
	# character outside `wanted` that the coaches print is drawn as the
	# closest character the window draws (stand_ins); any other draws as
	# the face draws one it lacks.

	# the code points the window bakes into its faces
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

	# `wanted` as the `glyphs` string a font is loaded with
	baked : Str
	baked = Str.from_utf8_lossy(List.join_map(wanted, utf8))

	span : U32, U32 -> List(U32)
	span = |from, to| List.map_with_index(List.repeat(0.U8, U32.to_u64(to - from) + 1), |_, i| from + U64.to_u32_wrap(i))

	# ── what the coaches print that the face lacks ─────────────────────────
	# Each symbol Claude Code, Codex and Antigravity print that JetBrains
	# Mono does not carry, and the character drawn in its place: the closest
	# one the window draws, by shape first and meaning second. Only the
	# drawing changes: the terminal, its scrollback and copied text keep the
	# program's own character. In the coach panel a character the program
	# followed with U+FE0F is its colour picture rather than its stand-in
	# (Emoji). A pick whose reason is not its likeness:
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
	# placeholder: printable ASCII, a baked character, or box drawing and
	# block elements, which it draws as shapes (TermGrid.glyph), after its
	# stand-in
	in_panel : U32 -> Bool
	in_panel = |cp| {
		t = stand_in(cp)
		drawable(t) or (t >= 0x2500 and t <= 0x259F)
	}

	# whether the window draws a code point: printable ASCII, or one it
	# bakes into its faces, itself or through its stand-in
	drawable : U32 -> Bool
	drawable = |cp| {
		t = stand_in(cp)
		(t >= 0x20 and t < 0x7F) or List.contains(wanted, t)
	}

	# ── what a loaded face carries ─────────────────────────────────────────
	# Whether a font's atlas holds a glyph for a code point. The atlas lists
	# its glyphs in code point order, the order the platform's own measure
	# searches them in, and a character the file lacks is not among them.
	carries : Text.Font, U32 -> Bool
	carries = |font, cp| seek(font.metrics.glyphs, cp, 0, List.len(font.metrics.glyphs))

	seek : List({ codepoint : U32, advance_x : F32, offset_x : F32, offset_y : F32, width : F32, height : F32 }), U32, U64, U64 -> Bool
	seek = |gs, cp, lo, hi|
		if lo >= hi {
			Bool.False
		} else {
			mid = lo + (hi - lo) // 2
			match List.get(gs, mid) {
				Ok(g) if g.codepoint == cp => Bool.True
				Ok(g) if g.codepoint < cp => seek(gs, cp, mid + 1, hi)
				_ => seek(gs, cp, lo, mid)
			}
		}

	# A face as the window draws it: its font, and the font a character
	# past ASCII that the font lacks is drawn in when that one carries it.
	# The prose face lends from the data face; the data face draws alone.
	Face : { font : Text.Font, lender : [Lends(Text.Font), Alone] }

	# the window's two faces from their fonts
	pair : Text.Font, Text.Font -> { data : Face, prose : Face }
	pair = |data, prose| { data: { font: data, lender: Alone }, prose: { font: prose, lender: Lends(data) } }

	# The font that draws a code point in a face, after its stand-in:
	# printable ASCII, and any character neither font carries, in the
	# face's own, where it draws as the face draws one it lacks.
	source : Face, U32 -> [Own, Lent]
	source = |face, t|
		if t < 0x80 or carries(face.font, t) {
			Own
		} else {
			match face.lender {
				Lends(f) if carries(f, t) => Lent
				_ => Own
			}
		}

	# whether a face draws a code point, itself or through its stand-in:
	# printable ASCII, or one its font or its lender carries
	covers : Face, U32 -> Bool
	covers = |face, cp| {
		t = stand_in(cp)
		(t >= 0x20 and t < 0x7F) or carries(face.font, t) or source(face, t) == Lent
	}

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

	# ── cutting a string at whole characters ──────────────────────────────
	# A string shortened by whole characters, never through one, so a cut
	# never leaves the half of an accented letter the faces would draw as a
	# placeholder: the string less its last character, its longest start of
	# at most `n` bytes, and the string less its first character.
	shorter : Str -> Str
	shorter = |s| Str.from_utf8_lossy(List.join(List.map(List.drop_last(points(s), 1), |p| p.bytes)))

	head : Str, U64 -> Str
	head = |s, n| {
		kept = List.fold(points(s), { bytes: [], open: Bool.True }, |acc, p| if (acc.open and List.len(acc.bytes) + List.len(p.bytes) <= n) { bytes: List.concat(acc.bytes, p.bytes), open: Bool.True } else { ..acc, open: Bool.False })
		Str.from_utf8_lossy(kept.bytes)
	}

	rest : Str -> Str
	rest = |s| Str.from_utf8_lossy(List.join(List.map(List.drop_first(points(s), 1), |p| p.bytes)))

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

	# A stretch of a string drawn in one font: the face's own or its
	# lender's, and the text that font draws for it.
	Run : { from : [Own, Lent], text : Str }

	# A string as the runs a face draws it in: each character in the font
	# that carries it (source), neighbours in one font joined. A character
	# with a stand-in (stand_ins) is drawn as its stand-in.
	runs : Face, Str -> List(Run)
	runs = |face, s|
		if List.all(Str.to_utf8(s), |c| c < 0x80) {
			[{ from: Own, text: s }]
		} else {
			folded = List.fold(
				points(s),
				[],
				|acc, p| {
					t = stand_in(p.cp)
					piece = { from: source(face, t), bytes: if (t == p.cp) p.bytes else utf8(t) }
					match List.last(acc) {
						Ok(last) if last.from == piece.from => List.append(List.drop_last(acc, 1), { ..last, bytes: List.concat(last.bytes, piece.bytes) })
						_ => List.append(acc, piece)
					}
				},
			)
			List.map(folded, |r| { from: r.from, text: Str.from_utf8_lossy(r.bytes) })
		}

	# the font a run is drawn in
	font_of : Face, [Own, Lent] -> Text.Font
	font_of = |face, from|
		match face.lender {
			Lends(f) if from == Lent => f
			_ => face.font
		}

	# A string's width at a size in a face: its runs' widths, with the glyph
	# spacing between the last character of one run and the first of the
	# next, as one run would have it.
	width : Face, Str, F32, F32 -> F32
	width = |face, s, size, spacing| {
		rs = runs(face, s)
		widths = List.map(rs, |r| (font_of(face, r.from)).measure({ text: r.text, size, spacing }).width)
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
				font = font_of(face, r.from)
				w = font.measure({ text: r.text, size, spacing }).width
				{ x: acc.x + w + spacing, out: List.append(acc.out, { font, text: r.text, dx: acc.x }) }
			},
		)
		walked.out
	}

	# ── what a shipped file carries ────────────────────────────────────────
	# The expects hold `wanted`, `stand_ins` and `coach_symbols` against the
	# shipped files, where no font is loaded, through this reader of a
	# TrueType file's character map (the window itself asks the loaded atlas,
	# carries). It reads the format 4 subtable for Microsoft Unicode BMP,
	# which both shipped files hold and which maps the Basic Multilingual
	# Plane, where every code point of those tables lies. Big-endian, as
	# TrueType is; a read past the end reads 0.
	u16_at : List(U8), U64 -> U64
	u16_at = |b, at| 256 * U8.to_u64((List.get(b, at)) ?? 0) + U8.to_u64((List.get(b, at + 1)) ?? 0)

	u32_at : List(U8), U64 -> U64
	u32_at = |b, at| 65536 * u16_at(b, at) + u16_at(b, at + 2)

	# where the format 4 subtable for Microsoft Unicode BMP starts
	bmp_map : List(U8) -> Try(U64, [NoMap])
	bmp_map = |b| {
		tables = List.map_with_index(List.repeat(0.U8, u16_at(b, 4)), |_, i| 12 + 16 * i)
		match List.find_first(tables, |r| List.sublist(b, { start: r, len: 4 }) == Str.to_utf8("cmap")) {
			Err(_) => Err(NoMap)
			Ok(r) => {
				at = u32_at(b, r + 8)
				subs = List.map_with_index(List.repeat(0.U8, u16_at(b, at + 2)), |_, i| at + 4 + 8 * i)
				match List.find_first(subs, |s| u16_at(b, s) == 3 and u16_at(b, s + 2) == 1 and u16_at(b, at + u32_at(b, s + 4)) == 4) {
					Ok(s) => Ok(at + u32_at(b, s + 4))
					Err(_) => Err(NoMap)
				}
			}
		}
	}

	# whether a shipped file maps a code point to a glyph: the first segment
	# ending at or past it, if it starts at or before it, maps it by a delta
	# or through the glyph array, where 0 is the missing glyph
	file_carries : List(U8), U32 -> Bool
	file_carries = |b, cp0|
		match bmp_map(b) {
			Err(_) => Bool.False
			Ok(at) => {
				cp = U32.to_u64(cp0)
				n = u16_at(b, at + 6) // 2
				ends = at + 14
				starts = ends + 2 * n + 2
				deltas = starts + 2 * n
				ranges = deltas + 2 * n
				segs = List.map_with_index(List.repeat(0.U8, n), |_, i| i)
				match List.find_first(segs, |i| u16_at(b, ends + 2 * i) >= cp) {
					Ok(i) if u16_at(b, starts + 2 * i) <= cp => {
						delta = u16_at(b, deltas + 2 * i)
						range = u16_at(b, ranges + 2 * i)
						g = if (range == 0) cp else u16_at(b, ranges + 2 * i + range + 2 * (cp - u16_at(b, starts + 2 * i)))
						g != 0 and (g + delta) % 65536 != 0
					}
					_ => Bool.False
				}
			}
		}
}

# each face the window draws is the TrueType file of its name, with the
# character map the expects read it through, and a face that does not
# decode is named in the line the window stops with
expect {
	ok = |face| {
		f = Glyphs.face_file(face)
		List.take_first(f.bytes, 4) == [0, 1, 0, 0] and Glyphs.bmp_map(f.bytes).is_ok()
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

# the baked string holds every code point the window wants once, none of
# them ASCII, within what one font load may bake
expect {
	n = List.len(Glyphs.wanted)
	List.map(Glyphs.points(Glyphs.baked), |p| p.cp) == Glyphs.wanted and List.all(Glyphs.wanted, |cp| cp >= 0x80) and n <= Draw.max_font_glyphs
}

# every code point the window bakes is one the shipped JetBrains Mono
# carries, so each draws in either face; Quicksand carries the accented
# letters itself and lacks the arrows and the tick
expect List.keep_if(Glyphs.wanted, |cp| !(Glyphs.file_carries(Glyphs.shipped.mono, cp))) == []
expect {
	prose = Glyphs.shipped.prose
	List.all(['é', 'ñ', 'ü', 'É', 0x2013, 0x2014, 0x2026, 0x2022, 0xB1], |cp| Glyphs.file_carries(prose, cp)) and !(Glyphs.file_carries(prose, 0x2192)) and !(Glyphs.file_carries(prose, 0x2713)) and !(Glyphs.file_carries(prose, 0x4E2D))
}

# code points read back from UTF-8 of every length, and counted
expect List.map(Glyphs.points("aé–😀"), |p| p.cp) == ['a', 0xE9, 0x2013, 0x1F600] and Glyphs.count("aé–😀") == 4 and Glyphs.count("") == 0 and List.join_map([0x61, 0xE9, 0x2013, 0x1F600], Glyphs.utf8) == Str.to_utf8("aé–😀")

# A font carries what its atlas lists and nothing else
expect {
	atlas = |cps| { ..Text.font_stub, metrics: { base_size: 10.0, line_spacing: 0.0, fallback_index: 0, glyphs: List.map(List.prepend(cps, 0), |cp| { codepoint: cp, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 6.0, height: 10.0 }) } }
	f = atlas([32, 'a', 0xE9, 0x2192, 0x2713])
	List.all([32, 'a', 0xE9, 0x2192, 0x2713], |cp| Glyphs.carries(f, cp)) and !(Glyphs.carries(f, 'b')) and !(Glyphs.carries(f, 0x2190)) and !(Glyphs.carries(f, 0x4E2D)) and !(Glyphs.carries(atlas([]), 'a'))
}

# A string's runs: ASCII and what the face's font carries in its own font,
# what only its lender carries in the lender's, neighbours in one font
# joined, and a character neither carries in its own; a string the face
# draws alone is one run
expect {
	atlas = |cps| { ..Text.font_stub, metrics: { base_size: 10.0, line_spacing: 0.0, fallback_index: 0, glyphs: List.map(List.prepend(cps, 0), |cp| { codepoint: cp, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 6.0, height: 10.0 }) } }
	fs = Glyphs.pair(atlas([0xE9, 0x2192, 0x2713]), atlas([0xE9]))
	Glyphs.runs(fs.prose, "Café → ok") == [{ from: Own, text: "Café " }, { from: Lent, text: "→" }, { from: Own, text: " ok" }]
		and Glyphs.runs(fs.prose, "✓✓中") == [{ from: Lent, text: "✓✓" }, { from: Own, text: "中" }]
		and Glyphs.runs(fs.data, "Café → ✓") == [{ from: Own, text: "Café → ✓" }]
		and Glyphs.runs(fs.prose, "plain") == [{ from: Own, text: "plain" }]
		and Glyphs.covers(fs.prose, 0x2713) and Glyphs.covers(fs.data, 'a') and !(Glyphs.covers(fs.prose, 0x4E2D)) and !(Glyphs.covers(fs.data, 0x4E2D))
}

# A string's width is its runs' widths and the glyph spacing between
# them, as one run measures; each run is placed where the ones before it
# end
expect {
	one = |cps| { ..Text.font_stub, metrics: { base_size: 10.0, line_spacing: 0.0, fallback_index: 0, glyphs: List.map(List.prepend(cps, 0), |cp| { codepoint: cp, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 6.0, height: 10.0 }) } }
	fs = Glyphs.pair(one([0xE9]), one([]))
	plain_w = (one([])).measure({ text: "Cafe!", size: 10.0, spacing: 1.0 }).width
	(Glyphs.width(fs.prose, "Café!", 10.0, 1.0) - plain_w).abs() < 0.001
		and List.map(Glyphs.placed(fs.prose, "Café!", 10.0, 1.0), |p| { text: p.text, dx: p.dx }) == [{ text: "Caf", dx: 0.0 }, { text: "é", dx: 21.0 }, { text: "!", dx: 28.0 }]
}

# Every symbol the coaches print draws in the coach panel as a character,
# itself or through its stand-in, and never as the placeholder
expect List.keep_if(Glyphs.coach_symbols, |cp| !(Glyphs.in_panel(cp))) == []

# a stand-in replaces only a character the shipped JetBrains Mono lacks,
# with one the window draws: ASCII, a baked character, or box drawing;
# and every symbol the coaches print that the face carries is baked
expect {
	mono = Glyphs.shipped.mono
	shape = |t| t >= 0x2500 and t <= 0x259F
	List.keep_if(Glyphs.stand_ins, |s| Glyphs.file_carries(mono, s.from)) == []
		and List.all(Glyphs.stand_ins, |s| (s.to >= 0x20 and s.to < 0x7F) or List.contains(Glyphs.wanted, s.to) or shape(s.to))
		and List.all(List.keep_if(Glyphs.coach_symbols, |cp| Glyphs.file_carries(mono, cp)), |cp| List.contains(Glyphs.wanted, cp) or shape(cp))
}

# a character with a stand-in is drawn as it: in the font that carries
# the stand-in, or as ASCII in the face's own font, and a face reports it
# covered
expect {
	atlas = |cps| { ..Text.font_stub, metrics: { base_size: 10.0, line_spacing: 0.0, fallback_index: 0, glyphs: List.map(List.prepend(cps, 0), |cp| { codepoint: cp, advance_x: 6.0, offset_x: 0.0, offset_y: 0.0, width: 6.0, height: 10.0 }) } }
	fs = Glyphs.pair(atlas([0x25CF, 0x2713]), atlas([]))
	Glyphs.runs(fs.prose, "⏺ ✔ ✢ ok") == [{ from: Lent, text: "●" }, { from: Own, text: " " }, { from: Lent, text: "✓" }, { from: Own, text: " + ok" }]
		and Glyphs.runs(fs.data, "⏺ ✔ ✢ ok") == [{ from: Own, text: "● ✓ + ok" }]
		and Glyphs.covers(fs.data, 0x23FA) and Glyphs.covers(fs.prose, 0x2722) and Glyphs.stand_in(0x23BF) == 0x2514 and Glyphs.stand_in(0xE9) == 0xE9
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

# a cut keeps whole characters: an accented letter is dropped or kept
# whole, never split
expect Glyphs.shorter("Málaga") == "Málag" and Glyphs.shorter("Zürich é") == "Zürich " and Glyphs.shorter("") == "" and Glyphs.head("Kraków", 5) == "Krak" and Glyphs.head("Kraków", 6) == "Krakó" and Glyphs.head("São", 2) == "S" and Glyphs.rest("éa") == "a" and Glyphs.head("abc", 9) == "abc"
