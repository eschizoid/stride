import core.Bus
import core.Series
import core.Sports
import BestsNote
import Chart
import Db
import GateKit
import Labels
import StateTrace
import Theme
import Trace
import Ui

GateTrace :: [].{
	# The session trace's gate: its fixtures here, its expects below the
	# block, on the athletes, faces, sizes and judges of GateKit.

	# ── the session trace's fixtures ────────────────────────────────────────
	# the channel a session plots: power on a ride, pace where a pace unit
	# fits the family, heart rate otherwise
	chan_of : Str -> Str
	chan_of = |sport| {
		fam = Sports.canonical(sport)
		if (Sports.class(fam) == Endurance and !(List.contains(Sports.pace_target_families, fam))) Db.watts_chan else if (List.contains(Sports.pace_target_families, fam)) Db.pace_chan else Db.hr_chan
	}

	# a rise and fall over 100 samples, 0 at either end and 1 at the middle
	tri : U64 -> F32
	tri = |i| {
		t = U64.to_f32(i % 100) / 50.0
		if (t <= 1.0) t else 2.0 - t
	}

	# a session's samples in its channel's own unit: watts, metres per
	# second at the family's plausible pace, or heart rate
	samples_of : Str -> List(F32)
	samples_of = |sport| {
		chan = chan_of(sport)
		at = |i|
			if chan == Db.watts_chan {
				150.0 + 120.0 * tri(i)
			} else if chan == Db.pace_chan {
				GateKit.base_of("pace:${Sports.canonical(sport)}") / 1000.0 * (0.85 + 0.3 * tri(i))
			} else {
				100.0 + 60.0 * tri(i)
			}
		List.map_with_index(List.repeat({}, 800), |_u, i| at(i))
	}

	# splits at the session's split length, more than the panel holds
	splits_of : [Metric, Imperial], Str -> List(Series.Split)
	splits_of = |units, sport| {
		len = Db.split_len_for(units, sport)
		speed = F32.to_f64(GateKit.base_of("pace:${Sports.canonical(sport)}")) / 1000.0
		List.map(GateKit.seq(20), |n| { n, distance_m: len, elapsed_s: F64.round_to_i64_try(len / speed) ?? 0 + n % 3, elev_gain_m: 0.0, elev_known: Bool.False, avg_hr: 0.0, hr_known: Bool.False })
	}

	# a pool swim's laps in a 25-yard pool, more than the panel holds: 100s
	# on 15 s rests
	pool_laps : Db.LapPanel
	pool_laps = {
		pool: "25 yd",
		rests: "laps",
		laps: List.map(GateKit.seq(20), |n| { start_s: (n - 1) // 2 * 103 + (if (n % 2 == 0) 88 else 0), elapsed_s: if (n % 2 == 1) 88 else 15, distance_m: if (n % 2 == 1) 91.44 else 0.0, start_index: n, end_index: n + 1 }),
	}

	# the athlete's picker: one session per sport, the newest first
	picker_of : GateKit.Athlete -> List({ id : I64, day : Str, name : Str, sport : Str, chan : Str })
	picker_of = |a| List.map_with_index(a.sports, |s, i| { id: 500 + U64.to_i64_wrap(i), day: "2026-11-${GateKit.two(12 - U64.to_i64_wrap(i))}", name: "Evening ${s.sport} session on the lakefront", sport: s.sport, chan: chan_of(s.sport) })

	# One trace per athlete, session and camera. `moved` 0 is the session at
	# home with every sport offered and the default layers; 1 zooms and pans
	# it, filters the picker to its sport, lays the athlete's next session
	# over it as a ghost and turns heart rate on beside power or pace, so
	# the toggles, the key and the heart-rate axis share the rows above and
	# beside the plot with everything else.
	trace_model : Ui.Model, GateKit.Athlete, U64, U64 -> Ui.Model
	trace_model = |base, a, sel, moved| {
		ids = picker_of(a)
		entry = (List.get(ids, sel)) ?? { id: 0, day: "", name: "", sport: "Ride", chan: Db.watts_chan }
		ghost = (List.get(ids, (sel + 1) % List.len(ids))) ?? entry
		unit = Db.trace_unit(entry.chan, a.units, entry.sport)
		{
			..base,
			view: 2,
			trace: {
				..base.trace,
				ids: ids,
				sel: sel,
				day: entry.day,
				samples: samples_of(entry.sport),
				hr: if (entry.chan == Db.hr_chan) [] else List.map_with_index(List.repeat({}, 800), |_u, i| 110.0 + 50.0 * tri(i)),
				wbal: if (entry.chan == Db.watts_chan) wbal_line else { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" },
				layers: if (moved == 1) { blocks: Bool.True, hr: Bool.True, wbal: Bool.False } else Bus.default_layers,
				dur: 3600.0,
				unit: unit,
				segs: if (entry.chan == Db.hr_chan) [] else [{ kind: "work", start_s: 600, dur_s: 480 }, { kind: "recovery", start_s: 1080, dur_s: 240 }, { kind: "work", start_s: 1320, dur_s: 480 }, { kind: "work", start_s: 2040, dur_s: 480 }],
				splits: if (entry.chan == Db.pace_chan) splits_of(a.units, entry.sport) else [],
				laps: if (entry.chan == Db.pace_chan and Sports.canonical(entry.sport) == "Swim") (if (a.name == "swimmer") pool_laps else { ..Db.no_laps, rests: "stream" }) else Db.no_laps,
				sets: { rows: if (Trace.strength_session(entry.sport)) GateKit.set_rows else [], pasted: Bool.False },
				sport: if (moved == 1) entry.sport else "",
				zoom: if (moved == 1) 2.5 else 1.0,
				pan: if (moved == 1) 0.2 else 0.0,
				ghost: if (moved == 1 and ghost.chan == entry.chan) List.map(samples_of(ghost.sport), |v| v * 0.9) else [],
				ghost_dur: 3000.0,
				ghost_day: if (moved == 1 and ghost.chan == entry.chan) ghost.day else "",
			},
		}
	}

	# the model with its trace state changed by `f`
	traced : Ui.Model, (StateTrace.State -> StateTrace.State) -> Ui.Model
	traced = |m, f| { ..m, trace: f(m.trace) }

	trace_models : List({ name : Str, model : Ui.Model })
	trace_models = {
		sessions = List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = GateKit.athlete_model(a, sz)
							List.join(List.map_with_index(a.sports, |s, sel| List.map([0.U64, 1], |moved| { name: "${a.name} trace ${s.sport} ${if (moved == 1) "zoomed with a ghost" else "at home"} at ${GateKit.size_name(sz)}", model: trace_model(base, a, sel, moved) })))
						},
					),
				),
			),
		)
		# the blank plots: a fetch in flight, a stream with nothing to plot,
		# and an athlete with no session at all
		blank = List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					a = (List.first(GateKit.athletes)) ?? { name: "", units: Metric, sports: [] }
					m = trace_model(GateKit.athlete_model(a, sz), a, 0, 0)
					[
						{ name: "trace loading at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, samples: [], loading: Bool.True } } },
						{ name: "trace with no samples at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, samples: [] } } },
						{ name: "trace with no sessions at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, samples: [], ids: [] } } },
					]
				},
			),
		)
		# every session of the athlete with every sport, each named longer
		# than the panel is wide, laid over another so named: the heading,
		# the name, the picker line and the comparison share the rows above
		# the plot
		long = List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					a = (List.last(GateKit.athletes)) ?? { name: "", units: Metric, sports: [] }
					List.map_with_index(
						a.sports,
						|s, sel| {
							m = trace_model(GateKit.athlete_model(a, sz), a, sel, 1)
							{ name: "trace ${s.sport} with long session names at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, ids: List.map(m.trace.ids, |e| { ..e, name: long_session_name }) } } }
						},
					)
				},
			),
		)
		# a ride with W' balance drawn, zoomed with a ghost, and one whose
		# balance is absent with the longest reason the engine gives, so the
		# note's rows push the plot down under the comparison row
		wbal = List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					on = { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }
					m = trace_model(GateKit.athlete_model(wbal_athlete, sz), wbal_athlete, 0, 1)
					home = trace_model(GateKit.athlete_model(wbal_athlete, sz), wbal_athlete, 0, 0)
					[
						{ name: "trace with W′ balance zoomed with a ghost at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, layers: on } } },
						{ name: "trace with W′ balance at home at ${GateKit.size_name(sz)}", model: { ..home, trace: { ..home.trace, layers: on } } },
						{ name: "trace with W′ balance not known at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, layers: on, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: long_wbal_reason } } } },
						{ name: "trace past its fit at ${GateKit.size_name(sz)}", model: { ..m, trace: { ..m.trace, layers: on, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.True, why: past_reason } } } },
					]
				},
			),
		)
		List.join([sessions, blank, long, wbal])
	}

	wbal_athlete : GateKit.Athlete
	wbal_athlete = { name: "wbal", units: Metric, sports: [{ sport: "Ride", sessions: 10 }, { sport: "Ride", sessions: 10 }] }

	# a ride's balance in kJ against a W' of 18 kJ: three efforts that each
	# take it down and the recoveries between that bring most of it back
	wbal_line : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str }
	wbal_line = { line: List.map_with_index(List.repeat({}, 800), |_u, i| 18.0 - 12.0 * tri(i)), w_prime_kj: 18.0, low_kj: 6.0, past: Bool.False, why: "" }

	# the longest reason the engine gives a ride for no W' balance, a fit
	# whose bests leave no hard effort to fit (RenderFitness.fit_reason)
	# the engine's reason for a ride that went past its fit (core WPrime)
	past_reason : Str
	past_reason = "this ride did 3.1 kJ more work above critical power than the 7.8 kJ of W′ the fit before it holds, so that fit does not describe it; a 3-minute and a 12-minute all-out effort in one session would set one that does (`stride test <id> cp3-12`)"

	long_wbal_reason : Str
	long_wbal_reason = "fewer than two of the 5-, 10- and 20-minute bests of the last 90 days were all-out by the heart rate over their own window (a 20-minute best with 5 minutes or more above zone 3, a 5- or 10-minute best with half of it in zone 5) or come from a session marked as a test, and a best without a heart rate counts only when marked, so they may be easy efforts or stretches of longer ones rather than limits; a 3-minute and a 12-minute all-out effort in one session would set one, counted by its heart rate or, without one, once marked as a test (`stride test <id> cp3-12`)"

	long_session_name : Str
	long_session_name = "120 min Two for One Power Zone Endurance with Christian and Matt on the Lakefront, then the Long Way Home Along the River Path Past the Harbour and Back Up the Hill to the Car Park"
}

