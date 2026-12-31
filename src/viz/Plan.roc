import rr.Color
import rr.Draw
import Marks
import core.Fmt
import core.Say
import core.Sports
import core.Units
import core.Weather
import Chart
import Chrome
import Days
import Db
import Labels
import Scene
import Scroll
import Theme
import Ui
import Wrap

Plan :: [].{
	# The command-and-progress view: today's prescription (or, once it is
	# done, its result) in a card, the whole Mon-Sun week plus the days ahead
	# with what happened on each, the week as a row of day pips, the load
	# strip, and the coach corner - the bus made visible.

	# A session type's meaning, which picks its colour through Chart: the
	# intensity it is ridden at, easy for endurance, moderate for
	# threshold, hard for vo2max, and lifting's own colour for strength. A
	# type with none of these (rest, or one the coach named) wears the
	# faint ink.
	type_role : Str -> Try(Chart.Role, [NoRole])
	type_role = |typ|
		if (typ == "threshold") Ok(Moderate)
		else if (typ == "vo2max" or typ == "vo2") Ok(Hard)
		else if (typ == "endurance") Ok(Easy)
		else if (typ == "strength") Ok(Strength)
		else Err(NoRole)

	type_color : Str -> Color.Rgba
	type_color = |typ|
		match type_role(typ) {
			Ok(role) => Chart.color(role)
			Err(_) => Theme.ink_faint
		}

	# What became of one planned day. A skipped session that names a
	# substitute is its own kind: the athlete trained, just not as written.
	# A rest day reads Rested once its date has passed with under 1.0 load on
	# a day daily_load covers, the rule the engine's `week` and `plan` apply;
	# a day daily_load has not reached stays Open. Future is an open day after
	# today, and NoSession is a weekday the plan holds nothing for. Unlinked
	# is an activity of the week no session claims, listed as `week` lists it;
	# it is no part of the plan, so it colours no pip.
	DayKind : [Done, Substituted, Skipped, Rested, Open, Future, NoSession, Unlinked]

	kind_of : Db.PlanRow -> DayKind
	kind_of = |p|
		if (p.status == "unlinked") Unlinked
		else if (p.status == "done") Done
		else if (p.status == "skipped") (if (p.sub_id > 0) Substituted else Skipped)
		else if (p.typ == "rest" and p.past and p.day_load_known and p.day_load < 1.0) Rested
		else if (p.past or p.today) Open
		else Future

	# One kind per weekday, Monday first, so a pip's position is its day and
	# never its rank among completed sessions.
	week_kinds : List(Db.PlanRow) -> List(DayKind)
	week_kinds = |rows|
		List.map(
			[0, 1, 2, 3, 4, 5, 6],
			|i| match List.find_first(rows, |p| p.wi == i and kind_of(p) != Unlinked) {
				Ok(p) => kind_of(p)
				Err(_) => NoSession
			},
		)

	pip_color : DayKind -> Color.Rgba
	pip_color = |k| match k {
		Done => Chart.color(Reward)
		Substituted => Color.with_alpha(Chart.color(Reward), Theme.a_running)
		Skipped => Color.with_alpha(Chart.color(Alarm), Theme.a_dim)
		Rested => Color.with_alpha(Chart.color(Form), Theme.a_pip)
		Open => Color.with_alpha(Theme.ink_muted, Theme.a_pip)
		Future => Color.with_alpha(Theme.ink_faint, Theme.a_track)
		NoSession => Color.with_alpha(Theme.ink_faint, Theme.a_pip_none)
		Unlinked => Color.with_alpha(Theme.ink_faint, Theme.a_pip_none)
	}

	# What a ladder row's type pill says. A planned session's pill names its
	# session type as the coach wrote it, in words (type_words). An unlinked
	# activity's names its sport in the plain words every surface uses for
	# it (core Sports.plain_name), "strength" for a WeightTraining session,
	# or the first of those words when the whole name is wider than `room`.
	chip_text : Db.PlanRow, F32, (Str -> F32) -> Str
	chip_text = |p, room, width|
		if p.status != "unlinked" {
			type_words(p.typ)
		} else {
			name = Sports.plain_name(p.typ)
			if (width(name) <= room) name else (List.first(Str.split_on(name, " "))) ?? name
		}

	# A session type in words: the coach's stored type with each underscore
	# read as a space, "easy_run" as "easy run"; the stored type is left as
	# it is.
	type_words : Str -> Str
	type_words = |typ| Str.replace_each(typ, "_", " ")

	# The right-hand status word of a ladder row. A session completed by an
	# activity from another day names that day, so the row does not imply
	# the work happened on the date it was prescribed for. A session on a day
	# gone by that nobody did reads "not done", never "open", which reads as
	# still to come; "open" stays for the days ahead.
	not_done_text : Str
	not_done_text = "not done"

	status_text : Db.PlanRow -> Str
	status_text = |p| match kind_of(p) {
		Done => if (p.done_day != "" and p.done_day != p.day) "done ${p.done_day}" else "done"
		Substituted => "skipped"
		Skipped => "skipped"
		Rested => "rested"
		Open => if (p.today) "" else if (p.past) not_done_text else "open"
		Future => ""
		NoSession => ""
		Unlinked => unplanned_text
	}

	# the status of an activity no planned session claims, in a word an
	# athlete reads without knowing the engine links sessions to activities
	unplanned_text : Str
	unplanned_text = "done, not planned"

	# An unclaimed activity on a day whose planned session is still open is
	# not unplanned: the engine pairs the two only when the session is
	# completed with it (`stride complete`) or skipped for it, so until then
	# it reads as not matched yet.
	unmatched_text : Str
	unmatched_text = "not matched yet"

	# a ladder row's status word among the rows it is listed with: an
	# unclaimed activity's by whether an open session stands on its day,
	# every other row's its own (status_text)
	row_status : List(Db.PlanRow), Db.PlanRow -> Str
	row_status = |rows, p|
		if (kind_of(p) == Unlinked and List.any(rows, |q| q.day == p.day and q.status == "open")) unmatched_text else status_text(p)

	# The week's planned sessions and its unlinked activities in one ladder,
	# by day and, within a day, the plan first, as `week` orders them.
	with_unlinked : List(Db.PlanRow), List(Db.PlanRow) -> List(Db.PlanRow)
	with_unlinked = |plan, unlinked|
		if List.is_empty(unlinked) {
			plan
		} else {
			keyed = List.map_with_index(List.concat(plan, unlinked), |p, i| { p, i, u: if (p.status == "unlinked") 1.I64 else 0.I64 })
			sorted = List.sort_with(
				keyed,
				|x, y| {
					d = x.p.wi.order_relative_to(y.p.wi)
					if (d != Same) d else {
						k = x.u.order_relative_to(y.u)
						if (k != Same) k else x.i.order_relative_to(y.i)
					}
				},
			)
			List.map(sorted, |e| e.p)
		}

	watts_str : F64 -> Str
	watts_str = |w| I64.to_str(w.round_to_i64_try().ok_or(0))

	# the detected mean work watts as a share of the target watts, rounded
	# to a whole percent: the quantity `stride complete` reports as watts_pct
	pct_label : F64, F64 -> Str
	pct_label = |detected, target|
		if (target <= 0.0) "" else "${watts_str(detected / target * 100.0)}%"

	# a power target beside the detected power work reps of the linked
	# activity, each side stated only when it is known; any other target
	# (heart rate, zone, pace, RPE) beside the result `complete` stored for
	# it, in the CLI's own words
	target_text : Db.PlanRow -> Str
	target_text = |p| {
		tgt = "${I64.to_str(p.tgt_reps)}x${Fmt.mmss(p.tgt_dur_s)} @ ${watts_str(p.tgt_watts)}W"
		if (p.tgt_reps <= 0) (if (p.tgt_lit == "") "" else if (p.tgt_res == "") "target ${p.tgt_lit}" else "target ${p.tgt_lit}; ${p.tgt_res}")
		else if (p.det_reps <= 0) "target ${tgt}, no power intervals detected"
		else "${I64.to_str(p.det_reps)}x${Fmt.mmss(p.det_dur_s)} @ ${watts_str(p.det_watts)}W - ${pct_label(p.det_watts, p.tgt_watts)} of ${tgt}"
	}

	# what happened, in one line under the prescription: the linked
	# activity's time in the window's duration form, and its load, or that
	# it has none when analyze scored it with no load model
	result_text : Db.PlanRow -> Str
	result_text = |p| {
		why = if (p.reason == "") "skipped" else "skipped: ${p.reason}"
		match kind_of(p) {
			Done => {
				name = if (p.act_name == "") "linked activity" else p.act_name
				load = if (p.act_load_known) "load ${I64.to_str(p.act_load)}" else "load unscored"
				base = "${name} - ${Db.duration_text(p.act_secs)} - ${load}"
				tt = target_text(p)
				if (tt == "") base else "${base} - ${tt}"
			}
			Substituted => if (p.sub_name == "") why else "${why} -> ${p.sub_name}"
			Skipped => why
			Rested => "no load on the day"
			_ => ""
		}
	}

	# Today's card: the prescription in full until the day has an outcome,
	# then the outcome. The coach's words wrap whole and the card grows by
	# their lines: a cut instruction can read as another one. With no
	# session today the card says so, and with no activity on record at all
	# it names the first run instead. An unlinked activity is never today's
	# card: it lists in the ladder, as `week` lists it. Where the whole card
	# would leave the list no whole row (card_pick), the card gives today's
	# prescription to today's row, which the list opens on directly under
	# the card, lit, so it reads once; where the card with its why alone
	# would still leave the list less than a line, it gives the why to that
	# row too and keeps its head. A row taller than the list's room draws
	# the lines the room holds and the scroll walks through it (shown_rows),
	# so every word is reachable.
	Card : { today : Db.PlanRow, head : Str, dlines : List(Str), rlines : List(Str), alines : List(Str), h : F32 }

	today_card : Ui.Model -> Card
	today_card = |model| (sheet(model)).card

	# what today's card gives to today's row: nothing, its prescription, or
	# its prescription and its why
	Give : [Keep, Prescription, Both]

	# what the card gives and the card it leaves, over a list of rows with
	# no why, `heights` tall, each card worded once
	card_pick : Ui.Model, List(F32) -> { give : Give, card : Card }
	card_pick = |model, heights| {
		whole = card_words(model, Keep)
		at = whole_anchor(model)
		first = (List.get(heights, at)) ?? 0.0
		if !(whole.today.today and whole.today.detail != "") or (list_room(model, whole.h, heights, off_at(heights, at))).room >= first {
			{ give: Keep, card: whole }
		} else {
			half = card_words(model, Prescription)
			if ((list_room(model, half.h, heights, off_at(heights, today_index(model)))).room >= row_pitch) { give: Prescription, card: half } else { give: Both, card: card_words(model, Both) }
		}
	}

	# The list's top and room under a card `card_h` tall, its rows
	# `heights` resting at pixel offset `off`: a list that overflows its
	# room and rests past its first row keeps the room of its "more above"
	# line over the first row it shows. The sheet and card_pick both read
	# it; the room may fall short of a row, and the ladder floors it at 30.
	list_room : Ui.Model, F32, List(F32), F32 -> { base : F32, top : F32, room : F32 }
	list_room = |model, card_h, heights, off| {
		base = 100.0 + head_drop(model) + card_h + Theme.card_gap + Theme.card_pad
		foot = model.win.h - list_foot - strip_more(model)
		over = List.fold(heights, 0.0, |a, h| a + h) > (foot - base).max(30.0)
		top = if (over and off > 0.5) base + Scroll.more_room else base
		{ base, top, room: foot - top }
	}

	# the pixel offset that rests the list on row `i`'s top
	off_at : List(F32), U64 -> F32
	off_at = |heights, i| List.fold(List.take_first(heights, i), 0.0, |a, h| a + h)

	# today's card's row in the plan, the one the card gives its words to
	today_index : Ui.Model -> U64
	today_index = |model| (List.find_last_index(model.plan.rows, |p| p.today and kind_of(p) != Unlinked)) ?? 0

	# The rows the list draws: no row carries its why, but today's while the
	# card gives it (Give).
	rows_for : Ui.Model, Give -> List(Db.PlanRow)
	rows_for = |model, give|
		if give == Both {
			t = today_index(model)
			List.map_with_index(model.plan.rows, |p, i| if (i == t) p else { ..p, rationale: "" })
		} else {
			bare_rows(model)
		}

	bare_rows : Ui.Model -> List(Db.PlanRow)
	bare_rows = |model| List.map(model.plan.rows, |p| { ..p, rationale: "" })

	card_words : Ui.Model, Give -> Card
	card_words = |model, give| {
		plan = model.plan.rows
		win_w = model.win.w
		none = if (Chrome.first_run(model)) Chrome.first_run_text(Chrome.answers(model)) else no_plan_said(Chrome.answers(model))
		blank = { day: "", wi: -1, typ: "", detail: none, rationale: "", status: "open", reason: "", today: Bool.False, past: Bool.False, done_day: "", act_name: "", act_secs: 0, act_load: 0, act_load_known: Bool.False, sub_id: 0, sub_name: "", tgt_reps: 0, tgt_dur_s: 0, tgt_watts: 0.0, tgt_lit: "", tgt_res: "", det_reps: 0, det_dur_s: 0, det_watts: 0.0, day_load_known: Bool.False, day_load: 0.0 }
		today = List.fold(plan, blank, |acc, p| if (p.today and kind_of(p) != Unlinked) p else acc)
		outcome = result_text(today)
		head = if (today.typ == "") "today" else if (outcome == "") "today - ${type_words(today.typ)}" else "today - ${type_words(today.typ)} - ${status_text(today)}"
		body = if (outcome == "") today.detail else outcome
		note = if (outcome == "") today.rationale else today.detail
		# the card's words stop short of its weather block when it shows one
		cols = if (card_cell(model) == Blank or !(wx_shown(model))) Wrap.cols_for(win_w - 160.0, 7.8) else Wrap.cols_for(wx_x(model) - 16.0 - 76.0, 7.8)
		# the prescription is the body until the day has an outcome, then the note
		dlines = if (give != Keep and outcome == "") [] else Wrap.wrap(body, cols)
		rlines = if (give == Both or (give != Keep and outcome != "")) [] else Wrap.wrap(note, cols + 8)
		# a forecast's absence says why on the head line where it fits beside
		# the head at a generous advance per character, else on lines of its
		# own under the card's words, whole
		beside = |w| 76.0 + U64.to_f32(Str.count_utf8_bytes(head)) * 9.0 + 16.0 + U64.to_f32(Str.count_utf8_bytes(w)) * 7.2 <= Theme.right_edge(win_w) - Theme.card_pad
		alines =
			match card_absent(model) {
				Ok(w) if !(beside(w)) => Wrap.wrap(w, cols + 8)
				_ => []
			}
		h = 46.0 + U64.to_f32(List.len(dlines)) * 19.0 + U64.to_f32(List.len(rlines)) * 16.0 + U64.to_f32(List.len(alines)) * 16.0 + 14.0
		{ today, head, dlines, rlines, alines, h }
	}

	# a ladder row's prescription lines: the whole prescription, wrapped
	# to the column and never cut
	row_lines : Db.PlanRow, U64 -> List(Str)
	row_lines = |p, cols| Wrap.wrap(p.detail, cols)

	# the why a row carries, under its prescription and outcome: only today's
	# row, while today's card gives it (rows_for)
	why_lines : Db.PlanRow, U64 -> List(Str)
	why_lines = |p, cols| Wrap.wrap(p.rationale, cols)

	# A row's lines under its head, in order, each with its words, its size
	# and its top: the prescription at 12 points, 18 apart, from the row's
	# text drop, then the outcome and the why at 11, 16 apart. row_height
	# sums the same pitches.
	Part : [Head, Said, Outcome, Why]

	body_lines : Row, F32 -> List({ part : Part, text : Str, size : F32, y : F32 })
	body_lines = |r, drop| {
		parts = List.join([
			List.map(row_lines(r.p, r.cols), |t| { part: Said, text: t, size: 12.0, pitch: 18.0 }),
			List.map(result_lines(r.p, r.cols), |t| { part: Outcome, text: t, size: 11.0, pitch: 16.0 }),
			List.map(why_lines(r.p, r.cols), |t| { part: Why, text: t, size: 11.0, pitch: 16.0 }),
		])
		(List.fold(parts, { y: r.top + drop, out: [] }, |acc, l| { y: acc.y + l.pitch, out: List.append(acc.out, { part: l.part, text: l.text, size: l.size, y: acc.y }) })).out
	}

	# A row's height: the drop its prescription starts at, its prescription
	# and outcome lines and a gap, at least one pitch (row_pitch) and the drop
	# its weather block's lines take past the first (`wx_drop`, block_drop),
	# so every row of one line stands one pitch from the next, written or done.
	row_height : Db.PlanRow, U64, F32, F32 -> F32
	row_height = |p, cols, drop, wx_drop| (drop + U64.to_f32(List.len(row_lines(p, cols))) * 18.0 + U64.to_f32(List.len(result_lines(p, cols)) + List.len(why_lines(p, cols))) * 16.0 + 12.0).max(row_pitch + wx_drop)

	# one row's pitch, a line and its gap
	row_pitch : F32
	row_pitch = 30.0

	# For each of the plan's rows, the drop its weather block's lines take
	# past the first: the first row of each day from today on carries a block
	# (wx_rows) while the tab shows weather, every other row none.
	wx_drops : Ui.Model -> List(F32)
	wx_drops = |model|
		if Chrome.first_run(model) or !(wx_shown(model)) {
			List.map(model.plan.rows, |_| 0.0)
		} else {
			(
				List.fold(
					model.plan.rows,
					{ seen: [], out: [] },
					|acc, p|
						if p.past or List.contains(acc.seen, p.day) {
							{ ..acc, out: List.append(acc.out, 0.0) }
						} else {
							{ seen: List.append(acc.seen, p.day), out: List.append(acc.out, block_drop(block_lines(row_cell(model.plan.wx, model.units, p.day)))) }
						},
				)
			).out
		}

	# a row's outcome wrapped between words to its column, a number never
	# parted from its unit (Wrap.to_room, measured in the data face's cells)
	result_lines : Db.PlanRow, U64 -> List(Str)
	result_lines = |p, cols| Wrap.to_room(|s, _size, _face| U64.to_f32(Str.count_utf8_bytes(s)) * 7.2, result_text(p), 11.0, Data, U64.to_f32(cols) * 7.2)

	# where a row's prescription starts
	text_x : F32
	text_x = 260.0

	# A window narrower than the smallest, as the views are beside the coach
	# panel, has no room for a prescription column right of the type pill:
	# there a row's prescription starts on a line of its own under the day,
	# at the day's x, and keeps a readable column beside the weather block.
	narrow : F32 -> Bool
	narrow = |win_w| !(Theme.full(win_w))

	# A Narrow view (Theme.width) drops the weather column, the today card's
	# and every row's, so a row's words run to the status column.
	wx_shown : Ui.Model -> Bool
	wx_shown = |model| !(Theme.narrow(model.win.w))

	text_at : F32 -> F32
	text_at = |win_w| if (narrow(win_w)) day_x else text_x

	text_drop : F32 -> F32
	text_drop = |win_w| if (narrow(win_w)) 20.0 else 0.0

	# where a row's day starts
	day_x : F32
	day_x = Theme.edge_l + Theme.card_pad

	# The status column's width: its longest word among the plan's rows, at
	# the data face's advance with a margin, so the prescription and the
	# weather block run up to it and no further.
	status_w : Ui.Model -> F32
	status_w = |model| List.fold(model.plan.rows, 0.0, |acc, p| acc.max(U64.to_f32(Str.count_utf8_bytes(row_status(model.plan.rows, p))) * 7.4))

	# where the status column starts; its words end on the ladder card's
	# inner right edge (inner_right)
	status_x : Ui.Model -> F32
	status_x = |model| inner_right(model.win.w) - status_w(model)

	# where a row's weather block starts: a fixed width left of the status
	wx_x : Ui.Model -> F32
	wx_x = |model| status_x(model) - 16.0 - wx_w

	# a row's text column in characters: a day from today on stops short of
	# the weather block, a day gone by runs to the status column
	cols_of : U64, U64, Db.PlanRow -> U64
	cols_of = |cols, wide, p| if (p.past) wide else cols

	# The ladder is one figure in one card (docs/viz.md, "Boxes"): its rows,
	# its scroll hints and scrollbar, and the week's load as its footer
	# line, card_pad inside the card. The card spans the content's two
	# edges, card_gap under today's card, and ends card_foot above the
	# window's bottom, over the coach corner's line. Its rows' room ends
	# list_foot above the window's bottom, so a list that fills it keeps
	# what one that hugs its rows keeps under them: the `more below` line
	# more_gap under the rows, the total line strip_gap under that, and the
	# card's foot card_pad under the total line.
	card_foot : F32
	card_foot = 74.0

	list_foot : F32
	list_foot = card_foot + Theme.card_pad + 13.0 + strip_gap + Scroll.more_room

	# the ladder card's inner right edge, where the status words end
	inner_right : F32 -> F32
	inner_right = |win_w| Theme.right_edge(win_w) - Theme.card_pad

	# The ladder's card hugs the rows it draws whole: under the last of them
	# the line below (below_line) when rows are hidden below or the room
	# cuts a row's lines, the total line strip_gap under that, and card_pad
	# under the total line; never past card_foot above the window's bottom.
	ladder_box_in : Ui.Model, Sheet -> Labels.Rect
	ladder_box_in = |model, sh| {
		lad = sh
		y = lad.card_y
		full = model.win.h - card_foot - y
		count = if (below_line_in(model, sh) != "") Scroll.more_room else 0.0
		hug = (shown_whole_in(model, sh)).bottom + count + strip_gap + 13.0 + strip_more(model) + Theme.card_pad - y
		{ x: Theme.edge_l, y, w: Theme.right_edge(model.win.w) - Theme.edge_l, h: F32.max(0.0, F32.min(full, hug)) }
	}

	ladder_box : Ui.Model -> Labels.Rect
	ladder_box = |model| ladder_box_in(model, sheet(model))

	# where the rows drawn whole start and end on screen, inside the list's
	# room, the list's top with none whole; a last row the room's foot cuts
	# ends where its lines the room shows do (row_foot)
	shown_whole_in : Ui.Model, Sheet -> { top : F32, bottom : F32 }
	shown_whole_in = |model, sh| {
		lad = sh
		rows = sh.whole
		top = ((List.first(rows)).map_ok(|r| r.top) ?? lad.top).max(lad.top)
		bottom = ((List.last(rows)).map_ok(|r| row_foot_in(model, sh, r)) ?? lad.top).min(lad.top + lad.room)
		{ top, bottom }
	}

	shown_whole : Ui.Model -> { top : F32, bottom : F32 }
	shown_whole = |model| shown_whole_in(model, sheet(model))

	# Where a row the list draws ends on screen: its own foot, or, for a
	# row the room's foot cuts (tall), cut_lead under the last of its lines
	# the room holds whole with that lead under it, so the row's highlight,
	# the line below and the card's foot follow its words and leave no empty
	# band under them.
	row_foot_in : Ui.Model, Sheet, Row -> F32
	row_foot_in = |model, sh, r| {
		lad = sh
		if r.top + r.h <= lad.top + lad.room + 0.5 {
			r.top + r.h
		} else {
			ends = List.keep_oks(List.prepend(body_lines(r, text_drop(model.win.w)), { part: Head, text: "", size: 16.0, y: r.top }), |l| if (shows(lad.top, lad.room, l.y, l.size)) Ok(l.y + l.size) else Err(Below))
			List.fold(ends, lad.top, |a, e| a.max(e)) + cut_lead
		}
	}

	# the lead a row's highlight keeps under the last line the room shows of
	# a row its foot cuts, as it keeps 4 over a row's head
	cut_lead : F32
	cut_lead = 4.0

	# whether a line of a row `h` tall from `y` shows: whole inside the
	# room with cut_lead under it, so a row the room cuts ends inside it
	shows : F32, F32, F32, F32 -> Bool
	shows = |top, room, y, h| in_room(top, room - cut_lead, y, h)

	# The line below the list: the count of the rows hidden below, and while
	# the room's foot cuts a row's lines, that row named ahead of the count
	# and the step after it, "today's row continues, 3 more below - scroll
	# down". Today's row, the one a long why makes taller than the room, is
	# named; any other as the row. "" while nothing is below.
	below_line_in : Ui.Model, Sheet -> Str
	below_line_in = |model, sh| {
		lad = sh
		n = (hidden_rows_in(model, sh)).below
		count = if (n > 0) Scroll.more_text(n, "below") else ""
		match List.last(sh.whole) {
			Ok(r) if r.top + r.h > lad.top + lad.room + 0.5 => {
				row = if (r.p.today) "today's row" else "the row"
				if (count == "") "${row} continues - scroll down" else "${row} continues, ${count} - scroll down"
			}
			_ => count
		}
	}

	below_line : Ui.Model -> Str
	below_line = |model| below_line_in(model, sheet(model))

	# The rows the list does not draw: a row the room's edge cuts goes into
	# the count with the rows beyond it, so every row on screen is whole, but
	# a row taller than the room, which the room shows through (tall).
	hidden_rows_in : Ui.Model, Sheet -> { above : U64, below : U64 }
	hidden_rows_in = |_model, sh| {
		s = sh.shown
		n = List.len(s.heights)
		cut_top = (List.first(s.rows)).map_ok(|r| if (r.whole) 0 else 1) ?? 0
		above = U64.min(n, (Scroll.px_hidden(s.heights, s.pos, s.at.bottom - s.at.top)).above + cut_top)
		{ above, below: n - U64.min(n, above + List.len(sh.whole)) }
	}

	hidden_rows : Ui.Model -> { above : U64, below : U64 }
	hidden_rows = |model| hidden_rows_in(model, sheet(model))

	# the list's scroll geometry, its track and counts at the rows drawn
	# whole
	whole_at_in : Ui.Model, Sheet -> { x : F32, top : F32, bottom : F32, hint_x : F32 }
	whole_at_in = |model, sh| {
		s = sh.shown
		w = shown_whole_in(model, sh)
		{ ..s.at, top: w.top, bottom: w.bottom }
	}

	# the room between the last row and the total line when the card hugs
	# its rows
	strip_gap : F32
	strip_gap = 16.0

	# the footer line's top: the week's load, on the card's last inner row
	strip_top_in : Ui.Model, Sheet -> F32
	strip_top_in = |model, sh| {
		lb = ladder_box_in(model, sh)
		lb.y + lb.h - Theme.card_pad - 13.0 - strip_more(model)
	}

	strip_top : Ui.Model -> F32
	strip_top = |model| strip_top_in(model, sheet(model))

	# The total line wraps between words, whole and never cut: the lines it
	# takes at the card's inner width, and the height its lines past the
	# first take.
	strip_lines_n : Ui.Model -> U64
	strip_lines_n = |model| U64.max(1, List.len(Wrap.wrap(strip_said(model), Wrap.cols_for(Theme.right_edge(model.win.w) - Theme.edge_l - 2.0 * Theme.card_pad, 7.8))))

	strip_more : Ui.Model -> F32
	strip_more = |model| if (Chrome.first_run(model)) 0.0 else U64.to_f32(strip_lines_n(model) - 1) * strip_pitch

	strip_pitch : F32
	strip_pitch = 17.0

	# the cards the view draws, the one list it draws them from and the
	# gate judges: today's, and the ladder's under it
	boxes_in : Ui.Model, Sheet -> List(Labels.Mark)
	boxes_in = |model, sh| [Marks.tile("today", card_box(model, sh.card.h)), Marks.figure("week list", ladder_box_in(model, sh))]

	boxes : Ui.Model -> List(Labels.Mark)
	boxes = |model| boxes_in(model, sheet(model))

	# Where a row's words end, by whether its day is gone by. A day from
	# today on stops 16 short of its weather block where the block is
	# drawn. Otherwise a Full view stops 16 short of the status column, and
	# a narrower view, which drops the words under the day, type and status,
	# runs them to 8 short of the card's inner right edge.
	text_end : Ui.Model, Bool -> F32
	text_end = |model, past| {
		right = if (narrow(model.win.w)) inner_right(model.win.w) - 8.0 else status_x(model) - 16.0
		if (!(past) and wx_shown(model)) wx_x(model) - 16.0 else right
	}

	# Everything the view lays out, worked out once for a frame and handed to
	# what draws and what is judged: today's card; the list's rows, each with
	# its height, the pixel offset it rests at, where it starts and its room,
	# which runs down to the `more below` line over the load strip; a row's
	# text column by whether its day is gone by; and the rows that offset
	# shows, `whole` those drawn.
	Sheet : { card : Card, heights : List(F32), off : F32, top : F32, room : F32, cols : U64, wide : U64, card_y : F32, shown : Shown, whole : List(Row) }

	sheet : Ui.Model -> Sheet
	sheet = |model| {
		cols = row_cols(model, Bool.False)
		wide = row_cols(model, Bool.True)
		drop = text_drop(model.win.w)
		drops = wx_drops(model)
		tall_of = |rows| List.map2(rows, drops, |p, d| row_height(p, cols_of(cols, wide, p), drop, d))
		bare = tall_of(bare_rows(model))
		pick = card_pick(model, bare)
		rows = rows_for(model, pick.give)
		heights = if (pick.give == Both) tall_of(rows) else bare
		at = if (pick.give != Keep) today_index(model) else whole_anchor(model)
		off = if (model.plan.week_off >= 0.0) model.plan.week_off else off_at(heights, at)
		r = list_room(model, pick.card.h, heights, off)
		room = r.room.max(30.0)
		drawn = shown_in(model, { rows, heights, off, top: r.top, room, cols, wide })
		{ card: pick.card, heights, off, top: r.top, room, cols, wide, card_y: r.base - Theme.card_pad, shown: drawn, whole: List.keep_if(drawn.rows, |x| x.whole) }
	}

	# the list's geometry, as the scroll clamp in update reads it
	ladder : Ui.Model -> Sheet
	ladder = |model| sheet(model)

	# a row's text column in characters, by whether its day is gone by
	row_cols : Ui.Model, Bool -> U64
	row_cols = |model, past| Wrap.cols_for(text_end(model, past) - text_at(model.win.w), 7.2)

	# The list opens on the day the plan is read for: its first day gone by
	# whose session is still open (a rest day that passed without load is
	# rested, not open), else today, else the first day ahead, with the rows
	# before it counted above. Load sets the offset to at_today, which asks
	# for that row; a scroll sets a pixel offset from the list's top.
	at_today : F32
	at_today = -1.0

	# the row the list opens on beside a whole card
	whole_anchor : Ui.Model -> U64
	whole_anchor = |model| {
		rows = model.plan.rows
		open_past = List.find_first_index(rows, |p| p.past and kind_of(p) == Open)
		today = List.find_first_index(rows, |p| p.today)
		ahead = List.find_first_index(rows, |p| !(p.past))
		(open_past ?? (today ?? (ahead ?? 0)))
	}

	# the list's pixel offset, the anchored row's top while it opens there
	resolved_off : Ui.Model -> F32
	resolved_off = |model| (sheet(model)).off

	# the model with the ladder resting on a row's top, as a fixture asks
	at_row : Ui.Model, U64 -> Ui.Model
	at_row = |model, i| {
		l = ladder(model)
		{ ..model, plan: { ..model.plan, week_off: Scroll.px_at_row(l.heights, i, l.room) } }
	}

	title_text : Str
	title_text = "the week and the days ahead"

	no_plan_text : Str
	no_plan_text = "no plan for today - ask the coach"

	# today's card with no plan: ask the coach where an agent is at hand,
	# else the command that plans a day, said as a step in a terminal
	no_plan_said : Bool -> Str
	no_plan_said = |agent| Say.coach_or(agent, no_plan_text, "no plan for today - `${plan_add_form}`")

	# the command that plans a session, in plain placeholders and never an
	# example session, which would be stride prescribing one (ADR 0012); its
	# four words are the ones `stride plan add` needs (E2eWindow runs it)
	plan_add_form : Str
	plan_add_form = "stride plan add <date> <type> \"<what you'll do>\" \"<why>\""

	hint_text : Str
	hint_text = "week / log / year modes   wheel or up/down scroll   TAB ${Chrome.tab_word(4)}   R reload   U update   S screenshot   V record   Ctrl +/- resize   ESC quit"

	# ── the layout the drawing, the scene and the gate share ───────────────
	# the week as a quest: one pip per weekday, Monday first, right-aligned
	# on the title row
	# the weekdays' initials under the pips, Monday first
	day_initials : List(Str)
	day_initials = ["M", "T", "W", "T", "F", "S", "S"]

	pip_w : F32
	pip_w = 18.0

	# The title row: the title from the content's left edge, and on the
	# right the week's status, the quest label and the pips, group_gap left
	# of the mode switch, which ends on the content's right edge in every
	# mode (Days.control). Where all three fit on the switch's row at a
	# generous advance per character (the title's 15-point face, the
	# label's 11-point data face), so no face measures them short of it, the
	# row is one line. Else the status takes a row of its own under the
	# switch, ending on the right edge, and every surface under it moves
	# down by that row; the title stays on the switch's row where it fits
	# beside it, else stands on the status's row left of it where it fits
	# there, else wraps from the switch's row onto the status's. Hovering a
	# pip swaps the label's words and never the row.
	Head : { lead : List({ text : Str, y : F32 }), pips_x : F32, pips_y : F32 }

	title_head : Ui.Model -> Head
	title_head = |model| {
		ww = model.win.w
		est = |s, adv| U64.to_f32(Str.count_utf8_bytes(s)) * adv
		label = quest_label((week_count(model)).done, (week_count(model)).total)
		label_w = if (label == "") 0.0 else 10.0 + est(label, 7.4)
		title_w = est(title_text, 8.6)
		switch_x = Days.switch_x(ww)
		one_x = switch_x - Theme.group_gap - pips_w
		low_x = Theme.right_edge(ww) - pips_w
		if Theme.edge_l + title_w + Theme.group_gap <= one_x - label_w {
			{ lead: [{ text: title_text, y: 70.0 }], pips_x: one_x, pips_y: 70.0 }
		} else if Theme.edge_l + title_w + Theme.group_gap <= switch_x {
			{ lead: [{ text: title_text, y: 70.0 }], pips_x: low_x, pips_y: title_row_y }
		} else if Theme.edge_l + title_w + Theme.group_gap <= low_x - label_w {
			{ lead: [{ text: title_text, y: title_row_y }], pips_x: low_x, pips_y: title_row_y }
		} else {
			first = (List.first(Wrap.wrap(title_text, Wrap.cols_for(switch_x - Theme.group_gap - Theme.edge_l, 8.6)))) ?? ""
			rest = Str.trim(Str.drop_prefix(title_text, first))
			{ lead: List.keep_if([{ text: first, y: 70.0 }, { text: rest, y: title_row_y }], |l| l.text != ""), pips_x: low_x, pips_y: title_row_y }
		}
	}

	head_drop : Ui.Model -> F32
	head_drop = |model| (title_head(model)).pips_y - 70.0

	title_row : F32
	title_row = 26.0

	# the row under the switch the status moves to
	title_row_y : F32
	title_row_y = 70.0 + title_row

	# the pips' span: seven pips, 4 apart
	pips_w : F32
	pips_w = 7.0 * (pip_w + 4.0) - 4.0

	pip_box : Ui.Model, U64 -> Labels.Rect
	pip_box = |model, i| {
		h = title_head(model)
		{ x: h.pips_x + U64.to_f32(i) * (pip_w + 4.0), y: h.pips_y, w: pip_w, h: 8.0 }
	}

	# today's card and the type stripe down its left side
	card_box : Ui.Model, F32 -> Labels.Rect
	card_box = |model, h| { x: Theme.edge_l, y: 100.0 + head_drop(model), w: Theme.right_edge(model.win.w) - Theme.edge_l, h }

	stripe_box : Ui.Model, F32 -> Labels.Rect
	stripe_box = |model, h| { x: 52.0, y: 116.0 + head_drop(model), w: 10.0, h: h - 32.0 }

	# A ladder row's type pill, centred on the middle of the row's first
	# line, the 12-point date and session text drawn from the row's top, so
	# the pill sits on the line its row reads along.
	type_pill : F32 -> Labels.Rect
	type_pill = |top| { x: 150.0, y: top + line_mid - 8.0, w: 92.0, h: 16.0 }

	# the middle of a ladder row's first line below the row's top
	line_mid : F32
	line_mid = 6.0

	# where a pill's 11-point word starts below the pill's top, so the word
	# sits in the 16-point pill's middle
	pill_text_y : F32
	pill_text_y = 2.0

	# a ladder row on screen: its plan row, its top on screen (above the
	# room's top when the room's edge cuts it), its height, its text column,
	# and whether it shows whole
	Row : { p : Db.PlanRow, top : F32, h : F32, cols : U64, whole : Bool }

	# The rows the ladder's pixel offset shows, cut rows included; the
	# offset, clamped; every row's height; the list's room, whose edges may
	# cut a row (the view draws and counts by whole_rows and hidden_rows);
	# and the rectangle the rows are clipped to, the room and the row
	# highlight's lead above it. A row the room's top cuts is not drawn and
	# is counted above, so the rows after it rise to the list's top, under
	# the `more above` line, and the room it leaves goes to the list's foot.
	Shown : { rows : List(Row), pos : F32, heights : List(F32), at : { x : F32, top : F32, bottom : F32, hint_x : F32 }, clip : Labels.Rect }

	shown_in : Ui.Model, { rows : List(Db.PlanRow), heights : List(F32), off : F32, top : F32, room : F32, cols : U64, wide : U64 } -> Shown
	shown_in = |model, lad| {
		pos = Scroll.px_clamp(lad.off, Scroll.px_last(lad.heights, lad.room))
		w = Scroll.window(lad.heights, pos, lad.room)
		walk = List.fold(
			List.map2(List.drop_first(lad.rows, w.first), List.drop_first(lad.heights, w.first), |p, h| { p, h }),
			{ out: [], y: w.shift },
			|acc, e| {
				{ out: List.append(acc.out, { p: e.p, y: acc.y, h: e.h, cols: cols_of(lad.cols, lad.wide, e.p) }), y: acc.y + e.h }
			},
		)
		lift =
			match walk.out {
				[a, b, ..] if a.y < -0.5 and !(tall(a.y, a.h, lad.room)) => b.y.max(0.0)
				_ => 0.0
			}
		rows = List.keep_oks(
			List.map_with_index(walk.out, |r, i| { r, i }),
			|e| {
				y = e.r.y - lift
				if (e.i == 0 or y < lad.room - 0.5) Ok({ p: e.r.p, top: lad.top + y, h: e.r.h, cols: e.r.cols, whole: Scroll.is_whole(y, e.r.h, lad.room) or (tall(y, e.r.h, lad.room) and y + 16.0 + cut_lead <= lad.room + 0.5) }) else Err(Below)
			},
		)
		{
			rows,
			pos,
			heights: lad.heights,
			at: { x: Theme.right_edge(model.win.w) - 10.0, top: lad.top, bottom: lad.top + lad.room, hint_x: Theme.edge_l + Theme.card_pad },
			clip: { x: Theme.edge_l, y: lad.top - 4.0, w: Theme.right_edge(model.win.w) - Theme.edge_l, h: lad.room + 4.0 },
		}
	}

	# the scrollbar's track, when the ladder outgrows its room
	scroll_box_in : Ui.Model, Sheet -> Try(Labels.Rect, [Fits])
	scroll_box_in = |model, sh| {
		s = sh.shown
		w = whole_at_in(model, sh)
		if (Scroll.px_last(s.heights, s.at.bottom - s.at.top) <= 0.0) Err(Fits) else Ok({ x: w.x, y: w.top, w: 3.0, h: w.bottom - w.top })
	}

	# The load strip: this Monday-started week's load beside last week's. The
	# total blends TSS with session-RPE load, so it is named load. While an
	# activity of the week is not yet analyzed the sum is not the week's
	# load, so the strip says what is owed instead of a number. A session
	# analyze scored with no load model adds a 0 that measures nothing: the
	# strip counts such sessions beside the sum, and when no session of the
	# week has a load it names no number at all, and says what gives one a
	# load: a rating, or a word to the coach when a coach agent is at hand
	# (`agent`). The week runs to today, so its load is so far; last week's
	# is named as a week, never read as the last session.
	strip_text : Db.WeekLoad, Bool -> Str
	strip_text = |wk, agent| {
		last = "(last week ${Db.grouped(wk.last)})"
		if !(wk.analyzed) {
			unscored_week_text
		} else if wk.unscored <= 0 {
			"${Db.num_unit(wk.this, "load")} this week so far ${last}"
		} else if wk.unscored >= wk.sessions {
			"${count_of(wk.sessions, "session")} this week, no load yet ${last} - ${unscored_step(agent)}"
		} else {
			"${Db.num_unit(wk.this, "load")} this week so far, ${count_of(wk.unscored, "session")} with no load yet ${last}"
		}
	}

	# what gives a session with no load one: a rating on Strava, or the coach
	# with an agent at hand, else the rating command in a terminal
	unscored_step : Bool -> Str
	unscored_step = |agent| Say.coach_or(agent, "rate how hard it felt on Strava, or tell the coach", "rate how hard it felt on Strava, or `stride rate <id> <1-10>`")

	# a count and its noun, plural past one
	count_of : I64, Str -> Str
	count_of = |n, noun| if (n == 1) "1 ${noun}" else "${Db.grouped(n)} ${noun}s"

	unscored_week_text : Str
	unscored_week_text = "this week's load is not scored yet - `stride analyze`, then press R"

	# the strip as the window says it: a week not yet analyzed names its step
	# as the window takes it (window_step)
	strip_said : Ui.Model -> Str
	strip_said = |model| {
		s = strip_text(model.plan.week_tss, Chrome.answers(model))
		if (s == unscored_week_text) window_step(model, "this week's load is not scored yet - press U to update", "this week's load is not scored yet - ask the coach to score your activities, then press R", s) else s
	}

	# The pip under the pointer says its day and what its shade means, in the
	# quest label's place: "Wed: done", "Fri: planned", "Thu: today,
	# planned"; none while no pip is under it.
	pip_said : Ui.Model -> Try(Str, [NoPip])
	pip_said = |model| {
		kinds = week_kinds(model.plan.rows)
		names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
		today = List.find_first_index(List.map([0, 1, 2, 3, 4, 5, 6], |i| List.any(model.plan.rows, |p| p.wi == i and p.today)), |t| t)
		over = List.find_first_index(List.map([0, 1, 2, 3, 4, 5, 6], |i| pip_box(model, i)), |b| model.mouse_x >= b.x and model.mouse_x <= b.x + b.w and model.mouse_y >= b.y - 4.0 and model.mouse_y <= b.y + b.h + 16.0)
		match over {
			Ok(i) if (week_count(model)).planned > 0 => {
				k = (List.get(kinds, i)) ?? NoSession
				day = (List.get(names, i)) ?? ""
				Ok("${day}: ${if (today == Ok(i)) "today, " else ""}${kind_word(k)}")
			}
			_ => Err(NoPip)
		}
	}

	# what a pip's shade means
	kind_word : DayKind -> Str
	kind_word = |k|
		match k {
			Done => "done"
			Substituted => "done, in another session"
			Skipped => "skipped"
			Rested => "rested"
			Open => "planned"
			Future => "planned"
			NoSession => "nothing planned"
			Unlinked => "nothing planned"
		}

	# The week's planned sessions as the engine's adherence counts them
	# (`stride plan`): every planned day of this Monday-started week, a rest
	# day that passed without load (Rested) taken out of what is owed, and
	# the sessions done. `planned` keeps every planned day, the rested ones
	# included, for the pips.
	week_count : Ui.Model -> { done : I64, total : I64, planned : I64 }
	week_count = |model| week_count_of(model.plan.rows)

	week_count_of : List(Db.PlanRow) -> { done : I64, total : I64, planned : I64 }
	week_count_of = |all| {
		rows = List.keep_if(all, |p| p.wi >= 0 and p.wi <= 6 and kind_of(p) != Unlinked)
		n = |keep| U64.to_i64_wrap(List.len(List.keep_if(rows, keep)))
		planned = n(|_p| Bool.True)
		{ done: n(|p| kind_of(p) == Done), total: planned - n(|p| kind_of(p) == Rested), planned }
	}

	# the quest label: how many of the week's planned sessions are done, so
	# sessions done without a plan are never read as missing from it
	quest_label : I64, I64 -> Str
	quest_label = |done, total| if (total <= 0) "" else if (done >= total) "week complete" else "${I64.to_str(done)} of ${I64.to_str(total)} planned done"

	# the coach corner's lines: none until a directive exists, the newest
	# directive once one does, as a sentence with its time when the time is
	# known, and a failed read of the bus said as such
	coach_lines : Db.BusNote -> List(Str)
	coach_lines = |note|
		match note {
			NoDirective => []
			Note(n) => ["the coach ${n.what}${if (n.day != "" and n.time != "") " on ${n.day} at ${n.time}" else if (n.time != "") " at ${n.time}" else ""}"]
			Unreadable => ["the coach's last request is unreadable"]
		}

	# ── the weather column (ADR 0023) ──────────────────────────────────────
	# Each day from today on carries its forecast to the right of its first
	# session: an icon for the sky, the high and low, the chance of rain and
	# the wind, in the athlete's units; a day the forecast does not cover
	# says why in words. Past days stay blank: a forecast for a day gone by
	# is not what happened. The window reads the forecast from the database
	# alone; the CLI fetches it.

	# The sky an icon draws, one per group of WMO codes as Open-Meteo's table
	# groups them. Each is a Lucide icon (ISC) shipped as a white PNG under
	# img/weather/ and tinted as it draws.
	Sky : [Sun, PartlyCloudy, Overcast, Fog, Drizzle, Rain, Snow, Storm]

	sky_of : I64 -> Try(Sky, [NoIcon])
	sky_of = |code|
		if (code == 0) Ok(Sun)
		else if (code >= 1 and code <= 2) Ok(PartlyCloudy)
		else if (code == 3) Ok(Overcast)
		else if (code >= 45 and code <= 48) Ok(Fog)
		else if (code >= 51 and code <= 57) Ok(Drizzle)
		else if ((code >= 61 and code <= 67) or (code >= 80 and code <= 82)) Ok(Rain)
		else if ((code >= 71 and code <= 77) or (code >= 85 and code <= 86)) Ok(Snow)
		else if (code >= 95 and code <= 99) Ok(Storm)
		else Err(NoIcon)

	sky_file : Sky -> Str
	sky_file = |sky|
		match sky {
			Sun => "weather/sun.png"
			PartlyCloudy => "weather/cloud-sun.png"
			Overcast => "weather/cloud.png"
			Fog => "weather/cloud-fog.png"
			Drizzle => "weather/cloud-drizzle.png"
			Rain => "weather/cloud-rain.png"
			Snow => "weather/cloud-snow.png"
			Storm => "weather/cloud-lightning.png"
		}

	# every icon the column can draw, the files the window loads at boot
	skies : List(Sky)
	skies = [Sun, PartlyCloudy, Overcast, Fog, Drizzle, Rain, Snow, Storm]

	sky_files : List(Str)
	sky_files = List.map(skies, sky_file)

	# the sky tokens: sun and a partly clouded sun in the gold, wet skies in
	# the water blue, a storm in the alarm coral, and the grey skies in the
	# inks: overcast muted, fog faint, snow the brightest
	sky_tint : Sky -> Color.Rgba
	sky_tint = |sky|
		match sky {
			Sun => Theme.sun_c
			PartlyCloudy => Theme.sun_c
			Drizzle => Theme.wet_c
			Rain => Theme.wet_c
			Storm => Theme.storm_c
			Overcast => Theme.ink_muted
			Fog => Theme.ink_faint
			Snow => Theme.ink
		}

	# What one day's column shows: nothing for a day gone by, the reason in
	# words for a day the forecast does not cover, or the day's values, each
	# part empty when the forecast did not supply it.
	Cell : [Blank, Absent(Str), Shown({ sky : Try(Sky, [NoIcon]), temp : Str, rain : Str, wind : Str })]

	# a canonical date as a number that orders as the calendar does
	# (2026-11-12 is 20261112), 0 when the text is not one
	date_key : Str -> I64
	date_key = |s| I64.from_str(Str.replace_each(s, "-", "")) ?? 0

	# A day's cell, in this order: a day before today is blank; a forecast
	# the window could not read says so, whatever else holds; with no known
	# today (the boot skeleton) nothing shows; no place set, or a forecast
	# fetched for another place, says so; then the stored day, or why the
	# day has none (core.Weather.absence).
	cell : Db.Forecast, [Metric, Imperial], Str -> Cell
	cell = |fc, units, date|
		if fc.today != "" and date_key(date) < date_key(fc.today) {
			Blank
		} else if !(fc.readable) {
			Absent(unreadable_text)
		} else if fc.today == "" {
			Blank
		} else if !(fc.place_known) {
			Absent(absent_words("no_place", ""))
		} else if fc.fetched_known and !(fc.matches_config) {
			Absent(another_place_text)
		} else {
			match List.find_first(fc.days, |d| d.date == date) {
				Ok(d) => shown(units, d.day)
				Err(_) => Absent(absent_words(Weather.absence({ place_known: fc.place_known, fetched_known: fc.fetched_known, days_stored: fc.days_stored, first: date_key(fc.first), last: date_key(fc.last) }, date_key(date)), fc.last_error))
			}
		}

	# the temperature scale's letter, written once after the pair's second
	# degree sign
	temp_letter : [Metric, Imperial] -> Str
	temp_letter = |units|
		match units {
			Metric => "C"
			Imperial => "F"
		}

	shown : [Metric, Imperial], Weather.Day -> Cell
	shown = |units, d| {
		temp = if (d.temp_known) "${Weather.degrees(units, d.temp_max_c)} / ${Weather.degrees(units, d.temp_min_c)} ${temp_letter(units)}" else ""
		rain = if (d.rain_chance_known) "${Weather.whole(d.rain_chance_pct)}% rain" else ""
		wind = if (d.wind_known) "${Weather.wind(units, d.wind_max_ms)} ${Units.wind_unit(units)}" else ""
		if (temp == "" and rain == "" and wind == "" and !(d.code_known)) Absent(no_values_text) else Shown({ sky: if (d.code_known) sky_of(d.weather_code) else Err(NoIcon), temp, rain, wind })
	}

	# no place set, with the step that sets one in the window
	no_place_text : Str
	no_place_text = "no weather place set - add one in settings"

	# why a day has no forecast (core.Weather.absence), in words; a place
	# whose fetch never succeeded says the fetch failed once one has
	absent_words : Str, Str -> Str
	absent_words = |reason, last_error|
		if reason == "no_place" {
			no_place_text
		} else if reason == "not_fetched" {
			if (last_error == "") "no forecast fetched yet" else "could not fetch the forecast"
		} else if reason == "before_forecast" {
			"before the forecast starts"
		} else if reason == "beyond_horizon" {
			"beyond the forecast"
		} else {
			"no forecast stored for this day"
		}

	# the forecast view or the clock did not answer: an older database, or a
	# damaged one, which a sync migrates before it fetches again
	unreadable_text : Str
	unreadable_text = "could not read the weather forecast"

	unreadable_said : Ui.Model -> Str
	unreadable_said = |model| window_step(model, "${unreadable_text} - press U to update", "${unreadable_text} - ask the coach to connect Strava, then press U to update", "${unreadable_text} - `stride setup`, then press U to update")

	# A step the window owes the engine, as the window says it: U where
	# Strava is connected, since U's sync migrates the database and settles
	# analyze; else the coach's words beside a coach agent; else the
	# terminal's step, each command read plainly (core Say).
	window_step : Ui.Model, Str, Str, Str -> Str
	window_step = |model, sync, coach, terminal| if (model.settings.stored.connected) sync else Say.coach_or(Chrome.answers(model), coach, terminal)

	another_place_text : Str
	another_place_text = "forecast is for another place"

	no_values_text : Str
	no_values_text = "no forecast values for this day"

	# The weather block's geometry: a fixed width left of the status column,
	# the icon at its left, and two lines beside it, the high and low over
	# the rain and the wind.
	wx_w : F32
	wx_w = 190.0

	sky_size : F32
	sky_size = 22.0

	# where the lines start, right of the icon
	wx_text_dx : F32
	wx_text_dx = 32.0

	# the second line's top under the first's, and the card's third's
	wx_line2 : F32
	wx_line2 = 17.0

	wx_line3 : F32
	wx_line3 = 32.0

	# The drop a block's lines take past its first: a block of two or more
	# lines takes at least the second line's, and its last line's where that
	# is lower, so words wrapped to a third line keep their row.
	block_drop : List(Line) -> F32
	block_drop = |lines| if (List.len(lines) < 2) 0.0 else List.fold(lines, wx_line2, |a, l| a.max(l.dy))

	# Today's card's head line, its first line's top; the card's weather
	# block top-aligns to it as a row's block does to the row's first line.
	# The card's block starts at the rows' block x (wx_x), so every block on
	# the tab lines up: the card keeps the status column's inset the rows do.
	card_head_y : Ui.Model -> F32
	card_head_y = |model| 112.0 + head_drop(model)

	card_wx_y : Ui.Model -> F32
	card_wx_y = card_head_y

	# the icon's square beside a block whose first line's top is `y`
	sky_box : F32, F32 -> Labels.Rect
	sky_box = |x, y| { x, y: y - 3.0, w: sky_size, h: sky_size }

	# the absence words wrap whole to the block's width
	words_cols : U64
	words_cols = Wrap.cols_for(wx_w, 6.8)

	# one line of a block: its text, where it sits in the block, its size
	# and colour
	Line : { text : Str, dx : F32, dy : F32, size : F32, color : Color.Rgba }

	# A day's block as lines: the high and low on the first, the rain and the
	# wind smaller and fainter on the second, joined by a middle dot; or the
	# words of a day without a forecast, which draws no icon, wrapped from
	# the block's left edge.
	block_lines : Cell -> List(Line)
	block_lines = |c|
		match c {
			Blank => []
			Absent(words) => List.map_with_index(Wrap.wrap(words, words_cols), |ln, i| { text: ln, dx: 0.0, dy: U64.to_f32(i) * 15.0, size: 11.0, color: Theme.ink_faint })
			Shown(s) => {
				second = Str.join_with(List.keep_if([s.rain, s.wind], |t| t != ""), " · ")
				List.join([
					if (s.temp == "") [] else [{ text: s.temp, dx: wx_text_dx, dy: 0.0, size: 12.0, color: Theme.ink }],
					if (second == "") [] else [{ text: second, dx: wx_text_dx, dy: if (s.temp == "") 0.0 else wx_line2, size: 11.0, color: Theme.ink_faint }],
				])
			}
		}

	# today's card's block: today's lines, and under them when the stored
	# forecast is over a day old, when it was fetched
	card_lines : Ui.Model -> List(Line)
	card_lines = |model| {
		c = card_cell(model)
		stale = match c {
			Shown(_) if model.plan.wx.stale => [{ text: "forecast from ${model.plan.wx.fetched_local}", dx: wx_text_dx, dy: wx_line3, size: 10.0, color: Theme.ink_faint }]
			_ => []
		}
		if (wx_shown(model)) List.concat(block_lines(c), stale) else []
	}

	# the words today's card says in place of a forecast, one line, when it
	# shows weather and today has none
	card_absent : Ui.Model -> Try(Str, [Forecast])
	card_absent = |model|
		match card_cell(model) {
			Absent(words) if wx_shown(model) => Ok(words)
			_ => Err(Forecast)
		}

	# a block's lines placed at (x, y) in the region given
	line_texts : Scene.Measure, List(Line), F32, F32, Labels.Rect -> List(Labels.Label(Scene.Item))
	line_texts = |measure, lines, x, y, region| List.map(lines, |l| Scene.fixed(measure, Scene.data(l.text, l.size, l.color), { x: x + l.dx, y: y + l.dy, align: Left }, region))

	# the icon a day's block draws, when it draws one
	cell_sky : Cell -> Try(Sky, [NoIcon])
	cell_sky = |c|
		match c {
			Shown(s) => s.sky
			_ => Err(NoIcon)
		}

	# Whether the forecast's absence holds for every day alike: it could
	# not be read, no place is set, or it was fetched for another place.
	# Such a reason is the place's, not a day's, so today's card says it
	# once and the ladder's rows carry no block.
	place_wide : Db.Forecast -> Bool
	place_wide = |fc| !(fc.readable) or (fc.today != "" and (!(fc.place_known) or (fc.fetched_known and !(fc.matches_config))))

	# a ladder row's cell: the day's own, or none while the reason is the
	# place's (place_wide)
	row_cell : Db.Forecast, [Metric, Imperial], Str -> Cell
	row_cell = |fc, units, date| if (place_wide(fc)) Blank else cell(fc, units, date)

	# The ladder rows that carry a block: from today on, the first row of
	# each day among those given, each with its cell.
	wx_rows : Ui.Model, List(Row) -> List({ top : F32, day : Str, cell : Cell, whole : Bool })
	wx_rows = |model, rows|
		if Chrome.first_run(model) or !(wx_shown(model)) {
			[]
		} else {
			walk = List.fold(
				rows,
				{ seen: [], out: [] },
				|acc, r|
					if r.p.past or List.contains(acc.seen, r.p.day) {
						acc
					} else {
						c = row_cell(model.plan.wx, model.units, r.p.day)
						{ seen: List.append(acc.seen, r.p.day), out: if (c == Blank) acc.out else List.append(acc.out, { top: r.top, day: r.p.day, cell: c, whole: r.whole }) }
					},
			)
			walk.out
		}

	# today's card's block: today's cell, unless the window has no data,
	# a forecast that could not be read saying its step as the window takes
	# it (window_step)
	card_cell : Ui.Model -> Cell
	card_cell = |model|
		if Chrome.first_run(model) {
			Blank
		} else {
			c = cell(model.plan.wx, model.units, model.plan.wx.today)
			if (c == Absent(unreadable_text)) Absent(unreadable_said(model)) else c
		}

	# the sky in a word, as the focus row names it
	sky_word : Sky -> Str
	sky_word = |sky|
		match sky {
			Sun => "clear"
			PartlyCloudy => "partly cloudy"
			Overcast => "overcast"
			Fog => "fog"
			Drizzle => "drizzle"
			Rain => "rain"
			Snow => "snow"
			Storm => "thunderstorm"
		}

	# What today's card's block says, in one line for the focus row: the
	# sky, the high and low, the rain and the wind as drawn, or the words a
	# day without a forecast shows; "" when the card shows no block.
	weather_focus : Ui.Model -> Str
	weather_focus = |model|
		match card_cell(model) {
			Blank => ""
			Absent(words) => words
			Shown(s) => Str.join_with(List.keep_if([(s.sky.map_ok(sky_word)) ?? "", s.temp, s.rain, s.wind], |p| p != ""), ", ")
		}

	# The weather icons: today's card's, and those of the rows given, each
	# with its square, its file and its tint.
	sky_marks_in : Ui.Model, Sheet, List(Row) -> List({ key : Str, box : Labels.Rect, sky : Sky })
	sky_marks_in = |model, sh, rows| {
		card = match (if (wx_shown(model)) cell_sky(card_cell(model)) else Err(NoIcon)) {
			Ok(sky) => [{ key: "today's weather icon", box: sky_box(wx_x(model), card_wx_y(model)), sky }]
			Err(_) => []
		}
		List.concat(card, List.keep_oks(wx_rows(model, heads_in(sh, rows)), |w| cell_sky(w.cell).map_ok(|sky| { key: "the ${w.day} weather icon", box: sky_box(wx_x(model), w.top), sky })))
	}

	sky_marks : Ui.Model, List(Row) -> List({ key : Str, box : Labels.Rect, sky : Sky })
	sky_marks = |model, rows| sky_marks_in(model, sheet(model), rows)

	shown_rows : Ui.Model -> Shown
	shown_rows = |model| (sheet(model)).shown

	# the rows the gate judges: those the list shows whole
	whole_rows : Ui.Model -> List(Row)
	whole_rows = |model| (sheet(model)).whole

	# A row taller than the list's room, from `top` below the room's top,
	# while the room shows part of it: the list draws the lines the room
	# holds whole (shows), and the scroll walks through the rest. One whose
	# head the room's foot cuts shows no line yet and is counted below.
	tall : F32, F32, F32 -> Bool
	tall = |top, h, room| h > room + 0.5 and top < room and top + h > 0.0

	# whether a line `h` tall from `y` stands whole inside the list's room,
	# from `top`, `room` tall
	in_room : F32, F32, F32, F32 -> Bool
	in_room = |top, room, y, h| y >= top - 0.5 and y + h <= top + room + 0.5

	# the rows whose first line, their day, type and status, stands inside
	# the list's room
	heads_in : Sheet, List(Row) -> List(Row)
	heads_in = |sh, rows| List.keep_if(rows, |r| shows(sh.top, sh.room, r.top, 16.0))

	# ── every string the view writes, placed ───────────────────────────────
	# All of it is fixed: the title and the quest label, today's card and
	# its weather block, each ladder row's day, type, prescription, outcome,
	# weather and status, the scroll hints, the load strip, the coach corner,
	# the footer and the mode chips. The gate judges the rows the list shows
	# whole; the drawing adds the rows its edges cut, clipped to the list.
	scene : Ui.Model, Scene.Measure -> List(Labels.Placed(Scene.Item))
	scene = |model, measure| Labels.place(texts(model, measure), { boxes: Chrome.boxes(model, measure), segs: [] })

	# the view's text and the chrome's, as the gate judges them
	owned : Ui.Model, Scene.Measure -> List(Labels.Owned)
	owned = |model, measure| List.concat(Scene.owned(Chrome.placed(model, measure)), Scene.owned(scene(model, measure)))

	texts : Ui.Model, Scene.Measure -> List(Labels.Label(Scene.Item))
	texts = |model, measure| {
		sh = sheet(model)
		List.concat(frame_texts_in(model, sh, measure), row_texts_in(model, sh, measure, sh.whole))
	}

	# everything but the ladder's rows
	frame_texts_in : Ui.Model, Sheet, Scene.Measure -> List(Labels.Label(Scene.Item))
	frame_texts_in = |model, sh, measure| {
		panel = Labels.panel(model.win)
		ink_muted = Theme.ink_muted
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		# the quest label counts the done sessions beside the pips, and the
		# title shares their row; where the row cannot hold both, the two
		# take the row under the control (head_drop)
		wc = week_count(model)
		qt = wc.total
		qd = wc.done
		complete = qd >= qt
		quest_text = match pip_said(model) {
			Ok(t) => t
			Err(_) => quest_label(qd, qt)
		}
		hd = title_head(model)
		quest_at = { x: hd.pips_x - 10.0, y: hd.pips_y + 2.0 }
		quest = if (quest_text == "") [] else [fix(Scene.data(quest_text, 11.0, if (complete) Chart.color(Reward) else ink_muted), quest_at.x, quest_at.y, Right, panel)]
		# each pip's weekday under it, so a pip reads as its day
		days = if (wc.planned <= 0) [] else List.map_with_index(day_initials, |d, i| fix(Scene.data(d, 11.0, ink_faint), (pip_box(model, i)).x + pip_w / 2.0, hd.pips_y + 11.0, Center, panel))
		head = List.map(hd.lead, |l| fix(if (l.text == title_text) Scene.prepared(model.plan.title, title_text, 15.0, Prose, ink_muted) else Scene.prose(l.text, 15.0, ink_muted), Theme.edge_l, l.y, Left, panel))
		card = sh.card
		cb = card_box(model, card.h)
		nd = U64.to_f32(List.len(card.dlines))
		card_texts = List.join([
			[fix(Scene.data(card.head, 14.0, type_color(card.today.typ)), 76.0, card_head_y(model), Left, cb)],
			List.map_with_index(card.dlines, |ln, i| fix(Scene.data(ln, 13.0, Theme.ink), 76.0, card_head_y(model) + 22.0 + U64.to_f32(i) * 19.0, Left, cb)),
			List.map_with_index(card.rlines, |ln, i| fix(Scene.data(ln, 11.0, ink_faint), 76.0, card_head_y(model) + 22.0 + nd * 19.0 + 4.0 + U64.to_f32(i) * 16.0, Left, cb)),
			# a card with no forecast says why on its head line, right-aligned to
			# the card's inside right edge; a forecast draws its block
			match card_absent(model) {
				Ok(_) if !(List.is_empty(card.alines)) => List.map_with_index(card.alines, |ln, i| fix(Scene.data(ln, 11.0, ink_faint), 76.0, card_head_y(model) + 22.0 + nd * 19.0 + 4.0 + U64.to_f32(List.len(card.rlines) + i) * 16.0, Left, cb))
				Ok(words) => [fix(Scene.data(words, 11.0, ink_faint), cb.x + cb.w - Theme.card_pad, card_head_y(model) + 2.0, Right, cb)]
				Err(_) => line_texts(measure, card_lines(model), wx_x(model), card_wx_y(model), cb)
			},
		])
		# load strip + coach corner, on one line of the week's card. The week's
		# session count lives in the quest label only; the strip states the
		# calendar week's load beside last week's, and with no activity on
		# record there is no load to state. The corner holds a line only once a
		# coach has written a directive, right-aligned to the card's inside
		# right edge, and the strip keeps the room left of it.
		lb = ladder_box_in(model, sh)
		# the coach line stands only where the total line keeps its words whole
		# beside it; a card too narrow for both keeps the total
		all_coach = coach_lines(model.bus_note)
		all_w = List.fold(all_coach, 0.0, |a, ln| F32.max(a, measure(ln, 11.0, Data)))
		coach = if (Chrome.first_run(model) or measure(strip_said(model), 13.0, Data) + Theme.group_gap + all_w <= lb.w - 2.0 * Theme.card_pad) all_coach else []
		coach_w = if (List.is_empty(coach)) 0.0 else all_w
		strip_w = lb.w - 2.0 * Theme.card_pad - (if (coach_w > 0.0) coach_w + Theme.group_gap else 0.0)
		foot = List.join([
			# the week's load line, cut to the room the card leaves it
			if (Chrome.first_run(model)) [] else List.map_with_index(Wrap.to_room(measure, strip_said(model), 13.0, Data, strip_w), |l, i| fix(Scene.data(l, 13.0, ink_muted), day_x, strip_top_in(model, sh) + U64.to_f32(i) * strip_pitch, Left, lb)),
			List.map(coach, |ln| fix(Scene.data(ln, 11.0, ink_faint), lb.x + lb.w - Theme.card_pad, strip_top_in(model, sh) + 1.0, Right, lb)),
			Chrome.foot(model, measure, hint_text),
		])
		List.join([head, quest, days, card_texts, Scroll.more_lines_said(measure, whole_at_in(model, sh), (hidden_rows_in(model, sh)).above, below_line_in(model, sh), ladder_box_in(model, sh)), foot, Days.chip_texts(model, measure)])
	}

	# The ladder's rows: Monday through the days ahead, each with its day,
	# its type, its whole prescription and its outcome, its weather block
	# from today on, and its status. Rows the list's room cannot hold scroll
	# (Scroll.px_step), so no day is ever shed.
	row_texts_in : Ui.Model, Sheet, Scene.Measure, List(Row) -> List(Labels.Label(Scene.Item))
	row_texts_in = |model, sh, measure, rows| {
		card = ladder_box_in(model, sh)
		lad = sh
		seen = |y, h, items| if (shows(lad.top, lad.room, y, h)) items else []
		tx = text_at(model.win.w)
		drop = text_drop(model.win.w)
		ink_faint = Theme.ink_faint
		fix = |it, x, y, align, region| Scene.fixed(measure, it, { x, y, align }, region)
		lines = List.join(
			List.map(
				rows,
				|r| {
					ink = if (r.p.today) Theme.ink else if (r.p.past) ink_faint else Theme.ink_muted
					k = kind_of(r.p)
					rcol = if (k == Done) Chart.color(Form) else ink_faint
					scol = if (k == Done or k == Rested) Chart.color(Form) else if (k == Open and r.p.today) Theme.ink else ink_faint
					part_ink = |part| if (part == Said) ink else if (part == Outcome) rcol else ink_faint
					List.concat(
						seen(
							r.top,
							16.0,
							[
								fix(Scene.data(r.p.day, 12.0, ink), day_x, r.top, Left, card),
								fix(Scene.data(chip_text(r.p, (type_pill(r.top)).w - 8.0, |t| measure(t, 11.0, Data)), 11.0, type_color(r.p.typ)), 196.0, (type_pill(r.top)).y + pill_text_y, Center, type_pill(r.top)),
								fix(Scene.data(row_status(model.plan.rows, r.p), 12.0, scol), inner_right(model.win.w), r.top, Right, card),
							],
						),
						List.join(List.map(body_lines(r, drop), |l| seen(l.y, l.size, [fix(Scene.data(l.text, l.size, part_ink(l.part)), tx, l.y, Left, card)]))),
					)
				},
			),
		)
		wx = List.join(List.map(List.keep_if(wx_rows(model, rows), |w| in_room(lad.top, lad.room, w.top, 15.0)), |w| line_texts(measure, block_lines(w.cell), wx_x(model), w.top, card)))
		List.concat(lines, wx)
	}

	row_texts : Ui.Model, Scene.Measure, List(Row) -> List(Labels.Label(Scene.Item))
	row_texts = |model, measure, rows| row_texts_in(model, sheet(model), measure, rows)

	# the shapes no text may cover but its own: the pills, the mode chips,
	# the quest pips, today's card and its stripe, the ladder's card, each
	# whole row's type pill and weather icon, and the scrollbar
	marks : Ui.Model -> List(Labels.Mark)
	marks = |model| {
		sh = sheet(model)
		card = sh.card
		rows = sh.whole
		List.join([
			Chrome.marks(model),
			Days.chip_marks(model.win.w),
			if ((week_count(model)).planned > 0) [{ key: "the done pips", box: { x: (title_head(model)).pips_x, y: (title_head(model)).pips_y, w: pips_w, h: 8.0 } }] else [],
			boxes_in(model, sh),
			[{ key: "today's stripe", box: stripe_box(model, card.h) }],
			List.map(heads_in(sh, rows), |r| { key: "the ${r.p.day} type pill", box: type_pill(r.top) }),
			List.map(sky_marks_in(model, sh, rows), |m| { key: m.key, box: m.box }),
			match scroll_box_in(model, sh) {
				Ok(b) => [{ key: "the scrollbar", box: b }]
				Err(_) => []
			},
		])
	}

	# Draws the view: its fixed surfaces and text, then the ladder's rows
	# clipped to the list, those it shows whole, then the scrollbar.
	draw! : Ui.Model, Draw.Frame => Try({}, [Exit(I64)])
	draw! = |model, frame| {
		measure = Scene.measure_of(model)
		sh = sheet(model)
		s = sh.shown
		rows = sh.whole
		Marks.draw!(frame, frame_shapes(model, sh))
		icons!(frame, model, sky_marks_in(model, sh, []))
		Scene.draw!(frame, model, Labels.place(frame_texts_in(model, sh, measure), { boxes: Chrome.boxes(model, measure), segs: [] }))
		Scroll.clipped!(
			frame,
			s.clip,
			model.ui_scale,
			model.shift,
			|f| {
				Marks.draw!(f, row_shapes(model, sh, rows))
				icons!(f, model, List.drop_first(sky_marks_in(model, sh, rows), List.len(sky_marks_in(model, sh, []))))
				Scene.draw!(f, model, Labels.place(row_texts_in(model, sh, measure, rows), { boxes: [], segs: [] }))
			},
		)
		Marks.draw!(frame, Scroll.px_shapes(whole_at_in(model, sh), s.heights, s.pos))
		Ok({})
	}

	# each weather icon given, a white PNG tinted for its sky; one that did
	# not load leaves its square empty and its day's words in place
	icons! : Draw.Frame, Ui.Model, List({ key : Str, box : Labels.Rect, sky : Sky }) => {}
	icons! = |frame, model, ms|
		List.for_each!(
			ms,
			|m| match List.find_first(model.icons, |i| i.name == sky_file(m.sky)) {
				Ok(i) => Marks.icon!(frame, i.tex, m.box, sky_tint(m.sky))
				Err(_) => {}
			},
		)

	# The view's fixed surfaces, all through Marks: the quest pips, colored
	# by what became of each day, the whole row pulsing when every
	# prescribed session is done; today's card and its type stripe, and the
	# ladder's card.
	frame_shapes : Ui.Model, Sheet -> List(Marks.Shape)
	frame_shapes = |model, sh| {
		wc = week_count(model)
		qt = wc.total
		complete = qt > 0 and wc.done >= qt
		t9 = model.tick % 40
		tri9 = (if (t9 < 20) (U64.to_f32(t9)) else U64.to_f32(40 - t9)) / 20.0
		pips =
			if wc.planned > 0 {
				List.join(List.map_with_index(week_kinds(model.plan.rows), |k, i| Marks.capsule(pip_box(model, i), if (complete and k == Done) Marks.fade_in(Chart.color(Reward), Theme.a_focus, (200.0 + tri9 * 55.0) / 255.0) else pip_color(k))))
			} else {
				[]
			}
		card = sh.card
		List.join([pips, Marks.boxes(boxes_in(model, sh)), Marks.capsule(stripe_box(model, card.h), type_color(card.today.typ))])
	}

	# the rows' surfaces: today's row under its text (lit_span), and each
	# row's type pill
	row_shapes : Ui.Model, Sheet, List(Row) -> List(Marks.Shape)
	row_shapes = |model, sh, rows| {
		lad = sh
		List.join(
			List.map(
				rows,
				|r| {
					lit = lit_span_in(model, sh, r)
					List.concat(
						if (r.p.today) Marks.block({ x: Theme.edge_l + 8.0, y: lit.y0, w: Theme.right_edge(model.win.w) - Theme.edge_l - 16.0, h: lit.y1 - lit.y0 }, Color.with_alpha(Theme.ink, Theme.a_today_row)) else [],
						if (shows(lad.top, lad.room, r.top, 16.0)) Marks.round(type_pill(r.top), Theme.chip_r, Color.with_alpha(type_color(r.p.typ), Theme.a_pill)) else [],
					)
				},
			),
		)
	}

	# The part of a row its highlight lights: from 4 over its head, or over
	# the room's top for a row scrolled past it, to 7 short of its foot, or
	# to row_foot for a row the room's foot cuts.
	lit_span_in : Ui.Model, Sheet, Row -> { y0 : F32, y1 : F32 }
	lit_span_in = |model, sh, r| {
		lad = sh
		cut = r.top + r.h > lad.top + lad.room + 0.5
		{ y0: (r.top - 4.0).max(lad.top - 4.0), y1: if (cut) row_foot_in(model, sh, r) else r.top + r.h - 7.0 }
	}

	blank_row : Db.PlanRow
	blank_row = { day: "2026-11-02", wi: 0, typ: "endurance", detail: "", rationale: "", status: "open", reason: "", today: Bool.False, past: Bool.True, done_day: "", act_name: "", act_secs: 0, act_load: 0, act_load_known: Bool.True, sub_id: 0, sub_name: "", tgt_reps: 0, tgt_dur_s: 0, tgt_watts: 0.0, tgt_lit: "", tgt_res: "", det_reps: 0, det_dur_s: 0, det_watts: 0.0, day_load_known: Bool.True, day_load: 0.0 }

	# each pip is its weekday: Mon done, Tue skipped with a substitute, Wed
	# done, Thu today and open, Fri ahead, Sat holds nothing, Sun rest ahead
	expect {
		rows = [
			{ ..blank_row, wi: 0, status: "done" },
			{ ..blank_row, wi: 1, status: "skipped", sub_id: 7 },
			{ ..blank_row, wi: 2, status: "done" },
			{ ..blank_row, wi: 3, past: Bool.False, today: Bool.True },
			{ ..blank_row, wi: 4, past: Bool.False },
			{ ..blank_row, wi: 6, typ: "rest", past: Bool.False, day_load_known: Bool.False },
			{ ..blank_row, wi: 7, past: Bool.False },
		]
		week_kinds(rows) == [Done, Substituted, Done, Open, Future, NoSession, Future]
	}

	# a skip without a substitute, and the rest-day rule on its three inputs
	expect kind_of({ ..blank_row, status: "skipped" }) == Skipped
	expect kind_of({ ..blank_row, typ: "rest" }) == Rested
	expect kind_of({ ..blank_row, typ: "rest", day_load: 1.0 }) == Open
	expect kind_of({ ..blank_row, typ: "rest", day_load_known: Bool.False }) == Open
	expect kind_of({ ..blank_row, typ: "rest", past: Bool.False, today: Bool.True }) == Open

	# the share rounds to the nearest whole percent; no target, no label
	expect pct_label(228.0, 225.0) == "101%"
	expect pct_label(224.0, 225.0) == "100%"
	expect pct_label(220.0, 225.0) == "98%"
	expect pct_label(220.0, 0.0) == ""

	expect status_text({ ..blank_row, status: "done", done_day: "2026-11-03" }) == "done 2026-11-03"
	expect status_text({ ..blank_row, status: "done", done_day: "2026-11-02" }) == "done"
	expect status_text({ ..blank_row, past: Bool.False, today: Bool.True }) == ""
	# a session on a day gone by, not done, says so; today's says nothing yet
	expect status_text({ ..blank_row, past: Bool.True, status: "open" }) == "not done" and status_text({ ..blank_row, past: Bool.False, today: Bool.True, status: "open" }) == ""

	expect result_text({ ..blank_row, status: "done", act_name: "Ride", act_secs: 3600, act_load: 62, tgt_reps: 2, tgt_dur_s: 900, tgt_watts: 225.0, det_reps: 2, det_dur_s: 905, det_watts: 228.0 }) == "Ride - 1 h - load 62 - 2x15:05 @ 228W - 101% of 2x15:00 @ 225W"
	expect result_text({ ..blank_row, status: "done", act_name: "Ride", act_secs: 3600, act_load: 62, tgt_reps: 2, tgt_dur_s: 900, tgt_watts: 225.0 }) == "Ride - 1 h - load 62 - target 2x15:00 @ 225W, no power intervals detected"
	expect result_text({ ..blank_row, status: "done", act_name: "Trail run", act_secs: 3600, act_load: 55, tgt_lit: "5x4:00@4:10/km" }) == "Trail run - 1 h - load 55 - target 5x4:00@4:10/km"
	# every other target kind states the result `complete` stored beside it
	expect result_text({ ..blank_row, status: "done", act_name: "Ride", act_secs: 3600, act_load: 60, tgt_lit: "1x1:00:00@HR125-147", tgt_res: "HR in band 52:10, over 3:05, under 4:45, mean 138 bpm" }) == "Ride - 1 h - load 60 - target 1x1:00:00@HR125-147; HR in band 52:10, over 3:05, under 4:45, mean 138 bpm"
	expect result_text({ ..blank_row, status: "done", act_name: "Row", act_secs: 5400, act_load: 70, tgt_lit: "1x1:30:00@Z2", tgt_res: "in zone 1:10:00, above 5:00, below 15:00" }) == "Row - 1 h 30 - load 70 - target 1x1:30:00@Z2; in zone 1:10:00, above 5:00, below 15:00"
	expect result_text({ ..blank_row, status: "done", act_name: "Pool swim", act_secs: 2700, act_load: 40, tgt_lit: "10x100m@1:40/100m", tgt_res: "whole session at 1:44/100m" }) == "Pool swim - 45 min - load 40 - target 10x100m@1:40/100m; whole session at 1:44/100m"
	expect result_text({ ..blank_row, status: "done", act_name: "Strength", act_secs: 2700, act_load: 45, tgt_lit: "1x45:00@RPE6", tgt_res: "rated 7.0" }) == "Strength - 45 min - load 45 - target 1x45:00@RPE6; rated 7.0"
	expect result_text({ ..blank_row, status: "skipped", reason: "sick", sub_id: 7, sub_name: "Z2 Ride" }) == "skipped: sick -> Z2 Ride"
	expect List.map([16470, 16499, 16500, 59, 0], |s| result_text({ ..blank_row, status: "done", act_name: "Ride", act_secs: s, act_load: 62 })) == ["Ride - 4 h 35 - load 62", "Ride - 4 h 35 - load 62", "Ride - 4 h 35 - load 62", "Ride - 1 min - load 62", "Ride - 0 min - load 62"]
	# a session analyze scored with no load model reads as unscored, never
	# as a load of 0
	expect result_text({ ..blank_row, status: "done", act_name: "Lift", act_secs: 2700, act_load: 0, act_load_known: Bool.False }) == "Lift - 45 min - load unscored"
	expect result_text({ ..blank_row, status: "done", act_name: "Easy spin", act_secs: 1200, act_load: 0 }) == "Easy spin - 20 min - load 0"
	expect result_text({ ..blank_row, status: "skipped" }) == "skipped"
	expect result_text({ ..blank_row, past: Bool.False }) == ""
	# the load strip names the week's blended total load so far beside last
	# week's, both grouped, last week named as a week; a week analyze has not
	# reached names what is owed, and a session scored with no load model is
	# counted beside the sum, or stands in for it, with what gives it a load,
	# when no session of the week has one
	expect strip_text({ ..Db.no_week_load, this: 74, last: 1702, sessions: 3 }, Bool.True) == "74 load this week so far (last week 1,702)"
	expect strip_text({ ..Db.no_week_load, last: 1702, analyzed: Bool.False, sessions: 1 }, Bool.True) == unscored_week_text
	expect strip_text({ ..Db.no_week_load, this: 12, last: 55, sessions: 2, unscored: 1 }, Bool.True) == "12 load this week so far, 1 session with no load yet (last week 55)"
	expect strip_text({ ..Db.no_week_load, this: 12, last: 55, sessions: 4, unscored: 2 }, Bool.True) == "12 load this week so far, 2 sessions with no load yet (last week 55)"
	expect strip_text({ ..Db.no_week_load, last: 55, sessions: 1, unscored: 1 }, Bool.True) == "1 session this week, no load yet (last week 55) - rate how hard it felt on Strava, or tell the coach"
	expect strip_text({ ..Db.no_week_load, last: 55, sessions: 3, unscored: 3 }, Bool.False) == "3 sessions this week, no load yet (last week 55) - rate how hard it felt on Strava, or in a terminal: stride rate <id> <1-10>"
	expect strip_text({ ..Db.no_week_load, last: 55 }, Bool.True) == "0 load this week so far (last week 55)"
	# a written row and a done row of one line each stand one pitch apart; a
	# row grows by its second line only, its weather block's included
	expect row_height({ ..blank_row, past: Bool.False, detail: "2 x 15 at threshold" }, 60, 0.0, 0.0) == row_pitch and row_height({ ..blank_row, status: "done", act_name: "Ride", act_secs: 3600, act_load: 62 }, 60, 0.0, 0.0) == row_pitch and row_height({ ..blank_row, past: Bool.False, detail: "easy" }, 60, 0.0, wx_line2) == row_pitch + wx_line2
	# no plan for today asks the coach where an agent is at hand, and names
	# the step in a terminal where none is
	expect no_plan_said(Bool.True) == "no plan for today - ask the coach" and no_plan_said(Bool.False) == "no plan for today - in a terminal: stride plan add <date> <type> \"<what you'll do>\" \"<why>\""
	expect quest_label(0, 4) == "0 of 4 planned done" and quest_label(4, 4) == "week complete" and quest_label(0, 0) == ""
	# a rest day that passed without load is no session owed, as the
	# engine's adherence reads it: three done and one rested is the week done
	expect {
		d = |i| { ..blank_row, wi: i, past: Bool.True, status: "done" }
		rested = { ..blank_row, wi: 3, past: Bool.True, typ: "rest", status: "open", day_load_known: Bool.True, day_load: 0.0 }
		wc = week_count_of([d(0), d(1), d(2), rested])
		wc == { done: 3, total: 3, planned: 4 } and quest_label(wc.done, wc.total) == "week complete"
	}
	# the coach corner: no line until a directive exists, then what the coach
	# did, with its time when the time is known and its day when that is not
	# today, never a masked clock; a failed read said as such
	expect coach_lines(NoDirective) == []
	expect coach_lines(Note({ what: "opened plan", day: "", time: "08:14" })) == ["the coach opened plan at 08:14"]
	expect coach_lines(Note({ what: "opened plan", day: "12-28", time: "08:14" })) == ["the coach opened plan on 12-28 at 08:14"]
	expect coach_lines(Note({ what: "opened plan", day: "", time: "" })) == ["the coach opened plan"]
	expect coach_lines(Unreadable) == ["the coach's last request is unreadable"]
}

