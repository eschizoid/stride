import rr.Color
import rr.Draw
import Chart
import Chrome
import core.Fmt
import Db
import Labels
import Marks
import Scene
import Theme
import Ui
import Wrap
import Weeks

Zones :: [].{
	# The weeks tab's zones mode: twelve Monday weeks of the polarized split
	# as share bars. Every bar with polarized time stands the full height of
	# the plot, its whole being 100% of that week's polarized time, stacked
	# easy at the base, then moderate, then hard. The split counts the
	# sessions the activity_intensity view marks `polarized`, classified by
	# heart-rate zones for every sport (easy Z1-Z2, moderate Z3, hard Z4-Z5)
	# and by power or pace for a session whose heart rate cannot carry it, so
	# a lifting session adds nothing. A reference line crosses the plot at
	# 80%: an easy segment that reaches it holds the 80/20 split. The key
	# names each class's zones and the beats per minute the global zones
	# bound it by, and the row under it says which zones classified the split:
	# HR zones for every sport, naming the sports whose own zones differ; with
	# zones set and no session in the twelve weeks split by heart rate, that
	# there was no heart rate and the split is power and pace, the key naming
	# the classes alone; or, with none set, that the split comes from power
	# and pace alone. Under each bar its date, its hours of polarized time
	# and how many of its sessions were easy, the running week's included; a
	# week with none keeps an empty stub. The card reads the newest week with
	# polarized time as easy against everything else, 81/19, in the verdict's
	# color. The current week, until the series covers all seven of its days,
	# is judged by neither: its bar is faded, "so far" sits over it, and the
	# card reads it muted.

	pad : F32
	pad = 36.0

	# the polarized-training floor: the easy share a full week must reach
	easy_floor : I64
	easy_floor = 80

	# absence is not a failed verdict, and neither is a week still running:
	# both read muted, never in the color that means "you broke the rule"
	verdict : I64, I64, I64 -> Color.Rgba
	verdict = |easy, itot, days|
		if (itot <= 0 or Weeks.partial(days)) (Theme.ink_muted)
		else if (easy * 100 // itot >= easy_floor) (Theme.tsb_c)
		else Theme.alarm_c

	# the card's reading of a week: its easy share against the rest of its
	# split, whole percents through core Fmt.shares, the rule `stride
	# review` and `stride summary` print the same split with: the easy share
	# floored as the verdict floors it, so 79.9% never reads 80 in the color
	# that means short of 80, and the two sum to 100; a dash for a week with
	# no polarized time
	tile : Db.ZoneWeek -> { value : Str, label : Str, color : Color.Rgba }
	tile = |w| {
		itot = split_s(w)
		if itot <= 0 {
			{ value: "-", label: "no easy, moderate or hard time", color: Theme.ink_muted }
		} else {
			e = (Fmt.shares(w.easy, w.moderate, w.hard)).easy
			{ value: "${I64.to_str(e)}/${I64.to_str(100 - e)}", label: "easy / harder, wk of ${Weeks.week_label(w.wk)}", color: verdict(w.easy, itot, w.days) }
		}
	}

	hours : I64 -> Str
	hours = Weeks.hours

	# which zones classified the split, the note row's lead: HR zones for
	# every sport, naming each sport a per-sport key gives zones of its own;
	# with none set, that the split is power and pace alone; nothing when
	# the zones could not be read, which claims neither
	source_note : Db.HrZones -> Str
	source_note = |hz|
		match hz {
			Set(z) => if (List.is_empty(z.overrides)) "HR zones for every sport" else "HR zones for every sport, ${Str.join_with(z.overrides, ", ")} zones differ"
			NotSet => "no heart-rate zones set - easy/moderate/hard from power and pace"
			Unread => ""
		}

	# whether the twelve weeks hold a split and none of it came from heart
	# rate: every session in them was split by power or pace, so the key
	# names no beats and the note says where the split came from
	no_hr_split : Db.ZoneBasis -> Bool
	no_hr_split = |b| b.hr == 0 and b.power_pace > 0

	no_hr_text : Str
	no_hr_text = "no heart rate in these 12 weeks - easy/moderate/hard from power and pace"

	# the zones the key reads and the note the row under it carries, for the
	# weeks on screen: a split with no heart rate in it keys the classes
	# alone, as with no zones set
	shown_zones : Ui.Model -> Db.HrZones
	shown_zones = |model| if (no_hr_split(model.zone_basis)) NotSet else model.hr_zones

	shown_note : Ui.Model -> Str
	shown_note = |model|
		match model.hr_zones {
			Set(_) if no_hr_split(model.zone_basis) => no_hr_text
			hz => source_note(hz)
		}

	# a ceiling as the last whole beat inside its zone: a reading at a
	# ceiling is in the lower zone, and heart rate is recorded in whole beats
	bpm : F64 -> I64
	bpm = |ceiling| (F64.to_i64_try(F64.div_floor_by(ceiling, 1.0))) ?? 0

	# each class's key text, base first: its name, and with zones set the
	# zones it spans and the beats per minute the global zones bound it by
	key_texts : Db.HrZones -> List(Str)
	key_texts = |hz|
		match hz {
			Set(z) => {
				e = bpm(z.z2_max)
				m = bpm(z.z3_max)
				["easy  Z1-Z2  <= ${I64.to_str(e)} bpm", "moderate  Z3  ${I64.to_str(e + 1)}-${I64.to_str(m)}", "hard  Z4-Z5  >= ${I64.to_str(m + 1)}"]
			}
			_ => List.map(classes, |c| c.name)
		}

	title_text : Str
	title_text = "easy, moderate and hard, and the 80/20 split"

	hint_text : Str
	hint_text = "zones / load modes   hover or click a week   TAB career   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the three classes the bar stacks, base first, each with the intensity
	# its colour means
	classes : List({ name : Str, role : Chart.Role })
	classes = [
		{ name: "easy", role: Easy },
		{ name: "moderate", role: Moderate },
		{ name: "hard", role: Hard },
	]

	# the seconds a week's bar and card both count
	split_s : Db.ZoneWeek -> I64
	split_s = |w| w.easy + w.moderate + w.hard

	# a week's session count under its bar: how many of the sessions in its
	# split had under five hard minutes. The running week reads its count
	# the way it reads its hours, plainly, the "so far" over its bar
	# qualifying every figure in its column. Nothing for a week with no
	# session in its split.
	sessions_text : Db.ZoneWeek -> Str
	sessions_text = |w|
		if (w.sessions <= 0) ""
		else "${I64.to_str(w.easy_sessions)}/${I64.to_str(w.sessions)} easy"

	# the row under the hours: each week's session count
	sessions_row : F32 -> F32
	sessions_row = |win_h| Weeks.figure_row(win_h) + 16.0

	# the chart's line while its twelve weeks hold no polarized time: the
	# first run while no activity exists, the analyze still owed while none
	# is scored; with no heart-rate zones set, that a session with power or
	# pace fills it, since no heart-rate session splits without zones; with
	# zones set and sessions that carry an average heart rate and no
	# heart-rate stream, that no split can be made of them; else the
	# session that fills it
	empty_text : Ui.Model -> Str
	empty_text = |model|
		match model.hr_zones {
			NotSet => Chrome.empty_line(model, "no easy, moderate or hard time in the last 12 weeks - no heart-rate zones set, so a session with power or pace fills it")
			_ if model.zone_basis.avg_only > 0 => Chrome.empty_line(model, avg_only_text)
			_ => Chrome.empty_line(model, "no easy, moderate or hard time in the last 12 weeks - an endurance session with heart rate, power or pace fills it")
		}

	avg_only_text : Str
	avg_only_text = "no easy, moderate or hard time in 12 weeks - these sessions have an average heart rate, not a second-by-second one, so no split"

	# the chart draws once any week holds polarized time
	charted : Ui.Model -> Bool
	charted = |model| List.any(model.zone_weeks, |w| split_s(w) > 0)

	# each class's height on a share bar `h` tall: easy, moderate and hard,
	# base first, together the whole bar; nothing for a week with no
	# polarized time
	segments : Db.ZoneWeek, F32 -> List(F32)
	segments = |w, h| {
		t = split_s(w)
		if t <= 0 {
			[0.0, 0.0, 0.0]
		} else {
			easy = I64.to_f32(w.easy) / I64.to_f32(t) * h
			moderate = I64.to_f32(w.moderate) / I64.to_f32(t) * h
			[easy, moderate, h - easy - moderate]
		}
	}

	# the plot's height at a window height
	plot_h : F32 -> F32
	plot_h = |win_h| Weeks.bars_bot(win_h) - Weeks.bars_top

	# the 80/20 line's height above the base on a bar `bh` tall
	mark_h : F32 -> F32
	mark_h = |bh| bh * I64.to_f32(easy_floor) / 100.0

	# the 80/20 line: a reference line across every slot at 80% of the plot
	line_y : F32 -> F32
	line_y = |win_h| Weeks.bars_bot(win_h) - mark_h(plot_h(win_h))

	line_box : { w : F32, h : F32 } -> Labels.Rect
	line_box = |win| { x: Weeks.plot_left - 2.0, y: line_y(win.h) - 1.0, w: win.w - pad - Weeks.plot_left + 2.0, h: 2.0 }

	# The share scale: a bar's base is none of its week's split and its top
	# the whole of it. The axis names the base, the 80/20 line and the top,
	# the percent once, on the top.
	share_scale : Chart.Scale
	share_scale = { lo: 0.0, hi: 100.0 }

	plot_box : { w : F32, h : F32 } -> Labels.Rect
	plot_box = |win| { x: Weeks.plot_left, y: Weeks.bars_top, w: win.w - pad - Weeks.plot_left, h: plot_h(win.h) }

	ticks : { w : F32, h : F32 } -> List(Chart.Tick)
	ticks = |win| Chart.ticks_at(share_scale, plot_box(win), [0.0, I64.to_f32(easy_floor), 100.0], Percent)

	Bar : { w : Db.ZoneWeek, i : U64, cx : F32, box : Labels.Rect }

	# each week's bar on screen: its slot's centre and its body, the full
	# plot for a week with polarized time and a 3px stub for one without
	bars_of : List(Db.ZoneWeek), { w : F32, h : F32 } -> List(Bar)
	bars_of = |weeks, win| {
		n = List.len(weeks)
		bw = Weeks.bar_w(win.w, n)
		bot = Weeks.bars_bot(win.h)
		List.map_with_index(
			weeks,
			|w, i| {
				cx = Weeks.slot_cx(win.w, n, i)
				box = if (split_s(w) > 0) { x: cx - bw / 2.0, y: Weeks.bars_top, w: bw, h: plot_h(win.h) } else { x: cx - bw / 2.0, y: bot - 3.0, w: bw, h: 3.0 }
				{ w, i, cx, box }
			},
		)
	}

	bars : Ui.Model -> List(Bar)
	bars = |model| bars_of(model.zone_weeks, model.win)

	# the week the card reads: the newest with polarized time
	newest : Ui.Model -> Db.ZoneWeek
	newest = |model| List.fold(model.zone_weeks, { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0 }, |acc, w| if (split_s(w) > 0) (w) else acc)

	# the class key on its own row over the plot (Weeks.key_y): each swatch,
	# and its text 4px right of it, the next swatch 14px past the text's end
	key_row : Db.HrZones, Scene.Measure, F32 -> List({ name : Str, text : Str, color : Color.Rgba, swatch : Labels.Rect, text_x : F32 })
	key_row = |hz, measure, win_w|
		List.fold(
			List.map2(classes, key_texts(hz), |c, t| { c, t }),
			{ x: pad, row: [] },
			|acc, e| {
				w = measure(e.t, 10.0, Data)
				{ x: acc.x + Theme.swatch + 4.0 + w + 14.0, row: List.append(acc.row, { name: e.c.name, text: e.t, color: Chart.color(e.c.role), swatch: Marks.swatch_box(acc.x, Weeks.key_y(win_w) + 2.0), text_x: acc.x + Theme.swatch + 4.0 }) }
			},
		).row

	# the session counts under the bars, while every one fits its slot on a
	# narrow window; on a wider one always
	sessions_shown : Ui.Model, Scene.Measure -> Bool
	sessions_shown = |model, measure| {
		room = Weeks.slot_w(model.win.w, List.len(model.zone_weeks)) - 4.0
		!(Weeks.narrow(model.win.w)) or List.all(model.zone_weeks, |w| measure(sessions_text(w), 10.0, Data) <= room)
	}

	# ── every string the view writes, placed ───────────────────────────────
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), obstacles(model, measure))

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		head = if (Weeks.tight(win_w)) [] else [fix(Scene.prepared(model.zones_title, title_text, 15.0, Prose, ink_muted), Weeks.title_x, 70.0, Left, panel)]
		chart =
			if !(charted(model)) {
				Weeks.empty_texts(model, measure, empty_text(model), 14.0, 130.0)
			} else {
				last = newest(model)
				t = tile(last)
				card = Weeks.card_box(win_w)
				counts = sessions_shown(model, measure)
				# under every bar its date, then its hours, then its easy
				# sessions; over the running week's bar, "so far"
				per_bar = List.join(
					List.map(
						bars(model),
						|b| List.join([
							[
								fix(Scene.data(Weeks.week_label(b.w.wk), 10.0, ink_faint), b.cx, Weeks.date_row(win_h), Center, panel),
								fix(Scene.data(hours(split_s(b.w)), 10.0, ink_faint), b.cx, Weeks.figure_row(win_h), Center, panel),
							],
							if (!counts or Str.is_empty(sessions_text(b.w))) [] else [fix(Scene.data(sessions_text(b.w), 10.0, ink_faint), b.cx, sessions_row(win_h), Center, panel)],
							if (Weeks.partial(b.w.days)) [fix(Scene.data("so far", 10.0, ink_faint), b.cx, b.box.y - 14.0, Center, panel)] else [],
						]),
					),
				)
				List.join([
					[
						fix(Scene.data(t.value, 28.0, t.color), card.x + 16.0, 68.0, Left, card),
						fix(Scene.data(t.label, 11.0, ink_faint), card.x + 16.0, 102.0, Left, card),
					],
					if (Weeks.tight(win_w)) [] else [
						fix(Scene.data(hours(split_s(last)), 28.0, Theme.ink), card.x + card.w - 16.0, 68.0, Right, card),
						fix(Scene.data("in the split", 11.0, ink_faint), card.x + card.w - 16.0, 102.0, Right, card),
					],
					# the share scale, in the gutter
					Chart.tick_texts(measure, ticks(model.win), plot_box(model.win), 1, panel),
					# which zones classified the split, on the row under the key
					if (Str.is_empty(shown_note(model))) [] else [fix(Scene.data(shown_note(model), 10.0, ink_faint), pad, Weeks.note_y(win_w), Left, panel)],
					Weeks.focus_texts(model, measure),
					List.map(key_row(shown_zones(model), measure, win_w), |k| fix(Scene.data(k.text, 10.0, ink_faint), k.text_x, Weeks.key_y(win_w), Left, panel)),
					per_bar,
				])
			}
		foot = [fix(Chrome.hint(model, measure, Scene.prepared(model.zones_hint, hint_text, 13.0, Prose, ink_faint), pad), pad, win_h - 30.0, Left, panel)]
		List.join([head, chart, foot, Weeks.chip_texts(model, measure)])
	}

	# what the placer keeps text off: the chrome, the card, the swatches,
	# the bars and the line
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| { boxes: List.concat(Chrome.boxes(model, measure), List.map(marks(model, measure), |m| m.box)), segs: [] }

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the card, the class key's swatches, every bar, and the 80/20 line
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure|
		if charted(model) {
			List.join([
				Chrome.marks(model),
				Weeks.chip_marks,
				[{ key: "the verdict card", box: Weeks.card_box(model.win.w) }, { key: "the 80/20 line", box: line_box(model.win) }],
				List.map(key_row(shown_zones(model), measure, model.win.w), |k| { key: "the ${k.name} swatch", box: k.swatch }),
				List.map(bars(model), |b| { key: "the ${b.w.wk} bar", box: b.box }),
			])
		} else {
			List.concat(Chrome.marks(model), Weeks.chip_marks)
		}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the marks under the text: the card and the key's swatches, then the
	# chart: the baseline, each week's stack (its stub with no polarized
	# time), and the 80/20 line over them, ticked across every stack it
	# crosses. The week in focus is brightest; the running week is faded.
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure|
		if charted(model) {
			win_w = model.win.w
			focus = Weeks.focus_week(model)
			bs = bars(model)
			split = List.keep_if(bs, |b| split_s(b.w) > 0)
			List.concat(
				List.concat(Marks.card(Weeks.card_box(win_w)), List.join(List.map(key_row(shown_zones(model), measure, win_w), |k| Marks.swatch_bar(k.swatch.x, k.swatch.y, k.color)))),
				Chart.shapes(series(split, List.keep_if(bs, |b| split_s(b.w) <= 0), focus, model.win)),
			)
		} else {
			[]
		}

	# the chart as the chart module draws it, from the bars with polarized
	# time and the bars without
	series : List(Bar), List(Bar), Str, { w : F32, h : F32 } -> List(Chart.Series)
	series = |split, none, focus, win| [
		Baseline({ x0: Weeks.plot_left, x1: win.w - pad, y: Weeks.bars_bot(win.h) }),
		Stacks({ stacks: List.map(split, |b| { box: b.box, parts: List.map2(segments(b.w, b.box.h), classes, |seg, c| { len: seg, role: c.role }), stress: Weeks.stress(b.w.wk, focus, b.w.days) }) }),
		Stubs({ boxes: List.map(none, |b| b.box) }),
		Reference({ y: line_y(win.h), x0: Weeks.plot_left, x1: win.w - pad, spans: List.map(split, |b| { x0: b.box.x, x1: b.box.x + b.box.w }) }),
	]

	# twelve Monday weeks of a real athlete's zone and polarized seconds and
	# session counts, the newest five days into its week. Every polarized
	# session but a few carries a heart-rate stream, so most weeks' easy is
	# their z1+z2; lifting sessions count zone time but no polarized time.
	real_weeks : List(Db.ZoneWeek)
	real_weeks = [
		{ wk: "2026-09-14", days: 7, z1: 4486, z2: 6593, z3: 6970, z4: 1657, z5: 487, easy: 8371, moderate: 6959, hard: 2144, sessions: 5, easy_sessions: 3 },
		{ wk: "2026-09-21", days: 7, z1: 10259, z2: 16515, z3: 4077, z4: 1058, z5: 0, easy: 23397, moderate: 4056, hard: 1058, sessions: 6, easy_sessions: 4 },
		{ wk: "2026-09-28", days: 7, z1: 13406, z2: 7900, z3: 1709, z4: 3579, z5: 625, easy: 18324, moderate: 1584, hard: 4204, sessions: 5, easy_sessions: 3 },
		{ wk: "2026-10-05", days: 7, z1: 9391, z2: 8810, z3: 714, z4: 146, z5: 0, easy: 18201, moderate: 714, hard: 146, sessions: 4, easy_sessions: 4 },
		{ wk: "2026-10-12", days: 7, z1: 8371, z2: 10767, z3: 2022, z4: 1065, z5: 102, easy: 12499, moderate: 2022, hard: 1167, sessions: 2, easy_sessions: 1 },
		{ wk: "2026-10-19", days: 7, z1: 14204, z2: 8179, z3: 3980, z4: 3761, z5: 0, easy: 18918, moderate: 3971, hard: 3761, sessions: 6, easy_sessions: 3 },
		{ wk: "2026-10-26", days: 7, z1: 4818, z2: 3228, z3: 1851, z4: 1715, z5: 184, easy: 4683, moderate: 1851, hard: 1899, sessions: 2, easy_sessions: 1 },
		{ wk: "2026-11-02", days: 7, z1: 13188, z2: 8494, z3: 2785, z4: 1554, z5: 0, easy: 21682, moderate: 2785, hard: 1554, sessions: 6, easy_sessions: 5 },
		{ wk: "2026-11-09", days: 7, z1: 15365, z2: 18176, z3: 1550, z4: 1719, z5: 1169, easy: 26334, moderate: 1345, hard: 2888, sessions: 4, easy_sessions: 3 },
		{ wk: "2026-11-16", days: 7, z1: 8460, z2: 5513, z3: 1696, z4: 1029, z5: 0, easy: 13973, moderate: 1696, hard: 1029, sessions: 5, easy_sessions: 4 },
		{ wk: "2026-11-23", days: 7, z1: 13308, z2: 22227, z3: 4309, z4: 294, z5: 0, easy: 29151, moderate: 4130, hard: 238, sessions: 4, easy_sessions: 4 },
		{ wk: "2026-11-30", days: 5, z1: 2050, z2: 7411, z3: 1394, z4: 1760, z5: 30, easy: 9461, moderate: 1394, hard: 1790, sessions: 4, easy_sessions: 3 },
	]
}