# the session trace's gate: every session of every athlete at home and
# zoomed with a ghost, and the three blank plots, at every size, in the
# brand faces and in the built-in face, which runs wider
expect GateKit.failures(|m| GateKit.judge(Trace.owned(m, GateKit.measure), Trace.marks(m, GateKit.measure)), GateTrace.trace_models) == []
expect GateKit.failures(|m| GateKit.judge(Trace.owned(m, GateKit.builtin_measure), Trace.marks(m, GateKit.builtin_measure)), GateTrace.trace_models) == []

# The trace's unit sits on its value axis's top tick: in both faces,
# wherever a trace has value ticks, the top tick names the unit spaced
# after its value and is placed left of the plot, no other tick names it,
# and no label names the unit on its own. The fixtures hold a pace trace.
expect {
	ok = |measure|
		List.all(
			List.keep_if(GateTrace.trace_models, |f| !(List.is_empty(f.model.trace.samples))),
			|f| {
				g = Trace.geom(f.model, measure)
				placed = Trace.scene(f.model, measure)
				ticks = Trace.y_ticks(f.model, g)
				word = Trace.unit_word(f.model.trace.unit)
				top = (List.last(ticks) ?? { v: 0.0, y: 0.0, label: "" }).label
				left = g.left
				List.is_empty(ticks)
					or (Str.ends_with(top, " ${word}")
						and List.len(List.keep_if(placed, |p| p.item.text == top and p.box.x + p.box.w <= left)) == 1
						and List.all(List.drop_last(ticks, 1), |t| !(Str.contains(t.label, word)))
						and !(List.any(placed, |p| p.item.text == f.model.trace.unit or p.item.text == word)))
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
		and List.any(GateTrace.trace_models, |f| Trace.pace_axis(f.model.trace.unit) and !(List.is_empty(f.model.trace.samples)))
}

# ── the trace's layers ──────────────────────────────────────────────────
# two rides with power, heart rate and blocks, the older one the newer's
# ghost; a run with pace and heart rate; and a lifting session, whose
# trace is heart rate
layer_athlete : GateKit.Athlete
layer_athlete = { name: "layers", units: Metric, sports: [{ sport: "Ride", sessions: 10 }, { sport: "Ride", sessions: 10 }, { sport: "Run", sessions: 10 }, { sport: "WeightTraining", sessions: 10 }] }

layer_model : U64, U64 -> Ui.Model
layer_model = |sel, moved| GateTrace.trace_model(GateKit.athlete_model(layer_athlete, GateKit.default_size), layer_athlete, sel, moved)

# Each toggle shows only while the session can show its layer: blocks
# where the detector found any, heart rate where the stream carries it
# beside power or pace, W' balance on every power trace, whether or not
# the engine knows one. A heart-rate trace (a lifting session) offers no
# heart-rate toggle and, its sets speaking for it, no blocks either; a
# pace trace offers no W' balance.
expect {
	ride = layer_model(0, 0)
	labels = |m| List.map((Trace.control(m, GateKit.measure)).segs, |s| s.label)
	Trace.offered(ride) == [Blocks, HeartRate, WBal] and labels(ride) == ["blocks", "heart rate", "W′ balance"]
		and Trace.offered(layer_model(2, 0)) == [Blocks, HeartRate]
		and Trace.offered(layer_model(3, 0)) == [] and labels(layer_model(3, 0)) == []
		and Trace.offered({ ..ride, trace: { ..ride.trace, hr: [] } }) == [Blocks, WBal] and labels({ ..ride, trace: { ..ride.trace, hr: [] } }) == ["blocks", "W′ balance"]
		and Trace.offered({ ..ride, trace: { ..ride.trace, hr: List.repeat(0.0, 800) } }) == [Blocks, WBal]
		and Trace.offered({ ..ride, trace: { ..ride.trace, segs: [] } }) == [HeartRate, WBal] and labels({ ..ride, trace: { ..ride.trace, segs: [] } }) == ["heart rate", "W′ balance"]
		and Trace.offered({ ..ride, trace: { ..ride.trace, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "no fit" } } }) == [Blocks, HeartRate, WBal]
		and Trace.offered({ ..ride, trace: { ..ride.trace, unit: "bpm" } }) == [Blocks]
		and Trace.offered({ ..ride, trace: { ..ride.trace, samples: [] } }) == []
}

# Before the athlete chooses, the blocks are on and heart rate off: the
# ride shades its blocks, draws no heart rate, no key and no right axis,
# and its control fills the blocks segment alone
expect {
	ride = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: (GateKit.empty_model(GateKit.default_size)).trace.layers })
	texts = List.map(Trace.scene(ride, GateKit.measure), |p| p.item.text)
	kinds = List.map(Trace.series(ride, GateKit.measure), series_kind)
	ride.trace.layers == Bus.default_layers and Bus.default_layers == { blocks: Bool.True, hr: Bool.False, wbal: Bool.False }
		and Trace.blocks_drawn(ride) and !(Trace.hr_drawn(ride)) and !(Trace.wbal_drawn(ride))
		and List.map((Trace.control(ride, GateKit.measure)).segs, |s| s.on) == [Bool.True, Bool.False, Bool.False]
		and List.contains(kinds, "blocks") and !(List.contains(kinds, "beside"))
		and !(List.any(texts, |t| Str.contains(t, "bpm")))
		and List.is_empty(Trace.keys(ride, GateKit.measure))
}

