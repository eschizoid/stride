import core.Sports
import core.Say
import map.Geo
import map.Mvt
import map.Tiles
import Chart
import Chrome
import Db
import DisplayScale
import GateKit
import GateLook
import Labels
import Map
import MapNames
import MapPlaces
import Marks
import Pane
import Segmented
import Scene
import StateMap
import Theme
import Ui

GateMap :: [].{
	# The map view's gate, its route card and street names among them: its
	# fixtures here, its expects below the block, on the athletes, faces,
	# sizes and judges of GateKit.

	# ── the map view's fixtures ────────────────────────────────────────────
	# the session the fixture routes belong to: a ride its meter measured,
	# named as long as the trace picker's cap lets a name be
	route_session : Db.RouteSession
	route_session = { id: 1, start: 1794738080, name: Db.cap_name(Str.repeat("W", 60)), day: "2026-11-15", sport: "Ride", dist_m: 160934.4, moving_s: 35940, watts: 1234 }

	# a route, in metres from the origin
	map_fixture : Db.MapData
	map_fixture = {
		route = [{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }]
		Db.map_of([{ kind: Db.route_kind, pts: route, ts: [0.0, 300.0, 600.0], far: route, fts: [0.0, 300.0, 600.0], bands: [2, 3], fbands: [], box: Geo.box_of(route), session: route_session }], Geo.merc(41.88, -87.63), "", Owed)
	}

	# the same home route with one more standing in for Madrid, 9,389 km east
	# and 250 km south of a home near Chicago in projected metres
	madrid_fixture : Db.MapData
	madrid_fixture = {
		home = [{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }]
		away = [{ x: 9389000.0, y: -250000.0 }, { x: 9390000.0, y: -249500.0 }]
		lines = [{ kind: Db.route_kind, pts: home, ts: [0.0, 300.0, 600.0], far: home, fts: [0.0, 300.0, 600.0], bands: [2, 2], fbands: [2, 2], box: Geo.box_of(home), session: route_session }, { kind: Db.route_kind, pts: away, ts: [0.0, 400.0], far: away, fts: [0.0, 400.0], bands: [2], fbands: [2], box: Geo.box_of(away), session: { ..route_session, id: 2, start: route_session.start - 86400 } }]
		Db.map_of(lines, Geo.merc(41.88, -87.63), "", Owed)
	}

	# A made-up home of three rides and a trip of two runs 4,000 km east of
	# it and 300 km south, the trip the newer: two places, too far apart to
	# fit in one view, the home first, since the map opens there.
	trip_fixture : Db.MapData
	trip_fixture = {
		line = |id, start, day, sport, pts| { kind: Db.route_kind, pts, ts: [], far: pts, fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: { ..route_session, id, start, day, sport, watts: 0 } }
		home = |dx| [{ x: dx, y: 0.0 }, { x: dx + 1500.0, y: 600.0 }, { x: dx + 3000.0, y: -200.0 }]
		trip = |dy| [{ x: 4000000.0, y: -300000.0 + dy }, { x: 4001200.0, y: -299500.0 + dy }, { x: 4002000.0, y: -300400.0 + dy }]
		Db.map_of([line(11, 1792300000, "2026-10-18", "Ride", home(0.0)), line(12, 1792390000, "2026-10-19", "Ride", home(800.0)), line(21, 1797700000, "2026-12-13", "Run", trip(0.0)), line(13, 1792480000, "2026-10-20", "GravelRide", home(-900.0)), line(22, 1797790000, "2026-12-14", "Run", trip(700.0))], Geo.merc(10.0, 20.0), "", Owed)
	}

	# the names the street map gives the made-up places: a town at home and a
	# city on the trip
	trip_names : List(MapPlaces.Named)
	trip_names = List.map2(trip_fixture.places, [{ kind: 1, rank: 2, text: "Homeville" }, { kind: 0, rank: 1, text: "Tripton" }], |p, n| MapPlaces.named(p.cell, n.kind, n.rank, n.text, Near(0.1)))

	# the model on the made-up home and trip, its places named or not, open
	# on the place given
	on_trip : Ui.Model, Bool, U64 -> Ui.Model
	on_trip = |m, named, place| { ..m, map: { ..m.map, data: trip_fixture, names: if (named) trip_names else [], place } }

	# every point of the made-up home's routes, and of the trip's
	trip_home_pts : List(Geo.Pt)
	trip_home_pts = List.join(List.map(List.keep_if(trip_fixture.routes, |l| l.session.id < 20), |l| l.pts))

	trip_away_pts : List(Geo.Pt)
	trip_away_pts = List.join(List.map(List.keep_if(trip_fixture.routes, |l| l.session.id > 20), |l| l.pts))

	# whether a point in map metres lands inside the map as the model's
	# camera shows it
	on_map : Ui.Model, Geo.Pt -> Bool
	on_map = |m, p| {
		r = Map.rect_of(m)
		s = Geo.to_screen(Map.cam(m), r, p)
		s.x >= r.x and s.x <= r.x + r.w and s.y >= r.y and s.y <= r.y + r.h
	}

	# A tile of names, in tile units: a place of every kind, among them a
	# long name, and a street of every kind, level, upright, slanting, and
	# one bent too often to name. Drawn on every cell of a view, each name
	# repeats a tile apart, so the placer meets crowds of every kind.
	names_tile : Mvt.Tile
	names_tile = {
		place = |kind, rank, text, x, y| { kind, rank, text, also: [], pts: [{ x, y }] }
		street = |kind, text, pts| { kind, rank: 0, text, also: [], pts }
		zig = List.map_with_index(List.repeat({}, 41), |_, i| { x: U64.to_f32(i) * 100.0, y: if (i % 2 == 0) 3800.0 else 3900.0 })
		{
			fills: [],
			lines: [],
			names: [
				place(0, 1, "Chicago", 2048.0, 2048.0),
				place(1, 3, "Oak Park", 1000.0, 1200.0),
				place(2, 0, "Riverside", 3000.0, 800.0),
				place(3, 0, "Pilsen", 800.0, 3000.0),
				place(4, 0, "Ukrainian Village", 3100.0, 3200.0),
				place(4, 0, "Village of Fox River Grove Heights", 2600.0, 2500.0),
				street(5, "Dan Ryan Expressway", [{ x: 3500.0, y: 0.0 }, { x: 3500.0, y: 4096.0 }]),
				street(6, "West Cermak Road", [{ x: 0.0, y: 1500.0 }, { x: 4096.0, y: 1500.0 }]),
				street(6, "South Ashland Avenue", [{ x: 1500.0, y: 0.0 }, { x: 1500.0, y: 4096.0 }]),
				street(7, "North Milwaukee Avenue", [{ x: 0.0, y: 4096.0 }, { x: 2048.0, y: 2048.0 }, { x: 4096.0, y: 0.0 }]),
				street(8, "West 18th Street", [{ x: 0.0, y: 2600.0 }, { x: 4096.0, y: 2600.0 }]),
				street(8, "Lake Shore Drive", zig),
			],
		}
	}

	# the model with the map's routes replaced, the rest of its state kept
	with_data : Ui.Model, Db.MapData -> Ui.Model
	with_data = |m, d| { ..m, map: { ..m.map, data: d } }

	# the model with the fixture route's card up, opened at a point on screen
	with_card : Ui.Model, F32, F32 -> Ui.Model
	with_card = |m, sx, sy| { ..m, map: { ..m.map, card: Open({ id: route_session.id, at: Geo.to_world(Map.cam(m), Map.rect_of(m), sx, sy), state: Ready }) } }

	# the map with its names drawn on every tile, at the camera given, or at
	# the opening when it is StateMap.unpainted
	with_names : Ui.Model, Geo.Cam -> Ui.Model
	with_names = |m, c| {
		moved = if (c.mpp > 0.0) { ..m, map: { ..m.map, moved: Bool.True, cam: c } } else m
		with_tiles(moved, Drawn(names_tile), Known("t"))
	}

	# the model with every tile its view shows in one state, and the source
	# in another
	with_tiles : Ui.Model, [Fetching, Waiting, Drawn(Mvt.Tile), Failed(U64)], Tiles.Source -> Ui.Model
	with_tiles = |m, st, src| { ..m, map: { ..m.map, source: src, tiles: List.map(Map.cells(m, Map.cam(m)), |c| { key: c.key, state: st, refresh: Done, used: 0 }) } }

	# the map with routes and no tiles yet, while the tiles are fetched;
	# with its tiles drawn; with a tile of names drawn on every cell, at
	# the opening, wide, at street level, in playback with its clock, with
	# a note in the map's corner, and with a route's card up at the map's
	# middle, its top left corner, its right edge and its bottom right
	# corner, where the card is held inside the map; with its tiles failed
	# and the source unreachable, offline; in playback with a cache it
	# cannot write, whose message is longer than the map is wide; with a
	# route an ocean from the rest, in heat, in playback with its clock and
	# with no route to play, with no route at all, while it loads, and with
	# a read that failed whose message is longer than the map is wide, for
	# every athlete at every size
	map_models : List({ name : Str, model : Ui.Model })
	map_models =
		List.join(
			List.map(
				GateKit.athletes,
				|a| List.join(
					List.map(
						GateKit.sizes,
						|sz| {
							base = with_data({ ..GateKit.athlete_model(a, sz), view: 10 }, map_fixture)
							[
								{ name: "${a.name} map at ${GateKit.size_name(sz)}", model: base },
								{ name: "${a.name} map with its tiles at ${GateKit.size_name(sz)}", model: with_tiles(base, Drawn(Mvt.empty), Known("t")) },
								{ name: "${a.name} map with its names at ${GateKit.size_name(sz)}", model: with_names(base, StateMap.unpainted) },
								{ name: "${a.name} map with its names wide at ${GateKit.size_name(sz)}", model: with_names(base, { ..Map.cam(base), mpp: 150.0 }) },
								{ name: "${a.name} map with its names at street level at ${GateKit.size_name(sz)}", model: with_names(base, { ..Map.cam(base), mpp: 1.0 }) },
								{ name: "${a.name} map playback with its names at ${GateKit.size_name(sz)}", model: with_names({ ..base, view: 12, map: { ..base.map, play: { secs: 125.0, paused: Bool.False } } }, StateMap.unpainted) },
								{ name: "${a.name} map with its names and a cache it cannot write at ${GateKit.size_name(sz)}", model: with_names({ ..base, map: { ..base.map, cache_err: Str.repeat("could not keep a street-map tile: ", 6) } }, StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the middle at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect_of(base).x + Map.rect_of(base).w / 2.0, Map.rect_of(base).y + Map.rect_of(base).h / 2.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the top left at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect_of(base).x + 1.0, Map.rect_of(base).y + 1.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the right edge at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect_of(base).x + Map.rect_of(base).w - 1.0, Map.rect_of(base).y + Map.rect_of(base).h / 2.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the bottom right at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect_of(base).x + Map.rect_of(base).w - 1.0, Map.rect_of(base).y + Map.rect_of(base).h - 1.0), StateMap.unpainted) },
								{ name: "${a.name} map offline at ${GateKit.size_name(sz)}", model: with_tiles(base, Failed(0), Unreachable(0)) },
								{ name: "${a.name} map with a cache it cannot write at ${GateKit.size_name(sz)}", model: { ..base, view: 12, map: { ..base.map, cache_err: Str.repeat("could not keep a street-map tile: ", 6) } } },
								{ name: "${a.name} map without routes at ${GateKit.size_name(sz)}", model: with_data(base, Db.no_map) },
								{ name: "${a.name} map with a route an ocean away at ${GateKit.size_name(sz)}", model: with_data(base, madrid_fixture) },
								{ name: "${a.name} map with a home and a trip at ${GateKit.size_name(sz)}", model: on_trip(base, Bool.False, 0) },
								{ name: "${a.name} map with a home and a trip named at ${GateKit.size_name(sz)}", model: on_trip(base, Bool.True, 0) },
								{ name: "${a.name} map open on the trip at ${GateKit.size_name(sz)}", model: on_trip(base, Bool.True, 1) },
								{ name: "${a.name} map heat open on the trip at ${GateKit.size_name(sz)}", model: on_trip({ ..base, view: 11 }, Bool.True, 1) },
								{ name: "${a.name} map heat at ${GateKit.size_name(sz)}", model: { ..base, view: 11 } },
								{ name: "${a.name} map playback at ${GateKit.size_name(sz)}", model: { ..base, view: 12, map: { ..base.map, play: { secs: 125.0, paused: Bool.False } } } },
								{ name: "${a.name} map playback with no routes at ${GateKit.size_name(sz)}", model: with_data({ ..base, view: 12 }, Db.no_map) },
								{ name: "${a.name} map heat with no routes at ${GateKit.size_name(sz)}", model: with_data({ ..base, view: 11 }, Db.no_map) },
								{ name: "${a.name} map with nothing synced at ${GateKit.size_name(sz)}", model: with_data(base, { ..Db.no_map, gap: NothingSynced }) },
								{ name: "${a.name} map with routes that would not read at ${GateKit.size_name(sz)}", model: with_data(base, { ..Db.no_map, gap: Unread }) },
								{ name: "${a.name} map heat with sessions that carry no GPS at ${GateKit.size_name(sz)}", model: with_data({ ..base, view: 11 }, { ..Db.no_map, gap: NoGps }) },
								{ name: "${a.name} map loading at ${GateKit.size_name(sz)}", model: { ..base, map: { ..base.map, data: Db.no_map, load: Loading } } },
								{ name: "${a.name} map with a failed read at ${GateKit.size_name(sz)}", model: with_data(base, { ..Db.no_map, err: Str.repeat("could not read the routes: ", 8) }) },
							]
						},
					),
				),
			),
		)

	# the map's card at the default window for every athlete: up for a
	# route of each family's longest sport type and of a sport no family
	# holds, its name as long as the cap lets one be, with a measured power
	# and without, in every state, anchored at the map's middle, at each of
	# its corners and past each of its edges, where a pan leaves a clicked
	# point; and in heat and play at the middle
	card_models : List({ name : Str, model : Ui.Model })
	card_models = {
		sports = List.append(List.map(Sports.families, |fam| List.fold(fam.sports, "", |w, s| if (Str.count_utf8_bytes(s) > Str.count_utf8_bytes(w)) s else w)), GateKit.rare)
		states = [{ n: "ready", st: Ready }, { n: "opening", st: Opening }, { n: "without a trace", st: NoTrace }]
		List.join(
			List.map(
				GateKit.athletes,
				|a| {
					base = with_data({ ..GateKit.athlete_model(a, GateKit.default_size), view: 10 }, map_fixture)
					r = Map.rect_of(base)
					c = Map.cam(base)
					spots = [{ n: "middle", x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }, { n: "top left", x: r.x + 1.0, y: r.y + 1.0 }, { n: "top right", x: r.x + r.w - 1.0, y: r.y + 1.0 }, { n: "bottom left", x: r.x + 1.0, y: r.y + r.h - 1.0 }, { n: "bottom right", x: r.x + r.w - 1.0, y: r.y + r.h - 1.0 }, { n: "left of the map", x: r.x - 300.0, y: r.y + r.h / 2.0 }, { n: "right of the map", x: r.x + r.w + 300.0, y: r.y + r.h / 2.0 }, { n: "above the map", x: r.x + r.w / 2.0, y: r.y - 300.0 }, { n: "below the map", x: r.x + r.w / 2.0, y: r.y + r.h + 300.0 }]
					up = |sport, watts, st, sx, sy, v| {
						s = { ..route_session, sport, watts }
						{ ..base, view: v, map: { ..base.map, data: { ..map_fixture, routes: List.map(map_fixture.routes, |l| { ..l, session: s }) }, card: Open({ id: s.id, at: Geo.to_world(c, r, sx, sy), state: st }) } }
					}
					per_sport = List.join(
						List.map(
							sports,
							|sp| List.join(
								List.map(
									states,
									|s0| List.join(
										List.map(
											spots,
											|p0| [
												{ name: "${a.name} card for a ${sp} ${s0.n} at the ${p0.n}", model: up(sp, 0, s0.st, p0.x, p0.y, 10) },
												{ name: "${a.name} card for a ${sp} with power ${s0.n} at the ${p0.n}", model: up(sp, 1234, s0.st, p0.x, p0.y, 10) },
											],
										),
									),
								),
							),
						),
					)
					modes = List.map([11, 12], |v| { name: "${a.name} card in view ${U8.to_str(v)}", model: up("Ride", 1234, Ready, r.x + r.w / 2.0, r.y + r.h / 2.0, v) })
					List.concat(per_sport, modes)
				},
			),
		)
	}

	# a card's failures: a line outside the card or over another, the card
	# outside the map, or no card where one is up
	card_judge : Ui.Model, Scene.Measure -> List(Str)
	card_judge = |m, ms|
		match Map.card(m, ms) {
			Ok(cd) => List.concat(Labels.check(Scene.owned(Labels.place(cd.lines, { boxes: [], segs: [] }))), if (Labels.inside(cd.box, Map.rect_of(m))) [] else ["the card leaves the map"])
			Err(_) => ["no card is up"]
		}
}

