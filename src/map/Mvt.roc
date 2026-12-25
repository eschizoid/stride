import Bands
import Geo
import Pbf

Mvt :: [].{
	# ── Mapbox vector tiles, version 2 (pure) ──────────────────────────────
	# A tile is a protocol buffer of layers (field 3). A layer has a name
	# (1), features (2), the keys (3) and values (4) its features' tags
	# index into, and an extent (5), the size of the tile's square in its
	# own units, 4096 unless it says otherwise. A feature has its tags (2),
	# packed pairs of a key index and a value index, a geometry type (3: a
	# point, a line or a polygon) and its geometry (4), packed commands. A
	# command integer holds its id in the low three bits and a repeat count
	# above them: MoveTo (1) and LineTo (2) take that many zigzagged x, y
	# deltas from a cursor that carries over from command to command, and
	# ClosePath (7) takes none. Coordinates run east and south from the
	# tile's north-west corner, and a feature may reach a little past the
	# tile's edge, into the buffer neighbouring tiles also carry.
	#
	# The window draws the OpenMapTiles schema: water and parks filled,
	# rivers and roads as lines, and the names of places and streets.
	# Everything else a tile carries (buildings, boundaries, points of
	# interest) is skipped without being decoded.

	Feature : { kind : U64, tags : List(U64), geometry : List(U64) }

	Layer : { name : Str, extent : U64, keys : List(Str), values : List(Str), features : List(Feature) }

	# The tile's layers by name, each one's bytes located but not decoded. A
	# layer is read only as far as its name, so a layer the window does not
	# draw costs a few bytes however large it is.
	layer_fields : List(U8) -> Try(List({ name : Str, field : Pbf.Field }), [Malformed])
	layer_fields = |bytes| {
		fs = Pbf.fields(bytes, 0, List.len(bytes))?
		List.map_try(
			List.keep_if(fs, |f| f.num == 3 and f.wire == 2),
			|f| {
				end = f.start + f.len
				var $at = f.start
				var $name = Ok("")
				while $at < end {
					match Pbf.field_at(bytes, $at, end) {
						Ok(r) =>
							if r.field.num == 1 and r.field.wire == 2 {
								$name = Ok(Pbf.text(bytes, r.field))
								$at = end
							} else {
								$at = r.next
							}
						Err(_) => {
							$name = Err(Malformed)
							$at = end
						}
					}
				}
				Ok({ name: $name?, field: f })
			},
		)
	}

	# One layer, decoded. A whole number (an int, uint or zigzagged sint
	# value) is kept as its decimal text, so a place's rank reads like any
	# other tag; any other value that is not text (a float or a flag) is
	# kept as "".
	layer : List(U8), Pbf.Field -> Try(Layer, [Malformed])
	layer = |bytes, lf| {
		o = opened(bytes, lf)?
		features = List.map_try(o.feats, |f| feature(bytes, f))?
		Ok({ ..o.head, features })
	}

	# A layer's head, its features left unread: its name, extent, keys and
	# values, and where each feature lies.
	opened : List(U8), Pbf.Field -> Try({ head : Layer, feats : List(Pbf.Field) }, [Malformed])
	opened = |bytes, lf| {
		fs = Pbf.fields(bytes, lf.start, lf.len)?
		List.fold_try(fs, { head: no_head, feats: [] }, |acc, f| into_head(bytes, acc, f))
	}

	no_head : Layer
	no_head = { name: "", extent: 4096, keys: [], values: [], features: [] }

	# what one field of a layer adds to its head, or to where its features
	# lie
	into_head : List(U8), { head : Layer, feats : List(Pbf.Field) }, Pbf.Field -> Try({ head : Layer, feats : List(Pbf.Field) }, [Malformed])
	into_head = |bytes, acc, f| {
		h = acc.head
		if f.num == 1 and f.wire == 2 {
			Ok({ ..acc, head: { ..h, name: Pbf.text(bytes, f) } })
		} else if f.num == 5 and f.wire == 0 {
			Ok({ ..acc, head: { ..h, extent: f.value } })
		} else if f.num == 3 and f.wire == 2 {
			Ok({ ..acc, head: { ..h, keys: List.append(h.keys, Pbf.text(bytes, f)) } })
		} else if f.num == 4 and f.wire == 2 {
			vs = Pbf.fields(bytes, f.start, f.len)?
			Ok({ ..acc, head: { ..h, values: List.append(h.values, value_text(bytes, vs)) } })
		} else if f.num == 2 and f.wire == 2 {
			Ok({ ..acc, feats: List.append(acc.feats, f) })
		} else {
			Ok(acc)
		}
	}

	# a value message's text: its string (field 1), else its whole number in
	# decimal: an int (4) read as a signed 64-bit two's complement, so a
	# negative one, which a varint stores in ten bytes, reads with its sign;
	# a uint (5) as unsigned; and a sint (6) unzigzagged; else ""
	value_text : List(U8), List(Pbf.Field) -> Str
	value_text = |bytes, vs|
		match List.find_first(vs, |v| v.num == 1 and v.wire == 2) {
			Ok(v) => Pbf.text(bytes, v)
			Err(_) =>
				match List.find_first(vs, |v| v.wire == 0 and (v.num == 4 or v.num == 5 or v.num == 6)) {
					Ok(v) =>
						if v.num == 6 {
							I64.to_str(Pbf.zigzag(v.value))
						} else if v.num == 4 {
							I64.to_str(U64.to_i64_wrap(v.value))
						} else {
							U64.to_str(v.value)
						}
					Err(_) => ""
				}
		}

	feature : List(U8), Pbf.Field -> Try(Feature, [Malformed])
	feature = |bytes, ff| {
		fs = Pbf.fields(bytes, ff.start, ff.len)?
		List.fold_try(
			fs,
			{ kind: 0, tags: [], geometry: [] },
			|acc, f|
				if f.num == 2 and f.wire == 2 {
					Ok({ ..acc, tags: Pbf.packed(bytes, f.start, f.len)? })
				} else if f.num == 3 and f.wire == 0 {
					Ok({ ..acc, kind: f.value })
				} else if f.num == 4 and f.wire == 2 {
					Ok({ ..acc, geometry: Pbf.packed(bytes, f.start, f.len)? })
				} else {
					Ok(acc)
				},
		)
	}

	# the text a feature's tags give a key, "" when it has none
	tag : Layer, Feature, Str -> Str
	tag = |l, ft, key|
		match List.find_first_index(l.keys, |k| k == key) {
			Err(_) => ""
			Ok(ki) => {
				n = List.len(ft.tags) // 2
				var $i = 0
				var $out = ""
				while $i < n {
					if (List.get(ft.tags, 2 * $i) ?? 0) == ki {
						$out = List.get(l.values, List.get(ft.tags, 2 * $i + 1) ?? 0) ?? ""
						$i = n
					} else {
						$i = $i + 1
					}
				}
				$out
			}
		}

	# The geometry's parts in tile units: a MoveTo starts a part and each
	# LineTo point extends it. For a line a part is one run; for a polygon
	# it is one ring, which ClosePath ends without repeating its first point.
	parts : List(U64) -> List(List(Bands.P))
	parts = |cmds| {
		n = List.len(cmds)
		var $i = 0
		var $x = 0
		var $y = 0
		var $cur = []
		var $out = []
		while $i < n {
			c = List.get(cmds, $i) ?? 0
			id = c % 8
			count = c // 8
			if id == 1 or id == 2 {
				if id == 1 and List.len($cur) > 0 {
					$out = List.append($out, $cur)
					$cur = []
				}
				var $k = 0
				while $k < count {
					$x = $x + Pbf.zigzag(List.get(cmds, $i + 1 + 2 * $k) ?? 0)
					$y = $y + Pbf.zigzag(List.get(cmds, $i + 2 + 2 * $k) ?? 0)
					$cur = List.append($cur, { x: $x, y: $y })
					$k = $k + 1
				}
				$i = $i + 1 + 2 * count
			} else {
				# ClosePath, or a command this version does not define
				$i = $i + 1
			}
		}
		if (List.len($cur) > 0) List.append($out, $cur) else $out
	}

	# A polygon's rings grouped: a ring of positive area (clockwise with y
	# down) starts a polygon, and each negative ring after it is one of its
	# holes. A ring of no area adds nothing.
	polygons : List(List(Bands.P)) -> List({ outline : List(Bands.P), holes : List(List(Bands.P)) })
	polygons = |rings| {
		folded = List.fold(
			rings,
			{ done: [], cur: Err(NoOutline) },
			|acc, r| {
				a = Bands.area2(r)
				if a > 0 {
					{
						done: match acc.cur {
							Ok(p) => List.append(acc.done, p)
							Err(_) => acc.done
						},
						cur: Ok({ outline: r, holes: [] }),
					}
				} else if a < 0 {
					match acc.cur {
						Ok(p) => { ..acc, cur: Ok({ ..p, holes: List.append(p.holes, r) }) }
						Err(_) => acc
					}
				} else {
					acc
				}
			},
		)
		match folded.cur {
			Ok(p) => List.append(folded.done, p)
			Err(_) => folded.done
		}
	}

	# ── what the window draws of a tile ────────────────────────────────────
	# Fills, then lines, then names, each in tile units scaled to
	# `extent_units` whatever extent a layer declares. A fill is every
	# triangle of one kind in one list, three points apiece, so a kind draws
	# in one call; a line is one run of one kind. A name is a place's point
	# or one run of a named street, with its kind (by name_kinds' codes),
	# the place's rank (OpenMapTiles ranks the larger places of a class
	# first, from 1; 0 for a street, which has none), its text, and, for a
	# place, the other names the tile gives it in letters the faces draw (its
	# English and international forms where they differ from the text), which
	# a search may match though the map never draws them.
	Fill : { kind : U8, tris : List(Geo.Pt) }

	Line : { kind : U8, pts : List(Geo.Pt) }

	Name : { kind : U8, rank : U64, text : Str, also : List(Str), pts : List(Geo.Pt) }

	Tile : { fills : List(Fill), lines : List(Line), names : List(Name) }

	empty : Tile
	empty = { fills: [], lines: [], names: [] }

	extent_units : F32
	extent_units = 4096.0

	# the fills in drawing order, bottom first: parks, then water over them
	fill_kinds : List(Str)
	fill_kinds = ["park", "water"]

	park_fill : U8
	park_fill = 0

	water_fill : U8
	water_fill = 1

	# the line kinds, each coded by its place here, in the order the map
	# draws them, bottom first (Map.style draws each code)
	line_kinds : List(Str)
	line_kinds = ["water", "street", "cycleway", "arterial", "motorway"]

	# A polygon feature's fill: any water but a swimming pool; parks and
	# nature reserves; and the green land cover, grass (which carries the
	# city parks) and wood, but for private gardens, which speckle every
	# block of houses at street zoom.
	fill_of : Str, Str, Str -> Try(U8, [NotDrawn])
	fill_of = |layer_name, class, subclass|
		if layer_name == "water" and class != "swimming_pool" {
			Ok(water_fill)
		} else if layer_name == "park" or (layer_name == "landuse" and class == "park") {
			Ok(park_fill)
		} else if layer_name == "landcover" and (class == "grass" or class == "wood") and subclass != "garden" {
			Ok(park_fill)
		} else {
			Err(NotDrawn)
		}

	# A line feature's kind, by the classes the street map draws: rivers,
	# canals and streams; motorways and trunk roads; primary and secondary
	# roads as arterials; tertiary and minor roads as streets; and paths that
	# are cycleways.
	line_of : Str, Str, Str -> Try(U8, [NotDrawn])
	line_of = |layer_name, class, subclass|
		if layer_name == "waterway" {
			if (class == "river" or class == "canal" or class == "stream") Ok(0) else Err(NotDrawn)
		} else if layer_name == "transportation" {
			if class == "motorway" or class == "trunk" {
				Ok(4)
			} else if class == "primary" or class == "secondary" {
				Ok(3)
			} else if class == "tertiary" or class == "minor" {
				Ok(1)
			} else if class == "path" and subclass == "cycleway" {
				Ok(2)
			} else {
				Err(NotDrawn)
			}
		} else {
			Err(NotDrawn)
		}

	# The name kinds, each coded by its place here: the places, larger
	# first, then the streets, major first. The first `street_kind` codes
	# are places.
	name_kinds : List(Str)
	name_kinds = ["city", "town", "village", "suburb", "neighbourhood", "motorway", "arterial", "street", "minor"]

	street_kind : U8
	street_kind = 5

	is_street : U8 -> Bool
	is_street = |kind| kind >= street_kind

	# A place point's kind by its class: cities, towns, villages, suburbs,
	# and the neighbourhoods and quarters inside them; hamlets, islands,
	# states and the rest are not named.
	place_of : Str -> Try(U8, [NotNamed])
	place_of = |class|
		if (class == "city") Ok(0)
		else if (class == "town") Ok(1)
		else if (class == "village") Ok(2)
		else if (class == "suburb") Ok(3)
		else if (class == "neighbourhood" or class == "quarter") Ok(4)
		else Err(NotNamed)

	# A named street's kind by its class, among the road classes line_of
	# draws: motorways and trunk roads; primary and secondary roads as
	# arterials; tertiary roads; and minor roads. Service roads, tracks,
	# paths and railways are not named.
	street_of : Str -> Try(U8, [NotNamed])
	street_of = |class|
		if (class == "motorway" or class == "trunk") Ok(5)
		else if (class == "primary" or class == "secondary") Ok(6)
		else if (class == "tertiary") Ok(7)
		else if (class == "minor") Ok(8)
		else Err(NotNamed)

	# A name's text, in the letters the window's faces carry. OpenMapTiles'
	# `name` is the local name, `name:latin` and `name_en` its Latin and
	# English forms, and `name_int` its international one. The first of
	# them whose every character is one the faces draw (keeps) is taken as
	# it is, so São Paulo and Zürich read as themselves; failing that, the
	# first that reads in letters without accents (plain), so Nam Định
	# reads Nam Dinh; failing both, as in a script the faces lack with no
	# Latin form in the tile, the feature is not named. No name is drawn
	# with a box or a question mark in it.
	name_of : Layer, Feature -> Str
	name_of = |l, ft| name_from(|k| tag(l, ft, k))

	name_from : (Str -> Str) -> Str
	name_from = |tag_of| {
		texts = List.map(["name", "name:latin", "name_en", "name_int"], tag_of)
		match List.find_first(texts, drawable_name) {
			Ok(t) => t
			Err(_) => (List.first(List.keep_oks(texts, plain))) ?? ""
		}
	}

	# A place's text as name_from reads it, and its other readable names:
	# the English and international forms (`name_en`, `name_int`) as each
	# reads in the faces' letters, those equal to the text or to each other
	# left out, so Lisboa carries Lisbon and Ciudad de México Mexico City.
	names_from : (Str -> Str) -> { text : Str, also : List(Str) }
	names_from = |tag_of| {
		text = name_from(tag_of)
		readable = |s| if (drawable_name(s)) Ok(s) else plain(s)
		other = List.keep_oks([tag_of("name_en"), tag_of("name_int")], readable)
		also = List.fold(other, [], |acc, s| if (s == text or List.contains(acc, s)) acc else List.append(acc, s))
		{ text, also }
	}

	# the characters a name keeps as they are: printable ASCII, and the
	# letters and signs of Latin-1 and Latin Extended-A past it, every one of
	# which the window bakes into both faces (an expect beside the window's
	# glyphs, in its places gate, holds the two lists together)
	keeps : U32 -> Bool
	keeps = |cp| (cp >= 0x20 and cp < 0x7F) or (cp >= 0xA1 and cp <= 0xAC) or (cp >= 0xAE and cp <= 0x17F)

	drawable_name : Str -> Bool
	drawable_name = |s| !(Str.is_empty(s)) and List.all(code_points(Str.to_utf8(s)), |p| keeps(p.cp))

	# The base letter of each Latin letter that carries a mark, from
	# U+00C0 to U+024F and from U+1E00 to U+1EFF, a star where a letter has
	# none: each letter's canonical decomposition with its combining marks
	# dropped, or its transliteration where it has no decomposition (a
	# stroked or hooked letter, Đ to D, ơ to o).
	base_from_c0 : List(U8)
	base_from_c0 = Str.to_utf8("AAAAAA*CEEEEIIII*NOOOOO**UUUUY**aaaaaa*ceeeeiiii*nooooo**uuuuy*yAaAaAaCcCcCcCcDdDdEeEeEeEeEeGgGgGgGgHhHhIiIiIiIiIi**JjKk*LlLlLlLlLlNnNnNn***OoOoOo**RrRrRrSsSsSsSsTtTtTtUuUuUuUuUuUuWwYyYZzZzZzs******************f*************Oo*************Uu****************************AaIiOoUuUuUuUuUu*AaAa****GgKkOoOo**j***Gg**NnAa****AaAaEeEeIiIiOoOoRrRrUuUuSsTt**Hh******AaEeOoOoOoOoYy****************************")

	base_from_1e00 : List(U8)
	base_from_1e00 = Str.to_utf8("AaBbBbBbCcDdDdDdDdDdEeEeEeEeEeFfGgHhHhHhHhHhIiIiKkKkKkLlLlLlLlMmMmMmNnNnNnNnOoOoOoOoPpPpRrRrRrRrSsSsSsSsSsTtTtTtTtUuUuUuUuUuVvVvWwWwWwWwWwXxXxYyZzZzZzhtwy******AaAaAaAaAaAaAaAaAaAaAaAaEeEeEeEeEeEeEeEeIiIiOoOoOoOoOoOoOoOoOoOoOoOoUuUuUuUuUuUuUuYyYyYyYy******")

	base_of : U32 -> Try(U8, [NoBase])
	base_of = |cp| {
		b =
			if cp >= 0xC0 and cp <= 0x24F {
				List.get(base_from_c0, U32.to_u64(cp - 0xC0)) ?? 42
			} else if cp >= 0x1E00 and cp <= 0x1EFF {
				List.get(base_from_1e00, U32.to_u64(cp - 0x1E00)) ?? 42
			} else {
				42
			}
		if (b == 42) Err(NoBase) else Ok(b)
	}

	# A name in letters without accents: each letter that carries a mark
	# as its base letter, each combining mark dropped, and every other
	# character kept while the faces draw it; a name with a character that
	# is none of these does not read this way.
	plain : Str -> Try(Str, [Unreadable])
	plain = |s| {
		out = List.fold_try(
			code_points(Str.to_utf8(s)),
			[],
			|acc, p|
				if p.cp < 0x80 and keeps(p.cp) {
					Ok(List.concat(acc, p.bytes))
				} else if p.cp >= 0x300 and p.cp <= 0x36F {
					Ok(acc)
				} else {
					match base_of(p.cp) {
						Ok(b) => Ok(List.append(acc, b))
						Err(_) => if (keeps(p.cp)) Ok(List.concat(acc, p.bytes)) else Err(Unreadable)
					}
				},
		)
		match out {
			Ok(bs) if !(List.is_empty(bs)) => Ok(Str.from_utf8_lossy(bs))
			_ => Err(Unreadable)
		}
	}

	# a string's code points, read from its UTF-8, each with its bytes; a
	# byte that starts no character reads as one that is never kept
	code_points : List(U8) -> List({ cp : U32, bytes : List(U8) })
	code_points = |bs| {
		var $out = []
		var $i = 0
		n = List.len(bs)
		while $i < n {
			b = List.get(bs, $i) ?? 0
			len = if (b < 0x80) 1 else if (b >= 0xF0) 4 else if (b >= 0xE0) 3 else if (b >= 0xC0) 2 else 1
			chunk = List.take_first(List.drop_first(bs, $i), len)
			lead = if (len == 1) U8.to_u32(b) else if (len == 2) U8.to_u32(b) - 0xC0 else if (len == 3) U8.to_u32(b) - 0xE0 else U8.to_u32(b) - 0xF0
			cp = if (b >= 0x80 and b < 0xC0) 0xFFFD else List.fold(List.drop_first(chunk, 1), lead, |a, c| a * 64 + (U8.to_u32(c) - 0x80))
			$out = List.append($out, { cp, bytes: chunk })
			$i = $i + len
		}
		$out
	}

	drawn_layers : List(Str)
	drawn_layers = ["water", "waterway", "park", "landcover", "landuse", "transportation", "place", "transportation_name"]

	to_pt : Bands.P, F32 -> Geo.Pt
	to_pt = |p, s| { x: I64.to_f32(p.x) * s, y: I64.to_f32(p.y) * s }

	# The tile as the window draws it. A layer the window does not draw is
	# read no further than its name, and a tile whose layers, or any layer
	# the window draws, are not well formed is refused whole rather than
	# drawn in part. Each fill's triangles, the lines and the names are
	# gathered into lists that only grow at their end; the lines are then put
	# in kind order, each kind keeping the order the tile gave. A place is
	# named at its point, the first a feature gives, and a street along each
	# run of two points or more; a feature with no name that reads in the
	# faces' letters (name_of) is skipped.
	drawable : List(U8) -> Try(Tile, [Malformed])
	drawable = |bytes| {
		var $d = start(bytes)?
		while !(finished($d)) {
			$d = step($d)
		}
		tile($d)
	}

	# ── the decode in steps ────────────────────────────────────────────────
	# The same decode, one bounded step at a time, so a caller that keeps a
	# frame can stop between any two steps and go on later: the drawn
	# layers not yet opened, the open layer read as far as `at` of its bytes
	# (its end at `end`), its head and where its features lie, the next
	# feature to read, and what is gathered so far. A layer's features come
	# before its keys and values in the tile, so a step first reads up to
	# scan_fields of the open layer's fields, until it has read them all,
	# and each step after that reads and draws one feature. A step that
	# finds the tile malformed ends the decode, and the tile is then refused.
	Decoding : { bytes : List(U8), layers : List(Pbf.Field), head : Layer, feats : List(Pbf.Field), at : U64, end : U64, next : U64, park : List(Geo.Pt), water : List(Geo.Pt), lines : List(Line), names : List(Name), bad : Bool }

	scan_fields : U64
	scan_fields = 256

	start : List(U8) -> Try(Decoding, [Malformed])
	start = |bytes| {
		lfs = layer_fields(bytes)?
		wanted = List.map(List.keep_if(lfs, |lf| List.contains(drawn_layers, lf.name)), |lf| lf.field)
		Ok({ bytes, layers: wanted, head: no_head, feats: [], at: 0, end: 0, next: 0, park: [], water: [], lines: [], names: [], bad: Bool.False })
	}

	finished : Decoding -> Bool
	finished = |d| d.bad or (d.at >= d.end and d.next >= List.len(d.feats) and List.is_empty(d.layers))

	step : Decoding -> Decoding
	step = |d|
		if d.bad {
			d
		} else if d.at < d.end {
			scanned(d)
		} else {
			match List.get(d.feats, d.next) {
				Ok(f) =>
					match feature(d.bytes, f) {
						Ok(ft) => drawn({ ..d, next: d.next + 1 }, ft)
						Err(_) => { ..d, bad: Bool.True }
					}
				Err(_) =>
					match List.first(d.layers) {
						Ok(lf) => { ..d, layers: List.drop_first(d.layers, 1), head: no_head, feats: [], at: lf.start, end: lf.start + lf.len, next: 0 }
						Err(_) => d
					}
			}
		}

	# up to scan_fields more of the open layer's fields, read into its head
	scanned : Decoding -> Decoding
	scanned = |d| {
		var $acc = { head: d.head, feats: d.feats }
		var $at = d.at
		var $n = 0
		var $bad = Bool.False
		while !$bad and $n < scan_fields and $at < d.end {
			match Pbf.field_at(d.bytes, $at, d.end) {
				Ok(r) =>
					match into_head(d.bytes, $acc, r.field) {
						Ok(a) => {
							$acc = a
							$at = r.next
							$n = $n + 1
						}
						Err(_) => {
							$bad = Bool.True
						}
					}
				Err(_) => {
					$bad = Bool.True
				}
			}
		}
		{ ..d, head: $acc.head, feats: $acc.feats, at: $at, bad: $bad }
	}

	tile : Decoding -> Try(Tile, [Malformed])
	tile = |d|
		if d.bad {
			Err(Malformed)
		} else {
			fills = List.keep_if([{ kind: park_fill, tris: d.park }, { kind: water_fill, tris: d.water }], |f| !(List.is_empty(f.tris)))
			lines = List.join(List.map_with_index(line_kinds, |_, i| List.keep_if(d.lines, |ln| U8.to_u64(ln.kind) == i)))
			Ok({ fills, lines, names: d.names })
		}

	# what one feature of the open layer adds to the decode
	drawn : Decoding, Feature -> Decoding
	drawn = |d, ft| {
		l = d.head
		s = if (l.extent == 0) 1.0 else extent_units / U64.to_f32(l.extent)
		if l.name == "place" or l.name == "transportation_name" {
			named = names_from(|key| tag(l, ft, key))
			text = named.text
			coded = if (l.name == "place") place_of(tag(l, ft, "class")) else street_of(tag(l, ft, "class"))
			match coded {
				Ok(k) if text != "" =>
					if l.name == "place" and ft.kind == 1 {
						match List.first(List.join(parts(ft.geometry))) {
							Ok(p) => { ..d, names: List.append(d.names, { kind: k, rank: U64.from_str(tag(l, ft, "rank")) ?? 0, text, also: named.also, pts: [to_pt(p, s)] }) }
							Err(_) => d
						}
					} else if l.name == "transportation_name" and ft.kind == 2 {
						runs = List.keep_if(parts(ft.geometry), |r| List.len(r) >= 2)
						{ ..d, names: List.concat(d.names, List.map(runs, |r| { kind: k, rank: 0, text, also: [], pts: List.map(r, |q| to_pt(q, s)) })) }
					} else {
						d
					}
				_ => d
			}
		} else if ft.kind == 3 {
			match fill_of(l.name, tag(l, ft, "class"), tag(l, ft, "subclass")) {
				Ok(k) => {
					pts = List.join(List.map(polygons(parts(ft.geometry)), |p| List.map(Bands.fill(List.prepend(p.holes, p.outline)), |q| { x: q.x * s, y: q.y * s })))
					if (k == water_fill) { ..d, water: List.concat(d.water, pts) } else { ..d, park: List.concat(d.park, pts) }
				}
				Err(_) => d
			}
		} else if ft.kind == 2 {
			match line_of(l.name, tag(l, ft, "class"), tag(l, ft, "subclass")) {
				Ok(k) => {
					runs = List.keep_if(parts(ft.geometry), |r| List.len(r) >= 2)
					{ ..d, lines: List.concat(d.lines, List.map(runs, |r| { kind: k, pts: List.map(r, |q| to_pt(q, s)) })) }
				}
				Err(_) => d
			}
		} else {
			d
		}
	}
}

