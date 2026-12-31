import core.Bus
import core.Cadence
import core.Laps
import core.Series
import core.Sports
import core.WorkShare
import core.WPrime
import BestsNote
import Chart
import Chrome
import Db
import GateKit
import Labels
import Marks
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

	# a pool swim's laps, each piece a swim of `m` metres or a rest of no
	# distance, `s` seconds long, laid end to end from the session's start
	laid : List({ m : F64, s : I64 }) -> List(Laps.Lap)
	laid = |ps|
		(
			List.fold_with_index(
				ps,
				{ out: [], t: 0 },
				|acc, p, i| { out: List.append(acc.out, { start_s: acc.t, elapsed_s: p.s, distance_m: p.m, start_index: U64.to_i64_wrap(i), end_index: U64.to_i64_wrap(i) + 1 }), t: acc.t + p.s },
			)
		).out

	# `n` swims of `m` metres in `s` seconds each, on `rest` seconds' rest
	reps : U64, F64, I64, I64 -> List({ m : F64, s : I64 })
	reps = |n, m, s, rest| List.drop_last(List.join(List.map(List.repeat({}, n), |_u| [{ m, s }, { m: 0.0, s: rest }])), 1)

	pause : I64 -> List({ m : F64, s : I64 })
	pause = |s| [{ m: 0.0, s }]

	# the swimmer's pool swim in a 25-yard pool: a 400 warm-up, 10 × 100 on
	# 15 s, 4 × 50 on uneven rests, a 200 cool-down
	pool_laps : Db.LapPanel
	pool_laps = {
		pool: "25 yd",
		rests: "laps",
		laps: laid(List.join([[{ m: 365.76, s: 380 }], pause(30), reps(10, 91.44, 88, 15), pause(60), [{ m: 45.72, s: 40 }, { m: 0.0, s: 20 }, { m: 45.72, s: 39 }, { m: 0.0, s: 35 }, { m: 45.72, s: 41 }, { m: 0.0, s: 25 }, { m: 45.72, s: 40 }], pause(60), [{ m: 182.88, s: 200 }]])),
	}

	# the easy swimmer's pool swim in a 25 m pool: a 200, 6 × 100 on long
	# uneven rests at the wall, 4 × 200 on 30 s, a 100
	easy_laps : Db.LapPanel
	easy_laps = {
		pool: "25 m",
		rests: "laps",
		laps: laid(List.join([[{ m: 200.0, s: 250 }], pause(45), [{ m: 100.0, s: 120 }, { m: 0.0, s: 47 }, { m: 100.0, s: 118 }, { m: 0.0, s: 60 }, { m: 100.0, s: 121 }, { m: 0.0, s: 197 }, { m: 100.0, s: 117 }, { m: 0.0, s: 50 }, { m: 100.0, s: 119 }, { m: 0.0, s: 47 }, { m: 100.0, s: 118 }], pause(90), reps(4, 200.0, 245, 30), pause(60), [{ m: 100.0, s: 125 }]])),
	}

	# a swim whose list runs past the card: a 400, 30 × 50, 20 × 100 and a
	# 200, each set on its own rest
	long_laps : Db.LapPanel
	long_laps = {
		pool: "25 m",
		rests: "laps",
		laps: laid(List.join([[{ m: 400.0, s: 420 }], pause(30), reps(30, 50.0, 45, 10), pause(60), reps(20, 100.0, 95, 15), pause(60), [{ m: 200.0, s: 230 }]])),
	}

	# the laps a pace swim of the athlete draws: the shape swimmers' pools,
	# a stream's rests for any other swimmer, none for another sport
	laps_of : GateKit.Athlete, Str, Str -> Db.LapPanel
	laps_of = |a, chan, sport|
		if chan != Db.pace_chan or Sports.canonical(sport) != "Swim" {
			Db.no_laps
		} else if a.name == "swimmer" {
			pool_laps
		} else if a.name == "easy swimmer" or a.name == "lap swimmer" {
			easy_laps
		} else {
			{ ..Db.no_laps, rests: "stream" }
		}

	# the seconds the laps span
	laps_dur : List(Laps.Lap) -> I64
	laps_dur = |laps| List.fold(laps, 0, |acc, l| I64.max(acc, l.start_s + l.elapsed_s))

	# A swim's samples read from its laps, as the window reads them
	# (Db.pace_line over Laps.speed_1s): 800 samples across the session,
	# each its lap's speed, nothing inside a rest.
	lap_samples : List(Laps.Lap) -> List(F32)
	lap_samples = |laps| {
		dur = I64.to_f32(laps_dur(laps))
		List.map_with_index(
			List.repeat({}, 800),
			|_u, i| {
				t = dur * U64.to_f32(i) / 799.0
				List.fold(laps, 0.0, |acc, l| if (!(Laps.is_rest(l)) and t >= I64.to_f32(l.start_s) and t <= I64.to_f32(l.start_s + l.elapsed_s)) F64.to_f32_wrap(l.distance_m / I64.to_f64(l.elapsed_s)) else acc)
			},
		)
	}

	# each lap as the engine's segment of it: a swim works, a rest recovers
	lap_segs : List(Laps.Lap) -> List(Db.Seg)
	lap_segs = |laps| List.map(laps, |l| { kind: if (Laps.is_rest(l)) "recovery" else "work", start_s: l.start_s, dur_s: l.elapsed_s })

	# the athlete's picker: one session per sport, the newest first
	picker_of : GateKit.Athlete -> List({ id : I64, day : Str, name : Str, sport : Str, chan : Str, word : Str })
	picker_of = |a| List.map_with_index(a.sports, |s, i| { id: 500 + U64.to_i64_wrap(i), day: "2026-11-${GateKit.two(12 - U64.to_i64_wrap(i))}", name: "Evening ${s.sport} session on the lakefront", sport: s.sport, chan: chan_of(s.sport), word: "" })

	# One trace per athlete, session and camera. `moved` 0 is the session at
	# home with every sport offered and the default layers; 1 zooms and pans
	# it, filters the picker to its sport, lays the athlete's next session
	# over it as a ghost and turns heart rate on beside power or pace, so
	# the toggles, the key and the heart-rate axis share the rows above and
	# beside the plot with everything else.
	trace_model : Ui.Model, GateKit.Athlete, U64, U64 -> Ui.Model
	trace_model = |base, a, sel, moved| {
		ids = picker_of(a)
		entry = (List.get(ids, sel)) ?? { id: 0, day: "", name: "", sport: "Ride", chan: Db.watts_chan, word: "" }
		ghost = (List.get(ids, (sel + 1) % List.len(ids))) ?? entry
		unit = Db.trace_unit(entry.chan, a.units, entry.sport)
		laps = laps_of(a, entry.chan, entry.sport)
		pool = !(List.is_empty(laps.laps))
		segs = if (pool) lap_segs(laps.laps) else if (entry.chan == Db.hr_chan) [] else [{ kind: "work", start_s: 600, dur_s: 480 }, { kind: "recovery", start_s: 1080, dur_s: 240 }, { kind: "work", start_s: 1320, dur_s: 480 }, { kind: "work", start_s: 2040, dur_s: 480 }]
		{
			..base,
			view: 2,
			trace: {
				..base.trace,
				ids: ids,
				sel: sel,
				day: entry.day,
				samples: if (pool) lap_samples(laps.laps) else samples_of(entry.sport),
				hr: if (entry.chan == Db.hr_chan) [] else List.map_with_index(List.repeat({}, 800), |_u, i| 110.0 + 50.0 * tri(i)),
				wbal: if (entry.chan == Db.watts_chan) wbal_line else { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" },
				layers: if (moved == 1) { blocks: Bool.True, hr: Bool.True, wbal: Bool.False } else Bus.default_layers,
				dur: if (pool) I64.to_f32(laps_dur(laps.laps)) else 3600.0,
				unit: unit,
				segs: segs,
				cadence: cad_fixture(entry.sport, segs),
				splits: if (entry.chan == Db.pace_chan) splits_of(a.units, entry.sport) else [],
				laps: laps,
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

	# A session's cadence as the trace keeps it: a ride at 88 rpm, a row at
	# 24 strokes a minute with 480 J a stroke, a run at 172 steps a minute,
	# each work block a little quicker than the one before; no cadence for
	# any other sport.
	cad_fixture : Str, List(Db.Seg) -> Db.Cad
	cad_fixture = |sport, segs| {
		count = Cadence.count_of(sport)
		base = if (count == Revolutions) 88.0 else if (count == Strokes) 24.0 else 172.0
		works = List.keep_if(segs, |s| s.kind == "work")
		if count == NotRead {
			Db.no_cad
		} else {
			{ count, session: { known: Bool.True, per_min: base, reason_code: "" }, stroke_j: if (count == Strokes) 480.0 else 0.0, stroke_known: count == Strokes, blocks: List.map_with_index(works, |_s, i| { known: Bool.True, per_min: base + 4.0 + U64.to_f64(i), reason_code: "" }) }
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
		# a pool swim drawn from its laps at home, zoomed and panned with a
		# ghost and heart rate on, and one whose list runs past its card
		pools = List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					home = pool_model(sz, 0)
					[
						{ name: "trace of a pool swim at home at ${GateKit.size_name(sz)}", model: home },
						{ name: "trace of a pool swim zoomed with a ghost at ${GateKit.size_name(sz)}", model: pool_model(sz, 1) },
						{ name: "trace of a pool swim with a long list at ${GateKit.size_name(sz)}", model: with_laps(home, long_laps) },
					]
				},
			),
		)
		List.join([sessions, blank, long, wbal, pools, work_models, many_blocks])
	}

	# a swimmer whose two pool swims are drawn from their laps
	pool_athlete : GateKit.Athlete
	pool_athlete = { name: "lap swimmer", units: Metric, sports: [{ sport: "Swim", sessions: 40 }, { sport: "Swim", sessions: 40 }] }

	pool_model : { w : F32, h : F32 }, U64 -> Ui.Model
	pool_model = |sz, moved| trace_model(GateKit.athlete_model(pool_athlete, sz), pool_athlete, 0, moved)

	# the model drawing other laps, its samples, segments and length theirs
	with_laps : Ui.Model, Db.LapPanel -> Ui.Model
	with_laps = |m, laps| traced(m, |t| { ..t, laps, samples: lap_samples(laps.laps), segs: lap_segs(laps.laps), dur: I64.to_f32(laps_dur(laps.laps)) })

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
	past_reason = WPrime.exceeded_reason(3100.0, 7800.0)

	long_wbal_reason : Str
	long_wbal_reason = "fewer than two of the 5-, 10- and 20-minute bests of the last 90 days were all-out by the heart rate over their own window (a 20-minute best with 5 minutes or more above zone 3, a 5- or 10-minute best with half of it in zone 5) or come from a session marked as a test, and a best without a heart rate counts only when marked, so they may be easy efforts or stretches of longer ones rather than limits; a 3-minute and a 12-minute all-out effort in one session would set one, counted by its heart rate or, without one, once marked as a test (`stride mark <id> cp3-12`)"

	# ── the work share ─────────────────────────────────────────────────────
	# A session's work share as the engine stores one, told: `work` of
	# `read` seconds working, its longest stretch, each give or take its
	# error, and the working stretches' speed or watts, 0 where unknown.
	told_work : Str, Str, { work : I64, read : I64, longest : I64, err : I64, longest_err : I64, speed : F64, watts : F64 } -> Db.Work
	told_work = |sport, place, t| { id: 0, day: "2026-11-10", sport, place, stored: { basis: "cadence", reason: "", share_known: Bool.True, working_s: t.work, resting_s: t.read - t.work, longest_s: t.longest, err_s: t.err, longest_err_s: t.longest_err, spacing_s: 12, speed: t.speed, speed_known: t.speed > 0.0, watts: t.watts, watts_known: t.watts > 0.0, hr: 0.0, hr_known: Bool.False } }

	# one read and its share not told, or not read at all, for `reason`
	reason_work : Str, Str, Str, I64 -> Db.Work
	reason_work = |sport, basis, reason, spacing| { id: 0, day: "2026-11-10", sport, place: "", stored: { basis, reason, share_known: Bool.False, working_s: 0, resting_s: 0, longest_s: 0, err_s: 0, longest_err_s: 0, spacing_s: spacing, speed: if (reason == "uncertain_speed") 1.9 else 0.0, speed_known: reason == "uncertain_speed", watts: 0.0, watts_known: Bool.False, hr: 0.0, hr_known: Bool.False } }

	# a run with no stream of its signal
	no_reading : Db.Work
	no_reading = reason_work("Run", "", "no_signal", 0)

	# The sessions the gate reads a work share on: a beginner's run/walk,
	# eight minutes running of thirty in Smart recording, a walk and a hike
	# on a phone, an open-water swim on a wrist's GPS, an indoor ride's
	# watts, an erg row, a beginner's jog at one pace speed cannot place, a
	# run whose samples lie too far apart for its stretches, a run with no
	# cadence or distance stream, and a lake swim too sparse to read.
	work_cases : List({ name : Str, sport : Str, work : Db.Work })
	work_cases = [
		{ name: "a run/walk", sport: "Run", work: told_work("Run", "", { work: 480, read: 1800, longest: 60, err: 160, longest_err: 38, speed: 2.3, watts: 0.0 }) },
		{ name: "a walk", sport: "Walk", work: told_work("Walk", "", { work: 2700, read: 2900, longest: 1500, err: 0, longest_err: 0, speed: 1.3, watts: 0.0 }) },
		{ name: "a hike", sport: "Walk", work: told_work("Hike", "", { work: 5205, read: 5400, longest: 2410, err: 0, longest_err: 0, speed: 1.1, watts: 0.0 }) },
		{ name: "an open-water swim", sport: "Swim", work: told_work("Swim", "", { work: 1750, read: 1800, longest: 1200, err: 40, longest_err: 150, speed: 0.8, watts: 0.0 }) },
		{ name: "an indoor ride", sport: "Ride", work: told_work("VirtualRide", "indoor", { work: 1700, read: 1800, longest: 1700, err: 0, longest_err: 0, speed: 0.0, watts: 95.0 }) },
		{ name: "an erg row", sport: "Rowing", work: told_work("Rowing", "", { work: 1500, read: 1800, longest: 900, err: 12, longest_err: 4, speed: 3.6, watts: 0.0 }) },
		{ name: "a jog at one pace", sport: "Run", work: reason_work("Run", "speed", "uncertain_speed", 12) },
		{ name: "a run in coarse samples", sport: "Run", work: reason_work("Run", "speed", "too_coarse", 20) },
		{ name: "a run with no signal", sport: "Run", work: reason_work("Run", "", "no_signal", 0) },
		{ name: "a lake swim too sparse", sport: "Swim", work: reason_work("Swim", "", "too_sparse", 150) },
	]

	# the case's session alone in the picker, at home or zoomed with a
	# ghost and heart rate on, its reading the one stored for it
	work_model : { w : F32, h : F32 }, { name : Str, sport : Str, work : Db.Work }, U64 -> Ui.Model
	work_model = |sz, c, moved| {
		a = { name: "work share", units: Metric, sports: [{ sport: c.sport, sessions: 40 }, { sport: c.sport, sessions: 40 }] }
		m = trace_model(GateKit.athlete_model(a, sz), a, 0, moved)
		id = (List.first(m.trace.ids)).map_ok(|e| e.id) ?? 0
		{ ..m, works: [{ ..c.work, id }] }
	}

	work_models : List({ name : Str, model : Ui.Model })
	work_models = List.join(List.map(GateKit.sizes, |sz| List.join(List.map(work_cases, |c| List.map([0.U64, 1], |moved| { name: "trace of ${c.name}${if (moved == 1) " zoomed with a ghost" else ""} at ${GateKit.size_name(sz)}", model: work_model(sz, c, moved) })))))

	# A beginner's run/walk of thirty running blocks, each with its steps a
	# minute, one of them without a rate, at every size, at home and zoomed
	# with a ghost: the blocks' rates read as their count and range.
	many_blocks : List({ name : Str, model : Ui.Model })
	many_blocks = {
		c = (List.first(work_cases)) ?? { name: "", sport: "Run", work: no_reading }
		thirty = List.map_with_index(List.repeat({}, 30), |_u, i| U64.to_i64_wrap(i))
		segs = List.join(List.map(thirty, |i| [{ kind: "work", start_s: 300 + i * 150, dur_s: 60 }, { kind: "recovery", start_s: 360 + i * 150, dur_s: 90 }]))
		rate = |i| if (i == 7) { known: Bool.False, per_min: 0.0, reason_code: "no_reading" } else { known: Bool.True, per_min: 158.0 + I64.to_f64(i % 7), reason_code: "" }
		cad = { count: Steps, session: { known: Bool.True, per_min: 149.0, reason_code: "" }, stroke_j: 0.0, stroke_known: Bool.False, blocks: List.map(thirty, rate) }
		List.join(List.map(GateKit.sizes, |sz| List.map([0.U64, 1], |moved| { name: "trace of a run/walk of thirty blocks${if (moved == 1) " zoomed with a ghost" else ""} at ${GateKit.size_name(sz)}", model: traced(work_model(sz, c, moved), |t| { ..t, segs, cadence: cad }) })))
	}

	# a lifting session beside its stored sets, with no reading
	lift_model : { w : F32, h : F32 } -> Ui.Model
	lift_model = |sz| {
		a = { name: "lifter", units: Metric, sports: [{ sport: "WeightTraining", sessions: 40 }, { sport: "Run", sessions: 40 }] }
		trace_model(GateKit.athlete_model(a, sz), a, 0, 0)
	}

	long_session_name : Str
	long_session_name = "120 min Two for One Power Zone Endurance with Christian and Matt on the Lakefront, then the Long Way Home Along the River Path Past the Harbour and Back Up the Hill to the Car Park"
}

# the session trace's gate: every session of every athlete at home and
# zoomed with a ghost, and the three blank plots, at every size, in the
# brand faces and in the built-in face, which runs wider; each model in
# the face it is measured in, as the window lays out what it measures
expect GateKit.failures(|m| GateKit.judge(Trace.owned(m, GateKit.measure), Trace.marks(m, GateKit.measure)), GateTrace.trace_models) == []
expect GateKit.failures(|m| GateKit.judge(Trace.owned(m, GateKit.builtin_measure), Trace.marks(m, GateKit.builtin_measure)), List.map(GateTrace.trace_models, |f| { ..f, model: GateKit.builtin_model(f.model) })) == []

# The trace's unit sits on its value axis's top tick: in both faces,
# wherever a trace draws its plot with value ticks, the top tick names the
# unit spaced after its value and is placed left of the plot, no other
# tick names it, and no label names the unit on its own; a plot too short
# to keep plot_least gives way, axes and all. The fixtures hold a pace
# trace.
expect {
	ok = |measure, models|
		List.all(
			List.keep_if(models, |f| !(List.is_empty(f.model.trace.samples)) and !(Trace.plot_gone(f.model, measure))),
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
	ok(GateKit.measure, GateTrace.trace_models) and ok(GateKit.builtin_measure, List.map(GateTrace.trace_models, |f| { ..f, model: GateKit.builtin_model(f.model) }))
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
		and List.any(Trace.scene(cmp, GateKit.measure), |p| Str.starts_with(p.item.text, "compare, power only: "))
}

# The heart-rate axis is at the plot's right while heart rate is drawn:
# round ticks over the trace's own beats, from its lowest rounded down to
# 25, the unit on the top one, each label starting right of the plot, and
# none while heart rate is off
expect {
	cmp = GateTrace.traced(layer_model(0, 1), |t| { ..t, hr: List.map_with_index(List.repeat({}, 800), |_u, i| 100.0 + U64.to_f32(i % 61)) })
	g = Trace.geom(cmp, GateKit.measure)
	ts = Trace.hr_ticks(cmp, g)
	placed = Trace.scene(cmp, GateKit.measure)
	right = List.keep_if(placed, |p| p.box.x >= g.left + g.pw)
	labels = List.map(ts, |t| t.label)
	top = (List.last(labels)) ?? ""
	List.len(labels) >= 2 and Str.ends_with(top, " bpm") and List.all(ts, |t| t.v > 100.0 and t.v < 176.0)
		and List.all(labels, |l| List.any(right, |p| p.item.text == l))
		and !(List.any(Trace.scene({ ..cmp, trace: { ..cmp.trace, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.False } } }, GateKit.measure), |p| p.item.text == top))
}

# the footer's hints, every layer's among them, fit the content's width at
# the default window in the brand face and the face the window falls back
# to, each hint its key and its words one space apart
expect {
	m0 = GateKit.athlete_model(layer_athlete, GateKit.default_size)
	List.all([GateKit.measure, GateKit.builtin_measure], |m| Chrome.foot_span(m, Chrome.foot_groups(Bool.False, m0.pane, m, Chrome.foot_room(m0.win), Trace.hint_text)) <= Chrome.foot_room(m0.win))
		and Str.contains(Trace.hint_text, "   B/H/W layers   ")
}

# The footer names a layer's key only while that layer's segment shows, so
# it offers no key the control does not: a ride with every layer names B,
# H and W, the same ride with no heart rate in its stream B and W, one with
# no block found H and W, a run, which has no W' balance, B and H, and a
# lifting session, whose trace is heart rate and which offers no layer,
# names none
expect {
	foot = |m| List.keep_if(List.map(Trace.scene(m, GateKit.measure), |p| p.item.text), |t| Str.ends_with(t, " layers") or Str.ends_with(t, " layer") or Str.starts_with(t, "[ / ]"))
	names = |m, k| List.any(foot(m), |t| Str.starts_with(t, "${k} layer"))
	ride = layer_model(0, 0)
	lift = layer_model(3, 0)
	names(ride, "B/H/W") and names({ ..ride, trace: { ..ride.trace, hr: [] } }, "B/W") and names({ ..ride, trace: { ..ride.trace, segs: [] } }, "H/W")
		and names(layer_model(2, 0), "B/H")
		and foot(lift) == ["[ / ] older/newer"] and !(List.any(foot(lift), |t| Str.contains(t, "layer")))
		and Str.contains(Trace.hint_for([WBal]), "   W layer   ")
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
	gone = { ..known, trace: { ..known.trace, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "no fit stood before this ride; a marked test would set one (`stride mark <id> cp3-12`)" } } }
	silent = { ..known, trace: { ..known.trace, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: "" } } }
	ss = Trace.series(gone, GateKit.measure)
	placed = Trace.scene(gone, GateKit.measure)
	keys = Trace.keys(gone, GateKit.measure)
	gold = List.any(
		ss,
		|s| match s {
			Dots(d) => d.role == Reward and d.pts == [Trace.key_dot_c((List.last(keys)) ?? { x: 0.0, text: "", role: Rug, beside: Bool.False, dot: Bool.False, square: Bool.False, y: 0.0 })]
			_ => Bool.False
		},
	)
	faces = |t| List.map(List.keep_if(placed, |p| p.item.text == t), |p| p.item.face)
	rows = Trace.note_rows(gone, GateKit.measure)
	!(Trace.wbal_drawn(gone)) and !(List.contains(List.map(ss, series_kind), "beside"))
		and List.map(keys, |k| k.text) == ["power (W, left)", "W′ balance: not known"] and gold
		and List.map(rows, row_texts) == [["No fit stood before this ride."], ["A marked test would set one, in a terminal:", "stride mark <id> cp3-12"]]
		and List.all(rows, opens_bullet)
		and faces("No fit stood before this ride.") == [Prose] and faces("stride mark <id> cp3-12") == [Data]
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
		and data("3.1 kJ") and data("7.8 kJ") and data("stride mark <id> cp3-12")
}

