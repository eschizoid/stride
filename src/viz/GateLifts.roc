import core.Sports
import core.StrengthTrend
import Chart
import Db
import GateKit
import Marks
import Scroll
import Strength
import Theme
import Ui

GateLifts :: [].{
	# The lifts tab's gate: its fixtures here, its expects below the block,
	# on the athletes, faces, sizes and judges of GateKit.

	# ── the lifts tab's fixtures ────────────────────────────────────────────
	# lifts, more rows than the widest window holds, rising, flat or falling,
	# some named wider than the name column; every fourth logged on one day,
	# the rest on several
	lifts : List(Db.Lift)
	lifts =
		List.map(
			GateKit.seq(50),
			|n| {
				names = ["Back Squat", "Romanian Deadlift", "Tall Kneeling Dumbbell Overhead Press", "Dumbbell Pass Through to Push Up", "Pull Up", "Reverse Grip Tricep Kickback", "Single Arm Half Kneeling Landmine Press With Rotation"]
				name = (List.get(names, I64.to_u64_wrap(n % 7))) ?? "Curl"
				step = I64.to_f64(n % 3) - 1.0
				# every e1RM state in turn: an estimate in range and one past it, a
				# lift over the rep ceiling, one only held, one not yet re-read
				e1rm =
					match n % 5 {
						0 => Est({ kg: 30.0 + I64.to_f64(n) * 1.75, reps: 8, approx: Bool.False })
						1 => Est({ kg: 112.5 + I64.to_f64(n % 9) * 10.0, reps: 12, approx: Bool.True })
						2 => OverCeiling
						3 => HoldsOnly
						_ => Unread
					}
				# every trend state in turn on a lift with an e1RM: rising, falling
				# from a heavy start with an estimate from 12 reps in it, unclear,
				# stale, one half too sparse and too short; and too few days, which
				# a lift logged on one day always is
				slope = |rate, start, dir, approx| Fit({ kg_per_week: rate, lo_kg_per_week: rate - 0.4, hi_kg_per_week: rate + 0.4, start_kg: start, end_kg: start + rate * 11.0, direction: dir, days: 11, approx_days: approx, from: "2026-08-20", to: "2026-11-09", span_days: 81 })
				trend =
					match e1rm {
						Est(_) if n % 4 == 0 => TooFewDays({ days: 1, span_days: 0 })
						Est(_) =>
							match n % 6 {
								0 => slope(1.25, 60.0, Rising, 0)
								1 => slope(-0.75, 226.0, Falling, 3)
								2 => slope(0.3, 80.0, Unclear, 0)
								3 => Stale({ last: "2026-08-02" })
								4 => Uneven({ days: 6, span_days: 70 })
								_ => TooShort({ days: 5, span_days: 34 })
							}
						_ => NoEstimate
					}
				{ exercise: "${name} ${I64.to_str(n)}", points: List.map(GateKit.seq(if (n % 4 == 0) 1 else 5), |d| { day: "2026-10-${GateKit.two(d * 5)}", kg: 20.0 + I64.to_f64(n % 9) * 5.0 + step * I64.to_f64(d) * 2.5 }), e1rm, trend }
			},
		)

	# the strength view for an athlete who lifts, in a mass unit: the
	# latest session's sets with newer unlogged sessions above them, the
	# weeks of sessions and the months of tonnage, the last in progress
	strength_of : [Metric, Imperial] -> Db.StrengthView
	strength_of = |mass| {
		lifts,
		last: { id: 9, day: "2026-11-09", name: "Afternoon Workout - full body with the Tuesday group at the gym downtown", log: { rows: GateKit.set_rows, pasted: Bool.False } },
		unlogged: [{ day: "2026-11-12", name: "Morning Workout" }, { day: "2026-11-11", name: "Yoga" }],
		weeks: List.map_with_index(GateKit.week_starts, |mon, i| { mon, total: 2 + U64.to_i64_wrap(i % 3), with_sets: 1 + U64.to_i64_wrap(i % 2) }),
		tonnage: List.map_with_index(List.take_last(GateKit.months, 12), |month, i| { month, kg: 9000.0 + U64.to_f64(i % 5) * 2500.0, covered: 3 + U64.to_i64_wrap(i % 4), total: 8, partial: i == 11 }),
		mass,
	}

	# a beginner's strength view: three lifts, one of them logged on one
	# day, and a latest session of four exercises
	few_lifts_of : [Metric, Imperial] -> Db.StrengthView
	few_lifts_of = |mass| {
		sv = strength_of(mass)
		few = List.concat(List.take_first(List.keep_if(sv.lifts, |l| !(Strength.first_day(l))), 2), List.take_first(List.keep_if(sv.lifts, Strength.first_day), 1))
		{ ..sv, lifts: few, last: { ..sv.last, log: { rows: List.take_first(sv.last.log.rows, 4), pasted: Bool.False } } }
	}

	lifts_models : List({ name : Str, model : Ui.Model })
	lifts_models =
		List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = { ..GateKit.athlete_model(a, sz), view: 9 }
							if List.any(GateKit.athlete_heads(a), |h| Sports.class(h) == StrengthLike) {
								[
									{ name: "${a.name} lifts at ${GateKit.size_name(sz)}", model: { ..base, lifts: { ..base.lifts, strength: strength_of(Metric) } } },
									{ name: "${a.name} lifts in pounds, scrolled at ${GateKit.size_name(sz)}", model: { ..base, lifts: { ..base.lifts, strength: strength_of(Imperial), off: 10, last_off: 4 } } },
									{ name: "${a.name} lifts in their first month at ${GateKit.size_name(sz)}", model: { ..base, lifts: { ..base.lifts, strength: { ..strength_of(Metric), tonnage: [{ month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] } } } },
									{ name: "${a.name} lifts with one finished month at ${GateKit.size_name(sz)}", model: { ..base, lifts: { ..base.lifts, strength: { ..strength_of(Imperial), tonnage: [{ month: "2026-10", kg: 9000.0, covered: 4, total: 6, partial: Bool.False }, { month: "2026-11", kg: 1900.0, covered: 1, total: 1, partial: Bool.True }] } } } },
									{ name: "${a.name} lifts with three lifts at ${GateKit.size_name(sz)}", model: { ..base, lifts: { ..base.lifts, strength: few_lifts_of(Metric) } } },
								]
							} else {
								[{ name: "${a.name} lifts with no lifting at ${GateKit.size_name(sz)}", model: base }]
							}
						},
					),
				),
			),
		)

	# the lifts view for a lifter whose latest session logs the first `n`
	# of set_rows, with no unlogged session above it
	session_model : U64, { w : F32, h : F32 } -> Ui.Model
	session_model = |n, sz| {
		lifter = { name: "lifter", units: Imperial, sports: [{ sport: "WeightTraining", sessions: 140 }] }
		sv = strength_of(Imperial)
		last = { ..sv.last, log: { rows: List.take_first(GateKit.set_rows, n), pasted: Bool.False } }
		{ ..GateKit.with_lifts(GateKit.athlete_model(lifter, sz), |t| { ..t, strength: { ..sv, last, unlogged: [] } }), view: 9 }
	}
}

