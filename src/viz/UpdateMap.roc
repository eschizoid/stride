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
import MapPlaces
import Motion
import Pane
import Scene
import StateMap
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
			Stored => { ..m0, map: { ..m0.map, cache_err: "" } }
			Failed(e) => { ..m0, map: { ..m0.map, cache_err: e } }
		}
		match ans {
			Read(r) => { ..m, map: { ..m.map, tiles: Tiles.land(m.map.tiles, ans, tick), painted: StateMap.unpainted, plan_due: Bool.True, names: MapPlaces.merge(m.map.names, MapPlaces.found(m.map.data.places, m.map.data.origin, r.key, r.tile)) } }
			Absent(_) => { ..m, map: { ..m.map, tiles: Tiles.land(m.map.tiles, ans, tick), plan_due: Bool.True } }
		}
	}

	# The newest load's map lands and is repainted, its playback bands and
	# markers built again, and a map marked stale while it was read is read
	# once more (StateMap.load_on_landing). The places are named again from
	# every tile the window holds; the names found before are kept while the
	# routes keep their origin, the point every cell is counted from.
	landed : StateMap.State, Db.MapData -> StateMap.State
	landed = |s, data| {
		kept = if (data.origin == s.data.origin) s.names else []
		{ ..s, data, speed: Unbuilt, marks: Stale, load: StateMap.load_on_landing(s.stale), stale: Bool.False, painted: StateMap.unpainted, plan_due: Bool.True, names: MapPlaces.from_slots(data.places, data.origin, s.tiles, kept) }
	}

	# ── the places ─────────────────────────────────────────────────────────
	# What opens another place this frame: nothing; a place by its index,
	# from a directive's place, a click on its segment or N, which steps to
	# the next; or the session a directive's map_id names, whose route the
	# map then frames, its place open and its card up. A directive's choice
	# goes first, then the click, then the key, each judged against the view
	# the athlete was looking at: `press` is a left press this frame and
	# `next_key` N with no Control held.
	Pick : [Keep, Go(U64), Session(I64)]

	place_pick : { model : Ui.Model, press : Bool, next_key : Bool, m0 : { x : F32, y : F32 }, asked_place : I64, asked_map : I64 } -> Pick
	place_pick = |{ model, press, next_key, m0, asked_place, asked_map }| {
		on = Map.is_map(model.view)
		n = List.len(model.map.data.places)
		clicked = if (on and press) Map.place_at(model, m0.x, m0.y) else -1
		if asked_map >= 0 and List.any(model.map.data.routes, |l| l.session.id == asked_map) {
			Session(asked_map)
		} else if asked_place >= 0 and asked_place < U64.to_i64_wrap(U64.max(n, 1)) {
			Go(I64.to_u64_wrap(asked_place))
		} else if clicked >= 0 {
			Go(I64.to_u64_wrap(clicked))
		} else if on and next_key and Map.places_shown(model) {
			Go(MapPlaces.next(model.map.place, n))
		} else {
			Keep
		}
	}

	# why the window refuses a directive's place or map_id, "" for neither:
	# a map not read yet, a place past the last, a session with no route
	place_refusal : Ui.Model, I64, I64 -> Str
	place_refusal = |model, asked_place, asked_map| {
		n = List.len(model.map.data.places)
		unread = map_unread(model.map.load)
		place_why =
			if asked_place < 0 {
				""
			} else if unread {
				"place ${I64.to_str(asked_place)}: the map is still being read"
			} else if asked_place >= U64.to_i64_wrap(U64.max(n, 1)) {
				"place ${I64.to_str(asked_place)} not among the ${U64.to_str(n)} places the map holds"
			} else {
				""
			}
		map_why =
			if asked_map < 0 {
				""
			} else if unread {
				"map_id ${I64.to_str(asked_map)}: the map is still being read"
			} else if !(List.any(model.map.data.routes, |l| l.session.id == asked_map)) {
				"map_id ${I64.to_str(asked_map)} has no route on the map"
			} else {
				""
			}
		Str.join_with(List.keep_if([place_why, map_why], |s| s != ""), "; ")
	}

	# the card once a place is picked: another place closes it, a session
	# opens it on that session's route, at the route's middle point
	card_after : StateMap.Card, Pick, Ui.Model -> StateMap.Card
	card_after = |card, pick, model|
		match pick {
			Keep => card
			Go(i) => if (i == model.map.place) card else Closed
			Session(id) =>
				match List.find_first(model.map.data.routes, |l| l.session.id == id) {
					Ok(l) => Open({ id, at: (List.get(l.pts, List.len(l.pts) // 2)) ?? { x: (l.box.x0 + l.box.x1) / 2.0, y: (l.box.y0 + l.box.y1) / 2.0 }, state: Ready })
					Err(_) => card
				}
		}

	# how long a failed tile, or a TileJSON that could not be read, waits
	# before it is asked for again
	tile_retry_ticks : U64
	tile_retry_ticks = 30 * Frame.ticks_per_second

	# The map views' press for this frame and the card it opens or closes;
	# `map_landed` is the session whose picker row landed this frame, -1 for
	# none.
	press_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, map_landed : I64 } -> { map_step : { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }, map_act : { card : StateMap.Card, open : I64 }, map_listed : Bool, map_open : I64, map_card2 : StateMap.Card }
	press_step = |{ model, d, win, m0, map_landed }| {
		# the map's press and what it does to the card (Map.press_step,
		# Map.act), judged against the view the athlete was looking at. A
		# session the picker holds opens on the trace this frame; one it
		# lacks has its picker row read first, and opens in the frame that
		# row lands in, while its card still waits on it.
		map_step = if (Map.is_map(model.view)) (Map.press_step(model.map.drag, { down: d.mouse.is_button_down(Left), pressed: d.mouse.is_button_pressed(Left), on_map: Map.on_map(win, m0.x, m0.y), x: m0.x, y: m0.y })) else { press: Idle, click: Err(NoClick) }
		map_act = Map.act({ ..model, win }, map_step.click, { enter: d.is_key_pressed(KeyEnter) or d.is_key_pressed(KeyKpEnter), esc: d.is_key_pressed(KeyEscape) }, Scene.measure_of(model))
		map_listed = map_act.open >= 0 and List.any(model.trace.ids, |e| e.id == map_act.open)
		map_open = if (map_listed) map_act.open else if (Map.is_map(model.view) and map_landed >= 0 and map_landed == Map.waiting_on(model.map.card)) map_landed else -1
		map_card2 = if (map_open >= 0) (Map.with_state(map_act.card, Ready)) else if (map_act.open >= 0) (Map.with_state(map_act.card, Opening)) else map_act.card
		{ map_step, map_act, map_listed, map_open, map_card2 }
	}

	# What the map views draw this frame once the picture and heat's
	# texture are known: playback's speed bands, clock and markers, and
	# whether the picture is repainted.
	paint_step : { model : Ui.Model, model0 : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, view2 : U8, tick : U64, map_heat2 : [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })], map_fresh : Bool, map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_shown : Geo.Cam, map_card2 : StateMap.Card } -> { map2 : Db.MapData, map_speed2 : [Unbuilt, Built({ tick : U64, longest : F32 })], map_play2 : { secs : F32, paused : Bool }, map_marks2 : Motion.Marks, map_paint2 : Bool }
	paint_step = |{ model, model0, d, win, view2, tick, map_heat2, map_fresh, map_zoomed, map_resized, map_idle, map_shown, map_card2 }| {
		map_heat_fresh = match (model.map.heat, map_heat2) {
			(Ready(a), Ready(b)) => a.w != b.w or a.h != b.h
			(_, Ready(_)) => Bool.True
			_ => Bool.False
		}
		# playback's speed bands are worked out in the frame that first shows
		# it a landed map (speed_due), and that frame repaints the picture
		speed_now = speed_due(view2, model.map.load, model.map.speed)
		map2 = if (speed_now) Db.with_bands(model.map.data) else model.map.data
		map_speed2 = if (speed_now) Built({ tick, longest: Map.longest_of(map2) }) else model.map.speed
		# playback's clock steps only while the play mode shows, and holds
		# until the map has landed with its bands (Motion.step_clock, speed_ready)
		map_play2 =
			if view2 != 12 {
				model.map.play
			} else {
				Motion.step_clock(model.map.play, { opening: model.view != 12, landed: !(map_unread(model.map.load)) and speed_ready(model.map.speed, model.tick), toggle: d.is_key_pressed(KeyP), dt: if (model.still) 0.0 else U64.to_f32(tick - model.tick) / U64.to_f32(Frame.ticks_per_second) })
			}
		# paused playback places its markers once and keeps them
		# (Motion.step_marks); running, each frame places its own
		map_marks2 = Motion.step_marks(model.map.marks, { view: view2, paused: map_play2.paused, was_view: model.view, was_paused: model.map.play.paused, rebuilt: speed_now }, |_| Map.markers({ ..model, map: { ..model.map, data: map2, speed: map_speed2, play: map_play2 } }))
		map_paint2 = Map.is_map(view2) and (speed_now or map_fresh or map_heat_fresh or view2 != model.map.painted_view or map_zoomed or map_resized or (map_idle and !(same_cam(map_shown, model.map.painted))) or Map.card_key({ ..model, win, map: { ..model.map, card: model0.map.card } }, Scene.measure_of(model)) != Map.card_key({ ..model, win, map: { ..model.map, card: map_card2 } }, Scene.measure_of(model)))
		{ map2, map_speed2, map_play2, map_marks2, map_paint2 }
	}

	# The map views' load and tiles for this frame: whether the picture's
	# camera or size moved, whether the map is read again, and the tiles the
	# camera wants (Tiles.plan). The read and the fetches are spawned by the
	# caller.
	tiles_step : { model : Ui.Model, win : { w : F32, h : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, map_drag2 : StateMap.Press, map_shown : Geo.Cam } -> { map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_spawn : Bool, map_gen2 : U64, planning : Bool, tile_plan : Tiles.Plan, template : Str }
	tiles_step = |{ model, win, layout, view2, tick, map_drag2, map_shown }| {
		map_zoomed = (map_shown.mpp - model.map.painted.mpp).abs() > map_shown.mpp * 0.00001
		map_resized = layout.scale != model.ui_scale or win.w != model.win.w or win.h != model.win.h
		map_idle = match map_drag2 {
			Idle => Bool.True
			Held(_) => Bool.False
		}
		# the map loads in a task once the boot load has landed, and again
		# after R; the newest load is the one that lands
		map_spawn = !(model.booting) and (
			match model.map.load {
				Unloaded => Bool.True
				_ => Bool.False
			}
		)
		map_gen2 = if (map_spawn) model.map.gen + 1 else model.map.gen
		# the street map's tiles: while a map mode shows a landed map with
		# something on it, a frame plan_now picks plans the tiles the camera
		# wants (Tiles.plan), starts a task for each one it picks, and reads
		# the TileJSON first when a tile needs the network and no template is
		# known
		tiles_on = Map.is_map(view2) and !(map_unread(model.map.load)) and Map.has_data(model)
		planning = tiles_on and plan_now({ due: model.map.plan_due, was_map: Map.is_map(model.view), resized: map_resized, cam: map_shown, planned: model.map.planned, tick })
		tile_plan =
			if planning {
				want = List.map(Tiles.wanted(Map.cells({ ..model, win }, map_shown)), |c| c.key)
				Tiles.plan(model.map.tiles, want, model.map.source, tick, tile_retry_ticks)
			} else {
				{ slots: model.map.tiles, start: [], ask: Bool.False }
			}
		template = match model.map.source {
			Known(t) => t
			_ => ""
		}
		{ map_zoomed, map_resized, map_idle, map_spawn, map_gen2, planning, tile_plan, template }
	}

	# The map views' camera for this frame: a drag carries it, the wheel
	# zooms at the cursor, a place picked opens on that place, 0 returns to
	# the first place, and a move of the coach panel fits the open place
	# again.
	camera_step : { model : Ui.Model, d : Devices.Snapshot, ctrl : Bool, win : { w : F32, h : F32 }, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, wheel : { x : F32, y : F32 }, map_step : { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }, pane2 : Pane.State, pick : Pick } -> { map_drag2 : StateMap.Press, map_cam2 : Geo.Cam, map_moved2 : Bool, map_place2 : U64, map_shown : Geo.Cam }
	camera_step = |{ model, d, ctrl, win, m, layout, view2, wheel, map_step, pane2, pick }| {
		# the map camera: the wheel zooms at the cursor, a left press that
		# began on the map carries the map with it while held (Map.press_step),
		# a place picked opens the map on it, and 0 returns to the first
		# place's opening view. A session picked frames its own route. A UI
		# resize moves every logical point, so a drag spanning one is not
		# carried.
		map_r = Map.rect(win)
		map_cam0 = Map.cam({ ..model, win })
		on_map = m.x >= map_r.x and m.x <= map_r.x + map_r.w and m.y >= map_r.y and m.y <= map_r.y + map_r.h
		map_drag2 = if (Map.is_map(view2)) map_step.press else Idle
		map_dragged = match (model.map.drag, map_drag2) {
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
		map_cam_z = if (map_zoom != 1.0) Geo.zoom_at(map_cam1, map_r, map_zoom, m.x, m.y) else map_cam1
		# the route of a session picked, framed as a place is
		framed = match pick {
			Session(id) =>
				match List.find_first(model.map.data.routes, |l| l.session.id == id) {
					Ok(l) => Ok({ cam: Geo.opening(l.box, { box: l.box, anchor: (List.first(l.pts)) ?? { x: 0.0, y: 0.0 } }, map_r), place: (List.find_first_index(model.map.data.places, |p| List.contains(p.ids, id))) ?? model.map.place })
					Err(_) => Err(NotFramed)
				}
			_ => Err(NotFramed)
		}
		map_place2 = match (pick, framed) {
			(_, Ok(f)) => f.place
			(Go(i), _) => i
			_ => if (map_fit) 0 else model.map.place
		}
		# the map fits the open place to the views' share again whenever the
		# coach panel opens, closes or moves its split or a place is picked,
		# as 0 fits the first place on request
		picked = match pick {
			Go(_) => Bool.True
			_ => Bool.False
		}
		map_refit = map_fit or picked or Map.refits(model.pane, pane2)
		map_cam2 = match framed {
			Ok(f) => f.cam
			Err(_) => map_cam_z
		}
		on_route = match framed {
			Ok(_) => Bool.True
			Err(_) => Bool.False
		}
		map_moved2 = if (on_route) Bool.True else if (map_refit) Bool.False else model.map.moved or map_did_drag or map_zoom != 1.0
		map_shown = Map.cam({ ..model, win, map: { ..model.map, moved: map_moved2, cam: map_cam2, place: map_place2 } })
		{ map_drag2, map_cam2, map_moved2, map_place2, map_shown }
	}
}

expect UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.001, cy: 20.0, mpp: 2.0 }) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.5, cy: 20.0, mpp: 2.0 })) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.0, cy: 20.0, mpp: 2.5 })) and !(UpdateMap.same_cam(StateMap.unpainted, { cx: 0.0, cy: 0.0, mpp: 1.0 }))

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
	m0 = Gate.empty_model({ w: 980.0, h: 600.0 })
	m = { ..m0, map: { ..m0.map, painted: painted, plan_due: Bool.False, tiles: [{ key: k, state: Fetching, refresh: Done, used: 0 }] } }
	got = Read({ key: k, tile: Mvt.empty, fresh: Bool.True, tried: Bool.True })
	read = UpdateMap.tile_landed(m, got, Untouched, 7)
	miss = UpdateMap.tile_landed(m, Absent({ key: k, tried: Bool.True }), Untouched, 7)
	failed = UpdateMap.tile_landed(m, got, Failed("could not keep a street-map tile: disk I/O error"), 7)
	read.map.painted == StateMap.unpainted and Tiles.drawn(read.map.tiles, k) == Ok(Mvt.empty) and miss.map.painted == painted and List.map(miss.map.tiles, |s| s.state) == [Failed(7)] and read.map.plan_due and miss.map.plan_due
		and failed.map.cache_err == "could not keep a street-map tile: disk I/O error" and Tiles.drawn(failed.map.tiles, k) == Ok(Mvt.empty)
		and (UpdateMap.tile_landed(failed, got, Untouched, 8)).map.cache_err == failed.map.cache_err and (UpdateMap.tile_landed(failed, got, Stored, 8)).map.cache_err == ""
}

