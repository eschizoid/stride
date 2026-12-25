import core.RepMax
import rr.Color
import Chart
import Db
import Labels
import LiftPage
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
	# ever logged, the newest first, each a row of its name, its sets the
	# last time and, where the card has the width, a sparkline of its
	# heaviest weight a day and its direction mark. The open lift's row is
	# lit. A slash opens a field over the rows, and the letters typed into
	# it keep the lifts whose names hold them (MapList.matches), so any lift
	# ever logged is a few letters away. UpdateLifts steps it.

	# ── a row ──────────────────────────────────────────────────────────────
	# A lift's row: its name in the prose face, on as many lines as the
	# name needs, its last sets under it in the data face, the row padded
	# row_pad above and below.
	name_size : F32
	name_size = 13

	name_pitch : F32
	name_pitch = 16

	sets_size : F32
	sets_size = 11

	sets_pitch : F32
	sets_pitch = 13

	row_pad : F32
	row_pad = 5

	row_height : U64 -> F32
	row_height = |lines| 2.0 * row_pad + U64.to_f32(U64.max(lines, 1)) * name_pitch + sets_pitch

	# a heading line's height
	head_size : F32
	head_size = 11

	head_pitch : F32
	head_pitch = 15

	# the find field's height and the gap under it
	field_h : F32
	field_h = 26

	field_gap : F32
	field_gap = 8

	# the sparkline and the direction mark at a row's right, shown on a card
	# at least spark_from wide
	spark_w : F32
	spark_w = 44

	spark_h : F32
	spark_h = 14

	mark_w : F32
	mark_w = 10

	spark_from : F32
	spark_from = 200

	# the scrollbar's inset from the card's right edge
	bar_inset : F32
	bar_inset = 6

	# the room a row's name takes, left of its sparkline and mark when the
	# card shows them, and clear of the scrollbar
	sparked : Labels.Rect -> Bool
	sparked = |room| room.w >= spark_from

	name_room : Labels.Rect -> F32
	name_room = |room| if (sparked(room)) room.w - spark_w - mark_w - 16.0 else room.w - 6.0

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
	# An item: a heading line, or a lift's row with its name's lines.
	Item : { kind : [Head(Str, [Bright, Muted, Faint]), Row(Db.Lift)], lines : List(Str), h : F32 }

	# the session the list heads: logged, or with no sets, which the heading
	# says
	head_text : Db.StrengthView -> Str
	head_text = |sv| if (List.is_empty(sv.last.log.rows)) "last session, ${LiftPage.week_day(sv.last.day)}" else "last logged session, ${LiftPage.week_day(sv.last.day)}"

	# the newer sessions that have no sets, named on one line
	unlogged_note : List(Db.Unlogged) -> Str
	unlogged_note = |us|
		match us {
			[] => ""
			_ => "newer, no sets logged: ${Str.join_with(List.map(us, |u| LiftPage.short_day(u.day)), ", ")}"
		}

	others_text : Str
	others_text = "every other lift, newest first"

	# The items while no find field is open: the heading, the session's
	# name, the newer unlogged sessions, why the session has no lifts when
	# it has none, its lifts, then the heading over every other lift and
	# their rows.
	items : Scene.Measure, Db.StrengthView, Labels.Rect -> List(Item)
	items = |measure, sv, room| {
		w = room.w - 6.0
		head = |s, tone| { kind: Head(LiftPage.cut(measure, s, head_size, Data, w), tone), lines: [], h: head_pitch }
		ls = LiftPage.ordered(sv)
		n_last = LiftPage.in_last(sv)
		row = |l| { kind: Row(l), lines: name_lines(measure, l.exercise, name_room(room)), h: 0.0 }
		rows = List.map(ls, |l| { ..row(l), h: row_height(List.len((row(l)).lines)) })
		note = unlogged_note(sv.unlogged)
		List.join([
			if (sv.last.id < 0) [] else [head(head_text(sv), Muted)],
			if (sv.last.id < 0 or sv.last.name == "") [] else [head(sv.last.name, Faint)],
			if (note == "") [] else [head(note, Faint)],
			if (sv.last.id >= 0 and n_last == 0) [head(if (sv.last.log.pasted) "no sets read - the description holds text no adapter parsed" else "no sets logged in it", Faint)] else [],
			List.take_first(rows, n_last),
			if (List.len(rows) > n_last) [{ kind: Head(LiftPage.cut(measure, others_text, head_size, Data, w), Muted), lines: [], h: head_pitch + 6.0 }] else [],
			List.drop_first(rows, n_last),
		])
	}

	# the lifts the find field keeps, best match first (MapList.matches): a
	# name that starts with the letters, then one with a word that does,
	# then one that holds them
	found : Db.StrengthView, Str -> List(Db.Lift)
	found = |sv, query| {
		ls = LiftPage.ordered(sv)
		List.keep_oks(MapList.matches(query, List.map(ls, |l| { name: l.exercise, also: [], sports: [] })), |m| List.get(ls, m.place))
	}

	# the items while the find field is open: the lifts it keeps, or two
	# lines saying none does and how many there are
	found_items : Scene.Measure, Db.StrengthView, Str, Labels.Rect -> List(Item)
	found_items = |measure, sv, query, room| {
		fs = found(sv, query)
		if List.is_empty(fs) {
			w = room.w - 6.0
			[
				{ kind: Head(LiftPage.cut(measure, "no lift called \"${Str.trim(query)}\"", head_size, Data, w), Muted), lines: [], h: head_pitch },
				{ kind: Head(LiftPage.cut(measure, "${U64.to_str(List.len(sv.lifts))} lifts logged; backspace to widen", head_size, Data, w), Faint), lines: [], h: head_pitch },
			]
		} else {
			List.map(
				fs,
				|l| {
					lines = name_lines(measure, l.exercise, name_room(room))
					{ kind: Row(l), lines, h: row_height(List.len(lines)) }
				},
			)
		}
	}

	# ── on screen ──────────────────────────────────────────────────────────
	# What the list shows: its room in the card, the find field while open,
	# the items from the scroll offset with each one's top and box, the
	# last offset it may scroll to, and where its scrollbar stands.
	Shown : { item : Item, y : F32, box : Labels.Rect }

	View : { card : Labels.Rect, room : Labels.Rect, field : Try(Labels.Rect, [NoField]), shown : List(Shown), off : U64, last : U64, n_shown : U64, total : U64, bar : { x : F32, top : F32, bottom : F32, hint_x : F32 } }

	view : Ui.Model, Scene.Measure -> View
	view = |model, measure| view_at(model, measure, model.lifts.off)

	view_at : Ui.Model, Scene.Measure, U64 -> View
	view_at = |model, measure, off0| {
		card = (LiftPage.layout(model.win)).list
		room = Marks.room(card)
		st = model.lifts
		field = if (st.find.on) Ok({ x: room.x, y: room.y, w: room.w, h: field_h }) else Err(NoField)
		top = if (st.find.on) room.y + field_h + field_gap else room.y
		rows_room = F32.max(0.0, room.y + room.h - top)
		all = if (st.find.on) found_items(measure, st.strength, st.find.query, room) else items(measure, st.strength, room)
		hs = List.map(all, |i| i.h)
		last = Scroll.last_offset(hs, rows_room)
		off = U64.min(off0, last)
		n_shown = Scroll.shown(hs, off, rows_room)
		shown = (
			List.fold(
				List.take_first(List.drop_first(all, off), n_shown),
				{ y: top, out: [] },
				|acc, i| { y: acc.y + i.h, out: List.append(acc.out, { item: i, y: acc.y, box: { x: room.x - 6.0, y: acc.y, w: room.w + 6.0 - bar_inset, h: i.h } }) },
			)
		).out
		{ card, room, field, shown, off, last, n_shown, total: List.len(all), bar: { x: card.x + card.w - bar_inset - Theme.scroll_w / 2.0, top, bottom: top + rows_room, hint_x: room.x } }
	}

	# the offset that brings the open lift's row into view, from the offset
	# held: unchanged while the row shows, else the least scroll that shows
	# it
	kept_off : Ui.Model, Scene.Measure -> U64
	kept_off = |model, measure| {
		v = view(model, measure)
		open = model.lifts.open
		shows = List.any(v.shown, |s| is_lift(s.item, open))
		if shows {
			v.off
		} else {
			all = List.map_with_index(all_items(model, measure, v.room), |i, k| { i, k })
			match List.find_first(all, |e| is_lift(e.i, open)) {
				Ok(e) => if (e.k < v.off) e.k else first_showing(model, measure, e.k, v.off)
				Err(_) => v.off
			}
		}
	}

	# the least offset at or past `from` whose rows show item `k`
	first_showing : Ui.Model, Scene.Measure, U64, U64 -> U64
	first_showing = |model, measure, k, from| {
		v = view_at(model, measure, from)
		if (v.off + v.n_shown > k or v.off >= v.last) v.off else first_showing(model, measure, k, from + 1)
	}

	all_items : Ui.Model, Scene.Measure, Labels.Rect -> List(Item)
	all_items = |model, measure, room| if (model.lifts.find.on) found_items(measure, model.lifts.strength, model.lifts.find.query, room) else items(measure, model.lifts.strength, room)

	is_lift : Item, Str -> Bool
	is_lift = |i, name|
		match i.kind {
			Row(l) => l.exercise == name
			_ => Bool.False
		}

	# the lift whose row is under a point, if any
	row_at : View, F32, F32 -> Try(Str, [Miss])
	row_at = |v, x, y|
		match List.find_first(v.shown, |s| Marks.inside(x, y, s.box)) {
			Ok(s) =>
				match s.item.kind {
					Row(l) => Ok(l.exercise)
					_ => Err(Miss)
				}
			Err(_) => Err(Miss)
		}

	# the lifts a key steps through: the rows the find field keeps while it
	# is open, else every lift in the list's order
	steps : Ui.Model -> List(Str)
	steps = |model| {
		st = model.lifts
		List.map(if (st.find.on) found(st.strength, st.find.query) else LiftPage.ordered(st.strength), |l| l.exercise)
	}

	# ── what it writes and draws ───────────────────────────────────────────
	field_label : Str
	field_label = "find a lift:"

	texts : Ui.Model, Scene.Measure, View -> List(Labels.Label(Scene.Item))
	texts = |model, measure, v| {
		region = v.card
		units = model.lifts.strength.mass
		at = |s, size, face, c, x, y| Scene.fixed(measure, { text: s, size, color: c, face, prep: Fresh }, { x, y, align: Left }, region)
		open = (LiftPage.open_lift(model)).map_ok(|l| l.exercise) ?? ""
		field = match v.field {
			Ok(f) => {
				lw = measure(field_label, 12.0, Data)
				q = model.lifts.find.query
				shown_q = LiftPage.cut(measure, q, 12.0, Data, f.w - lw - 22.0)
				[at(field_label, 12.0, Data, Theme.ink_faint, f.x + 6.0, f.y + 7.0), at(shown_q, 12.0, Data, Theme.ink, f.x + 12.0 + lw, f.y + 7.0)]
			}
			Err(_) => []
		}
		rows = List.join(
			List.map(
				v.shown,
				|s|
					match s.item.kind {
						Head(t, tone) => [at(t, head_size, Data, tone_c(tone), v.room.x, s.y + 2.0)]
						Row(l) => {
							ink = if (l.exercise == open) Theme.ink else Theme.ink_muted
							names = List.map_with_index(s.item.lines, |line, i| at(line, name_size, Prose, ink, v.room.x, s.y + row_pad + U64.to_f32(i) * name_pitch))
							sets_y = s.y + row_pad + U64.to_f32(U64.max(List.len(s.item.lines), 1)) * name_pitch
							List.append(names, at(LiftPage.cut(measure, sets_text(units, l.last_sets), sets_size, Data, name_room(v.room)), sets_size, Data, Theme.ink_faint, v.room.x, sets_y))
						}
					},
			),
		)
		List.join([field, rows, Scroll.hints(measure, v.bar, v.off, v.n_shown, v.total, region)])
	}

	tone_c : [Bright, Muted, Faint] -> Color.Rgba
	tone_c = |t|
		match t {
			Bright => Theme.ink
			Muted => Theme.ink_muted
			Faint => Theme.ink_faint
		}

	# a row's middle, between its name's first line and its sets line
	mid_of : Shown -> F32
	mid_of = |s| s.y + s.item.h / 2.0

	# A row's chart: its heaviest weight a day from its first day to its
	# last, straight from day to day in lifting's colour with the small end
	# dot on the newest, and its direction mark after it (LiftPage.direction):
	# up improved, down the alarm, level no verdict. A lift logged on one day
	# is its one dot at the line's end; a lift with no weight draws nothing.
	row_series : View, Shown, Db.Lift -> List(Chart.Series)
	row_series = |v, s, l| {
		mid = mid_of(s)
		right = v.room.x + v.room.w - bar_inset - mark_w - 6.0
		left = right - spark_w
		kgs = List.map(l.points, |p| p.kg)
		n = List.len(kgs)
		lo = List.fold(kgs, 1000000.0, |a, k| F64.min(a, k))
		hi = List.fold(kgs, 0.0, |a, k| F64.max(a, k))
		span = F64.max(hi - lo, F64.max(hi * 0.15, 0.001))
		y = |k| mid + spark_h / 2.0 - LiftPage.f32((k - lo) / span) * spark_h
		pts = List.map_with_index(kgs, |k, i| { x: left + (if (n <= 1) spark_w else U64.to_f32(i) * spark_w / U64.to_f32(n - 1)), y: y(k) })
		if (n == 0) []
		else if (n == 1) [Dots({ pts: [{ x: right, y: mid }], size: Changed, role: Strength })]
		else [
			Line({ pts, role: Strength, how: Straight }),
			Dots({ pts: List.take_last(pts, 1), size: End, role: Strength }),
			Trend({ x: right + 6.0, y: mid, dir: LiftPage.direction(l) }),
		]
	}

	# the shapes under the text: the find field, the open row lit and the
	# row under the pointer lifted, each row's sparkline and mark where the
	# card shows them, and the scrollbar when the items outrun the card
	shapes : Ui.Model, View -> List(Marks.Shape)
	shapes = |model, v| {
		open = (LiftPage.open_lift(model)).map_ok(|l| l.exercise) ?? ""
		field = match v.field {
			Ok(f) => Marks.edged(f, 2.0, Theme.ink, Theme.panel)
			Err(_) => []
		}
		lit = List.join(
			List.map(
				v.shown,
				|s|
					match s.item.kind {
						Row(l) => Segmented.lit(s.box, if (l.exercise == open) On else if (Marks.inside(model.mouse_x, model.mouse_y, s.box)) Hot else Plain)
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
								Row(l) if !(List.is_empty(l.points)) => {
									mid = mid_of(s)
									right = v.room.x + v.room.w - bar_inset - mark_w - 6.0
									[{ key: "the ${l.exercise} sparkline", box: { x: right - spark_w - Theme.line_w, y: mid - spark_h / 2.0 - Marks.dot_r(Data), w: spark_w + mark_w + 8.0 + Theme.line_w, h: spark_h + 2.0 * Marks.dot_r(Data) } }]
								}
								_ => []
							},
					),
				)
			} else {
				[]
			}
		h = Scroll.hidden(v.off, v.n_shown, v.total)
		bar = if (h.above == 0 and h.below == 0) [] else [{ key: "the lifts scrollbar", box: { x: v.bar.x, y: v.bar.top, w: 3.0, h: v.bar.bottom - v.bar.top } }]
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
	and LiftList.unlogged_note([{ day: "2026-11-07", name: "a" }, { day: "2026-11-04", name: "b" }]) == "newer, no sets logged: 7 Nov, 4 Nov"
	and LiftList.unlogged_note([]) == ""
