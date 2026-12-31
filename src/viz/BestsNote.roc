import rr.Color
import Labels
import Marks
import Scene
import Theme
import Wrap

BestsNote :: [].{
	# ── a note on a missing or uncertain number ─────────────────────────────
	# Why a number is missing or how it was set, said as a card under a
	# table says it, wherever a view says it: under the power view's bests,
	# and under the trace's key while W' balance is on and none is known.
	# One status line in the bright ink behind a dot in the verdict's colour
	# (teal set, gold needs attention, grey not used, the health tab's
	# verdicts), at most two bullets in the muted ink, why and then what
	# would set it, and last, in the faint ink, a note on how the numbers
	# were read from the recording. A view whose status stands elsewhere, as
	# the trace's key item does, gives an empty one and the note starts at
	# its bullets. The words are the engine's and the view's own sentences
	# split at their seams, never new ones. In a bullet or the data note a
	# command the engine marks with backticks, and a value (a time like 6:40,
	# or a number with its unit, 247 W or 3.1 kJ), are drawn in the data
	# face; the rest in the prose face. Everything here lays the note out in
	# rows, each row one line, so a card that has no room for all of them
	# scrolls whole lines, and a view that cannot scroll keeps each bullet to
	# a few lines (Lines). `texts` and `shapes` draw the rows, so every view
	# draws a note the same way.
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
	# sentences, read with any stop after it: watts, kilojoules, a percent,
	# beats a minute, or a pace's distance after its slash
	unit : Str -> Bool
	unit = |t| {
		b = bare(t)
		b == "W" or b == "kJ" or b == "%" or b == "bpm" or (Str.starts_with(b, "/") and Str.count_utf8_bytes(b) > 1)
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
	# the unit after it, and that unit, in the data face; a number with any
	# other unit Wrap keeps beside one ("5 km") one prose word; every other
	# word in the prose face.
	words : Str -> List(Word)
	words = |s| closed(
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
								} else if number(t) and !(clock(t)) and List.contains(Wrap.unit_words, bare((List.get(toks, k + 1)) ?? "")) {
									{ out: List.append(acc.out, { text: "${t} ${(List.get(toks, k + 1)) ?? ""}", face: Prose }), skip: Bool.True }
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
		),
	)

	# A word of closing marks alone, the ")," after a command, joined to the
	# command before it, so it stands against the command and never opens a
	# line.
	closed : List(Word) -> List(Word)
	closed = |ws|
		List.fold(
			ws,
			[],
			|acc, w|
				match List.last(acc) {
					Ok(l) if l.face == Data and w.face == Prose and marks_only(w.text) => List.append(List.drop_last(acc, 1), { ..l, text: "${l.text}${w.text}" })
					_ => List.append(acc, w)
				},
		)

	marks_only : Str -> Bool
	marks_only = |t| t != "" and List.all(Str.to_utf8(t), |b| b == 41 or b == 44 or b == 46 or b == 58 or b == 59)

	# a word with its width at the size it is drawn at
	Sized : { text : Str, face : Scene.Face, w : F32 }

	# A note's words measured once, at their sizes, with the room a space
	# takes at each size and the width of the "..." that ends a cut bullet:
	# a card lays the note out at several widths while it weighs its
	# arrangements, and wrapping by these widths measures nothing again.
	Measured : { note : Note, status : List(Sized), bullets : List(List(Sized)), data : List(Sized), gaps : { status : F32, bullet : F32, data : F32 }, dots : F32 }

	measured : Scene.Measure, Note -> Measured
	measured = |measure, note| {
		sized = |s, size| List.map(words(s), |w| { text: w.text, face: w.face, w: measure(w.text, size, w.face) })
		{
			note,
			status: sized(note.status, status_size),
			bullets: List.map(List.take_first(note.bullets, most_bullets), |b| sized(b, bullet_size)),
			data: if (note.data == "") [] else sized(note.data, data_size),
			gaps: { status: space_w(measure, status_size), bullet: space_w(measure, bullet_size), data: space_w(measure, data_size) },
			dots: measure("...", bullet_size, Prose),
		}
	}

	# the room a space between two words takes, as the face lays a line out:
	# what "x x" measures past two of "x", so a line's width is its words'
	# widths and a gap between each two
	space_w : Scene.Measure, F32 -> F32
	space_w = |measure, size| measure("x x", size, Prose) - 2.0 * measure("x", size, Prose)

	# The least room between a word and the next where the face changes: the
	# window's measure of a space between letters can come out narrower than
	# the space a face draws, and a value or a command then runs into the
	# prose beside it.
	face_gap : F32
	face_gap = 6.0

	# the room between two neighbouring words on a line
	between : F32, Sized, Sized -> F32
	between = |gap, a, b| if (a.face == b.face) gap else F32.max(gap, face_gap)

	# a line's words as runs: neighbours of one face joined by a space, each
	# run past the one before it by the room between two faces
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
		(List.fold(merged, { x: 0.0, out: [] }, |acc, r| { x: acc.x + r.w + F32.max(gap, face_gap), out: List.append(acc.out, { text: r.text, face: r.face, x: acc.x, w: r.w }) })).out
	}

	# a line's width: where its last run ends
	width : List(Run) -> F32
	width = |rs|
		match List.last(rs) {
			Ok(r) => r.x + r.w
			Err(_) => 0.0
		}

	# Words wrapped to `room`: each line takes the most words that fit, a
	# command wider than the room breaks between its own words (parts), and
	# any other word wider than it stands on a line alone. Nothing is cut:
	# every word is on some line.
	lines_of : List(Sized), F32, F32 -> List(List(Run))
	lines_of = |ws, gap, room| List.map(groups_of(ws, gap, room), |l| runs_of(l, gap))

	# a command in pieces that fit `room`, each the most of its words that do:
	# the data face draws every character one width, so a piece is as wide as
	# its share of the characters; a word of its own wider than the room is
	# cut where the room ends
	parts : Sized, F32 -> List(Sized)
	parts = |w, room| {
		each = w.w / U64.to_f32(U64.max(chars(w.text), 1))
		wide = |t| U64.to_f32(chars(t)) * each
		most = U64.max(F32.to_u64_try(room / each) ?? 1, 1)
		pieces = List.fold(
			List.join(List.map(Str.split_on(w.text, " "), |t| if (wide(t) <= room) [t] else sliced(t, most))),
			[],
			|acc, t|
				match List.last(acc) {
					Ok(l) if wide("${l} ${t}") <= room => List.append(List.drop_last(acc, 1), "${l} ${t}")
					_ => List.append(acc, t)
				},
		)
		List.map(pieces, |t| { ..w, text: t, w: wide(t) })
	}

	# a text's characters: its bytes but the ones that continue a character
	chars : Str -> U64
	chars = |t| List.len(List.drop_if(Str.to_utf8(t), |b| b >= 128 and b < 192))

	# a text in runs of at most `n` characters
	sliced : Str, U64 -> List(Str)
	sliced = |t, n| {
		done = List.fold(
			Str.to_utf8(t),
			{ out: [], cur: [], k: 0.U64 },
			|acc, b|
				if (b >= 128 and b < 192) { ..acc, cur: List.append(acc.cur, b) }
				else if (acc.k == n) { out: List.append(acc.out, Str.from_utf8_lossy(acc.cur)), cur: [b], k: 1 }
				else { ..acc, cur: List.append(acc.cur, b), k: acc.k + 1 },
		)
		if (List.is_empty(done.cur)) done.out else List.append(done.out, Str.from_utf8_lossy(done.cur))
	}

	groups_of : List(Sized), F32, F32 -> List(List(Sized))
	groups_of = |ws, gap, room| {
		done = List.fold(
			List.join(List.map(ws, |w| if (w.face == Data and w.w > room) parts(w, room) else [w])),
			{ lines: [], cur: [], w: 0.0 },
			|acc, w|
				match List.last(acc.cur) {
					Err(_) => { ..acc, cur: [w], w: w.w }
					Ok(l) if acc.w + between(gap, l, w) + w.w <= room => { ..acc, cur: List.append(acc.cur, w), w: acc.w + between(gap, l, w) + w.w }
					Ok(_) => { lines: List.append(acc.lines, acc.cur), cur: [w], w: w.w }
				},
		)
		if (List.is_empty(done.cur)) done.lines else List.append(done.lines, done.cur)
	}

	# How many lines a bullet may take: every one in a card that scrolls,
	# at most a few where the rows push a plot down instead.
	Lines : [All, AtMost(U64)]

	# A bullet's lines kept to `lines`: past the last kept line the bullet is
	# cut, that line keeping the words that fit before a "..." `dots` wide,
	# its last word's closing stop dropped; a line of one word keeps it.
	kept : List(List(Sized)), Lines, F32, F32, F32 -> List(List(Sized))
	kept = |ls, lines, gap, room, dots|
		match lines {
			AtMost(n) if List.len(ls) > n and n > 0 => {
				head = List.take_first(ls, n)
				List.append(List.drop_last(head, 1), cut((List.last(head)) ?? [], gap, room, dots))
			}
			_ => ls
		}

	cut : List(Sized), F32, F32, F32 -> List(Sized)
	cut = |ws, gap, room, dots|
		if List.len(ws) > 1 and width(runs_of(ws, gap)) + dots > room {
			cut(List.drop_last(ws, 1), gap, room, dots)
		} else {
			match List.last(ws) {
				Ok(l) => List.append(List.drop_last(ws, 1), { ..l, text: "${bare(l.text)}...", w: l.w + dots })
				Err(_) => ws
			}
		}

	# a sentence wrapped to `room` at `size`
	wrap : Scene.Measure, Str, F32, F32 -> List(List(Run))
	wrap = |measure, s, size, room| lines_of(List.map(words(s), |w| { text: w.text, face: w.face, w: measure(w.text, size, w.face) }), space_w(measure, size), room)

	# a wrapped line as a row's texts, `x` in from the note's left edge
	texts_of : List(Run), F32, F32, Color.Rgba, F32 -> List(Text)
	texts_of = |rs, size, x, color, dy| List.map(rs, |r| { text: r.text, face: r.face, size, color, x: x + r.x, dy })

	# The note as rows `w` wide: the status, its dot on its first line; each
	# bullet's lines, a dot on its first, as many as `lines` lets it take;
	# then the data note's lines. A row that opens a bullet or the data note
	# carries the gap above it. An empty status or data note gives no row.
	rows : Scene.Measure, Note, F32, Lines -> List(Row)
	rows = |measure, note, w, lines| rows_at(measured(measure, note), w, lines)

	rows_at : Measured, F32, Lines -> List(Row)
	rows_at = |m, w, lines| {
		status = List.map_with_index(
			lines_of(m.status, m.gaps.status, w - status_indent),
			|l, i| {
				dots = if (i == 0) [{ x: 4.0, dy: status_size / 2.0 + 1.0, r: 4.0, color: tone_c(m.note.tone) }] else []
				{ texts: texts_of(l, status_size, status_indent, Theme.ink, 0.0), dots, h: status_pitch }
			},
		)
		room = w - bullet_indent
		bullets = List.join(
			List.map(
				m.bullets,
				|b| List.map_with_index(
					kept(groups_of(b, m.gaps.bullet, room), lines, m.gaps.bullet, room, m.dots),
					|ws, i| {
						top = if (i == 0) bullet_gap else 0.0
						dots = if (i == 0) [{ x: 3.0, dy: top + bullet_size / 2.0 + 1.0, r: 1.5, color: Theme.ink_faint }] else []
						{ texts: texts_of(runs_of(ws, m.gaps.bullet), bullet_size, bullet_indent, Theme.ink_muted, top), dots, h: bullet_pitch + top }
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

	# a row and the y its top is drawn at
	Placed : { row : Row, y : F32 }

	# The rows' runs, each in its face, size and ink at its place on its row,
	# the note's left edge at `x`, clipped to `region`.
	texts : Scene.Measure, List(Placed), F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	texts = |measure, ps, x, region| List.join(List.map(ps, |p| List.map(p.row.texts, |t| Scene.fixed(measure, { text: t.text, size: t.size, color: t.color, face: t.face, prep: Fresh }, { x: x + t.x, y: p.y + t.dy, align: Left }, region))))

	# the rows' dots, the note's left edge at `x`
	shapes : List(Placed), F32 -> List(Marks.Shape)
	shapes = |ps, x| List.join(List.map(ps, |p| List.join(List.map(p.row.dots, |d| Marks.disc({ x: x + d.x, y: p.y + d.dy }, d.r, d.color)))))
}

# a sentence is raised and stopped, but a command or a stop it ends on
# is kept
expect BestsNote.sentence("one 20-minute effort sets it, or a marked test: `stride mark <id> 5k`") == "One 20-minute effort sets it, or a marked test: `stride mark <id> 5k`"
	and BestsNote.sentence("best 20 minutes 96 W") == "Best 20 minutes 96 W."
	and BestsNote.sentence("Set by your test on 10-27.") == "Set by your test on 10-27."

# a command between backticks is one data word; a clock, a value and its
# unit are data; a duration's number and a date stay prose
expect {
	ws = BestsNote.words("Best 20 minutes 6:40 /mi, with 0:00 above zone 3 at most, 96 W; a marked test: `stride mark <id> 5k`")
	data = List.map(List.keep_if(ws, |w| w.face == Data), |w| w.text)
	data == ["6:40 /mi,", "0:00", "96 W;", "stride mark <id> 5k"]
		and List.any(ws, |w| w.text == "20" and w.face == Prose)
		and (List.map(BestsNote.words("set on 10-27"), |w| w.face)) == [Prose, Prose, Prose]
		and List.map(List.keep_if(BestsNote.words("did 3.1 kJ more than the 7.8 kJ of W′"), |w| w.face == Data), |w| w.text) == ["3.1 kJ", "7.8 kJ"]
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
	note = { status: "No threshold pace yet", tone: Attention, bullets: [s, "one effort sets it: `stride mark <id> 5k`", "a third"], data: "Read between samples." }
	rs = BestsNote.rows(m, note, 300.0, All)
	List.all([60.0, 120.0, 240.0, 1000.0], whole)
		and BestsNote.said(rs) == "No threshold pace yet ${s} one effort sets it: stride mark <id> 5k Read between samples."
		and (List.first(rs)).map_ok(|r| List.map(r.dots, |d| d.color)) == Ok([Theme.gold_c])
}

# a command wider than the room breaks between its words, each piece inside
# the room, and reads whole across its lines; one that fits stays whole
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	s = "a best sets it: `stride tell swim 400m/8:10,200m/3:50`"
	texts = |room| List.map(BestsNote.wrap(m, s, 13.0, room), |l| Str.join_with(List.map(l, |r| r.text), " "))
	List.all(BestsNote.wrap(m, s, 13.0, 160.0), |l| BestsNote.width(l) <= 160.0)
		and Str.join_with(texts(160.0), " ") == "a best sets it: stride tell swim 400m/8:10,200m/3:50"
		and List.contains(texts(300.0), "stride tell swim 400m/8:10,200m/3:50")
}

# the marks that close a command stand against it and never open a line,
# and a word of a command wider than the room is cut inside it, by whole
# characters
expect {
	m = |s, size, _face| U64.to_f32(BestsNote.chars(s)) * size * 0.5
	s = "told to stride (with your own numbers: `stride tell run 5k/25:00`), settles it"
	lines = |t, room| List.map(BestsNote.wrap(m, t, 13.0, room), |l| Str.join_with(List.map(l, |r| r.text), " "))
	inside = |t, room| List.all(BestsNote.wrap(m, t, 13.0, room), |l| BestsNote.width(l) <= room)
	List.all([90.0, 120.0, 160.0, 240.0, 400.0], |room| !(List.any(lines(s, room), |l| Str.starts_with(l, ")") or Str.starts_with(l, ","))) and inside(s, room))
		and Str.contains(Str.join_with(lines(s, 400.0), " "), "5k/25:00), settles it")
		and inside("`stride tell swim 400m/8:10,200m/3:50`", 60.0)
		and Str.join_with(lines("`été·été·été`", 26.0), "") == "été·été·été"
}

# A bullet kept to at most two lines takes two where it would run longer,
# the second ending in "..." and inside the room, its first line as it
# wraps uncut; a bullet that fits is not cut; an empty status gives no row
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	long = "Best 20 minutes 6:40 /mi, with 0:00 above zone 3 at most; a threshold pace needs 5:00 there in one of them"
	note = { status: "", tone: Unused, bullets: [long, "a test"], data: "" }
	cut = BestsNote.rows(m, note, 200.0, AtMost(2))
	whole = BestsNote.rows(m, note, 200.0, All)
	texts = |r| List.map(r.texts, |t| t.text)
	last = (List.get(cut, 1)) ?? { texts: [], dots: [], h: 0.0 }
	List.len(whole) > 3 and List.len(cut) == 3
		and (List.first(cut)).map_ok(texts) == (List.first(whole)).map_ok(texts)
		and Str.ends_with(BestsNote.said([last]), "...")
		and List.all(last.texts, |t| t.x + m(t.text, t.size, t.face) <= 200.0)
		and (List.last(cut)).map_ok(texts) == Ok(["a test"])
		and List.all(cut, |r| !(List.any(r.dots, |d| d.r > 2.0)))
}

# where the face changes a run starts at least face_gap past the one
# before it, even under a measure whose space is narrower
expect {
	tight = |s, size, _face| if (s == "x x") 2.0 * size * 0.5 + 1.0 else U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	rs = BestsNote.wrap(tight, "set one, `stride mark <id> cp3-12`", 13.0, 1000.0)
	line = (List.first(rs)) ?? []
	match line {
		[a, b] => a.face == Prose and b.face == Data and (b.x - (a.x + a.w) - BestsNote.face_gap).abs() < 0.01
		_ => Bool.False
	}
}