# a reason with no "; " is one bullet with its full stop, and a command
# with no room after its words takes a row of its own where the note holds
# it whole
expect {
	command = GateKit.measure("stride mark <id> cp3-12", BestsNote.bullet_size, Data)
	one = Trace.reason_bullets("this ride's watts are Strava's estimate")
	tight = Trace.reason_rows(GateKit.measure, "a test (`stride mark <id> cp3-12`)", command + 1.0 + BestsNote.bullet_indent)
	one == ["This ride's watts are Strava's estimate."]
		and List.map(tight, row_texts) == [["A test,"], ["stride mark <id> cp3-12"]]
		and List.map(tight, opens_bullet) == [Bool.True, Bool.False]
}

# the longest reason is written whole at the narrowest window, its two
# bullets wrapped, no row cut with three dots
expect {
	m = GateTrace.traced(GateTrace.trace_model(GateKit.athlete_model(layer_athlete, { w: 432.0, h: 566.0 }), layer_athlete, 0, 0), |t| { ..t, layers: { blocks: Bool.True, hr: Bool.False, wbal: Bool.True }, wbal: { line: [], w_prime_kj: 0.0, low_kj: 0.0, past: Bool.False, why: GateTrace.long_wbal_reason } })
	rows = Trace.note_rows(m, GateKit.measure)
	List.len(List.keep_if(rows, opens_bullet)) == 2
		and Str.starts_with(BestsNote.said(List.take_first(rows, 1)), "Fewer than two")
		and !(List.any(rows, |r| Str.ends_with(BestsNote.said([r]), "...")))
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
	texts = List.join(List.map(Trace.reason_rows(trimmed, "would set one that does (`stride mark <id> cp3-12`)", 1000.0), |r| r.texts))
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
		Repeats(_) => "repeats"
		_ => "other"
	}

