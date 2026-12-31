import core.Fmt
import core.Races
import core.Say
import core.Sports
import core.Units
import Db
import Heat
import Labels
import Scene
import Theme
import Wrap

CareerRaces :: [].{
	# ── the fastest time over each race distance, across the career ──────
	# A career page of its own for the running family, beside its other
	# pages on the kind control, wherever the engine stored a best for a run
	# of the population `stride pace-curve N Run` reads by default
	# (Db.load_race_bests!). It lists each distance the athlete's units
	# show (core Races.shown) with its fastest time over the whole history,
	# that time as a pace in the athlete's units, the day of the run it lies
	# in and that run's whole distance; a distance no run covered says so
	# in words, so a beginner who has never run 5 km reads the distances
	# she has run and "not run yet" for the rest. The table stands in the
	# chart's card where the other pages draw their panels, under the cards
	# and over the sports strip, as on every page.

	# the page's kind on the career's list of pages, which no threshold
	# kind and no work page's kind (CareerWork.prefix) is
	kind : Str
	kind = "races"

	is_races : Str -> Bool
	is_races = |k| k == kind

	# the page's segment on the kind control, short enough that the
	# running family's three segments stay inside a pane beside the coach
	chip_word : Str
	chip_word = "races"

	# The page, for the running family, when any distance holds a best; an
	# athlete with no such run has none.
	pages : List(Db.RaceBest) -> List(Db.SpineFam)
	pages = |bests| if (List.is_empty(bests)) [] else [{ fam: Sports.canonical(Db.race_sport), kind, months: 0 }]

	# ── the rows ─────────────────────────────────────────────────────────
	# One row per distance shown, shortest first: its name, and with a best
	# its time, its pace with the unit after it, the day and the run's
	# distance; without one, `known` false, the cells after the name empty,
	# and `word` why it has no time (core Races.untimed_words).
	Row : { name : Str, time : Str, pace : Str, date : Str, run : Str, known : Bool, word : Str }

	rows : [Metric, Imperial], List(Db.RaceBest) -> List(Row)
	rows = |units, bests|
		List.map(
			Races.shown(units),
			|d|
				match List.find_first(bests, |b| b.distance == d.key) {
					Ok(b) if b.status == "timed" and b.secs > 0.0 => { name: Races.name(d.key), time: Races.time_str(b.secs), pace: pace_words(units, d.metres, b.secs), date: day_words(b.day), run: dist_words(units, b.run_m), known: Bool.True, word: "" }
					Ok(b) => { name: Races.name(d.key), time: "", pace: "", date: "", run: "", known: Bool.False, word: Races.untimed_words(b.status, "${Fmt.hundredths((Units.dist_value(units, b.run_m) * 100.0).round_to_i64_try().ok_or(0))} ${Units.dist_unit(units)}") }
					Err(_) => { name: Races.name(d.key), time: "", pace: "", date: "", run: "", known: Bool.False, word: not_run }
				},
		)

	# what a distance no run came near reads
	not_run : Str
	not_run = Races.untimed_words("not_run", "")

	# a best's pace in the athlete's units, the unit after it: "5:00 /km"
	pace_words : [Metric, Imperial], F64, F64 -> Str
	pace_words = |units, metres, secs| "${Units.pace_from_speed(units, metres / secs)} ${Sports.pace_label_for(units, Db.race_sport)}"

	# a day, YYYY-MM-DD, as the page says it: "3 May 2026"
	day_words : Str -> Str
	day_words = |day| {
		bytes = Str.to_utf8(day)
		num = |from, n| (I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(bytes, from), n)))) ?? 0
		month = (List.get(Heat.month_names, I64.to_u64_try(num(5, 2) - 1) ?? 0)) ?? ""
		"${I64.to_str(num(8, 2))} ${month} ${Str.from_utf8_lossy(List.take_first(bytes, 4))}"
	}

	# a run's distance in the athlete's unit to a tenth: "12.1 km"
	dist_words : [Metric, Imperial], F64 -> Str
	dist_words = |units, m| "${Fmt.tenths(Fmt.tenths_of(Units.dist_value(units, m)))} ${Units.dist_unit(units)}"

	# ── the table ────────────────────────────────────────────────────────
	# Its columns, left to right: the distance, written from the table's
	# left edge, then the time, the pace, the day and the run's distance,
	# each ending at its right edge, col_gap after the widest cell or head
	# before it. Where the room is too narrow for every column, the run's
	# distance goes first, then the day, then the pace; the distance and
	# its time always stay. A distance not run writes its word from where
	# the time column starts.
	Col : { head : Str, cells : List(Str) }

	cols_of : List(Row) -> List(Col)
	cols_of = |rs| [
		{ head: "distance", cells: List.map(rs, |r| r.name) },
		# a distance without a time holds its word here, so the column is as
		# wide as the word it starts
		{ head: "time", cells: List.map(rs, |r| if (r.known) r.time else r.word) },
		{ head: "pace", cells: List.map(rs, |r| r.pace) },
		{ head: "date", cells: List.map(rs, |r| r.date) },
		{ head: "in a run of", cells: List.map(rs, |r| r.run) },
	]

	table_size : F32
	table_size = 13.0

	col_gap : F32
	col_gap = 24.0

	# a column's width: its widest cell or its head
	col_w : Scene.Measure, Col -> F32
	col_w = |measure, c| List.fold(c.cells, measure(c.head, table_size, Data), |a, s| F32.max(a, measure(s, table_size, Data)))

	# Each kept column's edge as offsets from the table's left: the first
	# column's left edge, every other's right edge, and the width the table
	# takes with them, the not-run word included.
	Edges : { xs : List(F32), w : F32 }

	edges : Scene.Measure, List(Col) -> Edges
	edges = |measure, cs| {
		ws = List.map(cs, |c| col_w(measure, c))
		first = (List.first(ws)) ?? 0.0
		folded = List.fold(List.drop_first(ws, 1), { at: first, xs: [0.0] }, |st, w| { at: st.at + col_gap + w, xs: List.append(st.xs, st.at + col_gap + w) })
		word = first + col_gap + measure(not_run, table_size, Data)
		{ xs: folded.xs, w: F32.max(folded.at, if (List.len(cs) > 1) word else 0.0) }
	}

	# the most columns, from five down to two, whose table fits `room`
	kept : Scene.Measure, List(Col), F32 -> List(Col)
	kept = |measure, cs, room| {
		fits = |n| (edges(measure, List.take_first(cs, n))).w <= room
		n = (List.find_first([5, 4, 3], fits)) ?? 2
		List.take_first(cs, n)
	}

	# ── the page's text ──────────────────────────────────────────────────
	# the table's title, naming the sport where there is room for it
	title_text : Str, Bool -> Str
	title_text = |word, narrow| if (narrow) "fastest time over each distance" else "fastest time over each distance - ${word}"

	# the line under the table: where a time comes from, what gives a
	# prediction and who reads it, in words an athlete acts on without a
	# terminal
	note_text : Str
	note_text = "Each time is the fastest stretch inside a run. A hard run (a quarter of it above zone 3) or a race you marked also predicts your times at nearby distances: ask the coach for them."

	# the note as a page says it: the predictions are the coach's to read
	# with a coach agent at hand, and the command that prints them in a
	# terminal without one
	note_said : Bool -> Str
	note_said = |agent| Say.coach_or(agent, note_text, Str.replace_each(note_text, ": ask the coach for them.", " - `stride pace-curve 90 Run` shows them."))

	# the room between the title's top and the column heads', between rows,
	# and between the note's lines
	head_drop : F32
	head_drop = 26.0

	row_pitch : F32
	row_pitch = 22.0

	row_least : F32
	row_least = 17.0

	note_size : F32
	note_size = 11.0

	note_pitch : F32
	note_pitch = 15.0

	# The page's texts inside the chart's card `card`, from `x0` to `x1` and
	# from `top` to `bot`: the title, the kept columns' heads in the faint
	# ink, each row's distance in the muted ink, its time in the bright ink
	# and the rest in the muted ink, or the not-run word in the faint ink,
	# the rows a row_pitch apart where the room holds them and closer down
	# to row_least where it does not; and under them the note, wrapped to
	# the table's room, the lines that fit above `bot`.
	texts : Scene.Measure, { units : [Metric, Imperial], bests : List(Db.RaceBest), word : Str, narrow : Bool, agent : Bool, x0 : F32, x1 : F32, top : F32, bot : F32 }, Labels.Rect -> List(Labels.Label(Scene.Item))
	texts = |measure, p, card| {
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, card)
		room = p.x1 - p.x0
		long_title = title_text(p.word, p.narrow)
		title = if (measure(long_title, 13.0, Prose) <= room) long_title else title_text(p.word, Bool.True)
		rs = rows(p.units, p.bests)
		cs = kept(measure, cols_of(rs), room)
		xs = (edges(measure, cs)).xs
		head_y = p.top + head_drop
		n = U64.to_f32(List.len(rs))
		pitch = F32.max(row_least, F32.min(row_pitch, (p.bot - head_y - table_size) / F32.max(n, 1.0)))
		cell = |c, i, y, color| {
			x = p.x0 + ((List.get(xs, i)) ?? 0.0)
			if (i == 0) fix(Scene.data(c, table_size, color), x, y, Left) else fix(Scene.data(c, table_size, color), x, y, Right)
		}
		heads = List.map_with_index(cs, |c, i| cell(c.head, i, head_y, Theme.ink_faint))
		body = List.join(
			List.map_with_index(
				rs,
				|r, k| {
					y = head_y + pitch * (U64.to_f32(k) + 1.0)
					name = cell(r.name, 0, y, Theme.ink_muted)
					if r.known {
						rest = List.map_with_index(List.drop_first(cs, 1), |c, j| cell((List.get(c.cells, k)) ?? "", j + 1, y, if (j == 0) Theme.ink else Theme.ink_muted))
						List.prepend(rest, name)
					} else {
						# the words stand in the time column, right-aligned to its edge
						# as a time would, or from the column's start where they are
						# wider than the room before that edge
						word_x = p.x0 + ((List.get(xs, 0)) ?? 0.0) + col_w(measure, (List.first(cs)) ?? { head: "", cells: [] }) + col_gap
						time_r = p.x0 + ((List.get(xs, 1)) ?? 0.0)
						if (List.len(cs) > 1 and time_r - measure(r.word, table_size, Data) >= word_x) [name, fix(Scene.data(r.word, table_size, Theme.ink_faint), time_r, y, Right)] else [name, fix(Scene.data(r.word, table_size, Theme.ink_faint), word_x, y, Left)]
					}
				},
			),
		)
		note_top = head_y + pitch * (n + 1.0) + 4.0
		lines = Wrap.to_width(note_said(p.agent), room, |t| measure(t, note_size, Data))
		fitting = List.keep_oks(List.map_with_index(lines, |l, i| { l, y: note_top + note_pitch * U64.to_f32(i) }), |x| if (x.y + note_size <= p.bot) Ok(x) else Err(Below))
		# the note shows whole or not at all
		note = if (List.len(fitting) == List.len(lines)) List.map(fitting, |x| fix(Scene.data(x.l, note_size, Theme.ink_faint), p.x0, x.y, Left)) else []
		List.join([[fix(Scene.prose(title, 13.0, Theme.ink), p.x0, p.top, Left)], heads, body, note])
	}
}

