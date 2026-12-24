import rr.Devices
import Board
import Career
import Curve
import Gate
import Health
import Map
import Notch
import Plan
import Scene
import Scroll
import Settings
import Strength
import Theme
import Ui
import Weeks

UpdateLists :: [].{

	# The week a directive's day picks on the weeks tab: of the Monday weeks
	# the shown mode draws, oldest first, the latest that starts on or before
	# the day. The series has already admitted the day (Board.cursor_at), so
	# it is a measured day and falls no later than the running week; a day
	# before the first drawn week picks none, and says where they start.
	week_for_day : List(Str), Str -> Try(Str, Str)
	week_for_day = |wks, day|
		match List.last(List.keep_if(wks, |w| !(Board.earlier(day, w)))) {
			Ok(w) => Ok(w)
			Err(_) =>
				match List.first(wks) {
					Ok(first) => Err("before the weeks the weeks tab draws, which start ${first}")
					Err(_) => Err("the weeks tab draws no weeks")
				}
		}

	week_refusal : Str, Str -> Str
	week_refusal = |day, why| if (why == "") "" else "cursor_day ${day} picks no week: ${why}"

	# The list a wheel at `at` scrolls on the view the athlete sees, as
	# Notch.rows names it: the view, and which of its lists. The lifts view
	# has its list and the session card (Strength.wheels_card), the health
	# view and the settings view a list per panel, a map mode the list of
	# places while it is open and the wheel is over it; every other view one.
	list_key : Ui.Model, Scene.Measure, { x : F32, y : F32 } -> U64
	list_key = |model, measure, at| {
		sub =
			if model.view == 9 {
				if (Strength.wheels_card(model, at.x, at.y)) 1 else 0
			} else if model.view == Health.view {
				Health.list_under(model, at.x, at.y)
			} else if model.view == Settings.view {
				Settings.list_under(model, measure, at.x, at.y)
			} else if Map.list_open(model) {
				match Map.list_box(model, measure) {
					Ok(b) => if (at.x >= b.x and at.x <= b.x + b.w and at.y >= b.y and at.y <= b.y + b.h) 1 else 0
					Err(_) => 0
				}
			} else {
				0
			}
		U8.to_u64(model.view) * 8 + sub
	}

	# The rows a frame's wheel moves the list under the pointer by, positive
	# toward the user (down), and the fraction of a notch it leaves waiting
	# on that list (Notch.rows); a left press drops what was waiting. Any
	# list a view adds reads its rows here too.
	wheel_rows : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 } } -> { rows : I64, list_wheel2 : Notch.Rest }
	wheel_rows = |{ model, d, win, m0 }| {
		y = (d.mouse.wheel_delta()).y
		key = if (y == 0.0) model.list_wheel.key else list_key({ ..model, win }, Scene.measure_of(model), m0)
		r = Notch.rows(model.list_wheel, key, y, d.mouse.is_button_pressed(Left))
		{ rows: r.rows, list_wheel2: r.rest }
	}

	# The lists the wheel and the arrows scroll (the lifts and a session
	# card, the plan's week ladder, the health lists), and the week a click
	# picks on the weeks tab; `wheel_by` is the frame's wheel rows
	# (wheel_rows).
	scroll_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, wheel_by : I64 } -> { lifts_off2 : U64, last_off2 : U64, bests_off2 : U64, week_off2 : F32, health_off2 : { thr : U64, easy : U64 }, week_cursor2 : Str }
	scroll_step = |{ model, d, win, m0, wheel_by }| {
		# a wheel notch or an up/down arrow scrolls the lifts list one row and
		# the plan's week ladder one lift row's height of pixels, or to the next
		# row's top for a key, each clamped to the list's ends (Scroll). On the
		# lifts view a wheel over a session card that has lines to scroll moves
		# the card instead (Strength.wheels_card); anywhere else it moves the
		# list. A resize or reload that shortens a list pulls its offset back in:
		# the ladder's here every frame; the lifts list's and the session card's
		# where they draw (Strength.shown_lifts, Strength.shown_last) and here
		# before a scroll steps from them. Their ends cost a measure of every
		# lift's name, so they are read on a frame that scrolls the lifts view
		# and on no other
		scroll_by = if (wheel_by != 0) wheel_by else if (d.is_key_pressed(KeyDown)) 1 else if (d.is_key_pressed(KeyUp)) (-1) else 0
		on_card = model.view == 9 and wheel_by != 0 and Strength.wheels_card({ ..model, win }, m0.x, m0.y)
		lifts_ends = if (model.view == 9 and scroll_by != 0) Strength.ends(model) else { lifts: model.lifts.off, card: model.lifts.last_off }
		lad = Plan.ladder(model)
		lifts_off1 = model.lifts.off.min(lifts_ends.lifts)
		last_off1 = model.lifts.last_off.min(lifts_ends.card)
		lifts_off2 = if (model.view == 9 and scroll_by != 0 and !on_card) Scroll.step(lifts_off1, scroll_by, lifts_ends.lifts) else lifts_off1
		last_off2 = if (on_card) Scroll.step(last_off1, wheel_by, lifts_ends.card) else last_off1
		week_off2 = if (model.view == 4 and scroll_by != 0) Scroll.px_step(model.plan.week_off, { notches: wheel_by, rows: if (wheel_by != 0) 0 else scroll_by }, lad.heights, lad.room) else Scroll.px_clamp(model.plan.week_off, Scroll.px_last(lad.heights, lad.room))
		# on the power view a wheel over the bests card moves its rows while
		# they outrun it (Curve.wheels_card), clamped to their last offset
		curve_model = { ..model, win }
		curve_measure = Scene.measure_of(model)
		bests_off2 = if (model.view == 1 and wheel_by != 0 and Curve.wheels_card(curve_model, curve_measure, m0.x, m0.y)) Scroll.step(model.curve.bests_off, wheel_by, Curve.bests_last(curve_model, curve_measure)) else model.curve.bests_off
		# on the health tab the list under the pointer scrolls, the thresholds
		# list for a key (Health.scrolled)
		health_off2 = if (model.view == Health.view) Health.scrolled({ ..model, win }, m0.x, m0.y, wheel_by, if (wheel_by != 0) 0 else scroll_by) else model.health.off
		# a click on a week's bar in either weeks mode picks it for both
		week_cursor2 = if (Weeks.is_week(model.view) and d.mouse.is_button_pressed(Left) and m0.y > Weeks.chip_bottom) (Weeks.pick(model.weeks.cursor, Weeks.hovered_week({ ..model, mouse_x: m0.x, mouse_y: m0.y, win }))) else model.weeks.cursor
		{ lifts_off2, last_off2, bests_off2, week_off2, health_off2, week_cursor2 }
	}

	# The career view's arc: a kind chip's click, or F to cycle it.
	career_step : { model : Ui.Model, d : Devices.Snapshot, view : U8, m : { x : F32, y : F32 } } -> { spine_idx : U64 }
	career_step = |{ model, d, view, m }| {
		# a click on a kind chip shows that kind's arc of the same family, and
		# F cycles the career view's arc; both act on the career view only
		clicked_kind = if (view == 8 and d.mouse.is_button_pressed(Left)) (Career.kind_chip_at(Career.kind_chips(model), m.x, m.y)) else Err(None)
		spine_idx =
			match clicked_kind {
				Ok(i) => i
				Err(_) => if (view == 8 and d.is_key_pressed(KeyF)) (model.career.spine_idx + 1) else model.career.spine_idx
			}
		{ spine_idx }
	}
}

