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

expect UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.001, cy: 20.0, mpp: 2.0 }) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.5, cy: 20.0, mpp: 2.0 })) and !(UpdateMap.same_cam({ cx: 10.0, cy: 20.0, mpp: 2.0 }, { cx: 10.0, cy: 20.0, mpp: 2.5 })) and !(UpdateMap.same_cam(StateMap.unpainted, { cx: 0.0, cy: 0.0, mpp: 1.0 }))

# a still map plans once a second, and at once when anything it reads moves
expect {
	cam = { cx: 10.0, cy: 20.0, mpp: 2.0 }
	still = { due: Bool.False, was_map: Bool.True, resized: Bool.False, cam, planned: { cam, tick: 100 }, tick: 130 }
	!(UpdateMap.plan_now(still)) and UpdateMap.plan_now({ ..still, tick: 100 + Frame.ticks_per_second }) and UpdateMap.plan_now({ ..still, due: Bool.True }) and UpdateMap.plan_now({ ..still, was_map: Bool.False })
		and UpdateMap.plan_now({ ..still, resized: Bool.True }) and UpdateMap.plan_now({ ..still, cam: { ..cam, mpp: 1.6 } }) and UpdateMap.plan_now({ ..still, cam: { ..cam, cx: 15.0 } })
}

# a tile that lands is drawn and asks for the picture to sharpen; a miss
# is recorded and asks for nothing; either has the tiles planned again. A
# failed store is named, a later store clears it, and an answer with no
# store leaves it
expect {
	k = { z: 9, x: 130, y: 189 }
	painted = { cx: 1.0, cy: 2.0, mpp: 3.0 }
	m0 = Gate.empty_model({ w: 980.0, h: 600.0 })
	m = { ..m0, map: { ..m0.map, painted: painted, plan_due: Bool.False, tiles: [{ key: k, state: Fetching, refresh: Done, used: 0 }] } }
	got = Read({ key: k, tile: Mvt.empty, fresh: Bool.True, tried: Bool.True })
	read = UpdateMap.tile_landed(m, got, Untouched, 7)
	miss = UpdateMap.tile_landed(m, Absent({ key: k, tried: Bool.True }), Untouched, 7)
	failed = UpdateMap.tile_landed(m, got, Failed("could not keep a street-map tile: disk I/O error"), 7)
	read.map.sharpen and read.map.painted == painted and !(miss.map.sharpen) and Tiles.drawn(read.map.tiles, k) == Ok(Mvt.empty) and miss.map.painted == painted and List.map(miss.map.tiles, |s| s.state) == [Failed(7)] and read.map.plan_due and miss.map.plan_due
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
	pick = |model, press, next, at, place, sess| UpdateMap.place_pick({ model, press, next_key: next, m0: at, asked_place: place, asked_map: sess, listed: -1 })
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
	tile = { fills: [], lines: [], names: [{ kind: 0, rank: 1, text: "Tripton", also: [], pts: [{ x: ux, y: uy }] }] }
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
	out = UpdateMap.camera_step({ model, d, ctrl: f.ctrl, win: model.win, m: f.at, layout: { scale: model.ui_scale, w: model.win.w, h: model.win.h }, view2: model.view, tick: f.tick, wheel: { x: 0.0, y: f.y }, map_step: { press: Idle, click: Err(NoClick) }, pane2: model.pane, pick: Keep, glides: Bool.False })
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
	r = Map.rect_of(m)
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
	rested = zoom_frame(last, { y: 1.0, tick: 100 + List.len(run) + Notch.settle_ticks, at, ctrl: Bool.False, keys: [] })
	List.all(pairs, |p| p.was.mpp <= p.now.mpp * 1.25 * 1.0001)
		and (end.mpp * F32.pow(1.25, Notch.swipe_notches) - 1000.0).abs() < 1000.0 * 0.001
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
	r = Map.rect_of(m)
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
	r = Map.rect_of(m)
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
	step = |shown, swipe, tick| UpdateMap.tiles_step({ model: m, win: m.win, layout: { scale: m.ui_scale, w: m.win.w, h: m.win.h }, view2: 10, tick, map_drag2: Idle, map_shown: shown, map_rest: shown, map_rests: Bool.True, map_swipe2: swipe })
	part = { ..c, mpp: 40.0 / F32.pow(1.25, 0.6) }
	notch = { ..c, mpp: 40.0 / 1.25 }
	swiping = { at: 100, notches: 0.6 }
	mid = step(part, swiping, 101)
	whole = step(notch, swiping, 101)
	rest = step(part, swiping, 100 + Notch.settle_ticks)
	!(mid.map_zoomed) and !(mid.map_idle) and !(mid.planning)
		and whole.map_zoomed and !(whole.planning)
		and !(rest.map_zoomed) and rest.map_idle and rest.planning
		and Notch.settled({ at: 0, notches: 0.0 }, 3)
}

