import core.StrengthTrend
import core.Units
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
	# A Full window (Theme.width) stands three cards side by side, the list
	# at the left, the stage in the middle and the open lift's numbers at
	# the right, over a row of the two charts of all lifting, sessions a
	# week and tonnage a month. Below Full the list keeps the left and the
	# stage stands over the numbers at the right. The charts' row stands
	# under the cards wherever the window is wider than Narrow and leaves
	# the cards band_least above it; a Narrow window, as beside the coach
	# panel on the smallest window, gives the room to the lift and draws
	# neither chart.
	Page : { list : Labels.Rect, stage : Labels.Rect, facts : Labels.Rect, weeks : Labels.Rect, tons : Labels.Rect, charts : Bool, wide : Bool }

	# the charts' row: at least chart_least tall, a share of the room on a
	# tall window, at most chart_most
	chart_least : F32
	chart_least = 170

	chart_most : F32
	chart_most = 220

	# the charts' row while the open lift's movement shows, so the cards over
	# it hold the picture with its chips and the lift's card its numbers with
	# the muscles
	chart_body : F32
	chart_body = 120

	# the least height the cards keep above the charts' row
	band_least : F32
	band_least = 250

	clamp : F32, F32, F32 -> F32
	clamp = |v, lo, hi| F32.max(lo, F32.min(hi, v))

	# The charts' row stands under the cards only where it leaves them their
	# room: on a Full window the cards' least height, band_least; below Full,
	# where the stage stands over the numbers, the stage's least height,
	# stage_least, which holds its words and a plot, and the numbers' least,
	# facts_least. A window shorter than that, as 1920 by 1080 at 150% with
	# the coach panel open, gives the charts' room to the lift.
	stage_least : F32
	stage_least = 190

	facts_least : F32
	facts_least = 220

	layout : { w : F32, h : F32 } -> Page
	layout = |win| layout_with(win, Bool.False)

	# The page for this model: while the open lift's movement shows or
	# opens, the body is the page's subject, so the charts' row is
	# chart_body tall, and below Full the stage takes body_share
	# of the cards' height, the numbers keeping facts_body_least and the
	# title line the cards rise by (cards_top).
	page : Ui.Model -> Page
	page = |model| layout_with(model.win, shows_body(model))

	body_share : F32
	body_share = 0.62

	# the least height the numbers keep under a body: the lift's name on
	# two lines, the exercise drawn, a fact whose value wraps to lines of
	# its own under its label, and the count of the rest
	facts_body_least : F32
	facts_body_least = 200

	# whether the open lift's movement shows or opens
	shows_body : Ui.Model -> Bool
	shows_body = |model| {
		lift = open_lift(model).map_ok(|l| l.exercise) ?? ""
		match model.lifts.demo.shown {
			Open(s, _) | Opening(s) => lift != "" and s.lift == lift
			_ => Bool.False
		}
	}

	# Where the cards start: under the title row, and, below Full while the
	# movement shows, one title line higher, the title then cut to one line
	# (Strength.texts) and its second line's room given to the lift's
	# numbers (layout_with).
	cards_top : { w : F32, h : F32 }, Bool -> F32
	cards_top = |win, body| if (body and !(Theme.full(win.w))) Theme.body_top - title_line else Theme.body_top

	# a line of the title below Full: its size and the gap under it
	title_line : F32
	title_line = 18

	layout_with : { w : F32, h : F32 }, Bool -> Page
	layout_with = |win, body| {
		top = cards_top(win, body)
		foot = win.h - Theme.card_floor
		l = Theme.edge_l
		r = Theme.right_edge(win.w)
		cw = r - l
		gap = Theme.card_gap
		room = foot - top
		chart_h = if (body) chart_body else clamp(room * 0.28, chart_least, chart_most)
		cards_least = if (Theme.full(win.w)) band_least else stage_least + gap + facts_least
		charts = !(Theme.narrow(win.w)) and room - chart_h - gap >= cards_least
		band_bottom = if (charts) foot - chart_h - gap else foot
		band_h = F32.max(0.0, band_bottom - top)
		half = (cw - gap) / 2.0
		weeks = { x: l, y: band_bottom + gap, w: half, h: chart_h }
		tons = { x: l + half + gap, y: band_bottom + gap, w: half, h: chart_h }
		if Theme.full(win.w) {
			list_w = clamp(cw * 0.22, 240.0, 320.0)
			facts_w = clamp(cw * 0.25, 280.0, 360.0)
			{
				list: { x: l, y: top, w: list_w, h: band_h },
				stage: { x: l + list_w + gap, y: top, w: cw - list_w - facts_w - 2.0 * gap, h: band_h },
				facts: { x: r - facts_w, y: top, w: facts_w, h: band_h },
				weeks,
				tons,
				charts,
				wide: Bool.True,
			}
		} else {
			list_w = clamp(cw * 0.4, 150.0, 260.0)
			rx = l + list_w + gap
			stage_h = if (body) F32.max(stage_least, F32.min(band_h * body_share, band_h - facts_body_least - title_line - gap)) else clamp(band_h * 0.36, stage_least, 320.0)
			{
				list: { x: l, y: top, w: list_w, h: band_h },
				stage: { x: rx, y: top, w: r - rx, h: stage_h },
				facts: { x: rx, y: top + stage_h + gap, w: r - rx, h: F32.max(0.0, band_h - stage_h - gap) },
				weeks,
				tons,
				charts,
				wide: Bool.False,
			}
		}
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

	# ── text fitted to a width ─────────────────────────────────────────────
	# a line cut to a width with three dots, the three dots alone at worst
	cut : Scene.Measure, Str, F32, Scene.Face, F32 -> Str
	cut = |measure, s, size, face, room|
		if (measure(s, size, face) <= room) s else cut_more(measure, s, size, face, room)

	cut_more : Scene.Measure, Str, F32, Scene.Face, F32 -> Str
	cut_more = |measure, s, size, face, room| {
		shorter = Str.trim_end(Str.from_utf8_lossy(List.drop_last(Str.to_utf8(s), 1)))
		if (shorter == "") "..."
		else if (measure("${shorter}...", size, face) <= room) "${shorter}..."
		else cut_more(measure, shorter, size, face, room)
	}

	# a text wrapped between words to a width: each line takes the most words
	# that fit, and a word wider than the width stands on a line of its own,
	# cut to it
	wrap : Scene.Measure, Str, F32, Scene.Face, F32 -> List(Str)
	wrap = |measure, s, size, face, room| {
		words = List.keep_if(Str.split_on(s, " "), |w| w != "")
		last = List.fold(
			words,
			{ done: [], cur: "" },
			|acc, w|
				if (acc.cur == "") { ..acc, cur: w }
				else if (measure("${acc.cur} ${w}", size, face) <= room) { ..acc, cur: "${acc.cur} ${w}" }
				else { done: List.append(acc.done, acc.cur), cur: w },
		)
		List.map(if (last.cur == "") last.done else List.append(last.done, last.cur), |l| cut(measure, l, size, face, room))
	}

	# at most `n` of a text's wrapped lines, the last cut with three dots
	# when more were left
	wrap_most : Scene.Measure, Str, F32, Scene.Face, F32, U64 -> List(Str)
	wrap_most = |measure, s, size, face, room, n| {
		ls = wrap(measure, s, size, face, room)
		if (List.len(ls) <= n) ls
		else {
			kept = List.take_first(ls, n)
			rest = Str.join_with(List.drop_first(ls, n - 1), " ")
			List.append(List.drop_last(kept, 1), cut_more(measure, "${rest}.", size, face, room))
		}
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

# a Full window stands the list, the stage and the numbers side by side
# over the two charts; a narrower one stands the stage over the numbers
# beside the list; a Narrow one draws no chart; and every card keeps inside
# the content and off the others
expect {
	full = LiftPage.layout({ w: 980.0, h: 600.0 })
	half = LiftPage.layout({ w: 735.0, h: 866.0 })
	slim = LiftPage.layout({ w: 490.0, h: 566.0 })
	apart = |a, b| a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y
	cards = |p| if (p.charts) [p.list, p.stage, p.facts, p.weeks, p.tons] else [p.list, p.stage, p.facts]
	pairs_apart = |p| List.all(cards(p), |a| List.all(cards(p), |b| a == b or apart(a, b)))
	full.wide and full.charts and full.stage.y == full.list.y and full.facts.x > full.stage.x and full.stage.w > 300.0
		and !(half.wide) and half.charts and half.facts.y > half.stage.y and half.facts.x == half.stage.x
		and !(slim.charts) and slim.stage.h >= 110.0 and slim.facts.h > 150.0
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

# a line too wide is cut with three dots; a text wraps between words, a
# word wider than the width cut to it; and a text held to two lines ends
# its second in three dots when words were left
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	LiftPage.cut(m, "Goblet Squat", 12.0, Data, 60.0) == "Goblet..." and LiftPage.cut(m, "Row", 12.0, Data, 60.0) == "Row"
		and LiftPage.wrap(m, "Single Arm Half Kneeling Landmine Press", 12.0, Data, 120.0) == ["Single Arm Half", "Kneeling Landmine", "Press"]
		and LiftPage.wrap_most(m, "Single Arm Half Kneeling Landmine Press", 12.0, Data, 120.0, 2) == ["Single Arm Half", "Kneeling Landmine..."]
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
