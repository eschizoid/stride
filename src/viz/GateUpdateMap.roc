import Captures
import Frame
import Gate
import Map
import map.Geo
import map.Mvt
import map.Tiles
import MapPlaces
import Notch
import rr.Devices
import rr.Keys
import StateMap
import Ui
import UpdateMap

# The expects of UpdateMap that read the gate's fixtures or stand beside them, in a
# module of their own so the window builds without them.
GateUpdateMap :: [].{}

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
