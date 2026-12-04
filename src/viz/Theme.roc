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

	# the stride brand palette: near-black ground, blue fitness, violet fatigue,
	# teal form (the logo triad's accent)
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
	ctl_c = Color.from_hex_rgb(0x4f8ef7)
	atl_c : Color.Rgba
	atl_c = Color.from_hex_rgb(0xa66bfa)
	tsb_c : Color.Rgba
	tsb_c = Color.from_hex_rgb(0x2dd4bf)
	# the ramp's hot end, reused wherever something broke a rule
	alarm_c : Color.Rgba
	alarm_c = Color.from_hex_rgb(0xe0645b)
	# a loss too small to alarm: the soft coral a period comparison writes a
	# modest drop in, alarm_c kept for a large one
	loss_c : Color.Rgba
	loss_c = Color.from_hex_rgb(0xf0957f)
	# the quiet grey of a line that only joins two marks and carries no
	# meaning of its own
	link_c : Color.Rgba
	link_c = Color.from_hex_rgb(0x5a6372)
	# the reward pair: gold for earned things (levels, records, a finished
	# week), ember for the streak
	gold_c : Color.Rgba
	gold_c = Color.from_hex_rgb(0xffc857)
	ember_c : Color.Rgba
	ember_c = Color.from_hex_rgb(0xff6b35)
	# the brightest ink: headline text, a lit chip's label, the comet's head
	ink : Color.Rgba
	ink = Color.from_hex_rgb(0xffffff)
	# lifting's own colour: the lifts view's sets and tonnage, the plan's
	# lifting sessions
	strength_c : Color.Rgba
	strength_c = Color.from_hex_rgb(0xd8c27a)
	# the faint violet the window's backdrop glows with at its top
	glow_c : Color.Rgba
	glow_c = Color.from_hex_rgb(0x232332)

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
	# a year's name under the career chart, fully risen
	a_year : U8
	a_year = 200
	# a line that is not the measured one: a running month's or a thin
	# month's join, a ring around a point with no measured value
	a_dim : U8
	a_dim = 150
	# the board's daily load under its lines, the fitness area under
	# fitness, and the crosshair on the day in focus
	a_rug : U8
	a_rug = 55
	a_area : U8
	a_area = 12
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
	range_w : F32
	range_w = 2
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

	# the intensity ramp for time-in-zone bars: easy cool to hard hot
	zone_ramp : List(Color.Rgba)
	zone_ramp = [Color.from_hex_rgb(0x4d5a68), Color.from_hex_rgb(0x4f8ef7), Color.from_hex_rgb(0x2dd4bf), Color.from_hex_rgb(0xd8c27a), Color.from_hex_rgb(0xe0645b)]

	# sport IDENTITY colours, deliberately a DIFFERENT hue set from zone_ramp:
	# the composition bar used to recycle the intensity ramp by position, so a
	# colour meant "this sport" in one place and "hard effort" in another, and
	# two sports could share one colour. These are keyed to the sport's FAMILY
	# (sport_color) so a sport wears the same colour every render and every
	# view, and the set avoids the ramp's hues so the two scales never read as
	# one.
	#
	# Each hue holds clear of ALL FIVE ramp stops - grey (0x4d5a68), blue
	# (0x4f8ef7), teal (0x2dd4bf), tan (0xd8c27a) and red (0xe0645b): warm
	# orange, violet, spring green, magenta-pink, orchid, indigo, sienna,
	# olive - so no sport reads as a zone. The tan stop is why there is no
	# gold/amber here: that hue is the ramp's, so a sport must not wear it.
	sport_palette : List(Color.Rgba)
	sport_palette = [
		Color.from_hex_rgb(0xf2994a),
		Color.from_hex_rgb(0x9b6cff),
		Color.from_hex_rgb(0x54c98a),
		Color.from_hex_rgb(0xe86ab0),
		Color.from_hex_rgb(0xc678dd),
		Color.from_hex_rgb(0x6a5acd),
		Color.from_hex_rgb(0xb07d55),
		Color.from_hex_rgb(0x8a9a3b),
	]

	# the palette stays LONGER than the families table: its surplus slots are
	# the only place a sport with no family row can go, and sport_color's
	# fallback divides by exactly that surplus - an equal-length palette is a
	# division by zero rather than a near miss, so the margin is asserted here
	# instead of being left to the prose above
	expect List.len(sport_palette) > List.len(Sports.families)

	# a stable colour for a sport, taken from its FAMILY's row in the shared
	# sports table. Independent of what is drawn, so reordering a bar never
	# re-colours a sport and the same sport matches across views; independent
	# of the NAME, so every member of a family shares one colour and two
	# different families can never share one. Every index is in range - the
	# family's own row, or a surplus slot past the table's end - so the Err arm
	# is the type-required fallback for List.get, not a reachable branch.
	sport_color : Str -> Color.Rgba
	sport_color = |sport| {
		# the FAMILY'S position in the shared sports table, not a hash of the
		# name: the table has six rows against eight colours, so every family
		# the engine knows gets a distinct one. A byte-sum hash does not - it
		# put Ride and WeightTraining on the same colour, which is the two
		# sports a mixed athlete trains most. Position here is the table's own
		# order, fixed in source, so it is stable across renders in a way the
		# BAR's order (which sorts by volume) is not.
		canon = Sports.canonical(sport)
		rows = List.map_with_index(Sports.families, |f, i| { f, i })
		slot = match List.first(List.keep_if(rows, |x| List.contains(x.f.sports, canon))) {
			Ok(x) => x.i
			# a sport with no family row is its own population, and it takes
			# only the slots BEYOND the families' own: hashing it across the
			# whole palette would let Yoga or Crossfit wear Ride's colour,
			# which is the collision this function exists to prevent, moved
			# rather than removed. Unknowns may still collide with each other.
			# The spare range is the palette minus the table; keep the palette
			# longer than `Sports.families` or there is nowhere safe to put them.
			Err(_) => {
				h = List.fold(Str.to_utf8(sport), 0, |a, b| a + U8.to_u64(b))
				nfam = List.len(Sports.families)
				nfam + (h % (List.len(sport_palette) - nfam))
			}
		}
		match List.get(sport_palette, slot % List.len(sport_palette)) {
			Ok(c) => c
			Err(_) => ink_faint
		}
	}

	# every sport's colour is a palette member (never the ink_faint fallback,
	# which no in-range index reaches), and the map is FAMILY-keyed, so it is
	# stable across calls and across any reordering of what is drawn
	expect List.contains(sport_palette, sport_color("Ride"))
	expect List.contains(sport_palette, sport_color("WeightTraining"))

	# an unrecognised sport never wears a known family's colour: it draws from
	# the slots past the table's end
	expect sport_color("Yoga") != sport_color("Ride")
	expect sport_color("Crossfit") != sport_color("WeightTraining")
	expect List.contains(sport_palette, sport_color("Yoga"))

	# DISTINCT families get distinct colours - the property a byte-sum hash
	# did not hold, and the pair below is the one it collided on
	expect sport_color("Ride") != sport_color("WeightTraining")
	expect sport_color("Rowing") != sport_color("Ride")
	expect sport_color("Rowing") != sport_color("WeightTraining")
	expect sport_color("Run") != sport_color("Ride")

	# a family's members share its colour, so a Workout and a WeightTraining
	# session read as the same sport wherever both appear
	expect sport_color("Workout") == sport_color("WeightTraining")
	expect sport_color("GravelRide") == sport_color("Ride")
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
