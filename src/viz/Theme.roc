import rr.Color
import core.Sports
import "../../assets/design/tokens.json" as tokens_src : Str

Theme :: [].{
	# window geometry — every view maps through the same paddings
	win_w : I32
	win_w = 1470
	win_h : I32
	win_h = 900
	pad_l : F32
	pad_l = 64
	pad_r : F32
	pad_r = 86
	pad_t : F32
	pad_t = 110
	pad_b : F32
	# the hint line owns the last 30px of the window; the plot floor leaves
	# room for the x-axis labels above it
	pad_b = 56

	# the content's two edges, at every window size: the wordmark, the chip
	# rows, the cards, a chart's outer labels and its right-aligned key lines
	# start at edge_l and end edge_r short of the window's right side, where
	# the last nav pill ends
	edge_l : F32
	edge_l = 36
	edge_r : F32
	edge_r = 40

	right_edge : F32 -> F32
	right_edge = |ww| ww - edge_r

	# ── widths: the breakpoints every view lays out by ──────────────────────
	# A view takes its arrangement from the width of the window it is handed
	# (the model's `win`), at these two breakpoints and no others, the way a
	# phone app's layout follows its screen. From full_w up, the smallest
	# window's width, a view is Full and keeps the arrangement it is
	# designed at. Below it, as beside the coach panel on a wide display or
	# at 100%, it is Half: a row of cards keeps its row while each card
	# keeps its minimum, and a view's second column tightens. Below half_w,
	# as at half the default window and at the narrowest share the panel
	# allows, it is Narrow: the tab bar shows its marks alone
	# (Chrome.labelled), a row of tiles keeps at most two to a row
	# (tile_cell) or drops its least needed tile, a card beside another
	# stands under it, a table or a list drops the columns it has no room
	# for, an axis or a row of labels names the ticks it has room for
	# (Chart.roomy, roomy_right), and a long line wraps or ends in three dots.
	# The title row stacks by its own rule, when the update chip would have
	# less than Chrome.sync_min_w beside the pills (Chrome.stacked): on every
	# Narrow view and the narrower Half ones, and never on a Full one.
	Width : [Full, Half, Narrow]

	full_w : F32
	full_w = 980

	half_w : F32
	half_w = 600

	width : F32 -> Width
	width = |ww| if (ww >= full_w) Full else if (ww >= half_w) Half else Narrow

	full : F32 -> Bool
	full = |ww| width(ww) == Full

	narrow : F32 -> Bool
	narrow = |ww| width(ww) == Narrow

	# ── the type ladder ─────────────────────────────────────────────────────
	# The sizes text is drawn at, in logical points, largest first: the
	# wordmark, a view's lead sentence, then the steps of titles, data,
	# notes and ticks. A size changes with the width at one place only: a
	# view's lead sentence, which spans the content's width over a chart
	# and its card, is lead_full on a Full view and one step down the ladder
	# below it, as beside the coach panel, so a long lead takes fewer lines
	# where the content is narrower. Nothing else shrinks to fit, and the
	# lead never shrinks further.
	type_ladder : List(F32)
	type_ladder = [30, 18, 16, 15, 14, 13, 12, 11, 10]

	# the size one step down the ladder from a size on it; the smallest
	# step, or a size off the ladder, stays as it is
	step_down : F32 -> F32
	step_down = |size|
		match List.find_first_index(type_ladder, |s| s == size) {
			Ok(i) => (List.get(type_ladder, i + 1)) ?? size
			Err(_) => size
		}

	lead_full : F32
	lead_full = 18

	lead_size : F32 -> F32
	lead_size = |ww| if (full(ww)) lead_full else step_down(lead_full)

	# a lead line's pitch: its size and the leading every lead keeps
	lead_pitch : F32 -> F32
	lead_pitch = |ww| lead_size(ww) + 6

	# A row of n tiles on the content's width at a breakpoint: one row while
	# the view is wider than Narrow, two to a row when it is Narrow; each
	# cell's left edge, width and row, gap apart
	tile_cell : F32, U64, U64, F32 -> { x : F32, w : F32, row : U64 }
	tile_cell = |ww, n, i, gap| {
		per = if (narrow(ww)) U64.min(2, n) else n
		w = (right_edge(ww) - edge_l - U64.to_f32(per - 1) * gap) / U64.to_f32(U64.max(1, per))
		{ x: edge_l + U64.to_f32(i % per) * (w + gap), w, row: i // per }
	}

	# the rows tile_cell lays n tiles in
	tile_rows : F32, U64 -> U64
	tile_rows = |ww, n| {
		per = if (narrow(ww)) U64.min(2, n) else n
		if (per == 0) 0 else (n + per - 1) // per
	}

	# ── the chip row under the nav pills, one geometry on every view ──────
	# Every choice row on it is a segmented control (Segmented): one joined
	# pill per group, group_gap apart from the next group or from the title
	# beside it. A segment is chip_w wide, or wider for a label that needs
	# it: chip_char_w per character (generous against the 12 px data face's
	# advance) and chip_px either side; the segments abut seg_inset inside
	# an outline seg_line_w thick. The content under the row starts row_gap
	# below it.
	chip_top : F32
	chip_top = 64
	chip_bottom : F32
	chip_bottom = 86
	chip_w : F32
	chip_w = 46
	chip_char_w : F32
	chip_char_w = 7.5
	group_gap : F32
	group_gap = 24
	row_gap : F32
	row_gap = 14
	seg_inset : F32
	seg_inset = 2
	seg_line_w : F32
	seg_line_w = 1

	body_top : F32
	body_top = chip_bottom + row_gap

	chip_w_for : Str -> F32
	chip_w_for = |label| F32.max(chip_w, U64.to_f32(Str.count_utf8_bytes(label)) * chip_char_w + 2.0 * chip_px)

	# Every chip row ends on the right edge. On the form board the status
	# chip, status_w wide, ends on the right edge and the range control ends
	# group_gap short of it.
	status_w : F32
	status_w = 216

	status_x : F32 -> F32
	status_x = |ww| right_edge(ww) - status_w

	range_labels : List(Str)
	range_labels = ["30d", "60d", "90d"]

	# ── the palette: one colour per meaning ─────────────────────────────
	# Glacier: ice and steel carry the chrome, on a blue-black ground. The
	# three load lines take the logo's colours: azure fitness from the S's
	# middle, violet fatigue from the summit arrow, teal form from the S's
	# foot. Fatigue's violet sits at 4.9:1 on the panel and 4.4:1 on a card,
	# so it marks lines and dots and never colours text. Every colour here
	# clears 3:1 on the panel, the least a 2 px line needs, and every colour
	# drawn as text clears 4.5:1 on a card (the expects under the rule
	# below). No colour sits within strava_apart of Strava's orange.
	bg : Color.Rgba
	bg = Color.from_hex_rgb(0x090c11)
	panel : Color.Rgba
	panel = Color.from_hex_rgb(0x10151c)
	card : Color.Rgba
	card = Color.from_hex_rgb(0x172029)
	ink_muted : Color.Rgba
	ink_muted = Color.from_hex_rgb(0xb3c1d1)
	ink_faint : Color.Rgba
	ink_faint = Color.from_hex_rgb(0x8a9bb0)
	ctl_c : Color.Rgba
	ctl_c = Color.from_hex_rgb(0x3cb6f5)
	atl_c : Color.Rgba
	atl_c = Color.from_hex_rgb(0x8c6cf8)
	# form, and anything that improved
	tsb_c : Color.Rgba
	tsb_c = Color.from_hex_rgb(0x19e3c4)
	# something that broke a rule or got worse: a coral red leaning to
	# rose, the warm colour furthest from Strava's orange that still reads
	# as a warning
	alarm_c : Color.Rgba
	alarm_c = Color.from_hex_rgb(0xff5470)
	# a loss too small to alarm: the soft pink a period comparison writes a
	# modest drop in, alarm_c kept for a large one
	loss_c : Color.Rgba
	loss_c = Color.from_hex_rgb(0xff9db0)
	# heart rate, wherever it is drawn: a crimson apart from alarm's coral
	# red, so a heart-rate line never reads as "worse"; 3.7:1 on the panel,
	# so it is a line and never text
	hr_c : Color.Rgba
	hr_c = Color.from_hex_rgb(0xd81b60)
	# the reward pair: gold for earned things (a peak, a level, a plan's
	# done day), and ice for the streak, ember_c
	gold_c : Color.Rgba
	gold_c = Color.from_hex_rgb(0xf7d36f)
	ember_c : Color.Rgba
	ember_c = Color.from_hex_rgb(0x9ff0ff)
	# the highlight, for the rare moments the window wants noticed: a new
	# best, a threshold change and a test result. It is Glacier's accent,
	# the streak's ice: of the window's bright accents it sits furthest from
	# every sport colour and every load line, and no data series wears it.
	highlight_c : Color.Rgba
	highlight_c = ember_c
	# the brightest ink: headline text, a lit chip's label, a value label
	ink : Color.Rgba
	ink = Color.from_hex_rgb(0xffffff)
	# lifting's one colour, on every view: the lifts, the plan's lifting
	# sessions and the strength family's sport colour
	strength_c : Color.Rgba
	strength_c = Color.from_hex_rgb(0xacac53)
	# a working muscle on a lift's demo body and on the bars beside it that
	# list the muscles the lift works, and nothing else: it may sit near
	# rowing's green because it appears only on the lifts page, where
	# rowing's colour never shows, and a mistake's mark never shows beside it
	muscle_c : Color.Rgba
	muscle_c = Color.from_hex_rgb(0x2db84d)
	# the faint steel the window's backdrop glows with at its top
	glow_c : Color.Rgba
	glow_c = Color.from_hex_rgb(0x1c2733)
	# a series drawn for comparison (before, without, another session): the
	# faint ink, never a colour of its own, so it borrows no meaning
	compare_c : Color.Rgba
	compare_c = ink_faint
	# a sport with no colour of its own: the neutral grey
	other_c : Color.Rgba
	other_c = ink_faint
	# a lit control (a nav pill, a toggle): the ink, faded by a_toggle_on, so
	# chrome wears no data colour
	on_c : Color.Rgba
	on_c = ink

	# intensity: easy a deep azure step, moderate the neutral grey, hard the
	# alarm's coral red
	easy_c : Color.Rgba
	easy_c = Color.from_hex_rgb(0x2b6fa8)
	moderate_c : Color.Rgba
	moderate_c = Color.from_hex_rgb(0x8a8f99)
	hard_c : Color.Rgba
	hard_c = alarm_c

	# volume, how much was done, as one hue rising in lightness: the heat
	# calendar and the map's heat
	volume_ramp : List(Color.Rgba)
	volume_ramp = [Color.from_hex_rgb(0x2c5a86), Color.from_hex_rgb(0x3384c6), Color.from_hex_rgb(0x3cb6f5), Color.from_hex_rgb(0xa6e2fb)]

	# A deliberate exception: the map's playback colours each stretch of a
	# route by its speed against that route's own moving speed, slowest
	# first, in a ramp of its own rather than a meaning's, cool to warm:
	# azure, an azure leaning teal, teal, gold and coral red. It is the one
	# data colour that names no meaning, and only playback wears it.
	speed_ramp : List(Color.Rgba)
	speed_ramp = [ctl_c, Color.rgb(62, 177, 219), tsb_c, gold_c, alarm_c]

	# a heat pass's ink: one 255th of white, so passes drawn with added
	# colours sum to a count per pixel, which the heat's shader tone-maps
	# into the volume ramp
	count_c : Color.Rgba
	count_c = Color.rgba(1, 1, 1, 255)

	# the plan's weather icons: sun in the gold, wet skies in the map's
	# water blue rather than fitness azure, a storm in the alarm's coral
	# red, and the grey skies in the inks
	sun_c : Color.Rgba
	sun_c = gold_c
	wet_c : Color.Rgba
	wet_c = water_c
	storm_c : Color.Rgba
	storm_c = alarm_c

	# ── the street map: the map's ground, not data ───────────────────────
	# The street map under the routes wears colours of its own: water a
	# steel blue and parks a green, apart from every sport's, zone's and the
	# volume ramp's colour, each filled over the card at a fixed strength
	# and opaque, so where neighbouring tiles meet nothing shows doubled;
	# the water's lines wear the same blue. Its streets wear the neutral
	# inks and cycleways the fatigue violet, each kind at its own opacity.
	# The street map's lines are the one stroke Marks leaves to the frame's
	# own line strip (Marks.street!): a tile carries thousands, and no
	# chart reads them.
	water_c : Color.Rgba
	water_c = Color.from_hex_rgb(0x5b7c99)
	park_c : Color.Rgba
	park_c = Color.from_hex_rgb(0x6abf69)

	# a hue laid `t` of the way over the ground, opaque
	over : Color.Rgba, Color.Rgba, F32 -> Color.Rgba
	over = |ground, hue, t| {
		mix = |a, b| U64.to_u8_wrap((F32.round_to_u64_try(U8.to_f32(a) * (1.0 - t) + U8.to_f32(b) * t)) ?? 0)
		Color.rgba(mix(ground.r, hue.r), mix(ground.g, hue.g), mix(ground.b, hue.b), 255)
	}

	water_fill_c : Color.Rgba
	water_fill_c = over(card, water_c, 0.26)
	park_fill_c : Color.Rgba
	park_fill_c = over(card, park_c, 0.14)

	a_water : U8
	a_water = 150
	a_street : U8
	a_street = 85
	a_cycleway : U8
	a_cycleway = 110
	a_arterial : U8
	a_arterial = 130
	a_motorway : U8
	a_motorway = 150
	a_route : U8
	a_route = 190

	# ── the coach's terminal ─────────────────────────────────────────────
	# A program on the coach's terminal names its colours as the sixteen
	# ANSI colours, and each is drawn in a colour of the same hue that sits
	# with the palette, so its output reads in the window's palette. Green
	# takes the rowing colour; magenta is term_magenta, a pink no sport
	# wears, and bright magenta yoga's, since the fatigue violet never
	# colours text; blue is the volume ramp's second step, since the swim
	# colour is too dark to read as text on the panel, and bright cyan the
	# ramp's lightest step. Every colour but black, the card, clears 4.5:1
	# on the panel (an expect under the rule below). Text with no colour of
	# its own is the muted ink, bold the bright ink and faint the faint
	# ink, on the panel; the cursor is the bright ink. A 256-colour or
	# truecolour value is drawn as the program sent it.
	term_magenta : Color.Rgba
	term_magenta = Color.from_hex_rgb(0xef6cd5)
	term_ansi : List(Color.Rgba)
	term_ansi = [card, alarm_c, sport_color("Rowing"), gold_c, (List.get(volume_ramp, 1)) ?? ctl_c, term_magenta, tsb_c, ink_muted, ink_faint, loss_c, walk_c, gold_c, ctl_c, yoga_c, (List.get(volume_ramp, 3)) ?? ctl_c, ink]
	term_text : Color.Rgba
	term_text = ink_muted
	term_bold : Color.Rgba
	term_bold = ink
	term_faint : Color.Rgba
	term_faint = ink_faint
	term_ground : Color.Rgba
	term_ground = panel
	term_cursor : Color.Rgba
	term_cursor = ink

	# a cell: the data face at term_size, term_line tall; the width is the
	# face's advance at that size. A box-drawing line is term_light_w or
	# term_heavy_w thick, and a double line is two light lines term_double
	# either side of the cell's centre line. A glyph the font cannot draw is
	# a box inset term_inset in the cell, at a_dim.
	term_size : F32
	term_size = 12
	term_line : F32
	term_line = 17
	term_light_w : F32
	term_light_w = 1
	term_heavy_w : F32
	term_heavy_w = 2
	term_double : F32
	term_double = 1.5
	term_inset : F32
	term_inset = 1.5
	# the window's face has one weight, so a bold run is drawn twice, the
	# second term_bold_dx to the right
	term_bold_dx : F32
	term_bold_dx = 0.5
	# the three shade characters' opacities, light to dark
	a_shade_light : U8
	a_shade_light = 64
	a_shade_mid : U8
	a_shade_mid = 128
	a_shade_dark : U8
	a_shade_dark = 192

	# ── the marks' one style: every chart draws through Marks, and Marks
	# reads every size and opacity here ─────────────────────────────────
	# opacities, out of 255
	a_grid : U8
	a_grid = 36
	a_dash : U8
	a_dash = 60
	a_base : U8
	a_base = 120
	a_chip : U8
	a_chip = 42
	a_chip_hot : U8
	a_chip_hot = 70
	a_mark : U8
	a_mark = 235
	a_focus : U8
	a_focus = 255
	# a week or month still running: the same mark, faded
	a_running : U8
	a_running = 110
	a_stub : U8
	a_stub = 90
	a_track : U8
	a_track = 70
	a_toggle_on : U8
	a_toggle_on = 60
	a_toggle_hot : U8
	a_toggle_hot = 18
	# a segmented control's outline and the rules between its segments
	a_seg_line : U8
	a_seg_line = 48
	a_row_hot : U8
	a_row_hot = 10
	# the plan view: an open or rested day's quest pip, a day the plan holds
	# nothing for, a ladder row's type pill, and today's row under its text
	a_pip : U8
	a_pip = 170
	a_pip_none : U8
	a_pip_none = 25
	a_pill : U8
	a_pill = 45
	a_today_row : U8
	a_today_row = 14
	# every block on the trace but a work interval: a recovery, a warm-up
	# and a cool-down alike; a work interval's opacity is work_alpha's
	a_block : U8
	a_block = 18
	# the career's monthly load: a recessive ground under the family's
	# share, fainter for the month in progress
	a_ground : U8
	a_ground = 90
	a_ground_running : U8
	a_ground_running = 50
	# the faint glow around a moving head
	a_halo : U8
	a_halo = 26
	# the map: the backing under its overlay text, the route card over it,
	# the dark casing under the route a card is up for, and in playback a
	# moving marker's halo and a finished marker
	a_backing : U8
	a_backing = 225
	a_card_over : U8
	a_card_over = 245
	a_casing : U8
	a_casing = 200
	# the map of the places beside the list: a place's dot over the water,
	# and the small dot of a place a typed filter leaves out
	a_place : U8
	a_place = 107
	a_place_out : U8
	a_place_out = 46
	a_head_halo : U8
	a_head_halo = 70
	a_head_done : U8
	a_head_done = 150
	# the gold ring around an event day on the heat calendar
	a_ring : U8
	a_ring = 200
	# a year's name under the career chart, fully risen
	a_year : U8
	a_year = 200
	# a line that is not the measured one: a running month's or a thin
	# month's join, a ring around a point with no measured value
	a_dim : U8
	a_dim = 150
	# the board's daily load under its lines, the one opacity of every area
	# under a primary line, and the crosshair on the day in focus
	a_rug : U8
	a_rug = 55
	a_area : U8
	a_area = 32
	a_cursor : U8
	a_cursor = 60
	# the comparison trace drawn behind the live one
	a_ghost : U8
	a_ghost = 170
	# the share of the panel a bar's colour is mixed with at its baseline,
	# in percent
	base_mix : U32
	base_mix = 25

	# sizes, in logical pixels
	# a chart's text: its axis ticks, and the values its labels state
	# (peak, now, best, a line's end), both in the data face; a tick stands
	# tick_gap left of the plot it reads
	tick_size : F32
	tick_size = 10
	value_size : F32
	value_size = 12
	tick_gap : F32
	tick_gap = 8
	# the room between a labelled dot's edge and its label
	label_gap : F32
	label_gap = 4
	# the straight steps a smoothed segment is drawn in
	smooth_steps : U64
	smooth_steps = 8
	# Every rounded box takes one of Theme's named corners (docs/design.md,
	# rule 9): bar_r at a bar's value end, its baseline square; seg_r where
	# a stack part meets the stack_gap of ground between parts, and at every
	# corner of a repeat, a stack part standing alone; swatch_r on a key's
	# square; cell_r on a heat cell; chip_r on a box behind a word, toggle_r
	# on a choice inside one, plate_r on a street name's plate; card_r on a
	# card. A rail, a pip and a switch's track are capsules, rounded by half
	# their short side (Marks.capsule).
	bar_r : F32
	bar_r = 4
	stack_gap : F32
	stack_gap = 2
	seg_r : F32
	seg_r = 2
	# a repeat floating at its level (Marks.repeat): rep_h tall, and never
	# narrower than rep_min however short its span; a bracket over a set's
	# span drops bracket_h at either end
	rep_h : F32
	rep_h = 8
	rep_min : F32
	rep_min = 2
	bracket_h : F32
	bracket_h = 4
	line_w : F32
	line_w = 2
	# a second signal drawn beside a chart's primary on an axis of its own
	# (the trace's heart rate beside power or pace): thinner, so the
	# primary leads
	beside_w : F32
	beside_w = 1.25
	# the short mark joining a side axis's tick label to its line, in the
	# line's colour
	side_tick_w : F32
	side_tick_w = 4
	hair_w : F32
	hair_w = 1
	ref_w : F32
	ref_w = 2
	ref_over : F32
	ref_over = 4
	dash_on : F32
	dash_on = 4
	dash_off : F32
	dash_off = 4
	proj_on : F32
	proj_on = 5
	proj_off : F32
	proj_off = 4
	dot_r : F32
	dot_r = 3
	dot_mid_r : F32
	dot_mid_r = 4
	dot_big_r : F32
	dot_big_r = 6
	# a sparkline's last point, small enough to sit on its line
	dot_end_r : F32
	dot_end_r = 3
	chip_r : F32
	chip_r = 6
	# a chosen option inside a choice row, its corners concentric with the
	# row's, seg_inset inside it
	toggle_r : F32
	toggle_r = chip_r - seg_inset
	plate_r : F32
	plate_r = 2
	chip_px : F32
	chip_px = 8
	chip_py : F32
	chip_py = 3
	# A key mark (Marks' keys): a square swatch wide and tall, rounded
	# swatch_r, a line key_line_w long and key_line_h thick, or a dot
	# key_dot_r round, each centred on its label's line, the label key_gap
	# past its right edge.
	swatch : F32
	swatch = 10
	swatch_r : F32
	swatch_r = 2
	key_gap : F32
	key_gap = 6
	key_line_w : F32
	key_line_w = 14
	key_line_h : F32
	key_line_h = 3
	key_dot_r : F32
	key_dot_r = 5
	# Every box the window draws around content, a figure's card and a
	# reading's tile alike, wears one fill (card), one corner (card_r) and
	# one inner padding (card_pad): its text and its figure start card_pad
	# in from each edge. A box sits card_gap from the next, and a card
	# running to the window's foot ends card_floor above it, clear of the
	# hint line.
	card_r : F32
	card_r = 12
	card_pad : F32
	card_pad = 16
	card_gap : F32
	card_gap = 16
	card_floor : F32
	card_floor = 44
	# the heat calendar's day cells and the gold ring around an event day
	cell_r : F32
	cell_r = 3
	ring_r : F32
	ring_r = 4
	# the map: its card's corners, the casing under the route a card is
	# up for, and in playback a moving marker, its halo, and a finished one
	map_r : F32
	map_r = card_r
	casing_w : F32
	casing_w = 5
	head_r : F32
	head_r = 2.4
	head_halo_r : F32
	head_halo_r = 5
	head_done_r : F32
	head_done_r = 2
	# the stub an empty slot keeps at its baseline, a gauge's track and a
	# scrollbar, each a capsule this thick
	stub_h : F32
	stub_h = 3
	gauge_h : F32
	gauge_h = 6
	scroll_w : F32
	scroll_w = 3
	# how far a wheel notch moves a list kept in pixels, the plan's ladder
	scroll_step : F32
	scroll_step = 26
	# a bar's gradient bands at most, the count every tall bar shares
	bar_bands : U64
	bar_bands = 12
	# a milestone's one-shot pulse: its halo grows this far past the dot as
	# it fades from a_pulse; a peak breathes between the two radii and the
	# two opacities
	pulse_reach : F32
	pulse_reach = 9
	a_pulse : F32
	a_pulse = 90
	breathe_r : F32
	breathe_r = 8
	breathe_grow : F32
	breathe_grow = 3
	a_breathe_lo : F32
	a_breathe_lo = 40
	a_breathe_hi : F32
	a_breathe_hi = 90

	# the five heart-rate zones, easy to hard: the recovery grey, then the
	# intensity colours with a step between moderate and hard
	zone_ramp : List(Color.Rgba)
	zone_ramp = [Color.from_hex_rgb(0x4d5a68), easy_c, moderate_c, Color.from_hex_rgb(0xc47284), hard_c]

	# Sport IDENTITY colours, one per row: the six families in the order of
	# the shared sports table, then yoga and pilates, which no family holds
	# and which share one colour. A sport wears its FAMILY's colour, so every
	# member of a family shares one and the same sport matches on every view;
	# a sport outside every family wears its own row's. A sport with no row
	# wears other_c, the neutral grey, rather than borrow a colour that
	# means something else. Every family of the shared sports table has a
	# row here or is named, by its head, in neutral_sports, which wears the
	# grey on purpose. A sport's colour is allowed only when it meets the
	# rule under this table.
	swim_c : Color.Rgba
	swim_c = Color.from_hex_rgb(0x4354ea)
	walk_c : Color.Rgba
	walk_c = Color.from_hex_rgb(0xdbe6b3)
	yoga_c : Color.Rgba
	yoga_c = Color.from_hex_rgb(0xdebadc)

	sport_hues : List({ sports : List(Str), color : Color.Rgba })
	sport_hues = [
		{ sports: ["Ride"], color: Color.from_hex_rgb(0xc3eb00) },
		{ sports: ["Run"], color: Color.from_hex_rgb(0xa78fcc) },
		{ sports: ["Rowing"], color: Color.from_hex_rgb(0x6ecf8b) },
		{ sports: ["Swim"], color: swim_c },
		{ sports: ["Walk"], color: walk_c },
		{ sports: ["WeightTraining"], color: strength_c },
		{ sports: ["Yoga", "Pilates"], color: yoga_c },
	]

	neutral_sports : List(Str)
	neutral_sports = []

	sport_palette : List(Color.Rgba)
	sport_palette = List.map(sport_hues, |h| h.color)

	# a sport's colour: its family's row, by the family's head
	# (Sports.canonical), or the row naming a sport no family holds
	sport_color : Str -> Color.Rgba
	sport_color = |sport| {
		canon = Sports.canonical(Sports.population_family(sport))
		match List.first(List.keep_if(sport_hues, |h| List.contains(h.sports, canon))) {
			Ok(h) => h.color
			Err(_) => other_c
		}
	}

	# The rule a sport colour is held to. Distances are CIEDE2000 (kL = kC =
	# kH = 1) between CIELAB colours under D65: at least sport_apart_normal
	# in normal vision, and at least sport_apart_cvd under each of
	# protanopia, deuteranopia and tritanopia, simulated by Machado, Oliveira
	# and Fernandes' severity-1.0 matrices on linear RGB, from every other
	# sport colour and every meaning colour. A sport colour also clears
	# sport_contrast against the panel (WCAG relative luminance), the least a
	# 2 px line needs to read.
	sport_apart_normal : F64
	sport_apart_normal = 12.0
	sport_apart_cvd : F64
	sport_apart_cvd = 6.0
	sport_contrast : F64
	sport_contrast = 3.0

	# A work interval on the session trace wears its sport's colour: the
	# block belongs to the line drawn over it, and teal means form or a
	# gain, which an interval is not. The sport colours span a wide range
	# of lightness, from the swim blue to the walking sage, so no one
	# opacity makes their blocks equally strong. Each is laid over the card
	# at the least opacity that lifts it block_step over the card (WCAG
	# relative luminance), and never above block_ceiling, the opacity the
	# neutral grey needs for that step. A dark, saturated colour, as the
	# swim blue is, gains lightness slowly and hue fast: lifted all the way
	# to the step it reads as a wall of colour louder than any other
	# sport's. At the ceiling it stays a little darker than the step, so
	# its block sits as quietly as the others and its line stands out more.
	# Every block then stands out about as much as any other while its
	# line, heart rate's crimson and W′ balance's violet stay readable over
	# it (the expects under the rule below).
	block_step : F64
	block_step = 1.4

	block_ceiling : U8
	block_ceiling = least_alpha(other_c, 1)

	work_alpha : Color.Rgba -> U8
	work_alpha = |c| {
		a = least_alpha(c, 1)
		if (a < block_ceiling) a else block_ceiling
	}

	# the least opacity from `a` up whose block over the card reaches
	# block_step, or full when none does
	least_alpha : Color.Rgba, U8 -> U8
	least_alpha = |c, a| if (a == 255 or contrast(over(card, c, U8.to_f32(a) / 255.0), card) >= block_step) a else least_alpha(c, a + 1)

	work_block : Color.Rgba -> Color.Rgba
	work_block = |c| Color.with_alpha(c, work_alpha(c))

	# a work block and a recovery as the card under them shows them, opaque
	block_seen : Color.Rgba -> Color.Rgba
	block_seen = |c| over(card, c, U8.to_f32(work_alpha(c)) / 255.0)
	rest_seen : Color.Rgba
	rest_seen = over(card, compare_c, U8.to_f32(a_block) / 255.0)

	# the colours that carry a meaning of their own beside a sport colour
	meaning_colors : List({ name : Str, color : Color.Rgba })
	meaning_colors = [
		{ name: "fitness", color: ctl_c },
		{ name: "fatigue", color: atl_c },
		{ name: "form", color: tsb_c },
		{ name: "heart rate", color: hr_c },
		{ name: "gold", color: gold_c },
		{ name: "streak", color: ember_c },
		{ name: "highlight", color: highlight_c },
		{ name: "alarm", color: alarm_c },
		{ name: "loss", color: loss_c },
		{ name: "easy", color: easy_c },
		{ name: "moderate", color: moderate_c },
		{ name: "grey", color: other_c },
	]

	# A colour drawn as text clears text_contrast against a card, the
	# ground most text sits on (WCAG AA for normal text). A sport colour is
	# a line colour first: where one names its sport in text, it is drawn
	# through as_text, which keeps it when it reads and gives the muted ink
	# when it does not.
	text_contrast : F64
	text_contrast = 4.5

	as_text : Color.Rgba -> Color.Rgba
	as_text = |c| if (contrast(c, card) >= text_contrast) c else ink_muted

	# the colours drawn as text: the inks and every meaning colour that
	# writes words or numbers
	text_colors : List({ name : Str, color : Color.Rgba })
	text_colors = [
		{ name: "ink", color: ink },
		{ name: "muted", color: ink_muted },
		{ name: "faint", color: ink_faint },
		{ name: "fitness", color: ctl_c },
		{ name: "form", color: tsb_c },
		{ name: "gold", color: gold_c },
		{ name: "streak", color: ember_c },
		{ name: "highlight", color: highlight_c },
		{ name: "alarm", color: alarm_c },
		{ name: "loss", color: loss_c },
		{ name: "moderate", color: moderate_c },
	]

	# Strava's orange, which no colour of the window comes near: every
	# colour the palette defines is at least strava_apart from it, CIEDE2000
	# in normal vision. At that distance an ember or a ride orange is
	# refused, and a coral red that leans to rose is allowed.
	strava_c : Color.Rgba
	strava_c = Color.from_hex_rgb(0xfc4c02)
	strava_apart : F64
	strava_apart = 20.0

	# every colour the palette defines, the opaque ones
	palette_all : List(Color.Rgba)
	palette_all = List.join([
		[bg, panel, card, ink, ink_muted, ink_faint, ctl_c, atl_c, tsb_c, alarm_c, loss_c, hr_c, gold_c, ember_c, highlight_c, strength_c, muscle_c, glow_c, easy_c, moderate_c, water_c, park_c, water_fill_c, park_fill_c],
		volume_ramp,
		speed_ramp,
		zone_ramp,
		term_ansi,
		sport_palette,
	])

	# ── the design tokens ───────────────────────────────────────────────
	# assets/design/tokens.json carries this palette and the window's two
	# faces in the W3C design tokens format, for design work outside the
	# window. design_colors names the Theme colour each colour token holds.
	# The expects under the rule hold the file to it: the same tokens in the
	# same order, each with its Theme colour's value and a description,
	# and every colour palette_all defines among them, so neither the file
	# nor this module changes alone. The file keeps one token per line,
	# which is the form token_lines reads.
	design_colors : List({ token : Str, color : Color.Rgba })
	design_colors = [
		{ token: "color.surface.ground", color: bg },
		{ token: "color.surface.panel", color: panel },
		{ token: "color.surface.card", color: card },
		{ token: "color.surface.glow", color: glow_c },
		{ token: "color.ink.bright", color: ink },
		{ token: "color.ink.muted", color: ink_muted },
		{ token: "color.ink.faint", color: ink_faint },
		{ token: "color.load.fitness", color: ctl_c },
		{ token: "color.load.fatigue", color: atl_c },
		{ token: "color.load.form", color: tsb_c },
		{ token: "color.meaning.gain", color: tsb_c },
		{ token: "color.meaning.warning", color: alarm_c },
		{ token: "color.meaning.loss", color: loss_c },
		{ token: "color.meaning.heart-rate", color: hr_c },
		{ token: "color.meaning.earned", color: gold_c },
		{ token: "color.meaning.streak", color: ember_c },
		{ token: "color.meaning.highlight", color: highlight_c },
		{ token: "color.intensity.easy", color: easy_c },
		{ token: "color.intensity.moderate", color: moderate_c },
		{ token: "color.intensity.hard", color: hard_c },
		{ token: "color.sport.cycling", color: sport_color("Ride") },
		{ token: "color.sport.running", color: sport_color("Run") },
		{ token: "color.sport.rowing", color: sport_color("Rowing") },
		{ token: "color.sport.swimming", color: swim_c },
		{ token: "color.sport.walking", color: walk_c },
		{ token: "color.sport.strength", color: strength_c },
		{ token: "color.sport.yoga", color: yoga_c },
		{ token: "color.body.muscle", color: muscle_c },
		{ token: "color.ramp.volume-1", color: step(volume_ramp, 0) },
		{ token: "color.ramp.volume-2", color: step(volume_ramp, 1) },
		{ token: "color.ramp.volume-3", color: step(volume_ramp, 2) },
		{ token: "color.ramp.volume-4", color: step(volume_ramp, 3) },
		{ token: "color.ramp.speed-1", color: step(speed_ramp, 0) },
		{ token: "color.ramp.speed-2", color: step(speed_ramp, 1) },
		{ token: "color.ramp.speed-3", color: step(speed_ramp, 2) },
		{ token: "color.ramp.speed-4", color: step(speed_ramp, 3) },
		{ token: "color.ramp.speed-5", color: step(speed_ramp, 4) },
		{ token: "color.ramp.zone-1", color: step(zone_ramp, 0) },
		{ token: "color.ramp.zone-2", color: step(zone_ramp, 1) },
		{ token: "color.ramp.zone-3", color: step(zone_ramp, 2) },
		{ token: "color.ramp.zone-4", color: step(zone_ramp, 3) },
		{ token: "color.ramp.zone-5", color: step(zone_ramp, 4) },
		{ token: "color.map.water", color: water_c },
		{ token: "color.map.park", color: park_c },
		{ token: "color.map.water-fill", color: water_fill_c },
		{ token: "color.map.park-fill", color: park_fill_c },
		{ token: "color.terminal.black", color: step(term_ansi, 0) },
		{ token: "color.terminal.red", color: step(term_ansi, 1) },
		{ token: "color.terminal.green", color: step(term_ansi, 2) },
		{ token: "color.terminal.yellow", color: step(term_ansi, 3) },
		{ token: "color.terminal.blue", color: step(term_ansi, 4) },
		{ token: "color.terminal.magenta", color: step(term_ansi, 5) },
		{ token: "color.terminal.cyan", color: step(term_ansi, 6) },
		{ token: "color.terminal.white", color: step(term_ansi, 7) },
		{ token: "color.terminal.bright-black", color: step(term_ansi, 8) },
		{ token: "color.terminal.bright-red", color: step(term_ansi, 9) },
		{ token: "color.terminal.bright-green", color: step(term_ansi, 10) },
		{ token: "color.terminal.bright-yellow", color: step(term_ansi, 11) },
		{ token: "color.terminal.bright-blue", color: step(term_ansi, 12) },
		{ token: "color.terminal.bright-magenta", color: step(term_ansi, 13) },
		{ token: "color.terminal.bright-cyan", color: step(term_ansi, 14) },
		{ token: "color.terminal.bright-white", color: step(term_ansi, 15) },
		{ token: "color.identity.strava-orange", color: strava_c },
	]

	# a list's colour at a position, the ground past its end so a missing
	# step reads as a colour no token holds
	step : List(Color.Rgba), U64 -> Color.Rgba
	step = |cs, i| (List.get(cs, i)) ?? bg

	# A token as the file states it: its dotted path, its $type, its
	# $value, its $description and its stride.file extension, each empty
	# where the line has none.
	Token : { path : Str, kind : Str, value : Str, description : Str, file : Str }

	tokens : List(Token)
	tokens = token_lines(tokens_src)

	# The tokens of a file in one-token-per-line form: a line holding a
	# $type is a token named by its first key, under the groups the lines
	# above it opened (a key ending its line with a brace) and have not
	# closed (a line starting with a closing brace).
	token_lines : Str -> List(Token)
	token_lines = |src|
		(
			List.fold(
				Str.split_on(src, "\n"),
				{ groups: [], out: [] },
				|st, line| {
					t = Str.trim(line)
					if Str.contains(t, "\"$type\": ") {
						path = Str.join_with(List.append(st.groups, key_of(t)), ".")
						{ ..st, out: List.append(st.out, { path, kind: field_of(t, "$type"), value: field_of(t, "$value"), description: field_of(t, "$description"), file: field_of(t, "stride.file") }) }
					} else if Str.starts_with(t, "\"") and Str.ends_with(t, "{") {
						{ ..st, groups: List.append(st.groups, key_of(t)) }
					} else if Str.starts_with(t, "}") {
						{ ..st, groups: List.drop_last(st.groups, 1) }
					} else {
						st
					}
				},
			)
		).out

	# a line's first quoted text, its key
	key_of : Str -> Str
	key_of = |line|
		match Str.split_first(line, "\"") {
			Ok({ before: _, after }) => quoted_head(after)
			Err(_) => ""
		}

	# the quoted text a line gives a key, or empty
	field_of : Str, Str -> Str
	field_of = |line, key|
		match Str.split_first(line, "\"${key}\": \"") {
			Ok({ before: _, after }) => quoted_head(after)
			Err(_) => ""
		}

	quoted_head : Str -> Str
	quoted_head = |s|
		match Str.split_first(s, "\"") {
			Ok({ before, after: _ }) => before
			Err(_) => ""
		}

	# a token's colour from its value, which the file writes as a hash and
	# six lowercase hex digits
	hex_color : Str -> Try(Color.Rgba, [NotHex])
	hex_color = |s| {
		bytes = Str.to_utf8(s)
		if List.len(bytes) == 7 and List.first(bytes) == Ok('#') {
			digit = |d| if (d >= '0' and d <= '9') Ok(U8.to_u32(d - '0')) else if (d >= 'a' and d <= 'f') Ok(U8.to_u32(d - 'a') + 10) else Err(NotHex)
			v = List.fold(
				List.drop_first(bytes, 1),
				Ok(0.U32),
				|acc, d|
					match (acc, digit(d)) {
						(Ok(n), Ok(x)) => Ok(n * 16 + x)
						_ => Err(NotHex)
					},
			)
			match v {
				Ok(n) => Ok(Color.from_hex_rgb(n))
				Err(_) => Err(NotHex)
			}
		} else {
			Err(NotHex)
		}
	}

	# CIELAB (D65 white) of a colour as seen in normal vision or under one
	# simulated colour-vision deficiency
	lab_seen : [Normal, Protan, Deutan, Tritan], Color.Rgba -> { l : F64, a : F64, b : F64 }
	lab_seen = |vision, c| {
		lin = |u| {
			v = U8.to_f64(u) / 255.0
			if (v <= 0.04045) (v / 12.92) else ((v + 0.055) / 1.055).pow(2.4)
		}
		unit = |x| if (x < 0.0) 0.0 else if (x > 1.0) 1.0 else x
		m = match vision {
			Normal => { r: { x: 1.0, y: 0.0, z: 0.0 }, g: { x: 0.0, y: 1.0, z: 0.0 }, b: { x: 0.0, y: 0.0, z: 1.0 } }
			Protan => { r: { x: 0.152286, y: 1.052583, z: -0.204868 }, g: { x: 0.114503, y: 0.786281, z: 0.099216 }, b: { x: -0.003882, y: -0.048116, z: 1.051998 } }
			Deutan => { r: { x: 0.367322, y: 0.860646, z: -0.227968 }, g: { x: 0.280085, y: 0.672501, z: 0.047413 }, b: { x: -0.011820, y: 0.042940, z: 0.968881 } }
			Tritan => { r: { x: 1.255528, y: -0.076749, z: -0.178779 }, g: { x: -0.078411, y: 0.930809, z: 0.147602 }, b: { x: 0.004733, y: 0.691367, z: 0.303900 } }
		}
		r0 = lin(c.r)
		g0 = lin(c.g)
		b0 = lin(c.b)
		r = unit(m.r.x * r0 + m.r.y * g0 + m.r.z * b0)
		g = unit(m.g.x * r0 + m.g.y * g0 + m.g.z * b0)
		b = unit(m.b.x * r0 + m.b.y * g0 + m.b.z * b0)
		f = |t| if (t > 216.0 / 24389.0) t.pow(1.0 / 3.0) else (24389.0 / 27.0 * t + 16.0) / 116.0
		fx = f((0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047)
		fy = f(0.2126729 * r + 0.7151522 * g + 0.0721750 * b)
		fz = f((0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883)
		{ l: 116.0 * fy - 16.0, a: 500.0 * (fx - fy), b: 200.0 * (fy - fz) }
	}

	# CIEDE2000 colour difference (Sharma, Wu and Dalal's formulation), with
	# kL = kC = kH = 1
	de2000 : { l : F64, a : F64, b : F64 }, { l : F64, a : F64, b : F64 } -> F64
	de2000 = |p, q| {
		pi = 3.141592653589793
		rad = |d| d * pi / 180.0
		hypot = |x, y| (x * x + y * y).sqrt()
		# 25 to the 7th, the constant of the chroma weightings
		k7 = 6103515625.0
		atan2 = |y, x|
			if x > 0.0 {
				F64.atan(y / x)
			} else if x < 0.0 and y >= 0.0 {
				F64.atan(y / x) + pi
			} else if x < 0.0 {
				F64.atan(y / x) - pi
			} else if y > 0.0 {
				pi / 2.0
			} else if y < 0.0 {
				0.0 - pi / 2.0
			} else {
				0.0
			}
		hue = |a, b|
			if a == 0.0 and b == 0.0 {
				0.0
			} else {
				h = atan2(b, a) * 180.0 / pi
				if (h < 0.0) h + 360.0 else h
			}
		c_bar7 = ((hypot(p.a, p.b) + hypot(q.a, q.b)) / 2.0).pow(7.0)
		g = 0.5 * (1.0 - (c_bar7 / (c_bar7 + k7)).sqrt())
		a1 = (1.0 + g) * p.a
		a2 = (1.0 + g) * q.a
		c1 = hypot(a1, p.b)
		c2 = hypot(a2, q.b)
		h1 = hue(a1, p.b)
		h2 = hue(a2, q.b)
		chromatic = c1 * c2 != 0.0
		dh =
			if !chromatic {
				0.0
			} else if h2 - h1 > 180.0 {
				h2 - h1 - 360.0
			} else if h2 - h1 < -180.0 {
				h2 - h1 + 360.0
			} else {
				h2 - h1
			}
		d_l = q.l - p.l
		d_c = c2 - c1
		d_h = 2.0 * (c1 * c2).sqrt() * rad(dh / 2.0).sin()
		l_bar = (p.l + q.l) / 2.0
		c_bar = (c1 + c2) / 2.0
		h_bar =
			if !chromatic {
				h1 + h2
			} else if (h1 - h2).abs() <= 180.0 {
				(h1 + h2) / 2.0
			} else if h1 + h2 < 360.0 {
				(h1 + h2 + 360.0) / 2.0
			} else {
				(h1 + h2 - 360.0) / 2.0
			}
		t = 1.0 - 0.17 * rad(h_bar - 30.0).cos() + 0.24 * rad(2.0 * h_bar).cos() + 0.32 * rad(3.0 * h_bar + 6.0).cos() - 0.20 * rad(4.0 * h_bar - 63.0).cos()
		d_theta = 30.0 * F64.pow(2.718281828459045, 0.0 - ((h_bar - 275.0) / 25.0) * ((h_bar - 275.0) / 25.0))
		c_bar_p7 = c_bar.pow(7.0)
		r_c = 2.0 * (c_bar_p7 / (c_bar_p7 + k7)).sqrt()
		l50 = (l_bar - 50.0) * (l_bar - 50.0)
		s_l = 1.0 + 0.015 * l50 / (20.0 + l50).sqrt()
		s_c = 1.0 + 0.045 * c_bar
		s_h = 1.0 + 0.015 * c_bar * t
		r_t = 0.0 - rad(2.0 * d_theta).sin() * r_c
		tl = d_l / s_l
		tc = d_c / s_c
		th = d_h / s_h
		(tl * tl + tc * tc + th * th + r_t * tc * th).sqrt()
	}

	# the CIEDE2000 distance between two colours as one vision sees them
	delta_e : [Normal, Protan, Deutan, Tritan], Color.Rgba, Color.Rgba -> F64
	delta_e = |vision, c, d| de2000(lab_seen(vision, c), lab_seen(vision, d))

	# WCAG contrast ratio between two colours, lighter over darker
	contrast : Color.Rgba, Color.Rgba -> F64
	contrast = |c, d| {
		lin = |u| {
			v = U8.to_f64(u) / 255.0
			if (v <= 0.04045) (v / 12.92) else ((v + 0.055) / 1.055).pow(2.4)
		}
		lum = |x| 0.2126 * lin(x.r) + 0.7152 * lin(x.g) + 0.0722 * lin(x.b)
		hi = if (lum(c) > lum(d)) lum(c) else lum(d)
		lo = if (lum(c) > lum(d)) lum(d) else lum(c)
		(hi + 0.05) / (lo + 0.05)
	}

	# the sixteen ANSI colours, black to white and then the bright eight, are
	# these colours and no others
	expect term_ansi == List.map([0x172029, 0xff5470, 0x6ecf8b, 0xf7d36f, 0x3384c6, 0xef6cd5, 0x19e3c4, 0xb3c1d1, 0x8a9bb0, 0xff9db0, 0xdbe6b3, 0xf7d36f, 0x3cb6f5, 0xdebadc, 0xa6e2fb, 0xffffff], Color.from_hex_rgb)
	expect term_text == ink_muted and term_bold == ink and term_faint == ink_faint and term_ground == panel and term_cursor == ink

	# every ANSI colour but black, the card, reads as text on the panel
	expect List.all(List.drop_first(term_ansi, 1), |c| contrast(c, term_ground) >= text_contrast)

	# every row's colour is its sport's, and the seven are distinct
	expect List.map(["Ride", "Run", "Rowing", "Swim", "Walk", "WeightTraining", "Yoga"], sport_color) == sport_palette
	expect List.len(sport_palette) == 7 and List.all(sport_palette, |a| List.count_if(sport_palette, |b| b == a) == 1)

	# a family's members share its colour, so a Workout and a WeightTraining
	# session read as the same sport wherever both appear, as a hike and a
	# walk do; yoga and pilates share theirs
	expect sport_color("Workout") == sport_color("WeightTraining")
	expect sport_color("RowingOnWater") == sport_color("Rowing")
	expect sport_color("GravelRide") == sport_color("Ride") and sport_color("VirtualRow") == sport_color("Rowing")
	expect sport_color("Hike") == walk_c and sport_color("OpenWaterSwim") == swim_c and sport_color("Pilates") == yoga_c

	# strength is one colour everywhere: the family's sport colour is the
	# lifting colour
	expect sport_color("WeightTraining") == strength_c

	# a sport with no row is the neutral grey, which no row wears
	expect List.all(["Crossfit", "Elliptical", "other"], |s| sport_color(s) == other_c)
	expect !(List.contains(sport_palette, other_c))

	# every family of the shared sports table has a row or is named neutral,
	# never both, so a new family cannot fall back to the grey unnoticed
	expect List.all(
		Sports.families,
		|f| {
			head = (List.first(f.sports)).ok_or("")
			coloured = List.any(sport_hues, |h| List.contains(h.sports, head))
			coloured != List.contains(neutral_sports, head)
		},
	)

	# the CIEDE2000 port reproduces Sharma, Wu and Dalal's published test
	# pairs, among them an achromatic one and one whose mean hue wraps
	expect List.all(
		[
			{ p: { l: 50.0, a: 2.6772, b: -79.7751 }, q: { l: 50.0, a: 0.0, b: -82.7485 }, de: 2.0425 },
			{ p: { l: 50.0, a: -1.0, b: 2.0 }, q: { l: 50.0, a: 0.0, b: 0.0 }, de: 2.3669 },
			{ p: { l: 50.0, a: 2.49, b: -0.001 }, q: { l: 50.0, a: -2.49, b: 0.0011 }, de: 7.2195 },
			{ p: { l: 50.0, a: 2.5, b: 0.0 }, q: { l: 50.0, a: 3.1736, b: 0.5854 }, de: 1.0 },
			{ p: { l: 50.0, a: 2.5, b: 0.0 }, q: { l: 73.0, a: 25.0, b: -18.0 }, de: 27.1492 },
			{ p: { l: 60.2574, a: -34.0099, b: 36.2677 }, q: { l: 60.4626, a: -34.1751, b: 39.4387 }, de: 1.2644 },
			{ p: { l: 2.0776, a: 0.0795, b: -1.135 }, q: { l: 0.9033, a: -0.0636, b: -0.5514 }, de: 0.9082 },
		],
		|x| (de2000(x.p, x.q) - x.de).abs() < 0.0001,
	)

	# every sport colour clears sport_contrast against the panel
	expect List.all(sport_palette, |c| contrast(c, panel) >= sport_contrast)

	# every sport's work block, the grey of a sport with no colour among
	# them, lifts at least block_step over the card and less than 0.03
	# beyond it, so no sport's block stands out further than another's,
	# but for the swim blue alone, which the ceiling holds below the step
	expect {
		all = List.append(sport_palette, other_c)
		capped = List.keep_if(all, |c| least_alpha(c, 1) > block_ceiling)
		capped == [swim_c]
			and work_alpha(other_c) == block_ceiling
			and List.all(
				all,
				|c| {
					k = contrast(block_seen(c), card)
					if (List.contains(capped, c)) k < block_step else k >= block_step and k < block_step + 0.03
				},
			)
	}

	# the ceiling leaves the cycling, running and rowing blocks at the
	# opacities the step gives them
	expect List.map(["Ride", "Run", "Rowing"], |s| work_alpha(sport_color(s))) == [35, 52, 42]
		and List.all(["Ride", "Run", "Rowing"], |s| work_alpha(sport_color(s)) == least_alpha(sport_color(s), 1))

	# every block stands further from a recovery than the recovery stands
	# from the card (CIEDE2000, normal vision), so a recovery reads as a gap
	# between work blocks; and the capped swim block sits no further from
	# the card than the cycling block does
	expect List.all(List.append(sport_palette, other_c), |c| delta_e(Normal, block_seen(c), rest_seen) > delta_e(Normal, rest_seen, card))
		and delta_e(Normal, block_seen(swim_c), card) < delta_e(Normal, block_seen(sport_color("Ride")), card)

	# over its own block, each sport's line keeps sport_contrast, but for
	# the swim blue, under sport_contrast on the bare card already, which
	# keeps 2.4:1; W′ balance's violet keeps sport_contrast over every
	# block; heart rate's crimson, under sport_contrast even on the plain
	# block, keeps 2.3:1 over every work block
	expect List.all(
		List.append(sport_palette, other_c),
		|c| {
			b = block_seen(c)
			line = contrast(c, b) >= sport_contrast or (c == swim_c and contrast(c, card) < sport_contrast and contrast(c, b) >= 2.4)
			line and contrast(atl_c, b) >= sport_contrast and contrast(hr_c, b) >= 2.3
		},
	)
	expect contrast(hr_c, rest_seen) < sport_contrast

	# the search finds the least opacity: one step less falls short of the
	# step, and a colour no opacity lifts far enough is drawn in full; a
	# work block is its colour at the lesser of that and the ceiling
	expect List.all(sport_palette, |c| contrast(over(card, c, U8.to_f32(least_alpha(c, 1) - 1) / 255.0), card) < block_step)
	expect least_alpha(card, 1) == 255 and work_alpha(card) == block_ceiling
	expect List.all(sport_palette, |c| work_block(c) == Color.with_alpha(c, work_alpha(c)))

	# every pair holding a sport colour, against another sport colour or a
	# meaning colour, meets the rule in normal vision and under each
	# simulated deficiency
	expect {
		sports = List.map(sport_hues, |h| h.color)
		least_cvd = |x, y|
			List.fold(
				[Protan, Deutan, Tritan],
				1000.0,
				|m, v| {
					d = delta_e(v, x, y)
					if (d < m) d else m
				},
			)
		List.all(
			List.map_with_index(sports, |s, i| { s, others: List.concat(List.drop_first(sports, i + 1), List.map(meaning_colors, |m| m.color)) }),
			|x| List.all(x.others, |o| delta_e(Normal, x.s, o) >= sport_apart_normal and least_cvd(x.s, o) >= sport_apart_cvd),
		)
	}

	# every colour drawn as text clears text_contrast on a card, and so on
	# the darker panel and ground too
	expect List.all(text_colors, |t| contrast(t.color, card) >= text_contrast and contrast(t.color, panel) >= text_contrast)

	# a sport colour names its sport in text only where it reads: the swim
	# blue gives the muted ink, the Run pink stays itself
	expect as_text(swim_c) == ink_muted and as_text(sport_color("Run")) == sport_color("Run")

	# no colour the palette defines comes within strava_apart of Strava's
	# orange
	expect List.all(palette_all, |c| delta_e(Normal, c, strava_c) >= strava_apart)

	# the distance refuses what reads as Strava's: an ember orange, a ride
	# orange, an orange coral and a salmon each fall inside it
	expect List.all([0xff6b35, 0xf27b28, 0xe0645b, 0xf0957f], |h| delta_e(Normal, Color.from_hex_rgb(h), strava_c) < strava_apart)

	# the file's colour tokens are design_colors, in order, each with its
	# Theme colour's value and a description; its other tokens are the two
	# faces
	expect {
		colors = List.keep_if(tokens, |t| t.kind == "color")
		List.map(colors, |t| t.path) == List.map(design_colors, |d| d.token)
			and List.all(List.map2(colors, design_colors, |t, d| { t, d }), |x| hex_color(x.t.value) == Ok(x.d.color) and !(Str.is_empty(x.t.description)))
			and List.map(List.keep_if(tokens, |t| t.kind != "color"), |t| t.path) == ["font.prose", "font.data"]
	}

	# every colour the palette defines has a token
	expect List.all(palette_all, |c| List.any(design_colors, |d| d.color == c))

	# the reader takes a token's path from the groups around it and reads
	# only a lowercase six-digit hex as a colour
	expect {
		src = "{\n  \"a\": {\n    \"b\": { \"$type\": \"color\", \"$value\": \"#0a0b0c\", \"$description\": \"x\" }\n  },\n  \"c\": { \"$type\": \"fontFamily\", \"$value\": \"Q\", \"$description\": \"y\", \"$extensions\": { \"stride.file\": \"Q.ttf\" } }\n}"
		token_lines(src) == [{ path: "a.b", kind: "color", value: "#0a0b0c", description: "x", file: "" }, { path: "c", kind: "fontFamily", value: "Q", description: "y", file: "Q.ttf" }]
			and hex_color("#0a0b0c") == Ok(Color.from_hex_rgb(0x0a0b0c)) and hex_color("#0A0B0C") == Err(NotHex) and hex_color("0a0b0c") == Err(NotHex)
	}
}

# the breakpoints: the smallest window is Full, the views' share at half
# the default window and at the narrowest the panel allows is Narrow, and
# a share between is Half
expect Theme.width(980.0) == Full and Theme.width(979.0) == Half and Theme.width(600.0) == Half and Theme.width(500.0) == Narrow and Theme.width(432.0) == Narrow

# the lead is 18 points on a Full view and one step down the ladder, 16,
# below it; the ladder runs largest first, and its last step stays put
expect Theme.lead_size(980.0) == 18.0 and Theme.lead_size(979.0) == 16.0 and Theme.lead_size(600.0) == 16.0 and Theme.lead_size(500.0) == 16.0 and Theme.lead_size(432.0) == 16.0
	and Theme.lead_size(432.0) == Theme.step_down(Theme.lead_size(980.0))
	and Theme.lead_pitch(980.0) == 24.0 and Theme.lead_pitch(432.0) == 22.0
	and Theme.type_ladder == [30.0, 18.0, 16.0, 15.0, 14.0, 13.0, 12.0, 11.0, 10.0]
	and List.all(List.map2(List.drop_last(Theme.type_ladder, 1), List.drop_first(Theme.type_ladder, 1), |a, b| a > b), |x| x)
	and Theme.step_down(10.0) == 10.0 and Theme.step_down(17.0) == 17.0

# a row of four tiles is one row at Full and Half, and two by two at
# Narrow, each pair filling the content's width
expect {
	full = Theme.tile_cell(1470.0, 4, 3, 12.0)
	slim = List.map([0, 1, 2, 3], |i| Theme.tile_cell(500.0, 4, i, 12.0))
	full.row == 0 and Theme.tile_rows(1470.0, 4) == 1 and Theme.tile_rows(500.0, 4) == 2
		and List.map(slim, |c| c.row) == [0, 0, 1, 1]
		and List.all(slim, |c| (c.x + c.w <= Theme.right_edge(500.0) + 0.01) and c.x >= Theme.edge_l - 0.01)
}
