import map.Geo
import map.Mvt
import map.Tiles
import rr.Draw
import rr.Shader
import Db
import MapPlaces
import Motion
import Notch
import PlaceMap

StateMap :: [].{
	# The map view's state, one field of the window's model (Ui.Model's
	# `map`): its type, the value a load opens it with, and what a finished
	# reload keeps of it. UpdateMap steps it each frame and Map draws it.

	# a left press that began on the map: where the cursor was last, where
	# the press began, and whether the cursor has since strayed past the
	# distance a click allows, which makes the press a drag
	Press : [Idle, Held({ x : F32, y : F32, ox : F32, oy : F32, far : Bool })]

	# the map's card: closed, or up for the session whose route was clicked,
	# anchored at the clicked point in map metres. Opening waits on that
	# session's picker row, read for a session the trace picker does not
	# hold; NoTrace says its stream holds nothing the trace can plot.
	Card : [Closed, Open({ id : I64, at : Geo.Pt, state : [Ready, Opening, NoTrace] })]

	# The map's load: Unloaded until a load task is spawned, Loading while it
	# runs, and Loaded once its map has landed.
	Load : [Unloaded, Loading, Loaded]

	# The list of places behind the button of the row: whether it is
	# open, the letters typed into its field, the one place it highlights
	# (by its index in the data's places, moved by the keys, the pointer and
	# the map with the list alike), the first of the matches its rows show,
	# whether the highlight has moved since the list opened, before which
	# Enter opens nothing, and the map of the places beside or above it
	# wherever the panel holds one (Picker). It is kept apart from the
	# camera, which opening the list never moves.
	PlaceList : { open : Bool, query : Str, hi : U64, top : U64, moved : Bool, picker : Picker }

	list_closed : PlaceList
	list_closed = { open: Bool.False, query: "", hi: 0, top: 0, moved: Bool.False, picker: picker_closed }

	# The map with the list (MapPicker), with a camera of its own: whether
	# its views have been fitted to the places yet and the size of the map
	# they were fitted to, its views (PlaceMap.Views), the move under way
	# from `from` since the tick `at`, `ms` long (0 for none), the place
	# being opened from it with the tick its move began and the camera it
	# began at, the wheel's swipe over it (Notch.zoom), and the left button
	# held on a press that began on it (Map.press_step).
	Picker : { fitted : Bool, fit_to : { w : F32, h : F32 }, views : PlaceMap.Views, from : Geo.Cam, at : U64, ms : F32, leaving : [Staying, Leaving({ place : U64, at : U64, from : Geo.Cam })], swipe : Notch.Swipe, press : Press }

	picker_closed : Picker
	picker_closed = { fitted: Bool.False, fit_to: { w: 0.0, h: 0.0 }, views: PlaceMap.views_at(unpainted), from: unpainted, at: 0, ms: 0.0, leaving: Staying, swipe: Notch.no_swipe, press: Idle }

	# A move of the map card's camera under way: from the camera on screen
	# when it began, since the tick `at`, `ms` long, either sliding and
	# scaling the picture with the camera or fading the picture into the
	# map's ground and the new one out of it (Map.glide_cam); Still at rest.
	Glide : [Still, Gliding({ from : Geo.Cam, at : U64, ms : F32, how : [Slide, Fade] })]

	# A tile's bytes as a task read them, waiting to be decoded: fresh or a
	# stale copy, whether the network was tried, and where they came from:
	# the cache, or the network with the planet build they belong to and the
	# copy the cache held, if any, which stands in when they do not decode.
	Raw : { key : Tiles.Key, bytes : List(U8), fresh : Bool, tried : Bool, from : Origin }

	Origin : [Cache, Network({ build : Str, copy : Try(List(U8), [NoCopy]) })]

	# The tile being read, with how far its decode has gone, or none.
	Now : [Resting, Reading({ key : Tiles.Key, fresh : Bool, tried : Bool, from : Origin, d : Mvt.Decoding })]

	# The tiles the frames decode, one at a time and a share of each frame
	# (UpdateMap.decode_once): the bytes waiting, the tile being read, and
	# what the cache is to do once a decode has ended: keep a tile from the
	# network that decoded, or forget a copy that did not.
	Decode : { queue : List(Raw), now : Now, keep : List([Store({ key : Tiles.Key, build : Str, bytes : List(U8) }), Forget(Tiles.Key)]) }

	# The places asked to be named from the street map (by their cells), and
	# the naming tiles whose answers have not landed yet (MapPlaces.naming_keys)
	Naming : { asked : List(I64), keys : List(Tiles.Key) }

	State : {
		# every route
		data : Db.MapData,
		# a finished reload (R) sets a loaded map back to Unloaded and marks a
		# loading one stale (load_on_reload)
		load : Load,
		# the identity of the newest map load, stamped on the task it spawns
		gen : U64,
		# R was pressed while the map was being read, so it is read once more
		# when that read lands
		stale : Bool,
		# the camera the athlete moved the map to; until `moved` says they
		# have, the view opens where Geo.opening puts it on the open place
		cam : Geo.Cam,
		moved : Bool,
		# the move on its way to that camera, which the picture follows
		glide : Glide,
		# the place the map is open on, by its index in the data's places,
		# 0 for the first, which the map opens on; and the names the street
		# map has given the places so far (MapPlaces)
		place : U64,
		names : List(MapPlaces.Named),
		# the list of places and the street-map naming its opening asked for
		list : PlaceList,
		naming : Naming,
		# the left button held on a press that began on the map (Map.press_step)
		drag : Press,
		# the wheel's swipe on the map (Notch.zoom)
		swipe : Notch.Swipe,
		# the card a click on a route opened (Map.act)
		card : Card,
		# the map's offscreen picture, sized to the framebuffer's pixels and
		# allocated the first time the view shows, with the shader its names
		# are blended in through (Map.text_frag), NoText when the GPU refused
		# it. Refused remembers the size the GPU refused at, so a resize earns
		# one fresh attempt; without a picture the view draws every line
		# straight to the frame
		rt : [NoTarget, Refused({ w : F32, h : F32 }), Target({ rt : Draw.RenderTexture, w : F32, h : F32, text : [NoText, Text(Shader({ gain : F32 }))] })],
		# whether this frame's render repaints the picture, and the camera the
		# picture holds once it has
		paint : Bool,
		painted : Geo.Cam,
		# tiles have landed since the picture was painted, and the tick it was
		# last painted at (UpdateMap.sharpen_due)
		sharpen : Bool,
		paint_tick : U64,
		# the mode the picture was painted for, since each mode paints its own
		painted_view : U8,
		# the heat mode's texture of summed passes and the shader that
		# tone-maps it, built the first time heat shows and sized to the
		# window's pixels; Unavailable remembers the size the GPU refused at,
		# and heat mode then draws the routes as routes mode does
		heat : [Unbuilt, Unavailable({ w : F32, h : F32 }), Ready({ rt : Draw.RenderTexture, shader : Shader({ top : F32 }), w : F32, h : F32 })],
		# playback's clock in seconds of play, which runs only while the play
		# mode shows and is not paused, and starts over each time it opens
		play : { secs : F32, paused : Bool },
		# whether the landed map's routes carry their speed bands yet, the
		# tick of the frame that worked them out (Db.with_bands), and the
		# route seconds the longest route lasts (Map.longest): Unbuilt until
		# playback first shows a landed map, and again whenever a map lands
		speed : [Unbuilt, Built({ tick : U64, longest : F32 })],
		# the markers paused playback draws, placed once while the clock
		# stands still (Motion.step_marks)
		marks : Motion.Marks,
		# the street map's tiles the window holds, and the state of the
		# TileJSON their addresses are read from (Tiles)
		tiles : List(Tiles.Slot),
		# the tiles whose bytes have come and are not yet drawn
		decode : Decode,
		source : Tiles.Source,
		# the camera and tick the tiles were last planned at, and whether
		# something has changed them since (a tile landed, the source was read,
		# the map was read); UpdateMap.plan_now says when a frame plans again
		planned : { cam : Geo.Cam, tick : U64 },
		plan_due : Bool,
		# why the last tile the window fetched could not be kept in the
		# cache, "" once one has been
		cache_err : Str,
	}

	# the camera a picture that was never painted holds: no zoom the view
	# ever has, so the first frame that shows the map paints it
	unpainted : Geo.Cam
	unpainted = { cx: 0.0, cy: 0.0, mpp: 0.0 }

	# the map as a load opens it: nothing read, nothing painted, the opening
	# camera, and the tiles due to be planned
	initial : State
	initial = {
		data: Db.no_map,
		load: Unloaded,
		gen: 0,
		stale: Bool.False,
		cam: unpainted,
		moved: Bool.False,
		glide: Still,
		place: 0,
		names: [],
		list: list_closed,
		naming: { asked: [], keys: [] },
		drag: Idle,
		swipe: Notch.no_swipe,
		card: Closed,
		rt: NoTarget,
		paint: Bool.False,
		painted: unpainted,
		sharpen: Bool.False,
		paint_tick: 0,
		painted_view: 0,
		heat: Unbuilt,
		play: { secs: 0.0, paused: Bool.False },
		speed: Unbuilt,
		marks: Stale,
		tiles: [],
		decode: { queue: [], now: Resting, keep: [] },
		source: Unasked,
		planned: { cam: unpainted, tick: 0 },
		plan_due: Bool.True,
		cache_err: "",
	}

	# What R does to the map's load. One map load runs at a time: a map at rest
	# is read again, and one still being read is marked stale rather than read
	# a second time beside it.
	load_on_reload : Load -> { load : Load, stale : Bool }
	load_on_reload = |l|
		match l {
			Loading => { load: Loading, stale: Bool.True }
			_ => { load: Unloaded, stale: Bool.False }
		}

	# what a landing load leaves: a map marked stale while it was read is read
	# once more, any other is loaded
	load_on_landing : Bool -> Load
	load_on_landing = |stale| if (stale) Unloaded else Loaded

	# What a finished reload leaves of the map: the routes, the camera, the
	# open place and the places' names, the list of places and the naming it
	# asked for, the card, the tiles, the GPU's pictures and playback are
	# kept, the load is read again (load_on_reload), and the press, the paint
	# and the picture's camera and mode are the fresh model's, so the next
	# frame repaints.
	on_reload : State, State -> State
	on_reload = |kept, fresh| {
		r = load_on_reload(kept.load)
		{ ..kept, load: r.load, stale: r.stale, drag: fresh.drag, paint: fresh.paint, painted: fresh.painted, painted_view: fresh.painted_view }
	}
}