# a measure for the expects: every byte half the size wide
half : Str, F32, Scene.Face -> F32
half = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5

best_at : Str, F64, Str, F64 -> Db.RaceBest
best_at = |distance, secs, day, run_m| { distance, status: "timed", secs, day, run_m }

# A beginner who has run a kilometre, a mile and 5 km reads those, and the
# word for the rest; a metric athlete sees the kilometre, an imperial one
# the mile, each time with its pace in their unit, its day and its run.
expect {
	bs = [best_at("1k", 372.0, "2026-05-03", 5210.0), best_at("mile", 612.0, "2026-05-03", 5210.0), best_at("5k", 2040.0, "2026-06-14", 5400.0)]
	metric = CareerRaces.rows(Metric, bs)
	imperial = CareerRaces.rows(Imperial, bs)
	List.map(metric, |r| r.name) == [Races.name("1k"), "5K", "10K", "half marathon", "marathon"]
		and List.map(metric, |r| r.known) == [Bool.True, Bool.True, Bool.False, Bool.False, Bool.False]
		and List.map(imperial, |r| r.name) == ["1 mile", "5K", "10K", "half marathon", "marathon"]
		and List.first(metric) == Ok({ name: Races.name("1k"), time: "6:12", pace: "6:12 ${per_km}", date: "3 May 2026", run: "5.2 ${km}", known: Bool.True, word: "" })
		and List.first(imperial) == Ok({ name: "1 mile", time: "10:12", pace: "10:12 /mi", date: "3 May 2026", run: "3.2 mi", known: Bool.True, word: "" })
		and List.all(List.drop_first(metric, 2), |r| r.time == "" and r.pace == "" and r.date == "" and r.run == "")
}

