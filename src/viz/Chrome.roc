import rr.Color
import rr.Draw
import rr.Text
import Days
import Db
import DisplayScale
import Hud
import Labels
import Marks
import Scene
import Sync
import Theme
import Ui
import Weeks

Chrome :: [].{
	# ── the text every view shares: the wordmark, the update chip, the nav
	# pills, the recording badge, the form board's legend and the XP rail's
	# level. main.roc draws it before the view, from these definitions, and
	# each view registers the same boxes as fixed text and the pills as
	# obstacles, so a view label can neither land on the chrome nor drift
	# from where the chrome is drawn.

	wordmark : Str
	wordmark = "Stride"

	# ── the update chip ─────────────────────────────────────────────────────
	# The window's sync (Sync), or a focus write that failed while no sync
	# runs (Sync.header), said in a small chip on the title row, right
	# of the wordmark: a dot in the chip's tone, then the words, and for a
	# run that brought new activities a drawn middle dot before their count,
	# since the atlases carry no middle dot. The chip claims a fixed slot
	# that ends a gap short of the first nav pill, and its words are cut
	# with three dots to the slot's room, so no state's words can reach the
	# pills at any window width; the chip itself is as wide as its words.
	sync_x : F32
	sync_x = 126.0

	sync_size : F32
	sync_size = 11.0

	# the slot's widest, so a wide window does not hand the title row to
	# the chip, and the gap it keeps from the first pill
	sync_max_w : F32
	sync_max_w = 240.0

	sync_gap : F32
	sync_gap = 8.0

	# the room between the dot and the words
	sync_dot_gap : F32
	sync_dot_gap = 5.0

	# the slot, centred on the nav pills' row
	sync_slot : { w : F32, h : F32 } -> Labels.Rect
	sync_slot = |win| {
		h = sync_size + 2.0 * Theme.chip_py
		room = nav_x(win.w, List.len(nav_views), 0) - sync_gap - sync_x
		{ x: sync_x, y: nav_top + nav_h / 2.0 - h / 2.0, w: F32.max(0.0, F32.min(room, sync_max_w)), h }
	}

	# where the words start: past the chip's padding, the dot and its gap
	sync_text_x : F32
	sync_text_x = sync_x + Theme.chip_px + 2.0 * Theme.dot_end_r + sync_dot_gap

	# The UI scale, said beside the chip for a few seconds after Ctrl +/- or
	# Ctrl 0 changes it: the scale the window draws at, which the window's
	# size may hold below the one asked for. The footer names the keys; this
	# is the feedback on the athlete's own press.
	scale_ticks : U64
	scale_ticks = 3 * 60

	scale_text : Ui.Model -> Try(Str, [Hidden])
	scale_text = |model| if (model.scale_at > 0 and model.tick - model.scale_at < scale_ticks) Ok("${Db.fmt_i(model.ui_scale * 100.0)}%") else Err(Hidden)

	# the gap between the chip and the scale beside it
	scale_gap : F32
	scale_gap = 6.0

	# The chip as drawn: its box inside the slot, the words as placed, the
	# dot's centre, the drawn middle dot's centre when the words carry one,
	# the tone, and the scale beside the chip while it shows. The words may
	# take the slot less the chip's padding, the dot and its gap, and less
	# the scale and its gap while the scale shows.
	SyncChip : { box : Labels.Rect, slot : Labels.Rect, text : Str, dot : Labels.Pt, mid : Try(Labels.Pt, [NoMid]), tone : Sync.Tone, scale : Try({ text : Str, x : F32 }, [Hidden]) }

	sync_chip : Ui.Model, Scene.Measure -> SyncChip
	sync_chip = |model, measure| {
		c = Sync.header(model.sync, model.focus_err, model.last_sync, model.now_secs, model.tick)
		slot = sync_slot(model.win)
		scale_w = match scale_text(model) {
			Ok(t) => measure(t, sync_size, Data) + scale_gap
			Err(_) => 0.0
		}
		room = slot.x + slot.w - Theme.chip_px - sync_text_x - scale_w
		# the middle dot stands in the middle of three spaces
		full = if (c.extra == "") c.text else "${c.text}   ${c.extra}"
		text = fit_words(measure, full, room)
		tw = measure(text, sync_size, Prose)
		cy = slot.y + slot.h / 2.0
		space = measure(" ", sync_size, Prose)
		mid = if (c.extra != "" and text == full) Ok({ x: sync_text_x + measure("${c.text} ", sync_size, Prose) + Text.default_spacing + space / 2.0, y: cy }) else Err(NoMid)
		box = { x: slot.x, y: slot.y, w: F32.min(slot.w, sync_text_x + tw + Theme.chip_px - slot.x), h: slot.h }
		scale = scale_text(model).map_ok(|t| { text: t, x: box.x + box.w + scale_gap })
		{ box, slot, text, dot: { x: sync_x + Theme.chip_px + Theme.dot_end_r, y: cy }, mid, tone: c.tone, scale }
	}

	# words cut to a width: whole when they fit, else the longest opening
	# that fits with three dots after it, and the three dots alone at worst
	fit_words : Scene.Measure, Str, F32 -> Str
	fit_words = |measure, s, room|
		if (measure(s, sync_size, Prose) <= room) s else cut_words(measure, s, room)

	cut_words : Scene.Measure, Str, F32 -> Str
	cut_words = |measure, s, room| {
		shorter = Str.trim_end(Str.from_utf8_lossy(List.drop_last(Str.to_utf8(s), 1)))
		if (shorter == "") "..."
		else if (measure("${shorter}...", sync_size, Prose) <= room) "${shorter}..."
		else cut_words(measure, shorter, room)
	}

	sync_color : Sync.Tone -> Color.Rgba
	sync_color = |tone|
		match tone {
			Quiet => Theme.ink_muted
			Busy => Theme.ink
			Fresh => Theme.tsb_c
			Alarm => Theme.loss_c
		}

	# a run in flight breathes: its dot fades and brightens over two seconds
	# of the window's ticks
	sync_breath : U64 -> F32
	sync_breath = |tick| 0.5 - 0.5 * F32.cos(2.0 * Marks.pi * U64.to_f32(tick % 120) / 120.0)

	sync_marks : Ui.Model, Scene.Measure -> List(Marks.Shape)
	sync_marks = |model, measure| {
		s = sync_chip(model, measure)
		color = sync_color(s.tone)
		mid = match s.mid {
			Ok(p) => Marks.disc(p, sync_size * 0.1, color)
			Err(_) => []
		}
		dot_color = if (Sync.running(model.sync)) Marks.fade_in(color, Theme.a_focus, 0.35 + 0.65 * sync_breath(model.tick)) else color
		List.join([Marks.chip(s.box, color, Bool.False), Marks.dot(s.dot, End, dot_color), mid])
	}

	draw_sync! : Ui.Model, Draw.Frame => {}
	draw_sync! = |model, frame| Marks.draw!(frame, sync_marks(model, Scene.measure_of(model)))

	# One nav density: every pill carries its 12x12 vector mark beside its
	# label at every window width, since a tier that switched information
	# off by width would go dark for whole classes of displays at the 150%
	# default. The render and both hit tests read these, and at the minimum
	# window width the pills clear the title row's update chip.
	nav_pitch : F32
	nav_pitch = 76.0

	nav_width : F32
	nav_width = 70.0

	nav_top : F32
	nav_top = 30.0

	nav_h : F32
	nav_h = 24.0

	# the views the nav offers, left to right, and each pill's label
	nav_views : List(U8)
	nav_views = [0, 1, 2, 4, 9, 6, 8, 10]

	nav_name : U8 -> Str
	nav_name = |v|
		if (v == 0) "form"
		else if (v == 1) "power"
		else if (v == 2) "trace"
		else if (v == 4) "plan"
		else if (v == 9) "lifts"
		else if (v == 6) "weeks"
		else if (v == 8) "career"
		else if (v == 10) "map"
		else ""

	# the left edge of the i-th of n pills: the last pill ends on the
	# content's right edge
	nav_x : F32, U64, U64 -> F32
	nav_x = |win_w, n, i| Theme.right_edge(win_w) + (nav_pitch - nav_width) - U64.to_f32(n - i) * nav_pitch

	nav_pill : F32, U64, U64 -> Labels.Rect
	nav_pill = |win_w, n, i| { x: nav_x(win_w, n, i), y: nav_top, w: nav_width, h: nav_h }

	# the form board's legend: per line a swatch in its colour and its name
	# in the muted ink, on the row the other views put their titles in
	legend : List({ x : F32, c : Color.Rgba, name : Str })
	legend = [{ x: 36.0, c: Theme.ctl_c, name: "Fitness" }, { x: 128.0, c: Theme.atl_c, name: "Fatigue" }, { x: 226.0, c: Theme.tsb_c, name: "Form" }]

	# the legend names the lines a board draws, so a board with no day to draw
	# carries none
	legend_shown : Ui.Model -> Bool
	legend_shown = |model| model.view == 0 and !(List.is_empty(model.data))

	# the legend's swatches: a line's swatch before each name, its top on
	# the row the names are written on
	legend_marks : Ui.Model -> List(Marks.Shape)
	legend_marks = |model| if (legend_shown(model)) List.join(List.map(legend, |l| Marks.swatch_line(l.x, 77.0, l.c))) else []

	draw_legend! : Ui.Model, Draw.Frame => {}
	draw_legend! = |model, frame| Marks.draw!(frame, legend_marks(model))

	# The line a view writes where it would draw while the database holds no
	# activity at all: the first run is what fills every view, and R loads
	# what it wrote. A view whose own kind of session is missing names that
	# session instead.
	first_run_text : Str
	first_run_text = "no activities yet - run stride setup in a terminal to connect Strava, then press R"

	first_run : Ui.Model -> Bool
	first_run = |model| List.is_empty(model.career_sports)

	# The line of a view drawn from scored days while activities exist but
	# none is scored yet: a database filled by `stride import`, which does not
	# analyze, or synced before its first analyze. The series is empty exactly
	# then, since analyze carries it through today.
	no_scored_text : Str
	no_scored_text = "no scored day yet - run stride analyze in a terminal to score your activities, then press R"

	unscored : Ui.Model -> Bool
	unscored = |model| !(first_run(model)) and List.is_empty(model.data)

	# what a view that reads scored days writes when it has nothing to draw:
	# the first run, the analyze still owed, or the view's own missing kind
	empty_line : Ui.Model, Str -> Str
	empty_line = |model, own| if (first_run(model)) first_run_text else if (unscored(model)) no_scored_text else own

	# The note a view drawing load or fitness writes beside it when the
	# sessions it draws include approximated ones (Db.Filled): the engine
	# scored them at the athlete's usual load for the sport, or from an
	# unrated lift's heart rate scaled by the athlete's own ratings. Either
	# kind alone is named; both together are one count that names both
	# sources, the longest of the three notes at a count, so the note stays
	# one line. `word` names the sport on a view of one sport ("" on a view
	# of all of them). A view holding none writes nothing.
	filled_note : List(Db.Filled), Str -> Str
	filled_note = |filled, word| {
		what = if (word == "") "session" else "${word} session"
		n = List.len(filled)
		sessions = if (n == 1) "1 ${what}" else "${n.to_str()} ${what}s"
		scaled = List.len(List.keep_if(filled, |f| f.scaled))
		if n == 0 {
			""
		} else if scaled == 0 {
			"includes ${sessions} scored from your usual effort"
		} else if scaled == n {
			"includes ${sessions} scored from heart rate and your ratings"
		} else {
			"includes ${sessions} scored from your usual effort or ratings"
		}
	}

	# the filled sessions on or after `from` and on or before `to`, both
	# canonical days (YYYY-MM-DD); an empty bound is open
	filled_between : List(Db.Filled), Str, Str -> List(Db.Filled)
	filled_between = |filled, from, to|
		List.keep_if(filled, |f| (from == "" or day_key(f.day) >= day_key(from)) and (to == "" or day_key(f.day) <= day_key(to)))

	# a canonical day as a number that orders as the calendar does
	# (2026-11-12 is 20261112), 0 when the text is not one
	day_key : Str -> I64
	day_key = |s| I64.from_str(Str.replace_each(s, "-", "")) ?? 0

	# the recording badge's dot and the text beside it, by status
	rec_text : Ui.Model -> Try({ text : Str, at : Scene.Anchor, color : Color.Rgba, dot : Bool }, [Idle])
	rec_text = |model| {
		w = model.win.w
		match model.rec_status {
			Active(af) => Ok({ text: "rec ${U64.to_str(af.frames)}f   V stops", at: { x: w - 138.0, y: 58.0, align: Left }, color: Theme.alarm_c, dot: Bool.True })
			Finished(ff) => Ok({ text: "recording saved to captures/ (${U64.to_str(ff.bytes / 1024)}kb)", at: { x: w - 40.0, y: 58.0, align: Right }, color: Theme.tsb_c, dot: Bool.False })
			Failed(ff2) => {
				why = match ff2.reason {
					PathInvalid | PathEscapesOutputDir => "bad path"
					AlreadyRecording => "already recording"
					BudgetExceeded | OutOfMemory => "out of memory - try again shorter"
					WriteFailed => "could not write captures/"
					EncodeFailed | UnsupportedFormat => "encoder refused webm"
				}
				Ok({ text: "recording failed: ${why}   V retries", at: { x: w - 40.0, y: 58.0, align: Right }, color: Theme.alarm_c, dot: Bool.False })
			}
			Idle => Err(Idle)
		}
	}

	# The XP rail's column at the panel's left: the rail, and the word
	# "level" with the level number under its foot, all end before this x.
	# A view's text on the rail's rows starts a gap past it, so it never
	# reads as one line with the gauge's words.
	gauge_col_w : F32
	gauge_col_w = 48.0

	gauge_gap : F32
	gauge_gap = 12.0

	# the gauge's word "level" and a gap right of it: a mark on every view,
	# so no view's text runs into the word or reads as one line with it
	gauge_zone : { w : F32, h : F32 } -> Labels.Rect
	gauge_zone = |win| { x: 0.0, y: win.h - 52.0, w: 45.0, h: 13.0 }

	# the XP rail's level number under the rail's foot, when the athlete has
	# any hours at all; the word "level" above it names the gauge
	rail_level : Ui.Model -> Try(Str, [NoHours])
	rail_level = |model| {
		hours = Hud.total_hours(model.career_sports)
		if (hours <= 0) Err(NoHours) else Ok(I64.to_str(Hud.level_of(hours)))
	}

	# every chrome text as fixed labels; the nav labels belong inside their
	# pills, everything else inside the panel
	labels : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	labels = |model, measure| {
		win = model.win
		panel = Labels.panel(win)
		n = List.len(model.nav)
		title = Scene.fixed(measure, Scene.prepared(model.title, wordmark, 30.0, Prose, Theme.ink), { x: Theme.edge_l, y: 30.0, align: Left }, panel)
		sc = sync_chip(model, measure)
		sync = Scene.fixed(measure, Scene.prose(sc.text, sync_size, sync_color(sc.tone)), { x: sync_text_x, y: sc.slot.y + Theme.chip_py, align: Left }, sc.slot)
		scale = match sc.scale {
			Ok(s) => [Scene.fixed(measure, Scene.data(s.text, sync_size, Theme.ink_muted), { x: s.x, y: sc.slot.y + Theme.chip_py, align: Left }, sc.slot)]
			Err(_) => []
		}
		on_view = Weeks.group(Days.group(model.view))
		pills = List.map_with_index(
			model.nav,
			|nv, i| {
				pill = nav_pill(win.w, n, i)
				color = if (nv.v == on_view) Theme.ink else Theme.ink_muted
				# the label centres in the span right of the mark, not on the pill,
				# which would put it under the mark
				Scene.fixed(measure, Scene.prepared(nv.p, nav_name(nv.v), 13.0, Prose, color), { x: pill.x + 44.0, y: 35.0, align: Center }, pill)
			},
		)
		rec = match rec_text(model) {
			Ok(r) => [Scene.fixed(measure, Scene.data(r.text, 11.0, r.color), r.at, panel)]
			Err(_) => []
		}
		leg =
			if legend_shown(model) {
				List.map2(legend, [model.leg_fit, model.leg_fat, model.leg_form], |l, p| Scene.fixed(measure, Scene.prepared(p, l.name, 15.0, Prose, Theme.ink_muted), { x: l.x + 20.0, y: 70.0, align: Left }, panel))
			} else {
				[]
			}
		lvl = match rail_level(model) {
			Ok(t) => [Scene.fixed(measure, Scene.data("level", 9.0, Theme.ink_muted), { x: 23.0, y: win.h - 50.0, align: Center }, gauge_zone(win)), Scene.fixed(measure, Scene.data(t, 10.0, Theme.gold_c), { x: 23.0, y: win.h - 38.0, align: Center }, panel)]
			Err(_) => []
		}
		List.join([[title, sync], scale, pills, rec, leg, lvl])
	}

	# the boot splash's words, centred where they sit under the mark, and
	# all the splash shows when the mark is missing: the wordmark, the
	# loading line with its dots on the tick, and the note a slow load earns
	splash : Ui.Model, Scene.Measure, Str -> List(Labels.Placed(Scene.Item))
	splash = |model, measure, slow| {
		panel = Labels.panel(model.win)
		cx = model.win.w / 2.0
		cy = model.win.h / 2.0 - 30.0
		dots = if (model.tick % 90 < 30) "." else if (model.tick % 90 < 60) ".." else "..."
		line = |it, y| Scene.fixed(measure, it, { x: cx, y, align: Center }, panel)
		Labels.place(
			List.concat(
				[line(Scene.data(wordmark, 30.0, Theme.ink), cy + 124.0), line(Scene.data("loading your training story${dots}", 13.0, Theme.ink_muted), cy + 164.0)],
				if (slow == "") [] else [line(Scene.data(slow, 12.0, Theme.ink_muted), cy + 188.0)],
			),
			{ boxes: [], segs: [] },
		)
	}

	# the chrome text where main.roc draws it
	placed : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	placed = |model, measure| Labels.place(labels(model, measure), { boxes: [], segs: [] })

	# everything of the chrome a view label must keep off: its text and its
	# shapes
	boxes : Ui.Model, Scene.Measure -> List(Labels.Rect)
	boxes = |model, measure| List.concat(List.map(placed(model, measure), |p| p.box), shapes(model))

	# the chrome's shapes a view label must keep off: the nav pills, the
	# update chip's slot and the XP rail
	shapes : Ui.Model -> List(Labels.Rect)
	shapes = |model| List.map(marks(model), |m| m.box)

	# the same shapes as the gate holds a view's text off them
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		n = List.len(model.nav)
		pills = List.append(List.map_with_index(model.nav, |nv, i| { key: "the ${nav_name(nv.v)} pill", box: nav_pill(model.win.w, n, i) }), { key: "the update chip", box: sync_slot(model.win) })
		match Hud.rail_box(model) {
			Ok(b) => List.concat(pills, [{ key: "the XP rail", box: b }, { key: "the level gauge's word", box: gauge_zone(model.win) }])
			Err(_) => pills
		}
	}
}