# a full week at the floor holds 80/20, one point under breaks it, and a
# week still running is muted whatever its share
expect Zones.easy_floor == 80
expect Zones.verdict(80, 100, 7) == Theme.tsb_c
expect Zones.verdict(79, 100, 7) == Theme.alarm_c
expect Zones.verdict(39, 100, 3) == Theme.ink_muted
expect Zones.verdict(95, 100, 6) == Theme.ink_muted
expect Zones.verdict(0, 0, 7) == Theme.ink_muted

# the card reads easy against everything else, the two summing to 100: an
# 80/0/20 week holds at 80/20, an 81/18/1 week holds at 81/19, a 70/10/20
# week breaks at 70/30, a week still running reads muted, and a week with
# no polarized time reads a dash
expect {
	wk = |e, m, h, d| { wk: "2026-11-23", days: d, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: e, moderate: m, hard: h, sessions: 0, easy_sessions: 0 }
	Zones.tile(wk(8000, 0, 2000, 7)) == { value: "80/20", label: "easy / harder, wk of 11-23", color: Theme.tsb_c }
		and Zones.tile(wk(8100, 1800, 100, 7)) == { value: "81/19", label: "easy / harder, wk of 11-23", color: Theme.tsb_c }
		and Zones.tile(wk(7000, 1000, 2000, 7)) == { value: "70/30", label: "easy / harder, wk of 11-23", color: Theme.alarm_c }
		and Zones.tile(wk(9000, 900, 100, 3)) == { value: "90/10", label: "easy / harder, wk of 11-23", color: Theme.ink_muted }
		and Zones.tile(wk(0, 0, 0, 7)) == { value: "-", label: "no easy, moderate or hard time", color: Theme.ink_muted }
		and Zones.tile(wk(7999, 1, 2000, 7)) == { value: "79/21", label: "easy / harder, wk of 11-23", color: Theme.alarm_c }
}

