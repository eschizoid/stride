import core.Units
import rr.Color
import rr.Draw
import Chart
import Chrome
import Db
import Labels
import LiftDemoCard
import LiftFacts
import LiftList
import LiftPage
import LiftStage
import Marks
import Scene
import Scroll
import Theme
import Ui
import Wrap

Strength :: [].{
	# The lifts tab: a page about one lift at a time. At the left the list
	# of lifts (LiftList), the last session's first, then every other lift
	# ever logged, and any of them a few typed letters away; in the middle
	# the stage (LiftStage), where the open lift's movement stands once one
	# is drawn and where until then its history is charted large; at the
	# right its numbers (LiftFacts), each missing one with its reason. Under
	# them, two charts of all lifting: strength sessions a week, split by
	# whether their sets were logged, and tonnage a month, which counts
	# volume and rises and falls with how many sessions had their sets
	# logged, so it always shows its coverage. LiftPage places the cards.

	strength_c : Color.Rgba
	strength_c = Theme.strength_c

	# an F64 ratio drawn in F32 screen space, to four decimals
	f32 : F64 -> F32
	f32 = LiftPage.f32

	# a month counts as measured when at least half its strength sessions have
	# sets; below that its tonnage says more about logging than lifting
	measured : Db.TonMonth -> Bool
	measured = |m| m.total > 0 and m.covered * 2 >= m.total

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

	# the lines under the words that stand in for the tonnage chart before
	# its second finished month: the last complete month and the month in
	# progress, each with its coverage, one per fixed text row. A month with
	# no sets logged has no tonnage, and says so rather than a 0
	tonnage_caption : [Metric, Imperial], List(Db.TonMonth) -> List(Str)
	tonnage_caption = |units, ms| {
		done = List.keep_if(ms, |m| !(m.partial))
		cur = List.keep_if(ms, |m| m.partial)
		part = |m, tail| {
			amount = if (m.covered > 0) ton_label(units, m.kg) else "no tonnage"
			"${month_name(m.month)} ${amount}${tail}, ${I64.to_str(m.covered)}/${I64.to_str(m.total)} logged"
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

	# The tonnage chart draws from the second finished month: the month in
	# progress is left off it, so with fewer than two finished months there
	# is no line, and the chart's place says so in words, as the career view
	# says a one-month history.
	finished : List(Db.TonMonth) -> U64
	finished = |ms| List.count_if(ms, |m| !(m.partial))

	ton_charted : List(Db.TonMonth) -> Bool
	ton_charted = |ms| finished(ms) >= 2

	ton_short_text : U64 -> Str
	ton_short_text = |n| if (n == 0) "no finished month yet - the chart draws from the second" else "one finished month so far - the chart draws from the second"

	# The weeks chart's heading and its key: a swatch in each part's colour
	# as the stacks draw it, then the part's name, the next swatch 14px past
	# the name's end, on the heading's row where the card holds both and on
	# the row under it otherwise.
	weeks_heading : Str
	weeks_heading = "all lifting, sessions a week:"

	# the parts the weeks draw: sessions with sets logged where a week holds
	# one, and sessions without where a week holds one, so the key names no
	# part the bars leave out
	weeks_parts : List(Db.StrengthWeek) -> List({ name : Str, role : Chart.Role })
	weeks_parts = |weeks|
		List.concat(
			if (List.any(weeks, |w| w.with_sets > 0)) [{ name: "with sets", role: Strength }] else [],
			if (List.any(weeks, |w| w.total > w.with_sets)) [{ name: "without", role: Compare }] else [],
		)

	# the key's swatches and names from its first swatch's left edge
	weeks_key_at : Scene.Measure, List(Db.StrengthWeek), F32, F32 -> List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 })
	weeks_key_at = |measure, weeks, x0, y|
		List.fold(
			weeks_parts(weeks),
			{ at: x0, row: [] },
			|acc, k| {
				box = Marks.swatch_box(acc.at, y, 12.0)
				text_x = Marks.label_x(box)
				{ at: text_x + measure(k.name, 12.0, Data) + 14.0, row: List.append(acc.row, { name: k.name, role: k.role, swatch: box, text_x }) }
			},
		).row

	# a month the tonnage chart plots: one with sets logged. A month with
	# none has no tonnage to show, so it is a gap and never a zero
	plotted : Db.TonMonth -> Bool
	plotted = |m| m.covered > 0

	# a month whose tonnage stands as a whole month's: finished, with at
	# least half its sessions logged. It wears a filled dot; a month under
	# half logged, and the month in progress, are part of a month's volume
	# and wear the hollow ring the key names
	whole : Db.TonMonth -> Bool
	whole = |m| !(m.partial) and measured(m)

	# a month's place on the tonnage chart's axis: its name, and the month in
	# progress "so far", as the weeks chart names its running week
	month_label : Db.TonMonth -> Str
	month_label = |m| if (m.partial) "${month_name(m.month)} so far" else month_name(m.month)

	# under the name, how many of the month's strength sessions have their
	# sets logged; a month with no strength session says so
	coverage_label : Db.TonMonth -> Str
	coverage_label = |m| if (m.total <= 0) "no session" else "${I64.to_str(m.covered)}/${I64.to_str(m.total)} logged"

	# the tonnage key's two marks, in the words the legend writes after each
	ton_key_names : List({ name : Str, whole : Bool })
	ton_key_names = [{ name: "half or more logged", whole: Bool.True }, { name: "under half, or so far", whole: Bool.False }]

	# the marks the months shown draw: a dot where a plotted month is whole,
	# a ring where one is not, so the key names no mark the chart leaves out
	# and stands over no chart with no point
	ton_key_for : List(Db.TonMonth) -> List({ name : Str, whole : Bool })
	ton_key_for = |ms| List.keep_if(ton_key_names, |k| List.any(ms, |m| plotted(m) and whole(m) == k.whole))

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

	# The months the tonnage chart's axis runs over: the last `k` calendar
	# months up to the newest month on record, none before the oldest. A
	# month with no strength session has no row, so it stands as a month of
	# no session rather than closing the gap between its neighbours.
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

	# the widest text a month's slot holds: its name and its coverage at the
	# axis's size, and its tonnage at the value labels' size
	slot_w : Scene.Measure, [Metric, Imperial], Db.TonMonth -> F32
	slot_w = |measure, units, m| {
		value = if (plotted(m)) measure(ton_label(units, m.kg), Theme.value_size, Data) else 0.0
		F32.max(value, F32.max(measure(month_label(m), Theme.tick_size, Data), measure(coverage_label(m), Theme.tick_size, Data)))
	}

	# the room between two months' texts side by side
	slot_gap : F32
	slot_gap = 12.0

	# The months the tonnage chart shows in `w`: the most, up to `k`, whose
	# slots each hold their widest text with slot_gap to spare, so every
	# month keeps its name, its coverage and its value, newest on the right.
	ton_months : Scene.Measure, [Metric, Imperial], List(Db.TonMonth), F32, U64 -> List(Db.TonMonth)
	ton_months = |measure, units, ms, w, k| {
		slots = ton_slots(ms, k)
		n = List.len(slots)
		widest = List.fold(slots, 0.0, |a, m| F32.max(a, slot_w(measure, units, m)))
		if (n == 0 or k <= 1 or w / U64.to_f32(n) >= widest + slot_gap) slots else ton_months(measure, units, ms, w, k - 1)
	}

	# the most months the tonnage chart shows, the year the database reads
	ton_most : U64
	ton_most = 12

	# The tonnage joins, as runs of one kind each, between two plotted months
	# side by side: Solid when both are whole, Thin otherwise. A month that
	# is not plotted breaks the line, and a run shares its end point with
	# the next when the two meet at a plotted month.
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

	# The tab's title: how a lift's numbers are read once a lift is logged;
	# before one is, what the tab holds, since a method for numbers it cannot
	# show yet says nothing.
	title_text : Db.StrengthView -> Str
	title_text = |sv| if (List.is_empty(sv.lifts)) empty_title else lifts_title

	lifts_title : Str
	lifts_title = "lifts - one at a time; e1RM by Epley (~ from 11 or 12 reps), its trend over 12 weeks"

	empty_title : Str
	empty_title = "lifts - your strength sessions and the sets you log in them"

	hint_text : Str
	hint_text = "click or up/down a lift   / find   TAB ${Chrome.tab_word(9)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the hint while the open lift's movement shows, its keys first
	demo_hint_text : Str
	demo_hint_text = "drag turn   SPACE pause   , slower   1 2 3 watch for   W wrong/right   B body   up/down a lift   R reload   S screenshot   ESC quit"

	# the hint while the find field is open, which takes every key it names
	find_hint_text : Str
	find_hint_text = "type to find   up/down pick   ENTER keep   ESC close"

	# ── the charts of all lifting, each in its card ────────────────────────
	# The weeks chart: its heading at the card's top with its key, the bars
	# under them down to the row naming the axis's ends, on a count axis
	# from zero whose labels stand left of the bars.
	weeks_foot : F32
	weeks_foot = 17.0

	WeeksHead : { key : List({ name : Str, role : Chart.Role, swatch : Labels.Rect, text_x : F32 }), bars_top : F32 }

	weeks_head : Scene.Measure, List(Db.StrengthWeek), Labels.Rect -> WeeksHead
	weeks_head = |measure, weeks, room| {
		beside = weeks_key_at(measure, weeks, room.x + measure(weeks_heading, 12.0, Data) + 12.0, room.y)
		under = weeks_key_at(measure, weeks, room.x, room.y + 16.0)
		fits = List.all(beside, |k| k.text_x + measure(k.name, 12.0, Data) <= room.x + room.w)
		if (fits) { key: beside, bars_top: room.y + 22.0 } else { key: under, bars_top: room.y + 38.0 }
	}

	WeeksAxis : { box : Labels.Rect, ticks : List(Chart.Tick), hi : F32 }

	weeks_axis : Scene.Measure, Ui.Model, Labels.Rect -> WeeksAxis
	weeks_axis = |measure, model, room| {
		sc = count_scale(model.lifts.strength.weeks)
		scale = { lo: 0.0, hi: sc.hi }
		probe = Chart.ticks(scale, { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, sc.step, Points)
		x = room.x + List.fold(probe, 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data))) + Theme.tick_gap
		top = (weeks_head(measure, model.lifts.strength.weeks, room)).bars_top
		box = { x, y: top, w: room.x + room.w - x, h: F32.max(1.0, room.y + room.h - weeks_foot - top) }
		{ box, ticks: Chart.ticks(scale, box, sc.step, Points), hi: sc.hi }
	}

	# The tonnage chart's plot runs the card's width from under its heading
	# down to the axis's two rows and the key; each month shown stands at
	# the middle of its equal slot, tonnage from zero at the plot's bottom
	# to the heaviest plotted month, which stands a value label's height
	# below the top so its label stays inside the plot.
	ton_heading : Str
	ton_heading = "all lifting, tonnage a month - volume, not strength"

	# the plot's box, its months, its top, whether it is the short form,
	# and its key, laid out
	TonGeom : { box : Labels.Rect, slots : List(Db.TonMonth), hi : F64, short : Bool, key : List(TonKey) }

	# the rows the key takes in a width: one, or two when its items do not
	# fit side by side
	key_rows_in : Scene.Measure, List({ name : Str, whole : Bool }), F32 -> U64
	key_rows_in = |measure, names, w| {
		k = key_at(measure, names, 0.0, 0.0, w)
		if (List.any(k, |x| x.y > 0.5)) 2 else 1
	}

	ton_geom : Scene.Measure, Ui.Model, Labels.Rect -> TonGeom
	# The chart in full: the months' names and their coverage in two rows
	# under the plot, then the key. In a card too short for that, the short
	# form: the months' names alone under the plot, each point's dot or ring
	# telling its coverage, and the key on the heading's line where it fits
	# beside the heading, or left out.
	ton_geom = |measure, model, room| {
		slots = ton_months(measure, model.lifts.strength.mass, model.lifts.strength.tonnage, room.w, ton_most)
		names = ton_key_for(slots)
		full_below = Theme.tick_gap + 2.0 * ton_row + 6.0 + (if (List.is_empty(names)) 0.0 else U64.to_f32(key_rows_in(measure, names, room.w)) * (key_size + 4.0))
		short = room.h - 22.0 - full_below < ton_least
		below = if (short) Theme.tick_gap + ton_row else full_below
		box = { x: room.x, y: room.y + 22.0, w: room.w, h: room.h - 22.0 - below }
		beside = key_at(measure, names, room.x + measure(ton_heading, 12.0, Data) + 14.0, room.y + 1.0, room.x + room.w)
		key =
			if !short {
				key_at(measure, names, box.x, box.y + box.h + Theme.tick_gap + 2.0 * ton_row + 6.0, box.x + box.w)
			} else if List.all(beside, |k| k.y == room.y + 1.0) {
				beside
			} else {
				[]
			}
		{ box, slots, hi: List.fold(List.keep_if(slots, plotted), 1.0, |a, m| F64.max(a, m.kg)), short, key }
	}

	ton_least : F32
	ton_least = 40.0

	# whether the tonnage chart draws: from the second finished month, in a
	# card that leaves it its least height
	ton_drawn : Scene.Measure, Ui.Model, LiftPage.Page -> Bool
	ton_drawn = |measure, model, page| page.charts and ton_charted(model.lifts.strength.tonnage) and (ton_geom(measure, model, Marks.room(page.tons))).box.h >= ton_least and !(bare(model))

	# ── the weeks chart's count axis ───────────────────────────────────────
	# Sessions a week on a scale from zero to at least three, its top on a
	# round count, with a tick at every step of 1, 2 or 5 sessions that
	# leaves at most five on the bars' height. The labels stand left of the
	# bars, so the bars start past the widest of them.
	count_scale : List(Db.StrengthWeek) -> { hi : F32, step : F32 }
	count_scale = |weeks| {
		top = List.fold(weeks, 3, |a, w| I64.max(a, w.total))
		step = Chart.nice_step({ lo: 0.0, hi: I64.to_f32(top) }, 5)
		round = I64.max(1, F32.round_to_i64_try(step) ?? 1)
		{ hi: I64.to_f32(((top + round - 1) // round) * round), step: I64.to_f32(round) }
	}

	slot_x : TonGeom, U64 -> F32
	slot_x = |g, i| g.box.x + (U64.to_f32(i) + 0.5) * g.box.w / U64.to_f32(U64.max(1, List.len(g.slots)))

	ton_head : F32
	ton_head = Theme.value_size + Theme.label_gap + Marks.dot_r(Mid)

	ton_at : TonGeom -> (U64, F64 -> Labels.Pt)
	ton_at = |g| |i, kg| {
		reach = g.box.h - F32.min(ton_head, g.box.h / 2.0)
		{ x: slot_x(g, i), y: g.box.y + g.box.h - f32(kg / g.hi) * reach }
	}

	# the axis's two rows under the plot: each month's name, then its
	# coverage a row below
	ton_row : F32
	ton_row = Theme.tick_size + 3.0

	# The tonnage key from (left, top), under the coverage row or, in the
	# short form, beside the heading: a swatch of each mark the chart
	# draws, then its words, the next swatch 14px past the words' end; an
	# item that would pass the right edge starts a row below.
	key_size : F32
	key_size = 11.0

	TonKey : { name : Str, whole : Bool, at : Labels.Pt, text_x : F32, y : F32 }

	key_at : Scene.Measure, List({ name : Str, whole : Bool }), F32, F32, F32 -> List(TonKey)
	key_at = |measure, names, left, top, right| {
		r = Theme.dot_r
		(
			List.fold(
				names,
				{ x: left, y: top, row: [] },
				|acc, k| {
					tw = measure(k.name, key_size, Data)
					lead = |at| Marks.label_x({ x: at, y: 0.0, w: 2.0 * r, h: 2.0 * r })
					wrap = acc.x > left and lead(acc.x) + tw > right
					x = if (wrap) left else acc.x
					y = if (wrap) (acc.y + key_size + 4.0) else acc.y
					text_x = lead(x)
					{ x: text_x + tw + 14.0, y, row: List.append(acc.row, { name: k.name, whole: k.whole, at: { x: x + r, y: y + key_size / 2.0 }, text_x, y }) }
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

	# ── the page ───────────────────────────────────────────────────────────
	# With no strength session on record the tab is one line in one card
	# saying what fills it: no list, no stage, no charts of empty weeks. The
	# line is the first run while no activity exists at all.
	bare : Ui.Model -> Bool
	bare = |model| model.lifts.strength.last.id < 0

	empty_text : Ui.Model -> Str
	empty_text = |model| if (Chrome.first_run(model)) Chrome.first_run_text else no_lifts_text

	no_lifts_text : Str
	no_lifts_text = "no strength session yet - a weight training session synced from Strava fills this tab, then press R"

	lone_card : F32, F32 -> Labels.Rect
	lone_card = |win_w, win_h| { x: Theme.edge_l, y: Theme.body_top, w: Theme.right_edge(win_w) - Theme.edge_l, h: win_h - Theme.card_floor - Theme.body_top }

	# the cards the tab draws, the one list it draws them from and the gate
	# judges
	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| {
		p = LiftPage.page(model)
		if bare(model) {
			[Marks.figure("lifts", lone_card(model.win.w, model.win.h))]
		} else {
			List.concat([Marks.figure("lifts", p.list), Marks.figure("stage", p.stage), Marks.figure("numbers", p.facts)], if (p.charts) [Marks.figure("sessions a week", p.weeks), Marks.figure("tonnage", p.tons)] else [])
		}
	}

	# What one frame draws from: the list and the stage placed once, in the
	# window's own fonts or the gate's (frame_with).
	Frame : { page : LiftPage.Page, list : LiftList.View, stage : LiftStage.Drawn, card : LiftDemoCard.Card }

	frame_with : Ui.Model, Scene.Measure -> Frame
	frame_with = |model, measure| { page: LiftPage.page(model), list: LiftList.view(model, measure), stage: LiftStage.drawn(model, measure), card: LiftDemoCard.card(model, measure) }

	# every string the view writes, placed
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| scene_with(model, measure, frame_with(model, measure))

	scene_with : Ui.Model, Scene.Measure, Frame -> List(Labels.Placed(Scene.Item))
	scene_with = |model, measure, f| Labels.place(texts(model, measure, f), obstacles(model, measure, f))

	# what a label that picks its spot keeps clear of: the chrome, the
	# stage's points and line, and the tonnage chart's points, its key's
	# swatches and its line
	obstacles : Ui.Model, Scene.Measure, Frame -> Labels.Obstacles
	obstacles = |model, measure, f| {
		stage_boxes = List.map(List.concat(LiftStage.marks(f.stage), LiftDemoCard.marks(f.card)), |m| m.box)
		stage_segs = match f.stage.plot {
			Ok(p) => List.concat(LiftStage.segs(p), LiftDemoCard.segs(f.card))
			Err(_) => LiftDemoCard.segs(f.card)
		}
		if ton_drawn(measure, model, f.page) {
			g = ton_geom(measure, model, Marks.room(f.page.tons))
			{ boxes: List.join([Chrome.boxes(model, measure), stage_boxes, List.map(ton_marks(g), |m| m.box)]), segs: List.concat(stage_segs, ton_segs(g.slots, ton_at(g))) }
		} else {
			{ boxes: List.concat(Chrome.boxes(model, measure), stage_boxes), segs: stage_segs }
		}
	}

	# the tonnage chart's shapes the gate holds text off: each plotted
	# month's dot or ring, and each key swatch
	ton_marks : TonGeom -> List(Labels.Mark)
	ton_marks = |g| {
		at = ton_at(g)
		List.concat(
			List.keep_oks(List.map_with_index(g.slots, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ key: "the ${month_label(e.m)} tonnage point", box: pt_box(at(e.i, e.m.kg)) }) else Err(Unplotted)),
			List.map(g.key, |k| { key: "the ${k.name} swatch", box: pt_box(k.at) }),
		)
	}

	# the value labels' and the axis ticks' turns: after every fixed text
	prio_value : U64
	prio_value = 1

	prio_tick : U64
	prio_tick = 2

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure, Frame -> List(Labels.Label(Scene.Item))
	texts = |model, measure, f| texts_of(model, measure, f, LiftStage.texts(measure, f.stage))

	# the view's words with `stage` for the stage's
	texts_of : Ui.Model, Scene.Measure, Frame, List(Labels.Label(Scene.Item)) -> List(Labels.Label(Scene.Item))
	texts_of = |model, measure, f, stage| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		narrow = !(Theme.full(win_w))
		at_in = |region| |str, sz, x, y, c| Scene.fixed(measure, Scene.data(str, sz, c), { x, y, align: Left }, region)
		# the title, wrapped to the panel below Full or cut to one line there
		# while the movement shows (LiftPage.cards_top), and an empty tab's
		# line, wrapped to its card
		lines_in = |region, room| |str, sz, x, y, c| List.map_with_index(if (narrow) LiftPage.wrap(measure, str, sz, Data, room) else [str], |l, i| at_in(region)(l, sz, x, y + U64.to_f32(i) * (sz + 3.0), c))
		title =
			if narrow and LiftPage.shows_body(model) {
				[at_in(panel)(LiftPage.cut(measure, title_text(model.lifts.strength), 15.0, Data, panel.x + panel.w - 72.0), 15.0, 36.0, 60.0, Theme.ink_muted)]
			} else {
				lines_in(panel, panel.x + panel.w - 36.0)(title_text(model.lifts.strength), 15.0, 36.0, (if (narrow) 60.0 else 70.0), Theme.ink_muted)
			}
		hint = if (model.lifts.find.on) find_hint_text else if (f.card.on) demo_hint_text else hint_text
		foot = Scene.fixed(measure, Chrome.hint(model, measure, Scene.data(hint, 13.0, Theme.ink_faint), 36.0), { x: 36.0, y: win_h - 30.0, align: Left }, panel)
		if bare(model) {
			lone = lone_card(win_w, win_h)
			List.join([title, lines_in(lone, lone.w - 2.0 * Theme.card_pad)(empty_text(model), 13.0, lone.x + Theme.card_pad, lone.y + Theme.card_pad, Theme.ink_muted), [foot]])
		} else {
			List.join([title, LiftList.texts(model, measure, f.list), stage, if (f.card.on) LiftDemoCard.texts(measure, f.card) else LiftFacts.texts(model, measure), weeks_texts(model, measure, f.page), ton_texts(model, measure, f.page), [foot]])
		}
	}

	# The weeks card's text: its heading, its key's names, the axis's two
	# ends under the bars, the oldest left and the running week right (the
	# running week alone where both do not fit side by side), and each tick.
	weeks_texts : Ui.Model, Scene.Measure, LiftPage.Page -> List(Labels.Label(Scene.Item))
	weeks_texts = |model, measure, page|
		if !(page.charts) {
			[]
		} else {
			room = Marks.room(page.weeks)
			card = page.weeks
			at = |s, sz, x, y, c| Scene.fixed(measure, Scene.data(s, sz, c), { x, y, align: Left }, card)
			head = weeks_head(measure, model.lifts.strength.weeks, room)
			heading = [at(LiftPage.cut(measure, weeks_heading, 12.0, Data, room.w), 12.0, room.x, room.y, Theme.ink_muted)]
			key = List.map(head.key, |k| at(k.name, 12.0, k.text_x, k.swatch.y - 1.0, Theme.ink_muted))
			chart =
				if List.is_empty(model.lifts.strength.weeks) {
					[]
				} else {
					wa = weeks_axis(measure, model, room)
					ends_y = wa.box.y + wa.box.h + 6.0
					both = measure("12 weeks ago", 11.0, Data) + 8.0 + measure("this week so far", 11.0, Data) <= room.x + room.w - wa.box.x
					List.join([
						if (both) [at("12 weeks ago", 11.0, wa.box.x, ends_y, Theme.ink_faint)] else [],
						[Scene.fixed(measure, Scene.data("this week so far", 11.0, Theme.ink_faint), { x: room.x + room.w, y: ends_y, align: Right }, card)],
						Chart.tick_texts(measure, wa.ticks, wa.box, prio_tick, card),
					])
				}
			List.join([heading, key, chart])
		}

	# The tonnage card's text: its heading; under two finished months the
	# words that stand in for the chart and the months it has under them;
	# from the second, each month's name and coverage under its slot, each
	# plotted month's value at its point, and the key.
	ton_texts : Ui.Model, Scene.Measure, LiftPage.Page -> List(Labels.Label(Scene.Item))
	ton_texts = |model, measure, page|
		if !(page.charts) {
			[]
		} else {
			sv = model.lifts.strength
			units = sv.mass
			room = Marks.room(page.tons)
			card = page.tons
			at = |s, sz, x, y, c| Scene.fixed(measure, Scene.data(s, sz, c), { x, y, align: Left }, card)
			heading = [at(LiftPage.cut(measure, ton_heading, 12.0, Data, room.w), 12.0, room.x, room.y, Theme.ink_muted)]
			body =
				if ton_drawn(measure, model, page) {
					g = ton_geom(measure, model, room)
					pt_at = ton_at(g)
					all_xs = |label| List.map_with_index(g.slots, |m, i| { x: slot_x(g, i), label: label(m) })
					wider = |m| if (measure(coverage_label(m), Theme.tick_size, Data) >= measure(month_label(m), Theme.tick_size, Data)) coverage_label(m) else month_label(m)
					kept = List.map(Chart.roomy(measure, all_xs(wider), Theme.tick_size), |t| t.x)
					xs = |label| List.keep_if(all_xs(label), |t| List.contains(kept, t.x))
					List.join([
						Chart.x_texts(measure, xs(month_label), g.box, card),
						if (g.short) [] else Chart.x_texts(measure, xs(coverage_label), { ..g.box, h: g.box.h + ton_row }, card),
						Chart.value_texts(measure, Chart.stated(ton_values(units, g.slots, pt_at)), ton_segs(g.slots, pt_at), prio_value, { x: g.box.x, y: g.box.y - Theme.label_gap, w: g.box.w, h: g.box.h + Theme.label_gap }),
						List.map(g.key, |k| at(k.name, key_size, k.text_x, k.y, Theme.ink_muted)),
					])
				} else if !(ton_charted(sv.tonnage)) {
					words = Wrap.fit(ton_short_text(finished(sv.tonnage)), Wrap.cols_for(room.w, 7.4), 2)
					below = room.y + 22.0 + U64.to_f32(List.len(words)) * 16.0 + 4.0
					List.concat(
						List.map_with_index(words, |l, i| at(l, 12.0, room.x, room.y + 22.0 + U64.to_f32(i) * 16.0, Theme.ink_muted)),
						List.map_with_index(tonnage_caption(units, sv.tonnage), |l, i| at(LiftPage.cut(measure, l, 11.0, Data, room.w), 11.0, room.x, below + U64.to_f32(i) * 15.0, Theme.ink_faint)),
					)
				} else {
					[]
				}
			List.concat(heading, body)
		}

	# the shapes no text may cover but its own: the pills, the cards, the
	# list's sparklines, marks and scrollbar, the stage's points, the weeks
	# chart and its key's swatches, and, while the tonnage chart draws, its
	# points and its key's swatches
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| marks_with(model, measure, frame_with(model, measure))

	marks_with : Ui.Model, Scene.Measure, Frame -> List(Labels.Mark)
	marks_with = |model, measure, f| {
		p = f.page
		if bare(model) {
			List.concat(Chrome.marks(model), boxes(model))
		} else {
			weeks_room = Marks.room(p.weeks)
			List.join([
				Chrome.marks(model),
				boxes(model),
				LiftList.marks(f.list),
				LiftStage.marks(f.stage),
				LiftDemoCard.marks(f.card),
				if (List.is_empty(model.lifts.strength.weeks) or !(p.charts)) [] else [{ key: "the weeks chart", box: { ..(weeks_axis(measure, model, weeks_room)).box, h: (weeks_axis(measure, model, weeks_room)).box.h + 1.0 } }],
				if (p.charts) List.map((weeks_head(measure, model.lifts.strength.weeks, weeks_room)).key, |k| { key: "the ${k.name} swatch", box: k.swatch }) else [],
				if (ton_drawn(measure, model, p)) ton_marks(ton_geom(measure, model, Marks.room(p.tons))) else [],
			])
		}
	}

	# A frame places the list and the stage once, in the fonts the window
	# draws with, and every shape and text reads that one placing.
	# The lift's movement is a picture drawn over the view (main.roc's
	# paint_demo!), so the stage's chips, bars and words for it are drawn
	# after it (draw_layer!), over the body where a bar's end reaches them.
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		f = frame_with(model, measure)
		Marks.draw!(frame, shapes_of(model, measure, f, LiftStage.chart_shapes(f.stage)))
		Scene.draw!(frame, model, Labels.place(texts_of(model, measure, f, LiftStage.base_texts(measure, f.stage)), obstacles(model, measure, f)))
		Ok({})
	}

	draw_layer! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw_layer! = |model, frame| {
		measure = Scene.measure_of(model)
		st = LiftStage.drawn(model, measure)
		Marks.draw!(frame, LiftStage.layer_shapes(st))
		Scene.draw!(frame, model, Labels.place(LiftStage.lay_texts(measure, st.st), { boxes: [], segs: [] }))
		Ok({})
	}

	# the marks under the text: the cards, the list's, the stage's, the
	# weeks key's swatches, then the weeks and tonnage charts
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| shapes_with(model, measure, frame_with(model, measure))

	shapes_with : Ui.Model, Scene.Measure, Frame -> List(Marks.Shape)
	shapes_with = |model, measure, f| shapes_of(model, measure, f, LiftStage.shapes(f.stage))

	# the view's marks with `stage` for the stage's
	shapes_of : Ui.Model, Scene.Measure, Frame, List(Marks.Shape) -> List(Marks.Shape)
	shapes_of = |model, measure, f, stage|
		if bare(model) {
			Marks.boxes(boxes(model))
		} else {
			List.join([Marks.boxes(boxes(model)), LiftList.shapes(model, f.list), stage, LiftDemoCard.shapes(f.card), key_shapes(model, measure, f.page), Chart.shapes(charts_of(model, measure, f.page))])
		}

	# the weeks key's swatches, in the colours the stacks draw their parts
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
	# month (ton_charted), the tonnage of each month shown (ton_series) and
	# its key's two marks.
	charts : Ui.Model, Scene.Measure -> List(Chart.Series)
	charts = |model, measure| charts_of(model, measure, LiftPage.page(model))

	charts_of : Ui.Model, Scene.Measure, LiftPage.Page -> List(Chart.Series)
	charts_of = |model, measure, page| {
		sv = model.lifts.strength
		n_w = List.len(sv.weeks)
		weeks =
			if n_w > 0 and !(bare(model)) and page.charts {
				wa = weeks_axis(measure, model, Marks.room(page.weeks))
				gap = 4.0
				bw = (wa.box.w - gap * U64.to_f32(n_w - 1)) / U64.to_f32(n_w)
				unit_h = wa.box.h / wa.hi
				base = wa.box.y + wa.box.h
				stack = |w, i| {
					with_h = I64.to_f32(w.with_sets) * unit_h
					without_h = I64.to_f32(w.total - w.with_sets) * unit_h
					{ box: { x: wa.box.x + U64.to_f32(i) * (bw + gap), y: base - with_h - without_h, w: bw, h: with_h + without_h }, parts: [{ len: with_h, role: Strength }, { len: without_h, role: Compare }], stress: if (i + 1 == n_w) Running else Plain }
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

	# The tonnage chart's series: each run of whole months a smoothed line in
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

	# The tonnage chart's points: one per plotted month, in its month's slot,
	# and whether the month is whole (a dot) or a part (a ring).
	ton_points : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List({ at : Labels.Pt, whole : Bool })
	ton_points = |ms, at| List.keep_oks(List.map_with_index(ms, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ at: at(e.i, e.m.kg), whole: whole(e.m) }) else Err(Unplotted))

	# each plotted month's tonnage, stated at its point in the view's unit
	ton_values : [Metric, Imperial], List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Chart.Value)
	ton_values = |units, ms, at| List.keep_oks(List.map_with_index(ms, |m, i| { m, i }), |e| if (plotted(e.m)) Ok({ kind: End, at: at(e.i, e.m.kg), value: ton_label(units, e.m.kg), role: Strength }) else Err(Unplotted))

	# the tonnage line's segments, point to point, for the value labels to
	# keep off
	ton_segs : List(Db.TonMonth), (U64, F64 -> Labels.Pt) -> List(Labels.Seg)
	ton_segs = |ms, at| List.join(List.map(join_runs(ms, at), |run| List.map2(List.drop_last(run.pts, 1), List.drop_first(run.pts, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })))
}

# half the sessions logged is the bar a month's tonnage needs
expect Strength.measured({ month: "2026-10", kg: 1.0, covered: 5, total: 10, partial: Bool.False })
expect !(Strength.measured({ month: "2026-08", kg: 1.0, covered: 3, total: 7, partial: Bool.False }))
expect Strength.month_name("2026-11") == "Nov" and Strength.month_name("bad") == "bad"
# the lines under the words that stand in for the tonnage chart name the
# last complete month and the month in progress, each with its coverage
expect Strength.tonnage_caption(Metric, [{ month: "2026-10", kg: 18400.0, covered: 6, total: 10, partial: Bool.False }, { month: "2026-11", kg: 3300.0, covered: 1, total: 3, partial: Bool.True }]) == ["Oct 18.4 t, 6/10 logged", "Nov 3.3 t so far, 1/3 logged"]
expect Strength.tonnage_caption(Imperial, [{ month: "2026-10", kg: 8346.0, covered: 6, total: 10, partial: Bool.False }]) == ["Oct 18.4k lb, 6/10 logged"]
# the tonnage chart draws from the second finished month; the month in
# progress never counts, and before the second the words say which case
expect {
	m = |month, partial| { month, kg: 1000.0, covered: 1, total: 1, partial }
	!(Strength.ton_charted([m("2026-11", Bool.True)]))
		and !(Strength.ton_charted([m("2026-10", Bool.False), m("2026-11", Bool.True)]))
		and Strength.ton_charted([m("2026-09", Bool.False), m("2026-10", Bool.False)])
		and Strength.ton_short_text(Strength.finished([m("2026-11", Bool.True)])) == "no finished month yet - the chart draws from the second"
		and Strength.ton_short_text(Strength.finished([m("2026-10", Bool.False), m("2026-11", Bool.True)])) == "one finished month so far - the chart draws from the second"
}
# pounds round to whole pounds; kilograms keep one decimal
expect Strength.weight_label(Imperial, 11.3398) == "25 lb" and Strength.weight_label(Metric, 11.3398) == "11.3 kg"
expect Strength.ton_label(Imperial, 8346.0) == "18.4k lb" and Strength.ton_label(Metric, 18400.0) == "18.4 t"

# the tonnage chart plots every month with sets logged: a month with none
# is a gap, never a point at zero, and breaks the line. A whole month, one
# finished with at least half its sessions logged, wears a dot, and whole
# months join smoothed; a month under half logged and the month in progress
# wear a ring, joined dashed. Every plotted month states its tonnage.
expect {
	m = |mo, kg, cv, pt| { month: mo, kg, covered: cv, total: 4, partial: pt }
	ms = [m("2026-08", 9000.0, 4, Bool.False), m("2026-09", 0.0, 0, Bool.False), m("2026-10", 8000.0, 1, Bool.False), m("2026-11", 9500.0, 2, Bool.False), m("2026-12", 1200.0, 1, Bool.True)]
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	Strength.ton_points(ms, at) == [{ at: at(0, 9000.0), whole: Bool.True }, { at: at(2, 8000.0), whole: Bool.False }, { at: at(3, 9500.0), whole: Bool.True }, { at: at(4, 1200.0), whole: Bool.False }]
		and Strength.join_runs(ms, at) == [{ kind: Thin, pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)] }]
		and Strength.ton_series(ms, at) == [Unmeasured({ pts: [at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)], role: Compare }), Dots({ pts: [at(0, 9000.0), at(3, 9500.0)], size: Changed, role: Strength }), Hollow({ pts: [at(2, 8000.0), at(4, 1200.0)], role: Compare })]
		and List.map(Strength.ton_values(Metric, ms, at), |v| v.value) == ["9.0 t", "8.0 t", "9.5 t", "1.2 t"]
		and List.map(Strength.ton_values(Metric, ms, at), |v| v.at) == [at(0, 9000.0), at(2, 8000.0), at(3, 9500.0), at(4, 1200.0)]
		and Strength.tonnage_caption(Metric, ms) == ["Nov 9.5 t, 2/4 logged", "Dec 1.2 t so far, 1/4 logged"]
		and Strength.tonnage_caption(Metric, List.take_first(ms, 2)) == ["Sep no tonnage, 0/4 logged"]
}

# whole months side by side join in one smoothed run with a dot on each
expect {
	m = |mo, kg| { month: mo, kg, covered: 4, total: 4, partial: Bool.False }
	at : U64, F64 -> Labels.Pt
	at = |i, kg| { x: U64.to_f32(i), y: Strength.f32(kg) }
	ms = [m("2026-09", 9000.0), m("2026-10", 9020.0), m("2026-11", 9600.0)]
	Strength.ton_series(ms, at) == [Line({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], role: Strength, how: Smooth }), Dots({ pts: [at(0, 9000.0), at(1, 9020.0), at(2, 9600.0)], size: Changed, role: Strength }), Hollow({ pts: [], role: Compare })]
}

