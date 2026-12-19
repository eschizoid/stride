import rr.Devices
import Board
import Career
import Curve
import Health
import Plan
import Scene
import Scroll
import Strength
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

	# The lists the wheel and the arrows scroll (the lifts and a session
	# card, the plan's week ladder, the health lists), and the week a click
	# picks on the weeks tab.
	scroll_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 } } -> { lifts_off2 : U64, last_off2 : U64, bests_off2 : U64, week_off2 : F32, health_off2 : { thr : U64, easy : U64 }, week_cursor2 : Str }
	scroll_step = |{ model, d, win, m0 }| {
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
		notch = d.mouse.wheel_delta()
		wheel_by = Scroll.notch(notch.y)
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
