import core.Units
import Scene

Wrap :: [].{
	# Word wrap for the window's prose. A card or a cell has a width in
	# monospace columns; a string longer than that wraps into more lines and,
	# past the lines its view budgeted, ends in an ellipsis. The surfaces that
	# wrap or cut the athlete's own words (activity names in the form board's
	# card, its event tile and the table's session column, the coach's
	# prescription in the plan card) go through here, so one rule decides
	# what gets cut.

	# greedy word wrap: every line at most n bytes, except a single code
	# point wider than n, which is taken whole so the split makes progress.
	# Words are kept whole where they fit and split at a code point boundary
	# where they do not, so a device-written token with no spaces still
	# stays inside its column. Bytes stand in for columns: a multi-byte name
	# wraps early, never past the edge. A run of spaces is one separator, and
	# a leading or trailing run is dropped. A number keeps its unit and a
	# date stays whole as in to_room (phrases), where the phrase fits a line.
	wrap : Str, U64 -> List(Str)
	wrap = |s, n| {
		words = phrases(s)
		pieces = List.keep_if(List.join_map(words, |w| chunk(w, n)), |p| p != "")
		folded = List.fold(
			pieces,
			{ lines: [], cur: "" },
			|acc, w|
				if (acc.cur == "") { lines: acc.lines, cur: w }
				else if (Str.count_utf8_bytes(acc.cur) + 1 + Str.count_utf8_bytes(w) <= n) { lines: acc.lines, cur: "${acc.cur} ${w}" }
				else { lines: List.append(acc.lines, acc.cur), cur: w },
		)
		if (folded.cur == "") folded.lines else List.append(folded.lines, folded.cur)
	}

	# a word as pieces of at most n bytes, each ending on a code point
	# boundary, except a first code point wider than n, which is taken whole;
	# n of 0 reads as 1 so the split always makes progress. The split can
	# leave an empty last piece, which wrap drops.
	chunk : Str, U64 -> List(Str)
	chunk = |w, n| {
		bytes = Str.to_utf8(w)
		step = if (n == 0) 1 else n
		if (List.len(bytes) <= step) [w]
		else {
			at0 = boundary(bytes, step)
			# a first code point wider than the budget is taken whole: a
			# line must carry at least one glyph to make progress
			at = if (at0 == 0) (first_point_len(bytes)) else at0
			List.prepend(chunk(Str.from_utf8_lossy(List.drop_first(bytes, at)), step), Str.from_utf8_lossy(List.take_first(bytes, at)))
		}
	}

	# the largest cut at or before `at`, an index into `bytes`, that does not
	# land inside a code point: a UTF-8 continuation byte has its top two
	# bits set to 10, so the cut backs off past every one of them, down to 0
	# when the first code point alone is wider than `at`
	boundary : List(U8), U64 -> U64
	boundary = |bytes, at|
		List.fold(
			List.map_with_index(List.repeat({}, at + 1), |_u, k| at - k),
			at + 1,
			|acc, i|
				if (acc != at + 1) acc
				else if (i == 0) 0
				else match List.get(bytes, i) {
					Ok(b) => if (b >= 128 and b < 192) acc else i
					Err(_) => i
				},
		)

	# the UTF-8 lead-byte table: a code point is 1 byte below 0x80, 2 below
	# 0xE0, 3 below 0xF0, else 4
	first_point_len : List(U8) -> U64
	first_point_len = |bytes|
		match List.first(bytes) {
			Ok(b) => if (b < 128) 1 else if (b < 224) 2 else if (b < 240) 3 else 4
			Err(_) => 1
		}

	# monospace columns that fit a span of pixels at the given glyph advance;
	# floors at 24 so a tiny window still wraps instead of over-packing
	cols_for : F32, F32 -> U64
	cols_for = |px, adv|
		match F32.to_u64_try((px / adv).max(24.0)) {
			Ok(c) => c
			Err(_) => 24
		}

	# A line of prose to a width in pixels: whole when the measure says it
	# fits, else greedy word wrap, each line the most words that fit, a word
	# wider than the width alone on its line. Bytes cannot stand in for width
	# in a proportional face, so the caller's measure decides.
	to_width : Str, F32, (Str -> F32) -> List(Str)
	to_width = |s, room, width|
		if width(s) <= room {
			[s]
		} else {
			words = List.keep_if(Str.split_on(s, " "), |w| w != "")
			folded = List.fold(
				words,
				{ lines: [], cur: "" },
				|acc, w|
					if (acc.cur == "") { lines: acc.lines, cur: w }
					else if (width("${acc.cur} ${w}") <= room) { lines: acc.lines, cur: "${acc.cur} ${w}" }
					else { lines: List.append(acc.lines, acc.cur), cur: w },
			)
			if (folded.cur == "") folded.lines else List.append(folded.lines, folded.cur)
		}

	# the wrapped lines, at most k of them. Past the cap the last kept line
	# is cut on a code point boundary and ends in "...", still within its
	# columns when there are at least three, so the reader sees as much of
	# the text as the view has room for and knows there is more. k of 0
	# reads as 1: a view always gets at least the one line it draws.
	fit : Str, U64, U64 -> List(Str)
	fit = |s, cols, k| {
		lines = wrap(s, cols)
		keep = if (k == 0) 1 else k
		if (List.len(lines) <= keep) lines
		else {
			kept = List.take_first(lines, keep)
			last = match List.last(kept) {
				Ok(l) => l
				Err(_) => ""
			}
			# bytes the last line may keep beside the three-dot tail: its
			# leading phrases that fit, so a number keeps its unit, else a cut
			# at a code point when its first phrase alone is too wide
			room = if (cols > 3) (cols - 3) else 0
			lb = Str.to_utf8(last)
			whole = List.fold(
				phrases(last),
				{ out: "", open: Bool.True },
				|st, p| {
					next = if (st.out == "") p else "${st.out} ${p}"
					if (st.open and Str.count_utf8_bytes(next) <= room) { out: next, open: Bool.True } else { ..st, open: Bool.False }
				},
			)
			cut = if (List.len(lb) <= room) last else if (whole.out != "") whole.out else Str.from_utf8_lossy(List.take_first(lb, boundary(lb, room)))
			List.append(List.drop_last(kept, 1), "${cut}...")
		}
	}

	# ── text fitted to a width, in the faces the window draws ─────────────
	# No note is cut with three dots: a text too wide for its room wraps
	# between words, each line taking the most words that fit. A date stays
	# whole on its line ("Fri 25 Dec", "31 Dec 2025"), a number stays with
	# its unit ("18 kg", "565.7 / h", "7:10 /km"), and a word wider than the
	# room alone is broken where the room ends. A list wraps between its
	# items (items), each kept whole where it fits.
	to_room : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	to_room = |measure, s, size, face, room| if (measure(s, size, face) <= room) (if (Str.trim(s) == "") [] else [Str.trim(s)]) else wrap_phrases(measure, phrases(s), size, face, room)

	# a list's items, ", " between them, wrapped between items, each kept on
	# one line where it fits
	items : Scene.Measure, List(Str), F32, Scene.Face, F32 -> List(Str)
	items = |measure, xs, size, face, room| {
		n = List.len(xs)
		if (n == 0) [] else items_of(measure, xs, size, face, room)
	}

	items_of : Scene.Measure, List(Str), F32, Scene.Face, F32 -> List(Str)
	items_of = |measure, xs, size, face, room| {
		n = List.len(xs)
		ps = List.map_with_index(xs, |x, i| if (i + 1 < n) "${x}," else x)
		whole = Str.join_with(ps, " ")
		if (measure(whole, size, face) <= room) [whole] else wrap_phrases(measure, ps, size, face, room)
	}

	# the same, with each of `units` (runs of words, "press U") kept on one
	# line as a date is
	keeping : Scene.Measure, Str, F32, Scene.Face, F32, List(Str) -> List(Str)
	keeping = |measure, s, size, face, room, units|
		if Str.is_empty(s) {
			[]
		} else if measure(s, size, face) <= room {
			[s]
		} else {
			wrap_phrases(measure, joined(kept_together(List.keep_if(Str.split_on(s, " "), |w| w != ""), List.map(units, |u| List.keep_if(Str.split_on(u, " "), |w| w != "")))), size, face, room)
		}

	# phrases with every run that spells one of `units` joined into one
	kept_together : List(Str), List(List(Str)) -> List(Str)
	kept_together = |ps, units|
		(
			List.fold(
				ps,
				{ out: [], skip: 0, i: 0 },
				|st, p|
					if st.skip > 0 {
						{ ..st, skip: st.skip - 1, i: st.i + 1 }
					} else {
						match List.find_first(units, |u| !(List.is_empty(u)) and List.sublist(ps, { start: st.i, len: List.len(u) }) == u) {
							Ok(u) => { out: List.append(st.out, Str.join_with(u, " ")), skip: List.len(u) - 1, i: st.i + 1 }
							Err(_) => { out: List.append(st.out, p), skip: 0, i: st.i + 1 }
						}
					},
			)
		).out

	# the same over phrases given whole, each kept on one line where it fits
	wrap_phrases : Scene.Measure, List(Str), F32, Scene.Face, F32 -> List(Str)
	wrap_phrases = |measure, ps, size, face, room| {
		last = List.fold(
			ps,
			{ done: [], cur: "" },
			|acc, w|
				if (acc.cur == "") { ..acc, cur: w }
				else if (measure("${acc.cur} ${w}", size, face) <= room) { ..acc, cur: "${acc.cur} ${w}" }
				else { done: List.append(acc.done, acc.cur), cur: w },
		)
		lines = if (last.cur == "") last.done else List.append(last.done, last.cur)
		List.join(List.map(lines, |l| if (measure(l, size, face) <= room) [l] else broken(measure, l, size, face, room)))
	}

	# a line wider than its room broken into pieces that fit, each the
	# longest run of whole characters that does
	broken : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	broken = |measure, s, size, face, room| {
		b = Str.to_utf8(s)
		n = fitting(measure, b, List.len(b), size, face, room)
		if (n == 0 or n >= List.len(b)) [s] else List.prepend(broken(measure, Str.from_utf8_lossy(List.drop_first(b, n)), size, face, room), Str.from_utf8_lossy(List.take_first(b, n)))
	}

	fitting : Scene.Measure, List(U8), U64, F32, Scene.Face, F32 -> U64
	fitting = |measure, b, n, size, face, room|
		if n <= first_point_len(b) {
			first_point_len(b)
		} else {
			match Str.from_utf8(List.take_first(b, n)) {
				Ok(t) if measure(t, size, face) <= room => n
				_ => fitting(measure, b, n - 1, size, face, room)
			}
		}

	# a text's words, a date's weekday, day, month and year joined into one
	# phrase so it never breaks across lines, and a number with its unit
	phrases : Str -> List(Str)
	phrases = |s| joined(List.keep_if(Str.split_on(s, " "), |w| w != ""))

	# pieces with each that continues the one before it (joins) joined to it
	joined : List(Str) -> List(Str)
	joined = |words| {
		List.fold(
			words,
			[],
			|acc, w|
				match List.last(acc) {
					Ok(p) if joins(p, w) => List.append(List.drop_last(acc, 1), "${p} ${w}")
					_ => List.append(acc, w)
				},
		)
	}

	# whether a word continues the phrase before it: a date (a day of the
	# month after a weekday, a month after a day, a year after a month), or a
	# number's unit (a unit word or a slash after a number, a word after a
	# slash that follows one), or a word that opens with a stop or a closing
	# bracket, which never starts a line
	joins : Str, Str -> Bool
	joins = |p, w| {
		last = (List.last(Str.split_on(p, " "))) ?? ""
		bare = Str.drop_suffix(Str.drop_suffix(w, ","), ")")
		weekday = List.contains(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], last)
		month = List.contains(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], Str.drop_suffix(bare, ","))
		is_day = |t| (U64.from_str(t) ?? 0) >= 1 and (U64.from_str(t) ?? 0) <= 31 and Str.count_utf8_bytes(t) <= 2
		is_year = |t| Str.count_utf8_bytes(t) == 4 and (U64.from_str(t) ?? 0) >= 1900
		last_month = List.contains(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], last)
		number = |t| List.any(Str.to_utf8(t), |b| b >= '0' and b <= '9') and !(Str.ends_with(t, ",")) and !(Str.ends_with(t, ";"))
		ps = Str.split_on(p, " ")
		before = if (List.len(ps) >= 2) ((List.get(ps, List.len(ps) - 2)) ?? "") else ""
		unit = number(last) and (List.contains(unit_words, Str.drop_suffix(Str.drop_suffix(Str.drop_suffix(bare, "."), ";"), ":")) or Str.starts_with(w, "/"))
		after_slash = last == "/" and number(before)
		stop = List.any([",", ";", ":", ")"], |c| Str.starts_with(w, c)) and p != ""
		(weekday and is_day(bare)) or (is_day(last) and month) or (last_month and is_year(bare)) or unit or after_slash or stop
	}

	# the words a number keeps beside it
	unit_words : List(Str)
	unit_words = List.concat([Units.dist_unit(Metric), Units.dist_unit(Imperial)], ["kg", "lb", "m", "s", "min", "h", "W", "bpm", "rpm", "spm", "%", "t", "kJ", "kcal", "load"])
}

