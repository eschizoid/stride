import rr.Color
import rr.Draw
import rr.Texture
import Labels
import Theme

Marks :: [].{
	# ── the marks every chart draws with ──────────────────────────────────
	# One look for every chart: a bar, a stack, a reference line, a line,
	# an area, a dot, a range between two dots, a chip, a swatch, a grid
	# rule and the surfaces they sit on. Each primitive is pure: it returns
	# the shapes it is made of, every size and opacity read from Theme, so
	# its geometry is checked by the expects below and a view names WHAT it
	# draws, never how. draw! is the one place a shape reaches the frame.
	#
	# Every filled shape is a list of triangles, each wound counter-clockwise
	# as drawn with y down, the order the window's triangle fill keeps (it
	# culls the other). A shape is tessellated so no two of its triangles
	# overlap, so a translucent mark shows one even tint and no seam.

	Pt : Labels.Pt

	Rect : Labels.Rect

	Shape : [
		Tris({ points : List(Pt), color : Color.Rgba }),
	]

	draw! : Draw.Frame, List(Shape) => {}
	draw! = |frame, shapes|
		List.for_each!(
			shapes,
			|s|
				match s {
					Tris(t) => frame.triangles!({ points: t.points, color: t.color })
				},
		)

	# An authored image, white on transparent, drawn into a box and tinted
	# in the colour given, so an icon's colour is a Theme colour like every
	# other mark's.
	icon! : Draw.Frame, Texture.Texture, Rect, Color.Rgba => {}
	icon! = |frame, tex, b, tint| frame.texture!({ texture: tex, placement: Into({ x: b.x, y: b.y, width: b.w, height: b.h }), tint })

	# Pieces of one image in its own colours, each cut from the image's
	# pixels at `from` and laid into its box, a faint one at the dim
	# opacity, all in one call to the frame: the way a marked view draws a
	# picture that carries its colours, as the coach panel draws emoji.
	Cutout : { from : Rect, into : Rect, faint : Bool }

	cutouts! : Draw.Frame, Texture.Texture, List(Cutout) => {}
	cutouts! = |frame, tex, cuts|
		frame.texture_instances!({
			texture: tex,
			instances: List.map(
				cuts,
				|p| {
					source: { x: p.from.x, y: p.from.y, width: p.from.w, height: p.from.h },
					dest: { x: p.into.x, y: p.into.y, width: p.into.w, height: p.into.h },
					origin: { x: 0.0, y: 0.0 },
					rotation: 0.0,
					tint: if (p.faint) Color.with_alpha(Color.white, Theme.a_dim) else Color.white,
				},
			),
		})

	# ── the map's native paths ───────────────────────────────────────────
	# Two things the map draws stay the frame's own, each behind one call
	# here so a marked view names no frame method: a picture already
	# painted into a render target, laid whole into a box at an opacity
	# from 0 to 255, and a street map tile's lines, thousands to a tile, as
	# the frame's line strips at the width and colour the street map's
	# style gives each kind. A street line is the map's ground, not data,
	# and wears no cap; every data line on the map is a tessellated line
	# like any chart's.
	picture! : Draw.Frame, Draw.RenderTexture, Rect, U8 => {}
	picture! = |frame, rt, b, a| frame.texture!({ texture: rt.texture(), source: Region(rt.source()), placement: Into({ x: b.x, y: b.y, width: b.w, height: b.h }), tint: Color.with_alpha(Color.white, a) })

	street! : Draw.Frame, List(Pt), F32, Color.Rgba => {}
	street! = |frame, pts, w, color| frame.line_strip!({ points: pts, stroke: Draw.stroke(color, w) })

	# the scissor a view cuts its drawing to, in the target's pixels
	Clip : Draw.Rect

	# Triangles already wound the way the window fills, such as a street
	# map tile's fills, which arrive tessellated: one shape in one colour.
	mesh : List(Pt), Color.Rgba -> List(Shape)
	mesh = |points, color| if (List.is_empty(points)) [] else [Tris({ points, color })]

	# ── tessellation ─────────────────────────────────────────────────────
	pi : F32
	pi = 3.14159265

	# twice a triangle's signed area: positive runs clockwise as drawn with
	# y down, negative counter-clockwise
	area2 : Pt, Pt, Pt -> F32
	area2 = |a, b, c| (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)

	# a triangle wound the way the window fills
	tri : Pt, Pt, Pt -> List(Pt)
	tri = |a, b, c| if (area2(a, b, c) > 0.0) [a, c, b] else [a, b, c]

	# a convex outline's triangles, fanned from its first point
	fan : List(Pt) -> List(Pt)
	fan = |poly|
		match List.first(poly) {
			Ok(p0) => {
				rest = List.drop_first(poly, 1)
				List.join(List.map2(List.drop_last(rest, 1), List.drop_first(rest, 1), |a, b| tri(p0, a, b)))
			}
			Err(_) => []
		}

	# 0 to n - 1
	upto : U64 -> List(U64)
	upto = |n| List.map_with_index(List.repeat(0.U8, n), |_, i| i)

	# the points of a quarter arc from angle a0 (radians, y down, so a
	# quarter turn on points down), in `n` steps; one point, the centre, for
	# a square corner
	arc : F32, F32, F32, F32, U64 -> List(Pt)
	arc = |cx, cy, r, a0, n|
		if (n == 0 or r <= 0.0) [{ x: cx, y: cy }]
		else List.map(
			upto(n + 1),
			|i| {
				a = a0 + (pi / 2.0) * U64.to_f32(i) / U64.to_f32(n)
				{ x: cx + r * F32.cos(a), y: cy + r * F32.sin(a) }
			},
		)

	corner_steps : F32 -> U64
	corner_steps = |r| if (r <= 0.0) 0 else if (r <= 2.0) 3 else if (r <= 4.0) 4 else 6

	Corners : { tl : F32, tr : F32, br : F32, bl : F32 }

	# A box's outline with each corner rounded by its own radius, clockwise
	# from the top-left. A radius is held to half the box's width, and to
	# half its height when the corner across that height is rounded too, or
	# to the whole height when it is square, so a band as tall as its
	# radius rounds one end fully.
	outline : Rect, Corners -> List(Pt)
	outline = |b, c| {
		fit = |r, across| F32.max(0.0, F32.min(r, F32.min(b.w / 2.0, if (across > 0.0) (b.h / 2.0) else b.h)))
		tl = fit(c.tl, c.bl)
		tr = fit(c.tr, c.br)
		br = fit(c.br, c.tr)
		bl = fit(c.bl, c.tl)
		List.join([
			arc(b.x + tl, b.y + tl, tl, pi, corner_steps(tl)),
			arc(b.x + b.w - tr, b.y + tr, tr, 1.5 * pi, corner_steps(tr)),
			arc(b.x + b.w - br, b.y + b.h - br, br, 0.0, corner_steps(br)),
			arc(b.x + bl, b.y + b.h - bl, bl, 0.5 * pi, corner_steps(bl)),
		])
	}

	square : Corners
	square = { tl: 0.0, tr: 0.0, br: 0.0, bl: 0.0 }

	all : F32 -> Corners
	all = |r| { tl: r, tr: r, br: r, bl: r }

	empty : Rect -> Bool
	empty = |b| b.w <= 0.0 or b.h <= 0.0

	shaped : Rect, Corners, Color.Rgba -> List(Shape)
	shaped = |b, c, color| if (empty(b)) [] else [Tris({ points: fan(outline(b, c)), color })]

	# a colour mixed with another, `pct` percent of the other, keeping the
	# first's opacity
	mix : Color.Rgba, Color.Rgba, U32 -> Color.Rgba
	mix = |a, b, pct| {
		ch = |x, y| U32.to_u8_wrap((U8.to_u32(x) * (100 - pct) + U8.to_u32(y) * pct + 50) // 100)
		Color.rgba(ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b), a.a)
	}

	# the box a shape covers, for the expects
	bounds : Shape -> Rect
	bounds = |s|
		match s {
			Tris(t) => {
				first = (List.first(t.points)) ?? { x: 0.0, y: 0.0 }
				e = List.fold(t.points, { x0: first.x, y0: first.y, x1: first.x, y1: first.y }, |a, p| { x0: F32.min(a.x0, p.x), y0: F32.min(a.y0, p.y), x1: F32.max(a.x1, p.x), y1: F32.max(a.y1, p.y) })
				{ x: e.x0, y: e.y0, w: e.x1 - e.x0, h: e.y1 - e.y0 }
			}
		}

	# every triangle a shape holds is wound the way the window fills
	wound : Shape -> Bool
	wound = |s|
		match s {
			Tris(t) => List.all(
				List.chunks_of(t.points, 3),
				|c| match c {
					[a, b, d] => area2(a, b, d) <= 0.0
					_ => Bool.False
				},
			)
		}

	# the area a shape's triangles cover, for the expects
	area_of : Shape -> F32
	area_of = |s|
		match s {
			Tris(t) => List.fold(
				List.chunks_of(t.points, 3),
				0.0,
				|acc, c|
					match c {
						[a, b, d] => acc + area2(a, b, d).abs() / 2.0
						_ => acc
					},
			)
		}

	# a closed outline's area
	poly_area : List(Pt) -> F32
	poly_area = |poly| {
		n = List.len(poly)
		twice = List.fold(
			List.map_with_index(poly, |p, i| { p, q: (List.get(poly, (i + 1) % n)) ?? p }),
			0.0,
			|acc, e| acc + e.p.x * e.q.y - e.q.x * e.p.y,
		)
		twice.abs() / 2.0
	}

	# ── surfaces ─────────────────────────────────────────────────────────
	block : Rect, Color.Rgba -> List(Shape)
	block = |b, color| shaped(b, square, color)

	round : Rect, F32, Color.Rgba -> List(Shape)
	round = |b, r, color| shaped(b, all(r), color)

	# a card: the raised surface a figure, a reading or a hover detail sits on
	card : Rect -> List(Shape)
	card = |b| round(b, Theme.card_r, Theme.card)

	# a panel that floats over a card, as a picked day's readings do: the
	# surface glow, chip_r round, so it reads as a layer above the card and
	# the lines under it do not seem to stop at its edge
	layer : Rect -> List(Shape)
	layer = |b| round(b, Theme.chip_r, Theme.glow_c)

	# a box rounded by half its short side: a rail, a pip, a switch's track
	capsule : Rect, Color.Rgba -> List(Shape)
	capsule = |b, color| round(b, F32.min(b.w, b.h) / 2.0, color)

	# A control's edge: a box rounded chip_r in the edge's colour, and the
	# ground inside it, w in from every side and rounded chip_r less w, so
	# the edge keeps its width around the corners.
	edged : Rect, F32, Color.Rgba, Color.Rgba -> List(Shape)
	edged = |b, w, edge, ground| List.concat(round(b, Theme.chip_r, edge), round({ x: b.x + w, y: b.y + w, w: b.w - 2.0 * w, h: b.h - 2.0 * w }, Theme.chip_r - w, ground))

	# a ring d outside a chip, its corners concentric with the chip's
	chip_ring : Rect, F32, Color.Rgba -> List(Shape)
	chip_ring = |b, d, color| round({ x: b.x - d, y: b.y - d, w: b.w + 2.0 * d, h: b.h + 2.0 * d }, Theme.chip_r + d, color)

	# ── boxes: a figure's card and a reading's tile ──────────────────────
	# A view boxes its content by one rule (docs/viz.md, "Boxes"): a figure
	# (a chart, a table, a calendar, a list of rows) sits in one card with
	# its legend, caption, axis titles and empty note; one reading sits in a
	# tile; no box sits inside another. A view lists the cards and tiles it
	# draws as boxes and draws them through `boxes`, so the list the gate
	# judges for nesting (Labels.nested) is the list the window draws; a
	# text inside a box names that box, or a box inside it, as its region,
	# so a text that leaves its box fails the label gate. Hover cards float
	# above and are not boxes.
	figure : Str, Rect -> Labels.Mark
	figure = |name, b| { key: "the ${name} card", box: b }

	tile : Str, Rect -> Labels.Mark
	tile = |name, b| { key: "the ${name} tile", box: b }

	# the room inside a card or a tile: card_pad in from every edge
	room : Rect -> Rect
	room = |b| { x: b.x + Theme.card_pad, y: b.y + Theme.card_pad, w: F32.max(0.0, b.w - 2.0 * Theme.card_pad), h: F32.max(0.0, b.h - 2.0 * Theme.card_pad) }

	# the box whose room is the one given
	around : Rect -> Rect
	around = |b| { x: b.x - Theme.card_pad, y: b.y - Theme.card_pad, w: b.w + 2.0 * Theme.card_pad, h: b.h + 2.0 * Theme.card_pad }

	# every card and tile a view lists, drawn alike
	boxes : List(Labels.Mark) -> List(Shape)
	boxes = |bs| List.join(List.map(bs, |b| card(b.box)))

	# a shaded span of a plot, its colour the caller's
	shade : Rect, Color.Rgba -> List(Shape)
	shade = |b, color| block(b, color)

	# whether the pointer at (x, y) is over a box, edges included
	inside : F32, F32, Rect -> Bool
	inside = |x, y, b| x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h

	# A gauge: a track and the share of it filled, both fully rounded; a
	# fill too short to round both ends is a sliver rounded only at its
	# start, so any share of at least half a pixel shows.
	gauge : Rect, F32, Color.Rgba -> List(Shape)
	gauge = |b, frac, color| {
		fw = b.w * F32.max(0.0, F32.min(frac, 1.0))
		r = b.h / 2.0
		List.concat(
			round(b, r, Color.with_alpha(Theme.ink_faint, Theme.a_track)),
			if (fw >= b.h) round({ ..b, w: fw }, r, color)
			else if (fw >= 0.5) shaped({ ..b, w: fw }, { tl: r, tr: 0.0, br: 0.0, bl: r }, color)
			else [],
		)
	}

	# A scrollbar: a track scroll_w wide and its thumb, `thumb_y` down the
	# track and `thumb_h` tall, both fully rounded.
	scrollbar : Rect, F32, F32 -> List(Shape)
	scrollbar = |track, thumb_y, thumb_h|
		List.concat(
			round(track, track.w / 2.0, Color.with_alpha(Theme.ink_faint, Theme.a_dash)),
			round({ ..track, y: track.y + thumb_y, h: thumb_h }, track.w / 2.0, Theme.ink_muted),
		)

	# ── bars ─────────────────────────────────────────────────────────────
	# A bar from its baseline to its value: one outline, rounded by bar_r
	# at the value end and square at the baseline, worn on the one gradient
	# every bar and every stack part wears (graded). A bar Up or Down stands
	# on a horizontal baseline; a bar Right runs from a vertical one.
	bar : Rect, Color.Rgba, [Up, Down, Right] -> List(Shape)
	bar = |b, color, dir|
		if empty(b) {
			[]
		} else {
			match dir {
				Up => {
					r = F32.min(Theme.bar_r, F32.min(b.w / 2.0, b.h))
					graded(b, { tl: r, tr: r, br: 0.0, bl: 0.0 }, color, Up)
				}
				Down => {
					r = F32.min(Theme.bar_r, F32.min(b.w / 2.0, b.h))
					graded(b, { tl: 0.0, tr: 0.0, br: r, bl: r }, color, Down)
				}
				Right => {
					r = F32.min(Theme.bar_r, F32.min(b.h / 2.0, b.w))
					graded(b, { tl: 0.0, tr: r, br: r, bl: 0.0 }, color, Right)
				}
			}
		}

	# A box's outline, its corners by `c`, cut into bands across its length,
	# its value end Up at its top, Down at its bottom or Right at its right
	# edge. Each band is the outline between two band edges (band_edges),
	# an edge shared exactly by the bands on either side of it, so no band
	# overlaps or leaves a gap beside the next, and each wears the colour of
	# its middle on one gradient: full at the value end, mixed base_mix
	# percent with the panel at the other. A band is tessellated across its
	# length (sliced), never fanned. A Right box is cut as its mirror across
	# the diagonal, whose bands run the other way, and mirrored back.
	graded : Rect, Corners, Color.Rgba, [Up, Down, Right] -> List(Shape)
	graded = |b, c, color, dir|
		if empty(b) {
			[]
		} else {
			swap = |p| { x: p.y, y: p.x }
			across = if (dir == Right) { x: b.y, y: b.x, w: b.h, h: b.w } else b
			poly = if (dir == Right) List.map(outline(b, c), swap) else outline(b, c)
			low = mix(color, Theme.panel, Theme.base_mix)
			n = band_count(across.h)
			edges = band_edges(poly, across.y, across.h, n)
			edge = |i| (List.get(edges, i)) ?? (across.y + across.h)
			List.keep_oks(
				upto(n),
				|i| {
					band = slab(poly, edge(i), edge(i + 1))
					flat = sliced(band)
					pts = List.join(
						List.map(
							List.chunks_of(if (dir == Right) List.map(flat, swap) else flat, 3),
							|t| match t {
								[p, q, r] => tri(p, q, r)
								_ => []
							},
						),
					)
					mid = (U64.to_f32(i) + 0.5) / U64.to_f32(n)
					from_value = if (dir == Up) mid else 1.0 - mid
					if (List.is_empty(pts)) Err(Empty) else Ok(Tris({ points: pts, color: blend(color, low, from_value) }))
				},
			)
		}

	# A convex outline's triangles, sliced across at every height one of
	# its points stands at: each slice is the trapezoid between two
	# neighbouring heights, its two triangles spanning the outline's width,
	# so no triangle is a long sliver. A sliver's winding is what a
	# rasterizer snapping corners to its subpixel grid can read the other
	# way and cull, and a culled sliver along a fan's diagonal shows the
	# panel through the shape as a dotted seam. The outline's top and
	# bottom heights are kept exactly, since the bands beside it share
	# them; a height inside slice_gap of a kept one joins it, so no slice
	# is thinner than that, and a slice with no width draws nothing.
	sliced : List(Pt) -> List(Pt)
	sliced = |poly| {
		ys = List.sort_with(List.map(poly, |p| p.y), |a, b| if (a < b) Before else if (a > b) After else Same)
		match (List.first(ys), List.last(ys)) {
			(Ok(top), Ok(bottom)) if bottom - top > 0.0 => {
				inner = List.fold(
					List.keep_if(ys, |y| y - top >= slice_gap and bottom - y >= slice_gap),
					[top],
					|acc, y|
						match List.last(acc) {
							Ok(prev) if y - prev < slice_gap => acc
							_ => List.append(acc, y)
						},
				)
				levels = List.append(inner, bottom)
				List.join(
					List.map2(
						List.drop_last(levels, 1),
						List.drop_first(levels, 1),
						|ya, yb| {
							a = span_at(poly, ya)
							z = span_at(poly, yb)
							la = { x: a.l, y: ya }
							ra = { x: a.r, y: ya }
							rz = { x: z.r, y: yb }
							lz = { x: z.l, y: yb }
							List.concat(
								if (a.r - a.l > 0.0) [la, ra, rz] else [],
								if (z.r - z.l > 0.0) [la, rz, lz] else [],
							)
						},
					),
				)
			}
			_ => []
		}
	}

	# the thinnest slice `sliced` cuts, in pixels
	slice_gap : F32
	slice_gap = 0.001

	# The n + 1 edges of a box's n bands, from y0 down a length h: evenly
	# spaced, but an inner edge nearer than `reach` to a height one of the
	# outline's points stands at moves onto that height. An edge falling
	# just short of where a rounded corner ends leaves the band beyond it a
	# slice a fraction of a pixel deep along the edge they share, and a
	# rasterizer can drop a slice that thin, showing the ground through the
	# shape as a hairline across it. `reach` is band_clear, or under half a
	# band where bands are shorter than that, so no edge passes or meets
	# its neighbour and every band keeps some length.
	band_edges : List(Pt), F32, F32, U64 -> List(F32)
	band_edges = |poly, y0, h, n| {
		reach = F32.min(band_clear, h / U64.to_f32(n) / 2.0)
		List.map(
			upto(n + 1),
			|i|
				if i >= n {
					y0 + h
				} else if i == 0 {
					y0
				} else {
					e = y0 + h * U64.to_f32(i) / U64.to_f32(n)
					near = List.fold(poly, { y: e, d: reach }, |acc, p| if ((p.y - e).abs() < acc.d) { y: p.y, d: (p.y - e).abs() } else acc)
					near.y
				},
		)
	}

	# how near a band edge may fall to a point of its outline, in logical
	# units, before it moves onto the point's height
	band_clear : F32
	band_clear = 0.5

	# where a convex outline crosses the height y: its leftmost and
	# rightmost x there
	span_at : List(Pt), F32 -> { l : F32, r : F32 }
	span_at = |poly, y| {
		n = List.len(poly)
		xs = List.join(
			List.map_with_index(
				poly,
				|p, i| {
					q = (List.get(poly, (i + 1) % n)) ?? p
					if (p.y == q.y) (if (p.y == y) [p.x, q.x] else [])
					else if ((p.y <= y and y <= q.y) or (q.y <= y and y <= p.y)) [p.x + (q.x - p.x) * (y - p.y) / (q.y - p.y)]
					else []
				},
			),
		)
		first = (List.first(xs)) ?? 0.0
		List.fold(xs, { l: first, r: first }, |acc, x| { l: F32.min(acc.l, x), r: F32.max(acc.r, x) })
	}

	# A bar's bands: bar_bands of them, at the same fractions of every
	# bar's length, so bars of one colour share their band colours and
	# `batched` draws each colour once for all of them; a bar under a pixel
	# long is one band.
	band_count : F32 -> U64
	band_count = |h| if (h < 1.0) 1 else Theme.bar_bands

	# Shapes merged by colour, each colour drawn once, in the order its
	# first shape came: for marks that never overlap one another, such as
	# the bars of one chart, where draw order between them cannot show.
	batched : List(Shape) -> List(Shape)
	batched = |shapes|
		List.fold(
			shapes,
			[],
			|acc, s|
				match s {
					Tris(t) =>
						match List.find_first_index(
							acc,
							|a| match a {
								Tris(u) => u.color == t.color
							},
						) {
							Ok(i) => List.map_with_index(
								acc,
								|a, k| if (k == i) (
									match a {
										Tris(u) => Tris({ ..u, points: List.concat(u.points, t.points) })
									}
								) else a,
							)
							Err(_) => List.append(acc, s)
						}
				},
		)

	# a colour moved `t` of the way to another, keeping the first's opacity
	blend : Color.Rgba, Color.Rgba, F32 -> Color.Rgba
	blend = |a, b, t| {
		ch = |x, y| U64.to_u8_wrap((F32.round_to_u64_try(U8.to_f32(x) + (U8.to_f32(y) - U8.to_f32(x)) * t)) ?? 0)
		Color.rgba(ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b), a.a)
	}

	# a convex outline cut to the band between heights ya and yb; a point
	# made where an edge crosses a cut lies exactly on the cut
	slab : List(Pt), F32, F32 -> List(Pt)
	slab = |poly, ya, yb| clip_y(clip_y(poly, ya, Below), yb, Above)

	clip_y : List(Pt), F32, [Above, Below] -> List(Pt)
	clip_y = |poly, at, keep| {
		n = List.len(poly)
		kept = |p| if (keep == Below) (p.y >= at) else p.y <= at
		cross = |a, b| { x: a.x + (b.x - a.x) * (at - a.y) / (b.y - a.y), y: at }
		List.join(
			List.map_with_index(
				poly,
				|cur, i| {
					prev = (List.get(poly, (i + n - 1) % n)) ?? cur
					if (kept(cur)) (if (kept(prev)) [cur] else [cross(prev, cur), cur])
					else if (kept(prev)) [cross(prev, cur)]
					else []
				},
			),
		)
	}

	# the stub a slot with nothing to show keeps at its baseline
	stub : Rect -> List(Shape)
	stub = |b| round(b, Theme.stub_h / 2.0, Color.with_alpha(Theme.ink_faint, Theme.a_stub))

	# A planned bar: the bar's outline, rounded at its value end and square
	# at its baseline, drawn hair_w wide just inside its box, unfilled.
	bar_outline : Rect, Color.Rgba -> List(Shape)
	bar_outline = |b, color|
		if b.w <= Theme.hair_w or b.h <= Theme.hair_w {
			[]
		} else {
			hw = Theme.hair_w / 2.0
			inner = { x: b.x + hw, y: b.y + hw, w: b.w - Theme.hair_w, h: b.h - Theme.hair_w }
			r = F32.min(Theme.bar_r, F32.min(inner.w / 2.0, inner.h))
			ring = outline(inner, { tl: r, tr: r, br: 0.0, bl: 0.0 })
			stroke(List.concat(ring, List.take_first(ring, 1)), Theme.hair_w, color)
		}

	# A projected bar: its box's edges hair_w wide just inside it, each cut
	# into dashes dash_on long and dash_off apart from the edge's start, so
	# an edge shorter than one dash and its gap stays whole.
	dashed_outline : Rect, Color.Rgba -> List(Shape)
	dashed_outline = |b, color|
		if b.w <= Theme.hair_w or b.h <= Theme.hair_w {
			[]
		} else {
			hw = Theme.hair_w
			runs = |len| if (len <= Theme.dash_on + Theme.dash_off) [{ a: 0.0, l: len }] else List.map(dash_starts(0.0, len, []), |a| { a, l: F32.min(Theme.dash_on, len - a) })
			across = |y| List.map(runs(b.w), |r| { x: b.x + r.a, y, w: r.l, h: hw })
			down = |x| List.map(runs(b.h), |r| { x, y: b.y + r.a, w: hw, h: r.l })
			List.join(List.map(List.join([across(b.y), across(b.y + b.h - hw), down(b.x), down(b.x + b.w - hw)]), |d| block(d, color)))
		}

	# a key's square for a bar drawn outlined, plain or dashed
	swatch_outline : Rect, Color.Rgba -> List(Shape)
	swatch_outline = |b, color| bar_outline({ x: b.x, y: b.y, w: Theme.swatch, h: Theme.swatch }, color)

	swatch_dashed : Rect, Color.Rgba -> List(Shape)
	swatch_dashed = |b, color| dashed_outline({ x: b.x, y: b.y, w: Theme.swatch, h: Theme.swatch }, color)

	Part : { len : F32, color : Color.Rgba }

	# A stack's parts along its axis from the base: each starts where the
	# one before it ended and gives up stack_gap at its far end, but the
	# last, which ends at the stack's full length, and a part too short to
	# keep a pixel after the gap, which keeps its whole length instead, so
	# every part a pixel long shows. Parts under a pixel are not drawn.
	pieces : List(Part) -> List({ start : F32, len : F32, color : Color.Rgba, last : Bool })
	pieces = |parts| {
		top = List.fold(List.map_with_index(parts, |p, i| { p, i }), Err(None), |acc, e| if (e.p.len >= 1.0) Ok(e.i) else acc)
		match top {
			Err(_) => []
			Ok(ti) => {
				placed = List.fold(
					List.take_first(parts, ti + 1),
					{ at: 0.0, i: 0, out: [] },
					|acc, p| {
						last = acc.i == ti
						len = if (last or p.len - Theme.stack_gap < 1.0) p.len else p.len - Theme.stack_gap
						{ at: acc.at + p.len, i: acc.i + 1, out: if (len >= 1.0) List.append(acc.out, { start: acc.at, len, color: p.color, last }) else acc.out }
					},
				)
				placed.out
			}
		}
	}

	# a stack part's corner radii: its near end square where it stands on
	# the baseline and seg_r above a gap, its far end bar_r on the last part
	# and seg_r on any other
	ends : { start : F32, last : Bool } -> { near : F32, far : F32 }
	ends = |p| { near: if (p.start <= 0.0) 0.0 else Theme.seg_r, far: if (p.last) Theme.bar_r else Theme.seg_r }

	# A stack of parts in one box, base first, stack_gap of ground between
	# parts, each part's corners by `ends`: Up stacks from the box's bottom,
	# Right from its left edge. Each part is graded on its own, full at its
	# far end and faded toward its near one, as a bar is.
	stack_parts : Rect, List(Part), [Up, Right] -> List({ box : Rect, corners : Corners, color : Color.Rgba })
	stack_parts = |b, parts, dir|
		List.map(
			pieces(parts),
			|p| {
				e = ends({ start: p.start, last: p.last })
				match dir {
					Up => { box: { x: b.x, y: b.y + b.h - p.start - p.len, w: b.w, h: p.len }, corners: { tl: e.far, tr: e.far, br: e.near, bl: e.near }, color: p.color }
					Right => { box: { x: b.x + p.start, y: b.y, w: p.len, h: b.h }, corners: { tl: e.near, tr: e.far, br: e.far, bl: e.near }, color: p.color }
				}
			},
		)

	stack : Rect, List(Part), [Up, Right] -> List(Shape)
	stack = |b, parts, dir| List.join(List.map(stack_parts(b, parts, dir), |p| graded(p.box, p.corners, p.color, if (dir == Up) Up else Right)))

	# ── repeats ──────────────────────────────────────────────────────────
	# A repeat is one effort of a set floating at its level, as a pool
	# swim's 100 at its pace: a stack part standing alone. It is rep_h tall
	# and centred on its level, and half stack_gap short of its span at
	# either end, so two repeats that meet stand stack_gap apart, as a
	# stack's parts do; it is rounded seg_r at every corner and filled flat,
	# since it has no baseline for the bar gradient to run from. A span too
	# short to keep rep_min after its gap draws rep_min wide, centred on
	# the span, so no effort vanishes.
	repeat_box : F32, F32, F32 -> Rect
	repeat_box = |x0, x1, y| {
		inset = Theme.stack_gap / 2.0
		w = x1 - x0 - 2.0 * inset
		top = y - Theme.rep_h / 2.0
		if (w >= Theme.rep_min) { x: x0 + inset, y: top, w, h: Theme.rep_h } else { x: (x0 + x1 - Theme.rep_min) / 2.0, y: top, w: Theme.rep_min, h: Theme.rep_h }
	}

	repeat : Rect, Color.Rgba -> List(Shape)
	repeat = |b, color| round(b, Theme.seg_r, color)

	# A bracket over a span from x0 to x1, its top at y: a hair_w rule
	# across the span and, under its ends, a tick down to bracket_h, in the
	# baseline's ink, the three meeting without overlap. A span too narrow
	# for two ticks is the rule alone.
	bracket : F32, F32, F32 -> List(Shape)
	bracket = |x0, x1, y| {
		ink = Color.with_alpha(Theme.ink_faint, Theme.a_base)
		w = x1 - x0
		tick = |x| block({ x, y: y + Theme.hair_w, w: Theme.hair_w, h: Theme.bracket_h - Theme.hair_w }, ink)
		rule = block({ x: x0, y, w, h: Theme.hair_w }, ink)
		if (w < 2.0 * Theme.hair_w) rule else List.join([rule, tick(x0), tick(x1 - Theme.hair_w)])
	}

	# ── rules ────────────────────────────────────────────────────────────
	# A reference line at height y from x0 to x1 over bars spanning
	# `spans`: at each bar a short ref_w tick in ink_muted on each side,
	# ref_over long and meeting the bar's edge, so no part of the line
	# crosses a bar's body; and between the bars the line dashed dash_on
	# on, dash_off off from x0 in faint ink.
	ref_parts : F32, F32, F32, List({ x0 : F32, x1 : F32 }) -> { ticks : List(Rect), dashes : List(Rect) }
	ref_parts = |y, x0, x1, spans| {
		hw = Theme.ref_w / 2.0
		blocked = List.map(spans, |s| { a: s.x0 - Theme.ref_over, b: s.x1 + Theme.ref_over })
		ticks = List.join(List.map(spans, |s| [{ x: s.x0 - Theme.ref_over, y: y - hw, w: Theme.ref_over, h: Theme.ref_w }, { x: s.x1, y: y - hw, w: Theme.ref_over, h: Theme.ref_w }]))
		runs = List.join(List.map(dash_starts(x0, x1, []), |a| cut({ a, b: F32.min(a + Theme.dash_on, x1) }, blocked)))
		{ ticks, dashes: List.map(List.keep_if(runs, |r| r.b > r.a), |r| { x: r.a, y: y - hw, w: r.b - r.a, h: Theme.ref_w }) }
	}

	dash_starts : F32, F32, List(F32) -> List(F32)
	dash_starts = |a, x1, acc| if (a >= x1) acc else dash_starts(a + Theme.dash_on + Theme.dash_off, x1, List.append(acc, a))

	# an interval less every blocked interval it meets
	cut : { a : F32, b : F32 }, List({ a : F32, b : F32 }) -> List({ a : F32, b : F32 })
	cut = |iv, blocked|
		List.fold(
			blocked,
			[iv],
			|pcs, k|
				List.join(
					List.map(
						pcs,
						|p|
							if (k.b <= p.a or k.a >= p.b) [p]
							else List.concat(if (k.a > p.a) [{ a: p.a, b: k.a }] else [], if (k.b < p.b) [{ a: k.b, b: p.b }] else []),
					),
				),
		)

	ref : F32, F32, F32, List({ x0 : F32, x1 : F32 }) -> List(Shape)
	ref = |y, x0, x1, spans| {
		p = ref_parts(y, x0, x1, spans)
		List.concat(
			List.join(List.map(p.dashes, |d| block(d, Color.with_alpha(Theme.ink_faint, Theme.a_dash)))),
			List.join(List.map(p.ticks, |t| block(t, Theme.ink_muted))),
		)
	}

	# the line bars stand on: hair_w of faint ink from x0 to x1, its top at y
	baseline : F32, F32, F32 -> List(Shape)
	baseline = |x0, x1, y| block({ x: x0, y, w: x1 - x0, h: Theme.hair_w }, Color.with_alpha(Theme.ink_faint, Theme.a_base))

	# an axis tick or band edge: the baseline's ink, upright from y0 to y1
	axis_v : F32, F32, F32 -> List(Shape)
	axis_v = |x, y0, y1| block({ x: x - Theme.hair_w / 2.0, y: F32.min(y0, y1), w: Theme.hair_w, h: (y1 - y0).abs() }, Color.with_alpha(Theme.ink_faint, Theme.a_base))

	# a grid rule across a plot at height y, and one upright at x
	grid_h : F32, F32, F32 -> List(Shape)
	grid_h = |x0, x1, y| block({ x: x0, y: y - Theme.hair_w / 2.0, w: x1 - x0, h: Theme.hair_w }, Color.with_alpha(Theme.ink_faint, Theme.a_grid))

	grid_v : F32, F32, F32 -> List(Shape)
	grid_v = |x, y0, y1| block({ x: x - Theme.hair_w / 2.0, y: y0, w: Theme.hair_w, h: y1 - y0 }, Color.with_alpha(Theme.ink_faint, Theme.a_grid))

	# the crosshair on a day in focus: hair_w of ink, upright from y0 to y1
	cursor_v : F32, F32, F32 -> List(Shape)
	cursor_v = |x, y0, y1| block({ x: x - Theme.hair_w / 2.0, y: y0, w: Theme.hair_w, h: y1 - y0 }, Color.with_alpha(Theme.ink, Theme.a_cursor))

	# a marker upright at x from y0 to y1: ref_w wide, dashed dash_on on and
	# dash_off off from the top, in faint ink
	marker_v : F32, F32, F32 -> List(Shape)
	marker_v = |x, y0, y1| List.join(List.map(dash_starts(y0, y1, []), |a| block({ x: x - Theme.ref_w / 2.0, y: a, w: Theme.ref_w, h: F32.min(a + Theme.dash_on, y1) - a }, Theme.ink_faint)))

	# ── lines ────────────────────────────────────────────────────────────
	unit_normal : Pt, Pt -> Pt
	unit_normal = |a, b| {
		dx = b.x - a.x
		dy = b.y - a.y
		len = F32.sqrt(dx * dx + dy * dy)
		if (len <= 0.0) { x: 0.0, y: 0.0 } else { x: 0.0 - dy / len, y: dx / len }
	}

	# the points with every repeat of the point before it dropped
	distinct : List(Pt) -> List(Pt)
	distinct = |pts|
		List.fold(
			pts,
			[],
			|acc, p|
				match List.last(acc) {
					Ok(q) => if ((p.x - q.x).abs() < 0.01 and (p.y - q.y).abs() < 0.01) acc else List.append(acc, p)
					Err(_) => [p]
				},
		)

	# A polyline `w` wide as one band of quads, one per segment, each the
	# band's full width along its whole length. At a gentle turn an inner
	# point is offset along the mean of its two segments' normals,
	# lengthened to keep the width: the mitre, the edge the two quads share,
	# so the join is neither notched nor drawn twice. A mitre is hw over the
	# cosine of half the turn long, so past a turn of 120 degrees it would
	# outgrow twice the half-width, the mitre limit. Past the limit each
	# segment ends square across its own normal at the turn's point, and a
	# round join fanned from the point fills the outside of the turn from
	# one square end to the other: a spike or a one-sample drop keeps its
	# width, its tip reaches hw past the point and no further, and the
	# outside of the turn is drawn once. The inside of such a turn lies in
	# both segments' bands, which overlap there as any two segments that
	# nearly double back on each other do.
	stroke : List(Pt), F32, Color.Rgba -> List(Shape)
	stroke = |pts0, w, color| {
		pts = distinct(pts0)
		n = List.len(pts)
		if n < 2 {
			[]
		} else {
			hw = w / 2.0
			normals = List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), unit_normal)
			zero = { x: 0.0, y: 0.0 }
			joins = List.map_with_index(
				pts,
				|p, i| {
					na = (List.get(normals, if (i == 0) 0 else i - 1)) ?? zero
					nb = if (i + 1 >= n) na else (List.get(normals, i)) ?? zero
					join(p, na, nb, hw)
				},
			)
			# a segment's side at one of its points: the shared mitre, or
			# its own normal where the turn there is past the limit
			side = |j, nrm|
				match j {
					Mitre(o) => o
					Round(_) => { x: nrm.x * hw, y: nrm.y * hw }
				}
			quads = List.map_with_index(
				normals,
				|nrm, i| {
					p = (List.get(pts, i)) ?? zero
					q = (List.get(pts, i + 1)) ?? zero
					oa = side((List.get(joins, i)) ?? Mitre(zero), nrm)
					ob = side((List.get(joins, i + 1)) ?? Mitre(zero), nrm)
					a = { l: { x: p.x + oa.x, y: p.y + oa.y }, r: { x: p.x - oa.x, y: p.y - oa.y } }
					b = { l: { x: q.x + ob.x, y: q.y + ob.y }, r: { x: q.x - ob.x, y: q.y - ob.y } }
					List.concat(tri(a.l, a.r, b.r), tri(a.l, b.r, b.l))
				},
			)
			fans = List.map(
				joins,
				|j|
					match j {
						Mitre(_) => []
						Round(wedge) => wedge
					},
			)
			[Tris({ points: List.join(List.concat(quads, fans)), color })]
		}
	}

	# How a band hw either side of its line turns at p, arriving along the
	# segment whose unit normal is na and leaving along the one whose
	# normal is nb: the mitre's offset while the cosine of half the turn is
	# at least one half, else a round join's triangles. The round join's rim
	# runs on the outside of the turn from the arriving segment's square end
	# to the leaving one's, through the arriving direction, join_steps
	# triangles to a half turn.
	join : Pt, Pt, Pt, F32 -> [Mitre(Pt), Round(List(Pt))]
	join = |p, na, nb, hw| {
		sx = na.x + nb.x
		sy = na.y + nb.y
		len = F32.sqrt(sx * sx + sy * sy)
		mx = if (len < 0.0001) 0.0 else sx / len
		my = if (len < 0.0001) 0.0 else sy / len
		c = mx * nb.x + my * nb.y
		if len >= 0.0001 and c >= 0.5 {
			k = hw / c
			Mitre({ x: mx * k, y: my * k })
		} else {
			# a segment's direction is its normal turned back a quarter
			da = { x: na.y, y: 0.0 - na.x }
			db = { x: nb.y, y: 0.0 - nb.x }
			cross = da.x * db.y - da.y * db.x
			along = da.x * db.x + da.y * db.y
			# the outside of the turn, as a multiple of the normals
			s = if (cross >= 0.0) 0.0 - 1.0 else 1.0
			# past the limit the two directions are more than 120 degrees
			# apart, so `along`, the cosine of the turn, is below minus one
			# half, and the turn is pi less the arctangent of |cross| / |along|
			turn = pi - F64.to_f32_wrap(F64.atan(F32.to_f64(cross.abs() / along.abs())))
			steps = F32.to_u64_wrap(U64.to_f32(join_steps) * turn / pi + 0.999)
			rim = List.map(
				upto(steps + 1),
				|i|
					if i == 0 {
						{ x: p.x + s * na.x * hw, y: p.y + s * na.y * hw }
					} else if i == steps {
						{ x: p.x + s * nb.x * hw, y: p.y + s * nb.y * hw }
					} else {
						a = turn * U64.to_f32(i) / U64.to_f32(steps)
						{ x: p.x + hw * (F32.cos(a) * s * na.x + F32.sin(a) * da.x), y: p.y + hw * (F32.cos(a) * s * na.y + F32.sin(a) * da.y) }
					},
			)
			Round(List.join(List.map2(List.drop_last(rim, 1), List.drop_first(rim, 1), |a, b| tri(p, a, b))))
		}
	}

	# the triangles a round join spends on a half turn, fewer than a cap's:
	# a cap is drawn twice a line, a join wherever a trace doubles back,
	# which a noisy power trace does at many of its points
	join_steps : U64
	join_steps = 4

	# a data line: line_w wide, each end rounded by a half disc past its
	# last point, so a line never stops on a square corner
	line : List(Pt), Color.Rgba -> List(Shape)
	line = |pts0, color| line_of(pts0, Theme.line_w, color)

	# a second signal's line beside a primary one: the same line, beside_w
	# wide
	beside_line : List(Pt), Color.Rgba -> List(Shape)
	beside_line = |pts0, color| line_of(pts0, Theme.beside_w, color)

	line_of : List(Pt), F32, Color.Rgba -> List(Shape)
	line_of = |pts0, w, color| {
		pts = distinct(pts0)
		n = List.len(pts)
		match stroke(pts, w, color) {
			[Tris(t)] => {
				first = cap(List.get(pts, 1) ?? nowhere, List.get(pts, 0) ?? nowhere, w)
				last = cap(List.get(pts, n - 2) ?? nowhere, List.get(pts, n - 1) ?? nowhere, w)
				[Tris({ points: List.join([t.points, first, last]), color })]
			}
			band => band
		}
	}

	# the half disc that rounds the end of a band w wide at `end`, on the
	# side away from `from`, fanned from `end` so it meets the band's square
	# end edge and overlaps none of it
	cap : Pt, Pt, F32 -> List(Pt)
	cap = |from, end, w| {
		hw = w / 2.0
		dx = end.x - from.x
		dy = end.y - from.y
		len = F32.sqrt(dx * dx + dy * dy)
		if len < 0.0001 {
			[]
		} else {
			ux = dx / len
			uy = dy / len
			rim = List.map(
				upto(cap_steps + 1),
				|i| {
					a = pi * U64.to_f32(i) / U64.to_f32(cap_steps)
					{ x: end.x + hw * (F32.sin(a) * ux - F32.cos(a) * uy), y: end.y + hw * (F32.cos(a) * ux + F32.sin(a) * uy) }
				},
			)
			List.join(List.map2(List.drop_last(rim, 1), List.drop_first(rim, 1), |a, b| tri(end, a, b)))
		}
	}

	# the triangles in a round cap
	cap_steps : U64
	cap_steps = 8

	nowhere : Pt
	nowhere = { x: 0.0, y: 0.0 }

	# A polyline cut into runs `on` long with `off` between them, measured
	# along the line from its first point, so a dash turns a corner with
	# the line.
	dash_runs : List(Pt), F32, F32 -> List(List(Pt))
	dash_runs = |pts, on, off| {
		segs = List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), |a, b| { a, b })
		st = List.fold(segs, { runs: [], cur: [], t: 0.0 }, |s, sg| walk(sg.a, sg.b, 0.0, on, off, s))
		if (List.len(st.cur) >= 2) List.append(st.runs, st.cur) else st.runs
	}

	walk : Pt, Pt, F32, F32, F32, { runs : List(List(Pt)), cur : List(Pt), t : F32 } -> { runs : List(List(Pt)), cur : List(Pt), t : F32 }
	walk = |a, b, pos, on, off, s| {
		dx = b.x - a.x
		dy = b.y - a.y
		len = F32.sqrt(dx * dx + dy * dy)
		at = |d| if (len <= 0.0) a else { x: a.x + dx * d / len, y: a.y + dy * d / len }
		if pos >= len - 0.0001 {
			s
		} else if s.t < on {
			step = F32.min(on - s.t, len - pos)
			started = if (List.is_empty(s.cur)) [at(pos)] else s.cur
			cur = List.append(started, at(pos + step))
			t = s.t + step
			if (t >= on - 0.0001) walk(a, b, pos + step, on, off, { runs: List.append(s.runs, cur), cur: [], t }) else walk(a, b, pos + step, on, off, { runs: s.runs, cur, t })
		} else {
			step = F32.min(on + off - s.t, len - pos)
			t = s.t + step
			walk(a, b, pos + step, on, off, { ..s, t: if (t >= on + off - 0.0001) 0.0 else t })
		}
	}

	# segments as polylines: a segment that starts where the one before it
	# ended continues its line, any other starts a new one
	chain : List(Labels.Seg) -> List(List(Pt))
	chain = |segs|
		List.fold(
			segs,
			[],
			|runs, s| {
				a = { x: s.x0, y: s.y0 }
				b = { x: s.x1, y: s.y1 }
				match List.last(runs) {
					Ok(run) =>
						match List.last(run) {
							Ok(e) => if ((e.x - a.x).abs() < 0.01 and (e.y - a.y).abs() < 0.01) List.append(List.drop_last(runs, 1), List.append(run, b)) else List.append(runs, [a, b])
							Err(_) => List.append(runs, [a, b])
						}
					Err(_) => [[a, b]]
				}
			},
		)

	# a projection or a bridge: the line dashed proj_on on, proj_off off
	dashed : List(Pt), Color.Rgba -> List(Shape)
	dashed = |pts, color| List.join(List.map(dash_runs(pts, Theme.proj_on, Theme.proj_off), |r| line(r, color)))

	# the part of a polyline whose x runs left to right between lo and hi,
	# a segment straddling either edge cut where it crosses
	clip_x : List(Pt), F32, F32 -> List(Pt)
	clip_x = |pts, lo, hi| {
		at_x = |a, b, x| { x, y: a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) }
		List.fold(
			List.map2(List.drop_last(pts, 1), List.drop_first(pts, 1), |a, b| { a, b }),
			[],
			|acc, s|
				if s.b.x <= lo or s.a.x >= hi or s.b.x <= s.a.x {
					acc
				} else {
					a = if (s.a.x < lo) at_x(s.a, s.b, lo) else s.a
					b = if (s.b.x > hi) at_x(s.a, s.b, hi) else s.b
					List.append(if (List.last(acc) == Ok(a)) acc else List.append(acc, a), b)
				},
		)
	}

	# the band between a line and a level below it, one quad per segment
	area : List(Pt), F32, Color.Rgba -> List(Shape)
	area = |pts, base, color| {
		quads = List.map2(
			List.drop_last(pts, 1),
			List.drop_first(pts, 1),
			|a, b| List.concat(tri(a, b, { x: b.x, y: base }), tri(a, { x: b.x, y: base }, { x: a.x, y: base })),
		)
		if (List.len(pts) < 2) [] else [Tris({ points: List.join(quads), color })]
	}

	# ── smoothing ────────────────────────────────────────────────────────
	# A series aggregated to weeks or months draws as a MONOTONE cubic
	# (Fritsch-Carlson) through its points; a daily series and raw samples
	# stay straight, since each point is a measurement. A Catmull-Rom curve
	# overshoots its own points, so a smooth line through two values can
	# bulge above the higher one and draw a value the data never held. The
	# tangent at a point is flattened at every local extremum and beside a
	# flat segment, and held to three times the smaller neighbouring slope,
	# which is the condition that keeps each segment between its two ends.
	# Slopes are in y per unit of x, so the points need not be evenly
	# spaced; an end point takes its one segment's slope.
	smooth_tangent : List(Pt), U64 -> F32
	smooth_tangent = |pts, i| {
		at = |k| (List.get(pts, k)) ?? nowhere
		n = List.len(pts)
		slope = |a, b| if ((b.x - a.x).abs() < 0.0001) 0.0 else (b.y - a.y) / (b.x - a.x)
		d_prev = if (i == 0) 0.0 else slope(at(i - 1), at(i))
		d_next = if (i + 1 >= n) 0.0 else slope(at(i), at(i + 1))
		if i == 0 {
			d_next
		} else if i + 1 >= n {
			d_prev
		} else if d_prev == 0.0 or d_next == 0.0 or d_prev * d_next < 0.0 {
			0.0
		} else {
			m = (d_prev + d_next) / 2.0
			lim = 3.0 * F32.min(d_prev.abs(), d_next.abs())
			if (m.abs() > lim) (if (m < 0.0) (0.0 - lim) else lim) else m
		}
	}

	# the points of a monotone cubic through pts, each segment drawn as
	# smooth_steps straight steps of its Hermite curve; two points or fewer
	# are the points themselves
	smooth : List(Pt) -> List(Pt)
	smooth = |pts|
		if List.len(pts) < 3 {
			pts
		} else {
			steps = Theme.smooth_steps
			tangents = List.map_with_index(pts, |_p, i| smooth_tangent(pts, i))
			segs = List.map_with_index(
				List.drop_last(pts, 1),
				|a, i| {
					b = (List.get(pts, i + 1)) ?? a
					ma = (List.get(tangents, i)) ?? 0.0
					mb = (List.get(tangents, i + 1)) ?? 0.0
					h = b.x - a.x
					List.map(
						upto(steps),
						|k| {
							t = U64.to_f32(k) / U64.to_f32(steps)
							t2 = t * t
							t3 = t2 * t
							y = (2.0 * t3 - 3.0 * t2 + 1.0) * a.y + (t3 - 2.0 * t2 + t) * h * ma + (0.0 - 2.0 * t3 + 3.0 * t2) * b.y + (t3 - t2) * h * mb
							{ x: a.x + h * t, y }
						},
					)
				},
			)
			List.append(List.join(segs), (List.last(pts)) ?? nowhere)
		}

	# a direction glyph ten wide from x, centred on the height cy: a chevron
	# up, a chevron down, each seven tall, or a level stroke
	trend : F32, F32, [Up, Down, Flat], Color.Rgba -> List(Shape)
	trend = |x, cy, dir, color|
		line(
			match dir {
				Up => [{ x, y: cy + 3.5 }, { x: x + 5.0, y: cy - 3.5 }, { x: x + 10.0, y: cy + 3.5 }]
				Down => [{ x, y: cy - 3.5 }, { x: x + 5.0, y: cy + 3.5 }, { x: x + 10.0, y: cy - 3.5 }]
				Flat => [{ x, y: cy }, { x: x + 10.0, y: cy }]
			},
			color,
		)

	# ── dots ─────────────────────────────────────────────────────────────
	disc : Pt, F32, Color.Rgba -> List(Shape)
	disc = |c, r, color| {
		n = disc_sides(r)
		ring = List.map(
			upto(n),
			|i| {
				a = 2.0 * pi * U64.to_f32(i) / U64.to_f32(n)
				{ x: c.x + r * F32.cos(a), y: c.y + r * F32.sin(a) }
			},
		)
		if (r <= 0.0) [] else [Tris({ points: fan(ring), color })]
	}

	# a circle's outline `w` wide, centred on the radius `r`: the band
	# between two discs' polygons, as triangles
	circle_band : Pt, F32, F32, Color.Rgba -> List(Shape)
	circle_band = |c, r, w, color| {
		n = disc_sides(r + w / 2.0)
		at = |rad, i| {
			a = 2.0 * pi * U64.to_f32(i % n) / U64.to_f32(n)
			{ x: c.x + rad * F32.cos(a), y: c.y + rad * F32.sin(a) }
		}
		outer = r + w / 2.0
		inner = F32.max(0.0, r - w / 2.0)
		pts = List.join(List.map(upto(n), |i| List.concat(tri(at(outer, i), at(outer, i + 1), at(inner, i + 1)), tri(at(outer, i), at(inner, i + 1), at(inner, i)))))
		if (r <= 0.0 or w <= 0.0) [] else [Tris({ points: pts, color })]
	}

	# a colour, and shapes, at a share `a` of their opacity, as a panel
	# fades away
	faded : Color.Rgba, F32 -> Color.Rgba
	faded = |col, a| if (a >= 1.0) col else Color.with_alpha(col, opacity(U8.to_f32(col.a) * a))

	fade : List(Shape), F32 -> List(Shape)
	fade = |shapes, a|
		if a >= 1.0 {
			shapes
		} else {
			List.map(
				shapes,
				|s|
					match s {
						Tris(t) => Tris({ ..t, color: faded(t.color, a) })
					},
			)
		}

	# the sides of a disc's polygon: four a pixel of radius, from 12 to 48
	disc_sides : F32 -> U64
	disc_sides = |r| U64.max(12, U64.min(48, (F32.round_to_u64_try(r * 4.0)) ?? 12))

	# a data point, the two emphasis sizes, and the small dot ending a
	# sparkline, which sits on its line rather than over it
	dot_r : [Data, Mid, Big, End] -> F32
	dot_r = |size|
		match size {
			Data => Theme.dot_r
			Mid => Theme.dot_mid_r
			Big => Theme.dot_big_r
			End => Theme.dot_end_r
		}

	dot : Pt, [Data, Mid, Big, End], Color.Rgba -> List(Shape)
	dot = |c, size, color| disc(c, dot_r(size), color)

	# a data point with no measured value under it: a ring on the panel
	hollow : Pt, Color.Rgba -> List(Shape)
	hollow = |c, color| List.concat(disc(c, Theme.dot_r, color), disc(c, Theme.dot_r - Theme.line_w, Theme.panel))

	# a halo of any size, for a mark that pulses
	halo : Pt, F32, Color.Rgba -> List(Shape)
	halo = disc

	# a colour faded in `t` of the way to an opacity token, for a mark or a
	# name that rises into view
	fade_in : Color.Rgba, U8, F32 -> Color.Rgba
	fade_in = |color, peak, t| Color.with_alpha(color, opacity(U8.to_f32(peak) * F32.max(0.0, F32.min(t, 1.0))))

	# an opacity out of 255 from a number of them, held to 0..255
	opacity : F32 -> U8
	opacity = |a| U64.to_u8_wrap((F32.round_to_u64_try(F32.max(0.0, F32.min(a, 255.0)))) ?? 0)

	# A milestone's dot and its one-shot pulse, `ring` of the way from
	# starting to settled: the halo grows pulse_reach past the dot and fades
	# from a_pulse to nothing as ring runs from 0 to 1.
	pulse : Pt, F32, Color.Rgba -> List(Shape)
	pulse = |c, ring, color| {
		t = F32.max(0.0, F32.min(ring, 1.0))
		List.concat(disc(c, Theme.dot_mid_r + Theme.pulse_reach * t, Color.with_alpha(color, opacity(Theme.a_pulse * (1.0 - t)))), dot(c, Mid, color))
	}

	# a peak's breathing halo, `phase` of the way from its smallest and
	# faintest (0) to its largest and brightest (1)
	breathe : Pt, F32, Color.Rgba -> List(Shape)
	breathe = |c, phase, color| {
		t = F32.max(0.0, F32.min(phase, 1.0))
		disc(c, Theme.breathe_r + Theme.breathe_grow * t, Color.with_alpha(color, opacity(Theme.a_breathe_lo + (Theme.a_breathe_hi - Theme.a_breathe_lo) * t)))
	}

	# ── chips and swatches ───────────────────────────────────────────────
	# A value chip around a text `tw` wide at `size`: chip_px either side,
	# chip_py over and under, centred on cx, its edge at `edge`: Above puts
	# the chip's bottom there, Below its top.
	chip_box : F32, F32, F32, F32, [Above, Below] -> Rect
	chip_box = |cx, tw, size, edge, side| {
		w = tw + 2.0 * Theme.chip_px
		h = size + 2.0 * Theme.chip_py
		{ x: cx - w / 2.0, y: if (side == Above) (edge - h) else edge, w, h }
	}

	chip : Rect, Color.Rgba, Bool -> List(Shape)
	chip = |b, color, hot| round(b, Theme.chip_r, Color.with_alpha(color, if (hot) Theme.a_chip_hot else Theme.a_chip))

	# ── keys ─────────────────────────────────────────────────────────────
	# A key mark names a colour beside its label: a square for a bar, a
	# stack part, a cell, a pill or a step of a ramp, a line for a line, a
	# dot for dots. Every key mark is centred on its label's line, the line
	# `size` tall whose top is at y, and its label starts key_gap past the
	# mark's right edge (label_x). A square is swatch wide and tall, rounded
	# swatch_r at every corner and filled flat, whatever it names, so a key
	# reads alike on every view; a ramp's squares stand stack_gap apart, as
	# a stack's parts do. Only Theme and Marks name a key's sizes, radius
	# and gap, so a view draws every key through these.
	swatch_box : F32, F32, F32 -> Rect
	swatch_box = |x, y, size| { x, y: y + (size - Theme.swatch) / 2.0, w: Theme.swatch, h: Theme.swatch }

	# a ramp's n squares from x, low to high, on the line from y
	swatch_run : F32, F32, F32, U64 -> List(Rect)
	swatch_run = |x, y, size, n| List.map(upto(n), |i| swatch_box(x + U64.to_f32(i) * (Theme.swatch + Theme.stack_gap), y, size))

	# the box a ramp's squares cover together
	run_box : List(Rect) -> Rect
	run_box = |bs|
		match (List.first(bs), List.last(bs)) {
			(Ok(a), Ok(z)) => { x: a.x, y: a.y, w: z.x + z.w - a.x, h: a.h }
			_ => { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
		}

	# a key's line, centred on the line from y as a square is
	swatch_line_box : F32, F32, F32 -> Rect
	swatch_line_box = |x, y, size| { x, y: y + (size - Theme.key_line_h) / 2.0, w: Theme.key_line_w, h: Theme.key_line_h }

	# where a key mark's label starts
	label_x : Rect -> F32
	label_x = |b| key_after(b.x + b.w)

	# where a ramp's squares start after the word at its low end, which
	# ends at x
	key_after : F32 -> F32
	key_after = |x| x + Theme.key_gap

	# the room a square or a line and its gap take before the label, for a
	# row measured before it is placed
	swatch_room : F32
	swatch_room = Theme.swatch + Theme.key_gap

	line_room : F32
	line_room = Theme.key_line_w + Theme.key_gap

	# the gap between a key's group word and the first mark of its group,
	# a mark's own gap to its name
	word_gap : F32
	word_gap = Theme.key_gap

	# ── a chart's key row ──────────────────────────────────────────────────
	# Every chart's key is one row of items: each its mark (a line for a
	# line, a square for a bar, a cell or a pill) and its name key_gap past
	# the mark, in the prose face at key_size, muted, key_item_gap after the
	# name before the next item. A number in a name stays in the name's face.
	# `width` is the name's width at key_size in the prose face.
	key_size : F32
	key_size = 13

	key_item_gap : F32
	key_item_gap = 18

	KeyItem : { mark : Rect, text_x : F32, name : Str, y : F32 }

	key_row : (Str -> F32), F32, F32, List({ name : Str, line : Bool }) -> List(KeyItem)
	key_row = |width, x, y, items| key_row_in(width, x, y, 1.0e9, items)

	# the same row held left of `right`: an item that would pass it starts
	# the next line, key_pitch down, at x
	key_row_in : (Str -> F32), F32, F32, F32, List({ name : Str, line : Bool }) -> List(KeyItem)
	key_row_in = |width, x, y, right, items|
		(
			List.fold(
				items,
				{ at: x, y, out: [] },
				|acc, it| {
					lead = if (it.line) line_room else swatch_room
					next = acc.at > x and acc.at + lead + width(it.name) > right
					at = if (next) x else acc.at
					ky = if (next) acc.y + key_pitch else acc.y
					mark = if (it.line) swatch_line_box(at, ky, key_size) else swatch_box(at, ky, key_size)
					tx = label_x(mark)
					{ at: tx + width(it.name) + key_item_gap, y: ky, out: List.append(acc.out, { mark, text_x: tx, name: it.name, y: ky }) }
				},
			)
		).out

	# a key row's line pitch
	key_pitch : F32
	key_pitch = key_size + 6.0

	# the width a key row takes
	key_row_w : (Str -> F32), List({ name : Str, line : Bool }) -> F32
	key_row_w = |width, items|
		match List.last(key_row(width, 0.0, 0.0, items)) {
			Ok(k) => k.text_x + width(k.name)
			Err(_) => 0.0
		}

	# a key's square at the box swatch_box gave
	swatch_bar : Rect, Color.Rgba -> List(Shape)
	swatch_bar = |b, color| round({ x: b.x, y: b.y, w: Theme.swatch, h: Theme.swatch }, Theme.swatch_r, color)

	# a key's square whose lower half wears a second colour, as a stack does
	swatch_split : Rect, Color.Rgba, Color.Rgba -> List(Shape)
	swatch_split = |b, top, base| {
		r = Theme.swatch_r
		half = Theme.swatch / 2.0
		List.concat(
			shaped({ x: b.x, y: b.y, w: Theme.swatch, h: half }, { tl: r, tr: r, br: 0.0, bl: 0.0 }, top),
			shaped({ x: b.x, y: b.y + half, w: Theme.swatch, h: half }, { tl: 0.0, tr: 0.0, br: r, bl: r }, base),
		)
	}

	# a key's line at the box swatch_line_box gave, its top-left at (x, y)
	swatch_line : F32, F32, Color.Rgba -> List(Shape)
	swatch_line = |x, y, color| round({ x, y, w: Theme.key_line_w, h: Theme.key_line_h }, Theme.key_line_h / 2.0, color)

	# a key's line for a line drawn beside another (beside_line): as long
	# as a line's key and as thick as the line it names, centred on the
	# same row
	swatch_beside : F32, F32, Color.Rgba -> List(Shape)
	swatch_beside = |x, y, color| block({ x, y: y + (Theme.key_line_h - Theme.beside_w) / 2.0, w: Theme.key_line_w, h: Theme.beside_w }, color)

	# a key's dot, centred on c
	swatch_dot : Pt, Color.Rgba -> List(Shape)
	swatch_dot = |c, color| disc(c, Theme.key_dot_r, color)

	# ── the source guard ─────────────────────────────────────────────────
	# A module that draws through Marks reaches colour, opacity and shape
	# only through Theme and Marks. Outside comment lines:
	# - every `Color.` it names is the Rgba type or with_alpha, and every
	#   with_alpha's opacity is written in place as a Theme token, or as an
	#   if whose every branch is one: no number, and no other name that
	#   could stand for one;
	# - every `Draw.` it names is the Frame type, and it names no frame
	#   method that draws a shape or a texture, called or not, so no such
	#   method can be held under another name (Marks.icon! draws a texture);
	# - it calls none of Marks' colour arithmetic, builds no Marks shape by
	#   hand and sets no corner of its own: every Marks.round it calls is
	#   given its radius in place as a Theme token, and it calls none of the
	#   outline builders under the named shapes, so every rounded box wears
	#   one of Theme's named corners;
	# - it names none of a key's sizes, its radius or its gap (keys), so
	#   every legend square, line and dot is placed and drawn by Marks;
	# - every effect it calls on a window module (`Module.name!`) is Marks',
	#   Scene's, which draws text, or one of a module that also draws
	#   through Marks;
	# - it imports nothing under another name and exposes nothing from an
	#   import, so every colour, draw and Marks name is written in full.
	# The findings name the module and the breach.
	shape_methods : List(Str)
	shape_methods = [
		"rectangle!",
		"rectangle_gradient",
		"circle!",
		"circle_gradient!",
		"circle_sector!",
		"ring!",
		"ellipse!",
		"line!",
		"line_strip!",
		"triangle!",
		"triangles!",
		"triangle_fan!",
		"triangle_strip!",
		"convex_polygon!",
		"texture!",
	]

	internals : List(Str)
	internals = ["Marks.mix(", "Marks.blend(", "Tris(", "Marks.shaped(", "Marks.graded(", "Marks.outline("]

	# the Theme names of a key's sizes, its radius and its gap
	keys : List(Str)
	keys = ["Theme.swatch", "Theme.key_"]

	# the source with every comment line dropped
	code_of : Str -> Str
	code_of = |src| Str.join_with(List.keep_if(Str.split_on(src, "\n"), |l| !(Str.starts_with(Str.trim(l), "#"))), "\n")

	# `window` names every module of the window, `marked` those that draw
	# through Marks
	findings : Str, Str, List(Str), List(Str) -> List(Str)
	findings = |name, src, window, marked| {
		code = code_of(src)
		shapes = List.keep_oks(shape_methods, |m| if (Str.contains(code, m)) Ok("${name} names a frame method that draws a shape: ${m}") else Err(Clean))
		hidden = List.keep_oks(internals, |m| if (Str.contains(code, m)) Ok("${name} reaches inside Marks: ${m}") else Err(Clean))
		draws = List.keep_oks(List.drop_first(Str.split_on(code, "Draw."), 1), |rest| if (Str.starts_with(rest, "Frame")) Err(Clean) else Ok("${name} uses Draw.${head(rest)}"))
		colours = List.keep_oks(
			List.drop_first(Str.split_on(code, "Color."), 1),
			|rest|
				if Str.starts_with(rest, "Rgba") {
					Err(Clean)
				} else if Str.starts_with(rest, "with_alpha(") {
					match second_arg(Str.drop_prefix(rest, "with_alpha(")) {
						Ok(a) => if (token_expr(a)) Err(Clean) else Ok("${name} writes an opacity that is not a Theme token: ${a}")
						Err(_) => Ok("${name} calls with_alpha without an opacity")
					}
				} else {
					Ok("${name} writes a colour of its own: Color.${head(rest)}")
				},
		)
		corners = List.keep_oks(
			List.drop_first(Str.split_on(code, "Marks.round("), 1),
			|rest|
				match arg_at(rest, 1) {
					Ok(r) => if (token_expr(r)) Err(Clean) else Ok("${name} rounds a box by a radius that is not a Theme token: ${r}")
					Err(_) => Ok("${name} calls Marks.round without a radius")
				},
		)
		keyed = List.keep_oks(keys, |k| if (Str.contains(code, k)) Ok("${name} names a key's measure: ${k}") else Err(Clean))
		effects = List.keep_oks(
			effect_calls(code),
			|m| if (List.contains(window, m) and !(List.contains(marked, m)) and m != "Marks" and m != "Scene") Ok("${name} calls an effect of ${m}, which does not draw through Marks") else Err(Clean),
		)
		renamed = List.keep_oks(Str.split_on(code, "\n"), |l| if (Str.starts_with(Str.trim(l), "import ") and (Str.contains(l, " as ") or Str.contains(l, "exposing"))) Ok("${name} imports under another name: ${Str.trim(l)}") else Err(Clean))
		List.join([shapes, hidden, draws, colours, corners, keyed, effects, renamed])
	}

	head : Str -> Str
	head = |s| Str.from_utf8_lossy(List.take_first(Str.to_utf8(s), 16))

	ident_char : U8 -> Bool
	ident_char = |c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_'

	# the modules whose effects the code calls: every `Module.name!`
	effect_calls : Str -> List(Str)
	effect_calls = |code|
		List.fold(
			Str.to_utf8(code),
			{ word: [], out: [] },
			|st, c|
				if ident_char(c) or c == '.' {
					{ ..st, word: List.append(st.word, c) }
				} else if c == '!' {
					parts = Str.split_on(Str.from_utf8_lossy(st.word), ".")
					n = List.len(parts)
					fname = (List.last(parts)) ?? ""
					modname = (List.get(parts, if (n >= 2) n - 2 else 0)) ?? ""
					upper = match Str.to_utf8(modname) {
						[m, ..] => m >= 'A' and m <= 'Z'
						[] => Bool.False
					}
					{ word: [], out: if (n >= 2 and fname != "" and upper) List.append(st.out, modname) else st.out }
				} else {
					{ ..st, word: [] }
				},
		).out

	# the text of a call's second argument, the call's text starting just
	# inside its parenthesis; an argument is read from the call's first
	# 400 bytes
	second_arg : Str -> Try(Str, [Missing])
	second_arg = |args| {
		bytes = List.take_first(Str.to_utf8(args), 400)
		match top_index(bytes, [',']) {
			Ok(i) => {
				rest = List.drop_first(bytes, i + 1)
				match top_index(rest, [')']) {
					Ok(j) => Ok(Str.trim(Str.from_utf8_lossy(List.take_first(rest, j))))
					Err(_) => Err(Missing)
				}
			}
			Err(_) => Err(Missing)
		}
	}

	# the text of a call's argument i, counted from 0, read as second_arg
	# reads
	arg_at : Str, U64 -> Try(Str, [Missing])
	arg_at = |args, i| {
		bytes = List.take_first(Str.to_utf8(args), 400)
		match top_index(bytes, [')']) {
			Ok(end) =>
				match List.get(split_top(List.take_first(bytes, end)), i) {
					Ok(a) => Ok(Str.trim(Str.from_utf8_lossy(a)))
					Err(_) => Err(Missing)
				}
			Err(_) => Err(Missing)
		}
	}

	# a call's arguments, split at every comma outside a bracket
	split_top : List(U8) -> List(List(U8))
	split_top = |bytes|
		match top_index(bytes, [',']) {
			Ok(c) => List.prepend(split_top(List.drop_first(bytes, c + 1)), List.take_first(bytes, c))
			Err(_) => [bytes]
		}

	# whether `pat` starts at index i
	at_index : List(U8), U64, List(U8) -> Bool
	at_index = |bytes, i, pat| List.all(List.map_with_index(pat, |p, k| { p, k }), |e| List.get(bytes, i + e.k) == Ok(e.p))

	# the index of the first place `pat` starts outside every bracket
	top_index : List(U8), List(U8) -> Try(U64, [Absent])
	top_index = |bytes, pat|
		(
			List.fold(
				bytes,
				{ depth: 0.I64, i: 0.U64, at: Err(Absent) },
				|s, c|
					if (s.at != Err(Absent)) s
					else if (s.depth == 0 and at_index(bytes, s.i, pat)) { ..s, at: Ok(s.i) }
					else if (c == '(' or c == '[' or c == '{') { ..s, depth: s.depth + 1, i: s.i + 1 }
					else if (c == ')' or c == ']' or c == '}') { ..s, depth: s.depth - 1, i: s.i + 1 }
					else { ..s, i: s.i + 1 },
			)
		).at

	# an opacity written as a Theme token, or as an if whose every branch
	# is an opacity written so, with any parentheses around either
	token_expr : Str -> Bool
	token_expr = |s0| {
		s = unwrap(Str.trim(s0))
		if Str.starts_with(s, "if ") or Str.starts_with(s, "if(") {
			after = Str.to_utf8(Str.trim(Str.drop_prefix(s, "if")))
			match after {
				['(', ..] =>
					match top_index(List.drop_first(after, 1), [')']) {
						Ok(c) => {
							branches = List.drop_first(after, c + 2)
							match top_index(branches, Str.to_utf8(" else ")) {
								Ok(e) => token_expr(Str.from_utf8_lossy(List.take_first(branches, e))) and token_expr(Str.from_utf8_lossy(List.drop_first(branches, e + 6)))
								Err(_) => Bool.False
							}
						}
						Err(_) => Bool.False
					}
				_ => Bool.False
			}
		} else {
			name = Str.to_utf8(Str.drop_prefix(s, "Theme."))
			Str.starts_with(s, "Theme.") and !(List.is_empty(name)) and List.all(name, |c| (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_')
		}
	}

	# the text without the parentheses that wrap all of it
	unwrap : Str -> Str
	unwrap = |s| {
		bytes = Str.to_utf8(s)
		match bytes {
			['(', ..] =>
				match top_index(List.drop_first(bytes, 1), [')']) {
					Ok(c) => if (c + 2 == List.len(bytes)) unwrap(Str.trim(Str.from_utf8_lossy(List.drop_last(List.drop_first(bytes, 1), 1)))) else s
					Err(_) => s
				}
			_ => s
		}
	}
}

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.01

same : Labels.Rect, Labels.Rect -> Bool
same = |a, b| near(a.x, b.x) and near(a.y, b.y) and near(a.w, b.w) and near(a.h, b.h)

holds : List(Labels.Pt), Labels.Pt -> Bool
holds = |pts, p| List.any(pts, |q| near(q.x, p.x) and near(q.y, p.y))

# A bar is one outline cut into bands: every edge two bands share is at
# exactly one height, the first band starts at the bar's top and the last
# ends at its bottom, and the bands' area is the outline's, so nothing
# between the body and the rounded end overlaps or leaves a gap. The
# value end is rounded and the baseline square, and the colour runs from
# full at the value end to mixed with the panel at the baseline. Held for
# both directions, at whole and fractional positions and heights, and for
# a bar shorter than its radius.
expect {
	c = Theme.ctl_c
	low = Marks.mix(c, Theme.panel, Theme.base_mix)
	tiles = |b, dir| {
		bands = Marks.bar(b, c, dir)
		spans = List.map(
			bands,
			|s|
				match s {
					Tris(t) => { lo: List.fold(t.points, 1000000.0, |a, p| F32.min(a, p.y)), hi: List.fold(t.points, -1000000.0, |a, p| F32.max(a, p.y)), color: t.color }
				},
		)
		r = F32.min(Theme.bar_r, F32.min(b.w / 2.0, b.h))
		corners = if (dir == Up) { tl: r, tr: r, br: 0.0, bl: 0.0 } else { tl: 0.0, tr: 0.0, br: r, bl: r }
		shape = Marks.outline(b, corners)
		area = List.fold(bands, 0.0, |a, s| a + Marks.area_of(s))
		first = (List.first(spans)) ?? { lo: 0.0, hi: 0.0, color: c }
		last = (List.last(spans)) ?? { lo: 0.0, hi: 0.0, color: c }
		value_end = if (dir == Up) first else last
		base_end = if (dir == Up) last else first
		List.len(bands) == Marks.band_count(b.h)
			and List.all(List.map2(List.drop_last(spans, 1), List.drop_first(spans, 1), |a, n| a.hi == n.lo), |x| x)
			and near(first.lo, b.y) and near(last.hi, b.y + b.h)
			and (area - Marks.poly_area(shape)).abs() < 0.0001 * Marks.poly_area(shape)
			and List.all(bands, Marks.wound)
			and value_end.color == Marks.blend(c, low, 0.5 / U64.to_f32(List.len(bands))) and base_end.color == Marks.blend(c, low, 1.0 - 0.5 / U64.to_f32(List.len(bands)))
			and (if (dir == Up) holds(shape, { x: b.x, y: b.y + r }) and holds(shape, { x: b.x + r, y: b.y }) and holds(shape, { x: b.x, y: b.y + b.h }) else holds(shape, { x: b.x, y: b.y + b.h - r }) and holds(shape, { x: b.x + r, y: b.y + b.h }) and holds(shape, { x: b.x, y: b.y }))
	}
	boxes = [{ x: 10.0, y: 20.0, w: 20.0, h: 50.0 }, { x: 10.25, y: 20.3, w: 20.5, h: 47.37 }, { x: 3.5, y: 101.7, w: 31.3, h: 13.9 }, { x: 0.0, y: 0.0, w: 20.0, h: 2.6 }]
	List.all(boxes, |b| tiles(b, Up) and tiles(b, Down))
}

# A bar's bands are sliced across, never fanned: every triangle has an
# edge straight across the bar and spans at least slice_gap along it, so
# none is a long thin sliver from one corner to the far side, whose
# winding a rasterizer can read the other way and cull, showing the
# panel through a short bar as a dotted seam. Held for both directions,
# at whole and fractional positions, for tall bars and bars only a few
# pixels long.
expect {
	boxes = [{ x: 10.0, y: 20.0, w: 20.0, h: 50.0 }, { x: 10.25, y: 20.3, w: 20.5, h: 47.37 }, { x: 237.3, y: 466.2, w: 44.0, h: 16.7 }, { x: 237.3, y: 466.2, w: 44.0, h: 3.4 }, { x: 0.0, y: 0.0, w: 20.0, h: 2.6 }]
	sliced = |s|
		match s {
			Tris(t) => List.all(
				List.chunks_of(t.points, 3),
				|c| match c {
					[a, b, d] => {
						lo = F32.min(a.y, F32.min(b.y, d.y))
						hi = F32.max(a.y, F32.max(b.y, d.y))
						(a.y == b.y or b.y == d.y or a.y == d.y) and hi - lo >= Marks.slice_gap
					}
					_ => Bool.False
				},
			)
		}
	List.all(boxes, |b| List.all(Marks.bar(b, Theme.ctl_c, Up), sliced) and List.all(Marks.bar(b, Theme.ctl_c, Down), sliced))
}

# a bar shorter than its radius is rounded to its height, its bands
# covering it, and an empty box draws nothing
expect {
	short = Marks.bar({ x: 0.0, y: 0.0, w: 20.0, h: 2.0 }, Theme.ctl_c, Up)
	all_pts = List.join(
		List.map(
			short,
			|s| match s {
				Tris(t) => t.points
			},
		),
	)
	List.len(short) == Theme.bar_bands and same(Marks.bounds(Tris({ points: all_pts, color: Theme.ink })), { x: 0.0, y: 0.0, w: 20.0, h: 2.0 }) and Marks.bar({ x: 0.0, y: 0.0, w: 0.0, h: 9.0 }, Theme.ctl_c, Up) == []
}

# mixing keeps the first colour's opacity and rounds each channel
expect Marks.mix(Color.rgba(255, 255, 255, 120), Color.rgba(0, 0, 0, 255), 25) == Color.rgba(191, 191, 191, 120)

# a box's corners round by their own radii: a top-left of 4 reaches 4 in
# from both edges, a square corner is the corner itself
expect {
	pts = Marks.outline({ x: 0.0, y: 0.0, w: 10.0, h: 10.0 }, { tl: 4.0, tr: 4.0, br: 2.0, bl: 0.0 })
	holds(pts, { x: 0.0, y: 4.0 }) and holds(pts, { x: 4.0, y: 0.0 }) and holds(pts, { x: 6.0, y: 0.0 }) and holds(pts, { x: 10.0, y: 4.0 })
		and holds(pts, { x: 10.0, y: 8.0 }) and holds(pts, { x: 8.0, y: 10.0 }) and holds(pts, { x: 0.0, y: 10.0 })
}

# a stack's parts sit base first with stack_gap between them, the last
# reaching the full height, each part rounded by seg_r and the last's far
# end by bar_r; a part too short to keep a pixel after the gap keeps its
# whole length with no gap, a part under a pixel and a trailing empty part
# draw nothing
expect {
	b = { x: 0.0, y: 0.0, w: 10.0, h: 60.0 }
	parts = [{ len: 30.0, color: Theme.ctl_c }, { len: 20.0, color: Theme.tsb_c }, { len: 10.0, color: Theme.alarm_c }, { len: 0.0, color: Theme.gold_c }]
	ps = Marks.stack_parts(b, parts, Up)
	top = (List.last(ps)) ?? { box: b, corners: Marks.square, color: Theme.ink }
	pts = Marks.outline(top.box, top.corners)
	List.map(ps, |p| p.box) == [{ x: 0.0, y: 32.0, w: 10.0, h: 28.0 }, { x: 0.0, y: 12.0, w: 10.0, h: 18.0 }, { x: 0.0, y: 0.0, w: 10.0, h: 10.0 }]
		and holds(pts, { x: 0.0, y: 4.0 }) and holds(pts, { x: 4.0, y: 0.0 }) and holds(pts, { x: 0.0, y: 8.0 }) and holds(pts, { x: 2.0, y: 10.0 })
		and List.map(Marks.pieces([{ len: 2.5, color: Theme.ink }, { len: 5.0, color: Theme.ink }]), |p| { start: p.start, len: p.len }) == [{ start: 0.0, len: 2.5 }, { start: 2.5, len: 5.0 }]
		and List.map(Marks.pieces([{ len: 1.2, color: Theme.ink }, { len: 0.4, color: Theme.ink }, { len: 5.0, color: Theme.ink }]), |p| p.len) == [1.2, 5.0]
		and Marks.pieces([]) == []
		and List.all(Marks.stack(b, parts, Up), Marks.wound)
}

# a stack to the right runs from the box's left edge, its far end on the right
expect {
	ps = Marks.stack_parts({ x: 100.0, y: 10.0, w: 50.0, h: 8.0 }, [{ len: 20.0, color: Theme.ctl_c }, { len: 30.0, color: Theme.tsb_c }], Right)
	List.map(ps, |p| p.box) == [{ x: 100.0, y: 10.0, w: 18.0, h: 8.0 }, { x: 120.0, y: 10.0, w: 30.0, h: 8.0 }]
}

# Every stack part wears the bar's gradient: cut into bar_bands bands
# whose area is its outline's, full colour at its far end and faded
# base_mix percent toward the panel at its near end, for a stack up and
# a stack to the right alike
expect {
	area = |shapes| List.fold(shapes, 0.0, |a, s| a + Marks.area_of(s))
	colour = |s|
		match s {
			Tris(t) => t.color
		}
	low = Marks.mix(Theme.tsb_c, Theme.panel, Theme.base_mix)
	part = |b, dir| {
		ps = Marks.stack_parts(b, [{ len: 30.0, color: Theme.tsb_c }], dir)
		p = (List.first(ps)) ?? { box: b, corners: Marks.square, color: Theme.ink }
		bands = Marks.graded(p.box, p.corners, p.color, if (dir == Up) Up else Right)
		far = if (dir == Up) List.first(bands) else List.last(bands)
		base = if (dir == Up) List.last(bands) else List.first(bands)
		half = 0.5 / U64.to_f32(Theme.bar_bands)
		List.len(bands) == Theme.bar_bands
			and (area(bands) - Marks.poly_area(Marks.outline(p.box, p.corners))).abs() < 0.001 * Marks.poly_area(Marks.outline(p.box, p.corners))
			and List.all(bands, Marks.wound)
			and far.map_ok(colour) == Ok(Marks.blend(Theme.tsb_c, low, half)) and base.map_ok(colour) == Ok(Marks.blend(Theme.tsb_c, low, 1.0 - half))
			and List.len(Marks.stack(b, [{ len: 30.0, color: Theme.tsb_c }], dir)) == Theme.bar_bands
	}
	part({ x: 0.0, y: 0.0, w: 10.0, h: 30.0 }, Up) and part({ x: 0.0, y: 0.0, w: 30.0, h: 8.0 }, Right)
}

# A band edge never falls a sliver short of a height the outline's points
# stand at: every height a band's triangles reach is one of those points'
# or at least band_clear from all of them. The two parts are a zones bar's
# top and middle on a 600-unit window, whose even band edges land within
# a tenth of a unit of where their corners end.
expect {
	clear = |b, c| {
		heights = List.map(Marks.outline(b, c), |p| p.y)
		reached = List.join(
			List.map(
				Marks.graded(b, c, Theme.tsb_c, Up),
				|s|
					match s {
						Tris(t) => List.map(t.points, |p| p.y)
					},
			),
		)
		List.len(Marks.graded(b, c, Theme.tsb_c, Up)) == Theme.bar_bands
			and List.all(reached, |y| List.contains(heights, y) or List.all(heights, |v| (y - v).abs() >= Marks.band_clear))
	}
	clear({ x: 0.0, y: 168.0, w: 42.0, h: 47.4 }, { tl: Theme.bar_r, tr: Theme.bar_r, br: Theme.seg_r, bl: Theme.seg_r })
		and clear({ x: 0.0, y: 217.4, w: 42.0, h: 23.3 }, Marks.all(Theme.seg_r))
}

# a reference line ticks each bar it meets on both sides, ref_over long,
# never across the bar's body, and dashes the rest from its left end, a
# dash meeting a tick cut there
expect {
	p = Marks.ref_parts(100.0, 0.0, 40.0, [{ x0: 13.0, x1: 20.0 }])
	p.ticks == [{ x: 9.0, y: 99.0, w: 4.0, h: 2.0 }, { x: 20.0, y: 99.0, w: 4.0, h: 2.0 }]
		and p.dashes == [{ x: 0.0, y: 99.0, w: 4.0, h: 2.0 }, { x: 8.0, y: 99.0, w: 1.0, h: 2.0 }, { x: 24.0, y: 99.0, w: 4.0, h: 2.0 }, { x: 32.0, y: 99.0, w: 4.0, h: 2.0 }]
}

# with no bar under it a reference line is dashes alone, the last cut at
# its right end
expect (Marks.ref_parts(10.0, 0.0, 10.0, [])).dashes == [{ x: 0.0, y: 9.0, w: 4.0, h: 2.0 }, { x: 8.0, y: 9.0, w: 2.0, h: 2.0 }]

# a dashed line runs proj_on on and proj_off off along its length, a dash
# turning a corner with it
expect {
	straight = Marks.dash_runs([{ x: 0.0, y: 0.0 }, { x: 20.0, y: 0.0 }], 5.0, 4.0)
	corner = Marks.dash_runs([{ x: 0.0, y: 0.0 }, { x: 3.0, y: 0.0 }, { x: 3.0, y: 4.0 }], 5.0, 4.0)
	straight == [[{ x: 0.0, y: 0.0 }, { x: 5.0, y: 0.0 }], [{ x: 9.0, y: 0.0 }, { x: 14.0, y: 0.0 }], [{ x: 18.0, y: 0.0 }, { x: 20.0, y: 0.0 }]]
		and corner == [[{ x: 0.0, y: 0.0 }, { x: 3.0, y: 0.0 }, { x: 3.0, y: 2.0 }]]
}

# a line is a band line_w wide of quads sharing their edges; at a corner
# the band's outer edge is the mitre, so the join is neither notched nor
# doubled; each end is a round cap reaching half the width past the last
# point, covering what a half disc there would and none of the band
expect {
	flat = Marks.line([{ x: 0.0, y: 10.0 }, { x: 10.0, y: 10.0 }], Theme.ctl_c)
	band = Marks.stroke([{ x: 0.0, y: 10.0 }, { x: 10.0, y: 10.0 }], Theme.line_w, Theme.ctl_c)
	bend = Marks.stroke([{ x: 0.0, y: 0.0 }, { x: 10.0, y: 0.0 }, { x: 10.0, y: 10.0 }], Theme.line_w, Theme.ctl_c)
	area = |shapes| List.fold(shapes, 0.0, |a, s| a + Marks.area_of(s))
	hw = Theme.line_w / 2.0
	round_ends = 3.14159 * hw * hw
	match (flat, bend) {
		([f], [Tris(t)]) =>
			same(Marks.bounds(f), { x: 0.0 - hw, y: 9.0, w: 10.0 + Theme.line_w, h: 2.0 }) and List.len(t.points) == 12
				and holds(t.points, { x: 9.0, y: 1.0 }) and holds(t.points, { x: 11.0, y: -1.0 })
				and (area(flat) - area(band) - round_ends).abs() < 0.04 * round_ends
				and Marks.wound(f) and Marks.wound(Tris(t))
				and List.len(Marks.line([{ x: 0.0, y: 0.0 }, { x: 10.0, y: 0.0 }, { x: 10.0, y: 10.0 }], Theme.ctl_c)) == 1
				and Marks.line([{ x: 1.0, y: 1.0 }], Theme.ctl_c) == []
		_ => Bool.False
	}
}

# the triangles among `pts` that hold p, an edge counting as inside when
# `edge` is True and as outside when it is False
holding : List(Labels.Pt), Labels.Pt, Bool -> U64
holding = |pts, p, edge| {
	eps = if (edge) 0.0001 else 0.0 - 0.0001
	List.count_if(
		List.chunks_of(pts, 3),
		|c|
			match c {
				[a, b, d] => {
					e1 = Marks.area2(a, b, p)
					e2 = Marks.area2(b, d, p)
					e3 = Marks.area2(d, a, p)
					(e1 <= eps and e2 <= eps and e3 <= eps) or (e1 >= 0.0 - eps and e2 >= 0.0 - eps and e3 >= 0.0 - eps)
				}
				_ => Bool.False
			},
	)
}

covered : List(Labels.Pt), Labels.Pt -> Bool
covered = |pts, p| holding(pts, p, Bool.True) > 0

# A band drawn hw either side of the polyline `line` keeps that width
# across every segment at its middle and a twentieth of its length in from
# each end; around every inner point it leaves no gap within 0.9 hw, and
# the outside of the turn there, ahead of the segment arriving and behind
# the one leaving, is drawn at most once; and no triangle reaches further
# from the points than twice hw, the mitre limit.
keeps_width : List(Labels.Pt), List(Labels.Pt), F32 -> Bool
keeps_width = |pts, line, hw| {
	segs = List.map2(List.drop_last(line, 1), List.drop_first(line, 1), |a, b| { a, b })
	across = |s, t, u| {
		dx = s.b.x - s.a.x
		dy = s.b.y - s.a.y
		len = F32.sqrt(dx * dx + dy * dy)
		{ x: s.a.x + dx * t - dy / len * hw * u, y: s.a.y + dy * t + dx / len * hw * u }
	}
	wide = List.all(segs, |s| List.all([0.05, 0.5, 0.95], |t| List.all([0.0 - 0.95, 0.0 - 0.5, 0.0, 0.5, 0.95], |u| covered(pts, across(s, t, u)))))
	dir = |a, b| {
		dx = b.x - a.x
		dy = b.y - a.y
		len = F32.sqrt(dx * dx + dy * dy)
		{ x: dx / len, y: dy / len }
	}
	joins = List.map2(List.drop_last(segs, 1), List.drop_first(segs, 1), |s, t| { p: s.b, da: dir(s.a, s.b), db: dir(t.a, t.b) })
	whole = List.all(
		joins,
		|j|
			List.all(
				List.map(Marks.upto(32), |k| 2.0 * 3.14159265 * U64.to_f32(k) / 32.0 + 0.05),
				|a| {
					v = { x: F32.cos(a), y: F32.sin(a) }
					q = { x: j.p.x + 0.9 * hw * v.x, y: j.p.y + 0.9 * hw * v.y }
					outside = v.x * j.da.x + v.y * j.da.y > 0.05 and v.x * j.db.x + v.y * j.db.y < 0.0 - 0.05
					covered(pts, q) and (!(outside) or holding(pts, q, Bool.False) <= 1)
				},
			),
	)
	first = (List.first(line)) ?? { x: 0.0, y: 0.0 }
	box = List.fold(line, { x0: first.x, y0: first.y, x1: first.x, y1: first.y }, |e, p| { x0: F32.min(e.x0, p.x), y0: F32.min(e.y0, p.y), x1: F32.max(e.x1, p.x), y1: F32.max(e.y1, p.y) })
	held = List.all(pts, |p| p.x >= box.x0 - 2.0 * hw - 0.01 and p.x <= box.x1 + 2.0 * hw + 0.01 and p.y >= box.y0 - 2.0 * hw - 0.01 and p.y <= box.y1 + 2.0 * hw + 0.01)
	wide and whole and held
}

# A line keeps its width through any turn: a spike, a one-sample drop
# between two reversals, a zigzag, a steep step and a line that doubles
# back on itself are each as wide across every segment as a flat line, near
# its ends as at its middle, with no gap at a turn, the outside of a turn
# drawn once, nothing past the mitre limit, and every triangle wound the
# way the window fills. Where the line doubles back, its tip is a half disc
# round the turning point, reaching hw past it and no further.
expect {
	hw = Theme.line_w / 2.0
	spike = [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 48.0 }, { x: 12.0, y: 0.0 }, { x: 14.0, y: 48.0 }, { x: 24.0, y: 50.0 }]
	drop = [{ x: 0.0, y: 20.0 }, { x: 4.0, y: 18.0 }, { x: 6.0, y: 0.0 }, { x: 8.0, y: 100.0 }, { x: 10.0, y: 82.0 }, { x: 14.0, y: 80.0 }]
	zigzag = [{ x: 0.0, y: 0.0 }, { x: 2.0, y: 20.0 }, { x: 4.0, y: 0.0 }, { x: 6.0, y: 20.0 }, { x: 8.0, y: 0.0 }]
	step = [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 50.0 }, { x: 10.5, y: 0.0 }, { x: 20.0, y: 0.0 }]
	back = [{ x: 0.0, y: 0.0 }, { x: 10.0, y: 0.0 }, { x: 0.0, y: 0.0 }]
	kept = List.all(
		[spike, drop, zigzag, step, back],
		|line|
			match Marks.stroke(line, Theme.line_w, Theme.ctl_c) {
				[Tris(t)] => keeps_width(t.points, line, hw) and Marks.wound(Tris(t))
				_ => Bool.False
			},
	)
	tip = match Marks.stroke(back, Theme.line_w, Theme.ctl_c) {
		[Tris(t)] => covered(t.points, { x: 10.0 + 0.95 * hw, y: 0.0 }) and !(covered(t.points, { x: 10.0 + 1.05 * hw, y: 0.0 }))
		_ => Bool.False
	}
	kept and tip
}