# The map's overlays sit on chips no place name enters: in both faces, the
# corner's chip and the key's chip lie inside the map and share no area
# with any place name the view draws, the clock and the key's words lie on
# their chips, and every mode draws its key over routes: routes names its
# sports, heat runs "fewer passes" to "more passes", playback names the
# part still ahead and runs "slower" to "faster", beside the corner's chip
# when the corner holds one, and no key over a map with no route.
expect {
	ok = |measure|
		List.all(
			GateMap.map_models,
			|e| {
				m = e.model
				r = Map.rect_of(m)
				chips = Map.overlay_chips(m, measure)
				names = MapNames.owned(Map.names(m, Map.cam(m), measure))
				placed = Map.scene(m, measure)
				key_words = List.keep_if(placed, |p| List.contains(["fewer passes", "more passes", "slower", "faster"], p.item.text))
				sports = List.map(Map.sport_items(m.map.data.routes), |i| i.word)
				named = List.keep_if(placed, |p| p.item.text == Map.ahead_text or (m.view == 10 and List.contains(sports, p.item.text)))
				words = List.join([key_words, named, List.keep_if(placed, |p| Str.ends_with(p.item.text, "into each session"))])
				inside = List.all(chips, |c| Labels.inside(c, r) and List.contains(Map.held(m, measure), c))
				clear = List.all(chips, |c| List.all(names, |n| !(Labels.intersects(c, n.box))))
				held = List.all(words, |w| List.any(chips, |c| Labels.inside(w.box, c)))
				corner = match Map.corner_chip(m, measure) {
					Ok(_) => 1
					Err(_) => 0
				}
				routes = !(List.is_empty(m.map.data.routes))
				pair = if (!(routes)) [] else if (m.view == 11) ["fewer passes", "more passes"] else if (m.view == 12) ["slower", "faster"] else []
				keyed = List.map(key_words, |w| w.item.text) == pair and List.len(chips) == (if (routes) 1 else 0) + corner and (!(routes) or m.view == 11 or !(List.is_empty(named)))
				inside and clear and held and keyed
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure) and List.any(GateMap.map_models, |e| e.model.view == 10) and List.any(GateMap.map_models, |e| e.model.view == 11) and List.any(GateMap.map_models, |e| e.model.view == 12)
}

# The corner's chip is sized to the text it backs: in the map, in heat
# and in playback, in both faces, a note longer than the playback clock
# lies inside the chip drawn in the map's top-left corner, and the chip
# is no wider than the note and its padding.
expect {
	long = "could not read the routes: the database is held by another program"
	ok = |measure|
		List.all(
			List.keep_if(GateMap.map_models, |e| e.model.view == 10 and !(List.is_empty(e.model.map.data.routes))),
			|e| List.all(
				[10, 11, 12],
				|v| {
					m = { ..e.model, view: v, map: { ..e.model.map, data: { ..e.model.map.data, err: long } } }
					clock_w = match Map.corner_text({ ..e.model, view: 12, map: { ..e.model.map, cache_err: "" } }) {
						Ok(it) => Scene.width(measure, it)
						Err(_) => 0.0
					}
					notes = List.keep_if(Map.scene(m, measure), |p| p.item.text == long or Str.starts_with(p.item.text, "could not read the routes"))
					match Map.corner_chip(m, measure) {
						Ok(c) =>
							List.len(notes) == 1
								and List.contains(Map.overlay_chips(m, measure), c)
								and List.all(notes, |n| n.box.w > clock_w + 1.0 and Labels.inside(n.box, c) and c.w <= n.box.w + 2.0 * Map.chip_pad + 0.01)
						Err(_) => Bool.False
					}
				},
			),
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure)
}

# the map's gate, over every map fixture
expect GateKit.failures(|m| GateKit.judge(Map.owned(m, GateKit.measure), Map.marks(m, GateKit.measure)), GateMap.map_models) == []

# The map's data lines draw through Chart, each a chart line: a route in
# its sport's colour, a heat pass in the counting ink, and a playback
# strip in its band's step of the speed ramp, the one labelled exception,
# a band past the ramp on its last step.
expect {
	m = ((List.first(GateMap.map_models)) ?? { name: "", model: GateKit.empty_model({ w: 980.0, h: 600.0 }) }).model
	c = Map.cam(m)
	role = |s|
		match s {
			Line(l) => Ok(l.role)
			_ => Err(NotLine)
		}
	routes = Map.route_series(m, c, Map.route_role)
	passes = Map.route_series(m, c, |_l| Count)
	speed = Map.speed_series(m, c)
	!(List.is_empty(routes)) and List.all(routes, |s| role(s) == Ok(Sport("Ride")))
		and List.len(passes) == List.len(routes) and List.all(passes, |s| role(s) == Ok(Count)) and Chart.color(Count) == Theme.count_c
		and !(List.is_empty(speed)) and List.all(speed, |s| role(s) == Ok(Speed(2)) or role(s) == Ok(Speed(3)))
		and List.map([0, 1, 2, 3, 4, 9], |i| Chart.color(Speed(i))) == List.append(Theme.speed_ramp, Theme.alarm_c)
		and Chart.color(Sport("Ride")) == Theme.sport_color("Ride")
}

# a playback marker's polygon departs from its circle by under half a
# pixel at the largest UI scale the window takes, for the halo and for
# both heads
expect {
	k = (DisplayScale.layout(DisplayScale.adjust(DisplayScale.default_percent + 1000, Larger), { w: 99999.0, h: 99999.0 })).scale
	(Map.strays(1.0, 2, 4.0) - 4.9348).abs() < 0.001 and k >= 2.0 and List.all([Theme.head_halo_r, Theme.head_r, Theme.head_done_r], |r| Map.strays(r, Marks.disc_sides(r), k) < 0.5)
}

# the map's keys key routes, so a map with none draws neither heat's nor
# playback's; the empty map's note names why it is empty, a sentence of
# its own for each gap, and the one an indoor athlete's synced sessions
# leave never says a sync will fetch a route. Beside a coach agent no gap's
# note names a command; without one only a fetch the U key cannot make does
expect {
	base = GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 11 }, GateMap.map_fixture)
	keys = |m| List.map(Map.owned(m, GateKit.measure), |o| o.key)
	coached = |m| { ..m, coach: { ..m.coach, on: Bool.True, found: Bool.True, agents: { claude: Bool.True, codex: Bool.False, agy: Bool.False } } }
	empty_with = |gap, agent| {
		m = GateMap.with_data({ ..base, view: 10 }, { ..Db.no_map, gap })
		keys(if (agent) coached(m) else m)
	}
	gaps = [NothingSynced, Owed, Unread, NoGps]
	texts = |agent| List.map(gaps, |g| Map.no_routes_text(g, agent))
	key_words = ["'fewer passes'", "'more passes'", "'slower'", "'faster'"]
	keyless = |m| List.all(key_words, |w| !(List.contains(keys(m), w)))
	List.contains(keys(base), "'fewer passes'") and List.contains(keys(base), "'more passes'")
		and keyless(GateMap.with_data(base, Db.no_map)) and keyless(GateMap.with_data({ ..base, view: 12 }, Db.no_map))
		and List.all([Bool.True, Bool.False], |a| List.all(gaps, |g| List.contains(empty_with(g, a), "'${Map.no_routes_text(g, a)}'")))
		and List.all([Bool.True, Bool.False], |a| List.all(texts(a), |t| List.len(List.keep_if(texts(a), |u| u == t)) == 1))
		and List.all(gaps, |g| !(Say.names_command(Map.no_routes_text(g, Bool.True))) and List.all(empty_with(g, Bool.True), |k| !(Say.names_command(k))))
		and List.all([NothingSynced, Owed, NoGps], |g| !(Say.names_command(Map.no_routes_text(g, Bool.False))))
		and !(Str.contains(Map.no_routes_text(NoGps, Bool.False), "fetches"))
}