expect Wrap.wrap("", 10) == []
# a line that fits stays whole; one that does not breaks between words at
# the width the measure gives, a word wider than it alone on its line
expect {
	w = |s| U64.to_f32(Str.count_utf8_bytes(s)) * 10.0
	Wrap.to_width("one two three", 130.0, w) == ["one two three"] and Wrap.to_width("one two three", 70.0, w) == ["one two", "three"] and Wrap.to_width("a supercalifragilistic b", 50.0, w) == ["a", "supercalifragilistic", "b"]
}
expect Wrap.wrap("one two three", 30) == ["one two three"]
expect Wrap.wrap("one two three", 7) == ["one two", "three"]
expect Wrap.wrap("abcdefghijkl", 5) == ["abcde", "fghij", "kl"]
expect Wrap.wrap("aa supercalifragilistic", 10) == ["aa", "supercalif", "ragilistic"]
expect Wrap.wrap("one  two ", 4) == ["one", "two"]
expect Wrap.wrap("Tréning à vélo", 5) == ["Trén", "ing", "à", "vélo"]
expect Wrap.cols_for(240.0, 6.7) == 35
expect Wrap.cols_for(220.0, 6.7) == 32
expect Wrap.cols_for(10.0, 6.7) == 24
expect Wrap.fit("one two three four", 9, 4) == ["one two", "three", "four"]
expect Wrap.fit("one two three four", 9, 2) == ["one two", "three..."]
expect Wrap.fit("one two three four", 9, 0) == ["one tw..."]
expect Wrap.fit("Maybe overtraining time trial", 24, 1) == ["Maybe overtraining ti..."]
expect Wrap.fit("supercalifragilistic", 10, 1) == ["superca..."]
expect Wrap.fit("abcdeéf ghij", 9, 1) == ["abcde..."]
expect Wrap.fit("a b", 2, 1) == ["..."]

