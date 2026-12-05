import rr.Color
import rr.Draw
import rr.Text
import core.Fmt
import core.Sports
import core.Units
import Chrome
import Db
import Hud
import Labels
import Marks
import Scene
import Theme
import Ui

Career :: [].{
	# The whole story: every month since the first session, in the order it
	# happened. The spine is the month-close threshold of the selected family
	# (monthly_threshold): watts for a power family, metres per second for a
	# pace one, so the line rises with fitness either way and only its LABELS
	# change. It is not season's ftp_end, which is a family-weighted daily fold
	# with its own body in ReportSeason. The ground is monthly load, and year
	# bands give the axis its eras. A comet rides the spine on arrival and the
	# header digits rack up beneath it: the reveal animates, the values never
	# do. Every drawn height and position is the datum; only WHEN it appears is
	# staged. Tick-driven throughout, so a V-key recording is regenerable.
	pad : F32
	pad = 64.0

	# the arrival sweep, in ticks: five years wants longer than the form
	# board's half second, and any click completes it (main.roc zeroes
	# view_anim, whose zero means "settled" everywhere). A capture of this
	# view waits the whole sweep out (main.roc's settle_ticks).
	sweep_ticks : U64
	sweep_ticks = 120

	dur : F32
	dur = U64.to_f32(sweep_ticks)

	# eased progress through the sweep: 0 at arrival, 1 settled
	progress : Ui.Model -> F32
	progress = |model| {
		age = model.tick - model.view_anim
		if (model.view_anim == 0 or U64.to_f32(age) >= dur) (1.0)
		else {
			p = U64.to_f32(age) / dur
			1.0 - (1.0 - p) * (1.0 - p)
		}
	}

	# the spine F has cycled to: the index wraps over the families the
	# athlete has, so the renderer and the focus row name the same one at
	# every press; none when the athlete has no family at all
	spine_at : List(Db.CareerSpine), U64 -> Db.CareerSpine
	spine_at = |spines, idx| {
		n = List.len(spines)
		match List.get(spines, (if (n == 0) 0 else idx % n)) {
			Ok(c) => c
			Err(_) => { fam: "", kind: "", rows: [] }
		}
	}

	# the kind of a page whose family has sessions and no threshold trend:
	# its cards and its share of the monthly load still draw, and the empty
	# state stands where the trend line would
	no_trend : Str
	no_trend = "none"

	# the pages F cycles: every family's threshold trends in the order given,
	# then every family the athlete has sessions in and no trend for, widest
	# first by sessions, so no sport the athlete trains is missing from the
	# view. The trends lead, so the page the view opens on draws a line
	# whenever the athlete has one.
	cycle_fams : List(Db.SpineFam), List(Db.CareerSport) -> List(Db.SpineFam)
	cycle_fams = |fams, sports| {
		missing = List.keep_if(fold_families(sports), |f| f.sport != "" and !(List.any(fams, |s| s.fam == f.sport)))
		List.concat(fams, List.map(missing, |f| { fam: f.sport, kind: no_trend, months: 0 }))
	}

	# a sport named in a sentence. A spelling with a plain name, its own or
	# its family's, reads in the words every CLI table uses for the same
	# sessions (core.Sports.plain_name); any other spelling is a sport type
	# a pace curve keeps apart from its family, so it reads as its own
	# words (TrailRun is trail run, beside running)
	sport_word : Str -> Str
	sport_word = |s| if (Sports.has_plain_name(s)) Sports.plain_name(s) else Sports.words_of(s)

	# the sport a page is about, as its heading, cards and legend name it, in
	# plain words on every page, with a trend or without
	page_word : Db.CareerSpine -> Str
	page_word = |cur| sport_word(cur.fam)

	# a card's caption: the quantity and the sport it counts when the two fit
	# the card's width, the quantity alone when the sport's name is too long
	# for it (the heading above the cards names the sport either way)
	card_caption : Str, Str, F32, (Str -> F32) -> Str
	card_caption = |quantity, word, room, width| {
		full = "${quantity} - ${word}"
		if (word == "") quantity else if (width(full) <= room) full else quantity
	}

	# the families a threshold can be derived for and the window can say how:
	# the pace families (a 20-minute best speed) and cycling (a 20-minute
	# best power). Every other sport's page promises nothing; should one of
	# them carry a power meter, its threshold turns the page into a trend.
	threshold_family : Str -> Bool
	threshold_family = |fam| fam == Sports.family_head("bike") or List.contains(Sports.pace_target_families, fam)

	# one session of a family, and several, as a sentence says them
	session_nouns : Str -> { one : Str, many : Str }
	session_nouns = |fam|
		if (fam == "Run") { one: "run", many: "runs" }
		else if (fam == "Ride") { one: "ride", many: "rides" }
		else if (fam == "Rowing") { one: "row", many: "rows" }
		else if (fam == "Swim") { one: "swim", many: "swims" }
		else if (fam == "Walk") { one: "walk", many: "walks" }
		else { one: "session", many: "sessions" }

	# what a page without a trend says where the line would be: what is
	# missing, why, and what would draw it. A threshold is derived from the
	# best 20 minutes of two sessions within 60 days, on the moving clock for
	# pace (a stop breaks the window) and from a power meter for power, or set
	# by a marked test (stride test). A sport outside the threshold families
	# is told it has none, with nothing promised. `cmd` is the command line
	# to type, empty when no test applies.
	EmptyState : { head : Str, lines : List(Str), cmd : Str }

	empty_state : Str -> EmptyState
	empty_state = |fam| {
		word = sport_word(fam)
		n = session_nouns(fam)
		if !(threshold_family(fam)) {
			lifts = if (List.contains(Sports.family("strength"), fam)) ["Your lifts and how they progress are on the lifts tab."] else []
			{ head: "No ${word} trend", lines: List.prepend(lifts, "This page draws a threshold month by month, and ${word} has none."), cmd: "" }
		} else if List.contains(Sports.pace_target_families, fam) {
			test = if (fam == "Run") ({ line: "or mark one 5 km time trial as a test with", cmd: "stride test <activity_id> 5k" }) else if (fam == "Swim") ({ line: "or mark one 400 m and 200 m swim test with", cmd: "stride test <activity_id> css" }) else { line: "", cmd: "" }
			{
				head: "No ${word} trend yet",
				lines: List.concat(
					[
						"This page draws your threshold pace month by month, and no ${n.one} has set one yet.",
						"Two ${n.many} of 20 minutes or more without stopping, within two months, set one${if (test.cmd == "") "." else ","}",
					],
					if (test.line == "") [] else [test.line],
				),
				cmd: test.cmd,
			}
		} else {
			{
				head: "No ${word} trend yet",
				lines: [
					"This page draws your threshold power month by month, and no ${n.one} has set one yet.",
					"Two ${n.many} of 20 minutes or more with a power meter, within two months, set one,",
					"or mark one 20-minute all-out effort as a test with",
				],
				cmd: "stride test <activity_id> ftp20",
			}
		}
	}

	# a spine value at its kind's resolution (Db.spine_scale), in its
	# family's own units - and, for the kilometre family, the ATHLETE's
	# units. Power reads as watts; pace converts the stored SPEED to time
	# over the family's distance, which is what an athlete in that sport
	# actually says. The km family goes through Units.pace_from_speed - the
	# same body the CLI renders with, so the two surfaces cannot disagree on
	# a label by a rounding mode or a constant - and the fixed-distance
	# families round the same way beside it.
	# Tonnage is mass lifted in a month (kg, from strength_sets): under a
	# tonne it reads as whole kg, above as tonnes to one decimal - integer
	# arithmetic on the tenths-of-kg value, so no float rounding mode can
	# disagree between the axis and the peak label. Hours read whole from
	# ten up and to one decimal under it, on the same integer tenths.
	spine_label : [Metric, Imperial], I64, Str, Str -> Str
	spine_label = |units, v, kind, fam|
		if (kind == "power" or kind == "best20_power") "${I64.to_str(v // Db.spine_scale(kind))}W"
		else if (kind == "hours") (if (v >= 100) "${I64.to_str(v // 10)}h" else "${I64.to_str(v // 10)}.${I64.to_str(v % 10)}h")
		else if kind == "tonnage" {
			kg = v // Db.spine_scale(kind)
			if (kg < 1000) "${I64.to_str(kg)}kg"
			else {
				tenths_t = (v + 500) // 1000
				"${I64.to_str(tenths_t // 10)}.${I64.to_str(tenths_t % 10)}t"
			}
		}
		else {
			spd = I64.to_f64(v) / I64.to_f64(Db.spine_scale(kind))
			if fam == "Rowing" or fam == "Swim" {
				u = Sports.pace_unit(fam)
				if (spd <= 0.0) "-" else Fmt.mmss((I64.to_f64(u.dist_m) / spd).round_to_i64_try().ok_or(0))
			} else {
				Units.pace_from_speed(units, spd)
			}
		}

	# The tangent at one month for a MONOTONE cubic (Fritsch-Carlson), in
	# spine-units per month. A Catmull-Rom curve overshoots its own control
	# points, so a smooth line through two months can bulge above the
	# higher one and draw a threshold the athlete never held. This flattens
	# the tangent at every local extremum and limits it to three times the
	# smaller neighbouring slope, which is exactly the condition that keeps
	# the curve inside the data.
	tangent : List(Ui.SpinePt), U64 -> F32
	tangent = |pts, i| {
		at = |k| match List.get(pts, k) {
			Ok(v) => v
			Err(_) => { x: 0.0, y: 0.0, ok: Bool.False }
		}
		here = at(i)
		prev = if (i == 0) here else at(i - 1)
		next = at(i + 1)
		has_prev = i > 0 and prev.ok
		has_next = next.ok
		d_prev = if (has_prev) (here.y - prev.y) else 0.0
		d_next = if (has_next) (next.y - here.y) else 0.0
		# a missing neighbour makes this an endpoint of its run, so the
		# tangent is one-sided. A FLAT neighbouring segment is different:
		# Fritsch-Carlson requires a zero tangent there, or the cubic
		# between two equal values bulges above the plateau and draws an
		# apex the athlete never reached.
		if (!has_prev) (d_next)
		else if (!has_next) (d_prev)
		else if (d_prev == 0.0 or d_next == 0.0) (0.0)
		else if (d_prev * d_next < 0.0) (0.0)
		else {
			m = (d_prev + d_next) / 2.0
			lim = 3.0 * (d_prev).abs().min((d_next).abs())
			if ((m).abs() > lim) ((if (m < 0.0) (-1.0) else 1.0) * lim) else m
		}
	}
	# career_totals groups by sport_type; the composition bar wants FAMILIES,
	# so members are merged on Sports.canonical and the result re-sorted
	# widest-first. The fold pins a family to where its LARGEST member first
	# appeared and only adds to it afterwards, so without the sort a family
	# split evenly across two members could finish larger than one that sat
	# between them and still draw behind it.
	fold_families : List(Db.CareerSport) -> List({ sport : Str, sessions : I64 })
	fold_families = |sports| {
		folded = List.fold(
			sports,
			[],
			|acc, s| {
				c = Sports.canonical(s.sport)
				if List.is_empty(List.keep_if(acc, |x| x.sport == c)) {
					List.append(acc, { sport: c, sessions: s.sessions })
				} else {
					List.map(acc, |x| if (x.sport == c) ({ ..x, sessions: x.sessions + s.sessions }) else x)
				}
			},
		)
		List.sort_with(folded, |a, b| b.sessions.order_relative_to(a.sessions))
	}

	# the share of all sessions, in percent, under which a family is too
	# narrow to read as its own segment of the composition strip
	strip_min_pct : I64
	strip_min_pct = 2

	# the narrowest segment the strip draws, so the smallest family is still
	# a swatch the pointer can find rather than a hairline
	strip_min_w : F32
	strip_min_w = 8.0

	# the strip's segments: families at or above strip_min_pct keep their
	# own segment in the order given; two or more below it fold into one
	# `other` segment at the end. A single small family keeps its own name,
	# since folding one family into `other` would only hide which it is.
	strip_segments : List({ sport : Str, sessions : I64 }) -> List({ sport : Str, sessions : I64 })
	strip_segments = |fams| {
		total = List.fold(fams, 0.I64, |a, f| a + f.sessions)
		small = |f| f.sessions * 100 < total * strip_min_pct
		kept = List.keep_if(fams, |f| !small(f))
		smalls = List.keep_if(fams, small)
		if List.len(smalls) < 2 {
			List.concat(kept, smalls)
		} else {
			List.append(kept, { sport: "other", sessions: List.fold(smalls, 0.I64, |a, f| a + f.sessions) })
		}
	}

	# each segment's width across total_w: proportional to its sessions, never
	# under strip_min_w, and the room the widened segments take comes off the
	# others in proportion, so the strip still ends at total_w
	strip_widths : List(I64), F32 -> List(F32)
	strip_widths = |counts, total_w| {
		tot = List.fold(counts, 0.I64, |a, c| a + c)
		if tot <= 0 {
			[]
		} else {
			raw = List.map(counts, |c| I64.to_f32(c) / I64.to_f32(tot) * total_w)
			floor_sum = List.fold(raw, 0.0, |a, w| if (w < strip_min_w) (a + strip_min_w) else a)
			wide_sum = List.fold(raw, 0.0, |a, w| if (w < strip_min_w) a else a + w)
			scale = if (wide_sum <= 0.0) (1.0) else (total_w - floor_sum) / wide_sum
			List.map(raw, |w| if (w < strip_min_w) strip_min_w else w * scale)
		}
	}

	# the width a label beside the strip's end may take: the right margin
	# (Theme.pad_r) less the 6 px gap after the strip, the panel's 16 px
	# inset from the window edge and 10 px clear of the panel's border
	beside_room : F32
	beside_room = Theme.pad_r - 32.0

	# a strip label's left edge: 6 px into its segment, and never nearer the
	# rail's column than its gap
	lead : F32 -> F32
	lead = |x0| (x0 + 6.0).max(Chrome.gauge_col_w + Chrome.gauge_gap)

	# where a strip segment's name draws. Under the segment, from its left
	# edge or a gap past the rail's column (Chrome.gauge_col_w) when the
	# segment starts left of that, when it fits inside the segment's width,
	# so it never runs onto a neighbour nor reads as one line with the
	# gauge's "level" on the same row. Failing
	# that, the last segment names itself beside the strip's end, in the
	# right margin, which holds nothing else at the strip's height; the
	# families too small to label are the ones strip_segments puts last, so
	# the smallest family is the one that gets this spot. Otherwise nowhere.
	strip_label_at : { x0 : F32, seg : F32, lw : F32, last : Bool } -> [Under(F32), Beside(F32), Unlabeled]
	strip_label_at = |s|
		if (lead(s.x0) + s.lw + 6.0 <= s.x0 + s.seg - 1.5) Under(lead(s.x0))
		else if (s.last and s.lw <= beside_room) Beside(s.x0 + s.seg + 6.0)
		else Unlabeled

	# the monthly-bar legend shares the gutter under the curve with the
	# valley's label, so it takes the half of the plot the valley is not on
	legend_left : F32, F32, F32 -> Bool
	legend_left = |valley_x, plot_l, plot_r| valley_x > (plot_l + plot_r) / 2.0

	# what the arc on screen measures, said after its family
	unit_note : [Metric, Imperial], Str, Str -> Str
	unit_note = |units, kind, fam|
		if (kind == "power") "threshold watts"
		# a fallback names what it measures and never says threshold: a month's
		# best 20 minutes is an effort, not a threshold
		else if (kind == "best20_power") "best 20 min watts per month"
		else if (kind == "best20_pace") "best 20 min pace${Sports.pace_label_for(units, fam)} per month"
		else if (kind == "hours") "hours per month"
		# the withheld months are the honest gaps: a month where under a
		# third of the sessions carry sets is a biased sample, and the view
		# refuses to draw it (the rule lives in monthly_threshold's tonnage
		# arm; a refused month bridges with dashes like any unmeasured one)
		else if (kind == "tonnage") "monthly tonnage (kg lifted; thin months bridge as gaps)"
		else "threshold pace${Sports.pace_label_for(units, fam)}"

	subtitle : Ui.Model -> Str
	subtitle = |model| {
		cur = spine_at(model.career_spines, model.spine_idx)
		switch_note = if (List.len(model.career_spines) > 1) "   F  next sport" else ""
		if (cur.fam == "") "career - every month since the first session"
		else if (cur.kind == no_trend) "career - ${page_word(cur)}${switch_note}"
		else "career - ${page_word(cur)} ${unit_note(model.units, cur.kind, cur.fam)}${switch_note}"
	}

	# ── the kind chips. A family can carry more than one threshold kind (a
	# run with a power meter has a power arc and a pace arc), and F cycles
	# every arc in the list, so the family on screen gets one chip per kind it
	# holds, right of the subtitle on the chip row: a click shows that kind's
	# arc. A family with a single kind gets none.
	KindChip : { label : Str, idx : U64, x : F32, w : F32, on : Bool }

	kind_chip_top : F32
	kind_chip_top = Theme.chip_top

	kind_chip_bottom : F32
	kind_chip_bottom = Theme.chip_bottom

	kind_chips_at : List(Db.CareerSpine), U64, F32 -> List(KindChip)
	kind_chips_at = |spines, spine_idx, x0| {
		n = List.len(spines)
		cur_i = if (n == 0) 0 else spine_idx % n
		cur = spine_at(spines, spine_idx)
		same = List.keep_if(List.map_with_index(spines, |s, i| { s, i }), |x| cur.fam != "" and x.s.fam == cur.fam)
		if (List.len(same) < 2) []
		else List.map2(same, Theme.chip_run(x0, List.map(same, |x| chip_word(x.s.kind))), |x, c| { label: chip_word(x.s.kind), idx: x.i, x: c.x, w: c.w, on: x.i == cur_i })
	}

	kind_chips : Ui.Model -> List(KindChip)
	kind_chips = |model| {
		w = model.font.measure({ text: subtitle(model), size: 14.0, spacing: Text.default_spacing }).width
		kind_chips_at(model.career_spines, model.spine_idx, Theme.edge_l + w + Theme.group_gap)
	}

	# the spine index under x on the chip row, if a kind chip is there
	kind_chip_at : List(KindChip), F32 -> Try(U64, [None])
	kind_chip_at = |chips, x|
		match List.find_first(chips, |c| x >= c.x and x <= c.x + c.w) {
			Ok(c) => Ok(c.idx)
			Err(_) => Err(None)
		}

	# a test marks the spine of its own family AND threshold signal: a run's
	# power test belongs on the run power spine, never on its pace spine
	marks_spine : { fam : Str, month : Str, kind : Str, signal : Str }, Str, Str -> Bool
	marks_spine = |t, fam, kind| t.fam == fam and t.signal == kind

	# ── the layout the drawing, the scene and the gate share ───────────────
	# the arc on screen and the story's frame: one of the loaded family arcs
	# (F cycles them, so an athlete who rides AND rows sees each story), its
	# months, the sweep's progress and the camera, the plot's rows, and the
	# spine's scale.
	#
	# A spine needs a series before it is a trajectory: under spine_need
	# measured months the arc withholds its stroke and the view says what it
	# is waiting for instead (withheld_note). One point is a dot the athlete
	# reads as a verdict, a lone threshold month carries no low, high or
	# latest apart from one another, and two tonnage months are a segment, not
	# a career. Zeroing the values in `months` makes every reader of them
	# (stroke, bridge, milestones, the gold celebration, the axis labels) take
	# its no-measurement branch, so one test withholds them all. A threshold
	# is derived only from a 60-day window holding two 20-minute bests, so an
	# athlete with few power or pace sessions can hold a threshold in a
	# single month of a long career.
	#
	# `lo` and `frange` are the value axis (axis_of), which can be wider than
	# the data: fmin and fmax stay the measured extremes.
	Geom : {
		cur : Db.CareerSpine,
		ready : Bool,
		measured : U64,
		months : List(Db.CareerMonth),
		n : U64,
		p : F32,
		plot_l : F32,
		plot_r : F32,
		plot_w : F32,
		line_top : F32,
		line_bot : F32,
		bars_top : F32,
		bars_bot : F32,
		shown : F32,
		head_x : F32,
		fmax : I64,
		fmin : I64,
		lo : I64,
		frange : F32,
		lmax : I64,
	}

	# the measured months a kind's spine needs before it draws a line; a
	# page without a trend has its own empty state and needs none
	spine_need : Str -> U64
	spine_need = |kind| if (kind == "tonnage") 3 else if (kind == no_trend) 0 else 2

	# what a withheld spine says where its line would be. A threshold page
	# exists only for a family with a threshold month, so a withheld one has
	# exactly one.
	withheld_note : Str, U64 -> Str
	withheld_note = |kind, measured|
		if (kind == "tonnage") "tonnage: ${U64.to_str(measured)} of 3 months measured - the line draws at 3"
		else "only one month has a threshold so far - the line starts at the second"

	# ── what a threshold page with too few months draws instead ────────────
	# A threshold derives only from two 20-minute bests within 60 days, so an
	# athlete without a power meter, or without long unbroken efforts, can
	# hold one in a single month of a long career. Such a page draws the best
	# honest measure the athlete does have, in this order: the month's best 20
	# minutes on the threshold's own signal, then the month's moving hours,
	# which every session carries. A measure stands only when it fills
	# spine_need months; with none that does, the page keeps its threshold
	# and the withheld note.
	fallbacks : Str -> List(Str)
	fallbacks = |kind|
		if (kind == "power") ["best20_power", "hours"]
		else if (kind == "pace") ["best20_pace", "hours"]
		else []

	# the months of a series that carry a value
	measured_of : List(Db.CareerMonth) -> U64
	measured_of = |rows| List.len(List.keep_if(rows, |m| m.spine_v > 0))

	# a spine's months, each holding its family's value of `kind` that month
	# (0 when it has none), on the same months, loads and open month
	with_measure : Db.CareerSpine, List(Db.SpineRow), Str -> Db.CareerSpine
	with_measure = |s, ms, kind| {
		mine = List.keep_if(ms, |m| m.fam == s.fam and m.kind == kind)
		{ fam: s.fam, kind, rows: List.map(s.rows, |r| { ..r, spine_v: List.fold(mine, 0, |a, m| if (m.month == r.month) m.spine_v else a) }) }
	}

	# the page a spine draws: itself when it has the months it needs, else
	# the first of its fallbacks that does, else itself
	resolve_spine : Db.CareerSpine, List(Db.SpineRow) -> Db.CareerSpine
	resolve_spine = |s, ms|
		if (measured_of(s.rows) >= spine_need(s.kind)) s
		else {
			ready = List.keep_if(List.map(fallbacks(s.kind), |k| with_measure(s, ms, k)), |c| measured_of(c.rows) >= spine_need(c.kind))
			List.first(ready) ?? s
		}

	# every page resolved, in the order given; a page whose family and kind
	# an earlier page already draws is dropped, so a family whose power and
	# pace pages both fall back to its hours draws them once
	resolve_spines : List(Db.CareerSpine), List(Db.SpineRow) -> List(Db.CareerSpine)
	resolve_spines = |spines, ms|
		List.fold(
			List.map(spines, |s| resolve_spine(s, ms)),
			[],
			|acc, s| if (List.any(acc, |x| x.fam == s.fam and x.kind == s.kind)) acc else List.append(acc, s),
		)

	# a kind as its chip says it
	chip_word : Str -> Str
	chip_word = |kind|
		if (kind == "best20_power") "20 min power"
		else if (kind == "best20_pace") "20 min pace"
		else kind

	# The value axis around the measured extremes, in the spine's scaled
	# units: the data's own range when it spans at least a fifth of the
	# highest value, and otherwise that fifth centred on the data. A flat
	# series then sits mid-plot on an axis whose quarter marks are distinct
	# values, rather than on the floor of a range of zero; and a nearly flat
	# one is not stretched to the plot's height, which would draw a few
	# watts as a climb.
	axis_of : I64, I64 -> { lo : I64, span : I64 }
	axis_of = |fmin, fmax| {
		d = fmax - fmin
		least = I64.max(fmax // 5, 10)
		if (d >= least) { lo: fmin, span: d } else { lo: fmin - (least - d) // 2, span: least }
	}

	# The quarter marks' labels, bottom up, at the axis's values in the
	# family's units. A mark whose label equals the one below it carries
	# none: a label states the value its line is at, and at a label's
	# resolution two lines can round to one value.
	axis_ticks : [Metric, Imperial], Str, Str, I64, I64 -> List({ q : F32, label : Str })
	axis_ticks = |units, kind, fam, lo, span|
		(
			List.fold(
				grid_qs,
				{ prev: "", out: [] },
				|st, q| {
					label = spine_label(units, lo + (F32.to_i64_try(q * I64.to_f32(span)) ?? 0), kind, fam)
					if (label == st.prev) st else { prev: label, out: List.append(st.out, { q, label }) }
				},
			)
		).out

	# the quarter marks' labels the page writes: axis_ticks on its axis, and
	# none on an unmeasured scale (fmax 0, the withheld-spine state), where
	# they would caption a ruler with nothing on it
	page_ticks : Ui.Model, Geom -> List({ q : F32, label : Str })
	page_ticks = |model, g| if (g.fmax > 0) axis_ticks(model.units, g.cur.kind, g.cur.fam, g.lo, F32.to_i64_try(g.frange) ?? 0) else []

	geom : Ui.Model -> Geom
	geom = |model| {
		cur = spine_at(model.career_spines, model.spine_idx)
		measured = List.len(List.keep_if(cur.rows, |m| m.spine_v > 0))
		ready = measured >= spine_need(cur.kind)
		months = if (ready) cur.rows else List.map(cur.rows, |m| { ..m, spine_v: 0 })
		n = List.len(months)
		nf = U64.to_f32(n)
		p = progress(model)
		plot_l = pad
		plot_r = model.win.w - Theme.pad_r
		plot_w = plot_r - plot_l
		# the camera pulls back: early in the sweep the axis frames only the
		# months that have arrived, and widens to the true full range as more
		# do. It lands exactly on the full range, since the settled view is
		# the honest one. The floor keeps a two-month career from filling the
		# window at one bar per screen.
		shown = (nf * p).max(8.0).min(nf)
		# spine scale from the measured points only; 0 means that family had
		# no scored session that month
		fmax = List.fold(months, 0.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		fmin = List.fold(months, fmax, |a, m| if (m.spine_v > 0 and m.spine_v < a) m.spine_v else a)
		axis = axis_of(fmin, fmax)
		{
			cur,
			ready,
			measured,
			months,
			n,
			p,
			plot_l,
			plot_r,
			plot_w,
			line_top: 208.0,
			# the gutter between line_bot and bars_top is kept clear of both the
			# curve and the bars: the valley's label and the bar legend live in it
			line_bot: model.win.h - 196.0,
			bars_top: model.win.h - 168.0,
			bars_bot: model.win.h - 92.0,
			shown,
			head_x: plot_l + (if (shown >= nf) (p) else 1.0) * plot_w,
			fmax,
			fmin,
			lo: axis.lo,
			frange: I64.to_f32(axis.span),
			lmax: List.fold(months, 1.I64, |a, m| if (m.load > a) m.load else a),
		}
	}

	xf : Geom, U64 -> F32
	xf = |g, i| g.plot_l + (U64.to_f32(i) + 0.5) / g.shown * g.plot_w

	yf : Geom, I64 -> F32
	yf = |g, v| g.line_bot - (I64.to_f32(v - g.lo) / g.frange) * (g.line_bot - g.line_top)

	# the KPI cards' row: four cards of card_w, spread to the plot's edges
	card_w : F32
	card_w = 196.0

	card_top : F32
	card_top = 96.0

	card_h : F32
	card_h = 64.0

	card_box : F32, I64 -> Labels.Rect
	card_box = |win_w, i| {
		gap = (win_w - 72.0 - card_w * 4.0) / 3.0
		{ x: 36.0 + I64.to_f32(i) * (card_w + gap), y: card_top, w: card_w, h: card_h }
	}

	# the character sheet's chips: level and tier with the XP bar, and the
	# streak beside them, each only with hours on record and a streak running
	level_box : F32 -> Labels.Rect
	level_box = |win_w| { x: Theme.right_edge(win_w) - 196.0, y: 62.0, w: 196.0, h: 26.0 }

	streak_box : F32 -> Labels.Rect
	streak_box = |win_w| { x: Theme.right_edge(win_w) - 196.0 - 110.0, y: 62.0, w: 100.0, h: 26.0 }

	# where the streak text starts, right of the flame; the draw site and the
	# expect that keeps the flame clear of the text both read it
	streak_text_x : F32 -> F32
	streak_text_x = |win_w| streak_box(win_w).x + 26.0

	# the flame's square at the chip's left, ending before streak_text_x
	flame_box : F32 -> Labels.Rect
	flame_box = |win_w| {
		sb = streak_box(win_w)
		{ x: sb.x + 5.0, y: sb.y + 4.0, w: 18.0, h: 18.0 }
	}

	# where the header row's left part ends: the subtitle, or the last kind
	# chip after it
	head_end : Ui.Model, Scene.Measure -> F32
	head_end = |model, measure| List.fold(kind_chips(model), 36.0 + measure(subtitle(model), 14.0, Data), |a, kc| F32.max(a, kc.x + kc.w))

	# The character sheet's chips share the header row with the subtitle and
	# the kind chips, and yield to them: a chip shows only with sheet_gap of
	# air between it and them, and the streak only beside a level chip. The
	# rail's hover sheet carries the level, the tier and the streak either way.
	sheet_gap : F32
	sheet_gap = 10.0

	sheet : Ui.Model, Scene.Measure -> { level : Bool, streak : Bool }
	sheet = |model, measure| {
		end = head_end(model, measure)
		level = Hud.total_hours(model.career_sports) > 0 and level_box(model.win.w).x >= end + sheet_gap
		{ level, streak: level and Hud.streak_weeks(model.heat) > 0 and streak_box(model.win.w).x >= end + sheet_gap }
	}

	# the milestones: the valley, the peak and the last measured month, by
	# month index and value; a value of 0 means the spine has none. Each is
	# the latest month at its value, so on a series that never moved the
	# valley and the peak are one month; that month is the peak alone, and
	# the series has no valley, so one point carries one value label.
	Milestones : { valley : { i : U64, f : I64 }, peak : { i : U64, f : I64 }, last : { i : U64, f : I64 } }

	milestones_of : List(Db.CareerMonth) -> Milestones
	milestones_of = |months| {
		idx = List.map_with_index(months, |m, i| { m, i })
		top = List.fold(months, 0.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		valley = List.fold(idx, { i: 0.U64, f: top }, |a, x| if (x.m.spine_v > 0 and x.m.spine_v <= a.f) { i: x.i, f: x.m.spine_v } else a)
		peak = List.fold(idx, { i: 0.U64, f: 0.I64 }, |a, x| if (x.m.spine_v >= a.f and x.m.spine_v > 0) { i: x.i, f: x.m.spine_v } else a)
		{
			valley: if (valley.i == peak.i) { i: valley.i, f: 0 } else valley,
			peak,
			last: List.fold(idx, { i: 0.U64, f: 0.I64 }, |a, x| if (x.m.spine_v > 0) { i: x.i, f: x.m.spine_v } else a),
		}
	}

	milestones : Geom -> Milestones
	milestones = |g| milestones_of(g.months)

	# a peak that IS the last measured month, above a valley of its own, is
	# a record in progress; a series that never moved has set none
	peak_is_now : Milestones -> Bool
	peak_is_now = |ms| ms.peak.i == ms.last.i and ms.peak.f > 0 and ms.valley.f > 0

	# the spine as screen points, `ok` marking a measured month, and the
	# curve drawn between adjacent measured months as short straight steps
	# of a monotone cubic (tangent); an unmeasured month ends one run and
	# starts another
	spine_pts : Geom -> List(Ui.SpinePt)
	spine_pts = |g| List.map_with_index(g.months, |m, i| { x: xf(g, i), y: yf(g, m.spine_v), ok: m.spine_v > 0 })

	spine_steps : U64
	spine_steps = 10

	spine_segs : Geom -> List(Labels.Seg)
	spine_segs = |g| {
		pts = spine_pts(g)
		List.join(
			List.map_with_index(
				pts,
				|pt, i| {
					nxt = List.get(pts, i + 1) ?? { x: 0.0, y: 0.0, ok: Bool.False }
					if pt.ok and nxt.ok {
						m0 = tangent(pts, i)
						m1 = tangent(pts, i + 1)
						at = |s| {
							tt = U64.to_f32(s) / U64.to_f32(spine_steps)
							t2 = tt * tt
							t3 = t2 * tt
							{ x: pt.x + (nxt.x - pt.x) * tt, y: (2.0 * t3 - 3.0 * t2 + 1.0) * pt.y + (t3 - 2.0 * t2 + tt) * m0 + (-2.0 * t3 + 3.0 * t2) * nxt.y + (t3 - t2) * m1 }
						}
						List.map(
							List.map_with_index(List.repeat({}, spine_steps), |_u, k| k),
							|k| {
								a = at(k)
								b = at(k + 1)
								{ x0: a.x, y0: a.y, x1: b.x, y1: b.y }
							},
						)
					} else {
						[]
					}
				},
			),
		)
	}

	# the composition strip's segments: each family, its left edge and its
	# width at the sweep's progress
	comp_y : F32 -> F32
	comp_y = |win_h| win_h - 66.0

	strip : Ui.Model, Geom -> List({ sport : Str, sessions : I64, x0 : F32, seg : F32, last : Bool })
	strip = |model, g| {
		fams = strip_segments(fold_families(model.career_sports))
		ws = strip_widths(List.map(fams, |s| s.sessions), g.plot_r - 36.0)
		n = List.len(fams)
		(
			List.fold(
				List.map_with_index(fams, |s, i| { s, i }),
				{ x0: 36.0, out: [] },
				|st, y| {
					seg = (List.get(ws, y.i) ?? 0.0) * g.p
					{ x0: st.x0 + seg, out: List.append(st.out, { sport: y.s.sport, sessions: y.s.sessions, x0: st.x0, seg, last: y.i + 1 == n }) }
				},
			)
		).out
	}

	# the bars' legend keys: what the ground and the family's share are, and
	# the in-progress mark when a month carries it
	LegendKey : { label : Str, fill : Color.Rgba, base : Color.Rgba, split : Bool }

	legend_keys : Geom -> List(LegendKey)
	legend_keys = |g| {
		fam = g.cur.fam
		List.join([
			[{ label: "monthly load, every sport", fill: Color.with_alpha(Theme.ctl_c, Theme.a_ground), base: Color.with_alpha(Theme.ctl_c, Theme.a_ground), split: Bool.False }],
			if (fam == "") [] else [{ label: page_word(g.cur), fill: Color.with_alpha(Theme.sport_color(fam), Theme.a_mark), base: Color.with_alpha(Theme.sport_color(fam), Theme.a_mark), split: Bool.False }],
			if (List.any(g.months, |m| m.partial)) [{ label: "month in progress", fill: Color.with_alpha(Theme.ctl_c, Theme.a_ground_running), base: if (fam == "") Color.with_alpha(Theme.ctl_c, Theme.a_ground_running) else Color.with_alpha(Theme.sport_color(fam), Theme.a_running), split: Bool.True }] else [],
		])
	}

	# each key's left edge, from the half of the plot the valley is not on
	legend_rows : Geom, Scene.Measure -> List({ k : LegendKey, x : F32 })
	legend_rows = |g, measure| {
		keys = legend_keys(g)
		key_w = |k| 16.0 + measure(k.label, 10.0, Data)
		keys_w = List.fold(keys, 0.0, |a, k| a + key_w(k) + 18.0) - 18.0
		valley_x = xf(g, (milestones(g)).valley.i)
		start = if (legend_left(valley_x, g.plot_l, g.plot_r)) g.plot_l else g.plot_r - keys_w
		(List.fold(keys, { x: start, out: [] }, |st, k| { x: st.x + key_w(k) + 18.0, out: List.append(st.out, { k, x: st.x }) })).out
	}

	legend_y : Geom -> F32
	legend_y = |g| g.bars_top - 16.0

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, sheet_shapes(model, measure))
		shown = sheet(model, measure)
		if shown.level and shown.streak {
			match model.flame {
				Flame(ft) => {
					fb = flame_box(model.win.w)
					Marks.icon!(frame, ft, fb, Theme.ink)
				}
				NoFlame => {}
			}
		}
		g = geom(model)
		if g.n >= 2 {
			Marks.draw!(frame, chart_shapes(model, g))
		}
		Scene.draw!(frame, model, scene(model, measure))
		# the tooltip for the strip segment under the pointer, drawn ABOVE the
		# strip so it never hides the thing it describes, over everything
		if g.n >= 2 {
			match strip_tip(model, g, measure) {
				Ok(tip) => {
					Marks.draw!(frame, List.concat(Marks.card(tip.box), Marks.swatch_bar(tip.box.x + 10.0, tip.box.y + (tip.box.h - Theme.swatch) / 2.0, Theme.sport_color(tip.sport))))
					Scene.draw!(frame, model, Labels.place([tip.text], { boxes: [], segs: [] }))
				}
				Err(_) => {}
			}
		}
		Ok({})
	}

	# the header's marks: the kind chips, and the character sheet's level
	# card with its XP gauge, easing in with the sweep, and its streak card
	sheet_shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	sheet_shapes = |model, measure| {
		win_w = model.win.w
		chips = List.join(
			List.map(
				kind_chips(model),
				|kc| {
					b = { x: kc.x, y: kind_chip_top, w: kc.w, h: kind_chip_bottom - kind_chip_top }
					Marks.toggle(b, if (kc.on) On(Theme.tsb_c) else if (Marks.inside(model.mouse_x, model.mouse_y, b)) Hot else Off)
				},
			),
		)
		shown = sheet(model, measure)
		lb = level_box(win_w)
		level = if (shown.level) List.concat(Marks.card(lb), Marks.gauge({ x: lb.x + 118.0, y: 72.0, w: 66.0, h: Theme.gauge_h }, Hud.xp_frac(Hud.total_hours(model.career_sports)) * progress(model), Theme.gold_c)) else []
		streak = if (shown.level and shown.streak) Marks.card(streak_box(win_w)) else []
		List.join([chips, level, streak])
	}

	# the chart's marks, in the order they stack
	chart_shapes : Ui.Model, Geom -> List(Marks.Shape)
	chart_shapes = |model, g| {
		p = g.p
		sp = { fam: g.cur.fam, kind: g.cur.kind }
		cards = List.join(List.map([0, 1, 2, 3], |i| Marks.card(card_box(model.win.w, i))))
		# faint rules at the quarter marks, labelled in the scene. A page
		# without a trend has no scale to rule, and its empty state stands
		# there instead; a withheld spine has no value axis either, since its
		# dots sit on a scale relative to their own highest, so a rule there
		# would mark no value and its dots carry their own
		grid = if (rules_shown(g)) List.join(List.map(grid_qs, |q| Marks.grid_h(g.plot_l, g.plot_r, g.line_bot - q * (g.line_bot - g.line_top)))) else []
		# the withheld spine withholds the LINE, not the measurements: a line
		# through two points claims a direction two points cannot support,
		# while each measured month still draws as its own dot on a
		# zero-based scale, labelled in the scene
		withheld = if (g.ready) [] else List.join(List.map(withheld_dots(g), |d| Marks.dot({ x: d.x, y: d.y }, Data, Theme.sport_color(sp.fam))))
		# year bands rise from the baseline as the head crosses into them
		years = List.join(List.map(year_ticks(g), |t| Marks.axis_v(t.x, g.bars_bot + 4.0, g.bars_bot + 4.0 - 10.0 * t.rise)))
		# Monthly load, the recessive ground: each month a stack from the
		# baseline, the SELECTED family's share at its base in the family's
		# identity colour and the rest of the month's load over it, both on
		# the same lmax so they compare. A month in progress is the same
		# stack fainter, so it reads as unfinished rather than a collapse.
		bw = (g.plot_w / U64.to_f32(g.n) - 1.5).max(1.0)
		bars = List.join(
			List.map_with_index(
				g.months,
				|m, i| {
					bx = xf(g, i) - bw / 2.0
					rise = bar_rise(g, bx)
					scale = |load| (I64.to_f32(load) / I64.to_f32(g.lmax)) * (g.bars_bot - g.bars_top) * rise
					bh = scale(m.load)
					fl = if (sp.fam == "") 0 else List.fold(model.career_fam_months, 0.I64, |a, fm| if (fm.fam == sp.fam and fm.month == m.month) (fm.load) else a)
					fh = F32.min(scale(fl), bh)
					ground = Color.with_alpha(Theme.ctl_c, if (m.partial) Theme.a_ground_running else Theme.a_ground)
					share = Color.with_alpha(Theme.sport_color(sp.fam), if (m.partial) Theme.a_running else Theme.a_mark)
					if (bh > 0.5) Marks.stack({ x: bx, y: g.bars_bot - bh, w: bw, h: bh }, [{ len: fh, color: share }, { len: bh - fh, color: ground }], Up) else []
				},
			),
		)
		ky = legend_y(g)
		swatches = List.join(List.map(legend_rows(g, Scene.measure_of(model)), |e| if (e.k.split) Marks.swatch_split(e.x, ky + 1.0, e.k.fill, e.k.base) else Marks.swatch_bar(e.x, ky + 1.0, e.k.fill)))
		# the spine: month-close threshold, drawn only between measured
		# neighbours, since a gap is the engine saying "not measured". A
		# dashed bridge joins the last measured month to the next measured
		# one, visibly NOT the curve: dashes carry no value. Drawn first,
		# so the solid spine covers it wherever both would fall.
		bridges = List.join(List.map(List.keep_if(bridges_of(g), |b| List.all(b, |pt| pt.x <= g.head_x)), |b| Marks.dashed(b, Color.with_alpha(Theme.ctl_c, Theme.a_dash))))
		spine = List.join(List.map(Marks.chain(List.keep_if(spine_segs(g), |s| s.x1 <= g.head_x)), |run| Marks.line(run, Theme.ctl_c)))
		# milestones: the valley, the peak and the last measured month, each
		# punching in as the head passes. The ring is a one-shot pulse that
		# reaches 1.0, fully faded, on settle, so a milestone near the right
		# edge keeps no permanent halo; the positions and values are data.
		ms = milestones(g)
		mark = |mi, mf, col| {
			mx = xf(g, mi)
			if mx <= g.head_x and mf > 0 {
				age_past = ((g.head_x - mx) / g.plot_w) * dur
				ring = if (p >= 1.0) (1.0) else (age_past / 14.0).min(1.0)
				c = { x: mx, y: yf(g, mf) }
				Marks.pulse(c, ring, col)
			} else {
				[]
			}
		}
		# a peak that IS the current month celebrates in gold with a
		# breathing halo, for every family; past peaks stay teal
		breathing =
			if peak_is_now(ms) and p >= 1.0 {
				gt = model.tick % 40
				gtri = (if (gt < 20) (U64.to_f32(gt)) else U64.to_f32(40 - gt)) / 20.0
				Marks.breathe({ x: xf(g, ms.peak.i), y: yf(g, ms.peak.f) }, gtri, Theme.gold_c)
			} else {
				[]
			}
		milestone_marks = List.join([
			mark(ms.valley.i, ms.valley.f, Theme.alarm_c),
			breathing,
			mark(ms.peak.i, ms.peak.f, if (peak_is_now(ms)) (Theme.gold_c) else Theme.tsb_c),
			if (ms.last.i != ms.peak.i and ms.last.i != ms.valley.i) mark(ms.last.i, ms.last.f, Theme.ctl_c) else [],
		])
		# a marked threshold test sets the spine from its own month (ADR
		# 0020), so that month wears a gold dot once the head passes it
		tests = List.join(List.map(test_marks(model, g), |t| Marks.dot({ x: t.x, y: t.y }, Data, Theme.gold_c)))
		# the comet: a bright head riding the spine, halo fading behind it,
		# gone when settled - the finished view is a chart, not a show
		head_f = List.fold(List.map_with_index(g.months, |m, i| { m, i }), 0.I64, |a, x| if (x.m.spine_v > 0 and xf(g, x.i) <= g.head_x) x.m.spine_v else a)
		comet =
			if p < 1.0 and head_f > 0 {
				hc = { x: g.head_x, y: yf(g, head_f) }
				List.join([Marks.halo(hc, 10.0, Color.with_alpha(Theme.ink, Theme.a_halo)), Marks.halo(hc, Marks.dot_r(Mid), Color.with_alpha(Theme.ctl_c, Theme.a_base)), Marks.dot(hc, Data, Theme.ink)])
			} else {
				[]
			}
		# composition: one stack of every family by session count, widest
		# first, filling as the sweep runs, each part in its family's
		# identity colour. Never a pie: an angle is harder to compare than a
		# length.
		parts = strip(model, g)
		comp = Marks.stack({ x: (List.first(List.map(parts, |s| s.x0))) ?? 36.0, y: comp_y(model.win.h), w: List.fold(parts, 0.0, |a, s| a + s.seg), h: 12.0 }, List.map(parts, |s| { len: s.seg, color: Color.with_alpha(Theme.sport_color(s.sport), Theme.a_mark) }), Right)
		List.join([cards, grid, withheld, years, bars, swatches, bridges, spine, milestone_marks, tests, comet, comp])
	}

	grid_qs : List(F32)
	grid_qs = [0.0, 0.25, 0.5, 0.75, 1.0]

	# whether the page rules its quarter marks: only a drawn line has a
	# value axis to rule
	rules_shown : Geom -> Bool
	rules_shown = |g| g.ready and g.cur.kind != no_trend

	# a withheld spine's measured months as dots on a zero-based scale
	withheld_dots : Geom -> List({ x : F32, y : F32, f : I64 })
	withheld_dots = |g|
		List.keep_oks(
			List.map_with_index(g.cur.rows, |m, i| { m, i }),
			|x| if (x.m.spine_v > 0 and g.head_x >= xf(g, x.i)) Ok({ x: xf(g, x.i), y: withheld_y(g, x.m.spine_v), f: x.m.spine_v }) else Err(Hidden),
		)

	# a measured value's height on the withheld scale, which runs from zero
	# to the highest measured month
	withheld_y : Geom, I64 -> F32
	withheld_y = |g, v| {
		rmax = List.fold(g.cur.rows, 1.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		dot_bot = g.line_bot - 24.0
		dot_top = g.line_top + 72.0
		dot_bot - (I64.to_f32(v) / I64.to_f32(rmax)) * (dot_bot - dot_top)
	}

	# where each year begins on the axis and how far its tick has risen;
	# `named` marks the years whose label prints, one clear of the last
	# named one by year_gap, so a first December alone does not crowd the
	# January beside it - the tick still rises, only the text is held
	year_gap : F32
	year_gap = 42.0

	year_ticks : Geom -> List({ x : F32, rise : F32, year : Str, named : Bool })
	year_ticks = |g| {
		nf = U64.to_f32(g.n)
		year_of = |m| Str.from_utf8_lossy(List.take_first(Str.to_utf8(m.month), 4))
		(
			List.fold(
				List.map_with_index(g.months, |m, i| { m, i }),
				{ last_x: -999.0, out: [] },
				|st, x| {
					prev_yr = if (x.i == 0) "" else year_of(List.get(g.months, x.i - 1) ?? x.m)
					yr = year_of(x.m)
					if x.i == 0 or yr != prev_yr {
						bx = xf(g, x.i) - 0.5 / nf * g.plot_w
						rise = if (g.p >= 1.0) (1.0) else if (g.head_x >= bx) ((((g.head_x - bx) / g.plot_w) * 6.0).min(1.0)) else 0.0
						if rise > 0.0 {
							named = bx - st.last_x >= year_gap
							{ last_x: if (named) bx else st.last_x, out: List.append(st.out, { x: bx, rise, year: yr, named }) }
						} else {
							st
						}
					} else {
						st
					}
				},
			)
		).out
	}

	# the bridges across unmeasured months, each from the last measured
	# month to the next: only a real gap, wider than one and a half month
	# steps, bridges
	bridges_of : Geom -> List(List(Labels.Pt))
	bridges_of = |g| {
		step = g.plot_w / U64.to_f32(g.n)
		(
			List.fold(
				spine_pts(g),
				{ lx: -1.0, ly: 0.0, out: [] },
				|acc, pt|
					if (!pt.ok) acc
					else if (acc.lx < 0.0) { lx: pt.x, ly: pt.y, out: acc.out }
					else { lx: pt.x, ly: pt.y, out: if (pt.x - acc.lx > step * 1.5) List.append(acc.out, [{ x: acc.lx, y: acc.ly }, { x: pt.x, y: pt.y }]) else acc.out },
			)
		).out
	}

	# the marked tests on the spine on screen whose month the head has
	# passed: the dot's centre, on the line or on the withheld scale, the
	# test's kind, and whether it is the valley's month
	test_marks : Ui.Model, Geom -> List({ x : F32, y : F32, kind : Str, valley : Bool })
	test_marks = |model, g| {
		ms = milestones(g)
		List.keep_oks(
			model.career_tests,
			|t|
				if marks_spine(t, g.cur.fam, g.cur.kind) {
					match List.first(List.keep_if(List.map_with_index(g.cur.rows, |m, i| { m, i }), |x| x.m.month == t.month)) {
						Ok(x) if x.m.spine_v > 0 and xf(g, x.i) <= g.head_x => Ok({ x: xf(g, x.i), y: if (g.ready) yf(g, x.m.spine_v) else withheld_y(g, x.m.spine_v), kind: t.kind, valley: x.i == ms.valley.i and ms.valley.f > 0 })
						_ => Err(Off)
					}
				} else {
					Err(Off)
				},
		)
	}

	# the strip segment under the pointer and its tooltip: the segment's
	# FULL width counts, not the narrower drawn width, so the narrowest
	# segment is still hoverable
	strip_tip : Ui.Model, Geom, Scene.Measure -> Try({ box : Labels.Rect, sport : Str, text : Labels.Label(Scene.Item) }, [None])
	strip_tip = |model, g, measure| {
		cy = comp_y(model.win.h)
		segs = strip(model, g)
		tot = List.fold(segs, 0.I64, |a, s| a + s.sessions)
		over = List.find_first(segs, |s| s.seg > 0.5 and model.mouse_y >= cy and model.mouse_y <= cy + 12.0 and model.mouse_x >= s.x0 and model.mouse_x < s.x0 + s.seg)
		match over {
			Ok(s) if tot > 0 => {
				pct = (I64.to_f32(s.sessions) / I64.to_f32(tot) * 100.0).round_to_i64_try().ok_or(0)
				label = "${sport_word(s.sport)}  ${Db.grouped(s.sessions)} sessions  ${I64.to_str(pct)}%"
				tw = 8.0 * U64.to_f32(Str.count_utf8_bytes(label)) + 20.0
				tx = F32.max(36.0, F32.min(s.x0 + s.seg / 2.0 - tw / 2.0, g.plot_r - tw))
				box = { x: tx, y: cy - 30.0, w: tw, h: 22.0 }
				Ok({ box, sport: s.sport, text: Scene.fixed(measure, Scene.data(label, 11.0, Theme.ink), { x: tx + 24.0, y: cy - 25.0, align: Left }, box) })
			}
			_ => Err(None)
		}
	}

	# ── every string the view writes, placed ───────────────────────────────
	# Fixed text first: the subtitle and kind chips, the character sheet,
	# the cards, the axis, the bars' legend, a page's empty state when it
	# has no trend, and the footer. Then the labels on the chart: the
	# milestone values (kept, they never drop), the all-time-high cheer and
	# the test kinds (kept), the withheld spine's dot values (kept), the
	# year names and the strip's family names. A year name is its tick and
	# its neighbours; a strip name is in the strip's hover tooltip.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), obstacles(model, measure))

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	prio_milestone : U64
	prio_milestone = 1

	prio_note : U64
	prio_note = 2

	prio_year : U64
	prio_year = 3

	prio_strip : U64
	prio_strip = 4

	hint_text : Str
	hint_text = "click  finish drawing   F  sport   TAB  map   R  reload   U  update   S  screenshot   Ctrl +/-  resize   ESC  quit"

	# a career with no month names the command that fills it, and R loads
	# what that command wrote; one month is a history too short for a line
	empty_text : Str
	empty_text = "no history yet - run stride setup in a terminal to connect Strava, then press R"

	one_month_text : Str
	one_month_text = "one month on record so far - the chart draws from the second"

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		win_w = model.win.w
		win_h = model.win.h
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		chips = List.map(
			kind_chips(model),
			|kc| fix(Scene.data(kc.label, 12.0, if (kc.on) Theme.ink else ink_muted), kc.x + kc.w / 2.0, 68.0, Center, { x: kc.x, y: kind_chip_top, w: kc.w, h: kind_chip_bottom - kind_chip_top }),
		)
		shown = sheet(model, measure)
		sheet_texts =
			if shown.level {
				lvl = Hud.level_of(Hud.total_hours(model.career_sports))
				lb = level_box(win_w)
				sb = streak_box(win_w)
				List.concat(
					[fix(Scene.data("level ${I64.to_str(lvl)}", 13.0, Theme.gold_c), lb.x + 10.0, 68.0, Left, lb), fix(Scene.data(Db.num_unit(Hud.total_hours(model.career_sports), "h"), 11.0, ink_muted), lb.x + 66.0, 70.0, Left, lb)],
					if (shown.streak) [fix(Scene.data("${I64.to_str(Hud.streak_weeks(model.heat))} wk streak", 11.0, Theme.ember_c), streak_text_x(win_w), 70.0, Left, sb)] else [],
				)
			} else {
				[]
			}
		head = [
			fix(Scene.data(subtitle(model), 14.0, ink_muted), 36.0, 70.0, Left, panel),
			fix(Scene.data(hint_text, 13.0, ink_faint), 36.0, win_h - 30.0, Left, panel),
		]
		g = geom(model)
		body =
			if g.n == 0 {
				[fix(Scene.data(empty_text, 14.0, ink_muted), 36.0, 130.0, Left, panel)]
			} else if g.n < 2 {
				[fix(Scene.data(one_month_text, 14.0, ink_muted), 36.0, 130.0, Left, panel)]
			} else {
				chart_texts(model, g, measure)
			}
		List.join([head, chips, sheet_texts, body])
	}

	chart_texts : Ui.Model, Geom, Scene.Measure -> List(Labels.Label(Scene.Item))
	chart_texts = |model, g, measure| {
		win_w = model.win.w
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		units = model.units
		sp = { fam: g.cur.fam, kind: g.cur.kind }
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		chart = { x: g.plot_l - 40.0, y: g.line_top - 64.0, w: g.plot_w + 40.0 + Theme.pad_r - 24.0, h: comp_y(model.win.h) - g.line_top + 64.0 }
		# ── header: the career racking up. The final figures are the true
		# ones; the count-up is the feeling of accumulation, nothing else. The
		# cards count the page's own family, not the whole career: rows fold
		# through Sports.canonical to reach the family the page names, and
		# each caption carries the sport (card_caption), since a scoped number
		# under an unscoped word reads as the whole career's.
		scoped = if (sp.fam == "") (model.career_sports) else List.keep_if(model.career_sports, |s| Sports.canonical(s.sport) == sp.fam)
		word = page_word(g.cur)
		tot = List.fold(scoped, { h10: 0.I64, m: 0.0.F64, ss: 0.I64 }, |a, s| { h10: a.h10 + s.hours10, m: a.m + s.dist_m, ss: a.ss + s.sessions })
		# metres held until here; the card is the last moment (core.Units)
		dist_whole = (Units.dist_value(units, tot.m)).round_to_i64_try().ok_or(0)
		ease_i = |v| F32.to_i64_try(I64.to_f32(v) * g.p) ?? v
		# months TRAINED, not months elapsed: the axis spans every month
		# daily_load carries, decay days after the last session included, so
		# a month with no session is on the axis and does not count
		trained =
			if sp.fam == "" {
				List.fold(g.months, 0.I64, |a, m| if (m.load > 0) (a + 1) else a)
			} else {
				List.fold(model.career_fam_months, 0.I64, |a, fm| if (fm.fam == sp.fam and fm.sessions > 0) (a + 1) else a)
			}
		# a family that records no distance says so rather than showing a
		# zero: 0 km under a lifting arc reads as a measurement that came back
		# empty, when the sport does not carry the quantity
		cards = [
			{ v: Db.num_unit(ease_i(tot.h10) // 10, "h"), c: "moving time" },
			{ v: if (tot.m <= 0.0) "-" else Db.num_unit(ease_i(dist_whole), Units.dist_unit(units)), c: "distance" },
			{ v: Db.grouped(ease_i(tot.ss)), c: "sessions" },
			{ v: Db.grouped(ease_i(trained)), c: "months trained" },
		]
		card_texts = List.join(
			List.map_with_index(
				cards,
				|c, i| {
					b = card_box(win_w, U64.to_i64_wrap(i))
					cap = card_caption(c.c, word, b.w - 32.0, |t| measure(t, 11.0, Data))
					[fix(Scene.data(c.v, 22.0, Theme.ink), b.x + 16.0, b.y + 10.0, Left, b), fix(Scene.data(cap, 11.0, ink_faint), b.x + 16.0, b.y + 42.0, Left, b)]
				},
			),
		)
		grid = List.map(
			page_ticks(model, g),
			|t| fix(Scene.data(t.label, 10.0, ink_faint), g.plot_l - 8.0, g.line_bot - t.q * (g.line_bot - g.line_top) - 5.0, Right, panel),
		)
		ky = legend_y(g)
		legend = List.map(legend_rows(g, measure), |e| fix(Scene.data(e.k.label, 10.0, ink_faint), e.x + 16.0, ky, Left, panel))
		# what the withheld spine is waiting for, where the arc would be, and
		# each measured month's value over its dot
		withheld =
			if g.ready {
				[]
			} else {
				col = Theme.sport_color(sp.fam)
				List.prepend(
					List.map(withheld_dots(g), |d| Scene.kept(measure, Scene.data(spine_label(units, d.f, sp.kind, sp.fam), 11.0, col), [{ x: d.x, y: d.y - 20.0, align: Center }, { x: d.x, y: d.y + 9.0, align: Center }], prio_milestone, chart)),
					fix(Scene.data(withheld_note(sp.kind, g.measured), 13.0, ink_muted), g.plot_l + g.plot_w / 2.0, g.line_top + 24.0, Center, panel),
				)
			}
		# a page without a trend says so where the line would be, centred on
		# the plot: what is missing, why, and the command that would draw it
		empty =
			if g.cur.kind == no_trend {
				es = empty_state(sp.fam)
				cx = g.plot_l + g.plot_w / 2.0
				y0 = g.line_top + 8.0
				lines = List.map_with_index(es.lines, |l, i| fix(Scene.prose(l, 13.0, ink_muted), cx, y0 + 36.0 + U64.to_f32(i) * 20.0, Center, panel))
				cmd = if (es.cmd == "") [] else [fix(Scene.data(es.cmd, 13.0, Theme.tsb_c), cx, y0 + 40.0 + U64.to_f32(List.len(es.lines)) * 20.0, Center, panel)]
				List.join([[fix(Scene.prose(es.head, 18.0, Theme.ink), cx, y0, Center, panel)], lines, cmd])
			} else {
				[]
			}
		# the milestone values: a peak's goes ABOVE, far enough that the
		# stroke and its halo clear the glyphs, since the curve rises steeply
		# into its extremes; the valley is the lowest value, at or near the
		# axis floor (axis_of), so its value goes BELOW, toward the gutter,
		# which neither the curve nor the bars reach. Each falls back to the
		# other side, then beside.
		ms = milestones(g)
		mark = |mi, mf, col, below|
			if xf(g, mi) <= g.head_x and mf > 0 {
				x = xf(g, mi)
				y = yf(g, mf)
				txt = spine_label(units, mf, sp.kind, sp.fam)
				over = { x, y: y - 34.0, align: Center }
				under = { x, y: y + 10.0, align: Center }
				right = { x: x + 10.0, y: y - 6.5, align: Left }
				left = { x: x - 10.0, y: y - 6.5, align: Right }
				[Scene.kept(measure, Scene.data(txt, 13.0, col), if (below) [under, over, right, left] else [over, under, right, left], prio_milestone, chart)]
			} else {
				[]
			}
		now = peak_is_now(ms)
		extreme_labels = List.join([
			mark(ms.valley.i, ms.valley.f, Theme.alarm_c, Bool.True),
			mark(ms.peak.i, ms.peak.f, if (now) (Theme.gold_c) else Theme.tsb_c, Bool.False),
			if (ms.last.i != ms.peak.i and ms.last.i != ms.valley.i) mark(ms.last.i, ms.last.f, Theme.ctl_c, Bool.False) else [],
		])
		# a full line-height of clearance above the size-13 value at its
		# spot, which itself clears the dot and halo
		cheer =
			if now and g.p >= 1.0 {
				x = xf(g, ms.peak.i)
				y = yf(g, ms.peak.f)
				[Scene.kept(measure, Scene.data("all-time high", 11.0, Theme.gold_c), [{ x, y: y - 64.0, align: Center }, { x, y: y - 50.0, align: Center }, { x: x + 10.0, y: y - 24.0, align: Left }, { x: x - 10.0, y: y - 24.0, align: Right }, { x, y: y + 26.0, align: Center }], prio_note, chart)]
			} else {
				[]
			}
		# a test's kind sits under its dot, or over it when the gutter there
		# is taken: on the valley's month the valley's own value holds it
		tests = List.map(
			test_marks(model, g),
			|t| {
				under = { x: t.x, y: t.y + 10.0, align: Center }
				over = { x: t.x, y: t.y - 20.0, align: Center }
				Scene.kept(measure, Scene.data("${t.kind} test", 11.0, Theme.gold_c), if (t.valley) [over, under] else [under, over], prio_note, chart)
			},
		)
		years = List.keep_oks(
			year_ticks(g),
			|t|
				if t.named {
					Ok(Scene.free(measure, Scene.data(t.year, 10.0, Marks.fade_in(ink_muted, Theme.a_year, t.rise)), [{ x: t.x + 4.0, y: g.bars_bot + 8.0, align: Left }], prio_year, panel))
				} else {
					Err(Unnamed)
				},
		)
		# each strip segment's name where strip_label_at puts it: under the
		# segment, beside the strip's end, or nowhere; a segment without one
		# keeps its meaning through the hover tooltip
		cy = comp_y(model.win.h)
		names = List.keep_oks(
			strip(model, g),
			|s|
				if s.seg > 1.0 {
					col = Theme.sport_color(s.sport)
					lbl = "${sport_word(s.sport)} ${Db.grouped(s.sessions)}"
					lw = measure(lbl, 10.0, Data)
					match strip_label_at({ x0: s.x0, seg: s.seg, lw, last: s.last }) {
						Under(lx) => Ok(Scene.free(measure, Scene.data(lbl, 10.0, Color.with_alpha(col, Theme.a_mark)), [{ x: lx, y: cy + 15.0, align: Left }], prio_strip, panel))
						Beside(lx) => Ok(Scene.free(measure, Scene.data(lbl, 10.0, Color.with_alpha(col, Theme.a_mark)), [{ x: lx, y: cy + 1.0, align: Left }], prio_strip, panel))
						Unlabeled => Err(Unlabeled)
					}
				} else {
					Err(Unlabeled)
				},
		)
		List.join([card_texts, grid, legend, withheld, empty, extreme_labels, cheer, tests, years, names])
	}

	# what the chart's labels keep off: the chrome, every shape the view
	# draws (marks), the composition strip's whole length, and the spine's
	# stroke
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		boxes = List.concat(Chrome.boxes(model, measure), List.map(marks(model, measure), |m| m.box))
		g = geom(model)
		if g.n < 2 {
			{ boxes, segs: [] }
		} else {
			{ boxes: List.append(boxes, { x: 36.0, y: comp_y(model.win.h), w: g.plot_r - 36.0, h: 12.0 }), segs: spine_segs(g) }
		}
	}

	# the shapes no text may cover but its own: the pills and the XP rail,
	# the kind chips, the level and streak chips, and with a history the
	# cards, the milestone, test and withheld dots, the monthly load bars,
	# the bars' legend swatches and the strip's segments. The peak's
	# breathing halo is a glow text may sit over, so it is not one.
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure| {
		dot = |key, x, y, r| { key, box: { x: x - r, y: y - r, w: 2.0 * r, h: 2.0 * r } }
		chips = List.map(kind_chips(model), |kc| { key: "the ${kc.label} chip", box: { x: kc.x, y: kind_chip_top, w: kc.w, h: kind_chip_bottom - kind_chip_top } })
		shown = sheet(model, measure)
		sheet_marks = List.concat(if (shown.level) [{ key: "the level chip", box: level_box(model.win.w) }] else [], if (shown.streak) [{ key: "the streak chip", box: streak_box(model.win.w) }] else [])
		shapes = List.join([Chrome.marks(model), chips, sheet_marks])
		g = geom(model)
		if g.n < 2 {
			shapes
		} else {
			ms = milestones(g)
			at = |key, mi, mf| if (xf(g, mi) <= g.head_x and mf > 0) [dot(key, xf(g, mi), yf(g, mf), Marks.dot_r(Mid))] else []
			spine_dots = List.join([at("the valley dot", ms.valley.i, ms.valley.f), at("the peak dot", ms.peak.i, ms.peak.f), if (ms.last.i != ms.peak.i and ms.last.i != ms.valley.i) at("the last month's dot", ms.last.i, ms.last.f) else []])
			tests = List.map(test_marks(model, g), |t| dot("the ${t.kind} test dot", t.x, t.y, Marks.dot_r(Data)))
			withheld = if (g.ready) [] else List.map(withheld_dots(g), |d| dot("the withheld dot at ${Db.fmt_i(d.x)}", d.x, d.y, Marks.dot_r(Data)))
			ky = legend_y(g)
			swatches = List.map(legend_rows(g, measure), |e| { key: "the ${e.k.label} swatch", box: Marks.swatch_box(e.x, ky + 1.0) })
			cards = List.map([0, 1, 2, 3], |i| { key: "card ${I64.to_str(i + 1)}", box: card_box(model.win.w, i) })
			cy = comp_y(model.win.h)
			segments = List.keep_oks(strip(model, g), |s| if (s.seg > 1.0) Ok({ key: "the ${sport_word(s.sport)} strip segment", box: { x: s.x0, y: cy, w: (s.seg - 1.5).max(1.0), h: 12.0 } }) else Err(Undrawn))
			List.join([shapes, cards, spine_dots, tests, withheld, load_bars(g), swatches, segments])
		}
	}

	# the monthly load bars as drawn: each month's ground bar from the
	# baseline, risen with the sweep, when it is taller than half a pixel.
	# The family's share fills from the same baseline inside it.
	load_bars : Geom -> List(Labels.Mark)
	load_bars = |g| {
		bw = (g.plot_w / U64.to_f32(g.n) - 1.5).max(1.0)
		List.keep_oks(
			List.map_with_index(g.months, |m, i| { m, i }),
			|x| {
				bx = xf(g, x.i) - bw / 2.0
				bh = (I64.to_f32(x.m.load) / I64.to_f32(g.lmax)) * (g.bars_bot - g.bars_top) * bar_rise(g, bx)
				if (bh > 0.5) Ok({ key: "the load bar for ${x.m.month}", box: { x: bx, y: g.bars_bot - bh, w: bw, h: bh } }) else Err(Flat)
			},
		)
	}

	# how far a load bar whose left edge is bx has risen: whole once the
	# sweep settles, rising from the moment the head reaches it before then
	bar_rise : Geom, F32 -> F32
	bar_rise = |g, bx| if (g.p >= 1.0) (1.0) else if (g.head_x >= bx) ((((g.head_x - bx) / g.plot_w) * 5.0).min(1.0)) else 0.0
}

# the tonnage label's two regimes and the boundary between them: whole kg
# under a tonne, tonnes to one decimal above - the rounding is integer on
# tenths-of-kg, so 1197 kg carries to 1.2t
expect Career.spine_label(Metric, 11970, "tonnage", "WeightTraining") == "1.2t"
expect Career.spine_label(Metric, 8500, "tonnage", "WeightTraining") == "850kg"

# a month-close value read from the database labels as the threshold it is:
# a swimming threshold of 0.88 m/s is 1:54/100m and 0.742 m/s is 2:15, and
# two months a few seconds per 100 m apart label apart; power keeps its watts
expect {
	swim = |mps| Career.spine_label(Metric, Db.spine_value("pace", mps), "pace", "Swim")
	swim(0.88) == "1:54" and swim(0.742) == "2:15" and swim(0.819) != swim(0.848) and Career.spine_label(Metric, Db.spine_value("power", 243.4), "power", "Ride") == "243W"
}

# the flame sits wholly inside the streak chip and ends before the streak
# text starts
expect {
	sb = Career.streak_box(1400.0)
	fb = Career.flame_box(1400.0)
	fb.x >= sb.x
		and fb.y >= sb.y
		and fb.y + fb.h <= sb.y + sb.h
		and fb.x + fb.w <= Career.streak_text_x(1400.0)
}

# members of one family merge and the segment carries the family head, so a
# gravel ride and a road ride are one Ride rather than two neighbours wearing
# the same colour
expect {
	got = Career.fold_families([
		{ sport: "Ride", sessions: 485, hours10: 0, dist_m: 0.0 },
		{ sport: "Rowing", sessions: 208, hours10: 0, dist_m: 0.0 },
		{ sport: "Workout", sessions: 52, hours10: 0, dist_m: 0.0 },
		{ sport: "GravelRide", sessions: 11, hours10: 0, dist_m: 0.0 },
		{ sport: "WeightTraining", sessions: 5, hours10: 0, dist_m: 0.0 },
	])
	got
		== [
			{ sport: "Ride", sessions: 496 },
			{ sport: "Rowing", sessions: 208 },
			{ sport: "WeightTraining", sessions: 57 },
		]
}

# widest-first is ENFORCED by the sort, not inherited from the input order: a
# family split across two members can total more than one that sat between
# them, and must still be drawn first. Rowing's 250 + 80 beats Ride's 300 + 5
# even though Ride's largest member came first.
expect {
	got = Career.fold_families([
		{ sport: "Ride", sessions: 300, hours10: 0, dist_m: 0.0 },
		{ sport: "Rowing", sessions: 250, hours10: 0, dist_m: 0.0 },
		{ sport: "VirtualRow", sessions: 80, hours10: 0, dist_m: 0.0 },
		{ sport: "GravelRide", sessions: 5, hours10: 0, dist_m: 0.0 },
	])
	got == [{ sport: "Rowing", sessions: 330 }, { sport: "Ride", sessions: 305 }]
}

# a sport with no family row stands alone rather than joining anything
expect Career.fold_families([{ sport: "Yoga", sessions: 3, hours10: 0, dist_m: 0.0 }]) == [{ sport: "Yoga", sessions: 3 }]

# F past the last family wraps to the first, and the focus row reads the
# same family the screen draws at every index
expect {
	two = [{ fam: "Ride", kind: "", rows: [] }, { fam: "Rowing", kind: "", rows: [] }]
	Career.spine_at(two, 0).fam == "Ride" and Career.spine_at(two, 1).fam == "Rowing" and Career.spine_at(two, 2).fam == "Ride" and Career.spine_at(two, 7).fam == "Rowing" and Career.spine_at([], 3).fam == ""
}

# a segment names itself under its own width when the label fits there,
# never nearer the rail's column than its gap; the last segment, too
# narrow, names itself beside the strip's end; a narrow segment that is not
# last, or a label wider than the margin, goes unlabeled and keeps the
# hover tooltip
expect {
	Career.strip_label_at({ x0: 100.0, seg: 80.0, lw: 40.0, last: Bool.False }) == Under(106.0)
		and Career.strip_label_at({ x0: 900.0, seg: 8.0, lw: 30.0, last: Bool.True }) == Beside(914.0)
		and Career.strip_label_at({ x0: 800.0, seg: 8.0, lw: 30.0, last: Bool.False }) == Unlabeled
		and Career.strip_label_at({ x0: 900.0, seg: 8.0, lw: Career.beside_room + 1.0, last: Bool.True }) == Unlabeled
		and Career.strip_label_at({ x0: 36.0, seg: 200.0, lw: 40.0, last: Bool.False }) == Under(Chrome.gauge_col_w + Chrome.gauge_gap)
}
# two or more families under the strip's minimum share fold into one `other`
# segment at the end; the families above it keep their order
expect {
	got = Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Rowing", sessions: 213 }, { sport: "WeightTraining", sessions: 70 }, { sport: "Run", sessions: 1 }, { sport: "Swim", sessions: 2 }])
	got == [{ sport: "Ride", sessions: 500 }, { sport: "Rowing", sessions: 213 }, { sport: "WeightTraining", sessions: 70 }, { sport: "other", sessions: 3 }]
}

# a lone small family keeps its own name, and nothing folds when every family
# clears the minimum
expect Career.strip_segments([{ sport: "Ride", sessions: 500 }, { sport: "Run", sessions: 1 }]) == [{ sport: "Ride", sessions: 500 }, { sport: "Run", sessions: 1 }]
expect Career.strip_segments([{ sport: "Ride", sessions: 60 }, { sport: "Rowing", sessions: 40 }]) == [{ sport: "Ride", sessions: 60 }, { sport: "Rowing", sessions: 40 }]

# every segment is at least strip_min_w wide and the strip still spans its
# whole width; proportional widths pass through when none is that narrow
expect {
	ws = Career.strip_widths([999, 1], 1000.0)
	total = List.fold(ws, 0.0, |a, w| a + w)
	List.len(ws) == 2 and List.all(ws, |w| w >= Career.strip_min_w) and (total - 1000.0).abs() < 0.01
}
expect Career.strip_widths([3, 1], 400.0) == [300.0, 100.0]
expect Career.strip_widths([], 400.0) == []

# a sport is named for what the athlete does, in plain words: the strength
# family as one whichever spelling heads it, a family by its activity, and a
# sport outside every family by its words
expect Career.sport_word("WeightTraining") == "strength" and Career.sport_word("Workout") == "workout" and Career.sport_word("Hike") == "hiking" and Career.sport_word("EBikeRide") == "e-bike ride"
expect Career.sport_word("Ride") == "cycling" and Career.sport_word("StandUpPaddling") == "stand up paddling" and Career.sport_word("other") == "other"

# the legend takes the half of the plot the valley label is not on
expect Career.legend_left(900.0, 64.0, 1000.0) and !Career.legend_left(100.0, 64.0, 1000.0)

# a family holding two threshold kinds gets one chip per kind, the arc on
# screen lit; a family with one kind, or no family, gets none
expect {
	run_pw = { fam: "Run", kind: "power", rows: [] }
	run_pc = { fam: "Run", kind: "pace", rows: [] }
	ride = { fam: "Ride", kind: "power", rows: [] }
	chips = Career.kind_chips_at([ride, run_pw, run_pc], 2, 400.0)
	List.map(chips, |c| c.label) == ["power", "pace"]
		and List.map(chips, |c| c.idx) == [1, 2]
		and List.map(List.keep_if(chips, |c| c.on), |c| c.label) == ["pace"]
		and Career.kind_chip_at(chips, 400.0 + Theme.chip_w_for("power") + Theme.chip_gap + 10.0) == Ok(2)
		and Career.kind_chip_at(chips, 380.0) == Err(None)
		and Career.kind_chips_at([ride, run_pw, run_pc], 0, 400.0) == []
		and Career.kind_chips_at([], 0, 400.0) == []
}

expect Career.marks_spine({ fam: "Run", month: "2026-11", kind: "ftp20", signal: "power" }, "Run", "power")
expect !(Career.marks_spine({ fam: "Run", month: "2026-11", kind: "5k", signal: "pace" }, "Run", "power")) and !(Career.marks_spine({ fam: "Ride", month: "2026-11", kind: "ftp20", signal: "power" }, "Run", "power"))

# a family with sessions and no threshold is in the cycle, after every
# trend: the trends keep their order and kinds, and each family without one
# comes once, its members merged, widest first by sessions
expect {
	sports = [
		{ sport: "Ride", sessions: 300, hours10: 0, dist_m: 0.0 },
		{ sport: "Run", sessions: 14, hours10: 0, dist_m: 0.0 },
		{ sport: "Yoga", sessions: 18, hours10: 0, dist_m: 0.0 },
		{ sport: "TrailRun", sessions: 6, hours10: 0, dist_m: 0.0 },
		{ sport: "VirtualRide", sessions: 40, hours10: 0, dist_m: 0.0 },
	]
	got = Career.cycle_fams([{ fam: "Ride", kind: "power", months: 30 }], sports)
	got
		== [
			{ fam: "Ride", kind: "power", months: 30 },
			{ fam: "Run", kind: Career.no_trend, months: 0 },
			{ fam: "Yoga", kind: Career.no_trend, months: 0 },
		]
}

# on a database with no threshold at all every family the athlete trains
# is a page without a trend, widest first; with no sessions there is none
expect {
	sports = [
		{ sport: "Run", sessions: 20, hours10: 131, dist_m: 69548.0 },
		{ sport: "WeightTraining", sessions: 31, hours10: 0, dist_m: 0.0 },
	]
	Career.cycle_fams([], sports) == [{ fam: "WeightTraining", kind: Career.no_trend, months: 0 }, { fam: "Run", kind: Career.no_trend, months: 0 }]
		and Career.cycle_fams([], []) == []
}

# the running page without a trend says what is missing, why, and the
# command that would draw it
expect {
	es = Career.empty_state("Run")
	es.head == "No running trend yet"
		and es.lines
			== [
				"This page draws your threshold pace month by month, and no run has set one yet.",
				"Two runs of 20 minutes or more without stopping, within two months, set one,",
				"or mark one 5 km time trial as a test with",
			]
		and es.cmd == "stride test <activity_id> 5k"
}

# lifting has no threshold to draw and points at its own tab; a sport
# outside every family is named in words, and a pace family with no test
# ends its sentence
expect {
	lift = Career.empty_state("WeightTraining")
	row = Career.empty_state("Rowing")
	lift.head == "No strength trend" and lift.cmd == "" and List.len(lift.lines) == 2
		and Career.sport_word("HighIntensityIntervalTraining") == "high intensity interval training"
		and row.cmd == "" and List.last(row.lines) == Ok("Two rows of 20 minutes or more without stopping, within two months, set one.")
		and (Career.empty_state("Ride")).cmd == "stride test <activity_id> ftp20"
}

# a sport outside the threshold families promises nothing, whatever its
# class: ball games, skiing and an e-bike read like yoga, and only the
# families a threshold is derived for name a session or a test
expect {
	nothing = |fam| {
		es = Career.empty_state(fam)
		es.head == "No ${Career.sport_word(fam)} trend" and es.cmd == "" and es.lines == ["This page draws a threshold month by month, and ${Career.sport_word(fam)} has none."]
	}
	nothing("Soccer") and nothing("Elliptical") and nothing("BackcountrySki") and nothing("EBikeRide") and nothing("Yoga")
		and Career.empty_state("Soccer").head == "No soccer trend"
		and List.all(["Ride", "Run", "Swim", "Walk", "Rowing"], |f| Career.threshold_family(f))
}

# a card's caption names the sport when both fit the card and the quantity
# alone when the name is too long, and a page names its sport in plain
# words whether it draws a trend or not
expect {
	w = |t| U64.to_f32(Str.count_utf8_bytes(t)) * 5.0
	Career.card_caption("sessions", "running", 180.0, w) == "sessions - running"
		and Career.card_caption("months trained", "high intensity interval training", 180.0, w) == "months trained"
		and Career.card_caption("sessions", "", 180.0, w) == "sessions"
		and Career.page_word({ fam: "HighIntensityIntervalTraining", kind: Career.no_trend, rows: [] }) == "high intensity interval training"
		and Career.page_word({ fam: "StandUpPaddling", kind: "power", rows: [] }) == "stand up paddling"
}

# a series that never moved gets an axis a fifth of its value wide, centred
# on it, whose middle mark is the value; a series spanning more than that
# keeps its own range
expect {
	flat = Career.axis_of(770, 770)
	flat == { lo: 693, span: 154 }
		and List.map(Career.axis_ticks(Metric, "power", "Ride", flat.lo, flat.span), |t| t.label) == ["69W", "73W", "77W", "80W", "84W"]
		and Career.axis_of(1790, 2710) == { lo: 1790, span: 920 }
		and Career.axis_of(0, 0) == { lo: -5, span: 10 }
}

# no axis repeats a label: a flat or nearly flat series of every kind, in
# the units each family reads in, gets at least two marks and no two alike
expect {
	distinct = |ls| List.len(ls) >= 2 and List.all(ls, |l| List.len(List.keep_if(ls, |m| m == l)) == 1)
	labels = |units, kind, fam, lo_v, hi_v| {
		a = Career.axis_of(lo_v, hi_v)
		List.map(Career.axis_ticks(units, kind, fam, a.lo, a.span), |t| t.label)
	}
	cases = [
		{ units: Metric, kind: "power", fam: "Ride", lo_v: 770, hi_v: 770 },
		{ units: Metric, kind: "power", fam: "Ride", lo_v: 770, hi_v: 773 },
		{ units: Metric, kind: "power", fam: "Rowing", lo_v: 50, hi_v: 50 },
		{ units: Metric, kind: "pace", fam: "Run", lo_v: 3000, hi_v: 3000 },
		{ units: Imperial, kind: "pace", fam: "Run", lo_v: 3000, hi_v: 3002 },
		{ units: Metric, kind: "pace", fam: "Rowing", lo_v: 3500, hi_v: 3500 },
		{ units: Metric, kind: "pace", fam: "Swim", lo_v: 880, hi_v: 880 },
		{ units: Metric, kind: "pace", fam: "Walk", lo_v: 1400, hi_v: 1400 },
		{ units: Metric, kind: "tonnage", fam: "WeightTraining", lo_v: 11970, hi_v: 11970 },
	]
	List.all(cases, |c| distinct(labels(c.units, c.kind, c.fam, c.lo_v, c.hi_v)))
}

# a mark whose label rounds to the one below it carries none
expect List.map(Career.axis_ticks(Metric, "power", "Ride", 770, 4), |t| t.label) == ["77W"]

# a series that never moved has one milestone, its peak, and no record in
# progress; a climb to its last month keeps its valley and celebrates
expect {
	mo = |v| { month: "2026-01", load: 100, spine_v: v, partial: Bool.False }
	flat = Career.milestones_of([mo(770), mo(0), mo(770), mo(770)])
	climb = Career.milestones_of([mo(800), mo(700), mo(0), mo(900)])
	flat.valley.f == 0 and flat.peak == { i: 3, f: 770 } and !(Career.peak_is_now(flat))
		and climb.valley == { i: 1, f: 700 } and climb.peak == { i: 3, f: 900 } and Career.peak_is_now(climb)
}

# a threshold spine draws its line from its second measured month, a
# tonnage spine from its third, and the withheld page says which
expect Career.spine_need("power") == 2 and Career.spine_need("pace") == 2 and Career.spine_need("tonnage") == 3 and Career.spine_need(Career.no_trend) == 0
expect Career.withheld_note("power", 1) == "only one month has a threshold so far - the line starts at the second" and Career.withheld_note("tonnage", 2) == "tonnage: 2 of 3 months measured - the line draws at 3"

# a one-month threshold draws its best 20 minutes on the same signal when
# that fills two months, else its moving hours when they do, else stays as
# it is; a threshold with two months stays whatever else the family has,
# and another family's measures never stand in
expect {
	mo = |m, v| { month: m, load: 100, spine_v: v, partial: Bool.False }
	row = |fam, k, m, v| { fam, kind: k, month: m, spine_v: v }
	one = { fam: "Ride", kind: "power", rows: [mo("2026-01", 770), mo("2026-02", 0), mo("2026-03", 0)] }
	two = { fam: "Ride", kind: "power", rows: [mo("2026-01", 770), mo("2026-02", 780), mo("2026-03", 0)] }
	b20 = [row("Ride", "best20_power", "2026-02", 1800), row("Ride", "best20_power", "2026-03", 1900)]
	hrs = [row("Ride", "hours", "2026-01", 50), row("Ride", "hours", "2026-03", 80)]
	got = Career.resolve_spine(one, List.concat(hrs, b20))
	got.kind == "best20_power" and List.map(got.rows, |r| r.spine_v) == [0, 1800, 1900]
		and (Career.resolve_spine(one, hrs)).kind == "hours"
		and Career.resolve_spine(one, [row("Ride", "best20_power", "2026-02", 1800), row("Ride", "hours", "2026-01", 50)]) == one
		and Career.resolve_spine(two, List.concat(hrs, b20)) == two
		and Career.resolve_spine(one, [row("Rowing", "hours", "2026-01", 50), row("Rowing", "hours", "2026-02", 50)]) == one
}

# a pace threshold falls back to a best 20-minute pace, never to power; a
# family whose power and pace pages both fall back to hours draws one page;
# a tonnage spine and a page without a trend have no fallback
expect {
	mo = |m, v| { month: m, load: 100, spine_v: v, partial: Bool.False }
	row = |k, m, v| { fam: "Run", kind: k, month: m, spine_v: v }
	pace = { fam: "Run", kind: "pace", rows: [mo("2026-01", 3000), mo("2026-02", 0)] }
	power = { fam: "Run", kind: "power", rows: [mo("2026-01", 2500), mo("2026-02", 0)] }
	hrs = [row("hours", "2026-01", 40), row("hours", "2026-02", 60)]
	pw = [row("best20_power", "2026-01", 2600), row("best20_power", "2026-02", 2700)]
	pc = [row("best20_pace", "2026-01", 3100), row("best20_pace", "2026-02", 3200)]
	(Career.resolve_spine(pace, List.concat(pw, pc))).kind == "best20_pace"
		and (Career.resolve_spine(pace, List.concat(pw, hrs))).kind == "hours"
		and List.map(Career.resolve_spines([power, pace], hrs), |s| s.kind) == ["hours"]
		and List.map(Career.resolve_spines([power, pace], List.concat(pw, hrs)), |s| s.kind) == ["best20_power", "hours"]
		and Career.fallbacks("tonnage") == [] and Career.fallbacks(Career.no_trend) == []
}

# a fallback says what it measures and never says threshold, in ASCII, and
# labels its values in watts, the family's pace or hours
expect {
	notes = List.map(["best20_power", "best20_pace", "hours"], |k| Career.unit_note(Metric, k, "Run"))
	pace = Career.unit_note(Metric, "best20_pace", "Run")
	List.drop_at(notes, 1) == ["best 20 min watts per month", "hours per month"]
		and Str.starts_with(pace, "best 20 min pace") and Str.ends_with(pace, " per month")
		and List.all(notes, |n| !(Str.contains(n, "threshold")))
		and Career.spine_label(Metric, 1800, "best20_power", "Ride") == "180W"
		and Career.spine_label(Metric, 125, "hours", "Ride") == "12h"
		and Career.spine_label(Metric, 35, "hours", "Ride") == "3.5h"
		and Career.spine_label(Metric, 1500, "best20_pace", "Rowing") == Career.spine_label(Metric, 1500, "pace", "Rowing")
		and Career.chip_word("best20_power") == "20 min power" and Career.chip_word("pace") == "pace"
}
