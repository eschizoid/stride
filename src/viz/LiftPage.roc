import core.ExerciseCatalog
import core.StrengthTrend
import core.Units
import Chrome
import Db
import DbKit
import DemoCatalog
import Labels
import Scene
import Segmented
import StateLifts
import Theme
import Ui

import Wrap

LiftPage :: [].{
	# The lifts page's shared reading: where its cards stand in a window,
	# the order its list holds the lifts in, the open lift, and a lift's next
	# day in the plan. LiftList, LiftStage, LiftFacts and Strength draw from
	# it, and UpdateLifts steps the state it reads.

	# ── where the cards stand ──────────────────────────────────────────────
	# Content runs from Theme.edge_l to Theme.right_edge, the cards from under
	# the lead down to Theme.card_floor above the window's bottom, card_gap
	# apart, and every card in a column shares its left and right edges with
	# the card above or under it.
	#
	# Full (Theme.width): the list, the stage and the numbers side by side,
	# over a row bottom_h tall in which the sessions chart spans the list's and
	# the stage's columns and the monthly weight chart stands under the
	# numbers. Half: the list a column at the left, the stage over the numbers
	# in the column at its right, and the charts' row under them split at the
	# same x, drawn while the top band holds the stage's least over the
	# numbers card's, so the charts give way before the body does. Narrow: the
	# same columns, the numbers card numbers_least tall, and no charts' row.
	Page : { list : Labels.Rect, stage : Labels.Rect, facts : Labels.Rect, weeks : Labels.Rect, tons : Labels.Rect, charts : Bool, wide : Bool }

	# the charts' row, whatever the window's height: a taller window gives its
	# height to the cards over it, and so to the body
	bottom_h : F32
	bottom_h = 120

	# the least height the cards keep above the charts' row on a Full window
	band_least : F32
	band_least = 250

	# the numbers card's least height below Full, and its height on a Narrow
	# window: the lift's name, its last time and its heaviest weight
	numbers_least : F32
	numbers_least = 150

	# below Full, the least the stage keeps over the numbers: a picture
	# picture_least tall over the stage's band, or for a lift with no
	# movement its words and a plot
	picture_least : F32
	picture_least = 120

	stage_least : F32
	stage_least = 190

	clamp : F32, F32, F32 -> F32
	clamp = |v, lo, hi| F32.max(lo, F32.min(hi, v))

	# The title row is every view's (Chrome.title_row): the lead, prose at
	# Theme.lead_size, and the mode switch right-aligned on the content's
	# right edge; the cards stand under the row, lower by its drop. The row
	# takes the first of these forms that holds the lead and the switch on
	# one line, on both modes, so no card moves down for the switch: the
	# full lead beside the switch, the full lead beside the small switch
	# (Segmented.small), the short lead that keeps the lead's meaning beside
	# the switch, and "lifts" alone beside it. Where none fits, the picks
	# keep the switch on the line under the full lead, the way back, and
	# the athlete's own lifts stand without it. The row is laid out in the
	# window's own fonts, as the cards under it are (LiftFacts.page),
	# whatever face measures the text drawn in it.
	Form : { lead : Str, small : Bool, shown : Bool }

	form : Ui.Model -> Form
	form = |model| {
		m = Scene.measure_of(model)
		ww = model.win.w
		size = Theme.lead_size(ww)
		full = lead_text(model)
		fits = |lead, small| Theme.edge_l + m(lead, size, Prose) + Theme.group_gap + (if (small) Segmented.small_span(m, mode_labels) else Segmented.span(mode_labels)) <= Theme.right_edge(ww)
		tries = [{ lead: full, small: Bool.False }, { lead: full, small: Bool.True }, { lead: short_lead(model), small: Bool.False }, { lead: "lifts", small: Bool.False }]
		match List.find_first(tries, |t| fits(t.lead, t.small)) {
			Ok(t) => { lead: t.lead, small: t.small, shown: Bool.True }
			Err(_) => { lead: full, small: Bool.False, shown: suggested(model) }
		}
	}

	title : Scene.Measure, Ui.Model -> Chrome.TitleRow
	title = |_measure, model| {
		f = form(model)
		m = Scene.measure_of(model)
		Chrome.title_row(m, model.win.w, f.lead, if (!(f.shown)) [] else if (f.small) [Segmented.small_span(m, mode_labels)] else [Segmented.span(mode_labels)])
	}

	# whether the title row stands the switch
	switch_shown : Scene.Measure, Ui.Model -> Bool
	switch_shown = |_measure, model| (form(model)).shown

	# the switch between the athlete's own lifts and the coach's picks, the
	# mode on screen chosen, where the title row stands it
	mode_labels : List(Str)
	mode_labels = ["yours", "suggested"]

	mode_control : Scene.Measure, Ui.Model -> Segmented.Control
	mode_control = |measure, model| {
		row = title(measure, model)
		x = (List.first(row.xs)) ?? Theme.edge_l
		y = (List.first(row.ys)) ?? row.y
		chosen = if (suggested(model)) 1 else 0
		c = if ((form(model)).small) Segmented.small(Scene.measure_of(model), x, mode_labels, chosen) else Segmented.from(x, mode_labels, chosen)
		Segmented.down(c, y - Theme.chip_top)
	}

	# the switch's labels as the form draws them: the small row's at its
	# small size
	switch_texts : Scene.Measure, Ui.Model -> List(Labels.Label(Scene.Item))
	switch_texts = |measure, model|
		if !(switch_shown(measure, model)) {
			[]
		} else if (form(model)).small {
			Segmented.small_texts(mode_control(measure, model), measure)
		} else {
			Segmented.texts(mode_control(measure, model), measure, [])
		}

	# the mode a click at (x, y) picks, none off the switch
	mode_at : Scene.Measure, Ui.Model, F32, F32 -> Try([Yours, Suggested], [Miss])
	mode_at = |measure, model, x, y|
		match (if (switch_shown(measure, model)) Segmented.hit(mode_control(measure, model), x, y) else Err(Miss)) {
			Ok(0) => Ok(Yours)
			Ok(_) => Ok(Suggested)
			Err(_) => Err(Miss)
		}

	# where the cards start under a title row that drops `drop`
	cards_top : { w : F32, h : F32 }, F32 -> F32
	cards_top = |_win, drop| Theme.body_top + drop

	# the lead's words: on the athlete's own lifts, what the page holds once a
	# lift is logged, and before one is, what the tab holds; on the coach's
	# picks, what they answer, and before any ask, what the mode holds: the
	# coach's picks with a coach, and without one the library it searches
	lead_text : Ui.Model -> Str
	lead_text = |model|
		if suggested(model) {
			match pick_set(model) {
				Set(_) => "lifts - the coach's picks for what you asked"
				NoSet => if (model.coach.on) "lifts - exercises the coach picks for you" else "lifts - every exercise in the library, by name"
			}
		} else {
			yours_lead(!(List.is_empty(model.lifts.strength.lifts)))
		}

	yours_lead : Bool -> Str
	yours_lead = |any_lift| if (any_lift) "lifts - what you lifted and how each lift moved" else "lifts - your strength sessions and their sets"

	# the lead kept to its meaning where the full one and the switch do not
	# fit one line
	short_lead : Ui.Model -> Str
	short_lead = |model|
		if suggested(model) {
			match pick_set(model) {
				Set(_) => "lifts - the coach's picks"
				NoSet => if (model.coach.on) "lifts - the coach's picks" else "lifts - the exercise library"
			}
		} else if List.is_empty(model.lifts.strength.lifts) {
			"lifts - your strength sessions"
		} else {
			"lifts - how each lift moved"
		}

	# how far the title row moves the cards down
	title_drop : Scene.Measure, Ui.Model -> F32
	title_drop = |measure, model| (title(measure, model)).drop

	# the page under a one-line title row with a numbers card that needs no
	# room
	layout : { w : F32, h : F32 } -> Page
	layout = |win| layout_with(win, 0.0, |_w| 0.0, stage_least)

	# The page under a title row that drops `drop`. `need` gives the numbers
	# card's height for its width, its whole content's, which sets its
	# height below Full; `least` is the stage's least height there.
	layout_with : { w : F32, h : F32 }, F32, (F32 -> F32), F32 -> Page
	layout_with = |win, drop, need, least| {
		top = cards_top(win, drop)
		foot = win.h - Theme.card_floor
		l = Theme.edge_l
		r = Theme.right_edge(win.w)
		cw = r - l
		gap = Theme.card_gap
		room = foot - top
		charts = !(Theme.narrow(win.w)) and room - bottom_h - gap >= (if (Theme.full(win.w)) band_least else least + gap + numbers_least)
		band_bottom = if (charts) foot - bottom_h - gap else foot
		band_h = F32.max(0.0, band_bottom - top)
		row_y = band_bottom + gap
		if Theme.full(win.w) {
			list_w = clamp(cw * 0.22, 240.0, 320.0)
			facts_w = clamp(cw * 0.25, 280.0, 360.0)
			stage_x = l + list_w + gap
			facts_x = r - facts_w
			{
				list: { x: l, y: top, w: list_w, h: band_h },
				stage: { x: stage_x, y: top, w: facts_x - gap - stage_x, h: band_h },
				facts: { x: facts_x, y: top, w: facts_w, h: band_h },
				weeks: { x: l, y: row_y, w: facts_x - gap - l, h: bottom_h },
				tons: { x: facts_x, y: row_y, w: facts_w, h: bottom_h },
				charts,
				wide: Bool.True,
			}
		} else {
			list_w = if (Theme.narrow(win.w)) clamp(cw * 0.3, 124.0, 160.0) else clamp(cw * 0.3, 200.0, 260.0)
			rx = l + list_w + gap
			rw = r - rx
			facts_h =
				if Theme.narrow(win.w) {
					F32.min(numbers_least, band_h)
				} else {
					F32.max(F32.min(numbers_least, band_h), F32.min(F32.max(numbers_least, need(rw)), band_h - gap - least))
				}
			stage_h = F32.max(0.0, band_h - gap - facts_h)
			{
				list: { x: l, y: top, w: list_w, h: band_h },
				stage: { x: rx, y: top, w: rw, h: stage_h },
				facts: { x: rx, y: top + stage_h + gap, w: rw, h: facts_h },
				weeks: { x: l, y: row_y, w: list_w, h: bottom_h },
				tons: { x: rx, y: row_y, w: rw, h: bottom_h },
				charts,
				wide: Bool.False,
			}
		}
	}

	# whether the open subject's movement shows or opens
	shows_body : Ui.Model -> Bool
	shows_body = |model| {
		sub = subject(model)
		match model.lifts.demo.shown {
			Open(s, _) | Opening(s) => (sub.lift != "" or sub.exercise != "") and StateLifts.is_for(s, sub)
			_ => Bool.False
		}
	}

	# ── a lift shown by its closest movement ───────────────────────────────
	# The lines over a lift's closest movement at the stage's top: that the
	# lift has no exact movement, the movement shown by its own name, and
	# what differs (DemoCatalog.closest_lines). Each statement is wrapped to
	# the room `w` wide and never cut, its rows head_pitch apart and the
	# statements head_between further apart, so a wrapped name never reads
	# as a statement of its own; each row with its top below the room's.
	# None for a movement that is the lift's own.
	HeadLine : { text : Str, y : F32 }

	closest_head : Scene.Measure, StateLifts.Shown, F32 -> List(HeadLine)
	closest_head = |measure, s, w|
		match DemoCatalog.closest_of(s.lift, s.exercise) {
			Ok(c) => {
				groups = List.map(DemoCatalog.closest_lines(shown(s.lift), c), |t| Wrap.to_room(measure, t, head_size, Prose, w))
				laid = List.fold(
					groups,
					{ y: 0.0, out: [] },
					|st, rows| {
						out: List.concat(st.out, List.map_with_index(rows, |t, i| { text: t, y: st.y + U64.to_f32(i) * head_pitch })),
						y: st.y + U64.to_f32(List.len(rows)) * head_pitch + head_between,
					},
				)
				laid.out
			}
			Err(_) => []
		}

	# the lines' size and pitch, the stage's own words', and the gap between
	# two statements
	head_size : F32
	head_size = 13

	head_pitch : F32
	head_pitch = 17

	head_between : F32
	head_between = 6

	# How far the lines move the body's room down from the stage card's
	# top: the card's padding, the lines, and a gap under them; nothing
	# without lines. The page keeps it over the stage's least below Full.
	head_h : List(HeadLine) -> F32
	head_h = |head|
		match List.last(head) {
			Ok(l) => Theme.card_pad + l.y + head_pitch + head_gap
			Err(_) => 0.0
		}

	head_gap : F32
	head_gap = 8
	# ── what the page has open ─────────────────────────────────────────────
	# What the stage and the numbers are for: on the athlete's own lifts the
	# open lift by its name as logged, on the coach's picks the open exercise
	# by its library id; none while neither has one.
	subject : Ui.Model -> StateLifts.Subject
	subject = |model|
		if suggested(model) {
			{ lift: "", exercise: open_exercise(model) }
		} else {
			{ lift: (open_lift(model)).map_ok(|l| l.exercise) ?? "", exercise: "" }
		}

	# The lift whose numbers the page shows: the open lift on the athlete's
	# own, and on the coach's picks the lift logged as the open exercise.
	page_lift : Ui.Model -> Try(Db.Lift, [NoLift])
	page_lift = |model|
		if suggested(model) {
			match logged_as(model.lifts.strength, open_exercise(model)) {
				Ok(l) => Ok(l)
				Err(_) => Err(NoLift)
			}
		} else {
			open_lift(model)
		}

	# ── the coach's picks ──────────────────────────────────────────────────
	# The mode on screen, the last set of picks as the bus gave it, and the
	# open exercise: the one the state names, else the first pick, else none.
	suggested : Ui.Model -> Bool
	suggested = |model| model.lifts.mode == Suggested

	pick_set : Ui.Model -> Db.PickSet
	pick_set = |model|
		match model.lifts.picks {
			Read(s) => s
			Unread => NoSet
		}

	picks : Ui.Model -> List(Db.Pick)
	picks = |model|
		match pick_set(model) {
			Set(s) => s.picks
			NoSet => []
		}

	open_exercise : Ui.Model -> Str
	open_exercise = |model| if (model.lifts.exercise != "") model.lifts.exercise else ((List.first(picks(model))).map_ok(|p| p.id) ?? "")

	# the coach's reason for an exercise it picked
	reason_of : Ui.Model, Str -> Try(Str, [NotAPick])
	reason_of = |model, id|
		match List.find_first(picks(model), |p| p.id == id) {
			Ok(p) => Ok(p.reason)
			Err(_) => Err(NotAPick)
		}

	# an exercise of the library by its id, from the catalogue the window
	# was built with
	exercise_of : Str -> Try(ExerciseCatalog.Entry, [NotInCatalogue])
	exercise_of = |id|
		match List.find_first(ExerciseCatalog.entries, |e| e.id == id) {
			Ok(e) => Ok(e)
			Err(_) => Err(NotInCatalogue)
		}

	# The lift the athlete logged as an exercise, by the rule a logged name
	# is read with (core ExerciseWords.catalogue_id, held per lift in the
	# view's ids): the most recent of those logged as it, as the list orders
	# them.
	logged_as : Db.StrengthView, Str -> Try(Db.Lift, [NotLogged])
	logged_as = |sv, id| {
		names = List.keep_oks(sv.ids, |n| if (n.id == id and id != "") Ok(n.lift) else Err(Other))
		match List.find_first(ordered(sv), |l| List.contains(names, l.exercise)) {
			Ok(l) => Ok(l)
			Err(_) => Err(NotLogged)
		}
	}

	# An exercise's name on the page: the name the athlete logs it by where
	# they log it, so their own lift reads as theirs, else the library's.
	exercise_name : Db.StrengthView, Str -> Str
	exercise_name = |sv, id|
		match logged_as(sv, id) {
			Ok(l) => shown(l.exercise)
			Err(_) => (exercise_of(id)).map_ok(|e| e.name) ?? id
		}

	# an exercise's fact line: the day it was last logged, or that it never
	# was
	logged_text : Db.StrengthView, Str -> Str
	logged_text = |sv, id|
		match logged_as(sv, id) {
			Ok(l) => "last logged ${dated(sv.today, l.last_day)}"
			Err(_) => "not logged yet"
		}

	# ── the lifts in the list's order ──────────────────────────────────────
	# The last session's lifts first, in the order it logged them, then
	# every other lift ever logged as the book orders it, the newest first.
	# A lift is held by its name as stored, which the bus and the focus row
	# name it by, and the session's rows carry it so too, so two names that
	# draw alike stay two lifts.
	ordered : Db.StrengthView -> List(Db.Lift)
	ordered = |sv| {
		first = firsts(sv)
		List.concat(first, List.keep_if(sv.lifts, |l| !(List.any(first, |f| f.exercise == l.exercise))))
	}

	# a lift's name as the window draws it
	shown : Str -> Str
	shown = |name| DbKit.named(name, "lift")

	# the last session's lifts, each once, in the order it logged them
	firsts : Db.StrengthView -> List(Db.Lift)
	firsts = |sv| {
		names = List.fold(sv.last.log.rows, [], |acc, r| if (List.contains(acc, r.exercise)) acc else List.append(acc, r.exercise))
		List.keep_oks(names, |n| List.find_first(sv.lifts, |l| l.exercise == n))
	}

	# how many of the list's first lifts are the last session's
	in_last : Db.StrengthView -> U64
	in_last = |sv| List.len(firsts(sv))

	# The open lift's place in the list: the lift the state names, or the
	# list's first when no lift has that name.
	open_at : List(Db.Lift), Str -> U64
	open_at = |ls, name| (List.find_first_index(ls, |l| l.exercise == name)) ?? 0

	# the open lift, none while no lift is logged
	open_lift : Ui.Model -> Try(Db.Lift, [NoLift])
	open_lift = |model| {
		ls = ordered(model.lifts.strength)
		match List.get(ls, open_at(ls, model.lifts.open)) {
			Ok(l) => Ok(l)
			Err(_) => Err(NoLift)
		}
	}

	# ── a lift's reading ───────────────────────────────────────────────────
	# a weight in the view's unit, by the rule `stride strength` prints
	# weights with (core Units)
	mass : [Metric, Imperial], F64 -> Str
	mass = Units.mass_label

	# an F64 ratio drawn in F32 screen space, to four decimals
	f32 : F64 -> F32
	f32 = |v| I64.to_f32(F64.round_to_i64_try(v * 10000.0) ?? 0) / 10000.0

	Dir : [Up, Flat, Down]

	# a lift's direction mark: its e1RM trend's where it has one (an unclear
	# trend the level mark, which states no verdict), else its heaviest
	# weights' (weights_direction)
	direction : Db.Lift -> Dir
	direction = |l|
		match l.trend {
			Fit(s) =>
				match s.direction {
					Rising => Up
					Falling => Down
					_ => Flat
				}
			_ => weights_direction(l.points)
		}

	# a lift moved when its latest heaviest weight differs from its first by
	# more than 2%: a plate or dumbbell step is larger than that, a rounding
	# difference between sources is smaller
	weights_direction : List(Db.LiftPt) -> Dir
	weights_direction = |pts|
		match (List.first(pts), List.last(pts)) {
			(Ok(a), Ok(b)) => if (b.kg > a.kg * 1.02) Up else if (b.kg < a.kg * 0.98) Down else Flat
			_ => Flat
		}

	# ── a lift's history ───────────────────────────────────────────────────
	# What the page charts for a lift: its heaviest weight each day in the
	# view's unit; for a lift with no weight its most reps in a set each day,
	# or its longest hold a day in seconds; nothing for a lift with none of
	# these. Each point is a day and its value.
	Series : { title : Str, unit : Str, pts : List({ day : Str, v : F64 }), label : F64 -> Str }

	series_of : [Metric, Imperial], Db.Lift -> Try(Series, [Nothing])
	series_of = |units, l| {
		word = match units {
			Metric => "kg"
			Imperial => "lb"
		}
		in_unit = |kg|
			match units {
				Metric => kg
				Imperial => kg / Units.lb_kg
			}
		back = |v|
			match units {
				Metric => v
				Imperial => v * Units.lb_kg
			}
		if !(List.is_empty(l.points)) {
			Ok({ title: "heaviest weight each day, ${word}", unit: word, pts: List.map(l.points, |p| { day: p.day, v: in_unit(p.kg) }), label: |v| mass(units, back(v)) })
		} else {
			match l.body {
				Reps(pts) => Ok({ title: "most reps in a set each day", unit: "reps", pts: List.map(pts, |p| { day: p.day, v: I64.to_f64(p.n) }), label: |v| I64.to_str(F64.round_to_i64_try(v) ?? 0) })
				Holds(pts) => Ok({ title: "longest hold each day, s", unit: "s", pts: List.map(pts, |p| { day: p.day, v: I64.to_f64(p.n) }), label: |v| "${I64.to_str(F64.round_to_i64_try(v) ?? 0)} s" })
				NoBody => Err(Nothing)
			}
		}
	}

	# The marks the axis names: each first of a month inside the span by its
	# month's name, however long the span; past two years of span, each
	# first of a year alone, by its year, so a long history reads by years;
	# and with less than a month's span its first and last days, a year on
	# a day more than a year from today (LiftPage.dated).
	month_marks : Str, List({ day : Str, v : F64 }), I64, I64, (I64 -> F32) -> List({ x : F32, label : Str })
	month_marks = |today, pts, d0, d1, x_of| {
		first = (List.first(pts)) ?? { day: "", v: 0.0 }
		last = (List.last(pts)) ?? first
		ym = |d| {
			b = Str.to_utf8(d)
			y = I64.from_str(Str.from_utf8_lossy(List.take_first(b, 4))) ?? 0
			m = I64.from_str(Str.from_utf8_lossy(List.sublist(b, { start: 5, len: 2 }))) ?? 1
			y * 12 + m - 1
		}
		a = ym(first.day)
		n = I64.max(0, ym(last.day) - a)
		years = n > 24
		starts = List.keep_oks(
			List.map_with_index(List.repeat({}, I64.to_u64_wrap(n)), |_u, i| a + U64.to_i64_wrap(i) + 1),
			|k| {
				y = k // 12
				m = k % 12 + 1
				day = "${I64.to_str(y)}-${if (m < 10) "0" else ""}${I64.to_str(m)}-01"
				match StrengthTrend.day_number(day) {
					Ok(dn) if dn > d0 and dn <= d1 and (!years or m == 1) => Ok({ x: x_of(dn), label: if (years) I64.to_str(y) else month_word(I64.to_u64_wrap(m)) })
					_ => Err(Outside)
				}
			},
		)
		if (List.len(starts) >= 1) starts
		else if (d1 > d0) [{ x: x_of(d0), label: dated(today, first.day) }, { x: x_of(d1), label: dated(today, last.day) }]
		else [{ x: x_of(d0), label: dated(today, first.day) }]
	}

	# the least whole number at or above a value
	ceil_of : F32 -> F32
	ceil_of = |v| {
		r = I64.to_f32(F32.round_to_i64_try(v) ?? 0)
		if (r < v) r + 1.0 else r
	}

	# the right column's width below Full, where the stage stands over the
	# numbers
	right_w : { w : F32, h : F32 } -> F32
	right_w = |win| {
		p = layout(win)
		p.facts.w
	}

	# ── the plan ───────────────────────────────────────────────────────────
	# A lift's next day in the plan: the first open strength session from
	# today on whose detail names the lift; else the first open strength
	# session, which may hold the lift under words the window cannot read as
	# its name, so it is the next lifting day and no more; else none. A
	# detail names a lift when the lift's words stand in it whole and in
	# order, case aside, and no longer logged name covers them there, so
	# "Goblet Squat 3x10" names Goblet Squat and not Squat, and "tomorrow"
	# names no Row.
	NextDay : [Names(Str), Lifting(Str), NoneOpen]

	next_in_plan : List(Db.PlanDay), List(Str), Str -> NextDay
	next_in_plan = |plan, names, exercise| {
		mine = words_of(exercise)
		longer = List.keep_if(List.map(names, words_of), |w| List.len(w) > List.len(mine))
		holds = |p| {
			dw = words_of(p.detail)
			k = List.len(mine)
			k > 0 and List.any(held_at(dw, mine), |i| !(List.any(longer, |lw| List.any(held_at(dw, lw), |j| j <= i and j + List.len(lw) >= i + k))))
		}
		match List.find_first(plan, holds) {
			Ok(p) => Names(p.day)
			Err(_) =>
				match List.first(plan) {
					Ok(p) => Lifting(p.day)
					Err(_) => NoneOpen
				}
		}
	}

	# a text's words as the plan rule reads them: runs of ASCII letters and
	# digits, lower case, a plain plural read as its singular ("squats" as
	# "squat"; a word ending in "ss" keeps it)
	words_of : Str -> List(Str)
	words_of = |s| {
		w = List.fold(
			Str.to_utf8(Str.with_ascii_lowercased(s)),
			{ done: [], cur: [] },
			|acc, b|
				if (b >= 97 and b <= 122) or (b >= 48 and b <= 57) {
					{ ..acc, cur: List.append(acc.cur, b) }
				} else if List.is_empty(acc.cur) {
					acc
				} else {
					{ done: List.append(acc.done, Str.from_utf8_lossy(acc.cur)), cur: [] }
				},
		)
		all = if (List.is_empty(w.cur)) w.done else List.append(w.done, Str.from_utf8_lossy(w.cur))
		List.map(all, singular)
	}

	singular : Str -> Str
	singular = |word| if (Str.count_utf8_bytes(word) > 3 and Str.ends_with(word, "s") and !(Str.ends_with(word, "ss"))) Str.drop_suffix(word, "s") else word

	# where a run of words stands whole in a text's words
	held_at : List(Str), List(Str) -> List(U64)
	held_at = |text, run| {
		k = List.len(run)
		if (k == 0 or k > List.len(text)) [] else List.keep_oks(List.map_with_index(List.repeat({}, List.len(text) - k + 1), |_u, i| i), |i| if (List.sublist(text, { start: i, len: k }) == run) Ok(i) else Err(No))
	}

	# ── days in words ──────────────────────────────────────────────────────
	month_word : U64 -> Str
	month_word = |m| (List.get(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], m - 1)) ?? ""

	# a YYYY-MM-DD day as its day of the month and its month, "8 Aug"; an
	# unreadable day as it is
	short_day : Str -> Str
	short_day = |d| {
		b = Str.to_utf8(d)
		mm = U64.from_str(Str.from_utf8_lossy(List.sublist(b, { start: 5, len: 2 }))) ?? 0
		dd = U64.from_str(Str.from_utf8_lossy(List.sublist(b, { start: 8, len: 2 }))) ?? 0
		if (mm >= 1 and mm <= 12 and dd >= 1 and dd <= 31) "${U64.to_str(dd)} ${month_word(mm)}" else d
	}

	# A day in words as of `today`: its day of the month and its month, and
	# its year too when it lies in an earlier year than today or a year or
	# more ahead, "31 Dec 2025", so no date reads as this year's that is not.
	dated : Str, Str -> Str
	dated = |today, d| if (far(today, d)) "${short_day(d)} ${Str.from_utf8_lossy(List.take_first(Str.to_utf8(d), 4))}" else short_day(d)

	year_of : Str -> U64
	year_of = |d| U64.from_str(Str.from_utf8_lossy(List.take_first(Str.to_utf8(d), 4))) ?? 0

	far : Str, Str -> Bool
	far = |today, d|
		match (StrengthTrend.day_number(today), StrengthTrend.day_number(d)) {
			(Ok(t), Ok(n)) => year_of(d) < year_of(today) or n - t >= 365
			_ => Bool.False
		}

	# the same with its weekday first, "Sun 27 Dec", as the plan names a day
	week_day : Str, Str -> Str
	week_day = |today, d|
		match StrengthTrend.day_number(d) {
			Ok(n) if n >= 0 => "${(List.get(["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"], I64.to_u64_wrap(n % 7))) ?? ""} ${dated(today, d)}"
			_ => d
		}
}