# The lifts list fills the view's height: in both faces at every size its
# room runs down to the `more below` line over the hint row, and when the
# lifts outrun it the rows it shows leave no room for the next one.
expect {
	ok = |measure|
		List.all(
			GateLifts.lifts_models,
			|f| {
				m = f.model
				room = Strength.list_room(m)
				s = Strength.shown_lifts(m, measure)
				hs = List.map((Strength.layout(measure, m.lifts.strength.lifts, m.win.w)).lines, |ls| Strength.row_height(List.len(ls)))
				used = List.fold(List.take_first(List.drop_first(hs, s.off), s.n_shown), 0.0, |a, h| a + h)
				next = (List.get(hs, s.off + s.n_shown)) ?? 0.0
				(Theme.narrow(m.win.w) or (Strength.lift_top + room - (m.win.h - Strength.lift_foot)).abs() < 0.01) and (next == 0.0 or used + next > room)
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# The lifts list's card holds its rows: a list that shows every row ends
# card_pad under its last one, and one that hides rows under it runs to
# the `more below` line and card_pad past it.
expect List.all(
	GateLifts.lifts_models,
	|f| {
		m = f.model
		s = Strength.shown_lifts(m, GateKit.measure)
		lb = Strength.list_box(m, GateKit.measure)
		hidden = Scroll.hidden(s.off, s.n_shown, List.len(m.lifts.strength.lifts))
		last = List.fold(s.rows, Strength.lift_top + Strength.row_h, |a, r| F32.max(a, r.y + Strength.row_height(List.len(r.lines))))
		want = if (hidden.below > 0) s.at.bottom + Strength.hint_h + Theme.card_pad else last + Theme.card_pad
		Strength.bare(m) or (lb.y + lb.h - want).abs() < 0.01
	},
)

# the lifts tab's gate: every athlete who lifts, in kilograms, and in pounds
# with the lifts list and the session card both asked to scroll, each
# clamped to what its size lets it scroll; and every athlete who does not;
# all at every size
expect GateKit.failures(|m| GateKit.judge(Strength.owned(m, GateKit.measure), Strength.marks(m, GateKit.measure)), GateLifts.lifts_models) == []
expect GateKit.failures(|m| GateKit.judge(Strength.owned(m, GateKit.builtin_measure), Strength.marks(m, GateKit.builtin_measure)), GateLifts.lifts_models) == []
# the gate above judges one-day lifts: in every lifting model wider than
# Narrow, whose list shows the column's whole height, scrolled and not,
# some shown row is a lift logged on one day
expect List.all(List.keep_if(GateLifts.lifts_models, |f| !(List.is_empty(f.model.lifts.strength.lifts)) and !(Theme.narrow(f.model.win.w))), |f| List.any((Strength.shown_lifts(f.model, GateKit.measure)).rows, |r| Strength.first_day(r.l)))

# The weeks chart's key: beside its heading, a swatch for each part of a
# week's stack, in the part's role as the stacks draw it and drawn among
# the tab's shapes, before the part's name, in both faces at every size
# the gate judges.
expect List.all(
	List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)) and Strength.charted_col(f.model)),
	|f| List.all(
		[GateKit.measure, GateKit.builtin_measure],
		|face| {
			key = Strength.key_rows(face, f.model.win.w, (Strength.shown_last(f.model)).weeks_top)
			marks = List.map(Strength.marks(f.model, face), |m| m.key)
			texts = List.map(Strength.scene(f.model, face), |p| p.item.text)
			drawn = Strength.shapes(f.model, face, Strength.shown_lifts(f.model, face))
			List.map(key, |k| k.name) == ["with sets", "without"]
				and List.map(key, |k| k.role) == [Strength, Compare]
				and List.all(key, |k| List.contains(marks, "the ${k.name} swatch") and List.contains(texts, k.name))
				and List.all(key, |k| List.all(Marks.swatch_bar(k.swatch, Chart.stressed(Chart.color(k.role), Plain)), |sh| List.contains(drawn, sh)))
		},
	),
)