# a number keeps its unit on the athlete's own words too, cut or not: no
# line opens with the unit its number left behind
expect Wrap.wrap("3 x 12 min at threshold", 7) == ["3 x", "12 min", "at", "threshold"] and Wrap.fit("3 x 12 min at threshold, 2 min easy", 10, 2) == ["3 x 12 min", "at..."] and Wrap.fit("ride 45 min steady", 12, 1) == ["ride..."]

# A note wraps at a word and keeps a number with its unit, a slash and its
# word included; a date stays whole; a list wraps between its items, each
# kept whole; and a text that fits is one line
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	Wrap.to_room(m, "fitness 565.7 / h over the season", 11.0, Data, 72.0) == ["fitness", "565.7 / h", "over the", "season"]
		and Wrap.to_room(m, "heaviest 25 kg on 3 Nov", 11.0, Data, 90.0) == ["heaviest 25 kg", "on 3 Nov"]
		and List.all(Wrap.to_room(m, "threshold pace 7:40 /mi from your best", 11.0, Data, 80.0), |l| !(Str.starts_with(l, "/mi")))
		and Wrap.items(m, ["by sport: cycling 8.4 / 11.2", "running 6.1 / 8.2", "yoga 2.4 / 7.2"], 11.0, Data, 210.0) == ["by sport: cycling 8.4 / 11.2,", "running 6.1 / 8.2, yoga 2.4 / 7.2"]
		and Wrap.items(m, ["a", "b"], 11.0, Data, 200.0) == ["a, b"]
		and Wrap.to_room(m, "short", 11.0, Data, 200.0) == ["short"]
}

