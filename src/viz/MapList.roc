import rr.Color
import Db
import Glyphs
import Labels
import MapPlaces
import Marks
import PlaceMap
import Scene
import Scroll
import Segmented
import Theme
import Ui

MapList :: [].{
	# The list of places behind the button of the map's row (Map.place_row):
	# every place the routes gather in, home first and then the newest, in a
	# card over the map that a few typed letters filter. This module holds
	# the matching, the card's layout from the rectangle it is handed, and
	# what the card writes and draws; UpdateMap steps its state
	# (StateMap.PlaceList) and Map draws it.

	# ── typed letters and matching ─────────────────────────────────────────
	# Text as the list compares it: printable ASCII, with a Latin letter
	# that carries an accent folded to its base letter and a combining mark
	# dropped, so `são` and `sa` plus a combining tilde both read `sao`; any
	# other character is dropped. Typed letters are kept this way, and a
	# place's name, which keeps its accents (Mvt.name_of), is folded the same
	# way to be matched, so `sao` finds São Paulo and `queretaro` finds
	# Querétaro.
	ascii_of : Str -> Str
	ascii_of = |s| Str.from_utf8_lossy(folded(Str.to_utf8(s)))

	# the base letters of U+00C0 to U+00FF, a star for a character with none
	latin1 : List(U8)
	latin1 = Str.to_utf8("AAAAAAACEEEEIIIIDNOOOOO*OUUUUY*saaaaaaaceeeeiiiidnooooo*ouuuuy*y")

	# the base letters of U+0100 to U+017F, Latin Extended-A
	latin_a : List(U8)
	latin_a = Str.to_utf8("AaAaAaCcCcCcCcDdDdEeEeEeEeEeGgGgGgGgHhHhIiIiIiIiIiIiJjKkkLlLlLlLlLlNnNnNnnNnOoOoOoRrRrRrSsSsSsSsTtTtTtUuUuUuUuUuUuWwYyYZzZzZzs")

	folded : List(U8) -> List(U8)
	folded = |bs| (fold_spans(bs)).bytes

	# The folded bytes, and for each of them the byte of the original it
	# came from, so a match in the folded text is underlined over the
	# original's letters, accents and all.
	fold_spans : List(U8) -> { bytes : List(U8), starts : List(U64) }
	fold_spans = |bs| {
		var $out = []
		var $starts = []
		var $i = 0
		n = List.len(bs)
		while $i < n {
			b = List.get(bs, $i) ?? 0
			if b >= 32 and b < 127 {
				$out = List.append($out, b)
				$starts = List.append($starts, $i)
				$i = $i + 1
			} else if b >= 0xC0 and b < 0xE0 {
				c = List.get(bs, $i + 1) ?? 0
				cp = U8.to_u64(b - 0xC0) * 64 + U8.to_u64(c - 0x80)
				base = if (cp >= 0xC0 and cp < 0x100) List.get(latin1, cp - 0xC0) ?? 42 else if (cp >= 0x100 and cp < 0x180) List.get(latin_a, cp - 0x100) ?? 42 else 42
				if base != 42 {
					$out = List.append($out, base)
					$starts = List.append($starts, $i)
				}
				$i = $i + 2
			} else if b >= 0xE0 and b < 0xF0 {
				$i = $i + 3
			} else if b >= 0xF0 {
				$i = $i + 4
			} else {
				$i = $i + 1
			}
		}
		{ bytes: $out, starts: $starts }
	}

	lower : Str -> Str
	lower = |s| Str.from_utf8_lossy(List.map(Str.to_utf8(s), |b| if (b >= 65 and b <= 90) b + 32 else b))

	# a place as the list matches it: its whole name, compass word included
	# (MapPlaces.full_names), the other names the street map gives its town
	# (MapPlaces.Named's `also`), and its sport families
	Entry : { name : Str, also : List(Str), sports : List(Str) }

	# A place the query matches: its index among the places, its rank (1
	# the name starts with the query, 2 a word of the name does, 3 the name
	# holds it anywhere, 4 only another name of its town holds it, as
	# `mexico city` finds Ciudad de México, 5 only a sport word holds it; 0
	# for every place while nothing is typed), and the matched letters' first
	# byte and length in the name, a length of 0 underlining nothing, since
	# the row shows neither the other names nor the sports.
	Match : { place : U64, rank : U8, at : U64, len : U64 }

	# Every place the query matches, best rank first and in the places'
	# order within a rank, so home stays first and the rest newest first.
	# Case and accents are ignored, and words split at a space, `/` or `-`.
	matches : Str, List(Entry) -> List(Match)
	matches = |query, entries| {
		q = Str.to_utf8(lower(Str.trim(ascii_of(query))))
		ql = List.len(q)
		all = List.map_with_index(entries, |e, i| { e, i })
		if ql == 0 {
			List.map(all, |x| { place: x.i, rank: 0, at: 0, len: 0 })
		} else {
			ranked = List.keep_oks(
				all,
				|x| {
					raw = Str.to_utf8(x.e.name)
					fs = fold_spans(raw)
					nb = Str.to_utf8(lower(Str.from_utf8_lossy(fs.bytes)))
					# a match at folded byte i, ql long, as bytes of the name itself
					span = |i| {
						from = (List.get(fs.starts, i)) ?? 0
						to = (List.get(fs.starts, i + ql)) ?? List.len(raw)
						{ at: from, len: to - from }
					}
					at = |i| List.take_first(List.drop_first(nb, i), ql) == q
					spots = List.map_with_index(nb, |_, i| i)
					word = List.find_first(spots, |i| i > 0 and at(i) and List.contains([32, 47, 45], List.get(nb, i - 1) ?? 0))
					any = List.find_first(spots, at)
					if at(0) {
						Ok({ place: x.i, rank: 1, at: (span(0)).at, len: (span(0)).len })
					} else {
						match (word, any) {
							(Ok(i), _) => Ok({ place: x.i, rank: 2, at: (span(i)).at, len: (span(i)).len })
							(_, Ok(i)) => Ok({ place: x.i, rank: 3, at: (span(i)).at, len: (span(i)).len })
							_ =>
								if List.any(x.e.also, |o| Str.contains(lower(ascii_of(o)), Str.from_utf8_lossy(q))) {
									Ok({ place: x.i, rank: 4, at: 0, len: 0 })
								} else if List.any(x.e.sports, |s| Str.contains(lower(s), Str.from_utf8_lossy(q))) {
									Ok({ place: x.i, rank: 5, at: 0, len: 0 })
								} else {
									Err(NoMatch)
								}
						}
					}
				},
			)
			List.join(List.map([1, 2, 3, 4, 5], |r| List.keep_if(ranked, |m| m.rank == r)))
		}
	}

	# ── the card's layout ──────────────────────────────────────────────────
	# From the top: 8 of padding, the typing field, 8, a header row, the
	# rows, then the footer line and 8 more. A row is row_h tall and the
	# rows box shows at most max_rows of them; the card's bottom never
	# passes the bottom it is handed.
	pad : F32
	pad = 8.0

	field_h : F32
	field_h = 22.0

	head_h : F32
	head_h = 18.0

	row_h : F32
	row_h = 26.0

	foot_h : F32
	foot_h = 16.0

	foot_gap : F32
	foot_gap = 6.0

	max_rows : U64
	max_rows = 10

	# the card's width on a Full or Half view; on a Narrow one it takes the
	# content's width
	card_w : F32
	card_w = 344.0

	# the card's top, under the chip row
	top_y : F32
	top_y = Theme.chip_bottom + 8.0

	# the columns right of the name, each right-aligned in its width, and the
	# gap between columns
	sessions_w : F32
	sessions_w = 44.0

	last_w : F32
	last_w = 66.0

	key_w : F32
	key_w = 18.0

	col_gap : F32
	col_gap = 6.0

	width_of : F32 -> F32
	width_of = |ww|
		match Theme.width(ww) {
			Narrow => Theme.right_edge(ww) - Theme.edge_l
			_ => card_w
		}

	# The card's left edge: the button's, moved left as far as the card's
	# right edge needs to stay at or inside the content's right edge, and
	# the content's left edge on a Narrow view. The map beside the list
	# reads it to choose its side (MapPicker.panel_of).
	left_of : F32, F32 -> F32
	left_of = |button_x, ww|
		match Theme.width(ww) {
			Narrow => Theme.edge_l
			_ => F32.max(Theme.edge_l, F32.min(button_x, Theme.right_edge(ww) - card_w))
		}

	# the height of the part of the card around its rows
	frame_h : F32
	frame_h = 2.0 * pad + field_h + pad + head_h + foot_gap + foot_h

	# how many rows fit a card no taller than h, at least one and at most
	# max_rows; in the panel the list shares with the map (MapPicker) the
	# rows fill the height handed to them, at most `cap`
	rows_room : F32 -> U64
	rows_room = |h| rows_fit(h, max_rows)

	rows_fit : F32, U64 -> U64
	rows_fit = |h, cap| {
		room = (h - frame_h) / row_h
		fit = if (room < 1.0) 1 else (F32.floor_to_u64_try(room)) ?? 1
		U64.min(fit, cap)
	}

	# The card laid out in the rectangle handed to it (its left, top, width
	# and the most height it may take), for `rows` rows, or for a block of
	# `empty_h` points where no row matches.
	Layout : { card : Labels.Rect, field : Labels.Rect, head_y : F32, rows : Labels.Rect, foot_y : F32 }

	layout : Labels.Rect, U64, F32 -> Layout
	layout = |r, rows, empty_h| laid(r, rows, empty_h, max_rows)

	laid : Labels.Rect, U64, F32, U64 -> Layout
	laid = |r, rows, empty_h, cap| {
		body = if (rows == 0) empty_h else U64.to_f32(U64.min(rows, rows_fit(r.h, cap))) * row_h
		field = { x: r.x + pad, y: r.y + pad, w: r.w - 2.0 * pad, h: field_h }
		head_y = field.y + field_h + pad
		rows_box = { x: r.x + pad, y: head_y + head_h, w: r.w - 2.0 * pad, h: body }
		foot_y = rows_box.y + body + foot_gap
		{ card: { x: r.x, y: r.y, w: r.w, h: foot_y + foot_h + pad - r.y }, field, head_y, rows: rows_box, foot_y }
	}

	# the columns of a row box: the name's left and width, and the right
	# edges of the sessions, the last day and the key
	Cols : { name_x : F32, name_w : F32, sessions_r : F32, last_r : F32, key_r : F32 }

	cols_of : Labels.Rect -> Cols
	cols_of = |b| {
		key_r = b.x + b.w - pad
		last_r = key_r - key_w - col_gap
		sessions_r = last_r - last_w - col_gap
		name_x = b.x + pad
		{ name_x, name_w: sessions_r - sessions_w - col_gap - name_x, sessions_r, last_r, key_r }
	}

	# ── the list on screen ─────────────────────────────────────────────────
	# Everything one frame draws of the list: its layout, the places as it
	# matches them, the matches the query keeps, and the rows its box shows,
	# each with the match it shows and its box.
	# In the panel it shares with the map, the list takes the panel's list
	# rectangle, its rows filling that height, and draws no card of its own.
	View : { lay : Layout, entries : List(Entry), found : List(Match), top : U64, rows : List({ m : Match, box : Labels.Rect }), empty : List(Str), in_panel : Bool }

	entries_of : Ui.Model -> List(Entry)
	entries_of = |model| List.map2(MapPlaces.full_names(model.map.data.places, model.map.names), model.map.data.places, |n, p| { name: n, also: (List.find_first(model.map.names, |nm| nm.cell == p.cell)).map_ok(|nm| nm.also) ?? [], sports: p.sports })

	# the line where no place matches, and the line under it
	empty_lines : Ui.Model, Str -> { what : Str, why : Str }
	empty_lines = |model, query| {
		unnamed = List.count_if(model.map.data.places, |p| MapPlaces.by_sport(p, model.map.names))
		why = if (unnamed == 0) "N steps through every place" else if (unnamed == 1) "1 place is named by sport until its map loads; N steps through every place" else "${U64.to_str(unnamed)} places are named by sport until their map loads; N steps through every place"
		{ what: "no place called \"${Str.trim(query)}\"", why }
	}

	# words wrapped greedily to a width in the data face at a size
	wrap : Scene.Measure, Str, F32, F32 -> List(Str)
	wrap = |measure, s, size, w|
		List.fold(
			Str.split_on(s, " "),
			[],
			|acc, word|
				match List.last(acc) {
					Ok(line) => if (measure("${line} ${word}", size, Data) <= w) List.set(acc, List.len(acc) - 1, "${line} ${word}") ?? acc else List.append(acc, word)
					Err(_) => [word]
				},
		)

	# The list as it stands this frame in the rectangle handed to it (its
	# left, top, width and the most height it may take): its own card, or,
	# in the panel it shares with the map, the panel's list rectangle, its
	# rows filling that height; Closed while the list is shut.
	view : Ui.Model, Scene.Measure, Labels.Rect, Bool -> Try(View, [Closed])
	view = |model, measure, r, in_panel| {
		st = model.map.list
		if !(st.open) {
			Err(Closed)
		} else {
			es = entries_of(model)
			found = matches(st.query, es)
			w = r.w
			# the lines where no place matches, as many as the height holds
			# under the card's frame, the first always
			room_lines = (r.h - frame_h - pad) / 18.0
			empty =
				if List.is_empty(found) {
					e = empty_lines(model, st.query)
					all = List.concat(wrap(measure, e.what, 12.0, w - 4.0 * pad), wrap(measure, e.why, 11.0, w - 4.0 * pad))
					List.take_first(all, U64.max(1, if (room_lines < 1.0) 1 else (F32.floor_to_u64_try(room_lines)) ?? 1))
				} else {
					[]
				}
			cap = if (in_panel) List.len(es) else max_rows
			lay = laid(r, List.len(found), pad + 18.0 * U64.to_f32(List.len(empty)), cap)
			room = if (List.is_empty(found)) 0 else rows_fit(r.h, cap)
			top = U64.min(st.top, List.len(found) - U64.min(List.len(found), room))
			shown = List.take_first(List.drop_first(found, top), room)
			rows = List.map_with_index(shown, |m, i| { m, box: { x: lay.rows.x, y: lay.rows.y + U64.to_f32(i) * row_h, w: lay.rows.w, h: row_h } })
			Ok({ lay, entries: es, found, top, rows, empty, in_panel })
		}
	}

	# the place a point lies on a row of, if any
	row_at : View, F32, F32 -> Try(U64, [Miss])
	row_at = |v, x, y|
		match List.find_first(v.rows, |r| Marks.inside(x, y, r.box)) {
			Ok(r) => Ok(r.m.place)
			Err(_) => Err(Miss)
		}

	# The footer line: the naming under way, the places still named by
	# their sports once it is done, how many match a typed filter, or the
	# order of the whole list.
	foot_text : { places : U64, found : U64, query : Str, naming : U64, unnamed : U64 } -> Str
	foot_text = |f|
		if f.naming == 1 {
			"naming 1 place from the street map..."
		} else if f.naming > 1 {
			"naming ${U64.to_str(f.naming)} places from the street map..."
		} else if f.unnamed == 1 {
			"1 named by sport until its map loads"
		} else if f.unnamed > 1 {
			"${U64.to_str(f.unnamed)} named by sport until their map loads"
		} else if Str.trim(f.query) != "" {
			"${U64.to_str(f.found)} of ${U64.to_str(f.places)}"
		} else {
			"${U64.to_str(f.places)} places, home first, then newest"
		}

	# The places the open list is naming from the street map: those it
	# asked for that read as their sports while a naming tile is still on
	# its way and the street map can be reached.
	naming_count : Ui.Model -> U64
	naming_count = |model|
		if List.is_empty(model.map.naming.keys) or unreachable(model) {
			0
		} else {
			List.count_if(model.map.data.places, |p| List.contains(model.map.naming.asked, p.cell) and MapPlaces.by_sport(p, model.map.names))
		}

	unreachable : Ui.Model -> Bool
	unreachable = |model|
		match model.map.source {
			Unreachable(_) => Bool.True
			_ => Bool.False
		}

	placeholder : Str
	placeholder = "type to find a place..."

	# the caret of an empty field: its left edge and width, the placeholder
	# starting a gap past it so the caret never stands on its first letter
	caret_left : Labels.Rect -> F32
	caret_left = |field| field.x + 7.0

	caret_w : F32
	caret_w = 1.5

	placeholder_x : Labels.Rect -> F32
	placeholder_x = |field| caret_left(field) + caret_w + 3.0

	# a string cut with three dots to a width in the data face, between
	# whole letters (PlaceMap.cut)
	cut_to : Scene.Measure, Str, F32, F32 -> Str
	cut_to = |measure, s, size, w| PlaceMap.cut(s, w, |t| measure(t, size, Data))

	# the bytes of a string from `at`, `len` long
	part : Str, U64, U64 -> Str
	part = |s, at, len| Str.from_utf8_lossy(List.take_first(List.drop_first(Str.to_utf8(s), at), len))

	# A row's name as runs of one colour each: the letters before the match,
	# the matched letters in the ink, and the rest, the whole cut to its
	# column; the underline's span, when the matched letters show.
	name_runs : Scene.Measure, Str, Match, F32, F32, Color.Rgba -> { runs : List({ text : Str, x : F32, color : Color.Rgba }), under : Try(Labels.Rect, [NoUnder]) }
	name_runs = |measure, name, m, x, w, base| {
		shown = cut_to(measure, name, 12.0, w)
		whole = shown == name
		visible = if (whole) m.len else if (m.at + m.len + 3 <= Str.count_utf8_bytes(shown)) m.len else 0
		if visible == 0 {
			{ runs: [{ text: shown, x, color: base }], under: Err(NoUnder) }
		} else {
			pre = part(shown, 0, m.at)
			mid = part(shown, m.at, visible)
			post = Str.from_utf8_lossy(List.drop_first(Str.to_utf8(shown), m.at + visible))
			mx = x + measure(pre, 12.0, Data)
			mw = measure(mid, 12.0, Data)
			runs = List.keep_if([{ text: pre, x, color: base }, { text: mid, x: mx, color: Theme.ink }, { text: post, x: mx + mw, color: base }], |r| r.text != "")
			{ runs, under: Ok({ x: mx, y: 0.0, w: mw, h: 1.0 }) }
		}
	}

	# what a row is drawn as: the open place filled, the highlighted one
	# lifted, any other bare
	row_state : Ui.Model, U64 -> [Plain, Hot, On]
	row_state = |model, place| if (place == model.map.place) On else if (place == model.map.list.hi) Hot else Plain

	# every text the list writes, held to the region given: the field's
	# letters or its placeholder, the header, each row's name, sessions,
	# last day and key, the lines where nothing matches, and the footer
	texts : Ui.Model, Scene.Measure, View, Labels.Rect -> List(Labels.Label(Scene.Item))
	texts = |model, measure, v, region| {
		lay = v.lay
		card = lay.card
		st = model.map.list
		fix = |it, x, y, align| Scene.fixed(measure, it, { x, y, align }, region)
		field_text = if (st.query == "") fix(Scene.data(placeholder, 12.0, Theme.ink_faint), placeholder_x(lay.field), lay.field.y + 5.0, Left) else fix(Scene.data(field_shown(measure, st.query, lay.field.w - 14.0), 12.0, Theme.ink), lay.field.x + 6.0, lay.field.y + 5.0, Left)
		c = cols_of(lay.rows)
		head = [
			fix(Scene.data("place", 10.0, Theme.ink_faint), c.name_x, lay.head_y + 4.0, Left),
			fix(Scene.data("sessions", 10.0, Theme.ink_faint), c.sessions_r, lay.head_y + 4.0, Right),
			fix(Scene.data("last", 10.0, Theme.ink_faint), c.last_r, lay.head_y + 4.0, Right),
		]
		year = MapPlaces.newest_year(model.map.data.places)
		rows = List.join(
			List.map(
				v.rows,
				|r| {
					p = (List.get(model.map.data.places, r.m.place)) ?? { box: { x0: 0.0, y0: 0.0, x1: 0.0, y1: 0.0 }, anchor: { x: 0.0, y: 0.0 }, cell: 0, ids: [], count: 0, last: 0, last_day: "", sports: [] }
					e = (List.get(v.entries, r.m.place)) ?? { name: "", also: [], sports: [] }
					open = r.m.place == model.map.place
					base = if (open) Theme.ink else if (MapPlaces.by_sport(p, model.map.names)) Theme.ink_faint else Theme.ink_muted
					y = r.box.y + 7.0
					nr = name_runs(measure, e.name, r.m, c.name_x, c.name_w, base)
					names = List.map(nr.runs, |run| fix(Scene.data(run.text, 12.0, run.color), run.x, y, Left))
					day = MapPlaces.day_text(p.last_day, year)
					key = if (r.m.place == 0) [fix(Scene.data("0", 12.0, Theme.ink_faint), c.key_r, y, Right)] else []
					List.join([names, [fix(Scene.data(U64.to_str(p.count), 12.0, if (open) Theme.ink else Theme.ink_muted), c.sessions_r, y, Right)], if (day == "") [] else [fix(Scene.data(day, 12.0, if (open) Theme.ink else Theme.ink_faint), c.last_r, y, Right)], key])
				},
			),
		)
		empty = List.map_with_index(v.empty, |line, i| fix(Scene.data(line, if (i == 0) 12.0 else 11.0, if (i == 0) Theme.ink_muted else Theme.ink_faint), lay.rows.x + pad, lay.rows.y + pad + 18.0 * U64.to_f32(i), Left))
		foot = foot_text({ places: List.len(model.map.data.places), found: List.len(v.found), query: st.query, naming: naming_count(model), unnamed: List.count_if(model.map.data.places, |p| MapPlaces.by_sport(p, model.map.names)) })
		List.join([[field_text], head, rows, empty, [fix(Scene.data(cut_to(measure, foot, 11.0, card.w - 4.0 * pad), 11.0, Theme.ink_faint), card.x + 2.0 * pad, lay.foot_y + 2.0, Left)]])
	}

	# the field's letters, their end kept where they outrun it, which is
	# where typing happens
	field_shown : Scene.Measure, Str, F32 -> Str
	field_shown = |measure, s, w| if (measure(s, 12.0, Data) <= w or s == "") s else field_shown(measure, Glyphs.rest(s), w)

	# Every shape the list draws, under its texts: the card and its
	# outline, the field and its caret, each row's fill, the matched
	# letters' underline, and the scrollbar when the rows outrun the box.
	shapes : Ui.Model, Scene.Measure, View -> List(Marks.Shape)
	shapes = |model, measure, v| {
		lay = v.lay
		st = model.map.list
		card = if (v.in_panel) [] else Marks.edged(lay.card, 1.0, Color.with_alpha(Theme.ink_faint, Theme.a_seg_line), Color.with_alpha(Theme.card, Theme.a_card_over))
		field = Marks.edged(lay.field, 2.0, Theme.ink, Theme.panel)
		caret_x = caret_left(lay.field) + measure(field_shown(measure, st.query, lay.field.w - 14.0), 12.0, Data)
		caret = Marks.block({ x: caret_x, y: lay.field.y + 5.0, w: caret_w, h: field_h - 10.0 }, Theme.ink)
		c = cols_of(lay.rows)
		fills = List.join(List.map(v.rows, |r| Segmented.lit(r.box, row_state(model, r.m.place))))
		unders = List.join(
			List.map(
				v.rows,
				|r| {
					e = (List.get(v.entries, r.m.place)) ?? { name: "", also: [], sports: [] }
					match (name_runs(measure, e.name, r.m, c.name_x, c.name_w, Theme.ink)).under {
						Ok(u) => Marks.block({ ..u, y: r.box.y + 7.0 + 13.0 }, Color.with_alpha(Theme.ink, Theme.a_seg_line))
						Err(_) => []
					}
				},
			),
		)
		bar = Scroll.shapes({ x: lay.card.x + lay.card.w - pad / 2.0 - Theme.scroll_w / 2.0, top: lay.rows.y, bottom: lay.rows.y + lay.rows.h, hint_x: 0.0 }, v.top, List.len(v.rows), List.len(v.found))
		List.join([card, field, caret, fills, unders, bar])
	}
}

