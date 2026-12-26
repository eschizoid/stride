import core.StrengthTrend
import core.Units
import Chrome
import Db
import DbKit
import Labels
import Scene
import Theme
import Ui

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

	# The lead: 15 points in the data face at every width, its first line's
	# top lead_top over the cards on a window whose title row stands in one
	# line, and lead_top_stacked on one whose title row stacks (Chrome), the
	# cards lead_gap under its last line.
	lead_size : F32
	lead_size = 15

	lead_pitch : F32
	lead_pitch = 18

	lead_gap : F32
	lead_gap = 14

	lead_top : F32
	lead_top = 68

	lead_top_stacked : F32
	lead_top_stacked = 60

	lead_y : F32 -> F32
	lead_y = |win_w| if (Chrome.stacked(win_w)) lead_top_stacked else lead_top

	# where the cards start under a lead of `lines` lines
	cards_top : { w : F32, h : F32 }, U64 -> F32
	cards_top = |win, lines| lead_y(win.w) + U64.to_f32(U64.max(1, lines)) * lead_pitch + lead_gap

	# the lead's words: what the page holds once a lift is logged, and before
	# one is, what the tab holds
	lead_text : Bool -> Str
	lead_text = |any_lift| if (any_lift) "lifts - what you lifted and how each lift moved" else "lifts - your strength sessions and their sets"

	# the lead's lines in the content's width
	lead_lines : Scene.Measure, { w : F32, h : F32 }, Bool -> List(Str)
	lead_lines = |measure, win, any_lift| wrap(measure, lead_text(any_lift), lead_size, Data, Theme.right_edge(win.w) - Theme.edge_l)

	# how many lines the lead takes: one where it fits whole, measured once,
	# else its wrapped lines' count
	lead_count : Scene.Measure, { w : F32, h : F32 }, Bool -> U64
	lead_count = |measure, win, any_lift|
		if (measure(lead_text(any_lift), lead_size, Data) <= Theme.right_edge(win.w) - Theme.edge_l) 1 else List.len(lead_lines(measure, win, any_lift))

	# the page with a one-line lead and a numbers card that needs no room
	layout : { w : F32, h : F32 } -> Page
	layout = |win| layout_with(win, 1, |_w| 0.0, stage_least)

	# The page under a lead of `lines` lines. `need` gives the numbers card's
	# height for its width, its whole content's, which sets its height below
	# Full; `least` is the stage's least height there.
	layout_with : { w : F32, h : F32 }, U64, (F32 -> F32), F32 -> Page
	layout_with = |win, lines, need, least| {
		top = cards_top(win, lines)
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

	# whether the open lift's movement shows or opens
	shows_body : Ui.Model -> Bool
	shows_body = |model| {
		lift = open_lift(model).map_ok(|l| l.exercise) ?? ""
		match model.lifts.demo.shown {
			Open(s, _) | Opening(s) => lift != "" and s.lift == lift
			_ => Bool.False
		}
	}

	# the list's card, which no other card's height moves
	list_rect : Ui.Model -> Labels.Rect
	list_rect = |model| (layout_with(model.win, lead_count(Scene.measure_of(model), model.win, !(List.is_empty(model.lifts.strength.lifts))), |_w| 0.0, stage_least)).list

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

	# ── text fitted to a width ─────────────────────────────────────────────
	# Nothing on the page is cut with three dots: a text too wide for its room
	# wraps between words, each line taking the most words that fit. A date
	# stays whole on its line ("Fri 25 Dec", "31 Dec 2025"), and a word wider
	# than the room alone is broken where the room ends.
	wrap : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap = |measure, s, size, face, room| if (measure(s, size, face) <= room) (if (Str.trim(s) == "") [] else [Str.trim(s)]) else wrap_phrases(measure, phrases(s), size, face, room)

	# the same, with each of `units` (runs of words, "press U") kept on one
	# line as a date is
	wrap_keeping : Scene.Measure, Str, F32, Scene.Face, F32, List(Str) -> List(Str)
	wrap_keeping = |measure, s, size, face, room, units|
		if measure(s, size, face) <= room {
			[s]
		} else {
			wrap_phrases(measure, kept_together(phrases(s), List.map(units, |u| List.keep_if(Str.split_on(u, " "), |w| w != ""))), size, face, room)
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
		if n <= 1 {
			1
		} else {
			match Str.from_utf8(List.take_first(b, n)) {
				Ok(t) if measure(t, size, face) <= room => n
				_ => fitting(measure, b, n - 1, size, face, room)
			}
		}

	# a text's words, a date's weekday, day, month and year joined into one
	# phrase so it never breaks across lines
	phrases : Str -> List(Str)
	phrases = |s| {
		words = List.keep_if(Str.split_on(s, " "), |w| w != "")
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

	# whether a word continues the date the phrase before it holds: a day of
	# the month after a weekday, a month after a day, a year after a month
	joins : Str, Str -> Bool
	joins = |p, w| {
		last = (List.last(Str.split_on(p, " "))) ?? ""
		bare = Str.drop_suffix(Str.drop_suffix(w, ","), ")")
		weekday = List.contains(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], last)
		month = List.contains(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], Str.drop_suffix(bare, ","))
		is_day = |t| (U64.from_str(t) ?? 0) >= 1 and (U64.from_str(t) ?? 0) <= 31 and Str.count_utf8_bytes(t) <= 2
		is_year = |t| Str.count_utf8_bytes(t) == 4 and (U64.from_str(t) ?? 0) >= 1900
		last_month = List.contains(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], last)
		(weekday and is_day(bare)) or (is_day(last) and month) or (last_month and is_year(bare))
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

# The spec's default window: the cards from y 100 to 556, the list 240
# wide at x 36, the stage 352 wide at x 292 and the numbers 280 wide at
# x 660; the top row ending at 420 over a charts' row 120 tall, the
# sessions chart under the list and the stage and the monthly weight under
# the numbers. Below Full the stage stands over the numbers beside the
# list; a Narrow window's numbers card is 150 tall and draws no chart; and
# every card keeps inside the content and off the others.
expect {
	full = LiftPage.layout({ w: 980.0, h: 600.0 })
	half = LiftPage.layout_with({ w: 735.0, h: 866.0 }, 1, |_w| 260.0, LiftPage.stage_least)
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
	LiftPage.wrap(m, "Single Arm Half Kneeling Landmine Press", 12.0, Data, 120.0) == ["Single Arm Half", "Kneeling Landmine", "Press"]
		and LiftPage.wrap(m, "last session, Fri 25 Dec", 12.0, Data, 100.0) == ["last session,", "Fri 25 Dec"]
		and LiftPage.wrap(m, "no trend: last estimate 3 Oct 2025, over 4 weeks ago", 12.0, Data, 150.0) == ["no trend: last estimate", "3 Oct 2025, over 4 weeks", "ago"]
		and LiftPage.wrap(m, "Supercalifragilistic", 12.0, Data, 60.0) == ["Supercalif", "ragilistic"]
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
