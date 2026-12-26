# A lighter body for a slower machine: the skin points are gathered in cubes
# of `cell` metres, each cube moved by its first point, and the triangles that
# fold flat are dropped. The picture is split into islands, and most skin
# points sit on an island's edge and are drawn once per island; so a cube's
# drawn vertices stay apart by their place in the picture, each keeping the
# place of its first member. The geometry never opens at an edge, since every
# copy of a cube's point moves together, and no triangle samples the picture
# across an island. Pure.
import DemoData

DemoLod :: [].{
	loop = DemoData.loop

	# the picture's places are binned in a 256 by 256 grid, finer than the
	# gaps between its islands
	uv_bins : U64
	uv_bins = 256

	Reduced : { rig : DemoData.Rig, groups : List(U8), point_of : List(U64) }

	reduce : DemoData.Rig, List(U8), List(DemoData.V3), F32 -> Reduced
	reduce = |rig, groups, at, cell| {
		pts_n = List.len(rig.pts)
		# cubes counted from the body's lowest corner, 65536 to an axis
		low = List.fold(at, { x: 1000, y: 1000, z: 1000 }, |m, p| { x: F32.min(m.x, p.x), y: F32.min(m.y, p.y), z: F32.min(m.z, p.z) })
		bin = |v, from| ((v - from) / cell).floor_to_u64_try().ok_or(0).min(65535)
		cube_of = List.map(at, |p| (bin(p.x, low.x) * 65536 + bin(p.y, low.y)) * 65536 + bin(p.z, low.z))
		# the first point of each cube stands for it
		by_cube = DemoData.sort_u64(List.map_with_index(cube_of, |c, i| c * 65536 + i))
		paired = List.fold(
			by_cube,
			{ last: 0, rep: 0, out: List.with_capacity(pts_n) },
			|st, k| {
				c = k // 65536
				i = k % 65536
				rep = if (List.len(st.out) > 0 and c == st.last) st.rep else i
				{ last: c, rep, out: List.append(st.out, i * 65536 + rep) }
			},
		)
		rep_of = List.map(DemoData.sort_u64(paired.out), |k| k % 65536)
		# a stand-in's new number, counting stand-ins in order
		numbered = List.fold_with_index(rep_of, { next: 0, out: List.with_capacity(pts_n) }, |st, r, i| if (r == i) { next: st.next + 1, out: List.append(st.out, st.next) } else { next: st.next, out: List.append(st.out, 0) })
		point_of = List.map(rep_of, |r| List.get(numbered.out, r).ok_or(0))
		kept = List.keep_if(List.map_with_index(rep_of, |r, i| if (r == i) i else pts_n), |i| i < pts_n)
		pts = List.map(kept, |i| List.get(rig.pts, i).ok_or({ start: 0, n: 0, arm: Bool.False, rest: DemoData.origin }))
		# drawn vertices gathered by (cube, place in the picture), a cube named
		# by its first point
		uv_bin = |u| (u * uv_bins.to_f32()).floor_to_u64_try().ok_or(0).min(uv_bins - 1)
		drawn_keys = List.map_with_index(
			rig.drawn,
			|d, v| ((List.get(rep_of, d.w).ok_or(0) * uv_bins + uv_bin(d.u)) * uv_bins + uv_bin(d.v)) * 65536 + v,
		)
		grouped = List.fold(
			DemoData.sort_u64(drawn_keys),
			{ last: 0, id: 0, pairs: List.with_capacity(List.len(rig.drawn)), firsts: [] },
			|st, k| {
				g = k // 65536
				v = k % 65536
				fresh = List.len(st.pairs) == 0 or g != st.last
				id = if (fresh) List.len(st.firsts) else st.id
				{ last: g, id, pairs: List.append(st.pairs, v * 65536 + id), firsts: if (fresh) List.append(st.firsts, v) else st.firsts }
			},
		)
		group_of = List.map(DemoData.sort_u64(grouped.pairs), |k| k % 65536)
		drawn = List.map(
			grouped.firsts,
			|v| {
				d = List.get(rig.drawn, v).ok_or({ w: 0, u: 0, v: 0 })
				{ w: List.get(point_of, d.w).ok_or(0), u: d.u, v: d.v }
			},
		)
		new_point = |dv| List.get(drawn, dv).ok_or({ w: 0, u: 0, v: 0 }).w
		tri_n = List.len(rig.tris)
		kept_tris = List.keep_if(
			List.map(
				List.map_with_index(rig.tris, |_, t| t),
				|t| {
					corner = |k| List.get(group_of, List.get(rig.indices, 3 * t + k).ok_or(0).to_u64()).ok_or(0)
					{ t, a: corner(0), b: corner(1), c: corner(2) }
				},
			),
			|x| {
				pa = new_point(x.a)
				pb = new_point(x.b)
				pc = new_point(x.c)
				pa != pb and pb != pc and pa != pc and x.t < tri_n
			},
		)
		tris = List.map(kept_tris, |x| { a: new_point(x.a), b: new_point(x.b), c: new_point(x.c) })
		indices = List.fold(kept_tris, List.with_capacity(3 * List.len(kept_tris)), |acc, x| List.append(List.append(List.append(acc, x.a.to_u32_wrap()), x.b.to_u32_wrap()), x.c.to_u32_wrap()))
		linked = DemoData.adjacency(tris, List.len(pts))
		{
			rig: { joints: rig.joints, infl: rig.infl, pts, tris, adj_at: linked.adj_at, adj: linked.adj, drawn, indices },
			groups: List.map(kept_tris, |x| List.get(groups, x.t).ok_or(0)),
			point_of,
		}
	}

	# A clip's marked regions in the lighter body's points.
	regions : List(DemoData.Region), List(U64) -> List(DemoData.Region)
	regions = |rs, point_of| {
		move = |ids| List.map(ids, |i| List.get(point_of, i).ok_or(0))
		List.map(rs, |r| { name: r.name, left: move(r.left), right: move(r.right) })
	}
}
