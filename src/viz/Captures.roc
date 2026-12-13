import rr.App
import rr.Capture
import rr.Files
import Career
import Chrome
import Directive
import Frame
import Map
import Ui

Captures :: [].{

	# why a directive's screenshot names no file: the host declined it, or the
	# host answered and no file of the shot's is there (dir_shot_task!)
	ShotError : [Host(Capture.ScreenshotError), NoFile]

	# why a screenshot named no file, in the status row's words
	shot_error_text : ShotError -> Str
	shot_error_text = |e|
		match e {
			Host(PathInvalid) => "capture png failed: the path is invalid"
			Host(PathEscapesOutputDir) => "capture png failed: the path leaves ./captures"
			Host(AlreadyPending) => "capture png failed: a screenshot is already pending"
			Host(WriteFailed) => "capture png failed: the file could not be written"
			Host(Busy) => "capture png failed: the host is busy"
			Host(Unavailable) => "capture png failed: capture is unavailable here"
			Host(PermissionDenied) => "capture png failed: the host refused the capture"
			NoFile => "capture png failed: the host answered but wrote no file"
		}

	# what a stat finds at a capture's path: nothing (or something that is not
	# a file), or a file's size and when it last changed, in nanoseconds
	FileSeen : [Absent, Seen({ size : U64, at : I128 })]

	# a shot wrote its file when one is there after it, not empty, and not the
	# file that stood there before it: a write moves the modification time
	shot_wrote : FileSeen, FileSeen -> Bool
	shot_wrote = |before, after|
		match after {
			Absent => Bool.False
			Seen(a) =>
				a.size > 0
					and match before {
						Absent => Bool.True
						Seen(b) => b.at != a.at
					}
		}

	# the file at `rel` under the window's working directory, the directory
	# the platform resolves its capture directory against
	file_seen! : App.Io, Str => FileSeen
	file_seen! = |io, rel|
		match (io.files().open_working_directory_read!(), Files.RelativePath.from_str(rel)) {
			(Err(_), _) | (_, Err(_)) => Absent
			(Ok(d), Ok(p)) =>
				match d.stat!(At(p)) {
					Ok(md) => if (md.kind == File) Seen({ size: md.size_bytes, at: md.modified.nanos_since_epoch() }) else Absent
					Err(_) => Absent
				}
		}

	# whether a capture's mark is still waiting on the host
	capture_is_pending : Ui.PendingCapture -> Bool
	capture_is_pending = |p|
		match p {
			NoCapture => Bool.False
			_ => Bool.True
		}

	# where the platform writes captures, relative to the window's working
	# directory: the platform refuses an absolute output dir, so the absolute path
	# a capture row reports is that working directory (resolved at load, see
	# load_model!) joined to this. The config and the report name the same
	# directory because both read it from here.
	capture_dir : Str
	capture_dir = "captures"

	# the file a capture of this name will be, under the working directory
	# `here`; relative when the working directory is unknown
	capture_path : Str, Str -> Str
	capture_path = |here, name| {
		rel = Str.concat(capture_dir, Str.concat("/", name))
		if (here == "") rel else Str.concat(here, Str.concat("/", rel))
	}

	# a host that has not answered a capture within ten seconds never will, and
	# the row closes rather than stays pending
	capture_timeout_ticks : U64
	capture_timeout_ticks = 10 * Frame.ticks_per_second

	# A PNG waits for its view to settle before the host is asked, and a view
	# waiting on a load (the map's runs tens of seconds on a full backfill)
	# settles late, so the armed wait has its own, longer limit and its own
	# reason; the host's ten seconds start when the shot is asked for.
	settle_timeout_ticks : U64
	settle_timeout_ticks = 180 * Frame.ticks_per_second

	# what one frame does about a pending capture: the host's screenshot answer
	# for the directive (not the S key's), the recorder's status, whether the
	# view has settled, and the frame's tick decide the next state and the one
	# effect the frame runs. A PNG is armed until the view has settled (a view
	# switch's crossfade and draw-in have finished, no trace fetch is in flight,
	# and on the map view the map has landed) so the file shows the view and not
	# the transition. A mark's result names a file only once it exists: a PNG's
	# when its shot wrote one (dir_shot_task!), a recording's when the stop
	# finished with bytes written. A start closes once the recorder reads
	# Active, with no result since its file is not written until the stop, and
	# a refusal the host latched for the next input closes it with the reason;
	# a stop closes on Finished or Failed. The armed wait ends at
	# settle_timeout_ticks and every wait on the host at capture_timeout_ticks,
	# each with no result
	CaptureEvent : { shot : [NoShot, ShotDone(I64, Try({}, ShotError))], rec : Capture.Status, settled : Bool, tick : U64 }

	CaptureAction : [Nothing, TakeShot({ id : I64, name : Str }), Mark({ id : I64, refused : Str, result : Str })]

	capture_step : Ui.PendingCapture, CaptureEvent -> { next : Ui.PendingCapture, act : CaptureAction }
	capture_step = |p, ev| {
		timed_out = |c| ev.tick - c.since >= capture_timeout_ticks
		give_up = |c, kind| { next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, "capture ${kind} failed: no answer from the host within 10 seconds"), result: "" }) }
		match p {
			NoCapture => { next: NoCapture, act: Nothing }
			ArmedShot(c) =>
				if (ev.tick - c.since >= settle_timeout_ticks) ({ next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, "capture png failed: the view was still loading after 180 seconds"), result: "" }) })
				else if (ev.settled) ({ next: AwaitingShot({ ..c, since: ev.tick }), act: TakeShot({ id: c.id, name: c.name }) })
				else { next: p, act: Nothing }
			AwaitingShot(c) =>
				match ev.shot {
					ShotDone(sid, res) if sid == c.id =>
						match res {
							Ok(_) => { next: NoCapture, act: Mark({ id: c.id, refused: c.refused, result: c.path }) }
							Err(e) => { next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, shot_error_text(e)), result: "" }) }
						}
					_ => if (timed_out(c)) (give_up(c, "png")) else { next: p, act: Nothing }
				}
			AwaitingStart(c) =>
				match ev.rec {
					Active(_) => { next: NoCapture, act: Mark({ id: c.id, refused: c.refused, result: "" }) }
					# the frame after the start reads the host's answer to it: an accepted
					# start reads Active, a rejected one the Failed the host latched, and
					# either overwrites what an earlier recording left
					Failed(f) => { next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, Str.concat("capture webm_start failed: ", rec_failure_text(f.reason))), result: "" }) }
					_ => if (timed_out(c)) (give_up(c, "webm_start")) else { next: p, act: Nothing }
				}
			AwaitingStop(c) =>
				match ev.rec {
					Finished(f) => if (f.bytes > 0) { next: NoCapture, act: Mark({ id: c.id, refused: c.refused, result: c.path }) } else { next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, "capture webm_stop failed: the recording wrote no file"), result: "" }) }
					Failed(f) => { next: NoCapture, act: Mark({ id: c.id, refused: Directive.join_refusal(c.refused, Str.concat("capture webm_stop failed: ", rec_failure_text(f.reason))), result: "" }) }
					_ => if (timed_out(c)) (give_up(c, "webm_stop")) else { next: p, act: Nothing }
				}
		}
	}

	# ESC closes a pending capture rather than leave its row pending: a window
	# that quits cannot answer, and an unmarked row would be applied again by
	# the next launch and refused as headless by every tick in between
	capture_abandon : Ui.PendingCapture -> CaptureAction
	capture_abandon = |p| {
		closed = |c, kind| Mark({ id: c.id, refused: Directive.join_refusal(c.refused, "capture ${kind} failed: the window closed before the host answered"), result: "" })
		match p {
			NoCapture => Nothing
			ArmedShot(c) => closed(c, "png")
			AwaitingShot(c) => closed(c, "png")
			AwaitingStart(c) => closed(c, "webm_start")
			AwaitingStop(c) => closed(c, "webm_stop")
		}
	}

	# the outcome a re-delivery re-reports: a capture's mark for the last
	# directive replaces what the frame that applied it recorded
	last_directive_after : { id : I64, refused : Str, result : Str }, CaptureAction -> { id : I64, refused : Str, result : Str }
	last_directive_after = |ld, act|
		match act {
			Mark(m) if m.id == ld.id => { id: m.id, refused: m.refused, result: m.result }
			_ => ld
		}

	# what the host answered a recording's start or stop; a name that is not a
	# relative path never reaches it
	RecAnswer : Try({}, [StartRefused(Capture.StartError), StopRefused(Capture.StopError), BadRecording])

	# the file a recording of a view is written to, in the format its
	# extension names (Platform.recording_ext); none until the window knows
	# its system, since the wrong format can end the window
	recording_name : Str, Str -> Try(Str, [SystemUnknown])
	recording_name = |view_name, ext| if (ext == "") Err(SystemUnknown) else Ok("${view_name}.${ext}")

	# a recording of whatever is on screen, by V or by a directive: GIF when
	# the name ends in .gif and WebM otherwise, full scale, 30fps, FixedStep
	# timing, so the same session records the same frames every time,
	# running until a stop ends it
	start_recording! : App.Io, Str => RecAnswer
	start_recording! = |io, name|
		match Files.RelativePath.from_str(name) {
			Err(_) => Err(BadRecording)
			Ok(path) =>
				match Capture.recording({ path, format: if (Str.ends_with(name, ".gif")) Gif else WebM, fps: 30, limit: UntilStopped, scale: Full, timing: FixedStep }) {
					Err(_) => Err(BadRecording)
					Ok(rec) => io.capture().start!(rec).map_err(|e| StartRefused(e))
				}
		}

	# what the S and V keys' answers say on screen: where a screenshot was
	# saved or why none was, and why a recording did not start or stop; a
	# start or stop the host took says nothing here, since the recording
	# badge reports it from the recorder's status
	KeyNote : { text : Str, bad : Bool }

	key_note : [ShotAnswer(Str, Try({}, ShotError)), RecAnswered(RecAnswer), RecWaits] -> Try(KeyNote, [Quiet])
	key_note = |answer| {
		failed = |why| Ok({ text: "recording failed: ${why}", bad: Bool.True })
		match answer {
			ShotAnswer(name, Ok(_)) => Ok({ text: "screenshot saved to ${capture_path("", name)}", bad: Bool.False })
			ShotAnswer(_, Err(e)) => Ok({ text: Str.replace_first(shot_error_text(e), "capture png failed", "screenshot failed"), bad: Bool.True })
			RecWaits => Ok({ text: "recording waits for the window to finish loading", bad: Bool.True })
			RecAnswered(Ok(_)) => Err(Quiet)
			RecAnswered(Err(BadRecording)) => failed("the recording's name or settings were refused")
			RecAnswered(Err(StartRefused(AlreadyRecording))) => failed("a recording is already running")
			RecAnswered(Err(StartRefused(PermissionDenied))) => failed("the host refused the recording")
			RecAnswered(Err(StopRefused(e))) =>
				failed(
					match e {
						NotRecording => "no recording is running"
						PermissionDenied => "the host refused the stop"
						AlreadyRecording => "a recording is already running"
						BudgetExceeded => "the recording budget is spent"
						PathInvalid => "the path is invalid"
						PathEscapesOutputDir => "the path leaves ./captures"
						UnsupportedFormat => "the format is unsupported here"
						OutOfMemory => "the host ran out of memory"
						WriteFailed => "the file could not be written"
						EncodeFailed => "the encoder failed"
					},
				)
		}
	}

	# why the recorder refused or died, in the status row's words
	rec_failure_text : Capture.FailureReason -> Str
	rec_failure_text = |r|
		match r {
			PathInvalid => "the path is invalid"
			PathEscapesOutputDir => "the path leaves ./captures"
			AlreadyRecording => "a recording is already running"
			BudgetExceeded => "the recording budget is spent"
			UnsupportedFormat => "the format is unsupported here"
			OutOfMemory => "the host ran out of memory"
			WriteFailed => "the file could not be written"
			EncodeFailed => "the encoder failed"
		}

	# the view has settled when its arrival animation is over (settle_ticks),
	# no trace or ghost fetch is in flight, no reload is, and on the map view
	# the map has landed
	view_settled : { view : U8, view_anim : U64, tick : U64, trace_loading : Bool, ghost_loading : Bool, reloading : Bool, map_loading : Bool } -> Bool
	view_settled = |m| (m.view_anim == 0 or m.tick - m.view_anim >= settle_ticks(m.view)) and !m.trace_loading and !m.ghost_loading and !m.reloading and !(Map.is_map(m.view) and m.map_loading)

	# how long a view animates after it arrives: the career view's sweep
	# (Career.sweep_ticks), and the crossfade and the form board's draw-in, half
	# a second, for every other view. A capture waits this out, so it writes
	# the settled frame and never one mid-animation.
	settle_ticks : U8 -> U64
	settle_ticks = |v| if (v == 8) Career.sweep_ticks else Frame.ticks_per_second / 2
}

