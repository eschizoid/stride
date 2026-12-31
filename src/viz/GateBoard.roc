import rr.Text
import core.Load
import Board
import Chart
import Chrome
import Db
import GateKit
import Labels
import Marks
import Scene
import StateCoach
import Segmented
import Theme
import Ui

GateBoard :: [].{
	# The form board's gate, its day card's among them: its fixtures here,
	# its expects below the block, on the athletes, faces, sizes and judges
	# of GateKit.

	# each family a fixture athlete trains, fittest first as the engine lists
	# them, with a fitness and a fatigue of three digits so every reading is
	# as wide as one gets: the first trained on the as-of day and each later
	# one 20 days before the one ahead of it, so a 30-day board names fewer
	# families than a 90-day one, and a family past the 90 days is named by
	# none
	fam_fit_of : GateKit.Athlete -> List(Db.FamFit)
	fam_fit_of = |a| {
		n = List.len(GateKit.series_days)
		List.map_with_index(a.sports, |s, i| { fam: s.sport, fit: 148.24 - 6.5 * U64.to_f64(i), fat: 120.37 - 5.5 * U64.to_f64(i), last: if (20 * i < n) (List.get(GateKit.series_days, n - 1 - 20 * i)) ?? "" else "2026-05-01" })
	}

	# a prepared copy the gate stands in for: the string and size it was
	# prepared from, which is all the scene measures
	txt : Str, F32 -> Ui.Txt
	txt = |s, size| { p: Text.Prepared.stub, s, size }

	# ── the form board's fixtures ───────────────────────────────────────────

	# the projection a board continues into, walked by the engine's step
	# from the series' last point over a weekly pattern holding every load
	# source - a target, a day of recent training, an estimate, a day
	# nothing could estimate, a rest session and a heavy day - so the dashed
	# lines rise and fall, the hollow bars run to the rug's top, and the key
	# names all five sources at its longest. The short walk is a week, the
	# plan ending on its last day, under every range's cap. The long walk
	# is 120 days, on to an event past the plan, whose last session is its
	# eighteenth day: past the 30d and 60d caps, short of the 90d one.
	proj_days : List(Str)
	proj_days = List.map(GateKit.seq(7), |d| "2026-11-${GateKit.two(d + 12)}")

	long_proj_days : List(Str)
	long_proj_days = List.join([
		List.map(GateKit.seq(18), |d| "2026-11-${GateKit.two(d + 12)}"),
		List.map(GateKit.seq(31), |d| "2026-12-${GateKit.two(d)}"),
		List.map(GateKit.seq(31), |d| "2027-01-${GateKit.two(d)}"),
		List.map(GateKit.seq(28), |d| "2027-02-${GateKit.two(d)}"),
		List.map(GateKit.seq(12), |d| "2027-03-${GateKit.two(d)}"),
	])

	# the long walk's plan ends on its eighteenth day
	long_plan_end : Str
	long_plan_end = "2026-11-30"

	# the day the long projection's event falls on: inside the walk, past
	# the plan's last session
	long_event_at : U64
	long_event_at = 100

	# the forecast checks the boards carry: one measured over every week,
	# one with too little history to check
	board_check : Db.ProjCheck
	board_check = Check({ known: Bool.True, weeks: 8, through: "2026-11-08", days_out: Load.check_line_days, mae: 2.14, unchanged: 2.08 })

	short_check : Db.ProjCheck
	short_check = Check({ known: Bool.False, weeks: 8, through: "", days_out: Load.check_line_days, mae: 0.0, unchanged: 0.0 })

	board_proj : U64, List(Db.Point), List(Str) -> List(Db.ProjDay)
	board_proj = |k, data, days| {
		scale = 0.6 + 0.15 * U64.to_f32(k % 7)
		plan = [70.0, 55.0, 40.0, 95.0, 0.0, 0.0, 210.0]
		day_sources = ["target", "habit", "estimate", "target", "none", "rest", "target"]
		last = (List.last(data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }
		walk = List.fold(
			List.map_with_index(days, |d, i| { d, i }),
			{ ctl: last.ctl, atl: last.atl, out: [] },
			|acc, e| {
				t = ((List.get(plan, e.i % 7)) ?? 0.0) * scale
				s = Load.step({ ctl_prev: F32.to_f64(acc.ctl), atl_prev: F32.to_f64(acc.atl), tss: F32.to_f64(t) })
				ctl = F64.to_f32_wrap(s.ctl)
				atl = F64.to_f32_wrap(s.atl)
				{ ctl, atl, out: List.append(acc.out, { day: e.d, ctl, atl, tsb: ctl - atl, tss: t, known: e.i % 7 != 4, source: (List.get(day_sources, e.i % 7)) ?? "target" }) }
			},
		)
		walk.out
	}

	# One board per athlete, range and event state. `ev` picks the event
	# tile's story: 0 an event inside the long walk but past the plan's last
	# session, which no range draws, whose date the tile reads; 1 an event
	# today marked on the plot, a recent ridden event, an event record the
	# database could not read and no plan ahead; 2 an event on the short
	# plan's last day, marked there. The board holds the walk through the
	# plan's last session, as the window does (Board.plan_span).
	# The event name is fitted in `face`, as the window fits it in the face
	# it draws with. Each measured day carries the athlete's session note,
	# so a day card opened on it is as tall as its note makes it.
	board_model : Ui.Model, GateKit.Athlete, U64, U64, U64 -> Ui.Model
	board_model = |base, a, k, range, ev| board_model_in(GateKit.prose_font, base, a, k, range, ev)

	board_model_in : Text.Font, Ui.Model, GateKit.Athlete, U64, U64, U64 -> Ui.Model
	board_model_in = |face, base, a, k, range, ev| {
		data = GateKit.board_series(k)
		walk = if (ev == 1) [] else if (ev == 0) board_proj(k, data, long_proj_days) else board_proj(k, data, proj_days)
		plan_end = if (ev == 0) long_plan_end else if (ev == 2) "2026-11-19" else ""
		proj = Board.plan_span(walk, plan_end)
		event = "${(List.first(GateKit.athlete_heads(a))) ?? "Ride"} championship, the long course with every hill"
		name = Board.ev_name(face, event)
		p = Text.Prepared.stub
		projection = { ok: Bool.True, ctl: 54.2, tsb: -9.8, considered: 20, projected: 14, days: proj, unpriced: [], check: NoCheck }
		long_day = (List.get(long_proj_days, long_event_at - 1)) ?? ""
		to_event = { ok: Bool.True, ctl: 61.4, tsb: 3.6, considered: 60, projected: 40, days: List.take_first(walk, long_event_at), unpriced: [], check: NoCheck }
		{
			..base,
			view: 0,
			range,
			data,
			days: GateKit.series_days,
			day_notes: GateKit.day_notes_of(a),
			board: {
				..base.board,
				kpis: List.map([0.U8, 1, 2], |sel| { v: p, cap: p, sel }),
				ev_tile_name: List.map(name.lines, |l| txt(l, name.size)),
				ev_tile_sub: txt(if (ev == 0) Board.ev_when(100, long_day) else if (ev == 2) Board.ev_when(7, "2026-11-19") else Board.ev_when(0, "2026-11-12"), 11.0),
				ev_short: Board.ev_short_of(if (ev == 0) long_day else if (ev == 2) "2026-11-19" else "2026-11-12", event, if (ev == 0) 100 else if (ev == 2) 7 else 0, event, 3),
				ev_tile_proj: if (ev == 0) List.map(Board.tile_lines(long_day, "2027-03-12", projection, to_event), |l| txt(l, 10.0)) else if (ev == 2) List.map(Board.tile_lines("2026-11-19", "2026-11-19", projection, projection), |l| txt(l, 10.0)) else [],
				proj: proj,
				proj_keys: List.map([30.U64, 60, 90], |r| { r, t: txt(Board.key_text(plan_end, Board.drawn(proj, r)), 11.0) }),
				proj_check: if (ev == 1) [] else List.map(Board.check_key_text(if (ev == 0) board_check else short_check), |l| txt(l, 11.0)),
				ridden_found: ev == 1,
				ridden_note: txt(Board.ev_line(face, event, " done, 3d ago", 10.0), 10.0),
				ev_label: txt(event, 13.0),
				ev_found: Bool.True,
				ev_idx: if (ev == 2) List.len(GateKit.series_days) + List.len(proj) - 1 else if (ev == 0) List.len(GateKit.series_days) + long_event_at - 1 else List.len(GateKit.series_days) - 1,
				ev_warn: txt(Db.event_unreadable_text, 13.0),
				ev_warn_found: ev == 1,
				stale_found: Bool.True,
				fam_fit: fam_fit_of(a),
			},
		}
	}

	board_models : List({ name : Str, model : Ui.Model })
	board_models = board_models_in(GateKit.prose_font)

	# every board fixture, its event names fitted in `face`
	# the boards in the built-in face, the gate measuring them as they lay out
	board_models_builtin : {} -> List({ name : Str, model : Ui.Model })
	board_models_builtin = |{}| List.map(board_models_in(GateKit.builtin_font), |f| { ..f, model: GateKit.builtin_model(f.model) })

	board_models_in : Text.Font -> List({ name : Str, model : Ui.Model })
	board_models_in = |face| {
		per_athlete = List.join(
			List.map_with_index(
				GateKit.athletes,
				|a, k| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = GateKit.athlete_model(a, sz)
							List.concat(
								List.join(List.map([30.U64, 60, 90], |r| List.map([0.U64, 1, 2], |ev| { name: "${a.name} form ${U64.to_str(r)}d event=${U64.to_str(ev)} at ${GateKit.size_name(sz)}", model: board_model_in(face, base, a, k, r, ev) }))),
								List.map([30.U64, 90], |r| { name: "${a.name} form ${U64.to_str(r)}d event=2 with filled sessions at ${GateKit.size_name(sz)}", model: { ..board_model_in(face, base, a, k, r, 2), filled: GateKit.filled_of(a) } }),
							)
						},
					),
				),
			),
		)
		# the three boards with no plot: an error loading the series, an
		# empty database, and a series one day long
		bare = List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					base = GateKit.empty_model(sz)
					[
						{ name: "form with a load error at ${GateKit.size_name(sz)}", model: { ..base, view: 0, has_error: Bool.True, status: txt(Db.load_error_text, 16.0) } },
						{ name: "form with no data at ${GateKit.size_name(sz)}", model: { ..base, view: 0 } },
						{ name: "form with one day at ${GateKit.size_name(sz)}", model: { ..base, view: 0, data: [{ ctl: 1.0, atl: 7.0, tsb: -6.0, tss: 50.0 }], days: ["2026-11-26"] } },
					]
				},
			),
		)
		List.concat(per_athlete, bare)
	}

	# a note the board writes but leaves out: dropped whole into the band's
	# count, the count's line standing for it, or gone with the chart on a
	# window too short for the plot
	dropped_note : Ui.Model, Board.KeyNote -> Bool
	dropped_note = |m, note| {
		b = Board.notes_band(m)
		written = !(List.is_empty(Board.key_lines(m, note)))
		written and (Board.plot_gone(m) or (List.is_empty(Board.lines_in(b, note)) and b.dropped > 0))
	}

	# the day card the cursor opens over every day a plotted board with a
	# key draws: each measured day counted back from the latest, and each
	# projected day counted on past it. Its lines clear one another and stay
	# inside the card, and the card stays inside the plot and clear of the
	# key along the plot's top and of the forecast check's line under it. A
	# measured day's header is the day and its note is on the card; a
	# projected day's header says projected and no line says what was done.
	card_failures : List({ name : Str, model : Ui.Model }), Scene.Measure -> List(Str)
	card_failures = |boards, face_measure|
		List.join(
			List.map(
				List.keep_if(boards, |f| Board.plot_drawn(f.model) and !(List.is_empty(f.model.board.proj_keys))),
				|f| {
					g = Board.geom(f.model)
					plot = Board.plot_box(g)
					key_heads = List.concat(List.keep_oks(f.model.board.proj_keys, |k| if (k.r == f.model.range) Ok(Board.key_said(Chrome.answers(f.model), k.t.s)) else Err(Other)), List.map(f.model.board.proj_check, |t| t.s))
					key = List.keep_if(Board.owned(f.model, face_measure), |o| List.any(key_heads, |h| GateKit.opens(o.key, h)))
					cursors = List.concat(
						List.map_with_index(List.repeat({}, g.meas), |_u, b| { back: U64.to_i64_wrap(b), ahead: 0, at: "day -${U64.to_str(b)}" }),
						List.map_with_index(List.repeat({}, List.len(Board.shown_proj(f.model))), |_u, k| { back: 0, ahead: k + 1, at: "day +${U64.to_str(k + 1)}" }),
					)
					if List.is_empty(key) and !(dropped_note(f.model, Key)) {
						["${f.name}: the board placed no projection key"]
					} else {
						List.join(
							List.map(
								cursors,
								|c| {
									mk = { ..f.model, cursor: c.back, cursor_ahead: c.ahead }
									at = "${f.name} ${c.at}"
									match Board.hovered(mk, g) {
										Err(_) => ["${at}: no day under the cursor"]
										Ok(i) => {
											hp = (List.get(g.data, i)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }
											day = (List.get(g.days, i)) ?? ""
											card = Board.tip_card(mk, g, i, hp, face_measure)
											owned = Scene.owned(Labels.place(card.lines, { boxes: [], segs: [] }))
											texts = List.map(owned, |o| o.key)
											b = card.box
											inside = b.x >= plot.x and b.y >= plot.y and b.x + b.w <= plot.x + plot.w and b.y + b.h <= plot.y + plot.h
											note = Db.note_for(mk.day_notes, day)
											says =
												if c.ahead > 0 {
													List.join([
														if (List.contains(texts, "'${day} projected'")) [] else ["the card does not say projected"],
														if (List.any(texts, |t| t == "'rest day'" or t == "'${note}'")) ["the card says what was done on a day still to come"] else [],
													])
												} else {
													List.join([
														if (List.contains(texts, "'${day}'")) [] else ["the card does not name its day"],
														# a note the card cannot hold whole, under its rows on the plot it
														# stands on, is left out
														if (List.is_empty(Board.day_note_lines(g, note)) or List.any(texts, |t| t != "''" and Str.starts_with("'${note}'", Str.drop_suffix(t, "'")))) [] else ["the card does not carry the day's note"],
													])
												}
											List.map(
												List.join([
													Labels.check(owned),
													if (inside) [] else ["the card leaves the plot"],
													if (List.any(key, |o| Labels.intersects(o.box, b))) ["the card covers the key or the forecast check"] else [],
													says,
												]),
												|e| "${at}: ${e}",
											)
										}
									}
								},
							),
						)
					}
				},
			),
		)
}

