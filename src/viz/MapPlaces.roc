import map.Mvt
import map.Tiles
import Db

MapPlaces :: [].{
	# The places the map's routes gather in (Db.Place), as the map names
	# them: a name from the street map's tiles once a tile the window holds
	# carries one, the place's sports until then, and the words the map's
	# row of places (Map.place_row) writes for each.

	# ── a place's name from the street map ─────────────────────────────────
	# The largest town the tiles hold near a place, by the cell its anchor
	# lies in (Db.Place's cell): the place kind that ranks first (a city
	# before a town, a town before a village), then the rank OpenMapTiles
	# gives the larger places of a kind, lower first. A name is only ever
	# replaced by a better one, so a tile dropped from the window's memory
	# never takes a place's name away.
	Named : { cell : I64, kind : U8, rank : U64, text : Str }

	# the place kinds a place takes its name from: cities, towns and
	# villages (Mvt.name_kinds' first three codes)
	town_kinds : U8
	town_kinds = 3

	# how far past the extent of a place's routes a town still names it, in
	# projected metres: a run in a city's park starts kilometres from the
	# point the city is named at
	near_m : F32
	near_m = 25000.0

	better : U8, U64, U8, U64 -> Bool
	better = |kind, rank, than_kind, than_rank| kind < than_kind or (kind == than_kind and rank < than_rank)

	# Every place one tile names: the best town of the tile whose point lies
	# within near_m of the place's routes. A tile's column is its key's x,
	# taken a world east or west where that lands it nearer the place, so a
	# place beside the antimeridian is named from the tile on either side.
	found : List(Db.Place), { x : F64, y : F64 }, Tiles.Key, Mvt.Tile -> List(Named)
	found = |places, origin, key, tile| {
		s = Tiles.size(key.z)
		k = s / F32.to_f64(Mvt.extent_units)
		n = U64.to_i64_wrap(Tiles.tiles_at(key.z))
		row = U64.to_i64_wrap(key.y)
		towns = List.keep_oks(tile.names, |nm| if (nm.kind < town_kinds) (List.first(nm.pts)).map_ok(|p| { nm, p }) else Err(NotTown))
		List.keep_oks(
			places,
			|pl| {
				x0 = F32.to_f64(pl.box.x0 - near_m)
				x1 = F32.to_f64(pl.box.x1 + near_m)
				y0 = F32.to_f64(pl.box.y0 - near_m)
				y1 = F32.to_f64(pl.box.y1 + near_m)
				ax = F32.to_f64(pl.anchor.x)
				cols = List.map([0, n, 0 - n], |dc| Tiles.nw(key.z, U64.to_i64_wrap(key.x) + dc, row))
				corner = List.fold(cols, (List.first(cols)) ?? { x: 0.0, y: 0.0 }, |b, c| if ((c.x - origin.x - ax).abs() < (b.x - origin.x - ax).abs()) c else b)
				near = List.keep_if(
					towns,
					|t| {
						wx = corner.x - origin.x + F32.to_f64(t.p.x) * k
						wy = corner.y - origin.y - F32.to_f64(t.p.y) * k
						wx >= x0 and wx <= x1 and wy >= y0 and wy <= y1
					},
				)
				match List.first(near) {
					Ok(first) => {
						best = List.fold(near, first, |b, t| if (better(t.nm.kind, t.nm.rank, b.nm.kind, b.nm.rank)) t else b)
						Ok({ cell: pl.cell, kind: best.nm.kind, rank: best.nm.rank, text: best.nm.text })
					}
					Err(_) => Err(Unnamed)
				}
			},
		)
	}

	# the names kept, each replaced only by a better one for its cell, and a
	# cell named for the first time added
	merge : List(Named), List(Named) -> List(Named)
	merge = |kept, more|
		List.fold(
			more,
			kept,
			|acc, nw|
				if List.any(acc, |o| o.cell == nw.cell) {
					List.map(acc, |o| if (o.cell == nw.cell and better(nw.kind, nw.rank, o.kind, o.rank)) nw else o)
				} else {
					List.append(acc, nw)
				},
		)

	# the names every tile the window holds drawn gives the places
	from_slots : List(Db.Place), { x : F64, y : F64 }, List(Tiles.Slot), List(Named) -> List(Named)
	from_slots = |places, origin, slots, kept|
		List.fold(
			slots,
			kept,
			|acc, s|
				match s.state {
					Drawn(t) => merge(acc, found(places, origin, s.key, t))
					_ => acc
				},
		)

	# ── what the row says of a place ───────────────────────────────────────
	# A place reads as its name, the routes it holds and the day the newest
	# of them started: "Lakeside 4, Dec 14", the year added to a day of an
	# earlier year than the newest route's ("Jun 2024"). A place no tile has
	# named yet is named by its sports, the two it holds most routes of.
	# Names are cut to name_max bytes with three dots.
	name_max : U64
	name_max = 18

	cut : Str -> Str
	cut = |s| if (Str.count_utf8_bytes(s) <= name_max) s else Str.concat(Str.trim_end(Str.from_utf8_lossy(List.take_first(Str.to_utf8(s), name_max - 3))), "...")

	name_of : Db.Place, List(Named) -> Str
	name_of = |p, names|
		match List.find_first(names, |n| n.cell == p.cell) {
			Ok(n) => cut(n.text)
			Err(_) => if (List.is_empty(p.sports)) "routes" else cut(Str.join_with(List.take_first(p.sports, 2), "/"))
		}

	months : List(Str)
	months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

	# a day as the row writes it, "" for none
	day_text : Str, Str -> Str
	day_text = |day, year_now| {
		b = Str.to_utf8(day)
		num = |from, len| U64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(b, from), len)))
		match (num(5, 2), num(8, 2)) {
			(Ok(m), Ok(d)) if m >= 1 and m <= 12 => {
				mon = (List.get(months, m - 1)) ?? ""
				year = Str.from_utf8_lossy(List.take_first(b, 4))
				if (year == year_now) "${mon} ${U64.to_str(d)}" else "${mon} ${year}"
			}
			_ => ""
		}
	}

	# the year of the newest route of all the places
	newest_year : List(Db.Place) -> Str
	newest_year = |places| {
		day = List.fold(places, { last: 0, d: "" }, |b, p| if (p.last > b.last or b.d == "") { last: p.last, d: p.last_day } else b).d
		Str.from_utf8_lossy(List.take_first(Str.to_utf8(day), 4))
	}

	label : Db.Place, List(Named), Str -> Str
	label = |p, names, year| {
		when = day_text(p.last_day, year)
		if (when == "") "${name_of(p, names)} ${U64.to_str(p.count)}" else "${name_of(p, names)} ${U64.to_str(p.count)}, ${when}"
	}

	labels : List(Db.Place), List(Named) -> List(Str)
	labels = |places, names| List.map(places, |p| label(p, names, newest_year(places)))

	# the place after the open one, the first after the last
	next : U64, U64 -> U64
	next = |open, n| if (n == 0 or open + 1 >= n) 0 else open + 1
}

