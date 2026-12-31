import map.Geo
import map.Mvt
import map.Tiles
import Db
import GateKit
import GateMap
import Glyphs
import Labels
import Map
import MapList
import MapPicker
import MapPlaces
import PlaceMap
import Scene
import Segmented
import StateMap
import Theme
import Ui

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
		t = |kind, rank, text, x, y| { kind, rank, text, also: [], pts: [{ x, y }] }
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
					t(0, 1, "Ciudad de México", 4183.0, 2596.0),
					t(0, 11, "Naucalpan de Juárez", 3022.0, 2025.0),
					t(2, 13, "Axotla", 3696.0, 3520.0),
					t(2, 14, "Tizapán", 3379.0, 3776.0),
					t(2, 15, "Tetelpan", 3105.0, 3712.0),
					t(2, 16, "Santa Fe", 2995.0, 3197.0),
					t(2, 17, "Tlacopac", 3440.0, 3569.0),
					t(2, 18, "La Mancha", 2595.0, 2615.0),
					t(2, 19, "Huizachal", 2824.0, 2648.0),
					t(2, 20, "San Esteban", 3003.0, 2264.0),
					t(2, 21, "Benito Juárez", 2741.0, 2496.0),
					t(2, 22, "Independencia", 2824.0, 2620.0),
					t(2, 21, "Pueblo Santa Cruz Acatlán", 2895.0, 1952.0),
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
					t(2, 13, "Épagny Metz-Tessy", 1332.0, 2267.0),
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
					t(2, 17, "Nâves-Parmelan", 2478.0, 2333.0),
					t(2, 22, "Chapeiry", 712.0, 3822.0),
					t(2, 19, "Les Ollières", 2394.0, 1585.0),
					t(2, 19, "Bluffy", 2810.0, 3425.0),
				],
			},
			{
				key: { z: 10, x: 531, y: 364 },
				names: [
					t(1, 11, "Chamonix-Mont-Blanc", 2217.0, 2518.0),
					t(2, 13, "Les Houches", 1392.0, 3047.0),
					t(2, 14, "Servoz", 1016.0, 2389.0),
					t(2, 12, "Argentière", 2915.0, 1500.0),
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
					t(0, 2, "Genève", 1519.0, -540.0),
					t(0, 8, "Annecy", 1468.0, 729.0),
					t(0, 10, "Aosta - Aoste", 4938.0, 1406.0),
					t(1, 10, "Sion", 5050.0, -664.0),
					t(1, 12, "Chambéry", 860.0, 2119.0),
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
					t(2, 13, "Mâcot-la-Plagne", 3055.0, 2172.0),
					t(2, 14, "Moûtiers", 2648.0, 2457.0),
					t(2, 14, "Orsières", 4428.0, 181.0),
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
					t(0, 1, "Ciudad de México", 2070.0, 3721.0),
					t(0, 6, "Cuernavaca", 1775.0, 5296.0),
					t(0, 7, "Toluca", 544.0, 4153.0),
					t(1, 7, "Zumpango", 2164.0, 2593.0),
					t(0, 8, "Nezahualcóyotl", 2405.0, 3797.0),
					t(0, 14, "Ecatepec", 2316.0, 3206.0),
					t(0, 11, "Naucalpan de Juárez", 1780.0, 3578.0),
					t(0, 12, "Tlalnepantla", 1888.0, 3398.0),
					t(0, 13, "Atizapán de Zaragoza", 1772.0, 3376.0),
					t(0, 14, "Ciudad López Mateos", 1747.0, 3286.0),
					t(0, 12, "Xico", 2628.0, 4185.0),
					t(0, 13, "Chalco de Díaz Covarrubias", 2761.0, 4250.0),
					t(0, 13, "Atizapán Santa Cruz", 1036.0, 4511.0),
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

	# ── names with accents, from the street map's own tiles ────────────────
	# The towns near eleven places and two streets of Mexico City, each with
	# the four name tags the tile carries (name, name:latin, name_en and
	# name_int) as OpenFreeMap serves them (planet build
	# 20261220_080001_pt): every city, town and village within 40 km on the
	# ground of each place in the zoom-8 tile holding it, among them
	# Lisbon, Munich, Seville and Mexico City, whose English names differ
	# from the names the map draws, and two streets of the zoom-14 tile
	# holding the Viveros de Coyoacan. Map data (c) OpenStreetMap
	# contributors, ODbL; tiles (c) OpenMapTiles, served by OpenFreeMap.
	Tagged : { street : Bool, class : Str, rank : U64, name : Str, latin : Str, en : Str, int : Str, pts : List(Geo.Pt) }

	accent_tags : List({ key : Tiles.Key, features : List(Tagged) })
	accent_tags = [
		{
			key: { z: 14, x: 3678, y: 7293 },
			features: [
				{ street: Bool.True, class: "minor", rank: 0, name: "Calle Málaga", latin: "Calle Málaga", en: "Calle Málaga", int: "Calle Málaga", pts: [{ x: 616.0, y: -128.0 }, { x: 572.0, y: 56.0 }, { x: 558.0, y: 86.0 }] },
				{ street: Bool.True, class: "primary", rank: 0, name: "Avenida Coyoacán", latin: "Avenida Coyoacán", en: "Avenida Coyoacán", int: "Avenida Coyoacán", pts: [{ x: 2646.0, y: -128.0 }, { x: 2551.0, y: 268.0 }, { x: 2480.0, y: 585.0 }] },
			],
		},
		{
			key: { z: 8, x: 124, y: 99 },
			features: [
				{ street: Bool.False, class: "city", rank: 7, name: "Málaga", latin: "Málaga", en: "Málaga", int: "Málaga", pts: [{ x: 3505.0, y: 3648.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Fuengirola", latin: "Fuengirola", en: "Fuengirola", int: "Fuengirola", pts: [{ x: 2917.0, y: 4310.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Torremolinos", latin: "Torremolinos", en: "Torremolinos", int: "Torremolinos", pts: [{ x: 3278.0, y: 4000.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Arroyo de la Miel-Benalmádena Costa", latin: "Arroyo de la Miel-Benalmádena Costa", en: "Arroyo de la Miel-Benalmádena Costa", int: "Arroyo de la Miel-Benalmádena Costa", pts: [{ x: 3193.0, y: 4105.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Vélez-Málaga", latin: "Vélez-Málaga", en: "Vélez-Málaga", int: "Vélez-Málaga", pts: [{ x: 4445.0, y: 3428.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Antequera", latin: "Antequera", en: "Antequera", int: "Antequera", pts: [{ x: 3103.0, y: 2566.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Alhaurín el Grande", latin: "Alhaurín el Grande", en: "Alhaurín el Grande", int: "Alhaurín el Grande", pts: [{ x: 2733.0, y: 3935.0 }] },
				{ street: Bool.False, class: "village", rank: 14, name: "Sitio de Calahonda", latin: "Sitio de Calahonda", en: "Sitio de Calahonda", int: "Sitio de Calahonda", pts: [{ x: 2622.0, y: 4470.0 }] },
			],
		},
		{
			key: { z: 8, x: 134, y: 89 },
			features: [
				{ street: Bool.False, class: "city", rank: 3, name: "Zürich", latin: "Zürich", en: "Zurich", int: "Zurich", pts: [{ x: 302.0, y: 2663.0 }] },
				{ street: Bool.False, class: "town", rank: 10, name: "Schaffhausen", latin: "Schaffhausen", en: "Schaffhausen", int: "Schaffhausen", pts: [{ x: 574.0, y: 1275.0 }] },
				{ street: Bool.False, class: "town", rank: 10, name: "Zug", latin: "Zug", en: "Zug", int: "Zug", pts: [{ x: 233.0, y: 3549.0 }] },
				{ street: Bool.False, class: "town", rank: 10, name: "Frauenfeld", latin: "Frauenfeld", en: "Frauenfeld", int: "Frauenfeld", pts: [{ x: 1336.0, y: 1880.0 }] },
				{ street: Bool.False, class: "town", rank: 10, name: "Aarau", latin: "Aarau", en: "Aarau", int: "Aarau", pts: [{ x: -1145.0, y: 2584.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Winterthur", latin: "Winterthur", en: "Winterthur", int: "Winterthur", pts: [{ x: 849.0, y: 2126.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Emmen", latin: "Emmen", en: "Emmen", int: "Emmen", pts: [{ x: -447.0, y: 3946.0 }] },
			],
		},
		{
			key: { z: 8, x: 142, y: 86 },
			features: [
				{ street: Bool.False, class: "city", rank: 5, name: "Kraków", latin: "Kraków", en: "Kraków", int: "Kraków", pts: [{ x: 726.0, y: 3082.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Bochnia", latin: "Bochnia", en: "Bochnia", int: "Bochnia", pts: [{ x: 2164.0, y: 3502.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Wieliczka", latin: "Wieliczka", en: "Wieliczka", int: "Wieliczka", pts: [{ x: 1086.0, y: 3443.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Skawina", latin: "Skawina", en: "Skawina", int: "Skawina", pts: [{ x: 405.0, y: 3477.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Myślenice", latin: "Myślenice", en: "Myślenice", int: "Myślenice", pts: [{ x: 731.0, y: 4111.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Niepołomice", latin: "Niepołomice", en: "Niepołomice", int: "Niepołomice", pts: [{ x: 1543.0, y: 3213.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Miechów", latin: "Miechów", en: "Miechów", int: "Miechów", pts: [{ x: 991.0, y: 1741.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Wolbrom", latin: "Wolbrom", en: "Wolbrom", int: "Wolbrom", pts: [{ x: 211.0, y: 1612.0 }] },
			],
		},
		{
			key: { z: 8, x: 203, y: 112 },
			features: [
				{ street: Bool.False, class: "city", rank: 6, name: "Nam Định", latin: "Nam Định", en: "Nam Định", int: "Nam Định", pts: [{ x: 2055.0, y: 4720.0 }] },
				{ street: Bool.False, class: "city", rank: 10, name: "Thái Bình", latin: "Thái Bình", en: "Thái Bình", int: "Thái Bình", pts: [{ x: 2560.0, y: 4662.0 }] },
				{ street: Bool.False, class: "city", rank: 11, name: "Phủ Lý", latin: "Phủ Lý", en: "Phủ Lý", int: "Phủ Lý", pts: [{ x: 1312.0, y: 4412.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Tam Điệp", latin: "Tam Điệp", en: "Tam Diep", int: "Tam Diep", pts: [{ x: 1307.0, y: 5578.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Hoa Lư", latin: "Hoa Lư", en: "Hoa Lư", int: "Hoa Lư", pts: [{ x: 1465.0, y: 5263.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Cồn", latin: "Cồn", en: "Cồn", int: "Cồn", pts: [{ x: 2356.0, y: 5678.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Cổ Lễ", latin: "Cổ Lễ", en: "Cổ Lễ", int: "Cổ Lễ", pts: [{ x: 2321.0, y: 5061.0 }] },
			],
		},
		{
			key: { z: 8, x: 56, y: 113 },
			features: [
				{ street: Bool.False, class: "city", rank: 6, name: "Santiago de Querétaro", latin: "Santiago de Querétaro", en: "Santiago de Querétaro", int: "Santiago de Querétaro", pts: [{ x: 2500.0, y: 126.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "El Pueblito", latin: "El Pueblito", en: "El Pueblito", int: "El Pueblito", pts: [{ x: 2356.0, y: 289.0 }] },
				{ street: Bool.False, class: "town", rank: 11, name: "Juriquilla", latin: "Juriquilla", en: "Juriquilla", int: "Juriquilla", pts: [{ x: 2306.0, y: -248.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Santa Rosa Jáuregui", latin: "Santa Rosa Jáuregui", en: "Santa Rosa Jáuregui", int: "Santa Rosa Jáuregui", pts: [{ x: 2338.0, y: -339.0 }] },
			],
		},
		{
			key: { z: 8, x: 64, y: 112 },
			features: [
				{ street: Bool.False, class: "city", rank: 4, name: "Mérida", latin: "Mérida", en: "Mérida", int: "Mérida", pts: [{ x: 1096.0, y: 3054.0 }] },
				{ street: Bool.False, class: "city", rank: 6, name: "Progreso", latin: "Progreso", en: "Progreso", int: "Progreso", pts: [{ x: 980.0, y: 2070.0 }] },
				{ street: Bool.False, class: "town", rank: 8, name: "Motul", latin: "Motul", en: "Motul", int: "Motul", pts: [{ x: 2087.0, y: 2656.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Kanasín", latin: "Kanasín", en: "Kanasín", int: "Kanasín", pts: [{ x: 1288.0, y: 3154.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Umán", latin: "Umán", en: "Umán", int: "Umán", pts: [{ x: 739.0, y: 3322.0 }] },
				{ street: Bool.False, class: "town", rank: 11, name: "Chicxulub Puerto", latin: "Chicxulub Puerto", en: "Chicxulub Puerto", int: "Chicxulub Puerto", pts: [{ x: 1145.0, y: 2036.0 }] },
			],
		},
		{
			key: { z: 8, x: 94, y: 145 },
			features: [
				{ street: Bool.False, class: "city", rank: 1, name: "São Paulo", latin: "São Paulo", en: "São Paulo", int: "São Paulo", pts: [{ x: 3434.0, y: 982.0 }] },
				{ street: Bool.False, class: "city", rank: 8, name: "Santo André", latin: "Santo André", en: "Santo André", int: "Santo Andre", pts: [{ x: 3742.0, y: 1308.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Guarulhos", latin: "Guarulhos", en: "Guarulhos", int: "Guarulhos", pts: [{ x: 3742.0, y: 718.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "São Bernardo do Campo", latin: "São Bernardo do Campo", en: "São Bernardo do Campo", int: "Sao Bernardo do Campo", pts: [{ x: 3675.0, y: 1482.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Itaquaquecetuba", latin: "Itaquaquecetuba", en: "Itaquaquecetuba", int: "Itaquaquecetuba", pts: [{ x: 4256.0, y: 743.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Suzano", latin: "Suzano", en: "Suzano", int: "Suzano", pts: [{ x: 4374.0, y: 957.0 }] },
			],
		},
		{
			key: { z: 8, x: 121, y: 98 },
			features: [
				{ street: Bool.False, class: "city", rank: 3, name: "Lisboa", latin: "Lisboa", en: "Lisbon", int: "Lisbon", pts: [{ x: 2060.0, y: 429.0 }] },
				{ street: Bool.False, class: "city", rank: 6, name: "Setúbal", latin: "Setúbal", en: "Setúbal", int: "Setúbal", pts: [{ x: 2769.0, y: 1113.0 }] },
				{ street: Bool.False, class: "city", rank: 11, name: "Amadora", latin: "Amadora", en: "Amadora", int: "Amadora", pts: [{ x: 1769.0, y: 238.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Queluz", latin: "Queluz", en: "Queluz", int: "Queluz", pts: [{ x: 1716.0, y: 247.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Agualva-Cacém", latin: "Agualva-Cacém", en: "Agualva-Cacém", int: "Agualva-Cacém", pts: [{ x: 1582.0, y: 196.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Odivelas", latin: "Odivelas", en: "Odivelas", int: "Odivelas", pts: [{ x: 1935.0, y: 120.0 }] },
				{ street: Bool.False, class: "city", rank: 11, name: "Loures", latin: "Loures", en: "Loures", int: "Loures", pts: [{ x: 1967.0, y: -31.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Barreiro", latin: "Barreiro", en: "Barreiro", int: "Barreiro", pts: [{ x: 2235.0, y: 591.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Montijo", latin: "Montijo", en: "Montijo", int: "Montijo", pts: [{ x: 2531.0, y: 435.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Alverca do Ribatejo", latin: "Alverca do Ribatejo", en: "Alverca do Ribatejo", int: "Alverca do Ribatejo", pts: [{ x: 2342.0, y: -265.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Póvoa de Santa Iria", latin: "Póvoa de Santa Iria", en: "Póvoa de Santa Iria", int: "Póvoa de Santa Iria", pts: [{ x: 2251.0, y: -148.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Vila Franca de Xira", latin: "Vila Franca de Xira", en: "Vila Franca de Xira", int: "Vila Franca de Xira", pts: [{ x: 2488.0, y: -493.0 }] },
			],
		},
		{
			key: { z: 8, x: 123, y: 99 },
			features: [
				{ street: Bool.False, class: "city", rank: 4, name: "Sevilla", latin: "Sevilla", en: "Seville", int: "Seville", pts: [{ x: 3017.0, y: 1212.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Dos Hermanas", latin: "Dos Hermanas", en: "Dos Hermanas", int: "Dos Hermanas", pts: [{ x: 3229.0, y: 1597.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Alcalá de Guadaíra", latin: "Alcalá de Guadaíra", en: "Alcalá de Guadaíra", int: "Alcalá de Guadaíra", pts: [{ x: 3467.0, y: 1391.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Utrera", latin: "Utrera", en: "Utrera", int: "Utrera", pts: [{ x: 3639.0, y: 1967.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Los Palacios y Villafranca", latin: "Los Palacios y Villafranca", en: "Los Palacios y Villafranca", int: "Los Palacios y Villafranca", pts: [{ x: 3224.0, y: 2056.0 }] },
			],
		},
		{
			key: { z: 8, x: 136, y: 88 },
			features: [
				{ street: Bool.False, class: "city", rank: 3, name: "München", latin: "München", en: "Munich", int: "Munich", pts: [{ x: 948.0, y: 3455.0 }] },
				{ street: Bool.False, class: "town", rank: 12, name: "Dachau", latin: "Dachau", en: "Dachau", int: "Dachau", pts: [{ x: 538.0, y: 2920.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Freising", latin: "Freising", en: "Freising", int: "Freising", pts: [{ x: 1439.0, y: 2301.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Erding", latin: "Erding", en: "Erding", int: "Erding", pts: [{ x: 1916.0, y: 2714.0 }] },
				{ street: Bool.False, class: "town", rank: 11, name: "Geretsried", latin: "Geretsried", en: "Geretsried", int: "Geretsried", pts: [{ x: 668.0, y: 4640.0 }] },
				{ street: Bool.False, class: "town", rank: 13, name: "Wolfratshausen", latin: "Wolfratshausen", en: "Wolfratshausen", int: "Wolfratshausen", pts: [{ x: 514.0, y: 4442.0 }] },
				{ street: Bool.False, class: "town", rank: 14, name: "Grafing bei München", latin: "Grafing bei München", en: "Grafing", int: "Grafing", pts: [{ x: 2086.0, y: 3855.0 }] },
			],
		},
		{
			key: { z: 8, x: 56, y: 113 },
			features: [
				{ street: Bool.False, class: "city", rank: 1, name: "Ciudad de México", latin: "Ciudad de México", en: "Mexico City", int: "Mexico City", pts: [{ x: 6166.0, y: 3721.0 }] },
				{ street: Bool.False, class: "city", rank: 8, name: "Nezahualcóyotl", latin: "Nezahualcóyotl", en: "Nezahualcóyotl", int: "Nezahualcóyotl", pts: [{ x: 6501.0, y: 3797.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Ecatepec", latin: "Ecatepec", en: "Ecatepec de Morelos", int: "Ecatepec de Morelos", pts: [{ x: 6412.0, y: 3206.0 }] },
				{ street: Bool.False, class: "city", rank: 11, name: "Naucalpan de Juárez", latin: "Naucalpan de Juárez", en: "Naucalpan de Juárez", int: "Naucalpan de Juárez", pts: [{ x: 5876.0, y: 3578.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Tlalnepantla", latin: "Tlalnepantla", en: "Tlalnepantla", int: "Tlalnepantla", pts: [{ x: 5984.0, y: 3398.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Atizapán de Zaragoza", latin: "Atizapán de Zaragoza", en: "Atizapán de Zaragoza", int: "Atizapán de Zaragoza", pts: [{ x: 5868.0, y: 3376.0 }] },
				{ street: Bool.False, class: "city", rank: 14, name: "Ciudad López Mateos", latin: "Ciudad López Mateos", en: "Ciudad López Mateos", int: "Ciudad López Mateos", pts: [{ x: 5843.0, y: 3286.0 }] },
				{ street: Bool.False, class: "city", rank: 12, name: "Xico", latin: "Xico", en: "Xico", int: "Xico", pts: [{ x: 6724.0, y: 4185.0 }] },
				{ street: Bool.False, class: "city", rank: 13, name: "Chalco de Díaz Covarrubias", latin: "Chalco de Díaz Covarrubias", en: "Chalco de Díaz Covarrubias", int: "Chalco de Díaz Covarrubias", pts: [{ x: 6857.0, y: 4250.0 }] },
			],
		},
	]

	# each tile as Mvt.drawable decodes its names: the class read as a place
	# or a street kind and the text by Mvt.name_from, a feature with no kind
	# or no text left out
	accent_tiles : List({ key : Tiles.Key, tile : Mvt.Tile })
	accent_tiles = List.map(
		accent_tags,
		|t| {
			names = List.keep_oks(
				t.features,
				|f| {
					read = Mvt.names_from(|k| if (k == "name") f.name else if (k == "name:latin") f.latin else if (k == "name_en") f.en else if (k == "name_int") f.int else "")
					text = read.text
					also = read.also
					kind = if (f.street) Mvt.street_of(f.class) else Mvt.place_of(f.class)
					match kind {
						Ok(kd) if text != "" => Ok({ kind: kd, rank: f.rank, text, also: if (f.street) [] else also, pts: if (f.street) f.pts else List.take_first(f.pts, 1) })
						_ => Err(Unnamed)
					}
				},
			)
			{ key: t.key, tile: { fills: [], lines: [], names } }
		},
	)

	accent_spots : List(Spot)
	accent_spots = [
		{ name: "Sao Paulo", lat: -23.5505, lng: -46.6333, out: 15700.0 },
		{ name: "Merida", lat: 20.9674, lng: -89.5926, out: 15000.0 },
		{ name: "Queretaro", lat: 20.5888, lng: -100.3899, out: 15000.0 },
		{ name: "Malaga", lat: 36.7213, lng: -4.4214, out: 17900.0 },
		{ name: "Zurich", lat: 47.3769, lng: 8.5417, out: 21300.0 },
		{ name: "Krakow", lat: 50.0647, lng: 19.9450, out: 22300.0 },
		{ name: "Nam Dinh", lat: 20.4200, lng: 106.1683, out: 15000.0 },
	]

	# places whose English names differ from the names the map draws
	english_spots : List(Spot)
	english_spots = [
		{ name: "Lisbon", lat: 38.7223, lng: -9.1393, out: 17900.0 },
		{ name: "Munich", lat: 48.1351, lng: 11.5820, out: 22500.0 },
		{ name: "Seville", lat: 37.3891, lng: -5.9845, out: 18500.0 },
		{ name: "Mexico City", lat: 19.4326, lng: -99.1332, out: 15000.0 },
	]

	# each English spot as the list matches it: the name its town is drawn
	# by and the other names the tiles give that town
	english_entries : List(MapList.Entry)
	english_entries = List.map(
		english_spots,
		|s| {
			p = place_of(s)
			origin = Geo.merc(s.lat, s.lng)
			ns = List.fold(accent_tiles, [], |acc, e| MapPlaces.merge(acc, MapPlaces.found([p], origin, e.key, e.tile)))
			{ name: MapPlaces.name_of(p, ns), also: (List.first(ns)).map_ok(|n| n.also) ?? [], sports: p.sports }
		},
	)

	# the name each spot takes once the tiles have landed
	accent_named : List(Str)
	accent_named = List.map(accent_spots, |s| (List.last(shown(s, accent_tiles))) ?? "")

	# every name the tiles' places and streets read as
	accent_texts : List(Str)
	accent_texts = List.join(List.map(accent_tiles, |t| List.map(t.tile.names, |n| n.text)))

	# ── twenty places ──────────────────────────────────────────────────────
	# An athlete who has trained in twenty well-known cities, Toronto the
	# home with the most sessions and the rest newest first: two of them
	# share the name Portland, one bears a name longer than a tab holds,
	# and three are not yet named by the street map. Each session is a short
	# route starting in its city.
	City : { name : Str, lat : F64, lng : F64, sessions : U64, day : Str, sport : Str, named : Bool }

	cities : List(City)
	cities = [
		{ name: "Toronto", lat: 43.6532, lng: -79.3832, sessions: 9, day: "2026-12-20", sport: "Ride", named: Bool.True },
		{ name: "Lisbon", lat: 38.7223, lng: -9.1393, sessions: 6, day: "2026-11-30", sport: "Run", named: Bool.True },
		{ name: "Sao Paulo", lat: -23.5505, lng: -46.6333, sessions: 3, day: "2026-11-12", sport: "Run", named: Bool.True },
		{ name: "Portland", lat: 45.5152, lng: -122.6784, sessions: 2, day: "2026-10-28", sport: "Ride", named: Bool.True },
		{ name: "Santiago de Compostela", lat: 42.8782, lng: -8.5448, sessions: 2, day: "2026-10-03", sport: "Walk", named: Bool.True },
		{ name: "Kyoto", lat: 35.0116, lng: 135.7681, sessions: 1, day: "2026-09-14", sport: "Run", named: Bool.False },
		{ name: "Boulder", lat: 40.0150, lng: -105.2705, sessions: 4, day: "2026-08-22", sport: "Ride", named: Bool.True },
		{ name: "Portland", lat: 43.6591, lng: -70.2568, sessions: 1, day: "2026-08-01", sport: "Run", named: Bool.True },
		{ name: "Girona", lat: 41.9794, lng: 2.8214, sessions: 3, day: "2026-07-10", sport: "Ride", named: Bool.True },
		{ name: "Mexico City", lat: 19.4326, lng: -99.1332, sessions: 2, day: "2026-06-18", sport: "Run", named: Bool.True },
		{ name: "Chamonix-Mont-Blanc", lat: 45.9237, lng: 6.8694, sessions: 2, day: "2026-05-30", sport: "Hike", named: Bool.True },
		{ name: "Cape Town", lat: -33.9249, lng: 18.4241, sessions: 1, day: "2026-04-11", sport: "Run", named: Bool.False },
		{ name: "Chicago", lat: 41.8781, lng: -87.6298, sessions: 3, day: "2026-03-21", sport: "Run", named: Bool.True },
		{ name: "Hobart", lat: -42.8821, lng: 147.3272, sessions: 2, day: "2026-02-14", sport: "Ride", named: Bool.True },
		{ name: "Sydney", lat: -33.8688, lng: 151.2093, sessions: 1, day: "2026-01-09", sport: "Swim", named: Bool.False },
		{ name: "Reykjavik", lat: 64.1466, lng: -21.9426, sessions: 1, day: "2025-12-02", sport: "Run", named: Bool.True },
		{ name: "Riva del Garda", lat: 45.8858, lng: 10.8410, sessions: 2, day: "2025-10-19", sport: "Ride", named: Bool.True },
		{ name: "Nairobi", lat: -1.2921, lng: 36.8219, sessions: 1, day: "2025-08-30", sport: "Run", named: Bool.True },
		{ name: "Vancouver", lat: 49.2827, lng: -123.1207, sessions: 2, day: "2025-07-04", sport: "Ride", named: Bool.True },
		{ name: "Queenstown", lat: -45.0312, lng: 168.6626, sessions: 1, day: "2025-05-15", sport: "Run", named: Bool.True },
	]

	# seconds since 1970 at noon on a day, near enough to order the days
	noon : Str -> I64
	noon = |day| {
		b = Str.to_utf8(day)
		num = |from, len| I64.from_str(Str.from_utf8_lossy(List.take_first(List.drop_first(b, from), len))) ?? 0
		((num(0, 4) - 1970) * 372 + (num(5, 2) - 1) * 31 + num(8, 2)) * 86400 + 43200
	}

	twenty_origin : { x : F64, y : F64 }
	twenty_origin = Geo.merc(43.6532, -79.3832)

	twenty_fixture : Db.MapData
	twenty_fixture = {
		lines = List.join(
			List.map_with_index(
				cities,
				|c, i| List.map_with_index(
					List.repeat({}, c.sessions),
					|_, j| {
						d = U64.to_f64(j) * 0.004
						pts = [Geo.rel(twenty_origin, c.lat + d, c.lng), Geo.rel(twenty_origin, c.lat + d + 0.01, c.lng + 0.01), Geo.rel(twenty_origin, c.lat + d, c.lng + 0.02)]
						id = U64.to_i64_wrap(i * 100 + j + 1)
						{ kind: Db.route_kind, pts, ts: [], far: pts, fts: [], bands: [], fbands: [], box: Geo.box_of(pts), session: { id, start: noon(c.day) - U64.to_i64_wrap(j) * 86400, name: "${c.name} ${U64.to_str(j)}", day: c.day, sport: c.sport, dist_m: 10000.0, moving_s: 3600, watts: 0 } }
					},
				),
			),
		)
		Db.map_of(lines, twenty_origin, "", Owed)
	}

	# the city a place of the fixture stands in, by its first route's id
	city_of : Db.Place -> Try(City, [NoCity])
	city_of = |p|
		match List.first(p.ids) {
			Ok(id) => (List.get(cities, I64.to_u64_wrap((id - 1) // 100))).map_err(|_| NoCity)
			Err(_) => Err(NoCity)
		}

	twenty_names : List(MapPlaces.Named)
	twenty_names = List.keep_oks(
		twenty_fixture.places,
		|p|
			match city_of(p) {
				Ok(c) if c.named => Ok(MapPlaces.named(p.cell, 0, 5, c.name, Near(0.1)))
				_ => Err(NoCity)
			},
	)

	# the model on the twenty places, open on the place given, with its list
	# in the state given
	on_twenty : Ui.Model, U64, StateMap.PlaceList -> Ui.Model
	on_twenty = |m, place, list| { ..m, view: 10, map: { ..m.map, data: twenty_fixture, names: twenty_names, place, list, load: Loaded } }

	open_list : StateMap.PlaceList
	open_list = { ..StateMap.list_closed, open: Bool.True }

	# the twenty places at every gate size, with the list shut, open, open
	# on a place far down it and scrolled there, filtered, matching
	# nothing, and naming the places its tiles have yet to name
	twenty_models : List({ name : Str, model : Ui.Model })
	twenty_models =
		List.join(
			List.map(
				GateKit.sizes,
				|sz| {
					base = GateKit.empty_model(sz)
					at = GateKit.size_name(sz)
					[
						{ name: "twenty places at ${at}", model: on_twenty(base, 0, StateMap.list_closed) },
						{ name: "twenty places open on the ninth at ${at}", model: on_twenty(base, 8, StateMap.list_closed) },
						{ name: "twenty places listed at ${at}", model: on_twenty(base, 0, open_list) },
						{ name: "twenty places listed far down at ${at}", model: on_twenty(base, 17, { ..open_list, hi: 18, top: 12, moved: Bool.True }) },
						{ name: "twenty places filtered at ${at}", model: on_twenty(base, 0, { ..open_list, query: "san", hi: 4, moved: Bool.True }) },
						{ name: "twenty places matching nothing at ${at}", model: on_twenty(base, 0, { ..open_list, query: "xyz", moved: Bool.True }) },
						{ name: "twenty places naming at ${at}", model: { ..on_twenty(base, 0, open_list), map: { ..(on_twenty(base, 0, open_list)).map, source: Known("t"), naming: { asked: List.map(twenty_fixture.places, |p| p.cell), keys: [{ z: 8, x: 1, y: 1 }] } } } },
					]
				},
			),
		)
}

# Boulder, Annecy, Chamonix and Riva del Garda each end named after their
# own town as the tiles land, the zoom-8 tiles first: Boulder and Annecy
# at once, though Denver and Geneva are larger and near; Chamonix and Riva
# del Garda, whose zoom-8 tiles carry no town that reaches them, by the
# largest town near their routes until the zoom-10 tile names them, which
# changes the name once.
expect GatePlaces.named_as("Boulder") == ["Ride", "Boulder"] and GatePlaces.named_as("Annecy") == ["Ride", "Annecy"] and GatePlaces.named_as("Chamonix") == ["Ride", "Aosta - Aoste", MapPlaces.cut("Chamonix-Mont-Blanc")] and GatePlaces.named_as("Riva del Garda") == ["Ride", "Trento", "Riva del Garda"]

# A run in a big city's park takes the city's name: Lincoln Park reads
# Chicago, and Chapultepec and the Viveros de Coyoacan read Ciudad de
# México, the city's own name, the Viveros though the village of Axotla
# stands beside them.
expect GatePlaces.named_as("Lincoln Park") == ["Ride", "Chicago"] and GatePlaces.named_as("Chapultepec") == ["Ride", "Ciudad de México"] and GatePlaces.named_as("Viveros de Coyoacan") == ["Ride", "Ciudad de México"]

# The tiles in the other order, the zoom-10 tile first, name each place
# after its town at once and never change it again.
expect {
	z10_first = List.concat(List.keep_if(GatePlaces.tiles, |e| e.key.z == 10), List.keep_if(GatePlaces.tiles, |e| e.key.z == 8))
	List.all(GatePlaces.spots, |s| List.len(GatePlaces.shown(s, z10_first)) == 2)
}

# The twenty places make twenty places on the map, Toronto first, and the
# street map names all but three of them.
expect List.len(GatePlaces.twenty_fixture.places) == 20 and (List.first(GatePlaces.twenty_fixture.places)).map_ok(|p| p.count) == Ok(9) and List.len(GatePlaces.twenty_names) == 17

# The map's gate, over the twenty places with the list shut, open,
# scrolled, filtered, matching nothing and naming, at every size, in both
# faces: no text leaves its region, overlaps another, or covers a shape it
# does not belong to, the list's own card and the map around it included.
# The open list covers the map on purpose and hangs under the chip row, over
# the row a low title takes, so while it is open the list owns the map's
# mark, which reaches up to that row (Map.marks), and no low title is drawn.
expect GateKit.failures(|m| GateKit.judge(Map.owned(m, GateKit.measure), Map.marks(m, GateKit.measure)), GatePlaces.twenty_models) == []

expect GateKit.failures(|m| GateKit.judge(Map.owned(m, GateKit.builtin_measure), Map.marks(m, GateKit.builtin_measure)), GatePlaces.twenty_models) == []

# With twenty places the row ends in its button inside the content's right
# edge at every size: the open place has a tab, or the lone button names
# it; the footer offers the slash. The open list stands under the chip row,
# inside the content's width and above the map card's bottom less 12, its
# rows inside it. On a Full view the list's column and the map lie side by
# side inside one panel card, the list hung under the chip row, and the
# footer adds the click into a group and Escape's step out of it; at every
# size beside the open coach panel the map stands above the list in one
# panel card, the rule between them, and the footer opens with the click
# that picks a place and Escape's step back; no label covers a dot. Where
# the panel holds no map the list stands alone and its footer names the
# keys it answers.
expect List.all(
	GatePlaces.twenty_models,
	|e| {
		m = e.model
		r = Map.rect_of(m)
		right = Theme.right_edge(m.win.w)
		row_ok =
			match Map.place_row(m) {
				Ok(row) => {
					b = row.more
					row.end <= right + 0.01 and (if (b.single) Str.starts_with(MapPlaces.cut((List.get(MapPlaces.full_names(m.map.data.places, m.map.names), m.map.place)) ?? ""), Str.replace_each(b.label, "...", "")) else List.contains(row.shown, m.map.place))
				}
				Err(_) => Bool.False
			}
		list_ok =
			match Map.list_view(m, GateKit.measure) {
				Ok(v) => {
					c = v.lay.card
					within = c.x >= Theme.edge_l - 0.01 and c.x + c.w <= right + 0.01 and c.y + c.h <= r.y + r.h - 12.0 + 0.01 and List.all(v.rows, |rw| Labels.inside(rw.box, c))
					hung = within and c.y == Theme.chip_bottom + 8.0
					match Map.picker_panel(m) {
						Ok(p) => {
							lk = Map.picker_look(m, GateKit.measure, p, v)
							dots = List.map(lk.groups, |g| { x: g.x - g.r, y: g.y - g.r, w: 2.0 * g.r, h: 2.0 * g.r })
							shared = Labels.inside(c, p.box) and Labels.inside(p.map, p.box) and p.box.y + p.box.h <= r.y + r.h - 12.0 + 0.01
								and List.all(lk.labels, |l| List.all(dots, |d| !(PlaceMap.meets(l.box, d))))
							side =
								if p.side == Top {
									within and GateKit.beside(m.win) and Map.arrangement(m) == Above and p.map.y + p.map.h <= p.rule.y and c.y >= p.rule.y + p.rule.h
										and Map.hint_line(m) == Map.above_hint and Str.starts_with(Map.above_hint, "click a place to open   ESC back, then close   click a group to zoom in")
								} else {
									hung and Theme.width(m.win.w) == Full and Map.arrangement(m) == Beside
										and Map.hint_line(m) == Map.picker_hint and Str.contains(Map.picker_hint, "click a group to zoom in") and Str.contains(Map.picker_hint, "ESC zoom out, then close")
								}
							shared and side
						}
						Err(_) => hung and Map.arrangement(m) == Alone and Map.hint_line(m) == Map.list_hint
					}
				}
				Err(_) => !(m.map.list.open) and Str.contains(Map.hint_line(m), "/ find place")
			}
		row_ok and list_ok
	},
)

# Every one of the twenty places is a few letters away, and every one is
# among the rows as they scroll: typing a place's whole name matches it
# and puts that name first, so only places still named by one sport share
# a first row, a step of the arrows apart; and the rows from each first
# row to the last show every place, at every size.
expect List.all(
	GatePlaces.twenty_models,
	|e| {
		m = e.model
		es = MapList.entries_of(m)
		name_of = |i| ((List.get(es, i)) ?? { name: "", also: [], sports: [] }).name
		typed = List.all(
			List.map_with_index(es, |x, i| { x, i }),
			|x| {
				got = MapList.matches(x.x.name, es)
				List.any(got, |f| f.place == x.i) and (List.first(got)).map_ok(|f| name_of(f.place)) == Ok(x.x.name)
			},
		)
		scrolled =
			if Str.contains(e.name, "listed at") {
				seen = List.join(
					List.map(
						List.map_with_index(es, |_, i| i),
						|t| match Map.list_view({ ..m, map: { ..m.map, list: { ..m.map.list, top: t } } }, GateKit.measure) {
							Ok(v) => List.map(v.rows, |rw| rw.m.place)
							Err(_) => []
						},
					),
				)
				List.all(List.map_with_index(es, |_, i| i), |i| List.contains(seen, i))
			} else {
				Bool.True
			}
		typed and scrolled
	},
)

# The list says what it is doing: naming the three places the street map
# has yet to name, then that they are named by sport, how many a filter
# keeps, and why nothing matches with the slash's alternative; and the two
# Portlands read west and east.
expect {
	m = GatePlaces.on_twenty(GateKit.empty_model(GateKit.default_size), 0, GatePlaces.open_list)
	naming = (List.first(List.keep_if(GatePlaces.twenty_models, |e| e.name == "twenty places naming at ${GateKit.size_name(GateKit.default_size)}"))) ?? { name: "", model: m }
	words = |mm| List.map(Map.scene(mm, GateKit.measure), |p| p.item.text)
	List.contains(words(naming.model), "naming 3 places from the street map...") and List.contains(words(m), "3 named by sport until their map loads")
		and List.contains(words({ ..m, map: { ..m.map, names: List.join([GatePlaces.twenty_names, List.map(m.map.data.places, |p| MapPlaces.named(p.cell, 0, 5, "Elsewhere", Near(0.1)))]) } }), "20 places, home first, then newest")
		and List.contains(words({ ..m, map: { ..m.map, list: { ..m.map.list, query: "xyz" } } }), "no place called \"xyz\"")
		and List.keep_if(MapPlaces.full_names(m.map.data.places, m.map.names), |n| Str.starts_with(n, "Portland")) == ["Portland west", "Portland east"]
}

# Two places are enough for the list: the home and the trip draw the
# button and the footer offers the slash, at every size, and wherever the
# panel holds a map the open list stands with the map of both; one place
# draws no row, no button and no slash.
expect List.all(
	GateKit.sizes,
	|sz| {
		trip = { ..GateKit.empty_model(sz), view: 10, map: { ..(GateKit.empty_model(sz)).map, data: GateMap.trip_fixture } }
		one = { ..GateKit.empty_model(sz), view: 10, map: { ..(GateKit.empty_model(sz)).map, data: GateMap.map_fixture } }
		listed = { ..trip, map: { ..trip.map, list: GatePlaces.open_list } }
		List.len(trip.map.data.places) == 2 and Map.more_of(trip).is_ok() and Str.contains(Map.hint_line(trip), "/ find place")
			and Map.picker_panel(listed).is_ok() == (Map.arrangement(listed) != Alone) and Map.list_view(listed, GateKit.measure).is_ok()
			and Map.more_of(one).is_err() and Map.hint_line(one) == Map.hint_text(10) and !(Str.contains(Map.hint_line(one), "/ find place"))
	},
)

# Where the map of the places stands at every size the gate lays out:
# beside the list on every Full view and above it at every size beside the
# open coach panel, the default split at the default text size among them.
# With two places and with twenty, a map above the list is at least
# map_least tall over the list's rows, four of the twenty and both of the
# two, the list's card inside the panel under the rule; and at either
# arrangement every dot of the opening fit lies inside the map, and every
# label inside it and off the rule. Two places, neither named yet, with a
# filter that keeps neither, keep the card inside the panel and say why
# nothing matches and what to do instead.
expect {
	beside_default = (List.first(GateKit.panel_sizes)) ?? { w: 0.0, h: 0.0 }
	List.all(
		GateKit.sizes,
		|sz| {
			base = GateKit.empty_model(sz)
			twenty = GatePlaces.on_twenty(base, 0, GatePlaces.open_list)
			two = { ..base, view: 10, map: { ..base.map, data: GateMap.trip_fixture, names: GateMap.trip_names, list: GatePlaces.open_list, load: Loaded } }
			none = { ..two, map: { ..two.map, names: [], list: { ..GatePlaces.open_list, query: "xyz", moved: Bool.True } } }
			arr = Map.arrangement(twenty)
			rule_ok = if (Theme.width(sz.w) == Full) arr == Beside else if (GateKit.beside(sz)) arr == Above else Bool.True
			laid_ok = |m|
				match (Map.picker_panel(m), Map.list_view(m, GateKit.measure)) {
					(Ok(p), Ok(v)) => {
						lk = Map.picker_look(m, GateKit.measure, p, v)
						n = List.len(m.map.data.places)
						dots_in = List.all(lk.groups, |g| Labels.inside({ x: g.x - g.r, y: g.y - g.r, w: 2.0 * g.r, h: 2.0 * g.r }, p.map))
						labels_in = !(List.is_empty(lk.labels)) and List.all(lk.labels, |l| Labels.inside(l.box, p.map) and !(PlaceMap.meets(l.box, p.rule)))
						above_ok =
							if p.side == Top {
								p.map.h >= MapPicker.map_least and List.len(v.rows) >= U64.min(MapPicker.min_rows, n)
									and Labels.inside(v.lay.card, p.box) and v.lay.card.y >= p.rule.y + p.rule.h
							} else {
								Bool.True
							}
						dots_in and labels_in and above_ok and arr != Alone
					}
					_ => arr == Alone
				}
			nothing_ok =
				match (Map.picker_panel(none), Map.list_view(none, GateKit.measure)) {
					(Ok(p), Ok(v)) => Labels.inside(v.lay.card, p.box) and List.len(v.empty) >= 2 and List.is_empty(v.rows)
					_ => arr == Alone
				}
			rule_ok and laid_ok(twenty) and laid_ok(two) and nothing_ok
		},
	)
		and GateKit.beside(beside_default) and beside_default.w < Theme.full_w and Map.arrangement(GatePlaces.on_twenty(GateKit.empty_model(beside_default), 0, GatePlaces.open_list)) == Above
}

# An empty field's placeholder starts past its caret, so the caret never
# stands on the placeholder's first letter, at every size.
expect List.all(
	List.keep_if(GatePlaces.twenty_models, |e| Str.contains(e.name, "listed at")),
	|e|
		match Map.list_view(e.model, GateKit.measure) {
			Ok(v) => List.any(Map.scene(e.model, GateKit.measure), |p| p.item.text == MapList.placeholder and p.box.x >= MapList.caret_left(v.lay.field) + MapList.caret_w)
			Err(_) => Bool.False
		},
)

# Places whose names carry accents read as themselves in the row and the
# list, a long one cut there at whole letters, and Nam Định, whose letters the faces
# lack in every form the tile gives, reads in letters without accents.
expect GatePlaces.accent_named == ["São Paulo", "Mérida", MapPlaces.cut("Santiago de Querétaro"), "Málaga", "Zürich", "Kraków", "Nam Dinh"] and MapPlaces.cut("Santiago de Querétaro") == "Santiago de Que..." and MapPlaces.cut(Str.concat(Str.repeat("a", 14), "é and more")) == Str.concat(Str.repeat("a", 14), "...")

# Streets with accents are named, and no name the tiles give holds a
# character the faces lack, so none is drawn with a box or a question
# mark; every character a name keeps is one the window bakes into both
# faces.
expect List.contains(GatePlaces.accent_texts, "Avenida Coyoacán") and List.contains(GatePlaces.accent_texts, "Calle Málaga")
	and List.all(GatePlaces.accent_texts, |t| List.all(Glyphs.points(t), |p| Glyphs.drawable(p.cp)))
	and List.all(List.map_with_index(List.repeat({}, 0x180), |_, i| U64.to_u32_wrap(i)), |cp| !(Mvt.keeps(cp)) or Glyphs.drawable(cp))

# The map draws the tiles' accented names: the Mexico City tile's
# streets, each laid along a straight run across the tile and drawn on
# every cell close in, are placed, and the map's gate holds every name
# it places, in both faces.
expect {
	decoded = (List.first(List.keep_if(GatePlaces.accent_tiles, |t| t.key.z == 14))).map_ok(|t| t.tile) ?? Mvt.empty
	tile = { ..decoded, names: List.map_with_index(decoded.names, |n, i| { ..n, pts: [{ x: 1500.0 + U64.to_f32(i) * 300.0, y: 0.0 }, { x: 1500.0 + U64.to_f32(i) * 300.0, y: 4096.0 }] }) }
	base = { ..GateKit.empty_model(GateKit.default_size), view: 10, map: { ..(GateKit.empty_model(GateKit.default_size)).map, data: GateMap.map_fixture } }
	m = GateMap.with_tiles({ ..base, map: { ..base.map, moved: Bool.True, cam: { ..Map.cam(base), mpp: 1.0 } } }, Drawn(tile), Known("t"))
	placed = List.map(Map.names(m, Map.cam(m), GateKit.measure), |p| p.item.item.text)
	List.any(placed, |t| t == "Avenida Coyoacán" or t == "Calle Málaga")
		and GateKit.judge(Map.owned(m, GateKit.measure), Map.marks(m, GateKit.measure)) == [] and GateKit.judge(Map.owned(m, GateKit.builtin_measure), Map.marks(m, GateKit.builtin_measure)) == []
}

# A place keeps the name the map draws beside it, its town's local name,
# and is found by the town's English name too: `lisbon` finds Lisboa,
# `munich` München, `seville` Sevilla and `mexico city` Ciudad de México,
# each after any place whose drawn name matches.
expect {
	es = GatePlaces.english_entries
	found = |q| List.map(MapList.matches(q, es), |m| m.place)
	List.map(es, |e| e.name) == ["Lisboa", "München", "Sevilla", "Ciudad de México"]
		and found("lisbon") == [0] and found("munich") == [1] and found("seville") == [2] and found("mexico city") == [3]
		and List.all(MapList.matches("munich", es), |m| m.len == 0)
}
