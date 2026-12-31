import core.Units
import rr.Color
import rr.Draw
import Chart
import Chrome
import Db
import DemoCatalog
import Labels
import LiftFacts
import LiftList
import LiftPage
import LiftPicks
import LiftStage
import Marks
import Scene
import Segmented
import Theme
import Ui

import Wrap

Strength :: [].{
	# The lifts tab: a page about one lift at a time. At the left the list
	# of lifts (LiftList), the last session's first, then every other lift
	# ever logged, and any of them a few typed letters away; in the middle
	# the stage (LiftStage), the lift's movement on a 3D body, or its
	# history charted large; at the right its numbers (LiftFacts), each
	# missing one with its reason. Under them, two charts of all lifting:
	# strength sessions each week, split by whether their sets were logged,
	# and the weight moved each month, which counts volume and rises and
	# falls with how many sessions had their sets logged, so it shows its
	# coverage. LiftPage places the cards and LiftFacts.page sizes them.

	strength_c : Color.Rgba
	strength_c = Theme.strength_c

	# an F64 ratio drawn in F32 screen space, to four decimals
	f32 : F64 -> F32
	f32 = LiftPage.f32

	# every secondary text on the page: headings, keys, ticks, captions
	small_size : F32
	small_size = 11

	small_pitch : F32
	small_pitch = 15

	# a small text sits in the middle of its line's pitch
	small_drop : F32
	small_drop = (small_pitch - small_size) / 2.0

	# a month counts as measured when at least half its strength sessions have
	# sets; below that its tonnage says more about logging than lifting
	measured : Db.TonMonth -> Bool
	measured = |m| m.total > 0 and m.covered * 2 >= m.total

	# a month with strength sessions under half of which have their sets
	# logged
	under_half : Db.TonMonth -> Bool
	under_half = |m| m.total > 0 and m.covered * 2 < m.total

	month_name : Str -> Str
	month_name = |ym| {
		mm = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(ym), 5))
		names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
		i = match U64.from_str(mm) {
			Ok(n) if n >= 1 and n <= 12 => n - 1
			_ => 99
		}
		(List.get(names, i)).ok_or(ym)
	}

	# a weight and a month's volume in the view's unit, by the rules `stride
	# strength` prints the same numbers with (core Units)
	weight_label : [Metric, Imperial], F64 -> Str
	weight_label = Units.mass_label

	ton_label : [Metric, Imperial], F64 -> Str
	ton_label = Units.tonnage_label

	# how many of a month's strength sessions had their sets logged
	logged_text : Db.TonMonth -> Str
	logged_text = |m| "${I64.to_str(m.covered)} of ${I64.to_str(m.total)} logged"

	# the lines under the words that stand in for the monthly chart before
	# its second finished month: the last complete month and the month in
	# progress, each with its coverage, one per row. A month with no sets
	# logged has no total, and says so rather than a 0
	tonnage_caption : [Metric, Imperial], List(Db.TonMonth) -> List(Str)
	tonnage_caption = |units, ms| {
		done = List.keep_if(ms, |m| !(m.partial))
		cur = List.keep_if(ms, |m| m.partial)
		part = |m, tail| {
			amount = if (m.covered > 0) ton_label(units, m.kg) else "no total"
			"${month_name(m.month)} ${amount}${tail}, ${logged_text(m)}"
		}
		a = match List.last(done) {
			Ok(m) => [part(m, "")]
			Err(_) => []
		}
		b = match List.last(cur) {
			Ok(m) => [part(m, " so far")]
			Err(_) => []
		}
		List.concat(a, b)
	}

	# The monthly chart draws from the second finished month: the month in
	# progress is left off it, so with fewer than two finished months there
	# is no line, and the chart's place says so in words. With no month
	# logged at all it says that instead, never a bare axis.
	finished : List(Db.TonMonth) -> U64
	finished = |ms| List.count_if(ms, |m| !(m.partial))

	ton_charted : List(Db.TonMonth) -> Bool
	ton_charted = |ms| finished(ms) >= 2

	none_logged : List(Db.TonMonth) -> Bool
	none_logged = |ms| List.all(ms, |m| m.covered <= 0)

	ton_short_text : U64 -> Str
	ton_short_text = |n| if (n == 0) "no month finished yet; the chart starts once two have" else "one month finished so far; the chart starts once two have"

	none_logged_text : Str
	none_logged_text = "no sets logged in any month yet, so no total"

	# ── the sessions chart's heading and key ───────────────────────────────
	# The heading, then on its line a swatch in each part's colour as the
	# stacks draw it and the part's name, the next swatch key_gap past the
	# name's end; on the row under the heading where the card holds both
	# only so.
	weeks_heading : Str
	weeks_heading = "lifting sessions each week"

	key_gap : F32
	key_gap = 16

	# the parts the weeks draw: sessions with sets logged where a week holds
	# one, and sessions without where a week holds one, so the key names no
	# part the bars leave out
	weeks_parts : List(Db.StrengthWeek) -> List({ name : Str, role : Chart.Role })
	weeks_parts = |weeks|
		List.concat(
			if (List.any(weeks, |w| w.with_sets > 0)) [{ name: "sets logged", role: Strength }] else [],
			if (List.any(weeks, |w| w.total > w.with_sets)) [{ name: "no sets logged", role: Compare }] else [],
		)

	# the key's swatches and names from (x0, y), an item that would pass the
	# right edge starting a row below at `left`
	weeks_key_at : Scene.Measure, List(Db.StrengthWeek), F32, F32, F32, F32 -> List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 })
	weeks_key_at = |measure, weeks, left, x0, y, right|
		List.fold(
			weeks_parts(weeks),
			{ at: x0, y, row: [] },
			|acc, k| {
				tw = measure(k.name, Marks.key_size, Prose)
				ends = |x| Marks.label_x(Marks.swatch_box(x, 0.0, small_size)) + tw
				wrap = acc.at > left and ends(acc.at) > right
				x = if (wrap) left else acc.at
				ky = if (wrap) acc.y + small_pitch else acc.y
				box = Marks.swatch_box(x, ky, small_size)
				text_x = Marks.label_x(box)
				{ at: text_x + tw + key_gap, y: ky, row: List.append(acc.row, { name: k.name, role: k.role, swatch: box, text_x }) }
			},
		).row

	WeeksHead : { key : List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 }), bars_top : F32 }

	# the key beside the heading where it fits on its line, else from the
	# row under it, as many rows as it needs; the bars start under the last
	weeks_head : Scene.Measure, List(Db.StrengthWeek), Labels.Rect -> WeeksHead
	weeks_head = |measure, weeks, room| {
		right = room.x + room.w
		beside = weeks_key_at(measure, weeks, room.x, room.x + measure(weeks_heading, small_size, Data) + key_gap, room.y + small_drop, right)
		fits = List.all(beside, |k| k.swatch.y < room.y + small_pitch)
		key = if (fits) beside else weeks_key_at(measure, weeks, room.x, room.x, room.y + small_pitch + small_drop, right)
		last_y = List.fold(key, room.y + small_drop, |a, k| F32.max(a, k.swatch.y))
		rows = F32.round_to_i64_try((last_y - room.y - small_drop) / small_pitch) ?? 0
		{ key, bars_top: room.y + I64.to_f32(rows + 1) * small_pitch + 6.0 }
	}

	# the row under the bars naming the axis's two ends
	weeks_foot : F32
	weeks_foot = 14.0

	# the room between a tick's label and the plot, and the least room
	# between two ticks
	tick_gap : F32
	tick_gap = 8.0

	tick_least : F32
	tick_least = 13.0

	WeeksAxis : { box : Labels.Rect, ticks : List(Chart.Tick), hi : F32 }

	# The axis in the room under the key: the count scale, its step widened
	# (1, 2, 5, 10 sessions) until its ticks stand tick_least apart, the
	# ticks' labels right-aligned tick_gap before the bars.
	weeks_axis : Scene.Measure, Ui.Model, Labels.Rect -> WeeksAxis
	weeks_axis = |measure, model, room| {
		weeks = model.lifts.strength.weeks
		top = (weeks_head(measure, weeks, room)).bars_top
		h = F32.max(1.0, room.y + room.h - weeks_foot - top)
		sc = spaced(count_scale(weeks), weeks, h)
		scale = { lo: 0.0, hi: sc.hi }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, sc.step, Points)
		x = room.x + List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, small_size, Data))) + tick_gap
		box = { x, y: top, w: room.x + room.w - x, h }
		{ box, ticks: Chart.ticks(scale, box, sc.step, Points), hi: sc.hi }
	}

	# a count scale whose ticks stand at least tick_least apart in `h`
	spaced : { hi : F32, step : F32 }, List(Db.StrengthWeek), F32 -> { hi : F32, step : F32 }
	spaced = |sc, weeks, h|
		if h * sc.step / sc.hi >= tick_least or sc.step >= sc.hi {
			sc
		} else {
			step = if (sc.step == 1.0 or sc.step == 10.0) sc.step * 2.0 else if (sc.step == 2.0) 5.0 else sc.step * 2.0
			most = List.fold(weeks, 3, |a, w| I64.max(a, w.total))
			k = F32.round_to_i64_try(step) ?? 1
			spaced({ hi: I64.to_f32(((most + k - 1) // k) * k), step }, weeks, h)
		}

	# Sessions a week on a scale from zero to at least three, its top on a
	# round count, with a tick at every step of 1, 2 or 5 sessions that
	# leaves at most five on the bars' height.
	count_scale : List(Db.StrengthWeek) -> { hi : F32, step : F32 }
	count_scale = |weeks| {
		top = List.fold(weeks, 3, |a, w| I64.max(a, w.total))
		step = Chart.nice_step({ lo: 0.0, hi: I64.to_f32(top) }, 5)
		round = I64.max(1, F32.round_to_i64_try(step) ?? 1)
		{ hi: I64.to_f32(((top + round - 1) // round) * round), step: I64.to_f32(round) }
	}

	# a week's bar: bar_share of its slot, centred in it
	bar_share : F32
	bar_share = 0.7

	# ── the monthly weight chart ───────────────────────────────────────────
	ton_heading : Str
	ton_heading = "monthly weight moved - volume, not strength"

	# a month the chart plots: one with sets logged. A month with none has
	# no total to show, so it is a gap and never a zero
	plotted : Db.TonMonth -> Bool
	plotted = |m| m.covered > 0

	# a month whose total stands as a whole month's: finished, with at least
	# half its sessions logged. It wears a filled dot; a month under half
	# logged, and the month in progress, are part of a month's volume and
	# wear the hollow ring
	whole : Db.TonMonth -> Bool
	whole = |m| !(m.partial) and measured(m)

	# a month's place on the axis: its name, the month in progress's too
	month_label : Db.TonMonth -> Str
	month_label = |m| month_name(m.month)

	# a month's total over its point, the month in progress's "so far"
	value_label : [Metric, Imperial], Db.TonMonth -> Str
	value_label = |units, m| if (m.partial) "${ton_label(units, m.kg)} so far" else ton_label(units, m.kg)

	# under the name, how many of the month's strength sessions have their
	# sets logged; a month with no strength session says so
	coverage_label : Db.TonMonth -> Str
	coverage_label = |m| if (m.total <= 0) "no session" else logged_text(m)

	# the key's two marks, in the words the key writes after each
	ton_key_names : List({ name : Str, whole : Bool })
	ton_key_names = [{ name: "half or more logged", whole: Bool.True }, { name: "under half, or so far", whole: Bool.False }]

	# The key, drawn only while a month shown is under half logged, as the
	# coverage row is: the ring alone, and the dot before it where a card
	# both_from wide holds both on its row. The dot is the plain mark, and
	# the coverage row says why a ring is hollow.
	both_from : F32
	both_from = 266

	ton_key_for : List(Db.TonMonth), F32 -> List({ name : Str, whole : Bool })
	ton_key_for = |ms, w|
		if (List.any(ms, under_half)) List.keep_if(ton_key_names, |k| !(k.whole) or w >= both_from) else []

	# a YYYY-MM month as a count of months, and back
	month_index : Str -> I64
	month_index = |ym| {
		b = Str.to_utf8(ym)
		y = I64.from_str(Str.from_utf8_lossy(List.take_first(b, 4))) ?? 0
		m = I64.from_str(Str.from_utf8_lossy(List.drop_first(b, 5))) ?? 1
		y * 12 + m - 1
	}

	month_at : I64 -> Str
	month_at = |i| {
		m = i % 12 + 1
		"${I64.to_str(i // 12)}-${if (m < 10) "0" else ""}${I64.to_str(m)}"
	}

	# The months the axis runs over: the last `k` calendar months up to the
	# newest month on record, none before the oldest. A month with no
	# strength session has no row, so it stands as a month of no session
	# rather than closing the gap between its neighbours.
	ton_slots : List(Db.TonMonth), U64 -> List(Db.TonMonth)
	ton_slots = |ms, k|
		match (List.first(ms), List.last(ms)) {
			(Ok(a), Ok(b)) => {
				end = month_index(b.month)
				span = I64.to_u64_try(end - month_index(a.month) + 1) ?? 1
				n = U64.min(k, U64.max(span, 1))
				List.map_with_index(
					List.repeat({}, n),
					|_u, j| {
						name = month_at(end - U64.to_i64_wrap(n - 1 - j))
						(List.find_first(ms, |m| m.month == name)) ?? { month: name, kg: 0.0, covered: 0, total: 0, partial: Bool.False }
					},
				)
			}
			_ => []
		}

	# the widest text a month's slot holds: its value, its name, and while
	# the coverage row shows its coverage
	slot_w : Scene.Measure, [Metric, Imperial], Bool, Db.TonMonth -> F32
	slot_w = |measure, units, cover, m| {
		value = if (plotted(m)) measure(value_label(units, m), small_size, Data) else 0.0
		name = measure(month_label(m), small_size, Data)
		covered = if (cover) measure(coverage_label(m), small_size, Data) else 0.0
		F32.max(value, F32.max(name, covered))
	}

	# the room between two months' texts side by side
	slot_gap : F32
	slot_gap = 12.0

	# The months the chart shows in `w`: the most, up to `k`, whose slots
	# each hold their widest text with slot_gap to spare, newest on the
	# right.
	ton_months : Scene.Measure, [Metric, Imperial], List(Db.TonMonth), F32, U64 -> List(Db.TonMonth)
	ton_months = |measure, units, ms, w, k| {
		slots = ton_slots(ms, k)
		n = List.len(slots)
		cover = List.any(slots, under_half)
		widest = List.fold(slots, 0.0, |a, m| F32.max(a, slot_w(measure, units, cover, m)))
		if (n == 0 or k <= 1 or w / U64.to_f32(n) >= widest + slot_gap) slots else ton_months(measure, units, ms, w, k - 1)
	}

	# the most months the chart shows, the year the database reads
	ton_most : U64
	ton_most = 12

	# The joins, as runs of one kind each, between two plotted months side
	# by side: Solid when both are whole, Thin otherwise. A month that is
	# not plotted breaks the line, and a run shares its end point with the
	# next when the two meet at a plotted month.
	Join : [Solid, Thin]

	join_runs : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ kind : Join, pts : List(Labels.Pt) })
	join_runs = |ms, at|
		(
			List.fold(
				List.map_with_index(List.drop_first(ms, 1), |m, i| { m, i }),
				{ runs: [], open: Bool.False },
				|acc, e| {
					prev = (List.get(ms, e.i)) ?? e.m
					if plotted(prev) and plotted(e.m) {
						kind = if (whole(prev) and whole(e.m)) Solid else Thin
						b = at(e.i + 1, e.m.kg)
						match List.last(acc.runs) {
							Ok(r) if acc.open and r.kind == kind => { runs: List.append(List.drop_last(acc.runs, 1), { kind, pts: List.append(r.pts, b) }), open: Bool.True }
							_ => { runs: List.append(acc.runs, { kind, pts: [at(e.i, prev.kg), b] }), open: Bool.True }
						}
					} else {
						{ runs: acc.runs, open: Bool.False }
					}
				},
			)
		).runs

	# The chart's plot runs the card's width from under its heading and a
	# value label's room down to the months' row, and, while a month shown
	# is under half logged, the coverage row and the key's row under it;
	# each month shown stands at the middle of its equal slot, its total
	# from zero at the plot's bottom to the heaviest plotted month at its
	# top.
	TonGeom : { box : Labels.Rect, slots : List(Db.TonMonth), hi : F64, cover : Bool, key : List(TonKey) }

	# the heading's row and the value labels' room over the plot's top, the
	# gap over the months' row, and each row under the plot
	ton_top : F32
	ton_top = 30

	rows_gap : F32
	rows_gap = 7

	row_pitch : F32
	row_pitch = 13

	ton_geom : Scene.Measure, Ui.Model, Labels.Rect -> TonGeom
	ton_geom = |measure, model, room| {
		slots = ton_months(measure, model.lifts.strength.mass, model.lifts.strength.tonnage, room.w, ton_most)
		cover = List.any(slots, under_half)
		names = ton_key_for(slots, room.w)
		rows = 1.0 + (if (cover) 1.0 else 0.0) + (if (List.is_empty(names)) 0.0 else 1.0)
		box = { x: room.x, y: room.y + ton_top, w: room.w, h: F32.max(0.0, room.h - ton_top - rows_gap - rows * row_pitch) }
		key_y = box.y + box.h + rows_gap + (rows - 1.0) * row_pitch
		{ box, slots, hi: List.fold(List.keep_if(slots, plotted), 1.0, |a, m| F64.max(a, m.kg)), cover, key: key_at(measure, names, room.x, key_y, room.x + room.w) }
	}

	ton_least : F32
	ton_least = 10.0

	# whether the chart draws: from the second finished month, with a month
	# logged, in a card that leaves it its least height
	ton_drawn : Scene.Measure, Ui.Model, LiftPage.Page -> Bool
	ton_drawn = |measure, model, page| page.charts and ton_charted(model.lifts.strength.tonnage) and !(none_logged(model.lifts.strength.tonnage)) and (ton_geom(measure, model, Marks.room(page.tons))).box.h >= ton_least and !(bare(model))

	slot_x : TonGeom, U64 -> F32
	slot_x = |g, i| g.box.x + (U64.to_f32(i) + 0.5) * g.box.w / U64.to_f32(U64.max(1, List.len(g.slots)))

	ton_at : TonGeom -> (U64, F64 -> Labels.Pt)
	ton_at = |g| |i, kg| { x: slot_x(g, i), y: g.box.y + g.box.h - f32(kg / g.hi) * g.box.h }

	# The key from (left, top): a swatch of each mark the chart draws, then
	# its words, the next swatch key_gap past the words' end; an item that
	# would pass the right edge starts a row below.
	TonKey : { name : Str, whole : Bool, at : Labels.Pt, text_x : F32, y : F32 }

	key_at : Scene.Measure, List({ name : Str, whole : Bool }), F32, F32, F32 -> List(TonKey)
	key_at = |measure, names, left, top, right| {
		r = Theme.dot_r
		(
			List.fold(
				names,
				{ x: left, y: top, row: [] },
				|acc, k| {
					tw = measure(k.name, Marks.key_size, Prose)
					lead = |at| Marks.label_x({ x: at, y: 0.0, w: 2.0 * r, h: 2.0 * r })
					wrap = acc.x > left and lead(acc.x) + tw > right
					x = if (wrap) left else acc.x
					y = if (wrap) (acc.y + row_pitch) else acc.y
					text_x = lead(x)
					{ x: text_x + tw + key_gap, y, row: List.append(acc.row, { name: k.name, whole: k.whole, at: { x: x + r, y: y + small_size / 2.0 }, text_x, y }) }
				},
			)
		).row
	}

	# the box a point's mark covers, a dot or a ring
	pt_box : Labels.Pt -> Labels.Rect
	pt_box = |p| {
		r = Marks.dot_r(Data)
		{ x: p.x - r, y: p.y - r, w: 2.0 * r, h: 2.0 * r }
	}

	# ── the footer ─────────────────────────────────────────────────────────
	hint_text : Str
	hint_text = "click or up/down a lift   / find   TAB ${Chrome.tab_word(9)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the hint while the open lift's movement shows, its keys first
	demo_hint_text : Str
	demo_hint_text = "drag turn   SPACE pause   , slower   1 2 3 watch for   W wrong/right   B body   up/down a lift   R reload   S screenshot   ESC quit"

	# the hint while a lift's closest movement shows, which has no mistake
	# to watch for
	closest_hint_text : Str
	closest_hint_text = "drag turn   SPACE pause   , slower   B body   up/down a lift   R reload   S screenshot   ESC quit"

	# the hint while the find field is open, which takes every key it names
	find_hint_text : Str
	find_hint_text = "type to find   up/down choose   ENTER keep   ESC back"

	# the hints on the coach's picks: while the open exercise's movement
	# shows, its keys first; before any pick, the switch and the window's;
	# otherwise the picks' own
	picks_hint_text : Str
	picks_hint_text = "drag turn   SPACE pause   , slower   1 2 3 watch for   W wrong/right   up/down a pick   / library   yours / suggested   ESC quit"

	picks_list_hint_text : Str
	picks_list_hint_text = "click or up/down a pick   / library   yours / suggested   TAB ${Chrome.tab_word(9)}   R reload   U update   S screenshot   ESC quit"

	no_picks_hint_text : Str
	no_picks_hint_text = "yours / suggested modes   / library   TAB ${Chrome.tab_word(9)}   R reload   U update   S screenshot   ESC quit"

	# the footer's text for the page as it stands
	hint_of : Ui.Model -> Str
	hint_of = |model|
		if model.lifts.find.on {
			find_hint_text
		} else if LiftPage.suggested(model) {
			if (LiftPage.shows_body(model)) picks_hint_text else if (lone(model)) no_picks_hint_text else picks_list_hint_text
		} else if LiftPage.shows_body(model) {
			sub = LiftPage.subject(model)
			if (DemoCatalog.closest_of(sub.lift, sub.exercise).is_ok()) closest_hint_text else demo_hint_text
		} else {
			hint_text
		}

	# ── the page ───────────────────────────────────────────────────────────
	# With no strength session on record the athlete's own lifts are one
	# line in one card saying what fills it: no list, no stage, no charts of
	# empty weeks. The line is the first run while no activity exists at all.
	# The coach's picks need no session, so their page keeps its shape.
	bare : Ui.Model -> Bool
	bare = |model| !(LiftPage.suggested(model)) and model.lifts.strength.last.id < 0

	# On the coach's picks with nothing to open, before any ask or for an
	# ask that left everything out, one card spans the top row and says so:
	# no rows, no body, no numbers. The charts' row under it stays the page's.
	lone : Ui.Model -> Bool
	lone = |model| LiftPage.suggested(model) and LiftPage.open_exercise(model) == "" and !(model.lifts.find.on)

	picks_card : LiftPage.Page -> Labels.Rect
	picks_card = |p| { x: p.list.x, y: p.list.y, w: p.facts.x + p.facts.w - p.list.x, h: p.list.h }

	# The lone card's lines: before any ask the mode's line, 13 and muted as
	# the athlete's own empty card writes it; for an ask with no pick, the
	# list's heading and the coach's left-out line, never cut.
	picks_card_texts : Ui.Model, Scene.Measure, Labels.Rect -> List(Labels.Label(Scene.Item))
	picks_card_texts = |model, measure, card| {
		room = Marks.room(card)
		at = |str, sz, y, c| Scene.fixed(measure, Scene.data(str, sz, c), { x: room.x, y, align: Left }, card)
		match LiftPage.pick_set(model) {
			NoSet => List.map_with_index(Wrap.to_room(measure, LiftPicks.empty_text(model.coach.on), 13.0, Data, room.w), |l, i| at(l, 13.0, room.y + 2.0 + U64.to_f32(i) * 17.0, Theme.ink_muted))
			Set(_) => {
				head = Wrap.to_room(measure, LiftPicks.heading(model, Bool.False), LiftList.head_size, Data, room.w)
				left = Wrap.to_room(measure, LiftPicks.left_line(model), LiftList.head_size, Data, room.w)
				drop = (LiftList.head_pitch - LiftList.head_size) / 2.0
				List.concat(
					List.map_with_index(head, |l, i| at(l, LiftList.head_size, room.y + drop + U64.to_f32(i) * LiftList.head_pitch, Theme.ink_muted)),
					List.map_with_index(left, |l, i| at(l, LiftList.head_size, room.y + drop + U64.to_f32(List.len(head) + i) * LiftList.head_pitch, Theme.ink_faint)),
				)
			}
		}
	}

	empty_text : Ui.Model -> Str
	empty_text = |model| if (Chrome.first_run(model)) Chrome.first_run_text(Chrome.answers(model)) else no_lifts_text

	no_lifts_text : Str
	no_lifts_text = "no strength session yet - record a weight training session on Strava, then press U to sync"

	lone_card : Ui.Model, LiftPage.Page -> Labels.Rect
	lone_card = |model, p| {
		top = p.list.y
		{ x: Theme.edge_l, y: top, w: Theme.right_edge(model.win.w) - Theme.edge_l, h: model.win.h - Theme.card_floor - top }
	}

	# the cards the tab draws, the one list it draws them from and the gate
	# judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| boxes_of(model, LiftFacts.page(model))

	boxes_of : Ui.Model, LiftPage.Page -> List(Labels.Mark)
	boxes_of = |model, p| {
		chart_cards = if (p.charts) [Marks.figure("sessions each week", p.weeks), Marks.figure("monthly weight", p.tons)] else []
		if bare(model) {
			[Marks.figure("lifts", lone_card(model, p))]
		} else if lone(model) {
			List.prepend(chart_cards, Marks.figure("lifts", picks_card(p)))
		} else {
			List.concat(if (!(LiftPage.suggested(model)) and List.is_empty(model.lifts.strength.lifts)) [Marks.figure("lifts", p.list), Marks.figure("numbers", LiftFacts.merged(p))] else [Marks.figure("lifts", p.list), Marks.figure("stage", p.stage), Marks.figure("numbers", p.facts)], if (p.charts) [Marks.figure("sessions each week", p.weeks), Marks.figure("monthly weight", p.tons)] else [])
		}
	}

	# What one frame draws from: the page, the list, the stage and the
	# numbers placed once, in the window's own fonts or the gate's
	# (frame_with).
	Frame : { page : LiftPage.Page, list : LiftList.View, stage : LiftStage.Drawn, card : LiftFacts.Card }

	frame_with : Ui.Model, Scene.Measure -> Frame
	frame_with = |model, measure| {
		page = LiftFacts.page(model)
		{ page, list: LiftList.view(model, measure, page.list), stage: LiftStage.drawn(model, measure, page), card: LiftFacts.card(model, measure, page) }
	}

	# every string the view writes, placed
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| scene_with(model, measure, frame_with(model, measure))

	scene_with : Ui.Model, Scene.Measure, Frame -> List(Labels.Placed(Scene.Item))
	scene_with = |model, measure, f| Labels.place(texts(model, measure, f), obstacles(model, measure, f))

	# what a label that picks its spot keeps clear of: the chrome, the
	# stage's points and line, and the monthly chart's points and its line
	obstacles : Ui.Model, Scene.Measure, Frame -> Labels.Obstacles
	obstacles = |model, measure, f| {
		stage_boxes = List.map(List.concat(LiftStage.marks(f.stage), LiftFacts.marks(f.card)), |m| m.box)
		stage_segs = match f.stage.plot {
			Ok(p) => LiftStage.segs(p)
			Err(_) => []
		}
		if ton_drawn(measure, model, f.page) {
			g = ton_geom(measure, model, Marks.room(f.page.tons))
			{ boxes: List.join([Chrome.boxes(model, measure), stage_boxes, List.map(ton_marks(g), |m| m.box)]), segs: List.concat(stage_segs, ton_segs(g.slots, ton_at(g))) }
		} else {
			{ boxes: List.concat(Chrome.boxes(model, measure), stage_boxes), segs: stage_segs }
		}
	}

	# the monthly chart's shapes the gate holds text off: each plotted
	# month's dot or ring, and each key swatch
	ton_marks : TonGeom -> List(Labels.Mark)
	ton_marks = |g| {
		at = ton_at(g)
		List.concat(
			List.keep_oks(List.map_with_index(g.slots, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ key: "the ${month_label(e.m)} monthly point", box: pt_box(at(e.i, e.m.kg)) }) else Err(Unplotted)),
			List.map(g.key, |k| { key: "the ${k.name} swatch", box: pt_box(k.at) }),
		)
	}

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure, Frame -> List(Labels.Label(Scene.Item))
	texts = |model, measure, f| texts_of(model, measure, f, LiftStage.texts(measure, f.stage))

	# the view's words with `stage` for the stage's
	texts_of : Ui.Model, Scene.Measure, Frame, List(Labels.Label(Scene.Item)) -> List(Labels.Label(Scene.Item))
	texts_of = |model, measure, f, stage| {
		panel = Labels.panel(model.win)
		at_in = |region| |str, sz, x, y, c| Scene.fixed(measure, Scene.data(str, sz, c), { x, y, align: Left }, region)
		# the lead, every view's (Chrome.title_row)
		lead = List.concat(Chrome.title_texts(measure, model.win.w, LiftPage.title(measure, model), panel), LiftPage.switch_texts(measure, model))
		hint = hint_of(model)
		footer = Chrome.foot(model, measure, hint)
		if bare(model) {
			bare_card = lone_card(model, f.page)
			room = Marks.room(bare_card)
			said = List.map_with_index(Wrap.to_room(measure, empty_text(model), 13.0, Data, room.w), |l, i| at_in(bare_card)(l, 13.0, room.x, room.y + 2.0 + U64.to_f32(i) * 17.0, Theme.ink_muted))
			List.join([lead, said, footer])
		} else if lone(model) {
			List.join([lead, picks_card_texts(model, measure, picks_card(f.page)), weeks_texts(model, measure, f.page), ton_texts(model, measure, f.page), footer])
		} else {
			List.join([lead, LiftList.texts(model, measure, f.list), stage, LiftFacts.texts(measure, f.card), weeks_texts(model, measure, f.page), ton_texts(model, measure, f.page), footer])
		}
	}

	# The sessions card's text: its heading, its key's names, the axis's two
	# ends under the bars, the oldest left and the running week right (the
	# running week alone where both do not fit side by side), and each tick
	# right-aligned before the bars.
	weeks_texts : Ui.Model, Scene.Measure, LiftPage.Page -> List(Labels.Label(Scene.Item))
	weeks_texts = |model, measure, page|
		if !(page.charts) {
			[]
		} else {
			room = Marks.room(page.weeks)
			card = page.weeks
			at = |s, x, y, c, align| Scene.fixed(measure, Scene.data(s, small_size, c), { x, y, align }, card)
			head = weeks_head(measure, model.lifts.strength.weeks, room)
			heading = List.map_with_index(Wrap.to_room(measure, weeks_heading, small_size, Data, room.w), |l, i| at(l, room.x, room.y + small_drop + U64.to_f32(i) * small_pitch, Theme.ink_faint, Left))
			key = List.map(head.key, |k| Scene.fixed(measure, Scene.prose(k.name, Marks.key_size, Theme.ink_muted), { x: k.text_x, y: k.swatch.y + (k.swatch.h - Marks.key_size) / 2.0, align: Left }, card))
			chart =
				if List.is_empty(model.lifts.strength.weeks) {
					[]
				} else {
					wa = weeks_axis(measure, model, room)
					ends_y = wa.box.y + wa.box.h + 4.5
					both = measure("12 weeks ago", small_size, Data) + 8.0 + measure("this week so far", small_size, Data) <= room.x + room.w - wa.box.x
					List.join([
						if (both) [at("12 weeks ago", wa.box.x, ends_y, Theme.ink_faint, Left)] else [],
						[at("this week so far", room.x + room.w, ends_y, Theme.ink_faint, Right)],
						List.map(wa.ticks, |t| at(t.label, wa.box.x - tick_gap, t.y - small_size / 2.0, Theme.ink_faint, Right)),
					])
				}
			List.join([heading, key, chart])
		}

	# The monthly card's text: its heading; with no month logged, that no
	# month has its sets logged; under two finished months the words that
	# stand in for the chart and the months it has under them; from the
	# second, each month's name under its slot, the month in progress's
	# ending at the card's edge, each plotted month's total over its point,
	# and while a month shown is under half logged each month's coverage and
	# the key.
	ton_texts : Ui.Model, Scene.Measure, LiftPage.Page -> List(Labels.Label(Scene.Item))
	ton_texts = |model, measure, page|
		if !(page.charts) {
			[]
		} else {
			sv = model.lifts.strength
			units = sv.mass
			room = Marks.room(page.tons)
			card = page.tons
			at = |s, x, y, c, align| Scene.fixed(measure, Scene.data(s, small_size, c), { x, y, align }, card)
			heading = List.map_with_index(Wrap.to_room(measure, ton_heading, small_size, Data, room.w), |l, i| at(l, room.x, room.y + small_drop + U64.to_f32(i) * small_pitch, Theme.ink_faint, Left))
			words_at = |text, y| List.map_with_index(Wrap.to_room(measure, text, small_size, Data, room.w), |l, i| at(l, room.x, y + small_drop + U64.to_f32(i) * small_pitch, Theme.ink_muted, Left))
			below = room.y + small_pitch + 8.0
			body =
				if none_logged(sv.tonnage) {
					words_at(none_logged_text, below)
				} else if ton_drawn(measure, model, page) {
					g = ton_geom(measure, model, room)
					pt_at = ton_at(g)
					# a label centred under its slot, held inside the card's room
					under = |label, i, y| {
						w = measure(label, small_size, Data)
						x = F32.max(room.x + w / 2.0, F32.min(room.x + room.w - w / 2.0, slot_x(g, i)))
						at(label, x, y, Theme.ink_faint, Center)
					}
					months_y = g.box.y + g.box.h + rows_gap
					List.join([
						List.map_with_index(g.slots, |m, i| under(month_label(m), i, months_y)),
						if (g.cover) List.map_with_index(g.slots, |m, i| under(coverage_label(m), i, months_y + row_pitch)) else [],
						List.keep_oks(List.map_with_index(g.slots, |m, i| { m, i }), |e| if (plotted(e.m)) Ok(at(value_label(units, e.m), pt_at(e.i, e.m.kg).x, pt_at(e.i, e.m.kg).y - small_size - Marks.dot_r(Data) - 1.5, Theme.ink, Center)) else Err(Unplotted)),
						List.map(g.key, |k| Scene.fixed(measure, Scene.prose(k.name, Marks.key_size, Theme.ink_muted), { x: k.text_x, y: k.y - (Marks.key_size - small_size) / 2.0, align: Left }, card)),
					])
				} else if !(ton_charted(sv.tonnage)) {
					words = words_at(ton_short_text(finished(sv.tonnage)), below)
					cap_y = below + U64.to_f32(List.len(words)) * small_pitch + 4.0
					List.concat(words, List.map_with_index(List.join(List.map(tonnage_caption(units, sv.tonnage), |l| Wrap.to_room(measure, l, small_size, Data, room.w))), |t, i| at(t, room.x, cap_y + small_drop + U64.to_f32(i) * small_pitch, Theme.ink_faint, Left)))
				} else {
					[]
				}
			List.concat(heading, body)
		}

	# the shapes no text may cover but its own: the pills, the cards, the
	# list's sparklines, marks and scrollbar, the stage's points and chips,
	# the numbers card's, the sessions chart and its key's swatches, and,
	# while the monthly chart draws, its points and its key's swatches
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| marks_with(model, measure, frame_with(model, measure))

	marks_with : Ui.Model, Scene.Measure, Frame -> List(Labels.Mark)
	marks_with = |model, measure, f| {
		p = f.page
		switch = if (LiftPage.switch_shown(measure, model)) Segmented.marks(LiftPage.mode_control(measure, model)) else []
		if bare(model) {
			List.join([Chrome.marks(model), switch, boxes_of(model, p)])
		} else {
			weeks_room = Marks.room(p.weeks)
			wa = weeks_axis(measure, model, weeks_room)
			List.join([
				Chrome.marks(model),
				switch,
				boxes_of(model, p),
				LiftList.marks(f.list),
				LiftStage.marks(f.stage),
				LiftFacts.marks(f.card),
				if (List.is_empty(model.lifts.strength.weeks) or !(p.charts)) [] else [{ key: "the weeks chart", box: { ..wa.box, h: wa.box.h + 1.0 } }],
				if (p.charts) List.map((weeks_head(measure, model.lifts.strength.weeks, weeks_room)).key, |k| { key: "the ${k.name} swatch", box: k.swatch }) else [],
				if (ton_drawn(measure, model, p)) ton_marks(ton_geom(measure, model, Marks.room(p.tons))) else [],
			])
		}
	}

	# A frame places the page once, in the fonts the window draws with, and
	# every shape and text reads that one placing. The lift's movement is a
	# picture drawn over the view (main.roc's paint_demo!), so the stage's
	# chips and words for it are drawn after it (draw_layer!).
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		f = frame_with(model, measure)
		Marks.draw!(frame, shapes_of(model, measure, f, LiftStage.chart_shapes(f.stage)))
		Scene.draw!(frame, model, Labels.place(texts_of(model, measure, f, LiftStage.base_texts(measure, f.stage)), obstacles(model, measure, f)))
		Ok({})
	}

	# the movement's chips, their icons and their words, over its picture
	draw_layer! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw_layer! = |model, frame| {
		measure = Scene.measure_of(model)
		st = LiftStage.drawn(model, measure, LiftFacts.page(model))
		Marks.draw!(frame, LiftStage.layer_shapes(st))
		List.for_each!(
			LiftStage.icons(st.st),
			|ic|
				match List.find_first(model.icons, |i| i.name == ic.file) {
					Ok(i) => Marks.icon!(frame, i.tex, ic.box, if (ic.on) Theme.ink else Theme.ink_muted)
					Err(_) => {}
				},
		)
		Scene.draw!(frame, model, Labels.place(LiftStage.lay_texts(measure, st.st), { boxes: [], segs: [] }))
		Ok({})
	}

	# the marks under the text: the cards, the list's, the stage's, the
	# numbers card's, the sessions key's swatches, then the two charts
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| shapes_with(model, measure, frame_with(model, measure))

	shapes_with : Ui.Model, Scene.Measure, Frame -> List(Marks.Shape)
	shapes_with = |model, measure, f| shapes_of(model, measure, f, LiftStage.shapes(f.stage))

	# the view's marks with `stage` for the stage's
	shapes_of : Ui.Model, Scene.Measure, Frame, List(Marks.Shape) -> List(Marks.Shape)
	shapes_of = |model, measure, f, stage| {
		switch = if (LiftPage.switch_shown(measure, model)) Segmented.shapes(LiftPage.mode_control(measure, model), model.mouse_x, model.mouse_y) else []
		if bare(model) {
			List.concat(Marks.boxes(boxes_of(model, f.page)), switch)
		} else if lone(model) {
			List.join([Marks.boxes(boxes_of(model, f.page)), switch, key_shapes(model, measure, f.page), Chart.shapes(charts_of(model, measure, f.page))])
		} else {
			List.join([Marks.boxes(boxes_of(model, f.page)), switch, LiftList.shapes(model, f.list), stage, LiftFacts.shapes(f.card), key_shapes(model, measure, f.page), Chart.shapes(charts_of(model, measure, f.page))])
		}
	}

	# the sessions key's swatches, in the colours the stacks draw their parts
	key_shapes : Ui.Model, Scene.Measure, LiftPage.Page -> List(Marks.Shape)
	key_shapes = |model, measure, page|
		if !(page.charts) {
			[]
		} else {
			List.join(List.map((weeks_head(measure, model.lifts.strength.weeks, Marks.room(page.weeks))).key, |k| Marks.swatch_bar(k.swatch, Chart.stressed(Chart.color(k.role), Plain))))
		}

	# The charts of all lifting as the chart module draws them: the weeks as
	# stacks on their count axis, a rule at each count above zero, sessions
	# with sets in lifting's colour at the base and those without in the
	# neutral ink, the running week faded; and, from the second finished
	# month (ton_charted), the total of each month shown (ton_series) and the
	# key's marks.
	charts : Ui.Model, Scene.Measure -> List(Chart.Series)
	charts = |model, measure| charts_of(model, measure, LiftFacts.page(model))

	charts_of : Ui.Model, Scene.Measure, LiftPage.Page -> List(Chart.Series)
	charts_of = |model, measure, page| {
		sv = model.lifts.strength
		n_w = List.len(sv.weeks)
		weeks =
			if n_w > 0 and !(bare(model)) and page.charts {
				wa = weeks_axis(measure, model, Marks.room(page.weeks))
				slot = wa.box.w / U64.to_f32(n_w)
				bw = slot * bar_share
				unit_h = wa.box.h / wa.hi
				base = wa.box.y + wa.box.h
				stack = |w, i| {
					with_h = I64.to_f32(w.with_sets) * unit_h
					without_h = I64.to_f32(w.total - w.with_sets) * unit_h
					{ box: { x: wa.box.x + U64.to_f32(i) * slot + (slot - bw) / 2.0, y: base - with_h - without_h, w: bw, h: with_h + without_h }, parts: [{ len: with_h, role: Strength }, { len: without_h, role: Compare }], stress: if (i + 1 == n_w) Running else Plain }
				}
				[
					Grid({ ys: List.keep_oks(wa.ticks, |t| if (t.v > 0.0) Ok(t.y) else Err(Zero)), x0: wa.box.x, x1: wa.box.x + wa.box.w }),
					Stacks({ stacks: List.map_with_index(sv.weeks, stack) }),
					Baseline({ x0: wa.box.x, x1: wa.box.x + wa.box.w, y: base }),
				]
			} else {
				[]
			}
		tonnage =
			if ton_drawn(measure, model, page) {
				g = ton_geom(measure, model, Marks.room(page.tons))
				key = g.key
				List.concat(
					ton_series(g.slots, ton_at(g)),
					[
						Dots({ pts: List.keep_oks(key, |k| if (k.whole) Ok(k.at) else Err(Part)), size: Changed, role: Strength }),
						Hollow({ pts: List.keep_oks(key, |k| if (k.whole) Err(Whole) else Ok(k.at)), role: Compare }),
					],
				)
			} else {
				[]
			}
		List.concat(weeks, tonnage)
	}

	# The monthly chart's series: each run of whole months a smoothed line in
	# lifting's colour, each run touching a part month dashed in the neutral
	# ink, a dot on every whole month and a hollow ring on every part month,
	# under half logged or in progress. A month that is not plotted is a gap.
	ton_series : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Chart.Series)
	ton_series = |ms, at| {
		pts = ton_points(ms, at)
		List.join([
			List.map(
				join_runs(ms, at),
				|run|
					match run.kind {
						Solid => Line({ pts: run.pts, role: Strength, how: Smooth })
						Thin => Unmeasured({ pts: run.pts, role: Compare })
					},
			),
			[
				Dots({ pts: List.keep_oks(pts, |p| if (p.whole) Ok(p.at) else Err(Part)), size: Changed, role: Strength }),
				Hollow({ pts: List.keep_oks(pts, |p| if (p.whole) Err(Whole) else Ok(p.at)), role: Compare }),
			],
		])
	}

	# the chart's points: one per plotted month, in its month's slot, and
	# whether the month is whole (a dot) or a part (a ring)
	ton_points : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ at : Labels.Pt, whole : Bool })
	ton_points = |ms, at| List.keep_oks(List.map_with_index(ms, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ at: at(e.i, e.m.kg), whole: whole(e.m) }) else Err(Unplotted))

	# the line's segments, point to point, for the labels to keep off
	ton_segs : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Labels.Seg)
	ton_segs = |ms, at| List.join(List.map(join_runs(ms, at), |run| List.map2(List.drop_last(run.pts, 1), List.drop_first(run.pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })))
}

