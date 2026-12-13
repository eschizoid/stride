import map.Geo
import map.Mvt
import map.Tiles
import rr.Devices
import rr.Draw
import rr.Shader
import Captures
import Db
import Frame
import Gate
import Map
import Motion
import Pane
import Scene
import Ui

UpdateMap :: [].{

	# whether two cameras show the same picture: the same zoom, and centres
	# closer than a hundredth of a pixel
	same_cam : Geo.Cam, Geo.Cam -> Bool
	same_cam = |a, b| (a.mpp - b.mpp).abs() <= a.mpp * 0.00001 and (a.cx - b.cx).abs() <= a.mpp * 0.01 and (a.cy - b.cy).abs() <= a.mpp * 0.01

	# Whether this frame plans the tiles: when something the plan reads has
	# changed (a tile's answer, the source, the map), when the map has just come
	# on screen, when the window was resized, when the camera has moved since the
	# last plan, and once a second besides, which is when a failed tile's or the
	# source's retry can come due. A frame on a still map plans nothing.
	plan_now : { due : Bool, was_map : Bool, resized : Bool, cam : Geo.Cam, planned : { cam : Geo.Cam, tick : U64 }, tick : U64 } -> Bool
	plan_now = |p| p.due or !p.was_map or p.resized or !(same_cam(p.cam, p.planned.cam)) or p.tick - p.planned.tick >= Frame.ticks_per_second

	# whether the map has yet to land: its load waiting to start or running
	map_unread : [Unloaded, Loading, Loaded] -> Bool
	map_unread = |l|
		match l {
			Loaded => Bool.False
			_ => Bool.True
		}

	# What R does to the map's load. One map load runs at a time: a map at rest
	# is read again, and one still being read is marked stale rather than read
	# a second time beside it.
	map_on_reload : [Unloaded, Loading, Loaded] -> { load : [Unloaded, Loading, Loaded], stale : Bool }
	map_on_reload = |l|
		match l {
			Loading => { load: Loading, stale: Bool.True }
			_ => { load: Unloaded, stale: Bool.False }
		}

	# what a landing load leaves: a map marked stale while it was read is read
	# once more, any other is loaded
	map_on_landing : Bool -> [Unloaded, Loading, Loaded]
	map_on_landing = |stale| if (stale) Unloaded else Loaded

	# whether this frame works out the routes' speed bands: playback shows a
	# landed map whose bands are not yet built
	speed_due : U8, [Unloaded, Loading, Loaded], [Unbuilt, Built({ tick : U64, longest : F32 })] -> Bool
	speed_due = |view, load, speed|
		match (load, speed) {
			(Loaded, Unbuilt) => view == 12
			_ => Bool.False
		}

	# Whether playback's clock may run, given the bands' state and the tick of
	# the last frame. The frame that works the bands out lasts as long as that
	# work, and the frame after it measures its step from that frame's tick, so
	# the clock holds through both and its first step is an ordinary one.
	speed_ready : [Unbuilt, Built({ tick : U64, longest : F32 })], U64 -> Bool
	speed_ready = |speed, last|
		match speed {
			Built(b) => b.tick < last
			Unbuilt => Bool.False
		}

	# how a tile task's store went: no store tried, the tile kept, or why it
	# could not be
	CacheWrite : [Untouched, Stored, Failed(Str)]

	# A tile's answer lands in its slot (Tiles.land) and has the tiles planned
	# again. One that brings a tile repaints the picture, so the view sharpens
	# as each arrives; one that brings none leaves the picture as it is. A
	# store that failed is named on the map until a later store succeeds, so a
	# cache that cannot be written shows rather than being fetched into again
	# and again.
	tile_landed : Ui.Model, Tiles.Answer, CacheWrite, U64 -> Ui.Model
	tile_landed = |m0, ans, cache, tick| {
		m = match cache {
			Untouched => m0
			Stored => { ..m0, map_cache_err: "" }
			Failed(e) => { ..m0, map_cache_err: e }
		}
		match ans {
			Read(_) => { ..m, map_tiles: Tiles.land(m.map_tiles, ans, tick), map_painted: Map.unpainted, map_plan_due: Bool.True }
			Absent(_) => { ..m, map_tiles: Tiles.land(m.map_tiles, ans, tick), map_plan_due: Bool.True }
		}
	}

	# how long a failed tile, or a TileJSON that could not be read, waits
	# before it is asked for again
	tile_retry_ticks : U64
	tile_retry_ticks = 30 * Frame.ticks_per_second

	# The map views' press for this frame and the card it opens or closes;
	# `map_landed` is the session whose picker row landed this frame, -1 for
	# none.
	press_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, map_landed : I64 } -> { map_step : { press : Ui.MapPress, click : Try(Geo.Pt, [NoClick]) }, map_act : { card : Ui.MapCard, open : I64 }, map_listed : Bool, map_open : I64, map_card2 : Ui.MapCard }
	press_step = |{ model, d, win, m0, map_landed }| {
		# the map's press and what it does to the card (Map.press_step,
		# Map.act), judged against the view the athlete was looking at. A
		# session the picker holds opens on the trace this frame; one it
		# lacks has its picker row read first, and opens in the frame that
		# row lands in, while its card still waits on it.
		map_step = if (Map.is_map(model.view)) (Map.press_step(model.map_drag, { down: d.mouse.is_button_down(Left), pressed: d.mouse.is_button_pressed(Left), on_map: Map.on_map(win, m0.x, m0.y), x: m0.x, y: m0.y })) else { press: Idle, click: Err(NoClick) }
		map_act = Map.act({ ..model, win }, map_step.click, { enter: d.is_key_pressed(KeyEnter) or d.is_key_pressed(KeyKpEnter), esc: d.is_key_pressed(KeyEscape) }, Scene.measure_of(model))
		map_listed = map_act.open >= 0 and List.any(model.trace_ids, |e| e.id == map_act.open)
		map_open = if (map_listed) map_act.open else if (Map.is_map(model.view) and map_landed >= 0 and map_landed == Map.waiting_on(model.map_card)) map_landed else -1
		map_card2 = if (map_open >= 0) (Map.with_state(map_act.card, Ready)) else if (map_act.open >= 0) (Map.with_state(map_act.card, Opening)) else map_act.card
		{ map_step, map_act, map_listed, map_open, map_card2 }
	}

	# What the map views draw this frame once the picture and heat's
	# texture are known: playback's speed bands, clock and markers, and
	# whether the picture is repainted.
	paint_step : { model : Ui.Model, model0 : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, view2 : U8, tick : U64, map_heat2 : [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })], map_fresh : Bool, map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_shown : Geo.Cam, map_card2 : Ui.MapCard } -> { map2 : Db.MapData, map_speed2 : [Unbuilt, Built({ tick : U64, longest : F32 })], map_play2 : { secs : F32, paused : Bool }, map_marks2 : Motion.Marks, map_paint2 : Bool }
	paint_step = |{ model, model0, d, win, view2, tick, map_heat2, map_fresh, map_zoomed, map_resized, map_idle, map_shown, map_card2 }| {
		map_heat_fresh = match (model.map_heat, map_heat2) {
			(Ready(a), Ready(b)) => a.w != b.w or a.h != b.h
			(_, Ready(_)) => Bool.True
			_ => Bool.False
		}
		# playback's speed bands are worked out in the frame that first shows
		# it a landed map (speed_due), and that frame repaints the picture
		speed_now = speed_due(view2, model.map_load, model.map_speed)
		map2 = if (speed_now) Db.with_bands(model.map) else model.map
		map_speed2 = if (speed_now) Built({ tick, longest: Map.longest_of(map2) }) else model.map_speed
		# playback's clock steps only while the play mode shows, and holds
		# until the map has landed with its bands (Motion.step_clock, speed_ready)
		map_play2 =
			if view2 != 12 {
				model.map_play
			} else {
				Motion.step_clock(model.map_play, { opening: model.view != 12, landed: !(map_unread(model.map_load)) and speed_ready(model.map_speed, model.tick), toggle: d.is_key_pressed(KeyP), dt: if (model.still) 0.0 else U64.to_f32(tick - model.tick) / U64.to_f32(Frame.ticks_per_second) })
			}
		# paused playback places its markers once and keeps them
		# (Motion.step_marks); running, each frame places its own
		map_marks2 = Motion.step_marks(model.map_marks, { view: view2, paused: map_play2.paused, was_view: model.view, was_paused: model.map_play.paused, rebuilt: speed_now }, |_| Map.markers({ ..model, map: map2, map_speed: map_speed2, map_play: map_play2 }))
		map_paint2 = Map.is_map(view2) and (speed_now or map_fresh or map_heat_fresh or view2 != model.map_painted_view or map_zoomed or map_resized or (map_idle and !(same_cam(map_shown, model.map_painted))) or Map.card_key({ ..model, win, map_card: model0.map_card }, Scene.measure_of(model)) != Map.card_key({ ..model, win, map_card: map_card2 }, Scene.measure_of(model)))
		{ map2, map_speed2, map_play2, map_marks2, map_paint2 }
	}

	# The map views' load and tiles for this frame: whether the picture's
	# camera or size moved, whether the map is read again, and the tiles the
	# camera wants (Tiles.plan). The read and the fetches are spawned by the
	# caller.
	tiles_step : { model : Ui.Model, win : { w : F32, h : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, map_drag2 : Ui.MapPress, map_shown : Geo.Cam } -> { map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_spawn : Bool, map_gen2 : U64, planning : Bool, tile_plan : Tiles.Plan, template : Str }
	tiles_step = |{ model, win, layout, view2, tick, map_drag2, map_shown }| {
		map_zoomed = (map_shown.mpp - model.map_painted.mpp).abs() > map_shown.mpp * 0.00001
		map_resized = layout.scale != model.ui_scale or win.w != model.win.w or win.h != model.win.h
		map_idle = match map_drag2 {
			Idle => Bool.True
			Held(_) => Bool.False
		}
		# the map loads in a task once the boot load has landed, and again
		# after R; the newest load is the one that lands
		map_spawn = !(model.booting) and (
			match model.map_load {
				Unloaded => Bool.True
				_ => Bool.False
			}
		)
		map_gen2 = if (map_spawn) model.map_gen + 1 else model.map_gen
		# the street map's tiles: while a map mode shows a landed map with
		# something on it, a frame plan_now picks plans the tiles the camera
		# wants (Tiles.plan), starts a task for each one it picks, and reads
		# the TileJSON first when a tile needs the network and no template is
		# known
		tiles_on = Map.is_map(view2) and !(map_unread(model.map_load)) and Map.has_data(model)
		planning = tiles_on and plan_now({ due: model.map_plan_due, was_map: Map.is_map(model.view), resized: map_resized, cam: map_shown, planned: model.map_planned, tick })
		tile_plan =
			if planning {
				want = List.map(Tiles.wanted(Map.cells({ ..model, win }, map_shown)), |c| c.key)
				Tiles.plan(model.map_tiles, want, model.map_source, tick, tile_retry_ticks)
			} else {
				{ slots: model.map_tiles, start: [], ask: Bool.False }
			}
		template = match model.map_source {
			Known(t) => t
			_ => ""
		}
		{ map_zoomed, map_resized, map_idle, map_spawn, map_gen2, planning, tile_plan, template }
	}

	# The map views' camera for this frame: a drag carries it, the wheel
	# zooms at the cursor, and 0 or a move of the coach panel fits the routes
	# again.
	camera_step : { model : Ui.Model, d : Devices.Snapshot, ctrl : Bool, win : { w : F32, h : F32 }, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, wheel : { x : F32, y : F32 }, map_step : { press : Ui.MapPress, click : Try(Geo.Pt, [NoClick]) }, pane2 : Pane.State } -> { map_drag2 : Ui.MapPress, map_cam2 : Geo.Cam, map_moved2 : Bool, map_shown : Geo.Cam }
	camera_step = |{ model, d, ctrl, win, m, layout, view2, wheel, map_step, pane2 }| {
		# the map camera: the wheel zooms at the cursor, a left press that
		# began on the map carries the map with it while held (Map.press_step),
		# and 0 returns to the opening view. A UI resize moves every logical
		# point, so a drag spanning one is not carried.
		map_r = Map.rect(win)
		map_cam0 = Map.cam({ ..model, win })
		on_map = m.x >= map_r.x and m.x <= map_r.x + map_r.w and m.y >= map_r.y and m.y <= map_r.y + map_r.h
		map_drag2 = if (Map.is_map(view2)) map_step.press else Idle
		map_dragged = match (model.map_drag, map_drag2) {
			(Held(a), Held(b)) => if (layout.scale == model.ui_scale) Ok({ dx: b.x - a.x, dy: b.y - a.y }) else Err(NotCarried)
			_ => Err(NotCarried)
		}
		map_did_drag = match map_dragged {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
		map_zoom = if (Map.is_map(view2) and on_map and wheel.y > 0.1) 1.25 else if (Map.is_map(view2) and on_map and wheel.y < -0.1) 0.8 else 1.0
		map_fit = Map.is_map(view2) and d.is_key_pressed(Key0) and !ctrl
		map_cam1 = match map_dragged {
			Ok(dd) => Geo.pan(map_cam0, dd.dx, dd.dy)
			Err(_) => map_cam0
		}
		map_cam2 = if (map_zoom != 1.0) Geo.zoom_at(map_cam1, map_r, map_zoom, m.x, m.y) else map_cam1
		# the map fits its routes to the views' share again whenever the coach
		# panel opens, closes or moves its split, as 0 fits them on request
		map_refit = map_fit or Map.refits(model.pane, pane2)
		map_moved2 = if (map_refit) Bool.False else model.map_moved or map_did_drag or map_zoom != 1.0
		map_shown = Map.cam({ ..model, win, map_moved: map_moved2, map_cam: map_cam2 })
		{ map_drag2, map_cam2, map_moved2, map_shown }
	}
}

expect UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.001, cy: 20.0, mpp: 2.0 }) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.5, cy: 20.0, mpp: 2.0 })) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.0, cy: 20.0, mpp: 2.5 })) and !(UpdateMap.same_cam(Map.unpainted, { cx: 0.0, cy: 0.0, mpp: 1.0 }))