# A power trace's and a pace trace's blocks wear the session's sport, the
# colour its line wears
expect List.all(
	[layer_model(0, 0), layer_model(2, 0)],
	|m| {
		series = Trace.series(m, GateKit.measure)
		blocks = List.keep_oks(
			series,
			|s| match s {
				Blocks(b) => Ok(Chart.color(Sport(b.sport)))
				_ => Err(NotBlocks)
			},
		)
		lines = List.keep_oks(
			series,
			|s| match s {
				Line(l) => Ok(Chart.color(l.role))
				_ => Err(NotLine)
			},
		)
		List.len(blocks) == 1 and !(List.is_empty(lines)) and List.all(lines, |c| blocks == [c])
	},
)

# B, H and W turn a layer over only while its toggle shows; with blocks off
# the heading still counts them and nothing is shaded
expect {
	ride = layer_model(0, 0)
	lift = layer_model(3, 0)
	off = { ..ride, trace: { ..ride.trace, layers: { blocks: Bool.False, hr: Bool.True, wbal: Bool.False } } }
	none = { b: Bool.False, h: Bool.False, w: Bool.False }
	Trace.pressed(ride, { ..none, b: Bool.True }) == { blocks: Bool.False, hr: Bool.False, wbal: Bool.False }
		and Trace.pressed(ride, { ..none, h: Bool.True }) == { blocks: Bool.True, hr: Bool.True, wbal: Bool.False }
		and Trace.pressed(lift, { b: Bool.True, h: Bool.True, w: Bool.True }) == lift.trace.layers
		and Trace.pressed({ ..ride, trace: { ..ride.trace, hr: [] } }, { ..none, h: Bool.True }) == ride.trace.layers
		and Trace.heading(off) == Trace.heading(ride) and Str.ends_with(Trace.heading(off), "detected blocks")
		and !(List.contains(List.map(Trace.series(off, GateKit.measure), series_kind), "blocks"))
}