# half the sessions logged is the bar a month's total needs
expect Strength.measured({ month: "2026-10", kg: 1.0, covered: 5, total: 10, partial: Bool.False })
expect !(Strength.measured({ month: "2026-08", kg: 1.0, covered: 3, total: 7, partial: Bool.False }))
expect Strength.month_name("2026-11") == "Nov" and Strength.month_name("bad") == "bad"
# the lines under the words that stand in for the monthly chart name the
# last complete month and the month in progress, each with its coverage
expect Strength.tonnage_caption(Metric, [{ month: "2026-10", kg: 18400.0, covered: 6, total: 10, partial: Bool.False }, { month: "2026-11", kg: 3300.0, covered: 1, total: 3, partial: Bool.True }]) == ["Oct 18.4 t, 6 of 10 logged", "Nov 3.3 t so far, 1 of 3 logged"]
expect Strength.tonnage_caption(Imperial, [{ month: "2026-10", kg: 8346.0, covered: 6, total: 10, partial: Bool.False }]) == ["Oct 18.4k lb, 6 of 10 logged"]
# the chart draws from the second finished month; the month in progress
# never counts, and before the second the words say which case; with no
# month logged at all the words say that
expect {
	m = |month, partial| { month, kg: 1000.0, covered: 1, total: 1, partial }
	!(Strength.ton_charted([m("2026-11", Bool.True)]))
		and !(Strength.ton_charted([m("2026-10", Bool.False), m("2026-11", Bool.True)]))
		and Strength.ton_charted([m("2026-09", Bool.False), m("2026-10", Bool.False)])
		and Strength.ton_short_text(Strength.finished([m("2026-11", Bool.True)])) == "no month finished yet; the chart starts once two have"
		and Strength.ton_short_text(Strength.finished([m("2026-10", Bool.False), m("2026-11", Bool.True)])) == "one month finished so far; the chart starts once two have"
		and Strength.none_logged([{ ..m("2026-10", Bool.False), covered: 0 }]) and Strength.none_logged([]) and !(Strength.none_logged([m("2026-10", Bool.False)]))
}
# pounds round to whole pounds; kilograms keep one decimal
expect Strength.weight_label(Imperial, 11.3398) == "25 lb" and Strength.weight_label(Metric, 11.3398) == "11.3 kg"
expect Strength.ton_label(Imperial, 8346.0) == "18.4k lb" and Strength.ton_label(Metric, 18400.0) == "18.4 t"

