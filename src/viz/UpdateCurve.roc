import core.Bus
import rr.Devices
import Curve
import Db
import Ui

UpdateCurve :: [].{

	# a curve key the athlete has data for: one of the loaded power families or
	# pace keys
	curve_on_record : Db.CurveKeys, Str -> Bool
	curve_on_record = |keys, f| {
		b = Bus.curve_base(Db.resolve_setting(keys, f))
		List.contains(keys.power, b) or List.contains(keys.pace, b)
	}

	# the window's half of a family's judgement: Bus.family_refusal has already
	# named a key outside the vocabulary, and a valid key with nothing on record
	# is refused here by name, with the curves that are
	curve_refusal : Db.CurveKeys, Str -> Str
	curve_refusal = |keys, f|
		if (f == "" or Bus.family_refusal(f) != "" or curve_on_record(keys, f)) ""
		else {
			have = List.concat(keys.power, keys.pace)
			what = if (Str.starts_with(f, Bus.pace_prefix)) "pace" else "power"
			if (List.is_empty(have)) "family ${f}: no ${what} on record" else "family ${f}: no ${what} on record (have ${Str.join_with(have, ", ")})"
		}

	# The power view's window and curve for this frame: a directive's, a
	# chip's or a key's.
	window_step : { model : Ui.Model, d : Devices.Snapshot, view : U8, directive : Ui.Asked, clicked_chip : U64, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 } } -> { want_days : I64, want_family : Str }
	window_step = |{ model, d, view, directive, clicked_chip, win, m0 }| {
		# on the curve view "range" MEANS the curve window: a directive saying
		# (view 1, range 30), a range chip and 1/2/3 all re-window the ladder
		# and its CP fit, keeping what the user was looking at
		want_days =
			if (view == 1 and directive.has_d and (directive.range == 30 or directive.range == 60 or directive.range == 90)) directive.range
			else if (view == 1 and clicked_chip > 0) (
				match U64.to_i64_try(clicked_chip) {
					Ok(cd9) => cd9
					Err(_) => model.curve_days
				}
			)
			else if (view == 1) (if (d.is_key_pressed(Key1)) 30 else if (d.is_key_pressed(Key2)) 60 else if (d.is_key_pressed(Key3)) 90 else model.curve_days)
			else model.curve_days
		# the power view's curve: a directive's (a refused one changes nothing),
		# or the curve or mode chip clicked on the power view
		clicked_family = if (view == 1 and d.mouse.is_button_pressed(Left)) (Curve.family_at(Curve.row(win.w, model.curve_keys, model.curve_shown.fam, model.curve_shown.days), m0.x, m0.y)) else ""
		want_family =
			if (directive.has_d and directive.family != "" and Bus.family_refusal(directive.family) == "" and curve_on_record(model.curve_keys, directive.family)) Db.resolve_setting(model.curve_keys, directive.family)
			else if (clicked_family != "") Db.resolve_setting(model.curve_keys, clicked_family)
			else model.curve_family
		{ want_days, want_family }
	}
}

expect UpdateCurve.curve_refusal({ power: ["Ride", "Rowing"], pace: ["pace:Rowing"], settings: [] }, "Run") == "family Run: no power on record (have Ride, Rowing, pace:Rowing)"
expect UpdateCurve.curve_refusal({ power: ["Ride"], pace: [], settings: [] }, "pace:Swim") == "family pace:Swim: no pace on record (have Ride)"
expect UpdateCurve.curve_refusal({ power: ["Ride"], pace: ["pace:Run"], settings: [] }, "pace:Run") == "" and UpdateCurve.curve_refusal({ power: [], pace: [], settings: [] }, "") == ""
# a key outside the vocabulary is the static refusal's, never named twice
expect UpdateCurve.curve_refusal({ power: [], pace: [], settings: [] }, "Bike") == ""
