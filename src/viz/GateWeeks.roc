import core.ZoneSource
import Chrome
import Db
import GateKit
import Labels
import Marks
import Ramp
import Scene
import Theme
import Ui
import Weeks
import Zones

GateWeeks :: [].{
	# The weeks tab's gate, zones and load: its fixtures here, its expects
	# below the block, on the athletes, faces, sizes and judges of GateKit.

	# ── the weeks tab's fixtures ────────────────────────────────────────────

	# a week's share of the athlete's usual volume: the first week the
	# biggest, a rest week in the middle and the running week partial
	week_share : U64 -> I64
	week_share = |i| (List.get([140, 90, 100, 110, 60, 0, 105, 115, 120, 95, 100, 40], i)) ?? 100

	# the zones each athlete's split was classified by, in turn: the global
	# set from a test alone; global zones from an age formula with four
	# sports' own zones set by hand, so only the running and swimming
	# boundary is estimated, which makes the longest note row and the
	# headline that names the estimated sports; none set; and none read
	hr_zones_of : U64 -> Db.HrZones
	hr_zones_of = |k| {
		turn = k % 4
		aged = ZoneSource.bounds_of_threshold(ZoneSource.threshold_from_max(180))
		if (turn == 0) Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: ZoneSource.none })
		else if (turn == 1) Set({ z2_max: 152.5, z3_max: 164.0, overrides: ["ride", "rowing", "trailrun", "virtualride"], estimate: ZoneSource.estimate(aged, List.join(List.map(["ride", "rowing", "trailrun", "virtualride"], |s| List.map([1, 2, 3, 4], |n| { n, sport: s, v: 110 + 10 * n }))), ["Ride", "Rowing", "Run", "Swim"], { lthr: [], age: 40 }) })
		else if (turn == 2) NotSet
		else Unread
	}

	# a lifting week (zone time and no polarized time) sits beside the
	# empty rest week, so one fixture draws a week with no segments
	zone_weeks_of : U64 -> List(Db.ZoneWeek)
	zone_weeks_of = |k|
		List.map_with_index(
			GateKit.week_starts,
			|wk, i| {
				s = week_share(i) * (60 + 15 * U64.to_i64_wrap(k % 5))
				z = { z1: s * 25, z2: s * 40, z3: s * 18, z4: s * 12, z5: s * 5 }
				lifting = i == 4
				easy = if (lifting) 0 else z.z1 + z.z2 - (if (i % 3 == 1) s * 30 else 0)
				moderate = if (lifting) 0 else z.z3 + (if (i % 3 == 1) s * 30 else 0)
				{ wk, days: if (i == 11) 4 else 7, z1: z.z1, z2: z.z2, z3: z.z3, z4: z.z4, z5: z.z5, easy, moderate, hard: if (lifting) 0 else z.z4 + z.z5, sessions: if (lifting) 0 else 10 + U64.to_i64_wrap(i % 5), easy_sessions: if (lifting) 0 else 8 + U64.to_i64_wrap(i % 3), secs: 0, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
			},
		)

	# each week starts from the CTL its ramp left the week before, except
	# that the running week starts unrounded, 0.06 under, so its end and
	# start rounded apart read a tenth more than its ramp; and for every
	# other athlete the rest week reads a start far above its end, which
	# only the focus line's hold reads: a bar draws the ramp. The first four
	# weeks are unjudged, their four weeks reaching back before the
	# fixture, and the eighth completes a fast build, gold in the chart
	# (ADR 0031)
	ramp_weeks_of : U64 -> List(Db.RampWeek)
	ramp_weeks_of = |k|
		List.map_with_index(
			GateKit.week_starts,
			|wk, i| {
				tss = week_share(i) * (4 + U64.to_i64_wrap(k % 4))
				ctl10 = 480 + U64.to_i64_wrap(i) * 7
				ramp10 = (List.get([75, -12, 18, 31, 0, -19, 42, 64, 25, 8, 12, -5], i)) ?? 0
				ctl_start = if (i == 5 and k % 2 == 1) 150.0 else if (i == 11) I64.to_f64(ctl10 - ramp10) / 10.0 - 0.06 else I64.to_f64(ctl10 - ramp10) / 10.0
				{ wk, days: if (i == 11) 4 else 7, tss, ctl10, ramp10, ctl_start, sessions: if (tss > 0) 1 else 0, est: 0, four: if (i < 4) Unjudged else if (i == 7) Judged(7.4) else Judged(2.0) }
			},
		)

	# the load mode's edges: two weeks before the athlete's history, with no
	# load and no CTL yet, a first week of history that counts its whole
	# CTL as its change, and a running week two days in that has lost
	# fitness so far
	edge_ramp : List(Db.RampWeek) -> List(Db.RampWeek)
	edge_ramp = |weeks|
		List.map_with_index(
			weeks,
			|w, i|
				if i < 2 {
					{ ..w, tss: 0, ctl10: 0, ramp10: 0, ctl_start: 0.0, sessions: 0, est: 0 }
				} else if i == 2 {
					{ ..w, ctl10: 113, ramp10: 0, ctl_start: 0.0 }
				} else if i == 11 {
					{ ..w, days: 2, ramp10: -8, ctl_start: I64.to_f64(w.ctl10 + 8) / 10.0 }
				} else {
					w
				},
		)

	# the load weeks with every change turned to a gain, or to a loss, each
	# week's start read back from its end
	signed_ramp : List(Db.RampWeek), I64 -> List(Db.RampWeek)
	signed_ramp = |weeks, sign| List.map(
		weeks,
		|w| {
			r = sign * (if (w.ramp10 < 0) 0 - w.ramp10 else w.ramp10)
			{ ..w, ramp10: r, ctl_start: I64.to_f64(w.ctl10 - r) / 10.0 }
		},
	)

	# the running week two days in, in the zones mode
	edge_zones : List(Db.ZoneWeek) -> List(Db.ZoneWeek)
	edge_zones = |weeks| List.map_with_index(weeks, |w, i| if (i == 11) { ..w, days: 2 } else w)

	# Whether a weeks scene reads every week the same way under its bar:
	# one date centred on each column on the date row, one figure centred on
	# each column with a `figure` on the figure row and none on a column
	# without, nothing else on the figure row, and "so far" over each
	# running week's column alone, its foot within 8 px over `under`, the
	# top of what the column draws highest.
	week_rows : List(Labels.Placed(Scene.Item)), List({ cx : F32, date : Str, under : F32, running : Bool, figure : Bool }), F32 -> Bool
	week_rows = |placed, cols, win_h| {
		centred = |p, cx| (p.box.x + p.box.w / 2.0 - cx).abs() < 0.5
		on_row = |p, y| (p.box.y - y).abs() < 0.01
		so_far = List.keep_if(placed, |p| p.item.text == "so far")
		figures = List.keep_if(placed, |p| on_row(p, Weeks.figure_row(win_h)))
		!(List.is_empty(cols))
			and List.all(cols, |c| List.count_if(placed, |p| p.item.text == c.date and centred(p, c.cx) and on_row(p, Weeks.date_row(win_h))) == 1)
			and List.len(figures) == List.count_if(cols, |c| c.figure)
			and List.all(cols, |c| List.count_if(figures, |p| centred(p, c.cx)) == (if (c.figure) 1 else 0))
			and List.len(so_far) == List.count_if(cols, |c| c.running)
			and List.all(so_far, |p| List.any(cols, |c| c.running and centred(p, c.cx) and p.box.y + p.box.h <= c.under and p.box.y + p.box.h >= c.under - 8.0))
	}

	# every other week's endurance time split against an unjudged threshold
	# alone, and the rest with some of it so and some strength beside it
	partly_unknown : List(Db.ZoneWeek) -> List(Db.ZoneWeek)
	partly_unknown = |zones| List.map_with_index(zones, |w, i| if (i % 2 == 0) { ..w, easy: 0, moderate: 0, hard: 0, sessions: 0, easy_sessions: 0, secs: 5400, unjudged_s: 5400 } else { ..w, unjudged_s: 1800, lift_s: 900 })

	weeks_models : U8 -> List({ name : Str, model : Ui.Model })
	weeks_models = |view|
		List.join(
			List.map_with_index(
				GateKit.athletes,
				|a, k| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = { ..GateKit.with_weeks(GateKit.athlete_model(a, sz), |t| { ..t, zones: zone_weeks_of(k), ramp: ramp_weeks_of(k), hr_zones: hr_zones_of(k) }), view }
							mode = if (view == 6) "zones" else "load"
							[
								{ name: "${a.name} ${mode} at ${GateKit.size_name(sz)}", model: base },
								{ name: "${a.name} ${mode} on a picked week at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, cursor: "2026-11-09" } } },
								{ name: "${a.name} ${mode} with no history at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, zones: [], ramp: [] } } },
								{ name: "${a.name} ${mode} split by power and pace alone at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, basis: { ..Db.no_basis, power_pace: 12 } } } },
								{ name: "${a.name} ${mode} with heart-rate averages alone at ${GateKit.size_name(sz)}", model: { ..base, data: [{ ctl: 1.0, atl: 1.0, tsb: 0.0, tss: 10.0 }], weeks: { ..base.weeks, zones: [], ramp: [], basis: { ..Db.no_basis, avg_only: 5 } } } },
								{ name: "${a.name} ${mode} unsplit with no zones set at ${GateKit.size_name(sz)}", model: { ..base, data: [{ ctl: 1.0, atl: 1.0, tsb: 0.0, tss: 10.0 }], weeks: { ..base.weeks, zones: [], ramp: [], hr_zones: NotSet, basis: { ..Db.no_basis, avg_only: 5 } } } },
								{ name: "${a.name} ${mode} partly not known at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, zones: partly_unknown(base.weeks.zones) } } },
								{ name: "${a.name} ${mode} at its edges at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, zones: edge_zones(base.weeks.zones), ramp: edge_ramp(base.weeks.ramp) } } },
								{ name: "${a.name} ${mode} with gains alone at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, ramp: signed_ramp(base.weeks.ramp, 1) } } },
								{ name: "${a.name} ${mode} with losses alone at ${GateKit.size_name(sz)}", model: { ..base, weeks: { ..base.weeks, ramp: signed_ramp(base.weeks.ramp, -1) } } },
								{ name: "${a.name} ${mode} with filled sessions at ${GateKit.size_name(sz)}", model: { ..base, filled: GateKit.filled_of(a) } },
								{ name: "${a.name} ${mode} seeded with filled sessions at ${GateKit.size_name(sz)}", model: { ..base, filled: GateKit.filled_of(a), seed: GateKit.young_seed } },
							]
						},
					),
				),
			),
		)
}

# The zones chart's 80/20 line never crosses a bar's body: at every size,
# no tick or dash of it shares any area with a bar it is drawn over, while
# a tick meets each bar with polarized time on both sides.
expect List.all(
	List.keep_if(GateWeeks.weeks_models(6), |e| !(List.is_empty(e.model.weeks.zones))),
	|e| {
		bs = List.keep_if(Zones.bars(e.model, GateKit.measure), |b| Zones.split_s(b.w) > 0)
		p = Marks.ref_parts(Zones.line_y(Zones.layout(e.model, GateKit.measure)), Weeks.plot_left, Weeks.plot_right(e.model.win.w), List.map(bs, |b| { x0: b.box.x, x1: b.box.x + b.box.w }))
		clear = List.all(List.concat(p.ticks, p.dashes), |r| List.all(bs, |b| !(Labels.intersects(r, b.box))))
		clear and List.len(p.ticks) == 2 * List.len(bs)
	},
)

# the weeks tab's gates: zones and load for every athlete at every size,
# with no week picked, on a picked week, with no history, and at the load
# mode's edges, in the brand faces and in the built-in face
expect {
	bad = GateKit.failures(|m| GateKit.judge(Zones.owned(m, GateKit.measure), Zones.marks(m, GateKit.measure)), GateWeeks.weeks_models(6))
	bad == []
}
expect GateKit.failures(|m| GateKit.judge(Zones.owned(m, GateKit.builtin_measure), Zones.marks(m, GateKit.builtin_measure)), GateWeeks.weeks_models(6)) == []
expect {
	bad = GateKit.failures(|m| GateKit.judge(Ramp.owned(m, GateKit.measure), Ramp.marks(m, GateKit.measure)), GateWeeks.weeks_models(7))
	bad == []
}
expect GateKit.failures(|m| GateKit.judge(Ramp.owned(m, GateKit.builtin_measure), Ramp.marks(m, GateKit.builtin_measure)), GateWeeks.weeks_models(7)) == []

# wherever the zones chart draws, every week with polarized time is a share
# bar the plot's full height; the plot stands no taller than Zones.plot_max
# nor than a third of the load mode's band past Zones.plot_least, and at
# least 80 high at every size; a week of hours not known is an outline as
# tall, the lifting week keeps its stub, and one 80/20 line crosses them
expect List.all(
	List.keep_if(GateWeeks.weeks_models(6), |e| !(List.is_empty(e.model.weeks.zones))),
	|e| {
		lay = Zones.layout(e.model, GateKit.measure)
		h = lay.bot - lay.top
		bs = Zones.bars(e.model, GateKit.measure)
		ks = List.map(Zones.marks(e.model, GateKit.measure), |m| m.key)
		h <= Zones.plot_max + 0.01 and h <= F32.max(Zones.plot_least, (Weeks.bars_bot(e.model.win.h) - Weeks.bars_top) / 3.0) + 0.01 and h >= Zones.plot_floor
			and List.all(bs, |b| if (Zones.split_s(b.w) > 0 or Zones.unknown_week(b.w)) ((b.box.h - h).abs() < 0.01) else (b.box.h - 3.0).abs() < 0.01)
			and List.any(bs, |b| b.w.wk == "2026-09-21" and Zones.split_s(b.w) == 0)
			and List.count_if(ks, |k| k == "the 80/20 line") == 1
	},
)

# the zones chart says which zones classified its split on the row under
# the key, every time it draws with zones read: split by heart-rate zone,
# its key naming each class's zones, or on a Narrow view the classes
# alone; with zones set and no session in the twelve weeks split by heart
# rate, that there was no heart rate and the split is power and pace, its
# key naming the classes alone; or with none set that the split is power
# and pace; and no row reads zone hours, which count sessions the bar
# leaves out
expect List.all(
	List.keep_if(GateWeeks.weeks_models(6), |e| List.any(e.model.weeks.zones, |w| Zones.split_s(w) > 0)),
	|e| {
		texts = List.map(Zones.scene(e.model, GateKit.measure), |p| p.item.text)
		shows = |prefix| List.any(texts, |t| Str.starts_with(t, prefix))
		!(shows("hr zones"))
			and (
				match e.model.weeks.hr_zones {
					Set(_) if Zones.no_hr_split(e.model.weeks.basis) => shows("no heart rate in these 12 weeks - ") and List.contains(texts, "easy") and !(List.any(texts, |t| Str.contains(t, "zones 1-2"))) and !(shows("split by heart-rate zone"))
					Set(_) => shows("split by heart-rate zone") and (List.contains(texts, "easy, zones 1-2") or (Theme.narrow(e.model.win.w) and List.contains(texts, "easy")))
					NotSet => shows("no heart-rate zones set - ") and List.contains(texts, "easy")
					Unread => !(shows("split by heart-rate zone")) and !(shows("no heart-rate zones set")) and List.contains(texts, "easy")
				}
			)
	},
)

# the headline names an estimated easy/moderate boundary exactly when heart
# rate classified the split under zones built from one untested number, in
# full or, where the plot's room asks, in one clause naming the sports, the
# words wrapped whole into its lines, and a fixture draws it
expect {
	headed = List.keep_if(GateWeeks.weeks_models(6), |e| Zones.charted(e.model) and !(Str.is_empty(Zones.headline(e.model.weeks.zones))))
	est = |e| Zones.estimate_text(Zones.shown_zones(e.model))
	said = |e| Str.join_with((Zones.layout(e.model, GateKit.measure)).head, " ")
	names = |e| Str.contains(said(e), "The easy/moderate boundary is estimated for running and swimming: their zones come from an age formula, not a test.") or Str.contains(said(e), "The easy/moderate boundary is estimated for running and swimming.")
	List.any(headed, |e| est(e) != "") and List.all(headed, |e| names(e) == (est(e) != ""))
}

# a split is called heart-rate free only with some split and none of it by
# heart rate, and a fixture with zones set draws one
# the plot keeps plot_least of height under every headline it is drawn
# with, the headline falling back to a shorter form, down to its shortest,
# while a longer one would squeeze it
expect List.all(
	List.keep_if(GateWeeks.weeks_models(6), |e| Zones.charted(e.model)),
	|e| {
		lay = Zones.layout(e.model, GateKit.measure)
		lay.bot - lay.top >= Zones.plot_least or Str.join_with(lay.head, " ") == (List.last(Zones.headlines(e.model)) ?? "")
	},
)

expect Zones.no_hr_split({ ..Db.no_basis, power_pace: 3 }) and !(Zones.no_hr_split({ ..Db.no_basis, hr: 1, power_pace: 3 })) and !(Zones.no_hr_split(Db.no_basis))
expect List.any(
	GateWeeks.weeks_models(6),
	|e| Zones.no_hr_split(e.model.weeks.basis)
		and List.any(e.model.weeks.zones, |w| Zones.split_s(w) > 0)
		and (
			match e.model.weeks.hr_zones {
				Set(_) => Bool.True
				_ => Bool.False
			}
		),
)

# The load mode reads every week it names the same way under its bar, its
# date and then its figure, except that a week before the athlete's
# history that held no session has its date alone, nothing having been
# measured; and puts "so far" over the running week alone, where its chip
# and its slot have room: over its chip on a gain, and over the bar's top
# at the line on a loss. The zones mode reads every week it names on three
# rows, each named once in the gutter: its date, its hours and its easy
# share, each centred under its bar; the running week's hours carry "so
# far", or, where its slot has no room for them, the words stand over its
# bar, and no other week says so. A view wider than Narrow names every
# week; a Narrow one names the weeks Chart.roomy_right keeps.
expect List.all(
	List.keep_if(GateWeeks.weeks_models(6), |e| List.any(e.model.weeks.zones, |w| Zones.split_s(w) > 0)),
	|e| {
		lay = Zones.layout(e.model, GateKit.measure)
		placed = Zones.scene(e.model, GateKit.measure)
		bs = Zones.labelled(e.model, GateKit.measure, lay)
		centred = |p, cx| (p.box.x + p.box.w / 2.0 - cx).abs() < 0.5
		on = |p, y| (p.box.y - y).abs() < 0.01
		one = |y, t, cx| List.count_if(placed, |p| on(p, y) and centred(p, cx) and p.item.text == t) == 1
		named = List.all(List.map2(Zones.row_names, [lay.week_y, lay.hours_y, lay.easy_y], |n, y| { n, y }), |r| List.count_if(placed, |p| p.item.text == r.n and on(p, r.y)) == 1)
		so_far = List.keep_if(placed, |p| Str.contains(p.item.text, "so far") and p.item.size == Zones.row_size and p.box.y <= lay.hours_y + 0.01)
		running = List.keep_if(bs, |b| Weeks.partial(b.w.days))
		every = Theme.narrow(e.model.win.w) or List.len(bs) == List.len(Zones.bars(e.model, GateKit.measure))
		named
			and List.all(bs, |b| one(lay.week_y, Weeks.week_label(b.w.wk), b.cx) and List.count_if(placed, |p| on(p, lay.hours_y) and centred(p, b.cx) and Str.starts_with(p.item.text, Weeks.tenths_of_hour(Weeks.week_secs(b.w)))) == 1 and one(lay.easy_y, Zones.easy_text(b.w), b.cx))
			and every
			and List.len(so_far) == List.len(running)
			and List.all(so_far, |p| List.any(running, |b| centred(p, b.cx)))
	},
)
expect List.all(
	List.keep_if(GateWeeks.weeks_models(7), |e| !(List.is_empty(e.model.weeks.ramp))),
	|e| {
		named = Ramp.named_cxs(e.model, GateKit.measure)
		chips = List.map(Ramp.chipped(e.model, GateKit.measure), |c| c.cx)
		placed0 = List.keep_if(Ramp.scene(e.model, GateKit.measure), |p| p.item.text != Ramp.week_row and p.item.text != Ramp.load_row)
		cols0 = List.map(List.keep_if(Ramp.bars_in(e.model, GateKit.measure), |b| List.contains(named, b.cx)), |b| { cx: b.cx, date: Weeks.week_label(b.w.wk), under: if (Ramp.down(b)) b.box.y else (Ramp.chip_box(b, GateKit.measure)).y, running: b.drawn and b.running and List.contains(chips, b.cx) and Ramp.so_far_room(e.model, GateKit.measure), figure: Weeks.load_text(b.w) != "" })
		ok = GateWeeks.week_rows(placed0, cols0, e.model.win.h) and List.any(named, |x| Ok(x) == (List.last(Ramp.bars_in(e.model, GateKit.measure))).map_ok(|b| b.cx))
		ok
	},
)

# wherever the load chart draws, one zero line crosses it and no week's
# value touches it, and in both faces the line reads its 0 centred where
# it crosses, its one name, "holds fitness", just over the 0 or, where the
# scale's top crowds it, just under, both whole in the gutter inside the
# card's padding and clear of every bar
expect List.all(
	List.keep_if(GateWeeks.weeks_models(7), |e| !(List.is_empty(e.model.weeks.ramp))),
	|e| {
		line = Ramp.line_box(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model)))
		ly = line.y + 1.0
		ks = List.map(Ramp.marks(e.model, GateKit.measure), |m| m.key)
		in_gutter = |p| p.box.x >= (Ramp.card_room(e.model.win)).x and p.box.x + p.box.w <= Weeks.load_left - 2.0 and List.all(Ramp.drawn_bars(e.model, GateKit.measure), |b| !(Labels.intersects(p.box, b.box)))
		named = |measure| {
			placed = Ramp.scene(e.model, measure)
			names = List.keep_if(placed, |p| p.item.text == Ramp.line_label)
			zeros = List.keep_if(placed, |p| p.item.text == "0" and p.box.x + p.box.w <= Weeks.load_left)
			List.len(names) == 1
				and List.len(zeros) == 1
				and List.all(zeros, |v| in_gutter(v) and (v.box.y + v.box.h / 2.0 - ly).abs() < 1.0)
				and List.all(names, |n| in_gutter(n) and List.all(zeros, |v| (n.box.y + n.box.h <= v.box.y and n.box.y + n.box.h >= v.box.y - 6.0) or (n.box.y >= v.box.y + v.box.h and n.box.y <= v.box.y + v.box.h + 6.0)))
		}
		List.count_if(ks, |k| k == "the holds-fitness line") == 1
			and List.all(Ramp.drawn_bars(e.model, GateKit.measure), |b| !(Labels.intersects(Ramp.chip_box(b, GateKit.measure), line)))
			and named(GateKit.measure)
			and named(GateKit.builtin_measure)
	},
)

# wherever the load chart draws on a window wide enough for the second
# reading (Weeks.tight), that tile's change and the newest week's value
# read one number: the value's text in the ink at the value size, bare at
# its bar's end, and the bar tinted in the colour the tile writes the
# change in
expect List.all(
	List.keep_if(GateWeeks.weeks_models(7), |e| !(List.is_empty(e.model.weeks.ramp)) and Ramp.charted(e.model) and !(Weeks.tight(e.model.win.w))),
	|e| {
		placed = Ramp.scene(e.model, GateKit.measure)
		last = Ramp.newest(e.model)
		second = match List.get(Ramp.tiles(e.model, GateKit.measure), 1) {
			Ok(t) => [t.box]
			Err(_) => []
		}
		card = List.keep_if(placed, |p| p.item.size == Weeks.tile_value and List.any(second, |b| Labels.inside(p.box, b)))
		newest_bar = List.keep_if(List.take_last(Ramp.drawn_bars(e.model, GateKit.measure), 1), |b| b.w.wk == last.wk)
		values = List.keep_if(placed, |p| p.item.size == Theme.value_size and List.any(newest_bar, |b| (p.box.x + p.box.w / 2.0 - b.cx).abs() < 0.5))
		tints = List.map(newest_bar, |b| Ramp.verdict(b.w))
		List.len(card) == 1
			and List.len(values) == List.len(newest_bar)
			and List.all(card, |c| List.all(values, |k| k.item.text == c.item.text and k.item.color == Theme.ink) and c.item.text == Ramp.change_text(last) and (List.is_empty(newest_bar) or tints == [c.item.color]))
	},
)

# at the edges the weeks before history draw no bar, no chip and no load,
# their dates alone under the slots that name a week, the first week of
# history stands as its whole CTL, and the running week, down so far, is an
# outline under the line; with gains alone the line sits at the plot's
# foot and with losses alone at its head, the scale's far end labelled in
# the gutter where a view wider than Narrow has room for it
expect {
	# on windows that show all twelve weeks (Weeks.ramp_shown); a narrower
	# one shows the last six, held by the six-weeks gate
	pick = |tag| List.keep_if(GateWeeks.weeks_models(7), |e| Str.contains(e.name, tag) and List.len(Weeks.ramp_shown(e.model)) == List.len(e.model.weeks.ramp))
	# the plot's gutter reads the line's name, its 0 and the scale's ticks
	# alone, the far end among them
	ends_read = |e, far| {
		texts = List.map(List.keep_if(Ramp.scene(e.model, GateKit.measure), |p| p.box.x + p.box.w <= Weeks.load_left and p.box.y >= (Ramp.plot(e.model, GateKit.measure)).top - 12.0), |p| p.item.text)
		ticks = List.map(Ramp.ticks(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model))), |t| t.label)
		(List.contains(texts, far(Ramp.scale_of(Weeks.ramp_shown(e.model)))) or Theme.narrow(e.model.win.w)) and List.contains(texts, "0") and List.contains(texts, Ramp.line_label)
			and List.all(texts, |t| t == "0" or t == Ramp.line_label or t == Ramp.week_row or t == Ramp.load_row or List.contains(ticks, t))
	}
	List.len(pick("at its edges")) > 0
		and List.all(
			pick("at its edges"),
			|e| {
				ks = List.map(Ramp.marks(e.model, GateKit.measure), |m| m.key)
				placed = Ramp.scene(e.model, GateKit.measure)
				bs = Ramp.bars_in(e.model, GateKit.measure)
				ly = Ramp.line_y(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model)))
				pre = List.take_first(bs, 2)
				List.all(pre, |b| !(b.drawn) and !(List.contains(ks, "the ${b.w.wk} bar")) and !(List.contains(ks, "the ${b.w.wk} change")))
					and List.all(pre, |b| List.count_if(placed, |p| (p.box.x + p.box.w / 2.0 - b.cx).abs() < 0.5) == (if (List.contains(Ramp.named_cxs(e.model, GateKit.measure), b.cx)) 1 else 0))
					and List.any(bs, |b| b.w.wk == "2026-09-07" and b.drawn and (ly - b.box.y - Ramp.unit(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model))) * 11.3).abs() < 0.01)
					and List.all(List.take_last(bs, 1), |b| b.drawn and b.running and Ramp.down(b) and ((b.box.y - ly).abs() < 0.01 or (b.box.y + 1.5 - ly).abs() < 0.01))
			},
		)
		and List.len(pick("gains alone")) > 0
		and List.all(pick("gains alone"), |e| (Ramp.line_y(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model))) - (Weeks.bars_bot(e.model.win.h) - Ramp.chip_room)).abs() < 0.01 and ends_read(e, |s| "+${I64.to_str(s.hi)} fitness"))
		and List.len(pick("losses alone")) > 0
		and List.all(pick("losses alone"), |e| (Ramp.line_y(Ramp.plot(e.model, GateKit.measure), Ramp.scale_of(Weeks.ramp_shown(e.model))) - ((Ramp.plot(e.model, GateKit.measure)).top + Ramp.chip_room)).abs() < 0.01 and ends_read(e, |s| I64.to_str(s.lo)))
}