# an unlinked activity sits on its day after that day's planned session,
# colours no quest pip, and reads as unplanned, a word with no engine
# jargon in it
expect {
	b = Plan.blank_row
	merged = Plan.with_unlinked([{ ..b, wi: 0, status: "done" }, { ..b, wi: 2, status: "open" }], [{ ..b, wi: 2, status: "unlinked" }, { ..b, wi: 1, status: "unlinked" }])
	List.map(merged, |p| "${I64.to_str(p.wi)}${p.status}") == ["0done", "1unlinked", "2open", "2unlinked"]
		and Plan.week_kinds(merged) == [Done, NoSession, Open, NoSession, NoSession, NoSession, NoSession]
		and Plan.status_text({ ..b, status: "unlinked" }) == "done, not planned"
}

# an unlinked activity's pill names its sport in plain words, strength for
# a WeightTraining session, and keeps its colour, which the session types
# alone carry; a sport whose name outgrows the pill reads its first word;
# a planned session's pill names its type as written
expect {
	b = Plan.blank_row
	w = |t| U64.to_f32(Str.count_utf8_bytes(t)) * 6.6
	lift = { ..b, typ: "WeightTraining", status: "unlinked" }
	Plan.chip_text(lift, 84.0, w) == "strength"
		and Plan.chip_text({ ..lift, typ: "Run" }, 84.0, w) == "running"
		and Plan.chip_text({ ..lift, typ: "EBikeRide" }, 84.0, w) == "e-bike ride"
		and Plan.chip_text({ ..lift, typ: "HighIntensityIntervalTraining" }, 84.0, w) == "high"
		and Plan.chip_text({ ..b, typ: "threshold", status: "open" }, 84.0, w) == "threshold"
		and Plan.type_color(lift.typ) == Theme.ink_faint
}

