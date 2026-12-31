import core.Bus
import Chrome
import Days
import Db
import Frame
import Map
import UpdateTrace
import Weeks

Directive :: [].{

	# a capture's refusal, the judgements joined: the vocabulary first, then the
	# recorder's state - a start while one runs and a stop while none does are
	# refused by name, since the host would ignore them and the status would
	# claim a file - then a capture still waiting on the host, whose row a
	# newer capture would otherwise close without its file
	capture_refusal_for : Str, Bool, Bool -> Str
	capture_refusal_for = |kind, rec_active, cap_pending|
		Str.join_with(
			List.keep_if(
				[
					Bus.capture_refusal(kind),
					(if (kind == "webm_start" and rec_active) ("capture webm_start: a recording is already running") else ""),
					(if (kind == "webm_stop" and !rec_active) ("capture webm_stop: no recording is running") else ""),
					(if (kind != "" and cap_pending and Bus.capture_refusal(kind) == "") ("capture ${kind}: an earlier capture is still pending") else ""),
				],
				|s8| s8 != "",
			),
			"; ",
		)

	# Every refusable field of a directive, named. A pure function rather than an
	# inline block: on the pinned compiler, a large conditional binding captured
	# by a task closure compiles to its empty default, and a call compiles
	# correctly.
	refusals_for : { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str, place : I64, map_id : I64, lift : Str, mistake : Str, form : Str, muscle : Str, exercise : Str }, Str, U64, U64, List(UpdateTrace.TraceId), Bool, Bool -> Str
	refusals_for = |dv, cwhy, wsel, cur_sel, ids, rec_active, cap_pending| {
		segs = List.keep_if(
			[
				(if (dv.view < -1 or (dv.view >= 0 and !(List.any(caps_views, |cv| cv.id == dv.view)))) ("view ${I64.to_str(dv.view)} unknown") else ""),
				(if (dv.range != -1 and dv.range != 30 and dv.range != 60 and dv.range != 90) ("range ${I64.to_str(dv.range)} not 30/60/90") else ""),
				(if (dv.cursor_day != "" and cwhy != "") ("cursor_day ${dv.cursor_day} not in the series: ${cwhy}") else ""),
				# a day beside an id is not judged: the resolver reads the id and never
				# the day, so the refusal names only what was consulted
				(
					if (
						dv.trace_day != "" and dv.trace_id < 0 and wsel == cur_sel and (
							match List.get(ids, wsel) {
								Ok(te9) => te9.day != dv.trace_day
								Err(_) => Bool.True
							}
						)
					) ("trace_day ${dv.trace_day} not in the picker") else ""
				),
				# an id resolves by identity, so "not in the picker" is exact: no
				# session with that id, rather than no session on that day
				(
					if (
						dv.trace_id >= 0 and wsel == cur_sel and (
							match List.get(ids, wsel) {
								Ok(te8) => te8.id != dv.trace_id
								Err(_) => Bool.True
							}
						)
					) ("trace_id ${I64.to_str(dv.trace_id)} not in the picker") else ""
				),
				(if (dv.ghost_day != "" and dv.ghost_day != "none" and dv.ghost_id < 0 and !(List.any(ids, |ge9| ge9.day == dv.ghost_day))) ("ghost_day ${dv.ghost_day} not in the picker") else ""),
				# the session on screen cannot be its own ghost: the kind test below
				# stays quiet on it (a session trivially matches itself), and the
				# dismissal in ghost_for_sel is silent, so without this segment the
				# directive would report applied while drawing nothing
				(if (dv.ghost_day != "" and dv.ghost_day != "none" and dv.ghost_id < 0 and dv.ghost_day == UpdateTrace.entry_at(ids, wsel).day) ("ghost_day ${dv.ghost_day} is the session on screen") else ""),
				# in the picker but the wrong KIND of session: naming what differs -
				# the sport, or failing that the unit - is what makes this actionable,
				# since "refused" alone reads as a missing day
				(
					if dv.ghost_day != "" and dv.ghost_day != "none" and dv.ghost_id < 0 and List.any(ids, |ge8| ge8.day == dv.ghost_day) and !(List.any(ids, |ge7| ge7.day == dv.ghost_day and UpdateTrace.ghost_matches(UpdateTrace.entry_at(ids, wsel), ge7))) {
						live6 = UpdateTrace.entry_at(ids, wsel)
						gh6 = List.fold(ids, live6, |acc, g6| if (g6.day == dv.ghost_day) g6 else acc)
						if (gh6.sport != live6.sport) ("ghost_day ${dv.ghost_day} is ${gh6.sport}, the session is ${live6.sport}")
						else "ghost_day ${dv.ghost_day} is ${Db.chan_name(gh6.chan)}, the session is ${Db.chan_name(live6.chan)}"
					} else ""
				),
				# the same three judgements for a ghost named by id. A ghost_day of
				# 'none' dismisses regardless of ghost_id, so an id beside it is not
				# judged at all - the resolver never reads it either
				(if (dv.ghost_id >= 0 and dv.ghost_day != "none" and !(List.any(ids, |gi9| gi9.id == dv.ghost_id))) ("ghost_id ${I64.to_str(dv.ghost_id)} not in the picker") else ""),
				(if (dv.ghost_id >= 0 and dv.ghost_day != "none" and dv.ghost_id == UpdateTrace.entry_at(ids, wsel).id) ("ghost_id ${I64.to_str(dv.ghost_id)} is the session on screen") else ""),
				(
					if dv.ghost_id >= 0 and dv.ghost_day != "none" and dv.ghost_id != UpdateTrace.entry_at(ids, wsel).id and List.any(ids, |gi8| gi8.id == dv.ghost_id) and !(List.any(ids, |gi7| gi7.id == dv.ghost_id and UpdateTrace.ghost_matches(UpdateTrace.entry_at(ids, wsel), gi7))) {
						live5 = UpdateTrace.entry_at(ids, wsel)
						gh5 = List.fold(ids, live5, |acc, g5| if (g5.id == dv.ghost_id) g5 else acc)
						if (gh5.sport != live5.sport) ("ghost_id ${I64.to_str(dv.ghost_id)} is ${gh5.sport}, the session is ${live5.sport}")
						else "ghost_id ${I64.to_str(dv.ghost_id)} is ${Db.chan_name(gh5.chan)}, the session is ${Db.chan_name(live5.chan)}"
					} else ""
				),
				(capture_refusal_for(dv.capture, rec_active, cap_pending)),
				(Bus.family_refusal(dv.family)),
				(Bus.short_refusal(dv.short)),
				(Bus.layers_refusal(dv.layers)),
				(Bus.pane_refusal(dv.pane)),
			],
			|s9| s9 != "",
		)
		Str.join_with(segs, "; ")
	}

	# Whether a directive moves the athlete's page or the field they type in:
	# a view other than the one on screen, or what one tab opens (a lift or an
	# exercise, a mistake or a muscle on the lifts tab, a place or a session
	# on the map, a settings row, the keyboard's side). One that does waits
	# while a field takes the typing (UpdateLifts.steer_held); a capture or a
	# range goes through.
	steers : { has_d : Bool, id : I64, view : I64, range : I64, cursor_day : Str, trace_day : Str, ghost_day : Str, trace_id : I64, ghost_id : I64, capture : Str, family : Str, short : I64, layers : Str, pane : Str, setting : Str, place : I64, map_id : I64, lift : Str, mistake : Str, form : Str, muscle : Str, exercise : Str }, I64 -> Bool
	steers = |dv, on_screen| (dv.view >= 0 and dv.view != on_screen) or dv.lift != "" or dv.exercise != "" or dv.mistake != "" or dv.muscle != "" or dv.place >= 0 or dv.map_id >= 0 or dv.setting != "" or dv.pane != ""

	# two refusals joined the way the segments are
	join_refusal : Str, Str -> Str
	join_refusal = |a, b| if (a == "") b else if (b == "") a else "${a}; ${b}"

	# How often the bus is polled, in milliseconds of the wall clock the coach
	# writes on; the host's simulation clock leaves the wall's pace wherever
	# frames are not paced to it, as in a headless run. While the coach panel
	# is open the coach writes directives from beside the views and the
	# athlete watches for the answer, so the bus is read four times a second;
	# otherwise once. The expect below holds the open period to its purpose: a
	# directive written just after a poll is read by the next one, which an
	# idle window starts on the first frame past the period, and is applied in
	# the frame its answer lands in, the next idle frame, and closed by the
	# full-rate frame after that, all inside a second.
	bus_period_ms : Bool -> U64
	bus_period_ms = |panel_open| if (panel_open) 250 else 1000

	# whether the period has come round between the last frame's wall clock
	# and this one's; a clock set back polls at once rather than waiting for
	# the time it left
	bus_due : U64, U64, U64 -> Bool
	bus_due = |prev, now, period| now < prev or Frame.crossed(prev, now, period)

	# whether this frame polls the bus: when the period has come round, against
	# a database the window has, with no poll still out (a database held past
	# the busy wait parks one poll, not one per period), while no capture waits
	# on the host (a newer row would supersede the one whose file is still
	# being written), and never while the boot load is in flight: a directive
	# is judged against the model it steers, and the boot skeleton holds no
	# series, no picker and no view drawn yet, so a row written at launch waits
	# for the loaded window
	polls_bus : { due : Bool, has_dir : Bool, out : Bool, capture_pending : Bool, booting : Bool } -> Bool
	polls_bus = |p| p.due and p.has_dir and !p.out and !p.capture_pending and !p.booting

	# ONE view->basename map for every capture format: png and webm derive
	# from it, so a capture is named for its view in both
	view_basename : U8 -> Str
	view_basename = |v|
		if (v == 0) "form-board" else if (v == 1) "power" else if (v == 2) "session-trace" else if (v == 3) "data-table" else if (v == 4) "plan" else if (v == 5) "heat" else if (v == 6) "zones" else if (v == 7) "ramp" else if (v == 8) "career" else if (v == 9) "lifts" else if (v == 10) "map" else if (v == 11) "map-heat" else if (v == 12) "map-play" else if (v == 14) "health" else "settings"

	# the highest view number a directive may name, the one caps_views ends on
	last_view : I64
	last_view = 15

	# what the bus accepts, as data. caps_views derives from view_basename
	# so the published list can never drift from the dispatch; caps_fields must
	# move together with refusals_for - the accepts column states the same rules
	# that function enforces, and both live in this file so an edit sees both.
	caps_views : List({ id : I64, name : Str })
	caps_views = List.map([0.U8, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15], |v| { id: U8.to_i64(v), name: view_basename(v) })

	# The views a nav pill's tab switches between by its mode chips, in chip
	# order; a tab without chips shows its pill's own view and nothing else.
	tab_modes : U8 -> List({ v : U8, label : Str })
	tab_modes = |pill|
		if (Days.is_day(pill)) Days.modes
		else if (Weeks.is_week(pill)) Weeks.modes
		else if (Map.is_map(pill)) Map.modes
		else [{ v: pill, label: "" }]

	# One tab of the view field's accepts text: the pill's label, then each
	# view it shows by id and published name, a chip's label beside each view
	# of a tab that has chips.
	tab_text : U8 -> Str
	tab_text = |pill| {
		views = List.map(tab_modes(pill), |m| if (Str.is_empty(m.label)) "${U8.to_str(m.v)} ${view_basename(m.v)}" else "${U8.to_str(m.v)} ${view_basename(m.v)} (${m.label})")
		"${Chrome.nav_name(pill)}: ${Str.join_with(views, ", ")}"
	}

	# The view field's accepts text, written from the nav, each tab's chips
	# and view_basename, the tables the window draws and publishes from, so
	# no edit to a tab or a view can leave the text naming another layout. A
	# view id is not the position of its tab in the nav.
	view_accepts : Str
	view_accepts = "${Str.join_with(List.map(caps_views, |cv| I64.to_str(cv.id)), ", ")}, an id from views; ids are not tab order. The tabs left to right and the views each shows: ${Str.join_with(List.map(Chrome.nav_views, tab_text), "; ")}"

	caps_fields : List({ name : Str, kind : Str, accepts : Str })
	caps_fields = [
		{ name: "view", kind: "integer", accepts: view_accepts },
		{ name: "range", kind: "integer", accepts: "30|60|90 (days; omitted leaves the range unchanged)" },
		{ name: "cursor_day", kind: "date", accepts: "YYYY-MM-DD the view shows: a day of the measured series, or on the form board a projected day past it; on the weeks tab it also picks the Monday week holding it; a refusal names why" },
		{ name: "trace_day", kind: "date", accepts: "YYYY-MM-DD among the trace picker's sessions; picks that day's newest session, trace_id names one exactly" },
		{ name: "ghost_day", kind: "date", accepts: "YYYY-MM-DD among the trace picker's sessions, or 'none' to dismiss; picks that day's newest session of the shown session's kind" },
		{ name: "trace_id", kind: "integer", accepts: "an activity id among the trace picker's sessions; when both are given it takes precedence over trace_day" },
		{ name: "ghost_id", kind: "integer", accepts: "an activity id among the trace picker's sessions, of the same kind as the session shown; takes precedence over ghost_day, and 'none' in ghost_day still dismisses" },
		{ name: "capture", kind: "text", accepts: "'png' writes the view the request lands on, once it has settled, to captures/<view>.png under the window's working directory; 'webm_start' and 'webm_stop' begin and end a WebM recording of it; the row stays pending until the host answers, then result names the file by its absolute path once it exists: a written PNG, or the recording a stop finished; a start closes with no result" },
		{ name: "family", kind: "text", accepts: "a sport family's head ('Ride', 'Rowing', 'Run', ...) switches the power view to that family's power curve, record book and CP fit; 'pace:' and a sport type ('pace:Run', 'pace:Swim', 'pace:Rowing') switches it to that sport's pace curve and critical-speed fit; 'RowingOnWater' switches it to the rows on the water's power curve and FTP, a power population apart from the rowing family's erg; refused by name when the athlete has no such data; omitted leaves it unchanged" },
		{ name: "short", kind: "integer", accepts: "none: the power view shows no duration under 5 minutes, so any value is refused by name; the field stays so the request table keeps its shape" },
		{ name: "layers", kind: "text", accepts: "the trace's layers, set exactly: 'blocks', and 'heart_rate' or 'w_prime_balance' (they share the right axis, so never both), joined by a comma ('blocks,heart_rate'), or 'none'; kept for the next launch, and a layer the shown session has no data for draws on the next session that has it; omitted leaves them unchanged; anything else is refused by name" },
		{ name: "pane", kind: "text", accepts: "the side of the window with the keyboard while the coach panel's flag is on: 'coach' opens the panel with the keyboard on the coach, 'views' gives it back to the views; it is never kept for the next launch, which starts on the views; omitted leaves it unchanged; refused while the flag is off, and anything else is refused by name" },
		{ name: "setting", kind: "text", accepts: "the settings view's row, by its config key (units, timezone, age, hr_z2_max, coach_agent, ...; strava for the Strava connection): 'key' selects it, 'key=value' writes the value through stride config set exactly as the athlete's own edit does, and 'key=' removes it through stride config unset; the engine judges the value, and the focus row's setting says what became of it; a key the view does not show is refused by name, and so is a value for strava, which is read only; omitted leaves it unchanged" },
		{ name: "place", kind: "integer", accepts: "a place the map's routes gather in, by its index in the focus row's places (0, the first, is where the map opens), every place whether or not the map's row gives it a tab: opens the map on that place, framed as the first is, and switches to the map's routes when no view is named and no map mode shows; refused by name past the last place and while the map is still being read; omitted leaves it unchanged" },
		{ name: "map_id", kind: "integer", accepts: "an activity id whose route the map holds: opens the map on that route with its card up and its place open, as a click on the route does, and switches to the map's routes when no view is named and no map mode shows; refused by name for a session with no route and while the map is still being read; takes precedence over place" },
		{ name: "lift", kind: "text", accepts: "a lift by its name as the athlete logged it, case and the spaces around it aside ('Goblet Squat'): opens the lifts tab on that lift, its numbers and its stage, and switches to the lifts tab when no view is named; the focus row's lift names the lift open there; refused by name when no logged lift has that name, with up to three logged names that hold it; omitted leaves it unchanged" },
		{ name: "mistake", kind: "text", accepts: "one of the open lift's mistakes, by its label or its id as the demo catalogue has it, case aside ('Knees cave in' or 'knees'): the stage shows it on the body, in the form that form names; refused by name when the lift has no 3D movement, when its movement has no such mistake (the refusal names the ones it has), and when the movement library could not be read; a request that finds the library still being read is held, unmarked and unapplied, until it is read; the focus row's demo names what is in view; omitted leaves it unchanged" },
		{ name: "form", kind: "text", accepts: "wrong or right, the form the mistake is shown in; wrong when a mistake is named with no form; refused with no mistake, and anything else is refused by name" },
		{ name: "muscle", kind: "text", accepts: "one of the open lift's muscles by its name as the demo catalogue has it, case aside ('Quads'): the body shows that muscle alone; refused by name as a mistake is, and beside a mistake, since the body shows one at a time; omitted leaves it unchanged" },
		{ name: "exercise", kind: "text", accepts: "an exercise of the library by its id, as `stride exercises` and `stride viz picks` give it ('dumbbell-goblet-squat'): opens the lifts tab's suggested mode, the coach's picks, on that exercise, its movement, its reason when it is a pick and what it needs, whether or not it is a pick or was ever logged, and switches to the lifts tab when no view is named; the keyboard stays where it is; a new set of picks stored with `stride viz picks` opens the picks on its first by itself; refused by name when the window's library has no such id, and beside lift=; omitted leaves it unchanged" },
	]
}