# The default window: the cards from y 100 to 556, the list 240
# wide at x 36, the stage 352 wide at x 292 and the numbers 280 wide at
# x 660; the top row ending at 420 over a charts' row 120 tall, the
# sessions chart under the list and the stage and the monthly weight under
# the numbers. Below Full the stage stands over the numbers beside the
# list; a Narrow window's numbers card is 150 tall and draws no chart; and
# every card keeps inside the content and off the others.
expect {
	full = LiftPage.layout({ w: 980.0, h: 600.0 })
	half = LiftPage.layout_with({ w: 735.0, h: 866.0 }, 0.0, |_w| 260.0, LiftPage.stage_least)
	slim = LiftPage.layout({ w: 432.0, h: 566.0 })
	apart = |a, b| a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y
	cards = |p| if (p.charts) [p.list, p.stage, p.facts, p.weeks, p.tons] else [p.list, p.stage, p.facts]
	pairs_apart = |p| List.all(cards(p), |a| List.all(cards(p), |b| a == b or apart(a, b)))
	full.list == { x: 36.0, y: 100.0, w: 240.0, h: 320.0 } and full.stage == { x: 292.0, y: 100.0, w: 352.0, h: 320.0 } and full.facts == { x: 660.0, y: 100.0, w: 280.0, h: 320.0 }
		and full.weeks == { x: 36.0, y: 436.0, w: 608.0, h: 120.0 } and full.tons == { x: 660.0, y: 436.0, w: 280.0, h: 120.0 } and full.charts
		and !(half.wide) and half.charts and half.facts.y > half.stage.y and half.facts.x == half.stage.x and half.facts.h == 260.0 and half.weeks.x + half.weeks.w == half.list.x + half.list.w and half.tons.x == half.stage.x
		and !(slim.charts) and slim.facts.h == 150.0 and slim.list.w == 124.0 and slim.stage.x + slim.stage.w == 392.0
		and pairs_apart(full) and pairs_apart(half) and pairs_apart(slim)
}