# every real week is a share bar: it stands the whole plot, from the band's
# top to its base, its three segments stack to exactly its height, and its
# easy segment's share of the bar floors to the card's easy share
expect {
	bs = Zones.bars_of(Zones.real_weeks, { w: 980.0, h: 600.0 })
	h = Zones.plot_h(600.0)
	List.len(bs) == 12
		and List.all(
			bs,
			|b| {
				segs = Zones.segments(b.w, b.box.h)
				easy_h = (List.first(segs)) ?? 0.0
				stack = List.fold(segs, 0.0, |a, s| a + s)
				e = b.w.easy * 100 // Zones.split_s(b.w)
				share = easy_h / b.box.h * 100.0
				(b.box.h - h).abs() < 0.01
					and (b.box.y - Weeks.bars_top).abs() < 0.01
					and (stack - b.box.h).abs() < 0.01
					and share >= I64.to_f32(e) and share < I64.to_f32(e + 1)
					and Str.starts_with((Zones.tile(b.w)).value, "${I64.to_str(e)}/")
			},
		)
}

# a week whose polarized sessions all carry heart rate is split by its zones:
# the real week of 11-02 has easy z1+z2, moderate z3 and hard z4+z5, and the
# bar and its card read it, 83% easy
expect {
	w = (List.get(Zones.real_weeks, 7)) ?? { wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0 }
	easy_h = (List.first(Zones.segments(w, 300.0))) ?? 0.0
	w.wk == "2026-11-02"
		and w.easy == w.z1 + w.z2 and w.moderate == w.z3 and w.hard == w.z4 + w.z5
		and (Zones.tile(w)).value == "83/17"
		and (easy_h / 300.0 * 100.0 - 83.32).abs() < 0.05
}