# R during a read never starts a second one; the read that lands then
# starts exactly one more, and a map at rest is read again at once
expect StateMap.load_on_reload(Loading) == { load: Loading, stale: Bool.True } and StateMap.load_on_reload(Loaded) == { load: Unloaded, stale: Bool.False } and StateMap.load_on_reload(Unloaded) == { load: Unloaded, stale: Bool.False } and StateMap.load_on_landing(Bool.True) == Unloaded and StateMap.load_on_landing(Bool.False) == Loaded

# a reload keeps where the athlete moved the map, the place it is open on,
# the places' names and what it read, and repaints: the picture's camera
# and mode come from the fresh state
expect {
	kept = { ..StateMap.initial, load: Loaded, moved: Bool.True, cam: { cx: 1.0, cy: 2.0, mpp: 3.0 }, place: 1, names: [MapPlaces.named(4, 1, 0, "Tripton", Wide)], paint: Bool.True, painted: { cx: 1.0, cy: 2.0, mpp: 3.0 }, painted_view: 11, drag: Held({ x: 1.0, y: 1.0, ox: 0.0, oy: 0.0, far: Bool.True }) }
	r = StateMap.on_reload(kept, StateMap.initial)
	r.moved and r.cam == kept.cam and r.place == 1 and r.names == kept.names and r.load == Unloaded and !(r.stale) and !(r.paint) and r.painted == StateMap.unpainted and r.painted_view == 0 and r.drag == Idle
}