# the form board's gate: every athlete's board at every range, with an
# event ahead and a projection, with the event-day story, and with an event
# the projection reaches, at every size, and the two boards with no plot,
# in the brand faces and in the built-in face; no text over a chip, a
# tile, a load bar or a planned load bar
expect GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.measure), Board.marks(m)), GateBoard.board_models) == []
expect GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.builtin_measure), Board.marks(m)), GateBoard.board_models_builtin({})) == []

# the forecast check's line is placed on every board with a projection,
# in the brand faces and in the built-in face alike: the measured check
# on the long projection's boards, the line saying there is too little
# history on the short one's, and no line where nothing is projected;
# a band too short for the check drops its note whole into the count
expect {
	shows = |models, measure|
		List.all(
			models,
			|f| {
				owned = Board.owned(f.model, measure)
				# a line a narrow room wraps reads whole across its lines
				drawn = |s| GateKit.writes(owned, s)
				measured = drawn("past forecasts 2 weeks ahead were off by 2.1 fitness on average over the 8 weeks to 11-08; guessing no change was off by 2.1")
				short = drawn("too little history yet to check forecasts 2 weeks ahead")
				if (GateBoard.dropped_note(f.model, Check)) !measured and !short
				else if (Str.contains(f.name, "event=0")) measured and !short
				else if (Str.contains(f.name, "event=2")) short and !measured
				else !measured and !short
			},
		)
	shows(GateBoard.board_models, GateKit.measure) and shows(GateBoard.board_models_builtin({}), GateKit.builtin_measure)
}

