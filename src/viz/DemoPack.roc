# The demo library written smaller for the repository, by tools/demo-library.sh
# through the pack app beside this file. Pure.
#
# A clip's poses, 3x4 matrices of floats, become a unit quaternion of four
# sixteen-bit parts and a translation of three sixteen-bit parts in steps of
# `poseStep` metres, the clip's largest move over 32767: 14 bytes for 48.
# A piece of equipment's points become sixteen-bit steps from its low
# corner and its normals three signed bytes. Every other array, and the
# bodies, keep their bytes.
#
# Each clip is held to the worst error any skin point can see: for every
# joint at every pose, the change in its turn times the farthest point the
# joint carries, plus the change in its move. A clip over half a millimetre
# is refused, never written.
import DemoData
import DemoPose

DemoPack :: [].{
	# the most error a written clip may carry, in metres
	limit : F32
	limit = 0.0005

	le16 : U64 -> List(U8)
	le16 = |v| [(v % 256).to_u8_wrap(), ((v // 256) % 256).to_u8_wrap()]

	le32 : U64 -> List(U8)
	le32 = |v| List.concat(le16(v % 65536), le16(v // 65536))

	# x held to -32767..32767 and rounded to the nearest whole number,
	# counted from -40000 so the rounding needs no sign
	nearest : F32 -> U64
	nearest = |x| (F32.max(-32767, F32.min(32767, x)) + 40000.5).floor_to_u64_try().ok_or(40000)

	# a signed number in sixteen bits
	s16 : F32 -> List(U8)
	s16 = |x| {
		k = nearest(x)
		le16(if (k < 40000) k + 65536 - 40000 else k - 40000)
	}

	# what the sixteen bits of `s16` read back as
	back : F32 -> F32
	back = |x| nearest(x).to_f32() - 40000

	# The farthest point each joint carries, in the axes its matrix takes.
	reach : DemoData.Rig -> List(F32)
	reach = |rig|
		List.fold(
			rig.infl,
			List.repeat(0, List.len(rig.joints)),
			|acc, inf|
				if inf.w <= 0 {
					acc
				} else {
					r = F32.sqrt(inf.x * inf.x + inf.y * inf.y + inf.z * inf.z) / inf.w
					List.update(acc, inf.j, |m| F32.max(m, r)).ok_or([])
				},
		)

	# One pose of one joint, written, and the most it moves a point `r` away.
	Written : { bytes : List(U8), error : F32 }

	pack_pose : DemoData.M, F32, F32 -> Written
	pack_pose = |m, step, r| {
		q = DemoPose.quat_of(m)
		qs = [q.x * 32767, q.y * 32767, q.z * 32767, q.w * 32767]
		ts = [m.d / step, m.h / step, m.l / step]
		at = |l, i| List.get(l, i).ok_or(0)
		q2 = DemoPose.qnorm({ x: back(at(qs, 0)), y: back(at(qs, 1)), z: back(at(qs, 2)), w: back(at(qs, 3)) })
		t2 = { x: back(at(ts, 0)) * step, y: back(at(ts, 1)) * step, z: back(at(ts, 2)) * step }
		m2 = DemoData.matrix_of(q2, t2)
		d = |u, v| (u - v) * (u - v)
		turn = F32.sqrt(d(m2.a, m.a) + d(m2.b, m.b) + d(m2.c, m.c) + d(m2.e, m.e) + d(m2.f, m.f) + d(m2.g, m.g) + d(m2.i, m.i) + d(m2.j, m.j) + d(m2.k, m.k))
		move = F32.sqrt(d(m2.d, m.d) + d(m2.h, m.h) + d(m2.l, m.l))
		{ bytes: List.join(List.map(List.concat(qs, ts), s16)), error: turn * r + move }
	}

	# The layout object of a header, rewritten: `"name":[offset,bytes]`.
	layout_text : List({ name : Str, at : U64, len : U64 }) -> Str
	layout_text = |arrays| "\"layout\":{${Str.join_with(List.map(arrays, |a| "\"${a.name}\":[${U64.to_str(a.at)},${U64.to_str(a.len)}]"), ",")}}"

	# The header with its layout object replaced, after `extra` keys.
	rewrite_head : Str, Str, Str -> Try(Str, [NoLayout])
	rewrite_head = |head, extra, layout|
		match Str.split_first(head, "\"layout\":{") {
			Ok(cut) =>
				match Str.split_first(cut.after, "}") {
					Ok(rest) => {
						body = Str.concat(Str.concat(cut.before, layout), rest.after)
						Ok(Str.concat(Str.concat("{", extra), Str.drop_prefix(body, "{")))
					}
					Err(_) => Err(NoLayout)
				}
			Err(_) => Err(NoLayout)
		}

	# A clip written smaller, and the worst error a skin point sees in it.
	pack_clip : List(U8), DemoData.Rig, Str -> Try({ bytes : List(U8), worst : F32 }, DemoData.Why)
	pack_clip = |b, rig, file| {
		clip = DemoData.read_clip(b, { joints: List.len(rig.joints), tris: List.len(rig.tris) }, file)?
		top = DemoData.clip_head(b, file)?
		parsed : Try({ layout : Dict(Str, List(U64)), paths : Dict(Str, Str) }, _)
		parsed = Json.parse(top.head)
		h = parsed ? |_| Corrupt("the header of ${file} is not a clip's")
		if Str.contains(top.head, "\"poseStep\"") {
			return Err(Corrupt("${file} is written already"))
		}
		joints_n = List.len(rig.joints)
		path_names = List.fold(
			Dict.keys(h.paths),
			[],
			|acc, k| {
				p = Dict.get(h.paths, k).ok_or(k)
				if (List.contains(acc, p)) acc else List.append(acc, p)
			},
		)
		poses_of = |path| List.find_first(clip.forms, |f| Dict.get(h.paths, f.id).ok_or("") == path).map_ok(|f| f.poses).ok_or([])
		biggest = List.fold(clip.forms, 0.0001, |m, f| List.fold(f.poses, m, |m2, p| F32.max(m2, F32.max(F32.abs(p.d), F32.max(F32.abs(p.h), F32.abs(p.l))))))
		step = biggest / 32760
		far = reach(rig)
		arrays = List.sort_with(
			List.keep_oks(
				Dict.keys(h.layout),
				|k| match Dict.get(h.layout, k) {
					Ok([off, len]) => Ok({ name: k, off, len })
					_ => Err(NotAnArray)
				},
			),
			|x, y| x.off.order_relative_to(y.off),
		)
		written = List.fold(
			arrays,
			{ at: 0, layout: [], bytes: [], worst: 0 },
			|st, a| {
				chunk =
					if List.contains(path_names, a.name) {
						packed = List.fold_with_index(
							poses_of(a.name),
							{ bytes: [], worst: 0 },
							|acc, m, i| {
								w = pack_pose(m, step, List.get(far, i % joints_n).ok_or(0))
								{ bytes: List.concat(acc.bytes, w.bytes), worst: F32.max(acc.worst, w.error) }
							},
						)
						packed
					} else {
						{ bytes: List.sublist(b, { start: top.start + a.off, len: a.len }), worst: 0 }
					}
				pad = (4 - List.len(chunk.bytes) % 4) % 4
				{
					at: st.at + List.len(chunk.bytes) + pad,
					layout: List.append(st.layout, { name: a.name, at: st.at, len: List.len(chunk.bytes) }),
					bytes: List.concat(List.concat(st.bytes, chunk.bytes), List.repeat(0, pad)),
					worst: F32.max(st.worst, chunk.worst),
				}
			},
		)
		if written.worst > limit {
			return Err(Corrupt("${file} would move a skin point ${F32.to_str(written.worst * 1000)} mm"))
		}
		head = rewrite_head(top.head, "\"poseStep\":${F32.to_str(step)},", layout_text(written.layout)) ? |_| Corrupt("${file} has no layout to rewrite")
		raw = Str.to_utf8(head)
		start = (8 + List.len(raw) + 15) // 16 * 16
		Ok({ bytes: List.join([Str.to_utf8("TTF1"), le32(start), raw, List.repeat(32, start - 8 - List.len(raw)), written.bytes]), worst: written.worst })
	}

	# A piece of equipment written smaller: its header and its bytes, and
	# the worst error at a point, refused over the same limit a clip's skin
	# keeps.
	pack_kit : Str, List(U8), Str -> Try({ head : Str, bytes : List(U8), worst : F32 }, DemoData.Why)
	pack_kit = |head_text, b, file| {
		kit = DemoData.read_kit(head_text, b, file)?
		if Str.contains(head_text, "\"step\"") {
			return Err(Corrupt("${file} is written already"))
		}
		parsed : Try({ counts : List(U64), colors : List(U64) }, _)
		parsed = Json.parse(head_text)
		h = parsed ? |_| Corrupt("the header of ${file} is not equipment's")
		low = List.fold(kit.pos, { x: 1000, y: 1000, z: 1000 }, |m, p| { x: F32.min(m.x, p.x), y: F32.min(m.y, p.y), z: F32.min(m.z, p.z) })
		high = List.fold(kit.pos, { x: -1000, y: -1000, z: -1000 }, |m, p| { x: F32.max(m.x, p.x), y: F32.max(m.y, p.y), z: F32.max(m.z, p.z) })
		span = F32.max(high.x - low.x, F32.max(high.y - low.y, high.z - low.z))
		step = F32.max(span, 0.0001) / 65535
		unsigned = |v, from| le16((((v - from) / step) + 0.5).floor_to_u64_try().ok_or(0).min(65535))
		got = |v, from| from + step * (((v - from) / step) + 0.5).floor_to_u64_try().ok_or(0).min(65535).to_f32()
		points = List.join(List.map(kit.pos, |p| List.join([unsigned(p.x, low.x), unsigned(p.y, low.y), unsigned(p.z, low.z)])))
		worst = List.fold(kit.pos, 0, |m, p| F32.max(m, F32.max(F32.abs(got(p.x, low.x) - p.x), F32.max(F32.abs(got(p.y, low.y) - p.y), F32.abs(got(p.z, low.z) - p.z)))))
		if worst > limit {
			return Err(Corrupt("${file} would move a point ${F32.to_str(worst * 1000)} mm"))
		}
		byte = |x| {
			k = nearest(F32.max(-1, F32.min(1, x)) * 127)
			(if (k < 40000) k + 256 - 40000 else k - 40000).to_u8_wrap()
		}
		normals = List.join(List.map(kit.nrm, |n| [byte(n.x), byte(n.y), byte(n.z)]))
		pad = |l| List.concat(l, List.repeat(0, (4 - List.len(l) % 4) % 4))
		p1 = pad(points)
		n1 = pad(normals)
		idx = List.join(List.map(kit.indices, |i| le16(i.to_u64())))
		nums = |l| Str.join_with(List.map(l, U64.to_str), ",")
		head = "{\"layout\":{\"positions\":[0,${U64.to_str(List.len(points))}],\"normals\":[${U64.to_str(List.len(p1))},${U64.to_str(List.len(normals))}],\"indices\":[${U64.to_str(List.len(p1) + List.len(n1))},${U64.to_str(List.len(idx))}]},\"counts\":[${nums(h.counts)}],\"colors\":[${nums(h.colors)}],\"step\":${F32.to_str(step)},\"low\":[${F32.to_str(low.x)},${F32.to_str(low.y)},${F32.to_str(low.z)}]}"
		Ok({ head, bytes: List.join([p1, n1, idx]), worst })
	}
}
