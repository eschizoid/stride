Bands :: [].{
	# ── filling a polygon by bands (pure) ──────────────────────────────────
	# The window fills triangles only, so a lake, a park or an ocean arrives
	# here as rings and leaves as triangles. The rings are cut at every
	# height a corner stands at, so within a band between two such heights
	# no edge begins, ends or bends; in a valid tile polygon edges meet only
	# at corners, so within a band they never cross either, and their order
	# across the band is the order of their middles. Read from the left, the
	# first and second edges bound filled ground, the third and fourth, and
	# so on (the even-odd rule), which fills an outline less its holes with
	# nothing to bridge, and stays right on rings that touch one another at
	# a corner. A pair of edges that carries on from one band to the next is
	# one trapezoid, so a long coast or a straight park edge is cut only
	# where another edge starts or ends between them.
	#
	# Points are whole tile units, and a ring needs no orientation: rings run
	# either way, outlines and holes alike.

	P : { x : I64, y : I64 }

	# twice the signed area of a ring: positive clockwise with y down
	area2 : List(P) -> I64
	area2 = |ring| {
		n = List.len(ring)
		var $s = 0
		var $i = 0
		while $i < n {
			a = List.get(ring, $i) ?? { x: 0, y: 0 }
			b = List.get(ring, ($i + 1) % n) ?? { x: 0, y: 0 }
			$s = $s + a.x * b.y - b.x * a.y
			$i = $i + 1
		}
		$s
	}

	# an edge from its upper end (y0) to its lower end (y1), never level
	Edge : { x0 : F64, y0 : F64, x1 : F64, y1 : F64 }

	edges_of : List(List(P)) -> List(Edge)
	edges_of = |rings|
		List.join(
			List.map(
				rings,
				|ring| {
					n = List.len(ring)
					List.keep_oks(
						List.map_with_index(ring, |a, i| { a, b: List.get(ring, (i + 1) % n) ?? a }),
						|e|
							if e.a.y == e.b.y {
								Err(Level)
							} else if e.a.y < e.b.y {
								Ok({ x0: I64.to_f64(e.a.x), y0: I64.to_f64(e.a.y), x1: I64.to_f64(e.b.x), y1: I64.to_f64(e.b.y) })
							} else {
								Ok({ x0: I64.to_f64(e.b.x), y0: I64.to_f64(e.b.y), x1: I64.to_f64(e.a.x), y1: I64.to_f64(e.a.y) })
							},
					)
				},
			),
		)

	x_at : Edge, F64 -> F64
	x_at = |e, y| e.x0 + (y - e.y0) * (e.x1 - e.x0) / (e.y1 - e.y0)

	Pt : { x : F32, y : F32 }

	# The triangles that fill the rings by the even-odd rule, three points
	# each, every one wound the way the window's triangle fill keeps them
	# (counter-clockwise as drawn with y down).
	fill : List(List(P)) -> List(Pt)
	fill = |rings| {
		es = List.sort_with(edges_of(rings), |a, b| if (a.y0 < b.y0) Before else if (a.y0 > b.y0) After else Same)
		n = List.len(es)
		ys = List.fold(
			List.sort_with(List.join(List.map(es, |e| [e.y0, e.y1])), |a, b| if (a < b) Before else if (a > b) After else Same),
			[],
			|acc, y| if (List.last(acc) == Ok(y)) acc else List.append(acc, y),
		)
		edge = |i| List.get(es, i) ?? { x0: 0.0, y0: 0.0, x1: 0.0, y1: 1.0 }
		var $active = []
		var $next = 0
		# the trapezoid open on each left edge: its right edge (-1 for none)
		# and the height it opened at
		var $right = List.repeat(-1, n)
		var $top = List.repeat(0.0, n)
		var $lefts = []
		var $out = []
		var $b = 0
		nb = List.len(ys)
		while $b + 1 < nb {
			y0 = List.get(ys, $b) ?? 0.0
			y1 = List.get(ys, $b + 1) ?? 0.0
			mid = (y0 + y1) / 2.0
			# the edges the band crosses, in order across it: those that end at
			# y0 leave, and those that start there join where their middles fall
			kept = List.keep_if($active, |i| (edge(i)).y1 > y0)
			var $joined = kept
			while $next < n and (edge($next)).y0 <= y0 {
				xm = x_at(edge($next), mid)
				at = (List.find_first_index($joined, |i| x_at(edge(i), mid) > xm)) ?? List.len($joined)
				$joined = List.concat(List.append(List.take_first($joined, at), $next), List.drop_first($joined, at))
				$next = $next + 1
			}
			$active = $joined
			pairs = List.keep_oks(
				List.chunks_of($active, 2),
				|c|
					match c {
						[l, r] => Ok({ l, r })
						_ => Err(Odd)
					},
			)
			# a trapezoid whose pair does not carry on closes at y0
			for l in $lefts {
				r = List.get($right, l) ?? -1
				goes = List.any(pairs, |p| p.l == l and U64.to_i64_wrap(p.r) == r)
				if !goes and r >= 0 {
					$out = List.concat($out, trapezoid(edge(l), edge(I64.to_u64_wrap(r)), List.get($top, l) ?? y0, y0))
					$right = List.set($right, l, -1) ?? $right
				}
			}
			for p in pairs {
				if (List.get($right, p.l) ?? -1) != U64.to_i64_wrap(p.r) {
					$right = List.set($right, p.l, U64.to_i64_wrap(p.r)) ?? $right
					$top = List.set($top, p.l, y0) ?? $top
				}
			}
			$lefts = List.map(pairs, |p| p.l)
			$b = $b + 1
		}
		last = (List.last(ys)) ?? 0.0
		for l in $lefts {
			r = List.get($right, l) ?? -1
			if r >= 0 {
				$out = List.concat($out, trapezoid(edge(l), edge(I64.to_u64_wrap(r)), List.get($top, l) ?? last, last))
			}
		}
		$out
	}

	# the trapezoid between a left and a right edge from height ya down to
	# yb, as two triangles, a triangle with no area left out
	trapezoid : Edge, Edge, F64, F64 -> List(Pt)
	trapezoid = |l, r, ya, yb| {
		pt = |x, y| { x: F64.to_f32_wrap(x), y: F64.to_f32_wrap(y) }
		tl = pt(x_at(l, ya), ya)
		tr = pt(x_at(r, ya), ya)
		bl = pt(x_at(l, yb), yb)
		br = pt(x_at(r, yb), yb)
		List.concat(if (br.x > bl.x) [tl, bl, br] else [], if (tr.x > tl.x) [tl, br, tr] else [])
	}

	# twice the signed area of a triangle list, positive for the window's
	# winding, for the expects
	area_of : List(Pt) -> F64
	area_of = |ts|
		List.fold(
			List.chunks_of(ts, 3),
			0.0,
			|s, t|
				match t {
					[a, b, c] => s - F32.to_f64((b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y))
					_ => s
				},
		)
}