# a swipe settles after a tenth of a second of the window's ticks
expect Notch.settle_ticks == Frame.ticks_per_second // 10

# The map's camera for one frame with `keys` pressed at `tick`, the place
# `pick` asked for, and glides on or off
glide_frame : Ui.Model, List(Keys.Key), Bool, U64, UpdateMap.Pick -> { map_drag2 : StateMap.Press, map_cam2 : Geo.Cam, map_moved2 : Bool, map_place2 : U64, map_shown : Geo.Cam, map_rest : Geo.Cam, map_glide2 : StateMap.Glide, map_swipe2 : Notch.Swipe }
glide_frame = |model, keys, glides, tick, pick| {
	d = List.fold(keys, Devices.none, |acc, k| acc.with_key_pressed(k))
	UpdateMap.camera_step({ model, d, ctrl: Bool.False, win: model.win, m: { x: 0.0, y: 0.0 }, layout: { scale: model.ui_scale, w: model.win.w, h: model.win.h }, view2: model.view, tick, wheel: { x: 0.0, y: 0.0 }, map_step: { press: Idle, click: Err(NoClick) }, pane2: model.pane, pick, glides })
}

# `+` glides: the map rests at once at the zoomed camera while the camera
# on screen slides there from where it was, over Map.glide_ms, and lands;
# with glides off, as for a directive, a capture or a still window, it is
# there at once
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = zoom_model(c)
	r = Map.rect_of(m)
	zoomed = Geo.zoom_at(c, r, 1.25, r.x + r.w / 2.0, r.y + r.h / 2.0)
	plus = glide_frame(m, [KeyEqual], Bool.True, 100, Keep)
	at_once = glide_frame(m, [KeyEqual], Bool.False, 100, Keep)
	on_way = { ..m, tick: 100, map: { ..m.map, cam: plus.map_cam2, glide: plus.map_glide2 } }
	mid = glide_frame(on_way, [], Bool.True, 109, Keep)
	end = glide_frame(on_way, [], Bool.True, 118, Keep)
	plus.map_glide2 == Gliding({ from: c, at: 100, ms: Map.glide_ms, how: Slide }) and plus.map_cam2 == zoomed and plus.map_rest == zoomed and plus.map_shown == c
		and mid.map_glide2 == plus.map_glide2 and mid.map_shown.mpp < c.mpp and mid.map_shown.mpp > zoomed.mpp
		and end.map_glide2 == Still and end.map_shown == zoomed
		and at_once.map_glide2 == Still and at_once.map_shown == zoomed
}

