import core.RepMax
import core.Say
import core.StrengthTrend
import rr.Color
import Chart
import Chrome
import Db
import DemoCatalog
import DemoStage
import Labels
import LiftList
import LiftPage
import LiftPicks
import Marks
import Scene
import Segmented
import StateLifts
import Theme
import Ui

import Wrap

LiftFacts :: [].{
	# The open lift's numbers, in their card at the page's right, one fact a
	# row: its label at the left in the faint ink and its value at the right,
	# on the next line, right-aligned, when the two do not fit side by side.
	# In order: the lift's name, and while its movement shows the exercise
	# drawn when that name differs; its sets the last time; its heaviest
	# weight first and latest with the change between them, and under it the
	# day it starts from and the days it was logged on; its estimated
	# one-rep max with that estimate's trend over twelve weeks and a note on
	# what it is; its next day in the plan; and while the movement shows,
	# the lift's heaviest weight each day as a strip and the muscles it
	# works as bars. Every number a lift cannot have stands as the reason in
	# its place (ADR 0009, ADR 0026). A card too short for all of it drops
	# from the end, the muscles first, and says how much it left out.
	#
	# The card's height sets the page's below Full (page): it is as tall as
	# all of this needs, and the stage over it takes the rest.

	# what a value's colour says: a gain in form's teal, a drop in the loss
	# pink, a plain value in the bright ink, a reason in the muted ink
	Tone : [Gain, Drop, Plain, Reason]

	tone_c : Tone -> Color.Rgba
	tone_c = |t|
		match t {
			Gain => Theme.tsb_c
			Drop => Theme.loss_c
			Plain => Theme.ink
			Reason => Theme.ink_muted
		}

	# A fact: its label, its value in its tone, a change after the value in
	# a tone of its own ("" for none), and a faint line under it ("" for
	# none).
	Fact : { label : Str, value : Str, tone : Tone, tail : Str, tail_tone : Tone, under : Str, peak : Str }

	fact : Str, Str, Tone -> Fact
	fact = |label, value, tone| { label, value, tone, tail: "", tail_tone: Plain, under: "", peak: "" }

	# ── what the card says ─────────────────────────────────────────────────
	# A lift's heaviest weight: its first and latest heaviest weights a day
	# and the change between them by the 2% rule its direction mark reads
	# (LiftPage.weights_direction), then the first such day and how many
	# days carry a weight. A lift logged once states its one weight. A lift
	# logged without a weight states its most reps in a set, or its longest
	# hold, the same way, over the days that carry them.
	weight_fact : [Metric, Imperial], Str, Db.Lift -> Fact
	weight_fact = |units, today, l| {
		since = |day, n| "since ${LiftPage.dated(today, day)}, on ${U64.to_str(n)} ${if (n == 1) "day" else "days"}"
		n = List.len(l.points)
		if n >= 2 {
			first = (List.first(l.points)) ?? { day: "", kg: 0.0 }
			latest = (List.last(l.points)) ?? first
			ends = range_text(units, first.kg, latest.kg)
			change = match LiftPage.weights_direction(l.points) {
				Up => { text: "up ${change_text(units, latest.kg - first.kg)}", tone: Gain }
				Down => { text: "down ${change_text(units, first.kg - latest.kg)}", tone: Drop }
				Flat => { text: "about the same", tone: Reason }
			}
			{ label: "heaviest weight", value: ends, tone: Plain, tail: change.text, tail_tone: change.tone, under: since(first.day, n), peak: peak_of(List.map(l.points, |p| { day: p.day, v: p.kg }), |kg| "heaviest ${LiftPage.mass(units, kg)}", today) }
		} else if n == 1 {
			fact("heaviest weight", "${LiftPage.mass(units, ((List.first(l.points)) ?? { day: "", kg: 0.0 }).kg)}, one day so far", Plain)
		} else {
			body = |label, pts, unit, peak_word| {
				first = (List.first(pts)) ?? { day: "", n: 0 }
				latest = (List.last(pts)) ?? first
				if List.len(pts) <= 1 {
					fact(label, "${I64.to_str(latest.n)}${unit}, one day so far", Plain)
				} else {
					{ ..fact(label, "${I64.to_str(first.n)}${unit} to ${I64.to_str(latest.n)}${unit}", Plain), under: since(first.day, List.len(pts)), peak: peak_of(List.map(pts, |p| { day: p.day, v: I64.to_f64(p.n) }), |v| peak_word(F64.round_to_i64_try(v) ?? 0), today) }
				}
			}
			match l.body {
				Reps(pts) => body("most reps in a set", pts, "", |k| "most ${I64.to_str(k)} reps")
				Holds(pts) => body("longest hold", pts, " s", |k| "longest ${I64.to_str(k)} s")
				NoBody => fact("heaviest weight", "no weight logged", Reason)
			}
		}
	}

	# A range of weights writes its unit once, after its second end: "8 to
	# 18 kg", "17.6 to 39.7 lb", each end at the precision `stride strength`
	# prints it at (core Units).
	range_text : [Metric, Imperial], F64, F64 -> Str
	range_text = |units, a, b| "${bare(LiftPage.mass(units, a))} to ${LiftPage.mass(units, b)}"

	# a change of weight in the view's unit, a whole number without its
	# ".0": "up 10 kg", "up 22 lb", "down 2.5 kg"
	change_text : [Metric, Imperial], F64 -> Str
	change_text = |units, kg| {
		m = LiftPage.mass(units, kg)
		unit = if (Str.ends_with(m, " lb")) " lb" else if (Str.ends_with(m, " kg")) " kg" else ""
		n = bare(m)
		"${if (Str.ends_with(n, ".0")) Str.drop_suffix(n, ".0") else n}${unit}"
	}

	# a weight's number without its unit
	bare : Str -> Str
	bare = |m| Str.drop_suffix(Str.drop_suffix(m, " kg"), " lb")

	# The day a lift peaked, where that day stands strictly above both its
	# first and its latest day, a tie going to the latest such day: the
	# range under its label names only the ends, so the line under it names
	# the peak ("heaviest 25 kg on 3 Nov"); "" where the peak is an end.
	peak_of : List({ day : Str, v : F64 }), (F64 -> Str), Str -> Str
	peak_of = |pts, word, today|
		match (List.first(pts), List.last(pts)) {
			(Ok(a), Ok(b)) => {
				top = List.fold(pts, a, |m, p| if (p.v >= m.v) p else m)
				if (top.v > a.v and top.v > b.v) "${word(top.v)} on ${LiftPage.dated(today, top.day)}" else ""
			}
			_ => ""
		}

	# A lift whose sets were stored before stride kept whether a set was
	# done per side cannot be read for a one-rep max: a per-side set's reps
	# count both sides. Every sync settles through the analyze that reads the
	# sets again with their sides (Analyze.settle!), so an athlete connected
	# to Strava presses U, the window's own sync; one without a connection,
	# whose U cannot sync, has the coach read the sets again, or runs the
	# analyze in a terminal with no coach. R then reloads the view, since a
	# sync that brought nothing new reloads none.
	Unread : [Sync, Coach, Terminal]

	unread_of : Ui.Model -> Unread
	unread_of = |model| if (model.settings.stored.connected) Sync else if (Chrome.answers(model)) Coach else Terminal

	unread_text : Unread -> Str
	unread_text = |how|
		match how {
			Sync => "none yet: press U to update, then R"
			Coach => "none yet: ask the coach to read your sets again, then press R"
			Terminal => Say.in_terminal("none yet - `stride analyze`, then press R")
		}

	# a lift's estimated one-rep max, or why it has none
	e1rm_fact : [Metric, Imperial], Unread, Db.Lift -> Fact
	e1rm_fact = |units, connected, l| {
		label = "one-rep max, est."
		if List.is_empty(l.points) {
			fact(label, "none: no weight logged", Reason)
		} else {
			match l.e1rm {
				Est(x) => fact(label, "${if (x.approx) "~" else ""}${LiftPage.mass(units, x.kg)}", Plain)
				OverCeiling => fact(label, "none: every set over ${I64.to_str(RepMax.max_reps)} reps", Reason)
				HoldsOnly => fact(label, "none: holds only", Reason)
				Unread => fact(label, unread_text(connected), Reason)
			}
		}
	}

	# The trend of a lift's daily estimates over the twelve weeks to today
	# (core.StrengthTrend), or why it has none, in plain words. The days a
	# missing trend counts are those of the twelve weeks it reads that give
	# a one-rep max, since the lift may have been logged on more days before
	# them, or past the rep ceiling.
	trend_fact : [Metric, Imperial], Str, Db.Lift -> Fact
	trend_fact = |units, today, l| {
		label = "last ${I64.to_str(StrengthTrend.window_days // 7)} weeks"
		weeks = |n| "${I64.to_str(n)} ${if (n == 1) "week" else "weeks"}"
		days = |n| if (n == 0) "no day" else if (n == 1) "1 day" else "${U64.to_str(n)} days"
		needs = "needs ${U64.to_str(StrengthTrend.least_days)} over ${weeks(StrengthTrend.least_span_days // 7)}"
		if List.is_empty(l.points) {
			fact(label, "none: no weight logged", Reason)
		} else {
			match l.trend {
				Fit(s) =>
					match s.direction {
						Rising => fact(label, "${StrengthTrend.ends_text(units, s)}, rising", Gain)
						Falling => fact(label, "${StrengthTrend.ends_text(units, s)}, falling", Drop)
						Flat => fact(label, "${StrengthTrend.ends_text(units, s)}, flat", Plain)
						Unclear => fact(label, "no clear change", Reason)
					}
				NoEstimate => fact(label, "no trend: no one-rep max to read", Reason)
				Stale(x) => fact(label, "no trend: last estimate ${LiftPage.dated(today, x.last)}, over ${weeks(StrengthTrend.stale_days // 7)} ago", Reason)
				TooFewDays(x) => fact(label, "no trend yet: ${days(x.days)} in ${weeks(StrengthTrend.window_days // 7)}, ${needs}", Reason)
				TooShort(x) => fact(label, "no trend yet: ${days(x.days)} over ${weeks(StrengthTrend.weeks_of(x.span_days))}, ${needs}", Reason)
				Uneven(x) => fact(label, "no trend yet: ${days(x.days)} over ${weeks(StrengthTrend.weeks_of(x.span_days))}, too few in one half", Reason)
			}
		}
	}

	# whether the one-rep max or its trend carries a "~"
	approx : Db.Lift -> Bool
	approx = |l| {
		e = match l.e1rm {
			Est(x) => x.approx
			_ => Bool.False
		}
		t = match l.trend {
			Fit(s) => s.approx_days > 0
			_ => Bool.False
		}
		!(List.is_empty(l.points)) and (e or t)
	}

	# the note under the one-rep max: what it is, and what a "~" means when
	# one shows
	note_lines : Db.Lift -> List(Str)
	note_lines = |l| List.concat(["the most you could lift once, from your sets"], if (approx(l)) ["~ means from 11 or 12 reps"] else [])

	# the lift's next day in the plan (LiftPage.next_in_plan), worded as what
	# is known: the next day whose detail mentions it, which a detail about
	# an unlogged lift of the same words can do too, or the next lifting
	# day, which may hold it under other words
	plan_fact : Db.StrengthView, Str -> Fact
	plan_fact = |sv, exercise|
		match LiftPage.next_in_plan(sv.plan, List.map(sv.lifts, |x| x.exercise), exercise) {
			Names(d) => fact("next planned", "${LiftPage.week_day(sv.today, d)} mentions it", Plain)
			Lifting(d) => fact("next planned", "${LiftPage.week_day(sv.today, d)}, a lifting day", Plain)
			NoneOpen => fact("next planned", "no lifting day planned", Plain)
		}

	last_fact : Db.StrengthView, Db.Lift -> Fact
	last_fact = |sv, l| fact("last time, ${LiftPage.dated(sv.today, l.last_day)}", LiftList.sets_text(sv.mass, l.last_sets), Plain)

	# Every fact the card states for a lift, in the order it states them.
	facts : Db.StrengthView, Unread, Db.Lift -> List(Fact)
	facts = |sv, connected, l| [last_fact(sv, l), weight_fact(sv.mass, sv.today, l), e1rm_fact(sv.mass, connected, l), trend_fact(sv.mass, sv.today, l), plan_fact(sv, l.exercise)]

	# The card's words while no lift has its sets logged: what stands here,
	# why it is empty and what fills it. A description pasted on Strava
	# reaches stride only by a sync, which U runs; the set line is the shape
	# the pasted-sets adapter reads (Peloton.parse). "press U" and the set
	# line are each kept on one line.
	empty_text : Str
	empty_text = "Each lift's numbers and its movement show here once its sets are logged. None of your strength sessions has its sets logged yet. On Strava, paste them into a recent session's description, the lift's name on one line and its sets under it, like 3 x 10 • 18 kg, then press U to sync."

	empty_units : List(Str)
	empty_units = ["press U", "3 x 10 • 18 kg,"]

	# the words' lines in a width
	empty_lines : Scene.Measure, F32 -> List(Str)
	empty_lines = |measure, w| Wrap.keeping(measure, empty_text, empty_size, Data, w, empty_units)

	# ── on screen ──────────────────────────────────────────────────────────
	# A row's label and value at fact_size on fact_pitch, a value moved
	# under its label on value_pitch, the faint line under a value at
	# small_size on small_pitch.
	fact_size : F32
	fact_size = 12

	fact_pitch : F32
	fact_pitch = 17

	value_pitch : F32
	value_pitch = 15

	small_size : F32
	small_size = 11

	small_pitch : F32
	small_pitch = 13

	# A text sits in the middle of its line's pitch: a row's line drops
	# row_drop under its top, a value on the lines under its label value_drop.
	row_drop : F32
	row_drop = (fact_pitch - fact_size) / 2.0

	value_drop : F32
	value_drop = (value_pitch - fact_size) / 2.0

	# the least room between a label and its value on one line
	fact_gap : F32
	fact_gap = 8

	# the name's line, and the gaps: inside a block, between blocks
	name_pitch : F32
	name_pitch = 22

	caption_pitch : F32
	caption_pitch = 15

	# the strip of the lift's heaviest weight each day: its plot's height,
	# which shrinks to strip_least before anything drops, the plot's left
	# edge past the room's (the muscles' bars start there too), and the
	# months' row under it
	strip_h : F32
	strip_h = 22

	strip_least : F32
	strip_least = 12

	column : F32
	column = 80

	months_h : F32
	months_h = 13

	muscle_pitch : F32
	muscle_pitch = 12

	bar_most : F32
	bar_most = 36

	bar_h : F32
	bar_h = 6

	# the name's size: 18 points on a Full window, 16 below it
	name_size : F32 -> F32
	name_size = |win_w| if (Theme.full(win_w)) 18 else 16

	# A line the card writes: its text, where it starts or ends, its size,
	# face and colour.
	Line : { text : Str, x : F32, y : F32, align : [Left, Right], size : F32, face : Scene.Face, color : Color.Rgba }

	# A block of the card, laid from its top: its lines, its height and
	# what it adds (the strip, the muscles).
	Block : { lines : List(Line), h : F32, strip : Try(Strip, [NoStrip]), bars : List(DemoStage.Bar), facts : U64 }

	# the strip's plot: its box, its points, its two ticks and the months
	Strip : { box : Labels.Rect, pts : List(Labels.Pt), ticks : List({ y : F32, label : Str }), months : List({ x : F32, label : Str }) }

	line : Str, F32, F32, [Left, Right], F32, Scene.Face, Color.Rgba -> Line
	line = |text, x, y, align, size, face, color| { text, x, y, align, size, face, color }

	block : List(Line), F32 -> Block
	block = |lines, h| { lines, h, strip: Err(NoStrip), bars: [], facts: 0 }

	# A fact's row from y: the label at the left and the value at the
	# right, the change after it in its own tone; the value on the lines
	# under the label, right-aligned and wrapped, where both do not fit; then
	# the faint line under it, right-aligned. Its lines and its height.
	row : Scene.Measure, Fact, Labels.Rect, F32 -> { lines : List(Line), h : F32 }
	row = |measure, f, room, y| {
		right = room.x + room.w
		whole = if (f.tail == "") f.value else "${f.value}, ${f.tail}"
		lw = measure(f.label, fact_size, Data)
		vw = measure(whole, fact_size, Data)
		beside = lw + fact_gap + vw <= room.w
		label = [line(f.label, room.x, y + row_drop, Left, fact_size, Data, Theme.ink_faint)]
		# the value's parts on one line ending at the right edge
		one = |vy|
			if f.tail == "" {
				[line(f.value, right, vy, Right, fact_size, Data, tone_c(f.tone))]
			} else {
				tw = measure(" ${f.tail}", fact_size, Data)
				[line("${f.value},", right - tw, vy, Right, fact_size, Data, tone_c(f.tone)), line(f.tail, right, vy, Right, fact_size, Data, tone_c(f.tail_tone))]
			}
		value =
			if beside {
				{ lines: one(y + row_drop), h: fact_pitch }
			} else if vw <= room.w {
				{ lines: one(y + fact_pitch + value_drop), h: fact_pitch + value_pitch }
			} else {
				head = Wrap.to_room(measure, if (f.tail == "") f.value else "${f.value},", fact_size, Data, room.w)
				tail = if (f.tail == "") [] else Wrap.to_room(measure, f.tail, fact_size, Data, room.w)
				# a reason in words wraps from the label's edge, a value from the right
				vx = if (f.tone == Reason) room.x else right
				valign = if (f.tone == Reason) Left else Right
				hl = List.map_with_index(head, |t, i| line(t, vx, y + fact_pitch + value_drop + U64.to_f32(i) * value_pitch, valign, fact_size, Data, tone_c(f.tone)))
				tl = List.map_with_index(tail, |t, i| line(t, right, y + fact_pitch + value_drop + U64.to_f32(List.len(head) + i) * value_pitch, Right, fact_size, Data, tone_c(f.tail_tone)))
				{ lines: List.concat(hl, tl), h: fact_pitch + U64.to_f32(List.len(head) + List.len(tail)) * value_pitch }
			}
		under = under_lines(measure, f, room.w)
		ul = List.map_with_index(under, |t, i| line(t, right, y + value.h + 1.0 + U64.to_f32(i) * small_pitch, Right, small_size, Data, Theme.ink_faint))
		{ lines: List.join([label, value.lines, ul]), h: value.h + U64.to_f32(List.len(under)) * small_pitch }
	}

	# The faint line under a value: its days and, where the lift peaked
	# between its ends, the peak after them on the same line where both fit,
	# else on lines of its own, never cut.
	under_lines : Scene.Measure, Fact, F32 -> List(Str)
	under_lines = |measure, f, w|
		if f.under == "" {
			[]
		} else if f.peak == "" {
			Wrap.to_room(measure, f.under, small_size, Data, w)
		} else if measure("${f.under}, ${f.peak}", small_size, Data) <= w {
			["${f.under}, ${f.peak}"]
		} else {
			List.concat(Wrap.to_room(measure, "${f.under},", small_size, Data, w), Wrap.to_room(measure, f.peak, small_size, Data, w))
		}

	# a text's lines at the small size in the faint ink from y, wrapped to
	# the room, and their height
	small : Scene.Measure, List(Str), Labels.Rect, F32, F32 -> { lines : List(Line), h : F32 }
	small = |measure, words, room, y, pitch| {
		ls = List.join(List.map(words, |t| Wrap.to_room(measure, t, small_size, Data, room.w)))
		{ lines: List.map_with_index(ls, |t, i| line(t, room.x, y + (pitch - small_size) / 2.0 + U64.to_f32(i) * pitch, Left, small_size, Data, Theme.ink_faint)), h: U64.to_f32(List.len(ls)) * pitch }
	}

	# the name, and while the movement shows on a window wider than Narrow
	# the exercise drawn where its name differs, with the gap under them
	title_block : Scene.Measure, Str, Str, Labels.Rect, F32, F32 -> Block
	title_block = |measure, name, drawn, room, y, size| {
		names = Wrap.to_room(measure, LiftPage.shown(name), size, Prose, room.w)
		nl = List.map_with_index(names, |t, i| line(t, room.x, y + (name_pitch - size) / 2.0 + U64.to_f32(i) * name_pitch, Left, size, Prose, Theme.ink))
		top = y + U64.to_f32(List.len(names)) * name_pitch
		if drawn != "" and drawn != LiftPage.shown(name) {
			c = small(measure, ["shown: ${drawn}"], room, top, caption_pitch)
			block(List.concat(nl, c.lines), top + c.h + DemoStage.gap_in - y)
		} else {
			block(nl, top + DemoStage.gap_between - y)
		}
	}

	# the one-rep max, the note on how it is read right under it, then its
	# trend
	orm_block : Scene.Measure, Db.StrengthView, Unread, Db.Lift, Labels.Rect, F32 -> Block
	orm_block = |measure, sv, connected, l, room, y| {
		a = row(measure, e1rm_fact(sv.mass, connected, l), room, y)
		n = small(measure, note_lines(l), room, y + a.h + 2, small_pitch)
		gap = if (List.is_empty(n.lines)) 0.0 else 2.0 + n.h
		b = row(measure, trend_fact(sv.mass, sv.today, l), room, y + a.h + gap)
		block(List.join([a.lines, n.lines, b.lines]), a.h + gap + b.h)
	}

	# The strip of the lift's heaviest weight each day (LiftPage.series_of)
	# from y: its title, then a plot `ph` tall from the column's edge to the
	# room's right, from zero to a round step past its highest, its top tick
	# with its unit and its zero right-aligned before it, and the months
	# under it.
	strip_block : Scene.Measure, Str, LiftPage.Series, Labels.Rect, F32, F32 -> Block
	strip_block = |measure, today, s, room, y, ph| {
		top = y + DemoStage.gap_between
		title = small(measure, [s.title], room, top, caption_pitch)
		box = { x: room.x + column, y: top + title.h + DemoStage.gap_in, w: F32.max(1.0, room.w - column), h: ph }
		hi = List.fold(s.pts, 0.0, |a, p| F64.max(a, p.v))
		step = Chart.nice_step({ lo: 0.0, hi: LiftPage.f32(F64.max(1.0, hi * 1.08)) }, 2)
		scale_hi = LiftPage.ceil_of(LiftPage.f32(F64.max(1.0, hi * 1.08)) / step) * step
		days = List.map(s.pts, |p| StrengthTrend.day_number(p.day) ?? 0)
		d0 = (List.first(days)) ?? 0
		d1 = (List.last(days)) ?? d0
		span = I64.to_f32(d1 - d0)
		x_of = |d| if (span <= 0.0) box.x + box.w / 2.0 else box.x + I64.to_f32(d - d0) / span * box.w
		pts = List.map2(days, s.pts, |d, p| { x: x_of(d), y: box.y + box.h - LiftPage.f32(p.v) / scale_hi * box.h })
		top_label = if (s.unit == "reps") U64.to_str(F32.round_to_u64_try(scale_hi) ?? 0) else "${U64.to_str(F32.round_to_u64_try(scale_hi) ?? 0)} ${s.unit}"
		strip = { box, pts, ticks: [{ y: box.y, label: top_label }, { y: box.y + box.h, label: "0" }], months: LiftPage.month_marks(today, s.pts, d0, d1, x_of) }
		{ lines: title.lines, h: DemoStage.gap_between + title.h + DemoStage.gap_in + ph + months_h, strip: Ok(strip), bars: [], facts: 0 }
	}

	# The muscles it works from y, most first, each a row: its name at the
	# left, in the muted ink while lit and the faint ink while not, and a
	# bar from the column's edge as long as its share beside the muscle
	# that works most, at most bar_most (DemoStage.ranked, lit by
	# DemoStage.lit). A lift's closest movement lists its muscles by name in
	# the order of their names, with no bar, since that movement's shares
	# are not the lift's.
	muscles_block : Scene.Measure, StateLifts.Shown, StateLifts.Ask, Labels.Rect, F32, U64 -> Block
	muscles_block = |measure, s, ask, room, y, k| {
		# a closest movement names its muscles and never how much each works:
		# by name, with no bar
		closest = DemoCatalog.closest_of(s.lift, s.exercise).is_ok()
		ranked = DemoStage.ranked(s.muscles)
		ms = List.take_first(if (closest) List.sort_with(ranked, |a, b| by_name(a.name, b.name)) else ranked, k)
		top = y + DemoStage.gap_between
		head = small(measure, [if (closest) closest_muscles_text else muscles_text], room, top, caption_pitch)
		most = List.fold(ms, 0.0, |a, m| F32.max(a, m.share))
		cols = columns_in(room.w, List.len(ms))
		rows = muscle_rows_of(List.len(ms), cols)
		bars = List.map_with_index(
			ms,
			|m, i| {
				col = i // rows
				ry = top + head.h + U64.to_f32(i % rows) * muscle_pitch
				cx = room.x + U64.to_f32(col) * muscle_col
				share = if (most > 0.0) m.share / most else 0.0
				{ name: m.name, index: m.index, row: { x: cx - 4.0, y: ry - 1.0, w: (if (cols > 1) muscle_col else room.w + 4.0), h: muscle_pitch }, bar: { x: cx + column, y: ry + 3.0, w: if (closest) 0.0 else F32.max(2.0, bar_most * share), h: bar_h }, on: DemoStage.lit(ask, m.index) }
			},
		)
		{ lines: head.lines, h: DemoStage.gap_between + head.h + U64.to_f32(rows) * muscle_pitch, strip: Err(NoStrip), bars, facts: 0 }
	}

	# The muscles stand in two columns, filled down the first and then the
	# second, where the room holds both (muscle_col and a column's name and
	# bar, two_from wide), and in one otherwise; a single muscle takes one
	# row.
	muscle_col : F32
	muscle_col = 132

	two_from : F32
	two_from = muscle_col + column + bar_most

	columns_in : F32, U64 -> U64
	columns_in = |w, n| if (w >= two_from and n > 1) 2 else 1

	muscle_rows_of : U64, U64 -> U64
	muscle_rows_of = |n, cols| U64.max(1, (n + cols - 1) // cols)

	muscles_text : Str
	muscles_text = "muscles it works, most first"

	closest_muscles_text : Str
	closest_muscles_text = "muscles the closest movement works"

	# two names in the order of their bytes, so a closest movement's muscles
	# stand in an order that says nothing of how much each works
	by_name : Str, Str -> [Before, Same, After]
	by_name = |a, b| {
		xs = Str.to_utf8(a)
		ys = Str.to_utf8(b)
		match List.find_first(List.map2(xs, ys, |x, y| { x, y }), |p| p.x != p.y) {
			Ok(p) => if (p.x < p.y) Before else After
			Err(_) => if (List.len(xs) < List.len(ys)) Before else if (List.len(xs) > List.len(ys)) After else Same
		}
	}

	# The last lines of a card that cannot hold all of it: how many blocks it
	# left out and what shows them, wrapped to the room, never cut.
	more_lines : Scene.Measure, U64, F32 -> List(Str)
	more_lines = |measure, n, w| Wrap.to_room(measure, "${U64.to_str(n)} more below - make the window taller", small_size, Data, w)

	# the room the card keeps for the count at its foot: the gap above it
	# and one line, the count's shortest form ("N more below"), so a whole
	# block is never given up for the count's longer words
	more_h : Scene.Measure, F32 -> F32
	more_h = |_measure, _w| DemoStage.gap_between + small_pitch

	# ── the card ───────────────────────────────────────────────────────────
	Card : { region : Labels.Rect, lines : List(Line), strip : Try(Strip, [NoStrip]), bars : List(DemoStage.Bar), mx : F32, my : F32, left : U64, left_facts : U64 }

	# the movement the card speaks for: shown or opening for what the page
	# has open (LiftPage.subject)
	shown_for : Ui.Model -> Try(StateLifts.Shown, [NotShown])
	shown_for = |model| {
		sub = LiftPage.subject(model)
		match model.lifts.demo.shown {
			Open(s, _) | Opening(s) if StateLifts.is_for(s, sub) => Ok(s)
			_ => Err(NotShown)
		}
	}

	# The card's blocks from the room's top, the strip's plot `ph` tall and
	# the muscles' first `k`: a lift's on the athlete's own lifts, an
	# exercise's on the coach's picks, none while the page has neither open.
	blocks : Ui.Model, Scene.Measure, Labels.Rect, F32, U64 -> Try(List(Block), [Nothing])
	blocks = |model, measure, room, ph, k|
		if LiftPage.suggested(model) {
			id = LiftPage.open_exercise(model)
			if (id == "") Err(Nothing) else Ok(exercise_blocks(model, measure, id, room, ph, k))
		} else {
			match LiftPage.open_lift(model) {
				Ok(l) => Ok(lift_card(model, measure, l, room, ph, k))
				Err(_) => Err(Nothing)
			}
		}

	# A lift's card: the name, and while its movement shows on a window wider
	# than Narrow the exercise drawn where its name differs, then its numbers
	# (lift_blocks).
	lift_card : Ui.Model, Scene.Measure, Db.Lift, Labels.Rect, F32, U64 -> List(Block)
	lift_card = |model, measure, l, room, ph, k| {
		shown = shown_for(model)
		drawn = match shown {
			Ok(s) if !(Theme.narrow(model.win.w)) and DemoCatalog.closest_of(s.lift, s.exercise).is_err() => s.name
			_ => ""
		}
		t = title_block(measure, l.exercise, drawn, room, room.y, name_size(model.win.w))
		List.prepend(lift_blocks(model, measure, l, shown, room, room.y + t.h, ph, k), t)
	}

	# A lift's numbers from y: the last time, the heaviest weight with the
	# block gap under it, the one-rep max, the next day in the plan and,
	# while the movement shows, the strip (for a lift of two days or more)
	# and the muscles.
	lift_blocks : Ui.Model, Scene.Measure, Db.Lift, Try(StateLifts.Shown, [NotShown]), Labels.Rect, F32, F32, U64 -> List(Block)
	lift_blocks = |model, measure, l, shown, room, y1, ph, k| {
		sv = model.lifts.strength
		connected = unread_of(model)
		a = row(measure, last_fact(sv, l), room, y1)
		y2 = y1 + a.h
		w = row(measure, weight_fact(sv.mass, sv.today, l), room, y2)
		y3 = y2 + w.h + DemoStage.gap_in
		o = orm_block(measure, sv, connected, l, room, y3)
		y4 = y3 + o.h + DemoStage.gap_in
		p = row(measure, plan_fact(sv, l.exercise), room, y4)
		y5 = y4 + p.h
		extra = match shown {
			Ok(s) => {
				strip = match LiftPage.series_of(sv.mass, l) {
					Ok(x) if List.len(x.pts) >= 2 => [strip_block(measure, sv.today, x, room, y5, ph)]
					_ => []
				}
				y6 = y5 + List.fold(strip, 0.0, |acc, b| acc + b.h)
				muscles = if (List.is_empty(s.muscles)) [] else [muscles_block(measure, s, model.lifts.demo.ask, room, y6, k)]
				List.concat(strip, muscles)
			}
			Err(_) => []
		}
		List.concat([{ ..block(a.lines, a.h), facts: 1 }, { ..block(w.lines, w.h + DemoStage.gap_in), facts: 1 }, { ..block(o.lines, o.h + DemoStage.gap_in), facts: 2 }, { ..block(p.lines, p.h), facts: 1 }], extra)
	}

	# An exercise's card on the coach's picks: its name, then right under it
	# the coach's reason, never cut, or that the find field opened it from
	# the library, and what it needs; then, for one the athlete logs, that
	# lift's numbers as on their own lifts, and for one never logged that it
	# is not, how to log it, and the muscles it works. No weight, set or rep
	# is suggested.
	exercise_blocks : Ui.Model, Scene.Measure, Str, Labels.Rect, F32, U64 -> List(Block)
	exercise_blocks = |model, measure, id, room, ph, k| {
		sv = model.lifts.strength
		size = name_size(model.win.w)
		names = Wrap.to_room(measure, LiftPage.exercise_name(sv, id), size, Prose, room.w)
		nl = List.map_with_index(names, |t, i| line(t, room.x, room.y + (name_pitch - size) / 2.0 + U64.to_f32(i) * name_pitch, Left, size, Prose, Theme.ink))
		top = room.y + U64.to_f32(List.len(names)) * name_pitch
		said = match LiftPage.reason_of(model, id) {
			Ok(r) => LiftPicks.reason_text(r)
			Err(_) => LiftPicks.library_text
		}
		c = small(measure, [said, LiftPicks.needs_text(id)], room, top, caption_pitch)
		head = block(List.concat(nl, c.lines), top + c.h + DemoStage.gap_between - room.y)
		y1 = room.y + head.h
		shown = shown_for(model)
		rest =
			match LiftPage.logged_as(sv, id) {
				Ok(l) => lift_blocks(model, measure, l, shown, room, y1, ph, k)
				Err(_) => {
					nly = line(LiftPicks.not_logged_text, room.x, y1 + row_drop, Left, fact_size, Data, Theme.ink)
					how = Wrap.keeping(measure, LiftPicks.log_text(id), small_size, Data, room.w, LiftPicks.log_units(id))
					hl = List.map_with_index(how, |t, i| line(t, room.x, y1 + fact_pitch + (caption_pitch - small_size) / 2.0 + U64.to_f32(i) * caption_pitch, Left, small_size, Data, Theme.ink_faint))
					# that it is not logged, then how to log it, each a block, so a
					# short card keeps the first and counts the rest
					not_yet = block([nly], fact_pitch)
					how_to = block(hl, U64.to_f32(List.len(how)) * caption_pitch)
					y2 = y1 + not_yet.h + how_to.h
					muscles = match shown {
						Ok(s) if !(List.is_empty(s.muscles)) => [muscles_block(measure, s, model.lifts.demo.ask, room, y2, k)]
						_ => []
					}
					List.concat([not_yet, how_to], muscles)
				}
			}
		List.prepend(rest, head)
	}

	# the card's whole height in a card `w` wide, padding included, its
	# strip at full height
	need : Ui.Model, Scene.Measure, F32 -> F32
	need = |model, measure, w|
		match blocks(model, measure, { x: 0.0, y: 0.0, w: F32.max(0.0, w - 2.0 * Theme.card_pad), h: 1000000.0 }, strip_h, DemoStage.bars_most) {
			Ok(bs) => List.fold(bs, 2.0 * Theme.card_pad, |acc, b| acc + b.h)
			Err(_) => numbers_least
		}

	numbers_least : F32
	numbers_least = LiftPage.numbers_least

	# The card in its region: every block while the room holds them; else the
	# strip shrunk toward strip_least first, then the blocks that fit from
	# the top over a last line counting the rest, the name always.
	card : Ui.Model, Scene.Measure, LiftPage.Page -> Card
	card = |model, measure, p| card_in(model, measure, region_of(model, p))

	# The card's region: the numbers card, or while no lift has its sets
	# logged the one card that spans the stage's and the numbers' columns, so
	# the page says once what stands there and what fills it; the coach's
	# picks keep the numbers card, whose exercise needs no lift logged.
	region_of : Ui.Model, LiftPage.Page -> Labels.Rect
	region_of = |model, p| if (!(LiftPage.suggested(model)) and List.is_empty(model.lifts.strength.lifts)) merged(p) else p.facts

	merged : LiftPage.Page -> Labels.Rect
	merged = |p| { x: p.stage.x, y: p.stage.y, w: p.facts.x + p.facts.w - p.stage.x, h: p.facts.y + p.facts.h - p.stage.y }

	empty_size : F32
	empty_size = 13

	empty_pitch : F32
	empty_pitch = 17

	card_in : Ui.Model, Scene.Measure, Labels.Rect -> Card
	card_in = |model, measure, region| {
		room = Marks.room(region)
		base = { region, lines: [], strip: Err(NoStrip), bars: [], mx: model.mouse_x, my: model.mouse_y, left: 0, left_facts: 0 }
		match blocks(model, measure, room, strip_h, DemoStage.bars_most) {
			Err(_) if LiftPage.suggested(model) => base
			Err(_) => {
				said = empty_lines(measure, room.w)
				{ ..base, lines: List.map_with_index(said, |t, i| line(t, room.x, room.y + (empty_pitch - empty_size) / 2.0 + U64.to_f32(i) * empty_pitch, Left, empty_size, Data, Theme.ink_muted)) }
			}
			Ok(full) => {
				total = List.fold(full, 0.0, |acc, b| acc + b.h)
				over = total - room.h
				has_strip = List.any(full, |b| b.strip.is_ok())
				ph = if (over > 0.0 and has_strip) strip_h - F32.min(strip_h - strip_least, over) else strip_h
				bs = if (ph < strip_h) (blocks(model, measure, room, ph, DemoStage.bars_most)) ?? full else full
				sum = List.fold(bs, 0.0, |acc, b| acc + b.h)
				# the muscles, last, drop a row at a time from the end, the most
				# working kept, while their heading and one row still fit
				rows = muscle_cut(bs, sum, room.h - more_h(measure, room.w), room.w).map_ok(|c| { kept: (blocks(model, measure, room, ph, c.k)) ?? bs, left: c.left })
				kept_left =
					if sum <= room.h + 0.01 {
						{ kept: bs, left: 0 }
					} else {
						match rows {
							Ok(r) => r
							Err(_) => {
								out = (
									List.fold_until(
										bs,
										{ acc: 0.0, out: [] },
										|st, b|
											if List.is_empty(st.out) or st.acc + b.h <= room.h - more_h(measure, room.w) + 0.01 {
												Continue({ acc: st.acc + b.h, out: List.append(st.out, b) })
											} else {
												Break(st)
											},
									)
								).out
								{ kept: out, left: List.len(bs) - List.len(out) }
							}
						}
					}
				kept = kept_left.kept
				left = kept_left.left
				# The count stands a block gap under the last block kept, as each
				# block stands a gap under the one before it: its words wrapped
				# where the room holds them, else the count alone on the line
				# more_h keeps, or on the room's last line where the card's first
				# block, always kept, leaves none.
				kept_h = List.fold(kept_left.kept, 0.0, |acc, b| acc + b.h) + DemoStage.gap_between
				wrapped = more_lines(measure, left, room.w)
				said = if (kept_h + U64.to_f32(List.len(wrapped)) * small_pitch <= room.h + 0.01) wrapped else ["${U64.to_str(left)} more below"]
				more_y = F32.min(room.y + kept_h, room.y + room.h - U64.to_f32(List.len(said)) * small_pitch)
				more = if (left == 0) [] else List.map_with_index(said, |t, i| line(t, room.x, more_y + U64.to_f32(i) * small_pitch, Left, small_size, Data, Theme.ink_faint))
				strip = (List.find_first(kept, |b| b.strip.is_ok())).map_ok(|b| b.strip) ?? Err(NoStrip)
				{ ..base, lines: List.concat(List.join(List.map(kept, |b| b.lines)), more), strip, bars: List.join(List.map(kept, |b| b.bars)), left, left_facts: List.fold(bs, 0, |a, b| a + b.facts) - List.fold(kept, 0, |a, b| a + b.facts) }
			}
		}
	}

	# How far the muscles cut where the card cannot hold every row: as many
	# whole rows as fit under every other block in `fit`, the most working
	# muscles in them, and how many went; none when the last block is not
	# the muscles, when every row fits, or when not even one row does.
	muscle_cut : List(Block), F32, F32, F32 -> Try({ k : U64, left : U64 }, [NoCut])
	muscle_cut = |bs, sum, fit, w|
		match List.last(bs) {
			Ok(mb) if !(List.is_empty(mb.bars)) => {
				n = List.len(mb.bars)
				cols = columns_in(w, n)
				rows = muscle_rows_of(n, cols)
				head = mb.h - U64.to_f32(rows) * muscle_pitch
				room = fit - (sum - mb.h) - head
				r = if (room <= 0.0) 0 else F32.floor_to_u64_try(room / muscle_pitch) ?? 0
				if r >= 1 and r < rows {
					k = r * cols
					Ok({ k, left: n - k })
				} else {
					Err(NoCut)
				}
			}
			_ => Err(NoCut)
		}

	# ── the page ───────────────────────────────────────────────────────────
	# The page for this model (LiftPage.layout_with): the title row's drop in
	# the window's fonts, the numbers card's whole height below Full, and the
	# least the stage keeps over it: while the movement shows, a picture
	# LiftPage.picture_least tall over the stage's band, else its words and
	# a plot.
	page : Ui.Model -> LiftPage.Page
	page = |model| {
		measure = Scene.measure_of(model)
		drop = LiftPage.title_drop(measure, model)
		least =
			match shown_for(model) {
				Ok(s) => LiftPage.picture_least + DemoStage.band_h(measure, LiftPage.right_w(model.win) - 2.0 * Theme.card_pad, s) + Theme.card_pad + LiftPage.head_h(LiftPage.closest_head(measure, s, LiftPage.right_w(model.win) - 2.0 * Theme.card_pad))
				Err(_) => LiftPage.stage_least
			}
		LiftPage.layout_with(model.win, drop, |w| need(model, measure, w), least)
	}

	# ── what it writes and draws ───────────────────────────────────────────
	texts : Scene.Measure, Card -> List(Labels.Label(Scene.Item))
	texts = |measure, c| {
		at = |ln| Scene.fixed(measure, { text: ln.text, size: ln.size, color: ln.color, face: ln.face, prep: Fresh }, { x: ln.x, y: ln.y, align: if (ln.align == Right) Right else Left }, c.region)
		lines = List.map(c.lines, at)
		strip = match c.strip {
			Ok(s) => {
				ticks = List.map(s.ticks, |t| at(line(t.label, s.box.x - 6.0, t.y - small_size / 2.0, Right, small_size, Data, Theme.ink_faint)))
				months = List.map(
					Chart.roomy(measure, s.months, small_size),
					|m| {
						half = measure(m.label, small_size, Data) / 2.0
						Scene.fixed(measure, Scene.data(m.label, small_size, Theme.ink_faint), { x: F32.max(s.box.x + half, F32.min(s.box.x + s.box.w - half, m.x)), y: s.box.y + s.box.h + 4.0, align: Center }, c.region)
					},
				)
				List.concat(ticks, months)
			}
			Err(_) => []
		}
		names = List.map(c.bars, |b| at(line(b.name, b.row.x + 4.0, b.row.y + 1.5, Left, small_size, Data, if (b.on) Theme.ink_muted else Theme.ink_faint)))
		List.join([lines, strip, names])
	}

	# the strip's series: its top rule, its baseline, the line from day to
	# day in lifting's colour with a dot on each day while they are few
	# enough to tell apart and on the newest always; and the muscles' bars,
	# each from its baseline at the column's edge, in the body's muscle
	# colour while lit and the rug's faint ink while not
	series : Card -> List(Chart.Series)
	series = |c| {
		strip = match c.strip {
			Ok(s) => [
				Grid({ ys: [s.box.y], x0: s.box.x, x1: s.box.x + s.box.w }),
				Baseline({ x0: s.box.x, x1: s.box.x + s.box.w, y: s.box.y + s.box.h }),
				Line({ pts: s.pts, role: Strength, how: Straight }),
				Dots({ pts: if (List.len(s.pts) <= 40) s.pts else List.take_last(s.pts, 1), size: Changed, role: Strength }),
			]
			Err(_) => []
		}
		bars = if (List.is_empty(c.bars)) [] else [Columns({ cols: List.map(List.keep_if(c.bars, |b| b.bar.w > 0.0), |b| { box: b.bar, role: if (b.on) Muscle else Rug, stress: Plain, dir: Right }) })]
		List.concat(strip, bars)
	}

	# the row under the pointer lifted, then the strip and the bars
	shapes : Card -> List(Marks.Shape)
	shapes = |c| {
		hot = List.join(List.map(c.bars, |b| if (Marks.inside(c.mx, c.my, b.row)) Segmented.lit(b.row, Hot) else []))
		List.concat(hot, Chart.shapes(series(c)))
	}

	# the shapes the gate holds text off: the strip's dots and each bar
	marks : Card -> List(Labels.Mark)
	marks = |c| {
		dots = match c.strip {
			Ok(s) => List.map_with_index(s.pts, |pt, i| { key: "the lift card's point ${U64.to_str(i)}", box: { x: pt.x - Marks.dot_r(Data), y: pt.y - Marks.dot_r(Data), w: 2.0 * Marks.dot_r(Data), h: 2.0 * Marks.dot_r(Data) } })
			Err(_) => []
		}
		List.concat(dots, List.map(c.bars, |b| { key: "the ${b.name} bar", box: b.bar }))
	}

	# the muscle whose row is under a point
	muscle_at : Card, F32, F32 -> Try(U64, [Miss])
	muscle_at = |c, x, y|
		match List.find_first(c.bars, |b| Marks.inside(x, y, b.row)) {
			Ok(b) => Ok(b.index)
			Err(_) => Err(Miss)
		}
}

# a lift's heaviest weight reads first and latest with its change, up in
# teal and down in pink by the 2% rule and about the same within it, over
# the first day and the days that carry a weight; a first day in an earlier
# year carries its year; a lift logged once states its one weight with no
# second line; a lift without weight states its reps or its hold
expect {
	p = |d, kg| { day: d, kg }
	l = |pts| { exercise: "Goblet Squat", points: pts, e1rm: HoldsOnly, trend: NoEstimate, days: 14, last_day: "2026-12-24", last_sets: [], body: NoBody }
	up = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2026-08-14", 8.0), p("2026-10-01", 12.0), p("2026-12-24", 18.0)]))
	down = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2026-08-08", 20.0), p("2026-12-24", 17.5)]))
	same = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2025-05-30", 20.0), p("2026-12-24", 20.2)]))
	one = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2026-12-24", 18.0)]))
	reps = LiftFacts.weight_fact(Metric, "2026-12-25", { ..l([]), body: Reps([{ day: "2026-12-10", n: 12 }, { day: "2026-12-24", n: 15 }]) })
	hold = LiftFacts.weight_fact(Metric, "2026-12-25", { ..l([]), body: Holds([{ day: "2026-12-24", n: 30 }]) })
	none = LiftFacts.weight_fact(Metric, "2026-12-25", l([]))
	(up.label, up.value, up.tail, up.tail_tone, up.under) == ("heaviest weight", "8 to 18 kg", "up 10 kg", Gain, "since 14 Aug, on 3 days")
		and (down.tail, down.tail_tone) == ("down 2.5 kg", Drop)
		and (same.tail, same.under) == ("about the same", "since 30 May 2025, on 2 days")
		and (one.value, one.under, one.tail) == ("18 kg, one day so far", "", "")
		and (reps.label, reps.value, reps.under) == ("most reps in a set", "12 to 15", "since 10 Dec, on 2 days")
		and (hold.label, hold.value, hold.under) == ("longest hold", "30 s, one day so far", "")
		and (none.label, none.value, none.tone) == ("heaviest weight", "no weight logged", Reason)
}

# every number a lift cannot have says why in its place, in plain words:
# a lift with no weight, every set past the ceiling, holds only, unread
# sets, a trend's missing days in its twelve weeks, a short span, an uneven
# one and a stale one; and the plan's next day as it is known
expect {
	one = { exercise: "Goblet Squat", points: [{ day: "2026-12-24", kg: 18.0 }], e1rm: Est({ kg: 24.0, reps: 10, approx: Bool.False }), trend: TooFewDays({ days: 1, span_days: 0 }), days: 1, last_day: "2026-12-24", last_sets: [{ exercise: "Goblet Squat", sets: 3, reps: 10, kg: 18.0, hold_s: 0, per_side: Bool.False }], body: NoBody }
	sv = |plan| { ..Db.empty_strength_view, plan, lifts: [one], today: "2026-12-25" }
	trend = |t| (LiftFacts.trend_fact(Metric, "2026-12-25", { ..one, trend: t })).value
	e1rm = |e| (LiftFacts.e1rm_fact(Metric, Sync, { ..one, e1rm: e })).value
	List.map(LiftFacts.facts(sv([{ day: "2026-12-29", detail: "goblet squat" }]), Sync, one), |f| "${f.label}: ${f.value}") == ["last time, 24 Dec: 3x10 @ 18 kg", "heaviest weight: 18 kg, one day so far", "one-rep max, est.: 24 kg", "last 12 weeks: no trend yet: 1 day in 12 weeks, needs 4 over 8 weeks", "next planned: Tue 29 Dec mentions it"]
		and trend(TooFewDays({ days: 0, span_days: 0 })) == "no trend yet: no day in 12 weeks, needs 4 over 8 weeks"
		and trend(TooFewDays({ days: 3, span_days: 20 })) == "no trend yet: 3 days in 12 weeks, needs 4 over 8 weeks"
		and trend(TooShort({ days: 5, span_days: 34 })) == "no trend yet: 5 days over 4 weeks, needs 4 over 8 weeks"
		and trend(Uneven({ days: 6, span_days: 70 })) == "no trend yet: 6 days over 10 weeks, too few in one half"
		and trend(Stale({ last: "2026-10-03" })) == "no trend: last estimate 3 Oct, over 4 weeks ago"
		and trend(NoEstimate) == "no trend: no one-rep max to read"
		and (LiftFacts.trend_fact(Metric, "2026-12-25", { ..one, points: [] })).value == "none: no weight logged"
		and e1rm(OverCeiling) == "none: every set over 12 reps" and e1rm(HoldsOnly) == "none: holds only"
		and (LiftFacts.plan_fact(sv([{ day: "2026-12-26", detail: "upper body" }]), "Goblet Squat")).value == "Sat 26 Dec, a lifting day"
		and (LiftFacts.plan_fact(sv([]), "Goblet Squat")).value == "no lifting day planned"
		and LiftFacts.note_lines(one) == ["the most you could lift once, from your sets"]
		and LiftFacts.note_lines({ ..one, e1rm: Est({ kg: 24.0, reps: 12, approx: Bool.True }) }) == ["the most you could lift once, from your sets", "~ means from 11 or 12 reps"]
}

# weights logged in pounds read in pounds at the precision they were
# entered at, and a per-side set's last time reads one side's reps
expect {
	p = |d, kg| { day: d, kg }
	l = { exercise: "Curl", points: [p("2026-11-01", 13.6077711), p("2026-12-01", 15.8757329)], e1rm: HoldsOnly, trend: NoEstimate, days: 2, last_day: "2026-12-01", last_sets: [{ exercise: "Curl", sets: 3, reps: 16, kg: 15.8757329, hold_s: 0, per_side: Bool.True }], body: NoBody }
	f = LiftFacts.weight_fact(Imperial, "2026-12-25", l)
	(f.value, f.tail) == ("30 to 35 lb", "up 5 lb")
		and (LiftFacts.last_fact({ ..Db.empty_strength_view, mass: Imperial, today: "2026-12-25" }, l)).value == "3x8/side @ 35 lb"
}

# a value too wide beside its label goes under it, right-aligned, and one
# too wide for the room wraps there with no three dots; the change keeps
# its own tone on the value's line
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	room = { x: 0.0, y: 0.0, w: 150.0, h: 300.0 }
	beside = LiftFacts.row(m, { ..LiftFacts.fact("last time", "3x10", Plain), tail: "", under: "" }, room, 0.0)
	under = LiftFacts.row(m, { ..LiftFacts.fact("heaviest weight", "8 to 18 kg", Plain), tail: "up 10 kg", tail_tone: Gain }, room, 0.0)
	long = LiftFacts.row(m, LiftFacts.fact("last 12 weeks", "no trend yet: 1 day in 12 weeks, needs 4 over 8 weeks", Reason), room, 0.0)
	beside.h == 17.0 and List.len(beside.lines) == 2
		and under.h == 32.0 and List.map(under.lines, |l| l.y) == [2.5, 18.5, 18.5] and List.map(under.lines, |l| l.color) == [Theme.ink_faint, Theme.ink, Theme.tsb_c]
		and List.all(long.lines, |l| !(Str.contains(l.text, "...")) and m(l.text, 12.0, Data) <= 150.0) and long.h == 17.0 + 3.0 * 15.0
		and LiftFacts.more_lines(m, 2, 400.0) == ["2 more below - make the window taller"] and List.len(LiftFacts.more_lines(m, 2, 100.0)) >= 2 and Str.join_with(LiftFacts.more_lines(m, 2, 100.0), " ") == "2 more below - make the window taller"
}