# a ladder row shows its whole prescription, past, today or ahead: its
# lines rejoin into the prescription word for word, none cut
expect {
	detail = "3x15min @ 235W (230-240), 5min easy between, 10min warmup. Goal: rep 3 within 5W of rep 1"
	whole = |p| Str.join_with(Plan.row_lines(p, 40), " ") == detail and !(List.any(Plan.row_lines(p, 40), |l| Str.ends_with(l, "...")))
	whole({ ..Plan.blank_row, detail, today: Bool.True }) and whole({ ..Plan.blank_row, detail, past: Bool.True }) and whole({ ..Plan.blank_row, detail })
}

# every WMO code Open-Meteo's table documents draws its sky's icon: clear,
# mainly clear and partly cloudy, overcast, fog, drizzle, rain and its
# showers, snow and its showers, and thunderstorms
expect {
	documented = [
		{ code: 0, sky: Sun },
		{ code: 1, sky: PartlyCloudy },
		{ code: 2, sky: PartlyCloudy },
		{ code: 3, sky: Overcast },
		{ code: 45, sky: Fog },
		{ code: 48, sky: Fog },
		{ code: 51, sky: Drizzle },
		{ code: 53, sky: Drizzle },
		{ code: 55, sky: Drizzle },
		{ code: 56, sky: Drizzle },
		{ code: 57, sky: Drizzle },
		{ code: 61, sky: Rain },
		{ code: 63, sky: Rain },
		{ code: 65, sky: Rain },
		{ code: 66, sky: Rain },
		{ code: 67, sky: Rain },
		{ code: 71, sky: Snow },
		{ code: 73, sky: Snow },
		{ code: 75, sky: Snow },
		{ code: 77, sky: Snow },
		{ code: 80, sky: Rain },
		{ code: 81, sky: Rain },
		{ code: 82, sky: Rain },
		{ code: 85, sky: Snow },
		{ code: 86, sky: Snow },
		{ code: 95, sky: Storm },
		{ code: 96, sky: Storm },
		{ code: 99, sky: Storm },
	]
	List.all(documented, |d| Plan.sky_of(d.code) == Ok(d.sky))
}