# a route an ocean from the rest leaves the map opening on the rest: every
# point of the home route lies inside the map at every size
expect List.all(
	GateKit.sizes,
	|sz| {
		m = GateMap.with_data({ ..GateKit.empty_model(sz), view: 10 }, GateMap.madrid_fixture)
		r = Map.rect_of(m)
		c = Map.cam(m)
		List.all(
			[{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }],
			|p| {
				s = Geo.to_screen(c, r, p)
				s.x >= r.x and s.x <= r.x + r.w and s.y >= r.y and s.y <= r.y + r.h
			},
		)
	},
)

# the street map's note: on its way while the view's tiles are fetched, gone
# once they draw, there-is-none once they failed with the source
# unreachable, and gone in playback
expect List.all(
	GateKit.sizes,
	|sz| {
		base = GateMap.with_data({ ..GateKit.empty_model(sz), view: 10 }, GateMap.map_fixture)
		Map.base_note(base) == Map.fetching_text
			and Map.base_note(GateMap.with_tiles(base, Fetching, Known("t"))) == Map.fetching_text
			and Map.base_note(GateMap.with_tiles(base, Waiting, Asking)) == Map.fetching_text
			and Map.base_note(GateMap.with_tiles(base, Drawn(Mvt.empty), Known("t"))) == ""
			and Map.base_note(GateMap.with_tiles(base, Failed(0), Unreachable(0))) == Map.no_base_text
			and Map.base_note(GateMap.with_tiles(base, Waiting, Unreachable(0))) == Map.no_base_text
			and Map.base_note({ ..base, view: 12 }) == ""
	},
)