# twelve weeks whose sessions carry an average heart rate and no
# heart-rate stream, with zones set, say once activities are scored that no
# split can be made of them, and claim no session with heart rate would
# fill the chart; with no zones set, sessions the view left unsplit, stream
# or not, read the no-zones line and never the average-only one
expect {
	shown = List.keep_if(GateWeeks.weeks_models(6), |e| e.model.weeks.basis.avg_only > 0 and !(Chrome.first_run(e.model)) and !(Chrome.unscored(e.model)))
	set = List.keep_if(
		shown,
		|e|
			match e.model.weeks.hr_zones {
				Set(_) => Bool.True
				_ => Bool.False
			},
	)
	unset = List.keep_if(
		shown,
		|e|
			match e.model.weeks.hr_zones {
				NotSet => Bool.True
				_ => Bool.False
			},
	)
	# the view's words in reading order, so a line a narrow window wraps
	# reads whole
	words = |e| Str.join_with(List.map(Zones.scene(e.model, GateKit.measure), |p| p.item.text), " ")
	!(List.is_empty(set))
		and !(List.is_empty(unset))
		and List.all(set, |e| Str.contains(words(e), Zones.avg_only_text) and !(Str.contains(words(e), "with heart rate, power or pace fills it")))
		and List.all(unset, |e| !(Str.contains(words(e), Zones.avg_only_text)) and Str.contains(words(e), "no heart-rate zones set"))
}