# The tonnage chart draws from the second finished month: before it, the
# chart's place says so in words and no chart is drawn; from it, the
# chart draws and no words stand in for it.
expect {
	pick = |tag| List.keep_if(GateLifts.lifts_models, |f| Str.contains(f.name, tag) and Strength.charted_col(f.model))
	words = |f| List.any(Strength.scene(f.model, GateKit.measure), |p| Str.starts_with(p.item.text, "no finished month") or Str.starts_with(p.item.text, "one finished month"))
	charted = |f| List.any(Strength.marks(f.model, GateKit.measure), |m| Str.ends_with(m.key, " tonnage point"))
	short = List.concat(pick("in their first month"), pick("with one finished month"))
	full = pick(" lifts at ")
	List.len(short) > 0
		and List.len(full) > 0
		and List.all(short, |f| words(f) and !(charted(f)) and List.len(Strength.charts(f.model, GateKit.measure)) == 3)
		and List.all(full, |f| !(words(f)) and charted(f))
}

# The tonnage chart says what it measures, at every size: under each month
# shown its name, the month in progress "so far", centred on the month's
# point, and a row below how many of its sessions have their sets logged;
# each plotted month's tonnage at its point, inside its month's slot; the
# key's words for the dot and the ring; and no line of months detached
# under the chart. It shows four months, two on a tight window, whose
# column holds no more side by side. The weeks chart's count axis names
# each of its ticks.
expect {
	m = |mo, kg, cv, tt, pt| { month: mo, kg, covered: cv, total: tt, partial: pt }
	tonnage = [m("2026-08", 14100.0, 3, 7, Bool.False), m("2026-09", 18000.0, 5, 9, Bool.False), m("2026-10", 20300.0, 6, 10, Bool.False), m("2026-11", 18200.0, 5, 9, Bool.False), m("2026-12", 2800.0, 1, 3, Bool.True)]
	List.all(
		List.keep_if(GateKit.sizes, |sz| !(Theme.narrow(sz.w))),
		|sz| {
			model = { ..GateKit.with_lifts(GateKit.athlete_model(GateKit.first_athlete, sz), |t| { ..t, strength: { ..GateLifts.strength_of(Metric), tonnage } }), view: 9 }
			placed = Strength.scene(model, GateKit.measure)
			texts = List.map(placed, |p| p.item.text)
			at = |t| List.keep_if(placed, |p| p.item.text == t)
			centre = |p| p.box.x + p.box.w / 2.0
			weeks_top = Strength.chart_top(model.win.w, (Strength.shown_last(model)).weeks_top)
			g = Strength.ton_geom(GateKit.measure, model, weeks_top)
			slot = g.box.w / U64.to_f32(List.len(g.slots))
			bottom = g.box.y + g.box.h
			month_ok = |s, i| {
				x = Strength.slot_x(g, i)
				names = at(Strength.month_label(s))
				cover = at(Strength.coverage_label(s))
				value = at(Strength.ton_label(Metric, s.kg))
				List.any(names, |p| (centre(p) - x).abs() < 0.5 and p.box.y >= bottom)
					and List.any(cover, |p| (centre(p) - x).abs() < 0.5 and List.any(names, |n| p.box.y >= n.box.y + n.box.h))
					and List.any(value, |p| (centre(p) - x).abs() < slot / 2.0 and p.box.y + p.box.h <= bottom)
			}
			wa = Strength.weeks_axis(GateKit.measure, model, weeks_top)
			List.len(g.slots) >= (if (Strength.tight(sz.w)) 2 else 4)
				and List.all(List.map_with_index(g.slots, |s, i| { s, i }), |e| month_ok(e.s, e.i))
				and List.contains(texts, "Dec so far")
				and List.contains(texts, "5/9 logged")
				and List.contains(texts, "half or more logged")
				and List.contains(texts, "under half, or so far")
				and !(List.any(texts, |t| Str.contains(t, "18.2 t,")))
				and List.map(wa.ticks, |t| t.label) == ["0", "1", "2", "3", "4"]
				and List.all(wa.ticks, |t| List.contains(texts, t.label))
		},
	)
}