# the projection fixtures draw what the gate claims: a board whose event
# ends the short plan carries its week and draws all of it, and a board
# with the long walk holds the plan's eighteen days and draws as many as
# its range's cap allows, ending on the cap's day or the plan's last and
# never past it; each draws hollow bars among its load bars and the
# projection's key on the plot, the key naming only the days its range
# draws. A board with no plan ahead draws no projection, no hollow bar,
# and a key that says so. A band too short for the key drops it whole into
# the count, and a board whose plot gives way is not judged here.
expect List.all(
	List.keep_if(GateBoard.board_models, |f| Str.contains(f.name, "event=") and Board.plot_drawn(f.model)),
	|f| {
		keys = List.map(Board.marks(f.model), |m| m.key)
		texts = List.map(Board.owned(f.model, GateKit.measure), |o| o.key)
		r = f.model.range
		drawn = Board.shown_proj(f.model)
		cap = U64.min(Board.reach_cap(r), 18)
		if Str.contains(f.name, "event=1") {
			List.is_empty(drawn)
				and (List.any(texts, |t| GateKit.opens(t, Board.no_plan_text)) or GateBoard.dropped_note(f.model, Key))
				and !(List.any(keys, |k| Str.starts_with(k, "the planned load bar")))
		} else {
			reach =
				if Str.contains(f.name, "event=2") {
					List.len(f.model.board.proj) == 7 and List.len(drawn) == 7
				} else {
					List.len(f.model.board.proj) == 18 and List.len(drawn) == cap and (List.last(List.map(drawn, |d| d.day)) ?? "") == (List.get(GateBoard.long_proj_days, cap - 1) ?? "?") and Board.geom(f.model).n == r + cap
				}
			reach
				and List.any(keys, |k| Str.starts_with(k, "the planned load bar on 2026-11-1"))
				and (List.any(texts, |t| GateKit.opens(t, Board.proj_key_text(drawn))) or GateBoard.dropped_note(f.model, Key))
		}
	},
)

# The pointer picks the day whose slot it is over: just inside either edge
# of a slot and at its centre, for the first day, the last measured day,
# the first projected day and the last day, at every range.
expect List.all(
	List.keep_if(GateBoard.board_models, |f| Str.contains(f.name, "event=2") and Str.contains(f.name, "at ${GateKit.size_name(GateKit.default_size)}")),
	|f| {
		g = Board.geom(f.model)
		s = Board.slot(g)
		at = |x| Board.hovered({ ..f.model, cursor: -1, cursor_ahead: 0, mouse_in: Bool.True, mouse_x: x }, g)
		picks = |i| {
			x0 = g.left + s * U64.to_f32(i)
			at(x0 + 0.1) == Ok(i) and at(Board.x_at(g, i)) == Ok(i) and at(x0 + s - 0.1) == Ok(i)
		}
		g.n > g.meas and List.all([0, g.meas - 1, g.meas, g.n - 1], picks)
	},
)

# Every bar on the board is one width, a measured day's and a planned
# day's alike, across the boundary between them, and lies whole inside the
# plot, the first and the last included, at every range, event state and
# size; and the boards hold both kinds of bar, the last day's among them.
expect {
	plotted = List.keep_if(GateBoard.board_models, |f| Board.plot_drawn(f.model))
	List.all(
		plotted,
		|f| {
			g = Board.geom(f.model)
			w = Board.bar_w(g)
			List.all(Board.bars(g), |b| (b.box.w - w).abs() < 0.001 and b.box.x >= g.left - 0.001 and b.box.x + b.box.w <= g.left + g.pw + 0.001)
		},
	)
		and List.any(plotted, |f| List.any(Board.bars(Board.geom(f.model)), |b| b.planned))
		and List.any(plotted, |f| List.any(Board.bars(Board.geom(f.model)), |b| !(b.planned)))
		and List.any(
			plotted,
			|f| {
				g = Board.geom(f.model)
				List.any(Board.bars(g), |b| (b.box.x + b.box.w - (g.left + g.pw - (Board.slot(g) - Board.bar_w(g)) / 2.0)).abs() < 0.01)
			},
		)
}
# the drawn forecast takes no more of the plot's width than its range's
# cap in day slots, so on every board drawing one over a series that fills
# its range the latest measured day's slot ends at least four fifths of
# the way across
expect List.all(
	List.keep_if(GateBoard.board_models, |f| Str.contains(f.name, "event=0") or Str.contains(f.name, "event=2")),
	|f| {
		g = Board.geom(f.model)
		cap = Board.reach_cap(f.model.range)
		step = Board.slot(g)
		g.n > g.meas
			and g.n - g.meas <= cap
			and g.left + g.pw - Board.x_at(g, g.meas - 1) <= step * (U64.to_f32(cap) + 0.5) + 0.01
			and Board.x_at(g, g.meas - 1) + step / 2.0 - g.left >= 0.8 * g.pw
	},
)