# ── a pool swim drawn from its laps ──────────────────────────────────────
pool_home : Ui.Model
pool_home = GateTrace.pool_model(GateKit.default_size, 0)

repeat_boxes_of : List(Chart.Series) -> List(Labels.Rect)
repeat_boxes_of = |ss|
	List.join(
		List.keep_oks(
			ss,
			|s| match s {
				Repeats(r) => Ok(r.boxes)
				_ => Err(Other)
			},
		),
	)

lap_speed : Laps.Lap -> F32
lap_speed = |l| F64.to_f32_wrap(l.distance_m / I64.to_f64(l.elapsed_s))

# A pool swim drawn from its laps draws each repeat as a bar, one to a swim,
# rep_h tall and centred at its pace, inside the plot, in the swim's colour,
# and its rests as the gaps between them: no pace line, no blocks, and the
# blocks layer leaves the control and the footer
expect {
	m = pool_home
	g = Trace.geom(m, GateKit.measure)
	ss = Trace.series(m, GateKit.measure)
	kinds = List.map(ss, series_kind)
	boxes = repeat_boxes_of(ss)
	swims = List.keep_if(m.trace.laps.laps, |l| !(Laps.is_rest(l)))
	roles = List.keep_oks(
		ss,
		|s| match s {
			Repeats(r) => Ok(Chart.color(r.role))
			_ => Err(Other)
		},
	)
	foot = List.keep_if(List.map(Trace.scene(m, GateKit.measure), |p| p.item.text), |t| Str.starts_with(t, "[ / ]"))
	Trace.from_laps(m) and List.len(boxes) == List.len(swims) and List.len(swims) == 12
		and List.all(List.map2(boxes, swims, |b, l| (b.y + b.h / 2.0 - Trace.y_at(g, lap_speed(l))).abs() < 0.01 and b.h == Theme.rep_h and b.x >= g.left and b.x + b.w <= g.left + g.pw), |ok| ok)
		and List.all(List.map2(List.drop_last(boxes, 1), List.drop_first(boxes, 1), |a, b| b.x - (a.x + a.w) >= Theme.stack_gap - 0.01), |ok| ok)
		and roles == [Theme.sport_color("Swim")]
		and !(List.contains(kinds, "line")) and !(List.contains(kinds, "blocks"))
		and Trace.offered(m) == [HeartRate] and !(Trace.has_blocks(m))
		and List.len(foot) == 1 and Str.starts_with(Trace.hint_for([HeartRate]), (List.first(foot)) ?? "?") and !(List.any(foot, |t| Str.contains(t, "B/") or Str.contains(t, "   B  ")))
}