entry : Str, List(Str) -> MapList.Entry
entry = |name, sports| { name, also: [], sports }

# Typed text keeps printable ASCII, folds accented Latin letters to their
# base and drops combining marks and other characters.
expect MapList.ascii_of("São Paulo") == "Sao Paulo" and MapList.ascii_of("sa\u(0303)o") == "sao" and MapList.ascii_of("Zürich-Łódź") == "Zurich-Lodz" and MapList.ascii_of("a\u(4e2d)b\n") == "ab" and MapList.ascii_of("Straße") == "Strase"

# The query matches case and accents aside: a name that starts with it
# ranks first, then a name with a word that does, then a name holding it
# anywhere, then a place only another name of its town matches, then one
# only its sports match; within a rank the places'
# order holds; with nothing typed every place stands in its order.
expect {
	es = [entry("Ride/Run", ["Ride", "Run"]), entry("Lisbon", ["Run"]), entry("Sao Paulo", ["Run"]), entry("Paulo Afonso", ["Ride"]), entry("Ilha Paulino", ["Walk"]), entry("Toronto", ["Ride"])]
	got = MapList.matches("PAU", es)
	List.map(got, |m| { place: m.place, rank: m.rank, at: m.at }) == [{ place: 3, rank: 1, at: 0 }, { place: 2, rank: 2, at: 4 }, { place: 4, rank: 2, at: 5 }]
		and List.map(MapList.matches("são", es), |m| m.place) == [2]
		and List.map(MapList.matches("ride", es), |m| { place: m.place, rank: m.rank }) == [{ place: 0, rank: 1 }, { place: 3, rank: 5 }, { place: 5, rank: 5 }]
		and List.map(MapList.matches("run", es), |m| m.rank) == [2, 5, 5]
		and List.map(MapList.matches("onto", es), |m| { place: m.place, rank: m.rank, at: m.at, len: m.len }) == [{ place: 5, rank: 3, at: 3, len: 4 }]
		and MapList.matches("xyz", es) == [] and List.map(MapList.matches("  ", es), |m| m.place) == [0, 1, 2, 3, 4, 5]
}