# a view's capture waits for its tiles: not while one is fetched, and once
# each is drawn or nothing more is coming
expect List.all(
	GateKit.sizes,
	|sz| {
		base = GateMap.with_data({ ..GateKit.empty_model(sz), view: 10 }, GateMap.map_fixture)
		!(Map.tiles_settled(base)) and !(Map.tiles_settled(GateMap.with_tiles(base, Fetching, Known("t"))))
			and Map.tiles_settled(GateMap.with_tiles(base, Drawn(Mvt.empty), Known("t"))) and Map.tiles_settled(GateMap.with_tiles(base, Failed(0), Unreachable(0)))
			and Map.tiles_settled(GateMap.with_data(base, Db.no_map))
	},
)

# every map mode at the size the window opens, judged in the built-in face,
# which runs wider than the brand faces: the title and every note still
# keep apart
expect GateKit.failures(|m| GateKit.judge(Map.owned(m, GateKit.builtin_measure), Map.marks(m, GateKit.builtin_measure)), List.keep_if(GateMap.map_models, |e| Str.ends_with(e.name, " at ${GateKit.size_name(GateKit.default_size)}"))) == []

# the map's card holds its lines inside it and apart, and stays inside the
# map, at the default window in the brand faces and in the built-in face
expect GateKit.failures(|m| GateMap.card_judge(m, GateKit.measure), GateMap.card_models) == []
expect GateKit.failures(|m| GateMap.card_judge(m, GateKit.builtin_measure), GateMap.card_models) == []