# N to a place across an ocean fades rather than sliding, and lands on the
# place's opening; 0 back to the first place does the same. A press, a
# forced landing, or + or - during the fade lands it before anything reads
# the camera; the zoom keys count only with Control up, and a key the
# events name presses as a key does. No glide starts for a still window, a
# directive or a capture waiting.
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	home = Map.cam(m)
	away = glide_frame(m, [KeyN], Bool.True, 100, Go(1))
	there = { ..m, tick: 130, map: { ..m.map, place: away.map_place2, glide: Still } }
	back = glide_frame(there, [Key0], Bool.True, 130, Keep)
	on_way = { ..m, map: { ..m.map, place: 1, glide: away.map_glide2 } }
	away.map_glide2 == Gliding({ from: home, at: 100, ms: Map.glide_ms, how: Fade }) and away.map_place2 == 1 and away.map_shown == home
		and back.map_place2 == 0 and back.map_rest == home and back.map_glide2 == Gliding({ from: Map.cam(there), at: 130, ms: Map.glide_ms, how: Fade })
		and (UpdateMap.lands(on_way, { other: Bool.True, zoom: Bool.False }, Bool.False)).model.map.glide == Still and (UpdateMap.lands(on_way, { other: Bool.False, zoom: Bool.False }, Bool.True)).landed
		and (UpdateMap.lands(on_way, { other: Bool.False, zoom: Bool.True }, Bool.False)).landed
		and !((UpdateMap.lands(on_way, { other: Bool.False, zoom: Bool.False }, Bool.False)).landed) and (UpdateMap.lands(on_way, { other: Bool.False, zoom: Bool.False }, Bool.False)).model.map.glide == away.map_glide2
		and (UpdateMap.presses(Devices.none.with_mouse_button_pressed(Left), Bool.False)).other and (UpdateMap.presses(Devices.none.with_mouse_wheel({ x: 0.0, y: -1.0 }), Bool.False)).other and !((UpdateMap.presses(Devices.none.with_mouse_delta({ x: 4.0, y: 2.0 }), Bool.False)).other)
		and (UpdateMap.presses(Devices.none.with_key_pressed(KeyMinus), Bool.False)).zoom and !((UpdateMap.presses(Devices.none.with_key_pressed(KeyMinus), Bool.True)).zoom)
		and (UpdateMap.presses({ ..Devices.none, events: [KeyPressed(KeyN)] }, Bool.False)).other and !((UpdateMap.presses({ ..Devices.none, events: [KeyPressed(KeyEqual)] }, Bool.False)).other)
		and UpdateMap.glides_on({ still: Bool.False, directive: Bool.False, capture: Bool.False }) and !(UpdateMap.glides_on({ still: Bool.True, directive: Bool.False, capture: Bool.False })) and !(UpdateMap.glides_on({ still: Bool.False, directive: Bool.True, capture: Bool.False })) and !(UpdateMap.glides_on({ still: Bool.False, directive: Bool.False, capture: Bool.True }))
}

# Tiles that land ask the picture to sharpen: at once once no tile of the
# view is on its way, else once the picture is sharpen_ticks old; a picture
# that has nothing new never repaints for it
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m0 = zoom_model(c)
	keys = List.map(Map.cells(m0, c), |cell| cell.key)
	drawn = { ..m0, map: { ..m0.map, sharpen: Bool.True, paint_tick: 100, tiles: List.map(keys, |k| { key: k, state: Drawn(Mvt.empty), refresh: Done, used: 0 }) } }
	waiting = { ..drawn, map: { ..drawn.map, tiles: List.map(keys, |k| { key: k, state: Fetching, refresh: Done, used: 0 }) } }
	UpdateMap.sharpen_due(drawn, 101) and !(UpdateMap.sharpen_due(waiting, 101)) and UpdateMap.sharpen_due(waiting, 100 + UpdateMap.sharpen_ticks)
		and !(UpdateMap.sharpen_due({ ..drawn, map: { ..drawn.map, sharpen: Bool.False } }, 101))
}

# Part way through a slide the picture is neither repainted for its zoom
# nor at rest, and the tiles planned are those of the view it is gliding
# to; once it lands, the picture is repainted where it rests
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m0 = zoom_model(c)
	m = { ..m0, map: { ..m0.map, painted: c, planned: { cam: c, tick: 90 }, plan_due: Bool.False } }
	rest = { ..c, mpp: 40.0 / 1.25 / 1.25 }
	step = |shown, rests| UpdateMap.tiles_step({ model: m, win: m.win, layout: { scale: m.ui_scale, w: m.win.w, h: m.win.h }, view2: 10, tick: 100, map_drag2: Idle, map_shown: shown, map_rest: rest, map_rests: rests, map_swipe2: Notch.no_swipe })
	sliding = step({ ..c, mpp: 36.0 }, Bool.False)
	landed = step(rest, Bool.True)
	!(sliding.map_zoomed) and !(sliding.map_idle) and sliding.planning and List.all(sliding.tile_plan.start, |k| List.contains(List.map(Tiles.wanted(Map.cells(m, rest)), |cell| cell.key), k))
		and landed.map_zoomed and landed.map_idle
}