# A real tile: OpenFreeMap's z14/4206/6088, open water off Chicago's
# lakefront, 244 bytes. Its park layer holds one label point (a nature
# reserve's), and its water layer one lake polygon covering the tile and
# its 64-unit buffer.
lake_tile : List(U8)
lake_tile = [0x1a, 0x96, 0x01, 0x0a, 0x04, 0x70, 0x61, 0x72, 0x6b, 0x12, 0x1e, 0x08, 0xf3, 0xd2, 0xa1, 0x19, 0x12, 0x0e, 0x00, 0x00, 0x01, 0x00, 0x02, 0x00, 0x03, 0x01, 0x04, 0x02, 0x05, 0x00, 0x06, 0x00, 0x18, 0x01, 0x22, 0x05, 0x09, 0xa3, 0x3a, 0x92, 0x19, 0x1a, 0x08, 0x6e, 0x61, 0x6d, 0x65, 0x5f, 0x69, 0x6e, 0x74, 0x1a, 0x07, 0x6e, 0x61, 0x6d, 0x65, 0x5f, 0x64, 0x65, 0x1a, 0x04, 0x6e, 0x61, 0x6d, 0x65, 0x1a, 0x04, 0x72, 0x61, 0x6e, 0x6b, 0x1a, 0x05, 0x63, 0x6c, 0x61, 0x73, 0x73, 0x1a, 0x0a, 0x6e, 0x61, 0x6d, 0x65, 0x3a, 0x6c, 0x61, 0x74, 0x69, 0x6e, 0x1a, 0x07, 0x6e, 0x61, 0x6d, 0x65, 0x5f, 0x65, 0x6e, 0x22, 0x18, 0x0a, 0x16, 0x4a, 0x61, 0x72, 0x64, 0x69, 0x6e, 0x65, 0x20, 0x42, 0x69, 0x72, 0x64, 0x20, 0x53, 0x61, 0x6e, 0x63, 0x74, 0x75, 0x61, 0x72, 0x79, 0x22, 0x02, 0x30, 0x02, 0x22, 0x10, 0x0a, 0x0e, 0x6e, 0x61, 0x74, 0x75, 0x72, 0x65, 0x5f, 0x72, 0x65, 0x73, 0x65, 0x72, 0x76, 0x65, 0x28, 0x80, 0x20, 0x78, 0x02, 0x1a, 0x59, 0x0a, 0x05, 0x77, 0x61, 0x74, 0x65, 0x72, 0x12, 0x1f, 0x08, 0xa5, 0xc8, 0xdf, 0x05, 0x12, 0x06, 0x00, 0x00, 0x01, 0x01, 0x02, 0x02, 0x18, 0x03, 0x22, 0x0e, 0x09, 0x7f, 0x7f, 0x1a, 0x80, 0x42, 0x00, 0x00, 0x80, 0x42, 0xff, 0x41, 0x00, 0x0f, 0x1a, 0x0c, 0x69, 0x6e, 0x74, 0x65, 0x72, 0x6d, 0x69, 0x74, 0x74, 0x65, 0x6e, 0x74, 0x1a, 0x05, 0x63, 0x6c, 0x61, 0x73, 0x73, 0x1a, 0x02, 0x69, 0x64, 0x22, 0x02, 0x30, 0x00, 0x22, 0x06, 0x0a, 0x04, 0x6c, 0x61, 0x6b, 0x65, 0x22, 0x05, 0x30, 0xba, 0x8e, 0x93, 0x01, 0x28, 0x80, 0x20, 0x78, 0x02]

