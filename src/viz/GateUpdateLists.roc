import Gate
import Health
import Notch
import Plan
import rr.Devices
import Scene
import Scroll
import Settings
import Theme
import Ui
import UpdateLifts
import UpdateLists

# The expects of UpdateLists that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateUpdateLists :: [].{}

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
			{ ..m, list_wheel: r.list_wheel2, lifts: UpdateLifts.step({ model: m, d, keys: Devices.none, m0: at, view: m.view, wheel_by: r.rows, lift: "", exercise: "", measure: Scene.measure_of(m) }), plan: { ..m.plan, week_off: s.week_off2 }, health: { ..m.health, off: s.health_off2 } }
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
	at = { x: Theme.edge_l + 20.0, y: Theme.body_top + 30.0 }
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
