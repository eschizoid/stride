import rr.Capture
import rr.Draw
import rr.Shader
import rr.Text
import rr.Texture
import Db
import Notch
import StateBoard
import StateCareer
import StateCoach
import StateCurve
import StateHealth
import StateLifts
import StateMap
import StatePlan
import StateWeeks
import StateSettings
import StateTrace
import Sync
import Pane

Ui :: [].{
	# one month as the career view draws it: screen position, and whether the
	# month was measured at all - an unmeasured one breaks the curve
	SpinePt : { x : F32, y : F32, ok : Bool }
	# one capture a directive asked for, while its mark waits on the host:
	# the row to mark, what the directive's other fields refused, the absolute
	# file the status will name, the name the host writes under ./captures,
	# and the tick the wait began
	CaptureWait : { id : I64, refused : Str, path : Str, name : Str, since : U64 }
	PendingCapture : [NoCapture, ArmedShot(CaptureWait), AwaitingShot(CaptureWait), AwaitingStart(CaptureWait), AwaitingStop(CaptureWait)]
	# a directive as the frame reads it: whether one arrived this frame, and
	# each field it names
	Asked : { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str, place : I64, map_id : I64, lift : Str, mistake : Str, form : Str, muscle : Str, exercise : Str }
	# a copy the window prepared at load beside the string and size it was
	# prepared from (StateBoard.Txt)
	Txt : StateBoard.Txt

	Model : {
		title : Text.Prepared,
		subs : List({ p : Text.Prepared, r : U64, chip : Text.Prepared }),
		# the form board (StateBoard)
		board : StateBoard.State,
		view : U8,
		# the power view (StateCurve)
		curve : StateCurve.State,
		# the plan tab (StatePlan)
		plan : StatePlan.State,
		# the trace view (StateTrace)
		trace : StateTrace.State,
		# the athlete's unit preference, read once at load; every surface
		# converts at the last moment through core.Units, never in SQL
		units : [Metric, Imperial],
		# the lifts view (StateLifts)
		lifts : StateLifts.State,
		data : List(Db.Point),
		days : List(Str),
		day_notes : List({ day : Str, note : Str }),
		# each day's sessions and those with no load yet (Db.DaySessions),
		# from the read day_notes comes from
		day_counts : List(Db.DaySessions),
		# the athlete's own directory, as the launcher declared it; "" when
		# the window was started without one and has no database to read
		stride_dir : Str,
		# the window's working directory as `pwd -P` reports it at load, the
		# root a capture's status row names its file under; the launch
		# directory before that load or when `sh` fails, and "" when the
		# launcher passed none, which leaves a capture's path relative
		cwd : Str,
		tick : U64,
		# the tick of the last activity, the athlete's input or a directive from
		# the coach: the window keeps its full frame rate for a moment after it
		last_active : U64,
		view_anim : U64,
		last_focus : { view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, detail_day : Str, sport : Str, family : Str, curve_family : Str, curve_short : I64, map_id : I64, weather : Str, sync_state : Str, sync_new : I64, layers : Str, pane : Str, week : Str, setting : Str, text_size : I64, place : Str, places : Str, lift : Str, demo : Str, demo_mistake : Str, demo_form : Str, demo_muscle : Str, demo_why : Str },
		# a bus poll is out: the next waits for its answer, so a database
		# held past the busy wait parks one poll rather than one per period
		bus_out : Bool,
		# the wall clock in milliseconds since the epoch at the last frame,
		# which the bus poll is timed by: the coach writes on the wall clock,
		# and simulation time leaves it wherever frames are not paced
		bus_clock : U64,
		# quitting is raised by the ESC frame, which spawns the focus-row clear;
		# the frame that sees the clear land - or sees quit_tick fall half a
		# second behind, so a stuck database can never trap the athlete in a
		# window - is the one that exits
		quitting : Bool,
		quit_tick : U64,
		focus_cleared : Bool,
		# the row of a capture ESC closed whose mark has not landed yet; -1 when none
		quit_mark_pending : I64,
		status : Txt,
		has_error : Bool,
		# True from launch until the first background load lands: the window
		# opens instantly and renders the splash instead of empty views
		booting : Bool,
		# True while a range-chip (or R) reload is in flight: the power view
		# shows a "loading" note so a chip click that takes a second to fetch
		# reads as working rather than dead. Cleared on EITHER terminal
		# outcome - a fresh model landing or the reload failing - so a failed
		# fetch never strands the note on screen.
		reloading : Bool,
		# the window's own run of `stride sync` (Sync.State), carried across
		# reloads; the last sync on record in seconds since 1970, -1 for none,
		# read at load and again when a run lands; and the wall clock in
		# seconds, read every frame, which the chip's age is counted against,
		# held at the last sync on record while the window runs still
		sync : Sync.State,
		last_sync : I64,
		now_secs : I64,
		# whether the window runs still: started with STRIDE_VIZ_STILL=1, as
		# the capture tools start it, it takes nothing a capture draws from
		# the moment (Still.still_frame and Still.still_settled), so two runs over
		# the same data capture the same bytes. Off, as an athlete runs it, it
		# changes nothing.
		still : Bool,
		# the last focus write: Clear while it landed, Failed with its words,
		# when the failure began and whether its record reached the bus
		# (Sync.FocusErr); carried across reloads, and the header chip says it
		focus_err : Sync.FocusErr,
		# the tick a Ctrl +/- or Ctrl 0 press last changed the UI scale at, 0
		# before any; the chip names the scale for a few seconds after it
		scale_at : U64,
		# the brand mark as img/splash-mark.png, loaded for the splash only;
		# NoLogo leaves the splash its words alone
		logo : [NoLogo, Logo(Texture.Texture)],
		# every icon the window draws, each a Lucide icon rendered to a white
		# PNG under img/ by its file (weather/sun.png, icons/zap.png) and
		# tinted as it draws, loaded at boot and carried across reloads; an
		# icon that did not load leaves its place empty and its words alone
		icons : List({ name : Str, tex : Texture.Texture }),
		# the data face (JetBrains Mono) and the prose face (Quicksand) at 24
		# px that every fresh text draws in, each baked at boot with the
		# characters past ASCII the window draws (Glyphs.baked) and carried
		# across reloads
		font : Text.Font,
		prose : Text.Font,
		range : U64,
		mouse_x : F32,
		mouse_y : F32,
		win : { w : F32, h : F32 },
		ui_percent : I64,
		ui_scale : F32,
		bus_note : Db.BusNote,
		nav : List({ p : Text.Prepared, v : U8 }),
		heat : List(Db.HeatDay),
		# the weeks tab (StateWeeks)
		weeks : StateWeeks.State,
		# the career view (StateCareer)
		career : StateCareer.State,
		# the health tab (StateHealth)
		health : StateHealth.State,
		career_sports : List(Db.CareerSport),
		# how much of each session was work (Db.load_works!), which the
		# session trace shows for the session on screen and the career view
		# draws for each sport and place
		works : List(Db.Work),
		# the sessions whose load the engine approximated, from the athlete's
		# median for their sport or from heart rate scaled by their ratings
		# (Db.load_filled!), which a view drawing load or fitness counts in a
		# note beside it
		filled : List(Db.Filled),
		# the days a session the engine could not score fell on, with no load
		# (Db.unloaded_days of day_counts), which the form board marks so the
		# day never reads as a rest day
		unloaded : List(Str),
		# where the engine seeded fitness and fatigue (Db.load_seed!), which
		# the form board labels while the seed still moves its numbers
		seed : Db.Seed,
		rec_status : Capture.Status,
		# a capture a directive asked for whose mark waits on the host: a PNG
		# armed until the view has settled and then until the screenshot task
		# answers, a start until the recorder reports it running, a stop until
		# the recording reads Finished or Failed. `since` is the tick the wait
		# began; `path` is absolute, the file the status row will name
		pending_capture : PendingCapture,
		# the file the running (or last) recording writes, absolute
		rec_path : Str,
		# whether the running recording was started by the athlete's V, which
		# a steer to another view waits out; one a directive started, as a
		# recorded tour, holds none of the directives after it
		rec_by_key : Bool,
		# the extension of the format a recording is written in on the
		# window's system (Platform.recording_ext), "" until the load has
		# asked the system
		rec_ext : Str,
		# what the S or V key's last answer said, where the recording badge
		# sits, and the tick it landed at; "" before any
		key_note : { text : Str, bad : Bool, at : U64 },
		# the last directive this window applied, what it refused and the file
		# it produced - a re-delivered id re-reports this outcome instead of
		# re-applying
		last_directive : { id : I64, refused : Str, result : Str },
		# the post-process pipeline: Unbuilt until update! allocates it, sized
		# to the window. Unavailable remembers the size the GPU refused at, so
		# a resize earns one fresh attempt; while it is unavailable the window
		# draws without the glow
		glow : [Unbuilt, Unavailable({ gw : F32, gh : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ res_x : F32, res_y : F32 }), gw : F32, gh : F32 })],
		glow_on : Bool,
		# whether the pointer has moved, pressed or scrolled since launch:
		# until it has, the window reads it as off the window (pointer_at)
		pointer_seen : Bool,
		# the fraction of a wheel notch waiting on the list it was scrolled
		# over (Notch.rows)
		list_wheel : Notch.Rest,
		mouse_in : Bool,
		# the day cursor the form board and the data table share: `cursor`
		# counts days back from the latest measured day (-1 off), and
		# `cursor_ahead` the board's projected days past it the cursor has
		# walked on into (0 on a measured day)
		cursor : I64,
		cursor_ahead : U64,
		# the map view (StateMap)
		map : StateMap.State,
		# the coach panel (StateCoach)
		coach : StateCoach.State,
		# the coach panel beside the views (Pane): open or closed, the side
		# with the keyboard, the split and the divider's drag
		pane : Pane.State,
		# the panel's state on its way to the window's own table: a save in
		# flight, a change made while it was (saved once it answers, so the
		# last change is the one kept), and why the last save failed, "" once
		# one lands
		pane_save : { busy : Bool, again : Bool, err : Str },
		# the window's capabilities on their way to the bus (Db.publish_caps!,
		# Sync.Publish)
		publish : Sync.Publish,
		# the whole window in logical units; win is the views' share of it,
		# all of it while the panel is closed
		full : { w : F32, h : F32 },
		# how far a stacked title row moves the views down (Chrome.stacked),
		# 0 on a window wide enough for one title row
		shift : F32,
		# the settings view (StateSettings)
		settings : StateSettings.State,
	}
}
