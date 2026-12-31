import core.RepMax
import rr.Color
import Chart
import Db
import Labels
import LiftPage
import LiftPicks
import MapList
import Marks
import Scene
import Scroll
import Segmented
import Theme
import Ui
import Wrap

LiftList :: [].{
	# The lifts page's list, in its card at the left: the last session's
	# lifts under a heading that names the session, then every other lift
	# ever logged, the most recent first, each a row of its name, its sets
	# the last time and, where the card has the width, a sparkline of its
	# heaviest weight each day and its direction mark. The open lift's row
	# is lit. Rows the card cannot hold scroll, counted at its inside's top
	# and bottom edges beside a scrollbar. A slash opens a field over the
	# rows, and the letters typed into it keep the lifts whose names hold
	# them (MapList.matches), so any lift ever logged is a few letters away.
	# UpdateLifts steps it.

	# ── a row ──────────────────────────────────────────────────────────────
	# A lift's row: its name in the prose face on as many lines as it needs,
	# its last sets under it in the data face on as many as they need, the
	# row padded row_pad above and below.
	name_size : F32
	name_size = 13

	name_pitch : F32
	name_pitch = 16

	sets_size : F32
	sets_size = 11

	sets_pitch : F32
	sets_pitch = 15

	row_pad : F32
	row_pad = 5

	row_height : U64, U64 -> F32
	row_height = |names, sets| 2.0 * row_pad + U64.to_f32(U64.max(names, 1)) * name_pitch + U64.to_f32(U64.max(sets, 1)) * sets_pitch

	# a heading line's size and pitch, and the gap a heading keeps from the
	# rows
	head_size : F32
	head_size = 11

	head_pitch : F32
	head_pitch = 15

	head_gap : F32
	head_gap = 8

	# the find field's height and the gap under it
	field_h : F32
	field_h = 26

	field_gap : F32
	field_gap = 8

	# The sparkline and the direction mark at a row's right, on a card whose
	# inside is at least spark_from wide: the sparkline ends spark_end short
	# of the inside's right edge and the mark ends on it, inside the open
	# row's fill.
	spark_w : F32
	spark_w = 44

	spark_h : F32
	spark_h = 14

	mark_w : F32
	mark_w = 10

	spark_end : F32
	spark_end = 18

	spark_from : F32
	spark_from = 200

	# the room a row's name and sets leave for the sparkline and the mark
	spark_room : F32
	spark_room = 66

	# a row's fill reaches row_out into the card's padding on each side
	row_out : F32
	row_out = 8

	# the scrollbar's right edge, in from the card's right edge
	bar_inset : F32
	bar_inset = 6

	# the room between a scrolling list's row fill and its scrollbar
	bar_gap : F32
	bar_gap = 3

	sparked : Labels.Rect -> Bool
	sparked = |room| room.w >= spark_from

	name_room : Labels.Rect -> F32
	name_room = |room| if (sparked(room)) room.w - spark_room else room.w

	# A lift's sets the last time, as its sources wrote them (RepMax's
	# logged shape) with each run's weight in the view's unit: "3x10 @ 18
	# kg, 1x8 @ 20 kg".
	sets_text : [Metric, Imperial], List(Db.SetRow) -> Str
	sets_text = |units, rows| Str.join_with(List.map(rows, |r| run_text(units, r)), ", ")

	run_text : [Metric, Imperial], Db.SetRow -> Str
	run_text = |units, r| {
		shape = RepMax.logged_shape(r.sets, r.reps, r.hold_s, r.per_side)
		if (r.kg > 0.0) "${shape} @ ${LiftPage.mass(units, r.kg)}" else shape
	}

	# a name's lines in a width: the whole name when it fits, else wrapped
	# at the widest byte count whose every line fits; words split only when
	# one alone is wider than the width
	name_lines : Scene.Measure, Str, F32 -> List(Str)
	name_lines = |measure, name, w| fit_lines(measure, name, w, Str.count_utf8_bytes(name))

	fit_lines : Scene.Measure, Str, F32, U64 -> List(Str)
	fit_lines = |measure, name, w, n| {
		lines = Wrap.wrap(name, n)
		if (n <= 1 or List.all(lines, |l| measure(l, name_size, Prose) <= w)) lines else fit_lines(measure, name, w, n - 1)
	}

	# ── what the list holds ────────────────────────────────────────────────
	# An entry: a heading, its words and tone with the gaps above and under
	# it, or a lift. An entry is laid out (wrapped to the column, so its
	# height known) only when the list reaches it: the rows on screen, and on
	# a frame that needs the list's end, the rows that fit at its foot. So a
	# frame lays out what it draws, however many lifts are on record.
	Entry : [Head(Str, [Bright, Muted, Faint], F32, F32), Row(Db.Lift), Pick(PickRow)]

	# An exercise of the library as the coach's picks list it, or the find
	# field finds it there: its id, its name on the page and its fact line
	# (LiftPage.exercise_name, LiftPage.logged_text).
	PickRow : { id : Str, name : Str, fact : Str }

	# An item: an entry laid out, with its lines (a heading's, or a row's
	# name), a row's sets lines, its top gap and its height.
	Item : { kind : [Head(Str, [Bright, Muted, Faint]), Row(Db.Lift), Pick(PickRow)], lines : List(Str), sets : List(Str), above : F32, h : F32 }

	laid : Scene.Measure, Labels.Rect, [Metric, Imperial], Entry -> Item
	laid = |measure, room, units, e|
		match e {
			Head(t, tone, above, below) => {
				lines = Wrap.to_room(measure, t, head_size, Data, room.w - bar_inset)
				{ kind: Head(t, tone), lines, sets: [], above, h: above + U64.to_f32(List.len(lines)) * head_pitch + below }
			}
			Row(l) => {
				lines = name_lines(measure, LiftPage.shown(l.exercise), name_room(room))
				sets = Wrap.to_room(measure, sets_text(units, l.last_sets), sets_size, Data, name_room(room))
				{ kind: Row(l), lines, sets, above: 0.0, h: row_height(List.len(lines), List.len(sets)) }
			}
			Pick(p) => {
				lines = name_lines(measure, p.name, room.w)
				sets = Wrap.to_room(measure, p.fact, sets_size, Data, room.w)
				{ kind: Pick(p), lines, sets, above: 0.0, h: row_height(List.len(lines), List.len(sets)) }
			}
		}

	# the session the list heads, whether or not its sets were logged
	head_text : Db.StrengthView -> Str
	head_text = |sv| "last session, ${LiftPage.week_day(sv.today, sv.last.day)}"

	# the newer sessions that have no sets, named on one line
	unlogged_note : Str, List(Db.Unlogged) -> Str
	unlogged_note = |today, us|
		match us {
			[] => ""
			_ => "newer, no sets logged: ${Str.join_with(List.map(us, |u| LiftPage.dated(today, u.day)), ", ")}"
		}

	others_text : Str
	others_text = "other lifts, most recent first"

	# The entries while no find field is open: the heading, the session's
	# name, the newer unlogged sessions, why the session has no lifts when
	# it has none, its lifts, then the heading over every other lift and
	# their rows. The last heading over the session's lifts keeps head_gap
	# under it, and the heading over the others head_gap above it.
	entries : Db.StrengthView -> List(Entry)
	entries = |sv| {
		ls = List.map(LiftPage.ordered(sv), |l| Row(l))
		n_last = LiftPage.in_last(sv)
		note = unlogged_note(sv.today, sv.unlogged)
		heads = List.join([
			if (sv.last.id < 0) [] else [{ t: head_text(sv), tone: Muted }],
			if (sv.last.id < 0 or sv.last.name == "") [] else [{ t: sv.last.name, tone: Faint }],
			if (note == "") [] else [{ t: note, tone: Faint }],
			if (sv.last.id >= 0 and n_last == 0) [{ t: if (sv.last.log.pasted) "no sets read - the description holds text no adapter parsed" else "no sets logged in it", tone: Faint }] else [],
		])
		k = List.len(heads)
		List.join([
			List.map_with_index(heads, |hd, i| Head(hd.t, hd.tone, 0.0, if (i + 1 == k) head_gap else 0.0)),
			List.take_first(ls, n_last),
			if (List.len(ls) > n_last) [Head(others_text, Muted, head_gap, 0.0)] else [],
			List.drop_first(ls, n_last),
		])
	}

	# the lifts the find field keeps, best match first (MapList.matches): a
	# name that starts with the letters, then one with a word that does,
	# then one that holds them
	found : Db.StrengthView, Str -> List(Db.Lift)
	found = |sv, query| {
		ls = LiftPage.ordered(sv)
		List.keep_oks(MapList.matches(query, List.map(ls, |l| { name: LiftPage.shown(l.exercise), also: [], sports: [] })), |m| List.get(ls, m.place))
	}

	# the entries while the find field is open: the lifts it keeps, or two
	# lines saying none does and how many there are
	found_entries : Db.StrengthView, Str -> List(Entry)
	found_entries = |sv, query| {
		fs = found(sv, query)
		if List.is_empty(fs) {
			[
				Head("no lift matches \"${Str.trim(query)}\"", Muted, 0.0, 0.0),
				Head("${U64.to_str(List.len(sv.lifts))} lifts logged - backspace to see more", Faint, 0.0, 0.0),
			]
		} else {
			List.map(fs, |l| Row(l))
		}
	}

	# The entries in suggested mode while no find field is open: the
	# heading, the coach's left-out line when there is one, then a row per
	# pick in the coach's order, the last line head_gap above the rows.
	# Where the list is a narrow column, beside the coach panel at its
	# narrowest, the heading is the day alone; the left-out line, where the
	# coach says what hurts or what is missing, always shows, wrapping.
	pick_entries : Ui.Model -> List(Entry)
	pick_entries = |model| {
		short = Theme.narrow(model.win.w)
		heads = List.keep_if([{ t: LiftPicks.heading(model, short), tone: Muted }, { t: LiftPicks.left_line(model), tone: Faint }], |h| h.t != "")
		k = List.len(heads)
		List.concat(
			List.map_with_index(heads, |hd, i| Head(hd.t, hd.tone, 0.0, if (i + 1 == k) head_gap else 0.0)),
			List.map(LiftPage.picks(model), |p| Pick(pick_row(model.lifts.strength, p.id))),
		)
	}

	pick_row : Db.StrengthView, Str -> PickRow
	pick_row = |sv, id| { id, name: LiftPage.exercise_name(sv, id), fact: LiftPage.logged_text(sv, id) }

	# the entries while the find field is open in suggested mode: every
	# exercise of the library it keeps, or two lines saying none does and
	# how many the library holds
	library_entries : Db.StrengthView, Str -> List(Entry)
	library_entries = |sv, query| {
		fs = LiftPicks.found(query)
		if List.is_empty(fs) {
			[
				Head("no exercise matches \"${Str.trim(query)}\"", Muted, 0.0, 0.0),
				Head("${U64.to_str(LiftPicks.library_size)} exercises in the library - backspace to see more", Faint, 0.0, 0.0),
			]
		} else {
			List.map(fs, |e| Pick(pick_row(sv, e.id)))
		}
	}

	all_entries : Ui.Model -> List(Entry)
	all_entries = |model|
		if LiftPage.suggested(model) {
			if (model.lifts.find.on) library_entries(model.lifts.strength, model.lifts.find.query) else pick_entries(model)
		} else if model.lifts.find.on {
			found_entries(model.lifts.strength, model.lifts.find.query)
		} else {
			entries(model.lifts.strength)
		}

	# ── on screen ──────────────────────────────────────────────────────────
	# What the list shows: its room in the card, the find field while open,
	# the items from the scroll offset with each one's top and box, the last
	# offset it may scroll to, and where its scrollbar stands. A list taller
	# than its room keeps edge_line at its top, once scrolled, for the rows
	# hidden above, and foot_line at its foot for the count of those below,
	# which stands head_gap under the last row shown.
	Shown : { item : Item, y : F32, box : Labels.Rect }

	View : { card : Labels.Rect, room : Labels.Rect, field : Try(Labels.Rect, [NoField]), shown : List(Shown), off : U64, last : U64, n_shown : U64, total : U64, bar : { x : F32, top : F32, bottom : F32, hint_x : F32 }, units : [Metric, Imperial] }

	edge_line : F32
	edge_line = 15

	foot_line : F32
	foot_line = head_gap + head_pitch

	# the room the rows take: the card's room under the find field while it
	# is open, from its top otherwise
	rows_box : Ui.Model, Labels.Rect -> { card : Labels.Rect, room : Labels.Rect, field : Try(Labels.Rect, [NoField]), top : F32, h : F32 }
	rows_box = |model, card| {
		room = Marks.room(card)
		field = if (model.lifts.find.on) Ok({ x: room.x, y: room.y, w: room.w, h: field_h }) else Err(NoField)
		top = if (model.lifts.find.on) room.y + field_h + field_gap else room.y
		{ card, room, field, top, h: F32.max(0.0, room.y + room.h - top) }
	}

	# whether the entries outrun the room, measured from the top
	outruns : Scene.Measure, Labels.Rect, [Metric, Imperial], List(Entry), F32 -> Bool
	outruns = |measure, room, units, es, h|
		(
			List.fold_until(
				es,
				0.0,
				|used, e| {
					u = used + (laid(measure, room, units, e)).h
					if (u > h + 0.01) Break(u) else Continue(u)
				},
			)
		)
			> h + 0.01

	# the rows' top and height at an offset, the edge lines kept
	rows_at : { top : F32, h : F32 }, Bool, U64 -> { top : F32, h : F32 }
	rows_at = |b, over, off|
		if over {
			above = if (off > 0) edge_line else 0.0
			{ top: b.top + above, h: F32.max(0.0, b.h - above - foot_line) }
		} else {
			b
		}

	# The last offset the list may scroll to: the first of the entries at
	# its foot that fit its room together, laying out only those.
	last_of : Scene.Measure, Labels.Rect, [Metric, Imperial], List(Entry), F32 -> U64
	last_of = |measure, room, units, es, h| {
		n = List.len(es)
		walk = List.fold_rev(
			es,
			{ used: 0.0, first: n, open: Bool.True },
			|e, acc|
				if acc.open {
					eh = (laid(measure, room, units, e)).h
					if (acc.used + eh <= h) { used: acc.used + eh, first: acc.first - 1, open: Bool.True } else { ..acc, open: Bool.False }
				} else {
					acc
				},
		)
		if (walk.first >= n) (if (n == 0) 0 else n - 1) else walk.first
	}

	# the items from `off` that fit the room, at least one when any remain,
	# laying out only those
	shown_from : Scene.Measure, Labels.Rect, [Metric, Imperial], List(Entry), U64, F32, F32 -> List(Shown)
	shown_from = |measure, room, units, es, off, top, h|
		(
			List.fold(
				List.drop_first(es, off),
				{ y: top, out: [], open: Bool.True },
				|acc, e|
					if acc.open {
						it = laid(measure, room, units, e)
						if (acc.y + it.h <= top + h or List.is_empty(acc.out)) { y: acc.y + it.h, out: List.append(acc.out, { item: it, y: acc.y, box: { x: room.x - row_out, y: acc.y, w: room.w + 2.0 * row_out, h: it.h } }), open: Bool.True } else { ..acc, open: Bool.False }
					} else {
						acc
					},
			)
		).out

	# A heading never ends the list's visible part: a heading the row after
	# it does not follow on screen goes below the fold with that row, and the
	# count of those below holds it. A list of headings alone keeps them.
	headless : List(Shown), U64, U64 -> List(Shown)
	headless = |shown, off, total|
		match List.last(shown) {
			Ok(s) if off + List.len(shown) < total and List.len(shown) > 1 =>
				match s.item.kind {
					Head(_, _) => headless(List.drop_last(shown, 1), off, total)
					_ => shown
				}
			_ => shown
		}

	# whether every entry shown is a heading
	heads_only : List(Shown) -> Bool
	heads_only = |shown|
		!(List.is_empty(shown))
			and List.all(
				shown,
				|s|
					match s.item.kind {
						Head(_, _) => Bool.True
						_ => Bool.False
					},
			)

	# the place of the first lift or pick at or after `from`
	first_row : List(Entry), U64 -> Try(U64, [NoRow])
	first_row = |es, from|
		match List.find_first_index(
			List.drop_first(es, from),
			|e| match e {
				Head(_, _, _, _) => Bool.False
				_ => Bool.True
			},
		) {
			Ok(k) => Ok(from + k)
			Err(_) => Err(NoRow)
		}

	# The list on screen at the offset the state holds, clamped to its last
	# offset. The clamp reads the list's foot, so only a frame that draws
	# the list or scrolls it computes this.
	view : Ui.Model, Scene.Measure, Labels.Rect -> View
	view = |model, measure, card| view_at(model, measure, card, model.lifts.off)

	view_at : Ui.Model, Scene.Measure, Labels.Rect, U64 -> View
	view_at = |model, measure, card, off0| {
		b = rows_box(model, card)
		units = model.lifts.strength.mass
		es = all_entries(model)
		over = outruns(measure, b.room, units, es, b.h)
		last = last_of(measure, b.room, units, es, (rows_at({ top: b.top, h: b.h }, over, 1)).h)
		off_held = U64.min(off0, last)
		at = |o| {
			r = rows_at({ top: b.top, h: b.h }, over, o)
			headless(shown_from(measure, b.room, units, es, o, r.top, r.h), o, List.len(es))
		}
		# where the room holds headings alone above rows they head, the list
		# starts as low as brings the first of those rows in, as kept_off
		# brings in the open one
		held = at(off_held)
		off =
			if heads_only(held) and off_held + List.len(held) < List.len(es) {
				match first_row(es, off_held) {
					Ok(k) => U64.min(last, reach(measure, b.room, units, es, k, (rows_at({ top: b.top, h: b.h }, over, 1)).h))
					Err(_) => off_held
				}
			} else {
				off_held
			}
		bar_x = b.card.x + b.card.w - bar_inset - Theme.scroll_w
		# a row's fill ends bar_gap short of the scrollbar where the list scrolls
		shown = List.map(if (off == off_held) held else at(off), |s| if (over) { ..s, box: { ..s.box, w: F32.min(s.box.w, bar_x - bar_gap - s.box.x) } } else s)
		{ card: b.card, room: b.room, field: b.field, shown, off, last, n_shown: List.len(shown), total: List.len(es), bar: { x: bar_x, top: b.top, bottom: b.top + b.h, hint_x: b.room.x }, units }
	}

	# The offset that brings the open lift's row into view from the offset
	# held: unchanged while the row shows, its own place when it stands
	# above, else the least offset whose rows reach it, found by laying out
	# the rows between it and the foot of the room alone.
	kept_off : Ui.Model, Scene.Measure, Labels.Rect -> U64
	kept_off = |model, measure, card| {
		b = rows_box(model, card)
		units = model.lifts.strength.mass
		es = all_entries(model)
		over = outruns(measure, b.room, units, es, b.h)
		h = (rows_at({ top: b.top, h: b.h }, over, 1)).h
		open = if (LiftPage.suggested(model)) LiftPage.open_exercise(model) else model.lifts.open
		off = U64.min(model.lifts.off, last_of(measure, b.room, units, es, h))
		match List.find_first_index(es, |e| is_entry(e, open)) {
			Err(_) => off
			Ok(k) =>
				if k < off {
					k
				} else {
					r = rows_at({ top: b.top, h: b.h }, over, off)
					shown = shown_from(measure, b.room, units, es, off, r.top, r.h)
					if (k < off + List.len(shown)) off else reach(measure, b.room, units, es, k, h)
				}
		}
	}

	# the least offset at or before `k` whose rows down to row `k` fit the
	# room
	reach : Scene.Measure, Labels.Rect, [Metric, Imperial], List(Entry), U64, F32 -> U64
	reach = |measure, room, units, es, k, h|
		(
			List.fold_rev(
				List.take_first(es, k + 1),
				{ used: 0.0, first: k + 1, open: Bool.True },
				|e, acc|
					if acc.open {
						eh = (laid(measure, room, units, e)).h
						if (acc.used + eh <= h or acc.first == k + 1) { used: acc.used + eh, first: acc.first - 1, open: Bool.True } else { ..acc, open: Bool.False }
					} else {
						acc
					},
			)
		).first

	is_entry : Entry, Str -> Bool
	is_entry = |e, name|
		match e {
			Row(l) => l.exercise == name
			Pick(p) => p.id == name
			_ => Bool.False
		}

	is_lift : Item, Str -> Bool
	is_lift = |i, name|
		match i.kind {
			Row(l) => l.exercise == name
			Pick(p) => p.id == name
			_ => Bool.False
		}

	# the lift whose row is under a point, if any
	row_at : View, F32, F32 -> Try(Str, [Miss])
	row_at = |v, x, y|
		match List.find_first(v.shown, |s| Marks.inside(x, y, s.box)) {
			Ok(s) =>
				match s.item.kind {
					Row(l) => Ok(l.exercise)
					Pick(p) => Ok(p.id)
					_ => Err(Miss)
				}
			Err(_) => Err(Miss)
		}

	# the lifts a key steps through: the rows the find field keeps while it
	# is open, else every lift in the list's order; in suggested mode the
	# exercises the same way (LiftPicks.steps)
	steps : Ui.Model -> List(Str)
	steps = |model| {
		st = model.lifts
		if (LiftPage.suggested(model)) LiftPicks.steps(model) else List.map(if (st.find.on) found(st.strength, st.find.query) else LiftPage.ordered(st.strength), |l| l.exercise)
	}

	# the row the list lights: the open lift by its name, or in suggested
	# mode the open exercise by its id
	open_key : Ui.Model -> Str
	open_key = |model| if (LiftPage.suggested(model)) LiftPage.open_exercise(model) else (LiftPage.open_lift(model)).map_ok(|l| l.exercise) ?? ""

	# ── what it writes and draws ───────────────────────────────────────────
	field_label : Str
	field_label = "find a lift:"

	# the field's label in suggested mode, which searches the library, and
	# where the list is a narrow column its verb alone
	field_label_of : Ui.Model -> Str
	field_label_of = |model| if (!(LiftPage.suggested(model))) field_label else if (Theme.narrow(model.win.w)) "find:" else "find an exercise:"

	texts : Ui.Model, Scene.Measure, View -> List(Labels.Label(Scene.Item))
	texts = |model, measure, v| {
		region = v.card
		at = |s, size, face, c, x, y| Scene.fixed(measure, { text: s, size, color: c, face, prep: Fresh }, { x, y, align: Left }, region)
		open = open_key(model)
		field = match v.field {
			Ok(f) => {
				lw = measure(field_label_of(model), 12.0, Data)
				q = model.lifts.find.query
				shown_q = keep_end(measure, q, f.w - lw - 22.0)
				[at(field_label_of(model), 12.0, Data, Theme.ink_faint, f.x + 6.0, f.y + 7.0), at(shown_q, 12.0, Data, Theme.ink, f.x + 12.0 + lw, f.y + 7.0)]
			}
			Err(_) => []
		}
		# a row's name, bright while open, and its line under it, faint
		row_lines = |s, lit| {
			ink = if (lit) Theme.ink else Theme.ink_muted
			names = List.map_with_index(s.item.lines, |line, i| at(line, name_size, Prose, ink, v.room.x, s.y + row_pad + (name_pitch - name_size) / 2.0 + U64.to_f32(i) * name_pitch))
			sets_y = s.y + row_pad + U64.to_f32(U64.max(List.len(s.item.lines), 1)) * name_pitch
			List.concat(names, List.map_with_index(s.item.sets, |line, i| at(line, sets_size, Data, Theme.ink_faint, v.room.x, sets_y + (sets_pitch - sets_size) / 2.0 + U64.to_f32(i) * sets_pitch)))
		}
		rows = List.join(
			List.map(
				v.shown,
				|s|
					match s.item.kind {
						Head(_, tone) => List.map_with_index(s.item.lines, |line, i| at(line, head_size, Data, tone_c(tone), v.room.x, s.y + s.item.above + (head_pitch - head_size) / 2.0 + U64.to_f32(i) * head_pitch))
						Row(l) => row_lines(s, l.exercise == open)
						Pick(p) => row_lines(s, p.id == open)
					},
			),
		)
		List.join([field, rows, edge_texts(measure, v)])
	}

	# the find field's caret: a block 1.5 wide after the query's last letter,
	# the field's height less 10, as the map's and settings' fields draw it
	caret_at : Ui.Model, Scene.Measure, Labels.Rect -> Labels.Rect
	caret_at = |model, measure, f| {
		lw = measure(field_label_of(model), 12.0, Data)
		q = keep_end(measure, model.lifts.find.query, f.w - lw - 22.0)
		{ x: f.x + 12.0 + lw + measure(q, 12.0, Data) + 1.0, y: f.y + 5.0, w: 1.5, h: f.h - 10.0 }
	}

	# The query as the field shows it: its end, the letters last typed, where
	# the whole does not fit.
	keep_end : Scene.Measure, Str, F32 -> Str
	keep_end = |measure, q, w|
		if measure(q, 12.0, Data) <= w or Str.is_empty(q) {
			q
		} else {
			keep_end(measure, Str.from_utf8_lossy(List.drop_first(Str.to_utf8(q), 1)), w)
		}

	# `N more above` at the room's top edge, and `N more below` head_gap under
	# the last row shown, the room under it plain card
	edge_texts : Scene.Measure, View -> List(Labels.Label(Scene.Item))
	edge_texts = |measure, v| {
		h = Scroll.hidden(v.off, v.n_shown, v.total)
		line = |n, word, y| if (n > 0) [Scene.fixed(measure, Scene.data("${U64.to_str(n)} more ${word}", head_size, Theme.ink_faint), { x: v.room.x, y, align: Left }, v.card)] else []
		List.concat(line(h.above, "above", v.bar.top), line(h.below, "below", below_y(v)))
	}

	# where the count of the rows below stands: head_gap under the last row
	# shown, centred in its line
	below_y : View -> F32
	below_y = |v|
		match List.last(v.shown) {
			Ok(s) => s.y + s.item.h + head_gap + (head_pitch - head_size) / 2.0
			Err(_) => v.bar.top
		}

	tone_c : [Bright, Muted, Faint] -> Color.Rgba
	tone_c = |t|
		match t {
			Bright => Theme.ink
			Muted => Theme.ink_muted
			Faint => Theme.ink_faint
		}

	# a row's middle
	mid_of : Shown -> F32
	mid_of = |s| s.y + s.item.h / 2.0

	# the sparkline's right end and the mark's left edge in a room
	spark_right : Labels.Rect -> F32
	spark_right = |room| room.x + room.w - spark_end

	# A row's chart: its heaviest weight each day from its first day to its
	# last, straight from day to day in lifting's colour with the small end
	# dot on the newest, and its direction mark after it (LiftPage.direction):
	# up improved, down the alarm, level no verdict. A lift with fewer than
	# two weights draws neither.
	row_series : View, Shown, Db.Lift -> List(Chart.Series)
	row_series = |v, s, l| {
		mid = mid_of(s)
		right = spark_right(v.room)
		left = right - spark_w
		kgs = List.map(l.points, |p| p.kg)
		n = List.len(kgs)
		lo = List.fold(kgs, 1000000.0, |a, k| F64.min(a, k))
		hi = List.fold(kgs, 0.0, |a, k| F64.max(a, k))
		span = F64.max(hi - lo, F64.max(hi * 0.15, 0.001))
		y = |k| mid + spark_h / 2.0 - LiftPage.f32((k - lo) / span) * spark_h
		pts = List.map_with_index(kgs, |k, i| { x: left + U64.to_f32(i) * spark_w / U64.to_f32(U64.max(1, n - 1)), y: y(k) })
		if (n < 2) []
		else [
			Line({ pts, role: Strength, how: Straight }),
			Dots({ pts: List.take_last(pts, 1), size: End, role: Strength }),
			Trend({ x: v.room.x + v.room.w - mark_w, y: mid, dir: LiftPage.direction(l) }),
		]
	}

	# the shapes under the text: the find field, the open row lit and the
	# row under the pointer lifted, each row's sparkline and mark where the
	# card shows them, and the scrollbar, the inside's height, when the
	# items outrun the card
	shapes : Ui.Model, View -> List(Marks.Shape)
	shapes = |model, v| {
		open = open_key(model)
		field = match v.field {
			Ok(f) => List.concat(Marks.edged(f, 2.0, Theme.ink, Theme.panel), Marks.block(caret_at(model, Scene.measure_of(model), f), Theme.ink))
			Err(_) => []
		}
		lit = List.join(
			List.map(
				v.shown,
				|s|
					match s.item.kind {
						Row(l) => Segmented.lit(s.box, if (l.exercise == open) On else if (Marks.inside(model.mouse_x, model.mouse_y, s.box)) Hot else Plain)
						Pick(p) => Segmented.lit(s.box, if (p.id == open) On else if (Marks.inside(model.mouse_x, model.mouse_y, s.box)) Hot else Plain)
						_ => []
					},
			),
		)
		series = |s|
			match s.item.kind {
				Row(l) => row_series(v, s, l)
				_ => []
			}
		sparks = if (sparked(v.room)) Chart.shapes(List.join(List.map(v.shown, series))) else []
		List.join([field, lit, sparks, Scroll.shapes(v.bar, v.off, v.n_shown, v.total)])
	}

	# the shapes the gate holds the list's text off: the find field, each
	# shown row's sparkline and mark, and the scrollbar
	marks : View -> List(Labels.Mark)
	marks = |v| {
		field = match v.field {
			Ok(f) => [{ key: "the find field", box: { x: f.x + f.w - 4.0, y: f.y, w: 4.0, h: f.h } }]
			Err(_) => []
		}
		sparks =
			if sparked(v.room) {
				List.join(
					List.map(
						v.shown,
						|s|
							match s.item.kind {
								Row(l) if List.len(l.points) >= 2 => {
									mid = mid_of(s)
									right = spark_right(v.room)
									[{ key: "the ${l.exercise} sparkline", box: { x: right - spark_w - Theme.line_w, y: mid - spark_h / 2.0 - Marks.dot_r(Data), w: v.room.x + v.room.w - right + spark_w + Theme.line_w, h: spark_h + 2.0 * Marks.dot_r(Data) } }]
								}
								_ => []
							},
					),
				)
			} else {
				[]
			}
		h = Scroll.hidden(v.off, v.n_shown, v.total)
		bar = if (h.above == 0 and h.below == 0) [] else [{ key: "the lifts scrollbar", box: { x: v.bar.x, y: v.bar.top, w: Theme.scroll_w, h: v.bar.bottom - v.bar.top } }]
		List.join([field, sparks, bar])
	}
}

