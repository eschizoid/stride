import map.Geo
import map.Mvt
import map.Tiles
import rr.Devices
import rr.Draw
import rr.Keys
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

	# The map views' load and tiles for this frame: whether the camera shows
	# a zoom a notch or more from the picture's, whether the window was
	# resized, whether the camera is at rest (no drag held, and the wheel's
	# swipe settled), whether the map is read again, and the tiles the
	# camera wants (Tiles.plan). The read and the fetches are spawned by the
	# caller.
	tiles_step : { model : Ui.Model, win : { w : F32, h : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, map_drag2 : StateMap.Press, map_shown : Geo.Cam, map_swipe2 : { at : U64, notches : F32 } } -> { map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_spawn : Bool, map_gen2 : U64, planning : Bool, tile_plan : Tiles.Plan, template : Str }
	tiles_step = |{ model, win, layout, view2, tick, map_drag2, map_shown, map_swipe2 }| {
		map_zoomed = notch_off(model.map.painted, map_shown)
		map_resized = layout.scale != model.ui_scale or win.w != model.win.w or win.h != model.win.h
		at_rest = settled(map_swipe2, tick)
		map_idle = at_rest and (
			match map_drag2 {
				Idle => Bool.True
				Held(_) => Bool.False
			}
		)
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
		# something on it and the wheel's swipe has settled, a frame plan_now
		# picks plans the tiles the camera wants (Tiles.plan), starts a task
		# for each one it picks, and reads the TileJSON first when a tile
		# needs the network and no template is known
		tiles_on = Map.is_map(view2) and !(map_unread(model.map.load)) and Map.has_data(model)
		planning = tiles_on and at_rest and plan_now({ due: model.map.plan_due, was_map: Map.is_map(model.view), resized: map_resized, cam: map_shown, planned: model.map.planned, tick })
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

	# ── the zoom ───────────────────────────────────────────────────────────
	# A notch is one unit of the wheel's delta: the step a mouse wheel's
	# click reports, and the unit a trackpad reports fractions of. GLFW,
	# which roc-ray's window sits on, reports a mouse wheel's click as one
	# notch on every system; a trackpad on macOS as a tenth of the points
	# the system scrolled by; a touchpad on Windows in 120ths of a notch,
	# and its pinch as the wheel with Control held; and a touchpad on X11 as
	# whole clicks. The window reads the sum of every report since the
	# frame before.
	#
	# A notch zooms the map by `notch_zoom`, and a frame by `notch_zoom`
	# raised to its notches, so a movement zooms by the same factor however
	# the frames cut it, a movement of a few hundredths of a notch zooms by
	# its share, and the same movement back returns to the same picture. No
	# frame zooms more than `frame_notches`, one mouse-wheel click's step,
	# and no swipe more than `swipe_notches`. A swipe is the wheel moving
	# one way with no rest as long as `settle_ticks`, so it holds the
	# momentum a trackpad on macOS reports after the fingers lift, and a
	# flick stops short of the map's limit however long its momentum runs;
	# a turn the other way starts a new swipe at once.
	#
	# Until the wheel has rested for `settle_ticks`, the picture is laid back
	# scaled to the zoom the map shows (Map.picture_box) and repainted only
	# once it is a notch from it, and no tiles are planned, so a swipe
	# repaints no more often than a wheel clicking a notch a frame and asks
	# for the tiles of the zoom it rests at.
	notch_zoom : F32
	notch_zoom = 1.25

	frame_notches : F32
	frame_notches = 1.0

	swipe_notches : F32
	swipe_notches = 10.0

	settle_ticks : U64
	settle_ticks = Frame.ticks_per_second // 10

	# the factor `n` notches zoom by, above 1 closer
	notch_factor : F32 -> F32
	notch_factor = |n| if (n == 0.0) 1.0 else F32.pow(notch_zoom, n)

	# whether the wheel has rested on the map for settle_ticks, or never
	# moved there
	settled : { at : U64, notches : F32 }, U64 -> Bool
	settled = |s, tick| s.at == 0 or tick >= s.at + settle_ticks

	# The notches a frame's wheel delta `y`, positive away from the user,
	# which zooms in, takes on the frame at `tick`, and the swipe after it.
	swipe_step : { at : U64, notches : F32 }, F32, U64 -> { notches : F32, swipe : { at : U64, notches : F32 } }
	swipe_step = |s, y, tick|
		if y == 0.0 {
			{ notches: 0.0, swipe: s }
		} else {
			going = !(settled(s, tick)) and ((y > 0.0 and s.notches >= 0.0) or (y < 0.0 and s.notches <= 0.0))
			base = if (going) s.notches else 0.0
			want = F32.max(0.0 - frame_notches, F32.min(frame_notches, y))
			took = if (want > 0.0) F32.min(want, F32.max(0.0, swipe_notches - base)) else F32.max(want, F32.min(0.0, 0.0 - swipe_notches - base))
			{ notches: took, swipe: { at: U64.max(tick, 1), notches: base + took } }
		}

	# The camera after a frame's wheel delta `y` zooms it at the pointer
	# `at` inside the map's rectangle `r`, the swipe after it, and whether
	# the frame zoomed.
	wheel_step : { cam : Geo.Cam, r : Geo.Rect, swipe : { at : U64, notches : F32 }, y : F32, at : { x : F32, y : F32 }, tick : U64 } -> { cam : Geo.Cam, swipe : { at : U64, notches : F32 }, zoomed : Bool }
	wheel_step = |w| {
		step = swipe_step(w.swipe, w.y, w.tick)
		cam = if (step.notches == 0.0) w.cam else Geo.zoom_at(w.cam, w.r, notch_factor(step.notches), w.at.x, w.at.y)
		{ cam, swipe: step.swipe, zoomed: step.notches != 0.0 }
	}

	# whether a picture painted at one camera is a notch or more from the
	# zoom of another
	notch_off : Geo.Cam, Geo.Cam -> Bool
	notch_off = |painted, shown| painted.mpp >= shown.mpp * notch_zoom * 0.9999 or shown.mpp >= painted.mpp * notch_zoom * 0.9999

	# The map views' camera for this frame: a drag carries it, the wheel
	# zooms at the cursor (wheel_step), `+` and `-` without Control a notch
	# at the map's centre, a place picked opens on that place, 0 returns to
	# the first place, and a move of the coach panel fits the open place
	# again.
	camera_step : { model : Ui.Model, d : Devices.Snapshot, ctrl : Bool, win : { w : F32, h : F32 }, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, wheel : { x : F32, y : F32 }, map_step : { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }, pane2 : Pane.State, pick : Pick } -> { map_drag2 : StateMap.Press, map_cam2 : Geo.Cam, map_moved2 : Bool, map_place2 : U64, map_shown : Geo.Cam, map_swipe2 : { at : U64, notches : F32 } }
	camera_step = |{ model, d, ctrl, win, m, layout, view2, tick, wheel, map_step, pane2, pick }| {
		# the map camera: the wheel zooms at the cursor, whether Control is
		# held or not, `+` (or `=`, the key it shares) and `-` zoom a notch at
		# the map's centre while Control is up, a left press that began on the
		# map carries the map with it while held (Map.press_step), a place
		# picked opens the map on it, and 0 returns to the first place's
		# opening view. A session picked frames its own route. A UI resize
		# moves every logical point, so a drag spanning one is not carried.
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
		map_fit = Map.is_map(view2) and d.is_key_pressed(Key0) and !ctrl
		map_cam1 = match map_dragged {
			Ok(dd) => Geo.pan(map_cam0, dd.dx, dd.dy)
			Err(_) => map_cam0
		}
		wheeled = wheel_step({ cam: map_cam1, r: map_r, swipe: model.map.swipe, y: if (Map.is_map(view2) and on_map) wheel.y else 0.0, at: m, tick })
		key_in = d.is_key_pressed(KeyEqual) or d.is_key_pressed(KeyKpAdd)
		key_out = d.is_key_pressed(KeyMinus) or d.is_key_pressed(KeyKpSubtract)
		key_notches = if (!(Map.is_map(view2)) or ctrl) 0.0 else (if (key_in) 1.0 else 0.0) - (if (key_out) 1.0 else 0.0)
		map_cam_z = if (key_notches != 0.0) Geo.zoom_at(wheeled.cam, map_r, notch_factor(key_notches), map_r.x + map_r.w / 2.0, map_r.y + map_r.h / 2.0) else wheeled.cam
		map_zoomed = wheeled.zoomed or key_notches != 0.0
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
		map_moved2 = if (on_route) Bool.True else if (map_refit) Bool.False else model.map.moved or map_did_drag or map_zoomed
		map_shown = Map.cam({ ..model, win, map: { ..model.map, moved: map_moved2, cam: map_cam2, place: map_place2 } })
		{ map_drag2, map_cam2, map_moved2, map_place2, map_shown, map_swipe2: wheeled.swipe }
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

# The map's frames as the window runs them: a model on the routes with its
# camera moved to `cam`, and one frame's wheel delta at the pointer `at`
# on the tick `tick`, with Control up or held
zoom_model : Geo.Cam -> Ui.Model
zoom_model = |cam| {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	{ ..base, map: { ..base.map, data: Gate.map_fixture, load: Loaded, moved: Bool.True, cam } }
}

zoom_frame : Ui.Model, { y : F32, tick : U64, at : { x : F32, y : F32 }, ctrl : Bool, keys : List(Keys.Key) } -> Ui.Model
zoom_frame = |model, f| {
	d = List.fold(f.keys, Devices.none.with_mouse_wheel({ x: 0.0, y: f.y }), |acc, k| acc.with_key_pressed(k))
	out = UpdateMap.camera_step({ model, d, ctrl: f.ctrl, win: model.win, m: f.at, layout: { scale: model.ui_scale, w: model.win.w, h: model.win.h }, view2: model.view, tick: f.tick, wheel: { x: 0.0, y: f.y }, map_step: { press: Idle, click: Err(NoClick) }, pane2: model.pane, pick: Keep })
	{ ..model, map: { ..model.map, cam: out.map_cam2, moved: out.map_moved2, swipe: out.map_swipe2 } }
}

# every camera a run of frames passes through, one frame a tick from
# tick 100, the pointer held at `at`
zoom_run : Ui.Model, List(F32), { x : F32, y : F32 } -> List(Ui.Model)
zoom_run = |model, ys, at|
	List.fold(
		ys,
		[model],
		|acc, y| {
			last = (List.last(acc)) ?? model
			List.append(acc, zoom_frame(last, { y, tick: 100 + List.len(acc), at, ctrl: Bool.False, keys: [] }))
		},
	)

# A slow two-finger swipe on a macOS trackpad, half a point a report and a
# report a frame, which GLFW scales to five hundredths of a notch: every
# frame zooms a little closer, the twenty together exactly one notch, and
# the place under the pointer stays under it through every frame
expect {
	at = { x: 700.0, y: 200.0 }
	m = zoom_model({ cx: -9753000.0, cy: 5142000.0, mpp: 40.0 })
	r = Map.rect(m.win)
	under = Geo.to_world(m.map.cam, r, at.x, at.y)
	run = zoom_run(m, List.repeat(0.05, 20), at)
	cams = List.map(run, |x| x.map.cam)
	pairs = List.map_with_index(List.drop_first(cams, 1), |c, i| { was: (List.get(cams, i)) ?? c, now: c })
	end = (List.last(cams)) ?? m.map.cam
	List.all(pairs, |p| p.now.mpp < p.was.mpp and p.was.mpp < p.now.mpp * 1.02)
		and List.all(
			cams,
			|c| {
				s = Geo.to_screen(c, r, under)
				(s.x - at.x).abs() < 0.05 and (s.y - at.y).abs() < 0.05
			},
		)
		and (end.mpp * 1.25 - 40.0).abs() < 40.0 * 0.001
}

# A flick on a macOS trackpad: four frames of the fingers' fast movement,
# then the momentum the system reports after they lift, falling by a
# thirtieth a frame for two seconds. No frame zooms more than one notch,
# the flick stops at swipe_notches far short of the closest zoom, and once
# the wheel has rested settle_ticks the next swipe zooms again
expect {
	at = { x: 490.0, y: 300.0 }
	m = zoom_model({ cx: -9753000.0, cy: 5142000.0, mpp: 1000.0 })
	flick = List.concat([3.0, 8.0, 12.0, 9.0], List.map_with_index(List.repeat(0.0, 120), |_, i| 6.0 * F32.pow(0.967, U64.to_f32(i))))
	run = zoom_run(m, flick, at)
	cams = List.map(run, |x| x.map.cam)
	pairs = List.map_with_index(List.drop_first(cams, 1), |c, i| { was: (List.get(cams, i)) ?? c, now: c })
	last = (List.last(run)) ?? m
	end = last.map.cam
	rested = zoom_frame(last, { y: 1.0, tick: 100 + List.len(run) + UpdateMap.settle_ticks, at, ctrl: Bool.False, keys: [] })
	List.all(pairs, |p| p.was.mpp <= p.now.mpp * 1.25 * 1.0001)
		and (end.mpp * F32.pow(1.25, UpdateMap.swipe_notches) - 1000.0).abs() < 1000.0 * 0.001
		and end.mpp > Geo.min_mpp * 100.0
		and (rested.map.cam.mpp * 1.25 - end.mpp).abs() < end.mpp * 0.0001
}

# One notch of a mouse wheel zooms by the step it always has, 1.25 in and
# 0.8 out, at the pointer, to the bit; four notches in four frames are four
# such steps
expect {
	at = { x: 300.0, y: 400.0 }
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = zoom_model(c)
	r = Map.rect(m.win)
	tick = 100
	one_in = zoom_frame(m, { y: 1.0, tick, at, ctrl: Bool.False, keys: [] })
	one_out = zoom_frame(m, { y: -1.0, tick, at, ctrl: Bool.False, keys: [] })
	four = zoom_run(m, [1.0, 1.0, 1.0, 1.0], at)
	steps = List.fold([1, 2, 3, 4], c, |acc, _| Geo.zoom_at(acc, r, 1.25, at.x, at.y))
	one_in.map.cam == Geo.zoom_at(c, r, 1.25, at.x, at.y) and one_out.map.cam == Geo.zoom_at(c, r, 0.8, at.x, at.y)
		and ((List.last(four)) ?? m).map.cam == steps
		and UpdateMap.notch_factor(1.0) == 1.25 and UpdateMap.notch_factor(-1.0) == 0.8
}

# a swipe in and the same swipe back return to the same picture, and the
# way in zooms by its notches' sum, however the frames cut it
expect {
	at = { x: 200.0, y: 450.0 }
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = zoom_model(c)
	way_in = [0.05, 0.3, 0.7, 0.2, 0.08]
	inward = zoom_run(m, way_in, at)
	mid = ((List.last(inward)) ?? m).map.cam
	back = zoom_run((List.last(inward)) ?? m, [-0.08, -0.2, -0.7, -0.3, -0.05], at)
	end = ((List.last(back)) ?? m).map.cam
	(mid.mpp * F32.pow(1.25, 1.33) - 40.0).abs() < 40.0 * 0.001
		and (end.mpp - 40.0).abs() < 40.0 * 0.0005 and (end.cx - c.cx).abs() < 40.0 * 0.05 and (end.cy - c.cy).abs() < 40.0 * 0.05
}

# `+` (the `=` key, or the keypad's) and `-` zoom a notch at the map's
# centre while Control is up and leave the map alone with it held, the
# text size's chord; off the map they do nothing. The wheel with Control
# held, a pinch on a Windows touchpad, zooms by its size at the pointer
expect {
	at = { x: 300.0, y: 200.0 }
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = zoom_model(c)
	r = Map.rect(m.win)
	mid = { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }
	key = |model, k, ctrl| (zoom_frame(model, { y: 0.0, tick: 100, at, ctrl, keys: [k] })).map.cam
	pinch = zoom_frame(m, { y: 0.4, tick: 100, at, ctrl: Bool.True, keys: [] })
	key(m, KeyEqual, Bool.False) == Geo.zoom_at(c, r, 1.25, mid.x, mid.y) and key(m, KeyKpAdd, Bool.False) == Geo.zoom_at(c, r, 1.25, mid.x, mid.y)
		and key(m, KeyMinus, Bool.False) == Geo.zoom_at(c, r, 0.8, mid.x, mid.y) and key(m, KeyKpSubtract, Bool.False) == Geo.zoom_at(c, r, 0.8, mid.x, mid.y)
		and key(m, KeyEqual, Bool.True) == c and key(m, KeyMinus, Bool.True) == c
		and key({ ..m, view: 2 }, KeyEqual, Bool.False) == c
		and (pinch.map.cam.mpp * F32.pow(1.25, 0.4) - 40.0).abs() < 40.0 * 0.001
}

# Mid-swipe the picture is repainted only once the zoom is a notch from
# it, and no tiles are planned; once the wheel has rested settle_ticks the
# map is at rest, so the picture is repainted at the zoom it rests at and
# its tiles are planned
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m0 = zoom_model(c)
	m = { ..m0, map: { ..m0.map, painted: c, planned: { cam: c, tick: 90 }, plan_due: Bool.False } }
	step = |shown, swipe, tick| UpdateMap.tiles_step({ model: m, win: m.win, layout: { scale: m.ui_scale, w: m.win.w, h: m.win.h }, view2: 10, tick, map_drag2: Idle, map_shown: shown, map_swipe2: swipe })
	part = { ..c, mpp: 40.0 / F32.pow(1.25, 0.6) }
	notch = { ..c, mpp: 40.0 / 1.25 }
	swiping = { at: 100, notches: 0.6 }
	mid = step(part, swiping, 101)
	whole = step(notch, swiping, 101)
	rest = step(part, swiping, 100 + UpdateMap.settle_ticks)
	!(mid.map_zoomed) and !(mid.map_idle) and !(mid.planning)
		and whole.map_zoomed and !(whole.planning)
		and !(rest.map_zoomed) and rest.map_idle and rest.planning
		and UpdateMap.settled({ at: 0, notches: 0.0 }, 3)
}
