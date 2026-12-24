import map.Geo
import map.Mvt
import map.Tiles
import Db
import MapPlaces

GatePlaces :: [].{
	# The places' gate: how the map names a place, on towns decoded from
	# real street-map tiles.

	# ── towns from the street map's own tiles ──────────────────────────────
	# The city, town and village points of real OpenFreeMap tiles
	# (planet build 20261220_080001_pt), decoded by Mvt.drawable and cut to
	# the towns near each place below: those within 56 km on the
	# ground of a place in the zoom-8 tile that holds it, the zoom the list
	# of places names from, and within 10 km in its zoom-10 tile, the
	# coarse tile opening a place reads. Each keeps its kind (Mvt.name_kinds),
	# its OpenMapTiles rank and its point in the tile's units.
	# Map data (c) OpenStreetMap contributors, ODbL; tiles (c) OpenMapTiles,
	# served by OpenFreeMap.
	tiles : List({ key : Tiles.Key, tile : Mvt.Tile })
	tiles = {
		t = |kind, rank, text, x, y| { kind, rank, text, pts: [{ x, y }] }
		decoded = [
			{
				key: { z: 10, x: 212, y: 387 },
				names: [
					t(0, 7, "Boulder", 2309.0, 2496.0),
					t(1, 12, "Gunbarrel", 3164.0, 1705.0),
				],
			},
			{
				key: { z: 10, x: 229, y: 455 },
				names: [
					t(0, 1, "Mexico City", 4183.0, 2596.0),
					t(2, 13, "Axotla", 3696.0, 3520.0),
					t(2, 15, "Tetelpan", 3105.0, 3712.0),
					t(2, 16, "Santa Fe", 2995.0, 3197.0),
					t(2, 17, "Tlacopac", 3440.0, 3569.0),
					t(2, 18, "La Mancha", 2595.0, 2615.0),
					t(2, 19, "Huizachal", 2824.0, 2648.0),
					t(2, 20, "San Esteban", 3003.0, 2264.0),
					t(2, 22, "Independencia", 2824.0, 2620.0),
				],
			},
			{
				key: { z: 10, x: 262, y: 380 },
				names: [
					t(0, 2, "Chicago", 3101.0, 2466.0),
				],
			},
			{
				key: { z: 10, x: 529, y: 364 },
				names: [
					t(0, 8, "Annecy", 1775.0, 2918.0),
					t(2, 12, "Poisy", 1003.0, 2536.0),
					t(2, 11, "Saint-Jorioz", 2187.0, 4020.0),
					t(2, 14, "Sillingy", 692.0, 2116.0),
					t(2, 11, "La Balme-de-Sillingy", 750.0, 1893.0),
					t(2, 15, "Sevrier", 1910.0, 3505.0),
					t(2, 14, "Villaz", 2505.0, 2048.0),
					t(2, 16, "Argonay", 1937.0, 2166.0),
					t(2, 17, "Chavanod", 885.0, 3169.0),
					t(2, 13, "Saint-Martin-Bellevue", 1903.0, 1851.0),
					t(2, 12, "Veyrier-du-Lac", 2353.0, 3209.0),
					t(2, 13, "Talloires", 2778.0, 3917.0),
					t(2, 14, "Menthon-Saint-Bernard", 2558.0, 3578.0),
					t(2, 16, "Cuvat", 1640.0, 1665.0),
					t(2, 16, "Charvonnex", 2100.0, 1615.0),
					t(2, 15, "Dingy-Saint-Clair", 2866.0, 2750.0),
					t(2, 19, "Quintal", 1260.0, 3888.0),
					t(2, 20, "Lovagny", 651.0, 2837.0),
					t(2, 16, "Alex", 3042.0, 3090.0),
					t(2, 13, "Duingt", 2632.0, 4117.0),
					t(2, 22, "Chapeiry", 712.0, 3822.0),
					t(2, 19, "Bluffy", 2810.0, 3425.0),
				],
			},
			{
				key: { z: 10, x: 531, y: 364 },
				names: [
					t(1, 11, "Chamonix-Mont-Blanc", 2217.0, 2518.0),
					t(2, 13, "Les Houches", 1392.0, 3047.0),
					t(2, 14, "Servoz", 1016.0, 2389.0),
					t(2, 15, "Les Bossons", 1892.0, 2785.0),
				],
			},
			{
				key: { z: 10, x: 542, y: 364 },
				names: [
					t(1, 11, "Arco", 3952.0, 2601.0),
					t(1, 12, "Riva del Garda", 3412.0, 3160.0),
					t(2, 11, "Dro", 4244.0, 1875.0),
					t(2, 13, "Torbole", 3839.0, 3419.0),
					t(2, 17, "Bolognano", 4160.0, 2683.0),
					t(2, 14, "Tenno", 3331.0, 2590.0),
					t(2, 20, "Ronzo-Chienis", 4699.0, 3076.0),
					t(2, 15, "Molina di Ledro", 2665.0, 3385.0),
					t(2, 12, "Limone sul Garda", 2850.0, 4342.0),
					t(2, 16, "Bezzecca", 1991.0, 2956.0),
					t(2, 16, "Pieve di Ledro", 2157.0, 3070.0),
					t(2, 17, "Lenzumo", 2098.0, 2689.0),
					t(2, 18, "Locca", 2077.0, 2919.0),
					t(2, 19, "Mezzolago", 2376.0, 3219.0),
					t(2, 20, "Biacesa di Ledro", 3014.0, 3482.0),
					t(2, 21, "Nago", 3998.0, 3280.0),
					t(2, 22, "Campi", 3081.0, 2714.0),
					t(2, 16, "Navene", 3394.0, 4593.0),
				],
			},
			{
				key: { z: 8, x: 132, y: 91 },
				names: [
					t(0, 2, "Geneva", 1519.0, -540.0),
					t(0, 8, "Annecy", 1468.0, 729.0),
					t(0, 10, "Aosta - Aoste", 4938.0, 1406.0),
					t(1, 10, "Sion", 5050.0, -664.0),
					t(1, 12, "Annemasse", 1774.0, -505.0),
					t(1, 13, "Vernier", 1330.0, -588.0),
					t(1, 12, "Aix-les-Bains", 844.0, 1609.0),
					t(1, 14, "Oyonnax", 89.0, -775.0),
					t(1, 12, "Martigny", 4217.0, -126.0),
					t(1, 11, "Albertville", 2236.0, 1664.0),
					t(1, 12, "Cluses", 2783.0, 54.0),
					t(1, 13, "Sallanches", 2928.0, 575.0),
					t(1, 13, "Rumilly", 925.0, 863.0),
					t(1, 14, "La Motte-Servolex", 733.0, 1985.0),
					t(1, 14, "Passy", 3086.0, 629.0),
					t(2, 14, "Fully", 4339.0, -276.0),
					t(2, 12, "Aime", 2992.0, 2157.0),
					t(2, 13, "Quart", 5212.0, 1391.0),
				],
			},
			{
				key: { z: 8, x: 135, y: 91 },
				names: [
					t(0, 7, "Verona", 3346.0, 2650.0),
					t(0, 7, "Trento", 3734.0, 29.0),
					t(1, 12, "Schio", 4403.0, 1514.0),
					t(1, 12, "Rovereto", 3500.0, 782.0),
					t(1, 13, "Desenzano del Garda", 2025.0, 2521.0),
					t(1, 11, "Lumezzane", 1217.0, 1771.0),
					t(1, 13, "Pergine Valsugana", 4069.0, 53.0),
					t(1, 14, "Arco", 3036.0, 650.0),
					t(1, 14, "Edolo", 1426.0, -451.0),
					t(2, 11, "Lavis", 3689.0, -279.0),
					t(2, 12, "Cles", 3465.0, -1229.0),
					t(2, 13, "Mezzolombardo", 3640.0, -584.0),
				],
			},
			{
				key: { z: 8, x: 53, y: 96 },
				names: [
					t(0, 2, "Denver", 1409.0, 4743.0),
					t(0, 7, "Boulder", 577.0, 3696.0),
					t(0, 8, "Aurora", 1734.0, 4739.0),
					t(0, 13, "Thornton", 1408.0, 4249.0),
					t(0, 14, "Lakewood", 1119.0, 4859.0),
					t(0, 12, "Longmont", 1068.0, 3116.0),
					t(0, 13, "Broomfield", 1214.0, 3980.0),
					t(0, 14, "Loveland", 1147.0, 2236.0),
					t(1, 11, "Estes Park", -159.0, 2315.0),
					t(1, 13, "Lochbuie", 2191.0, 3711.0),
					t(1, 14, "Idaho Springs", -131.0, 4730.0),
					t(1, 14, "Hudson", 2405.0, 3474.0),
					t(1, 13, "Nederland", -123.0, 3900.0),
					t(1, 14, "Fraser", -1010.0, 3953.0),
				],
			},
			{
				key: { z: 8, x: 57, y: 113 },
				names: [
					t(0, 1, "Mexico City", 2070.0, 3721.0),
					t(0, 6, "Cuernavaca", 1775.0, 5296.0),
					t(0, 7, "Toluca", 544.0, 4153.0),
					t(1, 7, "Zumpango", 2164.0, 2593.0),
					t(0, 14, "Ecatepec", 2316.0, 3206.0),
					t(0, 12, "Tlalnepantla", 1888.0, 3398.0),
					t(0, 12, "Xico", 2628.0, 4185.0),
					t(1, 14, "Jiutepec", 1943.0, 5420.0),
				],
			},
			{
				key: { z: 8, x: 65, y: 95 },
				names: [
					t(0, 2, "Chicago", 2823.0, 617.0),
					t(0, 7, "Waukegan", 2219.0, -1287.0),
					t(0, 7, "Gary", 3660.0, 1684.0),
					t(0, 8, "Elgin", 911.0, -17.0),
					t(0, 8, "Evanston", 2648.0, -55.0),
					t(0, 13, "Naperville", 1299.0, 1018.0),
					t(0, 13, "Hammond", 3122.0, 1624.0),
					t(0, 11, "Portage", 4129.0, 1786.0),
					t(0, 12, "Merrillville", 3673.0, 2148.0),
					t(1, 14, "Cicero", 2446.0, 734.0),
					t(1, 12, "Schaumburg", 1486.0, -2.0),
					t(1, 13, "Arlington Heights", 1787.0, -189.0),
					t(1, 14, "Bolingbrook", 1520.0, 1301.0),
					t(1, 14, "Palatine", 1603.0, -304.0),
					t(1, 13, "Des Plaines", 2057.0, -34.0),
					t(1, 14, "Glenview", 2279.0, -145.0),
					t(1, 14, "Schererville", 3332.0, 2112.0),
				],
			},
		]
		List.map(decoded, |d| { key: d.key, tile: { fills: [], lines: [], names: d.names } })
	}

	# A place whose routes start at a point and run out 22 km each way on
	# the ground, given in projected metres (22 km over the cosine of the
	# latitude), its cell the one its start lies in.
	Spot : { name : Str, lat : F64, lng : F64, out : F32 }

	spots : List(Spot)
	spots = [
		{ name: "Boulder", lat: 40.0176, lng: -105.2797, out: 28700.0 },
		{ name: "Annecy", lat: 45.9000, lng: 6.1330, out: 31600.0 },
		{ name: "Chamonix", lat: 45.9210, lng: 6.8690, out: 31600.0 },
		{ name: "Riva del Garda", lat: 45.8870, lng: 10.8420, out: 31600.0 },
		{ name: "Lincoln Park", lat: 41.9214, lng: -87.6338, out: 29500.0 },
		{ name: "Chapultepec", lat: 19.4204, lng: -99.1819, out: 23300.0 },
		{ name: "Viveros de Coyoacan", lat: 19.3540, lng: -99.1720, out: 23300.0 },
	]

	place_of : Spot -> Db.Place
	place_of = |s| { box: { x0: 0.0 - s.out, y0: 0.0 - s.out, x1: s.out, y1: s.out }, anchor: { x: 0.0, y: 0.0 }, cell: 1, ids: [], count: 1, last: 0, last_day: "", sports: ["Ride"] }

	# the zoom-8 tiles, then the zoom-10 ones: the order the list of places
	# and then the place's opening ask for them
	in_order : List({ key : Tiles.Key, tile : Mvt.Tile })
	in_order = List.concat(List.keep_if(tiles, |e| e.key.z == 8), List.keep_if(tiles, |e| e.key.z == 10))

	# The names a spot takes as the tiles given land one by one, each
	# merged as UpdateMap.tile_landed merges it: every name it shows, in
	# order, its sports while no tile names it.
	shown : Spot, List({ key : Tiles.Key, tile : Mvt.Tile }) -> List(Str)
	shown = |s, ts| {
		p = place_of(s)
		origin = Geo.merc(s.lat, s.lng)
		walk = List.fold(
			ts,
			{ names: [], seen: [MapPlaces.name_of(p, [])] },
			|acc, e| {
				names = MapPlaces.merge(acc.names, MapPlaces.found([p], origin, e.key, e.tile))
				now = MapPlaces.name_of(p, names)
				{ names, seen: if (List.last(acc.seen) == Ok(now)) acc.seen else List.append(acc.seen, now) }
			},
		)
		walk.seen
	}

	named_as : Str -> List(Str)
	named_as = |n|
		match List.find_first(spots, |s| s.name == n) {
			Ok(s) => shown(s, in_order)
			Err(_) => []
		}
}

