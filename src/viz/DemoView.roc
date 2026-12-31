# How a lift's demo is looked at and timed: the eye that frames the clip's
# view in the stage, turned and zoomed by the pointer, the ease from one view
# to another, and the clock that walks the clip's frames at the chosen speed.
# Pure.
import DemoData
import DemoPose

DemoView :: [].{
	V3 : DemoData.V3
	Guide : DemoData.Guide

	# What the page asks of the demo each frame.
	#  - box: the stage in window points; the body is fitted and clipped to it
	#  - mistake: the mistake to show, by its catalogue id, and which form
	#    plays; with None the right form plays in the clip's whole view
	#  - muscle: the muscles to colour: all by their catalogue share, one of
	#    them (0 is the first, in the catalogue's order), or none
	#  - playing, speed: the clock; 1 is the clip's own speed
	Ask : {
		box : Rect,
		mistake : [None, Wrong(Str), Right(Str)],
		muscle : [All, One(U64), NoMuscle],
		playing : Bool,
		speed : F32,
	}

	Rect : { x : F32, y : F32, w : F32, h : F32 }

	# the athlete's turn on top of the clip's view
	Turn : { yaw : F32, pitch : F32, zoom : F32 }

	no_turn : Turn
	no_turn = { yaw: 0, pitch: 0, zoom: 1 }

	# radians a point of pointer travel turns the body
	turn_per_point : F32
	turn_per_point = 0.008

	# A drag of dx, dy points: across turns the body about the upright, up
	# and down tilts the eye, which stays between a little below the hips and
	# well above the head.
	drag : Turn, F32, F32 -> Turn
	drag = |t, dx, dy| {
		yaw0 = t.yaw + dx * turn_per_point
		two_pi = 6.2831853.F32
		yaw = if (yaw0 > two_pi) yaw0 - two_pi else if (yaw0 < -two_pi) yaw0 + two_pi else yaw0
		{ ..t, yaw, pitch: F32.max(-0.35, F32.min(1.0, t.pitch + dy * turn_per_point)) }
	}

	# A wheel step zooms by a tenth, from 0.6 to 4 times the clip's view.
	wheel : Turn, F32 -> Turn
	wheel = |t, steps| { ..t, zoom: F32.max(0.6, F32.min(4, t.zoom * F32.pow(1.1, steps))) }

	# The camera's slow sway while the movement plays: `t` seconds into its
	# swing, `amp` its share of the full swing, eased in so it starts from
	# rest, and `idle` the seconds since the athlete last turned or zoomed
	# the body.
	Sway : { t : F32, amp : F32, idle : F32 }

	# the sway of a demo just opened: at rest, free to start
	no_sway : Sway
	no_sway = { t: 0, amp: 0, idle: sway_wait }

	# radians the camera swings each way about the upright, small enough that
	# a back's angle and a squat's depth read the same through the swing
	sway_reach : F32
	sway_reach = 0.22

	# seconds for one swing there and back
	sway_period : F32
	sway_period = 26

	# seconds the sway takes to reach its full swing
	sway_ease : F32
	sway_ease = 3

	# seconds after the athlete turns or zooms the body before it sways again
	sway_wait : F32
	sway_wait = 60

	# The sway a frame of `dt` seconds on. It moves only while `free` (the
	# movement plays, with no mistake shown); otherwise it holds where it is,
	# so a paused frame stays still. A turn or a zoom (`touched`) ends it
	# where it stands, and `sway_yaw` of what it ended at is the caller's to
	# keep, so the body does not jump. A frame that moves no time, as every
	# frame of a still window does, leaves it as it was.
	sway_step : Sway, { dt : F32, free : Bool, touched : Bool } -> Sway
	sway_step = |s, i|
		if i.touched {
			{ t: 0, amp: 0, idle: 0 }
		} else if i.dt <= 0 {
			s
		} else {
			idle = F32.min(sway_wait, s.idle + i.dt)
			if i.free and idle >= sway_wait {
				t = s.t + i.dt
				{ t: if (t >= sway_period) t - sway_period else t, amp: F32.min(1, s.amp + i.dt / sway_ease), idle }
			} else {
				{ ..s, idle }
			}
		}

	# the yaw the sway adds, in radians
	sway_yaw : Sway -> F32
	sway_yaw = |s| {
		x = s.amp
		sway_reach * x * x * (3 - 2 * x) * F32.sin(2 * 3.14159265 * s.t / sway_period)
	}

	# The eye of roc-ray's 3D camera.
	Eye : { position : V3, target : V3, up : V3, fovy : F32 }

	# A long lens keeps the body's proportions close to a drawing's.
	fovy : F32
	fovy = 6

	# The box the clip's movement keeps within, or none for a clip that does
	# not say.
	Bounds : [NoBounds, Within({ lo : V3, hi : V3 })]

	# the box both boxes fill; none adds nothing
	union : Bounds, Bounds -> Bounds
	union = |a, b|
		match (a, b) {
			(Within(p), Within(q)) => Within({ lo: { x: F32.min(p.lo.x, q.lo.x), y: F32.min(p.lo.y, q.lo.y), z: F32.min(p.lo.z, q.lo.z) }, hi: { x: F32.max(p.hi.x, q.hi.x), y: F32.max(p.hi.y, q.hi.y), z: F32.max(p.hi.z, q.hi.z) } })
			(Within(_), NoBounds) => a
			(NoBounds, _) => b
		}

	# The direction from the body toward the camera: the guide's own, turned
	# about the upright by the yaw and tilted by the pitch, the tilt held
	# between a little below the hips and nearly overhead.
	seen_from : Guide, Turn -> V3
	seen_from = |g, t| {
		az = F32.atan2({ y: g.from.x, x: g.from.z }) + t.yaw
		el = F32.max(-0.6, F32.min(1.35, F32.asin(F32.max(-1, F32.min(1, DemoPose.normalize(g.from).y))) + t.pitch))
		{ x: F32.cos(el) * F32.sin(az), y: F32.sin(el), z: F32.cos(el) * F32.cos(az) }
	}

	# The eye that fits the view into the stage, seen through a window of
	# `win` points, turned and zoomed by `t`. With the clip's bounds it fits
	# and centres them as the eye sees them, so the movement fills the stage
	# from any direction; without them (a mistake's own view) it fits the
	# view's own height and width around its centre. The camera draws to the
	# whole window, so the eye slides sideways until that centre sits in the
	# middle of the stage. A machine larger than that view (`machine`, the
	# box its standing parts fill) widens it to take the machine in too, to
	# at most `machine_room` times the view, so the body stays the subject.
	eye : Guide, Turn, Rect, { w : F32, h : F32 }, Bounds, Bounds -> Eye
	eye = |g, t, box, win, bounds, machine| {
		dir = seen_from(g, t)
		right = DemoPose.normalize(DemoPose.cross({ x: 0, y: 1, z: 0 }, dir))
		up = DemoPose.cross(dir, right)
		seen =
			match bounds {
				Within(b) => {
					s = span_of(b, g.center, right, up)
					mid = DemoPose.add(DemoPose.scale(right, (s.lo_r + s.hi_r) / 2), DemoPose.scale(up, (s.lo_u + s.hi_u) / 2))
					{ center: DemoPose.add(g.center, mid), height: s.hi_u - s.lo_u, width: s.hi_r - s.lo_r }
				}
				_ => { center: g.center, height: g.height, width: g.width }
			}
		placed(g, t, box, win, seen, machine)
	}

	# The eye that fits `seen`, a view's centre and size, into the stage,
	# widened for a machine larger than it, as `eye` says.
	placed : Guide, Turn, Rect, { w : F32, h : F32 }, { center : V3, height : F32, width : F32 }, Bounds -> Eye
	placed = |g, t, box, win, seen, machine| {
		dir = seen_from(g, t)
		right = DemoPose.normalize(DemoPose.cross({ x: 0, y: 1, z: 0 }, dir))
		up = DemoPose.cross(dir, right)
		framed =
			match machine {
				Within(b) => {
					s = span_of(b, seen.center, right, up)
					hw = seen.width / 2
					hh = seen.height / 2
					cap_w = machine_room * seen.width
					cap_h = machine_room * seen.height
					lo_r = F32.max(F32.min(0 - hw, s.lo_r), hw - cap_w)
					hi_r = F32.min(F32.max(hw, s.hi_r), cap_w - hw)
					lo_u = F32.max(F32.min(0 - hh, s.lo_u), hh - cap_h)
					hi_u = F32.min(F32.max(hh, s.hi_u), cap_h - hh)
					mid = DemoPose.add(DemoPose.scale(right, (lo_r + hi_r) / 2), DemoPose.scale(up, (lo_u + hi_u) / 2))
					{ center: DemoPose.add(seen.center, mid), height: hi_u - lo_u, width: hi_r - lo_r }
				}
				NoBounds => seen
			}
		per_point = metres_per_point({ width: framed.width, height: framed.height }, box, t.zoom)
		half = fovy * 3.14159265 / 360
		dist = per_point * win.h / (2 * F32.tan(half))
		off_x = box.x + box.w / 2 - win.w / 2
		off_y = box.y + box.h / 2 - win.h / 2
		target = DemoPose.add(DemoPose.sub(framed.center, DemoPose.scale(right, off_x * per_point)), DemoPose.scale(up, off_y * per_point))
		{ position: DemoPose.add(target, DemoPose.scale(dir, dist)), target, up, fovy }
	}

	# The span of points around `center`, along an eye's right and up.
	span_pts : List(V3), V3, V3, V3 -> { lo_r : F32, hi_r : F32, lo_u : F32, hi_u : F32 }
	span_pts = |pts, center, right, up| {
		var $s = { lo_r: 1000, hi_r: -1000, lo_u: 1000, hi_u: -1000 }
		for p in pts {
			d = DemoPose.sub(p, center)
			r = DemoPose.dot(d, right)
			u = DemoPose.dot(d, up)
			$s = { lo_r: F32.min($s.lo_r, r), hi_r: F32.max($s.hi_r, r), lo_u: F32.min($s.lo_u, u), hi_u: F32.max($s.hi_u, u) }
		}
		$s
	}

	# As `eye`, fitting the points the movement reaches (`pts`, every frame of
	# every form on either body, with what it holds and its shadows) rather
	# than the box round them, which a lying body fills only along its
	# diagonal. The fit holds for the camera turned the sway's reach either
	# way, so it stays still while the camera sways by `sway` radians.
	eye_on : Guide, Turn, F32, Rect, { w : F32, h : F32 }, List(V3), Bounds -> Eye
	eye_on = |g, t, sway, box, win, pts, machine|
		if List.is_empty(pts) {
			eye(g, { ..t, yaw: t.yaw + sway }, box, win, NoBounds, machine)
		} else {
			var $s = { lo_r: 1000, hi_r: -1000, lo_u: 1000, hi_u: -1000 }
			for yaw in [t.yaw - sway_reach, t.yaw, t.yaw + sway_reach] {
				d = seen_from(g, { ..t, yaw })
				r = DemoPose.normalize(DemoPose.cross({ x: 0, y: 1, z: 0 }, d))
				s = span_pts(pts, g.center, r, DemoPose.cross(d, r))
				$s = { lo_r: F32.min($s.lo_r, s.lo_r), hi_r: F32.max($s.hi_r, s.hi_r), lo_u: F32.min($s.lo_u, s.lo_u), hi_u: F32.max($s.hi_u, s.hi_u) }
			}
			s = $s
			dir = seen_from(g, t)
			right = DemoPose.normalize(DemoPose.cross({ x: 0, y: 1, z: 0 }, dir))
			up = DemoPose.cross(dir, right)
			mid = DemoPose.add(DemoPose.scale(right, (s.lo_r + s.hi_r) / 2), DemoPose.scale(up, (s.lo_u + s.hi_u) / 2))
			placed(g, { ..t, yaw: t.yaw + sway }, box, win, { center: DemoPose.add(g.center, mid), height: s.hi_u - s.lo_u, width: s.hi_r - s.lo_r }, machine)
		}

	# Metres a window point covers at the view's centre: the view fitted
	# into the box with a twelfth to spare, by its height or its width,
	# whichever is the tighter, then zoomed.
	metres_per_point : { width : F32, height : F32 }, Rect, F32 -> F32
	metres_per_point = |framed, box, zoom| {
		fit_h = if (box.h > 0) framed.height / box.h else 1
		fit_w = if (box.w > 0) framed.width / box.w else 1
		1.08 * F32.max(fit_h, fit_w) / (if (zoom > 0) zoom else 1)
	}

	# how much wider and taller than the view a machine may make it
	machine_room : F32
	machine_room = 1.6

	# A box's extent across and up as an eye with these axes sees it,
	# measured from `from`.
	span_of : { lo : V3, hi : V3 }, V3, V3, V3 -> { lo_r : F32, hi_r : F32, lo_u : F32, hi_u : F32 }
	span_of = |b, from, right, up| {
		corners = List.map(
			[0, 1, 2, 3, 4, 5, 6, 7],
			|i| {
				c = { x: if (i % 2 == 0) b.lo.x else b.hi.x, y: if ((i // 2) % 2 == 0) b.lo.y else b.hi.y, z: if (i // 4 == 0) b.lo.z else b.hi.z }
				d = DemoPose.sub(c, from)
				{ r: DemoPose.dot(d, right), u: DemoPose.dot(d, up) }
			},
		)
		{
			lo_r: List.fold(corners, 1000, |m, c| F32.min(m, c.r)),
			hi_r: List.fold(corners, -1000, |m, c| F32.max(m, c.r)),
			lo_u: List.fold(corners, 1000, |m, c| F32.min(m, c.u)),
			hi_u: List.fold(corners, -1000, |m, c| F32.max(m, c.u)),
		}
	}

	# A view a fraction t of the way from a to b, eased at both ends.
	ease : Guide, Guide, F32 -> Guide
	ease = |a, b, t0| {
		t1 = F32.max(0, F32.min(1, t0))
		t = t1 * t1 * (3 - 2 * t1)
		mix = |u, v| u + t * (v - u)
		mix3 = |p, q| { x: mix(p.x, q.x), y: mix(p.y, q.y), z: mix(p.z, q.z) }
		{ center: mix3(a.center, b.center), from: DemoPose.normalize(mix3(a.from, b.from)), height: mix(a.height, b.height), width: mix(a.width, b.width), radius: mix(a.radius, b.radius) }
	}

	# The clip frame `dt` seconds on: the clip runs at its frame rate times
	# the form's rate times the chosen speed, and starts over at its end.
	advance : F32, F32, { fps : F32, rate : F32, speed : F32, frames : U64, playing : Bool } -> F32
	advance = |frame, dt, c|
		if !c.playing or c.frames == 0 {
			frame
		} else {
			n = c.frames.to_f32()
			next = frame + dt * c.fps * c.rate * c.speed
			if (next >= n) next - n * (next / n).floor_to_u64_try().ok_or(0).to_f32() else if (next < 0) 0 else next
		}

	# The view a mistake shows: its own guide, or the clip's whole view when
	# the clip has none for it.
	guide_for : DemoData.Clip, [None, Wrong(Str), Right(Str)] -> Guide
	guide_for = |clip, mistake| {
		id = match mistake {
			Wrong(m) => m
			Right(m) => m
			None => ""
		}
		match List.find_first(clip.guides, |g| g.id == id) {
			Ok(g) => g.guide
			Err(_) => clip.camera
		}
	}
}