# Comparing with heart rate on, the plot carries three lines and no more:
# this session's primary, the older session's primary as the ghost, and
# this session's heart rate beside them; the ghost carries no heart rate.
# The key names both of this session's lines with their units and sides.
expect {
	cmp = layer_model(0, 1)
	ss = Trace.series(cmp, GateKit.measure)
	kinds = List.map(ss, series_kind)
	lines = List.keep_if(["line", "ghost", "beside"], |k| List.contains(kinds, k))
	beside = List.keep_oks(ss, beside_of)
	alone = List.keep_oks(Trace.series({ ..cmp, trace: { ..cmp.trace, ghost: [], ghost_day: "" } }, GateKit.measure), beside_of)
	cmp.trace.ghost_day != "" and Trace.hr_drawn(cmp)
		and lines == ["line", "ghost", "beside"]
		and !(List.is_empty(beside)) and beside == alone
		and List.map(Trace.keys(cmp, GateKit.measure), |k| k.text) == ["power (W, left)", "heart rate (bpm, right)"]
		and List.any(Trace.scene(cmp, GateKit.measure), |p| Str.starts_with(p.item.text, "compare (grey, power only): "))
}

# The heart-rate axis is at the plot's right while heart rate is drawn:
# round ticks from the trace's own steps, the unit on the top one, each
# label starting right of the plot, and none while heart rate is off
expect {
	cmp = GateTrace.traced(layer_model(0, 1), |t| { ..t, hr: List.map_with_index(List.repeat({}, 800), |_u, i| 100.0 + U64.to_f32(i % 61)) })
	g = Trace.geom(cmp, GateKit.measure)
	ts = Trace.hr_ticks(cmp, g)
	placed = Trace.scene(cmp, GateKit.measure)
	right = List.keep_if(placed, |p| p.box.x >= g.left + g.pw)
	List.map(ts, |t| t.label) == ["50", "100", "150 bpm"]
		and List.all(["50", "100", "150 bpm"], |l| List.any(right, |p| p.item.text == l))
		and !(List.any(Trace.scene({ ..cmp, trace: { ..cmp.trace, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.False } } }, GateKit.measure), |p| p.item.text == "150 bpm"))
}