# the real tile's two layers, in the order it stores them
expect (Mvt.layer_fields(lake_tile) ?? []).map(|l| l.name) == ["park", "water"]

# The decode in steps opens each drawn layer in one step, reads its fields
# scan_fields at a time, and reads each feature in one more: the real
# tile's two layers, a few fields and one feature each, take six steps,
# and the steps end on the tile the whole decode gives.
expect {
	var $d = Mvt.start(lake_tile) ?? { bytes: [], layers: [], head: Mvt.no_head, feats: [], at: 0, end: 0, next: 0, park: [], water: [], lines: [], names: [], bad: Bool.True }
	var $n = 0
	while !(Mvt.finished($d)) {
		$d = Mvt.step($d)
		$n = $n + 1
	}
	$n == 6 and Mvt.tile($d) == Mvt.drawable(lake_tile) and Mvt.tile($d) != Err(Malformed)
}

# its water layer: extent 4096, one polygon whose class is lake, a square
# from (-64, -64) to (4160, 4160) ringed clockwise with y down
expect {
	lfs = Mvt.layer_fields(lake_tile) ?? []
	match List.find_first(lfs, |l| l.name == "water") {
		Err(_) => Bool.False
		Ok(lf) =>
			match Mvt.layer(lake_tile, lf.field) {
				Err(_) => Bool.False
				Ok(l) => {
					ft = List.first(l.features) ?? { kind: 0, tags: [], geometry: [] }
					l.extent == 4096 and List.len(l.features) == 1 and ft.kind == 3 and Mvt.tag(l, ft, "class") == "lake" and Mvt.tag(l, ft, "subclass") == ""
						and Mvt.parts(ft.geometry) == [[{ x: -64, y: -64 }, { x: 4160, y: -64 }, { x: 4160, y: 4160 }, { x: -64, y: 4160 }]]
				}
			}
	}
}