# a still map plans once a second, and at once when anything it reads moves
expect {
	cam = { cx: 10.0, cy: 20.0, mpp: 2.0 }
	still = { due: Bool.False, was_map: Bool.True, resized: Bool.False, cam, planned: { cam, tick: 100 }, tick: 130 }
	!(UpdateMap.plan_now(still)) and UpdateMap.plan_now({ ..still, tick: 100 + Frame.ticks_per_second }) and UpdateMap.plan_now({ ..still, due: Bool.True }) and UpdateMap.plan_now({ ..still, was_map: Bool.False })
		and UpdateMap.plan_now({ ..still, resized: Bool.True }) and UpdateMap.plan_now({ ..still, cam: { ..cam, mpp: 1.6 } }) and UpdateMap.plan_now({ ..still, cam: { ..cam, cx: 15.0 } })
}

# a tile that lands is drawn and repaints the picture; a miss is recorded
# and repaints nothing; either has the tiles planned again. A failed store
# is named, a later store clears it, and an answer with no store leaves it
expect {
	k = { z: 9, x: 130, y: 189 }
	painted = { cx: 1.0, cy: 2.0, mpp: 3.0 }
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), map_painted: painted, map_plan_due: Bool.False, map_tiles: [{ key: k, state: Fetching, refresh: Done, used: 0 }] }
	got = Read({ key: k, tile: Mvt.empty, fresh: Bool.True, tried: Bool.True })
	read = UpdateMap.tile_landed(m, got, Untouched, 7)
	miss = UpdateMap.tile_landed(m, Absent({ key: k, tried: Bool.True }), Untouched, 7)
	failed = UpdateMap.tile_landed(m, got, Failed("could not keep a street-map tile: disk I/O error"), 7)
	read.map_painted == Map.unpainted and Tiles.drawn(read.map_tiles, k) == Ok(Mvt.empty) and miss.map_painted == painted and List.map(miss.map_tiles, |s| s.state) == [Failed(7)] and read.map_plan_due and miss.map_plan_due
		and failed.map_cache_err == "could not keep a street-map tile: disk I/O error" and Tiles.drawn(failed.map_tiles, k) == Ok(Mvt.empty)
		and (UpdateMap.tile_landed(failed, got, Untouched, 8)).map_cache_err == failed.map_cache_err and (UpdateMap.tile_landed(failed, got, Stored, 8)).map_cache_err == ""
}

