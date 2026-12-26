import rr.Devices
import Board
import Curve
import Gate
import Scroll
import Segmented
import Table
import Theme
import Ui
import UpdateLists
import Weeks

UpdateBoard :: [].{

	# The day cursor after a table row's click: the row the click hits on the
	# page laid out before it, the day whose detail opens or closes, and the
	# cursor the board and the table share once a hover over the board has
	# had its say. The detail's fetch is spawned by the caller.
	row_step : { model : Ui.Model, d : Devices.Snapshot, view : U8, view2 : U8, win : { w : F32, h : F32 }, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, cursor_dir : I64, cursor : I64, dir_cursor : Try(Board.Cursor, Str), walked : Board.Cursor } -> { row_hit : { hit : Bool, cb : I64 }, detail_day2 : Str, cursor2 : I64, cursor3 : I64, ahead3 : U64 }
	row_step = |{ model, d, view, view2, win, m, layout, cursor_dir, cursor, dir_cursor, walked }| {
		# the pre-click cursor: arrows and directives applied, row
		# clicks not yet - the scroll state a click resolves against; the
		# hover resolves against the post-click state it is about to draw
		cursor_pre = if (cursor_dir >= 0) cursor_dir else cursor
		ahead_pre =
			match dir_cursor {
				Ok(c) => c.ahead
				Err(_) => walked.ahead
			}
		row_hit =
			if view == 3 and d.mouse.is_button_pressed(Left) and m.x >= 36.0 and m.x < Table.table_edge(win.w, model.plan.detail_day) and m.y >= Table.rows_top {
				total = List.len(model.data)
				# the page laid out for the pre-click state: rows have their own heights, so the
				# hit is looked up by span rather than divided out of a pitch
				match Table.row_at(Table.page_for(model, cursor_pre), m.y) {
					Row(dayidx) =>
						match U64.to_i64_try(total - 1 - dayidx) {
							Ok(cb) => { hit: Bool.True, cb }
							Err(_) => { hit: Bool.False, cb: -1 }
						}
					None => { hit: Bool.False, cb: -1 }
				}
			} else { hit: Bool.False, cb: -1 }
		# a clicked row opens the day's detail panel (same row again closes
		# it); rows keep their place, and the crosshair follows so tabbing to
		# the board lines up
		clicked_day =
			if row_hit.hit {
				total4 = List.len(model.days)
				match I64.to_u64_try(row_hit.cb) {
					Err(_) => ""
					Ok(cb4) =>
						if (cb4 >= total4) ""
						else match List.get(model.days, total4 - 1 - cb4) {
							Ok(dy) => dy
							Err(_) => ""
						}
				}
			} else ""
		detail_day2 = if (row_hit.hit) (if (clicked_day == model.plan.detail_day) "" else clicked_day) else model.plan.detail_day
		# a clicked table row parks the crosshair on its day, a measured one;
		# otherwise the cursor stands where the arrows and a directive put it
		cursor2 = if (row_hit.hit) row_hit.cb else cursor_pre
		ahead2 = if (row_hit.hit) 0 else ahead_pre
		# moving the mouse over the form board's plot un-parks the crosshair:
		# the hover takes over while inside, and nothing lingers on the way
		# out. Only a cursor NOT re-parked this same frame (arrow, directive,
		# row click) clears, so a deliberate park always wins over drift. The
		# scale must also be unchanged: last frame's mouse_x/y were computed
		# at the PREVIOUS scale, so on a Ctrl +/- frame the same physical
		# pointer yields different logical coordinates and a still mouse
		# would read as drift, the hazard the trace drag guards too
		# (UpdateTrace.switch_step).
		cursor3 =
			if view2 == 0 and layout.scale == model.ui_scale and cursor2 == model.cursor and ahead2 == model.cursor_ahead and cursor2 >= 0 and (m.x != model.mouse_x or m.y != model.mouse_y) and m.y > (Board.geom(model)).top and m.y < win.h - Theme.pad_b and m.x >= Theme.pad_l and m.x <= win.w - Theme.pad_r {
				-1
			} else cursor2
		# a view that draws no projection holds the latest measured day in
		# place of a projected one (Board.held)
		ahead3 = (Board.held({ back: cursor3, ahead: ahead2 }, view2)).ahead
		{ row_hit, detail_day2, cursor2, cursor3, ahead3 }
	}

	# The cursor a directive's day asks for on the view it lands on, and on
	# the weeks tab the week it picks, each with why it was refused.
	directive_step : { model : Ui.Model, view : U8, directive : Ui.Asked, week_cursor2 : Str } -> { dir_cursor : Try(Board.Cursor, Str), cursor_dir : I64, cursor_why : Str, week_cursor3 : Str, week_why : Str }
	directive_step = |{ model, view, directive, week_cursor2 }| {
		# the cursor a directive's day asks for on the view it lands on
		# (Board.cursor_at): a measured day of the series, or a projected day
		# when that view draws the projection. cursor_dir is its days-back
		# index, or -2 when there is no directive day or the day is refused,
		# both of which leave the cursor alone; cursor_why is the refusal's
		# reason, "" when nothing was refused
		dir_cursor = if (directive.has_d and directive.cursor_day != "") (Board.cursor_at(model, directive.cursor_day, view)) else Err("")
		cursor_dir =
			match dir_cursor {
				Ok(c) => c.back
				Err(_) => -2
			}
		cursor_why =
			match dir_cursor {
				Ok(_) => ""
				Err(why) => why
			}
		# on the weeks tab a directive's day, once the series admits it, also
		# picks its week, as a click on that week's bar does; week_why is
		# why it picks none, "" when it picks one or asks for none
		week_dir = if (Weeks.is_week(view) and dir_cursor.is_ok()) (UpdateLists.week_for_day(Weeks.weeks_of({ ..model, view }), directive.cursor_day)) else Err("")
		week_cursor3 =
			match week_dir {
				Ok(wk) => wk
				Err(_) => week_cursor2
			}
		week_why =
			match week_dir {
				Ok(_) => ""
				Err(why) => why
			}
		{ dir_cursor, cursor_dir, cursor_why, week_cursor3, week_why }
	}

	# The form board's range and the day cursor it shares with the table: a
	# range chip, a directive's range or a key, and the arrows', wheel's and
	# keys' walk of the cursor.
	range_step : { model : Ui.Model, d : Devices.Snapshot, view : U8, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, directive : Ui.Asked, wheel_by : I64 } -> { clicked_chip : U64, range : U64, walked : Board.Cursor, cursor : I64 }
	range_step = |{ model, d, view, win, m0, directive, wheel_by }| {
		# the range control is a button row: a left click on a segment selects
		# it, hit-tested against the frame-true view render will draw, through
		# the control each view draws (Board.range_control on the board,
		# Curve.row on the power view)
		clicked_chip =
			if (view == 0 or view == 1) and d.mouse.is_button_pressed(Left) {
				match (if (view == 0) Segmented.hit(Board.range_control(win.w, model.range), m0.x, m0.y) else Curve.range_at(win.w, model.curve.keys, model.curve.shown.fam, m0.x, m0.y)) {
					Ok(0) => 30.U64
					Ok(1) => 60.U64
					Ok(2) => 90.U64
					_ => 0.U64
				}
			} else 0.U64
		# 1/2/3 answer to whichever view is showing: the form board's range, or
		# the curve's window — never both at once
		range =
			# a directive's range lands on the view the directive lands on —
			# judged against THIS frame's visible view (post-directive, post-TAB),
			# never the prior frame's. The curve keeps its own window
			# (UpdateCurve.window_step), never the form-board range.
			if (directive.has_d and view != 1 and (directive.range == 30 or directive.range == 60 or directive.range == 90)) (
				match I64.to_u64_try(directive.range) {
					Ok(rr) => rr
					Err(_) => model.range
				}
			) else
			# chips clicked on the power view re-window the curve
			# (UpdateCurve.window_step), not this
				if (view != 1 and clicked_chip > 0) clicked_chip
				# keys judge the same frame-true view the directive rule does — a
				# TAB and a range key in one frame land the range where TAB went;
				# the power view and the lifts page keep 1, 2 and 3 for their own
				else if (view == 1 or view == 9) model.range
				else if (d.is_key_pressed(Key1)) 30.U64
				else if (d.is_key_pressed(Key2)) 60.U64
				else if (d.is_key_pressed(Key3)) 90.U64
				else model.range
		# the day cursor the form board and the data table share (chart
		# crosshair, table scroll); the other views leave it parked. It counts
		# days back from the series' latest day, the last ANALYZED day and not
		# necessarily today (0 = that column, -1 = off); LEFT walks older,
		# RIGHT newer, and the board clamps to its window. On the table the
		# wheel walks it too, a row for each of the frame's wheel rows
		# (UpdateLists.wheel_rows), or a row for an up/down arrow: up older,
		# down newer. On the board RIGHT walks on from the latest measured day
		# into the projected days it draws (Board.step); the table holds
		# measured days only, so there RIGHT from the latest turns the cursor
		# off
		walked =
			if (view != 0 and view != 3) { back: model.cursor, ahead: model.cursor_ahead }
			else {
				here = { back: model.cursor, ahead: if (view == 0) model.cursor_ahead else 0 }
				projected = if (view == 0) List.len(Board.shown_proj(model)) else 0
				rows = if (view == 3) (Scroll.table_rows(wheel_by, d.is_key_pressed(KeyUp), d.is_key_pressed(KeyDown))) else 0
				older = if (d.is_key_pressed(KeyLeft)) 1 else if (rows < 0) 0 - rows else 0
				newer = if (older > 0) 0 else if (d.is_key_pressed(KeyRight)) 1 else if (rows > 0) rows else 0
				walk = |dir, n| List.fold(List.repeat(0, (I64.to_u64_try(n)) ?? 0), here, |c, _| Board.step(c, dir, projected))
				if (older > 0) walk(Older, older)
				else if (newer > 0) walk(Newer, newer)
				else { back: model.cursor, ahead: model.cursor_ahead }
			}
		cursor = walked.back
		{ clicked_chip, range, walked, cursor }
	}
}