# the park layer's one feature is a point, its class read through the
# value table
expect {
	lfs = Mvt.layer_fields(lake_tile) ?? []
	match List.find_first(lfs, |l| l.name == "park") {
		Err(_) => Bool.False
		Ok(lf) =>
			match Mvt.layer(lake_tile, lf.field) {
				Err(_) => Bool.False
				Ok(l) => {
					ft = List.first(l.features) ?? { kind: 0, tags: [], geometry: [] }
					ft.kind == 1 and Mvt.tag(l, ft, "class") == "nature_reserve" and Mvt.tag(l, ft, "name") == "Jardine Bird Sanctuary" and List.len(Mvt.parts(ft.geometry)) == 1
				}
			}
	}
}

# drawn, the real tile is one water fill of two triangles covering its
# square and no line; the label point draws nothing
expect {
	match Mvt.drawable(lake_tile) {
		Err(_) => Bool.False
		Ok(t) => List.map(t.fills, |f| { kind: f.kind, n: List.len(f.tris) }) == [{ kind: Mvt.water_fill, n: 6 }] and List.is_empty(t.lines)
	}
}

# a cut tile is refused rather than drawn in part
expect Mvt.drawable(List.take_first(lake_tile, 200)) == Err(Malformed)

# MoveTo, LineTo and ClosePath: two rings, the cursor carried from the first
# to the second, and a line's MoveTo starting a second run
expect {
	# MoveTo(1) +2,+2; LineTo(2) +8,0 0,+8; ClosePath; MoveTo(1) -1,-1;
	# LineTo(2) -4,0 0,-4; ClosePath
	cmds = [9, 4, 4, 18, 16, 0, 0, 16, 15, 9, 1, 1, 18, 7, 0, 0, 7, 15]
	Mvt.parts(cmds) == [[{ x: 2, y: 2 }, { x: 10, y: 2 }, { x: 10, y: 10 }], [{ x: 9, y: 9 }, { x: 5, y: 9 }, { x: 5, y: 5 }]]
}