# a series shorter than its range keeps less of the width: twenty measured
# days on 30d still draw the 7-day cap, so the latest measured day stands
# 19 slots and a half of 27 across, each day at its slot's centre
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 30, 0)
	g = Board.geom({ ..m, data: List.take_last(m.data, 20), days: List.take_last(m.days, 20) })
	share = (Board.x_at(g, g.meas - 1) - g.left) / g.pw
	g.meas == 20 and g.n == 27 and (share - 19.5 / 27.0).abs() < 0.001
}

# a board whose plan exists but whose projection could not be read draws
# no forecast, and its key says the forecast could not be worked out, never
# that no plan lies ahead; at every size, in the brand faces and in the
# built-in face, no text lands on a mark and the day card clears the key;
# a band too short for the key drops it whole into the count
expect {
	a = GateKit.first_athlete
	failed = |face|
		List.map(
			GateKit.sizes,
			|sz| {
				m = GateBoard.board_model_in(face, GateKit.athlete_model(a, sz), a, 0, 30, 2)
				{ name: "form with a failed projection at ${GateKit.size_name(sz)}", model: { ..m, board: { ..m.board, proj: [], proj_check: [], ev_tile_proj: [], proj_keys: List.map([30.U64, 60, 90], |r| { r, t: GateBoard.txt(Board.key_text("2026-11-19", []), 11.0) }) } } }
			},
		)
	says = |boards, measure|
		List.all(
			boards,
			|f| {
				texts = List.map(Board.owned(f.model, measure), |o| o.key)
				List.is_empty(Board.shown_proj(f.model))
					and (List.any(texts, |t| GateKit.opens(t, Board.key_said(Chrome.answers(f.model), Board.no_forecast_text))) or GateBoard.dropped_note(f.model, Key))
					and !(List.any(texts, |t| GateKit.opens(t, Board.no_plan_text)))
			},
		)
	brand = failed(GateKit.prose_font)
	builtin = List.map(failed(GateKit.builtin_font), |f| { ..f, model: GateKit.builtin_model(f.model) })
	says(brand, GateKit.measure)
		and says(builtin, GateKit.builtin_measure)
		and GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.measure), Board.marks(m)), brand) == []
		and GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.builtin_measure), Board.marks(m)), builtin) == []
		and GateBoard.card_failures(brand, GateKit.measure) == []
		and GateBoard.card_failures(builtin, GateKit.builtin_measure) == []
}

# a warning takes the key band's first row, the key its second and the
# forecast check its third, all above the plot; at every size, in the brand
# faces and in the built-in face, no text lands on a mark, and the day card
# over every drawn day stays clear of them; a band too short for the check
# drops it whole into the count, the warning kept
expect {
	a = GateKit.first_athlete
	warn = "event record unreadable - the events table holds a row the window could not read, so no event is marked"
	low = |face|
		List.map(
			GateKit.sizes,
			|sz| {
				m = GateBoard.board_model_in(face, GateKit.athlete_model(a, sz), a, 0, 30, 2)
				{ name: "form with its check on the lowest row at ${GateKit.size_name(sz)}", model: { ..m, board: { ..m.board, ev_warn_found: Bool.True, ev_warn: GateBoard.txt(warn, 13.0), fam_fit: [] } } }
			},
		)
	lowest = |boards, measure|
		List.all(
			boards,
			|f| {
				g = Board.geom(f.model)
				owned = Board.owned(f.model, measure)
				checks = List.keep_if(owned, |o| List.any(f.model.board.proj_check, |t| GateKit.opens(o.key, t.s)))
				warns = List.keep_if(owned, |o| GateKit.opens(o.key, warn))
				if GateBoard.dropped_note(f.model, Check) {
					!(List.is_empty(warns)) and List.is_empty(checks)
				} else {
					Board.key_rows(f.model) >= 3
						and !(List.is_empty(checks))
						and !(List.is_empty(warns))
						and List.all(checks, |o| o.box.y + o.box.h <= g.top + 0.5 and List.all(warns, |w| o.box.y >= w.box.y + Board.key_row * 2.0 - 0.5))
				}
			},
		)
	brand = low(GateKit.prose_font)
	builtin = List.map(low(GateKit.builtin_font), |f| { ..f, model: GateKit.builtin_model(f.model) })
	lowest(brand, GateKit.measure)
		and lowest(builtin, GateKit.builtin_measure)
		and GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.measure), Board.marks(m)), brand) == []
		and GateKit.failures(|m| GateKit.judge(Board.owned(m, GateKit.builtin_measure), Board.marks(m)), builtin) == []
		and GateBoard.card_failures(brand, GateKit.measure) == []
		and GateBoard.card_failures(builtin, GateKit.builtin_measure) == []
}

# an event inside the projection's walk but past the plan's last session
# gets no marker on the plot, and one the drawn days reach does
expect List.all(
	List.keep_if(GateBoard.board_models, |f| Str.contains(f.name, "event=0") or Str.contains(f.name, "event=2")),
	|f| Board.marks_event(f.model, Board.geom(f.model)) == Str.contains(f.name, "event=2"),
)

# a board with a projection plots the range's measured days and then the
# projected ones, its lines ending on the plan's last day at the plot's
# right edge and the line-end values reading that day; a hollow bar marks
# each projected day a planned session carries a load on, from its target
# or an estimate, and none marks a day of recent training, though it
# carries a load, a rest day or a day with no estimate
expect {
	m = GateBoard.board_model(GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), GateKit.first_athlete, 0, 30, 2)
	g = Board.geom(m)
	bs = Board.bars(g)
	planned = List.keep_if(bs, |b| b.planned)
	last = (List.last(m.board.proj)) ?? { day: "", ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0, known: Bool.False, source: "" }
	g.meas == 30
		and g.n == 37
		and List.last(g.days) == Ok("2026-11-19")
		and (Board.x_at(g, g.n - 1) + Board.slot(g) / 2.0 - (g.left + g.pw)).abs() < 0.01
		and Board.end_text(g.data, 0) == Db.fmt_f(last.ctl)
		and List.map(planned, |b| b.day) == List.keep_oks(m.board.proj, |d| if ((d.source == "target" or d.source == "estimate") and d.tss > 0.0) Ok(d.day) else Err(NoBar))
		and List.len(planned) == 4
		and List.any(m.board.proj, |d| d.source == "habit" and d.tss > 0.0)
		and List.all(bs, |b| b.box.x + b.box.w <= g.left + g.pw + 0.01)
		and List.all(List.keep_if(bs, |b| !(b.planned)), |b| !(List.contains(GateBoard.proj_days, b.day)))
}

