import map.Geo
import map.Mvt
import map.Tiles
import rr.Devices
import rr.Draw
import rr.Shader
import Db
import Frame
import Map
import MapPicker
import MapPlaces
import Notch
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
	# again. One that brings a tile asks for the picture to be repainted
	# (sharpen_due), so the view sharpens as the tiles arrive; one that
	# brings none leaves the picture as it is. A store that failed is named
	# on the map until a later store succeeds, so a cache that cannot be
	# written shows rather than being fetched into again and again.
	tile_landed : Ui.Model, Tiles.Answer, CacheWrite, U64 -> Ui.Model
	tile_landed = |m0, ans, cache, tick| {
		m = match cache {
			Untouched => m0
			Stored => { ..m0, map: { ..m0.map, cache_err: "" } }
			Failed(e) => { ..m0, map: { ..m0.map, cache_err: e } }
		}
		match ans {
			Read(r) => { ..m, map: { ..m.map, tiles: Tiles.land(m.map.tiles, ans, tick), sharpen: Bool.True, plan_due: Bool.True, names: MapPlaces.merge(m.map.names, MapPlaces.found(m.map.data.places, m.map.data.origin, r.key, r.tile)), naming: naming_after(m.map.naming, ans) } }
			Absent(_) => { ..m, map: { ..m.map, tiles: Tiles.land(m.map.tiles, ans, tick), plan_due: Bool.True, naming: naming_after(m.map.naming, ans) } }
		}
	}

	# What a tile task brings back: a tile's bytes, which the frames then
	# decode, or word that it has none to give.
	Fetched : [Bytes(StateMap.Raw), Missing({ key : Tiles.Key, tried : Bool })]

	# A task's answer lands: a tile with none lands as it always has, and a
	# tile's bytes wait for the frames to decode them.
	tile_fetched : Ui.Model, Fetched, U64 -> Ui.Model
	tile_fetched = |m, got, tick|
		match got {
			Missing(a) => tile_landed(m, Absent(a), Untouched, tick)
			Bytes(raw) => { ..m, map: { ..m.map, decode: { ..m.map.decode, queue: List.append(m.map.decode.queue, raw) } } }
		}

	# how a write to the cache went, named on the map until a store succeeds
	cache_landed : Ui.Model, CacheWrite -> Ui.Model
	cache_landed = |m, cache|
		match cache {
			Untouched => m
			Stored => { ..m, map: { ..m.map, cache_err: "" } }
			Failed(e) => { ..m, map: { ..m.map, cache_err: e } }
		}

	# The frame's decode, taken out of the model while the frame steps it,
	# so the lists a decode gathers are held in one place and each step adds
	# to them where they lie: the model, its decode resting, and the tile
	# being read.
	Decoder : { model : Ui.Model, now : StateMap.Now }

	taken : Ui.Model -> Decoder
	taken = |model| {
		now = model.map.decode.now
		{ model: with_now(model, Resting), now }
	}

	put : Decoder -> Ui.Model
	put = |t| with_now(t.model, t.now)

	with_now : Ui.Model, StateMap.Now -> Ui.Model
	with_now = |m, now| { ..m, map: { ..m.map, decode: { ..m.map.decode, now } } }

	# whether a tile is waiting to be decoded or being read
	waiting : Ui.Model -> Bool
	waiting = |model| decoding({ model, now: model.map.decode.now })

	decoding : Decoder -> Bool
	decoding = |t|
		match t.now {
			Reading(_) => Bool.True
			Resting => !(List.is_empty(t.model.map.decode.queue))
		}

	# One step of the window's one decode, which the frame repeats while its
	# share of the frame lasts: the next step of the tile being read, or,
	# once it is read, its end (decoded), or, with none being read, the
	# start of the waiting tile the view wants first (decode_order), the
	# waiting tiles no view wants any more dropped first, so a place left
	# behind holds up none of the tasks the next one needs.
	decode_once : Decoder, U64 -> Decoder
	decode_once = |t, tick|
		match t.now {
			Reading(r) =>
				if Mvt.finished(r.d) {
					decoded(t.model, r, tick)
				} else {
					{ model: t.model, now: Reading({ ..r, d: Mvt.step(r.d) }) }
				}
			Resting => {
				m = unwanted_dropped(t.model, tick)
				i = decode_order(m)
				match List.get(m.map.decode.queue, i) {
					Ok(raw) => {
						m2 = { ..m, map: { ..m.map, decode: { ..m.map.decode, queue: List.drop_at(m.map.decode.queue, i) } } }
						match Mvt.start(raw.bytes) {
							Ok(d) => { model: m2, now: Reading({ key: raw.key, fresh: raw.fresh, tried: raw.tried, from: raw.from, d }) }
							Err(_) => { model: tile_landed(m2, Absent({ key: raw.key, tried: Bool.True }), Untouched, tick), now: Resting }
						}
					}
					Err(_) => { model: m, now: Resting }
				}
			}
		}

	# A decode that has ended. A tile that decoded lands drawn, and one from
	# the network is kept in the cache. One from the network that did not
	# decode is never kept: the copy the cache held, if any, is decoded in
	# its place, and without one the tile lands as the network having none.
	# A copy from the cache that did not decode is forgotten, and the tile
	# waits to be fetched again.
	decoded : Ui.Model, { key : Tiles.Key, fresh : Bool, tried : Bool, from : StateMap.Origin, d : Mvt.Decoding }, U64 -> Decoder
	decoded = |m, r, tick| {
		keep = |model, job| { ..model, map: { ..model.map, decode: { ..model.map.decode, keep: List.append(model.map.decode.keep, job) } } }
		match Mvt.tile(r.d) {
			Ok(tile) => {
				drawn = tile_landed(m, Read({ key: r.key, tile, fresh: r.fresh, tried: r.tried }), Untouched, tick)
				match r.from {
					Network(n) => { model: keep(drawn, Store({ key: r.key, build: n.build, bytes: r.d.bytes })), now: Resting }
					Cache => { model: drawn, now: Resting }
				}
			}
			Err(_) =>
				match r.from {
					Network(n) =>
						match n.copy {
							Ok(copy) =>
								match Mvt.start(copy) {
									Ok(d) => { model: m, now: Reading({ key: r.key, fresh: Bool.False, tried: Bool.True, from: Cache, d }) }
									Err(_) => { model: tile_landed(keep(m, Forget(r.key)), Absent({ key: r.key, tried: Bool.True }), Untouched, tick), now: Resting }
								}
							Err(_) => { model: tile_landed(m, Absent({ key: r.key, tried: Bool.True }), Untouched, tick), now: Resting }
						}
					Cache => { model: tile_landed(keep(m, Forget(r.key)), Absent({ key: r.key, tried: Bool.False }), Untouched, tick), now: Resting }
				}
		}
	}

	# what the cache is to do, handed to the tasks that do it, and the model
	# with nothing left to do
	jobs_sent : Ui.Model -> Ui.Model
	jobs_sent = |m| { ..m, map: { ..m.map, decode: { ..m.map.decode, keep: [] } } }

	# every tile a view wants now: the map's own and the coarse ones over it,
	# the map with the open list of places, and the naming the list asked for
	wanted_now : Ui.Model, U64 -> List(Tiles.Key)
	wanted_now = |model, tick| {
		view = List.map(Tiles.wanted(Map.cells_near(model, Map.rest_cam(model))), |c| c.key)
		picker = match Map.picker_panel(model) {
			Ok(p) => MapPicker.wanted(model, p, tick)
			Err(_) => []
		}
		List.join([view, picker, model.map.naming.keys])
	}

	# the waiting tiles no view wants, dropped with their slots, so they no
	# longer count as on their way and are asked for again if a view wants
	# them once more
	unwanted_dropped : Ui.Model, U64 -> Ui.Model
	unwanted_dropped = |m, tick| {
		want = wanted_now(m, tick)
		gone = List.keep_if(m.map.decode.queue, |raw| !(List.contains(want, raw.key)))
		if List.is_empty(gone) {
			m
		} else {
			keys = List.map(gone, |raw| raw.key)
			{ ..m, map: { ..m.map, tiles: List.drop_if(m.map.tiles, |s| List.contains(keys, s.key)), decode: { ..m.map.decode, queue: List.drop_if(m.map.decode.queue, |raw| List.contains(keys, raw.key)) } } }
		}
	}

	# The waiting tile decoded next: the first the view asks for (the coarse
	# tiles over it, then its own nearest the pointer or its middle,
	# Map.cells_near), else the first to come.
	decode_order : Ui.Model -> U64
	decode_order = |model| {
		want = List.map(Tiles.wanted(Map.cells_near(model, Map.rest_cam(model))), |c| c.key)
		rank = |raw| (List.find_first_index(want, |k| k == raw.key)) ?? List.len(want)
		ranked = List.map_with_index(model.map.decode.queue, |raw, i| { i, r: rank(raw) })
		(List.fold(ranked, { i: 0, r: List.len(want) + 1 }, |best, x| if (x.r < best.r) x else best)).i
	}

	# Whether the tiles that have landed since the picture was painted
	# repaint it now: once no tile of the view is still on its way, or once
	# the picture is sharpen_ticks old, so a view whose tiles land one after
	# another sharpens a few times a second rather than once for each tile.
	sharpen_due : Ui.Model, U64 -> Bool
	sharpen_due = |model, tick| model.map.sharpen and (!(Map.fetching(model)) or tick - U64.min(tick, model.map.paint_tick) >= sharpen_ticks)

	sharpen_ticks : U64
	sharpen_ticks = Frame.ticks_per_second / 4

	# What the frame's input presses: a key, a button or a turn of the wheel
	# (other), or only + or - with Control up, the zoom keys (zoom).
	Presses : { other : Bool, zoom : Bool }

	presses : Devices.Snapshot, Bool -> Presses
	presses = |d, ctrl| {
		zoom_key = |k| !ctrl and (k == KeyEqual or k == KeyMinus or k == KeyKpAdd or k == KeyKpSubtract)
		keyed = List.keep_oks(
			d.events,
			|e|
				match e {
					KeyPressed(k) => Ok(k)
					_ => Err(NotAKey)
				},
		)
		pointed = d.mouse.is_button_pressed(Left) or d.mouse.is_button_pressed(Right) or (d.mouse.wheel_delta()).y != 0.0 or (d.mouse.wheel_delta()).x != 0.0 or List.any(
			d.events,
			|e|
				match e {
					ButtonPressed(_, _) => Bool.True
					Wheel(_) => Bool.True
					_ => Bool.False
				},
		)
		zoomed = List.any(keyed, zoom_key) or List.any([KeyEqual, KeyMinus, KeyKpAdd, KeyKpSubtract], |k| zoom_key(k) and d.is_key_pressed(k))
		{ other: pointed or List.any(keyed, |k| !(zoom_key(k))), zoom: zoomed }
	}

	# A glide lands at once on any press but the zoom keys, and when
	# `forced`, as a directive from the bus or a capture waiting is, so the
	# press acts on the view the glide was going to and a capture or a
	# directive reads the view at rest. + and - land a fade, so they zoom the
	# place the fade was going to, and leave a slide running, which they
	# then take on from the camera on screen (camera_step). `landed` says
	# whether a glide landed.
	lands : Ui.Model, Presses, Bool -> { model : Ui.Model, landed : Bool }
	lands = |model, p, forced|
		match model.map.glide {
			Gliding(g) if forced or p.other or (p.zoom and g.how == Fade) => { model: { ..model, map: { ..model.map, glide: Still } }, landed: Bool.True }
			_ => { model, landed: Bool.False }
		}

	# Whether a picture painted at one camera covers the view at another:
	# less than a notch apart in scale, and its middle within a tenth of the
	# map's width and height, so laying it back leaves no strip of ground a
	# glide would show.
	covers : Geo.Cam, Geo.Cam, Geo.Rect -> Bool
	covers = |painted, shown, r| {
		wide = F32.max(painted.mpp, shown.mpp)
		!(notch_off(painted, shown)) and (painted.cx - shown.cx).abs() <= r.w * wide / 10.0 and (painted.cy - shown.cy).abs() <= r.h * wide / 10.0
	}

	# whether this frame may start a glide: never for a still window, a
	# directive or a capture waiting, which land at once
	glides_on : { still : Bool, directive : Bool, capture : Bool } -> Bool
	glides_on = |w| !(w.still) and !(w.directive) and !(w.capture)

	# Whether the picture is painted in a frame where a glide lands or
	# starts: whenever it no longer covers the camera on screen
	# (covers), so a glide never starts from, or lands on, a picture
	# of somewhere else, whatever the button is doing.
	jump_paints : { landed : Bool, glide : StateMap.Glide, tick : U64, painted : Geo.Cam, shown : Geo.Cam, r : Geo.Rect } -> Bool
	jump_paints = |j| {
		started = match j.glide {
			Gliding(g) => g.at == j.tick
			Still => Bool.False
		}
		(j.landed or started) and !(covers(j.painted, j.shown, j.r))
	}

	# The newest load's map lands and is repainted, its playback bands and
	# markers built again, and a map marked stale while it was read is read
	# once more (StateMap.load_on_landing). The places are named again from
	# every tile the window holds; the names found before, and the naming
	# the list of places asked for, are kept while the routes keep their
	# origin, the point every cell is counted from.
	landed : StateMap.State, Db.MapData -> StateMap.State
	landed = |s, data| {
		same = data.origin == s.data.origin
		kept = if (same) s.names else []
		{ ..s, naming: if (same) s.naming else { asked: [], keys: [] }, data, speed: Unbuilt, marks: Stale, load: StateMap.load_on_landing(s.stale), stale: Bool.False, painted: StateMap.unpainted, plan_due: Bool.True, names: MapPlaces.from_slots(data.places, data.origin, s.tiles, kept) }
	}

	# ── the places ─────────────────────────────────────────────────────────
	# What opens another place this frame: nothing; a place by its index,
	# from a directive's place, the list of places, a click on its segment
	# or N, which steps to the next; or the session a directive's map_id
	# names, whose route the map then frames, its place open and its card
	# up. A directive's choice goes first, then the list's, then the click,
	# then the key, each judged against the view the athlete was looking at:
	# `press` is a left press this frame, `next_key` N with no Control held,
	# and `listed` the place the list opened, -1 for none.
	Pick : [Keep, Go(U64), Session(I64)]

	place_pick : { model : Ui.Model, press : Bool, next_key : Bool, m0 : { x : F32, y : F32 }, asked_place : I64, asked_map : I64, listed : I64 } -> Pick
	place_pick = |{ model, press, next_key, m0, asked_place, asked_map, listed }| {
		on = Map.is_map(model.view)
		n = List.len(model.map.data.places)
		clicked = if (on and press) Map.place_at(model, m0.x, m0.y) else -1
		if asked_map >= 0 and List.any(model.map.data.routes, |l| l.session.id == asked_map) {
			Session(asked_map)
		} else if asked_place >= 0 and asked_place < U64.to_i64_wrap(U64.max(n, 1)) {
			Go(I64.to_u64_wrap(asked_place))
		} else if listed >= 0 and listed < U64.to_i64_wrap(n) {
			Go(I64.to_u64_wrap(listed))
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

	# where a press this frame happened, from its event, else the frame's
	# pointer; `views` is false for a press beside the open coach panel
	press_at : { x : F32, y : F32 }, { pressed : Try({ x : F32, y : F32 }, [NoPress, OffViews]), released : Try({ x : F32, y : F32 }, [NoRelease, OffViews]) } -> { at : { x : F32, y : F32 }, views : Bool }
	press_at = |m0, clicks|
		match clicks.pressed {
			Ok(at) => { at, views: Bool.True }
			Err(OffViews) => { at: m0, views: Bool.False }
			Err(NoPress) => { at: m0, views: Bool.True }
		}

	# The map views' press for this frame and the card it opens or closes;
	# `map_landed` is the session whose picker row landed this frame, -1 for
	# none.
	press_step : { model : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, m0 : { x : F32, y : F32 }, clicks : { pressed : Try({ x : F32, y : F32 }, [NoPress, OffViews]), released : Try({ x : F32, y : F32 }, [NoRelease, OffViews]) }, map_landed : I64 } -> { map_step : { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }, map_act : { card : StateMap.Card, open : I64 }, map_listed : Bool, map_open : I64, map_card2 : StateMap.Card }
	press_step = |{ model, d, win, m0, clicks, map_landed }| {
		# the map's press and what it does to the card (Map.press_step,
		# Map.act), judged against the view the athlete was looking at. A
		# session the picker holds opens on the trace this frame; one it
		# lacks has its picker row read first, and opens in the frame that
		# row lands in, while its card still waits on it. A press is judged
		# where it happened (press_at), and a press beside the open coach
		# panel never reaches the map.
		p = press_at(m0, clicks)
		map_step = if (Map.is_map(model.view)) (Map.press_step(model.map.drag, { down: d.mouse.is_button_down(Left), pressed: d.mouse.is_button_pressed(Left), on_map: p.views and Map.on_map({ ..model, win }, p.at.x, p.at.y) and !(Map.list_open(model)), x: p.at.x, y: p.at.y, release: clicks.released })) else { press: Idle, click: Err(NoClick) }
		map_act = Map.act({ ..model, win }, map_step.click, { enter: d.is_key_pressed(KeyEnter) or d.is_key_pressed(KeyKpEnter), esc: d.is_key_pressed(KeyEscape) }, Scene.measure_of(model))
		map_listed = map_act.open >= 0 and List.any(model.trace.ids, |e| e.id == map_act.open)
		map_open = if (map_listed) map_act.open else if (Map.is_map(model.view) and map_landed >= 0 and map_landed == Map.waiting_on(model.map.card)) map_landed else -1
		map_card2 = if (map_open >= 0) (Map.with_state(map_act.card, Ready)) else if (map_act.open >= 0) (Map.with_state(map_act.card, Opening)) else map_act.card
		{ map_step, map_act, map_listed, map_open, map_card2 }
	}

	# What the map views draw this frame once the picture and heat's
	# texture are known: playback's speed bands, clock and markers, and
	# whether the picture is repainted.
	paint_step : { model : Ui.Model, model0 : Ui.Model, d : Devices.Snapshot, win : { w : F32, h : F32 }, view2 : U8, tick : U64, map_heat2 : [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })], map_fresh : Bool, map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_rests : Bool, map_jumped : Bool, map_shown : Geo.Cam, map_card2 : StateMap.Card } -> { map2 : Db.MapData, map_speed2 : [Unbuilt, Built({ tick : U64, longest : F32 })], map_play2 : { secs : F32, paused : Bool }, map_marks2 : Motion.Marks, map_paint2 : Bool }
	paint_step = |{ model, model0, d, win, view2, tick, map_heat2, map_fresh, map_zoomed, map_resized, map_idle, map_rests, map_jumped, map_shown, map_card2 }| {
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
		map_paint2 = Map.is_map(view2) and (speed_now or map_fresh or map_heat_fresh or view2 != model.map.painted_view or map_zoomed or map_resized or map_jumped or (map_rests and sharpen_due(model, tick)) or (map_idle and !(same_cam(map_shown, model.map.painted))) or Map.card_key({ ..model, win, map: { ..model.map, card: model0.map.card } }, Scene.measure_of(model)) != Map.card_key({ ..model, win, map: { ..model.map, card: map_card2 } }, Scene.measure_of(model)))
		{ map2, map_speed2, map_play2, map_marks2, map_paint2 }
	}

	# The map views' load and tiles for this frame: whether the camera on
	# screen shows a zoom a notch or more from the picture's, whether the
	# window was resized, whether the camera is at rest (no drag held, the
	# wheel's swipe settled, and the picture free to be painted, map_rests,
	# which it is not part way through a slide), whether the map is read
	# again, and the tiles the view the camera rests at wants (Tiles.plan),
	# so a glide asks for the tiles of where it goes as it starts. The read
	# and the fetches are spawned by the caller.
	tiles_step : { model : Ui.Model, win : { w : F32, h : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, map_drag2 : StateMap.Press, map_shown : Geo.Cam, map_rest : Geo.Cam, map_rests : Bool, map_swipe2 : Notch.Swipe } -> { map_zoomed : Bool, map_resized : Bool, map_idle : Bool, map_spawn : Bool, map_gen2 : U64, planning : Bool, tile_plan : Tiles.Plan, template : Str }
	tiles_step = |{ model, win, layout, view2, tick, map_drag2, map_shown, map_rest, map_rests, map_swipe2 }| {
		map_zoomed = notch_off(model.map.painted, map_shown)
		map_resized = layout.scale != model.ui_scale or win.w != model.win.w or win.h != model.win.h
		at_rest = Notch.settled(map_swipe2, tick)
		map_idle = at_rest and map_rests and (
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
		# picks plans the tiles the camera wants and after them the first few
		# naming tiles the list of places asked for (Tiles.plan), starts a task
		# for each one it picks, and reads the TileJSON first when a tile needs
		# the network and no template is known
		tiles_on = Map.is_map(view2) and !(map_unread(model.map.load)) and Map.has_data(model)
		# the map with the open list of places wants the tiles of its view at
		# rest, after the view's own and before the naming, and has them planned
		# as soon as one is missing (MapPicker.wanted)
		picker_want = match Map.picker_panel({ ..model, win }) {
			Ok(p) => MapPicker.wanted({ ..model, win }, p, tick)
			Err(_) => []
		}
		picker_due = List.any(picker_want, |k| !(List.any(model.map.tiles, |s| s.key == k)))
		planning = tiles_on and at_rest and (picker_due or plan_now({ due: model.map.plan_due, was_map: Map.is_map(model.view), resized: map_resized, cam: map_rest, planned: model.map.planned, tick }))
		tile_plan =
			if planning {
				view_want = List.concat(List.map(Tiles.wanted(Map.cells_near({ ..model, win }, map_rest)), |c| c.key), List.drop_if(picker_want, |k| List.contains(List.map(Map.cells({ ..model, win }, map_rest), |c| c.key), k)))
				want = List.concat(view_want, List.take_first(List.drop_if(model.map.naming.keys, |k| List.contains(view_want, k)), naming_batch))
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
	# The wheel zooms the map as the window reads every zoom (Notch.zoom): a
	# notch by `notch_zoom`, a frame by `notch_zoom` raised to its notches,
	# no frame more than a notch and no swipe more than Notch.swipe_notches.
	#
	# Until the wheel has rested for Notch.settle_ticks, the picture is laid
	# back scaled to the zoom the map shows (Map.picture_box) and repainted
	# only once it is a notch from it, and no tiles are planned, so a swipe
	# repaints no more often than a wheel clicking a notch a frame and asks
	# for the tiles of the zoom it rests at.
	notch_zoom : F32
	notch_zoom = 1.25

	# the factor `n` notches zoom the map by, above 1 closer
	notch_factor : F32 -> F32
	notch_factor = |n| Notch.factor(notch_zoom, n)

	# The camera after a frame's wheel delta `y` zooms it at the pointer
	# `at` inside the map's rectangle `r`, the swipe after it, and whether
	# the frame zoomed.
	wheel_step : { cam : Geo.Cam, r : Geo.Rect, swipe : Notch.Swipe, y : F32, at : { x : F32, y : F32 }, tick : U64 } -> { cam : Geo.Cam, swipe : Notch.Swipe, zoomed : Bool }
	wheel_step = |w| {
		step = Notch.zoom(w.swipe, w.y, w.tick)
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
	# again. Each is worked from the camera the map rests at, and comes back
	# as the camera it rests at now (map_cam2, map_rest), the glide on its
	# way there (map_glide2) and the camera on screen (map_shown).
	camera_step : { model : Ui.Model, d : Devices.Snapshot, ctrl : Bool, win : { w : F32, h : F32 }, m : { x : F32, y : F32 }, layout : { scale : F32, w : F32, h : F32 }, view2 : U8, tick : U64, wheel : { x : F32, y : F32 }, map_step : { press : StateMap.Press, click : Try(Geo.Pt, [NoClick]) }, pane2 : Pane.State, pick : Pick, glides : Bool } -> { map_drag2 : StateMap.Press, map_cam2 : Geo.Cam, map_moved2 : Bool, map_place2 : U64, map_shown : Geo.Cam, map_rest : Geo.Cam, map_glide2 : StateMap.Glide, map_swipe2 : Notch.Swipe }
	camera_step = |{ model, d, ctrl, win, m, layout, view2, tick, wheel, map_step, pane2, pick, glides }| {
		# the map camera: the wheel zooms at the cursor, whether Control is
		# held or not, except while the list of places is open, whose rows it
		# scrolls instead; `+` (or `=`, the key it shares) and `-` zoom a notch
		# at the map's centre while Control is up, a left press that began on
		# the map carries the map with it while held (Map.press_step), a place
		# picked opens the map on it, and 0 returns to the first place's
		# opening view. A session picked frames its own route. A UI resize
		# moves every logical point, so a drag spanning one is not carried.
		map_r = Map.rect_of({ ..model, win })
		map_cam0 = Map.rest_cam({ ..model, win })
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
		wheeled = wheel_step({ cam: map_cam1, r: map_r, swipe: model.map.swipe, y: if (Map.is_map(view2) and on_map and !(Map.list_open(model))) wheel.y else 0.0, at: m, tick })
		key_in = d.is_key_pressed(KeyEqual) or d.is_key_pressed(KeyKpAdd)
		key_out = d.is_key_pressed(KeyMinus) or d.is_key_pressed(KeyKpSubtract)
		key_notches = if (!(Map.is_map(view2)) or ctrl) 0.0 else (if (key_in) 1.0 else 0.0) - (if (key_out) 1.0 else 0.0)
		map_cam_z = if (key_notches != 0.0) Geo.zoom_at(wheeled.cam, map_r, notch_factor(key_notches), map_r.x + map_r.w / 2.0, map_r.y + map_r.h / 2.0) else wheeled.cam
		map_zoomed = wheeled.zoomed or key_notches != 0.0
		# the route of a session picked, framed as a place is
		framed = match pick {
			Session(id) =>
				match List.find_first(model.map.data.routes, |l| l.session.id == id) {
					Ok(l) => Ok({ cam: Geo.opening(l.box, { box: l.box, anchor: (List.first(l.pts)) ?? { x: 0.0, y: 0.0 } }, Map.fit_rect_of(model)), place: (List.find_first_index(model.map.data.places, |p| List.contains(p.ids, id))) ?? model.map.place })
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
		map_rest = Map.rest_cam({ ..model, win, map: { ..model.map, moved: map_moved2, cam: map_cam2, place: map_place2 } })
		# a change of place, 0, + and - glide from the camera on screen to
		# where the map then rests (Map.glide_how; + and - always slide, since
		# quick presses carry the target on past what one of them would, and a
		# fade would dim the map under the hand), unless `glides` is off, as it
		# is for a directive, a capture and a still window, which land at
		# once; a glide that has run its time lands
		on_screen = Map.cam({ ..model, win, tick })
		glided = map_fit or picked or key_notches != 0.0
		stepped = key_notches != 0.0 and !(map_fit) and !(picked)
		how = if (stepped) Slide else Map.glide_how(on_screen, map_rest, map_r)
		map_glide2 =
			if glided and glides and !(same_cam(on_screen, map_rest)) {
				Gliding({ from: on_screen, at: tick, ms: Map.glide_ms, how })
			} else if glided or !(Map.gliding(model.map.glide, tick)) {
				Still
			} else {
				model.map.glide
			}
		map_shown = Map.glide_cam(map_rest, map_glide2, tick)
		{ map_drag2, map_cam2, map_moved2, map_place2, map_shown, map_rest, map_glide2, map_swipe2: wheeled.swipe }
	}

	# the naming tiles a plan asks for beside the view's: a few at a time,
	# never more than the tasks that run at once, so the view's own tiles go
	# first and the window holds no more tiles than its budget for long
	naming_batch : U64
	naming_batch = Tiles.max_running

	# a naming tile is no longer on its way once its answer lands: read, or
	# missing after the network was tried
	naming_after : StateMap.Naming, Tiles.Answer -> StateMap.Naming
	naming_after = |n, ans|
		match ans {
			Read(r) => { ..n, keys: List.drop_if(n.keys, |k| k == r.key) }
			Absent(a) => if (a.tried) { ..n, keys: List.drop_if(n.keys, |k| k == a.key) } else n
		}
}