# playback alone works the bands out, once a map has landed and only while
# none are built
expect UpdateMap.speed_due(12, Loaded, Unbuilt) and !(UpdateMap.speed_due(12, Loaded, Built({ tick: 3, longest: 60.0 }))) and !(UpdateMap.speed_due(12, Loading, Unbuilt)) and !(UpdateMap.speed_due(12, Unloaded, Unbuilt)) and !(UpdateMap.speed_due(10, Loaded, Unbuilt)) and !(UpdateMap.speed_due(11, Loaded, Unbuilt))

# the clock holds until the bands are built, through the frame after the
# one that built them, and runs from the frame after that
expect !(UpdateMap.speed_ready(Unbuilt, 9)) and !(UpdateMap.speed_ready(Built({ tick: 9, longest: 60.0 }), 9)) and UpdateMap.speed_ready(Built({ tick: 9, longest: 60.0 }), 10)

# the longest route's seconds are read from the routes until the bands are
# built, and kept beside them after
expect {
	m0 = Gate.empty_model({ w: 980.0, h: 600.0 })
	m = { ..m0, map: { ..m0.map, data: Gate.map_fixture } }
	(Map.longest(m) - 600.0).abs() < 0.001 and (Map.longest({ ..m, map: { ..m.map, speed: Built({ tick: 4, longest: 90.0 }) } }) - 90.0).abs() < 0.001
}

