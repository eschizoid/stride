import rr.Color
import rr.Draw
import rr.Text
import core.Say
import Days
import Db
import DisplayScale
import Hud
import Labels
import Marks
import NavIcons
import Pane
import Scene
import Sync
import StateCoach
import Theme
import Ui
import Weeks
import Wrap

Chrome :: [].{
	# the count of the notes a page too short for them leaves out, in the
	# place of the last of them
	more_notes : U64 -> Str
	more_notes = |n| if (n == 1) "1 more note - make the window taller" else "${U64.to_str(n)} more notes - make the window taller"

	# ── the text every view shares: the wordmark, the update chip, the coach
	# chip, the nav pills, the recording badge and the XP rail's level.
	# main.roc draws it before the view, from these definitions, and each
	# view registers the same boxes as fixed text and the pills and chips as
	# obstacles, so a view label can neither land on the chrome nor drift
	# from where the chrome is drawn.

	wordmark : Str
	wordmark = "Stride"

	# ── the update chip ─────────────────────────────────────────────────────
	# The window's sync (Sync), or a focus write that failed while no sync
	# runs (Sync.header), said in a small chip on the title row, right
	# of the wordmark: a dot in the chip's tone, then the words, and for a
	# run that brought new activities a drawn middle dot before their count.
	# The chip claims a fixed slot that ends a gap short of the first nav
	# pill, and its words are cut with three dots to the slot's room, so no
	# state's words can reach the pills at any window width; the chip itself
	# is as wide as its words.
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

	# the slot, centred on the title row; on a stacked title row it may run
	# to the content's right edge. With the coach panel's flag on it ends a
	# gap short of the coach chip instead.
	sync_slot : { w : F32, h : F32 }, Bool -> Labels.Rect
	sync_slot = |win, coach| {
		h = sync_size + 2.0 * Theme.chip_py
		end = if (coach) (coach_chip(win)).x - sync_gap else head_end(win.w)
		{ x: sync_x, y: nav_top + nav_h / 2.0 - h / 2.0, w: F32.max(0.0, F32.min(end - sync_x, sync_max_w)), h }
	}

	# where the title row's chips end: a gap short of the first nav pill, or
	# the content's right edge on a stacked title row
	head_end : F32 -> F32
	head_end = |win_w| if (stacked(win_w)) Theme.right_edge(win_w) else row_nav_x(win_w, List.len(nav_views), 0) - sync_gap

	# ── the coach chip ──────────────────────────────────────────────────────
	# With the coach panel's flag on, a chip on the title row opens and
	# closes the panel, as Ctrl+` does: right of the update chip's slot,
	# ending where the title row's chips end, so it sits beside the first
	# nav pill on one row and at the content's right edge on a stacked one.
	# It wears Lucide's whistle at its left, as a nav pill wears its tab's
	# icon, and its word centres in the room right of the whistle; it is as
	# wide as the whistle's span, its word and the pills' label margin, by
	# the pills' own rule (row_w). It is filled as the active nav pill is
	# while the panel is open, and the whistle and the word take the lit
	# pill's ink then. With the flag off it is not drawn and takes no room.
	coach_label : Str
	coach_label = "coach"

	# the word's width at sync_size in the wider of the window's two faces,
	# rounded up
	coach_label_w : F32
	coach_label_w = 32.0

	# the whistle's square, as tall as the word, and the span it takes at
	# the chip's left, its inset included
	coach_mark_side : F32
	coach_mark_side = sync_size

	coach_mark_w : F32
	coach_mark_w = nav_mark_x + coach_mark_side

	coach_w : F32
	coach_w = coach_mark_w + coach_label_w + label_pad

	coach_chip : { w : F32, h : F32 } -> Labels.Rect
	coach_chip = |win| {
		h = sync_size + 2.0 * Theme.chip_py
		{ x: head_end(win.w) - coach_w, y: nav_top + nav_h / 2.0 - h / 2.0, w: coach_w, h }
	}

	# the pointer, in the window's units, is on the coach chip
	on_coach_chip : { w : F32, h : F32 }, { x : F32, y : F32 } -> Bool
	on_coach_chip = |win, p| {
		c = coach_chip(win)
		p.x >= c.x and p.x <= c.x + c.w and p.y >= c.y and p.y <= c.y + c.h
	}

	# the chip's shape, lit while the panel is open
	coach_marks : Ui.Model -> List(Marks.Shape)
	coach_marks = |model| {
		lit = model.pane.open
		if (model.coach.on) Marks.chip(coach_chip(model.win), if (lit) Theme.on_c else Theme.ink_muted, lit) else []
	}

	# the chip as a mark a label keeps off, while it is drawn
	coach_mark : Ui.Model -> List(Labels.Mark)
	coach_mark = |model| if (model.coach.on) [{ key: "the coach chip", box: coach_chip(model.win) }] else []

	# the whistle the chip wears while it is drawn: its file, its square,
	# inset at the chip's left and centred on its height, and its ink
	coach_icon : Ui.Model -> Try({ file : Str, box : Labels.Rect, ink : Color.Rgba }, [Hidden])
	coach_icon = |model| {
		c = coach_chip(model.win)
		box = { x: c.x + nav_mark_x, y: c.y + (c.h - coach_mark_side) / 2.0, w: coach_mark_side, h: coach_mark_side }
		if (model.coach.on) Ok({ file: NavIcons.whistle_file, box, ink: NavIcons.nav_ink(model.pane.open) }) else Err(Hidden)
	}

	# the whistle, tinted in its ink; one that did not load draws none and
	# leaves the word standing
	coach_icon! : Ui.Model, Draw.Frame => {}
	coach_icon! = |model, frame|
		match coach_icon(model) {
			Ok(w) =>
				match List.find_first(model.icons, |i| i.name == w.file) {
					Ok(i) => Marks.icon!(frame, i.tex, w.box, w.ink)
					Err(_) => {}
				}
			Err(_) => {}
		}

	# the chip's word, centred right of the whistle, in the ink while the
	# panel is open
	coach_text : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	coach_text = |model, measure| {
		c = coach_chip(model.win)
		color = NavIcons.nav_ink(model.pane.open)
		if (model.coach.on) [Scene.fixed(measure, Scene.prose(coach_label, sync_size, color), { x: c.x + (coach_mark_w + c.w) / 2.0, y: c.y + Theme.chip_py, align: Center }, c)] else []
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
		c = Sync.with_publish(Sync.with_layout(Sync.header(model.sync, model.focus_err, model.last_sync, model.now_secs, model.tick), model.sync, model.focus_err, model.pane_save.err), model.sync, model.focus_err, model.publish.err)
		slot = sync_slot(model.win, model.coach.on)
		scale_w = match scale_text(model) {
			Ok(t) => measure(t, sync_size, Data) + scale_gap
			Err(_) => 0.0
		}
		room = slot.x + slot.w - Theme.chip_px - sync_text_x - scale_w
		text = fit_words(measure, joined(c.text, c.extra), room)
		tw = measure(text, sync_size, Prose)
		cy = slot.y + slot.h / 2.0
		mid = mid_dot(measure, sync_text_x, cy, c.text, c.extra, text)
		box = { x: slot.x, y: slot.y, w: F32.min(slot.w, sync_text_x + tw + Theme.chip_px - slot.x), h: slot.h }
		scale = scale_text(model).map_ok(|t| { text: t, x: box.x + box.w + scale_gap })
		{ box, slot, text, dot: { x: sync_x + Theme.chip_px + Theme.dot_end_r, y: cy }, mid, tone: c.tone, scale }
	}

	# Two parts of a chip's words, joined as the update chip and the coach
	# panel's pill join them: a drawn middle dot stands in the middle of
	# three spaces between them.
	joined : Str, Str -> Str
	joined = |head, tail| if (tail == "") head else "${head}   ${tail}"

	# where that dot is drawn, for words that start at x on a line centred
	# at cy, while the words shown are the whole of them; none when the
	# words have no tail or were cut before it
	mid_dot : Scene.Measure, F32, F32, Str, Str, Str -> Try(Labels.Pt, [NoMid])
	mid_dot = |measure, x, cy, head, tail, shown|
		if tail != "" and shown == joined(head, tail) {
			Ok({ x: x + measure("${head} ", sync_size, Prose) + Text.default_spacing + measure(" ", sync_size, Prose) / 2.0, y: cy })
		} else {
			Err(NoMid)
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

	# A status chip in the header rows, the one look for every chip that
	# shows state rather than a choice: the update chip, the form board's
	# verdict, and the career view's level and streak, each tinted in its
	# tone's colour (docs/viz.md, "Boxes").
	status_chip : Labels.Rect, Color.Rgba -> List(Marks.Shape)
	status_chip = |b, color| Marks.chip(b, color, Bool.False)

	sync_marks : Ui.Model, Scene.Measure -> List(Marks.Shape)
	sync_marks = |model, measure| {
		s = sync_chip(model, measure)
		color = sync_color(s.tone)
		mid = match s.mid {
			Ok(p) => Marks.disc(p, sync_size * 0.1, color)
			Err(_) => []
		}
		dot_color = if (Sync.running(model.sync)) Marks.fade_in(color, Theme.a_focus, 0.35 + 0.65 * sync_breath(model.tick)) else color
		List.join([status_chip(s.box, color), Marks.dot(s.dot, End, dot_color), mid])
	}

	# the update chip's shapes and the coach chip's, and the coach chip's
	# whistle over its fill
	draw_sync! : Ui.Model, Draw.Frame => {}
	draw_sync! = |model, frame| {
		Marks.draw!(frame, List.concat(sync_marks(model, Scene.measure_of(model)), coach_marks(model)))
		coach_icon!(model, frame)
	}

	# The pills' geometry, which the render and both hit tests read. A pill
	# on the title row is as wide as its own label beside its icon (label_w),
	# so at the minimum window width the pills leave the title row's update
	# chip room for its longest words whole (the gate's chip and label
	# expects hold both). A stacked row shares the content's width evenly.
	nav_gap : F32
	nav_gap = 4.0

	# a label's width at nav_label_size in the wider of the window's two
	# faces, rounded up
	label_w : U8 -> F32
	label_w = |v|
		if (v == 0) 26.0
		else if (v == 4) 24.0
		else if (v == 6) 35.0
		else if (v == 2) 33.0
		else if (v == 10) 22.0
		else if (v == 1) 35.0
		else if (v == 9) 24.0
		else if (v == 8) 42.0
		else if (v == 14) 37.0
		else 48.0

	# the room the widest label takes right of the icon
	label_room : F32
	label_room = List.fold(nav_views, 0.0, |acc, v| F32.max(acc, label_w(v)))

	# the margin right of a label in its pill
	label_pad : F32
	label_pad = 6.0

	# a pill's width on the title row
	row_w : U8 -> F32
	row_w = |v| nav_mark_w + label_w(v) + label_pad

	# the title row's pills and the gaps between them, end to end
	row_span : F32
	row_span = List.fold(nav_views, 0.0, |acc, v| acc + row_w(v) + nav_gap) - nav_gap

	nav_top : F32
	nav_top = 30.0

	nav_h : F32
	nav_h = 24.0

	# the span a pill's mark takes at its left, inset included: the mark
	# stands nav_mark_x in, and the label centres in the rest
	nav_mark_w : F32
	nav_mark_w = 17.0

	nav_mark_x : F32
	nav_mark_x = 4.0

	# a pill label's size, at which the widest label in the built-in face
	# fits beside the mark on a stacked row as narrow as the coach panel
	# leaves the views
	nav_label_size : F32
	nav_label_size = 12.0

	# ── the stacked title row ───────────────────────────────────────────────
	# A window too narrow to hold the wordmark, the update chip and the
	# pills on one row, as the views are beside the coach panel, gives the
	# pills a row of their own under the wordmark, spread across the
	# content's width, and moves the views down by stack_shift. A view is
	# handed the window below the wordmark's row, so on its top row it finds
	# the pills where a wide window has them, and the wordmark and the chip
	# are the strip's, drawn above it (strip_placed).
	#
	# The title row stacks when the chip's slot would hold less than
	# sync_min_w beside the pills.
	sync_min_w : F32
	sync_min_w = 100.0

	stack_shift : F32
	stack_shift = 34.0

	stacked : F32 -> Bool
	stacked = |win_w| row_nav_x(win_w, List.len(nav_views), 0) - sync_gap - sync_x < sync_min_w

	# the views the nav offers, left to right, and each pill's label
	nav_views : List(U8)
	nav_views = [0, 4, 6, 2, 10, 1, 9, 8, 14, 15]

	# the pill TAB opens from a view, by its label: the next view in TAB's
	# order (Days.next_view), so every footer names where TAB goes
	tab_word : U8 -> Str
	tab_word = |v| nav_name(Days.next_view(v))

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
		else if (v == 14) "health"
		else if (v == 15) "settings"
		else ""

	# the left edge of the i-th pill on the title row: the last pill ends on
	# the content's right edge
	row_nav_x : F32, U64, U64 -> F32
	row_nav_x = |win_w, _n, i| Theme.right_edge(win_w) - row_span + List.fold(List.take_first(nav_views, i), 0.0, |acc, v| acc + row_w(v) + nav_gap)

	# a stacked row's pitch: n pills and the gaps between them span the
	# content's width exactly
	stack_pitch : F32, U64 -> F32
	stack_pitch = |win_w, n| (Theme.right_edge(win_w) - Theme.edge_l + nav_gap) / U64.to_f32(U64.max(1, n))

	# the left edge of the i-th of n pills
	nav_x : F32, U64, U64 -> F32
	nav_x = |win_w, n, i| if (stacked(win_w)) Theme.edge_l + U64.to_f32(i) * stack_pitch(win_w, n) else row_nav_x(win_w, n, i)

	# the i-th pill's width: its own on the title row, or a stacked row's share
	nav_w : F32, U64, U64 -> F32
	nav_w = |win_w, n, i| if (stacked(win_w)) stack_pitch(win_w, n) - nav_gap else row_w((List.get(nav_views, i)) ?? 15)

	nav_pill : F32, U64, U64 -> Labels.Rect
	nav_pill = |win_w, n, i| { x: nav_x(win_w, n, i), y: nav_top, w: nav_w(win_w, n, i), h: nav_h }

	# A Narrow view's tab bar (Theme.width) holds each pill's icon alone,
	# centred, and writes no label: the icon is the tab, as on a phone's tab
	# bar. So does a stacked row whose pills are too narrow for the widest
	# label beside the icon. A wider view's pills carry their labels.
	labelled : F32, U64 -> Bool
	labelled = |win_w, n| !(Theme.narrow(win_w)) and (!(stacked(win_w)) or stack_pitch(win_w, n) - nav_gap - nav_mark_w - label_pad >= label_room)

	# the icon's square, and its top, centred on the pill's height
	nav_mark_side : F32
	nav_mark_side = 13.0

	nav_mark_y : F32
	nav_mark_y = nav_top + (nav_h - nav_mark_side) / 2.0

	# A tab's icon in its pill, tinted in the ink its pill hands it
	# (NavIcons.nav_ink); a tab whose icon did not load draws none.
	nav_icon! : Ui.Model, Draw.Frame, U8, Labels.Rect, Bool => {}
	nav_icon! = |model, frame, v, pill, on|
		match List.find_first(model.icons, |i| i.name == NavIcons.nav_file(v)) {
			Ok(i) => Marks.icon!(frame, i.tex, { x: mark_x(model.win.w, List.len(model.nav), pill), y: nav_mark_y, w: nav_mark_side, h: nav_mark_side }, NavIcons.nav_ink(on))
			Err(_) => {}
		}

	# where a pill's mark stands: its inset from the pill's left edge, or
	# centred in a pill that holds it alone
	mark_x : F32, U64, Labels.Rect -> F32
	mark_x = |win_w, n, pill| if (labelled(win_w, n)) pill.x + nav_mark_x else pill.x + (pill.w - (nav_mark_w - nav_mark_x)) / 2.0

	# The line a view writes where it would draw while the database holds no
	# activity at all: the first run is what fills every view, the coach
	# running it beside a coach agent and a terminal without one, and U syncs
	# and reloads whether or not that first run already synced. A view whose
	# own kind of session is missing names that session instead.
	first_run_text : Bool -> Str
	first_run_text = |agent| Say.coach_or(agent, "no activities yet - ask the coach to connect Strava, then press U to sync", "no activities yet - `stride setup`, then press U to sync")

	first_run : Ui.Model -> Bool
	first_run = |model| List.is_empty(model.career_sports)

	# The line of a view drawn from scored days while activities exist but
	# none is scored yet: a database filled by `stride import`, which does not
	# analyze, or synced before its first analyze. The series is empty exactly
	# then, since analyze carries it through today.
	no_scored_text : Bool -> Str
	no_scored_text = |agent| Say.coach_or(agent, "no scored day yet - ask the coach to score your activities, then press R", "no scored day yet - `stride analyze`, then press R")

	unscored : Ui.Model -> Bool
	unscored = |model| !(first_run(model)) and List.is_empty(model.data)

	# Whether a coach agent can answer what a sentence asks of it: the panel
	# offered and the agent config coach_agent picks found on the PATH, never
	# the shell (StateCoach.answers). Every sentence that names the coach
	# reads this; the coach chip and the panel keep their own rule (core
	# Bus.coach_offered).
	answers : Ui.Model -> Bool
	answers = |model| StateCoach.answers(model.coach, (List.first(List.keep_if(model.settings.stored.values, |v| v.key == "coach_agent"))).map_ok(|v| v.value) ?? "")

	# what a view that reads scored days writes when it has nothing to draw:
	# the first run, the analyze still owed, or the view's own missing kind
	empty_line : Ui.Model, Str -> Str
	empty_line = |model, own| if (first_run(model)) first_run_text(answers(model)) else if (unscored(model)) no_scored_text(answers(model)) else own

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
			"includes ${sessions} scored from your usual load for the sport"
		} else if scaled == n {
			"includes ${sessions} scored from heart rate and your ratings"
		} else {
			"includes ${sessions} scored from your usual load for the sport, or from your ratings"
		}
	}

	# the filled sessions on or after `from` and on or before `to`, both
	# canonical days (YYYY-MM-DD); an empty bound is open
	filled_between : List(Db.Filled), Str, Str -> List(Db.Filled)
	filled_between = |filled, from, to|
		List.keep_if(filled, |f| (from == "" or day_key(f.day) >= day_key(from)) and (to == "" or day_key(f.day) <= day_key(to)))

	# The label of a seeded start (ADR 0029, Db.load_seed!) on a view whose
	# earliest day shown is `back` days before the series' today: where the
	# engine started fitness and fatigue, while the seed still moves that
	# day's numbers (under 90 days from the history's first day, the rule
	# the engine's screens label by). A start from zero writes none.
	seed_note : Db.Seed, I64 -> Str
	seed_note = |seed, back|
		if seed.seed > 0.0 and seed.age - back < 90 {
			Say.history_start(seed.first, Db.reading(F64.to_f32_wrap(seed.seed)))
		} else {
			""
		}

	# a canonical day as a number that orders as the calendar does
	# (2026-11-12 is 20261112), 0 when the text is not one
	day_key : Str -> I64
	day_key = |s| I64.from_str(Str.replace_each(s, "-", "")) ?? 0

	# how long the S or V key's note stays in the badge's place: six
	# seconds of the window's sixty ticks a second (an expect in Captures
	# holds the two together)
	note_ticks : U64
	note_ticks = 360

	# the recording badge's dot and the text beside it: a running recording
	# first, then the S or V key's note while it is fresh, then how the last
	# recording ended. The running recording's badge stands at the footer's
	# right end, ending on the content's right edge, its dot rec_dot_room
	# short of its words, and the footer's hints end foot_gap short of the
	# dot (foot_end); the notes stand under the title row's right end.
	rec_text : Ui.Model, Scene.Measure -> Try({ text : Str, at : Scene.Anchor, color : Color.Rgba, dot : Bool }, [Idle])
	rec_text = |model, measure| {
		w = model.win.w
		note = model.key_note
		fresh = note.text != "" and model.tick >= note.at and model.tick - note.at < note_ticks
		match model.rec_status {
			Active(af) => {
				text = rec_words(af.frames)
				Ok({ text, at: { x: Theme.right_edge(w) - measure(text, rec_size, Data), y: model.win.h - foot_rise + 1.0, align: Left }, color: Theme.alarm_c, dot: Bool.True })
			}
			_ if fresh => Ok({ text: note.text, at: { x: w - 40.0, y: 58.0, align: Right }, color: if (note.bad) Theme.alarm_c else Theme.tsb_c, dot: Bool.False })
			Finished(ff) => Ok({ text: "recording saved to captures/ (${U64.to_str(ff.bytes / 1024)}kb)", at: { x: w - 40.0, y: 58.0, align: Right }, color: Theme.tsb_c, dot: Bool.False })
			Failed(ff2) => {
				why = match ff2.reason {
					PathInvalid | PathEscapesOutputDir => "bad path"
					AlreadyRecording => "already recording"
					BudgetExceeded | OutOfMemory => "out of memory - try again shorter"
					WriteFailed => "could not write captures/"
					EncodeFailed | UnsupportedFormat => "the encoder refused the recording"
				}
				Ok({ text: "recording failed: ${why}   V retries", at: { x: w - 40.0, y: 58.0, align: Right }, color: Theme.alarm_c, dot: Bool.False })
			}
			Idle => Err(Idle)
		}
	}

	# a running recording's words: the time filmed, minutes and seconds,
	# and the key that stops it, "recording 0:02 - V stops"; a recording
	# films rec_fps frames to a second of its file
	rec_words : U64 -> Str
	rec_words = |frames| {
		secs = frames // U32.to_u64(rec_fps)
		ss = secs % 60
		"recording ${U64.to_str(secs // 60)}:${if (ss < 10) "0" else ""}${U64.to_str(ss)} - V stops"
	}

	# the frames a recording films to a second of its file (Captures)
	rec_fps : U32
	rec_fps = 30

	# whether a recording runs
	recording : Ui.Model -> Bool
	recording = |model|
		match model.rec_status {
			Active(_) => Bool.True
			_ => Bool.False
		}

	rec_size : F32
	rec_size = 11.0

	# the room left of the badge's words its dot takes: its centre 10 short
	# of them, its radius 4
	rec_dot_room : F32
	rec_dot_room = 14.0

	# where the footer's hints, and a note a view writes at the footer's
	# right, end: the content's right edge, or foot_gap short of a running
	# recording's badge
	foot_end : Ui.Model, Scene.Measure -> F32
	foot_end = |model, measure|
		match model.rec_status {
			Active(af) => Theme.right_edge(model.win.w) - measure(rec_words(af.frames), rec_size, Data) - rec_dot_room - foot_gap
			_ => Theme.right_edge(model.win.w)
		}

	# The XP rail's column at the panel's left: the rail and the level
	# number under its foot both end before this x.
	# A view's text on the rail's rows starts a gap past it, so it never
	# reads as one line with the gauge's words.
	gauge_col_w : F32
	gauge_col_w = 48.0

	gauge_gap : F32
	gauge_gap = 12.0

	# the gauge's foot and a gap right of it: a mark on every view, so no
	# view's text runs into the level number or reads as one line with it
	gauge_zone : { w : F32, h : F32 } -> Labels.Rect
	gauge_zone = |win| { x: 0.0, y: win.h - 52.0, w: 45.0, h: 13.0 }

	# the XP rail's level number under the rail's foot, when the athlete has
	# any hours at all
	rail_level : Ui.Model -> Try(Str, [NoHours])
	rail_level = |model| {
		hours = Hud.total_hours(model.career_sports)
		if (hours <= 0) Err(NoHours) else Ok(I64.to_str(Hud.level_of(hours)))
	}

	# the title row's words: the wordmark, the update chip's words, the
	# scale beside the chip while it shows, and the coach chip's word while
	# the coach panel's flag is on
	head_labels : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	head_labels = |model, measure| {
		panel = Labels.panel(model.win)
		title = Scene.fixed(measure, Scene.prepared(model.title, wordmark, 30.0, Prose, Theme.ink), { x: Theme.edge_l, y: 30.0, align: Left }, panel)
		sc = sync_chip(model, measure)
		sync = Scene.fixed(measure, Scene.prose(sc.text, sync_size, sync_color(sc.tone)), { x: sync_text_x, y: sc.slot.y + Theme.chip_py, align: Left }, sc.slot)
		scale = match sc.scale {
			Ok(s) => [Scene.fixed(measure, Scene.data(s.text, sync_size, Theme.ink_muted), { x: s.x, y: sc.slot.y + Theme.chip_py, align: Left }, sc.slot)]
			Err(_) => []
		}
		List.join([[title, sync], scale, coach_text(model, measure)])
	}

	# the stacked title row's words where main.roc draws them, above the
	# view, on the window's own rows
	strip_placed : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	strip_placed = |model, measure| Labels.place(head_labels(model, measure), { boxes: [], segs: [] })

	# the strip's shape its words keep off: the update chip's slot
	strip_marks : Ui.Model -> List(Labels.Mark)
	strip_marks = |model| List.concat([{ key: "the update chip", box: sync_slot(model.win, model.coach.on) }], coach_mark(model))

	# the title row's words where main.roc draws them: the view's own top
	# row, or the strip above a stacked one
	head_placed : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	head_placed = |model, measure| if (stacked(model.win.w)) strip_placed(model, measure) else placed(model, measure)

	# every chrome text a view sees, as fixed labels; the nav labels belong
	# inside their pills, everything else inside the panel. A stacked title
	# row's words are the strip's, drawn above the view.
	labels : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	labels = |model, measure| {
		win = model.win
		panel = Labels.panel(win)
		n = List.len(model.nav)
		head = if (stacked(win.w)) [] else head_labels(model, measure)
		on_view = Weeks.group(Days.group(model.view))
		# the label centres in the span right of the mark, not on the pill,
		# which would put it under the mark; a pill too narrow for both
		# writes none (labelled)
		nav_labels =
			if (labelled(win.w, n)) (
				List.map_with_index(
					model.nav,
					|nv, i| {
						pill = nav_pill(win.w, n, i)
						color = if (nv.v == on_view) Theme.ink else Theme.ink_muted
						Scene.fixed(measure, Scene.prepared(nv.p, nav_name(nv.v), nav_label_size, Prose, color), { x: pill.x + (nav_mark_w + pill.w) / 2.0, y: 36.0, align: Center }, pill)
					},
				)
			)
			else []
		rec = match rec_text(model, measure) {
			Ok(r) => [Scene.fixed(measure, Scene.data(r.text, 11.0, r.color), r.at, panel)]
			Err(_) => []
		}
		lvl = match rail_level(model) {
			Ok(t) => {
				# the number alone, centred on the meter, held 4 inside the pane
				hw = measure(t, 10.0, Data) / 2.0
				cx = F32.max(Hud.meter_x, panel.x + 4.0 + hw)
				[Scene.fixed(measure, Scene.data(t, 10.0, Theme.gold_c), { x: cx, y: win.h - 38.0, align: Center }, panel)]
			}
			Err(_) => []
		}
		List.join([head, nav_labels, rec, lvl])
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

	# The tabs as the nav draws them: each tab's view and its pill, left to
	# right. The render draws these, the clicks and the hover test them
	# (tab_at), and the health tab's dot stands on one of them, so a dot, a
	# pill and a click can never disagree about where a tab is.
	pills : F32, List({ p : Text.Prepared, v : U8 }) -> List({ v : U8, box : Labels.Rect })
	pills = |win_w, nav| List.map_with_index(nav, |nv, i| { v: nv.v, box: nav_pill(win_w, List.len(nav), i) })

	# the tab whose pill holds a point, in the views' units
	tab_at : F32, List({ p : Text.Prepared, v : U8 }), { x : F32, y : F32 } -> Try(U8, [NoTab])
	tab_at = |win_w, nav, pt|
		match List.find_first(pills(win_w, nav), |t| pt.x >= t.box.x and pt.x <= t.box.x + t.box.w and pt.y >= t.box.y and pt.y <= t.box.y + t.box.h) {
			Ok(t) => Ok(t.v)
			Err(_) => Err(NoTab)
		}

	# The health tab's gold dot, while doctor found an area to check
	# (Db.health_flagged): on the top right corner of the health tab's
	# pill, centred on its top edge, found among the pills the nav draws,
	# so where no health pill is drawn there is no dot.
	health_dot : Ui.Model -> Try(Labels.Rect, [Clear])
	health_dot = |model|
		if Db.health_flagged(model.health.read) {
			match List.find_first(pills(model.win.w, model.nav), |t| t.v == 14) {
				Ok(t) => Ok(corner_dot(t.box))
				Err(_) => Err(Clear)
			}
		} else {
			Err(Clear)
		}

	# a dot of dot_r centred on a pill's top edge, dot_in from its right end
	corner_dot : Labels.Rect -> Labels.Rect
	corner_dot = |pill| { x: pill.x + pill.w - dot_in - dot_r, y: pill.y - dot_r, w: 2.0 * dot_r, h: 2.0 * dot_r }

	dot_r : F32
	dot_r = 3.0

	dot_in : F32
	dot_in = 4.0

	# the same shapes as the gate holds a view's text off them
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		chip = if (stacked(model.win.w)) [] else List.concat([{ key: "the update chip", box: sync_slot(model.win, model.coach.on) }], coach_mark(model))
		dot = List.keep_oks([health_dot(model)], |r| r.map_ok(|b| { key: "the health tab's dot", box: b }))
		tabs = List.join([List.map(pills(model.win.w, model.nav), |t| { key: "the ${nav_name(t.v)} pill", box: t.box }), dot, chip])
		match Hud.rail_box(model) {
			Ok(b) => List.concat(tabs, [{ key: "the XP rail", box: b }, { key: "the level gauge's word", box: gauge_zone(model.win) }])
			Err(_) => tabs
		}
	}

	# ── the title row ──────────────────────────────────────────────────────
	# Every view's title row, under the wordmark, in one order: the view's
	# lead from the content's left edge, in the prose face at
	# Theme.lead_size, muted, and the view's controls right-aligned to end on
	# the content's right edge, in the view's order left to right, group_gap
	# apart, a status pill the last. Where the lead and the controls,
	# group_gap apart, fit between the content's edges the row is one line,
	# the controls at chip_top. Where they do not, the lead takes the line
	# alone, wrapping at a word where it is wider than the content, and the
	# controls take the line under it, row_gap below, as many to a line as
	# the content holds, each line right-aligned (ys gives each control's
	# top); everything under the row moves down by the row's `drop`.
	TitleRow : { lead : List(Str), size : F32, lead_y : F32, xs : List(F32), ys : List(F32), y : F32, drop : F32 }

	# the lead line's top, centred on the chip row
	lead_top : F32 -> F32
	lead_top = |ww| Theme.chip_top + (Theme.chip_bottom - Theme.chip_top - Theme.lead_size(ww)) / 2.0

	title_row : Scene.Measure, F32, Str, List(F32) -> TitleRow
	title_row = |measure, ww, lead, ws| {
		size = Theme.lead_size(ww)
		n = List.len(ws)
		content = Theme.right_edge(ww) - Theme.edge_l
		total = List.fold(ws, 0.0, |a, w| a + w) + Theme.group_gap * U64.to_f32(U64.max(1, n) - 1)
		lead_w = if (Str.trim(lead) == "") 0.0 else measure(lead, size, Prose)
		beside = if (n == 0) 0.0 else total + (if (lead_w > 0.0) Theme.group_gap else 0.0)
		one = Theme.edge_l + lead_w + beside <= Theme.right_edge(ww)
		lines = if (one) (if (lead_w > 0.0) [Str.trim(lead)] else []) else Wrap.to_room(measure, lead, size, Prose, content)
		more = U64.to_f32(U64.max(1, List.len(lines)) - 1) * Theme.lead_pitch(ww)
		chips_h = Theme.chip_bottom - Theme.chip_top
		pitch = chips_h + Theme.row_gap
		top = if (one or List.is_empty(lines)) Theme.chip_top else Theme.chip_top + more + pitch
		# the controls in rows, each row as many as fit the content, in order
		rows = List.fold(
			ws,
			[],
			|acc, w|
				match List.last(acc) {
					Ok(r) if List.fold(r, 0.0, |a, x| a + x + Theme.group_gap) + w <= content => List.append(List.drop_last(acc, 1), List.append(r, w))
					_ => List.append(acc, [w])
				},
		)
		spots = List.join(
			List.map_with_index(
				rows,
				|r, k| {
					span = List.fold(r, 0.0, |a, w| a + w) + Theme.group_gap * U64.to_f32(U64.max(1, List.len(r)) - 1)
					y = top + U64.to_f32(k) * pitch
					(List.fold(r, { x: Theme.right_edge(ww) - span, out: [] }, |acc, w| { x: acc.x + w + Theme.group_gap, out: List.append(acc.out, { x: acc.x, y }) })).out
				},
			),
		)
		last_y = List.fold(spots, Theme.chip_top, |a, p| F32.max(a, p.y))
		drop = if (n == 0) more else last_y - Theme.chip_top
		{ lead: lines, size, lead_y: lead_top(ww), xs: List.map(spots, |p| p.x), ys: List.map(spots, |p| p.y), y: top, drop }
	}

	# The first of a lead's forms that shares one line with the controls
	# (title_row), "" where none does.
	lead_form : Scene.Measure, F32, List(Str), List(F32) -> Str
	lead_form = |measure, ww, forms, ws| (List.find_first(forms, |l| (title_row(measure, ww, l, ws)).drop == 0.0)) ?? ""

	# the row's lead as fixed text in `region`
	title_texts : Scene.Measure, F32, TitleRow, Labels.Rect -> List(Labels.Label(Scene.Item))
	title_texts = |measure, ww, row, region| List.map_with_index(row.lead, |l, i| Scene.fixed(measure, Scene.prose(l, row.size, Theme.ink_muted), { x: Theme.edge_l, y: row.lead_y + U64.to_f32(i) * Theme.lead_pitch(ww), align: Left }, region))

	# a chart's key row's names (Marks.key_row) as fixed text in `region`,
	# on the line from y
	key_texts : Scene.Measure, List(Marks.KeyItem), F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	key_texts = |measure, ks, _y, region| List.map(ks, |k| Scene.fixed(measure, Scene.prose(k.name, Marks.key_size, Theme.ink_muted), { x: k.text_x, y: k.y, align: Left }, region))

	# ── the footer ─────────────────────────────────────────────────────────
	# Every view's footer is one line in one form: each hint its key and its
	# action words one space apart ("TAB plan", "F sport"), the runs of
	# spaces a view writes closed up, drawn in the prose face at foot_size
	# and ink_faint from the content's left edge, foot_gap apart. The view's
	# own hints come first, then the coach panel's (coach_hints), then the
	# window's (window_keys). A line too wide for the content's edges drops
	# hints in drop_order, so no hint is drawn past the content's right edge
	# and no hint is cut. A key whose hint is not drawn still works. The
	# line's baseline stands at least 6 above the pane's inside foot.
	window_keys : List(Str)
	window_keys = ["R reload", "U update", "S screenshot", "V record", "G glow", "Ctrl +/- resize", "ESC quit"]

	# the separator between two hints in the text a view writes
	hint_sep : Str
	hint_sep = "   "

	foot_size : F32
	foot_size = 13

	# the room between two hints
	foot_gap : F32
	foot_gap = 14

	# the footer's baseline row, its distance above the window's foot
	foot_rise : F32
	foot_rise = 33

	# the panel's keys for the footer, by the panel's state
	coach_hints : Bool, Pane.State -> { own : Bool, keys : List(Str) }
	coach_hints = |on, pane|
		if !(on) {
			{ own: Bool.True, keys: [] }
		} else if Pane.coach_keys(pane) {
			{ own: Bool.False, keys: ["Ctrl+Tab or a click for the views", "Ctrl+` hide coach"] }
		} else if pane.open {
			{ own: Bool.True, keys: ["Ctrl+Tab coach", "Ctrl+` hide coach"] }
		} else {
			{ own: Bool.True, keys: ["Ctrl+` coach"] }
		}

	# a hint's words with the runs of spaces between them closed up, so
	# "R  reload" and "R reload" name the same key
	key_words : Str -> Str
	key_words = |g| Str.join_with(List.keep_if(Str.split_on(g, " "), |w| w != ""), " ")

	is_window_key : Str -> Bool
	is_window_key = |g| List.contains(window_keys, key_words(g))

	# the width the hints take drawn foot_gap apart
	foot_span : Scene.Measure, List(Str) -> F32
	foot_span = |measure, gs| List.fold(gs, 0.0, |a, g| a + measure(g, foot_size, Prose)) + foot_gap * U64.to_f32(U64.max(1, List.len(gs)) - 1)

	# the hints the footer draws in `room`, from the text a view writes
	foot_groups : Bool, Pane.State, Scene.Measure, F32, Str -> List(Str)
	foot_groups = |on, pane, measure, room, text| {
		groups = List.keep_if(List.map(Str.split_on(text, hint_sep), key_words), |g| g != "")
		c = coach_hints(on, pane)
		own = if (c.own) List.keep_if(groups, |g| !(is_window_key(g))) else []
		win = if (c.own) List.keep_if(groups, |g| is_window_key(g)) else []
		fit_groups(measure, room, own, c.keys, win)
	}

	fit_groups : Scene.Measure, F32, List(Str), List(Str), List(Str) -> List(Str)
	fit_groups = |measure, room, own, coach, win| {
		gs = List.join([own, coach, win])
		next = List.first(List.keep_if(drop_order(own, coach, win), |g| List.contains(gs, g)))
		if foot_span(measure, gs) <= room or List.is_empty(gs) {
			gs
		} else {
			match next {
				Ok(g) => fit_groups(measure, room, List.drop_if(own, |x| x == g), List.drop_if(coach, |x| x == g), List.drop_if(win, |x| x == g))
				Err(_) => gs
			}
		}
	}

	# The order hints leave a footer too wide for its room: the window's,
	# resizing first and quitting last (win_drops), then the view's TAB
	# hint, then the view's own from the end down to its first own_kept,
	# then the coach panel's from the end down to its first, then those
	# first own_kept from the end, and the coach panel's first key last. A
	# view's first hints are the ones it is read by, so they outlast the
	# panel's other keys; its first key moves between the panel and the
	# views, so it outlasts every hint.
	drop_order : List(Str), List(Str), List(Str) -> List(Str)
	drop_order = |own, coach, win| {
		tab = List.keep_if(own, |g| Str.starts_with(g, "TAB "))
		rest = List.drop_if(own, |g| Str.starts_with(g, "TAB "))
		List.join([List.keep_oks(win_drops, |d| List.find_first(win, |g| g == d)), tab, backwards(List.drop_first(rest, own_kept)), backwards(List.drop_first(coach, 1)), backwards(List.take_first(rest, own_kept)), List.take_first(coach, 1)])
	}

	# how many of a view's first hints outlast the coach panel's keys but
	# its first
	own_kept : U64
	own_kept = 3

	backwards : List(Str) -> List(Str)
	backwards = |xs| List.fold(xs, [], |acc, x| List.prepend(acc, x))

	win_drops : List(Str)
	win_drops = ["Ctrl +/- resize", "G glow", "V record", "S screenshot", "U update", "R reload", "ESC quit"]

	# One line of hints in `room` at a size and face, three spaces apart,
	# dropping from the ends of `win`, then `own`, as the footer does: the
	# coach panel's own key line beneath its terminal.
	fit_hint : Scene.Measure, F32, Scene.Face, F32, List(Str), List(Str), List(Str) -> Str
	fit_hint = |measure, size, face, room, own, coach, win| {
		line = Str.join_with(List.join([own, coach, win]), hint_sep)
		if measure(line, size, face) <= room {
			line
		} else if !(List.is_empty(win)) {
			fit_hint(measure, size, face, room, own, coach, List.drop_last(win, 1))
		} else if !(List.is_empty(own)) {
			fit_hint(measure, size, face, room, List.drop_last(own, 1), coach, win)
		} else {
			line
		}
	}

	# the footer's room: the content's width on the view's share
	# Whether the views have at least the room of the default window with
	# the coach panel open at the default split. There no chart hides and
	# no card gives way whole: plots keep a smaller least height instead
	# (hiding starts only on a smaller window).
	keeps_charts : { w : F32, h : F32 } -> Bool
	keeps_charts = |win| win.w >= 500.0 and win.h >= 566.0

	foot_room : { w : F32, h : F32 } -> F32
	foot_room = |win| Theme.right_edge(win.w) - Theme.edge_l

	# The footer as the view draws it: its hints from the content's left
	# edge, foot_gap apart, foot_rise above the window's foot.
	foot : Ui.Model, Scene.Measure, Str -> List(Labels.Label(Scene.Item))
	foot = |model, measure, text| foot_to(model, measure, text, Theme.right_edge(model.win.w))

	# the footer ending at `end`, short of the content's right edge where a
	# view writes a note at the right of the footer's row, and short of a
	# running recording's badge (foot_end), which names V, so the hints
	# leave out V's while it runs
	foot_to : Ui.Model, Scene.Measure, Str, F32 -> List(Labels.Label(Scene.Item))
	foot_to = |model, measure, text, end| {
		region = Labels.panel(model.win)
		y = model.win.h - foot_rise
		gs = foot_groups(model.coach.on, model.pane, measure, F32.min(end, foot_end(model, measure)) - Theme.edge_l, if (recording(model)) Str.join_with(List.drop_if(Str.split_on(text, hint_sep), |g| key_words(g) == "V record"), hint_sep) else text)
		(
			List.fold(
				gs,
				{ x: Theme.edge_l, out: [] },
				|acc, g| { x: acc.x + measure(g, foot_size, Prose) + foot_gap, out: List.append(acc.out, Scene.fixed(measure, Scene.prose(g, foot_size, Theme.ink_faint), { x: acc.x, y, align: Left }, region)) },
			)
		).out
	}
}