# the footer's keys, every layer's among them, end inside the panel at the
# smallest window in the brand face and the face the window falls back to
expect {
	edge = (GateKit.athlete_model(layer_athlete, GateKit.default_size)).win.w - 16.0
	List.all([GateKit.measure, GateKit.builtin_measure], |m| 36.0 + m(Trace.hint_text, 13.0, Prose) <= edge)
		and Str.contains(Trace.hint_text, "   B/H/W  layers   ")
}

# The footer names a layer's key only while that layer's segment shows, so
# it offers no key the control does not: a ride with every layer names B,
# H and W, the same ride with no heart rate in its stream B and W, one with
# no block found H and W, a run, which has no W' balance, B and H, and a
# lifting session, whose trace is heart rate and which offers no layer,
# names none
expect {
	foot = |m| List.keep_if(List.map(Trace.scene(m, GateKit.measure), |p| p.item.text), |t| Str.starts_with(t, "[ / ]"))
	names = |m, k| List.any(foot(m), |t| Str.contains(t, "   ${k}  "))
	ride = layer_model(0, 0)
	lift = layer_model(3, 0)
	names(ride, "B/H/W") and names({ ..ride, trace: { ..ride.trace, hr: [] } }, "B/W") and names({ ..ride, trace: { ..ride.trace, segs: [] } }, "H/W")
		and names(layer_model(2, 0), "B/H")
		and foot(lift) == [Trace.hint_for([])] and !(List.any(foot(lift), |t| Str.contains(t, "layer")))
		and Str.contains(Trace.hint_for([WBal]), "   W  layer   ")
}

