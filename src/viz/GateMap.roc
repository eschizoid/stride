import core.Sports
import map.Geo
import map.Mvt
import map.Tiles
import Chart
import Db
import DisplayScale
import GateKit
import Labels
import Map
import MapNames
import Marks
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
		{
			routes: [{ kind: Db.route_kind, pts: route, ts: [0.0, 300.0, 600.0], far: route, fts: [0.0, 300.0, 600.0], bands: [2, 3], fbands: [], box: Geo.box_of(route), session: route_session }],
			origin: Geo.merc(41.88, -87.63),
			fit: Geo.box_of(route),
			focus: Geo.focus([{ start: { x: 0.0, y: 0.0 }, box: Geo.box_of(route) }]),
			err: "",
			gap: Owed,
		}
	}

	# the same home route with one more standing in for Madrid, 9,389 km east
	# and 250 km south of a home near Chicago in projected metres
	madrid_fixture : Db.MapData
	madrid_fixture = {
		home = [{ x: 0.0, y: 0.0 }, { x: 1200.0, y: 400.0 }, { x: 2600.0, y: -300.0 }]
		away = [{ x: 9389000.0, y: -250000.0 }, { x: 9390000.0, y: -249500.0 }]
		lines = [{ kind: Db.route_kind, pts: home, ts: [0.0, 300.0, 600.0], far: home, fts: [0.0, 300.0, 600.0], bands: [2, 2], fbands: [2, 2], box: Geo.box_of(home), session: route_session }, { kind: Db.route_kind, pts: away, ts: [0.0, 400.0], far: away, fts: [0.0, 400.0], bands: [2], fbands: [2], box: Geo.box_of(away), session: { ..route_session, id: 2, start: route_session.start - 86400 } }]
		{
			routes: lines,
			origin: Geo.merc(41.88, -87.63),
			fit: List.fold(lines, Geo.no_box, |b, l| Geo.union(b, l.box)),
			focus: Geo.focus(List.keep_oks(lines, |l| (List.first(l.pts)).map_ok(|p| { start: p, box: l.box }))),
			err: "",
			gap: Owed,
		}
	}

	# A tile of names, in tile units: a place of every kind, among them a
	# long name, and a street of every kind, level, upright, slanting, and
	# one bent too often to name. Drawn on every cell of a view, each name
	# repeats a tile apart, so the placer meets crowds of every kind.
	names_tile : Mvt.Tile
	names_tile = {
		place = |kind, rank, text, x, y| { kind, rank, text, pts: [{ x, y }] }
		street = |kind, text, pts| { kind, rank: 0, text, pts }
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
	with_card = |m, sx, sy| { ..m, map: { ..m.map, card: Open({ id: route_session.id, at: Geo.to_world(Map.cam(m), Map.rect(m.win), sx, sy), state: Ready }) } }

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
								{ name: "${a.name} map with its names and a card at the middle at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w / 2.0, Map.rect(base.win).y + Map.rect(base.win).h / 2.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the top left at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + 1.0, Map.rect(base.win).y + 1.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the right edge at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w - 1.0, Map.rect(base.win).y + Map.rect(base.win).h / 2.0), StateMap.unpainted) },
								{ name: "${a.name} map with its names and a card at the bottom right at ${GateKit.size_name(sz)}", model: with_names(with_card(base, Map.rect(base.win).x + Map.rect(base.win).w - 1.0, Map.rect(base.win).y + Map.rect(base.win).h - 1.0), StateMap.unpainted) },
								{ name: "${a.name} map offline at ${GateKit.size_name(sz)}", model: with_tiles(base, Failed(0), Unreachable(0)) },
								{ name: "${a.name} map with a cache it cannot write at ${GateKit.size_name(sz)}", model: { ..base, view: 12, map: { ..base.map, cache_err: Str.repeat("could not keep a street-map tile: ", 6) } } },
								{ name: "${a.name} map without routes at ${GateKit.size_name(sz)}", model: with_data(base, Db.no_map) },
								{ name: "${a.name} map with a route an ocean away at ${GateKit.size_name(sz)}", model: with_data(base, madrid_fixture) },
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
					r = Map.rect(base.win)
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
			Ok(cd) => List.concat(Labels.check(Scene.owned(Labels.place(cd.lines, { boxes: [], segs: [] }))), if (Labels.inside(cd.box, Map.rect(m.win))) [] else ["the card leaves the map"])
			Err(_) => ["no card is up"]
		}
}

