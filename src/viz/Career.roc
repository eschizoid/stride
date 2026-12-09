import rr.Color
import rr.Draw
import rr.Text
import core.Fmt
import core.Sports
import core.Units
import Chrome
import Db
import Heat
import Hud
import Labels
import Marks
import Scene
import Theme
import Ui

Career :: [].{
	# The whole story of one sport: every month since the first session, in
	# the order it happened, as three panels on one month axis, every other
	# year shaded. FITNESS is the family's CTL at each month's close
	# (monthly_family_fitness, over that family's sessions alone, whatever
	# scored them), so every sport the athlete trains draws one. THRESHOLD
	# is the family's month-close threshold (monthly_threshold: watts for a
	# power family, metres per second for a pace one, kilograms for a tonnage
	# arc) as a step line, since a threshold holds until an effort moves it;
	# neither is season's ftp_end, a family-weighted daily fold with its own
	# body in ReportSeason. HOURS is the family's moving time each month
	# (monthly_family_load). A comet rides the fitness line on arrival and the
	# header digits rack up beneath it: the reveal animates, the values never
	# do. Every drawn height and position is the datum; only WHEN it appears
	# is staged. Tick-driven throughout, so a V-key recording is regenerable.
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

	# the kind of a page whose family has sessions and no threshold: it
	# draws the family's fitness line and no dots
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

	# A moving time held in tenths of an hour (career_totals' seconds over
	# 360, rounded), as a card says it while `shown` counts up to `total`:
	# whole hours from an hour, minutes under it, six to the tenth, so a
	# sport trained for less than an hour never reads as no time at all. A
	# total that rounds to zero tenths is under three minutes.
	time_text : I64, I64 -> Str
	time_text = |shown, total|
		if (total == 0) "under 3 min"
		else if (shown >= 10) Db.num_unit(shown // 10, "h")
		else "${I64.to_str(shown * 6)} min"

	# A distance already in the athlete's unit, as a card says it: whole
	# from one unit, tenths under it, and under a tenth said so rather than
	# rounded to nothing.
	dist_text : F64, Str -> Str
	dist_text = |v, unit| {
		tenths = (v * 10.0).round_to_i64_try().ok_or(0)
		if (tenths >= 10) Db.num_unit(v.round_to_i64_try().ok_or(0), unit)
		else if (tenths > 0) "0.${I64.to_str(tenths)} ${unit}"
		else "under 0.1 ${unit}"
	}

	# a card's caption: the quantity and the sport it counts when the two fit
	# the card's width, the quantity alone when the sport's name is too long
	# for it (the heading above the cards names the sport either way)
	card_caption : Str, Str, F32, (Str -> F32) -> Str
	card_caption = |quantity, word, room, width| {
		full = "${quantity} - ${word}"
		if (word == "") quantity else if (width(full) <= room) full else quantity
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
	# disagree between the axis and the peak label.
	spine_label : [Metric, Imperial], I64, Str, Str -> Str
	spine_label = |units, v, kind, fam|
		if (kind == "power") "${I64.to_str(v // Db.spine_scale(kind))}W"
		else if (kind == fitness_kind) I64.to_str(v // 10)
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

	# the page's heading: the sport it is about; its three panels name what
	# each draws
	subtitle : Ui.Model -> Str
	subtitle = |model| {
		cur = spine_at(model.career_spines, model.spine_idx)
		switch_note = if (List.len(model.career_spines) > 1) "   F  next sport" else ""
		if (cur.fam == "") "career - every month since the first session"
		else "career - ${page_word(cur)}${switch_note}"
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
		else List.map2(same, Theme.chip_run(x0, List.map(same, |x| x.s.kind)), |x, c| { label: x.s.kind, idx: x.i, x: c.x, w: c.w, on: x.i == cur_i })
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
	# The page is three panels on one month axis: the family's FITNESS by
	# month (Db.CareerMonth.fit, the engine's CTL over that family's sessions
	# alone) on its own axis from zero; its THRESHOLD as a step line on its
	# own axis in the threshold's unit, since a threshold holds until an
	# effort moves it, with a dot at each new best; and its HOURS per month
	# as bars. Each panel labels its own axis down the left, so no panel
	# carries a second one. A threshold is derived only from two 20-minute
	# bests within 60 days, so many athletes have one month of it or none:
	# under spine_need measured months the threshold panel is one line of
	# text that says what was measured and what would measure it
	# (strip_note), and the fitness and hours panels take its room.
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
		th_top : F32,
		th_bot : F32,
		bars_top : F32,
		bars_bot : F32,
		titles : { fit : F32, th : F32, hours : F32 },
		shown : F32,
		head_x : F32,
		fmax : I64,
		lo : I64,
		frange : F32,
		has_fit : Bool,
		fit_span : I64,
		secs : List(I64),
		hspan : I64,
	}

	# the measured months a kind's threshold panel needs before it draws a
	# line: a tonnage arc three, a threshold two; a page without a threshold
	# draws none
	spine_need : Str -> U64
	spine_need = |kind| if (kind == "tonnage") 3 else if (kind == no_trend) 0 else 2

	# what a withheld tonnage panel says where its line would be
	withheld_note : U64 -> Str
	withheld_note = |measured| "tonnage: ${U64.to_str(measured)} of 3 months measured - the line draws at 3"

	# The threshold scale around the measured extremes, in the spine's scaled
	# units: the data's own range when it spans at least a fifth of the
	# highest value, and otherwise that fifth, rounded up to an even count of
	# steps, centred on the data. A flat series then sits exactly on the
	# middle mark, whose label states its value, rather than on the floor of a
	# range of zero, and a nearly flat one is not stretched to the panel's
	# height, which would draw a few watts as a climb.
	axis_of : I64, I64 -> { lo : I64, span : I64 }
	axis_of = |fmin, fmax| {
		d = fmax - fmin
		fifth = I64.max(fmax // 5, 10)
		least = fifth + fifth % 2
		if (d >= least) { lo: fmin, span: d } else { lo: fmin - (least - d) // 2, span: least }
	}

	# The fitness axis's top, in tenths: the highest month rounded up to a
	# multiple of four, so every quarter mark is a whole value, and never
	# under four.
	fit_span_of : I64 -> I64
	fit_span_of = |fit_max| I64.max(((fit_max + 39) // 40) * 40, 40)

	# The marks' labels, bottom up, at the axis's values in the kind's units.
	# A mark whose label equals the one below it carries none: a label states
	# the value its line is at, and at a label's resolution two lines can
	# round to one value.
	axis_ticks_at : List(F32), [Metric, Imperial], Str, Str, I64, I64 -> List({ q : F32, label : Str })
	axis_ticks_at = |qs, units, kind, fam, lo, span|
		(
			List.fold(
				qs,
				{ prev: "", out: [] },
				|st, q| {
					label = spine_label(units, lo + (F32.to_i64_try(q * I64.to_f32(span)) ?? 0), kind, fam)
					if (label == st.prev) st else { prev: label, out: List.append(st.out, { q, label }) }
				},
			)
		).out

	# the same at the quarter marks
	axis_ticks : [Metric, Imperial], Str, Str, I64, I64 -> List({ q : F32, label : Str })
	axis_ticks = |units, kind, fam, lo, span| axis_ticks_at(grid_qs, units, kind, fam, lo, span)

	# the fitness panel's axis labels: the quarter marks from zero, and none
	# on a page whose family has no session yet
	page_ticks : Ui.Model, Geom -> List({ q : F32, label : Str })
	page_ticks = |model, g| if (g.has_fit) axis_ticks(model.units, fitness_kind, g.cur.fam, 0, g.fit_span) else []

	# the threshold panel's axis labels, in the kind's unit at its bottom,
	# middle and top, the panel being too short for more; none while the
	# panel is a line of text
	threshold_ticks : Ui.Model, Geom -> List({ q : F32, label : Str })
	threshold_ticks = |model, g| if (g.ready and g.cur.kind != no_trend and g.fmax > 0) axis_ticks_at(strip_qs, model.units, g.cur.kind, g.cur.fam, g.lo, F32.to_i64_try(g.frange) ?? 0) else []

	strip_qs : List(F32)
	strip_qs = [0.0, 0.5, 1.0]

	# the kind the fitness axis labels its values as
	fitness_kind : Str
	fitness_kind = "fitness"

	# the story chips' row, under the cards
	story_top : F32
	story_top = 172.0

	story_h : F32
	story_h = 24.0

	# The three panels' rows between the story chips and the year names:
	# each panel's title, then the panel. A threshold panel with a line to
	# draw takes about a quarter of the room; one that is a line of text
	# takes that line, and the fitness panel and the hours bars share the
	# rest, fitness the larger part.
	panels_of : F32, Bool -> { t1 : F32, p1t : F32, p1b : F32, t2 : F32, p2t : F32, p2b : F32, t3 : F32, p3t : F32, p3b : F32 }
	panels_of = |win_h, ready| {
		title = 18.0
		gap = 14.0
		top = story_top + story_h + 12.0
		bot = win_h - 92.0
		avail = (bot - top - 3.0 * title - 2.0 * gap).max(60.0)
		p2 = if (ready) (avail * 0.28) else 18.0
		p1 = if (ready) (avail * 0.47) else (avail - p2) * 0.66
		p3 = avail - p1 - p2
		t1 = top
		p1t = t1 + title
		p1b = p1t + p1
		t2 = p1b + gap
		p2t = t2 + title
		p2b = p2t + p2
		t3 = p2b + gap
		p3t = t3 + title
		{ t1, p1t, p1b, t2, p2t, p2b, t3, p3t, p3b: p3t + p3 }
	}

	geom : Ui.Model -> Geom
	geom = |model| {
		cur = spine_at(model.career_spines, model.spine_idx)
		measured = List.len(List.keep_if(cur.rows, |m| m.spine_v > 0))
		ready = cur.kind != no_trend and measured >= spine_need(cur.kind)
		months = cur.rows
		n = List.len(months)
		nf = U64.to_f32(n)
		p = progress(model)
		plot_l = pad
		plot_r = model.win.w - Theme.pad_r
		plot_w = plot_r - plot_l
		# the camera pulls back: early in the sweep the axis frames only the
		# months that have arrived, and widens to the true full range as more
		# do. It lands exactly on the full range, since the settled view is
		# the honest one. Never under eight months, so a career of a month or
		# two stands at the left of an axis of eight rather than a month
		# filling half the plot.
		shown = if (nf < 8.0) (8.0) else (nf * p).max(8.0).min(nf)
		# threshold scale from the measured months only; 0 means that family
		# had no threshold that month
		fmax = List.fold(months, 0.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		fmin = List.fold(months, fmax, |a, m| if (m.spine_v > 0 and m.spine_v < a) m.spine_v else a)
		axis = axis_of(fmin, fmax)
		rows = panels_of(model.win.h, ready)
		secs = List.map(months, |m| List.fold(model.career_fam_months, 0.I64, |a, fm| if (fm.fam == cur.fam and fm.month == m.month) (fm.secs) else a))
		smax = List.fold(secs, 0.I64, |a, s| if (s > a) s else a)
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
			line_top: rows.p1t,
			line_bot: rows.p1b,
			th_top: rows.p2t,
			th_bot: rows.p2b,
			bars_top: rows.p3t,
			bars_bot: rows.p3b,
			titles: { fit: rows.t1, th: rows.t2, hours: rows.t3 },
			shown,
			# the head crosses the months on the axis: a career shorter than the
			# axis ends where its last month does
			head_x: plot_l + (if (shown >= nf) (p * nf / shown) else 1.0) * plot_w,
			fmax,
			lo: axis.lo,
			frange: I64.to_f32(axis.span),
			has_fit: List.any(months, |m| m.fit >= 0),
			fit_span: fit_span_of(List.fold(months, 0.I64, |a, m| if (m.fit > a) m.fit else a)),
			secs,
			hspan: I64.max((smax + 3599) // 3600, 1),
		}
	}

	xf : Geom, U64 -> F32
	xf = |g, i| g.plot_l + (U64.to_f32(i) + 0.5) / g.shown * g.plot_w

	# one month's slot on the axis
	slot : Geom -> F32
	slot = |g| g.plot_w / g.shown

	# the threshold panel's inner margin, so a dot at the scale's top or
	# bottom keeps clear of the panel's edge
	th_margin : Geom -> F32
	th_margin = |g| (g.th_bot - g.th_top) * 0.14

	# a height on the threshold panel by its share of the scale
	th_q : Geom, F32 -> F32
	th_q = |g, q| g.th_bot - th_margin(g) - q * (g.th_bot - g.th_top - 2.0 * th_margin(g))

	# a threshold's height on the threshold panel
	yf : Geom, I64 -> F32
	yf = |g, v| th_q(g, I64.to_f32(v - g.lo) / g.frange)

	# a fitness value's height on the fitness panel, from zero
	yfit : Geom, I64 -> F32
	yfit = |g, v| g.line_bot - (I64.to_f32(v) / I64.to_f32(g.fit_span)) * (g.line_bot - g.line_top)

	# a fitness in tenths as the page says it, whole
	fit_word : I64 -> Str
	fit_word = |v| I64.to_str((v + 5) // 10)

	# a month key, YYYY-MM, as the page says it
	month_name : Str -> Str
	month_name = |ym| {
		bytes = Str.to_utf8(ym)
		m = I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(bytes, 5), 2))) ?? 1
		"${(List.get(Heat.month_names, I64.to_u64_try(m - 1) ?? 0)) ?? ""} ${Str.from_utf8_lossy(List.take_first(bytes, 4))}"
	}

	# a threshold as a sentence says it: watts with their unit, a pace with
	# its distance, a tonnage as its label
	thr_words : [Metric, Imperial], I64, Str, Str -> Str
	thr_words = |units, v, kind, fam|
		if (kind == "power") "${I64.to_str(v // Db.spine_scale(kind))} W"
		else if (kind == "pace") "${spine_label(units, v, kind, fam)}${Sports.pace_label_for(units, fam)}"
		else spine_label(units, v, kind, fam)

	# The families a threshold can be measured for, and how: cycling from a
	# power meter, the pace families from a long unbroken effort. Any other
	# sport has no threshold, and its page says so.
	threshold_how : Str, Str -> [Power, Pace, NoThreshold]
	threshold_how = |fam, kind|
		if (kind == "power") Power
		else if (kind == "pace") Pace
		else if (fam == Sports.family_head("bike")) Power
		else if (List.contains(Sports.pace_target_families, fam)) Pace
		else NoThreshold

	# one family's efforts, as the pace sentence counts them
	efforts_of : Str -> Str
	efforts_of = |fam|
		if (fam == "Run") "runs"
		else if (fam == "Rowing") "rows"
		else if (fam == "Swim") "swims"
		else if (fam == "Walk") "walks"
		else "efforts"

	# the threshold panel's title, naming the quantity and the sport
	strip_title : [Metric, Imperial], Db.CareerSpine -> Str
	strip_title = |units, cur|
		if (cur.kind == "tonnage") "monthly tonnage - ${page_word(cur)}"
		else
			match threshold_how(cur.fam, cur.kind) {
				Power => "threshold watts - ${page_word(cur)}"
				Pace => "threshold pace${Sports.pace_label_for(units, cur.fam)} - ${page_word(cur)}"
				NoThreshold => "threshold - ${page_word(cur)}"
			}

	# What a threshold panel with too few months to draw says instead: the
	# one month measured and its value, or that none was, and what would
	# measure one. A tonnage arc says how many of its three months it has.
	strip_note : [Metric, Imperial], Db.CareerSpine -> Str
	strip_note = |units, cur| {
		how =
			match threshold_how(cur.fam, cur.kind) {
				Power => "a threshold needs a power meter on two hard 20-minute efforts"
				Pace => "a threshold pace needs two hard 20-minute ${efforts_of(cur.fam)} without stopping"
				NoThreshold => ""
			}
		one = List.first(List.keep_if(cur.rows, |m| m.spine_v > 0))
		if (cur.kind == "tonnage") withheld_note(List.len(List.keep_if(cur.rows, |r| r.spine_v > 0)))
		else if (how == "") "not measured - ${page_word(cur)} has no threshold"
		else
			match one {
				Ok(m) if List.len(List.keep_if(cur.rows, |r| r.spine_v > 0)) == 1 => "measured once: ${thr_words(units, m.spine_v, cur.kind, cur.fam)} in ${month_name(m.month)} - ${how}"
				_ => "not measured yet - ${how}"
			}
	}

	# The three facts over the chart: the family's peak fitness and its
	# month, its fitness now, and its threshold's story from first to latest
	# with the best between.
	Story : { peak : Str, now : Str, threshold : Str }

	story : [Metric, Imperial], Db.CareerSpine -> Story
	story = |units, cur| {
		fits = List.keep_if(cur.rows, |m| m.fit >= 0)
		peak = List.fold(fits, { fit: -1.I64, month: "" }, |a, m| if (m.fit > a.fit) { fit: m.fit, month: m.month } else a)
		now = (List.last(fits)) ?? { month: "", load: 0, spine_v: 0, fit: -1, partial: Bool.False }
		thr = List.keep_if(cur.rows, |m| m.spine_v > 0)
		w = |v| thr_words(units, v, cur.kind, cur.fam)
		best = List.fold(thr, 0.I64, |a, m| if (m.spine_v > a) m.spine_v else a)
		{
			peak: if (peak.fit < 0) "-" else "${fit_word(peak.fit)} - ${month_name(peak.month)}",
			now: if (now.fit < 0) "-" else fit_word(now.fit),
			# a sport with no threshold by nature says so, never that one is
			# still to be measured
			threshold: match List.first(thr) {
				Err(_) =>
					match threshold_how(cur.fam, cur.kind) {
						NoThreshold => "none for this sport"
						_ => "not measured"
					}
				Ok(first) if List.len(thr) == 1 => "${w(first.spine_v)}, measured once"
				Ok(_) if List.all(thr, |m| m.spine_v == best) => "${w(best)}, unchanged"
				Ok(first) => "${w(first.spine_v)} to ${w((List.last(thr) ?? first).spine_v)}, best ${w(best)}"
			},
		}
	}

	# the story chips' boxes and their two texts each, left to right from
	# the panel's edge: a muted name and the value after it
	StoryChip : { box : Labels.Rect, name : Str, value : Str, name_x : F32, value_x : F32 }

	story_chips : [Metric, Imperial], Geom, Scene.Measure -> List(StoryChip)
	story_chips = |units, g, measure| {
		s = story(units, g.cur)
		parts = [{ name: "peak fitness", value: s.peak }, { name: "now", value: s.now }, { name: "threshold", value: s.threshold }]
		(
			List.fold(
				parts,
				{ x: 36.0, out: [] },
				|st, c| {
					nw = measure(c.name, 11.0, Data)
					vw = measure(c.value, 11.0, Data)
					w = 11.0 + nw + 7.0 + vw + 11.0
					chip = { box: { x: st.x, y: story_top, w, h: story_h }, name: c.name, value: c.value, name_x: st.x + 11.0, value_x: st.x + 11.0 + nw + 7.0 }
					{ x: st.x + w + 8.0, out: List.append(st.out, chip) }
				},
			)
		).out
	}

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

	# the fitness line's peak and its latest month, by month index and
	# value; the first month at the highest value is the peak. A family with
	# no session has neither.
	fit_marks : Geom -> Try({ peak : { i : U64, f : I64 }, now : { i : U64, f : I64 } }, [NoFitness])
	fit_marks = |g| {
		idx = List.keep_if(List.map_with_index(g.months, |m, i| { m, i }), |x| x.m.fit >= 0)
		match idx {
			[] => Err(NoFitness)
			_ =>
				Ok({
					peak: List.fold(idx, { i: 0.U64, f: -1.I64 }, |a, x| if (x.m.fit > a.f) { i: x.i, f: x.m.fit } else a),
					now: List.fold(idx, { i: 0.U64, f: -1.I64 }, |_a, x| { i: x.i, f: x.m.fit }),
				})
		}
	}

	# the fitness line as screen points, `ok` marking a month the family has
	# a fitness in (every month from its first session), and the curve drawn
	# between adjacent such months as short straight steps of a monotone
	# cubic (tangent); a month without one ends one run and starts another
	spine_pts : Geom -> List(Ui.SpinePt)
	spine_pts = |g| List.map_with_index(g.months, |m, i| { x: xf(g, i), y: yfit(g, m.fit), ok: m.fit >= 0 })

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

	# The threshold's step line, run by run: a run is consecutive measured
	# months, drawn flat at a month's value until the next month and then up
	# or down to that month's, since a threshold holds until an effort moves
	# it. A month with no threshold ends a run, and a run of one month is a
	# point. Only the months the head has passed.
	step_runs : Geom -> List(List(Labels.Pt))
	step_runs = |g|
		if (!(g.ready)) [] else {
			pts = List.keep_oks(
				List.map_with_index(g.months, |m, i| { m, i }),
				|x| if (x.m.spine_v > 0 and xf(g, x.i) <= g.head_x) Ok({ i: x.i, x: xf(g, x.i), y: yf(g, x.m.spine_v) }) else Err(Hidden),
			)
			folded = List.fold(
				pts,
				{ runs: [], cur: [], last_i: 0.U64, last_y: 0.0 },
				|st, pt|
					if !(List.is_empty(st.cur)) and pt.i == st.last_i + 1 {
						{ ..st, cur: List.concat(st.cur, [{ x: pt.x, y: st.last_y }, { x: pt.x, y: pt.y }]), last_i: pt.i, last_y: pt.y }
					} else {
						{ runs: if (List.is_empty(st.cur)) st.runs else List.append(st.runs, st.cur), cur: [{ x: pt.x, y: pt.y }], last_i: pt.i, last_y: pt.y }
					},
			)
			if (List.is_empty(folded.cur)) folded.runs else List.append(folded.runs, folded.cur)
		}

	# a run as drawn: a run of one month becomes a level tick across half its
	# slot, centred on the month; a longer run is its own steps
	lone_tick : Geom, List(Labels.Pt) -> List(Labels.Pt)
	lone_tick = |g, run| tick_of(slot(g) / 4.0, run)

	# a run of one point as a level stroke `half` either side of it; any
	# other run as it is
	tick_of : F32, List(Labels.Pt) -> List(Labels.Pt)
	tick_of = |half, run|
		match List.first(run) {
			Ok(pt) if List.len(run) == 1 => [{ x: pt.x - half, y: pt.y }, { x: pt.x + half, y: pt.y }]
			_ => run
		}

	# the step line as segments, for the labels to keep off
	step_segs : Geom -> List(Labels.Seg)
	step_segs = |g|
		List.join(
			List.map(
				step_runs(g),
				|r| {
					run = lone_tick(g, r)
					List.map2(List.drop_last(run, 1), List.drop_first(run, 1), |a, b| { x0: a.x, y0: a.y, x1: b.x, y1: b.y })
				},
			),
		)

	# every month that set a new best threshold, in order, as dots on the
	# threshold panel: the first measured month, then each that beat every
	# month before it. A series that never moved has one.
	best_dots : Geom -> List({ x : F32, y : F32, i : U64, v : I64 })
	best_dots = |g|
		if (!(g.ready)) [] else List.keep_oks(bests_of(g.months), |b| if (xf(g, b.i) <= g.head_x) Ok({ x: xf(g, b.i), y: yf(g, b.v), i: b.i, v: b.v }) else Err(Ahead))

	# the months of a series that set a new best, by index and value: the
	# first measured month, then each that beat every month before it
	bests_of : List(Db.CareerMonth) -> List({ i : U64, v : I64 })
	bests_of = |months|
		(
			List.fold(
				List.map_with_index(months, |m, i| { m, i }),
				{ run: 0.I64, out: [] },
				|st, x| if (x.m.spine_v > st.run) { run: x.m.spine_v, out: List.append(st.out, { i: x.i, v: x.m.spine_v }) } else st,
			)
		).out

	# the dots the threshold panel draws: every new best
	threshold_dots : Geom -> List({ x : F32, y : F32, i : U64 })
	threshold_dots = |g| List.map(best_dots(g), |d| { x: d.x, y: d.y, i: d.i })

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

	# the chart's marks, in the order they stack: fitness blue, the sport's
	# colour for its threshold and its hours, gold for the peak
	chart_shapes : Ui.Model, Geom -> List(Marks.Shape)
	chart_shapes = |model, g| {
		col = Theme.sport_color(g.cur.fam)
		measure = Scene.measure_of(model)
		cards = List.join(List.map([0, 1, 2, 3], |i| Marks.card(card_box(model.win.w, i))))
		chips = List.join(List.map(story_chips(model.units, g, measure), |c| Marks.card(c.box)))
		# alternate years shaded across all three panels, rising with the head
		bands = List.join(List.map(List.keep_if(year_spans(g), |y| y.shaded), |y| Marks.shade({ x: y.x0, y: g.titles.fit, w: y.x1 - y.x0, h: g.bars_bot - g.titles.fit }, Color.with_alpha(Theme.ink, Theme.a_area))))
		# the fitness panel's rules at its quarter marks, labelled in the scene
		grid = if (rules_shown(g)) List.join(List.map(grid_qs, |q| Marks.grid_h(g.plot_l, g.plot_r, g.line_bot - q * (g.line_bot - g.line_top)))) else []
		runs = Marks.chain(List.keep_if(spine_segs(g), |s| s.x1 <= g.head_x))
		area = List.join(List.map(runs, |run| Marks.area(run, g.line_bot, Color.with_alpha(Theme.ctl_c, Theme.a_rug))))
		line = List.join(List.map(runs, |run| Marks.line(run, Theme.ctl_c)))
		fit_dots =
			match fit_marks(g) {
				Ok(fm) if p_done(g) =>
					List.concat(
						if (fm.now.i == fm.peak.i) [] else Marks.dot({ x: xf(g, fm.now.i), y: yfit(g, fm.now.f) }, Mid, Theme.ctl_c),
						Marks.dot({ x: xf(g, fm.peak.i), y: yfit(g, fm.peak.f) }, Mid, Theme.gold_c),
					)
				_ => []
			}
		# the threshold panel: its rules at the bottom, middle and top, the
		# step line, and a dot at each new best only, a marked test's month in
		# gold. A month with no measured neighbour is a run of one point, drawn
		# as a short level tick across its slot, so a dot always means a best.
		th_grid = if (g.ready) List.join(List.map(strip_qs, |q| Marks.grid_h(g.plot_l, g.plot_r, th_q(g, q)))) else []
		steps = List.join(List.map(step_runs(g), |run| Marks.line(lone_tick(g, run), col)))
		bests = List.join(List.map(best_dots(g), |d| Marks.dot({ x: d.x, y: d.y }, Data, col)))
		tests = List.join(List.map(test_marks(model, g), |t| Marks.dot({ x: t.x, y: t.y }, Data, Theme.gold_c)))
		# the hours panel: a rule at its top, and the family's moving time
		# each month as a bar from the base, fainter for the month in progress
		h_grid = Marks.grid_h(g.plot_l, g.plot_r, g.bars_top)
		bars = List.join(List.map(hour_bars(g), |b| Marks.bar(b.box, Color.with_alpha(col, if (b.partial) Theme.a_running else Theme.a_mark), Up)))
		# the comet: a bright head riding the line, halo fading behind it,
		# gone when settled - the finished view is a chart, not a show
		head_f = List.fold(List.map_with_index(g.months, |m, i| { m, i }), -1.I64, |a, x| if (x.m.fit >= 0 and xf(g, x.i) <= g.head_x) x.m.fit else a)
		comet =
			if g.p < 1.0 and head_f >= 0 {
				hc = { x: g.head_x, y: yfit(g, head_f) }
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
		List.join([cards, chips, bands, grid, area, line, fit_dots, th_grid, steps, bests, tests, h_grid, bars, comet, comp])
	}

	# whether the sweep has settled, when the page's dots stand
	p_done : Geom -> Bool
	p_done = |g| g.p >= 1.0

	grid_qs : List(F32)
	grid_qs = [0.0, 0.25, 0.5, 0.75, 1.0]

	# whether the page rules the fitness panel's quarter marks: on every
	# page whose family has a session
	rules_shown : Geom -> Bool
	rules_shown = |g| g.has_fit

	# each month's hours bar as drawn: from the panel's base, a share of the
	# panel's height by its moving time over the axis's top, risen with the
	# sweep, seven tenths of its month's slot wide and never wider than
	# bar_max_w, so a career of a few months draws bars, not blocks, and
	# only when taller than half a pixel
	bar_max_w : F32
	bar_max_w = 28.0

	hour_bars : Geom -> List({ box : Labels.Rect, partial : Bool, month : Str })
	hour_bars = |g| {
		bw = (slot(g) * 0.7).min(bar_max_w)
		List.keep_oks(
			List.map_with_index(g.months, |m, i| { m, i, s: (List.get(g.secs, i)) ?? 0 }),
			|x| {
				bx = xf(g, x.i) - bw / 2.0
				bh = (I64.to_f32(x.s) / I64.to_f32(g.hspan * 3600)) * (g.bars_bot - g.bars_top) * bar_rise(g, bx)
				if (bh > 0.5) Ok({ box: { x: bx, y: g.bars_bot - bh, w: bw, h: bh }, partial: x.m.partial, month: x.m.month }) else Err(Flat)
			},
		)
	}

	# each year's span on the axis, from its first month's slot to its last,
	# up to the head; every other year is shaded, and a year names itself
	# under the hours panel when its span is wide enough to hold the name
	year_gap : F32
	year_gap = 42.0

	year_spans : Geom -> List({ x0 : F32, x1 : F32, year : Str, shaded : Bool, named : Bool })
	year_spans = |g| {
		year_of = |m| Str.from_utf8_lossy(List.take_first(Str.to_utf8(m.month), 4))
		half = slot(g) / 2.0
		spans = List.fold(
			List.map_with_index(g.months, |m, i| { m, i }),
			[],
			|acc, x| {
				yr = year_of(x.m)
				match List.last(acc) {
					Ok(lastspan) if lastspan.year == yr => List.append(List.drop_last(acc, 1), { ..lastspan, x1: xf(g, x.i) + half })
					_ => List.append(acc, { x0: xf(g, x.i) - half, x1: xf(g, x.i) + half, year: yr })
				}
			},
		)
		List.keep_oks(
			spans,
			|s|
				if s.x0 >= g.head_x {
					Err(Ahead)
				} else {
					x1 = F32.min(s.x1, F32.max(g.head_x, s.x0))
					odd = ((I64.from_str(s.year) ?? 0) % 2) != 0
					Ok({ x0: s.x0, x1, year: s.year, shaded: odd, named: x1 - s.x0 >= year_gap })
				},
		)
	}

	# the marked tests on the threshold panel whose month the head has
	# passed: the dot's centre and the test's kind
	test_marks : Ui.Model, Geom -> List({ x : F32, y : F32, kind : Str })
	test_marks = |model, g|
		if (!(g.ready)) [] else {
			List.keep_oks(
				model.career_tests,
				|t|
					if marks_spine(t, g.cur.fam, g.cur.kind) {
						match List.first(List.keep_if(List.map_with_index(g.months, |m, i| { m, i }), |x| x.m.month == t.month)) {
							Ok(x) if x.m.spine_v > 0 and xf(g, x.i) <= g.head_x => Ok({ x: xf(g, x.i), y: yf(g, x.m.spine_v), kind: t.kind })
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
	# the cards and the story chips, the panels' titles and axes, a
	# threshold panel's note when it has no line, and the footer. Then the
	# labels on the chart: the fitness peak and latest, the threshold's best
	# and the test kinds (kept, they never drop), the year names and the
	# strip's family names. A strip name is in the strip's hover tooltip.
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
		# where the panels' annotations may sit: over the plot and its left
		# axis, from the story chips down to the hours panel
		chart = { x: g.plot_l - 40.0, y: story_top + story_h + 2.0, w: g.plot_w + 40.0, h: g.bars_bot - story_top - story_h - 2.0 }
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
		dist_v = Units.dist_value(units, tot.m)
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
			{ v: time_text(ease_i(tot.h10), tot.h10), c: "moving time" },
			{ v: if (tot.m <= 0.0) "-" else dist_text(dist_v * F32.to_f64(g.p), Units.dist_unit(units)), c: "distance" },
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
		chip_texts = List.join(
			List.map(
				story_chips(units, g, measure),
				|c| [fix(Scene.data(c.name, 11.0, ink_faint), c.name_x, story_top + 5.0, Left, c.box), fix(Scene.data(c.value, 11.0, Theme.ink), c.value_x, story_top + 5.0, Left, c.box)],
			),
		)
		# the panels' titles, each naming its quantity and the sport
		titles = [
			fix(Scene.prose("fitness - ${word}", 13.0, Theme.ink), g.plot_l, g.titles.fit, Left, panel),
			fix(Scene.prose(strip_title(units, g.cur), 13.0, Theme.ink), g.plot_l, g.titles.th, Left, panel),
			fix(Scene.prose("hours per month - ${word}", 13.0, Theme.ink), g.plot_l, g.titles.hours, Left, panel),
		]
		# each panel's axis down the left: fitness at its quarter marks, the
		# threshold at its bottom, middle and top, and the hours at the top of
		# the bars' scale
		axis = |t, y| fix(Scene.data(t, 10.0, ink_faint), g.plot_l - 8.0, y - 5.0, Right, panel)
		grid = List.join([
			List.map(page_ticks(model, g), |t| axis(t.label, g.line_bot - t.q * (g.line_bot - g.line_top))),
			List.map(threshold_ticks(model, g), |t| axis(t.label, th_q(g, t.q))),
			[axis("${I64.to_str(g.hspan)} h", g.bars_top)],
		])
		# a threshold panel with too few months says what it has instead
		note = if (g.ready) [] else [fix(Scene.data(strip_note(units, g.cur), 12.0, ink_muted), g.plot_l, g.th_top, Left, panel)]
		# the fitness line's peak and its latest month, each labelled once:
		# one month that is both carries one label
		lab = |txt, col, x, y| {
			over = { x, y: y - 24.0, align: Center }
			over_end = { x: x + 4.0, y: y - 24.0, align: Right }
			over_start = { x: x - 4.0, y: y - 24.0, align: Left }
			under = { x, y: y + 10.0, align: Center }
			under_end = { x: x + 4.0, y: y + 10.0, align: Right }
			right = { x: x + 10.0, y: y - 6.5, align: Left }
			left = { x: x - 10.0, y: y - 6.5, align: Right }
			Scene.kept(measure, Scene.data(txt, 12.0, col), [over, over_end, over_start, under, under_end, left, right], prio_milestone, chart)
		}
		fit_labels =
			match fit_marks(g) {
				Ok(fm) if p_done(g) =>
					if fm.now.i == fm.peak.i {
						[lab("now ${fit_word(fm.now.f)}, peak", Theme.ink, xf(g, fm.peak.i), yfit(g, fm.peak.f))]
					} else {
						[lab("peak ${fit_word(fm.peak.f)}", Theme.ink, xf(g, fm.peak.i), yfit(g, fm.peak.f)), lab("now ${fit_word(fm.now.f)}", Theme.ink, xf(g, fm.now.i), yfit(g, fm.now.f))]
					}
				_ => []
			}
		# the highest new best names itself, in the sport's colour
		best_label =
			match List.last(best_dots(g)) {
				Ok(d) if p_done(g) => [lab("best ${thr_words(units, d.v, sp.kind, sp.fam)}", Theme.sport_color(sp.fam), d.x, d.y)]
				_ => []
			}
		tests = List.map(
			test_marks(model, g),
			|t| {
				under = { x: t.x, y: t.y + 10.0, align: Center }
				over = { x: t.x, y: t.y - 20.0, align: Center }
				right = { x: t.x + 10.0, y: t.y - 6.5, align: Left }
				left = { x: t.x - 10.0, y: t.y - 6.5, align: Right }
				Scene.kept(measure, Scene.data("${t.kind} test", 11.0, Theme.gold_c), [under, over, right, left], prio_note, chart)
			},
		)
		years = List.keep_oks(
			year_spans(g),
			|y|
				if y.named {
					Ok(Scene.free(measure, Scene.data(y.year, 10.0, Color.with_alpha(ink_muted, Theme.a_year)), [{ x: (y.x0 + y.x1) / 2.0, y: g.bars_bot + 6.0, align: Center }], prio_year, panel))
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
		List.join([card_texts, chip_texts, titles, grid, note, fit_labels, best_label, tests, years, names])
	}

	# what the chart's labels keep off: the chrome, every shape the view
	# draws (marks), the composition strip's whole length, the fitness line
	# and the threshold's step line
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| {
		boxes = List.concat(Chrome.boxes(model, measure), List.map(marks(model, measure), |m| m.box))
		g = geom(model)
		if g.n < 2 {
			{ boxes, segs: [] }
		} else {
			{ boxes: List.append(boxes, { x: 36.0, y: comp_y(model.win.h), w: g.plot_r - 36.0, h: 12.0 }), segs: List.concat(spine_segs(g), step_segs(g)) }
		}
	}

	# the shapes no text may cover but its own: the pills and the XP rail,
	# the kind chips, the level and streak chips, and with a history the
	# cards, the story chips, the fitness peak and latest dots, the
	# threshold's best and test dots, the hours bars and the strip's
	# segments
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
			fit_dots =
				match fit_marks(g) {
					Ok(fm) if p_done(g) => [dot("the peak fitness dot", xf(g, fm.peak.i), yfit(g, fm.peak.f), Marks.dot_r(Mid)), dot("the latest fitness dot", xf(g, fm.now.i), yfit(g, fm.now.f), Marks.dot_r(Mid))]
					_ => []
				}
			bests = List.map(best_dots(g), |d| dot("the best threshold dot of month ${U64.to_str(d.i + 1)}", d.x, d.y, Marks.dot_r(Data)))
			tests = List.map(test_marks(model, g), |t| dot("the ${t.kind} test dot", t.x, t.y, Marks.dot_r(Data)))
			cards = List.map([0, 1, 2, 3], |i| { key: "card ${I64.to_str(i + 1)}", box: card_box(model.win.w, i) })
			story_boxes = List.map(story_chips(model.units, g, measure), |c| { key: "the ${c.name} chip", box: c.box })
			bars = List.map(hour_bars(g), |b| { key: "the hours bar for ${b.month}", box: b.box })
			cy = comp_y(model.win.h)
			segments = List.keep_oks(strip(model, g), |s| if (s.seg > 1.0) Ok({ key: "the ${sport_word(s.sport)} strip segment", box: { x: s.x0, y: cy, w: (s.seg - 1.5).max(1.0), h: 12.0 } }) else Err(Undrawn))
			List.join([shapes, cards, story_boxes, fit_dots, bests, tests, bars, segments])
		}
	}

	# how far a bar whose left edge is bx has risen: whole once the sweep
	# settles, rising from the moment the head reaches it before then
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

# the story over the chart: the peak fitness and its month, the fitness
# now, and the threshold from first to latest with the best between, said
# once for one month, as not measured for none, and as none for a sport
# that has no threshold
expect {
	mo = |m, f, v| { month: m, load: 100, spine_v: v, fit: f, partial: Bool.False }
	ride = |rows| { fam: "Ride", kind: "power", rows }
	many = Career.story(Metric, ride([mo("2023-04", 380, 1790), mo("2023-05", 300, 0), mo("2026-05", 260, 2710), mo("2026-12", 330, 2350)]))
	once = Career.story(Metric, ride([mo("2025-05", 120, 770), mo("2025-06", 150, 0)]))
	none = Career.story(Metric, ride([mo("2025-05", 120, 0)]))
	many == { peak: "38 - Apr 2023", now: "33", threshold: "179 W to 235 W, best 271 W" }
		and once.threshold == "77 W, measured once" and once.now == "15"
		and (Career.story(Metric, ride([mo("2025-05", 120, 2380), mo("2025-06", 150, 2380)]))).threshold == "238 W, unchanged"
		and (Career.story(Metric, ride([mo("2025-05", 120, 2380), mo("2025-06", 150, 2000), mo("2025-07", 150, 2380)]))).threshold == "238 W to 238 W, best 238 W"
		and none.threshold == "not measured"
		and (Career.story(Metric, { fam: "WeightTraining", kind: Career.no_trend, rows: [mo("2025-05", 120, 0)] })).threshold == "none for this sport"
}

# a threshold panel with too few months to draw says what it has and what
# would measure one, in the words of its sport, and a sport with no
# threshold says so
expect {
	mo = |m, v| { month: m, load: 100, spine_v: v, fit: 100, partial: Bool.False }
	Career.strip_note(Metric, { fam: "Ride", kind: "power", rows: [mo("2025-05", 770), mo("2025-06", 0)] }) == "measured once: 77 W in May 2025 - a threshold needs a power meter on two hard 20-minute efforts"
		and Career.strip_note(Metric, { fam: "Ride", kind: Career.no_trend, rows: [mo("2025-05", 0)] }) == "not measured yet - a threshold needs a power meter on two hard 20-minute efforts"
		and Career.strip_note(Metric, { fam: "Rowing", kind: Career.no_trend, rows: [mo("2025-05", 0)] }) == "not measured yet - a threshold pace needs two hard 20-minute rows without stopping"
		and Career.strip_note(Metric, { fam: "WeightTraining", kind: Career.no_trend, rows: [mo("2025-05", 0)] }) == "not measured - strength has no threshold"
}

# a new best is the first measured month and each that beats every month
# before it: a series that never moved has one, a dip and a climb back to
# the same value add none
expect {
	mo = |v| { month: "2026-01", load: 100, spine_v: v, fit: 100, partial: Bool.False }
	Career.bests_of([mo(0), mo(770), mo(770), mo(0), mo(770)]) == [{ i: 1, v: 770 }]
		and Career.bests_of([mo(1790), mo(1850), mo(1700), mo(1850), mo(2710), mo(2350)]) == [{ i: 0, v: 1790 }, { i: 1, v: 1850 }, { i: 4, v: 2710 }]
		and Career.month_name("2023-04") == "Apr 2023" and Career.fit_word(375) == "38"
}

# a threshold panel draws its line from its second measured month, a
# tonnage panel from its third, and the withheld tonnage page says how many
# it has
expect Career.spine_need("power") == 2 and Career.spine_need("pace") == 2 and Career.spine_need("tonnage") == 3 and Career.spine_need(Career.no_trend) == 0
expect Career.withheld_note(2) == "tonnage: 2 of 3 months measured - the line draws at 3"

# the fitness axis runs from zero to the highest month rounded up to a
# multiple of four, so its quarter marks are whole and distinct, and it
# never spans less than four
expect {
	labels = |span| List.map(Career.axis_ticks(Metric, Career.fitness_kind, "Ride", 0, span), |t| t.label)
	Career.fit_span_of(623) == 640 and labels(640) == ["0", "16", "32", "48", "64"]
		and Career.fit_span_of(0) == 40 and labels(Career.fit_span_of(3)) == ["0", "1", "2", "3", "4"]
}

# a card's moving time reads in minutes under an hour and hours from one,
# and its distance in tenths under one unit, never as a zero
expect Career.time_text(7, 7) == "42 min" and Career.time_text(10, 10) == "1 h" and Career.time_text(47300, 47300) == "4,730 h" and Career.time_text(0, 0) == "under 3 min"
expect Career.dist_text(8.04, "km") == "8 km" and Career.dist_text(0.42, "km") == "0.4 km" and Career.dist_text(0.97, "mi") == "1 mi" and Career.dist_text(0.03, "km") == "under 0.1 km"

# a threshold month with no measured neighbour draws as a level tick, not a
# dot, so a dot on the threshold panel always marks a new best; a run of
# months draws as its own steps
expect {
	one = Career.tick_of(5.0, [{ x: 100.0, y: 40.0 }])
	two = [{ x: 100.0, y: 40.0 }, { x: 120.0, y: 40.0 }, { x: 120.0, y: 30.0 }]
	one == [{ x: 95.0, y: 40.0 }, { x: 105.0, y: 40.0 }] and Career.tick_of(5.0, two) == two
}