# the list holds the last session's lifts first, as it logged them, then
# the rest as the book orders them; a name no lift has opens the first
expect {
	l = |ex, day| { exercise: ex, points: [], e1rm: HoldsOnly, trend: NoEstimate, days: 1, last_day: day, last_sets: [], body: NoBody }
	r = |ex| { exercise: ex, sets: 3, reps: 10, kg: 10.0, hold_s: 0, per_side: Bool.False }
	sv = { ..Db.empty_strength_view, lifts: [l("Plank", "2026-12-24"), l("Row", "2026-12-24"), l("Squat", "2026-12-20"), l("Curl", "2026-11-02")], last: { id: 1, day: "2026-12-20", name: "", log: { rows: [r("Squat"), r("Curl"), r("Squat")], pasted: Bool.False } } }
	ls = LiftPage.ordered(sv)
	List.map(ls, |x| x.exercise) == ["Squat", "Curl", "Plank", "Row"] and LiftPage.in_last(sv) == 2
		and LiftPage.open_at(ls, "Row") == 3 and LiftPage.open_at(ls, "") == 0 and LiftPage.open_at(ls, "Bench") == 0
}

# a lift's next day: the first open strength session whose detail holds
# its words whole, case aside, and not inside a longer logged name, else
# the first open one, else none. "Goblet Squat 3x10" names Goblet Squat
# and not Squat, "tomorrow" names no Row, and "bench press 3x5" names no
# Barbell Bench Press, whose next day is then only the next lifting day
expect {
	plan = [{ day: "2026-12-26", detail: "upper body, narrow grip, as tomorrow" }, { day: "2026-12-27", detail: "Goblet squat 3x10, glute bridge" }, { day: "2026-12-28", detail: "squat 5x5" }, { day: "2026-12-29", detail: "bench press 3x5" }]
	names = ["Goblet Squat", "Squat", "Row", "Barbell Bench Press", "Deadlift"]
	at = |ex| LiftPage.next_in_plan(plan, names, ex)
	at("Goblet Squat") == Names("2026-12-27") and at("Squat") == Names("2026-12-28") and at("Row") == Lifting("2026-12-26")
		and at("Barbell Bench Press") == Lifting("2026-12-26") and at("Deadlift") == Lifting("2026-12-26")
		and LiftPage.next_in_plan([], names, "Deadlift") == NoneOpen
		and LiftPage.next_in_plan([{ day: "2026-12-26", detail: "" }], names, "Squat") == Lifting("2026-12-26")
		and LiftPage.words_of("Goblet squats 3x10, glute-bridge, press") == ["goblet", "squat", "3x10", "glute", "bridge", "press"]
		and LiftPage.next_in_plan([{ day: "2026-12-26", detail: "Squats 5x5" }, { day: "2026-12-28", detail: "Squat 5x5" }], names, "Squat") == Names("2026-12-26")
}