# the day cursor on the table after a run of wheel deltas, each frame's
# rows read as every list reads them (UpdateLists.wheel_rows)
table_walk : Ui.Model, List(F32) -> I64
table_walk = |model, ys| {
	none = { has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "" }
	at = { x: 300.0, y: 300.0 }
	end = List.fold(
		ys,
		model,
		|m, y| {
			d = Devices.none.with_mouse_wheel({ x: 0.0, y })
			r = UpdateLists.wheel_rows({ model: m, d, win: m.win, m0: at })
			s = UpdateBoard.range_step({ model: m, d, view: 3, win: m.win, m0: at, directive: none, wheel_by: r.rows })
			{ ..m, list_wheel: r.list_wheel2, cursor: s.cursor, cursor_ahead: s.walked.ahead }
		},
	)
	end.cursor
}

# On the table a slow two-finger swipe toward the user on a macOS trackpad,
# five hundredths of a notch a frame for forty frames, walks the day cursor
# two days newer, a row each twenty frames; one mouse notch walks it a day
# as it always has, and three notches in one frame three days
expect {
	t = (List.first(Gate.table_models)) ?? { name: "", model: Gate.empty_model(Gate.default_size) }
	m = { ..t.model, cursor: 10, cursor_ahead: 0 }
	table_walk(m, List.repeat(-0.05, 40)) == 8 and table_walk(m, List.repeat(0.05, 40)) == 12
		and table_walk(m, [-1.0]) == 9 and table_walk(m, [1.0]) == 11 and table_walk(m, [-3.0]) == 7
}

# 1, 2 and 3 set the board's range on the board, and leave it on the lifts
# page, whose movement takes them for its mistakes
expect {
	none = { has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "" }
	m = Gate.empty_model(Gate.default_size)
	d = Devices.none.with_key_pressed(Key2)
	at = |view| (UpdateBoard.range_step({ model: { ..m, range: 30 }, d, view, win: m.win, m0: { x: 0.0, y: 0.0 }, directive: none, wheel_by: 0 })).range
	at(0) == 60 and at(9) == 30
}