# The map's overlays sit on chips no place name enters: in both faces, the
# corner's chip and the key's chip lie inside the map and share no area
# with any place name the view draws, the clock and the key's words lie
# on their chips, and heat and playback draw their keys over routes,
# "less" to "more" and "slower" to "faster", beside the corner's chip when
# the corner holds one, and none over a map with no route.
expect {
	ok = |measure|
		List.all(
			GateMap.map_models,
			|e| {
				m = e.model
				r = Map.rect(m.win)
				chips = Map.overlay_chips(m, measure)
				names = MapNames.owned(Map.names(m, Map.cam(m), measure))
				placed = Map.scene(m, measure)
				key_words = List.keep_if(placed, |p| List.contains(["less", "more", "slower", "faster"], p.item.text))
				words = List.concat(key_words, List.keep_if(placed, |p| Str.ends_with(p.item.text, "into each session")))
				inside = List.all(chips, |c| Labels.inside(c, r) and List.contains(Map.held(m, measure), c))
				clear = List.all(chips, |c| List.all(names, |n| !(Labels.intersects(c, n.box))))
				held = List.all(words, |w| List.any(chips, |c| Labels.inside(w.box, c)))
				corner = match Map.corner_chip(m, measure) {
					Ok(_) => 1
					Err(_) => 0
				}
				pair = if (List.is_empty(m.map.data.routes)) [] else if (m.view == 11) ["less", "more"] else if (m.view == 12) ["slower", "faster"] else []
				keyed = List.map(key_words, |w| w.item.text) == pair and List.len(chips) == U64.min(List.len(pair), 1) + corner
				inside and clear and held and keyed
			},
		)
	ok(GateKit.measure) and ok(GateKit.builtin_measure) and List.any(GateMap.map_models, |e| e.model.view == 11) and List.any(GateMap.map_models, |e| e.model.view == 12)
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
# leave never says a sync will fetch a route
expect {
	base = GateMap.with_data({ ..GateKit.athlete_model(GateKit.first_athlete, GateKit.default_size), view: 11 }, GateMap.map_fixture)
	keys = |m| List.map(Map.owned(m, GateKit.measure), |o| o.key)
	empty_with = |gap| keys(GateMap.with_data({ ..base, view: 10 }, { ..Db.no_map, gap }))
	gaps = [NothingSynced, Owed, Unread, NoGps]
	texts = List.map(gaps, Map.no_routes_text)
	key_words = ["'less'", "'more'", "'slower'", "'faster'"]
	keyless = |m| List.all(key_words, |w| !(List.contains(keys(m), w)))
	List.contains(keys(base), "'less'") and List.contains(keys(base), "'more'")
		and keyless(GateMap.with_data(base, Db.no_map)) and keyless(GateMap.with_data({ ..base, view: 12 }, Db.no_map))
		and List.all(gaps, |g| List.contains(empty_with(g), "'${Map.no_routes_text(g)}'"))
		and List.all(texts, |t| List.len(List.keep_if(texts, |u| u == t)) == 1)
		and !(Str.contains(Map.no_routes_text(NoGps), "fetches"))
}

# a route an ocean from the rest leaves the map opening on the rest: every
# point of the home route lies inside the map at every size
expect List.all(
	GateKit.sizes,
	|sz| {
		m = GateMap.with_data({ ..GateKit.empty_model(sz), view: 10 }, GateMap.madrid_fixture)
		r = Map.rect(m.win)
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
	r = Map.rect(base.win)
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
	r = Map.rect(base.win)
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
		r = Map.rect(e.model.win)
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
	r = Map.rect(base.win)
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