beside_of : Chart.Series -> Try(List(Labels.Pt), [Other])
beside_of = |s|
	match s {
		Beside(b) => Ok(b.pts)
		_ => Err(Other)
	}

# Heart rate and W' balance share the right axis: W turns W' balance on
# and heart rate off, H the reverse, and W on a pace trace changes nothing
expect {
	ride = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.True, wbal: Bool.False } })
	none = { b: Bool.False, h: Bool.False, w: Bool.False }
	w_on = Trace.pressed(ride, { ..none, w: Bool.True })
	run = layer_model(2, 0)
	w_on == { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }
		and Trace.pressed({ ..ride, trace: { ..ride.trace, layers: w_on } }, { ..none, h: Bool.True }) == { blocks: Bool.True, hr: Bool.True, wbal: Bool.False }
		and Trace.pressed({ ..ride, trace: { ..ride.trace, layers: w_on } }, { ..none, w: Bool.True }) == { blocks: Bool.True, hr: Bool.False, wbal: Bool.False }
		and Trace.pressed(run, { ..none, w: Bool.True }) == run.trace.layers
}

# W' balance on a ride the engine knows it for draws one violet line beside
# the power on a kJ axis at the right, from zero to a tenth over W', its
# unit on the top tick, a dashed violet level at W' labelled "W' 18.0 kJ"
# in the muted ink, and a violet dot on the lowest point labelled with the
# engine's lowest balance in the bright ink; the key names both lines with
# their sides, heart rate is not drawn beside it, and nothing is said
# under the key
expect {
	m = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True } })
	g = Trace.geom(m, GateKit.measure)
	ss = Trace.series(m, GateKit.measure)
	violet = |pick| List.count_if(ss, pick)
	placed = Trace.scene(m, GateKit.measure)
	right = List.keep_if(placed, |p| p.box.x >= g.left + g.pw)
	text = |t| List.keep_if(placed, |p| p.item.text == t)
	Trace.wbal_drawn(m) and !(Trace.hr_drawn(m))
		and violet(
			|s| match s {
				Beside(b) => b.role == Fatigue
				_ => Bool.False
			},
		) == 1
		and violet(
			|s| match s {
				Level(l) => l.role == Fatigue and l.x0 == g.left and l.x1 == g.left + g.pw
				_ => Bool.False
			},
		) == 1
		and violet(
			|s| match s {
				Dots(d) => d.role == Fatigue and List.len(d.pts) == 1
				_ => Bool.False
			},
		) == 1
		and List.map(Trace.wbal_ticks(m, g), |t| t.label) == ["5", "10", "15 kJ"]
		and List.all(["5", "10", "15 kJ"], |l| List.any(right, |p| p.item.text == l))
		and List.map(text("W′ 18.0 kJ"), |p| p.item.color) == [Theme.ink_muted]
		and List.map(text("6.0 kJ left"), |p| p.item.color) == [Theme.ink]
		and List.map(Trace.keys(m, GateKit.measure), |k| k.text) == ["power (W, left)", "W′ balance (kJ, right)"]
		and !(List.any(placed, |p| Str.contains(p.item.text, "bpm")))
		and List.is_empty(Trace.note_rows(m, GateKit.measure))
}

# the lowest point out of the camera's view draws no dot and no label:
# one dip near the ride's end, the camera on its first eighth
expect {
	late = { line: List.map_with_index(List.repeat({}, 800), |_u, i| if (i == 700) 6.0 else 18.0), w_prime_kj: 18.0, low_kj: 6.0, past: Bool.False, why: "" }
	m = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }, wbal: late, zoom: 8.0, pan: 0.0 })
	low_dot = List.any(
		Trace.series(m, GateKit.measure),
		|s| match s {
			Dots(d) => d.role == Fatigue
			_ => Bool.False
		},
	)
	Trace.wbal_low(m, Trace.geom(m, GateKit.measure)) == Err(OutOfView) and !low_dot
		and !(List.any(Trace.scene(m, GateKit.measure), |p| Str.ends_with(p.item.text, " kJ left")))
}