# a code outside the table draws no icon
expect Plan.sky_of(42) == Err(NoIcon) and Plan.sky_of(100) == Err(NoIcon) and Plan.sky_of(-1) == Err(NoIcon) and Plan.sky_of(4) == Err(NoIcon)

# the tints: sun and partly cloudy the sun token, drizzle and rain the wet
# one, which is not fitness azure, a storm the storm token, overcast
# muted, fog faint, snow the brightest ink
expect List.map(Plan.skies, Plan.sky_tint) == [Theme.sun_c, Theme.sun_c, Theme.ink_muted, Theme.ink_faint, Theme.wet_c, Theme.wet_c, Theme.ink, Theme.storm_c] and Theme.wet_c != Theme.ctl_c

# each sky is its own Lucide icon, shipped under img/weather/
expect Plan.sky_files == ["weather/sun.png", "weather/cloud-sun.png", "weather/cloud.png", "weather/cloud-fog.png", "weather/cloud-drizzle.png", "weather/cloud-rain.png", "weather/cloud-snow.png", "weather/cloud-lightning.png"]

# a canonical date orders as its number, and anything else is 0
expect Plan.date_key("2026-11-12") == 20261112 and Plan.date_key("2026-12-01") > Plan.date_key("2026-11-30") and Plan.date_key("") == 0