# the board's arrow cursor counts back from the latest measured day, and
# the pointer reads every day the board draws, the projected end included,
# whose card says it is projected and reads the plan's load
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	at_right = { ..m, mouse_in: Bool.True, mouse_x: g.left + g.pw, mouse_y: g.top + 10.0 }
	card = Board.tip_card(at_right, g, g.n - 1, (List.last(g.data)) ?? { ctl: 0.0, atl: 0.0, tsb: 0.0, tss: 0.0 }, GateKit.measure)
	texts = List.map(Scene.owned(Labels.place(card.lines, { boxes: [], segs: [] })), |o| o.key)
	Board.hovered({ ..m, cursor: 0 }, g) == Ok(29)
		and Board.hovered({ ..m, cursor: 3 }, g) == Ok(26)
		and Board.hovered(at_right, g) == Ok(36)
		and List.contains(texts, "'2026-11-19 projected'")
		and List.contains(texts, "'Planned load'")
}

# a measured day's card reads a zero load as unscored when the day held a
# session, and as rest when it held none
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	day = (List.get(g.days, 5)) ?? ""
	hp = { ctl: 1.3, atl: 7.3, tsb: -6.0, tss: 0.0 }
	texts_of = |notes| List.map(Scene.owned(Labels.place((Board.tip_card({ ..m, day_notes: notes }, g, 5, hp, GateKit.measure)).lines, { boxes: [], segs: [] })), |o| o.key)
	held = texts_of([{ day, note: "Run session 1" }])
	rested = texts_of([])
	day != "" and List.contains(held, "'unscored'") and !(List.contains(held, "'rest'"))
		and List.contains(rested, "'rest'") and !(List.contains(rested, "'unscored'"))
}

# the arrow cursor walks on past the latest measured day into each
# projected day the board draws, and past the last of them turns off; a
# directive's day finds a measured day by days back and a projected one by
# days ahead on the board, and is refused with its reason otherwise: a
# projected day on the table, a day past the projection, before the
# series, after it with no plan projected, or no date at all. Focus reads
# a projected cursor's day, held to the last drawn; the table holds the
# latest measured day in place of a projected one; a parked cursor holds
# the crosshair while the pointer rests inside the plot
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 30, 2)
	g = Board.geom(m)
	walk = List.fold(List.repeat({}, 7), [{ back: 0, ahead: 0 }], |acc, _u| List.append(acc, Board.step((List.last(acc)) ?? { back: -1, ahead: 0 }, Newer, 7)))
	at = |c| Board.hovered({ ..m, cursor: c.back, cursor_ahead: c.ahead }, g)
	short = { ..m, data: List.take_first(m.data, 1), days: List.take_first(m.days, 1) }
	unplanned = { ..m, board: { ..m.board, proj: [] } }
	long = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 90, 0)
	List.len(Board.shown_proj(m)) == 7
		and List.map(walk, at) == List.map_with_index(List.repeat({}, 8), |_u, i| Ok(29 + i))
		and Board.step({ back: 0, ahead: 7 }, Newer, 7) == { back: -1, ahead: 0 }
		and Board.step({ back: 0, ahead: 1 }, Older, 7) == { back: 0, ahead: 0 }
		and at({ back: 0, ahead: 25 }) == Ok(36)
		and Board.hovered({ ..m, cursor: 0, cursor_ahead: 5, mouse_in: Bool.True, mouse_x: g.left, mouse_y: g.top + 10.0 }, g) == Ok(34)
		and Board.hovered({ ..m, mouse_in: Bool.True, mouse_x: g.left, mouse_y: g.top + 10.0 }, g) == Ok(0)
		and Board.cursor_at(m, "2026-11-12", 0) == Ok({ back: 0, ahead: 0 })
		and Board.cursor_at(m, "2026-11-09", 0) == Ok({ back: 3, ahead: 0 })
		and Board.cursor_at(m, "2026-11-09", 3) == Ok({ back: 3, ahead: 0 })
		and Board.cursor_at(m, "2026-11-13", 0) == Ok({ back: 0, ahead: 1 })
		and Board.cursor_at(m, "2026-11-19", 0) == Ok({ back: 0, ahead: 7 })
		and Board.cursor_at(m, "2026-11-13", 3) == Err("a projected day, and this view draws no projection")
		and Board.cursor_at(m, "2026-11-20", 0) == Err("past the projection's last day, 2026-11-19")
		and Board.cursor_at(long, "2026-12-05", 0) == Err("past the projection's last day, 2026-11-30")
		and Board.cursor_at(m, "2026-08-01", 0) == Err("before the series, which starts 2026-08-15")
		and Board.cursor_at(unplanned, "2026-11-13", 0) == Err("after the last measured day, 2026-11-12, and no plan is projected")
		and Board.cursor_at(short, "2026-11-13", 0) == Err("after the last measured day, 2026-08-15, and no plan is projected")
		and Board.cursor_at(m, "2026-13-45x", 0) == Err("not a YYYY-MM-DD date")
		and Board.held({ back: 0, ahead: 5 }, 3) == { back: 0, ahead: 0 }
		and Board.held({ back: 0, ahead: 5 }, 0) == { back: 0, ahead: 5 }
		and Board.held({ back: 4, ahead: 0 }, 3) == { back: 4, ahead: 0 }
		and Board.held({ back: -1, ahead: 0 }, 3) == { back: -1, ahead: 0 }
		and Board.ahead_day(m, 1) == "2026-11-13"
		and Board.ahead_day(m, 99) == "2026-11-19"
		and Board.ahead_day(m, 0) == ""
		and Board.ahead_day(short, 1) == ""
}

