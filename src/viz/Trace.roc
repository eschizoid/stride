import rr.Draw
import core.Bus
import core.Cadence
import core.Fmt
import core.Laps
import core.Series
import core.Sports
import core.Say
import core.Units
import core.WorkShare
import BestsNote
import Chart
import Chrome
import Db
import DisplayScale
import Labels
import Marks
import Scene
import Scroll
import Segmented
import Theme
import Ui
import Wrap

Trace :: [].{
	# The y grid step for a plot whose ceiling is `hi`: enough rules to read a
	# level off the trace, few enough that the labels do not collide. It comes
	# from the ceiling rather than being fixed per unit, because watts and
	# heart rate span different ranges on the same axis.
	y_step : F32 -> F32
	y_step = |hi|
		if (hi <= 60.0) (10.0)
		else if (hi <= 150.0) (25.0)
		else if (hi <= 300.0) (50.0)
		else if (hi <= 600.0) (100.0)
		else if (hi <= 1500.0) (250.0)
		else 500.0

	# A pace trace is drawn in pace, seconds per the distance its axis
	# names, on Chart's pace axis: round paces evenly spaced, the fastest
	# at the top. That distance is 100 m on a swim's axis, 500 m on the
	# erg's, and the athlete's kilometre or mile otherwise. A watch's GPS
	# distance moves in steps of a few metres, so one second's speed swings
	# between nothing and twice the pace held; the line is Db.pace_line's,
	# each second the mean over ten of the stream's own distance moves,
	# about half a minute on a watch and ten seconds on an erg. Splits and
	# every number read the stream itself.
	pace_dist : Str, [Metric, Imperial] -> F32
	pace_dist = |unit, units| {
		m = fixed_pace_m(unit)
		# F64 reaches F32 through whole millimetres
		if (m != 0) (I64.to_f32(m)) else I64.to_f32(F64.round_to_i64_try(Units.split_len(units) * 1000.0) ?? 0) / 1000.0
	}

	# the metres a fixed-distance pace axis counts per unit (100 for "min/100m",
	# 500 for "min/500m"), 0 on the athlete's kilometre or mile axis
	fixed_pace_m : Str -> I64
	fixed_pace_m = |unit|
		List.fold(["Swim", "Rowing"], 0, |acc, fam| if (unit == Str.concat("min", Sports.pace_unit(fam).label)) Sports.pace_unit(fam).dist_m else acc)

	expect fixed_pace_m(Db.swim_pace_unit) == 100 and fixed_pace_m("min/500m") == 500 and fixed_pace_m(Units.pace_unit(Metric)) == 0
	expect pace_dist(Db.swim_pace_unit, Imperial) == 100.0 and pace_dist("min/500m", Metric) == 500.0 and pace_dist(Units.pace_unit(Metric), Metric) == 1000.0 and (pace_dist(Units.pace_unit(Imperial), Imperial) - 1609.344).abs() < 0.01

	# one split's pace on the trace's own axis, and the distance its header
	# names: a 100 m swim split reads per 100 m, a 500 m erg split per 500 m
	split_pace : Str, [Metric, Imperial], F64, I64 -> Str
	split_pace = |unit, units, distance_m, secs| {
		m = fixed_pace_m(unit)
		if (m == 0) (Units.pace_per_dist(units, distance_m, secs))
		else if (distance_m <= 0.0 or secs <= 0) "-"
		else Fmt.pace(I64.to_f64(secs) * I64.to_f64(m) / distance_m)
	}

	split_head : Str, [Metric, Imperial] -> Str
	split_head = |unit, units| {
		m = fixed_pace_m(unit)
		if (m == 0) "splits (${Units.dist_unit(units)})" else "splits (${I64.to_str(m)} m)"
	}

	expect split_pace(Db.swim_pace_unit, Metric, 100.0, 104) == "1:44" and split_pace("min/500m", Metric, 500.0, 118) == "1:58" and split_pace(Units.pace_unit(Metric), Metric, 1000.0, 300) == "5:00"
	expect split_head(Db.swim_pace_unit, Imperial) == "splits (100 m)" and split_head(Units.pace_unit(Imperial), Imperial) == "splits (mi)"

	# the pace channel is recognized by its unit label - the one channel
	# whose unit begins "min/" in either unit culture
	pace_axis : Str -> Bool
	pace_axis = |unit| Str.starts_with(unit, "min/")

	# tested against the REAL labels the channel carries, so the predicate
	# cannot drift from what Units actually emits
	expect pace_axis(Units.pace_unit(Metric)) and pace_axis(Units.pace_unit(Imperial))
	expect !pace_axis("W") and !pace_axis("bpm")

	# The x grid step in SECONDS. The visible span is the session divided by
	# the zoom, so zooming in earns finer ticks instead of holding the
	# whole-session spacing and labelling nothing.
	x_step : F32, F32 -> F32
	x_step = |dur, zoom| {
		vis = if (zoom > 0.0) (dur / zoom) else dur
		if (vis <= 120.0) (15.0)
		else if (vis <= 300.0) (30.0)
		else if (vis <= 900.0) (60.0)
		else if (vis <= 1800.0) (300.0)
		else if (vis <= 5400.0) (600.0)
		else 1800.0
	}

	# Elapsed seconds as m:ss, and h:mm:ss from an hour, the way the header
	# writes a session's time: the axis reads as a clock, which is how a
	# session is remembered, rather than as a sample count.
	fmt_clock : F32 -> Str
	fmt_clock = |s| {
		t = match F32.round_to_u64_try(F32.max(s, 0.0)) {
			Ok(v) => v
			Err(_) => 0.U64
		}
		ss = t % 60
		two = |n| "${if (n < 10) "0" else ""}${U64.to_str(n)}"
		if (t >= 3600) "${U64.to_str(t // 3600)}:${two((t // 60) % 60)}:${two(ss)}" else "${U64.to_str(t // 60)}:${two(ss)}"
	}

	expect {
		# a ride peaking near 500W and a strength session's heart rate land on
		# different steps from the same function
		y_step(550.0) == 100.0
			and y_step(198.0) == 50.0
			and y_step(40.0) == 10.0
			and y_step(3000.0) == 500.0
	}

	expect {
		# a 45-minute session unzoomed gets 10-minute ticks. At 10x the visible
		# span is 270s, which earns 30s ticks — the step follows what is ON
		# SCREEN, not the session length
		x_step(2700.0, 1.0) == 600.0
			and x_step(2700.0, 2.0) == 300.0
			and x_step(2700.0, 10.0) == 30.0
			# a zoom of zero cannot divide: the whole session stands in
			and x_step(2700.0, 0.0) == 600.0
	}

	expect {
		fmt_clock(0.0) == "0:00"
			and fmt_clock(600.0) == "10:00"
			and fmt_clock(65.0) == "1:05"
			# from an hour, hours as the header writes them: 90:00 is 1:30:00
			and fmt_clock(3600.0) == "1:00:00" and fmt_clock(5400.0) == "1:30:00" and fmt_clock(4499.0) == "1:14:59" and fmt_clock(3599.0) == "59:59"
			# a negative never reaches the axis, but it must not underflow U64
			and fmt_clock(-5.0) == "0:00"
	}

	# the sessions strength_sets can hold rows for: the WeightTraining family
	# (Sports.canonical), the gate the engine's rebuild of strength_sets joins
	# on through activity_family_month
	strength_session : Str -> Bool
	strength_session = |sport| Sports.canonical(sport) == "WeightTraining"

	# what a lifting session's sets say when there are none: text in the
	# description that no adapter read, or nothing logged at all
	no_sets_note : Bool -> Str
	no_sets_note = |pasted| if (pasted) "no sets read - the description holds text no adapter parsed" else "no sets logged"

	# whether the selected session is a lifting one
	lifting_shown : Ui.Model -> Bool
	lifting_shown = |model| match List.get(model.trace.ids, model.trace.sel) {
		Ok(te) => strength_session(te.sport)
		Err(_) => Bool.False
	}

	# A lifting session's sets carry no times, so no heart-rate spike can be
	# tied to a lift, and the lifts tab lists them. The trace gives its
	# chart the card's whole width, and one line on the card's first row
	# counts the exercises logged and points to that tab, or says which
	# absence it is.
	exercises_text : Db.StrengthLog -> Str
	exercises_text = |log|
		if List.is_empty(log.rows) {
			no_sets_note(log.pasted)
		} else {
			n = List.len(List.fold(log.rows, [], |seen, r| if (List.contains(seen, r.exercise)) seen else List.append(seen, r.exercise)))
			"${U64.to_str(n)} ${if (n == 1) "exercise" else "exercises"} - sets on the lifts tab"
		}

	# the line for the session on screen, empty unless it is a lifting one
	lift_line : Ui.Model -> Str
	lift_line = |model| if (lifting_shown(model)) exercises_text(model.trace.sets) else ""

	# ── how much of the session was work ─────────────────────────────────
	# The session's work share as `stride activity` states it (core
	# WorkShare), on rows of its own in the trace's card under the key and
	# the picker row, the comparison row and the plot after them. A told
	# share reads its share of the session, give or take its error, what
	# the work was called and its working time of the time read, in the
	# bright ink, then its longest continuous stretch and the working
	# stretches' pace, or a ride's watts, in the muted ink, each phrase
	# after the one before it, a row further down where the row has no
	# room for it. A session whose share is not told, or that was not read,
	# says why as every note on a missing number does (BestsNote): a status
	# behind the gold dot, the engine's reason as its bullet. A session the
	# reader does not read, lifting among them, or one with no reading
	# stored, has no rows.
	work_shown : Ui.Model -> Try({ sport : Str, view : WorkShare.View }, [NoReading])
	work_shown = |model|
		match List.get(model.trace.ids, model.trace.sel) {
			Ok(te) => Db.work_of(model.works, te.id).map_ok(|w| { sport: w.sport, view: WorkShare.view(w.stored) })
			Err(_) => Err(NoReading)
		}

	# the told share's phrases, the share first
	work_parts : [Metric, Imperial], Str, WorkShare.View -> List(Str)
	work_parts = |units, sport, w|
		if (w.share_known) List.keep_if([WorkShare.share_text(sport, w), WorkShare.longest_text(w), WorkShare.pace_text(units, sport, w), WorkShare.watts_text(w)], |p| !(Str.is_empty(p))) else []

	work_size : F32
	work_size = 13.0

	work_pitch : F32
	work_pitch = 18.0

	# One phrase as the rows lay it: its text, " - " before it where it
	# follows another on its row, its x from the rows' left edge, its row,
	# and whether it is the share.
	WorkPiece : { text : Str, dx : F32, row : U64, lead : Bool }

	# The phrases laid out in rows `room` wide, each after the one before it
	# on its row, or at the start of the next row where it does not fit; a
	# phrase wider than a whole row takes rows of its own, wrapped at its
	# words.
	work_flow : List(Str), F32, (Str -> F32) -> List(WorkPiece)
	work_flow = |parts, room, width| {
		gap = width(" ")
		(
			List.fold_with_index(
				parts,
				{ row: 0.U64, x: 0.0, out: [] },
				|st, part, i| {
					lead = i == 0
					after = "- ${part}"
					if st.x > 0.0 and st.x + gap + width(after) <= room {
						{ row: st.row, x: st.x + gap + width(after), out: List.append(st.out, { text: after, dx: st.x + gap, row: st.row, lead }) }
					} else {
						start = if (st.x > 0.0) st.row + 1 else st.row
						lines = if (width(part) <= room) [part] else Wrap.to_width(part, room, width)
						n = List.len(lines)
						placed = List.map_with_index(lines, |l, k| { text: l, dx: 0.0, row: start + k, lead })
						{ row: start + (if (n > 0) n - 1 else 0), x: (List.last(lines)).map_ok(width) ?? 0.0, out: List.concat(st.out, placed) }
					}
				},
			)
		).out
	}

	# the told share's phrases laid out in the trace's card
	work_pieces : Ui.Model, Scene.Measure -> List(WorkPiece)
	work_pieces = |model, measure|
		match work_shown(model) {
			Ok(w) => work_flow(work_parts(model.units, w.sport, w.view), (Marks.room(chart_box(model, measure))).w, |s| measure(s, work_size, Data))
			Err(_) => []
		}

	# A session whose share stride can't tell as a note: its status the
	# engine's words before their first " - ", as "Running or walking: can't
	# tell", and its bullet the cause after them.
	work_note : Ui.Model -> Try(BestsNote.Note, [NoNote])
	work_note = |model|
		match work_shown(model) {
			Ok(w) if !(w.view.share_known) => {
				why = WorkShare.reason_text(w.sport, w.view)
				match Str.split_first(why, " - ") {
					Ok(s) => Ok({ status: BestsNote.raised(s.before), tone: Attention, bullets: [BestsNote.sentence(s.after)], data: "" })
					Err(_) => Err(NoNote)
				}
			}
			_ => Err(NoNote)
		}

	work_note_rows : Ui.Model, Scene.Measure -> List(BestsNote.Row)
	work_note_rows = |model, measure|
		match work_note(model) {
			Ok(n) => BestsNote.rows(measure, n, (Marks.room(chart_box(model, measure))).w, All)
			Err(_) => []
		}

	# where the rows start: the row under the key and the picker row
	work_top : Ui.Model -> F32
	work_top = |model| row2_y(model)

	# the note's rows at the y each is drawn at
	work_note_placed : Ui.Model, Scene.Measure -> List(BestsNote.Placed)
	work_note_placed = |model, measure| (List.fold(work_note_rows(model, measure), { y: work_top(model), out: [] }, |acc, r| { y: acc.y + r.h, out: List.append(acc.out, { row: r, y: acc.y }) })).out

	# the rows a flow of phrases takes, in points
	flow_h : List(WorkPiece) -> F32
	flow_h = |laid| (List.last(laid)).map_ok(|p| U64.to_f32(p.row + 1) * work_pitch) ?? 0.0

	# ── the session's cadence ────────────────────────────────────────────
	# A session's cadence, stroke rate or steps (core Cadence) on rows of
	# its own under the work share's rows, in the words of `stride
	# activity`'s cadence line: the rate while moving in the bright ink,
	# then a row's work a stroke and the work blocks' rates in the muted
	# ink, each phrase after the one before it as the work share's are. The
	# blocks' rates are listed in order up to a few blocks and past that
	# given as their count and range (Cadence.blocks_text), so a run/walk of
	# thirty blocks takes no more rows than one of seven. A session whose
	# recording carries no cadence, a sport with none, and a trace with no
	# session on it have no rows; the CLI says which absence a session's is.
	cadence_parts : Ui.Model -> List(Str)
	cadence_parts = |model| {
		c = model.trace.cadence
		if c.session.known and List.get(model.trace.ids, model.trace.sel).is_ok() {
			stroke = if (c.stroke_known) [Cadence.stroke_text(c.stroke_j)] else []
			blocks = Cadence.blocks_text(c.count, c.blocks)
			List.join([[Cadence.rate_phrase(c.count, c.session)], stroke, if (Str.is_empty(blocks)) [] else [blocks]])
		} else {
			[]
		}
	}

	cadence_pieces : Ui.Model, Scene.Measure -> List(WorkPiece)
	cadence_pieces = |model, measure| work_flow(cadence_parts(model), (Marks.room(chart_box(model, measure))).w, |s| measure(s, work_size, Data))

	# where the cadence rows start: under the work share's rows or its note
	cadence_top : Ui.Model, Scene.Measure -> F32
	cadence_top = |model, measure| work_top(model) + flow_h(work_pieces(model, measure)) + List.fold(work_note_rows(model, measure), 0.0, |acc, r| acc + r.h)

	# the room the rows take, the comparison row and the plot pushed down
	# by it: a told share's rows, or the note's, the cadence's rows and a
	# gap under them
	work_room : Ui.Model, Scene.Measure -> F32
	work_room = |model, measure| {
		h = cadence_top(model, measure) - work_top(model) + flow_h(cadence_pieces(model, measure))
		if (h > 0.0) h + work_gap else 0.0
	}

	work_gap : F32
	work_gap = 6.0

	# the comparison row, under the work share's and the cadence's rows
	row2_at : Ui.Model, Scene.Measure -> F32
	row2_at = |model, measure| row2_y(model) + work_room(model, measure)

	# the told share's texts, the share in the bright ink and the rest in
	# the muted, a note's, and the cadence's under them
	work_texts : Ui.Model, Scene.Measure, Labels.Rect -> List(Labels.Label(Scene.Item))
	work_texts = |model, measure, chart|
		List.join([
			pieces_texts(measure, work_pieces(model, measure), work_top(model), chart),
			BestsNote.texts(measure, work_note_placed(model, measure), key_x0, chart),
			pieces_texts(measure, cadence_pieces(model, measure), cadence_top(model, measure), chart),
		])

	# a flow's phrases drawn from `top`, its lead in the bright ink and the
	# rest in the muted
	pieces_texts : Scene.Measure, List(WorkPiece), F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	pieces_texts = |measure, laid, top, chart| List.map(laid, |p| Scene.fixed(measure, Scene.data(p.text, work_size, if (p.lead) Theme.ink else Theme.ink_muted), { x: key_x0 + p.dx, y: top + U64.to_f32(p.row) * work_pitch, align: Left }, chart))

	# the splits a pace session's panel prints, at most 14
	# The splits the column shows: every row that fits the card whole, each
	# split_pitch below the one before, and where some do not, the rows that
	# fit above a line that counts the rest, more_gap under the last row.
	split_pitch : F32
	split_pitch = 16

	splits_fit : Ui.Model, Bool -> U64
	splits_fit = |model, counted| {
		top = row1_y(model) + 18.0
		bottom = cards_top(model) + cards_h(model) - Theme.card_pad - (if (counted) Scroll.more_gap + Scroll.more_size else 0.0)
		room = bottom - top - column_size
		if (room < 0.0) 0 else (F32.round_to_u64_try(F32.div_floor_by(room, split_pitch)) ?? 0) + 1
	}

	shown_splits : Ui.Model -> List(Series.Split)
	shown_splits = |model|
		if pace_axis(model.trace.unit) {
			all = model.trace.splits
			if (List.len(all) <= splits_fit(model, Bool.False)) all else List.take_first(all, splits_fit(model, Bool.True))
		} else {
			[]
		}

	# the line counting the splits the column leaves out, "" with none
	splits_more : Ui.Model -> Str
	splits_more = |model| {
		n = List.len(model.trace.splits) - List.len(shown_splits(model))
		if (pace_axis(model.trace.unit) and n > 0) Scroll.more_text(n, "below") else ""
	}

	split_row : Ui.Model, Series.Split -> Str
	split_row = |model, r| "${I64.to_str(r.n)}  ${split_pace(model.trace.unit, model.units, r.distance_m, r.elapsed_s)}"

	# A swim whose laps mark a rest lists its sets in the splits' place
	# (core Laps.sets), each a line with its name and the rest inside it,
	# "9 × 100 m  rest 0:15", then every repeat's pace in order on the
	# trace's axis, pace_row to a line; a set of one is one line, its
	# distance and its pace, "500 m  1:40"; a rest between two sets is a
	# line of its own, "rest 1:00". The list keeps to list_most lines with
	# the line naming what the paces are per last (per_text): sets that do
	# not fit whole are held back and counted on a line before it, and a
	# first set longer than the list shows its first lines and is counted.
	from_laps : Ui.Model -> Bool
	from_laps = |model| pace_axis(model.trace.unit) and !(List.is_empty(model.trace.laps.laps))

	lap_head : Str -> Str
	lap_head = |pool| if (pool == "") "laps" else "laps (pool ${pool})"

	lap_unit : Ui.Model -> Laps.Unit
	lap_unit = |model| Laps.unit_of(model.trace.laps.pool)

	groups : Ui.Model -> List(Laps.Group)
	groups = |model| if (from_laps(model)) Laps.sets(lap_unit(model), model.trace.laps.laps) else []

	pace_row : U64
	pace_row = 5

	list_most : U64
	list_most = 14

	# a swim's pace on the trace's axis, without the distance it is per
	lap_pace : Str, [Metric, Imperial], Laps.Lap -> Str
	lap_pace = |unit, units, l| split_pace(unit, units, l.distance_m, l.elapsed_s)

	group_lines : Laps.Unit, Str, [Metric, Imperial], Laps.Group -> List(Str)
	group_lines = |lu, unit, units, g|
		match g {
			Set(s) =>
				if List.len(s.swims) == 1 {
					List.map(s.swims, |l| "${Laps.name(lu, g)}  ${lap_pace(unit, units, l)}")
				} else {
					rest = Laps.rest_text(s.rests)
					head = if (rest == "") Laps.name(lu, g) else "${Laps.name(lu, g)}  ${rest}"
					List.prepend(List.map(List.chunks_of(List.map(s.swims, |l| lap_pace(unit, units, l)), pace_row), |ps| Str.join_with(ps, "  ")), head)
				}
			Rest(_) => [Laps.name(lu, g)]
		}

	# the distance the paces are per, as the trace's axis counts it
	per_text : Str, [Metric, Imperial] -> Str
	per_text = |unit, units| {
		m = fixed_pace_m(unit)
		if (m == 0) "pace per ${Units.dist_unit(units)}" else "pace per ${I64.to_str(m)} m"
	}

	# the list's lines between its heading and its per line, and the sets
	# held back
	LapList : { lines : List(Str), held : U64 }

	lap_list : Laps.Unit, Str, [Metric, Imperial], List(Laps.Group) -> LapList
	lap_list = |lu, unit, units, gs| {
		each = List.map(gs, |g| { lines: group_lines(lu, unit, units, g), set: is_set(g) })
		total = List.fold(each, 0, |n, e| n + List.len(e.lines))
		room = if (total + 1 <= list_most) total else list_most - 2
		walked = List.fold(
			each,
			{ lines: [], held: 0, full: Bool.False },
			|acc, e|
				if acc.full {
					{ ..acc, held: acc.held + (if (e.set) 1 else 0) }
				} else if List.len(acc.lines) + List.len(e.lines) <= room {
					{ ..acc, lines: List.concat(acc.lines, e.lines) }
				} else if List.is_empty(acc.lines) {
					{ lines: List.take_first(e.lines, room), held: if (e.set) 1 else 0, full: Bool.True }
				} else {
					{ ..acc, held: acc.held + (if (e.set) 1 else 0), full: Bool.True }
				},
		)
		{ lines: walked.lines, held: walked.held }
	}

	is_set : Laps.Group -> Bool
	is_set = |g|
		match g {
			Set(_) => Bool.True
			Rest(_) => Bool.False
		}

	held_text : U64 -> Str
	held_text = |n| if (n == 1) "1 more set below" else "${U64.to_str(n)} more sets below"

	shown_list : Ui.Model -> LapList
	shown_list = |model| lap_list(lap_unit(model), model.trace.unit, model.units, groups(model))

	expect lap_head("25 yd") == "laps (pool 25 yd)" and lap_head("") == "laps"

	# a set is its name and rest, then its paces five to a line; a set of
	# one is one line; a rest between sets a line of its own; uneven rests
	# a range; the paces are per the axis's 100 m in a yard pool too
	expect {
		at = |m, s| { start_s: 0, elapsed_s: s, distance_m: m, start_index: 0, end_index: 0 }
		six = Set({ swims: List.map([100, 98, 99, 97, 99, 98], |s| at(100.0, s)), rests: [47, 60, 197, 50, 47] })
		yd = Set({ swims: [at(91.44, 88), at(91.44, 90)], rests: [15] })
		group_lines(Metres, Db.swim_pace_unit, Metric, six) == ["6 × 100 m  rest 0:47-3:17", "1:40  1:38  1:39  1:37  1:39", "1:38"]
			and group_lines(Metres, Db.swim_pace_unit, Metric, Set({ swims: [at(500.0, 500)], rests: [] })) == ["500 m  1:40"]
			and group_lines(Metres, Db.swim_pace_unit, Metric, Rest(60)) == ["rest 1:00"]
			and group_lines(Yards, Db.swim_pace_unit, Imperial, yd) == ["2 × 100 yd  rest 0:15", "1:36  1:38"]
			and per_text(Db.swim_pace_unit, Imperial) == "pace per 100 m"
	}

	# A list that fits shows every line; one that does not keeps whole sets
	# to list_most less its per line and count line and counts the sets it
	# holds back; a first set longer than the list shows its first lines
	# and is counted
	expect {
		at = |m, s| { start_s: 0, elapsed_s: s, distance_m: m, start_index: 0, end_index: 0 }
		set = |n| Set({ swims: List.repeat(at(100.0, 90), n), rests: List.repeat(15, n - 1) })
		small = lap_list(Metres, Db.swim_pace_unit, Metric, [set(1), Rest(60), set(10), Rest(60), set(1)])
		long = lap_list(Metres, Db.swim_pace_unit, Metric, [set(1), Rest(30), set(20), Rest(30), set(20), Rest(30), set(1)])
		huge = lap_list(Metres, Db.swim_pace_unit, Metric, [set(70), Rest(60), set(1)])
		List.len(small.lines) == 7 and small.held == 0
			and long.lines == ["100 m  1:30", "rest 0:30", "20 × 100 m  rest 0:15", "1:30  1:30  1:30  1:30  1:30", "1:30  1:30  1:30  1:30  1:30", "1:30  1:30  1:30  1:30  1:30", "1:30  1:30  1:30  1:30  1:30", "rest 0:30"]
			and long.held == 2
			and List.len(huge.lines) == list_most - 2 and huge.held == 2
			and held_text(1) == "1 more set below" and held_text(2) == "2 more sets below"
	}

	# what the right column prints at column_size, its heading first: a
	# swim's sets or a pace session's splits, nothing otherwise
	column_lines : Ui.Model -> List(Str)
	column_lines = |model| {
		splits = shown_splits(model)
		if (from_laps(model)) List.join([[lap_head(model.trace.laps.pool)], (shown_list(model)).lines, [per_text(model.trace.unit, model.units)]])
		else if (List.is_empty(splits) and splits_more(model) == "") []
		else List.keep_if(List.concat(List.prepend(List.map(splits, |r| split_row(model, r)), split_head(model.trace.unit, model.units)), [splits_more(model)]), |l| l != "")
	}

	column_size : F32
	column_size = 11.0

	# The trace is one figure in one card with its key, its caption (the
	# picker row), a lifting session's exercises line, the comparison row,
	# its axes and its zoom note; a session's splits or laps are a list in
	# a card of their own at its right, as wide as its longest line and
	# card_pad either side, so the trace never runs under the text
	# (docs/viz.md, "Boxes"). Both cards run from under the chip row to
	# card_floor above the window's foot.
	cards_top : Ui.Model -> F32
	cards_top = |model| Theme.body_top + (title(model, Scene.measure_of(model))).drop

	# the card's first inner row holds the key and the picker row, the next
	# the comparison row, and the plot starts under both
	row1_y : Ui.Model -> F32
	row1_y = |model| cards_top(model) + Theme.card_pad

	row2_y : Ui.Model -> F32
	row2_y = |model| row1_y(model) + 18.0

	plot_top : Ui.Model -> F32
	plot_top = |model| row2_y(model) + 28.0

	# The comparison row, over the plot's top edge: a line in the compared
	# session's colour, then "compare: <name>  <date>", right-aligned to the
	# card's inner edge, held to whole words in the room right of the value
	# ticks; while heart rate is drawn it says the comparison is the primary
	# signal alone.
	compare_size : F32
	compare_size = 12.0

	compare_row : Ui.Model, Scene.Measure -> Try({ text : Str, x : F32, y : F32, swatch : Labels.Rect }, [NoGhost])
	compare_row = |model, measure|
		if model.trace.ghost_day == "" {
			Err(NoGhost)
		} else {
			cin = Marks.room(chart_box(model, measure))
			plot_left = if (List.is_empty(model.trace.samples)) cin.x else (geom(model, measure)).left
			gname = List.fold(model.trace.ids, "", |acc, ge| if (ge.day == model.trace.ghost_day) ge.name else acc)
			what = if (right_line(model).is_ok()) ", ${primary_word(model.trace.unit)} only" else ""
			text = fit_text(measure, "compare${what}: ${gname}  ${model.trace.ghost_day}", compare_size, cin.x + cin.w - plot_left - Marks.line_room)
			x = cin.x + cin.w - measure(text, compare_size, Data)
			y = row2_at(model, measure)
			Ok({ text, x, y, swatch: Marks.swatch_line_box(x - Marks.line_room, y, compare_size) })
		}

	# W' balance turned on with none to draw says why under the key, on
	# rows of its own between the comparison row and the plot, drawn as
	# every note is (BestsNote): the key's item is its status, and the
	# engine's reason, split at its "; ", is its bullets, why and then what
	# would set it. Each bullet wraps to the card's inner width as drawn,
	# whole, never cut; the plot starts under the rows.
	note_rows : Ui.Model, Scene.Measure -> List(BestsNote.Row)
	note_rows = |model, measure|
		if wbal_unknown(model) {
			said_rows(measure, Chrome.answers(model), model.trace.wbal.why, (chart_box(model, measure)).w - 2.0 * Theme.card_pad)
		} else {
			[]
		}

	# the engine's reason as a note's rows `w` wide, its status in the key
	reason_rows : Scene.Measure, Str, F32 -> List(BestsNote.Row)
	reason_rows = |measure, why, w| BestsNote.rows(measure, { status: "", tone: Unused, bullets: reason_bullets(why), data: "" }, w, All)

	# reason_rows as the view says them: each command clause in the coach's
	# words beside a coach agent, and a command left read as a terminal step
	# (core Say), its backticks kept for the data face
	said_rows : Scene.Measure, Bool, Str, F32 -> List(BestsNote.Row)
	said_rows = |measure, agent, why, w| BestsNote.rows(measure, { status: "", tone: Unused, bullets: List.map(reason_bullets(if (agent) Say.for_coach(why) else why), Say.in_terminal_marked), data: "" }, w, All)

	# The engine's reason as bullets: the words before its first "; " and
	# those after, each a sentence as a note's bullet says it.
	reason_bullets : Str -> List(Str)
	reason_bullets = |why| {
		halves = Str.split_on(why, "; ")
		first = (List.first(halves)) ?? ""
		rest = Str.join_with(List.drop_first(halves, 1), "; ")
		List.map(List.keep_if([bullet_of(first), bullet_of(rest)], |b| b != ""), BestsNote.sentence)
	}

	# a half of the reason as its words, and a command it quotes in
	# brackets and backticks after them and a comma, still in its backticks
	# and its brackets dropped
	bullet_of : Str -> Str
	bullet_of = |s| {
		parts = Str.split_on(s, "`")
		cmd = if (List.len(parts) >= 3) ((List.get(parts, 1)) ?? "") else ""
		words = Str.trim_end(Str.drop_suffix(Str.trim_end(if (cmd == "") s else ((List.first(parts)) ?? "")), "("))
		if (cmd == "") words else if (words == "") "`${cmd}`" else "${words}, `${cmd}`"
	}

	note_most : U64
	note_most = 3

	# the note's rows at the y each is drawn at, the first bullet's words
	# where the comparison row leaves room under the key
	note_placed : Ui.Model, Scene.Measure -> List(BestsNote.Placed)
	note_placed = |model, measure| {
		start = plot_top(model) + work_room(model, measure) - 8.0 - BestsNote.bullet_gap
		(List.fold(note_rows(model, measure), { y: start, out: [] }, |acc, r| { y: acc.y + r.h, out: List.append(acc.out, { row: r, y: acc.y }) })).out
	}

	note_room : Ui.Model, Scene.Measure -> F32
	note_room = |model, measure| List.fold(note_rows(model, measure), 0.0, |acc, r| acc + r.h)

	cards_h : Ui.Model -> F32
	cards_h = |model| model.win.h - Theme.card_floor - cards_top(model)

	# the column's width: nothing with no line to list
	column_w : Ui.Model, Scene.Measure -> F32
	column_w = |model, measure| {
		w = List.fold(column_lines(model), 0.0, |acc, l| F32.max(acc, measure(l, column_size, Data)))
		if (w > 0.0) panel_room(w + 2.0 * Theme.card_pad, model.win.w - Theme.pad_l - Theme.pad_r) else 0.0
	}

	column_box : Ui.Model, Scene.Measure -> Labels.Rect
	column_box = |model, measure| {
		w = column_w(model, measure)
		{ x: Theme.right_edge(model.win.w) - w, y: cards_top(model), w, h: cards_h(model) }
	}

	chart_box : Ui.Model, Scene.Measure -> Labels.Rect
	chart_box = |model, measure| {
		cw = column_w(model, measure)
		right = if (cw > 0.0) Theme.right_edge(model.win.w) - cw - Theme.card_gap else Theme.right_edge(model.win.w)
		{ x: Theme.edge_l, y: cards_top(model), w: right - Theme.edge_l, h: cards_h(model) }
	}

	# the cards the view draws, the one list it draws them from and the
	# gate judges: the trace's, and the column's when it lists anything
	boxes : Ui.Model, Scene.Measure -> List(Labels.Mark)
	boxes = |model, measure| {
		chart = Marks.figure("trace", chart_box(model, measure))
		if (column_w(model, measure) > 0.0) [chart, Marks.figure("splits", column_box(model, measure))] else [chart]
	}

	# the room right of the plot inside the chart's card for the heart-rate
	# axis's labels
	side_room : F32
	side_room = Theme.pad_r - Theme.edge_r

	# The plot's right padding, from the window's right side: the chart
	# card's inner right edge, less the side axis's room while heart rate or
	# W' balance is drawn on the right. The pointer's zoom and pan read the
	# same padding.
	right_pad : Ui.Model, Scene.Measure -> F32
	right_pad = |model, measure| {
		c = chart_box(model, measure)
		side = if (hr_drawn(model) or wbal_drawn(model)) side_room else 0.0
		model.win.w - (c.x + c.w - Theme.card_pad - side)
	}

	# the column never takes more than panel_share of the room the plot has,
	# so the plot keeps a positive width at any window size; a line wider
	# than the column is cut to it (fit_text)
	panel_share : F32
	panel_share = 0.45

	panel_room : F32, F32 -> F32
	panel_room = |want, room| F32.max(0.0, F32.min(want, room * panel_share))

	# the width a column line may take: the column card's room
	column_room : Ui.Model, Scene.Measure -> F32
	column_room = |model, measure| F32.max(0.0, column_w(model, measure) - 2.0 * Theme.card_pad)

	column_gap : F32
	column_gap = 24.0

	# the right edge the session's name ends at on the title row
	text_right : Ui.Model -> F32
	text_right = |model| model.win.w - 34.0

	# Text in the data face held to a width: whole when it fits, else its
	# longest opening run of whole words that fits, and nothing where its
	# first word does not; never three dots.
	fit_text : Scene.Measure, Str, F32, F32 -> Str
	fit_text = |measure, s, size, room|
		if measure(s, size, Data) <= room {
			s
		} else {
			(
				List.fold(
					List.keep_if(Str.split_on(s, " "), |w| w != ""),
					{ out: "", open: Bool.True },
					|acc, w| {
						next = if (acc.out == "") w else "${acc.out} ${w}"
						if (acc.open and measure(next, size, Data) <= room) { out: next, open: Bool.True } else { ..acc, open: Bool.False }
					},
				)
			).out
		}

	# ── session trace view (TAB) ────────────────────────────────────────────
	# One session's measured trace, with the detector's blocks shaded BEHIND it
	# where it found any and the blocks layer is on, so the two can be
	# compared by eye — which is the whole point: a table of segments cannot
	# show you that a "work" block started thirty seconds before the effort
	# did. The plotted channel varies per session; model.trace.unit names what
	# the samples count. The shapes draw from geom and every string from
	# scene, so the drawing, the label placer and the gate read one layout.
	#
	# The trace's own keys are fixed text and never drop, so the line must
	# fit the minimum window in the widest face it can be drawn in, the
	# platform's built-in one; the label gate judges it in both faces at
	# every window size, and an expect holds its widest form, every layer
	# key in it, inside the panel there. The layer keys share one item,
	# their segments naming the layers they turn over (`B/H/W  layers`),
	# and a layer's key is named only while its segment shows, so the
	# footer offers no key the control does not.
	hint_for : List(Layer) -> Str
	hint_for = |ls| {
		layer_keys = if (List.is_empty(ls)) "" else "   ${Str.join_with(List.map(ls, layer_key), "/")} ${if (List.len(ls) == 1) "layer" else "layers"}"
		"[ / ] older/newer   X sport filter   shift+[ / ] compare   C clear${layer_keys}   wheel/drag/0 zoom/pan/reset   TAB ${Chrome.tab_word(2)}"
	}

	# the footer with every layer's key, the widest it is drawn
	hint_text : Str
	hint_text = hint_for([Blocks, HeartRate, WBal])

	# the key that turns a layer over
	layer_key : Layer -> Str
	layer_key = |l|
		match l {
			Blocks => "B"
			HeartRate => "H"
			WBal => "W"
		}

	# the keys every view shares, after the trace's own on the footer row
	keys_text : Str
	keys_text = "R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# the footer while the picker holds no session: the keys that still act
	bare_hint_text : Str
	bare_hint_text = "TAB ${Chrome.tab_word(2)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# The plot on screen and the scale both traces are judged against: one
	# scale, or the comparison lies. The plot starts card_pad past pad_l,
	# or further right when the top tick, the one carrying the unit, needs
	# more room than that leaves between tick_floor and the plot; it runs
	# from plot_top to the date row over the card's inner foot. `pace` is
	# the metres a pace axis counts per unit, 0 on a watts or heart-rate
	# axis.
	Geom : { left : F32, top : F32, pw : F32, ph : F32, s : Chart.Scale, pace : F32, rows : U64 }

	# The geometry with the sets' names on one row, or on two where one
	# row cannot name every set (name_layout); a trace not drawn from laps
	# keeps no row for names.
	geom : Ui.Model, Scene.Measure -> Geom
	geom = |model, measure| {
		one = geom_at(model, measure, 1)
		if (from_laps(model) and (name_layout(model, measure, one, 2)).rows == 2) geom_at(model, measure, 2) else one
	}

	geom_at : Ui.Model, Scene.Measure, U64 -> Geom
	geom_at = |model, measure, rows0| {
		rows = if (from_laps(model)) rows0 else 0
		pace = if (pace_axis(model.trace.unit)) pace_dist(model.trace.unit, model.units) else 0.0
		s = scale_for(model.trace.unit, model.trace.samples, model.trace.ghost, pace)
		top = plot_top(model) + work_room(model, measure) + note_room(model, measure) + names_room(rows)
		ph = model.win.h - Theme.card_floor - Theme.card_pad - Theme.tick_gap - Theme.tick_size - top
		top_w = List.fold(ticks_in(model.trace.unit, s, pace, { x: 0.0, y: top, w: 0.0, h: ph }), 0.0, |a, t| F32.max(a, measure(t.label, Theme.tick_size, Data)))
		left = F32.max(Theme.pad_l + Theme.card_pad, tick_floor + top_w + Theme.tick_gap)
		{ left, top, pw: model.win.w - left - right_pad(model, measure), ph, s, pace, rows }
	}

	# ── a swim's sets ───────────────────────────────────────────────────
	# A swim drawn from its laps names every set above the plot: a thin
	# bracket over the set's span (Marks.bracket) with its name centred
	# under it, in the tick type and the muted ink, between the comparison
	# row and the plot, which starts names_room lower. Each span runs
	# through the trace's camera and is cut to the plot, so a zoomed or
	# panned set keeps its name over what shows of it, and a set out of
	# view draws neither. Every bracket drawn carries its name: where the
	# names do not all stand on one row whole ("9 × 100 m"), they take
	# their short form ("9×100"), then a second row in either form; a set
	# that none of those can name draws no bracket, and the list carries
	# it.
	names_room : U64 -> F32
	names_room = |rows| if (rows == 0) 0.0 else Theme.bracket_h + U64.to_f32(rows) * Theme.tick_size + U64.to_f32(rows - 1) * Theme.label_gap + 3.0 * Theme.label_gap

	# the bracket's top, from the plot's top
	bracket_y : Geom -> F32
	bracket_y = |g| g.top - names_room(U64.max(1, g.rows))

	# the top of the names on a row, the first under the brackets
	name_y : Geom, U64 -> F32
	name_y = |g, row| bracket_y(g) + Theme.bracket_h + Theme.label_gap / 2.0 + U64.to_f32(row) * (Theme.tick_size + Theme.label_gap)

	# each set in view: its name and the part of its span on the plot
	SetMark : { name : Str, x0 : F32, x1 : F32 }

	set_marks : Ui.Model, Geom -> List(SetMark)
	set_marks = |model, g| {
		lu = lap_unit(model)
		v = lens(model)
		dur = model.trace.dur
		List.keep_oks(
			groups(model),
			|gr|
				match gr {
					Set(s) => {
						r = Laps.reach(s.swims)
						x0 = F32.max(g.left, cam_on(v, g, I64.to_f32(r.start_s) / dur))
						x1 = F32.min(g.left + g.pw, cam_on(v, g, I64.to_f32(r.end_s) / dur))
						if (x1 > x0) Ok({ name: Laps.name(lu, gr), x0, x1 }) else Err(Outside)
					}
					Rest(_) => Err(Outside)
				},
		)
	}

	# Each repeat as its bar (Marks.repeat_box): at its pace on the scale,
	# over its own seconds on the camera (core Laps.spans), cut to the plot;
	# a repeat whose pace the scale does not hold, or out of view, draws
	# none.
	repeat_boxes : Ui.Model, Geom -> List(Labels.Rect)
	repeat_boxes = |model, g| {
		v = lens(model)
		dur = model.trace.dur
		right = g.left + g.pw
		List.keep_oks(
			Laps.spans(model.trace.laps.laps),
			|sp| {
				speed = if (sp.lap.elapsed_s > 0) (F64.to_f32_wrap(sp.lap.distance_m / I64.to_f64(sp.lap.elapsed_s))) else 0.0
				if Laps.is_rest(sp.lap) or !(drawn(g, speed)) {
					Err(Outside)
				} else {
					b = Marks.repeat_box(cam_on(v, g, I64.to_f32(sp.start_s) / dur), cam_on(v, g, I64.to_f32(sp.end_s) / dur), y_at(g, speed))
					x0 = F32.max(b.x, g.left)
					x1 = F32.min(b.x + b.w, right)
					if (x1 > x0) Ok({ ..b, x: x0, w: x1 - x0 }) else Err(Outside)
				}
			},
		)
	}

	# A set's name as drawn, the span it names and the row it stands on
	SetName : { name : Str, x : F32, w : F32, row : U64, x0 : F32, x1 : F32 }

	# A set's short name: its count and distance without the unit or the
	# spaces round the times sign, "9×100" for "9 × 100 m", "500" for
	# "500 m". A pool's sets share one unit, which the whole names and the
	# session's heading give.
	short_name : Str -> Str
	short_name = |name| {
		words = List.keep_if(Str.split_on(name, " "), |w| w != "")
		bare =
			match List.last(words) {
				Ok(u) if !(List.any(Str.to_utf8(u), |b| b >= '0' and b <= '9')) => List.drop_last(words, 1)
				_ => words
			}
		Str.join_with(bare, "")
	}

	# The names drawn and the rows they take: the first of every set named
	# whole on one row, named whole where it fits and short where not on one
	# row, then the same on two rows, up to `most` rows, that names every
	# set in view; else as many as the last of them names.
	name_layout : Ui.Model, Scene.Measure, Geom, U64 -> { names : List(SetName), rows : U64 }
	name_layout = |model, measure, g, most| {
		sets = set_marks(model, g)
		tries = List.keep_if([{ short: Bool.False, rows: 1 }, { short: Bool.True, rows: 1 }, { short: Bool.False, rows: 2 }, { short: Bool.True, rows: 2 }], |t| t.rows <= U64.max(1, most))
		laid = List.map(tries, |t| lay_names(measure, sets, t.short, t.rows, g.left, g.left + g.pw))
		names = (List.find_first(laid, |ns| List.len(ns) == List.len(sets))) ?? ((List.last(laid)) ?? [])
		{ names, rows: List.fold(names, 1, |a, n| U64.max(a, n.row + 1)) }
	}

	# The names on `rows` rows from the left: each centred over its span,
	# held inside the plot from lo to hi, on the first row where it stands
	# name_gap clear of the name before it there, whole where it fits so
	# and, when `short`, in its short form where only that fits; a name
	# with no such row is left out.
	lay_names : Scene.Measure, List(SetMark), Bool, U64, F32, F32 -> List(SetName)
	lay_names = |measure, sets, short, rows, lo, hi|
		(
			List.fold(
				sets,
				{ out: [], ends: List.repeat(lo - name_gap, rows) },
				|st, m| {
					at = |t| {
						w = measure(t, Theme.tick_size, Data)
						x0 = F32.max(lo, F32.min(hi - w, (m.x0 + m.x1) / 2.0 - w / 2.0))
						match List.find_first_index(st.ends, |e| x0 >= e + name_gap) {
							Ok(k) if w <= hi - lo => Ok({ name: t, x: x0 + w / 2.0, w, row: k, x0: m.x0, x1: m.x1 })
							_ => Err(NoRoom)
						}
					}
					placed = match at(m.name) {
						Ok(n) => Ok(n)
						Err(_) => if (short) at(short_name(m.name)) else Err(NoRoom)
					}
					match placed {
						Ok(n) => { out: List.append(st.out, n), ends: List.set(st.ends, n.row, n.x + n.w / 2.0) ?? st.ends }
						Err(_) => st
					}
				},
			)
		).out

	# the room between two names on one row
	name_gap : F32
	name_gap = 2.0 * Theme.label_gap

	# the names drawn, on the rows the geometry keeps for them
	set_names : Ui.Model, Scene.Measure, Geom -> List(SetName)
	set_names = |model, measure, g| (name_layout(model, measure, g, g.rows)).names

	# the brackets drawn: each set's whose name is drawn
	named_marks : Ui.Model, Scene.Measure, Geom -> List(SetMark)
	named_marks = |model, measure, g| {
		names = set_names(model, measure, g)
		List.keep_if(set_marks(model, g), |m| List.any(names, |n| n.x0 == m.x0 and n.x1 == m.x1))
	}

	# The value scale of both traces. Watts run from zero to a tenth over the
	# higher trace's peak, and heart rate from its lowest beat rounded down
	# to hr_round (hr_floor) to the same ceiling, so a trace between 95 and
	# 125 bpm fills the plot. A pace runs over the paces Chart.pace_fit keeps
	# of both traces' speeds, so the plot is the session's paces rather than
	# the slowest pace a stop implies.
	scale_for : Str, List(F32), List(F32), F32 -> Chart.Scale
	scale_for = |unit, trace, ghost, pace| {
		s = value_scale(trace, ghost, pace)
		if (unit == "bpm") { ..s, lo: hr_floor(List.concat(trace, ghost)) } else s
	}

	# the step heart rate's axis starts on
	hr_round : F32
	hr_round = 25

	# the lowest beat above zero rounded down to hr_round, 0 with none
	hr_floor : List(F32) -> F32
	hr_floor = |vs| {
		low = List.fold(vs, 0.0, |a, v| if (v > 0.0 and (a == 0.0 or v < a)) v else a)
		F32.div_floor_by(low, hr_round) * hr_round
	}

	value_scale : List(F32), List(F32), F32 -> Chart.Scale
	value_scale = |trace, ghost, pace|
		if (pace > 0.0) (Chart.pace_fit(List.concat(trace, ghost), pace))
		else { lo: 0.0, hi: F32.max(List.fold(trace, 1.0, |a, v| F32.max(a, v)), List.fold(ghost, 1.0, |a, v| F32.max(a, v))) * 1.1 }

	# the leftmost a value tick may start: the chart card's inner left edge
	tick_floor : F32
	tick_floor = Theme.edge_l + Theme.card_pad

	# A sample's height on the plot: a pace sample at its pace on the
	# scale, a watts or heart-rate sample at its value.
	y_at : Geom, F32 -> F32
	y_at = |g, w| if (g.pace > 0.0) (Chart.pace_y(g.s, box(g), Chart.pace_of(g.pace, w))) else Chart.y_at(g.s, box(g), w)

	# Whether a sample draws. A pace sample draws when it moves at a pace
	# the scale holds; a stop, a pause or a spike past either end of the
	# fitted range does not, and the line breaks there rather than running
	# along the plot's edge. A watts or heart-rate scale holds every sample.
	drawn : Geom, F32 -> Bool
	drawn = |g, w|
		if g.pace > 0.0 {
			p = Chart.pace_of(g.pace, w)
			w > 0.0 and p >= g.s.lo and p <= g.s.hi
		} else {
			w >= g.s.lo and w <= g.s.hi
		}

	# The runs of consecutive samples that draw, each as its points; a run
	# of one point draws no line and is left out.
	pieces : Geom, List(F32), (U64 -> F32) -> List(List(Labels.Pt))
	pieces = |g, ws, x_of| {
		walked = List.fold_with_index(
			ws,
			{ done: [], run: [] },
			|st, w, i|
				if drawn(g, w) {
					{ done: st.done, run: List.append(st.run, { x: x_of(i), y: y_at(g, w) }) }
				} else {
					{ done: List.append(st.done, st.run), run: [] }
				},
		)
		List.keep_if(List.append(walked.done, walked.run), |r| List.len(r) > 1)
	}

	# every x runs through the camera: the visible window is [pan, pan +
	# 1/zoom] of the session, in session-fraction space
	cam : Ui.Model, Geom, F32 -> F32
	cam = |model, g, frac| cam_on(lens(model), g, frac)

	# The camera's pan and zoom, read once for a function that places each
	# sample: a closure over the model would hold the whole model, and the
	# trace calls it for each of thousands of samples a frame.
	Lens : { pan : F32, zoom : F32 }

	lens : Ui.Model -> Lens
	lens = |model| { pan: model.trace.pan, zoom: model.trace.zoom }

	cam_on : Lens, Geom, F32 -> F32
	cam_on = |v, g, frac| g.left + g.pw * (frac - v.pan) * v.zoom

	# the plot's line while the picker holds no session: the first run
	# while the database holds no activity, else the stream that fills it
	empty_text : Ui.Model -> Str
	empty_text = |model| if (Chrome.first_run(model)) Chrome.first_run_text(Chrome.answers(model)) else no_stream_text

	no_stream_text : Str
	no_stream_text = "no session with a recorded stream yet - a ride, run or swim synced with its power, pace or heart rate fills it"

	# The heading is built per frame rather than prepared once, because it
	# describes THIS session: both the channel it plots and whether the
	# detector found any blocks in it vary from one session to the next. A
	# swim read from its laps names its intervals as the laps', since nothing
	# was detected, and a swim read from its stream says its rests came from
	# there, the approximation `stride activity` flags too. A lifting session has no power or pace for the detector
	# to read, so its heading names the channel only and its exercises line speaks
	# for it. With no session in the picker there is no channel to name. The
	# count holds while the blocks layer is off: the blocks were found either
	# way.
	heading : Ui.Model -> Str
	heading = |model| {
		nsegs = List.len(List.keep_if(model.trace.segs, |sg| sg.kind == "work"))
		blocks =
			if (List.is_empty(model.trace.samples) or lifting_shown(model)) ("")
			else if (!(List.is_empty(model.trace.laps.laps))) (if (nsegs == 1) " - 1 interval from its laps" else " - ${U64.to_str(nsegs)} intervals from its laps")
			else if (nsegs == 0) (" - no intervals detected")
			else if (nsegs == 1) (" - 1 detected block") else " - ${U64.to_str(nsegs)} detected blocks"
		# a Narrow view (Theme.width) names the blocks alone
		stream_rests = if (Str.is_empty(blocks) or !(List.is_empty(model.trace.laps.laps)) or model.trace.laps.rests != "stream" or Theme.narrow(model.win.w)) "" else ", rests from its stream"
		if (List.is_empty(model.trace.ids)) "session trace" else "${primary_word(model.trace.unit)} trace${blocks}${stream_rests}"
	}

	# the primary signal in a word, by the unit its axis counts
	primary_word : Str -> Str
	primary_word = |unit| if (unit == "bpm") ("heart rate") else if (pace_axis(unit)) ("pace") else "power"

	heading_size : F32
	heading_size = 15.0

	# where the heading ends on its row
	heading_end : Ui.Model, Scene.Measure -> F32
	heading_end = |model, measure| Theme.edge_l + measure(heading(model), heading_size, Data)

	# ── the layers ───────────────────────────────────────────────────────
	# The trace always draws its primary signal, and three layers the
	# athlete turns on and off (core Bus.Layers): the detected blocks shaded
	# behind it, and heart rate or W' balance on the axis at the plot's
	# right, which reads one scale, so turning one of the two on turns the
	# other off. Each layer's toggle is a segment of one control after the
	# heading, and shows only while the session can show that layer: blocks
	# where the detector found any and the swim is not drawn from its laps,
	# whose repeats are their own bars and whose rests are the gaps between
	# them; heart rate where the stream carries it and the primary is not
	# heart rate already; W' balance on every power trace, drawn where the
	# engine knows it and otherwise saying why not (wbal_unknown). A layer
	# draws when its toggle shows and the athlete has it on, so with the
	# ghost the plot carries at most three lines: the primary, the ghost's
	# primary and this session's heart rate or W' balance.
	Layer : [Blocks, HeartRate, WBal]

	has_blocks : Ui.Model -> Bool
	has_blocks = |model| !(List.is_empty(model.trace.samples)) and !(List.is_empty(model.trace.segs)) and !(lifting_shown(model)) and !(from_laps(model))

	has_hr : Ui.Model -> Bool
	has_hr = |model| !(List.is_empty(model.trace.samples)) and model.trace.unit != "bpm" and List.any(model.trace.hr, |v| v > 0.0)

	has_wbal : Ui.Model -> Bool
	has_wbal = |model| !(List.is_empty(model.trace.samples)) and model.trace.unit == "W"

	# the layers the session can show, in the control's order
	offered : Ui.Model -> List(Layer)
	offered = |model| List.join([if (has_blocks(model)) [Blocks] else [], if (has_hr(model)) [HeartRate] else [], if (has_wbal(model)) [WBal] else []])

	layer_label : Layer -> Str
	layer_label = |l|
		match l {
			Blocks => "blocks"
			HeartRate => "heart rate"
			WBal => "W′ balance"
		}

	layer_on : Bus.Layers, Layer -> Bool
	layer_on = |ls, l|
		match l {
			Blocks => ls.blocks
			HeartRate => ls.hr
			WBal => ls.wbal
		}

	# the layers with one of them turned over, as its key or its segment
	# does; heart rate or W' balance turned on turns the other off
	flip : Bus.Layers, Layer -> Bus.Layers
	flip = |ls, l|
		match l {
			Blocks => { ..ls, blocks: !(ls.blocks) }
			HeartRate => if (ls.hr) { ..ls, hr: Bool.False } else Bus.with_right(ls, Hr)
			WBal => if (ls.wbal) { ..ls, wbal: Bool.False } else Bus.with_right(ls, Wbal)
		}

	blocks_drawn : Ui.Model -> Bool
	blocks_drawn = |model| has_blocks(model) and model.trace.layers.blocks

	hr_drawn : Ui.Model -> Bool
	hr_drawn = |model| has_hr(model) and model.trace.layers.hr

	# W' balance draws where the engine knows it: a line of two samples or
	# more against a W' above zero
	wbal_drawn : Ui.Model -> Bool
	wbal_drawn = |model| has_wbal(model) and model.trace.layers.wbal and List.len(model.trace.wbal.line) > 1 and model.trace.wbal.w_prime_kj > 0.0

	# W' balance on and none to draw, with the engine's reason: the key
	# says which absence it is and the rows under it say why (note_rows)
	wbal_unknown : Ui.Model -> Bool
	wbal_unknown = |model| has_wbal(model) and model.trace.layers.wbal and !(wbal_drawn(model)) and model.trace.wbal.why != ""

	# the layers after this frame's presses: a key turns its layer over only
	# while that layer's toggle shows, so a key never changes a layer the
	# athlete cannot see
	pressed : Ui.Model, { b : Bool, h : Bool, w : Bool } -> Bus.Layers
	pressed = |model, down| {
		once = |ls, l, hit| if (hit and List.contains(offered(model), l)) flip(ls, l) else ls
		once(once(once(model.trace.layers, Blocks, down.b), HeartRate, down.h), WBal, down.w)
	}

	# The trace's title row (Chrome.title_row): its lead is the heading, and
	# its controls the layer toggles the session offers, then the session's
	# name, the rightmost, ending on the content's right edge in the data
	# face at name_size, while the toggles and the name fit the content's
	# width together; else the name is left to the picker row in the card.
	title : Ui.Model, Scene.Measure -> Chrome.TitleRow
	title = |model, measure| Chrome.title_row(measure, model.win.w, heading(model), title_items(model, measure))

	name_size : F32
	name_size = 13

	# the session on screen's name, "" with none
	sel_name : Ui.Model -> Str
	sel_name = |model| ((List.get(model.trace.ids, model.trace.sel)).map_ok(|te| te.name)) ?? ""

	# the title row's controls' widths: the toggles, then the name where it fits
	title_items : Ui.Model, Scene.Measure -> List(F32)
	title_items = |model, measure| {
		ls = offered(model)
		chips = if (List.is_empty(ls)) [] else [Segmented.span(List.map(ls, layer_label))]
		nw = measure(sel_name(model), name_size, Data)
		used = List.fold(chips, 0.0, |a, w| a + w + Theme.group_gap)
		if (sel_name(model) != "" and used + nw <= Theme.right_edge(model.win.w) - Theme.edge_l) List.append(chips, nw) else chips
	}

	# the name's place on the title row, none where it is left out
	name_at : Ui.Model, Scene.Measure -> Try({ x : F32, y : F32 }, [Left])
	name_at = |model, measure| {
		row = title(model, measure)
		ws = title_items(model, measure)
		named = sel_name(model) != "" and List.len(ws) == List.len(offered(model)).min(1) + 1
		match List.last(row.xs) {
			Ok(x) if named => Ok({ x, y: ((List.last(row.ys)) ?? row.y) + (Theme.chip_bottom - Theme.chip_top - name_size) / 2.0 })
			_ => Err(Left)
		}
	}

	control : Ui.Model, Scene.Measure -> Segmented.Control
	control = |model, measure| {
		ls = offered(model)
		row = title(model, measure)
		x = (List.first(row.xs)) ?? Theme.edge_l
		Segmented.down(Segmented.toggles(x, List.map(ls, layer_label), List.map(ls, |l| layer_on(model.trace.layers, l))), ((List.first(row.ys)) ?? row.y) - Theme.chip_top)
	}

	# the layer whose segment is under (x, y)
	layer_at : Ui.Model, Scene.Measure, F32, F32 -> Try(Layer, [Miss])
	layer_at = |model, measure, x, y|
		match Segmented.hit(control(model, measure), x, y) {
			Ok(i) => (List.get(offered(model), i)).map_err(|_| Miss)
			Err(_) => Err(Miss)
		}

	# ── the key ──────────────────────────────────────────────────────────
	# While heart rate or W' balance is drawn a key on the chart card's
	# first row names both lines, each by a sample of its stroke, its unit
	# and the side its axis reads on: "power (W, left)", "heart rate (bpm,
	# right)"; a swim drawn from its laps names its repeats by a key
	# square, since they are bars. With W' balance on and none known, its
	# item says which absence it is beside a dot in the gold the health tab
	# gives a verdict worth checking: "W' balance: not known" without a
	# usable fit, "W' balance: past the fit" for a ride the fit does not
	# describe. It starts at the card's inner left edge (key_x0).
	Key : { x : F32, y : F32, text : Str, role : Chart.Role, beside : Bool, dot : Bool, square : Bool }

	key_x0 : F32
	key_x0 = Theme.edge_l + Theme.card_pad

	key_top : Ui.Model -> F32
	key_top = |model| row1_y(model)

	key_size : F32
	key_size = 12.0

	# from a key's sample to its words, and from one key's words to the
	# next key's sample
	key_text_dx : F32
	key_text_dx = Marks.line_room

	key_gap : F32
	key_gap = 20.0

	keys : Ui.Model, Scene.Measure -> List(Key)
	keys = |model, measure|
		match right_key(model) {
			Ok(r) => {
				# a Narrow view (Theme.width) names each line alone, without its unit
				# or its axis's side
				slim = Theme.narrow(model.win.w)
				first = if (slim) primary_word(model.trace.unit) else "${primary_word(model.trace.unit)} (${model.trace.unit}, left)"
				x2 = key_x0 + (if (from_laps(model)) Marks.swatch_room else key_text_dx) + measure(first, key_size, Data) + key_gap
				[
					{ x: key_x0, text: first, role: line_role(model.trace.unit, sel_sport(model)), beside: Bool.False, dot: Bool.False, square: from_laps(model), y: key_top(model) },
					{ x: x2, text: (if (slim) r.slim else r.full), role: r.role, beside: Bool.True, dot: r.dot, square: Bool.False, y: key_top(model) },
				]
			}
			Err(_) => []
		}

	# the key's second item: the line on the right axis, or which absence
	# a W' balance turned on without one is
	right_key : Ui.Model -> Try({ full : Str, slim : Str, role : Chart.Role, dot : Bool }, [NoRight])
	right_key = |model|
		match right_line(model) {
			Ok(r) => Ok({ full: "${r.word} (${r.unit}, right)", slim: r.word, role: r.role, dot: Bool.False })
			Err(_) =>
				if wbal_unknown(model) {
					t = if (model.trace.wbal.past) wbal_past_text else wbal_unknown_text
					Ok({ full: t, slim: t, role: Reward, dot: Bool.True })
				} else {
					Err(NoRight)
				}
		}

	wbal_unknown_text : Str
	wbal_unknown_text = "W′ balance: not known"

	wbal_past_text : Str
	wbal_past_text = "W′ balance: past the fit"

	# the line drawn on the right axis, its words, unit and role: heart rate
	# or W' balance, whichever is drawn
	right_line : Ui.Model -> Try({ word : Str, unit : Str, role : Chart.Role }, [NoRight])
	right_line = |model|
		if (hr_drawn(model)) Ok({ word: "heart rate", unit: "bpm", role: HeartRate })
		else if (wbal_drawn(model)) Ok({ word: "W′ balance", unit: "kJ", role: wbal_role })
		else Err(NoRight)

	# W' balance is drawn in fatigue's violet: the capacity a session spends
	# as it tires
	wbal_role : Chart.Role
	wbal_role = Fatigue

	# where the key's words end, or the panel's left edge with no key
	keys_end : Ui.Model, Scene.Measure -> F32
	keys_end = |model, measure|
		match List.last(keys(model, measure)) {
			Ok(k) => text_x(k) + measure(k.text, key_size, Data)
			Err(_) => key_x0
		}

	# where a lifting session's exercises line starts on the card's first
	# row: after the key while heart rate is drawn, else at the card's inner
	# left edge
	lift_x : Ui.Model, Scene.Measure -> F32
	lift_x = |model, measure| if (List.is_empty(keys(model, measure))) key_x0 else keys_end(model, measure) + key_gap

	# where the first row's lead ends, the picker row taking the room right
	# of it: the exercises line, else the key, else nothing
	lead_end : Ui.Model, Scene.Measure -> Try(F32, [NoLead])
	lead_end = |model, measure|
		if (!(Str.is_empty(lift_line(model)))) Ok(lift_x(model, measure) + measure(lift_line(model), key_size, Data))
		else if (List.is_empty(keys(model, measure))) Err(NoLead)
		else Ok(keys_end(model, measure))

	# A key's sample, centred on its words' row: a line's swatch, a key
	# square for the repeats of a swim drawn from its laps, which are filled
	# marks, or the attention dot centred where the swatch would be. Its
	# words start key_gap past it (text_x).
	key_box : Key -> Labels.Rect
	key_box = |k|
		if k.dot {
			c = key_dot_c(k)
			{ x: c.x - Theme.dot_mid_r, y: c.y - Theme.dot_mid_r, w: 2.0 * Theme.dot_mid_r, h: 2.0 * Theme.dot_mid_r }
		} else if k.square {
			Marks.swatch_box(k.x, k.y, key_size)
		} else {
			line_box(k)
		}

	text_x : Key -> F32
	text_x = |k| k.x + (if (k.square) Marks.swatch_room else key_text_dx)

	key_dot_c : Key -> Labels.Pt
	key_dot_c = |k| { x: (line_box(k)).x + (line_box(k)).w / 2.0, y: (line_box(k)).y + (line_box(k)).h / 2.0 }

	# where a key's line stands, on its words' row (Marks' keys)
	line_box : Key -> Labels.Rect
	line_box = |k| Marks.swatch_line_box(k.x, k.y, key_size)

	# the session on screen's sport, "" with none
	sel_sport : Ui.Model -> Str
	sel_sport = |model|
		match List.get(model.trace.ids, model.trace.sel) {
			Ok(te) => te.sport
			Err(_) => ""
		}

	# ── the heart-rate axis ──────────────────────────────────────────────
	# Heart rate drawn beside power or pace reads on its own scale, from its
	# lowest beat rounded down to hr_round to a tenth over its peak, as a
	# heart-rate trace's does, with that trace's round ticks, labelled at the
	# plot's right; its rules are the primary axis's alone.
	hr_scale : List(F32) -> Chart.Scale
	hr_scale = |hr| { lo: hr_floor(hr), hi: List.fold(hr, 1.0, |a, v| F32.max(a, v)) * 1.1 }

	hr_ticks : Ui.Model, Geom -> List(Chart.Tick)
	hr_ticks = |model, g| {
		s = hr_scale(model.trace.hr)
		Chart.worded(s, box(g), grid_in(s), "bpm")
	}

	# ── the W' balance axis ───────────────────────────────────────────────
	# W' balance reads on its own scale at the right, in kJ from zero to a
	# tenth over the W' it is read against, so a full tank sits just under
	# the plot's top; its rules are the primary axis's alone. A balance the
	# engine knows never falls below zero (core WPrime), so zero is the
	# floor.
	wbal_scale : F32 -> Chart.Scale
	wbal_scale = |w_prime_kj| { lo: 0.0, hi: F32.max(w_prime_kj, 1.0) * 1.1 }

	# a kJ step that leaves a few rules under a W' of a few kJ to a few tens
	kj_step : F32 -> F32
	kj_step = |hi| if (hi <= 6.0) (1.0) else if (hi <= 15.0) (2.0) else if (hi <= 30.0) (5.0) else 10.0

	wbal_ticks : Ui.Model, Geom -> List(Chart.Tick)
	wbal_ticks = |model, g| {
		s = wbal_scale(model.trace.wbal.w_prime_kj)
		Chart.worded(s, box(g), grid_by(s.hi, kj_step(s.hi)), "kJ")
	}

	# the ticks of the line on the right axis, none without one
	side_ticks : Ui.Model, Geom -> List(Chart.Tick)
	side_ticks = |model, g| if (hr_drawn(model)) hr_ticks(model, g) else if (wbal_drawn(model)) wbal_ticks(model, g) else []

	# The y grid of a watts or heart-rate axis: a value at each step under
	# the ceiling, so a level can be read off the plot instead of guessed.
	# The axis starts at zero, the same origin the trace itself is scaled
	# against.
	y_grid : F32 -> List({ v : F32, label : Str })
	y_grid = |hi| grid_by(hi, y_step(hi))

	# the grid of a scale that may start above zero: a value at each step
	# of the span's round step past its floor and under its ceiling
	grid_in : Chart.Scale -> List({ v : F32, label : Str })
	grid_in = |s|
		if s.lo <= 0.0 {
			y_grid(s.hi)
		} else {
			step = y_step(s.hi - s.lo)
			List.keep_if(grid_by(s.hi, step), |gv| gv.v > s.lo)
		}

	# a value at each step under the ceiling, labelled as a whole number
	grid_by : F32, F32 -> List({ v : F32, label : Str })
	grid_by = |hi, ystep| {
		ycount = (F32.round_to_u64_try(F32.div_floor_by(hi, ystep))) ?? 0
		List.keep_oks(
			List.map_with_index(List.repeat({}, ycount), |_u, k| (U64.to_f32(k) + 1.0) * ystep),
			|gv| if (gv < hi) Ok({ v: gv, label: (F32.round_to_u64_try(gv) ?? 0).to_str() }) else Err(Above),
		)
	}

	# the plot as the chart reads it
	box : Geom -> Labels.Rect
	box = |g| { x: g.left, y: g.top, w: g.pw, h: g.ph }

	# The value axis's ticks, bottom up, one per y gridline, the unit once
	# on the top one: "300 W", "150 bpm", and on a pace axis Chart's round
	# paces with the unit after the fastest, "4:30 /km".
	y_ticks : Ui.Model, Geom -> List(Chart.Tick)
	y_ticks = |model, g| ticks_in(model.trace.unit, g.s, g.pace, box(g))

	ticks_in : Str, Chart.Scale, F32, Labels.Rect -> List(Chart.Tick)
	ticks_in = |unit, s, pace, b|
		if (pace > 0.0) (Chart.pace_ticks(s, b, Chart.pace_most(b.h), unit_word(unit)))
		else Chart.worded(s, b, grid_in(s), unit_word(unit))

	# the unit as the top tick says it: a pace's minutes are already in the
	# tick's m:ss, so "min/km" reads "/km"; watts and heart rate as named
	unit_word : Str -> Str
	unit_word = |unit| if (pace_axis(unit)) Str.drop_prefix(unit, "min") else unit

	expect unit_word(Units.pace_unit(Metric)) == "/km" and unit_word(Db.swim_pace_unit) == "/100m" and unit_word("W") == "W" and unit_word("bpm") == "bpm"

	# The x grid: elapsed time. Every tick runs through the same camera as
	# the trace, so a panned or zoomed view stays labelled correctly; ticks
	# the camera puts outside the plot are skipped rather than clamped, which
	# would stack them on the edge.
	# the time labels, each centred on its gridline but held inside the
	# card's padding: a label at the plot's end ends on the card's inner
	# edge instead
	inside_x : Scene.Measure, List({ x : F32, label : Str }), Labels.Rect -> List({ x : F32, label : Str })
	inside_x = |measure, xs, card|
		List.map(
			xs,
			|t| {
				half = measure(t.label, Theme.tick_size, Data) / 2.0
				{ ..t, x: F32.max(card.x + Theme.card_pad + half, F32.min(t.x, card.x + card.w - Theme.card_pad - half)) }
			},
		)

	x_grid : Ui.Model, Geom -> List({ x : F32, s : F32 })
	x_grid = |model, g| {
		xstep = x_step(model.trace.dur, model.trace.zoom)
		xv = lens(model)
		dur = model.trace.dur
		xcount = (F32.round_to_u64_try(F32.div_floor_by(model.trace.dur, xstep))) ?? 0
		List.keep_oks(
			List.map_with_index(List.repeat({}, xcount + 1), |_u, k| U64.to_f32(k) * xstep),
			|s| {
				x = cam_on(xv, g, s / dur)
				if (x >= g.left and x <= g.left + g.pw) Ok({ x, s }) else Err(Outside)
			},
		)
	}

	# the camera's zoom when it is anywhere but home
	zoom_text : F32 -> Str
	zoom_text = |zoom| {
		zoom10 = (F32.round_to_u64_try(zoom * 10.0)) ?? 10
		"zoom ${U64.to_str(zoom10 // 10)}.${U64.to_str(zoom10 % 10)}x   0 resets"
	}

	# ── every string the view writes, placed ───────────────────────────────
	# Everything is fixed text but the chart's ticks and two labels. The
	# value ticks are Chart's: each right-aligned left of the plot on its
	# rule, the unit once on the top one, and a tick that meets the chrome
	# drops while its rule still draws. The camera's zoom note keeps: at the
	# top of the right column, else inside the plot's top-left corner, else
	# one row lower there, under a comparison row that runs across the
	# plot's top, since the splits panel starts just below the first.
	# The keys every view shares are free and drop when the footer row has no
	# room for them.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), obstacles(model, measure))

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, panel)
		chart = chart_box(model, measure)
		cin = Marks.room(chart)
		cin_right = cin.x + cin.w
		colb = column_box(model, measure)
		col_right = colb.x + colb.w - Theme.card_pad
		in_chart = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, chart)
		in_col = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, colb)
		# the title row: the heading, then the layer toggles, right-aligned;
		# and in the card the key while heart rate is drawn
		head = List.join([
			Chrome.title_texts(measure, model.win.w, title(model, measure), panel),
			Segmented.texts(control(model, measure), measure, []),
			List.map(keys(model, measure), |k| in_chart(Scene.data(k.text, key_size, ink_muted), text_x(k), k.y, Left)),
		])
		# Which session, said the way a human remembers one: its NAME first,
		# then the date, sport and picker position, then the filter X is
		# holding - a mode key with no visible mode reads as a dead key. The
		# name stands at the title row's right end (name_at), and the picker
		# row shares the key's row and
		# is cut to the room right of the key. The comparison row runs over
		# the plot's top edge, so it is cut to the room right of the value
		# ticks, whose top one can stand on that edge; while heart rate is
		# drawn it says the ghost is the primary signal alone.
		picker =
			if List.is_empty(model.trace.ids) {
				[]
			} else {
				sel = (List.get(model.trace.ids, model.trace.sel)) ?? { id: 0, day: model.trace.day, name: "", sport: "", chan: "", word: "" }
				filt = if (model.trace.sport == "") ("all sports") else "${Sports.plain_name(model.trace.sport)} only"
				row = |text, size, ink, y, room| in_chart(Scene.data(fit_text(measure, text, size, room), size, ink), cin_right, y, Right)
				picker_room = (lead_end(model, measure)).map_ok(|e| cin_right - (e + column_gap)) ?? (cin_right - cin.x)
				ghost =
					match compare_row(model, measure) {
						Ok(c) => [in_chart(Scene.data(c.text, compare_size, Theme.ink_muted), c.x, c.y, Left)]
						Err(_) => []
					}
				# the name on the title row, where it fits there (name_at)
				name_row =
					match name_at(model, measure) {
						Ok(at) => [fix(Scene.data(sel.name, name_size, Theme.ink), at.x, at.y, Left)]
						Err(_) => []
					}
				List.concat(
					List.concat(
						name_row,
						[
							row("${sel.day}   ${sel.word}   ${U64.to_str(model.trace.sel + 1)}/${U64.to_str(List.len(model.trace.ids))}   ${filt}", 12.0, ink_muted, row1_y(model), picker_room),
						],
					),
					ghost,
				)
			}
		# The right column, the plot narrowed to leave it clear: a pace
		# session's splits, one row per pace unit's distance (100 m swimming,
		# 500 m rowing, the athlete's kilometre or mile on foot) read on the
		# trace's own axis, or a swim's sets (lap_list). Each is capped to
		# what fits beside the plot, and the overflow line says how many rows,
		# or for a swim how many sets, it holds back rather than letting the
		# session appear to end early. A line wider than the column is cut to
		# it.
		col_room = column_room(model, measure)
		col = |text, ink, y| in_col(Scene.data(fit_text(measure, text, column_size, col_room), column_size, ink), col_right, y, Right)
		more = |n, y| if (n > 0) [in_col(Scene.data(Scroll.more_text(n, "below"), Scroll.more_size, ink_faint), colb.x + Theme.card_pad, y, Left)] else []
		row_y = |i| row1_y(model) + 18.0 + U64.to_f32(i) * 16.0
		splits =
			if from_laps(model) {
				shown = shown_list(model)
				n = List.len(shown.lines)
				held = if (shown.held > 0) [in_col(Scene.data(held_text(shown.held), Scroll.more_size, ink_faint), colb.x + Theme.card_pad, row_y(n), Left)] else []
				List.join([
					[col(lap_head(model.trace.laps.pool), ink_muted, row1_y(model))],
					List.map_with_index(shown.lines, |l, i| col(l, ink_faint, row_y(i))),
					held,
					[col(per_text(model.trace.unit, model.units), ink_muted, row_y(n + List.len(held)))],
				])
			} else if !(List.is_empty(shown_splits(model))) or splits_more(model) != "" {
				shown = shown_splits(model)
				List.join([
					[col(split_head(model.trace.unit, model.units), ink_muted, row1_y(model))],
					List.map_with_index(shown, |r, i| col(split_row(model, r), ink_faint, row1_y(model) + 18.0 + U64.to_f32(i) * 16.0)),
					more(List.len(model.trace.splits) - List.len(shown), if (List.is_empty(shown)) row1_y(model) + 18.0 else row1_y(model) + 18.0 + U64.to_f32(List.len(shown) - 1) * split_pitch + column_size + Scroll.more_gap),
				])
			} else {
				[]
			}
		# a lifting session's exercises line, on the card's first row after
		# the key, cut to the card's room
		lift =
			if Str.is_empty(lift_line(model)) {
				[]
			} else {
				x = lift_x(model, measure)
				[in_chart(Scene.data(fit_text(measure, lift_line(model), key_size, cin_right - x), key_size, ink_muted), x, row1_y(model), Left)]
			}
		# The plot is blank for one of two reasons, and they must not read
		# alike. A LOAD IN FLIGHT: only the boot-cached session is in memory,
		# so switching to any other blanks the plot until its samples arrive
		# off the main loop (trace.loading, latched from the fetch spawn) -
		# saying "no samples" there is a lie the athlete reads as data loss.
		# GENUINELY EMPTY: the session is loaded and its chosen channel holds
		# nothing - the menu gates on the stream key being present, an empty
		# array passes that, and the CASE prefers watts, so an empty watts
		# array blanks the plot while a full heart-rate array sits beside it;
		# a failed query blanks the same way. That blank says why. An empty
		# picker says what fills it, wrapped to the panel's width: the first run
		# while no activity exists, else a session synced with its stream.
		plot =
			if plot_gone(model, measure) {
				[in_chart(Scene.prose(gone_text, 13.0, Theme.ink_faint), cin.x, (geom(model, measure)).top, Left)]
			} else if List.is_empty(model.trace.samples) {
				if model.trace.loading {
					[in_chart(Scene.data("loading the trace", 13.0, ink_muted), chart.x + chart.w / 2.0, chart.y + chart.h / 2.0, Center)]
				} else if !(List.is_empty(model.trace.ids)) {
					[in_chart(Scene.data("this session's stream holds no plottable samples", 13.0, ink_muted), chart.x + chart.w / 2.0, chart.y + chart.h / 2.0, Center)]
				} else {
					List.map_with_index(Wrap.to_width(empty_text(model), cin.w, |s| measure(s, 15.0, Prose)), |ln, i| in_chart(Scene.prose(ln, 15.0, ink_muted), cin.x, cin.y + U64.to_f32(i) * 19.0, Left))
				}
			} else {
				g = geom(model, measure)
				# the zoom's note: at the comparison row's end where no comparison
				# stands there, else in the plot's top-left corner, and left out
				# where no spot is clear
				zoom =
					if model.trace.zoom > 1.01 {
						[Scene.free(measure, Scene.data(zoom_text(model.trace.zoom), 11.0, ink_muted), List.concat(if (compare_row(model, measure).is_ok()) [] else [{ x: cin_right, y: row2_at(model, measure), align: Right }], [{ x: g.left + 8.0, y: g.top + 4.0, align: Left }, { x: g.left + 8.0, y: g.top + 20.0, align: Left }]), 2, chart)]
					} else {
						[]
					}
				List.join([
					Chart.tick_texts(measure, y_ticks(model, g), box(g), 0, chart),
					Chart.side_texts(measure, side_ticks(model, g), box(g), 0, chart),
					Chart.x_texts(measure, inside_x(measure, List.map(x_grid(model, g), |gx| { x: gx.x, label: fmt_clock(gx.s) }), chart), box(g), chart),
					zoom,
					note_texts(model, measure, chart),
					wbal_texts(model, measure, g, chart),
					List.map(set_names(model, measure, g), |s| in_chart(Scene.data(s.name, Theme.tick_size, ink_muted), s.x, name_y(g, s.row), Center)),
				])
			}
		# the footer: the trace's own keys, then the keys every view shares.
		# With no session in the picker the session keys move nothing, so the
		# footer holds the tab key and the shared keys alone.
		hint = Chrome.foot(model, measure, if (List.is_empty(model.trace.ids)) bare_hint_text else "${hint_for(offered(model))}   ${keys_text}")
		List.join([head, picker, lift, work_texts(model, measure, chart), splits, plot, hint])
	}

	# what the ticks, the zoom note and the shared keys keep off: the chrome
	obstacles : Ui.Model, Scene.Measure -> Labels.Obstacles
	obstacles = |model, measure| { boxes: Chrome.boxes(model, measure), segs: [] }

	# the shapes no text may cover but its own: the pills, the layer
	# toggles, the cards and the key's samples
	marks : Ui.Model, Scene.Measure -> List(Labels.Mark)
	marks = |model, measure|
		List.join([
			Chrome.marks(model),
			Segmented.marks(control(model, measure)),
			boxes(model, measure),
			List.map(keys(model, measure), |k| { key: "the ${k.text} key", box: key_box(k) }),
		])

	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		Marks.draw!(frame, shapes(model, measure))
		Marks.draw!(frame, Segmented.shapes(control(model, measure), model.mouse_x, model.mouse_y))
		Scene.draw!(frame, model, scene(model, measure))
		Ok({})
	}

	# the cards, then the chart under the text: the session's blocks while
	# that layer is on, the grid, the ghost, the live trace, and heart rate
	# over them with its axis's ticks while that layer is on, each line
	# clipped to the plot; then the key's samples
	shapes : Ui.Model, Scene.Measure -> List(Marks.Shape)
	shapes = |model, measure| List.join([Marks.boxes(boxes(model, measure)), Chart.shapes(series(model, measure)), BestsNote.shapes(note_placed(model, measure), key_x0), BestsNote.shapes(work_note_placed(model, measure), key_x0)])

	# A plot that cannot keep plot_least once the rows over it have taken
	# their room gives way with its axes: one line takes its place
	# (gone_text), as on every page too short for its parts.
	plot_gone : Ui.Model, Scene.Measure -> Bool
	plot_gone = |model, measure| !(List.is_empty(model.trace.samples)) and !(Chrome.keeps_charts(model.win)) and (geom(model, measure)).ph < plot_least

	plot_least : F32
	plot_least = 40

	gone_text : Str
	gone_text = "the curve is hidden - make the window taller"

	series : Ui.Model, Scene.Measure -> List(Chart.Series)
	series = |model, measure|
		if List.is_empty(model.trace.samples) or plot_gone(model, measure) {
			[]
		} else {
			g = geom(model, measure)
			x_min = g.left
			x_max = g.left + g.pw
			total_s = model.trace.dur
			# Segments carry SECONDS while the trace is downsampled samples, so
			# both map through the session's own duration rather than through
			# each other's index (live_pieces).
			sv = lens(model)
			sx = |sec| cam_on(sv, g, sec / total_s)
			# blocks clamp to the plot edges; one fully outside draws nothing
			spans = List.keep_oks(
				model.trace.segs,
				|sg| {
					x0 = F32.max(x_min, sx(I64.to_f32(sg.start_s)))
					x1 = F32.min(x_max, sx(I64.to_f32(sg.start_s + sg.dur_s)))
					if (x1 > x0) Ok({ box: { x: x0, y: g.top, w: F32.max(x1 - x0, 1.0), h: g.ph }, kind: block_kind(sg.kind) }) else Err(Outside)
				},
			)
			grid = [
				Grid({ ys: List.map(y_ticks(model, g), |t| t.y), x0: x_min, x1: x_max }),
				TimeGrid({ xs: List.map(x_grid(model, g), |gx| gx.x), y0: g.top, y1: g.top + g.ph }),
			]
			# The ghost rides the SAME seconds-per-pixel as the live trace, so
			# a shorter session honestly ends early instead of stretching to
			# fit, and a longer one stops at the edge: the part past the plot
			# is clipped away.
			ghost =
				if List.len(model.trace.ghost) > 1 {
					gn = List.len(model.trace.ghost) - 1
					gv = lens(model)
					gdur = model.trace.ghost_dur
					gx = |i| cam_on(gv, g, (gdur * U64.to_f32(i) / U64.to_f32(gn)) / total_s)
					List.map(pieces(g, model.trace.ghost, gx), |pts| Ghost({ pts: Chart.clip(pts, x_min, x_max) }))
				} else {
					[]
				}
			live = if (from_laps(model)) [Repeats({ boxes: repeat_boxes(model, g), role: line_role(model.trace.unit, sel_sport(model)) }), Brackets({ spans: List.map(named_marks(model, measure, g), |m| { x0: m.x0, x1: m.x1 }), y: bracket_y(g) })] else List.map(live_pieces(model, g), |pts| Line({ pts, role: live_role(model), how: Straight }))
			hr = if (hr_drawn(model)) hr_series(model, g) else if (wbal_drawn(model)) wbal_series(model, g) else []
			blocks = if (blocks_drawn(model)) [Blocks({ spans: spans, sport: sel_sport(model) })] else []
			key = List.map(keys(model, measure), |k| if (k.dot) Dots({ pts: [key_dot_c(k)], size: Event, role: k.role }) else if (k.square) Swatch({ box: key_box(k), role: k.role }) else Key({ x: k.x, y: (key_box(k)).y, role: k.role, beside: k.beside }))
			# the comparison row's line, in the compared session's own ink
			compare_key = match compare_row(model, measure) {
				Ok(c) => [Ghost({ pts: [{ x: c.swatch.x, y: c.swatch.y + c.swatch.h / 2.0 }, { x: c.swatch.x + c.swatch.w, y: c.swatch.y + c.swatch.h / 2.0 }] })]
				Err(_) => []
			}
			List.join([blocks, grid, ghost, live, hr, key, compare_key])
		}

	# This session's heart rate over its primary, on the heart-rate scale
	# and the trace's own camera, broken where the stream holds no beat,
	# and the marks joining its axis's labels to it at the plot's right.
	hr_series : Ui.Model, Geom -> List(Chart.Series)
	hr_series = |model, g| {
		s = hr_scale(model.trace.hr)
		b = box(g)
		nlast = List.len(model.trace.hr) - 1
		hxv = lens(model)
		hx = |i| if (nlast == 0) (g.left) else cam_on(hxv, g, U64.to_f32(i) / U64.to_f32(nlast))
		runs = hr_runs(model.trace.hr, |i, v| { x: hx(i), y: Chart.y_at(s, b, v) })
		List.append(
			List.map(runs, |pts| Beside({ pts: Chart.clip(pts, g.left, g.left + g.pw), role: HeartRate })),
			SideTicks({ x: g.left + g.pw, ys: List.map(hr_ticks(model, g), |t| t.y), role: HeartRate }),
		)
	}

	# This session's W' balance over its power, on the kJ scale and the
	# trace's own camera: a dashed level at W', where full is; one
	# unbroken line (a balance of zero is a reading, not a gap); a dot on
	# its lowest point while that point is in view; and the marks joining
	# its axis's labels to it at the plot's right.
	wbal_series : Ui.Model, Geom -> List(Chart.Series)
	wbal_series = |model, g| {
		line = model.trace.wbal.line
		s = wbal_scale(model.trace.wbal.w_prime_kj)
		b = box(g)
		pts = wbal_pts(model, g)
		low = match wbal_low(model, g) {
			Ok(p) => [Dots({ pts: [p], size: Event, role: wbal_role })]
			Err(_) => []
		}
		List.concat(
			[
				Level({ y: Chart.y_at(s, b, model.trace.wbal.w_prime_kj), x0: g.left, x1: g.left + g.pw, role: wbal_role }),
				Beside({ pts: Chart.clip(pts, g.left, g.left + g.pw), role: wbal_role }),
				SideTicks({ x: g.left + g.pw, ys: List.map(wbal_ticks(model, g), |t| t.y), role: wbal_role }),
			],
			if (List.is_empty(line)) [] else low,
		)
	}

	# the line's points on the trace's camera
	wbal_pts : Ui.Model, Geom -> List(Labels.Pt)
	wbal_pts = |model, g| {
		line = model.trace.wbal.line
		s = wbal_scale(model.trace.wbal.w_prime_kj)
		nlast = List.len(line) - 1
		wxv = lens(model)
		wx = |i| if (nlast == 0) (g.left) else cam_on(wxv, g, U64.to_f32(i) / U64.to_f32(nlast))
		List.map_with_index(line, |v, i| { x: wx(i), y: Chart.y_at(s, box(g), v) })
	}

	# the line's lowest point, the first of equals, while it is in view
	wbal_low : Ui.Model, Geom -> Try(Labels.Pt, [OutOfView])
	wbal_low = |model, g| {
		pts = wbal_pts(model, g)
		lowest = List.fold(
			pts,
			Err(OutOfView),
			|acc, p| match acc {
				Ok(q) => if (p.y > q.y) Ok(p) else acc
				Err(_) => Ok(p)
			},
		)
		match lowest {
			Ok(p) if p.x >= g.left and p.x <= g.left + g.pw => Ok(p)
			_ => Err(OutOfView)
		}
	}

	# W' and the lowest balance as their labels say them, in kJ to a tenth
	kj_text : F32 -> Str
	kj_text = |kj| Fmt.tenths(F32.round_to_i64_try(kj * 10.0) ?? 0)

	# the reason's rows as a note draws them, from the card's inner left edge
	note_texts : Ui.Model, Scene.Measure, Labels.Rect -> List(Labels.Label(Scene.Item))
	note_texts = |model, measure, chart| BestsNote.texts(measure, note_placed(model, measure), key_x0, chart)

	# While W' balance is drawn: "W' 7.8 kJ" in the muted ink over the
	# dashed level at its right end, under it where the level is too near
	# the plot's top, and "2.4 kJ left" in the bright ink beside the
	# lowest point's dot, the engine's lowest balance (`min_j`), at the
	# first spot low_spot finds clear of the power line; with none clear
	# the dot is drawn alone.
	wbal_texts : Ui.Model, Scene.Measure, Geom, Labels.Rect -> List(Labels.Label(Scene.Item))
	wbal_texts = |model, measure, g, chart|
		if wbal_drawn(model) {
			s = wbal_scale(model.trace.wbal.w_prime_kj)
			ly = Chart.y_at(s, box(g), model.trace.wbal.w_prime_kj)
			right = g.left + g.pw - 8.0
			full = Scene.kept(measure, Scene.data("W′ ${kj_text(model.trace.wbal.w_prime_kj)} kJ", key_size, Theme.ink_muted), [{ x: right, y: ly - key_size - 6.0, align: Right }, { x: right, y: ly + 6.0, align: Right }], 1, chart)
			low = match low_spot(model, measure, g) {
				Ok(a) => [Scene.kept(measure, Scene.data(low_text(model), key_size, Theme.ink), [a], 1, chart)]
				Err(_) => []
			}
			List.prepend(low, full)
		} else {
			[]
		}

	low_text : Ui.Model -> Str
	low_text = |model| "${kj_text(model.trace.wbal.low_kj)} kJ left"

	# Where the lowest point's label goes: beside its dot, right of it and
	# then left, just below it and then just above, then a row further
	# away each way, until a spot inside the plot keeps the label's box,
	# low_pad wider each way, off every drawn piece of the power line.
	low_spot : Ui.Model, Scene.Measure, Geom -> Try(Scene.Anchor, [NoRoom])
	low_spot = |model, measure, g|
		match wbal_low(model, g) {
			Err(_) => Err(NoRoom)
			Ok(p) => {
				w = measure(low_text(model), key_size, Data)
				line = live_pieces(model, g)
				rows = (F32.round_to_u64_try(g.ph / low_step) ?? 0) + 1
				spots = List.join_map(
					List.map_with_index(List.repeat({}, rows), |_u, k| U64.to_f32(k) * low_step),
					|d| [
						{ x: p.x + 8.0, y: p.y + 4.0 + d, align: Left },
						{ x: p.x - 8.0, y: p.y + 4.0 + d, align: Right },
						{ x: p.x + 8.0, y: p.y - key_size - 4.0 - d, align: Left },
						{ x: p.x - 8.0, y: p.y - key_size - 4.0 - d, align: Right },
					],
				)
				clear = |a| {
					b = anchor_box(a, w)
					inside = b.x >= g.left and b.x + b.w <= g.left + g.pw and b.y >= g.top and b.y + b.h <= g.top + g.ph
					inside and !(line_crosses(line, pad_box(b, low_pad)))
				}
				(List.first(List.keep_if(spots, clear))).map_err(|_| NoRoom)
			}
		}

	low_step : F32
	low_step = 16.0

	low_pad : F32
	low_pad = 2.0

	# a label's box from its anchor, `w` wide and key_size high
	anchor_box : Scene.Anchor, F32 -> Labels.Rect
	anchor_box = |a, w|
		match a.align {
			Left => { x: a.x, y: a.y, w, h: key_size }
			Center => { x: a.x - w / 2.0, y: a.y, w, h: key_size }
			Right => { x: a.x - w, y: a.y, w, h: key_size }
		}

	pad_box : Labels.Rect, F32 -> Labels.Rect
	pad_box = |b, d| { x: b.x - d, y: b.y - d, w: b.w + 2.0 * d, h: b.h + 2.0 * d }

	# the power line as drawn: each piece of the primary trace on the
	# trace's camera, clipped to the plot
	live_pieces : Ui.Model, Geom -> List(List(Labels.Pt))
	live_pieces = |model, g| {
		nlast = List.len(model.trace.samples) - 1
		txv = lens(model)
		tx = |i| if (nlast == 0) (g.left) else cam_on(txv, g, U64.to_f32(i) / U64.to_f32(nlast))
		List.map(pieces(g, model.trace.samples, tx), |pts| Chart.clip(pts, g.left, g.left + g.pw))
	}

	# whether any segment of the pieces touches a box, a piece of one point
	# by that point
	line_crosses : List(List(Labels.Pt)), Labels.Rect -> Bool
	line_crosses = |line, b|
		List.any(
			line,
			|pts|
				if List.len(pts) == 1 {
					List.any(pts, |q| seg_hits(q, q, b))
				} else {
					List.any(List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), |a, c| { a, c }), |s| seg_hits(s.a, s.c, b))
				},
		)

	# whether the segment from a to c touches a box, by clipping it to the
	# box's four edges (Liang and Barsky)
	seg_hits : Labels.Pt, Labels.Pt, Labels.Rect -> Bool
	seg_hits = |a, c, b| {
		dx = c.x - a.x
		dy = c.y - a.y
		edges = [{ p: 0.0 - dx, q: a.x - b.x }, { p: dx, q: b.x + b.w - a.x }, { p: 0.0 - dy, q: a.y - b.y }, { p: dy, q: b.y + b.h - a.y }]
		walked = List.fold(
			edges,
			Ok({ lo: 0.0, hi: 1.0 }),
			|acc, e|
				match acc {
					Err(_) => acc
					Ok(t) =>
						if e.p == 0.0 {
							if (e.q < 0.0) Err(Outside) else acc
						} else {
							u = e.q / e.p
							if e.p < 0.0 {
								if (u > t.hi) Err(Outside) else Ok({ ..t, lo: F32.max(t.lo, u) })
							} else {
								if (u < t.lo) Err(Outside) else Ok({ ..t, hi: F32.min(t.hi, u) })
							}
						}
				},
		)
		match walked {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
	}

	# the runs of consecutive beats above zero, each as its points; a zero
	# is a stretch the strap did not read, and a run of one point draws no
	# line and is left out
	hr_runs : List(F32), (U64, F32 -> Labels.Pt) -> List(List(Labels.Pt))
	hr_runs = |hr, at| {
		walked = List.fold_with_index(
			hr,
			{ done: [], run: [] },
			|st, v, i| if (v > 0.0) { done: st.done, run: List.append(st.run, at(i, v)) } else { done: List.append(st.done, st.run), run: [] },
		)
		List.keep_if(List.append(walked.done, walked.run), |r| List.len(r) > 1)
	}

	# a detected block's kind as the chart shades it
	block_kind : Str -> [Work, Rest, Other]
	block_kind = |kind| if (kind == "work") Work else if (kind == "recovery") Rest else Other

	# The live trace's role: heart rate in the heart-rate red on every
	# sport, lifting included; power and pace in the session's sport colour.
	# Raw samples run straight, each point a measurement.
	line_role : Str, Str -> Chart.Role
	line_role = |unit, sport| if (unit == "bpm") HeartRate else Sport(sport)

	# the live line's role as drawn: a sport with no colour of its own wears
	# the faint grey a compared session also wears, so while one shows the
	# live line takes the muted ink, apart from it
	live_role : Ui.Model -> Chart.Role
	live_role = |model| {
		r = line_role(model.trace.unit, sel_sport(model))
		if (model.trace.ghost_day != "" and r != HeartRate and Chart.color(r) == Theme.other_c) Neutral else r
	}
}

