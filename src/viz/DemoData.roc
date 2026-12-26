# A lift's demo files read from their bytes: the body (its skin, joints and
# weights), the clip (the poses of each form, the muscle groups, the views and
# the marked regions) and the equipment. Pure: the bytes arrive from a task,
# and every way a file can be short or wrong is a stated reason, never a crash.
#
# The format: all numbers are little-endian, lengths in metres, y points up and
# the floor is y = 0. A clip starts with `TTF1`, a uint32 that says where its
# arrays start, then a JSON header padded with spaces. A body or a piece of
# equipment is a `.json` header beside a `.bin` of bare arrays. Each header's
# `layout` names an array by `[offset, bytes]`.
DemoData :: [].{
	V3 : { x : F32, y : F32, z : F32 }
	Q : { x : F32, y : F32, z : F32, w : F32 }
	# a 3x4 matrix, row by row: the joint's motion from the body at rest
	M : { a : F32, b : F32, c : F32, d : F32, e : F32, f : F32, g : F32, h : F32, i : F32, j : F32, k : F32, l : F32 }

	# A joint's blend: `pivoted` joints (the arms and hands) turn around
	# `pivot` between two poses, so a limb keeps its thickness; `own_axes`
	# joints carry their points in their own axes rather than the body's.
	Joint : { name : Str, pivoted : Bool, own_axes : Bool, pivot : V3 }
	# one joint's pull on a skin point: the point in the joint's axes times
	# the weight, and the weight
	Infl : { j : U64, x : F32, y : F32, z : F32, w : F32 }
	# a skin point: its pulls are infl[start, start + n); `arm` points blend
	# by dual quaternions around `rest`, the point with the body at rest
	Pt : { start : U64, n : U64, arm : Bool, rest : V3 }
	Tri : { a : U64, b : U64, c : U64 }
	# a drawn vertex: the skin point under it and its place in the picture
	Drawn : { w : U64, u : F32, v : F32 }

	# The body. `adj` lists each point's triangles: point p's are
	# adj[adj_at[p], adj_at[p + 1]).
	Rig : {
		joints : List(Joint),
		infl : List(Infl),
		pts : List(Pt),
		tris : List(Tri),
		adj_at : List(U64),
		adj : List(U64),
		drawn : List(Drawn),
		indices : List(U32),
	}

	# One form of the movement: `good` or a mistake. `depth` gives each clip
	# frame's place on the path, 0 to 1; `rate` is how fast the clip runs.
	# `parts` holds both ends of each moving part at each pose (six numbers),
	# `rigid` the place and turn of each rigid machine part (seven).
	Form : { id : Str, keys : U64, poses : List(M), bar : List(V3), depth : List(F32), rate : F32, parts : List(F32), rigid : List(F32) }
	# a view: what to look at, the direction the eye looks from, and the
	# height and width that must fit; `radius` is the size of a mark
	Guide : { center : V3, from : V3, height : F32, width : F32, radius : F32 }
	# the points in the middle of a region, on each side of the body
	Region : { name : Str, left : List(U64), right : List(U64) }
	Piece : { name : Str, at : V3, turn : Q }
	Prop : [NoProp, Bar(Str), Held(Str, List(Str))]
	# a simple shape: a cylinder or a box between two ends, `width` by
	# `depth` across, or a ball `width` across at the middle of its ends; its
	# ends move with the form (the n-th moving part) or stand still
	Part : { shape : [Cylinder, Box, Ball], width : F32, depth : F32, colour : U64, ends : [Moving(U64), Fixed(V3, V3)] }
	# a soft spot on the floor: where, and how wide
	Shadow : { x : F32, z : F32, radius : F32 }

	Clip : {
		rig : Str,
		fps : F32,
		frames : U64,
		# good first, then each mistake's form in the header's order
		forms : List(Form),
		# per body triangle: 0 the rest of the body, k the k-th muscle
		groups : List(U8),
		muscles : U64,
		camera : Guide,
		# the box the movement keeps within
		bounds : [NoBounds, Within({ lo : V3, hi : V3 })],
		guides : List({ id : Str, guide : Guide }),
		regions : List(Region),
		prop : Prop,
		stationary : List(Str),
		pieces : List(Piece),
		parts : List(Part),
		# machine parts that move as they are, by their equipment file
		rigid : List(Str),
		water : [NoWater, Water(F32)],
		shadows : List(Shadow),
		# what the clip holds that this reader does not draw
		left_out : List(Str),
	}

	# A piece of equipment: one colour per group of triangles.
	Kit : { pos : List(V3), nrm : List(V3), group : List(U8), colours : List(U64), counts : List(U64), indices : List(U32) }

	Why : [NoFile(Str), Short(Str), Corrupt(Str), Unsupported(Str)]

	# The reason in words, for the page to show in place of the body.
	say : Why -> Str
	say = |why|
		match why {
			NoFile(name) => "The demo file ${name} is not there."
			Short(name) => "The demo file ${name} ends early."
			Corrupt(what) => "The demo files cannot be read: ${what}."
			Unsupported(what) => "The demo uses ${what}, which stride does not draw."
		}

	# --- bytes ---------------------------------------------------------------
	u8_at : List(U8), U64 -> U64
	u8_at = |b, o| List.get(b, o).ok_or(0).to_u64()

	u16_at : List(U8), U64 -> U64
	u16_at = |b, o| u8_at(b, o) + u8_at(b, o + 1) * 256

	u32_at : List(U8), U64 -> U32
	u32_at = |b, o| (u8_at(b, o) + u8_at(b, o + 1) * 256 + u8_at(b, o + 2) * 65536 + u8_at(b, o + 3) * 16777216).to_u32_wrap()

	f32_at : List(U8), U64 -> F32
	f32_at = |b, o| F32.from_bits(u32_at(b, o))

	# a counted loop, tail-recursive so it compiles to a jump
	loop : U64, U64, s, (s, U64 -> s) -> s
	loop = |i, end, st, f| if (i >= end) st else loop(i + 1, end, f(st, i), f)

	v3 : F32, F32, F32 -> V3
	v3 = |x, y, z| { x, y, z }

	origin : V3
	origin = { x: 0, y: 0, z: 0 }

	# An array of the layout: its offset from `base` and its byte length,
	# inside the file, a whole number of `unit`-byte items.
	Slice : { at : U64, len : U64 }

	slice : Dict(Str, List(U64)), Str, U64, U64, U64, Str -> Try(Slice, Why)
	slice = |layout, name, base, size, unit, file|
		match Dict.get(layout, name) {
			Ok([off, len]) =>
				if base + off + len > size {
					Err(Short(file))
				} else if len % unit != 0 {
					Err(Corrupt("${name} in ${file} is not a whole number of items"))
				} else {
					Ok({ at: base + off, len })
				}
			Ok(_) => Err(Corrupt("${name} in ${file} has no offset and length"))
			Err(_) => Err(Corrupt("${file} has no ${name}"))
		}

	# --- the body --------------------------------------------------------------
	RigHead : { layout : Dict(Str, List(U64)), joints : List(Str) }

	# A joint the athlete's arm turns on, by its name: the arm hangs from the
	# chest, each forearm part from the part before it, the hand from the last.
	turns_on : Str -> Str
	turns_on = |name| {
		side = if (Str.ends_with(name, "L")) "L" else if (Str.ends_with(name, "R")) "R" else ""
		if Str.starts_with(name, "upper") {
			"chest"
		} else if Str.starts_with(name, "fore0") {
			"upper${side}"
		} else if Str.starts_with(name, "fore1") {
			"fore0${side}"
		} else if Str.starts_with(name, "fore2") {
			"fore1${side}"
		} else if Str.starts_with(name, "grip") {
			"fore2${side}"
		} else {
			""
		}
	}

	is_arm_joint : Str -> Bool
	is_arm_joint = |name| Str.starts_with(name, "upper") or Str.starts_with(name, "fore")

	is_pivoted : Str -> Bool
	is_pivoted = |name| is_arm_joint(name) or Str.starts_with(name, "grip")

	read_rig : Str, List(U8), Str -> Try(Rig, Why)
	read_rig = |head_text, b, file| {
		head : Try(RigHead, _)
		head = Json.parse(head_text)
		h = head ? |_| Corrupt("the header of ${file} is not the body's")
		size = List.len(b)
		weld = slice(h.layout, "weld", 0, size, 2, file)?
		uv = slice(h.layout, "uv", 0, size, 4, file)?
		idx = slice(h.layout, "indices", 0, size, 6, file)?
		spans = slice(h.layout, "spans", 0, size, 1, file)?
		bones = slice(h.layout, "bones", 0, size, 1, file)?
		bind = slice(h.layout, "bind", 0, size, 16, file)?
		drawn_n = weld.len // 2
		pts_n = spans.len
		infl_n = bones.len
		joints_n = List.len(h.joints)
		idx_n = idx.len // 2
		pulls = loop(0, pts_n, 0, |s, i| s + u8_at(b, spans.at + i))
		bad_weld = loop(0, drawn_n, Bool.False, |s, v| s or u16_at(b, weld.at + 2 * v) >= pts_n)
		bad_index = loop(0, idx_n, Bool.False, |s, i| s or u16_at(b, idx.at + 2 * i) >= drawn_n)
		bad_bone = loop(0, infl_n, Bool.False, |s, c| s or u8_at(b, bones.at + c) >= joints_n)
		if uv.len != 4 * drawn_n {
			Err(Corrupt("${file} has ${U64.to_str(uv.len // 4)} picture places for ${U64.to_str(drawn_n)} vertices"))
		} else if bind.len != 16 * infl_n or pulls != infl_n {
			Err(Corrupt("the weights in ${file} do not add up"))
		} else if pts_n == 0 or idx_n == 0 or joints_n == 0 {
			Err(Corrupt("${file} holds no body"))
		} else if bad_weld or bad_index or bad_bone {
			Err(Corrupt("${file} points past its own arrays"))
		} else {
			Ok(build_rig(h.joints, b, { weld, uv, idx, spans, bones, bind }))
		}
	}

	build_rig : List(Str), List(U8), { weld : Slice, uv : Slice, idx : Slice, spans : Slice, bones : Slice, bind : Slice } -> Rig
	build_rig = |names, b, s| {
		drawn_n = s.weld.len // 2
		pts_n = s.spans.len
		infl_n = s.bones.len
		idx_n = s.idx.len // 2
		infl = loop(
			0,
			infl_n,
			List.with_capacity(infl_n),
			|acc, c| {
				o = s.bind.at + 16 * c
				List.append(acc, { j: u8_at(b, s.bones.at + c), x: f32_at(b, o), y: f32_at(b, o + 4), z: f32_at(b, o + 8), w: f32_at(b, o + 12) })
			},
		)
		starts = loop(
			0,
			pts_n,
			{ at: 0, list: List.with_capacity(pts_n) },
			|acc, i| {
				n = u8_at(b, s.spans.at + i)
				{ at: acc.at + n, list: List.append(acc.list, { start: acc.at, n }) }
			},
		)
		own = own_axes(names, infl, starts.list)
		arm_joint = List.map(names, is_arm_joint)
		pts = List.map(
			starts.list,
			|sp| {
				look = loop(
					sp.start,
					sp.start + sp.n,
					{ arm: Bool.False, own: Bool.False, rest: origin, w: 0 },
					|st, c| {
						inf = List.get(infl, c).ok_or(zero_infl)
						is_own = List.get(own, inf.j).ok_or(Bool.False)
						arm = st.arm or (inf.w > 0 and List.get(arm_joint, inf.j).ok_or(Bool.False))
						if is_own {
							{ ..st, arm, own: Bool.True }
						} else {
							{ arm, own: st.own, rest: { x: st.rest.x + inf.x, y: st.rest.y + inf.y, z: st.rest.z + inf.z }, w: st.w + inf.w }
						}
					},
				)
				rest = if (look.w > 0) { x: look.rest.x / look.w, y: look.rest.y / look.w, z: look.rest.z / look.w } else origin
				{ start: sp.start, n: sp.n, arm: look.arm and sp.n > 1 and !look.own, rest }
			},
		)
		weld = loop(0, drawn_n, List.with_capacity(drawn_n), |acc, v| List.append(acc, u16_at(b, s.weld.at + 2 * v)))
		drawn = List.map_with_index(
			weld,
			|w, v| { w, u: u16_at(b, s.uv.at + 4 * v).to_f32() / 65535, v: u16_at(b, s.uv.at + 4 * v + 2).to_f32() / 65535 },
		)
		indices = loop(0, idx_n, List.with_capacity(idx_n), |acc, i| List.append(acc, u16_at(b, s.idx.at + 2 * i).to_u32_wrap()))
		point_of = |i| List.get(weld, u16_at(b, s.idx.at + 2 * i)).ok_or(0)
		tris = loop(0, idx_n // 3, List.with_capacity(idx_n // 3), |acc, t| List.append(acc, { a: point_of(3 * t), b: point_of(3 * t + 1), c: point_of(3 * t + 2) }))
		linked = adjacency(tris, pts_n)
		joints = List.map_with_index(
			names,
			|name, j| {
				is_own = List.get(own, j).ok_or(Bool.False)
				pivot = if (is_own) origin else pivot_of(names, infl, pts, j, turns_on(name))
				{ name, pivoted: is_pivoted(name), own_axes: is_own, pivot }
			},
		)
		{ joints, infl, pts, tris, adj_at: linked.adj_at, adj: linked.adj, drawn, indices }
	}

	zero_infl : Infl
	zero_infl = { j: 0, x: 0, y: 0, z: 0, w: 0 }

	# A joint carries its points in its own axes when its pull almost never
	# agrees, within 5 mm, with the other pulls on a point it shares about
	# where the point is at rest: at fewer than one shared point in ten. A
	# joint in the body's axes that shares points with one in its own axes
	# disagrees there, but agrees wherever it meets the rest of the body.
	own_axes : List(Str), List(Infl), List({ start : U64, n : U64 }) -> List(Bool)
	own_axes = |names, infl, spans| {
		joints_n = List.len(names)
		tally = List.fold(
			spans,
			List.repeat({ agree: 0, differ: 0 }, joints_n),
			|acc, sp|
				if sp.n < 2 {
					acc
				} else {
					total = loop(
						sp.start,
						sp.start + sp.n,
						{ x: 0, y: 0, z: 0, w: 0 },
						|t, c| {
							inf = List.get(infl, c).ok_or(zero_infl)
							{ x: t.x + inf.x, y: t.y + inf.y, z: t.z + inf.z, w: t.w + inf.w }
						},
					)
					loop(
						sp.start,
						sp.start + sp.n,
						acc,
						|a, c| {
							inf = List.get(infl, c).ok_or(zero_infl)
							others = total.w - inf.w
							if inf.w < 0.05 or others < 0.05 {
								a
							} else {
								dx = inf.x / inf.w - (total.x - inf.x) / others
								dy = inf.y / inf.w - (total.y - inf.y) / others
								dz = inf.z / inf.w - (total.z - inf.z) / others
								near = dx * dx + dy * dy + dz * dz < 0.000025
								List.update(a, inf.j, |t| if (near) { ..t, agree: t.agree + 1 } else { ..t, differ: t.differ + 1 }).ok_or([])
							}
						},
					)
				},
		)
		List.map(tally, |t| t.differ > 9 * t.agree)
	}

	# A pivoted joint turns where it meets the joint it hangs from: the
	# middle of the points both move. Without such points, the middle of its
	# own points.
	pivot_of : List(Str), List(Infl), List(Pt), U64, Str -> V3
	pivot_of = |names, infl, pts, j, parent_name| {
		parent = List.find_first_index(names, |n| n == parent_name).ok_or(99999)
		sums = List.fold(
			pts,
			{ both: { x: 0, y: 0, z: 0, n: 0.U64 }, mine: { x: 0, y: 0, z: 0, n: 0.U64 } },
			|acc, p| {
				seen = loop(
					p.start,
					p.start + p.n,
					{ j: Bool.False, parent: Bool.False },
					|st, c| {
						inf = List.get(infl, c).ok_or(zero_infl)
						{ j: st.j or (inf.j == j and inf.w > 0.05), parent: st.parent or (inf.j == parent and inf.w > 0.05) }
					},
				)
				add_to = |s| { x: s.x + p.rest.x, y: s.y + p.rest.y, z: s.z + p.rest.z, n: s.n + 1 }
				if seen.j and seen.parent {
					{ both: add_to(acc.both), mine: add_to(acc.mine) }
				} else if seen.j {
					{ ..acc, mine: add_to(acc.mine) }
				} else {
					acc
				}
			},
		)
		s = if (sums.both.n > 0) sums.both else sums.mine
		if (s.n > 0) { x: s.x / s.n.to_f32(), y: s.y / s.n.to_f32(), z: s.z / s.n.to_f32() } else origin
	}

	# Each point's triangles: keys (point, triangle) sorted, so each point's
	# triangles stand together.
	adjacency : List(Tri), U64 -> { adj_at : List(U64), adj : List(U64) }
	adjacency = |tris, pts_n| {
		keys = List.fold_with_index(tris, List.with_capacity(3 * List.len(tris)), |acc, t, ti| List.append(List.append(List.append(acc, t.a * key_unit + ti), t.b * key_unit + ti), t.c * key_unit + ti))
		sorted = sort_u64(keys)
		{ adj_at: group_starts(sorted, pts_n), adj: List.map(sorted, |k| k % key_unit) }
	}

	# keys pack (group, value) as group * key_unit + value
	key_unit : U64
	key_unit = 1048576

	sort_u64 : List(U64) -> List(U64)
	sort_u64 = |l| List.sort_with(l, |x, y| x.order_relative_to(y))

	# For keys sorted by group, where each group 0..n starts, and the end.
	group_starts : List(U64), U64 -> List(U64)
	group_starts = |sorted, n| {
		filled = List.fold_with_index(
			sorted,
			List.with_capacity(n + 1),
			|acc, k, at| loop(List.len(acc), (k // key_unit + 1).min(n), acc, |l, _| List.append(l, at)),
		)
		loop(List.len(filled), n + 1, filled, |l, _| List.append(l, List.len(sorted)))
	}

	# For keys sorted by group, the value of each group's first key, or
	# `none` for a group with no key.
	firsts : List(U64), U64, U64 -> List(U64)
	firsts = |sorted, n, none| {
		l0 = List.fold(
			sorted,
			List.with_capacity(n),
			|acc, k| {
				g = k // key_unit
				if (g < List.len(acc) or g >= n) acc else List.append(loop(List.len(acc), g, acc, |l, _| List.append(l, none)), k % key_unit)
			},
		)
		loop(List.len(l0), n, l0, |l, _| List.append(l, none))
	}

	# --- the clip ----------------------------------------------------------------
	View : { center : List(F32), from : List(F32), height : F32, width : F32, radius : Try(F32, [Missing]) }
	ClipHead : {
		rig : Str,
		fps : F32,
		paths : Dict(Str, Str),
		counts : List(U64),
		camera : View,
		layout : Dict(Str, List(U64)),
	}

	guide_of : View -> Guide
	guide_of = |w| {
		at = |l, i| List.get(l, i).ok_or(0)
		{
			center: v3(at(w.center, 0), at(w.center, 1), at(w.center, 2)),
			from: v3(at(w.from, 0), at(w.from, 1), at(w.from, 2)),
			height: w.height,
			width: w.width,
			radius: w.radius.ok_or(0.1),
		}
	}

	# a header field that is there and not null
	present : Str, Str -> Bool
	present = |head, key| Str.contains(head, "\"${key}\":") and !Str.contains(head, "\"${key}\":null")

	clip_head : List(U8), Str -> Try({ head : Str, start : U64 }, Why)
	clip_head = |b, file|
		if List.len(b) < 16 {
			Err(Short(file))
		} else if List.sublist(b, { start: 0, len: 4 }) != Str.to_utf8("TTF1") {
			Err(Corrupt("${file} is not a demo clip"))
		} else {
			start = u32_at(b, 4).to_u64()
			if start > List.len(b) or start < 8 {
				Err(Short(file))
			} else {
				# a copy, so no name read from the header holds the file's bytes,
				# which the host lends from a few buffers
				match Str.from_utf8(List.map(List.sublist(b, { start: 8, len: start - 8 }), |x| x)) {
					Ok(text) => Ok({ head: Str.trim(text), start })
					Err(_) => Err(Corrupt("the header of ${file} is not text"))
				}
			}
		}

	# The body a clip is made for, read before the clip so the body can load first.
	# the box a clip's movement keeps within, read from its header alone
	clip_bounds : List(U8), Str -> Try([NoBounds, Within({ lo : V3, hi : V3 })], Why)
	clip_bounds = |b, file| Ok(bounds_of((clip_head(b, file)?).head))

	clip_rig : List(U8), Str -> Try(Str, Why)
	clip_rig = |b, file| {
		top = clip_head(b, file)?
		parsed : Try({ rig : Str }, _)
		parsed = Json.parse(top.head)
		match parsed {
			Ok(h) => Ok(h.rig)
			Err(_) => Err(Corrupt("the header of  names no body"))
		}
	}

	read_clip : List(U8), { joints : U64, tris : U64 }, Str -> Try(Clip, Why)
	read_clip = |b, rig, file| {
		tris_n = rig.tris
		top = clip_head(b, file)?
		parsed : Try(ClipHead, _)
		parsed = Json.parse(top.head)
		h = parsed ? |_| Corrupt("the header of ${file} is not a clip's")
		size = List.len(b)
		# a file that ends before its last array is short, whichever array
		# that is
		ends = List.map(Dict.values(h.layout), |pair| List.fold(pair, 0, |s, v| s + v))
		if top.start + List.fold(ends, 0, |m, e| if (e > m) e else m) > size {
			return Err(Short(file))
		}
		depth_at = slice(h.layout, "depth", top.start, size, 4, file)?
		frames = depth_at.len // 4
		joints_n = rig.joints
		depth = floats(b, depth_at.at, frames)
		timings : Try({ timings : Dict(Str, Str) }, _)
		timings = Json.parse(top.head)
		timing_of = |id| match timings {
			Ok(t) => Dict.get(t.timings, id)
			Err(_) => Err(KeyNotFound)
		}
		# poses written as a quaternion and a translation in sixteen bits each,
		# the translation in steps of `poseStep` metres, or as 3x4 matrices
		packed : Try({ poseStep : F32 }, _)
		packed = Json.parse(top.head)
		pose_bytes = match packed {
			Ok(_) => 14
			Err(_) => 48
		}
		form = |id, path| {
			poses_at = slice(h.layout, path, top.start, size, pose_bytes * joints_n, file)?
			keys = poses_at.len // (pose_bytes * joints_n)
			own_depth =
				match timing_of(id) {
					Ok(name) => {
						t = slice(h.layout, name, top.start, size, 4, file)?
						if (t.len != depth_at.len) Err(Corrupt("the timing of ${id} in ${file} has the wrong length")) else Ok(floats(b, t.at, frames))
					}
					Err(_) => Ok(depth)
				}
			bar =
				match slice(h.layout, "${path}Bar", top.start, size, 12, file) {
					Ok(s) => loop(0, s.len // 12, List.with_capacity(s.len // 12), |acc, k| List.append(acc, v3(f32_at(b, s.at + 12 * k), f32_at(b, s.at + 12 * k + 4), f32_at(b, s.at + 12 * k + 8))))
					Err(_) => []
				}
			fast = id == "tempo" and timing_of(id).is_err()
			by_pose = |suffix, unit| match slice(h.layout, "${path}${suffix}", top.start, size, 4 * unit, file) {
				Ok(s) => floats(b, s.at, s.len // 4)
				Err(_) => []
			}
			poses = match packed {
				Ok(p) => packed_matrices(b, poses_at.at, keys * joints_n, p.poseStep)
				Err(_) => matrices(b, poses_at.at, keys * joints_n)
			}
			if keys < 2 {
				Err(Corrupt("the form ${id} in ${file} has fewer than two poses"))
			} else {
				Ok({ id, keys, poses, bar, depth: own_depth?, rate: if (fast) 2 else 1, parts: by_pose("Parts", 6), rigid: by_pose("Rigid", 7) })
			}
		}
		good_path = Dict.get(h.paths, "good").ok_or("good")
		good = form("good", good_path)?
		mistakes = List.keep_oks(Dict.keys(h.paths), |id| if (id == "good") Err(Good) else Ok((id, Dict.get(h.paths, id).ok_or(id))))
		others = List.fold_try(mistakes, [], |acc, (id, path)| Ok(List.append(acc, form(id, path)?)))?
		faces_at = slice(h.layout, "faces", top.start, size, 2, file)?
		groups = muscle_groups(b, faces_at, h.counts, tris_n, file)?
		views : Try({ guides : Dict(Str, View) }, _)
		views = Json.parse(top.head)
		guides = match views {
			Ok(v) => List.keep_oks(
				Dict.keys(v.guides),
				|id| match Dict.get(v.guides, id) {
					Ok(w) => Ok({ id, guide: guide_of(w) })
					Err(e) => Err(e)
				},
			)
			Err(_) => []
		}
		region_names = List.keep_oks(Dict.keys(h.layout), |k| if (Str.ends_with(k, "L")) Ok(Str.drop_suffix(k, "L")) else Err(NotARegion))
		regions = List.keep_oks(
			region_names,
			|name|
				match (slice(h.layout, "${name}L", top.start, size, 2, file), slice(h.layout, "${name}R", top.start, size, 2, file)) {
					(Ok(l), Ok(r)) => Ok({ name, left: shorts(b, l), right: shorts(b, r) })
					_ => Err(NotARegion)
				},
		)
		held : Try({ prop : Str, propJoints : List(Str) }, _)
		held = Json.parse(top.head)
		loose : Try({ prop : Str }, _)
		loose = Json.parse(top.head)
		prop =
			match (held, loose) {
				(Ok(p), _) => Held(p.prop, p.propJoints)
				(_, Ok(p)) => Bar(p.prop)
				_ => NoProp
			}
		still : Try({ stationary : Str }, _)
		still = Json.parse(top.head)
		left_out = List.keep_if(["offsets", "overheadSwitch"], |k| present(top.head, k))
		rigid : Try({ rigid : List(Str) }, _)
		rigid = Json.parse(top.head)
		water : Try({ water : F32 }, _)
		water = Json.parse(top.head)
		shadows : Try({ shadows : List(List(F32)) }, _)
		shadows = Json.parse(top.head)
		Ok({
			rig: h.rig,
			fps: if (h.fps > 0) h.fps else 30,
			frames,
			forms: List.prepend(others, good),
			groups,
			muscles: List.len(h.counts) - 1,
			camera: guide_of(h.camera),
			bounds: bounds_of(top.head),
			guides,
			regions,
			prop,
			stationary: match still {
				Ok(s) => [s.stationary]
				Err(_) => []
			},
			pieces: if (present(top.head, "pieces")) pieces_of(top.head) else [],
			parts: if (present(top.head, "parts")) parts_of(top.head) else [],
			rigid: match rigid {
				Ok(r) => r.rigid
				Err(_) => []
			},
			water: match water {
				Ok(w) => Water(w.water)
				Err(_) => NoWater
			},
			shadows: match shadows {
				Ok(s) => List.keep_oks(
					s.shadows,
					|row| match row {
						[x, z, r, ..] => Ok({ x, z, radius: r })
						_ => Err(NotAShadow)
					},
				)
				Err(_) => []
			},
			left_out,
		})
	}

	floats : List(U8), U64, U64 -> List(F32)
	floats = |b, off, count| loop(0, count, List.with_capacity(count), |acc, i| List.append(acc, f32_at(b, off + 4 * i)))

	shorts : List(U8), Slice -> List(U64)
	shorts = |b, s| loop(0, s.len // 2, List.with_capacity(s.len // 2), |acc, i| List.append(acc, u16_at(b, s.at + 2 * i)))

	# a little-endian sixteen-bit signed number
	s16_at : List(U8), U64 -> F32
	s16_at = |b, o| {
		u = u16_at(b, o)
		if (u >= 32768) u.to_f32() - 65536 else u.to_f32()
	}

	# Poses written as four sixteen-bit quaternion parts over 32767 and three
	# sixteen-bit translation parts in steps of `step` metres.
	packed_matrices : List(U8), U64, U64, F32 -> List(M)
	packed_matrices = |b, at, n, step|
		loop(
			0,
			n,
			List.with_capacity(n),
			|acc, s| {
				o = at + 14 * s
				q0 = { x: s16_at(b, o), y: s16_at(b, o + 2), z: s16_at(b, o + 4), w: s16_at(b, o + 6) }
				len = F32.sqrt(q0.x * q0.x + q0.y * q0.y + q0.z * q0.z + q0.w * q0.w)
				q = if (len > 0) { x: q0.x / len, y: q0.y / len, z: q0.z / len, w: q0.w / len } else { x: 0, y: 0, z: 0, w: 1 }
				t = v3(s16_at(b, o + 8) * step, s16_at(b, o + 10) * step, s16_at(b, o + 12) * step)
				List.append(acc, matrix_of(q, t))
			},
		)

	# the matrix that turns by the unit quaternion q, then moves by t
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

	matrices : List(U8), U64, U64 -> List(M)
	matrices = |b, at, n|
		loop(
			0,
			n,
			List.with_capacity(n),
			|acc, s| {
				o = at + 48 * s
				f = |k| f32_at(b, o + 4 * k)
				List.append(acc, { a: f(0), b: f(1), c: f(2), d: f(3), e: f(4), f: f(5), g: f(6), h: f(7), i: f(8), j: f(9), k: f(10), l: f(11) })
			},
		)

	# The muscle group of every body triangle. `counts` gives each group's
	# share of the body's indices, the rest of the body first; `faces` lists
	# the triangles of each muscle, group by group.
	muscle_groups : List(U8), Slice, List(U64), U64, Str -> Try(List(U8), Why)
	muscle_groups = |b, faces, counts, tris_n, file| {
		named = List.drop_first(counts, 1)
		marked = List.fold(named, 0, |s, c| s + c // 3)
		if List.fold(counts, 0, |s, c| s + c) != 3 * tris_n {
			Err(Corrupt("the muscle groups of ${file} are not the body's triangles"))
		} else if marked != faces.len // 2 or List.len(named) > 250 {
			Err(Corrupt("the muscle groups of ${file} do not add up"))
		} else {
			# keys (triangle, group), sorted by triangle
			keyed = List.fold(
				named,
				{ at: 0, group: 1, keys: List.with_capacity(marked) },
				|st, c| {
					keys = loop(st.at, st.at + c // 3, st.keys, |acc, i| List.append(acc, u16_at(b, faces.at + 2 * i) * key_unit + st.group))
					{ at: st.at + c // 3, group: st.group + 1, keys }
				},
			)
			if List.any(keyed.keys, |k| k // key_unit >= tris_n) {
				Err(Corrupt("a muscle of ${file} names a triangle the body does not have"))
			} else {
				Ok(List.map(firsts(sort_u64(keyed.keys), tris_n, 0), |g| g.to_u8_wrap()))
			}
		}
	}

	# `bounds` is [[x, y, z], [x, y, z]], the low corner and the high one.
	bounds_of : Str -> [NoBounds, Within({ lo : V3, hi : V3 })]
	bounds_of = |head| {
		parsed : Try({ bounds : List(List(F32)) }, _)
		parsed = Json.parse(head)
		match parsed {
			Ok({ bounds: [[a, b, c], [d, e, f]] }) => Within({ lo: v3(a, b, c), hi: v3(d, e, f) })
			_ => NoBounds
		}
	}

	# `parts` is a list of [shape, width, depth, colour], a part that moves
	# with the form, or the same and both ends, one that stands still. The
	# moving parts are numbered in order, as the form's arrays hold them.
	parts_of : Str -> List(Part)
	parts_of = |head| {
		parsed : Try({ parts : List(List(F32)) }, _)
		parsed = Json.parse(head)
		rows = match parsed {
			Ok(p) => p.parts
			Err(_) => []
		}
		folded = List.fold(
			rows,
			{ moving: 0, out: [] },
			|st, row| {
				at = |i| List.get(row, i).ok_or(0)
				shape = if (at(0) < 0.5) Cylinder else if (at(0) < 1.5) Box else Ball
				colour = List.get(row, 3).ok_or(13421772).floor_to_u64_try().ok_or(13421772)
				if List.len(row) >= 10 {
					{ ..st, out: List.append(st.out, { shape, width: at(1), depth: at(2), colour, ends: Fixed(v3(at(4), at(5), at(6)), v3(at(7), at(8), at(9))) }) }
				} else if List.len(row) >= 4 {
					{ moving: st.moving + 1, out: List.append(st.out, { shape, width: at(1), depth: at(2), colour, ends: Moving(st.moving) }) }
				} else {
					st
				}
			},
		)
		folded.out
	}

	# `pieces` is a list of [name, x, y, z, qx, qy, qz, qw].
	pieces_of : Str -> List(Piece)
	pieces_of = |head|
		match Str.split_first(head, "\"pieces\":[[") {
			Ok(cut0) => {
				body = match Str.split_first(cut0.after, "]]") {
					Ok(cut) => cut.before
					Err(_) => ""
				}
				List.keep_oks(
					Str.split_on(body, "],["),
					|entry| {
						parts = Str.split_on(entry, ",")
						name = Str.replace_each(List.first(parts).ok_or(""), "\"", "")
						n = List.map(List.drop_first(parts, 1), |t| F32.from_str(Str.trim(t)).ok_or(0))
						at = |i| List.get(n, i).ok_or(0)
						if (List.len(n) == 7 and name != "") Ok({ name, at: v3(at(0), at(1), at(2)), turn: { x: at(3), y: at(4), z: at(5), w: at(6) } }) else Err(NotAPiece)
					},
				)
			}
			Err(_) => []
		}

	# --- equipment -------------------------------------------------------------
	KitHead : { layout : Dict(Str, List(U64)), counts : List(U64), colors : List(U64) }

	read_kit : Str, List(U8), Str -> Try(Kit, Why)
	read_kit = |head_text, b, file| {
		head : Try(KitHead, _)
		head = Json.parse(head_text)
		h = head ? |_| Corrupt("the header of ${file} is not equipment's")
		size = List.len(b)
		# points written as sixteen-bit steps of `step` metres from the low
		# corner `low`, normals as three signed bytes over 127; or as floats
		packed : Try({ step : F32, low : List(F32) }, _)
		packed = Json.parse(head_text)
		(pos_unit, nrm_unit) = match packed {
			Ok(_) => (6, 3)
			Err(_) => (12, 12)
		}
		pos_at = slice(h.layout, "positions", 0, size, pos_unit, file)?
		nrm_at = slice(h.layout, "normals", 0, size, nrm_unit, file)?
		idx_at = slice(h.layout, "indices", 0, size, 6, file)?
		n = pos_at.len // pos_unit
		idx_n = idx_at.len // 2
		s8 = |o| {
			u = u8_at(b, o)
			(if (u >= 128) u.to_f32() - 256 else u.to_f32()) / 127
		}
		vecs = |s| loop(0, n, List.with_capacity(n), |acc, v| List.append(acc, v3(f32_at(b, s.at + 12 * v), f32_at(b, s.at + 12 * v + 4), f32_at(b, s.at + 12 * v + 8))))
		(points, normals) = match packed {
			Ok(p) => {
				low = |i| List.get(p.low, i).ok_or(0)
				ps = loop(0, n, List.with_capacity(n), |acc, v| List.append(acc, v3(low(0) + p.step * u16_at(b, pos_at.at + 6 * v).to_f32(), low(1) + p.step * u16_at(b, pos_at.at + 6 * v + 2).to_f32(), low(2) + p.step * u16_at(b, pos_at.at + 6 * v + 4).to_f32())))
				ns = loop(0, n, List.with_capacity(n), |acc, v| List.append(acc, v3(s8(nrm_at.at + 3 * v), s8(nrm_at.at + 3 * v + 1), s8(nrm_at.at + 3 * v + 2))))
				(ps, ns)
			}
			Err(_) => (vecs(pos_at), vecs(nrm_at))
		}
		indices = loop(0, idx_n, List.with_capacity(idx_n), |acc, i| List.append(acc, u16_at(b, idx_at.at + 2 * i).to_u32_wrap()))
		if nrm_at.len // nrm_unit != n {
			Err(Corrupt("${file} has a normal for some points only"))
		} else if List.any(indices, |i| i.to_u64() >= n) {
			Err(Corrupt("${file} points past its own arrays"))
		} else if List.fold(h.counts, 0, |s, c| s + c) != idx_n or List.len(h.colors) != List.len(h.counts) {
			Err(Corrupt("the colours of ${file} do not add up"))
		} else {
			# a point takes the colour of the first group that names it
			ends = List.fold(h.counts, { sum: 0, out: [] }, |st, c| { sum: st.sum + c, out: List.append(st.out, st.sum + c) })
			group_at = |i| List.fold_until(ends.out, 0, |g, e| if (i < e) Break(g) else Continue(g + 1))
			first_use = firsts(sort_u64(List.map_with_index(indices, |v, i| v.to_u64() * key_unit + i)), n, idx_n)
			group = List.map(first_use, |i| if (i >= idx_n) 0 else group_at(i).to_u8_wrap())
			Ok({ pos: points, nrm: normals, group, colours: h.colors, counts: h.counts, indices })
		}
	}
}