expect (Chrome.nav_x(980.0, 10, 0) - (Theme.right_edge(980.0) - Chrome.row_span)).abs() < 0.01 and (Chrome.nav_x(980.0, 10, 9) + Chrome.nav_w(980.0, 10, 9) - Theme.right_edge(980.0)).abs() < 0.01 and Chrome.label_room == 48.0
expect List.all(Chrome.nav_views, |v| Chrome.nav_name(v) != "")

# a narrow window stacks the title row: the pills span the content's width
# from its left edge, and the wordmark and the chip leave the view's text
# for the strip above it; a window as wide as the smallest keeps one row
expect {
	n = List.len(Chrome.nav_views)
	first = Chrome.nav_pill(632.0, n, 0)
	last = Chrome.nav_pill(632.0, n, n - 1)
	Chrome.stacked(632.0) and !(Chrome.stacked(980.0)) and !(Chrome.stacked(913.0))
		and first.x == Theme.edge_l and (last.x + last.w - Theme.right_edge(632.0)).abs() < 0.01 and first.w > 50.0
		and (Chrome.sync_slot({ w: 632.0, h: 566.0 }, Bool.False)).w == Chrome.sync_max_w
}

# The footer: the panel's keys after the view's own and before the
# window's; the coach's keyboard replaces the view's keys; a narrow room
# drops the window's keys, reload before quit, then the TAB hint, then the
# panel's keys but its first, then the view's first hints, and the panel's
# first key last, so the hints drawn always fit; a hint's runs of spaces
# close up.
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	text = "click a week   TAB career   R reload   ESC quit"
	at = |on, pane, room| Chrome.foot_groups(on, pane, m, room, text)
	open = { ..Pane.closed, open: Bool.True }
	fits = |room, gs| Chrome.foot_span(m, gs) <= room
	at(Bool.False, open, 1000.0) == ["click a week", "TAB career", "R reload", "ESC quit"]
		and at(Bool.True, Pane.closed, 1000.0) == ["click a week", "TAB career", "Ctrl+` coach", "R reload", "ESC quit"]
		and at(Bool.True, open, 1000.0) == ["click a week", "TAB career", "Ctrl+Tab coach", "Ctrl+` hide coach", "R reload", "ESC quit"]
		and at(Bool.True, open, 450.0) == ["click a week", "TAB career", "Ctrl+Tab coach", "Ctrl+` hide coach"]
		and at(Bool.True, open, 380.0) == ["click a week", "Ctrl+Tab coach", "Ctrl+` hide coach"]
		and at(Bool.True, open, 500.0) == ["click a week", "TAB career", "Ctrl+Tab coach", "Ctrl+` hide coach", "ESC quit"]
		and at(Bool.True, open, 250.0) == ["click a week", "Ctrl+Tab coach"]
		and at(Bool.True, open, 120.0) == ["Ctrl+Tab coach"]
		and List.all([120.0, 250.0, 450.0, 1000.0], |r| fits(r, at(Bool.True, open, r)))
		and at(Bool.True, { ..open, focus: Coach }, 1000.0) == ["Ctrl+Tab or a click for the views", "Ctrl+` hide coach"]
		and Chrome.foot_groups(Bool.False, Pane.closed, m, 1000.0, "click  finish drawing   F  sport") == ["click finish drawing", "F sport"]
		and Chrome.is_window_key("R  reload") and !(Chrome.is_window_key("TAB  map"))
}