# the tonnage key's swatches are the chart's own marks: a dot as a whole
# month wears and a ring as a part month wears, each before its words
expect {
	model = { ..GateKit.with_lifts(GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), |t| { ..t, strength: GateLifts.strength_of(Metric) }), view: 9 }
	g = Strength.ton_geom(GateKit.measure, model, (Strength.shown_last(model)).weeks_top)
	key = Strength.ton_key(GateKit.measure, g.box)
	series = Strength.charts(model, GateKit.measure)
	pts = |w| List.keep_oks(key, |k| if (k.whole == w) Ok(k.at) else Err(Other))
	List.len(key) == 2
		and List.contains(series, Dots({ pts: pts(Bool.True), size: Changed, role: Strength }))
		and List.contains(series, Hollow({ pts: pts(Bool.False), role: Compare }))
		and List.all(key, |k| k.at.x < k.text_x)
}

# No lift name is ever cut. In both faces at every size, every shown row's
# lines rejoin into its name word for word, every line fits the name
# column, and the column is the longest name's width up to its cap. Rows
# stack by their own heights, a name on two lines growing its row by one
# line pitch, and some fixture wraps a name in each face.
expect {
	whole = |face|
		List.all(
			GateLifts.lifts_models,
			|f| {
				s = Strength.shown_lifts(f.model, face)
				lifts = f.model.lifts.strength.lifts
				w = Strength.name_w(face, lifts, f.model.win.w)
				longest = List.fold(lifts, 0.0, |a, l| F32.max(a, face(l.exercise, Strength.name_size, Data)))
				stacked = List.map2(List.drop_last(s.rows, 1), List.drop_first(s.rows, 1), |a, b| (b.y - a.y - Strength.row_height(List.len(a.lines))).abs() < 0.01)
				(w - F32.min(longest, Strength.name_cap_at(f.model.win.w))).abs() < 0.01
					and List.all(stacked, |ok| ok)
					and List.all(
						s.rows,
						|r| Str.join_with(r.lines, " ") == Str.join_with(List.keep_if(Str.split_on(r.l.exercise, " "), |x| x != ""), " ")
							and List.all(r.lines, |l| face(l, Strength.name_size, Data) <= w + 0.01),
					)
			},
		)
	wraps = |face| List.any(GateLifts.lifts_models, |f| List.any((Strength.shown_lifts(f.model, face)).rows, |r| List.len(r.lines) > 1))
	whole(GateKit.measure) and whole(GateKit.builtin_measure) and wraps(GateKit.measure) and wraps(GateKit.builtin_measure)
}