# a place with the routes, days and sports given, at a cell
place_at : I64, U64, I64, Str, List(Str) -> Db.Place
place_at = |cell, count, last, day, sports| { box: { x0: 0.0, y0: 0.0, x1: 1000.0, y1: 1000.0 }, anchor: { x: 0.0, y: 0.0 }, cell, ids: [], count, last, last_day: day, sports }

# A place reads its name, its count and its newest day, the year added for
# an earlier year than the newest route's; one no tile names reads its two
# leading sports; a long name is cut with three dots
expect {
	home = place_at(1, 312, 900, "2026-12-21", ["Ride", "Run", "Swim"])
	trip = place_at(2, 4, 800, "2026-12-14", ["Run"])
	old = place_at(3, 9, 10, "2024-06-03", [])
	names = [{ cell: 2, kind: 0, rank: 1, text: "Tripton" }, { cell: 3, kind: 1, rank: 2, text: "Village of Fox River Grove Heights" }]
	MapPlaces.labels([home, trip, old], names) == ["Ride/Run 312, Dec 21", "Tripton 4, Dec 14", "Village of Fox... 9, Jun 2024"]
		and MapPlaces.name_of(place_at(4, 1, 1, "", []), []) == "routes" and MapPlaces.label(place_at(4, 1, 1, "", []), [], "2026") == "routes 1"
}

# a name is replaced only by a better one, a town by a city and a city by a
# city that ranks higher, and a new cell's name is added
expect {
	kept = [{ cell: 1, kind: 1, rank: 4, text: "Smalltown" }]
	m1 = MapPlaces.merge(kept, [{ cell: 1, kind: 2, rank: 0, text: "Hamlet" }, { cell: 2, kind: 0, rank: 9, text: "Far" }])
	m2 = MapPlaces.merge(m1, [{ cell: 1, kind: 0, rank: 5, text: "Bigcity" }])
	m3 = MapPlaces.merge(m2, [{ cell: 1, kind: 0, rank: 7, text: "Lesser" }, { cell: 1, kind: 0, rank: 2, text: "Capital" }])
	List.map(m1, |n| n.text) == ["Smalltown", "Far"] and List.map(m2, |n| n.text) == ["Bigcity", "Far"] and List.map(m3, |n| n.text) == ["Capital", "Far"]
}

# A tile names the place whose routes lie near its towns, by the largest of
# them, and leaves a place far from every town unnamed; a suburb is not a
# town. The tile at zoom 10 holding the origin carries a city and a town
# near the home place and a suburb, all within a few kilometres of it.
expect {
	origin = { x: 1000000.0, y: 2000000.0 }
	z = 10
	s = Tiles.size(z)
	cell = Tiles.cell_at(origin, z)
	key = Tiles.key_of(z, cell.col, cell.row)
	corner = Tiles.nw(z, cell.col, cell.row)
	# the tile units of the origin within its tile
	ux = F64.to_f32_wrap((origin.x - corner.x) / s * 4096.0)
	uy = F64.to_f32_wrap((corner.y - origin.y) / s * 4096.0)
	town = |kind, rank, text, dx, dy| { kind, rank, text, pts: [{ x: ux + dx, y: uy + dy }] }
	tile = { fills: [], lines: [], names: [town(3, 0, "Inner Suburb", 10.0, 10.0), town(1, 2, "Homeville", 40.0, 0.0), town(0, 5, "Big Homeville", -60.0, 30.0)] }
	home = { ..place_at(7, 3, 1, "2026-01-01", ["Ride"]), box: { x0: -2000.0, y0: -2000.0, x1: 2000.0, y1: 2000.0 } }
	away = { ..place_at(8, 1, 1, "2026-01-01", ["Run"]), box: { x0: 3000000.0, y0: 0.0, x1: 3001000.0, y1: 1000.0 }, anchor: { x: 3000000.0, y: 0.0 } }
	got = MapPlaces.found([home, away], origin, key, tile)
	got == [{ cell: 7, kind: 0, rank: 5, text: "Big Homeville" }]
		and MapPlaces.from_slots([home, away], origin, [{ key, state: Drawn(tile), refresh: Done, used: 0 }, { key, state: Fetching, refresh: Done, used: 0 }], []) == got
}