# a session type wears its intensity through Chart: endurance easy,
# threshold moderate, vo2max hard, strength lifting's colour, and any
# other type the faint ink; a done day's pip is the reward gold and a
# skipped one the alarm, faded
expect List.map(["endurance", "threshold", "vo2max", "strength", "rest"], Plan.type_color) == [Theme.easy_c, Theme.moderate_c, Theme.hard_c, Theme.strength_c, Theme.ink_faint]
expect Plan.pip_color(Done) == Theme.gold_c and Plan.pip_color(Skipped) == Color.with_alpha(Theme.alarm_c, Theme.a_dim) and Plan.pip_color(Rested) == Color.with_alpha(Theme.tsb_c, Theme.a_pip)

# a row's type pill is centred on its first line, where the date and the
# session text are, never below it
expect {
	p = Plan.type_pill(100.0)
	p.y + p.h / 2.0 == 100.0 + Plan.line_mid and Plan.line_mid == 12.0 / 2.0
}

# an unclaimed activity reads unplanned on a day with no open session, and
# not matched yet beside one still open on its day, which completing it
# pairs it with; a closed session on its day leaves it unplanned
expect {
	b = Plan.blank_row
	act = { ..b, day: "2026-12-21", status: "unlinked" }
	open = { ..b, day: "2026-12-21", status: "open" }
	Plan.row_status([act], act) == "done, not planned"
		and Plan.row_status([open, act], act) == "not matched yet"
		and Plan.row_status([{ ..open, status: "done" }, act], act) == "done, not planned"
		and Plan.row_status([{ ..open, day: "2026-12-22" }, act], act) == "done, not planned"
		and Plan.row_status([open, act], open) == Plan.status_text(open)
}