# Beside the coach panel, where not every week can carry its labels, a
# week's change is labelled on the bars whose date and load are, so no value
# reads as a neighbour's, the last two weeks always among them; and both
# readings' tiles stand, two in a row
expect {
	m0 = { ..GateKit.empty_model({ w: 632.0, h: 600.0 }), view: 7 }
	m = { ..m0, weeks: { ..m0.weeks, ramp: Ramp.real_weeks } }
	named = Ramp.named_cxs(m, GateKit.measure)
	chips = List.map(Ramp.chipped(m, GateKit.measure), |b| b.cx)
	drawn = List.map(List.keep_if(Ramp.drawn_bars(m, GateKit.measure), |b| List.contains(named, b.cx)), |b| b.cx)
	last_two = List.map(List.take_last(Ramp.bars_in(m, GateKit.measure), 2), |b| b.cx)
	List.len(named) < List.len(Ramp.real_weeks) and chips == drawn and List.len(Ramp.readings(m)) == 2
		and List.all(last_two, |cx| List.contains(named, cx))
}

# where twelve weeks cannot each keep a date, the chart shows the last six,
# every one with its date, value and load, and says so; a wide window keeps
# all twelve and says nothing
expect {
	narrow = { ..GateKit.empty_model({ w: 632.0, h: 600.0 }), view: 7 }
	m = { ..narrow, weeks: { ..narrow.weeks, ramp: Ramp.real_weeks } }
	wide = { ..m, win: { w: 1280.0, h: 800.0 } }
	said = |x| List.any(Ramp.owned(x, GateKit.measure), |o| Str.contains(o.key, Weeks.few_caption))
	List.len(Weeks.ramp_shown(m)) == Weeks.few_weeks
		and List.len(Ramp.named_cxs(m, GateKit.measure)) == Weeks.few_weeks
		and said(m)
		and List.len(Weeks.ramp_shown(wide)) == List.len(Ramp.real_weeks) and !(said(wide))
}