# a repeat narrower than its gap still draws rep_min wide: three 50s in a
# session of long rests, each a pixel or so of the plot
expect {
	laps = GateTrace.laid([{ m: 0.0, s: 9000 }, { m: 50.0, s: 60 }, { m: 0.0, s: 9000 }, { m: 50.0, s: 61 }, { m: 0.0, s: 9000 }, { m: 50.0, s: 60 }, { m: 0.0, s: 9000 }])
	m = GateTrace.with_laps(pool_home, { pool: "25 m", rests: "laps", laps })
	boxes = repeat_boxes_of(Trace.series(m, GateKit.measure))
	List.len(boxes) == 3 and List.all(boxes, |b| b.w == Theme.rep_min and b.h == Theme.rep_h)
}

# Each set is named above the plot under its bracket, in the tick type and
# the muted ink, centred over its span unless the plot's edge holds it in:
# the easy swimmer's four sets, in order, each bracket drawn with its name
expect {
	m = pool_home
	g = Trace.geom(m, GateKit.measure)
	marks = Trace.set_marks(m, g)
	names = Trace.set_names(m, GateKit.measure, g)
	placed = Trace.scene(m, GateKit.measure)
	brackets = List.keep_oks(
		Trace.series(m, GateKit.measure),
		|s| match s {
			Brackets(b) => Ok(b)
			_ => Err(Other)
		},
	)
	drawn = |n| List.count_if(placed, |p| p.item.text == n.name and p.item.color == Theme.ink_muted and p.item.size == Theme.tick_size and p.item.face == Data and (p.box.y - Trace.name_y(g, n.row)).abs() < 0.5 and p.box.y >= Trace.bracket_y(g) + Theme.bracket_h and p.box.y + p.box.h <= g.top) == 1
	List.map(marks, |sm| sm.name) == ["200 m", "6 × 100 m", "4 × 200 m", "100 m"]
		and List.len(names) == List.len(marks)
		and List.all(names, drawn)
		and brackets == [{ spans: List.map(marks, |sm| { x0: sm.x0, x1: sm.x1 }), y: Trace.bracket_y(g) }]
		and Trace.bracket_y(g) > Trace.row2_y(m) + 12.0
}