# The tiles are asked for nearest the pointer first while it is over the
# map, the tile under it first of all, and nearest the map's middle while
# it is not; every tile of the view is still asked for
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = { ..zoom_model(c), mouse_x: 0.0, mouse_y: 0.0 }
	r = Map.rect_of(m)
	under = |model, at|
		match List.first(Map.cells_near(model, c)) {
			Ok(cell) => {
				p = Tiles.place(c, r, model.map.data.origin, cell.key.z, cell.col, U64.to_i64_wrap(cell.key.y))
				side = p.k * Mvt.extent_units
				p.x <= at.x and at.x < p.x + side and p.y <= at.y and at.y < p.y + side
			}
			Err(_) => Bool.False
		}
	left = { x: r.x + 10.0, y: r.y + r.h / 2.0 }
	under({ ..m, mouse_x: left.x, mouse_y: left.y }, left) and under(m, { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 })
		and List.len(Map.cells_near(m, c)) == List.len(Map.cells(m, c)) and List.len(Map.cells(m, c)) > 1
}

# A quick click, pressed and released between two frames, is judged where
# its events put the press: a click there however far the pointer has
# moved by the frame, none when the release strayed (a flick), and none
# for a press beside the open coach panel, though the frame's pointer is
# over the map
expect {
	base = zoom_model({ cx: -9753000.0, cy: 5142000.0, mpp: 40.0 })
	none = Devices.none
	both = (none.with_mouse_button_pressed(Left)).mouse.buttons
	held = (none.with_mouse_button_down(Left)).mouse.buttons
	gone = (none.with_mouse_button_released(Left)).mouse.buttons
	bits = List.map2(List.map2(both, held, |b, h| b - h), gone, |p, r| p + r)
	quick = { ..none, mouse: { ..none.mouse, buttons: bits } }
	r = Map.rect_of(base)
	at = { x: r.x + 100.0, y: r.y + 100.0 }
	moved = { x: r.x + 400.0, y: r.y + 300.0 }
	step = |clicks| ((UpdateMap.press_step({ model: base, d: quick, win: base.win, m0: moved, clicks, map_landed: -1 })).map_step.click).map_ok(|p| { x: p.x, y: p.y })
	quick.mouse.is_button_pressed(Left) and !(quick.mouse.is_button_down(Left))
		and step({ pressed: Ok(at), released: Ok({ x: at.x + 1.0, y: at.y }) }) == Ok(at)
		and step({ pressed: Ok(at), released: Ok({ x: at.x + 40.0, y: at.y }) }) == Err(NoClick)
		and step({ pressed: Err(OffViews), released: Err(OffViews) }) == Err(NoClick)
		and step({ pressed: Err(NoPress), released: Err(NoRelease) }) == Ok(moved)
}