# the 80/20 line is the verdict drawn: it crosses every size's plot at 80%
# of its height, and on every real finished week, some of which hold the
# split and some break it, the easy segment reaches the line exactly when
# the card would read teal
expect {
	bs = Zones.bars_of(Zones.real_weeks, { w: 980.0, h: 600.0 })
	finished = List.keep_if(bs, |b| !(Weeks.partial(b.w.days)))
	reaches = |b| Weeks.bars_bot(600.0) - ((List.first(Zones.segments(b.w, b.box.h))) ?? 0.0) <= Zones.line_y(600.0)
	teal = |b| (Zones.tile(b.w)).color == Theme.tsb_c
	on_line = |win_h| ((Weeks.bars_bot(win_h) - Zones.line_y(win_h)) / Zones.plot_h(win_h) - 0.8).abs() < 0.0001
	List.len(finished) == 11
		and List.any(finished, teal)
		and List.any(finished, |b| !(teal(b)))
		and List.all(finished, |b| reaches(b) == teal(b))
		and on_line(600.0) and on_line(900.0) and on_line(1440.0)
		and ((Zones.line_box({ w: 980.0, h: 600.0 })).y + 1.0 - Zones.line_y(600.0)).abs() < 0.01
}

# a week of strength sessions alone, with zone time and no polarized time,
# keeps a 3px stub at the base, draws no segment, earns no verdict and
# counts no sessions, so it reads neither 0% nor 100% easy
expect {
	lift = { wk: "2026-11-16", days: 7, z1: 1800, z2: 1200, z3: 0, z4: 0, z5: 0, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0 }
	ride = { wk: "2026-11-23", days: 7, z1: 600, z2: 3000, z3: 0, z4: 0, z5: 0, easy: 3600, moderate: 0, hard: 0, sessions: 1, easy_sessions: 1 }
	bs = Zones.bars_of([lift, ride], { w: 980.0, h: 600.0 })
	stub = ((List.first(bs)) ?? { w: lift, i: 0, cx: 0.0, box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }).box
	List.all(Zones.segments(lift, 300.0), |s| s.abs() < 0.001)
		and (stub.h - 3.0).abs() < 0.001
		and (stub.y + stub.h - Weeks.bars_bot(600.0)).abs() < 0.001
		and Zones.verdict(lift.easy, Zones.split_s(lift), 7) == Theme.ink_muted
		and (Zones.tile(lift)).value == "-"
		and Zones.sessions_text(lift) == ""
		and Zones.sessions_text(ride) == "1/1 easy"
}