# With W' balance on and none known, nothing is drawn on the right axis:
# the key keeps its second item, "W' balance: not known" beside a gold
# dot, and under it the engine's reason splits at its "; " into two
# bullets in the prose face, why and then what would set it, the command
# in the data face; no text is gold, and the rows push the plot down. A
# ride the engine said nothing about draws nothing and says nothing.
expect {
	on = { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }
	known = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: on })
	gone = { ..known, trace: { ..known.trace, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "no fit stood before this ride; a marked test would set one (`stride test <id> cp3-12`)" } } }
	silent = { ..known, trace: { ..known.trace, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" } } }
	ss = Trace.series(gone, GateKit.measure)
	placed = Trace.scene(gone, GateKit.measure)
	keys = Trace.keys(gone, GateKit.measure)
	gold = List.any(
		ss,
		|s| match s {
			Dots(d) => d.role == Reward and d.pts == [Trace.key_dot_c((List.last(keys)) ?? { x: 0.0, text: "", role: Rug, beside: Bool.False, dot: Bool.False })]
			_ => Bool.False
		},
	)
	faces = |t| List.map(List.keep_if(placed, |p| p.item.text == t), |p| p.item.face)
	rows = Trace.note_rows(gone, GateKit.measure)
	!(Trace.wbal_drawn(gone)) and !(List.contains(List.map(ss, series_kind), "beside"))
		and List.map(keys, |k| k.text) == ["power (W, left)", "W′ balance: not known"] and gold
		and List.map(rows, row_texts) == [["No fit stood before this ride."], ["A marked test would set one,", "stride test <id> cp3-12"]]
		and List.all(rows, opens_bullet)
		and faces("No fit stood before this ride.") == [Prose] and faces("stride test <id> cp3-12") == [Data]
		and !(List.any(placed, |p| p.item.color == Theme.gold_c))
		and !(List.any(placed, |p| Str.ends_with(p.item.text, " kJ")))
		and (Trace.geom(gone, GateKit.measure)).top > (Trace.geom(known, GateKit.measure)).top
		and !(Trace.wbal_unknown(silent)) and List.is_empty(Trace.note_rows(silent, GateKit.measure)) and (Trace.geom(silent, GateKit.measure)).top == (Trace.geom(known, GateKit.measure)).top
		and !(Trace.wbal_unknown({ ..gone, trace: { ..gone.trace, layers: Bus.default_layers } }))
}

# a ride past its fit says so in the key, apart from one with no fit; its
# values and its command are in the data face
expect {
	m = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.True, why: GateTrace.past_reason } })
	rows = Trace.note_rows(m, GateKit.measure)
	data = |t| List.any(rows, |r| List.any(r.texts, |x| x.text == t and x.face == Data))
	List.map(Trace.keys(m, GateKit.measure), |k| k.text) == ["power (W, left)", "W′ balance: past the fit"]
		and Str.starts_with(BestsNote.said(List.take_first(rows, 1)), "This ride did 3.1 kJ more work")
		and data("3.1 kJ") and data("7.8 kJ") and data("stride test <id> cp3-12")
}

# a reason with no "; " is one bullet with its full stop, and a command
# with no room after its words takes a row of its own
expect {
	one = Trace.reason_bullets("this ride's watts are Strava's estimate")
	tight = Trace.reason_rows(GateKit.measure, "a test (`stride test <id> cp3-12`)", 60.0 + BestsNote.bullet_indent)
	one == ["This ride's watts are Strava's estimate."]
		and List.map(tight, row_texts) == [["A test,"], ["stride test <id> cp3-12"]]
		and List.map(tight, opens_bullet) == [Bool.True, Bool.False]
}