# Under each month the axis names it, the month in progress "so far", and
# how many of its strength sessions have their sets logged; a month with no
# strength session says so rather than 0/0
expect {
	m = |mo, cv, tt, pt| { month: mo, kg: 1000.0, covered: cv, total: tt, partial: pt }
	ms = [m("2026-09", 5, 9, Bool.False), m("2026-10", 0, 0, Bool.False), m("2026-11", 0, 4, Bool.False), m("2026-12", 1, 3, Bool.True)]
	List.map(ms, Strength.month_label) == ["Sep", "Oct", "Nov", "Dec so far"]
		and List.map(ms, Strength.coverage_label) == ["5/9 logged", "no session", "0/4 logged", "1/3 logged"]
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
# the newest on the right: six months' coverage ten characters wide in a
# 300px column leaves room for four, a wide column for all six
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	ms = List.map(["2026-07", "2026-08", "2026-09", "2026-10", "2026-11", "2026-12"], |mo| { month: mo, kg: 18000.0, covered: 4, total: 9, partial: Bool.False })
	List.map(Strength.ton_months(w, Metric, ms, 300.0, 12), |s| s.month) == ["2026-09", "2026-10", "2026-11", "2026-12"]
		and List.len(Strength.ton_months(w, Metric, ms, 1000.0, 12)) == 6
}

