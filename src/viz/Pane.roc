import rr.Devices
import rr.Keys
import DisplayScale
import Labels

Pane :: [].{
	# ── the coach panel beside the views ───────────────────────────────────
	# With the coach panel's flag on, the window can lay the coach's
	# terminal beside the views: the views on the left, the coach on the
	# right, a gap between them that is the divider the athlete drags. One
	# side has the keyboard at a time. Everything here is the arithmetic and
	# the rules; main.roc reads the keys and the pointer and draws.

	Focus : [Views, Coach]

	# Whether the panel is open, the side with the keyboard, the views'
	# share of the width the two panels split, whether the divider is being
	# dragged, and the tick of the last press on the divider, which a second
	# press soon after makes a double click.
	State : { open : Bool, focus : Focus, split : F32, drag : Bool, pressed_at : U64 }

	closed : State
	closed = { open: Bool.False, focus: Views, split: default_split, drag: Bool.False, pressed_at: 0 }

	# the window's margin round both panels, as Labels.panel insets a view
	edge : F32
	edge = 16

	# the gap between the panels, which is the divider
	gap : F32
	gap = 12

	# the narrowest each side may be: the views keep the width their stacked
	# layout is gated at, the coach forty columns of its terminal. Both fit
	# beside each other in the smallest logical window DisplayScale lays out.
	views_min : F32
	views_min = 400

	coach_min : F32
	coach_min = 320

	# the views' share of the width between the window's edges when nothing
	# else is asked for: half each, which on the default window at the
	# default scale gives the coach about sixty columns
	default_split : F32
	default_split = 0.5
	# the coach panel's padding round its terminal
	coach_pad : F32
	coach_pad = 16

	# The window as the open panel lays it out, in logical units: the scale,
	# the whole window, the views' panel width and the coach's panel. The
	# scale is the one the closed window draws at (DisplayScale.layout), so
	# text keeps its size when the panel opens and the views reflow into
	# their share. A split is held between the two minimum widths; a window
	# too narrow for both keeps the coach at its minimum and gives the views
	# the rest.
	Layout : { scale : F32, full : { w : F32, h : F32 }, views : F32, coach : Labels.Rect }

	layout : I64, F32, { w : F32, h : F32 } -> Layout
	layout = |percent, split, pixels| {
		s = (DisplayScale.layout(percent, pixels)).scale
		full = { w: pixels.w / s, h: pixels.h / s }
		room = F32.max(0.0, full.w - 2.0 * edge - gap)
		hi = F32.max(0.0, room - coach_min)
		lo = F32.min(views_min, hi)
		views = F32.max(lo, F32.min(hi, split * room))
		{ scale: s, full, views, coach: { x: edge + views + gap, y: edge, w: room - views, h: F32.max(0.0, full.h - 2.0 * edge) } }
	}

	# the window the views lay themselves out in: their panel and its margin
	views_w : Layout -> F32
	views_w = |l| l.views + 2.0 * edge

	# the divider: the gap between the panels, the height of the panels
	divider : Layout -> Labels.Rect
	divider = |l| { x: edge + l.views, y: edge, w: gap, h: l.coach.h }

	# the coach's panel and the divider's handle from the whole window and
	# the views' share of it, as the render reads them back from the model
	coach_of : { w : F32, h : F32 }, F32 -> Labels.Rect
	coach_of = |full, vw| { x: vw - edge + gap, y: edge, w: F32.max(0.0, full.w - vw - gap), h: F32.max(0.0, full.h - 2.0 * edge) }

	# the handle drawn at the divider's middle
	handle_of : { w : F32, h : F32 }, F32 -> Labels.Rect
	handle_of = |full, vw| { x: vw - edge + gap / 2.0 - 2.0, y: full.h / 2.0 - 22.0, w: 4.0, h: 44.0 }

	# the pointer is on the divider: the gap and a little either side, so the
	# panels' rounded edges are part of what takes the drag
	on_divider : Layout, { x : F32, y : F32 } -> Bool
	on_divider = |l, p| {
		d = divider(l)
		p.x >= d.x - 3.0 and p.x <= d.x + d.w + 3.0 and p.y >= d.y and p.y <= d.y + d.h
	}

	# the pointer is over the coach's panel
	on_coach : Layout, { x : F32, y : F32 } -> Bool
	on_coach = |l, p| p.x >= l.coach.x and p.x <= l.coach.x + l.coach.w and p.y >= l.coach.y and p.y <= l.coach.y + l.coach.h

	# the split a divider dragged to this x asks for: the gap's middle under
	# the pointer, as a share of the room the panels split
	split_at : Layout, F32 -> F32
	split_at = |l, x| {
		room = l.full.w - 2.0 * edge - gap
		if (room <= 0.0) default_split else F32.max(0.0, F32.min(1.0, (x - edge - gap / 2.0) / room))
	}

	# a second press on the divider within this many ticks is a double click
	double_ticks : U64
	double_ticks = 24

	# ── focus ──────────────────────────────────────────────────────────────
	# Ctrl+` opens the panel with the keyboard on the coach and closes it
	# with the keyboard back on the views; Ctrl+Tab moves the keyboard
	# between the two while it is open; a click on either panel gives it
	# the keyboard.
	toggled : State -> State
	toggled = |s| if (s.open) { ..s, open: Bool.False, focus: Views, drag: Bool.False } else { ..s, open: Bool.True, focus: Coach }

	switched : State -> State
	switched = |s| if (s.open) { ..s, focus: (if (s.focus == Coach) Views else Coach) } else s

	# One frame's keys and the header's coach chip, with the flag on: a
	# Control chord on ` or a press on the chip opens or closes the panel,
	# and a Control chord on Tab moves the keyboard. `ctrl` is Control as
	# the window's chords read it (chord_ctrl).
	keyed : State, { on : Bool, ctrl : Bool, chip : Bool }, Devices.Snapshot -> State
	keyed = |s, k, d|
		if (k.on and ((k.ctrl and d.is_key_pressed(KeyGrave)) or k.chip)) toggled(s)
		else if (k.on and k.ctrl and d.is_key_pressed(KeyTab)) switched(s)
		else s

	# ── Control as a chord reads it ────────────────────────────────────────
	# A chord is Control held when its key went down, which is not always
	# Control held when the frame ends. The window reads its input once a
	# frame, and an idle window draws only a few frames a second, so a
	# quick Ctrl+` (Control down, the key down and up, Control up) can land
	# whole between two frames and leave Control up at the frame's end. The
	# frame's events keep the order the window system delivered them in, so
	# Control counts as held at a key's press when it was down at the
	# frame's start or went down before the press, and had not come up
	# since. A Control key's state at the frame's start is the opposite of
	# its first edge among the events, and its state at the frame's end when
	# it has none. A snapshot with no events, as a scripted one may be,
	# reads the state at the frame's end alone.
	ctrl_keys : List(Keys.Key)
	ctrl_keys = [KeyLeftControl, KeyRightControl]

	same_key : Keys.Key, Keys.Key -> Bool
	same_key = |a, b| Keys.key_code(a) == Keys.key_code(b)

	# whether a Control key was down at the frame's start
	ctrl_at_start : Devices.Snapshot, Keys.Key -> Bool
	ctrl_at_start = |d, c| {
		first = List.fold(
			d.events,
			Unseen,
			|acc, e|
				match acc {
					Unseen =>
						match e {
							KeyPressed(k) if same_key(k, c) => WasUp
							KeyReleased(k) if same_key(k, c) => WasDown
							_ => Unseen
						}
					seen => seen
				},
		)
		match first {
			WasUp => Bool.False
			WasDown => Bool.True
			Unseen => d.is_key_down(c)
		}
	}

	# whether `key` went down this frame while a Control key was held
	ctrl_at_press : Devices.Snapshot, Keys.Key -> Bool
	ctrl_at_press = |d, key| {
		start = { left: ctrl_at_start(d, KeyLeftControl), right: ctrl_at_start(d, KeyRightControl), hit: Bool.False }
		walked = List.fold(
			d.events,
			start,
			|s, e|
				match e {
					KeyPressed(k) if same_key(k, KeyLeftControl) => { ..s, left: Bool.True }
					KeyReleased(k) if same_key(k, KeyLeftControl) => { ..s, left: Bool.False }
					KeyPressed(k) if same_key(k, KeyRightControl) => { ..s, right: Bool.True }
					KeyReleased(k) if same_key(k, KeyRightControl) => { ..s, right: Bool.False }
					KeyPressed(k) if same_key(k, key) => { ..s, hit: s.hit or s.left or s.right }
					_ => s
				},
		)
		walked.hit
	}

	# Control as the window's chords read it this frame: held at the
	# frame's end, or held when one of the window's keys went down
	chord_ctrl : Devices.Snapshot -> Bool
	chord_ctrl = |d| List.any(ctrl_keys, |c| d.is_key_down(c)) or List.any(window_keys, |k| ctrl_at_press(d, k))

	# a press on the coach's panel gives it the keyboard, a press on the
	# views' side gives it back, and a press on the divider moves neither
	clicked : State, Layout, { x : F32, y : F32 } -> State
	clicked = |s, l, p|
		if (!(s.open) or on_divider(l, p)) s
		else if (on_coach(l, p)) { ..s, focus: Coach }
		else if (p.x < l.coach.x - gap) { ..s, focus: Views }
		else s

	# A directive's word: one naming the panel's number opens it, a pane of
	# coach opens it with the keyboard on the coach, a pane of views gives
	# the keyboard back to the views; any other pane changes nothing.
	directed : State, Bool, Str -> State
	directed = |s, opens, pane|
		if (pane == "coach") { ..s, open: Bool.True, focus: Coach }
		else if (pane == "views") { ..s, focus: Views }
		else if (opens) { ..s, open: Bool.True }
		else s

	coach_keys : State -> Bool
	coach_keys = |s| s.open and s.focus == Coach

	# the side with the keyboard as the focus row reports it, in a
	# directive's words, or '' while the flag is off or the panel is
	# closed, when there is no other side to name
	reported : State, Bool -> Str
	reported = |s, on| if (!on or !s.open) "" else if (s.focus == Coach) "coach" else "views"

	# the save queue after a frame: a save spawned is in flight; a change
	# that could not be saved because one was waits for the next
	saving : { busy : Bool, again : Bool, err : Str }, Bool, Bool -> { busy : Bool, again : Bool, err : Str }
	saving = |q, changed, spawned| { ..q, busy: q.busy or spawned, again: (if (spawned) Bool.False else q.again or changed) }

	# How long a statement the window sends waits for a database another
	# writer holds (main.roc's open_db! opens every connection with it).
	busy_ms : U64
	busy_ms = 5_000

	# On quit the window waits for the save in flight, then sends the one
	# queued behind it, and leaves once neither is outstanding or the wait has
	# run past what both can take at the busy wait. A save that fails in that
	# time records its reason as any failed save does.
	save_wait_secs : U64
	save_wait_secs = 2 * (busy_ms // 1000) + 1

	quit_save : { busy : Bool, again : Bool, err : Str }, U64 -> { send : Bool, settled : Bool }
	quit_save = |q, waited_secs| { send: !(q.busy) and q.again, settled: (!(q.busy) and !(q.again)) or waited_secs >= save_wait_secs }

	# ── the key gate ───────────────────────────────────────────────────────
	# While the coach has the keyboard, the views see no key but the
	# window's own: the Control keys, and with Control held the panel's two
	# keys and the scale's three. Every other key edge and every typed
	# character belongs to the coach. The mouse is not gated.
	window_keys : List(Keys.Key)
	window_keys = [KeyGrave, KeyTab, KeyEqual, KeyMinus, Key0]

	kept_code : Bool, U64 -> Bool
	kept_code = |ctrl, code|
		code == Keys.key_code(KeyLeftControl) or code == Keys.key_code(KeyRightControl) or (ctrl and List.any(window_keys, |k| Keys.key_code(k) == code))

	gate : Devices.Snapshot, Bool -> Devices.Snapshot
	gate = |d, ctrl| {
		keys = List.map_with_index(d.keys, |b, i| if (kept_code(ctrl, i)) b else 0)
		events = List.keep_if(
			d.events,
			|e|
				match e {
					KeyPressed(k) => kept_code(ctrl, Keys.key_code(k))
					KeyReleased(k) => kept_code(ctrl, Keys.key_code(k))
					Text(_) => Bool.False
					_ => Bool.True
				},
		)
		{ ..d, keys, events, text_input: "" }
	}

	# ── what the window keeps ──────────────────────────────────────────────
	# The open state and the split, as the window's own table (Db.viz_state)
	# keeps them between launches: "1" for open, the split as a decimal
	# share. The keyboard is not kept: every launch starts with it on the
	# views. What does not read keeps the panel closed at the default split.
	open_key : Str
	open_key = "coach_open"

	split_key : Str
	split_key = "coach_split"

	open_text : State -> Str
	open_text = |s| if (s.open) "1" else "0"

	split_text : State -> Str
	split_text = |s| {
		thousandths = F32.round_to_i64_try(s.split * 1000.0) ?? 500
		whole = thousandths // 1000
		rest = thousandths % 1000
		pad = if (rest < 10) "00" else if (rest < 100) "0" else ""
		"${I64.to_str(whole)}.${pad}${I64.to_str(rest)}"
	}

	stored : Str, Str -> State
	stored = |open, split| {
		share = match F32.from_str(split) {
			Ok(v) if v >= 0.0 and v <= 1.0 => v
			_ => default_split
		}
		{ ..closed, open: open == "1", split: share }
	}
}

# the open panel draws at the scale the closed window draws at, for every
# scale the athlete can ask for, on every window and at every split, so
# text keeps its size; each side keeps its minimum width throughout
expect {
	windows = [{ w: 1470.0, h: 900.0 }, { w: 980.0, h: 600.0 }, { w: 2560.0, h: 1440.0 }, { w: 2000.0, h: 600.0 }, { w: 1225.0, h: 1200.0 }]
	List.all(
		[100, 125, 150, 175, 200],
		|pct|
			List.all(
				windows,
				|px|
					List.all(
						[0.0, Pane.default_split, 1.0],
						|sp| {
							l = Pane.layout(pct, sp, px)
							(l.scale - (DisplayScale.layout(pct, px)).scale).abs() < 0.001 and l.views >= Pane.views_min - 0.01 and l.coach.w >= Pane.coach_min - 0.01
						},
					),
			),
	)
}

# both minimums fit side by side in the narrowest logical window the
# window lays out, so no scale leaves either side short
expect 2.0 * Pane.edge + Pane.gap + Pane.views_min + Pane.coach_min <= I32.to_f32(DisplayScale.min_width)

# the default split halves the room between the window's edges: 713 points
# each on the default window at 100%, and 468 each at the default 150%,
# where that window is the minimum layout, as is the smallest window
expect {
	l = Pane.layout(100, Pane.default_split, { w: 1470.0, h: 900.0 })
	d = Pane.layout(150, Pane.default_split, { w: 1470.0, h: 900.0 })
	s = Pane.layout(150, Pane.default_split, { w: 980.0, h: 600.0 })
	(l.views - 713.0).abs() < 0.01 and (l.coach.w - 713.0).abs() < 0.01
		and (l.coach.x - (16.0 + 713.0 + 12.0)).abs() < 0.01 and (l.coach.x + l.coach.w - (1470.0 - 16.0)).abs() < 0.01
		and (d.scale - 1.5).abs() < 0.001 and (d.views - 468.0).abs() < 0.01 and (d.coach.w - 468.0).abs() < 0.01 and (d.coach.x + d.coach.w - (980.0 - 16.0)).abs() < 0.01
		and (s.views - 468.0).abs() < 0.01 and (s.coach.w - 468.0).abs() < 0.01
}

# a dragged split stops at either side's minimum, and the drag lands the
# gap's middle under the pointer
expect {
	l = Pane.layout(100, 0.1, { w: 1470.0, h: 900.0 })
	r = Pane.layout(100, 0.95, { w: 1470.0, h: 900.0 })
	mid = Pane.layout(100, Pane.split_at(l, 700.0), { w: 1470.0, h: 900.0 })
	(l.views - Pane.views_min).abs() < 0.01 and (r.coach.w - Pane.coach_min).abs() < 0.01 and ((Pane.divider(mid)).x + 6.0 - 700.0).abs() < 0.01
}

# the render reads back the layout's coach panel from the window and the
# views' share, and the handle sits at the divider's middle
expect {
	l = Pane.layout(150, 0.5, { w: 1470.0, h: 900.0 })
	c = Pane.coach_of(l.full, Pane.views_w(l))
	d = Pane.divider(l)
	h = Pane.handle_of(l.full, Pane.views_w(l))
	(c.x - l.coach.x).abs() < 0.01 and (c.w - l.coach.w).abs() < 0.01 and (c.h - l.coach.h).abs() < 0.01 and (h.x + h.w / 2.0 - (d.x + d.w / 2.0)).abs() < 0.01 and (h.y + h.h / 2.0 - (d.y + d.h / 2.0)).abs() < 0.01
}

# the divider takes the press between the panels, and the coach's panel
# is the coach's
expect {
	l = Pane.layout(100, Pane.default_split, { w: 1470.0, h: 900.0 })
	Pane.on_divider(l, { x: 735.0, y: 450.0 }) and !(Pane.on_divider(l, { x: 700.0, y: 450.0 })) and Pane.on_coach(l, { x: 1000.0, y: 450.0 }) and !(Pane.on_coach(l, { x: 700.0, y: 450.0 }))
}

# Ctrl+` opens onto the coach and closes onto the views; Ctrl+Tab moves
# the keyboard only while the panel is open
expect {
	o = Pane.toggled(Pane.closed)
	o.open and o.focus == Coach and Pane.coach_keys(o) and (Pane.toggled(o)).focus == Views and !((Pane.toggled(o)).open)
		and (Pane.switched(o)).focus == Views and (Pane.switched(Pane.closed)).focus == Views and !(Pane.coach_keys(Pane.switched(o)))
}

# while the coach has the keyboard the views see Control and, with it
# held, the window's keys, and nothing else: no letter, no ESC, no text
expect {
	d = Devices.none.with_key_pressed(KeyR).with_key_pressed(KeyEscape).with_key_down(KeyLeftControl).with_key_pressed(KeyTab).with_events([KeyPressed(KeyR), Text("r"), KeyPressed(KeyTab)])
	g = Pane.gate(d, Bool.True)
	h = Pane.gate(d, Bool.False)
	!(g.is_key_pressed(KeyR)) and !(g.is_key_pressed(KeyEscape)) and g.is_key_down(KeyLeftControl) and g.is_key_pressed(KeyTab) and g.events == [KeyPressed(KeyTab)] and g.text_input == ""
		and !(h.is_key_pressed(KeyTab)) and h.events == []
}

# the open state and split read back as they were kept with the keyboard
# on the views, and what does not read is the closed panel at the default
# split
expect {
	s = { ..Pane.closed, open: Bool.True, split: 0.5, focus: Coach }
	back = Pane.stored(Pane.open_text(s), Pane.split_text(s))
	back.open and back.focus == Views and (back.split - 0.5).abs() < 0.001 and Pane.split_text({ ..s, split: 0.625 }) == "0.625" and Pane.split_text({ ..s, split: 0.05 }) == "0.050"
		and Pane.stored("", "") == Pane.closed and Pane.stored("1", "2.5").split == Pane.default_split and Pane.stored("yes", "0.7").open == Bool.False
}

# From the coach's keyboard the window's own ways back always work:
# Ctrl+` closes onto the views, Ctrl+Tab moves the keyboard to them, the
# key gate lets both keys through with Control held, and a press on the
# views gives it back while a press on the divider does not
expect {
	l = Pane.layout(100, Pane.default_split, { w: 1470.0, h: 900.0 })
	c = { ..Pane.closed, open: Bool.True, focus: Coach }
	d = Devices.none.with_key_down(KeyLeftControl).with_key_pressed(KeyGrave).with_key_pressed(KeyTab)
	g = Pane.gate(d, Bool.True)
	(Pane.toggled(c)).focus == Views and !((Pane.toggled(c)).open)
		and (Pane.switched(c)).focus == Views
		and g.is_key_pressed(KeyGrave) and g.is_key_pressed(KeyTab)
		and (Pane.clicked(c, l, { x: 400.0, y: 450.0 })).focus == Views
		and (Pane.clicked(c, l, { x: 735.0, y: 450.0 })).focus == Coach
		and (Pane.clicked({ ..c, focus: Views }, l, { x: 1100.0, y: 450.0 })).focus == Coach
}

# a directive's pane: coach opens the panel onto the coach, views gives
# the keyboard back, the panel's number opens it and leaves the keyboard
# where it is, and a word outside the vocabulary changes nothing
expect {
	o = { ..Pane.closed, open: Bool.True }
	Pane.directed(Pane.closed, Bool.False, "coach") == { ..o, focus: Coach }
		and Pane.directed({ ..o, focus: Coach }, Bool.False, "views") == o
		and Pane.directed(Pane.closed, Bool.True, "") == o
		and Pane.directed(Pane.closed, Bool.False, "Coach") == Pane.closed
}

# the focus row names the side with the keyboard only while the panel is
# open with its flag on, in the words a directive's pane takes, so the
# word read back steers the panel to where it was
expect {
	o = { ..Pane.closed, open: Bool.True }
	Pane.reported({ ..o, focus: Coach }, Bool.True) == "coach"
		and Pane.reported(o, Bool.True) == "views"
		and Pane.reported({ ..o, focus: Coach }, Bool.False) == ""
		and Pane.reported({ ..Pane.closed, focus: Coach }, Bool.True) == ""
		and List.all([{ ..o, focus: Coach }, o], |s| Pane.directed(s, Bool.False, Pane.reported(s, Bool.True)) == s)
}

# a change while a save is in flight waits for its answer; the next frame
# after the answer saves it, so two saves are never in flight together
expect {
	idle = { busy: Bool.False, again: Bool.False, err: "" }
	a = Pane.saving(idle, Bool.True, Bool.True)
	b = Pane.saving(a, Bool.True, Bool.False)
	c = Pane.saving({ ..b, busy: Bool.False }, Bool.False, Bool.True)
	a.busy and !(a.again) and b.busy and b.again and c.busy and !(c.again)
}

# A change queued behind a save in flight is still written on quit: the
# window waits for the first save's answer, then sends the queued one, and
# leaves only once it has answered too, or once the wait passes what two
# saves at the busy wait can take
expect {
	queued = { busy: Bool.True, again: Bool.True, err: "" }
	answered = { ..queued, busy: Bool.False }
	sent = { ..answered, busy: Bool.True, again: Bool.False }
	done = { ..sent, busy: Bool.False }
	Pane.quit_save(queued, 0) == { send: Bool.False, settled: Bool.False }
		and Pane.quit_save(answered, 1) == { send: Bool.True, settled: Bool.False }
		and Pane.quit_save(sent, 2) == { send: Bool.False, settled: Bool.False }
		and Pane.quit_save(done, 3) == { send: Bool.False, settled: Bool.True }
		and (Pane.quit_save(queued, Pane.save_wait_secs)).settled
		and Pane.save_wait_secs * 1000 > 2 * Pane.busy_ms
}

# A quick Ctrl+` that lands whole in one frame, Control down, the key down
# and up, Control up, is a chord though Control is up at the frame's end,
# and so is the key pressed while Control, held since an earlier frame,
# comes up in the same frame; Control that came up before the key went
# down, or a frame with no Control at all, makes none. Either Control key
# chords, and the key gate lets the chord's key through to the views.
expect {
	quick = Devices.none.with_key_released(KeyLeftControl).with_key_pressed(KeyGrave).with_events([KeyPressed(KeyLeftControl), KeyPressed(KeyGrave), KeyReleased(KeyGrave), KeyReleased(KeyLeftControl)])
	late = Devices.none.with_key_released(KeyRightControl).with_key_pressed(KeyGrave).with_events([KeyPressed(KeyGrave), KeyReleased(KeyRightControl)])
	early = Devices.none.with_key_released(KeyLeftControl).with_key_pressed(KeyGrave).with_events([KeyReleased(KeyLeftControl), KeyPressed(KeyGrave)])
	plain = Devices.none.with_key_pressed(KeyGrave).with_events([KeyPressed(KeyGrave)])
	on = |d| Pane.keyed(Pane.closed, { on: Bool.True, ctrl: Pane.chord_ctrl(d), chip: Bool.False }, d)
	!(quick.is_key_down(KeyLeftControl)) and Pane.chord_ctrl(quick) and (on(quick)).open and (on(quick)).focus == Coach
		and Pane.chord_ctrl(late) and (on(late)).open
		and !(Pane.chord_ctrl(early)) and !((on(early)).open)
		and !(Pane.chord_ctrl(plain)) and !((on(plain)).open)
		and (Pane.gate(quick, Pane.chord_ctrl(quick))).is_key_pressed(KeyGrave)
}

# Control held at the frame's end still chords with no events to order it,
# as a scripted frame may arrive, and Ctrl+Tab moves the keyboard only
# while the panel is open
expect {
	held = Devices.none.with_key_down(KeyLeftControl).with_key_pressed(KeyTab)
	o = { ..Pane.closed, open: Bool.True, focus: Coach }
	k = { on: Bool.True, ctrl: Pane.chord_ctrl(held), chip: Bool.False }
	Pane.chord_ctrl(held) and (Pane.keyed(o, k, held)).focus == Views and Pane.keyed(Pane.closed, k, held) == Pane.closed
}

# A press on the header's coach chip opens the panel onto the coach and a
# second closes it onto the views, with no key at all; with the flag off
# the chip is not drawn and a press changes nothing
expect {
	chip = { on: Bool.True, ctrl: Bool.False, chip: Bool.True }
	opened = Pane.keyed(Pane.closed, chip, Devices.none)
	closed = Pane.keyed(opened, chip, Devices.none)
	opened.open and opened.focus == Coach and !(closed.open) and closed.focus == Views
		and Pane.keyed(Pane.closed, { ..chip, on: Bool.False }, Devices.none) == Pane.closed
}