# heart rate is red whatever the sport; power and pace wear the sport's
# colour
expect Chart.color(Trace.line_role("bpm", "WeightTraining")) == Theme.hr_c and Chart.color(Trace.line_role("bpm", "Ride")) == Theme.hr_c and Chart.color(Trace.line_role("bpm", "Run")) == Theme.hr_c
expect Chart.color(Trace.line_role("W", "Ride")) == Theme.sport_color("Ride") and Chart.color(Trace.line_role("W", "Ride")) != Theme.hr_c and Chart.color(Trace.line_role("min/km", "Run")) == Theme.sport_color("Run")

# the family gate matches the engine's: WeightTraining and Workout hold sets;
# a ride, and a yoga class the engine's strength class covers but its sets
# rebuild does not, hold none
expect Trace.strength_session("WeightTraining") and Trace.strength_session("Workout")
expect !Trace.strength_session("Ride") and !Trace.strength_session("Yoga")
expect Trace.no_sets_note(Bool.True) == "no sets read - the description holds text no adapter parsed"
expect Trace.no_sets_note(Bool.False) == "no sets logged"
# a lifting session's line counts each exercise once, however many rows
# it was logged in, and with no rows says which absence it is
expect {
	row = |name| { exercise: name, sets: 3, reps: 8, kg: 10.0, hold_s: 0, per_side: Bool.False }
	Trace.exercises_text({ rows: [row("Squat"), row("Row"), row("Squat")], pasted: Bool.False }) == "2 exercises - sets on the lifts tab"
		and Trace.exercises_text({ rows: [row("Plank")], pasted: Bool.False }) == "1 exercise - sets on the lifts tab"
		and Trace.exercises_text({ rows: [], pasted: Bool.True }) == Trace.no_sets_note(Bool.True)
		and Trace.exercises_text({ rows: [], pasted: Bool.False }) == "no sets logged"
}
# the column takes what it wants up to its share of the plot's room, and
# never a negative width
expect Trace.panel_room(300.0, 1600.0) == 300.0
expect Trace.panel_room(900.0, 1000.0) == 450.0
expect Trace.panel_room(300.0, -50.0) == 0.0

