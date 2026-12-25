# A lift's demo in the window: the files loaded on a task, the frame's pose
# worked out a stage at a time, and the body and its equipment drawn in the
# stage with roc-ray's 3D camera. The thin effectful skin over DemoData,
# DemoPose and DemoView.
import rr.Assets
import rr.Camera
import rr.Color
import rr.Draw
import rr.Files
import DemoData
import DemoPose
import DemoView
import DemoLod
import DemoCatalog
import Theme

DemoDraw :: [].{
	Rgb : DemoPose.Rgb
	# Every colour the demo draws, chosen by the caller: the figure's own
	# tint and how bright its light is, the working muscles' colour and how
	# much of it a full share takes, a mistake's mark on the wrong form and on
	# the right one and how much of it the middle of the region takes, and the
	# equipment's light and the colour of a part its file gives none.
	Look : {
		figure : Rgb,
		light : F32,
		muscle : Rgb,
		muscle_strength : F32,
		wrong : Rgb,
		right : Rgb,
		mark_strength : F32,
		equipment_light : F32,
		equipment_plain : Rgb,
	}

	# What the catalogue says of the exercise: each muscle's share, in the
	# clip's muscle order, and the region each mistake marks.
	Facts : { shares : List(F32), regions : List({ id : Str, region : Str }) }

	# A piece of equipment and where it goes.
	Placed : { kit : DemoData.Kit, how : [Still(DemoData.V3, DemoData.Q), OnBar, InHand(U64)] }

	# `flipped` and `edged`: the body's triangles DemoPose.orient turned round,
	# and those it draws from behind as well
	Loaded : { rig : DemoData.Rig, clip : DemoData.Clip, kits : List(Placed), skin : Draw.Texture, plain : Draw.Texture, facts : Facts, flipped : U64, edged : U64 }

	# The facts a clip needs from its catalogue entry.
	facts_of : DemoCatalog.Entry -> Facts
	facts_of = |e| { shares: List.map(e.muscles, |m| m.share), regions: List.map(e.mistakes, |m| { id: m.id, region: m.region }) }

	# A look from the window's palette until the designed one lands: the
	# figure in the brightest ink under a full light, lifting's colour for the
	# muscles, the alarm on a wrong form and the streak's ice on a right one.
	look : Look
	look = {
		figure: rgb_of(Theme.ink),
		light: 1,
		muscle: rgb_of(Theme.strength_c),
		muscle_strength: 0.85,
		wrong: rgb_of(Theme.alarm_c),
		right: rgb_of(Theme.ember_c),
		mark_strength: 0.9,
		equipment_light: 1,
		equipment_plain: rgb_of(Theme.ink_faint),
	}

	rgb_of : Color.Rgba -> Rgb
	rgb_of = |c| { r: c.r, g: c.g, b: c.b }

	# Two stages a pose, at most thirty poses a second: the pace the
	# measured frame times call for.
	paced : { pose_gap : F32, split : Bool }
	paced = { pose_gap: 1.0 / 30.0, split: Bool.True }

	# --- loading ---------------------------------------------------------------
	read! : Files.ReadDir, Str => Try(List(U8), DemoData.Why)
	read! = |dir, name| {
		path = Files.RelativePath.from_str(name) ? |_| NoFile(name)
		match dir.read_bytes!(path) {
			Ok(b) => Ok(b)
			Err(NotFound) => Err(NoFile(name))
			Err(Busy) => Err(Corrupt("${name} could not be read while the window holds too many files"))
			Err(TooLarge) => Err(Corrupt("${name} is larger than the window reads"))
			Err(_) => Err(Corrupt("${name} could not be read"))
		}
	}

	read_text! : Files.ReadDir, Str => Try(Str, DemoData.Why)
	read_text! = |dir, name| {
		b = read!(dir, name)?
		# a copy, so no string read from the text holds the host's buffer,
		# one of the few it lends at once
		Str.from_utf8(List.map(b, |x| x)).map_err(|_| Corrupt("${name} is not text"))
	}

	# The body's picture is named by the body's last word: `female` for
	# `body-grip-female`.
	skin_name : Str -> Str
	skin_name = |rig| {
		words = Str.split_on(rig, "-")
		"${List.last(words).ok_or(rig)}.png"
	}

	# Everything a clip needs, read from `root` (which holds clips/, rigs/,
	# equipment/ and skins/). Legal in a task only: the reads wait. The
	# parsing then runs on the frame thread, as all of a task's work does.
	# With `cell` above zero the body is made lighter by DemoLod, in cubes
	# of that many metres.
	load! : Files.ReadDir, Assets.Store, Str, Facts, F32 => Try(Loaded, DemoData.Why)
	load! = |root, store, clip_file, facts, cell| {
		clip_bytes = read!(root, "clips/${clip_file}")?
		rig_name = DemoData.clip_rig(clip_bytes, clip_file)?
		rig_head = read_text!(root, "rigs/${rig_name}.json")?
		rig_bytes = read!(root, "rigs/${rig_name}.bin")?
		whole = DemoData.read_rig(rig_head, rig_bytes, "${rig_name}.bin")?
		clip0 = DemoData.read_clip(clip_bytes, { joints: List.len(whole.joints), tris: List.len(whole.tris) }, clip_file)?
		light = lighter(whole, clip0, cell)
		good = List.first(light.clip.forms).ok_or({ id: "", keys: 0, poses: [], bar: [], depth: [], rate: 1 })
		oriented = DemoPose.orient(light.rig, DemoPose.skin(light.rig, (DemoPose.pose(light.rig, good, 0)).mats))
		rig = oriented.rig
		clip = light.clip
		kit! = |name| {
			head = read_text!(root, "equipment/${name}.json")?
			DemoData.read_kit(head, read!(root, "equipment/${name}.bin")?, "${name}.bin")
		}
		joint_of = |name| List.find_first_index(rig.joints, |j| j.name == name).ok_or(0)
		moving =
			match clip.prop {
				NoProp => Ok([])
				Bar(name) => Ok([{ kit: kit!(name)?, how: OnBar }])
				Held(name, hands) => {
					k = kit!(name)?
					Ok(List.map(hands, |h| { kit: k, how: InHand(joint_of(h)) }))
				}
			}
		var $fixed = []
		for name in clip.stationary {
			$fixed = List.append($fixed, { kit: kit!(name)?, how: Still(DemoData.origin, { x: 0, y: 0, z: 0, w: 1 }) })
		}
		for p in clip.pieces {
			$fixed = List.append($fixed, { kit: kit!(p.name)?, how: Still(p.at, p.turn) })
		}
		picture = Files.RelativePath.from_str("skins/${skin_name(rig_name)}") ? |_| NoFile(skin_name(rig_name))
		skin = Assets.load_texture!(store, picture) ? |e| match e {
			NotFound => NoFile(skin_name(rig_name))
			_ => Corrupt("the picture ${skin_name(rig_name)} could not be read")
		}
		Assets.set_texture_filter!(skin, Bilinear)
		plain = Assets.generate_color_texture!({ width: 1, height: 1, color: Color.rgb(255, 255, 255) }) ? |_| Corrupt("no texture could be made")
		Ok({ rig, clip, kits: List.concat(moving?, $fixed), skin, plain, facts, flipped: oriented.flipped, edged: oriented.edged })
	}

	# --- the running demo -----------------------------------------------------------
	# A pose is worked out in two stages, one a frame: the skin, then the
	# light and the vertices. `pose_gap` is the least time between poses.
	Stage : [Idle, Skinned(List(DemoData.V3), DemoPose.Posed)]

	Run : {
		demo : Loaded,
		look : Look,
		ask : DemoView.Ask,
		frame : F32,
		turn : DemoView.Turn,
		view_from : DemoData.Guide,
		view_to : DemoData.Guide,
		view_t : F32,
		since : F32,
		dirty : Bool,
		stage : Stage,
		pts : List(DemoData.V3),
		muscle : List(F32),
		mark : List(F32),
		verts : List(Draw.TexturedVertex3D),
		kit_verts : List(List(Draw.TexturedVertex3D)),
		pose_gap : F32,
		split : Bool,
	}

	start : Loaded, Look, DemoView.Ask, { pose_gap : F32, split : Bool } -> Run
	start = |demo, chosen, ask, how| {
		view = DemoView.guide_for(demo.clip, ask.mistake)
		run0 = {
			demo,
			look: chosen,
			ask,
			frame: 0,
			turn: DemoView.no_turn,
			view_from: view,
			view_to: view,
			view_t: 1,
			since: 0,
			dirty: Bool.True,
			stage: Idle,
			pts: [],
			muscle: [],
			mark: [],
			verts: [],
			kit_verts: [],
			pose_gap: how.pose_gap,
			split: Bool.False,
		}
		# the first pose is worked out whole, so the first frame shows a body
		posed = form_pose(run0)
		pts = DemoPose.skin(demo.rig, posed.mats)
		run1 = repaint({ ..run0, pts })
		shaded = shade(run1, posed)
		{ ..shaded, split: how.split }
	}

	# The body and clip made lighter for cubes of `cell` metres; the whole
	# body for a cell of zero.
	lighter : DemoData.Rig, DemoData.Clip, F32 -> { rig : DemoData.Rig, clip : DemoData.Clip }
	lighter = |rig, clip, cell|
		if cell <= 0 {
			{ rig, clip }
		} else {
			good = List.first(clip.forms).ok_or({ id: "", keys: 0, poses: [], bar: [], depth: [], rate: 1 })
			at = DemoPose.skin(rig, (DemoPose.pose(rig, good, 0)).mats)
			r = DemoLod.reduce(rig, clip.groups, at, cell)
			{ rig: r.rig, clip: { ..clip, groups: r.groups, regions: DemoLod.regions(clip.regions, r.point_of) } }
		}

	form_of : Run -> DemoData.Form
	form_of = |run| {
		id = match run.ask.mistake {
			Wrong(m) => m
			_ => "good"
		}
		forms = run.demo.clip.forms
		List.find_first(forms, |f| f.id == id).ok_or(List.first(forms).ok_or({ id: "", keys: 0, poses: [], bar: [], depth: [], rate: 1 }))
	}

	form_pose : Run -> DemoPose.Posed
	form_pose = |run| DemoPose.pose(run.demo.rig, form_of(run), run.frame)

	# The colours the ask calls for: a mistake's mark in place of the muscles.
	repaint : Run -> Run
	repaint = |run| {
		clip = run.demo.clip
		none = List.repeat(0, List.len(run.demo.rig.pts))
		match run.ask.mistake {
			None => {
				shares = run.demo.facts.shares
				muscle =
					match run.ask.muscle {
						All => DemoPose.muscle_paint(run.demo.rig, clip.groups, shares)
						One(k) => DemoPose.muscle_paint(run.demo.rig, clip.groups, List.map_with_index(shares, |s, i| if (i == k) s else 0))
						NoMuscle => none
					}
				{ ..run, muscle, mark: none }
			}
			Wrong(id) | Right(id) => {
				region_name = List.find_first(run.demo.facts.regions, |r| r.id == id).map_ok(|r| r.region).ok_or(id)
				radius = DemoView.guide_for(clip, run.ask.mistake).radius
				mark =
					match List.find_first(clip.regions, |r| r.name == region_name) {
						Ok(region) => DemoPose.mark_paint(run.pts, region, radius)
						Err(_) => none
					}
				{ ..run, muscle: none, mark }
			}
		}
	}

	to_rgba : Rgb -> Color.Rgba
	to_rgba = |c| Color.rgb(c.r, c.g, c.b)

	# The light, the colours and the vertices of the skin in `run.pts`.
	shade : Run, DemoPose.Posed -> Run
	shade = |run, posed| {
		ls = DemoPose.lights_for(run.view_to.from)
		marker = match run.ask.mistake {
			Right(_) => run.look.right
			_ => run.look.wrong
		}
		l = run.look
		tint = DemoPose.tints(run.demo.rig, run.pts, ls, { muscle: run.muscle, mark: run.mark, figure: l.figure, light: l.light, accent: l.muscle, accent_strength: l.muscle_strength, marker, marker_strength: l.mark_strength })
		kit_shade = { plain: l.equipment_plain, bright: l.equipment_light }
		pts = run.pts
		verts = List.map(
			run.demo.rig.drawn,
			|d| {
				p = List.get(pts, d.w).ok_or(DemoData.origin)
				c = List.get(tint, d.w).ok_or({ r: 255, g: 255, b: 255 })
				{ position: { x: p.x, y: p.y, z: p.z }, uv: { x: d.u, y: d.v }, tint: Color.rgb(c.r, c.g, c.b) }
			},
		)
		# equipment that stands still is placed once
		kit_verts = List.map_with_index(
			run.demo.kits,
			|pl, i| {
				before = List.get(run.kit_verts, i).ok_or([])
				placed =
					match pl.how {
						Still(_, _) if !List.is_empty(before) => []
						Still(at, q) => DemoPose.kit_points(pl.kit, ls, kit_shade, |p| DemoPose.add(DemoPose.turn(q, p), at), |n| DemoPose.turn(q, n))
						OnBar => DemoPose.kit_points(pl.kit, ls, kit_shade, |p| DemoPose.add(p, posed.bar), |n| n)
						InHand(j) => {
							m = List.get(posed.mats, j).ok_or(DemoPose.zero_m)
							DemoPose.kit_points(pl.kit, ls, kit_shade, |p| DemoPose.apply(m, p), |n| DemoPose.apply_turn(m, n))
						}
					}
				if (List.is_empty(placed)) before else List.map(placed, |v| { position: { x: v.at.x, y: v.at.y, z: v.at.z }, uv: { x: 0.5, y: 0.5 }, tint: to_rgba(v.tint) })
			},
		)
		{ ..run, verts, kit_verts, stage: Idle }
	}

	# The page's input for a frame: seconds since the last, and the pointer
	# over the stage (a drag in points while a button is held, wheel steps).
	Input : { dt : F32, drag_x : F32, drag_y : F32, wheel : F32 }

	step : Run, DemoView.Ask, Input -> Run
	step = |run0, ask, input| {
		changed_form = ask.mistake != run0.ask.mistake
		changed_paint = changed_form or ask.muscle != run0.ask.muscle
		new_view = DemoView.guide_for(run0.demo.clip, ask.mistake)
		run1 =
			if changed_form {
				now = DemoView.ease(run0.view_from, run0.view_to, run0.view_t)
				{ ..run0, ask, view_from: now, view_to: new_view, view_t: 0, turn: DemoView.no_turn, dirty: Bool.True }
			} else {
				{ ..run0, ask }
			}
		run2 = if (changed_paint) { ..repaint(run1), dirty: Bool.True } else run1
		form = form_of(run2)
		clip = run2.demo.clip
		frame = DemoView.advance(run2.frame, input.dt, { fps: clip.fps, rate: form.rate, speed: ask.speed, frames: clip.frames, playing: ask.playing })
		turn = DemoView.wheel(DemoView.drag(run2.turn, input.drag_x, input.drag_y), input.wheel)
		run = { ..run2, frame, turn, view_t: F32.min(1, run2.view_t + input.dt / 0.45), since: run2.since + input.dt }
		due = run.dirty or (ask.playing and run.since >= run.pose_gap)
		match run.stage {
			Skinned(pts, posed) => shade({ ..run, pts }, posed)
			Idle if due => {
				posed = form_pose(run)
				pts = DemoPose.skin(run.demo.rig, posed.mats)
				skinned = { ..run, since: 0, dirty: Bool.False }
				if (run.split) { ..skinned, stage: Skinned(pts, posed) } else shade({ ..skinned, pts }, posed)
			}
			Idle => run
		}
	}

	# --- drawing ------------------------------------------------------------------
	draw! : Draw.Frame, Run, { w : F32, h : F32 } => Try({}, [ScopeLimit, NonFiniteCamera])
	draw! = |frame, run, win| {
		box = run.ask.box
		view = DemoView.ease(run.view_from, run.view_to, run.view_t)
		bounds = match run.ask.mistake {
			None => run.demo.clip.bounds
			_ => NoBounds
		}
		e = DemoView.eye(view, run.turn, box, win, bounds)
		cam = Camera.perspective({ position: { x: e.position.x, y: e.position.y, z: e.position.z }, target: { x: e.target.x, y: e.target.y, z: e.target.z }, up: { x: e.up.x, y: e.up.y, z: e.up.z }, fovy: e.fovy }) ? |_| NonFiniteCamera
		frame.with_scissor!(
			{ x: box.x, y: box.y, width: box.w, height: box.h },
			|f|
				f.with_camera_3d!(
					cam,
					|g| {
						g.textured_triangles_3d!({ texture: run.demo.skin, vertices: run.verts, indices: run.demo.rig.indices })
						List.for_each!(
							List.map2(run.demo.kits, run.kit_verts, |pl, v| { indices: pl.kit.indices, verts: v }),
							|k| g.textured_triangles_3d!({ texture: run.demo.plain, vertices: k.verts, indices: k.indices }),
						)
						Ok({})
					},
				),
		)
	}
}