# a lift whose sets were stored before stride kept their sides says what
# the athlete does to read it: press U, the window's sync, when connected to
# Strava; when not, ask the coach beside a coach agent, and run the analyze
# in a terminal without one
expect {
	l = { exercise: "Goblet Squat", points: [{ day: "2026-12-24", kg: 24.0 }], e1rm: Unread, trend: NoEstimate, days: 1, last_day: "2026-12-24", last_sets: [], body: NoBody }
	(LiftFacts.e1rm_fact(Metric, Sync, l)).value == "none yet: press U to update, then R"
		and (LiftFacts.e1rm_fact(Metric, Terminal, l)).value == "none yet - in a terminal: stride analyze, then press R"
		and (LiftFacts.e1rm_fact(Metric, Coach, l)).value == "none yet: ask the coach to read your sets again, then press R"
}

# a range of weights writes its unit once, and a whole change drops its
# ".0", so the heaviest weight stays beside its label on the default
# window: "8 to 18 kg, up 10 kg", "60 to 163 kg, up 103 kg", "17.6 to 39.7
# lb, up 22 lb"
expect LiftFacts.range_text(Metric, 8.0, 18.0) == "8 to 18 kg" and LiftFacts.change_text(Metric, 10.0) == "10 kg"
	and LiftFacts.range_text(Metric, 60.0, 163.0) == "60 to 163 kg" and LiftFacts.change_text(Metric, 103.0) == "103 kg"
	and LiftFacts.range_text(Imperial, 8.0, 18.0) == "17.6 to 39.7 lb" and LiftFacts.change_text(Imperial, 10.0) == "22 lb"
	and LiftFacts.change_text(Metric, 2.5) == "2.5 kg"