# A marathon reads its hours, and its pace per kilometre
expect {
	rs = CareerRaces.rows(Metric, [best_at("marathon", 12660.0, "2025-10-12", 42400.0)])
	List.last(rs) == Ok({ name: "marathon", time: "3:31:00", pace: "5:00 ${per_km}", date: "12 Oct 2025", run: "42.4 ${km}", known: Bool.True, word: "" })
}

# The page exists for the running family when any distance holds a best,
# and an athlete without one has none.
expect CareerRaces.pages([]) == [] and CareerRaces.pages([best_at("1k", 300.0, "2026-01-02", 3000.0)]) == [{ fam: "Run", kind: "races", months: 0 }]
expect CareerRaces.is_races("races") and !(CareerRaces.is_races("none")) and !(CareerRaces.is_races("work/Run/"))

# A narrow room drops the run's distance first, then the day, then the
# pace, and keeps the distance and its time; every kept table fits.
expect {
	rs = CareerRaces.rows(Metric, [best_at("1k", 372.0, "2026-05-03", 5210.0), best_at("half", 7300.0, "2026-09-20", 21400.0)])
	cs = CareerRaces.cols_of(rs)
	heads = |room| List.map(CareerRaces.kept(half, cs, room), |c| c.head)
	full = (CareerRaces.edges(half, cs)).w
	heads(full) == ["distance", "time", "pace", "date", "in a run of"]
		and heads(full - 1.0) == ["distance", "time", "pace", "date"]
		and heads(0.0) == ["distance", "time"]
		and List.all([3, 4, 5], |n| (CareerRaces.edges(half, List.take_first(cs, n))).w <= full)
}

