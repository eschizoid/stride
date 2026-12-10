import rr.Color
import core.Sports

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

	# ── the chip row under the nav pills, one geometry on every view ──────
	# Chips stand chip_gap apart inside a group and group_gap apart between
	# groups, or between a group and the title beside it, so a group reads
	# as one control. A chip is chip_w wide, or wider for a label that needs
	# it: chip_char_w per character (generous against the 12 px data face's
	# advance) and chip_px either side. The content under the row starts
	# row_gap below it.
	chip_top : F32
	chip_top = 64
	chip_bottom : F32
	chip_bottom = 86
	chip_w : F32
	chip_w = 46
	chip_char_w : F32
	chip_char_w = 7.5
	chip_gap : F32
	chip_gap = 8
	group_gap : F32
	group_gap = 24
	row_gap : F32
	row_gap = 14

	body_top : F32
	body_top = chip_bottom + row_gap

	chip_w_for : Str -> F32
	chip_w_for = |label| F32.max(chip_w, U64.to_f32(Str.count_utf8_bytes(label)) * chip_char_w + 2.0 * chip_px)

	# a group of chips laid left to right from x0: each chip's left edge and
	# width, chip_gap apart
	chip_run : F32, List(Str) -> List({ x : F32, w : F32 })
	chip_run = |x0, labels| {
		st = List.fold(
			labels,
			{ at: x0, out: [] },
			|acc, l| {
				w = chip_w_for(l)
				{ at: acc.at + w + chip_gap, out: List.append(acc.out, { x: acc.at, w }) }
			},
		)
		st.out
	}

	# where a run of chips ends: its last chip's right edge, x0 for none
	run_end : F32, List(Str) -> F32
	run_end = |x0, labels|
		match List.last(chip_run(x0, labels)) {
			Ok(c) => c.x + c.w
			Err(_) => x0
		}

	# the chip of a run under x, by index
	run_at : List({ x : F32, w : F32 }), F32 -> Try(U64, [Miss])
	run_at = |run, x|
		match List.find_first(List.map_with_index(run, |c, i| { c, i }), |e| x >= e.c.x and x <= e.c.x + e.c.w) {
			Ok(e) => Ok(e.i)
			Err(_) => Err(Miss)
		}

	# Every chip row ends on the right edge. The range chips are one group
	# wherever they stand, from a left edge x0 their view picks: on the form
	# board the status chip, status_w wide, ends on the right edge and the
	# range group ends group_gap short of it (range_x0).
	status_w : F32
	status_w = 216

	status_x : F32 -> F32
	status_x = |ww| right_edge(ww) - status_w

	range_labels : List(Str)
	range_labels = ["30d", "60d", "90d"]

	range_span : F32
	range_span = run_end(0, range_labels)

	range_x0 : F32 -> F32
	range_x0 = |ww| status_x(ww) - group_gap - range_span

	range_box_at : F32, U64 -> { x : F32, y : F32, w : F32, h : F32 }
	range_box_at = |x0, i| {
		c = (List.get(chip_run(x0, range_labels), i)) ?? { x: 0, w: 0 }
		{ x: c.x, y: chip_top, w: c.w, h: chip_bottom - chip_top }
	}

	# the range chip under a point, by index, for a group starting at x0
	range_hit : F32, F32, F32 -> Try(U64, [Miss])
	range_hit = |x0, x, y| if (y < chip_top or y > chip_bottom) Err(Miss) else run_at(chip_run(x0, range_labels), x)

	# the form board's range chips
	range_box : F32, U64 -> { x : F32, y : F32, w : F32, h : F32 }
	range_box = |ww, i| range_box_at(range_x0(ww), i)

	range_at : F32, F32, F32 -> Try(U64, [Miss])
	range_at = |ww, x, y| range_hit(range_x0(ww), x, y)

	# ── the palette: one colour per meaning (issue #825) ─────────────────
	# The ground is near-black. The three load lines take the logo's colours:
	# azure fitness from the S's middle, violet fatigue from the summit
	# arrow, teal form from the S's foot. Fatigue's violet sits at 3.9:1 on
	# the panel, so it marks lines and dots and never colours text. Every
	# colour here clears 3:1 on the panel, the least a 2 px line needs.
	bg : Color.Rgba
	bg = Color.from_hex_rgb(0x0b0b0e)
	panel : Color.Rgba
	panel = Color.from_hex_rgb(0x131318)
	card : Color.Rgba
	card = Color.from_hex_rgb(0x1b1b22)
	ink_muted : Color.Rgba
	ink_muted = Color.from_hex_rgb(0xb1bccb)
	ink_faint : Color.Rgba
	ink_faint = Color.from_hex_rgb(0x8998aa)
	ctl_c : Color.Rgba
	ctl_c = Color.from_hex_rgb(0x3cb6f5)
	atl_c : Color.Rgba
	atl_c = Color.from_hex_rgb(0x8c47f8)
	# form, and anything that improved
	tsb_c : Color.Rgba
	tsb_c = Color.from_hex_rgb(0x01e2c7)
	# something that broke a rule or got worse
	alarm_c : Color.Rgba
	alarm_c = Color.from_hex_rgb(0xe0645b)
	# a loss too small to alarm: the soft coral a period comparison writes a
	# modest drop in, alarm_c kept for a large one
	loss_c : Color.Rgba
	loss_c = Color.from_hex_rgb(0xf0957f)
	# heart rate, wherever it is drawn: a crimson apart from alarm's coral,
	# so a heart-rate line never reads as "worse". Against coral it differs
	# mostly in lightness (OKLab distance 12 in normal vision, 10 or more
	# under protan and deutan simulation), which is what keeps the two apart
	# for a red-blind reader; 3.4:1 on the panel
	hr_c : Color.Rgba
	hr_c = Color.from_hex_rgb(0xd0143f)
	# the quiet grey of a line that only joins two marks and carries no
	# meaning of its own
	link_c : Color.Rgba
	link_c = Color.from_hex_rgb(0x5a6372)
	# the reward pair: gold for earned things (a peak, a best, a record, a
	# level, a test), ember for the streak
	gold_c : Color.Rgba
	gold_c = Color.from_hex_rgb(0xffc857)
	ember_c : Color.Rgba
	ember_c = Color.from_hex_rgb(0xff6b35)
	# the brightest ink: headline text, a lit chip's label, a value label
	ink : Color.Rgba
	ink = Color.from_hex_rgb(0xffffff)
	# lifting's one colour, on every view: the lifts, the plan's lifting
	# sessions and the strength family's sport colour
	strength_c : Color.Rgba
	strength_c = Color.from_hex_rgb(0x857013)
	# the faint violet the window's backdrop glows with at its top
	glow_c : Color.Rgba
	glow_c = Color.from_hex_rgb(0x232332)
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
	# alarm coral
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
	# first, in a ramp of its own rather than a meaning's: azure, an azure
	# leaning teal, teal, gold and ember. It is the one data colour that
	# names no meaning, and only playback wears it.
	speed_ramp : List(Color.Rgba)
	speed_ramp = [ctl_c, Color.rgb(62, 177, 219), tsb_c, gold_c, ember_c]

	# a heat pass's ink: one 255th of white, so passes drawn with added
	# colours sum to a count per pixel, which the heat's shader tone-maps
	# into the volume ramp
	count_c : Color.Rgba
	count_c = Color.rgba(1, 1, 1, 255)

	# the plan's weather icons: sun in the gold, wet skies in the map's
	# water blue rather than fitness azure, a storm in the alarm coral, and
	# the grey skies in the inks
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
	# the trace's blocks: a work interval, a recovery, anything else
	a_work : U8
	a_work = 52
	a_rest : U8
	a_rest = 36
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
	a_ghost = 120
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
	bar_r : F32
	bar_r = 4
	stack_gap : F32
	stack_gap = 2
	seg_r : F32
	seg_r = 2
	line_w : F32
	line_w = 2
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
	dot_r = 4
	dot_mid_r : F32
	dot_mid_r = 6
	dot_big_r : F32
	dot_big_r = 8
	# a sparkline's last point, small enough to sit on its line
	dot_end_r : F32
	dot_end_r = 3
	# the two dots a period comparison sets on its track, one size for both
	dot_track_r : F32
	dot_track_r = 5.5
	# the connector joining a range's two dots: a hair, as the grid is
	range_w : F32
	range_w = 1
	chip_r : F32
	chip_r = 6
	chip_px : F32
	chip_px = 8
	chip_py : F32
	chip_py = 3
	swatch : F32
	swatch = 10
	swatch_r : F32
	swatch_r = 2
	key_line_w : F32
	key_line_w = 14
	key_line_h : F32
	key_line_h = 3
	key_dot_r : F32
	key_dot_r = 5
	card_r : F32
	card_r = 8
	# the heat calendar's day cells and the gold ring around an event day
	cell_r : F32
	cell_r = 3
	ring_r : F32
	ring_r = 4
	# the map: its panel's corners, the casing under the route a card is
	# up for, and in playback a moving marker, its halo, and a finished one
	map_r : F32
	map_r = 10
	casing_w : F32
	casing_w = 5
	head_r : F32
	head_r = 2.4
	head_halo_r : F32
	head_halo_r = 5
	head_done_r : F32
	head_done_r = 2
	# the plan view's quest pips, the stripe down today's card and the
	# ladder's type pills
	pip_r : F32
	pip_r = 4
	pill_r : F32
	pill_r = 5
	stub_h : F32
	stub_h = 3
	gauge_h : F32
	gauge_h = 6
	scroll_w : F32
	scroll_w = 3
	# how far a wheel notch moves a list kept in pixels: a lift row's height,
	# the step the lifts list moves a row at a time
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
	zone_ramp = [Color.from_hex_rgb(0x4d5a68), easy_c, moderate_c, Color.from_hex_rgb(0xb57a7a), hard_c]

	# Sport IDENTITY colours, one per row: the six families in the order of
	# the shared sports table, then yoga and pilates, which no family holds
	# and which share one colour. A sport wears its FAMILY's colour, so every
	# member of a family shares one and the same sport matches on every view;
	# a sport outside every family wears its own row's. A sport with no row
	# wears other_c, the neutral grey, rather than borrow a colour that
	# means something else.
	#
	# Swim's periwinkle, walking's sage and yoga's orchid were chosen apart
	# from the four sport colours before them and from every meaning colour;
	# the expects under this table hold the margins: 3:1 contrast on the
	# panel, the least a 2 px line needs, and an OKLab distance of 10 in
	# normal vision and 6 under simulated protanopia, deuteranopia and
	# tritanopia from each of those colours and from each other.
	swim_c : Color.Rgba
	swim_c = Color.from_hex_rgb(0x7788ff)
	walk_c : Color.Rgba
	walk_c = Color.from_hex_rgb(0xafe195)
	yoga_c : Color.Rgba
	yoga_c = Color.from_hex_rgb(0xa33db7)

	sport_hues : List({ sports : List(Str), color : Color.Rgba })
	sport_hues = [
		{ sports: ["Ride"], color: Color.from_hex_rgb(0xf27b28) },
		{ sports: ["Run"], color: Color.from_hex_rgb(0xc25f98) },
		{ sports: ["Rowing"], color: Color.from_hex_rgb(0x5cbf7f) },
		{ sports: ["Swim"], color: swim_c },
		{ sports: ["Walk"], color: walk_c },
		{ sports: ["WeightTraining"], color: strength_c },
		{ sports: ["Yoga", "Pilates"], color: yoga_c },
	]

	sport_palette : List(Color.Rgba)
	sport_palette = List.map(sport_hues, |h| h.color)

	# a sport's colour: its family's row, by the family's head
	# (Sports.canonical), or the row naming a sport no family holds
	sport_color : Str -> Color.Rgba
	sport_color = |sport| {
		canon = Sports.canonical(sport)
		match List.first(List.keep_if(sport_hues, |h| List.contains(h.sports, canon))) {
			Ok(h) => h.color
			Err(_) => other_c
		}
	}

	# every row's colour is its sport's, and the seven are distinct
	expect List.map(["Ride", "Run", "Rowing", "Swim", "Walk", "WeightTraining", "Yoga"], sport_color) == sport_palette
	expect List.len(sport_palette) == 7 and List.all(sport_palette, |a| List.count_if(sport_palette, |b| b == a) == 1)

	# a family's members share its colour, so a Workout and a WeightTraining
	# session read as the same sport wherever both appear, as a hike and a
	# walk do; yoga and pilates share theirs
	expect sport_color("Workout") == sport_color("WeightTraining")
	expect sport_color("GravelRide") == sport_color("Ride") and sport_color("VirtualRow") == sport_color("Rowing")
	expect sport_color("Hike") == walk_c and sport_color("OpenWaterSwim") == swim_c and sport_color("Pilates") == yoga_c

	# strength is one colour everywhere: the family's sport colour is the
	# lifting colour
	expect sport_color("WeightTraining") == strength_c

	# a sport with no row is the neutral grey, which no row wears
	expect List.all(["Crossfit", "Elliptical", "other"], |s| sport_color(s) == other_c)
	expect !(List.contains(sport_palette, other_c))

	# every sport colour clears 3:1 against the panel (WCAG relative
	# luminance), the least a 2 px line needs to read
	expect {
		lin = |c| {
			v = U8.to_f64(c) / 255.0
			if (v <= 0.04045) (v / 12.92) else ((v + 0.055) / 1.055).pow(2.4)
		}
		lum = |c| 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
		List.all(sport_palette, |c| (lum(c) + 0.05) / (lum(panel) + 0.05) >= 3.0)
	}

	# Swim, walking and yoga stand apart from the four sport colours before
	# them, every meaning colour, the neutral grey and each other: an OKLab
	# distance (scaled by 100) of at least 10 in normal vision and 6 under
	# protanopia, deuteranopia and tritanopia, simulated by Machado, Oliveira
	# and Fernandes' full-severity matrices on linear RGB
	expect {
		lin = |c| {
			v = U8.to_f64(c) / 255.0
			if (v <= 0.04045) (v / 12.92) else ((v + 0.055) / 1.055).pow(2.4)
		}
		unit = |x| if (x < 0.0) 0.0 else if (x > 1.0) 1.0 else x
		sim = |m, c| {
			r = lin(c.r)
			g = lin(c.g)
			b = lin(c.b)
			{ r: unit(m.r.x * r + m.r.y * g + m.r.z * b), g: unit(m.g.x * r + m.g.y * g + m.g.z * b), b: unit(m.b.x * r + m.b.y * g + m.b.z * b) }
		}
		oklab = |p| {
			l = (0.4122214708 * p.r + 0.5363325363 * p.g + 0.0514459929 * p.b).pow(1.0 / 3.0)
			m = (0.2119034982 * p.r + 0.6806995451 * p.g + 0.1073969566 * p.b).pow(1.0 / 3.0)
			s = (0.0883024619 * p.r + 0.2817188376 * p.g + 0.6299787005 * p.b).pow(1.0 / 3.0)
			{
				l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
				a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
				b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
			}
		}
		normal = { r: { x: 1.0, y: 0.0, z: 0.0 }, g: { x: 0.0, y: 1.0, z: 0.0 }, b: { x: 0.0, y: 0.0, z: 1.0 } }
		protan = { r: { x: 0.152286, y: 1.052583, z: -0.204868 }, g: { x: 0.114503, y: 0.786281, z: 0.099216 }, b: { x: -0.003882, y: -0.048116, z: 1.051998 } }
		deutan = { r: { x: 0.367322, y: 0.860646, z: -0.227968 }, g: { x: 0.280085, y: 0.672501, z: 0.047413 }, b: { x: -0.011820, y: 0.042940, z: 0.968881 } }
		tritan = { r: { x: 1.255528, y: -0.076749, z: -0.178779 }, g: { x: -0.078411, y: 0.930809, z: 0.147602 }, b: { x: 0.004733, y: 0.691367, z: 0.303900 } }
		dist = |m, x, y| {
			p = oklab(sim(m, x))
			q = oklab(sim(m, y))
			100.0 * ((p.l - q.l) * (p.l - q.l) + (p.a - q.a) * (p.a - q.a) + (p.b - q.b) * (p.b - q.b)).sqrt()
		}
		added = [swim_c, walk_c, yoga_c]
		others = List.concat(List.keep_if(sport_palette, |c| !(List.contains(added, c))), [ctl_c, atl_c, tsb_c, hr_c, gold_c, alarm_c, other_c])
		apart = |c, d| List.all([{ m: normal, least: 10.0 }, { m: protan, least: 6.0 }, { m: deutan, least: 6.0 }, { m: tritan, least: 6.0 }], |v| dist(v.m, c, d) >= v.least)
		List.len(others) == 11 and List.all(added, |c| List.all(List.concat(others, List.drop_if(added, |d| d == c)), |d| apart(c, d)))
	}
}

# the range group ends a group gap short of the status chip, which ends on
# the right edge, and its chips stand chip_gap apart, at every width
expect List.all(
	[980.0, 1470.0, 2560.0],
	|w| {
		last = Theme.range_box(w, 2)
		(last.x + last.w + Theme.group_gap - Theme.status_x(w)).abs() < 0.01
			and (Theme.status_x(w) + Theme.status_w - Theme.right_edge(w)).abs() < 0.01
			and ((Theme.range_box(w, 1)).x - ((Theme.range_box(w, 0)).x + (Theme.range_box(w, 0)).w) - Theme.chip_gap).abs() < 0.01
			and Theme.range_at(w, (Theme.range_box(w, 1)).x + 1.0, Theme.chip_top + 1.0) == Ok(1)
			and Theme.range_at(w, last.x + last.w + 1.0, Theme.chip_top + 1.0) == Err(Miss)
	},
)
