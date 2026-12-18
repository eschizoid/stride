import rr.Color
import Scene
import Theme

BestsNote :: [].{
	# ── the note under the power view's bests ──────────────────────────────
	# The threshold the curve is scored with, as a card under a table says
	# it: one status line in the bright ink behind a dot in the verdict's
	# colour (teal set, gold needs attention, grey not used, the health
	# tab's verdicts), at most two bullets in the muted ink, why and then
	# what would set it, and last, in the faint ink, a note on how the bests
	# were read from the recording. The words are the engine's and the
	# view's own sentences split at their seams, never new ones. In a bullet
	# or the data note a command the engine marks with backticks, and a value
	# (a time like 6:40, or a number with its unit, 247 W), are drawn in the
	# data face; the rest in the prose face. Everything here lays the note
	# out in rows, each row one line, so a card that has no room for all of
	# them scrolls whole lines.
	Tone : [Set, Attention, Unused]

	Note : { status : Str, tone : Tone, bullets : List(Str), data : Str }

	# the dot's colour for a tone: the health tab's verdict colours
	tone_c : Tone -> Color.Rgba
	tone_c = |t|
		match t {
			Set => Theme.tsb_c
			Attention => Theme.gold_c
			Unused => Theme.ink_faint
		}

	# a word of a line and the face it is drawn in
	Word : { text : Str, face : Scene.Face }

	# a run of words of one face on a line, at x from the line's start
	Run : { text : Str, face : Scene.Face, x : F32, w : F32 }

	# one line of the note: its runs at their sizes and colours, x from the
	# note's left edge and dy from the row's top, the dots it carries, and
	# the row's height
	Text : { text : Str, face : Scene.Face, size : F32, color : Color.Rgba, x : F32, dy : F32 }

	Dot : { x : F32, dy : F32, r : F32, color : Color.Rgba }

	Row : { texts : List(Text), dots : List(Dot), h : F32 }

	status_size : F32
	status_size = 14.0

	status_pitch : F32
	status_pitch = 20.0

	bullet_size : F32
	bullet_size = 13.0

	bullet_pitch : F32
	bullet_pitch = 18.0

	data_size : F32
	data_size = 12.0

	data_pitch : F32
	data_pitch = 16.0

	# the text's inset right of the status dot and of a bullet's dot
	status_indent : F32
	status_indent = 14.0

	bullet_indent : F32
	bullet_indent = 12.0

	# the room above a bullet after the line before it, and above the data note
	bullet_gap : F32
	bullet_gap = 4.0

	data_gap : F32
	data_gap = 6.0

	# the most bullets a note keeps
	most_bullets : U64
	most_bullets = 2

	# a text with its first letter raised, as a status line opens
	raised : Str -> Str
	raised = |s| {
		bytes = Str.to_utf8(s)
		match List.first(bytes) {
			Ok(b) if b >= 97 and b <= 122 => Str.from_utf8_lossy(List.concat([b - 32], List.drop_first(bytes, 1)))
			_ => s
		}
	}

	# A sentence as a bullet says it: its first letter raised, and a full
	# stop at its end unless it ends in a command or a stop of its own.
	sentence : Str -> Str
	sentence = |s| {
		up = BestsNote.raised(s)
		if (s == "" or Str.ends_with(s, "`") or Str.ends_with(s, ".") or Str.ends_with(s, "?") or Str.ends_with(s, "!")) up else "${up}."
	}

	# a unit a value's number carries in the engine's and the view's
	# sentences, read with any stop after it: watts, a percent, beats a
	# minute, or a pace's distance after its slash
	unit : Str -> Bool
	unit = |t| {
		b = bare(t)
		b == "W" or b == "%" or b == "bpm" or (Str.starts_with(b, "/") and Str.count_utf8_bytes(b) > 1)
	}

	bare : Str -> Str
	bare = |t| Str.drop_suffix(Str.drop_suffix(Str.drop_suffix(Str.drop_suffix(t, ","), "."), ";"), ":")

	starts_digit : Str -> Bool
	starts_digit = |t|
		match List.first(Str.to_utf8(t)) {
			Ok(b) => b >= 48 and b <= 57
			Err(_) => Bool.False
		}

	# a time or a pace, 6:40 or 1:02:30, with any stop after it
	clock : Str -> Bool
	clock = |t| starts_digit(t) and Str.contains(bare(t), ":") and List.all(Str.to_utf8(bare(t)), |b| (b >= 48 and b <= 57) or b == 58)

	# a plain number, 247 or 1,204 or 3.5, with any stop after it
	number : Str -> Bool
	number = |t| starts_digit(t) and List.all(Str.to_utf8(bare(t)), |b| (b >= 48 and b <= 57) or b == 44 or b == 46)

	# The words of a sentence, each in its face: a span between backticks
	# whole in the data face, its backticks dropped; a clock, a number with
	# the unit after it, and that unit, in the data face; every other word in
	# the prose face.
	words : Str -> List(Word)
	words = |s|
		List.join(
			List.map_with_index(
				Str.split_on(s, "`"),
				|part, i| {
					toks = List.keep_if(Str.split_on(part, " "), |t| t != "")
					if i % 2 == 1 {
						if (List.is_empty(toks)) [] else [{ text: Str.join_with(toks, " "), face: Data }]
					} else {
						unit_at = |k| (List.get(toks, k)).map_ok(unit) ?? Bool.False
						joined = List.fold_with_index(
							toks,
							{ out: [], skip: Bool.False },
							|acc, t, k|
								if acc.skip {
									{ ..acc, skip: Bool.False }
								} else if number(t) and !(clock(t)) and unit_at(k + 1) {
									{ out: List.append(acc.out, { text: "${t} ${(List.get(toks, k + 1)) ?? ""}", face: Data }), skip: Bool.True }
								} else if clock(t) and unit_at(k + 1) and Str.starts_with((List.get(toks, k + 1)) ?? "", "/") {
									{ out: List.append(acc.out, { text: "${t} ${(List.get(toks, k + 1)) ?? ""}", face: Data }), skip: Bool.True }
								} else if clock(t) {
									{ out: List.append(acc.out, { text: t, face: Data }), skip: Bool.False }
								} else {
									{ out: List.append(acc.out, { text: t, face: Prose }), skip: Bool.False }
								},
						)
						joined.out
					}
				},
			),
		)

	# a word with its width at the size it is drawn at
	Sized : { text : Str, face : Scene.Face, w : F32 }

	# A note's words measured once, at their sizes, with the room a space
	# takes at each size: a card lays the note out at several widths while
	# it weighs its arrangements, and wrapping by these widths measures
	# nothing again.
	Measured : { note : Note, status : List(Sized), bullets : List(List(Sized)), data : List(Sized), gaps : { status : F32, bullet : F32, data : F32 } }

	measured : Scene.Measure, Note -> Measured
	measured = |measure, note| {
		sized = |s, size| List.map(words(s), |w| { text: w.text, face: w.face, w: measure(w.text, size, w.face) })
		{
			note,
			status: sized(note.status, status_size),
			bullets: List.map(List.take_first(note.bullets, most_bullets), |b| sized(b, bullet_size)),
			data: if (note.data == "") [] else sized(note.data, data_size),
			gaps: { status: space_w(measure, status_size), bullet: space_w(measure, bullet_size), data: space_w(measure, data_size) },
		}
	}

	# the room a space between two words takes, as the face lays a line out:
	# what "x x" measures past two of "x", so a line's width is its words'
	# widths and a gap between each two
	space_w : Scene.Measure, F32 -> F32
	space_w = |measure, size| measure("x x", size, Prose) - 2.0 * measure("x", size, Prose)

	# a line's words as runs: neighbours of one face joined by a space, each
	# run a space past the one before it
	runs_of : List(Sized), F32 -> List(Run)
	runs_of = |ws, gap| {
		merged = List.fold(
			ws,
			[],
			|acc, w|
				match List.last(acc) {
					Ok(l) if l.face == w.face => List.append(List.drop_last(acc, 1), { ..l, text: "${l.text} ${w.text}", w: l.w + gap + w.w })
					_ => List.append(acc, w)
				},
		)
		(List.fold(merged, { x: 0.0, out: [] }, |acc, r| { x: acc.x + r.w + gap, out: List.append(acc.out, { text: r.text, face: r.face, x: acc.x, w: r.w }) })).out
	}

	# a line's width: where its last run ends
	width : List(Run) -> F32
	width = |rs|
		match List.last(rs) {
			Ok(r) => r.x + r.w
			Err(_) => 0.0
		}

	# Words wrapped to `room`: each line takes the most words that fit, and a
	# word wider than the room stands on a line alone. Nothing is cut: every
	# word is on some line.
	lines_of : List(Sized), F32, F32 -> List(List(Run))
	lines_of = |ws, gap, room| {
		done = List.fold(
			ws,
			{ lines: [], cur: [], w: 0.0 },
			|acc, w|
				if List.is_empty(acc.cur) {
					{ ..acc, cur: [w], w: w.w }
				} else if acc.w + gap + w.w <= room {
					{ ..acc, cur: List.append(acc.cur, w), w: acc.w + gap + w.w }
				} else {
					{ lines: List.append(acc.lines, acc.cur), cur: [w], w: w.w }
				},
		)
		List.map(if (List.is_empty(done.cur)) done.lines else List.append(done.lines, done.cur), |l| runs_of(l, gap))
	}

	# a sentence wrapped to `room` at `size`
	wrap : Scene.Measure, Str, F32, F32 -> List(List(Run))
	wrap = |measure, s, size, room| lines_of(List.map(words(s), |w| { text: w.text, face: w.face, w: measure(w.text, size, w.face) }), space_w(measure, size), room)

	# a wrapped line as a row's texts, `x` in from the note's left edge
	texts_of : List(Run), F32, F32, Color.Rgba, F32 -> List(Text)
	texts_of = |rs, size, x, color, dy| List.map(rs, |r| { text: r.text, face: r.face, size, color, x: x + r.x, dy })

	# The note as rows `w` wide: the status, its dot on its first line; each
	# bullet's lines, a dot on its first; then the data note's lines. A row
	# that opens a bullet or the data note carries the gap above it.
	rows : Scene.Measure, Note, F32 -> List(Row)
	rows = |measure, note, w| rows_at(measured(measure, note), w)

	rows_at : Measured, F32 -> List(Row)
	rows_at = |m, w| {
		status = List.map_with_index(
			lines_of(m.status, m.gaps.status, w - status_indent),
			|l, i| {
				dots = if (i == 0) [{ x: 4.0, dy: status_size / 2.0 + 1.0, r: 4.0, color: tone_c(m.note.tone) }] else []
				{ texts: texts_of(l, status_size, status_indent, Theme.ink, 0.0), dots, h: status_pitch }
			},
		)
		bullets = List.join(
			List.map(
				m.bullets,
				|b| List.map_with_index(
					lines_of(b, m.gaps.bullet, w - bullet_indent),
					|l, i| {
						top = if (i == 0) bullet_gap else 0.0
						dots = if (i == 0) [{ x: 3.0, dy: top + bullet_size / 2.0 + 1.0, r: 1.5, color: Theme.ink_faint }] else []
						{ texts: texts_of(l, bullet_size, bullet_indent, Theme.ink_muted, top), dots, h: bullet_pitch + top }
					},
				),
			),
		)
		data = List.map_with_index(
			lines_of(m.data, m.gaps.data, w),
			|l, i| {
				top = if (i == 0) data_gap else 0.0
				{ texts: texts_of(l, data_size, 0.0, Theme.ink_faint, top), dots: [], h: data_pitch + top }
			},
		)
		List.join([status, bullets, data])
	}

	# every word the note writes, in order, as one string: what the rows
	# hold, read back
	said : List(Row) -> Str
	said = |rs| Str.join_with(List.join(List.map(rs, |r| List.map(r.texts, |t| t.text))), " ")
}

