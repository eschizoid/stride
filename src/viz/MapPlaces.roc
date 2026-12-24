import map.Mvt
import map.Tiles
import Db
import Glyphs

MapPlaces :: [].{
	# The places the map's routes gather in (Db.Place), as the map names
	# them: a name from the street map's tiles once a tile the window holds
	# carries one, the place's sports until then, and the words the map's
	# row of places (Map.place_row) writes for each.

	# ── a place's name from the street map ─────────────────────────────────
	# A place is named after the town its routes start in, read from the
	# towns the tiles hold, by the cell its anchor (the first start of its
	# densest cell, Db.Place) lies in:
	#
	# - A town reaches a start lying within its reach of the town's point
	#   (reach): a city by more the larger it ranks, a town less, a village
	#   least. Of the cities and towns reaching the anchor, the one it lies
	#   deepest in, by its distance over the reach, names the place.
	# - A village names it only when no city or town reaches the anchor, so
	#   a run in a big city's park takes the city's name and not that of a
	#   district the map carries as a village. Suburbs and neighbourhoods
	#   never name a place.
	# - Only where no town reaches the anchor does the largest town within
	#   near_m of the place's routes name it: the place kind that ranks
	#   first (a city before a town, a town before a village), then the
	#   rank OpenMapTiles gives the larger places of a kind, lower first.
	#
	# Every distance is in projected metres, which run longer than metres on
	# the ground by the secant of the latitude, so every town a place weighs
	# is measured on the same scale. A name, once shown, changes at most
	# once, and only to a better one (merge), so a tile dropped from the
	# window's memory never takes a place's name away. A name carries the
	# town's other names the tile gives (Mvt.Name's `also`), which the list
	# of places searches though no surface shows them.
	Named : { cell : I64, kind : U8, rank : U64, text : Str, also : List(Str), fit : Fit, changed : Bool }

	# how a town names a place: from within its reach, by how deep the
	# anchor lies in it (a village's depth counted past every city's and
	# town's), or from near the place's routes alone
	Fit : [Near(F32), Wide]

	# a name as the street map first gives it
	named : I64, U8, U64, Str, Fit -> Named
	named = |cell, kind, rank, text, fit| { cell, kind, rank, text, also: [], fit, changed: Bool.False }

	# the place kinds a place takes its name from: cities, towns and
	# villages (Mvt.name_kinds' first three codes)
	town_kinds : U8
	town_kinds = 3

	village : U8
	village = 2

	# how far past the extent of a place's routes the largest town still
	# names a place no town reaches, in projected metres: a ride from home
	# runs tens of kilometres into the hills around it
	near_m : F32
	near_m = 25000.0

	# How far from its point a town reaches, in projected metres: a city 12
	# km and 3 km more for each rank it stands above the eighth, so the
	# largest cities reach across their suburbs and a city of the eighth
	# rank or lower across its own streets; a town 6 km; a village 3 km. A
	# rank of 0 is one the tile does not give.
	reach : U8, U64 -> F32
	reach = |kind, rank|
		if kind == 0 {
			above = if (rank == 0 or rank >= 8) 0 else 8 - rank
			12000.0 + 3000.0 * U64.to_f32(above)
		} else if kind == 1 {
			6000.0
		} else {
			3000.0
		}

	better : Named, Named -> Bool
	better = |a, b|
		match (a.fit, b.fit) {
			(Near(x), Near(y)) => x < y
			(Near(_), Wide) => Bool.True
			(Wide, Near(_)) => Bool.False
			(Wide, Wide) => a.kind < b.kind or (a.kind == b.kind and a.rank < b.rank)
		}

	# the best of the names given, the first among equals
	best_of : List(Named) -> Try(Named, [Unnamed])
	best_of = |ns|
		match List.first(ns) {
			Ok(first) => Ok(List.fold(ns, first, |b, n| if (better(n, b)) n else b))
			Err(_) => Err(Unnamed)
		}

	# Every place one tile names, by the rule above. A tile's column is its
	# key's x, taken a world east or west where that lands it nearer the
	# place, so a place beside the antimeridian is named from the tile on
	# either side.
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
				ay = F32.to_f64(pl.anchor.y)
				cols = List.map([0, n, 0 - n], |dc| Tiles.nw(key.z, U64.to_i64_wrap(key.x) + dc, row))
				corner = List.fold(cols, (List.first(cols)) ?? { x: 0.0, y: 0.0 }, |b, c| if ((c.x - origin.x - ax).abs() < (b.x - origin.x - ax).abs()) c else b)
				placed = List.map(towns, |t| { nm: t.nm, wx: corner.x - origin.x + F32.to_f64(t.p.x) * k, wy: corner.y - origin.y - F32.to_f64(t.p.y) * k })
				near = List.keep_oks(
					placed,
					|t| {
						dx = F64.to_f32_wrap(t.wx - ax)
						dy = F64.to_f32_wrap(t.wy - ay)
						d = F32.sqrt(dx * dx + dy * dy)
						r = reach(t.nm.kind, t.nm.rank)
						depth = d / r + (if (t.nm.kind == village) 1.0 else 0.0)
						if (d <= r) Ok({ ..named(pl.cell, t.nm.kind, t.nm.rank, t.nm.text, Near(depth)), also: t.nm.also }) else Err(Far)
					},
				)
				wide = List.keep_oks(placed, |t| if (t.wx >= x0 and t.wx <= x1 and t.wy >= y0 and t.wy <= y1) Ok({ ..named(pl.cell, t.nm.kind, t.nm.rank, t.nm.text, Wide), also: t.nm.also }) else Err(Far))
				best_of(if (List.is_empty(near)) wide else near)
			},
		)
	}

	# The names kept, each replaced only by a better one for its cell and
	# only while it has not changed before, and a cell named for the first
	# time added. The names given are each one place's best, so a tile that
	# lands is merged on its own (UpdateMap.tile_landed).
	merge : List(Named), List(Named) -> List(Named)
	merge = |kept, more|
		List.fold(
			more,
			kept,
			|acc, nw|
				if List.any(acc, |o| o.cell == nw.cell) {
					List.map(acc, |o| if (o.cell == nw.cell and !(o.changed) and better(nw, o)) { ..nw, changed: Bool.True } else o)
				} else {
					List.append(acc, nw)
				},
		)

	# the best name of each cell among the names given, in the order the
	# cells first appear
	pick : List(Named) -> List(Named)
	pick = |ns|
		List.fold(
			ns,
			[],
			|acc, nw|
				if List.any(acc, |o| o.cell == nw.cell) {
					List.map(acc, |o| if (o.cell == nw.cell and better(nw, o)) nw else o)
				} else {
					List.append(acc, nw)
				},
		)

	# The names every tile the window holds drawn gives the places: the
	# best of all of them for each place, merged into the names kept, so
	# reading the map again changes a shown name at most once as well.
	from_slots : List(Db.Place), { x : F64, y : F64 }, List(Tiles.Slot), List(Named) -> List(Named)
	from_slots = |places, origin, slots, kept| {
		all = List.join(
			List.map(
				slots,
				|s|
					match s.state {
						Drawn(t) => found(places, origin, s.key, t)
						_ => []
					},
			),
		)
		merge(kept, pick(all))
	}

	# ── what the row says of a place ───────────────────────────────────────
	# A place reads as its name, the routes it holds and the day the newest
	# of them started: "Lakeside 4, Dec 14", the year added to a day of an
	# earlier year than the newest route's ("Jun 2024"). A place no tile has
	# named yet is named by its sports, the two it holds most routes of.
	# Two places the street map gives one name each take a compass word
	# (full_names), and every name is then cut to name_max bytes with three
	# dots, so the row, the list, the focus row and `stride viz` agree.
	name_max : U64
	name_max = 18

	cut : Str -> Str
	cut = |s| if (Str.count_utf8_bytes(s) <= name_max) s else Str.concat(Str.trim_end(Glyphs.head(s, name_max - 3)), "...")

	# a place's name alone, cut, with no compass word
	name_of : Db.Place, List(Named) -> Str
	name_of = |p, names| cut(whole_name(p, names))

	whole_name : Db.Place, List(Named) -> Str
	whole_name = |p, names|
		match List.find_first(names, |n| n.cell == p.cell) {
			Ok(n) => n.text
			Err(_) => sport_name(p)
		}

	sport_name : Db.Place -> Str
	sport_name = |p| if (List.is_empty(p.sports)) "routes" else Str.join_with(List.take_first(p.sports, 2), "/")

	# whether a place still reads as its sports, no tile having named it
	by_sport : Db.Place, List(Named) -> Bool
	by_sport = |p, names| !(List.any(names, |n| n.cell == p.cell))

	# Every place's whole name, uncut. Where the street map gives two places
	# or more one name, each takes a compass word from where its start
	# stands against the mean of theirs: west or east when it lies at least
	# as far east or west of that mean as north or south of it, north or
	# south otherwise ("Portland west", "Portland east"). Projected metres
	# keep the two directions in proportion at any one latitude, so they are
	# compared as they are. A place named by its sports takes no word: its
	# day and count tell it apart.
	full_names : List(Db.Place), List(Named) -> List(Str)
	full_names = |places, names| {
		whole = List.map(places, |p| { p, text: whole_name(p, names), named: !(by_sport(p, names)) })
		List.map(
			whole,
			|e| {
				twins = List.keep_if(whole, |o| o.named and o.text == e.text)
				if !(e.named) or List.len(twins) < 2 {
					e.text
				} else {
					k = U64.to_f32(List.len(twins))
					mx = List.fold(twins, 0.0, |a, o| a + o.p.anchor.x) / k
					my = List.fold(twins, 0.0, |a, o| a + o.p.anchor.y) / k
					dx = e.p.anchor.x - mx
					dy = e.p.anchor.y - my
					word = if (dx.abs() >= dy.abs()) (if (dx < 0.0) "west" else "east") else if (dy < 0.0) "south" else "north"
					"${e.text} ${word}"
				}
			},
		)
	}

	# every place's name as the row's tabs write it: whole, then cut
	names_of : List(Db.Place), List(Named) -> List(Str)
	names_of = |places, names| List.map(full_names(places, names), cut)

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
	label = |p, names, year| label_as(name_of(p, names), p, year)

	label_as : Str, Db.Place, Str -> Str
	label_as = |name, p, year| {
		when = day_text(p.last_day, year)
		if (when == "") "${name} ${U64.to_str(p.count)}" else "${name} ${U64.to_str(p.count)}, ${when}"
	}

	labels : List(Db.Place), List(Named) -> List(Str)
	labels = |places, names| {
		year = newest_year(places)
		List.map2(names_of(places, names), places, |n, p| label_as(n, p, year))
	}

	# the place after the open one, the first after the last
	next : U64, U64 -> U64
	next = |open, n| if (n == 0 or open + 1 >= n) 0 else open + 1

	# ── naming a place from the street map ─────────────────────────────────
	# A place still named by its sports when the list of places opens is
	# named from the street map's tiles at naming_zoom, about 150 km across
	# at the equator and less toward the poles, so the server learns a
	# region rather than a route: the tiles meeting the place's routes
	# widened by near_m, which hold every town the rule above weighs. Zoom 8
	# carries every city and town and the larger villages.
	naming_zoom : U64
	naming_zoom = 8

	naming_keys : Db.Place, { x : F64, y : F64 } -> List(Tiles.Key)
	naming_keys = |p, origin| {
		z = naming_zoom
		nw = Tiles.cell_at({ x: origin.x + F32.to_f64(p.box.x0 - near_m), y: origin.y + F32.to_f64(p.box.y1 + near_m) }, z)
		se = Tiles.cell_at({ x: origin.x + F32.to_f64(p.box.x1 + near_m), y: origin.y + F32.to_f64(p.box.y0 - near_m) }, z)
		cols = span(nw.col, se.col)
		rows = span(nw.row, se.row)
		List.join(List.map(rows, |r| List.map(cols, |c| Tiles.key_of(z, c, r))))
	}

	span : I64, I64 -> List(I64)
	span = |a, b| {
		lo = I64.min(a, b)
		hi = I64.max(a, b)
		List.map_with_index(List.repeat({}, I64.to_u64_wrap(hi - lo + 1)), |_, i| lo + U64.to_i64_wrap(i))
	}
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
	names = [MapPlaces.named(2, 0, 1, "Tripton", Wide), MapPlaces.named(3, 1, 2, "Village of Fox River Grove Heights", Wide)]
	MapPlaces.labels([home, trip, old], names) == ["Ride/Run 312, Dec 21", "Tripton 4, Dec 14", "Village of Fox... 9, Jun 2024"]
		and MapPlaces.name_of(place_at(4, 1, 1, "", []), []) == "routes" and MapPlaces.label(place_at(4, 1, 1, "", []), [], "2026") == "routes 1"
}