# the name models hold names in both faces, and the gate above judges them,
# each placed name being among the boxes the view owns: the opening and
# playback name places and streets, a street turned among them; the wide
# view names its cities and towns alone; street level names streets, turned
# ones among them, and no city; and the bent road is named nowhere. The
# models with a card up, which takes room from the names, are judged by the
# check below.
expect List.all(
	[GateKit.measure, GateKit.builtin_measure],
	|measure| List.all(
		List.keep_if(GateMap.map_models, |e| Str.contains(e.name, "with its names") and !(Str.contains(e.name, "and a card")) and Str.ends_with(e.name, " at ${GateKit.size_name(GateKit.default_size)}")),
		|e| {
			ns = List.map(Map.names(e.model, Map.cam(e.model), measure), |p| { text: p.item.item.text, turned: p.item.angle != 0.0 })
			keys = List.map(Map.owned(e.model, measure), |o| o.key)
			named = |t| List.any(ns, |n| n.text == t)
			turned = List.any(ns, |n| n.turned)
			shape =
				if Str.contains(e.name, "wide") {
					!(List.is_empty(ns)) and List.all(ns, |n| n.text == "Chicago" or n.text == "Oak Park")
				} else if Str.contains(e.name, "street level") {
					turned and !(named("Chicago")) and List.any(ns, |n| Str.ends_with(n.text, "Street") or Str.ends_with(n.text, "Road") or Str.ends_with(n.text, "Avenue"))
				} else {
					turned and (named("Chicago") or named("Pilsen") or named("Ukrainian Village")) and List.any(ns, |n| Str.ends_with(n.text, "Road") or Str.ends_with(n.text, "Avenue") or Str.ends_with(n.text, "Street"))
				}
			shape and !(named("Lake Shore Drive")) and List.all(ns, |n| List.contains(keys, "'${n.text}'"))
		},
	),
)

# the room a card takes from the names, which repaints the picture when it
# changes: none with no card, the same for a card whose name is its widest
# line from opening to ready, and another for a card that grows when its
# last line outgrows the name, or that opens somewhere else
expect {
	base = GateMap.with_data({ ..GateKit.empty_model(GateKit.default_size), view: 10 }, GateMap.map_fixture)
	r = Map.rect_of(base)
	mid = { x: r.x + r.w / 2.0, y: r.y + r.h / 2.0 }
	up = |st, x| {
		c = GateMap.with_card(base, x, mid.y)
		{ ..c, map: { ..c.map, card: Map.with_state(c.map.card, st) } }
	}
	short = |m| { ..m, map: { ..m.map, data: { ..m.map.data, routes: List.map(m.map.data.routes, |l| { ..l, session: { ..l.session, name: "Loop" } }) } } }
	key = |m| Map.card_key(m, GateKit.measure)
	key(base) == ""
		and key(up(Opening, mid.x)) == key(up(Ready, mid.x)) and key(up(Ready, mid.x)) != ""
		and key(short(up(Opening, mid.x))) != key(short(up(Ready, mid.x)))
		and key(GateMap.with_card(base, mid.x, mid.y - 60.0)) != key(up(Ready, mid.x))
}