# a week reads how many of its sessions were easy, under five hard minutes,
# the running week too, and a week with no session in its split reads
# nothing; every real week reads its count, the running newest included
expect {
	w = { wk: "2026-11-16", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 8000, moderate: 1000, hard: 1000, sessions: 6, easy_sessions: 4 }
	Zones.sessions_text(w) == "4/6 easy"
		and Zones.sessions_text({ ..w, days: 4 }) == "4/6 easy"
		and Zones.sessions_text({ ..w, sessions: 0, easy_sessions: 0 }) == ""
		and Zones.sessions_text({ ..w, days: 4, sessions: 0, easy_sessions: 0 }) == ""
		and List.map(Zones.real_weeks, Zones.sessions_text) == ["3/5 easy", "4/6 easy", "3/5 easy", "4/4 easy", "1/2 easy", "3/6 easy", "1/2 easy", "5/6 easy", "3/4 easy", "4/5 easy", "4/4 easy", "3/4 easy"]
}

# the key names each class's zones and the beats the global zones bound it
# by. A reading at a ceiling is in the lower zone and heart rate is whole
# beats, so a 147 bpm Z2 ceiling ends easy at 147 and starts moderate at
# 148, and a fractional ceiling ends its class on the whole beat under it.
# With no zones set, or none read, the key names the classes alone.
expect {
	set = |z2, z3| Set({ z2_max: z2, z3_max: z3, overrides: [] })
	Zones.key_texts(set(147.0, 158.0)) == ["easy  Z1-Z2  <= 147 bpm", "moderate  Z3  148-158", "hard  Z4-Z5  >= 159"]
		and Zones.key_texts(set(147.5, 158.9)) == ["easy  Z1-Z2  <= 147 bpm", "moderate  Z3  148-158", "hard  Z4-Z5  >= 159"]
		and Zones.key_texts(NotSet) == ["easy", "moderate", "hard"]
		and Zones.key_texts(Unread) == ["easy", "moderate", "hard"]
}