# a capture in any map mode waits for the map to land, and one on another
# view does not wait on it
expect List.all([10, 11, 12], |v| !(Captures.view_settled({ view: v, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loading) }))) and Captures.view_settled({ view: 10, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loaded) }) and Captures.view_settled({ view: 0, view_anim: 0, tick: 5, trace_loading: Bool.False, ghost_loading: Bool.False, reloading: Bool.False, map_loading: UpdateMap.map_unread(Loading) })

# With a home and a trip, N goes to the trip in one press, and from the
# trip back home; a click on the trip's segment goes to it; a directive's
# place goes to it and one past the last place goes nowhere; a session
# named by a directive is picked by its route; and with one place N, a
# click on the chip row and a place past the first do nothing.
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	one = { ..base, map: { ..base.map, data: Gate.map_fixture, load: Loaded } }
	pick = |model, press, next, at, place, sess| UpdateMap.place_pick({ model, press, next_key: next, m0: at, asked_place: place, asked_map: sess })
	nowhere = { x: 0.0, y: 0.0 }
	trip_seg = match Map.place_row(m) {
		Ok(r) =>
			match List.get(r.control.segs, 1) {
				Ok(s) => { x: s.box.x + s.box.w / 2.0, y: s.box.y + s.box.h / 2.0 }
				Err(_) => nowhere
			}
		Err(_) => nowhere
	}
	pick(m, Bool.False, Bool.True, nowhere, -1, -1) == Go(1)
		and pick({ ..m, map: { ..m.map, place: 1 } }, Bool.False, Bool.True, nowhere, -1, -1) == Go(0)
		and pick(m, Bool.True, Bool.False, trip_seg, -1, -1) == Go(1)
		and pick(m, Bool.False, Bool.False, nowhere, 1, -1) == Go(1) and pick(m, Bool.False, Bool.False, nowhere, 2, -1) == Keep
		and pick(m, Bool.False, Bool.False, nowhere, -1, 22) == Session(22) and pick(m, Bool.False, Bool.False, nowhere, -1, 99) == Keep
		and pick({ ..m, view: 2 }, Bool.False, Bool.True, nowhere, -1, -1) == Keep
		and pick(one, Bool.False, Bool.True, nowhere, -1, -1) == Keep and pick(one, Bool.True, Bool.False, trip_seg, -1, -1) == Keep and pick(one, Bool.False, Bool.False, nowhere, 1, -1) == Keep
}