# The card hangs under the chip row from the button, moved left to stay
# inside the content's right edge, 344 wide on a Full or Half view and the
# content's width on a Narrow one; its rows fit under the bottom it is
# handed, ten at most and one at least.
expect {
	l = MapList.layout({ x: 600.0, y: MapList.top_y, w: 344.0, h: 1000.0 }, 20, 0.0)
	short = MapList.layout({ x: 600.0, y: MapList.top_y, w: 344.0, h: 200.0 }, 20, 0.0)
	MapList.left_of(949.0, 1333.0) == 949.0 and MapList.left_of(1200.0, 1333.0) == Theme.right_edge(1333.0) - 344.0 and MapList.left_of(300.0, 500.0) == Theme.edge_l
		and MapList.width_of(1333.0) == 344.0 and MapList.width_of(666.0) == 344.0 and MapList.width_of(500.0) == Theme.right_edge(500.0) - Theme.edge_l
		and l.rows.h == 260.0 and l.card.y + l.card.h <= MapList.top_y + 1000.0 and short.card.h <= 200.0 and short.rows.h == 4.0 * MapList.row_h
		and MapList.rows_room(10.0) == 1 and l.field.h == MapList.field_h and l.rows.y == l.field.y + MapList.field_h + MapList.pad + MapList.head_h
}

