import rr.Color
import rr.Draw
import Days
import Db
import DisplayScale
import Hud
import Labels
import Marks
import Scene
import Theme
import Ui
import Weeks

Chrome :: [].{
	# ── the text every view shares: the wordmark, the scale chip, the nav
	# pills, the recording badge, the form board's legend and the XP rail's
	# level. main.roc draws it before the view, from these definitions, and
	# each view registers the same boxes as fixed text and the pills as
	# obstacles, so a view label can neither land on the chrome nor drift
	# from where the chrome is drawn.

	wordmark : Str
	wordmark = "Stride"

	# the scale chip shows the percent only once the athlete has moved it
	# off the default: at the default it is a plain affordance, and a
	# changed scale earns the number as feedback on the athlete's own choice
	scale_label : Ui.Model -> Str
	scale_label = |model| if (model.ui_percent == DisplayScale.default_percent) "Ctrl +/-  resize" else "${Db.fmt_i(model.ui_scale * 100.0)}%  Ctrl +/-"

	# One nav density: every pill carries its 12x12 vector mark beside its
	# label at every window width, since a tier that switched information
	# off by width would go dark for whole classes of displays at the 150%
	# default. The render and both hit tests read these, and at the minimum
	# window width the pills clear the title row's scale chip.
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

	# the left edge of the i-th of n pills, right-anchored to the window
	nav_x : F32, U64, U64 -> F32
	nav_x = |win_w, n, i| win_w - 36.0 - U64.to_f32(n - i) * nav_pitch

	nav_pill : F32, U64, U64 -> Labels.Rect
	nav_pill = |win_w, n, i| { x: nav_x(win_w, n, i), y: nav_top, w: nav_width, h: nav_h }

	# the form board's legend: a swatch and a name per line, on the row the
	# other views put their titles in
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
					_ => "unknown"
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
		title = Scene.fixed(measure, Scene.prepared(model.title, wordmark, 30.0, Prose, Theme.ink), { x: 34.0, y: 30.0, align: Left }, panel)
		scale = Scene.fixed(measure, Scene.data(scale_label(model), 11.0, Theme.ink_muted), { x: 152.0, y: 40.0, align: Left }, panel)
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
				List.map2(legend, [model.leg_fit, model.leg_fat, model.leg_form], |l, p| Scene.fixed(measure, Scene.prepared(p, l.name, 15.0, Prose, l.c), { x: l.x + 20.0, y: 70.0, align: Left }, panel))
			} else {
				[]
			}
		lvl = match rail_level(model) {
			Ok(t) => [Scene.fixed(measure, Scene.data("level", 9.0, Theme.ink_muted), { x: 23.0, y: win.h - 50.0, align: Center }, gauge_zone(win)), Scene.fixed(measure, Scene.data(t, 10.0, Theme.gold_c), { x: 23.0, y: win.h - 38.0, align: Center }, panel)]
			Err(_) => []
		}
		List.join([[title, scale], pills, rec, leg, lvl])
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

	# the chrome's shapes a view label must keep off: the nav pills and
	# the XP rail
	shapes : Ui.Model -> List(Labels.Rect)
	shapes = |model| List.map(marks(model), |m| m.box)

	# the same shapes as the gate holds a view's text off them
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		n = List.len(model.nav)
		pills = List.map_with_index(model.nav, |nv, i| { key: "the ${nav_name(nv.v)} pill", box: nav_pill(model.win.w, n, i) })
		match Hud.rail_box(model) {
			Ok(b) => List.concat(pills, [{ key: "the XP rail", box: b }, { key: "the level gauge's word", box: gauge_zone(model.win) }])
			Err(_) => pills
		}
	}
}

expect Chrome.nav_x(980.0, 7, 0) == 980.0 - 36.0 - 7.0 * Chrome.nav_pitch and Chrome.nav_x(980.0, 7, 6) == 980.0 - 36.0 - Chrome.nav_pitch
expect List.all(Chrome.nav_views, |v| Chrome.nav_name(v) != "")
