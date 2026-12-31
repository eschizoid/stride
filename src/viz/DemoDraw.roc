# A lift's demo in the window: the files loaded on a task, the frame's pose
# worked out a stage at a time, and the body, its equipment and its machine
# drawn in the stage with roc-ray's 3D camera. The thin effectful skin over
# DemoData, DemoPose and DemoView.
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
	# Every colour the demo draws, chosen by the caller:
	#  - ground: the stage behind the body
	#  - floor, floor_scale, floor_dark: soft shadows at the clip's soft spots
	#    on the floor, each fading out at that share of the spot's radius, its
	#    alpha in the middle floor_dark
	#  - figure, figure_dim, light: the body's tint (times its light and its
	#    skin picture), the tint it drops to while a mistake is shown, and how
	#    bright the light is
	#  - rim, rim_dim: how bright the light behind the outline is, and how
	#    bright while a mistake is shown, so the mark stays the brightest
	#  - muscle: the working muscles' colour
	#  - wrong, right, mark_strength: a mistake's mark on each form, and how
	#    much of it the middle of the region takes
	#  - plate, handle, equipment_light: plates, pads and frames; handles,
	#    bars and pins; and how bright the light on them is
	#  - shine, equipment_least: the colour a highlight on equipment runs to,
	#    and the least light its dark side keeps, so it stands off the ground
	#  - water: the surface a swimming clip moves in
	Look : {
		ground : Rgb,
		floor : Rgb,
		floor_scale : F32,
		floor_dark : U8,
		figure : Rgb,
		figure_dim : Rgb,
		light : F32,
		rim : F32,
		rim_dim : F32,
		muscle : Rgb,
		wrong : Rgb,
		right : Rgb,
		mark_strength : F32,
		plate : Rgb,
		handle : Rgb,
		equipment_light : F32,
		shine : Rgb,
		equipment_least : F32,
		water : Rgb,
	}

	# What the catalogue says of the exercise: each muscle's share, in the
	# clip's muscle order, and the region each mistake marks.
	Facts : { shares : List(F32), regions : List({ id : Str, region : Str }) }

	# A piece of equipment and where it goes: standing still, on the bar, in
	# a hand (a joint), or as the n-th rigid part of the machine.
	Placed : { kit : DemoData.Kit, how : [Still(DemoData.V3, DemoData.Q), OnBar, InHand(U64), Riding(U64)] }

	Body : { rig : DemoData.Rig, clip : DemoData.Clip }

	# The whole body, and a lighter one for a window that cannot hold its
	# frame rate with the whole; the box the movement sweeps on either body
	# (swept); and the points it reaches on either body (reach), which the
	# view fits, so it keeps its size when the body is swapped.
	Loaded : { whole : Body, light : Body, kits : List(Placed), skin : Draw.Texture, plain : Draw.Texture, facts : Facts, swept : DemoView.Bounds, reach : List(DemoData.V3) }

	# The facts a clip needs from its catalogue entry.
	facts_of : DemoCatalog.Entry -> Facts
	facts_of = |e| { shares: List.map(e.muscles, |m| m.share), regions: List.map(e.mistakes, |m| { id: m.id, region: m.region }) }

	# The designed look, in the window's tokens: the card behind the body;
	# the window's own ground, its darkest, for the floor's shadows; the muted
	# ink for the body and the faint ink while a mistake is shown; the alarm
	# on a wrong form and the brightest ink on a right one; the first zone
	# grey for plates, pads and frames, the faint ink for handles and bars,
	# and the brightest ink for a highlight on them. The muscles wear the
	# working muscle's green.
	look : Look
	look = {
		ground: rgb_of(Theme.card),
		floor: rgb_of(Theme.bg),
		floor_scale: 1.3,
		floor_dark: 255,
		figure: rgb_of(Theme.ink_muted),
		figure_dim: rgb_of(Theme.ink_faint),
		light: 1,
		rim: 1,
		rim_dim: 0.5,
		muscle: rgb_of(Theme.muscle_c),
		wrong: rgb_of(Theme.alarm_c),
		right: rgb_of(Theme.ink),
		mark_strength: 1,
		plate: rgb_of(Theme.step(Theme.zone_ramp, 0)),
		handle: rgb_of(Theme.ink_faint),
		equipment_light: 1,
		shine: rgb_of(Theme.ink),
		equipment_least: 0.7,
		water: rgb_of(Theme.water_c),
	}

	rgb_of : Color.Rgba -> Rgb
	rgb_of = |c| { r: c.r, g: c.g, b: c.b }

	# Two stages a pose, at most thirty poses a second: the pace the
	# measured frame times call for.
	paced : { pose_gap : F32, split : Bool }
	paced = { pose_gap: 1.0 / 30.0, split: Bool.True }

	# cubes of a centimetre make the lighter body, which looks the same as
	# the whole one at the stage's size
	light_cell : F32
	light_cell = 0.01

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
	# the same exercise's clip on the other body: a woman's for a man's and
	# a man's for a woman's
	other_body : Str -> Str
	other_body = |file|
		if Str.ends_with(file, "-female.bin") {
			Str.concat(Str.drop_suffix(file, "-female.bin"), "-male.bin")
		} else {
			Str.concat(Str.drop_suffix(file, "-male.bin"), "-female.bin")
		}

	# The library read as far as a clip needs without drawing it: the
	# clip's bytes, its body's rig, every piece of equipment it holds or
	# stands among, and the skin picture's bytes, for a package's check that
	# the window finds its library (main.roc's --check-demo, which decodes
	# the picture).
	check! : Files.ReadDir, Str, Str => Try({ joints : U64, frames : U64, kits : U64, skin : List(U8) }, DemoData.Why)
	check! = |root, clip_file, body| {
		clip_bytes = read!(root, "clips/${clip_file}")?
		rig_name = DemoData.clip_rig(clip_bytes, clip_file)?
		rig = DemoData.read_rig(read_text!(root, "rigs/${rig_name}.json")?, read!(root, "rigs/${rig_name}.bin")?, "${rig_name}.bin")?
		clip = DemoData.read_clip(clip_bytes, { joints: List.len(rig.joints), tris: List.len(rig.tris) }, clip_file)?
		held = match clip.prop {
			NoProp => []
			Bar(name) => [name]
			Held(name, _) => [name]
		}
		names = List.join([held, clip.stationary, List.map(clip.pieces, |p| p.name)])
		var $kits = 0
		for name in names {
			_ = DemoData.read_kit(read_text!(root, "equipment/${name}.json")?, read!(root, "equipment/${name}.bin")?, "${name}.bin")?
			$kits = $kits + 1
		}
		skin = read!(root, "skins/${body}.png")?
		Ok({ joints: List.len(rig.joints), frames: clip.frames, kits: $kits, skin })
	}

	load! : Files.ReadDir, Assets.Store, Str, Facts => Try(Loaded, DemoData.Why)
	load! = |root, store, clip_file, facts| {
		clip_bytes = read!(root, "clips/${clip_file}")?
		rig_name = DemoData.clip_rig(clip_bytes, clip_file)?
		rig_head = read_text!(root, "rigs/${rig_name}.json")?
		rig_bytes = read!(root, "rigs/${rig_name}.bin")?
		rig = DemoData.read_rig(rig_head, rig_bytes, "${rig_name}.bin")?
		clip = DemoData.read_clip(clip_bytes, { joints: List.len(rig.joints), tris: List.len(rig.tris) }, clip_file)?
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
		var $n = 0
		for name in clip.rigid {
			$fixed = List.append($fixed, { kit: kit!(name)?, how: Riding($n) })
			$n = $n + 1
		}
		picture = Files.RelativePath.from_str("skins/${skin_name(rig_name)}") ? |_| NoFile(skin_name(rig_name))
		skin = Assets.load_texture!(store, picture) ? |e| match e {
			NotFound => NoFile(skin_name(rig_name))
			_ => Corrupt("the picture ${skin_name(rig_name)} could not be read")
		}
		Assets.set_texture_filter!(skin, Bilinear)
		plain = Assets.generate_color_texture!({ width: 1, height: 1, color: Color.rgb(255, 255, 255) }) ? |_| Corrupt("no texture could be made")
		whole = { rig, clip }
		other = match read!(root, "clips/${other_body(clip_file)}") {
			Ok(b) => (DemoData.clip_bounds(b, clip_file)) ?? NoBounds
			Err(_) => NoBounds
		}
		swept = DemoView.union(clip.bounds, other)
		kits = List.concat(moving?, $fixed)
		own = reach_of(whole, kits)
		Ok({ whole, light: lighter(whole, light_cell), kits, skin, plain, facts, swept, reach: List.concat(own, carried(own, clip.bounds, other)) })
	}

	# The body and clip made lighter for cubes of `cell` metres.
	lighter : Body, F32 -> Body
	lighter = |body, cell| {
		good = List.first(body.clip.forms).ok_or(no_form)
		at = DemoPose.skin(body.rig, (DemoPose.pose(body.rig, good, 0)).mats)
		r = DemoLod.reduce(body.rig, body.clip.groups, at, cell)
		{ rig: r.rig, clip: { ..body.clip, groups: r.groups, regions: DemoLod.regions(body.clip.regions, r.point_of) } }
	}

	no_form : DemoData.Form
	no_form = { id: "", keys: 0, poses: [], bar: [], depth: [], rate: 1, parts: [], rigid: [] }

	# --- the running demo -----------------------------------------------------------
	# A pose is worked out in two stages, one a frame: the skin, then the
	# light and the vertices. `pose_gap` is the least time between poses.
	Stage : [Idle, Skinned(List(DemoData.V3), DemoPose.Posed)]

	# A mesh of the plain texture: its vertices and its triangles.
	Mesh : { verts : List(Draw.TexturedVertex3D), indices : List(U32) }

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
		parts : Mesh,
		floor : Mesh,
		water : Mesh,
		# the box the machine's standing parts fill
		machine : DemoView.Bounds,
		# the points the view fits: the movement's reach, its shadows and the
		# machine's corners
		fit : List(DemoData.V3),
		sway : DemoView.Sway,
		pose_gap : F32,
		split : Bool,
		# the lighter body is drawn; and the frame times that decide it
		lighter : Bool,
		pace : Pace,
	}

	# The window's frame interval, smoothed over about a second, and how long
	# it has stayed over the budget.
	# the smoothed frame time, how long it has run over slow_frame, and
	# whether the last frame came at the asked rate
	Pace : { mean : F32, over : F32, prev : Bool }

	start : Loaded, Look, DemoView.Ask, { pose_gap : F32, split : Bool } -> Run
	start = |demo, chosen, ask, how| {
		view = DemoView.guide_for(demo.whole.clip, ask.mistake)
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
			parts: { verts: [], indices: [] },
			floor: floor_mesh(demo.whole.clip, chosen),
			water: water_mesh(demo.whole.clip, chosen),
			machine: NoBounds,
			fit: [],
			sway: DemoView.no_sway,
			pose_gap: how.pose_gap,
			split: Bool.False,
			lighter: Bool.False,
			pace: { mean: 1.0 / 60.0, over: 0, prev: Bool.False },
		}
		# the first pose is worked out whole, so the first frame shows a body
		posed = form_pose(run0)
		pts = DemoPose.skin(body_of(run0).rig, posed.mats)
		run1 = repaint({ ..run0, pts })
		shaded = shade(run1, posed)
		machine = machine_box(demo.kits, shaded.kit_verts)
		{ ..shaded, split: how.split, machine, fit: List.join([demo.reach, shadow_edges(demo.whole.clip, chosen), corners_of(machine)]) }
	}

	body_of : Run -> Body
	body_of = |run| if (run.lighter) run.demo.light else run.demo.whole

	form_of : Run -> DemoData.Form
	form_of = |run| {
		id = match run.ask.mistake {
			Wrong(m) => m
			_ => "good"
		}
		forms = run.demo.whole.clip.forms
		List.find_first(forms, |f| f.id == id).ok_or(List.first(forms).ok_or(no_form))
	}

	form_pose : Run -> DemoPose.Posed
	form_pose = |run| DemoPose.pose(body_of(run).rig, form_of(run), run.frame)

	# The colours the ask calls for: a mistake's mark in place of the muscles.
	repaint : Run -> Run
	repaint = |run| {
		body = body_of(run)
		clip = body.clip
		none = List.repeat(0, List.len(body.rig.pts))
		match run.ask.mistake {
			None => {
				shares = run.demo.facts.shares
				muscle =
					match run.ask.muscle {
						All => DemoPose.muscle_paint(body.rig, clip.groups, shares)
						One(k) => DemoPose.muscle_paint(body.rig, clip.groups, List.map_with_index(shares, |s, i| if (i == k) s else 0))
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

	vertex : { at : DemoData.V3, tint : Rgb } -> Draw.TexturedVertex3D
	vertex = |v| { position: { x: v.at.x, y: v.at.y, z: v.at.z }, uv: { x: 0.5, y: 0.5 }, tint: to_rgba(v.tint) }

	# Soft shadows at the clip's soft spots on the floor, just under it, each
	# a little above the one before, so where two meet both darken the floor.
	floor_mesh : DemoData.Clip, Look -> Mesh
	floor_mesh = |clip, l| {
		var $verts = []
		var $indices = []
		var $y = -0.004
		for s in clip.shadows {
			d = DemoPose.soft_spot(s.x, s.z, $y, s.radius * l.floor_scale, l.floor, l.floor_dark, List.len($verts).to_u32_wrap())
			for v in d.verts {
				$verts = List.append($verts, { position: { x: v.at.x, y: v.at.y, z: v.at.z }, uv: { x: 0.5, y: 0.5 }, tint: Color.rgba(v.tint.r, v.tint.g, v.tint.b, v.alpha) })
			}
			$indices = List.concat($indices, d.indices)
			$y = $y + 0.0001
		}
		{ verts: $verts, indices: $indices }
	}

	# The surface of the water a swimming clip moves in, drawn after the rest
	# so the body shows through it; none for a clip on dry land.
	water_mesh : DemoData.Clip, Look -> Mesh
	water_mesh = |clip, l|
		match clip.water {
			NoWater => { verts: [], indices: [] }
			Water(y) => {
				box = match clip.bounds {
					Within(b) => b
					NoBounds => { lo: { x: -1, y: 0, z: -1 }, hi: { x: 1, y: 2, z: 1 } }
				}
				c = { r: l.water.r, g: l.water.g, b: l.water.b }
				corner = |x, z| { position: { x, y, z }, uv: { x: 0.5, y: 0.5 }, tint: Color.rgba(c.r, c.g, c.b, 150) }
				quad = [corner(box.lo.x - 0.5, box.lo.z - 0.5), corner(box.hi.x + 0.5, box.lo.z - 0.5), corner(box.hi.x + 0.5, box.hi.z + 0.5), corner(box.lo.x - 0.5, box.hi.z + 0.5)]
				# both sides, so the surface shows from above and from below
				{ verts: quad, indices: [0, 2, 1, 0, 3, 2, 0, 1, 2, 0, 2, 3] }
			}
		}

	# A value of a form's per-pose array, between the pose and the next.
	between : List(F32), U64, F32, U64 -> F32
	between = |values, i, t, stride| {
		p = List.get(values, i).ok_or(0)
		q = List.get(values, i + stride).ok_or(p)
		p + t * (q - p)
	}

	# The machine's moving and standing parts at a pose, as one mesh.
	parts_mesh : List(DemoData.Part), DemoData.Form, DemoPose.Posed, DemoPose.Lights, DemoPose.KitShade -> Mesh
	parts_mesh = |parts, form, posed, ls, kit_shade| {
		moving_n = List.count_if(
			parts,
			|p| match p.ends {
				Moving(_) => Bool.True
				Fixed(_, _) => Bool.False
			},
		)
		stride = 6 * moving_n
		List.fold(
			parts,
			{ verts: [], indices: [] },
			|acc, part| {
				ends =
					match part.ends {
						Fixed(a, b) => (a, b)
						Moving(k) => {
							at = |c| between(form.parts, stride * posed.key + 6 * k + c, posed.t, stride)
							({ x: at(0), y: at(1), z: at(2) }, { x: at(3), y: at(4), z: at(5) })
						}
					}
				(a, b) = ends
				m = DemoPose.part_mesh(part, a, b, ls, kit_shade)
				base = List.len(acc.verts).to_u32_wrap()
				{ verts: List.concat(acc.verts, List.map(m.verts, vertex)), indices: List.concat(acc.indices, List.map(m.indices, |i| i + base)) }
			},
		)
	}

	# The place and turn of the n-th rigid part at a pose.
	riding : DemoData.Form, DemoPose.Posed, U64, U64 -> { at : DemoData.V3, q : DemoData.Q }
	riding = |form, posed, n, rigid_n| {
		stride = 7 * rigid_n
		i = stride * posed.key + 7 * n
		v = |c| between(form.rigid, i + c, posed.t, stride)
		q0 = { x: v(3), y: v(4), z: v(5), w: v(6) }
		{ at: { x: v(0), y: v(1), z: v(2) }, q: DemoPose.qnorm(q0) }
	}

	# The picture the body is drawn with: its skin, whose shading carries the
	# muscles' relief, and while a mistake is shown, wrong or right, the plain
	# white, so the body reads as a shaded clay figure and the mark takes its
	# own colour whole; turning the form changes only the mark's colour.
	Texture : [Skin, Plain]

	texture_for : [None, Wrong(Str), Right(Str)] -> Texture
	texture_for = |mistake|
		match mistake {
			None => Skin
			_ => Plain
		}

	body_texture : Run -> Draw.Texture
	body_texture = |run|
		match texture_for(run.ask.mistake) {
			Skin => run.demo.skin
			Plain => run.demo.plain
		}

	# The light, the colours and the vertices of the skin in `run.pts`.
	shade : Run, DemoPose.Posed -> Run
	shade = |run, posed| {
		body = body_of(run)
		l = run.look
		(marker, figure, strength, rim) = match run.ask.mistake {
			Right(_) => (l.right, l.figure_dim, l.mark_strength, l.rim_dim)
			Wrong(_) => (l.wrong, l.figure_dim, l.mark_strength, l.rim_dim)
			None => (l.wrong, l.figure, l.mark_strength, l.rim)
		}
		ls = DemoPose.lights_for(run.view_to.from, DemoView.seen_from(DemoView.ease(run.view_from, run.view_to, run.view_t), swayed(run)), rim)
		tint = DemoPose.tints(body.rig, run.pts, ls, { muscle: run.muscle, mark: run.mark, figure, light: l.light, accent: l.muscle, accent_strength: 1, marker, marker_strength: strength })
		kit_shade = { plate: l.plate, handle: l.handle, bright: l.equipment_light, shine: l.shine, least: l.equipment_least }
		pts = run.pts
		verts = List.map(
			body.rig.drawn,
			|d| {
				p = List.get(pts, d.w).ok_or(DemoData.origin)
				c = List.get(tint, d.w).ok_or({ r: 255, g: 255, b: 255 })
				{ position: { x: p.x, y: p.y, z: p.z }, uv: { x: d.u, y: d.v }, tint: Color.rgb(c.r, c.g, c.b) }
			},
		)
		form = form_of(run)
		rigid_n = List.len(body.clip.rigid)
		# equipment that stands still is placed once
		kit_verts = List.map_with_index(
			run.demo.kits,
			|pl, i| {
				before = List.get(run.kit_verts, i).ok_or([])
				placed =
					match pl.how {
						Still(_, _) if !List.is_empty(before) => []
						Still(at, q) => DemoPose.kit_points(pl.kit, ls, kit_shade, Bool.False, |p| DemoPose.add(DemoPose.turn(q, p), at), |n| DemoPose.turn(q, n))
						OnBar => DemoPose.kit_points(pl.kit, ls, kit_shade, Bool.True, |p| DemoPose.add(p, posed.bar), |n| n)
						InHand(j) => {
							m = List.get(posed.mats, j).ok_or(DemoPose.zero_m)
							DemoPose.kit_points(pl.kit, ls, kit_shade, Bool.True, |p| DemoPose.apply(m, p), |n| DemoPose.apply_turn(m, n))
						}
						Riding(k) => {
							r = riding(form, posed, k, rigid_n)
							DemoPose.kit_points(pl.kit, ls, kit_shade, Bool.False, |p| DemoPose.add(DemoPose.turn(r.q, p), r.at), |n| DemoPose.turn(r.q, n))
						}
					}
				if (List.is_empty(placed)) before else List.map(placed, vertex)
			},
		)
		parts = parts_mesh(body.clip.parts, form, posed, ls, kit_shade)
		{ ..run, verts, kit_verts, parts, stage: Idle }
	}

	# the camera's turn with the sway added
	swayed : Run -> DemoView.Turn
	swayed = |run| { ..run.turn, yaw: run.turn.yaw + DemoView.sway_yaw(run.sway) }

	# the edge of each soft shadow on the floor, four points round it
	shadow_edges : DemoData.Clip, Look -> List(DemoData.V3)
	shadow_edges = |clip, l| {
		var $pts = []
		for s in clip.shadows {
			r = s.radius * l.floor_scale
			$pts = List.concat($pts, [{ x: s.x - r, y: 0, z: s.z }, { x: s.x + r, y: 0, z: s.z }, { x: s.x, y: 0, z: s.z - r }, { x: s.x, y: 0, z: s.z + r }])
		}
		$pts
	}

	# the corners of a box; none for none
	corners_of : DemoView.Bounds -> List(DemoData.V3)
	corners_of = |b|
		match b {
			Within(w) => box_corners([w.lo, w.hi])
			NoBounds => []
		}

	# Points the movement reaches on this body: every `reach_step`-th skin
	# point at `reach_frames` places along each form's path, and the corners
	# of the box round each piece it holds or rides there. A piece that
	# stands still is the machine's box, kept apart (machine_box).
	reach_of : Body, List(Placed) -> List(DemoData.V3)
	reach_of = |body, kits| {
		rig = body.rig
		clip = body.clip
		rigid_n = List.len(clip.rigid)
		var $pts = []
		for form in clip.forms {
			for k in DemoPose.upto(reach_frames) {
				posed = DemoPose.pose(rig, form, k.to_f32() * clip.frames.to_f32() / reach_frames.to_f32())
				duals = List.map(posed.mats, DemoPose.dual_of)
				for i in DemoPose.upto(List.len(rig.pts) // reach_step) {
					match List.get(rig.pts, i * reach_step) {
						Ok(p) => {
							$pts = List.append($pts, DemoPose.skin_point(rig.infl, posed.mats, duals, p))
						}
						Err(_) => {}
					}
				}
				for pl in kits {
					corners = box_corners(pl.kit.pos)
					moved =
						match pl.how {
							Still(_, _) => []
							OnBar => List.map(corners, |c| DemoPose.add(c, posed.bar))
							InHand(j) => {
								m = List.get(posed.mats, j).ok_or(DemoPose.zero_m)
								List.map(corners, |c| DemoPose.apply(m, c))
							}
							Riding(n) => {
								r = riding(form, posed, n, rigid_n)
								List.map(corners, |c| DemoPose.add(DemoPose.turn(r.q, c), r.at))
							}
						}
					$pts = List.concat($pts, moved)
				}
			}
		}
		$pts
	}

	# the places along a form's path, and the share of skin points, the
	# movement's reach is sampled at
	reach_frames : U64
	reach_frames = 8

	reach_step : U64
	reach_step = 40

	# the eight corners of the box round some points; none for no points
	box_corners : List(DemoData.V3) -> List(DemoData.V3)
	box_corners = |pts|
		if List.is_empty(pts) {
			[]
		} else {
			var $lo = { x: 1000, y: 1000, z: 1000 }
			var $hi = { x: -1000, y: -1000, z: -1000 }
			for p in pts {
				$lo = { x: F32.min($lo.x, p.x), y: F32.min($lo.y, p.y), z: F32.min($lo.z, p.z) }
				$hi = { x: F32.max($hi.x, p.x), y: F32.max($hi.y, p.y), z: F32.max($hi.z, p.z) }
			}
			lo = $lo
			hi = $hi
			[lo, { ..lo, x: hi.x }, { ..lo, y: hi.y }, { ..lo, z: hi.z }, { ..hi, x: lo.x }, { ..hi, y: lo.y }, { ..hi, z: lo.z }, hi]
		}

	# The points one body reaches, carried onto the other body's box: each
	# point keeps its share of the way across this body's box on every axis,
	# so the view fits either body the same.
	carried : List(DemoData.V3), DemoView.Bounds, DemoView.Bounds -> List(DemoData.V3)
	carried = |pts, from, to|
		match (from, to) {
			(Within(a), Within(b)) => {
				k = |lo_a, hi_a, lo_b, hi_b, v| if (hi_a - lo_a > 0.000001) lo_b + (v - lo_a) * (hi_b - lo_b) / (hi_a - lo_a) else v
				List.map(pts, |p| { x: k(a.lo.x, a.hi.x, b.lo.x, b.hi.x, p.x), y: k(a.lo.y, a.hi.y, b.lo.y, b.hi.y, p.y), z: k(a.lo.z, a.hi.z, b.lo.z, b.hi.z, p.z) })
			}
			_ => []
		}

	# The box the standing equipment fills, from its placed points; none
	# when nothing stands.
	machine_box : List(Placed), List(List(Draw.TexturedVertex3D)) -> DemoView.Bounds
	machine_box = |kits, verts| {
		still = List.join(
			List.map2(
				kits,
				verts,
				|pl, v| match pl.how {
					Still(_, _) => v
					_ => []
				},
			),
		)
		if List.is_empty(still) {
			NoBounds
		} else {
			lo = List.fold(still, { x: 1000, y: 1000, z: 1000 }, |m, v| { x: F32.min(m.x, v.position.x), y: F32.min(m.y, v.position.y), z: F32.min(m.z, v.position.z) })
			hi = List.fold(still, { x: -1000, y: -1000, z: -1000 }, |m, v| { x: F32.max(m.x, v.position.x), y: F32.max(m.y, v.position.y), z: F32.max(m.z, v.position.z) })
			Within({ lo, hi })
		}
	}

	# The page's input for a frame: seconds since the last, and the pointer
	# over the stage (a drag in points while a button is held, wheel steps).
	Input : { dt : F32, drag_x : F32, drag_y : F32, wheel : F32, paced : Bool, split : Bool }

	# The lighter body takes over once the window's frames have come slower
	# than slow_frame, smoothed over about a second, for two seconds
	# running; a frame longer than a quarter second (a load, a stall) does
	# not count, and neither does a frame the window slowed on purpose or
	# the first after one (pace_after). The demo keeps the lighter body
	# until it is opened again, so it never switches back and forth.
	paced_by : Pace, F32 -> Pace
	paced_by = |p, dt|
		if dt <= 0 or dt > 0.25 {
			p
		} else {
			mean = p.mean + F32.min(1, dt) * (dt - p.mean)
			{ ..p, mean, over: if (mean > slow_frame) p.over + dt else 0 }
		}

	# The pace after a frame: judged on a frame at the asked rate whose
	# frame before came at it too, kept as it was otherwise. The first frame
	# back after the window slowed on purpose (a rest, another tab) carries
	# the slow frame's time, so it says nothing of the machine.
	pace_after : Pace, Input -> Pace
	pace_after = |p, input| {
		judged = if (input.paced and p.prev) paced_by(p, input.dt) else p
		{ ..judged, prev: input.paced }
	}

	# the frame the lighter body answers: slower than 24 a second, a fifth
	# under the 30 a second a playing movement asks
	slow_frame : F32
	slow_frame = 1.0 / 24.0

	slow : Pace -> Bool
	slow = |p| p.over >= 2

	step : Run, DemoView.Ask, Input -> Run
	step = |run0, ask, input| {
		pace = pace_after(run0.pace, input)
		switched = !run0.lighter and slow(pace)
		changed_form = ask.mistake != run0.ask.mistake
		changed_paint = changed_form or ask.muscle != run0.ask.muscle or switched
		new_view = DemoView.guide_for(run0.demo.whole.clip, ask.mistake)
		run1 =
			if changed_form {
				now = DemoView.ease(run0.view_from, run0.view_to, run0.view_t)
				{ ..run0, ask, view_from: now, view_to: new_view, view_t: 0, turn: DemoView.no_turn, sway: { ..DemoView.no_sway, idle: run0.sway.idle }, dirty: Bool.True, pace }
			} else {
				{ ..run0, ask, pace }
			}
		run1b = if (switched) { ..run1, lighter: Bool.True, stage: Idle, pts: DemoPose.skin(run1.demo.light.rig, (form_pose({ ..run1, lighter: Bool.True })).mats) } else run1
		run2 = if (changed_paint) { ..repaint(run1b), dirty: Bool.True } else run1b
		form = form_of(run2)
		clip = run2.demo.whole.clip
		frame = DemoView.advance(run2.frame, input.dt, { fps: clip.fps, rate: form.rate, speed: ask.speed, frames: clip.frames, playing: ask.playing })
		# a turn or a zoom ends the sway where it stands, kept in the turn
		touched = input.drag_x != 0 or input.drag_y != 0 or input.wheel != 0
		held = if (touched) { ..run2.turn, yaw: run2.turn.yaw + DemoView.sway_yaw(run2.sway) } else run2.turn
		turn = DemoView.wheel(DemoView.drag(held, input.drag_x, input.drag_y), input.wheel)
		sway = DemoView.sway_step(run2.sway, { dt: input.dt, free: ask.playing and ask.mistake == None, touched })
		# the rim follows the camera, so a drag lights the body again
		turned = input.drag_x != 0 or input.drag_y != 0
		run = { ..run2, frame, turn, sway, view_t: eased(run2.view_t, input.dt), since: run2.since + input.dt, dirty: run2.dirty or turned }
		due = run.dirty or (ask.playing and pose_due(run.since, run.pose_gap))
		match run.stage {
			Skinned(pts, posed) => shade({ ..run, pts }, posed)
			Idle if due => {
				posed = form_pose(run)
				pts = DemoPose.skin(body_of(run).rig, posed.mats)
				skinned = { ..run, since: 0, dirty: Bool.False }
				if (run.split and input.split) { ..skinned, stage: Skinned(pts, posed) } else shade({ ..skinned, pts }, posed)
			}
			Idle => run
		}
	}

	# How far the camera has eased to a mistake's own view: the share of
	# ease_secs a frame's time adds. A frame that moves no time, as every
	# frame of a still window does, shows the view settled, so a capture of
	# a mistake shows its own framing.
	ease_secs : F32
	ease_secs = 0.45

	eased : F32, F32 -> F32
	eased = |t, dt| if (dt <= 0) 1 else F32.min(1, t + dt / ease_secs)

	# Whether a new pose is due: once its gap has nearly passed, within a
	# quarter of it, so a frame that comes a little early at 30 frames a
	# second still carries its pose and none is skipped.
	pose_due : F32, F32 -> Bool
	pose_due = |since, gap| since >= gap * 0.75

	# whether the run shows a whole pose and has none half made: nothing to
	# repaint, no pose half worked out
	settled : Run -> Bool
	settled = |run|
		!(run.dirty)
			and (
				match run.stage {
					Idle => Bool.True
					_ => Bool.False
				}
			)

	# --- drawing ------------------------------------------------------------------
	# The demo drawn into a picture of its own, `w` by `h` pixels, cleared by
	# the caller: the body fitted into `box`, in the picture's pixels, and
	# drawn wherever it reaches in the picture.
	draw_in! : Draw.Frame, Run, DemoView.Rect, F32, F32 => Try({}, [ScopeLimit, NonFiniteCamera])
	draw_in! = |frame, run, box, w, h| {
		view = DemoView.ease(run.view_from, run.view_to, run.view_t)
		# the box the movement sweeps on either body and the machine it stands
		# in stays whole in view, a mistake's own view included
		e = DemoView.eye_on(view, run.turn, DemoView.sway_yaw(run.sway), box, { w, h }, run.fit, NoBounds)
		cam = Camera.perspective({ position: { x: e.position.x, y: e.position.y, z: e.position.z }, target: { x: e.target.x, y: e.target.y, z: e.target.z }, up: { x: e.up.x, y: e.up.y, z: e.up.z }, fovy: e.fovy }) ? |_| NonFiniteCamera
		body = body_of(run)
		frame.with_camera_3d!(
			cam,
			|g| {
				g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.floor.verts, indices: run.floor.indices })
				g.textured_triangles_3d!({ texture: body_texture(run), vertices: run.verts, indices: body.rig.indices })
				List.for_each!(
					List.map2(run.demo.kits, run.kit_verts, |pl, v| { indices: pl.kit.indices, verts: v }),
					|k| g.textured_triangles_3d!({ texture: run.demo.plain, vertices: k.verts, indices: k.indices }),
				)
				g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.parts.verts, indices: run.parts.indices })
				g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.water.verts, indices: run.water.indices })
				Ok({})
			},
		)
	}

	draw! : Draw.Frame, Run, { w : F32, h : F32 } => Try({}, [ScopeLimit, NonFiniteCamera])
	draw! = |frame, run, win| {
		box = run.ask.box
		view = DemoView.ease(run.view_from, run.view_to, run.view_t)
		(bounds, machine) = match run.ask.mistake {
			None => (run.demo.whole.clip.bounds, run.machine)
			_ => (NoBounds, NoBounds)
		}
		e = DemoView.eye(view, swayed(run), box, win, bounds, machine)
		cam = Camera.perspective({ position: { x: e.position.x, y: e.position.y, z: e.position.z }, target: { x: e.target.x, y: e.target.y, z: e.target.z }, up: { x: e.up.x, y: e.up.y, z: e.up.z }, fovy: e.fovy }) ? |_| NonFiniteCamera
		body = body_of(run)
		frame.rectangle!({ x: box.x, y: box.y, width: box.w, height: box.h, style: Draw.filled(to_rgba(run.look.ground)) })
		frame.with_scissor!(
			{ x: box.x, y: box.y, width: box.w, height: box.h },
			|f|
				f.with_camera_3d!(
					cam,
					|g| {
						g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.floor.verts, indices: run.floor.indices })
						g.textured_triangles_3d!({ texture: body_texture(run), vertices: run.verts, indices: body.rig.indices })
						List.for_each!(
							List.map2(run.demo.kits, run.kit_verts, |pl, v| { indices: pl.kit.indices, verts: v }),
							|k| g.textured_triangles_3d!({ texture: run.demo.plain, vertices: k.verts, indices: k.indices }),
						)
						g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.parts.verts, indices: run.parts.indices })
						g.textured_triangles_3d!({ texture: run.demo.plain, vertices: run.water.verts, indices: run.water.indices })
						Ok({})
					},
				),
		)
	}
}

# the camera eases to a mistake's view over 0.45 s of frames, and a frame
# that moves no time, a still window's, shows it settled; a shown mistake,
# wrong or right, draws the body plain with its mark whole, and a cleared
# one draws the skin
expect DemoDraw.eased(0, 0) == 1 and (DemoDraw.eased(0, 0.225) - 0.5).abs() < 0.001 and DemoDraw.eased(0.9, 0.1) == 1
	and DemoDraw.look.mark_strength == 1
	and DemoDraw.texture_for(Wrong("knees")) == Plain and DemoDraw.texture_for(Right("knees")) == Plain and DemoDraw.texture_for(None) == Skin