# the note row says which zones classified the split: HR zones for every
# sport, the sports with their own zones named, or plainly that no zones are
# set and the split is power and pace; nothing when the zones were not read
expect Zones.source_note(Set({ z2_max: 147.0, z3_max: 158.0, overrides: [] })) == "HR zones for every sport"
expect Zones.source_note(Set({ z2_max: 147.0, z3_max: 158.0, overrides: ["ride", "rowing"] })) == "HR zones for every sport, ride, rowing zones differ"
expect Zones.source_note(NotSet) == "no heart-rate zones set - easy/moderate/hard from power and pace"
expect Zones.source_note(Unread) == ""

# every legend string is ASCII, the only glyphs the window's fonts draw
expect {
	set = Set({ z2_max: 147.0, z3_max: 158.0, overrides: ["ride"] })
	strs = List.join([Zones.key_texts(set), [Zones.source_note(set), Zones.source_note(NotSet), Zones.sessions_text({ wk: "", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 1, moderate: 0, hard: 0, sessions: 12, easy_sessions: 9 })]])
	List.all(strs, |s| List.all(Str.to_utf8(s), |b| b < 128))
}

# a week 81.5% easy, 16.5% moderate and 2% hard reads 81/19 on the card and
# easy 81% in the header line, the shares `stride review` prints for the
# same week ("easy 81%  moderate 17%  hard 2%", pinned in the e2e suite);
# its 17244 s read 4.8 h, the nearest tenth, as the CLI rounds hours
expect {
	w = { wk: "2026-11-16", days: 7, z1: 0, z2: 0, z3: 0, z4: 0, z5: 0, easy: 14054, moderate: 2845, hard: 345, sessions: 0, easy_sessions: 0 }
	(Zones.tile(w)).value == "81/19" and Weeks.week_line("2026-11-16", [w], []) == "wk of 2026-11-16   4.8 h, easy 81%"
}