# the arrow keys' steps: older from off lands on the latest measured day,
# newer from a measured day walks toward it and from it on into the
# projected days, and a board with none turns off there
expect {
	today = { back: 0, ahead: 0 }
	Board.step({ back: -1, ahead: 0 }, Older, 3) == today
		and Board.step(today, Older, 3) == { back: 1, ahead: 0 }
		and Board.step({ back: 2, ahead: 0 }, Newer, 3) == { back: 1, ahead: 0 }
		and Board.step(today, Newer, 3) == { back: 0, ahead: 1 }
		and Board.step({ back: 0, ahead: 2 }, Newer, 3) == { back: 0, ahead: 3 }
		and Board.step({ back: 0, ahead: 3 }, Newer, 3) == { back: -1, ahead: 0 }
		and Board.step({ back: 0, ahead: 2 }, Older, 3) == { back: 0, ahead: 1 }
		and Board.step(today, Newer, 0) == { back: -1, ahead: 0 }
		and Board.step({ back: -1, ahead: 0 }, Newer, 3) == { back: -1, ahead: 0 }
}

# the day card the cursor opens over every measured and projected day of
# every board that draws a projection, judged as GateBoard.card_failures states,
# in the brand faces and in the built-in face
expect {
	fails = List.concat(GateBoard.card_failures(GateBoard.board_models, GateKit.measure), GateBoard.card_failures(GateBoard.board_models_builtin({}), GateKit.builtin_measure))
	if List.is_empty(fails) {
		Bool.True
	} else {
		dbg List.take_first(fails, 40)
		Bool.False
	}
}

# the event the projection reaches is marked on the projection's last day
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 60, 2)
	g = Board.geom(m)
	m.board.ev_found and (Board.x_at(g, m.board.ev_idx - g.off) + Board.slot(g) / 2.0 - (g.left + g.pw)).abs() < 0.01
}

# a series too short to plot draws no projection after it
expect {
	a = GateKit.first_athlete
	m = GateBoard.board_model(GateKit.athlete_model(a, GateKit.default_size), a, 0, 30, 2)
	g = Board.geom({ ..m, data: List.take_first(m.data, 1), days: List.take_first(m.days, 1) })
	g.n == 1 and g.meas == 1
}

# The board's key notes sit in their own band over the plot, the split by
# sport among them: in both faces on every board that plots, the
# projection's key, the forecast check and the split end above the plot's
# top, and no fitness, fatigue or form point the plot draws falls inside
# any of their text; boards with the key, the check and the split are
# among them.
# the key, the check and the families' line are among them.
expect {
	ok = |models, measure|
		List.all(
			List.keep_if(models, |f| Board.plot_drawn(f.model)),
			|f| {
				g = Board.geom(f.model)
				keys = List.join(List.map([Key, Check, Fam], |n| Board.key_lines(f.model, n)))
				placed = List.keep_if(Board.scene(f.model, measure), |p| List.contains(keys, p.item.text))
				pts = List.join(List.map_with_index(g.data, |pt, i| List.map([0.U8, 1, 2], |s| { x: Board.x_at(g, i), y: Board.y_at(g, Board.value_of(pt, s)) })))
				List.all(placed, |p| p.box.y + p.box.h <= g.top + 0.5 and !(List.any(pts, |q| q.x >= p.box.x and q.x <= p.box.x + p.box.w and q.y >= p.box.y and q.y <= p.box.y + p.box.h)))
			},
		)
	ok(GateBoard.board_models, GateKit.measure) and ok(GateBoard.board_models_builtin({}), GateKit.builtin_measure)
		and List.any(GateBoard.board_models, |f| Board.key_rows(f.model) >= 2 and !(List.is_empty(f.model.board.proj_check)) and Load.split_shown(Board.range_parts(f.model)))
}

# on every board fixture, the date labels under the plot stand the same
# number of days apart, the last on the board's last day and the first
# within two days of its first
expect List.all(
	GateBoard.board_models,
	|f| {
		g = Board.geom(f.model)
		idx = Chart.date_idxs(g.n)
		gaps = List.map2(List.drop_first(idx, 1), idx, |b, a| b - a)
		!(Board.plotted(f.model))
			or (List.last(idx) == Ok(g.n - 1) and List.all(gaps, |d| Ok(d) == List.first(gaps)) and List.len(idx) >= U64.min(g.n, 4) and (List.first(idx) ?? 0) <= 2)
	},
)

# On every board that plots, in both faces: the value axis states each
# number once, bottom up, every tick inside the plot; the board's values
# are points, so no tick carries a unit; and every tick the scene keeps
# sits tick_gap left of the plot, right-aligned, in the ticks' size and
# faint ink.
expect {
	ok = |models, measure|
		List.all(
			List.keep_if(models, |f| Board.plot_drawn(f.model)),
			|f| {
				g = Board.geom(f.model)
				ts = Board.ticks(g)
				labels = List.map(ts, |t| t.label)
				placed = List.keep_if(Board.scene(f.model, measure), |p| List.contains(labels, p.item.text) and p.item.size == Theme.tick_size)
				List.len(ts) >= 3
					and List.all(labels, |l| List.count_if(labels, |m| m == l) == 1)
					and List.all(List.map2(List.drop_last(ts, 1), List.drop_first(ts, 1), |a, b| b.v > a.v and b.y < a.y), |x| x)
					and List.all(ts, |t| t.y >= g.top - 0.5 and t.y <= g.top + g.ph + 0.5)
					and List.all(labels, |l| !(Str.contains(l, " ")))
					and List.all(placed, |p| (p.box.x + p.box.w - (g.left - Theme.tick_gap)).abs() < 0.5 and p.item.color == Theme.ink_faint)
			},
		)
	ok(GateBoard.board_models, GateKit.measure) and ok(GateBoard.board_models_builtin({}), GateKit.builtin_measure)
}

# On every board that plots: the end values are ink at value_size, each
# wearing its line's colour on the dot at the line's end, and no text the
# board places is in the fatigue violet.
expect {
	plotted = List.keep_if(GateBoard.board_models, |f| Board.plot_drawn(f.model))
	List.all(
		plotted,
		|f| {
			g = Board.geom(f.model)
			ends = Board.end_values(g)
			texts = List.map(ends, |e| e.text)
			placed = List.keep_if(Board.scene(f.model, GateKit.measure), |p| List.contains(texts, p.item.text) and p.item.size == Theme.value_size)
			List.len(ends) >= 1
				and List.all(placed, |p| p.item.color == Theme.ink)
				and List.all(ends, |e| e.dot == Theme.ctl_c or e.dot == Theme.atl_c or e.dot == Theme.tsb_c)
				and List.all(Board.scene(f.model, GateKit.measure), |p| p.item.color != Theme.atl_c)
		},
	)
		and List.any(plotted, |f| List.len(Board.end_values(Board.geom(f.model))) == 3)
}

