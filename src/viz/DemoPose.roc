# A frame of a lift's demo, worked out on the processor: the pose blended at
# a place on the path, the skin moved by its joints, normals from the moved
# triangles, and light and colour folded into one tint per skin point. Pure.
import DemoData

DemoPose :: [].{
	V3 : DemoData.V3
	Q : DemoData.Q
	M : DemoData.M
	Rgb : { r : U8, g : U8, b : U8 }
	Dq : { r : Q, d : Q }
	Posed : { mats : List(M), bar : V3 }

	loop = DemoData.loop
	origin = DemoData.origin

	# --- vectors and turns ------------------------------------------------------
	add : V3, V3 -> V3
	add = |p, q| { x: p.x + q.x, y: p.y + q.y, z: p.z + q.z }

	sub : V3, V3 -> V3
	sub = |p, q| { x: p.x - q.x, y: p.y - q.y, z: p.z - q.z }

	scale : V3, F32 -> V3
	scale = |p, s| { x: p.x * s, y: p.y * s, z: p.z * s }

	dot : V3, V3 -> F32
	dot = |p, q| p.x * q.x + p.y * q.y + p.z * q.z

	cross : V3, V3 -> V3
	cross = |p, q| { x: p.y * q.z - p.z * q.y, y: p.z * q.x - p.x * q.z, z: p.x * q.y - p.y * q.x }

	length : V3 -> F32
	length = |p| F32.sqrt(dot(p, p))

	normalize : V3 -> V3
	normalize = |p| {
		len = length(p)
		if (len > 0) scale(p, 1 / len) else p
	}

	qmul : Q, Q -> Q
	qmul = |p, q| {
		x: p.w * q.x + p.x * q.w + p.y * q.z - p.z * q.y,
		y: p.w * q.y + p.y * q.w + p.z * q.x - p.x * q.z,
		z: p.w * q.z + p.z * q.w + p.x * q.y - p.y * q.x,
		w: p.w * q.w - p.x * q.x - p.y * q.y - p.z * q.z,
	}

	conj : Q -> Q
	conj = |q| { x: -q.x, y: -q.y, z: -q.z, w: q.w }

	qscale : Q, F32 -> Q
	qscale = |q, s| { x: q.x * s, y: q.y * s, z: q.z * s, w: q.w * s }

	qlen : Q -> F32
	qlen = |q| F32.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)

	qnorm : Q -> Q
	qnorm = |q| {
		len = qlen(q)
		if (len > 0) qscale(q, 1 / len) else { x: 0, y: 0, z: 0, w: 1 }
	}

	# v turned by the unit quaternion q
	turn : Q, V3 -> V3
	turn = |q, v| {
		u = { x: q.x, y: q.y, z: q.z }
		t = scale(cross(u, v), 2)
		add(add(v, scale(t, q.w)), cross(u, t))
	}

	# The turn of a matrix's left 3x3 as a unit quaternion, from its largest
	# diagonal term, which keeps the square root away from zero.
	quat_of : M -> Q
	quat_of = |m| {
		tr = m.a + m.f + m.k
		q =
			if tr > 0 {
				s = 2 * F32.sqrt(tr + 1)
				{ w: s / 4, x: (m.j - m.g) / s, y: (m.c - m.i) / s, z: (m.e - m.b) / s }
			} else if m.a > m.f and m.a > m.k {
				s = 2 * F32.sqrt(1 + m.a - m.f - m.k)
				{ w: (m.j - m.g) / s, x: s / 4, y: (m.b + m.e) / s, z: (m.c + m.i) / s }
			} else if m.f > m.k {
				s = 2 * F32.sqrt(1 + m.f - m.a - m.k)
				{ w: (m.c - m.i) / s, x: (m.b + m.e) / s, y: s / 4, z: (m.g + m.j) / s }
			} else {
				s = 2 * F32.sqrt(1 + m.k - m.a - m.f)
				{ w: (m.e - m.b) / s, x: (m.c + m.i) / s, y: (m.g + m.j) / s, z: s / 4 }
			}
		qnorm(q)
	}

	matrix_of : Q, V3 -> M
	matrix_of = |q, t| {
		{ x, y, z, w } = q
		{
			a: 1 - 2 * (y * y + z * z),
			b: 2 * (x * y - w * z),
			c: 2 * (x * z + w * y),
			d: t.x,
			e: 2 * (x * y + w * z),
			f: 1 - 2 * (x * x + z * z),
			g: 2 * (y * z - w * x),
			h: t.y,
			i: 2 * (x * z - w * y),
			j: 2 * (y * z + w * x),
			k: 1 - 2 * (x * x + y * y),
			l: t.z,
		}
	}

	apply : M, V3 -> V3
	apply = |m, p| {
		x: m.a * p.x + m.b * p.y + m.c * p.z + m.d,
		y: m.e * p.x + m.f * p.y + m.g * p.z + m.h,
		z: m.i * p.x + m.j * p.y + m.k * p.z + m.l,
	}

	# the matrix's turn alone, for a normal
	apply_turn : M, V3 -> V3
	apply_turn = |m, p| {
		x: m.a * p.x + m.b * p.y + m.c * p.z,
		y: m.e * p.x + m.f * p.y + m.g * p.z,
		z: m.i * p.x + m.j * p.y + m.k * p.z,
	}

	# The turn a fraction t of the way from p to q, along the shorter arc.
	slerp : Q, Q, F32 -> Q
	slerp = |p, q0, t| {
		d0 = p.x * q0.x + p.y * q0.y + p.z * q0.z + p.w * q0.w
		q = if (d0 < 0) qscale(q0, -1) else q0
		cos_ang = F32.min(1, F32.abs(d0))
		if cos_ang > 0.9995 {
			qnorm({ x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y), z: p.z + t * (q.z - p.z), w: p.w + t * (q.w - p.w) })
		} else {
			ang = F32.acos(cos_ang)
			sin_ang = F32.sin(ang)
			wp = F32.sin((1 - t) * ang) / sin_ang
			wq = F32.sin(t * ang) / sin_ang
			{ x: wp * p.x + wq * q.x, y: wp * p.y + wq * q.y, z: wp * p.z + wq * q.z, w: wp * p.w + wq * q.w }
		}
	}

	lerp_m : M, M, F32 -> M
	lerp_m = |p, q, t| {
		mix = |u, v| u + t * (v - u)
		{ a: mix(p.a, q.a), b: mix(p.b, q.b), c: mix(p.c, q.c), d: mix(p.d, q.d), e: mix(p.e, q.e), f: mix(p.f, q.f), g: mix(p.g, q.g), h: mix(p.h, q.h), i: mix(p.i, q.i), j: mix(p.j, q.j), k: mix(p.k, q.k), l: mix(p.l, q.l) }
	}

	# Between two poses, a pivoted joint turns along the arc and its pivot
	# moves in a straight line, so the limb keeps its thickness; a plain mix
	# of the two matrices would shrink it.
	blend : M, M, F32, V3 -> M
	blend = |p, q, t, pivot|
		if t <= 0 {
			p
		} else if t >= 1 {
			q
		} else {
			r = slerp(quat_of(p), quat_of(q), t)
			from = apply(p, pivot)
			to = apply(q, pivot)
			at = add(from, scale(sub(to, from), t))
			matrix_of(r, sub(at, turn(r, pivot)))
		}

	zero_m : M
	zero_m = { a: 1, b: 0, c: 0, d: 0, e: 0, f: 1, g: 0, h: 0, i: 0, j: 0, k: 1, l: 0 }

	# --- the pose ----------------------------------------------------------------
	# The place on the path at a clip frame that may fall between frames. Past
	# the last frame the path carries on at its last step.
	depth_at : List(F32), F32 -> F32
	depth_at = |depth, frame| {
		n = List.len(depth)
		if n == 0 {
			0
		} else {
			i = frame.floor_to_u64_try().ok_or(0) % n
			t = frame - frame.floor_to_u64_try().ok_or(0).to_f32()
			now = List.get(depth, i).ok_or(0)
			next =
				if i + 1 < n {
					List.get(depth, i + 1).ok_or(now)
				} else {
					now + (now - List.get(depth, i - 1).ok_or(now))
				}
			F32.max(0, F32.min(1, now + t * (next - now)))
		}
	}

	pose : DemoData.Rig, DemoData.Form, F32 -> Posed
	pose = |rig, form, frame| {
		joints_n = List.len(rig.joints)
		x = depth_at(form.depth, frame) * (form.keys - 1).to_f32()
		key = x.floor_to_u64_try().ok_or(0).min(form.keys - 2)
		t = x - key.to_f32()
		mats = List.map_with_index(
			rig.joints,
			|jt, j| {
				p = List.get(form.poses, joints_n * key + j).ok_or(zero_m)
				q = List.get(form.poses, joints_n * (key + 1) + j).ok_or(zero_m)
				if (jt.pivoted) blend(p, q, t, jt.pivot) else lerp_m(p, q, t)
			},
		)
		bar_a = List.get(form.bar, key).ok_or(origin)
		bar_b = List.get(form.bar, key + 1).ok_or(bar_a)
		{ mats, bar: add(bar_a, scale(sub(bar_b, bar_a), t)) }
	}

	# --- the skin ------------------------------------------------------------------
	dual_of : M -> Dq
	dual_of = |m| {
		r = quat_of(m)
		{ r, d: qscale(qmul({ x: m.d, y: m.h, z: m.l, w: 0 }, r), 0.5) }
	}

	zero_q : Q
	zero_q = { x: 0, y: 0, z: 0, w: 0 }

	# Every skin point moved by its joints. A point of the arm blends its
	# joints' turns as dual quaternions, which keeps a twisting forearm round;
	# every other point adds up each joint's matrix times its pull.
	skin : DemoData.Rig, List(M) -> List(V3)
	skin = |rig, mats| {
		duals = List.map(mats, dual_of)
		infl = rig.infl
		List.map(rig.pts, |p| skin_point(infl, mats, duals, p))
	}

	skin_point : List(DemoData.Infl), List(M), List(Dq), DemoData.Pt -> V3
	skin_point = |infl, mats, duals, p|
		if p.arm {
			first = List.get(infl, p.start).ok_or(DemoData.zero_infl)
			pivot = List.get(duals, first.j).ok_or({ r: zero_q, d: zero_q }).r
			sum = loop(
				p.start,
				p.start + p.n,
				{ r: zero_q, d: zero_q },
				|st, c| {
					inf = List.get(infl, c).ok_or(DemoData.zero_infl)
					dq = List.get(duals, inf.j).ok_or({ r: zero_q, d: zero_q })
					# the same turn has two quaternions; take the one
					# nearer the point's first joint
					w = if (pivot.x * dq.r.x + pivot.y * dq.r.y + pivot.z * dq.r.z + pivot.w * dq.r.w < 0) -inf.w else inf.w
					{
						r: { x: st.r.x + w * dq.r.x, y: st.r.y + w * dq.r.y, z: st.r.z + w * dq.r.z, w: st.r.w + w * dq.r.w },
						d: { x: st.d.x + w * dq.d.x, y: st.d.y + w * dq.d.y, z: st.d.z + w * dq.d.z, w: st.d.w + w * dq.d.w },
					}
				},
			)
			len = qlen(sum.r)
			inv = if (len > 0) 1 / len else 1
			r = qscale(sum.r, inv)
			t = qmul(qscale(sum.d, 2 * inv), conj(r))
			add(turn(r, p.rest), { x: t.x, y: t.y, z: t.z })
		} else {
			loop(
				p.start,
				p.start + p.n,
				origin,
				|st, c| {
					inf = List.get(infl, c).ok_or(DemoData.zero_infl)
					m = List.get(mats, inf.j).ok_or(zero_m)
					{
						x: st.x + m.a * inf.x + m.b * inf.y + m.c * inf.z + m.d * inf.w,
						y: st.y + m.e * inf.x + m.f * inf.y + m.g * inf.z + m.h * inf.w,
						z: st.z + m.i * inf.x + m.j * inf.y + m.k * inf.z + m.l * inf.w,
					}
				},
			)
		}

	# Each triangle's normal, as long as twice its area.
	faces : DemoData.Rig, List(V3) -> List(V3)
	faces = |rig, pts| {
		tris = rig.tris
		List.map(
			tris,
			|t| {
				a = List.get(pts, t.a).ok_or(origin)
				b = List.get(pts, t.b).ok_or(origin)
				c = List.get(pts, t.c).ok_or(origin)
				cross(sub(b, a), sub(c, a))
			},
		)
	}

	# A point's normal: the sum of its triangles' normals, so a big
	# triangle counts more than a small one.
	normal_at : DemoData.Rig, List(V3), U64 -> V3
	normal_at = |rig, face_n, p| normal_in(rig.adj_at, rig.adj, face_n, p)

	# As `normal_at`, from the body's lists of each point's triangles.
	normal_in : List(U64), List(U64), List(V3), U64 -> V3
	normal_in = |adj_at, adj, face_n, p| {
		from = List.get(adj_at, p).ok_or(0)
		to = List.get(adj_at, p + 1).ok_or(from)
		normalize(loop(from, to, origin, |acc, k| add(acc, List.get(face_n, List.get(adj, k).ok_or(0)).ok_or(origin))))
	}

	# The body with every triangle wound as its neighbours are: a triangle
	# whose face points against the normals of its corners, each worked out
	# from all of that corner's triangles at `pts`, turns its corners round.
	# The window draws only the side of a triangle its winding faces, so one
	# wound against its neighbours shows as a hole. `flipped` counts them.
	# A triangle on the edge of a gap in the skin, one with a side no other
	# triangle shares, is drawn from behind as well, so the gap shows the
	# skin's inside rather than the stage; `edged` counts those.
	orient : DemoData.Rig, List(V3) -> { rig : DemoData.Rig, flipped : U64, edged : U64 }
	orient = |rig, pts| {
		face_n = faces(rig, pts)
		adj_at = rig.adj_at
		adj = rig.adj
		flips = List.map_with_index(
			rig.tris,
			|t, i| {
				f = List.get(face_n, i).ok_or(origin)
				around = add(add(normal_in(adj_at, adj, face_n, t.a), normal_in(adj_at, adj, face_n, t.b)), normal_in(adj_at, adj, face_n, t.c))
				dot(f, around) < 0
			},
		)
		indices0 = rig.indices
		indices = List.fold_with_index(
			flips,
			List.with_capacity(List.len(indices0)),
			|acc, flip, i| {
				at = |k| List.get(indices0, 3 * i + k).ok_or(0)
				if (flip) List.append(List.append(List.append(acc, at(0)), at(2)), at(1)) else List.append(List.append(List.append(acc, at(0)), at(1)), at(2))
			},
		)
		tris = List.map2(rig.tris, flips, |t, flip| if (flip) { a: t.a, b: t.c, c: t.b } else t)
		lone = lone_sides(tris)
		edged = List.keep_if(List.map_with_index(tris, |t, i| if (has_sorted(lone, side_key(t.a, t.b)) or has_sorted(lone, side_key(t.b, t.c)) or has_sorted(lone, side_key(t.c, t.a))) i else List.len(tris)), |i| i < List.len(tris))
		backs = List.fold(
			edged,
			List.with_capacity(3 * List.len(edged)),
			|acc, i| {
				at = |k| List.get(indices, 3 * i + k).ok_or(0)
				List.append(List.append(List.append(acc, at(0)), at(2)), at(1))
			},
		)
		{ rig: { ..rig, tris, indices: List.concat(indices, backs) }, flipped: List.len(List.keep_if(flips, |x| x)), edged: List.len(edged) }
	}

	# a side of a triangle, the same whichever way it is walked
	side_key : U64, U64 -> U64
	side_key = |a, b| if (a < b) a * 1048576 + b else b * 1048576 + a

	# whether a sorted list holds k, by halving
	has_sorted : List(U64), U64 -> Bool
	has_sorted = |l, k| {
		find = |lo, hi| if (lo >= hi) Bool.False else {
			mid = (lo + hi) // 2
			v = List.get(l, mid).ok_or(0)
			if (v == k) Bool.True else if (v < k) find(mid + 1, hi) else find(lo, mid)
		}
		find(0, List.len(l))
	}

	# The sides only one triangle has, sorted.
	lone_sides : List(DemoData.Tri) -> List(U64)
	lone_sides = |tris| {
		sides = DemoData.sort_u64(List.fold(tris, List.with_capacity(3 * List.len(tris)), |acc, t| List.append(List.append(List.append(acc, side_key(t.a, t.b)), side_key(t.b, t.c)), side_key(t.c, t.a))))
		runs = List.fold(sides, { last: 0, n: 0, out: [] }, |st, k| if (st.n > 0 and k == st.last) { ..st, n: st.n + 1 } else { last: k, n: 1, out: if (st.n == 1) List.append(st.out, st.last) else st.out })
		if (runs.n == 1) List.append(runs.out, runs.last) else runs.out
	}

	# --- light and colour --------------------------------------------------------------
	# The lights stand where the clip's own view looks from, so the side the
	# demo shows first is lit: a broad light above the eye and to its left,
	# a weaker one from the right, a rim from behind, and the sky above.
	Lights : { key : V3, fill : V3, rim : V3 }

	lights_for : V3 -> Lights
	lights_for = |from| {
		eye = normalize({ x: from.x, y: 0, z: from.z })
		side = normalize(cross({ x: 0, y: 1, z: 0 }, eye))
		{
			key: normalize(add(add(scale(eye, 0.8), scale(side, -0.6)), { x: 0, y: 1.1, z: 0 })),
			fill: normalize(add(add(scale(eye, 0.6), scale(side, 0.8)), { x: 0, y: 0.2, z: 0 })),
			rim: normalize(add(scale(eye, -1), { x: 0, y: 0.5, z: 0 })),
		}
	}

	# light on a surface with normal n, 0 to 1, with the gamma of a screen
	light : Lights, V3 -> F32
	light = |ls, n| {
		sky = 0.20 + 0.14 * (0.5 + 0.5 * n.y)
		lit = sky + 0.56 * F32.max(0, dot(n, ls.key)) + 0.2 * F32.max(0, dot(n, ls.fill)) + 0.16 * F32.max(0, dot(n, ls.rim))
		F32.sqrt(F32.min(1, lit))
	}

	# What paints the body: each point's share of the muscle colour and of
	# the mark colour, 0 to 1, and the colours the caller chose: the
	# figure's own tint, how bright the light is, the muscle and mark
	# colours, and how much of each a full share takes.
	Paint : {
		muscle : List(F32),
		mark : List(F32),
		figure : Rgb,
		light : F32,
		accent : Rgb,
		accent_strength : F32,
		marker : Rgb,
		marker_strength : F32,
	}

	to_u8 : F32 -> U8
	to_u8 = |v| F32.max(0, F32.min(255, v + 0.5)).floor_to_u64_try().ok_or(0).to_u8_wrap()

	# the tint of every skin point: its light times its colour
	tints : DemoData.Rig, List(V3), Lights, Paint -> List(Rgb)
	tints = |rig, pts, ls, paint| {
		face_n = faces(rig, pts)
		fr = paint.figure.r.to_f32()
		fg = paint.figure.g.to_f32()
		fb = paint.figure.b.to_f32()
		ar = paint.accent.r.to_f32()
		ag = paint.accent.g.to_f32()
		ab = paint.accent.b.to_f32()
		mr = paint.marker.r.to_f32()
		mg = paint.marker.g.to_f32()
		mb = paint.marker.b.to_f32()
		adj_at = rig.adj_at
		adj = rig.adj
		muscle = paint.muscle
		mark = paint.mark
		bright = paint.light
		take_m = paint.accent_strength
		take_k = paint.marker_strength
		List.map_with_index(
			pts,
			|_, p| {
				lit = bright * light(ls, normal_in(adj_at, adj, face_n, p))
				m = take_m * List.get(muscle, p).ok_or(0)
				k = take_k * List.get(mark, p).ok_or(0)
				r = (fr + m * (ar - fr)) * (1 - k) + k * mr
				g = (fg + m * (ag - fg)) * (1 - k) + k * mg
				b = (fb + m * (ab - fb)) * (1 - k) + k * mb
				{ r: to_u8(r * lit), g: to_u8(g * lit), b: to_u8(b * lit) }
			},
		)
	}

	# Each point's share of the muscle colour: the largest share of the
	# muscles its triangles belong to, then softened over its neighbours so a
	# muscle's edge fades. `shares` is in the clip's muscle order; a share
	# outside 0 to 1 is held to it, and a working muscle takes at least a
	# quarter of the colour, so a small share still shows.
	# a share as colour: none for no share, a quarter and up for any other
	visible : F32 -> F32
	visible = |s| if (s <= 0) 0 else 0.25 + 0.75 * F32.min(1, s)

	muscle_paint : DemoData.Rig, List(U8), List(F32) -> List(F32)
	muscle_paint = |rig, groups, shares| {
		tri_share = List.map(groups, |g| if (g == 0) 0 else visible(List.get(shares, g.to_u64() - 1).ok_or(0)))
		start = List.map_with_index(
			rig.pts,
			|_, p| {
				from = List.get(rig.adj_at, p).ok_or(0)
				to = List.get(rig.adj_at, p + 1).ok_or(from)
				loop(from, to, 0, |acc, k| F32.max(acc, List.get(tri_share, List.get(rig.adj, k).ok_or(0)).ok_or(0)))
			},
		)
		soften(rig, soften(rig, soften(rig, start)))
	}

	# one step of averaging each point with its triangles' points
	soften : DemoData.Rig, List(F32) -> List(F32)
	soften = |rig, v| {
		tri_mean = List.map(rig.tris, |t| (List.get(v, t.a).ok_or(0) + List.get(v, t.b).ok_or(0) + List.get(v, t.c).ok_or(0)) / 3)
		List.map_with_index(
			v,
			|own, p| {
				from = List.get(rig.adj_at, p).ok_or(0)
				to = List.get(rig.adj_at, p + 1).ok_or(from)
				if to == from {
					own
				} else {
					sum = loop(from, to, 0, |acc, k| acc + List.get(tri_mean, List.get(rig.adj, k).ok_or(0)).ok_or(0))
					0.5 * own + 0.5 * sum / (to - from).to_f32()
				}
			},
		)
	}

	# The mark of a region: full within half its radius of the middle of the
	# region on either side, fading to nothing at one and a half radii.
	mark_paint : List(V3), DemoData.Region, F32 -> List(F32)
	mark_paint = |pts, region, radius| {
		middle = |ids| {
			s = List.fold(ids, { p: origin, n: 0.U64 }, |acc, i| { p: add(acc.p, List.get(pts, i).ok_or(origin)), n: acc.n + 1 })
			if (s.n == 0) Err(Empty) else Ok(scale(s.p, 1 / s.n.to_f32()))
		}
		mids = List.keep_oks([region.left, region.right], middle)
		r = if (radius > 0) radius else 0.1
		List.map(
			pts,
			|p| {
				d = List.fold(mids, 1000, |acc, m| F32.min(acc, length(sub(p, m))))
				x = F32.max(0, F32.min(1, (1.5 * r - d) / r))
				x * x * (3 - 2 * x)
			},
		)
	}

	# --- equipment ---------------------------------------------------------------------
	# Each point of a piece of equipment, placed and lit: `place` moves a
	# point, `turn_n` turns a normal. A group the file gives no colour takes
	# `plain`; `bright` is how bright the light is.
	kit_points : DemoData.Kit, Lights, { plain : Rgb, bright : F32 }, (V3 -> V3), (V3 -> V3) -> List({ at : V3, tint : Rgb })
	kit_points = |kit, ls, shade, place, turn_n| {
		colours = kit.colours
		group = kit.group
		nrm = kit.nrm
		plain = shade.plain
		bright = shade.bright
		List.map_with_index(
			kit.pos,
			|p, v| {
				lit = bright * light(ls, normalize(turn_n(List.get(nrm, v).ok_or(origin))))
				tint =
					match List.get(colours, List.get(group, v).ok_or(0).to_u64()) {
						Ok(colour) => {
							part = |shift| to_u8(((colour // shift) % 256).to_f32() * lit)
							{ r: part(65536), g: part(256), b: part(1) }
						}
						Err(_) => { r: to_u8(plain.r.to_f32() * lit), g: to_u8(plain.g.to_f32() * lit), b: to_u8(plain.b.to_f32() * lit) }
					}
				{ at: place(p), tint }
			},
		)
	}
}