# a line held to a width keeps its longest opening run of whole words
# that fits, never three dots, and nothing where its first word does not fit
expect {
	m = |t, size, _face| U64.to_f32(Str.count_utf8_bytes(t)) * size * 0.5
	Trace.fit_text(m, "Morning Run", 10.0, 100.0) == "Morning Run"
		and Trace.fit_text(m, "Morning Run with friends", 10.0, 60.0) == "Morning Run"
		and Trace.fit_text(m, "Caf\u(E9) Ride", 10.0, 35.0) == "Caf\u(E9)"
		and Trace.fit_text(m, "Morning Run", 10.0, 5.0) == ""
}

# A pace sample stands at its pace, faster higher, inside the plot. A stop
# and a GPS jump past the fitted range do not draw: the line breaks into
# the runs between them, and no point of it lies on the plot's edge. A
# watts or heart-rate trace draws every sample, nothing included.
expect {
	g = { left: 0.0, top: 100.0, pw: 500.0, ph: 400.0, s: Trace.value_scale([2.5, 3.7, 3.0], [], 1000.0), pace: 1000.0, rows: 0 }
	w = { left: 0.0, top: 100.0, pw: 500.0, ph: 400.0, s: Trace.value_scale([150.0, 300.0], [], 0.0), pace: 0.0, rows: 0 }
	runs = Trace.pieces(g, [0.0, 0.0, 2.5, 3.0, 3.7, 0.0, 3.0, 3.0, 50.0, 3.7], |i| U64.to_f32(i))
	Trace.y_at(g, 3.7) < Trace.y_at(g, 3.0) and Trace.y_at(g, 3.0) < Trace.y_at(g, 2.5)
		and Trace.y_at(g, 3.7) > 100.0 and Trace.y_at(g, 2.5) < 500.0
		and List.map(runs, |r| List.map(r, |p| p.x)) == [[2.0, 3.0, 4.0], [6.0, 7.0]]
		and List.all(List.join(runs), |p| p.y > 100.0 and p.y < 500.0)
		and !(Trace.drawn(g, 0.0)) and !(Trace.drawn(g, 50.0))
		and List.len(Trace.pieces(w, [0.0, 150.0, 300.0], |i| U64.to_f32(i))) == 1
		and Trace.y_at(w, 0.0) == 500.0
}