# Boulder, Annecy, Chamonix and Riva del Garda each end named after their
# own town as the tiles land, the zoom-8 tiles first: Boulder and Annecy
# at once, though Denver and Geneva are larger and near; Chamonix and Riva
# del Garda, whose zoom-8 tiles carry no town that reaches them, by the
# largest town near their routes until the zoom-10 tile names them, which
# changes the name once.
expect GatePlaces.named_as("Boulder") == ["Ride", "Boulder"] and GatePlaces.named_as("Annecy") == ["Ride", "Annecy"] and GatePlaces.named_as("Chamonix") == ["Ride", "Aosta - Aoste", MapPlaces.cut("Chamonix-Mont-Blanc")] and GatePlaces.named_as("Riva del Garda") == ["Ride", "Trento", "Riva del Garda"]

# A run in a big city's park takes the city's name: Lincoln Park reads
# Chicago, and Chapultepec and the Viveros de Coyoacan read Mexico City,
# the Viveros though the village of Axotla stands beside them.
expect GatePlaces.named_as("Lincoln Park") == ["Ride", "Chicago"] and GatePlaces.named_as("Chapultepec") == ["Ride", "Mexico City"] and GatePlaces.named_as("Viveros de Coyoacan") == ["Ride", "Mexico City"]

# The tiles in the other order, the zoom-10 tile first, name each place
# after its town at once and never change it again.
expect {
	z10_first = List.concat(List.keep_if(GatePlaces.tiles, |e| e.key.z == 10), List.keep_if(GatePlaces.tiles, |e| e.key.z == 8))
	List.all(GatePlaces.spots, |s| List.len(GatePlaces.shown(s, z10_first)) == 2)
}