# the highlighted route, drawn straight to the screen, is cut to the map:
# close in, where the route runs far past the map's edges, every point it
# draws lies inside the map, and some of the route was cut away
expect {
	base0 = { ..GateKit.empty_model(GateKit.default_size), view: 10 }
	base = { ..base0, map: { ..base0.map, data: GateMap.map_fixture, moved: Bool.True, cam: { cx: 0.0, cy: 0.0, mpp: 1.0 } } }
	r = Map.rect_of(base)
	m = GateMap.with_card(base, r.x + r.w / 2.0, r.y + r.h / 2.0)
	c = Map.cam(m)
	match List.first(GateMap.map_fixture.routes) {
		Ok(l) => {
			parts = Map.picked_parts(m, c, l)
			whole = Geo.strip(c, r, l.pts, 1.0)
			inside = |p| p.x >= r.x - 0.01 and p.x <= r.x + r.w + 0.01 and p.y >= r.y - 0.01 and p.y <= r.y + r.h + 0.01
			!(List.is_empty(parts)) and List.all(List.join(parts), inside) and List.any(whole, |p| !(inside(p)))
		}
		Err(_) => Bool.False
	}
}

# a card up over a map of names, at the middle and held inside the map at
# its edges, is judged with them, in both faces at every size: the view's
# text, the names and the card's lines hold no two boxes overlapping and
# none outside its region, and no name covers the card
expect List.all(
	[GateKit.measure, GateKit.builtin_measure],
	|measure| List.all(
		List.keep_if(GateMap.map_models, |e| Str.contains(e.name, "with its names and a card")),
		|e| {
			ns = Map.names(e.model, Map.cam(e.model), measure)
			match Map.card(e.model, measure) {
				Ok(cd) => {
					lines = Scene.owned(Labels.place(cd.lines, { boxes: [], segs: [] }))
					!(List.is_empty(ns)) and Labels.check(List.concat(Map.owned(e.model, measure), lines)) == [] and Labels.covers(MapNames.owned(ns), [{ key: "the card", box: cd.box }]) == []
				}
				Err(_) => Bool.False
			}
		},
	),
)

# no name of a name model is drawn over its route: the fixture's route on
# screen, taken from the fixture itself, meets no placed name's turned box
expect List.all(
	List.keep_if(GateMap.map_models, |e| Str.contains(e.name, "with its names")),
	|e| {
		c = Map.cam(e.model)
		r = Map.rect_of(e.model)
		route = List.map(GateMap.map_fixture.routes, |l| Geo.strip(c, r, l.pts, 1.0))
		g = MapNames.grid(r, route, |p| p)
		List.all(
			Map.names(e.model, c, GateKit.measure),
			|p| !(MapNames.blocked(g, { x: p.box.x + p.box.w / 2.0, y: p.box.y + p.box.h / 2.0 }, p.item.w, p.item.item.size, p.item.angle)),
		)
	},
)

# a cache the window cannot write is named on the map in place of the
# playback clock, and a map whose cache works names nothing
expect List.all(
	GateKit.sizes,
	|sz| {
		base = GateMap.with_data({ ..GateKit.empty_model(sz), view: 12 }, GateMap.map_fixture)
		said = |m| List.map(Map.owned(m, GateKit.measure), |o| o.key)
		failing = said({ ..base, map: { ..base.map, cache_err: "could not keep a street-map tile: disk I/O error" } })
		List.contains(failing, "'could not keep a street-map tile: disk I/O error'") and !(List.any(failing, |k| Str.contains(k, "into each session")))
			and !(List.any(said(base), |k| Str.contains(k, "could not")))
	},
)

# on the map a click on a route opens its card, a click on the card or
# Enter opens its session, Esc and a click that picks nothing close it, a
# card waiting on its session or with no trace opens nothing, and a card
# whose route is no longer loaded closes and opens nothing; off the map
# the card is left as it is, neither up nor named in the focus row
expect {
	base = GateMap.with_data({ ..GateKit.empty_model(GateKit.default_size), view: 10 }, GateMap.map_fixture)
	r = Map.rect_of(base)
	c = Map.cam(base)
	on = Geo.to_screen(c, r, { x: 1200.0, y: 400.0 })
	off = { x: r.x + 5.0, y: r.y + r.h - 5.0 }
	keys = { enter: Bool.False, esc: Bool.False }
	id_of = |cd|
		match cd {
			Open(o) => o.id
			Closed => -1
		}
	opened = Map.act(base, Ok(on), keys, GateKit.measure)
	up = { ..base, map: { ..base.map, card: opened.card } }
	inside = match Map.card(up, GateKit.measure) {
		Ok(cd) => { x: cd.box.x + cd.box.w / 2.0, y: cd.box.y + cd.box.h / 2.0 }
		Err(_) => off
	}
	held = |st| { ..up, map: { ..up.map, card: Map.with_state(up.map.card, st) } }
	gone = { ..up, map: { ..up.map, card: Open({ id: 99, at: { x: 0.0, y: 0.0 }, state: Ready }) } }
	id_of(opened.card) == 1 and opened.open == -1
		and (Map.act(up, Ok(inside), keys, GateKit.measure)).open == 1
		and (Map.act(up, Err(NoClick), { ..keys, enter: Bool.True }, GateKit.measure)).open == 1
		and id_of((Map.act(up, Err(NoClick), { ..keys, esc: Bool.True }, GateKit.measure)).card) == -1
		and id_of((Map.act(up, Ok(off), keys, GateKit.measure)).card) == -1
		and (Map.act(held(Opening), Err(NoClick), { ..keys, enter: Bool.True }, GateKit.measure)).open == -1
		and (Map.act(held(NoTrace), Ok(inside), keys, GateKit.measure)).open == -1
		and (Map.act(gone, Err(NoClick), { ..keys, enter: Bool.True }, GateKit.measure)).open == -1 and id_of((Map.act(gone, Err(NoClick), keys, GateKit.measure)).card) == -1
		and id_of((Map.act({ ..up, view: 2 }, Ok(on), keys, GateKit.measure)).card) == 1
		and Map.card_up(up) and Map.card_up({ ..up, view: 12 }) and !(Map.card_up({ ..up, view: 2 })) and !(Map.card_up(base))
		and Map.map_focus(up) == 1 and Map.map_focus({ ..up, view: 2 }) == -1 and Map.map_focus(base) == -1
		and Map.waiting_on(held(Opening).map.card) == 1 and Map.waiting_on(up.map.card) == -1
}