# One frame of the map as update! runs it, for the expects: the frame's
# keys and the left button (Up, Press or Down at the map's middle) land a
# glide, step the camera and decide the paint, and the model keeps what
# update! keeps of them, the picture painted where the camera is shown
# when the frame paints it.
map_frame : Ui.Model, { tick : U64, keys : List(Keys.Key), button : [Up, Press, Down] } -> Ui.Model
map_frame = |model0, f| {
	keyed = List.fold(f.keys, Devices.none, |acc, k| acc.with_key_pressed(k))
	d = match f.button {
		Up => keyed
		Press => keyed.with_mouse_button_pressed(Left)
		Down => keyed.with_mouse_button_down(Left)
	}
	landing = UpdateMap.lands(model0, UpdateMap.presses({ ..d, events: List.map(f.keys, |k| KeyPressed(k)) }, Bool.False), Bool.False)
	model = landing.model
	win = model.win
	r = Map.rect_of(model)
	mid = { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }
	layout = { scale: model.ui_scale, w: win.w, h: win.h }
	map_step = Map.press_step(model.map.drag, { down: d.mouse.is_button_down(Left), pressed: d.mouse.is_button_pressed(Left), on_map: Bool.True, x: mid.x, y: mid.y, release: Err(NoRelease) })
	pick = UpdateMap.place_pick({ model, press: Bool.False, next_key: List.contains(f.keys, KeyN), m0: mid, asked_place: -1, asked_map: -1, listed: -1 })
	cam = UpdateMap.camera_step({ model, d, ctrl: Bool.False, win, m: mid, layout, view2: model.view, tick: f.tick, wheel: { x: 0.0, y: 0.0 }, map_step, pane2: model.pane, pick, glides: Bool.True })
	rests = Map.glide_rests(cam.map_glide2, f.tick)
	jumped = UpdateMap.jump_paints({ landed: landing.landed, glide: cam.map_glide2, tick: f.tick, painted: model.map.painted, shown: cam.map_shown, r })
	tiles = UpdateMap.tiles_step({ model, win, layout, view2: model.view, tick: f.tick, map_drag2: cam.map_drag2, map_shown: cam.map_shown, map_rest: cam.map_rest, map_rests: rests, map_swipe2: cam.map_swipe2 })
	paint = UpdateMap.paint_step({ model, model0, d, win, view2: model.view, tick: f.tick, map_heat2: model.map.heat, map_fresh: Bool.False, map_zoomed: tiles.map_zoomed, map_resized: Bool.False, map_idle: tiles.map_idle, map_rests: rests, map_jumped: jumped, map_shown: cam.map_shown, map_card2: model.map.card })
	{ ..model, tick: f.tick, map: { ..model.map, cam: cam.map_cam2, moved: cam.map_moved2, place: cam.map_place2, glide: cam.map_glide2, drag: cam.map_drag2, swipe: cam.map_swipe2, painted: if (paint.map_paint2) cam.map_shown else model.map.painted, painted_view: model.view, planned: if (tiles.planning) { cam: cam.map_rest, tick: f.tick } else model.map.planned } }
}

# The frames from tick 100 to 140, `at` naming the keys and the button of
# the frames that have any, every model after its frame
map_run : Ui.Model, List({ tick : U64, keys : List(Keys.Key), button : [Up, Press, Down] }) -> List(Ui.Model)
map_run = |model, at|
	List.fold(
		List.map_with_index(List.repeat(0, 41), |_, i| 100 + i),
		[],
		|acc, t| {
			last = (List.last(acc)) ?? model
			f = (List.find_first(at, |e| e.tick == t)) ?? { tick: t, keys: [], button: Up }
			List.append(acc, map_frame(last, f))
		},
	)

# whether every frame of a run shows the picture over the camera on
# screen, never stretched a notch or slid off it, and the last one rests
# with its picture painted where it rests
covered : List(Ui.Model) -> Bool
covered = |run|
	List.all(run, |x| UpdateMap.covers(x.map.painted, Map.cam(x), Map.rect_of(x)))
		and (
			match List.last(run) {
				Ok(x) => x.map.glide == Still or !(Map.gliding(x.map.glide, x.tick))
				Err(_) => Bool.False
			}
		)

# - pressed twice and six times while the first glide runs takes the
# glide on from the camera on screen each time, and the picture is
# repainted before it is a notch from the camera, so no frame stretches it
# over bare ground, and none fades the map; the map rests six notches out
expect {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m = { ..zoom_model(c), tick: 99, map: { ..(zoom_model(c)).map, painted: c } }
	twice = map_run(m, [{ tick: 100, keys: [KeyMinus], button: Up }, { tick: 104, keys: [KeyMinus], button: Up }])
	six = map_run(m, List.map([100, 102, 104, 106, 108, 110], |t| { tick: t, keys: [KeyMinus], button: Up }))
	end = ((List.last(six)) ?? m).map
	slides = |run|
		List.all(
			run,
			|x|
				match x.map.glide {
					Gliding(g) => g.how == Slide
					Still => Bool.True
				},
		)
	covered(twice) and covered(six) and slides(six) and (end.cam.mpp - 40.0 * F32.pow(1.25, 6.0)).abs() < 0.01 and end.painted == end.cam
}