# The muscles stand in two columns where the card holds both, filled down
# the first: six take three rows, a single one a row. A card too short for
# every row keeps the whole rows that fit, the most working muscles in
# them, and counts the rest; one that fits them all, or not even one row,
# cuts none.
expect {
	bar = |i| { name: "M${U64.to_str(i)}", index: i, row: { x: 0.0, y: 0.0, w: 10.0, h: 12.0 }, bar: { x: 0.0, y: 0.0, w: 10.0, h: 6.0 }, on: Bool.True }
	block = |n, rows| { lines: [], h: 23.0 + U64.to_f32(rows) * 12.0, strip: Err(NoStrip), bars: List.map_with_index(List.repeat({}, n), |_u, i| bar(i)), facts: 0 }
	facts = { lines: [], h: 200.0, strip: Err(NoStrip), bars: [], facts: 5 }
	cut = |n, rows, w, fit| LiftFacts.muscle_cut([facts, block(n, rows)], 223.0 + U64.to_f32(rows) * 12.0, fit, w)
	LiftFacts.columns_in(248.0, 6) == 2 and LiftFacts.muscle_rows_of(6, 2) == 3 and LiftFacts.muscle_rows_of(1, 1) == 1 and LiftFacts.columns_in(248.0, 1) == 1 and LiftFacts.columns_in(184.0, 6) == 1
		and cut(6, 3, 248.0, 273.0).is_err()
		and cut(10, 5, 248.0, 273.0) == Ok({ k: 8, left: 2 })
		and cut(6, 6, 150.0, 273.0) == Ok({ k: 4, left: 2 })
		and cut(10, 5, 248.0, 230.0).is_err()
}