# rings group into polygons by their sign: an outline, its hole, then a
# second outline; a ring with no area is dropped
expect {
	outer = [{ x: 0, y: 0 }, { x: 10, y: 0 }, { x: 10, y: 10 }, { x: 0, y: 10 }]
	hole = [{ x: 2, y: 2 }, { x: 2, y: 4 }, { x: 4, y: 4 }, { x: 4, y: 2 }]
	flat = [{ x: 0, y: 0 }, { x: 5, y: 0 }, { x: 9, y: 0 }]
	second = [{ x: 20, y: 0 }, { x: 30, y: 0 }, { x: 30, y: 10 }]
	Mvt.polygons([outer, hole, flat, second]) == [{ outline: outer, holes: [hole] }, { outline: second, holes: [] }]
}

# the classes drawn: water but pools, parks, green cover but gardens, and the
# street map's road classes; anything else is not drawn
expect Mvt.fill_of("water", "river", "") == Ok(Mvt.water_fill) and Mvt.fill_of("water", "swimming_pool", "") == Err(NotDrawn) and Mvt.fill_of("park", "national_park", "") == Ok(Mvt.park_fill) and Mvt.fill_of("landcover", "grass", "park") == Ok(Mvt.park_fill) and Mvt.fill_of("landcover", "grass", "garden") == Err(NotDrawn) and Mvt.fill_of("landuse", "park", "") == Ok(Mvt.park_fill) and Mvt.fill_of("landuse", "residential", "") == Err(NotDrawn) and Mvt.fill_of("landcover", "farmland", "") == Err(NotDrawn) and Mvt.fill_of("building", "", "") == Err(NotDrawn)
expect Mvt.line_of("transportation", "trunk", "") == Ok(4) and Mvt.line_of("transportation", "secondary", "") == Ok(3) and Mvt.line_of("transportation", "minor", "") == Ok(1) and Mvt.line_of("transportation", "path", "cycleway") == Ok(2) and Mvt.line_of("transportation", "path", "footway") == Err(NotDrawn) and Mvt.line_of("transportation", "service", "") == Err(NotDrawn) and Mvt.line_of("waterway", "stream", "") == Ok(0) and Mvt.line_of("waterway", "ditch", "") == Err(NotDrawn)