# On every pool swim at every size, beside the coach panel included, in
# both faces: every set in view is named, but for a sliver a zoom leaves
# at the plot's edge, and every bracket drawn carries its name, all names
# in one form, whole or short; a name stands centred over its span or
# against the plot's edge, inside the plot and above it, and no two names
# on a row come closer than the gap between them.
expect {
	pools = List.keep_if(GateTrace.trace_models, |f| Str.contains(f.name, "pool swim"))
	bad = |measure, f| {
		m = f.model
		g = Trace.geom(m, measure)
		marks = Trace.set_marks(m, g)
		names = Trace.set_names(m, measure, g)
		spans = List.keep_oks(
			Trace.series(m, measure),
			|s| match s {
				Brackets(b) => Ok(b.spans)
				_ => Err(Other)
			},
		)
		lo = g.left
		hi = g.left + g.pw
		left = |n| n.x - n.w / 2.0
		right = |n| n.x + n.w / 2.0
		centred = |n| (n.x - (n.x0 + n.x1) / 2.0).abs() < 0.5 or (left(n) - lo).abs() < 0.5 or (right(n) - hi).abs() < 0.5
		apart = List.all(names, |a| List.all(names, |b| a.x0 == b.x0 or a.row != b.row or right(a) + Trace.name_gap <= left(b) + 0.01 or right(b) + Trace.name_gap <= left(a) + 0.01))
		whole = List.all(names, |n| List.any(marks, |sm| sm.x0 == n.x0 and sm.name == n.name))
		short = List.all(names, |n| List.any(marks, |sm| sm.x0 == n.x0 and Trace.short_name(sm.name) == n.name))
		# a zoomed swim may show a sliver of a set too narrow for any name
		all_named = Str.contains(f.name, "zoomed") or List.len(names) == List.len(marks)
		ok = all_named
			and spans == [List.map(names, |n| { x0: n.x0, x1: n.x1 })]
			and List.all(names, |n| centred(n) and left(n) >= lo - 0.01 and right(n) <= hi + 0.01 and Trace.name_y(g, n.row) + Theme.tick_size <= g.top)
			and apart and (whole or short)
		if (ok) [] else ["${f.name}: ${Str.join_with(List.map(names, |n| n.name), ", ")} over ${U64.to_str(List.len(marks))} sets"]
	}
	List.join(List.map(pools, |f| bad(GateKit.measure, f))) == [] and List.join(List.map(pools, |f| bad(GateKit.builtin_measure, { ..f, model: GateKit.builtin_model(f.model) }))) == []
}