# the frame's one-pass layout wraps each shown name exactly as wrapping it
# alone in the shared column does, in both faces
expect List.all([GateKit.measure, GateKit.builtin_measure], |face| List.all(GateLifts.lifts_models, |f| List.all((Strength.shown_lifts(f.model, face)).rows, |r| r.lines == Strength.name_lines(face, r.l.exercise, Strength.name_w(face, f.model.lifts.strength.lifts, f.model.win.w)))))

# the default window at the default scale lays out at the minimum size,
# and its session card shows every exercise of a five- or six-exercise
# session unscrolled; seven scroll there, the hint under them counting the
# rest, and a full-scale window shows all twelve of a twelve-exercise one
expect {
	full = { w: I32.to_f32(Theme.win_w), h: I32.to_f32(Theme.win_h) }
	five = Strength.shown_last(GateLifts.session_model(5, GateKit.default_size))
	six = Strength.shown_last(GateLifts.session_model(6, GateKit.default_size))
	seven = Strength.shown_last(GateLifts.session_model(7, GateKit.default_size))
	roomy = Strength.shown_last(GateLifts.session_model(12, full))
	List.len(five.rows) == 5
		and List.len(six.rows) == 6
		and List.len(seven.rows) < 7
		and seven.hint == "${U64.to_str(7 - List.len(seven.rows))} more below"
		and List.len(roomy.rows) == 12
}

# at the default window a scrolled session card starts at its offset, at
# the card's top, and its hint counts what it cut on both sides; the rows
# it shows and the hint line under them stay card_gap above the weeks
# heading
expect {
	long = GateLifts.session_model(20, GateKit.default_size)
	lines = Strength.last_lines(long)
	at4 = Strength.shown_last({ ..long, lifts: { ..long.lifts, last_off: 4 } })
	card = Strength.last_card(long.win.h, at4.total, Bool.False)
	first = (List.first(at4.rows)).ok_or({ s: "", y: 0.0 })
	at4.off == 4
		and first.s == (List.get(lines, 4)).ok_or("absent")
		and first.y == at4.at.top
		and at4.n_shown + 4 < at4.total
		and at4.hint == "4 more above, ${U64.to_str(at4.total - 4 - at4.n_shown)} more below"
		and card.top + U64.to_f32(at4.n_shown) * card.pitch + Strength.hint_h + Strength.card_gap <= at4.weeks_top
}

# an offset past the card's end clamps to its last offset, which cuts
# nothing below
expect {
	long = GateLifts.session_model(20, GateKit.default_size)
	last = Strength.last_last(long)
	at99 = Strength.shown_last({ ..long, lifts: { ..long.lifts, last_off: 99 } })
	last > 0
		and at99.off == last
		and at99.hint == "${U64.to_str(last)} more above"
}

# A short lifts list gives the session's card the left column's free
# height: with three lifts at the default window the session's card stands
# card_gap under the list's card, in its column, down to the column's
# foot, every line shown and none to scroll, and the weeks card heads the
# right column. A list too long to show whole keeps the session's card at
# the right column's head.
expect {
	three = List.keep_if(GateLifts.lifts_models, |f| Str.ends_with(f.name, " lifts with three lifts at ${GateKit.size_name(GateKit.default_size)}"))
	long = List.keep_if(GateLifts.lifts_models, |f| Str.ends_with(f.name, " lifts at ${GateKit.size_name(GateKit.default_size)}") and !(Str.contains(f.name, "three")))
	!(List.is_empty(three)) and !(List.is_empty(long))
		and List.all(
			three,
			|f| {
				lb = Strength.list_box(f.model, GateKit.measure)
				sb = Strength.session_box(f.model)
				sl = Strength.shown_last(f.model)
				(Strength.session_place(f.model)).left
					and sb.x == lb.x and sb.w == lb.w
					and (sb.y - (lb.y + lb.h + Theme.card_gap)).abs() < 0.01
					and (sb.y + sb.h - Strength.cards_foot(f.model.win.h)).abs() < 0.01
					and sl.n_shown == sl.total and Strength.last_last(f.model) == 0
					and sl.weeks_top == Strength.lift_top
			},
		)
		and List.all(long, |f| !((Strength.session_place(f.model)).left) and (Strength.session_box(f.model)).y == Theme.body_top)
}