expect {
	wks = ["2026-10-26", "2026-11-02", "2026-11-09"]
	UpdateLists.week_for_day(wks, "2026-11-02") == Ok("2026-11-02")
		and UpdateLists.week_for_day(wks, "2026-11-08") == Ok("2026-11-02")
		and UpdateLists.week_for_day(wks, "2026-11-11") == Ok("2026-11-09")
		and UpdateLists.week_for_day(wks, "2026-10-25") == Err("before the weeks the weeks tab draws, which start 2026-10-26")
		and UpdateLists.week_for_day([], "2026-11-02") == Err("the weeks tab draws no weeks")
		and UpdateLists.week_refusal("2026-10-25", "") == ""
		and UpdateLists.week_refusal("2026-10-25", "the weeks tab draws no weeks") == "cursor_day 2026-10-25 picks no week: the weeks tab draws no weeks"
}

# a frame's devices with the wheel turned by `y` and nothing else
wheel_at : F32 -> Devices.Snapshot
wheel_at = |y| Devices.none.with_mouse_wheel({ x: 0.0, y })

# The trackpad's deltas, toward the user, which scrolls down: a slow
# two-finger swipe on macOS, half a point a report and a report a frame,
# which GLFW scales to five hundredths of a notch, for forty frames; and a
# flick, four frames of the fingers' fast movement and two seconds of the
# momentum the system reports after they lift, falling by a thirtieth a
# frame
slow_swipe : List(F32)
slow_swipe = List.repeat(-0.05, 40)

flick : List(F32)
flick = List.concat([-3.0, -8.0, -12.0, -9.0], List.map_with_index(List.repeat(0.0, 120), |_, i| 0.0 - 6.0 * F32.pow(0.967, U64.to_f32(i))))