# Zoomed and panned, each name stays over what shows of its set, every
# span inside the plot, and a set out of view draws no name and no
# bracket; panned to the end, only the last sets are named
expect {
	at = |zoom, pan| GateTrace.traced(pool_home, |t| { ..t, zoom, pan })
	ok = |m| {
		g = Trace.geom(m, GateKit.measure)
		marks = Trace.set_marks(m, g)
		placed = Trace.scene(m, GateKit.measure)
		List.all(marks, |sm| sm.x0 >= g.left and sm.x1 <= g.left + g.pw and sm.x1 > sm.x0)
			and List.all(Trace.set_names(m, GateKit.measure, g), |n| List.any(marks, |sm| sm.x0 == n.x0 and sm.x1 == n.x1 and n.x - n.w / 2.0 < sm.x1 and n.x + n.w / 2.0 > sm.x0) and List.any(placed, |p| p.item.text == n.name))
	}
	early = at(4.0, 0.0)
	late = at(4.0, 0.75)
	names = |m| List.map(Trace.set_marks(m, Trace.geom(m, GateKit.measure)), |sm| sm.name)
	ok(early) and ok(late) and ok(at(2.5, 0.2))
		and names(early) == ["200 m", "6 × 100 m"]
		and !(List.contains(names(late), "200 m")) and List.contains(names(late), "100 m")
}

