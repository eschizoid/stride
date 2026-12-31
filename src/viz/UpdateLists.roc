import rr.Devices
import Board
import Career
import Curve
import Health
import Map
import Notch
import Plan
import Scene
import Scroll
import Settings
import UpdateLifts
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
	# Notch.rows names it: the view, and which of its lists. The health
	# view and the settings view have a list per panel, a map mode the list of
	# places while it is open and the wheel is over it; every other view one.
	list_key : Ui.Model, Scene.Measure, { x : F32, y : F32 } -> U64
	list_key = |model, measure, at| {
		sub =
			if model.view == Health.view {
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

	# The lists the wheel and the arrows scroll (the plan's week ladder, the
	# power view's bests, the health lists), and the week a click picks on
	# the weeks tab; `wheel_by` is the frame's wheel rows (wheel_rows). The
	# lifts page steps its own list (UpdateLifts.step).
	scroll_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, wheel_by : I64 } -> { bests_off2 : U64, week_off2 : F32, health_off2 : { thr : U64, easy : U64 }, week_cursor2 : Str }
	scroll_step = |{ model, d, win, m0, wheel_by }| {
		# a wheel notch or an up/down arrow scrolls the plan's week ladder
		# Theme.scroll_step of pixels, or to the next row's top for a key,
		# clamped to its ends (Scroll), from where the list rests, its anchor
		# row included (Plan.resolved_off); a resize or reload that shortens
		# it pulls its offset back in here every frame, and an anchored list
		# stays anchored until it scrolls
		scroll_by = if (wheel_by != 0) wheel_by else if (d.is_key_pressed(KeyDown)) 1 else if (d.is_key_pressed(KeyUp)) (-1) else 0
		lad = Plan.ladder(model)
		week_off2 = if (model.view == 4 and scroll_by != 0) Scroll.px_step(Plan.resolved_off(model), { notches: wheel_by, rows: if (wheel_by != 0) 0 else scroll_by }, lad.heights, lad.room) else if (model.plan.week_off < 0.0) model.plan.week_off else Scroll.px_clamp(model.plan.week_off, Scroll.px_last(lad.heights, lad.room))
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
		{ bests_off2, week_off2, health_off2, week_cursor2 }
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