# the chart plots every month with sets logged: a month with none is a gap,
# never a point at zero, and breaks the line. A whole month, one finished
# with at least half its sessions logged, wears a dot, and whole months join
# smoothed; a month under half logged and the month in progress wear a
# ring, joined dashed.
expect {
	m = |mo, kg, cv, pt| { month: mo, kg, covered: cv, total: 4, partial: pt }
	ms = [m("2026-08", 9000.0, 4, Bool.False), m("2026-09", 0.0, 0, Bool.False), m("2026-10", 8000.0, 1, Bool.False), m("2026-11", 9500.0, 2, Bool.False), m("2026-12", 1200.0, 1, Bool.True)]
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	Strength.ton_points(ms, at) == [{ at: at(0, 9000.0), whole: Bool.True }, { at: at(2, 8000.0), whole: Bool.False }, { at: at(3, 9500.0), whole: Bool.True }, { at: at(4, 1200.0), whole: Bool.False }]
		and Strength.join_runs(ms, at) == [{ kind: Thin, pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)] }]
		and Strength.ton_series(ms, at) == [Unmeasured({ pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)], role: Compare }), Dots({ pts: [at(0, 9000.0), at(3, 9500.0)], size: Changed, role: Strength }), Hollow({ pts: [at(2, 8000.0), at(4, 1200.0)], role: Compare })]
		and Strength.tonnage_caption(Metric, ms) == ["Nov 9.5 t, 2 of 4 logged", "Dec 1.2 t so far, 1 of 4 logged"]
		and Strength.tonnage_caption(Metric, List.take_first(ms, 2)) == ["Sep no total, 0 of 4 logged"]
}