# A town that reaches the start beats one named only near the routes; of
# two that reach it, the one the start lies deeper in wins; of two named
# near the routes, a city beats a town and a higher rank a lower; and a
# name, once shown, changes at most once.
expect {
	kept = [MapPlaces.named(1, 1, 4, "Smalltown", Wide)]
	m1 = MapPlaces.merge(kept, [MapPlaces.named(1, 2, 0, "Hamlet", Wide), MapPlaces.named(2, 0, 9, "Far", Wide)])
	m2 = MapPlaces.merge(m1, [MapPlaces.named(1, 1, 9, "Starttown", Near(0.2))])
	m3 = MapPlaces.merge(m2, [MapPlaces.named(1, 1, 9, "Deeper", Near(0.1))])
	m4 = MapPlaces.merge(m1, [MapPlaces.named(1, 0, 1, "Capital", Wide)])
	List.map(m1, |n| n.text) == ["Smalltown", "Far"] and List.map(m2, |n| n.text) == ["Starttown", "Far"] and List.map(m3, |n| n.text) == ["Starttown", "Far"]
		and List.map(m4, |n| n.text) == ["Capital", "Far"] and List.map(MapPlaces.merge(m4, [MapPlaces.named(1, 1, 9, "Starttown", Near(0.2))]), |n| n.text) == ["Capital", "Far"]
		and List.map(MapPlaces.pick([MapPlaces.named(1, 1, 9, "Starttown", Near(0.2)), MapPlaces.named(1, 0, 1, "Capital", Wide), MapPlaces.named(1, 2, 9, "Deeper", Near(0.1))]), |n| n.text) == ["Deeper"]
}