# ── a tile written out field by field, for the name layers' expects ──────
enc_varint : U64 -> List(U8)
enc_varint = |n| if (n < 128) [U64.to_u8_wrap(n)] else List.concat([U64.to_u8_wrap(n % 128 + 128)], enc_varint(n // 128))

enc_len : U64, List(U8) -> List(U8)
enc_len = |num, payload| List.join([enc_varint(num * 8 + 2), enc_varint(List.len(payload)), payload])

enc_num : U64, U64 -> List(U8)
enc_num = |num, v| List.concat(enc_varint(num * 8), enc_varint(v))

# a layer of extent 4096 from its keys, its values (each already a value
# message) and its features, each a geometry type, packed tags and packed
# geometry commands
enc_layer : Str, List(Str), List(List(U8)), List({ kind : U64, tags : List(U64), cmds : List(U64) }) -> List(U8)
enc_layer = |name, keys, values, features|
	enc_len(
		3,
		List.join([
			enc_len(1, Str.to_utf8(name)),
			List.join(List.map(features, |f| enc_len(2, List.join([enc_len(2, List.join(List.map(f.tags, enc_varint))), enc_num(3, f.kind), enc_len(4, List.join(List.map(f.cmds, enc_varint)))])))),
			List.join(List.map(keys, |k| enc_len(3, Str.to_utf8(k)))),
			List.join(List.map(values, |v| enc_len(4, v))),
			enc_num(5, 4096),
		]),
	)

str_value : Str -> List(U8)
str_value = |s| enc_len(1, Str.to_utf8(s))

# a sint value, zigzagged as OpenMapTiles' tiles store a place's rank
sint_value : U64 -> List(U8)
sint_value = |n| enc_num(6, 2 * n)

# A place layer of a city ranked 1, a neighbourhood with no rank, a hamlet,
# and a town whose local name is not ASCII but whose Latin one is; and a
# street layer of a minor road in one run of three points, and a service
# road.
names_tile : List(U8)
names_tile = List.concat(
	enc_layer(
		"place",
		["name", "class", "rank", "name:latin"],
		[str_value("Chicago"), str_value("city"), sint_value(1), str_value("Pilsen"), str_value("neighbourhood"), str_value("Nowhere"), str_value("hamlet"), str_value("ウッチ"), str_value("Łódź"), str_value("town"), sint_value(4)],
		[
			{ kind: 1, tags: [0, 0, 1, 1, 2, 2], cmds: [9, 200, 400] },
			{ kind: 1, tags: [0, 3, 1, 4], cmds: [9, 20, 40] },
			{ kind: 1, tags: [0, 5, 1, 6], cmds: [9, 60, 60] },
			{ kind: 1, tags: [0, 7, 3, 8, 1, 9, 2, 10], cmds: [9, 2, 2] },
		],
	),
	enc_layer(
		"transportation_name",
		["name", "class"],
		[str_value("West 18th Street"), str_value("minor"), str_value("Alley"), str_value("service")],
		[
			{ kind: 2, tags: [0, 0, 1, 1], cmds: [9, 0, 0, 18, 200, 0, 200, 20] },
			{ kind: 2, tags: [0, 2, 1, 3], cmds: [9, 0, 0, 10, 50, 50] },
		],
	),
)

# the name layers decode to one name per named place and street run, the
# hamlet and the service road skipped, a rank read from its sint value, and
# a name the fonts cannot draw replaced by its Latin form, its accents
# kept
expect {
	match Mvt.drawable(names_tile) {
		Err(_) => Bool.False
		Ok(t) => {
			ints = |pts| List.map(pts, |p| ((F32.round_to_u64_try(p.x)) ?? 9999, (F32.round_to_u64_try(p.y)) ?? 9999))
			List.map(t.names, |n| (n.kind, n.rank, n.text, ints(n.pts))) == [(0, 1, "Chicago", [(100, 200)]), (4, 0, "Pilsen", [(10, 20)]), (1, 4, "Łódź", [(1, 1)]), (8, 0, "West 18th Street", [(0, 0), (100, 0), (200, 10)])]
				and List.is_empty(t.fills) and List.is_empty(t.lines)
		}
	}
}

# a whole-number value reads as its decimal text whichever of the three
# integer fields holds it, a negative int with its sign and the same ten
# bytes as a uint without one, a float as nothing, and a string as itself
expect {
	vt = |bytes| Mvt.value_text(bytes, (Pbf.fields(bytes, 0, List.len(bytes))) ?? [])
	minus_one = [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01]
	vt([0x20, 0x07]) == "7" and vt([0x28, 0x05]) == "5" and vt([0x30, 0x03]) == "-2" and vt([0x15, 0, 0, 0x80, 0x3f]) == "" and vt(str_value("lake")) == "lake"
		and vt(List.prepend(minus_one, 0x20)) == "-1" and vt(List.prepend(minus_one, 0x28)) == "18446744073709551615"
}

# the classes named: the five place classes, the four street groups, and
# nothing else
expect List.map(["city", "town", "village", "suburb", "neighbourhood", "quarter", "hamlet", "state"], Mvt.place_of) == [Ok(0), Ok(1), Ok(2), Ok(3), Ok(4), Ok(4), Err(NotNamed), Err(NotNamed)]
expect List.map(["motorway", "trunk", "primary", "secondary", "tertiary", "minor", "service", "path", "rail"], Mvt.street_of) == [Ok(5), Ok(5), Ok(6), Ok(6), Ok(7), Ok(8), Err(NotNamed), Err(NotNamed), Err(NotNamed)]
expect Mvt.is_street(5) and !(Mvt.is_street(4)) and List.len(Mvt.name_kinds) == 9

# A name is kept as it is in printable ASCII, Latin-1 and Latin Extended-A;
# a control character is not kept; a letter past them reads as its base
# letter, a combining mark is dropped, and a name in a script the faces
# lack does not read at all.
expect {
	tags = |name, latin, en, int| |k| if (k == "name") name else if (k == "name:latin") latin else if (k == "name_en") en else int
	Mvt.drawable_name("São Paulo") and Mvt.drawable_name("Łódź") and !(Mvt.drawable_name("")) and !(Mvt.drawable_name("a\tb")) and !(Mvt.drawable_name("Nam Định"))
		and Mvt.plain("Nam Định") == Ok("Nam Dinh") and Mvt.plain("Lạng Sơn") == Ok("Lang Son") and Mvt.plain("Sa\u(0303)o") == Ok("Sao") and Mvt.plain("凭祥市") == Err(Unreadable)
		and Mvt.name_from(tags("Zürich", "Zürich", "Zurich", "Zurich")) == "Zürich"
		and Mvt.name_from(tags("京都市", "Kyoto", "Kyoto", "Kyoto")) == "Kyoto"
		and Mvt.name_from(tags("Hà Nội", "Hà Nội", "Hanoi", "Hanoi")) == "Hanoi"
		and Mvt.name_from(tags("Nam Định", "Nam Định", "", "")) == "Nam Dinh"
		and Mvt.name_from(tags("凭祥市", "", "", "")) == ""
		and List.map(Mvt.code_points(Str.to_utf8("aé€")), |p| p.cp) == [0x61, 0xE9, 0x20AC]
}

# A place carries its English and international names where they differ
# from the name it is drawn by, each read in the faces' letters, and no
# copy of the drawn name or of each other.
expect {
	tags = |name, latin, en, int| |k| if (k == "name") name else if (k == "name:latin") latin else if (k == "name_en") en else int
	Mvt.names_from(tags("Lisboa", "Lisboa", "Lisbon", "Lisbon")) == { text: "Lisboa", also: ["Lisbon"] }
		and Mvt.names_from(tags("Ciudad de México", "Ciudad de México", "Mexico City", "Mexico City")) == { text: "Ciudad de México", also: ["Mexico City"] }
		and Mvt.names_from(tags("Zürich", "Zürich", "Zurich", "Zürich")) == { text: "Zürich", also: ["Zurich"] }
		and Mvt.names_from(tags("Boulder", "Boulder", "Boulder", "Boulder")) == { text: "Boulder", also: [] }
		and Mvt.names_from(tags("Hà Nội", "Hà Nội", "Hanoi", "Hà Nội")) == { text: "Hanoi", also: ["Ha Noi"] }
}

# A layer of more fields than scan_fields is read over several steps, so
# no step reads a whole large layer: a water layer of 300 keys and no
# feature, 302 fields with its name and extent, takes one step to open and
# two to read, and decodes to an empty tile
expect {
	many = enc_layer("water", List.repeat("k", 300), [], [])
	var $d = Mvt.start(many) ?? { bytes: [], layers: [], head: Mvt.no_head, feats: [], at: 0, end: 0, next: 0, park: [], water: [], lines: [], names: [], bad: Bool.True }
	var $n = 0
	while !(Mvt.finished($d)) {
		$d = Mvt.step($d)
		$n = $n + 1
	}
	Mvt.scan_fields < 302 and $n == 3 and Mvt.tile($d) == Ok(Mvt.empty)
}
