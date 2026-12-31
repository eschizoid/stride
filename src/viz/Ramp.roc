import rr.Color
import rr.Draw
import core.Fmt
import core.Load
import core.Say
import Chart
import Chrome
import Db
import Labels
import Marks
import Scene
import Theme
import Ui
import Wrap
import Weeks

Ramp :: [].{
	# The weeks tab's load mode: twelve Monday weeks, each bar the CTL that
	# week gained, its end (now, for the running week) less its start,
	# drawn from a zero line named "holds fitness": a gain grows up,
	# a loss grows down, every bar on one scale in CTL points, so equal
	# changes stand equal. A bar wears its verdict's meaning: no verdict
	# for a week that held or lost fitness, fitness for one that gained,
	# and gold for a fast build, a week whose four weeks gained more than
	# core Load.fast_build_limit a week on average, whatever its own change
	# (ADR 0031). The change is written bare at the bar's end in the ink;
	# the week's load sits under its date, as Weeks.load_text writes it:
	# unscored for a week whose sessions scored no load, never a 0. The
	# running week is faded, still filling in, with "so far" over it. A
	# week before the athlete's history, with no load and no CTL yet,
	# draws no bar and no change, and no load under its date unless it
	# held a session. The chart draws through the chart module.
	#
	# The figure sits in one card with its key, its note, the week in focus,
	# its scale and its two rows, and the two readings stand in tiles of
	# their own above it (docs/viz.md, "Boxes").

	pad : F32
	pad = 36.0

	# the figure's card: the content's two edges, from Weeks.load_card_top
	# to card_floor above the window's foot
	card_box : { w : F32, h : F32 } -> Labels.Rect
	card_box = |win| { x: Theme.edge_l, y: Weeks.load_card_top, w: Theme.right_edge(win.w) - Theme.edge_l, h: F32.max(0.0, win.h - Theme.card_floor - Weeks.load_card_top) }

	# the room inside the figure's card
	card_room : { w : F32, h : F32 } -> Labels.Rect
	card_room = |win| Marks.room(card_box(win))

	# where the slots run, right of the scale's gutter inside the card
	span : F32 -> Weeks.Span
	span = |win_w| Weeks.span(7, win_w)

	# The two readings' tiles, from the content's left edge, card_gap
	# apart: where fitness stands now, and what it gained since the week's
	# Monday; a tight window keeps the first. Each is as wide as its longer
	# line, card_pad either side, and no narrower than tile_min_w.
	tile_min_w : F32
	tile_min_w = 150.0

	Reading : { value : Str, color : Color.Rgba, caption : Str }

	readings : Ui.Model -> List(Reading)
	readings = |model| {
		last = newest(model)
		now = { value: Fmt.tenths(last.ctl10), color: Theme.ctl_c, caption: "fitness now" }
		[now, { value: change_text(last), color: verdict(last), caption: card_span(last) }]
	}

	tiles : Ui.Model, Scene.Measure -> List({ box : Labels.Rect, r : Reading })
	tiles = |model, measure|
		(
			List.fold(
				readings(model),
				{ x: Theme.edge_l, out: [] },
				|acc, r| {
					w = F32.max(tile_min_w, F32.max(measure(r.value, Weeks.tile_value, Data), measure(r.caption, Weeks.tile_caption, Data)) + 2.0 * Theme.card_pad)
					{ x: acc.x + w + Theme.card_gap, out: List.append(acc.out, { box: { x: acc.x, y: Weeks.tiles_top, w, h: Weeks.tile_h }, r }) }
				},
			)
		).out

	# the cards and the tiles the view draws, the one list it draws them
	# from and the gate judges: the tiles only once a week holds load
	boxes : Ui.Model, Scene.Measure -> List(Labels.Mark)
	boxes = |model, measure| {
		ts = if (charted(model)) List.map_with_index(tiles(model, measure), |t, i| Marks.tile("reading ${U64.to_str(i + 1)}", t.box)) else []
		List.append(ts, Marks.figure("load chart", card_box(model.win)))
	}

	# whether a week is a fast build: its four weeks' average, judged only
	# when those four weeks lie inside the history, read by the band core
	# Load gives every surface (ADR 0031)
	fast : Db.RampWeek -> Bool
	fast = |w|
		match w.four {
			Judged(avg) => Load.fast_build(avg)
			Unjudged => Bool.False
		}

	# the verdict a week earns, as the meaning its bar and chip wear: a
	# fast build wears gold, the colour this tab gives a week short of
	# 80/20, a state worth a look and not a warning; otherwise a week that
	# gained wears fitness, and a flat week is not a build, so it has no
	# verdict, like the weeks that lost fitness
	verdict_role : Db.RampWeek -> Chart.Role
	verdict_role = |w| if (fast(w)) Reward else if (delta10(w) > 0) Fitness else Neutral

	verdict : Db.RampWeek -> Color.Rgba
	verdict = |w| Chart.color(verdict_role(w))

	# the CTL a week gained, in tenths, rounded once from the unrounded
	# difference: the view's ramp, the number the card and the CLI print;
	# for a week that began from zero CTL, before history, its whole end
	delta10 : Db.RampWeek -> I64
	delta10 = |w| if (w.ctl_start <= 0.0) w.ctl10 else w.ramp10

	# the change as the chip and the card both write it, signed
	change_text : Db.RampWeek -> Str
	change_text = |w| Fmt.tenths_signed(delta10(w))

	# the card's caption names the span its change covers: a calendar week,
	# Monday on, in the words core.Load gives every span (`stride summary`
	# names its rolling week the same way), so two different spans never
	# share one label
	card_span : Db.RampWeek -> Str
	card_span = |w| "fitness ${Load.week_span(w.wk, Weeks.partial(w.days))}"

	# a week before the athlete's history: no load and no CTL yet
	before_history : Db.RampWeek -> Bool
	before_history = Weeks.before_history

	# the narrowest the scale may span, in CTL points, so a flat history
	# does not stretch a tenth of a point across the plot
	min_span : I64
	min_span = 4

	# The scale in whole CTL points and the step its ticks stand at: from
	# the lowest change of any week shown to the highest, rounded outward
	# and always holding zero; when that spans less than min_span, the side
	# the larger change sits on grows to it, gains taking a tie and a flat
	# history. Then the smallest of 1, 2 and 5 times a power of ten that cuts
	# the scale into at most scale_intervals, and the ends widened out to
	# its multiples, so the ticks above zero and below it stand one step
	# apart.
	Scale : { hi : I64, lo : I64, step : I64 }

	scale_of : List(Db.RampWeek) -> Scale
	scale_of = |weeks| {
		shown = List.keep_if(weeks, |w| !(before_history(w)))
		hi10 = List.fold(shown, 0, |a, w| if (delta10(w) > a) delta10(w) else a)
		lo10 = List.fold(shown, 0, |a, w| if (delta10(w) < a) delta10(w) else a)
		hi0 = (hi10 + 9) // 10
		lo0 = 0 - ((9 - lo10) // 10)
		short = min_span - (hi0 - lo0)
		hi = if (short > 0 and hi0 >= 0 - lo0) hi0 + short else hi0
		lo = if (short > 0 and hi0 < 0 - lo0) lo0 - short else lo0
		cut = |s| { hi: ((hi + s - 1) // s) * s, lo: 0 - (((0 - lo) + s - 1) // s) * s, step: s }
		fits = List.keep_if(scale_steps, |s| ((cut(s)).hi - (cut(s)).lo) // s <= scale_intervals)
		cut((List.first(fits)) ?? 1000)
	}

	# the steps the scale may count in, in CTL points
	scale_steps : List(I64)
	scale_steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]

	# the most intervals the scale is cut into, zero's included
	scale_intervals : I64
	scale_intervals = 4

	title_text : Str
	title_text = "weekly load, and how fast fitness climbs"

	short_text : Str
	short_text = "weekly load and fitness"

	# The lead on the switch's row: the title, else its short form, in the
	# first that shares the row with the switch; where neither does the
	# title opens the note row (note_parts), so the row count never grows.
	lead_of : Ui.Model, Scene.Measure -> Str
	lead_of = |model, measure| Chrome.lead_form(measure, model.win.w, [title_text, short_text], [Weeks.switch_w])

	hint_text : Str
	hint_text = "zones / load modes   hover or click a week   TAB ${Chrome.tab_word(7)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the key: the verdict's three meanings, each a swatch and its name,
	# the fast build's named for its band, a gain a week averaged over four
	# weeks, never a four-week total
	classes : List({ name : Str, role : Chart.Role })
	classes = [
		{ name: "loses fitness", role: Neutral },
		{ name: "builds fitness", role: Fitness },
		{ name: fast_words, role: Reward },
	]

	# the fast build's key words, and the short form a narrow card keeps
	fast_words : Str
	fast_words = "fast build: fitness up over ${I64.to_str(Load.fast_build_limit)} a week, across 4 weeks"

	fast_short : Str
	fast_short = "fast build"

	# the key row, the fast build's item only while a week drawn is one
	key_row : Scene.Measure, List(Db.RampWeek), F32 -> List({ name : Str, color : Color.Rgba, swatch : Labels.Rect, text_x : F32 })
	key_row = |measure, weeks, win_w|
		List.fold(
			List.map(List.keep_if(classes, |c| c.role != Reward or List.any(weeks, fast)), |c| if (c.role == Reward and !(Theme.full(win_w))) { ..c, name: fast_short } else c),
			{ x: Theme.edge_l + Theme.card_pad, row: [] },
			|acc, c| {
				w = measure(c.name, 10.0, Data)
				box = Marks.swatch_box(acc.x, Weeks.key_y, 10.0)
				text_x = Marks.label_x(box)
				{ x: text_x + w + 14.0, row: List.append(acc.row, { name: c.name, color: Chart.color(c.role), swatch: box, text_x }) }
			},
		).row

	# the chart draws once any week holds load
	# the chart's line while its twelve weeks hold no load: the first run
	# while no activity exists, the analyze still owed while none is scored,
	# else the session that puts load on them
	empty_text : Ui.Model -> Str
	empty_text = |model| Chrome.empty_line(model, "no load in the last 12 weeks - a scored session fills it")

	charted : Ui.Model -> Bool
	charted = |model| !(List.is_empty(model.weeks.ramp)) and List.fold(model.weeks.ramp, 0.I64, |a, w| a + w.tss) != 0

	# The plot's frame: the window's size and the plot's top, where the
	# chips' room (chip_room) over the scale's top gridline starts. The top
	# sits one row gap under the key or, with a note, under the note's last
	# line, so the gridline stands one row gap and a chip's room under the
	# last line over it; a note that takes one line gives the second line's
	# room back (note_count).
	Plot : { w : F32, h : F32, top : F32 }

	plot : Ui.Model, Scene.Measure -> Plot
	plot = |model, measure| {
		n = note_count(model, measure)
		last = if (n == 0) Weeks.key_y + key_h else Weeks.note_y + U64.to_f32(n - 1) * note_pitch + 10.0
		{ w: model.win.w, h: model.win.h, top: last + Theme.row_gap }
	}

	# the key row's height: its swatches' and words'
	key_h : F32
	key_h = 11.0

	# the note's lines as the note row draws them
	note_count : Ui.Model, Scene.Measure -> U64
	note_count = |model, measure| List.len(note_lines(model, measure))

	# the room past a bar's end at either edge of the plot, for its chip
	chip_room : F32
	chip_room = 28.0

	# the plot's height, from its top to the bars' foot
	plot_h : Plot -> F32
	plot_h = |p| Weeks.bars_bot(p.h) - p.top

	# pixels per CTL point on a scale
	unit : Plot, Scale -> F32
	unit = |p, s| (plot_h(p) - 2.0 * chip_room) / I64.to_f32(s.hi - s.lo)

	# where a change of `pts` CTL points stands on a scale; zero is the line
	y_at : Plot, Scale, F32 -> F32
	y_at = |p, s, pts| p.top + chip_room + (I64.to_f32(s.hi) - pts) * unit(p, s)

	# the zero line, where a week held fitness
	line_y : Plot, Scale -> F32
	line_y = |p, s| y_at(p, s, 0.0)

	line_box : Plot, Scale -> Labels.Rect
	line_box = |p, s| { x: (span(p.w)).left - 2.0, y: line_y(p, s) - 1.0, w: (span(p.w)).right - (span(p.w)).left + 2.0, h: 2.0 }

	# the zero line's name, in the gutter just over its 0
	line_label : Str
	line_label = "holds fitness"

	# The box the scale spans, a chip's room inside the plot at either end,
	# and the scale's ticks in CTL points: every multiple of its step from
	# its low end to its high end but zero, as the axis reads them, the unit
	# once, on the top one, "+4 fitness". The zero line carries its own 0
	# and name.
	value_box : Plot -> Labels.Rect
	value_box = |p| { x: (span(p.w)).left, y: p.top + chip_room, w: (span(p.w)).right - (span(p.w)).left, h: plot_h(p) - 2.0 * chip_room }

	# the frame a window gives a plot under the key alone, for fixtures
	frame_at : { w : F32, h : F32 } -> Plot
	frame_at = |win| { w: win.w, h: win.h, top: Weeks.key_y + key_h + Theme.row_gap }

	ticks : Plot, Scale -> List(Chart.Tick)
	ticks = |p, s| {
		n = if (s.step > 0) (s.hi - s.lo) // s.step else 0
		vals = List.keep_oks(List.map_with_index(List.repeat({}, I64.to_u64_try(n + 1) ?? 0), |_u, k| s.lo + (U64.to_i64_wrap(k)) * s.step), |v| if (v == 0) Err(Zero) else Ok(I64.to_f32(v)))
		Chart.ticks_at({ lo: I64.to_f32(s.lo), hi: I64.to_f32(s.hi) }, value_box(p), vals, Change("fitness"))
	}

	# a week's bar with what it draws: nothing for a week before history,
	# else its body from the zero line (a 3px stub across it for no change),
	# drawn faded while the week runs
	Bar : { w : Db.RampWeek, i : U64, cx : F32, box : Labels.Rect, drawn : Bool, running : Bool }

	bars_of : List(Db.RampWeek), Plot -> List(Bar)
	bars_of = |weeks, p| {
		n = List.len(weeks)
		bw = Weeks.bar_w_in(span(p.w), n)
		s = scale_of(weeks)
		zero = line_y(p, s)
		List.map_with_index(
			weeks,
			|w, i| {
				cx = Weeks.slot_cx_in(span(p.w), n, i)
				d = delta10(w)
				bh = I64.to_f32(if (d < 0) 0 - d else d) / 10.0 * unit(p, s)
				box = if (bh <= 3.0) { x: cx - bw / 2.0, y: zero - 1.5, w: bw, h: 3.0 } else if (d > 0) { x: cx - bw / 2.0, y: zero - bh, w: bw, h: bh } else { x: cx - bw / 2.0, y: zero, w: bw, h: bh }
				{ w, i, cx, box, drawn: !(before_history(w)), running: Weeks.partial(w.days) }
			},
		)
	}

	# the bars on the plot a face sizes: its lead's form decides the note's lines
	bars_in : Ui.Model, Scene.Measure -> List(Bar)
	bars_in = |model, measure| bars_of(Weeks.ramp_shown(model), plot(model, measure))

	# the bars as the window's own faces lay them out
	bars : Ui.Model -> List(Bar)
	bars = |model| bars_in(model, Scene.measure_of(model))

	# the weeks the chart draws a bar for, read without its geometry, so the
	# note that sizes the plot (plot) can name them
	drawn_weeks : Ui.Model -> List(Db.RampWeek)
	drawn_weeks = |model| List.keep_if(Weeks.ramp_shown(model), |w| !(before_history(w)))

	drawn_bars : Ui.Model, Scene.Measure -> List(Bar)
	drawn_bars = |model, measure| List.keep_if(bars_in(model, measure), |b| b.drawn)

	# a bar grows down when its week lost fitness
	down : Bar -> Bool
	down = |b| delta10(b.w) < 0

	# what a bar and its chip both read: the change, signed, and its
	# verdict's colour
	look : Bar -> { text : Str, color : Color.Rgba }
	look = |b| { text: change_text(b.w), color: verdict(b.w) }

	# a bar's chip around its change, centred over its slot, 4px past the
	# bar's end: over a gain or no change, under a loss
	chip_box : Bar, Scene.Measure -> Labels.Rect
	chip_box = |b, measure| if (down(b)) Chart.chip_box(measure, (look(b)).text, b.cx, b.box.y + b.box.h + 4.0, Below) else Chart.chip_box(measure, (look(b)).text, b.cx, b.box.y - 4.0, Above)

	# the drawn bars whose chips have room: from the left, a chip stands
	# only where its box starts Chart.label_gap past the last one kept, so a
	# plot too narrow for every chip writes fewer changes; every bar stays
	chipped : Ui.Model, Scene.Measure -> List(Bar)
	chipped = |model, measure| {
		named = named_cxs(model, measure)
		List.keep_if(drawn_bars(model, measure), |b| List.contains(named, b.cx))
	}

	# where "so far" sits over the running week: over its chip on a gain,
	# over the bar's top at the line on a loss
	so_far_y : Bar, Scene.Measure -> F32
	so_far_y = |b, measure| if (down(b)) (b.box.y - 14.0) else (chip_box(b, measure)).y - 14.0

	# whether a week's slot holds "so far" across it, which a plot too narrow
	# for it, as on a Narrow view, leaves out
	so_far_room : Ui.Model, Scene.Measure -> Bool
	so_far_room = |model, measure| measure("so far", 10.0, Data) <= Weeks.slot_w_in(span(model.win.w), List.len(Weeks.ramp_shown(model))) - 4.0

	# The slots whose labels have room, from the newest week back: a week is
	# named, its date and load under it and its change at its bar's end,
	# when its date and load end Chart.label_gap short of the last named
	# week's and its chip, widened by that gap, meets no named week's chip.
	# Dates and chips are judged on their own rows, so the newest two weeks,
	# whose chips stand at their own bars' ends, keep their labels where
	# the dates alone have room, and a plot too narrow for every week names
	# fewer, its values on the same bars as its dates and never on a
	# neighbour's. "so far" over the running week keeps its own room
	# (so_far_room).
	named_cxs : Ui.Model, Scene.Measure -> List(F32)
	named_cxs = |model, measure| {
		under = |b| F32.max(measure(Weeks.load_text(b.w), 10.0, Data), measure(Weeks.week_label(b.w.wk), 10.0, Data))
		g = Chart.label_gap
		wide = |r| { x: r.x - g / 2.0, y: r.y, w: r.w + g, h: r.h }
		(
			List.fold_rev(
				bars_in(model, measure),
				{ start: 1000000.0, chips: [], out: [] },
				|b, acc| {
					half = under(b) / 2.0
					chip = if (b.drawn) [wide(chip_box(b, measure))] else []
					clear = List.all(chip, |c| List.all(acc.chips, |o| !(Labels.intersects(c, o))))
					if (b.cx + half <= acc.start - g and clear) { start: b.cx - half, chips: List.concat(acc.chips, chip), out: List.prepend(acc.out, b.cx) } else acc
				},
			)
		).out
	}

	# on the note row, while a week reads unscored, what gives its sessions
	# a load: a rating, or a word to the coach with an agent at hand
	unscored_note : Ui.Model -> Str
	unscored_note = |model|
		if (List.any(Weeks.ramp_shown(model), |w| Weeks.load_text(w) == "unscored")) Say.coach_or(Chrome.answers(model), "unscored weeks: rate how hard their sessions felt on Strava, or tell the coach", "unscored weeks: rate how hard their sessions felt on Strava, or `stride rate <id> <1-10>`") else ""

	# the no-load note without the ways to rate a session
	unscored_short : Str
	unscored_short = "unscored weeks: rate how hard their sessions felt on Strava"

	newest : Ui.Model -> Db.RampWeek
	newest = |model| (List.last(Weeks.ramp_shown(model))) ?? blank

	blank : Db.RampWeek
	blank = { wk: "", days: 7, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0, est: 0, four: Unjudged }

	# The note the load mode writes after its key when the weeks it draws
	# hold sessions whose load the engine approximated (Db.Filled): their
	# count over every sport from the first drawn week's Monday on
	# (Chrome.filled_note). A chart with no week drawn writes none.
	filled_text : Ui.Model -> Str
	filled_text = |model|
		match List.first(drawn_weeks(model)) {
			Ok(b) => Chrome.filled_note(Chrome.filled_between(model.filled, b.wk, ""), "")
			Err(_) => ""
		}

	# where the key row ends, so a note can follow it
	key_end : Scene.Measure, List(Db.RampWeek), F32 -> F32
	key_end = |measure, weeks, win_w|
		match List.last(key_row(measure, weeks, win_w)) {
			Ok(k) => k.text_x + measure(k.name, 10.0, Data) + 14.0
			Err(_) => Theme.edge_l + Theme.card_pad
		}

	# The label of a seeded start (Chrome.seed_note) while the seed still
	# moves the first drawn week: the weeks run one a calendar week, the
	# newest the running one, `days` of it lived. A chart with no week drawn
	# writes none.
	seed_text : Ui.Model -> Str
	seed_text = |model|
		match List.first(drawn_weeks(model)) {
			Ok(b) => {
				last = List.len(Weeks.ramp_shown(model)) - 1
				at = List.find_first_index(Weeks.ramp_shown(model), |w| w.wk == b.wk) ?? last
				Chrome.seed_note(model.seed, 7 * (last - at).to_i64_wrap() + (newest(model)).days - 1)
			}

			Err(_) => ""
		}

	# The share of the drawn weeks' load the engine estimated at the
	# athlete's median for the sport (Db.RampWeek's `est`), and what scores
	# such a session from the session itself, once that share matters by
	# the rule every surface reads (core Load.estimated_matters); "" below
	# it, where the focus line still states each week's part.
	estimated_text : Ui.Model -> Str
	estimated_text = |model| {
		drawn = drawn_weeks(model)
		est = List.fold(drawn, 0, |acc, w| acc + w.est).to_f64()
		total = List.fold(drawn, 0, |acc, w| acc + w.tss).to_f64()
		if (Load.estimated_matters(est, total)) "${Load.estimated_pct(est, total).to_str()}% of this load is estimated; a rating on Strava scores a session from your effort" else ""
	}

	# the note row's text: the filled sessions' note, the estimated share
	# and the seeded start's label, each when it has something to say, cut
	# to one line of the card's room with three dots
	note_text : Ui.Model, Scene.Measure -> Str
	note_text = |model, measure| note_joined(model, measure)

	note_joined : Ui.Model, Scene.Measure -> Str
	note_joined = |model, measure| Str.join_with(note_parts(model, measure), " - ")

	# the notes in their order, the no-load note first, each one that has
	# something to say
	note_parts : Ui.Model, Scene.Measure -> List(Str)
	note_parts = |model, measure| List.keep_if([if (lead_of(model, measure) == "") title_text else "", unscored_note(model), few_note(model), filled_text(model), estimated_text(model), seed_text(model)], |t| t != "")

	# Where the chart shows the last few weeks (Weeks.ramp_shown) it says
	# so on the note row, after the no-load note.
	few_note : Ui.Model -> Str
	few_note = |model| if (List.len(Weeks.ramp_shown(model)) < List.len(model.weeks.ramp)) Weeks.few_caption else ""

	# where the filled note sits: the note row under the key, from the
	# card's inner left edge; the key row's right belongs to the week in
	# focus (focus_texts)
	# The note row's lines: each note wrapped between words to the card's
	# room at an advance per character no data face exceeds (note_advance),
	# so the plot's top (plot) and the drawing count the same lines, each
	# note_pitch under the one before. Each note starts a line of its own.
	# Two lines hold the most notes that fit them whole; the notes past
	# those drop whole, from the end, into a count of them
	# (Chrome.more_notes). The first note never drops: where it and the
	# count take more than two lines, the no-load note takes its short form
	# (unscored_short), and where that and the count still do, they take a
	# third line. Never cut with three dots.
	note_lines : Ui.Model, Scene.Measure -> List(Str)
	note_lines = |model, measure| {
		room = (span(model.win.w)).right - (Theme.edge_l + Theme.card_pad)
		wide = |t, size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * size * note_advance
		parts = note_parts(model, measure)
		n = List.len(parts)
		lines_of = |ps, k| List.join(List.map(List.concat(List.take_first(ps, k), if (k < n) [Chrome.more_notes(n - k)] else []), |p| Wrap.to_room(wide, p, 10.0, Data, room)))
		fitted = |ps| List.find_first(List.map(List.map_with_index(List.repeat({}, n), |_u, i| n - i), |k| lines_of(ps, k)), |ls| List.len(ls) <= 2)
		short = if (unscored_note(model) != "") List.prepend(List.drop_first(parts, 1), unscored_short) else parts
		if (n == 0) [] else (fitted(parts)) ?? ((fitted(short)) ?? lines_of(short, 1))
	}

	# the note's advance per character, in points per point of size
	note_advance : F32
	note_advance = 0.7
	note_pitch : F32
	note_pitch = 13.0

	note_spots : F32 -> List(Scene.Anchor)
	note_spots = |_win_w| [{ x: Theme.edge_l + Theme.card_pad, y: Weeks.note_y, align: Left }]

	# The week in focus, read from both modes (Weeks.week_line), on the
	# key row ending at the card's inner right edge: the parts that fit
	# between the key's end and that edge (Weeks.fit_parts), or none with
	# no week in focus.
	focus_texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	focus_texts = |model, measure| {
		wk = Weeks.focus_week(model)
		right = (span(model.win.w)).right
		room = right - key_end(measure, Weeks.ramp_shown(model), model.win.w)
		shown = Weeks.fit_parts(measure, Weeks.week_parts(wk, model.weeks.zones, model.weeks.ramp), 12.0, room)
		if (wk == "" or measure(shown, 12.0, Data) > room) [] else [Scene.fixed(measure, Scene.data(shown, 12.0, Theme.ink), { x: right, y: Weeks.key_y - 1.0, align: Right }, card_box(model.win))]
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
		card = card_box(model.win)
		inner = card_room(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		lead = lead_of(model, measure)
		head = if (lead == "") [] else Chrome.title_texts(measure, win_w, Chrome.title_row(measure, win_w, lead, [Weeks.switch_w]), panel)
		chart =
			if !(charted(model)) {
				# the empty chart's line, inside its card, wrapped to the card's room
				lines = Weeks.wrap_to(measure, empty_text(model), 14.0, inner.w)
				List.map_with_index(lines, |l, i| fix(Scene.data(l, 14.0, ink_muted), inner.x, inner.y + U64.to_f32(i) * 18.0, Left, card))
			} else {
				s = scale_of(Weeks.ramp_shown(model))
				ly = line_y(plot(model, measure), s)
				axis = (span(win_w)).left - Theme.tick_gap
				# each reading in its tile: the value over its caption
				readings_texts = List.join(
					List.map(
						tiles(model, measure),
						|t| [
							fix(Scene.data(t.r.value, Weeks.tile_value, t.r.color), t.box.x + Theme.card_pad, t.box.y + Theme.card_pad, Left, t.box),
							fix(Scene.data(t.r.caption, Weeks.tile_caption, ink_faint), t.box.x + Theme.card_pad, t.box.y + Theme.card_pad + Weeks.tile_value + Weeks.tile_line_gap, Left, t.box),
						],
					),
				)
				# under every week its date, and under it the week's load
				# when it has one to write; at each drawn bar's end its
				# change, and "so far" over the running week
				chips = chipped(model, measure)
				named = named_cxs(model, measure)
				per_bar = List.join(
					List.map(
						bars_in(model, measure),
						|b| {
							cb = chip_box(b, measure)
							l = look(b)
							List.join([
								if (List.contains(named, b.cx)) [fix(Scene.data(Weeks.week_label(b.w.wk), 10.0, ink_faint), b.cx, Weeks.date_row(win_h), Center, card)] else [],
								if (Weeks.load_text(b.w) != "" and List.contains(named, b.cx)) [fix(Scene.data(Weeks.load_text(b.w), 10.0, ink_faint), b.cx, Weeks.figure_row(win_h), Center, card)] else [],
								if (b.drawn and List.any(chips, |c| c.cx == b.cx)) [Chart.chip_text(measure, l.text, cb)] else [],
								if (b.drawn and b.running and List.any(chips, |c| c.cx == b.cx) and so_far_room(model, measure)) [fix(Scene.data("so far", 10.0, ink_faint), b.cx, so_far_y(b, measure), Center, card)] else [],
							])
						},
					),
				)
				# the scale, in the gutter, in CTL points: its ends where they
				# differ from zero (ticks), the zero line named over its 0, and
				# the two rows under the band named in the gutter
				List.join([
					readings_texts,
					[
						Scene.kept(measure, Scene.data(line_label, 10.0, ink_muted), [{ x: axis, y: ly - 18.0, align: Right }, { x: axis, y: ly + 8.0, align: Right }], 2, card),
						fix(Scene.data("0", Theme.tick_size, ink_muted), axis, ly - Theme.tick_size / 2.0, Right, card),
						fix(Scene.data(week_row, 10.0, ink_muted), axis, Weeks.date_row(win_h), Right, card),
						fix(Scene.data(load_row, 10.0, ink_muted), axis, Weeks.figure_row(win_h), Right, card),
					],
					Chart.tick_texts(measure, ticks(plot(model, measure), s), value_box(plot(model, measure)), 1, card),
					focus_texts(model, measure),
					List.map(key_row(measure, Weeks.ramp_shown(model), model.win.w), |k| fix(Scene.data(k.name, 10.0, ink_faint), k.text_x, Weeks.key_y, Left, card)),
					List.map_with_index(note_lines(model, measure), |l, i| fix(Scene.data(l, 10.0, ink_faint), Theme.edge_l + Theme.card_pad, Weeks.note_y + U64.to_f32(i) * note_pitch, Left, card)),
					per_bar,
				])
			}
		foot = Chrome.foot(model, measure, hint_text)
		List.join([head, chart, foot, Weeks.chip_texts(model, measure)])
	}

	# the names of the two rows under the band: each week's date, then its load
	week_row : Str
	week_row = "week of"

	load_row : Str
	load_row = "load"

	# what the view's labels keep off: the chrome and every mark but the
	# figure's card, which the labels are written inside
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		card = card_box(model.win)
		{ boxes: List.concat(Chrome.boxes(model, measure), List.keep_oks(marks(model, measure), |m| if (Labels.same(m.box, card)) Err(Card) else Ok(m.box))), segs: [] }
	}

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the tiles and the figure's card, the key's swatches, the line, and
	# every drawn bar and the box its change is written in
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure|
		if charted(model) {
			List.join([
				Chrome.marks(model),
				Weeks.chip_marks(model.win.w),
				boxes(model, measure),
				[{ key: "the holds-fitness line", box: line_box(plot(model, measure), scale_of(Weeks.ramp_shown(model))) }],
				List.map(key_row(measure, Weeks.ramp_shown(model), model.win.w), |k| { key: "the ${k.name} swatch", box: k.swatch }),
				List.concat(List.map(drawn_bars(model, measure), |b| { key: "the ${b.w.wk} bar", box: b.box }), List.map(chipped(model, measure), |b| { key: "the ${b.w.wk} change", box: chip_box(b, measure) })),
			])
		} else {
			List.join([Chrome.marks(model), Weeks.chip_marks(model.win.w), boxes(model, measure)])
		}

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the marks under the text: the tiles and the figure's card, and with a
	# week of load the key's swatches, then the chart: the grid at the
	# scale's ends, each drawn week's bar (a stub for no change), and the
	# zero line the bars grow from, over them. The week in focus is
	# brightest; the running week is faded.
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| {
		cards = Marks.boxes(boxes(model, measure))
		if charted(model) {
			List.join([
				cards,
				List.join(List.map(key_row(measure, Weeks.ramp_shown(model), model.win.w), |k| Marks.swatch_bar(k.swatch, k.color))),
				Chart.shapes(series(Weeks.ramp_shown(model), plot(model, measure), Weeks.focus_week(model))),
			])
		} else {
			cards
		}
	}

	# The chart as the chart module draws it: every drawn week's bar in its
	# verdict's meaning, grown up for a gain and down for a loss (a stub for
	# no change), the grid at the scale's ends and the zero line.
	series : List(Db.RampWeek), Plot, Str -> List(Chart.Series)
	series = |weeks, p, focus| {
		s = scale_of(weeks)
		l = line_box(p, s)
		drawn = List.keep_if(bars_of(weeks, p), |b| b.drawn)
		[
			Grid({ ys: List.map(ticks(p, s), |t| t.y), x0: l.x + 2.0, x1: l.x + l.w }),
			Columns({ cols: List.keep_oks(drawn, |b| if (b.box.h > 3.0) Ok({ box: b.box, role: verdict_role(b.w), stress: Weeks.stress(b.w.wk, focus, b.w.days), dir: if (down(b)) Down else Up }) else Err(Flat)) }),
			Stubs({ boxes: List.keep_oks(drawn, |b| if (b.box.h > 3.0) Err(Grown) else Ok(b.box)) }),
			Baseline({ x0: l.x, x1: l.x + l.w, y: l.y + (l.h - Theme.hair_w) / 2.0 }),
		]
	}

	# twelve Monday weeks of a real athlete's weekly_ramp rows, the newest
	# three days into its week; a week's four-week average is read from the
	# rows' own ends where the list holds the end four weeks before it
	real_weeks : List(Db.RampWeek)
	real_weeks = [
		{ wk: "2026-09-07", days: 7, tss: 334, ctl10: 431, ramp10: 9, ctl_start: 42.2724, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-09-14", days: 7, tss: 380, ctl10: 448, ramp10: 16, ctl_start: 43.1382, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-09-21", days: 7, tss: 477, ctl10: 484, ramp10: 36, ctl_start: 44.7666, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-09-28", days: 7, tss: 406, ctl10: 499, ramp10: 15, ctl_start: 48.4049, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-10-05", days: 7, tss: 307, ctl10: 490, ramp10: -9, ctl_start: 49.8703, sessions: 1, est: 0, four: Judged(1.475) },
		{ wk: "2026-10-12", days: 7, tss: 332, ctl10: 484, ramp10: -5, ctl_start: 48.9521, sessions: 1, est: 0, four: Judged(0.9) },
		{ wk: "2026-10-19", days: 7, tss: 433, ctl10: 505, ramp10: 21, ctl_start: 48.4228, sessions: 1, est: 0, four: Judged(0.525) },
		{ wk: "2026-10-26", days: 7, tss: 267, ctl10: 485, ramp10: -19, ctl_start: 50.4814, sessions: 1, est: 0, four: Judged(-0.35) },
		{ wk: "2026-11-02", days: 7, tss: 393, ctl10: 497, ramp10: 12, ctl_start: 48.5465, sessions: 1, est: 0, four: Judged(0.175) },
		{ wk: "2026-11-09", days: 7, tss: 531, ctl10: 538, ramp10: 40, ctl_start: 49.7299, sessions: 1, est: 0, four: Judged(1.35) },
		{ wk: "2026-11-16", days: 7, tss: 278, ctl10: 516, ramp10: -22, ctl_start: 53.7752, sessions: 1, est: 0, four: Judged(0.275) },
		{ wk: "2026-11-23", days: 3, tss: 275, ctl10: 543, ramp10: 27, ctl_start: 51.6078, sessions: 1, est: 0, four: Unjudged },
	]
}

# A week is a fast build when its four weeks gained more than 7 a week on
# average, read at the tenth it prints, whatever its own change: a week of
# +10.8 whose four weeks average +3.4, a spike, gains in blue; a week of
# +5.1 that completes four weeks averaging +8.1 is gold; +7.0 over four
# weeks is not a fast build and +7.1 is; a week whose four weeks begin
# before the history is never judged, however large its change. A week
# that gained less, or that held or lost fitness, keeps its colour. The
# key's swatches are those three colours, the gold one named for the band,
# and no bar wears the warning's coral.
expect {
	wk = |d10, four| { wk: "2026-11-16", days: 7, tss: 400, ctl10: 500 + d10, ramp10: d10, ctl_start: 50.0, sessions: 1, est: 0, four }
	Ramp.verdict(wk(108, Judged(3.4))) == Theme.ctl_c
		and Ramp.verdict(wk(51, Judged(8.06))) == Theme.gold_c
		and Ramp.verdict(wk(60, Judged(7.0))) == Theme.ctl_c and Ramp.verdict(wk(60, Judged(7.06))) == Theme.gold_c
		and Ramp.verdict(wk(105, Unjudged)) == Theme.ctl_c
		and Ramp.verdict(wk(0, Judged(1.0))) == Theme.ink_muted and Ramp.verdict(wk(-19, Unjudged)) == Theme.ink_muted
		and Ramp.verdict(wk(-19, Judged(7.5))) == Theme.gold_c
}
expect List.map(Ramp.classes, |c| c.name) == ["loses fitness", "builds fitness", "fast build: fitness up over 7 a week, across 4 weeks"] and List.map(Ramp.classes, |c| Chart.color(c.role)) == [Theme.ink_muted, Theme.ctl_c, Theme.gold_c]
expect List.all(Ramp.classes, |c| Chart.color(c.role) != Theme.alarm_c)

# the key names the fast build only while a week drawn is one
expect {
	m = |s, size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * size * 0.5
	plain = List.map(Ramp.real_weeks, |w| { ..w, four: Judged(1.0) })
	fast = List.append(plain, { ..Ramp.blank, wk: "2026-12-07", ramp10: 80, four: Judged(8.0) })
	names = |ws| List.map(Ramp.key_row(m, ws, 1470.0), |k| k.name)
	names(plain) == ["loses fitness", "builds fitness"] and List.len(names(fast)) == 3
}

# a week's change is rounded once, from the unrounded difference: the
# first real week rose 0.866 from 42.27 to an end stored as 43.1, and its
# chip and the card both read +0.9; a rise of 6.01, from 49.04 to an end
# stored as 55.1, reads +6.0 in blue; every real week reads the view's
# ramp; and a first week that began before history counts its whole CTL
expect {
	win = Ramp.frame_at({ w: 980.0, h: 600.0 })
	sep = (List.first(Ramp.real_weeks)) ?? Ramp.blank
	six = { wk: "2026-11-16", days: 7, tss: 600, ctl10: 551, ramp10: 60, ctl_start: 49.04, sessions: 1, est: 0, four: Unjudged }
	first = { wk: "2026-09-21", days: 7, tss: 513, ctl10: 113, ramp10: 0, ctl_start: Db.week_start_ctl(Bool.True, 11.3, 0.0, 0.0), sessions: 1, est: 0, four: Unjudged }
	reads = |w, text, color| Ramp.change_text(w) == text and List.all(Ramp.bars_of([w], win), |b| Ramp.look(b) == { text, color })
	reads(sep, "+0.9", Theme.ctl_c)
		and reads(six, "+6.0", Theme.ctl_c)
		and List.all(Ramp.real_weeks, |w| Ramp.delta10(w) == w.ramp10)
		and Ramp.delta10(first) == 113
}

# A history that opens at a steady 50 a day starts its first week from the
# seed the engine stored, so that week reads level; walked from zero, the
# same week gains its whole CTL. Neither is a fast build: its four weeks
# begin before the history, so the view leaves it unjudged.
expect {
	seeded = { wk: "2026-09-21", days: 7, tss: 350, ctl10: 500, ramp10: 0, ctl_start: Db.week_start_ctl(Bool.True, 50.0, 0.0, 50.0), sessions: 7, est: 0, four: Unjudged }
	zero = { wk: "2026-09-21", days: 7, tss: 350, ctl10: 78, ramp10: 0, ctl_start: Db.week_start_ctl(Bool.True, 7.8, 0.0, 0.0), sessions: 7, est: 0, four: Unjudged }
	Ramp.delta10(seeded) == 0
		and Ramp.verdict_role(seeded) == Neutral
		and Ramp.delta10(zero) == 78
		and Ramp.verdict_role(zero) == Fitness
}

# equal changes stand equal: a finished week and a running week three days
# in, each +3.9, draw one height, and a -2.0 week draws 20/39 of it, down
expect {
	a = { wk: "2026-11-09", days: 7, tss: 531, ctl10: 539, ramp10: 39, ctl_start: 50.0, sessions: 1, est: 0, four: Unjudged }
	b = { wk: "2026-11-16", days: 3, tss: 210, ctl10: 600, ramp10: 39, ctl_start: 56.1, sessions: 1, est: 0, four: Unjudged }
	c = { wk: "2026-11-23", days: 7, tss: 200, ctl10: 580, ramp10: -20, ctl_start: 60.0, sessions: 1, est: 0, four: Unjudged }
	match Ramp.bars_of([a, b, c], Ramp.frame_at({ w: 980.0, h: 600.0 })) {
		[ba, bb, bc] => (ba.box.h - bb.box.h).abs() < 0.01 and (bc.box.h - ba.box.h * 20.0 / 39.0).abs() < 0.01 and Ramp.down(bc) and !(Ramp.down(ba))
		_ => Bool.False
	}
}

# a bar and its chip never disagree: on every real week and on weeks that
# gain, lose, hold flat and complete a fast build, a bar grows from the
# zero line the way its chip's sign reads, its chip sits at that end and
# both wear the verdict's color; every drawn bar and chip stays inside the
# band
expect {
	win = Ramp.frame_at({ w: 980.0, h: 600.0 })
	mixed = [
		{ wk: "2026-10-26", days: 7, tss: 600, ctl10: 600, ramp10: 72, ctl_start: 52.8, sessions: 1, est: 0, four: Judged(7.6) },
		{ wk: "2026-11-02", days: 7, tss: 300, ctl10: 580, ramp10: -20, ctl_start: 60.0, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-11-09", days: 7, tss: 350, ctl10: 580, ramp10: 0, ctl_start: 58.0, sessions: 1, est: 0, four: Unjudged },
		{ wk: "2026-11-16", days: 4, tss: 150, ctl10: 570, ramp10: -10, ctl_start: 58.0, sessions: 1, est: 0, four: Unjudged },
	]
	agree = |weeks| {
		s = Ramp.scale_of(weeks)
		zero = Ramp.line_y(win, s)
		List.all(
			Ramp.bars_of(weeks, win),
			|b| {
				l = Ramp.look(b)
				c = Ramp.chip_box(b, |t, size, _f| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.6)
				d = Ramp.delta10(b.w)
				grows = if (d > 0) ((b.box.y + b.box.h - zero).abs() < 0.01) else if (d < 0) ((b.box.y - zero).abs() < 0.01) else (b.box.y + 1.5 - zero).abs() < 0.01
				ends = if (Ramp.down(b)) (c.y >= b.box.y + b.box.h) else c.y + c.h <= b.box.y
				grows and ends and Str.starts_with(l.text, "-") == (d < 0) and l.color == Ramp.verdict(b.w) and c.y >= win.top - 0.01 and c.y + c.h <= Weeks.bars_bot(win.h) + 0.01
			},
		)
	}
	agree(Ramp.real_weeks) and agree(mixed)
}

# the scale spans the lowest change to the highest, rounded outward to
# whole points and holding zero: gains alone set no room below the line,
# losses alone none above it, both set each side, and a span short of four
# points grows on the side of the larger change, gains taking a tie and a
# flat history; the ends then widen out to the step that cuts the scale
# into at most four intervals, the same step either side of zero
expect {
	wk = |d10| { wk: "2026-11-16", days: 7, tss: 300, ctl10: 500 + d10, ramp10: d10, ctl_start: 50.0, sessions: 1, est: 0, four: Unjudged }
	Ramp.scale_of([wk(9), wk(40)]) == { hi: 4, lo: 0, step: 1 }
		and Ramp.scale_of([wk(-5), wk(-22)]) == { hi: 0, lo: -4, step: 1 }
		and Ramp.scale_of([wk(40), wk(-22), wk(11)]) == { hi: 4, lo: -4, step: 2 }
		and Ramp.scale_of([wk(0), wk(0)]) == { hi: 4, lo: 0, step: 1 }
		and Ramp.scale_of([wk(3), wk(-2)]) == { hi: 3, lo: -1, step: 1 }
		and Ramp.scale_of([wk(113), wk(-5)]) == { hi: 15, lo: -5, step: 5 }
}

# with gains alone the zero line sits at the plot's foot, a chip's room
# over its base; with losses alone at its head
expect {
	wk = |d10| { wk: "2026-11-16", days: 7, tss: 300, ctl10: 500 + d10, ramp10: d10, ctl_start: 50.0, sessions: 1, est: 0, four: Unjudged }
	(Ramp.line_y(Ramp.frame_at({ w: 980.0, h: 600.0 }), Ramp.scale_of([wk(40)])) - (Weeks.bars_bot(600.0) - Ramp.chip_room)).abs() < 0.01
		and (Ramp.line_y(Ramp.frame_at({ w: 980.0, h: 600.0 }), Ramp.scale_of([wk(-40)])) - ((Ramp.frame_at({ w: 980.0, h: 600.0 })).top + Ramp.chip_room)).abs() < 0.01
}

# a week before the athlete's history, with no load and no CTL yet, draws
# nothing and leaves the scale alone; the first week of history counts
# its whole CTL as its change; the running week, and only it, is
# marked running
expect {
	pre = { wk: "2026-09-07", days: 7, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0, est: 0, four: Unjudged }
	first = { wk: "2026-09-21", days: 7, tss: 513, ctl10: 113, ramp10: 0, ctl_start: 0.0, sessions: 1, est: 0, four: Unjudged }
	run = { wk: "2026-09-28", days: 3, tss: 200, ctl10: 150, ramp10: 37, ctl_start: 11.3, sessions: 1, est: 0, four: Unjudged }
	match Ramp.bars_of([pre, pre, first, run], Ramp.frame_at({ w: 980.0, h: 600.0 })) {
		[a, b, c, d] => !(a.drawn) and !(b.drawn) and c.drawn and d.drawn and !(c.running) and d.running and !(a.running) and Ramp.scale_of([pre, first, run]) == Ramp.scale_of([first, run])
		_ => Bool.False
	}
}

# the card reads the change to a tenth, the precision `stride summary`
# prints its ramp with, and names the calendar week it covers, never the
# bare "per week" the summary's rolling seven days could also claim
expect {
	running = { wk: "2026-11-23", days: 3, tss: 210, ctl10: 559, ramp10: 39, ctl_start: 52.0, sessions: 1, est: 0, four: Unjudged }
	done = { ..running, wk: "2026-11-16", days: 7 }
	Ramp.change_text(running) == "+3.9" and Ramp.card_span(running) == "fitness since Monday 11-23" and Ramp.card_span(done) == "fitness in the week of 11-16"
}

# Every bar is at most bar_bands bands, and the chart module batches a
# period's bars, drawing each colour once, so twelve real weeks draw their
# bars in at most bar_bands calls per colour they wear, however tall the
# window; the union of the bars is the same as drawing each bar alone.
expect {
	win = Ramp.frame_at({ w: 1707.0, h: 960.0 })
	cols = List.join(
		List.map(
			Ramp.series(Ramp.real_weeks, win, ""),
			|s| match s {
				Columns(c) => c.cols
				_ => []
			},
		),
	)
	batched = Chart.shapes([Columns({ cols: cols })])
	plain = List.join(List.map(cols, |c| Chart.shapes([Columns({ cols: [c] })])))
	colours = List.len(List.fold(cols, [], |acc, c| if (List.contains(acc, { r: c.role, s: c.stress })) acc else List.append(acc, { r: c.role, s: c.stress })))
	area = |shapes| List.fold(shapes, 0.0, |a, s| a + Marks.area_of(s))
	List.len(cols) == List.len(List.keep_if(Ramp.bars_of(Ramp.real_weeks, win), |b| b.drawn and b.box.h > 3.0))
		and List.len(batched) <= Theme.bar_bands * colours
		and (area(batched) - area(plain)).abs() < 0.01 * area(plain)
		and List.all(Ramp.bars_of(Ramp.real_weeks, win), |b| Marks.band_count(b.box.h) <= Theme.bar_bands)
}

# The axis names every step of the scale but zero, at the heights the
# bars are drawn on, the unit once on the top one, one step apart above
# zero and below it; the grid rules stand at those ticks; the running
# week's bar is faded.
expect {
	win = Ramp.frame_at({ w: 980.0, h: 600.0 })
	wk = |d10| { wk: "2026-11-16", days: 7, tss: 300, ctl10: 500 + d10, ramp10: d10, ctl_start: 50.0, sessions: 1, est: 0, four: Unjudged }
	labels = |weeks| List.map(Ramp.ticks(win, Ramp.scale_of(weeks)), |t| t.label)
	# consecutive ticks stand one step apart, or two where they straddle the
	# zero line, which carries its own label
	even = |weeks| {
		sc = Ramp.scale_of(weeks)
		vs = List.map(Ramp.ticks(win, sc), |t| t.v)
		st = I64.to_f32(sc.step)
		gaps = List.map2(List.drop_first(vs, 1), List.drop_last(vs, 1), |a, b| { gap: a - b, zero: a > 0.0 and b < 0.0 })
		List.all(gaps, |gp| (gp.gap - (if (gp.zero) 2.0 * st else st)).abs() < 0.001)
	}
	s = Ramp.scale_of(Ramp.real_weeks)
	at_ends = List.all(Ramp.ticks(win, s), |t| (t.y - Ramp.y_at(win, s, t.v)).abs() < 0.01)
	match Ramp.series(Ramp.real_weeks, win, "") {
		[Grid(g), Columns(c), _, Baseline(_)] =>
			labels([wk(40), wk(-22)]) == ["-4", "-2", "+2", "+4 fitness"]
				and labels([wk(49), wk(-18)]) == ["-2", "+2", "+4", "+6 fitness"]
				and even([wk(49), wk(-18)]) and even([wk(40), wk(-22)]) and even(Ramp.real_weeks)
				and labels([wk(40)]) == ["+1", "+2", "+3", "+4 fitness"]
				and labels([wk(-40)]) == ["-4", "-3", "-2", "-1 fitness"]
				and at_ends
				and g.ys == List.map(Ramp.ticks(win, s), |t| t.y)
				and List.map(List.take_last(c.cols, 1), |x| x.stress) == [Running]
		_ => Bool.False
	}
}