# A city reaches further the larger it ranks, down to the eighth rank; a
# town reaches half as far as the smallest city, a village half as far
# again, and a city whose rank the tile leaves out as far as the smallest.
expect MapPlaces.reach(0, 1) == 33000.0 and MapPlaces.reach(0, 7) == 15000.0 and MapPlaces.reach(0, 8) == 12000.0 and MapPlaces.reach(0, 14) == 12000.0 and MapPlaces.reach(0, 0) == 12000.0 and MapPlaces.reach(1, 1) == 6000.0 and MapPlaces.reach(2, 1) == 3000.0

# A tile at zoom 10 holding the origin names the home place by the town
# its start lies in, though a larger city reaches it too, the start lying
# deeper in the town; a village by the start loses to that town; a suburb
# beside the start names nothing; a place no town reaches takes the
# largest town near its routes; and a place far from every town is left
# unnamed.
expect {
	origin = { x: 1000000.0, y: 2000000.0 }
	z = 10
	s = Tiles.size(z)
	cell = Tiles.cell_at(origin, z)
	key = Tiles.key_of(z, cell.col, cell.row)
	corner = Tiles.nw(z, cell.col, cell.row)
	# the tile units of the origin within its tile, and of a point a given
	# number of projected metres east and north of it
	ux = F64.to_f32_wrap((origin.x - corner.x) / s * 4096.0)
	uy = F64.to_f32_wrap((corner.y - origin.y) / s * 4096.0)
	u = F64.to_f32_wrap(4096.0 / s)
	town = |kind, rank, text, east, north| { kind, rank, text, also: [], pts: [{ x: ux + east * u, y: uy - north * u }] }
	tile = { fills: [], lines: [], names: [town(3, 0, "Inner Suburb", 50.0, 50.0), town(2, 9, "Hamlet", 300.0, 0.0), town(1, 2, "Homeville", 1000.0, 0.0), town(0, 3, "Big Homeville", -9000.0, 4000.0)] }
	home = { ..place_at(7, 3, 1, "2026-01-01", ["Ride"]), box: { x0: -2000.0, y0: -2000.0, x1: 2000.0, y1: 2000.0 } }
	# 25 km south of the origin, its routes 10 km out: Homeville reaches it
	# not, Big Homeville not either, and both stand within near_m of its
	# routes
	hills = { ..place_at(9, 3, 1, "2026-01-01", ["Ride"]), anchor: { x: 0.0, y: -25000.0 }, box: { x0: -10000.0, y0: -35000.0, x1: 10000.0, y1: -15000.0 } }
	away = { ..place_at(8, 1, 1, "2026-01-01", ["Run"]), box: { x0: 3000000.0, y0: 0.0, x1: 3001000.0, y1: 1000.0 }, anchor: { x: 3000000.0, y: 0.0 } }
	got = MapPlaces.found([home, hills, away], origin, key, tile)
	List.map(got, |n| { cell: n.cell, text: n.text }) == [{ cell: 7, text: "Homeville" }, { cell: 9, text: "Big Homeville" }]
		and List.map(got, |n| n.fit == Wide) == [Bool.False, Bool.True]
		and MapPlaces.from_slots([home, hills, away], origin, [{ key, state: Drawn(tile), refresh: Done, used: 0 }, { key, state: Fetching, refresh: Done, used: 0 }], []) == got
		and List.map(MapPlaces.found([home], origin, key, { ..tile, names: List.drop_if(tile.names, |n| n.text == "Homeville") }), |n| n.text) == ["Big Homeville"]
		and List.map(MapPlaces.found([home], origin, key, { ..tile, names: List.keep_if(tile.names, |n| n.kind >= 2) }), |n| n.text) == ["Hamlet"]
}

