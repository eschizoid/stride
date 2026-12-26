import core.RepMax
import core.StrengthTrend
import rr.Color
import Db
import Labels
import LiftList
import LiftPage
import Marks
import Scene
import Theme
import Ui

LiftFacts :: [].{
	# The open lift's numbers, in their card at the page's right: its name,
	# then a fact a line, a label at the left in the faint ink and its value
	# at the right: its sets the last time, its heaviest weight a day first
	# and latest and the change between them, its estimated one-rep max and
	# that estimate's trend over twelve weeks, the days it was logged on,
	# and its next day in the plan. Every number a lift cannot have yet
	# stands as the reason in its place (ADR 0009, ADR 0026): one day so
	# far, a lift logged without a weight, sets past the rep ceiling, holds
	# only, too few days for a trend.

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

	Fact : { label : Str, value : Str, tone : Tone }

	# the change between a lift's first and latest heaviest weights, by the
	# 2% rule its direction mark reads (LiftPage.weights_direction)
	change : [Metric, Imperial], Str, List(Db.LiftPt) -> Fact
	change = |units, today, pts| {
		first = (List.first(pts)) ?? { day: "", kg: 0.0 }
		latest = (List.last(pts)) ?? first
		label = "since ${LiftPage.dated(today, first.day)}"
		match LiftPage.weights_direction(pts) {
			Up => { label, value: "up ${LiftPage.mass(units, latest.kg - first.kg)}", tone: Gain }
			Down => { label, value: "down ${LiftPage.mass(units, first.kg - latest.kg)}", tone: Drop }
			Flat => { label, value: "about the same", tone: Reason }
		}
	}

	# A lift whose sets were stored before stride kept whether a set was
	# done per side cannot be read for a one-rep max: a per-side set's reps
	# count both sides. Every sync settles through the analyze that reads the
	# sets again with their sides (Analyze.settle!), so an athlete connected
	# to Strava presses U, the window's own sync; one without a connection,
	# whose U cannot sync, runs the analyze in a terminal. R then reloads the
	# view, since a sync that brought nothing new reloads none.
	unread_text : Bool -> Str
	unread_text = |connected| if (connected) "none yet: press U to update, then R" else "none yet: run stride analyze in a terminal, then press R"

	# a lift's estimated one-rep max, or why it has none
	e1rm_fact : [Metric, Imperial], Bool, Db.Lift -> Fact
	e1rm_fact = |units, connected, l| {
		label = "one-rep max, est."
		if List.is_empty(l.points) {
			{ label, value: "none: no weight logged", tone: Reason }
		} else {
			match l.e1rm {
				Est(x) => { label, value: "${if (x.approx) "~" else ""}${LiftPage.mass(units, x.kg)}", tone: Plain }
				OverCeiling => { label, value: "none: every set over ${I64.to_str(RepMax.max_reps)} reps", tone: Reason }
				HoldsOnly => { label, value: "none: holds only", tone: Reason }
				Unread => { label, value: unread_text(connected), tone: Reason }
			}
		}
	}

	# the trend of a lift's daily estimates over the twelve weeks to today
	# (core.StrengthTrend), or why it has none. The days a missing trend
	# counts are those of the twelve weeks it reads, said as such, since
	# the lift may have been logged on more days before them.
	trend_fact : [Metric, Imperial], Str, Db.Lift -> Fact
	trend_fact = |units, today, l| {
		label = "12-week trend"
		window = "in the last ${I64.to_str(StrengthTrend.window_days // 7)} wks"
		# the days a trend reads are those that give a one-rep max, said so,
		# since a set past the rep ceiling logs a day that gives none
		need = "needs ${U64.to_str(StrengthTrend.least_days)} over ${I64.to_str(StrengthTrend.least_span_days // 7)} wks"
		if List.is_empty(l.points) {
			{ label, value: "none: no weight logged", tone: Reason }
		} else {
			match l.trend {
				Fit(s) =>
					match s.direction {
						Rising => { label, value: "${StrengthTrend.ends_text(units, s)}, rising", tone: Gain }
						Falling => { label, value: "${StrengthTrend.ends_text(units, s)}, falling", tone: Drop }
						Flat => { label, value: "${StrengthTrend.ends_text(units, s)}, flat", tone: Plain }
						Unclear => { label, value: "no clear change", tone: Reason }
					}
				NoEstimate => { label, value: "none: no one-rep max to read", tone: Reason }
				Stale(x) => { label, value: "none since ${LiftPage.dated(today, x.last)}, over ${I64.to_str(StrengthTrend.stale_days // 7)} wks ago", tone: Reason }
				TooFewDays(x) => { label, value: if (x.days == 0) "e1RM on no day ${window}, ${need}" else if (x.days == 1) "e1RM on 1 day ${window}, ${need}" else "e1RM on ${U64.to_str(x.days)} days ${window}, ${need}", tone: Reason }
				TooShort(x) => { label, value: "e1RM on ${StrengthTrend.basis_text(x.days, x.span_days)}, ${need}", tone: Reason }
				Uneven(x) => { label, value: "e1RM on ${StrengthTrend.basis_text(x.days, x.span_days)}, too few in one half", tone: Reason }
			}
		}
	}

	# what a lift with no weight shows in its weights' place: the most reps
	# in one set a day, or the longest hold, first and latest
	body_fact : Db.Body -> List(Fact)
	body_fact = |b| {
		ends = |pts, unit| {
			first = (List.first(pts)) ?? { day: "", n: 0 }
			latest = (List.last(pts)) ?? first
			if (List.len(pts) <= 1) "${I64.to_str(latest.n)}${unit}, one day so far" else "${I64.to_str(first.n)}${unit} to ${I64.to_str(latest.n)}${unit}"
		}
		match b {
			Reps(pts) => [{ label: "most reps in a set", value: ends(pts, ""), tone: Plain }]
			Holds(pts) => [{ label: "longest hold", value: ends(pts, " s"), tone: Plain }]
			NoBody => []
		}
	}

	# the lift's next day in the plan (LiftPage.next_in_plan), worded as what
	# is known: the next day whose detail mentions it, which a detail about
	# an unlogged lift of the same words can do too, or the next lifting
	# day, which may hold it under other words
	plan_facts : Db.StrengthView, Str -> List(Fact)
	plan_facts = |sv, exercise|
		match LiftPage.next_in_plan(sv.plan, List.map(sv.lifts, |x| x.exercise), exercise) {
			Names(d) => [{ label: "next day that mentions it", value: LiftPage.week_day(sv.today, d), tone: Plain }]
			Lifting(d) => [{ label: "next lifting day", value: LiftPage.week_day(sv.today, d), tone: Plain }]
			NoneOpen => [{ label: "next in your plan", value: "no lifting day planned", tone: Reason }]
		}

	# Every fact the card states for a lift, in the order it states them.
	facts : Db.StrengthView, Bool, Db.Lift -> List(Fact)
	facts = |sv, connected, l| {
		units = sv.mass
		n = List.len(l.points)
		last = { label: "last time, ${LiftPage.dated(sv.today, l.last_day)}", value: LiftList.sets_text(units, l.last_sets), tone: Plain }
		weights =
			if (n == 0) List.prepend(body_fact(l.body), { label: "heaviest a day", value: "no weight logged", tone: Reason })
			else if (n == 1) [{ label: "heaviest a day", value: "${LiftPage.mass(units, ((List.first(l.points)) ?? { day: "", kg: 0.0 }).kg)}, one day so far", tone: Plain }]
			else [{ label: "heaviest a day", value: weights_text(units, l.points), tone: Plain }, change(units, sv.today, l.points)]
		days = { label: "days logged", value: U64.to_str(l.days), tone: Plain }
		List.join([[last], weights, [e1rm_fact(units, connected, l), trend_fact(units, sv.today, l), days], plan_facts(sv, l.exercise)])
	}

	# a lift's first and latest heaviest weights, "8 kg to 18 kg"
	weights_text : [Metric, Imperial], List(Db.LiftPt) -> Str
	weights_text = |units, pts|
		match (List.first(pts), List.last(pts)) {
			(Ok(a), Ok(b)) => "${LiftPage.mass(units, a.kg)} to ${LiftPage.mass(units, b.kg)}"
			_ => ""
		}

	# ── on screen ──────────────────────────────────────────────────────────
	fact_size : F32
	fact_size = 12

	fact_pitch : F32
	fact_pitch = 17

	# the room between a label and its value on one line
	fact_gap : F32
	fact_gap = 12

	# A line the card writes: its text, where it starts or ends, its size,
	# face and colour.
	Line : { text : Str, x : F32, y : F32, align : [Left, Right], size : F32, face : Scene.Face, color : Color.Rgba }

	# The card's lines, top down, as many as its room holds: the lift's name
	# in the prose face at the lead's size, on two lines at most, then each
	# fact (listed).
	lines : Ui.Model, Scene.Measure -> List(Line)
	lines = |model, measure| {
		room = Marks.room((LiftPage.page(model)).facts)
		match LiftPage.open_lift(model) {
			Err(_) => {
				said = LiftPage.wrap(measure, empty_text, fact_size, Data, room.w)
				List.map_with_index(said, |t, i| { text: t, x: room.x, y: room.y + U64.to_f32(i) * fact_pitch, align: Left, size: fact_size, face: Data, color: Theme.ink_muted })
			}
			Ok(l) => {
				title = title_lines(model, measure, l, room)
				top = room.y + U64.to_f32(List.len(title)) * (Theme.lead_size(model.win.w) + 4.0) + 10.0
				List.concat(title, (listed(measure, facts(model.lifts.strength, model.settings.stored.connected, l), room, top, room.y + room.h)).out)
			}
		}
	}

	# the lift's name in the prose face at the lead's size, on two lines at
	# most, from the room's top
	title_lines : Ui.Model, Scene.Measure, Db.Lift, Labels.Rect -> List(Line)
	title_lines = |model, measure, l, room| {
		lead = Theme.lead_size(model.win.w)
		List.map_with_index(LiftPage.wrap_most(measure, LiftPage.shown(l.exercise), lead, Prose, room.w, 2), |t, i| { text: t, x: room.x, y: room.y + U64.to_f32(i) * (lead + 4.0), align: Left, size: lead, face: Prose, color: Theme.ink })
	}

	# Each fact from `top`, its value beside its label when both fit the
	# width and else on the lines under it, right-aligned, and where the
	# next line would start. When the room down to `foot` holds every fact
	# they all stand; when it does not, the facts that fit stand with a last
	# line under them counting the rest (more_text), so no fact leaves the
	# card unsaid.
	listed : Scene.Measure, List(Fact), Labels.Rect, F32, F32 -> { out : List(Line), y : F32 }
	listed = |measure, fs, room, top, foot| {
		all = laid_out(measure, fs, room, top, foot)
		if all.n == List.len(fs) {
			{ out: all.out, y: all.y }
		} else {
			some = laid_out(measure, fs, room, top, foot - fact_pitch)
			more = { text: more_line(measure, List.len(fs) - some.n, room.w), x: room.x, y: some.y, align: Left, size: fact_size, face: Data, color: Theme.ink_faint }
			{ out: List.append(some.out, more), y: some.y + fact_pitch }
		}
	}

	# the last line of a card that cannot hold every fact
	more_text : U64 -> Str
	more_text = |n| if (n == 1) "1 more fact needs a taller window" else "${U64.to_str(n)} more facts need a taller window"

	# the last line in a room's width: more_text where it fits, else shorter
	# words that say the same, so the line is never cut
	more_line : Scene.Measure, U64, F32 -> Str
	more_line = |measure, n, w| (List.find_first(more_says(n), |t| measure(t, fact_size, Data) <= w)) ?? "+${U64.to_str(n)}"

	# the words the last line may take, longest first, each counting the rest
	more_says : U64 -> List(Str)
	more_says = |n| [more_text(n), "${U64.to_str(n)} more ${if (n == 1) "needs" else "need"} a taller window", "${U64.to_str(n)} more: window too short", "+${U64.to_str(n)} more", "+${U64.to_str(n)}"]

	# the facts from the first laid out down from `top`, as many as end
	# above `foot`: their lines, how many stand, and where the next starts
	laid_out : Scene.Measure, List(Fact), Labels.Rect, F32, F32 -> { out : List(Line), n : U64, y : F32 }
	laid_out = |measure, fs, room, top, foot| {
		right = room.x + room.w
		r = (
			List.fold(
				fs,
				{ y: top, out: [], n: 0, full: Bool.False },
				|acc, f| {
					if acc.full {
						acc
					} else {
						lw = if (f.label == "") 0.0 else measure(f.label, fact_size, Data)
						vw = measure(f.value, fact_size, Data)
						beside = lw + fact_gap + vw <= room.w
						values = if (beside) [f.value] else LiftPage.wrap(measure, f.value, fact_size, Data, room.w)
						rows = if (beside or f.label == "") List.len(values) else List.len(values) + 1
						h = U64.to_f32(rows) * fact_pitch
						if acc.y + h - (fact_pitch - fact_size) > foot {
							{ ..acc, full: Bool.True }
						} else {
							label = if (f.label == "") [] else [{ text: f.label, x: room.x, y: acc.y, align: Left, size: fact_size, face: Data, color: Theme.ink_faint }]
							first_v = if (beside or f.label == "") acc.y else acc.y + fact_pitch
							vals = List.map_with_index(values, |t, i| { text: t, x: right, y: first_v + U64.to_f32(i) * fact_pitch, align: Right, size: fact_size, face: Data, color: tone_c(f.tone) })
							{ y: acc.y + h, out: List.join([acc.out, label, vals]), n: acc.n + 1, full: Bool.False }
						}
					}
				},
			)
		)
		{ out: r.out, n: r.n, y: r.y }
	}

	# the card's words while no lift is logged: what stands here, why it is
	# empty and what fills it
	empty_text : Str
	empty_text = "a lift's numbers stand here: none of your strength sessions has its sets logged yet - sets pasted into a session's description on Strava, or stride strength import, fill them; then press R"

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		region = (LiftPage.page(model)).facts
		List.map(lines(model, measure), |ln| Scene.fixed(measure, { text: ln.text, size: ln.size, color: ln.color, face: ln.face, prep: Fresh }, { x: ln.x, y: ln.y, align: if (ln.align == Right) Right else Left }, region))
	}
}