expect {
	idle_frame = 1000 / I32.to_u64_wrap(Frame.idle_fps)
	full_frame = 1000 / I32.to_u64_wrap(Frame.full_fps)
	Directive.bus_period_ms(Bool.True) + 2 * idle_frame + full_frame < 1000
		and Directive.bus_period_ms(Bool.False) == 1000
}

expect Directive.bus_due(1_000_240, 1_000_260, 250) and !(Directive.bus_due(1_000_260, 1_000_490, 250)) and Directive.bus_due(5_000_000, 4_000_000, 250)

expect {
	at = { due: Bool.True, has_dir: Bool.True, out: Bool.False, capture_pending: Bool.False, booting: Bool.False }
	Directive.polls_bus(at) and !Directive.polls_bus({ ..at, booting: Bool.True }) and !Directive.polls_bus({ ..at, due: Bool.False }) and !Directive.polls_bus({ ..at, has_dir: Bool.False }) and !Directive.polls_bus({ ..at, out: Bool.True }) and !Directive.polls_bus({ ..at, capture_pending: Bool.True })
}

expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" },
	]
	dv = { has_d: Bool.True, id: 0, view: 2, range: -1, cursor_day: "", trace_day: "", ghost_day: "d1", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	# naming the shown session as its own ghost is refused BY NAME - the kind
	# test cannot catch it (a session trivially matches itself) and the
	# dismissal downstream is silent
	Directive.refusals_for(dv, "", 0, 0, m, Bool.False, Bool.False) == "ghost_day d1 is the session on screen"
		# the same day as a ghost for the OTHER session is a kind question, and
		# these two differ by sport
		and Directive.refusals_for(dv, "", 1, 1, m, Bool.False, Bool.False) == "ghost_day d1 is Ride, the session is Rowing"
		# a clean directive refuses nothing
		and Directive.refusals_for({ has_d: Bool.True, id: 0, view: 2, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }, "", 0, 0, m, Bool.False, Bool.False) == ""
}