# The note row in the coach's words: what split the weeks, then what gold
# and the marks mean while a week wears them, then what the hours row counts
# that the split leaves out; and a zones tab with nothing to chart fills
# its card to the foot, its line at the top
expect {
	base = { wk: "2026-11-02", days: 7, z1: 0, z2: 9000, z3: 0, z4: 0, z5: 0, easy: 9000, moderate: 0, hard: 0, sessions: 2, easy_sessions: 2, secs: 11600, no_hr_s: 0, unjudged_s: 0, lift_s: 2600 }
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 6 }
	zones = Set({ z2_max: 147.0, z3_max: 158.0, overrides: [], estimate: ZoneSource.none })
	lifted = { ..m0, weeks: { ..m0.weeks, zones: [base], hr_zones: zones } }
	mixed = { ..m0, weeks: { ..m0.weeks, zones: [base, { ..base, wk: "2026-11-09", easy: 6000, hard: 3000, lift_s: 0, unjudged_s: 3600 }], hr_zones: zones } }
	empty = { ..m0, weeks: { ..m0.weeks, zones: [{ ..base, easy: 0, z2: 0, secs: 3600, lift_s: 0, unjudged_s: 3600 }], hr_zones: zones } }
	Zones.shown_note(lifted, GateKit.measure) == "split by heart-rate zone; the hours row also counts strength and mobility, which the split leaves out"
		and Zones.shown_note(mixed, GateKit.measure) == "split by heart-rate zone; gold: under 80% easy; ? = not known, * = partly known; the hours row also counts strength and mobility, which the split leaves out"
		and (Zones.empty_card(empty, GateKit.measure)).h == 800.0 - Theme.card_floor - Theme.body_top
}