# both traces share one pace scale: a slower compared session widens it
expect {
	alone = Trace.value_scale(List.repeat(3.5, 40), [], 1000.0)
	both = Trace.value_scale(List.repeat(3.5, 40), List.repeat(2.5, 40), 1000.0)
	both.hi > 1000.0 / 2.5 and alone.hi < 1000.0 / 2.5
}

# a pace trace's ticks are round paces, the fastest on top with the unit
expect {
	s = Trace.value_scale(List.join([List.repeat(2.5, 60), List.repeat(3.7, 30), List.repeat(0.0, 10)]), [], 1000.0)
	ts = Trace.ticks_in(Units.pace_unit(Metric), s, 1000.0, { x: 0.0, y: 100.0, w: 500.0, h: 434.0 })
	List.map(ts, |t| t.label) == ["6:30", "6:00", "5:30", "5:00", "4:30 ${Trace.unit_word(Units.pace_unit(Metric))}"]
}

# A heart-rate axis starts at its lowest beat rounded down to 25, a
# dropout of no beat aside, and a watts axis at zero
expect Trace.hr_floor([0.0, 97.0, 125.0, 110.0]) == 75.0 and Trace.hr_floor([]) == 0.0
	and (Trace.scale_for("bpm", [95.0, 125.0], [], 0.0)).lo == 75.0 and (Trace.scale_for("W", [150.0, 300.0], [], 0.0)).lo == 0.0
	and List.all(Trace.grid_in({ lo: 75.0, hi: 140.0 }), |g| g.v > 75.0 and g.v < 140.0)

# a set's short name keeps its count and distance and drops the unit
expect Trace.short_name("9 × 100 m") == "9×100" and Trace.short_name("500 m") == "500" and Trace.short_name("400 yd") == "400" and Trace.short_name("") == ""
