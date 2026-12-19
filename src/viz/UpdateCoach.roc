import core.Bus
import rr.App
import rr.Devices
import rr.Files
import Chrome
import Directive
import DisplayScale
import Frame
import Pane
import Scene
import Scroll
import Term
import TermGrid
import TermKeys
import TermView
import StateCoach
import Ui

UpdateCoach :: [].{

	# What a write to the helper leaves: one that went out lets the next go
	# and clears the reason the last was lost; one that failed drops what
	# was queued behind it but closes a paste it cut short
	# (TermKeys.failed), and the panel's chip says which was lost and why.
	typed_answer : StateCoach.Typing, Try({}, Str) -> StateCoach.Typing
	typed_answer = |t, r|
		match r {
			Ok(_) => { ..t, out: { ..t.out, busy: Bool.False }, err: "" }
			Err(why) => {
				f = TermKeys.failed(t.out)
				{ ..t, out: f.out, err: (if (f.cut) "a paste was cut short: ${why}" else "typing was lost: ${why}") }
			}
		}

	# What a write to the helper leaves of the terminal: one that went out
	# keeps it, and one that failed loses the helper, since part of a frame
	# may be on the wire and Term.send! has closed the connection.
	typed_link : Term.Link, Try({}, Str) -> Term.Link
	typed_link = |link, r|
		match r {
			Ok(_) => link
			Err(why) => Term.landed(link, Lost(why))
		}

	# The launcher's optional third argument, `--paste-file=<path>`: a file
	# under the launch directory whose text, read at launch, paste sends in
	# place of the clipboard, so a test pastes without touching the system's
	# clipboard. "" when the launcher names none, which is every launcher an
	# athlete runs.
	paste_file_of : List(Str) -> Str
	paste_file_of = |args|
		match List.get(args, 3) {
			Ok(a) =>
				match Str.split_first(a, "--paste-file=") {
					Ok({ before, after }) if before == "" => after
					_ => ""
				}
			Err(_) => ""
		}

	# Where paste reads from, as the launcher's arguments say: the clipboard,
	# or the paste file's text, read here at launch since a file may be read in
	# init! and never in update!.
	paste_from! : App.Io, List(Str) => StateCoach.PasteFrom
	paste_from! = |io, args| {
		file = paste_file_of(args)
		if file == "" {
			Clipboard
		} else {
			match (io.files().open_working_directory_read!(), Files.RelativePath.from_str(file)) {
				(Ok(d), Ok(p)) =>
					match d.read_bytes!(p) {
						Ok(b) => Fixed(Str.from_utf8_lossy(b))
						Err(_) => Unreadable(file)
					}
				_ => Unreadable(file)
			}
		}
	}

	# What paste sends: the clipboard's text, or the paste file's. Err says
	# why there is nothing to paste.
	paste_text! : App.Io, StateCoach.PasteFrom => Try(Str, Str)
	paste_text! = |io, from|
		match from {
			Clipboard =>
				match io.clipboard().read_text!() {
					Ok(t) => Ok(t)
					Err(TooLarge) => Err("the clipboard holds more than 64 KiB")
					Err(_) => Err("the clipboard holds no text")
				}
			Fixed(t) => Ok(t)
			Unreadable(file) => Err("${file} could not be read")
		}

	# a directive's pane while the coach panel's flag is off: a side of the
	# window there is no panel to give the keyboard to
	pane_off_refusal : Bool, Str -> Str
	pane_off_refusal = |on, p| if (on or p == "" or Bus.pane_refusal(p) != "") "" else "pane ${p} refused: the coach panel is off"

	# The number a directive names to open the coach panel beside the view
	# showing, while the panel's flag is on (TermView.view, one past the last
	# view); with the flag off it is a view number like any past the last.
	coach_view : Bool, I64 -> Bool
	coach_view = |on, v| on and v == U8.to_i64(TermView.view)

	# a directive as refusals_for judges it: while the flag is on, one naming
	# the coach panel names no view it refuses
	judged : { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str }, Bool -> { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str }
	judged = |dv, on| if (coach_view(on, dv.view)) { ..dv, view: -1 } else dv

	# The coach panel and the views' share of the window for this frame: the
	# panel's keys, chip, divider and directive, the layout they leave, and
	# the input the views see (only while the pointer is over their side).
	pane_step : { model : Ui.Model, d0 : Devices.Snapshot, dk : Devices.Snapshot, ctrl : Bool, ui_percent : I64, pixels : { w : F32, h : F32 }, tick : U64, directive : Ui.Asked } -> { panel_on : Bool, raw : { x : F32, y : F32 }, on_div : Bool, dragging : Bool, pane2 : Pane.State, lay : Pane.Layout, full : { w : F32, h : F32 }, shift : F32, win : { w : F32, h : F32 }, layout : { scale : F32, w : F32, h : F32 }, d : Devices.Snapshot, pointer : { x : F32, y : F32 }, seen : Bool, m0 : { x : F32, y : F32 }, save_now : Bool, pane_save2 : { busy : Bool, again : Bool, err : Str } }
	pane_step = |{ model, d0, dk, ctrl, ui_percent, pixels, tick, directive }| {
		# The coach panel, while its flag is on (Pane): Ctrl+` and the header's
		# coach chip open and close it, Ctrl+Tab moves the keyboard between the
		# views and the coach, a directive naming the coach's view opens it, a
		# press on either panel gives that panel the keyboard, and the divider
		# drags the split, a double click putting it back. Open or closed, the
		# window draws at the scale asked for (DisplayScale.layout), and the
		# views lay out in their share of it; a views share too narrow for one
		# title row stacks it and moves the views down. The chip is hit where
		# the last frame drew it.
		chip_press = model.coach.on and d0.mouse.is_button_pressed(Left) and Chrome.on_coach_chip(model.win, DisplayScale.point(d0.mouse.position(), model.ui_scale))
		pane_key = Pane.keyed(model.pane, { on: model.coach.on, ctrl, chip: chip_press }, dk)
		pane_dir = if (directive.has_d and model.coach.on) Pane.directed(pane_key, coach_view(model.coach.on, directive.view), directive.pane) else pane_key
		panel_on = model.coach.on and pane_dir.open
		at = Pane.layout(ui_percent, pane_dir.split, pixels)
		scale = at.scale
		raw = DisplayScale.point(d0.mouse.position(), scale)
		pressed = d0.mouse.is_button_pressed(Left)
		on_div = panel_on and Pane.on_divider(at, raw)
		double = on_div and pressed and pane_dir.pressed_at > 0 and tick - pane_dir.pressed_at <= Pane.double_ticks
		dragging = panel_on and !double and ((on_div and pressed) or (pane_dir.drag and d0.mouse.is_button_down(Left)))
		split = if (double) Pane.default_split else if (dragging) Pane.split_at(at, raw.x) else pane_dir.split
		focus = if (panel_on and pressed and !chip_press) (Pane.clicked(pane_dir, at, raw)).focus else pane_dir.focus
		pane2 = { ..pane_dir, split, focus, drag: dragging, pressed_at: (if (double) 0 else if (on_div and pressed) tick else pane_dir.pressed_at) }
		lay = Pane.layout(ui_percent, split, pixels)
		full = lay.full
		views_w = if (panel_on) Pane.views_w(lay) else full.w
		shift = if (Chrome.stacked(views_w)) Chrome.stack_shift else 0.0
		win = { w: views_w, h: full.h - shift }
		layout = { scale, w: win.w, h: win.h }
		# the views see the pointer, the mouse's buttons and its wheel only
		# while it is over their side and the divider is not being dragged
		on_views = !panel_on or (!dragging and raw.x < (Pane.divider(lay)).x - 3.0)
		d = if (on_views) dk else { ..dk, mouse: { ..dk.mouse, buttons: List.map(dk.mouse.buttons, |_| 0), wheel_x: 0.0, wheel_y: 0.0 } }
		pointer = d.mouse.delta()
		# a still window never sees the pointer, wherever the mouse rests
		seen = !(model.still) and Frame.pointer_seen(model.pointer_seen, pointer, d.mouse.is_button_down(Left) or d.mouse.is_button_down(Right) or (d.mouse.wheel_delta()).x != 0.0 or (d.mouse.wheel_delta()).y != 0.0)
		m0 = if (on_views) Frame.pointer_at(seen, { x: raw.x, y: raw.y - shift }) else { x: -1.0, y: -1.0 }
		# the open state and the split are kept once they settle: a key, a
		# directive or a double click, or the end of a drag. One save is in
		# flight at a time, and a change made while one is waits for its
		# answer and is saved then, so the last change is the one kept.
		pane_changed = model.coach.on and model.stride_dir != "" and (pane2.open != model.pane.open or double or (model.pane.drag and !dragging))
		save_now = (pane_changed or model.pane_save.again) and !(model.pane_save.busy)
		pane_save2 = Pane.saving(model.pane_save, pane_changed, save_now)
		{ panel_on, raw, on_div, dragging, pane2, lay, full, shift, win, layout, d, pointer, seen, m0, save_now, pane_save2 }
	}

	# The coach terminal's frame: whether the panel starts it, the size its
	# grid asks for, the keys and the paste typed into it, the wheel over it,
	# the frames due to the helper, and whether a task is due to read its
	# connection. The start, the read and the write are spawned by the
	# caller; the paste is read here.
	step! : { model : Ui.Model, model0 : Ui.Model, d0 : Devices.Snapshot, io : App.Io, panel_on : Bool, dragging : Bool, lay : Pane.Layout, raw : { x : F32, y : F32 }, now_ms : U64 } => { coach_size : Term.Size, coach_starts : Bool, typing_on : Bool, typed : TermKeys.Step, coach_read : Try(Term.Session, [NotReadable]), coach2 : Term.Link, sending : { send : List(U8), out : TermKeys.Out }, typing2 : StateCoach.Typing }
	step! = |{ model, model0, d0, io, panel_on, dragging, lay, raw, now_ms }| {
		# The coach terminal, only while the coach panel's flag is on: the panel
		# starts it the first time it opens, and again when it opens on a
		# terminal that has stopped, each start reading config coach_agent and
		# coach_resume afresh and running the agent they name or it finds
		# (Agent.start!). A live terminal keeps a task reading its connection
		# and a want out for the rows the panel shows, open or closed, so the
		# helper sends each new screen as it comes. The terminal is resized
		# to the size the panel's grid holds once that size has settled
		# (Term.settled), so resizing the window or dragging the divider
		# resizes the terminal when it stops.
		coach_size = TermView.size_for(lay.coach, Scene.measure_of(model))
		coach_starts = panel_on and model.stride_dir != "" and (
			match model.coach.link {
				Idle => Bool.True
				Gone(_) => !(model.pane.open)
				_ => Bool.False
			}
		)
		want2 = Term.wanted(model.coach.typing.want, coach_size, now_ms)
		# The coach's keyboard (TermKeys), while the coach has it, as the key
		# gate judged it: this frame's keys and the held key's repeats, and on
		# the paste chord the clipboard, queued behind what is still on its
		# way and sent to a live terminal one write at a time. Keys typed
		# while the terminal starts wait for it; a terminal that has stopped
		# takes nothing, so what was queued for it is dropped. Shift with Page
		# Up or Page Down pages the history while the screen keeps one.
		typing_on = model.coach.on and Pane.coach_keys(model0.pane)
		coach_grid = Term.grid_of(model.coach.link)
		typed = if (typing_on) TermKeys.frame(d0, Term.modes(model.coach.link), Term.command_keys(model.coach.link), !(coach_grid.alternate), now_ms, model.coach.typing.held) else { bytes: [], held: Nothing, paste: Bool.False, page: 0 }
		pasted =
			if typed.paste and Term.session_of(model.coach.link).is_ok() {
				match paste_text!(io, model.coach.typing.paste_from) {
					Ok(t) => Ok(TermKeys.paste_bytes(t, (Term.modes(model.coach.link)).bracketed))
					Err(why) => Err(why)
				}
			} else {
				Ok([])
			}
		# The wheel over the coach's grid, whichever panel has the keyboard,
		# goes where a terminal sends it (TermKeys.wheel): to the program
		# that takes it, or through the terminal's history. A key or a paste
		# sent to the program, or the wheel sent to it, returns the panel to
		# the live screen; new output leaves it on the rows it shows.
		coach_area = TermView.area(lay.coach)
		coach_cell = TermView.cell(Scene.measure_of(model))
		wheeled = if (panel_on and !dragging and Pane.on_coach(lay, raw)) TermKeys.wheel(Scroll.notch((d0.mouse.wheel_delta()).y), coach_grid, TermView.cell_at(coach_area, coach_cell, coach_grid, raw)) else History(0)
		wheel_bytes =
			match wheeled {
				Send(b) => b
				History(_) => []
			}
		wheel_rows =
			match wheeled {
				History(r) => r
				Send(_) => 0
			}
		to_program = !(List.is_empty(typed.bytes)) or typed.paste or !(List.is_empty(wheel_bytes))
		coach_rows = wheel_rows + typed.page * U64.to_i64_wrap(coach_grid.rows)
		coach_s = if (to_program) Term.to_bottom(model.coach.link) else Term.scrolled(model.coach.link, coach_rows)
		out1 =
			match model.coach.link {
				Gone(_) => TermKeys.idle_out
				_ => { ..model.coach.typing.out, queued: List.join([model.coach.typing.out.queued, typed.bytes, pasted ?? [], wheel_bytes]) }
			}
		# One write is out at a time, so the helper reads the frames in the
		# order they were made: when none is, this frame's write carries a
		# resize that is due, a want that is due, and the next of the typed
		# bytes, any of which may be absent.
		live = Term.session_of(model.coach.link).is_ok()
		free = live and !(out1.busy)
		keys = if (live) TermKeys.next(out1) else { send: [], out: out1 }
		resize = if (free) Term.resize_due(coach_s, want2, now_ms) else Err(NoResize)
		want = if (free and model.coach.on) Term.pollable(coach_s) else Err(NotPollable)
		send = List.join([
			match resize {
				Ok(size) => Term.resize_frame(size)
				Err(_) => []
			},
			match want {
				Ok(p) => Term.want_frame(p.gen, p.scroll)
				Err(_) => []
			},
			Term.input_frame(keys.send),
		])
		coach_w = if (want.is_ok()) Term.asking(coach_s) else coach_s
		coach_z = match resize {
			Ok(size) => Term.resized(coach_w, size)
			Err(_) => coach_w
		}
		coach_read = Term.readable(coach_z)
		coach2 = if (coach_starts) Starting else if (coach_read.is_ok()) Term.reading(coach_z) else coach_z
		sending = { send, out: if (List.is_empty(send)) keys.out else { ..keys.out, busy: Bool.True } }
		typing_err = match pasted {
			Err(why) => "nothing pasted: ${why}"
			Ok(_) => model.coach.typing.err
		}
		typing2 = { ..model.coach.typing, held: typed.held, out: sending.out, want: want2, err: typing_err }
		{ coach_size, coach_starts, typing_on, typed, coach_read, coach2, sending, typing2 }
	}
}

