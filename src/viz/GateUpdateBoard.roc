import Gate
import rr.Devices
import Ui
import UpdateBoard
import UpdateLists

# The expects of UpdateBoard that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateUpdateBoard :: [].{}

# the day cursor on the table after a run of wheel deltas, each frame's
# rows read as every list reads them (UpdateLists.wheel_rows)
table_walk : Ui.Model, List(F32) -> I64
table_walk = |model, ys| {
	none = { has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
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
	none = { has_d: Bool.False, id: -1.I64, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	m = Gate.empty_model(Gate.default_size)
	d = Devices.none.with_key_pressed(Key2)
	at = |view| (UpdateBoard.range_step({ model: { ..m, range: 30 }, d, view, win: m.win, m0: { x: 0.0, y: 0.0 }, directive: none, wheel_by: 0 })).range
	at(0) == 60 and at(9) == 30
}