# N then + within half a fade lands the fade on the place and slides from
# there, the picture painted at the place first; N then a press held on
# the map lands the fade and paints the place though the button is still
# down; and a map read landing mid-slide, which leaves no picture, is
# painted again in the next frame
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, tick: 99, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	home = Map.cam(m)
	start = { ..m, map: { ..m.map, painted: home } }
	plus = map_run(start, [{ tick: 100, keys: [KeyN], button: Up }, { tick: 104, keys: [KeyEqual], button: Up }])
	held = map_run(start, [{ tick: 100, keys: [KeyN], button: Up }, { tick: 104, keys: [], button: Press }, { tick: 105, keys: [], button: Down }, { tick: 106, keys: [], button: Down }])
	sliding = map_run(start, [{ tick: 100, keys: [KeyEqual], button: Up }])
	mid = (List.get(sliding, 5)) ?? start
	reread = map_frame({ ..mid, map: { ..mid.map, painted: StateMap.unpainted } }, { tick: 106, keys: [], button: Up })
	covered(plus) and (List.get(held, 4) ?? start).map.painted == Map.cam((List.get(held, 4)) ?? start) and covered(List.drop_first(held, 4))
		and Map.gliding(reread.map.glide, 106) and reread.map.painted == Map.cam(reread)
}

# The frames' decode, run for `n` steps from a model, as decode_frame!
# runs it
decode_run : Ui.Model, U64 -> Ui.Model
decode_run = |m, n| UpdateMap.put(List.fold(List.repeat(0, n), UpdateMap.taken(m), |t, _| UpdateMap.decode_once(t, 6)))

# the state of a tile's slot, if the window holds one
slot_state : Ui.Model, Tiles.Key -> Try([Fetching, Waiting, Drawn(Mvt.Tile), Failed(U64)], [NoSlot])
slot_state = |m, k| (List.find_first(m.map.tiles, |s| s.key == k)).map_ok(|s| s.state).map_err(|_| NoSlot)

# A view with two of its tiles on their way, the one nearest its middle
# first and the one at its edge last, each slot fetching
two_waiting : { m : Ui.Model, first : Tiles.Key, last : Tiles.Key }
two_waiting = {
	c = { cx: -9753000.0, cy: 5142000.0, mpp: 40.0 }
	m0 = { ..zoom_model(c), mouse_x: 0.0, mouse_y: 0.0 }
	near = List.map(Map.cells_near(m0, c), |cell| cell.key)
	first = (List.first(near)) ?? { z: 0, x: 0, y: 0 }
	last = (List.last(near)) ?? { z: 0, x: 0, y: 0 }
	{ m: { ..m0, map: { ..m0.map, tiles: List.map([first, last], |k| { key: k, state: Fetching, refresh: Done, used: 0 }) } }, first, last }
}

# A task's bytes wait for the frames; the frames decode the waiting tile
# the view wants first, nearest its middle, then the next, each landing
# drawn once read. A tile from the network that decoded is kept in the
# cache, and one from the cache is not kept again. Bytes that are not a
# tile land as a tile the network had none of.
expect {
	w = two_waiting
	raw = |k, bytes, from| Bytes({ key: k, bytes, fresh: Bool.True, tried: Bool.True, from })
	queued = UpdateMap.tile_fetched(UpdateMap.tile_fetched(w.m, raw(w.last, [0x0B], Cache), 5), raw(w.first, [], Network({ build: "b1", copy: Err(NoCopy) })), 5)
	opened = UpdateMap.decode_once(UpdateMap.taken(queued), 6)
	done = decode_run(queued, 8)
	w.first != w.last and UpdateMap.waiting(queued) and List.len(queued.map.decode.queue) == 2
		and (
			match opened.now {
				Reading(r) => r.key == w.first
				Resting => Bool.False
			}
		)
		and slot_state(done, w.first) == Ok(Drawn(Mvt.empty)) and slot_state(done, w.last) == Ok(Failed(6)) and !(UpdateMap.waiting(done)) and done.map.sharpen
		and done.map.decode.keep == [Store({ key: w.first, build: "b1", bytes: [] })] and (UpdateMap.jobs_sent(done)).map.decode.keep == []
}