# An athlete with one place sees the map as it always was: no row of
# places, the title where it stood, no N in the footer, the chip row's
# marks the modes' alone, nothing named in the focus row, and the opening
# camera whatever place the state holds; at every size.
expect List.all(
	GateKit.sizes,
	|sz| {
		m = GateMap.with_data({ ..GateKit.empty_model(sz), view: 10 }, GateMap.map_fixture)
		one = List.len(m.map.data.places) == 1
		no_row = match Map.place_row(m) {
			Ok(_) => Bool.False
			Err(_) => Bool.True
		}
		one and no_row and Map.title_end(m) == Map.switch_x(m.win.w) and Map.chip_marks(m) == Segmented.marks(Map.control(10, m.win.w))
			and List.all([10, 11, 12], |v| Map.hint_for(v, Map.places_shown({ ..m, view: v })) == Map.hint_text(v) and !(Str.contains(Map.hint_text(v), "N next place")))
			and Map.focus_place(m) == "" and Map.focus_places(m) == ""
			and Map.cam(m) == Geo.opening(m.map.data.fit, m.map.data.focus, Map.fit_rect_of(m)) and Map.cam({ ..m, map: { ..m.map, place: 1 } }) == Map.cam(m)
	},
)

# With a home and a trip the map opens on the home exactly as the cluster
# of the densest cell puts it (Geo.opening), at every size.
expect List.all(
	GateKit.sizes,
	|sz| {
		home = GateMap.on_trip({ ..GateKit.empty_model(sz), view: 10 }, Bool.False, 0)
		starts = List.map(GateMap.trip_fixture.routes, |l| { start: (List.first(l.pts)) ?? { x: 0.0, y: 0.0 }, box: l.box })
		Map.cam(home) == Geo.opening(GateMap.trip_fixture.fit, Geo.focus(starts), Map.fit_rect_of(home))
	},
)

# Opened on the home, every home point is inside the map, and the trip's
# points are inside it exactly where the map is wide enough to fit every
# route at its widest zoom, as on a wide display; at every size.
expect List.all(
	GateKit.sizes,
	|sz| {
		home = GateMap.on_trip({ ..GateKit.empty_model(sz), view: 10 }, Bool.False, 0)
		r = Map.rect_of(home)
		List.all(GateMap.trip_home_pts, |p| GateMap.on_map(home, p)) and List.any(GateMap.trip_away_pts, |p| GateMap.on_map(home, p)) == Geo.fits(GateMap.trip_fixture.fit, r)
	},
)

# Opened on the trip, every trip point is inside the map and no home point
# is, at every size, the coach panel's share included.
expect List.all(
	GateKit.sizes,
	|sz| {
		away = GateMap.on_trip({ ..GateKit.empty_model(sz), view: 10 }, Bool.True, 1)
		List.all(GateMap.trip_away_pts, |p| GateMap.on_map(away, p)) and !(List.any(GateMap.trip_home_pts, |p| GateMap.on_map(away, p)))
	},
)

# The row names both places by their sports until a tile names them, each
# with its routes and its newest day, the home first.
expect {
	m = GateMap.on_trip({ ..GateKit.empty_model(GateKit.default_size), view: 10 }, Bool.False, 0)
	MapPlaces.labels(m.map.data.places, m.map.names) == ["Ride 3, Oct 20", "Run 2, Dec 14"]
}

# Once the street map names them, the row names both places by their towns.
expect {
	m = GateMap.on_trip({ ..GateKit.empty_model(GateKit.default_size), view: 10 }, Bool.True, 1)
	MapPlaces.labels(m.map.data.places, m.map.names) == ["Homeville 3, Oct 20", "Tripton 2, Dec 14"]
}

# The row of places sits on the chip row, above the map, between the modes
# and the content's right edge, so it covers no route; the open place is
# among the places it shows; and its button names the list when every
# place has a tab, counts every place the row leaves out, or stands alone
# for the open place, at every size, beside the coach panel and at the
# narrowest share; the footer names N and the slash while there is a place
# to go to.
expect List.all(
	List.keep_if(GateMap.map_models, |e| Str.contains(e.name, "a home and a trip") or Str.contains(e.name, "open on the trip")),
	|e| {
		m = e.model
		n = List.len(m.map.data.places)
		match Map.place_row(m) {
			Ok(row) => {
				shown = List.len(row.shown)
				above = row.control.box.y + row.control.box.h <= (Map.rect_of(m)).y
				within = row.control.box.x >= Theme.edge_l and row.more.control.box.x + row.more.control.box.w <= Map.switch_x(m.win.w) - Theme.group_gap + 0.01 and row.end == Map.switch_x(m.win.w) - Theme.group_gap
				named = if (row.more.single) shown == 0 else shown <= n and row.more.label == Map.world_label
				open_shown = shown == 0 or List.contains(row.shown, m.map.place)
				above and within and named and open_shown and Str.contains(Map.hint_line(m), "N next place   / find place")
			}
			Err(_) => Bool.False
		}
	},
)

# the focus row names the open place and every place as the row writes
# them, while a map mode shows them, and nothing on another view
expect {
	m = GateMap.on_trip({ ..GateKit.empty_model(GateKit.default_size), view: 12 }, Bool.True, 1)
	Map.focus_place(m) == "Tripton 2, Dec 14" and Map.focus_places(m) == "Homeville 3, Oct 20\nTripton 2, Dec 14"
		and Map.focus_place({ ..m, map: { ..m.map, place: 0 } }) == "Homeville 3, Oct 20"
		and Map.focus_place({ ..m, view: 2 }) == "" and Map.focus_places({ ..m, view: 2 }) == ""
}

# The map's hints name its zoom. In the face the window draws, every hint
# is whole at every size the views fill alone, and in the wider built-in
# face only the window's keys drop off its end. Beside the open coach
# panel the zoom keeps its place in both faces wherever the views are 600
# wide or more. Where they are 500 to 600 wide, as at the default split of
# the default window at the default scale, it keeps its place in the face
# the window draws for routes and heat, while playback's line, which opens
# with P, keeps P and drops the keys after the first two.
expect {
	zoom = "scroll or +/- zoom"
	hints = [Map.hint_text(10), Map.hint_text(11), Map.hint_text(12), Map.hint_for(10, Bool.True), Map.hint_for(12, Bool.True)]
	room = |w| Chrome.foot_room({ w, h: 600.0 })
	drawn = |on, pane, face, t, w| Str.join_with(Chrome.foot_groups(on, pane, face, room(w), t), "   ")
	open = { ..Pane.closed, open: Bool.True }
	own = |t| List.keep_if(Str.split_on(t, "   "), |g| g != "" and !(Chrome.is_window_key(g)))
	alone = List.keep_if(GateKit.sizes, |sz| !(GateKit.beside(sz)))
	beside_ok = |t, sz|
		if sz.w >= 600.0 {
			Str.contains(drawn(Bool.True, open, GateKit.measure, t, sz.w), zoom) and Str.contains(drawn(Bool.True, open, GateKit.builtin_measure, t, sz.w), zoom)
		} else if sz.w >= 500.0 and !(Str.starts_with(t, "P pause")) {
			Str.contains(drawn(Bool.True, open, GateKit.measure, t, sz.w), zoom)
		} else {
			Bool.True
		}
	List.all(
		hints,
		|t| Str.contains(t, zoom)
			and List.all(alone, |sz| drawn(Bool.False, Pane.closed, GateKit.measure, t, sz.w) == t and List.all(own(t), |g| Str.contains(drawn(Bool.False, Pane.closed, GateKit.builtin_measure, t, sz.w), g)))
			and List.all(GateKit.panel_sizes, |sz| beside_ok(t, sz)),
	)
		and List.any(GateKit.panel_sizes, |sz| sz.w >= 500.0 and sz.w < 600.0) and List.any(GateKit.panel_sizes, |sz| sz.w >= 600.0)
}