# a week whose sessions scored no load says on the note row what gives them
# one, and a history with every week scored says nothing
expect {
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 7 }
	lift = { wk: "2026-12-07", days: 3, tss: 0, ctl10: 11, ramp10: -1, ctl_start: 1.2, sessions: 1, est: 0, four: Unjudged }
	m = { ..m0, weeks: { ..m0.weeks, ramp: [lift] } }
	(Ramp.unscored_note(m) == "unscored weeks: rate how hard their sessions felt on Strava, or tell the coach" or Ramp.unscored_note(m) == "unscored weeks: rate how hard their sessions felt on Strava, or in a terminal: stride rate <id> <1-10>")
		and Str.starts_with(Ramp.note_text(m, GateKit.measure), "unscored weeks")
		and Ramp.unscored_note({ ..m, weeks: { ..m.weeks, ramp: [{ ..lift, tss: 40 }] } }) == ""
}

# The load view's notes wrap between words, never cut with three dots, at
# every size, each note starting a line of its own, the no-load note
# first: two lines hold every note whole, or the notes that fit and a
# count of the rest; a third line stands only for that count, and every
# note is either drawn whole or counted.
expect List.all(
	GateKit.sizes,
	|sz| {
		m0 = { ..GateKit.empty_model(sz), view: 7, seed: GateKit.young_seed }
		lift = { wk: "2026-12-07", days: 3, tss: 0, ctl10: 11, ramp10: -1, ctl_start: 1.2, sessions: 1, est: 0, four: Unjudged }
		m = { ..m0, weeks: { ..m0.weeks, ramp: List.append(Ramp.real_weeks, lift) } }
		lines = Ramp.note_lines(m, GateKit.measure)
		all = Str.join_with(lines, " ")
		counted = Str.contains(all, " more note")
		bare = |t| Str.join_with(Str.split_on(t, " "), "")
		parts = Ramp.note_parts(m, GateKit.measure)
		n = List.len(parts)
		# the notes as told: every one, or the first k of them whole, the
		# no-load note in either form, and the count of the rest
		told = |ps, k| bare(all) == bare(Str.join_with(List.concat(List.take_first(ps, k), if (k < n) [Chrome.more_notes(n - k)] else []), ""))
		short = List.prepend(List.drop_first(parts, 1), Ramp.unscored_short)
		whole = List.any(List.map_with_index(parts, |_p, i| i + 1), |k| told(parts, k) or told(short, k))
		List.len(lines) >= 1 and List.len(lines) <= (if (counted) 3 else 2)
			and !(List.any(lines, |l| Str.ends_with(l, "...") or Str.ends_with(l, "…")))
			and whole
			and Str.starts_with(all, "unscored weeks")
	},
)

