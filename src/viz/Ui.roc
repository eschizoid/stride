import core.Bus
import core.Series
import rr.Capture
import rr.Draw
import rr.Shader
import rr.Text
import rr.Texture
import map.Geo
import map.Tiles
import Db
import Glyphs
import Motion
import Agent
import Sync
import Pane
import Term
import TermKeys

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
	Asked : { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str }
	# a left press that began on the map: where the cursor was last, where
	# the press began, and whether the cursor has since strayed past the
	# distance a click allows, which makes the press a drag
	MapPress : [Idle, Held({ x : F32, y : F32, ox : F32, oy : F32, far : Bool })]
	# the map's card: closed, or up for the session whose route was clicked,
	# anchored at the clicked point in map metres. Opening waits on that
	# session's picker row, read for a session the trace picker does not
	# hold; NoTrace says its stream holds nothing the trace can plot.
	MapCard : [Closed, Open({ id : I64, at : Geo.Pt, state : [Ready, Opening, NoTrace] })]
	# a copy the window prepared at load beside the string and size it was
	# prepared from, for text no view can derive again from the model
	Txt : { p : Text.Prepared, s : Str, size : F32 }

	Model : {
		title : Text.Prepared,
		subs : List({ p : Text.Prepared, r : U64, chip : Text.Prepared }),
		leg_fit : Text.Prepared,
		leg_fat : Text.Prepared,
		leg_form : Text.Prepared,
		ev_label : Txt,
		ev_found : Bool,
		ev_idx : U64,
		ev_warn : Txt,
		ev_warn_found : Bool,
		stale : Text.Prepared,
		stale_found : Bool,
		view : U8,
		curve : List(Db.CurvePt),
		# the same rungs over the window immediately BEFORE the visible one -
		# what each power-view row's change is measured from
		curve_prev : List(Db.CurvePt),
		curve_title : Text.Prepared,
		curve_hint : Text.Prepared,
		table_hint : Text.Prepared,
		table_title : Text.Prepared,
		table_head : List(Text.Prepared),
		kpis : List({ v : Text.Prepared, cap : Text.Prepared, sel : U8 }),
		ev_tile_name : List(Txt),
		ev_tile_proj : List(Txt),
		# the engine's projected series past the plot's last day through the
		# written plan's last session (Board.plan_span), empty when nothing
		# is planned ahead, and the board's key for each range, naming the
		# days that range draws
		proj : List(Db.ProjDay),
		proj_keys : List({ r : U64, t : Txt }),
		# the forecast check's line under the key, none or one
		proj_check : List(Txt),
		ev_tile_sub : Txt,
		zero_note : Text.Prepared,
		ridden_found : Bool,
		ridden_note : Txt,
		curve_empty : Text.Prepared,
		trace : List(F32),
		segs : List(Db.Seg),
		trace_dur : F32,
		trace_ids : List({ id : I64, day : Str, name : Str, sport : Str, chan : Str }),
		trace_sel : U64,
		# the identity of the trace fetch that may still land: bumped on every
		# switch, stamped onto the fetch it spawns, and a reply applies only if
		# it carries the current value. A picker index is not an identity - it
		# is reused across switches and reassigned by a picker re-read - so a
		# reply is matched to its request, never to a position.
		trace_gen : U64,
		# raised when a re-read picker no longer holds the SHOWN session, so
		# the next frame fetches the selection it fell to instead of leaving
		# the vanished session's samples under a neighbour's name; the frame
		# that spawns the fetch lowers it
		trace_refetch : Bool,
		# true exactly while a fetch for the CURRENT trace_gen is outstanding: a
		# switch to a session not in the boot cache fetches its samples off the
		# main loop and blanks the plot until they land, and this is what lets
		# the blank read as "loading" rather than as the "no samples" message,
		# which is only true of a session whose stream really is empty. Raised
		# when that fetch spawns; lowered by its reply, or by a later switch
		# that answers from the cache and so has nothing outstanding.
		trace_loading : Bool,
		# a ghost fetch spawned for the current generation has not answered yet
		ghost_loading : Bool,
		trace_day : Str,
		# what the y axis is counting for the SELECTED session, which follows
		# the stream it actually carries rather than its sport alone: watts
		# where a power meter recorded them, pace on a pace family carrying
		# distance and time, heart rate otherwise. Strength work never has
		# watts, and neither does a road ride without a meter.
		trace_unit : Str,
		# the athlete's unit preference, read once at load; every surface
		# converts at the last moment through core.Units, never in SQL
		units : [Metric, Imperial],
		# the SELECTED session's distance splits, present only for the pace
		# channel - the same core.Series rows the CLI prints, segmented at
		# the athlete's split length
		trace_splits : List(Series.Split),
		# the selected swim's laps and pool when its laps mark a rest, shown
		# in the splits' place
		trace_laps : Db.LapPanel,
		# the selected strength session's stored sets, empty for any other
		trace_sets : Db.StrengthLog,
		# the selected session's heart rate beside its power or pace, drawn
		# on the trace's own time base; empty when heart rate is the trace
		# itself or the stream carries none
		trace_hr : List(F32),
		# the selected session's W' balance in kJ at each sample of its
		# power trace, with its W'; empty with the engine's reason when it
		# has none, and with no reason when the trace is not power
		# (DbTrace.load_wbal!)
		trace_wbal : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str },
		# the trace's layers as the athlete left them, kept in config across
		# launches (core Bus.layers_key)
		layers : Bus.Layers,
		# the picker's sport filter; "" offers every sport. [ and ] step to
		# the next session this filter admits, so the selection index still
		# addresses the full menu and every cache lookup stays valid
		trace_sport : Str,
		ghost : List(F32),
		ghost_dur : F32,
		ghost_sel : I64,
		# the ghost fetch's identity, as trace_gen is the trace's: bumped on
		# every ghost change including a dismissal, so a slow load can neither
		# resurrect a cleared ghost nor overwrite a newer pick
		ghost_gen : U64,
		ghost_day : Str,
		# the trace camera: zoom >= 1 windows [pan, pan + 1/zoom] of the session
		trace_zoom : F32,
		# the first row drawn in the lifts list and in the lifts view's session
		# card (Scroll)
		lifts_off : U64,
		last_off : U64,
		# the first row drawn under the power view's bests card's heading, when
		# its rows outrun the card at its smallest (Scroll)
		bests_off : U64,
		# the plan ladder's offset in pixels (Scroll.px_step): its rows wrap to
		# different heights, so it moves by pixels where the lifts list moves by
		# rows
		week_off : F32,
		trace_pan : F32,
		# the sessions whose samples are in memory, by picker index: the load
		# caches the newest and a picker re-read empties it; a switch or ghost
		# to a cached index answers without a fetch
		trace_cache : List({ tr : List(F32), hr : List(F32), sg : List(Db.Seg), du : F32, un : Str, sp : List(Series.Split), lp : Db.LapPanel, st : Db.StrengthLog, wb : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str } }),
		curve_days : I64,
		# the curve the power view draws, a Bus curve key: a family head for
		# that family's power, or pace:<sport_type> for that sport's speed
		curve_family : Str,
		# The curve key and window the power view's data was read for: the
		# curve, the window before, the records, the engine's fit and the
		# title belong to this key. curve_family and curve_days are the curve
		# asked for, which a chip, a key or a directive moves at once while
		# its data loads; the view draws its pills, title, units, colour,
		# threshold and data from this key alone, so one frame never shows two
		# curves at once.
		curve_shown : { fam : Str, days : I64 },
		# the curves the athlete has data for: the power families and the pace
		# keys the chips offer
		curve_keys : Db.CurveKeys,
		# the power families whose only watts are Strava's estimate
		est_power : List(Str),
		# the sessions of the pace curve's sport that hold a recording and no
		# best on its ladder (Db.load_unbested!), 0 for any other curve
		curve_unbested : I64,
		# what the power tab's top line reads: the window's fit, a marked test
		# in force, and the engine's newest threshold for the curve
		curve_info : Db.CurveInfo,
		data : List(Db.Point),
		days : List(Str),
		day_notes : List({ day : Str, note : Str }),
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
		last_focus : { view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, detail_day : Str, sport : Str, family : Str, curve_family : Str, curve_short : I64, map_id : I64, weather : Str, sync_state : Str, sync_new : I64, layers : Str, pane : Str, week : Str, setting : Str, text_size : I64 },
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
		# the data face (JetBrains Mono) every fresh view text draws in, and the
		# prose face (Quicksand) the prepared titles, legends and hints use
		font : Text.Font,
		prose : Text.Font,
		# the pages of each face that draw the characters past ASCII the
		# window loads (Glyphs), the data face's and the prose face's own;
		# none when a face could not be read
		pages : { data : List(Glyphs.Loaded), prose : List(Glyphs.Loaded) },
		hint : Text.Prepared,
		empty : Text.Prepared,
		range : U64,
		mouse_x : F32,
		mouse_y : F32,
		win : { w : F32, h : F32 },
		ui_percent : I64,
		ui_scale : F32,
		detail_day : Str,
		detail : List(Db.DayLine),
		plan : List(Db.PlanRow),
		week_tss : Db.WeekLoad,
		plan_week : { done : I64, total : I64 },
		# the stored forecast beside the plan (Db.load_forecast!)
		plan_wx : Db.Forecast,
		bus_note : Db.BusNote,
		plan_title : Text.Prepared,
		plan_hint : Text.Prepared,
		nav : List({ p : Text.Prepared, v : U8 }),
		heat : List(Db.HeatDay),
		strength : Db.StrengthView,
		heat_events : List(Str),
		heat_title : Text.Prepared,
		heat_hint : Text.Prepared,
		zone_weeks : List(Db.ZoneWeek),
		hr_zones : Db.HrZones,
		zone_basis : Db.ZoneBasis,
		career_spines : List(Db.CareerSpine),
		# months a marked test sets a family's spine from (Db.load_test_months!)
		career_tests : List({ fam : Str, month : Str, kind : Str, signal : Str }),
		# the engine's reason each page's sport has no threshold and what sets
		# one, "" for a page with a threshold (Db.load_career_why!)
		career_why : List({ fam : Str, why : Str }),
		# `stride doctor --json` as the health tab reads it (Db.load_health!),
		# the first block each of its two lists draws (Scroll), whether a load
		# has landed since doctor last ran, and the newest run, whose answer
		# alone lands
		health : Db.HealthRead,
		health_off : { thr : U64, easy : U64 },
		health_due : Bool,
		health_gen : U64,
		career_sports : List(Db.CareerSport),
		# per-family monthly load and session count, so the career view can show
		# what the SELECTED family did in each month rather than only the pooled
		# ground bar. Every family is loaded once, so cycling the spine with F
		# needs no round trip.
		career_fam_months : List(Db.FamMonth),
		# the sessions whose load the engine approximated, from the athlete's
		# median for their sport or from heart rate scaled by their ratings
		# (Db.load_filled!), which a view drawing load or fitness counts in a
		# note beside it
		filled : List(Db.Filled),
		# where the engine seeded fitness and fatigue (Db.load_seed!), which
		# the form board labels while the seed still moves its numbers
		seed : Db.Seed,
		# each family's fitness on the series' today and the last day it
		# carried load (Db.load_family_today!), which the form board names
		# for the families its range holds
		fam_fit : List(Db.FamFit),
		# which family's arc the career view is drawing; F cycles it
		spine_idx : U64,
		zones_title : Text.Prepared,
		zones_hint : Text.Prepared,
		ramp_weeks : List(Db.RampWeek),
		ramp_title : Text.Prepared,
		ramp_hint : Text.Prepared,
		# the week picked in the weeks tab, shared by its zones and load modes;
		# empty when none is picked
		week_cursor : Str,
		prs : List(Db.PrRung),
		rec_status : Capture.Status,
		# a capture a directive asked for whose mark waits on the host: a PNG
		# armed until the view has settled and then until the screenshot task
		# answers, a start until the recorder reports it running, a stop until
		# the recording reads Finished or Failed. `since` is the tick the wait
		# began; `path` is absolute, the file the status row will name
		pending_capture : PendingCapture,
		# the file the running (or last) recording writes, absolute
		rec_path : Str,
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
		mouse_in : Bool,
		# the day cursor the form board and the data table share: `cursor`
		# counts days back from the latest measured day (-1 off), and
		# `cursor_ahead` the board's projected days past it the cursor has
		# walked on into (0 on a measured day)
		cursor : I64,
		cursor_ahead : U64,
		# the map view: every route
		map : Db.MapData,
		# Unloaded until a load task is spawned, Loading while it runs, and
		# Loaded once its map has landed; a finished reload (R) sets a loaded
		# map back to Unloaded and marks a loading one stale (map_on_reload)
		map_load : [Unloaded, Loading, Loaded],
		# the identity of the newest map load, stamped on the task it spawns
		map_gen : U64,
		# R was pressed while the map was being read, so it is read once more
		# when that read lands
		map_stale : Bool,
		# the camera the athlete moved the map to; until map_moved says they
		# have, the view opens where Geo.opening puts it
		map_cam : Geo.Cam,
		map_moved : Bool,
		# the left button held on a press that began on the map (Map.press_step)
		map_drag : MapPress,
		# the card a click on a route opened (Map.act)
		map_card : MapCard,
		# the map's offscreen picture, sized to the framebuffer's pixels and
		# allocated the first time the view shows, with the shader its names
		# are blended in through (Map.text_frag), NoText when the GPU refused
		# it. Refused remembers the size the GPU refused at, so a resize earns
		# one fresh attempt; without a picture the view draws every line
		# straight to the frame
		map_rt : [NoTarget, Refused({ w : F32, h : F32 }), Target({ rt : Draw.RenderTexture, w : F32, h : F32, text : [NoText, Text(Shader({ gain : F32 }))] })],
		# whether this frame's render repaints the picture, and the camera the
		# picture holds once it has
		map_paint : Bool,
		map_painted : Geo.Cam,
		# the mode the picture was painted for, since each mode paints its own
		map_painted_view : U8,
		# the heat mode's texture of summed passes and the shader that
		# tone-maps it, built the first time heat shows and sized to the
		# window's pixels; Unavailable remembers the size the GPU refused at,
		# and heat mode then draws the routes as routes mode does
		map_heat : [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })],
		# playback's clock in seconds of play, which runs only while the play
		# mode shows and is not paused, and starts over each time it opens
		map_play : { secs : F32, paused : Bool },
		# whether the landed map's routes carry their speed bands yet, the
		# tick of the frame that worked them out (Db.with_bands), and the
		# route seconds the longest route lasts (Map.longest): Unbuilt until
		# playback first shows a landed map, and again whenever a map lands
		map_speed : [Unbuilt, Built({ tick : U64, longest : F32 })],
		# the markers paused playback draws, placed once while the clock
		# stands still (Motion.step_marks)
		map_marks : Motion.Marks,
		# the street map's tiles the window holds, and the state of the
		# TileJSON their addresses are read from (Tiles)
		map_tiles : List(Tiles.Slot),
		map_source : Tiles.Source,
		# the camera and tick the tiles were last planned at, and whether
		# something has changed them since (a tile landed, the source was read,
		# the map was read); UpdateMap.plan_now says when a frame plans again
		map_planned : { cam : Geo.Cam, tick : U64 },
		map_plan_due : Bool,
		# why the last tile the window fetched could not be kept in the
		# cache, "" once one has been
		map_cache_err : Str,
		# the coach panel's flag, config coach_panel as the last load read
		# it (core Bus.coach_key): off, the window draws as it would without
		# the panel and never starts its terminal
		coach_on : Bool,
		# the coach's terminal (Term.Link), started the first time its view
		# shows with the flag on, and carried across reloads
		coach : Term.Link,
		# what the coach's terminal runs, as its chip names it (Agent.name),
		# "" until a start has answered
		coach_who : Str,
		# how the coach's last start began (Agent.Began), Ran until a start
		# has answered
		coach_began : Agent.Began,
		# whether Control+Tab reaches the window (Platform.focus_chord), as
		# the coach's start found its system; until a start has answered the
		# hint lines name the click, the way between the coach and the views
		# on every system
		ctrl_tab : Bool,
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
		# the coach's keyboard on its way to the terminal (TermKeys): the key
		# held for repeat, the bytes typed and not yet taken, the size the panel
		# asks of the terminal and since when (Term.Want), where paste reads
		# from (the launcher's paste file is a test's seam), and why the last
		# input was lost, "" once input lands
		typing : Typing,
		# how far a stacked title row moves the views down (Chrome.stacked),
		# 0 on a window wide enough for one title row
		shift : F32,
		# the settings view (view 15): the stored config it shows, read at
		# every load (Db.load_settings!), and what the athlete is doing on it,
		# carried across reloads (SetUi)
		settings : Db.SettingsRead,
		set_ui : SetUi,
	}

	# The settings view's own state: the selected setting by its key ("" for
	# none; "strava" is the connection's row), a field being typed into, the
	# outcome of the last write of each key that has one, and the first
	# block each of its lists draws (Scroll).
	SetUi : { sel : Str, edit : [Idle, Typing({ key : Str, text : Str })], outcomes : List(SetOutcome), off : U64, off2 : U64 }

	# A write of one key from the window: the value tried, and what became
	# of it: on its way, stored (the value it had before, the value stored,
	# and the tick it landed at), or refused with the engine's message.
	SetOutcome : { key : Str, tried : Str, state : [Saving, Saved({ was : Str, now : Str, at : U64 }), Refused(Str)] }

	no_set_ui : SetUi
	no_set_ui = { sel: "", edit: Idle, outcomes: [], off: 0, off2: 0 }

	Typing : { held : TermKeys.Held, out : TermKeys.Out, want : Term.Want, paste_from : PasteFrom, err : Str }

	# where paste reads: the clipboard, the text of the file the launcher
	# named, or that file's name when it could not be read
	PasteFrom : [Clipboard, Fixed(Str), Unreadable(Str)]

	# nothing held, nothing on its way, no size asked for yet, paste from the
	# clipboard and nothing lost
	no_typing : Typing
	no_typing = { held: Nothing, out: TermKeys.idle_out, want: { size: { cols: 0, rows: 0 }, at: 0 }, paste_from: Clipboard, err: "" }
}