# the longest reason keeps each bullet to at most three rows at the
# narrowest window, the last cut with "..." when it runs past them
expect {
	m = GateTrace.traced(GateTrace.trace_model(GateKit.athlete_model(layer_athlete, { w: 432.0, h: 566.0 }), layer_athlete, 0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: GateTrace.long_wbal_reason } })
	rows = Trace.note_rows(m, GateKit.measure)
	List.len(List.keep_if(rows, opens_bullet)) == 2 and List.len(rows) <= 6
		and Str.starts_with(BestsNote.said(List.take_first(rows, 1)), "Fewer than two")
		and List.any(rows, |r| Str.ends_with(BestsNote.said([r]), "..."))
}

# The lowest point's label never sits on the power line: in every W'
# fixture at every size and in both faces, the label's box keeps off every
# drawn piece of power, and at home it is drawn. A power line that runs
# from zero to its peak at every sample crosses every spot beside the dot,
# so the label moves to the first row clear of it, over the peak.
expect {
	label_clear = |m, measure| {
		g = Trace.geom(m, measure)
		line = Trace.live_pieces(m, g)
		List.all(List.keep_if(Trace.scene(m, measure), |p| Str.ends_with(p.item.text, " kJ left")), |p| !(Trace.line_crosses(line, p.box)))
	}
	wbal = List.keep_if(GateTrace.trace_models, |f| Str.contains(f.name, "W′ balance"))
	home = GateTrace.traced(layer_model(0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True } })
	zigzag = { ..home, trace: { ..home.trace, samples: List.map_with_index(List.repeat({}, 800), |_u, i| if (i % 2 == 0) 0.0 else 300.0) } }
	labelled = |m| List.any(Trace.scene(m, GateKit.measure), |p| Str.ends_with(p.item.text, " kJ left"))
	!(List.is_empty(wbal))
		and List.all(wbal, |f| label_clear(f.model, GateKit.measure) and label_clear(f.model, GateKit.builtin_measure))
		and labelled(home) and label_clear(home, GateKit.measure)
		and label_clear(zigzag, GateKit.measure) and labelled(zigzag) and Trace.wbal_low(zigzag, Trace.geom(zigzag, GateKit.measure)).is_ok()
}

# a segment touches a box when it crosses it, ends in it or runs along
# its edge, and not when it passes beside it
expect {
	b = { x: 10.0, y: 10.0, w: 20.0, h: 10.0 }
	Trace.seg_hits({ x: 0.0, y: 15.0 }, { x: 40.0, y: 15.0 }, b)
		and Trace.seg_hits({ x: 15.0, y: 0.0 }, { x: 15.0, y: 12.0 }, b)
		and Trace.seg_hits({ x: 0.0, y: 10.0 }, { x: 40.0, y: 10.0 }, b)
		and !(Trace.seg_hits({ x: 0.0, y: 5.0 }, { x: 40.0, y: 5.0 }, b))
		and !(Trace.seg_hits({ x: 0.0, y: 0.0 }, { x: 9.0, y: 30.0 }, b))
}

# A command after a bullet's words starts one space past them, and at
# least the note's face_gap, even under a measure that leaves out a
# text's trailing space
expect {
	trimmed = |s, size, face| GateKit.measure(Str.trim_end(s), size, face)
	texts = List.join(List.map(Trace.reason_rows(trimmed, "would set one that does (`stride test <id> cp3-12`)", 1000.0), |r| r.texts))
	none = { text: "", face: Prose, size: 0.0, color: Theme.ink, x: 0.0, dy: 0.0 }
	words = (List.get(texts, 0)) ?? none
	cmd = (List.get(texts, 1)) ?? none
	gap = cmd.x - (words.x + trimmed(words.text, words.size, words.face))
	space = F32.max(BestsNote.face_gap, trimmed("x x", BestsNote.bullet_size, Prose) - 2.0 * trimmed("x", BestsNote.bullet_size, Prose))
	List.len(texts) == 2 and words.face == Prose and cmd.face == Data and gap >= BestsNote.face_gap and (gap - space).abs() < 0.01
}

# a note row's texts, and whether it opens a bullet: the dot on its first line
row_texts : BestsNote.Row -> List(Str)
row_texts = |r| List.map(r.texts, |t| t.text)

opens_bullet : BestsNote.Row -> Bool
opens_bullet = |r| !(List.is_empty(r.dots))

series_kind : Chart.Series -> Str
series_kind = |s|
	match s {
		Blocks(_) => "blocks"
		Line(_) => "line"
		Ghost(_) => "ghost"
		Beside(_) => "beside"
		_ => "other"
	}