# The families' fitness and fatigue on the form board. Three families last
# trained on the as-of day, 20 and 40 days before it: a 30-day board names
# the two its range holds, fittest first, each beside its sport's plain name
# and its two readings, and the third as the earlier sports, and a 60-day
# board all three with nothing left over; on both the parts sum to every
# family's fitness and fatigue, the values the tiles read; the split sits in
# the key band over the plot, inside the chart card's room, and names no
# form; a board with no family, one family alone, or no plot, writes no
# split, and one family beside earlier sports does; and on every board
# fixture at every size the split is written whole, wrapped between its
# sports, each line inside the band, or dropped whole into the band's
# count.
expect {
	a = { name: "three sports", units: Metric, sports: [{ sport: "Ride", sessions: 90 }, { sport: "Run", sessions: 40 }, { sport: "Rowing", sessions: 20 }] }
	List.all(
		GateKit.sizes,
		|sz| {
			at = |r| GateBoard.board_model_in(GateKit.prose_font, GateKit.athlete_model(a, sz), a, 0, r, 0)
			line = |m| Str.join_with(Board.key_lines(m, Fam), " ")
			owned = |m| List.keep_if(Board.owned(m, GateKit.measure), |o| List.contains(List.map(Board.key_lines(m, Fam), |l| "'${l}'"), o.key))
			sums = |m| {
				parts = Board.range_parts(m)
				(List.fold(parts, 0.0, |t, p| t + p.ctl) - List.fold(m.board.fam_fit, 0.0, |t, f| t + f.fit)).abs() < 0.000001
					and (List.fold(parts, 0.0, |t, p| t + p.atl) - List.fold(m.board.fam_fit, 0.0, |t, f| t + f.fat)).abs() < 0.000001
			}
			ride = |m| List.keep_if(m.board.fam_fit, |f| f.fam == "Ride")
			alone = GateKit.with_board(at(30), |t| { ..t, fam_fit: ride(at(30)) })
			beside = GateKit.with_board(at(30), |t| { ..t, fam_fit: List.keep_if(t.fam_fit, |f| f.fam == "Ride" or f.fam == "Rowing") })
			List.map(Board.range_fams(at(30)), |f| f.fam) == ["Ride", "Run"]
				and List.map(Board.range_fams(at(60)), |f| f.fam) == ["Ride", "Run", "Rowing"]
				and List.map(Board.range_parts(at(30)), |p| p.name) == ["cycling", "running", "earlier sports"]
				and sums(at(30))
				and sums(at(60))
				and line(at(60)) == "fitness / fatigue by sport: cycling 148.2 / 120.4, running 141.7 / 114.9, rowing 135.2 / 109.4"
				and line(at(30)) == "fitness / fatigue by sport: cycling 148.2 / 120.4, running 141.7 / 114.9, earlier sports 135.2 / 109.4"
				and !(Str.contains(line(at(30)), "form"))
				and (GateBoard.dropped_note(at(30), Fam) or (List.len(owned(at(30))) == List.len(Board.key_lines(at(30), Fam)) and List.len(owned(at(30))) >= 1))
				and List.all(owned(at(30)), |o| o.box.y + o.box.h <= (Board.geom(at(30))).top + 0.5)
				and List.all([30, 60], |r| List.all(owned(at(r)), |o| Labels.inside(o.box, Marks.room(Board.chart_card(at(r))))))
				and List.is_empty(Board.range_fams(GateKit.with_board(at(30), |t| { ..t, fam_fit: [] })))
				and List.is_empty(owned(GateKit.with_board(at(30), |t| { ..t, fam_fit: [] })))
				and line(alone) == ""
				and List.is_empty(owned(alone))
				and List.map(Board.range_parts(beside), |p| p.name) == ["cycling", "earlier sports"]
				and List.is_empty(Board.range_fams({ ..at(30), data: [], days: [] }))
				and line({ ..at(30), data: [], days: [] }) == ""
		},
	)
		and List.all(
			GateBoard.board_models,
			|f| {
				ls = Board.key_lines(f.model, Fam)
				parts = Board.range_parts(f.model)
				whole = Str.join_with(Board.fam_items(parts), ", ")
				drawn = List.keep_if(Board.owned(f.model, GateKit.measure), |o| List.contains(List.map(ls, |l| "'${l}'"), o.key))
				if Load.split_shown(parts) {
					Str.join_with(ls, " ") == whole and (if (GateBoard.dropped_note(f.model, Fam)) List.is_empty(drawn) else List.len(drawn) == List.len(ls)) and List.all(ls, |l| GateKit.measure(l, Board.fam_size, Prose) <= Board.key_room(f.model.win.w) + 0.01)
				} else {
					List.is_empty(ls) and List.is_empty(drawn)
				}
			},
		)
}

# The board's title row: the range control ends a group gap short of the
# status chip, which ends on the content's right edge on the same line, or
# where both do not fit one line each ends there on a line of its own, or
# with no day to read the chip from the range ends there, at every
# board model's width, on the lead's line or on the line under it; a click
# on its middle segment picks 60 days, and one past it picks none.
expect List.all(
	GateBoard.board_models,
	|f| {
		m = { ..f.model, range: 60 }
		c = Board.range_control(m)
		v = Board.verdict_box(m)
		y = c.box.y + 1.0
		edge = Theme.right_edge(m.win.w)
		same_line = v.y == c.box.y
		placed = if (List.is_empty(m.data)) (Segmented.end(c) - edge).abs() < 0.01 else if (same_line) (Segmented.end(c) + Theme.group_gap - v.x).abs() < 0.01 and (v.x + v.w - edge).abs() < 0.01 else (Segmented.end(c) - edge).abs() < 0.01 and (v.x + v.w - edge).abs() < 0.01 and v.y > c.box.y
		placed
			and List.map(c.segs, |s| s.on) == [Bool.False, Bool.True, Bool.False]
			and Segmented.hit(c, Segmented.end(c) - 60.0, y) == Ok(1)
			and Segmented.hit(c, Segmented.end(c) + 1.0, y) == Err(Miss)
	},
)