# a session named by id is judged by identity: absent, the one on screen, or
# the wrong kind - each spelled out, and none of them a day question
expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" },
	]
	blank = { has_d: Bool.True, id: 0, view: 2, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	# an id no picker entry carries; the selection did not move, so it is
	# judged against the shown session and refused by name
	Directive.refusals_for({ ..blank, trace_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == "trace_id 9 not in the picker"
		# the same absent id while the selection MOVED (wsel differs from
		# cur_sel) is not judged against the shown session at all - the move is
		# the answer - so nothing is refused; this is the guard's own case
		and Directive.refusals_for({ ..blank, trace_id: 9 }, "", 1, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, ghost_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_id 9 not in the picker"
		and Directive.refusals_for({ ..blank, ghost_id: 1 }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_id 1 is the session on screen"
		and Directive.refusals_for({ ..blank, ghost_id: 1 }, "", 1, 1, m, Bool.False, Bool.False) == "ghost_id 1 is Ride, the session is Rowing"
		# 'none' dismisses; an id beside it is never judged, so nothing is refused
		# - not an absent id, not the shown session's own id, not one of the
		# wrong kind (each would otherwise name its own refusal)
		and Directive.refusals_for({ ..blank, ghost_day: "none", ghost_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, ghost_day: "none", ghost_id: 1 }, "", 0, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, ghost_day: "none", ghost_id: 1 }, "", 1, 1, m, Bool.False, Bool.False) == ""
}

# a day beside an id: the id takes precedence in the resolver, so the
# refusal names the id alone (the day was never consulted); the same day
# alone is still judged, and a day beside a RESOLVED id refuses nothing
expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
		{ id: 2, day: "d2", name: "n2", sport: "Rowing", chan: Db.watts_chan, word: "" },
	]
	blank = { has_d: Bool.True, id: 0, view: 2, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	Directive.refusals_for({ ..blank, trace_day: "d9", trace_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == "trace_id 9 not in the picker"
		and Directive.refusals_for({ ..blank, trace_day: "d9" }, "", 0, 0, m, Bool.False, Bool.False) == "trace_day d9 not in the picker"
		and Directive.refusals_for({ ..blank, trace_day: "d9", trace_id: 1 }, "", 0, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, ghost_day: "d9", ghost_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_id 9 not in the picker"
		and Directive.refusals_for({ ..blank, ghost_day: "d9" }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_day d9 not in the picker"
		and Directive.refusals_for({ ..blank, ghost_day: "d1", ghost_id: 2 }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_id 2 is Rowing, the session is Ride"
		and Directive.refusals_for({ ..blank, ghost_day: "d2", ghost_id: 9 }, "", 0, 0, m, Bool.False, Bool.False) == "ghost_id 9 not in the picker"
}

# a capture is judged by its vocabulary and by the recorder's state: a
# misspelt kind is named with the vocabulary, a start while a recording runs
# and a stop while none does are refused by name, and a PNG is always
# askable; the capture refusal joins the others with the separator. A
# cursor_day refusal names the reason Board.cursor_at gave, and a day it
# took is not refused
expect {
	m = [
		{ id: 1, day: "d1", name: "n1", sport: "Ride", chan: Db.watts_chan, word: "" },
	]
	blank = { has_d: Bool.True, id: 0, view: 2, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	Directive.refusals_for({ ..blank, capture: "gif" }, "", 0, 0, m, Bool.False, Bool.False) == "capture gif not png/webm_start/webm_stop"
		and Directive.refusals_for({ ..blank, capture: "png" }, "", 0, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, capture: "png" }, "", 0, 0, m, Bool.True, Bool.False) == ""
		and Directive.refusals_for({ ..blank, capture: "png" }, "", 0, 0, m, Bool.False, Bool.True) == "capture png: an earlier capture is still pending"
		and Directive.refusals_for({ ..blank, capture: "gif" }, "", 0, 0, m, Bool.False, Bool.True) == "capture gif not png/webm_start/webm_stop"
		and Directive.refusals_for({ ..blank, capture: "webm_start" }, "", 0, 0, m, Bool.False, Bool.False) == ""
		and Directive.refusals_for({ ..blank, capture: "webm_start" }, "", 0, 0, m, Bool.True, Bool.False) == "capture webm_start: a recording is already running"
		and Directive.refusals_for({ ..blank, capture: "webm_stop" }, "", 0, 0, m, Bool.True, Bool.False) == ""
		and Directive.refusals_for({ ..blank, capture: "webm_stop" }, "", 0, 0, m, Bool.False, Bool.False) == "capture webm_stop: no recording is running"
		and Directive.refusals_for({ ..blank, range: 45, capture: "webm_stop" }, "", 0, 0, m, Bool.False, Bool.False) == "range 45 not 30/60/90; capture webm_stop: no recording is running"
		and Directive.refusals_for({ ..blank, cursor_day: "2026-12-20" }, "past the projection's last day, 2026-12-15", 0, 0, m, Bool.False, Bool.False) == "cursor_day 2026-12-20 not in the series: past the projection's last day, 2026-12-15"
		and Directive.refusals_for({ ..blank, cursor_day: "2026-11-20" }, "", 0, 0, m, Bool.False, Bool.False) == ""
}

expect Directive.join_refusal("", "b") == "b" and Directive.join_refusal("a", "") == "a" and Directive.join_refusal("a", "b") == "a; b"

expect List.last(Directive.caps_views) == Ok({ id: Directive.last_view, name: "settings" })

# every map mode, the health tab and the settings view is a view a
# directive may name, and neither the coach panel's number, with its flag
# off, nor the number past the last is
expect {
	dv = { has_d: Bool.True, id: 0, view: 10, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	List.all([10, 11, 12, 14, 15], |v| Directive.refusals_for({ ..dv, view: v }, "", 0, 0, [], Bool.False, Bool.False) == "") and Directive.refusals_for({ ..dv, view: 13 }, "", 0, 0, [], Bool.False, Bool.False) == "view 13 unknown" and Directive.refusals_for({ ..dv, view: 16 }, "", 0, 0, [], Bool.False, Bool.False) == "view 16 unknown"
}

# The tabs run from today outward, form, plan, weeks, trace, map, power,
# lifts, career, health, then settings, and the pill order is no view's
# id: the coach steers by id, so each view's id and the name capabilities
# publish for it are pinned here apart from the order the pills stand in.
expect {
	ids = List.map(Directive.caps_views, |c| c.id)
	names = List.map(Directive.caps_views, |c| c.name)
	List.map(Chrome.nav_views, Chrome.nav_name) == ["form", "plan", "weeks", "trace", "map", "power", "lifts", "career", "health", "settings"]
		and Chrome.nav_views == [0, 4, 6, 2, 10, 1, 9, 8, 14, 15]
		and ids == [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15]
		and names == ["form-board", "power", "session-trace", "data-table", "plan", "heat", "zones", "ramp", "career", "lifts", "map", "map-heat", "map-play", "health", "settings"]
}

# every published view sits on exactly one tab, and no tab names a view
# the list lacks, so the text above names every view once
expect {
	tabbed = List.join(List.map(Chrome.nav_views, |p| List.map(Directive.tab_modes(p), |m| U8.to_i64(m.v))))
	List.len(tabbed) == List.len(Directive.caps_views) and List.all(Directive.caps_views, |cv| List.count_if(tabbed, |t| t == cv.id) == 1)
}

# the layout the athlete sees, as the coach reads it: zones and ramp are
# the weeks tab's, the plan, table and heat views the plan tab's
expect Directive.view_accepts == "0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 15, an id from views; ids are not tab order. The tabs left to right and the views each shows: form: 0 form-board; plan: 4 plan (week), 3 data-table (log), 5 heat (year); weeks: 6 zones (zones), 7 ramp (load); trace: 2 session-trace; map: 10 map (routes), 11 map-heat (heat), 12 map-play (play); power: 1 power; lifts: 9 lifts; career: 8 career; health: 14 health; settings: 15 settings"

# a directive that moves the page or the typed-in field is one a steer
# hold keeps; a capture, a range or the view already on screen is not
expect {
	dv = { has_d: Bool.True, id: 0, view: -1, range: -1, cursor_day: "", trace_day: "", ghost_day: "", trace_id: -1, ghost_id: -1, capture: "", family: "", short: -1, layers: "", pane: "", setting: "", place: -1, map_id: -1, lift: "", mistake: "", form: "", muscle: "", exercise: "" }
	!(Directive.steers({ ..dv, capture: "png" }, 9)) and !(Directive.steers({ ..dv, range: 60 }, 9)) and !(Directive.steers({ ..dv, view: 9 }, 9))
		and Directive.steers({ ..dv, view: 15 }, 9) and Directive.steers({ ..dv, exercise: "barbell-squat" }, 9) and Directive.steers({ ..dv, lift: "Squat" }, 9)
		and Directive.steers({ ..dv, setting: "units" }, 15) and Directive.steers({ ..dv, place: 1 }, 10) and Directive.steers({ ..dv, pane: "coach" }, 0)
		and Directive.steers({ ..dv, mistake: "knees" }, 9)
}