# a lift's change reads up in teal and down in pink by the 2% rule, and
# about the same within it; a first day in an earlier year carries its year
expect {
	p = |d, kg| { day: d, kg }
	LiftFacts.change(Metric, "2026-12-25", [p("2026-08-08", 8.0), p("2026-12-24", 18.0)]) == { label: "since 8 Aug", value: "up 10 kg", tone: Gain }
		and LiftFacts.change(Metric, "2026-12-25", [p("2026-08-08", 20.0), p("2026-12-24", 17.5)]) == { label: "since 8 Aug", value: "down 2.5 kg", tone: Drop }
		and (LiftFacts.change(Metric, "2026-12-25", [p("2026-08-08", 20.0), p("2026-12-24", 20.2)])).value == "about the same"
		and (LiftFacts.change(Metric, "2026-12-25", [p("2025-05-30", 20.0), p("2026-12-24", 30.0)])).label == "since 30 May 2025"
		and (LiftFacts.change(Metric, "2026-12-23", [p("2025-12-31", 60.0), p("2026-12-23", 60.0)])).label == "since 31 Dec 2025"
}

# every number a lift cannot have says why in its place: a lift with no
# weight, one day so far, every set past the ceiling, holds only, a
# trend's missing days in its twelve weeks, a stale one, and no lifting
# day in the plan; a next lifting day whose detail does not name the lift
# is said as that, and claims nothing more
expect {
	l = { exercise: "Glute Bridge", points: [], e1rm: HoldsOnly, trend: NoEstimate, days: 2, last_day: "2026-12-24", last_sets: [{ exercise: "Glute Bridge", sets: 3, reps: 12, kg: 0.0, hold_s: 0, per_side: Bool.False }], body: Reps([{ day: "2026-12-10", n: 12 }, { day: "2026-12-24", n: 15 }]) }
	values = |fs| List.map(fs, |f| "${f.label}: ${f.value}")
	one = { ..l, exercise: "Goblet Squat", points: [{ day: "2026-12-24", kg: 18.0 }], e1rm: Est({ kg: 24.0, reps: 10, approx: Bool.False }), trend: TooFewDays({ days: 1, span_days: 0 }), days: 1, body: NoBody }
	sv = |plan, lifts| { ..Db.empty_strength_view, plan, lifts, today: "2026-12-25" }
	values(LiftFacts.facts(sv([], [l]), Bool.True, l)) == ["last time, 24 Dec: 3x12", "heaviest a day: no weight logged", "most reps in a set: 12 to 15", "one-rep max, est.: none: no weight logged", "12-week trend: none: no weight logged", "days logged: 2", "next in your plan: no lifting day planned"]
		and values(LiftFacts.facts(sv([{ day: "2026-12-27", detail: "goblet squat" }], [one]), Bool.True, one)) == ["last time, 24 Dec: 3x12", "heaviest a day: 18 kg, one day so far", "one-rep max, est.: 24 kg", "12-week trend: e1RM on 1 day in the last 12 wks, needs 4 over 8 wks", "days logged: 1", "next day that mentions it: Sun 27 Dec"]
		and (LiftFacts.e1rm_fact(Metric, Bool.True, { ..one, e1rm: OverCeiling })).value == "none: every set over 12 reps"
		and (LiftFacts.e1rm_fact(Metric, Bool.True, { ..one, e1rm: HoldsOnly })).value == "none: holds only"
		and (LiftFacts.trend_fact(Metric, "2026-12-25", { ..one, trend: Stale({ last: "2026-08-02" }) })).value == "none since 2 Aug, over 4 wks ago"
		and (LiftFacts.trend_fact(Metric, "2026-12-25", { ..one, trend: Uneven({ days: 6, span_days: 70 }) })).value == "e1RM on 6 days over 10 wks, too few in one half"
		and (LiftFacts.trend_fact(Metric, "2026-12-25", { ..one, days: 20, trend: TooFewDays({ days: 1, span_days: 0 }) })).value == "e1RM on 1 day in the last 12 wks, needs 4 over 8 wks"
		and values(LiftFacts.plan_facts(sv([{ day: "2026-12-26", detail: "upper body" }], [one]), "Goblet Squat")) == ["next lifting day: Sat 26 Dec"]
		and values(LiftFacts.plan_facts(sv([{ day: "2026-12-26", detail: "" }], [one]), "Goblet Squat")) == ["next lifting day: Sat 26 Dec"]
}