# below the mitre limit a turn keeps its shared mitre: a flat line and a
# right-angle bend are the same quads, point for point
expect {
	pt_near = |a, b| near(a.x, b.x) and near(a.y, b.y)
	all_near = |xs, ys| List.len(xs) == List.len(ys) and List.all(List.map2(xs, ys, pt_near), |ok| ok)
	flat = Marks.stroke([{ x: 0.0, y: 10.0 }, { x: 10.0, y: 10.0 }], 2.0, Theme.ctl_c)
	bend = Marks.stroke([{ x: 0.0, y: 0.0 }, { x: 10.0, y: 0.0 }, { x: 10.0, y: 10.0 }], 2.0, Theme.ctl_c)
	match (flat, bend) {
		([Tris(f)], [Tris(b)]) =>
			all_near(f.points, [{ x: 0.0, y: 11.0 }, { x: 10.0, y: 9.0 }, { x: 0.0, y: 9.0 }, { x: 0.0, y: 11.0 }, { x: 10.0, y: 11.0 }, { x: 10.0, y: 9.0 }])
				and all_near(b.points, [{ x: 0.0, y: 1.0 }, { x: 11.0, y: -1.0 }, { x: 0.0, y: -1.0 }, { x: 0.0, y: 1.0 }, { x: 9.0, y: 1.0 }, { x: 11.0, y: -1.0 }, { x: 9.0, y: 1.0 }, { x: 11.0, y: 10.0 }, { x: 11.0, y: -1.0 }, { x: 9.0, y: 1.0 }, { x: 9.0, y: 10.0 }, { x: 11.0, y: 10.0 }])
		_ => Bool.False
	}
}