# the key names the dot "half or more logged" and the ring "under half, or
# so far", on one row when the column holds both and else the ring's item a
# row below at the column's left
expect {
	w = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	top = 50.0
	wide = Strength.key_at(w, Strength.ton_key_names, 100.0, top, 500.0)
	narrow = Strength.key_at(w, Strength.ton_key_names, 100.0, top, 300.0)
	List.map(wide, |k| (k.name, k.whole)) == [("half or more logged", Bool.True), ("under half, or so far", Bool.False)]
		and List.map(wide, |k| k.y) == [top, top]
		and List.map(narrow, |k| k.text_x) == List.repeat(Marks.key_after(100.0 + Theme.dot_r * 2.0), 2)
		and List.map(narrow, |k| k.y) == [top, top + Strength.key_size + 4.0]
}

# the weeks chart's count axis: from zero to a round count at least three,
# its ticks a round step apart, at most five
expect {
	wk = |n| { mon: "2026-11-02", total: n, with_sets: 0 }
	Strength.count_scale([wk(1), wk(2)]) == { hi: 3.0, step: 1.0 }
		and Strength.count_scale([wk(4)]) == { hi: 4.0, step: 1.0 }
		and Strength.count_scale([wk(5)]) == { hi: 6.0, step: 2.0 }
		and Strength.count_scale([wk(8)]) == { hi: 8.0, step: 2.0 }
}