# a wheel over a session card that scrolls moves the card; over a card
# with nothing to scroll, over the weeks and tonnage charts below the card,
# and over the lifts list it moves the lifts list
expect {
	long = GateLifts.session_model(20, GateKit.default_size)
	short = GateLifts.session_model(4, GateKit.default_size)
	sl = Strength.shown_last(long)
	rx = Strength.right_x(long.win.w)
	ton = Strength.ton_span(Strength.tight(long.win.w), long.win.h, sl.weeks_top)
	card_y = sl.at.top + 5.0
	Strength.wheels_card(long, rx + 10.0, card_y)
		and !(Strength.wheels_card(short, rx + 10.0, card_y))
		and !(Strength.wheels_card(long, rx + 10.0, Strength.bars_top(sl.weeks_top) + 10.0))
		and !(Strength.wheels_card(long, rx + 10.0, ton.top + 5.0))
		and !(Strength.wheels_card(long, 50.0, card_y))
}

# a Narrow view (Theme.width) stands the lifts' card over the latest
# session's, both across the content, and draws neither chart; a wider one
# draws both charts beside them
expect {
	lifting = List.keep_if(GateLifts.lifts_models, |f| !(Strength.bare(f.model)))
	slim = List.keep_if(lifting, |f| Theme.narrow(f.model.win.w))
	keys = |f| List.map(Strength.boxes(f.model), |b| b.key)
	!(List.is_empty(slim))
		and List.all(slim, |f| keys(f) == ["the lifts card", "the last session card"] and (Strength.list_box(f.model, GateKit.measure)).w > Theme.right_edge(f.model.win.w) - Theme.edge_l - 0.01 and (Strength.session_place(f.model)).left)
		and List.all(List.keep_if(lifting, |f| !(Theme.narrow(f.model.win.w))), |f| keys(f) == ["the lifts card", "the last session card", "the sessions a week card", "the tonnage card"])
}

# A lift row's second line is never cut where the list is a column of its
# own: the longest each kind of it can be (a falling line in pounds from a
# 500 lb start with an estimate from 12 reps in it, a stale lift's date, an
# unclear line, a sparse half, too few days or weeks, and the longest reason
# for no e1RM) fits between the weights' left and the scrollbar, in both
# faces, at every size wider than Narrow, whose list spans the view and
# cuts its lines where they reach the scrollbar
expect {
	worst = { kg_per_week: -1.4, lo_kg_per_week: -1.8, hi_kg_per_week: -1.0, start_kg: 226.796, end_kg: 210.0, direction: Falling, days: 12, approx_days: 2, from: "2026-08-20", to: "2026-11-09", span_days: 83 }
	texts = [
		StrengthTrend.line_text(Imperial, worst),
		StrengthTrend.line_text(Metric, { ..worst, direction: Unclear }),
		StrengthTrend.short_text(Stale({ last: "2026-12-31" })),
		StrengthTrend.short_text(Uneven({ days: 12, span_days: 83 })),
		StrengthTrend.short_text(TooFewDays({ days: 3, span_days: 83 })),
		StrengthTrend.short_text(TooShort({ days: 12, span_days: 55 })),
		Strength.e1rm_text(Imperial, OverCeiling),
		Strength.e1rm_text(Imperial, Unread),
	]
	fits = |measure|
		List.all(
			GateLifts.lifts_models,
			|f| {
				m = f.model
				if Strength.bare(m) or Theme.narrow(m.win.w) or List.is_empty(m.lifts.strength.lifts) {
					Bool.True
				} else {
					s = Strength.shown_lifts(m, measure)
					room = s.at.x - 4.0 - (Strength.values_x - Strength.left_shift(m.win.w))
					List.all(texts, |t| measure(t, Strength.e1rm_size, Data) <= room)
				}
			},
		)
	fits(GateKit.measure) and fits(GateKit.builtin_measure)
}