# With heart rate on, its line runs over the bars on its own axis, and the
# key names both, the bars by a key square
expect {
	m = GateTrace.traced(pool_home, |t| { ..t, layers: { blocks: Bool.True, hr: Bool.True, wbal: Bool.False } })
	ss = Trace.series(m, GateKit.measure)
	kinds = List.map(ss, series_kind)
	at = |k| List.fold_with_index(kinds, 1000, |acc, x, i| if (x == k and i < acc) i else acc)
	keys = Trace.keys(m, GateKit.measure)
	first = (List.first(keys)) ?? { x: 0.0, text: "", role: Rug, beside: Bool.False, dot: Bool.False, square: Bool.False, y: 0.0 }
	squares = List.keep_oks(
		ss,
		|s| match s {
			Swatch(k) => Ok(k.box)
			_ => Err(Other)
		},
	)
	Trace.hr_drawn(m) and at("repeats") < at("beside")
		and List.map(keys, |k| k.text) == ["pace (min/100m, left)", "heart rate (bpm, right)"]
		and first.square and squares == [Trace.key_box(first)]
		and List.any(Trace.scene(m, GateKit.measure), |p| p.item.text == first.text and p.box.x == Trace.text_x(first)) and Trace.text_x(first) > Trace.key_box(first).x + Trace.key_box(first).w
}

# The list names each set with its rest and its paces and says what the
# paces are per on its last line; a list past its card holds back whole
# sets and counts them on a line before that one
expect {
	col = |m| List.keep_if(Trace.scene(m, GateKit.measure), |p| Labels.inside(p.box, Trace.column_box(m, GateKit.measure)))
	long = GateTrace.with_laps(pool_home, GateTrace.long_laps)
	last = |m| (List.first(List.keep_if(col(m), |p| List.all(col(m), |q| q.box.y <= p.box.y)))) ?? { box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, region: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, item: { text: "", size: 0.0, color: Theme.ink, face: Data, prep: Fresh } }
	Trace.column_lines(pool_home) == ["laps (pool 25 m)", "200 m  2:05", "rest 0:45", "6 × 100 m  rest 0:47-3:17", "2:00  1:58  2:01  1:57  1:59", "1:58", "rest 1:30", "4 × 200 m  rest 0:30", "2:03  2:03  2:03  2:03", "rest 1:00", "100 m  2:05", "pace per 100 m"]
		and (last(pool_home)).item.text == "pace per 100 m" and (last(long)).item.text == "pace per 100 m"
		and List.any(col(long), |p| p.item.text == "2 more sets below")
		and !(List.any(col(pool_home), |p| Str.contains(p.item.text, "more")))
}

# ── the work share ──────────────────────────────────────────────────────
# A told share reads as `stride activity` begins its work line: the share,
# give or take its error, what the work was called and its working time of
# the time read, its longest continuous stretch, and the working stretches'
# pace or a ride's watts, the same phrases (core WorkShare). At every size,
# at home and zoomed with a ghost, the share is in the bright ink and the
# rest in the muted, every phrase is drawn whole or wrapped at its words,
# and every row stands inside the trace's card, under the key's row and
# above the comparison row and the plot.
expect List.all(
	List.keep_if(GateTrace.work_models, |f| Trace.work_shown(f.model).map_ok(|w| w.view.share_known) ?? Bool.False),
	|f| {
		m = f.model
		w = (Trace.work_shown(m)) ?? { sport: "", view: WorkShare.view(GateTrace.no_reading.stored) }
		parts = Trace.work_parts(m.units, w.sport, w.view)
		pieces = Trace.work_pieces(m, GateKit.measure)
		words = |s| List.keep_if(Str.split_on(s, " "), |x| x != "" and x != "·" and x != "-")
		card = Marks.room(Trace.chart_box(m, GateKit.measure))
		g = Trace.geom(m, GateKit.measure)
		texts = List.keep_if(Trace.scene(m, GateKit.measure), |p| List.any(pieces, |pc| pc.text == p.item.text))
		said = Str.join_with(WorkShare.parts(m.units, w.sport, w.view), " - ")
		List.len(parts) >= 2
			and Str.starts_with(said, Str.join_with(parts, " - "))
			and words(Str.join_with(List.map(pieces, |p| p.text), " ")) == words(Str.join_with(parts, " "))
			and List.len(texts) == List.len(pieces)
			and List.all(texts, |p| p.box.x >= card.x - 0.5 and p.box.x + p.box.w <= card.x + card.w + 0.5 and p.box.y >= Trace.work_top(m) - 0.5 and p.box.y + p.box.h <= Trace.row2_at(m, GateKit.measure) and p.box.y + p.box.h <= g.top)
			and List.all(pieces, |p| p.lead == Str.contains(WorkShare.share_text(w.sport, w.view), Str.drop_prefix(p.text, "- ")))
			and List.all(texts, |p| p.item.color == (if (List.any(pieces, |pc| pc.lead and pc.text == p.item.text)) Theme.ink else Theme.ink_muted))
	},
)

# The beginner's run/walk reads its share running and its longest run in
# the engine's words, at the default size, on one row.
expect {
	c = (List.first(GateTrace.work_cases)) ?? { name: "", sport: "Run", work: GateTrace.no_reading }
	m = GateTrace.work_model(GateKit.default_size, c, 0)
	pace = WorkShare.pace_text(Metric, "Run", WorkShare.view(c.work.stored))
	List.map(Trace.work_pieces(m, GateKit.measure), |p| p.text) == ["27% ± 9 running (8:00 of 30:00)", "- longest continuous 1:00 ± 0:38", "- ${pace}"]
		and Str.starts_with(pace, "pace 7:15")
		and List.all(Trace.work_pieces(m, GateKit.measure), |p| p.row == 0)
}