# the rows each frame of a run of deltas brings the list under `at`, from
# no fraction waiting, the pointer staying there
rows_run : Ui.Model, { x : F32, y : F32 }, List(F32) -> List(I64)
rows_run = |model, at, ys|
	(
		List.fold(
			ys,
			{ m: model, out: [] },
			|acc, y| {
				r = UpdateLists.wheel_rows({ model: acc.m, d: wheel_at(y), win: acc.m.win, m0: at })
				{ m: { ..acc.m, list_wheel: r.list_wheel2 }, out: List.append(acc.out, r.rows) }
			},
		)
	).out

# the model after a run of deltas scrolls the lists under `at`
scroll_run : Ui.Model, { x : F32, y : F32 }, List(F32) -> Ui.Model
scroll_run = |model, at, ys|
	List.fold(
		ys,
		model,
		|m, y| {
			d = wheel_at(y)
			r = UpdateLists.wheel_rows({ model: m, d, win: m.win, m0: at })
			s = UpdateLists.scroll_step({ model: m, d, win: m.win, m0: at, wheel_by: r.rows })
			{ ..m, list_wheel: r.list_wheel2, lifts: { ..m.lifts, off: s.lifts_off2, last_off: s.last_off2 }, plan: { ..m.plan, week_off: s.week_off2 }, health: { ..m.health, off: s.health_off2 } }
		},
	)

sum_rows : List(I64) -> I64
sum_rows = |ns| List.fold(ns, 0, |a, n| a + n)

# On the table, the plan, the lifts, the health and the settings view, the
# list under the pointer reads the same rows: a slow swipe moves it a row
# each twenty frames, one mouse notch a row and three in one frame three,
# and a flick moves it no more than Notch.frame_rows a frame, slowing as
# its momentum does
expect {
	at = { x: 300.0, y: 300.0 }
	List.all(
		[3, 4, 9, Health.view, Settings.view],
		|v| {
			m = { ..Gate.empty_model(Gate.default_size), view: v }
			slow = rows_run(m, at, slow_swipe)
			fast = rows_run(m, at, flick)
			sum_rows(slow) == 2 and List.len(List.keep_if(slow, |n| n != 0)) == 2
				and rows_run(m, at, [-1.0]) == [1] and rows_run(m, at, [1.0]) == [-1] and rows_run(m, at, [-3.0]) == [3]
				and List.all(fast, |n| n >= 0 and n <= 4) and sum_rows(fast) > 100 and sum_rows(fast) < 200 and ((List.get(fast, 110)) ?? 9) <= 1
		},
	)
}

# A fraction waiting on one list is dropped by a wheel over another list,
# by another view, and by a left press, so no row lands from it there
expect {
	m = { ..Gate.empty_model(Gate.default_size), view: 9 }
	waiting = { ..m, list_wheel: { key: UpdateLists.list_key(m, Scene.measure_of(m), { x: 300.0, y: 300.0 }), rest: 0.9 } }
	again = UpdateLists.wheel_rows({ model: waiting, d: wheel_at(-0.2), win: m.win, m0: { x: 300.0, y: 300.0 } })
	elsewhere = UpdateLists.wheel_rows({ model: { ..waiting, view: 4 }, d: wheel_at(-0.2), win: m.win, m0: { x: 300.0, y: 300.0 } })
	pressed = UpdateLists.wheel_rows({ model: waiting, d: wheel_at(-0.2).with_mouse_button_pressed(Left), win: m.win, m0: { x: 300.0, y: 300.0 } })
	again.rows == 1 and elsewhere.rows == 0 and pressed.rows == 0
}

# The lifts list and the plan's week ladder follow a slow swipe, a row (a
# lift row's height of the ladder) each twenty frames, and a notch moves
# each one row as it always has
expect {
	at = { x: Theme.edge_l + 20.0, y: Strength.lift_top + 30.0 }
	lifts = (List.find_first(Gate.lifts_models, |e| Str.contains(e.name, " lifts at "))) ?? { name: "", model: Gate.empty_model(Gate.default_size) }
	reach = |e| {
		l = Plan.ladder(e.model)
		Scroll.px_last(l.heights, l.room)
	}
	best = List.fold(List.keep_if(Gate.plan_models, |e| e.model.view == 4), { name: "", model: Gate.empty_model(Gate.default_size) }, |b, e| if (reach(e) > reach(b)) e else b)
	plan = { ..best, model: { ..best.model, plan: { ..best.model.plan, week_off: 0.0 } } }
	lad = Plan.ladder(plan.model)
	step = Theme.scroll_step
	Scroll.px_last(lad.heights, lad.room) >= 2.0 * step
		and (scroll_run(lifts.model, at, slow_swipe)).lifts.off == 2 and (scroll_run(lifts.model, at, [-1.0])).lifts.off == 1
		and ((scroll_run(plan.model, at, slow_swipe)).plan.week_off - 2.0 * step).abs() < 0.01 and ((scroll_run(plan.model, at, [-1.0])).plan.week_off - step).abs() < 0.01
}