# the filled note: nothing for none, one session in the singular, more in
# the plural, the sport's word on a view of one sport, the usual load for
# the sport and the scaled heart rate each alone, and both as one count
# naming both
expect {
	usual = |n| List.repeat({ sport: "Walk", day: "2026-11-10", scaled: False }, n)
	scaled = |n| List.repeat({ sport: "WeightTraining", day: "2026-11-10", scaled: True }, n)
	Chrome.filled_note([], "") == ""
		and Chrome.filled_note([], "walking") == ""
		and Chrome.filled_note(usual(1), "") == "includes 1 session scored from your usual load for the sport"
		and Chrome.filled_note(usual(35), "") == "includes 35 sessions scored from your usual load for the sport"
		and Chrome.filled_note(usual(34), "walking") == "includes 34 walking sessions scored from your usual load for the sport"
		and Chrome.filled_note(scaled(1), "lifting") == "includes 1 lifting session scored from heart rate and your ratings"
		and Chrome.filled_note(scaled(12), "") == "includes 12 sessions scored from heart rate and your ratings"
		and Chrome.filled_note(List.concat(scaled(12), usual(1)), "") == "includes 13 sessions scored from your usual load for the sport, or from your ratings"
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

# a Narrow view's tab bar writes no label and centres each icon in its
# pill, and so does a stacked bar too narrow for the labels; a wider
# stacked bar keeps them
expect {
	n = List.len(Chrome.nav_views)
	pill = Chrome.nav_pill(500.0, n, 0)
	!(Chrome.labelled(500.0, n)) and !(Chrome.labelled(745.0, n)) and Chrome.labelled(830.0, n) and Chrome.labelled(1470.0, n)
		and (Chrome.mark_x(500.0, n, pill) + (Chrome.nav_mark_w - Chrome.nav_mark_x) / 2.0 - (pill.x + pill.w / 2.0)).abs() < 0.01
}

# every tab the nav offers has a Lucide icon of its own
expect List.all(Chrome.nav_views, |v| NavIcons.nav_file(v) != "" and List.contains(NavIcons.tab_views, v)) and List.len(Chrome.nav_views) == List.len(NavIcons.tab_views)

# The title row: its controls end on the content's right edge group_gap
# apart, on the lead's line where both fit and on the line under it where
# they do not, everything under the row moving down by the drop; a lead
# alone that wraps drops the row by its lines past the first.
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	wide = Chrome.title_row(m, 1470.0, "abc", [100.0, 200.0])
	tight = Chrome.title_row(m, 400.0, "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", [100.0, 200.0])
	alone = Chrome.title_row(m, 400.0, "one two three four five six seven eight nine ten eleven twelve", [])
	wide.xs == [Theme.right_edge(1470.0) - 324.0, Theme.right_edge(1470.0) - 200.0] and wide.y == Theme.chip_top and wide.drop == 0.0 and wide.lead == ["abc"]
		and tight.y == Theme.chip_top + 36.0 and tight.drop == 36.0 and tight.xs == [Theme.right_edge(400.0) - 324.0, Theme.right_edge(400.0) - 200.0]
		and List.len(alone.lead) == 2 and alone.drop == Theme.lead_pitch(400.0) and alone.xs == []
}

# The shared helpers hold at their edges: a title row with no lead and no
# control drops nothing, a footer with no hint draws none, and an empty
# key row lays out no item
expect {
	m = |t, _size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * 6.0
	bare = Chrome.title_row(m, 980.0, "", [])
	bare.lead == [] and bare.drop == 0.0 and bare.xs == []
		and Chrome.foot_groups(Bool.False, Pane.closed, m, 900.0, "") == []
		and Marks.key_row(|t| m(t, 13.0, Prose), 0.0, 0.0, []) == []
}