# a directive's place or session is refused by name while the map is read,
# past the last place, and for a session with no route; another place
# closes the card, the open one keeps it, and a session opens its own card
# on its route
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	card = Open({ id: 11, at: { x: 0.0, y: 0.0 }, state: Ready })
	UpdateMap.place_refusal(m, 1, 22) == "" and UpdateMap.place_refusal(m, -1, -1) == ""
		and UpdateMap.place_refusal(m, 2, -1) == "place 2 not among the 2 places the map holds"
		and UpdateMap.place_refusal(m, -1, 99) == "map_id 99 has no route on the map"
		and UpdateMap.place_refusal({ ..m, map: { ..m.map, load: Loading } }, 1, 22) == "place 1: the map is still being read; map_id 22: the map is still being read"
		and UpdateMap.card_after(card, Go(1), m) == Closed and UpdateMap.card_after(card, Go(0), m) == card and UpdateMap.card_after(card, Keep, m) == card
		and Map.waiting_on(UpdateMap.card_after(Closed, Session(22), m)) == -1
		and (
			match UpdateMap.card_after(Closed, Session(22), m) {
				Open(o) => o.id == 22 and o.state == Ready and (o.at.x - 4001200.0).abs() < 1.0
				Closed => Bool.False
			}
		)
}

# A tile that lands names the place its towns lie in, once, from the tile
# alone: a city on the trip names the trip, the home keeps the name its
# sports give it. A map that lands again keeps the names while its origin
# holds, and a map with another origin starts unnamed.
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	o = Gate.trip_fixture.origin
	at = { x: o.x + 4001000.0, y: o.y - 300000.0 }
	z = 10
	cell = Tiles.cell_at(at, z)
	key = Tiles.key_of(z, cell.col, cell.row)
	corner = Tiles.nw(z, cell.col, cell.row)
	ux = F64.to_f32_wrap((at.x - corner.x) / Tiles.size(z) * 4096.0)
	uy = F64.to_f32_wrap((corner.y - at.y) / Tiles.size(z) * 4096.0)
	tile = { fills: [], lines: [], names: [{ kind: 0, rank: 1, text: "Tripton", pts: [{ x: ux, y: uy }] }] }
	got = UpdateMap.tile_landed(m, Read({ key, tile, fresh: Bool.True, tried: Bool.True }), Untouched, 7)
	words = MapPlaces.labels(got.map.data.places, got.map.names)
	again = UpdateMap.landed(got.map, Gate.trip_fixture)
	moved = UpdateMap.landed({ ..got.map, tiles: [] }, { ..Gate.trip_fixture, origin: { x: o.x + 1.0, y: o.y } })
	words == ["Ride 3, Oct 20", "Tripton 2, Dec 14"] and again.names == got.map.names and moved.names == [] and again.load == Loaded
}
