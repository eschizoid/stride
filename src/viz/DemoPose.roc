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
	# a pose: each joint's matrix, the bar, and the two poses it lies
	# between (`key` and the next, a fraction `t` of the way)
	Posed : { mats : List(M), bar : V3, key : U64, t : F32 }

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
	matrix_of = DemoData.matrix_of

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
		{ mats, bar: add(bar_a, scale(sub(bar_b, bar_a), t)), key, t }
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

	# --- light and colour --------------------------------------------------------------
	# The key and the fill stand where the clip's own view looks from, so the
	# side the demo shows first is lit: a broad light above that eye and to
	# its left, and a weaker one from its right. The rim stands behind the
	# body as the camera sees it, above, and the camera's own direction
	# (`eye`, from the body toward the camera) says where the outline is;
	# `edge` is how bright the rim is, 1 in full.
	Lights : { key : V3, fill : V3, rim : V3, eye : V3, edge : F32 }

	lights_for : V3, V3, F32 -> Lights
	lights_for = |from, seen, edge| {
		front = normalize({ x: from.x, y: 0, z: from.z })
		side = normalize(cross({ x: 0, y: 1, z: 0 }, front))
		eye = normalize(seen)
		{
			key: normalize(add(add(scale(front, 0.8), scale(side, -0.6)), { x: 0, y: 1.1, z: 0 })),
			fill: normalize(add(add(scale(front, 0.6), scale(side, 0.8)), { x: 0, y: 0.2, z: 0 })),
			rim: normalize(add(scale(eye, -1), { x: 0, y: 0.7, z: 0 })),
			eye,
			edge,
		}
	}

	# Light on a surface with normal n, 0 to 1, with the gamma of a screen.
	# The key wraps past the line where a surface turns from it and falls
	# off squared, so a round form shades softly into its dark side; the sky
	# lights what faces up a little more than what faces down; the rim
	# brightens a surface as it turns away from the camera, most where it
	# also faces the light behind, so the outline stands off the ground.
	light : Lights, V3 -> F32
	light = |ls, n| {
		sky = sky_base + sky_base * (0.5 + 0.5 * n.y)
		k = key_share(dot(n, ls.key))
		f = F32.max(0, (dot(n, ls.fill) + 0.3) / 1.3)
		away = 1 - F32.max(0, F32.min(1, dot(n, ls.eye)))
		rim = away * away * away * (0.5 + 0.5 * F32.max(0, dot(n, ls.rim)))
		lit = sky + key_strength * k + fill_strength * f + ls.edge * rim_strength * rim
		F32.sqrt(F32.min(1, lit))
	}

	# The key's share on a surface whose normal meets it at cosine d: full
	# facing it, wrapping `key_wrap` past the terminator, and falling off
	# squared on the way.
	key_share : F32 -> F32
	key_share = |d| {
		w = F32.max(0, (d + key_wrap) / (1 + key_wrap))
		w * w
	}

	# how far past its terminator the key reaches, as a cosine: a half is a
	# third of a right angle
	key_wrap : F32
	key_wrap = 0.5

	key_strength : F32
	key_strength = 0.66

	fill_strength : F32
	fill_strength = 0.12

	rim_strength : F32
	rim_strength = 1.0

	# the sky's light on a surface facing down; one facing up takes twice it
	sky_base : F32
	sky_base = 0.10

	# the share of the shade a mistake's mark lifts away, where it is whole
	mark_glow : F32
	mark_glow = 0.8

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
				shaded = bright * light(ls, normal_in(adj_at, adj, face_n, p))
				m = take_m * List.get(muscle, p).ok_or(0)
				k = take_k * List.get(mark, p).ok_or(0)
				r = (fr + m * (ar - fr)) * (1 - k) + k * mr
				g = (fg + m * (ag - fg)) * (1 - k) + k * mg
				b = (fb + m * (ab - fb)) * (1 - k) + k * mb
				# the mark keeps most of its colour on its dark side, so it reads whole
				lit = shaded + k * mark_glow * (1 - shaded)
				{ r: to_u8(r * lit), g: to_u8(g * lit), b: to_u8(b * lit) }
			},
		)
	}

	# Each point's share of the muscle colour: the largest share of the
	# muscles its triangles belong to, then softened over its neighbours so a
	# muscle's edge fades. `shares` is in the clip's muscle order; a share
	# outside 0 to 1 is held to it, and a working muscle takes at least six
	# tenths of the colour, so a small share still shows.
	# a share as colour: none for no share, six tenths and up for any other
	visible : F32 -> F32
	visible = |s| if (s <= 0) 0 else 0.6 + 0.4 * F32.min(1, s)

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
	# 0, 1, ..., n - 1
	upto : U64 -> List(U64)
	upto = |n| loop(0, n, List.with_capacity(n), |acc, i| List.append(acc, i))

	# How equipment is coloured and lit: the colour of plates, pads and
	# frames, the colour of handles and bars, how bright the light on them
	# is, the colour a highlight runs to, and the least light a face keeps on
	# its dark side, so no piece sinks into the ground behind it.
	KitShade : { plate : Rgb, handle : Rgb, bright : F32, shine : Rgb, least : F32 }

	# a colour from a file, as its brightness to the eye, 0 to 1
	luma_of : U64 -> F32
	luma_of = |colour| {
		r = ((colour // 65536) % 256).to_f32()
		g = ((colour // 256) % 256).to_f32()
		b = (colour % 256).to_f32()
		(0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
	}

	# A colour from a file read as a role: a dark one (a plate, a pad) or the
	# piece's largest group of triangles (its frame) takes the plate colour,
	# every other (a handle, a bar, a pin) the handle colour.
	role_colour : U64, Bool, KitShade -> Rgb
	role_colour = |colour, largest, shade| if (largest or luma_of(colour) < 0.35) shade.plate else shade.handle

	# What a piece is made of, read from its colour and where it goes: a
	# light colour other than the piece's largest group is bare metal (a
	# bar, a handle, a pin); on a weight that moves with the body (a bar's
	# plates, a dumbbell's heads) the rest is rubber; on a machine the
	# largest group is its painted frame and a dark one its padding.
	Material : [Metal, Painted, Rubber, Padded]

	material_of : U64, Bool, Bool -> Material
	material_of = |colour, largest, free|
		if !(largest or luma_of(colour) < 0.35) {
			Metal
		} else if free {
			Rubber
		} else if largest {
			Painted
		} else {
			Padded
		}

	# A colour lit as its material answers the light, on a surface with
	# normal n. Bare metal mirrors the room, brighter where it reflects the
	# sky above than the floor below, with a small sharp highlight; painted
	# metal has a broader, weaker highlight, padding a low sheen, and rubber
	# none, a little darker. Every face keeps at least `least` of the light.
	lit_as : Material, Rgb, Lights, KitShade, V3 -> Rgb
	lit_as = |m, c, ls, shade, n| {
		diffuse = F32.max(shade.least, shade.bright * light(ls, n))
		nh = F32.max(0, dot(n, normalize(add(ls.key, ls.eye))))
		n2 = nh * nh
		n4 = n2 * n2
		n16 = n4 * n4 * n4 * n4
		(base, spec) =
			match m {
				Metal => {
					# the height of the camera's view reflected off the surface
					up = 2 * dot(n, ls.eye) * n.y - ls.eye.y
					sky = 0.5 + 0.5 * F32.max(-1, F32.min(1, up))
					(diffuse * (metal_low + metal_span * sky), metal_shine * n16 * n16)
				}
				Painted => (diffuse, painted_shine * n16)
				Padded => (diffuse, padded_shine * n4)
				Rubber => (diffuse * rubber_dark, 0)
			}
		r = c.r.to_f32() * base
		g = c.g.to_f32() * base
		b = c.b.to_f32() * base
		{ r: to_u8(r + spec * (shade.shine.r.to_f32() - r)), g: to_u8(g + spec * (shade.shine.g.to_f32() - g)), b: to_u8(b + spec * (shade.shine.b.to_f32() - b)) }
	}

	# bare metal's light reflecting the floor, and what reflecting the sky adds
	metal_low : F32
	metal_low = 0.55

	metal_span : F32
	metal_span = 0.6

	# how far each highlight runs to the shine colour at its middle
	metal_shine : F32
	metal_shine = 0.75

	painted_shine : F32
	painted_shine = 0.25

	padded_shine : F32
	padded_shine = 0.1

	# rubber's share of the light a painted face takes
	rubber_dark : F32
	rubber_dark = 0.9

	# Each point of a piece of equipment, placed and lit: `place` moves a
	# point, `turn_n` turns a normal; `free` is a weight that moves with the
	# body rather than a machine.
	kit_points : DemoData.Kit, Lights, KitShade, Bool, (V3 -> V3), (V3 -> V3) -> List({ at : V3, tint : Rgb })
	kit_points = |kit, ls, shade, free, place, turn_n| {
		group = kit.group
		nrm = kit.nrm
		biggest = List.fold_with_index(kit.counts, { n: 0, at: 0 }, |m, c, i| if (c > m.n) { n: c, at: i } else m).at
		var $roles = []
		var $made = []
		var $i = 0
		for c in kit.colours {
			$roles = List.append($roles, role_colour(c, $i == biggest, shade))
			$made = List.append($made, material_of(c, $i == biggest, free))
			$i = $i + 1
		}
		roles = $roles
		made = $made
		List.map_with_index(
			kit.pos,
			|p, v| {
				g = List.get(group, v).ok_or(0).to_u64()
				colour = List.get(roles, g).ok_or(shade.handle)
				m = List.get(made, g).ok_or(Metal)
				{ at: place(p), tint: lit_as(m, colour, ls, shade, normalize(turn_n(List.get(nrm, v).ok_or(origin)))) }
			},
		)
	}

	# A simple shape between ends a and b: a cylinder or a box `width` by
	# `depth` across, or a ball `width` across at their middle, lit, in its
	# role's colour.
	part_mesh : DemoData.Part, V3, V3, Lights, KitShade -> { verts : List({ at : V3, tint : Rgb }), indices : List(U32) }
	part_mesh = |part, a, b, ls, shade| {
		colour = role_colour(part.colour, Bool.False, shade)
		# a dark shape is a painted part of the frame, a light one bare metal
		made = if (luma_of(part.colour) < 0.35) Painted else Metal
		axis0 = sub(b, a)
		long = length(axis0)
		dn = if (long > 0.000001) scale(axis0, 1 / long) else { x: 0, y: 1, z: 0 }
		helper = if (F32.abs(dn.y) < 0.9) { x: 0, y: 1, z: 0 } else { x: 1, y: 0, z: 0 }
		u = normalize(cross(dn, helper))
		v = cross(dn, u)
		hw = part.width / 2
		hd = part.depth / 2
		vert = |at, n| { at, tint: lit_as(made, colour, ls, shade, normalize(n)) }
		sides = 12
		match part.shape {
			Cylinder => {
				ring = |base, k| {
					ang = 2 * 3.14159265 * k.to_f32() / sides.to_f32()
					out = add(scale(u, F32.cos(ang)), scale(v, F32.sin(ang)))
					{ at: add(base, add(scale(u, F32.cos(ang) * hw), scale(v, F32.sin(ang) * hd))), n: out }
				}
				side = List.join(List.map(upto(sides), |k| [vert(ring(a, k).at, ring(a, k).n), vert(ring(b, k).at, ring(b, k).n)]))
				cap = |base, n| List.prepend(List.map(upto(sides), |k| vert(ring(base, k).at, n)), vert(base, n))
				verts = List.join([side, cap(a, scale(dn, -1)), cap(b, dn)])
				s = sides.to_u32_wrap()
				side_i = List.join(
					List.map(
						upto(sides),
						|k0| {
							k = k0.to_u32_wrap()
							k1 = (k + 1) % s
							[2 * k, 2 * k1, 2 * k + 1, 2 * k + 1, 2 * k1, 2 * k1 + 1]
						},
					),
				)
				cap_i = |start, flip| List.join(
					List.map(
						upto(sides),
						|k0| {
							k = k0.to_u32_wrap()
							k1 = (k + 1) % s
							if (flip) [start, start + 1 + k1, start + 1 + k] else [start, start + 1 + k, start + 1 + k1]
						},
					),
				)
				{ verts, indices: List.join([side_i, cap_i(2 * s, Bool.True), cap_i(2 * s + s + 1, Bool.False)]) }
			}
			Box => {
				corner = |su, sv, end| add(add(end, scale(u, su * hw)), scale(v, sv * hd))
				face = |n, p0, p1, p2, p3| [vert(p0, n), vert(p1, n), vert(p2, n), vert(p3, n)]
				verts = List.join([
					face(u, corner(1, -1, a), corner(1, -1, b), corner(1, 1, b), corner(1, 1, a)),
					face(scale(u, -1), corner(-1, 1, a), corner(-1, 1, b), corner(-1, -1, b), corner(-1, -1, a)),
					face(v, corner(1, 1, a), corner(1, 1, b), corner(-1, 1, b), corner(-1, 1, a)),
					face(scale(v, -1), corner(-1, -1, a), corner(-1, -1, b), corner(1, -1, b), corner(1, -1, a)),
					face(dn, corner(-1, -1, b), corner(-1, 1, b), corner(1, 1, b), corner(1, -1, b)),
					face(scale(dn, -1), corner(1, -1, a), corner(1, 1, a), corner(-1, 1, a), corner(-1, -1, a)),
				])
				indices = List.join(
					List.map(
						upto(6),
						|f0| {
							f = 4 * f0.to_u32_wrap()
							[f, f + 1, f + 2, f, f + 2, f + 3]
						},
					),
				)
				{ verts, indices }
			}
			Ball => {
				mid = scale(add(a, b), 0.5)
				rows = 6
				point = |i, k| {
					lat = 3.14159265 * i.to_f32() / rows.to_f32() - 3.14159265 / 2
					lon = 2 * 3.14159265 * k.to_f32() / sides.to_f32()
					n = add(scale(dn, F32.sin(lat)), scale(add(scale(u, F32.cos(lon)), scale(v, F32.sin(lon))), F32.cos(lat)))
					vert(add(mid, scale(n, hw)), n)
				}
				verts = List.join(List.map(upto(rows + 1), |i| List.map(upto(sides + 1), |k| point(i, k))))
				w = (sides + 1).to_u32_wrap()
				indices = List.join(
					List.map(
						upto(rows),
						|i0| List.join(
							List.map(
								upto(sides),
								|k0| {
									i = i0.to_u32_wrap()
									k = k0.to_u32_wrap()
									[i * w + k, (i + 1) * w + k, (i + 1) * w + k + 1, i * w + k, (i + 1) * w + k + 1, i * w + k + 1]
								},
							),
						),
					),
				)
				{ verts, indices }
			}
		}
	}

	# A soft shadow on the floor around (x, z) at height y, unlit: a middle
	# point and rings out to `r`, its alpha `dark` in the middle and easing to
	# nothing at the outer ring, so it is darkest where the body touches the
	# floor and has no edge.
	Spot : { verts : List({ at : V3, tint : Rgb, alpha : U8 }), indices : List(U32) }

	# rings round the middle, and points round a ring
	spot_rings : U64
	spot_rings = 4

	spot_sides : U64
	spot_sides = 24

	soft_spot : F32, F32, F32, F32, Rgb, U8, U32 -> Spot
	soft_spot = |x, z, y, r, colour, dark, start| {
		var $verts = List.with_capacity(1 + spot_rings * spot_sides)
		$verts = List.append($verts, { at: { x, y, z }, tint: colour, alpha: dark })
		for ring in upto(spot_rings) {
			t = (ring + 1).to_f32() / spot_rings.to_f32()
			# the picture blends alpha into its own alpha and the stage blends it
			# again, so the floor darkens by about the cube of the alpha; its cube
			# root keeps the eased fall-off
			alpha = to_u8(dark.to_f32() * F32.pow(1 - t * t * (3 - 2 * t), 1.0 / 3.0))
			for k in upto(spot_sides) {
				ang = 2 * 3.14159265 * k.to_f32() / spot_sides.to_f32()
				$verts = List.append($verts, { at: { x: x + t * r * F32.cos(ang), y, z: z + t * r * F32.sin(ang) }, tint: colour, alpha })
			}
		}
		n = spot_sides.to_u32_wrap()
		var $indices = List.with_capacity(6 * spot_rings * spot_sides)
		for k0 in upto(spot_sides) {
			k = k0.to_u32_wrap()
			$indices = List.concat($indices, [start, start + 1 + (k + 1) % n, start + 1 + k])
		}
		for ring0 in upto(spot_rings - 1) {
			inner = start + 1 + ring0.to_u32_wrap() * n
			outer = inner + n
			for k0 in upto(spot_sides) {
				k = k0.to_u32_wrap()
				k1 = (k + 1) % n
				$indices = List.concat($indices, [inner + k, outer + k1, outer + k, inner + k, inner + k1, outer + k1])
			}
		}
		{ verts: $verts, indices: $indices }
	}
}