# a day reads as its weekday, its day of the month and its month, and its
# year when it lies in an earlier year than today or a year or more ahead
expect LiftPage.week_day("2026-12-25", "2026-12-27") == "Sun 27 Dec" and LiftPage.dated("2026-12-25", "2026-08-08") == "8 Aug" and LiftPage.week_day("2026-12-25", "soon") == "soon" and LiftPage.week_day("2026-12-25", "1970-01-01") == "Thu 1 Jan 1970"
	and LiftPage.dated("2026-12-25", "2025-05-30") == "30 May 2025" and LiftPage.dated("2026-12-25", "2025-12-26") == "26 Dec 2025" and LiftPage.dated("2026-12-25", "2025-12-31") == "31 Dec 2025" and LiftPage.dated("2026-12-25", "2026-01-02") == "2 Jan" and LiftPage.dated("2026-12-25", "2027-01-02") == "2 Jan" and LiftPage.dated("2026-12-25", "2025-12-25") == "25 Dec 2025" and LiftPage.dated("", "2024-11-02") == "2 Nov"

# a text wraps between words with no three dots: a date stays whole on its
# line, and a word wider than the room alone breaks where the room ends
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	Wrap.to_room(m, "Single Arm Half Kneeling Landmine Press", 12.0, Data, 120.0) == ["Single Arm Half", "Kneeling Landmine", "Press"]
		and Wrap.to_room(m, "last session, Fri 25 Dec", 12.0, Data, 100.0) == ["last session,", "Fri 25 Dec"]
		and Wrap.to_room(m, "no trend: last estimate 3 Oct 2025, over 4 weeks ago", 12.0, Data, 150.0) == ["no trend: last estimate", "3 Oct 2025, over 4 weeks", "ago"]
		and Wrap.to_room(m, "Supercalifragilistic", 12.0, Data, 60.0) == ["Supercalif", "ragilistic"]
}