square : List(Bands.P)
square = [{ x: 0, y: 0 }, { x: 10, y: 0 }, { x: 10, y: 10 }, { x: 0, y: 10 }]

reversed : List(Bands.P) -> List(Bands.P)
reversed = |ring| List.fold(ring, [], |acc, p| List.prepend(acc, p))

# the area a fill must cover: each ring's area, outlines less holes
want : List(List(Bands.P)) -> F64
want = |rings| I64.to_f64(List.fold(rings, 0, |s, r| s + (Bands.area2(r)).abs())) - 2.0 * I64.to_f64(List.fold(List.drop_first(rings, 1), 0, |s, r| s + (Bands.area2(r)).abs()))

wound : List(Bands.Pt) -> Bool
wound = |ts|
	List.all(
		List.chunks_of(ts, 3),
		|t|
			match t {
				[a, b, c] => (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y) < 0.0
				_ => Bool.False
			},
	)

# a square drawn clockwise with y down has positive twice-area, and its
# reverse negative
expect Bands.area2(square) == 200 and Bands.area2(reversed(square)) == -200

# a square fills with two triangles covering it exactly, wound the window's
# way, whichever way the square was given
expect {
	a = Bands.fill([square])
	b = Bands.fill([reversed(square)])
	List.len(a) == 6 and Bands.area_of(a) == 200.0 and Bands.area_of(b) == 200.0 and wound(a) and wound(b)
}