expect Chrome.nav_x(980.0, 7, 0) == 980.0 - 34.0 - 7.0 * Chrome.nav_pitch and Chrome.nav_x(980.0, 7, 6) + Chrome.nav_width == Theme.right_edge(980.0)
expect List.all(Chrome.nav_views, |v| Chrome.nav_name(v) != "")

# the filled note: nothing for none, one session in the singular, more in
# the plural, the sport's word on a view of one sport, the usual effort and
# the scaled heart rate each alone, and both as one count naming both
expect {
	usual = |n| List.repeat({ sport: "Walk", day: "2026-11-10", scaled: False }, n)
	scaled = |n| List.repeat({ sport: "WeightTraining", day: "2026-11-10", scaled: True }, n)
	Chrome.filled_note([], "") == ""
		and Chrome.filled_note([], "walking") == ""
		and Chrome.filled_note(usual(1), "") == "includes 1 session scored from your usual effort"
		and Chrome.filled_note(usual(35), "") == "includes 35 sessions scored from your usual effort"
		and Chrome.filled_note(usual(34), "walking") == "includes 34 walking sessions scored from your usual effort"
		and Chrome.filled_note(scaled(1), "lifting") == "includes 1 lifting session scored from heart rate and your ratings"
		and Chrome.filled_note(scaled(12), "") == "includes 12 sessions scored from heart rate and your ratings"
		and Chrome.filled_note(List.concat(scaled(12), usual(1)), "") == "includes 13 sessions scored from your usual effort or ratings"
}

# filled sessions count between their bounds, both inclusive, and an empty
# bound is open
expect {
	f = [{ sport: "Walk", day: "2026-10-31", scaled: False }, { sport: "Walk", day: "2026-11-01", scaled: False }, { sport: "Hike", day: "2026-11-09", scaled: False }, { sport: "Walk", day: "2026-11-10", scaled: True }]
	n = |from, to| List.len(Chrome.filled_between(f, from, to))
	n("2026-11-01", "2026-11-09") == 2
		and n("2026-11-01", "") == 3
		and n("", "2026-11-01") == 2
		and n("", "") == 4
		and Chrome.filled_between([], "", "") == []
}