# whole months side by side join in one smoothed run with a dot on each
expect {
	m = |mo, kg| { month: mo, kg, covered: 4, total: 4, partial: Bool.False }
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	ms = [m("2026-09", 9000.0), m("2026-10", 9020.0), m("2026-11", 9600.0)]
	Strength.ton_series(ms, at) == [Line({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], role: Strength, how: Smooth }), Dots({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], size: Changed, role: Strength }), Hollow({ pts: [], role: Compare })]
}

# Under each month the axis names it, the month in progress by its name and
# its total "so far", and
# how many of its strength sessions have their sets logged; a month with no
# strength session says so rather than 0 of 0
expect {
	m = |mo, cv, tt, pt| { month: mo, kg: 1000.0, covered: cv, total: tt, partial: pt }
	ms = [m("2026-09", 5, 9, Bool.False), m("2026-10", 0, 0, Bool.False), m("2026-11", 0, 4, Bool.False), m("2026-12", 1, 3, Bool.True)]
	List.map(ms, Strength.month_label) == ["Sep", "Oct", "Nov", "Dec"] and List.map(ms, |x| Strength.value_label(Metric, x)) == ["1.0 t", "1.0 t", "1.0 t", "1.0 t so far"]
		and List.map(ms, Strength.coverage_label) == ["5 of 9 logged", "no session", "0 of 4 logged", "1 of 3 logged"]
}