expect {
	file = |size, at| Seen({ size, at })
	Captures.shot_wrote(Absent, file(120, 5))
		and Captures.shot_wrote(file(120, 5), file(130, 9))
		and !Captures.shot_wrote(Absent, Absent)
		and !Captures.shot_wrote(file(120, 5), Absent)
		and !Captures.shot_wrote(file(120, 5), file(120, 5))
		and !Captures.shot_wrote(Absent, file(0, 5))
		and Captures.shot_error_text(NoFile) == "capture png failed: the host answered but wrote no file"
		and Captures.shot_error_text(Host(Busy)) == "capture png failed: the host is busy"
}

expect {
	c = { id: 7, refused: "range 45 not 30/60/90", path: "/h/captures/table.png", name: "table.png", since: 1 }
	ld = { id: 7, refused: "range 45 not 30/60/90", result: "" }
	Captures.capture_abandon(NoCapture) == Nothing
		and Captures.capture_abandon(ArmedShot(c)) == Mark({ id: 7, refused: "range 45 not 30/60/90; capture png failed: the window closed before the host answered", result: "" })
		and Captures.capture_abandon(AwaitingStop({ ..c, refused: "" })) == Mark({ id: 7, refused: "capture webm_stop failed: the window closed before the host answered", result: "" })
		and Captures.last_directive_after(ld, Mark({ id: 7, refused: "range 45 not 30/60/90", result: "/h/captures/table.png" })) == { id: 7, refused: "range 45 not 30/60/90", result: "/h/captures/table.png" }
		and Captures.last_directive_after(ld, Mark({ id: 8, refused: "", result: "/h/captures/table.png" })) == ld
		and Captures.last_directive_after(ld, Nothing) == ld
}
# the deferred mark, pinned: a PNG arms until the view has settled, then
# takes the shot; the answer for its id marks with the path, a failure or a
# shot that wrote no file joins the reason to what the directive's other
# fields refused, with no result; an answer for another id (the S key's)
# is not the directive's; every wait gives up at the timeout with no result
expect {
	c = { id: 3, refused: "", path: "/h/captures/power.png", name: "power.png", since: 100 }
	ev = { shot: NoShot, rec: Idle, settled: Bool.False, tick: 101 }
	armed = Captures.capture_step(ArmedShot(c), ev)
	taken = Captures.capture_step(ArmedShot(c), { ..ev, settled: Bool.True })
	ok = Captures.capture_step(AwaitingShot(c), { ..ev, shot: ShotDone(3, Ok({})) })
	bad = Captures.capture_step(AwaitingShot({ ..c, refused: "range 45 not 30/60/90" }), { ..ev, shot: ShotDone(3, Err(Host(Busy))) })
	other = Captures.capture_step(AwaitingShot(c), { ..ev, shot: ShotDone(4, Ok({})) })
	empty = Captures.capture_step(AwaitingShot(c), { ..ev, shot: ShotDone(3, Err(NoFile)) })
	late = Captures.capture_step(AwaitingShot(c), { ..ev, tick: 700 })
	armed == { next: ArmedShot(c), act: Nothing }
		and taken == { next: AwaitingShot({ ..c, since: 101 }), act: TakeShot({ id: 3, name: "power.png" }) }
		and ok == { next: NoCapture, act: Mark({ id: 3, refused: "", result: "/h/captures/power.png" }) }
		and bad == { next: NoCapture, act: Mark({ id: 3, refused: "range 45 not 30/60/90; capture png failed: the host is busy", result: "" }) }
		and empty == { next: NoCapture, act: Mark({ id: 3, refused: "capture png failed: the host answered but wrote no file", result: "" }) }
		and other == { next: AwaitingShot(c), act: Nothing }
		and late == { next: NoCapture, act: Mark({ id: 3, refused: "capture png failed: no answer from the host within 10 seconds", result: "" }) }
}