expect {
	t = { ..StateCoach.no_typing, out: { busy: Bool.True, queued: List.concat(['x'], TermKeys.paste_close), open: Bool.True } }
	cut = UpdateCoach.typed_answer(t, Err("gone"))
	took = UpdateCoach.typed_answer({ ..cut, out: { ..cut.out, busy: Bool.True } }, Ok({}))
	cut.out.queued == TermKeys.paste_close and cut.err == "a paste was cut short: gone" and !(cut.out.busy)
		and took.err == "" and took.out.queued == TermKeys.paste_close and !(took.out.busy)
		and (UpdateCoach.typed_answer({ ..StateCoach.no_typing, out: { busy: Bool.True, queued: ['l'], open: Bool.False } }, Err("gone"))).err == "typing was lost: gone"
}

expect UpdateCoach.paste_file_of(["v", "/h/.stride", "/h", "--paste-file=paste.txt"]) == "paste.txt" and UpdateCoach.paste_file_of(["v", "/h/.stride", "/h"]) == "" and UpdateCoach.paste_file_of(["v", "/h/.stride", "/h", "paste.txt"]) == "" and UpdateCoach.paste_file_of(["v", "/h/.stride", "/h", "x--paste-file=y"]) == ""

expect UpdateCoach.pane_off_refusal(Bool.False, "coach") == "pane coach refused: the coach panel is off" and UpdateCoach.pane_off_refusal(Bool.True, "coach") == "" and UpdateCoach.pane_off_refusal(Bool.False, "") == "" and UpdateCoach.pane_off_refusal(Bool.False, "x") == ""