# Every form the lead falls back to keeps the step that settles the hours
# not known, beside the coach panel as at full width; and the empty card that
# says them draws in the lead's face
expect {
	base = { wk: "2026-11-02", days: 7, z1: 0, z2: 9000, z3: 0, z4: 0, z5: 0, easy: 9000, moderate: 0, hard: 0, sessions: 2, easy_sessions: 2, secs: 9000, no_hr_s: 0, unjudged_s: 0, lift_s: 0 }
	m0 = { ..GateKit.empty_model({ w: 632.0, h: 600.0 }), view: 6 }
	weeks = [base, { ..base, wk: "2026-11-09" }, { ..base, wk: "2026-11-16", unjudged_s: 3600, secs: 12600 }]
	m = { ..m0, coach: { ..m0.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } }, weeks: { ..m0.weeks, zones: weeks, basis: { ..Db.no_basis, unjudged: 1, unjudged_sports: ["Rowing"] } } }
	empty = { ..m0, weeks: { ..m0.weeks, zones: [{ ..base, easy: 0, z2: 0, unjudged_s: 3600, secs: 3600 }] } }
	List.all(Zones.headlines(m), |h| Str.contains(h, "Tell the coach one recent rowing race or best time"))
		and (Zones.empty_face(empty)).face == Prose
		and (Zones.empty_face(m0)).face == Data
}

# the load plot's top stands one row gap under the key with no note, and
# under the note's last line with one, so the top gridline sits a row gap
# and a chip's room under the last line over it
expect {
	m0 = { ..GateKit.empty_model({ w: 1280.0, h: 800.0 }), view: 7 }
	bare = { ..m0, weeks: { ..m0.weeks, ramp: Ramp.real_weeks } }
	top = |m| (Ramp.plot(m, GateKit.measure)).top
	lines = |m| List.len(Ramp.note_lines(m, GateKit.measure))
	(Ramp.note_joined(bare, GateKit.measure) != "" or (top(bare) - (Weeks.key_y + Ramp.key_h + Theme.row_gap)).abs() < 0.01)
		and (lines(bare) == 0 or top(bare) >= Weeks.note_y + U64.to_f32(lines(bare) - 1) * Ramp.note_pitch + 10.0 + Theme.row_gap - 0.01)
		and List.all(GateWeeks.weeks_models(7), |e| lines(e.model) == 0 or top(e.model) >= Weeks.note_y + U64.to_f32(lines(e.model) - 1) * Ramp.note_pitch + 10.0 + Theme.row_gap - 0.01)
}