# Two places the street map gives one name each take a compass word, east
# and west when they lie further apart east to west than north to south,
# north and south otherwise; a third named apart and a place named by its
# sports take none; the label cuts the name with its word.
expect {
	at = |cell, x, y, sports| { ..place_at(cell, 2, 1, "2026-01-01", sports), anchor: { x, y } }
	ps = [at(1, -50000.0, 1000.0, ["Ride"]), at(2, 40000.0, -3000.0, ["Run"]), at(3, 0.0, 0.0, ["Walk"]), at(4, 5.0, 5.0, ["Ride"])]
	ns = [MapPlaces.named(1, 0, 3, "Portland", Wide), MapPlaces.named(2, 0, 3, "Portland", Wide), MapPlaces.named(3, 1, 3, "Salem", Wide)]
	north = [at(1, 0.0, 90000.0, []), at(2, 1000.0, -2000.0, [])]
	long = [MapPlaces.named(1, 0, 3, "Santiago de Compostela", Wide), MapPlaces.named(2, 0, 3, "Santiago de Compostela", Wide)]
	MapPlaces.full_names(ps, ns) == ["Portland west", "Portland east", "Salem", "Ride"]
		and MapPlaces.full_names(north, ns) == ["Portland north", "Portland south"]
		and MapPlaces.full_names(north, long) == ["Santiago de Compostela north", "Santiago de Compostela south"]
		and MapPlaces.names_of(north, long) == ["Santiago de Com...", "Santiago de Com..."]
		and MapPlaces.labels(ps, ns) == ["Portland west 2, Jan 1", "Portland east 2, Jan 1", "Salem 2, Jan 1", "Ride 2, Jan 1"]
		and MapPlaces.by_sport(at(4, 0.0, 0.0, ["Ride"]), ns) and !(MapPlaces.by_sport(at(3, 0.0, 0.0, []), ns))
}

# A place's naming tiles are the zoom-8 tiles meeting its routes widened by
# near_m: one tile for a place well inside it, more for one whose widened
# routes cross a tile's edge, and every one at zoom 8.
expect {
	z = MapPlaces.naming_zoom
	s = Tiles.size(z)
	corner = Tiles.nw(z, 40, 90)
	inside = { x: corner.x + s / 2.0, y: corner.y - s / 2.0 }
	edge = { x: corner.x + 1000.0, y: corner.y - s / 2.0 }
	small = { ..place_at(1, 1, 1, "", []), box: { x0: -1000.0, y0: -1000.0, x1: 1000.0, y1: 1000.0 } }
	MapPlaces.naming_keys(small, inside) == [Tiles.key_of(z, 40, 90)]
		and MapPlaces.naming_keys(small, edge) == [Tiles.key_of(z, 39, 90), Tiles.key_of(z, 40, 90)]
		and List.all(MapPlaces.naming_keys({ ..small, box: { x0: -200000.0, y0: -200000.0, x1: 200000.0, y1: 200000.0 } }, inside), |k| k.z == 8)
}