# the coach panel is a directive's to open only while the flag is on; off,
# its number is refused as an unknown view
expect {
	dv = { has_d: Bool.True, id: 0, view: 13, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "" }
	Directive.refusals_for(UpdateCoach.judged(dv, Bool.True), "", 0, 0, [], Bool.False, Bool.False) == ""
		and Directive.refusals_for(UpdateCoach.judged(dv, Bool.False), "", 0, 0, [], Bool.False, Bool.False) == "view 13 unknown"
		and Directive.refusals_for(UpdateCoach.judged({ ..dv, view: 16 }, Bool.True), "", 0, 0, [], Bool.False, Bool.False) == "view 16 unknown"
		and UpdateCoach.coach_view(Bool.True, 13) and !(UpdateCoach.coach_view(Bool.False, 13)) and !(UpdateCoach.coach_view(Bool.True, 12))
}

# the coach panel's number is one no published view takes, below the last,
# so no tab or published view lists it
expect U8.to_i64(TermView.view) < Directive.last_view and !(List.any(Directive.caps_views, |cv| cv.id == U8.to_i64(TermView.view)))

# a write that went out keeps the terminal live; one that failed, which
# may have left part of a frame on the wire, loses the helper with why
expect {
	live = Term.drawn({ ..TermGrid.empty, cols: 2, rows: 1 }, Bool.False)
	UpdateCoach.typed_link(live, Ok({})) == live
		and UpdateCoach.typed_link(live, Err("stride-term did not take what the window sent")) == Gone(Term.lost_text("stride-term did not take what the window sent"))
		and UpdateCoach.typed_link(Idle, Err("x")) == Idle
}