# A body from the network whose drawn layers do not decode is never kept:
# the stale copy the cache held is drawn in its place, and without a copy
# the tile lands as the network having none. A cached copy whose drawn
# layers do not decode is forgotten, and the tile waits to be fetched
# again rather than being read from the cache as it was.
expect {
	w = two_waiting
	# a water layer, named, whose one feature holds a group, which a vector
	# tile never carries
	bad = [0x1a, 0x0b, 0x0a, 0x05, 0x77, 0x61, 0x74, 0x65, 0x72, 0x12, 0x02, 0x0b, 0x00]
	from_net = |copy| UpdateMap.tile_fetched(w.m, Bytes({ key: w.first, bytes: bad, fresh: Bool.True, tried: Bool.True, from: Network({ build: "b2", copy }) }), 5)
	with_copy = decode_run(from_net(Ok([])), 12)
	no_copy = decode_run(from_net(Err(NoCopy)), 12)
	cached = decode_run(UpdateMap.tile_fetched(w.m, Bytes({ key: w.first, bytes: bad, fresh: Bool.True, tried: Bool.False, from: Cache }), 5), 12)
	Mvt.start(bad).is_ok() and Mvt.drawable(bad) == Err(Malformed)
		and slot_state(with_copy, w.first) == Ok(Drawn(Mvt.empty)) and with_copy.map.decode.keep == []
		and slot_state(no_copy, w.first) == Ok(Failed(6)) and no_copy.map.decode.keep == []
		and slot_state(cached, w.first) == Ok(Waiting) and cached.map.decode.keep == [Forget(w.first)]
}

# N twice: the tiles of the place passed through that are still waiting to
# be decoded are dropped with their slots, so none counts as on its way
# and holds up a fetch of the place shown; a tile it still wants stays
expect {
	base = { ..Gate.empty_model({ w: 980.0, h: 600.0 }), view: 10 }
	m = { ..base, map: { ..base.map, data: Gate.trip_fixture, load: Loaded } }
	here = List.map(Map.cells(m, Map.cam(m)), |cell| cell.key)
	left = (List.first(here)) ?? { z: 0, x: 0, y: 0 }
	away = { ..m, map: { ..m.map, place: 1 } }
	there = (List.first(List.map(Map.cells(away, Map.cam(away)), |cell| cell.key))) ?? { z: 0, x: 0, y: 0 }
	slots = List.map([left, there], |k| { key: k, state: Fetching, refresh: Done, used: 0 })
	raw = |k| Bytes({ key: k, bytes: [], fresh: Bool.True, tried: Bool.False, from: Cache })
	queued = UpdateMap.tile_fetched(UpdateMap.tile_fetched({ ..away, map: { ..away.map, tiles: slots } }, raw(left), 5), raw(there), 5)
	stepped = UpdateMap.decode_once(UpdateMap.taken(queued), 6)
	left != there and Tiles.running(queued.map.tiles) == 2 and Tiles.running(stepped.model.map.tiles) == 1 and slot_state(stepped.model, left) == Err(NoSlot)
		and (
			match stepped.now {
				Reading(r) => r.key == there
				Resting => Bool.False
			}
		)
}

# a slide spans at most two notches of the wheel, so it is painted at most
# once on its way
expect Map.slide_zoom == UpdateMap.notch_zoom * UpdateMap.notch_zoom