# A measured day whose session has no load takes an outline at its place,
# where a day with no session takes none (ADR 0009)
expect {
	f = (List.first(List.keep_if(GateBoard.board_models, |x| Board.plot_drawn(x.model)))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	bare = { ..f.model, data: List.map(f.model.data, |p| { ..p, tss: 0.0 }) }
	g = Board.geom(bare)
	day = (List.first(g.days)) ?? ""
	marked = Board.unloaded_bars({ ..bare, unloaded: [day] }, g)
	List.len(marked) == 1 and List.all(marked, |b| b.h == Board.unloaded_h and (b.y + b.h - (g.top + g.ph)).abs() < 0.01)
		and Board.unloaded_bars({ ..bare, unloaded: [] }, g) == []
}

# The board's key band says how many of the plotted sessions have no load
# yet, one line for each kind by what gives them a load, the ones a rating
# scores first, from the same per-day read the outlines come from; a day
# outside the range counts for nothing. A history with nothing scored
# draws no plot, so it writes no such line (its empty state says the
# analyze still owed, GateEmpty).
expect {
	f = (List.first(List.keep_if(GateBoard.board_models, |x| Board.plotted(x.model)))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	days = List.take_last(f.model.days, U64.min(f.model.range, List.len(f.model.data)))
	first = (List.first(days)) ?? ""
	last = (List.last(days)) ?? ""
	counts = [{ day: "1999-01-01", sessions: 4, unscored: 4, waiting: 0 }, { day: first, sessions: 2, unscored: 1, waiting: 0 }, { day: last, sessions: 2, unscored: 1, waiting: 1 }]
	m = { ..f.model, day_counts: counts }
	on = Chrome.answers(m)
	rate = if (on) "rate how hard they felt on Strava, or tell the coach" else "rate how hard they felt on Strava, or in a terminal: stride rate <id> <1-10>"
	score = if (on) "ask the coach to score it" else "in a terminal: stride analyze"
	said = ["2 of your 4 sessions have no load yet - ${rate}", "1 of your 4 sessions is not scored yet - ${score}"]
	bare = { ..m, data: [], days: [] }
	Board.unloaded_lines(m) == said
		and Str.join_with(Board.key_lines(m, Unloaded), " ") == Str.join_with(said, " ")
		and List.first(List.drop_if(Board.key_notes, |n| n == Warn)) == Ok(Unloaded)
		and Board.unloaded_lines({ ..m, day_counts: [] }) == []
		and Board.unloaded_lines({ ..bare, day_counts: [{ day: first, sessions: 5, unscored: 0, waiting: 5 }] }) == []
}

# The legend names the outline exactly while the plot draws one. Its
# test reads the model alone (Board.bar_kinds), since the plot's geometry
# stands under the legend's height, and it agrees with the outlines the
# geometry places; a legend read through the geometry would recurse, so
# measuring the legend's height here is the guard on that
expect {
	f = (List.first(List.keep_if(GateBoard.board_models, |x| Board.plotted(x.model)))) ?? { name: "", model: GateKit.empty_model(GateKit.default_size) }
	bare = { ..f.model, data: List.map(f.model.data, |p| { ..p, tss: 0.0 }) }
	day = (List.first(List.take_last(bare.days, U64.min(bare.range, List.len(bare.data))))) ?? ""
	named = |m| (Board.bar_kinds(m)).none_yet and List.any(Board.legend_keys(m), |e| e.k.name == "no load yet" or e.k.name == "none yet")
	outlined = |m| !(List.is_empty(Board.unloaded_bars(m, Board.geom(m))))
	marked_m = { ..bare, unloaded: [day] }
	clear_m = { ..bare, unloaded: [] }
	named(marked_m) and outlined(marked_m)
		and !(named(clear_m)) and !(outlined(clear_m))
		and Board.legend_h(marked_m) > 0.0
}

# A plot too short for plot_least once the notes and tiles have given way
# gives way with its key: the chart's card says so in one line and draws
# no load bar; every plot the board draws keeps its floor (plot_floor);
# and the smallest share beside the panel meets the first case.
expect {
	ok = |f|
		if Board.plot_gone(f.model) {
			texts = List.map(Board.owned(f.model, GateKit.measure), |o| o.key)
			List.any(texts, |t| GateKit.opens(t, Board.gone_text)) and !(List.any(Board.marks(f.model), |k| Str.starts_with(k.key, "the load bar")))
		} else if Board.plot_drawn(f.model) {
			(Board.geom(f.model)).ph >= Board.plot_floor(f.model) - 0.5
		} else {
			Bool.True
		}
	GateKit.all_named(GateBoard.board_models, ok) and List.any(GateBoard.board_models, |f| Board.plot_gone(f.model))
}

# At the default split and on every larger window the board's key stands
# in one row in the brand face, and where its tiles give way they stand in
# one row, four of them with the event card; at Full the key reads its
# lines' full names, and it names planned bars only where the range draws
# them.
expect {
	kept = List.keep_if(GateBoard.board_models, |f| Board.plot_drawn(f.model) and Chrome.keeps_charts(f.model.win))
	one_row = |f| {
		ks = Board.legend_keys(f.model)
		y0 = (List.first(ks)).map_ok(|e| e.k.y) ?? 0.0
		tops = List.map(Board.tiles_shown(f.model), |i| (Board.tile_box(f.model, i)).y)
		List.all(ks, |e| e.k.y == y0) and (!(Board.compact(f.model)) or (List.len(tops) == 4 and List.all(tops, |y| y == (List.first(tops) ?? 0.0))))
	}
	names = |f| List.map(Board.legend_keys(f.model), |e| e.k.name)
	full = List.keep_if(kept, |f| Theme.full(f.model.win.w))
	!(List.is_empty(full)) and List.any(kept, |f| Board.compact(f.model))
		and GateKit.all_named(kept, one_row)
		and GateKit.all_named(full, |f| List.take_first(names(f), 3) == ["Fitness", "Fatigue", "Form (above 0 = fresh)"])
		and GateKit.all_named(kept, |f| List.contains(names(f), "planned") == (Board.bar_kinds(f.model)).planned)
}

# A board's compact event card reads the days to its event over "to" and
# the name, whole on at most three lines, or "to your event" past them
expect {
	small = List.keep_if(GateBoard.board_models, |f| Board.plot_drawn(f.model) and Board.compact(f.model) and Str.contains(f.name, "event=2"))
	!(List.is_empty(small)) and GateKit.all_named(
		small,
		|f| f.model.board.ev_short.lead == "7 days" and Str.starts_with(f.model.board.ev_short.name, "to ") and List.len(Board.ev_compact_lines(f.model)) <= 3 and (Str.join_with(Board.ev_compact_lines(f.model), " ") == f.model.board.ev_short.name or Str.join_with(Board.ev_compact_lines(f.model), " ") == "to your event"),
	)
}

# With no event planned the compact event card gives the step that adds
# one: the coach's words where an agent can answer, never the command, and
# the command as a terminal step without one
expect {
	bare = List.map(
		List.take_first(List.keep_if(GateBoard.board_models, |f| Board.compact(f.model)), 1),
		|f| { ..f.model, board: { ..f.model.board, ev_short: Board.ev_short_of("", "", 0, "", -1) } },
	)
	beside = |m| { ..m, coach: StateCoach.searched_for({ ..m.coach, on: Bool.True, setting: On }, { claude: Bool.True, codex: Bool.False, agy: Bool.False }) }
	said = |m| Str.join_with(Board.ev_compact_lines(m), " ")
	!(List.is_empty(bare))
		and List.all(bare, |m| said(beside(m)) == "ask the coach to add a race")
		and List.all(bare, |m| said(m) == "in a terminal: stride event add <date> <name>")
		and List.all(bare, |m| List.len(Board.ev_compact_lines(m)) <= Board.ev_lines_most and List.len(Board.ev_compact_lines(beside(m))) <= Board.ev_lines_most)
}