# R during a read never starts a second one; the read that lands then
# starts exactly one more, and a map at rest is read again at once
expect UpdateMap.map_on_reload(Loading) == { load: Loading, stale: Bool.True } and UpdateMap.map_on_reload(Loaded) == { load: Unloaded, stale: Bool.False } and UpdateMap.map_on_reload(Unloaded) == { load: Unloaded, stale: Bool.False } and UpdateMap.map_on_landing(Bool.True) == Unloaded and UpdateMap.map_on_landing(Bool.False) == Loaded

# playback alone works the bands out, once a map has landed and only while
# none are built
expect UpdateMap.speed_due(12, Loaded, Unbuilt) and !(UpdateMap.speed_due(12, Loaded, Built({ tick: 3, longest: 60.0 }))) and !(UpdateMap.speed_due(12, Loading, Unbuilt)) and !(UpdateMap.speed_due(12, Unloaded, Unbuilt)) and !(UpdateMap.speed_due(10, Loaded, Unbuilt)) and !(UpdateMap.speed_due(11, Loaded, Unbuilt))

# the clock holds until the bands are built, through the frame after the
# one that built them, and runs from the frame after that
expect !(UpdateMap.speed_ready(Unbuilt, 9)) and !(UpdateMap.speed_ready(Built({ tick: 9, longest: 60.0 }), 9)) and UpdateMap.speed_ready(Built({ tick: 9, longest: 60.0 }), 10)

# the longest route's seconds are read from the routes until the bands are
# built, and kept beside them after
expect {
	m = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), map: Gate.map_fixture }
	(Map.longest(m) - 600.0).abs() < 0.001 and (Map.longest({ ..m, map_speed: Built({ tick: 4, longest: 90.0 }) }) - 90.0).abs() < 0.001
}

# a capture in any map mode waits for the map to land, and one on another
# view does not wait on it
expect List.all([10, 11, 12], |v| !(Captures.view_settled({ view: v, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loading) }))) and Captures.view_settled({ view: 10, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loaded) }) and Captures.view_settled({ view: 0, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loading) })