# a lift's last sets read as their sources wrote them, a set done per side
# as one side's reps, with each run's weight in the view's unit, and runs
# joined by commas
expect LiftList.run_text(Imperial, { exercise: "Curl", sets: 3, reps: 8, kg: 11.3398, hold_s: 0, per_side: Bool.False }) == "3x8 @ 25 lb"
	and LiftList.run_text(Imperial, { exercise: "Curl", sets: 3, reps: 0, kg: 9.0718474, hold_s: 60, per_side: Bool.False }) == "3x60s hold @ 20 lb"
	and LiftList.run_text(Imperial, { exercise: "Pass Through", sets: 3, reps: 16, kg: 9.0718474, hold_s: 0, per_side: Bool.True }) == "3x8/side @ 20 lb"
	and LiftList.sets_text(Metric, [{ exercise: "Squat", sets: 3, reps: 10, kg: 18.0, hold_s: 0, per_side: Bool.False }, { exercise: "Squat", sets: 1, reps: 8, kg: 20.0, hold_s: 0, per_side: Bool.False }]) == "3x10 @ 18 kg, 1x8 @ 20 kg"
	and LiftList.unlogged_note("2026-11-13", [{ day: "2026-11-07", name: "a" }, { day: "2026-11-04", name: "b" }]) == "newer, no sets logged: 7 Nov, 4 Nov"
	and LiftList.unlogged_note("2026-11-13", []) == ""

# a row is 41 tall: 5, the name's line of 16, the sets' line of 15, then 5;
# each extra line adds its pitch
expect LiftList.row_height(1, 1) == 41.0 and LiftList.row_height(2, 1) == 57.0 and LiftList.row_height(1, 2) == 56.0
