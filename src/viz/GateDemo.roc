# The demo modules held to a small body made here in code: nine skin points
# on four joints, four triangles, and a clip of two poses. Every file the
# window reads is built byte by byte, so each way a file can be short or
# wrong is tried without a real demo file.
import DemoData
import DemoPose
import DemoView
import DemoLod
import DemoDraw
import DemoCatalog

GateDemo :: [].{
	# --- bytes -------------------------------------------------------------------
	le16 : U64 -> List(U8)
	le16 = |v| [(v % 256).to_u8_wrap(), ((v // 256) % 256).to_u8_wrap()]

	le32 : U64 -> List(U8)
	le32 = |v| List.concat(le16(v % 65536), le16(v // 65536))

	lef : F32 -> List(U8)
	lef = |x| le32(F32.to_bits(x).to_u64())

	cat : List(List(U8)) -> List(U8)
	cat = |parts| List.join(parts)

	# --- the body ------------------------------------------------------------------
	joint_names : List(Str)
	joint_names = ["pelvis", "chest", "upperL", "gripL"]

	# Where each point is with the body at rest, and its pulls: joint and
	# weight. The hand (gripL) holds its points in its own axes, whose
	# origin is at hand_origin.
	hand_origin : DemoData.V3
	hand_origin = { x: 0.5, y: 2.5, z: 0 }

	points : List({ at : DemoData.V3, pulls : List((U64, F32)) })
	points = [
		{ at: { x: 0, y: 0, z: 0 }, pulls: [(1, 1)] },
		{ at: { x: 1, y: 0, z: 0 }, pulls: [(1, 1)] },
		{ at: { x: 0, y: 0, z: 1 }, pulls: [(1, 1)] },
		{ at: { x: 1, y: 0, z: 1 }, pulls: [(1, 1)] },
		{ at: { x: 0, y: 1, z: 0 }, pulls: [(1, 0.5), (2, 0.5)] },
		{ at: { x: 1, y: 1, z: 0 }, pulls: [(1, 0.5), (2, 0.5)] },
		{ at: { x: 0.5, y: 2, z: 0 }, pulls: [(2, 1)] },
		{ at: { x: 0.5, y: 3, z: 0 }, pulls: [(2, 0.5), (3, 0.5)] },
		{ at: { x: 1, y: 3.5, z: 0 }, pulls: [(3, 1)] },
	]

	triangles : List(U64)
	triangles = [0, 2, 1, 1, 2, 3, 4, 5, 6, 6, 7, 8]

	infl_bytes : List(U8)
	infl_bytes = List.join(
		List.map(
			points,
			|p|
				List.join(
					List.map(
						p.pulls,
						|(j, w)| {
							local = if (j == 3) DemoPose.sub(p.at, hand_origin) else p.at
							cat([lef(w * local.x), lef(w * local.y), lef(w * local.z), lef(w)])
						},
					),
				),
		),
	)

	rig_arrays : { bytes : List(U8), head : Str }
	rig_arrays = {
		weld = List.join(List.map(List.map_with_index(points, |_, i| i), le16))
		uv = List.join(List.map(List.map_with_index(points, |_, i| i), |i| List.concat(le16(i * 1000), le16(65535 - i * 1000))))
		idx = List.join(List.map(triangles, le16))
		spans = List.map(points, |p| List.len(p.pulls).to_u8_wrap())
		bones = List.join(List.map(points, |p| List.map(p.pulls, |(j, _)| j.to_u8_wrap())))
		parts = [("weld", weld), ("uv", uv), ("indices", idx), ("spans", spans), ("bones", bones), ("bind", infl_bytes)]
		laid = List.fold(parts, { at: 0, text: [], bytes: [] }, |st, (name, b)| { at: st.at + List.len(b), text: List.append(st.text, "\"${name}\":[${U64.to_str(st.at)},${U64.to_str(List.len(b))}]"), bytes: List.concat(st.bytes, b) })
		names = Str.join_with(List.map(joint_names, |j| "\"${j}\""), ",")
		{ bytes: laid.bytes, head: "{\"layout\":{${Str.join_with(laid.text, ",")}},\"joints\":[${names}],\"counts\":[12],\"colors\":[1]}" }
	}

	rig : Try(DemoData.Rig, DemoData.Why)
	rig = DemoData.read_rig(rig_arrays.head, rig_arrays.bytes, "body.bin")

	the_rig : DemoData.Rig
	the_rig = match rig {
		Ok(r) => r
		Err(_) => { joints: [], infl: [], pts: [], tris: [], adj_at: [], adj: [], drawn: [], indices: [] }
	}

	# --- the clip ------------------------------------------------------------------
	identity : List(F32)
	identity = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]

	# up by one metre
	raised : List(F32)
	raised = [1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 1, 0]

	# the hand at rest: its own axes carried to its place on the body
	hand : List(F32)
	hand = [1, 0, 0, 0.5, 0, 1, 0, 2.5, 0, 0, 1, 0]

	# a quarter turn about z through the arm's pivot (0.5, 1, 0)
	arm_turned : List(F32)
	arm_turned = [0, -1, 0, 1.5, 1, 0, 0, 0.5, 0, 0, 1, 0]

	pose_bytes : List(List(F32)) -> List(U8)
	pose_bytes = |mats| List.join(List.map(List.join(mats), lef))

	# The clip's arrays, then its header naming each; `drop` leaves one out
	# and `cut` ends the file early by that many bytes.
	clip_bytes : { drop : Str, cut : U64, magic : Str } -> List(U8)
	clip_bytes = |how| {
		good = pose_bytes([identity, identity, identity, hand, raised, raised, arm_turned, hand])
		knees = pose_bytes([identity, identity, identity, hand, identity, identity, identity, hand])
		arrays = [
			("depth", cat([lef(0), lef(0.5), lef(1), lef(0.5)])),
			("good", good),
			("goodBar", cat([lef(0), lef(1), lef(0), lef(0), lef(2), lef(0)])),
			("knees", knees),
			("faces", le16(0)),
			("kneesL", le16(0)),
			("kneesR", le16(3)),
		]
		kept = List.keep_if(arrays, |(name, _)| name != how.drop)
		laid = List.fold(kept, { at: 0, text: [], bytes: [] }, |st, (name, b)| { at: st.at + List.len(b), text: List.append(st.text, "\"${name}\":[${U64.to_str(st.at)},${U64.to_str(List.len(b))}]"), bytes: List.concat(st.bytes, b) })
		view = "{\"center\":[0,1,0],\"from\":[0,0,1],\"height\":4,\"width\":2}"
		guide = "{\"center\":[0,0.5,0],\"from\":[1,0,0],\"height\":2,\"width\":1,\"radius\":0.5}"
		head = "{\"rig\":\"body\",\"fps\":30,\"paths\":{\"good\":\"good\",\"knees\":\"knees\",\"tempo\":\"good\"},\"timings\":null,\"counts\":[9,3],\"colors\":[1,2],\"camera\":${view},\"guides\":{\"knees\":${guide}},\"prop\":\"bell\",\"rigid\":[\"x\"],\"bounds\":[[-1,0,-1],[1,3.5,1]],\"layout\":{${Str.join_with(laid.text, ",")}}}"
		raw = Str.to_utf8(head)
		start = (8 + List.len(raw) + 15) // 16 * 16
		whole = cat([Str.to_utf8(how.magic), le32(start), raw, List.repeat(32, start - 8 - List.len(raw)), laid.bytes])
		List.take_first(whole, List.len(whole) - how.cut)
	}

	plain : { drop : Str, cut : U64, magic : Str }
	plain = { drop: "", cut: 0, magic: "TTF1" }

	clip_of : { drop : Str, cut : U64, magic : Str } -> Try(DemoData.Clip, DemoData.Why)
	clip_of = |how| DemoData.read_clip(clip_bytes(how), { joints: 4, tris: 4 }, "clip.bin")

	the_clip : DemoData.Clip
	the_clip = match clip_of(plain) {
		Ok(c) => c
		Err(_) => { rig: "", fps: 0, frames: 0, forms: [], groups: [], muscles: 0, camera: { center: DemoData.origin, from: DemoData.origin, height: 0, width: 0, radius: 0 }, guides: [], regions: [], prop: NoProp, stationary: [], pieces: [], left_out: [], bounds: NoBounds }
	}

	form : Str -> DemoData.Form
	form = |id| List.find_first(the_clip.forms, |f| f.id == id).ok_or({ id: "", keys: 0, poses: [], bar: [], depth: [], rate: 0 })

	near : F32, F32 -> Bool
	near = |a, b| F32.abs(a - b) < 0.0001

	near3 : DemoData.V3, DemoData.V3 -> Bool
	near3 = |p, q| near(p.x, q.x) and near(p.y, q.y) and near(p.z, q.z)

	at : List(DemoData.V3), U64 -> DemoData.V3
	at = |l, i| List.get(l, i).ok_or({ x: -99, y: -99, z: -99 })

	rest_points : List(DemoData.V3)
	rest_points = List.map(points, |p| p.at)
}

# --- the body is read whole --------------------------------------------------------
expect List.len(GateDemo.the_rig.pts) == 9 and List.len(GateDemo.the_rig.tris) == 4 and List.len(GateDemo.the_rig.drawn) == 9

# every point lists exactly the triangles it is a corner of
expect GateDemo.the_rig.adj_at == [0, 1, 3, 5, 6, 7, 8, 10, 11, 12] and GateDemo.the_rig.adj == [0, 0, 1, 0, 1, 1, 2, 2, 2, 3, 3, 3]

# the hand carries its points in its own axes, the other joints in the body's
expect List.map(GateDemo.the_rig.joints, |j| j.own_axes) == [Bool.False, Bool.False, Bool.False, Bool.True]

# the arm turns where it meets the chest: the middle of the two points both move
expect match List.get(GateDemo.the_rig.joints, 2) {
	Ok(j) => j.pivoted and GateDemo.near3(j.pivot, { x: 0.5, y: 1, z: 0 })
	Err(_) => Bool.False
}

# a point the arm shares with the chest blends as the arm does; one the hand
# shares does not, since the hand's axes are not the body's
expect List.map(GateDemo.the_rig.pts, |p| p.arm) == [Bool.False, Bool.False, Bool.False, Bool.False, Bool.True, Bool.True, Bool.False, Bool.False, Bool.False]

# --- a body that is short or wrong says why ------------------------------------------
expect DemoData.read_rig(GateDemo.rig_arrays.head, List.take_first(GateDemo.rig_arrays.bytes, 40), "body.bin") == Err(Short("body.bin"))
expect DemoData.read_rig("{\"joints\":[]}", GateDemo.rig_arrays.bytes, "body.bin") == Err(Corrupt("the header of body.bin is not the body's"))
expect DemoData.read_rig("not json", [], "body.bin") == Err(Corrupt("the header of body.bin is not the body's"))
expect {
	# a triangle that names a vertex past the last
	bytes = List.concat(List.take_first(GateDemo.rig_arrays.bytes, 54), List.concat(GateDemo.le16(40), List.drop_first(GateDemo.rig_arrays.bytes, 56)))
	DemoData.read_rig(GateDemo.rig_arrays.head, bytes, "body.bin") == Err(Corrupt("body.bin points past its own arrays"))
}

# --- the clip -------------------------------------------------------------------------
expect GateDemo.the_clip.frames == 4 and GateDemo.the_clip.muscles == 1 and GateDemo.the_clip.rig == "body"

# the right form first, each mistake after; a tempo mistake with no timing of
# its own is the right form at double speed
expect List.map(GateDemo.the_clip.forms, |f| (f.id, f.keys, f.rate)) == [("good", 2, 1), ("knees", 2, 1), ("tempo", 2, 2)]

# the first triangle belongs to the muscle, the rest to the body
expect GateDemo.the_clip.groups == [1, 0, 0, 0]

expect GateDemo.the_clip.regions == [{ name: "knees", left: [0], right: [3] }]
expect List.map(GateDemo.the_clip.guides, |g| (g.id, g.guide.radius)) == [("knees", 0.5)]
expect GateDemo.the_clip.prop == Bar("bell")

# a moving machine part is named as left out, not dropped in silence
expect GateDemo.the_clip.left_out == ["rigid"]

expect DemoData.clip_rig(GateDemo.clip_bytes(GateDemo.plain), "clip.bin") == Ok("body")

# --- a clip that is short or wrong says why --------------------------------------------
expect GateDemo.clip_of({ ..GateDemo.plain, cut: 3 }) == Err(Short("clip.bin"))
expect GateDemo.clip_of({ ..GateDemo.plain, magic: "PNG!" }) == Err(Corrupt("clip.bin is not a demo clip"))
expect GateDemo.clip_of({ ..GateDemo.plain, drop: "faces" }) == Err(Corrupt("clip.bin has no faces"))
expect GateDemo.clip_of({ ..GateDemo.plain, drop: "good" }) == Err(Corrupt("clip.bin has no good"))
expect DemoData.read_clip([1, 2, 3], { joints: 4, tris: 4 }, "clip.bin") == Err(Short("clip.bin"))
expect DemoData.read_clip(GateDemo.clip_bytes(GateDemo.plain), { joints: 4, tris: 5 }, "clip.bin") == Err(Corrupt("the muscle groups of clip.bin are not the body's triangles"))

# every reason reads as a sentence
expect DemoData.say(Short("clip.bin")) == "The demo file clip.bin ends early."
expect DemoData.say(NoFile("rigs/body.bin")) == "The demo file rigs/body.bin is not there."

# --- posing and the skin ------------------------------------------------------------------
# at rest every point is where the body says
expect {
	posed = DemoPose.pose(GateDemo.the_rig, GateDemo.form("good"), 0)
	moved = DemoPose.skin(GateDemo.the_rig, posed.mats)
	List.map2(moved, GateDemo.rest_points, GateDemo.near3) == List.repeat(Bool.True, 9)
}

# at the bottom of the path the chest is up a metre and the arm turned a
# quarter about its pivot; the shared points follow both halves
expect {
	posed = DemoPose.pose(GateDemo.the_rig, GateDemo.form("good"), 2)
	moved = DemoPose.skin(GateDemo.the_rig, posed.mats)
	GateDemo.near3(GateDemo.at(moved, 0), { x: 0, y: 1, z: 0 }) and GateDemo.near3(GateDemo.at(moved, 6), { x: -0.5, y: 1, z: 0 }) and GateDemo.near3(posed.bar, { x: 0, y: 2, z: 0 })
}

# halfway along the path the arm's pivot keeps its place, and a point of the
# arm keeps its distance from it, where a plain mix of matrices would pull
# the point in
expect {
	posed = DemoPose.pose(GateDemo.the_rig, GateDemo.form("good"), 1)
	m = List.get(posed.mats, 2).ok_or(DemoPose.zero_m)
	pivot = DemoPose.apply(m, { x: 0.5, y: 1, z: 0 })
	tip = DemoPose.apply(m, { x: 0.5, y: 2, z: 0 })
	GateDemo.near3(pivot, { x: 0.5, y: 1, z: 0 }) and GateDemo.near(DemoPose.length(DemoPose.sub(tip, pivot)), 1)
}

# a clip frame between two frames takes the place between theirs, and past
# the last carries on at the last step
expect GateDemo.near(DemoPose.depth_at([0, 0.5, 1, 0.5], 1.5), 0.75)
expect GateDemo.near(DemoPose.depth_at([0, 0.25, 0.5, 0.75], 3.5), 0.875)
expect GateDemo.near(DemoPose.depth_at([], 2), 0)

# the flat square faces up, and its corner's normal is one long
expect {
	n = DemoPose.normal_at(GateDemo.the_rig, DemoPose.faces(GateDemo.the_rig, GateDemo.rest_points), 0)
	GateDemo.near3(n, { x: 0, y: 1, z: 0 })
}

# --- colour -------------------------------------------------------------------------------
# the muscle's colour is strongest on its own triangle and fades away from it
expect {
	m = DemoPose.muscle_paint(GateDemo.the_rig, GateDemo.the_clip.groups, [1])
	a = List.get(m, 0).ok_or(0)
	far = List.get(m, 8).ok_or(1)
	a > 0.3 and far < 0.01
}

# a muscle with no share paints nothing
expect List.all(DemoPose.muscle_paint(GateDemo.the_rig, GateDemo.the_clip.groups, [0]), |v| v == 0)

# a mark is full at the middle of its region and nothing far from it
expect {
	k = DemoPose.mark_paint(GateDemo.rest_points, { name: "knees", left: [0], right: [3] }, 0.5)
	List.get(k, 0).ok_or(0) == 1 and List.get(k, 3).ok_or(0) == 1 and List.get(k, 8).ok_or(1) == 0
}

expect DemoPose.to_u8(300) == 255 and DemoPose.to_u8(-4) == 0 and DemoPose.to_u8(127.6) == 128

# --- the view -----------------------------------------------------------------------------
# the eye looks from where the view says, at its centre, when the stage
# fills the window
expect {
	e = DemoView.eye(GateDemo.the_clip.camera, DemoView.no_turn, { x: 0, y: 0, w: 400, h: 400 }, { w: 400, h: 400 }, NoBounds)
	d = DemoPose.normalize(DemoPose.sub(e.position, e.target))
	GateDemo.near3(e.target, { x: 0, y: 1, z: 0 }) and GateDemo.near3(d, { x: 0, y: 0, z: 1 })
}

# a stage on the window's right half moves the view's centre right on screen
expect {
	e = DemoView.eye(GateDemo.the_clip.camera, DemoView.no_turn, { x: 200, y: 0, w: 200, h: 400 }, { w: 400, h: 400 }, NoBounds)
	e.target.x < 0 and GateDemo.near(e.target.y, 1)
}

# a drag turns and tilts within its limits; the wheel zooms within its own
expect (DemoView.drag(DemoView.no_turn, 0, 10000)).pitch == 1.0
expect (DemoView.drag(DemoView.no_turn, 0, -10000)).pitch == -0.35
expect GateDemo.near((DemoView.drag(DemoView.no_turn, 125, 0)).yaw, 1)
expect (DemoView.wheel(DemoView.no_turn, 100)).zoom == 4 and (DemoView.wheel(DemoView.no_turn, -100)).zoom == 0.6

# the clock walks the frames at the speed asked, starts over at the end, and
# stands still when paused
expect GateDemo.near(DemoView.advance(0, 0.1, { fps: 30, rate: 1, speed: 0.5, frames: 120, playing: Bool.True }), 1.5)
expect GateDemo.near(DemoView.advance(119, 0.1, { fps: 30, rate: 2, speed: 1, frames: 120, playing: Bool.True }), 5)
expect DemoView.advance(7, 0.1, { fps: 30, rate: 1, speed: 1, frames: 120, playing: Bool.False }) == 7

# a mistake's view is its own guide, and a mistake with none keeps the clip's
expect (DemoView.guide_for(GateDemo.the_clip, Wrong("knees"))).radius == 0.5
expect (DemoView.guide_for(GateDemo.the_clip, Right("heels"))).height == 4

# --- the lighter body ---------------------------------------------------------------------
# cubes smaller than any gap keep every triangle; one cube around the whole
# body folds every triangle flat, and every point then stands for the first
expect {
	fine = DemoLod.reduce(GateDemo.the_rig, GateDemo.the_clip.groups, GateDemo.rest_points, 0.0001)
	coarse = DemoLod.reduce(GateDemo.the_rig, GateDemo.the_clip.groups, GateDemo.rest_points, 100)
	List.len(fine.rig.tris) == 4 and fine.groups == [1, 0, 0, 0] and List.is_empty(coarse.rig.tris) and List.all(coarse.point_of, |p| p == 0)
}

# two points in one cube move as one, so the triangles they share fold and
# the rest keep their corners
expect {
	r = DemoLod.reduce(GateDemo.the_rig, GateDemo.the_clip.groups, GateDemo.rest_points, 1.2)
	List.len(r.rig.tris) < 4 and List.all(r.rig.tris, |t| t.a != t.b and t.b != t.c and t.a != t.c)
}

# --- the drawing part's pure pieces ----------------------------------------------------------
expect DemoDraw.skin_name("body-grip-female") == "female.png"
expect match DemoCatalog.read("[{\"id\":\"a\",\"name\":\"A\",\"muscles\":[{\"name\":\"Quads\",\"share\":0.5}],\"mistakes\":[{\"id\":\"knees\",\"label\":\"Knees cave in\",\"region\":\"knees\"}]}]") {
	Ok([e]) => DemoDraw.facts_of(e) == { shares: [0.5], regions: [{ id: "knees", region: "knees" }] }
	_ => Bool.False
}

# a body whose triangles are wound as their neighbours are keeps every one
expect {
	o = DemoPose.orient(GateDemo.the_rig, GateDemo.rest_points)
	o.flipped == 0 and List.take_first(o.rig.indices, 12) == GateDemo.the_rig.indices
}

expect GateDemo.the_clip.bounds == Within({ lo: { x: -1, y: 0, z: -1 }, hi: { x: 1, y: 3.5, z: 1 } })

# a turned eye centres the clip's bounds as it sees them: turned a quarter
# from the front, it looks along x, and bounds that reach from z = 0 to 2
# put the centre at z = 1, wherever the view's own centre was
expect {
	g = { center: { x: 0, y: 1, z: 0 }, from: { x: 0, y: 0, z: 1 }, height: 2, width: 1, radius: 0.1 }
	e = DemoView.eye(g, { yaw: 1.5707963, pitch: 0, zoom: 1 }, { x: 0, y: 0, w: 400, h: 400 }, { w: 400, h: 400 }, Within({ lo: { x: 0, y: 0, z: 0 }, hi: { x: 2, y: 2, z: 2 } }))
	GateDemo.near3(e.target, { x: 0, y: 1, z: 1 })
}

# a triangle with a side no other triangle shares is drawn from behind too:
# the nine-point body is open everywhere, so each of its four triangles is,
# and a sorted list is searched by halving
expect {
	o = DemoPose.orient(GateDemo.the_rig, GateDemo.rest_points)
	o.edged == 4 and List.drop_first(o.rig.indices, 12) == [0, 1, 2, 1, 3, 2, 4, 6, 5, 6, 8, 7]
}
expect DemoPose.has_sorted([1, 3, 5, 9], 5) and !(DemoPose.has_sorted([1, 3, 5, 9], 4)) and !(DemoPose.has_sorted([], 4))
expect DemoPose.lone_sides([{ a: 0, b: 1, c: 2 }, { a: 2, b: 1, c: 3 }]) == [DemoPose.side_key(0, 1), DemoPose.side_key(0, 2), DemoPose.side_key(1, 3), DemoPose.side_key(2, 3)]
