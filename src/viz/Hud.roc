import rr.Color
import rr.Draw
import CareerTiles
import Db
import Labels
import Scene
import Theme
import Ui
import core.Load

# ── the athlete HUD: level, streak, form ────────────────────────────
#
# The one surface a game window has that a web dashboard cannot: persistent
# character state. The XP rail rides the panel's left edge on every view;
# the detail lives where it belongs (career sheet, plan quest, curve PRs).
Hud :: [].{
	# career hours -> level. Cumulative hours to reach level L is 5*L*(L+1),
	# so each level costs 10 more hours than the last: level 1 at 10h, level
	# 10 at 550h, level 20 at 2100h. A new athlete levels every few weeks, a
	# ten-year one still has a next rung that means something.
	level_of : I64 -> I64
	level_of = |hours| level_climb(hours, 0)

	level_climb : I64, I64 -> I64
	level_climb = |hours, l|
		if (5 * (l + 1) * (l + 2) <= hours) level_climb(hours, l + 1) else l

	# progress through the current level, 0..1
	xp_frac : I64 -> F32
	xp_frac = |hours| {
		l = level_of(hours)
		into = hours - 5 * l * (l + 1)
		cost = 10 * (l + 1)
		I64.to_f32(into) / I64.to_f32(cost)
	}

	# hours still to climb before the next level
	hours_to_next : I64 -> I64
	hours_to_next = |hours| {
		l = level_of(hours)
		5 * (l + 1) * (l + 2) - hours
	}

	# what a level measures, in the words the rail's sheet and the career
	# chip both write beside it, the time said as the career cards say theirs
	trained_text : List(Db.CareerSport) -> Str
	trained_text = |sports| {
		t = tenths(sports)
		"${CareerTiles.time_text(t, t)} trained"
	}

	# the hours of every sport in tenths, and the whole ones done, which the
	# level counts
	tenths : List(Db.CareerSport) -> I64
	tenths = |sports| List.fold(sports, 0.I64, |a, s| a + s.hours10)

	total_hours : List(Db.CareerSport) -> I64
	total_hours = |sports| tenths(sports) // 10

	# consecutive Mon-Sun weeks with any load, counted back from the newest
	# heat day. daily_load carries decay days, so heat has a row per calendar
	# day and dow==1 marks each Monday. A loadless week still in progress
	# does not break the streak - the week is not over.
	streak_weeks : List(Db.HeatDay) -> I64
	streak_weeks = |heat| {
		folded = List.fold(
			heat,
			{ weeks: [], cur: Bool.False, seen: Bool.False },
			|a, d| {
				if d.dow == 1 and a.seen {
					{ weeks: List.append(a.weeks, a.cur), cur: d.tss > 0, seen: Bool.True }
				} else {
					{ weeks: a.weeks, cur: a.cur or (d.tss > 0), seen: Bool.True }
				}
			},
		)
		all = if (folded.seen) List.append(folded.weeks, folded.cur) else folded.weeks
		# the newest week only counts while it has load; empty-so-far is skipped
		trimmed = match List.last(all) {
			Ok(last) => if (last) all else List.take_first(all, List.len(all) - 1)
			Err(_) => all
		}
		count_back(trimmed)
	}

	count_back : List(Bool) -> I64
	count_back = |flags|
		match List.last(flags) {
			Ok(f) => if (f) (count_back(List.take_first(flags, List.len(flags) - 1)) + 1) else 0
			Err(_) => 0
		}

	# the form verdict a TSB value earns, in the band core.Load gives it and
	# the short words of that band (Load.form_short), so the chip names the
	# same band `stride summary` names for the same value, each band in its
	# own color
	form_band : F32 -> { label : Str, c : Color.Rgba }
	form_band = |tsb| {
		v = F32.to_f64(tsb)
		c = match Load.form_band(v) {
			VeryHighFatigue => Theme.alarm_c
			BlockFatigue => Theme.atl_c
			Balanced => Theme.ink_muted
			Fresh => Theme.gold_c
			TaperFresh => Theme.tsb_c
			FitnessFalling => Theme.loss_c
		}
		{ label: Load.form_short(v), c }
	}

	# ── the XP rail: the panel's left edge, filled to level progress ──
	# Fills bottom-up over the first seconds of a session (eased), carries a
	# pulsing head, and answers on hover with the full sheet. The rail runs
	# at x 21..25 from rail_top to rail_bot, left of where every view starts
	# drawing; the level number under its foot is
	# chrome text (Chrome.rail_level), placed and gated with the rest of the
	# chrome.
	rail_top : F32
	rail_top = 40.0

	# the meter's centre line, which its level number is centred on
	meter_x : F32
	meter_x = 23.0

	rail_bot : F32 -> F32
	rail_bot = |win_h| win_h - 56.0

	# the rail and the reach of its breathing head, when the athlete has any
	# hours at all: the box a view's text keeps off
	rail_box : Ui.Model -> Try(Labels.Rect, [NoHours])
	rail_box = |model| if (total_hours(model.career_sports) <= 0) Err(NoHours) else Ok({ x: 18.0, y: rail_top - 5.0, w: 10.0, h: rail_bot(model.win.h) - rail_top + 10.0 })

	# the character sheet a hover on the rail opens: its card above the
	# rail's foot and its three lines inside it
	sheet : Ui.Model, Scene.Measure -> { box : Labels.Rect, lines : List(Labels.Label(Scene.Item)) }
	sheet = |model, measure| {
		hours = total_hours(model.career_sports)
		lvl = level_of(hours)
		bot = rail_bot(model.win.h)
		box = { x: 40.0, y: bot - 84.0, w: 250.0, h: 72.0 }
		line = |text, size, color, y| Scene.fixed(measure, Scene.data(text, size, color), { x: 54.0, y, align: Left }, box)
		{
			box,
			lines: [
				line("level ${I64.to_str(lvl)} - ${trained_text(model.career_sports)}", 14.0, Theme.gold_c, bot - 72.0),
				line("${Db.num_unit(hours_to_next(hours), "h")} to level ${I64.to_str(lvl + 1)}", 11.0, Theme.ink_muted, bot - 52.0),
				line("${I64.to_str(streak_weeks(model.heat))} week streak", 11.0, Theme.ink_muted, bot - 36.0),
			],
		}
	}

	rail! : Ui.Model, Draw.Frame => {}
	rail! = |model, frame| {
		hours = total_hours(model.career_sports)
		if (hours <= 0) {} else {
			top = rail_top
			bot = rail_bot(model.win.h)
			span = bot - top
			# arrive over ~1.5s: the fill is the greeting
			arr0 = U64.to_f32(model.tick) / 90.0
			arr1 = if (arr0 > 1.0) (1.0) else arr0
			arr = 1.0 - (1.0 - arr1) * (1.0 - arr1)
			fill = span * xp_frac(hours) * arr
			frame.rounded_rectangle!({ x: 21.0, y: top, width: 4.0, height: span, radius: 2.0, segments: 4, style: Draw.filled(Color.with_alpha(Theme.card, 220)) })
			if fill > 3.0 {
				frame.rectangle_gradient_v!({ x: 21.0, y: bot - fill, width: 4.0, height: fill, color_top: Theme.gold_c, color_bottom: Color.with_alpha(Theme.ctl_c, 200) })
				# the head breathes on the tick
				t = model.tick % 40
				tri = (if (t < 20) (U64.to_f32(t)) else U64.to_f32(40 - t)) / 20.0
				frame.circle!({ center: { x: 23.0, y: bot - fill }, radius: 3.0 + tri * 1.2, style: Draw.filled(Color.with_alpha(Theme.gold_c, 200)) })
			}
			# hover the rail: the character sheet, over everything
			if model.mouse_in and model.mouse_x < 34.0 and model.mouse_y >= top and model.mouse_y <= bot {
				s = sheet(model, Scene.measure_of(model))
				frame.rounded_rectangle!({ x: s.box.x, y: s.box.y, width: s.box.w, height: s.box.h, radius: 8.0, segments: 6, style: Draw.filled(Theme.card) })
				Scene.draw!(frame, model, Labels.place(s.lines, { boxes: [], segs: [] }))
			}
		}
	}
}

# the chip at form -18.3 names the band `stride summary` names for the same
# value (Fitness.form_label, in the engine's expects) in its short words, in
# fatigue's color
expect Hud.form_band(-18.3) == { label: "training-block fatigue", c: Theme.atl_c }
expect (Hud.form_band(-35.0)).label == "very high fatigue" and (Hud.form_band(0.0)).label == "balanced" and (Hud.form_band(12.0)).label == "fresh" and (Hud.form_band(20.0)).label == "fresh, as after a taper" and (Hud.form_band(30.0)).label == "fresh, fitness falling"
# a stored -10.04 prints -10.0, and the chip names the balanced band of the
# value it prints
expect (Hud.form_band(-10.04)).label == "balanced" and (Hud.form_band(-10.06)).label == "training-block fatigue"

# the time trained is rounded as the career cards round it, never down, and
# the level counts whole hours
expect {
	of = |h| [{ sport: "Ride", sessions: 1, hours10: h, dist_m: 0.0 }]
	Hud.trained_text(of(17)) == "1.7 h trained" and Hud.trained_text(of(5657)) == "566 h trained" and Hud.total_hours(of(5657)) == 565
}