# The footer names the naming under way, then the places still named by
# sport, then a filter's count, then the list's order, each in the
# singular for one.
expect {
	f = { places: 20, found: 20, query: "", naming: 0, unnamed: 0 }
	MapList.foot_text({ ..f, naming: 3, unnamed: 3 }) == "naming 3 places from the street map..." and MapList.foot_text({ ..f, naming: 1 }) == "naming 1 place from the street map..."
		and MapList.foot_text({ ..f, unnamed: 2 }) == "2 named by sport until their map loads" and MapList.foot_text({ ..f, unnamed: 1 }) == "1 named by sport until its map loads"
		and MapList.foot_text({ ..f, query: "li", found: 3 }) == "3 of 20" and MapList.foot_text(f) == "20 places, home first, then newest"
}

# Names keep their accents and match without them: `sao` finds São Paulo
# and `queretaro` Santiago de Querétaro, each underlined over the name's
# own letters, accented ones included.
expect {
	es = [entry("São Paulo", ["Run"]), entry("Santiago de Querétaro", ["Ride"]), entry("Kraków", ["Run"])]
	sao = MapList.matches("sao", es)
	que = MapList.matches("queretaro", es)
	List.map(sao, |m| { place: m.place, at: m.at, len: m.len }) == [{ place: 0, at: 0, len: 4 }]
		and List.map(que, |m| { place: m.place, rank: m.rank, at: m.at, len: m.len }) == [{ place: 1, rank: 2, at: 12, len: 10 }]
		and List.map(MapList.matches("krakow", es), |m| m.place) == [2] and List.map(MapList.matches("KRAKÓW", es), |m| m.place) == [2]
}

# A place is found by the other names of its town after every place its
# shown name matches, underlining nothing in its row: `mexico city` finds
# Ciudad de México, `lisbon` Lisboa, and `lis` finds Lisboa by its own name
# first.
expect {
	es = [{ name: "Ciudad de México", also: ["Mexico City"], sports: ["Run"] }, { name: "Lisboa", also: ["Lisbon"], sports: ["Run"] }, { name: "Lisbon Falls", also: [], sports: ["Ride"] }]
	List.map(MapList.matches("mexico city", es), |m| { place: m.place, rank: m.rank, len: m.len }) == [{ place: 0, rank: 4, len: 0 }]
		and List.map(MapList.matches("lisbon", es), |m| { place: m.place, rank: m.rank }) == [{ place: 2, rank: 1 }, { place: 1, rank: 4 }]
		and List.map(MapList.matches("lis", es), |m| m.place) == [1, 2]
		and List.map(MapList.matches("ciudad", es), |m| m.rank) == [1]
}