# The keys name only what their charts draw: the weeks' key a part some
# week holds, so lifting always logged names no "without" and lifting
# never logged no "with sets"; the tonnage key a mark some plotted month
# wears, and nothing over months with no sets logged, which plot no point.
expect {
	wk = |total, logged| { mon: "2026-11-02", total, with_sets: logged }
	names = |ps| List.map(ps, |p| p.name)
	mo = |cv, pt| { month: "2026-10", kg: 900.0, covered: cv, total: 9, partial: pt }
	names(Strength.weeks_parts([wk(1, 1), wk(2, 2)])) == ["with sets"]
		and names(Strength.weeks_parts([wk(2, 0), wk(0, 0)])) == ["without"]
		and names(Strength.weeks_parts([wk(2, 1)])) == ["with sets", "without"]
		and names(Strength.weeks_parts([])) == []
		and Strength.ton_key_for([mo(0, Bool.False), mo(0, Bool.True)]) == []
		and names(Strength.ton_key_for([mo(1, Bool.False), mo(1, Bool.True)])) == ["under half, or so far"]
		and names(Strength.ton_key_for([mo(6, Bool.False), mo(1, Bool.True)])) == ["half or more logged", "under half, or so far"]
}

# a tab with no lift logged, or no strength session at all, is titled by
# what it holds, never by the method of numbers it cannot show yet
expect {
	none = Db.empty_strength_view
	some = { ..none, lifts: [{ exercise: "Squat", points: [], e1rm: HoldsOnly, trend: NoEstimate, days: 1, last_day: "", last_sets: [], body: NoBody }] }
	!(Str.contains(Strength.title_text(none), "e1RM")) and Strength.title_text(none) == Strength.empty_title
		and Strength.title_text(some) == Strength.lifts_title and Str.contains(Strength.lifts_title, "e1RM by Epley")
}