# a concave L and a square with a square hole fill exactly their area, and
# nothing covers the hole's centre
expect {
	l = [{ x: 0, y: 0 }, { x: 20, y: 0 }, { x: 20, y: 10 }, { x: 10, y: 10 }, { x: 10, y: 20 }, { x: 0, y: 20 }]
	outer = [{ x: 0, y: 0 }, { x: 30, y: 0 }, { x: 30, y: 30 }, { x: 0, y: 30 }]
	hole = [{ x: 10, y: 10 }, { x: 20, y: 10 }, { x: 20, y: 20 }, { x: 10, y: 20 }]
	t = Bands.fill([outer, reversed(hole)])
	covers = List.any(
		List.chunks_of(t, 3),
		|tri|
			match tri {
				[a, b, c] => {
					cr = |p, q| (q.x - p.x) * (15.0 - p.y) - (q.y - p.y) * (15.0 - p.x)
					(cr(a, b) < 0.0 and cr(b, c) < 0.0 and cr(c, a) < 0.0) or (cr(a, b) > 0.0 and cr(b, c) > 0.0 and cr(c, a) > 0.0)
				}
				_ => Bool.False
			},
	)
	Bands.area_of(Bands.fill([l])) == 600.0 and Bands.area_of(t) == 1800.0 - 200.0 and !covers and wound(t)
}

# Islands bridged into an ocean, touching at corners: an outline with two
# holes that touch each other at a corner and a third that touches the
# outline, the shape a coast simplified at a wide zoom takes, fills its
# outline less its holes.
expect {
	outer = [{ x: 0, y: 0 }, { x: 100, y: 0 }, { x: 100, y: 60 }, { x: 0, y: 60 }]
	h1 = [{ x: 10, y: 10 }, { x: 30, y: 10 }, { x: 30, y: 30 }, { x: 10, y: 30 }]
	h2 = [{ x: 30, y: 30 }, { x: 50, y: 30 }, { x: 50, y: 50 }, { x: 30, y: 50 }]
	h3 = [{ x: 80, y: 0 }, { x: 90, y: 20 }, { x: 70, y: 20 }]
	rings = [outer, h1, h2, h3]
	Bands.area_of(Bands.fill(rings)) == want(rings)
}

# An outline that touches itself at one corner, two squares meeting at a
# point, fills both squares.
expect {
	bow = [{ x: 0, y: 0 }, { x: 10, y: 0 }, { x: 10, y: 10 }, { x: 20, y: 10 }, { x: 20, y: 20 }, { x: 10, y: 20 }, { x: 10, y: 10 }, { x: 0, y: 10 }]
	Bands.area_of(Bands.fill([bow])) == 400.0
}

# A square with a hole that touches its edge and a second hole beside it,
# a polygon an ear clipper that bridges each hole to its outline leaves a
# third uncovered, fills the outline less both holes.
expect {
	o = [{ x: 0, y: 0 }, { x: 20, y: 0 }, { x: 20, y: 20 }, { x: 0, y: 20 }]
	touching = [{ x: 10, y: 0 }, { x: 15, y: 10 }, { x: 5, y: 10 }]
	beside = [{ x: 2, y: 12 }, { x: 6, y: 12 }, { x: 6, y: 16 }, { x: 2, y: 16 }]
	t = Bands.fill([o, touching, beside])
	Bands.area_of(t) == 800.0 - 100.0 - 32.0 and wound(t)
}

# A pair of edges that carries on through many bands is one trapezoid: a
# rectangle beside a ring whose corners cut the rectangle's height into
# six bands still fills with its own two triangles, so a long coast is cut
# only where an edge between its sides starts or ends.
expect {
	rect = [{ x: 0, y: 0 }, { x: 10, y: 0 }, { x: 10, y: 100 }, { x: 0, y: 100 }]
	zig = [{ x: 50, y: 10 }, { x: 60, y: 10 }, { x: 55, y: 20 }, { x: 60, y: 30 }, { x: 55, y: 40 }, { x: 60, y: 50 }, { x: 50, y: 50 }]
	both = Bands.fill([rect, zig])
	alone = Bands.fill([zig])
	List.len(both) == List.len(alone) + 6 and Bands.area_of(both) == I64.to_f64(Bands.area2(rect) + Bands.area2(zig))
}