# an area is the band between the line and its floor
expect {
	a = Marks.area([{ x: 0.0, y: 10.0 }, { x: 10.0, y: 4.0 }, { x: 20.0, y: 8.0 }], 30.0, Theme.ctl_c)
	List.map(a, Marks.bounds) == [{ x: 0.0, y: 4.0, w: 20.0, h: 26.0 }] and List.all(a, Marks.wound)
}

# a polyline clipped to a span keeps what lies inside and cuts a
# straddling segment at the edge
expect Marks.clip_x([{ x: 0.0, y: 0.0 }, { x: 10.0, y: 10.0 }, { x: 20.0, y: 0.0 }, { x: 30.0, y: 10.0 }], 5.0, 25.0) == [{ x: 5.0, y: 5.0 }, { x: 10.0, y: 10.0 }, { x: 20.0, y: 0.0 }, { x: 25.0, y: 5.0 }]

# dots are dot_r for data and the two emphasis sizes past it, centred
expect {
	b = |s| (List.first(List.map(Marks.dot({ x: 50.0, y: 50.0 }, s, Theme.ctl_c), Marks.bounds))) ?? { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
	Marks.dot_r(Data) == 3.0 and Marks.dot_r(Mid) == 4.0 and Marks.dot_r(Big) == 6.0
		and same(b(Data), { x: 47.0, y: 47.0, w: 6.0, h: 6.0 }) and same(b(Big), { x: 44.0, y: 44.0, w: 12.0, h: 12.0 })
		and List.all(Marks.dot({ x: 50.0, y: 50.0 }, Mid, Theme.ctl_c), Marks.wound)
}

# a chip pads its text chip_px either side and chip_py over and under, on
# either side of its edge
expect Marks.chip_box(100.0, 30.0, 11.0, 200.0, Above) == { x: 77.0, y: 183.0, w: 46.0, h: 17.0 } and Marks.chip_box(100.0, 30.0, 11.0, 200.0, Below) == { x: 77.0, y: 200.0, w: 46.0, h: 17.0 }

# A key's square is swatch square and a line's key_line_w by key_line_h,
# each centred on the line of the label it names and drawn where its box
# says, the label key_gap past its right edge; a dot is key_dot_r round;
# a ramp's squares stand stack_gap apart.
expect {
	sq = Marks.swatch_box(3.0, 4.0, 12.0)
	ln = Marks.swatch_line_box(3.0, 4.0, 12.0)
	bar = List.map(Marks.swatch_bar(sq, Theme.ctl_c), Marks.bounds)
	line = List.map(Marks.swatch_line(ln.x, ln.y, Theme.ctl_c), Marks.bounds)
	split = List.map(Marks.swatch_split(sq, Theme.ctl_c, Theme.tsb_c), Marks.bounds)
	dt = List.map(Marks.swatch_dot({ x: 10.0, y: 10.0 }, Theme.ctl_c), Marks.bounds)
	run = Marks.swatch_run(3.0, 4.0, 12.0, 3)
	same(sq, { x: 3.0, y: 5.0, w: 10.0, h: 10.0 }) and same(ln, { x: 3.0, y: 8.5, w: 14.0, h: 3.0 })
		and List.map(bar, |r| same(r, sq)) == [Bool.True] and List.map(line, |r| same(r, ln)) == [Bool.True]
		and List.map2(split, [{ x: 3.0, y: 5.0, w: 10.0, h: 5.0 }, { x: 3.0, y: 10.0, w: 10.0, h: 5.0 }], same) == [Bool.True, Bool.True]
		and near(Marks.label_x(sq), 19.0) and near(Marks.label_x(ln), 23.0)
		and near(Marks.swatch_room, 16.0) and near(Marks.line_room, 20.0)
		and List.map(run, |b| b.x) == [3.0, 15.0, 27.0] and List.all(run, |b| near(b.y, 5.0))
		and same(Marks.run_box(run), { x: 3.0, y: 5.0, w: 34.0, h: 10.0 })
		and List.all(dt, |r| same(r, { x: 5.0, y: 5.0, w: 10.0, h: 10.0 }))
}

# a capsule rounds by half its short side, an edged box keeps its edge
# w wide inside its chip corner, and a chip's ring stands d outside it
expect {
	b = { x: 10.0, y: 20.0, w: 30.0, h: 8.0 }
	cap = Marks.capsule(b, Theme.ink)
	List.map(cap, Marks.bounds) == List.map(Marks.round(b, 4.0, Theme.ink), Marks.bounds)
		and List.map(Marks.edged(b, 1.0, Theme.ink, Theme.card), Marks.bounds) == [b, { x: 11.0, y: 21.0, w: 28.0, h: 6.0 }]
		and List.map(Marks.chip_ring(b, 2.0, Theme.ink), Marks.bounds) == [{ x: 8.0, y: 18.0, w: 34.0, h: 12.0 }]
}

# a gauge fills its share of the track: rounded at both ends when the fill
# is as long as the track is tall, a sliver rounded at its start when it is
# shorter, so 5% of a 60 px gauge shows 3 px, and nothing under half a pixel
expect {
	g = |frac| List.map(Marks.gauge({ x: 0.0, y: 0.0, w: 60.0, h: 6.0 }, frac, Theme.gold_c), Marks.bounds)
	sliver = (List.get(g(0.05), 1)) ?? { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
	g(0.5) == [{ x: 0.0, y: 0.0, w: 60.0, h: 6.0 }, { x: 0.0, y: 0.0, w: 30.0, h: 6.0 }]
		and List.len(g(0.05)) == 2 and same(sliver, { x: 0.0, y: 0.0, w: 3.0, h: 6.0 })
		and List.len(g(0.005)) == 1
}

# a scrollbar is its track and its thumb, the thumb inside the track
expect List.map(Marks.scrollbar({ x: 10.0, y: 20.0, w: 3.0, h: 100.0 }, 30.0, 40.0), Marks.bounds) == [{ x: 10.0, y: 20.0, w: 3.0, h: 100.0 }, { x: 10.0, y: 50.0, w: 3.0, h: 40.0 }]

# batching draws each colour once, holding every triangle it was given
expect {
	a = Marks.block({ x: 0.0, y: 0.0, w: 1.0, h: 1.0 }, Theme.ctl_c)
	b = Marks.block({ x: 5.0, y: 0.0, w: 1.0, h: 1.0 }, Theme.tsb_c)
	c = Marks.block({ x: 9.0, y: 0.0, w: 1.0, h: 1.0 }, Theme.ctl_c)
	merged = Marks.batched(List.join([a, b, c]))
	List.len(merged) == 2 and List.fold(merged, 0.0, |s, x| s + Marks.area_of(x)) == 3.0
}

# The source guard: it finds a colour of a module's own, an opacity that
# is a number, a name standing for one, a branch that is one, a frame
# method named to be called later, Marks' colour arithmetic, a shape
# built by hand, a style, a radius that is a number, a name or a sum, a
# corner set through an outline builder, a key's measure named outside
# Marks, and an effect of a module that does not draw through Marks; it
# passes the Rgba type, token opacities and radii written in place, an
# if of tokens, nested calls, a comment, Scene's effects and those of a
# module that draws through Marks.
expect {
	window = ["Marks", "Scene", "Scroll", "Plan", "Zones"]
	f = |src| Marks.findings("V", src, window, ["Scroll", "Zones"])
	List.all(
		[
			"c = Color.white",
			"c = Color.from_hex_rgb(0x112233)",
			"c = Color.with_alpha(Theme.ink, 60)",
			"c = Color.with_alpha(Theme.sport_color(f), 210)",
			"a = 60\nc = Color.with_alpha(x, a)",
			"c = Color.with_alpha(vc, if (hovered) (70.U8) else 42)",
			"c = Color.with_alpha(vc, if (hovered) Theme.a_focus else a)",
			"c = Color.with_alpha(x, (60))",
			"c = Color.with_alpha(col, F32.to_u8_try(90.0 * (1.0 - ring)) ?? 0)",
			"r! = frame.rectangle!",
			"frame.line!({ start: a })",
			"frame.texture!({ texture: t, tint: Theme.ink })",
			"c = Marks.mix(Theme.ink, Theme.panel, 30)",
			"s = Tris({ points: [], color: c })",
			"s = Draw.filled(Theme.card)",
			"Plan.draw!(model, frame)",
			"import rr.Color as C\nc = C.white",
			"import rr.Draw as D\ns = D.filled(Theme.card)",
			"import rr.Color exposing [white]",
			"s = Marks.round(b, r, c)",
			"s = Marks.round(b, Theme.chip_r - 1.0, c)",
			"s = Marks.round(b, b.h / 2.0, c)",
			"s = Marks.round(b)",
			"s = Marks.shaped(b, Marks.all(2.0), c)",
			"s = Marks.outline(b, k)",
			"x = a + Theme.swatch",
			"x = a + Theme.key_line_w",
		],
		|bad| f(bad) != [],
	)
		and f("s = Marks.round(b, 3.0, c)") == ["V rounds a box by a radius that is not a Theme token: 3.0"]
		and f("k = Marks.round(Marks.swatch_box(x, y, 11.0), Theme.swatch_r, c)") == ["V names a key's measure: Theme.swatch"]
		and f("c : Color.Rgba\nd = Color.with_alpha(Theme.sport_color(f), Theme.a_mark)\ne = Color.with_alpha(c, if (hot) Theme.a_focus else if (run) (Theme.a_running) else Theme.a_mark)\n# Color.white and frame.circle!( in a comment\nMarks.draw!(frame, Marks.card(b))\nScroll.draw!(frame, at)\nScene.draw!(frame, model, s)\nList.for_each!(xs, f)\ndraw! : Ui.Model, Draw.Frame => {}\ns = Marks.round({ x: a, y: f(b, c), w: 1.0, h: 2.0 }, Theme.cell_r, shade(t, p))\nt = Marks.round(b, if (hot) Theme.chip_r else Theme.cell_r, c)\n# Marks.round(b, 3.0, c) in a comment") == []
}

# segments sharing their ends chain into one line; a gap starts another
expect Marks.chain([{ x0: 0.0, y0: 0.0, x1: 1.0, y1: 1.0 }, { x0: 1.0, y0: 1.0, x1: 2.0, y1: 0.0 }, { x0: 5.0, y0: 0.0, x1: 6.0, y1: 1.0 }]) == [[{ x: 0.0, y: 0.0 }, { x: 1.0, y: 1.0 }, { x: 2.0, y: 0.0 }], [{ x: 5.0, y: 0.0 }, { x: 6.0, y: 1.0 }]]

# A stack's parts by position: the part on the baseline is square at its
# near end, a part above a gap is seg_r there, the last part is bar_r at
# its far end and every other part seg_r, with stack_gap of ground between
# parts. These are logical units, the units every view lays out in; the
# window's camera scales all of them by the one UI scale, so at every
# scale the gap and the radii keep their proportion to the bar.
expect {
	parts = [{ len: 30.0, color: Theme.ctl_c }, { len: 20.0, color: Theme.tsb_c }, { len: 10.0, color: Theme.alarm_c }]
	ps = Marks.pieces(parts)
	gaps = List.map2(List.drop_last(ps, 1), List.drop_first(ps, 1), |a, b| b.start - (a.start + a.len))
	bottom = (List.first(Marks.stack_parts({ x: 0.0, y: 0.0, w: 10.0, h: 60.0 }, parts, Up))) ?? { box: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }, corners: Marks.square, color: Theme.ink }
	List.map(ps, |p| Marks.ends({ start: p.start, last: p.last })) == [{ near: 0.0, far: 2.0 }, { near: 2.0, far: 2.0 }, { near: 2.0, far: 4.0 }]
		and List.map(Marks.pieces([{ len: 10.0, color: Theme.ctl_c }]), |p| Marks.ends({ start: p.start, last: p.last })) == [{ near: 0.0, far: 4.0 }]
		and gaps == [Theme.stack_gap, Theme.stack_gap] and Theme.stack_gap == 2.0 and Theme.seg_r == 2.0 and Theme.bar_r == 4.0
		and holds(Marks.outline(bottom.box, bottom.corners), { x: 0.0, y: 60.0 }) and holds(Marks.outline(bottom.box, bottom.corners), { x: 10.0, y: 60.0 })
}

# A smoothed line passes through every point it was given and keeps each
# segment between its two ends, so it never draws a value the data never
# held: at a peak, beside a plateau and on a steep climb. Two points are
# the straight line itself.
expect {
	pts = [{ x: 0.0, y: 50.0 }, { x: 10.0, y: 20.0 }, { x: 20.0, y: 20.0 }, { x: 30.0, y: 60.0 }, { x: 40.0, y: 10.0 }, { x: 55.0, y: 12.0 }]
	curve = Marks.smooth(pts)
	steps = Theme.smooth_steps
	inside = List.all(
		List.map_with_index(List.drop_last(pts, 1), |a, i| { a, b: (List.get(pts, i + 1)) ?? a, i }),
		|e| {
			seg = List.sublist(curve, { start: e.i * steps, len: steps + 1 })
			lo = F32.min(e.a.y, e.b.y) - 0.001
			hi = F32.max(e.a.y, e.b.y) + 0.001
			List.all(seg, |p| p.y >= lo and p.y <= hi)
		},
	)
	List.len(curve) == (List.len(pts) - 1) * steps + 1
		and List.all(pts, |p| holds(curve, p))
		and inside
		and List.all(List.sublist(curve, { start: steps, len: steps + 1 }), |p| near(p.y, 20.0))
		and Marks.smooth([{ x: 0.0, y: 1.0 }, { x: 5.0, y: 3.0 }]) == [{ x: 0.0, y: 1.0 }, { x: 5.0, y: 3.0 }]
}

# the tangent is flat at a peak and beside a plateau, one-sided at an end,
# and held to three times the smaller slope on a climb that steepens
expect {
	peak = [{ x: 0.0, y: 0.0 }, { x: 1.0, y: 5.0 }, { x: 2.0, y: 0.0 }]
	climb = [{ x: 0.0, y: 0.0 }, { x: 1.0, y: 1.0 }, { x: 2.0, y: 21.0 }]
	Marks.smooth_tangent(peak, 1) == 0.0 and Marks.smooth_tangent(peak, 0) == 5.0
		and Marks.smooth_tangent([{ x: 0.0, y: 2.0 }, { x: 1.0, y: 2.0 }, { x: 2.0, y: 7.0 }], 1) == 0.0
		and near(Marks.smooth_tangent(climb, 1), 3.0)
}

# A repeat floats rep_h tall centred on its level, half stack_gap inside
# its span at either end, so two that meet stand stack_gap apart, rounded
# seg_r and filled flat in one colour; a span shorter than its gap still
# draws rep_min wide, centred on it
expect {
	a = Marks.repeat_box(10.0, 50.0, 100.0)
	b = Marks.repeat_box(50.0, 90.0, 80.0)
	tiny = Marks.repeat_box(20.0, 21.0, 100.0)
	shapes = Marks.repeat(a, Theme.ctl_c)
	a == { x: 10.0 + Theme.stack_gap / 2.0, y: 100.0 - Theme.rep_h / 2.0, w: 40.0 - Theme.stack_gap, h: Theme.rep_h }
		and b.x - (a.x + a.w) == Theme.stack_gap
		and tiny == { x: 20.5 - Theme.rep_min / 2.0, y: 100.0 - Theme.rep_h / 2.0, w: Theme.rep_min, h: Theme.rep_h }
		and shapes == Marks.round(a, Theme.seg_r, Theme.ctl_c)
		and List.map(shapes, Marks.bounds) == [a]
		and List.all(Marks.repeat(tiny, Theme.ctl_c), Marks.wound)
}

# A bracket is a hair_w rule across its span and a tick under each end
# down to bracket_h, in the baseline's ink, the three never overlapping;
# a span too narrow for two ticks is the rule alone
expect {
	ink = Color.with_alpha(Theme.ink_faint, Theme.a_base)
	br = Marks.bracket(10.0, 60.0, 30.0)
	thin = Marks.bracket(10.0, 11.5, 30.0)
	area = List.fold(br, 0.0, |acc, s| acc + Marks.area_of(s))
	List.map(br, Marks.bounds) == [{ x: 10.0, y: 30.0, w: 50.0, h: Theme.hair_w }, { x: 10.0, y: 30.0 + Theme.hair_w, w: Theme.hair_w, h: Theme.bracket_h - Theme.hair_w }, { x: 60.0 - Theme.hair_w, y: 30.0 + Theme.hair_w, w: Theme.hair_w, h: Theme.bracket_h - Theme.hair_w }]
		and (area - (50.0 * Theme.hair_w + 2.0 * Theme.hair_w * (Theme.bracket_h - Theme.hair_w))).abs() < 0.001
		and List.all(
			br,
			|s| match s {
				Tris(t) => t.color == ink
			},
		)
		and List.map(thin, Marks.bounds) == [{ x: 10.0, y: 30.0, w: 1.5, h: Theme.hair_w }]
}

# A circle band is the band between two circles, every triangle wound the way the
# window fills: its area is its circumference times its width, to the
# polygon's error, and it reaches half its width past its radius.
expect {
	shapes = Marks.circle_band({ x: 50.0, y: 50.0 }, 10.0, 2.0, Theme.ink)
	area = List.fold(shapes, 0.0, |s, x| s + Marks.area_of(x))
	want = 2.0 * 3.14159 * 10.0 * 2.0
	banded = match shapes {
		[one] => {
			b = Marks.bounds(one)
			(area - want).abs() < 0.02 * want and (b.x - 39.0).abs() < 0.01 and (b.w - 22.0).abs() < 0.01 and Marks.wound(one)
		}
		_ => Bool.False
	}
	banded and Marks.circle_band({ x: 0.0, y: 0.0 }, 10.0, 0.0, Theme.ink) == []
}

# a projected bar's outline is dashes along its four edges, each inside
# the box, a short edge whole
expect {
	ds = List.map(Marks.dashed_outline({ x: 0.0, y: 0.0, w: 10.0, h: 20.0 }, Theme.ctl_c), Marks.bounds)
	thin = List.map(Marks.dashed_outline({ x: 0.0, y: 0.0, w: 3.0, h: 6.0 }, Theme.ctl_c), Marks.bounds)
	List.len(ds) == 10 and List.all(ds, |r| r.x >= 0.0 and r.y >= 0.0 and r.x + r.w <= 10.01 and r.y + r.h <= 20.01)
		and List.len(thin) == 4 and Marks.dashed_outline({ x: 0.0, y: 0.0, w: 1.0, h: 6.0 }, Theme.ctl_c) == []
}