# a lift with no trend takes its mark from its heaviest weights, first
# against latest by 2%
expect LiftPage.weights_direction([{ day: "a", kg: 22.68 }, { day: "b", kg: 27.22 }]) == Up
expect LiftPage.weights_direction([{ day: "a", kg: 11.34 }, { day: "b", kg: 11.34 }]) == Flat
expect LiftPage.weights_direction([{ day: "a", kg: 12.70 }, { day: "b", kg: 9.98 }]) == Down
expect LiftPage.weights_direction([]) == Flat
# a lift with a trend takes the trend's mark, whatever its weights did: a
# falling trend under rising weights points down, and an unclear one is level
expect {
	up = [{ day: "a", kg: 20.0 }, { day: "b", kg: 30.0 }]
	slope = |dir| Fit({ kg_per_week: 0.5, lo_kg_per_week: 0.3, hi_kg_per_week: 0.7, start_kg: 100.4, end_kg: 105.9, direction: dir, days: 11, approx_days: 0, from: "2026-08-20", to: "2026-11-09", span_days: 81 })
	lift = |trend| { exercise: "Curl", points: up, e1rm: HoldsOnly, trend, days: 2, last_day: "b", last_sets: [], body: NoBody }
	LiftPage.direction(lift(NoEstimate)) == Up and LiftPage.direction(lift(Stale({ last: "2026-08-02" }))) == Up
		and LiftPage.direction(lift(slope(Falling))) == Down and LiftPage.direction(lift(slope(Unclear))) == Flat and LiftPage.direction(lift(slope(Rising))) == Up
}

# two stored names that draw alike stay two lifts in the last session: the
# session's rows carry the stored names, and the list joins on them
expect {
	l = |ex| { exercise: ex, points: [], e1rm: HoldsOnly, trend: NoEstimate, days: 1, last_day: "2026-12-20", last_sets: [], body: NoBody }
	r = |ex| { exercise: ex, sets: 3, reps: 10, kg: 10.0, hold_s: 0, per_side: Bool.False }
	sv = { ..Db.empty_strength_view, lifts: [l("Curl"), l("Squat 🔥"), l("Squat 🏋")], last: { id: 1, day: "2026-12-20", name: "", log: { rows: [r("Squat 🏋"), r("Squat 🔥")], pasted: Bool.False } } }
	List.map(LiftPage.ordered(sv), |x| x.exercise) == ["Squat 🏋", "Squat 🔥", "Curl"] and LiftPage.in_last(sv) == 2 and LiftPage.shown("Squat 🔥") == LiftPage.shown("Squat 🏋")
}