# a sentence is raised and stopped, but a command or a stop it ends on
# is kept
expect BestsNote.sentence("one 20-minute effort sets it, or a marked test: `stride test <id> 5k`") == "One 20-minute effort sets it, or a marked test: `stride test <id> 5k`"
	and BestsNote.sentence("best 20 minutes 96 W") == "Best 20 minutes 96 W."
	and BestsNote.sentence("Set by your test on 10-27.") == "Set by your test on 10-27."

# a command between backticks is one data word; a clock, a value and its
# unit are data; a duration's number and a date stay prose
expect {
	ws = BestsNote.words("Best 20 minutes 6:40 /mi, with 0:00 above zone 3 at most, 96 W; a marked test: `stride test <id> 5k`")
	data = List.map(List.keep_if(ws, |w| w.face == Data), |w| w.text)
	data == ["6:40 /mi,", "0:00", "96 W;", "stride test <id> 5k"]
		and List.any(ws, |w| w.text == "20" and w.face == Prose)
		and (List.map(BestsNote.words("set on 10-27"), |w| w.face)) == [Prose, Prose, Prose]
}

# Wrapped to any room, every word stays and no line is cut: the words read
# back are the sentence's, a line wider than its room holds one word, and
# a status, two bullets and a data note give their rows in that order with
# the status's dot first
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	s = "Best 20 minutes 6:40 /mi, with 0:00 above zone 3 at most; a threshold pace needs 5:00 there in one of them"
	whole = |room| {
		ls = BestsNote.wrap(m, s, 13.0, room)
		back = Str.join_with(List.map(ls, |l| Str.join_with(List.map(l, |r| r.text), " ")), " ")
		back == s and List.all(ls, |l| BestsNote.width(l) <= room or List.len(l) == 1)
	}
	note = { status: "No threshold pace yet", tone: Attention, bullets: [s, "one effort sets it: `stride test <id> 5k`", "a third"], data: "Read between samples." }
	rs = BestsNote.rows(m, note, 300.0)
	List.all([60.0, 120.0, 240.0, 1000.0], whole)
		and BestsNote.said(rs) == "No threshold pace yet ${s} one effort sets it: stride test <id> 5k Read between samples."
		and (List.first(rs)).map_ok(|r| List.map(r.dots, |d| d.color)) == Ok([Theme.gold_c])
}