# The axis runs over calendar months: a month with no strength session
# stands in its place as one with no session, across a year's end too; it
# starts no earlier than the oldest month on record, and holds the newest
# `k` months
expect {
	m = |mo, pt| { month: mo, kg: 1000.0, covered: 1, total: 2, partial: pt }
	months = |ms, k| List.map(Strength.ton_slots(ms, k), |s| s.month)
	gap = (List.get(Strength.ton_slots([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 12), 1)) ?? m("", Bool.False)
	months([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 12) == ["2026-09", "2026-10", "2026-11", "2026-12"]
		and gap.total == 0 and gap.covered == 0
		and months([m("2026-09", Bool.False), m("2026-11", Bool.False), m("2026-12", Bool.True)], 2) == ["2026-11", "2026-12"]
		and months([m("2025-11", Bool.False), m("2026-02", Bool.False)], 12) == ["2025-11", "2025-12", "2026-01", "2026-02"]
		and months([], 12) == []
}

# The chart shows the most months whose slots each hold their widest text,
# the newest on the right: with every month half logged, six months fit a
# column 300 wide whole; with a month under half logged its coverage must
# fit too, which leaves room for fewer
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	ms = |cv| List.map(["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"], |mo| { month: mo, kg: 18000.0, covered: cv, total: 9, partial: Bool.False })
	List.len(Strength.ton_months(w, Metric, ms(6), 300.0, 12)) == 6
		and List.map(Strength.ton_months(w, Metric, ms(4), 300.0, 12), |s| s.month) == ["2026-10", "2026-11", "2026-12"]
}

# The key stands only while a month shown is under half logged: the ring
# alone in a card under 266 wide, the dot before it in a wider one; a key
# item that would pass the right edge starts a row below
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	mo = |cv| { month: "2026-10", kg: 900.0, covered: cv, total: 9, partial: Bool.False }
	names = |ks| List.map(ks, |k| k.name)
	top = 50.0
	narrow = Strength.key_at(w, Strength.ton_key_names, 100.0, top, 300.0)
	names(Strength.ton_key_for([mo(6)], 300.0)) == []
		and names(Strength.ton_key_for([mo(2)], 248.0)) == ["under half, or so far"]
		and names(Strength.ton_key_for([mo(2)], 300.0)) == ["half or more logged", "under half, or so far"]
		and List.map(narrow, |k| k.y) == [top, top + Strength.row_pitch]
}

# the sessions chart's count axis: from zero to a round count at least
# three, its ticks a round step apart, at most five
expect {
	wk = |n| { mon: "2026-11-02", total: n, with_sets: 0 }
	Strength.count_scale([wk(1), wk(2)]) == { hi: 3.0, step: 1.0 }
		and Strength.count_scale([wk(4)]) == { hi: 4.0, step: 1.0 }
		and Strength.count_scale([wk(5)]) == { hi: 6.0, step: 2.0 }
		and Strength.count_scale([wk(8)]) == { hi: 8.0, step: 2.0 }
}

# The sessions key names only what its bars draw: lifting always logged
# names no "no sets logged" and lifting never logged no "sets logged".
expect {
	wk = |total, logged| { mon: "2026-11-02", total, with_sets: logged }
	names = |ps| List.map(ps, |p| p.name)
	names(Strength.weeks_parts([wk(1, 1), wk(2, 2)])) == ["sets logged"]
		and names(Strength.weeks_parts([wk(2, 0), wk(0, 0)])) == ["no sets logged"]
		and names(Strength.weeks_parts([wk(2, 1)])) == ["sets logged", "no sets logged"]
		and names(Strength.weeks_parts([])) == []
}