# weights logged in pounds read in pounds at the precision they were
# entered at, the same days `stride strength` prints "30 lb", "35 lb" and
# "12.5 lb" for, and a kilogram lifter on 5 and 10 kg reads kilograms
expect LiftFacts.weights_text(Imperial, [{ day: "a", kg: 13.6077711 }, { day: "b", kg: 15.8757329 }]) == "30 lb to 35 lb"
	and LiftFacts.weights_text(Imperial, [{ day: "a", kg: 5.669904625 }, { day: "b", kg: 5.669904625 }]) == "12.5 lb to 12.5 lb"
	and LiftFacts.weights_text(Metric, [{ day: "a", kg: 5.0 }, { day: "b", kg: 10.0 }]) == "5 kg to 10 kg"

# the last line of a card too short for every fact keeps its words whole
# in a narrow card, in shorter ones, never cut with three dots
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 7.0
	LiftFacts.more_line(m, 2, 400.0) == "2 more facts need a taller window"
		and LiftFacts.more_line(m, 2, 200.0) == "2 more need a taller window"
		and LiftFacts.more_line(m, 2, 170.0) == "2 more: window too short"
		and LiftFacts.more_line(m, 2, 60.0) == "+2 more"
		and !(Str.contains(LiftFacts.more_line(m, 2, 20.0), "..."))
}

# a lift whose sets were stored before stride kept their sides says what
# the athlete does to read it: press U, the window's sync, when connected to
# Strava, and run the analyze in a terminal when not
expect {
	l = { exercise: "Goblet Squat", points: [{ day: "2026-12-24", kg: 24.0 }], e1rm: Unread, trend: NoEstimate, days: 1, last_day: "2026-12-24", last_sets: [], body: NoBody }
	(LiftFacts.e1rm_fact(Metric, Bool.True, l)).value == "none yet: press U to update, then R"
		and (LiftFacts.e1rm_fact(Metric, Bool.False, l)).value == "none yet: run stride analyze in a terminal, then press R"
}