# the empty card keeps "press U" and its set line whole on one line at
# every width a card may give it, and never ends a line in three dots
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.4
	List.all(
		[120.0, 150.0, 184.0, 210.0, 248.0, 300.0, 360.0, 420.0, 560.0, 616.0],
		|w| {
			ls = LiftFacts.empty_lines(m, w)
			List.any(ls, |l| Str.contains(l, "press U")) and List.any(ls, |l| Str.contains(l, "3 x 10 • 18 kg,")) and List.all(ls, |l| !(Str.ends_with(l, "press")) and !(Str.ends_with(l, "...")))
		},
	)
}

# A lift that peaked between its ends names its peak under the range,
# strictly above both ends, a tie going to the latest day; a lift whose
# peak is an end names none; reps and holds say what they count
expect {
	p = |d, kg| { day: d, kg }
	l = |pts| { exercise: "Goblet Squat", points: pts, e1rm: HoldsOnly, trend: NoEstimate, days: 3, last_day: "2026-12-24", last_sets: [], body: NoBody }
	peaked = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2026-08-14", 8.0), p("2026-11-03", 25.0), p("2026-11-20", 25.0), p("2026-12-24", 18.0)]))
	rising = LiftFacts.weight_fact(Metric, "2026-12-25", l([p("2026-08-14", 8.0), p("2026-11-03", 12.0), p("2026-12-24", 18.0)]))
	reps = LiftFacts.weight_fact(Metric, "2026-12-25", { ..l([]), body: Reps([{ day: "2026-12-01", n: 12 }, { day: "2026-12-10", n: 18 }, { day: "2026-12-24", n: 15 }]) })
	hold = LiftFacts.weight_fact(Metric, "2026-12-25", { ..l([]), body: Holds([{ day: "2026-12-01", n: 30 }, { day: "2026-12-10", n: 60 }, { day: "2026-12-24", n: 45 }]) })
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 5.4
	(peaked.peak, peaked.value) == ("heaviest 25 kg on 20 Nov", "8 to 18 kg") and rising.peak == ""
		and reps.peak == "most 18 reps on 10 Dec" and hold.peak == "longest 60 s on 10 Dec"
		and LiftFacts.under_lines(m, peaked, 400.0) == ["since 14 Aug, on 4 days, heaviest 25 kg on 20 Nov"]
		and LiftFacts.under_lines(m, peaked, 200.0) == ["since 14 Aug, on 4 days,", "heaviest 25 kg on 20 Nov"]
}