# Every wrap holds at its edges: an empty text and an empty list give no
# line, one word that fits is one line, a word wider than the room breaks
# at a code point and never inside one, and a list of one item is that item
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	Wrap.to_room(m, "", 11.0, Data, 100.0) == []
		and Wrap.items(m, [], 11.0, Data, 100.0) == []
		and Wrap.items(m, ["only"], 11.0, Data, 100.0) == ["only"]
		and Wrap.to_room(m, "one", 11.0, Data, 100.0) == ["one"]
		and Wrap.to_room(m, "abcdefgh", 11.0, Data, 30.0) == ["abcde", "fgh"]
		and Wrap.to_room(m, "\u(E9)\u(E9)\u(E9)", 11.0, Data, 1.0) == ["\u(E9)", "\u(E9)", "\u(E9)"]
		and Wrap.keeping(m, "", 11.0, Data, 100.0, ["press U"]) == []
}

# a load stays with its number, as a plan's row writes it
expect List.contains(Wrap.phrases("Ride - 45 min, 60 load"), "60 load") and List.contains(Wrap.phrases("Ride - 45 min, 60 load"), "45 min,")

# a word that opens with a stop or a closing bracket stays on the line of
# the word before it, so no line starts with one
expect Wrap.phrases("your age of 40 , = 180 bpm ; zone 4 ) next") == ["your", "age", "of", "40 ,", "=", "180 bpm ;", "zone", "4 )", "next"]
expect Wrap.phrases(", first") == [",", "first"]
