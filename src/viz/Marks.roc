import rr.Color
import rr.Draw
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

	# a card: the raised surface a headline or a detail sits on
	card : Rect -> List(Shape)
	card = |b| round(b, Theme.card_r, Theme.card)

	# a shaded span of a plot, its colour the caller's
	shade : Rect, Color.Rgba -> List(Shape)
	shade = |b, color| block(b, color)

	# whether the pointer at (x, y) is over a box, edges included
	inside : F32, F32, Rect -> Bool
	inside = |x, y, b| x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h

	# a toggle: lit in its own colour when on, lifted under the pointer
	toggle : Rect, [On(Color.Rgba), Hot, Off] -> List(Shape)
	toggle = |b, state|
		round(
			b,
			Theme.chip_r,
			match state {
				On(c) => Color.with_alpha(c, Theme.a_toggle_on)
				Hot => Color.with_alpha(Theme.ink, Theme.a_toggle_hot)
				Off => Theme.card
			},
		)

	# a gauge: a track and the share of it filled, both fully rounded
	gauge : Rect, F32, Color.Rgba -> List(Shape)
	gauge = |b, frac, color| {
		fw = b.w * F32.max(0.0, F32.min(frac, 1.0))
		List.concat(
			round(b, b.h / 2.0, Color.with_alpha(Theme.ink_faint, Theme.a_track)),
			if (fw > b.h) round({ ..b, w: fw }, b.h / 2.0, color) else [],
		)
	}

	# ── bars ─────────────────────────────────────────────────────────────
	# A bar from its baseline to its value: one outline, rounded by bar_r
	# at the value end and square at the baseline, cut into bands across
	# its length. Each band is the outline between two band edges, an edge
	# shared exactly by the bands on either side of it, so no band overlaps
	# or leaves a gap beside the next, and each wears the colour of its
	# middle on one gradient: full at the value end, mixed base_mix percent
	# with the panel at the baseline. A bar that grows Down from its
	# baseline mirrors one that grows Up.
	bar : Rect, Color.Rgba, [Up, Down] -> List(Shape)
	bar = |b, color, dir|
		if empty(b) {
			[]
		} else {
			r = F32.min(Theme.bar_r, F32.min(b.w / 2.0, b.h))
			poly = outline(b, if (dir == Up) { tl: r, tr: r, br: 0.0, bl: 0.0 } else { tl: 0.0, tr: 0.0, br: r, bl: r })
			low = mix(color, Theme.panel, Theme.base_mix)
			n = band_count(b.h)
			edge = |i| if (i >= n) (b.y + b.h) else b.y + b.h * U64.to_f32(i) / U64.to_f32(n)
			List.keep_oks(
				upto(n),
				|i| {
					pts = slab(poly, edge(i), edge(i + 1))
					mid = (U64.to_f32(i) + 0.5) / U64.to_f32(n)
					from_value = if (dir == Up) mid else 1.0 - mid
					if (List.len(pts) < 3) Err(Empty) else Ok(Tris({ points: fan(pts), color: blend(color, low, from_value) }))
				},
			)
		}

	# a bar's bands: one per three pixels of its length, from one to 48
	band_count : F32 -> U64
	band_count = |h| U64.max(1, U64.min(48, (F32.round_to_u64_try(h / 3.0)) ?? 1))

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

	Part : { len : F32, color : Color.Rgba }

	# A stack's parts along its axis from the base: each starts where the
	# one before it ended and gives up stack_gap at its far end, but the
	# last, which ends at the stack's full length. Parts past the last one a
	# pixel long are not drawn, and a part the gap leaves under a pixel is
	# dropped.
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
						len = if (last) p.len else p.len - Theme.stack_gap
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
	# parts, each part's corners by `ends`. Up stacks from the box's bottom,
	# Right from its left edge.
	stack : Rect, List(Part), [Up, Right] -> List(Shape)
	stack = |b, parts, dir|
		List.join(
			List.map(
				pieces(parts),
				|p| {
					e = ends({ start: p.start, last: p.last })
					match dir {
						Up => shaped({ x: b.x, y: b.y + b.h - p.start - p.len, w: b.w, h: p.len }, { tl: e.far, tr: e.far, br: e.near, bl: e.near }, p.color)
						Right => shaped({ x: b.x + p.start, y: b.y, w: p.len, h: b.h }, { tl: e.near, tr: e.far, br: e.far, bl: e.near }, p.color)
					}
				},
			),
		)

	# ── rules ────────────────────────────────────────────────────────────
	# A reference line at height y from x0 to x1 over bars spanning
	# `spans`: a ref_w tick in ink_muted over each bar, overhanging it by
	# ref_over on each side, and the rest of the line dashed dash_on on,
	# dash_off off from x0 in faint ink.
	ref_parts : F32, F32, F32, List({ x0 : F32, x1 : F32 }) -> { ticks : List(Rect), dashes : List(Rect) }
	ref_parts = |y, x0, x1, spans| {
		hw = Theme.ref_w / 2.0
		blocked = List.map(spans, |s| { a: s.x0 - Theme.ref_over, b: s.x1 + Theme.ref_over })
		ticks = List.map(blocked, |k| { x: k.a, y: y - hw, w: k.b - k.a, h: Theme.ref_w })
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

	# A polyline `w` wide as one band of quads that share their edges, so
	# no join is notched or drawn twice: an inner vertex is offset along
	# the mean of its two segments' normals, lengthened to keep the band's
	# width and held to twice its half-width at a sharp turn.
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
			off = |i| {
				na = (List.get(normals, if (i == 0) 0 else i - 1)) ?? zero
				nb = if (i + 1 >= n) na else (List.get(normals, i)) ?? zero
				sx = na.x + nb.x
				sy = na.y + nb.y
				len = F32.sqrt(sx * sx + sy * sy)
				if len < 0.0001 {
					{ x: nb.x * hw, y: nb.y * hw }
				} else {
					mx = sx / len
					my = sy / len
					k = hw / F32.max(mx * nb.x + my * nb.y, 0.5)
					{ x: mx * k, y: my * k }
				}
			}
			sides = List.map_with_index(
				pts,
				|p, i| {
					o = off(i)
					{ l: { x: p.x + o.x, y: p.y + o.y }, r: { x: p.x - o.x, y: p.y - o.y } }
				},
			)
			quads = List.map2(List.drop_last(sides, 1), List.drop_first(sides, 1), |a, b| List.concat(tri(a.l, a.r, b.r), tri(a.l, b.r, b.l)))
			[Tris({ points: List.join(quads), color })]
		}
	}

	# a data line: line_w wide
	line : List(Pt), Color.Rgba -> List(Shape)
	line = |pts, color| stroke(pts, Theme.line_w, color)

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

	# a direction glyph ten wide: a chevron up, a chevron down, or level
	trend : F32, F32, [Up, Down, Flat], Color.Rgba -> List(Shape)
	trend = |x, y, dir, color|
		line(
			match dir {
				Up => [{ x, y: y + 11.0 }, { x: x + 5.0, y: y + 4.0 }, { x: x + 10.0, y: y + 11.0 }]
				Down => [{ x, y: y + 4.0 }, { x: x + 5.0, y: y + 11.0 }, { x: x + 10.0, y: y + 4.0 }]
				Flat => [{ x, y: y + 8.0 }, { x: x + 10.0, y: y + 8.0 }]
			},
			color,
		)

	# ── dots ─────────────────────────────────────────────────────────────
	disc : Pt, F32, Color.Rgba -> List(Shape)
	disc = |c, r, color| {
		n = U64.max(12, U64.min(48, (F32.round_to_u64_try(r * 4.0)) ?? 12))
		ring = List.map(
			upto(n),
			|i| {
				a = 2.0 * pi * U64.to_f32(i) / U64.to_f32(n)
				{ x: c.x + r * F32.cos(a), y: c.y + r * F32.sin(a) }
			},
		)
		if (r <= 0.0) [] else [Tris({ points: fan(ring), color })]
	}

	# a data point, and the two emphasis sizes
	dot_r : [Data, Mid, Big] -> F32
	dot_r = |size|
		match size {
			Data => Theme.dot_r
			Mid => Theme.dot_mid_r
			Big => Theme.dot_big_r
		}

	dot : Pt, [Data, Mid, Big], Color.Rgba -> List(Shape)
	dot = |c, size, color| disc(c, dot_r(size), color)

	# a data point with no measured value under it: a ring on the panel
	hollow : Pt, Color.Rgba -> List(Shape)
	hollow = |c, color| List.concat(disc(c, Theme.dot_r, color), disc(c, Theme.dot_r - Theme.line_w, Theme.panel))

	# a halo of any size, for a mark that pulses
	halo : Pt, F32, Color.Rgba -> List(Shape)
	halo = disc

	# The connector of a range between two dots on one row: range_w tall,
	# fully rounded, from the nearer edge of one dot to the nearer edge of
	# the other; none when the dots touch.
	range_span : F32, { x : F32, r : F32 }, { x : F32, r : F32 } -> Try(Rect, [Touching])
	range_span = |y, a, b| {
		lo = if (a.x <= b.x) a else b
		hi = if (a.x <= b.x) b else a
		x0 = lo.x + lo.r
		x1 = hi.x - hi.r
		if (x1 - x0 <= 0.0) Err(Touching) else Ok({ x: x0, y: y - Theme.range_w / 2.0, w: x1 - x0, h: Theme.range_w })
	}

	range : F32, { x : F32, r : F32 }, { x : F32, r : F32 }, Color.Rgba -> List(Shape)
	range = |y, a, b, color|
		match range_span(y, a, b) {
			Ok(s) => round(s, Theme.range_w / 2.0, color)
			Err(_) => []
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

	# a key's swatch for a bar, its top-left at (x, y)
	swatch_box : F32, F32 -> Rect
	swatch_box = |x, y| { x, y, w: Theme.swatch, h: Theme.swatch }

	swatch_bar : F32, F32, Color.Rgba -> List(Shape)
	swatch_bar = |x, y, color| round(swatch_box(x, y), Theme.swatch_r, color)

	# a bar swatch whose lower half wears a second colour, as a stack does
	swatch_split : F32, F32, Color.Rgba, Color.Rgba -> List(Shape)
	swatch_split = |x, y, top, base| {
		r = Theme.swatch_r
		half = Theme.swatch / 2.0
		List.concat(
			shaped({ x, y, w: Theme.swatch, h: half }, { tl: r, tr: r, br: 0.0, bl: 0.0 }, top),
			shaped({ x, y: y + half, w: Theme.swatch, h: half }, { tl: 0.0, tr: 0.0, br: r, bl: r }, base),
		)
	}

	# a key's swatch for a line, its top-left at (x, y)
	swatch_line_box : F32, F32 -> Rect
	swatch_line_box = |x, y| { x, y, w: Theme.key_line_w, h: Theme.key_line_h }

	swatch_line : F32, F32, Color.Rgba -> List(Shape)
	swatch_line = |x, y, color| round(swatch_line_box(x, y), Theme.key_line_h / 2.0, color)

	# a key's swatch for a series of dots, centred on c
	swatch_dot : Pt, Color.Rgba -> List(Shape)
	swatch_dot = |c, color| disc(c, Theme.key_dot_r, color)

	# ── the source guard ─────────────────────────────────────────────────
	# A view that draws through Marks writes no colour of its own and no
	# shape of its own: outside comments, every `Color.` it names is the
	# Rgba type or with_alpha with an alpha that is not a number, it calls
	# no frame drawing function for a shape, styles none, and builds no
	# Marks shape by hand. The findings name the module and the breach.
	raw_calls : List(Str)
	raw_calls = [
		".rectangle!(",
		".rounded_rectangle!(",
		".rectangle_gradient_v!(",
		".rectangle_gradient_h!(",
		".circle!(",
		".circle_gradient!(",
		".circle_sector!(",
		".ring!(",
		".ellipse!(",
		".line!(",
		".line_strip!(",
		".triangle!(",
		".triangles!(",
		".triangle_fan!(",
		".triangle_strip!(",
		".convex_polygon!(",
		"Draw.filled",
		"Draw.stroke",
		"Tris(",
	]

	# the source with every comment line dropped
	code_of : Str -> Str
	code_of = |src| Str.join_with(List.keep_if(Str.split_on(src, "\n"), |l| !(Str.starts_with(Str.trim(l), "#"))), "\n")

	findings : Str, Str -> List(Str)
	findings = |name, src| {
		code = code_of(src)
		raw = List.keep_oks(raw_calls, |c| if (Str.contains(code, c)) Ok("${name} draws a shape of its own: ${c}") else Err(Clean))
		colours = List.keep_oks(
			List.drop_first(Str.split_on(code, "Color."), 1),
			|rest|
				if Str.starts_with(rest, "Rgba") {
					Err(Clean)
				} else if Str.starts_with(rest, "with_alpha(") {
					if (alpha_is_number(Str.drop_prefix(rest, "with_alpha("))) Ok("${name} writes an opacity as a number") else Err(Clean)
				} else {
					Ok("${name} writes a colour of its own: Color.${Str.from_utf8_lossy(List.take_first(Str.to_utf8(rest), 16))}")
				},
		)
		List.concat(raw, colours)
	}

	# whether the second argument of a call, its text starting just inside
	# the call's parenthesis, begins with a digit
	alpha_is_number : Str -> Bool
	alpha_is_number = |args| {
		bytes = Str.to_utf8(args)
		st = List.fold(
			bytes,
			{ depth: 0.I64, comma: Err(None), i: 0.U64 },
			|s, c| {
				next = { ..s, i: s.i + 1 }
				if (s.comma != Err(None)) s
				else if (c == '(' or c == '[' or c == '{') { ..next, depth: s.depth + 1 }
				else if (c == ')' or c == ']' or c == '}') { ..next, depth: s.depth - 1 }
				else if (c == ',' and s.depth == 0) { ..next, comma: Ok(s.i) }
				else next
			},
		)
		match st.comma {
			Ok(i) =>
				match List.find_first(List.drop_first(bytes, i + 1), |c| c != ' ' and c != '\n' and c != '\t') {
					Ok(c) => c >= '0' and c <= '9'
					Err(_) => Bool.False
				}
			Err(_) => Bool.False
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

# a bar shorter than its radius is all cap, rounded to its height, and an
# empty box draws nothing
expect {
	short = Marks.bar({ x: 0.0, y: 0.0, w: 20.0, h: 2.0 }, Theme.ctl_c, Up)
	List.len(short) == 1 and List.all(List.map(short, Marks.bounds), |r| same(r, { x: 0.0, y: 0.0, w: 20.0, h: 2.0 })) and Marks.bar({ x: 0.0, y: 0.0, w: 0.0, h: 9.0 }, Theme.ctl_c, Up) == []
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
# end by bar_r; a part the gap leaves under a pixel and a trailing empty
# part draw nothing
expect {
	b = { x: 0.0, y: 0.0, w: 10.0, h: 60.0 }
	parts = [{ len: 30.0, color: Theme.ctl_c }, { len: 20.0, color: Theme.tsb_c }, { len: 10.0, color: Theme.alarm_c }, { len: 0.0, color: Theme.gold_c }]
	shapes = Marks.stack(b, parts, Up)
	top = (List.last(shapes)) ?? Tris({ points: [], color: Theme.ink })
	List.map(shapes, Marks.bounds) == [{ x: 0.0, y: 32.0, w: 10.0, h: 28.0 }, { x: 0.0, y: 12.0, w: 10.0, h: 18.0 }, { x: 0.0, y: 0.0, w: 10.0, h: 10.0 }]
		and (
			match top {
				Tris(t) => holds(t.points, { x: 0.0, y: 4.0 }) and holds(t.points, { x: 4.0, y: 0.0 }) and holds(t.points, { x: 0.0, y: 8.0 }) and holds(t.points, { x: 2.0, y: 10.0 })
			}
		)
		and List.map(Marks.pieces([{ len: 2.5, color: Theme.ink }, { len: 5.0, color: Theme.ink }]), |p| p.start) == [2.5]
		and Marks.pieces([]) == []
		and List.all(shapes, Marks.wound)
}

# a stack to the right runs from the box's left edge, its far end on the right
expect {
	shapes = Marks.stack({ x: 100.0, y: 10.0, w: 50.0, h: 8.0 }, [{ len: 20.0, color: Theme.ctl_c }, { len: 30.0, color: Theme.tsb_c }], Right)
	List.map(shapes, Marks.bounds) == [{ x: 100.0, y: 10.0, w: 18.0, h: 8.0 }, { x: 120.0, y: 10.0, w: 30.0, h: 8.0 }]
}

# a reference line ticks each bar it crosses, overhanging it by ref_over,
# and dashes the rest from its left end, a dash meeting a tick cut there
expect {
	p = Marks.ref_parts(100.0, 0.0, 40.0, [{ x0: 13.0, x1: 20.0 }])
	p.ticks == [{ x: 9.0, y: 99.0, w: 15.0, h: 2.0 }]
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

# a line is line_w wide, a band of quads; at a corner its outer edge is
# the mitre, so the join is neither notched nor doubled
expect {
	flat = Marks.line([{ x: 0.0, y: 10.0 }, { x: 10.0, y: 10.0 }], Theme.ctl_c)
	bend = Marks.line([{ x: 0.0, y: 0.0 }, { x: 10.0, y: 0.0 }, { x: 10.0, y: 10.0 }], Theme.ctl_c)
	match (flat, bend) {
		([f], [Tris(t)]) =>
			same(Marks.bounds(f), { x: 0.0, y: 9.0, w: 10.0, h: 2.0 }) and List.len(t.points) == 12
				and holds(t.points, { x: 9.0, y: 1.0 }) and holds(t.points, { x: 11.0, y: -1.0 })
				and Marks.wound(f) and Marks.wound(Tris(t))
				and Marks.line([{ x: 1.0, y: 1.0 }], Theme.ctl_c) == []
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
	Marks.dot_r(Data) == 4.0 and Marks.dot_r(Mid) == 6.0 and Marks.dot_r(Big) == 8.0
		and same(b(Data), { x: 46.0, y: 46.0, w: 8.0, h: 8.0 }) and same(b(Big), { x: 42.0, y: 42.0, w: 16.0, h: 16.0 })
		and List.all(Marks.dot({ x: 50.0, y: 50.0 }, Mid, Theme.ctl_c), Marks.wound)
}

# a range's connector runs from one dot's edge to the other's, whichever
# side each is on, and is not drawn when the dots touch
expect {
	a = { x: 100.0, r: 6.0 }
	b = { x: 140.0, r: 8.0 }
	Marks.range_span(50.0, a, b) == Ok({ x: 106.0, y: 48.0, w: 26.0, h: 4.0 })
		and Marks.range_span(50.0, b, a) == Ok({ x: 106.0, y: 48.0, w: 26.0, h: 4.0 })
		and Marks.range_span(50.0, a, { x: 110.0, r: 4.0 }) == Err(Touching)
}

# a chip pads its text chip_px either side and chip_py over and under, on
# either side of its edge
expect Marks.chip_box(100.0, 30.0, 11.0, 200.0, Above) == { x: 77.0, y: 183.0, w: 46.0, h: 17.0 } and Marks.chip_box(100.0, 30.0, 11.0, 200.0, Below) == { x: 77.0, y: 200.0, w: 46.0, h: 17.0 }

# a swatch matches its mark: a bar's is swatch square, a line's
# key_line_w by key_line_h, a dot's key_dot_r round
expect {
	bar = List.map(Marks.swatch_bar(3.0, 4.0, Theme.ctl_c), Marks.bounds)
	ln = List.map(Marks.swatch_line(3.0, 4.0, Theme.ctl_c), Marks.bounds)
	split = List.map(Marks.swatch_split(3.0, 4.0, Theme.ctl_c, Theme.tsb_c), Marks.bounds)
	dt = List.map(Marks.swatch_dot({ x: 10.0, y: 10.0 }, Theme.ctl_c), Marks.bounds)
	bar == [{ x: 3.0, y: 4.0, w: 10.0, h: 10.0 }] and ln == [{ x: 3.0, y: 4.0, w: 14.0, h: 3.0 }]
		and split == [{ x: 3.0, y: 4.0, w: 10.0, h: 5.0 }, { x: 3.0, y: 9.0, w: 10.0, h: 5.0 }]
		and List.all(dt, |r| same(r, { x: 5.0, y: 5.0, w: 10.0, h: 10.0 }))
}

# a gauge fills its share of the track and no less than a rounded end
expect List.map(Marks.gauge({ x: 0.0, y: 0.0, w: 60.0, h: 6.0 }, 0.5, Theme.gold_c), Marks.bounds) == [{ x: 0.0, y: 0.0, w: 60.0, h: 6.0 }, { x: 0.0, y: 0.0, w: 30.0, h: 6.0 }] and List.len(Marks.gauge({ x: 0.0, y: 0.0, w: 60.0, h: 6.0 }, 0.05, Theme.gold_c)) == 1

# the source guard finds a colour of a view's own, a numbered opacity, a
# raw draw call and a hand-built shape, and passes the type, a token
# opacity, a nested call and a comment
expect Marks.findings("V", "c = Color.white") != []
expect Marks.findings("V", "c = Color.from_hex_rgb(0x112233)") != []
expect Marks.findings("V", "c = Color.with_alpha(Theme.ink, 60)") != []
expect Marks.findings("V", "c = Color.with_alpha(Theme.sport_color(f), 210)") != []
expect Marks.findings("V", "frame.rectangle!({ x: 0.0 })") != []
expect Marks.findings("V", "frame.line!({ start: a })") != []
expect Marks.findings("V", "s = Tris({ points: [], color: c })") != []
expect Marks.findings("V", "s = Draw.filled(Theme.card)") != []
expect Marks.findings("V", "c : Color.Rgba\nd = Color.with_alpha(Theme.sport_color(f), Theme.a_mark)\n# Color.white and frame.circle!( in a comment\nMarks.draw!(frame, Marks.card(b))") == []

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
	bottom = (List.first(Marks.stack({ x: 0.0, y: 0.0, w: 10.0, h: 60.0 }, parts, Up))) ?? Tris({ points: [], color: Theme.ink })
	List.map(ps, |p| Marks.ends({ start: p.start, last: p.last })) == [{ near: 0.0, far: 2.0 }, { near: 2.0, far: 2.0 }, { near: 2.0, far: 4.0 }]
		and List.map(Marks.pieces([{ len: 10.0, color: Theme.ctl_c }]), |p| Marks.ends({ start: p.start, last: p.last })) == [{ near: 0.0, far: 4.0 }]
		and gaps == [Theme.stack_gap, Theme.stack_gap] and Theme.stack_gap == 2.0 and Theme.seg_r == 2.0 and Theme.bar_r == 4.0
		and (
			match bottom {
				Tris(t) => holds(t.points, { x: 0.0, y: 60.0 }) and holds(t.points, { x: 10.0, y: 60.0 })
			}
		)
}