# A ride's cadence, a row's stroke rate and a run's steps stand on rows of
# their own under the work share's rows or note, in the words of `stride
# activity`'s cadence line: at every size, at home and zoomed with a
# ghost, the rate while moving in the bright ink and the rest in the
# muted, every phrase drawn whole or wrapped at its words, and every row
# inside the trace's card, under the work share's rows and above the
# comparison row and the plot.
expect {
	shown = List.keep_if(List.concat(GateTrace.work_models, GateTrace.trace_models), |f| !(List.is_empty(Trace.cadence_parts(f.model))))
	List.len(shown) >= 3 * List.len(GateKit.sizes) and List.all(
		shown,
		|f| {
			m = f.model
			parts = Trace.cadence_parts(m)
			pieces = Trace.cadence_pieces(m, GateKit.measure)
			words = |s| List.keep_if(Str.split_on(s, " "), |x| x != "" and x != "·" and x != "-")
			card = Marks.room(Trace.chart_box(m, GateKit.measure))
			g = Trace.geom(m, GateKit.measure)
			top = Trace.cadence_top(m, GateKit.measure)
			texts = List.keep_if(Trace.scene(m, GateKit.measure), |p| List.any(pieces, |pc| pc.text == p.item.text))
			words(Str.join_with(List.map(pieces, |p| p.text), " ")) == words(Str.join_with(parts, " "))
				and List.len(texts) == List.len(pieces)
				and List.all(texts, |p| p.box.x >= card.x - 0.5 and p.box.x + p.box.w <= card.x + card.w + 0.5 and p.box.y >= top - 0.5 and p.box.y + p.box.h <= Trace.row2_at(m, GateKit.measure) and p.box.y + p.box.h <= g.top)
				and List.all(texts, |p| p.item.color == (if (List.any(pieces, |pc| pc.lead and pc.text == p.item.text)) Theme.ink else Theme.ink_muted))
		},
	)
}

# A run/walk of thirty blocks gives their count and range on the cadence
# row, a block without a rate left out of the range, and at every size its
# cadence takes no more rows than the same run/walk's with seven blocks:
# two phrases, each wrapped onto a second row at most where the card is
# narrow, whatever the count.
expect {
	rows = |m| (List.last(Trace.cadence_pieces(m, GateKit.measure))).map_ok(|p| p.row + 1) ?? 0
	seven = |m| GateTrace.traced(m, |t| { ..t, cadence: { ..t.cadence, blocks: List.take_first(t.cadence.blocks, 7) } })
	counts = List.map(GateTrace.many_blocks, |f| (rows(f.model), rows(seven(f.model))))
	first = (List.first(GateTrace.many_blocks)).map_ok(|f| Trace.cadence_parts(f.model)) ?? []
	List.all(counts, |(n, s)| n >= 1 and n <= 4 and n == s) and first == ["cadence 149 steps/min while moving", "30 work blocks, 158 to 164 steps/min"]
}

# An erg row reads its stroke rate, its work a stroke and each work
# block's rate in the engine's words, under its work share; the same row
# with no cadence recorded has no cadence rows and gives the comparison
# row back their room.
expect {
	c = (List.first(List.keep_if(GateTrace.work_cases, |w| w.name == "an erg row"))) ?? { name: "", sport: "Rowing", work: GateTrace.no_reading }
	m = GateTrace.work_model(GateKit.default_size, c, 0)
	bare = GateTrace.traced(m, |t| { ..t, cadence: Db.no_cad })
	Trace.cadence_parts(m) == ["stroke rate 24 strokes/min while rowing", "480 J of work a stroke", "work blocks 28 · 29 · 30 strokes/min"]
		and Trace.cadence_top(m, GateKit.measure) > Trace.work_top(m)
		and List.is_empty(Trace.cadence_parts(bare))
		and Trace.row2_at(bare, GateKit.measure) < Trace.row2_at(m, GateKit.measure)
		and Trace.cadence_top(bare, GateKit.measure) == Trace.cadence_top(m, GateKit.measure)
}

# A session whose share is not told, or that was not read, says why as a
# note: its status behind the gold dot and the engine's reason as its
# bullet, at every size, and writes no percent: never a measured-looking
# 0% or 100%. A lifting session, which the reader does not read, has no
# rows, and its exercises line stands as before.
expect {
	untold = List.keep_if(GateTrace.work_models, |f| !(Trace.work_shown(f.model).map_ok(|w| w.view.share_known) ?? Bool.True))
	notes = List.all(
		untold,
		|f| {
			m = f.model
			texts = List.map(Trace.scene(m, GateKit.measure), |p| p.item.text)
			placed = Trace.work_note_placed(m, GateKit.measure)
			g = Trace.geom(m, GateKit.measure)
			match Trace.work_note(m) {
				Ok(n) =>
					Str.ends_with(n.status, ": can't tell")
						and n.tone == Attention
						and List.any(texts, |t| Str.ends_with(t, ": can't tell"))
						and List.is_empty(Trace.work_pieces(m, GateKit.measure))
						and !(List.any(texts, |t| Str.contains(t, "%")))
						and List.all(placed, |p| p.y + p.row.h <= g.top)

				Err(_) => Bool.False
			}
		},
	)
	lift = List.all(
		GateKit.sizes,
		|sz| {
			m = GateTrace.lift_model(sz)
			Trace.work_room(m, GateKit.measure) == 0.0 and Trace.work_note(m) == Err(NoNote) and !(Str.is_empty(Trace.lift_line(m)))
		},
	)
	sparse = GateTrace.work_model(GateKit.default_size, { name: "", sport: "Swim", work: GateTrace.reason_work("Swim", "", "too_sparse", 150) }, 0)
	List.len(untold) >= 8 * List.len(GateKit.sizes) and notes and lift
		and (Trace.work_note(sparse)).map_ok(|n| n.bullets) == Ok(["The recording's points are too far apart to read."])
}