# Above the list of places, beside the open coach panel with the views
# holding the keyboard, the footer keeps the click that picks a place at
# every size the gate lays the panel out at, Escape's step back too
# wherever the views are 500 wide or more, as at the default split of the
# default window, and the click into a group from 600 wide, in the face the
# window draws; with the panel closed the whole line fits every size the
# views fill alone.
expect {
	room = |w| Chrome.foot_room({ w, h: 600.0 })
	drawn = |on, pane, w| Str.join_with(Chrome.foot_groups(on, pane, GateKit.measure, room(w), Map.above_hint), "   ")
	open = { ..Pane.closed, open: Bool.True }
	List.all(
		GateKit.panel_sizes,
		|sz| Str.contains(drawn(Bool.True, open, sz.w), "click a place to open")
			and (sz.w < 500.0 or Str.contains(drawn(Bool.True, open, sz.w), "ESC back, then close"))
			and (sz.w < 600.0 or Str.contains(drawn(Bool.True, open, sz.w), "click a group to zoom in")),
	)
		and List.any(GateKit.panel_sizes, |sz| sz.w >= 500.0 and sz.w < 600.0)
		and List.all(List.keep_if(GateKit.sizes, |sz| !(GateKit.beside(sz))), |sz| drawn(Bool.False, Pane.closed, sz.w) == Map.above_hint)
}

# the map ends on the content's right edge and starts where every card
# does, a title row lower where the modes' titles take their own row
# (Map.title_below), and an opening fits the routes clear of the rows its
# overlays take
expect List.all(
	GateKit.sizes,
	|sz| {
		r = Map.rect(sz)
		f = Map.fit_rect(sz)
		(r.x + r.w - Theme.right_edge(sz.w)).abs() < 0.01 and r.y == 100.0 + (if (Map.title_below(sz.w)) Map.title_row else 0.0) and f.y == r.y + 32.0 and f.h == r.h - 64.0
	},
)

# the empty map's line starts 16 inside the map's corner, as every card's
# text does
expect {
	base = GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 10 }, { ..Db.no_map, gap: NoGps })
	r = Map.rect_of(base)
	List.any(Map.scene(base, GateKit.measure), |p| p.item.text == Map.no_routes_text(NoGps, Bool.False) and (p.box.x - (r.x + Theme.card_pad)).abs() < 0.5)
}

# the routes mode names every sport whose colour its routes wear, once a
# colour, and playback names the faint part not yet travelled before its
# speed ramp
expect {
	base = GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 10 }, GateMap.map_fixture)
	keys = |m| List.map(Map.owned(m, GateKit.measure), |o| o.key)
	items = Map.sport_items(base.map.data.routes)
	!(List.is_empty(items))
		and List.all(items, |i| List.contains(keys(base), "'${i.word}'"))
		and List.all(items, |i| List.len(List.keep_if(items, |j| j.color == i.color)) == 1)
		and List.contains(keys({ ..base, view: 12 }), "'${Map.ahead_text}'")
		and !(List.contains(keys({ ..base, view: 11 }), "'${Map.ahead_text}'"))
}

# beside the coach panel the modes' titles take their own row under the
# switch, at their size, and the map starts under it
expect {
	m = GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, { w: 500.0, h: 566.0 }), view: 10 }, GateMap.map_fixture)
	placed = Map.scene(m, GateKit.measure)
	Map.title_below(500.0) and !(Map.title_below(1280.0))
		and List.any(placed, |p| p.item.text == Map.title_text(10) and p.item.size == 15.0 and p.box.y + p.box.h <= (Map.rect_of(m)).y)
}

# an empty map's note keeps every word at every size, the sizes beside the
# coach panel included: where it runs past the map's insets it wraps onto
# lines of its own inside the map, each under the last, and never ends cut
expect {
	gaps = [NothingSynced, Owed, Unread, NoGps]
	sizes = List.concat(GateKit.panel_sizes, GateKit.sizes)
	lines_of = |m| {
		r = Map.rect_of(m)
		List.keep_if(Map.scene(m, GateKit.measure), |p| Labels.same(p.region, r) and p.item.size == 13.0)
	}
	whole = |m, gap| {
		r = Map.rect_of(m)
		ls = lines_of(m)
		text = Map.no_routes_text(gap, Chrome.answers(m))
		Str.join_with(List.map(ls, |p| p.item.text), " ") == text
			and List.all(ls, |p| Labels.inside(p.box, r) and !(Str.ends_with(p.item.text, "...")))
			and List.all(List.map_with_index(ls, |p, i| { p, i }), |a| a.i == 0 or (List.get(ls, a.i - 1)).map_ok(|q| q.box.y + q.box.h <= a.p.box.y + 0.01) == Ok(Bool.True))
	}
	models = List.join(List.map(sizes, |sz| List.map(gaps, |gap| { gap, m: GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, sz), view: 10 }, { ..Db.no_map, gap }) })))
	List.all(models, |e| whole(e.m, e.gap)) and List.any(models, |e| List.len(lines_of(e.m)) > 1)
}

# The map's title row: in every mode at every gated size the switch ends
# on the content's right edge, the places row and its button left of it,
# and the lead starts on the left (GateLook.judge_title).
expect GateKit.failures(|m| GateLook.judge_title(m.win.w, m.view, Map.scene(m, GateKit.measure), Map.marks(m, GateKit.measure)), GateMap.map_models) == []