# an armed PNG outlasts the host's ten seconds while its view loads, and
# gives up at the settle limit naming the load, not the host
expect {
	c = { id: 7, refused: "", path: "/h/captures/map.png", name: "map.png", since: 100 }
	ev = { shot: NoShot, rec: Idle, settled: Bool.False, tick: 100 + Captures.capture_timeout_ticks + 1 }
	Captures.capture_step(ArmedShot(c), ev) == { next: ArmedShot(c), act: Nothing }
		and Captures.capture_step(ArmedShot(c), { ..ev, tick: 100 + Captures.settle_timeout_ticks }) == { next: NoCapture, act: Mark({ id: 7, refused: "capture png failed: the view was still loading after 180 seconds", result: "" }) }
		and Captures.settle_timeout_ticks == 180 * Frame.ticks_per_second
}
# a start marks on Active with no result, its file not yet written, and a
# Failed read at the tick the wait began (the frame after the start, which
# is when the step first runs) marks the host's reason; a stop marks its
# file on a Finished that wrote bytes, the reason on one that wrote none
# or on Failed, and waits on Active
expect {
	c = { id: 5, refused: "", path: "/h/captures/power.webm", name: "power.webm", since: 100 }
	ev = { shot: NoShot, rec: Idle, settled: Bool.True, tick: 101 }
	fr = { frames: 0, dropped: 0 }
	started = Captures.capture_step(AwaitingStart(c), { ..ev, rec: Active(fr) })
	refused = Captures.capture_step(AwaitingStart(c), { ..ev, tick: 100, rec: Failed({ frames: 0, reason: AlreadyRecording }) })
	stopped = Captures.capture_step(AwaitingStop(c), { ..ev, rec: Finished({ frames: 9, bytes: 1 }) })
	unwritten = Captures.capture_step(AwaitingStop(c), { ..ev, rec: Finished({ frames: 9, bytes: 0 }) })
	died = Captures.capture_step(AwaitingStop(c), { ..ev, rec: Failed({ frames: 9, reason: EncodeFailed }) })
	waiting = Captures.capture_step(AwaitingStop(c), { ..ev, rec: Active(fr) })
	gone = Captures.capture_step(AwaitingStart(c), { ..ev, tick: 700 })
	started == { next: NoCapture, act: Mark({ id: 5, refused: "", result: "" }) }
		and refused == { next: NoCapture, act: Mark({ id: 5, refused: "capture webm_start failed: a recording is already running", result: "" }) }
		and stopped == { next: NoCapture, act: Mark({ id: 5, refused: "", result: "/h/captures/power.webm" }) }
		and unwritten == { next: NoCapture, act: Mark({ id: 5, refused: "capture webm_stop failed: the recording wrote no file", result: "" }) }
		and died == { next: NoCapture, act: Mark({ id: 5, refused: "capture webm_stop failed: the encoder failed", result: "" }) }
		and waiting == { next: AwaitingStop(c), act: Nothing }
		and gone == { next: NoCapture, act: Mark({ id: 5, refused: "capture webm_start failed: no answer from the host within 10 seconds", result: "" }) }
		and Captures.capture_is_pending(AwaitingStop(c)) and !Captures.capture_is_pending(NoCapture)
		and Captures.capture_path("", "power.png") == "captures/power.png" and Captures.capture_path("/h", "power.png") == "/h/captures/power.png"
		and Captures.view_settled({ view: 0, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and !Captures.view_settled({ view: 0, view_anim: 100, tick: 129, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and Captures.view_settled({ view: 0, view_anim: 100, tick: 130, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and !Captures.view_settled({ view: 0, view_anim: 100, tick: 130, trace_loading: Bool.True, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and !Captures.view_settled({ view: 0, view_anim: 100, tick: 130, trace_loading: Bool.False, ghost_loading: Bool.True, reloading: Bool.False, map_loading: Bool.False })
		and !Captures.view_settled({ view: 0, view_anim: 0, tick: 130, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.True, map_loading: Bool.False })
		and !Captures.view_settled({ view: 8, view_anim: 100, tick: 130, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and !Captures.view_settled({ view: 8, view_anim: 100, tick: 100 + Career.sweep_ticks - 1, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
		and Captures.view_settled({ view: 8, view_anim: 100, tick: 100 + Career.sweep_ticks, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: Bool.False })
}

# a recording is named for its view in the format its system records, and
# has no name until the system is known
expect Captures.recording_name("power", "gif") == Ok("power.gif") and Captures.recording_name("power", "webm") == Ok("power.webm") and Captures.recording_name("power", "") == Err(SystemUnknown)

# the S key's answer names the file saved or why none was, the V key's
# names why a recording did not start or stop, and a start or stop the host
# took leaves the badge to speak
expect
	Captures.key_note(ShotAnswer("power.png", Ok({}))) == Ok({ text: "screenshot saved to captures/power.png", bad: Bool.False })
		and Captures.key_note(ShotAnswer("power.png", Err(Host(WriteFailed)))) == Ok({ text: "screenshot failed: the file could not be written", bad: Bool.True })
		and Captures.key_note(ShotAnswer("power.png", Err(NoFile))) == Ok({ text: "screenshot failed: the host answered but wrote no file", bad: Bool.True })
		and Captures.key_note(RecWaits) == Ok({ text: "recording waits for the window to finish loading", bad: Bool.True })
		and Captures.key_note(RecAnswered(Ok({}))) == Err(Quiet)
		and Captures.key_note(RecAnswered(Err(StartRefused(AlreadyRecording)))) == Ok({ text: "recording failed: a recording is already running", bad: Bool.True })
		and Captures.key_note(RecAnswered(Err(StopRefused(EncodeFailed)))) == Ok({ text: "recording failed: the encoder failed", bad: Bool.True })
		and Captures.key_note(RecAnswered(Err(BadRecording))) == Ok({ text: "recording failed: the recording's name or settings were refused", bad: Bool.True })

# a key's note stays on screen six seconds of the window's clock
expect Chrome.note_ticks == 6 * Frame.ticks_per_second