# The table writes every distance shown and the word for each not run,
# inside its room and below its title, the rows apart from each other.
expect {
	bs = [best_at("1k", 372.0, "2026-05-03", 5210.0)]
	card = { x: 36.0, y: 180.0, w: 900.0, h: 300.0 }
	ls = CareerRaces.texts(half, { units: Metric, bests: bs, word: "running", narrow: Bool.False, agent: Bool.True, x0: 80.0, x1: 880.0, top: 196.0, bot: 464.0 }, card)
	words = List.map(ls, |l| l.item.text)
	spots = List.join(List.map(ls, |l| List.map(l.spots, |s| { x: s.x, y: s.y, w: l.w })))
	List.contains(words, "fastest time over each distance - running")
		and List.all([Races.name("1k"), "5K", "10K", "half marathon", "marathon", "6:12", "6:12 ${per_km}", "3 May 2026", "5.2 ${km}"], |w| List.contains(words, w))
		and List.count_if(words, |w| w == CareerRaces.not_run) == 4
		and List.all(spots, |s| s.x >= 80.0 and s.x + s.w <= 880.01 and s.y >= 196.0 and s.y + 13.0 <= 464.0)
		# a distance not run stands in the time column, its right edge the times'
		and List.all(List.keep_if(ls, |l| l.item.text == CareerRaces.not_run), |l| List.all(l.spots, |s| List.any(List.keep_if(ls, |t| t.item.text == "6:12"), |t| List.any(t.spots, |ts| (ts.x + t.w - (s.x + l.w)).abs() < 0.5))))
		and List.any(words, |w| Str.starts_with(w, "Each time is the fastest stretch"))
}

# A distance without a time says why in its time column: a 5 km race
# recorded as 4.88 km is just short, a marathon whose recording jumped is
# run and not timed, a half not read yet is not scored, and the rest are
# not run yet
expect {
	untimed = |distance, status, run_m| { distance, status, secs: 0.0, day: "2026-05-03", run_m }
	rs = CareerRaces.rows(Metric, [untimed("5k", "short", 4880.0), untimed("half", "not_scored", 21500.0), untimed("marathon", "not_timed", 42400.0)])
	List.map(rs, |r| r.word) == ["not run yet", "4.88 ${km} recorded, just short", "not run yet", "not scored yet", "run, not timed"]
		and List.all(rs, |r| !(r.known))
		and (List.get(CareerRaces.cols_of(rs), 1)).map_ok(|c| List.get(c.cells, 1) ?? "") == Ok("4.88 ${km} recorded, just short")
}

# a metric athlete's distance and running pace units, as the page names them
km : Str
km = Units.dist_unit(Metric)

per_km : Str
per_km = Sports.pace_label_for(Metric, "Run")

# the note under the races table names no terminal command
expect !(Str.contains(CareerRaces.note_text, "stride ")) and Str.contains(CareerRaces.note_said(Bool.True), "the coach") and !(Str.contains(CareerRaces.note_said(Bool.False), "coach")) and Str.ends_with(CareerRaces.note_said(Bool.False), "nearby distances - in a terminal: stride pace-curve 90 Run shows them.")