# The axis names the base, the 80/20 line and the top, the percent once,
# on the top: the 80 at the line's height and the 100 % at the bars' top.
expect {
	win = { w: 980.0, h: 600.0 }
	ts = Zones.ticks(win)
	List.map(ts, |t| t.label) == ["0", "80", "100 %"]
		and List.map2(List.map(ts, |t| t.y), [Weeks.bars_bot(600.0), Zones.line_y(600.0), Weeks.bars_top], |a, b| (a - b).abs() < 0.01) == [Bool.True, Bool.True, Bool.True]
}

# Each week with polarized time is one stack of easy, moderate and hard,
# base first, through the chart module: the week in focus at full strength,
# the running week faded, the rest plain; a week without is a stub, and the
# 80/20 line is ticked across every stack.
expect {
	win = { w: 980.0, h: 600.0 }
	bs = Zones.bars_of(Zones.real_weeks, win)
	match Zones.series(bs, [], "2026-10-05", win) {
		[Baseline(_), Stacks(st), Stubs(u), Reference(r)] =>
			List.len(st.stacks) == 12
				and List.all(st.stacks, |k| List.map(k.parts, |p| p.role) == [Easy, Moderate, Hard])
				and List.map(st.stacks, |k| k.stress) == List.join([List.repeat(Plain, 3), [Focus], List.repeat(Plain, 7), [Running]])
				and List.is_empty(u.boxes)
				and List.len(r.spans) == 12
		_ => Bool.False
	}
}
